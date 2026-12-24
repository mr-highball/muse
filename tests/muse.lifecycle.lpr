(*
Copyright (c) 2026 mr-highball
SPDX-License-Identifier: LicenseRef-Muse-NC-1.0
Muse - noncommercial research and use with attribution.
Commercial use requires written permission. See LICENSE and NOTICE.md.
*)
program MuseLifecycle;

{$mode delphi}
{$H+}

uses
  {$IFDEF UNIX}
  cthreads,
  {$ENDIF}
  Classes,
  Process,
  SysUtils,
  argo.hash,
  argo.store,
  muse.clouds,
  muse.learning,
  muse.evaluation,
  muse.generation,
  muse.lifecycle.lock,
  muse.model,
  muse.revisions,
  muse.revisions.argo,
  muse.revisions.learning;

type
  TTestBuildControl = class(TInterfacedObject, IRevisionBuildControl)
  private
    FCancelled: Boolean;
    FReports: Integer;
  public
    function Cancelled: Boolean;
    procedure Report(const APhase: String; const ADone, ATotal: Int64);
    property IsCancelled: Boolean read FCancelled write FCancelled;
    property Reports: Integer read FReports;
  end;

  TCrashArtifacts = class(TArgoRevisionArtifacts)
  public
    function WriteModel(const ARoot, AModelId, ARevisionId: String;
      const AIslands: TMuseIslands; out AError: String): Boolean; overload; override;
  end;

  TCloudTestBuilder = class(TRevisionBuilder)
  private
    FEmitClouds: Boolean;
    FExtraCloud: Boolean;
  public
    constructor Create(const AEmitClouds: Boolean;
      const AExtraCloud: Boolean = False);
    function Fingerprint: String; override;
    function Build(const ASources: TRevisionSources; const AMode: TStageMode;
      const AControl: IRevisionBuildControl; out AIslands: TMuseIslands;
      out AStats: TRevisionBuildStats; out AError: String): Boolean; override;
    function BuildModel(const ASources: TRevisionSources;
      const AMode: TStageMode; const AControl: IRevisionBuildControl;
      out AModel: TMuseModel; out AStats: TRevisionBuildStats;
      out AError: String): Boolean; override;
  end;

  TIslandOnlyArtifacts = class(TRevisionArtifacts)
  public
    function WriteModel(const ARoot, AModelId, ARevisionId: String;
      const AIslands: TMuseIslands; out AError: String): Boolean; overload; override;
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
  end;

procedure Check(const ACondition: Boolean; const AMessage: String);
begin
  if not ACondition then
  begin
    raise Exception.Create(AMessage);
  end;
end;

function TTestBuildControl.Cancelled: Boolean;
begin
  Result := FCancelled;
end;

procedure TTestBuildControl.Report(const APhase: String;
  const ADone, ATotal: Int64);
begin
  Check(APhase <> '', 'Build progress phase was empty');
  Check((ADone >= 0) and (ATotal >= 0), 'Build progress was negative');
  Inc(FReports);
end;

function TCrashArtifacts.WriteModel(const ARoot, AModelId,
  ARevisionId: String; const AIslands: TMuseIslands; out AError: String): Boolean;
begin
  Result := inherited WriteModel(ARoot, AModelId, ARevisionId, AIslands, AError);
  if Result then
  begin
    Halt(97);
  end;
end;

constructor TCloudTestBuilder.Create(const AEmitClouds: Boolean;
  const AExtraCloud: Boolean);
begin
  inherited Create;
  FEmitClouds := AEmitClouds;
  FExtraCloud := AExtraCloud;
end;

function TCloudTestBuilder.Fingerprint: String;
begin
  if not FEmitClouds then
  begin
    Result := 'synthetic.clouds.v0:off';
  end
  else if FExtraCloud then
  begin
    Result := 'synthetic.clouds.v1:extra';
  end
  else
  begin
    Result := 'synthetic.clouds.v1:on';
  end;
end;

function TCloudTestBuilder.Build(const ASources: TRevisionSources;
  const AMode: TStageMode; const AControl: IRevisionBuildControl;
  out AIslands: TMuseIslands; out AStats: TRevisionBuildStats;
  out AError: String): Boolean;
begin
  AIslands := nil;
  AStats := Default(TRevisionBuildStats);
  AError := '';
  SetLength(AIslands, 2);
  AIslands[0].Id := 1;
  SetLength(AIslands[0].Spans, 1);
  AIslands[0].Spans[0] := 'cr';
  AIslands[1].Id := 2;
  SetLength(AIslands[1].Spans, 1);
  AIslands[1].Spans[0] := 'wings';
  AStats.SourceCount := Length(ASources);
  AStats.LearnedSourceCount := Length(ASources);
  AStats.IslandCount := 2;
  AStats.LinkCount := 0;
  Result := True;
end;

function TCloudTestBuilder.BuildModel(const ASources: TRevisionSources;
  const AMode: TStageMode; const AControl: IRevisionBuildControl;
  out AModel: TMuseModel; out AStats: TRevisionBuildStats;
  out AError: String): Boolean;
begin
  AModel := Default(TMuseModel);
  Result := Build(ASources, AMode, AControl, AModel.Islands, AStats, AError);
  if (not Result) or (not FEmitClouds) then
  begin
    Exit;
  end;
  SetLength(AModel.Clouds, 2);
  AModel.Clouds[0].Id := 1;
  AModel.Clouds[0].Level := 1;
  AModel.Clouds[0].Kind := ckSequence;
  if FExtraCloud then
  begin
    AModel.Clouds[0].Sequence := 'crane-extra';
  end
  else
  begin
    AModel.Clouds[0].Sequence := 'crane';
  end;
  AModel.Clouds[0].Support := 6;
  AModel.Clouds[0].DescriptionGain := 55;
  SetLength(AModel.Clouds[0].Members, 1);
  AModel.Clouds[0].Members[0].Span := 'cr';
  AModel.Clouds[0].Members[0].IslandId := 1;
  AModel.Clouds[0].Members[0].Ordinal := 0;
  AModel.Clouds[0].Members[0].Support := 6;
  AModel.Clouds[0].Members[0].Trials := 7;
  AModel.Clouds[0].Members[0].Weight := 850000;
  SetLength(AModel.Clouds[0].Links, 1);
  AModel.Clouds[0].Links[0].ConditionCloud := 2;
  AModel.Clouds[0].Links[0].TargetCloud := 2;
  AModel.Clouds[0].Links[0].TargetIsland := 2;
  AModel.Clouds[0].Links[0].TargetSpan := 'wings';
  AModel.Clouds[0].Links[0].Scope := clsPrompt;
  AModel.Clouds[0].Links[0].Support := 5;
  AModel.Clouds[0].Links[0].Conflict := 1;
  AModel.Clouds[0].Links[0].Trials := 6;
  AModel.Clouds[0].Links[0].MinDistance := 1;
  AModel.Clouds[0].Links[0].MaxDistance := 10;
  AModel.Clouds[0].Links[0].Weight := 833333;
  AModel.Clouds[0].Links[0].Hard := True;

  AModel.Clouds[1].Id := 2;
  AModel.Clouds[1].Level := 1;
  AModel.Clouds[1].Kind := ckContext;
  AModel.Clouds[1].Sequence := '';
  AModel.Clouds[1].Support := 4;
  AModel.Clouds[1].DescriptionGain := 12;
  SetLength(AModel.Clouds[1].Members, 1);
  AModel.Clouds[1].Members[0].Span := 'wings';
  AModel.Clouds[1].Members[0].IslandId := 2;
  AModel.Clouds[1].Members[0].Ordinal := -1;
  AModel.Clouds[1].Members[0].Support := 4;
  AModel.Clouds[1].Members[0].Trials := 5;
  AModel.Clouds[1].Members[0].Weight := 800000;
  SetLength(AModel.Clouds[1].Links, 1);
  AModel.Clouds[1].Links[0].TargetCloud := 1;
  AModel.Clouds[1].Links[0].Scope := clsHistory;
  AModel.Clouds[1].Links[0].Support := 3;
  AModel.Clouds[1].Links[0].Trials := 4;
  AModel.Clouds[1].Links[0].MinDistance := 0;
  AModel.Clouds[1].Links[0].MaxDistance := 8;
  AModel.Clouds[1].Links[0].Weight := 750000;

  AStats.CloudCount := 2;
  AStats.CloudLinkCount := 2;
  AStats.PrunedClouds := 3;
  AStats.PrunedCloudLinks := 5;
  AStats.SelectedBytes := 1088;
  AStats.ProcessedBytes := 1024;
  AStats.OmittedBytes := 64;
  AStats.SampledBytes := 128;
  AStats.TruncatedStages := 1;
end;

function TIslandOnlyArtifacts.WriteModel(const ARoot, AModelId,
  ARevisionId: String; const AIslands: TMuseIslands;
  out AError: String): Boolean;
begin
  Result := TArgoWriter.WriteModel(ARoot, AModelId, ARevisionId, AIslands,
    AError);
end;

function TIslandOnlyArtifacts.RevisionExists(const ARoot,
  ARevisionId: String): Boolean;
begin
  Result := TArgoWriter.RevisionExists(ARoot, ARevisionId);
end;

function TIslandOnlyArtifacts.ValidateRevision(const ARoot,
  ARevisionId: String; out AError: String): Boolean;
begin
  AError := '';
  Result := True;
end;

function TIslandOnlyArtifacts.RemoveRevision(const ARoot,
  ARevisionId: String; out AError: String): Boolean;
begin
  Result := TArgoWriter.RemoveRevision(ARoot, ARevisionId, AError);
end;

function TIslandOnlyArtifacts.ListRevisions(const ARoot: String;
  out ARevisionIds: TStringArray; out AError: String): Boolean;
begin
  ARevisionIds := nil;
  AError := '';
  Result := True;
end;

function TIslandOnlyArtifacts.CollectUnreferenced(const ARoot: String;
  const ARetainedRevisionIds: array of String; out ARemoved: Integer;
  out AError: String): Boolean;
