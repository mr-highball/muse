(*
Copyright (c) 2026 mr-highball
SPDX-License-Identifier: LicenseRef-Muse-NC-1.0
Muse - noncommercial research and use with attribution.
Commercial use requires written permission. See LICENSE and NOTICE.md.
*)
program MuseBoundaryVotes;

{$mode delphi}
{$H+}

uses
  Math,
  SysUtils,
  muse.bia,
  muse.checks,
  muse.model,
  muse.stop.ensemble,
  muse.stop.kirchhoff,
  muse.stop.negspace,
  muse.stop.petri,
  muse.stop.pid,
  muse.stop.vacuum,
  muse.termination,
  muse.topology;

type
  TBoundaryDirection = (bdContinue, bdStop);

procedure CheckFusedBoundary(const ALabel: String;
  const AProvider: IStopProvider; const ABoundaryStep: TStopStep;
  const ADirection: TBoundaryDirection);
var
  LBoundary: TStopDecision;
  LBoundaryStates: TStopStates;
  LFused: TStopDecision;
  LPolicy: TStopPolicy;
  LTransition: TStopDecision;
  LTransitionStates: TStopStates;
  LTransitionStep: TStopStep;
begin
  LPolicy := Default(TStopPolicy);
  LPolicy.AllowSoftDirectives := True;
  LPolicy.UseLearnedPrior := True;
  LPolicy.SharedBoundaries := True;
  AddStopProvider(LPolicy, AProvider, 1.0);

  LTransitionStep := Default(TStopStep);
  LTransitionStep.Choice.Link.Value := 'x';
  LTransitionStep.Choice.Link.Support := 8;
  LTransitionStep.Choice.StopChance := 0.5;
  EvaluateStopping(LPolicy, LTransitionStep, nil, LTransitionStates,
    LTransition);
  Check((Length(LTransition.Votes) = 1) and
    (LTransition.Votes[0].Confidence = 0),
    ALabel + ' transition did not start from an abstaining provider');
  Check(Abs(LTransition.Effective - 0.5) < 1.0e-12,
    ALabel + ' transition changed the learned prior before its boundary');

  EvaluateStopping(LPolicy, ABoundaryStep, LTransitionStates,
    LBoundaryStates, LBoundary);
  Check((Length(LBoundary.Votes) = 1) and
    (LBoundary.Votes[0].Directive = sdSoft) and
    (LBoundary.Votes[0].Confidence > 0),
    ALabel + ' did not surface valid boundary evidence');
  Check(FuseStopBoundary(LPolicy, LTransition, LBoundary, LFused),
    ALabel + ' boundary vote did not fuse into the transition');
  Check(LFused.Fused and (Length(LFused.Votes) = 1),
    ALabel + ' fusion did not preserve its vote');
  case ADirection of
    bdContinue:
      Check(LFused.Effective < LTransition.Effective,
        ALabel + ' continuation evidence did not lower stop odds');
    bdStop:
      Check(LFused.Effective > LTransition.Effective,
        ALabel + ' stop evidence did not raise stop odds');
  end;
end;

