(*
Copyright (c) 2026 mr-highball
SPDX-License-Identifier: LicenseRef-Muse-NC-1.0
Muse - noncommercial research and use with attribution.
Commercial use requires written permission. See LICENSE and NOTICE.md.
*)
unit muse.service;

{$mode delphi}
{$H+}

interface

uses
  SysUtils,
  argo.store,
  muse.context,
  muse.generation,
  muse.model,
  muse.service.crypto,
  muse.service.store;

type
  TServiceStatus = (
    ssOk,
    ssInvalidRequest,
    ssUnauthorized,
    ssForbidden,
    ssNotFound,
    ssConflict,
    ssUnavailable,
    ssDamaged,
    ssIncompatible,
    ssNoCandidate,
    ssInternalError
  );

  TServiceAccountInfo = record
    Id: QWord;
    Username: String;
    Role: TServiceRole;
    Enabled: Boolean;
    SessionEpoch: QWord;
    CreatedUtc: Int64;
  end;
  TServiceAccountInfos = array of TServiceAccountInfo;

  TServiceModelInfo = record
    ModelId: String;
    DefaultRevision: String;
    Revisions: TArgoRevisionIDs;
  end;
  TServiceModelInfos = array of TServiceModelInfo;

  TServiceBranchInfo = record
    BranchId: String;
    ModelId: String;
    RevisionId: String;
    TipTurnId: String;
    CreatedUtc: Int64;
  end;
  TServiceBranchInfos = array of TServiceBranchInfo;

  TServiceTurnInfo = record
    TurnId: String;
    BranchId: String;
    ParentTurnId: String;
    RequestId: String;
    ModelId: String;
    RevisionId: String;
    PromptBytes: RawByteString;
    ReplyBytes: RawByteString;
    HasCandidate: Boolean;
    Reason: TGenerationReason;
    Diagnostic: TContextDiagnostic;
    Graph: TReplyGraph;
    Options: TGenerationOptions;
    SnapshotRef: String;
    ParentSnapshotRef: String;
    SnapshotVersion: Integer;
    ImportedCheckpoint: Boolean;
    CreatedUtc: Int64;
  end;
  TServiceTurnInfos = array of TServiceTurnInfo;

  TServiceGenerateRequest = record
    BranchId: String;
    ParentTurnId: String;
    ParentGraphRef: String;
    RequestId: String;
    ModelId: String;
    RevisionId: String;
    DeclaredByteLength: Int64;
    PromptBytes: RawByteString;
    Options: TGenerationOptions;
    UseOptions: Boolean;
    RebindOnly: Boolean;
  end;

  TServiceGenerateResponse = record
    Committed: Boolean;
    IdempotentReplay: Boolean;
    TurnId: String;
    BranchId: String;
    ParentTurnId: String;
    ModelId: String;
    RevisionId: String;
    GraphRef: String;
    ParentGraphRef: String;
    SnapshotVersion: Integer;
    ReplyBytes: RawByteString;
    ReplyByteLength: Int64;
    HasCandidate: Boolean;
    Reason: TGenerationReason;
    Graph: TReplyGraph;
    Diagnostic: TContextDiagnostic;
    Options: TGenerationOptions;
    ErrorMessage: String;
  end;

  IMuseServiceReaderProvider = interface
    ['{B31A92F4-7E4C-4601-8D2E-51C094B1A7F3}']
    function OpenReader(const AModelId, ARevisionId, AArgoRoot: String;
      out AReader: TMuseReader; out AError: String): TReadStatus;
  end;

  TMuseService = class
  private
    FArgoCacheCapacity: Integer;
    FHasher: IMusePasswordHasher;
    FReaderProvider: IMuseServiceReaderProvider;
    FStore: TMuseServiceStore;
    function Authenticate(const AToken: String; out AAccount: TServiceAccount;
      out AError: String): TServiceStatus;
    function AuthenticateAdmin(const AToken: String;
      out AAccount: TServiceAccount; out AError: String): TServiceStatus;
    function OpenPinnedReader(const AModel: TServiceModel;
      const ARevisionId: String; out AReader: TMuseReader;
      out AError: String): TServiceStatus;
    function GetFailNextTurnCommit: Boolean;
    procedure SetFailNextTurnCommit(const AValue: Boolean);
  public
    constructor Create(const AServiceRoot: String;
      const AHasher: IMusePasswordHasher = nil;
      const AArgoCacheCapacity: Integer = 64);
    destructor Destroy; override;

    { Account lifecycle & session management }
    function BootstrapAdmin(const AUsername, APassword: String;
      out AAccount: TServiceAccountInfo; out AError: String): TServiceStatus;
    function SignIn(const AUsername, APassword: String; out AToken: String;
      out AAccount: TServiceAccountInfo; out AError: String): TServiceStatus;
    function SignOut(const AToken: String; out AError: String): TServiceStatus;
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
      out AAccounts: TServiceAccountInfos; out AError: String): TServiceStatus;

    { Model registry (server paths never leave the service) }
    function RegisterModel(const AAdminToken, AModelId, AManagerRoot,
      AArgoRoot: String; out AError: String): TServiceStatus;
    function ListModels(const AToken: String; out AModels: TServiceModelInfos;
      out AError: String): TServiceStatus;

    { Owner-scoped branches, turns & checkpoints }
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

    { Generation & continuation }
    function GenerateTurn(const AToken: String;
      const ARequest: TServiceGenerateRequest;
      out AResponse: TServiceGenerateResponse): TServiceStatus;

    { Admin storage maintenance }
    function RecoverOrphanPin(const AAdminToken, AModelId, APinToken,
      AReason: String; out AOutcome: TArgoRecoveryOutcome;
      out AError: String): TServiceStatus;

    property FailNextTurnCommit: Boolean read GetFailNextTurnCommit
      write SetFailNextTurnCommit;
    property ReaderProvider: IMuseServiceReaderProvider read FReaderProvider
      write FReaderProvider;
  end;

function ServiceStatusName(const AStatus: TServiceStatus): String;

implementation

uses
  Classes,
  argo.identifiers,
  muse.lifecycle.lock;

const
  COpaqueAccessError = 'Resource is not accessible for this account';
  CMaximumPasswordLength = 1024;

function ServiceStatusName(const AStatus: TServiceStatus): String;
begin
  case AStatus of
    ssOk:
      Result := 'ok';
    ssInvalidRequest:
      Result := 'invalid_request';
    ssUnauthorized:
      Result := 'unauthorized';
    ssForbidden:
      Result := 'forbidden';
    ssNotFound:
      Result := 'not_found';
    ssConflict:
      Result := 'conflict';
    ssUnavailable:
      Result := 'unavailable';
    ssDamaged:
      Result := 'damaged';
    ssIncompatible:
      Result := 'incompatible';
    ssNoCandidate:
      Result := 'no_candidate';
  else
    Result := 'internal_error';
  end;