begin
  Result := TArgoWriter.CollectUnreferencedArtifacts(ARoot,
    ARetainedRevisionIds, ARemoved, AError);
end;

function RawBytes(const AValue: RawByteString): TBytes;
begin
  Result := nil;
  SetLength(Result, Length(AValue));
  if Length(Result) > 0 then
  begin
    Move(AValue[1], Result[0], Length(Result));
  end;
end;

function Source(const AContributionId: String;
  const AValue: RawByteString): TRevisionSource;
begin
  Result := Default(TRevisionSource);
  Result.ContributionId := AContributionId;
  Result.Bytes := RawBytes(AValue);
end;

function Request(const ARevisionId, ABase, AExpected: String;
  const AMode: TStageMode): TStageRequest;
begin
  Result := Default(TStageRequest);
  Result.ModelId := 'muse-test';
  Result.RevisionId := ARevisionId;
  Result.BaseRevisionId := ABase;
  Result.ExpectedDefaultRevision := AExpected;
  Result.Mode := AMode;
  Result.ActorId := 'tester';
end;

function NewBuilder(const APruned: Boolean = False): TLearningRevisionBuilder;
var
  LLimits: TLearningLimits;
begin
  LLimits := DefaultLearningLimits;
  LLimits.MaxSpan := 3;
  LLimits.MaxDistance := 3;
  LLimits.MaxProvenance := 4;
  if APruned then
  begin
    LLimits.MaxEvidence := 2;
    LLimits.MaxLinks := 2;
  end;
  Result := TLearningRevisionBuilder.Create(LLimits);
end;

function LearnValues(const AValues: array of RawByteString;
  const AMaxSpan, AMaxDistance: Integer): TMuseIslands;
var
  LBuilder: TLearningRevisionBuilder;
  LError: String;
  LIndex: Integer;
  LLimits: TLearningLimits;
  LSources: TRevisionSources;
  LStats: TRevisionBuildStats;
begin
  LLimits := DefaultLearningLimits;
  LLimits.MaxSpan := AMaxSpan;
  LLimits.MaxDistance := AMaxDistance;
  LBuilder := TLearningRevisionBuilder.Create(LLimits);
  try
    SetLength(LSources, Length(AValues));
    for LIndex := 0 to High(AValues) do
    begin
      LSources[LIndex] := Source('source-' + IntToStr(LIndex), AValues[LIndex]);
    end;
    Check(LBuilder.Build(LSources, smRebuild, nil, Result, LStats, LError),
      'Direct lifecycle learning failed: ' + LError);
  finally
    LBuilder.Free;
  end;
end;

procedure CheckRankingRegressions;
var
  LCandidates: TMuseSpans;
  LCrane: TMuseIslands;
  LFirst: TMuseIslands;
  LFirstRanking: TRanking;
  LSecond: TMuseIslands;
  LSecondRanking: TRanking;
begin
  SetLength(LCandidates, 2);
  LCandidates[0] := 'wings';
  LCandidates[1] := 'lifted';
  LCrane := LearnValues(['crane marsh wings', 'crane beam lifted'], 3, 3);
  LFirstRanking := RankCandidates(LCrane, 'crane marsh ', [], LCandidates);
  Check(LFirstRanking.Winner = 0,
    'crane regression did not select the learned marsh continuation');

  LCandidates[0] := 'X';
  LCandidates[1] := 'X!';
  LFirst := LearnValues(['A1PX', 'B1PX!'], 1, 4);
  LSecond := LearnValues(['B1PX!', 'A1PX'], 1, 4);
  LFirstRanking := RankCandidates(LFirst, 'ABP', [], LCandidates);
  LSecondRanking := RankCandidates(LSecond, 'ABP', [], LCandidates);
  Check((LFirstRanking.Winner = LSecondRanking.Winner) and
    (Abs(LFirstRanking.Scores[0] - LSecondRanking.Scores[0]) < 0.000001) and
    (Abs(LFirstRanking.Scores[1] - LSecondRanking.Scores[1]) < 0.000001),
    'P-L4 source multiset order changed exact model ranking');
end;

procedure CheckBuilderCacheControls;
var
  LBuilder: TLearningRevisionBuilder;
  LIslands: TMuseIslands;
  LError: String;
  LFirstLimits: TLearningLimits;
  LFirstFingerprint: String;
  LSecondBuilder: TLearningRevisionBuilder;
  LAdaptiveBuilder: TLearningRevisionBuilder;
  LSecondLimits: TLearningLimits;
  LSources: TRevisionSources;
  LStats: TRevisionBuildStats;
begin
  LFirstLimits := DefaultLearningLimits;
  LFirstLimits.Workers := 1;
  LSecondLimits := LFirstLimits;
  LSecondLimits.Workers := 2;
  LBuilder := TLearningRevisionBuilder.Create(LFirstLimits);
  LSecondBuilder := TLearningRevisionBuilder.Create(LSecondLimits);
  LSecondLimits.MaxEvidence := 8;
  LSecondLimits.MaxLinks := 8;
  LAdaptiveBuilder := TLearningRevisionBuilder.Create(LSecondLimits);
  try
    LFirstFingerprint := LBuilder.Fingerprint;
    Check(Pos(LearningVersion + ':', LFirstFingerprint) = 1,
      'Learning fingerprint did not use ' + LearningVersion + ' identity');
    Check(LSecondBuilder.Fingerprint = LFirstFingerprint,
      'Performance-only worker count changed the semantic fingerprint');
    SetLength(LSources, 1);
    LSources[0] := Source('cache-source', 'AAAA');
    LSources[0].ContentId := 'caller-content-id';
    Check(LBuilder.Build(LSources, smRebuild, nil, LIslands, LStats, LError),
      'Could not prepare cache identity control: ' + LError);
    LSources[0].Bytes := RawBytes('BBBB');
    Check(LBuilder.Build(LSources, smIncremental, nil, LIslands, LStats,
      LError), 'Could not run cache identity control: ' + LError);
    Check(LStats.ReusedSourceCount = 0,
      'Builder cache trusted caller ContentId over changed bytes');
    SetLength(LSources, 1);
    LSources[0] := Source('adaptive-source',
      RawByteString(StringOfChar('a', 2200) + StringOfChar('b', 200)));
    Check(LAdaptiveBuilder.Build(LSources, smRebuild, nil, LIslands, LStats,
      LError), 'Could not prepare adaptive cache control: ' + LError);
    SetLength(LSources, 2);
    LSources[1] := Source('adaptive-suffix', 'suffix');
    Check(LAdaptiveBuilder.Build(LSources, smIncremental, nil, LIslands,
      LStats, LError), 'Could not run adaptive cache control: ' + LError);
    Check(LStats.ReusedSourceCount = 0,
      'Adaptive learning result was reused as exact sufficient statistics');
  finally
    LAdaptiveBuilder.Free;
    LSecondBuilder.Free;
    LBuilder.Free;
  end;
end;

function ModelRoot(const ARoot, AModelId: String): String;
begin
  Result := IncludeTrailingPathDelimiter(ARoot) + 'models' + PathDelim + AModelId;
end;

function LeasePath(const ARoot, AModelId: String): String;
begin
  Result := IncludeTrailingPathDelimiter(ModelRoot(ARoot, AModelId)) +
    'lifecycle' + PathDelim + 'writer.lease';
end;

function ManifestPath(const ARoot, AModelId, ARevisionId: String): String;
begin
  Result := IncludeTrailingPathDelimiter(ModelRoot(ARoot, AModelId)) +
    'revisions' + PathDelim + ARevisionId + PathDelim + 'manifest.argo';
end;

function SourceFilePath(const ARoot, AModelId, AContentId: String): String;
begin
  Result := NativePath(IncludeTrailingPathDelimiter(ModelRoot(ARoot, AModelId)) +
    'lifecycle' + PathDelim + 'sources' + PathDelim + AContentId + '.source');
end;

procedure ReplaceWithDamage(const APath: String);
var
  LStream: TFileStream;
begin
  LStream := TFileStream.Create(APath, fmCreate);
  try
    LStream.WriteByte($a5);
    Check(FileFlush(LStream.Handle), 'Could not flush damaged source fixture');
  finally
    LStream.Free;
  end;
end;

procedure CorruptFirstByte(const APath: String);
var
  LByte: Byte;
  LStream: TFileStream;
begin
  LStream := TFileStream.Create(APath, fmOpenReadWrite or fmShareDenyWrite);
  try
    Check(LStream.Size > 0, 'Cannot corrupt an empty manifest');
    LStream.ReadBuffer(LByte, SizeOf(LByte));
    LByte := LByte xor $ff;
    LStream.Position := 0;
    LStream.WriteBuffer(LByte, SizeOf(LByte));
  finally
    LStream.Free;
  end;
end;

procedure SaveResult(const APath, AValue: String);
var
  LLines: TStringList;
begin
  LLines := TStringList.Create;
  try
    LLines.Add(AValue);
    LLines.SaveToFile(APath, TEncoding.UTF8);
  finally
    LLines.Free;
  end;
end;

procedure ChildHoldLock(const ALockPath, ASignalPath: String);
var
  LLease: TLifecycleLease;
  LError: String;
begin
  Check(TryAcquireLifecycleLease(ALockPath, LLease, LError), LError);
  try
    SaveResult(ASignalPath, 'ready');
    Sleep(30000);
  finally
    LLease.Free;
  end;
end;

procedure ChildPublish(const ARoot, ARevision, AExpected,
  AResultPath: String);
var
  LArtifacts: TArgoRevisionArtifacts;
  LBuilder: TLearningRevisionBuilder;
  LManager: TRevisionManager;
  LReceipt: TPublicationReceipt;
