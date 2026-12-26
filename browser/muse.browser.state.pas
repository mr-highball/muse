(*
Copyright (c) 2026 mr-highball
SPDX-License-Identifier: LicenseRef-Muse-NC-1.0
Muse - noncommercial research and use with attribution.
Commercial use requires written permission. See LICENSE and NOTICE.md.
*)
unit muse.browser.state;

{$mode delphi}
{$H+}

interface

uses
  SysUtils;

type
  TByteArray = array of Byte;
  TStringListArray = array of String;

  TBrowserAccount = record
    Id: NativeInt;
    Username: String;
    Role: String;
    Enabled: Boolean;
    SessionEpoch: NativeInt;
    CreatedUtc: NativeInt;
  end;
  TBrowserAccounts = array of TBrowserAccount;

  TBrowserModelInfo = record
    ModelId: String;
    DefaultRevision: String;
    Revisions: TStringListArray;
  end;
  TBrowserModels = array of TBrowserModelInfo;

  TBrowserBranchInfo = record
    BranchId: String;
    ModelId: String;
    RevisionId: String;
    TipTurnId: String;
    Title: String;
    Archived: Boolean;
    Deleted: Boolean;
    CreatedUtc: NativeInt;
    UpdatedUtc: NativeInt;
    ParentBranchId: String;
    ForkParentTurnId: String;
  end;
  TBrowserBranches = array of TBrowserBranchInfo;

  TBrowserGenOptions = record
    Seed: NativeInt;
    MaxRounds: Integer;
    MaxBytes: Integer;
    MaxBacktracks: Integer;
    LookupProbes: Integer;
    LookupIslands: Integer;
    LookupLinks: Integer;
    LookupDepth: Integer;
    CloudEnabled: Boolean;
    CloudProbes: Integer;
    CloudClouds: Integer;
    CloudTransitions: Integer;
    CloudMaxActiveStates: Integer;
    CloudUseSpatialBias: Boolean;
    CloudUseInCollapse: Boolean;
    CloudUseScoring: Boolean;
  end;

  TBrowserGenDiag = record
    SearchLimited: Boolean;
    LookupLimited: Boolean;
    LookupUnavailable: Boolean;
    ReadStatus: String;
    Budget: String;
  end;

  TBrowserContextDiag = record
    Status: String;
    Message: String;
    Rebound: Boolean;
    NeutralRebind: Boolean;
    RetryReference: String;
    GenerationReason: String;
    Generation: TBrowserGenDiag;
  end;

  TBrowserReplyGraph = record
    ModelId: String;
    Revision: String;
    OutputBytes: TByteArray;
    OutputByteLength: NativeInt;
    Reason: String;
    HasCandidate: Boolean;
    Uncertainty: Double;
    Rounds: Integer;
    Reopened: Integer;
    Reads: Integer;
    Unresolved: Integer;
    ActiveCloudCount: Integer;
    CloudReads: Integer;
    CloudLimited: Boolean;
    NodeCount: Integer;
    OpenNodeCount: Integer;
    Diagnostics: TBrowserGenDiag;
  end;

  TBrowserTurn = record
    TurnId: String;
    BranchId: String;
    ParentTurnId: String;
    RequestId: String;
    ModelId: String;
    RevisionId: String;
    PromptBytes: TByteArray;
    PromptByteLength: NativeInt;
    ReplyBytes: TByteArray;
    ReplyByteLength: NativeInt;
    HasCandidate: Boolean;
    Reason: String;
    Diagnostic: TBrowserContextDiag;
    Graph: TBrowserReplyGraph;
    Options: TBrowserGenOptions;
    SnapshotRef: String;
    ParentSnapshotRef: String;
    SnapshotVersion: Integer;
    ImportedCheckpoint: Boolean;
    IdempotentReplay: Boolean;
    CreatedUtc: NativeInt;
    ShowRawHex: Boolean;
    ShowDiagnostics: Boolean;
  end;
  TBrowserTurns = array of TBrowserTurn;

  TBrowserGenerateRequest = record
    BranchId: String;
    ParentTurnId: String;
    ParentGraphRef: String;
    RequestId: String;
    ModelId: String;
    RevisionId: String;
    PromptBytes: TByteArray;
    UseOptions: Boolean;
    AdaptiveWork: Boolean;
    RebindOnly: Boolean;
    Options: TBrowserGenOptions;
  end;

  TBrowserGenerateResponse = record
    ServiceStatus: String;
    ErrorMessage: String;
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
    ReplyBytes: TByteArray;
    ReplyByteLength: NativeInt;
    HasCandidate: Boolean;
    Reason: String;
    Graph: TBrowserReplyGraph;
    Diagnostic: TBrowserContextDiag;
    Options: TBrowserGenOptions;
  end;

  TOutcomeBadgeKind = (
    obkComplete,
    obkCompleteEmpty,
    obkCompleteSearchLimited,
    obkCompleteLookupLimited,
    obkNeutralRebind,
    obkPartial,
    obkNoCandidateExhausted,
    obkNoCandidate,
    obkError
  );

  TOutcomePresentation = record
    Kind: TOutcomeBadgeKind;
    BadgeLabel: String;
    BadgeCssClass: String;
    SummaryText: String;
    SecondaryBadge: String;
    SecondaryCssClass: String;
    SuggestRetry: Boolean;
  end;

  TBrowserPendingRetry = record
    Active: Boolean;
    Request: TBrowserGenerateRequest;
    ServiceStatus: String;
    Outcome: TOutcomePresentation;
    DetailMessage: String;
  end;

  TBrowserSourceItem = record
    ItemId: String;
    DisplayName: String;
    ContributionId: String;
    ContentId: String;
    ByteLength: NativeInt;
    ReservedForEval: Boolean;
    OrderIndex: Integer;
  end;
  TBrowserSourceItems = array of TBrowserSourceItem;

  TBrowserCollectionInfo = record
    CollectionId: String;
    ModelId: String;
    Name: String;
    CreatedUtc: NativeInt;
    UpdatedUtc: NativeInt;
    Items: TBrowserSourceItems;
  end;
  TBrowserCollections = array of TBrowserCollectionInfo;

  TBrowserDiffEntry = record
    DisplayName: String;
    ContributionId: String;
    ContentId: String;
    ByteLength: NativeInt;
    Classification: String;
    ReservedForEval: Boolean;
  end;
  TBrowserDiffEntries = array of TBrowserDiffEntry;

  TBrowserCollectionDiff = record
    CollectionId: String;
    BaseRevision: String;
    SelectedCount: Integer;
    SelectedBytes: NativeInt;
    NewCount: Integer;
    UnchangedCount: Integer;
    DuplicateCount: Integer;
    ReplacedCount: Integer;
    RemovedCount: Integer;
    ReservedCount: Integer;
    Entries: TBrowserDiffEntries;
  end;

  TBrowserSelectionInfo = record
    SelectionId: String;
    CollectionId: String;
    ModelId: String;
    BaseRevision: String;
    ItemCount: Integer;
    TotalBytes: NativeInt;
    CreatedUtc: NativeInt;
  end;

  TBrowserBuildStats = record
    SourceCount: Integer;
    LearnedSourceCount: Integer;
    ReusedSourceCount: Integer;
    ObservationCount: NativeInt;
    IslandCount: Integer;
    LinkCount: Integer;
    PrunedEvidence: NativeInt;
    PrunedLinks: NativeInt;
    DroppedProvenance: NativeInt;
    Adaptive: Boolean;
    WorkersUsed: Integer;
    InternalStops: NativeInt;
    EvidenceBytes: NativeInt;
    CloudCount: Integer;
    CloudLinkCount: Integer;
    PrunedClouds: NativeInt;
    PrunedCloudLinks: NativeInt;
    SelectedBytes: NativeInt;
    ProcessedBytes: NativeInt;
    OmittedBytes: NativeInt;
    SampledBytes: NativeInt;
    TruncatedStages: Integer;
  end;

  TBrowserLearningJob = record
    JobId: String;
    RequestId: String;
    Requester: String;
    ModelId: String;
    SelectionId: String;
    BaseRevision: String;
    TargetRevision: String;
    Mode: String;
    Status: String;
    LearnMs: NativeInt;
    PersistMs: NativeInt;
    ValidateMs: NativeInt;
    PeakMemoryBytes: NativeInt;
    Stats: TBrowserBuildStats;
    ErrorMessage: String;
    CreatedUtc: NativeInt;
    FinishedUtc: NativeInt;
  end;
  TBrowserLearningJobs = array of TBrowserLearningJob;

  TBrowserRevisionInfo = record
    RevisionId: String;
    BaseRevisionId: String;
    Mode: String;
    FormatVersion: Integer;
    IsDefault: Boolean;
    Validated: Boolean;
    ValidationError: String;
    Retained: Boolean;
    PinnedByLiveChats: Integer;
    PinnedByArchivedChats: Integer;
    PinnedByChats: Integer;
    PinnedByJobs: Integer;
    IslandCount: Integer;
    CloudCount: Integer;
    BuilderFingerprint: String;
  end;
  TBrowserRevisions = array of TBrowserRevisionInfo;

  TBrowserReleaseAuditEntry = record
    Utc: NativeInt;
    Actor: String;
    Action: String;
    ModelId: String;
    SourceRevision: String;
    TargetRevision: String;
    ResultText: String;
    Reason: String;
  end;
  TBrowserReleaseAuditEntries = array of TBrowserReleaseAuditEntry;

  TBrowserGroupedBranch = record
    Branch: TBrowserBranchInfo;
    IsChild: Boolean;
  end;
  TBrowserGroupedBranches = array of TBrowserGroupedBranch;

  TMuseBrowserState = class
  private
    FSessionToken: String;
    FAccount: TBrowserAccount;
    FModels: TBrowserModels;
    FSelectedModelId: String;
    FSelectedRevisionId: String;
    FBranches: TBrowserBranches;
    FActiveBranch: TBrowserBranchInfo;
    FTurns: TBrowserTurns;
    FTurnsTotal: Integer;
    FPendingRetry: TBrowserPendingRetry;
    FBusy: Boolean;
    FBusyLabel: String;
    FHistoryOpen: Boolean;
    FAdminOpen: Boolean;
    FAdminTab: String;
    FRawHexPromptMode: Boolean;
    FShowAdvancedOptions: Boolean;
    FAdaptiveWork: Boolean;
    FIncludeArchived: Boolean;
    FHistoryQuery: String;
    FAdminAccounts: TBrowserAccounts;
    FCollections: TBrowserCollections;
    FSelectedCollectionId: String;
    FHasDiff: Boolean;
    FLastDiff: TBrowserCollectionDiff;
    FHasSelection: Boolean;
    FLastSelection: TBrowserSelectionInfo;
    FJobs: TBrowserLearningJobs;
    FAdminModelId: String;
    FModelDefaultRevision: String;
    FRevisions: TBrowserRevisions;
    FAuditEntries: TBrowserReleaseAuditEntries;
    FRequestCounter: Integer;
    procedure SetAdminModelId(const AModelId: String);
    procedure SetSelectedCollectionId(const ACollectionId: String);
  public
    constructor Create;
    procedure ClearAllPrivateState;
    procedure SetSession(const AToken: String; const AAccount: TBrowserAccount);
    function IsSignedIn: Boolean;
    function IsAdmin: Boolean;
    function NextRequestId(const APrefix: String): String;
    procedure SetModels(const AModels: TBrowserModels);
    function FindModel(const AModelId: String;
      out AModel: TBrowserModelInfo): Boolean;
    procedure SelectModel(const AModelId, ARevisionId: String);
    function NeedsModelSwitchPrompt(const ATargetModelId,
      ATargetRevisionId: String): Boolean;
    procedure SetBranches(const ABranches: TBrowserBranches);
    function GroupedBranches: TBrowserGroupedBranches;
    procedure StartFreshBranchLocal(const ABranch: TBrowserBranchInfo);
    procedure SetActiveBranchTurns(const ABranch: TBrowserBranchInfo;
      const ATurns: TBrowserTurns; const ATotal: Integer);
    function BuildTurnRequest(const APromptBytes: TByteArray;
      const AUseOptions: Boolean;
      const AOptions: TBrowserGenOptions): TBrowserGenerateRequest;
    procedure RecordFailedTurn(const ARequest: TBrowserGenerateRequest;
      const AServiceStatus, AErrorMessage: String; const AHasResponse: Boolean;
      const AResponse: TBrowserGenerateResponse);
    procedure RecordCommittedTurn(const ARequest: TBrowserGenerateRequest;
      const AResponse: TBrowserGenerateResponse);
    procedure ToggleTurnRawHex(const AIndex: Integer);
    procedure ToggleTurnDiagnostics(const AIndex: Integer);
    procedure ClearPendingRetry;
    procedure SetAdminAccounts(const AAccounts: TBrowserAccounts);
    procedure SetCollections(const ACollections: TBrowserCollections);
    procedure SetDiff(const ADiff: TBrowserCollectionDiff);
    procedure SetSelection(const ASelection: TBrowserSelectionInfo);
    procedure SetJobs(const AJobs: TBrowserLearningJobs);
    procedure SetModelRevisions(const AModelId, ADefaultRevision: String;
      const ARevisions: TBrowserRevisions);
    procedure SetAuditEntries(const AEntries: TBrowserReleaseAuditEntries);

    property SessionToken: String read FSessionToken;
    property Account: TBrowserAccount read FAccount;
    property Models: TBrowserModels read FModels;
    property SelectedModelId: String read FSelectedModelId
      write FSelectedModelId;
    property SelectedRevisionId: String read FSelectedRevisionId
      write FSelectedRevisionId;
    property Branches: TBrowserBranches read FBranches;
    property ActiveBranch: TBrowserBranchInfo read FActiveBranch
      write FActiveBranch;
    property Turns: TBrowserTurns read FTurns;
    property TurnsTotal: Integer read FTurnsTotal;
    property PendingRetry: TBrowserPendingRetry read FPendingRetry;
    property Busy: Boolean read FBusy write FBusy;
    property BusyLabel: String read FBusyLabel write FBusyLabel;
    property HistoryOpen: Boolean read FHistoryOpen write FHistoryOpen;
    property AdminOpen: Boolean read FAdminOpen write FAdminOpen;
    property AdminTab: String read FAdminTab write FAdminTab;
    property RawHexPromptMode: Boolean read FRawHexPromptMode
      write FRawHexPromptMode;
    property ShowAdvancedOptions: Boolean read FShowAdvancedOptions
      write FShowAdvancedOptions;
    property AdaptiveWork: Boolean read FAdaptiveWork write FAdaptiveWork;
    property IncludeArchived: Boolean read FIncludeArchived
      write FIncludeArchived;
    property HistoryQuery: String read FHistoryQuery write FHistoryQuery;
    property AdminAccounts: TBrowserAccounts read FAdminAccounts;
    property Collections: TBrowserCollections read FCollections;
    property SelectedCollectionId: String read FSelectedCollectionId
      write SetSelectedCollectionId;
    property HasDiff: Boolean read FHasDiff;
    property LastDiff: TBrowserCollectionDiff read FLastDiff;
    property HasSelection: Boolean read FHasSelection;
    property LastSelection: TBrowserSelectionInfo read FLastSelection;
    property Jobs: TBrowserLearningJobs read FJobs;
    property AdminModelId: String read FAdminModelId write SetAdminModelId;
    property ModelDefaultRevision: String read FModelDefaultRevision;
    property Revisions: TBrowserRevisions read FRevisions;
    property AuditEntries: TBrowserReleaseAuditEntries read FAuditEntries;
  end;

