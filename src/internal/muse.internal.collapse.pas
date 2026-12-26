(*
Copyright (c) 2026 mr-highball
SPDX-License-Identifier: LicenseRef-Muse-NC-1.0
Muse - noncommercial research and use with attribution.
Commercial use requires written permission. See LICENSE and NOTICE.md.
*)
unit muse.internal.collapse;

{$mode delphi}
{$H+}

interface

uses
  muse.evaluation,
  muse.model;

const
  MaximumPathStates = MaximumGraphPathStates;
  MaximumActiveCloudStates = 32;
  bsDefaultLegacy = 0;
  bsLiveOnly = 1;
  bsAllowsStop = 2;
  bsRequiresStop = 3;
  bsZeroByteVacuum = 4;
  bsVoid = 5;

type
  TCollapseState = (csResolved, csContradiction, csLimit);
  TCloudStepTransition = record
    PrevState: Byte;
    NextState: Byte;
    Weight: Integer;
  end;
  TCloudStepTransitions = array of TCloudStepTransition;
  TCloudStateArray = array of Byte;
  TPathState = record
    Parent: Integer;
    Layer: Integer;
    Source: Cardinal;
    Target: Cardinal;
    FollowsValue: Boolean;
    Terminal: Boolean;
    BoundarySocket: Byte;
    SiteForbidsStop: Boolean;
    Weight: Double;
    CloudTransitions: TCloudStepTransitions;
  end;
  TPathStates = array of TPathState;
  TConstraintEdge = record
    LeftCell: Integer;
    RightCell: Integer;
    Axis: Byte; { 0 = equality/repeat, 1 = directed adjacency (Left -> Right) }
  end;
  TConstraintEdges = array of TConstraintEdge;
  TByteMatrix = array of Byte;
  TConstraintReport = record
    Status: TCollapseState;
    Singletons: Integer;
    Ambiguous: Integer;
    Removed: Integer;
    Propagations: Integer;
  end;
  TFactorWeight = record
    KeepWeight: Integer;
    ChangeWeight: Integer;
  end;
  TFactorWeights = array of TFactorWeight;
  TSiteConstraint = record
    Factor: Integer;
    Pin: ShortInt; { -1 = free, 0 = keep, 1 = change }
  end;
  TSiteConstraints = array of TSiteConstraint;
  TDecisionArray = array of Boolean;

function CollapseExtent(const AChoices: TPredictions; const AExtent: Integer;
  const ASeed: Cardinal; const ABacktracks: Integer; out ASelected: Integer): TCollapseState;
function CollapsePaths(const AStates: TPathStates; const ASeed: Cardinal;
  const ABacktracks: Integer; out ALeaf: Integer): TCollapseState; overload;
function CollapsePaths(const AStates: TPathStates;
  const AInitialCloudStates: TCloudStateArray; const ASeed: Cardinal;
  const ABacktracks: Integer; out ALeaf: Integer;
  out AResolvedClouds: TCloudStateArray): TCollapseState; overload;
function PropagateByteConstraints(const ACellCount, AValueCount: Integer;
  const AInitialAllowed: TByteMatrix; const AAdjacency: TByteMatrix;
  const AEdges: TConstraintEdges; out AFinalDomains: TByteMatrix;
  out AReport: TConstraintReport): Boolean;
function CollapseSiteDecisions(const AFactors: TFactorWeights;
  const ASites: TSiteConstraints; const ALinkRepeats: Boolean;
  const ASeed: Cardinal; out ADecisions: TDecisionArray): Boolean;

implementation

uses
  SysUtils,
  Math,
  wfc_solver_reference;

function CollapseExtent(const AChoices: TPredictions; const AExtent: Integer;
  const ASeed: Cardinal; const ABacktracks: Integer; out ASelected: Integer): TCollapseState;
var
  LTotal: Double;
  LPick: Double;
  LIndex: Integer;
  LState: QWord;
