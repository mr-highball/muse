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

function DefaultGenerationOptions: TGenerationOptions;
function Generate(const AReader: TMuseReader; const APrompt: RawByteString;
  const AHistory: TMuseSpans; const AOptions: TGenerationOptions): TReplyGraph;
function GenerateWithStopping(const AReader: TMuseReader; const APrompt: RawByteString;
  const AHistory: TMuseSpans; const AOptions: TGenerationOptions;
  const APolicy: TStopPolicy; out ATrace: TStopTrace): TReplyGraph;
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
  muse.evaluation,
  muse.topology,
  muse.trust,
  muse.internal.collapse;

function DefaultGenerationOptions: TGenerationOptions;
begin
  Result := Default(TGenerationOptions);
  Result.Seed := 42;
  Result.MaxRounds := 16;
  Result.MaxBytes := 256;
  Result.MaxBacktracks := 64;
  Result.Lookup := DefaultLookupLimits;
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
  const ATerminal: Integer = -1): TGenerationReason;
var
  LItem: TPrediction;
  LItems: TPredictions;
  LCount: Integer;
  LTooLong: Boolean;
  LMissing: Boolean;
  LLocal: TMuseSpans;
  LLastCue: RawByteString;
  LTier: Integer;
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
    { The best reachable legal tier is fixed before testing byte and
      stop budgets. An empty reply can only occur at the root. }
    LTier := LIndex;
    if not AInitial and (LItem.Link.Value = '') then
    begin
      Continue;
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
  out ACycleLen: Integer): Boolean;
var
  LCopies: Integer;
  LFullLen: Integer;
  LGroundLen: Integer;
  LMaxPeriod: Integer;
  LMinCopies: Integer;
  LOffset: Integer;
  LOutLen: Integer;
  LPeriod: Integer;
  LRun: RawByteString;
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
    if (Length(ANode.Cue) >= LGroundLen) or (ANode.Given <> '') or
      (ASignal.Matched and ASignal.IsSequence and
      (ASignal.FromStepPos >= LPeriod)) then
    begin
      Continue;
    end;
    LRun := Copy(AFullText, LFullLen - LCopies * LPeriod + 1,
      LCopies * LPeriod);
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
    Default(TStopPolicy), LTrace);
end;

function GenerateWithStopping(const AReader: TMuseReader; const APrompt: RawByteString;
  const AHistory: TMuseSpans; const AOptions: TGenerationOptions;
  const APolicy: TStopPolicy; out ATrace: TStopTrace): TReplyGraph;
type
  TStopPath = record
    States: TStopStates;
    Decision: TStopDecision;
  end;