function DefaultBrowserGenOptions: TBrowserGenOptions;
function CopyBytes(const ASource: TByteArray): TByteArray;
function BytesEqual(const ALeft, ARight: TByteArray): Boolean;
function EncodeBase64(const ABytes: TByteArray): String;
function DecodeBase64(const AText: String; out ABytes: TByteArray): Boolean;
function EncodeUtf8Bytes(const AText: String): TByteArray;
function DecodeUtf8Lossy(const ABytes: TByteArray): String;
function HasBinaryOrInvalidUtf8(const ABytes: TByteArray): Boolean;
function FormatHexDump(const ABytes: TByteArray): String;
function TryParseHexBytes(const AHex: String; out ABytes: TByteArray;
  out AError: String): Boolean;
function FormatByteCount(const ACount: NativeInt): String;
function DescribeTurnOutcome(const AHasCandidate: Boolean;
  const AReason: String; const AReplyLength: NativeInt;
  const ADiag: TBrowserContextDiag;
  const ACloudLimited: Boolean): TOutcomePresentation;
function DescribeFailedOutcome(const AServiceStatus, AErrorMessage: String;
  const AHasResponse: Boolean;
  const AResponse: TBrowserGenerateResponse): TOutcomePresentation;
function FormatDiagnosticsText(const ATurn: TBrowserTurn): String;

implementation

const
  CBase64Alphabet =
    'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/';
  CHexDigits = '0123456789ABCDEF';

