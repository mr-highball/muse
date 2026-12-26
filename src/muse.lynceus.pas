(*
Copyright (c) 2026 mr-highball
SPDX-License-Identifier: LicenseRef-Muse-NC-1.0
Muse - noncommercial research and use with attribution.
Commercial use requires written permission. See LICENSE and NOTICE.md.
*)

unit muse.lynceus;

(*
  +------------------------------------------------------------------------+
  |  L Y N C E U S     /     Inspection strategies                         |
  +---------------------+--------------------------------------------------+
  |          |          |  Choose which cells deserve a closer look        |
  |      \   |   /      |  within the available energy. Inspectors         |
  |       .-----.       |  can nominate cells. WFC and Themis decide       |
  |    .-'  ___  '-.    |  what survives.                                  |
  |   <    ( @ )    >   |                                                  |
  |    '-.  ---  .-'    |  Lynceus sailed on the Argo. His sight was       |
  |       '-----'       |  so keen he could see through the earth.         |
  |      /   |   \      |  Apollonius, Argonautica I.151-155.              |
  +---------------------+--------------------------------------------------+
*)

{$mode delphi}
{$H+}

interface

const
  DefaultInspector = 'linked';

type
  { Spans are one-based. Links are zero-based indices or -1 at the edges. }
  TOutputIsland = record
    First: Integer;
    Width: Integer;
    Previous: Integer;
    Following: Integer;
    Uncertainty: Double;
    Affected: Boolean;
    Selected: Boolean;
  end;
  TOutputIslands = array of TOutputIsland;
  TInspectionOrder = array of Integer;
  TLynceusInspector = class abstract
  public
    class function Name: String; virtual; abstract;
    class function Choose(const ALayout: TOutputIslands; const ABudget,
      ADepth: Integer; const ASeed: Cardinal): TInspectionOrder; virtual; abstract;
  end;
  TInspectorClass = class of TLynceusInspector;

{ Register classes from unit initialization. Generation reads the registry
  after startup. No policy obtains mutable model, trace or provider state. }
procedure RegisterInspector(const AClass: TInspectorClass);
function InspectorByName(const AName: String): TInspectorClass;
procedure SelectCells(const AInspector: TInspectorClass; var ALayout: TOutputIslands;
  const ABudget, ADepth: Integer; const ASeed: Cardinal);

implementation

uses
  SysUtils;

type
  TLinkedInspector = class(TLynceusInspector)
  public
    class function Name: String; override;
    class function Choose(const ALayout: TOutputIslands; const ABudget,
      ADepth: Integer; const ASeed: Cardinal): TInspectionOrder; override;
  end;
  TSampledInspector = class(TLynceusInspector)
  public
    class function Name: String; override;
    class function Choose(const ALayout: TOutputIslands; const ABudget,
      ADepth: Integer; const ASeed: Cardinal): TInspectionOrder; override;
  end;

var
  GInspectors: array of TInspectorClass;

procedure RegisterInspector(const AClass: TInspectorClass);
var
  LClass: TInspectorClass;
begin
  if (AClass = nil) or (AClass.Name = '') then
  begin
    raise EArgumentException.Create('Expected a named reflection inspector');
  end;
  for LClass in GInspectors do
  begin
    if LClass.Name = AClass.Name then
    begin
      raise EArgumentException.Create('Duplicate reflection inspector ' + AClass.Name);
    end;
  end;
  SetLength(GInspectors, Length(GInspectors) + 1);
  GInspectors[High(GInspectors)] := AClass;
end;

function InspectorByName(const AName: String): TInspectorClass;
var
  LClass: TInspectorClass;
begin
  for LClass in GInspectors do
  begin
    if LClass.Name = AName then
    begin
      Exit(LClass);
    end;
  end;
  raise EArgumentException.Create('Unknown reflection inspector ' + AName);
end;

procedure SelectCells(const AInspector: TInspectorClass; var ALayout: TOutputIslands;
  const ABudget, ADepth: Integer; const ASeed: Cardinal);
var
  LOrder: TInspectionOrder;
  LSeen: array of Boolean;
  LIndex: Integer;
