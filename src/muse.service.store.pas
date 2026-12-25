(*
Copyright (c) 2026 mr-highball
SPDX-License-Identifier: LicenseRef-Muse-NC-1.0
Muse - noncommercial research and use with attribution.
Commercial use requires written permission. See LICENSE and NOTICE.md.
*)
unit muse.service.store;

{$mode delphi}
{$H+}

interface

uses
  SysUtils,
  muse.context,
  muse.generation,
  muse.lookup,
  muse.model,
  muse.revisions;

const
  ServiceStoreFormatVersion = 3;

type
  TServiceRole = (srUser, srAdmin);

  TServiceStoreStatus = (sssOk, sssNotFound, sssConflict, sssDamaged,
    sssUnavailable, sssInvalid);

  TServiceAccount = record
    Id: QWord;
    Username: String;
    Role: TServiceRole;
    Enabled: Boolean;
    PasswordHash: String;
    SessionEpoch: QWord;
    CreatedUtc: Int64;
  end;
  TServiceAccounts = array of TServiceAccount;

  TServiceSession = record
    TokenDigest: String;
    UserId: QWord;
    Epoch: QWord;
    Revoked: Boolean;
    CreatedUtc: Int64;
  end;
  TServiceSessions = array of TServiceSession;

  TServiceModel = record
    ModelId: String;
    ManagerRoot: String;
    ArgoRoot: String;
    DefaultRevision: String;
    RegisteredUtc: Int64;
  end;
  TServiceModels = array of TServiceModel;

  TServiceBranch = record
    BranchId: String;
    OwnerUserId: QWord;
    ModelId: String;
    RevisionId: String;
    TipTurnId: String;
    Title: String;
    Archived: Boolean;
    Deleted: Boolean;
    ParentBranchId: String;
    ForkParentTurnId: String;
    CreatedUtc: Int64;
    UpdatedUtc: Int64;
  end;
  TServiceBranches = array of TServiceBranch;

  TServiceTurn = record
    TurnId: String;
    OwnerUserId: QWord;
    BranchId: String;
    ParentTurnId: String;
    RequestId: String;
    RequestSignature: String;
    ModelId: String;
    RevisionId: String;
    PromptBytes: RawByteString;
    ReplyBytes: RawByteString;
    Graph: TReplyGraph;
    Options: TGenerationOptions;
    Diagnostic: TContextDiagnostic;
    HasSnapshot: Boolean;
    ImportedCheckpoint: Boolean;
    SnapshotVersion: Integer;
    SnapshotRef: String;
    ParentSnapshotRef: String;
    SnapshotBytes: TBytes;
    CreatedUtc: Int64;
  end;
  TServiceTurns = array of TServiceTurn;

  TServiceSourceItem = record
    ContributionId: String;
    ContentId: String;
    DisplayName: String;
    ByteLength: Int64;
    ReservedForEval: Boolean;
    AddedUtc: Int64;
  end;
  TServiceSourceItems = array of TServiceSourceItem;

  TServiceCollection = record
    CollectionId: String;
    ModelId: String;
    Name: String;
    Items: TServiceSourceItems;
    CreatedUtc: Int64;
    UpdatedUtc: Int64;
  end;
  TServiceCollections = array of TServiceCollection;

  TServiceSourceUpload = record
    UploadId: String;
    CollectionId: String;
    ModelId: String;
    DisplayName: String;
    ContributionId: String;
    ExpectedBytes: Int64;
    ReceivedBytes: Int64;
    ReservedForEval: Boolean;
    Finalized: Boolean;
    CreatedUtc: Int64;
  end;
  TServiceSourceUploads = array of TServiceSourceUpload;

  TServiceSelection = record
    SelectionId: String;
    CollectionId: String;
    ModelId: String;
    BaseRevision: String;
    Items: TServiceSourceItems;
    ExcludedReservedCount: Integer;
    DuplicateCount: Integer;
    TotalSelectedBytes: Int64;
    CreatedUtc: Int64;
  end;
  TServiceSelections = array of TServiceSelection;

  TServiceJobStatus = (
    sjQueued,
    sjRunning,
    sjCancelRequested,
    sjCancelled,
    sjSucceeded,
    sjFailed
  );

  TServiceLearningJob = record
    JobId: String;
    RequestId: String;
    RequestSignature: String;
    RequesterUserId: QWord;
    RequesterUsername: String;
    ModelId: String;
    SelectionId: String;
    BaseRevision: String;
    TargetRevision: String;
    Mode: TStageMode;
    EnableClouds: Boolean;
    Status: TServiceJobStatus;
    Phase: String;
    ProgressDone: Int64;
    ProgressTotal: Int64;
    LearnMs: Int64;
    PersistMs: Int64;
    ValidateMs: Int64;
    PeakMemoryBytes: Int64;
    Stats: TRevisionBuildStats;
    ErrorMessage: String;
    CreatedUtc: Int64;
    FinishedUtc: Int64;
  end;
  TServiceLearningJobs = array of TServiceLearningJob;

  TServiceReleaseAuditEntry = record
    Utc: Int64;
    Actor: String;
    Action: String;
    ModelId: String;
    SourceRevision: String;
    TargetRevision: String;
    Result: String;
    Reason: String;
  end;
  TServiceReleaseAuditEntries = array of TServiceReleaseAuditEntry;

  TServiceRevisionUsage = record
    RevisionId: String;
    LiveChatCount: Integer;
    ArchivedChatCount: Integer;
    ActiveJobCount: Integer;
  end;
  TServiceRevisionUsages = array of TServiceRevisionUsage;

  TMuseServiceStore = class
  private
    type
      TStateData = record
        NextAccountId: QWord;
        NextBranchSeq: QWord;
        NextTurnSeq: QWord;
        NextCollectionSeq: QWord;
        NextUploadSeq: QWord;
        NextSelectionSeq: QWord;
        NextJobSeq: QWord;
        Accounts: TServiceAccounts;
        Sessions: TServiceSessions;
        Models: TServiceModels;
        Branches: TServiceBranches;
        Turns: TServiceTurns;
        Collections: TServiceCollections;
        Uploads: TServiceSourceUploads;
        Selections: TServiceSelections;
        Jobs: TServiceLearningJobs;
        ReleaseAudit: TServiceReleaseAuditEntries;
      end;
  private
    FFailNextTurnCommit: Boolean;
    FServiceRoot: String;
    function LeasePath: String;
    function StatePath: String;
    function LoadStateUnlocked(out AState: TStateData;
      out AError: String): TServiceStoreStatus;
    function SaveStateUnlocked(const AState: TStateData;
      out AError: String): TServiceStoreStatus;
  public
    constructor Create(const AServiceRoot: String);
    function BootstrapAdmin(const AUsername, APasswordHash: String;
      out AAccount: TServiceAccount;
      out AError: String): TServiceStoreStatus;
    function CreateAccount(const AUsername, APasswordHash: String;
      const ARole: TServiceRole; out AAccount: TServiceAccount;
      out AError: String): TServiceStoreStatus;
    function FindAccountByUsername(const AUsername: String;
      out AAccount: TServiceAccount;
      out AError: String): TServiceStoreStatus;
    function FindAccountById(const AUserId: QWord;
      out AAccount: TServiceAccount;
      out AError: String): TServiceStoreStatus;
    function ListAccounts(out AAccounts: TServiceAccounts;
      out AError: String): TServiceStoreStatus;
    function UpdateAccountPassword(const AUsername, ANewHash: String;
      out AAccount: TServiceAccount;
      out AError: String): TServiceStoreStatus;
    function UpdateAccountRole(const AUsername: String;
      const ANewRole: TServiceRole; out AAccount: TServiceAccount;
      out AError: String): TServiceStoreStatus;
    function UpdateAccountEnabled(const AUsername: String;
      const AEnabled: Boolean; out AAccount: TServiceAccount;
      out AError: String): TServiceStoreStatus;
    function CreateSession(const AUserId, AEpoch: QWord;
      const ATokenDigest: String; out AError: String): TServiceStoreStatus;
    function ValidateSession(const ATokenDigest: String;
      out AAccount: TServiceAccount;
      out AError: String): TServiceStoreStatus;
    function RevokeSession(const ATokenDigest: String;
      out AError: String): TServiceStoreStatus;
    function RegisterModel(const AModelId, AManagerRoot, AArgoRoot: String;
      out AError: String): TServiceStoreStatus;
    function FindModel(const AModelId: String; out AModel: TServiceModel;
      out AError: String): TServiceStoreStatus;
    function ListModels(out AModels: TServiceModels;
      out AError: String): TServiceStoreStatus;
    function CreateBranch(const AOwnerUserId: QWord; const AModelId,
      ARevisionId: String; out ABranch: TServiceBranch;
      out AError: String): TServiceStoreStatus;
    function FindBranchOwned(const AOwnerUserId: QWord;
      const ABranchId: String; out ABranch: TServiceBranch;
      out AError: String): TServiceStoreStatus;
    function ListBranchesOwned(const AOwnerUserId: QWord;
      out ABranches: TServiceBranches;
      out AError: String): TServiceStoreStatus;
    function FindTurnOwned(const AOwnerUserId: QWord; const ATurnId: String;
      out ATurn: TServiceTurn; out AError: String): TServiceStoreStatus;
    function FindTurnBySnapshotRefOwned(const AOwnerUserId: QWord;
      const ASnapshotRef: String; out ATurn: TServiceTurn;
      out AError: String): TServiceStoreStatus;
    function FindTurnByRequestIdOwned(const AOwnerUserId: QWord;
      const ARequestId, ASignature: String;
      out ATurn: TServiceTurn; out AError: String): TServiceStoreStatus;
    function ListBranchTurnsOwned(const AOwnerUserId: QWord;
      const ABranchId: String; out ATurns: TServiceTurns;
      out AError: String): TServiceStoreStatus;
    function ListBranchTurnsPagedOwned(const AOwnerUserId: QWord;
      const ABranchId: String; const AOffset, ALimit: Integer;
      out ATurns: TServiceTurns; out ATotal: Integer;
      out AError: String): TServiceStoreStatus;
    function RenameBranchOwned(const AOwnerUserId: QWord;
      const ABranchId, ATitle: String; out ABranch: TServiceBranch;
      out AError: String): TServiceStoreStatus;
    function ArchiveBranchOwned(const AOwnerUserId: QWord;
      const ABranchId: String; const AArchived: Boolean;
      out ABranch: TServiceBranch; out AError: String): TServiceStoreStatus;
    function DeleteBranchOwned(const AOwnerUserId: QWord;
      const ABranchId: String; out AError: String): TServiceStoreStatus;
    function SearchBranchesOwned(const AOwnerUserId: QWord;
      const AQuery: String; const AIncludeArchived: Boolean;
      out ABranches: TServiceBranches;
      out AError: String): TServiceStoreStatus;
    function IsTurnInBranchLineageOwned(const AOwnerUserId: QWord;
      const ABranchId, ATurnId: String; out AInLineage: Boolean;
      out AError: String): TServiceStoreStatus;
    function CommitTurn(var ATurn: TServiceTurn;
      const AAutoCreateBranch: Boolean; out ABranch: TServiceBranch;
      out AAlreadyCommitted: Boolean; out AExistingTurn: TServiceTurn;
      out AError: String): TServiceStoreStatus;
    function CommitForkTurn(var ATurn: TServiceTurn;
      const AParentBranchId, AForkParentTurnId, ATitle: String;
      out ABranch: TServiceBranch; out AAlreadyCommitted: Boolean;
      out AExistingTurn: TServiceTurn;
      out AError: String): TServiceStoreStatus;

    { M17 Admin Source Collections }
    function CreateCollection(const AModelId, AName: String;
      out ACollection: TServiceCollection;
      out AError: String): TServiceStoreStatus;
    function FindCollection(const ACollectionId: String;
      out ACollection: TServiceCollection;
      out AError: String): TServiceStoreStatus;
    function ListCollections(const AModelId: String;
      out ACollections: TServiceCollections;
      out AError: String): TServiceStoreStatus;
    function CreateSourceUpload(const ACollectionId, AModelId, ADisplayName,
      AContributionId: String; const AExpectedBytes: Int64;
      const AReservedForEval: Boolean; out AUpload: TServiceSourceUpload;
      out AError: String): TServiceStoreStatus;
    function FindSourceUpload(const ACollectionId, AUploadId: String;
      out AUpload: TServiceSourceUpload;
      out AError: String): TServiceStoreStatus;
    function AdvanceSourceUpload(const ACollectionId, AUploadId: String;
      const ANewReceivedBytes: Int64; out AUpload: TServiceSourceUpload;
      out AError: String): TServiceStoreStatus;
    function FinalizeSourceUpload(const ACollectionId, AUploadId,
      AContentId: String; const AByteLength: Int64;
      out AItem: TServiceSourceItem;
      out AError: String): TServiceStoreStatus;
    function RemoveCollectionSource(const ACollectionId,
      AContributionId: String; out AError: String): TServiceStoreStatus;
    function CreateSelection(const ACollectionId, AModelId,
      ABaseRevision: String; const AItems: TServiceSourceItems;
      const AExcludedReservedCount, ADuplicateCount: Integer;
      const ATotalSelectedBytes: Int64; out ASelection: TServiceSelection;
      out AError: String): TServiceStoreStatus;
    function FindSelection(const ASelectionId: String;
      out ASelection: TServiceSelection;
      out AError: String): TServiceStoreStatus;
    function ListSelections(const AModelId: String;
      out ASelections: TServiceSelections;
      out AError: String): TServiceStoreStatus;

    { M18 Admin Durable Learning Jobs }
    function CreateLearningJob(var AJob: TServiceLearningJob;
      out AAlreadyExists: Boolean; out AExisting: TServiceLearningJob;
      out AError: String): TServiceStoreStatus;
    function FindLearningJobByRequestId(const ARequestId, ASignature: String;
      out AJob: TServiceLearningJob;
      out AError: String): TServiceStoreStatus;
    function FindLearningJob(const AJobId: String;
      out AJob: TServiceLearningJob;
      out AError: String): TServiceStoreStatus;
    function ListLearningJobs(const AModelId: String;
      out AJobs: TServiceLearningJobs;
      out AError: String): TServiceStoreStatus;
    function UpdateLearningJob(const AJob: TServiceLearningJob;
      out AError: String): TServiceStoreStatus;
    function ReconcileInterruptedLearningJobs(out ACount: Integer;
      out AError: String): TServiceStoreStatus;
    function RequestCancelLearningJob(const AJobId: String;
      const AHasActiveWorker: Boolean; out AJob: TServiceLearningJob;
      out AError: String): TServiceStoreStatus;

    { M19 Admin Release Controls & Audit }
    function CompareAndSwapModelDefault(const AModelId, AExpectedDefault,
      ANewDefault, AFallbackObservedDefault, AActor, AAction,
      AReason: String; out AActualDefault: String;
      out AAuditEntry: TServiceReleaseAuditEntry;
      out AError: String): TServiceStoreStatus;
    function AppendReleaseAudit(const AEntry: TServiceReleaseAuditEntry;
      out AError: String): TServiceStoreStatus;
    function ListReleaseAudit(const AModelId: String;
      out AEntries: TServiceReleaseAuditEntries;
      out AError: String): TServiceStoreStatus;
    function CollectModelRevisionUsages(const AModelId: String;
      out AUsages: TServiceRevisionUsages;
      out AError: String): TServiceStoreStatus;

    property ServiceRoot: String read FServiceRoot;
    property FailNextTurnCommit: Boolean read FFailNextTurnCommit
      write FFailNextTurnCommit;
  end;

function CopyServiceTurn(const ASource: TServiceTurn): TServiceTurn;
function CopyServiceCollection(
  const ASource: TServiceCollection): TServiceCollection;
function CopyServiceSelection(
  const ASource: TServiceSelection): TServiceSelection;
function GenerationRequestSignature(const ABranchId, AParentTurnId,
  AParentGraphRef, AModelId, ARevisionId: String;
  const APrompt: RawByteString; const ARebindOnly: Boolean;
  const AOptions: TGenerationOptions): String;
function ForkRequestSignature(const ASourceBranchId, ASourceTurnId,
  ASourceGraphRef, ATargetModelId, ATargetRevisionId, ATitle: String;
  const APrompt: RawByteString; const ARebindOnly: Boolean;
  const AOptions: TGenerationOptions): String;
function JobRequestSignature(const AModelId, ASelectionId, ACollectionId,
  ABaseRevision, ATargetRevision: String; const AMode: TStageMode;
  const AEnableClouds: Boolean): String;

implementation

uses
  {$IFDEF MSWINDOWS}
  Windows,
  {$ELSE}
  BaseUnix,
  {$ENDIF}
  Classes,
  DateUtils,
  argo.hash,
  argo.identifiers,
  muse.lifecycle.lock;

const
  CStoreMagic: RawByteString = 'MUSESVC1';
  CLeaseTimeoutMs = 30000;
  CMaxStateBytes = 128 * 1024 * 1024;
  CMaxStringBytes = 32 * 1024 * 1024;
  CMaxCollectionItems = 1024 * 1024;
  CSha256HexBytes = 64;

type
  TIndexArray = array of Integer;

  TDoubleBits = packed record
    case Boolean of
      False: (Value: Double);
      True: (Bits: QWord);
  end;

function NowUtcSeconds: Int64;
begin
  Result := DateTimeToUnix(LocalTimeToUniversal(Now), False);
end;

function CombinePath(const ALeft, ARight: String): String;
begin
  Result := NativePath(IncludeTrailingPathDelimiter(ALeft) + ARight);
end;

function ReplaceFileAtomic(const ATemporary, ATarget: String): Boolean;
{$IFDEF MSWINDOWS}
var
  LSource: UnicodeString;
  LDest: UnicodeString;
begin
  LSource := UnicodeString(NativePath(ATemporary));
  LDest := UnicodeString(NativePath(ATarget));
  Result := MoveFileExW(PWideChar(LSource), PWideChar(LDest),
    MOVEFILE_REPLACE_EXISTING or MOVEFILE_WRITE_THROUGH);
end;
{$ELSE}
begin
  Result := fpRename(PChar(ATemporary), PChar(ATarget)) = 0;
end;
{$ENDIF}

function CopyReplyGraph(const ASource: TReplyGraph): TReplyGraph;
var
  LIndex: Integer;
begin
  Result := ASource;
  Result.ActiveClouds := Copy(ASource.ActiveClouds);
  SetLength(Result.Nodes, Length(ASource.Nodes));
  for LIndex := 0 to High(ASource.Nodes) do
  begin
    Result.Nodes[LIndex] := ASource.Nodes[LIndex];
    Result.Nodes[LIndex].Domain := Copy(ASource.Nodes[LIndex].Domain);
    Result.Nodes[LIndex].CloudDependencies :=
      Copy(ASource.Nodes[LIndex].CloudDependencies);
  end;
end;

function CopyServiceTurn(const ASource: TServiceTurn): TServiceTurn;
begin
  Result := ASource;
  Result.Graph := CopyReplyGraph(ASource.Graph);
  Result.SnapshotBytes := Copy(ASource.SnapshotBytes);
end;

function CopyServiceCollection(
  const ASource: TServiceCollection): TServiceCollection;
begin
  Result := ASource;
  Result.Items := Copy(ASource.Items);
end;

function CopyServiceSelection(
  const ASource: TServiceSelection): TServiceSelection;
begin
  Result := ASource;
  Result.Items := Copy(ASource.Items);
end;

procedure PutU8(const AStream: TStream; const AValue: Byte);
begin
  AStream.WriteByte(AValue);
end;

procedure PutBool(const AStream: TStream; const AValue: Boolean);
begin
  AStream.WriteByte(Byte(Ord(AValue)));
