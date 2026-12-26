(*
Copyright (c) 2026 mr-highball
SPDX-License-Identifier: LicenseRef-Muse-NC-1.0
Muse - noncommercial research and use with attribution.
Commercial use requires written permission. See LICENSE and NOTICE.md.
*)
unit muse.internal.reflection;

{$mode delphi}
{$H+}

interface

uses
  muse.internal.collapse;

const
  MaximumReflectionSites = 32;

type
  TReflectionChoice = record
    Site: Integer;
    Weight: Double;
  end;
  TReflectionChoices = array of TReflectionChoice;
  TReflectionEdge = record
    Left: Integer;
    Right: Integer;
  end;
  TReflectionEdges = array of TReflectionEdge;
  TReflectionMask = array of Byte;
  TReflectionSelection = array of Integer;

function CollapseReflection(const AChoices: TReflectionChoices;
  const ACompatible: TReflectionMask; const ASeed: Cardinal;
  const ABacktracks: Integer;
  out ASelected: TReflectionSelection;
  const AEdges: TReflectionEdges = nil): TCollapseState;

implementation

uses
  Math,
  SysUtils,
  wfc_solver_reference;

const
  CForward = 0;
  CRemoteForward = 1;
  CBackward = 2;
  CRemoteBackward = 3;
  CMaximumChoicesPerSite = 8;
  CMaximumWeight = 1000000;

type
  TReflectionRandom = class
  private
    FState: Cardinal;
  public
    constructor Create(const ASeed: Cardinal);
    function Pick(const ACount: Integer): Integer;
  end;

constructor TReflectionRandom.Create(const ASeed: Cardinal);
begin
  inherited Create;
  FState := ASeed;
end;

function TReflectionRandom.Pick(const ACount: Integer): Integer;
begin
  FState := Cardinal((QWord(FState) * 1664525 + 1013904223) and $FFFFFFFF);
  Result := (QWord(FState) * Cardinal(ACount)) shr 32;
end;

procedure ValidateReflection(const AChoices: TReflectionChoices;
  const ACompatible: TReflectionMask; out ASiteCount: Integer;
  out AMaximumWeight: Double);
var
  LCount: Integer;
  LIndex: Integer;
  LPrevious: Integer;
begin
  if (Length(AChoices) < 1) or (Length(AChoices) >
      MaximumReflectionSites * CMaximumChoicesPerSite) then
  begin
    raise EArgumentException.Create('Reflection requires 1..256 choices');
  end;
  if Length(ACompatible) <> Length(AChoices) * Length(AChoices) then
  begin
    raise EArgumentException.Create('Reflection compatibility must be square');
  end;
  ASiteCount := 0;
  AMaximumWeight := 0;
  LPrevious := -1;
  LCount := 0;
  for LIndex := 0 to High(AChoices) do
  begin
    if IsNan(AChoices[LIndex].Weight) or
        IsInfinite(AChoices[LIndex].Weight) or
        (AChoices[LIndex].Weight <= 0) then
    begin
      raise EArgumentException.Create('Reflection weights must be finite and positive');
    end;
    if (AChoices[LIndex].Site < 0) or
        (AChoices[LIndex].Site >= MaximumReflectionSites) or
        (AChoices[LIndex].Site < LPrevious) or
        (AChoices[LIndex].Site > LPrevious + 1) then
    begin
      raise EArgumentException.Create('Reflection sites must be contiguous sorted blocks');
    end;
    if AChoices[LIndex].Site <> LPrevious then
    begin
      if LCount > CMaximumChoicesPerSite then
      begin
        raise EArgumentException.Create('Reflection site exceeds eight choices');
      end;
      LCount := 0;
      LPrevious := AChoices[LIndex].Site;
      ASiteCount := LPrevious + 1;
    end;
    Inc(LCount);
    AMaximumWeight := Max(AMaximumWeight, AChoices[LIndex].Weight);
  end;
  if (LPrevious < 0) or (LCount > CMaximumChoicesPerSite) then
  begin
    raise EArgumentException.Create('Reflection site exceeds eight choices');
  end;
  for LIndex := 0 to High(ACompatible) do
  begin
    if ACompatible[LIndex] > 1 then
    begin
      raise EArgumentException.Create('Reflection compatibility must be zero or one');
    end;
  end;
end;

procedure ValidateEdges(const AEdges: TReflectionEdges;
  const ASiteCount: Integer);
var
  LEdge: Integer;
  LOther: Integer;
  LTouched: array[0..MaximumReflectionSites - 1] of Boolean;
begin
  FillChar(LTouched, SizeOf(LTouched), 0);
  for LEdge := 0 to High(AEdges) do
  begin
    if (AEdges[LEdge].Left < 0) or
        (AEdges[LEdge].Right >= ASiteCount) or
        (AEdges[LEdge].Left >= AEdges[LEdge].Right) then
    begin
      raise EArgumentException.Create('Reflection edge sites are invalid');
    end;
    if AEdges[LEdge].Right = AEdges[LEdge].Left + 1 then
    begin
      raise EArgumentException.Create('Reflection extra edges must be nonadjacent');
    end;
    for LOther := 0 to LEdge - 1 do
    begin
      if (AEdges[LOther].Left = AEdges[LEdge].Left) and
          (AEdges[LOther].Right = AEdges[LEdge].Right) then
      begin
        raise EArgumentException.Create('Reflection extra edges must be unique');
      end;
    end;
    if LTouched[AEdges[LEdge].Left] or LTouched[AEdges[LEdge].Right] then
    begin
      raise EArgumentException.Create('Reflection extra edges must be disjoint');
    end;
    LTouched[AEdges[LEdge].Left] := True;
    LTouched[AEdges[LEdge].Right] := True;
  end;
