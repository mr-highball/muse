(*
Copyright (c) 2026 mr-highball
SPDX-License-Identifier: LicenseRef-Muse-NC-1.0
Muse - noncommercial research and use with attribution.
Commercial use requires written permission. See LICENSE and NOTICE.md.
*)
program MuseEdits;

{$mode delphi}
{$H+}

uses
  {$IFDEF UNIX}
  cthreads,
  {$ENDIF}
  Classes,
  Math,
  SysUtils,
  argo.hash,
  argo.store,
  muse.checks,
  muse.compositioncases,
  muse.edits,
  muse.learning,
  muse.model,
  muse.transfercases;

procedure RemoveTree(const APath: String);
var
  LRec: TSearchRec;
  LChild: String;
begin
  if not DirectoryExists(APath) then
  begin
    Exit;
  end;
  if FindFirst(IncludeTrailingPathDelimiter(APath) + '*', faAnyFile, LRec) = 0 then
  begin
    try
      repeat
        if (LRec.Name = '.') or (LRec.Name = '..') then
        begin
          Continue;
        end;
        LChild := IncludeTrailingPathDelimiter(APath) + LRec.Name;
        if (LRec.Attr and faDirectory) <> 0 then
        begin
          RemoveTree(LChild);
        end
        else
        begin
          DeleteFile(LChild);
        end;
      until FindNext(LRec) <> 0;
    finally
      FindClose(LRec);
    end;
  end;
  RemoveDir(APath);
end;

function FileBytes(const APath: String): TBytes;
var
  LStream: TFileStream;
begin
  Result := nil;
  LStream := TFileStream.Create(APath, fmOpenRead or fmShareDenyWrite);
  try
    SetLength(Result, LStream.Size);
    if LStream.Size > 0 then
    begin
      LStream.ReadBuffer(Result[0], LStream.Size);
    end;
  finally
    LStream.Free;
  end;
end;

function FileSha256(const APath: String): String;
begin
  Result := ArgoSha256(FileBytes(APath));
end;

function BytesContainRaw(const AHaystack: TBytes;
  const ANeedle: RawByteString): Boolean;
var
  I: Integer;
  LLen: Integer;
begin
  LLen := Length(ANeedle);
  if (LLen = 0) or (LLen > Length(AHaystack)) then
  begin
    Exit(False);
  end;
  for I := 0 to Length(AHaystack) - LLen do
  begin
    if CompareMem(@AHaystack[I], @ANeedle[1], LLen) then
    begin
      Exit(True);
    end;
  end;
  Result := False;
end;

function TrainIslandsModel(const ATraining: TMuseSpans): TMuseModel;
var
  LSources: array of TLearningSource;
  LLimits: TLearningLimits;
  LRes: TLearningResult;
  I: Integer;
begin
  Result := Default(TMuseModel);
  SetLength(LSources, Length(ATraining));
  try
    for I := 0 to High(ATraining) do
    begin
      LSources[I] := Default(TLearningSource);
      LSources[I].ContentId := 'rec-' + IntToStr(I);
      LSources[I].Selected := True;
      LSources[I].Stream := TMemoryStream.Create;
      if Length(ATraining[I]) > 0 then
      begin
        LSources[I].Stream.WriteBuffer(ATraining[I][1], Length(ATraining[I]));
      end;
      LSources[I].Stream.Position := 0;
    end;
    LLimits := DefaultLearningLimits;
    LLimits.MaxSpan := 16;
    LLimits.MaxDistance := 32;
    LRes := LearnIslands(LSources, LLimits);
    Result.Islands := LRes.Islands;
  finally
    for I := 0 to High(LSources) do
    begin
      LSources[I].Stream.Free;
    end;
  end;
end;

function PublishArgoAndEditIndex(const ARoot, AModelId, ARevision: String;
  const ATraining: TMuseSpans; const AOptions: TGraphEditOptions;
  out AIndexPath: String; out AIndex: TGraphEditIndex;
  out AManifestDigest: String): TArgoStore;
var
  LModel: TMuseModel;
  LErr: String;
  LRefs: TArgoArtifactReferences;
  LRef: TArgoArtifactReference;
begin
  AIndexPath := '';
  AIndex := Default(TGraphEditIndex);
  AManifestDigest := '';
  LModel := TrainIslandsModel(ATraining);
  Check(TArgoWriter.WriteModel(ARoot, AModelId, ARevision, LModel, LErr),
    'Argo WriteModel failed: ' + LErr);
  Check(TArgoWriter.ListRevisionObjects(ARoot, ARevision, LRefs, LErr) = rsReady,
    'Argo ListRevisionObjects failed: ' + LErr);
  for LRef in LRefs do
  begin
    if LRef.Kind = aokManifest then
    begin
      AManifestDigest := LRef.Digest;
      Break;
    end;
  end;
  Check(AManifestDigest <> '', 'Missing Argo manifest digest');
  Check(LearnGraphEditIndex(AModelId, ARevision, AManifestDigest, ATraining,
    LModel.Islands, AOptions, AIndex),
    'LearnGraphEditIndex failed for ' + ARevision);
  AIndexPath := IncludeTrailingPathDelimiter(ARoot) + 'revisions' +
    PathDelim + ARevision + PathDelim + 'edits.index';
  Check(TGraphEditWriter.WriteIndex(AIndexPath, AIndex, LErr),
    'WriteIndex failed: ' + LErr);
  Result := TArgoStore.Create(ARoot, ARevision, 512);
  Check(Result.OpenStatus = rsReady, 'TArgoStore failed: ' + Result.LastError);
end;

function DerangeTrainingResponses(const ATraining: TMuseSpans;
  const AMarker: RawByteString): TMuseSpans;
var
  LPrompts: TMuseSpans;
  LResponses: TMuseSpans;
  I: Integer;
  LAt: Integer;
  LOther: Integer;
  LState: Cardinal;
  LTemp: RawByteString;
  LUnique: TMuseSpans;
  J: Integer;
  LFound: Boolean;
begin
  Result := nil;
  LUnique := nil;
  for I := 0 to High(ATraining) do
  begin
    LFound := False;
    for J := 0 to High(LUnique) do
    begin
      if LUnique[J] = ATraining[I] then
      begin
        LFound := True;
        Break;
      end;
    end;
    if not LFound then
    begin
      SetLength(LUnique, Length(LUnique) + 1);
      LUnique[High(LUnique)] := ATraining[I];
    end;
  end;
  SetLength(LPrompts, Length(LUnique));
  SetLength(LResponses, Length(LUnique));
  for I := 0 to High(LUnique) do
  begin
    LAt := Pos(AMarker, LUnique[I]);
    Check(LAt > 0, 'Marker missing while shuffling control');
    LPrompts[I] := Copy(LUnique[I], 1, LAt + Length(AMarker) - 1);
    LResponses[I] := Copy(LUnique[I], LAt + Length(AMarker), MaxInt);
  end;
  LState := 42;
  for I := High(LResponses) downto 1 do
  begin
    LState := Cardinal((QWord(LState) * 1664525 + 1013904223) and $FFFFFFFF);
    LOther := Integer(LState mod Cardinal(I));
    LTemp := LResponses[I];
    LResponses[I] := LResponses[LOther];
    LResponses[LOther] := LTemp;
  end;
  SetLength(Result, Length(LUnique));
  for I := 0 to High(LUnique) do
  begin
    Result[I] := LPrompts[I] + LResponses[I];
  end;
end;

function CommonPromptSuffix(const APrompts: TMuseSpans): RawByteString;
var
  LOff: Integer;
  I: Integer;
begin
  Result := '';
  if Length(APrompts) = 0 then
  begin
    Exit;
  end;
  for LOff := 1 to Length(APrompts[0]) do
  begin
    for I := 1 to High(APrompts) do
    begin
      if (LOff > Length(APrompts[I])) or
        (APrompts[0][Length(APrompts[0]) - LOff + 1] <>
        APrompts[I][Length(APrompts[I]) - LOff + 1]) then
      begin
        Exit;
      end;
    end;
    Result := Copy(APrompts[0], Length(APrompts[0]) - LOff + 1, LOff);
  end;
end;

procedure RunFoldSuite(const ARoot, ALabel: String; const AFolds: TTransferFolds;
  out AExactCount, ATotalCount, AShuffledFalse, AUnchangedFalse: Integer;
  out AColdBytes, AWarmBytes: Int64; out AActiveIslands: Integer);
var
  LFoldIdx: Integer;
  LFold: TTransferFold;
  LFoldRoot: String;
  LArgo: TArgoStore;
  LIndexPath: String;
  LIndex: TGraphEditIndex;
  LManifest: String;
  LStore: TGraphEditStore;
  LErr: String;
  LBeforeHash: String;
  LAfterHash: String;
  LFileData: TBytes;
  LQueryIdx: Integer;
  LProp: TGraphEditProposal;
  LStatus: TGraphEditStatus;
  LMask: TGraphEditMask;
  LMaskedProp: TGraphEditProposal;
  LRestoredProp: TGraphEditProposal;
  LMarker: RawByteString;
  LShufTrain: TMuseSpans;
  LShufArgo: TArgoStore;
  LShufIdxPath: String;
  LShufIdx: TGraphEditIndex;
  LShufManifest: String;
  LShufStore: TGraphEditStore;
  LTrainIdx: Integer;
  LAt: Integer;
  LSeenPrompt: RawByteString;
  I: Integer;
  LRawLeaked: Integer;
