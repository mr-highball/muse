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
