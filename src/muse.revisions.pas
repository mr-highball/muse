(*
Copyright (c) 2026 mr-highball
SPDX-License-Identifier: LicenseRef-Muse-NC-1.0
Muse - noncommercial research and use with attribution.
Commercial use requires written permission. See LICENSE and NOTICE.md.
*)
unit muse.revisions;

{$mode delphi}
{$H+}

interface

uses
  Classes,
  SysUtils,
  muse.model,
  muse.source.store;

const
  RevisionStageFormatVersion = 2;

type
  TStageMode = (smIncremental, smRebuild);

  TRevisionSource = record
    ContributionId: String;
    ContentId: String;
    Bytes: TBytes;
  end;
  TRevisionSources = array of TRevisionSource;

  TRevisionBuildStats = record
    SourceCount: Integer;
    LearnedSourceCount: Integer;
    ReusedSourceCount: Integer;
    ObservationCount: Int64;
    IslandCount: Integer;
    LinkCount: Integer;
    PrunedEvidence: Int64;
    PrunedLinks: Int64;
    DroppedProvenance: Int64;
    Adaptive: Boolean;
    WorkersUsed: Integer;
    InternalStops: Int64;
    EvidenceBytes: Int64;
    CloudCount: Integer;
    CloudLinkCount: Integer;
    PrunedClouds: Int64;
    PrunedCloudLinks: Int64;
    SelectedBytes: Int64;
    ProcessedBytes: Int64;
    OmittedBytes: Int64;
    SampledBytes: Int64;
    TruncatedStages: Integer;
  end;

  IRevisionBuildControl = interface
    ['{62E2723D-0FC1-465D-8299-A37DA83CC6CE}']
    function Cancelled: Boolean;
    procedure Report(const APhase: String; const ADone, ATotal: Int64);
  end;

  TRevisionBuilder = class abstract
  public
    function Fingerprint: String; virtual; abstract;
    function Build(const ASources: TRevisionSources; const AMode: TStageMode;
      const AControl: IRevisionBuildControl; out AIslands: TMuseIslands;
      out AStats: TRevisionBuildStats; out AError: String): Boolean; virtual; abstract;
    function BuildModel(const ASources: TRevisionSources; const AMode: TStageMode;
      const AControl: IRevisionBuildControl; out AModel: TMuseModel;
      out AStats: TRevisionBuildStats; out AError: String): Boolean; virtual;
  end;

  TRevisionArtifacts = class abstract
  public
    function WriteModel(const ARoot, AModelId, ARevisionId: String;
      const AIslands: TMuseIslands; out AError: String): Boolean; overload; virtual; abstract;
    function WriteModel(const ARoot, AModelId, ARevisionId: String;
      const AModel: TMuseModel; out AError: String): Boolean; overload; virtual;
    function RevisionExists(const ARoot, ARevisionId: String): Boolean; virtual; abstract;
    function ValidateRevision(const ARoot, ARevisionId: String;
      out AError: String): Boolean; virtual; abstract;
    function RemoveRevision(const ARoot, ARevisionId: String;
      out AError: String): Boolean; virtual; abstract;
    function ListRevisions(const ARoot: String; out ARevisionIds: TStringArray;
      out AError: String): Boolean; virtual; abstract;
    function CollectUnreferenced(const ARoot: String;
      const ARetainedRevisionIds: array of String; out ARemoved: Integer;
      out AError: String): Boolean; virtual; abstract;
  end;

  TStageStatus = (ssStaged, ssAlreadyStaged, ssCancelled, ssLockBusy,
    ssConflict, ssInvalid, ssBuildFailed, ssStoreFailed);

  TStageRequest = record
    ModelId: String;
    RevisionId: String;
    BaseRevisionId: String;
    Mode: TStageMode;
    ExpectedDefaultRevision: String;
    ActorId: String;
    Control: IRevisionBuildControl;
    CancelBeforeBuild: Boolean;
    CancelBeforeWrite: Boolean;
  end;

  TStageReceipt = record
    Status: TStageStatus;
    RevisionId: String;
    BaseRevisionId: String;
    SelectionCount: Integer;
    AddedCount: Integer;
    RetryCount: Integer;
    Stats: TRevisionBuildStats;
    Validated: Boolean;
    RecoveredPartialStage: Boolean;
    Message: String;
  end;

  TPublishStatus = (psPublished, psAlreadyPublished, psLockBusy,
    psStaleDefault, psMissingRevision, psInvalidPublication);

  TPublicationReceipt = record
    Status: TPublishStatus;
    PreviousRevision: String;
    PublishedRevision: String;
    Message: String;
  end;

  TRetentionKind = (rkActiveRead, rkSavedChat, rkArchivedChat, rkBranch,
    rkLearningJob, rkRelease, rkRemotePeer);

  TCollectionReceipt = record
    RemovedRevisions: Integer;
    RemovedArtifacts: Integer;
    RemovedSources: Integer;
    RecoveredOrphans: Integer;
  end;

  TRevisionInfo = record
    RevisionId: String;
    BaseRevisionId: String;
    Mode: TStageMode;
    BuilderFingerprint: String;
    Stats: TRevisionBuildStats;
    IsDefault: Boolean;
    Retained: Boolean;
  end;
  TRevisionInfos = array of TRevisionInfo;

  TRetentionInfo = record
    RevisionId: String;
    Kind: TRetentionKind;
    OwnerId: String;
  end;
  TRetentionInfos = array of TRetentionInfo;

  TAuditEntry = record
    UnixTime: Int64;
    ActorId: String;
    Operation: String;
    SourceRevision: String;
    TargetRevision: String;
    Outcome: String;
  end;
  TAuditEntries = array of TAuditEntry;

  TRevisionManager = class
  private
    FServiceRoot: String;
    FRoot: String;
    FModelId: String;
    FBuilder: TRevisionBuilder;
    FArtifacts: TRevisionArtifacts;
    FSourceStore: IRevisionSourceStore;
    function LifecycleRoot: String;
    function StagePath(const ARevisionId: String): String;
    function DefaultPath: String;
    function ReferencesPath: String;
    function AuditPath: String;
    function LeasePath: String;
    procedure EnsureRoots;
    function AcquireWriter(out ALease: TObject; out AError: String): Boolean;
    function LoadStageDocument(const ARevisionId: String; out AInfo: TRevisionInfo;
      out ASources, AAdditions: TRevisionSources; out AHasAdditions: Boolean;
      out AError: String): Boolean;
    function LoadStageMetadata(const ARevisionId: String; out AInfo: TRevisionInfo;
      out ASources: TRevisionSources; out AError: String): Boolean;
    function LoadStageSources(const ARevisionId: String; out AInfo: TRevisionInfo;
      out ASources: TRevisionSources; out AError: String): Boolean;
    function SaveStage(const ARequest: TStageRequest;
      const ASources, AAdditions: TRevisionSources;
      const AStats: TRevisionBuildStats; out AError: String): Boolean;
    function MergeSources(const ABase, AAdditions: TRevisionSources;
      out AMerged: TRevisionSources; out AAdded, ARetried: Integer;
      out AError: String): Boolean;
    function NormalizeSources(var ASources: TRevisionSources;
      out AError: String): Boolean;
    function TryReadDefault(out ARevisionId: String; out AError: String): Boolean;
    procedure WriteDefault(const ARevisionId: String);
    function LoadRetentions(out AItems: TRetentionInfos;
      out AError: String): Boolean;
    function SaveRetentions(const AItems: TRetentionInfos;
      out AError: String): Boolean;
    function RetainedRevisionIds(out AIds: TStringArray;
      out AError: String): Boolean;
    function RecoverPartial(const ARevisionId: String;
      out ARecovered: Boolean; out AError: String): Boolean;
    function RecoverAllOrphans(out ARecovered: Integer;
      out AError: String): Boolean;
    function CollectSources(const ARemaining: TRevisionInfos;
      out ARemoved: Integer; out AError: String): Boolean;
    procedure AppendAudit(const AActorId, AOperation, ASourceRevision,
      ATargetRevision, AOutcome: String);
    function SwitchDefault(const ARevisionId, AExpectedDefault, AOperation,
      AOutcome: String; out AReceipt: TPublicationReceipt;
      const AActorId: String): Boolean;
  public
    constructor Create(const AServiceRoot, AModelId: String;
      const ABuilder: TRevisionBuilder; const AArtifacts: TRevisionArtifacts;
      const ASourceStore: IRevisionSourceStore = nil);
    function Stage(const ARequest: TStageRequest; const ASources: TRevisionSources;
      out AReceipt: TStageReceipt): Boolean;
    function Publish(const ARevisionId, AExpectedDefault: String;
      out AReceipt: TPublicationReceipt; const AActorId: String = 'system'): Boolean;
    function Rollback(const ARevisionId, AExpectedDefault: String;
      out AReceipt: TPublicationReceipt; const AActorId: String = 'system'): Boolean;
    function DefaultRevision: String;
    function Retain(const ARevisionId: String; const AKind: TRetentionKind;
      const AOwnerId: String; out AError: String): Boolean;
    function Release(const ARevisionId: String; const AKind: TRetentionKind;
      const AOwnerId: String; out AError: String): Boolean;
    function IsRetained(const ARevisionId: String): Boolean;
    function Collect(out AReceipt: TCollectionReceipt; out AError: String;
      const AActorId: String = 'system'): Boolean;
    function Selection(const ARevisionId: String; out ASources: TRevisionSources;
      out AError: String): Boolean;
    function ListRevisions(out AItems: TRevisionInfos; out AError: String): Boolean;
    function ListRetentions(out AItems: TRetentionInfos; out AError: String): Boolean;
    function ListAudit(out AItems: TAuditEntries; out AError: String): Boolean;
    property ModelId: String read FModelId;
    property ModelRoot: String read FRoot;
  end;

