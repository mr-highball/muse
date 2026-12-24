(*
Copyright (c) 2026 mr-highball
SPDX-License-Identifier: LicenseRef-Muse-NC-1.0
Muse - noncommercial research and use with attribution.
Commercial use requires written permission. See LICENSE and NOTICE.md.
*)
unit muse.service.http;

{$mode delphi}
{$H+}

interface

uses
  Classes,
  SysUtils,
  SyncObjs,
  httpdefs,
  fphttpserver,
  argo.store,
  muse.context,
  muse.generation,
  muse.lookup,
  muse.model,
  muse.service,
  muse.service.store;

const
  MuseServiceProtocolVersion = 1;
  MuseServiceHeaderProtocol = 'X-Muse-Protocol';
  MuseServiceMaxBodyBytes = 32 * 1024 * 1024;

type
  TMuseServiceHttpHandler = class
  private
    FLock: TCriticalSection;
    FMaxBodyBytes: Integer;
    FOwnsService: Boolean;
    FService: TMuseService;
    function ExtractBearerToken(const AAuthorization: String): String;
    procedure SendJson(const AResponse: TFPHTTPConnectionResponse;
      const AHttpCode: Integer; const AJsonText: String);
    procedure SendError(const AResponse: TFPHTTPConnectionResponse;
      const AStatus: TServiceStatus; const AMessage: String);
    function ParseBodyObject(const ARequest: TFPHTTPConnectionRequest;
      const AResponse: TFPHTTPConnectionResponse;
      out ABody: TObject): Boolean;
    procedure HandleHealth(const AResponse: TFPHTTPConnectionResponse);
    procedure HandleBootstrapAdmin(const ARequest: TFPHTTPConnectionRequest;
      const AResponse: TFPHTTPConnectionResponse);
    procedure HandleSignIn(const ARequest: TFPHTTPConnectionRequest;
      const AResponse: TFPHTTPConnectionResponse);
    procedure HandleSignOut(const ARequest: TFPHTTPConnectionRequest;
      const AResponse: TFPHTTPConnectionResponse);
    procedure HandleMe(const ARequest: TFPHTTPConnectionRequest;
      const AResponse: TFPHTTPConnectionResponse);
    procedure HandleCreateAccount(const ARequest: TFPHTTPConnectionRequest;
      const AResponse: TFPHTTPConnectionResponse);
    procedure HandleListAccounts(const ARequest: TFPHTTPConnectionRequest;
      const AResponse: TFPHTTPConnectionResponse);
    procedure HandleResetPassword(const ARequest: TFPHTTPConnectionRequest;
      const AResponse: TFPHTTPConnectionResponse);
    procedure HandleSetAccountRole(const ARequest: TFPHTTPConnectionRequest;
      const AResponse: TFPHTTPConnectionResponse);
    procedure HandleSetAccountEnabled(
      const ARequest: TFPHTTPConnectionRequest;
      const AResponse: TFPHTTPConnectionResponse);
    procedure HandleRegisterModel(const ARequest: TFPHTTPConnectionRequest;
      const AResponse: TFPHTTPConnectionResponse);
    procedure HandleListModels(const ARequest: TFPHTTPConnectionRequest;
      const AResponse: TFPHTTPConnectionResponse);
    procedure HandleCreateBranch(const ARequest: TFPHTTPConnectionRequest;
      const AResponse: TFPHTTPConnectionResponse);
    procedure HandleListBranches(const ARequest: TFPHTTPConnectionRequest;
      const AResponse: TFPHTTPConnectionResponse);
    procedure HandleGetBranch(const ARequest: TFPHTTPConnectionRequest;
      const AResponse: TFPHTTPConnectionResponse);
    procedure HandleListBranchTurns(const ARequest: TFPHTTPConnectionRequest;
      const AResponse: TFPHTTPConnectionResponse);
    procedure HandleGetTurn(const ARequest: TFPHTTPConnectionRequest;
      const AResponse: TFPHTTPConnectionResponse);
    procedure HandleGenerate(const ARequest: TFPHTTPConnectionRequest;
      const AResponse: TFPHTTPConnectionResponse);
    procedure HandleImportCheckpoint(
      const ARequest: TFPHTTPConnectionRequest;
      const AResponse: TFPHTTPConnectionResponse);
    procedure HandleExportCheckpoint(
      const ARequest: TFPHTTPConnectionRequest;
      const AResponse: TFPHTTPConnectionResponse);
    procedure HandleRecoverOrphanPin(
      const ARequest: TFPHTTPConnectionRequest;
      const AResponse: TFPHTTPConnectionResponse);
  public
    constructor Create(const AService: TMuseService;
      const AOwnsService: Boolean = False);
    destructor Destroy; override;
    procedure HandleRequest(ASender: TObject;
      var ARequest: TFPHTTPConnectionRequest;
      var AResponse: TFPHTTPConnectionResponse);
    property MaxBodyBytes: Integer read FMaxBodyBytes write FMaxBodyBytes;
    property Service: TMuseService read FService;
  end;

  TMuseServiceHttpServer = class
  private
    FActive: Boolean;
    FHandler: TMuseServiceHttpHandler;
    FPort: Word;
    FServer: TFPHTTPServer;
    FThread: TThread;
    function GetBaseURL: String;
    function GetService: TMuseService;
  public
    constructor Create(const AService: TMuseService; const APort: Word;
      const AOwnsService: Boolean = False);
    destructor Destroy; override;
    function Start(out AError: String;
      const ATimeoutMs: Integer = 5000): Boolean;
    procedure Stop;
    property Active: Boolean read FActive;
    property BaseURL: String read GetBaseURL;
    property Handler: TMuseServiceHttpHandler read FHandler;
    property Port: Word read FPort;
    property Service: TMuseService read GetService;
  end;

  TMuseServiceHttpClient = class
  private
    FBaseURL: String;
    FConnectTimeout: Integer;
    FIOTimeout: Integer;
    FMaxResponseBytes: Integer;
    procedure ValidateConfiguration;
    function JsonRequest(const AMethod, APath, AToken, ABodyJson: String;
      out AHttpCode: Integer; out AStatus: TServiceStatus;
      out ARootObj: TObject; out AError: String): Boolean;
  public
    constructor Create(const ABaseURL: String);
    function Health(out AProtocol: Integer; out AError: String): Boolean;
    function RawJsonRequest(const AMethod, APath, AToken, ABodyJson: String;
      out AHttpCode: Integer; out AResponseBody, AError: String): Boolean;
    function BootstrapAdmin(const AUsername, APassword: String;
      out AAccount: TServiceAccountInfo; out AError: String): TServiceStatus;
    function SignIn(const AUsername, APassword: String; out AToken: String;
      out AAccount: TServiceAccountInfo; out AError: String): TServiceStatus;
    function SignOut(const AToken: String;
      out AError: String): TServiceStatus;
    function CurrentAccount(const AToken: String;
      out AAccount: TServiceAccountInfo; out AError: String): TServiceStatus;
    function CreateAccount(const AAdminToken, AUsername, APassword: String;
      const ARole: TServiceRole; out AAccount: TServiceAccountInfo;
      out AError: String): TServiceStatus;
    function ResetPassword(const AAdminToken, ATargetUsername,
      ANewPassword: String; out AError: String): TServiceStatus;
    function SetAccountRole(const AAdminToken, ATargetUsername: String;
      const ANewRole: TServiceRole; out AError: String): TServiceStatus;
    function SetAccountEnabled(const AAdminToken, ATargetUsername: String;
      const AEnabled: Boolean; out AError: String): TServiceStatus;
    function ListAccounts(const AAdminToken: String;
      out AAccounts: TServiceAccountInfos;
      out AError: String): TServiceStatus;
    function RegisterModel(const AAdminToken, AModelId, AManagerRoot,
      AArgoRoot: String; out AError: String): TServiceStatus;
    function ListModels(const AToken: String; out AModels: TServiceModelInfos;
      out AError: String): TServiceStatus;
    function CreateBranch(const AToken, AModelId, ARevisionId: String;
      out ABranch: TServiceBranchInfo; out AError: String): TServiceStatus;
    function ListBranches(const AToken: String;
      out ABranches: TServiceBranchInfos; out AError: String): TServiceStatus;
    function GetBranch(const AToken, ABranchId: String;
      out ABranch: TServiceBranchInfo; out AError: String): TServiceStatus;
    function GetTurn(const AToken, ATurnId: String;
      out ATurn: TServiceTurnInfo; out AError: String): TServiceStatus;
    function ListBranchTurns(const AToken, ABranchId: String;
      out ATurns: TServiceTurnInfos; out AError: String): TServiceStatus;
    function ImportCheckpoint(const AToken, AModelId, ABranchId: String;
      const ASnapshotBytes: TBytes; out ATurn: TServiceTurnInfo;
      out AError: String): TServiceStatus;
    function ExportCheckpoint(const AToken, ATurnId: String;
      out ASnapshotBytes: TBytes; out AVersion: Integer;
      out AReference, AError: String): TServiceStatus;
    function ExportCheckpointByRef(const AToken, AGraphRef: String;
      out ASnapshotBytes: TBytes; out AVersion: Integer;
      out AReference, AError: String): TServiceStatus;
    function GenerateTurn(const AToken: String;
      const ARequest: TServiceGenerateRequest;
      out AResponse: TServiceGenerateResponse): TServiceStatus;
    function RecoverOrphanPin(const AAdminToken, AModelId, APinToken,
      AReason: String; out AOutcome: TArgoRecoveryOutcome;
      out AError: String): TServiceStatus;
    property BaseURL: String read FBaseURL;
    property ConnectTimeout: Integer read FConnectTimeout
      write FConnectTimeout;
    property IOTimeout: Integer read FIOTimeout write FIOTimeout;
    property MaxResponseBytes: Integer read FMaxResponseBytes
      write FMaxResponseBytes;
  end;

function ServiceHttpCodeForStatus(const AStatus: TServiceStatus): Integer;
function TryParseServiceStatus(const AName: String;
  out AStatus: TServiceStatus): Boolean;
function ServiceRoleName(const ARole: TServiceRole): String;
function TryParseServiceRole(const AName: String;
  out ARole: TServiceRole): Boolean;
function ArgoRecoveryOutcomeName(const AOutcome: TArgoRecoveryOutcome): String;
function TryParseArgoRecoveryOutcome(const AName: String;
  out AOutcome: TArgoRecoveryOutcome): Boolean;
function EncodeWireBase64(const ABytes: TBytes): String;
function DecodeWireBase64(const AText: String; out ABytes: TBytes): Boolean;
function RawToBytes(const AValue: RawByteString): TBytes;
function BytesToRaw(const ABytes: TBytes): RawByteString;

implementation

uses
  Math,
  fphttpclient,
  fpjson,
  jsonparser,
  ssockets,
  {$IFDEF MSWINDOWS}
  WinSock2,
  {$ELSE}
  BaseUnix,
  {$ENDIF}
  muse.service.crypto;

type
  TDoubleBits = packed record
    case Boolean of
      False: (Value: Double);
      True: (Bits: QWord);
  end;

  EMuseReadTimeout = class(EInOutError);

  TMuseSocketHandler = class(TSocketHandler)
  public
    function Recv(const ABuffer; ACount: Integer): Integer; override;
  end;

  TMuseHttpClient = class(TFPHTTPClient)
  protected
    function GetSocketHandler(const AUseSSL: Boolean): TSocketHandler; override;
  end;

  TBoundedResponseStream = class(TMemoryStream)
  private
    FLimit: Integer;
  public
    function Write(const ABuffer; ACount: Integer): Integer; override;
    property Limit: Integer read FLimit write FLimit;
  end;

  TMuseServerThread = class(TThread)
  private
    FServer: TFPHTTPServer;
    FStartError: String;
  protected
    procedure Execute; override;
  public
    constructor Create(const AServer: TFPHTTPServer);
    property StartError: String read FStartError;
  end;

function TMuseSocketHandler.Recv(const ABuffer; ACount: Integer): Integer;
begin
  Result := inherited Recv(ABuffer, ACount);
  if (Result < 0) and (Socket.IOTimeout > 0) then
  begin
    {$IFDEF MSWINDOWS}
    if LastError = WSAETIMEDOUT then
    {$ELSE}
    if (LastError = ESysEAGAIN) or (LastError = ESysETIMEDOUT) then
    {$ENDIF}
    begin
      raise EMuseReadTimeout.Create('Muse service socket read timed out');
    end;
  end;
end;

function TMuseHttpClient.GetSocketHandler(
  const AUseSSL: Boolean): TSocketHandler;
begin
  if AUseSSL then
  begin
    Exit(inherited GetSocketHandler(AUseSSL));
  end;
  Result := TMuseSocketHandler.Create;
end;

function TBoundedResponseStream.Write(const ABuffer;
  ACount: Integer): Integer;
begin
  if (ACount < 0) or (ACount > FLimit - Position) then
  begin
    raise EWriteError.Create('Service response exceeded configured limit');
  end;
  Result := inherited Write(ABuffer, ACount);
end;

constructor TMuseServerThread.Create(const AServer: TFPHTTPServer);
begin
  inherited Create(False);
  FreeOnTerminate := False;
  FServer := AServer;
  FStartError := '';
end;

procedure TMuseServerThread.Execute;
begin
  try
    FServer.Active := True;
  except
    on LException: Exception do
    begin
      FStartError := LException.Message;
    end;
  end;
end;

function RawToBytes(const AValue: RawByteString): TBytes;
begin
  Result := nil;
  SetLength(Result, Length(AValue));
  if Length(AValue) > 0 then
  begin
    Move(AValue[1], Result[0], Length(AValue));
  end;
end;

function BytesToRaw(const ABytes: TBytes): RawByteString;
begin
  Result := '';
  SetLength(Result, Length(ABytes));
  if Length(ABytes) > 0 then
  begin
    Move(ABytes[0], Result[1], Length(ABytes));
  end;
end;

function EncodeWireBase64(const ABytes: TBytes): String;
var
  LRem: Integer;
begin
  Result := Base64EncodeNoPad(ABytes);
  LRem := Length(Result) mod 4;
  if LRem = 2 then
  begin
    Result := Result + '==';
  end
  else if LRem = 3 then
  begin
    Result := Result + '=';
  end;
end;

function DecodeWireBase64(const AText: String; out ABytes: TBytes): Boolean;
var
  LLen: Integer;
  LPad: Integer;
  LTrimmed: String;
begin
  ABytes := nil;
  LLen := Length(AText);
  if LLen = 0 then
  begin
    Exit(True);
  end;
  LPad := 0;
  if (LLen >= 1) and (AText[LLen] = '=') then
  begin
    Inc(LPad);
    if (LLen >= 2) and (AText[LLen - 1] = '=') then
    begin
      Inc(LPad);
    end;
  end;
  if LPad > 0 then
  begin
    if (LLen mod 4) <> 0 then
    begin
      Exit(False);
    end;
    LTrimmed := Copy(AText, 1, LLen - LPad);
  end
  else
  begin
    LTrimmed := AText;
  end;
  if Pos('=', LTrimmed) > 0 then
  begin
    Exit(False);
  end;
  Result := Base64DecodeNoPad(LTrimmed, ABytes);
end;

function IsLoopbackURL(const AURL: String): Boolean;
var
  LHost: String;
  LPort: Integer;
  LPortText: String;
begin
  LHost := Copy(AURL, 1, LastDelimiter(':', AURL));
  LPortText := Copy(AURL, Length(LHost) + 1, MaxInt);
  Result := ((LHost = 'http://127.0.0.1:') or (LHost = 'http://localhost:')) and
    TryStrToInt(LPortText, LPort) and (LPort >= 1) and (LPort <= 65535) and
    (LPortText = IntToStr(LPort));
end;

function ServiceHttpCodeForStatus(const AStatus: TServiceStatus): Integer;
begin
  case AStatus of
    ssOk:
      Result := 200;
    ssInvalidRequest:
      Result := 400;
    ssUnauthorized:
      Result := 401;
    ssForbidden:
      Result := 403;
    ssNotFound:
      Result := 404;
    ssConflict:
      Result := 409;
    ssIncompatible, ssNoCandidate:
      Result := 422;
    ssUnavailable:
      Result := 503;
  else
    Result := 500;
  end;
end;

function TryParseServiceStatus(const AName: String;
  out AStatus: TServiceStatus): Boolean;
