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
  muse.evaluation;

const
  MaximumPathStates = 512;

type
  TCollapseState = (csResolved, csContradiction, csLimit);
  TPathState = record
    Parent: Integer;
    Layer: Integer;
    Source: Cardinal;
    Target: Cardinal;
    FollowsValue: Boolean;
    Terminal: Boolean;
    Weight: Double;
  end;
  TPathStates = array of TPathState;

function CollapseExtent(const AChoices: TPredictions; const AExtent: Integer;
  const ASeed: Cardinal; const ABacktracks: Integer; out ASelected: Integer): TCollapseState;
function CollapsePaths(const AStates: TPathStates; const ASeed: Cardinal;
  const ABacktracks: Integer; out ALeaf: Integer): TCollapseState;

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
const
  CEnd = 0;
  CLive = 1;
  CStop = 2;
  CLocal = 3;
  CBridge = 4;
  CFirst = 5;
  CTime = 1;
  CBinding = 0;
  CBoundary = 4;
  CReverse: array[0..5] of Integer = (2, 3, 0, 1, 5, 4);
var
  LModel: TReferenceModel;
  LReport: TReferenceSolveReport;
  LAssignment: TReferenceIntegerArray;
  LRng: TPathRandom;
  LLast: Integer;
  LCount: Integer;
  LCell: Integer;
  LParent: Integer;
  LValue: Integer;
  LOwner: Integer;
  LBoundary: Integer;
  LRoute: Integer;
  I: Integer;
  J: Integer;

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

begin
  ALeaf := -1;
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
    if (AStates[I].Layer < 0) or (AStates[I].Layer >= Length(AStates)) then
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
  LModel := Default(TReferenceModel);
  LCount := CFirst + 2 * Length(AStates);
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
  for I := 0 to High(LModel.Neighbors) do
  begin
    LModel.Neighbors[I] := -1;
  end;
  { X = proposal step. The four cells per step have coordinates
    (Y,Z) = (0,0) proposal, (1,0) island, (0,1) end, (1,1) route. }
  for I := 0 to High(LModel.CellOrder) do
  begin
    LModel.CellOrder[I] := I;
    LModel.LockedValues[I] := -1;
    LModel.InitialFailureKinds[I] := rckEntryDomain;
    if I >= 4 then
    begin
      Connect(I - 4, CTime, I);
      Permit(I, CEnd);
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
  Bind(CEnd, CTime, CEnd);
  Bind(CEnd, CBinding, CEnd);
  Bind(CEnd, CBoundary, CEnd);
  Bind(CLive, CTime, CLive);
  Bind(CLive, CTime, CStop);
  Bind(CStop, CTime, CEnd);
  for I := CLocal to CBridge do
  begin
    Bind(I, CTime, CLocal);
    Bind(I, CTime, CBridge);
    Bind(I, CTime, CEnd);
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
    LBoundary := CLive + Ord(AStates[I].Terminal);
    LRoute := CLocal + Ord(AStates[I].Source <> AStates[I].Target);
    LModel.ValueWeights[LValue] := Max(1, Round(AStates[I].Weight * 1000000));
    Permit(LCell, LValue);
    Permit(LCell + 1, LOwner);
    Permit(LCell + 2, LBoundary);
    Permit(LCell + 3, LRoute);
    Bind(LValue, CBinding, LOwner);
    Bind(LValue, CBoundary, LBoundary);
    Bind(LOwner, CBoundary, LRoute);
    Bind(LBoundary, CBinding, LRoute);
    Bind(LValue, CTime, CEnd);
    Bind(LOwner, CTime, CEnd);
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
    for I := 0 to LLast - 1 do
    begin
      if LAssignment[4 * I] = CEnd then
      begin
        Break;
      end;
      J := LAssignment[4 * I] - CFirst;
      if (J < 0) or (J > High(AStates)) or (AStates[J].Parent <> ALeaf) then
      begin
        Exit(csContradiction);
      end;
      ALeaf := J;
    end;
    if (ALeaf < 0) or not AStates[ALeaf].Terminal then
    begin
      Exit(csContradiction);
    end;
    Result := csResolved;
  finally
    LRng.Free;
  end;
end;

end.
