(*
Copyright (c) 2026 mr-highball
SPDX-License-Identifier: LicenseRef-Muse-NC-1.0
Muse - noncommercial research and use with attribution.
Commercial use requires written permission. See LICENSE and NOTICE.md.
*)
program MuseStopProviders;

{ Contract and causal-intervention tests only. Corpus quality comparisons and
  provider tuning belong to muse.stoptrial, not this pass/fail program. }

{$mode delphi}
{$H+}

uses
  {$IFDEF UNIX}
  cthreads,
  {$ENDIF}
  SysUtils,
  muse.bia,
  muse.checks,
  muse.generation,
  muse.lookup,
  muse.model,
  muse.termination;

type
  TProbeState = class(TInterfacedObject, IStopState)
  public
    Depth: Integer;
  end;

  TProbeProvider = class(TInterfacedObject, IStopProvider)
  private
    FName: String;
    FStopAt: Integer;
    FStopChance: Double;
    FCalls: Integer;
    FEmptyCalls: Integer;
  public
    constructor Create(const AName: String; const AStopAt: Integer;
      const AStopChance: Double);
    function Name: String;
    function NeedsTopology: Boolean;
    procedure Evaluate(const AStep: TStopStep; const AParent: IStopState;
      out AChild: IStopState; out AVote: TStopVote);
    property Calls: Integer read FCalls;
    property EmptyCalls: Integer read FEmptyCalls;
  end;

  TInvalidProvider = class(TInterfacedObject, IStopProvider)
  public
    function Name: String;
    function NeedsTopology: Boolean;
    procedure Evaluate(const AStep: TStopStep; const AParent: IStopState;
      out AChild: IStopState; out AVote: TStopVote);
  end;

constructor TProbeProvider.Create(const AName: String; const AStopAt: Integer;
  const AStopChance: Double);
begin
  inherited Create;
  FName := AName;
  FStopAt := AStopAt;
  FStopChance := AStopChance;
end;

function TProbeProvider.Name: String;
begin
  Result := FName;
end;

function TProbeProvider.NeedsTopology: Boolean;
begin
  Result := False;
end;

procedure TProbeProvider.Evaluate(const AStep: TStopStep;
  const AParent: IStopState; out AChild: IStopState; out AVote: TStopVote);
var
  LState: TProbeState;
begin
  AVote := Default(TStopVote);
  Inc(FCalls);
  if AStep.Choice.Link.Value = '' then
  begin
    Inc(FEmptyCalls);
  end;
  LState := TProbeState.Create;
  LState.Depth := AStep.Depth;
  if AParent <> nil then
  begin
    Check(AStep.Depth > 0,
      FName + ' received parent state at the root');
  end;
  AChild := LState;
  if AStep.Depth >= FStopAt then
  begin
    AVote.Confidence := 1;
    AVote.StopChance := FStopChance;
  end;
end;

function TInvalidProvider.Name: String;
begin
  Result := 'invalid';
end;

function TInvalidProvider.NeedsTopology: Boolean;
begin
  Result := False;
end;

procedure TInvalidProvider.Evaluate(const AStep: TStopStep;
  const AParent: IStopState; out AChild: IStopState; out AVote: TStopVote);
begin
  AChild := nil;
  AVote := Default(TStopVote);
  AVote.Confidence := 2;
end;

procedure AddLink(var AIsland: TMuseIsland; const ATarget: Cardinal;
  const AValue: RawByteString; const ASupport, AStops: Int64);
var
  LLink: TIslandLink;
begin
  LLink := Default(TIslandLink);
  LLink.Target := ATarget;
  LLink.Cue := AIsland.Spans[0];
  LLink.Value := AValue;
  LLink.Support := ASupport;
  LLink.Stops := AStops;
  SetLength(AIsland.Links, Length(AIsland.Links) + 1);
  AIsland.Links[High(AIsland.Links)] := LLink;
end;