implementation

uses
  DateUtils,
  argo.identifiers,
  muse.lifecycle.lock,
  {$IFDEF MSWINDOWS}Windows{$ELSE}BaseUnix{$ENDIF};

type
  TStageDocument = record
    Info: TRevisionInfo;
    ModelId: String;
    Sources: TRevisionSources;
  end;

function CopyBytes(const AValue: TBytes): TBytes;
begin
  Result := nil;
  SetLength(Result, Length(AValue));
  if Length(AValue) > 0 then
  begin
    Move(AValue[0], Result[0], Length(AValue));
  end;
end;

function CopySource(const ASource: TRevisionSource): TRevisionSource;
begin
  Result := Default(TRevisionSource);
  Result.ContributionId := ASource.ContributionId;
  Result.ContentId := ASource.ContentId;
  Result.Bytes := CopyBytes(ASource.Bytes);
end;

function SameBytes(const ALeft, ARight: TBytes): Boolean;
begin
  Result := Length(ALeft) = Length(ARight);
  if Result and (Length(ALeft) > 0) then
  begin
    Result := CompareMem(@ALeft[0], @ARight[0], Length(ALeft));
  end;
end;

function SameSourceIdentities(const ALeft, ARight: TRevisionSources): Boolean;
var
  LIndex: Integer;
begin
  if Length(ALeft) <> Length(ARight) then
  begin
    Exit(False);
  end;
  for LIndex := 0 to High(ALeft) do
  begin
    if (ALeft[LIndex].ContributionId <> ARight[LIndex].ContributionId) or
        (ALeft[LIndex].ContentId <> ARight[LIndex].ContentId) then
    begin
      Exit(False);
    end;
  end;
  Result := True;
end;

function MergeSourceIdentities(const ABase, AAdditions: TRevisionSources;
  out AMerged: TRevisionSources): Boolean;
var
  LAddition: TRevisionSource;
  LFound: Integer;
  LIndex: Integer;
begin
  AMerged := nil;
  SetLength(AMerged, Length(ABase));
  for LIndex := 0 to High(ABase) do
  begin
    AMerged[LIndex].ContributionId := ABase[LIndex].ContributionId;
    AMerged[LIndex].ContentId := ABase[LIndex].ContentId;
  end;
  for LAddition in AAdditions do
  begin
    LFound := -1;
    for LIndex := 0 to High(AMerged) do
    begin
      if AMerged[LIndex].ContributionId = LAddition.ContributionId then
      begin
        LFound := LIndex;
        Break;
      end;
    end;
    if LFound >= 0 then
    begin
      if AMerged[LFound].ContentId <> LAddition.ContentId then
      begin
        AMerged := nil;
        Exit(False);
      end;
      Continue;
    end;
    SetLength(AMerged, Length(AMerged) + 1);
    AMerged[High(AMerged)].ContributionId := LAddition.ContributionId;
    AMerged[High(AMerged)].ContentId := LAddition.ContentId;
  end;
  Result := True;
end;

function TemporaryPath(const APath: String): String;
var
  LGuid: TGuid;
  LToken: String;
begin
  CreateGUID(LGuid);
  LToken := LowerCase(GUIDToString(LGuid));
  LToken := StringReplace(LToken, '{', '', [rfReplaceAll]);
  LToken := StringReplace(LToken, '}', '', [rfReplaceAll]);
  Result := APath + '.pending-' + LToken;
end;

procedure ReplaceTextFile(const APath: String; const ALines: TStrings);
var
  LTemporary: String;
  LReplaced: Boolean;
  LFile: TFileStream;
  LMemory: TMemoryStream;
  {$IFDEF MSWINDOWS}
  LWidePath: UnicodeString;
  LWideTemporary: UnicodeString;
  {$ENDIF}
begin
  LTemporary := TemporaryPath(APath);
  try
    LMemory := TMemoryStream.Create;
    try
      ALines.SaveToStream(LMemory, TEncoding.UTF8);
      LMemory.Position := 0;
      LFile := TFileStream.Create(LTemporary, fmCreate);
      try
        LFile.CopyFrom(LMemory, LMemory.Size);
        if not FileFlush(LFile.Handle) then
        begin
          raise EWriteError.Create('Cannot flush ' + APath);
        end;
      finally
        LFile.Free;
      end;
    finally
      LMemory.Free;
    end;
    {$IFDEF MSWINDOWS}
    LWideTemporary := UnicodeString(LTemporary);
    LWidePath := UnicodeString(APath);
    LReplaced := MoveFileExW(PWideChar(LWideTemporary), PWideChar(LWidePath),
      MOVEFILE_REPLACE_EXISTING or MOVEFILE_WRITE_THROUGH);
    {$ELSE}
    LReplaced := fpRename(PChar(LTemporary), PChar(APath)) = 0;
    {$ENDIF}
    if not LReplaced then
    begin
      raise EInOutError.Create('Cannot publish ' + APath);
    end;
  finally
    if FileExists(LTemporary) then
    begin
      SysUtils.DeleteFile(LTemporary);
    end;
  end;
end;

function ParseInt64(const AValue, ALabel: String): Int64;
begin
  if not TryStrToInt64(AValue, Result) then
  begin
    raise EConvertError.Create('Invalid ' + ALabel);
  end;
end;

function ParseInteger(const AValue, ALabel: String): Integer;
var
  LValue: Int64;
begin
  LValue := ParseInt64(AValue, ALabel);
  if (LValue < Low(Integer)) or (LValue > High(Integer)) then
  begin
    raise EConvertError.Create(ALabel + ' is outside the Integer range');
  end;
  Result := Integer(LValue);
end;

function ValidIdentifier(const AValue, ALabel: String;
  out AError: String): Boolean;
begin
  try
    RequireArgoIdentifier(AValue, ALabel);
    AError := '';
    Result := True;
  except
    on LException: Exception do
    begin
      AError := LException.Message;
      Result := False;
    end;
  end;
end;

function TRevisionBuilder.BuildModel(const ASources: TRevisionSources;
  const AMode: TStageMode; const AControl: IRevisionBuildControl;
  out AModel: TMuseModel; out AStats: TRevisionBuildStats;
  out AError: String): Boolean;
begin
  AModel := Default(TMuseModel);
  Result := Build(ASources, AMode, AControl, AModel.Islands, AStats, AError);
end;

function TRevisionArtifacts.WriteModel(const ARoot, AModelId,
  ARevisionId: String; const AModel: TMuseModel;
  out AError: String): Boolean;
begin
  if Length(AModel.Clouds) > 0 then
  begin
    AError := 'Revision artifact store does not support cloud models';
    Exit(False);
  end;
  Result := WriteModel(ARoot, AModelId, ARevisionId, AModel.Islands, AError);
end;

constructor TRevisionManager.Create(const AServiceRoot, AModelId: String;
  const ABuilder: TRevisionBuilder; const AArtifacts: TRevisionArtifacts;
  const ASourceStore: IRevisionSourceStore);
