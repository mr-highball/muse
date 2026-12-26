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
  muse.rank,
  muse.trust;

type
  { Providers are immutable. Each proposed byte span advances a private lineage
    once, before its stop/continue split. An ancestor may have many children. }
  IStopState = interface(IInterface)
    ['{C6F5B6AE-62C8-488E-994F-7F7B764FCDA9}']
  end;
  TStopStates = array of IStopState;

  { Discrete epistemic directive for stopping providers. }
  TStopDirective = (
    sdSoft,
    sdRequireStop,
    sdForbidStop,
    sdVoidNoEvidence,
    sdVoidBudget,
    sdConflict
  );

  { Compact read-only cloud snapshot projected onto TStopStep without reader
    handles or mutable search references. }
  TStopCloudEvidence = record
    CloudId: Cardinal;
    Kind: TCloudKind;
    Complete: Boolean;
    Cause: TCloudCause;
    Flux: TKirchhoffFlux;
    CloudStop: Int64;
    CloudCont: Int64;
    AcceptSupport: Int64;
    EmptyAcceptSupport: Int64;
    HasVacuumLink: Boolean;
    VacuumHard: Boolean;
    VacuumConditioned: Boolean;
    VacuumScope: TCloudLinkScope;
    VacuumWeight: Integer;
    VacuumSupport: Int64;
    VacuumConflict: Int64;
    VacuumTrials: Int64;
    VacuumPid: TPidContingency;
    HasCondLink: Boolean;
    CondLinkHard: Boolean;
    CondLinkConditioned: Boolean;
    CondLinkScope: TCloudLinkScope;
    CondLinkSupport: Int64;
    CondLinkConflict: Int64;
    CondLinkTrials: Int64;
    CondLinkPid: TPidContingency;
    HasNegSpace: Boolean;
    NegSpaceFlags: Byte;
    NegSpace: TNegativeSpaceMask;
    Obligations: TCloudObligations;
  end;
  TStopCloudEvidences = array of TStopCloudEvidence;

  TStopStep = record
    Prompt: RawByteString;
    Prefix: RawByteString;
    History: TMuseSpans;
    Depth: Integer;
    { Populations of the pinned revision, independent of the working set. }
    AtlasIslands: Cardinal;
    AtlasClouds: Cardinal;
    RevTotalStop: Int64;
    RevTotalCont: Int64;
    LookupLimited: Boolean;
    CloudLimited: Boolean;
    IsRootEmpty: Boolean;
    SourceIslandFlux: TKirchhoffFlux;
    SourceIslandGlue: TFragmentGlueFlux;
    SourceIslandFluxLegacy: Boolean;
    SourceLoadedSupportSum: Int64;
    SourceIslandNegSpace: TNegativeSpaceMask;
    GlobalCueStop: Int64;
    GlobalCueCont: Int64;
    HasConditionedCue: Boolean;
    ConditionedCueLink: TIslandLink;
    ConditionedCueStop: Int64;
    ConditionedCueCont: Int64;
    ActiveClouds: TStopCloudEvidences;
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
    Directive: TStopDirective;
    HasSuppressedBytes: Boolean;
    SuppressedBytes: TByteMask256;
    WitnessedBytes: TByteMask256;
    RedundantCloudIds: TCloudIds;
    Observability: Double;
    HasObservability: Boolean;
    LivelockDetected: Boolean;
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

  { Only metaclasses live in the registry. A caller owns each instance it
    requests, and can select a typed constructor for a configured family. }
  TStopProviderBase = class abstract(TInterfacedObject, IStopProvider)
  public
    constructor Create; virtual;
    class function Family: String; virtual; abstract;
    function Name: String;
    function NeedsTopology: Boolean; virtual; abstract;
    procedure Evaluate(const AStep: TStopStep; const AParent: IStopState;
      out AChild: IStopState; out AVote: TStopVote); virtual; abstract;
  end;
  TStopProviderClass = class of TStopProviderBase;

  TStopProviderRegistry = class
  private
    FClasses: array of TStopProviderClass;
    FLock: TRTLCriticalSection;
    function GetCount: Integer;
    function GetItem(const AIndex: Integer): TStopProviderClass;
    function FindUnlocked(const AFamily: String): TStopProviderClass;
  public
    constructor Create;
    destructor Destroy; override;
    procedure RegisterProvider(const AClass: TStopProviderClass);
    function Require(const AFamily: String): TStopProviderClass;
    function Instantiate(const AFamily: String): IStopProvider;
    property Count: Integer read GetCount;
    property Items[const AIndex: Integer]: TStopProviderClass read GetItem;
  end;

  { Marker for providers that evaluate prefix-boundary evidence and may emit
    authoritative directives. Ordinary probability providers remain on the
    original per-candidate path and never acquire boundary semantics from
    their family name. }
  IStopBoundaryProvider = interface(IInterface)
    ['{A692A6BF-9908-4F45-B5BC-34631BA58D2A}']
  end;

  { Marker for a transition provider that consumes prefix-side island flux.
    The generator preserves that evidence only when an actual consumer is
    registered, independent of provider names or unrelated topology needs. }
  IStopPrefixFluxProvider = interface(IInterface)
    ['{F719280D-4440-463F-B536-C31B5A4FBCDF}']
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
    Share: Double;
    BoundaryProvider: Boolean;
    PrefixFluxProvider: Boolean;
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
    AllowSoftDirectives: Boolean;
    UseLearnedPrior: Boolean;
    SoftByteSuppression: Boolean;
    SharedBoundaries: Boolean;
    { Only extra probes for otherwise pruned paths. Negative means unlimited. }
    MaxSoftBoundaryProbes: Integer;
    Trust: ITrustGraph;
    GraphRanker: IGraphRanker;
    property Count: Integer read GetCount;
    property NeedsTopology: Boolean read FNeedsTopology;
    function ProviderName(const AIndex: Integer): String;
    function ProviderShare(const AIndex: Integer): Double;
    function IsBoundaryProvider(const AIndex: Integer): Boolean;
    function IsPrefixFluxProvider(const AIndex: Integer): Boolean;
  end;

  TStopDecision = record
    Fused: Boolean;
    Learned: Double;
    Effective: Double;
    Exhausted: Boolean;
    Exploratory: Boolean;
    Terminal: Boolean;
    Directive: TStopDirective;
    SiteForbidsStop: Boolean;
    SiteRequiresStop: Boolean;
    EpistemicVoid: Boolean;
    BudgetVoid: Boolean;
    LivelockDetected: Boolean;
    HasSuppressedBytes: Boolean;
    SuppressedBytes: TByteMask256;
    RedundantCloudIds: TCloudIds;
    Votes: TStopVotes;
    Topology: TActiveTopology;
    Regions: TTrustRegions;
  end;
  TStopDecisions = array of TStopDecision;

  TStopTrace = record
    SoftBoundaryProbes: Integer;
    SoftBoundarySkipped: Integer;
    BoundariesFused: Integer;
    Proposals: Integer;
    TopologyPasses: Integer;
    Steps: TStopDecisions;
    { Optional training evidence at the root and after each selected span.
      An empty entry means this prefix had no unique boundary evaluation. }
    Boundaries: TStopDecisions;
  end;

