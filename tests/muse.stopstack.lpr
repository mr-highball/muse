(*
Copyright (c) 2026 mr-highball
SPDX-License-Identifier: LicenseRef-Muse-NC-1.0
Muse - noncommercial research and use with attribution.
Commercial use requires written permission. See LICENSE and NOTICE.md.
*)
program MuseStopStack;

{$mode delphi}
{$H+}

uses
  {$IFDEF UNIX}
  cthreads,
  {$ENDIF}
  Classes,
  Math,
  SysUtils,
  argo.store,
  muse.bia,
  muse.checks,
  muse.clouds,
  muse.generation,
  muse.learning,
  muse.lookup,
  muse.model,
  muse.revisions,
  muse.revisions.learning,
  muse.stop.ensemble,
  muse.stop.kirchhoff,
  muse.stop.negspace,
  muse.stop.petri,
  muse.stop.pid,
  muse.stop.vacuum,
  muse.termination,
  muse.trust,
  muse.trust.learning,
  muse.trust.store;

type
  TByteMap = array[0..255] of Byte;

  TPairedCase = record
    Name: String;
    Prompt: RawByteString;
    Expected: RawByteString;
  end;
  TPairedCases = array of TPairedCase;

  TBlindEvalItem = record
    Prompt: RawByteString;
    History: RawByteString;
    Expected: RawByteString;
    IsBrief: Boolean;
  end;
  TBlindEvalItems = array of TBlindEvalItem;

  TArmSummary = record
    Exact: Integer;
    Total: Integer;
    BriefExact: Integer;
    BriefTotal: Integer;
    DetailExact: Integer;
    DetailTotal: Integer;
    MatchedBytes: Integer;
    ExpectedBytes: Integer;
    Incomplete: Integer;
    BrierSum: Double;
    BrierCount: Integer;
  end;

const
  CSkewPrompts: array[0..5] of RawByteString = (
    'Q1:', 'Q2:', 'Q3:', 'Q4:', 'Q5:', 'Q6:'
  );
  CSkewShort: array[0..5] of RawByteString = (
    '.', '!', '?', ';', '_', '~'
  );
  CSkewLong: array[0..5] of RawByteString = (
    'alpha.', 'bravo!', 'cedar?', 'delta;', 'ember_', 'frost~'
  );
  CEofPrompts: array[0..5] of RawByteString = (
    'S1>', 'S2>', 'S3>', 'S4>', 'S5>', 'S6>'
  );
  CEnsembleNames: array[0..5] of String = (
    'bia', 'vacuum', 'kirchhoff', 'pid', 'negspace', 'petri'
  );

var
  GParityHash: QWord = 14695981039346656037;

procedure MixParityByte(const AByte: Byte);
begin
  {$PUSH}{$Q-}{$R-}
  GParityHash := (GParityHash xor QWord(AByte)) * QWord(1099511628211);
  {$POP}
end;

procedure MixParityRaw(const AValue: RawByteString);
var
  LIndex: Integer;
begin
  MixParityByte(Byte(Length(AValue) and $FF));
  for LIndex := 1 to Length(AValue) do
  begin
    MixParityByte(Byte(AValue[LIndex]));
  end;
end;

procedure MixParityInt(const AValue: Int64);
var
  LShift: Integer;
  LBits: QWord;
begin
  LBits := QWord(AValue);
  for LShift := 0 to 7 do
  begin
    MixParityByte(Byte((LBits shr (LShift * 8)) and $FF));
  end;
end;

function PathJoin(const ALeft, ARight: String): String;
begin
  Result := IncludeTrailingPathDelimiter(ALeft) + ARight;
end;

function ReasonName(const AReason: TGenerationReason): String;
begin
  case AReason of
    grNoEvidence: Result := 'grNoEvidence';
    grComplete: Result := 'grComplete';
    grBudget: Result := 'grBudget';
    grContradiction: Result := 'grContradiction';
    grRepeated: Result := 'grRepeated';
    grUnavailable: Result := 'grUnavailable';
    grIncompatible: Result := 'grIncompatible';
  end;
end;

function SharedPrefixLength(const ALeft, ARight: RawByteString): Integer;
begin
  Result := 0;
  while (Result < Length(ALeft)) and (Result < Length(ARight)) and
    (ALeft[Result + 1] = ARight[Result + 1]) do
  begin
    Inc(Result);
  end;
end;

procedure AddLearningSource(var ASources: array of TLearningSource;
  var AIndex: Integer; const AId: String; const ABytes: RawByteString);
begin
  ASources[AIndex] := Default(TLearningSource);
  ASources[AIndex].ContentId := AId;
  ASources[AIndex].Selected := True;
  ASources[AIndex].Stream := TMemoryStream.Create;
  if Length(ABytes) > 0 then
  begin
    ASources[AIndex].Stream.WriteBuffer(ABytes[1], Length(ABytes));
  end;
  ASources[AIndex].Stream.Position := 0;
  Inc(AIndex);
end;

procedure FreeLearningSources(var ASources: array of TLearningSource);
var
  LIndex: Integer;
begin
  for LIndex := 0 to High(ASources) do
  begin
    FreeAndNil(ASources[LIndex].Stream);
  end;
end;

function RawToBytes(const AValue: RawByteString): TBytes;
begin
  Result := nil;
  SetLength(Result, Length(AValue));
  if Length(AValue) > 0 then
  begin
    Move(AValue[1], Result[0], Length(AValue));
  end;
end;

function MakeWfcOptions(const AIslandBudget: Integer = 128;
  const AMaxBytes: Integer = 32;
  const AMaxRounds: Integer = 32): TGenerationOptions;
begin
  Result := BaselineGenerationOptions;
  Result.Seed := 42;
  Result.Lookup.Islands := AIslandBudget;
  Result.MaxBytes := AMaxBytes;
  Result.MaxRounds := AMaxRounds;
  Result.CloudLookup := DefaultCloudLookupLimits;
  Result.CloudLookup.UseScoring := True;
  Result.CloudLookup.UseInCollapse := True;
  Result.CloudLookup.Clouds := 128;
  Result.CloudLookup.Probes := 512;
  Result.CloudLookup.Transitions := 256;
end;

function MakeEqualEnsemblePolicy(const AIncludeLearned: Boolean;
  const ASoftDirectives: Boolean = False;
  const ABiaKirchhoff: Boolean = False): TStopPolicy;
begin
  Result := Default(TStopPolicy);
  Result.AllowSoftDirectives := ASoftDirectives;
  AddEqualStoppingEnsemble(Result, AIncludeLearned, 1.0, ABiaKirchhoff);
end;

function FindCloudBySequence(const AClouds: TMuseClouds;
  const ASequence: RawByteString): Cardinal;
var
  LCloud: TMuseCloud;
begin
  Result := 0;
  for LCloud in AClouds do
  begin
    if (LCloud.Kind = ckSequence) and (LCloud.Sequence = ASequence) then
    begin
      Exit(LCloud.Id);
    end;
  end;
end;

function FindIslandIdBySpan(const AIslands: TMuseIslands;
  const ASpan: RawByteString): Cardinal;
var
  LIsland: TMuseIsland;
  LSpan: RawByteString;
begin
  Result := 0;
  for LIsland in AIslands do
  begin
    for LSpan in LIsland.Spans do
    begin
      if LSpan = ASpan then
      begin
        Exit(LIsland.Id);
      end;
    end;
  end;
end;

function CloneModelDeep(const AModel: TMuseModel): TMuseModel;
var
  LIndex: Integer;
begin
  Result := AModel;
  SetLength(Result.Islands, Length(AModel.Islands));
  for LIndex := 0 to High(AModel.Islands) do
  begin
    Result.Islands[LIndex] := AModel.Islands[LIndex];
    Result.Islands[LIndex].Spans := Copy(AModel.Islands[LIndex].Spans);
    Result.Islands[LIndex].Links := Copy(AModel.Islands[LIndex].Links);
  end;
  SetLength(Result.Clouds, Length(AModel.Clouds));
  for LIndex := 0 to High(AModel.Clouds) do
  begin
    Result.Clouds[LIndex] := AModel.Clouds[LIndex];
    Result.Clouds[LIndex].Members := Copy(AModel.Clouds[LIndex].Members);
    Result.Clouds[LIndex].Links := Copy(AModel.Clouds[LIndex].Links);
    Result.Clouds[LIndex].NegSpaces := Copy(AModel.Clouds[LIndex].NegSpaces);
    Result.Clouds[LIndex].Obligations := Copy(AModel.Clouds[LIndex].Obligations);
  end;
end;

function PublishAndOpenArgo(const ARoot, AModelId, ARevision: String;
  const AModel: TMuseModel; out AManifestDigest: String): TArgoStore;
var
  LError: String;
  LRef: TArgoArtifactReference;
  LRefs: TArgoArtifactReferences;
begin
  AManifestDigest := '';
  ForceDirectories(ARoot);
  Check(TArgoWriter.WriteModel(ARoot, AModelId, ARevision, AModel, LError),
    'Argo WriteModel failed for ' + AModelId + '/' + ARevision + ': ' + LError);
  Result := TArgoStore.Create(ARoot, ARevision, 256);
  try
    Check(Result.OpenStatus = rsReady,
      'Argo reopen failed: ' + Result.LastError);
    Check(Result.FullValidation(LError) = rsReady,
      'Argo FullValidation failed: ' + LError);
    if TArgoWriter.ListRevisionObjects(ARoot, ARevision, LRefs, LError) = rsReady then
    begin
      for LRef in LRefs do
      begin
        if LRef.Kind = aokManifest then
        begin
          AManifestDigest := LRef.Digest;
          Break;
        end;
      end;
    end;
  except
    Result.Free;
    raise;
  end;
end;

procedure FlipSingleBitInFile(const APath: String; const AOffset: Int64);
var
  LByte: Byte;
  LStream: TFileStream;
begin
  LStream := TFileStream.Create(APath, fmOpenReadWrite or fmShareExclusive);
  try
    Check((AOffset >= 0) and (AOffset < LStream.Size),
      'Tamper offset outside file: ' + APath);
    LStream.Position := AOffset;
    LStream.ReadBuffer(LByte, 1);
    LByte := LByte xor $01;
    LStream.Position := AOffset;
    LStream.WriteBuffer(LByte, 1);
  finally
    LStream.Free;
  end;
end;

procedure CopyDirRecursive(const ASrc, ADst: String);
var
  LBuf: TBytes;
  LDstFile: TFileStream;
  LInfo: TSearchRec;
  LRead: Integer;
  LSrcFile: TFileStream;
  LSrcItem: String;
  LDstItem: String;
begin
  ForceDirectories(ADst);
  if FindFirst(PathJoin(ASrc, '*'), faAnyFile, LInfo) = 0 then
  begin
    try
      repeat
        if (LInfo.Name = '.') or (LInfo.Name = '..') then
        begin
          Continue;
        end;
        LSrcItem := PathJoin(ASrc, LInfo.Name);
        LDstItem := PathJoin(ADst, LInfo.Name);
        if (LInfo.Attr and faDirectory) <> 0 then
        begin
          CopyDirRecursive(LSrcItem, LDstItem);
        end
        else
        begin
          SetLength(LBuf, 65536);
          LSrcFile := TFileStream.Create(LSrcItem, fmOpenRead or fmShareDenyWrite);
          try
            LDstFile := TFileStream.Create(LDstItem, fmCreate);
            try
              repeat
                LRead := LSrcFile.Read(LBuf[0], Length(LBuf));
                if LRead > 0 then
                begin
                  LDstFile.WriteBuffer(LBuf[0], LRead);
                end;
              until LRead = 0;
            finally
              LDstFile.Free;
            end;
          finally
            LSrcFile.Free;
          end;
        end;
      until FindNext(LInfo) <> 0;
    finally
      FindClose(LInfo);
    end;
  end;
end;

function BuildSBox(const AIndex: Integer; out AInv: TByteMap): TByteMap;
var
  LI: Integer;
  LJ: Integer;
  LState: Cardinal;
  LSwap: Byte;
begin
  for LI := 0 to 255 do
  begin
    Result[LI] := Byte(LI);
  end;
  case AIndex of
    0:
      begin
        { Identity }
      end;
    1:
      begin
        for LI := 0 to 255 do
        begin
          Result[LI] := Byte(LI xor $A5);
        end;
      end;
    2:
      begin
        for LI := 0 to 255 do
        begin
          Result[LI] := Byte(LI xor $FF);
        end;
      end;
    3:
      begin
        for LI := 0 to 255 do
        begin
          Result[LI] := Byte(((LI shl 4) or (LI shr 4)) and $FF);
        end;
      end;
  else
    LState := Cardinal((QWord($9E3779B9) xor
      ((QWord(AIndex) * QWord($85EBCA6B)) and QWord($FFFFFFFF))) and
      QWord($FFFFFFFF));
    for LI := 255 downto 1 do
    begin
      LState := Cardinal((QWord(LState) * 1664525 + 1013904223) and $FFFFFFFF);
      LJ := Integer((LState shr 16) mod Cardinal(LI + 1));
      LSwap := Result[LI];
      Result[LI] := Result[LJ];
      Result[LJ] := LSwap;
    end;
  end;
  for LI := 0 to 255 do
  begin
    AInv[Result[LI]] := Byte(LI);
  end;
end;

function ApplySBox(const AValue: RawByteString;
  const AMap: TByteMap): RawByteString;
var
  LI: Integer;
begin
  SetLength(Result, Length(AValue));
  for LI := 1 to Length(AValue) do
  begin
    Result[LI] := AnsiChar(AMap[Byte(AValue[LI])]);
  end;
end;

{ ============================================================================
  SUITE 1: Argo v4 Wire, FullValidation, Backward v2/v3 Readability,
  smIncremental == smRebuild, and S4 S-Box Permutation Invariance (16 bijections)
  ============================================================================ }

procedure CheckBackwardV2V3Read(const ARoot: String);
var
  LCloud: TMuseCloud;
  LCloudIds: TCloudIds;
  LDigest: String;
  LFound: Cardinal;
  LIsland: TMuseIsland;
  LKRead: TKirchhoffReading;
  LModel: TMuseModel;
  LOpts: TGenerationOptions;
  LPolicy: TStopPolicy;
  LReply: TReplyGraph;
  LStatsAfter: TArgoReadStats;
  LStatsBefore: TArgoReadStats;
  LStore: TArgoStore;
  LTrace: TStopTrace;