begin
  inherited Create;
  RequireArgoIdentifier(AModelId, 'Model ID');
  if ABuilder = nil then
  begin
    raise EArgumentNilException.Create('Revision builder is required');
  end;
  if AArtifacts = nil then
  begin
    raise EArgumentNilException.Create('Revision artifact store is required');
  end;
  FServiceRoot := ExcludeTrailingPathDelimiter(ExpandFileName(AServiceRoot));
  FModelId := AModelId;
  FRoot := IncludeTrailingPathDelimiter(FServiceRoot) + 'models' +
    PathDelim + FModelId;
  FBuilder := ABuilder;
  FArtifacts := AArtifacts;
  EnsureRoots;
  FSourceStore := ASourceStore;
  if FSourceStore = nil then
  begin
    FSourceStore := TFileRevisionSourceStore.Create(
      IncludeTrailingPathDelimiter(LifecycleRoot) + 'sources');
  end;
end;

function TRevisionManager.LifecycleRoot: String;
begin
  Result := NativePath(IncludeTrailingPathDelimiter(FRoot) + 'lifecycle');
end;

function TRevisionManager.StagePath(const ARevisionId: String): String;
begin
  Result := IncludeTrailingPathDelimiter(LifecycleRoot) + ARevisionId + '.stage';
end;

function TRevisionManager.DefaultPath: String;
begin
  Result := IncludeTrailingPathDelimiter(LifecycleRoot) + 'default';
end;

function TRevisionManager.ReferencesPath: String;
begin
  Result := IncludeTrailingPathDelimiter(LifecycleRoot) + 'references';
end;

function TRevisionManager.AuditPath: String;
begin
  Result := IncludeTrailingPathDelimiter(LifecycleRoot) + 'audit';
end;

function TRevisionManager.LeasePath: String;
begin
  Result := IncludeTrailingPathDelimiter(LifecycleRoot) + 'writer.lease';
end;

procedure TRevisionManager.EnsureRoots;
begin
  if not ForceDirectories(LifecycleRoot) then
  begin
    raise EInOutError.Create('Cannot create model lifecycle directory');
  end;
end;

function TRevisionManager.AcquireWriter(out ALease: TObject;
  out AError: String): Boolean;
var
  LLease: TLifecycleLease;
begin
  Result := TryAcquireLifecycleLease(LeasePath, LLease, AError);
  ALease := LLease;
end;

function TRevisionManager.LoadStageDocument(const ARevisionId: String;
  out AInfo: TRevisionInfo; out ASources, AAdditions: TRevisionSources;
  out AHasAdditions: Boolean; out AError: String): Boolean;
var
  LLines: TStringList;
  LIndex: Integer;
  LParts: TStringList;
  LSource: Integer;
  LAddition: Integer;
  LAdditionCount: Integer;
begin
  AInfo := Default(TRevisionInfo);
  ASources := nil;
  AAdditions := nil;
  AHasAdditions := False;
  AError := '';
  try
    RequireArgoIdentifier(ARevisionId, 'Revision ID');
    if not FileExists(StagePath(ARevisionId)) then
    begin
      AError := 'Revision stage metadata is missing';
      Exit(False);
    end;
    LLines := TStringList.Create;
    LParts := TStringList.Create;
    try
      LLines.LoadFromFile(StagePath(ARevisionId), TEncoding.UTF8);
      if ParseInteger(LLines.Values['format'], 'stage format') <>
          RevisionStageFormatVersion then
      begin
        AError := 'Unsupported revision stage format';
        Exit(False);
      end;
      if LLines.Values['model'] <> FModelId then
      begin
        AError := 'Stage metadata belongs to another model';
        Exit(False);
      end;
      if LLines.Values['revision'] <> ARevisionId then
      begin
        AError := 'Stage metadata revision does not match its file';
        Exit(False);
      end;
      AInfo.RevisionId := ARevisionId;
      AInfo.BaseRevisionId := LLines.Values['base'];
      LIndex := ParseInteger(LLines.Values['mode'], 'stage mode');
      if (LIndex < Ord(Low(TStageMode))) or
          (LIndex > Ord(High(TStageMode))) then
      begin
        AError := 'Invalid stage mode';
        Exit(False);
      end;
      AInfo.Mode := TStageMode(LIndex);
      AInfo.BuilderFingerprint := LLines.Values['builder'];
      AInfo.Stats.SourceCount := ParseInteger(LLines.Values['source_count'], 'source count');
      AInfo.Stats.LearnedSourceCount :=
        ParseInteger(LLines.Values['learned_sources'], 'learned source count');
      AInfo.Stats.ReusedSourceCount :=
        ParseInteger(LLines.Values['reused_sources'], 'reused source count');
      AInfo.Stats.ObservationCount :=
        ParseInt64(LLines.Values['observations'], 'observation count');
      AInfo.Stats.IslandCount := ParseInteger(LLines.Values['islands'], 'island count');
      AInfo.Stats.LinkCount := ParseInteger(LLines.Values['links'], 'link count');
      AInfo.Stats.PrunedEvidence :=
        ParseInt64(LLines.Values['pruned_evidence'], 'pruned evidence');
      AInfo.Stats.PrunedLinks := ParseInt64(LLines.Values['pruned_links'], 'pruned links');
      AInfo.Stats.DroppedProvenance :=
        ParseInt64(LLines.Values['dropped_provenance'], 'dropped provenance');
      if LLines.IndexOfName('adaptive') >= 0 then
      begin
        LIndex := ParseInteger(LLines.Values['adaptive'], 'adaptive flag');
        if (LIndex <> 0) and (LIndex <> 1) then
        begin
          AError := 'Invalid adaptive flag';
          Exit(False);
        end;
        AInfo.Stats.Adaptive := LIndex = 1;
      end;
      if LLines.IndexOfName('workers_used') >= 0 then
      begin
        AInfo.Stats.WorkersUsed :=
          ParseInteger(LLines.Values['workers_used'], 'workers used');
        if AInfo.Stats.WorkersUsed < 0 then
        begin
          AError := 'Invalid workers used count';
          Exit(False);
        end;
      end;
      if LLines.IndexOfName('internal_stops') >= 0 then
      begin
        AInfo.Stats.InternalStops :=
          ParseInt64(LLines.Values['internal_stops'], 'internal stops');
        if AInfo.Stats.InternalStops < 0 then
        begin
          AError := 'Invalid internal stop count';
          Exit(False);
        end;
      end;
      if LLines.IndexOfName('evidence_bytes') >= 0 then
      begin
        AInfo.Stats.EvidenceBytes :=
          ParseInt64(LLines.Values['evidence_bytes'], 'evidence bytes');
        if AInfo.Stats.EvidenceBytes < 0 then
        begin
          AError := 'Invalid evidence byte count';
          Exit(False);
        end;
      end;
      if LLines.IndexOfName('cloud_count') >= 0 then
      begin
        AInfo.Stats.CloudCount :=
          ParseInteger(LLines.Values['cloud_count'], 'cloud count');
        if AInfo.Stats.CloudCount < 0 then
        begin
          AError := 'Invalid cloud count';
          Exit(False);
        end;
      end;
      if LLines.IndexOfName('cloud_link_count') >= 0 then
      begin
        AInfo.Stats.CloudLinkCount :=
          ParseInteger(LLines.Values['cloud_link_count'], 'cloud link count');
        if AInfo.Stats.CloudLinkCount < 0 then
        begin
          AError := 'Invalid cloud link count';
          Exit(False);
        end;
      end;
      if LLines.IndexOfName('pruned_clouds') >= 0 then
      begin
        AInfo.Stats.PrunedClouds :=
          ParseInt64(LLines.Values['pruned_clouds'], 'pruned clouds');
        if AInfo.Stats.PrunedClouds < 0 then
        begin
          AError := 'Invalid pruned cloud count';
          Exit(False);
        end;
      end;
      if LLines.IndexOfName('pruned_cloud_links') >= 0 then
      begin
        AInfo.Stats.PrunedCloudLinks :=
          ParseInt64(LLines.Values['pruned_cloud_links'], 'pruned cloud links');
        if AInfo.Stats.PrunedCloudLinks < 0 then
        begin
          AError := 'Invalid pruned cloud link count';
          Exit(False);
        end;
      end;
      if LLines.IndexOfName('cloud_selected_bytes') >= 0 then
      begin
        AInfo.Stats.SelectedBytes := ParseInt64(
          LLines.Values['cloud_selected_bytes'], 'cloud selected bytes');
        if AInfo.Stats.SelectedBytes < 0 then
        begin
          AError := 'Invalid cloud selected byte count';
          Exit(False);
        end;
      end;
      if LLines.IndexOfName('cloud_processed_bytes') >= 0 then
      begin
        AInfo.Stats.ProcessedBytes := ParseInt64(
          LLines.Values['cloud_processed_bytes'], 'cloud processed bytes');
        if AInfo.Stats.ProcessedBytes < 0 then
        begin
          AError := 'Invalid cloud processed byte count';
          Exit(False);
        end;
      end;
      if LLines.IndexOfName('cloud_omitted_bytes') >= 0 then
      begin
        AInfo.Stats.OmittedBytes := ParseInt64(
          LLines.Values['cloud_omitted_bytes'], 'cloud omitted bytes');
        if AInfo.Stats.OmittedBytes < 0 then
        begin
          AError := 'Invalid cloud omitted byte count';
          Exit(False);
        end;
      end;
      if LLines.IndexOfName('cloud_sampled_bytes') >= 0 then
      begin
        AInfo.Stats.SampledBytes := ParseInt64(
          LLines.Values['cloud_sampled_bytes'], 'cloud sampled bytes');
        if AInfo.Stats.SampledBytes < 0 then
        begin
          AError := 'Invalid cloud sampled byte count';
          Exit(False);
        end;
      end;
      if LLines.IndexOfName('cloud_truncated_stages') >= 0 then
      begin
        AInfo.Stats.TruncatedStages := ParseInteger(
          LLines.Values['cloud_truncated_stages'], 'cloud truncated stages');
        if AInfo.Stats.TruncatedStages < 0 then
        begin
          AError := 'Invalid cloud truncated stage count';
          Exit(False);
        end;
      end;
      LAdditionCount := 0;
      AHasAdditions := LLines.IndexOfName('addition_count') >= 0;
      if AHasAdditions then
      begin
        LAdditionCount := ParseInteger(LLines.Values['addition_count'], 'addition count');
        if LAdditionCount < 0 then
        begin
          AError := 'Invalid addition count';
          Exit(False);
        end;
      end;
      LSource := 0;
      LAddition := 0;
      LParts.StrictDelimiter := True;
      LParts.Delimiter := '|';
      for LIndex := 0 to LLines.Count - 1 do
      begin
        if Pos('source=', LLines[LIndex]) = 1 then
        begin
          LParts.DelimitedText := Copy(LLines[LIndex], 8, MaxInt);
          if LParts.Count <> 2 then
          begin
            AError := 'Invalid source row in stage metadata';
            Exit(False);
          end;
          SetLength(ASources, LSource + 1);
          ASources[LSource].ContributionId := LParts[0];
          ASources[LSource].ContentId := LParts[1];
          RequireArgoIdentifier(ASources[LSource].ContributionId, 'Contribution ID');
          RequireArgoIdentifier(ASources[LSource].ContentId, 'Content ID');
          Inc(LSource);
        end
        else if Pos('addition=', LLines[LIndex]) = 1 then
        begin
          if not AHasAdditions then
          begin
            AError := 'Stage additions require an addition count';
            Exit(False);
          end;
          LParts.DelimitedText := Copy(LLines[LIndex], 10, MaxInt);
          if LParts.Count <> 2 then
          begin
            AError := 'Invalid addition row in stage metadata';
            Exit(False);
          end;
          SetLength(AAdditions, LAddition + 1);
          AAdditions[LAddition].ContributionId := LParts[0];
          AAdditions[LAddition].ContentId := LParts[1];
          RequireArgoIdentifier(AAdditions[LAddition].ContributionId, 'Contribution ID');
          RequireArgoIdentifier(AAdditions[LAddition].ContentId, 'Content ID');
          Inc(LAddition);
        end;
      end;
      if Length(ASources) <> AInfo.Stats.SourceCount then
      begin
        AError := 'Stage source count does not match its metadata';
        Exit(False);
      end;
      if AHasAdditions and (Length(AAdditions) <> LAdditionCount) then
      begin
        AError := 'Stage addition count does not match its metadata';
        Exit(False);
      end;
      Result := True;
    finally
      LParts.Free;
      LLines.Free;
    end;
  except
    on LException: Exception do
    begin
      AInfo := Default(TRevisionInfo);
      ASources := nil;
      AAdditions := nil;
      AHasAdditions := False;
      AError := LException.Message;
      Result := False;
    end;
  end;