function StopProviders: TStopProviderRegistry;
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
function FuseStopBoundary(const APolicy: TStopPolicy;
  const ATransition, ABoundary: TStopDecision;
  out AFused: TStopDecision): Boolean;

implementation

uses
  Math,
  SysUtils;

type
  TLearnedStopProvider = class(TStopProviderBase)
  public
    class function Family: String; override;
    function NeedsTopology: Boolean; override;
    procedure Evaluate(const AStep: TStopStep; const AParent: IStopState;
      out AChild: IStopState; out AVote: TStopVote); override;
  end;

  TCloudStopProvider = class(TStopProviderBase)
  public
    class function Family: String; override;
    function NeedsTopology: Boolean; override;
    procedure Evaluate(const AStep: TStopStep; const AParent: IStopState;
      out AChild: IStopState; out AVote: TStopVote); override;
  end;

var
  GStopProviders: TStopProviderRegistry;

function StopProviders: TStopProviderRegistry;
begin
  Result := GStopProviders;
end;

constructor TStopProviderBase.Create;
begin
  inherited Create;
end;

function TStopProviderBase.Name: String;
begin
  Result := Family;
end;

constructor TStopProviderRegistry.Create;
begin
  inherited Create;
  InitCriticalSection(FLock);
end;

destructor TStopProviderRegistry.Destroy;
begin
  DoneCriticalSection(FLock);
  inherited Destroy;