end;

procedure PutU32(const AStream: TStream; const AValue: Cardinal);
begin
  AStream.WriteByte(Byte(AValue and $FF));
  AStream.WriteByte(Byte((AValue shr 8) and $FF));
  AStream.WriteByte(Byte((AValue shr 16) and $FF));
  AStream.WriteByte(Byte((AValue shr 24) and $FF));
end;

procedure PutI32(const AStream: TStream; const AValue: Integer);
begin
  PutU32(AStream, Cardinal(AValue));
end;

procedure PutU64(const AStream: TStream; const AValue: QWord);
var
  LIndex: Integer;
begin
  for LIndex := 0 to 7 do
  begin
    AStream.WriteByte(Byte((AValue shr (LIndex * 8)) and $FF));
  end;
end;

procedure PutI64(const AStream: TStream; const AValue: Int64);
begin
  PutU64(AStream, QWord(AValue));
end;

procedure PutDouble(const AStream: TStream; const AValue: Double);
var
  LBits: TDoubleBits;
begin
  LBits.Value := AValue;
  PutU64(AStream, LBits.Bits);
end;

procedure PutRaw(const AStream: TStream; const AValue: RawByteString);
begin
  if Length(AValue) > CMaxStringBytes then
  begin
    raise ERangeError.Create('Service binary payload exceeds limit');
  end;
  PutU32(AStream, Cardinal(Length(AValue)));
  if Length(AValue) > 0 then
  begin
    AStream.WriteBuffer(AValue[1], Length(AValue));
  end;
end;

procedure PutStr(const AStream: TStream; const AValue: String);
begin
  PutRaw(AStream, UTF8Encode(AValue));
end;

procedure PutBytes(const AStream: TStream; const AValue: TBytes);
begin
  if Length(AValue) > CMaxStringBytes then
  begin
    raise ERangeError.Create('Service byte buffer exceeds limit');
  end;
  PutU32(AStream, Cardinal(Length(AValue)));
  if Length(AValue) > 0 then
  begin
    AStream.WriteBuffer(AValue[0], Length(AValue));
  end;
end;

procedure NeedBytes(const AStream: TStream; const ACount: Int64);
begin
  if (ACount < 0) or (AStream.Position > AStream.Size) or
      (ACount > AStream.Size - AStream.Position) then
  begin
    raise EReadError.Create('Truncated service state');
  end;
end;

function GetU8(const AStream: TStream): Byte;
begin
  NeedBytes(AStream, 1);
  Result := AStream.ReadByte;
end;

function GetBool(const AStream: TStream): Boolean;
var
  LVal: Byte;
begin
  LVal := GetU8(AStream);
  if LVal > 1 then
  begin
    raise EReadError.Create('Invalid boolean byte in service state');
  end;
  Result := LVal = 1;
end;

function GetU32(const AStream: TStream): Cardinal;
var
  LB0: Byte;
  LB1: Byte;
  LB2: Byte;
  LB3: Byte;
begin
  NeedBytes(AStream, 4);
  LB0 := AStream.ReadByte;
  LB1 := AStream.ReadByte;
  LB2 := AStream.ReadByte;
  LB3 := AStream.ReadByte;
  Result := Cardinal(LB0) or (Cardinal(LB1) shl 8) or
    (Cardinal(LB2) shl 16) or (Cardinal(LB3) shl 24);
end;

function GetI32(const AStream: TStream): Integer;
begin
  Result := Integer(GetU32(AStream));
end;

function GetU64(const AStream: TStream): QWord;
var
  LIndex: Integer;
begin
  NeedBytes(AStream, 8);
  Result := 0;
  for LIndex := 0 to 7 do
  begin
    Result := Result or (QWord(AStream.ReadByte) shl (LIndex * 8));
  end;
end;

function GetI64(const AStream: TStream): Int64;
begin
  Result := Int64(GetU64(AStream));
end;

function GetDouble(const AStream: TStream): Double;
var
  LBits: TDoubleBits;
begin
  LBits.Bits := GetU64(AStream);
  Result := LBits.Value;
end;

function GetCount(const AStream: TStream; const AMax: Cardinal;
  const AMinElemBytes: Integer): Integer;
var
  LCount: Cardinal;
  LRemain: Int64;
begin
  LCount := GetU32(AStream);
  LRemain := AStream.Size - AStream.Position;
  if (LCount > AMax) or (AMinElemBytes < 1) or
      (QWord(LCount) > QWord(LRemain div AMinElemBytes)) then
  begin
    raise EReadError.Create('Service collection count exceeds bound');
  end;
  Result := Integer(LCount);
end;

function GetRaw(const AStream: TStream): RawByteString;
var
  LLen: Cardinal;
begin
  LLen := GetU32(AStream);
  if LLen > CMaxStringBytes then
  begin
    raise EReadError.Create('Service binary payload exceeds limit');
  end;
  NeedBytes(AStream, LLen);
  SetLength(Result, LLen);
  if LLen > 0 then
  begin
    AStream.ReadBuffer(Result[1], LLen);
  end;
end;

function GetStr(const AStream: TStream): String;
begin
  Result := String(GetRaw(AStream));
end;

function GetBytes(const AStream: TStream): TBytes;
var
  LLen: Cardinal;
begin
  Result := nil;
  LLen := GetU32(AStream);
  if LLen > CMaxStringBytes then
  begin
    raise EReadError.Create('Service byte buffer exceeds limit');
  end;
  NeedBytes(AStream, LLen);
  SetLength(Result, LLen);
  if LLen > 0 then
  begin
    AStream.ReadBuffer(Result[0], LLen);
  end;
end;

procedure PutGenDiagnostics(const AStream: TStream;
  const ADiag: TGenerationDiagnostics);
begin
  PutBool(AStream, ADiag.SearchLimited);
  PutBool(AStream, ADiag.LookupLimited);
  PutBool(AStream, ADiag.LookupUnavailable);
  PutU8(AStream, Byte(Ord(ADiag.ReadStatus)));
  PutU8(AStream, Byte(Ord(ADiag.Budget)));
end;

function GetGenDiagnostics(const AStream: TStream): TGenerationDiagnostics;
var
  LVal: Byte;
begin
  Result := Default(TGenerationDiagnostics);
  Result.SearchLimited := GetBool(AStream);
  Result.LookupLimited := GetBool(AStream);
  Result.LookupUnavailable := GetBool(AStream);
  LVal := GetU8(AStream);
  if LVal > Ord(High(TReadStatus)) then
  begin
    raise EReadError.Create('Invalid read status in service state');
  end;
  Result.ReadStatus := TReadStatus(LVal);
  LVal := GetU8(AStream);
  if LVal > Ord(High(TGenerationBudget)) then
  begin
    raise EReadError.Create('Invalid generation budget in service state');
  end;
  Result.Budget := TGenerationBudget(LVal);
end;

procedure PutOptions(const AStream: TStream; const AOpt: TGenerationOptions);
begin
  PutU32(AStream, AOpt.Seed);
  PutI32(AStream, AOpt.MaxRounds);
  PutI32(AStream, AOpt.MaxBytes);
  PutI32(AStream, AOpt.MaxBacktracks);
  PutI32(AStream, AOpt.Lookup.Probes);
  PutI32(AStream, AOpt.Lookup.Islands);
  PutI32(AStream, AOpt.Lookup.Links);
  PutI32(AStream, AOpt.Lookup.Depth);
  PutU32(AStream, AOpt.Mask.FromId);
  PutU32(AStream, AOpt.Mask.ToId);
  PutBool(AStream, AOpt.CloudLookup.Enabled);
  PutI32(AStream, AOpt.CloudLookup.Probes);
  PutI32(AStream, AOpt.CloudLookup.Clouds);
  PutI32(AStream, AOpt.CloudLookup.Transitions);
  PutI32(AStream, AOpt.CloudLookup.MaxActiveStates);
  PutBool(AStream, AOpt.CloudLookup.UseSpatialBias);
  PutBool(AStream, AOpt.CloudLookup.UseInCollapse);
  PutBool(AStream, AOpt.CloudLookup.UseScoring);
  PutU32(AStream, AOpt.CloudMask.FromCloudId);
  PutU32(AStream, AOpt.CloudMask.ConditionCloudId);
  PutU32(AStream, AOpt.CloudMask.ToCloudId);
end;

function GenerationRequestSignature(const ABranchId, AParentTurnId,
  AParentGraphRef, AModelId, ARevisionId: String;
  const APrompt: RawByteString; const ARebindOnly: Boolean;
  const AOptions: TGenerationOptions): String;
var
  LBytes: TBytes;
  LStream: TMemoryStream;
begin
  { Preserve omitted selectors. The current branch tip can change before
    a retry and is deliberately absent from this caller-supplied identity. }
  LStream := TMemoryStream.Create;
  try
    PutStr(LStream, ABranchId);
    PutStr(LStream, AParentTurnId);
    PutStr(LStream, AParentGraphRef);
    PutStr(LStream, AModelId);
    PutStr(LStream, ARevisionId);
    PutRaw(LStream, APrompt);
    PutBool(LStream, ARebindOnly);
    PutOptions(LStream, AOptions);
    SetLength(LBytes, LStream.Size);
    LStream.Position := 0;
    LStream.ReadBuffer(LBytes[0], Length(LBytes));
    Result := ArgoSha256(LBytes);
  finally
    LStream.Free;
  end;
end;

function ForkRequestSignature(const ASourceBranchId, ASourceTurnId,
  ASourceGraphRef, ATargetModelId, ATargetRevisionId, ATitle: String;
  const APrompt: RawByteString; const ARebindOnly: Boolean;
  const AOptions: TGenerationOptions): String;
var
  LBytes: TBytes;
  LStream: TMemoryStream;
begin
  LStream := TMemoryStream.Create;
  try
    PutStr(LStream, 'fork');
    PutStr(LStream, ASourceBranchId);
    PutStr(LStream, ASourceTurnId);
    PutStr(LStream, ASourceGraphRef);
    PutStr(LStream, ATargetModelId);
    PutStr(LStream, ATargetRevisionId);
    PutStr(LStream, ATitle);
    PutRaw(LStream, APrompt);
    PutBool(LStream, ARebindOnly);
    PutOptions(LStream, AOptions);
    SetLength(LBytes, LStream.Size);
    LStream.Position := 0;
    LStream.ReadBuffer(LBytes[0], Length(LBytes));
    Result := ArgoSha256(LBytes);
  finally
    LStream.Free;
  end;
end;

function JobRequestSignature(const AModelId, ASelectionId, ACollectionId,
  ABaseRevision, ATargetRevision: String; const AMode: TStageMode;
  const AEnableClouds: Boolean): String;
var
  LBytes: TBytes;
  LStream: TMemoryStream;
begin
  LStream := TMemoryStream.Create;
  try
    PutStr(LStream, 'job');
    PutStr(LStream, AModelId);
    PutStr(LStream, ASelectionId);
    PutStr(LStream, ACollectionId);
    PutStr(LStream, ABaseRevision);
    PutStr(LStream, ATargetRevision);
    PutU8(LStream, Byte(Ord(AMode)));
    PutBool(LStream, AEnableClouds);
    SetLength(LBytes, LStream.Size);
    LStream.Position := 0;
    LStream.ReadBuffer(LBytes[0], Length(LBytes));
    Result := ArgoSha256(LBytes);
  finally
    LStream.Free;
  end;
end;

procedure PutSourceItems(const AStream: TStream;
  const AItems: TServiceSourceItems);
var
  LIndex: Integer;
begin
  PutU32(AStream, Cardinal(Length(AItems)));
  for LIndex := 0 to High(AItems) do
  begin
    PutStr(AStream, AItems[LIndex].ContributionId);
    PutStr(AStream, AItems[LIndex].ContentId);
    PutStr(AStream, AItems[LIndex].DisplayName);
    PutI64(AStream, AItems[LIndex].ByteLength);
    PutBool(AStream, AItems[LIndex].ReservedForEval);
    PutI64(AStream, AItems[LIndex].AddedUtc);
  end;
end;

function GetSourceItems(const AStream: TStream): TServiceSourceItems;
var
  LCount: Integer;
  LIndex: Integer;
begin
  Result := nil;
  LCount := GetCount(AStream, CMaxCollectionItems, 20);
  SetLength(Result, LCount);
  for LIndex := 0 to LCount - 1 do
  begin
    Result[LIndex].ContributionId := GetStr(AStream);
    Result[LIndex].ContentId := GetStr(AStream);
    Result[LIndex].DisplayName := GetStr(AStream);
    Result[LIndex].ByteLength := GetI64(AStream);
    Result[LIndex].ReservedForEval := GetBool(AStream);
    Result[LIndex].AddedUtc := GetI64(AStream);
  end;
end;

procedure PutBuildStats(const AStream: TStream;
  const AStats: TRevisionBuildStats);
begin
  PutI32(AStream, AStats.SourceCount);
  PutI32(AStream, AStats.LearnedSourceCount);
  PutI32(AStream, AStats.ReusedSourceCount);
  PutI64(AStream, AStats.ObservationCount);
  PutI32(AStream, AStats.IslandCount);
  PutI32(AStream, AStats.LinkCount);
  PutI64(AStream, AStats.PrunedEvidence);
  PutI64(AStream, AStats.PrunedLinks);
  PutI64(AStream, AStats.DroppedProvenance);
  PutBool(AStream, AStats.Adaptive);
  PutI32(AStream, AStats.WorkersUsed);
  PutI64(AStream, AStats.InternalStops);
  PutI64(AStream, AStats.EvidenceBytes);
  PutI32(AStream, AStats.CloudCount);
  PutI32(AStream, AStats.CloudLinkCount);
  PutI64(AStream, AStats.PrunedClouds);
  PutI64(AStream, AStats.PrunedCloudLinks);
  PutI64(AStream, AStats.SelectedBytes);
  PutI64(AStream, AStats.ProcessedBytes);
  PutI64(AStream, AStats.OmittedBytes);
  PutI64(AStream, AStats.SampledBytes);
  PutI32(AStream, AStats.TruncatedStages);
end;

function GetBuildStats(const AStream: TStream): TRevisionBuildStats;
begin
  Result := Default(TRevisionBuildStats);
  Result.SourceCount := GetI32(AStream);
  Result.LearnedSourceCount := GetI32(AStream);
  Result.ReusedSourceCount := GetI32(AStream);
  Result.ObservationCount := GetI64(AStream);
  Result.IslandCount := GetI32(AStream);
  Result.LinkCount := GetI32(AStream);
  Result.PrunedEvidence := GetI64(AStream);
  Result.PrunedLinks := GetI64(AStream);
  Result.DroppedProvenance := GetI64(AStream);
  Result.Adaptive := GetBool(AStream);
  Result.WorkersUsed := GetI32(AStream);
  Result.InternalStops := GetI64(AStream);
  Result.EvidenceBytes := GetI64(AStream);
  Result.CloudCount := GetI32(AStream);
  Result.CloudLinkCount := GetI32(AStream);
  Result.PrunedClouds := GetI64(AStream);
  Result.PrunedCloudLinks := GetI64(AStream);
  Result.SelectedBytes := GetI64(AStream);
  Result.ProcessedBytes := GetI64(AStream);
  Result.OmittedBytes := GetI64(AStream);
  Result.SampledBytes := GetI64(AStream);
  Result.TruncatedStages := GetI32(AStream);
end;

function GetOptions(const AStream: TStream): TGenerationOptions;
begin
  Result := Default(TGenerationOptions);
  Result.Seed := GetU32(AStream);
  Result.MaxRounds := GetI32(AStream);
  Result.MaxBytes := GetI32(AStream);
  Result.MaxBacktracks := GetI32(AStream);
  Result.Lookup.Probes := GetI32(AStream);
  Result.Lookup.Islands := GetI32(AStream);
  Result.Lookup.Links := GetI32(AStream);
  Result.Lookup.Depth := GetI32(AStream);
  Result.Mask.FromId := GetU32(AStream);
  Result.Mask.ToId := GetU32(AStream);
  Result.CloudLookup.Enabled := GetBool(AStream);
  Result.CloudLookup.Probes := GetI32(AStream);
  Result.CloudLookup.Clouds := GetI32(AStream);
  Result.CloudLookup.Transitions := GetI32(AStream);
  Result.CloudLookup.MaxActiveStates := GetI32(AStream);
  Result.CloudLookup.UseSpatialBias := GetBool(AStream);
  Result.CloudLookup.UseInCollapse := GetBool(AStream);
  Result.CloudLookup.UseScoring := GetBool(AStream);
  Result.CloudMask.FromCloudId := GetU32(AStream);
  Result.CloudMask.ConditionCloudId := GetU32(AStream);
  Result.CloudMask.ToCloudId := GetU32(AStream);
end;

procedure PutGraph(const AStream: TStream; const AGraph: TReplyGraph);
var
  LIndex: Integer;
  LSub: Integer;
begin
  PutStr(AStream, AGraph.ModelId);
  PutStr(AStream, AGraph.Revision);
  PutRaw(AStream, AGraph.Output);
  PutU8(AStream, Byte(Ord(AGraph.Reason)));
  PutBool(AStream, AGraph.HasCandidate);
  PutDouble(AStream, AGraph.Uncertainty);
  PutI32(AStream, AGraph.Rounds);
  PutI32(AStream, AGraph.Reopened);
  PutI32(AStream, AGraph.Reads);
  PutI32(AStream, AGraph.Unresolved);
  PutGenDiagnostics(AStream, AGraph.Diagnostics);
  PutI32(AStream, AGraph.CloudReads);
  PutBool(AStream, AGraph.CloudLimited);
  PutU32(AStream, Cardinal(Length(AGraph.ActiveClouds)));
  for LIndex := 0 to High(AGraph.ActiveClouds) do
  begin
    PutU32(AStream, AGraph.ActiveClouds[LIndex]);
  end;
  PutU32(AStream, Cardinal(Length(AGraph.Nodes)));
  for LIndex := 0 to High(AGraph.Nodes) do
  begin
    PutI32(AStream, AGraph.Nodes[LIndex].Parent);
    PutRaw(AStream, AGraph.Nodes[LIndex].Cue);
    PutRaw(AStream, AGraph.Nodes[LIndex].Given);
    PutU32(AStream, AGraph.Nodes[LIndex].Source);
    PutU32(AStream, AGraph.Nodes[LIndex].Target);
    PutU32(AStream, Cardinal(Length(AGraph.Nodes[LIndex].Domain)));
    for LSub := 0 to High(AGraph.Nodes[LIndex].Domain) do
    begin
      PutRaw(AStream, AGraph.Nodes[LIndex].Domain[LSub]);
    end;
    PutRaw(AStream, AGraph.Nodes[LIndex].Value);
    PutDouble(AStream, AGraph.Nodes[LIndex].Strength);
    PutDouble(AStream, AGraph.Nodes[LIndex].StopChance);
    PutBool(AStream, AGraph.Nodes[LIndex].Open);
    PutU32(AStream, AGraph.Nodes[LIndex].CloudId);
    PutU32(AStream, AGraph.Nodes[LIndex].PriorCloudId);
    PutU32(AStream, Cardinal(Length(AGraph.Nodes[LIndex].CloudDependencies)));
    for LSub := 0 to High(AGraph.Nodes[LIndex].CloudDependencies) do
    begin
      PutU32(AStream, AGraph.Nodes[LIndex].CloudDependencies[LSub]);
    end;
  end;
end;

function GetGraph(const AStream: TStream): TReplyGraph;
var
  LIndex: Integer;
  LSub: Integer;
  LVal: Byte;