begin
  LBuilder := NewBuilder;
  LArtifacts := TArgoRevisionArtifacts.Create;
  LManager := TRevisionManager.Create(ARoot, 'muse-test', LBuilder, LArtifacts);
  try
    if LManager.Publish(ARevision, AExpected, LReceipt, 'publisher') then
    begin
      SaveResult(AResultPath, 'ok|' + IntToStr(Ord(LReceipt.Status)));
    end
    else
    begin
      SaveResult(AResultPath, 'no|' + IntToStr(Ord(LReceipt.Status)));
    end;
  finally
    LManager.Free;
    LArtifacts.Free;
    LBuilder.Free;
  end;
end;

procedure ChildCrashStage(const ARoot: String);
var
  LArtifacts: TCrashArtifacts;
  LBuilder: TLearningRevisionBuilder;
  LManager: TRevisionManager;
  LReceipt: TStageReceipt;
  LSources: TRevisionSources;
begin
  LBuilder := NewBuilder;
  LArtifacts := TCrashArtifacts.Create;
  LManager := TRevisionManager.Create(ARoot, 'muse-test', LBuilder, LArtifacts);
  try
    SetLength(LSources, 1);
    LSources[0] := Source('crash-source', 'crane crash recovery');
    LManager.Stage(Request('crash-v', 'v1', 'v1', smIncremental),
      LSources, LReceipt);
    Halt(98);
  finally
    LManager.Free;
    LArtifacts.Free;
    LBuilder.Free;
  end;
end;

function StartChild(const AArguments: array of String): TProcess;
var
  LArgument: String;
begin
  Result := TProcess.Create(nil);
  Result.Executable := ParamStr(0);
  for LArgument in AArguments do
  begin
    Result.Parameters.Add(LArgument);
  end;
  Result.Options := [];
  Result.Execute;
end;

procedure WaitForFile(const APath: String);
var
  LDeadline: QWord;
begin
  LDeadline := GetTickCount64 + 10000;
  while not FileExists(APath) do
  begin
    Check(GetTickCount64 < LDeadline, 'Timed out waiting for child process');
    Sleep(10);
  end;
end;

function ReadFirstLine(const APath: String): String;
var
  LLines: TStringList;
begin
  LLines := TStringList.Create;
  try
    LLines.LoadFromFile(APath, TEncoding.UTF8);
    Check(LLines.Count > 0, 'Child result was empty');
    Result := LLines[0];
  finally
    LLines.Free;
  end;
end;

procedure WaitChild(const AProcess: TProcess);
var
  LDeadline: QWord;
begin
  LDeadline := GetTickCount64 + 20000;
  while AProcess.Running do
  begin
    Check(GetTickCount64 < LDeadline, 'Child process did not finish');
    Sleep(10);
  end;
end;

procedure CheckConsolidatedRevision(const ARoot: String);
const
  CValues: array[0..11] of RawByteString = ('AB', 'AB', 'CD', 'CD', 'EF', 'EF',
    'ABCD', 'ABCD', 'ABCD', 'ABCD', 'ABCD', 'ABCD');
var
  LBuilder: TLearningRevisionBuilder;
  LLimits: TLearningLimits;
  LManager: TRevisionManager;
  LArtifacts: TArgoRevisionArtifacts;
  LBefore: TArgoStore;
  LAfter: TArgoStore;
  LReceipt: TStageReceipt;
  LPublish: TPublicationReceipt;
  LSources: TRevisionSources;
  LReversed: TRevisionSources;
  LObjects: TArgoArtifactReferences;
  LClean: TArgoArtifactReferences;
  LOldReply: TReplyGraph;
  LNewReply: TReplyGraph;
  LError: String;
  LIndex: Integer;
begin
  LLimits := DefaultLearningLimits;
  LLimits.MaxSpan := 1;
  LLimits.MaxDistance := 4;
  LBuilder := TLearningRevisionBuilder.Create(LLimits);
  LArtifacts := TArgoRevisionArtifacts.Create;
  LManager := TRevisionManager.Create(ARoot, 'muse-test', LBuilder, LArtifacts);
  try
    SetLength(LSources, Length(CValues));
    SetLength(LReversed, Length(CValues));
    for LIndex := 0 to High(CValues) do
    begin
      LSources[LIndex] := Source('example-' + IntToStr(LIndex), CValues[LIndex]);
      LReversed[High(CValues) - LIndex] := LSources[LIndex];
    end;
    Check(LManager.Stage(Request('pairs', '', '', smRebuild), Copy(LSources, 0, 6),
      LReceipt), 'Could not stage pairs');
    Check(LManager.Publish('pairs', '', LPublish, 'tester'), 'Could not publish pairs');
    LBefore := TArgoStore.Create(LManager.ModelRoot, 'pairs', 8);
    try
      Check(LManager.Stage(Request('union', 'pairs', 'pairs', smIncremental),
        Copy(LSources, 6, 6), LReceipt), 'Could not stage reinforced links');
      Check(LManager.Stage(Request('clean', '', 'pairs', smRebuild), LReversed,
        LReceipt), 'Could not stage reversed reference');
      Check((TArgoWriter.ListRevisionObjects(LManager.ModelRoot, 'union', LObjects,
        LError) = rsReady) and (TArgoWriter.ListRevisionObjects(LManager.ModelRoot,
        'clean', LClean, LError) = rsReady) and (Length(LObjects) = Length(LClean))
        and (Length(LObjects) > 1), 'Failed to inspect exact rebuild');
      for LIndex := 0 to High(LObjects) do
      begin
        if LObjects[LIndex].Kind <> aokManifest then
        begin
          Check(LObjects[LIndex].Digest = LClean[LIndex].Digest,
            'Reversed rebuild changed the canonical object set');
        end;
      end;
      Check(LManager.Publish('union', 'pairs', LPublish, 'tester'),
        'Could not publish consolidated model');
      LAfter := TArgoStore.Create(LManager.ModelRoot, 'union', 8);
      try
        Check((LBefore.IslandCount = 3) and (LAfter.IslandCount = 2),
          'Incremental update changed the wrong community count');
        LOldReply := Generate(LBefore, 'A', nil, DefaultGenerationOptions);
        LNewReply := Generate(LAfter, 'A', nil, DefaultGenerationOptions);
        Check((LOldReply.Output = 'B') and (LNewReply.Output = 'BCD') and
          (LOldReply.Reason = grComplete) and (LNewReply.Reason = grComplete),
          'Pinned generation lost either the old or the reinforced path');
        WriteLn('pinned groups=3->2 replies=', LOldReply.Output, '->', LNewReply.Output);
      finally
        LAfter.Free;
      end;
    finally
      LBefore.Free;
    end;
  finally
    LManager.Free;
    LArtifacts.Free;
    LBuilder.Free;
  end;
end;

procedure RunLifecycle(const ARoot: String);
var
  LArtifacts: TArgoRevisionArtifacts;
  LBuilder: TLearningRevisionBuilder;
  LOtherBuilder: TLearningRevisionBuilder;
  LManager: TRevisionManager;
  LOtherManager: TRevisionManager;
  LRequest: TStageRequest;
  LReceipt: TStageReceipt;
  LRetry: TStageReceipt;
  LPublication: TPublicationReceipt;
  LCollection: TCollectionReceipt;
  LSources: TRevisionSources;
  LSelection: TRevisionSources;
  LInfos: TRevisionInfos;
  LRetentions: TRetentionInfos;
  LAudit: TAuditEntries;
  LError: String;
  LReader: TArgoStore;
  LReferenceReader: TArgoStore;
  LIsland: TMuseIsland;
  LHold: TProcess;
  LFirst: TProcess;
  LSecond: TProcess;
  LCrash: TProcess;
  LSignal: String;
  LFirstResult: String;
  LSecondResult: String;
  LFirstText: String;
  LSecondText: String;
  LDeletedSourcePath: String;
  LDamagedSourcePath: String;
  LIndex: Integer;
  LControlObject: TTestBuildControl;
  LControl: IRevisionBuildControl;
