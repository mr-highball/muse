(*
Copyright (c) 2026 mr-highball
SPDX-License-Identifier: LicenseRef-Muse-NC-1.0
Muse - noncommercial research and use with attribution.
Commercial use requires written permission. See LICENSE and NOTICE.md.
*)
program MuseComposition;

{$mode delphi}
{$H+}

uses
  {$IFDEF UNIX}
  cthreads,
  {$ENDIF}
  Classes,
  SysUtils,
  muse.analogies,
  muse.checks,
  muse.clouds,
  muse.compositioncases,
  muse.continuation,
  muse.generation,
  muse.learning,
  muse.lookup,
  muse.model,
  muse.outcomes;

const
  CSeeds = 2;

type
  TMode = (cmIslands, cmHints, cmScoring, cmWfc, cmWide);
  TModeTotals = record
    Runs: Integer;
    Exact: Integer;
    ExactComplete: Integer;
    FirstField: Integer;
    Valid: Integer;
    Copied: Integer;
    Missing: Integer;
    Limited: Integer;
    LookupLimited: Integer;
    CloudLimited: Integer;
    SearchLimited: Integer;
    Changed: Integer;
    Matched: Integer;
    Early: Integer;
    Overrun: Integer;
    Cycles: Integer;
    ValidRepeats: Integer;
    Complete: Integer;
    Budget: Integer;
    Contradiction: Integer;
  end;
  TModeTable = array[TMode] of TModeTotals;
  TBaselineTotals = record
    Cases: Integer;
    SuffixExact: Integer;
    SuffixExactComplete: Integer;
    SuffixValid: Integer;
    SuffixStopped: Integer;
    SuffixCopied: Integer;
    NearestExact: Integer;
    NearestValid: Integer;
    AnalogyCases: Integer;
    AnalogyExact: Integer;
    RecordExact: Integer;
    ShuffledExact: Integer;
    ShuffledProposed: Integer;
  end;
  TMaskPair = array[0..1] of TBridgeMask;
  TMaskTotals = array[0..1] of TModeTotals;

function DomainName(const ADomain: TDomain): String;
const
  CNames: array[TDomain] of String = ('structured', 'question', 'binary');
begin
  Result := CNames[ADomain];
end;

function ModeName(const AMode: TMode): String;
const
  CNames: array[TMode] of String = ('islands', 'hints', 'scoring', 'wfc', 'wide');
begin
  Result := CNames[AMode];
end;

function HexBytes(const AValue: RawByteString): String;
var
  LIndex: Integer;
begin
  Result := '';
  for LIndex := 1 to Length(AValue) do
  begin
    Result := Result + IntToHex(Byte(AValue[LIndex]), 2);
  end;
end;

function FirstFieldLength(const ADomain: TDomain;
  const ACase: TCombination): Integer;
begin
  case ADomain of
    cdStructured:
      Result := Length(ACase.First) + 2;
    cdQuestion:
      Result := Length(ACase.First);
    cdBinary:
      Result := 2;
  end;
end;

function SeedAt(const AIndex: Integer): Cardinal;
begin
  Result := Cardinal((QWord(AIndex) * 2654435761) and $FFFFFFFF);
end;

function ContainsSpan(const AValues: TMuseSpans;
  const ASpan: RawByteString): Boolean;
var
  LValue: RawByteString;
begin
  for LValue in AValues do
  begin
    if Pos(ASpan, LValue) > 0 then
    begin
      Exit(True);
    end;
  end;
  Result := False;
end;

procedure CheckWithheld(const ATraining: TTraining;
  const ACase: TCombination);
begin
  Check(not ContainsSpan(ATraining.Bytes, ACase.Prompt + ACase.Output),
    'Complete held-out record leaked into training');
  Check(not ContainsSpan(ATraining.Bytes, ACase.Prompt),
    'Complete held-out prompt leaked into training');
  Check(not ContainsSpan(ATraining.Bytes, ACase.Output),
    'Complete held-out answer leaked into training');
  Check(ContainsSpan(ATraining.Outputs, ACase.First),
    'First factor was absent from training');
  Check(ContainsSpan(ATraining.Outputs, ACase.Second),
    'Second factor was absent from training');