begin
  Result := True;
  if AName = 'ok' then
  begin
    AStatus := ssOk;
  end
  else if AName = 'invalid_request' then
  begin
    AStatus := ssInvalidRequest;
  end
  else if AName = 'unauthorized' then
  begin
    AStatus := ssUnauthorized;
  end
  else if AName = 'forbidden' then
  begin
    AStatus := ssForbidden;
  end
  else if AName = 'not_found' then
  begin
    AStatus := ssNotFound;
  end
  else if AName = 'conflict' then
  begin
    AStatus := ssConflict;
  end
  else if AName = 'unavailable' then
  begin
    AStatus := ssUnavailable;
  end
  else if AName = 'damaged' then
  begin
    AStatus := ssDamaged;
  end
  else if AName = 'incompatible' then
  begin
    AStatus := ssIncompatible;
  end
  else if AName = 'no_candidate' then
  begin
    AStatus := ssNoCandidate;
  end
  else if AName = 'internal_error' then
  begin
    AStatus := ssInternalError;
  end
  else
  begin
    AStatus := ssInternalError;
    Result := False;
  end;
end;

function StatusForHttpCode(const ACode: Integer): TServiceStatus;
begin
  case ACode of
    200:
      Result := ssOk;
    400:
      Result := ssInvalidRequest;
    401:
      Result := ssUnauthorized;
    403:
      Result := ssForbidden;
    404:
      Result := ssNotFound;
    409:
      Result := ssConflict;
    422:
      Result := ssNoCandidate;
    503:
      Result := ssUnavailable;
  else
    Result := ssInternalError;
  end;
end;

function ServiceRoleName(const ARole: TServiceRole): String;
begin
  if ARole = srAdmin then
  begin
    Result := 'admin';
  end
  else
  begin
    Result := 'user';
  end;
end;

function TryParseServiceRole(const AName: String;
  out ARole: TServiceRole): Boolean;
begin
  if AName = 'admin' then
  begin
    ARole := srAdmin;
    Exit(True);
  end;
  if AName = 'user' then
  begin
    ARole := srUser;
    Exit(True);
  end;
  ARole := srUser;
  Result := False;
end;

function ArgoRecoveryOutcomeName(
  const AOutcome: TArgoRecoveryOutcome): String;
begin
  Result := 'failed_before_removal';
  case AOutcome of
    aroFailedBeforeRemoval:
      Result := 'failed_before_removal';
    aroRemovedPendingAudit:
      Result := 'removed_pending_audit';
    aroRecovered:
      Result := 'recovered';
    aroReconciled:
      Result := 'reconciled';
    aroAlreadyRecovered:
      Result := 'already_recovered';
  end;
end;

function TryParseArgoRecoveryOutcome(const AName: String;
  out AOutcome: TArgoRecoveryOutcome): Boolean;
begin
  Result := True;
  if AName = 'failed_before_removal' then
  begin
    AOutcome := aroFailedBeforeRemoval;
  end
  else if AName = 'removed_pending_audit' then
  begin
    AOutcome := aroRemovedPendingAudit;
  end
  else if AName = 'recovered' then
  begin
    AOutcome := aroRecovered;
  end
  else if AName = 'reconciled' then
  begin
    AOutcome := aroReconciled;
  end
  else if AName = 'already_recovered' then
  begin
    AOutcome := aroAlreadyRecovered;
  end
  else
  begin
    AOutcome := aroFailedBeforeRemoval;
    Result := False;
  end;
end;

function ReadStatusName(const AStatus: TReadStatus): String;
begin
  Result := 'unavailable';
  case AStatus of
    rsMissing:
      Result := 'missing';
    rsReady:
      Result := 'ready';
    rsUnavailable:
      Result := 'unavailable';
    rsDamaged:
      Result := 'damaged';
    rsIncompatible:
      Result := 'incompatible';
  end;
end;

function ParseReadStatus(const AName: String): TReadStatus;
begin
  if AName = 'missing' then
  begin
    Result := rsMissing;
  end
  else if AName = 'ready' then
  begin
    Result := rsReady;
  end
  else if AName = 'damaged' then
  begin
    Result := rsDamaged;
  end
  else if AName = 'incompatible' then
  begin
    Result := rsIncompatible;
  end
  else
  begin
    Result := rsUnavailable;
  end;
end;

function GenerationReasonName(const AReason: TGenerationReason): String;
begin
  Result := 'no_evidence';
  case AReason of
    grNoEvidence:
      Result := 'no_evidence';
    grComplete:
      Result := 'complete';
    grBudget:
      Result := 'budget';
    grContradiction:
      Result := 'contradiction';
    grRepeated:
      Result := 'repeated';
    grUnavailable:
      Result := 'unavailable';
    grIncompatible:
      Result := 'incompatible';
  end;
end;

function ParseGenerationReason(const AName: String): TGenerationReason;
begin
  if AName = 'complete' then
  begin
    Result := grComplete;
  end
  else if AName = 'budget' then
  begin
    Result := grBudget;
  end
  else if AName = 'contradiction' then
  begin
    Result := grContradiction;
  end
  else if AName = 'repeated' then
  begin
    Result := grRepeated;
  end
  else if AName = 'unavailable' then
  begin
    Result := grUnavailable;
  end
  else if AName = 'incompatible' then
  begin
    Result := grIncompatible;
  end
  else
  begin
    Result := grNoEvidence;
  end;
end;

function GenerationBudgetName(const ABudget: TGenerationBudget): String;
begin
  Result := 'none';
  case ABudget of
    gbNone:
      Result := 'none';
    gbBytes:
      Result := 'bytes';
    gbRounds:
      Result := 'rounds';
    gbBacktracks:
      Result := 'backtracks';
    gbLookup:
      Result := 'lookup';
    gbExtent:
      Result := 'extent';
  end;
end;

function ParseGenerationBudget(const AName: String): TGenerationBudget;
begin
  if AName = 'bytes' then
  begin
    Result := gbBytes;
  end
  else if AName = 'rounds' then
  begin
    Result := gbRounds;
  end
  else if AName = 'backtracks' then
  begin
    Result := gbBacktracks;
  end
  else if AName = 'lookup' then
  begin
    Result := gbLookup;
  end
  else if AName = 'extent' then
  begin
    Result := gbExtent;
  end
  else
  begin
    Result := gbNone;
  end;
end;

function ContextStatusName(const AStatus: TContextStatus): String;
begin
  Result := 'invalid_request';
  case AStatus of
    csReady:
      Result := 'ready';
    csMissing:
      Result := 'missing';
    csIncompatible:
      Result := 'incompatible';
    csUnavailable:
      Result := 'unavailable';
    csDamaged:
      Result := 'damaged';
    csNoCandidate:
      Result := 'no_candidate';
    csFrameLimit:
      Result := 'frame_limit';
    csTooLarge:
      Result := 'too_large';
    csInvalidSnapshot:
      Result := 'invalid_snapshot';
    csInvalidRequest:
      Result := 'invalid_request';
  end;
end;

function ParseContextStatus(const AName: String): TContextStatus;
begin
  if AName = 'ready' then
  begin
    Result := csReady;
  end
  else if AName = 'missing' then
  begin
    Result := csMissing;
  end
  else if AName = 'incompatible' then
  begin
    Result := csIncompatible;
  end
  else if AName = 'unavailable' then
  begin
    Result := csUnavailable;
  end
  else if AName = 'damaged' then
  begin
    Result := csDamaged;
  end
  else if AName = 'no_candidate' then
  begin
    Result := csNoCandidate;
  end
  else if AName = 'frame_limit' then
  begin
    Result := csFrameLimit;
  end
  else if AName = 'too_large' then
  begin
    Result := csTooLarge;
  end
  else if AName = 'invalid_snapshot' then
  begin
    Result := csInvalidSnapshot;
  end
  else
  begin
    Result := csInvalidRequest;
  end;
end;

function DoubleToBitsHex(const AValue: Double): String;
var
  LPair: TDoubleBits;
begin
  if IsNan(AValue) or IsInfinite(AValue) then
  begin
    LPair.Value := 0.0;
  end
  else
  begin
    LPair.Value := AValue;
  end;
  Result := LowerCase(IntToHex(LPair.Bits, 16));
end;

function TryBitsHexToDouble(const AHex: String; out AValue: Double): Boolean;
var
  LChar: Char;
  LIndex: Integer;
  LNibble: QWord;
  LPair: TDoubleBits;
begin
  AValue := 0.0;
  if Length(AHex) <> 16 then
  begin
    Exit(False);
  end;
  LPair.Bits := 0;
  for LIndex := 1 to 16 do
  begin
    LChar := AHex[LIndex];
    if (LChar >= '0') and (LChar <= '9') then
    begin
      LNibble := QWord(Ord(LChar) - Ord('0'));
    end
    else if (LChar >= 'a') and (LChar <= 'f') then
    begin
      LNibble := QWord(Ord(LChar) - Ord('a') + 10);
    end
    else if (LChar >= 'A') and (LChar <= 'F') then
    begin
      LNibble := QWord(Ord(LChar) - Ord('A') + 10);
    end
    else
    begin
      Exit(False);
    end;
    LPair.Bits := (LPair.Bits shl 4) or LNibble;
  end;
  if IsNan(LPair.Value) or IsInfinite(LPair.Value) then
  begin
    Exit(False);
  end;
  AValue := LPair.Value;
  Result := True;
end;

function SafeFiniteDouble(const AValue: Double): Double;
begin
  if IsNan(AValue) or IsInfinite(AValue) then
  begin
    Result := 0.0;
  end
  else
  begin
    Result := AValue;
  end;
end;

function JsonGetString(const AObj: TJSONObject; const AName: String;
  out AValue: String): Boolean;
var
  LData: TJSONData;
begin
  AValue := '';
  LData := AObj.Find(AName);
  if (LData = nil) or (LData.JSONType <> jtString) then
  begin
    Exit(False);
  end;
  AValue := LData.AsString;
  Result := True;
end;

function JsonOptString(const AObj: TJSONObject; const AName: String;
  const ADefault: String = ''): String;
begin
  if not JsonGetString(AObj, AName, Result) then
  begin
    Result := ADefault;
  end;
end;

function JsonGetInt64(const AObj: TJSONObject; const AName: String;
  out AValue: Int64): Boolean;
var
  LData: TJSONData;
  LNum: TJSONNumber;
begin
  AValue := 0;
  LData := AObj.Find(AName);
  if (LData = nil) or (LData.JSONType <> jtNumber) then
  begin
    Exit(False);
  end;
  LNum := TJSONNumber(LData);
  if not (LNum.NumberType in [ntInteger, ntInt64]) then
  begin
    Exit(False);
  end;
  AValue := LNum.AsInt64;
  Result := True;
end;

function JsonOptInt64(const AObj: TJSONObject; const AName: String;
  const ADefault: Int64 = 0): Int64;
begin
  if not JsonGetInt64(AObj, AName, Result) then
  begin
    Result := ADefault;
  end;
end;

function JsonOptInt(const AObj: TJSONObject; const AName: String;
  const ADefault: Integer = 0): Integer;
var
  LVal: Int64;
begin
  if (not JsonGetInt64(AObj, AName, LVal)) or (LVal < Low(Integer)) or
      (LVal > High(Integer)) then
  begin
    Exit(ADefault);
  end;
  Result := Integer(LVal);
end;

function JsonOptCardinal(const AObj: TJSONObject; const AName: String;
  const ADefault: Cardinal = 0): Cardinal;
var
  LVal: Int64;
begin
  if (not JsonGetInt64(AObj, AName, LVal)) or (LVal < 0) or
      (LVal > Int64(High(Cardinal))) then
  begin
    Exit(ADefault);
  end;
  Result := Cardinal(LVal);
end;

function JsonGetBool(const AObj: TJSONObject; const AName: String;
  out AValue: Boolean): Boolean;
var
  LData: TJSONData;
begin
  AValue := False;
  LData := AObj.Find(AName);
  if (LData = nil) or (LData.JSONType <> jtBoolean) then
  begin
    Exit(False);
  end;
  AValue := LData.AsBoolean;
  Result := True;
end;

function JsonOptBool(const AObj: TJSONObject; const AName: String;
  const ADefault: Boolean = False): Boolean;
begin
  if not JsonGetBool(AObj, AName, Result) then
  begin
    Result := ADefault;
  end;
end;

function JsonOptDouble(const AObj: TJSONObject; const AName,
  ABitsName: String; const ADefault: Double = 0.0): Double;
var
  LBits: String;
  LData: TJSONData;
begin
  if JsonGetString(AObj, ABitsName, LBits) and
      TryBitsHexToDouble(LBits, Result) then
  begin
    Exit;
  end;
  LData := AObj.Find(AName);
  if (LData <> nil) and (LData.JSONType = jtNumber) then
  begin
    Result := SafeFiniteDouble(LData.AsFloat);
    Exit;
  end;
  Result := ADefault;
end;

function JsonOptObject(const AObj: TJSONObject;
  const AName: String): TJSONObject;
var
  LData: TJSONData;
begin
  LData := AObj.Find(AName);
  if (LData <> nil) and (LData.JSONType = jtObject) then
  begin
    Result := TJSONObject(LData);
  end
  else
  begin
    Result := nil;
  end;
end;

function JsonOptArray(const AObj: TJSONObject;
  const AName: String): TJSONArray;
var
  LData: TJSONData;
begin
  LData := AObj.Find(AName);
  if (LData <> nil) and (LData.JSONType = jtArray) then
  begin
    Result := TJSONArray(LData);
  end
  else
  begin
    Result := nil;
  end;
end;

function AccountToJson(const AAccount: TServiceAccountInfo): TJSONObject;
begin
  Result := TJSONObject.Create;
  Result.Add('id', Int64(AAccount.Id));
  Result.Add('username', AAccount.Username);
  Result.Add('role', ServiceRoleName(AAccount.Role));
  Result.Add('enabled', AAccount.Enabled);
  Result.Add('session_epoch', Int64(AAccount.SessionEpoch));
  Result.Add('created_utc', AAccount.CreatedUtc);
end;

function JsonToAccount(const AObj: TJSONObject;
  out AAccount: TServiceAccountInfo): Boolean;
var
  LRole: TServiceRole;
begin
  AAccount := Default(TServiceAccountInfo);
  if AObj = nil then
  begin
    Exit(False);
  end;
  if not TryParseServiceRole(JsonOptString(AObj, 'role', 'user'), LRole) then
  begin
    Exit(False);
  end;
  AAccount.Id := QWord(JsonOptInt64(AObj, 'id', 0));
  AAccount.Username := JsonOptString(AObj, 'username', '');
  AAccount.Role := LRole;
  AAccount.Enabled := JsonOptBool(AObj, 'enabled', False);
  AAccount.SessionEpoch := QWord(JsonOptInt64(AObj, 'session_epoch', 0));
  AAccount.CreatedUtc := JsonOptInt64(AObj, 'created_utc', 0);
  Result := True;
end;

function ModelToJson(const AModel: TServiceModelInfo): TJSONObject;
var
  LIndex: Integer;
  LRevs: TJSONArray;
begin
  Result := TJSONObject.Create;
  Result.Add('model_id', AModel.ModelId);
  Result.Add('default_revision', AModel.DefaultRevision);
  LRevs := TJSONArray.Create;
  for LIndex := 0 to High(AModel.Revisions) do
  begin
    LRevs.Add(AModel.Revisions[LIndex]);
  end;
  Result.Add('revisions', LRevs);
end;

function JsonToModel(const AObj: TJSONObject;
  out AModel: TServiceModelInfo): Boolean;
var
  LIndex: Integer;
  LRevs: TJSONArray;
begin
  AModel := Default(TServiceModelInfo);
  if AObj = nil then
  begin
    Exit(False);
  end;
  AModel.ModelId := JsonOptString(AObj, 'model_id', '');
  AModel.DefaultRevision := JsonOptString(AObj, 'default_revision', '');
  LRevs := JsonOptArray(AObj, 'revisions');
  if LRevs <> nil then
  begin
    SetLength(AModel.Revisions, LRevs.Count);
    for LIndex := 0 to LRevs.Count - 1 do
    begin
      if LRevs.Items[LIndex].JSONType = jtString then
      begin
        AModel.Revisions[LIndex] := LRevs.Strings[LIndex];
      end;
    end;
  end;
  Result := True;
end;

