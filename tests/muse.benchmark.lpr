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
  Classes,
  SysUtils,
  argo.store,
  muse.baseline,
  muse.cases,
  muse.checks,
  muse.evaluation,
  muse.generation,
  muse.learning,
  muse.model;

type
  TBenchmarkStats = record
    Samples: Integer;
    M03SampleCorrect: Integer;
    M03BestCorrect: Integer;
    M03Missing: Integer;
    M03Ties: Integer;
    M03Uncertainty: Double;
    M06OpenCorrect: Integer;
    M06OpenMissing: Integer;
    M06OpenTies: Integer;
    M06OpenUncertainty: Double;
    M06ClosedCorrect: Integer;
    M06ClosedMissing: Integer;
    M06ClosedTies: Integer;
    M06ClosedUncertainty: Double;
    M09Correct: Integer;
    M09Missing: Integer;
    M09Partial: Integer;
    M09HalfUncertainty: Integer;
    M09Uncertainty: Double;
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

function LearnRequest(const ARequest: TBaselineRequest): TMuseIslands;
var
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
    Result := LearnIslands(LSources, LLimits).Islands;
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

procedure Evaluate(const AReader: TArgoStore; const AIslands: TMuseIslands;
  const ARequest: TBaselineRequest; const AExpected, AAlternative: Byte;
  var AStats: TBenchmarkStats; const AWriteDetail: Boolean);
var
  LBaseline: TBaselineReceipt;
  LBest: Double;
  LCandidates: TMuseSpans;
  LOpenCount: Integer;
  LOpenCorrect: Boolean;
  LPrediction: TPrediction;
  LPredictions: TPredictions;
  LRanking: TRanking;
  LReply: TReplyGraph;
begin
  LBaseline := RunLocalBaseline(ARequest);
  SetLength(LCandidates, 2);
  LCandidates[0] := SingleByte(AExpected);
  LCandidates[1] := SingleByte(AAlternative);
  LRanking := RankCandidates(AIslands, RawBytes(ARequest.VisiblePrefix), nil,
    LCandidates);
  LPredictions := Predict(AIslands, RawBytes(ARequest.VisiblePrefix), nil);
  LReply := Generate(AReader, RawBytes(ARequest.VisiblePrefix), nil,
    DefaultGenerationOptions);
  Inc(AStats.Samples);
  Inc(AStats.M03Missing, Ord((LBaseline.Status <> bsComplete) or
    (Length(LBaseline.Output) = 0)));
  Inc(AStats.M03SampleCorrect, Ord((Length(LBaseline.Output) > 0) and
    (LBaseline.Output[0] = AExpected)));
  Inc(AStats.M03BestCorrect, Ord((Length(LBaseline.BestOutput) > 0) and
    (LBaseline.BestOutput[0] = AExpected)));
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
      LOpenCorrect := Ord(LPrediction.Link.Value[1]) = AExpected;
    end
    else if LPrediction.Probability = LBest then
    begin
      Inc(LOpenCount);
      LOpenCorrect := LOpenCorrect or
        (Ord(LPrediction.Link.Value[1]) = AExpected);
    end;
  end;
  Inc(AStats.M06OpenMissing, Ord(LOpenCount = 0));
  Inc(AStats.M06OpenTies, Ord(LOpenCount > 1));
  Inc(AStats.M06OpenCorrect, Ord((LOpenCount > 0) and LOpenCorrect));
  if LOpenCount > 0 then
  begin
    AStats.M06OpenUncertainty := AStats.M06OpenUncertainty + 1 - LBest;
  end
  else
  begin
    AStats.M06OpenUncertainty := AStats.M06OpenUncertainty + 1;
  end;
  Inc(AStats.M06ClosedMissing, Ord(LRanking.Winner < 0));
  Inc(AStats.M06ClosedCorrect, Ord(LRanking.Winner = 0));
  if Length(LRanking.Scores) = 2 then
  begin
    Inc(AStats.M06ClosedTies, Ord((LRanking.Winner >= 0) and
      (LRanking.Scores[0] = LRanking.Scores[1])));
  end;
  AStats.M06ClosedUncertainty := AStats.M06ClosedUncertainty +
    LRanking.Uncertainty;
  Inc(AStats.M09Missing, Ord(not LReply.HasCandidate or
    (Length(LReply.Output) = 0)));
  Inc(AStats.M09Correct, Ord((Length(LReply.Output) > 0) and
    (Ord(LReply.Output[1]) = AExpected)));
  Inc(AStats.M09Partial, Ord(LReply.Reason <> grComplete));
  Inc(AStats.M09HalfUncertainty,
    Ord(Abs(LReply.Uncertainty - 0.5) < 0.000001));
  AStats.M09Uncertainty := AStats.M09Uncertainty + LReply.Uncertainty;
  if not AWriteDetail then
  begin
    Exit;
  end;
  WriteLn('fixture=', ARequest.FixtureId,
    ' expected=', IntToHex(AExpected, 2),
    ' m03-sample=', OutputHex(RawBytes(LBaseline.Output)),
    ' m03-best=', OutputHex(RawBytes(LBaseline.BestOutput)),
    ' m03-support=', LBaseline.BestSupport, '/',
      LBaseline.MatchedObservationCount,
    ' m06-open-best=', LBest:0:6,
    ' m06-open-tied=', Ord(LOpenCount > 1),
    ' m06-closed-winner=', LRanking.Winner,
    ' m09-first=', OutputHex(LReply.Output),
    ' m09-reason=', Ord(LReply.Reason));
