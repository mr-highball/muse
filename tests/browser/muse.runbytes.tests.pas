(*
Copyright (c) 2026 mr-highball
SPDX-License-Identifier: LicenseRef-Muse-NC-1.0
Muse - noncommercial research and use with attribution.
Commercial use requires written permission. See LICENSE and NOTICE.md.
*)
unit muse.runbytes.tests;

{$mode delphi}
{$H+}

interface

procedure CheckRunBytes;

implementation

uses
  SysUtils,
  muse.browser.runbytes;

procedure Check(const ACondition: Boolean; const AMessage: String);
begin
  if not ACondition then
  begin
    raise Exception.Create(AMessage);
  end;
end;

procedure CheckRunBytes;
var
  I: Integer;
  LChunk: String;
  LExcerpt: TRunExcerpt;
  LHex: String;
  LOffset: Integer;
begin
  Check(FirstRunDifference('', '') = -1, 'Empty runs differ');
  Check(FirstRunDifference('00A1FF', '00A1FF') = -1, 'Equal runs differ');
  Check(FirstRunDifference('00A1FF', '00A2FF') = 1, 'Wrong differing byte');
  Check(FirstRunDifference('00A1', '00A1FF') = 2, 'Longer run end was missed');
  Check(FirstRunDifference('00A1FF', '00A1') = 2, 'Shorter run end was missed');

  LExcerpt := RunExcerpt('', -1, False);
  Check((LExcerpt.BeforeMark = '∅') and (LExcerpt.Mark = ''),
    'Empty run is not visible');
  LExcerpt := RunExcerpt('414243', 1, False);
  Check((LExcerpt.BeforeMark = 'A') and (LExcerpt.Mark = 'B') and
    (LExcerpt.AfterMark = 'C'), 'Readable text excerpt is wrong');
  LExcerpt := RunExcerpt('410A80', 1, False);
  Check((LExcerpt.BeforeMark = 'A') and (LExcerpt.Mark = '\x0A') and
    (LExcerpt.AfterMark = '\x80'), 'Unsafe bytes were not escaped');
  LExcerpt := RunExcerpt('41E282AC42', 2, False);
  Check((LExcerpt.BeforeMark = 'A') and (LExcerpt.Mark = '€') and
    (LExcerpt.AfterMark = 'B'), 'UTF-8 difference split its code point');
  LExcerpt := RunExcerpt('F09F9880', 3, False);
  Check((LExcerpt.BeforeMark = '') and (LExcerpt.Mark <> '') and
    (LExcerpt.AfterMark = ''), 'Four-byte UTF-8 was not one token');

  LExcerpt := RunExcerpt('00A1FF', 1, True);
  Check((LExcerpt.BeforeMark = '00 ') and (LExcerpt.Mark = 'A1') and
    (LExcerpt.AfterMark = ' FF'), 'Hex byte spacing or mark is wrong');
  LExcerpt := RunExcerpt('4142', 2, False);
  Check((LExcerpt.BeforeMark = 'AB') and (LExcerpt.Mark = 'end'),
    'Run end marker is missing');
  LExcerpt := RunExcerpt('4142', 2, True);
  Check((LExcerpt.BeforeMark = '41 42 ') and (LExcerpt.Mark = 'end'),
    'Hex run end context is wrong');
  LExcerpt := RunExcerpt(
    '303132333435363738394142434445464748494A4B4C4D4E4F505152535455', -1,
    False);
  Check(Pos('…', LExcerpt.BeforeMark) > 0,
    'Long identical run was not bounded');

  LExcerpt := RunExcerpt(
    '303132333435363738394142434445464748494A4B4C4D4E4F', 14, True);
  Check((Pos('…', LExcerpt.BeforeMark) = 1) and
    (LExcerpt.Mark = '45') and (Pos('…', LExcerpt.AfterMark) = 0),
    'Bounded leading context is wrong');
  LExcerpt := RunExcerpt(
    '303132333435363738394142434445464748494A4B4C4D4E4F505152535455', 14,
    False);
  Check((Pos('…', LExcerpt.BeforeMark) = 1) and
    (Pos('…', LExcerpt.AfterMark) > 0),
    'Long text excerpt was not ellipsized');

  SetLength(LChunk, 200);
  for I := 1 to Length(LChunk) do
  begin
    if Odd(I) then
    begin
      LChunk[I] := '4';
    end
    else
    begin
      LChunk[I] := '1';
    end;
  end;
  LHex := '';
  for I := 1 to 2000 do
  begin
    LHex := LHex + LChunk;
  end;
  LHex[200001] := '4';
  LHex[200002] := '2';
  LExcerpt := RunExcerpt(LHex, 100000, False);
  Check((LExcerpt.Mark = 'B') and (Length(LExcerpt.BeforeMark) < 40) and
    (Length(LExcerpt.AfterMark) < 40) and LExcerpt.Clipped,
    'Large payload excerpt was not bounded around its difference');
  LOffset := 0;
  LHex := Copy(LHex, 1, 262) + 'E282AC4243';
  LChunk := NextRunBlock(LHex, False, LOffset);
  Check((Length(LChunk) = 131) and (LOffset = 131), 'Partial UTF-8 block');
  Check(NextRunBlock(LHex, False, LOffset) = '€BC', 'Continuation block');
end;

end.