function BranchToJson(const ABranch: TServiceBranchInfo): TJSONObject;
begin
  Result := TJSONObject.Create;
  Result.Add('branch_id', ABranch.BranchId);
  Result.Add('model_id', ABranch.ModelId);
  Result.Add('revision_id', ABranch.RevisionId);
  Result.Add('tip_turn_id', ABranch.TipTurnId);
  Result.Add('created_utc', ABranch.CreatedUtc);
end;

function JsonToBranch(const AObj: TJSONObject;
  out ABranch: TServiceBranchInfo): Boolean;
begin
  ABranch := Default(TServiceBranchInfo);
  if AObj = nil then
  begin
    Exit(False);
  end;
  ABranch.BranchId := JsonOptString(AObj, 'branch_id', '');
  ABranch.ModelId := JsonOptString(AObj, 'model_id', '');
  ABranch.RevisionId := JsonOptString(AObj, 'revision_id', '');
  ABranch.TipTurnId := JsonOptString(AObj, 'tip_turn_id', '');
  ABranch.CreatedUtc := JsonOptInt64(AObj, 'created_utc', 0);
  Result := True;
end;

function OptionsToJson(const AOptions: TGenerationOptions): TJSONObject;
var
  LCloudLookup: TJSONObject;
  LCloudMask: TJSONObject;
  LLookup: TJSONObject;
  LMask: TJSONObject;
begin
  Result := TJSONObject.Create;
  Result.Add('seed', Int64(AOptions.Seed));
  Result.Add('max_rounds', AOptions.MaxRounds);
  Result.Add('max_bytes', AOptions.MaxBytes);
  Result.Add('max_backtracks', AOptions.MaxBacktracks);

  LLookup := TJSONObject.Create;
  LLookup.Add('probes', AOptions.Lookup.Probes);
  LLookup.Add('islands', AOptions.Lookup.Islands);
  LLookup.Add('links', AOptions.Lookup.Links);
  LLookup.Add('depth', AOptions.Lookup.Depth);
  Result.Add('lookup', LLookup);

  LMask := TJSONObject.Create;
  LMask.Add('from_id', Int64(AOptions.Mask.FromId));
  LMask.Add('to_id', Int64(AOptions.Mask.ToId));
  Result.Add('mask', LMask);

  LCloudLookup := TJSONObject.Create;
  LCloudLookup.Add('enabled', AOptions.CloudLookup.Enabled);
  LCloudLookup.Add('probes', AOptions.CloudLookup.Probes);
  LCloudLookup.Add('clouds', AOptions.CloudLookup.Clouds);
  LCloudLookup.Add('transitions', AOptions.CloudLookup.Transitions);
  LCloudLookup.Add('max_active_states',
    AOptions.CloudLookup.MaxActiveStates);
  LCloudLookup.Add('use_spatial_bias', AOptions.CloudLookup.UseSpatialBias);
  LCloudLookup.Add('use_in_collapse', AOptions.CloudLookup.UseInCollapse);
  LCloudLookup.Add('use_scoring', AOptions.CloudLookup.UseScoring);
  Result.Add('cloud_lookup', LCloudLookup);

  LCloudMask := TJSONObject.Create;
  LCloudMask.Add('from_cloud_id', Int64(AOptions.CloudMask.FromCloudId));
  LCloudMask.Add('condition_cloud_id',
    Int64(AOptions.CloudMask.ConditionCloudId));
  LCloudMask.Add('to_cloud_id', Int64(AOptions.CloudMask.ToCloudId));
  Result.Add('cloud_mask', LCloudMask);
end;

function JsonToOptions(const AObj: TJSONObject;
  out AOptions: TGenerationOptions): Boolean;
var
  LCloudLookup: TJSONObject;
  LCloudMask: TJSONObject;
  LLookup: TJSONObject;
  LMask: TJSONObject;
begin
  AOptions := DefaultGenerationOptions;
  if AObj = nil then
  begin
    Exit(False);
  end;
  AOptions.Seed := JsonOptCardinal(AObj, 'seed', AOptions.Seed);
  AOptions.MaxRounds := JsonOptInt(AObj, 'max_rounds', AOptions.MaxRounds);
  AOptions.MaxBytes := JsonOptInt(AObj, 'max_bytes', AOptions.MaxBytes);
  AOptions.MaxBacktracks := JsonOptInt(AObj, 'max_backtracks',
    AOptions.MaxBacktracks);

  LLookup := JsonOptObject(AObj, 'lookup');
  if LLookup <> nil then
  begin
    AOptions.Lookup.Probes := JsonOptInt(LLookup, 'probes',
      AOptions.Lookup.Probes);
    AOptions.Lookup.Islands := JsonOptInt(LLookup, 'islands',
      AOptions.Lookup.Islands);
    AOptions.Lookup.Links := JsonOptInt(LLookup, 'links',
      AOptions.Lookup.Links);
    AOptions.Lookup.Depth := JsonOptInt(LLookup, 'depth',
      AOptions.Lookup.Depth);
  end;

  LMask := JsonOptObject(AObj, 'mask');
  if LMask <> nil then
  begin
    AOptions.Mask.FromId := JsonOptCardinal(LMask, 'from_id', 0);
    AOptions.Mask.ToId := JsonOptCardinal(LMask, 'to_id', 0);
  end;

  LCloudLookup := JsonOptObject(AObj, 'cloud_lookup');
  if LCloudLookup <> nil then
  begin
    AOptions.CloudLookup.Enabled := JsonOptBool(LCloudLookup, 'enabled',
      False);
    AOptions.CloudLookup.Probes := JsonOptInt(LCloudLookup, 'probes', 0);
    AOptions.CloudLookup.Clouds := JsonOptInt(LCloudLookup, 'clouds', 0);
    AOptions.CloudLookup.Transitions := JsonOptInt(LCloudLookup,
      'transitions', 0);
    AOptions.CloudLookup.MaxActiveStates := JsonOptInt(LCloudLookup,
      'max_active_states', 0);
    AOptions.CloudLookup.UseSpatialBias := JsonOptBool(LCloudLookup,
      'use_spatial_bias', False);
    AOptions.CloudLookup.UseInCollapse := JsonOptBool(LCloudLookup,
      'use_in_collapse', False);
    AOptions.CloudLookup.UseScoring := JsonOptBool(LCloudLookup,
      'use_scoring', False);
  end;

  LCloudMask := JsonOptObject(AObj, 'cloud_mask');
  if LCloudMask <> nil then
  begin
    AOptions.CloudMask.FromCloudId := JsonOptCardinal(LCloudMask,
      'from_cloud_id', 0);
    AOptions.CloudMask.ConditionCloudId := JsonOptCardinal(LCloudMask,
      'condition_cloud_id', 0);
    AOptions.CloudMask.ToCloudId := JsonOptCardinal(LCloudMask,
      'to_cloud_id', 0);
  end;
  Result := True;
end;

function GenDiagToJson(const ADiag: TGenerationDiagnostics): TJSONObject;
begin
  Result := TJSONObject.Create;
  Result.Add('search_limited', ADiag.SearchLimited);
  Result.Add('lookup_limited', ADiag.LookupLimited);
  Result.Add('lookup_unavailable', ADiag.LookupUnavailable);
  Result.Add('read_status', ReadStatusName(ADiag.ReadStatus));
  Result.Add('budget', GenerationBudgetName(ADiag.Budget));
end;

function JsonToGenDiag(const AObj: TJSONObject): TGenerationDiagnostics;
begin
  Result := Default(TGenerationDiagnostics);
  if AObj = nil then
  begin
    Exit;
  end;
  Result.SearchLimited := JsonOptBool(AObj, 'search_limited', False);
  Result.LookupLimited := JsonOptBool(AObj, 'lookup_limited', False);
  Result.LookupUnavailable := JsonOptBool(AObj, 'lookup_unavailable', False);
  Result.ReadStatus := ParseReadStatus(
    JsonOptString(AObj, 'read_status', 'missing'));
  Result.Budget := ParseGenerationBudget(
    JsonOptString(AObj, 'budget', 'none'));
end;

function ContextDiagToJson(const ADiag: TContextDiagnostic): TJSONObject;
begin
  Result := TJSONObject.Create;
  Result.Add('status', ContextStatusName(ADiag.Status));
  Result.Add('message', ADiag.Message);
  Result.Add('rebound', ADiag.Rebound);
  Result.Add('neutral_rebind', ADiag.NeutralRebind);
  Result.Add('retry_reference', ADiag.RetryReference);
  Result.Add('generation_reason',
    GenerationReasonName(ADiag.GenerationReason));
  Result.Add('generation', GenDiagToJson(ADiag.Generation));
end;

function JsonToContextDiag(const AObj: TJSONObject): TContextDiagnostic;
begin
  Result := Default(TContextDiagnostic);
  if AObj = nil then
  begin
    Exit;
  end;
  Result.Status := ParseContextStatus(
    JsonOptString(AObj, 'status', 'invalid_request'));
  Result.Message := JsonOptString(AObj, 'message', '');
  Result.Rebound := JsonOptBool(AObj, 'rebound', False);
  Result.NeutralRebind := JsonOptBool(AObj, 'neutral_rebind', False);
  Result.RetryReference := JsonOptString(AObj, 'retry_reference', '');
  Result.GenerationReason := ParseGenerationReason(
    JsonOptString(AObj, 'generation_reason', 'no_evidence'));
  Result.Generation := JsonToGenDiag(JsonOptObject(AObj, 'generation'));
end;

function ReplyNodeToJson(const ANode: TReplyNode): TJSONObject;
var
  LDeps: TJSONArray;
  LDomain: TJSONArray;
  LIndex: Integer;
begin
  Result := TJSONObject.Create;
  Result.Add('parent', ANode.Parent);
  Result.Add('cue_base64', EncodeWireBase64(RawToBytes(ANode.Cue)));
  Result.Add('given_base64', EncodeWireBase64(RawToBytes(ANode.Given)));
  Result.Add('source', Int64(ANode.Source));
  Result.Add('target', Int64(ANode.Target));
  LDomain := TJSONArray.Create;
  for LIndex := 0 to High(ANode.Domain) do
  begin
    LDomain.Add(EncodeWireBase64(RawToBytes(ANode.Domain[LIndex])));
  end;
  Result.Add('domain_base64', LDomain);
  Result.Add('value_base64', EncodeWireBase64(RawToBytes(ANode.Value)));
  Result.Add('strength', SafeFiniteDouble(ANode.Strength));
  Result.Add('strength_bits', DoubleToBitsHex(ANode.Strength));
  Result.Add('stop_chance', SafeFiniteDouble(ANode.StopChance));
  Result.Add('stop_chance_bits', DoubleToBitsHex(ANode.StopChance));
  Result.Add('open', ANode.Open);
  Result.Add('cloud_id', Int64(ANode.CloudId));
  Result.Add('prior_cloud_id', Int64(ANode.PriorCloudId));
  LDeps := TJSONArray.Create;
  for LIndex := 0 to High(ANode.CloudDependencies) do
  begin
    LDeps.Add(Int64(ANode.CloudDependencies[LIndex]));
  end;
  Result.Add('cloud_dependencies', LDeps);
end;

function JsonToReplyNode(const AObj: TJSONObject;
  out ANode: TReplyNode): Boolean;
var
  LBytes: TBytes;
  LDeps: TJSONArray;
  LDomain: TJSONArray;
  LIndex: Integer;
  LVal: Int64;
begin
  ANode := Default(TReplyNode);
  if AObj = nil then
  begin
    Exit(False);
  end;
  ANode.Parent := JsonOptInt(AObj, 'parent', -1);
  if not DecodeWireBase64(JsonOptString(AObj, 'cue_base64', ''), LBytes) then
  begin
    Exit(False);
  end;
  ANode.Cue := BytesToRaw(LBytes);
  if not DecodeWireBase64(JsonOptString(AObj, 'given_base64', ''),
      LBytes) then
  begin
    Exit(False);
  end;
  ANode.Given := BytesToRaw(LBytes);
  ANode.Source := JsonOptCardinal(AObj, 'source', 0);
  ANode.Target := JsonOptCardinal(AObj, 'target', 0);
  LDomain := JsonOptArray(AObj, 'domain_base64');
  if LDomain <> nil then
  begin
    SetLength(ANode.Domain, LDomain.Count);
    for LIndex := 0 to LDomain.Count - 1 do
    begin
      if (LDomain.Items[LIndex].JSONType <> jtString) or
          (not DecodeWireBase64(LDomain.Strings[LIndex], LBytes)) then
      begin
        Exit(False);
      end;
      ANode.Domain[LIndex] := BytesToRaw(LBytes);
    end;
  end;
  if not DecodeWireBase64(JsonOptString(AObj, 'value_base64', ''),
      LBytes) then
  begin
    Exit(False);
  end;
  ANode.Value := BytesToRaw(LBytes);
  ANode.Strength := JsonOptDouble(AObj, 'strength', 'strength_bits', 0.0);
  ANode.StopChance := JsonOptDouble(AObj, 'stop_chance',
    'stop_chance_bits', 0.0);
  ANode.Open := JsonOptBool(AObj, 'open', False);
  ANode.CloudId := JsonOptCardinal(AObj, 'cloud_id', 0);
  ANode.PriorCloudId := JsonOptCardinal(AObj, 'prior_cloud_id', 0);
  LDeps := JsonOptArray(AObj, 'cloud_dependencies');
  if LDeps <> nil then
  begin
    SetLength(ANode.CloudDependencies, LDeps.Count);
    for LIndex := 0 to LDeps.Count - 1 do
    begin
      if LDeps.Items[LIndex].JSONType = jtNumber then
      begin
        LVal := LDeps.Int64s[LIndex];
        if (LVal >= 0) and (LVal <= Int64(High(Cardinal))) then
        begin
          ANode.CloudDependencies[LIndex] := Cardinal(LVal);
        end;
      end;
    end;
  end;
  Result := True;
end;

function ReplyGraphToJson(const AGraph: TReplyGraph): TJSONObject;
var
  LActive: TJSONArray;
  LIndex: Integer;
  LNodes: TJSONArray;
  LOutBytes: TBytes;
begin
  Result := TJSONObject.Create;
  Result.Add('model_id', AGraph.ModelId);
  Result.Add('revision', AGraph.Revision);
  LOutBytes := RawToBytes(AGraph.Output);
  Result.Add('output_byte_length', Int64(Length(LOutBytes)));
  Result.Add('output_base64', EncodeWireBase64(LOutBytes));
  Result.Add('reason', GenerationReasonName(AGraph.Reason));
  Result.Add('has_candidate', AGraph.HasCandidate);
  Result.Add('uncertainty', SafeFiniteDouble(AGraph.Uncertainty));
  Result.Add('uncertainty_bits', DoubleToBitsHex(AGraph.Uncertainty));
  Result.Add('rounds', AGraph.Rounds);
  Result.Add('reopened', AGraph.Reopened);
  Result.Add('reads', AGraph.Reads);
  Result.Add('unresolved', AGraph.Unresolved);
  Result.Add('diagnostics', GenDiagToJson(AGraph.Diagnostics));
  LActive := TJSONArray.Create;
  for LIndex := 0 to High(AGraph.ActiveClouds) do
  begin
    LActive.Add(Int64(AGraph.ActiveClouds[LIndex]));
  end;
  Result.Add('active_clouds', LActive);
  Result.Add('cloud_reads', AGraph.CloudReads);
  Result.Add('cloud_limited', AGraph.CloudLimited);
  LNodes := TJSONArray.Create;
  for LIndex := 0 to High(AGraph.Nodes) do
  begin
    LNodes.Add(ReplyNodeToJson(AGraph.Nodes[LIndex]));
  end;
  Result.Add('nodes', LNodes);
end;

function JsonToReplyGraph(const AObj: TJSONObject;
  out AGraph: TReplyGraph): Boolean;
var
  LActive: TJSONArray;
  LBytes: TBytes;
  LDeclaredLen: Int64;
  LIndex: Integer;
  LNodes: TJSONArray;
  LVal: Int64;
