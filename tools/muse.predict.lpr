(*
Copyright (c) 2026 mr-highball
SPDX-License-Identifier: LicenseRef-Muse-NC-1.0
Muse - noncommercial research and use with attribution.
Commercial use requires written permission. See LICENSE and NOTICE.md.
*)
program MusePredict;

{$mode delphi}
{$H+}

uses
  {$IFDEF UNIX}
  cthreads,
  {$ENDIF}
  Classes,
  SysUtils,
  fpsha256,
  argo.store,
  muse.model,
  muse.generation,
  muse.learning,
  muse.clouds,
  muse.controls,
  muse.suffix,
  muse.prediction,
  muse.prediction.trace;

const
  TrainingDigest = 'f8978bd9ca51fbea387d5145d310652ab39904bcbc8ab2647932c8c2e0539e64';
  ValidationDigest = '16b8b889f05ebeb5684d497d49383e8e55eb3634cee2f9a023dcab68cbf64f17';
  ManifestDigest = 'bcc394143f1886048ae20d12caaf085498db7ad8323d988a5fffb116a7611d13';
  CorpusRevision = 'v6-90000000';
  CacheSize = 512;
  ReplayCount = 32;
  ReceiptHeader = 'index'#9'start'#9'prompt_hex'#9'output_hex'#9'ms'#9'island_bytes' +
    #9'cloud_bytes'#9'cloud_limited'#9'search_limited'#9'suffix4'#9'suffix8'#9'suffix16' +
    #9'order_used'#9'expected_count'#9'total'#9 + TraceHeader;

type
  TTrainingStream = class(TFileStream)
  public
    function Read(var ABuffer; ACount: Integer): Integer; override;
  end;

  TExperiment = record
    Name: String;
    Root: String;
    Revision: String;
    Prompts: TMuseSpans;
    Reference: RawByteString;
    Counts: TSuffixCounts;
    Options: TGenerationOptions;
    IsCorpus: Boolean;
  end;

  TRunTotals = record
    Results: array[0..2] of TPairedResults;
    Missing: Integer;
    Empty: Integer;
    LookupLimited: Integer;
    CloudLimited: Integer;
    SearchLimited: Integer;
    OutputBytes: QWord;
    ReadBytes: QWord;
    Elapsed: QWord;
  end;

function TTrainingStream.Read(var ABuffer; ACount: Integer): Integer;
var
  LAvailable: Int64;
begin
  LAvailable := TrainingSize - Position;
  if LAvailable <= 0 then
  begin
    Exit(0);
  end;
  if ACount > LAvailable then
  begin
    ACount := Integer(LAvailable);
  end;
  Result := inherited Read(ABuffer, ACount);
end;

function HexBytes(const ABytes: RawByteString): String;
var
  LIndex: Integer;
begin
  Result := '';
  for LIndex := 1 to Length(ABytes) do
  begin
    Result := Result + IntToHex(Byte(ABytes[LIndex]), 2);
  end;
end;

function ReadVerified(const AStream: TStream; const ASize: Integer;
  const ADigest: String): RawByteString;
var
  LHash: TSHA256;
  LDigest: AnsiString;
begin
  SetLength(Result, ASize);
  AStream.ReadBuffer(Result[1], ASize);
  LHash.Init;
  LHash.Update(@Result[1], ASize);
  LHash.Final;
  LHash.OutputHexa(LDigest);
  if LowerCase(LDigest) <> ADigest then
  begin
    raise EReadError.Create('Unexpected corpus digest at end offset ' +
      IntToStr(AStream.Position));
  end;
end;

procedure PrepareCorpus(var ARun: TExperiment; const AFileName, ARoot: String);
var
  LStream: TFileStream;
  LTraining: RawByteString;
  LValidation: RawByteString;
  LStart: Integer;
  LIndex: Integer;
