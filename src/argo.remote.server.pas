(*
Copyright (c) 2026 mr-highball
SPDX-License-Identifier: LicenseRef-Muse-NC-1.0
Muse - noncommercial research and use with attribution.
Commercial use requires written permission. See LICENSE and NOTICE.md.
*)
unit argo.remote.server;

{$mode delphi}
{$H+}

interface

uses
  Classes,
  SysUtils,
  httpdefs,
  fphttpserver,
  muse.model;

type
  TArgoPeerFault = (apfNone, apfBadRequest, apfTruncated, apfCorruptBody);

  TArgoReloadStatus = (arlsReloaded, arlsPinnedConflict,
    arlsInvalidAllowlist, arlsUnavailable);

  IArgoPeerSource = interface
    ['{E1757D49-D9D1-4AE4-8D88-E3F181D451F9}']
    function ReadAuthorizedObject(const ARevisionID, AObjectID,
      AKind: String; out ABytes: TBytes; out ADigest, AError: String): Boolean;
  end;

  IArgoPeerReloadable = interface
    ['{77F09A30-4544-4781-9F23-F09B78340E92}']
    function Reload(out AError: String): Boolean;
  end;

  IArgoPeerReloadStatus = interface
    ['{C3E7A1D4-5B21-4F8C-9E3A-1A7D8C5B4E20}']
    function ReloadWithStatus(out AError: String): TArgoReloadStatus;
  end;

  IArgoPeerRevisionPins = interface
    ['{8596B3C8-1F62-4E49-8D4B-F0D5307D719F}']
    function AcquireRevisionPin(const ARevisionID: String;
      out APinToken, AError: String): TReadStatus;
    function ReleaseRevisionPin(const APinToken: String;
      out AError: String): Boolean;
  end;

  IArgoPeerIdempotentPins = interface
    ['{B9F1B2C3-9E44-4A72-A6B0-6D2C9F8A41E3}']
    function AcquireRevisionPinForOperation(const ARevisionID,
      AOwnerDigest, AOperationID: String;
      out APinToken, AError: String): TReadStatus;
  end;

  TArgoPeerHandler = class
  private
    FBearerDigest: String;
    FSource: IArgoPeerSource;
    FMaximumObjectBytes: Integer;
    FDelayMilliseconds: Integer;
    FFault: TArgoPeerFault;
    FAuditPath: String;
    FAuditLock: TRTLCriticalSection;
    FSignalLock: TRTLCriticalSection;
    FRequestSignalPath: String;
    function Authorized(const AAuthorization: String): Boolean;
    procedure Audit(const ARequest: TFPHTTPConnectionRequest;
      const AAuthorizationPresent: Boolean);
    procedure SignalRequest;
    procedure SetError(const AResponse: TResponse; const ACode: Integer;
      const AMessage: String);
    procedure HandleArtifact(const ARequest: TFPHTTPConnectionRequest;
      const AResponse: TFPHTTPConnectionResponse);
    procedure HandleReload(const AResponse: TFPHTTPConnectionResponse);
    procedure HandleAcquirePin(const ARequest: TFPHTTPConnectionRequest;
      const AResponse: TFPHTTPConnectionResponse);
    procedure HandleReleasePin(const ARequest: TFPHTTPConnectionRequest;
      const AResponse: TFPHTTPConnectionResponse);
  public
    constructor Create(const ABearerToken: String; const ASource: IArgoPeerSource);
    destructor Destroy; override;
    procedure HandleRequest(ASender: TObject; var ARequest: TFPHTTPConnectionRequest;
      var AResponse: TFPHTTPConnectionResponse);
    property DelayMilliseconds: Integer read FDelayMilliseconds write FDelayMilliseconds;
    property MaximumObjectBytes: Integer read FMaximumObjectBytes write FMaximumObjectBytes;
    property Fault: TArgoPeerFault read FFault write FFault;
    property AuditPath: String read FAuditPath write FAuditPath;
    property RequestSignalPath: String read FRequestSignalPath write FRequestSignalPath;
  end;

function ParseArgoPeerFault(const AValue: String; out AFault: TArgoPeerFault): Boolean;