end;

function MapStoreError(const AStatus: TServiceStoreStatus): TServiceStatus;
begin
  case AStatus of
    sssOk:
      Result := ssOk;
    sssNotFound:
      Result := ssNotFound;
    sssConflict:
      Result := ssConflict;
    sssDamaged:
      Result := ssDamaged;
    sssInvalid:
      Result := ssInvalidRequest;
  else
    Result := ssUnavailable;
  end;
end;

function MapContextStatus(const AStatus: TContextStatus): TServiceStatus;
begin
  case AStatus of
    csReady:
      Result := ssOk;
    csMissing:
      Result := ssNotFound;
    csDamaged:
      Result := ssDamaged;
    csIncompatible:
      Result := ssIncompatible;
    csUnavailable:
      Result := ssUnavailable;
    csNoCandidate:
      Result := ssNoCandidate;
  else
    Result := ssInvalidRequest;
  end;
end;

function MapReadStatus(const AStatus: TReadStatus): TServiceStatus;
begin
  case AStatus of
    rsReady:
      Result := ssOk;
    rsMissing:
      Result := ssNotFound;
    rsDamaged:
      Result := ssDamaged;
    rsIncompatible:
      Result := ssIncompatible;
  else
    Result := ssUnavailable;
  end;
end;

function ProjectAccount(const AAccount: TServiceAccount): TServiceAccountInfo;
begin
  Result := Default(TServiceAccountInfo);
  Result.Id := AAccount.Id;
  Result.Username := AAccount.Username;
  Result.Role := AAccount.Role;
  Result.Enabled := AAccount.Enabled;
  Result.SessionEpoch := AAccount.SessionEpoch;
  Result.CreatedUtc := AAccount.CreatedUtc;
end;

function ProjectBranch(const ABranch: TServiceBranch): TServiceBranchInfo;
begin
  Result := Default(TServiceBranchInfo);
  Result.BranchId := ABranch.BranchId;
  Result.ModelId := ABranch.ModelId;
  Result.RevisionId := ABranch.RevisionId;
  Result.TipTurnId := ABranch.TipTurnId;
  Result.CreatedUtc := ABranch.CreatedUtc;
end;

function ProjectTurn(const ATurn: TServiceTurn): TServiceTurnInfo;
var
  LCopy: TServiceTurn;
begin
  LCopy := CopyServiceTurn(ATurn);
  Result := Default(TServiceTurnInfo);
  Result.TurnId := LCopy.TurnId;
  Result.BranchId := LCopy.BranchId;
  Result.ParentTurnId := LCopy.ParentTurnId;
  Result.RequestId := LCopy.RequestId;
  Result.ModelId := LCopy.ModelId;
  Result.RevisionId := LCopy.RevisionId;
  Result.PromptBytes := LCopy.PromptBytes;
  Result.ReplyBytes := LCopy.ReplyBytes;
  Result.HasCandidate := LCopy.Graph.HasCandidate;
  Result.Reason := LCopy.Graph.Reason;
  Result.Diagnostic := LCopy.Diagnostic;
  Result.Graph := LCopy.Graph;
  Result.Options := LCopy.Options;
  Result.SnapshotRef := LCopy.SnapshotRef;
  Result.ParentSnapshotRef := LCopy.ParentSnapshotRef;
  Result.SnapshotVersion := LCopy.SnapshotVersion;
  Result.ImportedCheckpoint := LCopy.ImportedCheckpoint;
  Result.CreatedUtc := LCopy.CreatedUtc;
end;

procedure PopulateResponseFromTurn(const ATurn: TServiceTurn;
  const AReplay: Boolean; out AResponse: TServiceGenerateResponse);
var
  LCopy: TServiceTurn;
begin
  LCopy := CopyServiceTurn(ATurn);
  AResponse := Default(TServiceGenerateResponse);
  AResponse.Committed := True;
  AResponse.IdempotentReplay := AReplay;
  AResponse.TurnId := LCopy.TurnId;
  AResponse.BranchId := LCopy.BranchId;
  AResponse.ParentTurnId := LCopy.ParentTurnId;
  AResponse.ModelId := LCopy.ModelId;
  AResponse.RevisionId := LCopy.RevisionId;
  AResponse.GraphRef := LCopy.SnapshotRef;
  AResponse.ParentGraphRef := LCopy.ParentSnapshotRef;
  AResponse.SnapshotVersion := LCopy.SnapshotVersion;
  AResponse.ReplyBytes := LCopy.ReplyBytes;
  AResponse.ReplyByteLength := Length(LCopy.ReplyBytes);
  AResponse.HasCandidate := LCopy.Graph.HasCandidate;
  AResponse.Reason := LCopy.Graph.Reason;
  AResponse.Graph := LCopy.Graph;
  AResponse.Diagnostic := LCopy.Diagnostic;
  AResponse.Options := LCopy.Options;
  AResponse.ErrorMessage := '';
end;

function ReadOptionalDefaultRevision(const AManagerRoot: String): String;
var
  LLines: TStringList;
  LPath: String;
  LText: String;
begin
  Result := '';
  LPath := NativePath(IncludeTrailingPathDelimiter(AManagerRoot) +
    'lifecycle' + DirectorySeparator + 'default');
  if (not FileExists(LPath)) or DirectoryExists(LPath) then
  begin
    Exit;
  end;
  LLines := TStringList.Create;
  try
    try
      LLines.LoadFromFile(LPath, TEncoding.UTF8);
      if LLines.Count > 0 then
      begin
        LText := Trim(LLines[0]);
        if IsArgoIdentifier(LText) then
        begin
          Result := LText;
        end;
      end;
    except
      on Exception do
      begin
        Result := '';
      end;
    end;
  finally
    LLines.Free;
  end;
end;

constructor TMuseService.Create(const AServiceRoot: String;
  const AHasher: IMusePasswordHasher; const AArgoCacheCapacity: Integer);
begin
  inherited Create;
  FStore := TMuseServiceStore.Create(AServiceRoot);
  if Assigned(AHasher) then
  begin
    FHasher := AHasher;
  end
  else
  begin
    FHasher := TArgon2idPasswordHasher.Create;
  end;
  if AArgoCacheCapacity >= 0 then
  begin
    FArgoCacheCapacity := AArgoCacheCapacity;
  end
  else
  begin
    FArgoCacheCapacity := 64;
  end;
  FReaderProvider := nil;
end;

destructor TMuseService.Destroy;
begin
  FStore.Free;
  inherited Destroy;
end;

function TMuseService.GetFailNextTurnCommit: Boolean;
begin
  Result := FStore.FailNextTurnCommit;
end;

procedure TMuseService.SetFailNextTurnCommit(const AValue: Boolean);
begin
  FStore.FailNextTurnCommit := AValue;
end;

function TMuseService.Authenticate(const AToken: String;
  out AAccount: TServiceAccount; out AError: String): TServiceStatus;
