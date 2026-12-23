(*
Copyright (c) 2026 mr-highball
SPDX-License-Identifier: LicenseRef-Muse-NC-1.0
Muse - noncommercial research and use with attribution.
Commercial use requires written permission. See LICENSE and NOTICE.md.
*)
program MuseRevisions;

{$mode delphi}
{$H+}

uses
  Classes,
  SysUtils,
  muse.model,
  muse.learning,
  muse.evaluation,
  muse.generation,
  muse.revisions,
  muse.revisions.learning,
  muse.revisions.argo,
  argo.store;

type
  TTestArtifact = record
    Alive: Boolean;
    Islands: TMuseIslands;
  end;

  TTestRevision = record
    Alive: Boolean;
    Valid: Boolean;
    RevisionId: String;
    ArtifactIndex: Integer;
  end;

  TTestArtifacts = class(TRevisionArtifacts)
  private
    FArtifacts: array of TTestArtifact;
    FRevisions: array of TTestRevision;
    function FindRevision(const ARevisionId: String): Integer;
    function FindArtifact(const AIslands: TMuseIslands): Integer;
  public
    function WriteModel(const ARoot, AModelId, ARevisionId: String;
      const AIslands: TMuseIslands; out AError: String): Boolean; override;
    function RevisionExists(const ARoot, ARevisionId: String): Boolean; override;
    function ValidateRevision(const ARoot, ARevisionId: String;
      out AError: String): Boolean; override;
    function RemoveRevision(const ARoot, ARevisionId: String;
      out AError: String): Boolean; override;
    function CollectUnreferenced(const ARoot: String;
      const ARetainedRevisionIds: array of String; out ARemoved: Integer;
      out AError: String): Boolean; override;
    function ReadModel(const ARevisionId: String; out AIslands: TMuseIslands): Boolean;
    procedure CorruptRevision(const ARevisionId: String);
    function ArtifactCount: Integer;
  end;

procedure Check(const ACondition: Boolean; const AMessage: String);
begin
  if not ACondition then
  begin
    raise Exception.Create(AMessage);
  end;
end;

function SameLink(const ALeft, ARight: TIslandLink): Boolean;
begin
  Result := (ALeft.Target = ARight.Target) and (ALeft.Cue = ARight.Cue) and
    (ALeft.Given = ARight.Given) and (ALeft.Value = ARight.Value) and
    (ALeft.Support = ARight.Support) and (ALeft.Conflict = ARight.Conflict) and
    (ALeft.Stops = ARight.Stops);
end;

function SameIslands(const ALeft, ARight: TMuseIslands): Boolean;
var
  LIsland: Integer;
  LSpan: Integer;
  LLink: Integer;
begin
  if Length(ALeft) <> Length(ARight) then
  begin
    Exit(False);
  end;
  for LIsland := 0 to High(ALeft) do
  begin
    if (ALeft[LIsland].Id <> ARight[LIsland].Id) or
      (Length(ALeft[LIsland].Spans) <> Length(ARight[LIsland].Spans)) or
      (Length(ALeft[LIsland].Links) <> Length(ARight[LIsland].Links)) then
    begin
      Exit(False);
    end;
    for LSpan := 0 to High(ALeft[LIsland].Spans) do
    begin
      if ALeft[LIsland].Spans[LSpan] <> ARight[LIsland].Spans[LSpan] then
      begin
        Exit(False);
      end;
    end;
    for LLink := 0 to High(ALeft[LIsland].Links) do
    begin
      if not SameLink(ALeft[LIsland].Links[LLink], ARight[LIsland].Links[LLink]) then
      begin
        Exit(False);
      end;
    end;
  end;
  Result := True;
end;

function CopyIslands(const AIslands: TMuseIslands): TMuseIslands;
var
  LIsland: Integer;
  LSpan: Integer;
  LLink: Integer;
begin
  Result := nil;
  SetLength(Result, Length(AIslands));
  for LIsland := 0 to High(AIslands) do
  begin
    Result[LIsland].Id := AIslands[LIsland].Id;
    SetLength(Result[LIsland].Spans, Length(AIslands[LIsland].Spans));
    for LSpan := 0 to High(AIslands[LIsland].Spans) do
    begin
      Result[LIsland].Spans[LSpan] := AIslands[LIsland].Spans[LSpan];
    end;
    SetLength(Result[LIsland].Links, Length(AIslands[LIsland].Links));
    for LLink := 0 to High(AIslands[LIsland].Links) do
    begin
      Result[LIsland].Links[LLink] := AIslands[LIsland].Links[LLink];
    end;
  end;