begin
  { No spatial constraint exists for an independent choice. Sample its
    original double masses once, without rounding or partitioning. }
  ASelected := -1;
  if ABacktracks < 0 then
  begin
    Exit(csLimit);
  end;
  LTotal := 0;
  for LIndex := 0 to High(AChoices) do
  begin
    if (Length(AChoices[LIndex].Link.Value) = AExtent) and
      (AChoices[LIndex].Probability > 0) then
    begin
      LTotal := LTotal + AChoices[LIndex].Probability;
    end;
  end;
  if LTotal <= 0 then
  begin
    Exit(csContradiction);
  end;
  LState := (QWord(ASeed) * 2654435761 + 1013904223) and $FFFFFFFF;
  LPick := LTotal * (LState / 4294967296.0);
  for LIndex := 0 to High(AChoices) do
  begin
    if (Length(AChoices[LIndex].Link.Value) = AExtent) and
      (AChoices[LIndex].Probability > 0) then
    begin
      ASelected := LIndex;
      LPick := LPick - AChoices[LIndex].Probability;
      if LPick < 0 then
      begin
        Break;
      end;
    end;
  end;
  Result := csResolved;
end;

type
  TPathRandom = class
  private
    FState: Cardinal;
  public
    function Pick(const ACount: Integer): Integer;
  end;

function TPathRandom.Pick(const ACount: Integer): Integer;
begin
  FState := Cardinal((QWord(FState) * 1664525 + 1013904223) and $FFFFFFFF);
  Result := (QWord(FState) * Cardinal(ACount)) shr 32;
end;

function CollapsePaths(const AStates: TPathStates; const ASeed: Cardinal;
  const ABacktracks: Integer; out ALeaf: Integer): TCollapseState;
var
  LInitial: TCloudStateArray;
  LResolved: TCloudStateArray;
begin
  LInitial := nil;
  Result := CollapsePaths(AStates, LInitial, ASeed, ABacktracks, ALeaf, LResolved);
end;

function CollapsePaths(const AStates: TPathStates;
  const AInitialCloudStates: TCloudStateArray; const ASeed: Cardinal;
  const ABacktracks: Integer; out ALeaf: Integer;
  out AResolvedClouds: TCloudStateArray): TCollapseState;
const
  CEnd_Vacuum = 0;
  CLive = 1;
  CStop_Observed = 2;
  CUnknown_Void = 3;
  CFirst = 4;
  CTime = 1;
  CBinding = 0;
  CBoundary = 4;
  CMaximumCloudTransitions = 1024;
  CReverse: array[0..5] of Integer = (2, 3, 0, 1, 5, 4);
type
  TTransitionIndexList = array of Integer;
