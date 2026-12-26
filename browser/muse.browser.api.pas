(*
Copyright (c) 2026 mr-highball
SPDX-License-Identifier: LicenseRef-Muse-NC-1.0
Muse - noncommercial research and use with attribution.
Commercial use requires written permission. See LICENSE and NOTICE.md.
*)
unit muse.browser.api;

{$mode delphi}
{$H+}
{$modeswitch externalclass}

interface

uses
  SysUtils,
  JS,
  muse.browser.state;

const
  MuseProtocolVersionHeader = 'X-Muse-Protocol';
  MuseProtocolVersionValue = '1';

type
  TBrowserThemisWeight = record
    Id: String;
    Count: NativeInt;
    Center: Double;
    Weight: Double;
  end;
  TBrowserThemisWeights = array of TBrowserThemisWeight;
  TBrowserThemisProfile = record
    ProfileId: String;
    ModelId: String;
    SourceContentId: String;
    SourceHash: String;
    FrozenDigest: String;
    Wins: NativeInt;
    Ties: NativeInt;
    Trials: NativeInt;
    HeldWins: NativeInt;
    HeldTies: NativeInt;
    HeldTrials: NativeInt;
    Updates: NativeInt;
    Weights: TBrowserThemisWeights;
  end;
  TBrowserThemisJob = record
    JobId: String;
    RequestId: String;
    Kind: String;
    ModelId: String;
    CollectionId: String;
    ContributionId: String;
    ContentId: String;
    Status: String;
    Phase: String;
    ProgressDone: NativeInt;
    ProgressTotal: NativeInt;
    ProfileId: String;
    GraphId: String;
    Observed: NativeInt;
    Windows: NativeInt;
    Reinforced: NativeInt;
    SourceHash: String;
    FrozenDigest: String;
    ErrorMessage: String;
    CreatedUtc: NativeInt;
    FinishedUtc: NativeInt;
  end;
  TApiSimpleCallback = procedure(const AOk: Boolean;
    const AStatus, AError: String) of object;
  TApiHealthCallback = procedure(const AOk: Boolean; const AProtocol: Integer;
    const AError: String) of object;
  TApiAccountCallback = procedure(const AOk: Boolean;
    const AStatus, AError: String; const AAccount: TBrowserAccount) of object;
  TApiSignInCallback = procedure(const AOk: Boolean;
    const AStatus, AError, AToken: String;
    const AAccount: TBrowserAccount) of object;
  TApiAccountsCallback = procedure(const AOk: Boolean;
    const AStatus, AError: String;
    const AAccounts: TBrowserAccounts) of object;
  TApiModelsCallback = procedure(const AOk: Boolean;
    const AStatus, AError: String; const AModels: TBrowserModels) of object;
  TApiBranchCallback = procedure(const AOk: Boolean;
    const AStatus, AError: String;
    const ABranch: TBrowserBranchInfo) of object;
  TApiBranchesCallback = procedure(const AOk: Boolean;
    const AStatus, AError: String;
    const ABranches: TBrowserBranches) of object;
  TApiTurnsCallback = procedure(const AOk: Boolean;
    const AStatus, AError: String; const ATurns: TBrowserTurns;
    const ATotal: Integer) of object;
  TApiTurnCallback = procedure(const AOk: Boolean;
    const AStatus, AError: String; const ATurn: TBrowserTurn) of object;
  TApiGenerateCallback = procedure(const AOk: Boolean;
    const AStatus, AError: String; const AHasResponse: Boolean;
    const AResponse: TBrowserGenerateResponse) of object;
  TApiForkCallback = procedure(const AOk: Boolean;
    const AStatus, AError: String; const ABranch: TBrowserBranchInfo;
    const AHasResponse: Boolean;
    const AResponse: TBrowserGenerateResponse) of object;
  TApiCheckpointExportCallback = procedure(const AOk: Boolean;
    const AStatus, AError, AReference: String; const AVersion: Integer;
    const ABytes: TByteArray) of object;
  TApiCollectionsCallback = procedure(const AOk: Boolean;
    const AStatus, AError: String;
    const ACollections: TBrowserCollections) of object;
  TApiCollectionCallback = procedure(const AOk: Boolean;
    const AStatus, AError: String;
    const ACollection: TBrowserCollectionInfo) of object;
  TApiUploadStartCallback = procedure(const AOk: Boolean;
    const AStatus, AError, AUploadId: String) of object;
  TApiUploadChunkCallback = procedure(const AOk: Boolean;
    const AStatus, AError: String; const AReceivedBytes: NativeInt) of object;
  TApiUploadFinishCallback = procedure(const AOk: Boolean;
    const AStatus, AError: String;
    const AItem: TBrowserSourceItem) of object;
  TApiDiffCallback = procedure(const AOk: Boolean;
    const AStatus, AError: String;
    const ADiff: TBrowserCollectionDiff) of object;
  TApiSelectionCallback = procedure(const AOk: Boolean;
    const AStatus, AError: String;
    const ASelection: TBrowserSelectionInfo) of object;
  TApiJobsCallback = procedure(const AOk: Boolean;
    const AStatus, AError: String;
    const AJobs: TBrowserLearningJobs) of object;
  TApiJobCallback = procedure(const AOk: Boolean;
    const AStatus, AError: String;
    const AJob: TBrowserLearningJob) of object;
  TApiRevisionsCallback = procedure(const AOk: Boolean;
    const AStatus, AError, ADefaultRevision: String;
    const ARevisions: TBrowserRevisions) of object;
  TApiReleaseActionCallback = procedure(const AOk: Boolean;
    const AStatus, AError, ACurrentDefault: String;
    const AAudit: TBrowserReleaseAuditEntry) of object;
  TApiCollectCallback = procedure(const AOk: Boolean;
    const AStatus, AError: String; const ARemovedObjects: Integer;
    const AProtectedRevisions: TStringListArray) of object;
  TApiAuditCallback = procedure(const AOk: Boolean;
    const AStatus, AError: String;
    const AEntries: TBrowserReleaseAuditEntries) of object;
  TApiPinRecoverCallback = procedure(const AOk: Boolean;
    const AStatus, AError, AOutcome: String) of object;
  TApiThemisJobCallback = procedure(const AOk: Boolean;
    const AStatus, AError: String; const AJob: TBrowserThemisJob) of object;
  TApiThemisProfileCallback = procedure(const AOk: Boolean;
    const AStatus, AError: String;
    const AProfile: TBrowserThemisProfile) of object;

  TJsonResultCallback = reference to procedure(const ATransportOk: Boolean;
    const AHttpCode: Integer; const AStatus, AError: String;
    const AObj: TJSObject);

  TMuseBrowserApi = class
  private
    FSessionEpoch: NativeInt;
    FBranchQuery: NativeInt;
    procedure RequestJson(const AMethod, APath, AToken: String;
      const ABody: TJSObject; const AOnResult: TJsonResultCallback);
    function EncodePathSegment(const AValue: String): String;
    function StatusFromHttpCode(const ACode: Integer): String;
  public
    procedure InvalidateSession;
    procedure Health(const AOnDone: TApiHealthCallback);
    procedure BootstrapAdmin(const AUsername, APassword: String;
      const AOnDone: TApiAccountCallback);
    procedure SignIn(const AUsername, APassword: String;
      const AOnDone: TApiSignInCallback);
    procedure SignOut(const AToken: String;
      const AOnDone: TApiSimpleCallback);
    procedure CurrentAccount(const AToken: String;
      const AOnDone: TApiAccountCallback);

    procedure ListModels(const AToken: String;
      const AOnDone: TApiModelsCallback);
    procedure CreateBranch(const AToken, AModelId, ARevisionId, ATitle: String;
      const AOnDone: TApiBranchCallback);
    procedure ListBranches(const AToken, AQuery: String;
      const AIncludeArchived: Boolean; const AOnDone: TApiBranchesCallback);
    procedure GetBranch(const AToken, ABranchId: String;
      const AOnDone: TApiBranchCallback);
    procedure ListBranchTurns(const AToken, ABranchId: String;
      const AOffset, ALimit: Integer; const AOnDone: TApiTurnsCallback);
    procedure RenameBranch(const AToken, ABranchId, ATitle: String;
      const AOnDone: TApiBranchCallback);
    procedure ArchiveBranch(const AToken, ABranchId: String;
      const AArchived: Boolean; const AOnDone: TApiBranchCallback);
    procedure DeleteBranch(const AToken, ABranchId: String;
      const AOnDone: TApiSimpleCallback);
    procedure ForkBranch(const AToken, ASourceBranchId, AParentTurnId,
      AModelId, ARevisionId, ATitle, ARequestId: String;
      const APromptBytes: TByteArray; const ARebindOnly, AUseOptions: Boolean;
      const AAdaptiveWork: Boolean; const AOptions: TBrowserGenOptions;
      const AOnDone: TApiForkCallback);

    procedure GenerateTurn(const AToken: String;
      const ARequest: TBrowserGenerateRequest;
      const AOnDone: TApiGenerateCallback);
    procedure ImportCheckpoint(const AToken, AModelId, ABranchId: String;
      const ASnapshotBytes: TByteArray; const AOnDone: TApiTurnCallback);
    procedure ExportCheckpoint(const AToken, ATurnId: String;
      const AOnDone: TApiCheckpointExportCallback);

    procedure ListAccounts(const AToken: String;
      const AOnDone: TApiAccountsCallback);
    procedure CreateAccount(const AToken, AUsername, APassword, ARole: String;
      const AOnDone: TApiAccountCallback);
    procedure ResetPassword(const AToken, AUsername, ANewPassword: String;
      const AOnDone: TApiSimpleCallback);
    procedure SetAccountRole(const AToken, AUsername, ARole: String;
      const AOnDone: TApiSimpleCallback);
    procedure SetAccountEnabled(const AToken, AUsername: String;
      const AEnabled: Boolean; const AOnDone: TApiSimpleCallback);
    procedure RegisterModel(const AToken, AModelId, AManagerRoot,
      AArgoRoot: String; const AOnDone: TApiSimpleCallback);

    procedure ListCollections(const AToken, AModelId: String;
      const AOnDone: TApiCollectionsCallback);
    procedure CreateCollection(const AToken, AModelId, AName: String;
      const AOnDone: TApiCollectionCallback);
    procedure StartSourceUpload(const AToken, ACollectionId, ADisplayName,
      AContributionId: String; const AExpectedBytes: NativeInt;
      const AReservedForEval: Boolean;
      const AOnDone: TApiUploadStartCallback);
    procedure AppendSourceChunk(const AToken, ACollectionId, AUploadId: String;
      const AChunkBytes: TByteArray; const AOnDone: TApiUploadChunkCallback);
    procedure FinishSourceUpload(const AToken, ACollectionId, AUploadId: String;
      const AOnDone: TApiUploadFinishCallback);
    procedure RemoveCollectionSource(const AToken, ACollectionId,
      AItemId, AContributionId: String; const AOnDone: TApiSimpleCallback);
    procedure DiffCollection(const AToken, ACollectionId, ABaseRevision: String;
      const AOnDone: TApiDiffCallback);
    procedure FreezeSelection(const AToken, ACollectionId,
      ABaseRevision: String; const AOnDone: TApiSelectionCallback);

    procedure ListLearningJobs(const AToken: String;
      const AOnDone: TApiJobsCallback);
    procedure StartLearningJob(const AToken, ARequestId, AModelId,
      ASelectionId, ABaseRevision, ATargetRevision, AMode: String;
      const AEnableClouds: Boolean; const AOnDone: TApiJobCallback);
    procedure CancelLearningJob(const AToken, AJobId: String;
      const AOnDone: TApiJobCallback);

    procedure ListModelRevisions(const AToken, AModelId: String;
      const AOnDone: TApiRevisionsCallback);
    procedure PublishRevision(const AToken, AModelId, AExpectedDefault,
      ATargetRevision, AReason: String;
      const AOnDone: TApiReleaseActionCallback);
    procedure RollbackRevision(const AToken, AModelId, AExpectedDefault,
      ATargetRevision, AReason: String;
      const AOnDone: TApiReleaseActionCallback);
    procedure CollectModelArtifacts(const AToken, AModelId: String;
      const AOnDone: TApiCollectCallback);
    procedure ListReleaseAudit(const AToken, AModelId: String;
      const AOnDone: TApiAuditCallback);
    procedure RecoverOrphanPin(const AToken, AModelId, APinToken,
      AReason: String; const AOnDone: TApiPinRecoverCallback);
    procedure StartThemisPretrain(const AToken, ARequestId, AModelId,
      ACollectionId, AContributionId: String; const ABytes, APairs: NativeInt;
      const AExamples: Boolean;
      const AOnDone: TApiThemisJobCallback);
    procedure GetThemisJob(const AToken, AJobId: String;
      const AOnDone: TApiThemisJobCallback);
    procedure GetThemisProfile(const AToken, AProfileId: String;
      const AOnDone: TApiThemisProfileCallback);
    procedure StartThemisLearning(const AToken, ARequestId, AModelId,
      ACollectionId, AContributionId, AProfileId: String;
      const ABytes, ABits: NativeInt; const AOnDone: TApiThemisJobCallback);
  end;

