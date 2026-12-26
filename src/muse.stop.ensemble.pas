(*
Copyright (c) 2026 mr-highball
SPDX-License-Identifier: LicenseRef-Muse-NC-1.0
Muse - noncommercial research and use with attribution.
Commercial use requires written permission. See LICENSE and NOTICE.md.
*)
unit muse.stop.ensemble;

{$mode delphi}
{$H+}

interface

uses
  muse.termination;

type
  TDefaultBiaVariant = record
    InitialEnergy: Double;
    ByteCost: Double;
    RechargeDecay: Double;
    Weight: Double;
  end;

const
  DefaultBiaLevels: array[0..4] of String = (
    'low', 'medium-low', 'medium', 'medium-high', 'high'
  );
  DefaultBiaVariants: array[0..4] of TDefaultBiaVariant = (
    (InitialEnergy: 0.5; ByteCost: 1.0; RechargeDecay: 0.20; Weight: 0.2),
    (InitialEnergy: 1.5; ByteCost: 1.0; RechargeDecay: 0.70; Weight: 0.2),
    (InitialEnergy: 4.0; ByteCost: 1.0; RechargeDecay: 0.82; Weight: 0.2),
    (InitialEnergy: 12.0; ByteCost: 1.0; RechargeDecay: 0.92; Weight: 0.2),
    (InitialEnergy: 48.0; ByteCost: 1.0; RechargeDecay: 0.98; Weight: 0.2)
  );

function DefaultStoppingPolicy: TStopPolicy;
procedure AddAllWinnerProviders(var APolicy: TStopPolicy;
  const AWeight: Double = 1.0);
procedure AddWinnerProvidersWithWeights(var APolicy: TStopPolicy;
  const AVacuumWeight, AKirchhoffWeight, APidWeight, ANegSpaceWeight,
  APetriWeight: Double);
procedure AddEqualStoppingEnsemble(var APolicy: TStopPolicy;
  const AIncludeLearned: Boolean = False; const AWeight: Double = 1.0;
  const ABiaKirchhoff: Boolean = False);

implementation

uses
  Math,
  SysUtils,
  muse.bia,
  muse.stop.kirchhoff,
  muse.stop.negspace,
  muse.stop.petri,
  muse.stop.pid,
  muse.stop.vacuum;

function DefaultStoppingPolicy: TStopPolicy;
var
  LBia: TBiaOptions;
  LVariant: TDefaultBiaVariant;
begin
  { Keep the calibrated membership stable when another provider unit is
    linked. All instances draw from a single unit of Bia family weight. }
  Result := Default(TStopPolicy);
  Result.AllowSoftDirectives := True;
  Result.SharedBoundaries := True;
  Result.SoftByteSuppression := True;
  Result.MaxSoftBoundaryProbes := 8;
  Result.UseLearnedPrior := True;
  LBia := DefaultBiaOptions;
  for LVariant in DefaultBiaVariants do
  begin
    LBia.InitialEnergy := LVariant.InitialEnergy;
    LBia.ByteCost := LVariant.ByteCost;
    LBia.RechargeDecay := LVariant.RechargeDecay;
    AddStopProvider(Result, BiaProvider(LBia), LVariant.Weight);
  end;
  AddAllWinnerProviders(Result);
end;

procedure CheckNonNegativeWeight(const AWeight: Double; const AName: String);
begin
  if IsNan(AWeight) or IsInfinite(AWeight) or (AWeight < 0) then
  begin
    raise EArgumentException.Create('Invalid ' + AName + ' provider weight');
  end;
end;

procedure AddAllWinnerProviders(var APolicy: TStopPolicy;
  const AWeight: Double);
begin
  AddStopProvider(APolicy, VacuumStopProvider, AWeight);
  AddStopProvider(APolicy, KirchhoffStopProvider, AWeight);
  AddStopProvider(APolicy, PidStopProvider, AWeight);
  AddStopProvider(APolicy, NegativeSpaceStopProvider, AWeight);
  AddStopProvider(APolicy, PetriStopProvider, AWeight);
end;

procedure AddWinnerProvidersWithWeights(var APolicy: TStopPolicy;
  const AVacuumWeight, AKirchhoffWeight, APidWeight, ANegSpaceWeight,
  APetriWeight: Double);
begin
  CheckNonNegativeWeight(AVacuumWeight, 'vacuum');
  CheckNonNegativeWeight(AKirchhoffWeight, 'kirchhoff');
  CheckNonNegativeWeight(APidWeight, 'pid');
  CheckNonNegativeWeight(ANegSpaceWeight, 'negspace');
  CheckNonNegativeWeight(APetriWeight, 'petri');
  if AVacuumWeight > 0 then
  begin
    AddStopProvider(APolicy, VacuumStopProvider, AVacuumWeight);
  end;
  if AKirchhoffWeight > 0 then
  begin
    AddStopProvider(APolicy, KirchhoffStopProvider, AKirchhoffWeight);
  end;
  if APidWeight > 0 then
  begin
    AddStopProvider(APolicy, PidStopProvider, APidWeight);
  end;
  if ANegSpaceWeight > 0 then
  begin
    AddStopProvider(APolicy, NegativeSpaceStopProvider, ANegSpaceWeight);
  end;
  if APetriWeight > 0 then
  begin
    AddStopProvider(APolicy, PetriStopProvider, APetriWeight);
  end;
end;

procedure AddEqualStoppingEnsemble(var APolicy: TStopPolicy;
  const AIncludeLearned: Boolean; const AWeight: Double;
  const ABiaKirchhoff: Boolean);
var
  LBia: TBiaOptions;
begin
  if AIncludeLearned then
  begin
    AddStopProvider(APolicy, LearnedStopProvider, AWeight);
  end;
  LBia := DefaultBiaOptions;
  LBia.UseKirchhoffObservability := ABiaKirchhoff;
  AddStopProvider(APolicy, BiaProvider(LBia), AWeight);
  AddAllWinnerProviders(APolicy, AWeight);
end;

end.