end;

function TStopProviderRegistry.GetCount: Integer;
begin
  EnterCriticalSection(FLock);
  try
    Result := Length(FClasses);
  finally
    LeaveCriticalSection(FLock);
  end;
end;

function TStopProviderRegistry.GetItem(const AIndex: Integer): TStopProviderClass;
begin
  EnterCriticalSection(FLock);
  try
    if (AIndex < 0) or (AIndex >= Length(FClasses)) then
    begin
      raise ERangeError.Create('Stop provider index out of range');
    end;
    Result := FClasses[AIndex];
  finally
    LeaveCriticalSection(FLock);
  end;
end;

function TStopProviderRegistry.FindUnlocked(const AFamily: String): TStopProviderClass;
var
  LClass: TStopProviderClass;
begin
  for LClass in FClasses do
  begin
    if LClass.Family = AFamily then
    begin
      Exit(LClass);
    end;
  end;
  Result := nil;
end;

procedure TStopProviderRegistry.RegisterProvider(const AClass: TStopProviderClass);
var
  LFamily: String;
begin
  if AClass = nil then
  begin
    raise EArgumentException.Create('Missing stop provider class');
  end;
  LFamily := AClass.Family;
  if (LFamily = '') or (Length(LFamily) > MaximumTrustName) or
    (Pos('@', LFamily) <> 0) or (Trim(LFamily) <> LFamily) then
  begin
    raise EArgumentException.Create('Invalid stop provider family');
  end;
  EnterCriticalSection(FLock);
  try
    if FindUnlocked(LFamily) <> nil then
    begin
      raise EArgumentException.Create('Duplicate stop provider family ' + LFamily);
    end;
    SetLength(FClasses, Length(FClasses) + 1);
    FClasses[High(FClasses)] := AClass;
  finally
    LeaveCriticalSection(FLock);
  end;
end;

function TStopProviderRegistry.Require(const AFamily: String): TStopProviderClass;
begin
  EnterCriticalSection(FLock);
  try
    Result := FindUnlocked(AFamily);
    if Result = nil then
    begin
      raise EArgumentException.Create('Unknown stop provider ' + AFamily);
    end;
  finally
    LeaveCriticalSection(FLock);
  end;
end;

function TStopProviderRegistry.Instantiate(const AFamily: String): IStopProvider;
begin
  Result := Require(AFamily).Create;
end;

class function TLearnedStopProvider.Family: String;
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

class function TCloudStopProvider.Family: String;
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
  Result := StopProviders.Instantiate(TLearnedStopProvider.Family);
end;

function CloudStopProvider: IStopProvider;
begin
  Result := StopProviders.Instantiate(TCloudStopProvider.Family);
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

function TStopPolicy.ProviderShare(const AIndex: Integer): Double;
begin
  if (AIndex < 0) or (AIndex >= Count) then
  begin
    raise EArgumentOutOfRangeException.Create('Unknown stop provider index');
  end;
  Result := FProviders[AIndex].Share;
end;

function TStopPolicy.IsBoundaryProvider(const AIndex: Integer): Boolean;
begin
  if (AIndex < 0) or (AIndex >= Count) then
  begin
    raise EArgumentOutOfRangeException.Create('Unknown stop provider index');
  end;
  Result := FProviders[AIndex].BoundaryProvider;
end;