function ChainModel: TMuseIslands;
begin
  Result := nil;
  SetLength(Result, 5);
  Result[0].Id := 1;
  Result[0].Spans := ['A'];
  Result[1].Id := 2;
  Result[1].Spans := ['B'];
  Result[2].Id := 3;
  Result[2].Spans := ['C'];
  Result[3].Id := 4;
  Result[3].Spans := ['D'];
  Result[4].Id := 5;
  Result[4].Spans := [''];
  AddLink(Result[0], 2, 'B', 16, 0);
  AddLink(Result[1], 3, 'C', 16, 0);
  AddLink(Result[2], 4, 'D', 16, 16);
end;

function BinaryModel: TMuseIslands;
begin
  Result := nil;
  SetLength(Result, 4);
  Result[0].Id := 1;
  Result[0].Spans := [#$00];
  Result[1].Id := 2;
  Result[1].Spans := [#$FF];
  Result[2].Id := 3;
  Result[2].Spans := [#$80];
  Result[3].Id := 4;
  Result[3].Spans := [#$01];
  AddLink(Result[0], 2, #$FF, 8, 0);
  AddLink(Result[1], 3, #$80, 8, 0);
  AddLink(Result[2], 4, #$01, 8, 8);
end;

function EmptyModel: TMuseIslands;
begin
  Result := nil;
  SetLength(Result, 2);
  Result[0].Id := 1;
  Result[0].Spans := ['Z'];
  Result[1].Id := 2;
  Result[1].Spans := [''];
  AddLink(Result[0], 1, '', 8, 8);
end;

function WithInactiveIslands(const AModel: TMuseIslands;
  const ACount: Integer): TMuseIslands;
var
  LIndex: Integer;
  LOffset: Integer;
begin
  Result := Copy(AModel);
  LOffset := Length(Result);
  SetLength(Result, LOffset + ACount);
  for LIndex := 0 to ACount - 1 do
  begin
    Result[LOffset + LIndex].Id := Cardinal(1000 + LIndex);
    Result[LOffset + LIndex].Spans := [RawByteString('inactive-' +
      IntToStr(LIndex))];
  end;
end;

function EmptyPolicy: TStopPolicy;
begin
  Result := Default(TStopPolicy);
end;

procedure CheckParityAndOutcomes;
var
  LBase: TReplyGraph;
  LEmpty: TReplyGraph;
  LNoEvidence: TReplyGraph;
  LOptions: TGenerationOptions;
  LPolicy: TStopPolicy;
  LReader: TMemoryModelReader;
  LTrace: TStopTrace;
begin
  LReader := TMemoryModelReader.Create('stop-chain', 'v1', ChainModel, 8);
  try
    LOptions := BaselineGenerationOptions;
    LBase := Generate(LReader, 'A', nil, LOptions);
    LPolicy := EmptyPolicy;
    LEmpty := GenerateWithStopping(LReader, 'A', nil, LOptions, LPolicy,
      LTrace);
    Check(LEmpty.Output = LBase.Output,
      'Provider-off policy changed selected bytes');
    Check((LEmpty.Reason = LBase.Reason) and
      (LEmpty.Diagnostics.Budget = LBase.Diagnostics.Budget),
      'Provider-off policy changed outcome diagnostics');
    Check((LTrace.Proposals = 0) and (LTrace.TopologyPasses = 0),
      'Provider-off trace performed topology work');

    LPolicy := EmptyPolicy;
    AddStopProvider(LPolicy, LearnedStopProvider);
    LEmpty := GenerateWithStopping(LReader, 'A', nil, LOptions, LPolicy,
      LTrace);
    Check((LEmpty.Output = LBase.Output) and (LEmpty.Reason = LBase.Reason),
      'Learned provider did not preserve learned-only behavior');

    LNoEvidence := GenerateWithStopping(LReader, '?', nil, LOptions,
      LPolicy, LTrace);
    Check(not LNoEvidence.HasCandidate and
      (LNoEvidence.Reason = grNoEvidence) and (Length(LTrace.Steps) = 0),
      'Provider fabricated a candidate from no evidence');
  finally
    LReader.Free;
  end;

  LReader := TMemoryModelReader.Create('stop-empty', 'v1', EmptyModel, 8);
  try
    LEmpty := GenerateWithStopping(LReader, 'Z', nil,
      BaselineGenerationOptions, LPolicy, LTrace);
    Check(LEmpty.HasCandidate and (LEmpty.Output = '') and
      (LEmpty.Reason = grComplete),
      'Explicit empty answer was confused with no candidate');
  finally
    LReader.Free;
  end;
end;

procedure CheckCausalIntervention;
var
  LBase: TReplyGraph;
  LExplored: TReplyGraph;
  LOptions: TGenerationOptions;
  LPolicy: TStopPolicy;
  LProbe: TProbeProvider;
  LReader: TMemoryModelReader;
  LTrace: TStopTrace;
begin
  LReader := TMemoryModelReader.Create('stop-intervention', 'v1',
    ChainModel, 8);
  try
    LOptions := BaselineGenerationOptions;
    LBase := Generate(LReader, 'A', nil, LOptions);
    Check(LBase.Output = 'BCD', 'Frozen control chain changed');

    LPolicy := EmptyPolicy;
    LPolicy.Mode := smExplore;
    LProbe := TProbeProvider.Create('early', 0, 1);
    AddStopProvider(LPolicy, LProbe, 32);
    Check(not LPolicy.IsBoundaryProvider(0),
      'Ordinary custom provider acquired boundary semantics');
    Check(not LPolicy.IsPrefixFluxProvider(0),
      'Ordinary custom provider acquired prefix-flux semantics');
    LExplored := GenerateWithStopping(LReader, 'A', nil, LOptions, LPolicy,
      LTrace);
    Check((LProbe.Calls > 0) and (LProbe.EmptyCalls = 0),
      'Ordinary custom provider evaluated an artificial empty boundary');
    Check(LExplored.Output = 'B',
      'Exploratory stop provider did not cause an early boundary');
    Check((Length(LTrace.Steps) = 1) and LTrace.Steps[0].Exploratory and
      LTrace.Steps[0].Terminal,
      'Exploratory boundary was not disclosed in the trace');

    LPolicy.Mode := smSupported;
    LExplored := GenerateWithStopping(LReader, 'A', nil, LOptions, LPolicy,
      LTrace);
    Check(LExplored.Output = LBase.Output,
      'Supported mode opened an unobserved stop boundary');

    LOptions.MaxBytes := 2;
    LPolicy.Mode := smExplore;
    LExplored := GenerateWithStopping(LReader, 'A', nil, LOptions, LPolicy,
      LTrace);
    Check(Length(LExplored.Output) <= 2,
      'Stopping provider bypassed the byte limit');
    LOptions := BaselineGenerationOptions;
    LOptions.MaxRounds := 1;
    LExplored := GenerateWithStopping(LReader, 'A', nil, LOptions, LPolicy,
      LTrace);
    Check(Length(LExplored.Output) <= 1,
      'Stopping provider bypassed the round limit');
  finally
    LReader.Free;
  end;
end;

procedure CheckBlendAndBranches;
var
  LPolicy: TStopPolicy;
  LReader: TMemoryModelReader;
  LReplyA: TReplyGraph;
  LReplyB: TReplyGraph;
  LTraceA: TStopTrace;
  LTraceB: TStopTrace;
begin
  LPolicy := EmptyPolicy;
  LPolicy.Mode := smExplore;
  AddStopProvider(LPolicy, TProbeProvider.Create('stop', 0, 1), 1);
  AddStopProvider(LPolicy, TProbeProvider.Create('continue', 0, 0), 1);
  LReader := TMemoryModelReader.Create('stop-blend', 'v1', ChainModel, 8);
  try
    LReplyA := GenerateWithStopping(LReader, 'A', nil,
      BaselineGenerationOptions, LPolicy, LTraceA);
    LReplyB := GenerateWithStopping(LReader, 'A', nil,
      BaselineGenerationOptions, LPolicy, LTraceB);
    Check((Length(LTraceA.Steps) > 0) and
      (Length(LTraceA.Steps[0].Votes) = 2),
      'Blend did not preserve both provider votes');
    Check((LTraceA.Steps[0].Votes[0].StopChance = 1) and
      (LTraceA.Steps[0].Votes[1].StopChance = 0),
      'Blend trace lost the competing votes');
    Check(Abs(LTraceA.Steps[0].Effective - 0.5) < 1.0e-12,
      'Equal-weight provider blend did not preserve its ratio');
    Check((LReplyA.Output = LReplyB.Output) and
      (LTraceA.Steps[0].Effective = LTraceB.Steps[0].Effective),
      'Reusable policy leaked branch-local provider state');
  finally
    LReader.Free;
  end;
end;

procedure CheckCloudProvider;
var
  LChildren: TStopStates;
  LDecision: TStopDecision;
  LPolicy: TStopPolicy;
  LStep: TStopStep;
  LRejected: Boolean;
begin
  LPolicy := EmptyPolicy;
  AddStopProvider(LPolicy, CloudStopProvider);
  LStep := Default(TStopStep);
  LStep.Choice.Link.Value := 'x';
  LStep.Choice.StopChance := 0.75;
  LStep.Signal.Matched := True;
  LStep.Signal.IsSequence := True;
  LStep.Signal.SequenceLength := 4;
  LStep.Signal.NextStepPos := 2;
  EvaluateStopping(LPolicy, LStep, nil, LChildren, LDecision);
  Check((Length(LDecision.Votes) = 1) and
    (Abs(LDecision.Votes[0].Confidence - 0.5) < 1.0e-12) and
    (LDecision.Votes[0].StopChance = 0),
    'Cloud provider did not vote for an unfinished sequence');
  LStep.Signal.NextStepPos := 0;
  EvaluateStopping(LPolicy, LStep, nil, LChildren, LDecision);
  Check((LDecision.Votes[0].Confidence = 0) and
    (LDecision.Effective = LDecision.Learned),
    'Cloud provider voted after sequence completion');

  LPolicy := EmptyPolicy;
  AddStopProvider(LPolicy, TInvalidProvider.Create);
  LRejected := False;
  try
    EvaluateStopping(LPolicy, LStep, nil, LChildren, LDecision);
  except
    on EArgumentException do
    begin
      LRejected := True;
    end;
  end;
  Check(LRejected, 'Invalid provider probability was accepted');
end;

procedure CheckRechargeIntervention;
var
  LIslands: TMuseIslands;
  LReader: TMemoryModelReader;
  LOptions: TGenerationOptions;
  LPower: TBiaOptions;
  LPolicy: TStopPolicy;
  LReply: TReplyGraph;
  LTrace: TStopTrace;
  LReads: Integer;
begin
  { The prompt opens A and B. Only feeding back B can activate C at
    depth one. Both stopping at C and continuing to D have learned support. }
  LIslands := ChainModel;
  LIslands[0].Links[0].Stops := 1;
  LIslands[1].Links[0].Stops := 1;
  LReader := TMemoryModelReader.Create('stop-activation', 'v1', LIslands, 1);
  try
    LOptions := BaselineGenerationOptions;
    LOptions.Lookup.Depth := 1;
    LPower := DefaultBiaOptions;
    LPower.InitialEnergy := 0;
    LPower.ByteCost := 0.95;
    LPower.PressureStopScale := 0;
    LPower.Adaptive := False;
    LPolicy := EmptyPolicy;
    LPolicy.CaptureTopology := True;
    AddStopProvider(LPolicy, BiaProvider(LPower));
    LReply := GenerateWithStopping(LReader, 'A', nil, LOptions, LPolicy, LTrace);
    Check((LReply.Output = 'BCD') and (Length(LTrace.Steps) = 3),
      'An input-grounded recharge did not sustain the full path');
    Check((LTrace.Steps[0].Topology.IslandCount = 2) and
      (LTrace.Steps[1].Topology.IslandCount = 3) and
      (BiaReading(LTrace.Steps[1].Votes[0]).NewIslands = 1) and
      (BiaReading(LTrace.Steps[1].Votes[0]).Recharge > 0) and
      (BiaReading(LTrace.Steps[1].Votes[0]).Decay < 1) and
      not LTrace.Steps[1].Exhausted, 'Missing feedback activation trace');
    Check((LTrace.Proposals = 3) and (LTrace.TopologyPasses = 3),
      'Stop and continue twins charged separate steps');
    LReads := LReply.Reads;
    WriteLn('POWER path=', LReply.Output, ' root=', BiaReading(LTrace.Steps[0].Votes[0]).Recharge:0:4,
      ' feedback=', BiaReading(LTrace.Steps[1].Votes[0]).Recharge:0:4);

    LPolicy := EmptyPolicy;
    LPower.RechargeDecay := 0;
    AddStopProvider(LPolicy, BiaProvider(LPower));
    LReply := GenerateWithStopping(LReader, 'A', nil, LOptions, LPolicy, LTrace);
    Check((LReply.Output = 'BC') and (LReply.Reason = grComplete) and
      (Length(LTrace.Steps) = 2) and LTrace.Steps[1].Exhausted and
      (BiaReading(LTrace.Steps[1].Votes[0]).Recharge = 0) and
      (Length(LTrace.Steps[0].Topology.Items) = 0) and (LReply.Reads <= LReads),
      'Removing recharge did not isolate the earlier supported boundary');
    WriteLn('POWER path=', LReply.Output, ' feedback=disabled');
  finally
    LReader.Free;
  end;
end;

procedure CheckAdaptiveAtlasPower;
var
  LAdaptiveLarge: TBiaReading;
  LAdaptiveSmall: TBiaReading;
  LFixedLarge: TBiaReading;
  LFixedSmall: TBiaReading;
  LOptions: TGenerationOptions;
  LPolicy: TStopPolicy;
  LPower: TBiaOptions;
  LReaderLarge: TMemoryModelReader;
  LReaderSmall: TMemoryModelReader;
  LReplyLarge: TReplyGraph;
  LReplySmall: TReplyGraph;
  LTraceLarge: TStopTrace;
  LTraceSmall: TStopTrace;

  procedure RunPair(const AAdaptive: Boolean; out ASmall, ALarge: TBiaReading);
  begin
    LPower.Adaptive := AAdaptive;
    LPolicy := EmptyPolicy;
    LPolicy.CaptureTopology := True;
    AddStopProvider(LPolicy, BiaProvider(LPower));
    LReplySmall := GenerateWithStopping(LReaderSmall, 'A', nil, LOptions,
      LPolicy, LTraceSmall);
    LReplyLarge := GenerateWithStopping(LReaderLarge, 'A', nil, LOptions,
      LPolicy, LTraceLarge);
    Check((Length(LTraceSmall.Steps) > 0) and
      (Length(LTraceLarge.Steps) > 0),
      'Adaptive atlas comparison returned no selected step');
    Check((LTraceSmall.Steps[0].Topology.IslandCount =
      LTraceLarge.Steps[0].Topology.IslandCount) and
      (LTraceSmall.Steps[0].Topology.CloudCount =
      LTraceLarge.Steps[0].Topology.CloudCount),
      'Inactive atlas additions changed active topology evidence');
    Check((LReplySmall.Output = LReplyLarge.Output) and
      (LReplySmall.Reason = LReplyLarge.Reason),
      'Atlas size changed the strict learned boundary');
    ASmall := BiaReading(LTraceSmall.Steps[0].Votes[0]);
    ALarge := BiaReading(LTraceLarge.Steps[0].Votes[0]);
  end;

begin
  LReaderSmall := TMemoryModelReader.Create('adaptive-small', 'v1',
    ChainModel, 1);
  LReaderLarge := TMemoryModelReader.Create('adaptive-large', 'v1',
    WithInactiveIslands(ChainModel, 1000), 1);
  try
    LOptions := BaselineGenerationOptions;
    LOptions.Lookup.Depth := 1;
    LPower := DefaultBiaOptions;
    LPower.InitialEnergy := 0;
    RunPair(True, LAdaptiveSmall, LAdaptiveLarge);
    Check((LAdaptiveSmall.IslandScale > LAdaptiveLarge.IslandScale) and
      (LAdaptiveSmall.Recharge > LAdaptiveLarge.Recharge),
      'Adaptive power ignored inactive atlas population');

    RunPair(False, LFixedSmall, LFixedLarge);
    Check((Abs(LFixedSmall.IslandScale - LFixedLarge.IslandScale) < 1.0e-12) and
      (Abs(LFixedSmall.CloudScale - LFixedLarge.CloudScale) < 1.0e-12) and
      (Abs(LFixedSmall.Recharge - LFixedLarge.Recharge) < 1.0e-12),
      'Fixed power changed with inactive atlas population');
    Check(LFixedSmall.IslandScale = 1,
      'Fixed power did not retain the original island scale');
  finally
    LReaderLarge.Free;
    LReaderSmall.Free;
  end;
end;

procedure CheckBinaryAndBia;
var
  LBase: TReplyGraph;
  LPolicy: TStopPolicy;
  LReader: TMemoryModelReader;
  LReply: TReplyGraph;
  LTrace: TStopTrace;
begin
  LReader := TMemoryModelReader.Create('stop-binary', 'v1', BinaryModel, 8);
  try
    LBase := Generate(LReader, #$00, nil, BaselineGenerationOptions);
    LPolicy := EmptyPolicy;
    AddStopProvider(LPolicy, BiaProvider);
    Check(LPolicy.IsPrefixFluxProvider(0) and
      not LPolicy.IsBoundaryProvider(0),
      'Bia provider capabilities were not registered explicitly');
    LReply := GenerateWithStopping(LReader, #$00, nil,
      BaselineGenerationOptions, LPolicy, LTrace);
    Check(LReply.HasCandidate and (Length(LReply.Output) > 0),
      'Bia lost an opaque-byte candidate');
    Check((Length(LTrace.Steps) = Length(LReply.Nodes)) and
      (LTrace.TopologyPasses > 0),
      'Bia trace did not cover the selected opaque-byte path');
    Check((Length(LTrace.Steps[0].Votes) = 1) and
      (BiaReading(LTrace.Steps[0].Votes[0]).EnergyAfter >= 0),
      'Bia energy diagnostics are absent or invalid');
    Check((Length(LTrace.Steps) = 3) and
      (BiaReading(LTrace.Steps[1].Votes[0]).NewIslands = 0) and
      (BiaReading(LTrace.Steps[2].Votes[0]).NewIslands = 0),
      'Bia recharged from already credited islands');
    Check((LBase.Output = #$FF#$80#$01) and
      (Copy(LReply.Output, 1, 1) = #$FF),
      'Binary stopping changed the first learned byte');
  finally
    LReader.Free;
  end;
end;

begin
  CheckParityAndOutcomes;
  CheckCausalIntervention;
  CheckBlendAndBranches;
  CheckCloudProvider;
  CheckRechargeIntervention;
  CheckAdaptiveAtlasPower;
  CheckBinaryAndBia;
  WriteLn('PASS stop-provider integration and causal controls');
end.