begin
  Result := Default(TReplyGraph);
  Result.ModelId := GetStr(AStream);
  Result.Revision := GetStr(AStream);
  Result.Output := GetRaw(AStream);
  LVal := GetU8(AStream);
  if LVal > Ord(High(TGenerationReason)) then
  begin
    raise EReadError.Create('Invalid generation reason in service state');
  end;
  Result.Reason := TGenerationReason(LVal);
  Result.HasCandidate := GetBool(AStream);
  Result.Uncertainty := GetDouble(AStream);
  Result.Rounds := GetI32(AStream);
  Result.Reopened := GetI32(AStream);
  Result.Reads := GetI32(AStream);
  Result.Unresolved := GetI32(AStream);
  Result.Diagnostics := GetGenDiagnostics(AStream);
  Result.CloudReads := GetI32(AStream);
  Result.CloudLimited := GetBool(AStream);
  SetLength(Result.ActiveClouds,
    GetCount(AStream, MaximumContextActiveClouds, 4));
  for LIndex := 0 to High(Result.ActiveClouds) do
  begin
    Result.ActiveClouds[LIndex] := GetU32(AStream);
  end;
  SetLength(Result.Nodes, GetCount(AStream, MaximumContextNodes, 40));
  for LIndex := 0 to High(Result.Nodes) do
  begin
    Result.Nodes[LIndex].Parent := GetI32(AStream);
    Result.Nodes[LIndex].Cue := GetRaw(AStream);
    Result.Nodes[LIndex].Given := GetRaw(AStream);
    Result.Nodes[LIndex].Source := GetU32(AStream);
    Result.Nodes[LIndex].Target := GetU32(AStream);
    SetLength(Result.Nodes[LIndex].Domain,
      GetCount(AStream, MaximumContextNodes, 4));
    for LSub := 0 to High(Result.Nodes[LIndex].Domain) do
    begin
      Result.Nodes[LIndex].Domain[LSub] := GetRaw(AStream);
    end;
    Result.Nodes[LIndex].Value := GetRaw(AStream);
    Result.Nodes[LIndex].Strength := GetDouble(AStream);
    Result.Nodes[LIndex].StopChance := GetDouble(AStream);
    Result.Nodes[LIndex].Open := GetBool(AStream);
    Result.Nodes[LIndex].CloudId := GetU32(AStream);
    Result.Nodes[LIndex].PriorCloudId := GetU32(AStream);
    SetLength(Result.Nodes[LIndex].CloudDependencies,
      GetCount(AStream, MaximumContextCloudDependencies, 4));
    for LSub := 0 to High(Result.Nodes[LIndex].CloudDependencies) do
    begin
      Result.Nodes[LIndex].CloudDependencies[LSub] := GetU32(AStream);
    end;
  end;
end;

procedure PutContextDiag(const AStream: TStream;
  const ADiag: TContextDiagnostic);
begin
  PutU8(AStream, Byte(Ord(ADiag.Status)));
  PutStr(AStream, ADiag.Message);
  PutBool(AStream, ADiag.Rebound);
  PutBool(AStream, ADiag.NeutralRebind);
  PutStr(AStream, ADiag.RetryReference);
  PutU8(AStream, Byte(Ord(ADiag.GenerationReason)));
  PutGenDiagnostics(AStream, ADiag.Generation);
end;

function GetContextDiag(const AStream: TStream): TContextDiagnostic;
var
  LVal: Byte;
begin
  Result := Default(TContextDiagnostic);
  LVal := GetU8(AStream);
  if LVal > Ord(High(TContextStatus)) then
  begin
    raise EReadError.Create('Invalid context status in service state');
  end;
  Result.Status := TContextStatus(LVal);
  Result.Message := GetStr(AStream);
  Result.Rebound := GetBool(AStream);
  Result.NeutralRebind := GetBool(AStream);
  Result.RetryReference := GetStr(AStream);
  LVal := GetU8(AStream);
  if LVal > Ord(High(TGenerationReason)) then
  begin
    raise EReadError.Create('Invalid diagnostic reason in service state');
  end;
  Result.GenerationReason := TGenerationReason(LVal);
  Result.Generation := GetGenDiagnostics(AStream);
end;

constructor TMuseServiceStore.Create(const AServiceRoot: String);
begin
  inherited Create;
  FServiceRoot := ExpandFileName(AServiceRoot);
  FFailNextTurnCommit := False;
end;

function TMuseServiceStore.LeasePath: String;
begin
  Result := CombinePath(FServiceRoot, 'service.lease');
end;

function TMuseServiceStore.StatePath: String;
begin
  Result := CombinePath(FServiceRoot, 'service.state');
end;

function TMuseServiceStore.LoadStateUnlocked(out AState: TStateData;
  out AError: String): TServiceStoreStatus;
var
  LActualDigest: String;
  LBytes: TBytes;
  LExpectedDigest: String;
  LFile: TFileStream;
  LFormatVersion: Cardinal;
  LIndex: Integer;
  LJobModeByte: Byte;
  LJobStatusByte: Byte;
  LMagic: RawByteString;
  LPayload: TBytes;
  LRoleByte: Byte;
  LStream: TMemoryStream;
begin
  AState := Default(TStateData);
  AState.NextAccountId := 1;
  AState.NextBranchSeq := 1;
  AState.NextTurnSeq := 1;
  AState.NextCollectionSeq := 1;
  AState.NextUploadSeq := 1;
  AState.NextSelectionSeq := 1;
  AState.NextJobSeq := 1;
  AError := '';
  if DirectoryExists(StatePath) then
  begin
    AError := 'Service state path is a directory';
    Exit(sssDamaged);
  end;
  if not FileExists(StatePath) then
  begin
    Exit(sssOk);
  end;
  try
    LFile := TFileStream.Create(StatePath, fmOpenRead or fmShareDenyWrite);
    try
      if (LFile.Size < 12 + CSha256HexBytes) or
          (LFile.Size > CMaxStateBytes) then
      begin
        AError := 'Service state file size is invalid';
        Exit(sssDamaged);
      end;
      SetLength(LBytes, LFile.Size);
      LFile.ReadBuffer(LBytes[0], LFile.Size);
    finally
      LFile.Free;
    end;
  except
    on Exception do
    begin
      AError := 'Could not read service state';
      Exit(sssUnavailable);
    end;
  end;
  LPayload := Copy(LBytes, 0, Length(LBytes) - CSha256HexBytes);
  SetLength(LExpectedDigest, CSha256HexBytes);
  Move(LBytes[Length(LBytes) - CSha256HexBytes], LExpectedDigest[1],
    CSha256HexBytes);
  LActualDigest := ArgoSha256(LPayload);
  if LActualDigest <> LExpectedDigest then
  begin
    AError := 'Service state failed SHA-256 verification';
    Exit(sssDamaged);
  end;

  LStream := TMemoryStream.Create;
  try
    if Length(LPayload) > 0 then
    begin
      LStream.WriteBuffer(LPayload[0], Length(LPayload));
    end;
    LStream.Position := 0;
    try
      NeedBytes(LStream, 8);
      SetLength(LMagic, 8);
      LStream.ReadBuffer(LMagic[1], 8);
      if LMagic <> CStoreMagic then
      begin
        AError := 'Unexpected service state magic';
        Exit(sssDamaged);
      end;
      LFormatVersion := GetU32(LStream);
      if (LFormatVersion < 1) or
          (LFormatVersion > ServiceStoreFormatVersion) then
      begin
        AError := 'Unsupported service state format version';
        Exit(sssDamaged);
      end;
      AState.NextAccountId := GetU64(LStream);
      AState.NextBranchSeq := GetU64(LStream);
      AState.NextTurnSeq := GetU64(LStream);
      if LFormatVersion >= 3 then
      begin
        AState.NextCollectionSeq := GetU64(LStream);
        AState.NextUploadSeq := GetU64(LStream);
        AState.NextSelectionSeq := GetU64(LStream);
        AState.NextJobSeq := GetU64(LStream);
      end;

      SetLength(AState.Accounts,
        GetCount(LStream, CMaxCollectionItems, 30));
      for LIndex := 0 to High(AState.Accounts) do
      begin
        AState.Accounts[LIndex].Id := GetU64(LStream);
        AState.Accounts[LIndex].Username := GetStr(LStream);
        LRoleByte := GetU8(LStream);
        if LRoleByte > Ord(High(TServiceRole)) then
        begin
          raise EReadError.Create('Invalid role in service state');
        end;
        AState.Accounts[LIndex].Role := TServiceRole(LRoleByte);
        AState.Accounts[LIndex].Enabled := GetBool(LStream);
        AState.Accounts[LIndex].PasswordHash := GetStr(LStream);
        AState.Accounts[LIndex].SessionEpoch := GetU64(LStream);
        AState.Accounts[LIndex].CreatedUtc := GetI64(LStream);
      end;

      SetLength(AState.Sessions,
        GetCount(LStream, CMaxCollectionItems, 25));
      for LIndex := 0 to High(AState.Sessions) do
      begin
        AState.Sessions[LIndex].TokenDigest := GetStr(LStream);
        AState.Sessions[LIndex].UserId := GetU64(LStream);
        AState.Sessions[LIndex].Epoch := GetU64(LStream);
        AState.Sessions[LIndex].Revoked := GetBool(LStream);
        AState.Sessions[LIndex].CreatedUtc := GetI64(LStream);
      end;

      SetLength(AState.Models,
        GetCount(LStream, CMaxCollectionItems, 20));
      for LIndex := 0 to High(AState.Models) do
      begin
        AState.Models[LIndex].ModelId := GetStr(LStream);
        AState.Models[LIndex].ManagerRoot := GetStr(LStream);
        AState.Models[LIndex].ArgoRoot := GetStr(LStream);
        if LFormatVersion >= 3 then
        begin
          AState.Models[LIndex].DefaultRevision := GetStr(LStream);
        end;
        AState.Models[LIndex].RegisteredUtc := GetI64(LStream);
      end;

      SetLength(AState.Branches,
        GetCount(LStream, CMaxCollectionItems, 30));
      for LIndex := 0 to High(AState.Branches) do
      begin
        AState.Branches[LIndex].BranchId := GetStr(LStream);
        AState.Branches[LIndex].OwnerUserId := GetU64(LStream);
        AState.Branches[LIndex].ModelId := GetStr(LStream);
        AState.Branches[LIndex].RevisionId := GetStr(LStream);
        AState.Branches[LIndex].TipTurnId := GetStr(LStream);
        if LFormatVersion >= 3 then
        begin
          AState.Branches[LIndex].Title := GetStr(LStream);
          AState.Branches[LIndex].Archived := GetBool(LStream);
          AState.Branches[LIndex].Deleted := GetBool(LStream);
          AState.Branches[LIndex].ParentBranchId := GetStr(LStream);
          AState.Branches[LIndex].ForkParentTurnId := GetStr(LStream);
        end;
        AState.Branches[LIndex].CreatedUtc := GetI64(LStream);
        if LFormatVersion >= 3 then
        begin
          AState.Branches[LIndex].UpdatedUtc := GetI64(LStream);
        end
        else
        begin
          AState.Branches[LIndex].UpdatedUtc :=
            AState.Branches[LIndex].CreatedUtc;
        end;
      end;

      SetLength(AState.Turns,
        GetCount(LStream, CMaxCollectionItems, 64));
      for LIndex := 0 to High(AState.Turns) do
      begin
        AState.Turns[LIndex].TurnId := GetStr(LStream);
        AState.Turns[LIndex].OwnerUserId := GetU64(LStream);
        AState.Turns[LIndex].BranchId := GetStr(LStream);
        AState.Turns[LIndex].ParentTurnId := GetStr(LStream);
        AState.Turns[LIndex].RequestId := GetStr(LStream);
        if LFormatVersion >= 2 then
        begin
          AState.Turns[LIndex].RequestSignature := GetStr(LStream);
        end;
        AState.Turns[LIndex].ModelId := GetStr(LStream);
        AState.Turns[LIndex].RevisionId := GetStr(LStream);
        AState.Turns[LIndex].PromptBytes := GetRaw(LStream);
        AState.Turns[LIndex].ReplyBytes := GetRaw(LStream);
        AState.Turns[LIndex].Graph := GetGraph(LStream);
        AState.Turns[LIndex].Options := GetOptions(LStream);
        AState.Turns[LIndex].Diagnostic := GetContextDiag(LStream);
        AState.Turns[LIndex].HasSnapshot := GetBool(LStream);
        AState.Turns[LIndex].ImportedCheckpoint := GetBool(LStream);
        AState.Turns[LIndex].SnapshotVersion := GetI32(LStream);
        AState.Turns[LIndex].SnapshotRef := GetStr(LStream);
        AState.Turns[LIndex].ParentSnapshotRef := GetStr(LStream);
        AState.Turns[LIndex].SnapshotBytes := GetBytes(LStream);
        AState.Turns[LIndex].CreatedUtc := GetI64(LStream);
      end;

      if LFormatVersion >= 3 then
      begin
        SetLength(AState.Collections,
          GetCount(LStream, CMaxCollectionItems, 24));
        for LIndex := 0 to High(AState.Collections) do
        begin
          AState.Collections[LIndex].CollectionId := GetStr(LStream);
          AState.Collections[LIndex].ModelId := GetStr(LStream);
          AState.Collections[LIndex].Name := GetStr(LStream);
          AState.Collections[LIndex].Items := GetSourceItems(LStream);
          AState.Collections[LIndex].CreatedUtc := GetI64(LStream);
          AState.Collections[LIndex].UpdatedUtc := GetI64(LStream);
        end;

        SetLength(AState.Uploads,
          GetCount(LStream, CMaxCollectionItems, 32));
        for LIndex := 0 to High(AState.Uploads) do
        begin
          AState.Uploads[LIndex].UploadId := GetStr(LStream);
          AState.Uploads[LIndex].CollectionId := GetStr(LStream);
          AState.Uploads[LIndex].ModelId := GetStr(LStream);
          AState.Uploads[LIndex].DisplayName := GetStr(LStream);
          AState.Uploads[LIndex].ContributionId := GetStr(LStream);
          AState.Uploads[LIndex].ExpectedBytes := GetI64(LStream);
          AState.Uploads[LIndex].ReceivedBytes := GetI64(LStream);
          AState.Uploads[LIndex].ReservedForEval := GetBool(LStream);
          AState.Uploads[LIndex].Finalized := GetBool(LStream);
          AState.Uploads[LIndex].CreatedUtc := GetI64(LStream);
        end;

        SetLength(AState.Selections,
          GetCount(LStream, CMaxCollectionItems, 32));
        for LIndex := 0 to High(AState.Selections) do
        begin
          AState.Selections[LIndex].SelectionId := GetStr(LStream);
          AState.Selections[LIndex].CollectionId := GetStr(LStream);
          AState.Selections[LIndex].ModelId := GetStr(LStream);
          AState.Selections[LIndex].BaseRevision := GetStr(LStream);
          AState.Selections[LIndex].Items := GetSourceItems(LStream);
          AState.Selections[LIndex].ExcludedReservedCount := GetI32(LStream);
          AState.Selections[LIndex].DuplicateCount := GetI32(LStream);
          AState.Selections[LIndex].TotalSelectedBytes := GetI64(LStream);
          AState.Selections[LIndex].CreatedUtc := GetI64(LStream);
        end;

        SetLength(AState.Jobs,
          GetCount(LStream, CMaxCollectionItems, 64));
        for LIndex := 0 to High(AState.Jobs) do
        begin
          AState.Jobs[LIndex].JobId := GetStr(LStream);
          AState.Jobs[LIndex].RequestId := GetStr(LStream);
          AState.Jobs[LIndex].RequestSignature := GetStr(LStream);
          AState.Jobs[LIndex].RequesterUserId := GetU64(LStream);
          AState.Jobs[LIndex].RequesterUsername := GetStr(LStream);
          AState.Jobs[LIndex].ModelId := GetStr(LStream);
          AState.Jobs[LIndex].SelectionId := GetStr(LStream);
          AState.Jobs[LIndex].BaseRevision := GetStr(LStream);
          AState.Jobs[LIndex].TargetRevision := GetStr(LStream);
          LJobModeByte := GetU8(LStream);
          if LJobModeByte > Ord(High(TStageMode)) then
          begin
            raise EReadError.Create('Invalid job mode in service state');
          end;
          AState.Jobs[LIndex].Mode := TStageMode(LJobModeByte);
          AState.Jobs[LIndex].EnableClouds := GetBool(LStream);
          LJobStatusByte := GetU8(LStream);
          if LJobStatusByte > Ord(High(TServiceJobStatus)) then
          begin
            raise EReadError.Create('Invalid job status in service state');
          end;
          AState.Jobs[LIndex].Status := TServiceJobStatus(LJobStatusByte);
          AState.Jobs[LIndex].Phase := GetStr(LStream);
          AState.Jobs[LIndex].ProgressDone := GetI64(LStream);
          AState.Jobs[LIndex].ProgressTotal := GetI64(LStream);
          AState.Jobs[LIndex].LearnMs := GetI64(LStream);
          AState.Jobs[LIndex].PersistMs := GetI64(LStream);
          AState.Jobs[LIndex].ValidateMs := GetI64(LStream);
          AState.Jobs[LIndex].PeakMemoryBytes := GetI64(LStream);
          AState.Jobs[LIndex].Stats := GetBuildStats(LStream);
          AState.Jobs[LIndex].ErrorMessage := GetStr(LStream);
          AState.Jobs[LIndex].CreatedUtc := GetI64(LStream);
          AState.Jobs[LIndex].FinishedUtc := GetI64(LStream);
        end;

        SetLength(AState.ReleaseAudit,
          GetCount(LStream, CMaxCollectionItems, 32));
        for LIndex := 0 to High(AState.ReleaseAudit) do
        begin
          AState.ReleaseAudit[LIndex].Utc := GetI64(LStream);
          AState.ReleaseAudit[LIndex].Actor := GetStr(LStream);
          AState.ReleaseAudit[LIndex].Action := GetStr(LStream);
          AState.ReleaseAudit[LIndex].ModelId := GetStr(LStream);
          AState.ReleaseAudit[LIndex].SourceRevision := GetStr(LStream);
          AState.ReleaseAudit[LIndex].TargetRevision := GetStr(LStream);
          AState.ReleaseAudit[LIndex].Result := GetStr(LStream);
          AState.ReleaseAudit[LIndex].Reason := GetStr(LStream);
        end;
      end;

      if LStream.Position <> LStream.Size then
      begin
        raise EReadError.Create('Trailing bytes in service state');
      end;
      Result := sssOk;
    except
      on LException: Exception do
      begin
        AState := Default(TStateData);
        AError := LException.Message;
        Result := sssDamaged;
      end;
    end;
  finally
    LStream.Free;
  end;
end;

function TMuseServiceStore.SaveStateUnlocked(const AState: TStateData;
  out AError: String): TServiceStoreStatus;
var
  LDigest: RawByteString;
  LFile: TFileStream;
  LGuid: TGuid;
  LIndex: Integer;
  LPayload: TBytes;
  LStream: TMemoryStream;
  LTempPath: String;