function Uint8ArrayToBytes(const AView: TJSUint8Array): TByteArray;
function BytesToUint8Array(const ABytes: TByteArray): TJSUint8Array;

implementation

type
  TJSFetchResponse = class external name 'Response' (TJSObject)
  private
    FStatus: NativeInt; external name 'status';
  public
    property Status: NativeInt read FStatus;
    function TextPromise: TJSPromise; external name 'text';
  end;

function BrowserFetch(const AUrl: String;
  const AInit: TJSObject): TJSPromise; external name 'window.fetch';

function Uint8ArrayToBytes(const AView: TJSUint8Array): TByteArray;
var
  I: Integer;
  LLen: Integer;
begin
  SetLength(Result, 0);
  if AView = nil then
  begin
    Exit;
  end;
  LLen := AView.length;
  SetLength(Result, LLen);
  for I := 0 to LLen - 1 do
  begin
    Result[I] := Byte(AView[I]);
  end;
end;

function BytesToUint8Array(const ABytes: TByteArray): TJSUint8Array;
var
  I: Integer;
begin
  Result := TJSUint8Array.new(Length(ABytes));
  for I := 0 to Length(ABytes) - 1 do
  begin
    Result[I] := ABytes[I];
  end;
end;

function JsGetStr(const AObj: TJSObject; const AKey: String;
  const ADefault: String = ''): String;
var
  LVal: JSValue;
begin
  if AObj = nil then
  begin
    Exit(ADefault);
  end;
  LVal := AObj[AKey];
  if isString(LVal) then
  begin
    Result := String(LVal);
  end
  else
  begin
    Result := ADefault;
  end;
end;

function JsGetStrAny(const AObj: TJSObject; const AKey1, AKey2: String;
  const ADefault: String = ''): String;
begin
  Result := JsGetStr(AObj, AKey1, '');
  if Result = '' then
  begin
    Result := JsGetStr(AObj, AKey2, ADefault);
  end;
end;

function JsGetInt(const AObj: TJSObject; const AKey: String;
  const ADefault: NativeInt = 0): NativeInt;
var
  LVal: JSValue;
begin
  if AObj = nil then
  begin
    Exit(ADefault);
  end;
  LVal := AObj[AKey];
  if isNumber(LVal) then
  begin
    Result := Trunc(Double(LVal));
  end
  else
  begin
    Result := ADefault;
  end;
end;

function JsGetFloat(const AObj: TJSObject; const AKey: String;
  const ADefault: Double = 0.0): Double;
var
  LVal: JSValue;
begin
  if AObj = nil then
  begin
    Exit(ADefault);
  end;
  LVal := AObj[AKey];
  if isNumber(LVal) then
  begin
    Result := Double(LVal);
  end
  else
  begin
    Result := ADefault;
  end;
end;

function JsGetBool(const AObj: TJSObject; const AKey: String;
  const ADefault: Boolean = False): Boolean;
var
  LVal: JSValue;
begin
  if AObj = nil then
  begin
    Exit(ADefault);
  end;
  LVal := AObj[AKey];
  if isBoolean(LVal) then
  begin
    Result := Boolean(LVal);
  end
  else
  begin
    Result := ADefault;
  end;
end;

function JsGetObj(const AObj: TJSObject; const AKey: String): TJSObject;
var
  LVal: JSValue;
begin
  if AObj = nil then
  begin
    Exit(nil);
  end;
  LVal := AObj[AKey];
  if isObject(LVal) and (not isArray(LVal)) and (LVal <> nil) then
  begin
    Result := TJSObject(LVal);
  end
  else
  begin
    Result := nil;
  end;
end;

function JsGetArr(const AObj: TJSObject; const AKey: String): TJSArray;
var
  LVal: JSValue;
begin
  if AObj = nil then
  begin
    Exit(nil);
  end;
  LVal := AObj[AKey];
  if isArray(LVal) then
  begin
    Result := TJSArray(LVal);
  end
  else
  begin
    Result := nil;
  end;
end;

function ParseAccount(const AObj: TJSObject): TBrowserAccount;
begin
  Result := Default(TBrowserAccount);
  if AObj = nil then
  begin
    Exit;
  end;
  Result.Id := JsGetInt(AObj, 'id', 0);
  Result.Username := JsGetStr(AObj, 'username', '');
  Result.Role := JsGetStr(AObj, 'role', 'user');
  Result.Enabled := JsGetBool(AObj, 'enabled', False);
  Result.SessionEpoch := JsGetInt(AObj, 'session_epoch', 0);
  Result.CreatedUtc := JsGetInt(AObj, 'created_utc', 0);
end;

function ParseModel(const AObj: TJSObject): TBrowserModelInfo;
var
  I: Integer;
  LRevs: TJSArray;
begin
  Result := Default(TBrowserModelInfo);
  if AObj = nil then
  begin
    Exit;
  end;
  Result.ModelId := JsGetStr(AObj, 'model_id', '');
  Result.DefaultRevision := JsGetStr(AObj, 'default_revision', '');
  LRevs := JsGetArr(AObj, 'revisions');
  if LRevs <> nil then
  begin
    SetLength(Result.Revisions, LRevs.Length);
    for I := 0 to LRevs.Length - 1 do
    begin
      if isString(LRevs[I]) then
      begin
        Result.Revisions[I] := String(LRevs[I]);
      end;
    end;
  end;
end;

function ParseBranch(const AObj: TJSObject): TBrowserBranchInfo;
begin
  Result := Default(TBrowserBranchInfo);
  if AObj = nil then
  begin
    Exit;
  end;
  Result.BranchId := JsGetStr(AObj, 'branch_id', '');
  Result.ModelId := JsGetStr(AObj, 'model_id', '');
  Result.RevisionId := JsGetStr(AObj, 'revision_id', '');
  Result.TipTurnId := JsGetStr(AObj, 'tip_turn_id', '');
  Result.Title := JsGetStr(AObj, 'title', '');
  Result.Archived := JsGetBool(AObj, 'archived', False);
  Result.Deleted := JsGetBool(AObj, 'deleted', False);
  Result.CreatedUtc := JsGetInt(AObj, 'created_utc', 0);
  Result.UpdatedUtc := JsGetInt(AObj, 'updated_utc', Result.CreatedUtc);
  Result.ParentBranchId := JsGetStr(AObj, 'parent_branch_id', '');
  Result.ForkParentTurnId := JsGetStr(AObj, 'fork_parent_turn_id', '');
end;

function ParseOptions(const AObj: TJSObject): TBrowserGenOptions;
var
  LCloud: TJSObject;
  LLookup: TJSObject;
begin
  Result := DefaultBrowserGenOptions;
  if AObj = nil then
  begin
    Exit;
  end;
  Result.Seed := JsGetInt(AObj, 'seed', Result.Seed);
  Result.MaxRounds := Integer(JsGetInt(AObj, 'max_rounds', Result.MaxRounds));
  Result.MaxBytes := Integer(JsGetInt(AObj, 'max_bytes', Result.MaxBytes));
  Result.MaxBacktracks := Integer(JsGetInt(AObj, 'max_backtracks',
    Result.MaxBacktracks));
  LLookup := JsGetObj(AObj, 'lookup');
  if LLookup <> nil then
  begin
    Result.LookupProbes := Integer(JsGetInt(LLookup, 'probes',
      Result.LookupProbes));
    Result.LookupIslands := Integer(JsGetInt(LLookup, 'islands',
      Result.LookupIslands));
    Result.LookupLinks := Integer(JsGetInt(LLookup, 'links',
      Result.LookupLinks));
    Result.LookupDepth := Integer(JsGetInt(LLookup, 'depth',
      Result.LookupDepth));
  end;
  LCloud := JsGetObj(AObj, 'cloud_lookup');
  if LCloud <> nil then
  begin
    Result.CloudEnabled := JsGetBool(LCloud, 'enabled', Result.CloudEnabled);
    Result.CloudProbes := Integer(JsGetInt(LCloud, 'probes',
      Result.CloudProbes));
    Result.CloudClouds := Integer(JsGetInt(LCloud, 'clouds',
      Result.CloudClouds));
    Result.CloudTransitions := Integer(JsGetInt(LCloud, 'transitions',
      Result.CloudTransitions));
    Result.CloudMaxActiveStates := Integer(JsGetInt(LCloud,
      'max_active_states', Result.CloudMaxActiveStates));
    Result.CloudUseSpatialBias := JsGetBool(LCloud, 'use_spatial_bias',
      Result.CloudUseSpatialBias);
    Result.CloudUseInCollapse := JsGetBool(LCloud, 'use_in_collapse',
      Result.CloudUseInCollapse);
    Result.CloudUseScoring := JsGetBool(LCloud, 'use_scoring',
      Result.CloudUseScoring);
  end;
end;

function SerializeOptions(const AOpts: TBrowserGenOptions;
  const AAdaptiveWork: Boolean): TJSObject;
var
  LCloud: TJSObject;
  LLookup: TJSObject;
begin
  Result := TJSObject.new;
  Result['seed'] := AOpts.Seed;
  if AAdaptiveWork then
  begin
    LCloud := TJSObject.new;
    LCloud['enabled'] := AOpts.CloudEnabled;
    LCloud['use_spatial_bias'] := AOpts.CloudUseSpatialBias;
    LCloud['use_in_collapse'] := AOpts.CloudUseInCollapse;
    LCloud['use_scoring'] := AOpts.CloudUseScoring;
    Result['cloud_lookup'] := LCloud;
    Exit;
  end;
  Result['max_rounds'] := AOpts.MaxRounds;
  Result['max_bytes'] := AOpts.MaxBytes;
  Result['max_backtracks'] := AOpts.MaxBacktracks;

  LLookup := TJSObject.new;
  LLookup['probes'] := AOpts.LookupProbes;
  LLookup['islands'] := AOpts.LookupIslands;
  LLookup['links'] := AOpts.LookupLinks;
  LLookup['depth'] := AOpts.LookupDepth;
  Result['lookup'] := LLookup;

  LCloud := TJSObject.new;
  LCloud['enabled'] := AOpts.CloudEnabled;
  LCloud['probes'] := AOpts.CloudProbes;
  LCloud['clouds'] := AOpts.CloudClouds;
  LCloud['transitions'] := AOpts.CloudTransitions;
  LCloud['max_active_states'] := AOpts.CloudMaxActiveStates;
  LCloud['use_spatial_bias'] := AOpts.CloudUseSpatialBias;
  LCloud['use_in_collapse'] := AOpts.CloudUseInCollapse;
  LCloud['use_scoring'] := AOpts.CloudUseScoring;
  Result['cloud_lookup'] := LCloud;
end;

function ParseGenDiag(const AObj: TJSObject): TBrowserGenDiag;
begin
  Result := Default(TBrowserGenDiag);
  if AObj = nil then
  begin
    Exit;
  end;
  Result.SearchLimited := JsGetBool(AObj, 'search_limited', False);
  Result.LookupLimited := JsGetBool(AObj, 'lookup_limited', False);
  Result.LookupUnavailable := JsGetBool(AObj, 'lookup_unavailable', False);
  Result.ReadStatus := JsGetStr(AObj, 'read_status', 'missing');
  Result.Budget := JsGetStr(AObj, 'budget', 'none');
end;

function ParseContextDiag(const AObj: TJSObject): TBrowserContextDiag;
begin
  Result := Default(TBrowserContextDiag);
  if AObj = nil then
  begin
    Exit;
  end;
  Result.Status := JsGetStr(AObj, 'status', '');
  Result.Message := JsGetStr(AObj, 'message', '');
  Result.Rebound := JsGetBool(AObj, 'rebound', False);
  Result.NeutralRebind := JsGetBool(AObj, 'neutral_rebind', False);
  Result.RetryReference := JsGetStr(AObj, 'retry_reference', '');
  Result.GenerationReason := JsGetStr(AObj, 'generation_reason', '');
  Result.Generation := ParseGenDiag(JsGetObj(AObj, 'generation'));
end;

function ParseReplyGraph(const AObj: TJSObject): TBrowserReplyGraph;
var
  I: Integer;
  LActive: TJSArray;
  LBytes: TByteArray;
  LNode: TJSObject;
  LNodes: TJSArray;
