(*
Copyright (c) 2026 mr-highball
SPDX-License-Identifier: LicenseRef-Muse-NC-1.0
Muse - noncommercial research and use with attribution.
Commercial use requires written permission. See LICENSE and NOTICE.md.
*)
unit muse.generation;

{$mode delphi}
{$H+}

interface

uses
  muse.model,
  muse.lookup,
  muse.evaluation,
  muse.rank,
  muse.termination;

type
  TGenerationOptions = record
    Seed: Cardinal;
    MaxRounds: Integer;
    MaxBytes: Integer;
    MaxBacktracks: Integer;
    Lookup: TLookupLimits;
    Mask: TBridgeMask;
    CloudLookup: TCloudLookupLimits;
    CloudMask: TCloudMask;
    { A native comparison override for one call, like an explicit policy.
      Service requests and stored context options do not carry policies. }
    BaselineStopping: Boolean;
    { Opt-in (default False): fix HasUngroundedCycle off-by-one at MaxSpan-1
      and ground prompt-initiated repeated runs against output copies. }
    GroundPromptRuns: Boolean;
  end;

  TGenerationReason = (grNoEvidence, grComplete, grBudget, grContradiction,
    grRepeated, grUnavailable, grIncompatible);

  TGenerationBudget = (gbNone, gbBytes, gbRounds, gbBacktracks, gbLookup, gbExtent);
  TGenerationDiagnostics = record
    SearchLimited: Boolean;
    LookupLimited: Boolean;
    LookupUnavailable: Boolean;
    ReadStatus: TReadStatus;
    Budget: TGenerationBudget;
    { Call-local search diagnostics, excluded from the stored reply format. }
    RankedPaths: Integer;
    RankReward: Double;
  end;

  TReplyNode = record
    Parent: Integer;
    Cue: RawByteString;
    Given: RawByteString;
    Source: Cardinal;
    Target: Cardinal;
    Domain: TMuseSpans;
    Value: RawByteString;
    Strength: Double;
    StopChance: Double;
    Open: Boolean;
    CloudId: Cardinal;
    PriorCloudId: Cardinal;
    CloudDependencies: TCloudIds;
  end;
  TReplyNodes = array of TReplyNode;

  TReplyGraph = record
    ModelId: String;
    Revision: String;
    Nodes: TReplyNodes;
    Output: RawByteString;
    Reason: TGenerationReason;
    HasCandidate: Boolean;
    Uncertainty: Double;
    Rounds: Integer;
    Reopened: Integer;
    Reads: Integer;
    Unresolved: Integer;
    Diagnostics: TGenerationDiagnostics;
    ActiveClouds: TCloudIds;
    CloudReads: Integer;
    CloudLimited: Boolean;
  end;

function ReplyPath(const AGraph: TReplyGraph): TRankPath;
function DefaultGenerationOptions: TGenerationOptions;
function BaselineGenerationOptions: TGenerationOptions;
function DefaultGenerationPolicy(const AReader: TMuseReader;
  const AOptions: TGenerationOptions): TStopPolicy;
function StepCloudLimits(const ABase: TCloudLookupLimits;
  const AProbesUsed, AReadsUsed, ATransUsed: Integer;
  var ALimited: Boolean): TCloudLookupLimits;
procedure ObserveRead(var AReply: TReplyGraph; const AActive: TActivation);
procedure StripPreEmissionBoundaryEvidence(var AStep: TStopStep;
  const AKeepFluxForBia: Boolean);
procedure PopulateSourceIslandEvidence(const AActive: TActivation;
  const ASourceId: Cardinal; const ACue: RawByteString; var AStep: TStopStep);
procedure PopulateConditionedCueEvidence(const AActive: TActivation;
  const AAllPreds: TPredictions; var AStep: TStopStep);
function BuildActiveCloudEvidences(const AActive: TActivation;
  const APrefix, APrompt: RawByteString; const ADepth, APrevStreamLen: Integer;
  const ASourceIsland: Cardinal; const ACue: RawByteString;
  const AMask: TCloudMask): TStopCloudEvidences;
function Generate(const AReader: TMuseReader; const APrompt: RawByteString;
  const AHistory: TMuseSpans; const AOptions: TGenerationOptions): TReplyGraph;
function GenerateWithStopping(const AReader: TMuseReader; const APrompt: RawByteString;
  const AHistory: TMuseSpans; const AOptions: TGenerationOptions;
  const APolicy: TStopPolicy; out ATrace: TStopTrace): TReplyGraph;
{ Blind training/diagnostics only. Terminal proposals can still be rejected
  by joint constraints. Only the returned reply went through final collapse. }
function GenerateWithCandidates(const AReader: TMuseReader; const APrompt: RawByteString;
  const AHistory: TMuseSpans; const AOptions: TGenerationOptions;
  const APolicy: TStopPolicy; out ACandidates: TRankPaths): TReplyGraph;
function RefineGraph(const AReader: TMuseReader; const APrompt: RawByteString;
  const AHistory: TMuseSpans; const AOptions: TGenerationOptions;
  const AGraph: TReplyGraph): TReplyGraph;
function ContinueGraph(const AReader: TMuseReader; const APrompt: RawByteString;
  const AHistory: TMuseSpans; const AOptions: TGenerationOptions;
  const APrior: TReplyGraph): TReplyGraph;
function ContinueGraphWithStopping(const AReader: TMuseReader; const APrompt: RawByteString;
  const AHistory: TMuseSpans; const AOptions: TGenerationOptions;
  const APrior: TReplyGraph; const APolicy: TStopPolicy;
  out ATrace: TStopTrace): TReplyGraph;

implementation

uses
  SysUtils,
  Math,
  muse.clouds,
  muse.topology,
  muse.trust,
  muse.stop.ensemble,
  muse.internal.collapse;

procedure AddReplyEdge(var APath: TRankPath; const ANode: TReplyNode);
begin
  AddRankEdge(APath, ANode.Source, ANode.Target, ANode.PriorCloudId,
    ANode.CloudId, ANode.Given <> '', ANode.Strength);
end;

function ReplyPath(const AGraph: TReplyGraph): TRankPath;
var
  LNode: TReplyNode;
begin
  Result := BytePath(AGraph.Output);
  for LNode in AGraph.Nodes do
  begin
    if not LNode.Open then
    begin
      AddReplyEdge(Result, LNode);
    end;
  end;
end;

function DefaultGenerationOptions: TGenerationOptions;
begin
  Result := Default(TGenerationOptions);
  Result.Seed := 42;
  Result.MaxRounds := 16;
  Result.MaxBytes := 256;
  Result.MaxBacktracks := 64;
  Result.Lookup := DefaultLookupLimits;
  Result.CloudLookup := DefaultCloudLookupLimits;
end;

function BaselineGenerationOptions: TGenerationOptions;
begin
  Result := DefaultGenerationOptions;
  Result.CloudLookup := Default(TCloudLookupLimits);
  Result.BaselineStopping := True;
end;

function DefaultGenerationPolicy(const AReader: TMuseReader;
  const AOptions: TGenerationOptions): TStopPolicy;
begin
  if AOptions.BaselineStopping then
  begin
    Exit(Default(TStopPolicy));
  end;
  Result := DefaultStoppingPolicy;
  if AReader is TCalibratedReader then
  begin
    Result.Trust := TCalibratedReader(AReader).StoppingTrust;
    Result.GraphRanker := TCalibratedReader(AReader).GraphRanker;
  end;
end;

function HasTarget(const AActive: TActivation; const AId: Cardinal): Boolean;
var
  LIsland: TMuseIsland;
begin
  for LIsland in AActive.Islands do
  begin
    if LIsland.Id = AId then
    begin
      Exit(True);
    end;
  end;
  Result := False;
end;

function ContainsValue(const ADomain: TMuseSpans; const AValue: RawByteString): Boolean;
var
  LValue: RawByteString;
begin
  for LValue in ADomain do
  begin
    if LValue = AValue then
    begin
      Exit(True);
    end;
  end;
  Result := False;
end;

function OriginalDomain(const AActive: TActivation; const ACue: RawByteString): TMuseSpans;
var
  LIsland: TMuseIsland;
  LLink: TIslandLink;
begin
  Result := nil;
  for LIsland in AActive.Islands do
  begin
    for LLink in LIsland.Links do
    begin
      if (LLink.Cue = ACue) and (LLink.Given = '') and
        not ContainsValue(Result, LLink.Value) then
      begin
        SetLength(Result, Length(Result) + 1);
        Result[High(Result)] := LLink.Value;
      end;
    end;
  end;
end;

function FailureReason(const AActive: TActivation): TGenerationReason;
begin
  if AActive.Unavailable then
  begin
    if AActive.ReadStatus = rsIncompatible then
    begin
      Exit(grIncompatible);
    end;
    Exit(grUnavailable);
  end;
  if AActive.Limited then
  begin
    Exit(grBudget);
  end;
  Result := grNoEvidence;
end;

procedure CheckOptions(const AReader: TMuseReader; const AOptions: TGenerationOptions);
begin
  if (AReader = nil) or (AOptions.MaxRounds < 1) or (AOptions.MaxBytes < 0) or
    (AOptions.MaxBacktracks < 0) or (AOptions.CloudLookup.Probes < 0) or
    (AOptions.CloudLookup.Clouds < 0) or
    (AOptions.CloudLookup.Transitions < 0) or
    (AOptions.CloudLookup.MaxActiveStates < 0) then
  begin
    raise EArgumentException.Create('Invalid generation request');
  end;
end;

procedure AppendCloudId(var AIds: TCloudIds; const AId: Cardinal;
  const AMaxCount: Integer);
var
  LIndex: Integer;
begin
  if (AId = 0) or (Length(AIds) >= AMaxCount) then
  begin
    Exit;
  end;
  for LIndex := 0 to High(AIds) do
  begin
    if AIds[LIndex] = AId then
    begin
      Exit;
    end;
  end;
  SetLength(AIds, Length(AIds) + 1);
  AIds[High(AIds)] := AId;
end;

procedure ObserveCloudActivation(var AReply: TReplyGraph;
  const AClouds: TCloudActivation);
var
  LCloud: TMuseCloud;
begin
  Inc(AReply.CloudReads, AClouds.Reads);
  AReply.CloudLimited := AReply.CloudLimited or AClouds.Limited;
  for LCloud in AClouds.Clouds do
  begin
    AppendCloudId(AReply.ActiveClouds, LCloud.Id, 256);
  end;
  if AClouds.Unavailable then
  begin
    AReply.Diagnostics.LookupUnavailable := True;
    if not (AReply.Diagnostics.ReadStatus in [rsIncompatible, rsDamaged]) then
    begin
      AReply.Diagnostics.ReadStatus := AClouds.ReadStatus;
    end;
  end;
end;

function StepCloudLimits(const ABase: TCloudLookupLimits;
  const AProbesUsed, AReadsUsed, ATransUsed: Integer;
  var ALimited: Boolean): TCloudLookupLimits;
begin
  Result := ABase;
  if not ABase.Enabled then
  begin
    Exit;
  end;
  if ((ABase.Clouds > 0) and (AReadsUsed >= ABase.Clouds)) or
    ((ABase.Probes > 0) and (AProbesUsed >= ABase.Probes)) or
    ((ABase.Transitions > 0) and (ATransUsed >= ABase.Transitions)) then
  begin
    ALimited := True;
    Result.Enabled := False;
    Exit;
  end;
  if ABase.Clouds > 0 then
  begin
    Result.Clouds := ABase.Clouds - AReadsUsed;
  end;
  if ABase.Probes > 0 then
  begin
    Result.Probes := ABase.Probes - AProbesUsed;
  end;
  if ABase.Transitions > 0 then
  begin
    Result.Transitions := ABase.Transitions - ATransUsed;
  end;
end;

procedure ObserveRead(var AReply: TReplyGraph; const AActive: TActivation);
begin
  Inc(AReply.Reads, AActive.Reads);
  AReply.Diagnostics.LookupLimited := AReply.Diagnostics.LookupLimited or AActive.Limited;
  AReply.Diagnostics.LookupUnavailable :=
    AReply.Diagnostics.LookupUnavailable or AActive.Unavailable;
  if AActive.Unavailable and not
    (AReply.Diagnostics.ReadStatus in [rsIncompatible, rsDamaged]) then
  begin
    AReply.Diagnostics.ReadStatus := AActive.ReadStatus;
  end;
  ObserveCloudActivation(AReply, AActive.Clouds);
end;

function IslandPositionById(const AIslands: TMuseIslands;
  const AId: Cardinal): TIslandPosition;
var
  LIsland: TMuseIsland;
begin
  Result := Default(TIslandPosition);
  for LIsland in AIslands do
  begin
    if LIsland.Id = AId then
    begin
      Exit(LIsland.Position);
    end;
  end;
end;

procedure ApplyNodeCloudSignal(var ANode: TReplyNode;
  const ASignal: TCloudCandidateSignal);
begin
  ANode.CloudId := 0;
  ANode.PriorCloudId := 0;
  ANode.CloudDependencies := nil;
  if not ASignal.Matched then
  begin
    Exit;
  end;
  ANode.PriorCloudId := ASignal.FromCloudId;
  if ASignal.TargetCloudId <> 0 then
  begin
    ANode.CloudId := ASignal.TargetCloudId;
  end
  else
  begin
    ANode.CloudId := ASignal.FromCloudId;
  end;
  AppendCloudId(ANode.CloudDependencies, ASignal.FromCloudId, 64);
  AppendCloudId(ANode.CloudDependencies, ASignal.ConditionCloudId, 64);
  AppendCloudId(ANode.CloudDependencies, ASignal.TargetCloudId, 64);
end;

function NodeSeed(const ASeed: Cardinal; const AIndex: Integer): Cardinal;
begin
  Result := Cardinal((QWord(AIndex) * 2246822519 + ASeed) and $FFFFFFFF);
end;

function Available(const AActive: TActivation; const ACue: RawByteString;
  const AHistory, ADomain: TMuseSpans; const ARemaining: Integer;
  out AChoices: TPredictions; var ABudget: TGenerationBudget;
  out ATooLongScore: Double; const ACloudLookup: TCloudLookupLimits;
  const ACloudMask: TCloudMask; const AInitial: Boolean = True;
  const AInputLength: Integer = -1;
  const ATerminal: Integer = -1;
  const AAllowNonRootEmpty: Boolean = False): TGenerationReason;
var
  LItem: TPrediction;
  LItems: TPredictions;
  LCount: Integer;
  LTooLong: Boolean;
  LMissing: Boolean;
  LLocal: TMuseSpans;
  LLastCue: RawByteString;
  LTier: Integer;
  LEmptyTier: Integer;
  LIndex: Integer;
  LSkipMass: Double;
begin
  AChoices := nil;
  ATooLongScore := NegInfinity;
  LItems := PredictWithBackoff(AActive.Islands, ACue, AHistory, AInputLength);
  if ACloudLookup.Enabled and ACloudLookup.UseScoring and
    (Length(AActive.Clouds.Clouds) > 0) and (Length(LItems) > 0) then
  begin
    ApplyCloudScores(AActive.Islands, AActive.Clouds, Length(ACue),
      ACloudMask, ACloudLookup.UseSpatialBias, LItems);
  end;
  if Length(LItems) = 0 then
  begin
    if AActive.Limited then
    begin
      ABudget := gbLookup;
    end;
    Exit(FailureReason(AActive));
  end;
  LTooLong := False;
  LMissing := False;
  LCount := 0;
  LLocal := nil;
  LLastCue := '';
  LTier := -1;
  LEmptyTier := -1;
  for LIndex := 0 to High(LItems) do
  begin
    LItem := LItems[LIndex];
    if (LTier >= 0) and ((LItem.Link.Cue <> LItems[LTier].Link.Cue) or
      (LItem.Link.Given <> LItems[LTier].Link.Given)) then
    begin
      Break;
    end;
    if LItem.Link.Cue <> LLastCue then
    begin
      LLocal := OriginalDomain(AActive, LItem.Link.Cue);
      LLastCue := LItem.Link.Cue;
    end;
    if not ContainsValue(LLocal, LItem.Link.Value) or
      ((Length(ADomain) > 0) and not ContainsValue(ADomain, LItem.Link.Value)) then
    begin
      Continue;
    end;
    if not HasTarget(AActive, LItem.Link.Target) then
    begin
      LMissing := True;
      Continue;
    end;
    if (not AInitial) and (not AAllowNonRootEmpty) and
      (LItem.Link.Value = '') then
    begin
      LTier := LIndex;
      Continue;
    end;
    if (not AInitial) and (LItem.Link.Value = '') and (LTier < 0) then
    begin
      if (LEmptyTier >= 0) and ((LItem.Link.Cue <> LItems[LEmptyTier].Link.Cue) or
        (LItem.Link.Given <> LItems[LEmptyTier].Link.Given)) then
      begin
        Continue;
      end;
      LEmptyTier := LIndex;
    end;
    { The best reachable legal tier is fixed before testing byte and
      stop budgets. When non-root empty proposals are enabled, keep
      shorter non-empty backoff tiers reachable past an empty-only suffix. }
    if AInitial or (LItem.Link.Value <> '') then
    begin
      LTier := LIndex;
    end;
    if Length(LItem.Link.Value) > ARemaining then
    begin
      LTooLong := True;
      if ATerminal < 0 then
      begin
        LSkipMass := LItem.Probability *
          Max(LItem.StopChance, 1.0 - LItem.StopChance);
      end
      else
      begin
        LSkipMass := SegmentScore(LItem.Probability, LItem.StopChance,
          ATerminal <> 0);
      end;
      if LSkipMass > 0 then
      begin
        ATooLongScore := Max(ATooLongScore, Ln(LSkipMass));
      end;
      Continue;
    end;
    if LCount = Length(AChoices) then
    begin
      SetLength(AChoices, Max(8, 2 * LCount));
    end;
    AChoices[LCount] := LItem;
    Inc(LCount);
  end;
  SetLength(AChoices, LCount);
  if LCount > 0 then
  begin
    Exit(grComplete);
  end;
  if LMissing and (LTier < 0) then
  begin
    if AActive.Limited then
    begin
      ABudget := gbLookup;
    end;
    Exit(FailureReason(AActive));
  end;
  if LTooLong then
  begin
    ABudget := gbBytes;
    Exit(grBudget);
  end;
  Result := grContradiction;
end;

procedure AssignChoice(var ANode: TReplyNode; const AChoice: TPrediction);
begin
  ANode.Cue := AChoice.Link.Cue;
  ANode.Value := AChoice.Link.Value;
  ANode.Given := AChoice.Link.Given;
  ANode.Source := AChoice.Source;
  ANode.Target := AChoice.Link.Target;
  ANode.Strength := AChoice.Probability;
  ANode.StopChance := AChoice.StopChance;
  ANode.Open := False;
end;

function SameNodes(const ALeft, ARight: TReplyNodes): Boolean;
var
  LIndex: Integer;
  LSpan: Integer;
begin
  if Length(ALeft) <> Length(ARight) then
  begin
    Exit(False);
  end;
  for LIndex := 0 to High(ALeft) do
  begin
    if (ALeft[LIndex].Open <> ARight[LIndex].Open) or
      (ALeft[LIndex].Cue <> ARight[LIndex].Cue) or
      (ALeft[LIndex].Parent <> ARight[LIndex].Parent) or
      (ALeft[LIndex].Strength <> ARight[LIndex].Strength) or
      (ALeft[LIndex].StopChance <> ARight[LIndex].StopChance) or
      (Length(ALeft[LIndex].Domain) <> Length(ARight[LIndex].Domain)) or
      (ALeft[LIndex].Value <> ARight[LIndex].Value) or
      (ALeft[LIndex].Given <> ARight[LIndex].Given) or
      (ALeft[LIndex].Source <> ARight[LIndex].Source) or
      (ALeft[LIndex].Target <> ARight[LIndex].Target) or
      (ALeft[LIndex].CloudId <> ARight[LIndex].CloudId) or
      (ALeft[LIndex].PriorCloudId <> ARight[LIndex].PriorCloudId) then
    begin
      Exit(False);
    end;
    for LSpan := 0 to High(ALeft[LIndex].Domain) do
    begin
      if ALeft[LIndex].Domain[LSpan] <> ARight[LIndex].Domain[LSpan] then
      begin
        Exit(False);
      end;
    end;
  end;
  Result := True;