function BoundaryStep: TStopStep;
begin
  Result := Default(TStopStep);
  Result.Choice.Link.Value := '';
  { Synthetic probes have an intentionally unusable placeholder. The fusion
    must use provider votes and the emitted transition's learned prior. }
  Result.Choice.StopChance := 1.0;
end;

procedure CheckVacuumBoundary;
var
  LStep: TStopStep;
begin
  LStep := BoundaryStep;
  SetLength(LStep.ActiveClouds, 1);
  LStep.ActiveClouds[0].CloudId := 11;
  LStep.ActiveClouds[0].HasVacuumLink := True;
  LStep.ActiveClouds[0].VacuumConditioned := True;
  LStep.ActiveClouds[0].VacuumSupport := 9;
  LStep.ActiveClouds[0].VacuumConflict := 1;
  LStep.ActiveClouds[0].VacuumTrials := 10;
  CheckFusedBoundary('Vacuum', VacuumStopProvider, LStep, bdStop);
end;

procedure CheckKirchhoffBoundary;
var
  LStep: TStopStep;
begin
  LStep := BoundaryStep;
  LStep.SourceIslandFlux.InFlux := 10;
  LStep.SourceIslandFlux.OutFlux := 2;
  LStep.SourceIslandFlux.SinkFlux := 8;
  LStep.SourceLoadedSupportSum := 2;
  CheckFusedBoundary('Kirchhoff', KirchhoffStopProvider, LStep, bdStop);
end;

procedure CheckNegativeSpaceBoundary;
var
  LStep: TStopStep;
begin
  LStep := BoundaryStep;
  LStep.SourceIslandNegSpace.TotalExposures := 10;
  LStep.SourceIslandNegSpace.EofExposures := 8;
  CheckFusedBoundary('Negative Space', NegativeSpaceStopProvider, LStep,
    bdStop);
end;

procedure CheckPetriBoundary;
var
  LStep: TStopStep;
begin
  LStep := BoundaryStep;
  SetLength(LStep.ActiveClouds, 1);
  LStep.ActiveClouds[0].CloudId := 12;
  LStep.ActiveClouds[0].AcceptSupport := 3;
  LStep.ActiveClouds[0].CloudCont := 1;
  CheckFusedBoundary('Petri', PetriStopProvider, LStep, bdStop);
end;

procedure CheckPidBoundary;
var
  LStep: TStopStep;
begin
  LStep := BoundaryStep;
  LStep.RevTotalStop := 50;
  LStep.RevTotalCont := 50;
  SetLength(LStep.ActiveClouds, 1);
  LStep.ActiveClouds[0].CloudId := 13;
  LStep.ActiveClouds[0].HasVacuumLink := True;
  LStep.ActiveClouds[0].VacuumPid.JointStop := 8;
  LStep.ActiveClouds[0].VacuumPid.JointCont := 2;
  LStep.ActiveClouds[0].VacuumPid.LocalOnlyStop := 1;
  LStep.ActiveClouds[0].VacuumPid.LocalOnlyCont := 9;
  CheckFusedBoundary('PID', PidStopProvider, LStep, bdStop);
end;

function BiaStep(const ADepth: Integer): TStopStep;
begin
  Result := Default(TStopStep);
  Result.Depth := ADepth;
  Result.AtlasIslands := 256;
  Result.Choice.Link.Value := 'x';
  Result.Choice.Link.Support := 8;
  Result.Choice.StopChance := 0.5;
  SetLength(Result.Topology.Items, 1);
  Result.Topology.Items[0].Kind := tkIsland;
  Result.Topology.Items[0].Id := 77;
  Result.Topology.Items[0].Grounding := 1.0;
  Result.Topology.Items[0].Density := 1.0;
  Result.Topology.Items[0].Reliability := 1.0;
  Result.Topology.Items[0].Proximity := 1.0;
  Result.Topology.IslandCount := 1;
end;

procedure CheckBiaLevels;
var
  LChild: IStopState;
  LDepth: Integer;
  LExhaustedAt: array[0..High(DefaultBiaVariants)] of Integer;
  LIndex: Integer;
  LOptions: TBiaOptions;
  LParent: IStopState;
  LPolicy: TStopPolicy;
  LPressure: array[0..High(DefaultBiaVariants)] of Double;
  LProvider: IStopProvider;
  LShare: Double;
  LVote: TStopVote;
begin
  Check((Length(DefaultBiaLevels) = 5) and
    (Length(DefaultBiaVariants) = 5),
    'Default Bia energy ladder does not contain five levels');
  LPolicy := DefaultStoppingPolicy;
  LShare := 0;
  for LIndex := 0 to High(DefaultBiaVariants) do
  begin
    Check(Pos('bia@', LPolicy.ProviderName(LIndex)) = 1,
      'Default Bia ladder changed provider order at ' + IntToStr(LIndex));
    Check(Abs(LPolicy.ProviderShare(LIndex) - 0.2) < 1.0e-12,
      'Default Bia level does not receive one fifth family mass');
    LShare := LShare + LPolicy.ProviderShare(LIndex);
    if LIndex > 0 then
    begin
      Check(LPolicy.ProviderName(LIndex) <> LPolicy.ProviderName(LIndex - 1),
        'Adjacent Bia levels share a configuration identity');
    end;
  end;
  Check(Abs(LShare - 1.0) < 1.0e-12,
    'Default Bia family mass does not sum to one');

  for LIndex := 0 to High(DefaultBiaVariants) do
  begin
    LOptions := DefaultBiaOptions;
    LOptions.InitialEnergy := DefaultBiaVariants[LIndex].InitialEnergy;
    LOptions.ByteCost := DefaultBiaVariants[LIndex].ByteCost;
    LOptions.RechargeDecay := DefaultBiaVariants[LIndex].RechargeDecay;
    LProvider := BiaProvider(LOptions);
    LParent := nil;
    LExhaustedAt[LIndex] := -1;
    for LDepth := 0 to 55 do
    begin
      LProvider.Evaluate(BiaStep(LDepth), LParent, LChild, LVote);
      if LDepth = 0 then
      begin
        LPressure[LIndex] := LVote.StopChance;
      end;
      LParent := LChild;
      if LVote.Exhausted then
      begin
        LExhaustedAt[LIndex] := LDepth + 1;
        Break;
      end;
    end;
    Check(LExhaustedAt[LIndex] >= 0,
      'Bia level did not exhaust within 56 repeated bytes: ' +
      DefaultBiaLevels[LIndex]);
    if LIndex > 0 then
    begin
      Check(LExhaustedAt[LIndex] > LExhaustedAt[LIndex - 1],
        'Bia energy levels do not extend repeated-byte life monotonically');
      Check(LPressure[LIndex] < LPressure[LIndex - 1],
        'Bia energy levels do not lower initial stop pressure monotonically');
    end;
    WriteLn('BIA level=', DefaultBiaLevels[LIndex], ' first_exhaustion_byte=',
      LExhaustedAt[LIndex], ' first_stop_chance=', LPressure[LIndex]:0:6);
  end;
end;

procedure CheckBiaBoundaryDoesNotDoubleCharge;
var
  LBoundary: TStopDecision;
  LBoundaryStates: TStopStates;
  LBoundaryStep: TStopStep;
  LFused: TStopDecision;
  LOptions: TBiaOptions;
  LPolicy: TStopPolicy;
  LTransition: TStopDecision;
  LTransitionStates: TStopStates;
  LTransitionStep: TStopStep;
begin
  LPolicy := Default(TStopPolicy);
  LPolicy.AllowSoftDirectives := True;
  LPolicy.SharedBoundaries := True;
  LPolicy.UseLearnedPrior := True;
  LOptions := DefaultBiaOptions;
  LOptions.InitialEnergy := 4.0;
  AddStopProvider(LPolicy, BiaProvider(LOptions), 1.0);
  AddStopProvider(LPolicy, VacuumStopProvider, 1.0);

  LTransitionStep := BiaStep(0);
  EvaluateStopping(LPolicy, LTransitionStep, nil, LTransitionStates,
    LTransition);
  LBoundaryStep := BiaStep(1);
  LBoundaryStep.Choice.Link.Value := '';
  LBoundaryStep.Choice.Link.Support := 0;
  LBoundaryStep.Choice.StopChance := 1.0;
  SetLength(LBoundaryStep.ActiveClouds, 1);
  LBoundaryStep.ActiveClouds[0].CloudId := 21;
  LBoundaryStep.ActiveClouds[0].HasVacuumLink := True;
  LBoundaryStep.ActiveClouds[0].VacuumConditioned := True;
  LBoundaryStep.ActiveClouds[0].VacuumSupport := 9;
  LBoundaryStep.ActiveClouds[0].VacuumConflict := 1;
  LBoundaryStep.ActiveClouds[0].VacuumTrials := 10;
  EvaluateStopping(LPolicy, LBoundaryStep, LTransitionStates,
    LBoundaryStates, LBoundary);

  Check(Abs(BiaReading(LBoundary.Votes[0]).EnergyBefore -
    BiaReading(LTransition.Votes[0]).EnergyAfter) < 1.0e-12,
    'Boundary Bia state did not start after the emitted byte');
  Check((BiaReading(LTransition.Votes[0]).Cost = 1.0) and
    (BiaReading(LBoundary.Votes[0]).Cost = 0.0),
    'Boundary probe charged Bia for a nonexistent byte');
  Check(FuseStopBoundary(LPolicy, LTransition, LBoundary, LFused),
    'Vacuum boundary did not fuse beside Bia');
  Check(BiaReading(LFused.Votes[0]).Cost = 1.0,
    'Fusion replaced Bia post-byte evidence with its zero-cost probe');
  Check(Abs(BiaReading(LFused.Votes[0]).EnergyAfter -
    BiaReading(LTransition.Votes[0]).EnergyAfter) < 1.0e-12,
    'Fusion double-charged Bia energy');
end;

begin
  CheckVacuumBoundary;
  CheckKirchhoffBoundary;
  CheckNegativeSpaceBoundary;
  CheckPetriBoundary;
  CheckPidBoundary;
  CheckBiaLevels;
  CheckBiaBoundaryDoesNotDoubleCharge;
  WriteLn('PASS real boundary providers contribute to shared stop odds');
end.