var
  LStoreStatus: TServiceStoreStatus;
begin
  AAccount := Default(TServiceAccount);
  AError := '';
  if Trim(AToken) = '' then
  begin
    AError := 'Authentication is required';
    Exit(ssUnauthorized);
  end;
  LStoreStatus := FStore.ValidateSession(Sha256Hex(AToken), AAccount, AError);
  if LStoreStatus = sssOk then
  begin
    Exit(ssOk);
  end;
  if LStoreStatus = sssNotFound then
  begin
    AError := 'Authentication token is invalid or expired';
    Exit(ssUnauthorized);
  end;
  Result := MapStoreError(LStoreStatus);
end;

function TMuseService.AuthenticateAdmin(const AToken: String;
  out AAccount: TServiceAccount; out AError: String): TServiceStatus;
begin
  Result := Authenticate(AToken, AAccount, AError);
  if Result <> ssOk then
  begin
    Exit;
  end;
  if AAccount.Role <> srAdmin then
  begin
    AAccount := Default(TServiceAccount);
    AError := 'Administrator privileges are required';
    Exit(ssForbidden);
  end;
end;

function SafeReadStatusError(const AStatus: TReadStatus): String;
begin
  case AStatus of
    rsMissing:
      Result := 'Requested model revision was not found';
    rsDamaged:
      Result := 'Requested model revision failed integrity checks';
    rsIncompatible:
      Result := 'Requested model revision is incompatible';
  else
    Result := 'Requested model revision is unavailable';
  end;
end;

function CaptureNoCandidateGraph(const AReader: TMuseReader;
  const ARequest: TServiceGenerateRequest; const AOptions: TGenerationOptions;
  const AHasParent: Boolean; const AParentSnapshot: TContextSnapshot;
  out AGraph: TReplyGraph): Boolean;
var
  LCount: Integer;
  LHistory: TMuseSpans;
  LIndex: Integer;
  LPrompt: RawByteString;
  LSameRevision: Boolean;
begin
  Result := False;
  AGraph := Default(TReplyGraph);
  try
    if ARequest.RebindOnly then
    begin
      if (not AHasParent) or (Length(AParentSnapshot.Frames) < 2) then
      begin
        Exit;
      end;
      SetLength(LHistory, Length(AParentSnapshot.Frames) - 2);
      for LIndex := 0 to High(LHistory) do
      begin
        LHistory[LIndex] := AParentSnapshot.Frames[LIndex].Bytes;
      end;
      LPrompt :=
        AParentSnapshot.Frames[Length(AParentSnapshot.Frames) - 2].Bytes;
      AGraph := Generate(AReader, LPrompt, LHistory, AOptions);
      Exit(True);
    end;
    if AHasParent then
    begin
      LSameRevision := (AParentSnapshot.ModelId = AReader.ModelId) and
        (AParentSnapshot.Revision = AReader.Revision);
      LCount := Length(AParentSnapshot.Frames);
      if LSameRevision and (LCount > 0) and
          (AParentSnapshot.Frames[LCount - 1].Author = caMuse) then
      begin
        Dec(LCount);
      end;
      SetLength(LHistory, LCount);
      for LIndex := 0 to LCount - 1 do
      begin
        LHistory[LIndex] := AParentSnapshot.Frames[LIndex].Bytes;
      end;
      if LSameRevision then
      begin
        AGraph := ContinueGraph(AReader, ARequest.PromptBytes, LHistory,
          AOptions, AParentSnapshot.Graph);
      end
      else
      begin
        AGraph := Generate(AReader, ARequest.PromptBytes, LHistory, AOptions);
      end;
    end
    else
    begin
      AGraph := Generate(AReader, ARequest.PromptBytes, nil, AOptions);
    end;
    Result := True;
  except
    on Exception do
    begin
      AGraph := Default(TReplyGraph);
      Result := False;
    end;
  end;
end;

function TMuseService.OpenPinnedReader(const AModel: TServiceModel;
  const ARevisionId: String; out AReader: TMuseReader;
  out AError: String): TServiceStatus;
var
  LReadStatus: TReadStatus;
  LStore: TArgoStore;
begin
  AReader := nil;
  AError := '';
  if not IsArgoIdentifier(ARevisionId) then
  begin
    AError := 'Invalid model revision ID';
    Exit(ssInvalidRequest);
  end;
  if Assigned(FReaderProvider) then
  begin
    LReadStatus := FReaderProvider.OpenReader(AModel.ModelId, ARevisionId,
      AModel.ArgoRoot, AReader, AError);
    if LReadStatus <> rsReady then
    begin
      AReader.Free;
      AReader := nil;
      if Trim(AError) = '' then
      begin
        AError := SafeReadStatusError(LReadStatus);
      end;
      Exit(MapReadStatus(LReadStatus));
    end;
    if (AReader = nil) or (AReader.ModelId <> AModel.ModelId) or
        (AReader.Revision <> ARevisionId) then
    begin
      AReader.Free;
      AReader := nil;
      AError := 'Opened reader does not match requested model revision';
      Exit(ssIncompatible);
    end;
    Exit(ssOk);
  end;
  LStore := TArgoStore.Create(AModel.ArgoRoot, ARevisionId, FArgoCacheCapacity);
  if LStore.OpenStatus <> rsReady then
  begin
    LReadStatus := LStore.OpenStatus;
    AError := SafeReadStatusError(LReadStatus);
    LStore.Free;
    Exit(MapReadStatus(LReadStatus));
  end;
  if (LStore.ModelId <> AModel.ModelId) or
      (LStore.Revision <> ARevisionId) then
  begin
    LStore.Free;
    AError := 'Argo manifest identity does not match requested model revision';
    Exit(ssIncompatible);
  end;
  AReader := LStore;
  Result := ssOk;
end;

function TMuseService.BootstrapAdmin(const AUsername, APassword: String;
  out AAccount: TServiceAccountInfo; out AError: String): TServiceStatus;
var
  LCreated: TServiceAccount;
  LHash: String;
  LStoreStatus: TServiceStoreStatus;
begin
  AAccount := Default(TServiceAccountInfo);
  AError := '';
  if (not IsArgoIdentifier(AUsername)) or (APassword = '') or
      (Length(APassword) > CMaximumPasswordLength) then
  begin
    AError := 'Invalid administrator username or password';
    Exit(ssInvalidRequest);
  end;
  if not FHasher.HashPassword(APassword, LHash, AError) then
  begin
    Exit(ssInternalError);
  end;
  LStoreStatus := FStore.BootstrapAdmin(AUsername, LHash, LCreated, AError);
  if LStoreStatus <> sssOk then
  begin
    Exit(MapStoreError(LStoreStatus));
  end;
  AAccount := ProjectAccount(LCreated);
  Result := ssOk;
end;

function TMuseService.SignIn(const AUsername, APassword: String;
  out AToken: String; out AAccount: TServiceAccountInfo;
  out AError: String): TServiceStatus;
