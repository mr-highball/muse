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
  Classes,
  SyncObjs,
  SysUtils,
  argo.store,
  muse.adaptive,
  muse.context,
  muse.generation,
  muse.model,
  muse.revisions,
  muse.service.crypto,
  muse.service.store,
  muse.service.themis;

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
    Title: String;
    Archived: Boolean;
    ParentBranchId: String;
    ForkParentTurnId: String;
    CreatedUtc: Int64;
    UpdatedUtc: Int64;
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
    AdaptiveWork: Boolean;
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

  TServiceForkRequest = record
    SourceBranchId: String;
    SourceTurnId: String;
    SourceGraphRef: String;
    RequestId: String;
    TargetModelId: String;
    TargetRevisionId: String;
    Title: String;
    DeclaredByteLength: Int64;
    PromptBytes: RawByteString;
    Options: TGenerationOptions;
    UseOptions: Boolean;
    AdaptiveWork: Boolean;
    RebindOnly: Boolean;
  end;

  TServiceDiffKind = (
    sdkNew,
    sdkUnchanged,
    sdkDuplicateContent,
    sdkReplaced,
    sdkRemoved,
    sdkReservedExcluded
  );

  TServiceCollectionDiffEntry = record
    ContributionId: String;
    ContentId: String;
    DisplayName: String;
    ByteLength: Int64;
    Kind: TServiceDiffKind;
    ExistingContentId: String;
    DuplicateOfContributionId: String;
  end;
  TServiceCollectionDiffEntries = array of TServiceCollectionDiffEntry;

  TServiceCollectionDiff = record
    CollectionId: String;
    ModelId: String;
    BaseRevision: String;
    Entries: TServiceCollectionDiffEntries;
    NewCount: Integer;
    UnchangedCount: Integer;
    DuplicateCount: Integer;
    ReplacedCount: Integer;
    RemovedCount: Integer;
    ReservedExcludedCount: Integer;
    SelectedBytes: Int64;
    ReservedBytes: Int64;
  end;

  TServiceJobRequest = record
    RequestId: String;
    ModelId: String;
    SelectionId: String;
    CollectionId: String;
    BaseRevision: String;
    TargetRevision: String;
    Mode: TStageMode;
    EnableClouds: Boolean;
    CancelBeforeBuild: Boolean;
    CancelBeforeWrite: Boolean;
  end;

  TServiceThemisJob = TThemisAdminJob;
  TServiceThemisProfile = TThemisAdminProfile;

  TServiceRevisionStatus = (
    srsCandidate,
    srsPublished,
    srsRetained
  );

  TServiceModelRevisionInfo = record
    RevisionId: String;
    BaseRevisionId: String;
    Status: TServiceRevisionStatus;
    IsDefault: Boolean;
    Validated: Boolean;
    ValidationError: String;
    FormatVersion: Cardinal;
    IslandCount: Cardinal;
    LinkCount: QWord;
    CloudCount: Cardinal;
    CloudLinkCount: QWord;
    PinnedByLiveChats: Integer;
    PinnedByArchivedChats: Integer;
    PinnedByJobs: Integer;
    ActiveArgoPins: Integer;
  end;
  TServiceModelRevisionInfos = array of TServiceModelRevisionInfo;

  IMuseServiceReaderProvider = interface
    ['{B31A92F4-7E4C-4601-8D2E-51C094B1A7F3}']
    function OpenReader(const AModelId, ARevisionId, AArgoRoot: String;
      out AReader: TMuseReader; out AError: String): TReadStatus;
  end;

  TMuseService = class
  private
    FArgoCacheCapacity: Integer;
    FContextGenerator: IMuseContextGenerator;
    FHasher: IMusePasswordHasher;
    FOwnerLease: TObject;
    FReaderProvider: IMuseServiceReaderProvider;
    FStore: TMuseServiceStore;
    FThemis: TThemisAdminManager;
    FWorkers: array of TThread;
    FWorkersLock: SyncObjs.TCriticalSection;
    function Authenticate(const AToken: String; out AAccount: TServiceAccount;
      out AError: String): TServiceStatus;
    function AuthenticateAdmin(const AToken: String;
      out AAccount: TServiceAccount; out AError: String): TServiceStatus;
    function OpenPinnedReader(const AModel: TServiceModel;
      const ARevisionId: String; out AReader: TMuseReader;
      out AError: String): TServiceStatus;
    function GetFailNextTurnCommit: Boolean;
    procedure SetFailNextTurnCommit(const AValue: Boolean);
    procedure PruneFinishedWorkers;
    function SwitchModelDefault(const AAdminToken, AModelId, AExpectedDefault,
      ATargetRevision, AAction, AReason: String; out ACurrentDefault: String;
      out AAuditEntry: TServiceReleaseAuditEntry;
      out AError: String): TServiceStatus;
    function FreezeSelectionUnlocked(const ACollection: TServiceCollection;
      const AModel: TServiceModel; const ABaseRevision: String;
      out ASelection: TServiceSelection; out AError: String): TServiceStatus;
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

    { Owner-scoped branches, turns & checkpoints (M13 + M15) }
    function CreateBranch(const AToken, AModelId, ARevisionId: String;
      out ABranch: TServiceBranchInfo; out AError: String): TServiceStatus;
    function ListBranches(const AToken: String;
      out ABranches: TServiceBranchInfos; out AError: String): TServiceStatus;
    function GetBranch(const AToken, ABranchId: String;
      out ABranch: TServiceBranchInfo; out AError: String): TServiceStatus;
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
    function GetTurn(const AToken, ATurnId: String;
      out ATurn: TServiceTurnInfo; out AError: String): TServiceStatus;
    function ListBranchTurns(const AToken, ABranchId: String;
      out ATurns: TServiceTurnInfos; out AError: String): TServiceStatus;
    function ListBranchTurnsPaged(const AToken, ABranchId: String;
      const AOffset, ALimit: Integer; out ATurns: TServiceTurnInfos;
      out ATotal: Integer; out AError: String): TServiceStatus;
    function ImportCheckpoint(const AToken, AModelId, ABranchId: String;
      const ASnapshotBytes: TBytes; out ATurn: TServiceTurnInfo;
      out AError: String): TServiceStatus;
    function ExportCheckpoint(const AToken, ATurnId: String;
      out ASnapshotBytes: TBytes; out AVersion: Integer;
      out AReference, AError: String): TServiceStatus;
    function ExportCheckpointByRef(const AToken, AGraphRef: String;
      out ASnapshotBytes: TBytes; out AVersion: Integer;
      out AReference, AError: String): TServiceStatus;

    { Generation, continuation & contextual branching (M13 + M16) }
    function GenerateTurn(const AToken: String;
      const ARequest: TServiceGenerateRequest;
      out AResponse: TServiceGenerateResponse): TServiceStatus;
    function ForkBranchFromTurn(const AToken: String;
      const ARequest: TServiceForkRequest; out ABranch: TServiceBranchInfo;
      out AResponse: TServiceGenerateResponse): TServiceStatus;

    { Admin source collections (M17) }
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

    { Admin durable learning jobs (M18) }
    function StartLearningJob(const AAdminToken: String;
      const ARequest: TServiceJobRequest; out AJob: TServiceLearningJob;
      out AError: String): TServiceStatus;
    function ListLearningJobs(const AAdminToken, AModelId: String;
      out AJobs: TServiceLearningJobs; out AError: String): TServiceStatus;
    function GetLearningJob(const AAdminToken, AJobId: String;
      out AJob: TServiceLearningJob; out AError: String): TServiceStatus;
    function CancelLearningJob(const AAdminToken, AJobId: String;
      out AJob: TServiceLearningJob; out AError: String): TServiceStatus;

    { Admin Themis training. Artifacts remain inactive until a future
      explicit deployment operation. }
    function StartThemisPretrain(const AAdminToken, ARequestId, AModelId,
      ACollectionId, AContributionId: String; const ABytes: Int64;
      const APairs: Integer; const AExamples: Boolean;
      out AJob: TServiceThemisJob;
      out AError: String): TServiceStatus;
    function StartThemisLearn(const AAdminToken, ARequestId, AModelId,
      ACollectionId, AContributionId, AProfileId: String;
      const ABytes: Int64; const ABits: Integer;
      out AJob: TServiceThemisJob; out AError: String): TServiceStatus;
    function GetThemisJob(const AAdminToken, AJobId: String;
      out AJob: TServiceThemisJob; out AError: String): TServiceStatus;
    function GetThemisProfile(const AAdminToken, AProfileId: String;
      out AProfile: TServiceThemisProfile;
      out AError: String): TServiceStatus;

    { Admin release controls & storage maintenance (M13 + M19) }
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
    function RecoverOrphanPin(const AAdminToken, AModelId, APinToken,
      AReason: String; out AOutcome: TArgoRecoveryOutcome;
      out AError: String): TServiceStatus;

    property FailNextTurnCommit: Boolean read GetFailNextTurnCommit
      write SetFailNextTurnCommit;
    property ReaderProvider: IMuseServiceReaderProvider read FReaderProvider
      write FReaderProvider;
    property ContextGenerator: IMuseContextGenerator read FContextGenerator
      write FContextGenerator;
  end;

function ServiceStatusName(const AStatus: TServiceStatus): String;
function ServiceJobStatusName(const AStatus: TServiceJobStatus): String;
function ServiceDiffKindName(const AKind: TServiceDiffKind): String;
function ServiceRevisionStatusName(
  const AStatus: TServiceRevisionStatus): String;

implementation

uses
  {$IFDEF MSWINDOWS}
  Windows,
  {$ELSE}
  BaseUnix,
  {$ENDIF}
  DateUtils,
  argo.hash,
  argo.identifiers,
  muse.clouds,
  muse.learning,
  muse.lifecycle.lock,
  muse.revisions.argo,
  muse.revisions.learning,
  muse.source.store;

const
  COpaqueAccessError = 'Resource is not accessible for this account';
  CMaximumPasswordLength = 1024;
  CMaximumTitleLength = 256;
  CMaximumDisplayNameLength = 256;
  CMaximumReasonLength = 512;
  CMaximumUploadBytes = 128 * 1024 * 1024;

{$IFDEF MSWINDOWS}
type
  TServiceMemoryCounters = record
    Size: DWORD;
    PageFaultCount: DWORD;
    PeakWorkingSetSize: PtrUInt;
    WorkingSetSize: PtrUInt;
    QuotaPeakPagedPoolUsage: PtrUInt;
    QuotaPagedPoolUsage: PtrUInt;
    QuotaPeakNonPagedPoolUsage: PtrUInt;
    QuotaNonPagedPoolUsage: PtrUInt;
    PagefileUsage: PtrUInt;
    PeakPagefileUsage: PtrUInt;
  end;

function ServiceGetProcessMemoryInfo(const AProcess: THandle;
  const ACounters: Pointer; const ASize: DWORD): LongBool; stdcall;
  external 'psapi.dll' name 'GetProcessMemoryInfo';
{$ENDIF}

function SampleProcessMemoryBytes: Int64;
{$IFDEF MSWINDOWS}
var
  LCounters: TServiceMemoryCounters;
begin
  LCounters := Default(TServiceMemoryCounters);
  LCounters.Size := SizeOf(LCounters);
  if ServiceGetProcessMemoryInfo(GetCurrentProcess, @LCounters,
      SizeOf(LCounters)) then
  begin
    Result := Int64(LCounters.WorkingSetSize);
  end
  else
  begin
    Result := 0;
  end;
end;
{$ELSE}
begin
  Result := 0;
end;
{$ENDIF}

function ServiceNowUtc: Int64;
begin
  Result := DateTimeToUnix(LocalTimeToUniversal(Now), False);
end;

function ServiceJobStatusName(const AStatus: TServiceJobStatus): String;
begin
  case AStatus of
    sjQueued:
      Result := 'queued';
    sjRunning:
      Result := 'running';
    sjCancelRequested:
      Result := 'cancel_requested';
    sjCancelled:
      Result := 'cancelled';
    sjSucceeded:
      Result := 'succeeded';
  else
    Result := 'failed';
  end;
end;

function ServiceDiffKindName(const AKind: TServiceDiffKind): String;
begin
  case AKind of
    sdkNew:
      Result := 'new';
    sdkUnchanged:
      Result := 'unchanged';
    sdkDuplicateContent:
      Result := 'duplicate_content';
    sdkReplaced:
      Result := 'replaced';
    sdkRemoved:
      Result := 'removed';
  else
    Result := 'reserved_excluded';
  end;
end;

function ServiceRevisionStatusName(
  const AStatus: TServiceRevisionStatus): String;
begin
  case AStatus of
    srsCandidate:
      Result := 'candidate';
    srsPublished:
      Result := 'published';
  else
    Result := 'retained';
  end;
end;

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
  Result.Title := ABranch.Title;
  Result.Archived := ABranch.Archived;
  Result.ParentBranchId := ABranch.ParentBranchId;
  Result.ForkParentTurnId := ABranch.ForkParentTurnId;
  Result.CreatedUtc := ABranch.CreatedUtc;
  Result.UpdatedUtc := ABranch.UpdatedUtc;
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

function ReadDefaultRevisionFile(const APath: String): String;
var
  LLines: TStringList;
  LText: String;
begin
  Result := '';
  if (not FileExists(APath)) or DirectoryExists(APath) then
  begin
    Exit;
  end;
  LLines := TStringList.Create;
  try
    try
      LLines.LoadFromFile(APath, TEncoding.UTF8);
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

function ReadOptionalDefaultRevision(const AManagerRoot,
  AModelId: String): String;
var
  LBase: String;
begin
  Result := '';
  if Trim(AManagerRoot) = '' then
  begin
    Exit;
  end;
  LBase := IncludeTrailingPathDelimiter(AManagerRoot);
  if IsArgoIdentifier(AModelId) then
  begin
    Result := ReadDefaultRevisionFile(NativePath(LBase + 'models' +
      DirectorySeparator + AModelId + DirectorySeparator + 'lifecycle' +
      DirectorySeparator + 'default'));
    if Result <> '' then
    begin
      Exit;
    end;
  end;
  Result := ReadDefaultRevisionFile(NativePath(LBase + 'lifecycle' +
    DirectorySeparator + 'default'));
end;

function EffectiveModelDefault(const AModel: TServiceModel): String;
begin
  if AModel.DefaultRevision <> '' then
  begin
    Exit(AModel.DefaultRevision);
  end;
  Result := ReadOptionalDefaultRevision(AModel.ManagerRoot, AModel.ModelId);
end;

function WriteDefaultRevisionAtomic(const APath,
  ARevisionId: String): Boolean;
var
  LDir: String;
  LFile: TFileStream;
  LGuid: TGuid;
  LPayload: RawByteString;
  LTempPath: String;
  {$IFDEF MSWINDOWS}
  LDest: UnicodeString;
  LSource: UnicodeString;
  {$ENDIF}
