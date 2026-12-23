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
  muse.model;

type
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
  end;

  TRevisionBuilder = class abstract
  public
    function Build(const ASources: TRevisionSources; out AIslands: TMuseIslands;
      out AStats: TRevisionBuildStats; out AError: String): Boolean; virtual; abstract;
  end;

  TRevisionArtifacts = class abstract
  public
    function WriteModel(const ARoot, AModelId, ARevisionId: String;
      const AIslands: TMuseIslands; out AError: String): Boolean; virtual; abstract;
    function RevisionExists(const ARoot, ARevisionId: String): Boolean; virtual; abstract;
    function ValidateRevision(const ARoot, ARevisionId: String;
      out AError: String): Boolean; virtual; abstract;
    function RemoveRevision(const ARoot, ARevisionId: String;
      out AError: String): Boolean; virtual; abstract;
    function CollectUnreferenced(const ARoot: String;
      const ARetainedRevisionIds: array of String; out ARemoved: Integer;
      out AError: String): Boolean; virtual; abstract;
  end;

  TStageMode = (smIncremental, smRebuild);
  TStageStatus = (ssStaged, ssAlreadyStaged, ssCancelled, ssConflict, ssInvalid,
    ssBuildFailed, ssStoreFailed);

  TStageRequest = record
    ModelId: String;
    RevisionId: String;
    BaseRevisionId: String;
    Mode: TStageMode;
    ExpectedDefaultRevision: String;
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
    Message: String;
  end;

  TPublishStatus = (psPublished, psAlreadyPublished, psStaleDefault,
    psMissingRevision, psInvalidPublication);

  TPublicationReceipt = record
    Status: TPublishStatus;
    PreviousRevision: String;
    PublishedRevision: String;
    Message: String;
  end;

  TRetentionKind = (rkActiveRead, rkSavedChat, rkArchivedChat, rkBranch,
    rkLearningJob, rkRelease);

  TCollectionReceipt = record
    RemovedRevisions: Integer;
    RemovedArtifacts: Integer;
  end;

  TRevisionManager = class
  private
    FRoot: String;
    FBuilder: TRevisionBuilder;
    FArtifacts: TRevisionArtifacts;
    function LifecycleRoot: String;
    function SourcesRoot: String;
    function SelectionPath(const ARevisionId: String): String;
    function DefaultPath: String;
    function ReferencesPath: String;
    procedure RequireIdentifier(const AValue, ALabel: String);
    procedure EnsureRoots;
    function LoadSelection(const ARevisionId: String;
      out ASources: TRevisionSources; out AError: String): Boolean;
    function SaveSelection(const ARevisionId: String;
      const ASources: TRevisionSources; out AError: String): Boolean;
    function MergeSources(const ABase, AAdditions: TRevisionSources;
      out AMerged: TRevisionSources; out AAdded, ARetried: Integer;
      out AError: String): Boolean;
    function ReadDefault: String;
    procedure WriteDefault(const ARevisionId: String);
    function ReferenceKey(const ARevisionId: String; const AKind: TRetentionKind;
      const AOwnerId: String): String;
    function CollectRetained: TStringList;
  public
    constructor Create(const ARoot: String; const ABuilder: TRevisionBuilder;
      const AArtifacts: TRevisionArtifacts);
    function Stage(const ARequest: TStageRequest; const ASources: TRevisionSources;
      out AReceipt: TStageReceipt): Boolean;
    function Publish(const ARevisionId, AExpectedDefault: String;
      out AReceipt: TPublicationReceipt): Boolean;
    function Rollback(const ARevisionId, AExpectedDefault: String;
      out AReceipt: TPublicationReceipt): Boolean;
    function DefaultRevision: String;
    function Retain(const ARevisionId: String; const AKind: TRetentionKind;
      const AOwnerId: String; out AError: String): Boolean;
    function Release(const ARevisionId: String; const AKind: TRetentionKind;
      const AOwnerId: String; out AError: String): Boolean;
    function IsRetained(const ARevisionId: String): Boolean;
    function Collect(out AReceipt: TCollectionReceipt; out AError: String): Boolean;
    function Selection(const ARevisionId: String; out ASources: TRevisionSources;
      out AError: String): Boolean;
  end;

implementation

uses
  {$IFDEF MSWINDOWS}Windows{$ELSE}BaseUnix{$ENDIF};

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