var
  LFound: TServiceAccount;
  LStoreStatus: TServiceStoreStatus;
begin
  AToken := '';
  AAccount := Default(TServiceAccountInfo);
  AError := '';
  if (not IsArgoIdentifier(AUsername)) or (APassword = '') then
  begin
    AError := 'Invalid credentials';
    Exit(ssUnauthorized);
  end;
  LStoreStatus := FStore.FindAccountByUsername(AUsername, LFound, AError);
  if LStoreStatus = sssNotFound then
  begin
    AError := 'Invalid credentials';
    Exit(ssUnauthorized);
  end;
  if LStoreStatus <> sssOk then
  begin
    Exit(MapStoreError(LStoreStatus));
  end;
  if (not LFound.Enabled) or
      (not FHasher.VerifyPassword(APassword, LFound.PasswordHash)) then
  begin
    AError := 'Invalid credentials';
    Exit(ssUnauthorized);
  end;
  if not CryptoRandomHex(32, AToken, AError) then
  begin
    Exit(ssInternalError);
  end;
  LStoreStatus := FStore.CreateSession(LFound.Id, LFound.SessionEpoch,
    Sha256Hex(AToken), AError);
  if LStoreStatus <> sssOk then
  begin
    AToken := '';
    Exit(MapStoreError(LStoreStatus));
  end;
  AAccount := ProjectAccount(LFound);
  Result := ssOk;
end;

function TMuseService.SignOut(const AToken: String;
  out AError: String): TServiceStatus;
var
  LCaller: TServiceAccount;
  LStoreStatus: TServiceStoreStatus;
begin
  Result := Authenticate(AToken, LCaller, AError);
  if Result <> ssOk then
  begin
    Exit;
  end;
  LStoreStatus := FStore.RevokeSession(Sha256Hex(AToken), AError);
  Result := MapStoreError(LStoreStatus);
end;

function TMuseService.CurrentAccount(const AToken: String;
  out AAccount: TServiceAccountInfo; out AError: String): TServiceStatus;
var
  LCaller: TServiceAccount;
begin
  AAccount := Default(TServiceAccountInfo);
  Result := Authenticate(AToken, LCaller, AError);
  if Result = ssOk then
  begin
    AAccount := ProjectAccount(LCaller);
  end;
end;

function TMuseService.CreateAccount(const AAdminToken, AUsername,
  APassword: String; const ARole: TServiceRole;
  out AAccount: TServiceAccountInfo; out AError: String): TServiceStatus;
var
  LAdmin: TServiceAccount;
  LCreated: TServiceAccount;
  LHash: String;
  LStoreStatus: TServiceStoreStatus;
begin
  AAccount := Default(TServiceAccountInfo);
  Result := AuthenticateAdmin(AAdminToken, LAdmin, AError);
  if Result <> ssOk then
  begin
    Exit;
  end;
  if (not IsArgoIdentifier(AUsername)) or (APassword = '') or
      (Length(APassword) > CMaximumPasswordLength) then
  begin
    AError := 'Invalid username or password';
    Exit(ssInvalidRequest);
  end;
  if not FHasher.HashPassword(APassword, LHash, AError) then
  begin
    Exit(ssInternalError);
  end;
  LStoreStatus := FStore.CreateAccount(AUsername, LHash, ARole, LCreated,
    AError);
  if LStoreStatus <> sssOk then
  begin
    Exit(MapStoreError(LStoreStatus));
  end;
  AAccount := ProjectAccount(LCreated);
  Result := ssOk;
end;

function TMuseService.ResetPassword(const AAdminToken, ATargetUsername,
  ANewPassword: String; out AError: String): TServiceStatus;
var
  LAdmin: TServiceAccount;
  LHash: String;
  LStoreStatus: TServiceStoreStatus;
  LUpdated: TServiceAccount;
begin
  Result := AuthenticateAdmin(AAdminToken, LAdmin, AError);
  if Result <> ssOk then
  begin
    Exit;
  end;
  if (not IsArgoIdentifier(ATargetUsername)) or (ANewPassword = '') or
      (Length(ANewPassword) > CMaximumPasswordLength) then
  begin
    AError := 'Invalid target username or password';
    Exit(ssInvalidRequest);
  end;
  if not FHasher.HashPassword(ANewPassword, LHash, AError) then
  begin
    Exit(ssInternalError);
  end;
  LStoreStatus := FStore.UpdateAccountPassword(ATargetUsername, LHash,
    LUpdated, AError);
  Result := MapStoreError(LStoreStatus);
end;

function TMuseService.SetAccountRole(const AAdminToken,
  ATargetUsername: String; const ANewRole: TServiceRole;
  out AError: String): TServiceStatus;
var
  LAdmin: TServiceAccount;
  LStoreStatus: TServiceStoreStatus;
  LUpdated: TServiceAccount;
begin
  Result := AuthenticateAdmin(AAdminToken, LAdmin, AError);
  if Result <> ssOk then
  begin
    Exit;
  end;
  if not IsArgoIdentifier(ATargetUsername) then
  begin
    AError := 'Invalid target username';
    Exit(ssInvalidRequest);
  end;
  LStoreStatus := FStore.UpdateAccountRole(ATargetUsername, ANewRole,
    LUpdated, AError);
  Result := MapStoreError(LStoreStatus);
end;

function TMuseService.SetAccountEnabled(const AAdminToken,
  ATargetUsername: String; const AEnabled: Boolean;
  out AError: String): TServiceStatus;
var
  LAdmin: TServiceAccount;
  LStoreStatus: TServiceStoreStatus;
  LUpdated: TServiceAccount;
begin
  Result := AuthenticateAdmin(AAdminToken, LAdmin, AError);
  if Result <> ssOk then
  begin
    Exit;
  end;
  if not IsArgoIdentifier(ATargetUsername) then
  begin
    AError := 'Invalid target username';
    Exit(ssInvalidRequest);
  end;
  LStoreStatus := FStore.UpdateAccountEnabled(ATargetUsername, AEnabled,
    LUpdated, AError);
  Result := MapStoreError(LStoreStatus);
end;

function TMuseService.ListAccounts(const AAdminToken: String;
  out AAccounts: TServiceAccountInfos; out AError: String): TServiceStatus;
var
  LAdmin: TServiceAccount;
  LIndex: Integer;
  LRaw: TServiceAccounts;
  LStoreStatus: TServiceStoreStatus;
begin
  AAccounts := nil;
  Result := AuthenticateAdmin(AAdminToken, LAdmin, AError);
  if Result <> ssOk then
  begin
    Exit;
  end;
  LStoreStatus := FStore.ListAccounts(LRaw, AError);
  if LStoreStatus <> sssOk then
  begin
    Exit(MapStoreError(LStoreStatus));
  end;
  SetLength(AAccounts, Length(LRaw));
  for LIndex := 0 to High(LRaw) do
  begin
    AAccounts[LIndex] := ProjectAccount(LRaw[LIndex]);
  end;
  Result := ssOk;
