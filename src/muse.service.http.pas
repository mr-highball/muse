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
  muse.adaptive,
  muse.context,
  muse.generation,
  muse.lookup,
  muse.model,
  muse.revisions,
  muse.service,
  muse.service.themis,
  muse.service.store;

const
  MuseServiceProtocolVersion = 1;
  MuseServiceHeaderProtocol = 'X-Muse-Protocol';
  MuseServiceMaxBodyBytes = 32 * 1024 * 1024;
  MuseServiceMaxStaticBytes = 16 * 1024 * 1024;
  MuseServiceStaticCsp =
    'default-src ''self''; script-src ''self''; style-src ''self''; ' +
    'connect-src ''self''; object-src ''none''; base-uri ''none''';

type
  TMuseServiceHttpHandler = class
  private
    FLock: TCriticalSection;
    FMaxBodyBytes: Integer;
    FOwnsService: Boolean;
    FService: TMuseService;
    FWebRoot: String;
    procedure SetWebRoot(const AValue: String);
    function ExtractBearerToken(const AAuthorization: String): String;
    procedure SendJson(const AResponse: TFPHTTPConnectionResponse;
      const AHttpCode: Integer; const AJsonText: String);
    procedure SendError(const AResponse: TFPHTTPConnectionResponse;
      const AStatus: TServiceStatus; const AMessage: String);
    procedure SendStaticNotFound(const AResponse: TFPHTTPConnectionResponse);
    procedure HandleStaticAsset(const ARequest: TFPHTTPConnectionRequest;
      const AResponse: TFPHTTPConnectionResponse);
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
    procedure HandleRenameBranch(const ARequest: TFPHTTPConnectionRequest;
      const AResponse: TFPHTTPConnectionResponse; const ABranchId: String);
    procedure HandleArchiveBranch(const ARequest: TFPHTTPConnectionRequest;
      const AResponse: TFPHTTPConnectionResponse; const ABranchId: String);
    procedure HandleDeleteBranch(const ARequest: TFPHTTPConnectionRequest;
      const AResponse: TFPHTTPConnectionResponse; const ABranchId: String);
    procedure HandleExportTurnCheckpointGet(
      const ARequest: TFPHTTPConnectionRequest;
      const AResponse: TFPHTTPConnectionResponse; const ATurnId: String);
    procedure HandleForkBranch(const ARequest: TFPHTTPConnectionRequest;
      const AResponse: TFPHTTPConnectionResponse);
    procedure HandleCreateCollection(const ARequest: TFPHTTPConnectionRequest;
      const AResponse: TFPHTTPConnectionResponse);
    procedure HandleListCollections(const ARequest: TFPHTTPConnectionRequest;
      const AResponse: TFPHTTPConnectionResponse);
    procedure HandleGetCollection(const ARequest: TFPHTTPConnectionRequest;
      const AResponse: TFPHTTPConnectionResponse;
      const ACollectionId: String);
    procedure HandleStartSourceUpload(
      const ARequest: TFPHTTPConnectionRequest;
      const AResponse: TFPHTTPConnectionResponse;
      const ACollectionId: String);
    procedure HandleAppendSourceChunk(
      const ARequest: TFPHTTPConnectionRequest;
      const AResponse: TFPHTTPConnectionResponse;
      const ACollectionId, AUploadId: String);
    procedure HandleFinishSourceUpload(
      const ARequest: TFPHTTPConnectionRequest;
      const AResponse: TFPHTTPConnectionResponse;
      const ACollectionId, AUploadId: String);
    procedure HandleRemoveCollectionSource(
      const ARequest: TFPHTTPConnectionRequest;
      const AResponse: TFPHTTPConnectionResponse;
      const ACollectionId: String);
    procedure HandleDiffCollection(const ARequest: TFPHTTPConnectionRequest;
      const AResponse: TFPHTTPConnectionResponse;
      const ACollectionId: String);
    procedure HandleFreezeSelection(const ARequest: TFPHTTPConnectionRequest;
      const AResponse: TFPHTTPConnectionResponse;
      const ACollectionId: String);
    procedure HandleListSelections(const ARequest: TFPHTTPConnectionRequest;
      const AResponse: TFPHTTPConnectionResponse);
    procedure HandleGetSelection(const ARequest: TFPHTTPConnectionRequest;
      const AResponse: TFPHTTPConnectionResponse; const ASelectionId: String);
    procedure HandleStartLearningJob(const ARequest: TFPHTTPConnectionRequest;
      const AResponse: TFPHTTPConnectionResponse);
    procedure HandleListLearningJobs(const ARequest: TFPHTTPConnectionRequest;
      const AResponse: TFPHTTPConnectionResponse);
    procedure HandleGetLearningJob(const ARequest: TFPHTTPConnectionRequest;
      const AResponse: TFPHTTPConnectionResponse; const AJobId: String);
    procedure HandleCancelLearningJob(
      const ARequest: TFPHTTPConnectionRequest;
      const AResponse: TFPHTTPConnectionResponse; const AJobId: String);
    procedure HandleStartThemisPretrain(
      const ARequest: TFPHTTPConnectionRequest;
      const AResponse: TFPHTTPConnectionResponse);
    procedure HandleStartThemisLearn(
      const ARequest: TFPHTTPConnectionRequest;
      const AResponse: TFPHTTPConnectionResponse);
    procedure HandleGetThemisJob(const ARequest: TFPHTTPConnectionRequest;
      const AResponse: TFPHTTPConnectionResponse; const AJobId: String);
    procedure HandleGetThemisProfile(const ARequest: TFPHTTPConnectionRequest;
      const AResponse: TFPHTTPConnectionResponse; const AProfileId: String);
    procedure HandleListModelRevisions(
      const ARequest: TFPHTTPConnectionRequest;
      const AResponse: TFPHTTPConnectionResponse; const AModelId: String);
    procedure HandlePublishRevision(const ARequest: TFPHTTPConnectionRequest;
      const AResponse: TFPHTTPConnectionResponse; const AModelId: String);
    procedure HandleRollbackRevision(const ARequest: TFPHTTPConnectionRequest;
      const AResponse: TFPHTTPConnectionResponse; const AModelId: String);
    procedure HandleCollectModelArtifacts(
      const ARequest: TFPHTTPConnectionRequest;
      const AResponse: TFPHTTPConnectionResponse; const AModelId: String);
    procedure HandleListReleaseAudit(const ARequest: TFPHTTPConnectionRequest;
      const AResponse: TFPHTTPConnectionResponse; const AModelId: String);
  public
    constructor Create(const AService: TMuseService;
      const AOwnsService: Boolean = False);
    destructor Destroy; override;
    procedure HandleRequest(ASender: TObject;
      var ARequest: TFPHTTPConnectionRequest;
      var AResponse: TFPHTTPConnectionResponse);
    property MaxBodyBytes: Integer read FMaxBodyBytes write FMaxBodyBytes;
    property Service: TMuseService read FService;
    property WebRoot: String read FWebRoot write SetWebRoot;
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
    function GetWebRoot: String;
    procedure SetWebRoot(const AValue: String);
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
    property WebRoot: String read GetWebRoot write SetWebRoot;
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
    function RawGet(const APath: String; out AHttpCode: Integer;
      out AHeaders, ABody, AError: String): Boolean;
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
    function RenameBranch(const AToken, ABranchId, ATitle: String;
      out ABranch: TServiceBranchInfo; out AError: String): TServiceStatus;
    function ArchiveBranch(const AToken, ABranchId: String;
      const AArchived: Boolean; out ABranch: TServiceBranchInfo;
      out AError: String): TServiceStatus;
    function DeleteBranch(const AToken, ABranchId: String;
      out AError: String): TServiceStatus;
    function SearchBranches(const AToken, AQuery: String;
      const AIncludeArchived: Boolean; out ABranches: TServiceBranchInfos;
      out AError: String): TServiceStatus;
    function ListBranchTurnsPaged(const AToken, ABranchId: String;
      const AOffset, ALimit: Integer; out ATurns: TServiceTurnInfos;
      out ATotal: Integer; out AError: String): TServiceStatus;
    function ForkBranchFromTurn(const AToken: String;
      const ARequest: TServiceForkRequest; out ABranch: TServiceBranchInfo;
      out AResponse: TServiceGenerateResponse): TServiceStatus;
    function CreateCollection(const AAdminToken, AModelId, AName: String;
      out ACollection: TServiceCollection;
      out AError: String): TServiceStatus;
    function ListCollections(const AAdminToken, AModelId: String;
      out ACollections: TServiceCollections;
      out AError: String): TServiceStatus;
    function GetCollection(const AAdminToken, ACollectionId: String;
      out ACollection: TServiceCollection;
      out AError: String): TServiceStatus;
    function StartSourceUpload(const AAdminToken, ACollectionId, ADisplayName,
      AContributionId: String; const AExpectedBytes: Int64;
      const AReservedForEval: Boolean; out AUploadId,
      AError: String): TServiceStatus;
    function AppendSourceChunk(const AAdminToken, ACollectionId,
      AUploadId: String; const AChunkBytes: TBytes;
      const ADeclaredLen: Int64; out AReceivedBytes: Int64;
      out AError: String): TServiceStatus;
    function FinishSourceUpload(const AAdminToken, ACollectionId,
      AUploadId: String; out AItem: TServiceSourceItem;
      out AError: String): TServiceStatus;
    function RemoveCollectionSource(const AAdminToken, ACollectionId,
      AContributionId: String; out AError: String): TServiceStatus;
    function DiffCollection(const AAdminToken, ACollectionId,
      ABaseRevision: String; out ADiff: TServiceCollectionDiff;
      out AError: String): TServiceStatus;
    function FreezeSelection(const AAdminToken, ACollectionId,
      ABaseRevision: String; out ASelection: TServiceSelection;
      out AError: String): TServiceStatus;
    function GetSelection(const AAdminToken, ASelectionId: String;
      out ASelection: TServiceSelection;
      out AError: String): TServiceStatus;
    function ListSelections(const AAdminToken, AModelId: String;
      out ASelections: TServiceSelections;
      out AError: String): TServiceStatus;
    function StartLearningJob(const AAdminToken: String;
      const ARequest: TServiceJobRequest; out AJob: TServiceLearningJob;
      out AError: String): TServiceStatus;
    function ListLearningJobs(const AAdminToken, AModelId: String;
      out AJobs: TServiceLearningJobs; out AError: String): TServiceStatus;
    function GetLearningJob(const AAdminToken, AJobId: String;
      out AJob: TServiceLearningJob; out AError: String): TServiceStatus;
    function CancelLearningJob(const AAdminToken, AJobId: String;
      out AJob: TServiceLearningJob; out AError: String): TServiceStatus;
    function ListModelRevisions(const AAdminToken, AModelId: String;
      out ADefaultRevision: String; out ARevisions: TServiceModelRevisionInfos;
      out AError: String): TServiceStatus;
    function PublishRevision(const AAdminToken, AModelId, AExpectedDefault,
      ATargetRevision, AReason: String; out ACurrentDefault: String;
      out AAuditEntry: TServiceReleaseAuditEntry;
      out AError: String): TServiceStatus;
    function RollbackRevision(const AAdminToken, AModelId, AExpectedDefault,
      ATargetRevision, AReason: String; out ACurrentDefault: String;
      out AAuditEntry: TServiceReleaseAuditEntry;
      out AError: String): TServiceStatus;
    function CollectModelArtifacts(const AAdminToken, AModelId: String;
      out ARemovedObjects: Integer; out AProtectedRevisions: TArgoRevisionIDs;
      out AError: String): TServiceStatus;
    function ListReleaseAudit(const AAdminToken, AModelId: String;
      out AEntries: TServiceReleaseAuditEntries;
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

{$IFDEF MSWINDOWS}
const
  CWinInvalidFileAttributes = Cardinal($FFFFFFFF);
  CWinFileAttrDirectory = Cardinal($00000010);
  CWinFileAttrReparsePoint = Cardinal($00000400);

function WinGetFileAttributesW(ALpFileName: PWideChar): Cardinal; stdcall;
  external 'kernel32.dll' name 'GetFileAttributesW';
{$ENDIF}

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
  Result.Add('title', ABranch.Title);
  Result.Add('archived', ABranch.Archived);
  Result.Add('deleted', False);
  Result.Add('parent_branch_id', ABranch.ParentBranchId);
  Result.Add('fork_parent_turn_id', ABranch.ForkParentTurnId);
  Result.Add('created_utc', ABranch.CreatedUtc);
  Result.Add('updated_utc', ABranch.UpdatedUtc);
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
  ABranch.Title := JsonOptString(AObj, 'title', '');
  ABranch.Archived := JsonOptBool(AObj, 'archived', False);
  ABranch.ParentBranchId := JsonOptString(AObj, 'parent_branch_id', '');
  ABranch.ForkParentTurnId := JsonOptString(AObj, 'fork_parent_turn_id', '');
  ABranch.CreatedUtc := JsonOptInt64(AObj, 'created_utc', 0);
  ABranch.UpdatedUtc := JsonOptInt64(AObj, 'updated_utc', ABranch.CreatedUtc);
  Result := True;
end;

function StageModeName(const AMode: TStageMode): String;
begin
  if AMode = smIncremental then
  begin
    Result := 'incremental';
  end
  else
  begin
    Result := 'rebuild';
  end;
end;

function TryParseStageMode(const AName: String;
  out AMode: TStageMode): Boolean;
begin
  if AName = 'incremental' then
  begin
    AMode := smIncremental;
    Exit(True);
  end;
  if AName = 'rebuild' then
  begin
    AMode := smRebuild;
    Exit(True);
  end;
  AMode := smRebuild;
  Result := False;
end;

function ParseServiceJobStatus(const AName: String): TServiceJobStatus;
begin
  if AName = 'running' then
  begin
    Result := sjRunning;
  end
  else if AName = 'cancel_requested' then
  begin
    Result := sjCancelRequested;
  end
  else if AName = 'cancelled' then
  begin
    Result := sjCancelled;
  end
  else if AName = 'succeeded' then
  begin
    Result := sjSucceeded;
  end
  else if AName = 'failed' then
  begin
    Result := sjFailed;
  end
  else
  begin
    Result := sjQueued;
  end;
end;

function ParseServiceDiffKind(const AName: String): TServiceDiffKind;
begin
  if AName = 'unchanged' then
  begin
    Result := sdkUnchanged;
  end
  else if AName = 'duplicate_content' then
  begin
    Result := sdkDuplicateContent;
  end
  else if AName = 'replaced' then
  begin
    Result := sdkReplaced;
  end
  else if AName = 'removed' then
  begin
    Result := sdkRemoved;
  end
  else if AName = 'reserved_excluded' then
  begin
    Result := sdkReservedExcluded;
  end
  else
  begin
    Result := sdkNew;
  end;
end;

function ParseServiceRevisionStatus(
  const AName: String): TServiceRevisionStatus;
begin
  if AName = 'published' then
  begin
    Result := srsPublished;
  end
  else if AName = 'retained' then
  begin
    Result := srsRetained;
  end
  else
  begin
    Result := srsCandidate;
  end;
end;

function SourceItemToJson(const AItem: TServiceSourceItem;
  const AOrderIndex: Integer): TJSONObject;
begin
  Result := TJSONObject.Create;
  Result.Add('item_id', AItem.ContributionId);
  Result.Add('contribution_id', AItem.ContributionId);
  Result.Add('content_id', AItem.ContentId);
  Result.Add('display_name', AItem.DisplayName);
  Result.Add('byte_length', AItem.ByteLength);
  Result.Add('reserved_for_eval', AItem.ReservedForEval);
  Result.Add('added_utc', AItem.AddedUtc);
  Result.Add('order_index', AOrderIndex);
end;

function JsonToSourceItem(const AObj: TJSONObject;
  out AItem: TServiceSourceItem): Boolean;
begin
  AItem := Default(TServiceSourceItem);
  if AObj = nil then
  begin
    Exit(False);
  end;
  AItem.ContributionId := JsonOptString(AObj, 'contribution_id', '');
  if AItem.ContributionId = '' then
  begin
    AItem.ContributionId := JsonOptString(AObj, 'item_id', '');
  end;
  AItem.ContentId := JsonOptString(AObj, 'content_id', '');
  AItem.DisplayName := JsonOptString(AObj, 'display_name', '');
  AItem.ByteLength := JsonOptInt64(AObj, 'byte_length', 0);
  AItem.ReservedForEval := JsonOptBool(AObj, 'reserved_for_eval', False);
  AItem.AddedUtc := JsonOptInt64(AObj, 'added_utc', 0);
  Result := True;
end;

function CollectionToJson(const ACollection: TServiceCollection): TJSONObject;
var
  LIndex: Integer;
  LItems: TJSONArray;
begin
  Result := TJSONObject.Create;
  Result.Add('collection_id', ACollection.CollectionId);
  Result.Add('model_id', ACollection.ModelId);
  Result.Add('name', ACollection.Name);
  LItems := TJSONArray.Create;
  for LIndex := 0 to High(ACollection.Items) do
  begin
    LItems.Add(SourceItemToJson(ACollection.Items[LIndex], LIndex));
  end;
  Result.Add('items', LItems);
  Result.Add('created_utc', ACollection.CreatedUtc);
  Result.Add('updated_utc', ACollection.UpdatedUtc);
end;

function JsonToCollection(const AObj: TJSONObject;
  out ACollection: TServiceCollection): Boolean;
var
  LIndex: Integer;
  LItems: TJSONArray;
begin
  ACollection := Default(TServiceCollection);
  if AObj = nil then
  begin
    Exit(False);
  end;
  ACollection.CollectionId := JsonOptString(AObj, 'collection_id', '');
  ACollection.ModelId := JsonOptString(AObj, 'model_id', '');
  ACollection.Name := JsonOptString(AObj, 'name', '');
  ACollection.CreatedUtc := JsonOptInt64(AObj, 'created_utc', 0);
  ACollection.UpdatedUtc := JsonOptInt64(AObj, 'updated_utc',
    ACollection.CreatedUtc);
  LItems := JsonOptArray(AObj, 'items');
  if LItems <> nil then
  begin
    SetLength(ACollection.Items, LItems.Count);
    for LIndex := 0 to LItems.Count - 1 do
    begin
      if (LItems.Items[LIndex].JSONType <> jtObject) or
          (not JsonToSourceItem(TJSONObject(LItems.Items[LIndex]),
          ACollection.Items[LIndex])) then
      begin
        Exit(False);
      end;
    end;
  end;
  Result := True;
end;

function DiffToJson(const ADiff: TServiceCollectionDiff): TJSONObject;
var
  LEntries: TJSONArray;
  LEntry: TJSONObject;
  LIndex: Integer;
  LKindName: String;
  LSelectedCount: Integer;
begin
  LSelectedCount := ADiff.NewCount + ADiff.UnchangedCount +
    ADiff.DuplicateCount + ADiff.ReplacedCount;
  Result := TJSONObject.Create;
  Result.Add('collection_id', ADiff.CollectionId);
  Result.Add('model_id', ADiff.ModelId);
  Result.Add('base_revision', ADiff.BaseRevision);
  Result.Add('selected_count', LSelectedCount);
  Result.Add('selected_bytes', ADiff.SelectedBytes);
  Result.Add('reserved_bytes', ADiff.ReservedBytes);
  Result.Add('new_count', ADiff.NewCount);
  Result.Add('unchanged_count', ADiff.UnchangedCount);
  Result.Add('duplicate_count', ADiff.DuplicateCount);
  Result.Add('replaced_count', ADiff.ReplacedCount);
  Result.Add('removed_count', ADiff.RemovedCount);
  Result.Add('reserved_count', ADiff.ReservedExcludedCount);
  Result.Add('reserved_excluded_count', ADiff.ReservedExcludedCount);
  LEntries := TJSONArray.Create;
  for LIndex := 0 to High(ADiff.Entries) do
  begin
    LKindName := ServiceDiffKindName(ADiff.Entries[LIndex].Kind);
    LEntry := TJSONObject.Create;
    LEntry.Add('contribution_id', ADiff.Entries[LIndex].ContributionId);
    LEntry.Add('content_id', ADiff.Entries[LIndex].ContentId);
    LEntry.Add('display_name', ADiff.Entries[LIndex].DisplayName);
    LEntry.Add('byte_length', ADiff.Entries[LIndex].ByteLength);
    LEntry.Add('kind', LKindName);
    LEntry.Add('classification', LKindName);
    LEntry.Add('reserved_for_eval',
      ADiff.Entries[LIndex].Kind = sdkReservedExcluded);
    LEntry.Add('existing_content_id',
      ADiff.Entries[LIndex].ExistingContentId);
    LEntry.Add('duplicate_of_contribution_id',
      ADiff.Entries[LIndex].DuplicateOfContributionId);
    LEntries.Add(LEntry);
  end;
  Result.Add('entries', LEntries);
end;

function JsonToDiff(const AObj: TJSONObject;
  out ADiff: TServiceCollectionDiff): Boolean;
var
  LEntries: TJSONArray;
  LEntryObj: TJSONObject;
  LIndex: Integer;
  LKindName: String;
begin
  ADiff := Default(TServiceCollectionDiff);
  if AObj = nil then
  begin
    Exit(False);
  end;
  ADiff.CollectionId := JsonOptString(AObj, 'collection_id', '');
  ADiff.ModelId := JsonOptString(AObj, 'model_id', '');
  ADiff.BaseRevision := JsonOptString(AObj, 'base_revision', '');
  ADiff.NewCount := JsonOptInt(AObj, 'new_count', 0);
  ADiff.UnchangedCount := JsonOptInt(AObj, 'unchanged_count', 0);
  ADiff.DuplicateCount := JsonOptInt(AObj, 'duplicate_count', 0);
  ADiff.ReplacedCount := JsonOptInt(AObj, 'replaced_count', 0);
  ADiff.RemovedCount := JsonOptInt(AObj, 'removed_count', 0);
  ADiff.ReservedExcludedCount := JsonOptInt(AObj, 'reserved_excluded_count',
    JsonOptInt(AObj, 'reserved_count', 0));
  ADiff.SelectedBytes := JsonOptInt64(AObj, 'selected_bytes', 0);
  ADiff.ReservedBytes := JsonOptInt64(AObj, 'reserved_bytes', 0);
  LEntries := JsonOptArray(AObj, 'entries');
  if LEntries <> nil then
  begin
    SetLength(ADiff.Entries, LEntries.Count);
    for LIndex := 0 to LEntries.Count - 1 do
    begin
      if LEntries.Items[LIndex].JSONType <> jtObject then
      begin
        Exit(False);
      end;
      LEntryObj := TJSONObject(LEntries.Items[LIndex]);
      ADiff.Entries[LIndex].ContributionId :=
        JsonOptString(LEntryObj, 'contribution_id', '');
      ADiff.Entries[LIndex].ContentId :=
        JsonOptString(LEntryObj, 'content_id', '');
      ADiff.Entries[LIndex].DisplayName :=
        JsonOptString(LEntryObj, 'display_name', '');
      ADiff.Entries[LIndex].ByteLength :=
        JsonOptInt64(LEntryObj, 'byte_length', 0);
      LKindName := JsonOptString(LEntryObj, 'kind',
        JsonOptString(LEntryObj, 'classification', 'new'));
      ADiff.Entries[LIndex].Kind := ParseServiceDiffKind(LKindName);
      ADiff.Entries[LIndex].ExistingContentId :=
        JsonOptString(LEntryObj, 'existing_content_id', '');
      ADiff.Entries[LIndex].DuplicateOfContributionId :=
        JsonOptString(LEntryObj, 'duplicate_of_contribution_id', '');
    end;
  end;
  Result := True;
end;

function SelectionToJson(const ASelection: TServiceSelection): TJSONObject;
var
  LIndex: Integer;
  LItems: TJSONArray;
begin
  Result := TJSONObject.Create;
  Result.Add('selection_id', ASelection.SelectionId);
  Result.Add('collection_id', ASelection.CollectionId);
  Result.Add('model_id', ASelection.ModelId);
  Result.Add('base_revision', ASelection.BaseRevision);
  Result.Add('item_count', Length(ASelection.Items));
  Result.Add('total_bytes', ASelection.TotalSelectedBytes);
  Result.Add('total_selected_bytes', ASelection.TotalSelectedBytes);
  Result.Add('excluded_reserved_count', ASelection.ExcludedReservedCount);
  Result.Add('duplicate_count', ASelection.DuplicateCount);
  LItems := TJSONArray.Create;
  for LIndex := 0 to High(ASelection.Items) do
  begin
    LItems.Add(SourceItemToJson(ASelection.Items[LIndex], LIndex));
  end;
  Result.Add('items', LItems);
  Result.Add('created_utc', ASelection.CreatedUtc);
end;

function JsonToSelection(const AObj: TJSONObject;
  out ASelection: TServiceSelection): Boolean;
var
  LIndex: Integer;
  LItems: TJSONArray;
begin
  ASelection := Default(TServiceSelection);
  if AObj = nil then
  begin
    Exit(False);
  end;
  ASelection.SelectionId := JsonOptString(AObj, 'selection_id', '');
  ASelection.CollectionId := JsonOptString(AObj, 'collection_id', '');
  ASelection.ModelId := JsonOptString(AObj, 'model_id', '');
  ASelection.BaseRevision := JsonOptString(AObj, 'base_revision', '');
  ASelection.ExcludedReservedCount :=
    JsonOptInt(AObj, 'excluded_reserved_count', 0);
  ASelection.DuplicateCount := JsonOptInt(AObj, 'duplicate_count', 0);
  ASelection.TotalSelectedBytes := JsonOptInt64(AObj, 'total_selected_bytes',
    JsonOptInt64(AObj, 'total_bytes', 0));
  ASelection.CreatedUtc := JsonOptInt64(AObj, 'created_utc', 0);
  LItems := JsonOptArray(AObj, 'items');
  if LItems <> nil then
  begin
    SetLength(ASelection.Items, LItems.Count);
    for LIndex := 0 to LItems.Count - 1 do
    begin
      if (LItems.Items[LIndex].JSONType <> jtObject) or
          (not JsonToSourceItem(TJSONObject(LItems.Items[LIndex]),
          ASelection.Items[LIndex])) then
      begin
        Exit(False);
      end;
    end;
  end;
  Result := True;
end;

function BuildStatsToJson(const AStats: TRevisionBuildStats): TJSONObject;
begin
  Result := TJSONObject.Create;
  Result.Add('source_count', AStats.SourceCount);
  Result.Add('learned_source_count', AStats.LearnedSourceCount);
  Result.Add('reused_source_count', AStats.ReusedSourceCount);
  Result.Add('observation_count', AStats.ObservationCount);
  Result.Add('island_count', AStats.IslandCount);
  Result.Add('link_count', AStats.LinkCount);
  Result.Add('pruned_evidence', AStats.PrunedEvidence);
  Result.Add('pruned_links', AStats.PrunedLinks);
  Result.Add('dropped_provenance', AStats.DroppedProvenance);
  Result.Add('adaptive', AStats.Adaptive);
  Result.Add('workers_used', AStats.WorkersUsed);
  Result.Add('internal_stops', AStats.InternalStops);
  Result.Add('evidence_bytes', AStats.EvidenceBytes);
  Result.Add('cloud_count', AStats.CloudCount);
  Result.Add('cloud_link_count', AStats.CloudLinkCount);
  Result.Add('pruned_clouds', AStats.PrunedClouds);
  Result.Add('pruned_cloud_links', AStats.PrunedCloudLinks);
  Result.Add('selected_bytes', AStats.SelectedBytes);
  Result.Add('processed_bytes', AStats.ProcessedBytes);
  Result.Add('omitted_bytes', AStats.OmittedBytes);
  Result.Add('sampled_bytes', AStats.SampledBytes);
  Result.Add('truncated_stages', AStats.TruncatedStages);
end;

function JsonToBuildStats(const AObj: TJSONObject): TRevisionBuildStats;
begin
  Result := Default(TRevisionBuildStats);
  if AObj = nil then
  begin
    Exit;
  end;
  Result.SourceCount := JsonOptInt(AObj, 'source_count', 0);
  Result.LearnedSourceCount := JsonOptInt(AObj, 'learned_source_count', 0);
  Result.ReusedSourceCount := JsonOptInt(AObj, 'reused_source_count', 0);
  Result.ObservationCount := JsonOptInt64(AObj, 'observation_count', 0);
  Result.IslandCount := JsonOptInt(AObj, 'island_count', 0);
  Result.LinkCount := JsonOptInt(AObj, 'link_count', 0);
  Result.PrunedEvidence := JsonOptInt64(AObj, 'pruned_evidence', 0);
  Result.PrunedLinks := JsonOptInt64(AObj, 'pruned_links', 0);
  Result.DroppedProvenance := JsonOptInt64(AObj, 'dropped_provenance', 0);
  Result.Adaptive := JsonOptBool(AObj, 'adaptive', False);
  Result.WorkersUsed := JsonOptInt(AObj, 'workers_used', 0);
  Result.InternalStops := JsonOptInt64(AObj, 'internal_stops', 0);
  Result.EvidenceBytes := JsonOptInt64(AObj, 'evidence_bytes', 0);
  Result.CloudCount := JsonOptInt(AObj, 'cloud_count', 0);
  Result.CloudLinkCount := JsonOptInt(AObj, 'cloud_link_count', 0);
  Result.PrunedClouds := JsonOptInt64(AObj, 'pruned_clouds', 0);
  Result.PrunedCloudLinks := JsonOptInt64(AObj, 'pruned_cloud_links', 0);
  Result.SelectedBytes := JsonOptInt64(AObj, 'selected_bytes', 0);
  Result.ProcessedBytes := JsonOptInt64(AObj, 'processed_bytes', 0);
  Result.OmittedBytes := JsonOptInt64(AObj, 'omitted_bytes', 0);
  Result.SampledBytes := JsonOptInt64(AObj, 'sampled_bytes', 0);
  Result.TruncatedStages := JsonOptInt(AObj, 'truncated_stages', 0);
end;

function JobToJson(const AJob: TServiceLearningJob): TJSONObject;
begin
  Result := TJSONObject.Create;
  Result.Add('job_id', AJob.JobId);
  Result.Add('request_id', AJob.RequestId);
  Result.Add('requester_user_id', Int64(AJob.RequesterUserId));
  Result.Add('requester_username', AJob.RequesterUsername);
  Result.Add('requester', AJob.RequesterUsername);
  Result.Add('model_id', AJob.ModelId);
  Result.Add('selection_id', AJob.SelectionId);
  Result.Add('base_revision', AJob.BaseRevision);
  Result.Add('target_revision', AJob.TargetRevision);
  Result.Add('mode', StageModeName(AJob.Mode));
  Result.Add('enable_clouds', AJob.EnableClouds);
  Result.Add('job_status', ServiceJobStatusName(AJob.Status));
  Result.Add('phase', AJob.Phase);
  Result.Add('progress_done', AJob.ProgressDone);
  Result.Add('progress_total', AJob.ProgressTotal);
  Result.Add('learn_ms', AJob.LearnMs);
  Result.Add('persist_ms', AJob.PersistMs);
  Result.Add('validate_ms', AJob.ValidateMs);
  Result.Add('peak_memory_bytes', AJob.PeakMemoryBytes);
  Result.Add('stats', BuildStatsToJson(AJob.Stats));
  Result.Add('error_message', AJob.ErrorMessage);
  Result.Add('created_utc', AJob.CreatedUtc);
  Result.Add('finished_utc', AJob.FinishedUtc);
end;

function ThemisJobToJson(const AJob: TServiceThemisJob): TJSONObject;
begin
  Result := TJSONObject.Create;
  Result.Add('job_id', AJob.JobId);
  Result.Add('request_id', AJob.RequestId);
  Result.Add('kind', ThemisAdminKindName(AJob.Kind));
  Result.Add('model_id', AJob.ModelId);
  Result.Add('collection_id', AJob.CollectionId);
  Result.Add('contribution_id', AJob.ContributionId);
  Result.Add('content_id', AJob.ContentId);
  Result.Add('profile_id', AJob.ProfileId);
  Result.Add('frozen_digest', AJob.FrozenDigest);
  Result.Add('graph_id', AJob.GraphId);
  Result.Add('status', ThemisAdminStatusName(AJob.Status));
  Result.Add('job_status', ThemisAdminStatusName(AJob.Status));
  Result.Add('phase', AJob.Phase);
  Result.Add('progress_done', AJob.ProgressDone);
  Result.Add('progress_total', AJob.ProgressTotal);
  Result.Add('bytes', AJob.Bytes);
  Result.Add('pairs', AJob.Pairs);
  Result.Add('bits', AJob.Bits);
  Result.Add('examples', AJob.Examples);
  Result.Add('source_hash', AJob.Stats.SourceHash);
  Result.Add('observed', AJob.Stats.Observed);
  Result.Add('reinforced', AJob.Stats.Reinforced);
  Result.Add('windows', AJob.Stats.Windows);
  Result.Add('wins', AJob.Stats.Wins);
  Result.Add('ties', AJob.Stats.Ties);
  Result.Add('trials', AJob.Stats.Trials);
  Result.Add('held_wins', AJob.Stats.HeldWins);
  Result.Add('held_ties', AJob.Stats.HeldTies);
  Result.Add('held_trials', AJob.Stats.HeldTrials);
  Result.Add('error', AJob.ErrorMessage);
  Result.Add('error_message', AJob.ErrorMessage);
  Result.Add('created_utc', AJob.CreatedUtc);
  Result.Add('finished_utc', AJob.FinishedUtc);
end;

function ThemisProfileToJson(
  const AProfile: TServiceThemisProfile): TJSONObject;
var
  LArray: TJSONArray;
  LIndex: Integer;
  LWeight: TJSONObject;
begin
  Result := TJSONObject.Create;
  Result.Add('profile_id', AProfile.ProfileId);
  Result.Add('frozen_digest', AProfile.FrozenDigest);
  Result.Add('model_id', AProfile.ModelId);
  Result.Add('source_content_id', AProfile.SourceContentId);
  Result.Add('source_hash', AProfile.Stats.SourceHash);
  Result.Add('wins', AProfile.Stats.Wins);
  Result.Add('ties', AProfile.Stats.Ties);
  Result.Add('trials', AProfile.Stats.Trials);
  Result.Add('held_wins', AProfile.Stats.HeldWins);
  Result.Add('held_ties', AProfile.Stats.HeldTies);
  Result.Add('held_trials', AProfile.Stats.HeldTrials);
  Result.Add('updates', Int64(AProfile.Updates));
  LArray := TJSONArray.Create;
  for LIndex := 0 to High(AProfile.Weights) do
  begin
    LWeight := TJSONObject.Create;
    LWeight.Add('id', AProfile.Weights[LIndex].Id);
    LWeight.Add('count', Int64(AProfile.Weights[LIndex].Count));
    LWeight.Add('center', AProfile.Weights[LIndex].Center);
    LWeight.Add('weight', AProfile.Weights[LIndex].Weight);
    LArray.Add(LWeight);
  end;
  Result.Add('weights', LArray);
end;

function JsonToJob(const AObj: TJSONObject;
  out AJob: TServiceLearningJob): Boolean;
var
  LMode: TStageMode;
begin
  AJob := Default(TServiceLearningJob);
  if AObj = nil then
  begin
    Exit(False);
  end;
  AJob.JobId := JsonOptString(AObj, 'job_id', '');
  AJob.RequestId := JsonOptString(AObj, 'request_id', '');
  AJob.RequesterUserId := QWord(JsonOptInt64(AObj, 'requester_user_id', 0));
  AJob.RequesterUsername := JsonOptString(AObj, 'requester_username',
    JsonOptString(AObj, 'requester', ''));
  AJob.ModelId := JsonOptString(AObj, 'model_id', '');
  AJob.SelectionId := JsonOptString(AObj, 'selection_id', '');
  AJob.BaseRevision := JsonOptString(AObj, 'base_revision', '');
  AJob.TargetRevision := JsonOptString(AObj, 'target_revision', '');
  if TryParseStageMode(JsonOptString(AObj, 'mode', 'rebuild'), LMode) then
  begin
    AJob.Mode := LMode;
  end
  else
  begin
    AJob.Mode := smRebuild;
  end;
  AJob.EnableClouds := JsonOptBool(AObj, 'enable_clouds', False);
  AJob.Status := ParseServiceJobStatus(JsonOptString(AObj, 'job_status',
    JsonOptString(AObj, 'status', 'queued')));
  AJob.Phase := JsonOptString(AObj, 'phase', '');
  AJob.ProgressDone := JsonOptInt64(AObj, 'progress_done', 0);
  AJob.ProgressTotal := JsonOptInt64(AObj, 'progress_total', 0);
  AJob.LearnMs := JsonOptInt64(AObj, 'learn_ms', 0);
  AJob.PersistMs := JsonOptInt64(AObj, 'persist_ms', 0);
  AJob.ValidateMs := JsonOptInt64(AObj, 'validate_ms', 0);
  AJob.PeakMemoryBytes := JsonOptInt64(AObj, 'peak_memory_bytes', 0);
  AJob.Stats := JsonToBuildStats(JsonOptObject(AObj, 'stats'));
  AJob.ErrorMessage := JsonOptString(AObj, 'error_message', '');
  AJob.CreatedUtc := JsonOptInt64(AObj, 'created_utc', 0);
  AJob.FinishedUtc := JsonOptInt64(AObj, 'finished_utc', 0);
  Result := True;
end;

function ModelRevisionToJson(
  const ARev: TServiceModelRevisionInfo): TJSONObject;
var
  LRetained: Boolean;
begin
  LRetained := (ARev.Status <> srsCandidate) or
    ((ARev.PinnedByLiveChats + ARev.PinnedByArchivedChats +
    ARev.PinnedByJobs + ARev.ActiveArgoPins) > 0);
  Result := TJSONObject.Create;
  Result.Add('revision_id', ARev.RevisionId);
  Result.Add('base_revision_id', ARev.BaseRevisionId);
  Result.Add('revision_status', ServiceRevisionStatusName(ARev.Status));
  Result.Add('is_default', ARev.IsDefault);
  Result.Add('retained', LRetained);
  Result.Add('validated', ARev.Validated);
  Result.Add('validation_error', ARev.ValidationError);
  Result.Add('format_version', Int64(ARev.FormatVersion));
  Result.Add('island_count', Int64(ARev.IslandCount));
  Result.Add('link_count', Int64(ARev.LinkCount));
  Result.Add('cloud_count', Int64(ARev.CloudCount));
  Result.Add('cloud_link_count', Int64(ARev.CloudLinkCount));
  Result.Add('pinned_by_live_chats', ARev.PinnedByLiveChats);
  Result.Add('pinned_by_archived_chats', ARev.PinnedByArchivedChats);
  Result.Add('pinned_by_chats',
    ARev.PinnedByLiveChats + ARev.PinnedByArchivedChats);
  Result.Add('pinned_by_jobs', ARev.PinnedByJobs);
  Result.Add('active_argo_pins', ARev.ActiveArgoPins);
end;

function JsonToModelRevision(const AObj: TJSONObject;
  out ARev: TServiceModelRevisionInfo): Boolean;
begin
  ARev := Default(TServiceModelRevisionInfo);
  if AObj = nil then
  begin
    Exit(False);
  end;
  ARev.RevisionId := JsonOptString(AObj, 'revision_id', '');
  ARev.BaseRevisionId := JsonOptString(AObj, 'base_revision_id', '');
  ARev.Status := ParseServiceRevisionStatus(
    JsonOptString(AObj, 'revision_status', 'candidate'));
  ARev.IsDefault := JsonOptBool(AObj, 'is_default', False);
  ARev.Validated := JsonOptBool(AObj, 'validated', False);
  ARev.ValidationError := JsonOptString(AObj, 'validation_error', '');
  ARev.FormatVersion := JsonOptCardinal(AObj, 'format_version', 0);
  ARev.IslandCount := JsonOptCardinal(AObj, 'island_count', 0);
  ARev.LinkCount := QWord(JsonOptInt64(AObj, 'link_count', 0));
  ARev.CloudCount := JsonOptCardinal(AObj, 'cloud_count', 0);
  ARev.CloudLinkCount := QWord(JsonOptInt64(AObj, 'cloud_link_count', 0));
  ARev.PinnedByLiveChats := JsonOptInt(AObj, 'pinned_by_live_chats', 0);
  ARev.PinnedByArchivedChats :=
    JsonOptInt(AObj, 'pinned_by_archived_chats', 0);
  ARev.PinnedByJobs := JsonOptInt(AObj, 'pinned_by_jobs', 0);
  ARev.ActiveArgoPins := JsonOptInt(AObj, 'active_argo_pins', 0);
  Result := True;
end;

function ReleaseAuditToJson(
  const AEntry: TServiceReleaseAuditEntry): TJSONObject;
begin
  Result := TJSONObject.Create;
  Result.Add('utc', AEntry.Utc);
  Result.Add('actor', AEntry.Actor);
  Result.Add('action', AEntry.Action);
  Result.Add('model_id', AEntry.ModelId);
  Result.Add('source_revision', AEntry.SourceRevision);
  Result.Add('target_revision', AEntry.TargetRevision);
  Result.Add('result', AEntry.Result);
  Result.Add('reason', AEntry.Reason);
end;

function JsonToReleaseAudit(const AObj: TJSONObject;
  out AEntry: TServiceReleaseAuditEntry): Boolean;
begin
  AEntry := Default(TServiceReleaseAuditEntry);
  if AObj = nil then
  begin
    Exit(False);
  end;
  AEntry.Utc := JsonOptInt64(AObj, 'utc', 0);
  AEntry.Actor := JsonOptString(AObj, 'actor', '');
  AEntry.Action := JsonOptString(AObj, 'action', '');
  AEntry.ModelId := JsonOptString(AObj, 'model_id', '');
  AEntry.SourceRevision := JsonOptString(AObj, 'source_revision', '');
  AEntry.TargetRevision := JsonOptString(AObj, 'target_revision', '');
  AEntry.Result := JsonOptString(AObj, 'result', '');
  AEntry.Reason := JsonOptString(AObj, 'reason', '');
  Result := True;
end;

function HexDigitValue(const AChar: Char): Integer;
begin
  if (AChar >= '0') and (AChar <= '9') then
  begin
    Exit(Ord(AChar) - Ord('0'));
  end;
  if (AChar >= 'a') and (AChar <= 'f') then
  begin
    Exit(Ord(AChar) - Ord('a') + 10);
  end;
  if (AChar >= 'A') and (AChar <= 'F') then
  begin
    Exit(Ord(AChar) - Ord('A') + 10);
  end;
  Result := -1;
end;

function PercentDecode(const AText: String): String;
var
  LHi: Integer;
  LIndex: Integer;
  LLo: Integer;
  LOut: RawByteString;
begin
  LOut := '';
  LIndex := 1;
  while LIndex <= Length(AText) do
  begin
    if (AText[LIndex] = '%') and (LIndex + 2 <= Length(AText)) then
    begin
      LHi := HexDigitValue(AText[LIndex + 1]);
      LLo := HexDigitValue(AText[LIndex + 2]);
      if (LHi >= 0) and (LLo >= 0) then
      begin
        LOut := LOut + AnsiChar((LHi shl 4) or LLo);
        Inc(LIndex, 3);
        Continue;
      end;
    end
    else if AText[LIndex] = '+' then
    begin
      LOut := LOut + ' ';
      Inc(LIndex);
      Continue;
    end;
    LOut := LOut + AnsiChar(Ord(AText[LIndex]) and $FF);
    Inc(LIndex);
  end;
  Result := String(LOut);
end;

function PercentEncode(const AText: String): String;
const
  CHex: array[0..15] of Char = '0123456789ABCDEF';
var
  LB: Byte;
  LIndex: Integer;
  LRaw: RawByteString;
begin
  Result := '';
  LRaw := RawByteString(AText);
  for LIndex := 1 to Length(LRaw) do
  begin
    LB := Byte(LRaw[LIndex]);
    if ((LB >= Ord('A')) and (LB <= Ord('Z'))) or
        ((LB >= Ord('a')) and (LB <= Ord('z'))) or
        ((LB >= Ord('0')) and (LB <= Ord('9'))) or
        (LB = Ord('-')) or (LB = Ord('_')) or
        (LB = Ord('.')) or (LB = Ord('~')) then
    begin
      Result := Result + Char(LB);
    end
    else
    begin
      Result := Result + '%' + CHex[LB shr 4] + CHex[LB and $0F];
    end;
  end;
end;

function RequestQueryValue(const ARequest: TFPHTTPConnectionRequest;
  const AName: String): String;
var
  LEq: Integer;
  LIndex: Integer;
  LKey: String;
  LPair: String;
  LQuery: String;
  LStart: Integer;
begin
  Result := '';
  LQuery := ARequest.QueryString;
  if LQuery = '' then
  begin
    LEq := Pos('?', ARequest.URI);
    if LEq > 0 then
    begin
      LQuery := Copy(ARequest.URI, LEq + 1, MaxInt);
    end;
  end;
  if LQuery = '' then
  begin
    Exit;
  end;
  LStart := 1;
  for LIndex := 1 to Length(LQuery) + 1 do
  begin
    if (LIndex > Length(LQuery)) or (LQuery[LIndex] = '&') then
    begin
      LPair := Copy(LQuery, LStart, LIndex - LStart);
      LEq := Pos('=', LPair);
      if LEq > 0 then
      begin
        LKey := PercentDecode(Copy(LPair, 1, LEq - 1));
        if LKey = AName then
        begin
          Exit(PercentDecode(Copy(LPair, LEq + 1, MaxInt)));
        end;
      end;
      LStart := LIndex + 1;
    end;
  end;
end;

function SplitPathSegments(const APath: String): TStringArray;
var
  LClean: String;
  LCount: Integer;
  LIndex: Integer;
  LQPos: Integer;
  LSeg: String;
  LStart: Integer;
begin
  Result := nil;
  LClean := APath;
  LQPos := Pos('?', LClean);
  if LQPos > 0 then
  begin
    LClean := Copy(LClean, 1, LQPos - 1);
  end;
  LCount := 0;
  LStart := 1;
  for LIndex := 1 to Length(LClean) + 1 do
  begin
    if (LIndex > Length(LClean)) or (LClean[LIndex] = '/') then
    begin
      LSeg := Copy(LClean, LStart, LIndex - LStart);
      if LSeg <> '' then
      begin
        SetLength(Result, LCount + 1);
        Result[LCount] := PercentDecode(LSeg);
        Inc(LCount);
      end;
      LStart := LIndex + 1;
    end;
  end;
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
  out AOptions: TGenerationOptions;
  const ADefaults: TGenerationOptions): Boolean; overload;
