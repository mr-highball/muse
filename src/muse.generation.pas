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
  muse.lookup;

type
  TGenerationOptions = record
    Seed: Cardinal;
    MaxRounds: Integer;
    MaxBytes: Integer;
    MaxBacktracks: Integer;
    Lookup: TLookupLimits;
    Mask: TBridgeMask;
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
  end;

function DefaultGenerationOptions: TGenerationOptions;
function Generate(const AReader: TMuseReader; const APrompt: RawByteString;
  const AHistory: TMuseSpans; const AOptions: TGenerationOptions): TReplyGraph;
function RefineGraph(const AReader: TMuseReader; const APrompt: RawByteString;
  const AHistory: TMuseSpans; const AOptions: TGenerationOptions;
  const AGraph: TReplyGraph): TReplyGraph;
function ContinueGraph(const AReader: TMuseReader; const APrompt: RawByteString;
  const AHistory: TMuseSpans; const AOptions: TGenerationOptions;
  const APrior: TReplyGraph): TReplyGraph;

implementation

uses
  SysUtils,
  Math,
  muse.evaluation,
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
    (AOptions.MaxBacktracks < 0) then
  begin
    raise EArgumentException.Create('Invalid generation request');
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
end;

function NodeSeed(const ASeed: Cardinal; const AIndex: Integer): Cardinal;
begin
  Result := Cardinal((QWord(AIndex) * 2246822519 + ASeed) and $FFFFFFFF);
end;

function Available(const AActive: TActivation; const ACue: RawByteString;
  const AHistory, ADomain: TMuseSpans; const ARemaining: Integer;
  out AChoices: TPredictions; var ABudget: TGenerationBudget;
  out ATooLongScore: Double; const AInitial: Boolean = True;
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
      (ALeft[LIndex].Target <> ARight[LIndex].Target) then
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
  TProposal = record
    Node: TReplyNode;
    Text: RawByteString;
    LogScore: Double;
    OwnerValid: Boolean;
  end;
  TProposals = array of TProposal;

function Generate(const AReader: TMuseReader; const APrompt: RawByteString;
  const AHistory: TMuseSpans; const AOptions: TGenerationOptions): TReplyGraph;
var
  LStates: TPathStates;
  LPaths: TProposals;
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
    const ADomain: TMuseSpans; const AStop: Boolean);
  var
    LScore: Double;
    LNode: TReplyNode;
  begin
    LScore := SegmentScore(AChoice.Probability, AChoice.StopChance, AStop);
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
    LPaths[LCount].Node := LNode;
    LPaths[LCount].LogScore := Ln(LScore);
    if AParent >= 0 then
    begin
      LPaths[LCount].Text := LPaths[AParent].Text + LNode.Value;
      LPaths[LCount].LogScore := LPaths[LCount].LogScore + LPaths[AParent].LogScore;
    end
    else
    begin
      LPaths[LCount].Text := LNode.Value;
    end;
    LStates[LCount].Source := LNode.Source;
    LStates[LCount].Target := LNode.Target;
    LStates[LCount].FollowsValue := (AParent >= 0) and
      (LPaths[AParent].Node.Value = LNode.Cue);
    LStates[LCount].Parent := AParent;
    LStates[LCount].Layer := LDepth;
    LStates[LCount].Weight := LScore;
    LStates[LCount].Terminal := AStop;
    LPaths[LCount].OwnerValid := ((AParent < 0) or LPaths[AParent].OwnerValid) and
      (not LStates[LCount].FollowsValue or
      (LStates[AParent].Target = LStates[LCount].Source));
    if AStop then
    begin
      LHasTerminal := True;
      if LPaths[LCount].OwnerValid then
      begin
        LComplete := Max(LComplete, LPaths[LCount].LogScore);
      end;
    end
    else if LPaths[LCount].OwnerValid and PreferPartial(LCount, LBest) then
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
    LActive := ExploreCached(AReader, LPrefix, AHistory, nil, AOptions.Lookup,
      AOptions.Mask, LCache);
    ObserveRead(AReply, LActive);
    LLimit := gbNone;
    LFailure := Available(LActive, LPrefix, AHistory, nil, LRemaining, LChoices,
      LLimit, LTooLongScore, AParent < 0, Length(APrompt));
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
    if Length(LChoices) > MaximumPathStates - LCount then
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
          AddChoice(AParent, LChoices[LPick], LMask, True);
          Exit;
        end;
      end;
    end;
    for LChoice in LChoices do
    begin
      AddChoice(AParent, LChoice, LMask, True);
      if LChoice.Link.Value <> '' then
      begin
        AddChoice(AParent, LChoice, LMask, False);
      end;
    end;
    if (LBest >= 0) and (LStates[LBest].Parent = AParent) and
      (LDepth + 1 = AOptions.MaxRounds) then
    begin
      { Reuse only already activated links at the round boundary. }
      RememberOpen(LActive, APrompt + LPaths[LBest].Text);
    end;
  end;