end;

function TTestArtifacts.FindRevision(const ARevisionId: String): Integer;
begin
  for Result := 0 to High(FRevisions) do
  begin
    if FRevisions[Result].Alive and (FRevisions[Result].RevisionId = ARevisionId) then
    begin
      Exit;
    end;
  end;
  Result := -1;
end;

function TTestArtifacts.FindArtifact(const AIslands: TMuseIslands): Integer;
begin
  for Result := 0 to High(FArtifacts) do
  begin
    if FArtifacts[Result].Alive and SameIslands(FArtifacts[Result].Islands, AIslands) then
    begin
      Exit;
    end;
  end;
  Result := -1;
end;

function TTestArtifacts.WriteModel(const ARoot, AModelId, ARevisionId: String;
  const AIslands: TMuseIslands; out AError: String): Boolean;
var
  LArtifact: Integer;
  LRevision: Integer;
begin
  AError := '';
  if FindRevision(ARevisionId) >= 0 then
  begin
    AError := 'Revision exists';
    Exit(False);
  end;
  LArtifact := FindArtifact(AIslands);
  if LArtifact < 0 then
  begin
    LArtifact := Length(FArtifacts);
    SetLength(FArtifacts, LArtifact + 1);
    FArtifacts[LArtifact].Alive := True;
    FArtifacts[LArtifact].Islands := CopyIslands(AIslands);
  end;
  LRevision := Length(FRevisions);
  SetLength(FRevisions, LRevision + 1);
  FRevisions[LRevision].Alive := True;
  FRevisions[LRevision].Valid := True;
  FRevisions[LRevision].RevisionId := ARevisionId;
  FRevisions[LRevision].ArtifactIndex := LArtifact;
  Result := True;
end;

function TTestArtifacts.RevisionExists(const ARoot, ARevisionId: String): Boolean;
begin
  Result := FindRevision(ARevisionId) >= 0;
end;

function TTestArtifacts.ValidateRevision(const ARoot, ARevisionId: String;
  out AError: String): Boolean;
var
  LRevision: Integer;
begin
  LRevision := FindRevision(ARevisionId);
  Result := (LRevision >= 0) and FRevisions[LRevision].Valid;
  if Result then
  begin
    AError := '';
  end
  else
  begin
    AError := 'Revision is missing or damaged';
  end;
end;

procedure TTestArtifacts.CorruptRevision(const ARevisionId: String);
var
  LRevision: Integer;
begin
  LRevision := FindRevision(ARevisionId);
  Check(LRevision >= 0, 'Cannot corrupt a missing test revision');
  FRevisions[LRevision].Valid := False;
end;

function TTestArtifacts.RemoveRevision(const ARoot, ARevisionId: String;
  out AError: String): Boolean;
var
  LRevision: Integer;
begin
  AError := '';
  LRevision := FindRevision(ARevisionId);
  if LRevision < 0 then
  begin
    AError := 'Revision missing';
    Exit(False);
  end;
  FRevisions[LRevision].Alive := False;
  Result := True;
end;

function TTestArtifacts.CollectUnreferenced(const ARoot: String;
  const ARetainedRevisionIds: array of String; out ARemoved: Integer;
  out AError: String): Boolean;
var
  LArtifact: Integer;
  LRevision: TTestRevision;
  LReferenced: Boolean;
begin
  ARemoved := 0;
  AError := '';
  for LArtifact := 0 to High(FArtifacts) do
  begin
    if not FArtifacts[LArtifact].Alive then
    begin
      Continue;
    end;
    LReferenced := False;
    for LRevision in FRevisions do
    begin
      if LRevision.Alive and (LRevision.ArtifactIndex = LArtifact) then
      begin
        LReferenced := True;
        Break;
      end;
    end;
    if not LReferenced then
    begin
      FArtifacts[LArtifact].Alive := False;
      Inc(ARemoved);
    end;
  end;
  Result := True;
end;

function TTestArtifacts.ReadModel(const ARevisionId: String;
  out AIslands: TMuseIslands): Boolean;
var
  LRevision: Integer;