begin
  AError := '';
  LTempPath := '';
  if not ForceDirectories(NativePath(FServiceRoot)) then
  begin
    AError := 'Could not create service state directory';
    Exit(sssUnavailable);
  end;
  LStream := TMemoryStream.Create;
  try
    try
      LStream.WriteBuffer(CStoreMagic[1], 8);
      if (Length(AState.Accounts) > CMaxCollectionItems) or
        (Length(AState.Sessions) > CMaxCollectionItems) or
        (Length(AState.Models) > CMaxCollectionItems) or
        (Length(AState.Branches) > CMaxCollectionItems) or
        (Length(AState.Turns) > CMaxCollectionItems) or
        (Length(AState.Collections) > CMaxCollectionItems) or
        (Length(AState.Uploads) > CMaxCollectionItems) or
        (Length(AState.Selections) > CMaxCollectionItems) or
        (Length(AState.Jobs) > CMaxCollectionItems) or
        (Length(AState.ReleaseAudit) > CMaxCollectionItems) then
      begin
        AError := 'Service state collection limit reached';
        Exit(sssUnavailable);
      end;
      PutU32(LStream, ServiceStoreFormatVersion);
      PutU64(LStream, AState.NextAccountId);
      PutU64(LStream, AState.NextBranchSeq);
      PutU64(LStream, AState.NextTurnSeq);
      PutU64(LStream, AState.NextCollectionSeq);
      PutU64(LStream, AState.NextUploadSeq);
      PutU64(LStream, AState.NextSelectionSeq);
      PutU64(LStream, AState.NextJobSeq);

      PutU32(LStream, Cardinal(Length(AState.Accounts)));
      for LIndex := 0 to High(AState.Accounts) do
      begin
        PutU64(LStream, AState.Accounts[LIndex].Id);
        PutStr(LStream, AState.Accounts[LIndex].Username);
        PutU8(LStream, Byte(Ord(AState.Accounts[LIndex].Role)));
        PutBool(LStream, AState.Accounts[LIndex].Enabled);
        PutStr(LStream, AState.Accounts[LIndex].PasswordHash);
        PutU64(LStream, AState.Accounts[LIndex].SessionEpoch);
        PutI64(LStream, AState.Accounts[LIndex].CreatedUtc);
      end;

      PutU32(LStream, Cardinal(Length(AState.Sessions)));
      for LIndex := 0 to High(AState.Sessions) do
      begin
        PutStr(LStream, AState.Sessions[LIndex].TokenDigest);
        PutU64(LStream, AState.Sessions[LIndex].UserId);
        PutU64(LStream, AState.Sessions[LIndex].Epoch);
        PutBool(LStream, AState.Sessions[LIndex].Revoked);
        PutI64(LStream, AState.Sessions[LIndex].CreatedUtc);
      end;

      PutU32(LStream, Cardinal(Length(AState.Models)));
      for LIndex := 0 to High(AState.Models) do
      begin
        PutStr(LStream, AState.Models[LIndex].ModelId);
        PutStr(LStream, AState.Models[LIndex].ManagerRoot);
        PutStr(LStream, AState.Models[LIndex].ArgoRoot);
        PutStr(LStream, AState.Models[LIndex].DefaultRevision);
        PutI64(LStream, AState.Models[LIndex].RegisteredUtc);
      end;

      PutU32(LStream, Cardinal(Length(AState.Branches)));
      for LIndex := 0 to High(AState.Branches) do
      begin
        PutStr(LStream, AState.Branches[LIndex].BranchId);
        PutU64(LStream, AState.Branches[LIndex].OwnerUserId);
        PutStr(LStream, AState.Branches[LIndex].ModelId);
        PutStr(LStream, AState.Branches[LIndex].RevisionId);
        PutStr(LStream, AState.Branches[LIndex].TipTurnId);
        PutStr(LStream, AState.Branches[LIndex].Title);
        PutBool(LStream, AState.Branches[LIndex].Archived);
        PutBool(LStream, AState.Branches[LIndex].Deleted);
        PutStr(LStream, AState.Branches[LIndex].ParentBranchId);
        PutStr(LStream, AState.Branches[LIndex].ForkParentTurnId);
        PutI64(LStream, AState.Branches[LIndex].CreatedUtc);
        PutI64(LStream, AState.Branches[LIndex].UpdatedUtc);
      end;

      PutU32(LStream, Cardinal(Length(AState.Turns)));
      for LIndex := 0 to High(AState.Turns) do
      begin
        PutStr(LStream, AState.Turns[LIndex].TurnId);
        PutU64(LStream, AState.Turns[LIndex].OwnerUserId);
        PutStr(LStream, AState.Turns[LIndex].BranchId);
        PutStr(LStream, AState.Turns[LIndex].ParentTurnId);
        PutStr(LStream, AState.Turns[LIndex].RequestId);
        PutStr(LStream, AState.Turns[LIndex].RequestSignature);
        PutStr(LStream, AState.Turns[LIndex].ModelId);
        PutStr(LStream, AState.Turns[LIndex].RevisionId);
        PutRaw(LStream, AState.Turns[LIndex].PromptBytes);
        PutRaw(LStream, AState.Turns[LIndex].ReplyBytes);
        PutGraph(LStream, AState.Turns[LIndex].Graph);
        PutOptions(LStream, AState.Turns[LIndex].Options);
        PutContextDiag(LStream, AState.Turns[LIndex].Diagnostic);
        PutBool(LStream, AState.Turns[LIndex].HasSnapshot);
        PutBool(LStream, AState.Turns[LIndex].ImportedCheckpoint);
        PutI32(LStream, AState.Turns[LIndex].SnapshotVersion);
        PutStr(LStream, AState.Turns[LIndex].SnapshotRef);
        PutStr(LStream, AState.Turns[LIndex].ParentSnapshotRef);
        PutBytes(LStream, AState.Turns[LIndex].SnapshotBytes);
        PutI64(LStream, AState.Turns[LIndex].CreatedUtc);
      end;

      PutU32(LStream, Cardinal(Length(AState.Collections)));
      for LIndex := 0 to High(AState.Collections) do
      begin
        PutStr(LStream, AState.Collections[LIndex].CollectionId);
        PutStr(LStream, AState.Collections[LIndex].ModelId);
        PutStr(LStream, AState.Collections[LIndex].Name);
        PutSourceItems(LStream, AState.Collections[LIndex].Items);
        PutI64(LStream, AState.Collections[LIndex].CreatedUtc);
        PutI64(LStream, AState.Collections[LIndex].UpdatedUtc);
      end;

      PutU32(LStream, Cardinal(Length(AState.Uploads)));
      for LIndex := 0 to High(AState.Uploads) do
      begin
        PutStr(LStream, AState.Uploads[LIndex].UploadId);
        PutStr(LStream, AState.Uploads[LIndex].CollectionId);
        PutStr(LStream, AState.Uploads[LIndex].ModelId);
        PutStr(LStream, AState.Uploads[LIndex].DisplayName);
        PutStr(LStream, AState.Uploads[LIndex].ContributionId);
        PutI64(LStream, AState.Uploads[LIndex].ExpectedBytes);
        PutI64(LStream, AState.Uploads[LIndex].ReceivedBytes);
        PutBool(LStream, AState.Uploads[LIndex].ReservedForEval);
        PutBool(LStream, AState.Uploads[LIndex].Finalized);
        PutI64(LStream, AState.Uploads[LIndex].CreatedUtc);
      end;

      PutU32(LStream, Cardinal(Length(AState.Selections)));
      for LIndex := 0 to High(AState.Selections) do
      begin
        PutStr(LStream, AState.Selections[LIndex].SelectionId);
        PutStr(LStream, AState.Selections[LIndex].CollectionId);
        PutStr(LStream, AState.Selections[LIndex].ModelId);
        PutStr(LStream, AState.Selections[LIndex].BaseRevision);
        PutSourceItems(LStream, AState.Selections[LIndex].Items);
        PutI32(LStream, AState.Selections[LIndex].ExcludedReservedCount);
        PutI32(LStream, AState.Selections[LIndex].DuplicateCount);
        PutI64(LStream, AState.Selections[LIndex].TotalSelectedBytes);
        PutI64(LStream, AState.Selections[LIndex].CreatedUtc);
      end;

      PutU32(LStream, Cardinal(Length(AState.Jobs)));
      for LIndex := 0 to High(AState.Jobs) do
      begin
        PutStr(LStream, AState.Jobs[LIndex].JobId);
        PutStr(LStream, AState.Jobs[LIndex].RequestId);
        PutStr(LStream, AState.Jobs[LIndex].RequestSignature);
        PutU64(LStream, AState.Jobs[LIndex].RequesterUserId);
        PutStr(LStream, AState.Jobs[LIndex].RequesterUsername);
        PutStr(LStream, AState.Jobs[LIndex].ModelId);
        PutStr(LStream, AState.Jobs[LIndex].SelectionId);
        PutStr(LStream, AState.Jobs[LIndex].BaseRevision);
        PutStr(LStream, AState.Jobs[LIndex].TargetRevision);
        PutU8(LStream, Byte(Ord(AState.Jobs[LIndex].Mode)));
        PutBool(LStream, AState.Jobs[LIndex].EnableClouds);
        PutU8(LStream, Byte(Ord(AState.Jobs[LIndex].Status)));
        PutStr(LStream, AState.Jobs[LIndex].Phase);
        PutI64(LStream, AState.Jobs[LIndex].ProgressDone);
        PutI64(LStream, AState.Jobs[LIndex].ProgressTotal);
        PutI64(LStream, AState.Jobs[LIndex].LearnMs);
        PutI64(LStream, AState.Jobs[LIndex].PersistMs);
        PutI64(LStream, AState.Jobs[LIndex].ValidateMs);
        PutI64(LStream, AState.Jobs[LIndex].PeakMemoryBytes);
        PutBuildStats(LStream, AState.Jobs[LIndex].Stats);
        PutStr(LStream, AState.Jobs[LIndex].ErrorMessage);
        PutI64(LStream, AState.Jobs[LIndex].CreatedUtc);
        PutI64(LStream, AState.Jobs[LIndex].FinishedUtc);
      end;

      PutU32(LStream, Cardinal(Length(AState.ReleaseAudit)));
      for LIndex := 0 to High(AState.ReleaseAudit) do
      begin
        PutI64(LStream, AState.ReleaseAudit[LIndex].Utc);
        PutStr(LStream, AState.ReleaseAudit[LIndex].Actor);
        PutStr(LStream, AState.ReleaseAudit[LIndex].Action);
        PutStr(LStream, AState.ReleaseAudit[LIndex].ModelId);
        PutStr(LStream, AState.ReleaseAudit[LIndex].SourceRevision);
        PutStr(LStream, AState.ReleaseAudit[LIndex].TargetRevision);
        PutStr(LStream, AState.ReleaseAudit[LIndex].Result);
        PutStr(LStream, AState.ReleaseAudit[LIndex].Reason);
      end;

      if LStream.Size > CMaxStateBytes - CSha256HexBytes then
      begin
        AError := 'Service state size limit reached';
        Exit(sssUnavailable);
      end;
      SetLength(LPayload, LStream.Size);
      if LStream.Size > 0 then
      begin
        Move(LStream.Memory^, LPayload[0], LStream.Size);
      end;
      LDigest := RawByteString(ArgoSha256(LPayload));

      CreateGUID(LGuid);
      LTempPath := StatePath + '.tmp-' + GUIDToString(LGuid);
      LFile := TFileStream.Create(LTempPath, fmCreate);
      try
        if Length(LPayload) > 0 then
        begin
          LFile.WriteBuffer(LPayload[0], Length(LPayload));
        end;
        LFile.WriteBuffer(LDigest[1], Length(LDigest));
        if not FileFlush(LFile.Handle) then
        begin
          raise EWriteError.Create('Could not flush service state file');
        end;
      finally
        LFile.Free;
      end;
      if not ReplaceFileAtomic(LTempPath, StatePath) then
      begin
        raise EWriteError.Create('Could not atomically replace service state');
      end;
      LTempPath := '';
      Result := sssOk;
    except
      on Exception do
      begin
        if (LTempPath <> '') and FileExists(LTempPath) then
        begin
          SysUtils.DeleteFile(LTempPath);
        end;
        AError := 'Could not persist service state';
        Result := sssUnavailable;
      end;
    end;
  finally
    LStream.Free;
  end;
end;

function AcquireStoreLease(const ARoot, ALeasePath: String;
  const AMode: TLeaseMode; out ALease: TLifecycleLease;
  out AError: String): Boolean;
begin
  if not ForceDirectories(NativePath(ARoot)) then
  begin
    AError := 'Could not create service root directory';
    Exit(False);
  end;
  Result := AcquireLifecycleLease(ALeasePath, AMode, CLeaseTimeoutMs,
    ALease, AError);
end;

function TMuseServiceStore.BootstrapAdmin(const AUsername,
  APasswordHash: String; out AAccount: TServiceAccount;
  out AError: String): TServiceStoreStatus;
var
  LLease: TLifecycleLease;
  LState: TStateData;
begin
  AAccount := Default(TServiceAccount);
  AError := '';
  if (not IsArgoIdentifier(AUsername)) or (APasswordHash = '') then
  begin
    AError := 'Invalid bootstrap administrator username or password hash';
    Exit(sssInvalid);
  end;
  if not AcquireStoreLease(FServiceRoot, LeasePath, lmExclusive, LLease,
      AError) then
  begin
    Exit(sssUnavailable);
  end;
  try
    Result := LoadStateUnlocked(LState, AError);
    if Result <> sssOk then
    begin
      Exit;
    end;
    if Length(LState.Accounts) > 0 then
    begin
      AError := 'Administrator bootstrap has already been completed';
      Exit(sssConflict);
    end;
    AAccount.Id := LState.NextAccountId;
    Inc(LState.NextAccountId);
    AAccount.Username := AUsername;
    AAccount.Role := srAdmin;
    AAccount.Enabled := True;
    AAccount.PasswordHash := APasswordHash;
    AAccount.SessionEpoch := 1;
    AAccount.CreatedUtc := NowUtcSeconds;
    SetLength(LState.Accounts, 1);
    LState.Accounts[0] := AAccount;
    Result := SaveStateUnlocked(LState, AError);
  finally
    LLease.Free;
  end;
end;

function TMuseServiceStore.CreateAccount(const AUsername,
  APasswordHash: String; const ARole: TServiceRole;
  out AAccount: TServiceAccount; out AError: String): TServiceStoreStatus;
var
  LIndex: Integer;
  LLease: TLifecycleLease;
  LState: TStateData;
begin
  AAccount := Default(TServiceAccount);
  AError := '';
  if (not IsArgoIdentifier(AUsername)) or (APasswordHash = '') then
  begin
    AError := 'Invalid account username or password hash';
    Exit(sssInvalid);
  end;
  if not AcquireStoreLease(FServiceRoot, LeasePath, lmExclusive, LLease,
      AError) then
  begin
    Exit(sssUnavailable);
  end;
  try
    Result := LoadStateUnlocked(LState, AError);
    if Result <> sssOk then
    begin
      Exit;
    end;
    for LIndex := 0 to High(LState.Accounts) do
    begin
      if LState.Accounts[LIndex].Username = AUsername then
      begin
        AError := 'Account already exists';
        Exit(sssConflict);
      end;
    end;
    AAccount.Id := LState.NextAccountId;
    Inc(LState.NextAccountId);
    AAccount.Username := AUsername;
    AAccount.Role := ARole;
    AAccount.Enabled := True;
    AAccount.PasswordHash := APasswordHash;
    AAccount.SessionEpoch := 1;
    AAccount.CreatedUtc := NowUtcSeconds;
    SetLength(LState.Accounts, Length(LState.Accounts) + 1);
    LState.Accounts[High(LState.Accounts)] := AAccount;
    Result := SaveStateUnlocked(LState, AError);
  finally
    LLease.Free;
  end;
end;

function TMuseServiceStore.FindAccountByUsername(const AUsername: String;
  out AAccount: TServiceAccount; out AError: String): TServiceStoreStatus;
var
  LIndex: Integer;
  LLease: TLifecycleLease;
  LState: TStateData;
begin
  AAccount := Default(TServiceAccount);
  AError := '';
  if not AcquireStoreLease(FServiceRoot, LeasePath, lmShared, LLease,
      AError) then
  begin
    Exit(sssUnavailable);
  end;
  try
    Result := LoadStateUnlocked(LState, AError);
    if Result <> sssOk then
    begin
      Exit;
    end;
    for LIndex := 0 to High(LState.Accounts) do
    begin
      if LState.Accounts[LIndex].Username = AUsername then
      begin
        AAccount := LState.Accounts[LIndex];
        Exit(sssOk);
      end;
    end;
    AError := 'Account not found';
    Result := sssNotFound;
  finally
    LLease.Free;
  end;
end;

function TMuseServiceStore.FindAccountById(const AUserId: QWord;
  out AAccount: TServiceAccount; out AError: String): TServiceStoreStatus;
var
  LIndex: Integer;
  LLease: TLifecycleLease;
  LState: TStateData;
begin
  AAccount := Default(TServiceAccount);
  AError := '';
  if not AcquireStoreLease(FServiceRoot, LeasePath, lmShared, LLease,
      AError) then
  begin
    Exit(sssUnavailable);
  end;
  try
    Result := LoadStateUnlocked(LState, AError);
    if Result <> sssOk then
    begin
      Exit;
    end;
    for LIndex := 0 to High(LState.Accounts) do
    begin
      if LState.Accounts[LIndex].Id = AUserId then
      begin
        AAccount := LState.Accounts[LIndex];
        Exit(sssOk);
      end;
    end;
    AError := 'Account not found';
    Result := sssNotFound;
  finally
    LLease.Free;
  end;
end;

function TMuseServiceStore.ListAccounts(out AAccounts: TServiceAccounts;
  out AError: String): TServiceStoreStatus;
var
  LLease: TLifecycleLease;
  LState: TStateData;
begin
  AAccounts := nil;
  AError := '';
  if not AcquireStoreLease(FServiceRoot, LeasePath, lmShared, LLease,
      AError) then
  begin
    Exit(sssUnavailable);
  end;
  try
    Result := LoadStateUnlocked(LState, AError);
    if Result = sssOk then
    begin
      AAccounts := Copy(LState.Accounts);
    end;
  finally
    LLease.Free;
  end;
end;

function TMuseServiceStore.UpdateAccountPassword(const AUsername,
  ANewHash: String; out AAccount: TServiceAccount;
  out AError: String): TServiceStoreStatus;
var
  LIndex: Integer;
  LLease: TLifecycleLease;
  LState: TStateData;
begin
  AAccount := Default(TServiceAccount);
  AError := '';
  if ANewHash = '' then
  begin
    AError := 'New password hash must not be empty';
    Exit(sssInvalid);
  end;
  if not AcquireStoreLease(FServiceRoot, LeasePath, lmExclusive, LLease,
      AError) then
  begin
    Exit(sssUnavailable);
  end;
  try
    Result := LoadStateUnlocked(LState, AError);
    if Result <> sssOk then
    begin
      Exit;
    end;
    for LIndex := 0 to High(LState.Accounts) do
    begin
      if LState.Accounts[LIndex].Username = AUsername then
      begin
        LState.Accounts[LIndex].PasswordHash := ANewHash;
        Inc(LState.Accounts[LIndex].SessionEpoch);
        AAccount := LState.Accounts[LIndex];
        Exit(SaveStateUnlocked(LState, AError));
      end;
    end;
    AError := 'Account not found';
    Result := sssNotFound;
  finally
    LLease.Free;
  end;
end;

function TMuseServiceStore.UpdateAccountRole(const AUsername: String;
  const ANewRole: TServiceRole; out AAccount: TServiceAccount;
  out AError: String): TServiceStoreStatus;
var
  LIndex: Integer;
  LLease: TLifecycleLease;
  LState: TStateData;
begin
  AAccount := Default(TServiceAccount);
  AError := '';
  if not AcquireStoreLease(FServiceRoot, LeasePath, lmExclusive, LLease,
      AError) then
  begin
    Exit(sssUnavailable);
  end;
  try
    Result := LoadStateUnlocked(LState, AError);
    if Result <> sssOk then
    begin
      Exit;
    end;
    for LIndex := 0 to High(LState.Accounts) do
    begin
      if LState.Accounts[LIndex].Username = AUsername then
      begin
        LState.Accounts[LIndex].Role := ANewRole;
        Inc(LState.Accounts[LIndex].SessionEpoch);
        AAccount := LState.Accounts[LIndex];
        Exit(SaveStateUnlocked(LState, AError));
      end;
    end;
    AError := 'Account not found';
    Result := sssNotFound;
  finally
    LLease.Free;
  end;
