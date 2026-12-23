(*
Copyright (c) 2026 mr-highball
SPDX-License-Identifier: LicenseRef-Muse-NC-1.0
Muse - noncommercial research and use with attribution.
Commercial use requires written permission. See LICENSE and NOTICE.md.
*)
unit argo.remote.manifest;

{$mode delphi}
{$H+}

interface

uses
  SysUtils;

type
  TArgoRemoteTrustAnchor = record
    RevisionID: String;
    ManifestSize: Int64;
    ManifestDigest: String;
  end;

function ExportArgoPeerRevision(const ARoot, ARevisionID,
  AAllowlistPath, AAnchorPath: String; out AAnchor: TArgoRemoteTrustAnchor;
  out AError: String): Boolean;
function LoadArgoRemoteTrustAnchor(const APath: String;
  out AAnchor: TArgoRemoteTrustAnchor; out AError: String): Boolean;

implementation

uses
  Classes,
  muse.model,
  argo.store;

function KindName(const AKind: TArgoObjectKind): String;
begin
  if AKind = aokManifest then
  begin
    Result := 'manifest';
  end
  else if AKind = aokIndexPage then
  begin
    Result := 'index';
  end
  else
  begin
    Result := 'island';
  end;
end;

function ObjectPath(const ARevisionID: String;
  const AReference: TArgoArtifactReference): String;
begin
  if AReference.Kind = aokManifest then
  begin
    Result := 'revisions/' + ARevisionID + '/manifest.argo';
  end
  else
  begin
    Result := 'objects/' + AReference.ObjectID + '.argo';
  end;
end;

procedure SavePublished(const APath: String; const ALines: TStrings);
var
  LTemporary: String;
begin
  LTemporary := APath + '.new';
  ALines.SaveToFile(LTemporary);
  if FileExists(APath) and not DeleteFile(APath) then
  begin
    raise EWriteError.Create('Cannot replace ' + APath);
  end;
  if not RenameFile(LTemporary, APath) then
  begin
    raise EWriteError.Create('Cannot publish ' + APath);
  end;
end;

function ExportArgoPeerRevision(const ARoot, ARevisionID,
  AAllowlistPath, AAnchorPath: String; out AAnchor: TArgoRemoteTrustAnchor;
  out AError: String): Boolean;
var
  LIndex: Integer;
  LLines: TStringList;
  LReader: TArgoStore;
  LReferences: TArgoArtifactReferences;
begin
  Result := False;
  AAnchor := Default(TArgoRemoteTrustAnchor);
  AError := '';
  LReader := TArgoStore.Create(ARoot, ARevisionID);
  try
    if LReader.FullValidation(AError) <> rsReady then
    begin
      Exit;
    end;
  finally
    LReader.Free;
  end;
  if TArgoWriter.ListRevisionObjects(ARoot, ARevisionID,
      LReferences, AError) <> rsReady then
  begin
    Exit;
  end;
  LLines := TStringList.Create;
  try
    LLines.Add('# revision|object|kind|relative-path|size|sha256');
    for LIndex := 0 to High(LReferences) do
    begin
      LLines.Add(ARevisionID + '|' + LReferences[LIndex].ObjectID + '|' +
        KindName(LReferences[LIndex].Kind) + '|' +
        ObjectPath(ARevisionID, LReferences[LIndex]) + '|' +
        IntToStr(LReferences[LIndex].Size) + '|' +
        LReferences[LIndex].Digest);
      if LReferences[LIndex].Kind = aokManifest then
      begin
        AAnchor.RevisionID := ARevisionID;
        AAnchor.ManifestSize := LReferences[LIndex].Size;
        AAnchor.ManifestDigest := LReferences[LIndex].Digest;
      end;
    end;
    SavePublished(AAllowlistPath, LLines);
    LLines.Text := AAnchor.RevisionID + LineEnding +
      IntToStr(AAnchor.ManifestSize) + LineEnding +
      AAnchor.ManifestDigest + LineEnding;
    SavePublished(AAnchorPath, LLines);
    Result := True;
  except
    on LException: Exception do AError := LException.Message;
  end;
  LLines.Free;
end;

function LoadArgoRemoteTrustAnchor(const APath: String;
  out AAnchor: TArgoRemoteTrustAnchor; out AError: String): Boolean;
var
  LLines: TStringList;
begin
  Result := False;
  AAnchor := Default(TArgoRemoteTrustAnchor);
  AError := '';
  LLines := TStringList.Create;
  try
    try
      LLines.LoadFromFile(APath);
      if (LLines.Count <> 3) or
          not TryStrToInt64(LLines[1], AAnchor.ManifestSize) then
      begin
        raise EReadError.Create('Invalid Argo remote trust anchor');
      end;
      AAnchor.RevisionID := LLines[0];
      AAnchor.ManifestDigest := LLines[2];
      Result := True;
    except
      on LException: Exception do AError := LException.Message;
    end;
  finally
    LLines.Free;
  end;
end;

end.