begin
  AGraph := Default(TReplyGraph);
  if AObj = nil then
  begin
    Exit(False);
  end;
  AGraph.ModelId := JsonOptString(AObj, 'model_id', '');
  AGraph.Revision := JsonOptString(AObj, 'revision', '');
  LDeclaredLen := JsonOptInt64(AObj, 'output_byte_length', -1);
  if not DecodeWireBase64(JsonOptString(AObj, 'output_base64', ''),
      LBytes) then
  begin
    Exit(False);
  end;
  if (LDeclaredLen >= 0) and (Int64(Length(LBytes)) <> LDeclaredLen) then
  begin
    Exit(False);
  end;
  AGraph.Output := BytesToRaw(LBytes);
  AGraph.Reason := ParseGenerationReason(
    JsonOptString(AObj, 'reason', 'no_evidence'));
  AGraph.HasCandidate := JsonOptBool(AObj, 'has_candidate', False);
  AGraph.Uncertainty := JsonOptDouble(AObj, 'uncertainty',
    'uncertainty_bits', 0.0);
  AGraph.Rounds := JsonOptInt(AObj, 'rounds', 0);
  AGraph.Reopened := JsonOptInt(AObj, 'reopened', 0);
  AGraph.Reads := JsonOptInt(AObj, 'reads', 0);
  AGraph.Unresolved := JsonOptInt(AObj, 'unresolved', 0);
  AGraph.Diagnostics := JsonToGenDiag(JsonOptObject(AObj, 'diagnostics'));
  LActive := JsonOptArray(AObj, 'active_clouds');
  if LActive <> nil then
  begin
    SetLength(AGraph.ActiveClouds, LActive.Count);
    for LIndex := 0 to LActive.Count - 1 do
    begin
      if LActive.Items[LIndex].JSONType = jtNumber then
      begin
        LVal := LActive.Int64s[LIndex];
        if (LVal >= 0) and (LVal <= Int64(High(Cardinal))) then
        begin
          AGraph.ActiveClouds[LIndex] := Cardinal(LVal);
        end;
      end;
    end;
  end;
  AGraph.CloudReads := JsonOptInt(AObj, 'cloud_reads', 0);
  AGraph.CloudLimited := JsonOptBool(AObj, 'cloud_limited', False);
  LNodes := JsonOptArray(AObj, 'nodes');
  if LNodes <> nil then
  begin
    SetLength(AGraph.Nodes, LNodes.Count);
    for LIndex := 0 to LNodes.Count - 1 do
    begin
      if (LNodes.Items[LIndex].JSONType <> jtObject) or
          (not JsonToReplyNode(TJSONObject(LNodes.Items[LIndex]),
          AGraph.Nodes[LIndex])) then
      begin
        Exit(False);
      end;
    end;
  end;
  Result := True;
end;

function TurnToJson(const ATurn: TServiceTurnInfo): TJSONObject;
var
  LPromptBytes: TBytes;
  LReplyBytes: TBytes;
begin
  Result := TJSONObject.Create;
  Result.Add('turn_id', ATurn.TurnId);
  Result.Add('branch_id', ATurn.BranchId);
  Result.Add('parent_turn_id', ATurn.ParentTurnId);
  Result.Add('request_id', ATurn.RequestId);
  Result.Add('model_id', ATurn.ModelId);
  Result.Add('revision_id', ATurn.RevisionId);
  LPromptBytes := RawToBytes(ATurn.PromptBytes);
  Result.Add('prompt_byte_length', Int64(Length(LPromptBytes)));
  Result.Add('prompt_base64', EncodeWireBase64(LPromptBytes));
  LReplyBytes := RawToBytes(ATurn.ReplyBytes);
  Result.Add('reply_byte_length', Int64(Length(LReplyBytes)));
  Result.Add('reply_base64', EncodeWireBase64(LReplyBytes));
  Result.Add('has_candidate', ATurn.HasCandidate);
  Result.Add('reason', GenerationReasonName(ATurn.Reason));
  Result.Add('diagnostic', ContextDiagToJson(ATurn.Diagnostic));
  Result.Add('graph', ReplyGraphToJson(ATurn.Graph));
  Result.Add('options', OptionsToJson(ATurn.Options));
  Result.Add('snapshot_ref', ATurn.SnapshotRef);
  Result.Add('parent_snapshot_ref', ATurn.ParentSnapshotRef);
  Result.Add('snapshot_version', ATurn.SnapshotVersion);
  Result.Add('imported_checkpoint', ATurn.ImportedCheckpoint);
  Result.Add('created_utc', ATurn.CreatedUtc);
end;

function JsonToTurn(const AObj: TJSONObject;
  out ATurn: TServiceTurnInfo): Boolean;
var
  LBytes: TBytes;
  LDeclaredLen: Int64;
begin
  ATurn := Default(TServiceTurnInfo);
  if AObj = nil then
  begin
    Exit(False);
  end;
  ATurn.TurnId := JsonOptString(AObj, 'turn_id', '');
  ATurn.BranchId := JsonOptString(AObj, 'branch_id', '');
  ATurn.ParentTurnId := JsonOptString(AObj, 'parent_turn_id', '');
  ATurn.RequestId := JsonOptString(AObj, 'request_id', '');
  ATurn.ModelId := JsonOptString(AObj, 'model_id', '');
  ATurn.RevisionId := JsonOptString(AObj, 'revision_id', '');
  LDeclaredLen := JsonOptInt64(AObj, 'prompt_byte_length', -1);
  if not DecodeWireBase64(JsonOptString(AObj, 'prompt_base64', ''),
      LBytes) then
  begin
    Exit(False);
  end;
  if (LDeclaredLen >= 0) and (Int64(Length(LBytes)) <> LDeclaredLen) then
  begin
    Exit(False);
  end;
  ATurn.PromptBytes := BytesToRaw(LBytes);
  LDeclaredLen := JsonOptInt64(AObj, 'reply_byte_length', -1);
  if not DecodeWireBase64(JsonOptString(AObj, 'reply_base64', ''),
      LBytes) then
  begin
    Exit(False);
  end;
  if (LDeclaredLen >= 0) and (Int64(Length(LBytes)) <> LDeclaredLen) then
  begin
    Exit(False);
  end;
  ATurn.ReplyBytes := BytesToRaw(LBytes);
  ATurn.HasCandidate := JsonOptBool(AObj, 'has_candidate', False);
  ATurn.Reason := ParseGenerationReason(
    JsonOptString(AObj, 'reason', 'no_evidence'));
  ATurn.Diagnostic := JsonToContextDiag(JsonOptObject(AObj, 'diagnostic'));
  if not JsonToReplyGraph(JsonOptObject(AObj, 'graph'), ATurn.Graph) then
  begin
    Exit(False);
  end;
  if JsonOptObject(AObj, 'options') <> nil then
  begin
    JsonToOptions(JsonOptObject(AObj, 'options'), ATurn.Options);
  end
  else
  begin
    ATurn.Options := DefaultGenerationOptions;
  end;
  ATurn.SnapshotRef := JsonOptString(AObj, 'snapshot_ref', '');
  ATurn.ParentSnapshotRef := JsonOptString(AObj, 'parent_snapshot_ref', '');
  ATurn.SnapshotVersion := JsonOptInt(AObj, 'snapshot_version', 0);
  ATurn.ImportedCheckpoint := JsonOptBool(AObj, 'imported_checkpoint', False);
  ATurn.CreatedUtc := JsonOptInt64(AObj, 'created_utc', 0);
  Result := True;
end;

function GenerateResponseToJson(const AStatus: TServiceStatus;
  const AResp: TServiceGenerateResponse): TJSONObject;
var
  LReplyBytes: TBytes;
begin
  Result := TJSONObject.Create;
  Result.Add('status', ServiceStatusName(AStatus));
  Result.Add('error', AResp.ErrorMessage);
  Result.Add('committed', AResp.Committed);
  Result.Add('idempotent_replay', AResp.IdempotentReplay);
  Result.Add('turn_id', AResp.TurnId);
  Result.Add('branch_id', AResp.BranchId);
  Result.Add('parent_turn_id', AResp.ParentTurnId);
  Result.Add('model_id', AResp.ModelId);
  Result.Add('revision_id', AResp.RevisionId);
  Result.Add('graph_ref', AResp.GraphRef);
  Result.Add('parent_graph_ref', AResp.ParentGraphRef);
  Result.Add('snapshot_version', AResp.SnapshotVersion);
  LReplyBytes := RawToBytes(AResp.ReplyBytes);
  Result.Add('reply_byte_length', AResp.ReplyByteLength);
  Result.Add('reply_base64', EncodeWireBase64(LReplyBytes));
  Result.Add('has_candidate', AResp.HasCandidate);
  Result.Add('reason', GenerationReasonName(AResp.Reason));
  Result.Add('graph', ReplyGraphToJson(AResp.Graph));
  Result.Add('diagnostic', ContextDiagToJson(AResp.Diagnostic));
  Result.Add('options', OptionsToJson(AResp.Options));
end;

function JsonToGenerateResponse(const AObj: TJSONObject;
  out AResp: TServiceGenerateResponse): Boolean;
var
  LBytes: TBytes;
  LGraphObj: TJSONObject;
  LOptsObj: TJSONObject;
begin
  AResp := Default(TServiceGenerateResponse);
  if AObj = nil then
  begin
    Exit(False);
  end;
  AResp.ErrorMessage := JsonOptString(AObj, 'error', '');
  AResp.Committed := JsonOptBool(AObj, 'committed', False);
  AResp.IdempotentReplay := JsonOptBool(AObj, 'idempotent_replay', False);
  AResp.TurnId := JsonOptString(AObj, 'turn_id', '');
  AResp.BranchId := JsonOptString(AObj, 'branch_id', '');
  AResp.ParentTurnId := JsonOptString(AObj, 'parent_turn_id', '');
  AResp.ModelId := JsonOptString(AObj, 'model_id', '');
  AResp.RevisionId := JsonOptString(AObj, 'revision_id', '');
  AResp.GraphRef := JsonOptString(AObj, 'graph_ref', '');
  AResp.ParentGraphRef := JsonOptString(AObj, 'parent_graph_ref', '');
  AResp.SnapshotVersion := JsonOptInt(AObj, 'snapshot_version', 0);
  AResp.ReplyByteLength := JsonOptInt64(AObj, 'reply_byte_length', 0);
  if not DecodeWireBase64(JsonOptString(AObj, 'reply_base64', ''),
      LBytes) then
  begin
    Exit(False);
  end;
  if Int64(Length(LBytes)) <> AResp.ReplyByteLength then
  begin
    Exit(False);
  end;
  AResp.ReplyBytes := BytesToRaw(LBytes);
  AResp.HasCandidate := JsonOptBool(AObj, 'has_candidate', False);
  AResp.Reason := ParseGenerationReason(
    JsonOptString(AObj, 'reason', 'no_evidence'));
  LGraphObj := JsonOptObject(AObj, 'graph');
  if LGraphObj <> nil then
  begin
    if not JsonToReplyGraph(LGraphObj, AResp.Graph) then
    begin
      Exit(False);
    end;
  end;
  AResp.Diagnostic := JsonToContextDiag(JsonOptObject(AObj, 'diagnostic'));
  LOptsObj := JsonOptObject(AObj, 'options');
  if LOptsObj <> nil then
  begin
    JsonToOptions(LOptsObj, AResp.Options);
  end
  else
  begin
    AResp.Options := DefaultGenerationOptions;
  end;
  Result := True;
end;

{ TMuseServiceHttpHandler }

constructor TMuseServiceHttpHandler.Create(const AService: TMuseService;
  const AOwnsService: Boolean);
begin
  inherited Create;
  if AService = nil then
  begin
    raise EArgumentNilException.Create('Muse service instance is required');
  end;
  FService := AService;
  FOwnsService := AOwnsService;
  FMaxBodyBytes := MuseServiceMaxBodyBytes;
  FLock := TCriticalSection.Create;
end;

destructor TMuseServiceHttpHandler.Destroy;
begin
  FLock.Free;
  if FOwnsService then
  begin
    FService.Free;
  end;
  inherited Destroy;
end;

function TMuseServiceHttpHandler.ExtractBearerToken(
  const AAuthorization: String): String;
const
  CBearerPrefix = 'Bearer ';
begin
  Result := '';
  if (Length(AAuthorization) > Length(CBearerPrefix)) and
      (Copy(AAuthorization, 1, Length(CBearerPrefix)) = CBearerPrefix) then
  begin
    Result := Copy(AAuthorization, Length(CBearerPrefix) + 1, MaxInt);
  end;
end;

procedure TMuseServiceHttpHandler.SendJson(
  const AResponse: TFPHTTPConnectionResponse; const AHttpCode: Integer;
  const AJsonText: String);
begin
  AResponse.Code := AHttpCode;
  AResponse.ContentType := 'application/json; charset=utf-8';
  AResponse.CacheControl := 'no-store';
  AResponse.SetCustomHeader(MuseServiceHeaderProtocol,
    IntToStr(MuseServiceProtocolVersion));
  AResponse.Content := AJsonText;
end;

procedure TMuseServiceHttpHandler.SendError(
  const AResponse: TFPHTTPConnectionResponse; const AStatus: TServiceStatus;
  const AMessage: String);
var
  LObj: TJSONObject;
begin
  LObj := TJSONObject.Create;
  try
    LObj.Add('status', ServiceStatusName(AStatus));
    LObj.Add('error', AMessage);
    SendJson(AResponse, ServiceHttpCodeForStatus(AStatus), LObj.AsJSON);
  finally
    LObj.Free;
  end;
end;

function TMuseServiceHttpHandler.ParseBodyObject(
  const ARequest: TFPHTTPConnectionRequest;
  const AResponse: TFPHTTPConnectionResponse; out ABody: TObject): Boolean;
var
  LContent: String;
  LData: TJSONData;
begin
  ABody := nil;
  if ARequest.ContentLength > FMaxBodyBytes then
  begin
    SendError(AResponse, ssInvalidRequest, 'Request body exceeds limit');
    Exit(False);
  end;
  LContent := ARequest.Content;
  if Length(LContent) > FMaxBodyBytes then
  begin
    SendError(AResponse, ssInvalidRequest, 'Request body exceeds limit');
    Exit(False);
  end;
  try
    LData := GetJSON(LContent);
  except
    on Exception do
    begin
      SendError(AResponse, ssInvalidRequest, 'Malformed JSON request body');
      Exit(False);
    end;
  end;
  if (LData = nil) or (LData.JSONType <> jtObject) then
  begin
    LData.Free;
    SendError(AResponse, ssInvalidRequest, 'Expected a JSON object body');
    Exit(False);
  end;
  ABody := LData;
  Result := True;
end;

procedure TMuseServiceHttpHandler.HandleHealth(
  const AResponse: TFPHTTPConnectionResponse);
var
  LObj: TJSONObject;
begin
  LObj := TJSONObject.Create;
  try
    LObj.Add('status', 'ok');
    LObj.Add('protocol', MuseServiceProtocolVersion);
    SendJson(AResponse, 200, LObj.AsJSON);
  finally
    LObj.Free;
  end;
end;

procedure TMuseServiceHttpHandler.HandleBootstrapAdmin(
  const ARequest: TFPHTTPConnectionRequest;
  const AResponse: TFPHTTPConnectionResponse);
var
  LAccount: TServiceAccountInfo;
  LBody: TJSONObject;
  LBodyObj: TObject;
  LError: String;
  LPassword: String;
  LResp: TJSONObject;
  LStatus: TServiceStatus;
  LUsername: String;
begin
  if not ParseBodyObject(ARequest, AResponse, LBodyObj) then
  begin
    Exit;
  end;
  LBody := TJSONObject(LBodyObj);
  try
    if (not JsonGetString(LBody, 'username', LUsername)) or
        (not JsonGetString(LBody, 'password', LPassword)) then
    begin
      SendError(AResponse, ssInvalidRequest,
        'username and password are required');
      Exit;
    end;
    FLock.Acquire;
    try
      LStatus := FService.BootstrapAdmin(LUsername, LPassword, LAccount,
        LError);
    finally
      FLock.Release;
    end;
    if LStatus <> ssOk then
    begin
      SendError(AResponse, LStatus, LError);
      Exit;
    end;
    LResp := TJSONObject.Create;
    try
      LResp.Add('status', ServiceStatusName(LStatus));
      LResp.Add('error', '');
      LResp.Add('account', AccountToJson(LAccount));
      SendJson(AResponse, 200, LResp.AsJSON);
    finally
      LResp.Free;
    end;
  finally
    LBody.Free;
  end;
end;

procedure TMuseServiceHttpHandler.HandleSignIn(
  const ARequest: TFPHTTPConnectionRequest;
  const AResponse: TFPHTTPConnectionResponse);
