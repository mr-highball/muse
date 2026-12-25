(*
Copyright (c) 2026 mr-highball
SPDX-License-Identifier: LicenseRef-Muse-NC-1.0
Muse - noncommercial research and use with attribution.
Commercial use requires written permission. See LICENSE and NOTICE.md.
*)

program MuseTransforms;

{$mode delphi}
{$H+}

uses
  {$IFDEF UNIX}
  cthreads,
  {$ENDIF}
  Classes,
  SysUtils,
  argo.store,
  muse.analogies,
  muse.checks,
  muse.clouds,
  muse.compositioncases,
  muse.generation,
  muse.learning,
  muse.linktransfer,
  muse.lookup,
  muse.model,
  muse.transfercases,
  muse.transformations,
  muse.transformsolve;

const
  Seeds = 64;
  Revision = 'transform-test-1';

type
  TVotes = record
    Choices: array[0..Seeds - 1] of RawByteString;
    Counts: array[0..Seeds - 1] of Integer;
    Count: Integer;
  end;
  TModeResult = record
    Samples: array[0..Seeds - 1] of RawByteString;
    Winner: RawByteString;
    HasWinner: Boolean;
    Disagreements: Integer;
  end;
  TResults = array[TTransformMode] of TModeResult;
  TModeTotals = record
    Exact: Integer;
    Swapped: Integer;
    SwappedTrials: Integer;
    WithDirect: Integer;
    Trials: Integer;
    Inconsistent: Integer;
    Copied: Integer;
    Ties: Integer;
  end;
  TPathOutcome = record
    Status: TPathResolution;
    Bytes: RawByteString;
    Reads: Integer;
    Removed: Integer;
  end;
  TPathOutcomes = array[TPathMode] of TPathOutcome;
  TPathTotals = record
    Resolved: Integer;
    Exact: Integer;
    Recovered: Integer;
    Lost: Integer;
    Removed: Integer;
    Tied: Integer;
    Conflict: Integer;
    Reads: Integer;
  end;
  TTotals = record
    Paths: array[TPathMode] of TPathTotals;
    Queries: Integer;
    Proposed: Integer;
    Native: Integer;
    WideNative: Integer;
    Oversize: Integer;
    Analogy: Integer;
    Shuffled: Integer;
    ShuffledProposed: Integer;
    Direct: Integer;
    Rebuilt: Integer;
    Recovered: Integer;
    RebuiltJoint: Integer;
    Masked: array[0..1] of Integer;
    Lost: array[0..1] of Integer;
    OwnerReads: Integer;
    Repeated: Integer;
    Corrected: Integer;
    Modes: array[TTransformMode] of TModeTotals;
  end;

function Hex(const AValue: RawByteString): String;
var
  LByte: AnsiChar;
begin
  Result := '';
  for LByte in AValue do
  begin
    Result := Result + IntToHex(Byte(LByte), 2);
  end;
end;

function Learn(const ATraining: TMuseSpans): TMuseModel;
var
  LSources: array of TLearningSource;
  LLimits: TLearningLimits;
  LClouds: TCloudLearnOptions;
  LReport: TLearningResult;
  LStats: TCloudLearnStats;
  LIndex: Integer;
begin
  LSources := nil;
  SetLength(LSources, Length(ATraining));
  try
    for LIndex := 0 to High(ATraining) do
    begin
      LSources[LIndex].ContentId := 'example-' + IntToStr(LIndex);
      LSources[LIndex].Selected := True;
      LSources[LIndex].Stream := TMemoryStream.Create;
      if Length(ATraining[LIndex]) > 0 then
      begin
        LSources[LIndex].Stream.WriteBuffer(ATraining[LIndex][1], Length(ATraining[LIndex]));
      end;
      LSources[LIndex].Stream.Position := 0;
    end;
    LLimits := DefaultLearningLimits;
    LLimits.MaxDistance := 32;
    LClouds := DefaultCloudLearnOptions;
    LClouds.MaxSequenceBytes := 32;
    Result := LearnModel(LSources, LLimits, LClouds, LReport, LStats);
    Check(LReport.SelectedBytes > 0, 'No training bytes selected');
  finally
    for LIndex := 0 to High(LSources) do
    begin
      LSources[LIndex].Stream.Free;
    end;
  end;
