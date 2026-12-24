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
function ExportArgoPeerRevisions(const ARoot: String;
  const ARevisionIDs: array of String; const APrimaryRevision,
  AAllowlistPath, AAnchorPath: String; out AAnchor: TArgoRemoteTrustAnchor;
  out AError: String): Boolean;
function LoadArgoRemoteTrustAnchor(const APath: String;
  out AAnchor: TArgoRemoteTrustAnchor; out AError: String): Boolean;

implementation

uses
  Classes,
  muse.model,
  muse.lifecycle.lock,
  argo.identifiers,
  {$IFDEF MSWINDOWS}Windows,{$ELSE}BaseUnix,{$ENDIF}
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

function IsDigest(const AValue: String): Boolean;
var
  LCharacter: Char;
begin
  if Length(AValue) <> 64 then
  begin
    Exit(False);
  end;
  for LCharacter in AValue do
  begin
    if not (LCharacter in ['0'..'9', 'a'..'f']) then
    begin
      Exit(False);
    end;
  end;
  Result := True;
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
  LBytes: RawByteString;
  LFile: TFileStream;
  LId: TGuid;
  LTemporary: String;
  LReplaced: Boolean;
begin
  if CreateGUID(LId) <> 0 then
  begin
    raise EWriteError.Create('Cannot allocate Argo publication name');
  end;
  LTemporary := APath + '.pending-' + GUIDToString(LId);
  try
    LBytes := UTF8Encode(ALines.Text);
    LFile := TFileStream.Create(NativePath(LTemporary), fmCreate);
    try
      if Length(LBytes) > 0 then
      begin
        LFile.WriteBuffer(LBytes[1], Length(LBytes));
      end;
      if not FileFlush(LFile.Handle) then
      begin
        raise EWriteError.Create('Cannot flush ' + APath);
      end;
    finally
      LFile.Free;
    end;
    {$IFDEF MSWINDOWS}
    LReplaced := MoveFileExW(PWideChar(UnicodeString(NativePath(LTemporary))),
      PWideChar(UnicodeString(NativePath(APath))),
      MOVEFILE_REPLACE_EXISTING or MOVEFILE_WRITE_THROUGH);
    {$ELSE}
    LReplaced := fpRename(PChar(NativePath(LTemporary)),
      PChar(NativePath(APath))) = 0;
    {$ENDIF}
    if not LReplaced then
    begin
      raise EWriteError.Create('Cannot publish ' + APath);
    end;
  except
    {$IFDEF MSWINDOWS}
    DeleteFileW(PWideChar(UnicodeString(NativePath(LTemporary))));
    {$ELSE}
    fpUnlink(PChar(NativePath(LTemporary)));
    {$ENDIF}
    raise;
  end;
end;

function ExportArgoPeerRevision(const ARoot, ARevisionID,
  AAllowlistPath, AAnchorPath: String; out AAnchor: TArgoRemoteTrustAnchor;
  out AError: String): Boolean;
begin
  Result := ExportArgoPeerRevisions(ARoot, [ARevisionID], ARevisionID,
    AAllowlistPath, AAnchorPath, AAnchor, AError);
end;

function ExportArgoPeerRevisions(const ARoot: String;
  const ARevisionIDs: array of String; const APrimaryRevision,
  AAllowlistPath, AAnchorPath: String; out AAnchor: TArgoRemoteTrustAnchor;
  out AError: String): Boolean;
var
  LFoundPrimary: Boolean;
  LRevision: String;
  LRevisionIndex: Integer;
  LIndex: Integer;
  LLines: TStringList;
  LReaders: array of TArgoStore;
  LReader: TArgoStore;
  LReferences: TArgoArtifactReferences;
  LSeen: TStringList;
begin
  Result := False;
  AAnchor := Default(TArgoRemoteTrustAnchor);
  AError := '';
  if (Length(ARevisionIDs) = 0) or
      not IsArgoIdentifier(APrimaryRevision) then
  begin
    AError := 'Peer export requires revisions and a canonical primary revision';
    Exit;
  end;
  LLines := TStringList.Create;
  LSeen := TStringList.Create;
  try
    try
      LSeen.Sorted := True;
      LSeen.Duplicates := dupError;
      LLines.Add('# revision|object|kind|relative-path|size|sha256');
      LFoundPrimary := False;
      SetLength(LReaders, Length(ARevisionIDs));
      for LRevisionIndex := 0 to High(ARevisionIDs) do
      begin
        LRevision := ARevisionIDs[LRevisionIndex];
        if not IsArgoIdentifier(LRevision) then
        begin
          AError := 'Peer export revision ID is invalid';
          Exit;
        end;
        if LSeen.IndexOf(LRevision) >= 0 then
        begin
          AError := 'Peer export contains duplicate revision ' + LRevision;
          Exit;
        end;
        LSeen.Add(LRevision);
        LReader := TArgoStore.Create(ARoot, LRevision);
        LReaders[LRevisionIndex] := LReader;
        if LReader.FullValidation(AError) <> rsReady then
        begin
          Exit;
        end;
        if TArgoWriter.ListRevisionObjects(ARoot, LRevision,
            LReferences, AError) <> rsReady then
        begin
          Exit;
        end;
        for LIndex := 0 to High(LReferences) do
        begin
          LLines.Add(LRevision + '|' + LReferences[LIndex].ObjectID + '|' +
            KindName(LReferences[LIndex].Kind) + '|' +
            ObjectPath(LRevision, LReferences[LIndex]) + '|' +
            IntToStr(LReferences[LIndex].Size) + '|' +
            LReferences[LIndex].Digest);
          if (LRevision = APrimaryRevision) and
              (LReferences[LIndex].Kind = aokManifest) then
          begin
            LFoundPrimary := True;
            AAnchor.RevisionID := LRevision;
            AAnchor.ManifestSize := LReferences[LIndex].Size;
            AAnchor.ManifestDigest := LReferences[LIndex].Digest;
          end;
        end;
      end;
      if not LFoundPrimary then
      begin
        AError := 'Primary revision is not present in the peer export';
        Exit;
      end;
      SavePublished(AAllowlistPath, LLines);
      LLines.Text := AAnchor.RevisionID + LineEnding +
        IntToStr(AAnchor.ManifestSize) + LineEnding +
        AAnchor.ManifestDigest + LineEnding;
      SavePublished(AAnchorPath, LLines);
      Result := True;
    except
      on LException: Exception do
      begin
        AError := LException.Message;
      end;
    end;
  finally
    for LRevisionIndex := 0 to High(LReaders) do
    begin
      LReaders[LRevisionIndex].Free;
    end;
    LSeen.Free;
    LLines.Free;
  end;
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
      LLines.LoadFromFile(NativePath(APath));
      if (LLines.Count <> 3) or
          not TryStrToInt64(LLines[1], AAnchor.ManifestSize) or
          (AAnchor.ManifestSize < 0) then
      begin
        raise EReadError.Create('Invalid Argo remote trust anchor');
      end;
      AAnchor.RevisionID := LLines[0];
      AAnchor.ManifestDigest := LowerCase(LLines[2]);
      if not IsArgoIdentifier(AAnchor.RevisionID) or
          not IsDigest(AAnchor.ManifestDigest) then
      begin
        raise EReadError.Create('Invalid Argo remote trust anchor');
      end;
      Result := True;
    except
      on LException: Exception do
      begin
        AError := LException.Message;
      end;
    end;
  finally
    LLines.Free;
  end;
end;

end.