var
  LAccount: TServiceAccountInfo;
  LBody: TJSONObject;
  LBodyObj: TObject;
  LError: String;
  LPassword: String;
  LResp: TJSONObject;
  LStatus: TServiceStatus;
  LToken: String;
  LUsername: String;
begin
  if not ParseBodyObject(ARequest, AResponse, LBodyObj) then
  begin
    Exit;
  end;
  LBody := TJSONObject(LBodyObj);
  try
    if (not JsonGetString(LBody, 'username', LUsername)) or
        (not JsonGetString(LBody, 'password', LPassword)) then
    begin
      SendError(AResponse, ssInvalidRequest,
        'username and password are required');
      Exit;
    end;
    FLock.Acquire;
    try
      LStatus := FService.SignIn(LUsername, LPassword, LToken, LAccount,
        LError);
    finally
      FLock.Release;
    end;
    if LStatus <> ssOk then
    begin
      SendError(AResponse, LStatus, LError);
      Exit;
    end;
    LResp := TJSONObject.Create;
    try
      LResp.Add('status', ServiceStatusName(LStatus));
      LResp.Add('error', '');
      LResp.Add('token', LToken);
      LResp.Add('account', AccountToJson(LAccount));
      SendJson(AResponse, 200, LResp.AsJSON);
    finally
      LResp.Free;
    end;
  finally
    LBody.Free;
  end;
end;

procedure TMuseServiceHttpHandler.HandleSignOut(
  const ARequest: TFPHTTPConnectionRequest;
  const AResponse: TFPHTTPConnectionResponse);
var
  LError: String;
  LResp: TJSONObject;
  LStatus: TServiceStatus;
  LToken: String;
begin
  LToken := ExtractBearerToken(ARequest.Authorization);
  FLock.Acquire;
  try
    LStatus := FService.SignOut(LToken, LError);
  finally
    FLock.Release;
  end;
  if LStatus <> ssOk then
  begin
    SendError(AResponse, LStatus, LError);
    Exit;
  end;
  LResp := TJSONObject.Create;
  try
    LResp.Add('status', ServiceStatusName(LStatus));
    LResp.Add('error', '');
    SendJson(AResponse, 200, LResp.AsJSON);
  finally
    LResp.Free;
  end;
end;

procedure TMuseServiceHttpHandler.HandleMe(
  const ARequest: TFPHTTPConnectionRequest;
  const AResponse: TFPHTTPConnectionResponse);
var
  LAccount: TServiceAccountInfo;
  LError: String;
  LResp: TJSONObject;
  LStatus: TServiceStatus;
  LToken: String;
begin
  LToken := ExtractBearerToken(ARequest.Authorization);
  FLock.Acquire;
  try
    LStatus := FService.CurrentAccount(LToken, LAccount, LError);
  finally
    FLock.Release;
  end;
  if LStatus <> ssOk then
  begin
    SendError(AResponse, LStatus, LError);
    Exit;
  end;
  LResp := TJSONObject.Create;
  try
    LResp.Add('status', ServiceStatusName(LStatus));
    LResp.Add('error', '');
    LResp.Add('account', AccountToJson(LAccount));
    SendJson(AResponse, 200, LResp.AsJSON);
  finally
    LResp.Free;
  end;
end;

procedure TMuseServiceHttpHandler.HandleCreateAccount(
  const ARequest: TFPHTTPConnectionRequest;
  const AResponse: TFPHTTPConnectionResponse);
var
  LAccount: TServiceAccountInfo;
  LBody: TJSONObject;
  LBodyObj: TObject;
  LError: String;
  LPassword: String;
  LResp: TJSONObject;
  LRole: TServiceRole;
  LRoleText: String;
  LStatus: TServiceStatus;
  LToken: String;
  LUsername: String;
begin
  if not ParseBodyObject(ARequest, AResponse, LBodyObj) then
  begin
    Exit;
  end;
  LBody := TJSONObject(LBodyObj);
  try
    if (not JsonGetString(LBody, 'username', LUsername)) or
        (not JsonGetString(LBody, 'password', LPassword)) then
    begin
      SendError(AResponse, ssInvalidRequest,
        'username and password are required');
      Exit;
    end;
    LRoleText := JsonOptString(LBody, 'role', 'user');
    if not TryParseServiceRole(LRoleText, LRole) then
    begin
      SendError(AResponse, ssInvalidRequest, 'Invalid account role');
      Exit;
    end;
    LToken := ExtractBearerToken(ARequest.Authorization);
    FLock.Acquire;
    try
      LStatus := FService.CreateAccount(LToken, LUsername, LPassword, LRole,
        LAccount, LError);
    finally
      FLock.Release;
    end;
    if LStatus <> ssOk then
    begin
      SendError(AResponse, LStatus, LError);
      Exit;
    end;
    LResp := TJSONObject.Create;
    try
      LResp.Add('status', ServiceStatusName(LStatus));
      LResp.Add('error', '');
      LResp.Add('account', AccountToJson(LAccount));
      SendJson(AResponse, 200, LResp.AsJSON);
    finally
      LResp.Free;
    end;
  finally
    LBody.Free;
  end;
end;

procedure TMuseServiceHttpHandler.HandleListAccounts(
  const ARequest: TFPHTTPConnectionRequest;
  const AResponse: TFPHTTPConnectionResponse);
var
  LAccounts: TServiceAccountInfos;
  LArr: TJSONArray;
  LError: String;
  LIndex: Integer;
  LResp: TJSONObject;
  LStatus: TServiceStatus;
  LToken: String;
begin
  LToken := ExtractBearerToken(ARequest.Authorization);
  FLock.Acquire;
  try
    LStatus := FService.ListAccounts(LToken, LAccounts, LError);
  finally
    FLock.Release;
  end;
  if LStatus <> ssOk then
  begin
    SendError(AResponse, LStatus, LError);
    Exit;
  end;
  LResp := TJSONObject.Create;
  try
    LResp.Add('status', ServiceStatusName(LStatus));
    LResp.Add('error', '');
    LArr := TJSONArray.Create;
    for LIndex := 0 to High(LAccounts) do
    begin
      LArr.Add(AccountToJson(LAccounts[LIndex]));
    end;
    LResp.Add('accounts', LArr);
    SendJson(AResponse, 200, LResp.AsJSON);
  finally
    LResp.Free;
  end;
end;

procedure TMuseServiceHttpHandler.HandleResetPassword(
  const ARequest: TFPHTTPConnectionRequest;
  const AResponse: TFPHTTPConnectionResponse);
var
  LBody: TJSONObject;
  LBodyObj: TObject;
  LError: String;
  LNewPassword: String;
  LResp: TJSONObject;
  LStatus: TServiceStatus;
  LToken: String;
  LUsername: String;
begin
  if not ParseBodyObject(ARequest, AResponse, LBodyObj) then
  begin
    Exit;
  end;
  LBody := TJSONObject(LBodyObj);
  try
    if (not JsonGetString(LBody, 'username', LUsername)) or
        (not JsonGetString(LBody, 'new_password', LNewPassword)) then
    begin
      SendError(AResponse, ssInvalidRequest,
        'username and new_password are required');
      Exit;
    end;
    LToken := ExtractBearerToken(ARequest.Authorization);
    FLock.Acquire;
    try
      LStatus := FService.ResetPassword(LToken, LUsername, LNewPassword,
        LError);
    finally
      FLock.Release;
    end;
    if LStatus <> ssOk then
    begin
      SendError(AResponse, LStatus, LError);
      Exit;
    end;
    LResp := TJSONObject.Create;
    try
      LResp.Add('status', ServiceStatusName(LStatus));
      LResp.Add('error', '');
      SendJson(AResponse, 200, LResp.AsJSON);
    finally
      LResp.Free;
    end;
  finally
    LBody.Free;
  end;
end;

procedure TMuseServiceHttpHandler.HandleSetAccountRole(
  const ARequest: TFPHTTPConnectionRequest;
  const AResponse: TFPHTTPConnectionResponse);
var
  LBody: TJSONObject;
  LBodyObj: TObject;
  LError: String;
  LResp: TJSONObject;
  LRole: TServiceRole;
  LRoleText: String;
  LStatus: TServiceStatus;
  LToken: String;
  LUsername: String;
begin
  if not ParseBodyObject(ARequest, AResponse, LBodyObj) then
  begin
    Exit;
  end;
  LBody := TJSONObject(LBodyObj);
  try
    if (not JsonGetString(LBody, 'username', LUsername)) or
        (not JsonGetString(LBody, 'role', LRoleText)) or
        (not TryParseServiceRole(LRoleText, LRole)) then
    begin
      SendError(AResponse, ssInvalidRequest,
        'username and valid role are required');
      Exit;
    end;
    LToken := ExtractBearerToken(ARequest.Authorization);
    FLock.Acquire;
    try
      LStatus := FService.SetAccountRole(LToken, LUsername, LRole, LError);
    finally
      FLock.Release;
    end;
    if LStatus <> ssOk then
    begin
      SendError(AResponse, LStatus, LError);
      Exit;
    end;
    LResp := TJSONObject.Create;
    try
      LResp.Add('status', ServiceStatusName(LStatus));
      LResp.Add('error', '');
      SendJson(AResponse, 200, LResp.AsJSON);
    finally
      LResp.Free;
    end;
  finally
    LBody.Free;
  end;
end;

procedure TMuseServiceHttpHandler.HandleSetAccountEnabled(
  const ARequest: TFPHTTPConnectionRequest;
  const AResponse: TFPHTTPConnectionResponse);
var
  LBody: TJSONObject;
  LBodyObj: TObject;
  LEnabled: Boolean;
  LError: String;
  LResp: TJSONObject;
  LStatus: TServiceStatus;
  LToken: String;
  LUsername: String;
begin
  if not ParseBodyObject(ARequest, AResponse, LBodyObj) then
  begin
    Exit;
  end;
  LBody := TJSONObject(LBodyObj);
  try
    if (not JsonGetString(LBody, 'username', LUsername)) or
        (not JsonGetBool(LBody, 'enabled', LEnabled)) then
    begin
      SendError(AResponse, ssInvalidRequest,
        'username and enabled boolean are required');
      Exit;
    end;
    LToken := ExtractBearerToken(ARequest.Authorization);
    FLock.Acquire;
    try
      LStatus := FService.SetAccountEnabled(LToken, LUsername, LEnabled,
        LError);
    finally
      FLock.Release;
    end;
    if LStatus <> ssOk then
    begin
      SendError(AResponse, LStatus, LError);
      Exit;
    end;
    LResp := TJSONObject.Create;
    try
      LResp.Add('status', ServiceStatusName(LStatus));
      LResp.Add('error', '');
      SendJson(AResponse, 200, LResp.AsJSON);
    finally
      LResp.Free;
    end;
  finally
    LBody.Free;
  end;
end;

procedure TMuseServiceHttpHandler.HandleRegisterModel(
  const ARequest: TFPHTTPConnectionRequest;
  const AResponse: TFPHTTPConnectionResponse);
var
  LArgoRoot: String;
  LBody: TJSONObject;
  LBodyObj: TObject;
  LError: String;
  LManagerRoot: String;
  LModelId: String;
  LResp: TJSONObject;
  LStatus: TServiceStatus;
  LToken: String;
begin
  if not ParseBodyObject(ARequest, AResponse, LBodyObj) then
  begin
    Exit;
  end;
  LBody := TJSONObject(LBodyObj);
  try
    if (not JsonGetString(LBody, 'model_id', LModelId)) or
        (not JsonGetString(LBody, 'argo_root', LArgoRoot)) then
    begin
      SendError(AResponse, ssInvalidRequest,
        'model_id and argo_root are required');
      Exit;
    end;
    LManagerRoot := JsonOptString(LBody, 'manager_root', '');
    LToken := ExtractBearerToken(ARequest.Authorization);
    FLock.Acquire;
    try
      LStatus := FService.RegisterModel(LToken, LModelId, LManagerRoot,
        LArgoRoot, LError);
    finally
      FLock.Release;
    end;
    if LStatus <> ssOk then
    begin
      SendError(AResponse, LStatus, LError);
      Exit;
    end;
    LResp := TJSONObject.Create;
    try
      LResp.Add('status', ServiceStatusName(LStatus));
      LResp.Add('error', '');
      SendJson(AResponse, 200, LResp.AsJSON);
    finally
      LResp.Free;
    end;
  finally
    LBody.Free;
  end;
end;

procedure TMuseServiceHttpHandler.HandleListModels(
  const ARequest: TFPHTTPConnectionRequest;
  const AResponse: TFPHTTPConnectionResponse);
var
  LArr: TJSONArray;
  LError: String;
  LIndex: Integer;
  LModels: TServiceModelInfos;
  LResp: TJSONObject;
  LStatus: TServiceStatus;
  LToken: String;
begin
  LToken := ExtractBearerToken(ARequest.Authorization);
  FLock.Acquire;
  try
    LStatus := FService.ListModels(LToken, LModels, LError);
  finally
    FLock.Release;
  end;
  if LStatus <> ssOk then
  begin
    SendError(AResponse, LStatus, LError);
    Exit;
  end;
  LResp := TJSONObject.Create;
  try
    LResp.Add('status', ServiceStatusName(LStatus));
    LResp.Add('error', '');
    LArr := TJSONArray.Create;
    for LIndex := 0 to High(LModels) do
    begin
      LArr.Add(ModelToJson(LModels[LIndex]));
    end;
    LResp.Add('models', LArr);
    SendJson(AResponse, 200, LResp.AsJSON);
  finally
    LResp.Free;
  end;
end;

procedure TMuseServiceHttpHandler.HandleCreateBranch(
  const ARequest: TFPHTTPConnectionRequest;
  const AResponse: TFPHTTPConnectionResponse);
var
  LBody: TJSONObject;
  LBodyObj: TObject;
  LBranch: TServiceBranchInfo;
  LError: String;
  LModelId: String;
  LResp: TJSONObject;
  LRevisionId: String;
  LStatus: TServiceStatus;
  LToken: String;
begin
  if not ParseBodyObject(ARequest, AResponse, LBodyObj) then
  begin
    Exit;
  end;
  LBody := TJSONObject(LBodyObj);
  try
    if (not JsonGetString(LBody, 'model_id', LModelId)) or
        (not JsonGetString(LBody, 'revision_id', LRevisionId)) then
    begin
      SendError(AResponse, ssInvalidRequest,
        'model_id and revision_id are required');
      Exit;
    end;
    LToken := ExtractBearerToken(ARequest.Authorization);
    FLock.Acquire;
    try
      LStatus := FService.CreateBranch(LToken, LModelId, LRevisionId,
        LBranch, LError);
    finally
      FLock.Release;
    end;
    if LStatus <> ssOk then
    begin
      SendError(AResponse, LStatus, LError);
      Exit;
    end;
    LResp := TJSONObject.Create;
    try
      LResp.Add('status', ServiceStatusName(LStatus));
      LResp.Add('error', '');
      LResp.Add('branch', BranchToJson(LBranch));
      SendJson(AResponse, 200, LResp.AsJSON);
    finally
      LResp.Free;
    end;
  finally
    LBody.Free;
  end;
end;

procedure TMuseServiceHttpHandler.HandleListBranches(
  const ARequest: TFPHTTPConnectionRequest;
  const AResponse: TFPHTTPConnectionResponse);
var
  LArr: TJSONArray;
  LBranches: TServiceBranchInfos;
  LError: String;
  LIndex: Integer;
  LResp: TJSONObject;
  LStatus: TServiceStatus;
  LToken: String;
begin
  LToken := ExtractBearerToken(ARequest.Authorization);
  FLock.Acquire;
  try
    LStatus := FService.ListBranches(LToken, LBranches, LError);
  finally
    FLock.Release;
  end;
  if LStatus <> ssOk then
  begin
    SendError(AResponse, LStatus, LError);
    Exit;
  end;
  LResp := TJSONObject.Create;
  try
    LResp.Add('status', ServiceStatusName(LStatus));
    LResp.Add('error', '');
    LArr := TJSONArray.Create;
    for LIndex := 0 to High(LBranches) do
    begin
      LArr.Add(BranchToJson(LBranches[LIndex]));
    end;
    LResp.Add('branches', LArr);
    SendJson(AResponse, 200, LResp.AsJSON);
  finally
    LResp.Free;
  end;
end;

procedure TMuseServiceHttpHandler.HandleGetBranch(
  const ARequest: TFPHTTPConnectionRequest;
  const AResponse: TFPHTTPConnectionResponse);