end;

function TRevisionManager.LoadStageMetadata(const ARevisionId: String;
  out AInfo: TRevisionInfo; out ASources: TRevisionSources;
  out AError: String): Boolean;
var
  LAdditions: TRevisionSources;
  LHasAdditions: Boolean;
begin
  Result := LoadStageDocument(ARevisionId, AInfo, ASources, LAdditions,
    LHasAdditions, AError);
end;

function TRevisionManager.LoadStageSources(const ARevisionId: String;
  out AInfo: TRevisionInfo; out ASources: TRevisionSources;
  out AError: String): Boolean;
var
  LIndex: Integer;
begin
  Result := LoadStageMetadata(ARevisionId, AInfo, ASources, AError);
  if not Result then
  begin
    Exit;
  end;
  for LIndex := 0 to High(ASources) do
  begin
    if not FSourceStore.Read(ASources[LIndex].ContentId,
        ASources[LIndex].Bytes, AError) then
    begin
      AInfo := Default(TRevisionInfo);
      ASources := nil;
      Exit(False);
    end;
  end;
end;

function TRevisionManager.SaveStage(const ARequest: TStageRequest;
  const ASources, AAdditions: TRevisionSources;
  const AStats: TRevisionBuildStats; out AError: String): Boolean;
var
  LLines: TStringList;
  LSource: TRevisionSource;
begin
  AError := '';
  LLines := TStringList.Create;
  try
    LLines.Values['format'] := IntToStr(RevisionStageFormatVersion);
    LLines.Values['model'] := FModelId;
    LLines.Values['revision'] := ARequest.RevisionId;
    LLines.Values['base'] := ARequest.BaseRevisionId;
    LLines.Values['mode'] := IntToStr(Ord(ARequest.Mode));
    LLines.Values['builder'] := FBuilder.Fingerprint;
    LLines.Values['source_count'] := IntToStr(AStats.SourceCount);
    LLines.Values['learned_sources'] := IntToStr(AStats.LearnedSourceCount);
    LLines.Values['reused_sources'] := IntToStr(AStats.ReusedSourceCount);
    LLines.Values['observations'] := IntToStr(AStats.ObservationCount);
    LLines.Values['islands'] := IntToStr(AStats.IslandCount);
    LLines.Values['links'] := IntToStr(AStats.LinkCount);
    LLines.Values['pruned_evidence'] := IntToStr(AStats.PrunedEvidence);
    LLines.Values['pruned_links'] := IntToStr(AStats.PrunedLinks);
    LLines.Values['dropped_provenance'] := IntToStr(AStats.DroppedProvenance);
    LLines.Values['adaptive'] := IntToStr(Ord(AStats.Adaptive));
    LLines.Values['workers_used'] := IntToStr(AStats.WorkersUsed);
    LLines.Values['internal_stops'] := IntToStr(AStats.InternalStops);
    LLines.Values['evidence_bytes'] := IntToStr(AStats.EvidenceBytes);
    LLines.Values['cloud_count'] := IntToStr(AStats.CloudCount);
    LLines.Values['cloud_link_count'] := IntToStr(AStats.CloudLinkCount);
    LLines.Values['pruned_clouds'] := IntToStr(AStats.PrunedClouds);
    LLines.Values['pruned_cloud_links'] := IntToStr(AStats.PrunedCloudLinks);
    LLines.Values['cloud_selected_bytes'] := IntToStr(AStats.SelectedBytes);
    LLines.Values['cloud_processed_bytes'] := IntToStr(AStats.ProcessedBytes);
    LLines.Values['cloud_omitted_bytes'] := IntToStr(AStats.OmittedBytes);
    LLines.Values['cloud_sampled_bytes'] := IntToStr(AStats.SampledBytes);
    LLines.Values['cloud_truncated_stages'] := IntToStr(AStats.TruncatedStages);
    LLines.Values['addition_count'] := IntToStr(Length(AAdditions));
    for LSource in AAdditions do
    begin
      LLines.Add('addition=' + LSource.ContributionId + '|' + LSource.ContentId);
    end;
    for LSource in ASources do
    begin
      LLines.Add('source=' + LSource.ContributionId + '|' + LSource.ContentId);
    end;
    ReplaceTextFile(StagePath(ARequest.RevisionId), LLines);
    Result := True;
  except
    on LException: Exception do
    begin
      AError := LException.Message;
      Result := False;
    end;
  end;
  LLines.Free;
end;

function TRevisionManager.MergeSources(const ABase, AAdditions: TRevisionSources;
  out AMerged: TRevisionSources; out AAdded, ARetried: Integer;
  out AError: String): Boolean;