end;

function Learn(const ATraining: TTraining; out AIslandResult: TLearningResult;
  out ACloudStats: TCloudLearnStats): TMuseModel;
var
  LCloudOptions: TCloudLearnOptions;
  LIndex: Integer;
  LLimits: TLearningLimits;
  LSources: array of TLearningSource;
begin
  SetLength(LSources, Length(ATraining.Bytes));
  try
    for LIndex := 0 to High(LSources) do
    begin
      LSources[LIndex].ContentId := 'composition-' + IntToStr(LIndex);
      LSources[LIndex].Selected := True;
      LSources[LIndex].Stream := TMemoryStream.Create;
      if Length(ATraining.Bytes[LIndex]) > 0 then
      begin
        LSources[LIndex].Stream.WriteBuffer(ATraining.Bytes[LIndex][1],
          Length(ATraining.Bytes[LIndex]));
      end;
      LSources[LIndex].Stream.Position := 0;
    end;
    LLimits := DefaultLearningLimits;
    LLimits.MaxSpan := 16;
    LLimits.MaxDistance := 32;
    LCloudOptions := DefaultCloudLearnOptions;
    LCloudOptions.MaxSequenceBytes := 32;
    Result := LearnModel(LSources, LLimits, LCloudOptions, AIslandResult,
      ACloudStats);
  finally
    for LIndex := 0 to High(LSources) do
    begin
      LSources[LIndex].Stream.Free;
    end;
  end;
end;

function OptionsFor(const AMode: TMode; const ASeed: Cardinal): TGenerationOptions;
begin
  Result := BaselineGenerationOptions;
  Result.Seed := ASeed;
  Result.MaxBytes := 32;
  Result.Lookup.Probes := 128;
  Result.Lookup.Islands := 16;
  Result.Lookup.Links := 512;
  Result.Lookup.Depth := 2;
  case AMode of
    cmIslands:
    begin
      Result.CloudLookup := Default(TCloudLookupLimits);
      Result.CloudLookup.Enabled := False;
    end;
    cmHints:
    begin
      Result.CloudLookup := DefaultCloudLookupLimits;
      Result.CloudLookup.UseScoring := False;
      Result.CloudLookup.UseInCollapse := False;
      Result.CloudLookup.UseSpatialBias := False;
    end;
    cmScoring:
    begin
      Result.CloudLookup := DefaultCloudLookupLimits;
      Result.CloudLookup.UseScoring := True;
      Result.CloudLookup.UseInCollapse := False;
      Result.CloudLookup.UseSpatialBias := False;
    end;
    cmWfc, cmWide:
    begin
      Result.CloudLookup := DefaultCloudLookupLimits;
      Result.CloudLookup.UseScoring := True;
      Result.CloudLookup.UseInCollapse := True;
      Result.CloudLookup.UseSpatialBias := False;
    end;
  end;
  if Result.CloudLookup.Enabled then
  begin
    Result.CloudLookup.Probes := 64;
    Result.CloudLookup.Clouds := 8;
    Result.CloudLookup.Transitions := 32;
    Result.CloudLookup.MaxActiveStates := 8;
  end;
  if AMode = cmWide then
  begin
    Result.Lookup.Probes := 4096;
    Result.Lookup.Islands := 128;
    Result.Lookup.Links := 32768;
    Result.Lookup.Depth := 4;
    Result.CloudLookup.Probes := 1024;
    Result.CloudLookup.Clouds := 128;
    Result.CloudLookup.Transitions := 4096;
    Result.CloudLookup.MaxActiveStates := 128;
  end;
end;

function MatchedPrefix(const AValue, AExpected: RawByteString): Integer;
begin
  Result := 0;
  while (Result < Length(AValue)) and (Result < Length(AExpected)) and
    (AValue[Result + 1] = AExpected[Result + 1]) do
  begin
    Inc(Result);
  end;
end;

function IsCopied(const ATraining: TTraining;
  const AOutput: RawByteString): Boolean;
var
  LValue: RawByteString;