var
  LCloudLookup: TJSONObject;
  LCloudMask: TJSONObject;
  LLookup: TJSONObject;
  LMask: TJSONObject;
begin
  AOptions := ADefaults;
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
      AOptions.CloudLookup.Enabled);
    AOptions.CloudLookup.Probes := JsonOptInt(LCloudLookup, 'probes',
      AOptions.CloudLookup.Probes);
    AOptions.CloudLookup.Clouds := JsonOptInt(LCloudLookup, 'clouds',
      AOptions.CloudLookup.Clouds);
    AOptions.CloudLookup.Transitions := JsonOptInt(LCloudLookup,
      'transitions', AOptions.CloudLookup.Transitions);
    AOptions.CloudLookup.MaxActiveStates := JsonOptInt(LCloudLookup,
      'max_active_states', AOptions.CloudLookup.MaxActiveStates);
    AOptions.CloudLookup.UseSpatialBias := JsonOptBool(LCloudLookup,
      'use_spatial_bias', AOptions.CloudLookup.UseSpatialBias);
    AOptions.CloudLookup.UseInCollapse := JsonOptBool(LCloudLookup,
      'use_in_collapse', AOptions.CloudLookup.UseInCollapse);
    AOptions.CloudLookup.UseScoring := JsonOptBool(LCloudLookup,
      'use_scoring', AOptions.CloudLookup.UseScoring);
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

