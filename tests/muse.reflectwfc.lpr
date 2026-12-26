(*
Copyright (c) 2026 mr-highball
SPDX-License-Identifier: LicenseRef-Muse-NC-1.0
Muse - noncommercial research and use with attribution.
Commercial use requires written permission. See LICENSE and NOTICE.md.
*)
program MuseReflectWfc;

{$mode delphi}
{$H+}

uses
  Math,
  SysUtils,
  muse.internal.collapse,
  muse.internal.reflection;

procedure Check(const ACondition: Boolean; const AMessage: String);
begin
  if not ACondition then
  begin
    raise Exception.Create(AMessage);
  end;
end;

function Choices: TReflectionChoices;
begin
  Result := nil;
  SetLength(Result, 5);
  Result[0].Site := 0;
  Result[0].Weight := 100;
  Result[1].Site := 0;
  Result[1].Weight := 10;
  Result[2].Site := 1;
  Result[2].Weight := 100;
  Result[3].Site := 1;
  Result[3].Weight := 10;
  Result[4].Site := 2;
  Result[4].Weight := 100;
end;

procedure Permit(var AMask: TReflectionMask; const ACount, ALeft,
  ARight: Integer);
begin
  AMask[ALeft * ACount + ARight] := 1;
end;

procedure CheckBackwardRevision;
var
  LChoices: TReflectionChoices;
  LMask: TReflectionMask;
  LOther: TReflectionSelection;
  LSelected: TReflectionSelection;
begin
  LChoices := Choices;
  SetLength(LMask, Length(LChoices) * Length(LChoices));
  { Site 2 is a singleton. It permits only choice 3 at site 1, which in turn
    permits only choice 1 at site 0. Propagation must travel backward. }
  Permit(LMask, Length(LChoices), 0, 2);
  Permit(LMask, Length(LChoices), 1, 3);
  Permit(LMask, Length(LChoices), 3, 4);
  Check(CollapseReflection(LChoices, LMask, 42, 16, LSelected) = csResolved,
    'Reflection did not resolve');
  Check((Length(LSelected) = 3) and (LSelected[0] = 1) and
    (LSelected[1] = 3) and (LSelected[2] = 4),
    'Later evidence did not revise the earlier high-weight draft');
  Check(CollapseReflection(LChoices, LMask, 42, 16, LOther) = csResolved,
    'Repeated reflection did not resolve');
  Check((LOther[0] = LSelected[0]) and (LOther[1] = LSelected[1]) and
    (LOther[2] = LSelected[2]), 'Seeded reflection is not deterministic');
end;

procedure CheckContradiction;
var
  LChoices: TReflectionChoices;
  LMask: TReflectionMask;
  LSelected: TReflectionSelection;
begin
  LChoices := Choices;
  SetLength(LMask, Length(LChoices) * Length(LChoices));
  Check(CollapseReflection(LChoices, LMask, 42, 16, LSelected) =
    csContradiction, 'Incompatible reflection resolved');
  Check(Length(LSelected) = 0, 'Contradiction retained a selection');
  Check(CollapseReflection(LChoices, LMask, 42, -1, LSelected) = csLimit,
    'Negative backtrack budget did not report a limit');
end;

procedure CheckWeightedPreference;
var
  LChoices: TReflectionChoices;
  LMask: TReflectionMask;
  LSelected: TReflectionSelection;
begin
  SetLength(LChoices, 2);
  LChoices[0].Site := 0;
  LChoices[0].Weight := 100;
  LChoices[1].Site := 0;
  LChoices[1].Weight := 1;
  SetLength(LMask, 4);
  Check(CollapseReflection(LChoices, LMask, 42, 0, LSelected) = csResolved,
    'Single-site weighted reflection did not resolve');
  Check((Length(LSelected) = 1) and (LSelected[0] = 0),
    'Seeded weighted reflection did not prefer the supported high weight');
end;

procedure CheckRemoteRevision;
var
  LChoices: TReflectionChoices;
  LEdges: TReflectionEdges;
  LMask: TReflectionMask;
  LSelected: TReflectionSelection;
begin
  LChoices := Choices;
  SetLength(LMask, Length(LChoices) * Length(LChoices));
  { The linear path leaves all alternatives open. The last site permits only
    the lower-weight first choice across the remote edge; the middle remains
    independently governed by its own learned weight. }
  Permit(LMask, Length(LChoices), 0, 2);
  Permit(LMask, Length(LChoices), 0, 3);
  Permit(LMask, Length(LChoices), 1, 2);
  Permit(LMask, Length(LChoices), 1, 3);
  Permit(LMask, Length(LChoices), 2, 4);
  Permit(LMask, Length(LChoices), 3, 4);
  Permit(LMask, Length(LChoices), 1, 4);
  SetLength(LEdges, 1);
  LEdges[0].Left := 0;
  LEdges[0].Right := 2;
  Check(CollapseReflection(LChoices, LMask, 42, 16, LSelected,
    LEdges) = csResolved, 'Remote reflection did not resolve');
  Check((Length(LSelected) = 3) and (LSelected[0] = 1) and
    (LSelected[1] = 2) and (LSelected[2] = 4),
    'Remote evidence did not revise the distant draft independently');
