(*
Copyright (c) 2026 mr-highball
SPDX-License-Identifier: LicenseRef-Muse-NC-1.0
Muse - noncommercial research and use with attribution.
Commercial use requires written permission. See LICENSE and NOTICE.md.
*)
program MuseBiaPower;

{$mode delphi}
{$H+}

uses
  Math,
  SysUtils,
  muse.bia,
  muse.checks,
  muse.evaluation,
  muse.model,
  muse.termination,
  muse.topology;

function Item(const AKind: TTopologyKind; const AId: Cardinal;
  const AGrounding, ADensity, AReliability, AProximity: Double): TTopologyItem;
begin
  Result := Default(TTopologyItem);
  Result.Kind := AKind;
  Result.Id := AId;
  Result.Grounding := AGrounding;
  Result.Density := ADensity;
  Result.Reliability := AReliability;
  Result.Proximity := AProximity;
end;

function Step(const ADepth: Integer; const AValue: RawByteString;
  const AItems: array of TTopologyItem; const ALimited: Boolean = False): TStopStep;
var
  LIndex: Integer;
begin
  Result := Default(TStopStep);
  Result.Depth := ADepth;
  Result.Choice := Default(TPrediction);
  Result.Choice.Link.Value := AValue;
  Result.Topology := Default(TActiveTopology);
  Result.Topology.Limited := ALimited;
  SetLength(Result.Topology.Items, Length(AItems));
  for LIndex := 0 to High(AItems) do
  begin
    Result.Topology.Items[LIndex] := AItems[LIndex];
    case AItems[LIndex].Kind of
      tkIsland:
        Inc(Result.Topology.IslandCount);
      tkCloud:
        Inc(Result.Topology.CloudCount);
    end;
  end;
end;

procedure Evaluate(const AProvider: IStopProvider; const AStep: TStopStep;
  const AParent: IStopState; out AChild: IStopState; out AVote: TStopVote);
begin
  AProvider.Evaluate(AStep, AParent, AChild, AVote);
end;

procedure CheckNear(const AActual, AExpected: Double; const AMessage: String);
begin
  Check(Abs(AActual - AExpected) < 1.0e-9, AMessage +
    ' actual=' + FloatToStr(AActual) + ' expected=' + FloatToStr(AExpected));
end;

procedure CheckPopulationScaling;
var
  LChild: IStopState;
  LItems: array[0..1] of TTopologyItem;
  LOptions: TBiaOptions;
  LProvider: IStopProvider;
  LReading: TBiaReading;
  LStep: TStopStep;
  LVote: TStopVote;