end;

procedure RunCase(const ARoot, ARevision: String;
  const ARequest: TBaselineRequest; const AExpected, AAlternative: Byte;
  var AStats: TBenchmarkStats);
var
  LError: String;
  LIslands: TMuseIslands;
  LReader: TArgoStore;
begin
  LIslands := LearnRequest(ARequest);
  Check(TArgoWriter.WriteModel(ARoot, 'benchmark', ARevision, LIslands,
    LError), LError);
  LReader := TArgoStore.Create(ARoot, ARevision, 64);
  try
    Check(LReader.OpenStatus = rsReady, LReader.LastError);
    Evaluate(LReader, LIslands, ARequest, AExpected, AAlternative, AStats,
      True);
  finally
    LReader.Free;
  end;
end;

procedure WriteSummary(const AName: String; const AStats: TBenchmarkStats);
begin
  WriteLn(AName, '-summary samples=', AStats.Samples,
    ' m03-sample-correct=', AStats.M03SampleCorrect,
    ' m03-best-correct=', AStats.M03BestCorrect,
    ' m03-missing=', AStats.M03Missing,
    ' m03-ties=', AStats.M03Ties,
    ' m03-uncertainty=', AStats.M03Uncertainty / AStats.Samples:0:6,
    ' m06-open-correct=', AStats.M06OpenCorrect,
    ' m06-open-missing=', AStats.M06OpenMissing,
    ' m06-open-ties=', AStats.M06OpenTies,
    ' m06-open-uncertainty=',
      AStats.M06OpenUncertainty / AStats.Samples:0:6,
    ' m06-closed-correct=', AStats.M06ClosedCorrect,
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

procedure RunEnwik8(const ARoot, APath: String);
const
  CSamples = 32;
  CTrainingBytes = 1024;
  CValidationOffset = 90000000;
  CValidationBytes = 5000000;
  CPromptBytes = 16;
var
  LError: String;
  LExpected: Byte;
  LIndex: Integer;
  LIslands: TMuseIslands;
  LOffset: Int64;
  LReader: TArgoStore;
  LRequest: TBaselineRequest;
  LStats: TBenchmarkStats;
  LValidation: TBytes;
begin
  LRequest := Default(TBaselineRequest);
  LRequest.FixtureId := 'enwik8-1k-to-validation';
  LRequest.ModelRevision := 'enwik8.fixed-split.v1';
  LRequest.Order := 4;
  LRequest.Seed := 42;
  LRequest.MaxBacktracks := 64;
  SetLength(LRequest.Training, 1);
  LRequest.Training[0] := ReadRange(APath, 0, CTrainingBytes);
  LIslands := LearnRequest(LRequest);
  Check(TArgoWriter.WriteModel(ARoot, 'benchmark', 'enwik8', LIslands,
    LError), LError);
  LReader := TArgoStore.Create(ARoot, 'enwik8', 64);
  try
    Check(LReader.OpenStatus = rsReady, LReader.LastError);
    LStats := Default(TBenchmarkStats);
    for LIndex := 0 to CSamples - 1 do
    begin
      LOffset := CValidationOffset +
        (Int64(LIndex) * (CValidationBytes - CPromptBytes - 1)) div
        (CSamples - 1);
      LValidation := ReadRange(APath, LOffset, CPromptBytes + 1);
      LRequest.VisiblePrefix := Copy(LValidation, 0, CPromptBytes);
      LRequest.Seed := 42 + LIndex;
      LExpected := LValidation[CPromptBytes];
      Evaluate(LReader, LIslands, LRequest, LExpected, LExpected xor $FF,
        LStats, LIndex = 0);
    end;
  finally
    LReader.Free;
  end;
  WriteSummary('enwik8', LStats);
end;

var
  LCase: Integer;
  LRequest: TBaselineRequest;
  LStats: TBenchmarkStats;
begin
  if (ParamCount < 1) or (ParamCount > 2) then
  begin
    raise EArgumentException.Create('Usage: muse.benchmark ROOT [ENWIK8]');
  end;
  LStats := Default(TBenchmarkStats);
  for LCase := 0 to BaselineCaseCount - 1 do
  begin
    LRequest := BaselineCase(LCase);
    RunCase(ParamStr(1), 'case-' + IntToStr(LCase), LRequest,
      BaselineExpectedByte(LCase), BaselineAlternativeByte(LCase), LStats);
  end;
  WriteSummary('controlled', LStats);
  if ParamCount = 2 then
  begin
    RunEnwik8(ParamStr(1), ParamStr(2));
  end;
  WriteLn('PASS matched M03 M06 M09 benchmark');
end.