var
  LAddition: TRevisionSource;
  LFound: Integer;
  LIndex: Integer;
begin
  AMerged := nil;
  AAdded := 0;
  ARetried := 0;
  AError := '';
  SetLength(AMerged, Length(ABase));
  for LIndex := 0 to High(ABase) do
  begin
    AMerged[LIndex] := CopySource(ABase[LIndex]);
  end;
  for LAddition in AAdditions do
  begin
    RequireArgoIdentifier(LAddition.ContributionId, 'Contribution ID');
    LFound := -1;
    for LIndex := 0 to High(AMerged) do
    begin
      if AMerged[LIndex].ContributionId = LAddition.ContributionId then
      begin
        LFound := LIndex;
        Break;
      end;
    end;
    if LFound >= 0 then
    begin
      if (AMerged[LFound].ContentId <> LAddition.ContentId) or
          not SameBytes(AMerged[LFound].Bytes, LAddition.Bytes) then
      begin
        AError := 'Contribution retry changed its content';
        Exit(False);
      end;
      Inc(ARetried);
      Continue;
    end;
    SetLength(AMerged, Length(AMerged) + 1);
    AMerged[High(AMerged)] := CopySource(LAddition);
    Inc(AAdded);
  end;
  Result := True;
end;

function TRevisionManager.NormalizeSources(var ASources: TRevisionSources;
  out AError: String): Boolean;
var
  LContentId: String;
  LIndex: Integer;
begin
  AError := '';
  try
    for LIndex := 0 to High(ASources) do
    begin
      RequireArgoIdentifier(ASources[LIndex].ContributionId, 'Contribution ID');
      LContentId := FSourceStore.Identity(ASources[LIndex].Bytes);
      if (ASources[LIndex].ContentId <> '') and
          (ASources[LIndex].ContentId <> LContentId) then
      begin
        AError := 'Content ID does not match the source SHA-256 digest';
        Exit(False);
      end;
      ASources[LIndex].ContentId := LContentId;
    end;
    Result := True;
  except
    on LException: Exception do
    begin
      AError := LException.Message;
      Result := False;
    end;
  end;
end;

function TRevisionManager.TryReadDefault(out ARevisionId: String;
  out AError: String): Boolean;
var
  LPath: String;
  LLines: TStringList;
begin
  ARevisionId := '';
  AError := '';
  LPath := DefaultPath;
  if DirectoryExists(LPath) then
  begin
    AError := 'Published default path is a directory';
    Exit(False);
  end;
  if not FileExists(LPath) then
  begin
    Exit(True);
  end;
  LLines := TStringList.Create;
  try
    try
      LLines.LoadFromFile(LPath, TEncoding.UTF8);
      if LLines.Count <> 1 then
      begin
        AError := 'Published default file must contain exactly one revision ID';
        Exit(False);
      end;
      if not ValidIdentifier(LLines[0], 'Published revision ID', AError) then
      begin
        Exit(False);
      end;
      ARevisionId := LLines[0];
      Result := True;
    except
      on LException: Exception do
      begin
        ARevisionId := '';
        AError := LException.Message;
        Result := False;
      end;
    end;
  finally
    LLines.Free;
  end;
end;

procedure TRevisionManager.WriteDefault(const ARevisionId: String);
var
  LLines: TStringList;
begin
  LLines := TStringList.Create;
  try
    LLines.Add(ARevisionId);
    ReplaceTextFile(DefaultPath, LLines);
  finally
    LLines.Free;
  end;
end;

function TRevisionManager.LoadRetentions(out AItems: TRetentionInfos;
  out AError: String): Boolean;
var
  LLines: TStringList;
  LParts: TStringList;
  LIndex: Integer;
  LKind: Integer;
begin
  AItems := nil;
  AError := '';
  if not FileExists(ReferencesPath) then
  begin
    Exit(True);
  end;
  LLines := TStringList.Create;
  LParts := TStringList.Create;
  try
    LLines.LoadFromFile(ReferencesPath, TEncoding.UTF8);
    LParts.StrictDelimiter := True;
    LParts.Delimiter := '|';
    SetLength(AItems, LLines.Count);
    for LIndex := 0 to LLines.Count - 1 do
    begin
      LParts.DelimitedText := LLines[LIndex];
      if LParts.Count <> 3 then
      begin
        AError := 'Invalid retention row';
        AItems := nil;
        LParts.Free;
        LLines.Free;
        Exit(False);
      end;
      AItems[LIndex].RevisionId := LParts[0];
      LKind := ParseInteger(LParts[1], 'retention kind');
      if (LKind < Ord(Low(TRetentionKind))) or
          (LKind > Ord(High(TRetentionKind))) then
      begin
        raise EConvertError.Create('Invalid retention kind');
      end;
      AItems[LIndex].Kind := TRetentionKind(LKind);
      AItems[LIndex].OwnerId := LParts[2];
      RequireArgoIdentifier(AItems[LIndex].RevisionId, 'Revision ID');
      RequireArgoIdentifier(AItems[LIndex].OwnerId, 'Retention owner ID');
    end;
    Result := True;
  except
    on LException: Exception do
    begin
      AItems := nil;
      AError := LException.Message;
      Result := False;
    end;
  end;
  LParts.Free;
  LLines.Free;
end;

function TRevisionManager.SaveRetentions(const AItems: TRetentionInfos;
  out AError: String): Boolean;
var
  LLines: TStringList;
  LItem: TRetentionInfo;
begin
  AError := '';
  LLines := TStringList.Create;
  try
    for LItem in AItems do
    begin
      LLines.Add(LItem.RevisionId + '|' + IntToStr(Ord(LItem.Kind)) + '|' +
        LItem.OwnerId);
    end;
    ReplaceTextFile(ReferencesPath, LLines);
    Result := True;
  except
    on LException: Exception do
    begin
      AError := LException.Message;
      Result := False;
    end;
  end;
  LLines.Free;
end;

function TRevisionManager.RetainedRevisionIds(out AIds: TStringArray;
  out AError: String): Boolean;
var
  LItems: TRetentionInfos;
  LItem: TRetentionInfo;
  LIndex: Integer;
  LFound: Boolean;
  LDefault: String;
begin
  AIds := nil;
  if not LoadRetentions(LItems, AError) then
  begin
    Exit(False);
  end;
  if not TryReadDefault(LDefault, AError) then
  begin
    Exit(False);
  end;
  if LDefault <> '' then
  begin
    SetLength(AIds, 1);
    AIds[0] := LDefault;
  end;
  for LItem in LItems do
  begin
    LFound := False;
    for LIndex := 0 to High(AIds) do
    begin
      if AIds[LIndex] = LItem.RevisionId then
      begin
        LFound := True;
        Break;
      end;
    end;
    if not LFound then
    begin
      SetLength(AIds, Length(AIds) + 1);
      AIds[High(AIds)] := LItem.RevisionId;
    end;
  end;
  Result := True;
end;

function TRevisionManager.RecoverPartial(const ARevisionId: String;
  out ARecovered: Boolean; out AError: String): Boolean;
var
  LArtifact: Boolean;
  LStage: Boolean;
begin
  ARecovered := False;
  AError := '';
  LArtifact := FArtifacts.RevisionExists(FRoot, ARevisionId);
  LStage := FileExists(StagePath(ARevisionId));
  if LArtifact = LStage then
  begin
    Exit(True);
  end;
  if LArtifact then
  begin
    Result := FArtifacts.RemoveRevision(FRoot, ARevisionId, AError);
  end
  else
  begin
    Result := SysUtils.DeleteFile(StagePath(ARevisionId));
    if not Result then
    begin
      AError := 'Cannot remove partial stage metadata';
    end;
  end;
  if Result then
  begin
    ARecovered := True;
  end;
end;

function TRevisionManager.RecoverAllOrphans(out ARecovered: Integer;
  out AError: String): Boolean;
var
  LArtifactIds: TStringArray;
  LArtifactId: String;
  LRecovered: Boolean;
  LSearch: TSearchRec;
  LRevisionId: String;