begin
  Result := Default(TBrowserReplyGraph);
  if AObj = nil then
  begin
    Exit;
  end;
  Result.ModelId := JsGetStr(AObj, 'model_id', '');
  Result.Revision := JsGetStr(AObj, 'revision', '');
  Result.OutputByteLength := JsGetInt(AObj, 'output_byte_length', 0);
  if DecodeBase64(JsGetStr(AObj, 'output_base64', ''), LBytes) then
  begin
    Result.OutputBytes := LBytes;
  end;
  Result.Reason := JsGetStr(AObj, 'reason', 'no_evidence');
  Result.HasCandidate := JsGetBool(AObj, 'has_candidate', False);
  Result.Uncertainty := JsGetFloat(AObj, 'uncertainty', 0.0);
  Result.Rounds := Integer(JsGetInt(AObj, 'rounds', 0));
  Result.Reopened := Integer(JsGetInt(AObj, 'reopened', 0));
  Result.Reads := Integer(JsGetInt(AObj, 'reads', 0));
  Result.Unresolved := Integer(JsGetInt(AObj, 'unresolved', 0));
  Result.Diagnostics := ParseGenDiag(JsGetObj(AObj, 'diagnostics'));
  LActive := JsGetArr(AObj, 'active_clouds');
  if LActive <> nil then
  begin
    Result.ActiveCloudCount := LActive.Length;
  end;
  Result.CloudReads := Integer(JsGetInt(AObj, 'cloud_reads', 0));
  Result.CloudLimited := JsGetBool(AObj, 'cloud_limited', False);
  LNodes := JsGetArr(AObj, 'nodes');
  if LNodes <> nil then
  begin
    Result.NodeCount := LNodes.Length;
    for I := 0 to LNodes.Length - 1 do
    begin
      if isObject(LNodes[I]) and (LNodes[I] <> nil) then
      begin
        LNode := TJSObject(LNodes[I]);
        if JsGetBool(LNode, 'open', False) then
        begin
          Inc(Result.OpenNodeCount);
        end;
      end;
    end;
  end;
end;

function ParseTurn(const AObj: TJSObject; out ATurn: TBrowserTurn): Boolean;
var
  LPromptBytes: TByteArray;
  LReplyBytes: TByteArray;
begin
  ATurn := Default(TBrowserTurn);
  if AObj = nil then
  begin
    Exit(False);
  end;
  ATurn.TurnId := JsGetStr(AObj, 'turn_id', '');
  ATurn.BranchId := JsGetStr(AObj, 'branch_id', '');
  ATurn.ParentTurnId := JsGetStr(AObj, 'parent_turn_id', '');
  ATurn.RequestId := JsGetStr(AObj, 'request_id', '');
  ATurn.ModelId := JsGetStr(AObj, 'model_id', '');
  ATurn.RevisionId := JsGetStr(AObj, 'revision_id', '');
  ATurn.PromptByteLength := JsGetInt(AObj, 'prompt_byte_length', 0);
  if not DecodeBase64(JsGetStr(AObj, 'prompt_base64', ''), LPromptBytes) then
  begin
    Exit(False);
  end;
  if Length(LPromptBytes) <> ATurn.PromptByteLength then
  begin
    Exit(False);
  end;
  ATurn.PromptBytes := LPromptBytes;

  ATurn.ReplyByteLength := JsGetInt(AObj, 'reply_byte_length', 0);
  if not DecodeBase64(JsGetStr(AObj, 'reply_base64', ''), LReplyBytes) then
  begin
    Exit(False);
  end;
  if Length(LReplyBytes) <> ATurn.ReplyByteLength then
  begin
    Exit(False);
  end;
  ATurn.ReplyBytes := LReplyBytes;

  ATurn.HasCandidate := JsGetBool(AObj, 'has_candidate', False);
  ATurn.Reason := JsGetStr(AObj, 'reason', 'no_evidence');
  ATurn.Diagnostic := ParseContextDiag(JsGetObj(AObj, 'diagnostic'));
  ATurn.Graph := ParseReplyGraph(JsGetObj(AObj, 'graph'));
  ATurn.Options := ParseOptions(JsGetObj(AObj, 'options'));
  ATurn.SnapshotRef := JsGetStr(AObj, 'snapshot_ref', '');
  ATurn.ParentSnapshotRef := JsGetStr(AObj, 'parent_snapshot_ref', '');
  ATurn.SnapshotVersion := Integer(JsGetInt(AObj, 'snapshot_version', 0));
  ATurn.ImportedCheckpoint := JsGetBool(AObj, 'imported_checkpoint', False);
  ATurn.CreatedUtc := JsGetInt(AObj, 'created_utc', 0);
  Result := True;
end;

function ParseGenerateResponse(const AObj: TJSObject;
  out AResp: TBrowserGenerateResponse): Boolean;
var
  LReplyBytes: TByteArray;
begin
  AResp := Default(TBrowserGenerateResponse);
  if AObj = nil then
  begin
    Exit(False);
  end;
  AResp.ServiceStatus := JsGetStr(AObj, 'status', '');
  AResp.ErrorMessage := JsGetStr(AObj, 'error', '');
  AResp.Committed := JsGetBool(AObj, 'committed', False);
  AResp.IdempotentReplay := JsGetBool(AObj, 'idempotent_replay', False);
  AResp.TurnId := JsGetStr(AObj, 'turn_id', '');
  AResp.BranchId := JsGetStr(AObj, 'branch_id', '');
  AResp.ParentTurnId := JsGetStr(AObj, 'parent_turn_id', '');
  AResp.ModelId := JsGetStr(AObj, 'model_id', '');
  AResp.RevisionId := JsGetStr(AObj, 'revision_id', '');
  AResp.GraphRef := JsGetStr(AObj, 'graph_ref', '');
  AResp.ParentGraphRef := JsGetStr(AObj, 'parent_graph_ref', '');
  AResp.SnapshotVersion := Integer(JsGetInt(AObj, 'snapshot_version', 0));
  AResp.ReplyByteLength := JsGetInt(AObj, 'reply_byte_length', 0);
  if not DecodeBase64(JsGetStr(AObj, 'reply_base64', ''), LReplyBytes) then
  begin
    Exit(False);
  end;
  if Length(LReplyBytes) <> AResp.ReplyByteLength then
  begin
    Exit(False);
  end;
  AResp.ReplyBytes := LReplyBytes;
  AResp.HasCandidate := JsGetBool(AObj, 'has_candidate', False);
  AResp.Reason := JsGetStr(AObj, 'reason', 'no_evidence');
  AResp.Graph := ParseReplyGraph(JsGetObj(AObj, 'graph'));
  AResp.Diagnostic := ParseContextDiag(JsGetObj(AObj, 'diagnostic'));
  AResp.Options := ParseOptions(JsGetObj(AObj, 'options'));
  Result := True;
end;

function ParseSourceItem(const AObj: TJSObject): TBrowserSourceItem;
begin
  Result := Default(TBrowserSourceItem);
  if AObj = nil then
  begin
    Exit;
  end;
  Result.ItemId := JsGetStrAny(AObj, 'item_id', 'id', '');
  Result.DisplayName := JsGetStr(AObj, 'display_name', '');
  Result.ContributionId := JsGetStr(AObj, 'contribution_id', '');
  Result.ContentId := JsGetStr(AObj, 'content_id', '');
  Result.ByteLength := JsGetInt(AObj, 'byte_length', 0);
  Result.ReservedForEval := JsGetBool(AObj, 'reserved_for_eval', False);
  Result.OrderIndex := Integer(JsGetInt(AObj, 'order_index', 0));
end;

function ParseCollection(const AObj: TJSObject): TBrowserCollectionInfo;
var
  I: Integer;
  LArr: TJSArray;
begin
  Result := Default(TBrowserCollectionInfo);
  if AObj = nil then
  begin
    Exit;
  end;
  Result.CollectionId := JsGetStrAny(AObj, 'collection_id', 'id', '');
  Result.ModelId := JsGetStr(AObj, 'model_id', '');
  Result.Name := JsGetStr(AObj, 'name', '');
  Result.CreatedUtc := JsGetInt(AObj, 'created_utc', 0);
  Result.UpdatedUtc := JsGetInt(AObj, 'updated_utc', Result.CreatedUtc);
  LArr := JsGetArr(AObj, 'items');
  if LArr = nil then
  begin
    LArr := JsGetArr(AObj, 'sources');
  end;
  if LArr <> nil then
  begin
    SetLength(Result.Items, LArr.Length);
    for I := 0 to LArr.Length - 1 do
    begin
      if isObject(LArr[I]) and (LArr[I] <> nil) then
      begin
        Result.Items[I] := ParseSourceItem(TJSObject(LArr[I]));
      end;
    end;
  end;
end;

function ParseDiff(const AObj: TJSObject): TBrowserCollectionDiff;
var
  I: Integer;
  LArr: TJSArray;
  LEntry: TJSObject;
begin
  Result := Default(TBrowserCollectionDiff);
  if AObj = nil then
  begin
    Exit;
  end;
  Result.CollectionId := JsGetStr(AObj, 'collection_id', '');
  Result.BaseRevision := JsGetStr(AObj, 'base_revision', '');
  Result.SelectedCount := Integer(JsGetInt(AObj, 'selected_count', 0));
  Result.SelectedBytes := JsGetInt(AObj, 'selected_bytes', 0);
  Result.NewCount := Integer(JsGetInt(AObj, 'new_count', 0));
  Result.UnchangedCount := Integer(JsGetInt(AObj, 'unchanged_count', 0));
  Result.DuplicateCount := Integer(JsGetInt(AObj, 'duplicate_count', 0));
  Result.ReplacedCount := Integer(JsGetInt(AObj, 'replaced_count', 0));
  Result.RemovedCount := Integer(JsGetInt(AObj, 'removed_count', 0));
  Result.ReservedCount := Integer(JsGetInt(AObj, 'reserved_count', 0));
  LArr := JsGetArr(AObj, 'entries');
  if LArr = nil then
  begin
    LArr := JsGetArr(AObj, 'items');
  end;
  if LArr <> nil then
  begin
    SetLength(Result.Entries, LArr.Length);
    for I := 0 to LArr.Length - 1 do
    begin
      if isObject(LArr[I]) and (LArr[I] <> nil) then
      begin
        LEntry := TJSObject(LArr[I]);
        Result.Entries[I].DisplayName := JsGetStr(LEntry, 'display_name', '');
        Result.Entries[I].ContributionId :=
          JsGetStr(LEntry, 'contribution_id', '');
        Result.Entries[I].ContentId := JsGetStr(LEntry, 'content_id', '');
        Result.Entries[I].ByteLength := JsGetInt(LEntry, 'byte_length', 0);
        Result.Entries[I].Classification := JsGetStrAny(LEntry,
          'classification', 'kind', '');
        Result.Entries[I].ReservedForEval :=
          JsGetBool(LEntry, 'reserved_for_eval', False);
      end;
    end;
  end;
end;

function ParseSelection(const AObj: TJSObject): TBrowserSelectionInfo;
var
  LArr: TJSArray;
begin
  Result := Default(TBrowserSelectionInfo);
  if AObj = nil then
  begin
    Exit;
  end;
  Result.SelectionId := JsGetStrAny(AObj, 'selection_id', 'id', '');
  Result.CollectionId := JsGetStr(AObj, 'collection_id', '');
  Result.ModelId := JsGetStr(AObj, 'model_id', '');
  Result.BaseRevision := JsGetStr(AObj, 'base_revision', '');
  Result.ItemCount := Integer(JsGetInt(AObj, 'item_count', 0));
  if Result.ItemCount = 0 then
  begin
    LArr := JsGetArr(AObj, 'items');
    if LArr <> nil then
    begin
      Result.ItemCount := LArr.Length;
    end;
  end;
  Result.TotalBytes := JsGetInt(AObj, 'total_bytes', 0);
  Result.CreatedUtc := JsGetInt(AObj, 'created_utc', 0);
end;