begin
  for LValue in ATraining.Outputs do
  begin
    if AOutput = LValue then
    begin
      Exit(True);
    end;
  end;
  Result := False;
end;

function IsValid(const AMatrix: TMatrix;
  const AOutput: RawByteString): Boolean;
var
  LFirst: Integer;
  LSecond: Integer;
begin
  for LFirst := 0 to CFactorCount - 1 do
  begin
    for LSecond := 0 to CFactorCount - 1 do
    begin
      if AOutput = AMatrix[LFirst, LSecond].Output then
      begin
        Exit(True);
      end;
    end;
  end;
  Result := False;
end;

procedure Observe(const ADomain: TDomain; const AMatrix: TMatrix;
  const ATraining: TTraining; const ACase: TCombination;
  const AReply: TReplyGraph;
  var ATotals: TModeTotals);
var
  LMetrics: TCompletionMetrics;
begin
  LMetrics := CompletionMetrics(ACase.Output, AReply.Output,
    AReply.HasCandidate, AReply.Reason = grComplete);
  Inc(ATotals.Runs);
  Inc(ATotals.Exact, Ord(AReply.HasCandidate and
    (AReply.Output = ACase.Output)));
  Inc(ATotals.ExactComplete, Ord(AReply.HasCandidate and
    (AReply.Reason = grComplete) and (AReply.Output = ACase.Output)));
  Inc(ATotals.FirstField, Ord(AReply.HasCandidate and
    (LMetrics.Matched >=
    FirstFieldLength(ADomain, ACase))));
  Inc(ATotals.Valid, Ord(AReply.HasCandidate and
    IsValid(AMatrix, AReply.Output)));
  Inc(ATotals.Copied, Ord(AReply.HasCandidate and
    IsCopied(ATraining, AReply.Output)));
  Inc(ATotals.Missing, Ord(not AReply.HasCandidate));
  Inc(ATotals.Limited, Ord(AReply.Diagnostics.SearchLimited or
    AReply.Diagnostics.LookupLimited or AReply.CloudLimited));
  Inc(ATotals.LookupLimited, Ord(AReply.Diagnostics.LookupLimited));
  Inc(ATotals.CloudLimited, Ord(AReply.CloudLimited));
  Inc(ATotals.SearchLimited, Ord(AReply.Diagnostics.SearchLimited));
  Inc(ATotals.Matched, LMetrics.Matched);
  Inc(ATotals.Early, Ord(LMetrics.Early));
  Inc(ATotals.Overrun, Ord(LMetrics.Overrun));
  Inc(ATotals.Cycles, Ord(LMetrics.UnsupportedCycle));
  Inc(ATotals.ValidRepeats, Ord(LMetrics.ValidRepeat));
  Inc(ATotals.Complete, Ord(AReply.Reason = grComplete));
  Inc(ATotals.Budget, Ord(AReply.Reason = grBudget));
  Inc(ATotals.Contradiction, Ord(AReply.Reason = grContradiction));
end;

function CommonPrefix(const ALeft, ARight: RawByteString): Integer;
begin
  Result := 0;
  while (Result < Length(ALeft)) and (Result < Length(ARight)) and
    (ALeft[Result + 1] = ARight[Result + 1]) do
  begin
    Inc(Result);
  end;
end;

function NearestOutput(const ATraining: TTraining;
  const APrompt: RawByteString): RawByteString;
var
  LBest: Integer;
  LIndex: Integer;
  LScore: Integer;
begin
  Result := '';
  LBest := -1;
  for LIndex := 0 to High(ATraining.Prompts) do
  begin
    LScore := CommonPrefix(ATraining.Prompts[LIndex], APrompt);
    if (LScore > LBest) or ((LScore = LBest) and
      ((Result = '') or (ATraining.Outputs[LIndex] < Result))) then
    begin
      LBest := LScore;
      Result := ATraining.Outputs[LIndex];
    end;
  end;
end;

{ Use the changed input position for each factor. Mask the shortest
  observed bridge covering that byte alone, without consulting the reply.
  A candidate bridge need not have participated in the actual collapse. }
