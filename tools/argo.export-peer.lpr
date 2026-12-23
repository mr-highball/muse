(*
Copyright (c) 2026 mr-highball
SPDX-License-Identifier: LicenseRef-Muse-NC-1.0
Muse - noncommercial research and use with attribution.
Commercial use requires written permission. See LICENSE and NOTICE.md.
*)
program ArgoExportPeer;

{$mode delphi}
{$H+}

uses
  SysUtils,
  argo.remote.manifest;

function Value(const AName: String): String;
var
  LIndex: Integer;
begin
  Result := '';
  for LIndex := 1 to ParamCount - 1 do
  begin
    if ParamStr(LIndex) = AName then
    begin
      Exit(ParamStr(LIndex + 1));
    end;
  end;
end;

procedure Require(const AName, AValue: String);
begin
  if (AValue = '') or AValue.StartsWith('--') then
  begin
    raise EArgumentException.Create('Missing ' + AName);
  end;
end;

var
  LAnchor: TArgoRemoteTrustAnchor;
  LAnchorPath: String;
  LAllowlist: String;
  LError: String;
  LRevision: String;
  LRoot: String;
begin
  LRoot := Value('--root');
  LRevision := Value('--revision');
  LAllowlist := Value('--allowlist');
  LAnchorPath := Value('--anchor');
  Require('--root', LRoot);
  Require('--revision', LRevision);
  Require('--allowlist', LAllowlist);
  Require('--anchor', LAnchorPath);
  if not ExportArgoPeerRevision(LRoot, LRevision, LAllowlist,
      LAnchorPath, LAnchor, LError) then
  begin
    WriteLn(StdErr, LError);
    Halt(1);
  end;
  WriteLn('revision=', LAnchor.RevisionID, ' manifest-bytes=',
    LAnchor.ManifestSize, ' manifest-sha256=', LAnchor.ManifestDigest);
end.