begin
  ARun.Name := 'enwik8';
  ARun.IsCorpus := True;
  ARun.Root := ARoot;
  ARun.Revision := CorpusRevision;
  LStream := TFileStream.Create(AFileName, fmOpenRead or fmShareDenyWrite);
  try
    LTraining := ReadVerified(LStream, TrainingSize, TrainingDigest);
    LValidation := ReadVerified(LStream, ValidationSize, ValidationDigest);
  finally
    LStream.Free;
  end;
  WriteLn('train-sha256=', TrainingDigest, ' validation-sha256=', ValidationDigest);
  SetLength(ARun.Prompts, ValidationCount);
  SetLength(ARun.Reference, ValidationCount);
  for LIndex := 0 to ValidationCount - 1 do
  begin
    LStart := PromptStart(LIndex) - TrainingSize + 1;
    ARun.Prompts[LIndex] := Copy(LValidation, LStart, VisibleBytes);
    ARun.Reference[LIndex + 1] := LValidation[LStart + VisibleBytes];
  end;
  ARun.Counts := TSuffixCounts.Create(ARun.Prompts);
  ARun.Counts.Observe(LTraining);
end;

procedure PrepareControls(var ARun: TExperiment; const ABinary: Boolean;
  const ADirectory: String);
var
  LTraining: TMuseSpans;
  LSources: array of TLearningSource;
  LIndex: Integer;
  LResult: TLearningResult;
  LClouds: TCloudLearnStats;
  LModel: TMuseModel;
  LError: String;
begin
  if ABinary then
  begin
    ARun.Name := 'binary';
  end
  else
  begin
    ARun.Name := 'structured';
  end;
  ARun.Root := IncludeTrailingPathDelimiter(ADirectory) + ARun.Name;
  ARun.Revision := 'controls-v2';
  BuildControls(ABinary, LTraining, ARun.Prompts, ARun.Reference);
  ARun.Counts := TSuffixCounts.Create(ARun.Prompts);
  SetLength(LSources, Length(LTraining));
  try
    for LIndex := 0 to High(LTraining) do
    begin
      ARun.Counts.Observe(LTraining[LIndex]);
      LSources[LIndex].ContentId := 'record-' + IntToStr(LIndex);
      LSources[LIndex].Selected := True;
      LSources[LIndex].Stream := TMemoryStream.Create;
      LSources[LIndex].Stream.WriteBuffer(LTraining[LIndex][1], Length(LTraining[LIndex]));
      LSources[LIndex].Stream.Position := 0;
    end;
    LModel := LearnModel(LSources, DefaultLearningLimits, DefaultCloudLearnOptions,
      LResult, LClouds);
    for LIndex := 0 to High(LTraining) do
    begin
      if LResult.SourceLengths[LIndex] <> Length(LTraining[LIndex]) then
      begin
        raise EReadError.Create('Incomplete training record');
      end;
    end;
    WriteLn('source=', ARun.Name, ' training-records=', Length(LTraining),
      ' selected-bytes=', LResult.SelectedBytes, ' learner=', LearningVersion,
      ' evidence-bytes=', LResult.EvidenceBytes, ' cloud-scratch=', LClouds.ScratchBytes);
    if not ForceDirectories(ARun.Root) or
      not TArgoWriter.WriteModel(ARun.Root, ARun.Name, ARun.Revision, LModel, LError) then
    begin
      raise EWriteError.Create('Cannot write control revision ' + LError);
    end;
  finally
    for LIndex := 0 to High(LSources) do
    begin
      LSources[LIndex].Stream.Free;
    end;
  end;
end;

procedure VerifyStore(const ARun: TExperiment; const AStore: TArgoStore);
var
  LRefs: TArgoArtifactReferences;
  LRef: TArgoArtifactReference;
  LError: String;
  LDigest: String;
  LSize: Int64;
begin
  if AStore.OpenStatus <> rsReady then
  begin
    raise EReadError.Create(AStore.LastError);
  end;
  if TArgoWriter.ListRevisionObjects(ARun.Root, ARun.Revision, LRefs, LError) <> rsReady then
  begin
    raise EReadError.Create(LError);
  end;
  LDigest := '';
  LSize := 0;
  for LRef in LRefs do
  begin
    Inc(LSize, LRef.Size);
    if LRef.Kind = aokManifest then
    begin
      LDigest := LRef.Digest;
    end;
  end;
  if (LDigest = '') or (ARun.IsCorpus and (LDigest <> ManifestDigest)) then
  begin
    raise EReadError.Create('Unexpected Argo manifest ' + LDigest);
  end;
  if AStore.FullValidation(LError) <> rsReady then
  begin
    raise EReadError.Create(LError);
  end;
  WriteLn('revision=', ARun.Revision, ' manifest=', LDigest, ' argo-bytes=', LSize,
    ' objects=', Length(LRefs), ' islands=', AStore.IslandCount, ' clouds=', AStore.CloudCount);