begin
  AExactCount := 0;
  ATotalCount := 0;
  AShuffledFalse := 0;
  AUnchangedFalse := 0;
  AColdBytes := 0;
  AWarmBytes := 0;
  AActiveIslands := 0;
  for LFoldIdx := 0 to High(AFolds) do
  begin
    LFold := AFolds[LFoldIdx];
    LFoldRoot := IncludeTrailingPathDelimiter(ARoot) + ALabel + '-' +
      IntToStr(LFoldIdx);
    LArgo := PublishArgoAndEditIndex(LFoldRoot, 'edits-' + ALabel,
      'rev-' + IntToStr(LFoldIdx), LFold.Training, DefaultGraphEditOptions,
      LIndexPath, LIndex, LManifest);
    try
      { Verify ZERO complete raw training records are stored in edits.index. }
      LFileData := FileBytes(LIndexPath);
      LRawLeaked := 0;
      for LTrainIdx := 0 to High(LFold.Training) do
      begin
        if BytesContainRaw(LFileData, LFold.Training[LTrainIdx]) then
        begin
          Inc(LRawLeaked);
        end;
      end;
      Check(LRawLeaked = 0,
        LFold.Name + ': raw training record leaked into edits.index');

      LBeforeHash := FileSha256(LIndexPath);
      LStore := TGraphEditStore.Create(LIndexPath, LManifest, 64);
      try
        Check(LStore.OpenStatus = gesReady,
          LFold.Name + ' open failed: ' + LStore.LastError);
        Check(LStore.FullValidation(LErr),
          LFold.Name + ' validation failed: ' + LErr);
        Check(LStore.LastValidationStats.Passed and
          (LStore.LastValidationStats.BytesRead = LStore.Stats.IndexBytes) and
          (LStore.LastValidationStats.VerifiedPages > 0),
          LFold.Name + ' validation stats incomplete');
        Check(LStore.ManifestDigest = LManifest,
          LFold.Name + ' manifest digest mismatch');

        for LQueryIdx := 0 to High(LFold.Prompts) do
        begin
          Inc(ATotalCount);
          LStatus := LStore.Propose(LArgo, LFold.Prompts[LQueryIdx],
            EmptyGraphEditMask, LProp);
          Check(LStatus = gesReady,
            LFold.Name + ' query ' + IntToStr(LQueryIdx) +
            ' failed with status ' + IntToStr(Ord(LStatus)));
          Check(LProp.Output = LFold.Targets[LQueryIdx],
            LFold.Name + ' query ' + IntToStr(LQueryIdx) + ' output mismatch');
          Check(Length(LProp.Sites) >= 2,
            LFold.Name + ' expected >= 2 output sites');
          Inc(AColdBytes, LProp.ReadStats.ColdBytesRead);
          Inc(AActiveIslands, LProp.ReadStats.ActiveIslands);
          Inc(AExactCount);
          { Warm replay of the same query must read 0 disk bytes. }
          Check((LStore.Propose(LArgo, LFold.Prompts[LQueryIdx],
            EmptyGraphEditMask, LRestoredProp) = gesReady) and
            (LRestoredProp.Output = LFold.Targets[LQueryIdx]),
            LFold.Name + ' warm replay mismatch');
          Inc(AWarmBytes, LRestoredProp.ReadStats.ColdBytesRead +
            LRestoredProp.ReadStats.WarmBytesRead);
          { Masking the first query's winning site rule must abstain and
            restoring must recover the exact reply. }
          if LQueryIdx = 0 then
          begin
            for I := 0 to Min(1, High(LProp.Sites)) do
            begin
              LMask := EmptyGraphEditMask;
              LMask.AnchorId := LProp.AnchorId;
              LMask.SrcSlot := LProp.Sites[I].SrcSlot;
              LMask.ConditionSpan := LProp.Sites[I].ConditionSpan;
              Check(LStore.Propose(LArgo, LFold.Prompts[LQueryIdx], LMask,
                LMaskedProp) <> gesReady,
                LFold.Name + ' masked factor ' + IntToStr(I) + ' still fired');
            end;
            Check((LStore.Propose(LArgo, LFold.Prompts[LQueryIdx],
              EmptyGraphEditMask, LRestoredProp) = gesReady) and
              (LRestoredProp.Output = LFold.Targets[LQueryIdx]),
              LFold.Name + ' restore after mask failed');
          end;
        end;

        { Unchanged-prompt control: every training prompt must return
          gesUnchanged with zero false edit additions. }
        LMarker := CommonPromptSuffix(LFold.Prompts);
        for LTrainIdx := 0 to High(LFold.Training) do
        begin
          LAt := Pos(LMarker, LFold.Training[LTrainIdx]);
          if LAt > 0 then
          begin
            LSeenPrompt := Copy(LFold.Training[LTrainIdx], 1,
              LAt + Length(LMarker) - 1);
            LStatus := LStore.Propose(LArgo, LSeenPrompt,
              EmptyGraphEditMask, LProp);
            if LStatus = gesReady then
            begin
              Inc(AUnchangedFalse);
            end;
            Check(LStatus = gesUnchanged,
              LFold.Name + ' seen prompt did not return gesUnchanged');
          end;
        end;
      finally
        LStore.Free;
      end;
      LAfterHash := FileSha256(LIndexPath);
      Check(LBeforeHash = LAfterHash,
        LFold.Name + ': inference modified edits.index');

      { Shuffled-response false-addition control. }
      LMarker := CommonPromptSuffix(LFold.Prompts);
      LShufTrain := DerangeTrainingResponses(LFold.Training, LMarker);
      LShufArgo := PublishArgoAndEditIndex(LFoldRoot + '-shuf',
        'edits-' + ALabel + '-shuf', 'rev-' + IntToStr(LFoldIdx),
        LShufTrain, DefaultGraphEditOptions, LShufIdxPath, LShufIdx,
        LShufManifest);
      try
        LShufStore := TGraphEditStore.Create(LShufIdxPath, 64);
        try
          Check(LShufStore.OpenStatus = gesReady, 'Shuffled store open failed');
          for LQueryIdx := 0 to High(LFold.Prompts) do
          begin
            if LShufStore.Propose(LShufArgo, LFold.Prompts[LQueryIdx],
              EmptyGraphEditMask, LProp) = gesReady then
            begin
              Inc(AShuffledFalse);
            end;
          end;
        finally
          LShufStore.Free;
        end;
      finally
        LShufArgo.Free;
      end;
    finally
      LArgo.Free;
    end;
  end;
end;

procedure CheckForcedFirstFieldRetrieval(const ARoot: String);
var
  LMatrix: TMatrix;
  LTraining: TTraining;
  LArgo: TArgoStore;
  LIndexPath: String;
  LIndex: TGraphEditIndex;
  LManifest: String;
  LStore: TGraphEditStore;
  LCands: TGraphEditFieldCandidates;
  LStats: TGraphEditReadStats;
  LStatus: TGraphEditStatus;
  LId40: Cardinal;
  LIsland40: TMuseIsland;
  LLink: TIslandLink;
  LHasPerm40To50: Boolean;
  LBeforeHash: String;
  LAfterHash: String;
