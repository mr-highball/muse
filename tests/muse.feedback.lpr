(*
Copyright (c) 2026 mr-highball
SPDX-License-Identifier: LicenseRef-Muse-NC-1.0
Muse - noncommercial research and use with attribution.
Commercial use requires written permission. See LICENSE and NOTICE.md.
*)
program MuseFeedback;

{$mode delphi}
{$H+}

uses
  {$IFDEF UNIX}
  cthreads,
  {$ENDIF}
  Classes,
  SysUtils,
  muse.bia,
  muse.checks,
  muse.generation,
  muse.learning,
  muse.lookup,
  muse.model,
  muse.termination,
  muse.trust,
  muse.trust.feeder,
  muse.trust.learning;

function Ambiguous: TMuseIslands;
begin
  Result := nil;
  SetLength(Result, 3);
  Result[0].Id := 1;
  Result[0].Spans := ['A'];
  Result[1].Id := 2;
  Result[1].Spans := ['X'];
  Result[2].Id := 3;
  Result[2].Spans := ['Y'];
  SetLength(Result[0].Links, 1);
  Result[0].Links[0].Cue := 'A';
  Result[0].Links[0].Target := 2;
  Result[0].Links[0].Value := 'X';
  Result[0].Links[0].Support := 20;
  Result[0].Links[0].Stops := 10;
  SetLength(Result[1].Links, 1);
  Result[1].Links[0].Cue := 'X';
  Result[1].Links[0].Target := 3;
  Result[1].Links[0].Value := 'Y';
  Result[1].Links[0].Support := 20;
  Result[1].Links[0].Stops := 20;
end;

function Meter(const AEnergy: Double): IStopProvider;
var
  LOptions: TBiaOptions;
begin
  LOptions := DefaultBiaOptions;
  LOptions.InitialEnergy := AEnergy;
  LOptions.IslandPower := 0;
  LOptions.CloudPower := 0;
  LOptions.SoftStopFloor := 0.1;
  LOptions.PressureStopScale := 0;
  Result := BiaProvider(LOptions);
end;

function Pair(const AReverse: Boolean): TStopPolicy;
begin
  Result := Default(TStopPolicy);
  if AReverse then
  begin
    AddStopProvider(Result, Meter(8));
    AddStopProvider(Result, Meter(0));
  end
  else
  begin
    AddStopProvider(Result, Meter(0));
    AddStopProvider(Result, Meter(8));
  end;
end;

procedure RejectReceipt(const ALearner: TTrustLearner; const AReceipt: TTrustPrediction);
var
  LRejected: Boolean;
begin
  LRejected := False;
  try
    ALearner.Feedback(AReceipt, 'X');
  except
    on EArgumentException do
    begin
      LRejected := True;
    end;
  end;
  Check(LRejected, 'Invalid feedback receipt was accepted');
end;

procedure EqualGraphs(const ALeft, ARight: ITrustGraph);
var
  LIndex: Integer;
  LLeft: TTrustEdge;
  LRight: TTrustEdge;
begin
  Check(ALeft.EdgeCount = ARight.EdgeCount, 'Replay changed edge count');
  for LIndex := 0 to ALeft.EdgeCount - 1 do
  begin
    LLeft := ALeft.EdgeAt(LIndex);
    LRight := ARight.EdgeAt(LIndex);
    Check((CompareTrustEdges(LLeft, LRight) = 0) and (LLeft.Trials = LRight.Trials) and
      (LLeft.Loss = LRight.Loss) and (LLeft.MinSpan = LRight.MinSpan),
      'Incremental or reordered feedback changed statistics');
  end;
end;

procedure CheckReceipts(const AReader: TMuseReader);
var
  LPolicy: TStopPolicy;
  LOptions: TGenerationOptions;
  LFirst: TTrustPrediction;
  LSecond: TTrustPrediction;
  LGraph: ITrustGraph;
  LLearner: TTrustLearner;
  LOther: TTrustLearner;
  LEdge: TTrustEdge;
  LStarting: ITrustGraph;
