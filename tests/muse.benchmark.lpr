(*
Copyright (c) 2026 mr-highball
SPDX-License-Identifier: LicenseRef-Muse-NC-1.0
Muse - noncommercial research and use with attribution.
Commercial use requires written permission. See LICENSE and NOTICE.md.
*)
program MuseBenchmark;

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
  muse.baseline,
  muse.cases,
  muse.checks,
  muse.clouds,
  muse.evaluation,
  muse.generation,
  muse.learning,
  muse.lookup,
  muse.model;

type
  TCloudAblationMode = (
    camIslandsOnly,
    camCloudHints,
    camCloudScoring,
    camCloudWfc,
    camCloudWfcSpatial
  );

  TModelBuildTotals = record
    Islands: Int64;
    Clouds: Int64;
    CloudLinks: Int64;
    SelectedBytes: Int64;
    ProcessedBytes: Int64;
    OmittedBytes: Int64;
    SampledBytes: Int64;
    TruncatedStages: Integer;
  end;

  TCloudModeStats = record
    Samples: Integer;
    FirstByteCorrect: Integer;
    MatchedContinuationBytes: Int64;
    Missing: Integer;
    Partial: Integer;
    PrematureStops: Integer;
    HalfUncertainty: Integer;
    Uncertainty: Double;
    ActiveClouds: Int64;
    CloudReads: Int64;
    CloudLimited: Integer;
    ColdIslandBytes: QWord;
    ColdCloudBytes: QWord;
    ColdDecodedIslands: QWord;
    ColdDecodedClouds: QWord;
    ColdWallMs: QWord;
    WarmIslandBytes: QWord;
    WarmCloudBytes: QWord;
    WarmDecodedIslands: QWord;
    WarmDecodedClouds: QWord;
    WarmWallMs: QWord;
  end;
  TCloudModeStatsArray = array[TCloudAblationMode] of TCloudModeStats;

  TBenchmarkStats = record
    Samples: Integer;
    M03SampleCorrect: Integer;
    M03BestCorrect: Integer;
    M03StrictUntied: Integer;
    M03Missing: Integer;
    M03Ties: Integer;
    M03Uncertainty: Double;
    M06OpenTop1: Integer;
    M06OpenTiedCredit: Integer;
    M06OpenStrictUntied: Integer;
    M06OpenMissing: Integer;
    M06OpenTies: Integer;
    M06OpenUncertainty: Double;
    M06ClosedTop1: Integer;
    M06ClosedTiedCredit: Integer;
    M06ClosedStrictUntied: Integer;
    M06ClosedMissing: Integer;
    M06ClosedTies: Integer;
    M06ClosedUncertainty: Double;
    M09Correct: Integer;
    M09Missing: Integer;
    M09Partial: Integer;
    M09HalfUncertainty: Integer;
    M09Uncertainty: Double;
  end;

const
  CControlledIslandBudget = 64;

function ModeName(const AMode: TCloudAblationMode): String;
const
  CNames: array[TCloudAblationMode] of String = (
    'islands-only',
    'cloud-hints',
    'cloud-scoring',
    'cloud-wfc',
    'cloud-wfc-spatial'
  );
begin
  Result := CNames[AMode];
end;

function ModeGenerationOptions(const AMode: TCloudAblationMode;
  const ASeed: Cardinal): TGenerationOptions;
begin
  Result := BaselineGenerationOptions;
  Result.Seed := ASeed;
  Result.Lookup.Islands := CControlledIslandBudget;
  case AMode of
    camIslandsOnly:
    begin
      Result.CloudLookup := Default(TCloudLookupLimits);
      Result.CloudLookup.Enabled := False;
    end;
    camCloudHints:
    begin
      Result.CloudLookup := DefaultCloudLookupLimits;
      Result.CloudLookup.UseScoring := False;
      Result.CloudLookup.UseInCollapse := False;
      Result.CloudLookup.UseSpatialBias := False;
    end;
    camCloudScoring:
    begin
      Result.CloudLookup := DefaultCloudLookupLimits;
      Result.CloudLookup.UseScoring := True;
      Result.CloudLookup.UseInCollapse := False;
      Result.CloudLookup.UseSpatialBias := False;
    end;
    camCloudWfc:
    begin
      Result.CloudLookup := DefaultCloudLookupLimits;
      Result.CloudLookup.UseScoring := True;
      Result.CloudLookup.UseInCollapse := True;
      Result.CloudLookup.UseSpatialBias := False;
    end;
    camCloudWfcSpatial:
    begin
      Result.CloudLookup := DefaultCloudLookupLimits;
      Result.CloudLookup.UseScoring := True;
      Result.CloudLookup.UseInCollapse := True;
      Result.CloudLookup.UseSpatialBias := True;
    end;
  end;