begin
  { Codex trace example: query F0 10 20 7E, forced prefix AA 40 -> must
    retrieve missing 50 -> AA 40 50 55 without manufacturing a permanent
    #$40 -> #$50 island link. }
  BuildMatrix(cdBinary, LMatrix);
  BuildTraining(LMatrix, 0, LTraining);
  LArgo := PublishArgoAndEditIndex(IncludeTrailingPathDelimiter(ARoot) +
    'forced-binary', 'edits-forced', 'r1', LTraining.Bytes,
    DefaultGraphEditOptions, LIndexPath, LIndex, LManifest);
  try
    Check(LArgo.FindSpan(#$40, LId40) = rsReady, 'Missing #$40 island');
    Check(LArgo.ReadIsland(LId40, LIsland40) = rsReady, 'Read #$40 island failed');
    LHasPerm40To50 := False;
    for LLink in LIsland40.Links do
    begin
      if (LLink.Cue = #$40) and (LLink.Value = #$50) then
      begin
        LHasPerm40To50 := True;
      end;
    end;
    Check(not LHasPerm40To50,
      'Training unexpectedly contained direct #$40 -> #$50 island link');

    LBeforeHash := FileSha256(LIndexPath);
    LStore := TGraphEditStore.Create(LIndexPath, 64);
    try
      Check(LStore.OpenStatus = gesReady, 'Forced binary store open failed');
      LStatus := LStore.RetrieveCandidatesAfterPrefix(LArgo,
        #$F0#$10#$20#$7E, #$AA#$40, EmptyGraphEditMask, LCands, LStats);
      Check((LStatus = gesReady) and (Length(LCands) = 1),
        'Forced prefix AA 40 did not retrieve missing candidate');
      Check((LCands[0].NextSpan = #$50) and
        (LCands[0].RemainingOutput = #$50#$55) and
        (LCands[0].FullOutput = #$AA#$40#$50#$55) and
        (LCands[0].ConditionSpan = #$20) and
        (LCands[0].Support >= 2) and (LCands[0].Conflict = 0) and
        (LCands[0].CondOwnerIslandId > 0) and
        (LCands[0].TargetOwnerIslandId > 0),
        'Retrieved candidate after AA 40 did not match expected #$50 / AA 40 50 55');
      Check((LStats.ColdBytesRead > 0) and (LStats.ActiveIslands >= 2),
        'Cold forced-prefix retrieval did not report disk & active island stats');

      { Replay warm without clearing cache -> 0 disk bytes, CacheHits > 0. }
      LStatus := LStore.RetrieveCandidatesAfterPrefix(LArgo,
        #$F0#$10#$20#$7E, #$AA#$40, EmptyGraphEditMask, LCands, LStats);
      Check((LStatus = gesReady) and (LStats.ColdBytesRead = 0) and
        (LStats.WarmBytesRead = 0) and (LStats.IndexPageReads = 0) and
        (LStats.RuleReads = 0) and (LStats.CacheHits > 0),
        'Warm replay read unexpected disk bytes');
    finally
      LStore.Free;
    end;
    LAfterHash := FileSha256(LIndexPath);
    Check(LBeforeHash = LAfterHash, 'Forced-prefix query mutated edits.index');

    { Confirm no permanent #$40 -> #$50 island link was manufactured. }
    Check(LArgo.ReadIsland(LId40, LIsland40) = rsReady, 'Re-read #$40 failed');
    for LLink in LIsland40.Links do
    begin
      Check(not ((LLink.Cue = #$40) and (LLink.Value = #$50)),
        'Query manufactured a permanent #$40 -> #$50 island link');
    end;
  finally
    LArgo.Free;
  end;
  WriteLn('Forced-first-field retrieval (F0 10 20 7E + AA 40 -> 50): OK');
end;

procedure CheckAmbiguousAndOpposingControls(const ARoot: String);
var
  LAmbigTrain: TMuseSpans;
  LOppTrain: TMuseSpans;
  LArgo: TArgoStore;
  LIndexPath: String;
  LIndex: TGraphEditIndex;
  LManifest: String;
  LStore: TGraphEditStore;
  LProp: TGraphEditProposal;
  LStatus: TGraphEditStatus;
  LFalseAmbig: Integer;
  LFalseOpp: Integer;
begin
  { 1. Ambiguous 50/50 mapping: A maps 2x to X and 2x to Y -> must abstain. }
  LAmbigTrain := [
    'K:A+1=>X:11',
    'K:A+2=>X:22',
    'K:A+3=>Y:33',
    'K:A+4=>Y:44',
    'K:B+1=>Z:11',
    'K:B+2=>Z:22',
    'K:B+3=>Z:33',
    'K:B+4=>Z:44',
    'K:C+5=>W:55',
    'K:B+5=>Z:55'
  ];
  LFalseAmbig := 0;
  LArgo := PublishArgoAndEditIndex(IncludeTrailingPathDelimiter(ARoot) +
    'ctrl-ambig', 'edits-ambig', 'r1', LAmbigTrain, DefaultGraphEditOptions,
    LIndexPath, LIndex, LManifest);
  try
    LStore := TGraphEditStore.Create(LIndexPath, 32);
    try
      Check(LStore.OpenStatus = gesReady, 'Ambiguous store open failed');
      LStatus := LStore.Propose(LArgo, 'K:A+5=>', EmptyGraphEditMask, LProp);
      if LStatus = gesReady then
      begin
        Inc(LFalseAmbig);
      end;
      Check(LFalseAmbig = 0,
        'Ambiguous 50/50 mapping emitted a false proposal');
    finally
      LStore.Free;
    end;
  finally
    LArgo.Free;
  end;

  { 2. Opposing / conflicting source records: symmetric 2-vs-2 (A) and
    asymmetric 2-vs-1 (D) must both abstain while clean factors (B, C) remain
    intact. }
  LOppTrain := [
    'O:A+r=>P#1',
    'O:A+r=>Q#1',
    'O:A+b=>P#2',
    'O:A+b=>Q#2',
    'O:D+r=>T#1',
    'O:D+b=>T#2',
    'O:D+g=>U#3',
    'O:B+r=>R#1',
    'O:B+b=>R#2',
    'O:B+g=>R#3',
    'O:B+y=>R#4',
    'O:C+g=>S#3',
    'O:C+r=>S#1',
    'O:C+y=>S#4'
  ];
  LFalseOpp := 0;
  LArgo := PublishArgoAndEditIndex(IncludeTrailingPathDelimiter(ARoot) +
    'ctrl-opp', 'edits-opp', 'r1', LOppTrain, DefaultGraphEditOptions,
    LIndexPath, LIndex, LManifest);
  try
    LStore := TGraphEditStore.Create(LIndexPath, 32);
    try
      Check(LStore.OpenStatus = gesReady, 'Opposing store open failed');
      if LStore.Propose(LArgo, 'O:A+g=>', EmptyGraphEditMask, LProp) = gesReady then
      begin
        Inc(LFalseOpp);
      end;
      if LStore.Propose(LArgo, 'O:A+r=>', EmptyGraphEditMask, LProp) = gesReady then
      begin
        Inc(LFalseOpp);
      end;
      if LStore.Propose(LArgo, 'O:D+y=>', EmptyGraphEditMask, LProp) = gesReady then
      begin
        Inc(LFalseOpp);
      end;
      Check(LFalseOpp = 0,
        'Opposing source records emitted a false proposal');
      Check((LStore.Propose(LArgo, 'O:C+b=>', EmptyGraphEditMask, LProp) =
        gesReady) and (LProp.Output = 'S#2'),
        'Clean control factor C+b failed alongside opposing factors');
    finally
      LStore.Free;
    end;
  finally
    LArgo.Free;
  end;
  WriteLn('False-addition controls (ambiguous=0, opposing=0): OK');
end;

procedure CheckRelabelingAndOrderStability(const ARoot: String);
var
  LFolds: TTransferFolds;
  LFold: TTransferFold;
  LMappedTrain: TMuseSpans;
  LRevDupTrain: TMuseSpans;
  LOrigArgo: TArgoStore;
  LMapArgo: TArgoStore;
  LRevArgo: TArgoStore;
  LOrigIdxPath: String;
  LMapIdxPath: String;
  LRevIdxPath: String;
  LOrigIdx: TGraphEditIndex;
  LMapIdx: TGraphEditIndex;
  LRevIdx: TGraphEditIndex;
  LM1: String;
  LM2: String;
  LM3: String;
  LOrigStore: TGraphEditStore;
  LMapStore: TGraphEditStore;
  LRevStore: TGraphEditStore;
  LOrigProp: TGraphEditProposal;
  LMapProp: TGraphEditProposal;
  LRevProp: TGraphEditProposal;
  LSrcArr: array of TLearningSource;
  LStreamIdx: TGraphEditIndex;
  LStreamIdxPath: String;
  LOrigModel: TMuseModel;
  LErr: String;
  I: Integer;

  function MapBytes(const ASpan: RawByteString): RawByteString;
  var
    K: Integer;
  begin
    SetLength(Result, Length(ASpan));
    for K := 1 to Length(ASpan) do
    begin
      Result[K] := AnsiChar((Ord(ASpan[K]) * 17 + 31) and $FF);
    end;
  end;

  function UnmapBytes(const ASpan: RawByteString): RawByteString;
  var
    K: Integer;
  begin
    SetLength(Result, Length(ASpan));
    for K := 1 to Length(ASpan) do
    begin
      Result[K] := AnsiChar(((Ord(ASpan[K]) - 31) * 241) and $FF);
    end;
  end;

begin
  LFolds := TransferFolds;
  LFold := LFolds[3]; { opaque-nul-reordered binary fold }
  SetLength(LMappedTrain, Length(LFold.Training));
  for I := 0 to High(LFold.Training) do
  begin
    LMappedTrain[I] := MapBytes(LFold.Training[I]);
  end;
  SetLength(LRevDupTrain, Length(LFold.Training) * 2);
  for I := 0 to High(LFold.Training) do
  begin
    LRevDupTrain[I] := LFold.Training[High(LFold.Training) - I];
    LRevDupTrain[Length(LFold.Training) + I] := LFold.Training[I];
  end;

  LOrigArgo := PublishArgoAndEditIndex(IncludeTrailingPathDelimiter(ARoot) +
    'inv-orig', 'edits-inv', 'r1', LFold.Training, DefaultGraphEditOptions,
    LOrigIdxPath, LOrigIdx, LM1);
  LMapArgo := PublishArgoAndEditIndex(IncludeTrailingPathDelimiter(ARoot) +
    'inv-map', 'edits-inv-map', 'r1', LMappedTrain, DefaultGraphEditOptions,
    LMapIdxPath, LMapIdx, LM2);
  LRevArgo := PublishArgoAndEditIndex(IncludeTrailingPathDelimiter(ARoot) +
    'inv-rev', 'edits-inv-rev', 'r1', LRevDupTrain, DefaultGraphEditOptions,
    LRevIdxPath, LRevIdx, LM3);
  try
    Check((LOrigIdx.Stats.AnchorCount = LMapIdx.Stats.AnchorCount) and
      (LOrigIdx.Stats.RuleCount = LMapIdx.Stats.RuleCount) and
      (LOrigIdx.Stats.DistinctRecords = LMapIdx.Stats.DistinctRecords),
      '1-to-1 byte relabeling changed learned edit index structure');
    Check((LOrigIdx.Stats.AnchorCount = LRevIdx.Stats.AnchorCount) and
      (LOrigIdx.Stats.RuleCount = LRevIdx.Stats.RuleCount) and
      (LOrigIdx.Stats.DistinctRecords = LRevIdx.Stats.DistinctRecords),
      'Reversed + duplicated source order changed learned edit index');

    LOrigStore := TGraphEditStore.Create(LOrigIdxPath, 64);
    LMapStore := TGraphEditStore.Create(LMapIdxPath, 64);
    LRevStore := TGraphEditStore.Create(LRevIdxPath, 64);
    try
      for I := 0 to High(LFold.Prompts) do
      begin
        Check(LOrigStore.Propose(LOrigArgo, LFold.Prompts[I],
          EmptyGraphEditMask, LOrigProp) = gesReady, 'Orig inv query failed');
        Check(LMapStore.Propose(LMapArgo, MapBytes(LFold.Prompts[I]),
          EmptyGraphEditMask, LMapProp) = gesReady, 'Mapped inv query failed');
        Check(LRevStore.Propose(LRevArgo, LFold.Prompts[I],
          EmptyGraphEditMask, LRevProp) = gesReady, 'RevDup inv query failed');
        Check((UnmapBytes(LMapProp.Output) = LOrigProp.Output) and
          (LRevProp.Output = LOrigProp.Output) and
          (LOrigProp.TotalSupport = LMapProp.TotalSupport) and
          (LOrigProp.TotalSupport = LRevProp.TotalSupport),
          'Relabeling or reversed/duplicate order altered output or support');
      end;
    finally
      LRevStore.Free;
      LMapStore.Free;
      LOrigStore.Free;
    end;

    { Verify TLearningSource streaming overload produces byte-identical index. }
    LOrigModel := TrainIslandsModel(LFold.Training);
    LSrcArr := nil;
    SetLength(LSrcArr, Length(LFold.Training) + 2);
    try
      for I := 0 to High(LFold.Training) do
      begin
        LSrcArr[I] := Default(TLearningSource);
        LSrcArr[I].ContentId := 'stream-' + IntToStr(I);
        LSrcArr[I].Selected := True;
        LSrcArr[I].Stream := TMemoryStream.Create;
        if Length(LFold.Training[I]) > 0 then
        begin
          LSrcArr[I].Stream.WriteBuffer(LFold.Training[I][1],
            Length(LFold.Training[I]));
        end;
        LSrcArr[I].Stream.Position := 0;
      end;
      I := Length(LFold.Training);
      LSrcArr[I] := Default(TLearningSource);
      LSrcArr[I].ContentId := 'stream-overlength';
      LSrcArr[I].Selected := True;
      LSrcArr[I].Stream := TMemoryStream.Create;
      LSrcArr[I].Stream.WriteBuffer(StringOfChar('x',
        DefaultMaxEditRecordBytes + 1)[1], DefaultMaxEditRecordBytes + 1);
      LSrcArr[I].Stream.Position := 0;
      Inc(I);
      LSrcArr[I] := Default(TLearningSource);
      LSrcArr[I].ContentId := 'stream-unselected';
      LSrcArr[I].Selected := False;
      LSrcArr[I].Stream := TMemoryStream.Create;
      LSrcArr[I].Stream.WriteBuffer(LFold.Training[0][1],
        Length(LFold.Training[0]));
      LSrcArr[I].Stream.Position := 3;
      Check(LearnGraphEditIndex('edits-inv', 'r1', LM1, LSrcArr,
        LOrigModel.Islands, DefaultGraphEditOptions, LStreamIdx),
        'Stream overload LearnGraphEditIndex failed');
      for I := 0 to High(LFold.Training) do
      begin
        Check(LSrcArr[I].Stream.Position = 0,
          'Stream overload changed a selected source position');
      end;
      Check(LSrcArr[Length(LFold.Training)].Stream.Position = 0,
        'Stream overload changed the overlength source position');
      Check(LSrcArr[Length(LFold.Training) + 1].Stream.Position = 3,
        'Stream overload changed an unselected source position');
      LStreamIdxPath := IncludeTrailingPathDelimiter(ARoot) +
        'inv-stream.index';
      Check(TGraphEditWriter.WriteIndex(LStreamIdxPath, LStreamIdx, LErr),
        'Stream overload WriteIndex failed: ' + LErr);
      Check(FileSha256(LStreamIdxPath) = FileSha256(LOrigIdxPath),
        'Stream overload produced a different edits.index than TMuseSpans');
    finally
      for I := 0 to High(LSrcArr) do
      begin
        LSrcArr[I].Stream.Free;
      end;
    end;
  finally
    LRevArgo.Free;
    LMapArgo.Free;
    LOrigArgo.Free;
  end;
  WriteLn('1-to-1 byte relabeling & reversed/duplicate source invariance: OK');
end;

procedure CheckIncrementalRevisionsAndCorruption(const ARoot: String);
var
  LRefFolds: TTransferFolds;
  LCombined: TMuseSpans;
  LSharedRoot: String;
  LArgo1: TArgoStore;
  LArgo2: TArgoStore;
  LIdxPath1: String;
  LIdxPath2: String;
  LIdx1: TGraphEditIndex;
  LIdx2: TGraphEditIndex;
  LM1: String;
  LM2: String;
  LRev1HashBefore: String;
  LRev1HashAfter: String;
  LStore1: TGraphEditStore;
  LStore2: TGraphEditStore;
  LProp: TGraphEditProposal;
  LCorruptPath: String;
  LBytes: TBytes;
  LOut: TFileStream;
  LCorruptStore: TGraphEditStore;
  LErr: String;
  I: Integer;
begin
  LRefFolds := ReferenceFolds;
  LSharedRoot := IncludeTrailingPathDelimiter(ARoot) + 'inc-revs';
  { Rev 1: structured split 0 only. }
  LArgo1 := PublishArgoAndEditIndex(LSharedRoot, 'edits-inc', 'rev-1',
    LRefFolds[0].Training, DefaultGraphEditOptions, LIdxPath1, LIdx1, LM1);
  try
    LRev1HashBefore := FileSha256(LIdxPath1);
    { Rev 2: structured split 0 + question split 0 combined. }
    SetLength(LCombined, Length(LRefFolds[0].Training) +
      Length(LRefFolds[2].Training));
    for I := 0 to High(LRefFolds[0].Training) do
    begin
      LCombined[I] := LRefFolds[0].Training[I];
    end;
    for I := 0 to High(LRefFolds[2].Training) do
    begin
      LCombined[Length(LRefFolds[0].Training) + I] := LRefFolds[2].Training[I];
    end;
    LArgo2 := PublishArgoAndEditIndex(LSharedRoot, 'edits-inc', 'rev-2',
      LCombined, DefaultGraphEditOptions, LIdxPath2, LIdx2, LM2);
    try
      LRev1HashAfter := FileSha256(LIdxPath1);
      Check(LRev1HashBefore = LRev1HashAfter,
        'Building rev-2 mutated immutable rev-1 edits.index');
      LStore1 := TGraphEditStore.Create(LIdxPath1, 64);
      LStore2 := TGraphEditStore.Create(LIdxPath2, 64);
      try
        Check((LStore1.OpenStatus = gesReady) and
          (LStore2.OpenStatus = gesReady), 'Incremental stores open failed');
        { Cross-revision mismatch must fail closed. }
        Check(LStore1.Propose(LArgo2, LRefFolds[0].Prompts[0],
          EmptyGraphEditMask, LProp) = gesIncompatible,
          'rev-1 edit index accepted rev-2 Argo reader');
        Check(LStore2.Propose(LArgo1, LRefFolds[0].Prompts[0],
          EmptyGraphEditMask, LProp) = gesIncompatible,
          'rev-2 edit index accepted rev-1 Argo reader');
        { Rev 1 answers structured, abstains on question. }
        Check((LStore1.Propose(LArgo1, LRefFolds[0].Prompts[0],
          EmptyGraphEditMask, LProp) = gesReady) and
          (LProp.Output = LRefFolds[0].Targets[0]),
          'rev-1 lost structured query after rev-2 publish');
        Check(LStore1.Propose(LArgo1, LRefFolds[2].Prompts[0],
          EmptyGraphEditMask, LProp) = gesNoProposal,
          'rev-1 unexpectedly answered unseen question schema');
        { Rev 2 answers BOTH structured AND question. }
        Check((LStore2.Propose(LArgo2, LRefFolds[0].Prompts[0],
          EmptyGraphEditMask, LProp) = gesReady) and
          (LProp.Output = LRefFolds[0].Targets[0]),
          'rev-2 failed structured query');
        Check((LStore2.Propose(LArgo2, LRefFolds[2].Prompts[0],
          EmptyGraphEditMask, LProp) = gesReady) and
          (LProp.Output = LRefFolds[2].Targets[0]),
          'rev-2 failed added question query');
      finally
        LStore2.Free;
        LStore1.Free;
      end;

      { Integrity test: flipping 1 byte of edits.index must fail FullValidation. }
      LCorruptPath := IncludeTrailingPathDelimiter(ARoot) + 'corrupt.index';
      LBytes := FileBytes(LIdxPath2);
      LBytes[Length(LBytes) div 2] := LBytes[Length(LBytes) div 2] xor $55;
      LOut := TFileStream.Create(LCorruptPath, fmCreate);
      try
        LOut.WriteBuffer(LBytes[0], Length(LBytes));
      finally
        LOut.Free;
      end;
      LCorruptStore := TGraphEditStore.Create(LCorruptPath, 16);
      try
        Check(not LCorruptStore.FullValidation(LErr),
          'Corrupted edits.index passed SHA-256 FullValidation');
      finally
        LCorruptStore.Free;
      end;
    finally
      LArgo2.Free;
    end;
  finally
    LArgo1.Free;
  end;
  WriteLn('Incremental two-revision coexistence & SHA-256 integrity: OK');
end;

procedure CheckDiscoveryLimits(const ARoot: String);
var
  LArgo: TArgoStore;
  LIndex: TGraphEditIndex;
  LIndexPath: String;
  LIslands: TMuseIslands;
  LManifest: String;
  LMatrix: TMatrix;
  LOptions: TGraphEditOptions;
  LProposal: TGraphEditProposal;
  LRecord: Integer;
  LRecords: TMuseSpans;
  LStatus: TGraphEditStatus;
  LStore: TGraphEditStore;
  LTraining: TTraining;
begin
  BuildMatrix(cdBinary, LMatrix);
  BuildTraining(LMatrix, 0, LTraining);
  LOptions := DefaultGraphEditOptions;
  LOptions.MaxKnownPrompts := 1;
  LArgo := PublishArgoAndEditIndex(IncludeTrailingPathDelimiter(ARoot) +
    'limits', 'edits-limits', 'r1', LTraining.Bytes, LOptions,
    LIndexPath, LIndex, LManifest);
  try
    Check(LIndex.Stats.PrunedPrompts > 0, 'Prompt limit did not apply');
    LStore := TGraphEditStore.Create(LIndexPath, 64);
    try
      for LRecord := 0 to High(LTraining.Bytes) do
      begin
        LStatus := LStore.Propose(LArgo, Copy(LTraining.Bytes[LRecord], 1, 4),
          EmptyGraphEditMask, LProposal);
        Check((LStatus in [gesUnchanged, gesLimit]) and (LProposal.Output = ''),
          'Incomplete prompt table permitted an edit on a seen prompt');
      end;
      Check((LStore.Propose(LArgo, #$F0#$10#$20#$7E, EmptyGraphEditMask,
        LProposal) = gesLimit) and (LProposal.Output = ''),
        'Novelty was assumed after pruning known prompts');
    finally
      LStore.Free;
    end;
  finally
    LArgo.Free;
  end;

  SetLength(LIslands, 1);
  LIslands[0].Id := 1;
  LIslands[0].Spans := ['a'];
  LOptions := DefaultGraphEditOptions;
  LOptions.MaxScratchBytes := 1;
  Check((not LearnGraphEditIndex('edits-limits', 'r1', LManifest, LTraining.Bytes,
    LIslands, LOptions, LIndex)) and LIndex.Stats.ScratchLimitReached,
    'Skeleton sample data exceeded the scratch budget');
  LOptions := DefaultGraphEditOptions;
  SetLength(LRecords, MaximumDistinctEditRecords + 2);
  for LRecord := 0 to MaximumDistinctEditRecords - 1 do
  begin
    LRecords[LRecord] := 'a' + AnsiChar(LRecord shr 8) + AnsiChar(LRecord and $FF);
  end;
  LRecords[MaximumDistinctEditRecords] := LRecords[0];
  LRecords[High(LRecords)] := 'new';
  Check((not LearnGraphEditIndex('edits-limits', 'r1', LManifest, LRecords,
    LIslands, LOptions, LIndex)) and LIndex.Stats.RecordLimitReached and
    (LIndex.Stats.SourceRecords = Length(LRecords)) and
    (LIndex.Stats.DistinctRecords = MaximumDistinctEditRecords),
    'Record overflow was ignored or a duplicate consumed capacity');
  WriteLn('Record, sample and prompt limits: OK');
end;

procedure CheckProvenanceAndSaturationControls(const ARoot: String);
var
  LRefFolds: TTransferFolds;
  LModel: TMuseModel;
  LArgoRoot: String;
  LArgo: TArgoStore;
  LRefs: TArgoArtifactReferences;
  LRef: TArgoArtifactReference;
  LManifest: String;
  LWrongDigest: String;
  LColsSingle: array of String;
  LColsInvalid: array of String;
  LOpts: TGraphEditOptions;
  LIdx: TGraphEditIndex;
  LIdxPath: String;
  LStore: TGraphEditStore;
  LBadStore: TGraphEditStore;
  LProp: TGraphEditProposal;
  LErr: String;
  LBigTrain: TMuseSpans;
  LBigCols: array of String;
  LBigIslands: TMuseIslands;
  LNextIsl: Integer;
  LI: Integer;
  LJ: Integer;
  LK: RawByteString;
  LV: RawByteString;
  LKO: RawByteString;
  LVO: RawByteString;
  LTampPath: String;
  LTruncPath: String;
  LBytes: TBytes;
  LOut: TFileStream;
  LSatTrain: TMuseSpans;
  LSatRev: TMuseSpans;
  LSatIslands: TMuseIslands;
  LSatIdxA: TGraphEditIndex;
  LSatIdxB: TGraphEditIndex;
  LPrefix: AnsiChar;
  LRuleIdx: Integer;
  LFound80: Boolean;
  LFoundMod64: Boolean;
  LPayloadOff: Integer;

  procedure AddBigIsland(const ASpan: RawByteString);
  begin
    LBigIslands[LNextIsl] := Default(TMuseIsland);
    LBigIslands[LNextIsl].Id := Cardinal(LNextIsl + 1);
    LBigIslands[LNextIsl].Position.Placed := True;
    SetLength(LBigIslands[LNextIsl].Spans, 1);
    LBigIslands[LNextIsl].Spans[0] := ASpan;
    Inc(LNextIsl);
  end;

  function BigTag(const APrefix: AnsiChar; const ANum: Integer): RawByteString;
  var
    LBase: Integer;
  begin
    if APrefix in ['A'..'Z'] then
    begin
      LBase := Ord('A');
    end
    else
    begin
      LBase := Ord('a');
    end;
    if (APrefix = 'k') or (APrefix = 'K') then
    begin
      Result := AnsiChar(LBase + (ANum mod 13)) +
        AnsiChar(Ord('0') + ((ANum div 13) mod 10)) +
        AnsiChar(LBase + (((ANum * 7) + 3) mod 26));
    end
    else
    begin
      Result := AnsiChar(LBase + 13 + (ANum mod 13)) +
        AnsiChar(Ord('7') + (ANum mod 3)) +
        AnsiChar(LBase + (((ANum * 5) + 1) mod 26));
    end;
  end;

begin
  { 1. Collection provenance: 12 distinct records from ONE collection must
    yield 0 admitted rules when MinDistinctCollections = 2. }
  LRefFolds := ReferenceFolds;
  LModel := TrainIslandsModel(LRefFolds[0].Training);
  LArgoRoot := IncludeTrailingPathDelimiter(ARoot) + 'prov-single';
  Check(TArgoWriter.WriteModel(LArgoRoot, 'edits-prov', 'r1', LModel, LErr),
    'Provenance Argo write failed: ' + LErr);
  Check(TArgoWriter.ListRevisionObjects(LArgoRoot, 'r1', LRefs, LErr) = rsReady,
    'Provenance list objects failed: ' + LErr);
  LManifest := '';
  for LRef in LRefs do
  begin
    if LRef.Kind = aokManifest then
    begin
      LManifest := LRef.Digest;
      Break;
    end;
  end;
  Check(LManifest <> '', 'Missing provenance manifest digest');
  SetLength(LColsSingle, Length(LRefFolds[0].Training));
  for LI := 0 to High(LColsSingle) do
  begin
    LColsSingle[LI] := 'single-collection';
  end;
  LOpts := DefaultGraphEditOptions;
  LOpts.MinDistinctCollections := 2;
  SetLength(LColsInvalid, Length(LRefFolds[0].Training) - 1);
  for LI := 0 to High(LColsInvalid) do
  begin
    LColsInvalid[LI] := 'collection-' + IntToStr(LI);
  end;
  Check(not LearnGraphEditIndex('edits-prov', 'r1', LManifest,
    LRefFolds[0].Training, LColsInvalid, LModel.Islands, LOpts, LIdx),
    'Partial explicit collection identities were silently synthesized');
  SetLength(LColsInvalid, Length(LRefFolds[0].Training));
  for LI := 0 to High(LColsInvalid) do
  begin
    LColsInvalid[LI] := 'collection-' + IntToStr(LI);
  end;
  LColsInvalid[High(LColsInvalid)] := '';
  Check(not LearnGraphEditIndex('edits-prov', 'r1', LManifest,
    LRefFolds[0].Training, LColsInvalid, LModel.Islands, LOpts, LIdx),
    'Blank explicit collection identity was silently synthesized');
  Check(LearnGraphEditIndex('edits-prov', 'r1', LManifest,
    LRefFolds[0].Training, LColsSingle, LModel.Islands, LOpts, LIdx),
    'Single-collection learn failed');
  Check((LIdx.Stats.DistinctCollections = 1) and (LIdx.Stats.RuleCount = 0),
    'Single collection admitted rules despite MinDistinctCollections=2');
  LIdxPath := IncludeTrailingPathDelimiter(LArgoRoot) + 'revisions' +
    PathDelim + 'r1' + PathDelim + 'edits.index';
  Check(TGraphEditWriter.WriteIndex(LIdxPath, LIdx, LErr),
    'WriteIndex single-collection failed: ' + LErr);
  LArgo := TArgoStore.Create(LArgoRoot, 'r1', 64);
  try
    LStore := TGraphEditStore.Create(LIdxPath, LManifest, 64);
    try
      Check(LStore.OpenStatus = gesReady, 'Single-col store open failed');
      Check(LStore.Propose(LArgo, LRefFolds[0].Prompts[0], EmptyGraphEditMask,
        LProp) = gesNoProposal,
        'Single-collection index emitted a proposal');
    finally
      LStore.Free;
    end;
  finally
    LArgo.Free;
  end;

  { 2. Provenance past 64 ordinals: build 80 distinct collections for v0 AND
    ensure a 2-record key (kMod) appears ONLY at ordinals 1 and 65 (colliding
    mod 64 in SourceMask!) from 2 distinct collections -> must still count
    DistinctCollections = 2 (and 80 for v0 > 64!). }
  SetLength(LBigIslands, (81 + 3) * 2);
  LNextIsl := 0;
  for LI := 0 to 80 do
  begin
    AddBigIsland(BigTag('k', LI));
    AddBigIsland(BigTag('K', LI));
  end;
  for LJ := 0 to 2 do
  begin
    AddBigIsland(BigTag('v', LJ));
    AddBigIsland(BigTag('V', LJ));
  end;
  { Arrange records so k0 appears at index 0 (col-0) and index 64 (col-64),
    while k1..k79 each pair with v0 across distinct collections col-1..col-79
    and k1..k3 also pair with v1, v2. }
  LBigTrain := nil;
  LBigCols := nil;
  SetLength(LBigTrain, 80 + 6);
  SetLength(LBigCols, Length(LBigTrain));
  { Ordinal 1 (index 0): k0 + v0 in col-0 }
  LBigTrain[0] := 'P[' + BigTag('k', 0) + '|' + BigTag('v', 0) + ']=>(' +
    BigTag('K', 0) + ':' + BigTag('V', 0) + ')';
  LBigCols[0] := 'col-0';
  { Ordinals 2..64 (indices 1..63): k1..k63 + v0 in col-1..col-63 }
  for LI := 1 to 63 do
  begin
    LBigTrain[LI] := 'P[' + BigTag('k', LI) + '|' + BigTag('v', 0) + ']=>(' +
      BigTag('K', LI) + ':' + BigTag('V', 0) + ')';
    LBigCols[LI] := 'col-' + IntToStr(LI);
  end;
  { Ordinal 65 (index 64): k0 + v1 in col-64 -> collides mod 64 with col-0! }
  LBigTrain[64] := 'P[' + BigTag('k', 0) + '|' + BigTag('v', 1) + ']=>(' +
    BigTag('K', 0) + ':' + BigTag('V', 1) + ')';
  LBigCols[64] := 'col-64';
  { Ordinals 66..80 (indices 65..79): k64..k78 + v0 in col-65..col-79 }
  for LI := 65 to 79 do
  begin
    LBigTrain[LI] := 'P[' + BigTag('k', LI - 1) + '|' + BigTag('v', 0) +
      ']=>(' + BigTag('K', LI - 1) + ':' + BigTag('V', 0) + ')';
    LBigCols[LI] := 'col-' + IntToStr(LI);
  end;
  { Extra records so k1..k3 and v1..v2 also have >= 2 distinct collections. }
  LBigTrain[80] := 'P[' + BigTag('k', 1) + '|' + BigTag('v', 1) + ']=>(' +
    BigTag('K', 1) + ':' + BigTag('V', 1) + ')';
  LBigCols[80] := 'col-80';
  LBigTrain[81] := 'P[' + BigTag('k', 2) + '|' + BigTag('v', 1) + ']=>(' +
    BigTag('K', 2) + ':' + BigTag('V', 1) + ')';
  LBigCols[81] := 'col-81';
  LBigTrain[82] := 'P[' + BigTag('k', 1) + '|' + BigTag('v', 2) + ']=>(' +
    BigTag('K', 1) + ':' + BigTag('V', 2) + ')';
  LBigCols[82] := 'col-82';
  LBigTrain[83] := 'P[' + BigTag('k', 2) + '|' + BigTag('v', 2) + ']=>(' +
    BigTag('K', 2) + ':' + BigTag('V', 2) + ')';
  LBigCols[83] := 'col-83';
  LBigTrain[84] := 'P[' + BigTag('k', 3) + '|' + BigTag('v', 2) + ']=>(' +
    BigTag('K', 3) + ':' + BigTag('V', 2) + ')';
  LBigCols[84] := 'col-84';
  LBigTrain[85] := 'P[' + BigTag('k', 80) + '|' + BigTag('v', 0) + ']=>(' +
    BigTag('K', 80) + ':' + BigTag('V', 0) + ')';
  LBigCols[85] := 'col-85';

  LOpts := DefaultGraphEditOptions;
  LOpts.MinDistinctCollections := 2;
  Check(LearnGraphEditIndex('edits-prov64', 'r1', StringOfChar('a', 64),
    LBigTrain, LBigCols, LBigIslands, LOpts, LIdx),
    'Mod-64 provenance learn failed');
  Check(LIdx.Stats.DistinctCollections = 86,
    'DistinctCollections did not track >64 collections exactly');
  LFoundMod64 := False;
  LFound80 := False;
  for LRuleIdx := 0 to High(LIdx.Rules) do
  begin
    if (LIdx.Rules[LRuleIdx].DstSlot = 2) and
      (LIdx.Rules[LRuleIdx].ConditionSpan = BigTag('k', 0)) and
      (LIdx.Rules[LRuleIdx].TargetOutputSpan = BigTag('K', 0)) then
    begin
      Check(LIdx.Rules[LRuleIdx].DistinctCollections = 2,
        'Ordinals 1 & 65 wrapped in DistinctCollections');
      LFoundMod64 := True;
    end;
    if (LIdx.Rules[LRuleIdx].DstSlot = 3) and
      (LIdx.Rules[LRuleIdx].ConditionSpan = BigTag('v', 0)) and
      (LIdx.Rules[LRuleIdx].TargetOutputSpan = BigTag('V', 0)) then
    begin
      Check(LIdx.Rules[LRuleIdx].DistinctCollections = 80,
        'Rule past 64 collections did not record exact 80 collections');
      LFound80 := True;
    end;
  end;
  Check(LFoundMod64 and LFound80,
    'Missing expected mod-64 or >64 collection rules');

  { 3. Exact manifest digest binding & fail-closed unverified/truncated page. }
  LArgoRoot := IncludeTrailingPathDelimiter(ARoot) + 'prov-manifest';
  LArgo := PublishArgoAndEditIndex(LArgoRoot, 'edits-manifest', 'r1',
    LRefFolds[0].Training, DefaultGraphEditOptions, LIdxPath, LIdx, LManifest);
  try
    if LManifest[1] = '0' then
    begin
      LWrongDigest := '1' + Copy(LManifest, 2, MaxInt);
    end
    else
    begin
      LWrongDigest := '0' + Copy(LManifest, 2, MaxInt);
    end;
    LBadStore := TGraphEditStore.Create(LIdxPath, LWrongDigest, 32);
    try
      Check(LBadStore.OpenStatus = gesIncompatible,
        'Wrong manifest digest was not rejected at open');
      Check(LBadStore.Propose(LArgo, LRefFolds[0].Prompts[0],
        EmptyGraphEditMask, LProp) = gesIncompatible,
        'Wrong manifest digest was not rejected at Propose');
    finally
      LBadStore.Free;
    end;

    { Flip 1 byte in rule/prompt payload (keeping header intact) and query
      WITHOUT calling FullValidation: per-page SHA-256 must fail closed! }
    LBytes := FileBytes(LIdxPath);
    LTampPath := IncludeTrailingPathDelimiter(ARoot) + 'tamp-page.index';
    LPayloadOff := Max(256, Length(LBytes) - 96);
    if LPayloadOff >= Length(LBytes) - 48 then
    begin
      LPayloadOff := Length(LBytes) div 2;
    end;
    LBytes[LPayloadOff] := LBytes[LPayloadOff] xor $3C;
    LOut := TFileStream.Create(LTampPath, fmCreate);
    try
      LOut.WriteBuffer(LBytes[0], Length(LBytes));
    finally
      LOut.Free;
    end;
    LBadStore := TGraphEditStore.Create(LTampPath, LManifest, 32);
    try
      Check((LBadStore.OpenStatus = gesDamaged) or
        (LBadStore.Propose(LArgo, LRefFolds[0].Prompts[0], EmptyGraphEditMask,
        LProp) = gesDamaged),
        'Tampered payload page was not caught fail-closed');
    finally
      LBadStore.Free;
    end;

    { Truncated file must fail closed at open with gesDamaged. }
    LBytes := FileBytes(LIdxPath);
    LTruncPath := IncludeTrailingPathDelimiter(ARoot) + 'trunc-page.index';
    LOut := TFileStream.Create(LTruncPath, fmCreate);
    try
      LOut.WriteBuffer(LBytes[0], Length(LBytes) div 2);
    finally
      LOut.Free;
    end;
    LBadStore := TGraphEditStore.Create(LTruncPath, LManifest, 32);
    try
      Check(LBadStore.OpenStatus = gesDamaged,
        'Truncated edits.index did not fail closed with gesDamaged');
    finally
      LBadStore.Free;
    end;
  finally
    LArgo.Free;
  end;

  { 4. Saturated anchors (2 of 4 families) and saturated rule eviction (8 of 32)
    must stay order-invariant when training records are reversed. }
  LSatTrain := nil;
  LSatIslands := nil;
  SetLength(LSatIslands, 1);
  LSatIslands[0] := Default(TMuseIsland);
  LSatIslands[0].Id := 1;
  LSatIslands[0].Position.Placed := True;
  LSatIslands[0].Spans := [
    'aa', 'bb', 'cc', 'dd', '11', '22', '33', '44',
    'AA', 'BB', 'CC', 'DD', '66', '77', '88', '99'
  ];
  for LPrefix in ['A', 'B', 'C', 'D'] do
  begin
    for LI := 0 to 3 do
    begin
      LK := StringOfChar(AnsiChar(Ord('a') + LI), 2);
      LKO := StringOfChar(AnsiChar(Ord('A') + LI), 2);
      for LJ := 0 to 3 do
      begin
        if (LPrefix in ['C', 'D']) and (LJ = 3) then
        begin
          Continue;
        end;
        LV := StringOfChar(AnsiChar(Ord('1') + LJ), 2);
        LVO := StringOfChar(AnsiChar(Ord('6') + LJ), 2);
        SetLength(LSatTrain, Length(LSatTrain) + 1);
        LSatTrain[High(LSatTrain)] := LPrefix + ':' + LK + '+' + LV + '=>' +
          LKO + '/' + LVO;
      end;
    end;
  end;
  SetLength(LSatRev, Length(LSatTrain));
  for LI := 0 to High(LSatTrain) do
  begin
    LSatRev[LI] := LSatTrain[High(LSatTrain) - LI];
  end;
  LOpts := DefaultGraphEditOptions;
  LOpts.MaxAnchors := 2;
  LOpts.MaxRules := 8;
  Check(LearnGraphEditIndex('edits-sat', 'r1', StringOfChar('b', 64),
    LSatTrain, LSatIslands, LOpts, LSatIdxA), 'Sat learn A failed');
  Check(LearnGraphEditIndex('edits-sat', 'r1', StringOfChar('b', 64),
    LSatRev, LSatIslands, LOpts, LSatIdxB), 'Sat learn B failed');
  Check((LSatIdxA.Stats.AnchorCount = 2) and
    (LSatIdxA.Stats.PrunedAnchors = 2) and
    (LSatIdxA.Stats.RuleCount = 8) and
    (LSatIdxA.Stats.PrunedRules > 0),
    'Saturation controls did not exercise anchor and rule pruning');
  Check((LSatIdxA.Stats.AnchorCount = LSatIdxB.Stats.AnchorCount) and
    (LSatIdxA.Stats.PrunedAnchors = LSatIdxB.Stats.PrunedAnchors) and
    (LSatIdxA.Stats.RuleCount = LSatIdxB.Stats.RuleCount) and
    (LSatIdxA.Stats.PrunedRules = LSatIdxB.Stats.PrunedRules),
    'Reordered input changed saturated anchor/rule pruning counts');
  for LRuleIdx := 0 to High(LSatIdxA.Rules) do
  begin
    Check((LSatIdxA.Rules[LRuleIdx].AnchorId =
      LSatIdxB.Rules[LRuleIdx].AnchorId) and
      (LSatIdxA.Rules[LRuleIdx].SrcSlot = LSatIdxB.Rules[LRuleIdx].SrcSlot) and
      (LSatIdxA.Rules[LRuleIdx].DstSlot = LSatIdxB.Rules[LRuleIdx].DstSlot) and
      (LSatIdxA.Rules[LRuleIdx].ConditionSpan =
      LSatIdxB.Rules[LRuleIdx].ConditionSpan) and
      (LSatIdxA.Rules[LRuleIdx].TargetOutputSpan =
      LSatIdxB.Rules[LRuleIdx].TargetOutputSpan) and
      (LSatIdxA.Rules[LRuleIdx].Support = LSatIdxB.Rules[LRuleIdx].Support),
      'Reordered input changed surviving rules under saturation');
  end;
  WriteLn('Collection provenance (>64), manifest binding, fail-closed pages ' +
    '& saturated reordering: OK');
end;

procedure CheckBoundedScaling(const ARoot: String);
const
  CRowCounts: array[0..2] of Integer = (25, 50, 100);
  CCols = 20;
var
  LStep: Integer;
  LRows: Integer;
  LTrain: TMuseSpans;
  LHeldPrompts: TMuseSpans;
  LHeldTargets: TMuseSpans;
  LIslands: TMuseIslands;
  LIdx: TGraphEditIndex;
  LOpts: TGraphEditOptions;
  LIdxPath: String;
  LArgoRoot: String;
  LArgo: TArgoStore;
  LStore: TGraphEditStore;
  LModel: TMuseModel;
  LProp: TGraphEditProposal;
  LFileData: TBytes;
  LErr: String;
  LStartMs: QWord;
  LLearnMs: QWord;
  LQueryMs: QWord;
  LR: Integer;
  LC: Integer;
  LKey: RawByteString;
  LVal: RawByteString;
  LKeyOut: RawByteString;
  LValOut: RawByteString;
  LP: RawByteString;
  LO: RawByteString;
  LNextSpan: Integer;
  LHits: Integer;
  LColdBytes: Int64;
  LWarmBytes: Int64;
  LActiveTotal: Integer;

  function TagOf(const APrefix: AnsiChar; const ANum: Integer): RawByteString;
  var
    LHalfBase: Integer;
    LFullBase: Integer;
    LDiv: Integer;
  begin
    case APrefix of
      'k':
        begin
          LHalfBase := Ord('a');
          LFullBase := Ord('a');
          LDiv := 13;
        end;
      'v':
        begin
          LHalfBase := Ord('n');
          LFullBase := Ord('a');
          LDiv := 5;
        end;
      'K':
        begin
          LHalfBase := Ord('A');
          LFullBase := Ord('A');
          LDiv := 13;
        end;
    else
      begin
        LHalfBase := Ord('N');
        LFullBase := Ord('A');
        LDiv := 5;
      end;
    end;
    Result := AnsiChar(LHalfBase + (ANum mod 13)) +
      AnsiChar(Ord('0') + ((ANum div LDiv) mod 10)) +
      AnsiChar(LFullBase + (((ANum * 7) + 5) mod 26));
  end;

  procedure AddSpanIsland(const ASpan: RawByteString);
  begin
    LIslands[LNextSpan] := Default(TMuseIsland);
    LIslands[LNextSpan].Id := Cardinal(LNextSpan + 1);
    LIslands[LNextSpan].Position.Placed := True;
    SetLength(LIslands[LNextSpan].Spans, 1);
    LIslands[LNextSpan].Spans[0] := ASpan;
    Inc(LNextSpan);
  end;

begin
  { Prove bounded O(N) scaling at R = 480, 980, and 1,980 records (far beyond
    O(R^4) 32-record ceiling) with strict caps, 0 raw record retention, exact
    held-out reconstruction, and cold vs warm disk read accounting. }
  for LStep := 0 to High(CRowCounts) do
  begin
    LRows := CRowCounts[LStep];
    LTrain := nil;
    LHeldPrompts := nil;
    LHeldTargets := nil;
    SetLength(LIslands, (LRows + CCols) * 2);
    LNextSpan := 0;
    for LR := 0 to LRows - 1 do
    begin
      AddSpanIsland(TagOf('k', LR));
      AddSpanIsland(TagOf('K', LR));
    end;
    for LC := 0 to CCols - 1 do
    begin
      AddSpanIsland(TagOf('v', LC));
      AddSpanIsland(TagOf('V', LC));
    end;
    for LR := 0 to LRows - 1 do
    begin
      LKey := TagOf('k', LR);
      LKeyOut := TagOf('K', LR);
      for LC := 0 to CCols - 1 do
      begin
        LVal := TagOf('v', LC);
        LValOut := TagOf('V', LC);
        LP := 'S[' + LKey + '|' + LVal + ']=>';
        LO := '(' + LKeyOut + ':' + LValOut + ')';
        if (LR < CCols) and (LC = LR) then
        begin
          SetLength(LHeldPrompts, Length(LHeldPrompts) + 1);
          SetLength(LHeldTargets, Length(LHeldTargets) + 1);
          LHeldPrompts[High(LHeldPrompts)] := LP;
          LHeldTargets[High(LHeldTargets)] := LO;
        end
        else
        begin
          SetLength(LTrain, Length(LTrain) + 1);
          LTrain[High(LTrain)] := LP + LO;
        end;
      end;
    end;

    LOpts := DefaultGraphEditOptions;
    LOpts.MaxAnchors := 16;
    LOpts.MaxRules := 2048;
    LOpts.MaxKnownPrompts := 8192;
    LStartMs := GetTickCount64;
    Check(LearnGraphEditIndex('edits-scale', 'r' + IntToStr(LStep),
      StringOfChar('0', 64), LTrain, LIslands, LOpts, LIdx),
      'Scale LearnGraphEditIndex failed');
    LLearnMs := GetTickCount64 - LStartMs;

    Check((LIdx.Stats.AnchorCount = 1) and
      (LIdx.Stats.PrunedPrompts = 0) and
      (LIdx.Stats.RuleCount <= LOpts.MaxRules) and
      (LIdx.Stats.KnownPromptCount <= LOpts.MaxKnownPrompts),
      'Scale index exceeded strict bounds');

    LArgoRoot := IncludeTrailingPathDelimiter(ARoot) + 'scale-' +
      IntToStr(LStep);
    LModel := Default(TMuseModel);
    LModel.Islands := LIslands;
    Check(TArgoWriter.WriteModel(LArgoRoot, 'edits-scale',
      'r' + IntToStr(LStep), LModel, LErr), 'Scale Argo write failed: ' + LErr);
    LIdxPath := IncludeTrailingPathDelimiter(LArgoRoot) + 'revisions' +
      PathDelim + 'r' + IntToStr(LStep) + PathDelim + 'edits.index';
    Check(TGraphEditWriter.WriteIndex(LIdxPath, LIdx, LErr),
      'Scale WriteIndex failed: ' + LErr);

    { Verify zero raw training records stored in edits.index. }
    LFileData := FileBytes(LIdxPath);
    Check((not BytesContainRaw(LFileData, LTrain[0])) and
      (not BytesContainRaw(LFileData, LTrain[High(LTrain)])),
      'Scale edits.index retained raw training records');

    LArgo := TArgoStore.Create(LArgoRoot, 'r' + IntToStr(LStep), 64);
    LStore := TGraphEditStore.Create(LIdxPath, 64);
    try
      Check((LArgo.OpenStatus = rsReady) and (LStore.OpenStatus = gesReady),
        'Scale store open failed');
      LStartMs := GetTickCount64;
      LHits := 0;
      LColdBytes := 0;
      LActiveTotal := 0;
      for LR := 0 to High(LHeldPrompts) do
      begin
        if (LStore.Propose(LArgo, LHeldPrompts[LR], EmptyGraphEditMask,
          LProp) = gesReady) and (LProp.Output = LHeldTargets[LR]) then
        begin
          Inc(LHits);
        end;
        Inc(LColdBytes, LProp.ReadStats.ColdBytesRead);
        Inc(LActiveTotal, LProp.ReadStats.ActiveIslands);
      end;
      LQueryMs := GetTickCount64 - LStartMs;
      Check(LHits = Length(LHeldPrompts),
        'Scale held-out queries did not achieve 100% accuracy');
      Check((LColdBytes > 0) and (LActiveTotal >= Length(LHeldPrompts) * 4),
        'Scale cold queries reported missing disk bytes or active islands');
      { Warm replay must read 0 bytes from disk. }
      LWarmBytes := 0;
      for LR := 0 to High(LHeldPrompts) do
      begin
        Check((LStore.Propose(LArgo, LHeldPrompts[LR], EmptyGraphEditMask,
          LProp) = gesReady) and (LProp.Output = LHeldTargets[LR]),
          'Scale warm replay failed');
        Inc(LWarmBytes, LProp.ReadStats.ColdBytesRead +
          LProp.ReadStats.WarmBytesRead);
      end;
      Check(LWarmBytes = 0, 'Scale warm replay read non-zero disk bytes');
      Check(LStore.FullValidation(LErr) and LStore.LastValidationStats.Passed,
        'Scale FullValidation failed: ' + LErr);
      Check((LStore.Stats.AnchorLiteralBytes > 0) and
        (LStore.Stats.RuleSpanBytes > 0) and
        (LStore.Stats.UniqueRuleSpanBytes > 0) and
        (LStore.Stats.UniqueRuleSpanBytes <= LStore.Stats.RuleSpanBytes) and
        (LStore.Stats.PageHashBytes > 0) and
        (LStore.LastValidationStats.BytesRead = LStore.Stats.IndexBytes),
        'Scale storage or validation accounting incomplete');
      WriteLn('scale records=', Length(LTrain), ' islands=', Length(LIslands),
        ' learn-ms=', LLearnMs, ' query-ms=', LQueryMs,
        ' rules=', LIdx.Stats.RuleCount,
        ' index-bytes=', LStore.Stats.IndexBytes,
        ' lit-bytes=', LStore.Stats.AnchorLiteralBytes,
        ' span-bytes=', LStore.Stats.RuleSpanBytes,
        ' unique-span-bytes=', LStore.Stats.UniqueRuleSpanBytes,
        ' page-hash-bytes=', LStore.Stats.PageHashBytes,
        ' val-bytes=', LStore.LastValidationStats.BytesRead,
        ' val-ms=', LStore.LastValidationStats.WallMs,
        ' cold-bytes=', LColdBytes, ' warm-bytes=', LWarmBytes,
        ' active-islands=', LActiveTotal,
        ' exact=', LHits, '/', Length(LHeldPrompts));
    finally
      LStore.Free;
      LArgo.Free;
    end;
  end;
end;

var
  LRoot: String;
  LOwnsRoot: Boolean;
  LGuid: TGUID;
  LDevExact: Integer;
  LDevTotal: Integer;
  LDevShufFalse: Integer;
  LDevUnchFalse: Integer;
  LDevColdBytes: Int64;
  LDevWarmBytes: Int64;
  LDevActiveIslands: Integer;
  LFreshExact: Integer;
  LFreshTotal: Integer;
  LFreshShufFalse: Integer;
  LFreshUnchFalse: Integer;
  LFreshColdBytes: Int64;
  LFreshWarmBytes: Int64;
  LFreshActiveIslands: Integer;
begin
  LOwnsRoot := False;
  if ParamCount >= 1 then
  begin
    LRoot := ParamStr(1);
    ForceDirectories(LRoot);
  end
  else
  begin
    CreateGUID(LGuid);
    LRoot := IncludeTrailingPathDelimiter(GetTempDir(False)) +
      'muse-edits-' + StringReplace(StringReplace(GUIDToString(LGuid), '{', '',
      [rfReplaceAll]), '}', '', [rfReplaceAll]);
    ForceDirectories(LRoot);
    LOwnsRoot := True;
  end;
  try
    RunFoldSuite(LRoot, 'dev', ReferenceFolds, LDevExact, LDevTotal,
      LDevShufFalse, LDevUnchFalse, LDevColdBytes, LDevWarmBytes,
      LDevActiveIslands);
    WriteLn('Development folds: exact=', LDevExact, '/', LDevTotal,
      ' shuffled-false=', LDevShufFalse, ' unchanged-false=', LDevUnchFalse,
      ' cold-bytes=', LDevColdBytes, ' warm-bytes=', LDevWarmBytes,
      ' active-islands=', LDevActiveIslands);
    Check((LDevExact = 32) and (LDevTotal = 32) and
      (LDevShufFalse = 0) and (LDevUnchFalse = 0) and
      (LDevColdBytes > 0) and (LDevWarmBytes = 0),
      'Development fold suite failed');

    RunFoldSuite(LRoot, 'fresh', TransferFolds, LFreshExact, LFreshTotal,
      LFreshShufFalse, LFreshUnchFalse, LFreshColdBytes, LFreshWarmBytes,
      LFreshActiveIslands);
    WriteLn('Fresh withheld folds: exact=', LFreshExact, '/', LFreshTotal,
      ' shuffled-false=', LFreshShufFalse, ' unchanged-false=', LFreshUnchFalse,
      ' cold-bytes=', LFreshColdBytes, ' warm-bytes=', LFreshWarmBytes,
      ' active-islands=', LFreshActiveIslands);
    Check((LFreshExact = 25) and (LFreshTotal = 25) and
      (LFreshShufFalse = 0) and (LFreshUnchFalse = 0) and
      (LFreshColdBytes > 0) and (LFreshWarmBytes = 0),
      'Fresh withheld fold suite failed');

    CheckForcedFirstFieldRetrieval(LRoot);
    CheckAmbiguousAndOpposingControls(LRoot);
    CheckRelabelingAndOrderStability(LRoot);
    CheckIncrementalRevisionsAndCorruption(LRoot);
    CheckDiscoveryLimits(LRoot);
    CheckProvenanceAndSaturationControls(LRoot);
    CheckBoundedScaling(LRoot);
    WriteLn('PASS Muse bounded disk-backed graph-edit index');
  finally
    if LOwnsRoot then
    begin
      RemoveTree(LRoot);
    end;
  end;
end.
