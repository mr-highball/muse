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
  Classes,
  SysUtils,
  httpdefs,
  fphttpserver;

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

  IArgoPeerSource = interface
    ['{E1757D49-D9D1-4AE4-8D88-E3F181D451F9}']
    function ReadAuthorizedObject(const ARevisionID, AObjectID,
      AKind: String; out ABytes: TBytes; out ADigest, AError: String): Boolean;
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
  public
    constructor Create(const ABaseURL, ABearerToken: String);
    function FetchObject(const ARevisionID, AObjectID, AKind: String;
      const AExpectedSize: Int64; const AExpectedDigest: String;
      const ACancellation: IArgoCancellation = nil): TArgoRemoteResult;
    property ConnectTimeout: Integer read FConnectTimeout write FConnectTimeout;
    property IOTimeout: Integer read FIOTimeout write FIOTimeout;
    property MaximumAttempts: Integer read FMaximumAttempts write FMaximumAttempts;
    property MaximumObjectBytes: Integer read FMaximumObjectBytes write FMaximumObjectBytes;
    property TransportAssurance: TArgoTransportAssurance
      read FTransportAssurance write FTransportAssurance;
  end;

  TArgoPeerHandler = class
  private
    FBearerToken: String;
    FSource: IArgoPeerSource;
    FMaximumObjectBytes: Integer;
    FDelayMilliseconds: Integer;
    function Authorized(const AAuthorization: String): Boolean;
    procedure SetError(const AResponse: TResponse; const ACode: Integer;
      const AMessage: String);
  public
    constructor Create(const ABearerToken: String; const ASource: IArgoPeerSource);
    procedure HandleRequest(Sender: TObject; var ARequest: TFPHTTPConnectionRequest;
      var AResponse: TFPHTTPConnectionResponse);
    property DelayMilliseconds: Integer read FDelayMilliseconds write FDelayMilliseconds;
    property MaximumObjectBytes: Integer read FMaximumObjectBytes write FMaximumObjectBytes;
  end;

function ArgoSha256(const ABytes: TBytes): String;
function ArgoRemoteStatusText(const AStatus: TArgoRemoteStatus): String;

implementation

uses
  fphttpclient,
  opensslsockets,
  argo.hash;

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
  public
    Limit: Integer;
    function Write(const ABuffer; ACount: Integer): Integer; override;
  end;

function TBoundedResponse.Write(const ABuffer; ACount: Integer): Integer;
begin
  if (ACount < 0) or (ACount > Limit - Position) then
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

function IsSafeIdentifier(const AValue: String): Boolean;
var
  LIndex: Integer;
begin
  if (AValue = '') or (Length(AValue) > 128) then
  begin
    Exit(False);
  end;
  for LIndex := 1 to Length(AValue) do
  begin
    if not (AValue[LIndex] in ['a'..'z', 'A'..'Z', '0'..'9', '-', '_', '.']) then
    begin
      Exit(False);
    end;
  end;
  Result := True;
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
  LAttemptStart: QWord;