end;

procedure TrainCorpus(const AFileName, ARoot: String);
var
  LSource: TLearningSource;
  LLimits: TLearningLimits;
  LOptions: TCloudLearnOptions;
  LResult: TLearningResult;
  LStats: TCloudLearnStats;
  LModel: TMuseModel;
  LRun: TExperiment;
  LReader: TArgoStore;
  LError: String;
  LStart: QWord;
begin
  LLimits := DefaultLearningLimits;
  LLimits.Workers := 4;
  LOptions := DefaultCloudLearnOptions;
  LOptions.Workers := 4;
  LSource := Default(TLearningSource);
  LSource.Selected := True;
  LSource.ContentId := 'enwik8-train';
  LSource.Stream := TTrainingStream.Create(AFileName, fmOpenRead or fmShareDenyWrite);
  LStart := GetTickCount64;
  try
    LModel := LearnModel([LSource], LLimits, LOptions, LResult, LStats);
  finally
    LSource.Stream.Free;
  end;
  if (LResult.SelectedBytes <> TrainingSize) or (Length(LResult.SourceDigests) <> 1) or
    (LResult.SourceDigests[0] <> TrainingDigest) then
  begin
    raise EReadError.Create('Training range or training digest mismatch');
  end;
  WriteLn('learner=', LearningVersion, ' train-ms=', GetTickCount64 - LStart,
    ' train-sha256=', LResult.SourceDigests[0], ' selected-bytes=', LResult.SelectedBytes,
    ' pruned-spans=', LResult.PrunedEvidence, ' pruned-links=', LResult.PrunedLinks,
    ' evidence-bytes=', LResult.EvidenceBytes, ' cloud-scratch=', LStats.ScratchBytes);
  Flush(Output);
  LRun := Default(TExperiment);
  LRun.IsCorpus := True;
  LRun.Revision := CorpusRevision;
  LRun.Root := ARoot;
  if not TArgoWriter.WriteModel(ARoot, 'enwik8', CorpusRevision, LModel, LError) then
  begin
    raise EWriteError.Create(LError);
  end;
  LReader := TArgoStore.Create(ARoot, CorpusRevision, CacheSize);
  try
    VerifyStore(LRun, LReader);
  finally
    LReader.Free;
  end;
  WriteLn('train-publish-verify-ms=', GetTickCount64 - LStart);
end;

procedure Report(const ARun: TExperiment; const ATotals: TRunTotals);
var
  LIndex: Integer;
  LResult: TPairedResults;
begin
  WriteLn('source=', ARun.Name, ' n=', Length(ARun.Prompts),
    ' missing=', ATotals.Missing, ' empty=', ATotals.Empty,
    ' lookup-limited=', ATotals.LookupLimited, ' cloud-limited=', ATotals.CloudLimited,
    ' search-limited=', ATotals.SearchLimited, ' output-bytes=', ATotals.OutputBytes,
    ' read-bytes=', ATotals.ReadBytes, ' generate-ms=', ATotals.Elapsed);
  for LIndex := Low(Orders) to High(Orders) do
  begin
    LResult := ATotals.Results[LIndex];
    Write('source=', ARun.Name, ' order=', Orders[LIndex],
      ' muse=', LResult.Both + LResult.MuseOnly,
      ' suffix=', LResult.Both + LResult.SuffixOnly,
      ' both=', LResult.Both, ' muse-only=', LResult.MuseOnly,
      ' suffix-only=', LResult.SuffixOnly,
      ' neither=', LResult.Samples - LResult.Both - LResult.MuseOnly - LResult.SuffixOnly,
      ' suffix-bpb=', LResult.Bits / LResult.Samples:0:6,
      ' delta-pp=', LResult.Difference * 100:0:3);
    if ARun.IsCorpus then
    begin
      Write(' ci95-pp=[', (LResult.Difference - LResult.Margin) * 100:0:3,
        ',', (LResult.Difference + LResult.Margin) * 100:0:3, ']');
    end;
    WriteLn;
  end;