begin
  Check(not DirectoryExists(ARoot), 'Lifecycle state directory must be fresh');
  LBuilder := NewBuilder;
  LArtifacts := TArgoRevisionArtifacts.Create;
  LManager := TRevisionManager.Create(ARoot, 'muse-test', LBuilder, LArtifacts);
  try
    SetLength(LSources, 2);
    LSources[0] := Source('crane-marsh', 'crane marsh wings crane marsh flies');
    LSources[1] := Source('crane-beam', 'crane beam lifted crane beam holds');
    Check(LManager.Stage(Request('v1', '', '', smRebuild), LSources, LReceipt),
      'v1 stage failed: ' + LReceipt.Message);
    Check((LReceipt.Stats.SourceCount = 2) and
      (LReceipt.Stats.ObservationCount > 0) and (LReceipt.Stats.IslandCount > 0),
      'v1 receipt omitted effective build statistics');
    Check(LManager.Publish('v1', '', LPublication, 'tester'),
      'v1 publish failed: ' + LPublication.Message);

    LRequest := Request('v1', '', 'v1', smRebuild);
    Check(LManager.Stage(LRequest, LSources, LRetry) and
      (LRetry.Status = ssAlreadyStaged) and
      (LRetry.Stats.ObservationCount = LReceipt.Stats.ObservationCount),
      'idempotent retry did not return durable build statistics');

    SetLength(LSources, 1);
    LSources[0] := Source('reuse-source', 'crane reuse path');
    Check(LManager.Stage(Request('reuse-v', 'v1', 'v1', smIncremental),
      LSources, LRetry) and (LRetry.Stats.ReusedSourceCount = 2) and
      (LRetry.Stats.LearnedSourceCount = 1),
      'exact incremental build did not reuse cached base statistics');
    SetLength(LSources, 3);
    LSources[0] := Source('crane-marsh',
      'crane marsh wings crane marsh flies');
    LSources[1] := Source('crane-beam',
      'crane beam lifted crane beam holds');
    LSources[2] := Source('reuse-source', 'crane reuse path');
    Check(LManager.Stage(Request('reuse-clean', '', 'v1', smRebuild),
      LSources, LReceipt), 'clean reference stage failed: ' + LReceipt.Message);
    LReader := TArgoStore.Create(LManager.ModelRoot, 'reuse-v', 2);
    LReferenceReader := TArgoStore.Create(LManager.ModelRoot, 'reuse-clean', 2);
    try
      Check((LReader.FullValidation(LError) = rsReady) and
        (LReferenceReader.FullValidation(LError) = rsReady) and
        (LReader.IslandCount = LReferenceReader.IslandCount) and
        (LReader.LinkCount = LReferenceReader.LinkCount),
        'incremental merge diverged from its clean rebuild structure');
    finally
      LReferenceReader.Free;
      LReader.Free;
    end;

    LOtherBuilder := TLearningRevisionBuilder.Create(DefaultLearningLimits);
    LOtherManager := TRevisionManager.Create(ARoot, 'muse-test', LOtherBuilder,
      LArtifacts);
    try
      SetLength(LSources, 2);
      LSources[0] := Source('crane-marsh',
        'crane marsh wings crane marsh flies');
      LSources[1] := Source('crane-beam',
        'crane beam lifted crane beam holds');
      Check(not LOtherManager.Stage(LRequest, LSources, LRetry) and
        (LRetry.Status = ssConflict),
        'retry with changed effective learning limits was accepted');
    finally
      LOtherManager.Free;
      LOtherBuilder.Free;
    end;

    LRequest := Request('bad-model', 'v1', 'v1', smIncremental);
    LRequest.ModelId := 'other-model';
    Check(not LManager.Stage(LRequest, [], LRetry) and
      (LRetry.Status = ssConflict), 'cross-model stage was accepted');
    SetLength(LSources, 1);
    LSources[0] := Source('bad-content', 'payload');
    LSources[0].ContentId := 'wrong';
    Check(not LManager.Stage(Request('bad-content-v', 'v1', 'v1',
      smIncremental), LSources, LRetry) and (LRetry.Status = ssConflict),
      'incorrect content identity was accepted');
    Check(not TArgoWriter.RevisionExists(LManager.ModelRoot, 'bad-content-v'),
      'content identity failure wrote an artifact');
    Check(not LManager.Stage(Request('unsafe.id', 'v1', 'v1', smIncremental),
      [], LRetry) and (LRetry.Status = ssInvalid),
      'non-canonical revision identifier was accepted');
    Check(not LManager.Retain('unsafe.id', rkBranch, 'owner', LError) and
      (LError <> ''), 'invalid retain identifier raised or lacked an error');
    Check(not LManager.Release('v1', rkBranch, 'unsafe.owner', LError) and
      (LError <> ''), 'invalid release identifier raised or lacked an error');

    LControlObject := TTestBuildControl.Create;
    LControl := LControlObject;
    LControlObject.IsCancelled := True;
    LRequest := Request('cancelled-v', 'v1', 'v1', smIncremental);
    LRequest.Control := LControl;
    Check(not LManager.Stage(LRequest, [], LRetry) and
      (LRetry.Status = ssCancelled), 'pre-build cancellation was ignored');
    Check(not TArgoWriter.RevisionExists(LManager.ModelRoot, 'cancelled-v'),
      'cancelled build became durable');
    LControlObject.IsCancelled := False;
    SetLength(LSources, 1);
    LSources[0] := Source('cancel-source', 'cancel observability');
    LRequest.RevisionId := 'observed-v';
    LRequest.CancelBeforeWrite := True;
    Check(not LManager.Stage(LRequest, LSources, LRetry) and
      (LRetry.Status = ssCancelled) and (LControlObject.Reports > 0),
      'progress was not observable before cancellation');
    LControl := nil;

    SetLength(LSources, 1);
    LSources[0] := Source('new-crane', 'crane marsh lifted crane flies');
    Check(LManager.Stage(Request('v2', 'v1', 'v1', smIncremental), LSources,
      LReceipt), 'v2 stage failed: ' + LReceipt.Message);
    Check(LManager.Stage(Request('v3', 'v1', 'v1', smIncremental), [],
      LReceipt), 'v3 stage failed: ' + LReceipt.Message);

    LSignal := ARoot + '-lock-ready';
    LHold := StartChild(['--hold-lock', LeasePath(ARoot, 'muse-test'), LSignal]);
    try
      WaitForFile(LSignal);
      Check(not LManager.Retain('v1', rkSavedChat, 'locked-owner', LError) and
        (Pos('busy', LowerCase(LError)) > 0), 'retain ignored writer lease');
      Check(not LManager.Collect(LCollection, LError) and
        (Pos('busy', LowerCase(LError)) > 0), 'collect ignored writer lease');
      LHold.Terminate(99);
      LHold.WaitOnExit;
      WaitChild(LHold);
    finally
      LHold.Free;
    end;
    Check(LManager.Retain('v1', rkSavedChat, 'crash-recovered', LError),
      'kernel lease did not recover after process death: ' + LError);
    Check(LManager.Release('v1', rkSavedChat, 'crash-recovered', LError), LError);

    LFirstResult := ARoot + '-publish-a';
    LSecondResult := ARoot + '-publish-b';
    LFirst := StartChild(['--publish', ARoot, 'v2', 'v1', LFirstResult]);
    LSecond := StartChild(['--publish', ARoot, 'v3', 'v1', LSecondResult]);
    try
      WaitChild(LFirst);
      WaitChild(LSecond);
    finally
      LFirst.Free;
      LSecond.Free;
    end;
    LFirstText := ReadFirstLine(LFirstResult);
    LSecondText := ReadFirstLine(LSecondResult);
    Check((Pos('ok|', LFirstText) = 1) xor (Pos('ok|', LSecondText) = 1),
      'two competing publishers did not produce exactly one winner');
    Check((LManager.DefaultRevision = 'v2') or
      (LManager.DefaultRevision = 'v3'), 'publisher winner was not durable');

    if LManager.DefaultRevision <> 'v1' then
    begin
      Check(LManager.Rollback('v1', LManager.DefaultRevision, LPublication,
        'tester'), 'rollback to v1 failed');
    end;

    LCrash := StartChild(['--crash-stage', ARoot]);
    try
      WaitChild(LCrash);
      Check(LCrash.ExitStatus = 97, 'crash fixture did not stop after manifest');
    finally
      LCrash.Free;
    end;
    SetLength(LSources, 1);
    LSources[0] := Source('crash-source', 'crane crash recovery');
    Check(LManager.Stage(Request('crash-v', 'v1', 'v1', smIncremental),
      LSources, LReceipt) and LReceipt.RecoveredPartialStage,
      'artifact-without-stage crash was not recovered');
    Check(TArgoWriter.RemoveRevision(LManager.ModelRoot, 'crash-v', LError),
      'Could not create stage-without-artifact fixture: ' + LError);
    Check(LManager.Stage(Request('crash-v', 'v1', 'v1', smIncremental),
      LSources, LReceipt) and LReceipt.RecoveredPartialStage,
      'stage-without-artifact crash was not recovered');

    SetLength(LSources, 1);
    LSources[0] := Source('damaged-source', 'damaged publication');
    Check(LManager.Stage(Request('damaged-v', 'v1', 'v1', smIncremental),
      LSources, LReceipt), 'damaged fixture could not stage');
    CorruptFirstByte(ManifestPath(ARoot, 'muse-test', 'damaged-v'));
    Check(not LManager.Publish('damaged-v', 'v1', LPublication, 'tester') and
      (LPublication.Status = psInvalidPublication) and
      (LManager.DefaultRevision = 'v1'),
      'invalid candidate displaced the prior usable default');

    Check(LManager.Retain('v1', rkBranch, 'branch-one', LError), LError);
    Check(LManager.ListRevisions(LInfos, LError) and (Length(LInfos) >= 4),
      'revision enumeration failed: ' + LError);
    Check(LManager.ListRetentions(LRetentions, LError) and
      (Length(LRetentions) = 1), 'retention enumeration failed');
    Check(LManager.ListAudit(LAudit, LError) and (Length(LAudit) >= 4),
      'audit enumeration failed');
    Check(LManager.Selection('v1', LSelection, LError) and
      (Length(LSelection) = 2), 'persisted source selection could not reopen');

    LReader := TArgoStore.Create(LManager.ModelRoot, 'v2', 2);
    try
      Check(LReader.OpenStatus = rsReady, 'pinned v2 reader did not open');
      Check(LManager.Collect(LCollection, LError), 'collection failed: ' + LError);
      Check(LCollection.RemovedSources > 0,
        'collection did not reclaim unreferenced source payloads');
      Check(TArgoWriter.RevisionExists(LManager.ModelRoot, 'v2'),
        'collection removed the namespace of a pinned revision');
      Check(LReader.ReadIsland(1, LIsland) = rsReady,
        'collection removed an object pinned by a live reader');
    finally
      LReader.Free;
    end;

    Check(LManager.Release('v1', rkBranch, 'branch-one', LError), LError);
    Check(LManager.Collect(LCollection, LError), LError);
    Check(not TArgoWriter.RevisionExists(LManager.ModelRoot, 'v2'),
      'released reader pin did not permit later collection');
    Check(TArgoWriter.RevisionExists(LManager.ModelRoot, 'v1'),
      'collection removed the published default');

    Check(LManager.Selection('v1', LSelection, LError),
      'Could not capture source identities for loss fixture: ' + LError);
    Check(Length(LSelection) = 2, 'Source loss fixture selection changed');
    LDeletedSourcePath := SourceFilePath(ARoot, 'muse-test',
      LSelection[0].ContentId);
    LDamagedSourcePath := SourceFilePath(ARoot, 'muse-test',
      LSelection[1].ContentId);
    SetLength(LSources, 1);
    LSources[0] := Source('raw-v2-source', 'raw source decoupling');
    Check(LManager.Stage(Request('raw-v2', 'v1', 'v1', smIncremental),
      LSources, LReceipt), 'Could not stage raw-v2: ' + LReceipt.Message);
    Check(LManager.Publish('raw-v2', 'v1', LPublication, 'tester'),
      'Could not publish raw-v2');
    LSources[0] := Source('child-source', 'base collected retry');
    Check(LManager.Stage(Request('orphan-child', 'raw-v2', 'raw-v2',
      smIncremental), LSources, LReceipt),
      'Could not stage child retry fixture: ' + LReceipt.Message);
    Check(LManager.Retain('orphan-child', rkLearningJob, 'retry-owner', LError),
      LError);
    Check(SysUtils.DeleteFile(LDeletedSourcePath),
      'Could not delete raw source fixture');
    ReplaceWithDamage(LDamagedSourcePath);
    Check(not LManager.Selection('v1', LSelection, LError) and
      (LError <> ''), 'Damaged raw source did not produce a selection error');
    LReader := TArgoStore.Create(LManager.ModelRoot, 'v1', 2);
    try
      Check(LReader.FullValidation(LError) = rsReady,
        'Raw source damage affected immutable Argo validation: ' + LError);
    finally
      LReader.Free;
    end;
    Check(LManager.Rollback('v1', 'raw-v2', LPublication, 'tester'),
      'Raw source loss blocked rollback: ' + LPublication.Message);
    Check(LManager.Publish('v1', 'v1', LPublication, 'tester') and
      (LPublication.Status = psAlreadyPublished),
      'Raw source loss blocked idempotent publish: ' + LPublication.Message);
    Check(LManager.ListAudit(LAudit, LError) and (Length(LAudit) > 0) and
      (LAudit[High(LAudit)].Operation = 'rollback') and
      (LAudit[High(LAudit)].Outcome = 'rolled-back'),
      'Rollback audit did not distinguish the operation');
    Check(LManager.ListRevisions(LInfos, LError),
      'Raw source loss blocked revision listing: ' + LError);
    Check(LManager.Collect(LCollection, LError),
      'Raw source loss blocked collection: ' + LError);
    Check(not TArgoWriter.RevisionExists(LManager.ModelRoot, 'raw-v2'),
      'Collection retained an unreferenced base revision');
    Check(LManager.Stage(Request('orphan-child', 'raw-v2', 'v1',
      smIncremental), LSources, LRetry) and
      (LRetry.Status = ssAlreadyStaged),
      'Idempotent retry required its collected base sources: ' + LRetry.Message);
    Check(not LManager.Stage(Request('orphan-child', 'raw-v2', 'v1',
      smIncremental), [], LRetry) and (LRetry.Status = ssConflict),
      'Empty incremental retry was accepted after base collection');
    Check(LManager.Release('orphan-child', rkLearningJob, 'retry-owner',
      LError), LError);
    Check(LManager.Collect(LCollection, LError),
      'Post-retry collection failed: ' + LError);

    LOtherBuilder := NewBuilder(True);
    LOtherManager := TRevisionManager.Create(ARoot, 'pruned-model',
      LOtherBuilder, LArtifacts);
    try
      SetLength(LSources, 2);
      LSources[0] := Source('prune-a', 'abcdefghijklmnopqrstuvwxyz');
      LSources[1] := Source('prune-b', 'zyxwvutsrqponmlkjihgfedcba');
      LRequest := Request('pruned-v1', '', '', smRebuild);
      LRequest.ModelId := 'pruned-model';
      Check(LOtherManager.Stage(LRequest, LSources, LReceipt),
        'bounded/pruned build was rejected: ' + LReceipt.Message);
      Check((LReceipt.Stats.PrunedEvidence > 0) or
        (LReceipt.Stats.PrunedLinks > 0), 'pruned build reported no pruning');
      Check(LOtherManager.Stage(LRequest, LSources, LRetry) and
        (LRetry.Stats.PrunedEvidence = LReceipt.Stats.PrunedEvidence) and
        (LRetry.Stats.PrunedLinks = LReceipt.Stats.PrunedLinks),
        'pruning statistics did not survive restart-safe retry');
    finally
      LOtherManager.Free;
      LOtherBuilder.Free;
    end;

    LOtherBuilder := NewBuilder;
    LOtherManager := TRevisionManager.Create(ARoot, 'other-model',
      LOtherBuilder, LArtifacts);
    try
      LRequest := Request('v1', '', '', smRebuild);
      LRequest.ModelId := 'other-model';
      SetLength(LSources, 1);
      LSources[0] := Source('other-source', 'independent island');
      Check(LOtherManager.Stage(LRequest, LSources, LReceipt),
        'second model stage failed');
      Check(LOtherManager.Publish('v1', '', LPublication, 'tester'),
        'second model publish failed');
      Check((LOtherManager.DefaultRevision = 'v1') and
        (LManager.DefaultRevision = 'v1'), 'model defaults were not isolated');
    finally
      LOtherManager.Free;
      LOtherBuilder.Free;
    end;

    for LIndex := 0 to High(LInfos) do
    begin
      Check(LInfos[LIndex].BuilderFingerprint <> '',
        'revision listing omitted its builder fingerprint');
    end;
  finally
    LManager.Free;
    LArtifacts.Free;
    LBuilder.Free;
  end;