function ParseBuildStats(const AObj: TJSObject): TBrowserBuildStats;
begin
  Result := Default(TBrowserBuildStats);
  if AObj = nil then
  begin
    Exit;
  end;
  Result.SourceCount := Integer(JsGetInt(AObj, 'source_count', 0));
  Result.LearnedSourceCount :=
    Integer(JsGetInt(AObj, 'learned_source_count', 0));
  Result.ReusedSourceCount :=
    Integer(JsGetInt(AObj, 'reused_source_count', 0));
  Result.ObservationCount := JsGetInt(AObj, 'observation_count', 0);
  Result.IslandCount := Integer(JsGetInt(AObj, 'island_count', 0));
  Result.LinkCount := Integer(JsGetInt(AObj, 'link_count', 0));
  Result.PrunedEvidence := JsGetInt(AObj, 'pruned_evidence', 0);
  Result.PrunedLinks := JsGetInt(AObj, 'pruned_links', 0);
  Result.DroppedProvenance := JsGetInt(AObj, 'dropped_provenance', 0);
  Result.Adaptive := JsGetBool(AObj, 'adaptive', False);
  Result.WorkersUsed := Integer(JsGetInt(AObj, 'workers_used', 0));
  Result.InternalStops := JsGetInt(AObj, 'internal_stops', 0);
  Result.EvidenceBytes := JsGetInt(AObj, 'evidence_bytes', 0);
  Result.CloudCount := Integer(JsGetInt(AObj, 'cloud_count', 0));
  Result.CloudLinkCount := Integer(JsGetInt(AObj, 'cloud_link_count', 0));
  Result.PrunedClouds := JsGetInt(AObj, 'pruned_clouds', 0);
  Result.PrunedCloudLinks := JsGetInt(AObj, 'pruned_cloud_links', 0);
  Result.SelectedBytes := JsGetInt(AObj, 'selected_bytes', 0);
  Result.ProcessedBytes := JsGetInt(AObj, 'processed_bytes', 0);
  Result.OmittedBytes := JsGetInt(AObj, 'omitted_bytes', 0);
  Result.SampledBytes := JsGetInt(AObj, 'sampled_bytes', 0);
  Result.TruncatedStages := Integer(JsGetInt(AObj, 'truncated_stages', 0));
end;

function ParseJob(const AObj: TJSObject): TBrowserLearningJob;
begin
  Result := Default(TBrowserLearningJob);
  if AObj = nil then
  begin
    Exit;
  end;
  Result.JobId := JsGetStrAny(AObj, 'job_id', 'id', '');
  Result.RequestId := JsGetStr(AObj, 'request_id', '');
  Result.Requester := JsGetStrAny(AObj, 'requester', 'requester_username', '');
  if Result.Requester = '' then
  begin
    Result.Requester := IntToStr(JsGetInt(AObj, 'requester_user_id', 0));
  end;
  Result.ModelId := JsGetStr(AObj, 'model_id', '');
  Result.SelectionId := JsGetStr(AObj, 'selection_id', '');
  Result.BaseRevision := JsGetStr(AObj, 'base_revision', '');
  Result.TargetRevision := JsGetStr(AObj, 'target_revision', '');
  Result.Mode := JsGetStr(AObj, 'mode', '');
  Result.Status := JsGetStrAny(AObj, 'job_status', 'status', '');
  Result.LearnMs := JsGetInt(AObj, 'learn_ms', 0);
  Result.PersistMs := JsGetInt(AObj, 'persist_ms', 0);
  Result.ValidateMs := JsGetInt(AObj, 'validate_ms', 0);
  Result.PeakMemoryBytes := JsGetInt(AObj, 'peak_memory_bytes', 0);
  Result.Stats := ParseBuildStats(JsGetObj(AObj, 'stats'));
  Result.ErrorMessage := JsGetStrAny(AObj, 'error_message', 'error', '');
  Result.CreatedUtc := JsGetInt(AObj, 'created_utc', 0);
  Result.FinishedUtc := JsGetInt(AObj, 'finished_utc', 0);
end;

function ParseThemisJob(const AObj: TJSObject): TBrowserThemisJob;
begin
  Result := Default(TBrowserThemisJob);
  if AObj = nil then
  begin
    Exit;
  end;
  Result.JobId := JsGetStrAny(AObj, 'job_id', 'id', '');
  Result.RequestId := JsGetStr(AObj, 'request_id', '');
  Result.Kind := JsGetStr(AObj, 'kind', '');
  Result.ModelId := JsGetStr(AObj, 'model_id', '');
  Result.CollectionId := JsGetStr(AObj, 'collection_id', '');
  Result.ContributionId := JsGetStr(AObj, 'contribution_id', '');
  Result.ContentId := JsGetStr(AObj, 'content_id', '');
  Result.Status := JsGetStr(AObj, 'status', '');
  Result.Phase := JsGetStr(AObj, 'phase', '');
  Result.ProgressDone := JsGetInt(AObj, 'progress_done', 0);
  Result.ProgressTotal := JsGetInt(AObj, 'progress_total', 0);
  Result.ProfileId := JsGetStr(AObj, 'profile_id', '');
  Result.GraphId := JsGetStr(AObj, 'graph_id', '');
  Result.Observed := JsGetInt(AObj, 'observed', 0);
  Result.Windows := JsGetInt(AObj, 'windows', 0);
  Result.Reinforced := JsGetInt(AObj, 'reinforced', 0);
  Result.SourceHash := JsGetStr(AObj, 'source_hash', '');
  Result.FrozenDigest := JsGetStr(AObj, 'frozen_digest', '');
  Result.ErrorMessage := JsGetStrAny(AObj, 'error', 'error_message', '');
  Result.CreatedUtc := JsGetInt(AObj, 'created_utc', 0);
  Result.FinishedUtc := JsGetInt(AObj, 'finished_utc', 0);
end;

function ParseThemisProfile(const AObj: TJSObject): TBrowserThemisProfile;
var
  I: Integer;
  LArr: TJSArray;
  LWeight: TJSObject;
begin
  Result := Default(TBrowserThemisProfile);
  if AObj = nil then
  begin
    Exit;
  end;
  Result.ProfileId := JsGetStrAny(AObj, 'profile_id', 'id', '');
  Result.ModelId := JsGetStr(AObj, 'model_id', '');
  Result.SourceContentId := JsGetStr(AObj, 'source_content_id', '');
  Result.SourceHash := JsGetStr(AObj, 'source_hash', '');
  Result.FrozenDigest := JsGetStr(AObj, 'frozen_digest', '');
  Result.Wins := JsGetInt(AObj, 'wins', 0);
  Result.Ties := JsGetInt(AObj, 'ties', 0);
  Result.Trials := JsGetInt(AObj, 'trials', 0);
  Result.HeldWins := JsGetInt(AObj, 'held_wins', 0);
  Result.HeldTies := JsGetInt(AObj, 'held_ties', 0);
  Result.HeldTrials := JsGetInt(AObj, 'held_trials', 0);
  Result.Updates := JsGetInt(AObj, 'updates', 0);
  LArr := JsGetArr(AObj, 'weights');
  if LArr <> nil then
  begin
    SetLength(Result.Weights, LArr.Length);
    for I := 0 to LArr.Length - 1 do
    begin
      if isObject(LArr[I]) and (LArr[I] <> nil) then
      begin
        LWeight := TJSObject(LArr[I]);
        Result.Weights[I].Id := JsGetStr(LWeight, 'id', '');
        Result.Weights[I].Count := JsGetInt(LWeight, 'count', 0);
        Result.Weights[I].Center := JsGetFloat(LWeight, 'center', 0);
        Result.Weights[I].Weight := JsGetFloat(LWeight, 'weight', 0);
      end;
    end;
  end;
end;

function ParseRevision(const AObj: TJSObject): TBrowserRevisionInfo;
begin
  Result := Default(TBrowserRevisionInfo);
  if AObj = nil then
  begin
    Exit;
  end;
  Result.RevisionId := JsGetStr(AObj, 'revision_id', '');
  Result.BaseRevisionId := JsGetStr(AObj, 'base_revision_id', '');
  Result.Mode := JsGetStr(AObj, 'mode', '');
  Result.FormatVersion := Integer(JsGetInt(AObj, 'format_version', 0));
  Result.IsDefault := JsGetBool(AObj, 'is_default', False);
  Result.Validated := JsGetBool(AObj, 'validated', False);
  Result.ValidationError := JsGetStr(AObj, 'validation_error', '');
  Result.Retained := JsGetBool(AObj, 'retained', False);
  Result.PinnedByLiveChats :=
    Integer(JsGetInt(AObj, 'pinned_by_live_chats', 0));
  Result.PinnedByArchivedChats :=
    Integer(JsGetInt(AObj, 'pinned_by_archived_chats', 0));
  Result.PinnedByChats := Integer(JsGetInt(AObj, 'pinned_by_chats',
    Result.PinnedByLiveChats + Result.PinnedByArchivedChats));
  Result.PinnedByJobs := Integer(JsGetInt(AObj, 'pinned_by_jobs', 0));
  Result.IslandCount := Integer(JsGetInt(AObj, 'island_count', 0));
  Result.CloudCount := Integer(JsGetInt(AObj, 'cloud_count', 0));
  Result.BuilderFingerprint := JsGetStr(AObj, 'builder_fingerprint', '');
end;

function ParseAuditEntry(const AObj: TJSObject): TBrowserReleaseAuditEntry;
begin
  Result := Default(TBrowserReleaseAuditEntry);
  if AObj = nil then
  begin
    Exit;
  end;
  Result.Utc := JsGetInt(AObj, 'utc', 0);
  Result.Actor := JsGetStr(AObj, 'actor', '');
  Result.Action := JsGetStr(AObj, 'action', '');
  Result.ModelId := JsGetStr(AObj, 'model_id', '');
  Result.SourceRevision := JsGetStr(AObj, 'source_revision', '');
  Result.TargetRevision := JsGetStr(AObj, 'target_revision', '');
  Result.ResultText := JsGetStr(AObj, 'result', '');
  Result.Reason := JsGetStr(AObj, 'reason', '');
end;

{ TMuseBrowserApi }

function TMuseBrowserApi.EncodePathSegment(const AValue: String): String;
begin
  Result := encodeURIComponent(AValue);
end;

function TMuseBrowserApi.StatusFromHttpCode(const ACode: Integer): String;
begin
  case ACode of
    200:
      Result := 'ok';
    400:
      Result := 'invalid_request';
    401:
      Result := 'unauthorized';
    403:
      Result := 'forbidden';
    404:
      Result := 'not_found';
    409:
      Result := 'conflict';
    422:
      Result := 'no_candidate';
    503:
      Result := 'unavailable';
  else
    Result := 'internal_error';
  end;
end;

procedure TMuseBrowserApi.InvalidateSession;
begin
  { A fetch may resolve after another account has signed in on the same page. }
  Inc(FSessionEpoch);
end;

procedure TMuseBrowserApi.RequestJson(const AMethod, APath, AToken: String;
  const ABody: TJSObject; const AOnResult: TJsonResultCallback);
var
  LEpoch: NativeInt;
  LHeaders: TJSObject;
  LInit: TJSObject;
  LPromise: TJSPromise;

  function OnResponse(ARespVal: JSValue): JSValue;
  var
    LHttpCode: Integer;
    LResp: TJSFetchResponse;

    function OnText(ATextVal: JSValue): JSValue;
    var
      LErr: String;
      LObj: TJSObject;
      LParsed: JSValue;
      LStatus: String;
      LText: String;
    begin
      Result := nil;
      if LEpoch <> FSessionEpoch then
      begin
        Exit;
      end;
      LText := String(ATextVal);
      LObj := nil;
      try
        LParsed := TJSJSON.parse(LText);
        if isObject(LParsed) and (not isArray(LParsed)) and
            (LParsed <> nil) then
        begin
          LObj := TJSObject(LParsed);
        end;
      except
        LObj := nil;
      end;
      if LObj = nil then
      begin
        AOnResult(True, LHttpCode, StatusFromHttpCode(LHttpCode),
          'Service returned non-JSON response (HTTP ' +
          IntToStr(LHttpCode) + ')', nil);
        Exit;
      end;
      LStatus := JsGetStr(LObj, 'status', StatusFromHttpCode(LHttpCode));
      LErr := JsGetStr(LObj, 'error', '');
      AOnResult(True, LHttpCode, LStatus, LErr, LObj);
    end;

    function OnTextErr(AErrVal: JSValue): JSValue;
    begin
      Result := nil;
      if LEpoch <> FSessionEpoch then
      begin
        Exit;
      end;
      if AErrVal = nil then
      begin
        { Keep parameter referenced. }
      end;
      AOnResult(False, LHttpCode, 'network_error',
        'Failed reading response body from service.', nil);
    end;

  begin
    Result := nil;
    if LEpoch <> FSessionEpoch then
    begin
      Exit;
    end;
    LResp := TJSFetchResponse(ARespVal);
    LHttpCode := Integer(LResp.Status);
    LResp.TextPromise._then(@OnText, @OnTextErr);
  end;

  function OnFetchErr(AErrVal: JSValue): JSValue;
  var
    LMsg: String;
  begin
    Result := nil;
    if LEpoch <> FSessionEpoch then
    begin
      Exit;
    end;
    LMsg := 'Service unreachable. Check that muse.serviced is running.';
    if isObject(AErrVal) and (AErrVal <> nil) then
    begin
      if JsGetStr(TJSObject(AErrVal), 'message', '') <> '' then
      begin
        LMsg := 'Network error: ' +
          JsGetStr(TJSObject(AErrVal), 'message', '');
      end;
    end;
    AOnResult(False, 0, 'network_error', LMsg, nil);
  end;