end;

function Seed(const AIndex: Integer): Cardinal;
begin
  Result := Cardinal((QWord(AIndex) * 2654435761) and $FFFFFFFF);
end;

function Native(const AReader: TMuseReader; const APrompt: RawByteString;
  const ASeed: Cardinal; const AWide: Boolean): TReplyGraph;
var
  LOptions: TGenerationOptions;
begin
  LOptions := BaselineGenerationOptions;
  LOptions.Seed := ASeed;
  LOptions.MaxBytes := 32;
  if AWide then
  begin
    LOptions.MaxBytes := MaximumRecordBytes;
    LOptions.MaxRounds := MaximumRecordBytes;
  end;
  LOptions.Lookup.Probes := 128;
  LOptions.Lookup.Islands := 16;
  LOptions.Lookup.Links := 512;
  LOptions.Lookup.Depth := 2;
  LOptions.CloudLookup := DefaultCloudLookupLimits;
  LOptions.CloudLookup.Probes := 64;
  LOptions.CloudLookup.Clouds := 8;
  LOptions.CloudLookup.Transitions := 32;
  LOptions.CloudLookup.MaxActiveStates := 8;
  Result := Generate(AReader, APrompt, nil, LOptions);
end;

procedure Vote(var AVotes: TVotes; const AValue: RawByteString);
var
  LIndex: Integer;
begin
  LIndex := 0;
  while (LIndex < AVotes.Count) and (AVotes.Choices[LIndex] <> AValue) do
  begin
    Inc(LIndex);
  end;
  if LIndex = AVotes.Count then
  begin
    Inc(AVotes.Count);
    AVotes.Choices[LIndex] := AValue;
  end;
  Inc(AVotes.Counts[LIndex]);
end;

function Consistent(const AGraph: TTransformGraph;
  const AAssignment: TAssignments): Boolean;
var
  LIndex: Integer;
  LOther: Integer;
begin
  for LIndex := 0 to High(AGraph.Patches) do
  begin
    for LOther := 0 to LIndex - 1 do
    begin
      if (AGraph.Patches[LIndex].Factor = AGraph.Patches[LOther].Factor) and
        (AAssignment[LIndex] <> AAssignment[LOther]) then
      begin
        Exit(False);
      end;
    end;
  end;
  Result := True;
end;

function Sample(const AGraph: TTransformGraph; const AMode: TTransformMode;
  const ASwap: Boolean = False): TModeResult;
var
  LIndex: Integer;
  LChoices: TAssignments;
  LVotes: TVotes;
  LBest: Integer;
begin
  Result := Default(TModeResult);
  LVotes := Default(TVotes);
  for LIndex := 0 to Seeds - 1 do
  begin
    Check(SolveTransform(AGraph, AMode, Seed(LIndex), LChoices, -1, -1, ASwap), 'Failed transform collapse');
    if not Consistent(AGraph, LChoices) then
    begin
      Inc(Result.Disagreements);
      Check(AMode in [tmSeparate, tmScored], 'Connected responses disagreed');
    end;
    Result.Samples[LIndex] := Render(AGraph, LChoices);
    Vote(LVotes, Result.Samples[LIndex]);
  end;
  LBest := 0;
  for LIndex := 0 to LVotes.Count - 1 do
  begin
    if LVotes.Counts[LIndex] > LBest then
    begin
      LBest := LVotes.Counts[LIndex];
      Result.Winner := LVotes.Choices[LIndex];
      Result.HasWinner := True;
    end
    else if LVotes.Counts[LIndex] = LBest then
    begin
      Result.HasWinner := False;
    end;
  end;
  if not Result.HasWinner then
  begin
    Result.Winner := '';
  end;
end;

procedure CheckBinding(const AGraph: TTransformGraph; var ATotals: TTotals);
var
  LIndex: Integer;
  LOther: Integer;
  LChoices: TAssignments;