var
  LBody: TJSONObject;
  LBodyObj: TObject;
  LBranch: TServiceBranchInfo;
  LBranchId: String;
  LError: String;
  LResp: TJSONObject;
  LStatus: TServiceStatus;
  LToken: String;
begin
  if not ParseBodyObject(ARequest, AResponse, LBodyObj) then
  begin
    Exit;
  end;
  LBody := TJSONObject(LBodyObj);
  try
    if not JsonGetString(LBody, 'branch_id', LBranchId) then
    begin
      SendError(AResponse, ssInvalidRequest, 'branch_id is required');
      Exit;
    end;
    LToken := ExtractBearerToken(ARequest.Authorization);
    FLock.Acquire;
    try
      LStatus := FService.GetBranch(LToken, LBranchId, LBranch, LError);
    finally
      FLock.Release;
    end;
    if LStatus <> ssOk then
    begin
      SendError(AResponse, LStatus, LError);
      Exit;
    end;
    LResp := TJSONObject.Create;
    try
      LResp.Add('status', ServiceStatusName(LStatus));
      LResp.Add('error', '');
      LResp.Add('branch', BranchToJson(LBranch));
      SendJson(AResponse, 200, LResp.AsJSON);
    finally
      LResp.Free;
    end;
  finally
    LBody.Free;
  end;
end;

procedure TMuseServiceHttpHandler.HandleListBranchTurns(
  const ARequest: TFPHTTPConnectionRequest;
  const AResponse: TFPHTTPConnectionResponse);
var
  LArr: TJSONArray;
  LBody: TJSONObject;
  LBodyObj: TObject;
  LBranchId: String;
  LError: String;
  LIndex: Integer;
  LResp: TJSONObject;
  LStatus: TServiceStatus;
  LToken: String;
  LTurns: TServiceTurnInfos;
begin
  if not ParseBodyObject(ARequest, AResponse, LBodyObj) then
  begin
    Exit;
  end;
  LBody := TJSONObject(LBodyObj);
  try
    if not JsonGetString(LBody, 'branch_id', LBranchId) then
    begin
      SendError(AResponse, ssInvalidRequest, 'branch_id is required');
      Exit;
    end;
    LToken := ExtractBearerToken(ARequest.Authorization);
    FLock.Acquire;
    try
      LStatus := FService.ListBranchTurns(LToken, LBranchId, LTurns, LError);
    finally
      FLock.Release;
    end;
    if LStatus <> ssOk then
    begin
      SendError(AResponse, LStatus, LError);
      Exit;
    end;
    LResp := TJSONObject.Create;
    try
      LResp.Add('status', ServiceStatusName(LStatus));
      LResp.Add('error', '');
      LArr := TJSONArray.Create;
      for LIndex := 0 to High(LTurns) do
      begin
        LArr.Add(TurnToJson(LTurns[LIndex]));
      end;
      LResp.Add('turns', LArr);
      SendJson(AResponse, 200, LResp.AsJSON);
    finally
      LResp.Free;
    end;
  finally
    LBody.Free;
  end;
end;

procedure TMuseServiceHttpHandler.HandleGetTurn(
  const ARequest: TFPHTTPConnectionRequest;
  const AResponse: TFPHTTPConnectionResponse);
var
  LBody: TJSONObject;
  LBodyObj: TObject;
  LError: String;
  LResp: TJSONObject;
  LStatus: TServiceStatus;
  LToken: String;
  LTurn: TServiceTurnInfo;
  LTurnId: String;
begin
  if not ParseBodyObject(ARequest, AResponse, LBodyObj) then
  begin
    Exit;
  end;
  LBody := TJSONObject(LBodyObj);
  try
    if not JsonGetString(LBody, 'turn_id', LTurnId) then
    begin
      SendError(AResponse, ssInvalidRequest, 'turn_id is required');
      Exit;
    end;
    LToken := ExtractBearerToken(ARequest.Authorization);
    FLock.Acquire;
    try
      LStatus := FService.GetTurn(LToken, LTurnId, LTurn, LError);
    finally
      FLock.Release;
    end;
    if LStatus <> ssOk then
    begin
      SendError(AResponse, LStatus, LError);
      Exit;
    end;
    LResp := TJSONObject.Create;
    try
      LResp.Add('status', ServiceStatusName(LStatus));
      LResp.Add('error', '');
      LResp.Add('turn', TurnToJson(LTurn));
      SendJson(AResponse, 200, LResp.AsJSON);
    finally
      LResp.Free;
    end;
  finally
    LBody.Free;
  end;
end;

procedure TMuseServiceHttpHandler.HandleGenerate(
  const ARequest: TFPHTTPConnectionRequest;
  const AResponse: TFPHTTPConnectionResponse);
var
  LBody: TJSONObject;
  LBodyObj: TObject;
  LBytes: TBytes;
  LDeclaredLength: Int64;
  LGenReq: TServiceGenerateRequest;
  LGenResp: TServiceGenerateResponse;
  LOptsObj: TJSONObject;
  LPayloadB64: String;
  LResp: TJSONObject;
  LStatus: TServiceStatus;
  LToken: String;
begin
  if not ParseBodyObject(ARequest, AResponse, LBodyObj) then
  begin
    Exit;
  end;
  LBody := TJSONObject(LBodyObj);
  try
    if (not JsonGetInt64(LBody, 'byte_length', LDeclaredLength)) or
        (LDeclaredLength < 0) then
    begin
      SendError(AResponse, ssInvalidRequest,
        'Nonnegative integer byte_length is required');
      Exit;
    end;
    if not JsonGetString(LBody, 'payload_base64', LPayloadB64) then
    begin
      SendError(AResponse, ssInvalidRequest,
        'String payload_base64 is required');
      Exit;
    end;
    if not DecodeWireBase64(LPayloadB64, LBytes) then
    begin
      SendError(AResponse, ssInvalidRequest,
        'payload_base64 is not valid base64');
      Exit;
    end;
    if Int64(Length(LBytes)) <> LDeclaredLength then
    begin
      SendError(AResponse, ssInvalidRequest,
        'Declared byte_length disagrees with decoded payload length');
      Exit;
    end;

    LGenReq := Default(TServiceGenerateRequest);
    LGenReq.BranchId := JsonOptString(LBody, 'branch_id', '');
    LGenReq.ParentTurnId := JsonOptString(LBody, 'parent_turn_id', '');
    LGenReq.ParentGraphRef := JsonOptString(LBody, 'parent_graph_ref', '');
    LGenReq.RequestId := JsonOptString(LBody, 'request_id', '');
    LGenReq.ModelId := JsonOptString(LBody, 'model_id', '');
    LGenReq.RevisionId := JsonOptString(LBody, 'revision_id', '');
    LGenReq.DeclaredByteLength := LDeclaredLength;
    LGenReq.PromptBytes := BytesToRaw(LBytes);
    LGenReq.RebindOnly := JsonOptBool(LBody, 'rebind_only', False);
    LGenReq.UseOptions := JsonOptBool(LBody, 'use_options', False);
    LOptsObj := JsonOptObject(LBody, 'options');
    if LOptsObj <> nil then
    begin
      JsonToOptions(LOptsObj, LGenReq.Options);
      if LBody.Find('use_options') = nil then
      begin
        LGenReq.UseOptions := True;
      end;
    end
    else
    begin
      LGenReq.Options := DefaultGenerationOptions;
    end;

    LToken := ExtractBearerToken(ARequest.Authorization);
    FLock.Acquire;
    try
      LStatus := FService.GenerateTurn(LToken, LGenReq, LGenResp);
    finally
      FLock.Release;
    end;
    LResp := GenerateResponseToJson(LStatus, LGenResp);
    try
      SendJson(AResponse, ServiceHttpCodeForStatus(LStatus), LResp.AsJSON);
    finally
      LResp.Free;
    end;
  finally
    LBody.Free;
  end;
end;

procedure TMuseServiceHttpHandler.HandleImportCheckpoint(
  const ARequest: TFPHTTPConnectionRequest;
  const AResponse: TFPHTTPConnectionResponse);
var
  LBody: TJSONObject;
  LBodyObj: TObject;
  LBranchId: String;
  LBytes: TBytes;
  LDeclaredLength: Int64;
  LError: String;
  LModelId: String;
  LResp: TJSONObject;
  LSnapB64: String;
  LStatus: TServiceStatus;
  LToken: String;
  LTurn: TServiceTurnInfo;
begin
  if not ParseBodyObject(ARequest, AResponse, LBodyObj) then
  begin
    Exit;
  end;
  LBody := TJSONObject(LBodyObj);
  try
    if (not JsonGetInt64(LBody, 'byte_length', LDeclaredLength)) or
        (LDeclaredLength < 0) then
    begin
      SendError(AResponse, ssInvalidRequest,
        'Nonnegative integer byte_length is required');
      Exit;
    end;
    if not JsonGetString(LBody, 'snapshot_base64', LSnapB64) then
    begin
      SendError(AResponse, ssInvalidRequest,
        'String snapshot_base64 is required');
      Exit;
    end;
    if not DecodeWireBase64(LSnapB64, LBytes) then
    begin
      SendError(AResponse, ssInvalidRequest,
        'snapshot_base64 is not valid base64');
      Exit;
    end;
    if Int64(Length(LBytes)) <> LDeclaredLength then
    begin
      SendError(AResponse, ssInvalidRequest,
        'Declared byte_length disagrees with decoded snapshot length');
      Exit;
    end;
    LModelId := JsonOptString(LBody, 'model_id', '');
    LBranchId := JsonOptString(LBody, 'branch_id', '');
    LToken := ExtractBearerToken(ARequest.Authorization);
    FLock.Acquire;
    try
      LStatus := FService.ImportCheckpoint(LToken, LModelId, LBranchId,
        LBytes, LTurn, LError);
    finally
      FLock.Release;
    end;
    if LStatus <> ssOk then
    begin
      SendError(AResponse, LStatus, LError);
      Exit;
    end;
    LResp := TJSONObject.Create;
    try
      LResp.Add('status', ServiceStatusName(LStatus));
      LResp.Add('error', '');
      LResp.Add('turn', TurnToJson(LTurn));
      SendJson(AResponse, 200, LResp.AsJSON);
    finally
      LResp.Free;
    end;
  finally
    LBody.Free;
  end;
end;

procedure TMuseServiceHttpHandler.HandleExportCheckpoint(
  const ARequest: TFPHTTPConnectionRequest;
  const AResponse: TFPHTTPConnectionResponse);
var
  LBody: TJSONObject;
  LBodyObj: TObject;
  LBytes: TBytes;
  LError: String;
  LGraphRef: String;
  LReference: String;
  LResp: TJSONObject;
  LStatus: TServiceStatus;
  LToken: String;
  LTurnId: String;
  LVersion: Integer;
begin
  if not ParseBodyObject(ARequest, AResponse, LBodyObj) then
  begin
    Exit;
  end;
  LBody := TJSONObject(LBodyObj);
  try
    LTurnId := JsonOptString(LBody, 'turn_id', '');
    LGraphRef := JsonOptString(LBody, 'graph_ref', '');
    if (LTurnId = '') and (LGraphRef = '') then
    begin
      SendError(AResponse, ssInvalidRequest,
        'turn_id or graph_ref is required');
      Exit;
    end;
    LToken := ExtractBearerToken(ARequest.Authorization);
    FLock.Acquire;
    try
      if LTurnId <> '' then
      begin
        LStatus := FService.ExportCheckpoint(LToken, LTurnId, LBytes,
          LVersion, LReference, LError);
      end
      else
      begin
        LStatus := FService.ExportCheckpointByRef(LToken, LGraphRef, LBytes,
          LVersion, LReference, LError);
      end;
    finally
      FLock.Release;
    end;
    if LStatus <> ssOk then
    begin
      SendError(AResponse, LStatus, LError);
      Exit;
    end;
    LResp := TJSONObject.Create;
    try
      LResp.Add('status', ServiceStatusName(LStatus));
      LResp.Add('error', '');
      LResp.Add('version', LVersion);
      LResp.Add('reference', LReference);
      LResp.Add('byte_length', Int64(Length(LBytes)));
      LResp.Add('snapshot_base64', EncodeWireBase64(LBytes));
      SendJson(AResponse, 200, LResp.AsJSON);
    finally
      LResp.Free;
    end;
  finally
    LBody.Free;
  end;
end;

procedure TMuseServiceHttpHandler.HandleRecoverOrphanPin(
  const ARequest: TFPHTTPConnectionRequest;
  const AResponse: TFPHTTPConnectionResponse);
var
  LBody: TJSONObject;
  LBodyObj: TObject;
  LError: String;
  LModelId: String;
  LOutcome: TArgoRecoveryOutcome;
  LPinToken: String;
  LReason: String;
  LResp: TJSONObject;
  LStatus: TServiceStatus;
  LToken: String;
begin
  if not ParseBodyObject(ARequest, AResponse, LBodyObj) then
  begin
    Exit;
  end;
  LBody := TJSONObject(LBodyObj);
  try
    if (not JsonGetString(LBody, 'model_id', LModelId)) or
        (not JsonGetString(LBody, 'pin_token', LPinToken)) then
    begin
      SendError(AResponse, ssInvalidRequest,
        'model_id and pin_token are required');
      Exit;
    end;
    LReason := JsonOptString(LBody, 'reason', '');
    LToken := ExtractBearerToken(ARequest.Authorization);
    FLock.Acquire;
    try
      LStatus := FService.RecoverOrphanPin(LToken, LModelId, LPinToken,
        LReason, LOutcome, LError);
    finally
      FLock.Release;
    end;
    LResp := TJSONObject.Create;
    try
      LResp.Add('status', ServiceStatusName(LStatus));
      LResp.Add('error', LError);
      LResp.Add('outcome', ArgoRecoveryOutcomeName(LOutcome));
      SendJson(AResponse, ServiceHttpCodeForStatus(LStatus), LResp.AsJSON);
    finally
      LResp.Free;
    end;
  finally
    LBody.Free;
  end;
end;

procedure TMuseServiceHttpHandler.HandleRequest(ASender: TObject;
  var ARequest: TFPHTTPConnectionRequest;
  var AResponse: TFPHTTPConnectionResponse);
var
  LMethod: String;
  LPath: String;
begin
  if ASender = nil then
  begin
    { Keep parameter referenced without altering handler behavior. }
  end;
  try
    AResponse.CacheControl := 'no-store';
    if ARequest.GetCustomHeader(MuseServiceHeaderProtocol) <>
        IntToStr(MuseServiceProtocolVersion) then
    begin
      SendError(AResponse, ssInvalidRequest, 'Unsupported service protocol');
      Exit;
    end;
    LMethod := ARequest.Method;
    LPath := ARequest.PathInfo;
    if (LMethod = 'GET') and (LPath = '/v1/health') then
    begin
      HandleHealth(AResponse);
    end
    else if (LMethod = 'POST') and (LPath = '/v1/bootstrap-admin') then
    begin
      HandleBootstrapAdmin(ARequest, AResponse);
    end
    else if (LMethod = 'POST') and (LPath = '/v1/auth/sign-in') then
    begin
      HandleSignIn(ARequest, AResponse);
    end
    else if (LMethod = 'POST') and (LPath = '/v1/auth/sign-out') then
    begin
      HandleSignOut(ARequest, AResponse);
    end
    else if (LMethod = 'GET') and (LPath = '/v1/auth/me') then
    begin
      HandleMe(ARequest, AResponse);
    end
    else if (LMethod = 'POST') and (LPath = '/v1/admin/accounts') then
    begin
      HandleCreateAccount(ARequest, AResponse);
    end
    else if (LMethod = 'GET') and (LPath = '/v1/admin/accounts') then
    begin
      HandleListAccounts(ARequest, AResponse);
    end
    else if (LMethod = 'POST') and
        (LPath = '/v1/admin/accounts/reset-password') then
    begin
      HandleResetPassword(ARequest, AResponse);
    end
    else if (LMethod = 'POST') and (LPath = '/v1/admin/accounts/role') then
    begin
      HandleSetAccountRole(ARequest, AResponse);
    end
    else if (LMethod = 'POST') and
        (LPath = '/v1/admin/accounts/enabled') then
    begin
      HandleSetAccountEnabled(ARequest, AResponse);
    end
    else if (LMethod = 'POST') and (LPath = '/v1/admin/models') then
    begin
      HandleRegisterModel(ARequest, AResponse);
    end
    else if (LMethod = 'POST') and (LPath = '/v1/admin/pins/recover') then
    begin
      HandleRecoverOrphanPin(ARequest, AResponse);
    end
    else if (LMethod = 'GET') and (LPath = '/v1/models') then
    begin
      HandleListModels(ARequest, AResponse);
    end
    else if (LMethod = 'POST') and (LPath = '/v1/branches') then
    begin
      HandleCreateBranch(ARequest, AResponse);
    end
    else if (LMethod = 'GET') and (LPath = '/v1/branches') then
    begin
      HandleListBranches(ARequest, AResponse);
    end
    else if (LMethod = 'POST') and (LPath = '/v1/branches/get') then
    begin
      HandleGetBranch(ARequest, AResponse);
    end
    else if (LMethod = 'POST') and (LPath = '/v1/branches/turns') then
    begin
      HandleListBranchTurns(ARequest, AResponse);
    end
    else if (LMethod = 'POST') and (LPath = '/v1/turns/get') then
    begin
      HandleGetTurn(ARequest, AResponse);
    end
    else if (LMethod = 'POST') and (LPath = '/v1/generate') then
    begin
      HandleGenerate(ARequest, AResponse);
    end
    else if (LMethod = 'POST') and (LPath = '/v1/checkpoints/import') then
    begin
      HandleImportCheckpoint(ARequest, AResponse);
    end
    else if (LMethod = 'POST') and (LPath = '/v1/checkpoints/export') then
    begin
      HandleExportCheckpoint(ARequest, AResponse);
    end
    else
    begin
      SendError(AResponse, ssNotFound, 'Unknown service endpoint');
    end;
  except
    on Exception do
    begin
      SendError(AResponse, ssInternalError, 'Internal service error');
    end;
  end;
