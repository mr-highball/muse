(*
Copyright (c) 2026 mr-highball
SPDX-License-Identifier: LicenseRef-Muse-NC-1.0
Muse - noncommercial research and use with attribution.
Commercial use requires written permission. See LICENSE and NOTICE.md.
*)
program MuseBoundary;

{$mode delphi}
{$H+}

uses
  Classes,
  SysUtils,
  muse.checks,
  muse.internal.bytes;

procedure CheckSourceFile(const APath: String);
var
  LInUses: Boolean;
  LIndex: Integer;
  LLine: String;
  LLines: TStringList;
begin
  if Pos('src' + PathDelim + 'internal' + PathDelim, APath) = 1 then
  begin
    Exit;
  end;
  LLines := TStringList.Create;
  try
    LLines.LoadFromFile(APath);
    LInUses := False;
    for LIndex := 0 to LLines.Count - 1 do
    begin
      LLine := LowerCase(Trim(LLines[LIndex]));
      if LLine = 'uses' then
      begin
        LInUses := True;
        Continue;
      end;
      if LInUses then
      begin
        Check(Pos('wfc', LLine) = 0,
          APath + ' imports the WFC dependency outside src/internal');
        if Pos(';', LLine) > 0 then
        begin
          LInUses := False;
        end;
      end;
    end;
  finally
    LLines.Free;
  end;
end;

procedure Scan(const APath: String);
var
  LEntry: TSearchRec;
  LName: String;
begin
  if FindFirst(IncludeTrailingPathDelimiter(APath) + '*', faAnyFile,
      LEntry) <> 0 then
  begin
    raise EInOutError.Create('Cannot scan ' + APath);
  end;
  try
    repeat
      if (LEntry.Name = '.') or (LEntry.Name = '..') then
      begin
        Continue;
      end;
      LName := IncludeTrailingPathDelimiter(APath) + LEntry.Name;
      if (LEntry.Attr and faDirectory) <> 0 then
      begin
        Scan(LName);
      end
      else if ExtractFileExt(LEntry.Name) = '.pas' then
      begin
        CheckSourceFile(LName);
      end;
    until FindNext(LEntry) <> 0;
  finally
    FindClose(LEntry);
  end;
end;

procedure CheckCodec;
var
  LByte: Byte;
begin
  Check(EncodeByteToken($0A) = 'b0A', 'Byte token encoding changed');
  Check(TryDecodeByteToken('b0A', LByte) and (LByte = $0A),
    'Canonical byte token was rejected');
  Check(not TryDecodeByteToken('b0a', LByte),
    'Lowercase byte token was accepted');
  Check(not TryDecodeByteToken('b+1', LByte),
    'Signed byte token was accepted');
  Check(not TryDecodeByteToken(' b1', LByte),
    'Spaced byte token was accepted');
end;

begin
  Scan('src');
  CheckCodec;
  WriteLn('PASS Muse dependency boundary');
end.