begin
  LOptions := DefaultGenerationOptions;
  LPolicy := Pair(False);
  AddStopProvider(LPolicy, CloudStopProvider);
  LLearner := TTrustLearner.Create(AReader);
  try
    LStarting := LLearner.Snapshot;
    LFirst := LLearner.Predict('A', nil, LOptions, LPolicy);
    LSecond := LLearner.Predict('A', nil, LOptions, LPolicy);
    Check((LFirst.Id <> LSecond.Id) and (LFirst.Output = LSecond.Output) and
      (LFirst.Output <> '') and (LLearner.Snapshot.EdgeCount = 0),
      'Prediction learned from its own output');
    LOther := TTrustLearner.Create(AReader);
    try
      RejectReceipt(LOther, LSecond);
    finally
      LOther.Free;
    end;
    LSecond.Output := 'changed';
    LLearner.Feedback(LSecond, 'XY');
    RejectReceipt(LLearner, LSecond);
    LGraph := LLearner.Snapshot;
    Check((LStarting.EdgeCount = 0) and (LLearner.Decisions = 1) and
      LGraph.Find(trGlobal, 0, LPolicy.ProviderName(0), LEdge) and
      (LEdge.Loss = TrustLossScale), 'Wrong stop must incur a full squared loss');
    Check(LGraph.Find(trIsland, 1, LPolicy.ProviderName(1), LEdge) and
      (LEdge.Loss = 10000) and (LEdge.Trials = 1) and (LEdge.MinSpan = 1),
      'Correct soft vote lost accuracy or scope');
    Check(not LGraph.Find(trGlobal, 0, 'cloud', LEdge), 'Abstention received feedback');
    LLearner.Feedback(LFirst, 'X');
    Check(LGraph.Find(trGlobal, 0, LPolicy.ProviderName(0), LEdge) and
      (LEdge.Trials = 1), 'Earlier snapshot was mutated');
    LOther := TTrustLearner.Create(AReader, LGraph);
    try
      LOther.LearnFrame('A', 'X', nil, LOptions, LPolicy);
      EqualGraphs(LLearner.Snapshot, LOther.Snapshot);
    finally
      LOther.Free;
    end;
    LGraph := LLearner.Snapshot;
    LLearner.LearnWindow('A', 'X', nil, LOptions, LPolicy, False);
    LLearner.LearnFrame('A', 'Z', nil, LOptions, LPolicy);
    LLearner.LearnFrame('A', '', nil, LOptions, LPolicy);
    LLearner.LearnFrame('?', 'XY', nil, LOptions, LPolicy);
    LFirst := LLearner.Predict('A', nil, LOptions, LPolicy);
    LLearner.Discard(LFirst);
    RejectReceipt(LLearner, LFirst);
    EqualGraphs(LGraph, LLearner.Snapshot);
    Check((LLearner.Skipped = 4) and (LLearner.Frames = 6),
      'A cut, divergence, empty label or missed proposal counted as a stop label');
    LPolicy := Default(TStopPolicy);
    AddStopProvider(LPolicy, Meter(0));
    AddStopProvider(LPolicy, Meter(0.25));
    LLearner.LearnFrame('A', 'XY', nil, LOptions, LPolicy);
    Check((LLearner.Gaps = 1) and
      LLearner.Snapshot.Find(trGlobal, 0, TrustCoverage, LEdge) and
      (LEdge.Loss = TrustLossScale), 'Unanimous wrong votes left no evidence');
  finally
    LLearner.Free;
  end;
end;

procedure CheckVariants(const AReader: TMuseReader);
var
  LOptions: TGenerationOptions;
  LLearner: TTrustLearner;
  LTrusted: TStopPolicy;
  LReversed: TStopPolicy;
  LTrace: TStopTrace;
  LReverseTrace: TStopTrace;
  LGraph: ITrustGraph;
  LFixed: TReplyGraph;
  LReply: TReplyGraph;
  LReverse: TReplyGraph;
  LIndex: Integer;
  LRejected: Boolean;
begin
  LOptions := DefaultGenerationOptions;
  LTrusted := Pair(False);
  LReversed := Pair(True);
  Check((LTrusted.ProviderName(0) <> LTrusted.ProviderName(1)) and
    (LTrusted.ProviderName(0) = LReversed.ProviderName(1)),
    'Bia identity depends on registration order');
  LRejected := False;
  try
    AddStopProvider(LTrusted, Meter(8), 2);
  except
    on EArgumentException do
    begin
      LRejected := True;
    end;
  end;
  Check(LRejected and (LTrusted.Count = 2), 'Identical duplicate bought an extra vote');
  LFixed := GenerateWithStopping(AReader, 'A', nil, LOptions, LTrusted, LTrace);
  Check((BiaReading(LTrace.Steps[0].Votes[0]).EnergyAfter = 0) and
    (BiaReading(LTrace.Steps[0].Votes[1]).EnergyAfter = 7),
    'The two configurations shared their energy state');
  LLearner := TTrustLearner.Create(AReader);
  try
    for LIndex := 1 to 32 do
    begin
      LLearner.LearnFrame('A', 'XY', nil, LOptions, LTrusted);
    end;
    LGraph := LLearner.Snapshot;
  finally
    LLearner.Free;
  end;
  LTrusted.Trust := LGraph;
  LReversed.Trust := LGraph;
  LReply := GenerateWithStopping(AReader, 'A', nil, LOptions, LTrusted, LTrace);
  LReverse := GenerateWithStopping(AReader, 'A', nil, LOptions, LReversed, LReverseTrace);
  Check((LFixed.Output = 'X') and (LReply.Output = 'XY') and
    (LReverse.Output = LReply.Output), 'Variant trust failed to change the WFC ending');
  Check((LTrace.Steps[0].Votes[0].Trust < LTrace.Steps[0].Votes[1].Trust) and
    (LTrace.Steps[0].Votes[1].Trust = LReverseTrace.Steps[0].Votes[0].Trust) and
    (LTrace.Steps[0].Votes[0].Confidence = LTrace.Steps[0].Votes[1].Confidence),
    'Configuration trust was confused with current confidence');
  WriteLn('TRUST-VARIANTS fixed=', LFixed.Output, ' learned=', LReply.Output,
    ' stop=', LTrace.Steps[0].Votes[0].Trust:0:6,
    ' continue=', LTrace.Steps[0].Votes[1].Trust:0:6);