end;

function TMuseService.RegisterModel(const AAdminToken, AModelId, AManagerRoot,
  AArgoRoot: String; out AError: String): TServiceStatus;
var
  LAdmin: TServiceAccount;
  LStoreStatus: TServiceStoreStatus;
begin
  Result := AuthenticateAdmin(AAdminToken, LAdmin, AError);
  if Result <> ssOk then
  begin
    Exit;
  end;
  if (not IsArgoIdentifier(AModelId)) or (Trim(AArgoRoot) = '') then
  begin
    AError := 'Invalid model registration parameters';
    Exit(ssInvalidRequest);
  end;
  LStoreStatus := FStore.RegisterModel(AModelId, AManagerRoot, AArgoRoot,
    AError);
  Result := MapStoreError(LStoreStatus);
end;

function TMuseService.ListModels(const AToken: String;
  out AModels: TServiceModelInfos; out AError: String): TServiceStatus;
var
  LCaller: TServiceAccount;
  LIndex: Integer;
  LListError: String;
  LRaw: TServiceModels;
  LStoreStatus: TServiceStoreStatus;
begin
  AModels := nil;
  Result := Authenticate(AToken, LCaller, AError);
  if Result <> ssOk then
  begin
    Exit;
  end;
  LStoreStatus := FStore.ListModels(LRaw, AError);
  if LStoreStatus <> sssOk then
  begin
    Exit(MapStoreError(LStoreStatus));
  end;
  SetLength(AModels, Length(LRaw));
  for LIndex := 0 to High(LRaw) do
  begin
    AModels[LIndex].ModelId := LRaw[LIndex].ModelId;
    AModels[LIndex].DefaultRevision :=
      ReadOptionalDefaultRevision(LRaw[LIndex].ManagerRoot);
    if not TArgoWriter.ListRevisions(LRaw[LIndex].ArgoRoot,
        AModels[LIndex].Revisions, LListError) then
    begin
      AModels[LIndex].Revisions := nil;
    end;
  end;
  Result := ssOk;
end;

function TMuseService.CreateBranch(const AToken, AModelId,
  ARevisionId: String; out ABranch: TServiceBranchInfo;
  out AError: String): TServiceStatus;
var
  LCaller: TServiceAccount;
  LCreated: TServiceBranch;
  LModel: TServiceModel;
  LStoreStatus: TServiceStoreStatus;
begin
  ABranch := Default(TServiceBranchInfo);
  Result := Authenticate(AToken, LCaller, AError);
  if Result <> ssOk then
  begin
    Exit;
  end;
  if (not IsArgoIdentifier(AModelId)) or
      (not IsArgoIdentifier(ARevisionId)) then
  begin
    AError := 'Invalid model or revision ID';
    Exit(ssInvalidRequest);
  end;
  LStoreStatus := FStore.FindModel(AModelId, LModel, AError);
  if LStoreStatus <> sssOk then
  begin
    Exit(MapStoreError(LStoreStatus));
  end;
  LStoreStatus := FStore.CreateBranch(LCaller.Id, AModelId, ARevisionId,
    LCreated, AError);
  if LStoreStatus <> sssOk then
  begin
    Exit(MapStoreError(LStoreStatus));
  end;
  ABranch := ProjectBranch(LCreated);
  Result := ssOk;
end;

function TMuseService.ListBranches(const AToken: String;
  out ABranches: TServiceBranchInfos; out AError: String): TServiceStatus;
var
  LCaller: TServiceAccount;
  LIndex: Integer;
  LRaw: TServiceBranches;
  LStoreStatus: TServiceStoreStatus;
begin
  ABranches := nil;
  Result := Authenticate(AToken, LCaller, AError);
  if Result <> ssOk then
  begin
    Exit;
  end;
  LStoreStatus := FStore.ListBranchesOwned(LCaller.Id, LRaw, AError);
  if LStoreStatus <> sssOk then
  begin
    Exit(MapStoreError(LStoreStatus));
  end;
  SetLength(ABranches, Length(LRaw));
  for LIndex := 0 to High(LRaw) do
  begin
    ABranches[LIndex] := ProjectBranch(LRaw[LIndex]);
  end;
  Result := ssOk;
end;

function TMuseService.GetBranch(const AToken, ABranchId: String;
  out ABranch: TServiceBranchInfo; out AError: String): TServiceStatus;
var
  LCaller: TServiceAccount;
  LRaw: TServiceBranch;
  LStoreStatus: TServiceStoreStatus;
begin
  ABranch := Default(TServiceBranchInfo);
  Result := Authenticate(AToken, LCaller, AError);
  if Result <> ssOk then
  begin
    Exit;
  end;
  LStoreStatus := FStore.FindBranchOwned(LCaller.Id, ABranchId, LRaw, AError);
  if LStoreStatus = sssNotFound then
  begin
    AError := COpaqueAccessError;
    Exit(ssForbidden);
  end;
  if LStoreStatus <> sssOk then
  begin
    Exit(MapStoreError(LStoreStatus));
  end;
  ABranch := ProjectBranch(LRaw);
  Result := ssOk;
end;

function TMuseService.GetTurn(const AToken, ATurnId: String;
  out ATurn: TServiceTurnInfo; out AError: String): TServiceStatus;
var
  LCaller: TServiceAccount;
  LRaw: TServiceTurn;
  LStoreStatus: TServiceStoreStatus;
begin
  ATurn := Default(TServiceTurnInfo);
  Result := Authenticate(AToken, LCaller, AError);
  if Result <> ssOk then
  begin
    Exit;
  end;
  LStoreStatus := FStore.FindTurnOwned(LCaller.Id, ATurnId, LRaw, AError);
  if LStoreStatus = sssNotFound then
  begin
    AError := COpaqueAccessError;
    Exit(ssForbidden);
  end;
  if LStoreStatus <> sssOk then
  begin
    Exit(MapStoreError(LStoreStatus));
  end;
  ATurn := ProjectTurn(LRaw);
  Result := ssOk;
end;

function TMuseService.ListBranchTurns(const AToken, ABranchId: String;
  out ATurns: TServiceTurnInfos; out AError: String): TServiceStatus;
var
  LCaller: TServiceAccount;
  LIndex: Integer;
  LRaw: TServiceTurns;
  LStoreStatus: TServiceStoreStatus;
begin
  ATurns := nil;
  Result := Authenticate(AToken, LCaller, AError);
  if Result <> ssOk then
  begin
    Exit;
  end;
  LStoreStatus := FStore.ListBranchTurnsOwned(LCaller.Id, ABranchId, LRaw,
    AError);
  if LStoreStatus = sssNotFound then
  begin
    AError := COpaqueAccessError;
    Exit(ssForbidden);
  end;
  if LStoreStatus <> sssOk then
  begin
    Exit(MapStoreError(LStoreStatus));
  end;
  SetLength(ATurns, Length(LRaw));
  for LIndex := 0 to High(LRaw) do
  begin
    ATurns[LIndex] := ProjectTurn(LRaw[LIndex]);
  end;
  Result := ssOk;