end;

{ TMuseServiceHttpServer }

constructor TMuseServiceHttpServer.Create(const AService: TMuseService;
  const APort: Word; const AOwnsService: Boolean);
begin
  inherited Create;
  if APort = 0 then
  begin
    raise EArgumentException.Create('Service HTTP port must be positive');
  end;
  FPort := APort;
  FActive := False;
  FHandler := TMuseServiceHttpHandler.Create(AService, AOwnsService);
  FServer := nil;
  FThread := nil;
end;

destructor TMuseServiceHttpServer.Destroy;
begin
  Stop;
  FHandler.Free;
  inherited Destroy;
end;

function TMuseServiceHttpServer.GetBaseURL: String;
begin
  Result := 'http://127.0.0.1:' + IntToStr(FPort);
end;

function TMuseServiceHttpServer.GetService: TMuseService;
begin
  Result := FHandler.Service;
end;

function TMuseServiceHttpServer.Start(out AError: String;
  const ATimeoutMs: Integer): Boolean;
var
  LClient: TMuseServiceHttpClient;
  LDeadline: QWord;
  LHealthErr: String;
  LProtocol: Integer;
  LThread: TMuseServerThread;
begin
  AError := '';
  if FActive then
  begin
    Exit(True);
  end;
  FServer := TFPHTTPServer.Create(nil);
  FServer.Address := '127.0.0.1';
  FServer.Port := FPort;
  FServer.Threaded := True;
  FServer.AcceptIdleTimeout := 20;
  FServer.OnRequest := FHandler.HandleRequest;
  LThread := TMuseServerThread.Create(FServer);
  FThread := LThread;
  LClient := TMuseServiceHttpClient.Create(BaseURL);
  try
    LClient.ConnectTimeout := 300;
    LClient.IOTimeout := 1000;
    LDeadline := GetTickCount64 + QWord(Max(100, ATimeoutMs));
    repeat
      if LThread.Finished then
      begin
        if LThread.StartError <> '' then
        begin
          AError := LThread.StartError;
        end
        else
        begin
          AError := 'Muse HTTP server stopped before becoming ready';
        end;
        Stop;
        Exit(False);
      end;
      if LClient.Health(LProtocol, LHealthErr) and
          (LProtocol = MuseServiceProtocolVersion) then
      begin
        FActive := True;
        Exit(True);
      end;
      Sleep(15);
    until GetTickCount64 >= LDeadline;
    AError := 'Muse HTTP server did not become ready: ' + LHealthErr;
    Stop;
    Result := False;
  finally
    LClient.Free;
  end;
end;

procedure TMuseServiceHttpServer.Stop;
begin
  if FServer <> nil then
  begin
    try
      FServer.Active := False;
    except
      on Exception do
      begin
        { Ignore teardown socket errors during server stop. }
      end;
    end;
  end;
  if FThread <> nil then
  begin
    FThread.WaitFor;
    FThread.Free;
    FThread := nil;
  end;
  FServer.Free;
  FServer := nil;
  FActive := False;
end;

{ TMuseServiceHttpClient }

constructor TMuseServiceHttpClient.Create(const ABaseURL: String);
begin
  inherited Create;
  FBaseURL := ABaseURL;
  while (Length(FBaseURL) > 0) and (FBaseURL[Length(FBaseURL)] = '/') do
  begin
    Delete(FBaseURL, Length(FBaseURL), 1);
  end;
  FConnectTimeout := 3000;
  FIOTimeout := 15000;
  FMaxResponseBytes := MuseServiceMaxBodyBytes;
end;

procedure TMuseServiceHttpClient.ValidateConfiguration;
begin
  if not IsLoopbackURL(FBaseURL) then
  begin
    raise EArgumentException.Create(
      'Muse service client requires a loopback HTTP URL');
  end;
  if (FConnectTimeout < 1) or (FIOTimeout < 1) then
  begin
    raise EArgumentException.Create(
      'Muse service client timeouts must be positive');
  end;
  if (FMaxResponseBytes < 1024) or
      (FMaxResponseBytes > MuseServiceMaxBodyBytes) then
  begin
    raise EArgumentException.Create(
      'Muse service client response limit is invalid');
  end;
end;

function TMuseServiceHttpClient.RawJsonRequest(const AMethod, APath, AToken,
  ABodyJson: String; out AHttpCode: Integer;
  out AResponseBody, AError: String): Boolean;
var
  LBodyRaw: RawByteString;
  LClient: TFPHTTPClient;
  LReqStream: TMemoryStream;
  LRespRaw: RawByteString;
  LRespStream: TBoundedResponseStream;
begin
  Result := False;
  AHttpCode := 0;
  AResponseBody := '';
  AError := '';
  ValidateConfiguration;
  LClient := TMuseHttpClient.Create(nil);
  LReqStream := nil;
  LRespStream := TBoundedResponseStream.Create;
  LRespStream.Limit := FMaxResponseBytes;
  try
    LClient.ConnectTimeout := FConnectTimeout;
    LClient.IOTimeout := FIOTimeout;
    LClient.AllowRedirect := False;
    LClient.AddHeader(MuseServiceHeaderProtocol,
      IntToStr(MuseServiceProtocolVersion));
    if AToken <> '' then
    begin
      LClient.AddHeader('Authorization', 'Bearer ' + AToken);
    end;
    if AMethod = 'POST' then
    begin
      LReqStream := TMemoryStream.Create;
      LBodyRaw := RawByteString(ABodyJson);
      if Length(LBodyRaw) > 0 then
      begin
        LReqStream.WriteBuffer(LBodyRaw[1], Length(LBodyRaw));
      end;
      LReqStream.Position := 0;
      LClient.RequestBody := LReqStream;
      LClient.AddHeader('Content-Type', 'application/json; charset=utf-8');
    end;
    try
      LClient.HTTPMethod(AMethod, FBaseURL + APath, LRespStream,
        [200, 400, 401, 403, 404, 409, 413, 422, 500, 503]);
      AHttpCode := LClient.ResponseStatusCode;
      SetLength(LRespRaw, Integer(LRespStream.Size));
      if LRespStream.Size > 0 then
      begin
        Move(LRespStream.Memory^, LRespRaw[1], Integer(LRespStream.Size));
      end;
      AResponseBody := String(LRespRaw);
      Result := True;
    except
      on LException: Exception do
      begin
        AError := LException.Message;
      end;
    end;
  finally
    LRespStream.Free;
    LReqStream.Free;
    LClient.Free;
  end;
end;

function TMuseServiceHttpClient.JsonRequest(const AMethod, APath, AToken,
  ABodyJson: String; out AHttpCode: Integer; out AStatus: TServiceStatus;
  out ARootObj: TObject; out AError: String): Boolean;
var
  LData: TJSONData;
  LObj: TJSONObject;
  LRespBody: String;
  LStatusText: String;
begin
  ARootObj := nil;
  AStatus := ssUnavailable;
  Result := RawJsonRequest(AMethod, APath, AToken, ABodyJson, AHttpCode,
    LRespBody, AError);
  if not Result then
  begin
    Exit(False);
  end;
  try
    LData := GetJSON(LRespBody);
  except
    on Exception do
    begin
      AStatus := StatusForHttpCode(AHttpCode);
      AError := 'Service returned malformed JSON';
      Exit(False);
    end;
  end;
  if (LData = nil) or (LData.JSONType <> jtObject) then
  begin
    LData.Free;
    AStatus := StatusForHttpCode(AHttpCode);
    AError := 'Service response was not a JSON object';
    Exit(False);
  end;
  LObj := TJSONObject(LData);
  if JsonGetString(LObj, 'status', LStatusText) then
  begin
    if not TryParseServiceStatus(LStatusText, AStatus) then
    begin
      AStatus := StatusForHttpCode(AHttpCode);
    end;
  end
  else
  begin
    AStatus := StatusForHttpCode(AHttpCode);
  end;
  AError := JsonOptString(LObj, 'error', '');
  ARootObj := LObj;
  Result := True;
end;

function TMuseServiceHttpClient.Health(out AProtocol: Integer;
  out AError: String): Boolean;
var
  LCode: Integer;
  LObj: TJSONObject;
  LRootObj: TObject;
  LStatus: TServiceStatus;
begin
  AProtocol := 0;
  if not JsonRequest('GET', '/v1/health', '', '', LCode, LStatus, LRootObj,
      AError) then
  begin
    Exit(False);
  end;
  LObj := TJSONObject(LRootObj);
  try
    AProtocol := JsonOptInt(LObj, 'protocol', 0);
    Result := (LCode = 200) and (LStatus = ssOk);
  finally
    LObj.Free;
  end;
end;

function TMuseServiceHttpClient.BootstrapAdmin(const AUsername,
  APassword: String; out AAccount: TServiceAccountInfo;
  out AError: String): TServiceStatus;
var
  LCode: Integer;
  LObj: TJSONObject;
  LReq: TJSONObject;
  LRootObj: TObject;
begin
  AAccount := Default(TServiceAccountInfo);
  LReq := TJSONObject.Create;
  try
    LReq.Add('username', AUsername);
    LReq.Add('password', APassword);
    if not JsonRequest('POST', '/v1/bootstrap-admin', '', LReq.AsJSON, LCode,
        Result, LRootObj, AError) then
    begin
      Exit;
    end;
  finally
    LReq.Free;
  end;
  LObj := TJSONObject(LRootObj);
  try
    if Result = ssOk then
    begin
      if not JsonToAccount(JsonOptObject(LObj, 'account'), AAccount) then
      begin
        AError := 'Invalid account payload in bootstrap response';
        Result := ssInternalError;
      end;
    end;
  finally
    LObj.Free;
  end;
end;

function TMuseServiceHttpClient.SignIn(const AUsername, APassword: String;
  out AToken: String; out AAccount: TServiceAccountInfo;
  out AError: String): TServiceStatus;
var
  LCode: Integer;
  LObj: TJSONObject;
  LReq: TJSONObject;
  LRootObj: TObject;
begin
  AToken := '';
  AAccount := Default(TServiceAccountInfo);
  LReq := TJSONObject.Create;
  try
    LReq.Add('username', AUsername);
    LReq.Add('password', APassword);
    if not JsonRequest('POST', '/v1/auth/sign-in', '', LReq.AsJSON, LCode,
        Result, LRootObj, AError) then
    begin
      Exit;
    end;
  finally
    LReq.Free;
  end;
  LObj := TJSONObject(LRootObj);
  try
    if Result = ssOk then
    begin
      AToken := JsonOptString(LObj, 'token', '');
      if (AToken = '') or
          (not JsonToAccount(JsonOptObject(LObj, 'account'), AAccount)) then
      begin
        AToken := '';
        AError := 'Invalid sign-in response payload';
        Result := ssInternalError;
      end;
    end;
  finally
    LObj.Free;
  end;
end;

function TMuseServiceHttpClient.SignOut(const AToken: String;
  out AError: String): TServiceStatus;
var
  LCode: Integer;
  LRootObj: TObject;
begin
  if not JsonRequest('POST', '/v1/auth/sign-out', AToken, '{}', LCode,
      Result, LRootObj, AError) then
  begin
    Exit;
  end;
  LRootObj.Free;
end;

function TMuseServiceHttpClient.CurrentAccount(const AToken: String;
  out AAccount: TServiceAccountInfo; out AError: String): TServiceStatus;
var
  LCode: Integer;
  LObj: TJSONObject;
  LRootObj: TObject;
begin
  AAccount := Default(TServiceAccountInfo);
  if not JsonRequest('GET', '/v1/auth/me', AToken, '', LCode, Result,
      LRootObj, AError) then
  begin
    Exit;
  end;
  LObj := TJSONObject(LRootObj);
  try
    if Result = ssOk then
    begin
      if not JsonToAccount(JsonOptObject(LObj, 'account'), AAccount) then
      begin
        AError := 'Invalid account payload in /v1/auth/me';
        Result := ssInternalError;
      end;
    end;
  finally
    LObj.Free;
  end;
end;

function TMuseServiceHttpClient.CreateAccount(const AAdminToken, AUsername,
  APassword: String; const ARole: TServiceRole;
  out AAccount: TServiceAccountInfo; out AError: String): TServiceStatus;
var
  LCode: Integer;
  LObj: TJSONObject;
  LReq: TJSONObject;
  LRootObj: TObject;
begin
  AAccount := Default(TServiceAccountInfo);
  LReq := TJSONObject.Create;
  try
    LReq.Add('username', AUsername);
    LReq.Add('password', APassword);
    LReq.Add('role', ServiceRoleName(ARole));
    if not JsonRequest('POST', '/v1/admin/accounts', AAdminToken, LReq.AsJSON,
        LCode, Result, LRootObj, AError) then
    begin
      Exit;
    end;
  finally
    LReq.Free;
  end;
  LObj := TJSONObject(LRootObj);
  try
    if Result = ssOk then
    begin
      if not JsonToAccount(JsonOptObject(LObj, 'account'), AAccount) then
      begin
        AError := 'Invalid account payload in create-account response';
        Result := ssInternalError;
      end;
    end;
  finally
    LObj.Free;
  end;
end;

function TMuseServiceHttpClient.ResetPassword(const AAdminToken,
  ATargetUsername, ANewPassword: String; out AError: String): TServiceStatus;
var
  LCode: Integer;
  LReq: TJSONObject;
  LRootObj: TObject;
begin
  LReq := TJSONObject.Create;
  try
    LReq.Add('username', ATargetUsername);
    LReq.Add('new_password', ANewPassword);
    if not JsonRequest('POST', '/v1/admin/accounts/reset-password',
        AAdminToken, LReq.AsJSON, LCode, Result, LRootObj, AError) then
    begin
      Exit;
    end;
  finally
    LReq.Free;
  end;
  LRootObj.Free;
end;

function TMuseServiceHttpClient.SetAccountRole(const AAdminToken,
  ATargetUsername: String; const ANewRole: TServiceRole;
  out AError: String): TServiceStatus;
var
  LCode: Integer;
  LReq: TJSONObject;
  LRootObj: TObject;
begin
  LReq := TJSONObject.Create;
  try
    LReq.Add('username', ATargetUsername);
    LReq.Add('role', ServiceRoleName(ANewRole));
    if not JsonRequest('POST', '/v1/admin/accounts/role', AAdminToken,
        LReq.AsJSON, LCode, Result, LRootObj, AError) then
    begin
      Exit;
    end;
  finally
    LReq.Free;
  end;
  LRootObj.Free;
end;

function TMuseServiceHttpClient.SetAccountEnabled(const AAdminToken,
  ATargetUsername: String; const AEnabled: Boolean;
  out AError: String): TServiceStatus;
var
  LCode: Integer;
  LReq: TJSONObject;
  LRootObj: TObject;