end;

procedure CheckSourceBacktest;
var
  LFit: array[0..31] of TLearningSource;
  LCalibration: array[0..63] of TLearningSource;
  LReader: TMemoryModelReader;
  LFeed: TTrustFeedOptions;
  LLimits: TLearningLimits;
  LOptions: TGenerationOptions;
  LTraining: TTrustTrainingResult;
  LPolicy: TStopPolicy;
  LIndex: Integer;
  LTrace: TStopTrace;
  LShort: TReplyGraph;
  LLong: TReplyGraph;

  procedure FillSource(out ASource: TLearningSource; const AName: String;
    const ABytes: RawByteString);
  begin
    ASource := Default(TLearningSource);
    ASource.ContentId := AName;
    ASource.Selected := True;
    ASource.Stream := TMemoryStream.Create;
    ASource.Stream.WriteBuffer(ABytes[1], Length(ABytes));
    ASource.Stream.Position := 0;
  end;

begin
  LPolicy := Pair(False);
  LFeed := DefaultTrustFeedOptions;
  LFeed.PromptBytes := 2;
  LFeed.LookaheadBytes := 2;
  LLimits := DefaultLearningLimits;
  LLimits.MaxSpan := 1;
  LOptions := DefaultGenerationOptions;
  try
    { Fit both possible continuations equally. A disjoint stream of examples
      carries the regional preference, and only the feeder can see its end. }
    for LIndex := 0 to 7 do
    begin
      FillSource(LFit[4 * LIndex], 'fit-A-' + IntToStr(LIndex), 'AX');
      FillSource(LFit[4 * LIndex + 1], 'fit-A2-' + IntToStr(LIndex), 'AXY');
      FillSource(LFit[4 * LIndex + 2], 'fit-B-' + IntToStr(LIndex), 'BX');
      FillSource(LFit[4 * LIndex + 3], 'fit-B2-' + IntToStr(LIndex), 'BXY');
    end;
    for LIndex := 0 to 31 do
    begin
      FillSource(LCalibration[2 * LIndex], 'backtest-A-' + IntToStr(LIndex),
        AnsiChar(LIndex) + 'AX');
      FillSource(LCalibration[2 * LIndex + 1], 'backtest-B-' + IntToStr(LIndex),
        AnsiChar(LIndex) + 'BXY');
    end;
    LTraining := LearnModelWithTrust('backtest', 'r1', LFit, LCalibration,
      LLimits, Default(TCloudLearnOptions), LFeed, LOptions, LPolicy);
  finally
    for LIndex := 0 to High(LFit) do
    begin
      LFit[LIndex].Stream.Free;
    end;
    for LIndex := 0 to High(LCalibration) do
    begin
      LCalibration[LIndex].Stream.Free;
    end;
  end;
  Check((LTraining.Feed.Decisions = 64) and (LTraining.Feed.EndLabels = 64),
    'Blind source calibration lost a true boundary');
  LReader := TMemoryModelReader.Create('backtest', 'r1', LTraining.Model);
  try
    LPolicy.Trust := LTraining.Trust;
    LShort := GenerateWithStopping(LReader, #$7F'A', nil, LOptions, LPolicy, LTrace);
    LLong := GenerateWithStopping(LReader, #$7F'B', nil, LOptions, LPolicy, LTrace);
    WriteLn('TRUST-FEEDER observations=', LTraining.Feed.Decisions,
      ' short=', LShort.Output, ' long=', LLong.Output);
    Check((LShort.Output = 'X') and (LLong.Output = 'XY'),
      'Raw source backtest failed to transfer opposite boundaries');
  finally
    LReader.Free;
  end;
end;

var
  LReader: TMemoryModelReader;
begin
  CheckSourceBacktest;
  LReader := TMemoryModelReader.Create('receipts', 'v1', Ambiguous);
  try
    CheckReceipts(LReader);
    CheckVariants(LReader);
  finally
    LReader.Free;
  end;
  WriteLn('PASS blind provider feedback, ownership and configuration identity');
end.
