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
  Classes,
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
  LRevisionsText: String;
  LPrimary: String;
  LRevisionList: TStringList;
  LRevisionIDs: array of String;
  LIndex: Integer;
  LRoot: String;
begin
  LRoot := Value('--root');
  LRevision := Value('--revision');
  LRevisionsText := Value('--revisions');
  LPrimary := Value('--primary');
  LAllowlist := Value('--allowlist');
  LAnchorPath := Value('--anchor');
  Require('--root', LRoot);
  if LRevisionsText = '' then
  begin
    Require('--revision', LRevision);
    LRevisionsText := LRevision;
  end;
  if LPrimary = '' then
  begin
    LPrimary := LRevision;
  end;
  Require('--primary', LPrimary);
  Require('--allowlist', LAllowlist);
  Require('--anchor', LAnchorPath);
  LRevisionList := TStringList.Create;
  try
    LRevisionList.StrictDelimiter := True;
    LRevisionList.Delimiter := ',';
    LRevisionList.DelimitedText := LRevisionsText;
    SetLength(LRevisionIDs, LRevisionList.Count);
    for LIndex := 0 to LRevisionList.Count - 1 do
    begin
      LRevisionIDs[LIndex] := LRevisionList[LIndex];
    end;
    if not ExportArgoPeerRevisions(LRoot, LRevisionIDs, LPrimary,
        LAllowlist, LAnchorPath, LAnchor, LError) then
    begin
      WriteLn(StdErr, LError);
      Halt(1);
    end;
  finally
    LRevisionList.Free;
  end;
  WriteLn('revision=', LAnchor.RevisionID, ' manifest-bytes=',
    LAnchor.ManifestSize, ' manifest-sha256=', LAnchor.ManifestDigest);
end.