end;

procedure CheckLongPaths(const ARoot: String);
var
  LArtifacts: TArgoRevisionArtifacts;
  LBuilder: TLearningRevisionBuilder;
  LInfos: TRevisionInfos;
  LManager: TRevisionManager;
  LModelId: String;
  LPublication: TPublicationReceipt;
  LReceipt: TStageReceipt;
  LRequest: TStageRequest;
  LRevisionId: String;
  LSources: TRevisionSources;
  LError: String;
begin
  Check(not DirectoryExists(ARoot), 'Long-path state directory must be fresh');
  LModelId := 'm' + StringOfChar('a', 127);
  LRevisionId := 'r' + StringOfChar('b', 127);
  LBuilder := NewBuilder;
  LArtifacts := TArgoRevisionArtifacts.Create;
  LManager := TRevisionManager.Create(ARoot, LModelId, LBuilder, LArtifacts);
  try
    SetLength(LSources, 1);
    LSources[0] := Source('long-path-source', 'long path payload');
    LRequest := Request(LRevisionId, '', '', smRebuild);
    LRequest.ModelId := LModelId;
    Check(LManager.Stage(LRequest, LSources, LReceipt),
      'Maximum identifier stage failed: ' + LReceipt.Message);
    Check(LManager.Publish(LRevisionId, '', LPublication, 'tester'),
      'Maximum identifier publish failed: ' + LPublication.Message);
    Check(LManager.ListRevisions(LInfos, LError) and
      (Length(LInfos) = 1) and (LInfos[0].RevisionId = LRevisionId),
      'Maximum identifier listing failed: ' + LError);
  finally
    LManager.Free;
    LArtifacts.Free;
    LBuilder.Free;
  end;
end;

function PriorVersionToken(const ACurrent, APreferredPrior,
  AFallbackPrior: String): String;
begin
  if ACurrent <> APreferredPrior then
  begin
    Result := APreferredPrior;
  end
  else
  begin
    Result := AFallbackPrior;
  end;
end;

procedure CheckIdentityAndCounters(const ARoot: String);
const
  CA: array[0..11] of Integer = (1, 3, 1, 4, 1, 6, 1, 2, 3, 1, 2, 4);
  CB: array[0..11] of Integer = (6, 4, 4, 3, 3, 2, 2, 1, 1, 1, 1, 1);
var
  LArtifacts: TArgoRevisionArtifacts;
  LBuilder: TLearningRevisionBuilder;
  LBytes: RawByteString;
  LCloudBuilder: TLearningRevisionBuilder;
  LCloudManager: TRevisionManager;
  LCloudOpts: TCloudLearnOptions;
  LCloudStageFile: String;
  LError: String;
  LFound: Boolean;
  LFoundCloud: Boolean;
  LIndex: Integer;
  LCount: Integer;
  LInfos: TRevisionInfos;
  LLegacyClouds: String;
  LLegacyLearner: String;
  LLimits: TLearningLimits;
  LLines: TStringList;
  LManager: TRevisionManager;
  LOriginalBuilder: String;
  LPublish: TPublicationReceipt;
  LReader: TArgoStore;
  LReceipt: TStageReceipt;
  LRetry: TStageReceipt;
  LRequest: TStageRequest;
  LSources: TRevisionSources;
  LStageFile: String;