var
  LModel: TReferenceModel;
  LReport: TReferenceSolveReport;
  LAssignment: TReferenceIntegerArray;
  LRng: TPathRandom;
  LLast: Integer;
  LCount: Integer;
  LTransBase: Integer;
  LCell: Integer;
  LParent: Integer;
  LValue: Integer;
  LOwner: Integer;
  LAllowLive: Boolean;
  LAllowStop: Boolean;
  LAllowVoid: Boolean;
  LTransValue: Integer;
  LLen: Integer;
  LPairHead: array[0..MaximumActiveCloudStates - 1,
    0..MaximumActiveCloudStates - 1] of Integer;
  LPairNextSame: array[0..CMaximumCloudTransitions - 1] of Integer;
  LPairPrev: array[0..CMaximumCloudTransitions - 1] of Byte;
  LPairNext: array[0..CMaximumCloudTransitions - 1] of Byte;
  LPairWeight: array[0..CMaximumCloudTransitions - 1] of Integer;
  LPairCount: Integer;
  LStateTrans: array of TTransitionIndexList;
  LStatePairs: array[0..MaximumActiveCloudStates - 1,
    0..MaximumActiveCloudStates - 1] of Integer;
  LStatePrevList: array[0..MaximumActiveCloudStates *
    MaximumActiveCloudStates - 1] of Byte;
  LStateNextList: array[0..MaximumActiveCloudStates *
    MaximumActiveCloudStates - 1] of Byte;
  LStatePairCount: Integer;
  LTransSlot: Integer;
  LInitialAllowed: array[0..MaximumActiveCloudStates - 1] of Boolean;
  LStateByte: Byte;
  LStep: TCloudStepTransition;
  LStepWeight: Integer;
  I: Integer;
  J: Integer;
  K: Integer;

  procedure Connect(const ACell, AAxis, ANext: Integer); inline;
  begin
    LModel.Neighbors[ACell * 6 + AAxis] := ANext;
    LModel.Neighbors[ANext * 6 + CReverse[AAxis]] := ACell;
  end;

  procedure Permit(const ACell, AValue: Integer); inline;
  begin
    LModel.InitialAllowed[ACell * LCount + AValue] := 1;
  end;

  procedure Bind(const AValue, AAxis, ANext: Integer); inline;
  begin
    LModel.Compatibility[(AAxis * LCount + AValue) * LCount + ANext] := 1;
    LModel.Compatibility[(CReverse[AAxis] * LCount + ANext) * LCount + AValue] := 1;
  end;

  function RegisterTransition(const APrev, ANext: Byte;
    const AWeight: Integer): Integer;
  var
    LClamped: Integer;
    LSlot: Integer;
  begin
    LClamped := Max(1, Min(1000000, AWeight));
    LSlot := LPairHead[APrev, ANext];
    while LSlot >= 0 do
    begin
      if LPairWeight[LSlot] = LClamped then
      begin
        Exit(LSlot);
      end;
      LSlot := LPairNextSame[LSlot];
    end;
    if LPairCount >= CMaximumCloudTransitions then
    begin
      Exit(-1);
    end;
    Result := LPairCount;
    Inc(LPairCount);
    LPairPrev[Result] := APrev;
    LPairNext[Result] := ANext;
    LPairWeight[Result] := LClamped;
    LPairNextSame[Result] := LPairHead[APrev, ANext];
    LPairHead[APrev, ANext] := Result;
  end;