function JsonToOptions(const AObj: TJSONObject;
  out AOptions: TGenerationOptions): Boolean; overload;
var
  LDefaults: TGenerationOptions;
begin
  if AObj = nil then
  begin
    AOptions := DefaultGenerationOptions;
    Exit(False);
  end;
  { Preserve the original partial-JSON behavior for manual callers. Adaptive
    callers use the overload above to retain their automatic envelope. }
  LDefaults := DefaultGenerationOptions;
  LDefaults.CloudLookup.Enabled := False;
  LDefaults.CloudLookup.Probes := 0;
  LDefaults.CloudLookup.Clouds := 0;
  LDefaults.CloudLookup.Transitions := 0;
  LDefaults.CloudLookup.MaxActiveStates := 0;
  LDefaults.CloudLookup.UseSpatialBias := False;
  LDefaults.CloudLookup.UseInCollapse := False;
  LDefaults.CloudLookup.UseScoring := False;
  Result := JsonToOptions(AObj, AOptions, LDefaults);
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
  FWebRoot := '';
  FLock := TCriticalSection.Create;
end;

procedure TMuseServiceHttpHandler.SetWebRoot(const AValue: String);
var
  LTrimmed: String;
begin
  LTrimmed := Trim(AValue);
  if LTrimmed = '' then
  begin
    FWebRoot := '';
  end
  else
  begin
    FWebRoot := ExcludeTrailingPathDelimiter(ExpandFileName(LTrimmed));
  end;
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
  LBranchId: String;
  LError: String;
  LModelId: String;
  LResp: TJSONObject;
  LRevisionId: String;
  LStatus: TServiceStatus;
  LTitle: String;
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
    LTitle := Trim(JsonOptString(LBody, 'title', ''));
    if Length(LTitle) > 256 then
    begin
      SendError(AResponse, ssInvalidRequest, 'Branch title is too long');
      Exit;
    end;
    LToken := ExtractBearerToken(ARequest.Authorization);
    FLock.Acquire;
    try
      LStatus := FService.CreateBranch(LToken, LModelId, LRevisionId,
        LBranch, LError);
      if (LStatus = ssOk) and (LTitle <> '') then
      begin
        LBranchId := LBranch.BranchId;
        LStatus := FService.RenameBranch(LToken, LBranchId, LTitle,
          LBranch, LError);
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
  LIncludeArchived: Boolean;
  LIncludeText: String;
  LIndex: Integer;
  LQuery: String;
  LResp: TJSONObject;
  LStatus: TServiceStatus;
  LToken: String;