end;

function RawBytes(const ABytes: TBytes): RawByteString;
begin
  Result := '';
  SetLength(Result, Length(ABytes));
  if Length(ABytes) > 0 then
  begin
    Move(ABytes[0], Result[1], Length(ABytes));
  end;
end;

function SingleByte(const AValue: Byte): RawByteString;
begin
  SetLength(Result, 1);
  Result[1] := AnsiChar(AValue);
end;

function MatchedPrefixLength(const AOutput,
  AExpected: RawByteString): Integer;
var
  LIndex: Integer;
  LLimit: Integer;
begin
  Result := 0;
  LLimit := Min(Length(AOutput), Length(AExpected));
  for LIndex := 1 to LLimit do
  begin
    if AOutput[LIndex] <> AExpected[LIndex] then
    begin
      Exit;
    end;
    Inc(Result);
  end;
end;

function LearnRequestModel(const ARequest: TBaselineRequest;
  out AIslandResult: TLearningResult;
  out ACloudStats: TCloudLearnStats): TMuseModel;
var
  LCloudOptions: TCloudLearnOptions;
  LIndex: Integer;
  LLimits: TLearningLimits;
  LSources: array of TLearningSource;
begin
  SetLength(LSources, Length(ARequest.Training));
  try
    for LIndex := 0 to High(LSources) do
    begin
      LSources[LIndex].ContentId := 'benchmark-' + IntToStr(LIndex);
      LSources[LIndex].Selected := True;
      LSources[LIndex].Stream := TBytesStream.Create(ARequest.Training[LIndex]);
    end;
    LLimits := DefaultLearningLimits;
    LLimits.MaxSpan := 16;
    LLimits.MaxDistance := 32;
    LCloudOptions := DefaultCloudLearnOptions;
    Result := LearnModel(LSources, LLimits, LCloudOptions, AIslandResult,
      ACloudStats);
  finally
    for LIndex := 0 to High(LSources) do
    begin
      LSources[LIndex].Stream.Free;
    end;
  end;
end;

function OutputHex(const ABytes: RawByteString): String;
begin
  if ABytes = '' then
  begin
    Exit('--');
  end;
  Result := IntToHex(Ord(ABytes[1]), 2);
end;

procedure EvaluateCloudMode(const AReader: TArgoStore;
  const APrompt, AExpected: RawByteString; const ASeed: Cardinal;
  const AMode: TCloudAblationMode; var AStats: TCloudModeStats;
  out AReply: TReplyGraph);
var
  LArgoStats: TArgoReadStats;
  LElapsed: QWord;
  LMatched: Integer;
  LOptions: TGenerationOptions;
  LStarted: QWord;
  LWarm: TReplyGraph;