begin
  ARecovered := 0;
  if not FArtifacts.ListRevisions(FRoot, LArtifactIds, AError) then
  begin
    Exit(False);
  end;
  for LArtifactId in LArtifactIds do
  begin
    if not FileExists(StagePath(LArtifactId)) then
    begin
      if not RecoverPartial(LArtifactId, LRecovered, AError) then
      begin
        Exit(False);
      end;
      if LRecovered then
      begin
        Inc(ARecovered);
      end;
    end;
  end;
  if SysUtils.FindFirst(IncludeTrailingPathDelimiter(LifecycleRoot) + '*.stage',
      faAnyFile, LSearch) = 0 then
  begin
    try
      repeat
        if (LSearch.Attr and faDirectory) <> 0 then
        begin
          AError := 'Unexpected directory matching stage pattern: ' + LSearch.Name;
          Exit(False);
        end;
        LRevisionId := ChangeFileExt(LSearch.Name, '');
        if not ValidIdentifier(LRevisionId, 'Revision ID', AError) then
        begin
          Exit(False);
        end;
        if not FArtifacts.RevisionExists(FRoot, LRevisionId) then
        begin
          if not RecoverPartial(LRevisionId, LRecovered, AError) then
          begin
            Exit(False);
          end;
          if LRecovered then
          begin
            Inc(ARecovered);
          end;
        end;
      until SysUtils.FindNext(LSearch) <> 0;
    finally
      SysUtils.FindClose(LSearch);
    end;
  end;
  Result := True;
end;

procedure TRevisionManager.AppendAudit(const AActorId, AOperation,
  ASourceRevision, ATargetRevision, AOutcome: String);
var
  LLines: TStringList;
begin
  LLines := TStringList.Create;
  try
    try
      if FileExists(AuditPath) then
      begin
        LLines.LoadFromFile(AuditPath, TEncoding.UTF8);
      end;
      LLines.Add(IntToStr(DateTimeToUnix(Now, False)) + '|' + AActorId + '|' +
        AOperation + '|' + ASourceRevision + '|' + ATargetRevision + '|' +
        AOutcome);
      ReplaceTextFile(AuditPath, LLines);
    except
      on Exception do
      begin
        { Audit is best effort after the durable operation has committed. }
      end;
    end;
  finally
    LLines.Free;
  end;
end;

function TRevisionManager.Stage(const ARequest: TStageRequest;
  const ASources: TRevisionSources; out AReceipt: TStageReceipt): Boolean;
var
  LLease: TObject;
  LBase: TRevisionSources;
  LBaseInfo: TRevisionInfo;
  LAdditions: TRevisionSources;
  LSelection: TRevisionSources;
  LExpected: TRevisionSources;
  LExisting: TRevisionInfo;
  LExistingSources: TRevisionSources;
  LExistingAdditions: TRevisionSources;
  LHasAdditions: Boolean;
  LMatchesSources: Boolean;
  LDefault: String;
  LModel: TMuseModel;
  LError: String;
  LCleanup: String;
  LSource: Integer;
  LStoredId: String;
begin
  AReceipt := Default(TStageReceipt);
  AReceipt.RevisionId := ARequest.RevisionId;
  AReceipt.BaseRevisionId := ARequest.BaseRevisionId;
  Result := False;
  if not AcquireWriter(LLease, LError) then
  begin
    AReceipt.Status := ssLockBusy;
    AReceipt.Message := LError;
    Exit;
  end;
  try
    try
      RequireArgoIdentifier(ARequest.ModelId, 'Model ID');
      RequireArgoIdentifier(ARequest.RevisionId, 'Revision ID');
      RequireArgoIdentifier(ARequest.ActorId, 'Actor ID');
      if ARequest.ModelId <> FModelId then
      begin
        AReceipt.Status := ssConflict;
        AReceipt.Message := 'Stage request belongs to another model';
        Exit;
      end;
      if ARequest.BaseRevisionId <> '' then
      begin
        RequireArgoIdentifier(ARequest.BaseRevisionId, 'Base revision ID');
      end;
      if not TryReadDefault(LDefault, LError) then
      begin
        AReceipt.Status := ssInvalid;
        AReceipt.Message := LError;
        Exit;
      end;
      if ARequest.ExpectedDefaultRevision <> LDefault then
      begin
        AReceipt.Status := ssConflict;
        AReceipt.Message := 'Published default changed before staging';
        Exit;
      end;
      if not RecoverPartial(ARequest.RevisionId,
          AReceipt.RecoveredPartialStage, LError) then
      begin
        AReceipt.Status := ssStoreFailed;
        AReceipt.Message := LError;
        Exit;
      end;
      LAdditions := nil;
      SetLength(LAdditions, Length(ASources));
      for LSource := 0 to High(ASources) do
      begin
        LAdditions[LSource] := CopySource(ASources[LSource]);
      end;
      if not NormalizeSources(LAdditions, LError) then
      begin
        AReceipt.Status := ssConflict;
        AReceipt.Message := LError;
        Exit;
      end;
      if FileExists(StagePath(ARequest.RevisionId)) then
      begin
        if not LoadStageDocument(ARequest.RevisionId, LExisting, LExistingSources,
            LExistingAdditions, LHasAdditions, LError) then
        begin
          AReceipt.Status := ssConflict;
          AReceipt.Message := LError;
          Exit;
        end;
        if (LExisting.BaseRevisionId <> ARequest.BaseRevisionId) or
          (LExisting.Mode <> ARequest.Mode) or
          (LExisting.BuilderFingerprint <> FBuilder.Fingerprint) then
        begin
          AReceipt.Status := ssConflict;
          AReceipt.Message := 'Revision retry changed persisted stage metadata';
          Exit;
        end;
        if LHasAdditions then
        begin
          LMatchesSources := SameSourceIdentities(LExistingAdditions, LAdditions);
        end
        else if (ARequest.Mode = smRebuild) or (ARequest.BaseRevisionId = '') then
        begin
          LMatchesSources := SameSourceIdentities(LExistingSources, LAdditions);
        end
        else if LoadStageMetadata(ARequest.BaseRevisionId, LBaseInfo, LBase,
            LError) then
        begin
          LMatchesSources := MergeSourceIdentities(LBase, LAdditions, LExpected) and
            SameSourceIdentities(LExistingSources, LExpected);
        end
        else
        begin
          LMatchesSources := False;
        end;
        if not LMatchesSources then
        begin
          AReceipt.Status := ssConflict;
          AReceipt.Message := 'Revision retry changed persisted stage metadata';
          Exit;
        end;
        AReceipt.Status := ssAlreadyStaged;
        AReceipt.SelectionCount := Length(LExistingSources);
        AReceipt.Stats := LExisting.Stats;
        AReceipt.Validated := FArtifacts.ValidateRevision(FRoot,
          ARequest.RevisionId, LError);
        if not AReceipt.Validated then
        begin
          AReceipt.Status := ssConflict;
          AReceipt.Message := 'Existing staged revision failed validation: ' + LError;
        end;
        Result := AReceipt.Validated;
        Exit;
      end;
      LBase := nil;
      if ARequest.BaseRevisionId <> '' then
      begin
        if ARequest.Mode = smIncremental then
        begin
          if not LoadStageSources(ARequest.BaseRevisionId, LExisting, LBase,
              LError) then
          begin
            AReceipt.Status := ssInvalid;
            AReceipt.Message := LError;
            Exit;
          end;
        end
        else if not LoadStageMetadata(ARequest.BaseRevisionId, LExisting,
            LExistingSources, LError) then
        begin
          AReceipt.Status := ssInvalid;
          AReceipt.Message := LError;
          Exit;
        end;
      end;
      if not MergeSources(LBase, LAdditions, LSelection, AReceipt.AddedCount,
          AReceipt.RetryCount, LError) then
      begin
        AReceipt.Status := ssConflict;
        AReceipt.Message := LError;
        Exit;
      end;
      AReceipt.SelectionCount := Length(LSelection);
      if ARequest.CancelBeforeBuild or
          ((ARequest.Control <> nil) and ARequest.Control.Cancelled) then
      begin
        AReceipt.Status := ssCancelled;
        AReceipt.Message := 'Staging cancelled before learning';
        Exit;
      end;
      if not FBuilder.BuildModel(LSelection, ARequest.Mode, ARequest.Control,
          LModel, AReceipt.Stats, LError) then
      begin
        if (ARequest.Control <> nil) and ARequest.Control.Cancelled then
        begin
          AReceipt.Status := ssCancelled;
        end
        else
        begin
          AReceipt.Status := ssBuildFailed;
        end;
        AReceipt.Message := LError;
        Exit;
      end;
      if ARequest.CancelBeforeWrite or
          ((ARequest.Control <> nil) and ARequest.Control.Cancelled) then
      begin
        AReceipt.Status := ssCancelled;
        AReceipt.Message := 'Staging cancelled before artifact publication';
        Exit;
      end;
      for LSource := 0 to High(LSelection) do
      begin
        if not FSourceStore.Put(LSelection[LSource].Bytes, LStoredId, LError) or
            (LStoredId <> LSelection[LSource].ContentId) then
        begin
          AReceipt.Status := ssStoreFailed;
          AReceipt.Message := LError;
          Exit;
        end;
      end;
      if not FArtifacts.WriteModel(FRoot, FModelId, ARequest.RevisionId,
          LModel, LError) then
      begin
        AReceipt.Status := ssStoreFailed;
        AReceipt.Message := LError;
        Exit;
      end;
      if not FArtifacts.ValidateRevision(FRoot, ARequest.RevisionId, LError) then
      begin
        FArtifacts.RemoveRevision(FRoot, ARequest.RevisionId, LCleanup);
        AReceipt.Status := ssStoreFailed;
        AReceipt.Message := 'Stored revision validation failed: ' + LError;
        Exit;
      end;
      if not SaveStage(ARequest, LSelection, LAdditions, AReceipt.Stats, LError) then
      begin
        FArtifacts.RemoveRevision(FRoot, ARequest.RevisionId, LCleanup);
        AReceipt.Status := ssStoreFailed;
        AReceipt.Message := LError;
        Exit;
      end;
      AReceipt.Validated := True;
      AReceipt.Status := ssStaged;
      AppendAudit(ARequest.ActorId, 'stage', ARequest.BaseRevisionId,
        ARequest.RevisionId, 'staged');
      Result := True;
    except
      on LException: Exception do
      begin
        AReceipt.Status := ssInvalid;
        AReceipt.Message := LException.Message;
      end;
    end;
  finally
    LLease.Free;
  end;