begin
  Result := False;
  LDir := ExtractFileDir(APath);
  if (LDir <> '') and (not ForceDirectories(LDir)) then
  begin
    Exit;
  end;
  CreateGUID(LGuid);
  LTempPath := APath + '.tmp-' + GUIDToString(LGuid);
  try
    LPayload := RawByteString(ARevisionId + #10);
    LFile := TFileStream.Create(LTempPath, fmCreate);
    try
      LFile.WriteBuffer(LPayload[1], Length(LPayload));
      if not FileFlush(LFile.Handle) then
      begin
        Exit;
      end;
    finally
      LFile.Free;
    end;
    {$IFDEF MSWINDOWS}
    LSource := UnicodeString(NativePath(LTempPath));
    LDest := UnicodeString(NativePath(APath));
    Result := MoveFileExW(PWideChar(LSource), PWideChar(LDest),
      MOVEFILE_REPLACE_EXISTING or MOVEFILE_WRITE_THROUGH);
    {$ELSE}
    Result := fpRename(PChar(LTempPath), PChar(APath)) = 0;
    {$ENDIF}
  except
    on Exception do
    begin
      Result := False;
    end;
  end;
  if (not Result) and FileExists(LTempPath) then
  begin
    SysUtils.DeleteFile(LTempPath);
  end;
end;

function ResolveManagerServiceBase(const AServiceRoot: String;
  const AModel: TServiceModel): String;
var
  LParent: String;
  LRoot: String;
begin
  if Trim(AModel.ManagerRoot) = '' then
  begin
    Exit(ExcludeTrailingPathDelimiter(ExpandFileName(AServiceRoot)));
  end;
  LRoot := ExcludeTrailingPathDelimiter(ExpandFileName(AModel.ManagerRoot));
  LParent := ExtractFileDir(LRoot);
  if (ExtractFileName(LRoot) = AModel.ModelId) and
      (LowerCase(ExtractFileName(LParent)) = 'models') then
  begin
    Exit(ExtractFileDir(LParent));
  end;
  Result := LRoot;
end;

function ModelCollectionSourcesDir(const AServiceRoot: String;
  const AModel: TServiceModel): String;
begin
  Result := NativePath(IncludeTrailingPathDelimiter(
    ResolveManagerServiceBase(AServiceRoot, AModel)) + 'models' +
    DirectorySeparator + AModel.ModelId + DirectorySeparator +
    'collection-sources');
end;

function ModelCollectionUploadsDir(const AServiceRoot: String;
  const AModel: TServiceModel): String;
begin
  Result := NativePath(IncludeTrailingPathDelimiter(
    ResolveManagerServiceBase(AServiceRoot, AModel)) + 'models' +
    DirectorySeparator + AModel.ModelId + DirectorySeparator +
    'collection-uploads');
end;

function UploadPartPath(const AServiceRoot: String;
  const AModel: TServiceModel; const AUploadId: String): String;
begin
  Result := IncludeTrailingPathDelimiter(
    ModelCollectionUploadsDir(AServiceRoot, AModel)) + AUploadId + '.part';
end;

function ValidLabelText(const AText: String; const AMaxLen: Integer;
  const AAllowEmpty: Boolean): Boolean;
var
  LIndex: Integer;
begin
  if (not AAllowEmpty) and (Trim(AText) = '') then
  begin
    Exit(False);
  end;
  if Length(AText) > AMaxLen then
  begin
    Exit(False);
  end;
  for LIndex := 1 to Length(AText) do
  begin
    if AText[LIndex] in [#0, #10, #13] then
    begin
      Exit(False);
    end;
  end;
  Result := True;
end;

function IsProtectedRevision(const AProtected: TArgoRevisionIDs;
  const ARevisionId: String): Boolean;
var
  LIndex: Integer;
begin
  for LIndex := 0 to High(AProtected) do
  begin
    if AProtected[LIndex] = ARevisionId then
    begin
      Exit(True);
    end;
  end;
  Result := False;
end;

type
  TBoundTimedArgoArtifacts = class(TArgoRevisionArtifacts)
  private
    FArgoRoot: String;
    FExtraProtected: TArgoRevisionIDs;
    FPeakMemoryBytes: Int64;
    FPersistMs: Int64;
    FProtectExternalInList: Boolean;
    FValidateMs: Int64;
    procedure SamplePeak;
  public
    constructor Create(const AArgoRoot: String;
      const AExtraProtected: TArgoRevisionIDs;
      const AProtectExternalInList: Boolean = False);
    function WriteModel(const ARoot, AModelId, ARevisionId: String;
      const AIslands: TMuseIslands;
      out AError: String): Boolean; overload; override;
    function WriteModel(const ARoot, AModelId, ARevisionId: String;
      const AModel: TMuseModel;
      out AError: String): Boolean; overload; override;
    function RevisionExists(const ARoot,
      ARevisionId: String): Boolean; override;
    function ValidateRevision(const ARoot, ARevisionId: String;
      out AError: String): Boolean; override;
    function RemoveRevision(const ARoot, ARevisionId: String;
      out AError: String): Boolean; override;
    function ListRevisions(const ARoot: String; out ARevisionIds: TStringArray;
      out AError: String): Boolean; override;
    function CollectUnreferenced(const ARoot: String;
      const ARetainedRevisionIds: array of String; out ARemoved: Integer;
      out AError: String): Boolean; override;
    property PersistMs: Int64 read FPersistMs;
    property ValidateMs: Int64 read FValidateMs;
    property PeakMemoryBytes: Int64 read FPeakMemoryBytes;
  end;

  TTimedLearningBuilder = class(TRevisionBuilder)
  private
    FInner: TLearningRevisionBuilder;
    FLearnMs: Int64;
    FPeakMemoryBytes: Int64;
    procedure SamplePeak;
  public
    constructor Create(const AEnableClouds: Boolean);
    destructor Destroy; override;
    function Fingerprint: String; override;
    function Build(const ASources: TRevisionSources; const AMode: TStageMode;
      const AControl: IRevisionBuildControl; out AIslands: TMuseIslands;
      out AStats: TRevisionBuildStats; out AError: String): Boolean; override;
    function BuildModel(const ASources: TRevisionSources;
      const AMode: TStageMode; const AControl: IRevisionBuildControl;
      out AModel: TMuseModel; out AStats: TRevisionBuildStats;
      out AError: String): Boolean; override;
    property LearnMs: Int64 read FLearnMs;
    property PeakMemoryBytes: Int64 read FPeakMemoryBytes;
  end;

  TJobBuildControl = class(TInterfacedObject, IRevisionBuildControl)
  private
    FCancelled: Boolean;
    FDone: Int64;
    FLock: SyncObjs.TCriticalSection;
    FPhase: String;
    FTotal: Int64;
  public
    constructor Create;
    destructor Destroy; override;
    procedure Cancel;
    function Cancelled: Boolean;
    procedure Report(const APhase: String; const ADone, ATotal: Int64);
    procedure Snapshot(out APhase: String; out ADone, ATotal: Int64);
  end;

  TServiceLearningWorker = class(TThread)
  private
    FCancelBeforeBuild: Boolean;
    FCancelBeforeWrite: Boolean;
    FControl: TJobBuildControl;
    FControlIntf: IRevisionBuildControl;
    FJob: TServiceLearningJob;
    FModel: TServiceModel;
    FSelection: TServiceSelection;
    FServiceRoot: String;
  protected
    procedure Execute; override;
  public
    constructor Create(const AServiceRoot: String;
      const AModel: TServiceModel; const ASelection: TServiceSelection;
      const AJob: TServiceLearningJob;
      const ACancelBeforeBuild, ACancelBeforeWrite: Boolean);
    destructor Destroy; override;
    procedure RequestCancel;
    property JobId: String read FJob.JobId;
  end;

constructor TBoundTimedArgoArtifacts.Create(const AArgoRoot: String;
  const AExtraProtected: TArgoRevisionIDs;
  const AProtectExternalInList: Boolean);
begin
  inherited Create;
  FArgoRoot := AArgoRoot;
  FExtraProtected := Copy(AExtraProtected);
  FProtectExternalInList := AProtectExternalInList;
  FPersistMs := 0;
  FValidateMs := 0;
  FPeakMemoryBytes := 0;
end;

procedure TBoundTimedArgoArtifacts.SamplePeak;
var
  LMem: Int64;
begin
  LMem := SampleProcessMemoryBytes;
  if LMem > FPeakMemoryBytes then
  begin
    FPeakMemoryBytes := LMem;
  end;
end;

function TBoundTimedArgoArtifacts.WriteModel(const ARoot, AModelId,
  ARevisionId: String; const AIslands: TMuseIslands;
  out AError: String): Boolean;
var
  LStarted: QWord;
begin
  LStarted := GetTickCount64;
  Result := inherited WriteModel(FArgoRoot, AModelId, ARevisionId,
    AIslands, AError);
  Inc(FPersistMs, Int64(GetTickCount64 - LStarted));
  SamplePeak;
end;

function TBoundTimedArgoArtifacts.WriteModel(const ARoot, AModelId,
  ARevisionId: String; const AModel: TMuseModel;
  out AError: String): Boolean;
var
  LStarted: QWord;
begin
  LStarted := GetTickCount64;
  Result := inherited WriteModel(FArgoRoot, AModelId, ARevisionId,
    AModel, AError);
  Inc(FPersistMs, Int64(GetTickCount64 - LStarted));
  SamplePeak;
end;

function TBoundTimedArgoArtifacts.RevisionExists(const ARoot,
  ARevisionId: String): Boolean;
begin
  Result := inherited RevisionExists(FArgoRoot, ARevisionId);
end;

function TBoundTimedArgoArtifacts.ValidateRevision(const ARoot,
  ARevisionId: String; out AError: String): Boolean;
var
  LStarted: QWord;
begin
  LStarted := GetTickCount64;
  Result := inherited ValidateRevision(FArgoRoot, ARevisionId, AError);
  Inc(FValidateMs, Int64(GetTickCount64 - LStarted));
  SamplePeak;
end;

function TBoundTimedArgoArtifacts.RemoveRevision(const ARoot,
  ARevisionId: String; out AError: String): Boolean;
begin
  if IsProtectedRevision(FExtraProtected, ARevisionId) then
  begin
    AError := 'Revision is pinned by active service references';
    Exit(False);
  end;
  Result := inherited RemoveRevision(FArgoRoot, ARevisionId, AError);
end;

function TBoundTimedArgoArtifacts.ListRevisions(const ARoot: String;
  out ARevisionIds: TStringArray; out AError: String): Boolean;
var
  LAll: TStringArray;
  LCount: Integer;
  LIndex: Integer;
begin
  Result := inherited ListRevisions(FArgoRoot, LAll, AError);
  if not Result then
  begin
    ARevisionIds := nil;
    Exit;
  end;
  if not FProtectExternalInList then
  begin
    ARevisionIds := LAll;
    Exit;
  end;
  ARevisionIds := nil;
  LCount := 0;
  for LIndex := 0 to High(LAll) do
  begin
    if not IsProtectedRevision(FExtraProtected, LAll[LIndex]) then
    begin
      SetLength(ARevisionIds, LCount + 1);
      ARevisionIds[LCount] := LAll[LIndex];
      Inc(LCount);
    end;
  end;
end;

function TBoundTimedArgoArtifacts.CollectUnreferenced(const ARoot: String;
  const ARetainedRevisionIds: array of String; out ARemoved: Integer;
  out AError: String): Boolean;
var
  LIndex: Integer;
  LList: TStringList;
  LMerged: array of String;
begin
  LList := TStringList.Create;
  try
    LList.Sorted := True;
    LList.Duplicates := dupIgnore;
    for LIndex := 0 to High(ARetainedRevisionIds) do
    begin
      if ARetainedRevisionIds[LIndex] <> '' then
      begin
        LList.Add(ARetainedRevisionIds[LIndex]);
      end;
    end;
    for LIndex := 0 to High(FExtraProtected) do
    begin
      if FExtraProtected[LIndex] <> '' then
      begin
        LList.Add(FExtraProtected[LIndex]);
      end;
    end;
    SetLength(LMerged, LList.Count);
    for LIndex := 0 to LList.Count - 1 do
    begin
      LMerged[LIndex] := LList[LIndex];
    end;
  finally
    LList.Free;
  end;
  Result := inherited CollectUnreferenced(FArgoRoot, LMerged, ARemoved, AError);
end;

constructor TTimedLearningBuilder.Create(const AEnableClouds: Boolean);
var
  LCloudOpt: TCloudLearnOptions;
begin
  inherited Create;
  FLearnMs := 0;
  FPeakMemoryBytes := 0;
  if AEnableClouds then
  begin
    LCloudOpt := DefaultCloudLearnOptions;
    FInner := TLearningRevisionBuilder.Create(DefaultLearningLimits, LCloudOpt);
  end
  else
  begin
    FInner := TLearningRevisionBuilder.Create(DefaultLearningLimits);
  end;
end;

destructor TTimedLearningBuilder.Destroy;
begin
  FInner.Free;
  inherited Destroy;
end;

procedure TTimedLearningBuilder.SamplePeak;
var
  LMem: Int64;
begin
  LMem := SampleProcessMemoryBytes;
  if LMem > FPeakMemoryBytes then
  begin
    FPeakMemoryBytes := LMem;
  end;
end;

function TTimedLearningBuilder.Fingerprint: String;
begin
  Result := FInner.Fingerprint;
end;

function TTimedLearningBuilder.Build(const ASources: TRevisionSources;
  const AMode: TStageMode; const AControl: IRevisionBuildControl;
  out AIslands: TMuseIslands; out AStats: TRevisionBuildStats;
  out AError: String): Boolean;
var
  LStarted: QWord;
begin
  LStarted := GetTickCount64;
  Result := FInner.Build(ASources, AMode, AControl, AIslands, AStats, AError);
  Inc(FLearnMs, Int64(GetTickCount64 - LStarted));
  SamplePeak;
end;

function TTimedLearningBuilder.BuildModel(const ASources: TRevisionSources;
  const AMode: TStageMode; const AControl: IRevisionBuildControl;
  out AModel: TMuseModel; out AStats: TRevisionBuildStats;
  out AError: String): Boolean;
var
  LStarted: QWord;
begin
  LStarted := GetTickCount64;
  Result := FInner.BuildModel(ASources, AMode, AControl, AModel, AStats,
    AError);
  Inc(FLearnMs, Int64(GetTickCount64 - LStarted));
  SamplePeak;
end;

constructor TJobBuildControl.Create;
begin
  inherited Create;
  FLock := SyncObjs.TCriticalSection.Create;
  FCancelled := False;
  FPhase := 'queued';
  FDone := 0;
  FTotal := 0;
end;

destructor TJobBuildControl.Destroy;
begin
  FLock.Free;
  inherited Destroy;
end;

procedure TJobBuildControl.Cancel;
begin
  FLock.Acquire;
  try
    FCancelled := True;
  finally
    FLock.Release;
  end;
end;

function TJobBuildControl.Cancelled: Boolean;
begin
  FLock.Acquire;
  try
    Result := FCancelled;
  finally
    FLock.Release;
  end;
end;

procedure TJobBuildControl.Report(const APhase: String;
  const ADone, ATotal: Int64);
begin
  FLock.Acquire;
  try
    FPhase := APhase;
    FDone := ADone;
    FTotal := ATotal;
  finally
    FLock.Release;
  end;
end;

procedure TJobBuildControl.Snapshot(out APhase: String;
  out ADone, ATotal: Int64);
begin
  FLock.Acquire;
  try
    APhase := FPhase;
    ADone := FDone;
    ATotal := FTotal;
  finally
    FLock.Release;
  end;
end;

function SanitizeStageFailure(const AStatus: TStageStatus): String;
begin
  case AStatus of
    muse.revisions.ssCancelled:
      Result := 'Learning job cancelled';
    muse.revisions.ssLockBusy:
      Result := 'Model lifecycle writer is busy';
    muse.revisions.ssConflict:
      Result := 'Candidate revision conflicts with an existing stage';
    muse.revisions.ssInvalid:
      Result := 'Invalid learning job inputs or base revision';
    muse.revisions.ssBuildFailed:
      Result := 'Learning job build failed';
  else
    Result := 'Could not persist or validate candidate revision';
  end;
end;

constructor TServiceLearningWorker.Create(const AServiceRoot: String;
  const AModel: TServiceModel; const ASelection: TServiceSelection;
  const AJob: TServiceLearningJob;
  const ACancelBeforeBuild, ACancelBeforeWrite: Boolean);
begin
  inherited Create(True);
  FreeOnTerminate := False;
  FServiceRoot := AServiceRoot;
  FModel := AModel;
  FSelection := CopyServiceSelection(ASelection);
  FJob := AJob;
  FCancelBeforeBuild := ACancelBeforeBuild;
  FCancelBeforeWrite := ACancelBeforeWrite;
  FControl := TJobBuildControl.Create;
  FControlIntf := FControl;
end;

destructor TServiceLearningWorker.Destroy;
begin
  FControlIntf := nil;
  inherited Destroy;
end;

procedure TServiceLearningWorker.RequestCancel;
begin
  FControl.Cancel;
end;

procedure TServiceLearningWorker.Execute;
var
  LArtifacts: TBoundTimedArgoArtifacts;
  LBaseOk: Boolean;
  LBuilder: TTimedLearningBuilder;
  LBytes: TBytes;
  LColStore: TFileRevisionSourceStore;
  LError: String;
  LIndex: Integer;
  LInfo: TRevisionInfos;
  LJob: TServiceLearningJob;
  LManager: TRevisionManager;
  LManagerBase: String;
  LPeak: Int64;
  LPhase: String;
  LDone: Int64;
  LTotal: Int64;
  LReceipt: TStageReceipt;
  LSources: TRevisionSources;
  LStageOk: Boolean;
  LStageReq: TStageRequest;
  LStore: TMuseServiceStore;
begin
  LJob := FJob;
  LStore := TMuseServiceStore.Create(FServiceRoot);
  try
    try
      if not FControl.Cancelled then
      begin
        LJob.Status := sjRunning;
        LJob.Phase := 'prepare';
        LJob.ProgressDone := 0;
        LJob.ProgressTotal := Length(FSelection.Items);
        LStore.UpdateLearningJob(LJob, LError);
      end;

      if FControl.Cancelled then
      begin
        LJob.Status := sjCancelled;
        LJob.Phase := 'cancelled';
        LJob.ErrorMessage := 'Learning job cancelled';
        LJob.FinishedUtc := ServiceNowUtc;
        LStore.UpdateLearningJob(LJob, LError);
        Exit;
      end;

      LColStore := TFileRevisionSourceStore.Create(
        ModelCollectionSourcesDir(FServiceRoot, FModel));
      try
        SetLength(LSources, Length(FSelection.Items));
        for LIndex := 0 to High(FSelection.Items) do
        begin
          if FControl.Cancelled then
          begin
            LJob.Status := sjCancelled;
            LJob.Phase := 'cancelled';
            LJob.ErrorMessage := 'Learning job cancelled';
            LJob.FinishedUtc := ServiceNowUtc;
            LStore.UpdateLearningJob(LJob, LError);
            Exit;
          end;
          if not LColStore.Read(FSelection.Items[LIndex].ContentId, LBytes,
              LError) then
          begin
            LJob.Status := sjFailed;
            LJob.Phase := 'failed';
            LJob.ErrorMessage := 'Selected source payload is unavailable';
            LJob.FinishedUtc := ServiceNowUtc;
            LStore.UpdateLearningJob(LJob, LError);
            Exit;
          end;
          LSources[LIndex].ContributionId :=
            FSelection.Items[LIndex].ContributionId;
          LSources[LIndex].ContentId := FSelection.Items[LIndex].ContentId;
          LSources[LIndex].Bytes := LBytes;
        end;
      finally
        LColStore.Free;
      end;

      LManagerBase := ResolveManagerServiceBase(FServiceRoot, FModel);
      LBuilder := TTimedLearningBuilder.Create(LJob.EnableClouds);
      LArtifacts := TBoundTimedArgoArtifacts.Create(FModel.ArgoRoot, nil);
      try
        LManager := TRevisionManager.Create(LManagerBase, FModel.ModelId,
          LBuilder, LArtifacts);
        try
          LStageReq := Default(TStageRequest);
          LStageReq.ModelId := FModel.ModelId;
          LStageReq.RevisionId := LJob.TargetRevision;
          LStageReq.BaseRevisionId := LJob.BaseRevision;
          if (LJob.Mode = smRebuild) and (LJob.BaseRevision <> '') then
          begin
            LBaseOk := False;
            if LManager.ListRevisions(LInfo, LError) then
            begin
              for LIndex := 0 to High(LInfo) do
              begin
                if LInfo[LIndex].RevisionId = LJob.BaseRevision then
                begin
                  LBaseOk := True;
                  Break;
                end;
              end;
            end;
            if not LBaseOk then
            begin
              LStageReq.BaseRevisionId := '';
            end;
          end;
          LStageReq.Mode := LJob.Mode;
          LStageReq.ExpectedDefaultRevision := LManager.DefaultRevision;
          LStageReq.ActorId := LJob.RequesterUsername;
          LStageReq.Control := FControlIntf;
          LStageReq.CancelBeforeBuild := FCancelBeforeBuild;
          LStageReq.CancelBeforeWrite := FCancelBeforeWrite;

          LStageOk := LManager.Stage(LStageReq, LSources, LReceipt);
        finally
          LManager.Free;
        end;

        FControl.Snapshot(LPhase, LDone, LTotal);
        LJob.Phase := LPhase;
        LJob.ProgressDone := LDone;
        LJob.ProgressTotal := LTotal;
        LJob.LearnMs := LBuilder.LearnMs;
        LJob.PersistMs := LArtifacts.PersistMs;
        LJob.ValidateMs := LArtifacts.ValidateMs;
        LPeak := LBuilder.PeakMemoryBytes;
        if LArtifacts.PeakMemoryBytes > LPeak then
        begin
          LPeak := LArtifacts.PeakMemoryBytes;
        end;
        LJob.PeakMemoryBytes := LPeak;
        LJob.Stats := LReceipt.Stats;
        LJob.FinishedUtc := ServiceNowUtc;

        if LStageOk and (LReceipt.Status in
            [muse.revisions.ssStaged, muse.revisions.ssAlreadyStaged]) and
            LReceipt.Validated then
        begin
          LJob.Status := sjSucceeded;
          LJob.Phase := 'completed';
          LJob.ErrorMessage := '';
        end
        else if (LReceipt.Status = muse.revisions.ssCancelled) or
            FControl.Cancelled then
        begin
          LJob.Status := sjCancelled;
          LJob.Phase := 'cancelled';
          LJob.ErrorMessage := 'Learning job cancelled';
        end
        else
        begin
          LJob.Status := sjFailed;
          LJob.Phase := 'failed';
          LJob.ErrorMessage := SanitizeStageFailure(LReceipt.Status);
        end;
        LStore.UpdateLearningJob(LJob, LError);
      finally
        LArtifacts.Free;
        LBuilder.Free;
      end;
    except
      on Exception do
      begin
        LJob.Status := sjFailed;
        LJob.Phase := 'failed';
        LJob.ErrorMessage := 'Learning job failed unexpectedly';
        LJob.FinishedUtc := ServiceNowUtc;
        LStore.UpdateLearningJob(LJob, LError);
      end;
    end;
  finally
    LStore.Free;
  end;
end;

constructor TMuseService.Create(const AServiceRoot: String;
  const AHasher: IMusePasswordHasher; const AArgoCacheCapacity: Integer);
var
  LError: String;
  LOwnerLease: TLifecycleLease;
  LReconciledJobs: Integer;
begin
  inherited Create;
  FStore := TMuseServiceStore.Create(AServiceRoot);
  FThemis := TThemisAdminManager.Create(FStore.ServiceRoot);
  FWorkers := nil;
  FWorkersLock := SyncObjs.TCriticalSection.Create;
  FOwnerLease := nil;
  if not ForceDirectories(NativePath(FStore.ServiceRoot)) then
  begin
    raise Exception.Create('Could not initialize service storage');
  end;
  if not TryAcquireLifecycleLease(NativePath(IncludeTrailingPathDelimiter(
      FStore.ServiceRoot) + 'service.owner.lease'), lmExclusive, LOwnerLease,
      LError) then
  begin
    raise Exception.Create('Service root already has an active owner');
  end;
  FOwnerLease := LOwnerLease;
  if FStore.ReconcileInterruptedLearningJobs(LReconciledJobs, LError) <>
      sssOk then
  begin
    raise Exception.Create(
      'Could not reconcile interrupted learning jobs');
  end;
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
  FContextGenerator := nil;
end;

destructor TMuseService.Destroy;
var
  LIndex: Integer;
  LSnapshot: array of TThread;
begin
  FWorkersLock.Acquire;
  try
    LSnapshot := Copy(FWorkers);
    FWorkers := nil;
  finally
    FWorkersLock.Release;
  end;
  for LIndex := 0 to High(LSnapshot) do
  begin
    LSnapshot[LIndex].WaitFor;
    LSnapshot[LIndex].Free;
  end;
  FWorkersLock.Free;
  FThemis.Free;
  FOwnerLease.Free;
  FStore.Free;
  inherited Destroy;
end;

procedure TMuseService.PruneFinishedWorkers;
var
  LIndex: Integer;
  LKeep: Integer;
  LToFree: array of TThread;
begin
  LToFree := nil;
  FWorkersLock.Acquire;
  try
    LKeep := 0;
    for LIndex := 0 to High(FWorkers) do
    begin
      if FWorkers[LIndex].Finished then
      begin
        SetLength(LToFree, Length(LToFree) + 1);
        LToFree[High(LToFree)] := FWorkers[LIndex];
      end
      else
      begin
        FWorkers[LKeep] := FWorkers[LIndex];
        Inc(LKeep);
      end;
    end;
    SetLength(FWorkers, LKeep);
  finally
    FWorkersLock.Release;
  end;
  for LIndex := 0 to High(LToFree) do
  begin
    LToFree[LIndex].WaitFor;
    LToFree[LIndex].Free;
  end;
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

function AdaptiveSignatureField(const AValue: String;
  const AAdaptiveWork: Boolean): String;
begin
  Result := AValue;
  if AAdaptiveWork then
  begin
    Result := Result + '#adaptive-work';
  end;
end;

function AdaptiveHistory(const AReader: TMuseReader;
  const ASnapshot: TContextSnapshot;
  const AGenerator: IMuseContextGenerator): TMuseSpans;
var
  LCount: Integer;
  LIndex: Integer;
  LOmitFinalMuse: Boolean;
begin
  Result := nil;
  LCount := Length(ASnapshot.Frames);
  LOmitFinalMuse :=
    (not Assigned(AGenerator) or
    not AGenerator.Matches(AReader.ModelId, AReader.Revision)) and
    (ASnapshot.ModelId = AReader.ModelId) and
    (ASnapshot.Revision = AReader.Revision) and
    (LCount > 0) and (ASnapshot.Frames[LCount - 1].Author = caMuse);
  if LOmitFinalMuse then
  begin
    Dec(LCount);
  end;
  SetLength(Result, LCount);
  for LIndex := 0 to LCount - 1 do
  begin
    Result[LIndex] := ASnapshot.Frames[LIndex].Bytes;
  end;
end;

function AdaptiveRebindHistory(const ASnapshot: TContextSnapshot;
  out APrompt: RawByteString): TMuseSpans;
var
  LIndex: Integer;
begin
  Result := nil;
  APrompt := '';
  if Length(ASnapshot.Frames) < 2 then
  begin
    Exit;
  end;
  APrompt := ASnapshot.Frames[Length(ASnapshot.Frames) - 2].Bytes;
  SetLength(Result, Length(ASnapshot.Frames) - 2);
  for LIndex := 0 to High(Result) do
  begin
    Result[LIndex] := ASnapshot.Frames[LIndex].Bytes;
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
      EffectiveModelDefault(LRaw[LIndex]);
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
  LBranchId: String;
  LCaller: TServiceAccount;
  LRaw: TServiceBranch;
  LStoreStatus: TServiceStoreStatus;
begin
  LBranchId := ABranchId;
  ABranch := Default(TServiceBranchInfo);
  Result := Authenticate(AToken, LCaller, AError);
  if Result <> ssOk then
  begin
    Exit;
  end;
  LStoreStatus := FStore.FindBranchOwned(LCaller.Id, LBranchId, LRaw, AError);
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
  LTurnId: String;
begin
  LTurnId := ATurnId;
  ATurn := Default(TServiceTurnInfo);
  Result := Authenticate(AToken, LCaller, AError);
  if Result <> ssOk then
  begin
    Exit;
  end;
  LStoreStatus := FStore.FindTurnOwned(LCaller.Id, LTurnId, LRaw, AError);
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
  LHistory: TMuseSpans;
  LModel: TServiceModel;
  LOk: Boolean;
  LOptions: TGenerationOptions;
  LParentByRef: TServiceTurn;
  LParentSnapshot: TContextSnapshot;
  LParentTurn: TServiceTurn;
  LParentTurnId: String;
  LPrompt: RawByteString;
  LReader: TMuseReader;
  LRequestId: String;
  LSignature: String;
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
    if LHasParent and (LParentByRef.SnapshotRef <> LParentTurn.SnapshotRef) then
    begin
      AResponse.ErrorMessage :=
        'Parent turn ID disagrees with parent graph reference';
      Exit(ssInvalidRequest);
    end;
    if not LHasParent then
    begin
      LParentTurn := LParentByRef;
      LParentTurnId := LParentTurn.TurnId;
      LHasParent := True;
    end;
  end;

  if ARequest.AdaptiveWork then
  begin
    if ARequest.UseOptions then
    begin
      LOptions := ARequest.Options;
    end
    else
    begin
      LOptions := AdaptiveWorkLimits(DefaultGenerationOptions);
    end;
    LOptions.BaselineStopping := False;
  end
  else if ARequest.UseOptions then
  begin
    LOptions := ARequest.Options;
    { Service policy belongs to the pinned revision. Normalize native
      requests to the same options as HTTP before checking idempotency. }
    LOptions.BaselineStopping := False;
  end
  else
  begin
    LOptions := DefaultGenerationOptions;
  end;
  LSignature := '';
  if LRequestId <> '' then
  begin
    LSignature := GenerationRequestSignature(ARequest.BranchId,
      ARequest.ParentTurnId, ARequest.ParentGraphRef, ARequest.ModelId,
      AdaptiveSignatureField(ARequest.RevisionId, ARequest.AdaptiveWork),
      ARequest.PromptBytes, ARequest.RebindOnly, LOptions);
    LStoreStatus := FStore.FindTurnByRequestIdOwned(LCaller.Id, LRequestId,
      LSignature, LExisting, LError);
    if LStoreStatus = sssOk then
    begin
      PopulateResponseFromTurn(LExisting, True, AResponse);
      Exit(ssOk);
    end;
    if LStoreStatus <> sssNotFound then
    begin
      AResponse.ErrorMessage := LError;
      Exit(MapStoreError(LStoreStatus));
    end;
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
    if ARequest.AdaptiveWork then
    begin
      LPrompt := ARequest.PromptBytes;
      LHistory := nil;
      if LHasParent then
      begin
        if ARequest.RebindOnly then
        begin
          LHistory := AdaptiveRebindHistory(LParentSnapshot, LPrompt);
        end
        else
        begin
          LHistory := AdaptiveHistory(LReader, LParentSnapshot,
            FContextGenerator);
        end;
      end;
      LOptions := AdaptiveGenerationOptions(LReader, LPrompt, LOptions,
        LHistory);
    end;
    if LHasParent then
    begin
      if ARequest.RebindOnly then
      begin
        LOk := RebindContextWithGenerator(LReader, LOptions, LParentSnapshot,
          FContextGenerator, LChild, LDiag);
      end
      else
      begin
        LOk := ContinueContextWithGenerator(LReader, ARequest.PromptBytes,
          LOptions, LParentSnapshot, FContextGenerator, LChild, LDiag);
      end;
    end
    else
    begin
      LOk := StartContextWithGenerator(LReader, ARequest.PromptBytes, LOptions,
        FContextGenerator, LChild, LDiag);
    end;
    if (not LOk) and (LDiag.Status = csNoCandidate) and
        (not Assigned(FContextGenerator) or
        not FContextGenerator.Matches(LReader.ModelId, LReader.Revision)) then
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
  LTurn.RequestSignature := LSignature;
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

{ M15 Private History Management }

function TMuseService.RenameBranch(const AToken, ABranchId, ATitle: String;
  out ABranch: TServiceBranchInfo; out AError: String): TServiceStatus;
var
  LBranchId: String;
  LCaller: TServiceAccount;
  LRaw: TServiceBranch;
  LStoreStatus: TServiceStoreStatus;
  LTitle: String;
begin
  LBranchId := ABranchId;
  LTitle := ATitle;
  ABranch := Default(TServiceBranchInfo);
  Result := Authenticate(AToken, LCaller, AError);
  if Result <> ssOk then
  begin
    Exit;
  end;
  if not ValidLabelText(LTitle, CMaximumTitleLength, True) then
  begin
    AError := 'Invalid branch title';
    Exit(ssInvalidRequest);
  end;
  LStoreStatus := FStore.RenameBranchOwned(LCaller.Id, LBranchId,
    Trim(LTitle), LRaw, AError);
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

function TMuseService.ArchiveBranch(const AToken, ABranchId: String;
  const AArchived: Boolean; out ABranch: TServiceBranchInfo;
  out AError: String): TServiceStatus;
var
  LBranchId: String;
  LCaller: TServiceAccount;
  LRaw: TServiceBranch;
  LStoreStatus: TServiceStoreStatus;
begin
  LBranchId := ABranchId;
  ABranch := Default(TServiceBranchInfo);
  Result := Authenticate(AToken, LCaller, AError);
  if Result <> ssOk then
  begin
    Exit;
  end;
  LStoreStatus := FStore.ArchiveBranchOwned(LCaller.Id, LBranchId,
    AArchived, LRaw, AError);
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

function TMuseService.DeleteBranch(const AToken, ABranchId: String;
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
  LStoreStatus := FStore.DeleteBranchOwned(LCaller.Id, ABranchId, AError);
  if LStoreStatus = sssNotFound then
  begin
    AError := COpaqueAccessError;
    Exit(ssForbidden);
  end;
  Result := MapStoreError(LStoreStatus);
end;

function TMuseService.SearchBranches(const AToken, AQuery: String;
  const AIncludeArchived: Boolean; out ABranches: TServiceBranchInfos;
  out AError: String): TServiceStatus;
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
  LStoreStatus := FStore.SearchBranchesOwned(LCaller.Id, AQuery,
    AIncludeArchived, LRaw, AError);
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

function TMuseService.ListBranchTurnsPaged(const AToken, ABranchId: String;
  const AOffset, ALimit: Integer; out ATurns: TServiceTurnInfos;
  out ATotal: Integer; out AError: String): TServiceStatus;
var
  LCaller: TServiceAccount;
  LIndex: Integer;
  LRaw: TServiceTurns;
  LStoreStatus: TServiceStoreStatus;
begin
  ATurns := nil;
  ATotal := 0;
  Result := Authenticate(AToken, LCaller, AError);
  if Result <> ssOk then
  begin
    Exit;
  end;
  if (AOffset < 0) or (ALimit < 0) then
  begin
    AError := 'Pagination offset and limit must be nonnegative';
    Exit(ssInvalidRequest);
  end;
  LStoreStatus := FStore.ListBranchTurnsPagedOwned(LCaller.Id, ABranchId,
    AOffset, ALimit, LRaw, ATotal, AError);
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

{ M16 Model Switching & Contextual Branching }

function TMuseService.ForkBranchFromTurn(const AToken: String;
  const ARequest: TServiceForkRequest; out ABranch: TServiceBranchInfo;
  out AResponse: TServiceGenerateResponse): TServiceStatus;
var
  LAlready: Boolean;
  LCaller: TServiceAccount;
  LChild: TContextSnapshot;
  LCreatedBranch: TServiceBranch;
  LDiag: TContextDiagnostic;
  LError: String;
  LExisting: TServiceTurn;
  LFailedGraph: TReplyGraph;
  LGenReq: TServiceGenerateRequest;
  LHasFailedGraph: Boolean;
  LHasSource: Boolean;
  LHistory: TMuseSpans;
  LInLineage: Boolean;
  LOk: Boolean;
  LOptions: TGenerationOptions;
  LParentBranchId: String;
  LParentSnapshot: TContextSnapshot;
  LPrompt: RawByteString;
  LRequestId: String;
  LSignature: String;
  LSourceBranch: TServiceBranch;
  LSourceByRef: TServiceTurn;
  LSourceModel: TServiceModel;
  LSourceReader: TMuseReader;
  LSourceTurn: TServiceTurn;
  LStoreStatus: TServiceStoreStatus;
  LTargetModel: TServiceModel;
  LTargetReader: TMuseReader;
  LTurn: TServiceTurn;
begin
  ABranch := Default(TServiceBranchInfo);
  AResponse := Default(TServiceGenerateResponse);
  Result := Authenticate(AToken, LCaller, LError);
  if Result <> ssOk then
  begin
    AResponse.ErrorMessage := LError;
    Exit;
  end;

  if ARequest.DeclaredByteLength <> Length(ARequest.PromptBytes) then
  begin
    AResponse.ErrorMessage := 'Declared byte length disagrees with payload';
    Exit(ssInvalidRequest);
  end;
  if ARequest.RebindOnly and (Length(ARequest.PromptBytes) <> 0) then
  begin
    AResponse.ErrorMessage := 'Rebind fork must carry zero prompt bytes';
    Exit(ssInvalidRequest);
  end;
  if (not IsArgoIdentifier(ARequest.TargetModelId)) or
      (not IsArgoIdentifier(ARequest.TargetRevisionId)) then
  begin
    AResponse.ErrorMessage := 'Target model ID and revision ID are required';
    Exit(ssInvalidRequest);
  end;
  if not ValidLabelText(ARequest.Title, CMaximumTitleLength, True) then
  begin
    AResponse.ErrorMessage := 'Invalid branch title';
    Exit(ssInvalidRequest);
  end;
  LRequestId := ARequest.RequestId;
  if (LRequestId <> '') and (not IsArgoIdentifier(LRequestId)) then
  begin
    AResponse.ErrorMessage := 'Invalid request ID';
    Exit(ssInvalidRequest);
  end;

  { Authorize source branch and turn under caller BEFORE resolving models. }
  LSourceBranch := Default(TServiceBranch);
  if ARequest.SourceBranchId <> '' then
  begin
    LStoreStatus := FStore.FindBranchOwned(LCaller.Id, ARequest.SourceBranchId,
      LSourceBranch, LError);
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

  LHasSource := False;
  LSourceTurn := Default(TServiceTurn);
  if ARequest.SourceTurnId <> '' then
  begin
    LStoreStatus := FStore.FindTurnOwned(LCaller.Id, ARequest.SourceTurnId,
      LSourceTurn, LError);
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
    if ARequest.SourceBranchId <> '' then
    begin
      LStoreStatus := FStore.IsTurnInBranchLineageOwned(LCaller.Id,
        ARequest.SourceBranchId, LSourceTurn.TurnId, LInLineage, LError);
      if (LStoreStatus <> sssOk) or (not LInLineage) then
      begin
        AResponse.ErrorMessage := COpaqueAccessError;
        Exit(ssForbidden);
      end;
    end;
    LHasSource := True;
  end;

  if ARequest.SourceGraphRef <> '' then
  begin
    LStoreStatus := FStore.FindTurnBySnapshotRefOwned(LCaller.Id,
      ARequest.SourceGraphRef, LSourceByRef, LError);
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
    if LHasSource and (LSourceByRef.SnapshotRef <> LSourceTurn.SnapshotRef) then
    begin
      AResponse.ErrorMessage :=
        'Source turn ID disagrees with source graph reference';
      Exit(ssInvalidRequest);
    end;
    if not LHasSource then
    begin
      if ARequest.SourceBranchId <> '' then
      begin
        LStoreStatus := FStore.IsTurnInBranchLineageOwned(LCaller.Id,
          ARequest.SourceBranchId, LSourceByRef.TurnId, LInLineage, LError);
        if (LStoreStatus <> sssOk) or (not LInLineage) then
        begin
          AResponse.ErrorMessage := COpaqueAccessError;
          Exit(ssForbidden);
        end;
      end;
      LSourceTurn := LSourceByRef;
      LHasSource := True;
    end;
  end;

  if (not LHasSource) and (ARequest.SourceBranchId <> '') and
      (LSourceBranch.TipTurnId <> '') then
  begin
    LStoreStatus := FStore.FindTurnOwned(LCaller.Id, LSourceBranch.TipTurnId,
      LSourceTurn, LError);
    if LStoreStatus <> sssOk then
    begin
      AResponse.ErrorMessage := LError;
      Exit(MapStoreError(LStoreStatus));
    end;
    LHasSource := True;
  end;

  if not LHasSource then
  begin
    AResponse.ErrorMessage := 'Fork requires an existing source turn';
    Exit(ssInvalidRequest);
  end;

  if ARequest.AdaptiveWork then
  begin
    if ARequest.UseOptions then
    begin
      LOptions := ARequest.Options;
    end
    else
    begin
      LOptions := AdaptiveWorkLimits(DefaultGenerationOptions);
    end;
    LOptions.BaselineStopping := False;
  end
  else if ARequest.UseOptions then
  begin
    LOptions := ARequest.Options;
    LOptions.BaselineStopping := False;
  end
  else
  begin
    LOptions := DefaultGenerationOptions;
  end;

  LSignature := '';
  if LRequestId <> '' then
  begin
    LSignature := ForkRequestSignature(ARequest.SourceBranchId,
      ARequest.SourceTurnId, ARequest.SourceGraphRef, ARequest.TargetModelId,
      AdaptiveSignatureField(ARequest.TargetRevisionId,
      ARequest.AdaptiveWork), Trim(ARequest.Title), ARequest.PromptBytes,
      ARequest.RebindOnly, LOptions);
    LStoreStatus := FStore.FindTurnByRequestIdOwned(LCaller.Id, LRequestId,
      LSignature, LExisting, LError);
    if LStoreStatus = sssOk then
    begin
      if FStore.FindBranchOwned(LCaller.Id, LExisting.BranchId,
          LCreatedBranch, LError) = sssOk then
      begin
        ABranch := ProjectBranch(LCreatedBranch);
      end;
      PopulateResponseFromTurn(LExisting, True, AResponse);
      Exit(ssOk);
    end;
    if LStoreStatus <> sssNotFound then
    begin
      AResponse.ErrorMessage := LError;
      Exit(MapStoreError(LStoreStatus));
    end;
  end;

  if (not LSourceTurn.HasSnapshot) or
      (Length(LSourceTurn.SnapshotBytes) = 0) or
      (not DecodeContextSnapshot(LSourceTurn.SnapshotBytes, LParentSnapshot,
      LError)) then
  begin
    AResponse.ErrorMessage := 'Source turn snapshot failed integrity checks';
    Exit(ssDamaged);
  end;

  LStoreStatus := FStore.FindModel(ARequest.TargetModelId, LTargetModel,
    LError);
  if LStoreStatus <> sssOk then
  begin
    AResponse.ErrorMessage := LError;
    Exit(MapStoreError(LStoreStatus));
  end;

  { Pin both source and target revisions until the new branch is durable. }
  LSourceReader := nil;
  LTargetReader := nil;
  try
    if FStore.FindModel(LSourceTurn.ModelId, LSourceModel, LError) = sssOk then
    begin
      Result := OpenPinnedReader(LSourceModel, LSourceTurn.RevisionId,
        LSourceReader, LError);
      if Result <> ssOk then
      begin
        AResponse.ErrorMessage := LError;
        Exit;
      end;
    end;

    Result := OpenPinnedReader(LTargetModel, ARequest.TargetRevisionId,
      LTargetReader, LError);
    if Result <> ssOk then
    begin
      AResponse.ErrorMessage := LError;
      Exit;
    end;

    if ARequest.AdaptiveWork then
    begin
      LPrompt := ARequest.PromptBytes;
      if ARequest.RebindOnly then
      begin
        LHistory := AdaptiveRebindHistory(LParentSnapshot, LPrompt);
      end
      else
      begin
        LHistory := AdaptiveHistory(LTargetReader, LParentSnapshot,
          FContextGenerator);
      end;
      LOptions := AdaptiveGenerationOptions(LTargetReader, LPrompt, LOptions,
        LHistory);
    end;

    if ARequest.RebindOnly then
    begin
      LOk := RebindContextWithGenerator(LTargetReader, LOptions,
        LParentSnapshot, FContextGenerator, LChild, LDiag);
    end
    else
    begin
      LOk := ContinueContextWithGenerator(LTargetReader,
        ARequest.PromptBytes, LOptions, LParentSnapshot, FContextGenerator,
        LChild, LDiag);
    end;

    LFailedGraph := Default(TReplyGraph);
    LHasFailedGraph := False;
    if (not LOk) and (LDiag.Status = csNoCandidate) and
        (not Assigned(FContextGenerator) or
        not FContextGenerator.Matches(LTargetReader.ModelId,
        LTargetReader.Revision)) then
    begin
      LGenReq := Default(TServiceGenerateRequest);
      LGenReq.ModelId := ARequest.TargetModelId;
      LGenReq.RevisionId := ARequest.TargetRevisionId;
      LGenReq.PromptBytes := ARequest.PromptBytes;
      LGenReq.DeclaredByteLength := ARequest.DeclaredByteLength;
      LGenReq.Options := LOptions;
      LGenReq.UseOptions := True;
      LGenReq.AdaptiveWork := ARequest.AdaptiveWork;
      LGenReq.RebindOnly := ARequest.RebindOnly;
      LHasFailedGraph := CaptureNoCandidateGraph(LTargetReader, LGenReq,
        LOptions, True, LParentSnapshot, LFailedGraph);
    end;

    if (not LOk) or (LDiag.Status <> csReady) then
    begin
      AResponse.Committed := False;
      AResponse.IdempotentReplay := False;
      AResponse.ParentTurnId := LSourceTurn.TurnId;
      AResponse.ModelId := ARequest.TargetModelId;
      AResponse.RevisionId := ARequest.TargetRevisionId;
      AResponse.ParentGraphRef := LSourceTurn.SnapshotRef;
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
        AResponse.Graph.ModelId := ARequest.TargetModelId;
      end;
      if AResponse.Graph.Revision = '' then
      begin
        AResponse.Graph.Revision := ARequest.TargetRevisionId;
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

    if ARequest.SourceBranchId <> '' then
    begin
      LParentBranchId := ARequest.SourceBranchId;
    end
    else
    begin
      LParentBranchId := LSourceTurn.BranchId;
    end;

    LTurn := Default(TServiceTurn);
    LTurn.OwnerUserId := LCaller.Id;
    LTurn.BranchId := '';
    LTurn.ParentTurnId := LSourceTurn.TurnId;
    LTurn.RequestId := LRequestId;
    LTurn.RequestSignature := LSignature;
    LTurn.ModelId := ARequest.TargetModelId;
    LTurn.RevisionId := ARequest.TargetRevisionId;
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

    LStoreStatus := FStore.CommitForkTurn(LTurn, LParentBranchId,
      LSourceTurn.TurnId, Trim(ARequest.Title), LCreatedBranch, LAlready,
      LExisting, LError);
    if LStoreStatus <> sssOk then
    begin
      AResponse.Committed := False;
      AResponse.ParentTurnId := LSourceTurn.TurnId;
      AResponse.ModelId := ARequest.TargetModelId;
      AResponse.RevisionId := ARequest.TargetRevisionId;
      AResponse.ErrorMessage := LError;
      if LStoreStatus = sssNotFound then
      begin
        AResponse.ErrorMessage := COpaqueAccessError;
        Exit(ssForbidden);
      end;
      Exit(MapStoreError(LStoreStatus));
    end;
    ABranch := ProjectBranch(LCreatedBranch);
    if LAlready then
    begin
      PopulateResponseFromTurn(LExisting, True, AResponse);
    end
    else
    begin
      PopulateResponseFromTurn(LTurn, False, AResponse);
    end;
    Result := ssOk;
  finally
    LTargetReader.Free;
    LSourceReader.Free;
  end;
end;

{ M17 Admin Source Collections }

function TMuseService.CreateCollection(const AAdminToken, AModelId,
  AName: String; out ACollection: TServiceCollection;
  out AError: String): TServiceStatus;
var
  LAdmin: TServiceAccount;
  LModel: TServiceModel;
  LStoreStatus: TServiceStoreStatus;
begin
  ACollection := Default(TServiceCollection);
  Result := AuthenticateAdmin(AAdminToken, LAdmin, AError);
  if Result <> ssOk then
  begin
    Exit;
  end;
  if (not IsArgoIdentifier(AModelId)) or
      (not ValidLabelText(AName, CMaximumDisplayNameLength, False)) then
  begin
    AError := 'Invalid collection model ID or name';
    Exit(ssInvalidRequest);
  end;
  LStoreStatus := FStore.FindModel(AModelId, LModel, AError);
  if LStoreStatus <> sssOk then
  begin
    Exit(MapStoreError(LStoreStatus));
  end;
  LStoreStatus := FStore.CreateCollection(AModelId, Trim(AName), ACollection,
    AError);
  Result := MapStoreError(LStoreStatus);
end;

function TMuseService.ListCollections(const AAdminToken, AModelId: String;
  out ACollections: TServiceCollections;
  out AError: String): TServiceStatus;
var
  LAdmin: TServiceAccount;
  LStoreStatus: TServiceStoreStatus;
begin
  ACollections := nil;
  Result := AuthenticateAdmin(AAdminToken, LAdmin, AError);
  if Result <> ssOk then
  begin
    Exit;
  end;
  if (AModelId <> '') and (not IsArgoIdentifier(AModelId)) then
  begin
    AError := 'Invalid model ID';
    Exit(ssInvalidRequest);
  end;
  LStoreStatus := FStore.ListCollections(AModelId, ACollections, AError);
  Result := MapStoreError(LStoreStatus);
end;

function TMuseService.GetCollection(const AAdminToken, ACollectionId: String;
  out ACollection: TServiceCollection;
  out AError: String): TServiceStatus;
var
  LAdmin: TServiceAccount;
  LColId: String;
  LStoreStatus: TServiceStoreStatus;
begin
  LColId := ACollectionId;
  ACollection := Default(TServiceCollection);
  Result := AuthenticateAdmin(AAdminToken, LAdmin, AError);
  if Result <> ssOk then
  begin
    Exit;
  end;
  if not IsArgoIdentifier(LColId) then
  begin
    AError := 'Invalid collection ID';
    Exit(ssInvalidRequest);
  end;
  LStoreStatus := FStore.FindCollection(LColId, ACollection, AError);
  Result := MapStoreError(LStoreStatus);
end;

function TMuseService.StartSourceUpload(const AAdminToken, ACollectionId,
  ADisplayName, AContributionId: String; const AExpectedBytes: Int64;
  const AReservedForEval: Boolean; out AUploadId,
  AError: String): TServiceStatus;
var
  LAdmin: TServiceAccount;
  LCol: TServiceCollection;
  LFile: TFileStream;
  LModel: TServiceModel;
  LPartPath: String;
  LStoreStatus: TServiceStoreStatus;
  LUpload: TServiceSourceUpload;
  LUploadsDir: String;
begin
  AUploadId := '';
  Result := AuthenticateAdmin(AAdminToken, LAdmin, AError);
  if Result <> ssOk then
  begin
    Exit;
  end;
  if (not IsArgoIdentifier(ACollectionId)) or
      (not ValidLabelText(ADisplayName, CMaximumDisplayNameLength, False)) or
      ((AContributionId <> '') and (not IsArgoIdentifier(AContributionId))) or
      (AExpectedBytes < 0) or (AExpectedBytes > CMaximumUploadBytes) then
  begin
    AError := 'Invalid source upload parameters';
    Exit(ssInvalidRequest);
  end;
  LStoreStatus := FStore.FindCollection(ACollectionId, LCol, AError);
  if LStoreStatus <> sssOk then
  begin
    Exit(MapStoreError(LStoreStatus));
  end;
  LStoreStatus := FStore.FindModel(LCol.ModelId, LModel, AError);
  if LStoreStatus <> sssOk then
  begin
    Exit(MapStoreError(LStoreStatus));
  end;
  LStoreStatus := FStore.CreateSourceUpload(ACollectionId, LCol.ModelId,
    Trim(ADisplayName), AContributionId, AExpectedBytes, AReservedForEval,
    LUpload, AError);
  if LStoreStatus <> sssOk then
  begin
    Exit(MapStoreError(LStoreStatus));
  end;
  LUploadsDir := ModelCollectionUploadsDir(FStore.ServiceRoot, LModel);
  if not ForceDirectories(LUploadsDir) then
  begin
    AError := 'Could not prepare source upload staging directory';
    Exit(ssUnavailable);
  end;
  LPartPath := UploadPartPath(FStore.ServiceRoot, LModel, LUpload.UploadId);
  try
    LFile := TFileStream.Create(LPartPath, fmCreate);
    LFile.Free;
  except
    on Exception do
    begin
      AError := 'Could not initialize source upload staging file';
      Exit(ssUnavailable);
    end;
  end;
  AUploadId := LUpload.UploadId;
  Result := ssOk;
end;

function TMuseService.AppendSourceChunk(const AAdminToken, ACollectionId,
  AUploadId: String; const AChunkBytes: TBytes; const ADeclaredLen: Int64;
  out AReceivedBytes: Int64; out AError: String): TServiceStatus;
var
  LAdmin: TServiceAccount;
  LFile: TFileStream;
  LModel: TServiceModel;
  LNewTotal: Int64;
  LPartPath: String;
  LStoreStatus: TServiceStoreStatus;
  LUpload: TServiceSourceUpload;
begin
  AReceivedBytes := 0;
  Result := AuthenticateAdmin(AAdminToken, LAdmin, AError);
  if Result <> ssOk then
  begin
    Exit;
  end;
  if (not IsArgoIdentifier(ACollectionId)) or
      (not IsArgoIdentifier(AUploadId)) then
  begin
    AError := 'Invalid collection or upload ID';
    Exit(ssInvalidRequest);
  end;
  if ADeclaredLen <> Length(AChunkBytes) then
  begin
    AError := 'Declared chunk byte length disagrees with payload';
    Exit(ssInvalidRequest);
  end;
  LStoreStatus := FStore.FindSourceUpload(ACollectionId, AUploadId, LUpload,
    AError);
  if LStoreStatus <> sssOk then
  begin
    Exit(MapStoreError(LStoreStatus));
  end;
  if LUpload.Finalized then
  begin
    AError := 'Upload is already finalized';
    Exit(ssConflict);
  end;
  LNewTotal := LUpload.ReceivedBytes + Int64(Length(AChunkBytes));
  if LNewTotal > LUpload.ExpectedBytes then
  begin
    AError := 'Chunk exceeds declared expected upload length';
    Exit(ssInvalidRequest);
  end;
  LStoreStatus := FStore.FindModel(LUpload.ModelId, LModel, AError);
  if LStoreStatus <> sssOk then
  begin
    Exit(MapStoreError(LStoreStatus));
  end;
  LPartPath := UploadPartPath(FStore.ServiceRoot, LModel, AUploadId);
  if not FileExists(LPartPath) then
  begin
    AError := 'Source upload staging file is missing';
    Exit(ssUnavailable);
  end;
  try
    LFile := TFileStream.Create(LPartPath, fmOpenReadWrite or fmShareExclusive);
    try
      if LFile.Size <> LUpload.ReceivedBytes then
      begin
        AError := 'Source upload staging size mismatch';
        Exit(ssDamaged);
      end;
      LFile.Seek(0, soFromEnd);
      if Length(AChunkBytes) > 0 then
      begin
        LFile.WriteBuffer(AChunkBytes[0], Length(AChunkBytes));
      end;
      if not FileFlush(LFile.Handle) then
      begin
        AError := 'Could not flush source upload chunk';
        Exit(ssUnavailable);
      end;
    finally
      LFile.Free;
    end;
  except
    on Exception do
    begin
      AError := 'Could not append source upload chunk';
      Exit(ssUnavailable);
    end;
  end;
  LStoreStatus := FStore.AdvanceSourceUpload(ACollectionId, AUploadId,
    LNewTotal, LUpload, AError);
  if LStoreStatus <> sssOk then
  begin
    Exit(MapStoreError(LStoreStatus));
  end;
  AReceivedBytes := LUpload.ReceivedBytes;
  Result := ssOk;
end;

function TMuseService.FinishSourceUpload(const AAdminToken, ACollectionId,
  AUploadId: String; out AItem: TServiceSourceItem;
  out AError: String): TServiceStatus;
var
  LAdmin: TServiceAccount;
  LBytes: TBytes;
  LColStore: TFileRevisionSourceStore;
  LContentId: String;
  LFile: TFileStream;
  LModel: TServiceModel;
  LPartPath: String;
  LRawErr: String;
  LStoreStatus: TServiceStoreStatus;
  LUpload: TServiceSourceUpload;
begin
  AItem := Default(TServiceSourceItem);
  Result := AuthenticateAdmin(AAdminToken, LAdmin, AError);
  if Result <> ssOk then
  begin
    Exit;
  end;
  if (not IsArgoIdentifier(ACollectionId)) or
      (not IsArgoIdentifier(AUploadId)) then
  begin
    AError := 'Invalid collection or upload ID';
    Exit(ssInvalidRequest);
  end;
  LStoreStatus := FStore.FindSourceUpload(ACollectionId, AUploadId, LUpload,
    AError);
  if LStoreStatus <> sssOk then
  begin
    Exit(MapStoreError(LStoreStatus));
  end;
  if LUpload.Finalized then
  begin
    AError := 'Upload is already finalized';
    Exit(ssConflict);
  end;
  if LUpload.ReceivedBytes <> LUpload.ExpectedBytes then
  begin
    AError := 'Uploaded byte length is incomplete';
    Exit(ssInvalidRequest);
  end;
  LStoreStatus := FStore.FindModel(LUpload.ModelId, LModel, AError);
  if LStoreStatus <> sssOk then
  begin
    Exit(MapStoreError(LStoreStatus));
  end;
  LPartPath := UploadPartPath(FStore.ServiceRoot, LModel, AUploadId);
  if not FileExists(LPartPath) then
  begin
    AError := 'Source upload staging file is missing';
    Exit(ssUnavailable);
  end;
  LBytes := nil;
  try
    LFile := TFileStream.Create(LPartPath, fmOpenRead or fmShareDenyWrite);
    try
      if LFile.Size <> LUpload.ExpectedBytes then
      begin
        AError := 'Source upload staging file length disagrees with expected';
        Exit(ssDamaged);
      end;
      SetLength(LBytes, Integer(LFile.Size));
      if Length(LBytes) > 0 then
      begin
        LFile.ReadBuffer(LBytes[0], Length(LBytes));
      end;
    finally
      LFile.Free;
    end;
  except
    on Exception do
    begin
      AError := 'Could not read source upload staging file';
      Exit(ssUnavailable);
    end;
  end;

  try
    LColStore := TFileRevisionSourceStore.Create(
      ModelCollectionSourcesDir(FStore.ServiceRoot, LModel));
    try
      if not LColStore.Put(LBytes, LContentId, LRawErr) then
      begin
        AError := 'Could not store uploaded source payload';
        Exit(ssUnavailable);
      end;
    finally
      LColStore.Free;
    end;
  except
    on Exception do
    begin
      AError := 'Could not open model source store';
      Exit(ssUnavailable);
    end;
  end;

  LStoreStatus := FStore.FinalizeSourceUpload(ACollectionId, AUploadId,
    LContentId, Int64(Length(LBytes)), AItem, AError);
  if LStoreStatus <> sssOk then
  begin
    Exit(MapStoreError(LStoreStatus));
  end;
  if FileExists(LPartPath) then
  begin
    SysUtils.DeleteFile(LPartPath);
  end;
  Result := ssOk;
end;

function TMuseService.RemoveCollectionSource(const AAdminToken, ACollectionId,
  AContributionId: String; out AError: String): TServiceStatus;
var
  LAdmin: TServiceAccount;
  LStoreStatus: TServiceStoreStatus;
begin
  Result := AuthenticateAdmin(AAdminToken, LAdmin, AError);
  if Result <> ssOk then
  begin
    Exit;
  end;
  if (not IsArgoIdentifier(ACollectionId)) or
      (not IsArgoIdentifier(AContributionId)) then
  begin
    AError := 'Invalid collection or contribution ID';
    Exit(ssInvalidRequest);
  end;
  LStoreStatus := FStore.RemoveCollectionSource(ACollectionId,
    AContributionId, AError);
  Result := MapStoreError(LStoreStatus);
end;

function LoadBaseRevisionSources(const AServiceRoot: String;
  const AModel: TServiceModel; const ABaseRevision: String;
  out ASources: TRevisionSources; out AExists: Boolean): Boolean;
var
  LArtifacts: TBoundTimedArgoArtifacts;
  LBuilder: TTimedLearningBuilder;
  LError: String;
  LManager: TRevisionManager;
begin
  ASources := nil;
  AExists := True;
  if ABaseRevision = '' then
  begin
    Exit(True);
  end;
  if not TArgoWriter.RevisionExists(AModel.ArgoRoot, ABaseRevision) then
  begin
    AExists := False;
    Exit(False);
  end;
  LBuilder := TTimedLearningBuilder.Create(False);
  LArtifacts := TBoundTimedArgoArtifacts.Create(AModel.ArgoRoot, nil);
  try
    LManager := TRevisionManager.Create(
      ResolveManagerServiceBase(AServiceRoot, AModel), AModel.ModelId,
      LBuilder, LArtifacts);
    try
      if not LManager.Selection(ABaseRevision, ASources, LError) then
      begin
        { Pre-existing Argo revision with no lifecycle .stage metadata. }
        ASources := nil;
      end;
      Result := True;
    finally
      LManager.Free;
    end;
  finally
    LArtifacts.Free;
    LBuilder.Free;
  end;
end;

function TMuseService.DiffCollection(const AAdminToken, ACollectionId,
  ABaseRevision: String; out ADiff: TServiceCollectionDiff;
  out AError: String): TServiceStatus;
var
  LAdmin: TServiceAccount;
  LBaseExists: Boolean;
  LBaseIdx: Integer;
  LBaseMatched: array of Boolean;
  LBaseSources: TRevisionSources;
  LCol: TServiceCollection;
  LDupOf: String;
  LEntry: TServiceCollectionDiffEntry;
  LIndex: Integer;
  LModel: TServiceModel;
  LOther: Integer;
  LSeenContent: TStringList;
  LSeenContrib: TStringList;
  LStoreStatus: TServiceStoreStatus;
begin
  ADiff := Default(TServiceCollectionDiff);
  Result := AuthenticateAdmin(AAdminToken, LAdmin, AError);
  if Result <> ssOk then
  begin
    Exit;
  end;
  if (not IsArgoIdentifier(ACollectionId)) or
      ((ABaseRevision <> '') and (not IsArgoIdentifier(ABaseRevision))) then
  begin
    AError := 'Invalid collection ID or base revision';
    Exit(ssInvalidRequest);
  end;
  LStoreStatus := FStore.FindCollection(ACollectionId, LCol, AError);
  if LStoreStatus <> sssOk then
  begin
    Exit(MapStoreError(LStoreStatus));
  end;
  LStoreStatus := FStore.FindModel(LCol.ModelId, LModel, AError);
  if LStoreStatus <> sssOk then
  begin
    Exit(MapStoreError(LStoreStatus));
  end;
  if not LoadBaseRevisionSources(FStore.ServiceRoot, LModel, ABaseRevision,
      LBaseSources, LBaseExists) then
  begin
    if not LBaseExists then
    begin
      AError := 'Base revision was not found';
      Exit(ssNotFound);
    end;
    AError := 'Could not inspect base revision sources';
    Exit(ssUnavailable);
  end;

  ADiff.CollectionId := LCol.CollectionId;
  ADiff.ModelId := LCol.ModelId;
  ADiff.BaseRevision := ABaseRevision;
  SetLength(LBaseMatched, Length(LBaseSources));

  LSeenContent := TStringList.Create;
  LSeenContrib := TStringList.Create;
  try
    for LIndex := 0 to High(LBaseSources) do
    begin
      LSeenContent.Add(LBaseSources[LIndex].ContentId);
      LSeenContrib.Add(LBaseSources[LIndex].ContributionId);
    end;

    for LIndex := 0 to High(LCol.Items) do
    begin
      LEntry := Default(TServiceCollectionDiffEntry);
      LEntry.ContributionId := LCol.Items[LIndex].ContributionId;
      LEntry.ContentId := LCol.Items[LIndex].ContentId;
      LEntry.DisplayName := LCol.Items[LIndex].DisplayName;
      LEntry.ByteLength := LCol.Items[LIndex].ByteLength;

      if LCol.Items[LIndex].ReservedForEval then
      begin
        LEntry.Kind := sdkReservedExcluded;
        Inc(ADiff.ReservedExcludedCount);
        Inc(ADiff.ReservedBytes, LEntry.ByteLength);
      end
      else
      begin
        LBaseIdx := -1;
        for LOther := 0 to High(LBaseSources) do
        begin
          if LBaseSources[LOther].ContributionId = LEntry.ContributionId then
          begin
            LBaseIdx := LOther;
            LBaseMatched[LOther] := True;
            Break;
          end;
        end;
        if LBaseIdx >= 0 then
        begin
          LEntry.ExistingContentId := LBaseSources[LBaseIdx].ContentId;
          if LBaseSources[LBaseIdx].ContentId = LEntry.ContentId then
          begin
            LEntry.Kind := sdkUnchanged;
            Inc(ADiff.UnchangedCount);
          end
          else
          begin
            LEntry.Kind := sdkReplaced;
            Inc(ADiff.ReplacedCount);
          end;
          Inc(ADiff.SelectedBytes, LEntry.ByteLength);
        end
        else
        begin
          LOther := LSeenContent.IndexOf(LEntry.ContentId);
          if LOther >= 0 then
          begin
            LDupOf := LSeenContrib[LOther];
            LEntry.Kind := sdkDuplicateContent;
            LEntry.DuplicateOfContributionId := LDupOf;
            Inc(ADiff.DuplicateCount);
          end
          else
          begin
            LEntry.Kind := sdkNew;
            Inc(ADiff.NewCount);
            Inc(ADiff.SelectedBytes, LEntry.ByteLength);
            LSeenContent.Add(LEntry.ContentId);
            LSeenContrib.Add(LEntry.ContributionId);
          end;
        end;
      end;

      SetLength(ADiff.Entries, Length(ADiff.Entries) + 1);
      ADiff.Entries[High(ADiff.Entries)] := LEntry;
    end;

    for LIndex := 0 to High(LBaseSources) do
    begin
      if not LBaseMatched[LIndex] then
      begin
        LEntry := Default(TServiceCollectionDiffEntry);
        LEntry.ContributionId := LBaseSources[LIndex].ContributionId;
        LEntry.ContentId := LBaseSources[LIndex].ContentId;
        LEntry.ExistingContentId := LBaseSources[LIndex].ContentId;
        LEntry.ByteLength := Int64(Length(LBaseSources[LIndex].Bytes));
        LEntry.Kind := sdkRemoved;
        Inc(ADiff.RemovedCount);
        SetLength(ADiff.Entries, Length(ADiff.Entries) + 1);
        ADiff.Entries[High(ADiff.Entries)] := LEntry;
      end;
    end;
  finally
    LSeenContrib.Free;
    LSeenContent.Free;
  end;
  Result := ssOk;
end;

function TMuseService.FreezeSelectionUnlocked(
  const ACollection: TServiceCollection; const AModel: TServiceModel;
  const ABaseRevision: String; out ASelection: TServiceSelection;
  out AError: String): TServiceStatus;
var
  LBytes: TBytes;
  LColStore: TFileRevisionSourceStore;
  LDupCount: Integer;
  LExcludedCount: Integer;
  LIndex: Integer;
  LItems: TServiceSourceItems;
  LRawErr: String;
  LSeenContent: TStringList;
  LStoreStatus: TServiceStoreStatus;
  LTotalBytes: Int64;
begin
  ASelection := Default(TServiceSelection);
  if (ABaseRevision <> '') and
      (not TArgoWriter.RevisionExists(AModel.ArgoRoot, ABaseRevision)) then
  begin
    AError := 'Base revision was not found';
    Exit(ssNotFound);
  end;

  LItems := nil;
  LExcludedCount := 0;
  LDupCount := 0;
  LTotalBytes := 0;
  LSeenContent := TStringList.Create;
  try
    LSeenContent.Sorted := True;
    LSeenContent.Duplicates := dupIgnore;
    LColStore := TFileRevisionSourceStore.Create(
      ModelCollectionSourcesDir(FStore.ServiceRoot, AModel));
    try
      for LIndex := 0 to High(ACollection.Items) do
      begin
        if ACollection.Items[LIndex].ReservedForEval then
        begin
          Inc(LExcludedCount);
          Continue;
        end;
        if LSeenContent.IndexOf(ACollection.Items[LIndex].ContentId) >= 0 then
        begin
          Inc(LDupCount);
          Continue;
        end;
        if not LColStore.Read(ACollection.Items[LIndex].ContentId, LBytes,
            LRawErr) then
        begin
          AError := 'Collection source payload is missing or damaged';
          Exit(ssDamaged);
        end;
        if Int64(Length(LBytes)) <> ACollection.Items[LIndex].ByteLength then
        begin
          AError := 'Collection source byte length failed verification';
          Exit(ssDamaged);
        end;
        LSeenContent.Add(ACollection.Items[LIndex].ContentId);
        SetLength(LItems, Length(LItems) + 1);
        LItems[High(LItems)] := ACollection.Items[LIndex];
        Inc(LTotalBytes, ACollection.Items[LIndex].ByteLength);
      end;
    finally
      LColStore.Free;
    end;
  finally
    LSeenContent.Free;
  end;

  LStoreStatus := FStore.CreateSelection(ACollection.CollectionId,
    ACollection.ModelId, ABaseRevision, LItems, LExcludedCount, LDupCount,
    LTotalBytes, ASelection, AError);
  Result := MapStoreError(LStoreStatus);
end;

function TMuseService.FreezeSelection(const AAdminToken, ACollectionId,
  ABaseRevision: String; out ASelection: TServiceSelection;
  out AError: String): TServiceStatus;
var
  LAdmin: TServiceAccount;
  LCol: TServiceCollection;
  LModel: TServiceModel;
  LStoreStatus: TServiceStoreStatus;
begin
  ASelection := Default(TServiceSelection);
  Result := AuthenticateAdmin(AAdminToken, LAdmin, AError);
  if Result <> ssOk then
  begin
    Exit;
  end;
  if (not IsArgoIdentifier(ACollectionId)) or
      ((ABaseRevision <> '') and (not IsArgoIdentifier(ABaseRevision))) then
  begin
    AError := 'Invalid collection ID or base revision';
    Exit(ssInvalidRequest);
  end;
  LStoreStatus := FStore.FindCollection(ACollectionId, LCol, AError);
  if LStoreStatus <> sssOk then
  begin
    Exit(MapStoreError(LStoreStatus));
  end;
  LStoreStatus := FStore.FindModel(LCol.ModelId, LModel, AError);
  if LStoreStatus <> sssOk then
  begin
    Exit(MapStoreError(LStoreStatus));
  end;
  Result := FreezeSelectionUnlocked(LCol, LModel, ABaseRevision, ASelection,
    AError);
end;

function TMuseService.GetSelection(const AAdminToken, ASelectionId: String;
  out ASelection: TServiceSelection; out AError: String): TServiceStatus;
var
  LAdmin: TServiceAccount;
  LSelId: String;
  LStoreStatus: TServiceStoreStatus;
begin
  LSelId := ASelectionId;
  ASelection := Default(TServiceSelection);
  Result := AuthenticateAdmin(AAdminToken, LAdmin, AError);
  if Result <> ssOk then
  begin
    Exit;
  end;
  if not IsArgoIdentifier(LSelId) then
  begin
    AError := 'Invalid selection ID';
    Exit(ssInvalidRequest);
  end;
  LStoreStatus := FStore.FindSelection(LSelId, ASelection, AError);
  Result := MapStoreError(LStoreStatus);
end;

function TMuseService.ListSelections(const AAdminToken, AModelId: String;
  out ASelections: TServiceSelections; out AError: String): TServiceStatus;
var
  LAdmin: TServiceAccount;
  LStoreStatus: TServiceStoreStatus;
begin
  ASelections := nil;
  Result := AuthenticateAdmin(AAdminToken, LAdmin, AError);
  if Result <> ssOk then
  begin
    Exit;
  end;
  if (AModelId <> '') and (not IsArgoIdentifier(AModelId)) then
  begin
    AError := 'Invalid model ID';
    Exit(ssInvalidRequest);
  end;
  LStoreStatus := FStore.ListSelections(AModelId, ASelections, AError);
  Result := MapStoreError(LStoreStatus);
end;

{ M18 Admin Durable Learning Jobs }

function TMuseService.StartLearningJob(const AAdminToken: String;
  const ARequest: TServiceJobRequest; out AJob: TServiceLearningJob;
  out AError: String): TServiceStatus;
var
  LAdmin: TServiceAccount;
  LAlready: Boolean;
  LCol: TServiceCollection;
  LExisting: TServiceLearningJob;
  LModel: TServiceModel;
  LSelection: TServiceSelection;
  LEffectiveBaseRevision: String;
  LSignature: String;
  LStoreStatus: TServiceStoreStatus;
  LWorker: TServiceLearningWorker;
begin
  AJob := Default(TServiceLearningJob);
  Result := AuthenticateAdmin(AAdminToken, LAdmin, AError);
  if Result <> ssOk then
  begin
    Exit;
  end;
  if (not IsArgoIdentifier(ARequest.ModelId)) or
      (not IsArgoIdentifier(ARequest.TargetRevision)) or
      ((ARequest.BaseRevision <> '') and
      (not IsArgoIdentifier(ARequest.BaseRevision))) or
      ((ARequest.RequestId <> '') and
      (not IsArgoIdentifier(ARequest.RequestId))) then
  begin
    AError := 'Invalid learning job request parameters';
    Exit(ssInvalidRequest);
  end;
  if (ARequest.SelectionId = '') and (ARequest.CollectionId = '') then
  begin
    AError := 'Learning job requires a frozen selection or collection ID';
    Exit(ssInvalidRequest);
  end;
  if (ARequest.SelectionId <> '') and
      (not IsArgoIdentifier(ARequest.SelectionId)) then
  begin
    AError := 'Invalid selection ID';
    Exit(ssInvalidRequest);
  end;
  if (ARequest.CollectionId <> '') and
      (not IsArgoIdentifier(ARequest.CollectionId)) then
  begin
    AError := 'Invalid collection ID';
    Exit(ssInvalidRequest);
  end;

  LStoreStatus := FStore.FindModel(ARequest.ModelId, LModel, AError);
  if LStoreStatus <> sssOk then
  begin
    Exit(MapStoreError(LStoreStatus));
  end;

  LSignature := JobRequestSignature(ARequest.ModelId, ARequest.SelectionId,
    ARequest.CollectionId, ARequest.BaseRevision, ARequest.TargetRevision,
    ARequest.Mode, ARequest.EnableClouds);

  { Check idempotent RequestId BEFORE freezing any new selection. }
  if ARequest.RequestId <> '' then
  begin
    LStoreStatus := FStore.FindLearningJobByRequestId(ARequest.RequestId,
      LSignature, LExisting, AError);
    if LStoreStatus = sssOk then
    begin
      AJob := LExisting;
      Exit(ssOk);
    end;
    if LStoreStatus <> sssNotFound then
    begin
      Exit(MapStoreError(LStoreStatus));
    end;
  end;

  { Resolve frozen selection or freeze an immutable snapshot now. }
  if ARequest.SelectionId <> '' then
  begin
    LStoreStatus := FStore.FindSelection(ARequest.SelectionId, LSelection,
      AError);
    if LStoreStatus <> sssOk then
    begin
      Exit(MapStoreError(LStoreStatus));
    end;
    if LSelection.ModelId <> ARequest.ModelId then
    begin
      AError := 'Selection does not belong to requested model';
      Exit(ssIncompatible);
    end;
  end
  else
  begin
    LStoreStatus := FStore.FindCollection(ARequest.CollectionId, LCol, AError);
    if LStoreStatus <> sssOk then
    begin
      Exit(MapStoreError(LStoreStatus));
    end;
    if LCol.ModelId <> ARequest.ModelId then
    begin
      AError := 'Collection does not belong to requested model';
      Exit(ssIncompatible);
    end;
    Result := FreezeSelectionUnlocked(LCol, LModel, ARequest.BaseRevision,
      LSelection, AError);
    if Result <> ssOk then
    begin
      Exit;
    end;
  end;

  if ARequest.BaseRevision <> '' then
  begin
    LEffectiveBaseRevision := ARequest.BaseRevision;
  end
  else
  begin
    LEffectiveBaseRevision := LSelection.BaseRevision;
  end;
  if (LEffectiveBaseRevision <> '') and
      (not TArgoWriter.RevisionExists(LModel.ArgoRoot,
      LEffectiveBaseRevision)) then
  begin
    AError := 'Base revision was not found';
    Exit(ssNotFound);
  end;

  AJob := Default(TServiceLearningJob);
  AJob.RequestId := ARequest.RequestId;
  AJob.RequestSignature := LSignature;
  AJob.RequesterUserId := LAdmin.Id;
  AJob.RequesterUsername := LAdmin.Username;
  AJob.ModelId := ARequest.ModelId;
  AJob.SelectionId := LSelection.SelectionId;
  AJob.BaseRevision := LEffectiveBaseRevision;
  AJob.TargetRevision := ARequest.TargetRevision;
  AJob.Mode := ARequest.Mode;
  AJob.EnableClouds := ARequest.EnableClouds;
  AJob.Status := sjQueued;
  AJob.Phase := 'queued';
  AJob.ProgressDone := 0;
  AJob.ProgressTotal := Length(LSelection.Items);

  LStoreStatus := FStore.CreateLearningJob(AJob, LAlready, LExisting, AError);
  if LStoreStatus <> sssOk then
  begin
    Exit(MapStoreError(LStoreStatus));
  end;
  if LAlready then
  begin
    AJob := LExisting;
    Exit(ssOk);
  end;

  PruneFinishedWorkers;
  LWorker := TServiceLearningWorker.Create(FStore.ServiceRoot, LModel,
    LSelection, AJob, ARequest.CancelBeforeBuild, ARequest.CancelBeforeWrite);
  FWorkersLock.Acquire;
  try
    SetLength(FWorkers, Length(FWorkers) + 1);
    FWorkers[High(FWorkers)] := LWorker;
  finally
    FWorkersLock.Release;
  end;
  LWorker.Start;
  Result := ssOk;
end;

function TMuseService.ListLearningJobs(const AAdminToken, AModelId: String;
  out AJobs: TServiceLearningJobs; out AError: String): TServiceStatus;
var
  LAdmin: TServiceAccount;
  LStoreStatus: TServiceStoreStatus;
begin
  AJobs := nil;
  Result := AuthenticateAdmin(AAdminToken, LAdmin, AError);
  if Result <> ssOk then
  begin
    Exit;
  end;
  if (AModelId <> '') and (not IsArgoIdentifier(AModelId)) then
  begin
    AError := 'Invalid model ID';
    Exit(ssInvalidRequest);
  end;
  PruneFinishedWorkers;
  LStoreStatus := FStore.ListLearningJobs(AModelId, AJobs, AError);
  Result := MapStoreError(LStoreStatus);
end;

function TMuseService.GetLearningJob(const AAdminToken, AJobId: String;
  out AJob: TServiceLearningJob; out AError: String): TServiceStatus;
var
  LAdmin: TServiceAccount;
  LJobId: String;
  LStoreStatus: TServiceStoreStatus;
begin
  LJobId := AJobId;
  AJob := Default(TServiceLearningJob);
  Result := AuthenticateAdmin(AAdminToken, LAdmin, AError);
  if Result <> ssOk then
  begin
    Exit;
  end;
  if not IsArgoIdentifier(LJobId) then
  begin
    AError := 'Invalid job ID';
    Exit(ssInvalidRequest);
  end;
  PruneFinishedWorkers;
  LStoreStatus := FStore.FindLearningJob(LJobId, AJob, AError);
  Result := MapStoreError(LStoreStatus);
end;

function TMuseService.CancelLearningJob(const AAdminToken, AJobId: String;
  out AJob: TServiceLearningJob; out AError: String): TServiceStatus;
var
  LActive: Boolean;
  LAdmin: TServiceAccount;
  LIndex: Integer;
  LJobId: String;
  LStoreStatus: TServiceStoreStatus;
  LWorker: TServiceLearningWorker;
begin
  LJobId := AJobId;
  AJob := Default(TServiceLearningJob);
  Result := AuthenticateAdmin(AAdminToken, LAdmin, AError);
  if Result <> ssOk then
  begin
    Exit;
  end;
  if not IsArgoIdentifier(LJobId) then
  begin
    AError := 'Invalid job ID';
    Exit(ssInvalidRequest);
  end;
  LActive := False;
  FWorkersLock.Acquire;
  try
    for LIndex := 0 to High(FWorkers) do
    begin
      LWorker := TServiceLearningWorker(FWorkers[LIndex]);
      if (LWorker.JobId = LJobId) and (not LWorker.Finished) then
      begin
        LWorker.RequestCancel;
        LActive := True;
        Break;
      end;
    end;
  finally
    FWorkersLock.Release;
  end;
  LStoreStatus := FStore.RequestCancelLearningJob(LJobId, LActive, AJob,
    AError);
  Result := MapStoreError(LStoreStatus);
end;

function ResolveThemisItem(const AStore: TMuseServiceStore;
  const AServiceRoot, AModelId, ACollectionId, AContributionId: String;
  out AItem: TServiceSourceItem; out ABytes: TBytes;
  out AError: String): TServiceStatus;
var
  LCollection: TServiceCollection;
  LFileStore: TFileRevisionSourceStore;
  LIndex: Integer;
  LModel: TServiceModel;
  LStatus: TServiceStoreStatus;
begin
  AItem := Default(TServiceSourceItem);
  ABytes := nil;
  LStatus := AStore.FindModel(AModelId, LModel, AError);
  if LStatus <> sssOk then
  begin
    Exit(MapStoreError(LStatus));
  end;
  LStatus := AStore.FindCollection(ACollectionId, LCollection, AError);
  if LStatus <> sssOk then
  begin
    Exit(MapStoreError(LStatus));
  end;
  if LCollection.ModelId <> AModelId then
  begin
    AError := 'Collection does not belong to requested model';
    Exit(ssIncompatible);
  end;
  for LIndex := 0 to High(LCollection.Items) do
  begin
    if LCollection.Items[LIndex].ContributionId = AContributionId then
    begin
      AItem := LCollection.Items[LIndex];
      Break;
    end;
  end;
  if AItem.ContributionId = '' then
  begin
    AError := 'Collection source item was not found';
    Exit(ssNotFound);
  end;
  if AItem.ReservedForEval then
  begin
    AError := 'Evaluation-reserved source cannot train Themis';
    Exit(ssInvalidRequest);
  end;
  LFileStore := TFileRevisionSourceStore.Create(
    ModelCollectionSourcesDir(AServiceRoot, LModel));
  try
    if not LFileStore.Read(AItem.ContentId, ABytes, AError) or
        (Int64(Length(ABytes)) <> AItem.ByteLength) then
    begin
      AError := 'Collection source payload is missing or damaged';
      Exit(ssDamaged);
    end;
  finally
    LFileStore.Free;
  end;
  Result := ssOk;
end;

function TMuseService.StartThemisPretrain(const AAdminToken, ARequestId,
  AModelId, ACollectionId, AContributionId: String; const ABytes: Int64;
  const APairs: Integer; const AExamples: Boolean;
  out AJob: TServiceThemisJob;
  out AError: String): TServiceStatus;
var
  LAdmin: TServiceAccount;
  LConflict: String;
  LData: TBytes;
  LItem: TServiceSourceItem;
begin
  AJob := Default(TServiceThemisJob);
  Result := AuthenticateAdmin(AAdminToken, LAdmin, AError);
  if Result <> ssOk then
  begin
    Exit;
  end;
  if not IsArgoIdentifier(ARequestId) or not IsArgoIdentifier(AModelId) or
      not IsArgoIdentifier(ACollectionId) or
      not IsArgoIdentifier(AContributionId) or (ABytes < 8192) or
      (ABytes > 64 * 1024 * 1024) or (APairs < 1) or
      (APairs > 1000000) or (APairs > ABytes div 8) then
  begin
    AError := 'Invalid Themis pretraining request';
    Exit(ssInvalidRequest);
  end;
  Result := ResolveThemisItem(FStore, FStore.ServiceRoot, AModelId,
    ACollectionId, AContributionId, LItem, LData, AError);
  if Result <> ssOk then
  begin
    Exit;
  end;
  if ABytes > Length(LData) then
  begin
    AError := 'Requested bytes exceed selected collection item';
    Exit(ssInvalidRequest);
  end;
  if not FThemis.StartPretrain(ARequestId, AModelId, ACollectionId,
      AContributionId, LItem.ContentId, LData, ABytes, APairs, AExamples,
      AJob, LConflict, AError) then
  begin
    if LConflict <> '' then
    begin
      AError := LConflict;
      Exit(ssConflict);
    end;
    Exit(ssInternalError);
  end;
  Result := ssOk;
end;

function TMuseService.StartThemisLearn(const AAdminToken, ARequestId,
  AModelId, ACollectionId, AContributionId, AProfileId: String;
  const ABytes: Int64; const ABits: Integer; out AJob: TServiceThemisJob;
  out AError: String): TServiceStatus;
var
  LAdmin: TServiceAccount;
  LConflict: String;
  LData: TBytes;
  LItem: TServiceSourceItem;
begin
  AJob := Default(TServiceThemisJob);
  Result := AuthenticateAdmin(AAdminToken, LAdmin, AError);
  if Result <> ssOk then
  begin
    Exit;
  end;
  if not IsArgoIdentifier(ARequestId) or not IsArgoIdentifier(AModelId) or
      not IsArgoIdentifier(ACollectionId) or
      not IsArgoIdentifier(AContributionId) or
      not IsArgoIdentifier(AProfileId) or (ABytes < 8192) or
      (ABits < 12) or (ABits > 21) then
  begin
    AError := 'Invalid Themis phase-two request';
    Exit(ssInvalidRequest);
  end;
  Result := ResolveThemisItem(FStore, FStore.ServiceRoot, AModelId,
    ACollectionId, AContributionId, LItem, LData, AError);
  if Result <> ssOk then
  begin
    Exit;
  end;
  if ABytes > Length(LData) then
  begin
    AError := 'Requested bytes exceed selected collection item';
    Exit(ssInvalidRequest);
  end;
  if not FThemis.StartLearn(ARequestId, AModelId, ACollectionId,
      AContributionId, LItem.ContentId, AProfileId, LData, ABytes, ABits,
      AJob, LConflict, AError) then
  begin
    if LConflict <> '' then
    begin
      AError := LConflict;
      Exit(ssConflict);
    end;
    if Pos('not found', LowerCase(AError)) > 0 then
    begin
      Exit(ssNotFound);
    end;
    Exit(ssInternalError);
  end;
  Result := ssOk;
end;

function TMuseService.GetThemisJob(const AAdminToken, AJobId: String;
  out AJob: TServiceThemisJob; out AError: String): TServiceStatus;
var
  LAdmin: TServiceAccount;
begin
  AJob := Default(TServiceThemisJob);
  Result := AuthenticateAdmin(AAdminToken, LAdmin, AError);
  if Result <> ssOk then Exit;
  if not IsArgoIdentifier(AJobId) then
  begin
    AError := 'Invalid Themis job ID';
    Exit(ssInvalidRequest);
  end;
  if not FThemis.GetJob(AJobId, AJob) then
  begin
    AError := 'Themis job was not found';
    Exit(ssNotFound);
  end;
  Result := ssOk;
end;

function TMuseService.GetThemisProfile(const AAdminToken, AProfileId: String;
  out AProfile: TServiceThemisProfile; out AError: String): TServiceStatus;
var
  LAdmin: TServiceAccount;
begin
  AProfile := Default(TServiceThemisProfile);
  Result := AuthenticateAdmin(AAdminToken, LAdmin, AError);
  if Result <> ssOk then Exit;
  if not IsArgoIdentifier(AProfileId) then
  begin
    AError := 'Invalid Themis profile ID';
    Exit(ssInvalidRequest);
  end;
  if not FThemis.GetProfile(AProfileId, AProfile, AError) then
  begin
    Exit(ssNotFound);
  end;
  Result := ssOk;
end;

{ M19 Admin Release Controls }

function TMuseService.ListModelRevisions(const AAdminToken, AModelId: String;
  out ADefaultRevision: String; out ARevisions: TServiceModelRevisionInfos;
  out AError: String): TServiceStatus;
var
  LAdmin: TServiceAccount;
  LArtifacts: TBoundTimedArgoArtifacts;
  LBuilder: TTimedLearningBuilder;
  LIndex: Integer;
  LInfo: TServiceModelRevisionInfo;
  LManager: TRevisionManager;
  LModel: TServiceModel;
  LOther: Integer;
  LPinErr: String;
  LPins: TArgoPinInfos;
  LReader: TArgoStore;
  LRevErr: String;
  LRevIds: TArgoRevisionIDs;
  LStageInfos: TRevisionInfos;
  LStageRetained: Boolean;
  LStoreStatus: TServiceStoreStatus;
  LUsages: TServiceRevisionUsages;
  LValStatus: TReadStatus;
begin
  ADefaultRevision := '';
  ARevisions := nil;
  Result := AuthenticateAdmin(AAdminToken, LAdmin, AError);
  if Result <> ssOk then
  begin
    Exit;
  end;
  if not IsArgoIdentifier(AModelId) then
  begin
    AError := 'Invalid model ID';
    Exit(ssInvalidRequest);
  end;
  LStoreStatus := FStore.FindModel(AModelId, LModel, AError);
  if LStoreStatus <> sssOk then
  begin
    Exit(MapStoreError(LStoreStatus));
  end;
  ADefaultRevision := EffectiveModelDefault(LModel);

  LStoreStatus := FStore.CollectModelRevisionUsages(AModelId, LUsages, AError);
  if LStoreStatus <> sssOk then
  begin
    Exit(MapStoreError(LStoreStatus));
  end;

  LPins := nil;
  TArgoWriter.ListPinRecords(LModel.ArgoRoot, LPins, LPinErr);

  LStageInfos := nil;
  LBuilder := TTimedLearningBuilder.Create(False);
  LArtifacts := TBoundTimedArgoArtifacts.Create(LModel.ArgoRoot, nil);
  try
    try
      LManager := TRevisionManager.Create(
        ResolveManagerServiceBase(FStore.ServiceRoot, LModel), LModel.ModelId,
        LBuilder, LArtifacts);
      try
        LManager.ListRevisions(LStageInfos, LRevErr);
      finally
        LManager.Free;
      end;
    except
      on Exception do
      begin
        LStageInfos := nil;
      end;
    end;
  finally
    LArtifacts.Free;
    LBuilder.Free;
  end;

  LRevIds := nil;
  if not TArgoWriter.ListRevisions(LModel.ArgoRoot, LRevIds, LRevErr) then
  begin
    LRevIds := nil;
  end;

  SetLength(ARevisions, Length(LRevIds));
  for LIndex := 0 to High(LRevIds) do
  begin
    LInfo := Default(TServiceModelRevisionInfo);
    LInfo.RevisionId := LRevIds[LIndex];
    LInfo.IsDefault := LInfo.RevisionId = ADefaultRevision;
    LStageRetained := False;
    for LOther := 0 to High(LStageInfos) do
    begin
      if LStageInfos[LOther].RevisionId = LInfo.RevisionId then
      begin
        LInfo.BaseRevisionId := LStageInfos[LOther].BaseRevisionId;
        LStageRetained := LStageInfos[LOther].Retained;
        Break;
      end;
    end;
    for LOther := 0 to High(LUsages) do
    begin
      if LUsages[LOther].RevisionId = LInfo.RevisionId then
      begin
        LInfo.PinnedByLiveChats := LUsages[LOther].LiveChatCount;
        LInfo.PinnedByArchivedChats := LUsages[LOther].ArchivedChatCount;
        LInfo.PinnedByJobs := LUsages[LOther].ActiveJobCount;
        Break;
      end;
    end;
    for LOther := 0 to High(LPins) do
    begin
      if LPins[LOther].RevisionID = LInfo.RevisionId then
      begin
        Inc(LInfo.ActiveArgoPins);
      end;
    end;

    LReader := TArgoStore.Create(LModel.ArgoRoot, LInfo.RevisionId, 1);
    try
      if LReader.OpenStatus <> rsReady then
      begin
        LInfo.Validated := False;
        LInfo.ValidationError := SafeReadStatusError(LReader.OpenStatus);
      end
      else if LReader.ModelId <> AModelId then
      begin
        LInfo.Validated := False;
        LInfo.ValidationError :=
          'Argo manifest identity does not match requested model';
      end
      else
      begin
        LInfo.FormatVersion := LReader.FormatVersion;
        LInfo.IslandCount := LReader.IslandCount;
        LInfo.LinkCount := LReader.LinkCount;
        LInfo.CloudCount := LReader.CloudCount;
        LInfo.CloudLinkCount := LReader.CloudLinkCount;
        LValStatus := LReader.FullValidation(LRevErr);
        LInfo.Validated := LValStatus = rsReady;
        if not LInfo.Validated then
        begin
          LInfo.ValidationError := SafeReadStatusError(LValStatus);
        end;
      end;
    finally
      LReader.Free;
    end;

    if LInfo.IsDefault then
    begin
      LInfo.Status := srsPublished;
    end
    else if (LInfo.PinnedByLiveChats > 0) or
        (LInfo.PinnedByArchivedChats > 0) or (LInfo.PinnedByJobs > 0) or
        (LInfo.ActiveArgoPins > 0) or LStageRetained then
    begin
      LInfo.Status := srsRetained;
    end
    else
    begin
      LInfo.Status := srsCandidate;
    end;
    ARevisions[LIndex] := LInfo;
  end;
  Result := ssOk;
end;

function TMuseService.SwitchModelDefault(const AAdminToken, AModelId,
  AExpectedDefault, ATargetRevision, AAction, AReason: String;
  out ACurrentDefault: String; out AAuditEntry: TServiceReleaseAuditEntry;
  out AError: String): TServiceStatus;
var
  LAdmin: TServiceAccount;
  LAllModels: TServiceModels;
  LArtifacts: TBoundTimedArgoArtifacts;
  LBuilder: TTimedLearningBuilder;
  LDefaultPath: String;
  LFallbackDefault: String;
  LIndex: Integer;
  LListErr: String;
  LManager: TRevisionManager;
  LModel: TServiceModel;
  LPubReceipt: TPublicationReceipt;
  LReader: TArgoStore;
  LSharedManagerRoot: Boolean;
  LStoreStatus: TServiceStoreStatus;
  LValErr: String;
  LValStatus: TReadStatus;
begin
  ACurrentDefault := '';
  AAuditEntry := Default(TServiceReleaseAuditEntry);
  Result := AuthenticateAdmin(AAdminToken, LAdmin, AError);
  if Result <> ssOk then
  begin
    Exit;
  end;
  if (not IsArgoIdentifier(AModelId)) or
      (not IsArgoIdentifier(ATargetRevision)) or
      ((AExpectedDefault <> '') and
      (not IsArgoIdentifier(AExpectedDefault))) or
      (not ValidLabelText(AReason, CMaximumReasonLength, True)) then
  begin
    AError := 'Invalid release switch parameters';
    Exit(ssInvalidRequest);
  end;
  LStoreStatus := FStore.FindModel(AModelId, LModel, AError);
  if LStoreStatus <> sssOk then
  begin
    Exit(MapStoreError(LStoreStatus));
  end;

  { Validate candidate fully BEFORE attempting guarded default switch. }
  LReader := TArgoStore.Create(LModel.ArgoRoot, ATargetRevision, 1);
  try
    if LReader.OpenStatus <> rsReady then
    begin
      AError := SafeReadStatusError(LReader.OpenStatus);
      Exit(MapReadStatus(LReader.OpenStatus));
    end;
    if LReader.ModelId <> AModelId then
    begin
      AError := 'Argo manifest identity does not match requested model';
      Exit(ssIncompatible);
    end;
    LValStatus := LReader.FullValidation(LValErr);
    if LValStatus <> rsReady then
    begin
      AError := SafeReadStatusError(LValStatus);
      Exit(MapReadStatus(LValStatus));
    end;
  finally
    LReader.Free;
  end;

  LFallbackDefault := ReadOptionalDefaultRevision(LModel.ManagerRoot,
    LModel.ModelId);
  LStoreStatus := FStore.CompareAndSwapModelDefault(AModelId,
    AExpectedDefault, ATargetRevision, LFallbackDefault, LAdmin.Username,
    AAction, Trim(AReason), ACurrentDefault, AAuditEntry, AError);
  if LStoreStatus <> sssOk then
  begin
    Exit(MapStoreError(LStoreStatus));
  end;

  { Mirror default update to TRevisionManager / lifecycle default file. }
  LBuilder := TTimedLearningBuilder.Create(False);
  LArtifacts := TBoundTimedArgoArtifacts.Create(LModel.ArgoRoot, nil);
  try
    try
      LManager := TRevisionManager.Create(
        ResolveManagerServiceBase(FStore.ServiceRoot, LModel), LModel.ModelId,
        LBuilder, LArtifacts);
      try
        if AAction = 'rollback' then
        begin
          if not LManager.Rollback(ATargetRevision, LManager.DefaultRevision,
              LPubReceipt, LAdmin.Username) then
          begin
            WriteDefaultRevisionAtomic(NativePath(IncludeTrailingPathDelimiter(
              LManager.ModelRoot) + 'lifecycle' + DirectorySeparator +
              'default'), ATargetRevision);
          end;
        end
        else
        begin
          if not LManager.Publish(ATargetRevision, LManager.DefaultRevision,
              LPubReceipt, LAdmin.Username) then
          begin
            WriteDefaultRevisionAtomic(NativePath(IncludeTrailingPathDelimiter(
              LManager.ModelRoot) + 'lifecycle' + DirectorySeparator +
              'default'), ATargetRevision);
          end;
        end;
      finally
        LManager.Free;
      end;
    except
      on Exception do
      begin
      end;
    end;
  finally
    LArtifacts.Free;
    LBuilder.Free;
  end;

  if Trim(LModel.ManagerRoot) <> '' then
  begin
    LSharedManagerRoot := False;
    if FStore.ListModels(LAllModels, LListErr) = sssOk then
    begin
      for LIndex := 0 to High(LAllModels) do
      begin
        if (LAllModels[LIndex].ModelId <> LModel.ModelId) and
            SameText(ExcludeTrailingPathDelimiter(LAllModels[LIndex].ManagerRoot),
            ExcludeTrailingPathDelimiter(LModel.ManagerRoot)) then
        begin
          LSharedManagerRoot := True;
          Break;
        end;
      end;
    end;
    LDefaultPath := NativePath(IncludeTrailingPathDelimiter(LModel.ManagerRoot)
      + 'lifecycle' + DirectorySeparator + 'default');
    if (not LSharedManagerRoot) and FileExists(LDefaultPath) then
    begin
      WriteDefaultRevisionAtomic(LDefaultPath, ATargetRevision);
    end;
  end;
  Result := ssOk;
end;

function TMuseService.PublishRevision(const AAdminToken, AModelId,
  AExpectedDefault, ATargetRevision, AReason: String;
  out ACurrentDefault: String; out AAuditEntry: TServiceReleaseAuditEntry;
  out AError: String): TServiceStatus;
begin
  Result := SwitchModelDefault(AAdminToken, AModelId, AExpectedDefault,
    ATargetRevision, 'publish', AReason, ACurrentDefault, AAuditEntry, AError);
end;

function TMuseService.RollbackRevision(const AAdminToken, AModelId,
  AExpectedDefault, ATargetRevision, AReason: String;
  out ACurrentDefault: String; out AAuditEntry: TServiceReleaseAuditEntry;
  out AError: String): TServiceStatus;
begin
  Result := SwitchModelDefault(AAdminToken, AModelId, AExpectedDefault,
    ATargetRevision, 'rollback', AReason, ACurrentDefault, AAuditEntry, AError);
end;

function TMuseService.CollectModelArtifacts(const AAdminToken,
  AModelId: String; out ARemovedObjects: Integer;
  out AProtectedRevisions: TArgoRevisionIDs;
  out AError: String): TServiceStatus;
var
  LAdmin: TServiceAccount;
  LArtifacts: TBoundTimedArgoArtifacts;
  LAudit: TServiceReleaseAuditEntry;
  LBuilder: TTimedLearningBuilder;
  LDefault: String;
  LError: String;
  LIndex: Integer;
  LManager: TRevisionManager;
  LModel: TServiceModel;
  LPinned: TArgoRevisionIDs;
  LProtSet: TStringList;
  LReceipt: TCollectionReceipt;
  LRetained: TRetentionInfos;
  LStageInfos: TRevisionInfos;
  LStoreStatus: TServiceStoreStatus;
  LUsages: TServiceRevisionUsages;
begin
  ARemovedObjects := 0;
  AProtectedRevisions := nil;
  Result := AuthenticateAdmin(AAdminToken, LAdmin, AError);
  if Result <> ssOk then
  begin
    Exit;
  end;
  if not IsArgoIdentifier(AModelId) then
  begin
    AError := 'Invalid model ID';
    Exit(ssInvalidRequest);
  end;
  LStoreStatus := FStore.FindModel(AModelId, LModel, AError);
  if LStoreStatus <> sssOk then
  begin
    Exit(MapStoreError(LStoreStatus));
  end;
  LStoreStatus := FStore.CollectModelRevisionUsages(AModelId, LUsages, AError);
  if LStoreStatus <> sssOk then
  begin
    Exit(MapStoreError(LStoreStatus));
  end;

  LProtSet := TStringList.Create;
  try
    LProtSet.Sorted := True;
    LProtSet.Duplicates := dupIgnore;
    LDefault := EffectiveModelDefault(LModel);
    if LDefault <> '' then
    begin
      LProtSet.Add(LDefault);
    end;
    for LIndex := 0 to High(LUsages) do
    begin
      if (LUsages[LIndex].LiveChatCount > 0) or
          (LUsages[LIndex].ArchivedChatCount > 0) or
          (LUsages[LIndex].ActiveJobCount > 0) then
      begin
        LProtSet.Add(LUsages[LIndex].RevisionId);
      end;
    end;
    LPinned := nil;
    if TArgoWriter.ListPinnedRevisions(LModel.ArgoRoot, LPinned, LError) then
    begin
      for LIndex := 0 to High(LPinned) do
      begin
        if LPinned[LIndex] <> '' then
        begin
          LProtSet.Add(LPinned[LIndex]);
        end;
      end;
    end;
    SetLength(AProtectedRevisions, LProtSet.Count);
    for LIndex := 0 to LProtSet.Count - 1 do
    begin
      AProtectedRevisions[LIndex] := LProtSet[LIndex];
    end;
  finally
    LProtSet.Free;
  end;

  LBuilder := TTimedLearningBuilder.Create(False);
  LArtifacts := TBoundTimedArgoArtifacts.Create(LModel.ArgoRoot,
    AProtectedRevisions, True);
  try
    try
      LManager := TRevisionManager.Create(
        ResolveManagerServiceBase(FStore.ServiceRoot, LModel), LModel.ModelId,
        LBuilder, LArtifacts);
      try
        if LManager.ListRevisions(LStageInfos, LError) then
        begin
          for LIndex := 0 to High(AProtectedRevisions) do
          begin
            LManager.Retain(AProtectedRevisions[LIndex], rkSavedChat,
              'service_pin', LError);
          end;
          if LManager.ListRetentions(LRetained, LError) then
          begin
            for LIndex := 0 to High(LRetained) do
            begin
              if (LRetained[LIndex].OwnerId = 'service_pin') and
                  (LRetained[LIndex].Kind = rkSavedChat) then
              begin
                if not IsProtectedRevision(AProtectedRevisions,
                    LRetained[LIndex].RevisionId) then
                begin
                  LManager.Release(LRetained[LIndex].RevisionId, rkSavedChat,
                    'service_pin', LError);
                end;
              end;
            end;
          end;
        end;
        if not LManager.Collect(LReceipt, LError, LAdmin.Username) then
        begin
          AError := 'Could not collect unreferenced model artifacts';
          Exit(ssUnavailable);
        end;
        ARemovedObjects := LReceipt.RemovedArtifacts +
          LReceipt.RemovedRevisions;
        if LManager.ListRetentions(LRetained, LError) then
        begin
          LProtSet := TStringList.Create;
          try
            LProtSet.Sorted := True;
            LProtSet.Duplicates := dupIgnore;
            for LIndex := 0 to High(AProtectedRevisions) do
            begin
              LProtSet.Add(AProtectedRevisions[LIndex]);
            end;
            for LIndex := 0 to High(LRetained) do
            begin
              if LRetained[LIndex].RevisionId <> '' then
              begin
                LProtSet.Add(LRetained[LIndex].RevisionId);
              end;
            end;
            SetLength(AProtectedRevisions, LProtSet.Count);
            for LIndex := 0 to LProtSet.Count - 1 do
            begin
              AProtectedRevisions[LIndex] := LProtSet[LIndex];
            end;
          finally
            LProtSet.Free;
          end;
        end;
      finally
        LManager.Free;
      end;
    except
      on Exception do
      begin
        AError := 'Could not collect unreferenced model artifacts';
        Exit(ssUnavailable);
      end;
    end;
  finally
    LArtifacts.Free;
    LBuilder.Free;
  end;

  LAudit := Default(TServiceReleaseAuditEntry);
  LAudit.Utc := ServiceNowUtc;
  LAudit.Actor := LAdmin.Username;
  LAudit.Action := 'collect';
  LAudit.ModelId := AModelId;
  LAudit.SourceRevision := LDefault;
  LAudit.TargetRevision := '';
  LAudit.Result := 'collected';
  LAudit.Reason := 'removed=' + IntToStr(ARemovedObjects);
  LStoreStatus := FStore.AppendReleaseAudit(LAudit, LError);
  if LStoreStatus <> sssOk then
  begin
    AError := 'Artifacts were collected but the release audit was not saved';
    Exit(MapStoreError(LStoreStatus));
  end;
  Result := ssOk;
end;

function TMuseService.ListReleaseAudit(const AAdminToken, AModelId: String;
  out AEntries: TServiceReleaseAuditEntries;
  out AError: String): TServiceStatus;
var
  LAdmin: TServiceAccount;
  LStoreStatus: TServiceStoreStatus;
begin
  AEntries := nil;
  Result := AuthenticateAdmin(AAdminToken, LAdmin, AError);
  if Result <> ssOk then
  begin
    Exit;
  end;
  if (AModelId <> '') and (not IsArgoIdentifier(AModelId)) then
  begin
    AError := 'Invalid model ID';
    Exit(ssInvalidRequest);
  end;
  LStoreStatus := FStore.ListReleaseAudit(AModelId, AEntries, AError);
  Result := MapStoreError(LStoreStatus);
end;

end.
