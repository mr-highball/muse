(*
Copyright (c) 2026 mr-highball
SPDX-License-Identifier: LicenseRef-Muse-NC-1.0
Muse - noncommercial research and use with attribution.
Commercial use requires written permission. See LICENSE and NOTICE.md.
*)

program MuseLynceusCheck;

{$mode delphi}
{$H+}

uses
  SysUtils,
  muse.lynceus,
  muse.themis.stopping;

type
  TBadInspector = class(TLynceusInspector)
  public
    class function Name: String; override;
    class function Choose(const ALayout: TOutputIslands; const ABudget,
      ADepth: Integer; const ASeed: Cardinal): TInspectionOrder; override;
  end;

class function TBadInspector.Name: String;
begin
  Result := 'fixture';
end;

class function TBadInspector.Choose(const ALayout: TOutputIslands;
  const ABudget, ADepth: Integer; const ASeed: Cardinal): TInspectionOrder;
begin
  Result := nil;
  SetLength(Result, ABudget);
  ALayout[0].Width := 17;
  { Every entry in this deliberately malformed selection names cell zero. }
end;

procedure Check(const ACondition: Boolean; const AMessage: String);
begin
  if not ACondition then
  begin
    raise Exception.Create(AMessage);
  end;
end;

function Selected(const ACells: TOutputIslands): String;
var
  LIndex: Integer;
begin
  Result := '';
  for LIndex := 0 to High(ACells) do
  begin
    if ACells[LIndex].Selected then
    begin
      Result := Result + '/' + IntToStr(LIndex);
    end;
  end;
end;

procedure CheckRemoteEvidence;
var
  LCells: TOutputIslands;
  LActive: TThemisActivations;
  LIndex: Integer;
  LLink: TOutputLink;
  LPrompt: Boolean;
  LDistant: Boolean;
begin
  SetLength(LCells, 5);
  SetLength(LActive, 6);
  for LIndex := 0 to High(LCells) do
  begin
    LCells[LIndex].First := LIndex + 1;
    LCells[LIndex].Width := 1;
    LCells[LIndex].Previous := LIndex - 1;
    LCells[LIndex].Following := LIndex + 1;
  end;
  LCells[4].Following := -1;
  LCells[2].Uncertainty := 0.4;
  LCells[4].Affected := True;
  LActive[0].Islands := [91];
  LActive[0].Clouds := [41];
  LActive[1].Islands := [91, 91, 42];
  LActive[1].Clouds := [41, 41, 60];
  LActive[2].Islands := [60];
  LActive[2].Clouds := [42];
  LActive[5].Islands := [42];
  LActive[5].Clouds := [60];
  MapActivations(LCells, LActive);
  LPrompt := False;
  LDistant := False;
  for LLink in LCells[0].Links do
  begin
    Check((LLink.Islands = 1) and (LLink.Clouds = 1),
      'A repeated activation falsely multiplied support');
    LPrompt := LPrompt or (LLink.Target = -1);
    LDistant := LDistant or (LLink.Target = 4);
  end;
  Check(LPrompt and LDistant and (Length(LCells[0].Links) = 2) and
    (Length(LCells[1].Links) = 0) and (Length(LCells[4].Links) = 1),
    'Input and remote edges or ID namespaces were lost');
  SelectCells(InspectorByName(DefaultInspector), LCells, 1, 1, 42);
  Check(Selected(LCells) = '/0', 'Distant change failed to reopen its peer');
  LActive[5] := Default(TThemisActivation);
  MapActivations(LCells, LActive);
  SelectCells(InspectorByName(DefaultInspector), LCells, 1, 1, 42);
  Check(Selected(LCells) = '/1', 'Removed remote linkage still steered inspection');
end;

procedure Main;
var
  LCells: TOutputIslands;
  LIndex: Integer;
  LCount: Integer;
  LBefore: String;
  LSampled: TInspectorClass;
  LLinked: TInspectorClass;
  LRejected: Boolean;
begin
  CheckRemoteEvidence;
  SetLength(LCells, 2500);
  for LIndex := 0 to High(LCells) do
  begin
    LCells[LIndex].First := LIndex + 1;
    LCells[LIndex].Width := 1;
    LCells[LIndex].Previous := LIndex - 1;
    LCells[LIndex].Following := LIndex + 1;
  end;
  LCells[High(LCells)].Following := -1;
  LCells[2178].Uncertainty := 1;
  LCells[10].Uncertainty := 0.75;
  LCells[11].Affected := True;
  LLinked := InspectorByName(DefaultInspector);
  LSampled := InspectorByName('sampled');
  SelectCells(LLinked, LCells, 2, 0, 42);
  Check(Selected(LCells) = '/2177/2178', 'Weak cell and cause not inspected');
  SelectCells(LLinked, LCells, 4, 1, 42);
  Check(Selected(LCells) = '/9/10/2177/2178',
    'Local and independent selections did not both survive');
  SelectCells(LSampled, LCells, 20, 0, 42);
  LBefore := Selected(LCells);
  LCount := 0;
  for LIndex := 0 to High(LCells) do
  begin
    Inc(LCount, Ord(LCells[LIndex].Selected));
  end;
  Check(LCount = 20, 'Inspection exceeded or underspent the allocation');
  SelectCells(LSampled, LCells, 20, 0, 42);
  Check(LBefore = Selected(LCells), 'Seed did not reproduce selection');
  SelectCells(LSampled, LCells, 20, 1, 42);
  Check(LBefore <> Selected(LCells), 'Next pass repeated the sample');
  SelectCells(LSampled, LCells, 20, 0, 91);
  Check(LBefore <> Selected(LCells), 'Changing seed did not change sample');
  LBefore := Selected(LCells);
  RegisterInspector(TBadInspector);
  LRejected := False;
  try
    SelectCells(InspectorByName('fixture'), LCells, 2, 1, 42);
  except
    on EArgumentException do
    begin
      LRejected := True;
    end;
  end;
  Check(LRejected and (LCells[0].Width = 1) and (Selected(LCells) = LBefore),
    'Rejected inspector affected output layout');
  LRejected := False;
  try
    RegisterInspector(TBadInspector);
  except
    on EArgumentException do
    begin
      LRejected := True;
    end;
  end;
  Check(LRejected, 'Duplicate policy accepted');
  WriteLn('PASS Lynceus 2500 cells, neighborhood, repeatable sampling and isolation');
end;

begin
  Main;
end.