begin
  LEpoch := FSessionEpoch;
  LHeaders := TJSObject.new;
  LHeaders[MuseProtocolVersionHeader] := MuseProtocolVersionValue;
  LHeaders['Accept'] := 'application/json';
  if AToken <> '' then
  begin
    LHeaders['Authorization'] := 'Bearer ' + AToken;
  end;

  LInit := TJSObject.new;
  LInit['method'] := AMethod;
  LInit['cache'] := 'no-store';
  LInit['credentials'] := 'same-origin';
  LInit['redirect'] := 'error';

  if AMethod = 'POST' then
  begin
    LHeaders['Content-Type'] := 'application/json; charset=utf-8';
    if ABody <> nil then
    begin
      LInit['body'] := TJSJSON.stringify(ABody);
    end
    else
    begin
      LInit['body'] := '{}';
    end;
  end;
  LInit['headers'] := LHeaders;

  LPromise := BrowserFetch(APath, LInit);
  LPromise._then(@OnResponse, @OnFetchErr);
end;

procedure TMuseBrowserApi.Health(const AOnDone: TApiHealthCallback);

  procedure Done(const ATransportOk: Boolean; const AHttpCode: Integer;
    const AStatus, AError: String; const AObj: TJSObject);
  var
    LProtocol: Integer;
  begin
    if (not ATransportOk) or (AHttpCode <> 200) or (AStatus <> 'ok') then
    begin
      AOnDone(False, 0, AError);
      Exit;
    end;
    LProtocol := Integer(JsGetInt(AObj, 'protocol', 0));
    AOnDone(LProtocol = 1, LProtocol, AError);
  end;

begin
  RequestJson('GET', '/v1/health', '', nil, @Done);
end;

procedure TMuseBrowserApi.BootstrapAdmin(const AUsername, APassword: String;
  const AOnDone: TApiAccountCallback);
var
  LBody: TJSObject;

  procedure Done(const ATransportOk: Boolean; const AHttpCode: Integer;
    const AStatus, AError: String; const AObj: TJSObject);
  var
    LAcc: TBrowserAccount;
  begin
    LAcc := Default(TBrowserAccount);
    if ATransportOk and (AHttpCode = 200) and (AStatus = 'ok') then
    begin
      LAcc := ParseAccount(JsGetObj(AObj, 'account'));
      AOnDone(True, AStatus, '', LAcc);
    end
    else
    begin
      AOnDone(False, AStatus, AError, LAcc);
    end;
  end;

begin
  LBody := TJSObject.new;
  LBody['username'] := AUsername;
  LBody['password'] := APassword;
  RequestJson('POST', '/v1/bootstrap-admin', '', LBody, @Done);
end;

procedure TMuseBrowserApi.SignIn(const AUsername, APassword: String;
  const AOnDone: TApiSignInCallback);
var
  LBody: TJSObject;

  procedure Done(const ATransportOk: Boolean; const AHttpCode: Integer;
    const AStatus, AError: String; const AObj: TJSObject);
  var
    LAcc: TBrowserAccount;
    LTok: String;
  begin
    LAcc := Default(TBrowserAccount);
    LTok := '';
    if ATransportOk and (AHttpCode = 200) and (AStatus = 'ok') then
    begin
      LTok := JsGetStr(AObj, 'token', '');
      LAcc := ParseAccount(JsGetObj(AObj, 'account'));
      if (LTok = '') or (LAcc.Username = '') then
      begin
        AOnDone(False, 'internal_error', 'Invalid sign-in payload.', '', LAcc);
        Exit;
      end;
      AOnDone(True, AStatus, '', LTok, LAcc);
    end
    else
    begin
      AOnDone(False, AStatus, AError, '', LAcc);
    end;
  end;

begin
  LBody := TJSObject.new;
  LBody['username'] := AUsername;
  LBody['password'] := APassword;
  RequestJson('POST', '/v1/auth/sign-in', '', LBody, @Done);
end;

procedure TMuseBrowserApi.SignOut(const AToken: String;
  const AOnDone: TApiSimpleCallback);

  procedure Done(const ATransportOk: Boolean; const AHttpCode: Integer;
    const AStatus, AError: String; const AObj: TJSObject);
  begin
    if AObj = nil then
    begin
      { Keep parameter referenced. }
    end;
    AOnDone(ATransportOk and (AHttpCode = 200) and (AStatus = 'ok'),
      AStatus, AError);
  end;

begin
  RequestJson('POST', '/v1/auth/sign-out', AToken, nil, @Done);
end;

procedure TMuseBrowserApi.CurrentAccount(const AToken: String;
  const AOnDone: TApiAccountCallback);

  procedure Done(const ATransportOk: Boolean; const AHttpCode: Integer;
    const AStatus, AError: String; const AObj: TJSObject);
  var
    LAcc: TBrowserAccount;
  begin
    LAcc := Default(TBrowserAccount);
    if ATransportOk and (AHttpCode = 200) and (AStatus = 'ok') then
    begin
      LAcc := ParseAccount(JsGetObj(AObj, 'account'));
      AOnDone(True, AStatus, '', LAcc);
    end
    else
    begin
      AOnDone(False, AStatus, AError, LAcc);
    end;
  end;

begin
  RequestJson('GET', '/v1/auth/me', AToken, nil, @Done);
end;

procedure TMuseBrowserApi.ListModels(const AToken: String;
  const AOnDone: TApiModelsCallback);

  procedure Done(const ATransportOk: Boolean; const AHttpCode: Integer;
    const AStatus, AError: String; const AObj: TJSObject);
  var
    I: Integer;
    LArr: TJSArray;
    LModels: TBrowserModels;
  begin
    SetLength(LModels, 0);
    if ATransportOk and (AHttpCode = 200) and (AStatus = 'ok') then
    begin
      LArr := JsGetArr(AObj, 'models');
      if LArr <> nil then
      begin
        SetLength(LModels, LArr.Length);
        for I := 0 to LArr.Length - 1 do
        begin
          if isObject(LArr[I]) and (LArr[I] <> nil) then
          begin
            LModels[I] := ParseModel(TJSObject(LArr[I]));
          end;
        end;
      end;
      AOnDone(True, AStatus, '', LModels);
    end
    else
    begin
      AOnDone(False, AStatus, AError, LModels);
    end;
  end;

begin
  RequestJson('GET', '/v1/models', AToken, nil, @Done);
end;

procedure TMuseBrowserApi.CreateBranch(const AToken, AModelId, ARevisionId,
  ATitle: String; const AOnDone: TApiBranchCallback);
var
  LBody: TJSObject;

  procedure Done(const ATransportOk: Boolean; const AHttpCode: Integer;
    const AStatus, AError: String; const AObj: TJSObject);
  var
    LBranch: TBrowserBranchInfo;
  begin
    LBranch := Default(TBrowserBranchInfo);
    if ATransportOk and (AHttpCode = 200) and (AStatus = 'ok') then
    begin
      LBranch := ParseBranch(JsGetObj(AObj, 'branch'));
      AOnDone(True, AStatus, '', LBranch);
    end
    else
    begin
      AOnDone(False, AStatus, AError, LBranch);
    end;
  end;

begin
  LBody := TJSObject.new;
  LBody['model_id'] := AModelId;
  LBody['revision_id'] := ARevisionId;
  if ATitle <> '' then
  begin
    LBody['title'] := ATitle;
  end;
  RequestJson('POST', '/v1/branches', AToken, LBody, @Done);
end;

procedure TMuseBrowserApi.ListBranches(const AToken, AQuery: String;
  const AIncludeArchived: Boolean; const AOnDone: TApiBranchesCallback);
var
  LBranchQuery: NativeInt;
  LPath: String;
  LSep: String;

  procedure Done(const ATransportOk: Boolean; const AHttpCode: Integer;
    const AStatus, AError: String; const AObj: TJSObject);
  var
    I: Integer;
    LArr: TJSArray;
    LBranches: TBrowserBranches;
  begin
    if LBranchQuery <> FBranchQuery then
    begin
      Exit;
    end;
    SetLength(LBranches, 0);
    if ATransportOk and (AHttpCode = 200) and (AStatus = 'ok') then
    begin
      LArr := JsGetArr(AObj, 'branches');
      if LArr <> nil then
      begin
        SetLength(LBranches, LArr.Length);
        for I := 0 to LArr.Length - 1 do
        begin
          if isObject(LArr[I]) and (LArr[I] <> nil) then
          begin
            LBranches[I] := ParseBranch(TJSObject(LArr[I]));
          end;
        end;
      end;
      AOnDone(True, AStatus, '', LBranches);
    end
    else
    begin
      AOnDone(False, AStatus, AError, LBranches);
    end;
  end;

begin
  Inc(FBranchQuery);
  LBranchQuery := FBranchQuery;
  LPath := '/v1/branches';
  LSep := '?';
  if Trim(AQuery) <> '' then
  begin
    LPath := LPath + LSep + 'q=' + EncodePathSegment(Trim(AQuery));
    LSep := '&';
  end;
  if AIncludeArchived then
  begin
    LPath := LPath + LSep + 'include_archived=1';
  end;
  RequestJson('GET', LPath, AToken, nil, @Done);
end;

procedure TMuseBrowserApi.GetBranch(const AToken, ABranchId: String;
  const AOnDone: TApiBranchCallback);
var
  LBody: TJSObject;

  procedure Done(const ATransportOk: Boolean; const AHttpCode: Integer;
    const AStatus, AError: String; const AObj: TJSObject);
  var
    LBranch: TBrowserBranchInfo;
  begin
    LBranch := Default(TBrowserBranchInfo);
    if ATransportOk and (AHttpCode = 200) and (AStatus = 'ok') then
    begin
      LBranch := ParseBranch(JsGetObj(AObj, 'branch'));
      AOnDone(True, AStatus, '', LBranch);
    end
    else
    begin
      AOnDone(False, AStatus, AError, LBranch);
    end;
  end;

begin
  LBody := TJSObject.new;
  LBody['branch_id'] := ABranchId;
  RequestJson('POST', '/v1/branches/get', AToken, LBody, @Done);
end;

procedure TMuseBrowserApi.ListBranchTurns(const AToken, ABranchId: String;
  const AOffset, ALimit: Integer; const AOnDone: TApiTurnsCallback);
var
  LBody: TJSObject;

  procedure Done(const ATransportOk: Boolean; const AHttpCode: Integer;
    const AStatus, AError: String; const AObj: TJSObject);
  var
    I: Integer;
    LArr: TJSArray;
    LTotal: Integer;
    LTurns: TBrowserTurns;
  begin
    SetLength(LTurns, 0);
    LTotal := 0;
    if ATransportOk and (AHttpCode = 200) and (AStatus = 'ok') then
    begin
      LArr := JsGetArr(AObj, 'turns');
      if LArr <> nil then
      begin
        SetLength(LTurns, LArr.Length);
        for I := 0 to LArr.Length - 1 do
        begin
          if (not isObject(LArr[I])) or (LArr[I] = nil) or
              (not ParseTurn(TJSObject(LArr[I]), LTurns[I])) then
          begin
            SetLength(LTurns, 0);
            AOnDone(False, 'internal_error',
              'Malformed turn payload in branch transcript.', LTurns, 0);
            Exit;
          end;
        end;
      end;
      LTotal := Integer(JsGetInt(AObj, 'total', Length(LTurns)));
      AOnDone(True, AStatus, '', LTurns, LTotal);
    end
    else
    begin
      AOnDone(False, AStatus, AError, LTurns, 0);
    end;
  end;

begin
  LBody := TJSObject.new;
  LBody['branch_id'] := ABranchId;
  if AOffset > 0 then
  begin
    LBody['offset'] := AOffset;
  end;
  if ALimit > 0 then
  begin
    LBody['limit'] := ALimit;
  end;
  RequestJson('POST', '/v1/branches/turns', AToken, LBody, @Done);
end;

procedure TMuseBrowserApi.RenameBranch(const AToken, ABranchId, ATitle: String;
  const AOnDone: TApiBranchCallback);
