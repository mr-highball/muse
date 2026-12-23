(*
Copyright (c) 2026 mr-highball
SPDX-License-Identifier: LicenseRef-Muse-NC-1.0
Muse - noncommercial research and use with attribution.
Commercial use requires written permission. See LICENSE and NOTICE.md.
*)
program MuseSmoke;

{$mode delphi}
{$H+}

uses
  SysUtils,
  muse.checks,
  muse.core,
  muse.paths,
  muse.bytes,
  muse.streams;

procedure CheckReplay;
const
  CSeed = 42;
var
  LFirst: TPathResult;
  LReplay: TPathResult;
  LIndex: Integer;
begin
  LFirst := ResolvePath(Fork, 0, 3, 3, CSeed);
  Check(LFirst.Status = psSolved, 'Expected a solution');
  Check(Length(LFirst.States) = 3, 'Wrong path length');
  Check(LFirst.States[0] = 0, 'Start changed');
  Check(LFirst.States[1] = 1, 'Seed 42 changed its choice at the fork');
  Check(LFirst.States[2] = 3, 'End changed');

  LReplay := ResolvePath(Fork, 0, 3, 3, CSeed);
  Check(LReplay.Status = psSolved, 'Replay failed');
  Check(Length(LReplay.States) = 3, 'Replay length changed');
  for LIndex := 0 to High(LFirst.States) do
  begin
    Check(LFirst.States[LIndex] = LReplay.States[LIndex], 'Seeded replay changed');
  end;
  WriteLn('seed=', CSeed, ' path=0 ', LFirst.States[1], ' 3');
end;

procedure CheckInvalidLength(const ALength: Integer);
var
  LRejected: Boolean;
begin
  LRejected := False;
  try
    ResolvePath(Fork, 0, 3, ALength, 42);
  except
    on EArgumentException do
    begin
      LRejected := True;
    end;
  end;
  Check(LRejected, 'Invalid length was accepted');
end;

procedure CheckBoundaries;
var
  LResult: TPathResult;
begin
  LResult := ResolvePath(Fork, 0, 1, 2, 42);
  Check(LResult.Status = psSolved, 'A listed edge must work');
  LResult := ResolvePath(Fork, 1, 0, 2, 42);
  Check(LResult.Status = psContradiction, 'An inverse edge became legal');
  Check(Length(LResult.States) = 0, 'A failed solve returned stale states');
  LResult := ResolvePath(Fork, 0, 3, 2, 42);
  Check(LResult.Status = psContradiction, 'A missing edge became a shortcut');
  LResult := ResolvePath([], 0, 0, 2, 42);
  Check(LResult.Status = psContradiction, 'Empty rules became a wildcard');
  CheckInvalidLength(1);
  CheckInvalidLength(MaximumPathLength + 1);
  LResult := ResolvePath(SelfLoop, High(Cardinal), High(Cardinal), MaximumPathLength, 42);
  Check(LResult.Status = psSolved, 'Self-loop at maximum length failed');
  Check(Length(LResult.States) = MaximumPathLength, 'Maximum length was truncated');
  Check(LResult.States[1] = High(Cardinal), 'Full-width state ID was truncated');
  LResult := ResolvePath([Fork[0], Fork[0]], 0, 1, 2, 42);
  Check(LResult.Status = psSolved, 'Duplicate transitions changed the path');
end;

begin
  CheckReplay;
  CheckBoundaries;
  WriteLn('PASS Muse native smoke');
  CheckByteContract;
  CheckStreamBoundaries;
  WriteLn('PASS Muse byte contract');
end.
