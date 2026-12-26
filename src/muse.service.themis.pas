(*
Copyright (c) 2026 mr-highball
SPDX-License-Identifier: LicenseRef-Muse-NC-1.0
Muse - noncommercial research and use with attribution.
Commercial use requires written permission. See LICENSE and NOTICE.md.
*)
unit muse.service.themis;

{$mode delphi}
{$H+}

interface

uses
  Classes,
  SyncObjs,
  SysUtils,
  muse.themis.learning;

type
  TThemisAdminKind = (takPretrain, takLearn);
  TThemisAdminStatus = (tasQueued, tasRunning, tasSucceeded, tasFailed);

  TThemisAdminJob = record
    JobId: String;
    RequestId: String;
    Signature: String;
    Kind: TThemisAdminKind;
    ModelId: String;
    CollectionId: String;
    ContributionId: String;
    ContentId: String;
    ProfileId: String;
    FrozenDigest: String;
    GraphId: String;
    Status: TThemisAdminStatus;
    Phase: String;
    ProgressDone: Int64;
    ProgressTotal: Int64;
    Bytes: Int64;
    Pairs: Integer;
    Bits: Integer;
    Examples: Boolean;
    Stats: TThemisStats;
    ErrorMessage: String;
    CreatedUtc: Int64;
    FinishedUtc: Int64;
  end;

  TThemisAdminWeight = record
    Id: String;
    Count: Cardinal;
    Center: Double;
    Weight: Double;
  end;
  TThemisAdminWeights = array of TThemisAdminWeight;

  TThemisAdminProfile = record
    ProfileId: String;
    FrozenDigest: String;
    ModelId: String;
    SourceContentId: String;
    Stats: TThemisStats;
    Updates: Cardinal;
    Weights: TThemisAdminWeights;
  end;

  TThemisAdminManager = class;

  TThemisAdminWorker = class(TThread)
  private
    FManager: TThemisAdminManager;
    FJob: TThemisAdminJob;
    FSourcePath: String;
  protected
    procedure Execute; override;
  public
    constructor Create(const AManager: TThemisAdminManager;
      const AJob: TThemisAdminJob; const ASourcePath: String);
    procedure ReportProgress(const ADone, ATotal: Int64);
  end;

  TThemisAdminManager = class
  private
    FLock: TCriticalSection;
    FRoot: String;
    FWorkers: array of TThemisAdminWorker;
    function JobPath(const AJobId: String): String;
    function ProfilePath(const AProfileId: String): String;
    function ProfileMetaPath(const AProfileId: String): String;
    function GraphPath(const AGraphId: String): String;
    function SourcePath(const AJobId: String): String;
    procedure SaveJob(const AJob: TThemisAdminJob);
    function LoadJobFile(const APath: String; out AJob: TThemisAdminJob): Boolean;
    procedure SaveProfileMeta(const AJob: TThemisAdminJob);
    function FindRequest(const ARequestId: String; out AJob: TThemisAdminJob): Boolean;
    function NewId(const APrefix: String): String;
    procedure StoreSource(const APath: String; const ABytes: TBytes);
    procedure ReapWorkers;
    procedure UpdateProgress(const AJobId: String;
      const ADone, ATotal: Int64);
    procedure RunJob(var AJob: TThemisAdminJob; const ASourcePath: String;
      const AWorker: TThemisAdminWorker);
  public
    constructor Create(const AServiceRoot: String);
    destructor Destroy; override;
    function StartPretrain(const ARequestId, AModelId, ACollectionId,
      AContributionId, AContentId: String; const ASource: TBytes;
      const ABytes: Int64; const APairs: Integer; const AExamples: Boolean;
      out AJob: TThemisAdminJob;
      out AConflict, AError: String): Boolean;
    function StartLearn(const ARequestId, AModelId, ACollectionId,
      AContributionId, AContentId, AProfileId: String;
      const ASource: TBytes; const ABytes: Int64; const ABits: Integer;
      out AJob: TThemisAdminJob; out AConflict, AError: String): Boolean;
    function GetJob(const AJobId: String; out AJob: TThemisAdminJob): Boolean;
    function GetProfile(const AProfileId: String;
      out AProfile: TThemisAdminProfile; out AError: String): Boolean;
  end;