implementation

uses
  argo.hash,
  argo.identifiers,
  argo.remote,
  muse.lifecycle.lock;

function BytesOf(const AValue: String): TBytes;
var
  LIndex: Integer;
begin
  Result := nil;
  SetLength(Result, Length(AValue));
  for LIndex := 1 to Length(AValue) do
  begin
    Result[LIndex - 1] := Byte(Ord(AValue[LIndex]) and $FF);
  end;
end;

function TokenDigest(const AToken: String): String;
begin
  Result := argo.hash.ArgoSha256(BytesOf(AToken));
end;

function SameDigest(const ALeft, ARight: String): Boolean;
var
  LDifference: Byte;
  LIndex: Integer;
begin
  LDifference := Byte(Length(ALeft) xor Length(ARight));
  for LIndex := 1 to 64 do
  begin
    if (LIndex <= Length(ALeft)) and (LIndex <= Length(ARight)) then
    begin
      LDifference := LDifference or
        Byte(Ord(ALeft[LIndex]) xor Ord(ARight[LIndex]));
    end
    else
    begin
      LDifference := LDifference or 1;
    end;
  end;
  Result := LDifference = 0;
end;

function IsObjectKind(const AValue: String): Boolean;
begin
  Result := (AValue = 'manifest') or (AValue = 'index') or
    (AValue = 'island') or (AValue = 'cloud');
end;

function ParseArgoPeerFault(const AValue: String;
  out AFault: TArgoPeerFault): Boolean;
begin
  Result := True;
  if (AValue = '') or (AValue = 'none') then
  begin
    AFault := apfNone;
  end
  else if AValue = 'bad-request' then
  begin
    AFault := apfBadRequest;
  end
  else if AValue = 'truncated' then
  begin
    AFault := apfTruncated;
  end
  else if AValue = 'corrupt-body' then
  begin
    AFault := apfCorruptBody;
  end
  else
  begin
    AFault := apfNone;
    Result := False;
  end;
end;

function TArgoPeerHandler.Authorized(const AAuthorization: String): Boolean;
var
  LActual: String;
begin
  LActual := TokenDigest(AAuthorization);
  Result := SameDigest(LActual, FBearerDigest);
end;

