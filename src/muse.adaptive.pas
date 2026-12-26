(*
Copyright (c) 2026 mr-highball
SPDX-License-Identifier: LicenseRef-Muse-NC-1.0
Muse - noncommercial research and use with attribution.
Commercial use requires written permission. See LICENSE and NOTICE.md.
*)

unit muse.adaptive;

{$mode delphi}
{$H+}

interface

uses
  muse.model,
  muse.generation;

{ The service stores the resolved numeric limits. Callers may lower
  individual ceilings before resolving the prompt against its reader. }
function AdaptiveWorkLimits(const ABase: TGenerationOptions): TGenerationOptions;
function AdaptiveGenerationOptions(const AReader: TMuseReader;
  const APrompt: RawByteString; const ABase: TGenerationOptions;
  const AHistory: TMuseSpans = nil): TGenerationOptions;

implementation

uses
  Math,
  SysUtils,
  muse.bia,
  muse.lookup,
  muse.termination,
  muse.topology,
  muse.internal.collapse;

function AdaptiveWorkLimits(const ABase: TGenerationOptions): TGenerationOptions;
begin
  { Capacity guardrails, never the initial grant. }
  Result := ABase;
  Result.MaxRounds := MaximumPathStates;
  Result.MaxBytes := MaximumPathStates;
  Result.MaxBacktracks := MaximumPathStates;
  Result.Lookup.Probes := MaximumTopologyItems;
  Result.Lookup.Islands := MaximumPathStates;
  Result.Lookup.Links := MaximumTopologyEdges;
  Result.Lookup.Depth := Ceil(Log2(MaximumPathStates));
  Result.CloudLookup.Probes := MaximumTopologyItems;
  Result.CloudLookup.Clouds := MaximumPathStates;
  Result.CloudLookup.Transitions := MaximumTopologyItems;
  Result.CloudLookup.MaxActiveStates := MaximumActiveCloudStates;
end;

function AdaptiveGenerationOptions(const AReader: TMuseReader;
  const APrompt: RawByteString; const ABase: TGenerationOptions;
  const AHistory: TMuseSpans): TGenerationOptions;
var
  LLimits: TGenerationOptions;
  LSize: Int64;
  LIndex: Integer;
  LScale: Integer;
  LSurvey: TActivation;
  LStep: TStopStep;
  LProvider: IStopProvider;
  LState: IStopState;
  LVote: TStopVote;
  LReading: TBiaReading;
  LOptions: TBiaOptions;
  LWork: Double;
  LReach: Double;
  LFrontier: Integer;
  LClouds: Integer;
  LCapacity: TGenerationOptions;

  function Bound(const AValue, AUpper, ACapacity: Integer): Integer;
  begin
    if AUpper < 0 then
    begin
      raise EArgumentException.Create('Negative adaptive work limit');
    end;
    Result := Min(ACapacity, Min(AValue, AUpper));
  end;

  procedure AssignLookup(var AOptions: TGenerationOptions;
    const AFrontier, AClouds: Integer);
  var
    LDepth: Integer;
  begin
    LDepth := Ceil(Log2(1.0 + AFrontier));
    AOptions.Lookup.Probes := Bound(AFrontier * LScale * 2, ABase.Lookup.Probes,
      LCapacity.Lookup.Probes);
    AOptions.Lookup.Islands := Bound(AFrontier, ABase.Lookup.Islands,
      LCapacity.Lookup.Islands);
    AOptions.Lookup.Links := Bound(AFrontier * AFrontier * LDepth,
      ABase.Lookup.Links, LCapacity.Lookup.Links);
    AOptions.Lookup.Depth := Bound(LDepth, ABase.Lookup.Depth, LCapacity.Lookup.Depth);
    AOptions.CloudLookup.Probes := Bound(AClouds * LScale * 2, ABase.CloudLookup.Probes,
      LCapacity.CloudLookup.Probes);
    AOptions.CloudLookup.Clouds := Bound(AClouds, ABase.CloudLookup.Clouds,
      LCapacity.CloudLookup.Clouds);
    AOptions.CloudLookup.Transitions := Bound(AClouds * LDepth,
      ABase.CloudLookup.Transitions, LCapacity.CloudLookup.Transitions);
    AOptions.CloudLookup.MaxActiveStates := Bound(Ceil(Sqrt(AClouds * AFrontier)),
      ABase.CloudLookup.MaxActiveStates, LCapacity.CloudLookup.MaxActiveStates);
  end;

begin
  if AReader = nil then
  begin
    raise EArgumentException.Create('Adaptive work requires a pinned model');
  end;
  Result := ABase;
  LCapacity := AdaptiveWorkLimits(ABase);
  LSize := Length(APrompt);
  for LIndex := High(AHistory) downto Max(0, Length(AHistory) - 4) do
  begin
    Inc(LSize, Length(AHistory[LIndex]));
  end;
  LScale := Ceil(Log2(2.0 + Min(Int64(MaximumTopologyItems), LSize)));
  LLimits := ABase;
  AssignLookup(LLimits, LScale * LScale, Ceil(LScale * Sqrt(LScale)));
  LSurvey := Explore(AReader, APrompt, AHistory, nil, LLimits.Lookup, ABase.Mask,
    LLimits.CloudLookup, ABase.CloudMask);
  { This read-only survey does not emit a byte, advance a provider
    lineage, or contribute an extra vote to shared stopping. }
  LStep := Default(TStopStep);
  LStep.AtlasIslands := AReader.IslandCount;
  LStep.AtlasClouds := AReader.CloudCount;
  LStep.Topology := ActiveTopology(LSurvey, Length(APrompt), ABase.Mask,
    ABase.CloudMask);
  LOptions := DefaultBiaOptions;
  LProvider := BiaProvider(LOptions);
  LProvider.Evaluate(LStep, nil, LState, LVote);
  LReading := BiaReading(LVote);
  LReach := 1 + Log2(1.0 + Length(LStep.Topology.Items) +
    LStep.Topology.IslandLinks + LStep.Topology.CloudLinks);
  LWork := LScale * LReach * (1 + LReading.EnergyAfter) /
    (1 - LOptions.RechargeDecay);
  { Smoothly approach solver capacity. An ample request leaves room
    for branching instead of forcing a single long greedy path. }
  Result.MaxRounds := Bound(Ceil(MaximumPathStates * LWork /
    (MaximumPathStates + LWork)), ABase.MaxRounds, LCapacity.MaxRounds);
  Result.MaxBytes := Bound(Result.MaxRounds * Max(1, Min(AReader.MaxSpan, LScale)),
    ABase.MaxBytes, LCapacity.MaxBytes);
  LFrontier := Min(MaximumPathStates, Ceil(LScale * LReach +
    Sqrt(1.0 + LSurvey.Links)));
  LClouds := Min(MaximumPathStates, Ceil(Sqrt(1.0 + LFrontier) *
    (1 + Log2(1.0 + Length(LSurvey.Clouds.Hypotheses) +
    LSurvey.Clouds.CandidateCount))));
  AssignLookup(Result, LFrontier, LClouds);
  Result.MaxBacktracks := Bound(Ceil(Sqrt(LWork * LReach)),
    ABase.MaxBacktracks, LCapacity.MaxBacktracks);
end;

end.