end;

procedure Compare(const ARun: TExperiment; const AReader, ATrace: TArgoStore;
  var AFile: TextFile);
var
  LIndex: Integer;
  LOffset: Integer;
  LOrder: Integer;
  LExpected: Byte;
  LPrompt: RawByteString;
  LReply: TReplyGraph;
  LEstimate: TByteEstimate;
  LStats: TArgoReadStats;
  LStart: QWord;
  LTime: QWord;
  LHit: Boolean;
  LTotals: TRunTotals;
  LCold: QWord;
  LSaved: array[0..ReplayCount - 1] of TReplyGraph;
begin
  WriteLn(AFile, ReceiptHeader);
  LTotals := Default(TRunTotals);
  LCold := 0;
  AReader.ClearCache;
  for LIndex := 0 to High(ARun.Prompts) do
  begin
    LPrompt := ARun.Prompts[LIndex];
    LOffset := -1;
    if ARun.IsCorpus then
    begin
      LOffset := PromptStart(LIndex);
    end;
    AReader.ResetStats;
    LStart := GetTickCount64;
    LReply := Generate(AReader, LPrompt, nil, ARun.Options);
    LTime := GetTickCount64 - LStart;
    LStats := AReader.Stats;
    Inc(LTotals.Elapsed, LTime);
    Inc(LTotals.ReadBytes, LStats.BytesRead + LStats.CloudBytesRead);
    Inc(LTotals.OutputBytes, Length(LReply.Output));
    Inc(LTotals.Missing, Ord(not LReply.HasCandidate));
    Inc(LTotals.Empty, Ord(LReply.HasCandidate and (LReply.Output = '')));
    Inc(LTotals.LookupLimited, Ord(LReply.Diagnostics.LookupLimited));
    Inc(LTotals.CloudLimited, Ord(LReply.CloudLimited));
    Inc(LTotals.SearchLimited, Ord(LReply.Diagnostics.SearchLimited));
    LExpected := Byte(ARun.Reference[LIndex + 1]);
    LHit := LReply.HasCandidate and (LReply.Output <> '') and (Byte(LReply.Output[1]) = LExpected);
    Write(AFile, LIndex, #9, LOffset, #9, HexBytes(LPrompt), #9, HexBytes(LReply.Output),
      #9, LTime, #9, LStats.BytesRead, #9, LStats.CloudBytesRead, #9,
      Ord(LReply.CloudLimited), #9, Ord(LReply.Diagnostics.SearchLimited));
    for LOrder := Low(Orders) to High(Orders) do
    begin
      LEstimate := Estimate(ARun.Counts, LPrompt, Orders[LOrder], LExpected);
      LTotals.Results[LOrder].Observe(LHit, LEstimate.Winner = LExpected, LEstimate.Bits);
      Write(AFile, #9, IntToHex(LEstimate.Winner, 2));
    end;
    WriteLn(AFile, #9, LEstimate.Order, #9, LEstimate.Support, #9, LEstimate.Total, #9,
      TracePrediction(ATrace, LPrompt, LExpected, ARun.Options, LReply));
    if LIndex < ReplayCount then
    begin
      LSaved[LIndex] := LReply;
      Inc(LCold, LStats.BytesRead + LStats.CloudBytesRead);
    end;
    if (LIndex + 1) mod RegionSize = 0 then
    begin
      WriteLn('completed=', LIndex + 1, ' generate-ms=', LTotals.Elapsed);
      Flush(Output);
      Flush(AFile);
    end;
  end;
  Report(ARun, LTotals);
  AReader.ResetStats;
  for LIndex := 0 to ReplayCount - 1 do
  begin
    LReply := Generate(AReader, ARun.Prompts[LIndex], nil, ARun.Options);
    if (LReply.Output <> LSaved[LIndex].Output) or
      (LReply.Reason <> LSaved[LIndex].Reason) or
      (LReply.HasCandidate <> LSaved[LIndex].HasCandidate) then
    begin
      raise EInvalidOpException.Create('Replay changed at index ' + IntToStr(LIndex));
    end;
  end;
  LStats := AReader.Stats;
  WriteLn('replay=', ReplayCount, ' cold-start-batch-bytes=', LCold,
    ' retained-cache-batch-bytes=', LStats.BytesRead + LStats.CloudBytesRead);
end;

procedure Run(const AMode, ADirectory: String; const AIslands: Integer);
var
  LRun: TExperiment;
  LReader: TArgoStore;
  LTrace: TArgoStore;
  LOutput: TextFile;
  LStart: QWord;
begin
  LRun := Default(TExperiment);
  LStart := GetTickCount64;
  LRun.Options := BaselineGenerationOptions;
  LRun.Options.Lookup.Islands := AIslands;
  LRun.Options.CloudLookup := DefaultCloudLookupLimits;
  if AIslands = 16 then
  begin
    LRun.Options.CloudLookup.Clouds := 1;
  end;
  try
    if AMode = 'enwik8' then
    begin
      PrepareCorpus(LRun, ParamStr(3), ParamStr(4));
    end
    else
    begin
      PrepareControls(LRun, AMode = 'binary', ADirectory);
    end;
    WriteLn('protocol=p01-v1 source=', LRun.Name, ' seed=', LRun.Options.Seed,
      ' island-limit=', AIslands, ' cloud-limit=', LRun.Options.CloudLookup.Clouds,
      ' cache=', CacheSize, ' prepare-ms=', GetTickCount64 - LStart);
    LReader := TArgoStore.Create(LRun.Root, LRun.Revision, CacheSize);
    try
      VerifyStore(LRun, LReader);
      LTrace := TArgoStore.Create(LRun.Root, LRun.Revision, CacheSize);
      try
        if LTrace.OpenStatus <> rsReady then
        begin
          raise EReadError.Create(LTrace.LastError);
        end;
        AssignFile(LOutput, IncludeTrailingPathDelimiter(ADirectory) + LRun.Name + '.tsv');
        Rewrite(LOutput);
        try
          Flush(Output);
          Compare(LRun, LReader, LTrace, LOutput);
        finally
          CloseFile(LOutput);
        end;
      finally
        LTrace.Free;
      end;
    finally
      LReader.Free;
    end;
  finally
    LRun.Counts.Free;
  end;
  WriteLn('total-ms=', GetTickCount64 - LStart);
end;

procedure AuditReceipt(const ARun: TExperiment; const AFileName: String);
const
  CStages: array[0..5] of String = ('hit', 'selection', 'tier', 'lookup', 'no-model-link', 'reader');
var
  LFile: TextFile;
  LLine: String;
  LFields: TStringArray;
  LIndex: Integer;
  LStage: Integer;
  LExpected: Byte;
  LOrder: Integer;
  LEstimate: TByteEstimate;
  LCounts: array[0..5] of Integer;
  LSuffixHits: array[0..5] of Integer;
  LHit: Boolean;
  LFirst: String;
begin
  FillChar(LCounts, SizeOf(LCounts), 0);
  FillChar(LSuffixHits, SizeOf(LSuffixHits), 0);
  AssignFile(LFile, AFileName);
  Reset(LFile);
  try
    ReadLn(LFile, LLine);
    if LLine <> ReceiptHeader then
    begin
      raise EReadError.Create('Unexpected prediction receipt header');
    end;
    for LIndex := 0 to High(ARun.Prompts) do
    begin
      ReadLn(LFile, LLine);
      LFields := LLine.Split([#9]);
      LExpected := Byte(ARun.Reference[LIndex + 1]);
      if (Length(LFields) <> 33) or (LFields[0] <> IntToStr(LIndex)) or
        (LFields[1] <> IntToStr(PromptStart(LIndex))) or
        (LFields[2] <> HexBytes(ARun.Prompts[LIndex])) or
        (LFields[16] <> IntToHex(LExpected, 2)) then
      begin
        raise EReadError.Create('Unexpected input at index ' + IntToStr(LIndex));
      end;
      for LOrder := Low(Orders) to High(Orders) do
      begin
        LEstimate := Estimate(ARun.Counts, ARun.Prompts[LIndex], Orders[LOrder], LExpected);
        if LFields[9 + LOrder] <> IntToHex(LEstimate.Winner, 2) then
        begin
          raise EReadError.Create('Suffix winner mismatch at index ' + IntToStr(LIndex));
        end;
      end;
      if (LFields[12] <> IntToStr(LEstimate.Order)) or
        (LFields[13] <> UIntToStr(LEstimate.Support)) or
        (LFields[14] <> UIntToStr(LEstimate.Total)) then
      begin
        raise EReadError.Create('Suffix count mismatch at index ' + IntToStr(LIndex));
      end;
      LFirst := '-';
      if (LFields[28] = '1') and (LFields[3] <> '') then
      begin
        LFirst := Copy(LFields[3], 1, 2);
      end;
      LHit := LFirst = LFields[16];
      LStage := 0;
      while (LStage <= High(CStages)) and (CStages[LStage] <> LFields[15]) do
      begin
        Inc(LStage);
      end;
      if (LFirst <> LFields[29]) or (LStage > High(CStages)) or (LHit <> (LStage = 0)) then
      begin
        raise EReadError.Create('Outcome mismatch at index ' + IntToStr(LIndex));
      end;
      Inc(LCounts[LStage]);
      Inc(LSuffixHits[LStage], Ord(LEstimate.Winner = LExpected));
    end;
    if not Eof(LFile) then
    begin
      raise EReadError.Create('Extra prediction rows');
    end;
  finally
    CloseFile(LFile);
  end;
  WriteLn('verified-inputs=', Length(ARun.Prompts), ' receipt=', AFileName);
  for LStage := Low(CStages) to High(CStages) do
  begin
    WriteLn('stage=', CStages[LStage], ' n=', LCounts[LStage],
      ' suffix16-hits=', LSuffixHits[LStage]);
  end;
end;

procedure Audit;
var
  LRun: TExperiment;
  LIndex: Integer;
begin
  LRun := Default(TExperiment);
  try
    PrepareCorpus(LRun, ParamStr(2), '');
    for LIndex := 3 to ParamCount do
    begin
      AuditReceipt(LRun, ParamStr(LIndex));
    end;
  finally
    LRun.Counts.Free;
  end;
end;

procedure Main;
var
  LIslands: Integer;
begin
  if (ParamCount >= 3) and (ParamStr(1) = 'audit') then
  begin
    Audit;
    Exit;
  end;
  if (ParamCount < 2) or not (((ParamStr(1) = 'controls') and (ParamCount = 2)) or
    ((ParamStr(1) = 'train') and (ParamCount = 3)) or
    ((ParamStr(1) = 'enwik8') and (ParamCount = 5))) then
  begin
    raise EArgumentException.Create(
      'muse.predict controls NEW_DIR | train NEW_DIR CORPUS | ' +
      'enwik8 NEW_DIR CORPUS ARGO_ROOT 16|64|256 | audit CORPUS RECEIPT ...');
  end;
  LIslands := 64;
  if ParamStr(1) = 'enwik8' then
  begin
    LIslands := StrToInt(ParamStr(5));
    if (LIslands <> 16) and (LIslands <> 64) and (LIslands <> 256) then
    begin
      raise EArgumentException.Create('Expected an island budget of 16, 64 or 256');
    end;
  end;
  if DirectoryExists(ParamStr(2)) or not ForceDirectories(ParamStr(2)) then
  begin
    raise EWriteError.Create('Use a new output directory');
  end;
  if ParamStr(1) = 'train' then
  begin
    TrainCorpus(ParamStr(3), ParamStr(2));
  end
  else if ParamStr(1) = 'controls' then
  begin
    Run('structured', ParamStr(2), 64);
    Run('binary', ParamStr(2), 64);
  end
  else
  begin
    Run('enwik8', ParamStr(2), LIslands);
  end;
end;

begin
  Main;
end.