end;

function TMuseService.ImportCheckpoint(const AToken, AModelId,
  ABranchId: String; const ASnapshotBytes: TBytes; out ATurn: TServiceTurnInfo;
  out AError: String): TServiceStatus;
var
  LAlready: Boolean;
  LBranch: TServiceBranch;
  LCaller: TServiceAccount;
  LExisting: TServiceTurn;
  LModel: TServiceModel;
  LSnapshot: TContextSnapshot;
  LStoreStatus: TServiceStoreStatus;
  LTargetModel: String;
  LTurn: TServiceTurn;
begin
  ATurn := Default(TServiceTurnInfo);
  Result := Authenticate(AToken, LCaller, AError);
  if Result <> ssOk then
  begin
    Exit;
  end;
  if Length(ASnapshotBytes) = 0 then
  begin
    AError := 'Checkpoint bytes must not be empty';
    Exit(ssInvalidRequest);
  end;
  if ABranchId <> '' then
  begin
    LStoreStatus := FStore.FindBranchOwned(LCaller.Id, ABranchId, LBranch,
      AError);
    if LStoreStatus = sssNotFound then
    begin
      AError := COpaqueAccessError;
      Exit(ssForbidden);
    end;
    if LStoreStatus <> sssOk then
    begin
      Exit(MapStoreError(LStoreStatus));
    end;
  end;
  if not DecodeContextSnapshot(ASnapshotBytes, LSnapshot, AError) then
  begin
    Exit(ssDamaged);
  end;
  if AModelId <> '' then
  begin
    if AModelId <> LSnapshot.ModelId then
    begin
      AError := 'Checkpoint model ID does not match requested model';
      Exit(ssIncompatible);
    end;
    LTargetModel := AModelId;
  end
  else
  begin
    LTargetModel := LSnapshot.ModelId;
  end;
  LStoreStatus := FStore.FindModel(LTargetModel, LModel, AError);
  if LStoreStatus <> sssOk then
  begin
    Exit(MapStoreError(LStoreStatus));
  end;

  LTurn := Default(TServiceTurn);
  LTurn.OwnerUserId := LCaller.Id;
  LTurn.BranchId := ABranchId;
  if ABranchId <> '' then
  begin
    LTurn.ParentTurnId := LBranch.TipTurnId;
  end;
  LTurn.RequestId := '';
  LTurn.ModelId := LSnapshot.ModelId;
  LTurn.RevisionId := LSnapshot.Revision;
  if Length(LSnapshot.Frames) >= 2 then
  begin
    LTurn.PromptBytes := LSnapshot.Frames[High(LSnapshot.Frames) - 1].Bytes;
    LTurn.ReplyBytes := LSnapshot.Frames[High(LSnapshot.Frames)].Bytes;
  end
  else
  begin
    LTurn.ReplyBytes := LSnapshot.Graph.Output;
  end;
  LTurn.Graph := LSnapshot.Graph;
  LTurn.Options := LSnapshot.Options;
  LTurn.Diagnostic := Default(TContextDiagnostic);
  LTurn.Diagnostic.Status := csReady;
  LTurn.Diagnostic.NeutralRebind := LSnapshot.NeutralRebind;
  LTurn.Diagnostic.GenerationReason := LSnapshot.Graph.Reason;
  LTurn.Diagnostic.Generation := LSnapshot.Graph.Diagnostics;
  LTurn.HasSnapshot := True;
  LTurn.ImportedCheckpoint := True;
  LTurn.SnapshotVersion := LSnapshot.Version;
  LTurn.SnapshotRef := LSnapshot.Reference;
  LTurn.ParentSnapshotRef := LSnapshot.ParentReference;
  LTurn.SnapshotBytes := Copy(ASnapshotBytes);

  LStoreStatus := FStore.CommitTurn(LTurn, ABranchId = '', LBranch,
    LAlready, LExisting, AError);
  if LStoreStatus <> sssOk then
  begin
    if LStoreStatus = sssNotFound then
    begin
      AError := COpaqueAccessError;
      Exit(ssForbidden);
    end;
    Exit(MapStoreError(LStoreStatus));
  end;
  ATurn := ProjectTurn(LTurn);
  Result := ssOk;
end;

function TMuseService.ExportCheckpoint(const AToken, ATurnId: String;
  out ASnapshotBytes: TBytes; out AVersion: Integer;
  out AReference, AError: String): TServiceStatus;
var
  LCaller: TServiceAccount;
  LDecoded: TContextSnapshot;
  LStoreStatus: TServiceStoreStatus;
  LTurn: TServiceTurn;
begin
  ASnapshotBytes := nil;
  AVersion := 0;
  AReference := '';
  Result := Authenticate(AToken, LCaller, AError);
  if Result <> ssOk then
  begin
    Exit;
  end;
  LStoreStatus := FStore.FindTurnOwned(LCaller.Id, ATurnId, LTurn, AError);
  if LStoreStatus = sssNotFound then
  begin
    AError := COpaqueAccessError;
    Exit(ssForbidden);
  end;
  if LStoreStatus <> sssOk then
  begin
    Exit(MapStoreError(LStoreStatus));
  end;
  if (not LTurn.HasSnapshot) or (Length(LTurn.SnapshotBytes) = 0) then
  begin
    AError := 'Turn has no exportable checkpoint snapshot';
    Exit(ssNotFound);
  end;
  if not DecodeContextSnapshot(LTurn.SnapshotBytes, LDecoded, AError) then
  begin
    Exit(ssDamaged);
  end;
  ASnapshotBytes := EncodeContextSnapshot(LDecoded);
  AVersion := LDecoded.Version;
  AReference := LDecoded.Reference;
  Result := ssOk;
end;

function TMuseService.ExportCheckpointByRef(const AToken, AGraphRef: String;
  out ASnapshotBytes: TBytes; out AVersion: Integer;
  out AReference, AError: String): TServiceStatus;
var
  LCaller: TServiceAccount;
  LDecoded: TContextSnapshot;
  LStoreStatus: TServiceStoreStatus;
  LTurn: TServiceTurn;