end;

function TMuseServiceStore.UpdateAccountEnabled(const AUsername: String;
  const AEnabled: Boolean; out AAccount: TServiceAccount;
  out AError: String): TServiceStoreStatus;
var
  LIndex: Integer;
  LLease: TLifecycleLease;
  LState: TStateData;
begin
  AAccount := Default(TServiceAccount);
  AError := '';
  if not AcquireStoreLease(FServiceRoot, LeasePath, lmExclusive, LLease,
      AError) then
  begin
    Exit(sssUnavailable);
  end;
  try
    Result := LoadStateUnlocked(LState, AError);
    if Result <> sssOk then
    begin
      Exit;
    end;
    for LIndex := 0 to High(LState.Accounts) do
    begin
      if LState.Accounts[LIndex].Username = AUsername then
      begin
        LState.Accounts[LIndex].Enabled := AEnabled;
        Inc(LState.Accounts[LIndex].SessionEpoch);
        AAccount := LState.Accounts[LIndex];
        Exit(SaveStateUnlocked(LState, AError));
      end;
    end;
    AError := 'Account not found';
    Result := sssNotFound;
  finally
    LLease.Free;
  end;
end;

function TMuseServiceStore.CreateSession(const AUserId, AEpoch: QWord;
  const ATokenDigest: String; out AError: String): TServiceStoreStatus;
var
  LLease: TLifecycleLease;
  LSession: TServiceSession;
  LState: TStateData;
begin
  AError := '';
  if ATokenDigest = '' then
  begin
    AError := 'Session token digest must not be empty';
    Exit(sssInvalid);
  end;
  if not AcquireStoreLease(FServiceRoot, LeasePath, lmExclusive, LLease,
      AError) then
  begin
    Exit(sssUnavailable);
  end;
  try
    Result := LoadStateUnlocked(LState, AError);
    if Result <> sssOk then
    begin
      Exit;
    end;
    LSession.TokenDigest := ATokenDigest;
    LSession.UserId := AUserId;
    LSession.Epoch := AEpoch;
    LSession.Revoked := False;
    LSession.CreatedUtc := NowUtcSeconds;
    SetLength(LState.Sessions, Length(LState.Sessions) + 1);
    LState.Sessions[High(LState.Sessions)] := LSession;
    Result := SaveStateUnlocked(LState, AError);
  finally
    LLease.Free;
  end;
end;

function TMuseServiceStore.ValidateSession(const ATokenDigest: String;
  out AAccount: TServiceAccount; out AError: String): TServiceStoreStatus;
var
  LAccIdx: Integer;
  LIndex: Integer;
  LLease: TLifecycleLease;
  LState: TStateData;
begin
  AAccount := Default(TServiceAccount);
  AError := '';
  if ATokenDigest = '' then
  begin
    AError := 'Missing session token';
    Exit(sssNotFound);
  end;
  if not AcquireStoreLease(FServiceRoot, LeasePath, lmShared, LLease,
      AError) then
  begin
    Exit(sssUnavailable);
  end;
  try
    Result := LoadStateUnlocked(LState, AError);
    if Result <> sssOk then
    begin
      Exit;
    end;
    for LIndex := 0 to High(LState.Sessions) do
    begin
      if LState.Sessions[LIndex].TokenDigest = ATokenDigest then
      begin
        if LState.Sessions[LIndex].Revoked then
        begin
          AError := 'Session has been signed out';
          Exit(sssNotFound);
        end;
        for LAccIdx := 0 to High(LState.Accounts) do
        begin
          if LState.Accounts[LAccIdx].Id = LState.Sessions[LIndex].UserId then
          begin
            if (not LState.Accounts[LAccIdx].Enabled) or
                (LState.Accounts[LAccIdx].SessionEpoch <>
                LState.Sessions[LIndex].Epoch) then
            begin
              AError := 'Session is no longer valid';
              Exit(sssNotFound);
            end;
            AAccount := LState.Accounts[LAccIdx];
            Exit(sssOk);
          end;
        end;
        AError := 'Session account not found';
        Exit(sssNotFound);
      end;
    end;
    AError := 'Session not found';
    Result := sssNotFound;
  finally
    LLease.Free;
  end;
end;

function TMuseServiceStore.RevokeSession(const ATokenDigest: String;
  out AError: String): TServiceStoreStatus;
var
  LIndex: Integer;
  LLease: TLifecycleLease;
  LState: TStateData;
begin
  AError := '';
  if ATokenDigest = '' then
  begin
    AError := 'Missing session token';
    Exit(sssNotFound);
  end;
  if not AcquireStoreLease(FServiceRoot, LeasePath, lmExclusive, LLease,
      AError) then
  begin
    Exit(sssUnavailable);
  end;
  try
    Result := LoadStateUnlocked(LState, AError);
    if Result <> sssOk then
    begin
      Exit;
    end;
    for LIndex := 0 to High(LState.Sessions) do
    begin
      if LState.Sessions[LIndex].TokenDigest = ATokenDigest then
      begin
        LState.Sessions[LIndex].Revoked := True;
        Exit(SaveStateUnlocked(LState, AError));
      end;
    end;
    AError := 'Session not found';
    Result := sssNotFound;
  finally
    LLease.Free;
  end;
end;

function TMuseServiceStore.RegisterModel(const AModelId, AManagerRoot,
  AArgoRoot: String; out AError: String): TServiceStoreStatus;
var
  LIndex: Integer;
  LLease: TLifecycleLease;
  LModel: TServiceModel;
  LState: TStateData;
begin
  AError := '';
  if (not IsArgoIdentifier(AModelId)) or (Trim(AArgoRoot) = '') then
  begin
    AError := 'Invalid model registration parameters';
    Exit(sssInvalid);
  end;
  if not AcquireStoreLease(FServiceRoot, LeasePath, lmExclusive, LLease,
      AError) then
  begin
    Exit(sssUnavailable);
  end;
  try
    Result := LoadStateUnlocked(LState, AError);
    if Result <> sssOk then
    begin
      Exit;
    end;
    for LIndex := 0 to High(LState.Models) do
    begin
      if LState.Models[LIndex].ModelId = AModelId then
      begin
        AError := 'Model is already registered';
        Exit(sssConflict);
      end;
    end;
    LModel.ModelId := AModelId;
    if Trim(AManagerRoot) <> '' then
    begin
      LModel.ManagerRoot := ExpandFileName(AManagerRoot);
    end
    else
    begin
      LModel.ManagerRoot := ExpandFileName(AArgoRoot);
    end;
    LModel.ArgoRoot := ExpandFileName(AArgoRoot);
    LModel.RegisteredUtc := NowUtcSeconds;
    SetLength(LState.Models, Length(LState.Models) + 1);
    LState.Models[High(LState.Models)] := LModel;
    Result := SaveStateUnlocked(LState, AError);
  finally
    LLease.Free;
  end;
end;

function TMuseServiceStore.FindModel(const AModelId: String;
  out AModel: TServiceModel; out AError: String): TServiceStoreStatus;
var
  LIndex: Integer;
  LLease: TLifecycleLease;
  LState: TStateData;
begin
  AModel := Default(TServiceModel);
  AError := '';
  if not AcquireStoreLease(FServiceRoot, LeasePath, lmShared, LLease,
      AError) then
  begin
    Exit(sssUnavailable);
  end;
  try
    Result := LoadStateUnlocked(LState, AError);
    if Result <> sssOk then
    begin
      Exit;
    end;
    for LIndex := 0 to High(LState.Models) do
    begin
      if LState.Models[LIndex].ModelId = AModelId then
      begin
        AModel := LState.Models[LIndex];
        Exit(sssOk);
      end;
    end;
    AError := 'Model not found';
    Result := sssNotFound;
  finally
    LLease.Free;
  end;
end;

function TMuseServiceStore.ListModels(out AModels: TServiceModels;
  out AError: String): TServiceStoreStatus;
var
  LLease: TLifecycleLease;
  LState: TStateData;
begin
  AModels := nil;
  AError := '';
  if not AcquireStoreLease(FServiceRoot, LeasePath, lmShared, LLease,
      AError) then
  begin
    Exit(sssUnavailable);
  end;
  try
    Result := LoadStateUnlocked(LState, AError);
    if Result = sssOk then
    begin
      AModels := Copy(LState.Models);
    end;
  finally
    LLease.Free;
  end;
end;

function FindTurnIndexById(const ATurns: TServiceTurns;
  const AOwnerUserId: QWord; const ATurnId: String): Integer;
var
  LIndex: Integer;
begin
  for LIndex := High(ATurns) downto 0 do
  begin
    if (ATurns[LIndex].TurnId = ATurnId) and
        (ATurns[LIndex].OwnerUserId = AOwnerUserId) then
    begin
      Exit(LIndex);
    end;
  end;
  Result := -1;
end;

function CollectBranchLineageIndices(const ATurns: TServiceTurns;
  const AOwnerUserId: QWord; const ATipTurnId: String): TIndexArray;
var
  LCur: String;
  LIdx: Integer;
  LLeft: Integer;
  LRight: Integer;
  LSeen: Integer;
  LSwap: Integer;
begin
  Result := nil;
  LCur := ATipTurnId;
  while LCur <> '' do
  begin
    LIdx := FindTurnIndexById(ATurns, AOwnerUserId, LCur);
    if LIdx < 0 then
    begin
      Break;
    end;
    for LSeen := 0 to High(Result) do
    begin
      if Result[LSeen] = LIdx then
      begin
        LIdx := -1;
        Break;
      end;
    end;
    if LIdx < 0 then
    begin
      Break;
    end;
    SetLength(Result, Length(Result) + 1);
    Result[High(Result)] := LIdx;
    LCur := ATurns[LIdx].ParentTurnId;
  end;
  LLeft := 0;
  LRight := High(Result);
  while LLeft < LRight do
  begin
    LSwap := Result[LLeft];
    Result[LLeft] := Result[LRight];
    Result[LRight] := LSwap;
    Inc(LLeft);
    Dec(LRight);
  end;
end;

function IsBranchActiveOwned(const ABranches: TServiceBranches;
  const AOwnerUserId: QWord; const ABranchId: String): Boolean;
var
  LIndex: Integer;
begin
  for LIndex := 0 to High(ABranches) do
  begin
    if (ABranches[LIndex].BranchId = ABranchId) and
        (ABranches[LIndex].OwnerUserId = AOwnerUserId) then
    begin
      Exit(not ABranches[LIndex].Deleted);
    end;
  end;
  Result := False;
end;

function IsTurnReachableOwned(const ABranches: TServiceBranches;
  const ATurns: TServiceTurns; const AOwnerUserId: QWord;
  const ATurnIndex: Integer): Boolean;
var
  LBranchIdx: Integer;
  LLineage: TIndexArray;
  LStep: Integer;
begin
  if (ATurnIndex < 0) or (ATurnIndex > High(ATurns)) or
      (ATurns[ATurnIndex].OwnerUserId <> AOwnerUserId) then
  begin
    Exit(False);
  end;
  if IsBranchActiveOwned(ABranches, AOwnerUserId,
      ATurns[ATurnIndex].BranchId) then
  begin
    Exit(True);
  end;
  for LBranchIdx := 0 to High(ABranches) do
  begin
    if (ABranches[LBranchIdx].OwnerUserId <> AOwnerUserId) or
        ABranches[LBranchIdx].Deleted or
        (ABranches[LBranchIdx].TipTurnId = '') then
    begin
      Continue;
    end;
    LLineage := CollectBranchLineageIndices(ATurns, AOwnerUserId,
      ABranches[LBranchIdx].TipTurnId);
    for LStep := 0 to High(LLineage) do
    begin
      if LLineage[LStep] = ATurnIndex then
      begin
        Exit(True);
      end;
    end;
  end;
  Result := False;
end;

function FoldAsciiByte(const AByte: Byte): Byte; inline;
begin
  if (AByte >= Ord('A')) and (AByte <= Ord('Z')) then
  begin
    Result := AByte + 32;
  end
  else
  begin
    Result := AByte;
  end;
end;

function RawContainsCaseInsensitive(const AHaystack,
  ANeedle: RawByteString): Boolean;
var
  LHayLen: Integer;
  LIndex: Integer;
  LMatch: Boolean;
  LNeedleLen: Integer;
  LPos: Integer;
begin
  LNeedleLen := Length(ANeedle);
  if LNeedleLen = 0 then
  begin
    Exit(True);
  end;
  LHayLen := Length(AHaystack);
  if LNeedleLen > LHayLen then
  begin
    Exit(False);
  end;
  for LPos := 1 to LHayLen - LNeedleLen + 1 do
  begin
    LMatch := True;
    for LIndex := 0 to LNeedleLen - 1 do
    begin
      if FoldAsciiByte(Byte(AHaystack[LPos + LIndex])) <>
          FoldAsciiByte(Byte(ANeedle[1 + LIndex])) then
      begin
        LMatch := False;
        Break;
      end;
    end;
    if LMatch then
    begin
      Exit(True);
    end;
  end;
  Result := False;
end;

function TMuseServiceStore.CreateBranch(const AOwnerUserId: QWord;
  const AModelId, ARevisionId: String; out ABranch: TServiceBranch;
  out AError: String): TServiceStoreStatus;
var
  LLease: TLifecycleLease;
  LNow: Int64;
  LState: TStateData;
begin
  ABranch := Default(TServiceBranch);
  AError := '';
  if (AOwnerUserId = 0) or (not IsArgoIdentifier(AModelId)) or
      (not IsArgoIdentifier(ARevisionId)) then
  begin
    AError := 'Invalid branch creation parameters';
    Exit(sssInvalid);
  end;
  if not AcquireStoreLease(FServiceRoot, LeasePath, lmExclusive, LLease,
      AError) then
  begin
    Exit(sssUnavailable);
  end;
  try
    Result := LoadStateUnlocked(LState, AError);
    if Result <> sssOk then
    begin
      Exit;
    end;
    LNow := NowUtcSeconds;
    ABranch.BranchId := Format('branch_%u', [LState.NextBranchSeq]);
    Inc(LState.NextBranchSeq);
    ABranch.OwnerUserId := AOwnerUserId;
    ABranch.ModelId := AModelId;
    ABranch.RevisionId := ARevisionId;
    ABranch.TipTurnId := '';
    ABranch.Title := '';
    ABranch.Archived := False;
    ABranch.Deleted := False;
    ABranch.ParentBranchId := '';
    ABranch.ForkParentTurnId := '';
    ABranch.CreatedUtc := LNow;
    ABranch.UpdatedUtc := LNow;
    SetLength(LState.Branches, Length(LState.Branches) + 1);
    LState.Branches[High(LState.Branches)] := ABranch;
    Result := SaveStateUnlocked(LState, AError);
  finally
    LLease.Free;
  end;
end;

function TMuseServiceStore.FindBranchOwned(const AOwnerUserId: QWord;
  const ABranchId: String; out ABranch: TServiceBranch;
  out AError: String): TServiceStoreStatus;
var
  LIndex: Integer;
  LLease: TLifecycleLease;
  LState: TStateData;
begin
  ABranch := Default(TServiceBranch);
  AError := '';
  if not AcquireStoreLease(FServiceRoot, LeasePath, lmShared, LLease,
      AError) then
  begin
    Exit(sssUnavailable);
  end;
  try
    Result := LoadStateUnlocked(LState, AError);
    if Result <> sssOk then
    begin
      Exit;
    end;
    for LIndex := 0 to High(LState.Branches) do
    begin
      if (LState.Branches[LIndex].BranchId = ABranchId) and
          (LState.Branches[LIndex].OwnerUserId = AOwnerUserId) and
          (not LState.Branches[LIndex].Deleted) then
      begin
        ABranch := LState.Branches[LIndex];
        Exit(sssOk);
      end;
    end;
    AError := 'Resource is not accessible for this account';
    Result := sssNotFound;
  finally
    LLease.Free;
  end;
end;

function TMuseServiceStore.ListBranchesOwned(const AOwnerUserId: QWord;
  out ABranches: TServiceBranches; out AError: String): TServiceStoreStatus;
var
  LCount: Integer;
  LIndex: Integer;
  LLease: TLifecycleLease;
  LState: TStateData;
begin
  ABranches := nil;
  AError := '';
  if not AcquireStoreLease(FServiceRoot, LeasePath, lmShared, LLease,
      AError) then
  begin
    Exit(sssUnavailable);
  end;
  try
    Result := LoadStateUnlocked(LState, AError);
    if Result <> sssOk then
    begin
      Exit;
    end;
    LCount := 0;
    for LIndex := 0 to High(LState.Branches) do
    begin
      if (LState.Branches[LIndex].OwnerUserId = AOwnerUserId) and
          (not LState.Branches[LIndex].Deleted) then
      begin
        SetLength(ABranches, LCount + 1);
        ABranches[LCount] := LState.Branches[LIndex];
        Inc(LCount);
      end;
    end;
    Result := sssOk;
  finally
    LLease.Free;
  end;
end;

function TMuseServiceStore.FindTurnOwned(const AOwnerUserId: QWord;
  const ATurnId: String; out ATurn: TServiceTurn;
  out AError: String): TServiceStoreStatus;
var
  LIndex: Integer;
  LLease: TLifecycleLease;
  LState: TStateData;
begin
  ATurn := Default(TServiceTurn);
  AError := '';
  if not AcquireStoreLease(FServiceRoot, LeasePath, lmShared, LLease,
      AError) then
  begin
    Exit(sssUnavailable);
  end;
  try
    Result := LoadStateUnlocked(LState, AError);
    if Result <> sssOk then
    begin
      Exit;
    end;
    for LIndex := High(LState.Turns) downto 0 do
    begin
      if (LState.Turns[LIndex].TurnId = ATurnId) and
          (LState.Turns[LIndex].OwnerUserId = AOwnerUserId) then
      begin
        if IsTurnReachableOwned(LState.Branches, LState.Turns,
            AOwnerUserId, LIndex) then
        begin
          ATurn := CopyServiceTurn(LState.Turns[LIndex]);
          Exit(sssOk);
        end;
        Break;
      end;
    end;
    AError := 'Resource is not accessible for this account';
    Result := sssNotFound;
  finally
    LLease.Free;
  end;
end;

function TMuseServiceStore.FindTurnBySnapshotRefOwned(
  const AOwnerUserId: QWord; const ASnapshotRef: String;
  out ATurn: TServiceTurn; out AError: String): TServiceStoreStatus;
var
  LIndex: Integer;
  LLease: TLifecycleLease;
  LState: TStateData;
begin
  ATurn := Default(TServiceTurn);
  AError := '';
  if ASnapshotRef = '' then
  begin
    AError := 'Resource is not accessible for this account';
    Exit(sssNotFound);
  end;
  if not AcquireStoreLease(FServiceRoot, LeasePath, lmShared, LLease,
      AError) then
  begin
    Exit(sssUnavailable);
  end;
  try
    Result := LoadStateUnlocked(LState, AError);
    if Result <> sssOk then
    begin
      Exit;
    end;
    for LIndex := High(LState.Turns) downto 0 do
    begin
      if (LState.Turns[LIndex].OwnerUserId = AOwnerUserId) and
          (LState.Turns[LIndex].SnapshotRef = ASnapshotRef) and
          IsTurnReachableOwned(LState.Branches, LState.Turns,
          AOwnerUserId, LIndex) then
      begin
        ATurn := CopyServiceTurn(LState.Turns[LIndex]);
        Exit(sssOk);
      end;
    end;
    AError := 'Resource is not accessible for this account';
    Result := sssNotFound;
  finally
    LLease.Free;
  end;