begin
  LOptions := ModeGenerationOptions(AMode, ASeed);

  AReader.ClearCache;
  AReader.ResetStats;
  LStarted := GetTickCount64;
  AReply := Generate(AReader, APrompt, nil, LOptions);
  LElapsed := GetTickCount64 - LStarted;
  LArgoStats := AReader.Stats;

  Inc(AStats.Samples);
  Inc(AStats.Missing, Ord((not AReply.HasCandidate) or
    (Length(AReply.Output) = 0)));
  Inc(AStats.Partial, Ord(AReply.HasCandidate and
    (AReply.Reason <> grComplete)));
  Inc(AStats.PrematureStops, Ord(AReply.HasCandidate and
    (AReply.Reason = grComplete) and (Length(AReply.Output) > 0) and
    (Length(AReply.Output) < Length(AExpected))));
  if AReply.HasCandidate and (Length(AReply.Output) > 0) and
      (Length(AExpected) > 0) and (AReply.Output[1] = AExpected[1]) then
  begin
    Inc(AStats.FirstByteCorrect);
  end;
  if AReply.HasCandidate then
  begin
    LMatched := MatchedPrefixLength(AReply.Output, AExpected);
    Inc(AStats.MatchedContinuationBytes, LMatched);
  end;
  Inc(AStats.HalfUncertainty,
    Ord(Abs(AReply.Uncertainty - 0.5) < 0.000001));
  AStats.Uncertainty := AStats.Uncertainty + AReply.Uncertainty;
  Inc(AStats.ActiveClouds, Length(AReply.ActiveClouds));
  Inc(AStats.CloudReads, AReply.CloudReads);
  Inc(AStats.CloudLimited, Ord(AReply.CloudLimited));
  Inc(AStats.ColdIslandBytes, LArgoStats.BytesRead);
  Inc(AStats.ColdCloudBytes, LArgoStats.CloudBytesRead);
  Inc(AStats.ColdDecodedIslands, LArgoStats.DecodedIslands);
  Inc(AStats.ColdDecodedClouds, LArgoStats.DecodedClouds);
  Inc(AStats.ColdWallMs, LElapsed);

  AReader.ResetStats;
  LStarted := GetTickCount64;
  LWarm := Generate(AReader, APrompt, nil, LOptions);
  LElapsed := GetTickCount64 - LStarted;
  LArgoStats := AReader.Stats;

  Check((LWarm.HasCandidate = AReply.HasCandidate) and
    (LWarm.Output = AReply.Output) and (LWarm.Reason = AReply.Reason),
    'Warm cache changed generated output for mode ' + ModeName(AMode));
  Inc(AStats.WarmIslandBytes, LArgoStats.BytesRead);
  Inc(AStats.WarmCloudBytes, LArgoStats.CloudBytesRead);
  Inc(AStats.WarmDecodedIslands, LArgoStats.DecodedIslands);
  Inc(AStats.WarmDecodedClouds, LArgoStats.DecodedClouds);
  Inc(AStats.WarmWallMs, LElapsed);
end;

procedure Evaluate(const AReader: TArgoStore; const AIslands: TMuseIslands;
  const ARequest: TBaselineRequest; const AExpected: RawByteString;
  const AAlternative: Byte; var AStats: TBenchmarkStats;
  var AModes: TCloudModeStatsArray; const AWriteDetail: Boolean);
var
  LBaseline: TBaselineReceipt;
  LBest: Double;
  LCandidates: TMuseSpans;
  LClosedTie: Boolean;
  LCloudWfcReply: TReplyGraph;
  LExpectedByte: Byte;
  LIslandReply: TReplyGraph;
  LMode: TCloudAblationMode;
  LModeReply: TReplyGraph;
  LOpenCorrect: Boolean;
  LOpenCount: Integer;
  LOpenTop1: Boolean;
  LPrediction: TPrediction;
  LPredictions: TPredictions;
  LPrompt: RawByteString;
  LRanking: TRanking;
