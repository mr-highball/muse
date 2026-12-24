(*
Copyright (c) 2026 mr-highball
SPDX-License-Identifier: LicenseRef-Muse-NC-1.0
Muse - noncommercial research and use with attribution.
Commercial use requires written permission. See LICENSE and NOTICE.md.
*)
unit muse.spatial;

{$mode delphi}
{$H+}

interface

uses
  muse.model;

type
  TPositions = array of TIslandPosition;
  TAttraction = record
    Left: Integer;
    Right: Integer;
    Weight: Int64;
  end;
  TAttractions = array of TAttraction;

function SpanAnchor(const ASpan: RawByteString): TIslandPosition;
function AddWrap64(const ALeft, ARight: QWord): QWord;
function MixSignature(const AState, AValue: QWord): QWord;
function StructuralAnchor(const ASignature: QWord): TIslandPosition;
function IslandDistance(const ALeft, ARight: TIslandPosition): Integer;
function Centroid(const ALeft, ARight: TIslandPosition;
  const ALeftMass, ARightMass: Int64): TIslandPosition;
procedure RelaxPositions(var APoints: TPositions; const AEdges: TAttractions);
procedure RelaxPositionsPasses(var APoints: TPositions;
  const AEdges: TAttractions; const APasses: Integer);

implementation

function SpanAnchor(const ASpan: RawByteString): TIslandPosition;
var
  LState: QWord;
  I: Integer;

  function Axis: Integer;
  begin
    LState := ((LState xor (LState shr 16)) * 2246822519) and $FFFFFFFF;
    LState := ((LState xor (LState shr 13)) * 3266489917) and $FFFFFFFF;
    LState := LState xor (LState shr 16);
    Result := Integer(LState mod 2000001) - 1000000;
  end;

begin
  { Membership IDs are revision-local. A stable byte anchor prevents an
    unrelated insertion from rotating or translating the whole model. }
  LState := 2166136261;
  for I := 1 to Length(ASpan) do
  begin
    LState := ((LState xor Byte(ASpan[I])) * 16777619) and $FFFFFFFF;
  end;
  Result.X := Axis;
  Result.Y := Axis;
  Result.Z := Axis;
  Result.Placed := True;
end;

function AddWrap64(const ALeft, ARight: QWord): QWord;
begin
  if ARight > High(QWord) - ALeft then
  begin
    Result := ARight - (High(QWord) - ALeft) - 1;
  end
  else
  begin
    Result := ALeft + ARight;
  end;
end;

function MixSignature(const AState, AValue: QWord): QWord;
var
  LLow: QWord;
  LHigh: QWord;
begin
  LLow := ((AState xor (AValue and $FFFFFFFF)) and $FFFFFFFF) * 2246822519;
  LHigh := (((AState shr 32) xor (AValue shr 32)) and $FFFFFFFF) * 3266489917;
  Result := ((LLow xor (LLow shr 16)) and $FFFFFFFF) or
    (((LHigh xor (LHigh shr 13)) and $FFFFFFFF) shl 32);
end;

function StructuralAnchor(const ASignature: QWord): TIslandPosition;
var
  LState: QWord;

  function Axis: Integer;
  begin
    LState := ((LState xor (LState shr 16)) * 2246822519) and $FFFFFFFF;
    LState := ((LState xor (LState shr 13)) * 3266489917) and $FFFFFFFF;
    LState := (LState xor (LState shr 16)) and $FFFFFFFF;
    Result := Integer(LState mod 2000001) - 1000000;
  end;

begin
  LState := ((ASignature and $FFFFFFFF) xor (ASignature shr 32) xor
    2166136261) and $FFFFFFFF;
  LState := ((LState xor (LState shr 16)) * 16777619) and $FFFFFFFF;
  Result.X := Axis;
  Result.Y := Axis;
  Result.Z := Axis;
  Result.Placed := True;
end;

function AxisDelta(const AFirst, ASecond: Integer): QWord;
var
  LDifference: Int64;
begin
  LDifference := Int64(AFirst) - Int64(ASecond);
  if LDifference < 0 then
  begin
    Result := QWord(-LDifference);
  end
  else
  begin
    Result := QWord(LDifference);
  end;
end;

function IntegerSquareRoot(const AValue: QWord): QWord;
var
  LBit: QWord;
  LRemainder: QWord;
  LRoot: QWord;