end;

function CheckReplay(const AExisting: TServiceTurn; const ASignature: String;
  out AError: String): TServiceStoreStatus;
begin
  { Version 1 omitted the operation and original branch selectors. Replaying
    such a key cannot distinguish an empty prompt from a graph rebind. }
  if AExisting.RequestSignature = '' then
  begin
    AError := 'Legacy request ID already committed. Read the saved turn';
    Exit(sssConflict);
  end;
  if AExisting.RequestSignature <> ASignature then
  begin
    AError := 'Request ID was already used with different parameters';
    Exit(sssConflict);
  end;
  AError := '';
  Result := sssOk;
end;

function TMuseServiceStore.FindTurnByRequestIdOwned(const AOwnerUserId: QWord;
  const ARequestId, ASignature: String;
  out ATurn: TServiceTurn; out AError: String): TServiceStoreStatus;
var
  LIndex: Integer;
  LLease: TLifecycleLease;
  LState: TStateData;
begin
  ATurn := Default(TServiceTurn);
  AError := '';
  if ARequestId = '' then
  begin
    Exit(sssNotFound);
  end;
  if not AcquireStoreLease(FServiceRoot, LeasePath, lmShared, LLease,
      AError) then
  begin
    Exit(sssUnavailable);
  end;
  try
    Result := LoadStateUnlocked(LState, AError);
    if Result <> sssOk then
    begin
      Exit;
    end;
    for LIndex := High(LState.Turns) downto 0 do
    begin
      if (LState.Turns[LIndex].OwnerUserId = AOwnerUserId) and
          (LState.Turns[LIndex].RequestId = ARequestId) then
      begin
        if not IsBranchActiveOwned(LState.Branches, AOwnerUserId,
            LState.Turns[LIndex].BranchId) then
        begin
          AError := 'Request ID belongs to a deleted conversation';
          Exit(sssConflict);
        end;
        Result := CheckReplay(LState.Turns[LIndex], ASignature, AError);
        if Result = sssOk then
        begin
          ATurn := CopyServiceTurn(LState.Turns[LIndex]);
        end;
        Exit;
      end;
    end;
    Result := sssNotFound;
  finally
    LLease.Free;
  end;
end;

function TMuseServiceStore.ListBranchTurnsOwned(const AOwnerUserId: QWord;
  const ABranchId: String; out ATurns: TServiceTurns;
  out AError: String): TServiceStoreStatus;
var
  LTotal: Integer;
begin
  Result := ListBranchTurnsPagedOwned(AOwnerUserId, ABranchId, 0, 0,
    ATurns, LTotal, AError);
end;

function TMuseServiceStore.ListBranchTurnsPagedOwned(const AOwnerUserId: QWord;
  const ABranchId: String; const AOffset, ALimit: Integer;
  out ATurns: TServiceTurns; out ATotal: Integer;
  out AError: String): TServiceStoreStatus;
var
  LBranchIndex: Integer;
  LCount: Integer;
  LIndex: Integer;
  LLease: TLifecycleLease;
  LLineage: TIndexArray;
  LState: TStateData;
begin
  ATurns := nil;
  ATotal := 0;
  AError := '';
  if (AOffset < 0) or (ALimit < 0) then
  begin
    AError := 'Pagination offset and limit must be nonnegative';
    Exit(sssInvalid);
  end;
  if not AcquireStoreLease(FServiceRoot, LeasePath, lmShared, LLease,
      AError) then
  begin
    Exit(sssUnavailable);
  end;
  try
    Result := LoadStateUnlocked(LState, AError);
    if Result <> sssOk then
    begin
      Exit;
    end;
    LBranchIndex := -1;
    for LIndex := 0 to High(LState.Branches) do
    begin
      if (LState.Branches[LIndex].BranchId = ABranchId) and
          (LState.Branches[LIndex].OwnerUserId = AOwnerUserId) and
          (not LState.Branches[LIndex].Deleted) then
      begin
        LBranchIndex := LIndex;
        Break;
      end;
    end;
    if LBranchIndex < 0 then
    begin
      AError := 'Resource is not accessible for this account';
      Exit(sssNotFound);
    end;
    LLineage := CollectBranchLineageIndices(LState.Turns, AOwnerUserId,
      LState.Branches[LBranchIndex].TipTurnId);
    ATotal := Length(LLineage);
    if AOffset >= ATotal then
    begin
      Exit(sssOk);
    end;
    LCount := ATotal - AOffset;
    if (ALimit > 0) and (ALimit < LCount) then
    begin
      LCount := ALimit;
    end;
    SetLength(ATurns, LCount);
    for LIndex := 0 to LCount - 1 do
    begin
      ATurns[LIndex] := CopyServiceTurn(LState.Turns[LLineage[AOffset + LIndex]]);
    end;
    Result := sssOk;
  finally
    LLease.Free;
  end;
end;

function TMuseServiceStore.RenameBranchOwned(const AOwnerUserId: QWord;
  const ABranchId, ATitle: String; out ABranch: TServiceBranch;
  out AError: String): TServiceStoreStatus;
var
  LIndex: Integer;
  LLease: TLifecycleLease;
  LState: TStateData;
begin
  ABranch := Default(TServiceBranch);
  AError := '';
  if not AcquireStoreLease(FServiceRoot, LeasePath, lmExclusive, LLease,
      AError) then
  begin
    Exit(sssUnavailable);
  end;
  try
    Result := LoadStateUnlocked(LState, AError);
    if Result <> sssOk then
    begin
      Exit;
    end;
    for LIndex := 0 to High(LState.Branches) do
    begin
      if (LState.Branches[LIndex].BranchId = ABranchId) and
          (LState.Branches[LIndex].OwnerUserId = AOwnerUserId) and
          (not LState.Branches[LIndex].Deleted) then
      begin
        LState.Branches[LIndex].Title := ATitle;
        LState.Branches[LIndex].UpdatedUtc := NowUtcSeconds;
        ABranch := LState.Branches[LIndex];
        Exit(SaveStateUnlocked(LState, AError));
      end;
    end;
    AError := 'Resource is not accessible for this account';
    Result := sssNotFound;
  finally
    LLease.Free;
  end;
end;

function TMuseServiceStore.ArchiveBranchOwned(const AOwnerUserId: QWord;
  const ABranchId: String; const AArchived: Boolean;
  out ABranch: TServiceBranch; out AError: String): TServiceStoreStatus;
var
  LIndex: Integer;
  LLease: TLifecycleLease;
  LState: TStateData;
begin
  ABranch := Default(TServiceBranch);
  AError := '';
  if not AcquireStoreLease(FServiceRoot, LeasePath, lmExclusive, LLease,
      AError) then
  begin
    Exit(sssUnavailable);
  end;
  try
    Result := LoadStateUnlocked(LState, AError);
    if Result <> sssOk then
    begin
      Exit;
    end;
    for LIndex := 0 to High(LState.Branches) do
    begin
      if (LState.Branches[LIndex].BranchId = ABranchId) and
          (LState.Branches[LIndex].OwnerUserId = AOwnerUserId) and
          (not LState.Branches[LIndex].Deleted) then
      begin
        LState.Branches[LIndex].Archived := AArchived;
        LState.Branches[LIndex].UpdatedUtc := NowUtcSeconds;
        ABranch := LState.Branches[LIndex];
        Exit(SaveStateUnlocked(LState, AError));
      end;
    end;
    AError := 'Resource is not accessible for this account';
    Result := sssNotFound;
  finally
    LLease.Free;
  end;
end;

function TMuseServiceStore.DeleteBranchOwned(const AOwnerUserId: QWord;
  const ABranchId: String; out AError: String): TServiceStoreStatus;
var
  LIndex: Integer;
  LLease: TLifecycleLease;
  LState: TStateData;
begin
  AError := '';
  if not AcquireStoreLease(FServiceRoot, LeasePath, lmExclusive, LLease,
      AError) then
  begin
    Exit(sssUnavailable);
  end;
  try
    Result := LoadStateUnlocked(LState, AError);
    if Result <> sssOk then
    begin
      Exit;
    end;
    for LIndex := 0 to High(LState.Branches) do
    begin
      if (LState.Branches[LIndex].BranchId = ABranchId) and
          (LState.Branches[LIndex].OwnerUserId = AOwnerUserId) and
          (not LState.Branches[LIndex].Deleted) then
      begin
        LState.Branches[LIndex].Deleted := True;
        LState.Branches[LIndex].UpdatedUtc := NowUtcSeconds;
        Exit(SaveStateUnlocked(LState, AError));
      end;
    end;
    AError := 'Resource is not accessible for this account';
    Result := sssNotFound;
  finally
    LLease.Free;
  end;
end;

function TMuseServiceStore.SearchBranchesOwned(const AOwnerUserId: QWord;
  const AQuery: String; const AIncludeArchived: Boolean;
  out ABranches: TServiceBranches; out AError: String): TServiceStoreStatus;
var
  LBranchIdx: Integer;
  LCount: Integer;
  LLease: TLifecycleLease;
  LLineage: TIndexArray;
  LMatched: Boolean;
  LNeedle: RawByteString;
  LState: TStateData;
  LStep: Integer;
  LTurnIdx: Integer;
begin
  ABranches := nil;
  AError := '';
  if not AcquireStoreLease(FServiceRoot, LeasePath, lmShared, LLease,
      AError) then
  begin
    Exit(sssUnavailable);
  end;
  try
    Result := LoadStateUnlocked(LState, AError);
    if Result <> sssOk then
    begin
      Exit;
    end;
    LNeedle := UTF8Encode(AQuery);
    LCount := 0;
    for LBranchIdx := 0 to High(LState.Branches) do
    begin
      if (LState.Branches[LBranchIdx].OwnerUserId <> AOwnerUserId) or
          LState.Branches[LBranchIdx].Deleted then
      begin
        Continue;
      end;
      if (not AIncludeArchived) and LState.Branches[LBranchIdx].Archived then
      begin
        Continue;
      end;
      LMatched := Length(LNeedle) = 0;
      if (not LMatched) and RawContainsCaseInsensitive(
          UTF8Encode(LState.Branches[LBranchIdx].Title), LNeedle) then
      begin
        LMatched := True;
      end;
      if not LMatched then
      begin
        LLineage := CollectBranchLineageIndices(LState.Turns, AOwnerUserId,
          LState.Branches[LBranchIdx].TipTurnId);
        for LStep := 0 to High(LLineage) do
        begin
          LTurnIdx := LLineage[LStep];
          if RawContainsCaseInsensitive(LState.Turns[LTurnIdx].PromptBytes,
              LNeedle) or
              RawContainsCaseInsensitive(LState.Turns[LTurnIdx].ReplyBytes,
              LNeedle) then
          begin
            LMatched := True;
            Break;
          end;
        end;
      end;
      if LMatched then
      begin
        SetLength(ABranches, LCount + 1);
        ABranches[LCount] := LState.Branches[LBranchIdx];
        Inc(LCount);
      end;
    end;
    Result := sssOk;
  finally
    LLease.Free;
  end;
end;

function TMuseServiceStore.IsTurnInBranchLineageOwned(
  const AOwnerUserId: QWord; const ABranchId, ATurnId: String;
  out AInLineage: Boolean; out AError: String): TServiceStoreStatus;
var
  LBranchIdx: Integer;
  LIndex: Integer;
  LLease: TLifecycleLease;
  LLineage: TIndexArray;
  LState: TStateData;
begin
  AInLineage := False;
  AError := '';
  if not AcquireStoreLease(FServiceRoot, LeasePath, lmShared, LLease,
      AError) then
  begin
    Exit(sssUnavailable);
  end;
  try
    Result := LoadStateUnlocked(LState, AError);
    if Result <> sssOk then
    begin
      Exit;
    end;
    LBranchIdx := -1;
    for LIndex := 0 to High(LState.Branches) do
    begin
      if (LState.Branches[LIndex].BranchId = ABranchId) and
          (LState.Branches[LIndex].OwnerUserId = AOwnerUserId) and
          (not LState.Branches[LIndex].Deleted) then
      begin
        LBranchIdx := LIndex;
        Break;
      end;
    end;
    if LBranchIdx < 0 then
    begin
      AError := 'Resource is not accessible for this account';
      Exit(sssNotFound);
    end;
    LLineage := CollectBranchLineageIndices(LState.Turns, AOwnerUserId,
      LState.Branches[LBranchIdx].TipTurnId);
    for LIndex := 0 to High(LLineage) do
    begin
      if LState.Turns[LLineage[LIndex]].TurnId = ATurnId then
      begin
        AInLineage := True;
        Break;
      end;
    end;
    Result := sssOk;
  finally
    LLease.Free;
  end;
end;

function TMuseServiceStore.CommitTurn(var ATurn: TServiceTurn;
  const AAutoCreateBranch: Boolean; out ABranch: TServiceBranch;
  out AAlreadyCommitted: Boolean; out AExistingTurn: TServiceTurn;
  out AError: String): TServiceStoreStatus;
var
  LBranchIndex: Integer;
  LIndex: Integer;
  LLease: TLifecycleLease;
  LNow: Int64;
  LParentBranchId: String;
  LParentIdx: Integer;
  LState: TStateData;
begin
  ABranch := Default(TServiceBranch);
  AAlreadyCommitted := False;
  AExistingTurn := Default(TServiceTurn);
  AError := '';
  if ATurn.OwnerUserId = 0 then
  begin
    AError := 'Turn requires a valid owner';
    Exit(sssInvalid);
  end;
  if not AcquireStoreLease(FServiceRoot, LeasePath, lmExclusive, LLease,
      AError) then
  begin
    Exit(sssUnavailable);
  end;
  try
    Result := LoadStateUnlocked(LState, AError);
    if Result <> sssOk then
    begin
      Exit;
    end;
    LBranchIndex := -1;
    if ATurn.BranchId <> '' then
    begin
      for LIndex := 0 to High(LState.Branches) do
      begin
        if (LState.Branches[LIndex].BranchId = ATurn.BranchId) and
            (LState.Branches[LIndex].OwnerUserId = ATurn.OwnerUserId) and
            (not LState.Branches[LIndex].Deleted) then
        begin
          LBranchIndex := LIndex;
          Break;
        end;
      end;
      if LBranchIndex < 0 then
      begin
        AError := 'Resource is not accessible for this account';
        Exit(sssNotFound);
      end;
    end
    else if not AAutoCreateBranch then
    begin
      AError := 'Branch ID is required';
      Exit(sssInvalid);
    end;

    LParentBranchId := '';
    if ATurn.ParentTurnId <> '' then
    begin
      LParentIdx := FindTurnIndexById(LState.Turns, ATurn.OwnerUserId,
        ATurn.ParentTurnId);
      if (LParentIdx < 0) or
          (not IsTurnReachableOwned(LState.Branches, LState.Turns,
          ATurn.OwnerUserId, LParentIdx)) then
      begin
        AError := 'Resource is not accessible for this account';
        Exit(sssNotFound);
      end;
      if LState.Turns[LParentIdx].SnapshotRef <> ATurn.ParentSnapshotRef then
      begin
        AError := 'Checkpoint lineage does not match the selected parent';
        Exit(sssConflict);
      end;
      LParentBranchId := LState.Turns[LParentIdx].BranchId;
    end;

    if ATurn.RequestId <> '' then
    begin
      for LIndex := High(LState.Turns) downto 0 do
      begin
        if (LState.Turns[LIndex].OwnerUserId = ATurn.OwnerUserId) and
            (LState.Turns[LIndex].RequestId = ATurn.RequestId) then
        begin
          if not IsBranchActiveOwned(LState.Branches, ATurn.OwnerUserId,
              LState.Turns[LIndex].BranchId) then
          begin
            AError := 'Request ID belongs to a deleted conversation';
            Exit(sssConflict);
          end;
          Result := CheckReplay(LState.Turns[LIndex], ATurn.RequestSignature,
            AError);
          if Result <> sssOk then
          begin
            Exit;
          end;
          AAlreadyCommitted := True;
          AExistingTurn := CopyServiceTurn(LState.Turns[LIndex]);
          for LBranchIndex := 0 to High(LState.Branches) do
          begin
            if LState.Branches[LBranchIndex].BranchId =
                AExistingTurn.BranchId then
            begin
              ABranch := LState.Branches[LBranchIndex];
              Break;
            end;
          end;
          Exit(sssOk);
        end;
      end;
    end;

    { Replay wins over an intervening tip change. A new child can only
      extend the observed tip or start a separate branch. }
    if (LBranchIndex >= 0) and
        (LState.Branches[LBranchIndex].TipTurnId <> ATurn.ParentTurnId) then
    begin
      AError := 'Branch tip changed. Refresh the branch or create a new branch';
      Exit(sssConflict);
    end;
    LNow := NowUtcSeconds;
    if LBranchIndex < 0 then
    begin
      LBranchIndex := Length(LState.Branches);
      SetLength(LState.Branches, LBranchIndex + 1);
      LState.Branches[LBranchIndex] := Default(TServiceBranch);
      LState.Branches[LBranchIndex].BranchId :=
        Format('branch_%u', [LState.NextBranchSeq]);
      Inc(LState.NextBranchSeq);
      LState.Branches[LBranchIndex].OwnerUserId := ATurn.OwnerUserId;
      LState.Branches[LBranchIndex].ModelId := ATurn.ModelId;
      LState.Branches[LBranchIndex].RevisionId := ATurn.RevisionId;
      LState.Branches[LBranchIndex].TipTurnId := '';
      if ATurn.ParentTurnId <> '' then
      begin
        LState.Branches[LBranchIndex].ParentBranchId := LParentBranchId;
        LState.Branches[LBranchIndex].ForkParentTurnId := ATurn.ParentTurnId;
      end;
      LState.Branches[LBranchIndex].CreatedUtc := LNow;
      LState.Branches[LBranchIndex].UpdatedUtc := LNow;
      ATurn.BranchId := LState.Branches[LBranchIndex].BranchId;
    end;

    ATurn.TurnId := Format('turn_%u', [LState.NextTurnSeq]);
    Inc(LState.NextTurnSeq);
    ATurn.CreatedUtc := LNow;

    if FFailNextTurnCommit then
    begin
      FFailNextTurnCommit := False;
      AError := 'Injected mid-transaction turn commit failure';
      Exit(sssUnavailable);
    end;

    SetLength(LState.Turns, Length(LState.Turns) + 1);
    LState.Turns[High(LState.Turns)] := CopyServiceTurn(ATurn);
    LState.Branches[LBranchIndex].ModelId := ATurn.ModelId;
    LState.Branches[LBranchIndex].RevisionId := ATurn.RevisionId;
    LState.Branches[LBranchIndex].TipTurnId := ATurn.TurnId;
    LState.Branches[LBranchIndex].UpdatedUtc := LNow;
    ABranch := LState.Branches[LBranchIndex];

    Result := SaveStateUnlocked(LState, AError);
  finally
    LLease.Free;
  end;
end;

function TMuseServiceStore.CommitForkTurn(var ATurn: TServiceTurn;
  const AParentBranchId, AForkParentTurnId, ATitle: String;
  out ABranch: TServiceBranch; out AAlreadyCommitted: Boolean;
  out AExistingTurn: TServiceTurn; out AError: String): TServiceStoreStatus;
var
  LBranchIndex: Integer;
  LIndex: Integer;
  LLease: TLifecycleLease;
  LNow: Int64;
  LParentIdx: Integer;
  LState: TStateData;