begin
  Check(Length(AExpected) > 0, 'Expected continuation cannot be empty');
  LExpectedByte := Ord(AExpected[1]);
  LPrompt := RawBytes(ARequest.VisiblePrefix);
  LBaseline := RunLocalBaseline(ARequest);
  SetLength(LCandidates, 2);
  LCandidates[0] := SingleByte(LExpectedByte);
  LCandidates[1] := SingleByte(AAlternative);
  LRanking := RankCandidates(AIslands, LPrompt, nil, LCandidates);
  LPredictions := Predict(AIslands, LPrompt, nil);

  LIslandReply := Default(TReplyGraph);
  LCloudWfcReply := Default(TReplyGraph);
  for LMode := Low(TCloudAblationMode) to High(TCloudAblationMode) do
  begin
    EvaluateCloudMode(AReader, LPrompt, AExpected, ARequest.Seed, LMode,
      AModes[LMode], LModeReply);
    if LMode = camIslandsOnly then
    begin
      LIslandReply := LModeReply;
    end
    else if LMode = camCloudWfc then
    begin
      LCloudWfcReply := LModeReply;
    end;
  end;

  Inc(AStats.Samples);
  Inc(AStats.M03Missing, Ord((LBaseline.Status <> bsComplete) or
    (Length(LBaseline.Output) = 0)));
  Inc(AStats.M03SampleCorrect, Ord((Length(LBaseline.Output) > 0) and
    (LBaseline.Output[0] = LExpectedByte)));
  Inc(AStats.M03BestCorrect, Ord((Length(LBaseline.BestOutput) > 0) and
    (LBaseline.BestOutput[0] = LExpectedByte)));
  Inc(AStats.M03StrictUntied, Ord((Length(LBaseline.BestOutput) > 0) and
    (LBaseline.BestOutput[0] = LExpectedByte) and not LBaseline.BestTied));
  Inc(AStats.M03Ties, Ord(LBaseline.BestTied));
  if LBaseline.MatchedObservationCount > 0 then
  begin
    AStats.M03Uncertainty := AStats.M03Uncertainty + 1 -
      LBaseline.BestSupport / LBaseline.MatchedObservationCount;
  end
  else
  begin
    AStats.M03Uncertainty := AStats.M03Uncertainty + 1;
  end;

  LBest := -1;
  LOpenCount := 0;
  LOpenCorrect := False;
  LOpenTop1 := False;
  for LPrediction in LPredictions do
  begin
    if Length(LPrediction.Link.Value) <> 1 then
    begin
      Continue;
    end;
    if LPrediction.Probability > LBest then
    begin
      LBest := LPrediction.Probability;
      LOpenCount := 1;
      LOpenCorrect := Ord(LPrediction.Link.Value[1]) = LExpectedByte;
      LOpenTop1 := LOpenCorrect;
    end
    else if LPrediction.Probability = LBest then
    begin
      Inc(LOpenCount);
      LOpenCorrect := LOpenCorrect or
        (Ord(LPrediction.Link.Value[1]) = LExpectedByte);
    end;
  end;
  Inc(AStats.M06OpenMissing, Ord(LOpenCount = 0));
  Inc(AStats.M06OpenTies, Ord(LOpenCount > 1));
  Inc(AStats.M06OpenTop1, Ord((LOpenCount > 0) and LOpenTop1));
  Inc(AStats.M06OpenTiedCredit, Ord((LOpenCount > 0) and LOpenCorrect));
  Inc(AStats.M06OpenStrictUntied, Ord((LOpenCount = 1) and LOpenTop1));
  if LOpenCount > 0 then
  begin
    AStats.M06OpenUncertainty := AStats.M06OpenUncertainty + 1 - LBest;
  end
  else
  begin
    AStats.M06OpenUncertainty := AStats.M06OpenUncertainty + 1;
  end;

  Inc(AStats.M06ClosedMissing, Ord(LRanking.Winner < 0));
  LClosedTie := (LRanking.Winner >= 0) and
    (Length(LRanking.LogScores) = 2) and
    (LRanking.LogScores[0] = LRanking.LogScores[1]);
  Inc(AStats.M06ClosedTop1, Ord(LRanking.Winner = 0));
  Inc(AStats.M06ClosedTiedCredit, Ord((LRanking.Winner = 0) or LClosedTie));
  Inc(AStats.M06ClosedStrictUntied,
    Ord((LRanking.Winner = 0) and not LClosedTie));
  if Length(LRanking.LogScores) = 2 then
  begin
    Inc(AStats.M06ClosedTies, Ord(LClosedTie));
  end;
  AStats.M06ClosedUncertainty := AStats.M06ClosedUncertainty +
    LRanking.Uncertainty;

  Inc(AStats.M09Missing, Ord((not LIslandReply.HasCandidate) or
    (Length(LIslandReply.Output) = 0)));
  Inc(AStats.M09Correct, Ord(LIslandReply.HasCandidate and
    (Length(LIslandReply.Output) > 0) and
    (Ord(LIslandReply.Output[1]) = LExpectedByte)));
  Inc(AStats.M09Partial, Ord(LIslandReply.HasCandidate and
    (LIslandReply.Reason <> grComplete)));
  Inc(AStats.M09HalfUncertainty,
    Ord(Abs(LIslandReply.Uncertainty - 0.5) < 0.000001));
  AStats.M09Uncertainty := AStats.M09Uncertainty + LIslandReply.Uncertainty;

  if not AWriteDetail then
  begin
    Exit;
  end;
  WriteLn('fixture=', ARequest.FixtureId,
    ' expected=', IntToHex(LExpectedByte, 2),
    ' m03-sample=', OutputHex(RawBytes(LBaseline.Output)),
    ' m03-best=', OutputHex(RawBytes(LBaseline.BestOutput)),
    ' m03-support=', LBaseline.BestSupport, '/',
      LBaseline.MatchedObservationCount,
    ' m06-open-best=', LBest:0:6,
    ' m06-open-tied=', Ord(LOpenCount > 1),
    ' m06-closed-winner=', LRanking.Winner,
    ' m09-first=', OutputHex(LIslandReply.Output),
    ' m09-reason=', Ord(LIslandReply.Reason),
    ' cloud-wfc-first=', OutputHex(LCloudWfcReply.Output),
    ' cloud-wfc-active=', Length(LCloudWfcReply.ActiveClouds));