var
  LStates: TPathStates;
  LPaths: TProposals;
  LStopPaths: array of TStopPath;
  LUseProviders: Boolean;
  LAtlasIslands: Cardinal;
  LAtlasClouds: Cardinal;
  LCache: TExplorationCache;
  LCount: Integer;
  LParent: Integer;
  LBest: Integer;
  LLeaf: Integer;
  LFallback: Integer;
  LDepth: Integer;
  LComplete: Double;
  LHasTerminal: Boolean;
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
  LStateCount: Integer;
  LMaxCloudStates: Integer;
  LHardLayer0: Boolean;
  LCloudStateLimited: Boolean;
  LHardCloudRejected: Boolean;
  LCloudContinue: Boolean;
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
  begin
    LScore := SegmentScore(AChoice.Probability, AStopPath.Decision.Effective, AStop);
    if LScore <= 0 then
    begin
      Exit;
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
    if (AParent >= 0) and HasUngroundedCycle(AActive, LFullText, LNextText,
      LNode, LSignal, AReader.MaxSpan, LCycleLen) then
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
    LStates[LCount].CloudTransitions := LTransitions;
    LPaths[LCount].OwnerValid := ((AParent < 0) or LPaths[AParent].OwnerValid) and
      (not LStates[LCount].FollowsValue or
      (LStates[AParent].Target = LStates[LCount].Source));
    if AStop then
    begin
      LHasTerminal := True;
      if LPaths[LCount].OwnerValid and LPaths[LCount].CloudValid then
      begin
        LComplete := Max(LComplete, LPaths[LCount].LogScore);
      end;
    end
    else if LPaths[LCount].OwnerValid and LPaths[LCount].CloudValid and
      PreferPartial(LCount, LBest) then
    begin
      LBest := LCount;
      LBudget := gbRounds;
      LReason := grBudget;
      LOpen := Default(TReplyNode);
    end;
    Inc(LCount);
  end;

  procedure Propose(const AParent: Integer; var AReply: TReplyGraph);
  var
    LPrefix: RawByteString;
    LActive: TActivation;
    LChoices: TPredictions;
    LChoice: TPrediction;
    LMask: TMuseSpans;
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
    LParentStates: TStopStates;
    LResolvedTrust: TStopTrust;

    procedure Offer(const AChoice: TPrediction);
    var
      LStopPath: TStopPath;
    begin
      LStep.Choice := AChoice;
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
        Inc(ATrace.Proposals);
        EvaluateStopping(APolicy, LStep, LParentStates, LStopPath.States,
          LStopPath.Decision, LResolvedTrust);
      end
      else
      begin
        LStopPath.Decision.Effective := AChoice.StopChance;
      end;
      AddChoice(AParent, AChoice, LMask, True, LActive, LStep.Signal,
        LStopPath, LHardRejected);
      if AChoice.Link.Value <> '' then
      begin
        AddChoice(AParent, AChoice, LMask, False, LActive, LStep.Signal,
          LStopPath, LHardRejected);
      end;
    end;

  begin
    LPrefix := APrompt;
    LRemaining := AOptions.MaxBytes;
    LParentScore := 0;
    if AParent >= 0 then
    begin
      LPrefix := LPrefix + LPaths[AParent].Text;
      Dec(LRemaining, Length(LPaths[AParent].Text));
      LParentScore := LPaths[AParent].LogScore;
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
      AParent < 0, Length(APrompt));
    if (LTooLongScore <> NegInfinity) and
      ((AParent < 0) or LPaths[AParent].OwnerValid) then
    begin
      LByteFrontier := Max(LByteFrontier, LParentScore + LTooLongScore);
    end;
    if LFailure <> grComplete then
    begin
      if AParent = LBest then
      begin
        LReason := LFailure;
        LBudget := LLimit;
        RememberOpen(LActive, LPrefix);
      end;
      Exit;
    end;
    LMask := OriginalDomain(LActive, LChoices[0].Link.Cue);
    LParentStates := nil;
    if LUseProviders then
    begin
      LStep.Prompt := APrompt;
      LStep.Depth := LDepth;
      LStep.AtlasIslands := LAtlasIslands;
      LStep.AtlasClouds := LAtlasClouds;
      LStep.History := AHistory;
      if (APolicy.Trust <> nil) or APolicy.CaptureRegions then
      begin
        LStep.Regions := TrustRegions(LActive, Length(APrompt));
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
    LHardRejected := False;
    for LChoice in LChoices do
    begin
      if LCount >= MaximumPathStates then
      begin
        LTruncated := True;
        Break;
      end;
      Offer(LChoice);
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
  LUseProviders := APolicy.Count > 0;
  CheckOptions(AReader, AOptions);
  Result := Default(TReplyGraph);
  Result.ModelId := AReader.ModelId;
  Result.Revision := AReader.Revision;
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
  if LUseProviders then
  begin
    LAtlasIslands := AReader.IslandCount;
    LAtlasClouds := AReader.CloudCount;
    SetLength(LStopPaths, MaximumPathStates);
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
  FillChar(LStateMap, SizeOf(LStateMap), 0);
  FillChar(LInitialSet, SizeOf(LInitialSet), 0);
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
  Propose(-1, Result);
  LParent := 0;
  while (LParent < LCount) and not LTruncated do
  begin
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
    if not LStates[LParent].Terminal and (LDepth < AOptions.MaxRounds) and
      ((LPaths[LParent].LogScore >= LComplete) or
      (LCloudContinue and (LPaths[LParent].LogScore >= LComplete - 4.0))) then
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
      Result.Rounds := LDepth + 1;
      Propose(LParent, Result);
    end;
    Inc(LParent);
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
      if LInitialSet[LIndex] then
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
          if LStates[LIndex].Terminal and LPaths[LIndex].OwnerValid and
            LPaths[LIndex].CloudValid and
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
            if LStates[LIndex].Terminal and LPaths[LIndex].OwnerValid and
              LPaths[LIndex].CloudValid and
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
              LStates[LIndex].Terminal := LIndex = LRequired;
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
    else
    begin
      LReason := grContradiction;
    end;
  end;
  Result.Reason := LReason;
  Result.Diagnostics.Budget := LBudget;
  Result.Diagnostics.SearchLimited := LSearchBudget <> gbNone;
  if LSelected >= 0 then
  begin
    Result.HasCandidate := True;
    Result.Output := LPaths[LSelected].Text;
    Result.Uncertainty := 0;
    SetLength(Result.Nodes, LStates[LSelected].Layer + 1);
    SetLength(LNodeCloudTargets, Length(Result.Nodes));
    if LUseProviders then
    begin
      SetLength(ATrace.Steps, Length(Result.Nodes));
    end;
    while LSelected >= 0 do
    begin
      if LUseProviders then
      begin
        ATrace.Steps[LStates[LSelected].Layer] := LStopPaths[LSelected].Decision;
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
    Default(TStopPolicy), LTrace);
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