function SameSources(const ALeft, ARight: TRevisionSources): Boolean;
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
      (ALeft[LIndex].ContentId <> ARight[LIndex].ContentId) or
      not SameBytes(ALeft[LIndex].Bytes, ARight[LIndex].Bytes) then
    begin
      Exit(False);
    end;
  end;
  Result := True;
end;

procedure WriteBytes(const APath: String; const ABytes: TBytes);
var
  LStream: TFileStream;
begin
  LStream := TFileStream.Create(APath, fmCreate);
  try
    if Length(ABytes) > 0 then
    begin
      LStream.WriteBuffer(ABytes[0], Length(ABytes));
    end;
  finally
    LStream.Free;
  end;
end;

function ReadBytes(const APath: String): TBytes;
var
  LStream: TFileStream;
begin
  Result := nil;
  LStream := TFileStream.Create(APath, fmOpenRead or fmShareDenyWrite);
  try
    if LStream.Size > High(Integer) then
    begin
      raise EStreamError.Create('Revision source exceeds the native array limit');
    end;
    SetLength(Result, Integer(LStream.Size));
    if Length(Result) > 0 then
    begin
      LStream.ReadBuffer(Result[0], Length(Result));
    end;
  finally
    LStream.Free;
  end;
end;

procedure ReplaceTextFile(const APath: String; const ALines: TStrings);
var
  LTemporary: String;
  LReplaced: Boolean;
begin
  LTemporary := APath + '.pending';
  ALines.SaveToFile(LTemporary, TEncoding.UTF8);
  {$IFDEF MSWINDOWS}
  LReplaced := MoveFileEx(PChar(LTemporary), PChar(APath),
    MOVEFILE_REPLACE_EXISTING or MOVEFILE_WRITE_THROUGH);
  {$ELSE}
  LReplaced := fpRename(PChar(LTemporary), PChar(APath)) = 0;
  {$ENDIF}
  if not LReplaced then
  begin
    raise EInOutError.Create('Cannot publish ' + APath);
  end;
end;

constructor TRevisionManager.Create(const ARoot: String;
  const ABuilder: TRevisionBuilder; const AArtifacts: TRevisionArtifacts);
begin
  inherited Create;
  if ABuilder = nil then
  begin
    raise EArgumentNilException.Create('Revision builder is required');
  end;
  if AArtifacts = nil then
  begin
    raise EArgumentNilException.Create('Revision artifact store is required');
  end;
  FRoot := ExcludeTrailingPathDelimiter(ExpandFileName(ARoot));
  FBuilder := ABuilder;
  FArtifacts := AArtifacts;
  EnsureRoots;
end;

function TRevisionManager.LifecycleRoot: String;
begin
  Result := IncludeTrailingPathDelimiter(FRoot) + 'lifecycle';
end;

function TRevisionManager.SourcesRoot: String;
begin
  Result := IncludeTrailingPathDelimiter(LifecycleRoot) + 'sources';
end;

function TRevisionManager.SelectionPath(const ARevisionId: String): String;
begin
  Result := IncludeTrailingPathDelimiter(LifecycleRoot) + ARevisionId + '.selection';
end;

function TRevisionManager.DefaultPath: String;
begin
  Result := IncludeTrailingPathDelimiter(LifecycleRoot) + 'default';
end;

function TRevisionManager.ReferencesPath: String;
begin
  Result := IncludeTrailingPathDelimiter(LifecycleRoot) + 'references';
end;

procedure TRevisionManager.RequireIdentifier(const AValue, ALabel: String);
var
  LCharacter: Char;
begin
  if AValue = '' then
  begin
    raise EArgumentException.Create(ALabel + ' is empty');
  end;
  for LCharacter in AValue do
  begin
    if not (LCharacter in ['a'..'z', 'A'..'Z', '0'..'9', '_', '-']) then
    begin
      raise EArgumentException.Create(ALabel + ' has an unsupported character');
    end;
  end;
end;

procedure TRevisionManager.EnsureRoots;
begin
  if not ForceDirectories(SourcesRoot) then
  begin
    raise EInOutError.Create('Cannot create revision lifecycle directory');
  end;
end;

function TRevisionManager.LoadSelection(const ARevisionId: String;
  out ASources: TRevisionSources; out AError: String): Boolean;
var
  LLines: TStringList;
  LFields: TStringList;
  LIndex: Integer;
  LPath: String;