begin
  LRevision := FindRevision(ARevisionId);
  Result := LRevision >= 0;
  if Result then
  begin
    AIslands := CopyIslands(FArtifacts[FRevisions[LRevision].ArtifactIndex].Islands);
  end
  else
  begin
    AIslands := nil;
  end;
end;

function TTestArtifacts.ArtifactCount: Integer;
var
  LArtifact: TTestArtifact;
begin
  Result := 0;
  for LArtifact in FArtifacts do
  begin
    if LArtifact.Alive then
    begin
      Inc(Result);
    end;
  end;
end;

function Bytes(const AValue: RawByteString): TBytes;
begin
  Result := nil;
  SetLength(Result, Length(AValue));
  if Length(Result) > 0 then
  begin
    Move(AValue[1], Result[0], Length(Result));
  end;
end;

function Source(const AContributionId, AContentId: String;
  const AValue: RawByteString): TRevisionSource;
begin
  Result := Default(TRevisionSource);
  Result.ContributionId := AContributionId;
  Result.ContentId := AContentId;
  Result.Bytes := Bytes(AValue);
end;

function Request(const ARevision, ABase, AExpected: String;
  const AMode: TStageMode): TStageRequest;
begin
  Result := Default(TStageRequest);
  Result.ModelId := 'muse-test';
  Result.RevisionId := ARevision;
  Result.BaseRevisionId := ABase;
  Result.ExpectedDefaultRevision := AExpected;
  Result.Mode := AMode;
end;

procedure RunLifecycle(const ARoot: String);
var
  LArtifacts: TTestArtifacts;
  LArtifactCount: Integer;
  LBuilder: TLearningRevisionBuilder;
  LCollection: TCollectionReceipt;
  LError: String;
  LIncremental: TMuseIslands;
  LBaseModel: TMuseIslands;
  LLimits: TLearningLimits;
  LManager: TRevisionManager;
  LPublication: TPublicationReceipt;
  LReceipt: TStageReceipt;
  LRebuild: TMuseIslands;
  LReordered: TMuseIslands;
  LBaseRanking: TRanking;
  LUpdatedRanking: TRanking;
  LOrderRanking: TRanking;
  LOrderSame: Boolean;
  LCandidates: TMuseSpans;
  LRequest: TStageRequest;
  LRetentionKind: TRetentionKind;
  LSources: TRevisionSources;