begin
  Check(not DirectoryExists(ARoot), 'Identity state directory must be fresh');
  LBytes := StringOfChar('Z', 2500) + 'ABCZBACZ';
  for LIndex := 0 to 11 do
  begin
    for LCount := 1 + Ord(LIndex = 0) to CA[LIndex] do
    begin
      LBytes := LBytes + 'A' + AnsiChar(Ord('C') + LIndex) + 'Z';
    end;
    for LCount := 1 + Ord(LIndex = 0) to CB[LIndex] do
    begin
      LBytes := LBytes + 'B' + AnsiChar(Ord('C') + LIndex) + 'Z';
    end;
  end;
  LLimits := DefaultLearningLimits;
  LLimits.MaxSpan := 4;
  LLimits.MaxDistance := 2;
  LLimits.MaxEvidence := 32;
  LLimits.MaxLinks := 128;
  LLimits.Workers := 2;
  LBuilder := TLearningRevisionBuilder.Create(LLimits);
  LArtifacts := TArgoRevisionArtifacts.Create;
  LManager := TRevisionManager.Create(ARoot, 'muse-identity', LBuilder,
    LArtifacts);
  try
    SetLength(LSources, 1);
    LSources[0] := Source('identity-sample', LBytes);
    LRequest := Request('legacy-v51', '', '', smRebuild);
    LRequest.ModelId := 'muse-identity';
    Check(LManager.Stage(LRequest, LSources, LReceipt) and
      (LReceipt.Status = ssStaged) and LReceipt.Validated,
      'Could not stage adaptive identity fixture: ' + LReceipt.Message);
    Check(LReceipt.Stats.Adaptive and (LReceipt.Stats.WorkersUsed >= 1) and
      (LReceipt.Stats.InternalStops = 12) and (LReceipt.Stats.EvidenceBytes > 0),
      'Adaptive job counters were not propagated to TRevisionBuildStats');
    Check(LManager.Stage(LRequest, LSources, LRetry) and
      (LRetry.Status = ssAlreadyStaged) and
      (LRetry.Stats.Adaptive = LReceipt.Stats.Adaptive) and
      (LRetry.Stats.WorkersUsed = LReceipt.Stats.WorkersUsed) and
      (LRetry.Stats.InternalStops = LReceipt.Stats.InternalStops) and
      (LRetry.Stats.EvidenceBytes = LReceipt.Stats.EvidenceBytes),
      'Adaptive job counters did not survive stage metadata retry');
    Check(LManager.ListRevisions(LInfos, LError) and (Length(LInfos) = 1) and
      LInfos[0].Stats.Adaptive and
      (LInfos[0].Stats.WorkersUsed = LReceipt.Stats.WorkersUsed) and
      (LInfos[0].Stats.InternalStops = 12) and
      (LInfos[0].Stats.EvidenceBytes = LReceipt.Stats.EvidenceBytes),
      'Adaptive job counters were not exposed by ListRevisions');

    { Simulate a stage persisted by the prior muse.learn.v5.1 algorithm. }
    LStageFile := NativePath(IncludeTrailingPathDelimiter(LManager.ModelRoot) +
      'lifecycle' + PathDelim + 'legacy-v51.stage');
    LLines := TStringList.Create;
    try
      LLines.LoadFromFile(LStageFile, TEncoding.UTF8);
      Check(Pos(LearningVersion + ':', LLines.Values['builder']) = 1,
        'Stage builder fingerprint did not start with ' + LearningVersion);
      LLines.Values['builder'] := StringReplace(LLines.Values['builder'],
        LearningVersion + ':', 'muse.learn.v5.1:', []);
      LLines.SaveToFile(LStageFile, TEncoding.UTF8);
    finally
      LLines.Free;
    end;

    Check(not LManager.Stage(LRequest, LSources, LRetry) and
      (LRetry.Status = ssConflict),
      LearningVersion + ' retry reused a stage created with muse.learn.v5.1');
    LReader := TArgoStore.Create(LManager.ModelRoot, 'legacy-v51', 8);
    try
      Check((LReader.OpenStatus = rsReady) and
        (LReader.FullValidation(LError) = rsReady) and
        (LReader.IslandCount > 0),
        'Old muse.learn.v5.1 immutable revision stopped being readable: ' + LError);
    finally
      LReader.Free;
    end;
    Check(LManager.Publish('legacy-v51', '', LPublish, 'tester') and
      (LPublish.Status = psPublished),
      'Old muse.learn.v5.1 revision could not remain publishable');
    LRequest := Request('fresh-v60', '', 'legacy-v51', smRebuild);
    LRequest.ModelId := 'muse-identity';
    Check(LManager.Stage(LRequest, LSources, LRetry) and
      (LRetry.Status = ssStaged) and LRetry.Validated,
      'Explicit new revision ID failed under ' + LearningVersion + ': ' +
      LRetry.Message);
    Check(LManager.ListRevisions(LInfos, LError) and (Length(LInfos) = 2),
      'Could not list legacy and upgraded revisions: ' + LError);
    LFound := False;
    for LIndex := 0 to High(LInfos) do
    begin
      if (LInfos[LIndex].RevisionId = 'legacy-v51') and
        (Pos('muse.learn.v5.1:', LInfos[LIndex].BuilderFingerprint) = 1) then
      begin
        LFound := True;
      end;
    end;
    Check(LFound, 'Legacy v5.1 builder fingerprint was not preserved in listing');

    { Verify cloud-enabled stage rejects stale learner and cloud versions while
      keeping the immutable prior Argo revision readable and publishable. }
    LCloudOpts := DefaultCloudLearnOptions;
    LCloudOpts.Enabled := True;
    LCloudBuilder := TLearningRevisionBuilder.Create(LLimits, LCloudOpts);
    LCloudManager := TRevisionManager.Create(ARoot, 'muse-identity-clouds',
      LCloudBuilder, LArtifacts);
    try
      LRequest := Request('legacy-v60', '', '', smRebuild);
      LRequest.ModelId := 'muse-identity-clouds';
      Check(LCloudManager.Stage(LRequest, LSources, LReceipt) and
        (LReceipt.Status = ssStaged) and LReceipt.Validated,
        'Could not stage cloud identity fixture: ' + LReceipt.Message);
      LCloudStageFile := NativePath(
        IncludeTrailingPathDelimiter(LCloudManager.ModelRoot) + 'lifecycle' +
        PathDelim + 'legacy-v60.stage');
      LLegacyLearner := PriorVersionToken(LearningVersion,
        'muse.learn.v6.0', 'muse.learn.v5.2') + ':';
      LLegacyClouds := ':' + PriorVersionToken(CloudLearningVersion,
        'muse.clouds.v1', 'muse.clouds.v0') + ':';

      { First downgrade only the cloud version token in .stage metadata. }
      LLines := TStringList.Create;
      try
        LLines.LoadFromFile(LCloudStageFile, TEncoding.UTF8);
        LOriginalBuilder := LLines.Values['builder'];
        Check((Pos(LearningVersion + ':', LOriginalBuilder) = 1) and
          (Pos(':' + CloudLearningVersion + ':enabled=1',
          LOriginalBuilder) > 0),
          'Cloud stage builder fingerprint omitted learner/cloud versions');
        LLines.Values['builder'] := StringReplace(LOriginalBuilder,
          ':' + CloudLearningVersion + ':', LLegacyClouds, []);
        LLines.SaveToFile(LCloudStageFile, TEncoding.UTF8);
      finally
        LLines.Free;
      end;
      Check((not LCloudManager.Stage(LRequest, LSources, LRetry)) and
        (LRetry.Status = ssConflict),
        'Retry reused a stage created with an older cloud version');

      { Next downgrade both learner and cloud versions together. }
      LLines := TStringList.Create;
      try
        LLines.LoadFromFile(LCloudStageFile, TEncoding.UTF8);
        LLines.Values['builder'] := StringReplace(
          StringReplace(LOriginalBuilder, LearningVersion + ':',
          LLegacyLearner, []), ':' + CloudLearningVersion + ':',
          LLegacyClouds, []);
        LLines.SaveToFile(LCloudStageFile, TEncoding.UTF8);
      finally
        LLines.Free;
      end;
      Check((not LCloudManager.Stage(LRequest, LSources, LRetry)) and
        (LRetry.Status = ssConflict),
        'Retry reused a stage created with stale learner+cloud identity');
      LReader := TArgoStore.Create(LCloudManager.ModelRoot, 'legacy-v60', 8);
      try
        Check((LReader.OpenStatus = rsReady) and
          (LReader.FullValidation(LError) = rsReady) and
          (LReader.IslandCount > 0),
          'Legacy v6.0 immutable revision stopped being readable: ' + LError);
      finally
        LReader.Free;
      end;
      Check(LCloudManager.Publish('legacy-v60', '', LPublish, 'tester') and
        (LPublish.Status = psPublished),
        'Legacy v6.0 immutable revision could not remain publishable');
      Check(LCloudManager.ListRevisions(LInfos, LError) and
        (Length(LInfos) = 1),
        'Could not list legacy cloud identity revision: ' + LError);
      LFoundCloud := (LInfos[0].RevisionId = 'legacy-v60') and
        (Pos(LLegacyLearner, LInfos[0].BuilderFingerprint) = 1) and
        (Pos(LLegacyClouds, LInfos[0].BuilderFingerprint) > 0);
      Check(LFoundCloud,
        'Legacy v6.0/clouds.v1 builder fingerprint was not preserved');
    finally
      LCloudManager.Free;
      LCloudBuilder.Free;
    end;
  finally
    LManager.Free;
    LArtifacts.Free;
    LBuilder.Free;
  end;
end;

procedure CheckIncrementalRetryAndCorruption(const ARoot: String);
var
  LArtifacts: TArgoRevisionArtifacts;
  LAudit: TAuditEntries;
  LAuditFile: String;
  LBuilder: TLearningRevisionBuilder;
  LCollection: TCollectionReceipt;
  LDefaultFile: String;
  LError: String;
  LInfos: TRevisionInfos;
  LManager: TRevisionManager;
  LPublish: TPublicationReceipt;
  LReceipt: TStageReceipt;
  LRetry: TStageReceipt;
  LRequest: TStageRequest;
  LSources: TRevisionSources;