begin
  LItems[0] := Item(tkIsland, 1, 1, 1, 1, 1);
  LItems[1] := Item(tkCloud, 1, 1, 1, 1, 1);
  LStep := Step(0, #0, LItems);
  LOptions := DefaultBiaOptions;
  LProvider := BiaProvider(LOptions);
  Evaluate(LProvider, LStep, nil, LChild, LVote);
  CheckNear(BiaReading(LVote).Recharge, 3, 'Unknown counts must be neutral');
  LStep.AtlasIslands := 1;
  LStep.AtlasClouds := 256;
  Evaluate(LProvider, LStep, nil, LChild, LVote);
  LReading := BiaReading(LVote);
  CheckNear(LReading.IslandScale, 1.5, 'Small atlas island boost changed');
  CheckNear(LReading.CloudScale, 1, 'Reference cloud population changed');
  CheckNear(LReading.Recharge, 3.5, 'Boost must apply to islands alone');
  LStep.AtlasIslands := 65536;
  Evaluate(LProvider, LStep, nil, LChild, LVote);
  LReading := BiaReading(LVote);
  CheckNear(LReading.IslandScale, 0.5 + 1 / 3, 'Island growth scaling changed');
  CheckNear(LReading.CloudScale, 1, 'Island growth diluted cloud power');
  CheckNear(LReading.Recharge, 2 + LReading.IslandScale, 'Island growth credit');
  LStep.AtlasClouds := High(Cardinal);
  Evaluate(LProvider, LStep, nil, LChild, LVote);
  LReading := BiaReading(LVote);
  Check((LReading.CloudScale > 0.5) and (LReading.CloudScale < LReading.IslandScale),
    'Maximum count should retain finite positive power');
  CheckNear(LReading.Recharge, LReading.IslandScale + 2 * LReading.CloudScale,
    'Cloud scaling must preserve the configured kind weight');
  LOptions.Adaptive := False;
  LProvider := BiaProvider(LOptions);
  Evaluate(LProvider, LStep, nil, LChild, LVote);
  CheckNear(BiaReading(LVote).Recharge, 3, 'Fixed-power control changed');
  LOptions.Adaptive := True;
  LOptions.MaximumRechargePerStep := 2;
  LStep.AtlasClouds := 1;
  LStep.Depth := 1;
  Evaluate(BiaProvider(LOptions), LStep, nil, LChild, LVote);
  CheckNear(BiaReading(LVote).Recharge, 2 * LOptions.RechargeDecay,
    'Small atlas boost must respect both saturation and decay');
end;

procedure Main;
var
  LBranchA: IStopState;
  LBranchB: IStopState;
  LChild: IStopState;
  LEmpty: array of TTopologyItem;
  LFirst: array[0..1] of TTopologyItem;
  LGrounded: array[0..0] of TTopologyItem;
  LNew: array[0..0] of TTopologyItem;
  LPool: array[0..2] of TTopologyItem;
  LOptions: TBiaOptions;
  LProvider: IStopProvider;
  LRoot: IStopState;
  LSiblingVoteA: TStopVote;
  LSiblingVoteB: TStopVote;
  LVote: TStopVote;
  LTotalRecharge: Double;
  LIndex: Integer;
  LRejected: Boolean;
begin
  CheckPopulationScaling;
  LEmpty := nil;
  LOptions := DefaultBiaOptions;
  LOptions.InitialEnergy := 0;
  LProvider := BiaProvider(LOptions);
  Check(LProvider.Name = 'bia', 'Provider name changed');
  Check(LProvider.NeedsTopology, 'Bia must request active topology');

  LFirst[0] := Item(tkIsland, 7, 1, 1, 1, 1);
  LFirst[1] := Item(tkCloud, 9, 1, 0.5, 1, 1);
  Evaluate(LProvider, Step(0, #0, LFirst), nil, LRoot, LVote);
  CheckNear(BiaReading(LVote).Recharge, 2.25, 'Island and cloud density must power the root');
  CheckNear(BiaReading(LVote).Cost, 1.0, 'NUL must cost one byte');
  CheckNear(BiaReading(LVote).EnergyAfter, 1.25, 'Root energy balance changed');
  Check((BiaReading(LVote).NewIslands = 1) and (BiaReading(LVote).NewClouds = 1),
    'Novel topology counts changed');
  Check(not LVote.Exhausted, 'Grounded root exhausted too early');
  Check(LVote.StopChance > 0, 'Live Bia path needs a soft stop lane');

  Evaluate(LProvider, Step(1, #$FF#$FE, LFirst), LRoot, LChild, LVote);
  CheckNear(BiaReading(LVote).Recharge, 0, 'Repeated topology gained energy');
  Check(LVote.Exhausted, 'Repeated topology did not exhaust');
  CheckNear(LVote.StopChance, 1, 'Exhaustion did not vote to stop');

  LNew[0] := Item(tkIsland, 11, 1, 1, 1, 1);
  Evaluate(LProvider, Step(1, #$01, LNew), LRoot, LBranchA, LSiblingVoteA);
  Evaluate(LProvider, Step(1, #$01, LNew), LRoot, LBranchB, LSiblingVoteB);
  CheckNear(BiaReading(LSiblingVoteA).Recharge, BiaReading(LSiblingVoteB).Recharge,
    'Sibling evaluation mutated parent credit');
  CheckNear(BiaReading(LSiblingVoteA).EnergyAfter, BiaReading(LSiblingVoteB).EnergyAfter,
    'Sibling energy depends on evaluation order');
  Evaluate(LProvider, Step(2, #$02, LNew), LBranchA, LChild, LVote);
  CheckNear(BiaReading(LVote).Recharge, 0, 'Branch-local evidence was credited twice');

  LGrounded[0] := Item(tkCloud, 21, 0, 1, 1, 1);
  Evaluate(LProvider, Step(0, #$03, LGrounded), nil, LBranchA, LVote);
  CheckNear(BiaReading(LVote).Recharge, 0, 'Disconnected output powered itself');
  LGrounded[0].Grounding := 1;
  Evaluate(LProvider, Step(1, #$03, LGrounded), LBranchA, LChild, LVote);
  Check(BiaReading(LVote).Recharge > 0, 'New upstream grounding did not add power');

  Evaluate(LProvider, Step(0, #$01, LFirst, True), nil, LChild, LVote);
  CheckNear(LVote.Confidence, LOptions.LimitedConfidence,
    'Limited topology confidence changed');
  Evaluate(LProvider, Step(0, #$01, LEmpty), nil, LChild, LVote);
  CheckNear(LVote.Confidence, 0, 'Absent topology must abstain');

  LOptions := DefaultBiaOptions;
  LOptions.InitialEnergy := 0;
  LOptions.MaximumRechargePerStep := 3;
  LOptions.RechargeDecay := 0.5;
  LProvider := BiaProvider(LOptions);
  LRoot := nil;
  LTotalRecharge := 0;
  for LIndex := 0 to 31 do
  begin
    LNew[0] := Item(tkCloud, Cardinal(100 + LIndex), 1, 1, 1, 1);
    Evaluate(LProvider, Step(LIndex, '', LNew), LRoot, LChild, LVote);
    LTotalRecharge := LTotalRecharge + BiaReading(LVote).Recharge;
    LRoot := LChild;
  end;
  Check(LTotalRecharge <=
    LOptions.MaximumRechargePerStep / (1 - LOptions.RechargeDecay) + 1.0e-9,
    'Decaying recharge exceeded its geometric bound');

  LOptions := DefaultBiaOptions;
  LOptions.MaximumItemsPerStep := 2;
  LOptions.MaximumTrackedItems := 2;
  LProvider := BiaProvider(LOptions);
  LPool[0] := Item(tkIsland, 1, 1, 0.25, 1, 1);
  LPool[1] := Item(tkIsland, 2, 1, 1, 1, 1);
  LPool[2] := Item(tkCloud, 3, 1, 0, 1, 1);
  Evaluate(LProvider, Step(0, '', LPool), nil, LChild, LVote);
  CheckNear(BiaReading(LVote).Recharge, 1.5, 'Bounded pool did not retain strongest evidence');

  LRejected := False;
  LOptions.RechargeDecay := 1;
  try
    LProvider := BiaProvider(LOptions);
  except
    on EArgumentException do
    begin
      LRejected := True;
    end;
  end;
  Check(LRejected, 'Unbounded recharge decay was accepted');

  LRejected := False;
  LOptions := DefaultBiaOptions;
  LOptions.MaximumRechargePerStep := 1.0e100;
  try
    LProvider := BiaProvider(LOptions);
  except
    on EArgumentException do
    begin
      LRejected := True;
    end;
  end;
  Check(LRejected, 'Unreasonably large finite energy was accepted');

  WriteLn('PASS Bia branch-local decaying graph energy');
end;

begin
  Main;
end.