function FindMask(const AModel: TMuseModel; const APrompt: RawByteString;
  const APosition, AOther: Integer; const AExclude: TBridgeMask;
  out AMask: TBridgeMask): Boolean;
var
  LIsland: TMuseIsland;
  LLink: TIslandLink;
  LSpan: RawByteString;
  LAt: Integer;
  LBest: Integer;
begin
  AMask := Default(TBridgeMask);
  LBest := Length(APrompt) + 1;
  for LIsland in AModel.Islands do
  begin
    for LLink in LIsland.Links do
    begin
      if (LLink.Value = '') or (LLink.Target = LIsland.Id) or
        ((AExclude.FromId = LIsland.Id) and (AExclude.ToId = LLink.Target)) then
      begin
        Continue;
      end;
      LSpan := LLink.Cue + LLink.Value;
      if Length(LSpan) >= LBest then
      begin
        Continue;
      end;
      LAt := Pos(LSpan, APrompt);
      while LAt > 0 do
      begin
        if (LAt <= APosition) and (APosition < LAt + Length(LSpan)) and
          ((AOther < LAt) or (AOther >= LAt + Length(LSpan))) then
        begin
          AMask.FromId := LIsland.Id;
          AMask.ToId := LLink.Target;
          LBest := Length(LSpan);
          Break;
        end;
        LAt := Pos(LSpan, APrompt, LAt + 1);
      end;
    end;
  end;
  Result := LBest <= Length(APrompt);
end;

procedure RunModel(const ADomain: TDomain; const ASplit: Integer;
  const APermuted: Boolean; const AMatrix: TMatrix;
  const ATraining: TTraining;
  const AModel: TMuseModel; var AAllModes: TModeTable;
  var AAllMasks: TMaskTotals; var ABaselines: TBaselineTotals);
var
  LCase: TCombination;
  LAnalogy: TAnalogy;
  LRecord: TAnalogy;
  LShuffled: TAnalogy;
  LMarker: RawByteString;
  LCheck: RawByteString;
  LFirst: Integer;
  LMask: Integer;
  LMasks: TMaskPair;
  LMode: TMode;
  LOptions: TGenerationOptions;
  LReader: TMemoryModelReader;
  LReply: TReplyGraph;
  LSecond: Integer;
  LSeed: Integer;
  LSuffix: RawByteString;
  LSuffixStopped: Boolean;
  LNearest: RawByteString;
  LPositions: array[0..1] of Integer;
  LOriginal: array[0..CSeeds - 1] of RawByteString;