var
  LBody: TJSObject;

  procedure Done(const ATransportOk: Boolean; const AHttpCode: Integer;
    const AStatus, AError: String; const AObj: TJSObject);
  var
    LBranch: TBrowserBranchInfo;
  begin
    LBranch := Default(TBrowserBranchInfo);
    if ATransportOk and (AHttpCode = 200) and (AStatus = 'ok') then
    begin
      LBranch := ParseBranch(JsGetObj(AObj, 'branch'));
      AOnDone(True, AStatus, '', LBranch);
    end
    else
    begin
      AOnDone(False, AStatus, AError, LBranch);
    end;
  end;

begin
  LBody := TJSObject.new;
  LBody['title'] := ATitle;
  RequestJson('POST', '/v1/branches/' + EncodePathSegment(ABranchId) +
    '/rename', AToken, LBody, @Done);
end;

procedure TMuseBrowserApi.ArchiveBranch(const AToken, ABranchId: String;
  const AArchived: Boolean; const AOnDone: TApiBranchCallback);
var
  LBody: TJSObject;

  procedure Done(const ATransportOk: Boolean; const AHttpCode: Integer;
    const AStatus, AError: String; const AObj: TJSObject);
  var
    LBranch: TBrowserBranchInfo;
  begin
    LBranch := Default(TBrowserBranchInfo);
    if ATransportOk and (AHttpCode = 200) and (AStatus = 'ok') then
    begin
      LBranch := ParseBranch(JsGetObj(AObj, 'branch'));
      AOnDone(True, AStatus, '', LBranch);
    end
    else
    begin
      AOnDone(False, AStatus, AError, LBranch);
    end;
  end;

begin
  LBody := TJSObject.new;
  LBody['archived'] := AArchived;
  RequestJson('POST', '/v1/branches/' + EncodePathSegment(ABranchId) +
    '/archive', AToken, LBody, @Done);
end;

procedure TMuseBrowserApi.DeleteBranch(const AToken, ABranchId: String;
  const AOnDone: TApiSimpleCallback);

  procedure Done(const ATransportOk: Boolean; const AHttpCode: Integer;
    const AStatus, AError: String; const AObj: TJSObject);
  begin
    if AObj = nil then
    begin
      { Keep parameter referenced. }
    end;
    AOnDone(ATransportOk and (AHttpCode = 200) and (AStatus = 'ok'),
      AStatus, AError);
  end;

begin
  RequestJson('POST', '/v1/branches/' + EncodePathSegment(ABranchId) +
    '/delete', AToken, nil, @Done);
end;

procedure TMuseBrowserApi.ForkBranch(const AToken, ASourceBranchId,
  AParentTurnId, AModelId, ARevisionId, ATitle, ARequestId: String;
  const APromptBytes: TByteArray; const ARebindOnly, AUseOptions: Boolean;
  const AAdaptiveWork: Boolean; const AOptions: TBrowserGenOptions;
  const AOnDone: TApiForkCallback);
var
  LBody: TJSObject;

  procedure Done(const ATransportOk: Boolean; const AHttpCode: Integer;
    const AStatus, AError: String; const AObj: TJSObject);
  var
    LBranch: TBrowserBranchInfo;
    LHasResp: Boolean;
    LResp: TBrowserGenerateResponse;
    LRespObj: TJSObject;
  begin
    LBranch := Default(TBrowserBranchInfo);
    LResp := Default(TBrowserGenerateResponse);
    LHasResp := False;
    if AObj <> nil then
    begin
      LBranch := ParseBranch(JsGetObj(AObj, 'branch'));
      LRespObj := JsGetObj(AObj, 'response');
      if LRespObj <> nil then
      begin
        LHasResp := ParseGenerateResponse(LRespObj, LResp);
      end;
    end;
    if ATransportOk and (AHttpCode = 200) and (AStatus = 'ok') then
    begin
      AOnDone(True, AStatus, '', LBranch, LHasResp, LResp);
    end
    else
    begin
      AOnDone(False, AStatus, AError, LBranch, LHasResp, LResp);
    end;
  end;

begin
  LBody := TJSObject.new;
  LBody['source_branch_id'] := ASourceBranchId;
  LBody['parent_turn_id'] := AParentTurnId;
  LBody['model_id'] := AModelId;
  LBody['revision_id'] := ARevisionId;
  LBody['title'] := ATitle;
  LBody['request_id'] := ARequestId;
  LBody['byte_length'] := Length(APromptBytes);
  LBody['payload_base64'] := EncodeBase64(APromptBytes);
  LBody['rebind_only'] := ARebindOnly;
  LBody['use_options'] := AUseOptions;
  LBody['adaptive_work'] := AAdaptiveWork;
  if AUseOptions then
  begin
    LBody['options'] := SerializeOptions(AOptions, AAdaptiveWork);
  end;
  RequestJson('POST', '/v1/branches/fork', AToken, LBody, @Done);
end;

procedure TMuseBrowserApi.GenerateTurn(const AToken: String;
  const ARequest: TBrowserGenerateRequest;
  const AOnDone: TApiGenerateCallback);
var
  LBody: TJSObject;

  procedure Done(const ATransportOk: Boolean; const AHttpCode: Integer;
    const AStatus, AError: String; const AObj: TJSObject);
  var
    LHasResp: Boolean;
    LResp: TBrowserGenerateResponse;
  begin
    LResp := Default(TBrowserGenerateResponse);
    LHasResp := False;
    if AObj <> nil then
    begin
      LHasResp := ParseGenerateResponse(AObj, LResp);
    end;
    if ATransportOk and (AHttpCode = 200) and (AStatus = 'ok') and LHasResp and
        LResp.Committed then
    begin
      AOnDone(True, AStatus, '', True, LResp);
    end
    else
    begin
      AOnDone(False, AStatus, AError, LHasResp, LResp);
    end;
  end;

begin
  LBody := TJSObject.new;
  LBody['branch_id'] := ARequest.BranchId;
  LBody['parent_turn_id'] := ARequest.ParentTurnId;
  LBody['parent_graph_ref'] := ARequest.ParentGraphRef;
  LBody['request_id'] := ARequest.RequestId;
  LBody['model_id'] := ARequest.ModelId;
  LBody['revision_id'] := ARequest.RevisionId;
  LBody['byte_length'] := Length(ARequest.PromptBytes);
  LBody['payload_base64'] := EncodeBase64(ARequest.PromptBytes);
  LBody['use_options'] := ARequest.UseOptions;
  LBody['rebind_only'] := ARequest.RebindOnly;
  LBody['adaptive_work'] := ARequest.AdaptiveWork;
  if ARequest.UseOptions then
  begin
    LBody['options'] := SerializeOptions(ARequest.Options,
      ARequest.AdaptiveWork);
  end;
  RequestJson('POST', '/v1/generate', AToken, LBody, @Done);
end;

procedure TMuseBrowserApi.ImportCheckpoint(const AToken, AModelId,
  ABranchId: String; const ASnapshotBytes: TByteArray;
  const AOnDone: TApiTurnCallback);
var
  LBody: TJSObject;

  procedure Done(const ATransportOk: Boolean; const AHttpCode: Integer;
    const AStatus, AError: String; const AObj: TJSObject);
  var
    LTurn: TBrowserTurn;
  begin
    LTurn := Default(TBrowserTurn);
    if ATransportOk and (AHttpCode = 200) and (AStatus = 'ok') and
        ParseTurn(JsGetObj(AObj, 'turn'), LTurn) then
    begin
      AOnDone(True, AStatus, '', LTurn);
    end
    else
    begin
      AOnDone(False, AStatus, AError, LTurn);
    end;
  end;

begin
  LBody := TJSObject.new;
  LBody['model_id'] := AModelId;
  LBody['branch_id'] := ABranchId;
  LBody['byte_length'] := Length(ASnapshotBytes);
  LBody['snapshot_base64'] := EncodeBase64(ASnapshotBytes);
  RequestJson('POST', '/v1/checkpoints/import', AToken, LBody, @Done);
end;

procedure TMuseBrowserApi.ExportCheckpoint(const AToken, ATurnId: String;
  const AOnDone: TApiCheckpointExportCallback);
var
  LBody: TJSObject;

  procedure Done(const ATransportOk: Boolean; const AHttpCode: Integer;
    const AStatus, AError: String; const AObj: TJSObject);
  var
    LBytes: TByteArray;
    LDeclared: NativeInt;
    LRef: String;
    LVer: Integer;
  begin
    SetLength(LBytes, 0);
    LRef := '';
    LVer := 0;
    if ATransportOk and (AHttpCode = 200) and (AStatus = 'ok') then
    begin
      LVer := Integer(JsGetInt(AObj, 'version', 0));
      LRef := JsGetStr(AObj, 'reference', '');
      LDeclared := JsGetInt(AObj, 'byte_length', -1);
      if (not DecodeBase64(JsGetStr(AObj, 'snapshot_base64', ''), LBytes)) or
          (Length(LBytes) <> LDeclared) then
      begin
        SetLength(LBytes, 0);
        AOnDone(False, 'internal_error',
          'Exported checkpoint length mismatch.', '', 0, LBytes);
        Exit;
      end;
      AOnDone(True, AStatus, '', LRef, LVer, LBytes);
    end
    else
    begin
      AOnDone(False, AStatus, AError, '', 0, LBytes);
    end;
  end;

begin
  LBody := TJSObject.new;
  LBody['turn_id'] := ATurnId;
  RequestJson('POST', '/v1/checkpoints/export', AToken, LBody, @Done);
end;

procedure TMuseBrowserApi.ListAccounts(const AToken: String;
  const AOnDone: TApiAccountsCallback);

  procedure Done(const ATransportOk: Boolean; const AHttpCode: Integer;
    const AStatus, AError: String; const AObj: TJSObject);
  var
    I: Integer;
    LAccs: TBrowserAccounts;
    LArr: TJSArray;
  begin
    SetLength(LAccs, 0);
    if ATransportOk and (AHttpCode = 200) and (AStatus = 'ok') then
    begin
      LArr := JsGetArr(AObj, 'accounts');
      if LArr <> nil then
      begin
        SetLength(LAccs, LArr.Length);
        for I := 0 to LArr.Length - 1 do
        begin
          if isObject(LArr[I]) and (LArr[I] <> nil) then
          begin
            LAccs[I] := ParseAccount(TJSObject(LArr[I]));
          end;
        end;
      end;
      AOnDone(True, AStatus, '', LAccs);
    end
    else
    begin
      AOnDone(False, AStatus, AError, LAccs);
    end;
  end;

begin
  RequestJson('GET', '/v1/admin/accounts', AToken, nil, @Done);
end;

procedure TMuseBrowserApi.CreateAccount(const AToken, AUsername, APassword,
  ARole: String; const AOnDone: TApiAccountCallback);
var
  LBody: TJSObject;

  procedure Done(const ATransportOk: Boolean; const AHttpCode: Integer;
    const AStatus, AError: String; const AObj: TJSObject);
  var
    LAcc: TBrowserAccount;
  begin
    LAcc := Default(TBrowserAccount);
    if ATransportOk and (AHttpCode = 200) and (AStatus = 'ok') then
    begin
      LAcc := ParseAccount(JsGetObj(AObj, 'account'));
      AOnDone(True, AStatus, '', LAcc);
    end
    else
    begin
      AOnDone(False, AStatus, AError, LAcc);
    end;
  end;

begin
  LBody := TJSObject.new;
  LBody['username'] := AUsername;
  LBody['password'] := APassword;
  LBody['role'] := ARole;
  RequestJson('POST', '/v1/admin/accounts', AToken, LBody, @Done);
end;

procedure TMuseBrowserApi.ResetPassword(const AToken, AUsername,
  ANewPassword: String; const AOnDone: TApiSimpleCallback);
var
  LBody: TJSObject;

  procedure Done(const ATransportOk: Boolean; const AHttpCode: Integer;
    const AStatus, AError: String; const AObj: TJSObject);
  begin
    if AObj = nil then
    begin
      { Keep parameter referenced. }
    end;
    AOnDone(ATransportOk and (AHttpCode = 200) and (AStatus = 'ok'),
      AStatus, AError);
  end;

begin
  LBody := TJSObject.new;
  LBody['username'] := AUsername;
  LBody['new_password'] := ANewPassword;
  RequestJson('POST', '/v1/admin/accounts/reset-password', AToken, LBody,
    @Done);
end;

procedure TMuseBrowserApi.SetAccountRole(const AToken, AUsername,
  ARole: String; const AOnDone: TApiSimpleCallback);
var
  LBody: TJSObject;

  procedure Done(const ATransportOk: Boolean; const AHttpCode: Integer;
    const AStatus, AError: String; const AObj: TJSObject);
  begin
    if AObj = nil then
    begin
      { Keep parameter referenced. }
    end;
    AOnDone(ATransportOk and (AHttpCode = 200) and (AStatus = 'ok'),
      AStatus, AError);
  end;