begin
  ASources := nil;
  AError := '';
  LPath := SelectionPath(ARevisionId);
  if not FileExists(LPath) then
  begin
    AError := 'Revision selection is missing';
    Exit(False);
  end;
  LLines := TStringList.Create;
  LFields := TStringList.Create;
  try
    LLines.LoadFromFile(LPath, TEncoding.UTF8);
    SetLength(ASources, LLines.Count);
    LFields.StrictDelimiter := True;
    LFields.Delimiter := #9;
    for LIndex := 0 to LLines.Count - 1 do
    begin
      LFields.DelimitedText := LLines[LIndex];
      if LFields.Count <> 2 then
      begin
        AError := 'Revision selection row is invalid';
        ASources := nil;
        Exit(False);
      end;
      ASources[LIndex].ContributionId := LFields[0];
      ASources[LIndex].ContentId := LFields[1];
      LPath := IncludeTrailingPathDelimiter(SourcesRoot) + LFields[1] + '.source';
      if not FileExists(LPath) then
      begin
        AError := 'Selected source content is missing';
        ASources := nil;
        Exit(False);
      end;
      ASources[LIndex].Bytes := ReadBytes(LPath);
    end;
    Result := True;
  finally
    LFields.Free;
    LLines.Free;
  end;
end;

function TRevisionManager.SaveSelection(const ARevisionId: String;
  const ASources: TRevisionSources; out AError: String): Boolean;
var
  LLines: TStringList;
  LSource: TRevisionSource;
  LPath: String;
  LExisting: TBytes;
