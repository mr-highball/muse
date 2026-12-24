(*
Copyright (c) 2026 mr-highball
SPDX-License-Identifier: LicenseRef-Muse-NC-1.0
Muse - noncommercial research and use with attribution.
Commercial use requires written permission. See LICENSE and NOTICE.md.
*)
unit muse.lifecycle.lock;

{$mode delphi}
{$H+}

interface

uses
  SysUtils;

type
  TLeaseMode = (lmShared, lmExclusive);

  TLifecycleLease = class
  private
    FHandle: THandle;
    FPath: String;
  public
    constructor Create(const AHandle: THandle; const APath: String);
    destructor Destroy; override;
    property Path: String read FPath;
  end;

function TryAcquireLifecycleLease(const APath: String;
  out ALease: TLifecycleLease; out AError: String): Boolean; overload;
function TryAcquireLifecycleLease(const APath: String; const AMode: TLeaseMode;
  out ALease: TLifecycleLease; out AError: String): Boolean; overload;
function AcquireLifecycleLease(const APath: String; const AMode: TLeaseMode;
  const ATimeoutMilliseconds: Cardinal; out ALease: TLifecycleLease;
  out AError: String): Boolean;
function NativePath(const APath: String): String;

implementation

{$IFDEF MSWINDOWS}
uses
  Windows;
{$ELSE}
uses
  BaseUnix;

const
  CLockShared = 1;
  CLockExclusive = 2;
  CLockNonBlocking = 4;
  CLockUnlock = 8;

function UnixFlock(const AFile: cint; const AOperation: cint): cint;
  cdecl; external 'c' name 'flock';
{$ENDIF}

constructor TLifecycleLease.Create(const AHandle: THandle; const APath: String);
begin
  inherited Create;
  FHandle := AHandle;
  FPath := APath;
end;

destructor TLifecycleLease.Destroy;
begin
  if FHandle <> THandle(-1) then
  begin
    {$IFDEF MSWINDOWS}
    CloseHandle(FHandle);
    {$ELSE}
    UnixFlock(FHandle, CLockUnlock);
    fpClose(FHandle);
    {$ENDIF}
    FHandle := THandle(-1);
  end;
  inherited Destroy;
end;

function NativePath(const APath: String): String;
var
  LAbsolute: String;
begin
  {$IFDEF MSWINDOWS}
  if Copy(APath, 1, 4) = '\\?\' then
  begin
    Exit(StringReplace(APath, '/', '\', [rfReplaceAll]));
  end;
  LAbsolute := ExpandFileName(APath);
  if Copy(LAbsolute, 1, 2) = '\\' then
  begin
    Exit('\\?\UNC\' + Copy(LAbsolute, 3, MaxInt));
  end;
  Result := '\\?\' + LAbsolute;
  {$ELSE}
  LAbsolute := ExpandFileName(APath);
  Result := LAbsolute;
  {$ENDIF}
end;

function TryAcquireLifecycleLease(const APath: String; const AMode: TLeaseMode;
  out ALease: TLifecycleLease; out AError: String): Boolean;
var
  LHandle: THandle;
  {$IFDEF MSWINDOWS}
  LShareMode: DWORD;
  LWidePath: UnicodeString;
  LWindowsError: DWORD;
  {$ELSE}
  LOperation: cint;
  {$ENDIF}
begin
  ALease := nil;
  AError := '';
  {$IFDEF MSWINDOWS}
  LWidePath := UnicodeString(NativePath(APath));
  if AMode = lmShared then
  begin
    LShareMode := FILE_SHARE_READ or FILE_SHARE_WRITE;
  end
  else
  begin
    LShareMode := 0;
  end;
  LHandle := CreateFileW(PWideChar(LWidePath), GENERIC_READ or GENERIC_WRITE,
    LShareMode, nil,
    OPEN_ALWAYS, FILE_ATTRIBUTE_NORMAL, 0);
  if LHandle = INVALID_HANDLE_VALUE then
  begin
    LWindowsError := GetLastError;
    if (LWindowsError = ERROR_SHARING_VIOLATION) or
        (LWindowsError = ERROR_LOCK_VIOLATION) then
    begin
      AError := 'Lifecycle lease is busy';
    end
    else
    begin
      AError := 'Cannot open lifecycle lease (OS error ' +
        IntToStr(LWindowsError) + ')';
    end;
    Exit(False);
  end;
  {$ELSE}
  LHandle := fpOpen(PChar(NativePath(APath)), O_RDWR or O_CREAT, &600);
  if LHandle < 0 then
  begin
    AError := 'Cannot open the lifecycle writer lease';
    Exit(False);
  end;
  if AMode = lmShared then
  begin
    LOperation := CLockShared;
  end
  else
  begin
    LOperation := CLockExclusive;
  end;
  if UnixFlock(LHandle, LOperation or CLockNonBlocking) <> 0 then
  begin
    fpClose(LHandle);
    AError := 'Lifecycle writer lease is busy';
    Exit(False);
  end;
  {$ENDIF}
  ALease := TLifecycleLease.Create(LHandle, APath);
  Result := True;
end;

function TryAcquireLifecycleLease(const APath: String;
  out ALease: TLifecycleLease; out AError: String): Boolean;
begin
  Result := TryAcquireLifecycleLease(APath, lmExclusive, ALease, AError);
end;

function AcquireLifecycleLease(const APath: String; const AMode: TLeaseMode;
  const ATimeoutMilliseconds: Cardinal; out ALease: TLifecycleLease;
  out AError: String): Boolean;
var
  LStarted: QWord;
begin
  LStarted := GetTickCount64;
  repeat
    if TryAcquireLifecycleLease(APath, AMode, ALease, AError) then
    begin
      Exit(True);
    end;
    if Pos('busy', LowerCase(AError)) = 0 then
    begin
      Exit(False);
    end;
    if GetTickCount64 - LStarted >= ATimeoutMilliseconds then
    begin
      Exit(False);
    end;
    Sleep(10);
  until False;
end;

end.