begin
  ASnapshotBytes := nil;
  AVersion := 0;
  AReference := '';
  Result := Authenticate(AToken, LCaller, AError);
  if Result <> ssOk then
  begin
    Exit;
  end;
  LStoreStatus := FStore.FindTurnBySnapshotRefOwned(LCaller.Id, AGraphRef,
    LTurn, AError);
  if LStoreStatus = sssNotFound then
  begin
    AError := COpaqueAccessError;
    Exit(ssForbidden);
  end;
  if LStoreStatus <> sssOk then
  begin
    Exit(MapStoreError(LStoreStatus));
  end;
  if (not LTurn.HasSnapshot) or (Length(LTurn.SnapshotBytes) = 0) then
  begin
    AError := 'Turn has no exportable checkpoint snapshot';
    Exit(ssNotFound);
  end;
  if not DecodeContextSnapshot(LTurn.SnapshotBytes, LDecoded, AError) then
  begin
    Exit(ssDamaged);
  end;
  ASnapshotBytes := EncodeContextSnapshot(LDecoded);
  AVersion := LDecoded.Version;
  AReference := LDecoded.Reference;
  Result := ssOk;
end;

function TMuseService.GenerateTurn(const AToken: String;
  const ARequest: TServiceGenerateRequest;
  out AResponse: TServiceGenerateResponse): TServiceStatus;
var
  LAlready: Boolean;
  LBranch: TServiceBranch;
  LCaller: TServiceAccount;
  LChild: TContextSnapshot;
  LDiag: TContextDiagnostic;
  LError: String;
  LExisting: TServiceTurn;
  LFailedGraph: TReplyGraph;
  LHasFailedGraph: Boolean;
  LHasParent: Boolean;
  LModel: TServiceModel;
  LOk: Boolean;
  LOptions: TGenerationOptions;
  LParentByRef: TServiceTurn;
  LParentSnapshot: TContextSnapshot;
  LParentTurn: TServiceTurn;
  LParentTurnId: String;
  LReader: TMuseReader;
  LRequestId: String;
  LStoreStatus: TServiceStoreStatus;
  LTurn: TServiceTurn;