function DefaultBrowserGenOptions: TBrowserGenOptions;
begin
  Result := Default(TBrowserGenOptions);
  Result.Seed := 42;
  Result.MaxRounds := 16;
  Result.MaxBytes := 256;
  Result.MaxBacktracks := 64;
  Result.LookupProbes := 1024;
  Result.LookupIslands := 64;
  Result.LookupLinks := 4096;
  Result.LookupDepth := 3;
  Result.CloudEnabled := True;
  Result.CloudProbes := 256;
  Result.CloudClouds := 32;
  Result.CloudTransitions := 128;
  Result.CloudMaxActiveStates := 16;
  Result.CloudUseSpatialBias := False;
  Result.CloudUseInCollapse := True;
  Result.CloudUseScoring := True;
end;

function CopyBytes(const ASource: TByteArray): TByteArray;
var
  I: Integer;
begin
  Result := nil;
  SetLength(Result, Length(ASource));
  for I := 0 to Length(ASource) - 1 do
  begin
    Result[I] := ASource[I];
  end;
end;

function BytesEqual(const ALeft, ARight: TByteArray): Boolean;
var
  I: Integer;
begin
  if Length(ALeft) <> Length(ARight) then
  begin
    Exit(False);
  end;
  for I := 0 to Length(ALeft) - 1 do
  begin
    if ALeft[I] <> ARight[I] then
    begin
      Exit(False);
    end;
  end;
  Result := True;
end;

function EncodeBase64(const ABytes: TByteArray): String;
var
  I: Integer;
  LB0: Integer;
  LB1: Integer;
  LB2: Integer;
  LLen: Integer;
  LRem: Integer;
  LTrip: Integer;
begin
  LLen := Length(ABytes);
  if LLen = 0 then
  begin
    Exit('');
  end;
  Result := '';
  I := 0;
  while I + 2 < LLen do
  begin
    LB0 := ABytes[I];
    LB1 := ABytes[I + 1];
    LB2 := ABytes[I + 2];
    LTrip := (LB0 shl 16) or (LB1 shl 8) or LB2;
    Result := Result +
      CBase64Alphabet[((LTrip shr 18) and 63) + 1] +
      CBase64Alphabet[((LTrip shr 12) and 63) + 1] +
      CBase64Alphabet[((LTrip shr 6) and 63) + 1] +
      CBase64Alphabet[(LTrip and 63) + 1];
    Inc(I, 3);
  end;
  LRem := LLen - I;
  if LRem = 1 then
  begin
    LB0 := ABytes[I];
    LTrip := LB0 shl 16;
    Result := Result +
      CBase64Alphabet[((LTrip shr 18) and 63) + 1] +
      CBase64Alphabet[((LTrip shr 12) and 63) + 1] + '==';
  end
  else if LRem = 2 then
  begin
    LB0 := ABytes[I];
    LB1 := ABytes[I + 1];
    LTrip := (LB0 shl 16) or (LB1 shl 8);
    Result := Result +
      CBase64Alphabet[((LTrip shr 18) and 63) + 1] +
      CBase64Alphabet[((LTrip shr 12) and 63) + 1] +
      CBase64Alphabet[((LTrip shr 6) and 63) + 1] + '=';
  end;
end;

function Base64Value(const AChar: Char): Integer;
begin
  if (AChar >= 'A') and (AChar <= 'Z') then
  begin
    Exit(Ord(AChar) - Ord('A'));
  end;
  if (AChar >= 'a') and (AChar <= 'z') then
  begin
    Exit(Ord(AChar) - Ord('a') + 26);
  end;
  if (AChar >= '0') and (AChar <= '9') then
  begin
    Exit(Ord(AChar) - Ord('0') + 52);
  end;
  if AChar = '+' then
  begin
    Exit(62);
  end;
  if AChar = '/' then
  begin
    Exit(63);
  end;
  Result := -1;
end;

function DecodeBase64(const AText: String; out ABytes: TByteArray): Boolean;
var
  I: Integer;
  LCount: Integer;
  LLen: Integer;
  LOutPos: Integer;
  LPad: Integer;
  LV0: Integer;
  LV1: Integer;
  LV2: Integer;
  LV3: Integer;
begin
  SetLength(ABytes, 0);
  LLen := Length(AText);
  if LLen = 0 then
  begin
    Exit(True);
  end;
  if (LLen mod 4) <> 0 then
  begin
    Exit(False);
  end;
  LPad := 0;
  if AText[LLen] = '=' then
  begin
    Inc(LPad);
    if AText[LLen - 1] = '=' then
    begin
      Inc(LPad);
    end;
  end;
  LCount := (LLen div 4) * 3 - LPad;
  SetLength(ABytes, LCount);
  LOutPos := 0;
  I := 1;
  while I <= LLen do
  begin
    LV0 := Base64Value(AText[I]);
    LV1 := Base64Value(AText[I + 1]);
    if (LV0 < 0) or (LV1 < 0) then
    begin
      SetLength(ABytes, 0);
      Exit(False);
    end;
    if (I + 3 = LLen) and (AText[I + 2] = '=') then
    begin
      if AText[I + 3] <> '=' then
      begin
        SetLength(ABytes, 0);
        Exit(False);
      end;
      if (LV1 and 15) <> 0 then
      begin
        SetLength(ABytes, 0);
        Exit(False);
      end;
      ABytes[LOutPos] := Byte((LV0 shl 2) or (LV1 shr 4));
      Inc(LOutPos);
    end
    else if (I + 3 = LLen) and (AText[I + 3] = '=') then
    begin
      LV2 := Base64Value(AText[I + 2]);
      if (LV2 < 0) or ((LV2 and 3) <> 0) then
      begin
        SetLength(ABytes, 0);
        Exit(False);
      end;
      ABytes[LOutPos] := Byte((LV0 shl 2) or (LV1 shr 4));
      ABytes[LOutPos + 1] := Byte(((LV1 and 15) shl 4) or (LV2 shr 2));
      Inc(LOutPos, 2);
    end
    else
    begin
      LV2 := Base64Value(AText[I + 2]);
      LV3 := Base64Value(AText[I + 3]);
      if (LV2 < 0) or (LV3 < 0) then
      begin
        SetLength(ABytes, 0);
        Exit(False);
      end;
      ABytes[LOutPos] := Byte((LV0 shl 2) or (LV1 shr 4));
      ABytes[LOutPos + 1] := Byte(((LV1 and 15) shl 4) or (LV2 shr 2));
      ABytes[LOutPos + 2] := Byte(((LV2 and 3) shl 6) or LV3);
      Inc(LOutPos, 3);
    end;
    Inc(I, 4);
  end;
  Result := True;
end;

procedure AppendByte(var ABytes: TByteArray; var ACount: Integer;
  const AValue: Byte);
var
  LNewCap: Integer;
begin
  if ACount >= Length(ABytes) then
  begin
    LNewCap := Length(ABytes) * 2;
    if LNewCap < 32 then
    begin
      LNewCap := 32;
    end;
    SetLength(ABytes, LNewCap);
  end;
  ABytes[ACount] := AValue;
  Inc(ACount);
end;

function EncodeUtf8Bytes(const AText: String): TByteArray;
var
  I: Integer;
  LCode: Integer;
  LCount: Integer;
  LHi: Integer;
  LLen: Integer;
  LLo: Integer;
begin
  Result := nil;
  LLen := Length(AText);
  if LLen = 0 then
  begin
    Exit;
  end;
  SetLength(Result, LLen);
  LCount := 0;
  I := 1;
  while I <= LLen do
  begin
    LCode := Ord(AText[I]);
    if (LCode >= $D800) and (LCode <= $DBFF) and (I < LLen) then
    begin
      LHi := LCode;
      LLo := Ord(AText[I + 1]);
      if (LLo >= $DC00) and (LLo <= $DFFF) then
      begin
        LCode := $10000 + ((LHi - $D800) shl 10) + (LLo - $DC00);
        Inc(I);
      end
      else
      begin
        LCode := $FFFD;
      end;
    end
    else if (LCode >= $D800) and (LCode <= $DFFF) then
    begin
      LCode := $FFFD;
    end;

    if LCode <= $7F then
    begin
      AppendByte(Result, LCount, Byte(LCode));
    end
    else if LCode <= $7FF then
    begin
      AppendByte(Result, LCount, Byte($C0 or (LCode shr 6)));
      AppendByte(Result, LCount, Byte($80 or (LCode and $3F)));
    end
    else if LCode <= $FFFF then
    begin
      AppendByte(Result, LCount, Byte($E0 or (LCode shr 12)));
      AppendByte(Result, LCount, Byte($80 or ((LCode shr 6) and $3F)));
      AppendByte(Result, LCount, Byte($80 or (LCode and $3F)));
    end
    else
    begin
      AppendByte(Result, LCount, Byte($F0 or (LCode shr 18)));
      AppendByte(Result, LCount, Byte($80 or ((LCode shr 12) and $3F)));
      AppendByte(Result, LCount, Byte($80 or ((LCode shr 6) and $3F)));
      AppendByte(Result, LCount, Byte($80 or (LCode and $3F)));
    end;
    Inc(I);
  end;
  SetLength(Result, LCount);
