(*
Copyright (c) 2026 mr-highball
SPDX-License-Identifier: LicenseRef-Muse-NC-1.0
Muse - noncommercial research and use with attribution.
Commercial use requires written permission. See LICENSE and NOTICE.md.
*)
unit argo.remote;

{$mode delphi}
{$H+}

interface

uses
  SysUtils;

const
  ArgoRemoteProtocolVersion = 1;
  ArgoRemoteMaximumObjectBytes = 64 * 1024 * 1024;
  ArgoRemoteMaximumAttempts = 4;

  ArgoHeaderProtocol = 'X-Argo-Protocol';
  ArgoHeaderRevision = 'X-Argo-Revision';
  ArgoHeaderObject = 'X-Argo-Object';
  ArgoHeaderKind = 'X-Argo-Kind';
  ArgoHeaderSize = 'X-Argo-Size';
  ArgoHeaderDigest = 'X-Argo-SHA256';
  ArgoHeaderPin = 'X-Argo-Pin';
  ArgoHeaderOperation = 'X-Argo-Operation';

type
  TArgoRemoteStatus = (arsAvailable, arsCancelled, arsUnauthorized,
    arsNotFound, arsWrongRevision, arsDamaged, arsTimeout, arsUnavailable,
    arsProtocolError);

  TArgoRemoteMetrics = record
    Attempts: Integer;
    NetworkBytes: Int64;
    ElapsedMilliseconds: QWord;
  end;

  TArgoTransportAssurance = (ataUnset, ataTestLoopback, ataMutualTLSTunnel);

  TArgoRemoteResult = record
    Status: TArgoRemoteStatus;
    Bytes: TBytes;
    Error: String;
    Metrics: TArgoRemoteMetrics;
  end;

  IArgoCancellation = interface
    ['{8EA0BA9E-96CA-4A18-B3F2-E2052865DA80}']
    function IsCancelled: Boolean;
  end;

  TArgoRemoteClient = class
  private
    FBaseURL: String;
    FBearerToken: String;
    FConnectTimeout: Integer;
    FIOTimeout: Integer;
    FMaximumAttempts: Integer;
    FMaximumObjectBytes: Integer;
    FTransportAssurance: TArgoTransportAssurance;
    procedure ValidateConfiguration;
    function ManagementRequest(const AMethod, APath, AHeader, AValue,
      ASecondHeader, ASecondValue: String;
      const AAllowAmbiguousRetry: Boolean;
      out AResponseHeader, AOperationHeader, AError: String;
      out ATimedOut: Boolean): Integer;
  public
    constructor Create(const ABaseURL, ABearerToken: String);
    function FetchObject(const ARevisionID, AObjectID, AKind: String;
      const AExpectedSize: Int64; const AExpectedDigest: String;
      const ACancellation: IArgoCancellation = nil): TArgoRemoteResult;
    function AcquireRevisionPin(const ARevisionID: String;
      out APinToken, AError: String): TArgoRemoteStatus; overload;
    function AcquireRevisionPin(const ARevisionID, AOperationID: String;
      out APinToken, AError: String): TArgoRemoteStatus; overload;
    function ReleaseRevisionPin(const APinToken: String;
      out AError: String): TArgoRemoteStatus;
    function ReloadPeer(out AError: String): TArgoRemoteStatus;
    property ConnectTimeout: Integer read FConnectTimeout write FConnectTimeout;
    property IOTimeout: Integer read FIOTimeout write FIOTimeout;
    property MaximumAttempts: Integer read FMaximumAttempts write FMaximumAttempts;
    property MaximumObjectBytes: Integer read FMaximumObjectBytes write FMaximumObjectBytes;
    property TransportAssurance: TArgoTransportAssurance
      read FTransportAssurance write FTransportAssurance;
  end;

function ArgoSha256(const ABytes: TBytes): String;
function ArgoRemoteStatusText(const AStatus: TArgoRemoteStatus): String;

implementation

uses
  Classes,
  fphttpclient,
  ssockets,
  {$IFDEF MSWINDOWS}
  WinSock2,
  {$ELSE}
  BaseUnix,
  {$ENDIF}
  argo.hash,
  argo.identifiers;

type
  EArgoReadTimeout = class(EInOutError);

  TArgoSocketHandler = class(TSocketHandler)
  public
    function Recv(const ABuffer; ACount: Integer): Integer; override;
  end;

  TArgoHttpClient = class(TFPHTTPClient)
  protected
    function GetSocketHandler(const AUseSSL: Boolean): TSocketHandler; override;
  end;

