(*
Copyright (c) 2026 mr-highball
SPDX-License-Identifier: LicenseRef-Muse-NC-1.0
Muse - noncommercial research and use with attribution.
Commercial use requires written permission. See LICENSE and NOTICE.md.
*)

unit muse.transformsolve;

{$mode delphi}
{$H+}

interface

uses
  muse.transformations;

type
  TTransformMode = (tmNeither, tmFirst, tmSecond, tmBoth, tmScored, tmSeparate,
    tmCutFirst, tmCutSecond, tmReversed, tmRestored);
  TAssignments = array of Boolean;

function SolveTransform(const AGraph: TTransformGraph; const AMode: TTransformMode;
  const ASeed: Cardinal; out AAssignments: TAssignments;
  const APinBefore: Integer = -1; const APinAfter: Integer = -1;
  const ASwap: Boolean = False): Boolean;
function DirectEdit(const AGraph: TTransformGraph): RawByteString;

implementation

uses
  SysUtils,
  wfc_solver_reference;

type
  TDraw = class
  public
    FState: Cardinal;
    function Pick(const ACount: Integer): Integer;
  end;

function TDraw.Pick(const ACount: Integer): Integer;
begin
  FState := Cardinal((QWord(FState) * 1664525 + 1013904223) and $FFFFFFFF);
  Result := (QWord(FState) * Cardinal(ACount)) shr 32;
end;

function DirectEdit(const AGraph: TTransformGraph): RawByteString;
var
  LChoices: TAssignments;
  LIndex: Integer;
  LFactor: TFactor;
begin
  LChoices := nil;
  SetLength(LChoices, Length(AGraph.Patches));
  for LIndex := 0 to High(AGraph.Patches) do
  begin
    LFactor := AGraph.Factors[AGraph.Patches[LIndex].Factor];
    LChoices[LIndex] := LFactor.Support > LFactor.Conflict;
  end;
  Result := Render(AGraph, LChoices);
end;

{ Two soft evidence cells. Each changed output location has a separate
  two-value domain with identical local weights in every condition.
  Only the binding edges propagate a choice to the output. }
function SolveTransform(const AGraph: TTransformGraph; const AMode: TTransformMode;
  const ASeed: Cardinal; out AAssignments: TAssignments;
  const APinBefore: Integer; const APinAfter: Integer; const ASwap: Boolean): Boolean;
var
  LModel: TReferenceModel;
  LReport: TReferenceSolveReport;
  LValues: TReferenceIntegerArray;
  LDraw: TDraw;
  LCell: Integer;
  LFactor: Integer;
  LPrevious: array[0..1] of Integer;
  LIndex: Integer;
  LEnabled: Boolean;
  LCount: Integer;
  LSaved: Integer;
  LSwap: Integer;

  procedure Bind(const ALeft, ARight: Integer);
  var
    LSide: Integer;
    LValue: Integer;
    LNeighbor: Integer;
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
  AAssignments := nil;
  if (Length(AGraph.Patches) < 2) or (Length(AGraph.Patches) > MaximumPatches) or
    (APinBefore < -1) or (APinAfter < -1) or (APinBefore > High(AGraph.Patches)) or
    (APinAfter > High(AGraph.Patches)) or ((APinBefore >= 0) and (APinBefore = APinAfter)) then
  begin
    Exit(False);
  end;
  LModel := Default(TReferenceModel);
  LModel.CellCount := 2 + Length(AGraph.Patches);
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
  for LFactor := 0 to 1 do
  begin
    LPrevious[LFactor] := LFactor;
    LEnabled := (AMode <> tmNeither) and ((AMode <> tmFirst) or (LFactor = 0)) and
      ((AMode <> tmSecond) or (LFactor = 1));
    if LEnabled then
    begin
      LModel.ValueWeights[2 * LFactor] := 1 + AGraph.Factors[LFactor].Conflict;
      LModel.ValueWeights[2 * LFactor + 1] := 1 + AGraph.Factors[LFactor].Support;
      if AMode = tmReversed then
      begin
        LModel.ValueWeights[2 * LFactor] := 1 + AGraph.Factors[LFactor].Support;
        LModel.ValueWeights[2 * LFactor + 1] := 1 + AGraph.Factors[LFactor].Conflict;
      end;
    end;
  end;
  for LIndex := 0 to High(AGraph.Patches) do
  begin
    LCell := 2 + LIndex;
    LFactor := AGraph.Patches[LIndex].Factor;
    if AMode = tmScored then
    begin
      { Independent scoring at every output site. No equality constraints. }
      LModel.ValueWeights[2 * LCell] := LModel.ValueWeights[2 * LFactor];
      LModel.ValueWeights[2 * LCell + 1] := LModel.ValueWeights[2 * LFactor + 1];
    end
    else if LPrevious[LFactor] = LFactor then
    begin
      if ((AMode <> tmCutFirst) or (LFactor <> 0)) and
        ((AMode <> tmCutSecond) or (LFactor <> 1)) then
      begin
        Bind(LFactor, LCell);
      end;
    end
    else if AMode <> tmSeparate then
    begin
      Bind(LPrevious[LFactor], LCell);
    end;
    LPrevious[LFactor] := LCell;
    if LIndex = APinBefore then
    begin
      LModel.LockedValues[LCell] := 2 * LCell;
    end
    else if LIndex = APinAfter then
    begin
      LModel.LockedValues[LCell] := 2 * LCell + 1;
    end;
  end;
  if ASwap then
  begin
    for LCell := 0 to LModel.CellCount - 1 do
    begin
      LSwap := LModel.ValueWeights[2 * LCell];
      LModel.ValueWeights[2 * LCell] := LModel.ValueWeights[2 * LCell + 1];
      LModel.ValueWeights[2 * LCell + 1] := LSwap;
      if LModel.LockedValues[LCell] >= 0 then
      begin
        LModel.LockedValues[LCell] := LModel.LockedValues[LCell] xor 1;
      end;
    end;
  end;
  LDraw := TDraw.Create;
  try
    if AMode = tmRestored then
    begin
      { Sever the actual first binding and solve. Restore that edge on
        the same model, rewind the random source and solve again. }
      LSaved := LModel.Neighbors[0];
      if LSaved < 2 then
      begin
        raise EInvalidOpException.Create('Missing first binding');
      end;
      LModel.Neighbors[0] := -1;
      LModel.Neighbors[LSaved * 6 + 2] := -1;
      LDraw.FState := ASeed;
      if not SolveReferenceModel(LModel, 64, LDraw.Pick, LValues, LReport) then
      begin
        Exit(False);
      end;
      Bind(0, LSaved);
    end;
    LDraw.FState := ASeed;
    Result := SolveReferenceModel(LModel, 64, LDraw.Pick, LValues, LReport);
    if not Result then
    begin
      Exit;
    end;
    SetLength(AAssignments, Length(AGraph.Patches));
    for LIndex := 0 to High(AGraph.Patches) do
    begin
      LCell := 2 + LIndex;
      if LValues[LCell] div 2 <> LCell then
      begin
        raise EInvalidOpException.Create('Transform value escaped its local domain');
      end;
      AAssignments[LIndex] := Odd(LValues[LCell]) xor ASwap;
    end;
  finally
    LDraw.Free;
  end;
end;

end.