begin
  LToken := ExtractBearerToken(ARequest.Authorization);
  LQuery := RequestQueryValue(ARequest, 'q');
  LIncludeText := LowerCase(RequestQueryValue(ARequest, 'include_archived'));
  LIncludeArchived := (LIncludeText = '1') or (LIncludeText = 'true');
  FLock.Acquire;
  try
    LStatus := FService.SearchBranches(LToken, LQuery, LIncludeArchived,
      LBranches, LError);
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
  LLimit: Integer;
  LOffset: Integer;
  LResp: TJSONObject;
  LStatus: TServiceStatus;
  LToken: String;
  LTotal: Integer;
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
    LOffset := JsonOptInt(LBody, 'offset', 0);
    LLimit := JsonOptInt(LBody, 'limit', 0);
    LToken := ExtractBearerToken(ARequest.Authorization);
    FLock.Acquire;
    try
      LStatus := FService.ListBranchTurnsPaged(LToken, LBranchId, LOffset,
        LLimit, LTurns, LTotal, LError);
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
      LResp.Add('total', LTotal);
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
    LGenReq.AdaptiveWork := JsonOptBool(LBody, 'adaptive_work', False);
    LGenReq.UseOptions := JsonOptBool(LBody, 'use_options', False);
    LOptsObj := JsonOptObject(LBody, 'options');
    if LOptsObj <> nil then
    begin
      if LGenReq.AdaptiveWork then
      begin
        JsonToOptions(LOptsObj, LGenReq.Options,
          AdaptiveWorkLimits(DefaultGenerationOptions));
      end
      else
      begin
        JsonToOptions(LOptsObj, LGenReq.Options);
      end;
      if LBody.Find('use_options') = nil then
      begin
        LGenReq.UseOptions := True;
      end;
    end
    else
    begin
      if LGenReq.AdaptiveWork then
      begin
        LGenReq.Options := AdaptiveWorkLimits(DefaultGenerationOptions);
      end
      else
      begin
        LGenReq.Options := DefaultGenerationOptions;
      end;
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

procedure TMuseServiceHttpHandler.HandleRenameBranch(
  const ARequest: TFPHTTPConnectionRequest;
  const AResponse: TFPHTTPConnectionResponse; const ABranchId: String);
var
  LBody: TJSONObject;
  LBodyObj: TObject;
  LBranch: TServiceBranchInfo;
  LError: String;
  LResp: TJSONObject;
  LStatus: TServiceStatus;
  LTitle: String;
  LToken: String;