begin
  if DirectoryExists(ARoot) then
  begin
    raise EInOutError.Create('Lifecycle test state directory already exists');
  end;
  LLimits := Default(TLearningLimits);
  LLimits.MaxSpan := 3;
  LLimits.MaxDistance := 3;
  LBuilder := TLearningRevisionBuilder.Create(LLimits);
  LArtifacts := TTestArtifacts.Create;
  LManager := TRevisionManager.Create(ARoot, LBuilder, LArtifacts);
  try
    SetLength(LSources, 2);
    LSources[0] := Source('base-a', 'content-a', 'crane marsh wings');
    LSources[1] := Source('base-b', 'content-b', 'crane beam lifted');
    Check(LManager.Stage(Request('v3', '', '', smRebuild), LSources, LReceipt),
      'Could not stage v3: ' + LReceipt.Message);
    Check((LReceipt.AddedCount = 2) and (LReceipt.SelectionCount = 2),
      'v3 contribution accounting changed');
    Check((LReceipt.Stats.LearnedSourceCount = 2) and
      (LReceipt.Stats.ReusedSourceCount = 0), 'v3 did not learn both sources');
    Check(LManager.Publish('v3', '', LPublication), 'Could not publish v3');
    Check(LManager.DefaultRevision = 'v3', 'v3 is not the default');
    Check(LManager.Retain('v3', rkSavedChat, 'chat-1', LError), LError);
    for LRetentionKind := Low(TRetentionKind) to High(TRetentionKind) do
    begin
      Check(LManager.Retain('v3', LRetentionKind,
        'owner-' + IntToStr(Ord(LRetentionKind)), LError), LError);
    end;

    SetLength(LSources, 1);
    LSources[0] := Source('damage-source', 'damage-content', 'damaged candidate');
    Check(LManager.Stage(Request('damaged-candidate', 'v3', 'v3', smIncremental),
      LSources, LReceipt), 'Could not stage damaged-candidate fixture');
    LArtifacts.CorruptRevision('damaged-candidate');
    Check(not LManager.Publish('damaged-candidate', 'v3', LPublication) and
      (LPublication.Status = psInvalidPublication),
      'Damaged candidate replaced the default');
    Check((LManager.DefaultRevision = 'v3') and
      LArtifacts.ReadModel('v3', LBaseModel),
      'Failed publication damaged the previous default');

    Check(not LManager.Stage(Request('unsafe.id', 'v3', 'v3', smIncremental),
      [], LReceipt) and (LReceipt.Status = ssInvalid),
      'Unsafe revision identifier was accepted');

    SetLength(LSources, 1);
    LSources[0] := Source('base-a', 'content-other', 'changed retry');
    Check(not LManager.Stage(Request('bad-retry', 'v3', 'v3', smIncremental),
      LSources, LReceipt) and (LReceipt.Status = ssConflict),
      'Changed contribution retry was accepted');
    LSources[0] := Source('other-contribution', 'content-a', 'changed content');
    Check(not LManager.Stage(Request('bad-content', 'v3', 'v3', smIncremental),
      LSources, LReceipt) and (LReceipt.Status = ssStoreFailed),
      'Changed content identity was accepted');
    Check(not LArtifacts.RevisionExists(ARoot, 'bad-content'),
      'Rejected content left a revision');

    SetLength(LSources, 2);
    LSources[0] := Source('base-a', 'content-a', 'crane marsh wings');
    LSources[1] := Source('addition-c', 'content-c', 'crane marsh lifted');
    Check(LManager.Stage(Request('v4', 'v3', 'v3', smIncremental), LSources,
      LReceipt), 'Could not stage incremental v4: ' + LReceipt.Message);
    Check((LReceipt.AddedCount = 1) and (LReceipt.RetryCount = 1) and
      (LReceipt.SelectionCount = 3), 'Incremental contribution accounting changed');
    Check((LReceipt.Stats.LearnedSourceCount = 1) and
      (LReceipt.Stats.ReusedSourceCount = 2),
      'Incremental stage did not reuse per-source sufficient statistics');
    LArtifactCount := LArtifacts.ArtifactCount;

    SetLength(LSources, 3);
    LSources[0] := Source('base-a', 'content-a', 'crane marsh wings');
    LSources[1] := Source('base-b', 'content-b', 'crane beam lifted');
    LSources[2] := Source('addition-c', 'content-c', 'crane marsh lifted');
    Check(LManager.Stage(Request('v4clean', '', 'v3', smRebuild), LSources,
      LReceipt), 'Could not stage clean v4: ' + LReceipt.Message);
    Check(LArtifacts.ReadModel('v4', LIncremental), 'Incremental model missing');
    Check(LArtifacts.ReadModel('v4clean', LRebuild), 'Rebuilt model missing');
    Check(SameIslands(LIncremental, LRebuild),
      'Incremental selection and clean rebuild diverged');
    Check((LReceipt.Stats.LearnedSourceCount = 0) and
      (LReceipt.Stats.ReusedSourceCount = 3),
      'Clean reference build did not reuse cached source statistics');
    Check(LArtifacts.ArtifactCount = LArtifactCount,
      'Equivalent revisions did not share an immutable model artifact');

    SetLength(LSources, 3);
    LSources[0] := Source('addition-c', 'content-c', 'crane marsh lifted');
    LSources[1] := Source('base-b', 'content-b', 'crane beam lifted');
    LSources[2] := Source('base-a', 'content-a', 'crane marsh wings');
    Check(LManager.Stage(Request('v4order', '', 'v3', smRebuild), LSources,
      LReceipt), 'Could not stage reordered v4: ' + LReceipt.Message);
    Check(LReceipt.Stats.ObservationCount = 52,
      'Reordered selection changed source accounting');
    Check(LArtifacts.ReadModel('v4order', LReordered), 'Reordered model missing');
    LOrderSame := SameIslands(LIncremental, LReordered);

    Check(LArtifacts.ReadModel('v3', LBaseModel), 'Base model missing');
    SetLength(LCandidates, 2);
    LCandidates[0] := 'wings';
    LCandidates[1] := 'lifted';
    LBaseRanking := RankCandidates(LBaseModel, 'crane marsh ', [], LCandidates);
    LUpdatedRanking := RankCandidates(LIncremental, 'crane marsh ', [], LCandidates);
    LOrderRanking := RankCandidates(LReordered, 'crane marsh ', [], LCandidates);
    Check((LBaseRanking.Winner >= 0) and (LUpdatedRanking.Winner >= 0),
      'Revision ranking produced no candidate');
    Check((Abs(LBaseRanking.Scores[0] - LUpdatedRanking.Scores[0]) > 0.000001) or
      (Abs(LBaseRanking.Scores[1] - LUpdatedRanking.Scores[1]) > 0.000001),
      'New relationship did not affect candidate ranking');
    Check((LUpdatedRanking.Winner = LOrderRanking.Winner) and
      (Abs(LUpdatedRanking.Scores[0] - LOrderRanking.Scores[0]) < 0.000001) and
      (Abs(LUpdatedRanking.Scores[1] - LOrderRanking.Scores[1]) < 0.000001),
      'Source order changed candidate ranking');
    WriteLn('ranking base=', LBaseRanking.Winner,
      ' updated=', LUpdatedRanking.Winner,
      ' structure_order_same=', LowerCase(BoolToStr(LOrderSame, True)));

    SetLength(LSources, 1);
    LSources[0] := Source('repeat-a', 'content-a', 'crane marsh wings');
    Check(LManager.Stage(Request('vrepeat', 'v3', 'v3', smIncremental), LSources,
      LReceipt), 'Could not stage deliberate repetition');
    Check((LReceipt.AddedCount = 1) and (LReceipt.RetryCount = 0) and
      (LReceipt.SelectionCount = 3), 'Deliberate repetition became a retry');

    LRequest := Request('cancelled', 'v4', 'v3', smIncremental);
    LRequest.CancelBeforeWrite := True;
    SetLength(LSources, 1);
    LSources[0] := Source('addition-d', 'content-d', 'new relation');
    Check(not LManager.Stage(LRequest, LSources, LReceipt),
      'Cancelled stage succeeded');
    Check((LReceipt.Status = ssCancelled) and
      not LArtifacts.RevisionExists(ARoot, 'cancelled'),
      'Cancelled stage became durable');
    LRequest.CancelBeforeWrite := False;
    Check(LManager.Stage(LRequest, LSources, LReceipt),
      'Cancelled stage could not be retried: ' + LReceipt.Message);
    Check(LManager.Stage(LRequest, LSources, LReceipt) and
      (LReceipt.Status = ssAlreadyStaged), 'Staging retry was not idempotent');
    LSources[0] := Source('addition-e', 'content-e', 'different revision input');
    Check(not LManager.Stage(LRequest, LSources, LReceipt) and
      (LReceipt.Status = ssConflict),
      'Existing revision accepted a different retry selection');

    Check(CreateDir(IncludeTrailingPathDelimiter(ARoot) + 'lifecycle' +
      PathDelim + 'default.lock'), 'Could not simulate a competing publisher');
    Check(not LManager.Publish('v4', 'v3', LPublication) and
      (LPublication.Status = psStaleDefault),
      'Publication ignored a competing process lock');
    Check(RemoveDir(IncludeTrailingPathDelimiter(ARoot) + 'lifecycle' +
      PathDelim + 'default.lock'), 'Could not release simulated publication lock');
    Check(LManager.Publish('v4', 'v3', LPublication), 'Could not publish v4');
    Check(LManager.Retain('v4', rkBranch, 'branch-1', LError), LError);
    Check(LManager.Stage(Request('v5', 'v4', 'v4', smIncremental), [], LReceipt),
      'Could not stage v5');
    Check(LManager.Stage(Request('v6', 'v4', 'v4', smIncremental), [], LReceipt),
      'Could not stage v6');
    Check(LManager.Publish('v5', 'v4', LPublication), 'First publisher failed');
    Check(not LManager.Publish('v6', 'v4', LPublication) and
      (LPublication.Status = psStaleDefault), 'Stale publisher replaced the default');
    Check(LManager.Rollback('v3', 'v5', LPublication), 'Rollback to v3 failed');
    Check(LManager.DefaultRevision = 'v3', 'Rollback did not restore v3');
    Check(LArtifacts.RevisionExists(ARoot, 'v4') and
      LArtifacts.RevisionExists(ARoot, 'v3'), 'Rollback rewrote a revision');

    Check(LManager.Release('v4', rkBranch, 'branch-1', LError), LError);
    Check(LManager.Collect(LCollection, LError), LError);
    Check(LArtifacts.RevisionExists(ARoot, 'v3'), 'Collection removed retained v3');
    Check(not LArtifacts.RevisionExists(ARoot, 'v4'), 'Collection retained released v4');
    Check(LCollection.RemovedRevisions >= 5, 'Collection did not remove candidates');
    WriteLn('revisions=', LCollection.RemovedRevisions,
      ' artifacts=', LCollection.RemovedArtifacts,
      ' default=', LManager.DefaultRevision);
  finally
    LManager.Free;
    LArtifacts.Free;
    LBuilder.Free;
  end;