end;

procedure AccumulateBuildTotals(var ATotals: TModelBuildTotals;
  const AModel: TMuseModel; const ACloudStats: TCloudLearnStats);
begin
  Inc(ATotals.Islands, Length(AModel.Islands));
  Inc(ATotals.Clouds, Length(AModel.Clouds));
  Inc(ATotals.CloudLinks, ACloudStats.CloudLinkCount);
  Inc(ATotals.SelectedBytes, ACloudStats.SelectedBytes);
  Inc(ATotals.ProcessedBytes, ACloudStats.ProcessedBytes);
  Inc(ATotals.OmittedBytes, ACloudStats.OmittedBytes);
  Inc(ATotals.SampledBytes, ACloudStats.SampledBytes);
  Inc(ATotals.TruncatedStages, ACloudStats.TruncatedStages);
end;

procedure WriteModelSummary(const AName: String;
  const ATrainBytes: Int64; const ATotals: TModelBuildTotals);
begin
  WriteLn(AName, '-model train-bytes=', ATrainBytes,
    ' islands=', ATotals.Islands,
    ' clouds=', ATotals.Clouds,
    ' cloud-links=', ATotals.CloudLinks,
    ' selected-bytes=', ATotals.SelectedBytes,
    ' processed-bytes=', ATotals.ProcessedBytes,
    ' omitted-bytes=', ATotals.OmittedBytes,
    ' sampled-bytes=', ATotals.SampledBytes,
    ' truncated-stages=', ATotals.TruncatedStages);
end;

procedure RunCase(const ARoot, ARevision: String;
  const ARequest: TBaselineRequest; const AExpected, AAlternative: Byte;
  var AStats: TBenchmarkStats; var AModes: TCloudModeStatsArray;
  var ABuildTotals: TModelBuildTotals; var ATrainBytes: Int64);
var
  LCloudStats: TCloudLearnStats;
  LError: String;
  LIndex: Integer;
  LIslandResult: TLearningResult;
  LModel: TMuseModel;
  LReader: TArgoStore;
begin
  for LIndex := 0 to High(ARequest.Training) do
  begin
    Inc(ATrainBytes, Length(ARequest.Training[LIndex]));
  end;
  LModel := LearnRequestModel(ARequest, LIslandResult, LCloudStats);
  AccumulateBuildTotals(ABuildTotals, LModel, LCloudStats);
  Check(TArgoWriter.WriteModel(ARoot, 'benchmark', ARevision, LModel,
    LError), LError);
  LReader := TArgoStore.Create(ARoot, ARevision, 64);
  try
    Check(LReader.OpenStatus = rsReady, LReader.LastError);
    Evaluate(LReader, LModel.Islands, ARequest, SingleByte(AExpected),
      AAlternative, AStats, AModes, True);
  finally
    LReader.Free;
  end;
end;