end;

procedure AppendOpen(var ANodes: TReplyNodes);
var
  LIndex: Integer;
begin
  LIndex := Length(ANodes);
  SetLength(ANodes, LIndex + 1);
  ANodes[LIndex].Parent := LIndex - 1;
  ANodes[LIndex].Open := True;
end;

type
  TCloudStateKey = record
    CloudId: Cardinal;
    StepPos: Word;
  end;

  TProposal = record
    Node: TReplyNode;
    Text: RawByteString;
    LogScore: Double;
    OwnerValid: Boolean;
    CloudValid: Boolean;
    CloudTarget: Cardinal;
    CloudStepPos: Word;
    CloudIsSequence: Boolean;
    CloudHard: Boolean;
  end;
  TProposals = array of TProposal;

function MakeCloudStateKey(const ACloudId: Cardinal;
  const AStepPos: Word = 0): TCloudStateKey; inline;
begin
  Result.CloudId := ACloudId;
  if ACloudId = 0 then
  begin
    Result.StepPos := 0;
  end
  else
  begin
    Result.StepPos := AStepPos;
  end;
end;

function SameCloudStateKey(const ALeft, ARight: TCloudStateKey): Boolean; inline;
begin
  Result := (ALeft.CloudId = ARight.CloudId) and
    (ALeft.StepPos = ARight.StepPos);
end;

function HasTailBytes(const AText, ATail: RawByteString): Boolean;
begin
  Result := (Length(ATail) > 0) and (Length(ATail) <= Length(AText)) and
    CompareMem(@AText[Length(AText) - Length(ATail) + 1], @ATail[1],
    Length(ATail));
end;

function ByteMaskHas(const AMask: TByteMask256; const AByte: Byte): Boolean; inline;
begin
  Result := ((AMask[AByte shr 6] shr (AByte and 63)) and 1) <> 0;
end;

function ContainsCloudId(const AIds: TCloudIds; const AId: Cardinal): Boolean;
var
  LIndex: Integer;
begin
  if AId = 0 then
  begin
    Exit(False);
  end;
  for LIndex := 0 to High(AIds) do
  begin
    if AIds[LIndex] = AId then
    begin
      Exit(True);
    end;
  end;
  Result := False;
end;

function AppendUniqueCloudIds(var ATarget: TCloudIds;
  const ASource: TCloudIds): Boolean;
var
  LIndex: Integer;
begin
  Result := False;
  for LIndex := 0 to High(ASource) do
  begin
    if (ASource[LIndex] <> 0) and not ContainsCloudId(ATarget, ASource[LIndex]) then
    begin
      SetLength(ATarget, Length(ATarget) + 1);
      ATarget[High(ATarget)] := ASource[LIndex];
      Result := True;
    end;
  end;
end;

function PolicyHasWinnerProviders(const APolicy: TStopPolicy): Boolean;
var
  LIndex: Integer;
begin
  for LIndex := 0 to APolicy.Count - 1 do
  begin
    if APolicy.IsBoundaryProvider(LIndex) then
    begin
      Exit(True);
    end;
  end;
  Result := False;
end;

function PolicyKeepsPrefixFlux(const APolicy: TStopPolicy): Boolean;
var
  LIndex: Integer;
begin
  for LIndex := 0 to APolicy.Count - 1 do
  begin
    if APolicy.IsPrefixFluxProvider(LIndex) then
    begin
      Exit(True);
    end;
  end;
  Result := False;
end;

function PolicyCanEmitHardDirectives(const APolicy: TStopPolicy): Boolean;
begin
  Result := (not APolicy.AllowSoftDirectives) and
    PolicyHasWinnerProviders(APolicy);
end;

function RegionsContainAnyCloud(const ARegions: TTrustRegions;
  const AExclude: TCloudIds): Boolean;
var
  LRegion: TTrustRegion;
begin
  if Length(AExclude) = 0 then
  begin
    Exit(False);
  end;
  for LRegion in ARegions do
  begin
    if (LRegion.Kind in [trCloud, trHistoryCloud]) and
      ContainsCloudId(AExclude, LRegion.Id) then
    begin
      Exit(True);
    end;
  end;
  Result := False;
end;

function ActiveCloudsHasVacuum(const AClouds: TStopCloudEvidences): Boolean;
var
  LIndex: Integer;
begin
  for LIndex := 0 to High(AClouds) do
  begin
    if AClouds[LIndex].HasVacuumLink then
    begin
      Exit(True);
    end;
  end;
  Result := False;
end;

function ActiveCloudsHasVacuumOrAccept(const AClouds: TStopCloudEvidences;
  const AIsRoot: Boolean): Boolean;
var
  LIndex: Integer;
begin
  for LIndex := 0 to High(AClouds) do
  begin
    if AClouds[LIndex].HasVacuumLink or (AClouds[LIndex].AcceptSupport > 0) or
      (AIsRoot and (AClouds[LIndex].EmptyAcceptSupport > 0)) then
    begin
      Exit(True);
    end;
  end;
  Result := False;
end;

function ActiveCloudsHasEmptyAccept(const AClouds: TStopCloudEvidences): Boolean;
var
  LIndex: Integer;
begin
  for LIndex := 0 to High(AClouds) do
  begin
    if AClouds[LIndex].EmptyAcceptSupport > 0 then
    begin
      Exit(True);
    end;
  end;
  Result := False;
end;

procedure StripPreEmissionBoundaryEvidence(var AStep: TStopStep;
  const AKeepFluxForBia: Boolean);
var
  LIndex: Integer;