end;

function CodePointToUtf16(const ACode: Integer): String;
var
  LAdjusted: Integer;
  LHi: Integer;
  LLo: Integer;
begin
  if ACode <= $FFFF then
  begin
    Exit(Chr(ACode));
  end;
  LAdjusted := ACode - $10000;
  LHi := $D800 + (LAdjusted shr 10);
  LLo := $DC00 + (LAdjusted and $3FF);
  Result := Chr(LHi) + Chr(LLo);
end;

function DecodeUtf8Lossy(const ABytes: TByteArray): String;
var
  I: Integer;
  LB0: Integer;
  LB1: Integer;
  LB2: Integer;
  LB3: Integer;
  LCode: Integer;
  LLen: Integer;
begin
  Result := '';
  LLen := Length(ABytes);
  I := 0;
  while I < LLen do
  begin
    LB0 := ABytes[I];
    if LB0 = 0 then
    begin
      Result := Result + Chr($FFFD);
      Inc(I);
    end
    else if LB0 <= $7F then
    begin
      Result := Result + Chr(LB0);
      Inc(I);
    end
    else if (LB0 >= $C2) and (LB0 <= $DF) then
    begin
      if (I + 1 < LLen) and ((ABytes[I + 1] and $C0) = $80) then
      begin
        LB1 := ABytes[I + 1];
        LCode := ((LB0 and $1F) shl 6) or (LB1 and $3F);
        Result := Result + CodePointToUtf16(LCode);
        Inc(I, 2);
      end
      else
      begin
        Result := Result + Chr($FFFD);
        Inc(I);
      end;
    end
    else if (LB0 >= $E0) and (LB0 <= $EF) then
    begin
      if (I + 2 < LLen) and ((ABytes[I + 1] and $C0) = $80) and
          ((ABytes[I + 2] and $C0) = $80) then
      begin
        LB1 := ABytes[I + 1];
        LB2 := ABytes[I + 2];
        LCode := ((LB0 and $0F) shl 12) or ((LB1 and $3F) shl 6) or
          (LB2 and $3F);
        if (LCode < $800) or ((LCode >= $D800) and (LCode <= $DFFF)) then
        begin
          Result := Result + Chr($FFFD);
          Inc(I);
        end
        else
        begin
          Result := Result + CodePointToUtf16(LCode);
          Inc(I, 3);
        end;
      end
      else
      begin
        Result := Result + Chr($FFFD);
        Inc(I);
      end;
    end
    else if (LB0 >= $F0) and (LB0 <= $F4) then
    begin
      if (I + 3 < LLen) and ((ABytes[I + 1] and $C0) = $80) and
          ((ABytes[I + 2] and $C0) = $80) and
          ((ABytes[I + 3] and $C0) = $80) then
      begin
        LB1 := ABytes[I + 1];
        LB2 := ABytes[I + 2];
        LB3 := ABytes[I + 3];
        LCode := ((LB0 and $07) shl 18) or ((LB1 and $3F) shl 12) or
          ((LB2 and $3F) shl 6) or (LB3 and $3F);
        if (LCode < $10000) or (LCode > $10FFFF) then
        begin
          Result := Result + Chr($FFFD);
          Inc(I);
        end
        else
        begin
          Result := Result + CodePointToUtf16(LCode);
          Inc(I, 4);
        end;
      end
      else
      begin
        Result := Result + Chr($FFFD);
        Inc(I);
      end;
    end
    else
    begin
      Result := Result + Chr($FFFD);
      Inc(I);
    end;
  end;
end;

function HasBinaryOrInvalidUtf8(const ABytes: TByteArray): Boolean;
var
  I: Integer;
  LB0: Integer;
  LB1: Integer;
  LB2: Integer;
  LB3: Integer;
  LCode: Integer;
  LLen: Integer;
begin
  LLen := Length(ABytes);
  I := 0;
  while I < LLen do
  begin
    LB0 := ABytes[I];
    if LB0 = 0 then
    begin
      Exit(True);
    end;
    if LB0 <= $7F then
    begin
      Inc(I);
    end
    else if (LB0 >= $C2) and (LB0 <= $DF) then
    begin
      if (I + 1 >= LLen) or ((ABytes[I + 1] and $C0) <> $80) then
      begin
        Exit(True);
      end;
      Inc(I, 2);
    end
    else if (LB0 >= $E0) and (LB0 <= $EF) then
    begin
      if (I + 2 >= LLen) or ((ABytes[I + 1] and $C0) <> $80) or
          ((ABytes[I + 2] and $C0) <> $80) then
      begin
        Exit(True);
      end;
      LB1 := ABytes[I + 1];
      LB2 := ABytes[I + 2];
      LCode := ((LB0 and $0F) shl 12) or ((LB1 and $3F) shl 6) or
        (LB2 and $3F);
      if (LCode < $800) or ((LCode >= $D800) and (LCode <= $DFFF)) then
      begin
        Exit(True);
      end;
      Inc(I, 3);
    end
    else if (LB0 >= $F0) and (LB0 <= $F4) then
    begin
      if (I + 3 >= LLen) or ((ABytes[I + 1] and $C0) <> $80) or
          ((ABytes[I + 2] and $C0) <> $80) or
          ((ABytes[I + 3] and $C0) <> $80) then
      begin
        Exit(True);
      end;
      LB1 := ABytes[I + 1];
      LB2 := ABytes[I + 2];
      LB3 := ABytes[I + 3];
      LCode := ((LB0 and $07) shl 18) or ((LB1 and $3F) shl 12) or
        ((LB2 and $3F) shl 6) or (LB3 and $3F);
      if (LCode < $10000) or (LCode > $10FFFF) then
      begin
        Exit(True);
      end;
      Inc(I, 4);
    end
    else
    begin
      Exit(True);
    end;
  end;
  Result := False;
end;

function ByteToHex(const AValue: Byte): String;
begin
  Result := CHexDigits[(AValue shr 4) + 1] + CHexDigits[(AValue and 15) + 1];
end;

function FormatHexDump(const ABytes: TByteArray): String;
var
  I: Integer;
  J: Integer;
  LAscii: String;
  LB: Byte;
  LHex: String;
  LLen: Integer;
  LRowEnd: Integer;
begin
  LLen := Length(ABytes);
  if LLen = 0 then
  begin
    Exit('(empty: 0 bytes)');
  end;
  Result := '';
  I := 0;
  while I < LLen do
  begin
    LRowEnd := I + 16;
    if LRowEnd > LLen then
    begin
      LRowEnd := LLen;
    end;
    LHex := '';
    LAscii := '';
    for J := I to I + 15 do
    begin
      if J < LRowEnd then
      begin
        LB := ABytes[J];
        LHex := LHex + ByteToHex(LB) + ' ';
        if (LB >= 32) and (LB <= 126) then
        begin
          LAscii := LAscii + Chr(LB);
        end
        else
        begin
          LAscii := LAscii + '.';
        end;
      end
      else
      begin
        LHex := LHex + '   ';
      end;
      if J = I + 7 then
      begin
        LHex := LHex + ' ';
      end;
    end;
    if I > 0 then
    begin
      Result := Result + #10;
    end;
    Result := Result + LowerCase(IntToHex(I, 4)) + '  ' + LHex + ' |' +
      LAscii + '|';
    Inc(I, 16);
  end;
end;

function HexNibble(const AChar: Char): Integer;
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

function TryParseHexBytes(const AHex: String; out ABytes: TByteArray;
  out AError: String): Boolean;
var
  I: Integer;
  LChar: Char;
  LClean: String;
  LHi: Integer;
  LLen: Integer;
  LLo: Integer;