begin
  AResponse := Default(TServiceGenerateResponse);
  Result := Authenticate(AToken, LCaller, LError);
  if Result <> ssOk then
  begin
    AResponse.ErrorMessage := LError;
    Exit;
  end;

  { Validate explicit byte length before doing any work. }
  if ARequest.DeclaredByteLength <> Length(ARequest.PromptBytes) then
  begin
    AResponse.ErrorMessage := 'Declared byte length disagrees with payload';
    Exit(ssInvalidRequest);
  end;
  if ARequest.RebindOnly and (Length(ARequest.PromptBytes) <> 0) then
  begin
    AResponse.ErrorMessage := 'Rebind request must carry zero prompt bytes';
    Exit(ssInvalidRequest);
  end;
  if (not IsArgoIdentifier(ARequest.ModelId)) or
      (not IsArgoIdentifier(ARequest.RevisionId)) then
  begin
    AResponse.ErrorMessage := 'Model ID and revision ID are required';
    Exit(ssInvalidRequest);
  end;
  LRequestId := ARequest.RequestId;
  if (LRequestId <> '') and (not IsArgoIdentifier(LRequestId)) then
  begin
    AResponse.ErrorMessage := 'Invalid request ID';
    Exit(ssInvalidRequest);
  end;

  { Authorize branch and parent strictly under caller BEFORE resolving model
    data or revealing whether any foreign reference exists. }
  LBranch := Default(TServiceBranch);
  if ARequest.BranchId <> '' then
  begin
    LStoreStatus := FStore.FindBranchOwned(LCaller.Id, ARequest.BranchId,
      LBranch, LError);
    if LStoreStatus = sssNotFound then
    begin
      AResponse.ErrorMessage := COpaqueAccessError;
      Exit(ssForbidden);
    end;
    if LStoreStatus <> sssOk then
    begin
      AResponse.ErrorMessage := LError;
      Exit(MapStoreError(LStoreStatus));
    end;
  end;

  LHasParent := False;
  LParentTurn := Default(TServiceTurn);
  LParentTurnId := '';
  if ARequest.ParentTurnId <> '' then
  begin
    LStoreStatus := FStore.FindTurnOwned(LCaller.Id, ARequest.ParentTurnId,
      LParentTurn, LError);
    if LStoreStatus = sssNotFound then
    begin
      AResponse.ErrorMessage := COpaqueAccessError;
      Exit(ssForbidden);
    end;
    if LStoreStatus <> sssOk then
    begin
      AResponse.ErrorMessage := LError;
      Exit(MapStoreError(LStoreStatus));
    end;
    LHasParent := True;
    LParentTurnId := LParentTurn.TurnId;
  end;

  if ARequest.ParentGraphRef <> '' then
  begin
    LStoreStatus := FStore.FindTurnBySnapshotRefOwned(LCaller.Id,
      ARequest.ParentGraphRef, LParentByRef, LError);
    if LStoreStatus = sssNotFound then
    begin
      AResponse.ErrorMessage := COpaqueAccessError;
      Exit(ssForbidden);
    end;
    if LStoreStatus <> sssOk then
    begin
      AResponse.ErrorMessage := LError;
      Exit(MapStoreError(LStoreStatus));
    end;
    if LHasParent and (LParentByRef.TurnId <> LParentTurn.TurnId) then
    begin
      AResponse.ErrorMessage :=
        'Parent turn ID disagrees with parent graph reference';
      Exit(ssInvalidRequest);
    end;
    LParentTurn := LParentByRef;
    LParentTurnId := LParentTurn.TurnId;
    LHasParent := True;
  end;

  if (not LHasParent) and (ARequest.BranchId <> '') and
      (LBranch.TipTurnId <> '') then
  begin
    LStoreStatus := FStore.FindTurnOwned(LCaller.Id, LBranch.TipTurnId,
      LParentTurn, LError);
    if LStoreStatus <> sssOk then
    begin
      AResponse.ErrorMessage := LError;
      Exit(MapStoreError(LStoreStatus));
    end;
    LHasParent := True;
    LParentTurnId := LParentTurn.TurnId;
  end;

  if ARequest.RebindOnly and (not LHasParent) then
  begin
    AResponse.ErrorMessage := 'Rebind requires an existing parent turn';
    Exit(ssInvalidRequest);
  end;

  { Check idempotent request replay before running generation. }
  if LRequestId <> '' then
  begin
    LStoreStatus := FStore.FindTurnByRequestIdOwned(LCaller.Id,
      ARequest.BranchId, LParentTurnId, LRequestId, LExisting, LError);
    if LStoreStatus = sssOk then
    begin
      if (LExisting.ModelId <> ARequest.ModelId) or
          (LExisting.RevisionId <> ARequest.RevisionId) or
          (LExisting.PromptBytes <> ARequest.PromptBytes) then
      begin
        AResponse.ErrorMessage :=
          'Request ID was already used with different parameters';
        Exit(ssConflict);
      end;
      PopulateResponseFromTurn(LExisting, True, AResponse);
      Exit(ssOk);
    end
    else if LStoreStatus <> sssNotFound then
    begin
      AResponse.ErrorMessage := LError;
      Exit(MapStoreError(LStoreStatus));
    end;
  end;

  LStoreStatus := FStore.FindModel(ARequest.ModelId, LModel, LError);
  if LStoreStatus <> sssOk then
  begin
    AResponse.ErrorMessage := LError;
    Exit(MapStoreError(LStoreStatus));
  end;

  if LHasParent then
  begin
    if (not LParentTurn.HasSnapshot) or
        (Length(LParentTurn.SnapshotBytes) = 0) or
        (not DecodeContextSnapshot(LParentTurn.SnapshotBytes, LParentSnapshot,
        LError)) then
    begin
      AResponse.ErrorMessage := 'Parent turn snapshot failed integrity checks';
      Exit(ssDamaged);
    end;
  end;

  LFailedGraph := Default(TReplyGraph);
  LHasFailedGraph := False;
  Result := OpenPinnedReader(LModel, ARequest.RevisionId, LReader, LError);
  if Result <> ssOk then
  begin
    AResponse.ErrorMessage := LError;
    Exit;
  end;
  try
    if ARequest.UseOptions then
    begin
      LOptions := ARequest.Options;
    end
    else
    begin
      LOptions := DefaultGenerationOptions;
    end;
    if LHasParent then
    begin
      if ARequest.RebindOnly then
      begin
        LOk := RebindContext(LReader, LOptions, LParentSnapshot, LChild, LDiag);
      end
      else
      begin
        LOk := ContinueContext(LReader, ARequest.PromptBytes, LOptions,
          LParentSnapshot, LChild, LDiag);
      end;
    end
    else
    begin
      LOk := StartContext(LReader, ARequest.PromptBytes, LOptions, LChild,
        LDiag);
    end;
    if (not LOk) and (LDiag.Status = csNoCandidate) then
    begin
      LHasFailedGraph := CaptureNoCandidateGraph(LReader, ARequest, LOptions,
        LHasParent, LParentSnapshot, LFailedGraph);
    end;
  finally
    LReader.Free;
  end;

  if (not LOk) or (LDiag.Status <> csReady) then
  begin
    AResponse.Committed := False;
    AResponse.IdempotentReplay := False;
    AResponse.BranchId := ARequest.BranchId;
    AResponse.ParentTurnId := LParentTurnId;
    AResponse.ModelId := ARequest.ModelId;
    AResponse.RevisionId := ARequest.RevisionId;
    if LHasParent then
    begin
      AResponse.ParentGraphRef := LParentTurn.SnapshotRef;
    end;
    if LHasFailedGraph then
    begin
      AResponse.Graph := LFailedGraph;
    end
    else
    begin
      AResponse.Graph := LChild.Graph;
    end;
    if AResponse.Graph.ModelId = '' then
    begin
      AResponse.Graph.ModelId := ARequest.ModelId;
    end;
    if AResponse.Graph.Revision = '' then
    begin
      AResponse.Graph.Revision := ARequest.RevisionId;
    end;
    AResponse.Graph.Reason := LDiag.GenerationReason;
    AResponse.Graph.Diagnostics := LDiag.Generation;
    AResponse.ReplyBytes := AResponse.Graph.Output;
    AResponse.ReplyByteLength := Length(AResponse.Graph.Output);
    AResponse.HasCandidate := AResponse.Graph.HasCandidate;
    AResponse.Reason := LDiag.GenerationReason;
    AResponse.Diagnostic := LDiag;
    AResponse.Options := LOptions;
    AResponse.ErrorMessage := LDiag.Message;
    Exit(MapContextStatus(LDiag.Status));
  end;

  LTurn := Default(TServiceTurn);
  LTurn.OwnerUserId := LCaller.Id;
  LTurn.BranchId := ARequest.BranchId;
  LTurn.ParentTurnId := LParentTurnId;
  LTurn.RequestId := LRequestId;
  LTurn.ModelId := ARequest.ModelId;
  LTurn.RevisionId := ARequest.RevisionId;
  LTurn.PromptBytes := ARequest.PromptBytes;
  LTurn.ReplyBytes := LChild.Graph.Output;
  LTurn.Graph := LChild.Graph;
  LTurn.Options := LOptions;
  LTurn.Diagnostic := LDiag;
  LTurn.HasSnapshot := True;
  LTurn.ImportedCheckpoint := False;
  LTurn.SnapshotVersion := LChild.Version;
  LTurn.SnapshotRef := LChild.Reference;
  LTurn.ParentSnapshotRef := LChild.ParentReference;
  LTurn.SnapshotBytes := EncodeContextSnapshot(LChild);

  LStoreStatus := FStore.CommitTurn(LTurn, ARequest.BranchId = '', LBranch,
    LAlready, LExisting, LError);
  if LStoreStatus <> sssOk then
  begin
    AResponse.Committed := False;
    AResponse.BranchId := ARequest.BranchId;
    AResponse.ParentTurnId := LParentTurnId;
    AResponse.ModelId := ARequest.ModelId;
    AResponse.RevisionId := ARequest.RevisionId;
    AResponse.ErrorMessage := LError;
    if LStoreStatus = sssNotFound then
    begin
      AResponse.ErrorMessage := COpaqueAccessError;
      Exit(ssForbidden);
    end;
    Exit(MapStoreError(LStoreStatus));
  end;
  if LAlready then
  begin
    PopulateResponseFromTurn(LExisting, True, AResponse);
  end
  else
  begin
    PopulateResponseFromTurn(LTurn, False, AResponse);
  end;
  Result := ssOk;
end;

function TMuseService.RecoverOrphanPin(const AAdminToken, AModelId, APinToken,
  AReason: String; out AOutcome: TArgoRecoveryOutcome;
  out AError: String): TServiceStatus;
var
  LAdmin: TServiceAccount;
  LModel: TServiceModel;
  LStoreStatus: TServiceStoreStatus;
begin
  AOutcome := aroFailedBeforeRemoval;
  Result := AuthenticateAdmin(AAdminToken, LAdmin, AError);
  if Result <> ssOk then
  begin
    Exit;
  end;
  if (not IsArgoIdentifier(AModelId)) or (not IsArgoIdentifier(APinToken)) then
  begin
    AError := 'Invalid model ID or pin token';
    Exit(ssInvalidRequest);
  end;
  LStoreStatus := FStore.FindModel(AModelId, LModel, AError);
  if LStoreStatus <> sssOk then
  begin
    Exit(MapStoreError(LStoreStatus));
  end;
  if TArgoWriter.RecoverOrphanPin(LModel.ArgoRoot, APinToken, LAdmin.Username,
      AReason, AOutcome, AError) then
  begin
    AError := '';
    Exit(ssOk);
  end;
  if AOutcome = aroRemovedPendingAudit then
  begin
    AError := 'Argo orphan pin removed pending completion audit ' +
      'reconciliation; retry to reconcile';
    Exit(ssInternalError);
  end;
  AError := 'Could not recover orphan Argo pin';
  Result := ssUnavailable;
end;

end.