begin
  AError := '';
  LLines := TStringList.Create;
  try
    try
      for LSource in ASources do
      begin
        RequireIdentifier(LSource.ContributionId, 'Contribution ID');
        RequireIdentifier(LSource.ContentId, 'Content ID');
        LPath := IncludeTrailingPathDelimiter(SourcesRoot) + LSource.ContentId + '.source';
        if FileExists(LPath) then
        begin
          LExisting := ReadBytes(LPath);
          if not SameBytes(LExisting, LSource.Bytes) then
          begin
            AError := 'Content ID resolves to different bytes';
            Exit(False);
          end;
        end
        else
        begin
          WriteBytes(LPath + '.pending', LSource.Bytes);
          if not RenameFile(LPath + '.pending', LPath) then
          begin
            AError := 'Cannot publish source content';
            Exit(False);
          end;
        end;
        LLines.Add(LSource.ContributionId + #9 + LSource.ContentId);
      end;
      ReplaceTextFile(SelectionPath(ARevisionId), LLines);
      Result := True;
    except
      on LException: Exception do
      begin
        AError := LException.Message;
        Result := False;
      end;
    end;
  finally
    LLines.Free;
  end;
end;

function TRevisionManager.MergeSources(const ABase, AAdditions: TRevisionSources;
  out AMerged: TRevisionSources; out AAdded, ARetried: Integer;
  out AError: String): Boolean;
var
  LBaseIndex: Integer;
  LAddition: TRevisionSource;
  LIndex: Integer;
  LFound: Integer;
begin
  AAdded := 0;
  ARetried := 0;
  AError := '';
  SetLength(AMerged, Length(ABase));
  for LBaseIndex := 0 to High(ABase) do
  begin
    AMerged[LBaseIndex] := CopySource(ABase[LBaseIndex]);
  end;
  for LAddition in AAdditions do
  begin
    RequireIdentifier(LAddition.ContributionId, 'Contribution ID');
    RequireIdentifier(LAddition.ContentId, 'Content ID');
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

function TRevisionManager.ReadDefault: String;
var
  LLines: TStringList;
begin
  Result := '';
  if not FileExists(DefaultPath) then
  begin
    Exit;
  end;
  LLines := TStringList.Create;
  try
    LLines.LoadFromFile(DefaultPath, TEncoding.UTF8);
    if LLines.Count > 0 then
    begin
      Result := LLines[0];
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

function TRevisionManager.ReferenceKey(const ARevisionId: String;
  const AKind: TRetentionKind; const AOwnerId: String): String;
begin
  Result := ARevisionId + #9 + IntToStr(Ord(AKind)) + #9 + AOwnerId;
end;

function TRevisionManager.CollectRetained: TStringList;
var
  LReferences: TStringList;
  LIndex: Integer;
  LSeparator: Integer;
  LDefault: String;
begin
  Result := TStringList.Create;
  Result.Sorted := True;
  Result.Duplicates := dupIgnore;
  LDefault := ReadDefault;
  if LDefault <> '' then
  begin
    Result.Add(LDefault);
  end;
  if not FileExists(ReferencesPath) then
  begin
    Exit;
  end;
  LReferences := TStringList.Create;
  try
    LReferences.LoadFromFile(ReferencesPath, TEncoding.UTF8);
    for LIndex := 0 to LReferences.Count - 1 do
    begin
      LSeparator := Pos(#9, LReferences[LIndex]);
      if LSeparator > 1 then
      begin
        Result.Add(Copy(LReferences[LIndex], 1, LSeparator - 1));
      end;
    end;
  finally
    LReferences.Free;
  end;
end;

function TRevisionManager.Stage(const ARequest: TStageRequest;
  const ASources: TRevisionSources; out AReceipt: TStageReceipt): Boolean;
var
  LBase: TRevisionSources;
  LSelection: TRevisionSources;
  LExpectedSelection: TRevisionSources;
  LIslands: TMuseIslands;
  LError: String;
  LCleanupError: String;
begin
  AReceipt := Default(TStageReceipt);
  AReceipt.RevisionId := ARequest.RevisionId;
  AReceipt.BaseRevisionId := ARequest.BaseRevisionId;
  Result := False;
  try
    RequireIdentifier(ARequest.ModelId, 'Model ID');
    RequireIdentifier(ARequest.RevisionId, 'Revision ID');
    if ARequest.BaseRevisionId <> '' then
    begin
      RequireIdentifier(ARequest.BaseRevisionId, 'Base revision ID');
    end;
    if ARequest.ExpectedDefaultRevision <> ReadDefault then
    begin
      AReceipt.Status := ssConflict;
      AReceipt.Message := 'The published default changed before staging';
      Exit;
    end;
    if FArtifacts.RevisionExists(FRoot, ARequest.RevisionId) or
        FileExists(SelectionPath(ARequest.RevisionId)) then
    begin
      if LoadSelection(ARequest.RevisionId, LSelection, LError) then
      begin
        LBase := nil;
        if (ARequest.Mode = smIncremental) and
          (ARequest.BaseRevisionId <> '') and
          not LoadSelection(ARequest.BaseRevisionId, LBase, LError) then
        begin
          AReceipt.Status := ssConflict;
          AReceipt.Message := LError;
          Exit;
        end;
        if not MergeSources(LBase, ASources, LExpectedSelection, AReceipt.AddedCount,
          AReceipt.RetryCount, LError) then
        begin
          AReceipt.Status := ssConflict;
          AReceipt.Message := LError;
          Exit;
        end;
        if not SameSources(LSelection, LExpectedSelection) then
        begin
          AReceipt.Status := ssConflict;
          AReceipt.Message := 'Revision retry changed its selected sources';
          Exit;
        end;
        AReceipt.Status := ssAlreadyStaged;
        AReceipt.SelectionCount := Length(LSelection);
        AReceipt.Validated := FArtifacts.RevisionExists(FRoot, ARequest.RevisionId) and
          FArtifacts.ValidateRevision(FRoot, ARequest.RevisionId, LError);
        if not AReceipt.Validated then
        begin
          AReceipt.Status := ssConflict;
          AReceipt.Message := 'Existing staged revision failed validation: ' + LError;
        end;
        Result := AReceipt.Validated;
      end
      else
      begin
        AReceipt.Status := ssConflict;
        AReceipt.Message := LError;
      end;
      Exit;
    end;
    LBase := nil;
    if ARequest.Mode = smIncremental then
    begin
      if ARequest.BaseRevisionId <> '' then
      begin
        if not LoadSelection(ARequest.BaseRevisionId, LBase, LError) then
        begin
          AReceipt.Status := ssInvalid;
          AReceipt.Message := LError;
          Exit;
        end;
      end;
      if not MergeSources(LBase, ASources, LSelection, AReceipt.AddedCount,
          AReceipt.RetryCount, LError) then
      begin
        AReceipt.Status := ssConflict;
        AReceipt.Message := LError;
        Exit;
      end;
    end
    else
    begin
      if not MergeSources([], ASources, LSelection, AReceipt.AddedCount,
          AReceipt.RetryCount, LError) then
      begin
        AReceipt.Status := ssConflict;
        AReceipt.Message := LError;
        Exit;
      end;
    end;
    AReceipt.SelectionCount := Length(LSelection);
    if ARequest.CancelBeforeBuild then
    begin
      AReceipt.Status := ssCancelled;
      AReceipt.Message := 'Staging cancelled before learning';
      Exit;
    end;
    if not FBuilder.Build(LSelection, LIslands, AReceipt.Stats, LError) then
    begin
      AReceipt.Status := ssBuildFailed;
      AReceipt.Message := LError;
      Exit;
    end;
    if ARequest.CancelBeforeWrite then
    begin
      AReceipt.Status := ssCancelled;
      AReceipt.Message := 'Staging cancelled before artifact publication';
      Exit;
    end;
    if not FArtifacts.WriteModel(FRoot, ARequest.ModelId, ARequest.RevisionId,
        LIslands, LError) then
    begin
      AReceipt.Status := ssStoreFailed;
      AReceipt.Message := LError;
      Exit;
    end;
    if not FArtifacts.ValidateRevision(FRoot, ARequest.RevisionId, LError) then
    begin
      FArtifacts.RemoveRevision(FRoot, ARequest.RevisionId, LCleanupError);
      AReceipt.Status := ssStoreFailed;
      AReceipt.Message := 'Stored revision validation failed: ' + LError;
      Exit;
    end;
    if not SaveSelection(ARequest.RevisionId, LSelection, LError) then
    begin
      FArtifacts.RemoveRevision(FRoot, ARequest.RevisionId, LCleanupError);
      AReceipt.Status := ssStoreFailed;
      AReceipt.Message := LError;
      if LCleanupError <> '' then
      begin
        AReceipt.Message := AReceipt.Message + '; cleanup: ' + LCleanupError;
      end;
      Exit;
    end;
    AReceipt.Validated := FArtifacts.RevisionExists(FRoot, ARequest.RevisionId);
    if not AReceipt.Validated then
    begin
      AReceipt.Status := ssStoreFailed;
      AReceipt.Message := 'Stored revision failed visibility validation';
      Exit;
    end;
    AReceipt.Status := ssStaged;
    Result := True;
  except
    on LException: Exception do
    begin
      AReceipt.Status := ssInvalid;
      AReceipt.Message := LException.Message;
    end;
  end;
end;

function TRevisionManager.Publish(const ARevisionId, AExpectedDefault: String;
  out AReceipt: TPublicationReceipt): Boolean;
var
  LCurrent: String;
  LLockPath: String;
begin
  AReceipt := Default(TPublicationReceipt);
  AReceipt.PublishedRevision := ARevisionId;
  Result := False;
  try
    RequireIdentifier(ARevisionId, 'Revision ID');
    LLockPath := DefaultPath + '.lock';
    if not CreateDir(LLockPath) then
    begin
      AReceipt.Status := psStaleDefault;
      AReceipt.Message := 'Another publication holds the default lock';
      Exit;
    end;
    try
      LCurrent := ReadDefault;
      AReceipt.PreviousRevision := LCurrent;
      if LCurrent <> AExpectedDefault then
      begin
        AReceipt.Status := psStaleDefault;
        AReceipt.Message := 'Published default does not match the expected revision';
        Exit;
      end;
      if not FArtifacts.RevisionExists(FRoot, ARevisionId) or
          not FileExists(SelectionPath(ARevisionId)) then
      begin
        AReceipt.Status := psMissingRevision;
        AReceipt.Message := 'Staged revision is missing';
        Exit;
      end;
      if not FArtifacts.ValidateRevision(FRoot, ARevisionId,
          AReceipt.Message) then
      begin
        AReceipt.Status := psInvalidPublication;
        AReceipt.Message := 'Candidate validation failed: ' + AReceipt.Message;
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
      Result := True;
    finally
      if not RemoveDir(LLockPath) then
      begin
        raise EInOutError.Create('Cannot release the publication lock');
      end;
    end;
  except
    on LException: Exception do
    begin
      AReceipt.Status := psInvalidPublication;
      AReceipt.Message := LException.Message;
    end;
  end;
end;

function TRevisionManager.Rollback(const ARevisionId, AExpectedDefault: String;
  out AReceipt: TPublicationReceipt): Boolean;
begin
  Result := Publish(ARevisionId, AExpectedDefault, AReceipt);
end;

function TRevisionManager.DefaultRevision: String;
begin
  Result := ReadDefault;
end;

function TRevisionManager.Retain(const ARevisionId: String;
  const AKind: TRetentionKind; const AOwnerId: String; out AError: String): Boolean;
var
  LLines: TStringList;
  LKey: String;
begin
  Result := False;
  AError := '';
  LLines := TStringList.Create;
  try
    try
      RequireIdentifier(ARevisionId, 'Revision ID');
      RequireIdentifier(AOwnerId, 'Retention owner ID');
      if not FArtifacts.RevisionExists(FRoot, ARevisionId) then
      begin
        AError := 'Cannot retain a missing revision';
        Exit;
      end;
      if FileExists(ReferencesPath) then
      begin
        LLines.LoadFromFile(ReferencesPath, TEncoding.UTF8);
      end;
      LKey := ReferenceKey(ARevisionId, AKind, AOwnerId);
      if LLines.IndexOf(LKey) < 0 then
      begin
        LLines.Add(LKey);
        ReplaceTextFile(ReferencesPath, LLines);
      end;
      Result := True;
    except
      on LException: Exception do
      begin
        AError := LException.Message;
      end;
    end;
  finally
    LLines.Free;
  end;
end;

function TRevisionManager.Release(const ARevisionId: String;
  const AKind: TRetentionKind; const AOwnerId: String; out AError: String): Boolean;
var
  LLines: TStringList;
  LIndex: Integer;
begin
  Result := False;
  AError := '';
  LLines := TStringList.Create;
  try
    try
      if FileExists(ReferencesPath) then
      begin
        LLines.LoadFromFile(ReferencesPath, TEncoding.UTF8);
      end;
      LIndex := LLines.IndexOf(ReferenceKey(ARevisionId, AKind, AOwnerId));
      if LIndex < 0 then
      begin
        AError := 'Retention reference is missing';
        Exit;
      end;
      LLines.Delete(LIndex);
      ReplaceTextFile(ReferencesPath, LLines);
      Result := True;
    except
      on LException: Exception do
      begin
        AError := LException.Message;
      end;
    end;
  finally
    LLines.Free;
  end;
end;

function TRevisionManager.IsRetained(const ARevisionId: String): Boolean;
var
  LRetained: TStringList;
begin
  LRetained := CollectRetained;
  try
    Result := LRetained.IndexOf(ARevisionId) >= 0;
  finally
    LRetained.Free;
  end;
end;

function TRevisionManager.Collect(out AReceipt: TCollectionReceipt;
  out AError: String): Boolean;
var
  LRetained: TStringList;
  LFiles: TStringList;
  LSearch: TSearchRec;
  LRevisionId: String;
  LIndex: Integer;
  LNames: array of String;
begin
  AReceipt := Default(TCollectionReceipt);
  AError := '';
  LRetained := CollectRetained;
  LFiles := TStringList.Create;
  try
    if SysUtils.FindFirst(IncludeTrailingPathDelimiter(LifecycleRoot) + '*.selection',
        faAnyFile, LSearch) = 0 then
    begin
      repeat
        LRevisionId := ChangeFileExt(LSearch.Name, '');
        if LRetained.IndexOf(LRevisionId) < 0 then
        begin
          LFiles.Add(LRevisionId);
        end;
      until SysUtils.FindNext(LSearch) <> 0;
      SysUtils.FindClose(LSearch);
    end;
    for LIndex := 0 to LFiles.Count - 1 do
    begin
      LRevisionId := LFiles[LIndex];
      if not FArtifacts.RemoveRevision(FRoot, LRevisionId, AError) then
      begin
        Exit(False);
      end;
      if not SysUtils.DeleteFile(SelectionPath(LRevisionId)) then
      begin
        AError := 'Cannot remove revision selection';
        Exit(False);
      end;
      Inc(AReceipt.RemovedRevisions);
    end;
    SetLength(LNames, LRetained.Count);
    for LIndex := 0 to LRetained.Count - 1 do
    begin
      LNames[LIndex] := LRetained[LIndex];
    end;
    Result := FArtifacts.CollectUnreferenced(FRoot, LNames,
      AReceipt.RemovedArtifacts, AError);
  finally
    LFiles.Free;
    LRetained.Free;
  end;
end;

function TRevisionManager.Selection(const ARevisionId: String;
  out ASources: TRevisionSources; out AError: String): Boolean;
begin
  Result := LoadSelection(ARevisionId, ASources, AError);
end;

end.
