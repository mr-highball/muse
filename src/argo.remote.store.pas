(*
Copyright (c) 2026 mr-highball
SPDX-License-Identifier: LicenseRef-Muse-NC-1.0
Muse - noncommercial research and use with attribution.
Commercial use requires written permission. See LICENSE and NOTICE.md.
*)
unit argo.remote.store;

{$mode delphi}
{$H+}

interface

uses
  SysUtils,
  argo.remote,
  argo.store,
  muse.model;

type
  TArgoRemoteArtifactTransport = class(TInterfacedObject, IArgoArtifactTransport)
  private
    FClient: TArgoRemoteClient;
    FOwnsClient: Boolean;
    FMetrics: TArgoRemoteMetrics;
    FManifestRevision: String;
    FManifestSize: Int64;
    FManifestDigest: String;
  public
    constructor Create(const AClient: TArgoRemoteClient;
      const AManifestRevision: String; const AManifestSize: Int64;
      const AManifestDigest: String; const AOwnsClient: Boolean = True);
    destructor Destroy; override;
    function ReadObjectRange(const ARevisionID, AObjectID: String;
      const AKind: TArgoObjectKind; const AOffset: Int64;
      const ACount: Integer; const AExpectedSize: Int64;
      const AExpectedDigest: String; out ABytes: TBytes;
      out ATotalSize: Int64; out AError: String): TReadStatus;
    function Metrics: TArgoRemoteMetrics;
  end;

implementation

function ObjectKindName(const AKind: TArgoObjectKind): String;
begin
  Result := '';
  case AKind of
    aokManifest:
      Result := 'manifest';
    aokIndexPage:
      Result := 'index';
    aokIsland:
      Result := 'island';
  end;
end;

constructor TArgoRemoteArtifactTransport.Create(const AClient: TArgoRemoteClient;
  const AManifestRevision: String; const AManifestSize: Int64;
  const AManifestDigest: String; const AOwnsClient: Boolean);
begin
  inherited Create;
  if AClient = nil then
  begin
    raise EArgumentNilException.Create('Argo remote client is missing');
  end;
  FClient := AClient;
  FOwnsClient := AOwnsClient;
  if (AManifestRevision = '') or (AManifestSize < 0) or
      (Length(AManifestDigest) <> 64) then
  begin
    raise EArgumentException.Create('Argo remote manifest trust anchor is invalid');
  end;
  FManifestRevision := AManifestRevision;
  FManifestSize := AManifestSize;
  FManifestDigest := LowerCase(AManifestDigest);
  FMetrics := Default(TArgoRemoteMetrics);
end;

destructor TArgoRemoteArtifactTransport.Destroy;
begin
  if FOwnsClient then
  begin
    FClient.Free;
  end;
  inherited Destroy;
end;

function TArgoRemoteArtifactTransport.ReadObjectRange(const ARevisionID,
  AObjectID: String; const AKind: TArgoObjectKind; const AOffset: Int64;
  const ACount: Integer; const AExpectedSize: Int64;
  const AExpectedDigest: String; out ABytes: TBytes; out ATotalSize: Int64;
  out AError: String): TReadStatus;
var
  LRemote: TArgoRemoteResult;
  LCount: Integer;
  LExpectedSize: Int64;
  LExpectedDigest: String;
begin
  ABytes := nil;
  ATotalSize := 0;
  AError := '';
  LExpectedSize := AExpectedSize;
  LExpectedDigest := AExpectedDigest;
  if AKind = aokManifest then
  begin
    if ARevisionID <> FManifestRevision then
    begin
      AError := 'remote manifest trust anchor has a different revision';
      Exit(rsIncompatible);
    end;
    LExpectedSize := FManifestSize;
    LExpectedDigest := FManifestDigest;
  end;
  if (AOffset < 0) or (LExpectedSize < 0) or (AOffset > LExpectedSize) then
  begin
    AError := 'invalid remote artifact range';
    Exit(rsDamaged);
  end;
  if ACount = -1 then
  begin
    if LExpectedSize - AOffset > High(Integer) then
    begin
      AError := 'remote artifact range exceeds the Integer limit';
      Exit(rsDamaged);
    end;
    LCount := Integer(LExpectedSize - AOffset);
  end
  else
  begin
    LCount := ACount;
  end;
  if (LCount < 0) or (LCount > LExpectedSize - AOffset) then
  begin
    AError := 'invalid remote artifact range';
    Exit(rsDamaged);
  end;
  LRemote := FClient.FetchObject(ARevisionID, AObjectID, ObjectKindName(AKind),
    LExpectedSize, LExpectedDigest);
  Inc(FMetrics.Attempts, LRemote.Metrics.Attempts);
  Inc(FMetrics.NetworkBytes, LRemote.Metrics.NetworkBytes);
  Inc(FMetrics.ElapsedMilliseconds, LRemote.Metrics.ElapsedMilliseconds);
  ATotalSize := LExpectedSize;
  AError := LRemote.Error;
  case LRemote.Status of
    arsAvailable:
      begin
        SetLength(ABytes, LCount);
        if LCount > 0 then
        begin
          Move(LRemote.Bytes[Integer(AOffset)], ABytes[0], LCount);
        end;
        Result := rsReady;
      end;
    arsNotFound:
      Result := rsMissing;
    arsWrongRevision, arsProtocolError:
      Result := rsIncompatible;
    arsDamaged:
      Result := rsDamaged;
  else
    Result := rsUnavailable;
  end;
end;

function TArgoRemoteArtifactTransport.Metrics: TArgoRemoteMetrics;
begin
  Result := FMetrics;
end;

end.