begin
  ABranch := Default(TServiceBranch);
  AAlreadyCommitted := False;
  AExistingTurn := Default(TServiceTurn);
  AError := '';
  if (ATurn.OwnerUserId = 0) or (AForkParentTurnId = '') then
  begin
    AError := 'Fork requires a valid owner and parent turn';
    Exit(sssInvalid);
  end;
  if not AcquireStoreLease(FServiceRoot, LeasePath, lmExclusive, LLease,
      AError) then
  begin
    Exit(sssUnavailable);
  end;
  try
    Result := LoadStateUnlocked(LState, AError);
    if Result <> sssOk then
    begin
      Exit;
    end;

    if ATurn.RequestId <> '' then
    begin
      for LIndex := High(LState.Turns) downto 0 do
      begin
        if (LState.Turns[LIndex].OwnerUserId = ATurn.OwnerUserId) and
            (LState.Turns[LIndex].RequestId = ATurn.RequestId) then
        begin
          if not IsBranchActiveOwned(LState.Branches, ATurn.OwnerUserId,
              LState.Turns[LIndex].BranchId) then
          begin
            AError := 'Request ID belongs to a deleted conversation';
            Exit(sssConflict);
          end;
          Result := CheckReplay(LState.Turns[LIndex], ATurn.RequestSignature,
            AError);
          if Result <> sssOk then
          begin
            Exit;
          end;
          AAlreadyCommitted := True;
          AExistingTurn := CopyServiceTurn(LState.Turns[LIndex]);
          for LBranchIndex := 0 to High(LState.Branches) do
          begin
            if LState.Branches[LBranchIndex].BranchId =
                AExistingTurn.BranchId then
            begin
              ABranch := LState.Branches[LBranchIndex];
              Break;
            end;
          end;
          Exit(sssOk);
        end;
      end;
    end;

    LParentIdx := FindTurnIndexById(LState.Turns, ATurn.OwnerUserId,
      AForkParentTurnId);
    if (LParentIdx < 0) or
        (not IsTurnReachableOwned(LState.Branches, LState.Turns,
        ATurn.OwnerUserId, LParentIdx)) then
    begin
      AError := 'Resource is not accessible for this account';
      Exit(sssNotFound);
    end;
    if LState.Turns[LParentIdx].SnapshotRef <> ATurn.ParentSnapshotRef then
    begin
      AError := 'Checkpoint lineage does not match the selected parent';
      Exit(sssConflict);
    end;

    LNow := NowUtcSeconds;
    LBranchIndex := Length(LState.Branches);
    SetLength(LState.Branches, LBranchIndex + 1);
    LState.Branches[LBranchIndex] := Default(TServiceBranch);
    LState.Branches[LBranchIndex].BranchId :=
      Format('branch_%u', [LState.NextBranchSeq]);
    Inc(LState.NextBranchSeq);
    LState.Branches[LBranchIndex].OwnerUserId := ATurn.OwnerUserId;
    LState.Branches[LBranchIndex].ModelId := ATurn.ModelId;
    LState.Branches[LBranchIndex].RevisionId := ATurn.RevisionId;
    LState.Branches[LBranchIndex].Title := ATitle;
    if AParentBranchId <> '' then
    begin
      LState.Branches[LBranchIndex].ParentBranchId := AParentBranchId;
    end
    else
    begin
      LState.Branches[LBranchIndex].ParentBranchId :=
        LState.Turns[LParentIdx].BranchId;
    end;
    LState.Branches[LBranchIndex].ForkParentTurnId := AForkParentTurnId;
    LState.Branches[LBranchIndex].CreatedUtc := LNow;
    LState.Branches[LBranchIndex].UpdatedUtc := LNow;

    ATurn.BranchId := LState.Branches[LBranchIndex].BranchId;
    ATurn.ParentTurnId := AForkParentTurnId;
    ATurn.TurnId := Format('turn_%u', [LState.NextTurnSeq]);
    Inc(LState.NextTurnSeq);
    ATurn.CreatedUtc := LNow;

    if FFailNextTurnCommit then
    begin
      FFailNextTurnCommit := False;
      AError := 'Injected mid-transaction turn commit failure';
      Exit(sssUnavailable);
    end;

    SetLength(LState.Turns, Length(LState.Turns) + 1);
    LState.Turns[High(LState.Turns)] := CopyServiceTurn(ATurn);
    LState.Branches[LBranchIndex].TipTurnId := ATurn.TurnId;
    ABranch := LState.Branches[LBranchIndex];

    Result := SaveStateUnlocked(LState, AError);
  finally
    LLease.Free;
  end;
end;

function TMuseServiceStore.CreateCollection(const AModelId, AName: String;
  out ACollection: TServiceCollection;
  out AError: String): TServiceStoreStatus;
var
  LLease: TLifecycleLease;
  LNow: Int64;
  LState: TStateData;
begin
  ACollection := Default(TServiceCollection);
  AError := '';
  if (not IsArgoIdentifier(AModelId)) or (Trim(AName) = '') then
  begin
    AError := 'Invalid collection parameters';
    Exit(sssInvalid);
  end;
  if not AcquireStoreLease(FServiceRoot, LeasePath, lmExclusive, LLease,
      AError) then
  begin
    Exit(sssUnavailable);
  end;
  try
    Result := LoadStateUnlocked(LState, AError);
    if Result <> sssOk then
    begin
      Exit;
    end;
    LNow := NowUtcSeconds;
    ACollection.CollectionId := Format('col_%u', [LState.NextCollectionSeq]);
    Inc(LState.NextCollectionSeq);
    ACollection.ModelId := AModelId;
    ACollection.Name := AName;
    ACollection.Items := nil;
    ACollection.CreatedUtc := LNow;
    ACollection.UpdatedUtc := LNow;
    SetLength(LState.Collections, Length(LState.Collections) + 1);
    LState.Collections[High(LState.Collections)] :=
      CopyServiceCollection(ACollection);
    Result := SaveStateUnlocked(LState, AError);
  finally
    LLease.Free;
  end;
end;

function TMuseServiceStore.FindCollection(const ACollectionId: String;
  out ACollection: TServiceCollection;
  out AError: String): TServiceStoreStatus;
var
  LIndex: Integer;
  LLease: TLifecycleLease;
  LState: TStateData;
begin
  ACollection := Default(TServiceCollection);
  AError := '';
  if not AcquireStoreLease(FServiceRoot, LeasePath, lmShared, LLease,
      AError) then
  begin
    Exit(sssUnavailable);
  end;
  try
    Result := LoadStateUnlocked(LState, AError);
    if Result <> sssOk then
    begin
      Exit;
    end;
    for LIndex := 0 to High(LState.Collections) do
    begin
      if LState.Collections[LIndex].CollectionId = ACollectionId then
      begin
        ACollection := CopyServiceCollection(LState.Collections[LIndex]);
        Exit(sssOk);
      end;
    end;
    AError := 'Collection not found';
    Result := sssNotFound;
  finally
    LLease.Free;
  end;
end;

function TMuseServiceStore.ListCollections(const AModelId: String;
  out ACollections: TServiceCollections;
  out AError: String): TServiceStoreStatus;
var
  LCount: Integer;
  LIndex: Integer;
  LLease: TLifecycleLease;
  LState: TStateData;
begin
  ACollections := nil;
  AError := '';
  if not AcquireStoreLease(FServiceRoot, LeasePath, lmShared, LLease,
      AError) then
  begin
    Exit(sssUnavailable);
  end;
  try
    Result := LoadStateUnlocked(LState, AError);
    if Result <> sssOk then
    begin
      Exit;
    end;
    LCount := 0;
    for LIndex := 0 to High(LState.Collections) do
    begin
      if (AModelId = '') or (LState.Collections[LIndex].ModelId = AModelId) then
      begin
        SetLength(ACollections, LCount + 1);
        ACollections[LCount] := CopyServiceCollection(LState.Collections[LIndex]);
        Inc(LCount);
      end;
    end;
    Result := sssOk;
  finally
    LLease.Free;
  end;
end;

function TMuseServiceStore.CreateSourceUpload(const ACollectionId, AModelId,
  ADisplayName, AContributionId: String; const AExpectedBytes: Int64;
  const AReservedForEval: Boolean; out AUpload: TServiceSourceUpload;
  out AError: String): TServiceStoreStatus;
var
  LColFound: Boolean;
  LIndex: Integer;
  LLease: TLifecycleLease;
  LState: TStateData;
begin
  AUpload := Default(TServiceSourceUpload);
  AError := '';
  if (AExpectedBytes < 0) or (Trim(ADisplayName) = '') then
  begin
    AError := 'Invalid source upload parameters';
    Exit(sssInvalid);
  end;
  if not AcquireStoreLease(FServiceRoot, LeasePath, lmExclusive, LLease,
      AError) then
  begin
    Exit(sssUnavailable);
  end;
  try
    Result := LoadStateUnlocked(LState, AError);
    if Result <> sssOk then
    begin
      Exit;
    end;
    LColFound := False;
    for LIndex := 0 to High(LState.Collections) do
    begin
      if (LState.Collections[LIndex].CollectionId = ACollectionId) and
          (LState.Collections[LIndex].ModelId = AModelId) then
      begin
        LColFound := True;
        Break;
      end;
    end;
    if not LColFound then
    begin
      AError := 'Collection not found';
      Exit(sssNotFound);
    end;
    AUpload.UploadId := Format('upl_%u', [LState.NextUploadSeq]);
    Inc(LState.NextUploadSeq);
    AUpload.CollectionId := ACollectionId;
    AUpload.ModelId := AModelId;
    AUpload.DisplayName := ADisplayName;
    if AContributionId <> '' then
    begin
      AUpload.ContributionId := AContributionId;
    end
    else
    begin
      AUpload.ContributionId := 'contrib_' + AUpload.UploadId;
    end;
    AUpload.ExpectedBytes := AExpectedBytes;
    AUpload.ReceivedBytes := 0;
    AUpload.ReservedForEval := AReservedForEval;
    AUpload.Finalized := False;
    AUpload.CreatedUtc := NowUtcSeconds;
    SetLength(LState.Uploads, Length(LState.Uploads) + 1);
    LState.Uploads[High(LState.Uploads)] := AUpload;
    Result := SaveStateUnlocked(LState, AError);
  finally
    LLease.Free;
  end;
end;

function TMuseServiceStore.FindSourceUpload(const ACollectionId,
  AUploadId: String; out AUpload: TServiceSourceUpload;
  out AError: String): TServiceStoreStatus;
var
  LIndex: Integer;
  LLease: TLifecycleLease;
  LState: TStateData;
begin
  AUpload := Default(TServiceSourceUpload);
  AError := '';
  if not AcquireStoreLease(FServiceRoot, LeasePath, lmShared, LLease,
      AError) then
  begin
    Exit(sssUnavailable);
  end;
  try
    Result := LoadStateUnlocked(LState, AError);
    if Result <> sssOk then
    begin
      Exit;
    end;
    for LIndex := High(LState.Uploads) downto 0 do
    begin
      if (LState.Uploads[LIndex].UploadId = AUploadId) and
          (LState.Uploads[LIndex].CollectionId = ACollectionId) then
      begin
        AUpload := LState.Uploads[LIndex];
        Exit(sssOk);
      end;
    end;
    AError := 'Upload not found';
    Result := sssNotFound;
  finally
    LLease.Free;
  end;
end;

function TMuseServiceStore.AdvanceSourceUpload(const ACollectionId,
  AUploadId: String; const ANewReceivedBytes: Int64;
  out AUpload: TServiceSourceUpload; out AError: String): TServiceStoreStatus;
var
  LIndex: Integer;
  LLease: TLifecycleLease;
  LState: TStateData;
begin
  AUpload := Default(TServiceSourceUpload);
  AError := '';
  if not AcquireStoreLease(FServiceRoot, LeasePath, lmExclusive, LLease,
      AError) then
  begin
    Exit(sssUnavailable);
  end;
  try
    Result := LoadStateUnlocked(LState, AError);
    if Result <> sssOk then
    begin
      Exit;
    end;
    for LIndex := High(LState.Uploads) downto 0 do
    begin
      if (LState.Uploads[LIndex].UploadId = AUploadId) and
          (LState.Uploads[LIndex].CollectionId = ACollectionId) then
      begin
        if LState.Uploads[LIndex].Finalized then
        begin
          AError := 'Upload is already finalized';
          Exit(sssConflict);
        end;
        if (ANewReceivedBytes < LState.Uploads[LIndex].ReceivedBytes) or
            (ANewReceivedBytes > LState.Uploads[LIndex].ExpectedBytes) then
        begin
          AError := 'Upload byte count exceeds expected length';
          Exit(sssInvalid);
        end;
        LState.Uploads[LIndex].ReceivedBytes := ANewReceivedBytes;
        AUpload := LState.Uploads[LIndex];
        Exit(SaveStateUnlocked(LState, AError));
      end;
    end;
    AError := 'Upload not found';
    Result := sssNotFound;
  finally
    LLease.Free;
  end;
end;

function TMuseServiceStore.FinalizeSourceUpload(const ACollectionId,
  AUploadId, AContentId: String; const AByteLength: Int64;
  out AItem: TServiceSourceItem; out AError: String): TServiceStoreStatus;
var
  LColIdx: Integer;
  LIndex: Integer;
  LItemIdx: Integer;
  LLease: TLifecycleLease;
  LNow: Int64;
  LState: TStateData;
  LUplIdx: Integer;
begin
  AItem := Default(TServiceSourceItem);
  AError := '';
  if not AcquireStoreLease(FServiceRoot, LeasePath, lmExclusive, LLease,
      AError) then
  begin
    Exit(sssUnavailable);
  end;
  try
    Result := LoadStateUnlocked(LState, AError);
    if Result <> sssOk then
    begin
      Exit;
    end;
    LUplIdx := -1;
    for LIndex := High(LState.Uploads) downto 0 do
    begin
      if (LState.Uploads[LIndex].UploadId = AUploadId) and
          (LState.Uploads[LIndex].CollectionId = ACollectionId) then
      begin
        LUplIdx := LIndex;
        Break;
      end;
    end;
    if LUplIdx < 0 then
    begin
      AError := 'Upload not found';
      Exit(sssNotFound);
    end;
    if LState.Uploads[LUplIdx].Finalized then
    begin
      AError := 'Upload is already finalized';
      Exit(sssConflict);
    end;
    if (LState.Uploads[LUplIdx].ReceivedBytes <>
        LState.Uploads[LUplIdx].ExpectedBytes) or
        (AByteLength <> LState.Uploads[LUplIdx].ExpectedBytes) then
    begin
      AError := 'Uploaded byte length does not match expected length';
      Exit(sssInvalid);
    end;
    LColIdx := -1;
    for LIndex := 0 to High(LState.Collections) do
    begin
      if LState.Collections[LIndex].CollectionId = ACollectionId then
      begin
        LColIdx := LIndex;
        Break;
      end;
    end;
    if LColIdx < 0 then
    begin
      AError := 'Collection not found';
      Exit(sssNotFound);
    end;
    LNow := NowUtcSeconds;
    AItem.ContributionId := LState.Uploads[LUplIdx].ContributionId;
    AItem.ContentId := AContentId;
    AItem.DisplayName := LState.Uploads[LUplIdx].DisplayName;
    AItem.ByteLength := AByteLength;
    AItem.ReservedForEval := LState.Uploads[LUplIdx].ReservedForEval;
    AItem.AddedUtc := LNow;

    LItemIdx := -1;
    for LIndex := 0 to High(LState.Collections[LColIdx].Items) do
    begin
      if LState.Collections[LColIdx].Items[LIndex].ContributionId =
          AItem.ContributionId then
      begin
        LItemIdx := LIndex;
        Break;
      end;
    end;
    if LItemIdx >= 0 then
    begin
      LState.Collections[LColIdx].Items[LItemIdx] := AItem;
    end
    else
    begin
      LItemIdx := Length(LState.Collections[LColIdx].Items);
      SetLength(LState.Collections[LColIdx].Items, LItemIdx + 1);
      LState.Collections[LColIdx].Items[LItemIdx] := AItem;
    end;
    LState.Collections[LColIdx].UpdatedUtc := LNow;
    LState.Uploads[LUplIdx].Finalized := True;
    Result := SaveStateUnlocked(LState, AError);
  finally
    LLease.Free;
  end;
end;

function TMuseServiceStore.RemoveCollectionSource(const ACollectionId,
  AContributionId: String; out AError: String): TServiceStoreStatus;
var
  LColIdx: Integer;
  LIndex: Integer;
  LMove: Integer;
  LLease: TLifecycleLease;
  LState: TStateData;
begin
  AError := '';
  if not AcquireStoreLease(FServiceRoot, LeasePath, lmExclusive, LLease,
      AError) then
  begin
    Exit(sssUnavailable);
  end;
  try
    Result := LoadStateUnlocked(LState, AError);
    if Result <> sssOk then
    begin
      Exit;
    end;
    LColIdx := -1;
    for LIndex := 0 to High(LState.Collections) do
    begin
      if LState.Collections[LIndex].CollectionId = ACollectionId then
      begin
        LColIdx := LIndex;
        Break;
      end;
    end;
    if LColIdx < 0 then
    begin
      AError := 'Collection not found';
      Exit(sssNotFound);
    end;
    for LIndex := 0 to High(LState.Collections[LColIdx].Items) do
    begin
      if LState.Collections[LColIdx].Items[LIndex].ContributionId =
          AContributionId then
      begin
        for LMove := LIndex to High(LState.Collections[LColIdx].Items) - 1 do
        begin
          LState.Collections[LColIdx].Items[LMove] :=
            LState.Collections[LColIdx].Items[LMove + 1];
        end;
        SetLength(LState.Collections[LColIdx].Items,
          Length(LState.Collections[LColIdx].Items) - 1);
        LState.Collections[LColIdx].UpdatedUtc := NowUtcSeconds;
        Exit(SaveStateUnlocked(LState, AError));
      end;
    end;
    AError := 'Collection source not found';
    Result := sssNotFound;
  finally
    LLease.Free;
  end;
end;

function TMuseServiceStore.CreateSelection(const ACollectionId, AModelId,
  ABaseRevision: String; const AItems: TServiceSourceItems;
  const AExcludedReservedCount, ADuplicateCount: Integer;
  const ATotalSelectedBytes: Int64; out ASelection: TServiceSelection;
  out AError: String): TServiceStoreStatus;
var
  LLease: TLifecycleLease;
  LState: TStateData;
begin
  ASelection := Default(TServiceSelection);
  AError := '';
  if not AcquireStoreLease(FServiceRoot, LeasePath, lmExclusive, LLease,
      AError) then
  begin
    Exit(sssUnavailable);
  end;
  try
    Result := LoadStateUnlocked(LState, AError);
    if Result <> sssOk then
    begin
      Exit;
    end;
    ASelection.SelectionId := Format('sel_%u', [LState.NextSelectionSeq]);
    Inc(LState.NextSelectionSeq);
    ASelection.CollectionId := ACollectionId;
    ASelection.ModelId := AModelId;
    ASelection.BaseRevision := ABaseRevision;
    ASelection.Items := Copy(AItems);
    ASelection.ExcludedReservedCount := AExcludedReservedCount;
    ASelection.DuplicateCount := ADuplicateCount;
    ASelection.TotalSelectedBytes := ATotalSelectedBytes;
    ASelection.CreatedUtc := NowUtcSeconds;
    SetLength(LState.Selections, Length(LState.Selections) + 1);
    LState.Selections[High(LState.Selections)] :=
      CopyServiceSelection(ASelection);
    Result := SaveStateUnlocked(LState, AError);
  finally
    LLease.Free;
  end;
end;

function TMuseServiceStore.FindSelection(const ASelectionId: String;
  out ASelection: TServiceSelection;
  out AError: String): TServiceStoreStatus;