begin
  LBody := TJSObject.new;
  LBody['username'] := AUsername;
  LBody['role'] := ARole;
  RequestJson('POST', '/v1/admin/accounts/role', AToken, LBody, @Done);
end;

procedure TMuseBrowserApi.SetAccountEnabled(const AToken, AUsername: String;
  const AEnabled: Boolean; const AOnDone: TApiSimpleCallback);
var
  LBody: TJSObject;

  procedure Done(const ATransportOk: Boolean; const AHttpCode: Integer;
    const AStatus, AError: String; const AObj: TJSObject);
  begin
    if AObj = nil then
    begin
      { Keep parameter referenced. }
    end;
    AOnDone(ATransportOk and (AHttpCode = 200) and (AStatus = 'ok'),
      AStatus, AError);
  end;

begin
  LBody := TJSObject.new;
  LBody['username'] := AUsername;
  LBody['enabled'] := AEnabled;
  RequestJson('POST', '/v1/admin/accounts/enabled', AToken, LBody, @Done);
end;

procedure TMuseBrowserApi.RegisterModel(const AToken, AModelId, AManagerRoot,
  AArgoRoot: String; const AOnDone: TApiSimpleCallback);
var
  LBody: TJSObject;

  procedure Done(const ATransportOk: Boolean; const AHttpCode: Integer;
    const AStatus, AError: String; const AObj: TJSObject);
  begin
    if AObj = nil then
    begin
      { Keep parameter referenced. }
    end;
    AOnDone(ATransportOk and (AHttpCode = 200) and (AStatus = 'ok'),
      AStatus, AError);
  end;

begin
  LBody := TJSObject.new;
  LBody['model_id'] := AModelId;
  LBody['manager_root'] := AManagerRoot;
  LBody['argo_root'] := AArgoRoot;
  RequestJson('POST', '/v1/admin/models', AToken, LBody, @Done);
end;

procedure TMuseBrowserApi.ListCollections(const AToken, AModelId: String;
  const AOnDone: TApiCollectionsCallback);
var
  LPath: String;

  procedure Done(const ATransportOk: Boolean; const AHttpCode: Integer;
    const AStatus, AError: String; const AObj: TJSObject);
  var
    I: Integer;
    LArr: TJSArray;
    LCols: TBrowserCollections;
  begin
    SetLength(LCols, 0);
    if ATransportOk and (AHttpCode = 200) and (AStatus = 'ok') then
    begin
      LArr := JsGetArr(AObj, 'collections');
      if LArr <> nil then
      begin
        SetLength(LCols, LArr.Length);
        for I := 0 to LArr.Length - 1 do
        begin
          if isObject(LArr[I]) and (LArr[I] <> nil) then
          begin
            LCols[I] := ParseCollection(TJSObject(LArr[I]));
          end;
        end;
      end;
      AOnDone(True, AStatus, '', LCols);
    end
    else
    begin
      AOnDone(False, AStatus, AError, LCols);
    end;
  end;

begin
  LPath := '/v1/admin/collections';
  if AModelId <> '' then
  begin
    LPath := LPath + '?model_id=' + EncodePathSegment(AModelId);
  end;
  RequestJson('GET', LPath, AToken, nil, @Done);
end;

procedure TMuseBrowserApi.CreateCollection(const AToken, AModelId,
  AName: String; const AOnDone: TApiCollectionCallback);
var
  LBody: TJSObject;

  procedure Done(const ATransportOk: Boolean; const AHttpCode: Integer;
    const AStatus, AError: String; const AObj: TJSObject);
  var
    LCol: TBrowserCollectionInfo;
  begin
    LCol := Default(TBrowserCollectionInfo);
    if ATransportOk and (AHttpCode = 200) and (AStatus = 'ok') then
    begin
      LCol := ParseCollection(JsGetObj(AObj, 'collection'));
      AOnDone(True, AStatus, '', LCol);
    end
    else
    begin
      AOnDone(False, AStatus, AError, LCol);
    end;
  end;

begin
  LBody := TJSObject.new;
  LBody['model_id'] := AModelId;
  LBody['name'] := AName;
  RequestJson('POST', '/v1/admin/collections', AToken, LBody, @Done);
end;

procedure TMuseBrowserApi.StartSourceUpload(const AToken, ACollectionId,
  ADisplayName, AContributionId: String; const AExpectedBytes: NativeInt;
  const AReservedForEval: Boolean; const AOnDone: TApiUploadStartCallback);
var
  LBody: TJSObject;

  procedure Done(const ATransportOk: Boolean; const AHttpCode: Integer;
    const AStatus, AError: String; const AObj: TJSObject);
  begin
    if ATransportOk and (AHttpCode = 200) and (AStatus = 'ok') then
    begin
      AOnDone(True, AStatus, '', JsGetStr(AObj, 'upload_id', ''));
    end
    else
    begin
      AOnDone(False, AStatus, AError, '');
    end;
  end;

begin
  LBody := TJSObject.new;
  LBody['display_name'] := ADisplayName;
  LBody['contribution_id'] := AContributionId;
  LBody['expected_bytes'] := AExpectedBytes;
  LBody['reserved_for_eval'] := AReservedForEval;
  RequestJson('POST', '/v1/admin/collections/' +
    EncodePathSegment(ACollectionId) + '/uploads/start', AToken, LBody, @Done);
end;

procedure TMuseBrowserApi.AppendSourceChunk(const AToken, ACollectionId,
  AUploadId: String; const AChunkBytes: TByteArray;
  const AOnDone: TApiUploadChunkCallback);
var
  LBody: TJSObject;

  procedure Done(const ATransportOk: Boolean; const AHttpCode: Integer;
    const AStatus, AError: String; const AObj: TJSObject);
  begin
    if ATransportOk and (AHttpCode = 200) and (AStatus = 'ok') then
    begin
      AOnDone(True, AStatus, '', JsGetInt(AObj, 'received_bytes', 0));
    end
    else
    begin
      AOnDone(False, AStatus, AError, 0);
    end;
  end;

begin
  LBody := TJSObject.new;
  LBody['byte_length'] := Length(AChunkBytes);
  LBody['payload_base64'] := EncodeBase64(AChunkBytes);
  RequestJson('POST', '/v1/admin/collections/' +
    EncodePathSegment(ACollectionId) + '/uploads/' +
    EncodePathSegment(AUploadId) + '/chunk', AToken, LBody, @Done);
end;

procedure TMuseBrowserApi.FinishSourceUpload(const AToken, ACollectionId,
  AUploadId: String; const AOnDone: TApiUploadFinishCallback);

  procedure Done(const ATransportOk: Boolean; const AHttpCode: Integer;
    const AStatus, AError: String; const AObj: TJSObject);
  var
    LItem: TBrowserSourceItem;
  begin
    LItem := Default(TBrowserSourceItem);
    if ATransportOk and (AHttpCode = 200) and (AStatus = 'ok') then
    begin
      LItem := ParseSourceItem(JsGetObj(AObj, 'item'));
      AOnDone(True, AStatus, '', LItem);
    end
    else
    begin
      AOnDone(False, AStatus, AError, LItem);
    end;
  end;

begin
  RequestJson('POST', '/v1/admin/collections/' +
    EncodePathSegment(ACollectionId) + '/uploads/' +
    EncodePathSegment(AUploadId) + '/finish', AToken, nil, @Done);
end;

procedure TMuseBrowserApi.RemoveCollectionSource(const AToken, ACollectionId,
  AItemId, AContributionId: String; const AOnDone: TApiSimpleCallback);
var
  LBody: TJSObject;

  procedure Done(const ATransportOk: Boolean; const AHttpCode: Integer;
    const AStatus, AError: String; const AObj: TJSObject);
  begin
    if AObj = nil then
    begin
      { Keep parameter referenced. }
    end;
    AOnDone(ATransportOk and (AHttpCode = 200) and (AStatus = 'ok'),
      AStatus, AError);
  end;

begin
  LBody := TJSObject.new;
  LBody['item_id'] := AItemId;
  LBody['contribution_id'] := AContributionId;
  RequestJson('POST', '/v1/admin/collections/' +
    EncodePathSegment(ACollectionId) + '/sources/remove', AToken, LBody, @Done);
end;

procedure TMuseBrowserApi.DiffCollection(const AToken, ACollectionId,
  ABaseRevision: String; const AOnDone: TApiDiffCallback);
var
  LBody: TJSObject;

  procedure Done(const ATransportOk: Boolean; const AHttpCode: Integer;
    const AStatus, AError: String; const AObj: TJSObject);
  var
    LDiff: TBrowserCollectionDiff;
  begin
    LDiff := Default(TBrowserCollectionDiff);
    if ATransportOk and (AHttpCode = 200) and (AStatus = 'ok') then
    begin
      if JsGetObj(AObj, 'diff') <> nil then
      begin
        LDiff := ParseDiff(JsGetObj(AObj, 'diff'));
      end
      else
      begin
        LDiff := ParseDiff(AObj);
      end;
      AOnDone(True, AStatus, '', LDiff);
    end
    else
    begin
      AOnDone(False, AStatus, AError, LDiff);
    end;
  end;

begin
  LBody := TJSObject.new;
  LBody['base_revision'] := ABaseRevision;
  RequestJson('POST', '/v1/admin/collections/' +
    EncodePathSegment(ACollectionId) + '/diff', AToken, LBody, @Done);
end;

procedure TMuseBrowserApi.FreezeSelection(const AToken, ACollectionId,
  ABaseRevision: String; const AOnDone: TApiSelectionCallback);
var
  LBody: TJSObject;

  procedure Done(const ATransportOk: Boolean; const AHttpCode: Integer;
    const AStatus, AError: String; const AObj: TJSObject);
  var
    LSel: TBrowserSelectionInfo;
  begin
    LSel := Default(TBrowserSelectionInfo);
    if ATransportOk and (AHttpCode = 200) and (AStatus = 'ok') then
    begin
      LSel := ParseSelection(JsGetObj(AObj, 'selection'));
      AOnDone(True, AStatus, '', LSel);
    end
    else
    begin
      AOnDone(False, AStatus, AError, LSel);
    end;
  end;

begin
  LBody := TJSObject.new;
  LBody['base_revision'] := ABaseRevision;
  RequestJson('POST', '/v1/admin/collections/' +
    EncodePathSegment(ACollectionId) + '/selections', AToken, LBody, @Done);
end;

procedure TMuseBrowserApi.ListLearningJobs(const AToken: String;
  const AOnDone: TApiJobsCallback);

  procedure Done(const ATransportOk: Boolean; const AHttpCode: Integer;
    const AStatus, AError: String; const AObj: TJSObject);
  var
    I: Integer;
    LArr: TJSArray;
    LJobs: TBrowserLearningJobs;
  begin
    SetLength(LJobs, 0);
    if ATransportOk and (AHttpCode = 200) and (AStatus = 'ok') then
    begin
      LArr := JsGetArr(AObj, 'jobs');
      if LArr <> nil then
      begin
        SetLength(LJobs, LArr.Length);
        for I := 0 to LArr.Length - 1 do
        begin
          if isObject(LArr[I]) and (LArr[I] <> nil) then
          begin
            LJobs[I] := ParseJob(TJSObject(LArr[I]));
          end;
        end;
      end;
      AOnDone(True, AStatus, '', LJobs);
    end
    else
    begin
      AOnDone(False, AStatus, AError, LJobs);
    end;
  end;

begin
  RequestJson('GET', '/v1/admin/jobs', AToken, nil, @Done);
end;

procedure TMuseBrowserApi.StartLearningJob(const AToken, ARequestId, AModelId,
  ASelectionId, ABaseRevision, ATargetRevision, AMode: String;
  const AEnableClouds: Boolean; const AOnDone: TApiJobCallback);
var
  LBody: TJSObject;

  procedure Done(const ATransportOk: Boolean; const AHttpCode: Integer;
    const AStatus, AError: String; const AObj: TJSObject);
  var
    LJob: TBrowserLearningJob;
  begin
    LJob := Default(TBrowserLearningJob);
    if ATransportOk and (AHttpCode = 200) and (AStatus = 'ok') then
    begin
      LJob := ParseJob(JsGetObj(AObj, 'job'));
      AOnDone(True, AStatus, '', LJob);
    end
    else
    begin
      AOnDone(False, AStatus, AError, LJob);
    end;
  end;

begin
  LBody := TJSObject.new;
  LBody['request_id'] := ARequestId;
  LBody['model_id'] := AModelId;
  LBody['selection_id'] := ASelectionId;
  LBody['base_revision'] := ABaseRevision;
  LBody['target_revision'] := ATargetRevision;
  LBody['mode'] := AMode;
  LBody['enable_clouds'] := AEnableClouds;
  RequestJson('POST', '/v1/admin/jobs', AToken, LBody, @Done);