begin
  LModel := Default(TMuseModel);
  SetLength(LModel.Islands, 3);
  LModel.Islands[0].Id := 1;
  LModel.Islands[0].Spans := ['A'];
  SetLength(LModel.Islands[0].Links, 1);
  LModel.Islands[0].Links[0].Cue := 'A';
  LModel.Islands[0].Links[0].Target := 2;
  LModel.Islands[0].Links[0].Value := 'B';
  LModel.Islands[0].Links[0].Support := 8;
  LModel.Islands[0].Links[0].Stops := 0;

  LModel.Islands[1].Id := 2;
  LModel.Islands[1].Spans := ['B'];
  SetLength(LModel.Islands[1].Links, 1);
  LModel.Islands[1].Links[0].Cue := 'B';
  LModel.Islands[1].Links[0].Target := 3;
  LModel.Islands[1].Links[0].Value := 'C';
  LModel.Islands[1].Links[0].Support := 8;
  LModel.Islands[1].Links[0].Stops := 8;

  LModel.Islands[2].Id := 3;
  LModel.Islands[2].Spans := ['C'];

  SetLength(LModel.Clouds, 1);
  LModel.Clouds[0].Id := 1;
  LModel.Clouds[0].Level := 1;
  LModel.Clouds[0].Kind := ckSequence;
  LModel.Clouds[0].Sequence := 'AB';
  LModel.Clouds[0].Support := 8;
  SetLength(LModel.Clouds[0].Members, 2);
  LModel.Clouds[0].Members[0].Span := 'A';
  LModel.Clouds[0].Members[0].IslandId := 1;
  LModel.Clouds[0].Members[0].Ordinal := 0;
  LModel.Clouds[0].Members[0].Support := 8;
  LModel.Clouds[0].Members[0].Trials := 8;
  LModel.Clouds[0].Members[0].Weight := 1000000;
  LModel.Clouds[0].Members[1].Span := 'B';
  LModel.Clouds[0].Members[1].IslandId := 2;
  LModel.Clouds[0].Members[1].Ordinal := 1;
  LModel.Clouds[0].Members[1].Support := 8;
  LModel.Clouds[0].Members[1].Trials := 8;
  LModel.Clouds[0].Members[1].Weight := 1000000;
  SetLength(LModel.Clouds[0].Links, 1);
  LModel.Clouds[0].Links[0].TargetKind := tkNode;
  LModel.Clouds[0].Links[0].TargetIsland := 3;
  LModel.Clouds[0].Links[0].TargetSpan := 'C';
  LModel.Clouds[0].Links[0].Scope := clsPrompt;
  LModel.Clouds[0].Links[0].Support := 8;
  LModel.Clouds[0].Links[0].Trials := 8;
  LModel.Clouds[0].Links[0].Weight := 1000000;

  LStore := PublishAndOpenArgo(PathJoin(ARoot, 'legacy-v2v3'), 'legacy-v2v3',
    'v1', LModel, LDigest);
  try
    Check((LStore.RevisionStopCount = 0) and (LStore.RevisionContCount = 0),
      'Legacy v2/v3 manifest unexpectedly reported non-zero revision totals');
    Check(LStore.FindSpan('A', LFound) = rsReady, 'Legacy FindSpan failed');
    Check(LStore.ReadIsland(LFound, LIsland) = rsReady, 'Legacy ReadIsland failed');
    Check(LIsland.FluxLegacySynthesized and (LIsland.Flux.InFlux = 8) and
      (LIsland.Flux.OutFlux = 8),
      'Legacy v2 island did not synthesize conservative flux');
    Check(LStore.FindCloudsBySpan('A', LCloudIds) = rsReady,
      'Legacy FindCloudsBySpan failed');
    Check((Length(LCloudIds) = 1) and
      (LStore.ReadCloud(LCloudIds[0], LCloud) = rsReady),
      'Legacy ReadCloud failed');
    Check((Length(LCloud.Links) = 1) and (LCloud.Links[0].TargetKind = tkNode) and
      (Length(LCloud.NegSpaces) = 0) and (Length(LCloud.Obligations) = 0),
      'Legacy v3 cloud did not decode with zeroed v4 tails');

    { Verify 0 B warm replay on legacy v2/v3 reopen. }
    LStatsBefore := LStore.Stats;
    Check(LStore.FindSpan('A', LFound) = rsReady, 'Legacy warm FindSpan failed');
    Check(LStore.ReadIsland(LFound, LIsland) = rsReady, 'Legacy warm ReadIsland failed');
    Check(LStore.ReadCloud(LCloudIds[0], LCloud) = rsReady, 'Legacy warm ReadCloud failed');
    LStatsAfter := LStore.Stats;
    Check((LStatsAfter.BytesRead = LStatsBefore.BytesRead) and
      (LStatsAfter.CloudBytesRead = LStatsBefore.CloudBytesRead),
      'Legacy v2/v3 warm replay incurred unexpected disk I/O');

    { Kirchhoff skips legacy synthesized flux cleanly; equal ensemble completes. }
    LOpts := MakeWfcOptions(64, 16, 16);
    LPolicy := Default(TStopPolicy);
    AddStopProvider(LPolicy, LearnedStopProvider, 1.0);
    AddStopProvider(LPolicy, KirchhoffStopProvider, 1.0);
    LReply := GenerateWithStopping(LStore, 'A', nil, LOpts, LPolicy, LTrace);
    Check(LReply.HasCandidate and (LReply.Reason = grComplete) and
      (LReply.Output = 'BC') and (Length(LTrace.Steps) >= 1) and
      (Length(LTrace.Steps[0].Votes) = 2),
      'Legacy v2/v3 Kirchhoff run failed to complete BC');
    LKRead := KirchhoffReading(LTrace.Steps[0].Votes[1]);
    Check(LKRead.Present and LKRead.LegacySkipped and
      (LKRead.Verdict = kvLegacySkipped),
      'Kirchhoff did not mark legacy v2 island as kvLegacySkipped');

    LPolicy := MakeEqualEnsemblePolicy(True);
    LReply := GenerateWithStopping(LStore, 'A', nil, LOpts, LPolicy, LTrace);
    Check(LReply.HasCandidate and (LReply.Reason = grComplete) and
      (LReply.Output = 'BC'),
      'Equal ensemble failed on legacy v2/v3 model: ' + String(LReply.Output));
    MixParityRaw(LReply.Output);
    WriteLn('SUITE1-LEGACY v2v3_read=PASS warm_bytes=0 legacy_skip=PASS out=',
      LReply.Output);
  finally
    LStore.Free;
  end;
end;

procedure CheckArgoV4WireAndTamper(const ARoot: String);
var
  LBad: TMuseModel;
  LCloud: TMuseCloud;
  LCloudPackPath: String;
  LCloudStats: TCloudLearnStats;
  LDigest: String;
  LError: String;
  LFound: Cardinal;
  LHasNeg: Boolean;
  LHasOblig: Boolean;
  LHasVac: Boolean;
  LIdx: Integer;
  LIsland: TMuseIsland;
  LIslandPath: String;
  LIslandRes: TLearningResult;
  LJ: Integer;
  LLimits: TLearningLimits;
  LLink: TCloudLink;
  LModel: TMuseModel;
  LNegCloudIdx: Integer;
  LRef: TArgoArtifactReference;
  LRefs: TArgoArtifactReferences;
  LSources: array of TLearningSource;
  LStatsAfter: TArgoReadStats;
  LStatsBefore: TArgoReadStats;
  LStore: TArgoStore;
  LTamperDir: String;
  LTamperStore: TArgoStore;
  LVacCloudIdx: Integer;
  LVacLinkIdx: Integer;
  LV4Dir: String;
begin
  SetLength(LSources, 2 * 6 + 10 + 2 * 6 + 12);
  LIdx := 0;
  try
    for LJ := 1 to 6 do
    begin
      AddLearningSource(LSources, LIdx, 'v4-bf-' + IntToStr(LJ),
        'BR' + RawByteString(IntToStr(10 + LJ)));
      AddLearningSource(LSources, LIdx, 'v4-bt-' + IntToStr(LJ), 'S1>ok');
    end;
    for LJ := 1 to 10 do
    begin
      AddLearningSource(LSources, LIdx, 'v4-sep-' + IntToStr(LJ),
        'NV' + RawByteString(IntToStr(100 + LJ)));
    end;
    for LJ := 1 to 6 do
    begin
      AddLearningSource(LSources, LIdx, 'v4-df-' + IntToStr(LJ),
        'DT' + RawByteString(IntToStr(10 + LJ)));
      AddLearningSource(LSources, LIdx, 'v4-dt-' + IntToStr(LJ), 'S1>ok+more!');
    end;
    for LJ := 1 to 6 do
    begin
      AddLearningSource(LSources, LIdx, 'v4-n1-' + IntToStr(LJ),
        '<a>p' + RawByteString(IntToStr(LJ)) + '</a>');
      AddLearningSource(LSources, LIdx, 'v4-n2-' + IntToStr(LJ),
        '<a><a>p' + RawByteString(IntToStr(LJ)) + '</a></a>');
    end;
    LLimits := DefaultLearningLimits;
    LLimits.MaxSpan := 16;
    LLimits.MaxDistance := 32;
    LModel := LearnModel(LSources, LLimits, DefaultCloudLearnOptions,
      LIslandRes, LCloudStats);
  finally
    FreeLearningSources(LSources);
  end;

  LHasVac := False;
  LHasNeg := False;
  LHasOblig := False;
  LVacCloudIdx := -1;
  LVacLinkIdx := -1;
  LNegCloudIdx := -1;
  for LIdx := 0 to High(LModel.Clouds) do
  begin
    for LJ := 0 to High(LModel.Clouds[LIdx].Links) do
    begin
      if LModel.Clouds[LIdx].Links[LJ].TargetKind = tkVacuum then
      begin
        LHasVac := True;
        if LVacCloudIdx < 0 then
        begin
          LVacCloudIdx := LIdx;
          LVacLinkIdx := LJ;
        end;
      end;
    end;
    if Length(LModel.Clouds[LIdx].NegSpaces) > 0 then
    begin
      LHasNeg := True;
      if LNegCloudIdx < 0 then
      begin
        LNegCloudIdx := LIdx;
      end;
    end;
    if Length(LModel.Clouds[LIdx].Obligations) > 0 then
    begin
      LHasOblig := True;
    end;
  end;
  Check(LHasVac and LHasNeg and LHasOblig and
    (LModel.RevTotalStop > 0) and (LModel.RevTotalCont > 0),
    'Argo v4 learned fixture missing one of the 5 v4 metadata layers');

  LV4Dir := PathJoin(ARoot, 'v4-wire');
  LStore := PublishAndOpenArgo(LV4Dir, 'stopstack-v4', 'v1', LModel, LDigest);
  try
    Check((LStore.RevisionStopCount = LModel.RevTotalStop) and
      (LStore.RevisionContCount = LModel.RevTotalCont) and LStore.HasClouds,
      'Argo v4 reopen did not preserve revision stop/cont totals');
    { Warm replay 0 B check on both island & cloud reads. }
    Check(LStore.FindSpan('ok', LFound) = rsReady, 'FindSpan(ok) failed');
    Check(LStore.ReadIsland(LFound, LIsland) = rsReady, 'ReadIsland(ok) failed');
    Check(not LIsland.FluxLegacySynthesized and (LIsland.Flux.InFlux > 0),
      'Argo v4 island decoded without native v4 flux');
    Check(LStore.ReadCloud(LModel.Clouds[LVacCloudIdx].Id, LCloud) = rsReady,
      'ReadCloud(vac) failed');
    LStatsBefore := LStore.Stats;
    Check(LStore.FindSpan('ok', LFound) = rsReady, 'Warm FindSpan failed');
    Check(LStore.ReadIsland(LFound, LIsland) = rsReady, 'Warm ReadIsland failed');
    Check(LStore.ReadCloud(LModel.Clouds[LVacCloudIdx].Id, LCloud) = rsReady,
      'Warm ReadCloud failed');
    LStatsAfter := LStore.Stats;
    Check((LStatsAfter.BytesRead = LStatsBefore.BytesRead) and
      (LStatsAfter.CloudBytesRead = LStatsBefore.CloudBytesRead),
      'Argo v4 warm replay read extra bytes');

    { Writer fail-closed checks across all 5 layers. }
    { 1. T2-01: tkVacuum carrying non-zero TargetIsland or TargetSpan. }
    LBad := CloneModelDeep(LModel);
    LBad.Clouds[LVacCloudIdx].Links[LVacLinkIdx].TargetIsland :=
      LBad.Islands[0].Id;
    Check(not TArgoWriter.WriteModel(PathJoin(ARoot, 'bad-t201-a'),
      'bad', 'v1', LBad, LError), 'Writer accepted tkVacuum with TargetIsland > 0');

    LBad := CloneModelDeep(LModel);
    LBad.Clouds[LVacCloudIdx].Links[LVacLinkIdx].TargetSpan := 'x';
    Check(not TArgoWriter.WriteModel(PathJoin(ARoot, 'bad-t201-b'),
      'bad', 'v1', LBad, LError), 'Writer accepted tkVacuum with TargetSpan <> ""');

    LBad := CloneModelDeep(LModel);
    LLink := Default(TCloudLink);
    LLink.TargetKind := tkNode;
    LLink.Support := 2;
    LLink.Trials := 2;
    LLink.Weight := 1000000;
    SetLength(LBad.Clouds[0].Links, Length(LBad.Clouds[0].Links) + 1);
    LBad.Clouds[0].Links[High(LBad.Clouds[0].Links)] := LLink;
    Check(not TArgoWriter.WriteModel(PathJoin(ARoot, 'bad-t201-c'),
      'bad', 'v1', LBad, LError), 'Writer accepted orphan tkNode link');

    { 2. T2-15: Kirchhoff InFlux mismatch & HeuristicLeakFlux > LeakFlux. }
    LBad := CloneModelDeep(LModel);
    Inc(LBad.Islands[0].Flux.InFlux);
    Check(not TArgoWriter.WriteModel(PathJoin(ARoot, 'bad-t215-a'),
      'bad', 'v1', LBad, LError), 'Writer accepted broken Kirchhoff conservation');

    LBad := CloneModelDeep(LModel);
    LBad.Islands[0].Flux.HeuristicLeakFlux := LBad.Islands[0].Flux.LeakFlux + 1;
    Check(not TArgoWriter.WriteModel(PathJoin(ARoot, 'bad-t215-b'),
      'bad', 'v1', LBad, LError), 'Writer accepted HeuristicLeakFlux > LeakFlux');

    { 3. T3-17: PID / CloudStop > RevTotalStop. }
    LBad := CloneModelDeep(LModel);
    LBad.Clouds[0].CloudStop := LBad.RevTotalStop + 1;
    Check(not TArgoWriter.WriteModel(PathJoin(ARoot, 'bad-t317'),
      'bad', 'v1', LBad, LError), 'Writer accepted CloudStop > RevTotalStop');

    { 4. T8-12: EofExposures > TotalExposures & NegSpace outside island mask. }
    LBad := CloneModelDeep(LModel);
    LBad.Islands[0].NegSpace.EofExposures :=
      LBad.Islands[0].NegSpace.TotalExposures + 1;
    Check(not TArgoWriter.WriteModel(PathJoin(ARoot, 'bad-t812-a'),
      'bad', 'v1', LBad, LError), 'Writer accepted EofExposures > TotalExposures');

    LBad := CloneModelDeep(LModel);
    LBad.Clouds[LNegCloudIdx].NegSpaces[0].Mask.SeenFollowers[3] :=
      LBad.Clouds[LNegCloudIdx].NegSpaces[0].Mask.SeenFollowers[3] or
      (QWord(1) shl 63);
    Inc(LBad.Clouds[LNegCloudIdx].NegSpaces[0].Mask.TotalExposures, 100);
    Check(not TArgoWriter.WriteModel(PathJoin(ARoot, 'bad-t812-b'),
      'bad', 'v1', LBad, LError), 'Writer accepted cloud NegSpace superset');

    { 5. T4-13: Self-target obligation & MaxDepth=4. }
    LBad := CloneModelDeep(LModel);
    SetLength(LBad.Clouds[0].Obligations, 1);
    LBad.Clouds[0].Obligations[0].TargetCloudId := LBad.Clouds[0].Id;
    LBad.Clouds[0].Obligations[0].Flags := CObligFlagInject;
    LBad.Clouds[0].Obligations[0].MaxDepth := 1;
    LBad.Clouds[0].Obligations[0].FulfillSupport := 2;
    Check(not TArgoWriter.WriteModel(PathJoin(ARoot, 'bad-t413-a'),
      'bad', 'v1', LBad, LError), 'Writer accepted self-target obligation');

    LBad := CloneModelDeep(LModel);
    SetLength(LBad.Clouds[0].Obligations, 1);
    LBad.Clouds[0].Obligations[0].TargetCloudId :=
      LBad.Clouds[High(LBad.Clouds)].Id;
    LBad.Clouds[0].Obligations[0].Flags := CObligFlagInject;
    LBad.Clouds[0].Obligations[0].MaxDepth := 4;
    LBad.Clouds[0].Obligations[0].FulfillSupport := 2;
    Check(not TArgoWriter.WriteModel(PathJoin(ARoot, 'bad-t413-b'),
      'bad', 'v1', LBad, LError), 'Writer accepted MaxDepth=4 obligation');

    { On-disk 1-bit tamper on both an island pack and a cloud pack -> rsDamaged. }
    Check(TArgoWriter.ListRevisionObjects(LV4Dir, 'v1', LRefs, LError) = rsReady,
      'ListRevisionObjects failed: ' + LError);
    LIslandPath := '';
    LCloudPackPath := '';
    for LRef in LRefs do
    begin
      if (LRef.Kind = aokIsland) and (LIslandPath = '') then
      begin
        LIslandPath := LRef.ObjectID + '.argo';
      end
      else if (LRef.Kind = aokCloudPack) and (LCloudPackPath = '') then
      begin
        LCloudPackPath := LRef.ObjectID + '.argo';
      end;
    end;
    Check((LIslandPath <> '') and (LCloudPackPath <> ''),
      'Published v4 revision lacked island or cloud pack objects');

    LTamperDir := PathJoin(ARoot, 'tamper-island');
    CopyDirRecursive(LV4Dir, LTamperDir);
    FlipSingleBitInFile(PathJoin(PathJoin(LTamperDir, 'objects'), LIslandPath), 12);
    LTamperStore := TArgoStore.Create(LTamperDir, 'v1', 64);
    try
      Check(LTamperStore.FullValidation(LError) = rsDamaged,
        '1-bit island tamper was not caught by FullValidation');
    finally
      LTamperStore.Free;
    end;

    LTamperDir := PathJoin(ARoot, 'tamper-cloud');
    CopyDirRecursive(LV4Dir, LTamperDir);
    FlipSingleBitInFile(PathJoin(PathJoin(LTamperDir, 'objects'), LCloudPackPath), 12);
    LTamperStore := TArgoStore.Create(LTamperDir, 'v1', 64);
    try
      Check(LTamperStore.FullValidation(LError) = rsDamaged,
        '1-bit cloud tamper was not caught by FullValidation');
    finally
      LTamperStore.Free;
    end;

    MixParityInt(LModel.RevTotalStop);
    MixParityInt(LModel.RevTotalCont);
    WriteLn('SUITE1-WIRE revStop=', LModel.RevTotalStop,
      ' revCont=', LModel.RevTotalCont,
      ' warm_bytes=0 writer_reject=10/10 disk_tamper=2/2');
  finally
    LStore.Free;
  end;