end;

function TRevisionManager.SwitchDefault(const ARevisionId, AExpectedDefault,
  AOperation, AOutcome: String; out AReceipt: TPublicationReceipt;
  const AActorId: String): Boolean;
var
  LLease: TObject;
  LError: String;
  LCurrent: String;
  LInfo: TRevisionInfo;
  LSources: TRevisionSources;
begin
  AReceipt := Default(TPublicationReceipt);
  AReceipt.PublishedRevision := ARevisionId;
  if TryReadDefault(LCurrent, LError) then
  begin
    AReceipt.PreviousRevision := LCurrent;
  end;
  Result := False;
  if not AcquireWriter(LLease, LError) then
  begin
    AReceipt.Status := psLockBusy;
    AReceipt.Message := LError;
    Exit;
  end;
  try
    try
      RequireArgoIdentifier(ARevisionId, 'Revision ID');
      RequireArgoIdentifier(AActorId, 'Actor ID');
      if not TryReadDefault(LCurrent, LError) then
      begin
        AReceipt.Status := psInvalidPublication;
        AReceipt.Message := LError;
        Exit;
      end;
      AReceipt.PreviousRevision := LCurrent;
      if LCurrent <> AExpectedDefault then
      begin
        AReceipt.Status := psStaleDefault;
        AReceipt.Message := 'Published default does not match the expected revision';
        Exit;
      end;
      if not LoadStageMetadata(ARevisionId, LInfo, LSources, LError) or
          not FArtifacts.RevisionExists(FRoot, ARevisionId) then
      begin
        AReceipt.Status := psMissingRevision;
        AReceipt.Message := 'Staged revision is missing: ' + LError;
        Exit;
      end;
      if not FArtifacts.ValidateRevision(FRoot, ARevisionId, LError) then
      begin
        AReceipt.Status := psInvalidPublication;
        AReceipt.Message := 'Candidate validation failed: ' + LError;
        Exit;
      end;
      if LCurrent = ARevisionId then
      begin
        AReceipt.Status := psAlreadyPublished;
        Result := True;
        Exit;
      end;
      WriteDefault(ARevisionId);
      AReceipt.Status := psPublished;
      AppendAudit(AActorId, AOperation, LCurrent, ARevisionId, AOutcome);
      Result := True;
    except
      on LException: Exception do
      begin
        AReceipt.Status := psInvalidPublication;
        AReceipt.Message := LException.Message;
      end;
    end;
  finally
    LLease.Free;
  end;
end;

function TRevisionManager.Publish(const ARevisionId, AExpectedDefault: String;
  out AReceipt: TPublicationReceipt; const AActorId: String): Boolean;
begin
  Result := SwitchDefault(ARevisionId, AExpectedDefault, 'publish', 'published',
    AReceipt, AActorId);
end;

function TRevisionManager.Rollback(const ARevisionId, AExpectedDefault: String;
  out AReceipt: TPublicationReceipt; const AActorId: String): Boolean;
begin
  Result := SwitchDefault(ARevisionId, AExpectedDefault, 'rollback',
    'rolled-back', AReceipt, AActorId);
end;

function TRevisionManager.DefaultRevision: String;
var
  LError: String;
begin
  if not TryReadDefault(Result, LError) then
  begin
    Result := '';
  end;
end;

function TRevisionManager.Retain(const ARevisionId: String;
  const AKind: TRetentionKind; const AOwnerId: String; out AError: String): Boolean;
var
  LLease: TObject;
  LItems: TRetentionInfos;
  LItem: TRetentionInfo;
  LIndex: Integer;
begin
  Result := False;
  if not ValidIdentifier(ARevisionId, 'Revision ID', AError) or
      not ValidIdentifier(AOwnerId, 'Retention owner ID', AError) then
  begin
    Exit;
  end;
  if not AcquireWriter(LLease, AError) then
  begin
    Exit;
  end;
  try
    if not FArtifacts.RevisionExists(FRoot, ARevisionId) or
        not FileExists(StagePath(ARevisionId)) then
    begin
      AError := 'Cannot retain a missing revision';
      Exit;
    end;
    if not LoadRetentions(LItems, AError) then
    begin
      Exit;
    end;
    for LIndex := 0 to High(LItems) do
    begin
      if (LItems[LIndex].RevisionId = ARevisionId) and
          (LItems[LIndex].Kind = AKind) and
          (LItems[LIndex].OwnerId = AOwnerId) then
      begin
        Exit(True);
      end;
    end;
    LItem.RevisionId := ARevisionId;
    LItem.Kind := AKind;
    LItem.OwnerId := AOwnerId;
    SetLength(LItems, Length(LItems) + 1);
    LItems[High(LItems)] := LItem;
    Result := SaveRetentions(LItems, AError);
    if Result then
    begin
      AppendAudit(AOwnerId, 'retain', ARevisionId, ARevisionId, 'retained');
    end;
  finally
    LLease.Free;
  end;
end;

function TRevisionManager.Release(const ARevisionId: String;
  const AKind: TRetentionKind; const AOwnerId: String; out AError: String): Boolean;
var
  LLease: TObject;
  LItems: TRetentionInfos;
  LIndex: Integer;
  LMove: Integer;
begin
  Result := False;
  if not ValidIdentifier(ARevisionId, 'Revision ID', AError) or
      not ValidIdentifier(AOwnerId, 'Retention owner ID', AError) then
  begin
    Exit;
  end;
  if not AcquireWriter(LLease, AError) then
  begin
    Exit;
  end;
  try
    if not LoadRetentions(LItems, AError) then
    begin
      Exit;
    end;
    for LIndex := 0 to High(LItems) do
    begin
      if (LItems[LIndex].RevisionId = ARevisionId) and
          (LItems[LIndex].Kind = AKind) and
          (LItems[LIndex].OwnerId = AOwnerId) then
      begin
        for LMove := LIndex to High(LItems) - 1 do
        begin
          LItems[LMove] := LItems[LMove + 1];
        end;
        LItems[High(LItems)] := Default(TRetentionInfo);
        SetLength(LItems, Length(LItems) - 1);
        Result := SaveRetentions(LItems, AError);
        if Result then
        begin
          AppendAudit(AOwnerId, 'release', ARevisionId, ARevisionId, 'released');
        end;
        Exit;
      end;
    end;
    AError := 'Retention reference is missing';
  finally
    LLease.Free;
  end;
end;

function TRevisionManager.IsRetained(const ARevisionId: String): Boolean;
var
  LDefault: String;
  LItems: TRetentionInfos;
  LItem: TRetentionInfo;
  LError: String;
begin
  if not TryReadDefault(LDefault, LError) then
  begin
    Exit(True);
  end;
  if LDefault = ARevisionId then
  begin
    Exit(True);
  end;
  if not LoadRetentions(LItems, LError) then
  begin
    Exit(True);
  end;
  for LItem in LItems do
  begin
    if LItem.RevisionId = ARevisionId then
    begin
      Exit(True);
    end;
  end;
  Result := False;
end;

function TRevisionManager.ListRevisions(out AItems: TRevisionInfos;
  out AError: String): Boolean;