function ThemisAdminKindName(const AKind: TThemisAdminKind): String;
function ThemisAdminStatusName(const AStatus: TThemisAdminStatus): String;

implementation

uses
  DateUtils,
  Math,
{$IFDEF MSWINDOWS}
  Windows,
{$ELSE}
  BaseUnix,
{$ENDIF}
  muse.themis,
  muse.themis.types;

function SafeText(const AValue: String): String;
begin
  Result := StringReplace(StringReplace(AValue, #13, ' ', [rfReplaceAll]),
    #10, ' ', [rfReplaceAll]);
end;

function NowUtc: Int64;
begin
  Result := DateTimeToUnix(Now, False);
end;

procedure ListJobFiles(const ARoot: String; const AFiles: TStrings);
var
  LSearch: TSearchRec;
begin
  if FindFirst(IncludeTrailingPathDelimiter(ARoot) + '*.job', faAnyFile,
      LSearch) = 0 then
  begin
    try
      repeat
        if (LSearch.Attr and faDirectory) = 0 then
        begin
          AFiles.Add(IncludeTrailingPathDelimiter(ARoot) + LSearch.Name);
        end;
      until FindNext(LSearch) <> 0;
    finally
      SysUtils.FindClose(LSearch);
    end;
  end;
end;

function ReplaceFileAtomic(const ATemporary, ATarget: String): Boolean;
{$IFDEF MSWINDOWS}
var
  LSource: UnicodeString;
  LTarget: UnicodeString;
begin
  LSource := UnicodeString(ATemporary);
  LTarget := UnicodeString(ATarget);
  Result := MoveFileExW(PWideChar(LSource), PWideChar(LTarget),
    MOVEFILE_REPLACE_EXISTING or MOVEFILE_WRITE_THROUGH);
end;
{$ELSE}
begin
  Result := fpRename(PChar(ATemporary), PChar(ATarget)) = 0;
end;
{$ENDIF}

procedure RemoveScratchSources(const ARoot: String);
var
  LSearch: TSearchRec;
  LPath: String;
begin
  LPath := IncludeTrailingPathDelimiter(ARoot);
  if FindFirst(LPath + '*.source', faAnyFile, LSearch) <> 0 then
  begin
    Exit;
  end;
  try
    repeat
      if (LSearch.Attr and faDirectory) = 0 then
      begin
        SysUtils.DeleteFile(LPath + LSearch.Name);
      end;
    until FindNext(LSearch) <> 0;
  finally
    SysUtils.FindClose(LSearch);
  end;
end;

function ThemisAdminKindName(const AKind: TThemisAdminKind): String;
begin
  if AKind = takLearn then
  begin
    Exit('learn');
  end;
  Result := 'pretrain';
end;

function ThemisAdminStatusName(const AStatus: TThemisAdminStatus): String;
const
  CNames: array[TThemisAdminStatus] of String =
    ('queued', 'running', 'succeeded', 'failed');
begin
  Result := CNames[AStatus];
end;

function ParseKind(const AValue: String): TThemisAdminKind;
begin
  if AValue = 'learn' then
  begin
    Exit(takLearn);
  end;
  Result := takPretrain;
end;

function ParseStatus(const AValue: String): TThemisAdminStatus;
begin
  if AValue = 'running' then
  begin
    Exit(tasRunning);
  end;
  if AValue = 'succeeded' then
  begin
    Exit(tasSucceeded);
  end;
  if AValue = 'failed' then
  begin
    Exit(tasFailed);
  end;
  Result := tasQueued;
end;

constructor TThemisAdminWorker.Create(const AManager: TThemisAdminManager;
  const AJob: TThemisAdminJob; const ASourcePath: String);
begin
  inherited Create(True);
  FreeOnTerminate := False;
  FManager := AManager;
  FJob := AJob;
  FSourcePath := ASourcePath;
end;

procedure TThemisAdminWorker.Execute;
begin
  FManager.RunJob(FJob, FSourcePath, Self);
end;

procedure TThemisAdminWorker.ReportProgress(const ADone, ATotal: Int64);
begin
  FManager.UpdateProgress(FJob.JobId, ADone, ATotal);
end;

constructor TThemisAdminManager.Create(const AServiceRoot: String);
var
  LFiles: TStringList;
  LIndex: Integer;
  LJob: TThemisAdminJob;
begin
  inherited Create;
  FLock := SyncObjs.TCriticalSection.Create;
  FRoot := IncludeTrailingPathDelimiter(ExpandFileName(AServiceRoot)) +
    'themis-admin';
  ForceDirectories(FRoot);
  ForceDirectories(IncludeTrailingPathDelimiter(FRoot) + 'jobs');
  ForceDirectories(IncludeTrailingPathDelimiter(FRoot) + 'profiles');
  ForceDirectories(IncludeTrailingPathDelimiter(FRoot) + 'graphs');
  ForceDirectories(IncludeTrailingPathDelimiter(FRoot) + 'scratch');
  RemoveScratchSources(IncludeTrailingPathDelimiter(FRoot) + 'scratch');
  { Make interrupted work explicit on restart. }
  LFiles := TStringList.Create;
  try
    ListJobFiles(IncludeTrailingPathDelimiter(FRoot) + 'jobs', LFiles);
    if LFiles.Count > 0 then
    begin
      for LIndex := 0 to LFiles.Count - 1 do
      begin
        if LoadJobFile(LFiles[LIndex], LJob) and
            (LJob.Status in [tasQueued, tasRunning]) then
        begin
          LJob.Status := tasFailed;
          LJob.Phase := 'interrupted';
          LJob.ErrorMessage := 'Service restarted before Themis job completed';
          LJob.FinishedUtc := NowUtc;
          SaveJob(LJob);
        end;
      end;
    end;
  finally
    LFiles.Free;
  end;
end;

destructor TThemisAdminManager.Destroy;
var
  LWorker: TThemisAdminWorker;
begin
  for LWorker in FWorkers do
  begin
    LWorker.WaitFor;
    LWorker.Free;
  end;
  FLock.Free;
  inherited Destroy;
end;

function TThemisAdminManager.JobPath(const AJobId: String): String;
begin
  Result := IncludeTrailingPathDelimiter(FRoot) + 'jobs' + PathDelim +
    AJobId + '.job';
end;

function TThemisAdminManager.ProfilePath(const AProfileId: String): String;
begin
  Result := IncludeTrailingPathDelimiter(FRoot) + 'profiles' + PathDelim +
    AProfileId + '.profile';
end;

function TThemisAdminManager.ProfileMetaPath(const AProfileId: String): String;
begin
  Result := IncludeTrailingPathDelimiter(FRoot) + 'profiles' + PathDelim +
    AProfileId + '.meta';
end;

function TThemisAdminManager.GraphPath(const AGraphId: String): String;
begin
  Result := IncludeTrailingPathDelimiter(FRoot) + 'graphs' + PathDelim +
    AGraphId + '.graph';
end;

function TThemisAdminManager.SourcePath(const AJobId: String): String;
begin
  Result := IncludeTrailingPathDelimiter(FRoot) + 'scratch' + PathDelim +
    AJobId + '.source';
end;

function TThemisAdminManager.NewId(const APrefix: String): String;
var
  LGuid: TGuid;
begin
  if CreateGuid(LGuid) <> 0 then
  begin
    raise EOutOfMemory.Create('Could not allocate Themis job identity');
  end;
  Result := APrefix + LowerCase(StringReplace(StringReplace(
    GUIDToString(LGuid), '{', '', []), '}', '', []));
end;

procedure PutInt(const AList: TStringList; const AName: String;
  const AValue: Int64);
begin
  AList.Values[AName] := IntToStr(AValue);
end;

procedure TThemisAdminManager.SaveJob(const AJob: TThemisAdminJob);
var
  LList: TStringList;
  LPath: String;
  LTemp: String;
begin
  LList := TStringList.Create;
  try
    LList.Values['format'] := 'MUSE-THEMIS-JOB-1';
    LList.Values['job_id'] := AJob.JobId;
    LList.Values['request_id'] := AJob.RequestId;
    LList.Values['signature'] := AJob.Signature;
    LList.Values['kind'] := ThemisAdminKindName(AJob.Kind);
    LList.Values['model_id'] := AJob.ModelId;
    LList.Values['collection_id'] := AJob.CollectionId;
    LList.Values['contribution_id'] := AJob.ContributionId;
    LList.Values['content_id'] := AJob.ContentId;
    LList.Values['profile_id'] := AJob.ProfileId;
    LList.Values['frozen_digest'] := AJob.FrozenDigest;
    LList.Values['graph_id'] := AJob.GraphId;
    LList.Values['status'] := ThemisAdminStatusName(AJob.Status);
    LList.Values['phase'] := AJob.Phase;
    PutInt(LList, 'progress_done', AJob.ProgressDone);
    PutInt(LList, 'progress_total', AJob.ProgressTotal);
    PutInt(LList, 'bytes', AJob.Bytes);
    PutInt(LList, 'pairs', AJob.Pairs);
    PutInt(LList, 'bits', AJob.Bits);
    PutInt(LList, 'examples', Ord(AJob.Examples));
    PutInt(LList, 'source_observed', AJob.Stats.Observed);
    PutInt(LList, 'reinforced', AJob.Stats.Reinforced);
    PutInt(LList, 'windows', AJob.Stats.Windows);
    PutInt(LList, 'wins', AJob.Stats.Wins);
    PutInt(LList, 'ties', AJob.Stats.Ties);
    PutInt(LList, 'trials', AJob.Stats.Trials);
    PutInt(LList, 'held_wins', AJob.Stats.HeldWins);
    PutInt(LList, 'held_ties', AJob.Stats.HeldTies);
    PutInt(LList, 'held_trials', AJob.Stats.HeldTrials);
    LList.Values['source_hash'] := AJob.Stats.SourceHash;
    LList.Values['error'] := SafeText(AJob.ErrorMessage);
    PutInt(LList, 'created_utc', AJob.CreatedUtc);
    PutInt(LList, 'finished_utc', AJob.FinishedUtc);
    LPath := JobPath(AJob.JobId);
    LTemp := LPath + '.part';
    LList.SaveToFile(LTemp);
    if not ReplaceFileAtomic(LTemp, LPath) then
    begin
      raise EWriteError.Create('Could not persist Themis job');
    end;
  finally
    LList.Free;
  end;
end;

function Val64(const AList: TStringList; const AName: String): Int64;
begin
  if not TryStrToInt64(AList.Values[AName], Result) then
  begin
    Result := 0;
  end;
end;

function TThemisAdminManager.LoadJobFile(const APath: String;
  out AJob: TThemisAdminJob): Boolean;
var
  LList: TStringList;
begin
  AJob := Default(TThemisAdminJob);
  LList := TStringList.Create;
  try
    try
      LList.LoadFromFile(APath);
      Result := LList.Values['format'] = 'MUSE-THEMIS-JOB-1';
      if not Result then Exit;
      AJob.JobId := LList.Values['job_id'];
      AJob.RequestId := LList.Values['request_id'];
      AJob.Signature := LList.Values['signature'];
      AJob.Kind := ParseKind(LList.Values['kind']);
      AJob.ModelId := LList.Values['model_id'];
      AJob.CollectionId := LList.Values['collection_id'];
      AJob.ContributionId := LList.Values['contribution_id'];
      AJob.ContentId := LList.Values['content_id'];
      AJob.ProfileId := LList.Values['profile_id'];
      AJob.FrozenDigest := LList.Values['frozen_digest'];
      AJob.GraphId := LList.Values['graph_id'];
      AJob.Status := ParseStatus(LList.Values['status']);
      AJob.Phase := LList.Values['phase'];
      AJob.ProgressDone := Val64(LList, 'progress_done');
      AJob.ProgressTotal := Val64(LList, 'progress_total');
      AJob.Bytes := Val64(LList, 'bytes');
      AJob.Pairs := Val64(LList, 'pairs');
      AJob.Bits := Val64(LList, 'bits');
      AJob.Examples := Val64(LList, 'examples') <> 0;
      AJob.Stats.Observed := Val64(LList, 'source_observed');
      AJob.Stats.Reinforced := Val64(LList, 'reinforced');
      AJob.Stats.Windows := Val64(LList, 'windows');
      AJob.Stats.Wins := Val64(LList, 'wins');
      AJob.Stats.Ties := Val64(LList, 'ties');
      AJob.Stats.Trials := Val64(LList, 'trials');
      AJob.Stats.HeldWins := Val64(LList, 'held_wins');
      AJob.Stats.HeldTies := Val64(LList, 'held_ties');
      AJob.Stats.HeldTrials := Val64(LList, 'held_trials');
      AJob.Stats.SourceHash := LList.Values['source_hash'];
      AJob.ErrorMessage := LList.Values['error'];
      AJob.CreatedUtc := Val64(LList, 'created_utc');
      AJob.FinishedUtc := Val64(LList, 'finished_utc');
    except
      Result := False;
    end;
  finally
    LList.Free;
  end;
end;

function TThemisAdminManager.GetJob(const AJobId: String;
  out AJob: TThemisAdminJob): Boolean;
begin
  FLock.Acquire;
  try
    Result := LoadJobFile(JobPath(AJobId), AJob);
  finally
    FLock.Release;
  end;
end;

function TThemisAdminManager.FindRequest(const ARequestId: String;
  out AJob: TThemisAdminJob): Boolean;
var
  LFiles: TStringList;
  LIndex: Integer;
begin
  Result := False;
  LFiles := TStringList.Create;
  try
    ListJobFiles(IncludeTrailingPathDelimiter(FRoot) + 'jobs', LFiles);
    if LFiles.Count = 0 then
    begin
      Exit;
    end;
    for LIndex := 0 to LFiles.Count - 1 do
    begin
      if LoadJobFile(LFiles[LIndex], AJob) and
          (AJob.RequestId = ARequestId) then
      begin
        Exit(True);
      end;
    end;
  finally
    LFiles.Free;
  end;
end;

procedure TThemisAdminManager.StoreSource(const APath: String;
  const ABytes: TBytes);
var
  LStream: TFileStream;
begin
  LStream := TFileStream.Create(APath, fmCreate or fmShareExclusive);
  try
    if Length(ABytes) > 0 then
    begin
      LStream.WriteBuffer(ABytes[0], Length(ABytes));
    end;
  finally
    LStream.Free;
  end;
end;

procedure TThemisAdminManager.UpdateProgress(const AJobId: String;
  const ADone, ATotal: Int64);
var
  LJob: TThemisAdminJob;
begin
  FLock.Acquire;
  try
    if not LoadJobFile(JobPath(AJobId), LJob) then
    begin
      Exit;
    end;
    if LJob.Status <> tasRunning then
    begin
      Exit;
    end;
    LJob.ProgressDone := ADone;
    LJob.ProgressTotal := ATotal;
    SaveJob(LJob);
  finally
    FLock.Release;
  end;
end;

procedure TThemisAdminManager.SaveProfileMeta(const AJob: TThemisAdminJob);
var
  LList: TStringList;
  LPath: String;
  LTemp: String;
begin
  LList := TStringList.Create;
  try
    LList.Values['format'] := 'MUSE-THEMIS-PROFILE-1';
    LList.Values['profile_id'] := AJob.ProfileId;
    LList.Values['frozen_digest'] := AJob.FrozenDigest;
    LList.Values['model_id'] := AJob.ModelId;
    LList.Values['source_content_id'] := AJob.ContentId;
    LList.Values['source_hash'] := AJob.Stats.SourceHash;
    PutInt(LList, 'wins', AJob.Stats.Wins);
    PutInt(LList, 'ties', AJob.Stats.Ties);
    PutInt(LList, 'trials', AJob.Stats.Trials);
    PutInt(LList, 'held_wins', AJob.Stats.HeldWins);
    PutInt(LList, 'held_ties', AJob.Stats.HeldTies);
    PutInt(LList, 'held_trials', AJob.Stats.HeldTrials);
    LPath := ProfileMetaPath(AJob.ProfileId);
    LTemp := LPath + '.part';
    LList.SaveToFile(LTemp);
    if not ReplaceFileAtomic(LTemp, LPath) then
    begin
      raise EWriteError.Create('Could not persist Themis profile metadata');
    end;
  finally
    LList.Free;
  end;
end;

procedure TThemisAdminManager.RunJob(var AJob: TThemisAdminJob;
  const ASourcePath: String; const AWorker: TThemisAdminWorker);
var
  LJudge: TThemis;
  LProfileTemp: String;
  LStats: TThemisStats;
begin
  try
    FLock.Acquire;
    try
      AJob.Status := tasRunning;
      AJob.Phase := ThemisAdminKindName(AJob.Kind);
      SaveJob(AJob);
    finally
      FLock.Release;
    end;
    if AJob.Kind = takPretrain then
    begin
      LJudge := PretrainThemis(ASourcePath, AJob.Bytes, AJob.Pairs, '',
        LStats, AJob.Examples);
      try
        AJob.FrozenDigest := LJudge.Identity;
        LProfileTemp := ProfilePath(AJob.ProfileId) + '.part';
        LJudge.Save(LProfileTemp);
        if not ReplaceFileAtomic(LProfileTemp, ProfilePath(AJob.ProfileId)) then
        begin
          raise EWriteError.Create('Could not persist frozen Themis profile');
        end;
      finally
        LJudge.Free;
      end;
      AJob.Stats := LStats;
      SaveProfileMeta(AJob);
    end
    else
    begin
      LJudge := TThemis.Load(ProfilePath(AJob.ProfileId));
      try
        if LJudge.Identity <> AJob.FrozenDigest then
        begin
          raise EReadError.Create(
            'Frozen Themis profile digest does not match job metadata');
        end;
        LearnThemis(ASourcePath, AJob.Bytes, LJudge, AJob.Bits,
          GraphPath(AJob.GraphId), LStats, nil, AWorker.ReportProgress);
      finally
        LJudge.Free;
      end;
      AJob.Stats := LStats;
    end;
    AJob.ProgressDone := AJob.Bytes;
    AJob.Status := tasSucceeded;
    AJob.Phase := 'completed';
    AJob.FinishedUtc := NowUtc;
  except
    on LException: Exception do
    begin
      AJob.Status := tasFailed;
      AJob.Phase := 'failed';
      AJob.ErrorMessage := LException.Message;
      AJob.FinishedUtc := NowUtc;
    end;
  end;
  FLock.Acquire;
  try
    SaveJob(AJob);
  finally
    FLock.Release;
  end;
  if FileExists(ASourcePath) then
  begin
    SysUtils.DeleteFile(ASourcePath);
  end;
end;

procedure TThemisAdminManager.ReapWorkers;
var
  LIndex: Integer;
  LKeep: Integer;
begin
  LKeep := 0;
  for LIndex := 0 to High(FWorkers) do
  begin
    if FWorkers[LIndex].Finished then
    begin
      FWorkers[LIndex].WaitFor;
      FWorkers[LIndex].Free;
    end
    else
    begin
      FWorkers[LKeep] := FWorkers[LIndex];
      Inc(LKeep);
    end;
  end;
  SetLength(FWorkers, LKeep);
end;

function Signature(const AKind, AModelId, ACollectionId, AContributionId,
  AContentId, AProfileId: String; const ABytes: Int64;
  const AParameter: Integer; const AExamples: Boolean = False): String;
begin
  Result := AKind + '|' + AModelId + '|' + ACollectionId + '|' +
    AContributionId + '|' + AContentId + '|' + AProfileId + '|' +
    IntToStr(ABytes) + '|' + IntToStr(AParameter) + '|' +
    IntToStr(Ord(AExamples));
end;

function TThemisAdminManager.StartPretrain(const ARequestId, AModelId,
  ACollectionId, AContributionId, AContentId: String; const ASource: TBytes;
  const ABytes: Int64; const APairs: Integer; const AExamples: Boolean;
  out AJob: TThemisAdminJob;
  out AConflict, AError: String): Boolean;
var
  LExisting: TThemisAdminJob;
  LWorker: TThemisAdminWorker;
begin
  Result := False;
  AConflict := '';
  AError := '';
  FLock.Acquire;
  try
    ReapWorkers;
    AJob := Default(TThemisAdminJob);
    AJob.Signature := Signature('pretrain', AModelId, ACollectionId,
      AContributionId, AContentId, '', ABytes, APairs, AExamples);
    if FindRequest(ARequestId, LExisting) then
    begin
      if LExisting.Signature = AJob.Signature then
      begin
        AJob := LExisting;
        Exit(True);
      end;
      AConflict := 'Request ID belongs to a different Themis operation';
      Exit;
    end;
    AJob.JobId := NewId('thj_');
    AJob.RequestId := ARequestId;
    AJob.Kind := takPretrain;
    AJob.ModelId := AModelId;
    AJob.CollectionId := ACollectionId;
    AJob.ContributionId := AContributionId;
    AJob.ContentId := AContentId;
    AJob.ProfileId := NewId('thp_');
    AJob.Status := tasQueued;
    AJob.Phase := 'queued';
    AJob.Bytes := ABytes;
    AJob.Pairs := APairs;
    AJob.Examples := AExamples;
    AJob.ProgressTotal := ABytes;
    AJob.CreatedUtc := NowUtc;
    StoreSource(SourcePath(AJob.JobId), ASource);
    SaveJob(AJob);
    LWorker := TThemisAdminWorker.Create(Self, AJob, SourcePath(AJob.JobId));
    SetLength(FWorkers, Length(FWorkers) + 1);
    FWorkers[High(FWorkers)] := LWorker;
    LWorker.Start;
    Result := True;
  finally
    FLock.Release;
  end;
end;

function TThemisAdminManager.StartLearn(const ARequestId, AModelId,
  ACollectionId, AContributionId, AContentId, AProfileId: String;
  const ASource: TBytes; const ABytes: Int64; const ABits: Integer;
  out AJob: TThemisAdminJob; out AConflict, AError: String): Boolean;
var
  LExisting: TThemisAdminJob;
  LProfile: TThemisAdminProfile;
  LWorker: TThemisAdminWorker;
begin
  Result := False;
  AConflict := '';
  AError := '';
  if not GetProfile(AProfileId, LProfile, AError) or
      (LProfile.ModelId <> AModelId) then
  begin
    AError := 'Frozen Themis profile was not found for this model';
    Exit;
  end;
  FLock.Acquire;
  try
    ReapWorkers;
    AJob := Default(TThemisAdminJob);
    AJob.Signature := Signature('learn', AModelId, ACollectionId,
      AContributionId, AContentId, AProfileId, ABytes, ABits);
    if FindRequest(ARequestId, LExisting) then
    begin
      if LExisting.Signature = AJob.Signature then
      begin
        AJob := LExisting;
        Exit(True);
      end;
      AConflict := 'Request ID belongs to a different Themis operation';
      Exit;
    end;
    AJob.JobId := NewId('thj_');
    AJob.RequestId := ARequestId;
    AJob.Kind := takLearn;
    AJob.ModelId := AModelId;
    AJob.CollectionId := ACollectionId;
    AJob.ContributionId := AContributionId;
    AJob.ContentId := AContentId;
    AJob.ProfileId := AProfileId;
    AJob.FrozenDigest := LProfile.FrozenDigest;
    AJob.GraphId := NewId('thg_');
    AJob.Status := tasQueued;
    AJob.Phase := 'queued';
    AJob.Bytes := ABytes;
    AJob.Bits := ABits;
    AJob.ProgressTotal := ABytes;
    AJob.CreatedUtc := NowUtc;
    StoreSource(SourcePath(AJob.JobId), ASource);
    SaveJob(AJob);
    LWorker := TThemisAdminWorker.Create(Self, AJob, SourcePath(AJob.JobId));
    SetLength(FWorkers, Length(FWorkers) + 1);
    FWorkers[High(FWorkers)] := LWorker;
    LWorker.Start;
    Result := True;
  finally
    FLock.Release;
  end;
end;

function TThemisAdminManager.GetProfile(const AProfileId: String;
  out AProfile: TThemisAdminProfile; out AError: String): Boolean;
var
  LIndex: Integer;
  LJudge: TThemis;
  LList: TStringList;
  LWeight: TThemisWeight;
begin
  AProfile := Default(TThemisAdminProfile);
  AError := '';
  if not FileExists(ProfilePath(AProfileId)) or
      not FileExists(ProfileMetaPath(AProfileId)) then
  begin
    AError := 'Themis profile not found';
    Exit(False);
  end;
  LList := TStringList.Create;
  try
    LList.LoadFromFile(ProfileMetaPath(AProfileId));
    if LList.Values['format'] <> 'MUSE-THEMIS-PROFILE-1' then
    begin
      AError := 'Themis profile metadata is damaged';
      Exit(False);
    end;
    AProfile.ProfileId := LList.Values['profile_id'];
    AProfile.FrozenDigest := LList.Values['frozen_digest'];
    if (AProfile.ProfileId <> AProfileId) or
        (AProfile.FrozenDigest = '') then
    begin
      AError := 'Themis profile metadata identity is damaged';
      Exit(False);
    end;
    AProfile.ModelId := LList.Values['model_id'];
    AProfile.SourceContentId := LList.Values['source_content_id'];
    AProfile.Stats.SourceHash := LList.Values['source_hash'];
    AProfile.Stats.Wins := Val64(LList, 'wins');
    AProfile.Stats.Ties := Val64(LList, 'ties');
    AProfile.Stats.Trials := Val64(LList, 'trials');
    AProfile.Stats.HeldWins := Val64(LList, 'held_wins');
    AProfile.Stats.HeldTies := Val64(LList, 'held_ties');
    AProfile.Stats.HeldTrials := Val64(LList, 'held_trials');
  finally
    LList.Free;
  end;
  LJudge := TThemis.Load(ProfilePath(AProfileId));
  try
    if LJudge.Identity <> AProfile.FrozenDigest then
    begin
      AError := 'Themis profile digest does not match its metadata';
      Exit(False);
    end;
    AProfile.Updates := LJudge.Updates;
    SetLength(AProfile.Weights, LJudge.Count);
    for LIndex := 0 to LJudge.Count - 1 do
    begin
      LWeight := LJudge.Weight(LIndex);
      AProfile.Weights[LIndex].Id := ThemisId(LIndex);
      AProfile.Weights[LIndex].Count := LWeight.Count;
      AProfile.Weights[LIndex].Center := LWeight.Center;
      AProfile.Weights[LIndex].Weight := LWeight.Weight;
    end;
    Result := True;
  finally
    LJudge.Free;
  end;
end;

end.