begin
  for LIndex := 0 to High(AGraph.Patches) do
  begin
    for LOther := 0 to LIndex - 1 do
    begin
      if AGraph.Patches[LIndex].Factor <> AGraph.Patches[LOther].Factor then
      begin
        Continue;
      end;
      Inc(ATotals.Repeated);
      Check(SolveTransform(AGraph, tmBoth, 42, LChoices, LIndex),
        'Pinned anchor assignment failed');
      Check(not LChoices[LOther], 'Later output did not constrain the earlier one');
      Check(not SolveTransform(AGraph, tmBoth, 42, LChoices, LIndex, LOther),
        'Conflicting linked pins should be infeasible');
      Check(SolveTransform(AGraph, tmSeparate, 42, LChoices, LIndex, LOther),
        'Removing the repeat link failed to restore feasibility');
      Check(not LChoices[LIndex] and LChoices[LOther], 'Independent pins not retained');
      Inc(ATotals.Corrected);
      Exit;
    end;
  end;
end;

function Copied(const ARecords: TMuseSpans; const AMarker, ABytes: RawByteString): Boolean;
var
  LRecord: RawByteString;
  LAt: Integer;
begin
  for LRecord in ARecords do
  begin
    LAt := Pos(AMarker, LRecord);
    if (LAt > 0) and (Copy(LRecord, LAt + Length(AMarker), MaxInt) = ABytes) then
    begin
      Exit(True);
    end;
  end;
  Result := False;
end;

procedure CheckHiddenPayload(const AReader: TMuseReader;
  const AGraph: TTransformGraph; const AAvailable: Boolean; const AExpected: RawByteString;
  out APaths: TPathOutcomes);
var
  LHidden: TTransformGraph;
  LPathMode: TPathMode;
  LTrial: TTransformGraph;
  LIndex: Integer;
  LReads: Integer;