begin
  Check(not DirectoryExists(ARoot), 'Retry/corruption state directory must be fresh');
  LBuilder := NewBuilder;
  LArtifacts := TArgoRevisionArtifacts.Create;
  LManager := TRevisionManager.Create(ARoot, 'muse-retry', LBuilder, LArtifacts);
  try
    SetLength(LSources, 1);
    LSources[0] := Source('c1', 'alpha');
    LRequest := Request('inc-v1', '', '', smRebuild);
    LRequest.ModelId := 'muse-retry';
    Check(LManager.Stage(LRequest, LSources, LReceipt),
      'Could not stage inc-v1: ' + LReceipt.Message);
    Check(LManager.Publish('inc-v1', '', LPublish, 'tester'),
      'Could not publish inc-v1');

    SetLength(LSources, 2);
    LSources[0] := Source('c2', 'beta');
    LSources[1] := Source('c3', 'gamma');
    LRequest := Request('inc-v2', 'inc-v1', 'inc-v1', smIncremental);
    LRequest.ModelId := 'muse-retry';
    Check(LManager.Stage(LRequest, LSources, LReceipt) and
      (LReceipt.Status = ssStaged), 'Could not stage inc-v2: ' + LReceipt.Message);

    Check(not LManager.Stage(LRequest, [], LRetry) and
      (LRetry.Status = ssConflict),
      'Empty smIncremental retry was accepted as ssAlreadyStaged');
    Check(not LManager.Stage(LRequest, Copy(LSources, 0, 1), LRetry) and
      (LRetry.Status = ssConflict),
      'Subset smIncremental retry was accepted as ssAlreadyStaged');
    SetLength(LSources, 1);
    LSources[0] := Source('c1', 'alpha');
    Check(not LManager.Stage(LRequest, LSources, LRetry) and
      (LRetry.Status = ssConflict),
      'Base-only smIncremental retry was accepted as ssAlreadyStaged');
    SetLength(LSources, 2);
    LSources[0] := Source('c3', 'gamma');
    LSources[1] := Source('c2', 'beta');
    Check(not LManager.Stage(LRequest, LSources, LRetry) and
      (LRetry.Status = ssConflict),
      'Reordered smIncremental retry was accepted as ssAlreadyStaged');
    LSources[0] := Source('c2', 'beta-modified');
    LSources[1] := Source('c3', 'gamma');
    Check(not LManager.Stage(LRequest, LSources, LRetry) and
      (LRetry.Status = ssConflict),
      'Modified-payload smIncremental retry was accepted as ssAlreadyStaged');
    LSources[0] := Source('c2', 'beta');
    LSources[1] := Source('c3', 'gamma');
    Check(LManager.Stage(LRequest, LSources, LRetry) and
      (LRetry.Status = ssAlreadyStaged) and LRetry.Validated,
      'Exact ordered smIncremental retry failed: ' + LRetry.Message);

    LRequest := Request('inc-empty', 'inc-v1', 'inc-v1', smIncremental);
    LRequest.ModelId := 'muse-retry';
    Check(LManager.Stage(LRequest, [], LReceipt) and (LReceipt.Status = ssStaged),
      'Could not stage empty incremental revision');
    Check(LManager.Stage(LRequest, [], LRetry) and
      (LRetry.Status = ssAlreadyStaged),
      'Exact empty smIncremental retry failed');
    SetLength(LSources, 1);
    LSources[0] := Source('c1', 'alpha');
    Check(not LManager.Stage(LRequest, LSources, LRetry) and
      (LRetry.Status = ssConflict),
      'Non-empty retry matched an empty incremental stage');

    LDefaultFile := NativePath(IncludeTrailingPathDelimiter(LManager.ModelRoot) +
      'lifecycle' + PathDelim + 'default');
    SaveResult(LDefaultFile, 'BAD..ID');
    Check(LManager.DefaultRevision = '',
      'Corrupt lifecycle/default did not fail cleanly in DefaultRevision');
    Check(LManager.IsRetained('inc-v1'),
      'Corrupt lifecycle/default did not fail closed in IsRetained');
    Check(not LManager.ListRevisions(LInfos, LError) and
      (Length(LInfos) = 0) and (LError <> ''),
      'Corrupt lifecycle/default did not return a clean ListRevisions error');
    Check(not LManager.Collect(LCollection, LError) and (LError <> ''),
      'Corrupt lifecycle/default did not return a clean Collect error');
    Check(not LManager.Publish('inc-v2', 'inc-v1', LPublish, 'tester') and
      (LPublish.Status = psInvalidPublication) and (LPublish.Message <> ''),
      'Corrupt lifecycle/default did not return a clean Publish error');
    Check(not LManager.Rollback('inc-v1', 'inc-v1', LPublish, 'tester') and
      (LPublish.Status = psInvalidPublication) and (LPublish.Message <> ''),
      'Corrupt lifecycle/default did not return a clean Rollback error');
    LRequest := Request('after-corrupt', '', 'inc-v1', smRebuild);
    LRequest.ModelId := 'muse-retry';
    Check(not LManager.Stage(LRequest, LSources, LRetry) and
      (LRetry.Status = ssInvalid) and (LRetry.Message <> ''),
      'Corrupt lifecycle/default did not return a clean Stage error');

    TFileStream.Create(LDefaultFile, fmCreate).Free;
    Check(not LManager.ListRevisions(LInfos, LError) and (LError <> '') and
      not LManager.Collect(LCollection, LError) and LManager.IsRetained('inc-v1'),
      'Truncated zero-byte lifecycle/default did not fail closed');
    Check(SysUtils.DeleteFile(LDefaultFile) and CreateDir(LDefaultFile),
      'Could not replace lifecycle/default with a directory');
    Check(not LManager.ListRevisions(LInfos, LError) and (LError <> '') and
      not LManager.Collect(LCollection, LError) and LManager.IsRetained('inc-v1'),
      'Directory-substituted lifecycle/default did not fail closed');
    Check(RemoveDir(LDefaultFile),
      'Could not remove lifecycle/default test directory');

    SaveResult(LDefaultFile, 'inc-v1');
    LAuditFile := NativePath(IncludeTrailingPathDelimiter(LManager.ModelRoot) +
      'lifecycle' + PathDelim + 'audit');
    SaveResult(LAuditFile, 'not-a-timestamp|tester|stage||inc-v1|staged');
    Check(not LManager.ListAudit(LAudit, LError) and
      (Length(LAudit) = 0) and (LError <> ''),
      'Corrupt audit timestamp raised or returned partial entries');
    SaveResult(LAuditFile, '1|tester|stage|BAD..ID|inc-v1|staged');
    Check(not LManager.ListAudit(LAudit, LError) and
      (Length(LAudit) = 0) and (LError <> ''),
      'Corrupt audit revision ID raised or returned partial entries');
    SaveResult(LAuditFile, 'broken-row');
    Check(not LManager.ListAudit(LAudit, LError) and
      (Length(LAudit) = 0) and (LError <> ''),
      'Truncated audit row returned partial entries');
  finally
    LManager.Free;
    LArtifacts.Free;
    LBuilder.Free;
  end;
end;

procedure CheckCloudLifecycle(const ARoot: String);
var
  LArtifacts: TArgoRevisionArtifacts;
  LBuilderV2: TCloudTestBuilder;
  LBuilderV3: TCloudTestBuilder;
  LBuilderExtra: TCloudTestBuilder;
  LCloud: TMuseCloud;
  LCloudIds: TCloudIds;
  LCollection: TCollectionReceipt;
  LError: String;
  LFoundV2: Boolean;
  LFoundV3: Boolean;
  LIndex: Integer;
  LInfos: TRevisionInfos;
  LIslandOnly: TIslandOnlyArtifacts;
  LLines: TStringList;
  LManagerV2: TRevisionManager;
  LManagerV3: TRevisionManager;
  LManagerExtra: TRevisionManager;
  LModel: TMuseModel;
  LPublish: TPublicationReceipt;
  LReader: TArgoStore;
  LReceipt: TStageReceipt;
  LRetry: TStageReceipt;
  LRequest: TStageRequest;
  LSources: TRevisionSources;
  LStagePath: String;
  LStats: TRevisionBuildStats;
