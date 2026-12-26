(*
Copyright (c) 2026 mr-highball
SPDX-License-Identifier: LicenseRef-Muse-NC-1.0
Muse - noncommercial research and use with attribution.
Commercial use requires written permission. See LICENSE and NOTICE.md.
*)
program MuseHarness;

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
  muse.checks,
  muse.clouds,
  muse.context,
  muse.generation,
  muse.learning,
  muse.model,
  muse.revisions,
  muse.revisions.argo,
  muse.revisions.learning,
  muse.service,
  muse.service.crypto,
  muse.service.http,
  muse.service.store;

const
  CExpectedBytes267Sha256 =
    'c553c4786769b40f14efdd9b72e5d563b3f75f00cbb77932760077652740de4d';
  CExpectedEmptySha256 =
    'e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855';
  CDocAlphaBase =
    'rain dry dawn boat harbor lantern bridge river ' +
    'rain dry dawn boat harbor lantern bridge river ' +
    'rain dry dawn boat harbor lantern bridge river ' +
    'dawn boat lantern harbor stone river bridge ';
  CDocAlphaRiver =
    'river tide lantern boat harbor mist shore ' +
    'river tide lantern boat harbor mist shore ' +
    'river tide lantern boat harbor mist shore ';
  CDocAlphaClock =
    'dawn boat clockwork tower harbor lantern signal ' +
    'dawn boat clockwork tower harbor lantern signal ' +
    'dawn boat clockwork tower harbor lantern signal ' +
    'clockwork tower signal harbor bridge dawn boat ';
  CDocBetaV3 =
    'rain dry dawn boat harbor lantern bridge river ' +
    'dawn boat harbor lantern signal tower clockwork ' +
    'rain dry dawn boat harbor lantern bridge river ' +
    'dawn boat harbor lantern signal tower clockwork ' +
    'rain dry dawn boat harbor lantern bridge river ' +
    'dawn boat harbor lantern signal tower clockwork ';
  CDocNewHarbor =
    'harbor beacon signal tide lantern clockwork ' +
    'harbor beacon signal tide lantern clockwork ' +
    'harbor beacon signal tide lantern clockwork ';
  CDocHoldoutEval =
    'SECRET_HOLDOUT_EVAL_999999 SECRET_HOLDOUT_EVAL_999999 ' +
    'SECRET_HOLDOUT_EVAL_999999 ';

type
  TCountingReaderProvider = class(TInterfacedObject,
    IMuseServiceReaderProvider)
  private
    FOpenCount: Integer;
  public
    constructor Create;
    function OpenReader(const AModelId, ARevisionId, AArgoRoot: String;
      out AReader: TMuseReader; out AError: String): TReadStatus;
    property OpenCount: Integer read FOpenCount;
  end;

constructor TCountingReaderProvider.Create;
begin
  inherited Create;
  FOpenCount := 0;
end;

function TCountingReaderProvider.OpenReader(const AModelId, ARevisionId,
  AArgoRoot: String; out AReader: TMuseReader;
  out AError: String): TReadStatus;
var
  LStore: TArgoStore;
begin
  Inc(FOpenCount);
  AReader := nil;
  AError := '';
  if AModelId = '' then
  begin
    AError := 'Missing model ID';
    Exit(rsMissing);
  end;
  LStore := TArgoStore.Create(AArgoRoot, ARevisionId, 16);
  if LStore.OpenStatus <> rsReady then
  begin
    Result := LStore.OpenStatus;
    AError := LStore.LastError;
    LStore.Free;
    Exit;
  end;
  AReader := LStore;
  Result := rsReady;
end;

function HarnessTestPort(const AOffset: Integer): Word;
begin
  { Stay below Windows' default dynamic client range. A listener in that
    range can fail even when no process appears to own the selected port. }
  Result := Word(22000 + (GetProcessID mod 1000) * 10 + AOffset);
end;

function BuildBytes267Fixture: TBytes;
const
  CTail: array[0..10] of Byte = (
    $00, $00, $C0, $AF, $ED, $A0, $80, $F5, $FF, $00, $00
  );
var
  LIndex: Integer;
begin
  Result := nil;
  SetLength(Result, 256 + Length(CTail));
  for LIndex := 0 to 255 do
  begin
    Result[LIndex] := Byte(LIndex);
  end;
  for LIndex := 0 to High(CTail) do
  begin
    Result[256 + LIndex] := CTail[LIndex];
  end;
  Check(ArgoSha256(Result) = CExpectedBytes267Sha256,
    '267-byte fixture digest mismatch');
end;

function BuildThemisFixture: TBytes;
var
  LBlock: Integer;
  LIndex: Integer;
begin
  Result := nil;
  SetLength(Result, 32 * 1024);
  for LIndex := 0 to High(Result) do
  begin
    LBlock := (LIndex div 64) mod 16;
    Result[LIndex] := Byte(((LIndex mod 64) * 3 + LBlock * 17 +
      (LIndex div 4096)) mod 256);
  end;
end;

function JsonFieldStart(const ABody, AName: String;
  out APosition: Integer): Boolean;
var
  LNeedle: String;