begin
  ALeaf := -1;
  AResolvedClouds := nil;
  if Length(AStates) = 0 then
  begin
    Exit(csContradiction);
  end;
  if (Length(AStates) > MaximumPathStates) or (ABacktracks < 0) then
  begin
    Exit(csLimit);
  end;
  { Compile straight into the pinned WFC numeric kernel. The string facade
    rebuilds both dense relations by scanning rule lists for every pair.
    Keep this dependency and all six direction indices inside the adapter. }
  LLast := 0;
  for I := 0 to High(AStates) do
  begin
    if (AStates[I].Layer < 0) or (AStates[I].Layer >= Length(AStates)) or
      (AStates[I].BoundarySocket > bsVoid) then
    begin
      Exit(csContradiction);
    end;
    if AStates[I].Layer + 1 > LLast then
    begin
      LLast := AStates[I].Layer + 1;
    end;
  end;
  if LLast < 1 then
  begin
    Exit(csContradiction);
  end;
  FillChar(LInitialAllowed, SizeOf(LInitialAllowed), 0);
  if Length(AInitialCloudStates) = 0 then
  begin
    LInitialAllowed[0] := True;
  end
  else
  begin
    for LStateByte in AInitialCloudStates do
    begin
      if LStateByte >= MaximumActiveCloudStates then
      begin
        Exit(csContradiction);
      end;
      LInitialAllowed[LStateByte] := True;
    end;
  end;
  for I := 0 to MaximumActiveCloudStates - 1 do
  begin
    for J := 0 to MaximumActiveCloudStates - 1 do
    begin
      LPairHead[I, J] := -1;
      LStatePairs[I, J] := 0;
    end;
  end;
  LPairCount := 0;
  SetLength(LStateTrans, Length(AStates));
  for I := 0 to High(AStates) do
  begin
    LStateTrans[I] := nil;
    if Length(AStates[I].CloudTransitions) = 0 then
    begin
      if (AStates[I].Layer > 0) or LInitialAllowed[0] then
      begin
        LTransSlot := RegisterTransition(0, 0, 1);
        if LTransSlot < 0 then
        begin
          Exit(csLimit);
        end;
        SetLength(LStateTrans[I], 1);
        LStateTrans[I][0] := LTransSlot;
      end;
    end
    else
    begin
      LStatePairCount := 0;
      for LStep in AStates[I].CloudTransitions do
      begin
        if (LStep.PrevState >= MaximumActiveCloudStates) or
          (LStep.NextState >= MaximumActiveCloudStates) then
        begin
          Exit(csContradiction);
        end;
        if (AStates[I].Layer = 0) and not LInitialAllowed[LStep.PrevState] then
        begin
          Continue;
        end;
        LStepWeight := Max(1, Min(1000000, LStep.Weight));
        if LStatePairs[LStep.PrevState, LStep.NextState] = 0 then
        begin
          LStatePrevList[LStatePairCount] := LStep.PrevState;
          LStateNextList[LStatePairCount] := LStep.NextState;
          Inc(LStatePairCount);
          LStatePairs[LStep.PrevState, LStep.NextState] := LStepWeight;
        end
        else if LStepWeight > LStatePairs[LStep.PrevState, LStep.NextState] then
        begin
          LStatePairs[LStep.PrevState, LStep.NextState] := LStepWeight;
        end;
      end;
      SetLength(LStateTrans[I], LStatePairCount);
      for J := 0 to LStatePairCount - 1 do
      begin
        LTransSlot := RegisterTransition(LStatePrevList[J], LStateNextList[J],
          LStatePairs[LStatePrevList[J], LStateNextList[J]]);
        LStatePairs[LStatePrevList[J], LStateNextList[J]] := 0;
        if LTransSlot < 0 then
        begin
          Exit(csLimit);
        end;
        LStateTrans[I][J] := LTransSlot;
      end;
    end;
  end;
  if LPairCount = 0 then
  begin
    Exit(csContradiction);
  end;
  LModel := Default(TReferenceModel);
  LTransBase := CFirst + 2 * Length(AStates);
  LCount := LTransBase + LPairCount;
  LModel.ValueCount := LCount;
  LModel.CellCount := (LLast + 1) * 4;
  SetLength(LModel.ValueWeights, LCount);
  SetLength(LModel.RequiredValues, LCount);
  SetLength(LModel.Compatibility, 6 * LCount * LCount);
  SetLength(LModel.RequiredSupport, Length(LModel.Compatibility));
  SetLength(LModel.Neighbors, 6 * LModel.CellCount);
  SetLength(LModel.CellOrder, LModel.CellCount);
  SetLength(LModel.LockedValues, LModel.CellCount);
  SetLength(LModel.InitialAllowed, LModel.CellCount * LCount);
  SetLength(LModel.InitialFailureKinds, LModel.CellCount);
  for I := 0 to High(LModel.ValueWeights) do
  begin
    LModel.ValueWeights[I] := 1;
  end;
  for I := 0 to LPairCount - 1 do
  begin
    LModel.ValueWeights[LTransBase + I] := LPairWeight[I];
  end;
  for I := 0 to High(LModel.Neighbors) do
  begin
    LModel.Neighbors[I] := -1;
  end;
  { X = proposal step. The four cells per step have coordinates
    (Y,Z) = (0,0) proposal, (1,0) island, (0,1) end, (1,1) cloud transition. }
  for I := 0 to High(LModel.CellOrder) do
  begin
    LModel.CellOrder[I] := I;
    LModel.LockedValues[I] := -1;
    LModel.InitialFailureKinds[I] := rckEntryDomain;
    if I >= 4 then
    begin
      Connect(I - 4, CTime, I);
      Permit(I, CEnd_Vacuum);
    end;
    if I mod 2 = 0 then
    begin
      Connect(I, CBinding, I + 1);
    end;
    if I mod 4 < 2 then
    begin
      Connect(I, CBoundary, I + 2);
    end;
  end;
  Bind(CEnd_Vacuum, CTime, CEnd_Vacuum);
  Bind(CEnd_Vacuum, CBinding, CEnd_Vacuum);
  Bind(CEnd_Vacuum, CBoundary, CEnd_Vacuum);
  Bind(CLive, CTime, CLive);
  Bind(CLive, CTime, CStop_Observed);
  Bind(CLive, CTime, CUnknown_Void);
  Bind(CStop_Observed, CTime, CEnd_Vacuum);
  { CUnknown_Void intentionally has zero CTime compatibility into CEnd_Vacuum. }
  for I := 0 to LPairCount - 1 do
  begin
    Bind(LTransBase + I, CTime, CEnd_Vacuum);
    for J := 0 to LPairCount - 1 do
    begin
      if LPairNext[I] = LPairPrev[J] then
      begin
        Bind(LTransBase + I, CTime, LTransBase + J);
      end;
    end;
  end;
  for I := 0 to High(AStates) do
  begin
    LParent := AStates[I].Parent;
    if (AStates[I].Layer < 0) or (AStates[I].Layer >= LLast) or
      (LParent < -1) or (LParent >= I) or
      ((LParent = -1) <> (AStates[I].Layer = 0)) or
      ((LParent >= 0) and (AStates[LParent].Layer + 1 <> AStates[I].Layer)) then
    begin
      Exit(csContradiction);
    end;
    LCell := AStates[I].Layer * 4;
    LValue := CFirst + I;
    LOwner := LValue + Length(AStates);
    LAllowLive := False;
    LAllowStop := False;
    LAllowVoid := False;
    case AStates[I].BoundarySocket of
      bsDefaultLegacy:
        begin
          if AStates[I].Terminal then
          begin
            LAllowStop := not AStates[I].SiteForbidsStop;
          end
          else
          begin
            LAllowLive := True;
          end;
        end;
      bsLiveOnly:
        begin
          LAllowLive := True;
        end;
      bsAllowsStop:
        begin
          if AStates[I].Terminal then
          begin
            LAllowStop := not AStates[I].SiteForbidsStop;
          end
          else
          begin
            LAllowLive := True;
            LAllowStop := not AStates[I].SiteForbidsStop;
          end;
        end;
      bsRequiresStop, bsZeroByteVacuum:
        begin
          LAllowStop := not AStates[I].SiteForbidsStop;
        end;
      bsVoid:
        begin
          LAllowVoid := True;
        end;
    else
      Exit(csContradiction);
    end;
    LModel.ValueWeights[LValue] :=
      Max(1, Min(1000000, Round(AStates[I].Weight * 1000000)));
    Permit(LCell, LValue);
    Permit(LCell + 1, LOwner);
    Bind(LValue, CBinding, LOwner);
    Bind(LValue, CTime, CEnd_Vacuum);
    Bind(LOwner, CTime, CEnd_Vacuum);
    if LAllowLive then
    begin
      Permit(LCell + 2, CLive);
      Bind(LValue, CBoundary, CLive);
    end;
    if LAllowStop then
    begin
      Permit(LCell + 2, CStop_Observed);
      Bind(LValue, CBoundary, CStop_Observed);
    end;
    if LAllowVoid then
    begin
      Permit(LCell + 2, CUnknown_Void);
      Bind(LValue, CBoundary, CUnknown_Void);
    end;
    for J := 0 to High(LStateTrans[I]) do
    begin
      LTransValue := LTransBase + LStateTrans[I][J];
      Permit(LCell + 3, LTransValue);
      Bind(LOwner, CBoundary, LTransValue);
      if LAllowLive then
      begin
        Bind(CLive, CBinding, LTransValue);
      end;
      if LAllowStop then
      begin
        Bind(CStop_Observed, CBinding, LTransValue);
      end;
      if LAllowVoid then
      begin
        Bind(CUnknown_Void, CBinding, LTransValue);
      end;
    end;
    if LParent >= 0 then
    begin
      Bind(CFirst + LParent, CTime, LValue);
      { A cue that repeats the previous value must bind to that value's
        learned island. A longer cue can legitimately span a boundary. }
      for J := 0 to I - 1 do
      begin
        if (AStates[J].Layer + 1 = AStates[I].Layer) and
          (not AStates[I].FollowsValue or (AStates[J].Target = AStates[I].Source)) then
        begin
          Bind(CFirst + Length(AStates) + J, CTime, LOwner);
        end;
      end;
    end;
  end;
  LRng := TPathRandom.Create;
  try
    LRng.FState := ASeed;
    if not SolveReferenceModel(LModel, ABacktracks, LRng.Pick, LAssignment, LReport) then
    begin
      if LReport.Status = rssBacktrackLimit then
      begin
        Exit(csLimit);
      end;
      Exit(csContradiction);
    end;
    LLen := 0;
    for I := 0 to LLast - 1 do
    begin
      if LAssignment[4 * I] = CEnd_Vacuum then
      begin
        Break;
      end;
      J := LAssignment[4 * I] - CFirst;
      if (J < 0) or (J > High(AStates)) or (AStates[J].Parent <> ALeaf) then
      begin
        Exit(csContradiction);
      end;
      ALeaf := J;
      Inc(LLen);
    end;
    if (ALeaf < 0) or (LLen < 1) or
      (LAssignment[4 * (LLen - 1) + 2] <> CStop_Observed) or
      AStates[ALeaf].SiteForbidsStop then
    begin
      Exit(csContradiction);
    end;
    SetLength(AResolvedClouds, LLen);
    for I := 0 to LLen - 1 do
    begin
      K := LAssignment[4 * I + 3] - LTransBase;
      if (K < 0) or (K >= LPairCount) then
      begin
        AResolvedClouds := nil;
        Exit(csContradiction);
      end;
      if (I = 0) and not LInitialAllowed[LPairPrev[K]] then
      begin
        AResolvedClouds := nil;
        Exit(csContradiction);
      end;
      if (I > 0) and (LPairPrev[K] <> AResolvedClouds[I - 1]) then
      begin
        AResolvedClouds := nil;
        Exit(csContradiction);
      end;
      AResolvedClouds[I] := LPairNext[K];
    end;
    Result := csResolved;
  finally
    LRng.Free;
  end;