var
  LSearch: TSearchRec;
  LInfo: TRevisionInfo;
  LSwap: TRevisionInfo;
  LSources: TRevisionSources;
  LRetentions: TRetentionInfos;
  LRetention: TRetentionInfo;
  LIndex: Integer;
  LSort: Integer;
  LDefault: String;
begin
  AItems := nil;
  AError := '';
  if not TryReadDefault(LDefault, AError) then
  begin
    Exit(False);
  end;
  if not LoadRetentions(LRetentions, AError) then
  begin
    Exit(False);
  end;
  try
    if SysUtils.FindFirst(IncludeTrailingPathDelimiter(LifecycleRoot) + '*.stage',
        faAnyFile, LSearch) = 0 then
    begin
      try
        repeat
          if (LSearch.Attr and faDirectory) <> 0 then
          begin
            AItems := nil;
            AError := 'Unexpected directory matching stage pattern: ' + LSearch.Name;
            Exit(False);
          end;
          if not LoadStageMetadata(ChangeFileExt(LSearch.Name, ''), LInfo,
              LSources, AError) then
          begin
            AItems := nil;
            Exit(False);
          end;
          LInfo.IsDefault := LInfo.RevisionId = LDefault;
          LInfo.Retained := LInfo.IsDefault;
          if not LInfo.Retained then
          begin
            for LRetention in LRetentions do
            begin
              if LRetention.RevisionId = LInfo.RevisionId then
              begin
                LInfo.Retained := True;
                Break;
              end;
            end;
          end;
          LIndex := Length(AItems);
          SetLength(AItems, LIndex + 1);
          AItems[LIndex] := LInfo;
        until SysUtils.FindNext(LSearch) <> 0;
      finally
        SysUtils.FindClose(LSearch);
      end;
    end;
    for LIndex := 0 to High(AItems) - 1 do
    begin
      for LSort := LIndex + 1 to High(AItems) do
      begin
        if AItems[LSort].RevisionId < AItems[LIndex].RevisionId then
        begin
          LSwap := AItems[LIndex];
          AItems[LIndex] := AItems[LSort];
          AItems[LSort] := LSwap;
        end;
      end;
    end;
    Result := True;
  except
    on LException: Exception do
    begin
      AItems := nil;
      AError := LException.Message;
      Result := False;
    end;
  end;
end;

function TRevisionManager.ListRetentions(out AItems: TRetentionInfos;
  out AError: String): Boolean;
begin
  Result := LoadRetentions(AItems, AError);
end;

function TRevisionManager.ListAudit(out AItems: TAuditEntries;
  out AError: String): Boolean;
var
  LLines: TStringList;
  LParts: TStringList;
  LIndex: Integer;
begin
  AItems := nil;
  AError := '';
  if not FileExists(AuditPath) then
  begin
    Exit(True);
  end;
  LLines := TStringList.Create;
  LParts := TStringList.Create;
  try
    try
      LLines.LoadFromFile(AuditPath, TEncoding.UTF8);
      LParts.StrictDelimiter := True;
      LParts.Delimiter := '|';
      SetLength(AItems, LLines.Count);
      for LIndex := 0 to LLines.Count - 1 do
      begin
        LParts.DelimitedText := LLines[LIndex];
        if LParts.Count <> 6 then
        begin
          AItems := nil;
          AError := 'Invalid lifecycle audit row';
          Exit(False);
        end;
        AItems[LIndex].UnixTime := ParseInt64(LParts[0], 'audit timestamp');
        if (LParts[1] = '') or (LParts[2] = '') or (LParts[5] = '') then
        begin
          AItems := nil;
          AError := 'Invalid lifecycle audit field';
          Exit(False);
        end;
        if (LParts[3] <> '') and
          not ValidIdentifier(LParts[3], 'Audit source revision', AError) then
        begin
          AItems := nil;
          Exit(False);
        end;
        if (LParts[4] <> '') and
          not ValidIdentifier(LParts[4], 'Audit target revision', AError) then
        begin
          AItems := nil;
          Exit(False);
        end;
        AItems[LIndex].ActorId := LParts[1];
        AItems[LIndex].Operation := LParts[2];
        AItems[LIndex].SourceRevision := LParts[3];
        AItems[LIndex].TargetRevision := LParts[4];
        AItems[LIndex].Outcome := LParts[5];
      end;
      Result := True;
    except
      on LException: Exception do
      begin
        AItems := nil;
        AError := LException.Message;
        Result := False;
      end;
    end;
  finally
    LParts.Free;
    LLines.Free;
  end;
end;

function TRevisionManager.CollectSources(const ARemaining: TRevisionInfos;
  out ARemoved: Integer; out AError: String): Boolean;
var
  LReferenced: TStringList;
  LContentIds: TStringArray;
  LInfo: TRevisionInfo;
  LLoadedInfo: TRevisionInfo;
  LSources: TRevisionSources;
  LSource: TRevisionSource;
  LContentId: String;
begin
  ARemoved := 0;
  LReferenced := TStringList.Create;
  try
    LReferenced.Sorted := True;
    LReferenced.Duplicates := dupIgnore;
    for LInfo in ARemaining do
    begin
      if not LoadStageMetadata(LInfo.RevisionId, LLoadedInfo, LSources,
          AError) then
      begin
        Exit(False);
      end;
      for LSource in LSources do
      begin
        LReferenced.Add(LSource.ContentId);
      end;
    end;
    if not FSourceStore.List(LContentIds, AError) then
    begin
      Exit(False);
    end;
    for LContentId in LContentIds do
    begin
      if LReferenced.IndexOf(LContentId) < 0 then
      begin
        if not FSourceStore.Remove(LContentId, AError) then
        begin
          Exit(False);
        end;
        Inc(ARemoved);
      end;
    end;
    Result := True;
  finally
    LReferenced.Free;
  end;
end;

function TRevisionManager.Collect(out AReceipt: TCollectionReceipt;
  out AError: String; const AActorId: String): Boolean;
var
  LLease: TObject;
  LRetained: TStringArray;
  LItems: TRevisionInfos;
  LIndex: Integer;
begin
  AReceipt := Default(TCollectionReceipt);
  Result := False;
  if not ValidIdentifier(AActorId, 'Actor ID', AError) then
  begin
    Exit;
  end;
  if not AcquireWriter(LLease, AError) then
  begin
    Exit;
  end;
  try
    try
      if not RecoverAllOrphans(AReceipt.RecoveredOrphans, AError) then
      begin
        AError := 'Orphan recovery failed: ' + AError;
        Exit;
      end;
      if not RetainedRevisionIds(LRetained, AError) then
      begin
        AError := 'Retention snapshot failed: ' + AError;
        Exit;
      end;
      if not ListRevisions(LItems, AError) then
      begin
        AError := 'Revision snapshot failed: ' + AError;
        Exit;
      end;
      for LIndex := High(LItems) downto 0 do
      begin
        if LItems[LIndex].Retained then
        begin
          Continue;
        end;
        if not FArtifacts.RemoveRevision(FRoot, LItems[LIndex].RevisionId,
            AError) then
        begin
          if Pos('pinned', LowerCase(AError)) > 0 then
          begin
            AError := '';
            Continue;
          end;
          AError := 'Revision removal failed for ' +
            LItems[LIndex].RevisionId + ': ' + AError;
          Exit;
        end;
        if not SysUtils.DeleteFile(StagePath(LItems[LIndex].RevisionId)) then
        begin
          AError := 'Cannot remove revision stage metadata';
          Exit;
        end;
        Inc(AReceipt.RemovedRevisions);
      end;
      if not ListRevisions(LItems, AError) then
      begin
        AError := 'Post-collection revision snapshot failed: ' + AError;
        Exit;
      end;
      if not FArtifacts.CollectUnreferenced(FRoot, LRetained,
          AReceipt.RemovedArtifacts, AError) then
      begin
        AError := 'Artifact collection failed: ' + AError;
        Exit;
      end;
      if not CollectSources(LItems, AReceipt.RemovedSources, AError) then
      begin
        AError := 'Source collection failed: ' + AError;
        Exit;
      end;
      AppendAudit(AActorId, 'collect', '', '', 'collected');
      Result := True;
    except
      on LException: Exception do
      begin
        AError := LException.Message;
        Result := False;
      end;
    end;
  finally
    LLease.Free;
  end;
end;

function TRevisionManager.Selection(const ARevisionId: String;
  out ASources: TRevisionSources; out AError: String): Boolean;
var
  LInfo: TRevisionInfo;
begin
  Result := LoadStageSources(ARevisionId, LInfo, ASources, AError);
end;

end.
