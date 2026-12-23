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
function IslandDistance(const ALeft, ARight: TIslandPosition): Integer;
function Centroid(const ALeft, ARight: TIslandPosition;
  const ALeftMass, ARightMass: Int64): TIslandPosition;
procedure RelaxPositions(var APoints: TPositions; const AEdges: TAttractions);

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

function IslandDistance(const ALeft, ARight: TIslandPosition): Integer;
begin
  Result := Trunc(Sqrt(Sqr(Int64(ALeft.X) - ARight.X) +
    Sqr(Int64(ALeft.Y) - ARight.Y) + Sqr(Int64(ALeft.Z) - ARight.Z)));
end;

function Centroid(const ALeft, ARight: TIslandPosition;
  const ALeftMass, ARightMass: Int64): TIslandPosition;
var
  LMass: Int64;
begin
  LMass := ALeftMass + ARightMass;
  Result.X := (ALeft.X * ALeftMass + ARight.X * ARightMass) div LMass;
  Result.Y := (ALeft.Y * ALeftMass + ARight.Y * ARightMass) div LMass;
  Result.Z := (ALeft.Z * ALeftMass + ARight.Z * ARightMass) div LMass;
  Result.Placed := True;
end;

procedure RelaxPositions(var APoints: TPositions; const AEdges: TAttractions);
type
  TSum = record
    X, Y, Z, Mass: Int64;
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
  { Damped simultaneous relaxation. Each vertex keeps a tether to its
    original position. Weak ties move neighbours without forcing a union. }
  LAnchor := Copy(APoints);
  SetLength(LSums, Length(APoints));
  for LPass := 1 to 8 do
  begin
    for I := 0 to High(APoints) do
    begin
      LSums[I] := Default(TSum);
      Pull(I, LAnchor[I], 200);
    end;
    for LEdge in AEdges do
    begin
      LWeight := Abs(LEdge.Weight) div 1000;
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

end.