function SafeAuditField(const AValue: String): String;
begin
  Result := StringReplace(AValue, '|', '_', [rfReplaceAll]);
  Result := StringReplace(Result, #13, '_', [rfReplaceAll]);
  Result := StringReplace(Result, #10, '_', [rfReplaceAll]);
end;

procedure TArgoPeerHandler.Audit(const ARequest: TFPHTTPConnectionRequest;
  const AAuthorizationPresent: Boolean);
var
  LLine: String;
  LStream: TFileStream;
  LIndex: Integer;
  LName: String;
  LExtra: Boolean;
begin
  if FAuditPath = '' then
  begin
    Exit;
  end;
  { Record only the presence of unexpected data, never its contents. }
  LExtra := (ARequest.ContentLength > 0) or (ARequest.QueryString <> '');
  for LIndex := 0 to ARequest.CustomHeaders.Count - 1 do
  begin
    LName := ARequest.CustomHeaders.Names[LIndex];
    if not (SameText(LName, ArgoHeaderProtocol) or SameText(LName, ArgoHeaderRevision)
      or SameText(LName, ArgoHeaderObject) or SameText(LName, ArgoHeaderKind)
      or SameText(LName, ArgoHeaderPin) or SameText(LName, ArgoHeaderOperation)) then
    begin
      LExtra := True;
    end;
  end;
  LLine := SafeAuditField(ARequest.Method) + '|' +
    SafeAuditField(ARequest.PathInfo) + '|' +
    SafeAuditField(ARequest.GetCustomHeader(ArgoHeaderProtocol)) + '|' +
    SafeAuditField(ARequest.GetCustomHeader(ArgoHeaderRevision)) + '|' +
    SafeAuditField(ARequest.GetCustomHeader(ArgoHeaderObject)) + '|' +
    SafeAuditField(ARequest.GetCustomHeader(ArgoHeaderKind)) + '|authorization=' +
    BoolToStr(AAuthorizationPresent, True) + '|extra=' + IntToStr(Ord(LExtra)) + LineEnding;
  EnterCriticalSection(FAuditLock);
  try
    if FileExists(NativePath(FAuditPath)) then
    begin
      LStream := TFileStream.Create(NativePath(FAuditPath),
        fmOpenReadWrite or fmShareDenyWrite);
    end
    else
    begin
      LStream := TFileStream.Create(NativePath(FAuditPath), fmCreate);
    end;
    try
      LStream.Position := LStream.Size;
      LStream.WriteBuffer(LLine[1], Length(LLine));
    finally
      LStream.Free;
    end;
  finally
    LeaveCriticalSection(FAuditLock);
  end;
end;

procedure TArgoPeerHandler.SignalRequest;
var
  LStream: TFileStream;
  LValue: RawByteString;
begin
  if FRequestSignalPath = '' then
  begin
    Exit;
  end;
  EnterCriticalSection(FSignalLock);
  try
    try
      LValue := 'started' + #10;
      LStream := TFileStream.Create(NativePath(FRequestSignalPath), fmCreate);
      try
        LStream.WriteBuffer(LValue[1], Length(LValue));
      finally
        LStream.Free;
      end;
    except
      on Exception do
      begin
        { A test/diagnostic signal must never fail the artifact request. }
      end;
    end;
  finally
    LeaveCriticalSection(FSignalLock);
  end;
end;

procedure TArgoPeerHandler.SetError(const AResponse: TResponse;
  const ACode: Integer; const AMessage: String);
begin
  AResponse.Code := ACode;
  AResponse.ContentType := 'text/plain; charset=utf-8';
  AResponse.Content := AMessage;
  AResponse.CacheControl := 'no-store';
end;

constructor TArgoPeerHandler.Create(const ABearerToken: String;
  const ASource: IArgoPeerSource);
begin
  inherited Create;
  if (Length(ABearerToken) < 16) or (Pos(#13, ABearerToken) > 0) or
      (Pos(#10, ABearerToken) > 0) then
  begin
    raise EArgumentException.Create('Argo peer bearer token is invalid');
  end;
  if not Assigned(ASource) then
  begin
    raise EArgumentNilException.Create('Argo peer source is missing');
  end;
  FBearerDigest := TokenDigest('Bearer ' + ABearerToken);
  InitCriticalSection(FAuditLock);
  InitCriticalSection(FSignalLock);
  FSource := ASource;
  FMaximumObjectBytes := ArgoRemoteMaximumObjectBytes;
  FDelayMilliseconds := 0;
  FFault := apfNone;
end;

destructor TArgoPeerHandler.Destroy;
begin
  DoneCriticalSection(FAuditLock);
  DoneCriticalSection(FSignalLock);
  inherited Destroy;
end;

procedure TArgoPeerHandler.HandleArtifact(
  const ARequest: TFPHTTPConnectionRequest;
  const AResponse: TFPHTTPConnectionResponse);
var
  LBytes: TBytes;
  LDigest: String;
  LError: String;
  LStream: TMemoryStream;
  LRevision: String;
  LObjectID: String;
  LKind: String;
begin
  if FFault = apfBadRequest then
  begin
    SetError(AResponse, 400, 'injected protocol rejection');
    Exit;
  end;
  if ARequest.GetCustomHeader(ArgoHeaderProtocol) <>
      IntToStr(ArgoRemoteProtocolVersion) then
  begin
    SetError(AResponse, 400, 'unsupported protocol');
    Exit;
  end;
  LRevision := ARequest.GetCustomHeader(ArgoHeaderRevision);
  LObjectID := ARequest.GetCustomHeader(ArgoHeaderObject);
  LKind := ARequest.GetCustomHeader(ArgoHeaderKind);
  if not IsArgoIdentifier(LRevision) or not IsArgoIdentifier(LObjectID) or
      not IsObjectKind(LKind) then
  begin
    SetError(AResponse, 400, 'invalid object identity');
    Exit;
  end;
  SignalRequest;
  if FDelayMilliseconds > 0 then
  begin
    Sleep(FDelayMilliseconds);
  end;
  if not FSource.ReadAuthorizedObject(LRevision, LObjectID, LKind,
      LBytes, LDigest, LError) then
  begin
    if LError = 'unavailable' then
    begin
      SetError(AResponse, 503, 'object is temporarily unavailable');
    end
    else
    begin
      SetError(AResponse, 404, 'object unavailable');
    end;
    Exit;
  end;
  if Length(LBytes) > FMaximumObjectBytes then
  begin
    SetError(AResponse, 413, 'object exceeds peer limit');
    Exit;
  end;
  if LowerCase(LDigest) <> argo.hash.ArgoSha256(LBytes) then
  begin
    SetError(AResponse, 503, 'peer object failed local verification');
    Exit;
  end;
  if (FFault = apfCorruptBody) and (Length(LBytes) > 0) then
  begin
    LBytes[0] := LBytes[0] xor $FF;
  end;
  if (FFault = apfTruncated) and (Length(LBytes) > 0) then
  begin
    SetLength(LBytes, Length(LBytes) - 1);
  end;
  LStream := TMemoryStream.Create;
  if Length(LBytes) > 0 then
  begin
    LStream.WriteBuffer(LBytes[0], Length(LBytes));
  end;
  LStream.Position := 0;
  AResponse.Code := 200;
  AResponse.ContentType := 'application/octet-stream';
  AResponse.SetCustomHeader(ArgoHeaderProtocol, IntToStr(ArgoRemoteProtocolVersion));
  AResponse.SetCustomHeader(ArgoHeaderRevision, LRevision);
  AResponse.SetCustomHeader(ArgoHeaderObject, LObjectID);
  AResponse.SetCustomHeader(ArgoHeaderKind, LKind);
  if FFault = apfTruncated then
  begin
    AResponse.SetCustomHeader(ArgoHeaderSize, IntToStr(Length(LBytes) + 1));
  end
  else
  begin
    AResponse.SetCustomHeader(ArgoHeaderSize, IntToStr(Length(LBytes)));
  end;
  AResponse.SetCustomHeader(ArgoHeaderDigest, LowerCase(LDigest));
  AResponse.ContentStream := LStream;
  AResponse.FreeContentStream := True;
end;

procedure TArgoPeerHandler.HandleReload(const AResponse: TFPHTTPConnectionResponse);
var
  LError: String;
  LReloadStatus: IArgoPeerReloadStatus;
  LReloadable: IArgoPeerReloadable;
  LStatus: TArgoReloadStatus;
begin
  if Supports(FSource, IArgoPeerReloadStatus, LReloadStatus) then
  begin
    LStatus := LReloadStatus.ReloadWithStatus(LError);
    case LStatus of
      arlsReloaded:
        AResponse.Code := 204;
      arlsPinnedConflict:
        SetError(AResponse, 409, LError);
      arlsInvalidAllowlist:
        SetError(AResponse, 422, LError);
    else
      SetError(AResponse, 503, LError);
    end;
    Exit;
  end;
  if not Supports(FSource, IArgoPeerReloadable, LReloadable) then
  begin
    SetError(AResponse, 501, 'peer source does not support reload');
    Exit;
  end;
  if not LReloadable.Reload(LError) then
  begin
    SetError(AResponse, 503, LError);
    Exit;
  end;
  AResponse.Code := 204;
end;

procedure TArgoPeerHandler.HandleAcquirePin(
  const ARequest: TFPHTTPConnectionRequest;
  const AResponse: TFPHTTPConnectionResponse);
var
  LError: String;
  LIdempotent: IArgoPeerIdempotentPins;
  LOperation: String;
  LPins: IArgoPeerRevisionPins;
  LRevision: String;
  LStatus: TReadStatus;
  LToken: String;
begin
  if not Supports(FSource, IArgoPeerRevisionPins, LPins) then
  begin
    SetError(AResponse, 501, 'peer source does not support revision pins');
    Exit;
  end;
  LRevision := ARequest.GetCustomHeader(ArgoHeaderRevision);
  if not IsArgoIdentifier(LRevision) then
  begin
    SetError(AResponse, 400, 'invalid revision identity');
    Exit;
  end;
  LOperation := ARequest.GetCustomHeader(ArgoHeaderOperation);
  if LOperation <> '' then
  begin
    if not IsArgoIdentifier(LOperation) then
    begin
      SetError(AResponse, 400, 'invalid operation identity');
      Exit;
    end;
    if not Supports(FSource, IArgoPeerIdempotentPins, LIdempotent) then
    begin
      SetError(AResponse, 501, 'peer source does not support idempotent pins');
      Exit;
    end;
    LStatus := LIdempotent.AcquireRevisionPinForOperation(LRevision,
      FBearerDigest, LOperation, LToken, LError);
  end
  else
  begin
    LStatus := LPins.AcquireRevisionPin(LRevision, LToken, LError);
  end;
  case LStatus of
    rsReady:
      begin
        AResponse.Code := 201;
        AResponse.SetCustomHeader(ArgoHeaderPin, LToken);
        if LOperation <> '' then
        begin
          AResponse.SetCustomHeader(ArgoHeaderOperation, LOperation);
        end;
        AResponse.ContentType := 'text/plain; charset=utf-8';
        AResponse.Content := 'pinned';
      end;
    rsMissing:
      SetError(AResponse, 404, LError);
    rsDamaged:
      SetError(AResponse, 422, LError);
    rsIncompatible:
      SetError(AResponse, 409, LError);
  else
    SetError(AResponse, 503, LError);
  end;
end;

procedure TArgoPeerHandler.HandleReleasePin(
  const ARequest: TFPHTTPConnectionRequest;
  const AResponse: TFPHTTPConnectionResponse);
var
  LError: String;
  LPins: IArgoPeerRevisionPins;
  LToken: String;
begin
  if not Supports(FSource, IArgoPeerRevisionPins, LPins) then
  begin
    SetError(AResponse, 501, 'peer source does not support revision pins');
    Exit;
  end;
  LToken := ARequest.GetCustomHeader(ArgoHeaderPin);
  if not IsArgoIdentifier(LToken) then
  begin
    SetError(AResponse, 400, 'invalid pin identity');
    Exit;
  end;
  if not LPins.ReleaseRevisionPin(LToken, LError) then
  begin
    SetError(AResponse, 503, LError);
    Exit;
  end;
  AResponse.Code := 204;
end;

procedure TArgoPeerHandler.HandleRequest(ASender: TObject;
  var ARequest: TFPHTTPConnectionRequest;
  var AResponse: TFPHTTPConnectionResponse);
begin
  AResponse.CacheControl := 'no-store';
  if not Authorized(ARequest.Authorization) then
  begin
    SetError(AResponse, 401, 'unauthorized peer');
    Exit;
  end;
  try
    Audit(ARequest, True);
  except
    on Exception do
    begin
      { Audit I/O failure must not disclose data or become an HTTP 500. }
    end;
  end;
  if ARequest.GetCustomHeader(ArgoHeaderProtocol) <>
      IntToStr(ArgoRemoteProtocolVersion) then
  begin
    SetError(AResponse, 400, 'unsupported protocol');
    Exit;
  end;
  if (ARequest.Method = 'GET') and
      (ARequest.PathInfo = '/v1/artifact') then
  begin
    HandleArtifact(ARequest, AResponse);
  end
  else if (ARequest.Method = 'POST') and
      (ARequest.PathInfo = '/v1/reload') then
  begin
    HandleReload(AResponse);
  end
  else if (ARequest.Method = 'POST') and
      (ARequest.PathInfo = '/v1/pin') then
  begin
    HandleAcquirePin(ARequest, AResponse);
  end
  else if (ARequest.Method = 'DELETE') and
      (ARequest.PathInfo = '/v1/pin') then
  begin
    HandleReleasePin(ARequest, AResponse);
  end
  else
  begin
    SetError(AResponse, 404, 'unknown endpoint');
  end;
end;

end.