end;

procedure TMuseBrowserApi.CancelLearningJob(const AToken, AJobId: String;
  const AOnDone: TApiJobCallback);

  procedure Done(const ATransportOk: Boolean; const AHttpCode: Integer;
    const AStatus, AError: String; const AObj: TJSObject);
  var
    LJob: TBrowserLearningJob;
  begin
    LJob := Default(TBrowserLearningJob);
    if ATransportOk and (AHttpCode = 200) and (AStatus = 'ok') then
    begin
      LJob := ParseJob(JsGetObj(AObj, 'job'));
      AOnDone(True, AStatus, '', LJob);
    end
    else
    begin
      AOnDone(False, AStatus, AError, LJob);
    end;
  end;

begin
  RequestJson('POST', '/v1/admin/jobs/' + EncodePathSegment(AJobId) +
    '/cancel', AToken, nil, @Done);
end;

procedure TMuseBrowserApi.ListModelRevisions(const AToken, AModelId: String;
  const AOnDone: TApiRevisionsCallback);

  procedure Done(const ATransportOk: Boolean; const AHttpCode: Integer;
    const AStatus, AError: String; const AObj: TJSObject);
  var
    I: Integer;
    LArr: TJSArray;
    LDefRev: String;
    LRevs: TBrowserRevisions;
  begin
    LDefRev := '';
    SetLength(LRevs, 0);
    if ATransportOk and (AHttpCode = 200) and (AStatus = 'ok') then
    begin
      LDefRev := JsGetStr(AObj, 'default_revision', '');
      LArr := JsGetArr(AObj, 'revisions');
      if LArr <> nil then
      begin
        SetLength(LRevs, LArr.Length);
        for I := 0 to LArr.Length - 1 do
        begin
          if isObject(LArr[I]) and (LArr[I] <> nil) then
          begin
            LRevs[I] := ParseRevision(TJSObject(LArr[I]));
          end;
        end;
      end;
      AOnDone(True, AStatus, '', LDefRev, LRevs);
    end
    else
    begin
      AOnDone(False, AStatus, AError, '', LRevs);
    end;
  end;

begin
  RequestJson('GET', '/v1/admin/models/' + EncodePathSegment(AModelId) +
    '/revisions', AToken, nil, @Done);
end;

procedure TMuseBrowserApi.PublishRevision(const AToken, AModelId,
  AExpectedDefault, ATargetRevision, AReason: String;
  const AOnDone: TApiReleaseActionCallback);
var
  LBody: TJSObject;

  procedure Done(const ATransportOk: Boolean; const AHttpCode: Integer;
    const AStatus, AError: String; const AObj: TJSObject);
  var
    LAudit: TBrowserReleaseAuditEntry;
    LCurDef: String;
  begin
    LAudit := Default(TBrowserReleaseAuditEntry);
    LCurDef := JsGetStr(AObj, 'current_default', '');
    if JsGetObj(AObj, 'audit') <> nil then
    begin
      LAudit := ParseAuditEntry(JsGetObj(AObj, 'audit'));
    end;
    AOnDone(ATransportOk and (AHttpCode = 200) and (AStatus = 'ok'),
      AStatus, AError, LCurDef, LAudit);
  end;

begin
  LBody := TJSObject.new;
  LBody['expected_default'] := AExpectedDefault;
  LBody['target_revision'] := ATargetRevision;
  LBody['reason'] := AReason;
  RequestJson('POST', '/v1/admin/models/' + EncodePathSegment(AModelId) +
    '/publish', AToken, LBody, @Done);
end;

procedure TMuseBrowserApi.RollbackRevision(const AToken, AModelId,
  AExpectedDefault, ATargetRevision, AReason: String;
  const AOnDone: TApiReleaseActionCallback);
var
  LBody: TJSObject;

  procedure Done(const ATransportOk: Boolean; const AHttpCode: Integer;
    const AStatus, AError: String; const AObj: TJSObject);
  var
    LAudit: TBrowserReleaseAuditEntry;
    LCurDef: String;
  begin
    LAudit := Default(TBrowserReleaseAuditEntry);
    LCurDef := JsGetStr(AObj, 'current_default', '');
    if JsGetObj(AObj, 'audit') <> nil then
    begin
      LAudit := ParseAuditEntry(JsGetObj(AObj, 'audit'));
    end;
    AOnDone(ATransportOk and (AHttpCode = 200) and (AStatus = 'ok'),
      AStatus, AError, LCurDef, LAudit);
  end;

begin
  LBody := TJSObject.new;
  LBody['expected_default'] := AExpectedDefault;
  LBody['target_revision'] := ATargetRevision;
  LBody['reason'] := AReason;
  RequestJson('POST', '/v1/admin/models/' + EncodePathSegment(AModelId) +
    '/rollback', AToken, LBody, @Done);
end;

procedure TMuseBrowserApi.CollectModelArtifacts(const AToken,
  AModelId: String; const AOnDone: TApiCollectCallback);

  procedure Done(const ATransportOk: Boolean; const AHttpCode: Integer;
    const AStatus, AError: String; const AObj: TJSObject);
  var
    I: Integer;
    LArr: TJSArray;
    LProt: TStringListArray;
    LRem: Integer;
  begin
    SetLength(LProt, 0);
    LRem := 0;
    if ATransportOk and (AHttpCode = 200) and (AStatus = 'ok') then
    begin
      LRem := Integer(JsGetInt(AObj, 'removed_objects', 0));
      LArr := JsGetArr(AObj, 'protected_revisions');
      if LArr <> nil then
      begin
        SetLength(LProt, LArr.Length);
        for I := 0 to LArr.Length - 1 do
        begin
          if isString(LArr[I]) then
          begin
            LProt[I] := String(LArr[I]);
          end;
        end;
      end;
      AOnDone(True, AStatus, '', LRem, LProt);
    end
    else
    begin
      AOnDone(False, AStatus, AError, 0, LProt);
    end;
  end;

begin
  RequestJson('POST', '/v1/admin/models/' + EncodePathSegment(AModelId) +
    '/collect', AToken, nil, @Done);
end;

procedure TMuseBrowserApi.ListReleaseAudit(const AToken, AModelId: String;
  const AOnDone: TApiAuditCallback);

  procedure Done(const ATransportOk: Boolean; const AHttpCode: Integer;
    const AStatus, AError: String; const AObj: TJSObject);
  var
    I: Integer;
    LArr: TJSArray;
    LEntries: TBrowserReleaseAuditEntries;
  begin
    SetLength(LEntries, 0);
    if ATransportOk and (AHttpCode = 200) and (AStatus = 'ok') then
    begin
      LArr := JsGetArr(AObj, 'entries');
      if LArr = nil then
      begin
        LArr := JsGetArr(AObj, 'audit');
      end;
      if LArr <> nil then
      begin
        SetLength(LEntries, LArr.Length);
        for I := 0 to LArr.Length - 1 do
        begin
          if isObject(LArr[I]) and (LArr[I] <> nil) then
          begin
            LEntries[I] := ParseAuditEntry(TJSObject(LArr[I]));
          end;
        end;
      end;
      AOnDone(True, AStatus, '', LEntries);
    end
    else
    begin
      AOnDone(False, AStatus, AError, LEntries);
    end;
  end;

begin
  RequestJson('GET', '/v1/admin/models/' + EncodePathSegment(AModelId) +
    '/audit', AToken, nil, @Done);
end;

procedure TMuseBrowserApi.RecoverOrphanPin(const AToken, AModelId, APinToken,
  AReason: String; const AOnDone: TApiPinRecoverCallback);
var
  LBody: TJSObject;

  procedure Done(const ATransportOk: Boolean; const AHttpCode: Integer;
    const AStatus, AError: String; const AObj: TJSObject);
  var
    LOutcome: String;
  begin
    LOutcome := JsGetStr(AObj, 'outcome', '');
    AOnDone(ATransportOk and (AHttpCode = 200) and (AStatus = 'ok'),
      AStatus, AError, LOutcome);
  end;

begin
  LBody := TJSObject.new;
  LBody['model_id'] := AModelId;
  LBody['pin_token'] := APinToken;
  LBody['reason'] := AReason;
  RequestJson('POST', '/v1/admin/pins/recover', AToken, LBody, @Done);
end;

procedure TMuseBrowserApi.StartThemisPretrain(const AToken, ARequestId,
  AModelId, ACollectionId, AContributionId: String;
  const ABytes, APairs: NativeInt; const AExamples: Boolean;
  const AOnDone: TApiThemisJobCallback);
var
  LBody: TJSObject;

  procedure Done(const ATransportOk: Boolean; const AHttpCode: Integer;
    const AStatus, AError: String; const AObj: TJSObject);
  var
    LJob: TBrowserThemisJob;
  begin
    LJob := Default(TBrowserThemisJob);
    if ATransportOk and (AHttpCode = 200) and (AStatus = 'ok') then
    begin
      LJob := ParseThemisJob(JsGetObj(AObj, 'job'));
      AOnDone(True, AStatus, '', LJob);
    end
    else
    begin
      AOnDone(False, AStatus, AError, LJob);
    end;
  end;

begin
  LBody := TJSObject.new;
  LBody['request_id'] := ARequestId;
  LBody['model_id'] := AModelId;
  LBody['collection_id'] := ACollectionId;
  LBody['contribution_id'] := AContributionId;
  LBody['bytes'] := ABytes;
  LBody['pairs'] := APairs;
  LBody['examples'] := AExamples;
  RequestJson('POST', '/v1/admin/themis/pretrain', AToken, LBody, @Done);
end;

procedure TMuseBrowserApi.GetThemisJob(const AToken, AJobId: String;
  const AOnDone: TApiThemisJobCallback);

  procedure Done(const ATransportOk: Boolean; const AHttpCode: Integer;
    const AStatus, AError: String; const AObj: TJSObject);
  var
    LJob: TBrowserThemisJob;
  begin
    LJob := Default(TBrowserThemisJob);
    if ATransportOk and (AHttpCode = 200) and (AStatus = 'ok') then
    begin
      LJob := ParseThemisJob(JsGetObj(AObj, 'job'));
      AOnDone(True, AStatus, '', LJob);
    end
    else
    begin
      AOnDone(False, AStatus, AError, LJob);
    end;
  end;

begin
  RequestJson('GET', '/v1/admin/themis/jobs/' +
    EncodePathSegment(AJobId), AToken, nil, @Done);
end;

procedure TMuseBrowserApi.GetThemisProfile(const AToken, AProfileId: String;
  const AOnDone: TApiThemisProfileCallback);

  procedure Done(const ATransportOk: Boolean; const AHttpCode: Integer;
    const AStatus, AError: String; const AObj: TJSObject);
  var
    LProfile: TBrowserThemisProfile;
  begin
    LProfile := Default(TBrowserThemisProfile);
    if ATransportOk and (AHttpCode = 200) and (AStatus = 'ok') then
    begin
      LProfile := ParseThemisProfile(JsGetObj(AObj, 'profile'));
      AOnDone(True, AStatus, '', LProfile);
    end
    else
    begin
      AOnDone(False, AStatus, AError, LProfile);
    end;
  end;

begin
  RequestJson('GET', '/v1/admin/themis/profiles/' +
    EncodePathSegment(AProfileId), AToken, nil, @Done);
end;

procedure TMuseBrowserApi.StartThemisLearning(const AToken, ARequestId,
  AModelId, ACollectionId, AContributionId, AProfileId: String;
  const ABytes, ABits: NativeInt; const AOnDone: TApiThemisJobCallback);
var
  LBody: TJSObject;

  procedure Done(const ATransportOk: Boolean; const AHttpCode: Integer;
    const AStatus, AError: String; const AObj: TJSObject);
  var
    LJob: TBrowserThemisJob;
  begin
    LJob := Default(TBrowserThemisJob);
    if ATransportOk and (AHttpCode = 200) and (AStatus = 'ok') then
    begin
      LJob := ParseThemisJob(JsGetObj(AObj, 'job'));
      AOnDone(True, AStatus, '', LJob);
    end
    else
    begin
      AOnDone(False, AStatus, AError, LJob);
    end;
  end;

begin
  LBody := TJSObject.new;
  LBody['request_id'] := ARequestId;
  LBody['model_id'] := AModelId;
  LBody['collection_id'] := ACollectionId;
  LBody['contribution_id'] := AContributionId;
  LBody['profile_id'] := AProfileId;
  LBody['bytes'] := ABytes;
  LBody['bits'] := ABits;
  RequestJson('POST', '/v1/admin/themis/learn', AToken, LBody, @Done);
end;

end.