procedure WriteSummary(const AName: String; const AStats: TBenchmarkStats);
begin
  WriteLn(AName, '-summary samples=', AStats.Samples,
    ' m03-sample-correct=', AStats.M03SampleCorrect,
    ' m03-best-correct=', AStats.M03BestCorrect,
    ' m03-strict-untied=', AStats.M03StrictUntied,
    ' m03-missing=', AStats.M03Missing,
    ' m03-ties=', AStats.M03Ties,
    ' m03-uncertainty=', AStats.M03Uncertainty / AStats.Samples:0:6,
    ' m06-open-top1=', AStats.M06OpenTop1,
    ' m06-open-tied-credit=', AStats.M06OpenTiedCredit,
    ' m06-open-strict-untied=', AStats.M06OpenStrictUntied,
    ' m06-open-missing=', AStats.M06OpenMissing,
    ' m06-open-ties=', AStats.M06OpenTies,
    ' m06-open-uncertainty=',
      AStats.M06OpenUncertainty / AStats.Samples:0:6,
    ' m06-closed-top1=', AStats.M06ClosedTop1,
    ' m06-closed-tied-credit=', AStats.M06ClosedTiedCredit,
    ' m06-closed-strict-untied=', AStats.M06ClosedStrictUntied,
    ' m06-closed-missing=', AStats.M06ClosedMissing,
    ' m06-closed-ties=', AStats.M06ClosedTies,
    ' m06-closed-uncertainty=',
      AStats.M06ClosedUncertainty / AStats.Samples:0:6,
    ' m09-correct=', AStats.M09Correct,
    ' m09-missing=', AStats.M09Missing,
    ' m09-partial=', AStats.M09Partial,
    ' m09-half-uncertainty=', AStats.M09HalfUncertainty,
    ' m09-uncertainty=', AStats.M09Uncertainty / AStats.Samples:0:6);
end;

procedure WriteModeSummary(const AName: String;
  const AMode: TCloudAblationMode; const AStats: TCloudModeStats);
var
  LColdTotal: QWord;
  LWarmTotal: QWord;
begin
  LColdTotal := AStats.ColdIslandBytes + AStats.ColdCloudBytes;
  LWarmTotal := AStats.WarmIslandBytes + AStats.WarmCloudBytes;
  WriteLn(AName, '-ablation mode=', ModeName(AMode),
    ' samples=', AStats.Samples,
    ' island-budget=', CControlledIslandBudget,
    ' first-correct=', AStats.FirstByteCorrect,
    ' matched-bytes=', AStats.MatchedContinuationBytes,
    ' missing=', AStats.Missing,
    ' partial=', AStats.Partial,
    ' premature-stops=', AStats.PrematureStops,
    ' active-clouds=', AStats.ActiveClouds,
    ' cloud-reads=', AStats.CloudReads,
    ' cloud-limited=', AStats.CloudLimited,
    ' uncertainty=', AStats.Uncertainty / AStats.Samples:0:6,
    ' cold-island-bytes=', AStats.ColdIslandBytes,
    ' cold-cloud-bytes=', AStats.ColdCloudBytes,
    ' cold-total-bytes=', LColdTotal,
    ' cold-decoded-islands=', AStats.ColdDecodedIslands,
    ' cold-decoded-clouds=', AStats.ColdDecodedClouds,
    ' cold-wall-ms=', AStats.ColdWallMs,
    ' warm-island-bytes=', AStats.WarmIslandBytes,
    ' warm-cloud-bytes=', AStats.WarmCloudBytes,
    ' warm-total-bytes=', LWarmTotal,
    ' warm-decoded-islands=', AStats.WarmDecodedIslands,
    ' warm-decoded-clouds=', AStats.WarmDecodedClouds,
    ' warm-wall-ms=', AStats.WarmWallMs);
end;

procedure WriteAllModeSummaries(const AName: String;
  const AModes: TCloudModeStatsArray);
var
  LMode: TCloudAblationMode;
begin
  for LMode := Low(TCloudAblationMode) to High(TCloudAblationMode) do
  begin
    WriteModeSummary(AName, LMode, AModes[LMode]);
  end;
end;

function ReadRange(const APath: String; const AOffset: Int64;
  const ALength: Integer): TBytes;
var
  LStream: TFileStream;
begin
  Result := nil;
  SetLength(Result, ALength);
  LStream := TFileStream.Create(APath, fmOpenRead or fmShareDenyWrite);
  try
    Check(LStream.Seek(AOffset, soBeginning) = AOffset,
      'Cannot seek to the benchmark split');
    LStream.ReadBuffer(Result[0], Length(Result));
  finally
    LStream.Free;
  end;
end;

procedure RunEnwik8(const ARoot, APath: String; const ATrainingBytes,
  ASeedCount: Integer);