function TStopPolicy.IsPrefixFluxProvider(const AIndex: Integer): Boolean;
begin
  if (AIndex < 0) or (AIndex >= Count) then
  begin
    raise EArgumentOutOfRangeException.Create('Unknown stop provider index');
  end;
  Result := FProviders[AIndex].PrefixFluxProvider;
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
  LBoundaryProvider: IStopBoundaryProvider;
  LPrefixFluxProvider: IStopPrefixFluxProvider;
  LKey: String;
  LVariant: String;
  LFamily: String;
  LMax: Double;
  LTotal: Double;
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
  APolicy.FProviders[LIndex].BoundaryProvider := Supports(AProvider,
    IStopBoundaryProvider, LBoundaryProvider);
  APolicy.FProviders[LIndex].PrefixFluxProvider := Supports(AProvider,
    IStopPrefixFluxProvider, LPrefixFluxProvider);
  APolicy.FNeedsTopology := APolicy.FNeedsTopology or LNeedsTopology;
  { Normalize only when a family grows. The hot path reads a single
    share per vote and never calls into providers to resolve names. }
  LFamily := AProvider.Name;
  LMax := AWeight;
  for LIndex := 0 to APolicy.Count - 1 do
  begin
    if APolicy.FProviders[LIndex].Provider.Name = LFamily then
    begin
      LMax := Max(LMax, APolicy.FProviders[LIndex].Weight);
    end;
  end;
  LTotal := 0;
  for LIndex := 0 to APolicy.Count - 1 do
  begin
    if APolicy.FProviders[LIndex].Provider.Name = LFamily then
    begin
      LTotal := LTotal + APolicy.FProviders[LIndex].Weight / LMax;
    end;
  end;
  for LIndex := 0 to APolicy.Count - 1 do
  begin
    if APolicy.FProviders[LIndex].Provider.Name = LFamily then
    begin
      APolicy.FProviders[LIndex].Share :=
        (APolicy.FProviders[LIndex].Weight / LMax) / LTotal;
    end;
  end;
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

procedure AppendUniqueCloudId(var ATarget: TCloudIds; const ACloudId: Cardinal);
var
  LIndex: Integer;
begin
  if ACloudId = 0 then
  begin
    Exit;
  end;
  for LIndex := 0 to High(ATarget) do
  begin
    if ATarget[LIndex] = ACloudId then
    begin
      Exit;
    end;
  end;
  SetLength(ATarget, Length(ATarget) + 1);
  ATarget[High(ATarget)] := ACloudId;
end;

function SharedStopChance(const APolicy: TStopPolicy;
  const ADecision: TStopDecision): Double;
var
  LIndex: Integer;
  LMass: Double;
  LSum: Double;
  LVote: TStopVote;
  LWeight: Double;
begin
  Result := ADecision.Learned;
  if (APolicy.Mode = smSupported) and ((Result = 0) or (Result = 1)) then
  begin
    Exit;
  end;
  { The observed probability belongs to the emitted edge, never the
    synthetic empty probe. Keep it as one prior even after calibration.
    Each family starts with one unit, split among its configurations.
    Missing evidence contributes neither numerator nor denominator. }
  LMass := Ord(APolicy.UseLearnedPrior);
  LSum := LMass * Result;
  for LIndex := 0 to APolicy.Count - 1 do
  begin
    LVote := ADecision.Votes[LIndex];
    if (LVote.Directive <> sdSoft) or (LVote.Confidence <= 0) then
    begin
      Continue;
    end;
    LWeight := APolicy.ProviderShare(LIndex) * LVote.Confidence * LVote.Trust;
    LMass := LMass + LWeight;
    LSum := LSum + LWeight * LVote.StopChance;
  end;
  if LMass > 0 then
  begin
    { A unanimous soft vote must still leave both supported paths
      available for a later boundary observation and WFC propagation. }
    Result := EnsureRange(LSum / LMass, 1.0e-9, 1.0 - 1.0e-9);
  end;
end;

function FuseStopBoundary(const APolicy: TStopPolicy;
  const ATransition, ABoundary: TStopDecision;
  out AFused: TStopDecision): Boolean;
var
  LIndex: Integer;
  LVote: TStopVote;