end;

procedure RunArgoLifecycle(const ARoot: String);
var
  LArtifacts: TArgoRevisionArtifacts;
  LBuilder: TLearningRevisionBuilder;
  LError: String;
  LGraph1: TReplyGraph;
  LGraph2: TReplyGraph;
  LIsland: TMuseIsland;
  LLimits: TLearningLimits;
  LManager: TRevisionManager;
  LOptions: TGenerationOptions;
  LPublication: TPublicationReceipt;
  LReader: TArgoStore;
  LReceipt: TStageReceipt;
  LSources: TRevisionSources;
begin
  if DirectoryExists(ARoot) then
  begin
    raise EInOutError.Create('Argo lifecycle test state directory already exists');
  end;
  LLimits := Default(TLearningLimits);
  LLimits.MaxSpan := 3;
  LLimits.MaxDistance := 3;
  LBuilder := TLearningRevisionBuilder.Create(LLimits);
  LArtifacts := TArgoRevisionArtifacts.Create;
  LManager := TRevisionManager.Create(ARoot, LBuilder, LArtifacts);
  try
    SetLength(LSources, 2);
    LSources[0] := Source('source-1', 'argo-content-1', 'abcabc');
    LSources[1] := Source('source-2', 'argo-content-2', 'abdabc');
    Check(LManager.Stage(Request('argo-v1', '', '', smRebuild), LSources,
      LReceipt), 'Could not stage Argo revision: ' + LReceipt.Message);
    Check(LManager.Publish('argo-v1', '', LPublication),
      'Could not publish Argo revision');
    FreeAndNil(LManager);
    LManager := TRevisionManager.Create(ARoot, LBuilder, LArtifacts);
    Check(LManager.DefaultRevision = 'argo-v1',
      'Published default did not survive manager restart');
    LReader := TArgoStore.Create(ARoot, 'argo-v1', 2);
    try
      Check(LReader.OpenStatus = rsReady, 'Argo revision did not reopen');
      Check(LReader.FullValidation(LError) = rsReady,
        'Argo full validation failed: ' + LError);
      Check(LReader.ReadIsland(1, LIsland) = rsReady,
        'Argo could not read staged island');
      Check(Length(LIsland.Spans) > 0, 'Argo staged an empty island');
      LOptions := DefaultGenerationOptions;
      LOptions.Seed := 42;
      LGraph1 := Generate(LReader, 'ab', [], LOptions);
      Check(LGraph1.Revision = 'argo-v1', 'Generation lost the v1 pin');
    finally
      LReader.Free;
    end;

    SetLength(LSources, 1);
    LSources[0] := Source('source-3', 'argo-content-3', 'abzzzz');
    Check(LManager.Stage(Request('argo-v2', 'argo-v1', 'argo-v1', smIncremental),
      LSources, LReceipt), 'Could not stage Argo v2: ' + LReceipt.Message);
    LReader := TArgoStore.Create(ARoot, 'argo-v2', 2);
    try
      Check(LReader.FullValidation(LError) = rsReady,
        'Argo v2 full validation failed: ' + LError);
      LGraph2 := Generate(LReader, 'ab', [], LOptions);
      Check(LGraph2.Revision = 'argo-v2', 'Generation lost the v2 pin');
      WriteLn('generation_changed=', LowerCase(BoolToStr(
        LGraph1.Output <> LGraph2.Output, True)),
        ' v1_reason=', Ord(LGraph1.Reason), ' v2_reason=', Ord(LGraph2.Reason));
    finally
      LReader.Free;
    end;
  finally
    LManager.Free;
    LArtifacts.Free;
    LBuilder.Free;
  end;
end;

begin
  if ParamCount <> 1 then
  begin
    raise EArgumentException.Create('Usage: muse.revisions <state-directory>');
  end;
  RunLifecycle(ParamStr(1));
  RunArgoLifecycle(ParamStr(1) + '-argo');
  WriteLn('PASS Muse revision lifecycle');
end.