begin
  { Pre-emission LPrefix boundary evidence governs stopping AT LPrefix
    (Phase 1), not stopping AFTER LPrefix + Value (Phase 2). Preserve
    Choice/Signal/GlobalCue/RevTotals for Learned/Cloud/Bia/PID-Path-B,
    and preserve Petri Obligation/CloudId lineage without LPrefix AcceptSupport. }
  AStep.SourceIslandFluxLegacy := True;
  AStep.LookupLimited := False;
  if not AKeepFluxForBia then
  begin
    AStep.SourceIslandFlux := Default(TKirchhoffFlux);
    AStep.SourceIslandFlux.InFlux := 1;
    AStep.SourceIslandFlux.LeakFlux := 1;
    AStep.SourceLoadedSupportSum := 0;
  end;
  AStep.SourceIslandGlue := Default(TFragmentGlueFlux);
  { Neutral mask (Total=2, Eof=1, Pop=1) keeps NegativeSpaceStopProvider
    strictly abstaining (nsNeutral, Confidence=0) on non-empty transitions
    instead of applying LPrefix's pre-emission ProhibitStop to LPrefix + Value. }
  AStep.SourceIslandNegSpace := Default(TNegativeSpaceMask);
  AStep.SourceIslandNegSpace.TotalExposures := 2;
  AStep.SourceIslandNegSpace.EofExposures := 1;
  AStep.SourceIslandNegSpace.SeenFollowers[0] := QWord(1);
  AStep.HasConditionedCue := False;
  AStep.ConditionedCueLink := Default(TIslandLink);
  AStep.ConditionedCueStop := 0;
  AStep.ConditionedCueCont := 0;
  if Length(AStep.ActiveClouds) > 0 then
  begin
    AStep.ActiveClouds := Copy(AStep.ActiveClouds);
    for LIndex := 0 to High(AStep.ActiveClouds) do
    begin
      AStep.ActiveClouds[LIndex].Flux := Default(TKirchhoffFlux);
      AStep.ActiveClouds[LIndex].AcceptSupport := 0;
      AStep.ActiveClouds[LIndex].EmptyAcceptSupport := 0;
      AStep.ActiveClouds[LIndex].HasVacuumLink := False;
      AStep.ActiveClouds[LIndex].VacuumHard := False;
      AStep.ActiveClouds[LIndex].VacuumConditioned := False;
      AStep.ActiveClouds[LIndex].VacuumWeight := 0;
      AStep.ActiveClouds[LIndex].VacuumSupport := 0;
      AStep.ActiveClouds[LIndex].VacuumConflict := 0;
      AStep.ActiveClouds[LIndex].VacuumTrials := 0;
      AStep.ActiveClouds[LIndex].VacuumPid := Default(TPidContingency);
      AStep.ActiveClouds[LIndex].HasCondLink := False;
      AStep.ActiveClouds[LIndex].CondLinkHard := False;
      AStep.ActiveClouds[LIndex].CondLinkConditioned := False;
      AStep.ActiveClouds[LIndex].CondLinkSupport := 0;
      AStep.ActiveClouds[LIndex].CondLinkConflict := 0;
      AStep.ActiveClouds[LIndex].CondLinkTrials := 0;
      AStep.ActiveClouds[LIndex].CondLinkPid := Default(TPidContingency);
      AStep.ActiveClouds[LIndex].HasNegSpace := False;
      AStep.ActiveClouds[LIndex].NegSpaceFlags := 0;
      AStep.ActiveClouds[LIndex].NegSpace := Default(TNegativeSpaceMask);
    end;
  end;
end;

function HasBoundaryStopVote(const APolicy: TStopPolicy;
  const ADecision: TStopDecision): Boolean;
var
  LIndex: Integer;
begin
  for LIndex := 0 to Min(APolicy.Count - 1, High(ADecision.Votes)) do
  begin
    if APolicy.IsBoundaryProvider(LIndex) and
      (ADecision.Votes[LIndex].Confidence > 0) and
      (ADecision.Votes[LIndex].StopChance > 0.5) then
    begin
      Exit(True);
    end;
  end;
  Result := False;
end;

function BudgetVoidIsExtent(const APolicy: TStopPolicy;
  const ADecision: TStopDecision;
  const ALookupLimited, ACloudLimited: Boolean): Boolean;
var
  LIndex: Integer;
  LName: String;
begin
  Result := False;
  for LIndex := 0 to Min(APolicy.Count - 1, High(ADecision.Votes)) do
  begin
    if ADecision.Votes[LIndex].Directive = sdVoidBudget then
    begin
      LName := APolicy.ProviderName(LIndex);
      if (not ADecision.Votes[LIndex].HasObservability) and
        ((LName = 'petri') or (Pos('petri@', LName) = 1)) then
      begin
        Exit(True);
      end;
    end;
  end;
  if ALookupLimited or ACloudLimited then
  begin
    Result := False;
  end;
end;

procedure PopulateSourceIslandEvidence(const AActive: TActivation;
  const ASourceId: Cardinal; const ACue: RawByteString; var AStep: TStopStep);
var
  LIsland: TMuseIsland;
  LLink: TIslandLink;
  LStops: Int64;
begin
  AStep.SourceIslandFlux := Default(TKirchhoffFlux);
  AStep.SourceIslandGlue := Default(TFragmentGlueFlux);
  AStep.SourceIslandFluxLegacy := False;
  AStep.SourceLoadedSupportSum := 0;
  AStep.SourceIslandNegSpace := Default(TNegativeSpaceMask);
  AStep.GlobalCueStop := 0;
  AStep.GlobalCueCont := 0;
  for LIsland in AActive.Islands do
  begin
    if LIsland.Id = ASourceId then
    begin
      AStep.SourceIslandFlux := LIsland.Flux;
      AStep.SourceIslandGlue := LIsland.Glue;
      AStep.SourceIslandFluxLegacy := LIsland.FluxLegacySynthesized;
      AStep.SourceIslandNegSpace := LIsland.NegSpace;
      for LLink in LIsland.Links do
      begin
        if (LLink.Value <> '') and (LLink.Support > 0) and
          HasTarget(AActive, LLink.Target) then
        begin
          Inc(AStep.SourceLoadedSupportSum, LLink.Support);
        end;
      end;
    end;
    for LLink in LIsland.Links do
    begin
      if (LLink.Cue = ACue) and (LLink.Given = '') and (LLink.Support > 0) then
      begin
        LStops := Max(Int64(0), Min(LLink.Support, LLink.Stops));
        Inc(AStep.GlobalCueStop, LStops);
        Inc(AStep.GlobalCueCont, LLink.Support - LStops);
      end;
    end;
  end;
end;

procedure PopulateConditionedCueEvidence(const AActive: TActivation;
  const AAllPreds: TPredictions; var AStep: TStopStep);
var
  LBest: TPrediction;
  LBestAtPrefixStops: Int64;
  LBestCont: Int64;
  LBestPureShift: Boolean;
  LBestStop: Int64;
  LCandCont: Int64;
  LCandPureShift: Boolean;
  LCandStop: Int64;
  LHasBest: Boolean;
  LIsland: TMuseIsland;
  LLink: TIslandLink;
  LPred: TPrediction;
  LStops: Int64;
  LBetter: Boolean;

  procedure SumCueGlobal(const ACue: RawByteString;
    out AStopSum, AContSum: Int64);
  var
    LCont1: Int64;
    LContLong: Int64;
  begin
    AStopSum := 0;
    AContSum := 0;
    LCont1 := 0;
    LContLong := 0;
    for LIsland in AActive.Islands do
    begin
      for LLink in LIsland.Links do
      begin
        if (LLink.Cue = ACue) and (LLink.Given = '') and
          (LLink.Support > 0) then
        begin
          if LLink.Value = '' then
          begin
            Inc(AStopSum, LLink.Support);
          end
          else if Length(LLink.Value) = 1 then
          begin
            Inc(LCont1, LLink.Support);
          end
          else
          begin
            Inc(LContLong, LLink.Support);
          end;
        end;
      end;
    end;
    if LCont1 > 0 then
    begin
      AContSum := LCont1;
    end
    else
    begin
      AContSum := LContLong;
    end;
  end;

begin
  AStep.HasConditionedCue := False;
  AStep.ConditionedCueLink := Default(TIslandLink);
  AStep.ConditionedCueStop := 0;
  AStep.ConditionedCueCont := 0;
  if Length(AAllPreds) = 0 then
  begin
    Exit;
  end;
  LHasBest := False;
  LBest := Default(TPrediction);
  LBestAtPrefixStops := 0;
  LBestStop := 0;
  LBestCont := 0;
  LBestPureShift := False;
  for LPred in AAllPreds do
  begin
    if (LPred.Link.Given = '') or (LPred.Link.Support <= 0) or
      (LPred.Link.Conflict < 0) or not HasTarget(AActive, LPred.Link.Target) then
    begin
      Continue;
    end;
    SumCueGlobal(LPred.Link.Cue, LCandStop, LCandCont);
    if LPred.Link.Value = '' then
    begin
      { Phase 1 AT LPrefix: empty link stops AT LPrefix. }
      LStops := LPred.Link.Support;
    end
    else
    begin
      { Phase 1 AT LPrefix: non-empty link continues PAST LPrefix. }
      LStops := 0;
    end;
    LCandPureShift := (LPred.Link.Conflict = 0) and
      (((LStops = LPred.Link.Support) and (LCandCont > 0)) or
      ((LStops = 0) and (LCandStop > 0)));
    if not LHasBest then
    begin
      LBetter := True;
    end
    else if LCandPureShift <> LBestPureShift then
    begin
      LBetter := LCandPureShift;
    end
    else if (LPred.Link.Conflict = 0) <> (LBest.Link.Conflict = 0) then
    begin
      LBetter := LPred.Link.Conflict = 0;
    end
    else if LPred.Link.Support <> LBest.Link.Support then
    begin
      LBetter := LPred.Link.Support > LBest.Link.Support;
    end
    else if LPred.Preference <> LBest.Preference then
    begin
      LBetter := LPred.Preference > LBest.Preference;
    end
    else if Length(LPred.Link.Cue) <> Length(LBest.Link.Cue) then
    begin
      LBetter := Length(LPred.Link.Cue) > Length(LBest.Link.Cue);
    end
    else
    begin
      LBetter := Length(LPred.Link.Given) > Length(LBest.Link.Given);
    end;
    if LBetter then
    begin
      LBest := LPred;
      LBestAtPrefixStops := LStops;
      LBestStop := LCandStop;
      LBestCont := LCandCont;
      LBestPureShift := LCandPureShift;
      LHasBest := True;
    end;
  end;
  if LHasBest then
  begin
    AStep.HasConditionedCue := True;
    AStep.ConditionedCueLink := LBest.Link;
    AStep.ConditionedCueLink.Stops := LBestAtPrefixStops;
    AStep.ConditionedCueStop := LBestStop;
    AStep.ConditionedCueCont := LBestCont;
  end;
end;

function BetterStopCloudLink(const ACandidate, ACurrent: TCloudLink;
  const AHasCurrent: Boolean): Boolean;
var
  LCandCond: Boolean;
  LCurrCond: Boolean;
begin
  if not AHasCurrent then
  begin
    Exit(True);
  end;
  if ACandidate.Hard <> ACurrent.Hard then
  begin
    Exit(ACandidate.Hard);
  end;
  LCandCond := ACandidate.ConditionCloud <> 0;
  LCurrCond := ACurrent.ConditionCloud <> 0;
  if LCandCond <> LCurrCond then
  begin
    Exit(LCandCond);
  end;
  if ACandidate.Weight <> ACurrent.Weight then
  begin
    Exit(ACandidate.Weight > ACurrent.Weight);
  end;
  if ACandidate.Support <> ACurrent.Support then
  begin
    Exit(ACandidate.Support > ACurrent.Support);
  end;
  Result := ACandidate.Conflict < ACurrent.Conflict;
end;

function CloudConditionMatches(const AHypotheses: TCloudHypotheses;
  const AHyp: TCloudHypothesis; const ALink: TCloudLink;
  const AIsCursorComplete, AIsHistoryComplete: Boolean): Boolean;
var
  LCondHyp: TCloudHypothesis;
  LGap: Integer;
begin
  Result := False;
  if ALink.ConditionCloud = 0 then
  begin
    if AIsCursorComplete then
    begin
      Exit(True);
    end;
    if AIsHistoryComplete and (ALink.Scope = clsHistory) then
    begin
      Exit(True);
    end;
    Exit;
  end;
  if not AIsCursorComplete then
  begin
    Exit;
  end;
  for LCondHyp in AHypotheses do
  begin
    if (LCondHyp.CloudId <> ALink.ConditionCloud) or not LCondHyp.Complete then
    begin
      Continue;
    end;
    if ALink.Scope = clsPrompt then
    begin
      if (LCondHyp.Cause in [ccPrompt, ccOutput]) and
        (LCondHyp.EndOffset <= AHyp.EndOffset - AHyp.MatchedBytes) then
      begin
        LGap := (AHyp.EndOffset - AHyp.MatchedBytes) - LCondHyp.EndOffset;
        if (LGap >= 0) and ((ALink.MaxDistance = 0) or
          (LGap <= Max(64, ALink.MaxDistance * 2))) then
        begin
          Exit(True);
        end;
      end;
    end
    else if LCondHyp.Cause = ccHistory then
    begin
      Exit(True);
    end;
  end;
end;

function BuildActiveCloudEvidences(const AActive: TActivation;
  const APrefix, APrompt: RawByteString; const ADepth, APrevStreamLen: Integer;
  const ASourceIsland: Cardinal; const ACue: RawByteString;
  const AMask: TCloudMask): TStopCloudEvidences;
var
  LBestCond: TCloudLink;
  LBestNeg: TCloudNegativeSpace;
  LBestNegExact: Boolean;
  LBestVac: TCloudLink;
  LCloud: TMuseCloud;
  LCloudIdx: Integer;
  LCount: Integer;
  LEv: TStopCloudEvidence;
  LHasBestCond: Boolean;
  LHasBestNeg: Boolean;
  LHasBestVac: Boolean;
  LHyp: TCloudHypothesis;
  LIsCursorComplete: Boolean;
  LIsCursorIncomplete: Boolean;
  LIsHistoryComplete: Boolean;
  LIsNewComplete: Boolean;
  LLink: TCloudLink;
  LNegExact: Boolean;
  LNegBetter: Boolean;
  LNS: TCloudNegativeSpace;
  LOblig: TCloudObligation;
  LObligCount: Integer;
  LOrder: array of Integer;
  LPromptLen: Integer;
  LStreamLen: Integer;
  I: Integer;
  J: Integer;
  LKey: Integer;

  function HypRank(const AIndex: Integer): Integer;
  var
    LH: TCloudHypothesis;
  begin
    LH := AActive.Clouds.Hypotheses[AIndex];
    if LH.Complete and (LH.Cause = ccHistory) then
    begin
      Exit(0);
    end;
    if LH.Complete then
    begin
      Exit(1);
    end;
    Result := 2;
  end;

  function HypComesBefore(const ALeft, ARight: Integer): Boolean;
  var
    LLeftRank: Integer;
    LRightRank: Integer;
  begin
    LLeftRank := HypRank(ALeft);
    LRightRank := HypRank(ARight);
    if LLeftRank <> LRightRank then
    begin
      Exit(LLeftRank < LRightRank);
    end;
    if LLeftRank = 1 then
    begin
      if AActive.Clouds.Hypotheses[ALeft].EndOffset <>
        AActive.Clouds.Hypotheses[ARight].EndOffset then
      begin
        Exit(AActive.Clouds.Hypotheses[ALeft].EndOffset <
          AActive.Clouds.Hypotheses[ARight].EndOffset);
      end;
    end;
    Result := ALeft < ARight;
  end;

  function FindCloudIndex(const ACloudId: Cardinal): Integer;
  var
    K: Integer;
  begin
    for K := 0 to High(AActive.Clouds.Clouds) do
    begin
      if AActive.Clouds.Clouds[K].Id = ACloudId then
      begin
        Exit(K);
      end;
    end;
    Result := -1;
  end;

begin
  Result := nil;
  if (Length(AActive.Clouds.Clouds) = 0) or
    (Length(AActive.Clouds.Hypotheses) = 0) then
  begin
    Exit;
  end;
  LStreamLen := Length(APrefix);
  LPromptLen := Length(APrompt);
  SetLength(LOrder, Length(AActive.Clouds.Hypotheses));
  for I := 0 to High(LOrder) do
  begin
    LOrder[I] := I;
  end;
  for I := 1 to High(LOrder) do
  begin
    LKey := LOrder[I];
    J := I - 1;
    while (J >= 0) and HypComesBefore(LKey, LOrder[J]) do
    begin
      LOrder[J + 1] := LOrder[J];
      Dec(J);
    end;
    LOrder[J + 1] := LKey;
  end;
  LCount := 0;
  SetLength(Result, Length(LOrder));
  for I := 0 to High(LOrder) do
  begin
    LHyp := AActive.Clouds.Hypotheses[LOrder[I]];
    LCloudIdx := FindCloudIndex(LHyp.CloudId);
    if LCloudIdx < 0 then
    begin
      Continue;
    end;
    LCloud := AActive.Clouds.Clouds[LCloudIdx];
    LIsCursorComplete := LHyp.Complete and (LHyp.Cause in [ccPrompt, ccOutput]) and
      (LHyp.EndOffset = LStreamLen);
    LIsHistoryComplete := LHyp.Complete and (LHyp.Cause = ccHistory);
    LIsNewComplete := LHyp.Complete and ((ADepth = 0) or
      ((LHyp.Cause in [ccPrompt, ccOutput]) and
      (LHyp.EndOffset > APrevStreamLen) and (LHyp.EndOffset <= LStreamLen)));
    LIsCursorIncomplete := (not LHyp.Complete) and
      (LHyp.Cause in [ccPrompt, ccOutput]) and
      (LHyp.EndOffset = LStreamLen) and (LHyp.MatchedBytes > 0);
    if (not LHyp.Complete) and (not LIsCursorIncomplete) then
    begin
      Continue;
    end;
    LEv := Default(TStopCloudEvidence);
    LEv.CloudId := LCloud.Id;
    LEv.Kind := LCloud.Kind;
    LEv.Complete := LHyp.Complete;
    LEv.Cause := LHyp.Cause;
    if (ADepth > 0) and (LHyp.Cause = ccPrompt) and
      (LHyp.EndOffset > LPromptLen) then
    begin
      LEv.Cause := ccOutput;
    end;
    LEv.CloudStop := LCloud.CloudStop;
    LEv.CloudCont := LCloud.CloudCont;
    if LIsCursorComplete then
    begin
      LEv.Flux := LCloud.Flux;
      LEv.AcceptSupport := LCloud.AcceptSupport;
      LEv.EmptyAcceptSupport := LCloud.EmptyAcceptSupport;
    end;
    if LIsCursorComplete or LIsHistoryComplete then
    begin
      LHasBestVac := False;
      LBestVac := Default(TCloudLink);
      LHasBestCond := False;
      LBestCond := Default(TCloudLink);
      for LLink in LCloud.Links do
      begin
        if (LLink.Support <= 0) or (LLink.Conflict < 0) or
          CloudLinkMasked(LCloud.Id, LLink, AMask) then
        begin
          Continue;
        end;
        if not CloudConditionMatches(AActive.Clouds.Hypotheses, LHyp, LLink,
          LIsCursorComplete, LIsHistoryComplete) then
        begin
          Continue;
        end;
        if LLink.TargetKind = tkVacuum then
        begin
          if BetterStopCloudLink(LLink, LBestVac, LHasBestVac) then
          begin
            LBestVac := LLink;
            LHasBestVac := True;
          end;
        end
        else if BetterStopCloudLink(LLink, LBestCond, LHasBestCond) then
        begin
          LBestCond := LLink;
          LHasBestCond := True;
        end;
      end;
      if LHasBestVac then
      begin
        LEv.HasVacuumLink := True;
        LEv.VacuumHard := LBestVac.Hard;
        LEv.VacuumConditioned := LBestVac.ConditionCloud <> 0;
        LEv.VacuumScope := LBestVac.Scope;
        LEv.VacuumWeight := LBestVac.Weight;
        LEv.VacuumSupport := LBestVac.Support;
        LEv.VacuumConflict := LBestVac.Conflict;
        LEv.VacuumTrials := LBestVac.Trials;
        LEv.VacuumPid := LBestVac.Pid;
        if (LEv.Flux.InFlux = 0) and LIsHistoryComplete then
        begin
          LEv.Flux := LCloud.Flux;
        end;
        if (LEv.Flux.InFlux = 0) and
          ((LBestVac.SinkFlux > 0) or (LBestVac.LeakFlux > 0)) then
        begin
          LEv.Flux.SinkFlux := LBestVac.SinkFlux;
          LEv.Flux.LeakFlux := LBestVac.LeakFlux;
          LEv.Flux.InFlux := LBestVac.SinkFlux + LBestVac.LeakFlux;
        end;
      end;
      if LHasBestCond then
      begin
        LEv.HasCondLink := True;
        LEv.CondLinkHard := LBestCond.Hard;
        LEv.CondLinkConditioned := LBestCond.ConditionCloud <> 0;
        LEv.CondLinkScope := LBestCond.Scope;
        LEv.CondLinkSupport := LBestCond.Support;
        LEv.CondLinkConflict := LBestCond.Conflict;
        LEv.CondLinkTrials := LBestCond.Trials;
        LEv.CondLinkPid := LBestCond.Pid;
        if (LEv.Flux.InFlux = 0) and LIsHistoryComplete then
        begin
          LEv.Flux := LCloud.Flux;
        end;
      end;
    end;
    if LHyp.Complete then
    begin
      LHasBestNeg := False;
      LBestNegExact := False;
      LBestNeg := Default(TCloudNegativeSpace);
      for LNS in LCloud.NegSpaces do
      begin
        if (((AMask.FromCloudId <> 0) and (AMask.FromCloudId = LCloud.Id) and
          (AMask.ConditionCloudId = 0)) or
          ((LNS.Scope = clsHistory) and (AMask.ConditionCloudId <> 0) and
          (AMask.ConditionCloudId = LCloud.Id))) and
          ((AMask.ToCloudId = 0) or (AMask.ToCloudId = LNS.TargetIsland)) then
        begin
          Continue;
        end;
        if ((LNS.Scope = clsHistory) and (LHyp.Cause <> ccHistory)) or
          ((LNS.Scope = clsPrompt) and
          (not (LHyp.Cause in [ccPrompt, ccOutput]) or
          (LHyp.EndOffset > LStreamLen))) then
        begin
          Continue;
        end;
        if (ASourceIsland = 0) or (LNS.TargetIsland <> ASourceIsland) then
        begin
          Continue;
        end;
        LNegExact := (LNS.TargetSpan = ACue);
        if (not LNegExact) and (LNS.TargetSpan <> '') and
          not HasTailBytes(APrefix, LNS.TargetSpan) then
        begin
          Continue;
        end;
        if not LHasBestNeg then
        begin
          LNegBetter := True;
        end
        else if LNegExact <> LBestNegExact then
        begin
          LNegBetter := LNegExact;
        end
        else if Length(LNS.TargetSpan) <> Length(LBestNeg.TargetSpan) then
        begin
          LNegBetter := Length(LNS.TargetSpan) > Length(LBestNeg.TargetSpan);
        end
        else if ((LNS.Flags and CNegSpaceFlagValidatedLocal) <> 0) <>
          ((LBestNeg.Flags and CNegSpaceFlagValidatedLocal) <> 0) then
        begin
          LNegBetter := (LNS.Flags and CNegSpaceFlagValidatedLocal) <> 0;
        end
        else
        begin
          LNegBetter := LNS.Mask.TotalExposures > LBestNeg.Mask.TotalExposures;
        end;
        if LNegBetter then
        begin
          LBestNeg := LNS;
          LBestNegExact := LNegExact;
          LHasBestNeg := True;
        end;
      end;
      if LHasBestNeg then
      begin
        LEv.HasNegSpace := True;
        LEv.NegSpaceFlags := LBestNeg.Flags;
        LEv.NegSpace := LBestNeg.Mask;
      end;
      if LIsNewComplete and (Length(LCloud.Obligations) > 0) then
      begin
        SetLength(LEv.Obligations, Length(LCloud.Obligations));
        LObligCount := 0;
        for LOblig in LCloud.Obligations do
        begin
          if (((AMask.FromCloudId <> 0) and (AMask.FromCloudId = LCloud.Id) and
            (AMask.ConditionCloudId = 0)) or
            ((LHyp.Cause = ccHistory) and (AMask.ConditionCloudId <> 0) and
            (AMask.ConditionCloudId = LCloud.Id))) and
            ((AMask.ToCloudId = 0) or
            (AMask.ToCloudId = LOblig.TargetCloudId)) then
          begin
            Continue;
          end;
          LEv.Obligations[LObligCount] := LOblig;
          Inc(LObligCount);
        end;
        SetLength(LEv.Obligations, LObligCount);
      end;
    end;
    if LIsNewComplete or LIsCursorIncomplete or LEv.HasVacuumLink or
      LEv.HasCondLink or LEv.HasNegSpace then
    begin
      if LEv.HasVacuumLink and LEv.VacuumHard and
        LEv.HasCondLink and LEv.CondLinkHard then
      begin
        { Emit simultaneous hard vacuum and hard continuation links as separate
          evidence entries so stateless vacuum/PID providers detect same-cloud
          conflicts cleanly without double-counting flux or obligations. }
        if LCount + 2 > Length(Result) then
        begin
          SetLength(Result, LCount + 2);
        end;
        Result[LCount] := LEv;
        Result[LCount].HasCondLink := False;
        Result[LCount].CondLinkHard := False;
        Result[LCount].CondLinkConditioned := False;
        Result[LCount].CondLinkSupport := 0;
        Result[LCount].CondLinkConflict := 0;
        Result[LCount].CondLinkTrials := 0;
        Result[LCount].CondLinkPid := Default(TPidContingency);
        Inc(LCount);
        Result[LCount] := Default(TStopCloudEvidence);
        Result[LCount].CloudId := LEv.CloudId;
        Result[LCount].Kind := LEv.Kind;
        Result[LCount].Complete := LEv.Complete;
        Result[LCount].Cause := LEv.Cause;
        Result[LCount].CloudStop := LEv.CloudStop;
        Result[LCount].CloudCont := LEv.CloudCont;
        Result[LCount].HasCondLink := True;
        Result[LCount].CondLinkHard := LEv.CondLinkHard;
        Result[LCount].CondLinkConditioned := LEv.CondLinkConditioned;
        Result[LCount].CondLinkScope := LEv.CondLinkScope;
        Result[LCount].CondLinkSupport := LEv.CondLinkSupport;
        Result[LCount].CondLinkConflict := LEv.CondLinkConflict;
        Result[LCount].CondLinkTrials := LEv.CondLinkTrials;
        Result[LCount].CondLinkPid := LEv.CondLinkPid;
        Inc(LCount);
      end
      else
      begin
        if LCount >= Length(Result) then
        begin
          SetLength(Result, LCount + 1);
        end;
        Result[LCount] := LEv;
        Inc(LCount);
      end;
    end;
  end;
  SetLength(Result, LCount);
end;

function HasActiveRunEvidence(const AActive: TActivation;
  const AFullText, AValue, ARun: RawByteString): Boolean;
var
  LCloud: TMuseCloud;
  LCov: RawByteString;
  LHyp: TCloudHypothesis;
  LIsland: TMuseIsland;
  LLink: TIslandLink;
  LSpan: RawByteString;
  LStreamEnd: Integer;
  LTrans: RawByteString;
begin
  Result := False;
  if (ARun = '') or not HasTailBytes(AFullText, ARun) then
  begin
    Exit;
  end;
  for LIsland in AActive.Islands do
  begin
    for LSpan in LIsland.Spans do
    begin
      if (Length(LSpan) >= Length(ARun)) and HasTailBytes(AFullText, LSpan) then
      begin
        Exit(True);
      end;
    end;
    for LLink in LIsland.Links do
    begin
      if (LLink.Support > 0) and
        (Length(LLink.Cue) + Length(LLink.Value) >= Length(ARun)) then
      begin
        LTrans := LLink.Cue + LLink.Value;
        if HasTailBytes(AFullText, LTrans) then
        begin
          Exit(True);
        end;
      end;
    end;
  end;
  LStreamEnd := Length(AFullText) - Length(AValue);
  for LHyp in AActive.Clouds.Hypotheses do
  begin
    if not (LHyp.Cause in [ccPrompt, ccOutput]) or
      (LHyp.EndOffset <> LStreamEnd) or (LHyp.MatchedBytes <= 0) then
    begin
      Continue;
    end;
    for LCloud in AActive.Clouds.Clouds do
    begin
      if (LCloud.Id = LHyp.CloudId) and
        (LCloud.Kind in [ckSequence, ckHybrid]) and
        (Length(LCloud.Sequence) >= LHyp.MatchedBytes + Length(AValue)) and
        (Copy(LCloud.Sequence, LHyp.MatchedBytes + 1, Length(AValue)) = AValue) then
      begin
        LCov := Copy(LCloud.Sequence, 1, LHyp.MatchedBytes + Length(AValue));
        if (Length(LCov) >= Length(ARun)) and HasTailBytes(LCov, ARun) then
        begin
          Exit(True);
        end;
      end;
    end;
  end;
  for LCloud in AActive.Clouds.Clouds do
  begin
    if (LCloud.Kind in [ckSequence, ckHybrid]) and
      (Length(LCloud.Sequence) >= Length(ARun)) and
      HasTailBytes(AFullText, LCloud.Sequence) then
    begin
      Exit(True);
    end;
  end;
end;

function HasUngroundedCycle(const AActive: TActivation;
  const AFullText, AOutputText: RawByteString; const ANode: TReplyNode;
  const ASignal: TCloudCandidateSignal; const AMaxSpan: Integer;
  out ACycleLen: Integer; const AGroundPromptRuns: Boolean = False): Boolean;
var
  LCopies: Integer;
  LFullLen: Integer;
  LGroundLen: Integer;
  LMaxCue: Integer;
  LMaxPeriod: Integer;
  LMinCopies: Integer;
  LOffset: Integer;
  LOutCopies: Integer;
  LOutLen: Integer;
  LPeriod: Integer;
  LPromptCopies: Integer;
  LPromptLen: Integer;
  LRun: RawByteString;
  LRunLen: Integer;
  LTailPos: Integer;
begin
  Result := False;
  ACycleLen := 0;
  LFullLen := Length(AFullText);
  LOutLen := Length(AOutputText);
  if (LOutLen < 2) or (Length(ANode.Value) = 0) then
  begin
    Exit;
  end;
  LMaxCue := Max(1, AMaxSpan - Length(ANode.Value));
  LPromptLen := LFullLen - LOutLen;
  LMaxPeriod := Min(24, Min(LOutLen, LFullLen div 2));
  for LPeriod := 1 to LMaxPeriod do
  begin
    if LPeriod = 1 then
    begin
      LMinCopies := 4;
    end
    else if LPeriod = 2 then
    begin
      LMinCopies := 3;
    end
    else
    begin
      LMinCopies := 2;
    end;
    if (LMinCopies * LPeriod > LFullLen) or
      (Length(ANode.Value) >= LMinCopies * LPeriod) then
    begin
      Continue;
    end;
    LTailPos := LFullLen - LPeriod + 1;
    LCopies := 1;
    LOffset := LTailPos - LPeriod;
    while (LOffset >= 1) and
      CompareMem(@AFullText[LOffset], @AFullText[LTailPos], LPeriod) do
    begin
      Inc(LCopies);
      Dec(LOffset, LPeriod);
    end;
    if LCopies < LMinCopies then
    begin
      Continue;
    end;
    if AGroundPromptRuns then
    begin
      if LPeriod = 1 then
      begin
        LGroundLen := Min(Max(4, LMaxCue), LCopies - 1);
      end
      else if LPeriod = 2 then
      begin
        LGroundLen := Min(Max(4, LMaxCue), (LCopies - 1) * 2);
      end
      else
      begin
        LGroundLen := Min(Max(4, LMaxCue), LPeriod);
      end;
      { Check if APrompt itself already ended in >= 2 copies of the same unit. }
      LPromptCopies := 0;
      LOffset := LPromptLen - LPeriod + 1;
      while (LOffset >= 1) and
        CompareMem(@AFullText[LOffset], @AFullText[LTailPos], LPeriod) do
      begin
        Inc(LPromptCopies);
        Dec(LOffset, LPeriod);
      end;
      if LPromptCopies >= 2 then
      begin
        LOutCopies := Max(0, LCopies - LPromptCopies);
        if LOutCopies < LMinCopies then
        begin
          Continue;
        end;
        LGroundLen := Min(LGroundLen, Max(4, LOutCopies * LPeriod));
      end;
    end
    else
    begin
      if LPeriod = 1 then
      begin
        LGroundLen := Min(Max(4, AMaxSpan), LCopies - 1);
      end
      else if LPeriod = 2 then
      begin
        LGroundLen := Min(Max(4, AMaxSpan), (LCopies - 1) * 2);
      end
      else
      begin
        LGroundLen := Min(Max(4, AMaxSpan), LPeriod);
      end;
    end;
    if (Length(ANode.Cue) >= LGroundLen) or (ANode.Given <> '') or
      (ASignal.Matched and ASignal.IsSequence and
      (ASignal.FromStepPos >= LPeriod)) then
    begin
      Continue;
    end;
    LRunLen := LCopies * LPeriod;
    if AGroundPromptRuns and (LRunLen > AMaxSpan) then
    begin
      LRunLen := AMaxSpan;
    end;
    LRun := Copy(AFullText, LFullLen - LRunLen + 1, LRunLen);
    if HasActiveRunEvidence(AActive, AFullText, ANode.Value, LRun) then
    begin
      Continue;
    end;
    ACycleLen := LPeriod;
    Exit(True);
  end;
end;

function Generate(const AReader: TMuseReader; const APrompt: RawByteString;
  const AHistory: TMuseSpans; const AOptions: TGenerationOptions): TReplyGraph;
var
  LTrace: TStopTrace;
begin
  Result := GenerateWithStopping(AReader, APrompt, AHistory, AOptions,
    DefaultGenerationPolicy(AReader, AOptions), LTrace);
end;

type
  PRankPaths = ^TRankPaths;

function SearchWithStopping(const AReader: TMuseReader; const APrompt: RawByteString;
  const AHistory: TMuseSpans; const AOptions: TGenerationOptions;
  const APolicy: TStopPolicy; out ATrace: TStopTrace;
  const ACandidates: PRankPaths): TReplyGraph; forward;

function GenerateWithCandidates(const AReader: TMuseReader; const APrompt: RawByteString;
  const AHistory: TMuseSpans; const AOptions: TGenerationOptions;
  const APolicy: TStopPolicy; out ACandidates: TRankPaths): TReplyGraph;
var
  LTrace: TStopTrace;
begin
  ACandidates := nil;
  Result := SearchWithStopping(AReader, APrompt, AHistory, AOptions, APolicy,
    LTrace, @ACandidates);
end;

function GenerateWithStopping(const AReader: TMuseReader; const APrompt: RawByteString;
  const AHistory: TMuseSpans; const AOptions: TGenerationOptions;
  const APolicy: TStopPolicy; out ATrace: TStopTrace): TReplyGraph;
begin
  Result := SearchWithStopping(AReader, APrompt, AHistory, AOptions, APolicy,
    ATrace, nil);
end;

function SearchWithStopping(const AReader: TMuseReader; const APrompt: RawByteString;
  const AHistory: TMuseSpans; const AOptions: TGenerationOptions;
  const APolicy: TStopPolicy; out ATrace: TStopTrace;
  const ACandidates: PRankPaths): TReplyGraph;
type
  TStopPath = record
    States: TStopStates;
    Decision: TStopDecision;
  end;
  TRankedBranch = record
    Path: TRankPath;
    Reward: Double;
    Visited: Boolean;
  end;
var
  LStates: TPathStates;
  LPaths: TProposals;
  LRanked: array of TRankedBranch;
  LStopPaths: array of TStopPath;
  LBoundaries: TStopDecisions;
  LUseProviders: Boolean;
  LHasWinnerProviders: Boolean;
  LCanHardDirectives: Boolean;
  LAtlasIslands: Cardinal;
  LAtlasClouds: Cardinal;
  LRevTotalStop: Int64;
  LRevTotalCont: Int64;
  LCache: TExplorationCache;
  LCount: Integer;
  LParent: Integer;
  LBest: Integer;
  LLeaf: Integer;
  LFallback: Integer;
  LDepth: Integer;
  LComplete: Double;
  LHasTerminal: Boolean;
  LHasNonVoidTerminal: Boolean;
  LHasProviderConflict: Boolean;
  LHasBudgetVoid: Boolean;
  LBudgetVoidIsExtent: Boolean;
  LHasEpistemicVoid: Boolean;
  LHasLivelock: Boolean;
  LTolerance: Double;
  LTie: Integer;
  LTies: Integer;
  LRequired: Integer;
  LFrontier: Double;
  LByteFrontier: Double;
  LSearchBudget: TGenerationBudget;
  LTruncated: Boolean;
  LReason: TGenerationReason;
  LBudget: TGenerationBudget;
  LOpen: TReplyNode;
  LSelected: Integer;
  LIndex: Integer;
  LAttempts: Integer;
  LSolved: TCollapseState;
  LStateMap: array[0..MaximumActiveCloudStates - 1] of TCloudStateKey;
  LInitialSet: array[0..MaximumActiveCloudStates - 1] of Boolean;
  LHardSlot: array[0..MaximumActiveCloudStates - 1] of Boolean;
  LRedundantClouds: TCloudIds;
  LStateCount: Integer;
  LMaxCloudStates: Integer;
  LHardLayer0: Boolean;
  LCloudStateLimited: Boolean;
  LHardCloudRejected: Boolean;
  LCloudContinue: Boolean;
  LNormalExpand: Boolean;
  LTwinProbe: Boolean;
  LTwinInvalidated: Boolean;
  LSavedCount: Integer;
  LSavedBest: Integer;
  LSavedReason: TGenerationReason;
  LSavedBudget: TGenerationBudget;
  LSavedOpen: TReplyNode;
  LSavedComplete: Double;
  LSavedHasTerminal: Boolean;
  LSavedHasNonVoid: Boolean;
  LSavedHasConflict: Boolean;
  LSavedHasBudgetVoid: Boolean;
  LSavedBudgetExtent: Boolean;
  LSavedHasEpistemic: Boolean;
  LSavedHasLivelock: Boolean;
  LSavedRounds: Integer;
  LSavedTruncated: Boolean;
  LInitialStates: TCloudStateArray;
  LResolvedClouds: TCloudStateArray;
  LFallbackClouds: TCloudStateArray;
  LNodeCloudTargets: array of Cardinal;
  LHasCloudSelection: Boolean;
  LHasSequenceCloud: Boolean;
  LHasHardCloud: Boolean;
  LHasAllowedInitial: Boolean;
  LWalk: Integer;
  LWalkA: Integer;
  LWalkB: Integer;
  LRoot: Integer;
  LStepTrans: TCloudStepTransition;
  LCloudProbesUsed: Integer;
  LCloudReadsUsed: Integer;
  LCloudTransUsed: Integer;

  function FindCloudStateSlot(const AKey: TCloudStateKey): Integer;
  var
    K: Integer;
  begin
    if AKey.CloudId = 0 then
    begin
      Exit(0);
    end;
    for K := 1 to LStateCount - 1 do
    begin
      if SameCloudStateKey(LStateMap[K], AKey) then
      begin
        Exit(K);
      end;
    end;
    Result := -1;
  end;

  function CloudStateSlot(const AKey: TCloudStateKey): Integer;
  begin
    Result := FindCloudStateSlot(AKey);
    if Result >= 0 then
    begin
      Exit;
    end;
    if LStateCount < LMaxCloudStates then
    begin
      Result := LStateCount;
      LStateMap[LStateCount] := AKey;
      Inc(LStateCount);
      Exit;
    end;
    LCloudStateLimited := True;
    Result := -1;
  end;

  function TryMapCloudKey(const AKey: TCloudStateKey;
    out ASlot: Integer): Boolean;
  begin
    ASlot := CloudStateSlot(AKey);
    if ASlot < 0 then
    begin
      LCloudStateLimited := True;
      Exit(False);
    end;
    Result := True;
  end;

  function TryMapCloudKeyPair(const AFromKey, ATargetKey: TCloudStateKey;
    out APrevSlot, ANextSlot: Integer): Boolean;
  var
    K: Integer;
    LSavedCount: Integer;
  begin
    LSavedCount := LStateCount;
    APrevSlot := CloudStateSlot(AFromKey);
    if APrevSlot >= 0 then
    begin
      ANextSlot := CloudStateSlot(ATargetKey);
    end
    else
    begin
      ANextSlot := -1;
    end;
    if (APrevSlot < 0) or (ANextSlot < 0) then
    begin
      for K := LSavedCount to LStateCount - 1 do
      begin
        LStateMap[K] := Default(TCloudStateKey);
      end;
      LStateCount := LSavedCount;
      LCloudStateLimited := True;
      Exit(False);
    end;
    Result := True;
  end;

  procedure AddTransition(var AList: TCloudStepTransitions;
    const APrev, ANext: Byte; const AWeight: Integer);
  var
    K: Integer;
  begin
    for K := 0 to High(AList) do
    begin
      if (AList[K].PrevState = APrev) and (AList[K].NextState = ANext) then
      begin
        if AWeight > AList[K].Weight then
        begin
          AList[K].Weight := AWeight;
        end;
        Exit;
      end;
    end;
    K := Length(AList);
    SetLength(AList, K + 1);
    AList[K].PrevState := APrev;
    AList[K].NextState := ANext;
    AList[K].Weight := Max(1, Min(1000000, AWeight));
  end;

  procedure RememberOpen(const AActive: TActivation; const APrefix: RawByteString);
  var
    LNext: TPredictions;
  begin
    LOpen := Default(TReplyNode);
    LNext := Predict(AActive.Islands, APrefix, AHistory);
    if Length(LNext) > 0 then
    begin
      LOpen.Cue := LNext[0].Link.Cue;
      LOpen.Domain := OriginalDomain(AActive, LOpen.Cue);
    end;
  end;

  function PreferPartial(const ALeft, ARight: Integer): Boolean;
  var
    LLength: Integer;
  begin
    if ARight < 0 then
    begin
      Exit(True);
    end;
    LLength := Length(LPaths[ALeft].Text);
    if LLength <> Length(LPaths[ARight].Text) then
    begin
      Exit(LLength > Length(LPaths[ARight].Text));
    end;
    Result := LPaths[ALeft].LogScore / Max(1, LLength) >
      LPaths[ARight].LogScore / Max(1, Length(LPaths[ARight].Text));
  end;

  procedure RecomputeCompleteBounds;
  var
    K: Integer;
  begin
    LComplete := NegInfinity;
    LHasTerminal := False;
    LHasNonVoidTerminal := False;
    for K := 0 to LCount - 1 do
    begin
      if LStates[K].Terminal then
      begin
        LHasTerminal := True;
        if (LStates[K].BoundarySocket <> bsVoid) and
          not LStates[K].SiteForbidsStop and
          LPaths[K].OwnerValid and LPaths[K].CloudValid then
        begin
          LHasNonVoidTerminal := True;
          LComplete := Max(LComplete, LPaths[K].LogScore);
        end;
      end;
    end;
  end;

  function InvalidateTerminalTwins(const AParentIdx: Integer): Boolean;
  var
    K: Integer;
  begin
    Result := False;
    if (AParentIdx < 0) or (AParentIdx >= LCount) then
    begin
      Exit;
    end;
    for K := 0 to LCount - 1 do
    begin
      if (K <> AParentIdx) and LStates[K].Terminal and
        (LStates[K].Parent = LStates[AParentIdx].Parent) and
        (LStates[K].Layer = LStates[AParentIdx].Layer) and
        (LPaths[K].Text = LPaths[AParentIdx].Text) then
      begin
        LStates[K].Terminal := False;
        LStates[K].BoundarySocket := bsLiveOnly;
        Result := True;
      end;
    end;
    if Result then
    begin
      RecomputeCompleteBounds;
    end;
  end;

  function VoidTerminalTwins(const AParentIdx: Integer): Boolean;
  var
    K: Integer;
  begin
    Result := False;
    if (AParentIdx < 0) or (AParentIdx >= LCount) then
    begin
      Exit;
    end;
    for K := 0 to LCount - 1 do
    begin
      if (K <> AParentIdx) and LStates[K].Terminal and
        (LStates[K].BoundarySocket <> bsVoid) and
        (LStates[K].Parent = LStates[AParentIdx].Parent) and
        (LStates[K].Layer = LStates[AParentIdx].Layer) and
        (LPaths[K].Text = LPaths[AParentIdx].Text) then
      begin
        LStates[K].BoundarySocket := bsVoid;
        Result := True;
      end;
    end;
    if Result then
    begin
      RecomputeCompleteBounds;
    end;
  end;

  function HasWinningTerminalTwin(const AParentIdx: Integer): Boolean;
  var
    K: Integer;
  begin
    Result := False;
    if ((not LCanHardDirectives) and
      not (APolicy.SharedBoundaries and APolicy.AllowSoftDirectives)) or
      (LComplete = NegInfinity) or
      (AParentIdx < 0) or (AParentIdx >= LCount) or
      LStates[AParentIdx].Terminal then
    begin
      Exit;
    end;
    for K := 0 to LCount - 1 do
    begin
      if (K <> AParentIdx) and LStates[K].Terminal and
        (LStates[K].BoundarySocket <> bsVoid) and
        not LStates[K].SiteForbidsStop and
        (LStates[K].Parent = LStates[AParentIdx].Parent) and
        (LStates[K].Layer = LStates[AParentIdx].Layer) and
        (LPaths[K].Node.Source = LPaths[AParentIdx].Node.Source) and
        (LPaths[K].Node.Target = LPaths[AParentIdx].Node.Target) and
        (LPaths[K].Node.Cue = LPaths[AParentIdx].Node.Cue) and
        (LPaths[K].Node.Given = LPaths[AParentIdx].Node.Given) and
        (LPaths[K].Node.Value = LPaths[AParentIdx].Node.Value) and
        (LPaths[K].Text = LPaths[AParentIdx].Text) and
        (LPaths[K].LogScore >= LComplete - 1e-9) then
      begin
        Exit(True);
      end;
    end;
  end;

  function TwinOf(const AParentIdx: Integer): Integer;
  var
    K: Integer;
  begin
    Result := -1;
    if (AParentIdx < 0) or (AParentIdx >= LCount) or
      LStates[AParentIdx].Terminal then
    begin
      Exit;
    end;
    for K := 0 to LCount - 1 do
    begin
      if (K <> AParentIdx) and LStates[K].Terminal and
        (LStates[K].BoundarySocket <> bsVoid) and
        (LStates[K].Parent = LStates[AParentIdx].Parent) and
        (LStates[K].Layer = LStates[AParentIdx].Layer) and
        (LPaths[K].Node.Source = LPaths[AParentIdx].Node.Source) and
        (LPaths[K].Node.Target = LPaths[AParentIdx].Node.Target) and
        (LPaths[K].Node.Cue = LPaths[AParentIdx].Node.Cue) and
        (LPaths[K].Node.Given = LPaths[AParentIdx].Node.Given) and
        (LPaths[K].Node.Value = LPaths[AParentIdx].Node.Value) and
        (LPaths[K].Text = LPaths[AParentIdx].Text) then
      begin
        Exit(K);
      end;
    end;
  end;

  function LogSum(const ALeft, ARight: Double): Double;
  var
    LHigh: Double;
    LLow: Double;
  begin
    if ALeft = NegInfinity then
    begin
      Exit(ARight);
    end;
    if ARight = NegInfinity then
    begin
      Exit(ALeft);
    end;
    LHigh := Max(ALeft, ARight);
    LLow := Min(ALeft, ARight);
    Result := LHigh + Ln(1.0 + Exp(LLow - LHigh));
  end;

  function RankDelta(const AIndex: Integer): Double;
  var
    LParentIndex: Integer;
  begin
    Result := 0;
    if Length(LRanked) = 0 then
    begin
      Exit;
    end;
    Result := LRanked[AIndex].Reward;
    LParentIndex := LStates[AIndex].Parent;
    if LParentIndex >= 0 then
    begin
      Result := Result - LRanked[LParentIndex].Reward;
    end;
  end;

  procedure RecomputeBestPartial;
  var
    K: Integer;
  begin
    LBest := -1;
    for K := 0 to LCount - 1 do
    begin
      if not LStates[K].Terminal and
        (LStates[K].BoundarySocket <> bsVoid) and
        LPaths[K].OwnerValid and LPaths[K].CloudValid and
        PreferPartial(K, LBest) then
      begin
        LBest := K;
      end;
    end;
  end;

  function RebaseTerminalTwin(const AParentIdx: Integer;
    const ABoundary: TStopDecision): Boolean;
  var
    LFused: TStopDecision;
    LLiveDelta: Double;
    LLocalMass: Double;
    LLogMass: Double;
    LStopDelta: Double;
    LStopIdx: Integer;
  begin
    Result := False;
    if not (APolicy.SharedBoundaries and APolicy.AllowSoftDirectives) then
    begin
      Exit;
    end;
    LStopIdx := TwinOf(AParentIdx);
    if LStopIdx < 0 then
    begin
      Exit;
    end;
    if not FuseStopBoundary(APolicy, LStopPaths[AParentIdx].Decision,
      ABoundary, LFused) then
    begin
      Exit;
    end;

    { The graph ranker scores terminal and live graphs independently. Remove
      its edge delta while replacing the stop odds, then restore it. This
      keeps stopping and output quality as separate learned judgments. }
    LLiveDelta := RankDelta(AParentIdx);
    LStopDelta := RankDelta(LStopIdx);
    LLocalMass := LStates[AParentIdx].Weight / Exp(LLiveDelta) +
      LStates[LStopIdx].Weight / Exp(LStopDelta);
    LLogMass := LogSum(LPaths[AParentIdx].LogScore - LLiveDelta,
      LPaths[LStopIdx].LogScore - LStopDelta);

    if LFused.Effective <= 0 then
    begin
      LStates[LStopIdx].Terminal := False;
      LStates[LStopIdx].BoundarySocket := bsLiveOnly;
      LStates[LStopIdx].Weight := 0;
      LPaths[LStopIdx].LogScore := NegInfinity;
    end
    else
    begin
      LStates[LStopIdx].Weight :=
        LLocalMass * LFused.Effective * Exp(LStopDelta);
      LPaths[LStopIdx].LogScore :=
        LLogMass + Ln(LFused.Effective) + LStopDelta;
    end;
    if LFused.Effective >= 1 then
    begin
      LStates[AParentIdx].Weight := 0;
      LPaths[AParentIdx].LogScore := NegInfinity;
    end
    else
    begin
      LStates[AParentIdx].Weight :=
        LLocalMass * (1.0 - LFused.Effective) * Exp(LLiveDelta);
      LPaths[AParentIdx].LogScore :=
        LLogMass + Ln(1.0 - LFused.Effective) + LLiveDelta;
    end;

    LStopPaths[AParentIdx].Decision := LFused;
    LStopPaths[AParentIdx].Decision.Terminal := False;
    LStopPaths[LStopIdx].Decision := LFused;
    LStopPaths[LStopIdx].Decision.Terminal := True;
    Inc(ATrace.BoundariesFused);
    RecomputeCompleteBounds;
    RecomputeBestPartial;
    Result := True;
  end;

  procedure RankBranch(const AParent: Integer; const ATerminal: Boolean);
  var
    LScore: TRankScore;
    LBefore: Double;
    LDelta: Double;
  begin
    LBefore := 0;
    if AParent >= 0 then
    begin
      LRanked[LCount].Path := LRanked[AParent].Path;
      LBefore := LRanked[AParent].Reward;
    end
    else
    begin
      LRanked[LCount].Path := Default(TRankPath);
    end;
    LRanked[LCount].Path.Output := LPaths[LCount].Text;
    AddReplyEdge(LRanked[LCount].Path, LPaths[LCount].Node);
    LRanked[LCount].Reward := 0;
    if APolicy.GraphRanker = nil then
    begin
      Exit;
    end;
    LScore := APolicy.GraphRanker.Evaluate(APrompt, AHistory,
      LRanked[LCount].Path, ATerminal);
    if IsNan(LScore.Reward) or IsInfinite(LScore.Reward) then
    begin
      raise EArgumentException.Create('Non-finite output graph reward');
    end;
    Inc(Result.Diagnostics.RankedPaths);
    LRanked[LCount].Reward := EnsureRange(LScore.Reward, -MaximumRankReward,
      MaximumRankReward);
    { Give the whole graph one reward, independent of segmentation. The
      difference from the parent biases this WFC edge before pruning. It
      cannot introduce an edge or change a boundary/owner/cloud constraint. }
    LDelta := LRanked[LCount].Reward - LBefore;
    if LDelta <> 0 then
    begin
      LPaths[LCount].LogScore := LPaths[LCount].LogScore + LDelta;
      LStates[LCount].Weight := LStates[LCount].Weight * Exp(LDelta);
    end;
  end;

  function NextRankedBranch: Integer;
  var
    LBestPriority: Double;
    LFirst: Integer;
    LPriority: Double;
    LSignal: Boolean;
    K: Integer;
  begin
    { Keep proposal IDs stable for WFC. Spend a bounded expansion budget
      on the best live evidence first, comparing local probability per byte
      plus the current graph reward once. Preserve FIFO when all abstain. }
    Result := -1;
    LFirst := -1;
    LBestPriority := NegInfinity;
    LSignal := False;
    for K := 0 to LCount - 1 do
    begin
      if LRanked[K].Visited or LStates[K].Terminal then
      begin
        Continue;
      end;
      if LFirst < 0 then
      begin
        LFirst := K;
      end;
      if not LPaths[K].OwnerValid or not LPaths[K].CloudValid or
        (LStates[K].BoundarySocket = bsVoid) then
      begin
        Continue;
      end;
      if LRanked[K].Reward <> 0 then
      begin
        LSignal := True;
      end;
      LPriority := (LPaths[K].LogScore - LRanked[K].Reward) /
        Max(1, Length(LPaths[K].Text)) + LRanked[K].Reward;
      if (Result < 0) or (LPriority > LBestPriority) then
      begin
        Result := K;
        LBestPriority := LPriority;
      end;
    end;
    if not LSignal then
    begin
      Result := LFirst;
    end;
    if Result >= 0 then
    begin
      LRanked[Result].Visited := True;
    end;
  end;

  procedure NormalizeRankWeights;
  var
    LMaximum: array of Double;
    LLayer: Integer;
    I: Integer;
  begin
    { WFC quantizes its weights to [1, 1000000]. Scale a whole time
      domain together so two favored alternatives retain their ratio. }
    SetLength(LMaximum, LCount);
    for I := 0 to LCount - 1 do
    begin
      LLayer := LStates[I].Layer;
      LMaximum[LLayer] := Max(LMaximum[LLayer], LStates[I].Weight);
    end;
    for I := 0 to LCount - 1 do
    begin
      LLayer := LStates[I].Layer;
      if LMaximum[LLayer] > 1 then
      begin
        LStates[I].Weight := LStates[I].Weight / LMaximum[LLayer];
      end;
    end;
  end;

  procedure AddChoice(const AParent: Integer; const AChoice: TPrediction;
    const ADomain: TMuseSpans; const AStop: Boolean;
    const AActive: TActivation; const ASignal: TCloudCandidateSignal;
    const AStopPath: TStopPath;
    var AHardRejected: Boolean);
  var
    LScore: Double;
    LNode: TReplyNode;
    LSignal: TCloudCandidateSignal;
    LParentCloudS: Integer;
    LPrevS: Integer;
    LNextS: Integer;
    LPrevKey: TCloudStateKey;
    LNextKey: TCloudStateKey;
    LCloudValid: Boolean;
    LNodeCloudTarget: Cardinal;
    LNodeCloudStepPos: Word;
    LNodeIsSequence: Boolean;
    LNodeCloudHard: Boolean;
    LTransitions: TCloudStepTransitions;
    LNextText: RawByteString;
    LFullText: RawByteString;
    LCycleLen: Integer;
    LAnc: Integer;
    LConflict: Boolean;
    LForbids: Boolean;
    LRequires: Boolean;
    LBudgetVoid: Boolean;
    LEpistemicVoid: Boolean;
  begin
    LConflict := LUseProviders and
      (AStopPath.Decision.Directive = sdConflict);
    LForbids := LUseProviders and AStopPath.Decision.SiteForbidsStop and
      not LConflict;
    LRequires := LUseProviders and AStopPath.Decision.SiteRequiresStop and
      not LConflict and not LForbids;
    LBudgetVoid := LUseProviders and AStopPath.Decision.BudgetVoid and
      not LConflict and not LRequires;
    LEpistemicVoid := LUseProviders and AStopPath.Decision.EpistemicVoid and
      not LConflict and not LForbids and not LRequires and not LBudgetVoid;
    if LConflict then
    begin
      if not AStop then
      begin
        Exit;
      end;
      LScore := Max(1e-6, AChoice.Probability);
    end
    else
    begin
      if LForbids and AStop then
      begin
        Exit;
      end;
      if LRequires and not AStop then
      begin
        Exit;
      end;
      if LBudgetVoid and (not AStop) and
        BudgetVoidIsExtent(APolicy, AStopPath.Decision,
        AActive.Limited, AActive.Clouds.Limited) then
      begin
        Exit;
      end;
      LScore := SegmentScore(AChoice.Probability,
        AStopPath.Decision.Effective, AStop);
      if AStop and (LBudgetVoid or LEpistemicVoid) and (LScore <= 0) then
      begin
        LScore := Max(1e-6, AChoice.Probability);
      end;
      if LScore <= 0 then
      begin
        Exit;
      end;
    end;
    if LCount >= MaximumPathStates then
    begin
      LTruncated := True;
      Exit;
    end;
    LNode := Default(TReplyNode);
    LNode.Domain := ADomain;
    LNode.Parent := LDepth - 1;
    AssignChoice(LNode, AChoice);
    LSignal := ASignal;
    if LUseProviders and LSignal.Matched and (not LSignal.Hard) and
      (ContainsCloudId(AStopPath.Decision.RedundantCloudIds,
      LSignal.FromCloudId) or
      ContainsCloudId(AStopPath.Decision.RedundantCloudIds,
      LSignal.TargetCloudId) or
      ContainsCloudId(LRedundantClouds, LSignal.FromCloudId) or
      ContainsCloudId(LRedundantClouds, LSignal.TargetCloudId)) then
    begin
      LSignal := Default(TCloudCandidateSignal);
    end;
    if LSignal.Matched then
    begin
      ApplyNodeCloudSignal(LNode, LSignal);
    end;
    if AParent >= 0 then
    begin
      LNextText := LPaths[AParent].Text + LNode.Value;
    end
    else
    begin
      LNextText := LNode.Value;
    end;
    LFullText := APrompt + LNextText;
    if LUseProviders and AStopPath.Decision.LivelockDetected and
      (LNode.Value <> '') then
    begin
      if not AStop then
      begin
        LHasLivelock := True;
        if (AParent = LBest) or (LBest < 0) then
        begin
          LReason := grRepeated;
          LBudget := gbNone;
          LOpen := Default(TReplyNode);
        end;
        Exit;
      end;
      LScore := LScore * 0.05;
    end;
    if (AParent >= 0) and HasUngroundedCycle(AActive, LFullText, LNextText,
      LNode, LSignal, AReader.MaxSpan, LCycleLen, AOptions.GroundPromptRuns) then
    begin
      if not AStop then
      begin
        if AParent = LBest then
        begin
          LAnc := AParent;
          while (LAnc >= 0) and (LStates[LAnc].Parent >= 0) and
            (Length(LPaths[LAnc].Text) > Length(LNextText) - LCycleLen) do
          begin
            LAnc := LStates[LAnc].Parent;
          end;
          if LAnc >= 0 then
          begin
            LBest := LAnc;
          end;
          LReason := grRepeated;
          LBudget := gbNone;
          LOpen := Default(TReplyNode);
        end;
        Exit;
      end;
      LScore := LScore * 0.05;
    end;
    LTransitions := nil;
    LCloudValid := (AParent < 0) or LPaths[AParent].CloudValid;
    LNodeCloudTarget := 0;
    LNodeCloudStepPos := 0;
    LNodeIsSequence := False;
    LNodeCloudHard := False;
    if AOptions.CloudLookup.Enabled and AOptions.CloudLookup.UseInCollapse then
    begin
      LParentCloudS := 0;
      if (LDepth > 0) and (AParent >= 0) and (not LPaths[AParent].CloudHard) and
        (LPaths[AParent].CloudTarget > 0) then
      begin
        LParentCloudS := FindCloudStateSlot(MakeCloudStateKey(
          LPaths[AParent].CloudTarget, LPaths[AParent].CloudStepPos));
        if LParentCloudS < 0 then
        begin
          LParentCloudS := 0;
        end;
      end;
      if LSignal.Matched then
      begin
        if LSignal.Hard then
        begin
          LPrevKey := MakeCloudStateKey(LSignal.FromCloudId, 0);
          LNextKey := MakeCloudStateKey(LSignal.TargetCloudId, 0);
          if (LSignal.FromCloudId = 0) or
            not TryMapCloudKeyPair(LPrevKey, LNextKey, LPrevS, LNextS) then
          begin
            { Slot 0 is exclusively uncovered; reject unrepresentable hard
              proposals cleanly instead of downgrading them to slot 0. }
            LCloudStateLimited := True;
            LHardCloudRejected := True;
            AHardRejected := True;
            Exit;
          end;
          LNodeCloudTarget := LSignal.TargetCloudId;
          LNodeCloudHard := True;
          if LDepth = 0 then
          begin
            LInitialSet[LPrevS] := True;
            LHardSlot[LPrevS] := True;
            LHardLayer0 := True;
          end;
          AddTransition(LTransitions, Byte(LPrevS), Byte(LNextS),
            LSignal.Weight);
          if (LDepth > 0) and (AParent >= 0) and
            (LPaths[AParent].CloudTarget = 0) then
          begin
            AddTransition(LTransitions, 0, Byte(LNextS), LSignal.Weight);
          end;
          if (LParentCloudS > 0) and ((LParentCloudS = LPrevS) or
            (LPaths[AParent].CloudStepPos = 0)) then
          begin
            AddTransition(LTransitions, Byte(LParentCloudS), Byte(LNextS),
              LSignal.Weight);
          end;
          if (LDepth > 0) and (AParent >= 0) and LPaths[AParent].CloudHard and
            (LPaths[AParent].CloudTarget > 0) then
          begin
            LCloudValid := LCloudValid and
              (LSignal.FromCloudId = LPaths[AParent].CloudTarget);
          end;
        end
        else if LSignal.IsSequence and AStop and (LSignal.NextStepPos > 0) then
        begin
          { Stopping mid-sequence before finishing the cloud takes a soft
            escape to uncovered state 0 rather than claiming full sequence
            coherence. }
          AddTransition(LTransitions, 0, 0, 1);
          if LParentCloudS > 0 then
          begin
            AddTransition(LTransitions, Byte(LParentCloudS), 0, 1);
          end;
          LPrevKey := MakeCloudStateKey(LSignal.FromCloudId,
            LSignal.FromStepPos);
          if TryMapCloudKey(LPrevKey, LPrevS) then
          begin
            if (LDepth = 0) and (LPrevS > 0) then
            begin
              LInitialSet[LPrevS] := True;
            end;
            if LPrevS > 0 then
            begin
              AddTransition(LTransitions, Byte(LPrevS), 0, 1);
            end;
          end;
          LNode.CloudId := 0;
          LNode.PriorCloudId := 0;
          LNode.CloudDependencies := nil;
          if (LDepth > 0) and (AParent >= 0) and LPaths[AParent].CloudHard and
            (LPaths[AParent].CloudTarget > 0) then
          begin
            LCloudValid := False;
          end;
        end
        else
        begin
          { Deliberate soft uncovered exit remains available even if active
            cloud state capacity is exhausted. }
          AddTransition(LTransitions, 0, 0, 1);
          if LParentCloudS > 0 then
          begin
            AddTransition(LTransitions, Byte(LParentCloudS), 0, 1);
          end;
          LPrevKey := MakeCloudStateKey(LSignal.FromCloudId,
            LSignal.FromStepPos);
          LNextKey := MakeCloudStateKey(LSignal.TargetCloudId,
            LSignal.NextStepPos);
          if TryMapCloudKeyPair(LPrevKey, LNextKey, LPrevS, LNextS) then
          begin
            LNodeCloudTarget := LSignal.TargetCloudId;
            LNodeCloudStepPos := LSignal.NextStepPos;
            LNodeIsSequence := LSignal.IsSequence;
            if (LDepth = 0) and (LPrevS > 0) then
            begin
              LInitialSet[LPrevS] := True;
            end;
            if (LPrevS > 0) or (LNextS > 0) then
            begin
              AddTransition(LTransitions, Byte(LPrevS), Byte(LNextS),
                LSignal.Weight);
              if (LDepth > 0) and (LPrevS > 0) and (AParent >= 0) and
                (LPaths[AParent].CloudTarget = 0) then
              begin
                AddTransition(LTransitions, 0, Byte(LNextS), LSignal.Weight);
              end;
              if (LParentCloudS > 0) and ((LParentCloudS = LPrevS) or
                (LPaths[AParent].CloudStepPos = 0)) then
              begin
                AddTransition(LTransitions, Byte(LParentCloudS), Byte(LNextS),
                  LSignal.Weight);
              end;
            end;
            if (LDepth > 0) and (AParent >= 0) and LPaths[AParent].CloudHard and
              (LPaths[AParent].CloudTarget > 0) then
            begin
              LCloudValid := LCloudValid and
                (LSignal.FromCloudId = LPaths[AParent].CloudTarget) and
                (LSignal.FromStepPos = 0);
            end;
          end
          else
          begin
            LNode.CloudId := 0;
            LNode.PriorCloudId := 0;
            LNode.CloudDependencies := nil;
            if (LDepth > 0) and (AParent >= 0) and LPaths[AParent].CloudHard and
              (LPaths[AParent].CloudTarget > 0) then
            begin
              LCloudValid := False;
            end;
          end;
        end;
      end
      else
      begin
        if LParentCloudS > 0 then
        begin
          { Soft cloud or completed sequence can transition cleanly into an
            uncovered continuation; explicit Hard=True chains remain strict. }
          AddTransition(LTransitions, 0, 0, 1);
          AddTransition(LTransitions, Byte(LParentCloudS), 0, 1);
        end;
        if (LDepth > 0) and (AParent >= 0) and LPaths[AParent].CloudHard and
          (LPaths[AParent].CloudTarget > 0) then
        begin
          LCloudValid := False;
        end;
      end;
    end
    else if LSignal.Matched then
    begin
      LNodeCloudTarget := LSignal.TargetCloudId;
      LNodeCloudStepPos := LSignal.NextStepPos;
      LNodeIsSequence := LSignal.IsSequence;
      LNodeCloudHard := LSignal.Hard;
    end;
    if LUseProviders then
    begin
      LStopPaths[LCount] := AStopPath;
      LStopPaths[LCount].Decision.Terminal := AStop;
      LStopPaths[LCount].Decision.Exploratory :=
        SegmentScore(AChoice.Probability, AChoice.StopChance, AStop) = 0;
    end;
    LPaths[LCount].Node := LNode;
    LPaths[LCount].LogScore := Ln(LScore);
    LPaths[LCount].CloudTarget := LNodeCloudTarget;
    LPaths[LCount].CloudStepPos := LNodeCloudStepPos;
    LPaths[LCount].CloudIsSequence := LNodeIsSequence;
    LPaths[LCount].CloudHard := LNodeCloudHard;
    LPaths[LCount].CloudValid := LCloudValid;
    LPaths[LCount].Text := LNextText;
    if AParent >= 0 then
    begin
      LPaths[LCount].LogScore := LPaths[LCount].LogScore + LPaths[AParent].LogScore;
    end;
    LStates[LCount].Source := LNode.Source;
    LStates[LCount].Target := LNode.Target;
    LStates[LCount].FollowsValue := (AParent >= 0) and
      (LPaths[AParent].Node.Value = LNode.Cue);
    LStates[LCount].Parent := AParent;
    LStates[LCount].Layer := LDepth;
    LStates[LCount].Weight := LScore;
    LStates[LCount].Terminal := AStop;
    if not LUseProviders then
    begin
      LStates[LCount].BoundarySocket := bsDefaultLegacy;
      LStates[LCount].SiteForbidsStop := False;
    end
    else if LConflict then
    begin
      LStates[LCount].BoundarySocket := bsRequiresStop;
      LStates[LCount].SiteForbidsStop := True;
    end
    else if AStop then
    begin
      if LBudgetVoid or LEpistemicVoid then
      begin
        LStates[LCount].BoundarySocket := bsVoid;
      end
      else if LNode.Value = '' then
      begin
        LStates[LCount].BoundarySocket := bsZeroByteVacuum;
      end
      else if LRequires then
      begin
        LStates[LCount].BoundarySocket := bsRequiresStop;
      end
      else
      begin
        LStates[LCount].BoundarySocket := bsAllowsStop;
      end;
      LStates[LCount].SiteForbidsStop := False;
    end
    else
    begin
      LStates[LCount].BoundarySocket := bsLiveOnly;
      LStates[LCount].SiteForbidsStop := LForbids;
    end;
    LStates[LCount].CloudTransitions := LTransitions;
    LPaths[LCount].OwnerValid := ((AParent < 0) or LPaths[AParent].OwnerValid) and
      (not LStates[LCount].FollowsValue or
      (LStates[AParent].Target = LStates[LCount].Source));
    if (Length(LRanked) > 0) and LPaths[LCount].OwnerValid and
      LPaths[LCount].CloudValid and (LStates[LCount].BoundarySocket <> bsVoid) then
    begin
      RankBranch(AParent, AStop);
    end;
    if AStop then
    begin
      LHasTerminal := True;
      if (not LConflict) and (not LBudgetVoid) and (not LEpistemicVoid) and
        LPaths[LCount].OwnerValid and LPaths[LCount].CloudValid then
      begin
        LHasNonVoidTerminal := True;
        LComplete := Max(LComplete, LPaths[LCount].LogScore);
      end;
    end
    else if (not LEpistemicVoid) and LPaths[LCount].OwnerValid and
      LPaths[LCount].CloudValid and PreferPartial(LCount, LBest) then
    begin
      LBest := LCount;
      LBudget := gbRounds;
      LReason := grBudget;
      LOpen := Default(TReplyNode);
    end;
    Inc(LCount);
  end;

  procedure Propose(const AParent: Integer; var AReply: TReplyGraph;
    const ABoundaryProbe: Boolean; out ATwinInvalidated: Boolean);
  var
    LPrefix: RawByteString;
    LActive: TActivation;
    LAllPreds: TPredictions;
    LChoices: TPredictions;
    LChoice: TPrediction;
    LBoundaryChoice: TPrediction;
    LMask: TMuseSpans;
    LLastMaskCue: RawByteString;
    LLastSource: Cardinal;
    LLastSourceCue: RawByteString;
    LSourceLoaded: Boolean;
    LPrevStreamLen: Integer;
    LStartCount: Integer;
    LHasEmptyChoice: Boolean;
    LBoundarySeen: Boolean;
    LBoundaryDecision: TStopDecision;
    LBoundaryEvaluations: Integer;
    LBoundaryFused: Boolean;
    LPrefixRequiresZeroByteStop: Boolean;
    LPrefixBlocksContinue: Boolean;
    LPrefixHasSuppressedBytes: Boolean;
    LPrefixSuppressedBytes: TByteMask256;
    LPrefixEmptyForbidsStop: Boolean;
    LPrefixVoidedTwins: Boolean;
    LRemaining: Integer;
    LParentScore: Double;
    LTooLongScore: Double;
    LFailure: TGenerationReason;
    LLimit: TGenerationBudget;
    LPick: Integer;
    LTies: Integer;
    LExtent: Integer;
    LSame: Boolean;
    LHardRejected: Boolean;
    LStepClouds: TCloudLookupLimits;
    LStep: TStopStep;
    LStepEval: TStopStep;
    LParentStates: TStopStates;
    LResolvedTrust: TStopTrust;

    procedure InitProviderStepBase;
    begin
      LParentStates := nil;
      LResolvedTrust := nil;
      LAllPreds := nil;
      LStep := Default(TStopStep);
      if not LUseProviders then
      begin
        Exit;
      end;
      if LHasWinnerProviders then
      begin
        LAllPreds := PredictWithBackoff(LActive.Islands, LPrefix, AHistory,
          Length(APrompt));
      end;
      LStep.Prompt := APrompt;
      LStep.Depth := LDepth;
      LStep.AtlasIslands := LAtlasIslands;
      LStep.AtlasClouds := LAtlasClouds;
      LStep.RevTotalStop := LRevTotalStop;
      LStep.RevTotalCont := LRevTotalCont;
      LStep.LookupLimited := LActive.Limited;
      LStep.CloudLimited := LActive.Clouds.Limited or
        (AOptions.CloudLookup.Enabled and not LStepClouds.Enabled);
      LStep.History := AHistory;
      if (APolicy.Trust <> nil) or APolicy.CaptureRegions then
      begin
        LStep.Regions := TrustRegions(LActive, Length(APrompt),
          LRedundantClouds);
        { Siblings have identical input evidence. Resolve the disk-backed
          weights once for this prefix, before any of their votes. }
        LResolvedTrust := ResolveStopTrust(APolicy, LStep.Regions);
      end;
      if AParent >= 0 then
      begin
        LStep.Prefix := LPaths[AParent].Text;
        LParentStates := LStopPaths[AParent].States;
      end;
      if APolicy.NeedsTopology or APolicy.CaptureTopology then
      begin
        LStep.Topology := ActiveTopology(LActive, Length(APrompt),
          AOptions.Mask, AOptions.CloudMask);
        Inc(ATrace.TopologyPasses);
      end;
    end;

    procedure EnsureChoiceContext(const AChoice: TPrediction);
    begin
      if (AChoice.Link.Cue <> LLastMaskCue) or (Length(LMask) = 0) then
      begin
        LMask := OriginalDomain(LActive, AChoice.Link.Cue);
        LLastMaskCue := AChoice.Link.Cue;
      end;
      if LUseProviders and ((not LSourceLoaded) or
        (AChoice.Source <> LLastSource) or
        (AChoice.Link.Cue <> LLastSourceCue)) then
      begin
        PopulateSourceIslandEvidence(LActive, AChoice.Source,
          AChoice.Link.Cue, LStep);
        LStep.ActiveClouds := BuildActiveCloudEvidences(LActive, LPrefix,
          APrompt, LDepth, LPrevStreamLen, AChoice.Source, AChoice.Link.Cue,
          AOptions.CloudMask);
        LLastSource := AChoice.Source;
        LLastSourceCue := AChoice.Link.Cue;
        LSourceLoaded := True;
      end;
    end;

    procedure EvaluateBoundaryAtPrefix(const AChoice: TPrediction;
      const AIsExplicitChoice: Boolean);
    var
      LStopPath: TStopPath;
      LAdmitEmpty: Boolean;
      LCanSealRoot: Boolean;
      LIsExtentVoid: Boolean;
      LWord: Integer;
    begin
      EnsureChoiceContext(AChoice);
      if LUseProviders and LHasWinnerProviders then
      begin
        PopulateConditionedCueEvidence(LActive, LAllPreds, LStep);
      end;
      LStep.Choice := AChoice;
      LStep.IsRootEmpty := (AParent < 0) and AIsExplicitChoice and
        (AChoice.Link.Value = '');
      LStep.Signal := Default(TCloudCandidateSignal);
      if LUseProviders then
      begin
        Inc(ATrace.Proposals);
        EvaluateStopping(APolicy, LStep, LParentStates, LStopPath.States,
          LStopPath.Decision, LResolvedTrust);
        if AppendUniqueCloudIds(LRedundantClouds,
          LStopPath.Decision.RedundantCloudIds) and
          ((APolicy.Trust <> nil) or APolicy.CaptureRegions) and
          RegionsContainAnyCloud(LStep.Regions, LRedundantClouds) then
        begin
          LStep.Regions := TrustRegions(LActive, Length(APrompt),
            LRedundantClouds);
          LResolvedTrust := ResolveStopTrust(APolicy, LStep.Regions);
          EvaluateStopping(APolicy, LStep, LParentStates, LStopPath.States,
            LStopPath.Decision, LResolvedTrust);
        end;
        if AParent >= 0 then
        begin
          Inc(LBoundaryEvaluations);
          if LBoundaryEvaluations = 1 then
          begin
            LBoundaryDecision := LStopPath.Decision;
          end
          else
          begin
            LBoundaryDecision := Default(TStopDecision);
          end;
        end;
        if Length(LBoundaries) > 0 then
        begin
          { The outgoing byte has a different vote from the boundary
            preceding it. Save the actual blind evaluation once per prefix.
            With several distinct empty proposals there is no unique vote. }
          if LBoundarySeen then
          begin
            LBoundaries[AParent + 1] := Default(TStopDecision);
          end
          else
          begin
            LBoundaries[AParent + 1] := LStopPath.Decision;
            LBoundarySeen := True;
          end;
        end;
        if LStopPath.Decision.HasSuppressedBytes then
        begin
          LPrefixHasSuppressedBytes := True;
          for LWord := 0 to 3 do
          begin
            LPrefixSuppressedBytes[LWord] :=
              LPrefixSuppressedBytes[LWord] or
              LStopPath.Decision.SuppressedBytes[LWord];
          end;
        end;
        if AParent < 0 then
        begin
          { Root prefix boundary: handle explicit root empty links (E: -> ''),
            vacuum/empty-accept closures, hard conflicts, and extent overflows. }
          LCanSealRoot := AIsExplicitChoice or
            ActiveCloudsHasVacuum(LStep.ActiveClouds) or
            ActiveCloudsHasEmptyAccept(LStep.ActiveClouds) or
            (LStep.HasConditionedCue and (LStep.ConditionedCueLink.Value = ''));
          if LStopPath.Decision.Directive = sdConflict then
          begin
            LHasProviderConflict := True;
            LPrefixBlocksContinue := True;
            AddChoice(AParent, AChoice, LMask, True, LActive, LStep.Signal,
              LStopPath, LHardRejected);
            Exit;
          end;
          if LStopPath.Decision.BudgetVoid then
          begin
            LIsExtentVoid := BudgetVoidIsExtent(APolicy, LStopPath.Decision,
              LStep.LookupLimited, LStep.CloudLimited);
            if LIsExtentVoid then
            begin
              LHasBudgetVoid := True;
              LBudgetVoidIsExtent := True;
              LPrefixBlocksContinue := True;
              AddChoice(AParent, AChoice, LMask, True, LActive, LStep.Signal,
                LStopPath, LHardRejected);
              Exit;
            end;
            if AIsExplicitChoice then
            begin
              LHasBudgetVoid := True;
              AddChoice(AParent, AChoice, LMask, True, LActive, LStep.Signal,
                LStopPath, LHardRejected);
              Exit;
            end;
          end;
          if LStopPath.Decision.EpistemicVoid and AIsExplicitChoice then
          begin
            LHasEpistemicVoid := True;
            AddChoice(AParent, AChoice, LMask, True, LActive, LStep.Signal,
              LStopPath, LHardRejected);
            Exit;
          end;
          if LCanSealRoot and LStopPath.Decision.SiteRequiresStop and
            not LStopPath.Decision.SiteForbidsStop then
          begin
            LPrefixRequiresZeroByteStop := True;
            AddChoice(AParent, AChoice, LMask, True, LActive, LStep.Signal,
              LStopPath, LHardRejected);
            Exit;
          end;
          if AIsExplicitChoice then
          begin
            AddChoice(AParent, AChoice, LMask, True, LActive, LStep.Signal,
              LStopPath, LHardRejected);
          end;
          Exit;
        end;
        { Non-root prefix boundary (AParent >= 0): governs stopping AT LPrefix,
          invalidating or voiding AParent's tentative terminal twin, and sealing
          bsZeroByteVacuum closures. }
        if LStopPath.Decision.Directive = sdConflict then
        begin
          LHasProviderConflict := True;
          LPrefixEmptyForbidsStop := True;
          LPrefixBlocksContinue := True;
          AddChoice(AParent, AChoice, LMask, True, LActive, LStep.Signal,
            LStopPath, LHardRejected);
          Exit;
        end;
        if LStopPath.Decision.SiteForbidsStop then
        begin
          LPrefixEmptyForbidsStop := True;
          Exit;
        end;
        if LStopPath.Decision.BudgetVoid then
        begin
          LHasBudgetVoid := True;
          if BudgetVoidIsExtent(APolicy, LStopPath.Decision,
            LStep.LookupLimited, LStep.CloudLimited) then
          begin
            LBudgetVoidIsExtent := True;
            LPrefixBlocksContinue := True;
          end;
          LPrefixVoidedTwins := True;
          AddChoice(AParent, AChoice, LMask, True, LActive, LStep.Signal,
            LStopPath, LHardRejected);
          Exit;
        end;
        if LStopPath.Decision.EpistemicVoid then
        begin
          LHasEpistemicVoid := True;
          LPrefixVoidedTwins := True;
          AddChoice(AParent, AChoice, LMask, True, LActive, LStep.Signal,
            LStopPath, LHardRejected);
          Exit;
        end;
        if LStopPath.Decision.SiteRequiresStop then
        begin
          LPrefixRequiresZeroByteStop := True;
          AddChoice(AParent, AChoice, LMask, True, LActive, LStep.Signal,
            LStopPath, LHardRejected);
          Exit;
        end;
        LAdmitEmpty := LHasWinnerProviders and
          ActiveCloudsHasVacuumOrAccept(LStep.ActiveClouds, False) and
          HasBoundaryStopVote(APolicy, LStopPath.Decision) and
          { An authored empty link retains its own node and constraints.
            Only a synthetic soft probe would duplicate the rebased twin. }
          (AIsExplicitChoice or
          not (APolicy.SharedBoundaries and APolicy.AllowSoftDirectives));
        if LAdmitEmpty then
        begin
          AddChoice(AParent, AChoice, LMask, True, LActive, LStep.Signal,
            LStopPath, LHardRejected);
        end;
      end
      else if AIsExplicitChoice then
      begin
        LStopPath := Default(TStopPath);
        LStopPath.Decision.Effective := AChoice.StopChance;
        AddChoice(AParent, AChoice, LMask, True, LActive, LStep.Signal,
          LStopPath, LHardRejected);
      end;
    end;

    procedure Offer(const AChoice: TPrediction);
    var
      LStopPath: TStopPath;
    begin
      if AChoice.Link.Value = '' then
      begin
        EvaluateBoundaryAtPrefix(AChoice, True);
        Exit;
      end;
      if LUseProviders and LPrefixHasSuppressedBytes and
        ByteMaskHas(LPrefixSuppressedBytes, Byte(AChoice.Link.Value[1])) then
      begin
        Exit;
      end;
      EnsureChoiceContext(AChoice);
      LStep.Choice := AChoice;
      LStep.IsRootEmpty := False;
      LStep.Signal := Default(TCloudCandidateSignal);
      if AOptions.CloudLookup.Enabled and
        (AOptions.CloudLookup.UseScoring or AOptions.CloudLookup.UseInCollapse) and
        (Length(LActive.Clouds.Clouds) > 0) then
      begin
        LStep.Signal := EvaluateCloudCandidate(LActive.Clouds, AChoice.Link.Target,
          AChoice.Link.Value, Length(LPrefix), AOptions.CloudMask,
          AOptions.CloudLookup.UseSpatialBias,
          IslandPositionById(LActive.Islands, AChoice.Link.Target));
      end;
      { Keep the stored node's learned evidence intact. Only the two weights
        entering the path solver reflect this request's stop policy. }
      if LUseProviders then
      begin
        LStepEval := LStep;
        if LHasWinnerProviders then
        begin
          StripPreEmissionBoundaryEvidence(LStepEval,
            PolicyKeepsPrefixFlux(APolicy));
        end;
        Inc(ATrace.Proposals);
        EvaluateStopping(APolicy, LStepEval, LParentStates, LStopPath.States,
          LStopPath.Decision, LResolvedTrust);
        if AppendUniqueCloudIds(LRedundantClouds,
          LStopPath.Decision.RedundantCloudIds) and
          ((APolicy.Trust <> nil) or APolicy.CaptureRegions) and
          RegionsContainAnyCloud(LStep.Regions, LRedundantClouds) then
        begin
          LStep.Regions := TrustRegions(LActive, Length(APrompt),
            LRedundantClouds);
          LStepEval.Regions := LStep.Regions;
          LResolvedTrust := ResolveStopTrust(APolicy, LStep.Regions);
          EvaluateStopping(APolicy, LStepEval, LParentStates, LStopPath.States,
            LStopPath.Decision, LResolvedTrust);
        end;
        if LStopPath.Decision.Directive = sdConflict then
        begin
          LHasProviderConflict := True;
        end;
        if LStopPath.Decision.BudgetVoid then
        begin
          LHasBudgetVoid := True;
          if BudgetVoidIsExtent(APolicy, LStopPath.Decision,
            LStep.LookupLimited, LStep.CloudLimited) then
          begin
            LBudgetVoidIsExtent := True;
          end;
        end;
        if LStopPath.Decision.EpistemicVoid then
        begin
          LHasEpistemicVoid := True;
        end;
        if LStopPath.Decision.LivelockDetected then
        begin
          LHasLivelock := True;
        end;
        if LStopPath.Decision.HasSuppressedBytes and
          ByteMaskHas(LStopPath.Decision.SuppressedBytes,
          Byte(AChoice.Link.Value[1])) then
        begin
          Exit;
        end;
      end
      else
      begin
        LStopPath := Default(TStopPath);
        LStopPath.Decision.Effective := AChoice.StopChance;
      end;
      AddChoice(AParent, AChoice, LMask, True, LActive, LStep.Signal,
        LStopPath, LHardRejected);
      AddChoice(AParent, AChoice, LMask, False, LActive, LStep.Signal,
        LStopPath, LHardRejected);
    end;

  begin
    ATwinInvalidated := False;
    LPrefix := APrompt;
    LRemaining := AOptions.MaxBytes;
    LParentScore := 0;
    LPrevStreamLen := 0;
    if AParent >= 0 then
    begin
      LPrefix := LPrefix + LPaths[AParent].Text;
      Dec(LRemaining, Length(LPaths[AParent].Text));
      LParentScore := LPaths[AParent].LogScore;
      LPrevStreamLen := Length(LPrefix) - Length(LPaths[AParent].Node.Value);
    end;
    LStepClouds := StepCloudLimits(AOptions.CloudLookup, LCloudProbesUsed,
      LCloudReadsUsed, LCloudTransUsed, AReply.CloudLimited);
    LActive := ExploreCached(AReader, LPrefix, AHistory, nil, AOptions.Lookup,
      AOptions.Mask, LStepClouds, AOptions.CloudMask, LCache);
    Inc(LCloudProbesUsed, LActive.Clouds.Probes);
    Inc(LCloudReadsUsed, LActive.Clouds.Reads);
    Inc(LCloudTransUsed, LActive.Clouds.Transitions);
    ObserveRead(AReply, LActive);
    LLimit := gbNone;
    LFailure := Available(LActive, LPrefix, AHistory, nil, LRemaining, LChoices,
      LLimit, LTooLongScore, LStepClouds, AOptions.CloudMask,
      AParent < 0, Length(APrompt), -1, LUseProviders);
    if (LTooLongScore <> NegInfinity) and
      ((AParent < 0) or LPaths[AParent].OwnerValid) then
    begin
      LByteFrontier := Max(LByteFrontier, LParentScore + LTooLongScore);
    end;
    LMask := nil;
    LLastMaskCue := '';
    LLastSource := 0;
    LLastSourceCue := '';
    LSourceLoaded := False;
    LStartCount := LCount;
    LHasEmptyChoice := False;
    LBoundarySeen := False;
    LBoundaryDecision := Default(TStopDecision);
    LBoundaryEvaluations := 0;
    LBoundaryFused := False;
    LPrefixRequiresZeroByteStop := False;
    LPrefixBlocksContinue := False;
    LPrefixHasSuppressedBytes := False;
    LPrefixSuppressedBytes := Default(TByteMask256);
    LPrefixEmptyForbidsStop := False;
    LPrefixVoidedTwins := False;
    LHardRejected := False;
    if LFailure <> grComplete then
    begin
      if (LFailure = grNoEvidence) and LUseProviders and LHasWinnerProviders and
        (AParent >= 0) then
      begin
        InitProviderStepBase;
        LBoundaryChoice := Default(TPrediction);
        LBoundaryChoice.Source := LPaths[AParent].Node.Target;
        LBoundaryChoice.Link.Cue := LPaths[AParent].Node.Value;
        LBoundaryChoice.Link.Target := LBoundaryChoice.Source;
        LBoundaryChoice.Link.Value := '';
        LBoundaryChoice.Probability := 1.0;
        LBoundaryChoice.StopChance := 1.0;
        EvaluateBoundaryAtPrefix(LBoundaryChoice, False);
        if LBoundaryEvaluations = 1 then
        begin
          LBoundaryFused := RebaseTerminalTwin(AParent, LBoundaryDecision);
          ATwinInvalidated := ATwinInvalidated or LBoundaryFused;
        end;
        if LPrefixEmptyForbidsStop then
        begin
          ATwinInvalidated := InvalidateTerminalTwins(AParent) or
            ATwinInvalidated;
        end
        else if LPrefixVoidedTwins then
        begin
          ATwinInvalidated := VoidTerminalTwins(AParent) or ATwinInvalidated;
        end;
        if LCount > LStartCount then
        begin
          Exit;
        end;
      end;
      if (AParent = LBest) or ATwinInvalidated then
      begin
        LReason := LFailure;
        LBudget := LLimit;
        RememberOpen(LActive, LPrefix);
      end;
      Exit;
    end;
    LMask := OriginalDomain(LActive, LChoices[0].Link.Cue);
    LLastMaskCue := LChoices[0].Link.Cue;
    InitProviderStepBase;
    if (Length(LChoices) > MaximumPathStates - LCount) and
      not (LUseProviders and (APolicy.Mode = smExplore)) then
    begin
      LExtent := Length(LChoices[0].Link.Value);
      LSame := True;
      for LChoice in LChoices do
      begin
        LSame := LSame and (Length(LChoice.Link.Value) = LExtent) and
          (LChoice.StopChance = 1);
      end;
      if LSame then
      begin
        LTies := 1;
        while (LTies < Length(LChoices)) and
          (LChoices[LTies].Probability = LChoices[0].Probability) do
        begin
          Inc(LTies);
        end;
        SetLength(LChoices, LTies);
        if CollapseExtent(LChoices, LExtent, NodeSeed(AOptions.Seed, LDepth),
          AOptions.MaxBacktracks, LPick) = csResolved then
        begin
          LHardRejected := False;
          Offer(LChoices[LPick]);
          if LHardRejected and (AParent = LBest) then
          begin
            RememberOpen(LActive, LPrefix);
          end;
          Exit;
        end;
      end;
    end;
    if LUseProviders then
    begin
      { Phase 1: evaluate the pre-emission boundary AT LPrefix (Value=''). }
      for LChoice in LChoices do
      begin
        if LChoice.Link.Value = '' then
        begin
          LHasEmptyChoice := True;
          if LCount >= MaximumPathStates then
          begin
            LTruncated := True;
            Break;
          end;
          EvaluateBoundaryAtPrefix(LChoice, True);
        end;
      end;
      if (not LHasEmptyChoice) and (not LTruncated) and
        LHasWinnerProviders and (Length(LChoices) > 0) then
      begin
        LBoundaryChoice := Default(TPrediction);
        LBoundaryChoice.Source := LChoices[0].Source;
        LBoundaryChoice.Link.Cue := LChoices[0].Link.Cue;
        LBoundaryChoice.Link.Target := LChoices[0].Source;
        LBoundaryChoice.Link.Value := '';
        LBoundaryChoice.Probability := 1.0;
        LBoundaryChoice.StopChance := 1.0;
        EvaluateBoundaryAtPrefix(LBoundaryChoice, False);
      end;
      if AParent >= 0 then
      begin
        if LBoundaryEvaluations = 1 then
        begin
          LBoundaryFused := RebaseTerminalTwin(AParent, LBoundaryDecision);
          ATwinInvalidated := ATwinInvalidated or LBoundaryFused;
        end;
        if LPrefixEmptyForbidsStop then
        begin
          ATwinInvalidated := InvalidateTerminalTwins(AParent) or
            ATwinInvalidated;
        end
        else if LPrefixVoidedTwins then
        begin
          ATwinInvalidated := VoidTerminalTwins(AParent) or ATwinInvalidated;
        end;
      end;
      if APolicy.SharedBoundaries and APolicy.AllowSoftDirectives and
        (AParent >= 0) and
        ((ABoundaryProbe and not LBoundaryFused) or
        (LBoundaryFused and
        (LPaths[AParent].LogScore < LComplete) and
        (not LCloudContinue or
        (LPaths[AParent].LogScore < LComplete - 4.0)))) then
      begin
        Exit;
      end;
      { Phase 2: evaluate non-empty continuations leaving LPrefix. }
      if (not LPrefixRequiresZeroByteStop) and (not LPrefixBlocksContinue) then
      begin
        for LChoice in LChoices do
        begin
          if LChoice.Link.Value = '' then
          begin
            Continue;
          end;
          if LCount >= MaximumPathStates then
          begin
            LTruncated := True;
            Break;
          end;
          Offer(LChoice);
        end;
      end;
      if (LCount = LStartCount) and (AParent = LBest) and
        (not LHasProviderConflict) and (not LHasBudgetVoid) and
        (not LHasEpistemicVoid) and (not LHasLivelock) then
      begin
        LReason := grContradiction;
        LBudget := gbNone;
        RememberOpen(LActive, LPrefix);
      end;
    end
    else
    begin
      for LChoice in LChoices do
      begin
        if LCount >= MaximumPathStates then
        begin
          LTruncated := True;
          Break;
        end;
        Offer(LChoice);
      end;
    end;
    if LHardRejected and (AParent = LBest) then
    begin
      RememberOpen(LActive, LPrefix);
    end
    else if (LBest >= 0) and (LStates[LBest].Parent = AParent) and
      (LDepth + 1 = AOptions.MaxRounds) then
    begin
      { Reuse only already activated links at the round boundary. }
      RememberOpen(LActive, APrompt + LPaths[LBest].Text);
    end;
  end;

begin
  ATrace := Default(TStopTrace);
  LBoundaries := nil;
  LUseProviders := APolicy.Count > 0;
  LHasWinnerProviders := LUseProviders and PolicyHasWinnerProviders(APolicy);
  LCanHardDirectives := LUseProviders and PolicyCanEmitHardDirectives(APolicy);
  CheckOptions(AReader, AOptions);
  Result := Default(TReplyGraph);
  Result.ModelId := AReader.ModelId;
  Result.Revision := AReader.Revision;
  if APolicy.GraphRanker <> nil then
  begin
    if (APolicy.GraphRanker.ModelId <> Result.ModelId) or
      (APolicy.GraphRanker.Revision <> Result.Revision) then
    begin
      raise EArgumentException.Create('Graph ranker does not match the pinned reader');
    end;
  end;
  if (APolicy.GraphRanker <> nil) or (ACandidates <> nil) then
  begin
    SetLength(LRanked, MaximumPathStates);
  end;
  if APolicy.Trust <> nil then
  begin
    CheckTrustRevision(APolicy.Trust, Result.ModelId, Result.Revision);
    CheckTrustProviders(APolicy);
  end;
  Result.Diagnostics.ReadStatus := rsReady;
  Result.Uncertainty := 1;
  LCache := Default(TExplorationCache);
  SetLength(LStates, MaximumPathStates);
  SetLength(LPaths, MaximumPathStates);
  LAtlasIslands := 0;
  LAtlasClouds := 0;
  LRevTotalStop := 0;
  LRevTotalCont := 0;
  if LUseProviders then
  begin
    LAtlasIslands := AReader.IslandCount;
    LAtlasClouds := AReader.CloudCount;
    LRevTotalStop := AReader.RevisionStopCount;
    LRevTotalCont := AReader.RevisionContCount;
    SetLength(LStopPaths, MaximumPathStates);
    if (APolicy.CaptureRegions or APolicy.SharedBoundaries) and
      LHasWinnerProviders then
    begin
      SetLength(LBoundaries, MaximumPathStates + 1);
    end;
  end;
  LOpen := Default(TReplyNode);
  LBest := -1;
  LCount := 0;
  LDepth := 0;
  LAttempts := 0;
  LReason := grNoEvidence;
  LBudget := gbNone;
  LTruncated := False;
  LSearchBudget := gbNone;
  LFrontier := NegInfinity;
  LByteFrontier := NegInfinity;
  LComplete := NegInfinity;
  LHasTerminal := False;
  LHasNonVoidTerminal := False;
  LHasProviderConflict := False;
  LHasBudgetVoid := False;
  LBudgetVoidIsExtent := False;
  LHasEpistemicVoid := False;
  LHasLivelock := False;
  FillChar(LStateMap, SizeOf(LStateMap), 0);
  FillChar(LInitialSet, SizeOf(LInitialSet), 0);
  FillChar(LHardSlot, SizeOf(LHardSlot), 0);
  LRedundantClouds := nil;
  LStateCount := 1;
  LMaxCloudStates := MaximumActiveCloudStates;
  if (AOptions.CloudLookup.MaxActiveStates > 0) and
    (AOptions.CloudLookup.MaxActiveStates < LMaxCloudStates) then
  begin
    LMaxCloudStates := AOptions.CloudLookup.MaxActiveStates;
  end;
  LHardLayer0 := False;
  LCloudStateLimited := False;
  LHardCloudRejected := False;
  LInitialStates := nil;
  LResolvedClouds := nil;
  LFallbackClouds := nil;
  LNodeCloudTargets := nil;
  LCloudProbesUsed := 0;
  LCloudReadsUsed := 0;
  LCloudTransUsed := 0;
  Result.Rounds := 1;
  LTwinInvalidated := False;
  Propose(-1, Result, False, LTwinInvalidated);
  LParent := 0;
  while (LParent < LCount) and not LTruncated do
  begin
    if APolicy.GraphRanker <> nil then
    begin
      LParent := NextRankedBranch;
      if LParent < 0 then
      begin
        Break;
      end;
    end;
    LDepth := LStates[LParent].Layer + 1;
    if not LStates[LParent].Terminal and LPaths[LParent].OwnerValid and
      (LDepth >= AOptions.MaxRounds) then
    begin
      LFrontier := Max(LFrontier, LPaths[LParent].LogScore);
    end;
    LCloudContinue := AOptions.CloudLookup.Enabled and
      AOptions.CloudLookup.UseInCollapse and
      LPaths[LParent].OwnerValid and LPaths[LParent].CloudValid and
      (LPaths[LParent].CloudHard or (LPaths[LParent].CloudStepPos > 0));
    if LUseProviders and LPaths[LParent].OwnerValid and
      LPaths[LParent].CloudValid and
      LStopPaths[LParent].Decision.SiteForbidsStop then
    begin
      LCloudContinue := True;
    end;
    LNormalExpand := (LPaths[LParent].LogScore >= LComplete) or
      (LCloudContinue and (LPaths[LParent].LogScore >= LComplete - 4.0));
    LTwinProbe := (not LNormalExpand) and LUseProviders and
      not LStates[LParent].Terminal and (LDepth < AOptions.MaxRounds) and
      LPaths[LParent].OwnerValid and LPaths[LParent].CloudValid and
      (LPaths[LParent].LogScore >= LComplete - 8.0) and
      HasWinningTerminalTwin(LParent);
    if LTwinProbe and APolicy.SharedBoundaries and
      APolicy.AllowSoftDirectives then
    begin
      if (APolicy.MaxSoftBoundaryProbes = 0) or
        ((APolicy.MaxSoftBoundaryProbes > 0) and
        (ATrace.SoftBoundaryProbes >= APolicy.MaxSoftBoundaryProbes)) then
      begin
        Inc(ATrace.SoftBoundarySkipped);
        LTwinProbe := False;
      end
      else
      begin
        Inc(ATrace.SoftBoundaryProbes);
      end;
    end;
    if not LStates[LParent].Terminal and (LDepth < AOptions.MaxRounds) and
      (LNormalExpand or LTwinProbe) then
    begin
      if LTwinProbe then
      begin
        LSavedCount := LCount;
        LSavedBest := LBest;
        LSavedReason := LReason;
        LSavedBudget := LBudget;
        LSavedOpen := LOpen;
        LSavedComplete := LComplete;
        LSavedHasTerminal := LHasTerminal;
        LSavedHasNonVoid := LHasNonVoidTerminal;
        LSavedHasConflict := LHasProviderConflict;
        LSavedHasBudgetVoid := LHasBudgetVoid;
        LSavedBudgetExtent := LBudgetVoidIsExtent;
        LSavedHasEpistemic := LHasEpistemicVoid;
        LSavedHasLivelock := LHasLivelock;
        LSavedRounds := Result.Rounds;
        LSavedTruncated := LTruncated;
        LTwinInvalidated := False;
        Propose(LParent, Result, True, LTwinInvalidated);
        if not LTwinInvalidated then
        begin
          LCount := LSavedCount;
          LBest := LSavedBest;
          LReason := LSavedReason;
          LBudget := LSavedBudget;
          LOpen := LSavedOpen;
          LComplete := LSavedComplete;
          LHasTerminal := LSavedHasTerminal;
          LHasNonVoidTerminal := LSavedHasNonVoid;
          LHasProviderConflict := LSavedHasConflict;
          LHasBudgetVoid := LSavedHasBudgetVoid;
          LBudgetVoidIsExtent := LSavedBudgetExtent;
          LHasEpistemicVoid := LSavedHasEpistemic;
          LHasLivelock := LSavedHasLivelock;
          Result.Rounds := LSavedRounds;
          LTruncated := LSavedTruncated;
        end
        else if (LCount > LSavedCount) and (LDepth + 1 > Result.Rounds) then
        begin
          Result.Rounds := LDepth + 1;
        end;
      end
      else
      begin
        if LDepth < Result.Rounds then
        begin
          Inc(LAttempts);
        end;
        if LAttempts > AOptions.MaxBacktracks then
        begin
          LBudget := gbBacktracks;
          LSearchBudget := gbBacktracks;
          LReason := grBudget;
          Break;
        end;
        Result.Rounds := Max(Result.Rounds, LDepth + 1);
        LTwinInvalidated := False;
        Propose(LParent, Result, False, LTwinInvalidated);
      end;
    end;
    if APolicy.GraphRanker = nil then
    begin
      Inc(LParent);
    end;
  end;
  if LTruncated then
  begin
    LReason := grBudget;
    LBudget := gbExtent;
    LSearchBudget := gbExtent;
  end;
  if (LSearchBudget = gbNone) and
    ((LFrontier > LComplete) or (LByteFrontier > LComplete)) then
  begin
    if LByteFrontier >= LFrontier then
    begin
      LSearchBudget := gbBytes;
    end
    else
    begin
      LSearchBudget := gbRounds;
    end;
  end;
  if LHardLayer0 and (LBest >= 0) then
  begin
    LBest := -1;
    for LIndex := 0 to LCount - 1 do
    begin
      if not LStates[LIndex].Terminal and LPaths[LIndex].OwnerValid and
        LPaths[LIndex].CloudValid then
      begin
        LRoot := LIndex;
        while LStates[LRoot].Parent >= 0 do
        begin
          LRoot := LStates[LRoot].Parent;
        end;
        LHasAllowedInitial := False;
        for LStepTrans in LStates[LRoot].CloudTransitions do
        begin
          if (LStepTrans.PrevState > 0) and
            LInitialSet[LStepTrans.PrevState] then
          begin
            LHasAllowedInitial := True;
            Break;
          end;
        end;
        if LHasAllowedInitial and PreferPartial(LIndex, LBest) then
        begin
          LBest := LIndex;
        end;
      end;
    end;
  end;
  if LHardCloudRejected then
  begin
    if LSearchBudget = gbNone then
    begin
      LSearchBudget := gbExtent;
    end;
    if not LHasTerminal then
    begin
      LReason := grBudget;
      LBudget := gbExtent;
    end;
  end;
  Result.CloudLimited := Result.CloudLimited or LCloudStateLimited;
  SetLength(LStates, LCount);
  if APolicy.GraphRanker <> nil then
  begin
    NormalizeRankWeights;
  end;
  if ACandidates <> nil then
  begin
    SetLength(ACandidates^, LCount);
    LIndex := 0;
    for LWalk := 0 to LCount - 1 do
    begin
      if LStates[LWalk].Terminal and not LStates[LWalk].SiteForbidsStop and
        (LStates[LWalk].BoundarySocket <> bsVoid) and
        LPaths[LWalk].OwnerValid and LPaths[LWalk].CloudValid then
      begin
        ACandidates^[LIndex] := LRanked[LWalk].Path;
        Inc(LIndex);
      end;
    end;
    SetLength(ACandidates^, LIndex);
  end;
  LSelected := LBest;
  if LHasTerminal then
  begin
    LInitialStates := nil;
    if not LHardLayer0 then
    begin
      SetLength(LInitialStates, 1);
      LInitialStates[0] := 0;
    end;
    for LIndex := 1 to LStateCount - 1 do
    begin
      if LInitialSet[LIndex] and
        (LHardSlot[LIndex] or
        not ContainsCloudId(LRedundantClouds, LStateMap[LIndex].CloudId)) then
      begin
        SetLength(LInitialStates, Length(LInitialStates) + 1);
        LInitialStates[High(LInitialStates)] := Byte(LIndex);
      end;
    end;
    if Length(LInitialStates) = 0 then
    begin
      SetLength(LInitialStates, 1);
      LInitialStates[0] := 0;
    end;
    LSolved := CollapsePaths(LStates, LInitialStates, AOptions.Seed,
      AOptions.MaxBacktracks, LLeaf, LResolvedClouds);
    if (LSolved = csResolved) and (LComplete <> NegInfinity) then
    begin
      { Equal complete paths receive equal shares regardless of their
        length. Padding frequency in a lattice is not reply evidence. }
      LTolerance := 1e-12 * Max(1.0, Abs(LComplete));
      LHasCloudSelection := False;
      LHasSequenceCloud := False;
      LHasHardCloud := False;
      if AOptions.CloudLookup.Enabled and AOptions.CloudLookup.UseInCollapse then
      begin
        LWalk := LLeaf;
        while LWalk >= 0 do
        begin
          if LPaths[LWalk].CloudHard then
          begin
            LHasHardCloud := True;
          end;
          LWalk := LStates[LWalk].Parent;
        end;
        if LPaths[LLeaf].CloudIsSequence and
          (LStates[LLeaf].Layer <= High(LResolvedClouds)) and
          (LResolvedClouds[LStates[LLeaf].Layer] > 0) then
        begin
          LHasSequenceCloud := True;
        end;
        for LIndex := 0 to High(LStates) do
        begin
          if (LIndex <> LLeaf) and LStates[LIndex].Terminal and
            (LStates[LIndex].BoundarySocket <> bsVoid) and
            not LStates[LIndex].SiteForbidsStop and
            LPaths[LIndex].OwnerValid and LPaths[LIndex].CloudValid and
            (LPaths[LIndex].LogScore >= LComplete - LTolerance) then
          begin
            LWalkA := LLeaf;
            LWalkB := LIndex;
            while (LWalkA >= 0) and (LWalkB >= 0) and
              (LStates[LWalkA].Layer > LStates[LWalkB].Layer) do
            begin
              if (LStates[LWalkA].Layer <= High(LResolvedClouds)) and
                (LResolvedClouds[LStates[LWalkA].Layer] > 0) then
              begin
                LHasCloudSelection := True;
              end;
              LWalkA := LStates[LWalkA].Parent;
            end;
            while (LWalkA >= 0) and (LWalkB >= 0) and
              (LStates[LWalkB].Layer > LStates[LWalkA].Layer) do
            begin
              LWalkB := LStates[LWalkB].Parent;
            end;
            while (LWalkA >= 0) and (LWalkB >= 0) and (LWalkA <> LWalkB) do
            begin
              if (LStates[LWalkA].Layer <= High(LResolvedClouds)) and
                (LResolvedClouds[LStates[LWalkA].Layer] > 0) then
              begin
                LHasCloudSelection := True;
              end;
              LWalkA := LStates[LWalkA].Parent;
              LWalkB := LStates[LWalkB].Parent;
            end;
          end;
        end;
      end;
      if not (LHasHardCloud or
        (LHasSequenceCloud and (LPaths[LLeaf].LogScore >= LComplete - Ln(4.0))) or
        (LHasCloudSelection and
        (LPaths[LLeaf].LogScore >= LComplete - LTolerance))) then
      begin
        LTies := 0;
        for LIndex := 0 to High(LStates) do
        begin
          if LStates[LIndex].Terminal and
            (LStates[LIndex].BoundarySocket <> bsVoid) and
            not LStates[LIndex].SiteForbidsStop and
            LPaths[LIndex].OwnerValid and LPaths[LIndex].CloudValid and
            (LPaths[LIndex].LogScore >= LComplete - LTolerance) then
          begin
            Inc(LTies);
          end;
        end;
        if LTies > 0 then
        begin
          LTie := Integer((((QWord(AOptions.Seed) * 2654435761 + 1013904223)
            and $FFFFFFFF) * QWord(LTies)) shr 32);
          LRequired := -1;
          for LIndex := 0 to High(LStates) do
          begin
            if LStates[LIndex].Terminal and
              (LStates[LIndex].BoundarySocket <> bsVoid) and
              not LStates[LIndex].SiteForbidsStop and
              LPaths[LIndex].OwnerValid and LPaths[LIndex].CloudValid and
              (LPaths[LIndex].LogScore >= LComplete - LTolerance) then
            begin
              if LTie = 0 then
              begin
                LRequired := LIndex;
                Break;
              end;
              Dec(LTie);
            end;
          end;
          if (LRequired >= 0) and (LLeaf <> LRequired) then
          begin
            LFallback := LLeaf;
            LFallbackClouds := Copy(LResolvedClouds);
            { Tighten only the stop lane. Propagation reopens incompatible
              predecessors and island bindings in the other lanes. }
            for LIndex := 0 to High(LStates) do
            begin
              if LIndex = LRequired then
              begin
                LStates[LIndex].Terminal := True;
              end
              else
              begin
                LStates[LIndex].Terminal := False;
                if LStates[LIndex].BoundarySocket in
                  [bsAllowsStop, bsRequiresStop, bsZeroByteVacuum] then
                begin
                  LStates[LIndex].BoundarySocket := bsLiveOnly;
                end;
              end;
            end;
            LSolved := CollapsePaths(LStates, LInitialStates, AOptions.Seed,
              AOptions.MaxBacktracks, LLeaf, LResolvedClouds);
            if LSolved <> csResolved then
            begin
              if LSolved = csLimit then
              begin
                LSearchBudget := gbBacktracks;
              end;
              LLeaf := LFallback;
              LResolvedClouds := LFallbackClouds;
              LSolved := csResolved;
            end;
          end;
        end;
      end;
    end;
    if LSolved = csResolved then
    begin
      LSelected := LLeaf;
      LReason := grComplete;
      LBudget := LSearchBudget;
    end
    else if LSolved = csLimit then
    begin
      LReason := grBudget;
      LBudget := gbBacktracks;
      LSearchBudget := gbBacktracks;
    end
    else if LUseProviders then
    begin
      if LHasProviderConflict then
      begin
        LReason := grContradiction;
        LBudget := gbNone;
      end
      else if LHasBudgetVoid and not LHasNonVoidTerminal then
      begin
        LReason := grBudget;
        if LBudgetVoidIsExtent then
        begin
          LBudget := gbExtent;
        end
        else
        begin
          LBudget := gbLookup;
        end;
      end
      else if LHasEpistemicVoid and not LHasNonVoidTerminal then
      begin
        LReason := grNoEvidence;
        LBudget := gbNone;
      end
      else if LHasLivelock and not LHasNonVoidTerminal then
      begin
        LReason := grRepeated;
        LBudget := gbNone;
      end
      else
      begin
        LReason := grContradiction;
      end;
    end
    else
    begin
      LReason := grContradiction;
    end;
  end
  else if LUseProviders then
  begin
    if LHasProviderConflict then
    begin
      LReason := grContradiction;
      LBudget := gbNone;
    end
    else if LHasLivelock then
    begin
      LReason := grRepeated;
      LBudget := gbNone;
    end
    else if LHasBudgetVoid and (LReason in [grNoEvidence, grContradiction]) then
    begin
      LReason := grBudget;
      if LBudgetVoidIsExtent then
      begin
        LBudget := gbExtent;
      end
      else
      begin
        LBudget := gbLookup;
      end;
    end
    else if LHasEpistemicVoid and not (LReason in [grBudget, grRepeated]) then
    begin
      LReason := grNoEvidence;
      LBudget := gbNone;
    end;
  end;
  Result.Reason := LReason;
  Result.Diagnostics.Budget := LBudget;
  Result.Diagnostics.SearchLimited := LSearchBudget <> gbNone;
  if LSelected >= 0 then
  begin
    Result.HasCandidate := True;
    Result.Output := LPaths[LSelected].Text;
    if APolicy.GraphRanker <> nil then
    begin
      Result.Diagnostics.RankReward := LRanked[LSelected].Reward;
    end;
    Result.Uncertainty := 0;
    SetLength(Result.Nodes, LStates[LSelected].Layer + 1);
    SetLength(LNodeCloudTargets, Length(Result.Nodes));
    if LUseProviders then
    begin
      SetLength(ATrace.Steps, Length(Result.Nodes));
      if Length(LBoundaries) > 0 then
      begin
        SetLength(ATrace.Boundaries, Length(Result.Nodes) + 1);
        ATrace.Boundaries[0] := LBoundaries[0];
        { A terminal twin is never expanded. Its live twin may have been
          probed at exactly the same prefix before the solver selected it. }
        if LStates[LSelected].Terminal and (LPaths[LSelected].Node.Value <> '') then
        begin
          for LIndex := 0 to LCount - 1 do
          begin
            if (Length(LBoundaries[LIndex + 1].Votes) > 0) and
              (LStates[LIndex].Parent = LStates[LSelected].Parent) and
              (LPaths[LIndex].Node.Source = LPaths[LSelected].Node.Source) and
              (LPaths[LIndex].Node.Target = LPaths[LSelected].Node.Target) and
              (LPaths[LIndex].Node.Cue = LPaths[LSelected].Node.Cue) and
              (LPaths[LIndex].Node.Given = LPaths[LSelected].Node.Given) and
              (LPaths[LIndex].Node.Value = LPaths[LSelected].Node.Value) and
              (LPaths[LIndex].Text = LPaths[LSelected].Text) then
            begin
              ATrace.Boundaries[Length(Result.Nodes)] := LBoundaries[LIndex + 1];
              Break;
            end;
          end;
        end;
      end;
    end;
    while LSelected >= 0 do
    begin
      if LUseProviders then
      begin
        ATrace.Steps[LStates[LSelected].Layer] := LStopPaths[LSelected].Decision;
        if (Length(LBoundaries) > 0) and (Length(LBoundaries[LSelected + 1].Votes) > 0) then
        begin
          ATrace.Boundaries[LStates[LSelected].Layer + 1] := LBoundaries[LSelected + 1];
        end;
      end;
      Result.Nodes[LStates[LSelected].Layer] := LPaths[LSelected].Node;
      LNodeCloudTargets[LStates[LSelected].Layer] :=
        LPaths[LSelected].CloudTarget;
      Result.Uncertainty := Max(Result.Uncertainty, 1 - LPaths[LSelected].Node.Strength);
      LSelected := LStates[LSelected].Parent;
    end;
    if (Result.Reason = grComplete) and AOptions.CloudLookup.Enabled and
      AOptions.CloudLookup.UseInCollapse and
      (Length(LResolvedClouds) = Length(Result.Nodes)) then
    begin
      for LIndex := 0 to High(Result.Nodes) do
      begin
        if (LResolvedClouds[LIndex] > 0) and
          (LResolvedClouds[LIndex] < LStateCount) then
        begin
          Result.Nodes[LIndex].CloudId :=
            LStateMap[LResolvedClouds[LIndex]].CloudId;
          AppendCloudId(Result.Nodes[LIndex].CloudDependencies,
            Result.Nodes[LIndex].CloudId, 64);
        end
        else if LNodeCloudTargets[LIndex] > 0 then
        begin
          Result.Nodes[LIndex].CloudId := 0;
          Result.Nodes[LIndex].PriorCloudId := 0;
          Result.Nodes[LIndex].CloudDependencies := nil;
        end;
        if (LIndex > 0) and (LResolvedClouds[LIndex - 1] > 0) and
          (LResolvedClouds[LIndex - 1] < LStateCount) then
        begin
          Result.Nodes[LIndex].PriorCloudId :=
            LStateMap[LResolvedClouds[LIndex - 1]].CloudId;
        end;
      end;
    end;
    if Result.Reason <> grComplete then
    begin
      LOpen.Open := True;
      LOpen.Parent := High(Result.Nodes);
      SetLength(Result.Nodes, Length(Result.Nodes) + 1);
      Result.Nodes[High(Result.Nodes)] := LOpen;
      Result.Unresolved := 1;
    end;
  end;
end;

function RefineGraph(const AReader: TMuseReader; const APrompt: RawByteString;
  const AHistory: TMuseSpans; const AOptions: TGenerationOptions;
  const AGraph: TReplyGraph): TReplyGraph;
var
  LCurrent: TReplyNodes;
  LNext: TReplyNodes;
  LSeen: array of TReplyNodes;
  LCache: TExplorationCache;
  LActive: TActivation;
  LContext: TMuseSpans;
  LContextCount: Integer;
  LPartial: TMuseSpans;
  LCue: RawByteString;
  LOutput: RawByteString;
  LChoices: TPredictions;
  LAllowed: TPredictions;
  LChoice: TPrediction;
  LScore: Double;
  LBestScore: Double;
  LMax: Double;
  LIndex: Integer;
  LOther: Integer;
  LSelected: Integer;
  LExtent: Integer;
  LReason: TGenerationReason;
  LUncertainty: Double;
  LChanged: Integer;
  LStable: Boolean;
  LTerminal: array of Boolean;
  LMass: Double;
  LTooLongScore: Double;
  LRoundByteLimited: Boolean;
  LBestByteLimited: Boolean;
  LDomain: TMuseSpans;
  LNodeActive: TActivation;
  LNodeClouds: TCloudActivation;
  LNodeSignal: TCloudCandidateSignal;
  LStepClouds: TCloudLookupLimits;
  LCloudProbesUsed: Integer;
  LCloudReadsUsed: Integer;
  LCloudTransUsed: Integer;
begin
  CheckOptions(AReader, AOptions);
  Result := Default(TReplyGraph);
  Result.ModelId := AReader.ModelId;
  Result.Revision := AReader.Revision;
  Result.Uncertainty := 1;
  Result.Diagnostics.ReadStatus := rsReady;
  Result.Reason := grIncompatible;
  if IsNan(AGraph.Uncertainty) or IsInfinite(AGraph.Uncertainty) or
    (AGraph.Uncertainty < 0) or (AGraph.Uncertainty > 1) or
    ((AGraph.ModelId <> '') and (AGraph.ModelId <> Result.ModelId)) or
    ((AGraph.Revision <> '') and (AGraph.Revision <> Result.Revision)) then
  begin
    Exit;
  end;
  LCurrent := Copy(AGraph.Nodes);
  if Length(LCurrent) = 0 then
  begin
    AppendOpen(LCurrent);
  end;
  LOutput := '';
  SetLength(LTerminal, Length(LCurrent));
  for LIndex := 0 to High(LCurrent) do
  begin
    if (LCurrent[LIndex].Parent < -1) or (LCurrent[LIndex].Parent >= LIndex) or
      ((Length(LCurrent[LIndex].Domain) > 0) and
      (not LCurrent[LIndex].Open or (LCurrent[LIndex].Value <> '')) and
      not ContainsValue(LCurrent[LIndex].Domain, LCurrent[LIndex].Value)) then
    begin
      Exit;
    end;
    LTerminal[LIndex] := True;
    if LCurrent[LIndex].Parent >= 0 then
    begin
      LTerminal[LCurrent[LIndex].Parent] := False;
    end;
    if not LCurrent[LIndex].Open then
    begin
      LOutput := LOutput + LCurrent[LIndex].Value;
    end;
  end;
  if AGraph.HasCandidate and ((LOutput <> AGraph.Output) or
    (Length(LOutput) > AOptions.MaxBytes)) then
  begin
    Exit;
  end;
  Result.Nodes := Copy(LCurrent);
  if AGraph.HasCandidate then
  begin
    Result.Output := LOutput;
    Result.HasCandidate := True;
    Result.Uncertainty := AGraph.Uncertainty;
  end;
  Result.Reason := grBudget;
  LCache := Default(TExplorationCache);
  LBestScore := NegInfinity;
  LBestByteLimited := False;
  LCloudProbesUsed := 0;
  LCloudReadsUsed := 0;
  LCloudTransUsed := 0;
  LSeen := nil;
  while Result.Rounds < AOptions.MaxRounds do
  begin
    Inc(Result.Rounds);
    SetLength(LPartial, 2 * Length(LCurrent));
    for LIndex := 0 to High(LCurrent) do
    begin
      LPartial[2 * LIndex] := LCurrent[LIndex].Cue;
      LPartial[2 * LIndex + 1] := LCurrent[LIndex].Value;
    end;
    LStepClouds := StepCloudLimits(AOptions.CloudLookup, LCloudProbesUsed,
      LCloudReadsUsed, LCloudTransUsed, Result.CloudLimited);
    LActive := ExploreCached(AReader, APrompt, AHistory, LPartial, AOptions.Lookup,
      AOptions.Mask, LStepClouds, AOptions.CloudMask, LCache);
    Inc(LCloudProbesUsed, LActive.Clouds.Probes);
    Inc(LCloudReadsUsed, LActive.Clouds.Reads);
    Inc(LCloudTransUsed, LActive.Clouds.Transitions);
    ObserveRead(Result, LActive);
    LNext := Copy(LCurrent);
    LOutput := '';
    LScore := 0;
    LChanged := 0;
    LUncertainty := 0;
    LRoundByteLimited := False;
    LReason := grComplete;
    for LIndex := 0 to High(LCurrent) do
    begin
      LCue := LCurrent[LIndex].Cue;
      if LCurrent[LIndex].Parent >= 0 then
      begin
        LCue := LCurrent[LCurrent[LIndex].Parent].Value;
        if LCurrent[LCurrent[LIndex].Parent].Open then
        begin
          LCue := LNext[LCurrent[LIndex].Parent].Value;
        end;
      end
      else if LCue = '' then
      begin
        LCue := APrompt;
      end;
      LContext := Copy(AHistory);
      LContextCount := Length(LContext);
      SetLength(LContext, LContextCount + Length(LCurrent) + 1);
      for LOther := 0 to High(LCurrent) do
      begin
        if (LOther <> LIndex) and (LCurrent[LOther].Value <> '') then
        begin
          LContext[LContextCount] := LCurrent[LOther].Value;
          Inc(LContextCount);
        end;
      end;
      if (LCue <> APrompt) and (APrompt <> '') then
      begin
        LContext[LContextCount] := APrompt;
        Inc(LContextCount);
      end;
      SetLength(LContext, LContextCount);
      LDomain := LCurrent[LIndex].Domain;
      if (LCurrent[LIndex].Parent >= 0) and (LCue <> LCurrent[LIndex].Cue) then
      begin
        LDomain := nil;
      end;
      LNodeActive := LActive;
      LNodeClouds := Default(TCloudActivation);
      LStepClouds := StepCloudLimits(AOptions.CloudLookup, LCloudProbesUsed,
        LCloudReadsUsed, LCloudTransUsed, Result.CloudLimited);
      if LStepClouds.Enabled and AReader.HasClouds then
      begin
        LNodeClouds := MatchClouds(AReader, LCue, LContext, nil,
          LStepClouds, AOptions.CloudMask, LCache.CloudCache);
        Inc(LCloudProbesUsed, LNodeClouds.Probes);
        Inc(LCloudReadsUsed, LNodeClouds.Reads);
        Inc(LCloudTransUsed, LNodeClouds.Transitions);
        ObserveCloudActivation(Result, LNodeClouds);
        LNodeActive.Clouds := LNodeClouds;
      end;
      LReason := Available(LNodeActive, LCue, LContext, LDomain,
        AOptions.MaxBytes - Length(LOutput), LChoices, Result.Diagnostics.Budget,
        LTooLongScore, LStepClouds, AOptions.CloudMask,
        LCurrent[LIndex].Parent < 0, -1, Ord(LTerminal[LIndex]));
      if LReason <> grComplete then
      begin
        if (Result.Diagnostics.Budget = gbBytes) and
          (LTooLongScore <> NegInfinity) then
        begin
          Result.Diagnostics.SearchLimited := True;
        end;
        Break;
      end;
      if Length(LDomain) = 0 then
      begin
        LDomain := OriginalDomain(LActive, LChoices[0].Link.Cue);
      end;
      LNext[LIndex].Domain := LDomain;
      LMax := 0;
      LAllowed := nil;
      LExtent := 0;
      for LChoice in LChoices do
      begin
        LMass := SegmentScore(LChoice.Probability, LChoice.StopChance, LTerminal[LIndex]);
        if LMass > LMax then
        begin
          LMax := LMass;
          LExtent := 0;
          LAllowed := nil;
        end;
        if (LMass > 0) and (LMass = LMax) then
        begin
          SetLength(LAllowed, Length(LAllowed) + 1);
          LAllowed[High(LAllowed)] := LChoice;
          LExtent := Max(LExtent, Length(LChoice.Link.Value));
        end;
      end;
      if (LMax = 0) and (LTooLongScore <> NegInfinity) then
      begin
        Result.Diagnostics.Budget := gbBytes;
        Result.Diagnostics.SearchLimited := True;
        LReason := grBudget;
        Break;
      end;
      if (LMax > 0) and (LTooLongScore > Ln(LMax)) then
      begin
        LRoundByteLimited := True;
      end;
      LSelected := -1;
      for LOther := 0 to High(LAllowed) do
      begin
        LChoice := LAllowed[LOther];
        if not LCurrent[LIndex].Open and (Length(LChoice.Link.Value) = LExtent) and
          (LCurrent[LIndex].Value = LChoice.Link.Value) and
          (LCurrent[LIndex].Given = LChoice.Link.Given) and
          (LCurrent[LIndex].Source = LChoice.Source) and
          (LCurrent[LIndex].Target = LChoice.Link.Target) then
        begin
          LSelected := LOther;
          Break;
        end;
      end;
      if (LSelected < 0) and (CollapseExtent(LAllowed, LExtent,
        NodeSeed(AOptions.Seed, LIndex), AOptions.MaxBacktracks, LSelected)
        <> csResolved) then
      begin
        LReason := grContradiction;
        Break;
      end;
      AssignChoice(LNext[LIndex], LAllowed[LSelected]);
      if AOptions.CloudLookup.Enabled and AOptions.CloudLookup.UseScoring and
        (Length(LNodeActive.Clouds.Clouds) > 0) then
      begin
        LNodeSignal := EvaluateCloudCandidate(LNodeActive.Clouds,
          LNext[LIndex].Target, LNext[LIndex].Value, Length(LCue),
          AOptions.CloudMask, AOptions.CloudLookup.UseSpatialBias,
          IslandPositionById(LNodeActive.Islands, LNext[LIndex].Target));
        ApplyNodeCloudSignal(LNext[LIndex], LNodeSignal);
      end
      else
      begin
        LNext[LIndex].CloudId := 0;
        LNext[LIndex].PriorCloudId := 0;
        LNext[LIndex].CloudDependencies := nil;
      end;
      if not LCurrent[LIndex].Open and (LCurrent[LIndex].Value <> LNext[LIndex].Value) then
      begin
        Inc(LChanged);
      end;
      LOutput := LOutput + LNext[LIndex].Value;
      LScore := LScore + Ln(LMax);
      LUncertainty := Max(LUncertainty, 1 - LNext[LIndex].Strength);
    end;
    if LReason <> grComplete then
    begin
      Result.Reason := LReason;
      Break;
    end;
    Inc(Result.Reopened, LChanged);
    LStable := SameNodes(LCurrent, LNext) or (Length(LCurrent) = 1);
    LScore := LScore / Max(1, Length(LOutput));
    if LStable or (LScore >= LBestScore) then
    begin
      LBestScore := LScore;
      LBestByteLimited := LRoundByteLimited;
      Result.HasCandidate := True;
      Result.Output := LOutput;
      Result.Nodes := LNext;
      Result.Uncertainty := LUncertainty;
    end;
    if LStable then
    begin
      Result.Reason := grComplete;
      Break;
    end;
    for LIndex := 0 to High(LSeen) do
    begin
      if SameNodes(LSeen[LIndex], LNext) then
      begin
        Result.Reason := grRepeated;
        Break;
      end;
    end;
    if Result.Reason = grRepeated then
    begin
      Break;
    end;
    SetLength(LSeen, Length(LSeen) + 1);
    LSeen[High(LSeen)] := LNext;
    LCurrent := LNext;
  end;
  if (Result.Reason = grBudget) and (Result.Diagnostics.Budget = gbNone) then
  begin
    Result.Diagnostics.Budget := gbRounds;
    Result.Diagnostics.SearchLimited := True;
  end
  else if LBestByteLimited then
  begin
    if Result.Diagnostics.Budget = gbNone then
    begin
      Result.Diagnostics.Budget := gbBytes;
    end;
    Result.Diagnostics.SearchLimited := True;
  end;
  for LIndex := 0 to High(Result.Nodes) do
  begin
    Inc(Result.Unresolved, Ord(Result.Nodes[LIndex].Open));
  end;
end;

function ContinueGraph(const AReader: TMuseReader; const APrompt: RawByteString;
  const AHistory: TMuseSpans; const AOptions: TGenerationOptions;
  const APrior: TReplyGraph): TReplyGraph;
var
  LTrace: TStopTrace;
begin
  Result := ContinueGraphWithStopping(AReader, APrompt, AHistory, AOptions, APrior,
    DefaultGenerationPolicy(AReader, AOptions), LTrace);
end;

function ContinueGraphWithStopping(const AReader: TMuseReader; const APrompt: RawByteString;
  const AHistory: TMuseSpans; const AOptions: TGenerationOptions;
  const APrior: TReplyGraph; const APolicy: TStopPolicy;
  out ATrace: TStopTrace): TReplyGraph;
var
  LDomainValue: RawByteString;
  LHistory: TMuseSpans;
  LId: Cardinal;
  LIsland: TMuseIsland;
  LLink: TIslandLink;
  LNode: TReplyNode;
  LCount: Integer;
  LMatch: RawByteString;
  LMatches: Integer;
  LTarget: TMuseIsland;

  procedure Remember(const AValue: RawByteString);
  var
    LIndex: Integer;
  begin
    if AValue <> '' then
    begin
      for LIndex := Length(AHistory) to LCount - 1 do
      begin
        if LHistory[LIndex] = AValue then
        begin
          Exit;
        end;
      end;
      if LCount >= Length(LHistory) then
      begin
        SetLength(LHistory, LCount + 1);
      end;
      LHistory[LCount] := AValue;
      Inc(LCount);
    end;
  end;

begin
  ATrace := Default(TStopTrace);
  if (AReader = nil) or (APrior.ModelId <> AReader.ModelId) or
    (APrior.Revision <> AReader.Revision) then
  begin
    Result := Default(TReplyGraph);
    Result.Reason := grIncompatible;
    Result.Uncertainty := 1;
    Exit;
  end;
  LHistory := Copy(AHistory);
  LCount := Length(LHistory);
  SetLength(LHistory, LCount + Length(APrior.Nodes) + 1);
  Remember(APrior.Output);
  for LNode in APrior.Nodes do
  begin
    if not LNode.Open or (LNode.Cue = '') or
      (Length(LNode.Domain) = 0) then
    begin
      Continue;
    end
    else
    begin
      { An unresolved alternative conditions the next turn only when it is
        still available under the pinned model and request mask. Prompt text
        never promotes its own bytes into prior history. }
      LMatches := 0;
      LMatch := '';
      if (AReader.FindSpan(LNode.Cue, LId) = rsReady) and
        (AReader.ReadIsland(LId, LIsland) = rsReady) then
      begin
        for LDomainValue in LNode.Domain do
        begin
          if (LDomainValue = '') and (LNode.Parent >= 0) then
          begin
            Continue;
          end;
          for LLink in LIsland.Links do
          begin
            if (LLink.Cue = LNode.Cue) and
              (LLink.Value = LDomainValue) and
              not ((AOptions.Mask.FromId = LIsland.Id) and
              (AOptions.Mask.ToId = LLink.Target)) and
              (AReader.ReadIsland(LLink.Target, LTarget) = rsReady) then
            begin
              if (LMatches = 0) or (LMatch <> LDomainValue) then
              begin
                Inc(LMatches);
                LMatch := LDomainValue;
              end;
              Break;
            end;
          end;
          if LMatches > 1 then
          begin
            Break;
          end;
        end;
      end;
      if (LMatches = 1) and (LMatch <> '') and (LMatch <> APrompt) then
      begin
        if not ((AOptions.CloudMask.FromCloudId <> 0) and
          (LNode.PriorCloudId = AOptions.CloudMask.FromCloudId) and
          ((AOptions.CloudMask.ToCloudId = 0) or
          (LNode.CloudId = AOptions.CloudMask.ToCloudId))) then
        begin
          Remember(LMatch);
        end;
      end;
    end;
  end;
  SetLength(LHistory, LCount);
  Result := GenerateWithStopping(AReader, APrompt, LHistory, AOptions, APolicy, ATrace);
end;

end.