end;

function PropagateByteConstraints(const ACellCount, AValueCount: Integer;
  const AInitialAllowed: TByteMatrix; const AAdjacency: TByteMatrix;
  const AEdges: TConstraintEdges; out AFinalDomains: TByteMatrix;
  out AReport: TConstraintReport): Boolean;
const
  CReverse: array[0..5] of Integer = (2, 3, 0, 1, 5, 4);
var
  LBefore: Integer;
  LCell: Integer;
  LCount: Integer;
  LDomains: TReferenceByteArray;
  LEdge: TConstraintEdge;
  LIndex: Integer;
  LModel: TReferenceModel;
  LRefReport: TReferenceDomainReport;
  LVal: Integer;
  LOther: Integer;
begin
  Result := False;
  AFinalDomains := nil;
  AReport := Default(TConstraintReport);
  AReport.Status := csContradiction;
  if (ACellCount < 1) or (AValueCount < 1) or (AValueCount > 256) or
    (Length(AInitialAllowed) <> ACellCount * AValueCount) or
    (Length(AAdjacency) <> AValueCount * AValueCount) then
  begin
    Exit;
  end;
  LModel := Default(TReferenceModel);
  LModel.CellCount := ACellCount;
  LModel.ValueCount := AValueCount;
  SetLength(LModel.Compatibility, 6 * AValueCount * AValueCount);
  SetLength(LModel.RequiredSupport, Length(LModel.Compatibility));
  SetLength(LModel.RequiredValues, AValueCount);
  SetLength(LModel.Neighbors, 6 * ACellCount);
  SetLength(LModel.InitialAllowed, ACellCount * AValueCount);
  SetLength(LModel.InitialFailureKinds, ACellCount);
  SetLength(LModel.LockedValues, ACellCount);
  SetLength(LModel.CellOrder, ACellCount);
  for LIndex := 0 to High(LModel.Neighbors) do
  begin
    LModel.Neighbors[LIndex] := -1;
  end;
  for LCell := 0 to ACellCount - 1 do
  begin
    LModel.CellOrder[LCell] := LCell;
    LModel.LockedValues[LCell] := -1;
    LModel.InitialFailureKinds[LCell] := rckEntryDomain;
  end;
  { Axis 0 <-> 2: equality (repeated site consistency). }
  for LVal := 0 to AValueCount - 1 do
  begin
    LModel.Compatibility[LVal * AValueCount + LVal] := 1;
    LModel.Compatibility[(2 * AValueCount + LVal) * AValueCount + LVal] := 1;
  end;
  { Axis 1 <-> 3: directed byte adjacency (Left -> Right). }
  for LVal := 0 to AValueCount - 1 do
  begin
    for LOther := 0 to AValueCount - 1 do
    begin
      if AAdjacency[LVal * AValueCount + LOther] <> 0 then
      begin
        LModel.Compatibility[(AValueCount + LVal) * AValueCount + LOther] := 1;
        LModel.Compatibility[(3 * AValueCount + LOther) * AValueCount + LVal] := 1;
      end;
    end;
  end;
  LBefore := 0;
  for LIndex := 0 to High(AInitialAllowed) do
  begin
    if AInitialAllowed[LIndex] <> 0 then
    begin
      LModel.InitialAllowed[LIndex] := 1;
      Inc(LBefore);
    end;
  end;
  for LEdge in AEdges do
  begin
    if (LEdge.LeftCell < 0) or (LEdge.LeftCell >= ACellCount) or
      (LEdge.RightCell < 0) or (LEdge.RightCell >= ACellCount) or
      (LEdge.Axis > 1) then
    begin
      Exit;
    end;
    LModel.Neighbors[LEdge.LeftCell * 6 + LEdge.Axis] := LEdge.RightCell;
    LModel.Neighbors[LEdge.RightCell * 6 + CReverse[LEdge.Axis]] :=
      LEdge.LeftCell;
  end;
  LDomains := nil;
  if not PropagateReferenceModel(LModel, LDomains, LRefReport) then
  begin
    AReport.Status := csContradiction;
    AReport.Propagations := LRefReport.Propagations;
    Exit(False);
  end;
  SetLength(AFinalDomains, Length(LDomains));
  LCount := 0;
  for LIndex := 0 to High(LDomains) do
  begin
    AFinalDomains[LIndex] := LDomains[LIndex];
    Inc(LCount, Ord(LDomains[LIndex] <> 0));
  end;
  AReport.Removed := Max(0, LBefore - LCount);
  AReport.Propagations := LRefReport.Propagations;
  for LCell := 0 to ACellCount - 1 do
  begin
    LCount := 0;
    for LVal := 0 to AValueCount - 1 do
    begin
      if AFinalDomains[LCell * AValueCount + LVal] <> 0 then
      begin
        Inc(LCount);
      end;
    end;
    if LCount = 1 then
    begin
      Inc(AReport.Singletons);
    end
    else if LCount > 1 then
    begin
      Inc(AReport.Ambiguous);
    end;
  end;
  AReport.Status := csResolved;
  Result := True;