begin
  Result := Default(TArgoRemoteResult);
  Result.Status := arsUnavailable;
  LStart := GetTickCount64;
  ValidateConfiguration;
  if not IsSafeIdentifier(ARevisionID) or not IsSafeIdentifier(AObjectID) or
      not IsSafeIdentifier(AKind) then
  begin
    raise EArgumentException.Create('Argo remote identifier is invalid');
  end;
  if (AExpectedSize < 0) or (AExpectedSize > FMaximumObjectBytes) then
  begin
    raise EArgumentException.Create('Argo remote expected size is invalid');
  end;
  if Length(AExpectedDigest) <> 64 then
  begin
    raise EArgumentException.Create('Argo remote expected SHA-256 is invalid');
  end;

  for LAttempt := 1 to FMaximumAttempts do
  begin
    Result.Metrics.Attempts := LAttempt;
    if Assigned(ACancellation) and ACancellation.IsCancelled then
    begin
      Result.Status := arsCancelled;
      Result.Error := 'request cancelled';
      Break;
    end;
    LClient := TFPHTTPClient.Create(nil);
    LStream := TBoundedResponse.Create;
    LStream.Limit := FMaximumObjectBytes;
    LAttemptStart := GetTickCount64;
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
          [200, 401, 403, 404, 409, 413, 503]);
        Inc(Result.Metrics.NetworkBytes, LStream.Size);
        case LClient.ResponseStatusCode of
          401, 403:
            Result.Status := arsUnauthorized;
          404:
            Result.Status := arsNotFound;
          409:
            Result.Status := arsWrongRevision;
          413:
            Result.Status := arsProtocolError;
          503:
            begin
              Result.Status := arsUnavailable;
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
                    ArgoHeaderKind) <> AKind) or
                  (LSize <> AExpectedSize) or (LStream.Size <> AExpectedSize) or
                  (LStream.Size > FMaximumObjectBytes) then
              begin
                Result.Status := arsProtocolError;
                Result.Error := 'response metadata does not match trusted manifest';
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
          Result.Status := arsProtocolError;
          Result.Error := LException.Message;
        end;
        on LException: Exception do
        begin
          if (Pos('timed out', LowerCase(LException.Message)) > 0) or
              (GetTickCount64 - LAttemptStart >= QWord(FIOTimeout)) then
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
      end;
      if (Result.Status in [arsUnauthorized, arsNotFound, arsWrongRevision,
          arsDamaged, arsProtocolError]) or not LRetryable then
      begin
        Break;
      end;
    finally
      LStream.Free;
      LClient.Free;
    end;
  end;
  Result.Metrics.ElapsedMilliseconds := GetTickCount64 - LStart;
end;

function TArgoPeerHandler.Authorized(const AAuthorization: String): Boolean;
var
  LExpected: String;
  LDifference: Byte;
  LIndex: Integer;
begin
  LExpected := 'Bearer ' + FBearerToken;
  if Length(AAuthorization) <> Length(LExpected) then
  begin
    Exit(False);
  end;
  LDifference := 0;
  for LIndex := 1 to Length(LExpected) do
  begin
    LDifference := LDifference or
      (Ord(AAuthorization[LIndex]) xor Ord(LExpected[LIndex]));
  end;
  Result := LDifference = 0;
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
  if ABearerToken = '' then
  begin
    raise EArgumentException.Create('Argo peer bearer token is empty');
  end;
  if not Assigned(ASource) then
  begin
    raise EArgumentNilException.Create('Argo peer source is missing');
  end;
  FBearerToken := ABearerToken;
  FSource := ASource;
  FMaximumObjectBytes := ArgoRemoteMaximumObjectBytes;
  FDelayMilliseconds := 0;
end;

procedure TArgoPeerHandler.HandleRequest(Sender: TObject;
  var ARequest: TFPHTTPConnectionRequest;
  var AResponse: TFPHTTPConnectionResponse);
var
  LBytes: TBytes;
  LDigest: String;
  LError: String;
  LStream: TMemoryStream;
  LRevision: String;
  LObjectID: String;
  LKind: String;
begin
  AResponse.CacheControl := 'no-store';
  if (ARequest.Method <> 'GET') or (ARequest.PathInfo <> '/v1/artifact') then
  begin
    SetError(AResponse, 404, 'unknown endpoint');
    Exit;
  end;
  if not Authorized(ARequest.Authorization) then
  begin
    SetError(AResponse, 401, 'unauthorized peer');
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
  if not IsSafeIdentifier(LRevision) or not IsSafeIdentifier(LObjectID) or
      not IsSafeIdentifier(LKind) then
  begin
    SetError(AResponse, 400, 'invalid object identity');
    Exit;
  end;
  if FDelayMilliseconds > 0 then
  begin
    Sleep(FDelayMilliseconds);
  end;
  if not FSource.ReadAuthorizedObject(LRevision, LObjectID, LKind,
      LBytes, LDigest, LError) then
  begin
    if LError = 'wrong_revision' then
    begin
      SetError(AResponse, 409, LError);
    end
    else if LError = 'unavailable' then
    begin
      SetError(AResponse, 503, LError);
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
  if LowerCase(LDigest) <> ArgoSha256(LBytes) then
  begin
    SetError(AResponse, 503, 'peer object failed local verification');
    Exit;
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
  AResponse.SetCustomHeader(ArgoHeaderSize, IntToStr(Length(LBytes)));
  AResponse.SetCustomHeader(ArgoHeaderDigest, LowerCase(LDigest));
  AResponse.ContentStream := LStream;
  AResponse.FreeContentStream := True;
end;

end.
