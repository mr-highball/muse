(*
Copyright (c) 2026 mr-highball
SPDX-License-Identifier: LicenseRef-Muse-NC-1.0
Muse - noncommercial research and use with attribution.
Commercial use requires written permission. See LICENSE and NOTICE.md.
*)
program MuseStopVotes;

{$mode delphi}
{$H+}

uses
  Math,
  SysUtils,
  muse.checks,
  muse.model,
  muse.stop.negspace,
  muse.stop.petri,
  muse.stop.pid,
  muse.stop.vacuum,
  muse.termination;

procedure CheckNegativeSpaceCardinalBoundary;
var
  LChild: IStopState;
  LProvider: IStopProvider;
  LStep: TStopStep;
  LVote: TStopVote;
begin
  LStep := Default(TStopStep);
  LStep.Choice.Source := 1;
  LStep.SourceIslandNegSpace.TotalExposures := High(Cardinal);
  LStep.SourceIslandNegSpace.EofExposures := High(Cardinal);
  LProvider := NegativeSpaceStopProvider;
  LProvider.Evaluate(LStep, nil, LChild, LVote);
  Check((LVote.Directive = sdSoft) and (LVote.StopChance = 1.0) and
    (LVote.Confidence > 0.99) and (not IsNan(LVote.Confidence)),
    'Negative-space cardinal boundary overflowed its soft confidence');
end;

procedure CheckPetriInt64Boundaries;
var
  LChild: IStopState;
  LOblig: TCloudObligation;
  LProvider: IStopProvider;
  LStep: TStopStep;
  LVote: TStopVote;
begin
  LOblig := Default(TCloudObligation);
  LOblig.TargetCloudId := 2;
  LOblig.Flags := CObligFlagInject or CObligFlagValidatedLocal;
  LOblig.MaxDepth := 1;
  LOblig.FulfillSupport := High(Int64) - 1;
  LOblig.UnfulfilledConflict := High(Int64) - 1;
  Check(ObligationIsActiveHard(LOblig, False, 1, 500000),
    'Petri overflow-safe precision rejected an exact half');
  Check(not ObligationIsActiveHard(LOblig, False, 1, 500001),
    'Petri overflow-safe precision promoted below threshold');

  LStep := Default(TStopStep);
  LStep.Choice.Source := 1;
  SetLength(LStep.ActiveClouds, 1);
  LStep.ActiveClouds[0].CloudId := 1;
  LStep.ActiveClouds[0].AcceptSupport := High(Int64) - 1;
  LStep.ActiveClouds[0].CloudCont := High(Int64) - 1;
  LProvider := PetriStopProvider;
  LProvider.Evaluate(LStep, nil, LChild, LVote);
  Check((LVote.Directive = sdSoft) and
    (Abs(LVote.StopChance - 0.5) < 1.0e-12) and
    (not IsNan(LVote.StopChance)),
    'Petri accept probability overflowed its evidence denominator');
end;

procedure CheckPetriMultipleOutputObligations;
var
  LChild: IStopState;
  LIndex: Integer;
  LProvider: IStopProvider;
  LReading: TPetriReading;
  LStep: TStopStep;
  LVote: TStopVote;
begin
  LStep := Default(TStopStep);
  LStep.Choice.Source := 1;
  SetLength(LStep.ActiveClouds, 1);
  LStep.ActiveClouds[0].CloudId := 10;
  LStep.ActiveClouds[0].Cause := ccOutput;
  LStep.ActiveClouds[0].Complete := True;
  SetLength(LStep.ActiveClouds[0].Obligations, 2);
  for LIndex := 0 to 1 do
  begin
    LStep.ActiveClouds[0].Obligations[LIndex].TargetCloudId := 20 + LIndex;
    LStep.ActiveClouds[0].Obligations[LIndex].Flags :=
      CObligFlagInject or CObligFlagValidatedLocal;
    LStep.ActiveClouds[0].Obligations[LIndex].MaxDepth := 1;
    LStep.ActiveClouds[0].Obligations[LIndex].FulfillSupport := 20;
  end;
  LProvider := PetriStopProvider;
  LProvider.Evaluate(LStep, nil, LChild, LVote);
  LReading := PetriReading(LVote);
  Check((LVote.Directive = sdForbidStop) and
    (LReading.OpenObligations = 2) and (LReading.SlotCount = 2),
    'Petri output opener dropped all but its first distinct obligation');
end;

procedure CheckPidArithmeticBoundaries;
var
  LAtoms: TPidAtoms;
  LPid: TPidContingency;
begin
  Check(Log2MicroBits(1) = 0, 'PID log2(1) changed');
  Check(Log2MicroBits(2) = CPidBitScale, 'PID log2(2) changed');
  Check(MulDiv64Unsigned(High(QWord), High(QWord), High(QWord)) =
    High(QWord), 'PID full-width multiply/divide changed');
  LPid := Default(TPidContingency);
  LPid.JointStop := 1;
  LAtoms := ComputePidAtoms(LPid, 1, 0, High(Int64), High(Int64), True);
  Check(LAtoms.ActiveSamples = 0,
    'PID accepted a revision too large for fixed-point accumulation');
end;

procedure CheckVacuumInt64Boundary;
var
  LChild: IStopState;
  LProvider: IStopProvider;
  LStep: TStopStep;
  LVote: TStopVote;
begin
  LStep := Default(TStopStep);
  SetLength(LStep.ActiveClouds, 1);
  LStep.ActiveClouds[0].CloudId := 1;
  LStep.ActiveClouds[0].HasVacuumLink := True;
  LStep.ActiveClouds[0].VacuumSupport := High(Int64) - 1;
  LStep.ActiveClouds[0].VacuumConflict := High(Int64) - 1;
  LProvider := VacuumStopProvider;
  LProvider.Evaluate(LStep, nil, LChild, LVote);
  Check((LVote.Directive = sdSoft) and (LVote.Confidence > 0.99) and
    (not IsNan(LVote.StopChance)) and (not IsInfinite(LVote.StopChance)),
    'Vacuum evidence total overflowed');
end;

begin
  CheckNegativeSpaceCardinalBoundary;
  CheckPetriInt64Boundaries;
  CheckPetriMultipleOutputObligations;
  CheckPidArithmeticBoundaries;
  CheckVacuumInt64Boundary;
  WriteLn('PASS stopping provider arithmetic boundaries');
end.