const
  CSamples = 32;
  CValidationOffset = 90000000;
  CValidationBytes = 5000000;
  CPromptBytes = 16;
  CContinuationBytes = 16;
var
  LBuildTotals: TModelBuildTotals;
  LCloudStats: TCloudLearnStats;
  LContinuationLen: Integer;
  LError: String;
  LExpected: RawByteString;
  LIndex: Integer;
  LIslandResult: TLearningResult;
  LModel: TMuseModel;
  LModes: TCloudModeStatsArray;
  LOffset: Int64;
  LReader: TArgoStore;
  LRequest: TBaselineRequest;
  LSeed: Integer;
  LStats: TBenchmarkStats;
  LValidation: TBytes;
begin
  LRequest := Default(TBaselineRequest);
  LRequest.FixtureId := 'enwik8-prefix-to-validation';
  LRequest.ModelRevision := 'enwik8.fixed-split.v1';
  LRequest.Order := 4;
  LRequest.Seed := 42;
  LRequest.MaxBacktracks := 64;
  SetLength(LRequest.Training, 1);
  LRequest.Training[0] := ReadRange(APath, 0, ATrainingBytes);
  LModel := LearnRequestModel(LRequest, LIslandResult, LCloudStats);
  Check(TArgoWriter.WriteModel(ARoot, 'benchmark', 'enwik8', LModel,
    LError), LError);
  LBuildTotals := Default(TModelBuildTotals);
  AccumulateBuildTotals(LBuildTotals, LModel, LCloudStats);
  WriteModelSummary('enwik8', ATrainingBytes, LBuildTotals);
  LReader := TArgoStore.Create(ARoot, 'enwik8', 64);
  try
    Check(LReader.OpenStatus = rsReady, LReader.LastError);
    LStats := Default(TBenchmarkStats);
    LModes := Default(TCloudModeStatsArray);
    for LIndex := 0 to CSamples - 1 do
    begin
      LOffset := CValidationOffset +
        (Int64(LIndex) * (CValidationBytes - CPromptBytes - 1)) div
        (CSamples - 1);
      LContinuationLen := Min(CContinuationBytes,
        Integer((CValidationOffset + CValidationBytes) -
        (LOffset + CPromptBytes)));
      LValidation := ReadRange(APath, LOffset,
        CPromptBytes + LContinuationLen);
      LRequest.VisiblePrefix := Copy(LValidation, 0, CPromptBytes);
      LExpected := RawBytes(Copy(LValidation, CPromptBytes,
        LContinuationLen));
      for LSeed := 0 to ASeedCount - 1 do
      begin
        LRequest.Seed := 42 + LIndex * ASeedCount + LSeed;
        Evaluate(LReader, LModel.Islands, LRequest, LExpected,
          Ord(LExpected[1]) xor $FF, LStats, LModes,
          (LIndex = 0) and (LSeed = 0));
      end;
    end;
  finally
    LReader.Free;
  end;
  WriteSummary('enwik8', LStats);
  WriteAllModeSummaries('enwik8', LModes);
end;

procedure CheckControlledResults(const AStats: TBenchmarkStats;
  const AModes: TCloudModeStatsArray);
var
  LMode: TCloudAblationMode;