end;

procedure CheckIncrementalRebuildParity(const ARoot: String);
var
  LBatch1: TRevisionSources;
  LBuilderInc: TLearningRevisionBuilder;
  LBuilderReb: TLearningRevisionBuilder;
  LCloudOpts: TCloudLearnOptions;
  LCombined: TRevisionSources;
  LDigestInc: String;
  LDigestReb: String;
  LError: String;
  LI: Integer;
  LJ: Integer;
  LLimits: TLearningLimits;
  LModel1: TMuseModel;
  LModelInc: TMuseModel;
  LModelReb: TMuseModel;
  LStats1: TRevisionBuildStats;
  LStatsInc: TRevisionBuildStats;
  LStatsReb: TRevisionBuildStats;
  LStoreInc: TArgoStore;
  LStoreReb: TArgoStore;

  procedure AddRevSrc(var AList: TRevisionSources; const AId: String;
    const AText: RawByteString);
  var
    LP: Integer;
  begin
    LP := Length(AList);
    SetLength(AList, LP + 1);
    AList[LP].ContributionId := AId;
    AList[LP].ContentId := AId;
    AList[LP].Bytes := RawToBytes(AText);
  end;

begin
  LBatch1 := nil;
  for LI := 1 to 4 do
  begin
    AddRevSrc(LBatch1, 'inc-bf-' + IntToStr(LI),
      'BR' + RawByteString(IntToStr(10 + LI)));
    AddRevSrc(LBatch1, 'inc-bt-' + IntToStr(LI), 'S1>ok');
  end;
  for LI := 1 to 10 do
  begin
    AddRevSrc(LBatch1, 'inc-sep-' + IntToStr(LI),
      'NV' + RawByteString(IntToStr(100 + LI)));
  end;
  LCombined := Copy(LBatch1);
  for LI := 1 to 4 do
  begin
    AddRevSrc(LCombined, 'inc-df-' + IntToStr(LI),
      'DT' + RawByteString(IntToStr(20 + LI)));
    AddRevSrc(LCombined, 'inc-dt-' + IntToStr(LI), 'S1>ok+more!');
    AddRevSrc(LCombined, 'inc-gl1-' + IntToStr(LI), '<A>X');
    AddRevSrc(LCombined, 'inc-gl2-' + IntToStr(LI), 'X</A>');
  end;

  LLimits := DefaultLearningLimits;
  LLimits.MaxSpan := 16;
  LLimits.MaxDistance := 32;
  LCloudOpts := DefaultCloudLearnOptions;
  LBuilderInc := TLearningRevisionBuilder.Create(LLimits, LCloudOpts);
  LBuilderReb := TLearningRevisionBuilder.Create(LLimits, LCloudOpts);
  try
    Check(LBuilderInc.BuildModel(LBatch1, smRebuild, nil, LModel1, LStats1,
      LError), 'Incremental seed build failed: ' + LError);
    Check(LBuilderInc.BuildModel(LCombined, smIncremental, nil, LModelInc,
      LStatsInc, LError), 'smIncremental build failed: ' + LError);
    Check(LBuilderReb.BuildModel(LCombined, smRebuild, nil, LModelReb,
      LStatsReb, LError), 'smRebuild build failed: ' + LError);

    Check((LModelInc.RevTotalStop = LModelReb.RevTotalStop) and
      (LModelInc.RevTotalCont = LModelReb.RevTotalCont) and
      (Length(LModelInc.Islands) = Length(LModelReb.Islands)) and
      (Length(LModelInc.Clouds) = Length(LModelReb.Clouds)),
      'smIncremental vs smRebuild top-level counts diverged');
    for LI := 0 to High(LModelInc.Islands) do
    begin
      Check((LModelInc.Islands[LI].Flux.InFlux = LModelReb.Islands[LI].Flux.InFlux) and
        (LModelInc.Islands[LI].Flux.OutFlux = LModelReb.Islands[LI].Flux.OutFlux) and
        (LModelInc.Islands[LI].Flux.SinkFlux = LModelReb.Islands[LI].Flux.SinkFlux) and
        (LModelInc.Islands[LI].Flux.LeakFlux = LModelReb.Islands[LI].Flux.LeakFlux) and
        (LModelInc.Islands[LI].Glue.StartGlueFlux = LModelReb.Islands[LI].Glue.StartGlueFlux) and
        (LModelInc.Islands[LI].NegSpace.TotalExposures =
          LModelReb.Islands[LI].NegSpace.TotalExposures) and
        (LModelInc.Islands[LI].NegSpace.EofExposures =
          LModelReb.Islands[LI].NegSpace.EofExposures) and
        CompareMem(@LModelInc.Islands[LI].NegSpace.SeenFollowers,
          @LModelReb.Islands[LI].NegSpace.SeenFollowers, SizeOf(TByteMask256)),
        'smIncremental vs smRebuild island v4 metadata diverged');
    end;
    for LI := 0 to High(LModelInc.Clouds) do
    begin
      Check((LModelInc.Clouds[LI].CloudStop = LModelReb.Clouds[LI].CloudStop) and
        (LModelInc.Clouds[LI].CloudCont = LModelReb.Clouds[LI].CloudCont) and
        (Length(LModelInc.Clouds[LI].Links) = Length(LModelReb.Clouds[LI].Links)) and
        (Length(LModelInc.Clouds[LI].NegSpaces) = Length(LModelReb.Clouds[LI].NegSpaces)) and
        (Length(LModelInc.Clouds[LI].Obligations) =
          Length(LModelReb.Clouds[LI].Obligations)),
        'smIncremental vs smRebuild cloud metadata diverged');
      for LJ := 0 to High(LModelInc.Clouds[LI].Links) do
      begin
        Check((LModelInc.Clouds[LI].Links[LJ].TargetKind =
          LModelReb.Clouds[LI].Links[LJ].TargetKind) and
          (LModelInc.Clouds[LI].Links[LJ].Support =
          LModelReb.Clouds[LI].Links[LJ].Support) and
          (LModelInc.Clouds[LI].Links[LJ].Pid.JointStop =
          LModelReb.Clouds[LI].Links[LJ].Pid.JointStop) and
          (LModelInc.Clouds[LI].Links[LJ].Pid.JointCont =
          LModelReb.Clouds[LI].Links[LJ].Pid.JointCont),
          'smIncremental vs smRebuild cloud link diverged');
      end;
    end;

    LStoreInc := PublishAndOpenArgo(PathJoin(ARoot, 'inc-parity'),
      'inc-parity', 'v1', LModelInc, LDigestInc);
    try
      LStoreReb := PublishAndOpenArgo(PathJoin(ARoot, 'reb-parity'),
        'inc-parity', 'v1', LModelReb, LDigestReb);
      try
        Check((LDigestInc <> '') and (LDigestInc = LDigestReb),
          'smIncremental and smRebuild produced different Argo v4 manifests');
      finally
        LStoreReb.Free;
      end;
    finally
      LStoreInc.Free;
    end;
    MixParityRaw(RawByteString(LDigestInc));
    WriteLn('SUITE1-INCREMENTAL parity=PASS manifest=', LDigestInc);
  finally
    LBuilderInc.Free;
    LBuilderReb.Free;
  end;
end;

procedure CheckSBoxPermutationInvariance(const ARoot: String);
var
  LBaseCont: Int64;
  LBaseStop: Int64;
  LBaseVacLinks: Integer;
  LCloud: TMuseCloud;
  LCloudStats: TCloudLearnStats;
  LDigest: String;
  LIdx: Integer;
  LInv: TByteMap;
  LIslandRes: TLearningResult;
  LJ: Integer;
  LLimits: TLearningLimits;
  LLink: TCloudLink;
  LMap: TByteMap;
  LModel: TMuseModel;
  LOpts: TGenerationOptions;
  LPolicy: TStopPolicy;
  LReplyBrief: TReplyGraph;
  LReplyDetail: TReplyGraph;
  LSBoxIdx: Integer;
  LSources: array of TLearningSource;
  LStore: TArgoStore;
  LTraceBrief: TStopTrace;
  LTraceDetail: TStopTrace;
  LUnBrief: RawByteString;
  LUnDetail: RawByteString;
  LVacCount: Integer;
begin
  LBaseStop := -1;
  LBaseCont := -1;
  LBaseVacLinks := -1;
  LOpts := MakeWfcOptions(128, 32, 32);
  LPolicy := MakeEqualEnsemblePolicy(True);

  for LSBoxIdx := 0 to 15 do
  begin
    LMap := BuildSBox(LSBoxIdx, LInv);
    SetLength(LSources, 2 * 5 + 10 + 2 * 5);
    LIdx := 0;
    try
      for LJ := 1 to 5 do
      begin
        AddLearningSource(LSources, LIdx, 'sb-bf-' + IntToStr(LJ),
          ApplySBox('BR' + RawByteString(AnsiChar(Ord('A') + LJ)) +
          RawByteString(IntToStr(LJ)), LMap));
        AddLearningSource(LSources, LIdx, 'sb-bt-' + IntToStr(LJ),
          ApplySBox('S1>ok', LMap));
      end;
      for LJ := 1 to 10 do
      begin
        AddLearningSource(LSources, LIdx, 'sb-sep-' + IntToStr(LJ),
          ApplySBox('NV' + RawByteString(IntToStr(200 + LJ)), LMap));
      end;
      for LJ := 1 to 5 do
      begin
        AddLearningSource(LSources, LIdx, 'sb-df-' + IntToStr(LJ),
          ApplySBox('DT' + RawByteString(AnsiChar(Ord('k') + LJ)) +
          RawByteString(IntToStr(LJ)), LMap));
        AddLearningSource(LSources, LIdx, 'sb-dt-' + IntToStr(LJ),
          ApplySBox('S1>ok+more!', LMap));
      end;
      LLimits := DefaultLearningLimits;
      LLimits.MaxSpan := 16;
      LLimits.MaxDistance := 32;
      LModel := LearnModel(LSources, LLimits, DefaultCloudLearnOptions,
        LIslandRes, LCloudStats);
    finally
      FreeLearningSources(LSources);
    end;

    LVacCount := 0;
    for LCloud in LModel.Clouds do
    begin
      for LLink in LCloud.Links do
      begin
        if LLink.TargetKind = tkVacuum then
        begin
          Inc(LVacCount);
        end;
      end;
    end;
    if LSBoxIdx = 0 then
    begin
      LBaseStop := LModel.RevTotalStop;
      LBaseCont := LModel.RevTotalCont;
      LBaseVacLinks := LVacCount;
      Check(LBaseVacLinks > 0, 'S-box identity run lacked learned tkVacuum links');
    end
    else
    begin
      Check((LModel.RevTotalStop = LBaseStop) and
        (LModel.RevTotalCont = LBaseCont) and
        (LVacCount = LBaseVacLinks),
        'S-box permutation #' + IntToStr(LSBoxIdx) + ' broke structural invariance');
    end;

    LStore := PublishAndOpenArgo(PathJoin(ARoot, 'sbox-' + IntToStr(LSBoxIdx)),
      'sbox', 'v1', LModel, LDigest);
    try
      LReplyBrief := GenerateWithStopping(LStore, ApplySBox('S1>', LMap),
        [ApplySBox('BR#XYZ', LMap)], LOpts, LPolicy, LTraceBrief);
      LReplyDetail := GenerateWithStopping(LStore, ApplySBox('S1>', LMap),
        [ApplySBox('DT#XYZ', LMap)], LOpts, LPolicy, LTraceDetail);
      LUnBrief := ApplySBox(LReplyBrief.Output, LInv);
      LUnDetail := ApplySBox(LReplyDetail.Output, LInv);
      Check(LReplyBrief.HasCandidate and (LReplyBrief.Reason = grComplete) and
        (LUnBrief = 'ok'),
        'S-box #' + IntToStr(LSBoxIdx) + ' brief output mismatch: ' +
        String(LUnBrief));
      Check(LReplyDetail.HasCandidate and (LReplyDetail.Reason = grComplete) and
        (LUnDetail = 'ok+more!'),
        'S-box #' + IntToStr(LSBoxIdx) + ' detail output mismatch: ' +
        String(LUnDetail));
      MixParityRaw(LUnBrief);
      MixParityRaw(LUnDetail);
    finally
      LStore.Free;
    end;
  end;
  WriteLn('SUITE1-SBOX bijections=16/16 revStop=', LBaseStop,
    ' revCont=', LBaseCont, ' vacLinks=', LBaseVacLinks, ' parity=PASS');
end;

{ ============================================================================
  SUITE 2: All 5 Root Causes & Stress Scenarios (S1-S8) on Real Argo v4 Models
  ============================================================================ }

procedure CheckS1EofBoundaryAndCausalAblation(const ARoot: String);
var
  LBriefCloudId: Cardinal;
  LBriefHits: Integer;
  LCloud: TMuseCloud;
  LCloudStats: TCloudLearnStats;
  LDetailCloudId: Cardinal;
  LDetailHits: Integer;
  LDigest: String;
  LDisabledCount: Integer;
  LEofHistLinks: Integer;
  LFlipBrief: Integer;
  LFlipDetail: Integer;
  LIdx: Integer;
  LInt: TCloudLinkIntervention;
  LInts: array of TCloudLinkIntervention;
  LIslandRes: TLearningResult;
  LJ: Integer;
  LLimits: TLearningLimits;
  LLink: TCloudLink;
  LMaskedModel: TMuseModel;
  LModel: TMuseModel;
  LOpts: TGenerationOptions;
  LPolicy: TStopPolicy;
  LReply: TReplyGraph;
  LRestBrief: Integer;
  LRestDetail: Integer;
  LSources: array of TLearningSource;
  LStore: TArgoStore;
  LStoreAlt: TArgoStore;
  LStructFlip: Integer;
  LStructRestore: Integer;
  LTrace: TStopTrace;
  LVacPolicy: TStopPolicy;
