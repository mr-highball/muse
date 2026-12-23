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
  out ALease: TLifecycleLease; out AError: String): Boolean;

implementation

{$IFDEF MSWINDOWS}
uses
  Windows;
{$ELSE}
uses
  BaseUnix;

const
  LockExclusive = 2;
  LockNonBlocking = 4;
  LockUnlock = 8;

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
    UnixFlock(FHandle, LockUnlock);
    fpClose(FHandle);
    {$ENDIF}
    FHandle := THandle(-1);
  end;
  inherited Destroy;
end;

function TryAcquireLifecycleLease(const APath: String;
  out ALease: TLifecycleLease; out AError: String): Boolean;
var
  LHandle: THandle;
  {$IFDEF MSWINDOWS}
  LWidePath: UnicodeString;
  {$ENDIF}
begin
  ALease := nil;
  AError := '';
  {$IFDEF MSWINDOWS}
  LWidePath := UnicodeString(APath);
  LHandle := CreateFileW(PWideChar(LWidePath), GENERIC_READ or GENERIC_WRITE,
    0, nil,
    OPEN_ALWAYS, FILE_ATTRIBUTE_NORMAL, 0);
  if LHandle = INVALID_HANDLE_VALUE then
  begin
    AError := 'Lifecycle writer lease is busy';
    Exit(False);
  end;
  {$ELSE}
  LHandle := fpOpen(PChar(APath), O_RDWR or O_CREAT, &600);
  if LHandle < 0 then
  begin
    AError := 'Cannot open the lifecycle writer lease';
    Exit(False);
  end;
  if UnixFlock(LHandle, LockExclusive or LockNonBlocking) <> 0 then
  begin
    fpClose(LHandle);
    AError := 'Lifecycle writer lease is busy';
    Exit(False);
  end;
  {$ENDIF}
  ALease := TLifecycleLease.Create(LHandle, APath);
  Result := True;
end;

end.