begin
  LHidden := AGraph;
  LHidden.Patches := Copy(AGraph.Patches);
  for LIndex := 0 to High(LHidden.Patches) do
  begin
    LHidden.Patches[LIndex].AfterOwner := 0;
    LHidden.Patches[LIndex].After := StringOfChar(#0, Length(AGraph.Patches[LIndex].After));
  end;
  Check(Reconstruct(AReader, LHidden, -1, LTrial, LReads) = AAvailable,
    'Reconstruction used the hidden payload for eligibility');
  if AAvailable then
  begin
    Check(DirectEdit(LTrial) = AExpected, 'Reconstruction read the hidden payload');
  end;
  APaths := Default(TPathOutcomes);
  for LPathMode := Low(TPathMode) to High(TPathMode) do
  begin
    APaths[LPathMode].Status := ResolveTies(AReader, LHidden, LPathMode, LTrial,
      APaths[LPathMode].Reads, APaths[LPathMode].Removed);
    if APaths[LPathMode].Status = prResolved then
    begin
      APaths[LPathMode].Bytes := DirectEdit(LTrial);
    end;
  end;
end;

procedure Measure(const AReader: TMuseReader; const AModel, AShuffled: TTransformModel;
  const AFold: TTransferFold; const ACase: Integer; var ATotals: TTotals);
var
  LIndex: Integer;
  LGraph: TTransformGraph;
  LNull: TTransformGraph;
  LStatus: TGraphStatus;
  LShuffledStatus: TGraphStatus;
  LDirect: RawByteString;
  LShuffled: RawByteString;
  LPrompt: RawByteString;
  LTarget: RawByteString;
  LMarker: RawByteString;
  LAnalogy: TAnalogy;
  LMode: TTransformMode;
  LOutcomes: TResults;
  LSwapped: TResults;
  LRebuilt: TTransformGraph;
  LFromLinks: TModeResult;
  LRecovered: RawByteString;
  LMasked: array[0..1] of RawByteString;
  LAvailable: array[0..1] of Boolean;
  LReconstructed: Boolean;
  LReads: Integer;
  LLinkReads: Integer;
  LPaths: TPathOutcomes;
  LPathMode: TPathMode;
  LRight: Boolean;
  LTrace: TLinkTransferTrace;
  LMaskedTrace: array[0..1] of TLinkTransferTrace;
  LByte: TLinkTransferStep;
  LResult: TModeResult;
  LReply: array[0..1] of TReplyGraph;
  LWide: array[0..1] of TReplyGraph;
  LMatch: Integer;
  LStep: TChange;
begin
  Inc(ATotals.Queries);
  LPrompt := AFold.Prompts[ACase];
  LStatus := Propose(AModel, AReader, LPrompt, LGraph);
  LShuffledStatus := Propose(AShuffled, AReader, LPrompt, LNull);
  LAnalogy := InferRecordAnalogy(AFold.Training, LPrompt, False, LMarker);
  LShuffled := '';
  if LShuffledStatus = gsReady then
  begin
    Inc(ATotals.ShuffledProposed);
    LResult := Sample(LNull, tmBoth);
    LShuffled := LResult.Winner;
  end;
  for LIndex := 0 to 1 do
  begin
    LReply[LIndex] := Native(AReader, LPrompt, Seed(LIndex), False);
    LWide[LIndex] := Native(AReader, LPrompt, Seed(LIndex), True);
  end;
  LDirect := '';
  LRecovered := '';
  LFromLinks := Default(TModeResult);
  LReconstructed := False;
  LLinkReads := 0;
  if LStatus = gsReady then
  begin
    Inc(ATotals.Proposed);
    CheckBinding(LGraph, ATotals);
    LDirect := DirectEdit(LGraph);
    LReconstructed := Reconstruct(AReader, LGraph, -1, LRebuilt, LLinkReads, LTrace);
    if LReconstructed then
    begin
      LRecovered := DirectEdit(LRebuilt);
      LFromLinks := Sample(LRebuilt, tmBoth);
      for LIndex := 0 to 1 do
      begin
        LAvailable[LIndex] := Reconstruct(AReader, LGraph, LIndex, LRebuilt,
          LReads, LMaskedTrace[LIndex]);
        LMasked[LIndex] := '';
        if LAvailable[LIndex] then
        begin
          LMasked[LIndex] := DirectEdit(LRebuilt);
        end;
      end;
    end;
    CheckHiddenPayload(AReader, LGraph, LReconstructed, LRecovered, LPaths);
    Check(DirectEdit(LGraph) = LDirect, 'Read-only reconstruction mutated the frozen graph');
    for LMode := Low(TTransformMode) to High(TTransformMode) do
    begin
      LOutcomes[LMode] := Sample(LGraph, LMode);
      LSwapped[LMode] := Sample(LGraph, LMode, True);
    end;
    for LIndex := 0 to Seeds - 1 do
    begin
      Check(LOutcomes[tmBoth].Samples[LIndex] = LOutcomes[tmRestored].Samples[LIndex],
        'Restoring dependency did not replay the original answer');
    end;
  end;
  Inc(ATotals.OwnerReads, LGraph.Reads);
  { No desired output, field label or correct length enters a proposal,
    a vote or the choice of the winning sample. }
  LTarget := AFold.Targets[ACase];
  Check(Length(LTarget) <= MaximumRecordBytes, 'Wide reference exceeds output allowance');
  Inc(ATotals.Oversize, Ord(Length(LTarget) > 32));
  for LIndex := 0 to 1 do
  begin
    Inc(ATotals.WideNative, Ord(LWide[LIndex].HasCandidate and
      (LWide[LIndex].Reason = grComplete) and (LWide[LIndex].Output = LTarget)));
    Inc(ATotals.Native, Ord(LReply[LIndex].HasCandidate and
      (LReply[LIndex].Reason = grComplete) and (LReply[LIndex].Output = LTarget)));
  end;
  Inc(ATotals.Analogy, Ord((LAnalogy.Bases >= 2) and (LAnalogy.Bytes = LTarget)));
  Inc(ATotals.Direct, Ord((LStatus = gsReady) and (LDirect = LTarget)));
  Inc(ATotals.Shuffled, Ord((LShuffledStatus = gsReady) and (LShuffled = LTarget)));
  WriteLn('QUERY fold=', AFold.Name, ' index=', ACase, ' prompt=', Hex(LPrompt),
    ' expected=', Hex(LTarget), ' native=', Hex(LReply[0].Output), '/', Hex(LReply[1].Output),
    ' wide=', Hex(LWide[0].Output), '/', Hex(LWide[1].Output),
    ' wide-stop=', LWide[0].Reason, '/', LWide[1].Reason,
    ' native-stop=', LReply[0].Reason, '/', LReply[1].Reason, ' analogy=', Hex(LAnalogy.Bytes),
    ' proposed=', LStatus, ' views=', Length(AModel.Views), ' matches=', LGraph.Matches,
    ' marker=', Hex(LGraph.Marker), ' anchor=', Hex(LGraph.Base), ' reads=', LGraph.Reads,
    ' direct=', Hex(LDirect), ' direct-exact=', Ord(LDirect = LTarget),
    ' patches=', Length(LGraph.Patches), ' shuffled=', LShuffledStatus, '/', Hex(LShuffled));
  if LStatus <> gsReady then
  begin
    Exit;
  end;
  for LIndex := 0 to 1 do
  begin
    LStep := LGraph.Factors[LIndex].Input;
    WriteLn('EDGE factor=', LIndex, ' offset=', LStep.Offset,
      ' before=', Hex(LStep.Before), ' after=', Hex(LStep.After),
      ' owners=', LStep.BeforeOwner, '/', LStep.AfterOwner,
      ' support=', LGraph.Factors[LIndex].Support, ' conflict=', LGraph.Factors[LIndex].Conflict);
  end;
  for LByte in LTrace.Steps do
  begin
    WriteLn('RECEIVER slot=', LByte.Patch, ' index=', LByte.ByteIndex,
      ' source=', LByte.Source, ' target=', LByte.Target, ' given=', Hex(LByte.Given),
      ' cue=', Hex(LByte.Cue), ' value=', Hex(LByte.Value), ' support=', LByte.Support);
  end;
  if LReconstructed then
  begin
    Inc(ATotals.Rebuilt);
    Inc(ATotals.Recovered, Ord(LRecovered = LTarget));
    Inc(ATotals.RebuiltJoint, Ord(LFromLinks.HasWinner and (LFromLinks.Winner = LTarget)));
    for LIndex := 0 to 1 do
    begin
      Inc(ATotals.Masked[LIndex], Ord(LAvailable[LIndex] and (LMasked[LIndex] = LTarget)));
      Inc(ATotals.Lost[LIndex], Ord(not LAvailable[LIndex]));
      Check(LMaskedTrace[LIndex].MaskedSource <> 0, 'Mask was never applied');
      WriteLn('EXCLUDE factor=', LIndex, ' source=', LMaskedTrace[LIndex].MaskedSource,
        ' target=', LMaskedTrace[LIndex].MaskedTarget,
        ' given=', Hex(LMaskedTrace[LIndex].MaskedGiven),
        ' cue=', Hex(LMaskedTrace[LIndex].MaskedCue),
        ' value=', Hex(LMaskedTrace[LIndex].MaskedValue));
    end;
    WriteLn('RECONSTRUCT direct=', Hex(LRecovered), ' joint=', Hex(LFromLinks.Winner),
      ' reads=', LLinkReads, ' mask-left=', LAvailable[0], '/', Hex(LMasked[0]),
      ' mask-right=', LAvailable[1], '/', Hex(LMasked[1]));
  end
  else
  begin
    WriteLn('RECONSTRUCT missing reads=', LLinkReads);
  end;
  for LPathMode := Low(TPathMode) to High(TPathMode) do
  begin
    LRight := (LPaths[LPathMode].Status = prResolved) and (LPaths[LPathMode].Bytes = LTarget);
    Inc(ATotals.Paths[LPathMode].Resolved, Ord(LPaths[LPathMode].Status = prResolved));
    Inc(ATotals.Paths[LPathMode].Exact, Ord(LRight));
    Inc(ATotals.Paths[LPathMode].Recovered, Ord(LRight and (LRecovered <> LTarget)));
    Inc(ATotals.Paths[LPathMode].Lost, Ord((LRecovered = LTarget) and not LRight));
    Inc(ATotals.Paths[LPathMode].Removed, LPaths[LPathMode].Removed);
    Inc(ATotals.Paths[LPathMode].Reads, LPaths[LPathMode].Reads);
    Inc(ATotals.Paths[LPathMode].Tied, Ord(LPaths[LPathMode].Status = prTied));
    Inc(ATotals.Paths[LPathMode].Conflict, Ord(LPaths[LPathMode].Status = prConflict));
    WriteLn('DOMAIN mode=', LPathMode, ' status=', LPaths[LPathMode].Status,
      ' output=', Hex(LPaths[LPathMode].Bytes), ' exact=', Ord(LRight),
      ' removed=', LPaths[LPathMode].Removed, ' reads=', LPaths[LPathMode].Reads);
  end;
  for LStep in LGraph.Patches do
  begin
    WriteLn('SLOT factor=', LStep.Factor, ' offset=', LStep.Offset,
      ' before=', Hex(LStep.Before), ' after=', Hex(LStep.After),
      ' owners=', LStep.BeforeOwner, '/', LStep.AfterOwner);
  end;
  for LMode := Low(TTransformMode) to High(TTransformMode) do
  begin
    LResult := LOutcomes[LMode];
    LMatch := 0;
    for LIndex := 0 to Seeds - 1 do
    begin
      Inc(LMatch, Ord(LResult.Samples[LIndex] = LTarget));
      Inc(ATotals.Modes[LMode].SwappedTrials,
        Ord(LSwapped[LMode].Samples[LIndex] = LTarget));
    end;
    Inc(ATotals.Modes[LMode].Inconsistent, LResult.Disagreements);
    Inc(ATotals.Modes[LMode].Trials, LMatch);
    Inc(ATotals.Modes[LMode].Swapped, Ord(LSwapped[LMode].HasWinner and
      (LSwapped[LMode].Winner = LTarget)));
    Inc(ATotals.Modes[LMode].WithDirect, Ord(LResult.HasWinner and
      (LResult.Winner = LTarget) and (LDirect = LTarget)));
    Inc(ATotals.Modes[LMode].Exact, Ord(LResult.HasWinner and (LResult.Winner = LTarget)));
    Inc(ATotals.Modes[LMode].Ties, Ord(not LResult.HasWinner));
    Inc(ATotals.Modes[LMode].Copied, Ord(LResult.HasWinner and
      Copied(AFold.Training, LGraph.Marker, LResult.Winner)));
    WriteLn('SAMPLE mode=', LMode, ' winner=', Hex(LResult.Winner),
      ' swapped=', Hex(LSwapped[LMode].Winner), ' correct=',
      Ord(LResult.HasWinner and (LResult.Winner = LTarget)),
      ' copied=', Ord(LResult.HasWinner and Copied(AFold.Training, LGraph.Marker, LResult.Winner)),
      ' ties=', Ord(not LResult.HasWinner), ' exact=', LMatch, '/', Seeds,
      ' inconsistent=', LResult.Disagreements);
  end;
end;

procedure Report(const AName: String; const ATotals: TTotals);
var
  LMode: TTransformMode;
  LPathMode: TPathMode;
begin
  WriteLn('SUMMARY set=', AName, ' prompts=', ATotals.Queries,
    ' native=', ATotals.Native, '/', 2 * ATotals.Queries,
    ' wide=', ATotals.WideNative, '/', 2 * ATotals.Queries, ' over-32=', ATotals.Oversize,
    ' analogy=', ATotals.Analogy, ' proposed=', ATotals.Proposed,
    ' direct=', ATotals.Direct, ' joint=', ATotals.Modes[tmBoth].Exact,
    ' shuffled=', ATotals.Shuffled, ' shuffled-proposed=', ATotals.ShuffledProposed,
    ' reversed-pins=', ATotals.Corrected, '/', ATotals.Repeated,
    ' owner-calls=', ATotals.OwnerReads);
  WriteLn('LINKS set=', AName, ' reconstructed=', ATotals.Rebuilt, ' exact=', ATotals.Recovered,
    ' joint=', ATotals.RebuiltJoint, ' left-exact=', ATotals.Masked[0],
    ' left-abstain=', ATotals.Lost[0], ' right-exact=', ATotals.Masked[1],
    ' right-abstain=', ATotals.Lost[1]);
  for LPathMode := Low(TPathMode) to High(TPathMode) do
  begin
    WriteLn('PATH set=', AName, ' mode=', LPathMode,
      ' resolved=', ATotals.Paths[LPathMode].Resolved,
      ' exact=', ATotals.Paths[LPathMode].Exact,
      ' recovered=', ATotals.Paths[LPathMode].Recovered,
      ' lost=', ATotals.Paths[LPathMode].Lost, ' tied=', ATotals.Paths[LPathMode].Tied,
      ' conflicts=', ATotals.Paths[LPathMode].Conflict,
      ' removed=', ATotals.Paths[LPathMode].Removed, ' reads=', ATotals.Paths[LPathMode].Reads);
  end;
  for LMode := Low(TTransformMode) to High(TTransformMode) do
  begin
    WriteLn('MODE set=', AName, ' mode=', LMode,
      ' exact=', ATotals.Modes[LMode].Exact, '/', ATotals.Queries,
      ' samples=', ATotals.Modes[LMode].Trials, '/', ATotals.Queries * Seeds,
      ' swapped=', ATotals.Modes[LMode].Swapped, '/', ATotals.Queries,
      ' swapped-samples=', ATotals.Modes[LMode].SwappedTrials,
      ' with-direct=', ATotals.Modes[LMode].WithDirect, '/', ATotals.Direct,
      ' copied=', ATotals.Modes[LMode].Copied, ' ties=', ATotals.Modes[LMode].Ties,
      ' inconsistent=', ATotals.Modes[LMode].Inconsistent);
  end;
end;

procedure VerifyLimits(const AModel: TTransformModel; const AReader: TMuseReader;
  const AFold: TTransferFold);
var
  LWrong: TTransformModel;
  LGraph: TTransformGraph;
  LRecords: TMuseSpans;
  LRejected: Boolean;
  LEmpty: TMemoryModelReader;
  LIndex: Integer;
begin
  LWrong := AModel;
  LWrong.Revision := 'another-revision';
  Check(Propose(LWrong, AReader, AFold.Prompts[0], LGraph) = gsIncompatible,
    'Accepted a transform from a different revision');
  Check(Propose(AModel, AReader, '', LGraph) = gsNoProposal, 'Empty query');
  Check(Propose(AModel, AReader, StringOfChar('x', MaximumRecordBytes + 1), LGraph) =
    gsLimit, 'Unbounded query');
  LEmpty := TMemoryModelReader.Create(AReader.ModelId, AReader.Revision, Default(TMuseModel));
  try
    for LIndex := 0 to High(AFold.Prompts) do
    begin
      if Propose(AModel, AReader, AFold.Prompts[LIndex], LGraph) = gsReady then
      begin
        Check(Propose(AModel, LEmpty, AFold.Prompts[LIndex], LGraph) = gsMissingOwner,
          'Ungrounded proposal reached collapse');
        Break;
      end;
    end;
  finally
    LEmpty.Free;
  end;
  LRecords := nil;
  SetLength(LRecords, MaximumRecords + 1);
  for LIndex := 0 to High(LRecords) do
  begin
    LRecords[LIndex] := IntToStr(LIndex);
  end;
  LRejected := False;
  try
    LWrong := LearnTransformations(LRecords, AReader, False);
  except
    on E: EArgumentException do
    begin
      LRejected := True;
    end;
  end;
  Check(LRejected, 'Record budget');
end;

procedure RunFold(const ARoot: String; const AFold: TTransferFold; var ATotals: TTotals);
var
  LModel: TMuseModel;
  LGraph: TTransformModel;
  LShuffle: TTransformModel;
  LReordered: TTransformModel;
  LTest: TTransformGraph;
  LOriginal: TTransformGraph;
  LStatus: TGraphStatus;
  LReader: TArgoStore;
  LTraining: TMuseSpans;
  LError: String;
  LIndex: Integer;
  LRecord: RawByteString;
  LStart: QWord;
begin
  for LIndex := 0 to High(AFold.Prompts) do
  begin
    for LRecord in AFold.Training do
    begin
      Check((Pos(AFold.Prompts[LIndex], LRecord) = 0) and
        (Pos(AFold.Targets[LIndex], LRecord) = 0), 'Withheld bytes present in training');
    end;
  end;
  LModel := Learn(AFold.Training);
  Check(TArgoWriter.WriteModel(ARoot, AFold.Name, Revision, LModel, LError),
    'Writing transform revision ' + LError);
  LModel := Default(TMuseModel);
  LReader := TArgoStore.Create(ARoot, Revision, 512);
  try
    Check(LReader.OpenStatus = rsReady, 'Opening transform revision ' + LReader.LastError);
    Check(LReader.FullValidation(LError) = rsReady, 'Invalid revision ' + LError);
    LStart := GetTickCount64;
    LGraph := LearnTransformations(AFold.Training, LReader, False);
    WriteLn('LEARN fold=', AFold.Name, ' records=', LGraph.Records,
      ' views=', Length(LGraph.Views), ' build-ms=', GetTickCount64 - LStart);
    LShuffle := LearnTransformations(AFold.Training, LReader, True);
    LTraining := nil;
    SetLength(LTraining, Length(AFold.Training) + 1);
    for LIndex := 0 to High(AFold.Training) do
    begin
      LTraining[LIndex] := AFold.Training[High(AFold.Training) - LIndex];
    end;
    LTraining[High(LTraining)] := LTraining[0];
    LReordered := LearnTransformations(LTraining, LReader, False);
    Check(LGraph.Records = LReordered.Records, 'Duplicate added evidence');
    VerifyLimits(LGraph, LReader, AFold);
    for LIndex := 0 to High(AFold.Prompts) do
    begin
      LStatus := Propose(LGraph, LReader, AFold.Prompts[LIndex], LOriginal);
      Check(Propose(LReordered, LReader, AFold.Prompts[LIndex], LTest) = LStatus,
        'Record order changed eligibility');
      if LStatus = gsReady then
      begin
        Check((LTest.Base = LOriginal.Base) and (LTest.Matches = LOriginal.Matches) and
          (DirectEdit(LTest) = DirectEdit(LOriginal)), 'Record order changed proposal');
      end;
      Measure(LReader, LGraph, LShuffle, AFold, LIndex, ATotals);
    end;
  finally
    LReader.Free;
  end;
end;

procedure Run(const ARoot, AName: String; const AFolds: TTransferFolds);
var
  LTotals: TTotals;
  LFold: TTransferFold;
  LStart: QWord;
begin
  LTotals := Default(TTotals);
  for LFold in AFolds do
  begin
    LStart := GetTickCount64;
    RunFold(IncludeTrailingPathDelimiter(ARoot) + LFold.Name, LFold, LTotals);
    WriteLn('TIME fold=', LFold.Name, ' wall-ms=', GetTickCount64 - LStart);
  end;
  Report(AName, LTotals);
  if AName = 'reference' then
  begin
    Check((LTotals.Queries = 32) and (LTotals.Analogy = 32), 'Original G02 controls');
    Check(LTotals.Proposed > 0, 'No graphs reached the solver');
    Check((LTotals.Repeated > 0) and (LTotals.Modes[tmSeparate].Inconsistent > 0),
      'Repeated-slot control did not exercise propagation');
  end;
end;

var
  LFolds: TTransferFolds;
begin
  if (ParamCount < 1) or (ParamCount > 2) or
    ((ParamCount = 2) and (ParamStr(2) <> 'reference')) then
  begin
    raise EArgumentException.Create('Usage: muse.transforms FRESH_ROOT [reference]');
  end;
  ForceDirectories(ParamStr(1));
  CheckAnalogies;
  Run(ParamStr(1), 'reference', ReferenceFolds);
  if ParamCount = 1 then
  begin
    LFolds := TransferFolds;
    CheckTransferFolds(LFolds);
    Run(ParamStr(1), 'fresh', LFolds);
  end;
  WriteLn('PASS transformation experiment');
end.