end;

function CollapseReflection(const AChoices: TReflectionChoices;
  const ACompatible: TReflectionMask; const ASeed: Cardinal;
  const ABacktracks: Integer;
  out ASelected: TReflectionSelection;
  const AEdges: TReflectionEdges): TCollapseState;
var
  LAssignment: TReferenceIntegerArray;
  LChoice: Integer;
  LCount: Integer;
  LEdge: Integer;
  LMaximumWeight: Double;
  LModel: TReferenceModel;
  LRandom: TReflectionRandom;
  LReport: TReferenceSolveReport;
  LSite: Integer;
  LSiteCount: Integer;
begin
  ASelected := nil;
  ValidateReflection(AChoices, ACompatible, LSiteCount, LMaximumWeight);
  ValidateEdges(AEdges, LSiteCount);
  if ABacktracks < 0 then
  begin
    Exit(csLimit);
  end;

  LCount := Length(AChoices);
  LModel := Default(TReferenceModel);
  LModel.CellCount := LSiteCount;
  LModel.ValueCount := LCount;
  SetLength(LModel.ValueWeights, LCount);
  SetLength(LModel.CellValueWeights, LSiteCount * LCount);
  SetLength(LModel.Compatibility, 6 * LCount * LCount);
  SetLength(LModel.RequiredValues, LCount);
  SetLength(LModel.RequiredSupport, Length(LModel.Compatibility));
  SetLength(LModel.Neighbors, 6 * LSiteCount);
  SetLength(LModel.InitialAllowed, LSiteCount * LCount);
  SetLength(LModel.InitialFailureKinds, LSiteCount);
  SetLength(LModel.LockedValues, LSiteCount);
  SetLength(LModel.CellOrder, LSiteCount);
  for LChoice := 0 to High(LModel.Neighbors) do
  begin
    LModel.Neighbors[LChoice] := -1;
  end;
  for LSite := 0 to LSiteCount - 1 do
  begin
    LModel.CellOrder[LSite] := LSite;
    LModel.LockedValues[LSite] := -1;
    LModel.InitialFailureKinds[LSite] := rckEntryDomain;
    if LSite > 0 then
    begin
      LModel.Neighbors[LSite * 6 + CBackward] := LSite - 1;
    end;
    if LSite < LSiteCount - 1 then
    begin
      LModel.Neighbors[LSite * 6 + CForward] := LSite + 1;
    end;
  end;
  for LEdge := 0 to High(AEdges) do
  begin
    LModel.Neighbors[AEdges[LEdge].Left * 6 + CRemoteForward] :=
      AEdges[LEdge].Right;
    LModel.Neighbors[AEdges[LEdge].Right * 6 + CRemoteBackward] :=
      AEdges[LEdge].Left;
  end;
  for LChoice := 0 to LCount - 1 do
  begin
    LModel.ValueWeights[LChoice] := Max(1, Min(CMaximumWeight,
      Round(AChoices[LChoice].Weight / LMaximumWeight * CMaximumWeight)));
    LModel.CellValueWeights[AChoices[LChoice].Site * LCount + LChoice] :=
      LModel.ValueWeights[LChoice];
    LModel.InitialAllowed[AChoices[LChoice].Site * LCount + LChoice] := 1;
  end;
  for LChoice := 0 to LCount - 1 do
  begin
    for LSite := 0 to LCount - 1 do
    begin
      if ACompatible[LChoice * LCount + LSite] = 0 then
      begin
        Continue;
      end;
      LModel.Compatibility[(CForward * LCount + LChoice) * LCount + LSite] := 1;
      LModel.Compatibility[(CBackward * LCount + LSite) * LCount + LChoice] := 1;
    end;
  end;
  for LEdge := 0 to High(AEdges) do
  begin
    for LChoice := 0 to LCount - 1 do
    begin
      if AChoices[LChoice].Site <> AEdges[LEdge].Left then
      begin
        Continue;
      end;
      for LSite := 0 to LCount - 1 do
      begin
        if (AChoices[LSite].Site <> AEdges[LEdge].Right) or
            (ACompatible[LChoice * LCount + LSite] = 0) then
        begin
          Continue;
        end;
        LModel.Compatibility[(CRemoteForward * LCount + LChoice) *
          LCount + LSite] := 1;
        LModel.Compatibility[(CRemoteBackward * LCount + LSite) *
          LCount + LChoice] := 1;
      end;
    end;
  end;

  LRandom := TReflectionRandom.Create(ASeed);
  try
    { The reference kernel samples weighted candidates deterministically for
      this seed. It propagates and backtracks exact constraints, but does not
      promise the maximum product over every complete assignment. }
    if not SolveReferenceModel(LModel, ABacktracks, LRandom.Pick,
      LAssignment, LReport) then
    begin
      if LReport.Status = rssBacktrackLimit then
      begin
        Exit(csLimit);
      end;
      Exit(csContradiction);
    end;
  finally
    LRandom.Free;
  end;
  SetLength(ASelected, LSiteCount);
  for LSite := 0 to LSiteCount - 1 do
  begin
    LChoice := LAssignment[LSite];
    if (LChoice < 0) or (LChoice >= LCount) or
        (AChoices[LChoice].Site <> LSite) then
    begin
      ASelected := nil;
      Exit(csContradiction);
    end;
    ASelected[LSite] := LChoice;
  end;
  Result := csResolved;
end;

end.