var
  LIndex: Integer;
  LLease: TLifecycleLease;
  LState: TStateData;
begin
  ASelection := Default(TServiceSelection);
  AError := '';
  if not AcquireStoreLease(FServiceRoot, LeasePath, lmShared, LLease,
      AError) then
  begin
    Exit(sssUnavailable);
  end;
  try
    Result := LoadStateUnlocked(LState, AError);
    if Result <> sssOk then
    begin
      Exit;
    end;
    for LIndex := High(LState.Selections) downto 0 do
    begin
      if LState.Selections[LIndex].SelectionId = ASelectionId then
      begin
        ASelection := CopyServiceSelection(LState.Selections[LIndex]);
        Exit(sssOk);
      end;
    end;
    AError := 'Selection not found';
    Result := sssNotFound;
  finally
    LLease.Free;
  end;
end;

function TMuseServiceStore.ListSelections(const AModelId: String;
  out ASelections: TServiceSelections;
  out AError: String): TServiceStoreStatus;
var
  LCount: Integer;
  LIndex: Integer;
  LLease: TLifecycleLease;
  LState: TStateData;
begin
  ASelections := nil;
  AError := '';
  if not AcquireStoreLease(FServiceRoot, LeasePath, lmShared, LLease,
      AError) then
  begin
    Exit(sssUnavailable);
  end;
  try
    Result := LoadStateUnlocked(LState, AError);
    if Result <> sssOk then
    begin
      Exit;
    end;
    LCount := 0;
    for LIndex := 0 to High(LState.Selections) do
    begin
      if (AModelId = '') or (LState.Selections[LIndex].ModelId = AModelId) then
      begin
        SetLength(ASelections, LCount + 1);
        ASelections[LCount] := CopyServiceSelection(LState.Selections[LIndex]);
        Inc(LCount);
      end;
    end;
    Result := sssOk;
  finally
    LLease.Free;
  end;
end;

function TMuseServiceStore.CreateLearningJob(var AJob: TServiceLearningJob;
  out AAlreadyExists: Boolean; out AExisting: TServiceLearningJob;
  out AError: String): TServiceStoreStatus;
var
  LIndex: Integer;
  LLease: TLifecycleLease;
  LState: TStateData;
begin
  AAlreadyExists := False;
  AExisting := Default(TServiceLearningJob);
  AError := '';
  if not AcquireStoreLease(FServiceRoot, LeasePath, lmExclusive, LLease,
      AError) then
  begin
    Exit(sssUnavailable);
  end;
  try
    Result := LoadStateUnlocked(LState, AError);
    if Result <> sssOk then
    begin
      Exit;
    end;
    if AJob.RequestId <> '' then
    begin
      for LIndex := High(LState.Jobs) downto 0 do
      begin
        if LState.Jobs[LIndex].RequestId = AJob.RequestId then
        begin
          if LState.Jobs[LIndex].RequestSignature <> AJob.RequestSignature then
          begin
            AError :=
              'Job request ID was already used with different parameters';
            Exit(sssConflict);
          end;
          AAlreadyExists := True;
          AExisting := LState.Jobs[LIndex];
          Exit(sssOk);
        end;
      end;
    end;
    AJob.JobId := Format('job_%u', [LState.NextJobSeq]);
    Inc(LState.NextJobSeq);
    AJob.CreatedUtc := NowUtcSeconds;
    SetLength(LState.Jobs, Length(LState.Jobs) + 1);
    LState.Jobs[High(LState.Jobs)] := AJob;
    Result := SaveStateUnlocked(LState, AError);
  finally
    LLease.Free;
  end;
end;

function TMuseServiceStore.FindLearningJobByRequestId(const ARequestId,
  ASignature: String; out AJob: TServiceLearningJob;
  out AError: String): TServiceStoreStatus;
var
  LIndex: Integer;
  LLease: TLifecycleLease;
  LState: TStateData;
begin
  AJob := Default(TServiceLearningJob);
  AError := '';
  if ARequestId = '' then
  begin
    Exit(sssNotFound);
  end;
  if not AcquireStoreLease(FServiceRoot, LeasePath, lmShared, LLease,
      AError) then
  begin
    Exit(sssUnavailable);
  end;
  try
    Result := LoadStateUnlocked(LState, AError);
    if Result <> sssOk then
    begin
      Exit;
    end;
    for LIndex := High(LState.Jobs) downto 0 do
    begin
      if LState.Jobs[LIndex].RequestId = ARequestId then
      begin
        if LState.Jobs[LIndex].RequestSignature <> ASignature then
        begin
          AError :=
            'Job request ID was already used with different parameters';
          Exit(sssConflict);
        end;
        AJob := LState.Jobs[LIndex];
        Exit(sssOk);
      end;
    end;
    Result := sssNotFound;
  finally
    LLease.Free;
  end;
end;

function TMuseServiceStore.FindLearningJob(const AJobId: String;
  out AJob: TServiceLearningJob; out AError: String): TServiceStoreStatus;
var
  LIndex: Integer;
  LLease: TLifecycleLease;
  LState: TStateData;
begin
  AJob := Default(TServiceLearningJob);
  AError := '';
  if not AcquireStoreLease(FServiceRoot, LeasePath, lmShared, LLease,
      AError) then
  begin
    Exit(sssUnavailable);
  end;
  try
    Result := LoadStateUnlocked(LState, AError);
    if Result <> sssOk then
    begin
      Exit;
    end;
    for LIndex := High(LState.Jobs) downto 0 do
    begin
      if LState.Jobs[LIndex].JobId = AJobId then
      begin
        AJob := LState.Jobs[LIndex];
        Exit(sssOk);
      end;
    end;
    AError := 'Learning job not found';
    Result := sssNotFound;
  finally
    LLease.Free;
  end;
end;

function TMuseServiceStore.ListLearningJobs(const AModelId: String;
  out AJobs: TServiceLearningJobs; out AError: String): TServiceStoreStatus;
var
  LCount: Integer;
  LIndex: Integer;
  LLease: TLifecycleLease;
  LState: TStateData;
begin
  AJobs := nil;
  AError := '';
  if not AcquireStoreLease(FServiceRoot, LeasePath, lmShared, LLease,
      AError) then
  begin
    Exit(sssUnavailable);
  end;
  try
    Result := LoadStateUnlocked(LState, AError);
    if Result <> sssOk then
    begin
      Exit;
    end;
    LCount := 0;
    for LIndex := 0 to High(LState.Jobs) do
    begin
      if (AModelId = '') or (LState.Jobs[LIndex].ModelId = AModelId) then
      begin
        SetLength(AJobs, LCount + 1);
        AJobs[LCount] := LState.Jobs[LIndex];
        Inc(LCount);
      end;
    end;
    Result := sssOk;
  finally
    LLease.Free;
  end;
end;

function TMuseServiceStore.UpdateLearningJob(const AJob: TServiceLearningJob;
  out AError: String): TServiceStoreStatus;
var
  LIndex: Integer;
  LLease: TLifecycleLease;
  LState: TStateData;
begin
  AError := '';
  if not AcquireStoreLease(FServiceRoot, LeasePath, lmExclusive, LLease,
      AError) then
  begin
    Exit(sssUnavailable);
  end;
  try
    Result := LoadStateUnlocked(LState, AError);
    if Result <> sssOk then
    begin
      Exit;
    end;
    for LIndex := High(LState.Jobs) downto 0 do
    begin
      if LState.Jobs[LIndex].JobId = AJob.JobId then
      begin
        LState.Jobs[LIndex] := AJob;
        Exit(SaveStateUnlocked(LState, AError));
      end;
    end;
    AError := 'Learning job not found';
    Result := sssNotFound;
  finally
    LLease.Free;
  end;
end;

function TMuseServiceStore.ReconcileInterruptedLearningJobs(
  out ACount: Integer; out AError: String): TServiceStoreStatus;
var
  LIndex: Integer;
  LLease: TLifecycleLease;
  LNow: Int64;
  LState: TStateData;
begin
  ACount := 0;
  AError := '';
  if not AcquireStoreLease(FServiceRoot, LeasePath, lmExclusive, LLease,
      AError) then
  begin
    Exit(sssUnavailable);
  end;
  try
    Result := LoadStateUnlocked(LState, AError);
    if Result <> sssOk then
    begin
      Exit;
    end;
    LNow := NowUtcSeconds;
    for LIndex := 0 to High(LState.Jobs) do
    begin
      case LState.Jobs[LIndex].Status of
        sjQueued,
        sjRunning:
          begin
            LState.Jobs[LIndex].Status := sjFailed;
            LState.Jobs[LIndex].Phase := 'failed';
            LState.Jobs[LIndex].ErrorMessage :=
              'Learning job was interrupted by service restart';
            LState.Jobs[LIndex].FinishedUtc := LNow;
            Inc(ACount);
          end;
        sjCancelRequested:
          begin
            LState.Jobs[LIndex].Status := sjCancelled;
            LState.Jobs[LIndex].Phase := 'cancelled';
            LState.Jobs[LIndex].ErrorMessage := 'Learning job cancelled';
            LState.Jobs[LIndex].FinishedUtc := LNow;
            Inc(ACount);
          end;
      else
        begin
          { Terminal jobs are already durable and remain unchanged. }
        end;
      end;
    end;
    if ACount = 0 then
    begin
      Exit(sssOk);
    end;
    Result := SaveStateUnlocked(LState, AError);
    if Result <> sssOk then
    begin
      ACount := 0;
    end;
  finally
    LLease.Free;
  end;
end;

function TMuseServiceStore.RequestCancelLearningJob(const AJobId: String;
  const AHasActiveWorker: Boolean; out AJob: TServiceLearningJob;
  out AError: String): TServiceStoreStatus;
var
  LIndex: Integer;
  LLease: TLifecycleLease;
  LState: TStateData;
begin
  AJob := Default(TServiceLearningJob);
  AError := '';
  if not AcquireStoreLease(FServiceRoot, LeasePath, lmExclusive, LLease,
      AError) then
  begin
    Exit(sssUnavailable);
  end;
  try
    Result := LoadStateUnlocked(LState, AError);
    if Result <> sssOk then
    begin
      Exit;
    end;
    for LIndex := High(LState.Jobs) downto 0 do
    begin
      if LState.Jobs[LIndex].JobId = AJobId then
      begin
        if LState.Jobs[LIndex].Status in [sjSucceeded, sjFailed, sjCancelled] then
        begin
          AJob := LState.Jobs[LIndex];
          Exit(sssOk);
        end;
        if AHasActiveWorker then
        begin
          LState.Jobs[LIndex].Status := sjCancelRequested;
        end
        else
        begin
          LState.Jobs[LIndex].Status := sjCancelled;
          LState.Jobs[LIndex].FinishedUtc := NowUtcSeconds;
          LState.Jobs[LIndex].ErrorMessage := 'Learning job cancelled';
        end;
        AJob := LState.Jobs[LIndex];
        Exit(SaveStateUnlocked(LState, AError));
      end;
    end;
    AError := 'Learning job not found';
    Result := sssNotFound;
  finally
    LLease.Free;
  end;
end;

function TMuseServiceStore.CompareAndSwapModelDefault(const AModelId,
  AExpectedDefault, ANewDefault, AFallbackObservedDefault, AActor, AAction,
  AReason: String; out AActualDefault: String;
  out AAuditEntry: TServiceReleaseAuditEntry;
  out AError: String): TServiceStoreStatus;
var
  LCurrent: String;
  LIndex: Integer;
  LLease: TLifecycleLease;
  LModelIdx: Integer;
  LState: TStateData;
begin
  AActualDefault := '';
  AAuditEntry := Default(TServiceReleaseAuditEntry);
  AError := '';
  if not AcquireStoreLease(FServiceRoot, LeasePath, lmExclusive, LLease,
      AError) then
  begin
    Exit(sssUnavailable);
  end;
  try
    Result := LoadStateUnlocked(LState, AError);
    if Result <> sssOk then
    begin
      Exit;
    end;
    LModelIdx := -1;
    for LIndex := 0 to High(LState.Models) do
    begin
      if LState.Models[LIndex].ModelId = AModelId then
      begin
        LModelIdx := LIndex;
        Break;
      end;
    end;
    if LModelIdx < 0 then
    begin
      AError := 'Model not found';
      Exit(sssNotFound);
    end;
    LCurrent := LState.Models[LModelIdx].DefaultRevision;
    if LCurrent = '' then
    begin
      LCurrent := AFallbackObservedDefault;
    end;
    AAuditEntry.Utc := NowUtcSeconds;
    AAuditEntry.Actor := AActor;
    AAuditEntry.Action := AAction;
    AAuditEntry.ModelId := AModelId;
    AAuditEntry.SourceRevision := LCurrent;
    AAuditEntry.TargetRevision := ANewDefault;
    AAuditEntry.Reason := AReason;
    if LCurrent <> AExpectedDefault then
    begin
      AActualDefault := LCurrent;
      AAuditEntry.Result := 'conflict';
      SetLength(LState.ReleaseAudit, Length(LState.ReleaseAudit) + 1);
      LState.ReleaseAudit[High(LState.ReleaseAudit)] := AAuditEntry;
      SaveStateUnlocked(LState, AError);
      AError := 'Published default does not match expected revision';
      Exit(sssConflict);
    end;
    LState.Models[LModelIdx].DefaultRevision := ANewDefault;
    if AAction = 'rollback' then
    begin
      AAuditEntry.Result := 'rolled_back';
    end
    else
    begin
      AAuditEntry.Result := 'published';
    end;
    SetLength(LState.ReleaseAudit, Length(LState.ReleaseAudit) + 1);
    LState.ReleaseAudit[High(LState.ReleaseAudit)] := AAuditEntry;
    AActualDefault := ANewDefault;
    Result := SaveStateUnlocked(LState, AError);
  finally
    LLease.Free;
  end;
end;

function TMuseServiceStore.AppendReleaseAudit(
  const AEntry: TServiceReleaseAuditEntry;
  out AError: String): TServiceStoreStatus;
var
  LLease: TLifecycleLease;
  LState: TStateData;
begin
  AError := '';
  if not AcquireStoreLease(FServiceRoot, LeasePath, lmExclusive, LLease,
      AError) then
  begin
    Exit(sssUnavailable);
  end;
  try
    Result := LoadStateUnlocked(LState, AError);
    if Result <> sssOk then
    begin
      Exit;
    end;
    SetLength(LState.ReleaseAudit, Length(LState.ReleaseAudit) + 1);
    LState.ReleaseAudit[High(LState.ReleaseAudit)] := AEntry;
    Result := SaveStateUnlocked(LState, AError);
  finally
    LLease.Free;
  end;
end;

function TMuseServiceStore.ListReleaseAudit(const AModelId: String;
  out AEntries: TServiceReleaseAuditEntries;
  out AError: String): TServiceStoreStatus;
var
  LCount: Integer;
  LIndex: Integer;
  LLease: TLifecycleLease;
  LState: TStateData;
begin
  AEntries := nil;
  AError := '';
  if not AcquireStoreLease(FServiceRoot, LeasePath, lmShared, LLease,
      AError) then
  begin
    Exit(sssUnavailable);
  end;
  try
    Result := LoadStateUnlocked(LState, AError);
    if Result <> sssOk then
    begin
      Exit;
    end;
    LCount := 0;
    for LIndex := 0 to High(LState.ReleaseAudit) do
    begin
      if (AModelId = '') or
          (LState.ReleaseAudit[LIndex].ModelId = AModelId) then
      begin
        SetLength(AEntries, LCount + 1);
        AEntries[LCount] := LState.ReleaseAudit[LIndex];
        Inc(LCount);
      end;
    end;
    Result := sssOk;
  finally
    LLease.Free;
  end;
end;

function TMuseServiceStore.CollectModelRevisionUsages(const AModelId: String;
  out AUsages: TServiceRevisionUsages;
  out AError: String): TServiceStoreStatus;
var
  LBranchIdx: Integer;
  LBranchRevs: TStringList;
  LIndex: Integer;
  LLease: TLifecycleLease;
  LLineage: TIndexArray;
  LRev: String;
  LState: TStateData;
  LStep: Integer;
  LTurnIdx: Integer;

  procedure AddUsage(const ARevisionId: String; const ALiveDelta,
    AArchivedDelta, AJobDelta: Integer);
  var
    LPos: Integer;
  begin
    if ARevisionId = '' then
    begin
      Exit;
    end;
    for LPos := 0 to High(AUsages) do
    begin
      if AUsages[LPos].RevisionId = ARevisionId then
      begin
        Inc(AUsages[LPos].LiveChatCount, ALiveDelta);
        Inc(AUsages[LPos].ArchivedChatCount, AArchivedDelta);
        Inc(AUsages[LPos].ActiveJobCount, AJobDelta);
        Exit;
      end;
    end;
    LPos := Length(AUsages);
    SetLength(AUsages, LPos + 1);
    AUsages[LPos] := Default(TServiceRevisionUsage);
    AUsages[LPos].RevisionId := ARevisionId;
    AUsages[LPos].LiveChatCount := ALiveDelta;
    AUsages[LPos].ArchivedChatCount := AArchivedDelta;
    AUsages[LPos].ActiveJobCount := AJobDelta;
  end;

begin
  AUsages := nil;
  AError := '';
  if not AcquireStoreLease(FServiceRoot, LeasePath, lmShared, LLease,
      AError) then
  begin
    Exit(sssUnavailable);
  end;
  try
    Result := LoadStateUnlocked(LState, AError);
    if Result <> sssOk then
    begin
      Exit;
    end;
    LBranchRevs := TStringList.Create;
    try
      LBranchRevs.Sorted := True;
      LBranchRevs.Duplicates := dupIgnore;
      for LBranchIdx := 0 to High(LState.Branches) do
      begin
        if LState.Branches[LBranchIdx].Deleted then
        begin
          Continue;
        end;
        LBranchRevs.Clear;
        if LState.Branches[LBranchIdx].ModelId = AModelId then
        begin
          LBranchRevs.Add(LState.Branches[LBranchIdx].RevisionId);
        end;
        LLineage := CollectBranchLineageIndices(LState.Turns,
          LState.Branches[LBranchIdx].OwnerUserId,
          LState.Branches[LBranchIdx].TipTurnId);
        for LStep := 0 to High(LLineage) do
        begin
          LTurnIdx := LLineage[LStep];
          if LState.Turns[LTurnIdx].ModelId = AModelId then
          begin
            LBranchRevs.Add(LState.Turns[LTurnIdx].RevisionId);
          end;
        end;
        for LIndex := 0 to LBranchRevs.Count - 1 do
        begin
          LRev := LBranchRevs[LIndex];
          if LState.Branches[LBranchIdx].Archived then
          begin
            AddUsage(LRev, 0, 1, 0);
          end
          else
          begin
            AddUsage(LRev, 1, 0, 0);
          end;
        end;
      end;
    finally
      LBranchRevs.Free;
    end;
    for LIndex := 0 to High(LState.Jobs) do
    begin
      if (LState.Jobs[LIndex].ModelId = AModelId) and
          (LState.Jobs[LIndex].Status in
          [sjQueued, sjRunning, sjCancelRequested]) then
      begin
        if LState.Jobs[LIndex].BaseRevision <> '' then
        begin
          AddUsage(LState.Jobs[LIndex].BaseRevision, 0, 0, 1);
        end;
        if (LState.Jobs[LIndex].TargetRevision <> '') and
            (LState.Jobs[LIndex].TargetRevision <>
            LState.Jobs[LIndex].BaseRevision) then
        begin
          AddUsage(LState.Jobs[LIndex].TargetRevision, 0, 0, 1);
        end;
      end;
    end;
    Result := sssOk;
  finally
    LLease.Free;
  end;
end;

end.