begin
  LRemainder := AValue;
  LRoot := 0;
  LBit := QWord(1) shl 62;
  while LBit > LRemainder do
  begin
    LBit := LBit shr 2;
  end;
  while LBit <> 0 do
  begin
    if LRemainder >= LRoot + LBit then
    begin
      Dec(LRemainder, LRoot + LBit);
      LRoot := (LRoot shr 1) + LBit;
    end
    else
    begin
      LRoot := LRoot shr 1;
    end;
    LBit := LBit shr 2;
  end;
  Result := LRoot;
end;

function IslandDistance(const ALeft, ARight: TIslandPosition): Integer;
const
  CMaximumSquare = QWord(High(Integer)) * QWord(High(Integer));
var
  LDx: QWord;
  LDy: QWord;
  LDz: QWord;
  LSum: QWord;
begin
  LDx := AxisDelta(ALeft.X, ARight.X);
  LDy := AxisDelta(ALeft.Y, ARight.Y);
  LDz := AxisDelta(ALeft.Z, ARight.Z);
  if (LDx >= QWord(High(Integer))) or (LDy >= QWord(High(Integer))) or
    (LDz >= QWord(High(Integer))) then
  begin
    Exit(High(Integer));
  end;
  LSum := LDx * LDx + LDy * LDy + LDz * LDz;
  if LSum >= CMaximumSquare then
  begin
    Exit(High(Integer));
  end;
  Result := Integer(IntegerSquareRoot(LSum));
end;

function Centroid(const ALeft, ARight: TIslandPosition;
  const ALeftMass, ARightMass: Int64): TIslandPosition;
var
  LMass: Int64;
begin
  if (ALeftMass < 0) or (ARightMass < 0) then
  begin
    Result := Default(TIslandPosition);
    Exit;
  end;
  LMass := ALeftMass + ARightMass;
  if LMass <= 0 then
  begin
    Result := Default(TIslandPosition);
    Exit;
  end;
  Result.X := (Int64(ALeft.X) * ALeftMass + Int64(ARight.X) * ARightMass) div LMass;
  Result.Y := (Int64(ALeft.Y) * ALeftMass + Int64(ARight.Y) * ARightMass) div LMass;
  Result.Z := (Int64(ALeft.Z) * ALeftMass + Int64(ARight.Z) * ARightMass) div LMass;
  Result.Placed := True;
end;

procedure RelaxPositionsPasses(var APoints: TPositions;
  const AEdges: TAttractions; const APasses: Integer);
type
  TSum = record
    X: Int64;
    Y: Int64;
    Z: Int64;
    Mass: Int64;
  end;
var
  LAnchor: TPositions;
  LSums: array of TSum;
  LPass: Integer;
  I: Integer;
  LEdge: TAttraction;
  LWeight: Int64;

  procedure Pull(const AIndex: Integer; const APoint: TIslandPosition;
    const AMass: Int64);
  begin
    Inc(LSums[AIndex].X, AMass * APoint.X);
    Inc(LSums[AIndex].Y, AMass * APoint.Y);
    Inc(LSums[AIndex].Z, AMass * APoint.Z);
    Inc(LSums[AIndex].Mass, AMass);
  end;

begin
  if (Length(APoints) = 0) or (APasses <= 0) then
  begin
    Exit;
  end;
  { Damped simultaneous relaxation. Each vertex keeps a tether to its
    original position. Weak ties move neighbours without forcing a union. }
  LAnchor := Copy(APoints);
  SetLength(LSums, Length(APoints));
  for LPass := 1 to APasses do
  begin
    for I := 0 to High(APoints) do
    begin
      LSums[I] := Default(TSum);
      Pull(I, LAnchor[I], 200);
    end;
    for LEdge in AEdges do
    begin
      LWeight := Abs(LEdge.Weight) div 1000;
      if LWeight <= 0 then
      begin
        Continue;
      end;
      Pull(LEdge.Left, APoints[LEdge.Right], LWeight);
      Pull(LEdge.Right, APoints[LEdge.Left], LWeight);
    end;
    for I := 0 to High(APoints) do
    begin
      Pull(I, APoints[I], LSums[I].Mass);
      APoints[I].X := LSums[I].X div LSums[I].Mass;
      APoints[I].Y := LSums[I].Y div LSums[I].Mass;
      APoints[I].Z := LSums[I].Z div LSums[I].Mass;
    end;
  end;
end;

procedure RelaxPositions(var APoints: TPositions; const AEdges: TAttractions);
begin
  RelaxPositionsPasses(APoints, AEdges, 8);
end;

end.