begin
  SetLength(ABytes, 0);
  AError := '';
  LClean := '';
  LLen := Length(AHex);
  I := 1;
  while I <= LLen do
  begin
    LChar := AHex[I];
    if (LChar = ' ') or (LChar = #9) or (LChar = #10) or (LChar = #13) or
        (LChar = ',') or (LChar = ':') or (LChar = '-') then
    begin
      Inc(I);
    end
    else if (LChar = '0') and (I < LLen) and
        ((AHex[I + 1] = 'x') or (AHex[I + 1] = 'X')) then
    begin
      Inc(I, 2);
    end
    else if HexNibble(LChar) >= 0 then
    begin
      LClean := LClean + LChar;
      Inc(I);
    end
    else
    begin
      AError := 'Invalid hex character at position ' + IntToStr(I) + '.';
      Exit(False);
    end;
  end;
  if (Length(LClean) mod 2) <> 0 then
  begin
    AError := 'Hex input must contain an even number of hex digits.';
    Exit(False);
  end;
  SetLength(ABytes, Length(LClean) div 2);
  for I := 0 to Length(ABytes) - 1 do
  begin
    LHi := HexNibble(LClean[I * 2 + 1]);
    LLo := HexNibble(LClean[I * 2 + 2]);
    ABytes[I] := Byte((LHi shl 4) or LLo);
  end;
  Result := True;
end;

function FormatByteCount(const ACount: NativeInt): String;
begin
  if ACount = 1 then
  begin
    Result := '1 byte';
  end
  else
  begin
    Result := IntToStr(ACount) + ' bytes';
  end;
end;

function DescribeTurnOutcome(const AHasCandidate: Boolean;
  const AReason: String; const AReplyLength: NativeInt;
  const ADiag: TBrowserContextDiag;
  const ACloudLimited: Boolean): TOutcomePresentation;
begin
  Result := Default(TOutcomePresentation);
  if ADiag.NeutralRebind then
  begin
    Result.Kind := obkNeutralRebind;
    Result.BadgeLabel := 'Model Switched (Neutral Rebind)';
    Result.BadgeCssClass := 'muse-badge muse-badge-info';
    Result.SummaryText :=
      'Model changed cleanly without carrying stale source bindings.';
    Result.SuggestRetry := False;
    Exit;
  end;

  if AHasCandidate and (AReason = 'complete') then
  begin
    if AReplyLength = 0 then
    begin
      Result.Kind := obkCompleteEmpty;
      Result.BadgeLabel := 'Completed Empty (0 bytes)';
      Result.BadgeCssClass := 'muse-badge muse-badge-ok';
      Result.SummaryText := 'Empty reply';
    end
    else if ADiag.Generation.SearchLimited then
    begin
      Result.Kind := obkCompleteSearchLimited;
      Result.BadgeLabel := 'Complete · Search Limited';
      Result.BadgeCssClass := 'muse-badge muse-badge-ok';
      Result.SummaryText := 'Search-limited completion';
      if (ADiag.Generation.Budget <> '') and
          (ADiag.Generation.Budget <> 'none') then
      begin
        Result.SecondaryBadge := 'Budget: ' + ADiag.Generation.Budget;
        Result.SecondaryCssClass := 'muse-badge muse-badge-warn';
      end
      else
      begin
        Result.SecondaryBadge := 'Search Limited';
        Result.SecondaryCssClass := 'muse-badge muse-badge-warn';
      end;
    end
    else if ADiag.Generation.LookupUnavailable then
    begin
      Result.Kind := obkCompleteLookupLimited;
      Result.BadgeLabel := 'Complete';
      Result.BadgeCssClass := 'muse-badge muse-badge-ok';
      Result.SecondaryBadge := 'Some model data unavailable';
      Result.SecondaryCssClass := 'muse-badge muse-badge-warn';
      Result.SummaryText := 'Some model data unavailable';
    end
    else if ADiag.Generation.LookupLimited then
    begin
      Result.Kind := obkCompleteLookupLimited;
      Result.BadgeLabel := 'Complete';
      Result.BadgeCssClass := 'muse-badge muse-badge-ok';
      Result.SecondaryBadge := 'Limited search';
      Result.SecondaryCssClass := 'muse-badge muse-badge-warn';
      Result.SummaryText := 'Limited search';
    end
    else
    begin
      Result.Kind := obkComplete;
      Result.BadgeLabel := 'Complete';
      Result.BadgeCssClass := 'muse-badge muse-badge-ok';
      Result.SummaryText := 'Complete';
    end;
    if ACloudLimited and (Result.SecondaryBadge = '') then
    begin
      Result.SecondaryBadge := 'Cloud Limited';
      Result.SecondaryCssClass := 'muse-badge muse-badge-warn';
    end;
    Result.SuggestRetry := False;
    Exit;
  end;

  if AHasCandidate then
  begin
    Result.Kind := obkPartial;
    Result.BadgeLabel := 'Best-Effort Partial';
    Result.BadgeCssClass := 'muse-badge muse-badge-warn';
    Result.SummaryText := 'Partial reply (' + AReason + ')';
    if AReason = 'unavailable' then
    begin
      Result.SecondaryBadge := 'Read Unavailable';
      Result.SecondaryCssClass := 'muse-badge muse-badge-err';
    end
    else if (ADiag.Generation.Budget <> '') and
        (ADiag.Generation.Budget <> 'none') then
    begin
      Result.SecondaryBadge := 'Budget: ' + ADiag.Generation.Budget;
      Result.SecondaryCssClass := 'muse-badge muse-badge-warn';
    end
    else if ACloudLimited then
    begin
      Result.SecondaryBadge := 'Cloud Limited';
      Result.SecondaryCssClass := 'muse-badge muse-badge-warn';
    end;
    Result.SuggestRetry := True;
    Exit;
  end;

  if (AReason = 'budget') or ACloudLimited or
      (ADiag.Generation.Budget = 'extent') or
      (ADiag.Generation.Budget = 'lookup') then
  begin
    Result.Kind := obkNoCandidateExhausted;
    Result.BadgeLabel := 'No Candidate · Hard Exhausted';
    Result.BadgeCssClass := 'muse-badge muse-badge-err';
    if ADiag.Generation.Budget = 'lookup' then
    begin
      Result.SummaryText := 'Search limit reached. Raise the limit in Options and press Send.';
    end
    else
    begin
      Result.SummaryText := 'Reply limit reached. Raise the limit in Options and press Send.';
    end;
    Result.SuggestRetry := True;
    Exit;
  end;

  Result.Kind := obkNoCandidate;
  Result.BadgeLabel := 'No Candidate';
  Result.BadgeCssClass := 'muse-badge muse-badge-err';
  Result.SummaryText := 'Muse could not form a reply. Edit the prompt or retry.';
  Result.SuggestRetry := True;
end;

function DescribeFailedOutcome(const AServiceStatus, AErrorMessage: String;
  const AHasResponse: Boolean;
  const AResponse: TBrowserGenerateResponse): TOutcomePresentation;
var
  LCtxStatus: String;
begin
  Result := Default(TOutcomePresentation);
  LCtxStatus := '';
  if AHasResponse then
  begin
    LCtxStatus := AResponse.Diagnostic.Status;
  end;

  if (AServiceStatus = 'damaged') or (LCtxStatus = 'damaged') then
  begin
    Result.Kind := obkError;
    Result.BadgeLabel := 'Unavailable / Damaged / Conflict';
    Result.BadgeCssClass := 'muse-badge muse-badge-err';
    Result.SummaryText := 'Model data failed verification. Ask an administrator.';
    Result.SuggestRetry := True;
    Exit;
  end;

  if (AServiceStatus = 'incompatible') or (LCtxStatus = 'incompatible') then
  begin
    Result.Kind := obkError;
    Result.BadgeLabel := 'Unavailable / Damaged / Conflict';
    Result.BadgeCssClass := 'muse-badge muse-badge-err';
    Result.SummaryText := 'This branch cannot be used with the selected model.';
    Result.SuggestRetry := False;
    Exit;
  end;

  if (AServiceStatus = 'unavailable') or (LCtxStatus = 'unavailable') or
      (AServiceStatus = 'network_error') then
  begin
    Result.Kind := obkError;
    Result.BadgeLabel := 'Unavailable / Damaged / Conflict';
    Result.BadgeCssClass := 'muse-badge muse-badge-err';
    Result.SummaryText := 'The model is temporarily unavailable. Try again.';
    Result.SuggestRetry := True;
    Exit;
  end;

  if AServiceStatus = 'conflict' then
  begin
    Result.Kind := obkError;
    Result.BadgeLabel := 'Unavailable / Damaged / Conflict';
    Result.BadgeCssClass := 'muse-badge muse-badge-err';
    Result.SummaryText :=
      'Branch tip or request identity conflict. Refresh or retry unchanged.';
    Result.SuggestRetry := True;
    Exit;
  end;

  if LCtxStatus = 'frame_limit' then
  begin
    Result.Kind := obkError;
    Result.BadgeLabel := 'Unavailable / Damaged / Conflict';
    Result.BadgeCssClass := 'muse-badge muse-badge-err';
    Result.SummaryText :=
      'This conversation reached its turn limit. Start a new chat.';
    Result.SuggestRetry := False;
    Exit;
  end;

  if LCtxStatus = 'too_large' then
  begin
    Result.Kind := obkError;
    Result.BadgeLabel := 'Unavailable / Damaged / Conflict';
    Result.BadgeCssClass := 'muse-badge muse-badge-err';
    Result.SummaryText :=
      'This conversation is too large to save. Start a new chat.';
    Result.SuggestRetry := False;
    Exit;
  end;

  if (AServiceStatus = 'not_found') or (LCtxStatus = 'missing') then
  begin
    Result.Kind := obkError;
    Result.BadgeLabel := 'Unavailable / Damaged / Conflict';
    Result.BadgeCssClass := 'muse-badge muse-badge-err';
    Result.SummaryText := 'This branch or revision is no longer available.';
    Result.SuggestRetry := False;
    Exit;
  end;

  if LCtxStatus = 'invalid_snapshot' then
  begin
    Result.Kind := obkError;
    Result.BadgeLabel := 'Unavailable / Damaged / Conflict';
    Result.BadgeCssClass := 'muse-badge muse-badge-err';
    Result.SummaryText := 'This saved conversation failed integrity checks.';
    Result.SuggestRetry := False;
    Exit;
  end;

  if (AServiceStatus = 'invalid_request') or (LCtxStatus = 'invalid_request') then
  begin
    Result.Kind := obkError;
    Result.BadgeLabel := 'Unavailable / Damaged / Conflict';
    Result.BadgeCssClass := 'muse-badge muse-badge-err';
    Result.SummaryText := 'This request is invalid. Check its settings.';
    Result.SuggestRetry := False;
    Exit;
  end;

  if (AServiceStatus = 'no_candidate') or (LCtxStatus = 'no_candidate') then
  begin
    if AHasResponse then
    begin
      Result := DescribeTurnOutcome(False, AResponse.Reason, 0,
        AResponse.Diagnostic, AResponse.Graph.CloudLimited);
    end
    else
    begin
      Result.Kind := obkNoCandidate;
      Result.BadgeLabel := 'No Candidate';
      Result.BadgeCssClass := 'muse-badge muse-badge-err';
      Result.SummaryText :=
        'Muse could not form a reply. Edit the prompt or retry.';
      Result.SuggestRetry := True;
    end;
    Exit;
  end;

  Result.Kind := obkError;
  Result.BadgeLabel := 'Unavailable / Damaged / Conflict';
  Result.BadgeCssClass := 'muse-badge muse-badge-err';
  if AErrorMessage <> '' then
  begin
    Result.SummaryText := AErrorMessage;
  end
  else
  begin
    Result.SummaryText := 'Request failed without committing a turn.';
  end;
  Result.SuggestRetry := True;
end;

function BoolText(const AValue: Boolean): String;
begin
  if AValue then
  begin
    Result := 'true';
  end
  else
  begin
    Result := 'false';
  end;
end;

function FormatDiagnosticsText(const ATurn: TBrowserTurn): String;
begin
  Result :=
    'turn_id: ' + ATurn.TurnId + #10 +
    'branch_id: ' + ATurn.BranchId + #10 +
    'parent_turn_id: ' + ATurn.ParentTurnId + #10 +
    'request_id: ' + ATurn.RequestId + #10 +
    'model: ' + ATurn.ModelId + ' @ ' + ATurn.RevisionId + #10 +
    'graph_ref: ' + ATurn.SnapshotRef + ' (v' +
      IntToStr(ATurn.SnapshotVersion) + ')' + #10 +
    'parent_graph_ref: ' + ATurn.ParentSnapshotRef + #10 +
    'prompt_byte_length: ' + IntToStr(ATurn.PromptByteLength) + #10 +
    'reply_byte_length: ' + IntToStr(ATurn.ReplyByteLength) + #10 +
    'has_candidate: ' + BoolText(ATurn.HasCandidate) + #10 +
    'reason: ' + ATurn.Reason + #10 +
    'context_status: ' + ATurn.Diagnostic.Status + #10 +
    'rebound: ' + BoolText(ATurn.Diagnostic.Rebound) +
      ' | neutral_rebind: ' + BoolText(ATurn.Diagnostic.NeutralRebind) + #10 +
    'search_limited: ' + BoolText(ATurn.Diagnostic.Generation.SearchLimited) +
      ' | lookup_limited: ' +
      BoolText(ATurn.Diagnostic.Generation.LookupLimited) +
      ' | lookup_unavailable: ' +
      BoolText(ATurn.Diagnostic.Generation.LookupUnavailable) + #10 +
    'read_status: ' + ATurn.Diagnostic.Generation.ReadStatus +
      ' | budget: ' + ATurn.Diagnostic.Generation.Budget + #10 +
    'graph_rounds: ' + IntToStr(ATurn.Graph.Rounds) +
      ' | reads: ' + IntToStr(ATurn.Graph.Reads) +
      ' | reopened: ' + IntToStr(ATurn.Graph.Reopened) +
      ' | unresolved: ' + IntToStr(ATurn.Graph.Unresolved) + #10 +
    'nodes: ' + IntToStr(ATurn.Graph.NodeCount) +
      ' (open: ' + IntToStr(ATurn.Graph.OpenNodeCount) + ')' +
      ' | active_clouds: ' + IntToStr(ATurn.Graph.ActiveCloudCount) +
      ' | cloud_reads: ' + IntToStr(ATurn.Graph.CloudReads) +
      ' | cloud_limited: ' + BoolText(ATurn.Graph.CloudLimited);
  if ATurn.Diagnostic.Message <> '' then
  begin
    Result := Result + #10 + 'diagnostic_message: ' + ATurn.Diagnostic.Message;
  end;
end;

{ TMuseBrowserState }

constructor TMuseBrowserState.Create;
begin
  inherited Create;
  FRequestCounter := 0;
  ClearAllPrivateState;
end;

procedure TMuseBrowserState.ClearAllPrivateState;
begin
  FSessionToken := '';
  FAccount := Default(TBrowserAccount);
  SetLength(FModels, 0);
  FSelectedModelId := '';
  FSelectedRevisionId := '';
  SetLength(FBranches, 0);
  FActiveBranch := Default(TBrowserBranchInfo);
  SetLength(FTurns, 0);
  FTurnsTotal := 0;
  FPendingRetry := Default(TBrowserPendingRetry);
  FBusy := False;
  FBusyLabel := '';
  FHistoryOpen := False;
  FAdminOpen := False;
  FAdminTab := 'accounts';
  FRawHexPromptMode := False;
  FShowAdvancedOptions := False;
  FAdaptiveWork := True;
  FIncludeArchived := False;
  FHistoryQuery := '';
  SetLength(FAdminAccounts, 0);
  SetLength(FCollections, 0);
  FSelectedCollectionId := '';
  FHasDiff := False;
  FLastDiff := Default(TBrowserCollectionDiff);
  FHasSelection := False;
  FLastSelection := Default(TBrowserSelectionInfo);
  SetLength(FJobs, 0);
  FAdminModelId := '';
  FModelDefaultRevision := '';
  SetLength(FRevisions, 0);
  SetLength(FAuditEntries, 0);
end;

procedure TMuseBrowserState.SetSession(const AToken: String;
  const AAccount: TBrowserAccount);
begin
  ClearAllPrivateState;
  FSessionToken := AToken;
  FAccount := AAccount;
end;

function TMuseBrowserState.IsSignedIn: Boolean;
begin
  Result := (FSessionToken <> '') and (FAccount.Username <> '');
end;

function TMuseBrowserState.IsAdmin: Boolean;
begin
  Result := IsSignedIn and (FAccount.Role = 'admin');
end;

function TMuseBrowserState.NextRequestId(const APrefix: String): String;
var
  {$ifdef PAS2JS}
  LTick: NativeInt;
  {$else}
  LTick: Int64;
  {$endif}
  LRand: Integer;
begin
  Inc(FRequestCounter);
  LTick := Round(Now * 86400000.0);
  LRand := Random(1000000);
  Result := APrefix + '_' + IntToStr(LTick) + '_' + IntToStr(FRequestCounter) +
    '_' + IntToStr(LRand);
end;

procedure TMuseBrowserState.SetModels(const AModels: TBrowserModels);
var
  I: Integer;
  J: Integer;
  LCurrentModel: TBrowserModelInfo;
  LHasCurrent: Boolean;
  LRevValid: Boolean;
begin
  SetLength(FModels, Length(AModels));
  for I := 0 to Length(AModels) - 1 do
  begin
    FModels[I].ModelId := AModels[I].ModelId;
    FModels[I].DefaultRevision := AModels[I].DefaultRevision;
    SetLength(FModels[I].Revisions, Length(AModels[I].Revisions));
    for J := 0 to Length(AModels[I].Revisions) - 1 do
    begin
      FModels[I].Revisions[J] := AModels[I].Revisions[J];
    end;
  end;

  if Length(FModels) = 0 then
  begin
    FSelectedModelId := '';
    FSelectedRevisionId := '';
    SetAdminModelId('');
    Exit;
  end;

  LHasCurrent := FindModel(FSelectedModelId, LCurrentModel);
  if not LHasCurrent then
  begin
    FSelectedModelId := FModels[0].ModelId;
    LCurrentModel := FModels[0];
  end;

  LRevValid := False;
  for I := 0 to Length(LCurrentModel.Revisions) - 1 do
  begin
    if LCurrentModel.Revisions[I] = FSelectedRevisionId then
    begin
      LRevValid := True;
      Break;
    end;
  end;
  if not LRevValid then
  begin
    if LCurrentModel.DefaultRevision <> '' then
    begin
      FSelectedRevisionId := LCurrentModel.DefaultRevision;
    end
    else if Length(LCurrentModel.Revisions) > 0 then
    begin
      FSelectedRevisionId := LCurrentModel.Revisions[0];
    end
    else
    begin
      FSelectedRevisionId := '';
    end;
  end;

  if (FAdminModelId = '') or (not FindModel(FAdminModelId, LCurrentModel)) then
  begin
    SetAdminModelId(FModels[0].ModelId);
  end;
end;

function TMuseBrowserState.FindModel(const AModelId: String;
  out AModel: TBrowserModelInfo): Boolean;
var
  I: Integer;
begin
  AModel := Default(TBrowserModelInfo);
  for I := 0 to Length(FModels) - 1 do
  begin
    if FModels[I].ModelId = AModelId then
    begin
      AModel := FModels[I];
      Exit(True);
    end;
  end;
  Result := False;
end;

procedure TMuseBrowserState.SelectModel(const AModelId, ARevisionId: String);
var
  LModel: TBrowserModelInfo;
begin
  { An empty persisted branch is still pinned to its original model. }
  if (FSelectedModelId <> AModelId) or (FSelectedRevisionId <> ARevisionId) then
  begin
    ClearPendingRetry;
    if (FActiveBranch.BranchId <> '') and (FActiveBranch.TipTurnId = '') then
    begin
      StartFreshBranchLocal(Default(TBrowserBranchInfo));
    end;
  end;
  FSelectedModelId := AModelId;
  if ARevisionId <> '' then
  begin
    FSelectedRevisionId := ARevisionId;
  end
  else if FindModel(AModelId, LModel) then
  begin
    if LModel.DefaultRevision <> '' then
    begin
      FSelectedRevisionId := LModel.DefaultRevision;
    end
    else if Length(LModel.Revisions) > 0 then
    begin
      FSelectedRevisionId := LModel.Revisions[0];
    end
    else
    begin
      FSelectedRevisionId := '';
    end;
  end
  else
  begin
    FSelectedRevisionId := '';
  end;
end;

function TMuseBrowserState.NeedsModelSwitchPrompt(const ATargetModelId,
  ATargetRevisionId: String): Boolean;
begin
  Result := (FActiveBranch.BranchId <> '') and
    ((FActiveBranch.TipTurnId <> '') or (Length(FTurns) > 0)) and
    ((FActiveBranch.ModelId <> ATargetModelId) or
     (FActiveBranch.RevisionId <> ATargetRevisionId));
end;

procedure TMuseBrowserState.SetBranches(const ABranches: TBrowserBranches);
var
  I: Integer;
begin
  SetLength(FBranches, Length(ABranches));
  for I := 0 to Length(ABranches) - 1 do
  begin
    FBranches[I] := ABranches[I];
  end;
end;

function TMuseBrowserState.GroupedBranches: TBrowserGroupedBranches;
var
  I: Integer;
  J: Integer;
  LCount: Integer;
  LParentVisible: Boolean;
  LUsed: array of Boolean;

  procedure AppendGrouped(const ABranch: TBrowserBranchInfo;
    const AIsChild: Boolean);
  begin
    SetLength(Result, LCount + 1);
    Result[LCount].Branch := ABranch;
    Result[LCount].IsChild := AIsChild;
    Inc(LCount);
  end;

begin
  SetLength(Result, 0);
  LCount := 0;
  SetLength(LUsed, Length(FBranches));
  for I := 0 to Length(FBranches) - 1 do
  begin
    LUsed[I] := False;
  end;

  for I := 0 to Length(FBranches) - 1 do
  begin
    if LUsed[I] then
    begin
      Continue;
    end;
    LParentVisible := False;
    if FBranches[I].ParentBranchId <> '' then
    begin
      for J := 0 to Length(FBranches) - 1 do
      begin
        if FBranches[J].BranchId = FBranches[I].ParentBranchId then
        begin
          LParentVisible := True;
          Break;
        end;
      end;
    end;
    if not LParentVisible then
    begin
      LUsed[I] := True;
      AppendGrouped(FBranches[I], False);
      for J := 0 to Length(FBranches) - 1 do
      begin
        if (not LUsed[J]) and
            (FBranches[J].ParentBranchId = FBranches[I].BranchId) then
        begin
          LUsed[J] := True;
          AppendGrouped(FBranches[J], True);
        end;
      end;
    end;
  end;

  for I := 0 to Length(FBranches) - 1 do
  begin
    if not LUsed[I] then
    begin
      LUsed[I] := True;
      AppendGrouped(FBranches[I], FBranches[I].ParentBranchId <> '');
    end;
  end;
end;

procedure TMuseBrowserState.StartFreshBranchLocal(
  const ABranch: TBrowserBranchInfo);
begin
  FActiveBranch := ABranch;
  SetLength(FTurns, 0);
  FTurnsTotal := 0;
  ClearPendingRetry;
  if ABranch.ModelId <> '' then
  begin
    FSelectedModelId := ABranch.ModelId;
  end;
  if ABranch.RevisionId <> '' then
  begin
    FSelectedRevisionId := ABranch.RevisionId;
  end;
end;

procedure TMuseBrowserState.SetActiveBranchTurns(
  const ABranch: TBrowserBranchInfo; const ATurns: TBrowserTurns;
  const ATotal: Integer);
var
  I: Integer;
begin
  FActiveBranch := ABranch;
  if ABranch.ModelId <> '' then
  begin
    FSelectedModelId := ABranch.ModelId;
  end;
  if ABranch.RevisionId <> '' then
  begin
    FSelectedRevisionId := ABranch.RevisionId;
  end;
  SetLength(FTurns, Length(ATurns));
  for I := 0 to Length(ATurns) - 1 do
  begin
    FTurns[I] := ATurns[I];
    FTurns[I].PromptBytes := CopyBytes(ATurns[I].PromptBytes);
    FTurns[I].ReplyBytes := CopyBytes(ATurns[I].ReplyBytes);
    FTurns[I].Graph.OutputBytes := CopyBytes(ATurns[I].Graph.OutputBytes);
  end;
  FTurnsTotal := ATotal;
  ClearPendingRetry;
end;

function TMuseBrowserState.BuildTurnRequest(const APromptBytes: TByteArray;
  const AUseOptions: Boolean;
  const AOptions: TBrowserGenOptions): TBrowserGenerateRequest;
begin
  Result := Default(TBrowserGenerateRequest);
  Result.BranchId := FActiveBranch.BranchId;
  Result.ParentTurnId := FActiveBranch.TipTurnId;
  Result.ParentGraphRef := '';
  Result.RequestId := NextRequestId('req');
  Result.ModelId := FSelectedModelId;
  Result.RevisionId := FSelectedRevisionId;
  Result.PromptBytes := CopyBytes(APromptBytes);
  Result.UseOptions := AUseOptions;
  Result.AdaptiveWork := FAdaptiveWork;
  Result.RebindOnly := False;
  Result.Options := AOptions;
end;

procedure TMuseBrowserState.RecordFailedTurn(
  const ARequest: TBrowserGenerateRequest;
  const AServiceStatus, AErrorMessage: String; const AHasResponse: Boolean;
  const AResponse: TBrowserGenerateResponse);
begin
  FPendingRetry := Default(TBrowserPendingRetry);
  FPendingRetry.Active := True;
  FPendingRetry.Request := ARequest;
  FPendingRetry.Request.PromptBytes := CopyBytes(ARequest.PromptBytes);
  FPendingRetry.ServiceStatus := AServiceStatus;
  FPendingRetry.Outcome := DescribeFailedOutcome(AServiceStatus, AErrorMessage,
    AHasResponse, AResponse);
  if AErrorMessage <> '' then
  begin
    FPendingRetry.DetailMessage := AErrorMessage;
  end
  else if AHasResponse and (AResponse.Diagnostic.Message <> '') then
  begin
    FPendingRetry.DetailMessage := AResponse.Diagnostic.Message;
  end
  else
  begin
    FPendingRetry.DetailMessage := 'Status: ' + AServiceStatus;
  end;
end;

procedure TMuseBrowserState.RecordCommittedTurn(
  const ARequest: TBrowserGenerateRequest;
  const AResponse: TBrowserGenerateResponse);
var
  I: Integer;
  LIndex: Integer;
  LTurn: TBrowserTurn;
begin
  ClearPendingRetry;
  FActiveBranch.BranchId := AResponse.BranchId;
  FActiveBranch.ModelId := AResponse.ModelId;
  FActiveBranch.RevisionId := AResponse.RevisionId;
  FActiveBranch.TipTurnId := AResponse.TurnId;
  FSelectedModelId := AResponse.ModelId;
  FSelectedRevisionId := AResponse.RevisionId;

  LIndex := -1;
  for I := 0 to Length(FTurns) - 1 do
  begin
    if FTurns[I].TurnId = AResponse.TurnId then
    begin
      LIndex := I;
      Break;
    end;
  end;

  LTurn := Default(TBrowserTurn);
  LTurn.TurnId := AResponse.TurnId;
  LTurn.BranchId := AResponse.BranchId;
  LTurn.ParentTurnId := AResponse.ParentTurnId;
  LTurn.RequestId := ARequest.RequestId;
  LTurn.ModelId := AResponse.ModelId;
  LTurn.RevisionId := AResponse.RevisionId;
  LTurn.PromptBytes := CopyBytes(ARequest.PromptBytes);
  LTurn.PromptByteLength := Length(LTurn.PromptBytes);
  LTurn.ReplyBytes := CopyBytes(AResponse.ReplyBytes);
  LTurn.ReplyByteLength := AResponse.ReplyByteLength;
  LTurn.HasCandidate := AResponse.HasCandidate;
  LTurn.Reason := AResponse.Reason;
  LTurn.Diagnostic := AResponse.Diagnostic;
  LTurn.Graph := AResponse.Graph;
  LTurn.Graph.OutputBytes := CopyBytes(AResponse.Graph.OutputBytes);
  LTurn.Options := AResponse.Options;
  LTurn.SnapshotRef := AResponse.GraphRef;
  LTurn.ParentSnapshotRef := AResponse.ParentGraphRef;
  LTurn.SnapshotVersion := AResponse.SnapshotVersion;
  LTurn.IdempotentReplay := AResponse.IdempotentReplay;

  if LIndex >= 0 then
  begin
    LTurn.ShowRawHex := FTurns[LIndex].ShowRawHex;
    LTurn.ShowDiagnostics := FTurns[LIndex].ShowDiagnostics;
    FTurns[LIndex] := LTurn;
  end
  else
  begin
    LIndex := Length(FTurns);
    SetLength(FTurns, LIndex + 1);
    FTurns[LIndex] := LTurn;
    Inc(FTurnsTotal);
  end;
end;

procedure TMuseBrowserState.ToggleTurnRawHex(const AIndex: Integer);
begin
  if (AIndex >= 0) and (AIndex < Length(FTurns)) then
  begin
    FTurns[AIndex].ShowRawHex := not FTurns[AIndex].ShowRawHex;
  end;
end;

procedure TMuseBrowserState.ToggleTurnDiagnostics(const AIndex: Integer);
begin
  if (AIndex >= 0) and (AIndex < Length(FTurns)) then
  begin
    FTurns[AIndex].ShowDiagnostics := not FTurns[AIndex].ShowDiagnostics;
  end;
end;

procedure TMuseBrowserState.ClearPendingRetry;
begin
  FPendingRetry := Default(TBrowserPendingRetry);
end;

procedure TMuseBrowserState.SetAdminAccounts(const AAccounts: TBrowserAccounts);
var
  I: Integer;
begin
  SetLength(FAdminAccounts, Length(AAccounts));
  for I := 0 to Length(AAccounts) - 1 do
  begin
    FAdminAccounts[I] := AAccounts[I];
  end;
end;

procedure TMuseBrowserState.SetAdminModelId(const AModelId: String);
begin
  if FAdminModelId = AModelId then
  begin
    Exit;
  end;
  FAdminModelId := AModelId;
  SetLength(FCollections, 0);
  FSelectedCollectionId := '';
  FHasDiff := False;
  FLastDiff := Default(TBrowserCollectionDiff);
  FHasSelection := False;
  FLastSelection := Default(TBrowserSelectionInfo);
  FModelDefaultRevision := '';
  SetLength(FRevisions, 0);
  SetLength(FAuditEntries, 0);
end;

procedure TMuseBrowserState.SetSelectedCollectionId(
  const ACollectionId: String);
begin
  if FSelectedCollectionId = ACollectionId then
  begin
    Exit;
  end;
  FSelectedCollectionId := ACollectionId;
  FHasDiff := False;
  FLastDiff := Default(TBrowserCollectionDiff);
  if FHasSelection and (FLastSelection.CollectionId <> ACollectionId) then
  begin
    FHasSelection := False;
    FLastSelection := Default(TBrowserSelectionInfo);
  end;
end;

procedure TMuseBrowserState.SetCollections(
  const ACollections: TBrowserCollections);
var
  I: Integer;
  J: Integer;
  LFound: Boolean;
begin
  SetLength(FCollections, Length(ACollections));
  for I := 0 to Length(ACollections) - 1 do
  begin
    FCollections[I] := ACollections[I];
    SetLength(FCollections[I].Items, Length(ACollections[I].Items));
    for J := 0 to Length(ACollections[I].Items) - 1 do
    begin
      FCollections[I].Items[J] := ACollections[I].Items[J];
    end;
  end;
  LFound := False;
  for I := 0 to Length(FCollections) - 1 do
  begin
    if FCollections[I].CollectionId = FSelectedCollectionId then
    begin
      LFound := True;
      Break;
    end;
  end;
  if not LFound then
  begin
    if Length(FCollections) > 0 then
    begin
      SetSelectedCollectionId(FCollections[0].CollectionId);
    end
    else
    begin
      SetSelectedCollectionId('');
    end;
  end;
end;

procedure TMuseBrowserState.SetDiff(const ADiff: TBrowserCollectionDiff);
var
  I: Integer;
begin
  if (FSelectedCollectionId = '') or (FSelectedCollectionId <> ADiff.CollectionId) then
  begin
    Exit;
  end;
  FHasDiff := True;
  FLastDiff := ADiff;
  SetLength(FLastDiff.Entries, Length(ADiff.Entries));
  for I := 0 to Length(ADiff.Entries) - 1 do
  begin
    FLastDiff.Entries[I] := ADiff.Entries[I];
  end;
end;

procedure TMuseBrowserState.SetSelection(
  const ASelection: TBrowserSelectionInfo);
begin
  if (FSelectedCollectionId = '') or (FSelectedCollectionId <> ASelection.CollectionId) or
      (FAdminModelId <> ASelection.ModelId) then
  begin
    Exit;
  end;
  FHasSelection := True;
  FLastSelection := ASelection;
end;

procedure TMuseBrowserState.SetJobs(const AJobs: TBrowserLearningJobs);
var
  I: Integer;
begin
  SetLength(FJobs, Length(AJobs));
  for I := 0 to Length(AJobs) - 1 do
  begin
    FJobs[I] := AJobs[I];
  end;
end;

procedure TMuseBrowserState.SetModelRevisions(const AModelId,
  ADefaultRevision: String; const ARevisions: TBrowserRevisions);
var
  I: Integer;
begin
  if FAdminModelId <> AModelId then
  begin
    Exit;
  end;
  FModelDefaultRevision := ADefaultRevision;
  SetLength(FRevisions, Length(ARevisions));
  for I := 0 to Length(ARevisions) - 1 do
  begin
    FRevisions[I] := ARevisions[I];
  end;
end;

procedure TMuseBrowserState.SetAuditEntries(
  const AEntries: TBrowserReleaseAuditEntries);
var
  I: Integer;
begin
  SetLength(FAuditEntries, Length(AEntries));
  for I := 0 to Length(AEntries) - 1 do
  begin
    FAuditEntries[I] := AEntries[I];
  end;
end;

end.