begin
  SetLength(LSources, 6 * 2 * 6 + 10 + 6 * 2 * 5);
  LIdx := 0;
  try
    for LJ := 1 to 6 do
    begin
      for LStructFlip := 0 to 5 do
      begin
        AddLearningSource(LSources, LIdx,
          'eof-bf-' + IntToStr(LJ) + '-' + IntToStr(LStructFlip),
          'BR' + RawByteString(AnsiChar(Ord('H') + ((LJ * 3 + LStructFlip) mod 9))) +
          RawByteString(IntToStr(LJ * 10 + LStructFlip)));
        AddLearningSource(LSources, LIdx,
          'eof-bt-' + IntToStr(LJ) + '-' + IntToStr(LStructFlip),
          CEofPrompts[LStructFlip] + 'ok');
      end;
    end;
    for LJ := 1 to 10 do
    begin
      AddLearningSource(LSources, LIdx, 'eof-sep-' + IntToStr(LJ),
        'NV' + RawByteString(IntToStr(200 + LJ)));
    end;
    for LJ := 1 to 5 do
    begin
      for LStructFlip := 0 to 5 do
      begin
        AddLearningSource(LSources, LIdx,
          'eof-df-' + IntToStr(LJ) + '-' + IntToStr(LStructFlip),
          'DT' + RawByteString(AnsiChar(Ord('g') + ((LJ * 3 + LStructFlip) mod 9))) +
          RawByteString(IntToStr(LJ * 10 + LStructFlip)));
        AddLearningSource(LSources, LIdx,
          'eof-dt-' + IntToStr(LJ) + '-' + IntToStr(LStructFlip),
          CEofPrompts[LStructFlip] + 'ok+more!');
      end;
    end;
    LLimits := DefaultLearningLimits;
    LLimits.MaxSpan := 16;
    LLimits.MaxDistance := 32;
    LModel := LearnModel(LSources, LLimits, DefaultCloudLearnOptions,
      LIslandRes, LCloudStats);
  finally
    FreeLearningSources(LSources);
  end;

  LEofHistLinks := 0;
  for LCloud in LModel.Clouds do
  begin
    if (LCloud.Sequence = 'ok') or (Pos('>ok', String(LCloud.Sequence)) > 0) then
    begin
      for LLink in LCloud.Links do
      begin
        if (LLink.Scope = clsHistory) and (LLink.TargetKind = tkVacuum) then
        begin
          Inc(LEofHistLinks);
        end;
      end;
    end;
  end;
  LBriefCloudId := FindCloudBySequence(LModel.Clouds, 'BR');
  LDetailCloudId := FindCloudBySequence(LModel.Clouds, 'DT');
  Check((LEofHistLinks > 0) and (LBriefCloudId > 0) and (LDetailCloudId > 0),
    'EOF-BOUNDARY failed to learn ok_clsHistory_links > 0 and BR/DT clouds');

  LStore := PublishAndOpenArgo(PathJoin(ARoot, 's1-eof'), 's1-eof', 'v1',
    LModel, LDigest);
  try
    LPolicy := MakeEqualEnsemblePolicy(True);
    LBriefHits := 0;
    LDetailHits := 0;
    for LIdx := 0 to 5 do
    begin
      LOpts := MakeWfcOptions(128, 32, 32);
      LOpts.CloudLookup.Clouds := 256;
      LOpts.CloudLookup.Probes := 2048;
      LOpts.CloudLookup.Transitions := 512;
      LReply := GenerateWithStopping(LStore, CEofPrompts[LIdx], ['BR#XYZ'],
        LOpts, LPolicy, LTrace);
      if LReply.HasCandidate and (LReply.Reason = grComplete) and
        (LReply.Output = 'ok') then
      begin
        Inc(LBriefHits);
      end;
      LReply := GenerateWithStopping(LStore, CEofPrompts[LIdx], ['DT#XYZ'],
        LOpts, LPolicy, LTrace);
      if LReply.HasCandidate and (LReply.Reason = grComplete) and
        (LReply.Output = 'ok+more!') then
      begin
        Inc(LDetailHits);
      end;
    end;
    Check((LBriefHits = 6) and (LDetailHits = 6),
      'S1 EOF-BOUNDARY ensemble did not reach 12/12 (got brief=' +
      IntToStr(LBriefHits) + '/6 detail=' + IntToStr(LDetailHits) + '/6)');

    { Causal Intervention 1: CloudMask flips & restores DT and BR under Vacuum
      and full Equal Ensemble. }
    LVacPolicy := Default(TStopPolicy);
    AddStopProvider(LVacPolicy, LearnedStopProvider, 1.0);
    AddStopProvider(LVacPolicy, VacuumStopProvider, 1.0);
    LFlipDetail := 0;
    LRestDetail := 0;
    LFlipBrief := 0;
    LRestBrief := 0;
    for LIdx := 0 to 5 do
    begin
      LOpts := MakeWfcOptions(128, 32, 32);
      LOpts.CloudLookup.Clouds := 256;
      LOpts.CloudLookup.Probes := 2048;
      LOpts.CloudLookup.Transitions := 512;
      LOpts.CloudMask.ConditionCloudId := LDetailCloudId;
      LReply := GenerateWithStopping(LStore, CEofPrompts[LIdx], ['DT#XYZ'],
        LOpts, LVacPolicy, LTrace);
      if LReply.Output = 'ok' then
      begin
        Inc(LFlipDetail);
      end;
      LOpts.CloudMask := Default(TCloudMask);
      LReply := GenerateWithStopping(LStore, CEofPrompts[LIdx], ['DT#XYZ'],
        LOpts, LVacPolicy, LTrace);
      if LReply.Output = 'ok+more!' then
      begin
        Inc(LRestDetail);
      end;

      { Also verify query-local CloudMask of BR on full Equal Ensemble:
        unmasked BR#XYZ stops at 'ok', masking BR flips 6/6 to 'ok+more!',
        and unmasking restores 6/6 to 'ok'. }
      LOpts := MakeWfcOptions(128, 32, 32);
      LOpts.CloudLookup.Clouds := 256;
      LOpts.CloudLookup.Probes := 2048;
      LOpts.CloudLookup.Transitions := 512;
      LOpts.CloudMask.ConditionCloudId := LBriefCloudId;
      LReply := GenerateWithStopping(LStore, CEofPrompts[LIdx], ['BR#XYZ'],
        LOpts, LPolicy, LTrace);
      if LReply.Output = 'ok+more!' then
      begin
        Inc(LFlipBrief);
      end;
      LOpts.CloudMask := Default(TCloudMask);
      LReply := GenerateWithStopping(LStore, CEofPrompts[LIdx], ['BR#XYZ'],
        LOpts, LPolicy, LTrace);
      if LReply.Output = 'ok' then
      begin
        Inc(LRestBrief);
      end;
    end;
    Check((LFlipDetail = 6) and (LRestDetail = 6),
      'S1 CloudMask on Vacuum did not flip/restore 6/6 (flip=' +
      IntToStr(LFlipDetail) + ' rest=' + IntToStr(LRestDetail) + ')');
    Check((LFlipBrief = 6) and (LRestBrief = 6),
      'S1 CloudMask on Equal Ensemble did not flip/restore 6/6 (flip=' +
      IntToStr(LFlipBrief) + ' rest=' + IntToStr(LRestBrief) + ')');

    { Causal Intervention 2: Structural DisableCloudLink / RestoreCloudLink on
      DT's clsHistory links republished & reopened from Argo v4. }
    LMaskedModel := CloneModelDeep(LModel);
    LDisabledCount := 0;
    LInts := nil;
    for LIdx := 0 to High(LMaskedModel.Clouds) do
    begin
      for LJ := High(LMaskedModel.Clouds[LIdx].Links) downto 0 do
      begin
        if (LMaskedModel.Clouds[LIdx].Links[LJ].Scope = clsHistory) and
          (LMaskedModel.Clouds[LIdx].Links[LJ].ConditionCloud = LDetailCloudId) then
        begin
          if DisableCloudLink(LMaskedModel.Clouds, LMaskedModel.Clouds[LIdx].Id,
            LDetailCloudId, LMaskedModel.Clouds[LIdx].Links[LJ].TargetCloud,
            LInt) then
          begin
            SetLength(LInts, Length(LInts) + 1);
            LInts[High(LInts)] := LInt;
            Inc(LDisabledCount);
          end;
        end;
      end;
    end;
    Check(LDisabledCount > 0, 'S1 expected DT clsHistory links to disable');
    LStoreAlt := PublishAndOpenArgo(PathJoin(ARoot, 's1-eof-dis'),
      's1-eof', 'v2-disabled', LMaskedModel, LDigest);
    try
      LStructFlip := 0;
      LOpts := MakeWfcOptions(128, 32, 32);
      LOpts.CloudLookup.Clouds := 256;
      LOpts.CloudLookup.Probes := 2048;
      LOpts.CloudLookup.Transitions := 512;
      for LIdx := 0 to 5 do
      begin
        LReply := GenerateWithStopping(LStoreAlt, CEofPrompts[LIdx], ['DT#XYZ'],
          LOpts, LVacPolicy, LTrace);
        if LReply.Output = 'ok' then
        begin
          Inc(LStructFlip);
        end;
      end;
    finally
      LStoreAlt.Free;
    end;
    for LIdx := High(LInts) downto 0 do
    begin
      Check(RestoreCloudLink(LMaskedModel.Clouds, LInts[LIdx]),
        'S1 RestoreCloudLink failed');
    end;
    LStoreAlt := PublishAndOpenArgo(PathJoin(ARoot, 's1-eof-rest'),
      's1-eof', 'v3-restored', LMaskedModel, LDigest);
    try
      LStructRestore := 0;
      LOpts := MakeWfcOptions(128, 32, 32);
      LOpts.CloudLookup.Clouds := 256;
      LOpts.CloudLookup.Probes := 2048;
      LOpts.CloudLookup.Transitions := 512;
      for LIdx := 0 to 5 do
      begin
        LReply := GenerateWithStopping(LStoreAlt, CEofPrompts[LIdx], ['DT#XYZ'],
          LOpts, LVacPolicy, LTrace);
        if LReply.Output = 'ok+more!' then
        begin
          Inc(LStructRestore);
        end;
      end;
    finally
      LStoreAlt.Free;
    end;
    Check((LStructFlip = 6) and (LStructRestore = 6),
      'S1 DisableCloudLink/RestoreCloudLink did not flip/restore 6/6');

    MixParityInt(LBriefHits * 100 + LDetailHits);
    WriteLn('SUITE2-S1-EOF ok_vac_links=', LEofHistLinks,
      ' ensemble=', LBriefHits + LDetailHits, '/12',
      ' mask_flip=', LFlipBrief, '/6 mask_restore=', LRestBrief, '/6',
      ' disable_flip=', LStructFlip, '/6 disable_restore=', LStructRestore, '/6');
  finally
    LStore.Free;
  end;
end;

procedure CheckS2Skew93(const ARoot: String);
var
  LBaseWhole: Integer;
  LCloudStats: TCloudLearnStats;
  LDigest: String;
  LEnsWhole: Integer;
  LI: Integer;
  LIdx: Integer;
  LIslandRes: TLearningResult;
  LJ: Integer;
  LLimits: TLearningLimits;
  LModel: TMuseModel;
  LOpts: TGenerationOptions;
  LPidWhole: Integer;
  LPolicy: TStopPolicy;
  LReply: TReplyGraph;
  LSources: array of TLearningSource;
  LStore: TArgoStore;
  LTrace: TStopTrace;
  LTurnByte: Byte;
begin
  SetLength(LSources, 6 * 2 * 9 + 10 + 6 * 2 * 3);
  LIdx := 0;
  try
    for LJ := 1 to 9 do
    begin
      for LI := 0 to 5 do
      begin
        LTurnByte := Byte(Ord('H') + ((LJ * 5 + LI) mod 9));
        AddLearningSource(LSources, LIdx,
          'sk-bf-' + IntToStr(LJ) + '-' + IntToStr(LI),
          'BR' + RawByteString(AnsiChar(LTurnByte)) +
          RawByteString(IntToStr(LJ * 10 + LI)));
        AddLearningSource(LSources, LIdx,
          'sk-bt-' + IntToStr(LJ) + '-' + IntToStr(LI),
          CSkewPrompts[LI] + CSkewShort[LI]);
      end;
    end;
    for LJ := 1 to 10 do
    begin
      AddLearningSource(LSources, LIdx, 'sk-sep-' + IntToStr(LJ),
        'NV' + RawByteString(IntToStr(100 + LJ)));
    end;
    for LJ := 1 to 3 do
    begin
      for LI := 0 to 5 do
      begin
        LTurnByte := Byte(Ord('g') + ((LJ * 5 + LI) mod 9));
        AddLearningSource(LSources, LIdx,
          'sk-df-' + IntToStr(LJ) + '-' + IntToStr(LI),
          'DT' + RawByteString(AnsiChar(LTurnByte)) +
          RawByteString(IntToStr(LJ * 10 + LI)));
        AddLearningSource(LSources, LIdx,
          'sk-dt-' + IntToStr(LJ) + '-' + IntToStr(LI),
          CSkewPrompts[LI] + CSkewLong[LI]);
      end;
    end;
    LLimits := DefaultLearningLimits;
    LLimits.MaxSpan := 16;
    LLimits.MaxDistance := 32;
    LModel := LearnModel(LSources, LLimits, DefaultCloudLearnOptions,
      LIslandRes, LCloudStats);
  finally
    FreeLearningSources(LSources);
  end;

  LStore := PublishAndOpenArgo(PathJoin(ARoot, 's2-skew93'), 's2-skew93',
    'v1', LModel, LDigest);
  try
    LOpts := MakeWfcOptions(128, 32, 32);
    LBaseWhole := 0;
    for LI := 0 to 5 do
    begin
      LReply := Generate(LStore, CSkewPrompts[LI], ['BR#XYZ'], LOpts);
      if LReply.Output = CSkewShort[LI] then
      begin
        Inc(LBaseWhole);
      end;
      LReply := Generate(LStore, CSkewPrompts[LI], ['DT#XYZ'], LOpts);
      if LReply.Output = CSkewLong[LI] then
      begin
        Inc(LBaseWhole);
      end;
    end;

    LPolicy := MakeEqualEnsemblePolicy(True);
    LEnsWhole := 0;
    for LI := 0 to 5 do
    begin
      LReply := GenerateWithStopping(LStore, CSkewPrompts[LI], ['BR#XYZ'],
        LOpts, LPolicy, LTrace);
      if LReply.HasCandidate and (LReply.Reason = grComplete) and
        (LReply.Output = CSkewShort[LI]) then
      begin
        Inc(LEnsWhole);
      end;
      LReply := GenerateWithStopping(LStore, CSkewPrompts[LI], ['DT#XYZ'],
        LOpts, LPolicy, LTrace);
      if LReply.HasCandidate and (LReply.Reason = grComplete) and
        (LReply.Output = CSkewLong[LI]) then
      begin
        Inc(LEnsWhole);
      end;
    end;

    LPolicy := Default(TStopPolicy);
    AddStopProvider(LPolicy, LearnedStopProvider, 1.0);
    AddStopProvider(LPolicy, PidStopProvider, 1.0);
    LPidWhole := 0;
    for LI := 0 to 5 do
    begin
      LReply := GenerateWithStopping(LStore, CSkewPrompts[LI], ['BR#XYZ'],
        LOpts, LPolicy, LTrace);
      if LReply.Output = CSkewShort[LI] then
      begin
        Inc(LPidWhole);
      end;
      LReply := GenerateWithStopping(LStore, CSkewPrompts[LI], ['DT#XYZ'],
        LOpts, LPolicy, LTrace);
      if LReply.Output = CSkewLong[LI] then
      begin
        Inc(LPidWhole);
      end;
    end;
    Check((LBaseWhole = 11) and (LEnsWhole = 12),
      'S2 skew93 expected baseline=11/12 and ensemble=12/12 (got base=' +
      IntToStr(LBaseWhole) + ' ens=' + IntToStr(LEnsWhole) +
      ' pid=' + IntToStr(LPidWhole) + ')');
    MixParityInt(LBaseWhole * 100 + LEnsWhole);
    WriteLn('SUITE2-S2-SKEW93 baseline=', LBaseWhole, '/12 pid=', LPidWhole,
      '/12 ensemble=', LEnsWhole, '/12');
  finally
    LStore.Free;
  end;
end;

procedure CheckS3PairedHeaders(const ARoot: String);
const
  CCues: array[0..7] of RawByteString = (
    ' alpha_river:', ' bravo_mount:', ' cedar_ocean:', ' delta_cloud:',
    ' ember_field:', ' frost_marsh:', ' grove_ridge:', ' haven_brook:'
  );
  CShort: array[0..7] of RawByteString = (
    '1', '2', '3', '4', '5', '6', '7', '8'
  );
  CLong: array[0..7] of RawByteString = (
    '1_end', '2_end', '3_end', '4_end', '5_end', '6_end', '7_end', '8_end'
  );
var
  LBasePairs: Integer;
  LCases: TPairedCases;
  LCloudStats: TCloudLearnStats;
  LDigest: String;
  LEnsPairs: Integer;
  LI: Integer;
  LIdx: Integer;
  LIslandRes: TLearningResult;
  LJ: Integer;
  LLimits: TLearningLimits;
  LModel: TMuseModel;
  LOpts: TGenerationOptions;
  LPidPairs: Integer;
  LPolicy: TStopPolicy;
  LReplyA: TReplyGraph;
  LReplyB: TReplyGraph;
  LRev: Integer;
  LSources: array of TLearningSource;
  LStore: TArgoStore;
  LTrace: TStopTrace;
  LTraining: TMuseSpans;
  LShortHdr: AnsiChar;
  LLongHdr: AnsiChar;
  LP: Integer;
begin
  for LRev := 0 to 1 do
  begin
    LTraining := nil;
    LCases := nil;
    for LI := 0 to 7 do
    begin
      if ((LI and 1) = 0) xor (LRev = 1) then
      begin
        LShortHdr := '!';
        LLongHdr := '+';
      end
      else
      begin
        LShortHdr := '+';
        LLongHdr := '!';
      end;
      LP := Length(LTraining);
      SetLength(LTraining, LP + 14);
      for LJ := 0 to 1 do
      begin
        LTraining[LP + LJ * 2] := RawByteString(LShortHdr) +
          RawByteString(AnsiChar(Ord('a') + LJ)) + CCues[LI] + CShort[LI];
        LTraining[LP + LJ * 2 + 1] := RawByteString(LLongHdr) +
          RawByteString(AnsiChar(Ord('a') + LJ)) + CCues[LI] + CLong[LI];
      end;
      { 10 neutral majority copies make local unconditioned cues dominate
        ordinary Generate (0/8 pairs), while 0 B TIslandLink (Cue, Given)
        PID synergy lifts both PidStopProvider and Equal Ensemble to 8/8. }
      for LJ := 0 to 9 do
      begin
        LTraining[LP + 4 + LJ] := RawByteString(AnsiChar(Ord('A') + LJ)) +
          RawByteString(AnsiChar(Ord('k') + LJ)) + CCues[LI] + CLong[LI];
      end;
      LP := Length(LCases);
      SetLength(LCases, LP + 2);
      LCases[LP].Name := 'fam-' + IntToStr(LI) + '-short';
      LCases[LP].Prompt := RawByteString(LShortHdr) + 'z' + CCues[LI];
      LCases[LP].Expected := CShort[LI];
      LCases[LP + 1].Name := 'fam-' + IntToStr(LI) + '-long';
      LCases[LP + 1].Prompt := RawByteString(LLongHdr) + 'z' + CCues[LI];
      LCases[LP + 1].Expected := CLong[LI];
    end;

    SetLength(LSources, Length(LTraining));
    LIdx := 0;
    try
      for LI := 0 to High(LTraining) do
      begin
        AddLearningSource(LSources, LIdx, 'ph-' + IntToStr(LI), LTraining[LI]);
      end;
      LLimits := DefaultLearningLimits;
      LLimits.MaxSpan := 16;
      LLimits.MaxDistance := 32;
      LModel := LearnModel(LSources, LLimits, DefaultCloudLearnOptions,
        LIslandRes, LCloudStats);
    finally
      FreeLearningSources(LSources);
    end;

    LStore := PublishAndOpenArgo(PathJoin(ARoot, 's3-paired-' + IntToStr(LRev)),
      's3-paired', 'v1', LModel, LDigest);
    try
      LOpts := MakeWfcOptions(128, 64, 64);
      LBasePairs := 0;
      LPidPairs := 0;
      LEnsPairs := 0;
      for LI := 0 to 7 do
      begin
        LReplyA := Generate(LStore, LCases[LI * 2].Prompt, nil, LOpts);
        LReplyB := Generate(LStore, LCases[LI * 2 + 1].Prompt, nil, LOpts);
        if (LReplyA.Output = LCases[LI * 2].Expected) and
          (LReplyB.Output = LCases[LI * 2 + 1].Expected) then
        begin
          Inc(LBasePairs);
        end;

        LPolicy := Default(TStopPolicy);
        AddStopProvider(LPolicy, LearnedStopProvider, 1.0);
        AddStopProvider(LPolicy, PidStopProvider, 1.0);
        LReplyA := GenerateWithStopping(LStore, LCases[LI * 2].Prompt, nil,
          LOpts, LPolicy, LTrace);
        LReplyB := GenerateWithStopping(LStore, LCases[LI * 2 + 1].Prompt, nil,
          LOpts, LPolicy, LTrace);
        if LReplyA.HasCandidate and (LReplyA.Reason = grComplete) and
          (LReplyA.Output = LCases[LI * 2].Expected) and
          LReplyB.HasCandidate and (LReplyB.Reason = grComplete) and
          (LReplyB.Output = LCases[LI * 2 + 1].Expected) then
        begin
          Inc(LPidPairs);
        end;

        LPolicy := MakeEqualEnsemblePolicy(True);
        LReplyA := GenerateWithStopping(LStore, LCases[LI * 2].Prompt, nil,
          LOpts, LPolicy, LTrace);
        LReplyB := GenerateWithStopping(LStore, LCases[LI * 2 + 1].Prompt, nil,
          LOpts, LPolicy, LTrace);
        if LReplyA.HasCandidate and (LReplyA.Reason = grComplete) and
          (LReplyA.Output = LCases[LI * 2].Expected) and
          LReplyB.HasCandidate and (LReplyB.Reason = grComplete) and
          (LReplyB.Output = LCases[LI * 2 + 1].Expected) then
        begin
          Inc(LEnsPairs);
        end;
      end;
      Check((LPidPairs = 8) and (LEnsPairs = 8) and (LBasePairs < 8),
        'S3 PairedHeaders rev=' + IntToStr(LRev) +
        ' expected base<8 pid=8/8 ens=8/8 (got base=' + IntToStr(LBasePairs) +
        ' pid=' + IntToStr(LPidPairs) + ' ens=' + IntToStr(LEnsPairs) + ')');
      MixParityInt(LRev * 100 + LPidPairs * 10 + LEnsPairs);
      WriteLn('SUITE2-S3-PAIRED rev=', LRev, ' baseline=', LBasePairs,
        '/8 pid=', LPidPairs, '/8 ensemble=', LEnsPairs, '/8');
    finally
      LStore.Free;
    end;
  end;
end;

procedure CheckS4G01BackoffAndGlue(const ARoot: String);
var
  LChild: IStopState;
  LCloudStats: TCloudLearnStats;
  LDigest: String;
  LGluedSawQuarantine: Boolean;
  LI: Integer;
  LIdx: Integer;
  LIsland: TMuseIsland;
  LIslandId: Cardinal;
  LIslandRes: TLearningResult;
  LJ: Integer;
  LKProv: IStopProvider;
  LKRead: TKirchhoffReading;
  LKStep: TStopStep;
  LKVote: TStopVote;
  LLearnedPolicy: TStopPolicy;
  LLimits: TLearningLimits;
  LModel: TMuseModel;
  LModelNoFirstStop: TMuseModel;
  LOpts: TGenerationOptions;
  LPolicy: TStopPolicy;
  LReply: TReplyGraph;
  LSources: array of TLearningSource;
  LStore: TArgoStore;
  LStoreNoStop: TArgoStore;
  LTrace: TStopTrace;
begin
  { Exact G01 16-source adjacent pairs from docs/propagation.md. }
  SetLength(LSources, 16 * 8);
  LIdx := 0;
  try
    for LI := 1 to 16 do
    begin
      AddLearningSource(LSources, LIdx, 'g01-ax-' + IntToStr(LI), '<A>X');
      AddLearningSource(LSources, LIdx, 'g01-xa-' + IntToStr(LI), 'X</A>');
      AddLearningSource(LSources, LIdx, 'g01-by-' + IntToStr(LI), '<B>Y');
      AddLearningSource(LSources, LIdx, 'g01-yb-' + IntToStr(LI), 'Y</B>');
      AddLearningSource(LSources, LIdx, 'g01-sb-' + IntToStr(LI), 'Sky?b');
      AddLearningSource(LSources, LIdx, 'g01-bl-' + IntToStr(LI), 'blue');
      AddLearningSource(LSources, LIdx, 'g01-gg-' + IntToStr(LI), 'Grass?g');
      AddLearningSource(LSources, LIdx, 'g01-gr-' + IntToStr(LI), 'green');
    end;
    LLimits := DefaultLearningLimits;
    LLimits.MaxSpan := 16;
    LLimits.MaxDistance := 16;
    LModel := LearnModel(LSources, LLimits, DefaultCloudLearnOptions,
      LIslandRes, LCloudStats);
  finally
    FreeLearningSources(LSources);
  end;

  LStore := PublishAndOpenArgo(PathJoin(ARoot, 's4-g01'), 's4-g01', 'v1',
    LModel, LDigest);
  try
    { Verify G01 <A>X / X</A> StartGlueFlux >= SinkFlux > 0 on reopened island
      'X' and Kirchhoff kvGluedFragment quarantine at the Phase-1 boundary. }
    Check(LStore.FindSpan('X', LIslandId) = rsReady, 'G01 missing island X');
    Check(LStore.ReadIsland(LIslandId, LIsland) = rsReady, 'G01 ReadIsland(X) failed');
    Check((LIsland.Flux.SinkFlux > 0) and
      (LIsland.Glue.StartGlueFlux >= LIsland.Flux.SinkFlux),
      'G01 island X lacked StartGlueFlux >= SinkFlux > 0');

    LOpts := MakeWfcOptions(128, 32, 32);
    LPolicy := Default(TStopPolicy);
    AddStopProvider(LPolicy, LearnedStopProvider, 1.0);
    AddStopProvider(LPolicy, KirchhoffStopProvider, 1.0);
    LReply := GenerateWithStopping(LStore, '<A>', nil, LOpts, LPolicy, LTrace);
    Check(LReply.HasCandidate and (LReply.Reason = grComplete),
      'G01 <A> failed under Kirchhoff');
    LGluedSawQuarantine := False;
    { Evaluate KirchhoffStopProvider directly at the reopened island X boundary. }
    LKStep := Default(TStopStep);
    LKStep.SourceIslandFlux := LIsland.Flux;
    LKStep.SourceIslandGlue := LIsland.Glue;
    LKStep.SourceIslandFluxLegacy := LIsland.FluxLegacySynthesized;
    LKStep.SourceLoadedSupportSum := LIsland.Flux.OutFlux;
    LKProv := KirchhoffStopProvider;
    LKProv.Evaluate(LKStep, nil, LChild, LKVote);
    LKRead := KirchhoffReading(LKVote);
    LGluedSawQuarantine := LKRead.Present and LKRead.GluedQuarantined and
      (LKRead.Verdict = kvGluedFragment) and (LKVote.StopChance = 0.0);
    Check(LGluedSawQuarantine,
      'G01 Kirchhoff did not quarantine glued fragment X as kvGluedFragment');

    { G01 Sky?b backoff check: remove first-link stop on Sky? -> b (leaving
      empty-value links intact!) and verify grContradiction is eliminated. }
    LModelNoFirstStop := CloneModelDeep(LModel);
    for LI := 0 to High(LModelNoFirstStop.Islands) do
    begin
      for LJ := 0 to High(LModelNoFirstStop.Islands[LI].Links) do
      begin
        if (LModelNoFirstStop.Islands[LI].Links[LJ].Value = 'b') and
          (LModelNoFirstStop.Islands[LI].Links[LJ].Stops > 0) then
        begin
          LModelNoFirstStop.Islands[LI].Links[LJ].Stops := 0;
        end;
      end;
    end;
    LStoreNoStop := PublishAndOpenArgo(PathJoin(ARoot, 's4-g01-nostop'),
      's4-g01-nostop', 'v1', LModelNoFirstStop, LDigest);
    try
      { Ordinary Generate stays bit-identical to pre-v4 HEAD (Zero Default
        Disruption), while GenerateWithStopping activates T2-02 backoff past
        empty-only suffixes to eliminate grContradiction. }
      LReply := Generate(LStoreNoStop, 'Sky?', nil, LOpts);
      Check(LReply.Reason = grContradiction,
        'Ordinary Generate Sky?b baseline unexpectedly changed (reason=' +
        ReasonName(LReply.Reason) + ' out=' + String(LReply.Output) + ')');

      LLearnedPolicy := Default(TStopPolicy);
      LLearnedPolicy.Mode := smSupported;
      AddStopProvider(LLearnedPolicy, LearnedStopProvider, 1.0);
      LReply := GenerateWithStopping(LStoreNoStop, 'Sky?', nil, LOpts,
        LLearnedPolicy, LTrace);
      Check(LReply.HasCandidate and (LReply.Reason = grComplete) and
        (LReply.Output = 'blue'),
        'G01 Sky?b GenerateWithStopping backoff failed (reason=' +
        ReasonName(LReply.Reason) + ' out=' + String(LReply.Output) + ')');
      MixParityRaw(LReply.Output);

      LPolicy := MakeEqualEnsemblePolicy(True);
      LReply := GenerateWithStopping(LStoreNoStop, 'Sky?', nil, LOpts,
        LPolicy, LTrace);
      Check(LReply.HasCandidate and (LReply.Reason = grComplete) and
        (LReply.Reason <> grContradiction),
        'G01 Sky?b emitted grContradiction under equal ensemble');
      MixParityRaw(LReply.Output);
      WriteLn('SUITE2-S4-G01 sky_backoff=blue sky_out=', LReply.Output,
        ' sky_reason=', ReasonName(LReply.Reason),
        ' x_glue=', LIsland.Glue.StartGlueFlux,
        ' x_sink=', LIsland.Flux.SinkFlux,
        ' glue_quarantine=PASS');
    finally
      LStoreNoStop.Free;
    end;
  finally
    LStore.Free;
  end;
end;

procedure CheckS5ColdOodAndStep0Empty(const ARoot: String);
var
  LCloudStats: TCloudLearnStats;
  LDigest: String;
  LIdx: Integer;
  LIslandRes: TLearningResult;
  LJ: Integer;
  LLearner: TTrustLearner;
  LLimits: TLearningLimits;
  LModel: TMuseModel;
  LNegRead: TNegSpaceReading;
  LOpts: TGenerationOptions;
  LPolicy: TStopPolicy;
  LReplyEmpty: TReplyGraph;
  LReplyOod: TReplyGraph;
  LReplyUx: TReplyGraph;
  LSources: array of TLearningSource;
  LStore: TArgoStore;
  LTraceEmpty: TStopTrace;
  LTraceOod: TStopTrace;
  LTraceUx: TStopTrace;
begin
  SetLength(LSources, 8 + 2 * 5 + 10 + 2 * 5);
  LIdx := 0;
  try
    for LJ := 1 to 8 do
    begin
      AddLearningSource(LSources, LIdx, 'empty-' + IntToStr(LJ), 'E:');
    end;
    for LJ := 1 to 5 do
    begin
      AddLearningSource(LSources, LIdx, 'ood-bf-' + IntToStr(LJ),
        'BR' + RawByteString(AnsiChar(Ord('A') + LJ)) +
        RawByteString(IntToStr(LJ)));
      AddLearningSource(LSources, LIdx, 'ood-bt-' + IntToStr(LJ), 'S1>ok');
    end;
    for LJ := 1 to 10 do
    begin
      AddLearningSource(LSources, LIdx, 'ood-sep-' + IntToStr(LJ),
        'NV' + RawByteString(IntToStr(100 + LJ)));
    end;
    for LJ := 1 to 5 do
    begin
      AddLearningSource(LSources, LIdx, 'ood-df-' + IntToStr(LJ),
        'DT' + RawByteString(AnsiChar(Ord('k') + LJ)) +
        RawByteString(IntToStr(LJ)));
      AddLearningSource(LSources, LIdx, 'ood-dt-' + IntToStr(LJ), 'S1>ok+more!');
    end;
    LLimits := DefaultLearningLimits;
    LLimits.MaxSpan := 16;
    LLimits.MaxDistance := 32;
    LModel := LearnModel(LSources, LLimits, DefaultCloudLearnOptions,
      LIslandRes, LCloudStats);
  finally
    FreeLearningSources(LSources);
  end;

  LStore := PublishAndOpenArgo(PathJoin(ARoot, 's5-ood-empty'),
    's5-ood-empty', 'v1', LModel, LDigest);
  try
    LOpts := MakeWfcOptions(128, 32, 32);
    LPolicy := MakeEqualEnsemblePolicy(True);

    { Cold OOD prompts XX? and UX> -> grNoEvidence, 0% false grComplete. }
    LReplyOod := GenerateWithStopping(LStore, 'XX?', ['UX#999'], LOpts,
      LPolicy, LTraceOod);
    Check((not LReplyOod.HasCandidate) and (LReplyOod.Reason = grNoEvidence),
      'S5 cold OOD XX? did not emit grNoEvidence');

    { Unseen history UX#999 on S1> -> NegativeSpace abstains (Confidence=0). }
    LPolicy := Default(TStopPolicy);
    AddStopProvider(LPolicy, LearnedStopProvider, 1.0);
    AddStopProvider(LPolicy, NegativeSpaceStopProvider, 1.0);
    LReplyUx := GenerateWithStopping(LStore, 'S1>', ['UX#999'], LOpts,
      LPolicy, LTraceUx);
    Check(LReplyUx.HasCandidate and (Length(LTraceUx.Steps) > 0),
      'S5 UX trace was empty');
    LNegRead := NegSpaceReading(LTraceUx.Steps[High(LTraceUx.Steps)].Votes[1]);
    Check(LNegRead.Present and (LNegRead.SourceCloudId = 0),
      'S5 unseen history UX#999 falsely matched a cloud NegSpace');

    { Valid step-0 empty reply E: -> "" emits grComplete AND earns trust credit. }
    LPolicy := MakeEqualEnsemblePolicy(True);
    LReplyEmpty := GenerateWithStopping(LStore, 'E:', nil, LOpts, LPolicy,
      LTraceEmpty);
    Check(LReplyEmpty.HasCandidate and (LReplyEmpty.Output = '') and
      (LReplyEmpty.Reason = grComplete),
      'S5 E: -> "" failed to emit HasCandidate=True, Output="", grComplete');

    LLearner := TTrustLearner.Create(LStore);
    try
      LLearner.LearnWindow('E:', '', nil, LOpts, LPolicy, False);
      Check(LLearner.Decisions = 0,
        'S5 censored empty window falsely earned trust credit');
      LLearner.LearnFrame('E:', '', nil, LOpts, LPolicy);
      Check(LLearner.Decisions > 0,
        'S5 valid step-0 empty reply did not earn TTrustLearner credit');
      MixParityInt(LLearner.Decisions);
      WriteLn('SUITE2-S5-OOD-EMPTY ood_reason=', ReasonName(LReplyOod.Reason),
        ' empty_reason=', ReasonName(LReplyEmpty.Reason),
        ' empty_decisions=', LLearner.Decisions, ' ux_cloud=',
        LNegRead.SourceCloudId);
    finally
      LLearner.Free;
    end;
  finally
    LStore.Free;
  end;
end;

procedure CheckS6S7NestingLivelockAndRepeat(const ARoot: String);
var
  LCloudStats: TCloudLearnStats;
  LDigest: String;
  LHasDepth3Oblig: Boolean;
  LI: Integer;
  LIdx: Integer;
  LIslandRes: TLearningResult;
  LJ: Integer;
  LLimits: TLearningLimits;
  LLiveModel: TMuseModel;
  LModel: TMuseModel;
  LOblig: TCloudObligation;
  LOpts: TGenerationOptions;
  LPetriPolicy: TStopPolicy;
  LPolicy: TStopPolicy;
  LRepModel: TMuseModel;
  LReply1: TReplyGraph;
  LReply2: TReplyGraph;
  LReply3: TReplyGraph;
  LReply4: TReplyGraph;
  LReplyLive: TReplyGraph;
  LReplyRep: TReplyGraph;
  LSources: array of TLearningSource;
  LStore: TArgoStore;
  LStoreLive: TArgoStore;
  LStoreRep: TArgoStore;
  LTrace: TStopTrace;
begin
  { Part A: Real learned depth 1..3 recursive nesting (<a>x</a> .. 3-deep). }
  SetLength(LSources, 4 * 3 * 2);
  LIdx := 0;
  try
    for LJ := 1 to 2 do
    begin
      for LI := 0 to 3 do
      begin
        AddLearningSource(LSources, LIdx,
          'nest1-' + IntToStr(LJ) + '-' + IntToStr(LI),
          RawByteString(AnsiChar(Ord('A') + LI)) + ':<a>x</a>');
        AddLearningSource(LSources, LIdx,
          'nest2-' + IntToStr(LJ) + '-' + IntToStr(LI),
          RawByteString(AnsiChar(Ord('A') + LI)) + ':<a><a>x</a></a>');
        AddLearningSource(LSources, LIdx,
          'nest3-' + IntToStr(LJ) + '-' + IntToStr(LI),
          RawByteString(AnsiChar(Ord('A') + LI)) + ':<a><a><a>x</a></a></a>');
      end;
    end;
    LLimits := DefaultLearningLimits;
    LLimits.MaxSpan := 16;
    LLimits.MaxDistance := 32;
    LModel := LearnModel(LSources, LLimits, DefaultCloudLearnOptions,
      LIslandRes, LCloudStats);
  finally
    FreeLearningSources(LSources);
  end;

  LHasDepth3Oblig := False;
  for LI := 0 to High(LModel.Clouds) do
  begin
    if LModel.Clouds[LI].Sequence = '<a>' then
    begin
      for LOblig in LModel.Clouds[LI].Obligations do
      begin
        if (LOblig.MaxDepth = 3) and
          ((LOblig.Flags and CObligFlagAllowSelfNest) <> 0) then
        begin
          LHasDepth3Oblig := True;
        end;
      end;
    end;
  end;
  Check(LHasDepth3Oblig,
    'S6 real nested corpus did not learn depth-3 self-nesting obligation on <a>');

  LStore := PublishAndOpenArgo(PathJoin(ARoot, 's6-nesting'), 's6-nesting',
    'v1', LModel, LDigest);
  try
    LOpts := MakeWfcOptions(128, 32, 32);
    LOpts.CloudLookup.Clouds := 2048;
    LOpts.CloudLookup.Probes := 16384;
    LOpts.CloudLookup.Transitions := 4096;
    LPolicy := MakeEqualEnsemblePolicy(True);
    LReply1 := GenerateWithStopping(LStore, 'A:<a>x', nil, LOpts, LPolicy, LTrace);
    LReply2 := GenerateWithStopping(LStore, 'A:<a><a>x', nil, LOpts, LPolicy, LTrace);
    LReply3 := GenerateWithStopping(LStore, 'A:<a><a><a>x', nil, LOpts, LPolicy, LTrace);
    LReply4 := GenerateWithStopping(LStore, 'A:<a><a><a><a>x', nil, LOpts, LPolicy, LTrace);

    Check(LReply1.HasCandidate and (LReply1.Reason = grComplete) and
      (LReply1.Output = '</a>'),
      'S6 depth-1 nesting failed: ' + String(LReply1.Output) +
      ' (' + ReasonName(LReply1.Reason) + ')');
    Check(LReply2.HasCandidate and (LReply2.Reason = grComplete) and
      (LReply2.Output = '</a></a>'),
      'S6 depth-2 nesting failed: ' + String(LReply2.Output) +
      ' (' + ReasonName(LReply2.Reason) + ')');
    Check(LReply3.HasCandidate and (LReply3.Reason = grComplete) and
      (LReply3.Output = '</a></a></a>'),
      'S6 depth-3 nesting failed: ' + String(LReply3.Output) +
      ' (' + ReasonName(LReply3.Reason) + ')');
    Check((LReply4.Reason = grBudget) and
      (LReply4.Diagnostics.Budget = gbExtent),
      'S6 depth-4 nesting did not fail closed with grBudget/gbExtent (got ' +
      ReasonName(LReply4.Reason) + ')');
  finally
    LStore.Free;
  end;

  { Part B: Petri T-invariant livelock on reopened Argo v4 -> grRepeated. }
  LLiveModel := Default(TMuseModel);
  SetLength(LLiveModel.Islands, 4);
  LLiveModel.Islands[0].Id := 1;
  LLiveModel.Islands[0].Spans := ['O1'];
  SetLength(LLiveModel.Islands[0].Links, 1);
  LLiveModel.Islands[0].Links[0].Cue := 'O1';
  LLiveModel.Islands[0].Links[0].Target := 2;
  LLiveModel.Islands[0].Links[0].Value := 'p';
  LLiveModel.Islands[0].Links[0].Support := 8;
  LLiveModel.Islands[0].Flux.InFlux := 8;
  LLiveModel.Islands[0].Flux.OutFlux := 8;
  RecordFollowerByte(LLiveModel.Islands[0].NegSpace, Byte('p'), 8);

  LLiveModel.Islands[1].Id := 2;
  LLiveModel.Islands[1].Spans := ['p'];
  SetLength(LLiveModel.Islands[1].Links, 1);
  LLiveModel.Islands[1].Links[0].Cue := 'p';
  LLiveModel.Islands[1].Links[0].Target := 3;
  LLiveModel.Islands[1].Links[0].Value := 'q';
  LLiveModel.Islands[1].Links[0].Support := 8;
  LLiveModel.Islands[1].Flux.InFlux := 8;
  LLiveModel.Islands[1].Flux.OutFlux := 8;
  RecordFollowerByte(LLiveModel.Islands[1].NegSpace, Byte('q'), 8);

  LLiveModel.Islands[2].Id := 3;
  LLiveModel.Islands[2].Spans := ['q'];
  SetLength(LLiveModel.Islands[2].Links, 1);
  LLiveModel.Islands[2].Links[0].Cue := 'q';
  LLiveModel.Islands[2].Links[0].Target := 2;
  LLiveModel.Islands[2].Links[0].Value := 'p';
  LLiveModel.Islands[2].Links[0].Support := 8;
  LLiveModel.Islands[2].Flux.InFlux := 8;
  LLiveModel.Islands[2].Flux.OutFlux := 8;
  RecordFollowerByte(LLiveModel.Islands[2].NegSpace, Byte('p'), 8);

  LLiveModel.Islands[3].Id := 4;
  LLiveModel.Islands[3].Spans := ['C1'];
  LLiveModel.Islands[3].Flux.InFlux := 8;
  LLiveModel.Islands[3].Flux.SinkFlux := 8;
  RecordEofExposure(LLiveModel.Islands[3].NegSpace, 8);

  SetLength(LLiveModel.Clouds, 2);
  LLiveModel.Clouds[0].Id := 1;
  LLiveModel.Clouds[0].Level := 1;
  LLiveModel.Clouds[0].Kind := ckSequence;
  LLiveModel.Clouds[0].Sequence := 'O1';
  LLiveModel.Clouds[0].Support := 8;
  LLiveModel.Clouds[0].CloudCont := 8;
  LLiveModel.Clouds[0].Flux.InFlux := 8;
  LLiveModel.Clouds[0].Flux.OutFlux := 8;
  SetLength(LLiveModel.Clouds[0].Members, 1);
  LLiveModel.Clouds[0].Members[0].Span := 'O1';
  LLiveModel.Clouds[0].Members[0].IslandId := 1;
  LLiveModel.Clouds[0].Members[0].Ordinal := 0;
  LLiveModel.Clouds[0].Members[0].Support := 8;
  LLiveModel.Clouds[0].Members[0].Trials := 8;
  LLiveModel.Clouds[0].Members[0].Weight := 1000000;
  SetLength(LLiveModel.Clouds[0].Obligations, 1);
  LLiveModel.Clouds[0].Obligations[0].TargetCloudId := 2;
  LLiveModel.Clouds[0].Obligations[0].Flags :=
    CObligFlagInject or CObligFlagValidatedLocal or CObligFlagValidatedBroader;
  LLiveModel.Clouds[0].Obligations[0].MaxDepth := 1;
  LLiveModel.Clouds[0].Obligations[0].MaxDelayBytes := 64;
  LLiveModel.Clouds[0].Obligations[0].FulfillSupport := 8;
  LLiveModel.Clouds[0].Obligations[0].UnfulfilledConflict := 0;

  LLiveModel.Clouds[1].Id := 2;
  LLiveModel.Clouds[1].Level := 1;
  LLiveModel.Clouds[1].Kind := ckSequence;
  LLiveModel.Clouds[1].Sequence := 'C1';
  LLiveModel.Clouds[1].Support := 8;
  LLiveModel.Clouds[1].CloudStop := 8;
  LLiveModel.Clouds[1].AcceptSupport := 8;
  LLiveModel.Clouds[1].Flux.InFlux := 8;
  LLiveModel.Clouds[1].Flux.SinkFlux := 8;
  SetLength(LLiveModel.Clouds[1].Members, 1);
  LLiveModel.Clouds[1].Members[0].Span := 'C1';
  LLiveModel.Clouds[1].Members[0].IslandId := 4;
  LLiveModel.Clouds[1].Members[0].Ordinal := 0;
  LLiveModel.Clouds[1].Members[0].Support := 8;
  LLiveModel.Clouds[1].Members[0].Trials := 8;
  LLiveModel.Clouds[1].Members[0].Weight := 1000000;
  FinalizeModelRevisionTotals(LLiveModel);

  LStoreLive := PublishAndOpenArgo(PathJoin(ARoot, 's7-livelock'),
    's7-livelock', 'v1', LLiveModel, LDigest);
  try
    LOpts := MakeWfcOptions(128, 32, 32);
    LPetriPolicy := Default(TStopPolicy);
    AddStopProvider(LPetriPolicy, LearnedStopProvider, 1.0);
    AddStopProvider(LPetriPolicy, PetriStopProvider, 1.0);
    LReplyLive := GenerateWithStopping(LStoreLive, 'O1', nil, LOpts,
      LPetriPolicy, LTrace);
    Check(LReplyLive.Reason = grRepeated,
      'S7 Petri T-invariant livelock did not yield grRepeated (got ' +
      ReasonName(LReplyLive.Reason) + ')');
  finally
    LStoreLive.Free;
  end;

  { Part C: Grounded repeat (R1>======ok) still completes cleanly under ensemble. }
  SetLength(LSources, 6);
  LIdx := 0;
  try
    for LJ := 1 to 6 do
    begin
      AddLearningSource(LSources, LIdx, 'rep-' + IntToStr(LJ), 'R1>======ok');
    end;
    LLimits := DefaultLearningLimits;
    LLimits.MaxSpan := 16;
    LLimits.MaxDistance := 32;
    LRepModel := LearnModel(LSources, LLimits, DefaultCloudLearnOptions,
      LIslandRes, LCloudStats);
  finally
    FreeLearningSources(LSources);
  end;
  LStoreRep := PublishAndOpenArgo(PathJoin(ARoot, 's7-repeat'),
    's7-repeat', 'v1', LRepModel, LDigest);
  try
    LOpts := MakeWfcOptions(128, 32, 32);
    LPolicy := MakeEqualEnsemblePolicy(True);
    LReplyRep := GenerateWithStopping(LStoreRep, 'R1>===', nil, LOpts,
      LPolicy, LTrace);
    Check(LReplyRep.HasCandidate and (LReplyRep.Reason = grComplete) and
      (LReplyRep.Output = '===ok'),
      'S7 grounded repeat regressed under equal ensemble: ' +
      String(LReplyRep.Output) + ' (' + ReasonName(LReplyRep.Reason) + ')');
    MixParityRaw(LReply1.Output + LReply2.Output + LReply3.Output +
      LReplyRep.Output);
    WriteLn('SUITE2-S6S7 d1=', LReply1.Output, ' d2=', LReply2.Output,
      ' d3=', LReply3.Output, ' d4=', ReasonName(LReply4.Reason),
      ' livelock=', ReasonName(LReplyLive.Reason),
      ' grounded_repeat=', LReplyRep.Output);
  finally
    LStoreRep.Free;
  end;
end;

procedure CheckS8CapTruncation(const ARoot: String);
var
  LDigest: String;
  LI: Integer;
  LLearner: TTrustLearner;
  LModel: TMuseModel;
  LOpts: TGenerationOptions;
  LPolicy: TStopPolicy;
  LReplyDom: TReplyGraph;
  LReplyHub: TReplyGraph;
  LStore: TArgoStore;
  LTraceDom: TStopTrace;
  LTraceHub: TStopTrace;
begin
  { Build real Argo v4 model with two hubs carrying explicit root empty links:
    - Hub 'H:' has SinkFlux=4 and OutFlux=40 across 20 target islands (2 each).
      At Lookup.Islands=1, LoadedSupportSum=0 => UnloadedOutFlux=40 >= 4
      => Kirchhoff emits sdVoidBudget => grBudget/gbLookup + BudgetSkipped > 0!
    - Hub 'D:' has SinkFlux=40 and OutFlux=10 across 10 target islands (1 each).
      At Lookup.Islands=1, SinkFlux=40 > UnloadedOutFlux=10 => kvConservedDrain
      => completes cleanly! }
  LModel := Default(TMuseModel);
  SetLength(LModel.Islands, 32);
  LModel.Islands[0].Id := 1;
  LModel.Islands[0].Spans := ['H:'];
  SetLength(LModel.Islands[0].Links, 21);
  LModel.Islands[0].Flux.InFlux := 44;
  LModel.Islands[0].Flux.OutFlux := 40;
  LModel.Islands[0].Flux.SinkFlux := 4;
  RecordEofExposure(LModel.Islands[0].NegSpace, 4);
  LModel.Islands[0].Links[0].Cue := 'H:';
  LModel.Islands[0].Links[0].Target := 1;
  LModel.Islands[0].Links[0].Value := '';
  LModel.Islands[0].Links[0].Support := 4;
  LModel.Islands[0].Links[0].Stops := 4;
  for LI := 0 to 19 do
  begin
    LModel.Islands[1 + LI].Id := Cardinal(2 + LI);
    LModel.Islands[1 + LI].Spans := [RawByteString(AnsiChar(Ord('a') + LI))];
    LModel.Islands[1 + LI].Flux.InFlux := 2;
    LModel.Islands[1 + LI].Flux.SinkFlux := 2;
    RecordEofExposure(LModel.Islands[1 + LI].NegSpace, 2);

    LModel.Islands[0].Links[1 + LI].Cue := 'H:';
    LModel.Islands[0].Links[1 + LI].Target := Cardinal(2 + LI);
    LModel.Islands[0].Links[1 + LI].Value := RawByteString(AnsiChar(Ord('a') + LI));
    LModel.Islands[0].Links[1 + LI].Support := 2;
    LModel.Islands[0].Links[1 + LI].Stops := 2;
    RecordFollowerByte(LModel.Islands[0].NegSpace, Byte(Ord('a') + LI), 2);
  end;

  LModel.Islands[21].Id := 22;
  LModel.Islands[21].Spans := ['D:'];
  SetLength(LModel.Islands[21].Links, 11);
  LModel.Islands[21].Flux.InFlux := 50;
  LModel.Islands[21].Flux.OutFlux := 10;
  LModel.Islands[21].Flux.SinkFlux := 40;
  RecordEofExposure(LModel.Islands[21].NegSpace, 40);
  LModel.Islands[21].Links[0].Cue := 'D:';
  LModel.Islands[21].Links[0].Target := 22;
  LModel.Islands[21].Links[0].Value := '';
  LModel.Islands[21].Links[0].Support := 40;
  LModel.Islands[21].Links[0].Stops := 40;
  for LI := 0 to 9 do
  begin
    LModel.Islands[22 + LI].Id := Cardinal(23 + LI);
    LModel.Islands[22 + LI].Spans := [RawByteString(AnsiChar(Ord('A') + LI))];
    LModel.Islands[22 + LI].Flux.InFlux := 1;
    LModel.Islands[22 + LI].Flux.SinkFlux := 1;
    RecordEofExposure(LModel.Islands[22 + LI].NegSpace, 1);

    LModel.Islands[21].Links[1 + LI].Cue := 'D:';
    LModel.Islands[21].Links[1 + LI].Target := Cardinal(23 + LI);
    LModel.Islands[21].Links[1 + LI].Value := RawByteString(AnsiChar(Ord('A') + LI));
    LModel.Islands[21].Links[1 + LI].Support := 1;
    LModel.Islands[21].Links[1 + LI].Stops := 1;
    RecordFollowerByte(LModel.Islands[21].NegSpace, Byte(Ord('A') + LI), 1);
  end;
  FinalizeModelRevisionTotals(LModel);

  LStore := PublishAndOpenArgo(PathJoin(ARoot, 's8-cap'), 's8-cap', 'v1',
    LModel, LDigest);
  try
    LOpts := BaselineGenerationOptions;
    LOpts.Seed := 42;
    LOpts.Lookup.Islands := 1;
    LOpts.MaxBytes := 16;
    LOpts.MaxRounds := 16;
    LOpts.CloudLookup := Default(TCloudLookupLimits);

    LPolicy := Default(TStopPolicy);
    AddStopProvider(LPolicy, LearnedStopProvider, 1.0);
    AddStopProvider(LPolicy, KirchhoffStopProvider, 1.0);
    LReplyHub := GenerateWithStopping(LStore, 'H:', nil, LOpts, LPolicy,
      LTraceHub);
    Check((LReplyHub.Reason = grBudget) and
      (LReplyHub.Diagnostics.Budget = gbLookup),
      'S8 cap-truncated hub H: did not emit grBudget/gbLookup (got ' +
      ReasonName(LReplyHub.Reason) + ')');

    { Verify TTrustLearner quarantines BudgetVoid step in BudgetSkipped > 0. }
    LLearner := TTrustLearner.Create(LStore);
    try
      LLearner.LearnFrame('H:', '', nil, LOpts, LPolicy);
      Check(LLearner.BudgetSkipped > 0,
        'S8 TTrustLearner did not record BudgetSkipped > 0 on cap-truncated hub');
      MixParityInt(LLearner.BudgetSkipped);

      LReplyDom := GenerateWithStopping(LStore, 'D:', nil, LOpts, LPolicy,
        LTraceDom);
      Check(LReplyDom.HasCandidate and (LReplyDom.Reason = grComplete),
        'S8 dominant-stop hub D: failed to complete cleanly under tight cap');
      WriteLn('SUITE2-S8-CAP hub_reason=', ReasonName(LReplyHub.Reason),
        ' budget_skipped=', LLearner.BudgetSkipped,
        ' dominant_reason=', ReasonName(LReplyDom.Reason),
        ' dominant_out=', LReplyDom.Output);
    finally
      LLearner.Free;
    end;
  finally
    LStore.Free;
  end;
end;

{ ============================================================================
  SUITE 3: Equal-Weight 6-Provider Ensemble (1.0 x 6) + Round 009 Blind Framed
  Experiment & Multi-Regime MTRUST01 Trust Specialization
  ============================================================================ }

function ScoreArm(const AReader: TMuseReader; const AItems: TBlindEvalItems;
  const AOptions: TGenerationOptions; const APolicy: TStopPolicy): TArmSummary;
var
  LErr: Double;
  LItem: TBlindEvalItem;
  LOffset: Integer;
  LReply: TReplyGraph;
  LSpan: RawByteString;
  LStep: Integer;
  LStopTarget: Integer;
  LTrace: TStopTrace;
begin
  Result := Default(TArmSummary);
  Result.Total := Length(AItems);
  for LItem in AItems do
  begin
    if LItem.IsBrief then
    begin
      Inc(Result.BriefTotal);
    end
    else
    begin
      Inc(Result.DetailTotal);
    end;
    Inc(Result.ExpectedBytes, Length(LItem.Expected));
    LReply := GenerateWithStopping(AReader, LItem.Prompt, [LItem.History],
      AOptions, APolicy, LTrace);
    if (not LReply.HasCandidate) or (LReply.Reason <> grComplete) then
    begin
      Inc(Result.Incomplete);
    end
    else if LReply.Output = LItem.Expected then
    begin
      Inc(Result.Exact);
      if LItem.IsBrief then
      begin
        Inc(Result.BriefExact);
      end
      else
      begin
        Inc(Result.DetailExact);
      end;
    end;
    Inc(Result.MatchedBytes, SharedPrefixLength(LReply.Output, LItem.Expected));

    { Compute step-level Brier loss of effective stop probability along matching
      prefix steps, including bsZeroByteVacuum boundary closures (LSpan = ''). }
    LOffset := 0;
    for LStep := 0 to High(LTrace.Steps) do
    begin
      if LStep > High(LReply.Nodes) then
      begin
        Break;
      end;
      LSpan := LReply.Nodes[LStep].Value;
      if LSpan = '' then
      begin
        LStopTarget := Ord(LOffset = Length(LItem.Expected));
        LErr := LTrace.Steps[LStep].Effective - Double(LStopTarget);
        Result.BrierSum := Result.BrierSum + Sqr(LErr);
        Inc(Result.BrierCount);
        Break;
      end;
      if (Length(LSpan) > Length(LItem.Expected) - LOffset) or
        (Copy(LItem.Expected, LOffset + 1, Length(LSpan)) <> LSpan) then
      begin
        Break;
      end;
      Inc(LOffset, Length(LSpan));
      LStopTarget := Ord(LOffset = Length(LItem.Expected));
      LErr := LTrace.Steps[LStep].Effective - Double(LStopTarget);
      Result.BrierSum := Result.BrierSum + Sqr(LErr);
      Inc(Result.BrierCount);
    end;
  end;
end;

function MeanBrier(const ASummary: TArmSummary): Double;
begin
  if ASummary.BrierCount <= 0 then
  begin
    Exit(0.0);
  end;
  Result := ASummary.BrierSum / Double(ASummary.BrierCount);
end;

function GlobalMultiplierFor(const AGraph: ITrustGraph;
  const AProvider: String): Double;
var
  LRegions: TTrustRegions;
begin
  SetLength(LRegions, 1);
  LRegions[0].Kind := trGlobal;
  LRegions[0].Id := 0;
  LRegions[0].Span := 0;
  Result := EstimateTrust(AGraph, LRegions, AProvider).Multiplier;
end;

procedure RunSuite3BlindFramedAndSpecialization(const ARoot: String);
const
  CFitPrompts: array[0..3] of RawByteString = ('T1>', 'T2>', 'H1>', 'H2>');
  CShortAns: RawByteString = 'ok';
  CLongAns: RawByteString = 'ok+more!';
  CBudgets: array[0..1] of Integer = (64, 128);
var
  LAblIndex: Integer;
  LArmIdx: Integer;
  LArmName: String;
  LBiaLong: TBiaOptions;
  LBiaShort: TBiaOptions;
  LBudget: Integer;
  LBudgetIdx: Integer;
  LCloudStats: TCloudLearnStats;
  LDigest: String;
  LEvalItems: TBlindEvalItems;
  LFragB: TReplyGraph;
  LFragD: TReplyGraph;
  LGraphHard: ITrustGraph;
  LGraphProse: ITrustGraph;
  LGraphRev: ITrustGraph;
  LGraphSoft: ITrustGraph;
  LGlobal: TTrustEdge;
  LHist: RawByteString;
  LI: Integer;
  LIdx: Integer;
  LIslandRes: TLearningResult;
  LJ: Integer;
  LLearner: TTrustLearner;
  LLimits: TLearningLimits;
  LModel: TMuseModel;
  LMultBiaFrame: Double;
  LMultBiaProse: Double;
  LMultKirProse: Double;
  LMultVacFrame: Double;
  LOpts: TGenerationOptions;
  LPolicy: TStopPolicy;
  LProseModel: TMuseModel;
  LProseStore: TArgoStore;
  LProseText: RawByteString;
  LReopened: ITrustGraph;
  LRevItems: TBlindEvalItems;
  LScoreFixed: TArmSummary;
  LScoreHardTrust: TArmSummary;
  LScoreRev: TArmSummary;
  LScoreSingle: TArmSummary;
  LScoreSoftFixed: TArmSummary;
  LScoreSoftTrust: TArmSummary;
  LSources: array of TLearningSource;
  LStore: TArgoStore;
  LTrace: TStopTrace;
  LTrustPath: String;
  LUxFixed: TReplyGraph;
  LUxTrusted: TReplyGraph;
  LW: array[0..4] of Double;
begin
  { PART A: Disjoint Fit / Calibrate / Blind-Eval Framed Corpus (Round 009).
    - Fit atlas supports BOTH 'ok' and 'ok+more!' on T1>, T2>, H1>, H2>
      (7 brief vs 6 detail rounds so Learned has a slight >0.5 prior while
      Bia stays <0.5, enabling pure --soft-winners MTRUST01 reversed-label
      flips in both directions!), plus neutral NV separators and 1-byte cue
      distractor sources ('B'/'D').
    - Calibrate MTRUST01 strictly on T1>/T2> with #CAL suffixes (never H1>/H2>).
    - Blind-eval strictly on H1>/H2> with #EVAL suffixes, plus UX#EVAL and
      1-byte fragments B#FRAG / D#FRAG, at matched budgets 64 and 128! }
  SetLength(LSources, 4 * 2 * 7 + 10 + 4 * 2 * 6 + 8);
  LIdx := 0;
  try
    for LJ := 1 to 7 do
    begin
      for LI := 0 to 3 do
      begin
        AddLearningSource(LSources, LIdx,
          's3-bf-' + IntToStr(LJ) + '-' + IntToStr(LI),
          'BR' + RawByteString(AnsiChar(Ord('a') + LJ)) +
          RawByteString(IntToStr(LI)));
        AddLearningSource(LSources, LIdx,
          's3-bt-' + IntToStr(LJ) + '-' + IntToStr(LI),
          CFitPrompts[LI] + CShortAns);
      end;
    end;
    for LJ := 1 to 10 do
    begin
      AddLearningSource(LSources, LIdx, 's3-sep-' + IntToStr(LJ),
        'NV' + RawByteString(IntToStr(300 + LJ)));
    end;
    for LJ := 1 to 6 do
    begin
      for LI := 0 to 3 do
      begin
        AddLearningSource(LSources, LIdx,
          's3-df-' + IntToStr(LJ) + '-' + IntToStr(LI),
          'DT' + RawByteString(AnsiChar(Ord('k') + LJ)) +
          RawByteString(IntToStr(LI)));
        AddLearningSource(LSources, LIdx,
          's3-dt-' + IntToStr(LJ) + '-' + IntToStr(LI),
          CFitPrompts[LI] + CLongAns);
      end;
    end;
    { Distractor 1-byte cue fragments B/D with balanced outcomes. }
    for LJ := 1 to 4 do
    begin
      AddLearningSource(LSources, LIdx, 's3-fb-' + IntToStr(LJ),
        'B' + RawByteString(IntToStr(50 + LJ)));
      AddLearningSource(LSources, LIdx, 's3-fd-' + IntToStr(LJ),
        'D' + RawByteString(IntToStr(60 + LJ)));
    end;
    LLimits := DefaultLearningLimits;
    LLimits.MaxSpan := 16;
    LLimits.MaxDistance := 32;
    LModel := LearnModel(LSources, LLimits, DefaultCloudLearnOptions,
      LIslandRes, LCloudStats);
  finally
    FreeLearningSources(LSources);
  end;

  { Frozen blind-eval items: strictly H1>/H2> with unseen #EVAL suffixes. }
  SetLength(LEvalItems, 8);
  SetLength(LRevItems, 8);
  for LI := 0 to 1 do
  begin
    for LJ := 0 to 1 do
    begin
      LIdx := (LI * 2 + LJ) * 2;
      LEvalItems[LIdx].Prompt := CFitPrompts[2 + LI];
      LEvalItems[LIdx].History := 'BR#EVAL-' + RawByteString(IntToStr(LJ));
      LEvalItems[LIdx].Expected := CShortAns;
      LEvalItems[LIdx].IsBrief := True;

      LEvalItems[LIdx + 1].Prompt := CFitPrompts[2 + LI];
      LEvalItems[LIdx + 1].History := 'DT#EVAL-' + RawByteString(IntToStr(LJ));
      LEvalItems[LIdx + 1].Expected := CLongAns;
      LEvalItems[LIdx + 1].IsBrief := False;

      LRevItems[LIdx] := LEvalItems[LIdx];
      LRevItems[LIdx].Expected := CLongAns;
      LRevItems[LIdx].IsBrief := False;

      LRevItems[LIdx + 1] := LEvalItems[LIdx + 1];
      LRevItems[LIdx + 1].Expected := CShortAns;
      LRevItems[LIdx + 1].IsBrief := True;
    end;
  end;

  LStore := PublishAndOpenArgo(PathJoin(ARoot, 's3-framed'), 's3-framed',
    'v1', LModel, LDigest);
  try
    for LBudgetIdx := 0 to High(CBudgets) do
    begin
      LBudget := CBudgets[LBudgetIdx];
      LOpts := MakeWfcOptions(LBudget, 32, 32);

      { 1. Isolated single-provider arms at matched budget. }
      for LArmIdx := 0 to 6 do
      begin
        LPolicy := Default(TStopPolicy);
        case LArmIdx of
          0:
            begin
              LArmName := 'learned';
              AddStopProvider(LPolicy, LearnedStopProvider, 1.0);
            end;
          1:
            begin
              LArmName := 'bia';
              AddStopProvider(LPolicy, LearnedStopProvider, 1.0);
              AddStopProvider(LPolicy, BiaProvider, 1.0);
            end;
          2:
            begin
              LArmName := 'vacuum';
              AddStopProvider(LPolicy, LearnedStopProvider, 1.0);
              AddStopProvider(LPolicy, VacuumStopProvider, 1.0);
            end;
          3:
            begin
              LArmName := 'kirchhoff';
              AddStopProvider(LPolicy, LearnedStopProvider, 1.0);
              AddStopProvider(LPolicy, KirchhoffStopProvider, 1.0);
            end;
          4:
            begin
              LArmName := 'pid';
              AddStopProvider(LPolicy, LearnedStopProvider, 1.0);
              AddStopProvider(LPolicy, PidStopProvider, 1.0);
            end;
          5:
            begin
              LArmName := 'negspace';
              AddStopProvider(LPolicy, LearnedStopProvider, 1.0);
              AddStopProvider(LPolicy, NegativeSpaceStopProvider, 1.0);
            end;
        else
          LArmName := 'petri';
          AddStopProvider(LPolicy, LearnedStopProvider, 1.0);
          AddStopProvider(LPolicy, PetriStopProvider, 1.0);
        end;
        LScoreSingle := ScoreArm(LStore, LEvalItems, LOpts, LPolicy);
        WriteLn('SUITE3-ARM budget=', LBudget, ' arm=', LArmName,
          ' exact=', LScoreSingle.Exact, '/', LScoreSingle.Total,
          ' brief=', LScoreSingle.BriefExact, '/', LScoreSingle.BriefTotal,
          ' detail=', LScoreSingle.DetailExact, '/', LScoreSingle.DetailTotal,
          ' matched=', LScoreSingle.MatchedBytes, '/', LScoreSingle.ExpectedBytes,
          ' brier=', MeanBrier(LScoreSingle):0:4);
      end;

      { 2. Equal-weight 6-provider ensemble (1.0 x 6) FIXED vs MTRUST01
           in BOTH hard-directive and --soft-winners modes. }
      LPolicy := MakeEqualEnsemblePolicy(False, False, True);
      LScoreFixed := ScoreArm(LStore, LEvalItems, LOpts, LPolicy);
      Check(LScoreFixed.Exact = 8,
        'S3 hard equal-ensemble failed to solve blind framed pairs at budget ' +
        IntToStr(LBudget));

      { Calibrate MTRUST01 in hard mode strictly on T1>/T2> + #CAL suffixes. }
      LLearner := TTrustLearner.Create(LStore);
      try
        for LI := 0 to 7 do
        begin
          LHist := 'BR#CAL-' + RawByteString(IntToStr(LI));
          LLearner.LearnFrame(CFitPrompts[LI mod 2], CShortAns, [LHist],
            LOpts, LPolicy);
          LHist := 'DT#CAL-' + RawByteString(IntToStr(LI));
          LLearner.LearnFrame(CFitPrompts[LI mod 2], CLongAns, [LHist],
            LOpts, LPolicy);
        end;
        LGraphHard := LLearner.Snapshot;
        Check(LGraphHard.EdgeCount > 0,
          'S3 hard MTRUST01 calibration recorded zero edges');
        Check(LPolicy.Count = 6, 'S3 expected six provider families');
        for LArmIdx := 0 to LPolicy.Count - 1 do
        begin
          Check(LGraphHard.Find(trGlobal, 0, LPolicy.ProviderName(LArmIdx),
            LGlobal) and (LGlobal.Trials > 0),
            'S3 missing selected prefix votes for ' + LPolicy.ProviderName(LArmIdx));
          Check(LGlobal.Trials <= LLearner.Decisions,
            'S3 a provider earned multiple rewards for the same decision');
          WriteLn('SUITE3-PROVIDER budget=', LBudget, ' key=',
            LPolicy.ProviderName(LArmIdx), ' trials=', LGlobal.Trials,
            ' loss-millionths=', LGlobal.Loss);
        end;
        WriteLn('SUITE3-CALIB budget=', LBudget, ' mode=hard frames=',
          LLearner.Frames, ' decisions=', LLearner.Decisions,
          ' gaps=', LLearner.Gaps, ' skipped=', LLearner.Skipped,
          ' budget_skipped=', LLearner.BudgetSkipped,
          ' edges=', LGraphHard.EdgeCount);
      finally
        LLearner.Free;
      end;
      LTrustPath := PathJoin(ARoot, 'trust-hard-' + IntToStr(LBudget) + '.mtrust');
      SaveTrustGraph(LTrustPath, LGraphHard);
      LReopened := OpenTrustGraph(LTrustPath);
      LPolicy.Trust := LReopened;
      LScoreHardTrust := ScoreArm(LStore, LEvalItems, LOpts, LPolicy);
      Check(LScoreHardTrust.Exact = 8,
        'S3 hard equal-ensemble + MTRUST01 regressed at budget ' +
        IntToStr(LBudget));

      { 3. --soft-winners mode: equal 1.0 x 6 + MTRUST01 learns regional bias
           and flips completely under reversed-label calibration! }
      LPolicy := MakeEqualEnsemblePolicy(False, True, True);
      LScoreSoftFixed := ScoreArm(LStore, LEvalItems, LOpts, LPolicy);

      LLearner := TTrustLearner.Create(LStore);
      try
        for LI := 0 to 11 do
        begin
          LHist := 'BR#CAL-' + RawByteString(IntToStr(LI));
          LLearner.LearnFrame(CFitPrompts[LI mod 2], CShortAns, [LHist],
            LOpts, LPolicy);
          LHist := 'DT#CAL-' + RawByteString(IntToStr(LI));
          LLearner.LearnFrame(CFitPrompts[LI mod 2], CLongAns, [LHist],
            LOpts, LPolicy);
        end;
        LGraphSoft := LLearner.Snapshot;
        Check((LLearner.Decisions > 0) and (LGraphSoft.EdgeCount > 0),
          'S3 soft-winners MTRUST01 calibration earned zero decisions');
        WriteLn('SUITE3-CALIB budget=', LBudget, ' mode=soft frames=',
          LLearner.Frames, ' decisions=', LLearner.Decisions,
          ' gaps=', LLearner.Gaps, ' skipped=', LLearner.Skipped,
          ' budget_skipped=', LLearner.BudgetSkipped,
          ' edges=', LGraphSoft.EdgeCount);
      finally
        LLearner.Free;
      end;
      LTrustPath := PathJoin(ARoot, 'trust-soft-' + IntToStr(LBudget) + '.mtrust');
      SaveTrustGraph(LTrustPath, LGraphSoft);
      LReopened := OpenTrustGraph(LTrustPath);
      LPolicy.Trust := LReopened;
      LScoreSoftTrust := ScoreArm(LStore, LEvalItems, LOpts, LPolicy);
      Check((LScoreSoftTrust.Exact = 8) and
        (MeanBrier(LScoreSoftTrust) < 0.15),
        'S3 soft-winners + MTRUST01 did not hold 8/8 with calibrated Brier');

      { Reversed-label calibration (swap BR/DT expectations -> MTRUST01 in
        --soft-winners mode shifts regional & global trust bias to flip 8/8!).
        Include early-stop and long-run Bia variants alongside all 5 winners at
        equal weight 1.0 under island-only lookup so MTRUST01 has genuine
        opposing opinions to reweight in both directions cleanly. }
      LPolicy := Default(TStopPolicy);
      LPolicy.AllowSoftDirectives := True;
      LBiaShort := DefaultBiaOptions;
      LBiaShort.InitialEnergy := 0.5;
      LBiaShort.ByteCost := 1.0;
      LBiaShort.IslandPower := 0.0;
      LBiaShort.CloudPower := 0.0;
      LBiaShort.RechargeDecay := 0.0;
      LBiaShort.Adaptive := False;
      LBiaShort.UseKirchhoffObservability := True;
      LBiaLong := DefaultBiaOptions;
      LBiaLong.InitialEnergy := 16.0;
      LBiaLong.ByteCost := 0.5;
      LBiaLong.RechargeDecay := 0.9;
      LBiaLong.Adaptive := False;
      LBiaLong.UseKirchhoffObservability := True;
      AddStopProvider(LPolicy, BiaProvider(LBiaShort), 1.0);
      AddStopProvider(LPolicy, BiaProvider(LBiaLong), 1.0);
      AddAllWinnerProviders(LPolicy, 1.0);
      LOpts := MakeWfcOptions(LBudget, 32, 32);
      LOpts.CloudLookup := Default(TCloudLookupLimits);

      LLearner := TTrustLearner.Create(LStore);
      try
        for LI := 0 to 15 do
        begin
          LHist := 'BR' + RawByteString(AnsiChar(1 + LI));
          LLearner.LearnFrame(CFitPrompts[LI mod 2], CLongAns, [LHist],
            LOpts, LPolicy);
          LHist := 'DT' + RawByteString(AnsiChar(128 + LI));
          LLearner.LearnFrame(CFitPrompts[LI mod 2], CShortAns, [LHist],
            LOpts, LPolicy);
        end;
        LGraphRev := LLearner.Snapshot;
      finally
        LLearner.Free;
      end;
      LPolicy.Trust := LGraphRev;
      LScoreRev := ScoreArm(LStore, LRevItems, LOpts, LPolicy);
      Check(LScoreRev.Exact = 8,
        'S3 reversed-label MTRUST01 calibration did not flip held-out answers 8/8 (got ' +
        IntToStr(LScoreRev.Exact) + '/8 at budget ' + IntToStr(LBudget) + ')');

      { Unseen UX#EVAL and 1-byte fragment distractors B#FRAG / D#FRAG check. }
      LOpts := MakeWfcOptions(LBudget, 32, 32);
      LPolicy := MakeEqualEnsemblePolicy(False, False, True);
      LUxFixed := GenerateWithStopping(LStore, 'H1>', ['UX#EVAL'], LOpts,
        LPolicy, LTrace);
      LPolicy.Trust := LGraphHard;
      LUxTrusted := GenerateWithStopping(LStore, 'H1>', ['UX#EVAL'], LOpts,
        LPolicy, LTrace);
      LFragB := GenerateWithStopping(LStore, 'H1>', ['B#FRAG'], LOpts,
        LPolicy, LTrace);
      LFragD := GenerateWithStopping(LStore, 'H1>', ['D#FRAG'], LOpts,
        LPolicy, LTrace);
      Check((LUxFixed.Output = LUxTrusted.Output) and
        (LFragB.Output = LFragD.Output),
        'S3 unseen UX or 1-byte fragment distractors drifted under regional trust');

      { 4. Single-provider removal ablations from equal 1.0 x 6 ensemble. }
      for LAblIndex := 0 to 5 do
      begin
        LPolicy := Default(TStopPolicy);
        if LAblIndex <> 0 then
        begin
          AddStopProvider(LPolicy, BiaProvider, 1.0);
        end;
        for LI := 0 to 4 do
        begin
          if LAblIndex = LI + 1 then
          begin
            LW[LI] := 0.0;
          end
          else
          begin
            LW[LI] := 1.0;
          end;
        end;
        AddWinnerProvidersWithWeights(LPolicy, LW[0], LW[1], LW[2], LW[3], LW[4]);
        LScoreSingle := ScoreArm(LStore, LEvalItems, LOpts, LPolicy);
        Check(LScoreSingle.Exact = 8,
          'S3 single-provider removal ablation (-' + CEnsembleNames[LAblIndex] +
          ') dropped below 8/8 at budget ' + IntToStr(LBudget));
      end;

      WriteLn('SUITE3-ENSEMBLE budget=', LBudget,
        ' hard_fixed=', LScoreFixed.Exact, '/8',
        ' hard_trust=', LScoreHardTrust.Exact, '/8',
        ' soft_fixed=', LScoreSoftFixed.Exact, '/8(brier=',
        MeanBrier(LScoreSoftFixed):0:4, ')',
        ' soft_trust=', LScoreSoftTrust.Exact, '/8(brier=',
        MeanBrier(LScoreSoftTrust):0:4, ')',
        ' reversed_flip=', LScoreRev.Exact, '/8',
        ' ux_stable=PASS frag_stable=PASS ablations=6/6');
      MixParityInt(LBudget * 1000 + LScoreHardTrust.Exact * 100 +
        LScoreSoftTrust.Exact * 10 + LScoreRev.Exact);
    end;

    { Capture framed global multipliers from soft equal-weight 1.0 x 6 graph. }
    LMultVacFrame := GlobalMultiplierFor(LGraphSoft, 'vacuum');
    LMultBiaFrame := GlobalMultiplierFor(LGraphSoft, 'bia');
  finally
    LStore.Free;
  end;

  { PART B: Unframed Censored Continuation Prose Regime — prove equal-weight
    1.0 x 6 initialization adapts organically to prose via MTRUST01! }
  LProseText := '';
  for LI := 1 to 6 do
  begin
    LProseText := LProseText +
      'The museum catalog records copper instruments from northern workshops ' +
      'alongside archival charts and navigation tables for winter voyages. ';
  end;
  SetLength(LSources, 1);
  LIdx := 0;
  try
    AddLearningSource(LSources, LIdx, 'prose-1', LProseText);
    LLimits := DefaultLearningLimits;
    LLimits.MaxSpan := 16;
    LLimits.MaxDistance := 32;
    LProseModel := LearnModel(LSources, LLimits, DefaultCloudLearnOptions,
      LIslandRes, LCloudStats);
  finally
    FreeLearningSources(LSources);
  end;

  LProseStore := PublishAndOpenArgo(PathJoin(ARoot, 's3-prose'), 's3-prose',
    'v1', LProseModel, LDigest);
  try
    LOpts := MakeWfcOptions(64, 24, 24);
    LPolicy := MakeEqualEnsemblePolicy(False, True, False);
    LLearner := TTrustLearner.Create(LProseStore);
    try
      LI := 1;
      while LI + 36 <= Length(LProseText) do
      begin
        { Censored continuation windows (AIsEnd = False): never EOF! }
        LLearner.LearnWindow(Copy(LProseText, LI, 12),
          Copy(LProseText, LI + 12, 16), nil, LOpts, LPolicy, False);
        Inc(LI, 29);
      end;
      LGraphProse := LLearner.Snapshot;
      Check((LLearner.Decisions > 0) and (LGraphProse.EdgeCount > 0),
        'S3 prose regime calibration produced zero eligible decisions');
      LMultBiaProse := GlobalMultiplierFor(LGraphProse, 'bia');
      LMultKirProse := GlobalMultiplierFor(LGraphProse, 'kirchhoff');
      Check((LMultBiaProse > 0.5) and (LMultKirProse > 0.5),
        'S3 prose regime failed to assign positive continuation trust');
      Check((LMultVacFrame > 1.0) and
        (Abs(LMultBiaProse - LMultBiaFrame) > 1e-4),
        'S3 equal-weight MTRUST01 multipliers did not differentiate regimes');
      WriteLn('SUITE3-SPECIALIZE framed_vac_mult=', LMultVacFrame:0:4,
        ' framed_bia_mult=', LMultBiaFrame:0:4,
        ' prose_bia_mult=', LMultBiaProse:0:4,
        ' prose_kir_mult=', LMultKirProse:0:4,
        ' prose_decisions=', LLearner.Decisions,
        ' prose_edges=', LGraphProse.EdgeCount);
      MixParityInt(LLearner.Decisions);
    finally
      LLearner.Free;
    end;
  finally
    LProseStore.Free;
  end;
end;

var
  LRoot: String;
begin
  LRoot := ParamStr(1);
  if LRoot = '' then
  begin
    LRoot := 'build/r10/stopstack-' + UIntToStr(GetTickCount64);
  end;
  ForceDirectories(LRoot);

  { Suite 1: Argo v4 Wire, FullValidation, Backward v2/v3, Incremental, S-Box }
  CheckBackwardV2V3Read(PathJoin(LRoot, 's1'));
  CheckArgoV4WireAndTamper(PathJoin(LRoot, 's1'));
  CheckIncrementalRebuildParity(PathJoin(LRoot, 's1'));
  CheckSBoxPermutationInvariance(PathJoin(LRoot, 's1'));

  { Suite 2: All 5 Root Causes & Stress Scenarios (S1-S8) }
  CheckS1EofBoundaryAndCausalAblation(PathJoin(LRoot, 's2'));
  CheckS2Skew93(PathJoin(LRoot, 's2'));
  CheckS3PairedHeaders(PathJoin(LRoot, 's2'));
  CheckS4G01BackoffAndGlue(PathJoin(LRoot, 's2'));
  CheckS5ColdOodAndStep0Empty(PathJoin(LRoot, 's2'));
  CheckS6S7NestingLivelockAndRepeat(PathJoin(LRoot, 's2'));
  CheckS8CapTruncation(PathJoin(LRoot, 's2'));

  { Suite 3: Equal-Weight 6-Provider Ensemble + Round 009 Blind Experiment }
  RunSuite3BlindFramedAndSpecialization(PathJoin(LRoot, 's3'));

  WriteLn('PARITY_HASH=', IntToHex(GParityHash, 16));
  WriteLn('PASS Muse stopstack end-to-end acceptance and ablation suite');
end.
