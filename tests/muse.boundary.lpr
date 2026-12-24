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

function DirectiveMarker(const ASource: String;
  const AStart, AEnd: Integer): Char;
var
  LIndex: Integer;
  LName: String;
begin
  LIndex := AStart;
  while (LIndex <= AEnd) and (ASource[LIndex] in [' ', #9, #10, #13]) do
  begin
    Inc(LIndex);
  end;
  LName := '';
  while (LIndex <= AEnd) and
    (ASource[LIndex] in ['a'..'z', 'A'..'Z', '0'..'9', '_']) do
  begin
    LName := LName + LowerCase(ASource[LIndex]);
    Inc(LIndex);
  end;
  if (LName = 'if') or (LName = 'ifdef') or
    (LName = 'ifndef') or (LName = 'ifopt') then
  begin
    Result := #1;
  end
  else if LName = 'else' then
  begin
    Result := #2;
  end
  else if LName = 'elseif' then
  begin
    Result := #3;
  end
  else if (LName = 'endif') or (LName = 'ifend') then
  begin
    Result := #4;
  end
  else
  begin
    Result := ' ';
  end;
end;

function PascalCode(const ASource: String): String;
var
  LCharacter: Char;
  LDirectiveStart: Integer;
  LIndex: Integer;
  LState: Integer;
begin
  Result := ASource;
  LState := 0;
  LDirectiveStart := 0;
  LIndex := 1;
  while LIndex <= Length(Result) do
  begin
    LCharacter := Result[LIndex];
    case LState of
      0:
        if LCharacter in [#1..#4] then
        begin
          Result[LIndex] := ' ';
        end
        else if LCharacter = '''' then
        begin
          Result[LIndex] := ' ';
          LState := 1;
        end
        else if LCharacter = '{' then
        begin
          Result[LIndex] := ' ';
          if (LIndex < Length(Result)) and (Result[LIndex + 1] = '$') then
          begin
            LDirectiveStart := LIndex + 2;
          end
          else
          begin
            LDirectiveStart := 0;
          end;
          LState := 2;
        end
        else if (LCharacter = '(') and (LIndex < Length(Result)) and
          (Result[LIndex + 1] = '*') then
        begin
          Result[LIndex] := ' ';
          Result[LIndex + 1] := ' ';
          if (LIndex + 2 <= Length(Result)) and (Result[LIndex + 2] = '$') then
          begin
            LDirectiveStart := LIndex + 3;
          end
          else
          begin
            LDirectiveStart := 0;
          end;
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
            if LDirectiveStart > 0 then
            begin
              Result[LIndex] := DirectiveMarker(ASource, LDirectiveStart,
                LIndex - 1);
            end;
            LDirectiveStart := 0;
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
            if LDirectiveStart > 0 then
            begin
              Result[LIndex + 1] := DirectiveMarker(ASource, LDirectiveStart,
                LIndex - 1);
            end;
            LDirectiveStart := 0;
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

type
  TUsesStates = record
    InUses: Boolean;
    OutsideUses: Boolean;
  end;

  TBranchFrame = record
    EntryStates: TUsesStates;
    ExitStates: TUsesStates;
    HasElse: Boolean;
  end;

function MergeStates(const ALeft, ARight: TUsesStates): TUsesStates;
begin
  Result.InUses := ALeft.InUses or ARight.InUses;
  Result.OutsideUses := ALeft.OutsideUses or ARight.OutsideUses;
end;

function IsNonUsesKeyword(const AToken: String): Boolean;
begin
  Result := (AToken = 'const') or (AToken = 'type') or (AToken = 'var') or
    (AToken = 'resourcestring') or (AToken = 'threadvar') or
    (AToken = 'procedure') or (AToken = 'function') or
    (AToken = 'constructor') or (AToken = 'destructor') or
    (AToken = 'operator') or (AToken = 'property') or (AToken = 'class') or
    (AToken = 'begin') or (AToken = 'implementation') or
    (AToken = 'initialization') or (AToken = 'finalization') or
    (AToken = 'end');
end;

function NormalizeBoundaryPath(const APath: String): String;
begin
  Result := LowerCase(StringReplace(APath, '\', '/', [rfReplaceAll]));
end;

function AllowsHttpServerImport(const ANormalizedPath: String): Boolean;
begin
  Result := (ANormalizedPath = 'src/argo.remote.server.pas') or
    (ANormalizedPath = 'src/muse.service.http.pas');
end;

procedure CheckSourceText(const APath, ASource: String);
var
  LActive: TUsesStates;
  LCode: String;
  LDependency: String;
  LIndex: Integer;
  LNormalizedPath: String;
  LStack: array of TBranchFrame;
  LStart: Integer;
  LTop: Integer;
begin
  LNormalizedPath := NormalizeBoundaryPath(APath);
  if Pos('src/internal/', LNormalizedPath) = 1 then
  begin
    Exit;
  end;
  LCode := LowerCase(PascalCode(ASource));
  LActive.InUses := False;
  LActive.OutsideUses := True;
  LStack := nil;
  LIndex := 1;
  while LIndex <= Length(LCode) do
  begin
    if LCode[LIndex] = #1 then
    begin
      LTop := Length(LStack);
      SetLength(LStack, LTop + 1);
      LStack[LTop].EntryStates := LActive;
      LStack[LTop].ExitStates.InUses := False;
      LStack[LTop].ExitStates.OutsideUses := False;
      LStack[LTop].HasElse := False;
      Inc(LIndex);
      Continue;
    end;
    if (LCode[LIndex] = #2) or (LCode[LIndex] = #3) then
    begin
      if Length(LStack) > 0 then
      begin
        LTop := High(LStack);
        LStack[LTop].ExitStates := MergeStates(LStack[LTop].ExitStates, LActive);
        if LCode[LIndex] = #2 then
        begin
          LStack[LTop].HasElse := True;
        end;
        LActive := LStack[LTop].EntryStates;
      end;
      Inc(LIndex);
      Continue;
    end;
    if LCode[LIndex] = #4 then
    begin
      if Length(LStack) > 0 then
      begin
        LTop := High(LStack);
        LActive := MergeStates(LStack[LTop].ExitStates, LActive);
        if not LStack[LTop].HasElse then
        begin
          LActive := MergeStates(LActive, LStack[LTop].EntryStates);
        end;
        SetLength(LStack, LTop);
      end;
      Inc(LIndex);
      Continue;
    end;
    if LCode[LIndex] in ['a'..'z', '_'] then
    begin
      LStart := LIndex;
      repeat
        Inc(LIndex);
      until (LIndex > Length(LCode)) or
        not (LCode[LIndex] in ['a'..'z', '0'..'9', '_', '.']);
      LDependency := Copy(LCode, LStart, LIndex - LStart);
      if LDependency = 'uses' then
      begin
        LActive.InUses := True;
        LActive.OutsideUses := False;
      end
      else if LActive.OutsideUses and IsNonUsesKeyword(LDependency) then
      begin
        LActive.InUses := False;
      end
      else if LActive.InUses then
      begin
        Check(Pos('wfc', LDependency) <> 1,
          APath + ' imports the WFC dependency outside src/internal');
        if Pos('src/', LNormalizedPath) = 1 then
        begin
          Check(Pos('nyx', LDependency) <> 1,
            APath + ' imports a server or UI dependency at the public boundary');
          if not AllowsHttpServerImport(LNormalizedPath) then
          begin
            Check((LDependency <> 'httpdefs') and
              (LDependency <> 'fphttpserver'),
              APath + ' imports a server or UI dependency at the public boundary');
          end;
        end;
      end;
      Continue;
    end;
    if LActive.InUses and (LCode[LIndex] = ';') then
    begin
      LActive.InUses := False;
      LActive.OutsideUses := True;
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
  MustReject('unit bad; interface implementation uses ' +
    '{$IFDEF MSWINDOWS} Windows; {$ELSE} wfc; {$ENDIF} end.');
  MustReject('unit bad; interface implementation uses ' +
    '(*$IFDEF MSWINDOWS*) Windows; (*$ELSE*) wfc; (*$ENDIF*) end.');
  MustReject('unit bad; interface implementation uses ' +
    '{$IFDEF WINDOWS} SysUtils; {$ELSE} Classes, {$ENDIF} ' +
    '{$IFNDEF WINDOWS} wfc; {$ENDIF} end.');
  MustReject('unit bad; interface implementation uses ' +
    '{$IFDEF A} SysUtils, {$IFDEF B} Classes; {$ELSE} StrUtils, {$ENDIF} ' +
    '{$ELSE} Math; {$ENDIF} wfc; end.');
  MustReject('unit bad; interface implementation uses ' +
    '{$IFDEF A} SysUtils; {$ELSEIF Defined(B)} wfc; {$ELSE} Math; {$ENDIF} end.');
  MustReject('unit bad; interface implementation uses ' +
    '{$IFDEF A} SysUtils; {$ELSEIF Defined(B)} Classes; {$ENDIF} wfc; end.');
  MustReject('unit bad; interface implementation uses ' +
    '{$IFDEF A} SysUtils; {$ENDIF} wfc; end.');
  CheckSourceText('tests' + PathDelim + 'synthetic.lpr',
    'program good; uses SysUtils; begin WriteLn(''wfc;''); end.');
  CheckSourceText('tests' + PathDelim + 'synthetic.lpr',
    'unit good; interface implementation uses ' +
    '{$IFDEF WINDOWS} SysUtils; const wfc = 1; {$ELSE} Classes; {$ENDIF} end.');
  CheckSourceText('tests' + PathDelim + 'synthetic.lpr',
    'unit good; interface implementation uses ' +
    '{$IFDEF MSWINDOWS} Windows; {$ELSE} BaseUnix; {$ENDIF} ' +
    'const wfc = 1; end.');
  CheckSourceText('tests' + PathDelim + 'synthetic.lpr',
    'unit good; interface implementation ' +
    '{$IFDEF MSWINDOWS} uses Windows; {$ELSE} uses BaseUnix; {$ENDIF} ' +
    'const wfc = 1; end.');
  CheckSourceText('tests' + PathDelim + 'synthetic.lpr',
    'unit good; interface implementation uses ' +
    '{$IFDEF A} SysUtils, {$IFDEF B} Classes; {$ELSE} StrUtils; {$ENDIF} ' +
    '{$ELSE} Math; {$ENDIF} const wfc = 1; end.');
  CheckSourceText('tests' + PathDelim + 'synthetic.lpr',
    'unit good; interface implementation uses ' +
    '{$IFDEF A} SysUtils; {$ELSEIF Defined(B)} Classes; {$ELSE} Math; {$ENDIF} ' +
    'const wfc = 1; end.');
  CheckSourceText('src/muse.service.http.pas',
    'unit muse.service.http; interface uses httpdefs, fphttpserver; implementation end.');
  CheckSourceText('src\muse.service.http.pas',
    'unit muse.service.http; interface uses httpdefs, fphttpserver; implementation end.');
  LRejected := False;
  try
    CheckSourceText('src/muse.service.pas',
      'unit muse.service; interface uses fphttpserver; implementation end.');
  except
    on Exception do
    begin
      LRejected := True;
    end;
  end;
  Check(LRejected, 'Core service unit accepted an HTTP server import');
  LRejected := False;
  try
    CheckSourceText('src/muse.service.http.pas',
      'unit muse.service.http; interface uses nyx.app; implementation end.');
  except
    on Exception do
    begin
      LRejected := True;
    end;
  end;
  Check(LRejected, 'HTTP service unit accepted a UI import');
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