function TArgoSocketHandler.Recv(const ABuffer; ACount: Integer): Integer;
begin
  { fphttpclient turns any negative receive into the same HTTP exception.
    Preserve the OS reason before that conversion loses it. }
  Result := inherited Recv(ABuffer, ACount);
  if (Result < 0) and (Socket.IOTimeout > 0) then
  begin
    {$IFDEF MSWINDOWS}
    if LastError = WSAETIMEDOUT then
    {$ELSE}
    if (LastError = ESysEAGAIN) or (LastError = ESysETIMEDOUT) then
    {$ENDIF}
    begin
      raise EArgoReadTimeout.Create('Argo socket read timed out');
    end;
  end;
end;

function TArgoHttpClient.GetSocketHandler(const AUseSSL: Boolean): TSocketHandler;
begin
  if AUseSSL then
  begin
    Exit(inherited GetSocketHandler(AUseSSL));
  end;
  Result := TArgoSocketHandler.Create;
end;

function ArgoSha256(const ABytes: TBytes): String;
begin
  Result := argo.hash.ArgoSha256(ABytes);
end;

function ArgoRemoteStatusText(const AStatus: TArgoRemoteStatus): String;
begin
  Result := 'unknown';
  case AStatus of
    arsAvailable:
      Result := 'available';
    arsCancelled:
      Result := 'cancelled';
    arsUnauthorized:
      Result := 'unauthorized';
    arsNotFound:
      Result := 'not_found';
    arsWrongRevision:
      Result := 'wrong_revision';
    arsDamaged:
      Result := 'damaged';
    arsTimeout:
      Result := 'timeout';
    arsUnavailable:
      Result := 'unavailable';
    arsProtocolError:
      Result := 'protocol_error';
  end;
end;

type
  TBoundedResponse = class(TMemoryStream)
  private
    FLimit: Integer;
  public
    function Write(const ABuffer; ACount: Integer): Integer; override;
    property Limit: Integer read FLimit write FLimit;
  end;

function TBoundedResponse.Write(const ABuffer; ACount: Integer): Integer;
begin
  if (ACount < 0) or (ACount > FLimit - Position) then
  begin
    raise EWriteError.Create('Remote response exceeded the allowed object size');
  end;
  Result := inherited Write(ABuffer, ACount);
end;

function IsLoopbackURL(const AURL: String): Boolean;
var
  LPort: Integer;
  LPortText: String;
  LHost: String;
begin
  LHost := Copy(AURL, 1, LastDelimiter(':', AURL));
  LPortText := Copy(AURL, Length(LHost) + 1, MaxInt);
  Result := ((LHost = 'http://127.0.0.1:') or (LHost = 'http://localhost:')) and
    TryStrToInt(LPortText, LPort) and (LPort >= 1) and (LPort <= 65535) and
    (LPortText = IntToStr(LPort));
end;

function IsDigestHex(const AValue: String): Boolean;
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

function IsObjectKind(const AValue: String): Boolean;
begin
  Result := (AValue = 'manifest') or (AValue = 'index') or
    (AValue = 'island') or (AValue = 'cloud');
end;

constructor TArgoRemoteClient.Create(const ABaseURL, ABearerToken: String);
begin
  inherited Create;
  FBaseURL := ABaseURL;
  while (Length(FBaseURL) > 0) and (FBaseURL[Length(FBaseURL)] = '/') do
  begin
    Delete(FBaseURL, Length(FBaseURL), 1);
  end;
  FBearerToken := ABearerToken;
  FConnectTimeout := 3000;
  FIOTimeout := 5000;
  FMaximumAttempts := 2;
  FMaximumObjectBytes := ArgoRemoteMaximumObjectBytes;
  FTransportAssurance := ataUnset;
end;

