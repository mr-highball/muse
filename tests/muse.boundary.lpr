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

function PascalCode(const ASource: String): String;
var
  LCharacter: Char;
  LIndex: Integer;
  LState: Integer;
begin
  Result := ASource;
  LState := 0;
  LIndex := 1;
  while LIndex <= Length(Result) do
  begin
    LCharacter := Result[LIndex];
    case LState of
      0:
        if LCharacter = '''' then
        begin
          Result[LIndex] := ' ';
          LState := 1;
        end
        else if LCharacter = '{' then
        begin
          Result[LIndex] := ' ';
          LState := 2;
        end
        else if (LCharacter = '(') and (LIndex < Length(Result)) and
          (Result[LIndex + 1] = '*') then
        begin
          Result[LIndex] := ' ';
          Result[LIndex + 1] := ' ';
          Inc(LIndex);
          LState := 3;
        end
        else if (LCharacter = '/') and (LIndex < Length(Result)) and
          (Result[LIndex + 1] = '/') then
        begin
          Result[LIndex] := ' ';
          Result[LIndex + 1] := ' ';
          Inc(LIndex);
          LState := 4;
        end;
      1:
        begin
          Result[LIndex] := ' ';
          if LCharacter = '''' then
          begin
            if (LIndex < Length(Result)) and (Result[LIndex + 1] = '''') then
            begin
              Result[LIndex + 1] := ' ';
              Inc(LIndex);
            end
            else
            begin
              LState := 0;
            end;
          end;
        end;
      2:
        begin
          Result[LIndex] := ' ';
          if LCharacter = '}' then
          begin
            LState := 0;
          end;
        end;
      3:
        begin
          Result[LIndex] := ' ';
          if (LCharacter = '*') and (LIndex < Length(Result)) and
            (Result[LIndex + 1] = ')') then
          begin
            Result[LIndex + 1] := ' ';
            Inc(LIndex);
            LState := 0;
          end;
        end;
      4:
        begin
          Result[LIndex] := ' ';
          if LCharacter in [#10, #13] then
          begin
            LState := 0;
          end;
        end;
    end;
    Inc(LIndex);
  end;
end;

procedure CheckSourceText(const APath, ASource: String);
var
  LCode: String;
  LDependency: String;
  LInUses: Boolean;
  LIndex: Integer;
  LStart: Integer;
begin
  if Pos('src' + PathDelim + 'internal' + PathDelim,
      LowerCase(APath)) = 1 then
  begin
    Exit;
  end;
  LCode := LowerCase(PascalCode(ASource));
  LInUses := False;
  LIndex := 1;
  while LIndex <= Length(LCode) do
  begin
    if LCode[LIndex] in ['a'..'z', '_'] then
    begin
      LStart := LIndex;
      repeat
        Inc(LIndex);
      until (LIndex > Length(LCode)) or
        not (LCode[LIndex] in ['a'..'z', '0'..'9', '_', '.']);
      LDependency := Copy(LCode, LStart, LIndex - LStart);
      if not LInUses then
      begin
        LInUses := LDependency = 'uses';
      end
      else
      begin
        Check(Pos('wfc', LDependency) <> 1,
          APath + ' imports the WFC dependency outside src/internal');
        if (Pos('src' + PathDelim, LowerCase(APath)) = 1) and
          (LowerCase(APath) <> 'src' + PathDelim + 'argo.remote.server.pas') then
        begin
          Check((LDependency <> 'httpdefs') and
            (LDependency <> 'fphttpserver') and
            (Pos('nyx', LDependency) <> 1),
            APath + ' imports a server or UI dependency at the public boundary');
        end;
      end;
      Continue;
    end;
    if LInUses and (LCode[LIndex] = ';') then
    begin
      LInUses := False;
    end;
    Inc(LIndex);
  end;
end;

procedure CheckSourceFile(const APath: String);
var
  LLines: TStringList;
begin
  LLines := TStringList.Create;
  try
    LLines.LoadFromFile(APath);
    CheckSourceText(APath, LLines.Text);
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
      else if (LowerCase(ExtractFileExt(LEntry.Name)) = '.pas') or
        (LowerCase(ExtractFileExt(LEntry.Name)) = '.lpr') then
      begin
        CheckSourceFile(LName);
      end;
    until FindNext(LEntry) <> 0;
  finally
    FindClose(LEntry);
  end;
end;

procedure CheckLexer;
var
  LRejected: Boolean;

  procedure MustReject(const ASource: String);
  begin
    LRejected := False;
    try
      CheckSourceText('tests' + PathDelim + 'synthetic.lpr', ASource);
    except
      on Exception do
      begin
        LRejected := True;
      end;
    end;
    Check(LRejected, 'Boundary lexer accepted a synthetic WFC import');
  end;

begin
  MustReject('unit bad; interface implementation uses wfc; end.');
  MustReject('unit bad; interface uses' + #10 + '{ note; }' + #10 +
    'wfc;' + #10 + 'implementation end.');
  MustReject('unit bad; interface uses' + #10 + '// ;' + #10 +
    'wfc;' + #10 + 'implementation end.');
  CheckSourceText('tests' + PathDelim + 'synthetic.lpr',
    'program good; uses SysUtils; begin WriteLn(''wfc;''); end.');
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
  Scan('tools');
  Scan('tests');
  CheckLexer;
  CheckCodec;
  WriteLn('PASS Muse dependency boundary');
end.