begin
  if (AInspector = nil) or (ABudget < 0) or (ABudget > Length(ALayout)) or
    (ADepth < 0) then
  begin
    raise EArgumentException.Create('Invalid reflection selection request');
  end;
  LOrder := AInspector.Choose(Copy(ALayout), ABudget, ADepth, ASeed);
  if Length(LOrder) <> ABudget then
  begin
    raise EArgumentException.Create('Inspector returned the wrong number of cells');
  end;
  SetLength(LSeen, Length(ALayout));
  for LIndex in LOrder do
  begin
    if (LIndex < 0) or (LIndex >= Length(ALayout)) or LSeen[LIndex] then
    begin
      raise EArgumentException.Create('Invalid or duplicate reflection cell');
    end;
    LSeen[LIndex] := True;
  end;
  for LIndex := 0 to High(ALayout) do
  begin
    ALayout[LIndex].Selected := LSeen[LIndex];
  end;
end;

class function TLinkedInspector.Name: String;
begin
  Result := DefaultInspector;
end;

class function TLinkedInspector.Choose(const ALayout: TOutputIslands;
  const ABudget, ADepth: Integer; const ASeed: Cardinal): TInspectionOrder;
var
  LPicked: array of Boolean;
  LBest: Integer;
  LIndex: Integer;
  LSite: Integer;
  LCell: TOutputIsland;
  LScore: Double;
  LBestScore: Double;
  LFlank: Double;
  LBestFlank: Double;
  LNear: Boolean;
begin
  Result := nil;
  SetLength(Result, ABudget);
  SetLength(LPicked, Length(ALayout));
  for LSite := 0 to ABudget - 1 do
  begin
    LBest := -1;
    LBestScore := -1;
    LBestFlank := -1;
    for LIndex := 0 to High(ALayout) do
    begin
      if LPicked[LIndex] then
      begin
        Continue;
      end;
      LCell := ALayout[LIndex];
      LNear := LCell.Affected or
        ((LCell.Previous >= 0) and ALayout[LCell.Previous].Affected);
      LFlank := 0;
      if LCell.Following >= 0 then
      begin
        LFlank := ALayout[LCell.Following].Uncertainty;
        LNear := LNear or ALayout[LCell.Following].Affected;
      end;
      { Weak downstream evidence can implicate its predecessor. Give
        recently touched neighborhoods a second opportunity, but let
        an independent weak link outrank a repaired neighborhood. }
      LScore := 1 - (1 - LCell.Uncertainty) * (1 - LFlank);
      if (ADepth > 0) and LNear then
      begin
        LScore := 1 - Sqr(1 - LScore);
      end;
      if (LBest < 0) or (LScore > LBestScore) or
        ((LScore = LBestScore) and (LFlank > LBestFlank)) then
      begin
        LBest := LIndex;
        LBestScore := LScore;
        LBestFlank := LFlank;
      end;
    end;
    Result[LSite] := LBest;
    LPicked[LBest] := True;
  end;
end;

class function TSampledInspector.Name: String;
begin
  Result := 'sampled';
end;

class function TSampledInspector.Choose(const ALayout: TOutputIslands;
  const ABudget, ADepth: Integer; const ASeed: Cardinal): TInspectionOrder;
var
  LPool: TInspectionOrder;
  LState: Cardinal;
  LIndex: Integer;
  LOther: Integer;
begin
  { Partial Fisher-Yates. This stream is independent of WFC's RNG. }
  Result := nil;
  SetLength(Result, ABudget);
  SetLength(LPool, Length(ALayout));
  for LIndex := 0 to High(LPool) do
  begin
    LPool[LIndex] := LIndex;
  end;
  LState := ASeed xor Cardinal((QWord(ADepth) * $9E3779B9) and $FFFFFFFF);
  for LIndex := 0 to ABudget - 1 do
  begin
    LState := Cardinal((QWord(LState) * 1664525 + 1013904223) and $FFFFFFFF);
    LOther := LIndex + Integer((QWord(LState) *
      Cardinal(Length(LPool) - LIndex)) shr 32);
    Result[LIndex] := LPool[LOther];
    LPool[LOther] := LPool[LIndex];
  end;
end;

initialization
  RegisterInspector(TLinkedInspector);
  RegisterInspector(TSampledInspector);

end.
