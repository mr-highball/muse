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

uses
  muse.themis.stopping;

const
  DefaultInspector = 'linked';

type
  { Spans are one-based. Links are zero-based indices or -1 at the edges. }
  TOutputLink = record
    Target: Integer;
    Islands: Integer;
    Clouds: Integer;
  end;
  TOutputIsland = record
    Links: array of TOutputLink;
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

procedure MapActivations(var ALayout: TOutputIslands;
  const AActivations: TThemisActivations);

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

procedure MapActivations(var ALayout: TOutputIslands;
  const AActivations: TThemisActivations);
type
  TOwner = record
    Id: Cardinal;
    IsCloud: Boolean;
    SharedWithInput: Boolean;
    Cell: Integer;
  end;
var
  LOwners: array of TOwner;
  LCount: Integer;
  LSize: Integer;
  LIndex: Integer;
  LPos: Integer;
  LId: Cardinal;
  LCell: TOutputIsland;
  LActivation: TThemisActivation;

  procedure Attach(const AFrom, ATo: Integer; const ACloud: Boolean);
  var
    LAt: Integer;
  begin
    LAt := 0;
    while (LAt < Length(ALayout[AFrom].Links)) and
      (ALayout[AFrom].Links[LAt].Target <> ATo) do
    begin
      Inc(LAt);
    end;
    if LAt = Length(ALayout[AFrom].Links) then
    begin
      SetLength(ALayout[AFrom].Links, LAt + 1);
      ALayout[AFrom].Links[LAt].Target := ATo;
    end;
    if ACloud then
    begin
      Inc(ALayout[AFrom].Links[LAt].Clouds);
    end
    else
    begin
      Inc(ALayout[AFrom].Links[LAt].Islands);
    end;
  end;

  procedure Observe(const AId: Cardinal; const ACloud: Boolean; const ACell: Integer);
  var
    LSlot: Integer;
    LPrevious: Integer;
  begin
    if AId = 0 then
    begin
      Exit;
    end;
    LSlot := Integer((QWord(AId) * 2654435761 + Ord(ACloud)) and
      QWord(High(LOwners)));
    while (LOwners[LSlot].Id <> 0) and ((LOwners[LSlot].Id <> AId) or
      (LOwners[LSlot].IsCloud <> ACloud)) do
    begin
      LSlot := (LSlot + 1) and High(LOwners);
    end;
    if LOwners[LSlot].Id = 0 then
    begin
      LOwners[LSlot].Id := AId;
      LOwners[LSlot].IsCloud := ACloud;
      LOwners[LSlot].SharedWithInput := ACell < 0;
      LOwners[LSlot].Cell := ACell;
      Exit;
    end;
    LPrevious := LOwners[LSlot].Cell;
    if ACell = LPrevious then
    begin
      Exit;
    end;
    if LOwners[LSlot].SharedWithInput then
    begin
      Attach(ACell, -1, ACloud);
    end;
    if LPrevious >= 0 then
    begin
      Attach(ACell, LPrevious, ACloud);
      Attach(LPrevious, ACell, ACloud);
    end;
    LOwners[LSlot].Cell := ACell;
  end;

begin
  { Keep a prompt edge and a chain between successive distinct owners
    of each Argo ID. A frequent activation cannot fill a quadratic clique.
    The two ID spaces stay disjoint even for identical numeric IDs. }
  for LIndex := 0 to High(ALayout) do
  begin
    ALayout[LIndex].Links := nil;
  end;
  if Length(AActivations) = 0 then
  begin
    Exit;
  end;
  LCount := 0;
  for LActivation in AActivations do
  begin
    Inc(LCount, Length(LActivation.Islands) + Length(LActivation.Clouds));
  end;
  LSize := 2;
  while LSize < LCount * 2 do
  begin
    LSize := LSize * 2;
  end;
  SetLength(LOwners, LSize);
  for LId in AActivations[0].Islands do
  begin
    Observe(LId, False, -1);
  end;
  for LId in AActivations[0].Clouds do
  begin
    Observe(LId, True, -1);
  end;
  for LIndex := 0 to High(ALayout) do
  begin
    LCell := ALayout[LIndex];
    if (LCell.First < 1) or (LCell.Width < 1) or
      (LCell.First + LCell.Width > Length(AActivations)) then
    begin
      raise EArgumentException.Create('Output layout does not match active path');
    end;
    for LPos := LCell.First to LCell.First + LCell.Width - 1 do
    begin
      for LId in AActivations[LPos].Islands do
      begin
        Observe(LId, False, LIndex);
      end;
      for LId in AActivations[LPos].Clouds do
      begin
        Observe(LId, True, LIndex);
      end;
    end;
  end;
end;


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
  LView: TOutputIslands;
  LSeen: array of Boolean;
  LIndex: Integer;
begin
  if (AInspector = nil) or (ABudget < 0) or (ABudget > Length(ALayout)) or
    (ADepth < 0) then
  begin
    raise EArgumentException.Create('Invalid reflection selection request');
  end;
  LView := Copy(ALayout);
  for LIndex := 0 to High(LView) do
  begin
    LView[LIndex].Links := Copy(ALayout[LIndex].Links);
  end;
  LOrder := AInspector.Choose(LView, ABudget, ADepth, ASeed);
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
  LLink: TOutputLink;
  LStrength: Double;
  LSignal: Double;
  LSupport: Integer;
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
      { A recurring island or cloud can make a distant dependency
        visible. Use the strongest connection so a long repeated run
        does not create an unbounded number of votes for one site. }
      LSignal := 0;
      for LLink in LCell.Links do
      begin
        LSupport := LLink.Islands + LLink.Clouds;
        LStrength := LSupport / (1 + LSupport);
        if LLink.Target < 0 then
        begin
          LStrength := LStrength * LCell.Uncertainty;
        end
        else if not ALayout[LLink.Target].Affected then
        begin
          LStrength := LStrength * ALayout[LLink.Target].Uncertainty;
        end;
        if LStrength > LSignal then
        begin
          LSignal := LStrength;
        end;
      end;
      LScore := 1 - (1 - LScore) * (1 - LSignal);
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
