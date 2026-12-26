(*
Copyright (c) 2026 mr-highball
SPDX-License-Identifier: LicenseRef-Muse-NC-1.0
Muse - noncommercial research and use with attribution.
Commercial use requires written permission. See LICENSE and NOTICE.md.
*)
program MuseTrustBalance;

{$mode delphi}
{$H+}

uses
  Math,
  SysUtils,
  muse.generation,
  muse.lookup,
  muse.model,
  muse.stop.ensemble,
  muse.termination,
  muse.training,
  muse.trust,
  muse.trust.learning;

procedure Check(const ACondition: Boolean; const AMessage: String);
begin
  if not ACondition then
  begin
    raise Exception.Create(AMessage);
  end;
end;

function Edge(const AKind: TTrustKind; const AId: Cardinal;
  const AProvider: String; const ATrials, ALoss: Int64;
  const ASpan: Cardinal = 0): TTrustEdge;
begin
  Result := Default(TTrustEdge);
  Result.Kind := AKind;
  Result.Id := AId;
  Result.Provider := AProvider;
  Result.MinSpan := ASpan;
  Result.Trials := ATrials;
  Result.Loss := ALoss;
end;

procedure CheckEmittedEvidence;
var
  LContinue: Int64;
  LGraph: ITrustGraph;
  LIndex: Integer;
  LLearner: TTrustLearner;
  LPolicy: TStopPolicy;
  LReader: TMemoryModelReader;
  LStop: Int64;
begin
  LReader := TMemoryModelReader.Create('balanced', 'emitted',
    Train(['ABC'], 1, 2));
  try
    LLearner := TTrustLearner.Create(LReader, nil);
    try
      LPolicy := DefaultStoppingPolicy;
      LLearner.LearnFrame('A', 'BC', nil, DefaultGenerationOptions, LPolicy);
      LGraph := LLearner.Snapshot;
      for LIndex := Low(DefaultBiaVariants) to High(DefaultBiaVariants) do
      begin
        Check(TrustClassTrials(LGraph, trGlobal, 0, LPolicy.ProviderName(LIndex),
          LContinue, LStop) and (LContinue = 1) and (LStop = 1),
          'Each configuration needs exactly one real trial per emitted byte');
      end;
    finally
      LLearner.Free;
    end;
  finally
    LReader.Free;
  end;
end;

procedure CheckLegacy;
var
  LGraph: ITrustGraph;
  LTrust: TTrustEstimate;
begin
  LGraph := CreateTrustGraph('balanced', 'legacy',
    [Edge(trGlobal, 0, 'provider', 100, 0)]);
  LTrust := EstimateTrust(LGraph, nil, 'provider');
  Check(LTrust.Multiplier > 2,
    'Aggregate-only trust graph lost legacy interpretation');
end;

procedure CheckOneClassIsNeutral;
var
  LContinue: Int64;
  LGraph: ITrustGraph;
  LStop: Int64;
  LTrust: TTrustEstimate;
begin
  LGraph := CreateTrustGraph('balanced', 'one-class', [
    Edge(trGlobal, 0, 'provider', 1000, 0),
    Edge(trGlobal, 0, TrustClassProvider('provider', False), 1000, 0)
  ]);
  LTrust := EstimateTrust(LGraph, nil, 'provider');
  Check(Abs(LTrust.Multiplier - 1) < 1E-12,
    'Continuation-only evidence moved provider away from neutral');
  Check(TrustClassTrials(LGraph, trGlobal, 0, 'provider',
    LContinue, LStop) and (LContinue = 1000) and (LStop = 0),
    'One-class diagnostics lost the continuation count');
end;

procedure CheckMinorityClassControlsShrinkage;
var
  LContinue: TTrustEdge;
  LGraph: ITrustGraph;
  LStop: TTrustEdge;
  LTrust: TTrustEstimate;
begin
  LGraph := CreateTrustGraph('balanced', 'minority', [
    Edge(trGlobal, 0, 'provider', 1001, TrustLossScale),
    Edge(trGlobal, 0, TrustClassProvider('provider', False), 1000, 0),
    Edge(trGlobal, 0, TrustClassProvider('provider', True), 1,
      TrustLossScale)
  ]);
  Check(FindTrustClasses(LGraph, trGlobal, 0, 'provider',
    LContinue, LStop) and (LContinue.Trials = 1000) and
    (LStop.Trials = 1), 'Balanced class edges were not discoverable');
  LTrust := EstimateTrust(LGraph, nil, 'provider');
  Check((LTrust.Multiplier < 1) and (LTrust.Trials = 1),
    'Always-continue provider gained trust from class imbalance');
end;

procedure CheckBalancedProviderAndRegion;
var
  LGraph: ITrustGraph;
  LRegions: TTrustRegions;
  LTrust: TTrustEstimate;
begin
  LGraph := CreateTrustGraph('balanced', 'region', [
    Edge(trGlobal, 0, 'provider', 200, 50 * TrustLossScale),
    Edge(trGlobal, 0, TrustClassProvider('provider', False), 100,
      25 * TrustLossScale),
    Edge(trGlobal, 0, TrustClassProvider('provider', True), 100,
      25 * TrustLossScale),
    Edge(trIsland, 7, 'provider', 32, 0, 4),
    Edge(trIsland, 7, TrustClassProvider('provider', False), 16, 0, 4),
    Edge(trIsland, 7, TrustClassProvider('provider', True), 16, 0, 4)
  ]);
  SetLength(LRegions, 2);
  LRegions[0] := Default(TTrustRegion);
  LRegions[1].Kind := trIsland;
  LRegions[1].Id := 7;
  LRegions[1].Span := 4;
  LTrust := EstimateTrust(LGraph, LRegions, 'provider');
  Check((LTrust.Multiplier > 1) and (LTrust.Kind = trIsland) and
    (LTrust.Id = 7) and (LTrust.Trials = 16),
    'Balanced regional reliability did not override neutral global evidence');
end;

procedure CheckEqualStart;
var
  LTrust: TTrustEstimate;
begin
  LTrust := EstimateTrust(nil, nil, 'provider');
  Check(Abs(LTrust.Multiplier - 1) < 1E-12,
    'Untrained provider did not start at equal neutral trust');
end;

begin
  Check(Length(TrustClassProvider(StringOfChar('a', MaximumTrustName), True))
    <= MaximumTrustName, 'Full provider key overflowed the class field');
  Check(TrustClassProvider(StringOfChar('a', MaximumTrustName), True) <>
    TrustClassProvider(StringOfChar('a', MaximumTrustName), False),
    'Full provider key lost class separation');
  CheckEmittedEvidence;
  CheckEqualStart;
  CheckLegacy;
  CheckOneClassIsNeutral;
  CheckMinorityClassControlsShrinkage;
  CheckBalancedProviderAndRegion;
  WriteLn('PASS balanced stop and continuation trust');
end.
