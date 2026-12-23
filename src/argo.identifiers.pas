(*
Copyright (c) 2026 mr-highball
SPDX-License-Identifier: LicenseRef-Muse-NC-1.0
Muse - noncommercial research and use with attribution.
Commercial use requires written permission. See LICENSE and NOTICE.md.
*)
unit argo.identifiers;

{$mode delphi}
{$H+}

interface

uses
  SysUtils;

const
  MaximumArgoIdentifierLength = 128;

function IsArgoIdentifier(const AValue: String): Boolean;
procedure RequireArgoIdentifier(const AValue, ALabel: String);

implementation

function IsWindowsDeviceName(const AValue: String): Boolean;
begin
  if (AValue = 'con') or (AValue = 'prn') or (AValue = 'aux') or
      (AValue = 'nul') or (AValue = 'clock$') then
  begin
    Exit(True);
  end;
  if (Length(AValue) = 4) and
      ((Copy(AValue, 1, 3) = 'com') or
      (Copy(AValue, 1, 3) = 'lpt')) and
      (AValue[4] in ['1'..'9']) then
  begin
    Exit(True);
  end;
  Result := False;
end;

function IsArgoIdentifier(const AValue: String): Boolean;
var
  LCharacter: Char;
begin
  if (Length(AValue) < 1) or
      (Length(AValue) > MaximumArgoIdentifierLength) then
  begin
    Exit(False);
  end;
  for LCharacter in AValue do
  begin
    if not (LCharacter in ['a'..'z', '0'..'9', '_', '-']) then
    begin
      Exit(False);
    end;
  end;
  Result := not IsWindowsDeviceName(AValue);
end;

procedure RequireArgoIdentifier(const AValue, ALabel: String);
begin
  if not IsArgoIdentifier(AValue) then
  begin
    raise EArgumentException.CreateFmt(
      '%s must use 1..%d lowercase letters, digits, underscores or hyphens. Device names excluded',
      [ALabel, MaximumArgoIdentifierLength]);
  end;
end;

end.