begin
  if not ParseBodyObject(ARequest, AResponse, LBodyObj) then
  begin
    Exit;
  end;
  LBody := TJSONObject(LBodyObj);
  try
    if not JsonGetString(LBody, 'title', LTitle) then
    begin
      SendError(AResponse, ssInvalidRequest, 'title is required');
      Exit;
    end;
    LToken := ExtractBearerToken(ARequest.Authorization);
    FLock.Acquire;
    try
      LStatus := FService.RenameBranch(LToken, ABranchId, LTitle,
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

procedure TMuseServiceHttpHandler.HandleArchiveBranch(
  const ARequest: TFPHTTPConnectionRequest;
  const AResponse: TFPHTTPConnectionResponse; const ABranchId: String);
var
  LArchived: Boolean;
  LBody: TJSONObject;
  LBodyObj: TObject;
  LBranch: TServiceBranchInfo;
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
    if not JsonGetBool(LBody, 'archived', LArchived) then
    begin
      SendError(AResponse, ssInvalidRequest, 'archived boolean is required');
      Exit;
    end;
    LToken := ExtractBearerToken(ARequest.Authorization);
    FLock.Acquire;
    try
      LStatus := FService.ArchiveBranch(LToken, ABranchId, LArchived,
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

procedure TMuseServiceHttpHandler.HandleDeleteBranch(
  const ARequest: TFPHTTPConnectionRequest;
  const AResponse: TFPHTTPConnectionResponse; const ABranchId: String);
var
  LError: String;
  LResp: TJSONObject;
  LStatus: TServiceStatus;
  LToken: String;
begin
  LToken := ExtractBearerToken(ARequest.Authorization);
  FLock.Acquire;
  try
    LStatus := FService.DeleteBranch(LToken, ABranchId, LError);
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

procedure TMuseServiceHttpHandler.HandleExportTurnCheckpointGet(
  const ARequest: TFPHTTPConnectionRequest;
  const AResponse: TFPHTTPConnectionResponse; const ATurnId: String);
var
  LBytes: TBytes;
  LError: String;
  LReference: String;
  LResp: TJSONObject;
  LStatus: TServiceStatus;
  LToken: String;
  LVersion: Integer;
begin
  LToken := ExtractBearerToken(ARequest.Authorization);
  FLock.Acquire;
  try
    LStatus := FService.ExportCheckpoint(LToken, ATurnId, LBytes,
      LVersion, LReference, LError);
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
end;

procedure TMuseServiceHttpHandler.HandleForkBranch(
  const ARequest: TFPHTTPConnectionRequest;
  const AResponse: TFPHTTPConnectionResponse);
var
  LBody: TJSONObject;
  LBodyObj: TObject;
  LBranch: TServiceBranchInfo;
  LBytes: TBytes;
  LDeclaredLength: Int64;
  LForkReq: TServiceForkRequest;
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

    LForkReq := Default(TServiceForkRequest);
    LForkReq.SourceBranchId := JsonOptString(LBody, 'source_branch_id', '');
    LForkReq.SourceTurnId := JsonOptString(LBody, 'source_turn_id',
      JsonOptString(LBody, 'parent_turn_id', ''));
    LForkReq.SourceGraphRef := JsonOptString(LBody, 'source_graph_ref',
      JsonOptString(LBody, 'parent_graph_ref', ''));
    LForkReq.RequestId := JsonOptString(LBody, 'request_id', '');
    LForkReq.TargetModelId := JsonOptString(LBody, 'target_model_id',
      JsonOptString(LBody, 'model_id', ''));
    LForkReq.TargetRevisionId := JsonOptString(LBody, 'target_revision_id',
      JsonOptString(LBody, 'revision_id', ''));
    LForkReq.Title := JsonOptString(LBody, 'title', '');
    LForkReq.DeclaredByteLength := LDeclaredLength;
    LForkReq.PromptBytes := BytesToRaw(LBytes);
    LForkReq.RebindOnly := JsonOptBool(LBody, 'rebind_only', False);
    LForkReq.AdaptiveWork := JsonOptBool(LBody, 'adaptive_work', False);
    LForkReq.UseOptions := JsonOptBool(LBody, 'use_options', False);
    LOptsObj := JsonOptObject(LBody, 'options');
    if LOptsObj <> nil then
    begin
      if LForkReq.AdaptiveWork then
      begin
        JsonToOptions(LOptsObj, LForkReq.Options,
          AdaptiveWorkLimits(DefaultGenerationOptions));
      end
      else
      begin
        JsonToOptions(LOptsObj, LForkReq.Options);
      end;
      if LBody.Find('use_options') = nil then
      begin
        LForkReq.UseOptions := True;
      end;
    end
    else
    begin
      if LForkReq.AdaptiveWork then
      begin
        LForkReq.Options := AdaptiveWorkLimits(DefaultGenerationOptions);
      end
      else
      begin
        LForkReq.Options := DefaultGenerationOptions;
      end;
    end;

    LToken := ExtractBearerToken(ARequest.Authorization);
    FLock.Acquire;
    try
      LStatus := FService.ForkBranchFromTurn(LToken, LForkReq, LBranch,
        LGenResp);
    finally
      FLock.Release;
    end;
    LResp := TJSONObject.Create;
    try
      LResp.Add('status', ServiceStatusName(LStatus));
      LResp.Add('error', LGenResp.ErrorMessage);
      LResp.Add('branch', BranchToJson(LBranch));
      LResp.Add('response', GenerateResponseToJson(LStatus, LGenResp));
      SendJson(AResponse, ServiceHttpCodeForStatus(LStatus), LResp.AsJSON);
    finally
      LResp.Free;
    end;
  finally
    LBody.Free;
  end;
end;

procedure TMuseServiceHttpHandler.HandleCreateCollection(
  const ARequest: TFPHTTPConnectionRequest;
  const AResponse: TFPHTTPConnectionResponse);
var
  LBody: TJSONObject;
  LBodyObj: TObject;
  LCol: TServiceCollection;
  LError: String;
  LModelId: String;
  LName: String;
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
        (not JsonGetString(LBody, 'name', LName)) then
    begin
      SendError(AResponse, ssInvalidRequest,
        'model_id and name are required');
      Exit;
    end;
    LToken := ExtractBearerToken(ARequest.Authorization);
    FLock.Acquire;
    try
      LStatus := FService.CreateCollection(LToken, LModelId, LName,
        LCol, LError);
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
      LResp.Add('collection', CollectionToJson(LCol));
      SendJson(AResponse, 200, LResp.AsJSON);
    finally
      LResp.Free;
    end;
  finally
    LBody.Free;
  end;
end;

procedure TMuseServiceHttpHandler.HandleListCollections(
  const ARequest: TFPHTTPConnectionRequest;
  const AResponse: TFPHTTPConnectionResponse);
var
  LArr: TJSONArray;
  LCols: TServiceCollections;
  LError: String;
  LIndex: Integer;
  LModelId: String;
  LResp: TJSONObject;
  LStatus: TServiceStatus;
  LToken: String;
begin
  LToken := ExtractBearerToken(ARequest.Authorization);
  LModelId := RequestQueryValue(ARequest, 'model_id');
  FLock.Acquire;
  try
    LStatus := FService.ListCollections(LToken, LModelId, LCols, LError);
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
    for LIndex := 0 to High(LCols) do
    begin
      LArr.Add(CollectionToJson(LCols[LIndex]));
    end;
    LResp.Add('collections', LArr);
    SendJson(AResponse, 200, LResp.AsJSON);
  finally
    LResp.Free;
  end;
end;

procedure TMuseServiceHttpHandler.HandleGetCollection(
  const ARequest: TFPHTTPConnectionRequest;
  const AResponse: TFPHTTPConnectionResponse; const ACollectionId: String);
var
  LCol: TServiceCollection;
  LError: String;
  LResp: TJSONObject;
  LStatus: TServiceStatus;
  LToken: String;
begin
  LToken := ExtractBearerToken(ARequest.Authorization);
  FLock.Acquire;
  try
    LStatus := FService.GetCollection(LToken, ACollectionId, LCol, LError);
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
    LResp.Add('collection', CollectionToJson(LCol));
    SendJson(AResponse, 200, LResp.AsJSON);
  finally
    LResp.Free;
  end;
end;

procedure TMuseServiceHttpHandler.HandleStartSourceUpload(
  const ARequest: TFPHTTPConnectionRequest;
  const AResponse: TFPHTTPConnectionResponse; const ACollectionId: String);
var
  LBody: TJSONObject;
  LBodyObj: TObject;
  LContribId: String;
  LDisplayName: String;
  LError: String;
  LExpectedBytes: Int64;
  LReserved: Boolean;
  LResp: TJSONObject;
  LStatus: TServiceStatus;
  LToken: String;
  LUploadId: String;
begin
  if not ParseBodyObject(ARequest, AResponse, LBodyObj) then
  begin
    Exit;
  end;
  LBody := TJSONObject(LBodyObj);
  try
    if (not JsonGetString(LBody, 'display_name', LDisplayName)) or
        (not JsonGetInt64(LBody, 'expected_bytes', LExpectedBytes)) or
        (LExpectedBytes < 0) then
    begin
      SendError(AResponse, ssInvalidRequest,
        'display_name and nonnegative expected_bytes are required');
      Exit;
    end;
    LContribId := JsonOptString(LBody, 'contribution_id', '');
    LReserved := JsonOptBool(LBody, 'reserved_for_eval', False);
    LToken := ExtractBearerToken(ARequest.Authorization);
    FLock.Acquire;
    try
      LStatus := FService.StartSourceUpload(LToken, ACollectionId,
        LDisplayName, LContribId, LExpectedBytes, LReserved,
        LUploadId, LError);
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
      LResp.Add('upload_id', LUploadId);
      SendJson(AResponse, 200, LResp.AsJSON);
    finally
      LResp.Free;
    end;
  finally
    LBody.Free;
  end;
end;

procedure TMuseServiceHttpHandler.HandleAppendSourceChunk(
  const ARequest: TFPHTTPConnectionRequest;
  const AResponse: TFPHTTPConnectionResponse;
  const ACollectionId, AUploadId: String);
var
  LBody: TJSONObject;
  LBodyObj: TObject;
  LBytes: TBytes;
  LDeclaredLen: Int64;
  LError: String;
  LPayloadB64: String;
  LReceived: Int64;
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
    if (not JsonGetInt64(LBody, 'byte_length', LDeclaredLen)) or
        (LDeclaredLen < 0) then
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
    if Int64(Length(LBytes)) <> LDeclaredLen then
    begin
      SendError(AResponse, ssInvalidRequest,
        'Declared byte_length disagrees with decoded chunk length');
      Exit;
    end;
    LToken := ExtractBearerToken(ARequest.Authorization);
    FLock.Acquire;
    try
      LStatus := FService.AppendSourceChunk(LToken, ACollectionId, AUploadId,
        LBytes, LDeclaredLen, LReceived, LError);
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
      LResp.Add('received_bytes', LReceived);
      SendJson(AResponse, 200, LResp.AsJSON);
    finally
      LResp.Free;
    end;
  finally
    LBody.Free;
  end;
end;

procedure TMuseServiceHttpHandler.HandleFinishSourceUpload(
  const ARequest: TFPHTTPConnectionRequest;
  const AResponse: TFPHTTPConnectionResponse;
  const ACollectionId, AUploadId: String);
var
  LError: String;
  LItem: TServiceSourceItem;
  LResp: TJSONObject;
  LStatus: TServiceStatus;
  LToken: String;
begin
  LToken := ExtractBearerToken(ARequest.Authorization);
  FLock.Acquire;
  try
    LStatus := FService.FinishSourceUpload(LToken, ACollectionId, AUploadId,
      LItem, LError);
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
    LResp.Add('item', SourceItemToJson(LItem, 0));
    SendJson(AResponse, 200, LResp.AsJSON);
  finally
    LResp.Free;
  end;
end;

procedure TMuseServiceHttpHandler.HandleRemoveCollectionSource(
  const ARequest: TFPHTTPConnectionRequest;
  const AResponse: TFPHTTPConnectionResponse; const ACollectionId: String);
var
  LBody: TJSONObject;
  LBodyObj: TObject;
  LContribId: String;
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
    LContribId := JsonOptString(LBody, 'contribution_id', '');
    if LContribId = '' then
    begin
      LContribId := JsonOptString(LBody, 'item_id', '');
    end;
    if LContribId = '' then
    begin
      SendError(AResponse, ssInvalidRequest,
        'contribution_id or item_id is required');
      Exit;
    end;
    LToken := ExtractBearerToken(ARequest.Authorization);
    FLock.Acquire;
    try
      LStatus := FService.RemoveCollectionSource(LToken, ACollectionId,
        LContribId, LError);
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

procedure TMuseServiceHttpHandler.HandleDiffCollection(
  const ARequest: TFPHTTPConnectionRequest;
  const AResponse: TFPHTTPConnectionResponse; const ACollectionId: String);
var
  LBaseRev: String;
  LBody: TJSONObject;
  LBodyObj: TObject;
  LDiff: TServiceCollectionDiff;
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
    LBaseRev := JsonOptString(LBody, 'base_revision', '');
    LToken := ExtractBearerToken(ARequest.Authorization);
    FLock.Acquire;
    try
      LStatus := FService.DiffCollection(LToken, ACollectionId, LBaseRev,
        LDiff, LError);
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
      LResp.Add('diff', DiffToJson(LDiff));
      SendJson(AResponse, 200, LResp.AsJSON);
    finally
      LResp.Free;
    end;
  finally
    LBody.Free;
  end;
end;

procedure TMuseServiceHttpHandler.HandleFreezeSelection(
  const ARequest: TFPHTTPConnectionRequest;
  const AResponse: TFPHTTPConnectionResponse; const ACollectionId: String);
var
  LBaseRev: String;
  LBody: TJSONObject;
  LBodyObj: TObject;
  LError: String;
  LResp: TJSONObject;
  LSelection: TServiceSelection;
  LStatus: TServiceStatus;
  LToken: String;
begin
  if not ParseBodyObject(ARequest, AResponse, LBodyObj) then
  begin
    Exit;
  end;
  LBody := TJSONObject(LBodyObj);
  try
    LBaseRev := JsonOptString(LBody, 'base_revision', '');
    LToken := ExtractBearerToken(ARequest.Authorization);
    FLock.Acquire;
    try
      LStatus := FService.FreezeSelection(LToken, ACollectionId, LBaseRev,
        LSelection, LError);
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
      LResp.Add('selection', SelectionToJson(LSelection));
      SendJson(AResponse, 200, LResp.AsJSON);
    finally
      LResp.Free;
    end;
  finally
    LBody.Free;
  end;
end;

procedure TMuseServiceHttpHandler.HandleListSelections(
  const ARequest: TFPHTTPConnectionRequest;
  const AResponse: TFPHTTPConnectionResponse);
var
  LArr: TJSONArray;
  LError: String;
  LIndex: Integer;
  LModelId: String;
  LResp: TJSONObject;
  LSelections: TServiceSelections;
  LStatus: TServiceStatus;
  LToken: String;
begin
  LToken := ExtractBearerToken(ARequest.Authorization);
  LModelId := RequestQueryValue(ARequest, 'model_id');
  FLock.Acquire;
  try
    LStatus := FService.ListSelections(LToken, LModelId, LSelections, LError);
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
    for LIndex := 0 to High(LSelections) do
    begin
      LArr.Add(SelectionToJson(LSelections[LIndex]));
    end;
    LResp.Add('selections', LArr);
    SendJson(AResponse, 200, LResp.AsJSON);
  finally
    LResp.Free;
  end;
end;

procedure TMuseServiceHttpHandler.HandleGetSelection(
  const ARequest: TFPHTTPConnectionRequest;
  const AResponse: TFPHTTPConnectionResponse; const ASelectionId: String);
var
  LError: String;
  LResp: TJSONObject;
  LSelection: TServiceSelection;
  LStatus: TServiceStatus;
  LToken: String;
begin
  LToken := ExtractBearerToken(ARequest.Authorization);
  FLock.Acquire;
  try
    LStatus := FService.GetSelection(LToken, ASelectionId, LSelection,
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
    LResp.Add('selection', SelectionToJson(LSelection));
    SendJson(AResponse, 200, LResp.AsJSON);
  finally
    LResp.Free;
  end;
end;

procedure TMuseServiceHttpHandler.HandleStartLearningJob(
  const ARequest: TFPHTTPConnectionRequest;
  const AResponse: TFPHTTPConnectionResponse);
var
  LBody: TJSONObject;
  LBodyObj: TObject;
  LError: String;
  LJob: TServiceLearningJob;
  LJobReq: TServiceJobRequest;
  LMode: TStageMode;
  LModeText: String;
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
    LModeText := JsonOptString(LBody, 'mode', 'rebuild');
    if not TryParseStageMode(LModeText, LMode) then
    begin
      SendError(AResponse, ssInvalidRequest,
        'mode must be rebuild or incremental');
      Exit;
    end;
    LJobReq := Default(TServiceJobRequest);
    LJobReq.RequestId := JsonOptString(LBody, 'request_id', '');
    LJobReq.ModelId := JsonOptString(LBody, 'model_id', '');
    LJobReq.SelectionId := JsonOptString(LBody, 'selection_id', '');
    LJobReq.CollectionId := JsonOptString(LBody, 'collection_id', '');
    LJobReq.BaseRevision := JsonOptString(LBody, 'base_revision', '');
    LJobReq.TargetRevision := JsonOptString(LBody, 'target_revision', '');
    LJobReq.Mode := LMode;
    LJobReq.EnableClouds := JsonOptBool(LBody, 'enable_clouds', False);
    LJobReq.CancelBeforeBuild := JsonOptBool(LBody, 'cancel_before_build',
      False);
    LJobReq.CancelBeforeWrite := JsonOptBool(LBody, 'cancel_before_write',
      False);
    LToken := ExtractBearerToken(ARequest.Authorization);
    FLock.Acquire;
    try
      LStatus := FService.StartLearningJob(LToken, LJobReq, LJob, LError);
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
      LResp.Add('job', JobToJson(LJob));
      SendJson(AResponse, 200, LResp.AsJSON);
    finally
      LResp.Free;
    end;
  finally
    LBody.Free;
  end;
end;

procedure TMuseServiceHttpHandler.HandleStartThemisPretrain(
  const ARequest: TFPHTTPConnectionRequest;
  const AResponse: TFPHTTPConnectionResponse);
var
  LBody: TJSONObject;
  LBodyObject: TObject;
  LError: String;
  LJob: TServiceThemisJob;
  LResponse: TJSONObject;
  LStatus: TServiceStatus;
  LToken: String;
begin
  if not ParseBodyObject(ARequest, AResponse, LBodyObject) then Exit;
  LBody := TJSONObject(LBodyObject);
  try
    LToken := ExtractBearerToken(ARequest.Authorization);
    FLock.Acquire;
    try
      LStatus := FService.StartThemisPretrain(LToken,
        JsonOptString(LBody, 'request_id', ''),
        JsonOptString(LBody, 'model_id', ''),
        JsonOptString(LBody, 'collection_id', ''),
        JsonOptString(LBody, 'contribution_id', ''),
        JsonOptInt64(LBody, 'bytes', 0), JsonOptInt(LBody, 'pairs', 0),
        JsonOptBool(LBody, 'examples', False), LJob, LError);
    finally
      FLock.Release;
    end;
    if LStatus <> ssOk then
    begin
      SendError(AResponse, LStatus, LError);
      Exit;
    end;
    LResponse := TJSONObject.Create;
    try
      LResponse.Add('status', ServiceStatusName(LStatus));
      LResponse.Add('error', '');
      LResponse.Add('job', ThemisJobToJson(LJob));
      SendJson(AResponse, 200, LResponse.AsJSON);
    finally
      LResponse.Free;
    end;
  finally
    LBody.Free;
  end;
end;

procedure TMuseServiceHttpHandler.HandleStartThemisLearn(
  const ARequest: TFPHTTPConnectionRequest;
  const AResponse: TFPHTTPConnectionResponse);
var
  LBody: TJSONObject;
  LBodyObject: TObject;
  LError: String;
  LJob: TServiceThemisJob;
  LResponse: TJSONObject;
  LStatus: TServiceStatus;
  LToken: String;
begin
  if not ParseBodyObject(ARequest, AResponse, LBodyObject) then Exit;
  LBody := TJSONObject(LBodyObject);
  try
    LToken := ExtractBearerToken(ARequest.Authorization);
    FLock.Acquire;
    try
      LStatus := FService.StartThemisLearn(LToken,
        JsonOptString(LBody, 'request_id', ''),
        JsonOptString(LBody, 'model_id', ''),
        JsonOptString(LBody, 'collection_id', ''),
        JsonOptString(LBody, 'contribution_id', ''),
        JsonOptString(LBody, 'profile_id', ''),
        JsonOptInt64(LBody, 'bytes', 0), JsonOptInt(LBody, 'bits', 20),
        LJob, LError);
    finally
      FLock.Release;
    end;
    if LStatus <> ssOk then
    begin
      SendError(AResponse, LStatus, LError);
      Exit;
    end;
    LResponse := TJSONObject.Create;
    try
      LResponse.Add('status', ServiceStatusName(LStatus));
      LResponse.Add('error', '');
      LResponse.Add('job', ThemisJobToJson(LJob));
      SendJson(AResponse, 200, LResponse.AsJSON);
    finally
      LResponse.Free;
    end;
  finally
    LBody.Free;
  end;
end;

procedure TMuseServiceHttpHandler.HandleGetThemisJob(
  const ARequest: TFPHTTPConnectionRequest;
  const AResponse: TFPHTTPConnectionResponse; const AJobId: String);
var
  LError: String;
  LJob: TServiceThemisJob;
  LResponse: TJSONObject;
  LStatus: TServiceStatus;
  LToken: String;
begin
  LToken := ExtractBearerToken(ARequest.Authorization);
  FLock.Acquire;
  try
    LStatus := FService.GetThemisJob(LToken, AJobId, LJob, LError);
  finally
    FLock.Release;
  end;
  if LStatus <> ssOk then
  begin
    SendError(AResponse, LStatus, LError);
    Exit;
  end;
  LResponse := TJSONObject.Create;
  try
    LResponse.Add('status', ServiceStatusName(LStatus));
    LResponse.Add('error', '');
    LResponse.Add('job', ThemisJobToJson(LJob));
    SendJson(AResponse, 200, LResponse.AsJSON);
  finally
    LResponse.Free;
  end;
end;

procedure TMuseServiceHttpHandler.HandleGetThemisProfile(
  const ARequest: TFPHTTPConnectionRequest;
  const AResponse: TFPHTTPConnectionResponse; const AProfileId: String);
var
  LError: String;
  LProfile: TServiceThemisProfile;
  LResponse: TJSONObject;
  LStatus: TServiceStatus;
  LToken: String;
begin
  LToken := ExtractBearerToken(ARequest.Authorization);
  FLock.Acquire;
  try
    LStatus := FService.GetThemisProfile(LToken, AProfileId, LProfile, LError);
  finally
    FLock.Release;
  end;
  if LStatus <> ssOk then
  begin
    SendError(AResponse, LStatus, LError);
    Exit;
  end;
  LResponse := TJSONObject.Create;
  try
    LResponse.Add('status', ServiceStatusName(LStatus));
    LResponse.Add('error', '');
    LResponse.Add('profile', ThemisProfileToJson(LProfile));
    SendJson(AResponse, 200, LResponse.AsJSON);
  finally
    LResponse.Free;
  end;
end;

procedure TMuseServiceHttpHandler.HandleListLearningJobs(
  const ARequest: TFPHTTPConnectionRequest;
  const AResponse: TFPHTTPConnectionResponse);
var
  LArr: TJSONArray;
  LError: String;
  LIndex: Integer;
  LJobs: TServiceLearningJobs;
  LModelId: String;
  LResp: TJSONObject;
  LStatus: TServiceStatus;
  LToken: String;
begin
  LToken := ExtractBearerToken(ARequest.Authorization);
  LModelId := RequestQueryValue(ARequest, 'model_id');
  FLock.Acquire;
  try
    LStatus := FService.ListLearningJobs(LToken, LModelId, LJobs, LError);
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
    for LIndex := 0 to High(LJobs) do
    begin
      LArr.Add(JobToJson(LJobs[LIndex]));
    end;
    LResp.Add('jobs', LArr);
    SendJson(AResponse, 200, LResp.AsJSON);
  finally
    LResp.Free;
  end;
end;

procedure TMuseServiceHttpHandler.HandleGetLearningJob(
  const ARequest: TFPHTTPConnectionRequest;
  const AResponse: TFPHTTPConnectionResponse; const AJobId: String);
var
  LError: String;
  LJob: TServiceLearningJob;
  LResp: TJSONObject;
  LStatus: TServiceStatus;
  LToken: String;
begin
  LToken := ExtractBearerToken(ARequest.Authorization);
  FLock.Acquire;
  try
    LStatus := FService.GetLearningJob(LToken, AJobId, LJob, LError);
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
    LResp.Add('job', JobToJson(LJob));
    SendJson(AResponse, 200, LResp.AsJSON);
  finally
    LResp.Free;
  end;
end;

procedure TMuseServiceHttpHandler.HandleCancelLearningJob(
  const ARequest: TFPHTTPConnectionRequest;
  const AResponse: TFPHTTPConnectionResponse; const AJobId: String);
var
  LError: String;
  LJob: TServiceLearningJob;
  LResp: TJSONObject;
  LStatus: TServiceStatus;
  LToken: String;
begin
  LToken := ExtractBearerToken(ARequest.Authorization);
  FLock.Acquire;
  try
    LStatus := FService.CancelLearningJob(LToken, AJobId, LJob, LError);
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
    LResp.Add('job', JobToJson(LJob));
    SendJson(AResponse, 200, LResp.AsJSON);
  finally
    LResp.Free;
  end;
end;

procedure TMuseServiceHttpHandler.HandleListModelRevisions(
  const ARequest: TFPHTTPConnectionRequest;
  const AResponse: TFPHTTPConnectionResponse; const AModelId: String);
var
  LArr: TJSONArray;
  LDefaultRev: String;
  LError: String;
  LIndex: Integer;
  LResp: TJSONObject;
  LRevs: TServiceModelRevisionInfos;
  LStatus: TServiceStatus;
  LToken: String;
begin
  LToken := ExtractBearerToken(ARequest.Authorization);
  FLock.Acquire;
  try
    LStatus := FService.ListModelRevisions(LToken, AModelId, LDefaultRev,
      LRevs, LError);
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
    LResp.Add('default_revision', LDefaultRev);
    LArr := TJSONArray.Create;
    for LIndex := 0 to High(LRevs) do
    begin
      LArr.Add(ModelRevisionToJson(LRevs[LIndex]));
    end;
    LResp.Add('revisions', LArr);
    SendJson(AResponse, 200, LResp.AsJSON);
  finally
    LResp.Free;
  end;
end;

procedure TMuseServiceHttpHandler.HandlePublishRevision(
  const ARequest: TFPHTTPConnectionRequest;
  const AResponse: TFPHTTPConnectionResponse; const AModelId: String);
var
  LAudit: TServiceReleaseAuditEntry;
  LBody: TJSONObject;
  LBodyObj: TObject;
  LCurDefault: String;
  LError: String;
  LExpected: String;
  LReason: String;
  LResp: TJSONObject;
  LStatus: TServiceStatus;
  LTarget: String;
  LToken: String;
begin
  if not ParseBodyObject(ARequest, AResponse, LBodyObj) then
  begin
    Exit;
  end;
  LBody := TJSONObject(LBodyObj);
  try
    if not JsonGetString(LBody, 'target_revision', LTarget) then
    begin
      SendError(AResponse, ssInvalidRequest, 'target_revision is required');
      Exit;
    end;
    LExpected := JsonOptString(LBody, 'expected_default', '');
    LReason := JsonOptString(LBody, 'reason', '');
    LToken := ExtractBearerToken(ARequest.Authorization);
    FLock.Acquire;
    try
      LStatus := FService.PublishRevision(LToken, AModelId, LExpected,
        LTarget, LReason, LCurDefault, LAudit, LError);
    finally
      FLock.Release;
    end;
    if (LStatus <> ssOk) and (LCurDefault = '') and (LAudit.Action = '') then
    begin
      SendError(AResponse, LStatus, LError);
      Exit;
    end;
    LResp := TJSONObject.Create;
    try
      LResp.Add('status', ServiceStatusName(LStatus));
      LResp.Add('error', LError);
      LResp.Add('current_default', LCurDefault);
      LResp.Add('audit', ReleaseAuditToJson(LAudit));
      SendJson(AResponse, ServiceHttpCodeForStatus(LStatus), LResp.AsJSON);
    finally
      LResp.Free;
    end;
  finally
    LBody.Free;
  end;
end;

procedure TMuseServiceHttpHandler.HandleRollbackRevision(
  const ARequest: TFPHTTPConnectionRequest;
  const AResponse: TFPHTTPConnectionResponse; const AModelId: String);
var
  LAudit: TServiceReleaseAuditEntry;
  LBody: TJSONObject;
  LBodyObj: TObject;
  LCurDefault: String;
  LError: String;
  LExpected: String;
  LReason: String;
  LResp: TJSONObject;
  LStatus: TServiceStatus;
  LTarget: String;
  LToken: String;
begin
  if not ParseBodyObject(ARequest, AResponse, LBodyObj) then
  begin
    Exit;
  end;
  LBody := TJSONObject(LBodyObj);
  try
    if not JsonGetString(LBody, 'target_revision', LTarget) then
    begin
      SendError(AResponse, ssInvalidRequest, 'target_revision is required');
      Exit;
    end;
    LExpected := JsonOptString(LBody, 'expected_default', '');
    LReason := JsonOptString(LBody, 'reason', '');
    LToken := ExtractBearerToken(ARequest.Authorization);
    FLock.Acquire;
    try
      LStatus := FService.RollbackRevision(LToken, AModelId, LExpected,
        LTarget, LReason, LCurDefault, LAudit, LError);
    finally
      FLock.Release;
    end;
    if (LStatus <> ssOk) and (LCurDefault = '') and (LAudit.Action = '') then
    begin
      SendError(AResponse, LStatus, LError);
      Exit;
    end;
    LResp := TJSONObject.Create;
    try
      LResp.Add('status', ServiceStatusName(LStatus));
      LResp.Add('error', LError);
      LResp.Add('current_default', LCurDefault);
      LResp.Add('audit', ReleaseAuditToJson(LAudit));
      SendJson(AResponse, ServiceHttpCodeForStatus(LStatus), LResp.AsJSON);
    finally
      LResp.Free;
    end;
  finally
    LBody.Free;
  end;
end;

procedure TMuseServiceHttpHandler.HandleCollectModelArtifacts(
  const ARequest: TFPHTTPConnectionRequest;
  const AResponse: TFPHTTPConnectionResponse; const AModelId: String);
var
  LArr: TJSONArray;
  LError: String;
  LIndex: Integer;
  LProtected: TArgoRevisionIDs;
  LRemoved: Integer;
  LResp: TJSONObject;
  LStatus: TServiceStatus;
  LToken: String;
begin
  LToken := ExtractBearerToken(ARequest.Authorization);
  FLock.Acquire;
  try
    LStatus := FService.CollectModelArtifacts(LToken, AModelId, LRemoved,
      LProtected, LError);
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
    LResp.Add('removed_objects', LRemoved);
    LArr := TJSONArray.Create;
    for LIndex := 0 to High(LProtected) do
    begin
      LArr.Add(LProtected[LIndex]);
    end;
    LResp.Add('protected_revisions', LArr);
    SendJson(AResponse, 200, LResp.AsJSON);
  finally
    LResp.Free;
  end;
end;

procedure TMuseServiceHttpHandler.HandleListReleaseAudit(
  const ARequest: TFPHTTPConnectionRequest;
  const AResponse: TFPHTTPConnectionResponse; const AModelId: String);
var
  LArr: TJSONArray;
  LEntries: TServiceReleaseAuditEntries;
  LError: String;
  LIndex: Integer;
  LResp: TJSONObject;
  LStatus: TServiceStatus;
  LToken: String;
begin
  LToken := ExtractBearerToken(ARequest.Authorization);
  FLock.Acquire;
  try
    LStatus := FService.ListReleaseAudit(LToken, AModelId, LEntries, LError);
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
    for LIndex := 0 to High(LEntries) do
    begin
      LArr.Add(ReleaseAuditToJson(LEntries[LIndex]));
    end;
    LResp.Add('entries', LArr);
    SendJson(AResponse, 200, LResp.AsJSON);
  finally
    LResp.Free;
  end;
end;

procedure TMuseServiceHttpHandler.SendStaticNotFound(
  const AResponse: TFPHTTPConnectionResponse);
begin
  AResponse.Code := 404;
  AResponse.ContentType := 'text/plain; charset=utf-8';
  AResponse.CacheControl := 'no-store';
  AResponse.SetCustomHeader('X-Content-Type-Options', 'nosniff');
  AResponse.Content := 'Not found';
end;

function StaticMimeType(const AFileName: String; out AMime: String): Boolean;
var
  LExt: String;
begin
  LExt := LowerCase(ExtractFileExt(AFileName));
  if LExt = '.html' then
  begin
    AMime := 'text/html; charset=utf-8';
  end
  else if LExt = '.js' then
  begin
    AMime := 'application/javascript; charset=utf-8';
  end
  else if LExt = '.css' then
  begin
    AMime := 'text/css; charset=utf-8';
  end
  else if LExt = '.svg' then
  begin
    AMime := 'image/svg+xml';
  end
  else if (LExt = '.json') or (LExt = '.map') then
  begin
    AMime := 'application/json; charset=utf-8';
  end
  else if LExt = '.png' then
  begin
    AMime := 'image/png';
  end
  else if LExt = '.ico' then
  begin
    AMime := 'image/x-icon';
  end
  else if LExt = '.txt' then
  begin
    AMime := 'text/plain; charset=utf-8';
  end
  else
  begin
    AMime := '';
    Exit(False);
  end;
  Result := True;
end;

function IsSafeStaticPath(const ARawUri, APathInfo: String;
  out ARelativeSegments: TStringArray): Boolean;
var
  LChar: Char;
  LIndex: Integer;
  LLowerUri: String;
  LPath: String;
  LQPos: Integer;
  LSeg: String;
  LSegCount: Integer;
  LStart: Integer;
begin
  ARelativeSegments := nil;
  LLowerUri := LowerCase(ARawUri);
  if (Pos('..', LLowerUri) > 0) or (Pos('\', LLowerUri) > 0) or
      (Pos('%2e', LLowerUri) > 0) or (Pos('%5c', LLowerUri) > 0) or
      (Pos('%2f', LLowerUri) > 0) or (Pos('%00', LLowerUri) > 0) or
      (Pos(#0, ARawUri) > 0) then
  begin
    Exit(False);
  end;
  LPath := APathInfo;
  LQPos := Pos('?', LPath);
  if LQPos > 0 then
  begin
    LPath := Copy(LPath, 1, LQPos - 1);
  end;
  if (LPath = '') or (LPath = '/') then
  begin
    SetLength(ARelativeSegments, 1);
    ARelativeSegments[0] := 'index.html';
    Exit(True);
  end;
  if LPath[1] = '/' then
  begin
    Delete(LPath, 1, 1);
  end;
  if LPath = '' then
  begin
    SetLength(ARelativeSegments, 1);
    ARelativeSegments[0] := 'index.html';
    Exit(True);
  end;
  LSegCount := 0;
  LStart := 1;
  for LIndex := 1 to Length(LPath) + 1 do
  begin
    if (LIndex > Length(LPath)) or (LPath[LIndex] = '/') then
    begin
      LSeg := Copy(LPath, LStart, LIndex - LStart);
      if (LSeg = '') or (LSeg = '.') or (LSeg = '..') or
          (LSeg[1] = '.') or (Length(LSeg) > 128) then
      begin
        ARelativeSegments := nil;
        Exit(False);
      end;
      for LChar in LSeg do
      begin
        if not (LChar in ['a'..'z', 'A'..'Z', '0'..'9', '.', '_', '-']) then
        begin
          ARelativeSegments := nil;
          Exit(False);
        end;
      end;
      SetLength(ARelativeSegments, LSegCount + 1);
      ARelativeSegments[LSegCount] := LSeg;
      Inc(LSegCount);
      LStart := LIndex + 1;
    end;
  end;
  Result := (LSegCount > 0) and (LSegCount <= 8);
end;

function PathIsRegularNonSymlink(const APath: String;
  const AExpectDir: Boolean): Boolean;
{$IFDEF MSWINDOWS}
var
  LAttrs: Cardinal;
  LWide: UnicodeString;
begin
  LWide := UnicodeString(APath);
  LAttrs := WinGetFileAttributesW(PWideChar(LWide));
  if LAttrs = CWinInvalidFileAttributes then
  begin
    Exit(False);
  end;
  if (LAttrs and CWinFileAttrReparsePoint) <> 0 then
  begin
    Exit(False);
  end;
  if AExpectDir then
  begin
    Result := (LAttrs and CWinFileAttrDirectory) <> 0;
  end
  else
  begin
    Result := (LAttrs and CWinFileAttrDirectory) = 0;
  end;
end;
{$ELSE}
var
  LInfo: Stat;
begin
  if fpLStat(PChar(APath), LInfo) <> 0 then
  begin
    Exit(False);
  end;
  if fpS_ISLNK(LInfo.st_mode) then
  begin
    Exit(False);
  end;
  if AExpectDir then
  begin
    Result := fpS_ISDIR(LInfo.st_mode);
  end
  else
  begin
    Result := fpS_ISREG(LInfo.st_mode);
  end;
end;
{$ENDIF}

procedure TMuseServiceHttpHandler.HandleStaticAsset(
  const ARequest: TFPHTTPConnectionRequest;
  const AResponse: TFPHTTPConnectionResponse);
var
  LCurPath: String;
  LFileStream: TFileStream;
  LFullRoot: String;
  LFullTarget: String;
  LIndex: Integer;
  LMem: TMemoryStream;
  LMime: String;
  LRootPrefix: String;
  LSegments: TStringArray;
begin
  if (FWebRoot = '') or (not PathIsRegularNonSymlink(FWebRoot, True)) then
  begin
    SendStaticNotFound(AResponse);
    Exit;
  end;
  if not IsSafeStaticPath(ARequest.URI, ARequest.PathInfo, LSegments) then
  begin
    SendStaticNotFound(AResponse);
    Exit;
  end;
  LFullRoot := ExcludeTrailingPathDelimiter(ExpandFileName(FWebRoot));
  LCurPath := LFullRoot;
  for LIndex := 0 to High(LSegments) do
  begin
    LCurPath := IncludeTrailingPathDelimiter(LCurPath) + LSegments[LIndex];
    if LIndex < High(LSegments) then
    begin
      if not PathIsRegularNonSymlink(LCurPath, True) then
      begin
        SendStaticNotFound(AResponse);
        Exit;
      end;
    end;
  end;
  LFullTarget := ExpandFileName(LCurPath);
  LRootPrefix := IncludeTrailingPathDelimiter(LFullRoot);
  {$IFDEF MSWINDOWS}
  if not SameText(Copy(LFullTarget, 1, Length(LRootPrefix)), LRootPrefix) then
  {$ELSE}
  if Copy(LFullTarget, 1, Length(LRootPrefix)) <> LRootPrefix then
  {$ENDIF}
  begin
    SendStaticNotFound(AResponse);
    Exit;
  end;
  if (not PathIsRegularNonSymlink(LFullTarget, False)) or
      (not StaticMimeType(LFullTarget, LMime)) then
  begin
    SendStaticNotFound(AResponse);
    Exit;
  end;
  try
    LFileStream := TFileStream.Create(LFullTarget,
      fmOpenRead or fmShareDenyWrite);
    try
      if (LFileStream.Size < 0) or
          (LFileStream.Size > MuseServiceMaxStaticBytes) then
      begin
        SendStaticNotFound(AResponse);
        Exit;
      end;
      LMem := TMemoryStream.Create;
      if LFileStream.Size > 0 then
      begin
        LMem.CopyFrom(LFileStream, LFileStream.Size);
      end;
      LMem.Position := 0;
    finally
      LFileStream.Free;
    end;
  except
    on Exception do
    begin
      SendStaticNotFound(AResponse);
      Exit;
    end;
  end;
  AResponse.Code := 200;
  AResponse.ContentType := LMime;
  AResponse.CacheControl := 'no-store';
  AResponse.SetCustomHeader('X-Content-Type-Options', 'nosniff');
  AResponse.SetCustomHeader('Content-Security-Policy', MuseServiceStaticCsp);
  AResponse.SetCustomHeader('Referrer-Policy', 'no-referrer');
  AResponse.SetCustomHeader('X-Frame-Options', 'DENY');
  AResponse.ContentStream := LMem;
  AResponse.FreeContentStream := True;
end;

procedure TMuseServiceHttpHandler.HandleRequest(ASender: TObject;
  var ARequest: TFPHTTPConnectionRequest;
  var AResponse: TFPHTTPConnectionResponse);
var
  LIsApiRoute: Boolean;
  LMethod: String;
  LPath: String;
  LQPos: Integer;
  LSegs: TStringArray;
begin
  if ASender = nil then
  begin
    { Keep parameter referenced without altering handler behavior. }
  end;
  try
    AResponse.CacheControl := 'no-store';
    LMethod := ARequest.Method;
    LPath := ARequest.PathInfo;
    LQPos := Pos('?', LPath);
    if LQPos > 0 then
    begin
      LPath := Copy(LPath, 1, LQPos - 1);
    end;
    LIsApiRoute := (Copy(LPath, 1, 4) = '/v1/') or (LPath = '/v1');
    if (not LIsApiRoute) and (FWebRoot <> '') and (LMethod = 'GET') then
    begin
      HandleStaticAsset(ARequest, AResponse);
      Exit;
    end;
    if ARequest.GetCustomHeader(MuseServiceHeaderProtocol) <>
        IntToStr(MuseServiceProtocolVersion) then
    begin
      SendError(AResponse, ssInvalidRequest, 'Unsupported service protocol');
      Exit;
    end;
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
    else if (LMethod = 'POST') and (LPath = '/v1/admin/collections') then
    begin
      HandleCreateCollection(ARequest, AResponse);
    end
    else if (LMethod = 'GET') and (LPath = '/v1/admin/collections') then
    begin
      HandleListCollections(ARequest, AResponse);
    end
    else if (LMethod = 'GET') and (LPath = '/v1/admin/selections') then
    begin
      HandleListSelections(ARequest, AResponse);
    end
    else if (LMethod = 'POST') and
        (LPath = '/v1/admin/themis/pretrain') then
    begin
      HandleStartThemisPretrain(ARequest, AResponse);
    end
    else if (LMethod = 'POST') and
        (LPath = '/v1/admin/themis/learn') then
    begin
      HandleStartThemisLearn(ARequest, AResponse);
    end
    else if (LMethod = 'POST') and (LPath = '/v1/admin/jobs') then
    begin
      HandleStartLearningJob(ARequest, AResponse);
    end
    else if (LMethod = 'GET') and (LPath = '/v1/admin/jobs') then
    begin
      HandleListLearningJobs(ARequest, AResponse);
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
    else if (LMethod = 'POST') and (LPath = '/v1/branches/fork') then
    begin
      HandleForkBranch(ARequest, AResponse);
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
      LSegs := SplitPathSegments(LPath);
      if (Length(LSegs) = 4) and (LSegs[0] = 'v1') and
          (LSegs[1] = 'branches') and (LMethod = 'POST') and
          (LSegs[3] = 'rename') then
      begin
        HandleRenameBranch(ARequest, AResponse, LSegs[2]);
      end
      else if (Length(LSegs) = 4) and (LSegs[0] = 'v1') and
          (LSegs[1] = 'branches') and (LMethod = 'POST') and
          (LSegs[3] = 'archive') then
      begin
        HandleArchiveBranch(ARequest, AResponse, LSegs[2]);
      end
      else if (Length(LSegs) = 4) and (LSegs[0] = 'v1') and
          (LSegs[1] = 'branches') and (LMethod = 'POST') and
          (LSegs[3] = 'delete') then
      begin
        HandleDeleteBranch(ARequest, AResponse, LSegs[2]);
      end
      else if (Length(LSegs) = 4) and (LSegs[0] = 'v1') and
          (LSegs[1] = 'turns') and (LMethod = 'GET') and
          (LSegs[3] = 'checkpoint') then
      begin
        HandleExportTurnCheckpointGet(ARequest, AResponse, LSegs[2]);
      end
      else if (Length(LSegs) = 5) and (LSegs[0] = 'v1') and
          (LSegs[1] = 'admin') and (LSegs[2] = 'themis') and
          (LSegs[3] = 'jobs') and (LMethod = 'GET') then
      begin
        HandleGetThemisJob(ARequest, AResponse, LSegs[4]);
      end
      else if (Length(LSegs) = 5) and (LSegs[0] = 'v1') and
          (LSegs[1] = 'admin') and (LSegs[2] = 'themis') and
          (LSegs[3] = 'profiles') and (LMethod = 'GET') then
      begin
        HandleGetThemisProfile(ARequest, AResponse, LSegs[4]);
      end
      else if (Length(LSegs) = 4) and (LSegs[0] = 'v1') and
          (LSegs[1] = 'admin') and (LSegs[2] = 'collections') and
          (LMethod = 'GET') then
      begin
        HandleGetCollection(ARequest, AResponse, LSegs[3]);
      end
      else if (Length(LSegs) = 5) and (LSegs[0] = 'v1') and
          (LSegs[1] = 'admin') and (LSegs[2] = 'collections') and
          (LMethod = 'POST') and (LSegs[4] = 'diff') then
      begin
        HandleDiffCollection(ARequest, AResponse, LSegs[3]);
      end
      else if (Length(LSegs) = 5) and (LSegs[0] = 'v1') and
          (LSegs[1] = 'admin') and (LSegs[2] = 'collections') and
          (LMethod = 'POST') and (LSegs[4] = 'selections') then
      begin
        HandleFreezeSelection(ARequest, AResponse, LSegs[3]);
      end
      else if (Length(LSegs) = 6) and (LSegs[0] = 'v1') and
          (LSegs[1] = 'admin') and (LSegs[2] = 'collections') and
          (LMethod = 'POST') and (LSegs[4] = 'uploads') and
          (LSegs[5] = 'start') then
      begin
        HandleStartSourceUpload(ARequest, AResponse, LSegs[3]);
      end
      else if (Length(LSegs) = 6) and (LSegs[0] = 'v1') and
          (LSegs[1] = 'admin') and (LSegs[2] = 'collections') and
          (LMethod = 'POST') and (LSegs[4] = 'sources') and
          (LSegs[5] = 'remove') then
      begin
        HandleRemoveCollectionSource(ARequest, AResponse, LSegs[3]);
      end
      else if (Length(LSegs) = 7) and (LSegs[0] = 'v1') and
          (LSegs[1] = 'admin') and (LSegs[2] = 'collections') and
          (LMethod = 'POST') and (LSegs[4] = 'uploads') and
          (LSegs[6] = 'chunk') then
      begin
        HandleAppendSourceChunk(ARequest, AResponse, LSegs[3], LSegs[5]);
      end
      else if (Length(LSegs) = 7) and (LSegs[0] = 'v1') and
          (LSegs[1] = 'admin') and (LSegs[2] = 'collections') and
          (LMethod = 'POST') and (LSegs[4] = 'uploads') and
          (LSegs[6] = 'finish') then
      begin
        HandleFinishSourceUpload(ARequest, AResponse, LSegs[3], LSegs[5]);
      end
      else if (Length(LSegs) = 4) and (LSegs[0] = 'v1') and
          (LSegs[1] = 'admin') and (LSegs[2] = 'selections') and
          (LMethod = 'GET') then
      begin
        HandleGetSelection(ARequest, AResponse, LSegs[3]);
      end
      else if (Length(LSegs) = 4) and (LSegs[0] = 'v1') and
          (LSegs[1] = 'admin') and (LSegs[2] = 'jobs') and
          (LMethod = 'GET') then
      begin
        HandleGetLearningJob(ARequest, AResponse, LSegs[3]);
      end
      else if (Length(LSegs) = 5) and (LSegs[0] = 'v1') and
          (LSegs[1] = 'admin') and (LSegs[2] = 'jobs') and
          (LMethod = 'POST') and (LSegs[4] = 'cancel') then
      begin
        HandleCancelLearningJob(ARequest, AResponse, LSegs[3]);
      end
      else if (Length(LSegs) = 5) and (LSegs[0] = 'v1') and
          (LSegs[1] = 'admin') and (LSegs[2] = 'models') and
          (LMethod = 'GET') and (LSegs[4] = 'revisions') then
      begin
        HandleListModelRevisions(ARequest, AResponse, LSegs[3]);
      end
      else if (Length(LSegs) = 5) and (LSegs[0] = 'v1') and
          (LSegs[1] = 'admin') and (LSegs[2] = 'models') and
          (LMethod = 'POST') and (LSegs[4] = 'publish') then
      begin
        HandlePublishRevision(ARequest, AResponse, LSegs[3]);
      end
      else if (Length(LSegs) = 5) and (LSegs[0] = 'v1') and
          (LSegs[1] = 'admin') and (LSegs[2] = 'models') and
          (LMethod = 'POST') and (LSegs[4] = 'rollback') then
      begin
        HandleRollbackRevision(ARequest, AResponse, LSegs[3]);
      end
      else if (Length(LSegs) = 5) and (LSegs[0] = 'v1') and
          (LSegs[1] = 'admin') and (LSegs[2] = 'models') and
          (LMethod = 'POST') and (LSegs[4] = 'collect') then
      begin
        HandleCollectModelArtifacts(ARequest, AResponse, LSegs[3]);
      end
      else if (Length(LSegs) = 5) and (LSegs[0] = 'v1') and
          (LSegs[1] = 'admin') and (LSegs[2] = 'models') and
          (LMethod = 'GET') and (LSegs[4] = 'audit') then
      begin
        HandleListReleaseAudit(ARequest, AResponse, LSegs[3]);
      end
      else
      begin
        SendError(AResponse, ssNotFound, 'Unknown service endpoint');
      end;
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

function TMuseServiceHttpServer.GetWebRoot: String;
begin
  Result := FHandler.WebRoot;
end;

procedure TMuseServiceHttpServer.SetWebRoot(const AValue: String);
begin
  FHandler.WebRoot := AValue;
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

function TMuseServiceHttpClient.RawGet(const APath: String;
  out AHttpCode: Integer; out AHeaders, ABody, AError: String): Boolean;
var
  LClient: TFPHTTPClient;
  LRespRaw: RawByteString;
  LRespStream: TBoundedResponseStream;
begin
  Result := False;
  AHttpCode := 0;
  AHeaders := '';
  ABody := '';
  AError := '';
  ValidateConfiguration;
  LClient := TMuseHttpClient.Create(nil);
  LRespStream := TBoundedResponseStream.Create;
  LRespStream.Limit := FMaxResponseBytes;
  try
    LClient.ConnectTimeout := FConnectTimeout;
    LClient.IOTimeout := FIOTimeout;
    LClient.AllowRedirect := False;
    try
      LClient.HTTPMethod('GET', FBaseURL + APath, LRespStream,
        [200, 400, 401, 403, 404, 409, 413, 422, 500, 503]);
      AHttpCode := LClient.ResponseStatusCode;
      AHeaders := LClient.ResponseHeaders.Text;
      SetLength(LRespRaw, Integer(LRespStream.Size));
      if LRespStream.Size > 0 then
      begin
        Move(LRespStream.Memory^, LRespRaw[1], Integer(LRespStream.Size));
      end;
      ABody := String(LRespRaw);
      Result := True;
    except
      on LException: Exception do
      begin
        AError := LException.Message;
      end;
    end;
  finally
    LRespStream.Free;
    LClient.Free;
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
begin
  Result := SearchBranches(AToken, '', True, ABranches, AError);
end;

function TMuseServiceHttpClient.GetBranch(const AToken, ABranchId: String;
  out ABranch: TServiceBranchInfo; out AError: String): TServiceStatus;
var
  LBranchId: String;
  LCode: Integer;
  LObj: TJSONObject;
  LReq: TJSONObject;
  LRootObj: TObject;
begin
  LBranchId := ABranchId;
  ABranch := Default(TServiceBranchInfo);
  LReq := TJSONObject.Create;
  try
    LReq.Add('branch_id', LBranchId);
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
  LTurnId: String;
begin
  LTurnId := ATurnId;
  ATurn := Default(TServiceTurnInfo);
  LReq := TJSONObject.Create;
  try
    LReq.Add('turn_id', LTurnId);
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
    LReq.Add('adaptive_work', ARequest.AdaptiveWork);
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

function TMuseServiceHttpClient.RenameBranch(const AToken, ABranchId,
  ATitle: String; out ABranch: TServiceBranchInfo;
  out AError: String): TServiceStatus;
var
  LBranchId: String;
  LCode: Integer;
  LObj: TJSONObject;
  LPath: String;
  LReq: TJSONObject;
  LRootObj: TObject;
  LTitle: String;
begin
  LBranchId := ABranchId;
  LTitle := ATitle;
  ABranch := Default(TServiceBranchInfo);
  LPath := '/v1/branches/' + PercentEncode(LBranchId) + '/rename';
  LReq := TJSONObject.Create;
  try
    LReq.Add('title', LTitle);
    if not JsonRequest('POST', LPath, AToken, LReq.AsJSON, LCode, Result,
        LRootObj, AError) then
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
        AError := 'Invalid branch payload in rename response';
        Result := ssInternalError;
      end;
    end;
  finally
    LObj.Free;
  end;
end;

function TMuseServiceHttpClient.ArchiveBranch(const AToken, ABranchId: String;
  const AArchived: Boolean; out ABranch: TServiceBranchInfo;
  out AError: String): TServiceStatus;
var
  LBranchId: String;
  LCode: Integer;
  LObj: TJSONObject;
  LPath: String;
  LReq: TJSONObject;
  LRootObj: TObject;
begin
  LBranchId := ABranchId;
  ABranch := Default(TServiceBranchInfo);
  LPath := '/v1/branches/' + PercentEncode(LBranchId) + '/archive';
  LReq := TJSONObject.Create;
  try
    LReq.Add('archived', AArchived);
    if not JsonRequest('POST', LPath, AToken, LReq.AsJSON, LCode, Result,
        LRootObj, AError) then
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
        AError := 'Invalid branch payload in archive response';
        Result := ssInternalError;
      end;
    end;
  finally
    LObj.Free;
  end;
end;

function TMuseServiceHttpClient.DeleteBranch(const AToken, ABranchId: String;
  out AError: String): TServiceStatus;
var
  LCode: Integer;
  LPath: String;
  LRootObj: TObject;
begin
  LPath := '/v1/branches/' + PercentEncode(ABranchId) + '/delete';
  if not JsonRequest('POST', LPath, AToken, '{}', LCode, Result,
      LRootObj, AError) then
  begin
    Exit;
  end;
  LRootObj.Free;
end;

function TMuseServiceHttpClient.SearchBranches(const AToken, AQuery: String;
  const AIncludeArchived: Boolean; out ABranches: TServiceBranchInfos;
  out AError: String): TServiceStatus;
var
  LArr: TJSONArray;
  LCode: Integer;
  LIndex: Integer;
  LObj: TJSONObject;
  LPath: String;
  LRootObj: TObject;
  LSep: String;
begin
  ABranches := nil;
  LPath := '/v1/branches';
  LSep := '?';
  if AQuery <> '' then
  begin
    LPath := LPath + LSep + 'q=' + PercentEncode(AQuery);
    LSep := '&';
  end;
  if AIncludeArchived then
  begin
    LPath := LPath + LSep + 'include_archived=1';
  end;
  if not JsonRequest('GET', LPath, AToken, '', LCode, Result,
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

function TMuseServiceHttpClient.ListBranchTurnsPaged(const AToken,
  ABranchId: String; const AOffset, ALimit: Integer;
  out ATurns: TServiceTurnInfos; out ATotal: Integer;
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
  ATotal := 0;
  LReq := TJSONObject.Create;
  try
    LReq.Add('branch_id', ABranchId);
    LReq.Add('offset', AOffset);
    LReq.Add('limit', ALimit);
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
      ATotal := JsonOptInt(LObj, 'total', Length(ATurns));
    end;
  finally
    LObj.Free;
  end;
end;

function TMuseServiceHttpClient.ForkBranchFromTurn(const AToken: String;
  const ARequest: TServiceForkRequest; out ABranch: TServiceBranchInfo;
  out AResponse: TServiceGenerateResponse): TServiceStatus;
var
  LCode: Integer;
  LError: String;
  LObj: TJSONObject;
  LReq: TJSONObject;
  LRespObj: TJSONObject;
  LRootObj: TObject;
begin
  ABranch := Default(TServiceBranchInfo);
  AResponse := Default(TServiceGenerateResponse);
  LReq := TJSONObject.Create;
  try
    LReq.Add('source_branch_id', ARequest.SourceBranchId);
    LReq.Add('source_turn_id', ARequest.SourceTurnId);
    LReq.Add('parent_turn_id', ARequest.SourceTurnId);
    LReq.Add('source_graph_ref', ARequest.SourceGraphRef);
    LReq.Add('request_id', ARequest.RequestId);
    LReq.Add('target_model_id', ARequest.TargetModelId);
    LReq.Add('model_id', ARequest.TargetModelId);
    LReq.Add('target_revision_id', ARequest.TargetRevisionId);
    LReq.Add('revision_id', ARequest.TargetRevisionId);
    LReq.Add('title', ARequest.Title);
    LReq.Add('byte_length', ARequest.DeclaredByteLength);
    LReq.Add('payload_base64',
      EncodeWireBase64(RawToBytes(ARequest.PromptBytes)));
    LReq.Add('adaptive_work', ARequest.AdaptiveWork);
    LReq.Add('use_options', ARequest.UseOptions);
    LReq.Add('rebind_only', ARequest.RebindOnly);
    if ARequest.UseOptions then
    begin
      LReq.Add('options', OptionsToJson(ARequest.Options));
    end;
    if not JsonRequest('POST', '/v1/branches/fork', AToken, LReq.AsJSON,
        LCode, Result, LRootObj, LError) then
    begin
      AResponse.ErrorMessage := LError;
      Exit;
    end;
  finally
    LReq.Free;
  end;
  LObj := TJSONObject(LRootObj);
  try
    if JsonOptObject(LObj, 'branch') <> nil then
    begin
      JsonToBranch(JsonOptObject(LObj, 'branch'), ABranch);
    end;
    LRespObj := JsonOptObject(LObj, 'response');
    if LRespObj <> nil then
    begin
      if not JsonToGenerateResponse(LRespObj, AResponse) then
      begin
        AResponse := Default(TServiceGenerateResponse);
        AResponse.ErrorMessage := 'Malformed fork response payload';
        Result := ssInternalError;
      end;
    end;
    if (AResponse.ErrorMessage = '') and (LError <> '') then
    begin
      AResponse.ErrorMessage := LError;
    end;
  finally
    LObj.Free;
  end;
end;

function TMuseServiceHttpClient.CreateCollection(const AAdminToken, AModelId,
  AName: String; out ACollection: TServiceCollection;
  out AError: String): TServiceStatus;
var
  LCode: Integer;
  LObj: TJSONObject;
  LReq: TJSONObject;
  LRootObj: TObject;
begin
  ACollection := Default(TServiceCollection);
  LReq := TJSONObject.Create;
  try
    LReq.Add('model_id', AModelId);
    LReq.Add('name', AName);
    if not JsonRequest('POST', '/v1/admin/collections', AAdminToken,
        LReq.AsJSON, LCode, Result, LRootObj, AError) then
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
      if not JsonToCollection(JsonOptObject(LObj, 'collection'),
          ACollection) then
      begin
        AError := 'Invalid collection payload';
        Result := ssInternalError;
      end;
    end;
  finally
    LObj.Free;
  end;
end;

function TMuseServiceHttpClient.ListCollections(const AAdminToken,
  AModelId: String; out ACollections: TServiceCollections;
  out AError: String): TServiceStatus;
var
  LArr: TJSONArray;
  LCode: Integer;
  LIndex: Integer;
  LObj: TJSONObject;
  LPath: String;
  LRootObj: TObject;
begin
  ACollections := nil;
  LPath := '/v1/admin/collections';
  if AModelId <> '' then
  begin
    LPath := LPath + '?model_id=' + PercentEncode(AModelId);
  end;
  if not JsonRequest('GET', LPath, AAdminToken, '', LCode, Result,
      LRootObj, AError) then
  begin
    Exit;
  end;
  LObj := TJSONObject(LRootObj);
  try
    if Result = ssOk then
    begin
      LArr := JsonOptArray(LObj, 'collections');
      if LArr <> nil then
      begin
        SetLength(ACollections, LArr.Count);
        for LIndex := 0 to LArr.Count - 1 do
        begin
          if (LArr.Items[LIndex].JSONType <> jtObject) or
              (not JsonToCollection(TJSONObject(LArr.Items[LIndex]),
              ACollections[LIndex])) then
          begin
            ACollections := nil;
            AError := 'Invalid collection list entry';
            Exit(ssInternalError);
          end;
        end;
      end;
    end;
  finally
    LObj.Free;
  end;
end;

function TMuseServiceHttpClient.GetCollection(const AAdminToken,
  ACollectionId: String; out ACollection: TServiceCollection;
  out AError: String): TServiceStatus;
var
  LCode: Integer;
  LColId: String;
  LObj: TJSONObject;
  LPath: String;
  LRootObj: TObject;
begin
  LColId := ACollectionId;
  ACollection := Default(TServiceCollection);
  LPath := '/v1/admin/collections/' + PercentEncode(LColId);
  if not JsonRequest('GET', LPath, AAdminToken, '', LCode, Result,
      LRootObj, AError) then
  begin
    Exit;
  end;
  LObj := TJSONObject(LRootObj);
  try
    if Result = ssOk then
    begin
      if not JsonToCollection(JsonOptObject(LObj, 'collection'),
          ACollection) then
      begin
        AError := 'Invalid collection payload';
        Result := ssInternalError;
      end;
    end;
  finally
    LObj.Free;
  end;
end;

function TMuseServiceHttpClient.StartSourceUpload(const AAdminToken,
  ACollectionId, ADisplayName, AContributionId: String;
  const AExpectedBytes: Int64; const AReservedForEval: Boolean;
  out AUploadId, AError: String): TServiceStatus;
var
  LCode: Integer;
  LObj: TJSONObject;
  LPath: String;
  LReq: TJSONObject;
  LRootObj: TObject;
begin
  AUploadId := '';
  LPath := '/v1/admin/collections/' + PercentEncode(ACollectionId) +
    '/uploads/start';
  LReq := TJSONObject.Create;
  try
    LReq.Add('display_name', ADisplayName);
    LReq.Add('contribution_id', AContributionId);
    LReq.Add('expected_bytes', AExpectedBytes);
    LReq.Add('reserved_for_eval', AReservedForEval);
    if not JsonRequest('POST', LPath, AAdminToken, LReq.AsJSON, LCode,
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
      AUploadId := JsonOptString(LObj, 'upload_id', '');
      if AUploadId = '' then
      begin
        AError := 'Missing upload_id in start upload response';
        Result := ssInternalError;
      end;
    end;
  finally
    LObj.Free;
  end;
end;

function TMuseServiceHttpClient.AppendSourceChunk(const AAdminToken,
  ACollectionId, AUploadId: String; const AChunkBytes: TBytes;
  const ADeclaredLen: Int64; out AReceivedBytes: Int64;
  out AError: String): TServiceStatus;
var
  LCode: Integer;
  LObj: TJSONObject;
  LPath: String;
  LReq: TJSONObject;
  LRootObj: TObject;
begin
  AReceivedBytes := 0;
  LPath := '/v1/admin/collections/' + PercentEncode(ACollectionId) +
    '/uploads/' + PercentEncode(AUploadId) + '/chunk';
  LReq := TJSONObject.Create;
  try
    LReq.Add('byte_length', ADeclaredLen);
    LReq.Add('payload_base64', EncodeWireBase64(AChunkBytes));
    if not JsonRequest('POST', LPath, AAdminToken, LReq.AsJSON, LCode,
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
      AReceivedBytes := JsonOptInt64(LObj, 'received_bytes', 0);
    end;
  finally
    LObj.Free;
  end;
end;

function TMuseServiceHttpClient.FinishSourceUpload(const AAdminToken,
  ACollectionId, AUploadId: String; out AItem: TServiceSourceItem;
  out AError: String): TServiceStatus;
var
  LCode: Integer;
  LObj: TJSONObject;
  LPath: String;
  LRootObj: TObject;
begin
  AItem := Default(TServiceSourceItem);
  LPath := '/v1/admin/collections/' + PercentEncode(ACollectionId) +
    '/uploads/' + PercentEncode(AUploadId) + '/finish';
  if not JsonRequest('POST', LPath, AAdminToken, '{}', LCode, Result,
      LRootObj, AError) then
  begin
    Exit;
  end;
  LObj := TJSONObject(LRootObj);
  try
    if Result = ssOk then
    begin
      if not JsonToSourceItem(JsonOptObject(LObj, 'item'), AItem) then
      begin
        AError := 'Invalid source item payload';
        Result := ssInternalError;
      end;
    end;
  finally
    LObj.Free;
  end;
end;

function TMuseServiceHttpClient.RemoveCollectionSource(const AAdminToken,
  ACollectionId, AContributionId: String; out AError: String): TServiceStatus;
var
  LCode: Integer;
  LPath: String;
  LReq: TJSONObject;
  LRootObj: TObject;
begin
  LPath := '/v1/admin/collections/' + PercentEncode(ACollectionId) +
    '/sources/remove';
  LReq := TJSONObject.Create;
  try
    LReq.Add('contribution_id', AContributionId);
    LReq.Add('item_id', AContributionId);
    if not JsonRequest('POST', LPath, AAdminToken, LReq.AsJSON, LCode,
        Result, LRootObj, AError) then
    begin
      Exit;
    end;
  finally
    LReq.Free;
  end;
  LRootObj.Free;
end;

function TMuseServiceHttpClient.DiffCollection(const AAdminToken,
  ACollectionId, ABaseRevision: String; out ADiff: TServiceCollectionDiff;
  out AError: String): TServiceStatus;
var
  LCode: Integer;
  LObj: TJSONObject;
  LPath: String;
  LReq: TJSONObject;
  LRootObj: TObject;
begin
  ADiff := Default(TServiceCollectionDiff);
  LPath := '/v1/admin/collections/' + PercentEncode(ACollectionId) + '/diff';
  LReq := TJSONObject.Create;
  try
    LReq.Add('base_revision', ABaseRevision);
    if not JsonRequest('POST', LPath, AAdminToken, LReq.AsJSON, LCode,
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
      if not JsonToDiff(JsonOptObject(LObj, 'diff'), ADiff) then
      begin
        AError := 'Invalid collection diff payload';
        Result := ssInternalError;
      end;
    end;
  finally
    LObj.Free;
  end;
end;

function TMuseServiceHttpClient.FreezeSelection(const AAdminToken,
  ACollectionId, ABaseRevision: String; out ASelection: TServiceSelection;
  out AError: String): TServiceStatus;
var
  LCode: Integer;
  LObj: TJSONObject;
  LPath: String;
  LReq: TJSONObject;
  LRootObj: TObject;
begin
  ASelection := Default(TServiceSelection);
  LPath := '/v1/admin/collections/' + PercentEncode(ACollectionId) +
    '/selections';
  LReq := TJSONObject.Create;
  try
    LReq.Add('base_revision', ABaseRevision);
    if not JsonRequest('POST', LPath, AAdminToken, LReq.AsJSON, LCode,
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
      if not JsonToSelection(JsonOptObject(LObj, 'selection'),
          ASelection) then
      begin
        AError := 'Invalid selection payload';
        Result := ssInternalError;
      end;
    end;
  finally
    LObj.Free;
  end;
end;

function TMuseServiceHttpClient.GetSelection(const AAdminToken,
  ASelectionId: String; out ASelection: TServiceSelection;
  out AError: String): TServiceStatus;
var
  LCode: Integer;
  LObj: TJSONObject;
  LPath: String;
  LRootObj: TObject;
  LSelId: String;
begin
  LSelId := ASelectionId;
  ASelection := Default(TServiceSelection);
  LPath := '/v1/admin/selections/' + PercentEncode(LSelId);
  if not JsonRequest('GET', LPath, AAdminToken, '', LCode, Result,
      LRootObj, AError) then
  begin
    Exit;
  end;
  LObj := TJSONObject(LRootObj);
  try
    if Result = ssOk then
    begin
      if not JsonToSelection(JsonOptObject(LObj, 'selection'),
          ASelection) then
      begin
        AError := 'Invalid selection payload';
        Result := ssInternalError;
      end;
    end;
  finally
    LObj.Free;
  end;
end;

function TMuseServiceHttpClient.ListSelections(const AAdminToken,
  AModelId: String; out ASelections: TServiceSelections;
  out AError: String): TServiceStatus;
var
  LArr: TJSONArray;
  LCode: Integer;
  LIndex: Integer;
  LObj: TJSONObject;
  LPath: String;
  LRootObj: TObject;
begin
  ASelections := nil;
  LPath := '/v1/admin/selections';
  if AModelId <> '' then
  begin
    LPath := LPath + '?model_id=' + PercentEncode(AModelId);
  end;
  if not JsonRequest('GET', LPath, AAdminToken, '', LCode, Result,
      LRootObj, AError) then
  begin
    Exit;
  end;
  LObj := TJSONObject(LRootObj);
  try
    if Result = ssOk then
    begin
      LArr := JsonOptArray(LObj, 'selections');
      if LArr <> nil then
      begin
        SetLength(ASelections, LArr.Count);
        for LIndex := 0 to LArr.Count - 1 do
        begin
          if (LArr.Items[LIndex].JSONType <> jtObject) or
              (not JsonToSelection(TJSONObject(LArr.Items[LIndex]),
              ASelections[LIndex])) then
          begin
            ASelections := nil;
            AError := 'Invalid selection list entry';
            Exit(ssInternalError);
          end;
        end;
      end;
    end;
  finally
    LObj.Free;
  end;
end;

function TMuseServiceHttpClient.StartLearningJob(const AAdminToken: String;
  const ARequest: TServiceJobRequest; out AJob: TServiceLearningJob;
  out AError: String): TServiceStatus;
var
  LCode: Integer;
  LObj: TJSONObject;
  LReq: TJSONObject;
  LRootObj: TObject;
begin
  AJob := Default(TServiceLearningJob);
  LReq := TJSONObject.Create;
  try
    LReq.Add('request_id', ARequest.RequestId);
    LReq.Add('model_id', ARequest.ModelId);
    LReq.Add('selection_id', ARequest.SelectionId);
    LReq.Add('collection_id', ARequest.CollectionId);
    LReq.Add('base_revision', ARequest.BaseRevision);
    LReq.Add('target_revision', ARequest.TargetRevision);
    LReq.Add('mode', StageModeName(ARequest.Mode));
    LReq.Add('enable_clouds', ARequest.EnableClouds);
    LReq.Add('cancel_before_build', ARequest.CancelBeforeBuild);
    LReq.Add('cancel_before_write', ARequest.CancelBeforeWrite);
    if not JsonRequest('POST', '/v1/admin/jobs', AAdminToken, LReq.AsJSON,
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
      if not JsonToJob(JsonOptObject(LObj, 'job'), AJob) then
      begin
        AError := 'Invalid learning job payload';
        Result := ssInternalError;
      end;
    end;
  finally
    LObj.Free;
  end;
end;

function TMuseServiceHttpClient.ListLearningJobs(const AAdminToken,
  AModelId: String; out AJobs: TServiceLearningJobs;
  out AError: String): TServiceStatus;
var
  LArr: TJSONArray;
  LCode: Integer;
  LIndex: Integer;
  LObj: TJSONObject;
  LPath: String;
  LRootObj: TObject;
begin
  AJobs := nil;
  LPath := '/v1/admin/jobs';
  if AModelId <> '' then
  begin
    LPath := LPath + '?model_id=' + PercentEncode(AModelId);
  end;
  if not JsonRequest('GET', LPath, AAdminToken, '', LCode, Result,
      LRootObj, AError) then
  begin
    Exit;
  end;
  LObj := TJSONObject(LRootObj);
  try
    if Result = ssOk then
    begin
      LArr := JsonOptArray(LObj, 'jobs');
      if LArr <> nil then
      begin
        SetLength(AJobs, LArr.Count);
        for LIndex := 0 to LArr.Count - 1 do
        begin
          if (LArr.Items[LIndex].JSONType <> jtObject) or
              (not JsonToJob(TJSONObject(LArr.Items[LIndex]),
              AJobs[LIndex])) then
          begin
            AJobs := nil;
            AError := 'Invalid learning job list entry';
            Exit(ssInternalError);
          end;
        end;
      end;
    end;
  finally
    LObj.Free;
  end;
end;

function TMuseServiceHttpClient.GetLearningJob(const AAdminToken,
  AJobId: String; out AJob: TServiceLearningJob;
  out AError: String): TServiceStatus;
var
  LCode: Integer;
  LJobId: String;
  LObj: TJSONObject;
  LPath: String;
  LRootObj: TObject;
begin
  LJobId := AJobId;
  AJob := Default(TServiceLearningJob);
  LPath := '/v1/admin/jobs/' + PercentEncode(LJobId);
  if not JsonRequest('GET', LPath, AAdminToken, '', LCode, Result,
      LRootObj, AError) then
  begin
    Exit;
  end;
  LObj := TJSONObject(LRootObj);
  try
    if Result = ssOk then
    begin
      if not JsonToJob(JsonOptObject(LObj, 'job'), AJob) then
      begin
        AError := 'Invalid learning job payload';
        Result := ssInternalError;
      end;
    end;
  finally
    LObj.Free;
  end;
end;

function TMuseServiceHttpClient.CancelLearningJob(const AAdminToken,
  AJobId: String; out AJob: TServiceLearningJob;
  out AError: String): TServiceStatus;
var
  LCode: Integer;
  LJobId: String;
  LObj: TJSONObject;
  LPath: String;
  LRootObj: TObject;
begin
  LJobId := AJobId;
  AJob := Default(TServiceLearningJob);
  LPath := '/v1/admin/jobs/' + PercentEncode(LJobId) + '/cancel';
  if not JsonRequest('POST', LPath, AAdminToken, '{}', LCode, Result,
      LRootObj, AError) then
  begin
    Exit;
  end;
  LObj := TJSONObject(LRootObj);
  try
    if Result = ssOk then
    begin
      if not JsonToJob(JsonOptObject(LObj, 'job'), AJob) then
      begin
        AError := 'Invalid learning job payload';
        Result := ssInternalError;
      end;
    end;
  finally
    LObj.Free;
  end;
end;

function TMuseServiceHttpClient.ListModelRevisions(const AAdminToken,
  AModelId: String; out ADefaultRevision: String;
  out ARevisions: TServiceModelRevisionInfos;
  out AError: String): TServiceStatus;
var
  LArr: TJSONArray;
  LCode: Integer;
  LIndex: Integer;
  LObj: TJSONObject;
  LPath: String;
  LRootObj: TObject;
begin
  ADefaultRevision := '';
  ARevisions := nil;
  LPath := '/v1/admin/models/' + PercentEncode(AModelId) + '/revisions';
  if not JsonRequest('GET', LPath, AAdminToken, '', LCode, Result,
      LRootObj, AError) then
  begin
    Exit;
  end;
  LObj := TJSONObject(LRootObj);
  try
    if Result = ssOk then
    begin
      ADefaultRevision := JsonOptString(LObj, 'default_revision', '');
      LArr := JsonOptArray(LObj, 'revisions');
      if LArr <> nil then
      begin
        SetLength(ARevisions, LArr.Count);
        for LIndex := 0 to LArr.Count - 1 do
        begin
          if (LArr.Items[LIndex].JSONType <> jtObject) or
              (not JsonToModelRevision(TJSONObject(LArr.Items[LIndex]),
              ARevisions[LIndex])) then
          begin
            ARevisions := nil;
            AError := 'Invalid model revision entry';
            Exit(ssInternalError);
          end;
        end;
      end;
    end;
  finally
    LObj.Free;
  end;
end;

function TMuseServiceHttpClient.PublishRevision(const AAdminToken, AModelId,
  AExpectedDefault, ATargetRevision, AReason: String;
  out ACurrentDefault: String; out AAuditEntry: TServiceReleaseAuditEntry;
  out AError: String): TServiceStatus;
var
  LCode: Integer;
  LObj: TJSONObject;
  LPath: String;
  LReq: TJSONObject;
  LRootObj: TObject;
begin
  ACurrentDefault := '';
  AAuditEntry := Default(TServiceReleaseAuditEntry);
  LPath := '/v1/admin/models/' + PercentEncode(AModelId) + '/publish';
  LReq := TJSONObject.Create;
  try
    LReq.Add('expected_default', AExpectedDefault);
    LReq.Add('target_revision', ATargetRevision);
    LReq.Add('reason', AReason);
    if not JsonRequest('POST', LPath, AAdminToken, LReq.AsJSON, LCode,
        Result, LRootObj, AError) then
    begin
      Exit;
    end;
  finally
    LReq.Free;
  end;
  LObj := TJSONObject(LRootObj);
  try
    ACurrentDefault := JsonOptString(LObj, 'current_default', '');
    if JsonOptObject(LObj, 'audit') <> nil then
    begin
      JsonToReleaseAudit(JsonOptObject(LObj, 'audit'), AAuditEntry);
    end;
  finally
    LObj.Free;
  end;
end;

function TMuseServiceHttpClient.RollbackRevision(const AAdminToken, AModelId,
  AExpectedDefault, ATargetRevision, AReason: String;
  out ACurrentDefault: String; out AAuditEntry: TServiceReleaseAuditEntry;
  out AError: String): TServiceStatus;
var
  LCode: Integer;
  LObj: TJSONObject;
  LPath: String;
  LReq: TJSONObject;
  LRootObj: TObject;
begin
  ACurrentDefault := '';
  AAuditEntry := Default(TServiceReleaseAuditEntry);
  LPath := '/v1/admin/models/' + PercentEncode(AModelId) + '/rollback';
  LReq := TJSONObject.Create;
  try
    LReq.Add('expected_default', AExpectedDefault);
    LReq.Add('target_revision', ATargetRevision);
    LReq.Add('reason', AReason);
    if not JsonRequest('POST', LPath, AAdminToken, LReq.AsJSON, LCode,
        Result, LRootObj, AError) then
    begin
      Exit;
    end;
  finally
    LReq.Free;
  end;
  LObj := TJSONObject(LRootObj);
  try
    ACurrentDefault := JsonOptString(LObj, 'current_default', '');
    if JsonOptObject(LObj, 'audit') <> nil then
    begin
      JsonToReleaseAudit(JsonOptObject(LObj, 'audit'), AAuditEntry);
    end;
  finally
    LObj.Free;
  end;
end;

function TMuseServiceHttpClient.CollectModelArtifacts(const AAdminToken,
  AModelId: String; out ARemovedObjects: Integer;
  out AProtectedRevisions: TArgoRevisionIDs;
  out AError: String): TServiceStatus;
var
  LArr: TJSONArray;
  LCode: Integer;
  LIndex: Integer;
  LObj: TJSONObject;
  LPath: String;
  LRootObj: TObject;
begin
  ARemovedObjects := 0;
  AProtectedRevisions := nil;
  LPath := '/v1/admin/models/' + PercentEncode(AModelId) + '/collect';
  if not JsonRequest('POST', LPath, AAdminToken, '{}', LCode, Result,
      LRootObj, AError) then
  begin
    Exit;
  end;
  LObj := TJSONObject(LRootObj);
  try
    if Result = ssOk then
    begin
      ARemovedObjects := JsonOptInt(LObj, 'removed_objects', 0);
      LArr := JsonOptArray(LObj, 'protected_revisions');
      if LArr <> nil then
      begin
        SetLength(AProtectedRevisions, LArr.Count);
        for LIndex := 0 to LArr.Count - 1 do
        begin
          if LArr.Items[LIndex].JSONType = jtString then
          begin
            AProtectedRevisions[LIndex] := LArr.Strings[LIndex];
          end;
        end;
      end;
    end;
  finally
    LObj.Free;
  end;
end;

function TMuseServiceHttpClient.ListReleaseAudit(const AAdminToken,
  AModelId: String; out AEntries: TServiceReleaseAuditEntries;
  out AError: String): TServiceStatus;
var
  LArr: TJSONArray;
  LCode: Integer;
  LIndex: Integer;
  LObj: TJSONObject;
  LPath: String;
  LRootObj: TObject;
begin
  AEntries := nil;
  LPath := '/v1/admin/models/' + PercentEncode(AModelId) + '/audit';
  if not JsonRequest('GET', LPath, AAdminToken, '', LCode, Result,
      LRootObj, AError) then
  begin
    Exit;
  end;
  LObj := TJSONObject(LRootObj);
  try
    if Result = ssOk then
    begin
      LArr := JsonOptArray(LObj, 'entries');
      if LArr <> nil then
      begin
        SetLength(AEntries, LArr.Count);
        for LIndex := 0 to LArr.Count - 1 do
        begin
          if (LArr.Items[LIndex].JSONType <> jtObject) or
              (not JsonToReleaseAudit(TJSONObject(LArr.Items[LIndex]),
              AEntries[LIndex])) then
          begin
            AEntries := nil;
            AError := 'Invalid release audit entry';
            Exit(ssInternalError);
          end;
        end;
      end;
    end;
  finally
    LObj.Free;
  end;
end;

end.