begin
  LNeedle := '"' + AName + '"';
  APosition := Pos(LNeedle, ABody);
  if APosition = 0 then
  begin
    Exit(False);
  end;
  Inc(APosition, Length(LNeedle));
  while (APosition <= Length(ABody)) and (ABody[APosition] in [' ', #9]) do
  begin
    Inc(APosition);
  end;
  Result := (APosition <= Length(ABody)) and (ABody[APosition] = ':');
  if Result then
  begin
    Inc(APosition);
    while (APosition <= Length(ABody)) and (ABody[APosition] in [' ', #9]) do
    begin
      Inc(APosition);
    end;
  end;
end;

function JsonStringField(const ABody, AName: String;
  out AValue: String): Boolean;
var
  LPosition: Integer;
  LStart: Integer;
begin
  AValue := '';
  Result := JsonFieldStart(ABody, AName, LPosition) and
    (LPosition <= Length(ABody)) and (ABody[LPosition] = '"');
  if not Result then
  begin
    Exit;
  end;
  Inc(LPosition);
  LStart := LPosition;
  while (LPosition <= Length(ABody)) and (ABody[LPosition] <> '"') do
  begin
    { Service-generated identifiers contain no escapes. Reject an escaped
      value so the harness cannot accidentally compare a partial identifier. }
    if ABody[LPosition] = '\' then
    begin
      Exit(False);
    end;
    Inc(LPosition);
  end;
  Result := LPosition <= Length(ABody);
  if Result then
  begin
    AValue := Copy(ABody, LStart, LPosition - LStart);
  end;
end;

function JsonIntField(const ABody, AName: String; out AValue: Int64): Boolean;
var
  LPosition: Integer;
  LStart: Integer;
  LText: String;
begin
  AValue := 0;
  Result := JsonFieldStart(ABody, AName, LPosition);
  if not Result then
  begin
    Exit;
  end;
  LStart := LPosition;
  if (LPosition <= Length(ABody)) and (ABody[LPosition] = '-') then
  begin
    Inc(LPosition);
  end;
  while (LPosition <= Length(ABody)) and (ABody[LPosition] in ['0'..'9']) do
  begin
    Inc(LPosition);
  end;
  LText := Copy(ABody, LStart, LPosition - LStart);
  Result := (LText <> '') and TryStrToInt64(LText, AValue);
end;

function CountText(const AText, APattern: String): Integer;
var
  LFound: Integer;
  LPosition: Integer;
begin
  Result := 0;
  LPosition := 1;
  repeat
    LFound := Pos(APattern, AText, LPosition);
    if LFound > 0 then
    begin
      Inc(Result);
      LPosition := LFound + Length(APattern);
    end;
  until LFound = 0;
end;

function SliceBytes(const AData: TBytes;
  const AOffset, ALength: Integer): TBytes;
begin
  Result := nil;
  if ALength <= 0 then
  begin
    Exit;
  end;
  SetLength(Result, ALength);
  Move(AData[AOffset], Result[0], ALength);
end;

procedure WriteUtf8File(const APath, AText: String);
var
  LDir: String;
  LRaw: RawByteString;
  LStream: TFileStream;
begin
  LDir := ExtractFileDir(APath);
  if (LDir <> '') and (not ForceDirectories(LDir)) then
  begin
    Check(False, 'Could not create directory: ' + LDir);
  end;
  LRaw := RawByteString(AText);
  LStream := TFileStream.Create(APath, fmCreate);
  try
    if Length(LRaw) > 0 then
    begin
      LStream.WriteBuffer(LRaw[1], Length(LRaw));
    end;
  finally
    LStream.Free;
  end;
end;

function MakeRevisionSource(const AContributionId: String;
  const AText: RawByteString): TRevisionSource;
begin
  Result := Default(TRevisionSource);
  Result.ContributionId := AContributionId;
  Result.Bytes := RawToBytes(AText);
  Result.ContentId := ArgoSha256(Result.Bytes);
end;

procedure BuildHarnessModels(const ARoot: String;
  out AMgrAlpha, AArgoAlpha, AMgrBeta, AArgoBeta: String);
var
  LArtifacts: TArgoRevisionArtifacts;
  LBuilder: TLearningRevisionBuilder;
  LCloudOpt: TCloudLearnOptions;
  LManager: TRevisionManager;
  LPub: TPublicationReceipt;
  LReq: TStageRequest;
  LSources: TRevisionSources;
  LStage: TStageReceipt;
begin
  AMgrAlpha := IncludeTrailingPathDelimiter(ARoot) + 'mgr-alpha';
  AMgrBeta := IncludeTrailingPathDelimiter(ARoot) + 'mgr-beta';
  Check(ForceDirectories(AMgrAlpha) and ForceDirectories(AMgrBeta),
    'Could not create harness model directories');

  LBuilder := TLearningRevisionBuilder.Create(DefaultLearningLimits);
  LArtifacts := TArgoRevisionArtifacts.Create;
  try
    LManager := TRevisionManager.Create(AMgrAlpha, 'alpha', LBuilder,
      LArtifacts);
    try
      AArgoAlpha := LManager.ModelRoot;
      SetLength(LSources, 2);
      LSources[0] := MakeRevisionSource('doc_alpha_base', CDocAlphaBase);
      LSources[1] := MakeRevisionSource('doc_alpha_river', CDocAlphaRiver);
      LReq := Default(TStageRequest);
      LReq.ModelId := 'alpha';
      LReq.RevisionId := 'rev1';
      LReq.Mode := smRebuild;
      LReq.ActorId := 'harness';
      Check(LManager.Stage(LReq, LSources, LStage) and
        (LStage.Status = ssStaged), 'Stage alpha/rev1 failed: ' +
        LStage.Message);
      Check(LManager.Publish('rev1', '', LPub, 'harness') and
        (LPub.Status = psPublished), 'Publish alpha/rev1 failed: ' +
        LPub.Message);

      SetLength(LSources, 2);
      LSources[0] := MakeRevisionSource('doc_alpha_base', CDocAlphaBase);
      LSources[1] := MakeRevisionSource('doc_alpha_clock', CDocAlphaClock);
      LReq := Default(TStageRequest);
      LReq.ModelId := 'alpha';
      LReq.RevisionId := 'rev2';
      LReq.BaseRevisionId := 'rev1';
      LReq.ExpectedDefaultRevision := 'rev1';
      LReq.Mode := smRebuild;
      LReq.ActorId := 'harness';
      Check(LManager.Stage(LReq, LSources, LStage),
        'Stage alpha/rev2 returned false');
      Check(LStage.Status = ssStaged, 'Stage alpha/rev2 status mismatch: ' +
        LStage.Message);
      Check(LManager.Publish('rev2', 'rev1', LPub, 'harness'),
        'Publish alpha/rev2 returned false');
      Check(LPub.Status = psPublished, 'Publish alpha/rev2 status mismatch: ' +
        LPub.Message);
    finally
      LManager.Free;
    end;
  finally
    LArtifacts.Free;
    LBuilder.Free;
  end;

  LCloudOpt := DefaultCloudLearnOptions;
  LBuilder := TLearningRevisionBuilder.Create(DefaultLearningLimits,
    LCloudOpt);
  LArtifacts := TArgoRevisionArtifacts.Create;
  try
    LManager := TRevisionManager.Create(AMgrBeta, 'beta-v3', LBuilder,
      LArtifacts);
    try
      AArgoBeta := LManager.ModelRoot;
      SetLength(LSources, 1);
      LSources[0] := MakeRevisionSource('doc_beta_v3', CDocBetaV3);
      LReq := Default(TStageRequest);
      LReq.ModelId := 'beta-v3';
      LReq.RevisionId := 'rev1';
      LReq.Mode := smRebuild;
      LReq.ActorId := 'harness';
      Check(LManager.Stage(LReq, LSources, LStage) and
        (LStage.Status = ssStaged), 'Stage beta-v3/rev1 failed: ' +
        LStage.Message);
      Check(LManager.Publish('rev1', '', LPub, 'harness') and
        (LPub.Status = psPublished), 'Publish beta-v3/rev1 failed: ' +
        LPub.Message);
    finally
      LManager.Free;
    end;
  finally
    LArtifacts.Free;
    LBuilder.Free;
  end;
end;

procedure CreateStaticWebRoot(const ARoot: String; out AWebRoot: String);
begin
  AWebRoot := IncludeTrailingPathDelimiter(ARoot) + 'webroot';
  Check(ForceDirectories(AWebRoot), 'Could not create webroot directory');
  WriteUtf8File(IncludeTrailingPathDelimiter(ARoot) + 'secret.txt',
    'outside-secret-do-not-serve');
  WriteUtf8File(IncludeTrailingPathDelimiter(AWebRoot) + 'index.html',
    '<!doctype html><html><head><title>Muse</title></head>' +
    '<body>muse-harness-ui</body></html>');
  WriteUtf8File(IncludeTrailingPathDelimiter(AWebRoot) + 'style.css',
    'body{margin:0;padding:0;}');
  WriteUtf8File(IncludeTrailingPathDelimiter(AWebRoot) + 'app.js',
    'console.log("muse-harness");');
  WriteUtf8File(IncludeTrailingPathDelimiter(AWebRoot) + '.hidden',
    'dotfile-secret');
end;

procedure VerifyStaticWebRoot(const AClient: TMuseServiceHttpClient);
var
  LBody: String;
  LCode: Integer;
  LError: String;
  LHeaders: String;
  LLowerHeaders: String;
begin
  Check(AClient.RawGet('/', LCode, LHeaders, LBody, LError) and
    (LCode = 200), 'Static GET / failed: ' + LError);
  Check(Pos('muse-harness-ui', LBody) > 0,
    'Static GET / did not serve index.html');
  LLowerHeaders := LowerCase(LHeaders);
  Check(Pos('content-security-policy:', LLowerHeaders) > 0,
    'Static response missing Content-Security-Policy header');
  Check(Pos('default-src ''self''', LLowerHeaders) > 0,
    'Static CSP missing default-src self');
  Check(Pos('x-content-type-options: nosniff', LLowerHeaders) > 0,
    'Static response missing X-Content-Type-Options: nosniff');
  Check(Pos('cache-control: no-store', LLowerHeaders) > 0,
    'Static response missing Cache-Control: no-store');
  Check(Pos('referrer-policy: no-referrer', LLowerHeaders) > 0,
    'Static response missing Referrer-Policy: no-referrer');
  Check(Pos('x-frame-options: deny', LLowerHeaders) > 0,
    'Static response missing X-Frame-Options: DENY');

  Check(AClient.RawGet('/style.css', LCode, LHeaders, LBody, LError) and
    (LCode = 200) and (Pos('margin:0', LBody) > 0) and
    (Pos('text/css', LowerCase(LHeaders)) > 0),
    'Static GET /style.css failed');
  Check(AClient.RawGet('/app.js', LCode, LHeaders, LBody, LError) and
    (LCode = 200) and (Pos('muse-harness', LBody) > 0),
    'Static GET /app.js failed');

  { Reject path traversal, encoded traversal, dotfiles, missing files. }
  Check(AClient.RawGet('/../secret.txt', LCode, LHeaders, LBody, LError) and
    (LCode = 404) and (Pos('outside-secret', LBody) = 0),
    'Path traversal /../secret.txt was not rejected with 404');
  Check(AClient.RawGet('/%2e%2e/secret.txt', LCode, LHeaders, LBody,
    LError) and (LCode = 404) and (Pos('outside-secret', LBody) = 0),
    'Encoded path traversal /%2e%2e/secret.txt was not rejected');
  Check(AClient.RawGet('/.hidden', LCode, LHeaders, LBody, LError) and
    (LCode = 404) and (Pos('dotfile-secret', LBody) = 0),
    'Hidden dotfile /.hidden was not rejected with 404');
  Check(AClient.RawGet('/does-not-exist.html', LCode, LHeaders, LBody,
    LError) and (LCode = 404),
    'Missing static file did not return 404');

  { /v1/* endpoints still strictly require X-Muse-Protocol: 1. }
  Check(AClient.RawGet('/v1/health', LCode, LHeaders, LBody, LError) and
    (LCode = 400),
    'API route /v1/health without X-Muse-Protocol did not return 400');
end;

function UploadChunkedSource(const AClient: TMuseServiceHttpClient;
  const AAdminToken, ACollectionId, ADisplayName, AContributionId: String;
  const ABytes: TBytes; const AChunkSizes: array of Integer;
  const AReservedForEval: Boolean;
  out AItem: TServiceSourceItem): TServiceStatus;
var
  LChunk: TBytes;
  LError: String;
  LIndex: Integer;
  LOffset: Integer;
  LReceived: Int64;
  LTake: Integer;
  LUploadId: String;
begin
  AItem := Default(TServiceSourceItem);
  Result := AClient.StartSourceUpload(AAdminToken, ACollectionId,
    ADisplayName, AContributionId, Int64(Length(ABytes)), AReservedForEval,
    LUploadId, LError);
  if Result <> ssOk then
  begin
    Exit;
  end;
  LOffset := 0;
  for LIndex := 0 to High(AChunkSizes) do
  begin
    if LOffset >= Length(ABytes) then
    begin
      Break;
    end;
    LTake := AChunkSizes[LIndex];
    if LOffset + LTake > Length(ABytes) then
    begin
      LTake := Length(ABytes) - LOffset;
    end;
    LChunk := SliceBytes(ABytes, LOffset, LTake);
    Result := AClient.AppendSourceChunk(AAdminToken, ACollectionId, LUploadId,
      LChunk, Int64(Length(LChunk)), LReceived, LError);
    if Result <> ssOk then
    begin
      Exit;
    end;
    Inc(LOffset, LTake);
    Check(LReceived = Int64(LOffset),
      'Received byte counter mismatch during chunk upload');
  end;
  if LOffset < Length(ABytes) then
  begin
    LChunk := SliceBytes(ABytes, LOffset, Length(ABytes) - LOffset);
    Result := AClient.AppendSourceChunk(AAdminToken, ACollectionId, LUploadId,
      LChunk, Int64(Length(LChunk)), LReceived, LError);
    if Result <> ssOk then
    begin
      Exit;
    end;
    Inc(LOffset, Length(LChunk));
    Check(LReceived = Int64(LOffset),
      'Final chunk received byte counter mismatch');
  end;
  Result := AClient.FinishSourceUpload(AAdminToken, ACollectionId, LUploadId,
    AItem, LError);
end;

function WaitForJobTerminal(const AClient: TMuseServiceHttpClient;
  const AAdminToken, AJobId: String; const ATimeoutMs: Integer;
  out AJob: TServiceLearningJob): Boolean;
var
  LDeadline: QWord;
  LError: String;
  LJobId: String;
  LStatus: TServiceStatus;
begin
  LJobId := AJobId;
  AJob := Default(TServiceLearningJob);
  LDeadline := GetTickCount64 + QWord(ATimeoutMs);
  repeat
    LStatus := AClient.GetLearningJob(AAdminToken, LJobId, AJob, LError);
    Check(LStatus = ssOk, 'GetLearningJob failed while polling: ' + LError);
    if AJob.Status in [sjSucceeded, sjFailed, sjCancelled] then
    begin
      Exit(True);
    end;
    Sleep(25);
  until GetTickCount64 >= LDeadline;
  Result := False;
end;

function WaitForThemisJob(const AClient: TMuseServiceHttpClient;
  const AAdminToken, AJobId: String; const ATimeoutMs: Integer;
  out ABody: String): Boolean;
var
  LCode: Integer;
  LDeadline: QWord;
  LError: String;
  LStatus: String;
begin
  ABody := '';
  LDeadline := GetTickCount64 + QWord(ATimeoutMs);
  repeat
    Check(AClient.RawJsonRequest('GET', '/v1/admin/themis/jobs/' + AJobId,
      AAdminToken, '', LCode, ABody, LError) and (LCode = 200),
      'Themis job poll failed: ' + LError);
    Check(JsonStringField(ABody, 'job_status', LStatus),
      'Themis job response omitted status');
    if (LStatus = 'succeeded') or (LStatus = 'failed') then
    begin
      Exit(True);
    end;
    Sleep(25);
  until GetTickCount64 >= LDeadline;
  Result := False;
end;

procedure VerifyThemisRestart(const AClient: TMuseServiceHttpClient;
  const AAdminToken, AProfileId, APretrainJobId, ALearnJobId,
  AContentId, AGraphId: String);
var
  LBody: String;
  LCode: Integer;
  LError: String;
  LValue: String;
begin
  Check(AClient.RawJsonRequest('GET', '/v1/admin/themis/profiles/' +
    AProfileId, AAdminToken, '', LCode, LBody, LError) and (LCode = 200),
    'Themis profile was not durable across restart: ' + LError);
  Check(JsonStringField(LBody, 'source_content_id', LValue) and
    (LValue = AContentId), 'Restarted Themis profile changed source identity');
  Check(AClient.RawJsonRequest('GET', '/v1/admin/themis/jobs/' +
    APretrainJobId, AAdminToken, '', LCode, LBody, LError) and
    (LCode = 200) and JsonStringField(LBody, 'job_status', LValue) and
    (LValue = 'succeeded'),
    'Themis pretraining job was not durable across restart');
  Check(AClient.RawJsonRequest('GET', '/v1/admin/themis/jobs/' +
    ALearnJobId, AAdminToken, '', LCode, LBody, LError) and
    (LCode = 200) and JsonStringField(LBody, 'job_status', LValue) and
    (LValue = 'succeeded') and
    JsonStringField(LBody, 'graph_id', LValue) and (LValue = AGraphId),
    'Themis graph job was not durable across restart');
end;

function FindRevisionInfo(const ARevs: TServiceModelRevisionInfos;
  const ARevisionId: String; out AInfo: TServiceModelRevisionInfo): Boolean;
var
  LIndex: Integer;
begin
  AInfo := Default(TServiceModelRevisionInfo);
  for LIndex := 0 to High(ARevs) do
  begin
    if ARevs[LIndex].RevisionId = ARevisionId then
    begin
      AInfo := ARevs[LIndex];
      Exit(True);
    end;
  end;
  Result := False;
end;

function StringArrayContains(const AItems: TArgoRevisionIDs;
  const AValue: String): Boolean;
var
  LIndex: Integer;
begin
  for LIndex := 0 to High(AItems) do
  begin
    if AItems[LIndex] = AValue then
    begin
      Exit(True);
    end;
  end;
  Result := False;
end;

function BranchesContainId(const ABranches: TServiceBranchInfos;
  const ABranchId: String): Boolean;
var
  LIndex: Integer;
begin
  for LIndex := 0 to High(ABranches) do
  begin
    if ABranches[LIndex].BranchId = ABranchId then
    begin
      Exit(True);
    end;
  end;
  Result := False;
end;

procedure VerifyGraphNodesBoundToRevision(const AArgoRoot, ARevisionId: String;
  const AGraph: TReplyGraph);
var
  LIndex: Integer;
  LIsland: TMuseIsland;
  LStore: TArgoStore;
begin
  LStore := TArgoStore.Create(AArgoRoot, ARevisionId, 16);
  try
    Check(LStore.OpenStatus = rsReady,
      'Could not open target revision for node verification: ' + ARevisionId);
    Check(Length(AGraph.Nodes) > 0,
      'Expected at least one node in forked reply graph');
    for LIndex := 0 to High(AGraph.Nodes) do
    begin
      if AGraph.Nodes[LIndex].Source <> 0 then
      begin
        Check(LStore.ReadIsland(AGraph.Nodes[LIndex].Source,
          LIsland) = rsReady,
          'Forked graph Source island missing in target revision');
      end;
      if AGraph.Nodes[LIndex].Target <> 0 then
      begin
        Check(LStore.ReadIsland(AGraph.Nodes[LIndex].Target,
          LIsland) = rsReady,
          'Forked graph Target island missing in target revision');
      end;
    end;
  finally
    LStore.Free;
  end;
end;

function WaitForHealth(const AClient: TMuseServiceHttpClient;
  const ATimeoutMs: Integer): Boolean;
var
  LDeadline: QWord;
  LError: String;
  LProtocol: Integer;
begin
  LDeadline := GetTickCount64 + QWord(ATimeoutMs);
  repeat
    if AClient.Health(LProtocol, LError) and
        (LProtocol = MuseServiceProtocolVersion) then
    begin
      Exit(True);
    end;
    Sleep(25);
  until GetTickCount64 >= LDeadline;
  Result := False;
end;

procedure VerifyInterruptedJobReconciliation(const ARoot: String);
var
  LAlready: Boolean;
  LCancelId: String;
  LCount: Integer;
  LError: String;
  LExisting: TServiceLearningJob;
  LJob: TServiceLearningJob;
  LQueuedId: String;
  LRunningId: String;
  LStore: TMuseServiceStore;
  LTerminalId: String;

  procedure CreateJob(const ARequestId: String;
    const AStatus: TServiceJobStatus; const AFinishedUtc: Int64;
    out AJobId: String);
  begin
    LJob := Default(TServiceLearningJob);
    LJob.RequestId := ARequestId;
    LJob.RequestSignature := ARequestId + '_signature';
    LJob.ModelId := 'reconcile-model';
    LJob.TargetRevision := ARequestId + '_revision';
    LJob.Status := AStatus;
    LJob.Phase := 'original';
    LJob.FinishedUtc := AFinishedUtc;
    Check(LStore.CreateLearningJob(LJob, LAlready, LExisting,
      LError) = sssOk, 'Could not prepare reconciliation job: ' + LError);
    Check(not LAlready, 'Reconciliation fixture job unexpectedly replayed');
    AJobId := LJob.JobId;
  end;

  procedure CheckJob(const AJobId: String; const AStatus: TServiceJobStatus;
    const APhase: String; const AFinished: Boolean);
  begin
    Check(LStore.FindLearningJob(AJobId, LJob, LError) = sssOk,
      'Could not read reconciled job: ' + LError);
    Check((LJob.Status = AStatus) and (LJob.Phase = APhase),
      'Reconciled job status or phase mismatch');
    if AFinished then
    begin
      Check(LJob.FinishedUtc > 0,
        'Reconciled job did not receive a finish timestamp');
    end;
  end;

begin
  LStore := TMuseServiceStore.Create(
    IncludeTrailingPathDelimiter(ARoot) + 'reconcile-store');
  try
    CreateJob('queued', sjQueued, 0, LQueuedId);
    CreateJob('running', sjRunning, 0, LRunningId);
    CreateJob('cancel', sjCancelRequested, 0, LCancelId);
    CreateJob('terminal', sjSucceeded, 123, LTerminalId);
    Check(LStore.ReconcileInterruptedLearningJobs(LCount,
      LError) = sssOk, 'Interrupted job reconciliation failed: ' + LError);
    Check(LCount = 3, 'Interrupted job reconciliation count mismatch');
    CheckJob(LQueuedId, sjFailed, 'failed', True);
    Check(Pos('interrupted by service restart', LJob.ErrorMessage) > 0,
      'Queued job lost its restart interruption reason');
    CheckJob(LRunningId, sjFailed, 'failed', True);
    CheckJob(LCancelId, sjCancelled, 'cancelled', True);
    CheckJob(LTerminalId, sjSucceeded, 'original', True);
    Check(LJob.FinishedUtc = 123,
      'Reconciliation changed an already-terminal job');
    Check(LStore.ReconcileInterruptedLearningJobs(LCount,
      LError) = sssOk, 'Second reconciliation failed: ' + LError);
    Check(LCount = 0, 'Second reconciliation was not idempotent');
  finally
    LStore.Free;
  end;
  WriteLn('interrupted-job-reconciliation=PASS count=3 idempotent=PASS');
end;

procedure RunHarnessJourney(const ARoot, ADaemonExe: String);
var
  LAcc: TServiceAccountInfo;
  LAdminToken: String;
  LAliceToken: String;
  LArgoAlpha: String;
  LArgoBeta: String;
  LAudit: TServiceReleaseAuditEntry;
  LAuditEntries: TServiceReleaseAuditEntries;
  LBobToken: String;
  LBranch: TServiceBranchInfo;
  LBranchA: TServiceBranchInfo;
  LBranchB: TServiceBranchInfo;
  LBranchBId: String;
  LBranchBob: TServiceBranchInfo;
  LBranchFork: TServiceBranchInfo;
  LBranchForkV3: TServiceBranchInfo;
  LBranchFresh: TServiceBranchInfo;
  LBranchV4Arch: TServiceBranchInfo;
  LBranchV4ArchId: String;
  LBranchV4Live: TServiceBranchInfo;
  LBranches: TServiceBranchInfos;
  LBytes267: TBytes;
  LClient: TMuseServiceHttpClient;
  LCode: Integer;
  LCol: TServiceCollection;
  LColCheck: TServiceCollection;
  LCols: TServiceCollections;
  LCountBefore: Integer;
  LCounter: TCountingReaderProvider;
  LCurDef: String;
  LDaemon: TProcess;
  LDefRev: String;
  LDiff: TServiceCollectionDiff;
  LError: String;
  LForkReq: TServiceForkRequest;
  LGenReq: TServiceGenerateRequest;
  LGenResp: TServiceGenerateResponse;
  LHasCollect: Boolean;
  LHasConflict: Boolean;
  LHasPublish: Boolean;
  LHasRollback: Boolean;
  LHasher: IMusePasswordHasher;
  LHoldoutId: Cardinal;
  LIndex: Integer;
  LItem: TServiceSourceItem;
  LJob: TServiceLearningJob;
  LJobCancel: TServiceLearningJob;
  LJobDup: TServiceLearningJob;
  LJobId: String;
  LJobReq: TServiceJobRequest;
  LJobs: TServiceLearningJobs;
  LMgrAlpha: String;
  LMgrBeta: String;
  LModels: TServiceModelInfos;
  LPort1: Word;
  LPort2: Word;
  LProtected: TArgoRevisionIDs;
  LProviderIntf: IMuseServiceReaderProvider;
  LRawBody: String;
  LReceived: Int64;
  LRemoved: Integer;
  LRevInfo: TServiceModelRevisionInfo;
  LRevs: TServiceModelRevisionInfos;
  LSel1: TServiceSelection;
  LSelCheck: TServiceSelection;
  LSels: TServiceSelections;
  LServer: TMuseServiceHttpServer;
  LService: TMuseService;
  LSecondService: TMuseService;
  LSecondServiceRejected: Boolean;
  LServiceRoot: String;
  LStoreCheck: TArgoStore;
  LT1: TServiceGenerateResponse;
  LT2: TServiceGenerateResponse;
  LT3: TServiceGenerateResponse;
  LThemisBody: String;
  LThemisBytes: TBytes;
  LThemisContentId: String;
  LThemisDefault: String;
  LThemisGraphId: String;
  LThemisJobId: String;
  LThemisJobReplayId: String;
  LThemisLearnJobId: String;
  LThemisProfileId: String;
  LThemisDigest: String;
  LThemisRequest: String;
  LThemisRevisionCount: Integer;
  LThemisValue: Int64;
  LTotal: Integer;
  LTurn: TServiceTurnInfo;
  LTurns: TServiceTurnInfos;
  LTurnsPage1: TServiceTurnInfos;
  LTurnsPage2: TServiceTurnInfos;
  LUploadId: String;
  LWebRoot: String;
begin
  Check(ForceDirectories(ARoot), 'Could not create harness root: ' + ARoot);
  VerifyInterruptedJobReconciliation(ARoot);
  LServiceRoot := IncludeTrailingPathDelimiter(ARoot) + 'service-root';
  BuildHarnessModels(ARoot, LMgrAlpha, LArgoAlpha, LMgrBeta, LArgoBeta);
  CreateStaticWebRoot(ARoot, LWebRoot);
  LBytes267 := BuildBytes267Fixture;

  LPort1 := HarnessTestPort(1);
  LPort2 := HarnessTestPort(2);
  LHasher := TArgon2idPasswordHasher.Create(256, 1, 1);

  LService := TMuseService.Create(LServiceRoot, LHasher, 64);
  LSecondService := nil;
  LSecondServiceRejected := False;
  try
    LSecondService := TMuseService.Create(LServiceRoot, LHasher, 64);
  except
    on Exception do
    begin
      LSecondServiceRejected := True;
    end;
  end;
  LSecondService.Free;
  Check(LSecondServiceRejected,
    'A second live service owner opened the same durable root');
  LServer := TMuseServiceHttpServer.Create(LService, LPort1, True);
  LServer.WebRoot := LWebRoot;
  Check(LServer.Start(LError), 'Harness HTTP server failed to start: ' +
    LError);
  LClient := TMuseServiceHttpClient.Create(LServer.BaseURL);
  try
    { 1. Static same-origin WebRoot + security headers + account setup. }
    VerifyStaticWebRoot(LClient);

    Check(LClient.BootstrapAdmin('admin', 'Harness#Admin!1', LAcc,
      LError) = ssOk, 'BootstrapAdmin failed: ' + LError);
    Check(LClient.SignIn('admin', 'Harness#Admin!1', LAdminToken, LAcc,
      LError) = ssOk, 'Admin SignIn failed: ' + LError);
    Check(LClient.CreateAccount(LAdminToken, 'alice', 'Alice#Pass!1', srUser,
      LAcc, LError) = ssOk, 'Create alice failed: ' + LError);
    Check(LClient.CreateAccount(LAdminToken, 'bob', 'Bob#Pass!1', srUser,
      LAcc, LError) = ssOk, 'Create bob failed: ' + LError);
    Check(LClient.SignIn('alice', 'Alice#Pass!1', LAliceToken, LAcc,
      LError) = ssOk, 'Alice SignIn failed: ' + LError);
    Check(LClient.SignIn('bob', 'Bob#Pass!1', LBobToken, LAcc,
      LError) = ssOk, 'Bob SignIn failed: ' + LError);
    Check(LClient.RegisterModel(LAdminToken, 'alpha', LMgrAlpha, LArgoAlpha,
      LError) = ssOk, 'Register alpha failed: ' + LError);
    Check(LClient.RegisterModel(LAdminToken, 'beta-v3', LMgrBeta, LArgoBeta,
      LError) = ssOk, 'Register beta-v3 failed: ' + LError);
    WriteLn('setup-static-webroot=PASS');

    { 2. M15 Multi-chat workspace, zero-Argo-open search, pagination,
         archive/restore, and cross-user/admin isolation. }
    Check(LClient.RawJsonRequest('POST', '/v1/branches', LAliceToken,
      '{"model_id":"alpha","revision_id":"rev1","title":"Harbor Notes"}',
      LCode, LRawBody, LError) and (LCode = 200) and
      (Pos('"Harbor Notes"', LRawBody) > 0),
      'POST /v1/branches with optional title failed');
    Check(LClient.SearchBranches(LAliceToken, 'Harbor Notes', False,
      LBranches, LError) = ssOk, 'Search newly titled branch failed');
    Check(Length(LBranches) = 1, 'Expected 1 branch named Harbor Notes');
    LBranchA := LBranches[0];
    Check(LBranchA.Title = 'Harbor Notes', 'Branch A title mismatch');

    LGenReq := Default(TServiceGenerateRequest);
    LGenReq.BranchId := LBranchA.BranchId;
    LGenReq.RequestId := 'm15_a_t1';
    LGenReq.ModelId := 'alpha';
    LGenReq.RevisionId := 'rev1';
    LGenReq.PromptBytes := 'rain dry';
    LGenReq.DeclaredByteLength := Length(LGenReq.PromptBytes);
    LGenReq.UseOptions := True;
    LGenReq.Options := DefaultGenerationOptions;
    LGenReq.Options.Seed := 11;
    Check(LClient.GenerateTurn(LAliceToken, LGenReq, LT1) = ssOk,
      'Branch A turn 1 failed: ' + LT1.ErrorMessage);
    Check(LT1.Committed, 'Branch A turn 1 did not commit');

    LGenReq.RequestId := 'm15_a_t2';
    LGenReq.ParentTurnId := LT1.TurnId;
    LGenReq.PromptBytes := 'dawn';
    LGenReq.DeclaredByteLength := Length(LGenReq.PromptBytes);
    Check(LClient.GenerateTurn(LAliceToken, LGenReq, LT2) = ssOk,
      'Branch A turn 2 failed: ' + LT2.ErrorMessage);
    Check(LT2.Committed, 'Branch A turn 2 did not commit');

    LGenReq.RequestId := 'm15_a_t3';
    LGenReq.ParentTurnId := LT2.TurnId;
    LGenReq.PromptBytes := 'lantern';
    LGenReq.DeclaredByteLength := Length(LGenReq.PromptBytes);
    Check(LClient.GenerateTurn(LAliceToken, LGenReq, LT3) = ssOk,
      'Branch A turn 3 failed: ' + LT3.ErrorMessage);
    Check(LT3.Committed, 'Branch A turn 3 did not commit');

    Check(LClient.CreateBranch(LAliceToken, 'alpha', 'rev1', LBranchB,
      LError) = ssOk, 'Create Branch B failed: ' + LError);
    LBranchBId := LBranchB.BranchId;
    Check(LClient.RenameBranch(LAliceToken, LBranchBId, 'Clockwork Sketch',
      LBranchB, LError) = ssOk, 'Rename Branch B failed: ' + LError);
    Check(LBranchB.Title = 'Clockwork Sketch', 'Branch B title mismatch');
    LGenReq := Default(TServiceGenerateRequest);
    LGenReq.BranchId := LBranchB.BranchId;
    LGenReq.RequestId := 'm15_b_t1';
    LGenReq.ModelId := 'alpha';
    LGenReq.RevisionId := 'rev1';
    LGenReq.PromptBytes := 'river';
    LGenReq.DeclaredByteLength := Length(LGenReq.PromptBytes);
    Check(LClient.GenerateTurn(LAliceToken, LGenReq, LGenResp) = ssOk,
      'Branch B turn 1 failed: ' + LGenResp.ErrorMessage);

    Check(LClient.CreateBranch(LBobToken, 'alpha', 'rev1', LBranchBob,
      LError) = ssOk, 'Bob CreateBranch failed: ' + LError);
    LBranchBId := LBranchBob.BranchId;
    Check(LClient.RenameBranch(LBobToken, LBranchBId, 'Bob Secret Harbor',
      LBranchBob, LError) = ssOk, 'Bob RenameBranch failed: ' + LError);
    LGenReq := Default(TServiceGenerateRequest);
    LGenReq.BranchId := LBranchBob.BranchId;
    LGenReq.RequestId := 'm15_bob_t1';
    LGenReq.ModelId := 'alpha';
    LGenReq.RevisionId := 'rev1';
    LGenReq.PromptBytes := 'harbor';
    LGenReq.DeclaredByteLength := Length(LGenReq.PromptBytes);
    Check(LClient.GenerateTurn(LBobToken, LGenReq, LGenResp) = ssOk,
      'Bob turn 1 failed: ' + LGenResp.ErrorMessage);

    { Zero-Argo-open proof during list, search, and paginated history. }
    LCounter := TCountingReaderProvider.Create;
    LProviderIntf := LCounter;
    LService.ReaderProvider := LProviderIntf;
    try
      Check(LClient.ListBranches(LAliceToken, LBranches, LError) = ssOk,
        'ListBranches failed: ' + LError);
      Check(Length(LBranches) = 2, 'Alice should see 2 branches');
      Check(LClient.SearchBranches(LAliceToken, 'Harbor', False, LBranches,
        LError) = ssOk, 'Alice search Harbor failed: ' + LError);
      Check((Length(LBranches) = 1) and
        (LBranches[0].BranchId = LBranchA.BranchId),
        'Alice search leaked or missed Harbor branch');
      Check(LClient.SearchBranches(LAliceToken, 'lantern', False, LBranches,
        LError) = ssOk, 'Alice content search lantern failed: ' + LError);
      Check((Length(LBranches) = 1) and
        (LBranches[0].BranchId = LBranchA.BranchId),
        'Content search by turn bytes failed');
      Check(LClient.ListBranchTurnsPaged(LAliceToken, LBranchA.BranchId,
        0, 2, LTurnsPage1, LTotal, LError) = ssOk,
        'Paged turns page 1 failed: ' + LError);
      Check((LTotal = 3) and (Length(LTurnsPage1) = 2) and
        (LTurnsPage1[0].TurnId = LT1.TurnId) and
        (LTurnsPage1[1].TurnId = LT2.TurnId),
        'Page 1 turn slice mismatch');
      Check(LClient.ListBranchTurnsPaged(LAliceToken, LBranchA.BranchId,
        2, 2, LTurnsPage2, LTotal, LError) = ssOk,
        'Paged turns page 2 failed: ' + LError);
      Check((LTotal = 3) and (Length(LTurnsPage2) = 1) and
        (LTurnsPage2[0].TurnId = LT3.TurnId),
        'Page 2 turn slice mismatch');
      Check(LCounter.OpenCount = 0,
        'List/search/paginate opened Argo storage unexpectedly');
    finally
      LService.ReaderProvider := nil;
      LProviderIntf := nil;
    end;

    { Owner isolation on search, rename, archive, delete, GET checkpoint. }
    Check(LClient.SearchBranches(LBobToken, 'Harbor', True, LBranches,
      LError) = ssOk, 'Bob search failed');
    Check((Length(LBranches) = 1) and
      (LBranches[0].BranchId = LBranchBob.BranchId),
      'Bob search saw Alice branch');
    Check(LClient.SearchBranches(LAdminToken, 'Harbor', True, LBranches,
      LError) = ssOk, 'Admin search failed');
    Check(Length(LBranches) = 0,
      'Admin search exposed user private chats');
    Check(LClient.RenameBranch(LBobToken, LBranchA.BranchId, 'Hijack',
      LBranch, LError) = ssForbidden, 'Bob renamed Alice branch');
    Check(LClient.ArchiveBranch(LAdminToken, LBranchA.BranchId, True,
      LBranch, LError) = ssForbidden, 'Admin archived Alice branch');
    Check(LClient.DeleteBranch(LBobToken, LBranchA.BranchId,
      LError) = ssForbidden, 'Bob deleted Alice branch');
    Check(LClient.DeleteBranch(LAdminToken, LBranchA.BranchId,
      LError) = ssForbidden, 'Admin deleted Alice branch');
    Check(LClient.RawJsonRequest('GET', '/v1/turns/' + LT2.TurnId +
      '/checkpoint', LAliceToken, '', LCode, LRawBody, LError) and
      (LCode = 200) and (Pos('"snapshot_base64"', LRawBody) > 0),
      'GET /v1/turns/<id>/checkpoint failed for owner');
    Check(LClient.RawJsonRequest('GET', '/v1/turns/' + LT2.TurnId +
      '/checkpoint', LBobToken, '', LCode, LRawBody, LError) and
      (LCode = 403), 'GET /v1/turns/<id>/checkpoint allowed Bob');
    Check(LClient.RawJsonRequest('GET', '/v1/turns/' + LT2.TurnId +
      '/checkpoint', LAdminToken, '', LCode, LRawBody, LError) and
      (LCode = 403), 'GET /v1/turns/<id>/checkpoint allowed Admin');

    { Rename, Archive, Default exclusion, IncludeArchived, Restore. }
    LBranchBId := LBranchB.BranchId;
    Check(LClient.RenameBranch(LAliceToken, LBranchBId, 'Clockwork Revised',
      LBranchB, LError) = ssOk, 'Rename Branch B failed');
    Check(LBranchB.Title = 'Clockwork Revised', 'Updated title missing');
    Check(LClient.ArchiveBranch(LAliceToken, LBranchBId, True, LBranchB,
      LError) = ssOk, 'Archive Branch B failed');
    Check(LBranchB.Archived, 'Branch B archived flag false');
    Check(LClient.SearchBranches(LAliceToken, '', False, LBranches,
      LError) = ssOk, 'Active search after archive failed');
    Check(not BranchesContainId(LBranches, LBranchB.BranchId),
      'Archived branch appeared in active search');
    Check(LClient.SearchBranches(LAliceToken, '', True, LBranches,
      LError) = ssOk, 'Archived-included search failed');
    Check(BranchesContainId(LBranches, LBranchB.BranchId),
      'Archived branch missing from include_archived search');
    Check(LClient.ArchiveBranch(LAliceToken, LBranchBId, False, LBranchB,
      LError) = ssOk, 'Restore Branch B failed');
    Check(not LBranchB.Archived, 'Restored branch still marked archived');
    WriteLn('m15-workspace-isolation=PASS argo-opens=0');

    { 3. M16 Model switching: start fresh vs branch with history across
         revisions and models, idempotent replay, fail-closed abort, and
         M15 parent delete preserving surviving child lineage. }
    Check(LClient.CreateBranch(LAliceToken, 'alpha', 'rev2', LBranchFresh,
      LError) = ssOk, 'Start-fresh CreateBranch on rev2 failed: ' + LError);
    LGenReq := Default(TServiceGenerateRequest);
    LGenReq.BranchId := LBranchFresh.BranchId;
    LGenReq.RequestId := 'm16_fresh_1';
    LGenReq.ModelId := 'alpha';
    LGenReq.RevisionId := 'rev2';
    LGenReq.PromptBytes := 'clockwork';
    LGenReq.DeclaredByteLength := Length(LGenReq.PromptBytes);
    Check(LClient.GenerateTurn(LAliceToken, LGenReq, LGenResp) = ssOk,
      'Start-fresh rev2 generation failed: ' + LGenResp.ErrorMessage);
    Check(LGenResp.Committed and (LGenResp.ParentTurnId = '') and
      (LGenResp.RevisionId = 'rev2'), 'Start-fresh metadata mismatch');

    { A deleted conversation is not resurrected by replaying its original
      request ID when the first request selected no explicit branch or
      parent. }
    LGenReq := Default(TServiceGenerateRequest);
    LGenReq.RequestId := 'm16_deleted_auto_branch_replay';
    LGenReq.ModelId := 'alpha';
    LGenReq.RevisionId := 'rev2';
    LGenReq.PromptBytes := 'clockwork';
    LGenReq.DeclaredByteLength := Length(LGenReq.PromptBytes);
    Check(LClient.GenerateTurn(LAliceToken, LGenReq, LGenResp) = ssOk,
      'Auto-branch generation for replay lifecycle failed');
    LBranchBId := LGenResp.BranchId;
    Check(LClient.DeleteBranch(LAliceToken, LBranchBId,
      LError) = ssOk, 'Delete auto-created branch failed: ' + LError);
    Check(LClient.GenerateTurn(LAliceToken, LGenReq, LGenResp) = ssConflict,
      'Deleted fresh branch request replay did not conflict');
    Check((not LGenResp.Committed) and (LGenResp.TurnId = '') and
      (Length(LGenResp.ReplyBytes) = 0),
      'Deleted branch replay returned the removed conversation turn');

    { A pre-created empty branch is a fresh root, not an implicit way to
      attach an arbitrary turn from another branch. }
    Check(LClient.CreateBranch(LAliceToken, 'alpha', 'rev1', LBranch,
      LError) = ssOk, 'Create empty branch for lineage check failed');
    LBranchBId := LBranch.BranchId;
    LGenReq := Default(TServiceGenerateRequest);
    LGenReq.BranchId := LBranchBId;
    LGenReq.ParentTurnId := LT2.TurnId;
    LGenReq.RequestId := 'm16_empty_branch_foreign_parent';
    LGenReq.ModelId := 'alpha';
    LGenReq.RevisionId := 'rev1';
    LGenReq.PromptBytes := 'dawn';
    LGenReq.DeclaredByteLength := Length(LGenReq.PromptBytes);
    Check(LClient.GenerateTurn(LAliceToken, LGenReq, LGenResp) = ssConflict,
      'Empty branch accepted a parent from another branch');
    Check((LClient.GetBranch(LAliceToken, LBranchBId, LBranch,
      LError) = ssOk) and (LBranch.TipTurnId = ''),
      'Rejected cross-branch parent changed the empty branch');

    { Contextual fork from Branch A turn 2 (alpha/rev1 -> alpha/rev2). }
    LForkReq := Default(TServiceForkRequest);
    LForkReq.SourceBranchId := LBranchA.BranchId;
    LForkReq.SourceTurnId := LT2.TurnId;
    LForkReq.RequestId := 'm16_fork_rev1_to_rev2';
    LForkReq.TargetModelId := 'alpha';
    LForkReq.TargetRevisionId := 'rev2';
    LForkReq.Title := 'Forked to rev2';
    LForkReq.PromptBytes := 'dawn';
    LForkReq.DeclaredByteLength := Length(LForkReq.PromptBytes);
    LForkReq.UseOptions := True;
    LForkReq.Options := DefaultGenerationOptions;
    LForkReq.Options.Seed := 17;
    Check(LClient.ForkBranchFromTurn(LAliceToken, LForkReq, LBranchFork,
      LGenResp) = ssOk, 'Contextual fork rev1->rev2 failed: ' +
      LGenResp.ErrorMessage);
    Check(LGenResp.Committed and (not LGenResp.IdempotentReplay) and
      (LBranchFork.BranchId <> LBranchA.BranchId) and
      (LBranchFork.ParentBranchId = LBranchA.BranchId) and
      (LBranchFork.ForkParentTurnId = LT2.TurnId) and
      (LBranchFork.RevisionId = 'rev2') and
      (LBranchFork.Title = 'Forked to rev2') and
      LGenResp.Diagnostic.Rebound,
      'Contextual fork metadata or rebound diagnostic mismatch');
    VerifyGraphNodesBoundToRevision(LArgoAlpha, 'rev2', LGenResp.Graph);

    { Original Branch A tip and turns remain untouched. }
    Check(LClient.GetBranch(LAliceToken, LBranchA.BranchId, LBranch,
      LError) = ssOk, 'GetBranch A after fork failed');
    Check(LBranch.TipTurnId = LT3.TurnId, 'Fork altered parent branch tip');

    { Fork inherits full turn lineage: LT1 -> LT2 -> forked turn. }
    Check(LClient.ListBranchTurns(LAliceToken, LBranchFork.BranchId, LTurns,
      LError) = ssOk, 'ListBranchTurns on fork failed');
    Check((Length(LTurns) = 3) and (LTurns[0].TurnId = LT1.TurnId) and
      (LTurns[1].TurnId = LT2.TurnId) and
      (LTurns[2].TurnId = LGenResp.TurnId),
      'Forked branch did not preserve inherited turn lineage');

    { Idempotent replay of exact same fork RequestId creates no duplicate. }
    Check(LClient.ListBranches(LAliceToken, LBranches, LError) = ssOk,
      'ListBranches before fork replay failed');
    LCountBefore := Length(LBranches);
    Check(LClient.ForkBranchFromTurn(LAliceToken, LForkReq, LBranch,
      LGenResp) = ssOk, 'Idempotent fork replay failed');
    Check(LGenResp.IdempotentReplay and
      (LBranch.BranchId = LBranchFork.BranchId),
      'Fork replay did not return existing forked branch');
    Check(LClient.ListBranches(LAliceToken, LBranches, LError) = ssOk,
      'ListBranches after fork replay failed');
    Check(Length(LBranches) = LCountBefore,
      'Idempotent fork replay created a duplicate branch');

    { Cross-model contextual fork from alpha/rev1 onto Argo v3 beta-v3/rev1. }
    LForkReq := Default(TServiceForkRequest);
    LForkReq.SourceTurnId := LT2.TurnId;
    LForkReq.RequestId := 'm16_fork_to_betav3';
    LForkReq.TargetModelId := 'beta-v3';
    LForkReq.TargetRevisionId := 'rev1';
    LForkReq.Title := 'Forked to beta-v3';
    LForkReq.PromptBytes := 'harbor';
    LForkReq.DeclaredByteLength := Length(LForkReq.PromptBytes);
    LForkReq.UseOptions := True;
    LForkReq.Options := DefaultGenerationOptions;
    LForkReq.Options.Seed := 19;
    LForkReq.Options.CloudLookup := DefaultCloudLookupLimits;
    LForkReq.Options.CloudLookup.Enabled := True;
    Check(LClient.ForkBranchFromTurn(LAliceToken, LForkReq, LBranchForkV3,
      LGenResp) = ssOk, 'Cross-model v3 fork failed: ' +
      LGenResp.ErrorMessage);
    Check(LGenResp.Committed and (LBranchForkV3.ModelId = 'beta-v3') and
      (LBranchForkV3.RevisionId = 'rev1') and LGenResp.Diagnostic.Rebound,
      'Cross-model v3 fork metadata mismatch');
    VerifyGraphNodesBoundToRevision(LArgoBeta, 'rev1', LGenResp.Graph);

    { Fail-closed fork on missing revision leaves branch count unchanged. }
    Check(LClient.ListBranches(LAliceToken, LBranches, LError) = ssOk,
      'ListBranches before missing fork failed');
    LCountBefore := Length(LBranches);
    LForkReq := Default(TServiceForkRequest);
    LForkReq.SourceTurnId := LT2.TurnId;
    LForkReq.RequestId := 'm16_fork_missing';
    LForkReq.TargetModelId := 'alpha';
    LForkReq.TargetRevisionId := 'rev-missing';
    LForkReq.PromptBytes := 'dawn';
    LForkReq.DeclaredByteLength := 4;
    Check(LClient.ForkBranchFromTurn(LAliceToken, LForkReq, LBranch,
      LGenResp) = ssNotFound, 'Missing-target fork did not return ssNotFound');
    Check(not LGenResp.Committed, 'Missing-target fork committed');
    Check(LClient.ListBranches(LAliceToken, LBranches, LError) = ssOk,
      'ListBranches after missing fork failed');
    Check(Length(LBranches) = LCountBefore,
      'Failed fork leaked a partial branch');

    { Cross-user/Admin fork denial + malformed byte_length rejection. }
    LForkReq.TargetRevisionId := 'rev2';
    LForkReq.RequestId := 'm16_bob_forbidden';
    Check(LClient.ForkBranchFromTurn(LBobToken, LForkReq, LBranch,
      LGenResp) = ssForbidden, 'Bob forked Alice turn');
    Check(LClient.ForkBranchFromTurn(LAdminToken, LForkReq, LBranch,
      LGenResp) = ssForbidden, 'Admin forked Alice turn');
    Check(LClient.RawJsonRequest('POST', '/v1/branches/fork', LAliceToken,
      '{"parent_turn_id":"' + LT2.TurnId + '","model_id":"alpha",' +
      '"revision_id":"rev2","byte_length":99,"payload_base64":"' +
      EncodeWireBase64(RawToBytes('dawn')) + '"}',
      LCode, LRawBody, LError) and (LCode = 400) and
      (Pos('"invalid_request"', LRawBody) > 0),
      'Fork with mismatched byte_length was accepted');

    { M15 parent branch deletion hides parent while preserving child. }
    Check(LClient.DeleteBranch(LAliceToken, LBranchA.BranchId,
      LError) = ssOk, 'Delete parent Branch A failed: ' + LError);
    Check(LClient.GetBranch(LAliceToken, LBranchA.BranchId, LBranch,
      LError) = ssForbidden, 'Deleted parent branch remained readable');
    Check(LClient.SearchBranches(LAliceToken, 'Harbor Notes', True,
      LBranches, LError) = ssOk, 'Search after delete failed');
    Check(not BranchesContainId(LBranches, LBranchA.BranchId),
      'Deleted parent branch appeared in search');
    Check(LClient.ListBranchTurns(LAliceToken, LBranchFork.BranchId, LTurns,
      LError) = ssOk, 'Surviving child turns failed after parent delete');
    Check((Length(LTurns) = 3) and (LTurns[0].TurnId = LT1.TurnId) and
      (LTurns[1].TurnId = LT2.TurnId),
      'Parent delete broke surviving child inherited turns');
    Check(LClient.GetTurn(LAliceToken, LT2.TurnId, LTurn, LError) = ssOk,
      'Inherited ancestor turn became inaccessible after parent delete');
    LGenReq := Default(TServiceGenerateRequest);
    LGenReq.BranchId := LBranchFork.BranchId;
    LGenReq.ParentTurnId := LTurns[2].TurnId;
    LGenReq.RequestId := 'm16_child_continue_after_parent_delete';
    LGenReq.ModelId := 'alpha';
    LGenReq.RevisionId := 'rev2';
    LGenReq.PromptBytes := 'tower';
    LGenReq.DeclaredByteLength := Length(LGenReq.PromptBytes);
    Check(LClient.GenerateTurn(LAliceToken, LGenReq, LGenResp) = ssOk,
      'Continuing child after parent delete failed: ' + LGenResp.ErrorMessage);
    Check(LGenResp.Committed, 'Child continuation did not commit');
    WriteLn('m16-contextual-branching=PASS');

    { 4. M17 Admin source collections, chunked binary upload (267 B + 0 B),
         diff classifications, and immutable frozen selection. }
    Check(LClient.CreateCollection(LAliceToken, 'alpha', 'Unauthorized',
      LCol, LError) = ssForbidden, 'Ordinary user created collection');
    Check(LClient.ListCollections(LAliceToken, 'alpha', LCols,
      LError) = ssForbidden, 'Ordinary user listed collections');
    Check(LClient.ListSelections(LAliceToken, 'alpha', LSels,
      LError) = ssForbidden, 'Ordinary user listed selections');

    Check(LClient.CreateCollection(LAdminToken, 'alpha', 'Release Batch 3',
      LCol, LError) = ssOk, 'Admin CreateCollection failed: ' + LError);
    Check(LClient.ListCollections(LAdminToken, 'alpha', LCols,
      LError) = ssOk, 'Admin ListCollections failed: ' + LError);
    Check(Length(LCols) = 1, 'Expected 1 collection for alpha');

    { Malformed chunk byte_length rejected cleanly with 400. }
    Check(LClient.StartSourceUpload(LAdminToken, LCol.CollectionId,
      'bad.bin', 'contrib_bad', 17, False, LUploadId, LError) = ssOk,
      'Start upload for bad-length probe failed: ' + LError);
    Check(LClient.AppendSourceChunk(LAdminToken, LCol.CollectionId,
      LUploadId, SliceBytes(LBytes267, 0, 17), 20, LReceived,
      LError) = ssInvalidRequest,
      'Mismatched chunk byte_length was accepted');

    { Exact 267-byte fixture uploaded in 3 unequal chunks (17, 113, 137). }
    Check(UploadChunkedSource(LClient, LAdminToken, LCol.CollectionId,
      'bytes.bin', 'contrib_bytes267', LBytes267, [17, 113, 137], False,
      LItem) = ssOk, 'Chunked 267-byte upload failed');
    Check((LItem.ByteLength = 267) and
      (LItem.ContentId = CExpectedBytes267Sha256),
      'Chunked 267-byte SHA-256 did not match one-shot digest');

    { Exact 0-byte file upload. }
    Check(UploadChunkedSource(LClient, LAdminToken, LCol.CollectionId,
      'empty.bin', 'contrib_empty0', nil, [], False, LItem) = ssOk,
      '0-byte source upload failed');
    Check((LItem.ByteLength = 0) and
      (LItem.ContentId = CExpectedEmptySha256),
      '0-byte source digest mismatch');

    { Unchanged base source, duplicate content, new source, reserved eval. }
    Check(UploadChunkedSource(LClient, LAdminToken, LCol.CollectionId,
      'base.txt', 'doc_alpha_base', RawToBytes(CDocAlphaBase), [64, 512],
      False, LItem) = ssOk, 'Unchanged source upload failed');
    Check(UploadChunkedSource(LClient, LAdminToken, LCol.CollectionId,
      'bytes-copy.bin', 'contrib_dup_bytes267', LBytes267, [100, 167],
      False, LItem) = ssOk, 'Duplicate content upload failed');
    Check(UploadChunkedSource(LClient, LAdminToken, LCol.CollectionId,
      'new-harbor.txt', 'contrib_new_harbor', RawToBytes(CDocNewHarbor),
      [40, 256], False, LItem) = ssOk, 'New harbor source upload failed');
    Check(UploadChunkedSource(LClient, LAdminToken, LCol.CollectionId,
      'eval-holdout.txt', 'contrib_eval_holdout', RawToBytes(CDocHoldoutEval),
      [32, 256], True, LItem) = ssOk, 'Reserved eval upload failed');
    Check(LItem.ReservedForEval, 'ReservedForEval flag not preserved');

    { Ordinary user denied diff & freeze on real collection ID. }
    Check(LClient.DiffCollection(LAliceToken, LCol.CollectionId, 'rev2',
      LDiff, LError) = ssForbidden, 'Ordinary user diffed collection');
    Check(LClient.FreezeSelection(LAliceToken, LCol.CollectionId, 'rev2',
      LSel1, LError) = ssForbidden, 'Ordinary user froze selection');

    { Diff against rev2 classifies unchanged, new, duplicate, reserved,
      and removed cleanly. }
    Check(LClient.DiffCollection(LAdminToken, LCol.CollectionId, 'rev2',
      LDiff, LError) = ssOk, 'DiffCollection against rev2 failed: ' + LError);
    Check((LDiff.UnchangedCount = 1) and (LDiff.NewCount = 3) and
      (LDiff.DuplicateCount = 1) and (LDiff.ReservedExcludedCount = 1) and
      (LDiff.RemovedCount = 1) and
      (LDiff.ReservedBytes = Int64(Length(CDocHoldoutEval))),
      'Collection diff classification counts mismatch');

    { FreezeSelection creates immutable snapshot without starting learning. }
    Check(LClient.FreezeSelection(LAdminToken, LCol.CollectionId, 'rev2',
      LSel1, LError) = ssOk, 'FreezeSelection failed: ' + LError);
    Check((Length(LSel1.Items) = 4) and
      (LSel1.ExcludedReservedCount = 1) and (LSel1.DuplicateCount = 1),
      'Frozen selection excluded counts or item count mismatch');
    Check(LClient.ListLearningJobs(LAdminToken, 'alpha', LJobs,
      LError) = ssOk, 'ListLearningJobs after freeze failed');
    Check(Length(LJobs) = 0, 'FreezeSelection unexpectedly started a job');

    { Editing collection after freeze does not alter frozen selection. }
    Check(LClient.RemoveCollectionSource(LAdminToken, LCol.CollectionId,
      'contrib_new_harbor', LError) = ssOk,
      'RemoveCollectionSource failed: ' + LError);
    Check(LClient.GetCollection(LAdminToken, LCol.CollectionId, LColCheck,
      LError) = ssOk, 'GetCollection after remove failed');
    Check(Length(LColCheck.Items) = 5,
      'Collection item count did not drop after removal');
    Check(LClient.GetSelection(LAdminToken, LSel1.SelectionId, LSelCheck,
      LError) = ssOk, 'GetSelection failed: ' + LError);
    Check((Length(LSelCheck.Items) = 4) and
      (LSelCheck.TotalSelectedBytes = LSel1.TotalSelectedBytes),
      'Frozen selection mutated after collection edit');
    WriteLn('m17-collections-upload-diff=PASS bytes267-sha256=EXACT');

    { Themis uses one trainable collection item and can never consume the
      reserved evaluation item. Training creates durable profile and graph
      artifacts without changing the model's published revisions. }
    LThemisBytes := BuildThemisFixture;
    Check(UploadChunkedSource(LClient, LAdminToken, LCol.CollectionId,
      'themis-32k.bin', 'contrib_themis_32k', LThemisBytes,
      [4096, 8192, 20480], False, LItem) = ssOk,
      'Themis 32 KiB source upload failed');
    Check((LItem.ByteLength = 32 * 1024) and not LItem.ReservedForEval,
      'Themis source was not trainable');
    LThemisContentId := LItem.ContentId;
    Check(LClient.ListModelRevisions(LAdminToken, 'alpha', LThemisDefault,
      LRevs, LError) = ssOk, 'Themis preflight revision list failed');
    LThemisRevisionCount := Length(LRevs);

    LThemisRequest := '{"request_id":"themis_pretrain_1",' +
      '"model_id":"alpha","collection_id":"' + LCol.CollectionId +
      '","contribution_id":"contrib_themis_32k","bytes":32768,' +
      '"pairs":256,"examples":true}';
    Check(LClient.RawJsonRequest('POST', '/v1/admin/themis/pretrain',
      LAliceToken, LThemisRequest, LCode, LThemisBody, LError) and
      (LCode = 403), 'Ordinary user started Themis pretraining');
    Check(LClient.RawJsonRequest('POST', '/v1/admin/themis/pretrain',
      LAdminToken, '{"request_id":"themis_reserved_probe",' +
      '"model_id":"alpha","collection_id":"' + LCol.CollectionId +
      '","contribution_id":"contrib_eval_holdout","bytes":8192,"pairs":4}',
      LCode, LThemisBody, LError) and (LCode = 400),
      'Themis pretraining accepted reserved evaluation bytes');
    Check(LClient.RawJsonRequest('POST', '/v1/admin/themis/pretrain',
      LAdminToken, LThemisRequest, LCode, LThemisBody, LError) and
      (LCode = 200) and JsonStringField(LThemisBody, 'job_id', LThemisJobId) and
      (LThemisJobId <> ''), 'Themis pretraining did not return a job');
    Check(LClient.RawJsonRequest('POST', '/v1/admin/themis/pretrain',
      LAdminToken, LThemisRequest, LCode, LThemisBody, LError) and
      (LCode = 200) and
      JsonStringField(LThemisBody, 'job_id', LThemisJobReplayId) and
      (LThemisJobReplayId = LThemisJobId),
      'Themis pretraining request replay created another job');
    Check(LClient.RawJsonRequest('GET', '/v1/admin/themis/jobs/' +
      LThemisJobId, LAliceToken, '', LCode, LThemisBody, LError) and
      (LCode = 403), 'Ordinary user inspected a Themis job');
    Check(WaitForThemisJob(LClient, LAdminToken, LThemisJobId, 30000,
      LThemisBody), 'Themis pretraining timed out');
    Check(JsonStringField(LThemisBody, 'job_status',
      LThemisJobReplayId) and (LThemisJobReplayId = 'succeeded'),
      'Themis pretraining failed: ' + LThemisBody);
    Check(JsonStringField(LThemisBody, 'profile_id', LThemisProfileId) and
      (LThemisProfileId <> ''), 'Themis job omitted its profile');
    Check(JsonStringField(LThemisBody, 'frozen_digest', LThemisDigest) and
      (Length(LThemisDigest) = 64), 'Missing frozen Themis digest');
    Check(JsonIntField(LThemisBody, 'progress_done', LThemisValue) and
      (LThemisValue > 0), 'Themis pretraining made no measured progress');
    Check(LClient.RawJsonRequest('POST', '/v1/admin/themis/pretrain',
      LAdminToken, LThemisRequest, LCode, LThemisBody, LError) and
      (LCode = 200) and
      JsonStringField(LThemisBody, 'job_id', LThemisJobReplayId) and
      (LThemisJobReplayId = LThemisJobId) and
      JsonStringField(LThemisBody, 'profile_id', LThemisJobReplayId) and
      (LThemisJobReplayId = LThemisProfileId),
      'Completed Themis pretraining did not replay its frozen result');

    Check(LClient.RawJsonRequest('GET', '/v1/admin/themis/profiles/' +
      LThemisProfileId, LAliceToken, '', LCode, LThemisBody, LError) and
      (LCode = 403), 'Ordinary user inspected a Themis profile');
    Check(LClient.RawJsonRequest('GET', '/v1/admin/themis/profiles/' +
      LThemisProfileId, LAdminToken, '', LCode, LThemisBody, LError) and
      (LCode = 200), 'Themis profile read failed: ' + LError);
    Check(JsonStringField(LThemisBody, 'source_content_id',
      LThemisJobReplayId) and (LThemisJobReplayId = LThemisContentId),
      'Themis profile source identity changed');
    Check(JsonIntField(LThemisBody, 'updates', LThemisValue) and
      (LThemisValue > 0), 'Themis profile had no learned updates');
    Check(JsonIntField(LThemisBody, 'trials', LThemisValue) and
      (LThemisValue > 0), 'Themis profile had no fit trials');
    Check(JsonIntField(LThemisBody, 'held_trials', LThemisValue) and
      (LThemisValue > 0), 'Themis profile had no held-out trials');
    Check(JsonStringField(LThemisBody, 'frozen_digest', LThemisJobReplayId) and
      (LThemisJobReplayId = LThemisDigest), 'Profile digest changed');
    Check(CountText(LThemisBody, '"id"') >= 100,
      'Themis profile omitted the broad provider ensemble');
    Check(LClient.RawJsonRequest('POST', '/v1/admin/themis/pretrain',
      LAdminToken, StringReplace(LThemisRequest, '"examples":true',
        '"examples":false', []), LCode, LThemisBody, LError) and
      (LCode = 409), 'Changed curriculum reused the original training job');

    LThemisRequest := '{"request_id":"themis_learn_1",' +
      '"model_id":"alpha","collection_id":"' + LCol.CollectionId +
      '","contribution_id":"contrib_themis_32k","profile_id":"' +
      LThemisProfileId + '","bytes":32768,"bits":12}';
    Check(LClient.RawJsonRequest('POST', '/v1/admin/themis/learn',
      LAdminToken, '{"request_id":"themis_reserved_learn",' +
      '"model_id":"alpha","collection_id":"' + LCol.CollectionId +
      '","contribution_id":"contrib_eval_holdout","profile_id":"' +
      LThemisProfileId + '","bytes":8192,"bits":12}',
      LCode, LThemisBody, LError) and (LCode = 400),
      'Themis phase two accepted a reserved evaluation item');
    Check(LClient.RawJsonRequest('POST', '/v1/admin/themis/learn',
      LAliceToken, LThemisRequest, LCode, LThemisBody, LError) and
      (LCode = 403), 'Ordinary user started Themis corpus learning');
    Check(LClient.RawJsonRequest('POST', '/v1/admin/themis/learn',
      LAdminToken, LThemisRequest, LCode, LThemisBody, LError) and
      (LCode = 200) and
      JsonStringField(LThemisBody, 'job_id', LThemisLearnJobId),
      'Themis corpus learning did not return a job');
    Check(LClient.RawJsonRequest('POST', '/v1/admin/themis/learn',
      LAdminToken, LThemisRequest, LCode, LThemisBody, LError) and
      (LCode = 200) and
      JsonStringField(LThemisBody, 'job_id', LThemisJobReplayId) and
      (LThemisJobReplayId = LThemisLearnJobId),
      'Themis learning request replay created another job');
    Check(WaitForThemisJob(LClient, LAdminToken, LThemisLearnJobId, 30000,
      LThemisBody), 'Themis corpus learning timed out');
    Check(JsonStringField(LThemisBody, 'job_status',
      LThemisJobReplayId) and (LThemisJobReplayId = 'succeeded') and
      JsonStringField(LThemisBody, 'graph_id', LThemisGraphId) and
      (LThemisGraphId <> ''), 'Themis corpus learning failed: ' + LThemisBody);
    Check(JsonStringField(LThemisBody, 'frozen_digest', LThemisJobReplayId) and
      (LThemisJobReplayId = LThemisDigest), 'Phase two changed the judge');
    Check(JsonIntField(LThemisBody, 'observed', LThemisValue) and
      (LThemisValue = 32768), 'Themis graph observed count changed');
    Check(JsonIntField(LThemisBody, 'windows', LThemisValue) and
      (LThemisValue > 0), 'Themis graph contained no windows');
    Check(JsonIntField(LThemisBody, 'reinforced', LThemisValue) and
      (LThemisValue > 0), 'Themis graph reinforced no learned windows');
    Check(LClient.RawJsonRequest('POST', '/v1/admin/themis/learn',
      LAdminToken, LThemisRequest, LCode, LThemisBody, LError) and
      (LCode = 200) and
      JsonStringField(LThemisBody, 'job_id', LThemisJobReplayId) and
      (LThemisJobReplayId = LThemisLearnJobId) and
      JsonStringField(LThemisBody, 'graph_id', LThemisJobReplayId) and
      (LThemisJobReplayId = LThemisGraphId),
      'Completed Themis learning did not replay its graph');

    Check(LClient.ListModelRevisions(LAdminToken, 'alpha', LDefRev, LRevs,
      LError) = ssOk, 'Themis postflight revision list failed');
    Check((LDefRev = LThemisDefault) and
      (Length(LRevs) = LThemisRevisionCount),
      'Themis training automatically deployed a model revision');
    WriteLn('themis-admin-training=PASS bytes=32768 configurations>=100 ' +
      'default-unchanged=' + LDefRev);

    { 5. M18 Durable learning jobs: incremental, rebuild+clouds, idempotent
         retry, cancellation, holdout exclusion, non-disruptive default. }
    LJobReq := Default(TServiceJobRequest);
    LJobReq.RequestId := 'job_req_rev3';
    LJobReq.ModelId := 'alpha';
    LJobReq.SelectionId := LSel1.SelectionId;
    LJobReq.BaseRevision := 'rev2';
    LJobReq.TargetRevision := 'rev3';
    LJobReq.Mode := smIncremental;
    LJobReq.EnableClouds := False;

    Check(LClient.StartLearningJob(LAliceToken, LJobReq, LJob,
      LError) = ssForbidden, 'Ordinary user started learning job');
    Check(LClient.ListLearningJobs(LAliceToken, 'alpha', LJobs,
      LError) = ssForbidden, 'Ordinary user listed learning jobs');

    LJobReq.RequestId := 'job_req_missing_selection_base';
    LJobReq.BaseRevision := 'missing-rev';
    Check(LClient.StartLearningJob(LAdminToken, LJobReq, LJob,
      LError) = ssNotFound,
      'Selection-based job accepted a missing effective base revision');
    Check(LClient.ListLearningJobs(LAdminToken, 'alpha', LJobs,
      LError) = ssOk, 'ListLearningJobs after missing base failed');
    Check(Length(LJobs) = 0,
      'Missing selection base left behind a durable learning job');
    LJobReq.RequestId := 'job_req_rev3';
    LJobReq.BaseRevision := 'rev2';

    Check(LClient.StartLearningJob(LAdminToken, LJobReq, LJob,
      LError) = ssOk, 'Start incremental job rev3 failed: ' + LError);
    Check(LClient.StartLearningJob(LAdminToken, LJobReq, LJobDup,
      LError) = ssOk, 'Idempotent job replay failed: ' + LError);
    Check(LJobDup.JobId = LJob.JobId,
      'Idempotent learning job retry created a duplicate job');
    Check(LClient.GetLearningJob(LAliceToken, LJob.JobId, LJobDup,
      LError) = ssForbidden, 'Ordinary user inspected learning job');
    Check(LClient.CancelLearningJob(LAliceToken, LJob.JobId, LJobDup,
      LError) = ssForbidden, 'Ordinary user cancelled learning job');

    LJobId := LJob.JobId;
    Check(WaitForJobTerminal(LClient, LAdminToken, LJobId, 60000, LJob),
      'Incremental learning job rev3 timed out');
    Check((LJob.Status = sjSucceeded) and (LJob.ErrorMessage = '') and
      (LJob.Stats.IslandCount > 0) and (LJob.Stats.SelectedBytes > 0) and
      (LJob.LearnMs >= 0) and (LJob.PersistMs >= 0) and
      (LJob.ValidateMs >= 0) and (LJob.FinishedUtc >= LJob.CreatedUtc),
      'Incremental job rev3 failed or missing stats: ' + LJob.ErrorMessage);

    { Reserved eval holdout text must NOT appear in trained rev3 pack. }
    LStoreCheck := TArgoStore.Create(LArgoAlpha, 'rev3', 8);
    try
      Check(LStoreCheck.OpenStatus = rsReady,
        'Built rev3 Argo store failed to open');
      Check(LStoreCheck.FindSpan('SECRET_HOLDOUT_EVAL_999999',
        LHoldoutId) = rsMissing,
        'Reserved eval holdout text leaked into trained revision');
    finally
      LStoreCheck.Free;
    end;

    { Rebuild + clouds job producing Argo v3 rev4. }
    LJobReq := Default(TServiceJobRequest);
    LJobReq.RequestId := 'job_req_rev4_clouds';
    LJobReq.ModelId := 'alpha';
    LJobReq.SelectionId := LSel1.SelectionId;
    LJobReq.BaseRevision := 'rev2';
    LJobReq.TargetRevision := 'rev4';
    LJobReq.Mode := smRebuild;
    LJobReq.EnableClouds := True;
    Check(LClient.StartLearningJob(LAdminToken, LJobReq, LJob,
      LError) = ssOk, 'Start rebuild+clouds job rev4 failed: ' + LError);
    LJobId := LJob.JobId;
    Check(WaitForJobTerminal(LClient, LAdminToken, LJobId, 60000, LJob),
      'Rebuild+clouds learning job rev4 timed out');
    Check((LJob.Status = sjSucceeded) and (LJob.Stats.IslandCount > 0),
      'Rebuild+clouds job rev4 failed: ' + LJob.ErrorMessage);

    { Unreferenced candidate rev5-cand for M19 collection test. }
    LJobReq := Default(TServiceJobRequest);
    LJobReq.RequestId := 'job_req_rev5_cand';
    LJobReq.ModelId := 'alpha';
    LJobReq.SelectionId := LSel1.SelectionId;
    LJobReq.BaseRevision := 'rev2';
    LJobReq.TargetRevision := 'rev5-cand';
    LJobReq.Mode := smRebuild;
    LJobReq.EnableClouds := False;
    Check(LClient.StartLearningJob(LAdminToken, LJobReq, LJob,
      LError) = ssOk, 'Start candidate job rev5-cand failed: ' + LError);
    LJobId := LJob.JobId;
    Check(WaitForJobTerminal(LClient, LAdminToken, LJobId, 60000, LJob),
      'Candidate learning job rev5-cand timed out');
    Check(LJob.Status = sjSucceeded,
      'Candidate job rev5-cand failed: ' + LJob.ErrorMessage);

    { Cancelled job leaves no published revision and keeps default intact. }
    LJobReq := Default(TServiceJobRequest);
    LJobReq.RequestId := 'job_req_cancelled';
    LJobReq.ModelId := 'alpha';
    LJobReq.SelectionId := LSel1.SelectionId;
    LJobReq.BaseRevision := 'rev2';
    LJobReq.TargetRevision := 'rev-cancelled';
    LJobReq.Mode := smRebuild;
    LJobReq.CancelBeforeWrite := True;
    Check(LClient.StartLearningJob(LAdminToken, LJobReq, LJobCancel,
      LError) = ssOk, 'Start cancelled job failed: ' + LError);
    LJobId := LJobCancel.JobId;
    Check(WaitForJobTerminal(LClient, LAdminToken, LJobId, 60000,
      LJobCancel), 'Cancelled job timed out');
    Check(LJobCancel.Status = sjCancelled,
      'Job with CancelBeforeWrite did not finish cancelled');

    { Job completions never auto-publish over rev2. }
    Check(LClient.ListModelRevisions(LAdminToken, 'alpha', LDefRev, LRevs,
      LError) = ssOk, 'ListModelRevisions after jobs failed: ' + LError);
    Check(LDefRev = 'rev2',
      'Learning jobs unexpectedly altered default revision');
    Check(not FindRevisionInfo(LRevs, 'rev-cancelled', LRevInfo),
      'Cancelled job left behind a revision');
    WriteLn('m18-learning-jobs=PASS jobs=4 default-unchanged=rev2');

    { 6. M19 Release controls: guarded CAS publish, rollback, archived+live
         chat pinning, GC pin protection, and durable audit log. }
    Check(LClient.ListModelRevisions(LAliceToken, 'alpha', LDefRev, LRevs,
      LError) = ssForbidden, 'Ordinary user listed model revisions');
    Check(LClient.PublishRevision(LAliceToken, 'alpha', 'rev2', 'rev4',
      'user-publish', LCurDef, LAudit, LError) = ssForbidden,
      'Ordinary user published revision');
    Check(LClient.RollbackRevision(LAliceToken, 'alpha', 'rev2', 'rev1',
      'user-rollback', LCurDef, LAudit, LError) = ssForbidden,
      'Ordinary user rolled back revision');
    Check(LClient.CollectModelArtifacts(LAliceToken, 'alpha', LRemoved,
      LProtected, LError) = ssForbidden,
      'Ordinary user collected model artifacts');
    Check(LClient.ListReleaseAudit(LAliceToken, 'alpha', LAuditEntries,
      LError) = ssForbidden, 'Ordinary user listed release audit');

    Check(LClient.ListModelRevisions(LAdminToken, 'alpha', LDefRev, LRevs,
      LError) = ssOk, 'ListModelRevisions for M19 checks failed: ' + LError);
    Check(FindRevisionInfo(LRevs, 'rev2', LRevInfo) and LRevInfo.IsDefault and
      LRevInfo.Validated and (LRevInfo.Status = srsPublished) and
      (LRevInfo.PinnedByLiveChats >= 1),
      'rev2 status/validation/pinning metadata mismatch');
    Check(FindRevisionInfo(LRevs, 'rev4', LRevInfo) and LRevInfo.Validated and
      (not LRevInfo.IsDefault) and (LRevInfo.IslandCount > 0),
      'rev4 candidate metadata mismatch');
    Check(FindRevisionInfo(LRevs, 'rev5-cand', LRevInfo) and
      (LRevInfo.Status = srsCandidate) and (LRevInfo.PinnedByLiveChats = 0) and
      (LRevInfo.PinnedByArchivedChats = 0),
      'rev5-cand should be an unreferenced candidate');

    { Stale expected_default race returns 409 Conflict with actual default. }
    Check(LClient.PublishRevision(LAdminToken, 'alpha', 'rev1', 'rev4',
      'stale-default-race', LCurDef, LAudit, LError) = ssConflict,
      'Stale CAS publish did not return ssConflict');
    Check((LCurDef = 'rev2') and (LAudit.Result = 'conflict'),
      'Conflict response missing actual current_default or audit result');

    { Valid CAS publish rev2 -> rev4. }
    Check(LClient.PublishRevision(LAdminToken, 'alpha', 'rev2', 'rev4',
      'promote-rev4', LCurDef, LAudit, LError) = ssOk,
      'Publish rev4 failed: ' + LError);
    Check((LCurDef = 'rev4') and (LAudit.Action = 'publish') and
      (LAudit.SourceRevision = 'rev2') and
      (LAudit.TargetRevision = 'rev4') and (LAudit.Result = 'published'),
      'Publish receipt/audit mismatch');
    Check(LClient.ListModels(LAliceToken, LModels, LError) = ssOk,
      'ListModels after publish failed');
    Check((Length(LModels) = 2) and
      (((LModels[0].ModelId = 'alpha') and
      (LModels[0].DefaultRevision = 'rev4')) or
      ((LModels[1].ModelId = 'alpha') and
      (LModels[1].DefaultRevision = 'rev4'))),
      'ListModels did not reflect published default rev4');

    { Start one live chat + one archived chat pinned to rev4. }
    Check(LClient.CreateBranch(LAliceToken, 'alpha', 'rev4', LBranchV4Live,
      LError) = ssOk, 'Create live rev4 branch failed: ' + LError);
    LGenReq := Default(TServiceGenerateRequest);
    LGenReq.BranchId := LBranchV4Live.BranchId;
    LGenReq.RequestId := 'm19_v4_live_t1';
    LGenReq.ModelId := 'alpha';
    LGenReq.RevisionId := 'rev4';
    LGenReq.PromptBytes := 'beacon';
    LGenReq.DeclaredByteLength := Length(LGenReq.PromptBytes);
    Check(LClient.GenerateTurn(LAliceToken, LGenReq, LGenResp) = ssOk,
      'Live rev4 turn 1 failed: ' + LGenResp.ErrorMessage);
    Check(LGenResp.Committed, 'Live rev4 turn 1 did not commit');

    Check(LClient.CreateBranch(LAliceToken, 'alpha', 'rev4', LBranchV4Arch,
      LError) = ssOk, 'Create archived rev4 branch failed: ' + LError);
    LGenReq := Default(TServiceGenerateRequest);
    LGenReq.BranchId := LBranchV4Arch.BranchId;
    LGenReq.RequestId := 'm19_v4_arch_t1';
    LGenReq.ModelId := 'alpha';
    LGenReq.RevisionId := 'rev4';
    LGenReq.PromptBytes := 'harbor';
    LGenReq.DeclaredByteLength := Length(LGenReq.PromptBytes);
    Check(LClient.GenerateTurn(LAliceToken, LGenReq, LGenResp) = ssOk,
      'Archived rev4 turn 1 failed: ' + LGenResp.ErrorMessage);
    LBranchV4ArchId := LBranchV4Arch.BranchId;
    Check(LClient.ArchiveBranch(LAliceToken, LBranchV4ArchId, True,
      LBranchV4Arch, LError) = ssOk, 'Archive rev4 branch failed: ' + LError);

    Check(LClient.ListModelRevisions(LAdminToken, 'alpha', LDefRev, LRevs,
      LError) = ssOk, 'ListModelRevisions before rollback failed');
    Check(FindRevisionInfo(LRevs, 'rev4', LRevInfo) and
      (LRevInfo.PinnedByLiveChats >= 1) and
      (LRevInfo.PinnedByArchivedChats >= 1),
      'rev4 live+archived chat pin counts missing');

    { Rollback rev4 -> rev2; existing live & archived rev4 chats still run. }
    Check(LClient.RollbackRevision(LAdminToken, 'alpha', 'rev4', 'rev2',
      'rollback-to-rev2', LCurDef, LAudit, LError) = ssOk,
      'Rollback to rev2 failed: ' + LError);
    Check((LCurDef = 'rev2') and (LAudit.Action = 'rollback') and
      (LAudit.SourceRevision = 'rev4') and
      (LAudit.TargetRevision = 'rev2') and (LAudit.Result = 'rolled_back'),
      'Rollback audit mismatch');

    { CollectModelArtifacts prunes rev5-cand while protecting rev1 (child
      inherited ancestor), rev2 (default+live), and rev4 (live+archived). }
    Check(LClient.CollectModelArtifacts(LAdminToken, 'alpha', LRemoved,
      LProtected, LError) = ssOk, 'CollectModelArtifacts failed: ' + LError);
    Check(LRemoved > 0, 'CollectModelArtifacts removed zero unreferenced items');
    Check(StringArrayContains(LProtected, 'rev1') and
      StringArrayContains(LProtected, 'rev2') and
      StringArrayContains(LProtected, 'rev4'),
      'GC did not protect rev1 (child ancestor), rev2 (default), and rev4');

    Check(LClient.ListModelRevisions(LAdminToken, 'alpha', LDefRev, LRevs,
      LError) = ssOk, 'ListModelRevisions after collect failed');
    Check(LDefRev = 'rev2', 'Default changed during GC');
    Check(FindRevisionInfo(LRevs, 'rev1', LRevInfo) and
      FindRevisionInfo(LRevs, 'rev2', LRevInfo) and
      FindRevisionInfo(LRevs, 'rev4', LRevInfo),
      'Protected revisions disappeared after GC');
    Check(not FindRevisionInfo(LRevs, 'rev5-cand', LRevInfo),
      'Unreferenced candidate rev5-cand was not pruned by GC');

    { Both live and archived rev4 chats resume cleanly after rollback & GC. }
    Check(LClient.GetBranch(LAliceToken, LBranchV4Live.BranchId, LBranch,
      LError) = ssOk, 'Get live rev4 branch after GC failed');
    LGenReq := Default(TServiceGenerateRequest);
    LGenReq.BranchId := LBranchV4Live.BranchId;
    LGenReq.ParentTurnId := LBranch.TipTurnId;
    LGenReq.RequestId := 'm19_v4_live_t2';
    LGenReq.ModelId := 'alpha';
    LGenReq.RevisionId := 'rev4';
    LGenReq.PromptBytes := 'tide';
    LGenReq.DeclaredByteLength := Length(LGenReq.PromptBytes);
    Check(LClient.GenerateTurn(LAliceToken, LGenReq, LGenResp) = ssOk,
      'Resuming live rev4 chat after rollback+GC failed: ' +
      LGenResp.ErrorMessage);
    Check(LGenResp.Committed, 'Live rev4 continuation did not commit');

    Check(LClient.GetBranch(LAliceToken, LBranchV4Arch.BranchId, LBranch,
      LError) = ssOk, 'Get archived rev4 branch after GC failed');
    LGenReq := Default(TServiceGenerateRequest);
    LGenReq.BranchId := LBranchV4Arch.BranchId;
    LGenReq.ParentTurnId := LBranch.TipTurnId;
    LGenReq.RequestId := 'm19_v4_arch_t2';
    LGenReq.ModelId := 'alpha';
    LGenReq.RevisionId := 'rev4';
    LGenReq.PromptBytes := 'signal';
    LGenReq.DeclaredByteLength := Length(LGenReq.PromptBytes);
    Check(LClient.GenerateTurn(LAliceToken, LGenReq, LGenResp) = ssOk,
      'Resuming archived rev4 chat after rollback+GC failed: ' +
      LGenResp.ErrorMessage);
    Check(LGenResp.Committed, 'Archived rev4 continuation did not commit');

    { Verify durable release audit log entries. }
    Check(LClient.ListReleaseAudit(LAdminToken, 'alpha', LAuditEntries,
      LError) = ssOk, 'ListReleaseAudit failed: ' + LError);
    LHasConflict := False;
    LHasPublish := False;
    LHasRollback := False;
    LHasCollect := False;
    for LIndex := 0 to High(LAuditEntries) do
    begin
      if (LAuditEntries[LIndex].Action = 'publish') and
          (LAuditEntries[LIndex].Result = 'conflict') then
      begin
        LHasConflict := True;
      end
      else if (LAuditEntries[LIndex].Action = 'publish') and
          (LAuditEntries[LIndex].Result = 'published') then
      begin
        LHasPublish := True;
      end
      else if (LAuditEntries[LIndex].Action = 'rollback') and
          (LAuditEntries[LIndex].Result = 'rolled_back') then
      begin
        LHasRollback := True;
      end
      else if LAuditEntries[LIndex].Action = 'collect' then
      begin
        LHasCollect := True;
      end;
    end;
    Check(LHasConflict and LHasPublish and LHasRollback and LHasCollect,
      'Release audit log missing expected conflict/publish/rollback/collect');
    WriteLn('m19-release-controls=PASS removed=', LRemoved, ' audit=',
      Length(LAuditEntries));
  finally
    LClient.Free;
    LServer.Stop;
    LServer.Free;
  end;

  { 7. Real separate-process muse.serviced --web-root restart (or in-process
       restart when no daemon binary is supplied). }
  if (ADaemonExe <> '') and FileExists(ADaemonExe) then
  begin
    LDaemon := TProcess.Create(nil);
    LClient := TMuseServiceHttpClient.Create(
      'http://127.0.0.1:' + IntToStr(LPort2));
    try
      LDaemon.Executable := ADaemonExe;
      LDaemon.Parameters.Add('--root');
      LDaemon.Parameters.Add(LServiceRoot);
      LDaemon.Parameters.Add('--port');
      LDaemon.Parameters.Add(IntToStr(LPort2));
      LDaemon.Parameters.Add('--web-root');
      LDaemon.Parameters.Add(LWebRoot);
      LDaemon.Options := [poNoConsole];
      LDaemon.Execute;
      try
        Check(WaitForHealth(LClient, 8000),
          'muse.serviced --web-root failed to become ready');
        VerifyStaticWebRoot(LClient);
        VerifyThemisRestart(LClient, LAdminToken, LThemisProfileId,
          LThemisJobId, LThemisLearnJobId, LThemisContentId, LThemisGraphId);

        Check(LClient.SearchBranches(LAliceToken, 'Forked', True, LBranches,
          LError) = ssOk, 'Post-restart Alice search failed: ' + LError);
        Check(BranchesContainId(LBranches, LBranchFork.BranchId),
          'Forked branch lost across daemon restart');
        Check(LClient.GetBranch(LAliceToken, LBranchA.BranchId, LBranch,
          LError) = ssForbidden,
          'Deleted branch resurrected across daemon restart');
        Check(LClient.GetBranch(LAliceToken, LBranchV4Arch.BranchId, LBranch,
          LError) = ssOk, 'Archived branch lost across daemon restart');
        Check(LBranch.Archived,
          'Archived flag lost across daemon restart');
        Check(LClient.GetSelection(LAdminToken, LSel1.SelectionId, LSelCheck,
          LError) = ssOk, 'Frozen selection lost across daemon restart');
        Check(Length(LSelCheck.Items) = 4,
          'Frozen selection items changed across daemon restart');
        Check(LClient.ListLearningJobs(LAdminToken, 'alpha', LJobs,
          LError) = ssOk, 'Learning jobs lost across daemon restart');
        Check(Length(LJobs) = 4,
          'Expected 4 persisted learning jobs after daemon restart');
        Check(LClient.ListModelRevisions(LAdminToken, 'alpha', LDefRev,
          LRevs, LError) = ssOk,
          'Model revisions lost across daemon restart');
        Check(LDefRev = 'rev2',
          'Persisted default revision changed across daemon restart');
        Check(LClient.ListReleaseAudit(LAdminToken, 'alpha', LAuditEntries,
          LError) = ssOk, 'Release audit lost across daemon restart');
        Check(Length(LAuditEntries) >= 4,
          'Release audit entries lost across daemon restart');
      finally
        if LDaemon.Running then
        begin
          LDaemon.Terminate(0);
          LDaemon.WaitOnExit;
        end;
      end;
    finally
      LClient.Free;
      LDaemon.Free;
    end;
    WriteLn('separate-process-webroot-restart=PASS');
  end
  else
  begin
    LService := TMuseService.Create(LServiceRoot, LHasher, 64);
    LServer := TMuseServiceHttpServer.Create(LService, LPort2, True);
    LServer.WebRoot := LWebRoot;
    Check(LServer.Start(LError),
      'In-process restart server failed: ' + LError);
    LClient := TMuseServiceHttpClient.Create(LServer.BaseURL);
    try
      VerifyStaticWebRoot(LClient);
      VerifyThemisRestart(LClient, LAdminToken, LThemisProfileId,
        LThemisJobId, LThemisLearnJobId, LThemisContentId, LThemisGraphId);
      Check(LClient.ListModelRevisions(LAdminToken, 'alpha', LDefRev, LRevs,
        LError) = ssOk, 'In-process restart ListModelRevisions failed');
      Check(LDefRev = 'rev2', 'In-process restart default mismatch');
      Check(LClient.ListReleaseAudit(LAdminToken, 'alpha', LAuditEntries,
        LError) = ssOk, 'In-process restart ListReleaseAudit failed');
      Check(Length(LAuditEntries) >= 4,
        'In-process restart audit count mismatch');
    finally
      LClient.Free;
      LServer.Stop;
      LServer.Free;
    end;
    WriteLn('in-process-webroot-restart=PASS');
  end;
end;

var
  LDaemonExe: String;
  LRoot: String;
begin
  if ParamCount >= 1 then
  begin
    LRoot := ParamStr(1);
  end
  else
  begin
    LRoot := IncludeTrailingPathDelimiter(GetCurrentDir) + 'harness-run';
  end;
  if ParamCount >= 2 then
  begin
    LDaemonExe := ParamStr(2);
  end
  else
  begin
    LDaemonExe := '';
  end;
  RunHarnessJourney(LRoot, LDaemonExe);
  WriteLn('PASS Muse M15-M20 HTTP harness, static WebRoot and admin workflow');
end.