end;

procedure CheckMaximumSites;
var
  LChoices: TReflectionChoices;
  LIndex: Integer;
  LMask: TReflectionMask;
  LRejected: Boolean;
  LSelected: TReflectionSelection;
  LSite: Integer;
begin
  SetLength(LChoices, MaximumReflectionSites * 2);
  SetLength(LMask, Length(LChoices) * Length(LChoices));
  for LSite := 0 to MaximumReflectionSites - 1 do
  begin
    LChoices[2 * LSite].Site := LSite;
    LChoices[2 * LSite].Weight := 10;
    LChoices[2 * LSite + 1].Site := LSite;
    LChoices[2 * LSite + 1].Weight := 1;
    if LSite < MaximumReflectionSites - 1 then
    begin
      Permit(LMask, Length(LChoices), 2 * LSite, 2 * LSite + 2);
      Permit(LMask, Length(LChoices), 2 * LSite + 1, 2 * LSite + 3);
    end;
  end;
  Check(CollapseReflection(LChoices, LMask, 42, 20, LSelected) = csResolved,
    'Maximum-site reflection did not resolve');
  Check(Length(LSelected) = MaximumReflectionSites, 'Maximum-site reflection lost a site');
  for LSite := 0 to MaximumReflectionSites - 1 do
  begin
    Check(LSelected[LSite] = 2 * LSite,
      'Maximum-site weighted chain selected an unexpected alternative');
  end;

  SetLength(LChoices, MaximumReflectionSites + 1);
  SetLength(LMask, Length(LChoices) * Length(LChoices));
  for LIndex := 0 to High(LChoices) do
  begin
    LChoices[LIndex].Site := LIndex;
    LChoices[LIndex].Weight := 1;
  end;
  LRejected := False;
  try
    CollapseReflection(LChoices, LMask, 42, 20, LSelected);
  except
    on EArgumentException do
    begin
      LRejected := True;
    end;
  end;
  Check(LRejected, 'Too many reflection sites were accepted');
end;

procedure CheckInvalid;
var
  LChoices: TReflectionChoices;
  LEdges: TReflectionEdges;
  LMask: TReflectionMask;
  LRejected: Boolean;
  LSelected: TReflectionSelection;
begin
  LChoices := Choices;
  SetLength(LMask, 1);
  LRejected := False;
  try
    CollapseReflection(LChoices, LMask, 1, 1, LSelected);
  except
    on EArgumentException do
    begin
      LRejected := True;
    end;
  end;
  Check(LRejected, 'Nonsquare compatibility was accepted');
  SetLength(LMask, Length(LChoices) * Length(LChoices));
  LChoices[2].Site := 2;
  LRejected := False;
  try
    CollapseReflection(LChoices, LMask, 1, 1, LSelected);
  except
    on EArgumentException do
    begin
      LRejected := True;
    end;
  end;
  Check(LRejected, 'Noncontiguous site blocks were accepted');
  LChoices := Choices;
  LChoices[0].Weight := NaN;
  LRejected := False;
  try
    CollapseReflection(LChoices, LMask, 1, 1, LSelected);
  except
    on EArgumentException do
    begin
      LRejected := True;
    end;
  end;
  Check(LRejected, 'NaN weight was accepted');

  LChoices := Choices;
  SetLength(LMask, Length(LChoices) * Length(LChoices));
  SetLength(LEdges, 1);
  LEdges[0].Left := 0;
  LEdges[0].Right := 1;
  LRejected := False;
  try
    CollapseReflection(LChoices, LMask, 1, 1, LSelected, LEdges);
  except
    on EArgumentException do
    begin
      LRejected := True;
    end;
  end;
  Check(LRejected, 'Adjacent extra edge was accepted');

  LEdges[0].Left := 2;
  LEdges[0].Right := 0;
  LRejected := False;
  try
    CollapseReflection(LChoices, LMask, 1, 1, LSelected, LEdges);
  except
    on EArgumentException do
    begin
      LRejected := True;
    end;
  end;
  Check(LRejected, 'Reversed extra edge was accepted');

  SetLength(LEdges, 2);
  LEdges[0].Left := 0;
  LEdges[0].Right := 2;
  LEdges[1] := LEdges[0];
  LRejected := False;
  try
    CollapseReflection(LChoices, LMask, 1, 1, LSelected, LEdges);
  except
    on EArgumentException do
    begin
      LRejected := True;
    end;
  end;
  Check(LRejected, 'Duplicate extra edge was accepted');
end;

begin
  CheckBackwardRevision;
  CheckContradiction;
  CheckWeightedPreference;
  CheckRemoteRevision;
  CheckMaximumSites;
  CheckInvalid;
  WriteLn('PASS Katoptron reflection WFC propagation and validation');
end.