end;

function CollapseSiteDecisions(const AFactors: TFactorWeights;
  const ASites: TSiteConstraints; const ALinkRepeats: Boolean;
  const ASeed: Cardinal; out ADecisions: TDecisionArray): Boolean;
var
  LCell: Integer;
  LCount: Integer;
  LFactorCount: Integer;
  LIndex: Integer;
  LModel: TReferenceModel;
  LPrevious: array of Integer;
  LReport: TReferenceSolveReport;
  LRng: TPathRandom;
  LValues: TReferenceIntegerArray;

  procedure BindPair(const ALeft, ARight: Integer);
  var
    LNeighbor: Integer;
    LSide: Integer;
    LValue: Integer;
  begin
    LModel.Neighbors[ALeft * 6] := ARight;
    LModel.Neighbors[ARight * 6 + 2] := ALeft;
    for LSide := 0 to 1 do
    begin
      LValue := 2 * ALeft + LSide;
      LNeighbor := 2 * ARight + LSide;
      LModel.Compatibility[LValue * LCount + LNeighbor] := 1;
      LModel.Compatibility[(2 * LCount + LNeighbor) * LCount + LValue] := 1;
    end;
  end;

begin
  Result := False;
  ADecisions := nil;
  LFactorCount := Length(AFactors);
  if (LFactorCount < 1) or (Length(ASites) < 1) then
  begin
    Exit;
  end;
  LModel := Default(TReferenceModel);
  LModel.CellCount := LFactorCount + Length(ASites);
  LCount := 2 * LModel.CellCount;
  LModel.ValueCount := LCount;
  SetLength(LModel.ValueWeights, LCount);
  SetLength(LModel.RequiredValues, LCount);
  SetLength(LModel.Compatibility, 6 * LCount * LCount);
  SetLength(LModel.RequiredSupport, Length(LModel.Compatibility));
  SetLength(LModel.Neighbors, 6 * LModel.CellCount);
  SetLength(LModel.CellOrder, LModel.CellCount);
  SetLength(LModel.LockedValues, LModel.CellCount);
  SetLength(LModel.InitialAllowed, LModel.CellCount * LCount);
  SetLength(LModel.InitialFailureKinds, LModel.CellCount);
  for LIndex := 0 to High(LModel.Neighbors) do
  begin
    LModel.Neighbors[LIndex] := -1;
  end;
  for LCell := 0 to LModel.CellCount - 1 do
  begin
    LModel.CellOrder[LCell] := LCell;
    LModel.InitialFailureKinds[LCell] := rckEntryDomain;
    LModel.LockedValues[LCell] := -1;
    LModel.InitialAllowed[LCell * LCount + 2 * LCell] := 1;
    LModel.InitialAllowed[LCell * LCount + 2 * LCell + 1] := 1;
    LModel.ValueWeights[2 * LCell] := 1;
    LModel.ValueWeights[2 * LCell + 1] := 1;
  end;
  SetLength(LPrevious, LFactorCount);
  for LIndex := 0 to LFactorCount - 1 do
  begin
    LPrevious[LIndex] := LIndex;
    LModel.ValueWeights[2 * LIndex] := Max(1, AFactors[LIndex].KeepWeight);
    LModel.ValueWeights[2 * LIndex + 1] :=
      Max(1, AFactors[LIndex].ChangeWeight);
  end;
  for LIndex := 0 to High(ASites) do
  begin
    if (ASites[LIndex].Factor < 0) or
      (ASites[LIndex].Factor >= LFactorCount) then
    begin
      Exit;
    end;
    LCell := LFactorCount + LIndex;
    if ALinkRepeats then
    begin
      BindPair(LPrevious[ASites[LIndex].Factor], LCell);
      LPrevious[ASites[LIndex].Factor] := LCell;
    end
    else
    begin
      LModel.ValueWeights[2 * LCell] :=
        LModel.ValueWeights[2 * ASites[LIndex].Factor];
      LModel.ValueWeights[2 * LCell + 1] :=
        LModel.ValueWeights[2 * ASites[LIndex].Factor + 1];
    end;
    if ASites[LIndex].Pin = 0 then
    begin
      LModel.LockedValues[LCell] := 2 * LCell;
    end
    else if ASites[LIndex].Pin = 1 then
    begin
      LModel.LockedValues[LCell] := 2 * LCell + 1;
    end;
  end;
  LRng := TPathRandom.Create;
  try
    LRng.FState := ASeed;
    if not SolveReferenceModel(LModel, 64, LRng.Pick, LValues, LReport) then
    begin
      Exit(False);
    end;
    SetLength(ADecisions, Length(ASites));
    for LIndex := 0 to High(ASites) do
    begin
      LCell := LFactorCount + LIndex;
      ADecisions[LIndex] := Odd(LValues[LCell]);
    end;
    Result := True;
  finally
    LRng.Free;
  end;
end;

end.