begin
  Check((AStats.M03SampleCorrect = 2) and (AStats.M03BestCorrect = 1) and
    (AStats.M03StrictUntied = 0) and (AStats.M03Ties = 5),
    'Controlled M03 accounting changed');
  Check((AStats.Samples = BaselineCaseCount) and
    (AStats.M06OpenTop1 = 4) and (AStats.M06OpenTiedCredit = 5) and
    (AStats.M06OpenStrictUntied = 4) and (AStats.M06OpenTies = 1),
    'Controlled M06 open tie accounting changed');
  Check((AStats.M06ClosedTop1 = 4) and
    (AStats.M06ClosedTiedCredit = 5) and
    (AStats.M06ClosedStrictUntied = 4) and
    (AStats.M06ClosedMissing = 0) and
    (AStats.M06ClosedTies = 1),
    'Controlled M06 closed accounting changed');
  Check((AStats.M09Correct = 4) and (AStats.M09Missing = 0) and
    (AStats.M09Partial = 0) and (AStats.M09HalfUncertainty = 1),
    'Controlled M09 islands-only baseline behavior changed');

  Check((AModes[camIslandsOnly].FirstByteCorrect = 4) and
    (AModes[camIslandsOnly].ActiveClouds = 0) and
    (AModes[camIslandsOnly].CloudReads = 0) and
    (AModes[camIslandsOnly].ColdCloudBytes = 0) and
    (AModes[camIslandsOnly].ColdDecodedClouds = 0) and
    (AModes[camIslandsOnly].WarmCloudBytes = 0),
    'Islands-only mode unexpectedly read clouds or regressed');

  for LMode := camCloudHints to camCloudWfcSpatial do
  begin
    Check(AModes[LMode].FirstByteCorrect >=
      AModes[camIslandsOnly].FirstByteCorrect,
      'Cloud mode ' + ModeName(LMode) +
      ' regressed below islands-only on controlled paired distinctions');
    Check((AModes[LMode].Missing = 0) and (AModes[LMode].Partial = 0),
      'Cloud mode ' + ModeName(LMode) + ' produced missing or partial replies');
    Check((AModes[LMode].ActiveClouds > 0) and
      (AModes[LMode].CloudReads > 0) and
      (AModes[LMode].ColdCloudBytes > 0) and
      (AModes[LMode].ColdDecodedClouds > 0),
      'Cloud mode ' + ModeName(LMode) + ' did not activate Argo clouds');
    Check((AModes[LMode].WarmIslandBytes + AModes[LMode].WarmCloudBytes) <=
      (AModes[LMode].ColdIslandBytes + AModes[LMode].ColdCloudBytes),
      'Warm cache read more Argo bytes than cold cache in ' + ModeName(LMode));
  end;
  for LMode := camCloudScoring to camCloudWfcSpatial do
  begin
    Check(AModes[LMode].FirstByteCorrect >
      AModes[camCloudHints].FirstByteCorrect,
      'Cloud mode ' + ModeName(LMode) +
      ' did not improve controlled paired distinctions over cloud-hints');
  end;
end;

var
  LBuildTotals: TModelBuildTotals;
  LCase: Integer;
  LControlledTrainBytes: Int64;
  LModes: TCloudModeStatsArray;
  LRequest: TBaselineRequest;
  LSeedCount: Integer;
  LStats: TBenchmarkStats;
  LTrainingBytes: Integer;
begin
  if (ParamCount < 1) or (ParamCount > 4) then
  begin
    raise EArgumentException.Create(
      'Usage: muse.benchmark ROOT [ENWIK8 [TRAINING_BYTES [SEEDS]]]');
  end;
  LStats := Default(TBenchmarkStats);
  LModes := Default(TCloudModeStatsArray);
  LBuildTotals := Default(TModelBuildTotals);
  LControlledTrainBytes := 0;
  for LCase := 0 to BaselineCaseCount - 1 do
  begin
    LRequest := BaselineCase(LCase);
    RunCase(ParamStr(1), 'case-' + IntToStr(LCase), LRequest,
      BaselineExpectedByte(LCase), BaselineAlternativeByte(LCase), LStats,
      LModes, LBuildTotals, LControlledTrainBytes);
  end;
  WriteModelSummary('controlled', LControlledTrainBytes, LBuildTotals);
  WriteSummary('controlled', LStats);
  WriteAllModeSummaries('controlled', LModes);
  CheckControlledResults(LStats, LModes);
  if ParamCount = 2 then
  begin
    RunEnwik8(ParamStr(1), ParamStr(2), 1024, 1);
  end
  else if ParamCount > 2 then
  begin
    if not TryStrToInt(ParamStr(3), LTrainingBytes) or
      (LTrainingBytes < 1) or (LTrainingBytes > MaximumBaselineBytes) then
    begin
      raise EArgumentException.Create('TRAINING_BYTES is outside 1..65536');
    end;
    LSeedCount := 1;
    if (ParamCount = 4) and (not TryStrToInt(ParamStr(4), LSeedCount) or
      (LSeedCount < 1) or (LSeedCount > 100)) then
    begin
      raise EArgumentException.Create('SEEDS is outside 1..100');
    end;
    RunEnwik8(ParamStr(1), ParamStr(2), LTrainingBytes, LSeedCount);
  end;
  WriteLn('PASS matched M03 M06 M09 cloud benchmark');
end.
