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
  SyncObjs,
  argo.remote,
  argo.store,
  muse.model;

type
  TArgoRemoteArtifactTransport = class(TInterfacedObject, IArgoArtifactTransport,
    IArgoRevisionPinTransport)
  private
    FClient: TArgoRemoteClient;
    FOwnsClient: Boolean;
    FMetrics: TArgoRemoteMetrics;
    FManifestRevision: String;
    FManifestSize: Int64;
    FManifestDigest: String;
    FCancellation: IArgoCancellation;
    FLastRemoteStatus: TArgoRemoteStatus;
    FLastError: String;
    FLock: TCriticalSection;
    function ReadObjectRangeUnlocked(const ARevisionID, AObjectID: String;
      const AKind: TArgoObjectKind; const AOffset: Int64;
      const ACount: Integer; const AExpectedSize: Int64;
      const AExpectedDigest: String; out ABytes: TBytes;
      out ATotalSize: Int64; out AError: String): TReadStatus;
    procedure SetCancellation(const AValue: IArgoCancellation);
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
    function AcquireRevisionPin(const ARevisionID: String;
      out APinToken, AError: String): TReadStatus;
    function ReleaseRevisionPin(const APinToken: String;
      out AError: String): Boolean;
    function LastRemoteStatus: TArgoRemoteStatus;
    function LastError: String;
    property Cancellation: IArgoCancellation read FCancellation
      write SetCancellation;
  end;

implementation

uses
  argo.identifiers;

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
    aokCloudPack:
      Result := 'cloud';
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
  if not IsArgoIdentifier(AManifestRevision) or (AManifestSize < 0) or
      not IsDigest(LowerCase(AManifestDigest)) then
  begin
    raise EArgumentException.Create('Argo remote manifest trust anchor is invalid');
  end;
  FLock := TCriticalSection.Create;
  FManifestRevision := AManifestRevision;
  FManifestSize := AManifestSize;
  FManifestDigest := LowerCase(AManifestDigest);
  FMetrics := Default(TArgoRemoteMetrics);
  FLastRemoteStatus := arsUnavailable;
  FLastError := '';
end;

destructor TArgoRemoteArtifactTransport.Destroy;
begin
  if FOwnsClient then
  begin
    FClient.Free;
  end;
  FLock.Free;
  inherited Destroy;
end;

function TArgoRemoteArtifactTransport.ReadObjectRange(const ARevisionID,
  AObjectID: String; const AKind: TArgoObjectKind; const AOffset: Int64;
  const ACount: Integer; const AExpectedSize: Int64;
  const AExpectedDigest: String; out ABytes: TBytes; out ATotalSize: Int64;
  out AError: String): TReadStatus;
begin
  FLock.Acquire;
  try
    Result := ReadObjectRangeUnlocked(ARevisionID, AObjectID, AKind,
      AOffset, ACount, AExpectedSize, AExpectedDigest, ABytes,
      ATotalSize, AError);
  finally
    FLock.Release;
  end;
end;

function TArgoRemoteArtifactTransport.ReadObjectRangeUnlocked(
  const ARevisionID, AObjectID: String; const AKind: TArgoObjectKind;
  const AOffset: Int64; const ACount: Integer; const AExpectedSize: Int64;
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
  if ARevisionID <> FManifestRevision then
  begin
    AError := 'remote trust anchor has a different revision';
    FLastError := AError;
    FLastRemoteStatus := arsWrongRevision;
    Exit(rsIncompatible);
  end;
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
  try
    LRemote := FClient.FetchObject(ARevisionID, AObjectID,
      ObjectKindName(AKind), LExpectedSize, LExpectedDigest, FCancellation);
  except
    on LException: Exception do
    begin
      AError := LException.Message;
      FLastError := AError;
      FLastRemoteStatus := arsProtocolError;
      Exit(rsIncompatible);
    end;
  end;
  Inc(FMetrics.Attempts, LRemote.Metrics.Attempts);
  Inc(FMetrics.NetworkBytes, LRemote.Metrics.NetworkBytes);
  Inc(FMetrics.ElapsedMilliseconds, LRemote.Metrics.ElapsedMilliseconds);
  ATotalSize := LExpectedSize;
  AError := LRemote.Error;
  FLastRemoteStatus := LRemote.Status;
  FLastError := LRemote.Error;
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

function TArgoRemoteArtifactTransport.AcquireRevisionPin(
  const ARevisionID: String; out APinToken, AError: String): TReadStatus;
begin
  FLock.Acquire;
  try
    APinToken := '';
    if ARevisionID <> FManifestRevision then
    begin
      AError := 'remote trust anchor has a different revision';
      FLastRemoteStatus := arsWrongRevision;
      FLastError := AError;
      Exit(rsIncompatible);
    end;
    try
      FLastRemoteStatus := FClient.AcquireRevisionPin(ARevisionID,
        APinToken, AError);
    except
      on LException: Exception do
      begin
        AError := LException.Message;
        FLastRemoteStatus := arsProtocolError;
      end;
    end;
    FLastError := AError;
    case FLastRemoteStatus of
      arsAvailable:
        Result := rsReady;
      arsNotFound:
        Result := rsMissing;
      arsDamaged:
        Result := rsDamaged;
      arsWrongRevision, arsProtocolError:
        Result := rsIncompatible;
    else
      Result := rsUnavailable;
    end;
  finally
    FLock.Release;
  end;
end;

function TArgoRemoteArtifactTransport.ReleaseRevisionPin(
  const APinToken: String; out AError: String): Boolean;
begin
  FLock.Acquire;
  try
    try
      FLastRemoteStatus := FClient.ReleaseRevisionPin(APinToken, AError);
    except
      on LException: Exception do
      begin
        AError := LException.Message;
        FLastRemoteStatus := arsProtocolError;
      end;
    end;
    FLastError := AError;
    Result := FLastRemoteStatus = arsAvailable;
  finally
    FLock.Release;
  end;
end;

procedure TArgoRemoteArtifactTransport.SetCancellation(
  const AValue: IArgoCancellation);
begin
  FLock.Acquire;
  try
    FCancellation := AValue;
  finally
    FLock.Release;
  end;
end;

function TArgoRemoteArtifactTransport.Metrics: TArgoRemoteMetrics;
begin
  FLock.Acquire;
  try
    Result := FMetrics;
  finally
    FLock.Release;
  end;
end;

function TArgoRemoteArtifactTransport.LastRemoteStatus: TArgoRemoteStatus;
begin
  FLock.Acquire;
  try
    Result := FLastRemoteStatus;
  finally
    FLock.Release;
  end;
end;

function TArgoRemoteArtifactTransport.LastError: String;
begin
  FLock.Acquire;
  try
    Result := FLastError;
  finally
    FLock.Release;
  end;
end;

end.
