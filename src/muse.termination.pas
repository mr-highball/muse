(*
Copyright (c) 2026 mr-highball
SPDX-License-Identifier: LicenseRef-Muse-NC-1.0
Muse - noncommercial research and use with attribution.
Commercial use requires written permission. See LICENSE and NOTICE.md.
*)
unit muse.termination;

{$mode delphi}
{$H+}
{$modeswitch advancedrecords}

interface

uses
  muse.model,
  muse.evaluation,
  muse.topology,
  muse.trust;

type
  { Providers are immutable. Each proposed byte span advances a private lineage
    once, before its stop/continue split. An ancestor may have many children. }
  IStopState = interface(IInterface)
    ['{C6F5B6AE-62C8-488E-994F-7F7B764FCDA9}']
  end;
  TStopStates = array of IStopState;

  TStopStep = record
    Prompt: RawByteString;
    Prefix: RawByteString;
    History: TMuseSpans;
    Depth: Integer;
    { Populations of the pinned revision, independent of the working set. }
    AtlasIslands: Cardinal;
    AtlasClouds: Cardinal;
    Choice: TPrediction;
    Signal: TCloudCandidateSignal;
    Topology: TActiveTopology;
    Regions: TTrustRegions;
  end;

  TStopVote = record
    Confidence: Double;
    StopChance: Double;
    { Filled by the mixer. A provider states its current confidence while
      observed reliability comes independently from the pinned graph. }
    Trust: Double;
    TrustTrials: Int64;
    TrustKind: TTrustKind;
    TrustId: Cardinal;
    Exhausted: Boolean;
    { Optional immutable, provider-specific evidence. Never retain mutable
      search state, the model reader, or a reference to a caller's buffers. }
    Details: IInterface;
  end;
  TStopVotes = array of TStopVote;
  TStopTrust = array of TTrustEstimate;

  IStopProvider = interface(IInterface)
    ['{5572BF61-A1F0-427D-AE93-13F6BA50412A}']
    function Name: String;
    function NeedsTopology: Boolean;
    procedure Evaluate(const AStep: TStopStep; const AParent: IStopState;
      out AChild: IStopState; out AVote: TStopVote);
  end;

  { Providers with configurable behavior may supply a stable configuration
    key. The empty key identifies the default configuration of a family. }
  IStopConfiguration = interface(IInterface)
    ['{F5C8AC79-1ED2-492E-BC4E-8CA367BCACA2}']
    function ConfigurationKey: String;
  end;

  TStopMode = (smSupported, smExplore);
  TWeightedStopProvider = record
    Provider: IStopProvider;
    Key: String;
    Weight: Double;
  end;
  TStopProviders = array of TWeightedStopProvider;
  TStopPolicy = record
  private
    FProviders: TStopProviders;
    FNeedsTopology: Boolean;
    function GetCount: Integer;
  public
    Mode: TStopMode;
    CaptureTopology: Boolean;
    CaptureRegions: Boolean;
    Trust: ITrustGraph;
    property Count: Integer read GetCount;
    property NeedsTopology: Boolean read FNeedsTopology;
    function ProviderName(const AIndex: Integer): String;
  end;

  TStopDecision = record
    Learned: Double;
    Effective: Double;
    Exhausted: Boolean;
    Exploratory: Boolean;
    Terminal: Boolean;
    Votes: TStopVotes;
    Topology: TActiveTopology;
    Regions: TTrustRegions;
  end;
  TStopDecisions = array of TStopDecision;

  TStopTrace = record
    Proposals: Integer;
    TopologyPasses: Integer;
    Steps: TStopDecisions;
  end;

function LearnedStopProvider: IStopProvider;
function CloudStopProvider: IStopProvider;
procedure CheckTrustProviders(const APolicy: TStopPolicy);
function ResolveStopTrust(const APolicy: TStopPolicy;
  const ARegions: TTrustRegions): TStopTrust;
procedure AddStopProvider(var APolicy: TStopPolicy; const AProvider: IStopProvider;
  const AWeight: Double = 1.0; const AConfigurationKey: String = '');
procedure EvaluateStopping(const APolicy: TStopPolicy; const AStep: TStopStep;
  const AParents: TStopStates; out AChildren: TStopStates; out ADecision: TStopDecision;
  const AResolved: TStopTrust = nil);

implementation

uses
  Math,
  SysUtils;

type
  TLearnedStopProvider = class(TInterfacedObject, IStopProvider)
  public
    function Name: String;
    function NeedsTopology: Boolean;
    procedure Evaluate(const AStep: TStopStep; const AParent: IStopState;
      out AChild: IStopState; out AVote: TStopVote);
  end;

  TCloudStopProvider = class(TInterfacedObject, IStopProvider)
  public
    function Name: String;
    function NeedsTopology: Boolean;
    procedure Evaluate(const AStep: TStopStep; const AParent: IStopState;
      out AChild: IStopState; out AVote: TStopVote);
  end;

function TLearnedStopProvider.Name: String;
begin
  Result := 'learned';
end;

function TLearnedStopProvider.NeedsTopology: Boolean;
begin
  Result := False;
end;

procedure TLearnedStopProvider.Evaluate(const AStep: TStopStep; const AParent: IStopState;
  out AChild: IStopState; out AVote: TStopVote);
begin
  AChild := nil;
  AVote := Default(TStopVote);
  AVote.Confidence := 1;
  AVote.StopChance := AStep.Choice.StopChance;
end;

function TCloudStopProvider.Name: String;
begin
  Result := 'cloud';
end;

function TCloudStopProvider.NeedsTopology: Boolean;
begin
  Result := False;
end;

procedure TCloudStopProvider.Evaluate(const AStep: TStopStep; const AParent: IStopState;
  out AChild: IStopState; out AVote: TStopVote);
begin
  AChild := nil;
  AVote := Default(TStopVote);
  if not AStep.Signal.Matched or not AStep.Signal.IsSequence or
    (AStep.Signal.SequenceLength = 0) or (AStep.Signal.NextStepPos = 0) then
  begin
    Exit;
  end;
  { A matched fragment with unfulfilled members supplies continuation
    evidence. Finishing a group says nothing about ending the reply. }
  AVote.Confidence := AStep.Signal.NextStepPos / AStep.Signal.SequenceLength;
  AVote.StopChance := 0;
end;

function LearnedStopProvider: IStopProvider;
begin
  Result := TLearnedStopProvider.Create;
end;

function CloudStopProvider: IStopProvider;
begin
  Result := TCloudStopProvider.Create;
end;

function TStopPolicy.GetCount: Integer;
begin
  Result := Length(FProviders);
end;

function TStopPolicy.ProviderName(const AIndex: Integer): String;
begin
  if (AIndex < 0) or (AIndex >= Count) then
  begin
    raise EArgumentOutOfRangeException.Create('Unknown stop provider index');
  end;
  Result := FProviders[AIndex].Key;
end;

procedure CheckTrustProviders(const APolicy: TStopPolicy);
var
  LIndex: Integer;
  LOther: Integer;
  LName: String;
begin
  if APolicy.Count = 0 then
  begin
    raise EArgumentException.Create('Provider trust requires a nonempty policy');
  end;
  for LIndex := 0 to APolicy.Count - 1 do
  begin
    LName := APolicy.ProviderName(LIndex);
    if (LName = '') or (Length(LName) > MaximumTrustName) or (LName = TrustCoverage) then
    begin
      raise EArgumentException.Create('Invalid trust provider name');
    end;
    for LOther := 0 to LIndex - 1 do
    begin
      if LName = APolicy.ProviderName(LOther) then
      begin
        raise EArgumentException.Create('Provider trust requires unique provider names');
      end;
    end;
  end;
end;

procedure AddStopProvider(var APolicy: TStopPolicy; const AProvider: IStopProvider;
  const AWeight: Double; const AConfigurationKey: String);
var
  LIndex: Integer;
  LNeedsTopology: Boolean;
  LConfiguration: IStopConfiguration;
  LKey: String;
  LVariant: String;
begin
  if (AProvider = nil) or IsNan(AWeight) or IsInfinite(AWeight) or (AWeight <= 0) then
  begin
    raise EArgumentException.Create('Expected a stop provider and a finite positive weight');
  end;
  LKey := AProvider.Name;
  LVariant := AConfigurationKey;
  if Supports(AProvider, IStopConfiguration, LConfiguration) then
  begin
    if LVariant <> '' then
    begin
      raise EArgumentException.Create('Configured provider supplies its own identity');
    end;
    LVariant := LConfiguration.ConfigurationKey;
  end;
  if (LKey = '') or (LKey = TrustCoverage) or (Pos('@', LKey) <> 0) then
  begin
    raise EArgumentException.Create('Invalid stop provider family');
  end;
  if LVariant <> '' then
  begin
    LKey := LKey + '@' + LVariant;
  end;
  if Length(LKey) > MaximumTrustName then
  begin
    raise EArgumentException.Create('Stop provider key exceeds the trust format limit');
  end;
  for LIndex := 0 to APolicy.Count - 1 do
  begin
    if APolicy.ProviderName(LIndex) = LKey then
    begin
      raise EArgumentException.Create('Duplicate stop provider configuration ' + LKey);
    end;
  end;
  LNeedsTopology := AProvider.NeedsTopology;
  LIndex := APolicy.Count;
  { SetLength detaches a copied policy before extending its provider list. }
  SetLength(APolicy.FProviders, LIndex + 1);
  APolicy.FProviders[LIndex].Provider := AProvider;
  APolicy.FProviders[LIndex].Key := LKey;
  APolicy.FProviders[LIndex].Weight := AWeight;
  APolicy.FNeedsTopology := APolicy.FNeedsTopology or LNeedsTopology;
end;

procedure ValidateProbability(const AValue: Double);
begin
  if IsNan(AValue) or IsInfinite(AValue) or (AValue < 0) or (AValue > 1) then
  begin
    raise EArgumentException.Create('Stop provider returned an invalid probability');
  end;
end;

function ResolveStopTrust(const APolicy: TStopPolicy;
  const ARegions: TTrustRegions): TStopTrust;
var
  LIndex: Integer;
begin
  Result := nil;
  if APolicy.Trust = nil then
  begin
    Exit;
  end;
  SetLength(Result, APolicy.Count);
  for LIndex := 0 to APolicy.Count - 1 do
  begin
    Result[LIndex] := EstimateTrust(APolicy.Trust, ARegions, APolicy.ProviderName(LIndex));
  end;
end;

procedure EvaluateStopping(const APolicy: TStopPolicy; const AStep: TStopStep;
  const AParents: TStopStates; out AChildren: TStopStates; out ADecision: TStopDecision;
  const AResolved: TStopTrust);
var
  LIndex: Integer;
  LParent: IStopState;
  LVote: TStopVote;
  LTrust: TTrustEstimate;
  LScale: Double;
  LMass: Double;
  LWeight: Double;
  LSum: Double;
begin
  ADecision := Default(TStopDecision);
  ADecision.Learned := AStep.Choice.StopChance;
  ADecision.Effective := ADecision.Learned;
  if APolicy.CaptureTopology then
  begin
    ADecision.Topology := AStep.Topology;
  end;
  if APolicy.CaptureRegions then
  begin
    ADecision.Regions := AStep.Regions;
  end;
  if (Length(AParents) <> 0) and (Length(AParents) <> APolicy.Count) then
  begin
    raise EArgumentException.Create('Stop state and provider count differ');
  end;
  SetLength(AChildren, APolicy.Count);
  SetLength(ADecision.Votes, APolicy.Count);
  LScale := 0;
  for LIndex := 0 to APolicy.Count - 1 do
  begin
    LParent := nil;
    if Length(AParents) > 0 then
    begin
      LParent := AParents[LIndex];
    end;
    LVote := Default(TStopVote);
    APolicy.FProviders[LIndex].Provider.Evaluate(AStep, LParent,
      AChildren[LIndex], LVote);
    ValidateProbability(LVote.Confidence);
    ValidateProbability(LVote.StopChance);
    LVote.Trust := 1;
    LVote.TrustTrials := 0;
    LVote.TrustKind := trGlobal;
    LVote.TrustId := 0;
    if (APolicy.Trust <> nil) and (LVote.Confidence > 0) then
    begin
      if Length(AResolved) = APolicy.Count then
      begin
        LTrust := AResolved[LIndex];
      end
      else
      begin
        LTrust := EstimateTrust(APolicy.Trust, AStep.Regions, APolicy.ProviderName(LIndex));
      end;
      LVote.Trust := LTrust.Multiplier;
      LVote.TrustTrials := LTrust.Trials;
      LVote.TrustKind := LTrust.Kind;
      LVote.TrustId := LTrust.Id;
    end;
    ADecision.Votes[LIndex] := LVote;
    if LVote.Confidence > 0 then
    begin
      LScale := Max(LScale, APolicy.FProviders[LIndex].Weight);
      ADecision.Exhausted := ADecision.Exhausted or LVote.Exhausted;
    end;
  end;
  if (LScale = 0) or (AStep.Choice.Link.Value = '') or
    ((APolicy.Mode = smSupported) and
    ((ADecision.Learned = 0) or (ADecision.Learned = 1))) then
  begin
    Exit;
  end;
  LMass := 0;
  LSum := 0;
  for LIndex := 0 to APolicy.Count - 1 do
  begin
    LVote := ADecision.Votes[LIndex];
    if LVote.Confidence > 0 then
    begin
      LWeight := (APolicy.FProviders[LIndex].Weight / LScale) *
        LVote.Confidence * LVote.Trust;
      LMass := LMass + LWeight;
      LSum := LSum + LWeight * LVote.StopChance;
    end;
  end;
  if LMass > 0 then
  begin
    ADecision.Effective := EnsureRange(LSum / LMass, 0.0, 1.0);
  end;
end;

end.