begin
  CheckOptions(AReader, AOptions);
  Result := Default(TReplyGraph);
  Result.ModelId := AReader.ModelId;
  Result.Revision := AReader.Revision;
  Result.Diagnostics.ReadStatus := rsReady;
  Result.Uncertainty := 1;
  LCache := Default(TExplorationCache);
  SetLength(LStates, MaximumPathStates);
  SetLength(LPaths, MaximumPathStates);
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
    if not LStates[LParent].Terminal and (LDepth < AOptions.MaxRounds) and
      (LPaths[LParent].LogScore >= LComplete) then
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
  SetLength(LStates, LCount);
  LSelected := LBest;
  if LHasTerminal then
  begin
    LSolved := CollapsePaths(LStates, AOptions.Seed, AOptions.MaxBacktracks, LLeaf);
    if (LSolved = csResolved) and (LComplete <> NegInfinity) then
    begin
      { Equal complete paths receive equal shares regardless of their
        length. Padding frequency in a lattice is not reply evidence. }
      LTolerance := 1e-12 * Max(1.0, Abs(LComplete));
      LTies := 0;
      for LIndex := 0 to High(LStates) do
      begin
        if LStates[LIndex].Terminal and LPaths[LIndex].OwnerValid and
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
          { Tighten only the stop lane. Propagation reopens incompatible
            predecessors and island bindings in the other lanes. }
          for LIndex := 0 to High(LStates) do
          begin
            LStates[LIndex].Terminal := LIndex = LRequired;
          end;
          LSolved := CollapsePaths(LStates, AOptions.Seed, AOptions.MaxBacktracks, LLeaf);
          if LSolved <> csResolved then
          begin
            if LSolved = csLimit then
            begin
              LSearchBudget := gbBacktracks;
            end;
            LLeaf := LFallback;
            LSolved := csResolved;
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
    while LSelected >= 0 do
    begin
      Result.Nodes[LStates[LSelected].Layer] := LPaths[LSelected].Node;
      Result.Uncertainty := Max(Result.Uncertainty, 1 - LPaths[LSelected].Node.Strength);
      LSelected := LStates[LSelected].Parent;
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
    LActive := ExploreCached(AReader, APrompt, AHistory, LPartial, AOptions.Lookup,
      AOptions.Mask, LCache);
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
      SetLength(LContext, Length(AHistory) + Length(LCurrent) + 1);
      if LCue <> APrompt then
      begin
        LContext[High(LContext)] := APrompt;
      end;
      for LOther := 0 to High(LCurrent) do
      begin
        if LOther <> LIndex then
        begin
          LContext[Length(AHistory) + LOther] := LCurrent[LOther].Value;
        end;
      end;
      LDomain := LCurrent[LIndex].Domain;
      if (LCurrent[LIndex].Parent >= 0) and (LCue <> LCurrent[LIndex].Cue) then
      begin
        LDomain := nil;
      end;
      LReason := Available(LActive, LCue, LContext, LDomain,
        AOptions.MaxBytes - Length(LOutput), LChoices, Result.Diagnostics.Budget,
        LTooLongScore, LCurrent[LIndex].Parent < 0, -1, Ord(LTerminal[LIndex]));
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
        Remember(LMatch);
      end;
    end;
  end;
  SetLength(LHistory, LCount);
  Result := Generate(AReader, APrompt, LHistory, AOptions);
end;

end.