procedure TArgoRemoteClient.ValidateConfiguration;
begin
  if (FBearerToken = '') or (Pos(#13, FBearerToken) > 0) or (Pos(#10, FBearerToken) > 0) then
  begin
    raise EArgumentException.Create('Argo remote bearer token is invalid');
  end;
  if (FConnectTimeout < 1) or (FIOTimeout < 1) then
  begin
    raise EArgumentException.Create('Argo remote timeouts must be positive');
  end;
  if (FMaximumAttempts < 1) or (FMaximumAttempts > ArgoRemoteMaximumAttempts) then
  begin
    raise EArgumentException.CreateFmt('Argo remote attempts must be between 1 and %d',
      [ArgoRemoteMaximumAttempts]);
  end;
  if (FMaximumObjectBytes < 1) or
      (FMaximumObjectBytes > ArgoRemoteMaximumObjectBytes) then
  begin
    raise EArgumentException.Create('Argo remote object limit is invalid');
  end;
  { This client delegates peer authentication and TLS to the configured tunnel. }
  if not IsLoopbackURL(FBaseURL) then
  begin
    raise EArgumentException.Create('Argo remote endpoint must be a loopback TLS tunnel');
  end;
  if FTransportAssurance = ataUnset then
  begin
    raise EArgumentException.Create('Argo remote transport assurance is not declared');
  end;
end;

function NewOperationID: String;
var
  LGuid: TGuid;
begin
  CreateGUID(LGuid);
  Result := LowerCase(StringReplace(StringReplace(
    GUIDToString(LGuid), '{', '', [rfReplaceAll]), '}', '', [rfReplaceAll]));
  Result := 'op_' + StringReplace(Result, '-', '_', [rfReplaceAll]);
end;

function TArgoRemoteClient.ManagementRequest(const AMethod, APath, AHeader,
  AValue, ASecondHeader, ASecondValue: String;
  const AAllowAmbiguousRetry: Boolean;
  out AResponseHeader, AOperationHeader, AError: String;
  out ATimedOut: Boolean): Integer;
var
  LAttempt: Integer;
  LClient: TFPHTTPClient;
  LResponse: TBoundedResponse;
begin
  Result := 0;
  AResponseHeader := '';
  AOperationHeader := '';
  AError := '';
  ATimedOut := False;
  ValidateConfiguration;
  for LAttempt := 1 to FMaximumAttempts do
  begin
    Result := 0;
    AResponseHeader := '';
    AOperationHeader := '';
    AError := '';
    ATimedOut := False;
    LClient := TArgoHttpClient.Create(nil);
    LResponse := TBoundedResponse.Create;
    LResponse.Limit := 4096;
    try
      LClient.ConnectTimeout := FConnectTimeout;
      LClient.IOTimeout := FIOTimeout;
      LClient.AllowRedirect := False;
      LClient.AddHeader('Authorization', 'Bearer ' + FBearerToken);
      LClient.AddHeader(ArgoHeaderProtocol,
        IntToStr(ArgoRemoteProtocolVersion));
      if AHeader <> '' then
      begin
        LClient.AddHeader(AHeader, AValue);
      end;
      if ASecondHeader <> '' then
      begin
        LClient.AddHeader(ASecondHeader, ASecondValue);
      end;
      try
        LClient.HTTPMethod(AMethod, FBaseURL + APath, LResponse,
          [201, 204, 400, 401, 403, 404, 409, 422, 501, 503]);
        Result := LClient.ResponseStatusCode;
        AResponseHeader := TFPHTTPClient.GetHeader(LClient.ResponseHeaders,
          ArgoHeaderPin);
        AOperationHeader := TFPHTTPClient.GetHeader(LClient.ResponseHeaders,
          ArgoHeaderOperation);
        if not (Result in [201, 204]) then
        begin
          AError := Format('peer request failed with HTTP %d', [Result]);
        end;
      except
        on LException: EArgoReadTimeout do
        begin
          ATimedOut := True;
          AError := LException.Message;
        end;
        on LException: ESocketError do
        begin
          if LException.Code in [seConnectTimeOut, seIOTimeOut] then
          begin
            ATimedOut := True;
          end;
          AError := LException.Message;
        end;
        on LException: Exception do
        begin
          AError := LException.Message;
        end;
      end;
    finally
      LResponse.Free;
      LClient.Free;
    end;
    if (Result <> 503) and ((Result <> 0) or (not AAllowAmbiguousRetry)) then
    begin
      Break;
    end;
  end;
end;

function StatusForManagementCode(const ACode: Integer;
  const ATimedOut: Boolean): TArgoRemoteStatus;
begin
  if (ACode = 0) and ATimedOut then
  begin
    Exit(arsTimeout);
  end;
  case ACode of
    201, 204:
      Result := arsAvailable;
    400:
      Result := arsProtocolError;
    401, 403:
      Result := arsUnauthorized;
    404:
      Result := arsNotFound;
    409:
      Result := arsWrongRevision;
    422:
      Result := arsDamaged;
  else
    Result := arsUnavailable;
  end;
end;

function TArgoRemoteClient.AcquireRevisionPin(const ARevisionID: String;
  out APinToken, AError: String): TArgoRemoteStatus;
begin
  Result := AcquireRevisionPin(ARevisionID, NewOperationID, APinToken, AError);
end;

function TArgoRemoteClient.AcquireRevisionPin(const ARevisionID,
  AOperationID: String; out APinToken, AError: String): TArgoRemoteStatus;
var
  LCode: Integer;
  LEchoedOp: String;
  LSecondHeader: String;
  LTimedOut: Boolean;
begin
  if not IsArgoIdentifier(ARevisionID) then
  begin
    raise EArgumentException.Create('Argo revision identifier is invalid');
  end;
  if (AOperationID <> '') and (not IsArgoIdentifier(AOperationID)) then
  begin
    raise EArgumentException.Create('Argo pin operation identifier is invalid');
  end;
  if AOperationID <> '' then
  begin
    LSecondHeader := ArgoHeaderOperation;
  end
  else
  begin
    LSecondHeader := '';
  end;
  LCode := ManagementRequest('POST', '/v1/pin', ArgoHeaderRevision,
    ARevisionID, LSecondHeader, AOperationID, AOperationID <> '',
    APinToken, LEchoedOp, AError, LTimedOut);
  Result := StatusForManagementCode(LCode, LTimedOut);
  if Result = arsAvailable then
  begin
    if not IsArgoIdentifier(APinToken) then
    begin
      Result := arsProtocolError;
      AError := 'peer returned an invalid revision pin';
      APinToken := '';
    end
    else if (AOperationID <> '') and (LEchoedOp <> AOperationID) then
    begin
      Result := arsProtocolError;
      AError := 'peer did not confirm idempotent pin operation';
      APinToken := '';
    end;
  end;
end;

function TArgoRemoteClient.ReleaseRevisionPin(const APinToken: String;
  out AError: String): TArgoRemoteStatus;
var
  LCode: Integer;
  LIgnored: String;
  LIgnoredOp: String;
  LTimedOut: Boolean;
begin
  if not IsArgoIdentifier(APinToken) then
  begin
    raise EArgumentException.Create('Argo revision pin is invalid');
  end;
  LCode := ManagementRequest('DELETE', '/v1/pin', ArgoHeaderPin,
    APinToken, '', '', True, LIgnored, LIgnoredOp, AError, LTimedOut);
  Result := StatusForManagementCode(LCode, LTimedOut);
end;

function TArgoRemoteClient.ReloadPeer(out AError: String): TArgoRemoteStatus;
var
  LCode: Integer;
  LIgnored: String;
  LIgnoredOp: String;
  LTimedOut: Boolean;
begin
  LCode := ManagementRequest('POST', '/v1/reload', '', '', '', '', True,
    LIgnored, LIgnoredOp, AError, LTimedOut);
  Result := StatusForManagementCode(LCode, LTimedOut);
end;

function MemoryStreamBytes(const AStream: TMemoryStream): TBytes;
begin
  Result := nil;
  if AStream.Size > High(Integer) then
  begin
    raise ERangeError.Create('Argo remote response exceeds the Integer range');
  end;
  SetLength(Result, Integer(AStream.Size));
  if Length(Result) > 0 then
  begin
    Move(AStream.Memory^, Result[0], Length(Result));
  end;
end;

function TArgoRemoteClient.FetchObject(const ARevisionID, AObjectID,
  AKind: String; const AExpectedSize: Int64; const AExpectedDigest: String;
  const ACancellation: IArgoCancellation): TArgoRemoteResult;
var
  LAttempt: Integer;
  LClient: TFPHTTPClient;
  LStream: TBoundedResponse;
  LStart: QWord;
  LSize: Int64;
  LDigest: String;
  LProtocol: String;
  LRetryable: Boolean;
begin
  Result := Default(TArgoRemoteResult);
  Result.Status := arsUnavailable;
  LStart := GetTickCount64;
  ValidateConfiguration;
  if not IsArgoIdentifier(ARevisionID) or not IsArgoIdentifier(AObjectID) or
      not IsObjectKind(AKind) then
  begin
    raise EArgumentException.Create('Argo remote identifier is invalid');
  end;
  if (AExpectedSize < 0) or (AExpectedSize > FMaximumObjectBytes) then
  begin
    raise EArgumentException.Create('Argo remote expected size is invalid');
  end;
  if not IsDigestHex(LowerCase(AExpectedDigest)) then
  begin
    raise EArgumentException.Create('Argo remote expected SHA-256 is invalid');
  end;

  for LAttempt := 1 to FMaximumAttempts do
  begin
    Result.Metrics.Attempts := LAttempt;
    Result.Bytes := nil;
    Result.Error := '';
    if Assigned(ACancellation) and ACancellation.IsCancelled then
    begin
      Result.Status := arsCancelled;
      Result.Error := 'request cancelled';
      Break;
    end;
    LClient := TArgoHttpClient.Create(nil);
    LStream := TBoundedResponse.Create;
    LStream.Limit := Integer(AExpectedSize);
    if LStream.Limit < 4096 then
    begin
      LStream.Limit := 4096;
    end;
    try
      LClient.ConnectTimeout := FConnectTimeout;
      LClient.IOTimeout := FIOTimeout;
      LClient.AllowRedirect := False;
      LClient.AddHeader('Authorization', 'Bearer ' + FBearerToken);
      LClient.AddHeader(ArgoHeaderProtocol, IntToStr(ArgoRemoteProtocolVersion));
      LClient.AddHeader(ArgoHeaderRevision, ARevisionID);
      LClient.AddHeader(ArgoHeaderObject, AObjectID);
      LClient.AddHeader(ArgoHeaderKind, AKind);
      LRetryable := False;
      try
        LClient.HTTPMethod('GET', FBaseURL + '/v1/artifact', LStream,
          [200, 400, 401, 403, 404, 409, 413, 503]);
        case LClient.ResponseStatusCode of
          400:
            begin
              Result.Status := arsProtocolError;
              Result.Error := 'peer rejected the request protocol';
            end;
          401, 403:
            begin
              Result.Status := arsUnauthorized;
              Result.Error := 'peer rejected authorization';
            end;
          404:
            begin
              Result.Status := arsNotFound;
              Result.Error := 'peer does not serve the requested object';
            end;
          409:
            begin
              Result.Status := arsWrongRevision;
              Result.Error := 'peer rejected the pinned revision';
            end;
          413:
            begin
              Result.Status := arsDamaged;
              Result.Error := 'peer object exceeds its configured bound';
            end;
          503:
            begin
              Result.Status := arsUnavailable;
              Result.Error := 'peer cannot currently read the requested object';
              LRetryable := True;
            end;
          200:
            begin
              LProtocol := TFPHTTPClient.GetHeader(LClient.ResponseHeaders,
                ArgoHeaderProtocol);
              LSize := StrToInt64Def(TFPHTTPClient.GetHeader(LClient.ResponseHeaders,
                ArgoHeaderSize), -1);
              LDigest := LowerCase(TFPHTTPClient.GetHeader(LClient.ResponseHeaders,
                ArgoHeaderDigest));
              if (LProtocol <> IntToStr(ArgoRemoteProtocolVersion)) or
                  (TFPHTTPClient.GetHeader(LClient.ResponseHeaders,
                    ArgoHeaderRevision) <> ARevisionID) or
                  (TFPHTTPClient.GetHeader(LClient.ResponseHeaders,
                    ArgoHeaderObject) <> AObjectID) or
                  (TFPHTTPClient.GetHeader(LClient.ResponseHeaders,
                    ArgoHeaderKind) <> AKind) then
              begin
                Result.Status := arsProtocolError;
                Result.Error := 'response identity does not match the request';
              end
              else if (LSize <> AExpectedSize) or
                  (LStream.Size <> AExpectedSize) then
              begin
                Result.Status := arsDamaged;
                Result.Error := 'response length does not match the trusted manifest';
              end
              else
              begin
                Result.Bytes := MemoryStreamBytes(LStream);
                if (LDigest <> LowerCase(AExpectedDigest)) or
                    (ArgoSha256(Result.Bytes) <> LowerCase(AExpectedDigest)) then
                begin
                  Result.Status := arsDamaged;
                  Result.Error := 'response digest does not match trusted manifest';
                  Result.Bytes := nil;
                end
                else
                begin
                  Result.Status := arsAvailable;
                  Result.Error := '';
                  Break;
                end;
              end;
            end;
        end;
      except
        on LException: EWriteError do
        begin
          Result.Status := arsDamaged;
          Result.Error := LException.Message;
        end;
        on LException: EArgoReadTimeout do
        begin
          Result.Status := arsTimeout;
          Result.Error := LException.Message;
          LRetryable := True;
        end;
        on LException: ESocketError do
        begin
          if LException.Code in [seConnectTimeOut, seIOTimeOut] then
          begin
            Result.Status := arsTimeout;
          end
          else
          begin
            Result.Status := arsUnavailable;
          end;
          Result.Error := LException.Message;
          LRetryable := True;
        end;
        on LException: Exception do
        begin
          Result.Status := arsUnavailable;
          Result.Error := LException.Message;
          LRetryable := True;
        end;
      end;
      if (Result.Status in [arsUnauthorized, arsNotFound, arsWrongRevision,
          arsDamaged, arsProtocolError]) or not LRetryable then
      begin
        Break;
      end;
    finally
      Inc(Result.Metrics.NetworkBytes, LStream.Size);
      LStream.Free;
      LClient.Free;
    end;
  end;
  Result.Metrics.ElapsedMilliseconds := GetTickCount64 - LStart;
end;

end.