begin
  LReq := TJSONObject.Create;
  try
    LReq.Add('username', ATargetUsername);
    LReq.Add('enabled', AEnabled);
    if not JsonRequest('POST', '/v1/admin/accounts/enabled', AAdminToken,
        LReq.AsJSON, LCode, Result, LRootObj, AError) then
    begin
      Exit;
    end;
  finally
    LReq.Free;
  end;
  LRootObj.Free;
end;

function TMuseServiceHttpClient.ListAccounts(const AAdminToken: String;
  out AAccounts: TServiceAccountInfos; out AError: String): TServiceStatus;
var
  LArr: TJSONArray;
  LCode: Integer;
  LIndex: Integer;
  LObj: TJSONObject;
  LRootObj: TObject;
begin
  AAccounts := nil;
  if not JsonRequest('GET', '/v1/admin/accounts', AAdminToken, '', LCode,
      Result, LRootObj, AError) then
  begin
    Exit;
  end;
  LObj := TJSONObject(LRootObj);
  try
    if Result = ssOk then
    begin
      LArr := JsonOptArray(LObj, 'accounts');
      if LArr <> nil then
      begin
        SetLength(AAccounts, LArr.Count);
        for LIndex := 0 to LArr.Count - 1 do
        begin
          if (LArr.Items[LIndex].JSONType <> jtObject) or
              (not JsonToAccount(TJSONObject(LArr.Items[LIndex]),
              AAccounts[LIndex])) then
          begin
            AAccounts := nil;
            AError := 'Invalid account list entry';
            Exit(ssInternalError);
          end;
        end;
      end;
    end;
  finally
    LObj.Free;
  end;
end;

function TMuseServiceHttpClient.RegisterModel(const AAdminToken, AModelId,
  AManagerRoot, AArgoRoot: String; out AError: String): TServiceStatus;
var
  LCode: Integer;
  LReq: TJSONObject;
  LRootObj: TObject;
begin
  LReq := TJSONObject.Create;
  try
    LReq.Add('model_id', AModelId);
    LReq.Add('manager_root', AManagerRoot);
    LReq.Add('argo_root', AArgoRoot);
    if not JsonRequest('POST', '/v1/admin/models', AAdminToken, LReq.AsJSON,
        LCode, Result, LRootObj, AError) then
    begin
      Exit;
    end;
  finally
    LReq.Free;
  end;
  LRootObj.Free;
end;

function TMuseServiceHttpClient.ListModels(const AToken: String;
  out AModels: TServiceModelInfos; out AError: String): TServiceStatus;
var
  LArr: TJSONArray;
  LCode: Integer;
  LIndex: Integer;
  LObj: TJSONObject;
  LRootObj: TObject;
begin
  AModels := nil;
  if not JsonRequest('GET', '/v1/models', AToken, '', LCode, Result,
      LRootObj, AError) then
  begin
    Exit;
  end;
  LObj := TJSONObject(LRootObj);
  try
    if Result = ssOk then
    begin
      LArr := JsonOptArray(LObj, 'models');
      if LArr <> nil then
      begin
        SetLength(AModels, LArr.Count);
        for LIndex := 0 to LArr.Count - 1 do
        begin
          if (LArr.Items[LIndex].JSONType <> jtObject) or
              (not JsonToModel(TJSONObject(LArr.Items[LIndex]),
              AModels[LIndex])) then
          begin
            AModels := nil;
            AError := 'Invalid model list entry';
            Exit(ssInternalError);
          end;
        end;
      end;
    end;
  finally
    LObj.Free;
  end;
end;

function TMuseServiceHttpClient.CreateBranch(const AToken, AModelId,
  ARevisionId: String; out ABranch: TServiceBranchInfo;
  out AError: String): TServiceStatus;
var
  LCode: Integer;
  LObj: TJSONObject;
  LReq: TJSONObject;
  LRootObj: TObject;
begin
  ABranch := Default(TServiceBranchInfo);
  LReq := TJSONObject.Create;
  try
    LReq.Add('model_id', AModelId);
    LReq.Add('revision_id', ARevisionId);
    if not JsonRequest('POST', '/v1/branches', AToken, LReq.AsJSON, LCode,
        Result, LRootObj, AError) then
    begin
      Exit;
    end;
  finally
    LReq.Free;
  end;
  LObj := TJSONObject(LRootObj);
  try
    if Result = ssOk then
    begin
      if not JsonToBranch(JsonOptObject(LObj, 'branch'), ABranch) then
      begin
        AError := 'Invalid branch payload';
        Result := ssInternalError;
      end;
    end;
  finally
    LObj.Free;
  end;
end;

function TMuseServiceHttpClient.ListBranches(const AToken: String;
  out ABranches: TServiceBranchInfos; out AError: String): TServiceStatus;
var
  LArr: TJSONArray;
  LCode: Integer;
  LIndex: Integer;
  LObj: TJSONObject;
  LRootObj: TObject;
begin
  ABranches := nil;
  if not JsonRequest('GET', '/v1/branches', AToken, '', LCode, Result,
      LRootObj, AError) then
  begin
    Exit;
  end;
  LObj := TJSONObject(LRootObj);
  try
    if Result = ssOk then
    begin
      LArr := JsonOptArray(LObj, 'branches');
      if LArr <> nil then
      begin
        SetLength(ABranches, LArr.Count);
        for LIndex := 0 to LArr.Count - 1 do
        begin
          if (LArr.Items[LIndex].JSONType <> jtObject) or
              (not JsonToBranch(TJSONObject(LArr.Items[LIndex]),
              ABranches[LIndex])) then
          begin
            ABranches := nil;
            AError := 'Invalid branch list entry';
            Exit(ssInternalError);
          end;
        end;
      end;
    end;
  finally
    LObj.Free;
  end;
end;

function TMuseServiceHttpClient.GetBranch(const AToken, ABranchId: String;
  out ABranch: TServiceBranchInfo; out AError: String): TServiceStatus;
var
  LCode: Integer;
  LObj: TJSONObject;
  LReq: TJSONObject;
  LRootObj: TObject;
begin
  ABranch := Default(TServiceBranchInfo);
  LReq := TJSONObject.Create;
  try
    LReq.Add('branch_id', ABranchId);
    if not JsonRequest('POST', '/v1/branches/get', AToken, LReq.AsJSON,
        LCode, Result, LRootObj, AError) then
    begin
      Exit;
    end;
  finally
    LReq.Free;
  end;
  LObj := TJSONObject(LRootObj);
  try
    if Result = ssOk then
    begin
      if not JsonToBranch(JsonOptObject(LObj, 'branch'), ABranch) then
      begin
        AError := 'Invalid branch payload';
        Result := ssInternalError;
      end;
    end;
  finally
    LObj.Free;
  end;
end;

function TMuseServiceHttpClient.GetTurn(const AToken, ATurnId: String;
  out ATurn: TServiceTurnInfo; out AError: String): TServiceStatus;
var
  LCode: Integer;
  LObj: TJSONObject;
  LReq: TJSONObject;
  LRootObj: TObject;
begin
  ATurn := Default(TServiceTurnInfo);
  LReq := TJSONObject.Create;
  try
    LReq.Add('turn_id', ATurnId);
    if not JsonRequest('POST', '/v1/turns/get', AToken, LReq.AsJSON, LCode,
        Result, LRootObj, AError) then
    begin
      Exit;
    end;
  finally
    LReq.Free;
  end;
  LObj := TJSONObject(LRootObj);
  try
    if Result = ssOk then
    begin
      if not JsonToTurn(JsonOptObject(LObj, 'turn'), ATurn) then
      begin
        AError := 'Invalid turn payload';
        Result := ssInternalError;
      end;
    end;
  finally
    LObj.Free;
  end;
end;

function TMuseServiceHttpClient.ListBranchTurns(const AToken,
  ABranchId: String; out ATurns: TServiceTurnInfos;
  out AError: String): TServiceStatus;
var
  LArr: TJSONArray;
  LCode: Integer;
  LIndex: Integer;
  LObj: TJSONObject;
  LReq: TJSONObject;
  LRootObj: TObject;
begin
  ATurns := nil;
  LReq := TJSONObject.Create;
  try
    LReq.Add('branch_id', ABranchId);
    if not JsonRequest('POST', '/v1/branches/turns', AToken, LReq.AsJSON,
        LCode, Result, LRootObj, AError) then
    begin
      Exit;
    end;
  finally
    LReq.Free;
  end;
  LObj := TJSONObject(LRootObj);
  try
    if Result = ssOk then
    begin
      LArr := JsonOptArray(LObj, 'turns');
      if LArr <> nil then
      begin
        SetLength(ATurns, LArr.Count);
        for LIndex := 0 to LArr.Count - 1 do
        begin
          if (LArr.Items[LIndex].JSONType <> jtObject) or
              (not JsonToTurn(TJSONObject(LArr.Items[LIndex]),
              ATurns[LIndex])) then
          begin
            ATurns := nil;
            AError := 'Invalid turn list entry';
            Exit(ssInternalError);
          end;
        end;
      end;
    end;
  finally
    LObj.Free;
  end;
end;

function TMuseServiceHttpClient.ImportCheckpoint(const AToken, AModelId,
  ABranchId: String; const ASnapshotBytes: TBytes;
  out ATurn: TServiceTurnInfo; out AError: String): TServiceStatus;
var
  LCode: Integer;
  LObj: TJSONObject;
  LReq: TJSONObject;
  LRootObj: TObject;
begin
  ATurn := Default(TServiceTurnInfo);
  LReq := TJSONObject.Create;
  try
    LReq.Add('model_id', AModelId);
    LReq.Add('branch_id', ABranchId);
    LReq.Add('byte_length', Int64(Length(ASnapshotBytes)));
    LReq.Add('snapshot_base64', EncodeWireBase64(ASnapshotBytes));
    if not JsonRequest('POST', '/v1/checkpoints/import', AToken, LReq.AsJSON,
        LCode, Result, LRootObj, AError) then
    begin
      Exit;
    end;
  finally
    LReq.Free;
  end;
  LObj := TJSONObject(LRootObj);
  try
    if Result = ssOk then
    begin
      if not JsonToTurn(JsonOptObject(LObj, 'turn'), ATurn) then
      begin
        AError := 'Invalid imported checkpoint turn payload';
        Result := ssInternalError;
      end;
    end;
  finally
    LObj.Free;
  end;
end;

function TMuseServiceHttpClient.ExportCheckpoint(const AToken,
  ATurnId: String; out ASnapshotBytes: TBytes; out AVersion: Integer;
  out AReference, AError: String): TServiceStatus;
var
  LCode: Integer;
  LDeclaredLen: Int64;
  LObj: TJSONObject;
  LReq: TJSONObject;
  LRootObj: TObject;
begin
  ASnapshotBytes := nil;
  AVersion := 0;
  AReference := '';
  LReq := TJSONObject.Create;
  try
    LReq.Add('turn_id', ATurnId);
    if not JsonRequest('POST', '/v1/checkpoints/export', AToken, LReq.AsJSON,
        LCode, Result, LRootObj, AError) then
    begin
      Exit;
    end;
  finally
    LReq.Free;
  end;
  LObj := TJSONObject(LRootObj);
  try
    if Result = ssOk then
    begin
      AVersion := JsonOptInt(LObj, 'version', 0);
      AReference := JsonOptString(LObj, 'reference', '');
      LDeclaredLen := JsonOptInt64(LObj, 'byte_length', -1);
      if (not DecodeWireBase64(JsonOptString(LObj, 'snapshot_base64', ''),
          ASnapshotBytes)) or (Int64(Length(ASnapshotBytes)) <> LDeclaredLen) then
      begin
        ASnapshotBytes := nil;
        AError := 'Exported checkpoint length mismatch';
        Result := ssInternalError;
      end;
    end;
  finally
    LObj.Free;
  end;
end;

function TMuseServiceHttpClient.ExportCheckpointByRef(const AToken,
  AGraphRef: String; out ASnapshotBytes: TBytes; out AVersion: Integer;
  out AReference, AError: String): TServiceStatus;
var
  LCode: Integer;
  LDeclaredLen: Int64;
  LObj: TJSONObject;
  LReq: TJSONObject;
  LRootObj: TObject;
begin
  ASnapshotBytes := nil;
  AVersion := 0;
  AReference := '';
  LReq := TJSONObject.Create;
  try
    LReq.Add('graph_ref', AGraphRef);
    if not JsonRequest('POST', '/v1/checkpoints/export', AToken, LReq.AsJSON,
        LCode, Result, LRootObj, AError) then
    begin
      Exit;
    end;
  finally
    LReq.Free;
  end;
  LObj := TJSONObject(LRootObj);
  try
    if Result = ssOk then
    begin
      AVersion := JsonOptInt(LObj, 'version', 0);
      AReference := JsonOptString(LObj, 'reference', '');
      LDeclaredLen := JsonOptInt64(LObj, 'byte_length', -1);
      if (not DecodeWireBase64(JsonOptString(LObj, 'snapshot_base64', ''),
          ASnapshotBytes)) or (Int64(Length(ASnapshotBytes)) <> LDeclaredLen) then
      begin
        ASnapshotBytes := nil;
        AError := 'Exported checkpoint length mismatch';
        Result := ssInternalError;
      end;
    end;
  finally
    LObj.Free;
  end;
end;

function TMuseServiceHttpClient.GenerateTurn(const AToken: String;
  const ARequest: TServiceGenerateRequest;
  out AResponse: TServiceGenerateResponse): TServiceStatus;
var
  LCode: Integer;
  LError: String;
  LObj: TJSONObject;
  LReq: TJSONObject;
  LRootObj: TObject;
begin
  AResponse := Default(TServiceGenerateResponse);
  LReq := TJSONObject.Create;
  try
    LReq.Add('branch_id', ARequest.BranchId);
    LReq.Add('parent_turn_id', ARequest.ParentTurnId);
    LReq.Add('parent_graph_ref', ARequest.ParentGraphRef);
    LReq.Add('request_id', ARequest.RequestId);
    LReq.Add('model_id', ARequest.ModelId);
    LReq.Add('revision_id', ARequest.RevisionId);
    LReq.Add('byte_length', ARequest.DeclaredByteLength);
    LReq.Add('payload_base64',
      EncodeWireBase64(RawToBytes(ARequest.PromptBytes)));
    LReq.Add('use_options', ARequest.UseOptions);
    LReq.Add('rebind_only', ARequest.RebindOnly);
    if ARequest.UseOptions then
    begin
      LReq.Add('options', OptionsToJson(ARequest.Options));
    end;
    if not JsonRequest('POST', '/v1/generate', AToken, LReq.AsJSON, LCode,
        Result, LRootObj, LError) then
    begin
      AResponse.ErrorMessage := LError;
      Exit;
    end;
  finally
    LReq.Free;
  end;
  LObj := TJSONObject(LRootObj);
  try
    if not JsonToGenerateResponse(LObj, AResponse) then
    begin
      AResponse := Default(TServiceGenerateResponse);
      AResponse.ErrorMessage := 'Malformed generation response payload';
      Result := ssInternalError;
    end
    else if (AResponse.ErrorMessage = '') and (LError <> '') then
    begin
      AResponse.ErrorMessage := LError;
    end;
  finally
    LObj.Free;
  end;
end;

function TMuseServiceHttpClient.RecoverOrphanPin(const AAdminToken, AModelId,
  APinToken, AReason: String; out AOutcome: TArgoRecoveryOutcome;
  out AError: String): TServiceStatus;
var
  LCode: Integer;
  LObj: TJSONObject;
  LReq: TJSONObject;
  LRootObj: TObject;
begin
  AOutcome := aroFailedBeforeRemoval;
  LReq := TJSONObject.Create;
  try
    LReq.Add('model_id', AModelId);
    LReq.Add('pin_token', APinToken);
    LReq.Add('reason', AReason);
    if not JsonRequest('POST', '/v1/admin/pins/recover', AAdminToken,
        LReq.AsJSON, LCode, Result, LRootObj, AError) then
    begin
      Exit;
    end;
  finally
    LReq.Free;
  end;
  LObj := TJSONObject(LRootObj);
  try
    if not TryParseArgoRecoveryOutcome(
        JsonOptString(LObj, 'outcome', 'failed_before_removal'), AOutcome) then
    begin
      AOutcome := aroFailedBeforeRemoval;
    end;
  finally
    LObj.Free;
  end;
end;

end.