begin
  Check(not DirectoryExists(ARoot), 'Cloud lifecycle directory must be fresh');
  LBuilderV2 := TCloudTestBuilder.Create(False);
  LBuilderV3 := TCloudTestBuilder.Create(True, False);
  LBuilderExtra := TCloudTestBuilder.Create(True, True);
  LArtifacts := TArgoRevisionArtifacts.Create;
  LManagerV2 := TRevisionManager.Create(ARoot, 'muse-clouds-lc', LBuilderV2,
    LArtifacts);
  LManagerV3 := TRevisionManager.Create(ARoot, 'muse-clouds-lc', LBuilderV3,
    LArtifacts);
  LManagerExtra := TRevisionManager.Create(ARoot, 'muse-clouds-lc',
    LBuilderExtra, LArtifacts);
  try
    SetLength(LSources, 1);
    LSources[0] := Source('c1', 'crane wings');

    { 1. Stage and publish island-only v2 revision. }
    LRequest := Request('rev-v2', '', '', smRebuild);
    LRequest.ModelId := 'muse-clouds-lc';
    Check(LManagerV2.Stage(LRequest, LSources, LReceipt) and
      (LReceipt.Status = ssStaged) and LReceipt.Validated and
      (LReceipt.Stats.CloudCount = 0) and (LReceipt.Stats.CloudLinkCount = 0) and
      (LReceipt.Stats.SelectedBytes = 0) and
      (LReceipt.Stats.ProcessedBytes = 0) and
      (LReceipt.Stats.OmittedBytes = 0) and
      (LReceipt.Stats.SampledBytes = 0) and
      (LReceipt.Stats.TruncatedStages = 0),
      'Could not stage v2 cloud-lifecycle fixture: ' + LReceipt.Message);
    Check(LManagerV2.Publish('rev-v2', '', LPublish, 'tester') and
      (LPublish.Status = psPublished),
      'Could not publish v2 cloud-lifecycle fixture: ' + LPublish.Message);

    { 2. Stage v3 cloud-bearing revision + idempotent retry + stats check. }
    LRequest := Request('rev-v3', '', 'rev-v2', smRebuild);
    LRequest.ModelId := 'muse-clouds-lc';
    Check(LManagerV3.Stage(LRequest, LSources, LReceipt) and
      (LReceipt.Status = ssStaged) and LReceipt.Validated and
      (LReceipt.Stats.CloudCount = 2) and (LReceipt.Stats.CloudLinkCount = 2) and
      (LReceipt.Stats.PrunedClouds = 3) and
      (LReceipt.Stats.PrunedCloudLinks = 5) and
      (LReceipt.Stats.SelectedBytes = 1088) and
      (LReceipt.Stats.ProcessedBytes = 1024) and
      (LReceipt.Stats.OmittedBytes = 64) and
      (LReceipt.Stats.SampledBytes = 128) and
      (LReceipt.Stats.TruncatedStages = 1),
      'Could not stage v3 cloud revision: ' + LReceipt.Message);
    Check(LManagerV3.Stage(LRequest, LSources, LRetry) and
      (LRetry.Status = ssAlreadyStaged) and LRetry.Validated and
      (LRetry.Stats.CloudCount = 2) and (LRetry.Stats.CloudLinkCount = 2) and
      (LRetry.Stats.PrunedClouds = 3) and
      (LRetry.Stats.PrunedCloudLinks = 5) and
      (LRetry.Stats.SelectedBytes = 1088) and
      (LRetry.Stats.ProcessedBytes = 1024) and
      (LRetry.Stats.OmittedBytes = 64) and
      (LRetry.Stats.SampledBytes = 128) and
      (LRetry.Stats.TruncatedStages = 1),
      'v3 cloud stats did not survive stage persistence retry');

    { 3. Verify legacy v2 stage without optional cloud_* keys still loads. }
    LStagePath := NativePath(IncludeTrailingPathDelimiter(LManagerV2.ModelRoot) +
      'lifecycle' + PathDelim + 'rev-v2.stage');
    LLines := TStringList.Create;
    try
      LLines.LoadFromFile(LStagePath, TEncoding.UTF8);
      for LIndex := LLines.Count - 1 downto 0 do
      begin
        if (Pos('cloud_selected_bytes=', LLines[LIndex]) = 1) or
            (Pos('cloud_processed_bytes=', LLines[LIndex]) = 1) or
            (Pos('cloud_omitted_bytes=', LLines[LIndex]) = 1) or
            (Pos('cloud_sampled_bytes=', LLines[LIndex]) = 1) or
            (Pos('cloud_truncated_stages=', LLines[LIndex]) = 1) then
        begin
          LLines.Delete(LIndex);
        end;
      end;
      LLines.SaveToFile(LStagePath, TEncoding.UTF8);
    finally
      LLines.Free;
    end;

    { Verify ListRevisions exposes v2 + v3 coexistence and accounting stats. }
    Check(LManagerV3.ListRevisions(LInfos, LError) and (Length(LInfos) = 2),
      'ListRevisions failed for v2+v3 coexistence: ' + LError);
    LFoundV2 := False;
    LFoundV3 := False;
    for LIndex := 0 to High(LInfos) do
    begin
      if LInfos[LIndex].RevisionId = 'rev-v2' then
      begin
        LFoundV2 := (LInfos[LIndex].Stats.CloudCount = 0) and
          (LInfos[LIndex].Stats.CloudLinkCount = 0) and
          (LInfos[LIndex].Stats.SelectedBytes = 0) and
          (LInfos[LIndex].Stats.ProcessedBytes = 0) and
          (LInfos[LIndex].Stats.OmittedBytes = 0) and
          (LInfos[LIndex].Stats.SampledBytes = 0) and
          (LInfos[LIndex].Stats.TruncatedStages = 0);
      end
      else if LInfos[LIndex].RevisionId = 'rev-v3' then
      begin
        LFoundV3 := (LInfos[LIndex].Stats.CloudCount = 2) and
          (LInfos[LIndex].Stats.CloudLinkCount = 2) and
          (LInfos[LIndex].Stats.PrunedClouds = 3) and
          (LInfos[LIndex].Stats.PrunedCloudLinks = 5) and
          (LInfos[LIndex].Stats.SelectedBytes = 1088) and
          (LInfos[LIndex].Stats.ProcessedBytes = 1024) and
          (LInfos[LIndex].Stats.OmittedBytes = 64) and
          (LInfos[LIndex].Stats.SampledBytes = 128) and
          (LInfos[LIndex].Stats.TruncatedStages = 1);
      end;
    end;
    Check(LFoundV2 and LFoundV3,
      'ListRevisions omitted v2 or v3 cloud build stats');

    { Verify negative cloud accounting metadata fails closed. }
    LLines := TStringList.Create;
    try
      LLines.LoadFromFile(LStagePath, TEncoding.UTF8);
      LLines.Values['cloud_omitted_bytes'] := '-1';
      LLines.SaveToFile(LStagePath, TEncoding.UTF8);
      Check((not LManagerV3.ListRevisions(LInfos, LError)) and (LError <> ''),
        'Negative cloud_omitted_bytes was accepted in stage metadata');
      LLines.Delete(LLines.IndexOfName('cloud_omitted_bytes'));
      LLines.SaveToFile(LStagePath, TEncoding.UTF8);
    finally
      LLines.Free;
    end;

    { 4. Publish v3, inspect Argo v3 store, then rollback to v2. }
    Check(LManagerV3.Publish('rev-v3', 'rev-v2', LPublish, 'tester') and
      (LPublish.Status = psPublished),
      'Could not publish v3 cloud revision: ' + LPublish.Message);
    LReader := TArgoStore.Create(LManagerV3.ModelRoot, 'rev-v3', 8);
    try
      Check((LReader.OpenStatus = rsReady) and
        (LReader.FormatVersion = ArgoCloudFormatVersion) and
        LReader.HasClouds and (LReader.CloudCount = 2) and
        (LReader.FindCloudsBySpan('cr', LCloudIds, LError) = rsReady) and
        (Length(LCloudIds) = 1) and (LCloudIds[0] = 1) and
        (LReader.ReadCloud(1, LCloud, LError) = rsReady) and
        (LCloud.Sequence = 'crane') and
        (LReader.FullValidation(LError) = rsReady),
        'Published v3 revision failed Argo cloud read/validation: ' + LError);
    finally
      LReader.Free;
    end;

    Check(LManagerV3.Rollback('rev-v2', 'rev-v3', LPublish, 'tester') and
      (LPublish.Status = psPublished) and
      (LManagerV3.DefaultRevision = 'rev-v2'),
      'Rollback from v3 to v2 failed: ' + LPublish.Message);

    { 5. Stage & retire extra v3 revision, then Collect preserves v2 + rev-v3. }
    LRequest := Request('rev-v3-drop', '', 'rev-v2', smRebuild);
    LRequest.ModelId := 'muse-clouds-lc';
    Check(LManagerExtra.Stage(LRequest, LSources, LReceipt) and
      (LReceipt.Status = ssStaged),
      'Could not stage rev-v3-drop: ' + LReceipt.Message);
    Check(LManagerExtra.Publish('rev-v3-drop', 'rev-v2', LPublish, 'tester') and
      (LPublish.Status = psPublished),
      'Could not publish rev-v3-drop: ' + LPublish.Message);
    Check(LManagerV3.Publish('rev-v3', 'rev-v3-drop', LPublish, 'tester') and
      (LPublish.Status = psPublished),
      'Could not re-publish rev-v3: ' + LPublish.Message);
    Check(LManagerV3.Rollback('rev-v2', 'rev-v3', LPublish, 'tester') and
      (LPublish.Status = psPublished),
      'Could not roll back to rev-v2: ' + LPublish.Message);
    Check(LManagerV3.Retain('rev-v2', rkRelease, 'rollback-keep', LError),
      'Could not retain rollback v2 revision: ' + LError);
    Check(LManagerV3.Publish('rev-v3', 'rev-v2', LPublish, 'tester') and
      (LPublish.Status = psPublished),
      'Could not switch default back to rev-v3: ' + LPublish.Message);
    Check(LManagerV3.Collect(LCollection, LError) and
      (LCollection.RemovedRevisions = 1) and
      (LCollection.RemovedArtifacts >= 3),
      'Collect did not remove unretained v3 cloud revision/objects: ' + LError);

    LReader := TArgoStore.Create(LManagerV3.ModelRoot, 'rev-v3', 8);
    try
      Check((LReader.FullValidation(LError) = rsReady) and
        (LReader.ReadCloud(1, LCloud, LError) = rsReady) and
        (LCloud.Sequence = 'crane'),
        'Collect harmed retained published v3 cloud revision: ' + LError);
    finally
      LReader.Free;
    end;
    LReader := TArgoStore.Create(LManagerV3.ModelRoot, 'rev-v2', 8);
    try
      Check((LReader.FullValidation(LError) = rsReady) and
        (not LReader.HasClouds),
        'Collect harmed retained rollback v2 revision: ' + LError);
    finally
      LReader.Free;
    end;

    { 6. Default TRevisionArtifacts.WriteModel fails closed for clouds. }
    Check(LBuilderV3.BuildModel(LSources, smRebuild, nil, LModel, LStats,
      LError), LError);
    LIslandOnly := TIslandOnlyArtifacts.Create;
    try
      Check(not LIslandOnly.WriteModel(LManagerV3.ModelRoot, 'muse-clouds-lc',
        'blocked-v3', LModel, LError) and (LError <> ''),
        'Base TRevisionArtifacts.WriteModel silently dropped clouds');
    finally
      LIslandOnly.Free;
    end;
  finally
    LManagerExtra.Free;
    LManagerV3.Free;
    LManagerV2.Free;
    LArtifacts.Free;
    LBuilderExtra.Free;
    LBuilderV3.Free;
    LBuilderV2.Free;
  end;
end;

begin
  if (ParamCount > 0) and (ParamStr(1) = '--hold-lock') then
  begin
    Check(ParamCount = 3, 'Invalid hold-lock invocation');
    ChildHoldLock(ParamStr(2), ParamStr(3));
    Halt(0);
  end;
  if (ParamCount > 0) and (ParamStr(1) = '--publish') then
  begin
    Check(ParamCount = 5, 'Invalid publish invocation');
    ChildPublish(ParamStr(2), ParamStr(3), ParamStr(4), ParamStr(5));
    Halt(0);
  end;
  if (ParamCount > 0) and (ParamStr(1) = '--crash-stage') then
  begin
    Check(ParamCount = 2, 'Invalid crash-stage invocation');
    ChildCrashStage(ParamStr(2));
  end;
  Check(ParamCount = 1, 'Usage: muse.lifecycle <fresh-state-directory>');
  CheckRankingRegressions;
  CheckBuilderCacheControls;
  CheckConsolidatedRevision(ParamStr(1) + '-groups');
  RunLifecycle(ParamStr(1));
  CheckIdentityAndCounters(ParamStr(1) + '-identity');
  CheckIncrementalRetryAndCorruption(ParamStr(1) + '-retry-corrupt');
  CheckCloudLifecycle(ParamStr(1) + '-clouds');
  CheckLongPaths(ParamStr(1) + '-long');
  WriteLn('PASS Muse revision lifecycle');
end.