begin
  LReader := TMemoryModelReader.Create(DomainName(ADomain),
    'split-' + IntToStr(ASplit), AModel, 16);
  try
    for LFirst := 0 to CFactorCount - 1 do
    begin
      if ASplit = 0 then
      begin
        LSecond := LFirst;
      end
      else
      begin
        LSecond := CFactorCount - 1 - LFirst;
      end;
      LCase := AMatrix[LFirst, LSecond];
      LSuffix := SuffixContinuation(ATraining.Bytes, LCase.Prompt,
        32, LSuffixStopped);
      LNearest := NearestOutput(ATraining, LCase.Prompt);
      LAnalogy := InferAnalogy(ATraining.Prompts, ATraining.Outputs,
        LCase.Prompt);
      LRecord := InferRecordAnalogy(ATraining.Bytes, LCase.Prompt, False, LMarker);
      LShuffled := InferRecordAnalogy(ATraining.Bytes, LCase.Prompt, True, LCheck);
      Check(LMarker = LCheck, 'Shuffling changed inferred boundaries');
      Inc(ABaselines.RecordExact, Ord((LRecord.Bytes = LCase.Output) and
        (LRecord.Bases >= 2)));
      Inc(ABaselines.ShuffledExact, Ord((LShuffled.Bytes = LCase.Output) and
        (LShuffled.Bases >= 2)));
      Inc(ABaselines.ShuffledProposed, Ord(LShuffled.Bases >= 2));
      Inc(ABaselines.Cases);
      Inc(ABaselines.SuffixExact, Ord(LSuffix = LCase.Output));
      Inc(ABaselines.SuffixExactComplete,
        Ord((LSuffix = LCase.Output) and LSuffixStopped));
      Inc(ABaselines.SuffixValid, Ord(IsValid(AMatrix, LSuffix)));
      Inc(ABaselines.SuffixStopped, Ord(LSuffixStopped));
      Inc(ABaselines.SuffixCopied, Ord(IsCopied(ATraining, LSuffix)));
      Inc(ABaselines.NearestExact, Ord(LNearest = LCase.Output));
      Inc(ABaselines.NearestValid, Ord(IsValid(AMatrix, LNearest)));
      Inc(ABaselines.AnalogyCases);
      Inc(ABaselines.AnalogyExact,
        Ord((LAnalogy.Bytes = LCase.Output) and (LAnalogy.Bases >= 2)));
      WriteLn('BASE domain=', DomainName(ADomain), ' permuted=', Ord(APermuted),
        ' split=', ASplit,
        ' case=', LFirst, ' prompt=', HexBytes(LCase.Prompt),
        ' expected=', HexBytes(LCase.Output), ' suffix=', HexBytes(LSuffix),
        ' suffix-exact=', Ord(LSuffix = LCase.Output),
        ' suffix-stopped=', Ord(LSuffixStopped),
        ' nearest=', HexBytes(LNearest),
        ' nearest-exact=', Ord(LNearest = LCase.Output),
        ' marker=', HexBytes(LMarker), ' record=', HexBytes(LRecord.Bytes),
        ' record-bases=', LRecord.Bases, ' record-paths=', LRecord.Paths,
        ' shuffled=', HexBytes(LShuffled.Bytes), ' shuffled-bases=', LShuffled.Bases,
        ' analogy=', HexBytes(LAnalogy.Bytes),
        ' analogy-paths=', LAnalogy.Paths, ' analogy-bases=', LAnalogy.Bases,
        ' analogy-exact=', Ord((LAnalogy.Bytes = LCase.Output) and
        (LAnalogy.Bases >= 2)));
      for LMode := Low(TMode) to High(TMode) do
      begin
        if (LMode = cmWide) and (ADomain <> cdBinary) then
        begin
          Continue;
        end;
        for LSeed := 0 to CSeeds - 1 do
        begin
          LOptions := OptionsFor(LMode, SeedAt(LSeed));
          LReply := Generate(LReader, LCase.Prompt, nil, LOptions);
          if LMode = cmWfc then
          begin
            LOriginal[LSeed] := LReply.Output;
          end;
          Observe(ADomain, AMatrix, ATraining, LCase, LReply,
            AAllModes[LMode]);
          WriteLn('TRIAL domain=', DomainName(ADomain),
            ' permuted=', Ord(APermuted), ' split=', ASplit,
            ' case=', LFirst, ' mode=', ModeName(LMode), ' seed=', LOptions.Seed,
            ' output=', HexBytes(LReply.Output), ' reason=', LReply.Reason,
            ' exact=', Ord(LReply.Output = LCase.Output));
        end;
      end;
      LPositions[0] := CommonPrefix(LCase.Prompt,
        AMatrix[(LFirst + 1) mod CFactorCount, LSecond].Prompt) + 1;
      LPositions[1] := CommonPrefix(LCase.Prompt,
        AMatrix[LFirst, (LSecond + 1) mod CFactorCount].Prompt) + 1;
      Check(FindMask(AModel, LCase.Prompt, LPositions[0], LPositions[1],
        Default(TBridgeMask), LMasks[0]), 'Missing bridge near first factor');
      Check(FindMask(AModel, LCase.Prompt, LPositions[1], LPositions[0],
        LMasks[0], LMasks[1]), 'Missing bridge near second factor');
      for LMask := Low(LMasks) to High(LMasks) do
      begin
        for LSeed := 0 to CSeeds - 1 do
        begin
          LOptions := OptionsFor(cmWfc, SeedAt(LSeed));
          LOptions.Mask := LMasks[LMask];
          LReply := Generate(LReader, LCase.Prompt, nil, LOptions);
          Observe(ADomain, AMatrix, ATraining, LCase, LReply,
            AAllMasks[LMask]);
          Inc(AAllMasks[LMask].Changed, Ord(LOriginal[LSeed] <> LReply.Output));
          WriteLn('MASK-TRIAL domain=', DomainName(ADomain),
            ' permuted=', Ord(APermuted), ' split=', ASplit,
            ' case=', LFirst, ' mask=', LMask, ' seed=', LOptions.Seed,
            ' from=', LMasks[LMask].FromId, ' to=', LMasks[LMask].ToId,
            ' output=', HexBytes(LReply.Output), ' reason=', LReply.Reason,
            ' exact=', Ord(LReply.Output = LCase.Output));
        end;
      end;
      WriteLn('MASKS domain=', DomainName(ADomain), ' split=', ASplit,
        ' permuted=', Ord(APermuted), ' case=', LFirst, ' count=', Length(LMasks),
        ' first-from=', LMasks[0].FromId, ' first-to=', LMasks[0].ToId,
        ' second-from=', LMasks[1].FromId, ' second-to=', LMasks[1].ToId);
    end;
  finally
    LReader.Free;
  end;