begin
  AFused := ATransition;
  Result := False;
  if not APolicy.SharedBoundaries or not APolicy.AllowSoftDirectives or
    (Length(ATransition.Votes) <> APolicy.Count) or
    (Length(ABoundary.Votes) <> APolicy.Count) or
    ((APolicy.Mode = smSupported) and
    ((ATransition.Learned = 0) or (ATransition.Learned = 1))) then
  begin
    Exit;
  end;
  { Match one outgoing observation to one incoming transition per
    configuration. An abstaining probe cannot erase a valid transition
    vote. In particular Bia retains its actual post-cost reading.
    Neither the probe's placeholder prior nor its child states advance. }
  for LIndex := 0 to APolicy.Count - 1 do
  begin
    if not APolicy.IsBoundaryProvider(LIndex) then
    begin
      Continue;
    end;
    LVote := ABoundary.Votes[LIndex];
    if (LVote.Directive <> sdSoft) or (LVote.Confidence <= 0) then
    begin
      Continue;
    end;
    if not Result then
    begin
      AFused.Votes := Copy(ATransition.Votes);
      Result := True;
    end;
    AFused.Votes[LIndex] := LVote;
  end;
  if Result then
  begin
    AFused.Fused := True;
    AFused.Effective := SharedStopChance(APolicy, AFused);
  end;
end;

procedure EvaluateStopping(const APolicy: TStopPolicy; const AStep: TStopStep;
  const AParents: TStopStates; out AChildren: TStopStates; out ADecision: TStopDecision;
  const AResolved: TStopTrust);
var
  LCloudIndex: Integer;
  LHasConflict: Boolean;
  LHasForbidStop: Boolean;
  LHasPositiveEvidence: Boolean;
  LHasRequireStop: Boolean;
  LHasVoidBudget: Boolean;
  LHasVoidNoEvidence: Boolean;
  LIndex: Integer;
  LMass: Double;
  LParent: IStopState;
  LHasBoundaryEvidence: Boolean;
  LScale: Double;
  LSum: Double;
  LSuppressedUnion: TByteMask256;
  LTrust: TTrustEstimate;
  LVote: TStopVote;
  LWeight: Double;
  LWitnessedUnion: TByteMask256;
  LWord: Integer;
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
  LHasBoundaryEvidence := False;
  LHasRequireStop := False;
  LHasForbidStop := False;
  LHasConflict := False;
  LHasVoidBudget := False;
  LHasVoidNoEvidence := False;
  LHasPositiveEvidence := False;
  LSuppressedUnion := Default(TByteMask256);
  LWitnessedUnion := Default(TByteMask256);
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
    if LVote.HasObservability then
    begin
      ValidateProbability(LVote.Observability);
    end;
    case LVote.Directive of
      sdRequireStop:
        begin
          LVote.StopChance := 1.0;
          if LVote.Confidence <= 0 then
          begin
            LVote.Confidence := 1.0;
          end;
          if APolicy.AllowSoftDirectives then
          begin
            LVote.Directive := sdSoft;
          end;
        end;
      sdForbidStop:
        begin
          LVote.StopChance := 0.0;
          if LVote.Confidence <= 0 then
          begin
            LVote.Confidence := 1.0;
          end;
          if APolicy.AllowSoftDirectives then
          begin
            LVote.Directive := sdSoft;
          end;
        end;
      sdConflict:
        begin
          if APolicy.AllowSoftDirectives then
          begin
            LVote.Directive := sdSoft;
            LVote.StopChance := 0.5;
            if LVote.Confidence <= 0 then
            begin
              LVote.Confidence := 1.0;
            end;
          end;
        end;
      sdSoft, sdVoidNoEvidence, sdVoidBudget:
        begin
        end;
    end;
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
        LTrust := EstimateTrust(APolicy.Trust, AStep.Regions,
          APolicy.ProviderName(LIndex));
      end;
      LVote.Trust := LTrust.Multiplier;
      LVote.TrustTrials := LTrust.Trials;
      LVote.TrustKind := LTrust.Kind;
      LVote.TrustId := LTrust.Id;
    end;
    ADecision.Votes[LIndex] := LVote;
    if LVote.Confidence > 0 then
    begin
      ADecision.Exhausted := ADecision.Exhausted or LVote.Exhausted;
      if LVote.Directive = sdSoft then
      begin
        LScale := Max(LScale, APolicy.FProviders[LIndex].Weight);
        LHasPositiveEvidence := True;
        LHasBoundaryEvidence := LHasBoundaryEvidence or
          APolicy.FProviders[LIndex].BoundaryProvider;
      end;
    end;
    case LVote.Directive of
      sdRequireStop:
        begin
          LHasRequireStop := True;
          LHasPositiveEvidence := True;
        end;
      sdForbidStop:
        begin
          LHasForbidStop := True;
          LHasPositiveEvidence := True;
        end;
      sdConflict:
        begin
          LHasConflict := True;
          LHasPositiveEvidence := True;
        end;
      sdVoidBudget:
        begin
          LHasVoidBudget := True;
        end;
      sdVoidNoEvidence:
        begin
          LHasVoidNoEvidence := True;
        end;
      sdSoft:
        begin
        end;
    end;
    if LVote.HasSuppressedBytes then
    begin
      for LWord := 0 to 3 do
      begin
        LSuppressedUnion[LWord] :=
          LSuppressedUnion[LWord] or LVote.SuppressedBytes[LWord];
      end;
    end;
    for LWord := 0 to 3 do
    begin
      LWitnessedUnion[LWord] :=
        LWitnessedUnion[LWord] or LVote.WitnessedBytes[LWord];
    end;
    for LCloudIndex := 0 to High(LVote.RedundantCloudIds) do
    begin
      AppendUniqueCloudId(ADecision.RedundantCloudIds,
        LVote.RedundantCloudIds[LCloudIndex]);
    end;
    if LVote.LivelockDetected then
    begin
      ADecision.LivelockDetected := True;
    end;
  end;
  if not (APolicy.AllowSoftDirectives and APolicy.SoftByteSuppression) then
  begin
    for LWord := 0 to 3 do
    begin
      ADecision.SuppressedBytes[LWord] :=
        LSuppressedUnion[LWord] and (not LWitnessedUnion[LWord]);
      if ADecision.SuppressedBytes[LWord] <> 0 then
      begin
        ADecision.HasSuppressedBytes := True;
      end;
    end;
  end;
  if APolicy.AllowSoftDirectives and APolicy.SharedBoundaries and
    (AStep.Choice.Link.Value <> '') then
  begin
    ADecision.Effective := SharedStopChance(APolicy, ADecision);
  end
  else if (LScale > 0) and (AStep.Choice.Link.Value <> '') and
    not ((APolicy.Mode = smSupported) and
    ((ADecision.Learned = 0) or (ADecision.Learned = 1))) then
  begin
    LMass := 0;
    LSum := 0;
    { When all boundary providers abstain and no calibration exists,
      treat each observation of the link as one prior trial. Energy
      still adjusts the estimate, especially for rarely seen links. }
    if APolicy.UseLearnedPrior and (APolicy.Trust = nil) and
      not LHasBoundaryEvidence and (AStep.Choice.Link.Support > 0) then
    begin
      LScale := Max(Double(AStep.Choice.Link.Support), LScale);
      LMass := AStep.Choice.Link.Support / LScale;
      LSum := ADecision.Learned * LMass;
    end;
    for LIndex := 0 to APolicy.Count - 1 do
    begin
      LVote := ADecision.Votes[LIndex];
      if (LVote.Directive = sdSoft) and (LVote.Confidence > 0) then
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
  if not APolicy.AllowSoftDirectives then
  begin
    if LHasConflict or (LHasRequireStop and LHasForbidStop) then
    begin
      ADecision.Directive := sdConflict;
      ADecision.SiteRequiresStop := True;
      ADecision.SiteForbidsStop := True;
    end
    else if LHasForbidStop then
    begin
      ADecision.Directive := sdForbidStop;
      ADecision.SiteForbidsStop := True;
      ADecision.Effective := 0.0;
    end
    else if LHasRequireStop then
    begin
      ADecision.Directive := sdRequireStop;
      ADecision.SiteRequiresStop := True;
      ADecision.Effective := 1.0;
    end;
    if LHasVoidBudget and not LHasRequireStop and not LHasConflict then
    begin
      ADecision.BudgetVoid := True;
      if ADecision.Directive = sdSoft then
      begin
        ADecision.Directive := sdVoidBudget;
      end;
    end;
    if LHasVoidNoEvidence and not LHasPositiveEvidence then
    begin
      ADecision.EpistemicVoid := True;
      if ADecision.Directive = sdSoft then
      begin
        ADecision.Directive := sdVoidNoEvidence;
      end;
    end;
  end;
end;

initialization
  GStopProviders := TStopProviderRegistry.Create;
  StopProviders.RegisterProvider(TLearnedStopProvider);
  StopProviders.RegisterProvider(TCloudStopProvider);

finalization
  GStopProviders.Free;

end.