end;

procedure CheckEvaluator(const AMatrix: TMatrix);
var
  LExpected: RawByteString;
  LMetrics: TCompletionMetrics;
  LUnfinished: RawByteString;
  LWrong: RawByteString;
begin
  LExpected := AMatrix[0, 0].Output;
  LWrong := AMatrix[0, 1].Output;
  LUnfinished := Copy(LExpected, 1, Length(LExpected) - 1);
  Check(IsValid(AMatrix, LWrong) and (LWrong <> LExpected),
    'Evaluator rejected a legal wrong pair');
  LMetrics := CompletionMetrics(LExpected, LExpected, True, True);
  Check(LMetrics.Exact, 'Evaluator rejected a perfect reply');
  Check(not IsValid(AMatrix, LExpected + #$00),
    'Evaluator accepted a malformed reply');
  LMetrics := CompletionMetrics(LExpected, LUnfinished, True, False);
  Check(not LMetrics.Exact, 'Evaluator accepted an unfinished right reply');
end;

procedure RunDomain(const ADomain: TDomain; const APermuted: Boolean);
var
  LBaselines: TBaselineTotals;
  LCloudStats: TCloudLearnStats;
  LIslandResult: TLearningResult;
  LMatrix: TMatrix;
  LMode: TMode;
  LModel: TMuseModel;
  LMasks: TMaskTotals;
  LSplit: Integer;
  LFirst: Integer;
  LSecond: Integer;
  LTotals: TModeTable;
  LTraining: TTraining;
begin
  BuildMatrix(ADomain, LMatrix);
  if APermuted then
  begin
    Check(ADomain = cdBinary, 'Only the raw-byte fixture has a permutation');
    PermuteBinaryMatrix(LMatrix);
  end;
  CheckEvaluator(LMatrix);
  LTotals := Default(TModeTable);
  LMasks := Default(TMaskTotals);
  LBaselines := Default(TBaselineTotals);
  for LSplit := 0 to 1 do
  begin
    BuildTraining(LMatrix, LSplit, LTraining);
    for LFirst := 0 to CFactorCount - 1 do
    begin
      if LSplit = 0 then
      begin
        LSecond := LFirst;
      end
      else
      begin
        LSecond := CFactorCount - 1 - LFirst;
      end;
      CheckWithheld(LTraining, LMatrix[LFirst, LSecond]);
    end;
    LModel := Learn(LTraining, LIslandResult, LCloudStats);
    Check(LIslandResult.SelectedBytes > 0, 'Learner selected no bytes');
    WriteLn('MODEL domain=', DomainName(ADomain), ' permuted=', Ord(APermuted),
      ' split=', LSplit,
      ' sources=', Length(LTraining.Bytes), ' islands=', Length(LModel.Islands),
      ' clouds=', Length(LModel.Clouds), ' cloud-links=',
      LCloudStats.CloudLinkCount);
    RunModel(ADomain, LSplit, APermuted, LMatrix, LTraining, LModel,
      LTotals, LMasks, LBaselines);
  end;
  WriteLn('RESULT domain=', DomainName(ADomain), ' permuted=', Ord(APermuted),
    ' baseline=suffix cases=', LBaselines.Cases,
    ' exact=', LBaselines.SuffixExact,
    ' exact-complete=', LBaselines.SuffixExactComplete,
    ' valid=', LBaselines.SuffixValid,
    ' stopped=', LBaselines.SuffixStopped,
    ' copied=', LBaselines.SuffixCopied);
  WriteLn('RESULT domain=', DomainName(ADomain), ' permuted=', Ord(APermuted),
    ' baseline=nearest cases=', LBaselines.Cases,
    ' exact=', LBaselines.NearestExact, ' valid=', LBaselines.NearestValid);
  WriteLn('RESULT domain=', DomainName(ADomain), ' permuted=', Ord(APermuted),
    ' baseline=analogy cases=', LBaselines.AnalogyCases,
    ' exact=', LBaselines.AnalogyExact);
  WriteLn('RESULT domain=', DomainName(ADomain), ' permuted=', Ord(APermuted),
    ' baseline=records cases=', LBaselines.Cases, ' exact=', LBaselines.RecordExact);
  WriteLn('RESULT domain=', DomainName(ADomain), ' permuted=', Ord(APermuted),
    ' baseline=shuffled cases=', LBaselines.Cases, ' exact=', LBaselines.ShuffledExact,
    ' proposed=', LBaselines.ShuffledProposed);
  for LMode := Low(TMode) to High(TMode) do
  begin
    if (LMode = cmWide) and (ADomain <> cdBinary) then
    begin
      Continue;
    end;
    WriteLn('RESULT domain=', DomainName(ADomain), ' permuted=', Ord(APermuted),
      ' mode=', ModeName(LMode),
      ' distinct=8 seeds=', CSeeds, ' runs=', LTotals[LMode].Runs,
      ' exact=', LTotals[LMode].Exact,
      ' exact-complete=', LTotals[LMode].ExactComplete,
      ' first-field=', LTotals[LMode].FirstField,
      ' valid=', LTotals[LMode].Valid, ' copied=', LTotals[LMode].Copied,
      ' missing=', LTotals[LMode].Missing, ' limited=', LTotals[LMode].Limited,
      ' lookup=', LTotals[LMode].LookupLimited,
      ' cloud=', LTotals[LMode].CloudLimited,
      ' search=', LTotals[LMode].SearchLimited,
      ' matched-bytes=', LTotals[LMode].Matched,
      ' early=', LTotals[LMode].Early, ' overrun=', LTotals[LMode].Overrun,
      ' cycles=', LTotals[LMode].Cycles,
      ' valid-repeats=', LTotals[LMode].ValidRepeats,
      ' complete=', LTotals[LMode].Complete,
      ' budget=', LTotals[LMode].Budget,
      ' contradiction=', LTotals[LMode].Contradiction);
    Check(LTotals[LMode].Runs = 8 * CSeeds, 'Mode run count changed');
  end;
  WriteLn('RESULT domain=', DomainName(ADomain), ' permuted=', Ord(APermuted),
    ' mask=factor-0 runs=',
    LMasks[0].Runs, ' exact=', LMasks[0].Exact,
    ' exact-complete=', LMasks[0].ExactComplete,
    ' valid=', LMasks[0].Valid, ' changed=', LMasks[0].Changed);
  WriteLn('RESULT domain=', DomainName(ADomain), ' permuted=', Ord(APermuted),
    ' mask=factor-1 runs=',
    LMasks[1].Runs, ' exact=', LMasks[1].Exact,
    ' exact-complete=', LMasks[1].ExactComplete,
    ' valid=', LMasks[1].Valid, ' changed=', LMasks[1].Changed);
end;

var
  LDomain: TDomain;
begin
  CheckAnalogies;
  CheckCompletionMetrics;
  for LDomain := Low(TDomain) to High(TDomain) do
  begin
    RunDomain(LDomain, False);
  end;
  RunDomain(cdBinary, True);
  WriteLn('PASS balanced withheld-composition experiment domains=3 splits=2 ',
    'distinct=24 seeds=', CSeeds, ' binary-permutations=1');
end.
