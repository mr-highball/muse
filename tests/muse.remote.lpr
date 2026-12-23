(*
Copyright (c) 2026 mr-highball
SPDX-License-Identifier: LicenseRef-Muse-NC-1.0
Muse - noncommercial research and use with attribution.
Commercial use requires written permission. See LICENSE and NOTICE.md.
*)
program MuseRemote;

{$mode delphi}
{$H+}

uses
  {$IFDEF UNIX}
  cthreads,
  {$ENDIF}
  Classes,
  SysUtils,
  Process,
  fphttpclient,
  argo.remote,
  argo.remote.manifest,
  argo.remote.store,
  argo.store,
  muse.generation,
  muse.learning,
  muse.lifecycle.lock,
  muse.model,
  muse.revisions,
  muse.revisions.argo,
  muse.revisions.learning;

const
  CToken = 'muse-m12-loopback-secret';
  CRevision = 'revision-v3';
  CObject = 'island-bridge';
  CKind = 'island';

type
  TCancel = class(TInterfacedObject, IArgoCancellation)
  public
    function IsCancelled: Boolean;
  end;
  TCancelAfterRetry = class(TInterfacedObject, IArgoCancellation)
  private
    FChecks: Integer;
  public
    function IsCancelled: Boolean;
  end;


function TCancel.IsCancelled: Boolean;
begin
  Result := True;
end;

function TCancelAfterRetry.IsCancelled: Boolean;
begin
  Inc(FChecks);
  Result := FChecks > 1;
end;

procedure Check(const ACondition: Boolean; const AMessage: String);
begin
  if not ACondition then
  begin
    raise Exception.Create(AMessage);
  end;
end;

function TestPort(const AOffset: Integer): Integer;
begin
  Result := 40000 + (GetProcessID mod 2000) * 10 + AOffset;
end;

function SameBytes(const ALeft, ARight: TBytes): Boolean;
var
  LIndex: Integer;
begin
  if Length(ALeft) <> Length(ARight) then
  begin
    Exit(False);
  end;
  for LIndex := 0 to High(ALeft) do
  begin
    if ALeft[LIndex] <> ARight[LIndex] then
    begin
      Exit(False);
    end;
  end;
  Result := True;
end;

function RawManagementCode(const APort: Integer; const AMethod, APath,
  AToken, AProtocol, ARevision: String): Integer;
var
  LClient: TFPHTTPClient;
  LResponse: TMemoryStream;
begin
  LClient := TFPHTTPClient.Create(nil);
  LResponse := TMemoryStream.Create;
  try
    LClient.AllowRedirect := False;
    LClient.ConnectTimeout := 2000;
    LClient.IOTimeout := 2000;
    LClient.AddHeader('Authorization', 'Bearer ' + AToken);
    LClient.AddHeader(ArgoHeaderProtocol, AProtocol);
    if ARevision <> '' then
    begin
      LClient.AddHeader(ArgoHeaderRevision, ARevision);
    end;
    LClient.HTTPMethod(AMethod,
      'http://127.0.0.1:' + IntToStr(APort) + APath,
      LResponse, [200, 201, 204, 400, 401, 403, 404, 409, 413, 422, 500, 503]);
    Result := LClient.ResponseStatusCode;
  finally
    LResponse.Free;
    LClient.Free;
  end;
end;

procedure SaveBytes(const APath: String; const ABytes: TBytes);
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

function LoadBytes(const APath: String): TBytes;
var
  LStream: TFileStream;
begin
  Result := nil;
  LStream := TFileStream.Create(APath, fmOpenRead or fmShareDenyWrite);
  try
    SetLength(Result, Integer(LStream.Size));
    if Length(Result) > 0 then
    begin
      LStream.ReadBuffer(Result[0], Length(Result));
    end;
  finally
    LStream.Free;
  end;
end;

function ArtifactKind(const ABytes: TBytes): String;
var
  LMagic: RawByteString;
begin
  if Length(ABytes) < 8 then
  begin
    raise EReadError.Create('Argo object is too short to classify');
  end;
  SetLength(LMagic, 8);
  Move(ABytes[0], LMagic[1], 8);
  if LMagic = 'ARGOISL1' then
  begin
    Result := 'island';
  end
  else if (Copy(LMagic, 1, 6) = 'ARGOID') or
      (Copy(LMagic, 1, 6) = 'ARGOSP') then
  begin
    Result := 'index';
  end
  else
  begin
    raise EReadError.Create('Unknown Argo object magic');
  end;
end;

procedure BuildArgoAllowlist(const ARoot, ARevisionID, AAllowlist: String;
  out AManifestSize: Int64; out AManifestDigest: String);
var
  LAnchor: TArgoRemoteTrustAnchor;
  LError: String;
begin
  Check(ExportArgoPeerRevision(ARoot, ARevisionID, AAllowlist,
    AAllowlist + '.anchor', LAnchor, LError),
    'Could not export peer revision ' + LError);
  AManifestSize := LAnchor.ManifestSize;
  AManifestDigest := LAnchor.ManifestDigest;
end;

function StartPeer(const APeerPath, ARoot, AAllowlist, ATokenFile: String;
  const APort, ADelay: Integer; const AFault: String = '';
  const AMaximum: Integer = ArgoRemoteMaximumObjectBytes;
  const ASignal: String = ''; const AAudit: String = ''): TProcess;
var
  LDeadline: QWord;
  LDetail: String;
begin
  Result := TProcess.Create(nil);
  Result.Executable := APeerPath;
  Result.Parameters.Add('--root');
  Result.Parameters.Add(ARoot);
  Result.Parameters.Add('--allowlist');
  Result.Parameters.Add(AAllowlist);
  Result.Parameters.Add('--token-file');
  Result.Parameters.Add(ATokenFile);
  Result.Parameters.Add('--port');
  Result.Parameters.Add(IntToStr(APort));
  Result.Parameters.Add('--delay-ms');
  Result.Parameters.Add(IntToStr(ADelay));
  Result.Parameters.Add('--max-object-bytes');
  Result.Parameters.Add(IntToStr(AMaximum));
  if AAudit <> '' then
  begin
    Result.Parameters.Add('--audit-file');
    Result.Parameters.Add(AAudit);
  end;
  if AFault <> '' then
  begin
    Result.Parameters.Add('--fault');
    Result.Parameters.Add(AFault);
  end;
  if ASignal <> '' then
  begin
    Result.Parameters.Add('--request-signal');
    Result.Parameters.Add(ASignal);
  end;
  Result.Options := [poNoConsole];
  try
    Result.Execute;
    LDeadline := GetTickCount64 + 10000;
    LDetail := '';
    repeat
      Check(Result.Running, 'Argo peer exited during startup');
      try
        { Probe the auth gate without triggering artifact delay or faults.
          The measured transfer still gets exactly one attempt. }
        if RawManagementCode(APort, 'GET', '/', 'startup-probe', '1', '') = 401 then
        begin
          Exit;
        end;
      except
        on LException: Exception do
        begin
          LDetail := LException.Message;
        end;
      end;
      Sleep(20);
    until GetTickCount64 >= LDeadline;
    raise Exception.Create('Argo peer did not become ready. ' + LDetail);
  except
    if Result.Running then
    begin
      Result.Terminate(1);
      Result.WaitOnExit;
    end;
    Result.Free;
    raise;
  end;
end;

function Client(const APort: Integer; const AToken: String): TArgoRemoteClient;
begin
  Result := TArgoRemoteClient.Create('http://127.0.0.1:' + IntToStr(APort), AToken);
  Result.TransportAssurance := ataTestLoopback;
  Result.ConnectTimeout := 300;
  Result.IOTimeout := 5000;
  Result.MaximumAttempts := 1;
end;

procedure CheckConfiguration;
var
  LClient: TArgoRemoteClient;
  LRaised: Boolean;
begin
  LClient := TArgoRemoteClient.Create('https://example.invalid', CToken);
  try
    LClient.TransportAssurance := ataMutualTLSTunnel;
    LRaised := False;
    try
      LClient.FetchObject(CRevision, CObject, CKind, 0,
        StringOfChar('0', 64));
    except
      on EArgumentException do
      begin
        LRaised := True;
      end;
    end;
    Check(LRaised, 'A direct remote TLS endpoint bypassed the verified tunnel rule');
  finally
    LClient.Free;
  end;
end;

procedure CheckPeer(const APeerPath, ARoot, AAllowlist, ATokenFile: String;
  const AExpected: TBytes; const ADigest: String);
var
  LPeer: TProcess;
  LClient: TArgoRemoteClient;
  LResult: TArgoRemoteResult;
  LCancel: IArgoCancellation;
  LError: String;
begin
  LPeer := StartPeer(APeerPath, ARoot, AAllowlist, ATokenFile,
    TestPort(1), 0);
  try
    LClient := Client(TestPort(1), CToken);
    try
      Check(LClient.ReloadPeer(LError) = arsAvailable,
        'Authenticated peer reload failed ' + LError);
      LResult := LClient.FetchObject(CRevision, CObject, CKind,
        Length(AExpected), ADigest);
      Check(LResult.Status = arsAvailable, 'Remote island was unavailable ' + LResult.Error);
      Check(SameBytes(LResult.Bytes, AExpected), 'Remote island bytes changed');
      Check((LResult.Metrics.Attempts = 1) and
        (LResult.Metrics.NetworkBytes = Length(AExpected)),
        'Remote metrics changed');

      LResult := LClient.FetchObject(CRevision, CObject, CKind,
        Length(AExpected), ADigest);
      Check((LResult.Status = arsAvailable) and SameBytes(LResult.Bytes, AExpected),
        'Duplicate idempotent request changed its object');

      LResult := LClient.FetchObject('revision-v4', CObject, CKind,
        Length(AExpected), ADigest);
      Check(LResult.Status = arsNotFound,
        'Unserved revision did not fail without an object oracle');

      LResult := LClient.FetchObject(CRevision, 'missing-island', CKind,
        Length(AExpected), ADigest);
      Check(LResult.Status = arsNotFound, 'Missing island was not reported');

      LResult := LClient.FetchObject(CRevision, CObject, CKind,
        Length(AExpected), StringOfChar('0', 64));
      Check(LResult.Status = arsDamaged, 'Trusted manifest mismatch was accepted');
      Check(Length(LResult.Bytes) = 0, 'Damaged data escaped verification');

      SaveBytes(IncludeTrailingPathDelimiter(ARoot) + 'bridge.island',
        TEncoding.UTF8.GetBytes('corrupt-object'));
      LResult := LClient.FetchObject(CRevision, CObject, CKind,
        Length(AExpected), ADigest);
      Check(LResult.Status = arsUnavailable, 'Corrupted peer artifact was accepted');
      Check(Length(LResult.Bytes) = 0, 'Corrupted peer artifact escaped verification');
      SaveBytes(IncludeTrailingPathDelimiter(ARoot) + 'bridge.island', AExpected);

      LCancel := TCancel.Create;
      LResult := LClient.FetchObject(CRevision, CObject, CKind,
        Length(AExpected), ADigest, LCancel);
      Check(LResult.Status = arsCancelled, 'Cancellation did not stop the request');
    finally
      LClient.Free;
    end;

    LClient := Client(TestPort(1), 'wrong-token');
    try
      LResult := LClient.FetchObject(CRevision, CObject, CKind,
        Length(AExpected), ADigest);
      Check(LResult.Status = arsUnauthorized, 'Unauthorized peer was accepted');
    finally
      LClient.Free;
    end;
  finally
    LPeer.Terminate(0);
    LPeer.WaitOnExit;
    LPeer.Free;
  end;
end;

procedure CheckFailures(const APeerPath, ARoot, AAllowlist, ATokenFile: String;
  const AExpected: TBytes; const ADigest: String);
var
  LPeer: TProcess;
  LClient: TArgoRemoteClient;
  LResult: TArgoRemoteResult;
begin
  LClient := Client(48999, CToken);
  try
    LClient.MaximumAttempts := 2;
    LResult := LClient.FetchObject(CRevision, CObject, CKind,
      Length(AExpected), ADigest);
    Check(LResult.Status in [arsUnavailable, arsTimeout],
      'Disconnected peer did not return an availability status');
    Check(LResult.Metrics.Attempts = 2, 'Disconnected peer retry bound changed');
  finally
    LClient.Free;
  end;

  LPeer := StartPeer(APeerPath, ARoot, AAllowlist, ATokenFile,
    TestPort(2), 500);
  try
    LClient := Client(TestPort(2), CToken);
    try
      LClient.IOTimeout := 50;
      LResult := LClient.FetchObject(CRevision, CObject, CKind,
        Length(AExpected), ADigest);
      Check(LResult.Status = arsTimeout, 'Delayed peer status=' +
        ArgoRemoteStatusText(LResult.Status) + ' error=' + LResult.Error);
    finally
      LClient.Free;
    end;
  finally
    LPeer.Terminate(0);
    LPeer.WaitOnExit;
    LPeer.Free;
  end;
end;

procedure CheckFault(const APeerPath, ARoot, AAllowlist,
  ATokenFile: String; const ABytes: TBytes; const ADigest, AFault: String;
  const AMaximum: Integer; const AExpected: TArgoRemoteStatus);
var
  LClient: TArgoRemoteClient;
  LPeer: TProcess;
  LResult: TArgoRemoteResult;
begin
  LPeer := StartPeer(APeerPath, ARoot, AAllowlist, ATokenFile,
    TestPort(3), 0, AFault, AMaximum);
  try
    LClient := Client(TestPort(3), CToken);
    try
      LResult := LClient.FetchObject(CRevision, CObject, CKind,
        Length(ABytes), ADigest);
      Check(LResult.Status = AExpected, AFault + ' status=' +
        ArgoRemoteStatusText(LResult.Status) + ' error=' + LResult.Error);
      Check(LResult.Metrics.Attempts = 1,
        AFault + ' should not have retried');
      Check(Length(LResult.Bytes) = 0,
        AFault + ' published untrusted bytes');
    finally
      LClient.Free;
    end;
  finally
    LPeer.Terminate(0);
    LPeer.WaitOnExit;
    LPeer.Free;
  end;
end;

procedure CheckMidRetryCancellation(const APeerPath, ARoot, ATokenFile: String;
  const ABytes: TBytes; const ADigest: String);
var
  LAllowlist: String;
  LCancel: IArgoCancellation;
  LClient: TArgoRemoteClient;
  LLines: TStringList;
  LPeer: TProcess;
  LResult: TArgoRemoteResult;
begin
  LAllowlist := IncludeTrailingPathDelimiter(ARoot) + 'missing-allowlist.txt';
  LLines := TStringList.Create;
  try
    LLines.Add(CRevision + '|' + CObject + '|' + CKind +
      '|missing.island|' + IntToStr(Length(ABytes)) + '|' + ADigest);
    LLines.SaveToFile(LAllowlist);
  finally
    LLines.Free;
  end;
  LPeer := StartPeer(APeerPath, ARoot, LAllowlist, ATokenFile,
    TestPort(5), 0);
  try
    LClient := Client(TestPort(5), CToken);
    try
      LClient.MaximumAttempts := 3;
      LCancel := TCancelAfterRetry.Create;
      LResult := LClient.FetchObject(CRevision, CObject, CKind,
        Length(ABytes), ADigest, LCancel);
      Check((LResult.Status = arsCancelled) and
        (LResult.Metrics.Attempts = 2),
        'Cancellation between retries was not observed');
    finally
      LClient.Free;
    end;
  finally
    LPeer.Terminate(0);
    LPeer.WaitOnExit;
    LPeer.Free;
  end;
end;

procedure CheckReplyParity(const ALocal, ARemote: TReplyGraph);
var
  LIndex: Integer;
  LSpan: Integer;
begin
  Check(ALocal.ModelId = ARemote.ModelId, 'Remote model identity changed');
  Check(ALocal.Revision = ARemote.Revision, 'Remote revision changed');
  Check(ALocal.Output = ARemote.Output, 'Remote generation output changed');
  Check(ALocal.Reason = ARemote.Reason, 'Remote generation reason changed');
  Check(ALocal.HasCandidate = ARemote.HasCandidate,
    'Remote generation candidate state changed');
  Check(ALocal.Uncertainty = ARemote.Uncertainty,
    'Remote generation uncertainty changed');
  Check((ALocal.Rounds = ARemote.Rounds) and
    (ALocal.Reopened = ARemote.Reopened) and
    (ALocal.Reads = ARemote.Reads) and
    (ALocal.Unresolved = ARemote.Unresolved),
    'Remote generation counters changed');
  Check((ALocal.Diagnostics.LookupLimited =
    ARemote.Diagnostics.LookupLimited) and
    (ALocal.Diagnostics.SearchLimited =
    ARemote.Diagnostics.SearchLimited) and
    (ALocal.Diagnostics.LookupUnavailable =
    ARemote.Diagnostics.LookupUnavailable) and
    (ALocal.Diagnostics.ReadStatus = ARemote.Diagnostics.ReadStatus) and
    (ALocal.Diagnostics.Budget = ARemote.Diagnostics.Budget),
    'Remote generation diagnostics changed');
  Check(Length(ALocal.Nodes) = Length(ARemote.Nodes),
    'Remote generation graph size changed');
  for LIndex := 0 to High(ALocal.Nodes) do
  begin
    Check(ALocal.Nodes[LIndex].Source = ARemote.Nodes[LIndex].Source,
      'Remote graph source changed');
    Check(ALocal.Nodes[LIndex].Target = ARemote.Nodes[LIndex].Target,
      'Remote graph target changed');
    Check(ALocal.Nodes[LIndex].Value = ARemote.Nodes[LIndex].Value,
      'Remote graph value changed');
    Check(ALocal.Nodes[LIndex].Parent = ARemote.Nodes[LIndex].Parent,
      'Remote graph parent changed');
    Check((ALocal.Nodes[LIndex].Cue = ARemote.Nodes[LIndex].Cue) and
      (ALocal.Nodes[LIndex].Given = ARemote.Nodes[LIndex].Given) and
      (ALocal.Nodes[LIndex].Strength = ARemote.Nodes[LIndex].Strength) and
      (ALocal.Nodes[LIndex].StopChance = ARemote.Nodes[LIndex].StopChance) and
      (ALocal.Nodes[LIndex].Open = ARemote.Nodes[LIndex].Open),
      'Remote graph node state changed');
    Check(Length(ALocal.Nodes[LIndex].Domain) =
      Length(ARemote.Nodes[LIndex].Domain),
      'Remote graph domain size changed');
    for LSpan := 0 to High(ALocal.Nodes[LIndex].Domain) do
    begin
      Check(ALocal.Nodes[LIndex].Domain[LSpan] =
        ARemote.Nodes[LIndex].Domain[LSpan],
        'Remote graph domain changed');
    end;
  end;
end;

procedure CheckStoreIntegration(const APeerPath, ARuntime, ATokenFile: String);
const
  CStoreRevision = 'remote-store-v3';
  CPrompt = 'private-prompt-A';
  CHistory = 'private-previous';
var
  LAudit: TStringList;
  LAuditPath: String;
  LAllowlist: String;
  LClient: TArgoRemoteClient;
  LError: String;
  LIslands: TMuseIslands;
  LLocal: TArgoStore;
  LLocalReply: TReplyGraph;
  LManifestDigest: String;
  LManifestSize: Int64;
  LMetrics: TArgoRemoteMetrics;
  LMetricsBefore: TArgoRemoteMetrics;
  LMetricsWarm: TArgoRemoteMetrics;
  LOptions: TGenerationOptions;
  LRemoved: Integer;
  LPeer: TProcess;
  LRemote: TArgoStore;
  LRemoteReply: TReplyGraph;
  LWarmReply: TReplyGraph;
  LRoot: String;
  LDefault: TStringList;
  LDefaultPath: String;
  LStats: TArgoReadStats;
  LTransport: IArgoArtifactTransport;
  LTransportObject: TArgoRemoteArtifactTransport;
begin
  LRoot := IncludeTrailingPathDelimiter(ARuntime) + 'store-' +
    IntToStr(GetTickCount64);
  LAllowlist := LRoot + '-allowlist.txt';
  LAuditPath := LRoot + '-audit.txt';
  SetLength(LIslands, 2);
  LIslands[0].Id := 1;
  SetLength(LIslands[0].Spans, 1);
  LIslands[0].Spans[0] := 'A';
  SetLength(LIslands[0].Links, 1);
  LIslands[0].Links[0].Target := 2;
  LIslands[0].Links[0].Cue := 'A';
  LIslands[0].Links[0].Given := '';
  LIslands[0].Links[0].Value := 'B';
  LIslands[0].Links[0].Support := 1;
  LIslands[0].Links[0].Stops := 1;
  LIslands[1].Id := 2;
  SetLength(LIslands[1].Spans, 1);
  LIslands[1].Spans[0] := 'B';
  if TArgoWriter.RevisionExists(LRoot, CStoreRevision) then
  begin
    Check(TArgoWriter.RemoveRevision(LRoot, CStoreRevision, LError),
      'Could not replace integration revision ' + LError);
  end;
  Check(TArgoWriter.WriteModel(LRoot, 'remote-model', CStoreRevision,
    LIslands, LError), 'Could not write integration model ' + LError);
  LIslands[0].Links[0].Value := 'C';
  LIslands[1].Spans[0] := 'C';
  if TArgoWriter.RevisionExists(LRoot, 'remote-store-v4') then
  begin
    Check(TArgoWriter.RemoveRevision(LRoot, 'remote-store-v4', LError),
      'Could not replace default-switch revision ' + LError);
  end;
  Check(TArgoWriter.WriteModel(LRoot, 'remote-model', 'remote-store-v4',
    LIslands, LError), 'Could not write default-switch model ' + LError);
  LDefaultPath := IncludeTrailingPathDelimiter(LRoot) + 'default-revision.txt';
  LDefault := TStringList.Create;
  try
    LDefault.Add(CStoreRevision);
    LDefault.SaveToFile(LDefaultPath);
  finally
    LDefault.Free;
  end;
  BuildArgoAllowlist(LRoot, CStoreRevision, LAllowlist,
    LManifestSize, LManifestDigest);

  LLocal := TArgoStore.Create(LRoot, CStoreRevision, 8);
  try
    Check(LLocal.OpenStatus = rsReady, 'Local integration store did not open');
    LOptions := DefaultGenerationOptions;
    LLocalReply := Generate(LLocal, CPrompt, [CHistory], LOptions);
    Check(LLocalReply.Output = 'B', 'Local integration reply did not reach target island');

    LPeer := StartPeer(APeerPath, LRoot, LAllowlist, ATokenFile,
      TestPort(1), 0, '', ArgoRemoteMaximumObjectBytes, '', LAuditPath);
    try
      Check(RawManagementCode(TestPort(1), 'POST', '/v1/pin',
        'wrong-token', '1', 'forged|row') = 401,
        'Unauthorized management request was not rejected');
      Check(RawManagementCode(TestPort(1), 'POST', '/v1/reload',
        CToken, '99', '') = 400,
        'Reload management route ignored the protocol version');
      Check(RawManagementCode(TestPort(1), 'POST', '/v1/pin',
        CToken, '99', CStoreRevision) = 400,
        'Pin management route ignored the protocol version');
      LClient := Client(TestPort(1), CToken);
      LClient.TransportAssurance := ataTestLoopback;
      LTransportObject := TArgoRemoteArtifactTransport.Create(LClient,
        CStoreRevision, LManifestSize, LManifestDigest, True);
      LTransport := LTransportObject;
      LRemote := TArgoStore.Create(CStoreRevision, LTransport, 8);
      try
        Check(LRemote.OpenStatus = rsReady,
          'Remote integration store did not open ' + LRemote.LastError);
        Check(TArgoWriter.CollectUnreferencedArtifacts(LRoot,
          ['remote-store-v4'], LRemoved, LError),
          'Collection with a live remote pin failed ' + LError);
        Check(TArgoWriter.RevisionExists(LRoot, CStoreRevision),
          'Collection removed a remotely pinned revision');
        LMetricsBefore := LTransportObject.Metrics;
        LRemoteReply := Generate(LRemote, CPrompt, [CHistory], LOptions);
        CheckReplyParity(LLocalReply, LRemoteReply);
        LMetrics := LTransportObject.Metrics;
        LDefault := TStringList.Create;
        try
          LDefault.Add('remote-store-v4');
          LDefault.SaveToFile(LDefaultPath);
          LDefault.Clear;
          LDefault.LoadFromFile(LDefaultPath);
          Check((LDefault.Count = 1) and (LDefault[0] = 'remote-store-v4'),
            'Modeled default revision did not change');
        finally
          LDefault.Free;
        end;
        LWarmReply := Generate(LRemote, CPrompt, [CHistory], LOptions);
        CheckReplyParity(LRemoteReply, LWarmReply);
        Check(LRemote.Revision = CStoreRevision,
          'Default switch changed a pinned remote reader');
        LMetricsWarm := LTransportObject.Metrics;
        Check(LMetricsWarm.NetworkBytes = LMetrics.NetworkBytes,
          'Warm generation reread remote artifacts');
        Check(LRemote.FullValidation(LError) = rsReady,
          'Remote full validation failed ' + LError);
        Check((LMetrics.Attempts > 0) and (LMetrics.NetworkBytes > LManifestSize),
          'Remote generation did not read island artifacts over the peer');
        LStats := LRemote.Stats;
        LAudit := TStringList.Create;
        try
          LAudit.LoadFromFile(LAuditPath);
          Check((Pos('GET|/v1/artifact|', LAudit.Text) > 0) and
            (Pos('|extra=1', LAudit.Text) = 0) and (Pos(CToken, LAudit.Text) = 0) and
            (Pos(CPrompt, LAudit.Text) = 0) and (Pos(CHistory, LAudit.Text) = 0) and
            (Pos('forged', LAudit.Text) = 0),
            'Unexpected request body, query, header or private field in peer audit');
          WriteLn('remote-audit=artifact-only, records=', LAudit.Count);
        finally
          LAudit.Free;
        end;
        WriteLn('remote-cold-attempts=', LMetrics.Attempts - LMetricsBefore.Attempts,
          ' bytes=', LMetrics.NetworkBytes - LMetricsBefore.NetworkBytes,
          ' elapsed-ms=', LMetrics.ElapsedMilliseconds - LMetricsBefore.ElapsedMilliseconds);
        WriteLn('remote-warm-attempts=', LMetricsWarm.Attempts - LMetrics.Attempts,
          ' bytes=', LMetricsWarm.NetworkBytes - LMetrics.NetworkBytes,
          ' elapsed-ms=', LMetricsWarm.ElapsedMilliseconds - LMetrics.ElapsedMilliseconds,
          ' cache-hits=', LStats.CacheHits);
      finally
        LRemote.Free;
        LTransport := nil;
      end;
    finally
      LPeer.Terminate(0);
      LPeer.WaitOnExit;
      LPeer.Free;
    end;
  finally
    LLocal.Free;
  end;
end;

procedure WaitForPath(const APath: String);
var
  LDeadline: QWord;
begin
  LDeadline := GetTickCount64 + 10000;
  while not FileExists(APath) do
  begin
    Check(GetTickCount64 < LDeadline, 'Timed out waiting for ' + APath);
    Sleep(10);
  end;
end;

procedure RunRemoteReadChild;
var
  LAnchor: TArgoRemoteTrustAnchor;
  LClient: TArgoRemoteClient;
  LError: String;
  LLines: TStringList;
  LReader: TArgoStore;
  LTransport: IArgoArtifactTransport;
begin
  LLines := TStringList.Create;
  try
    LLines.LoadFromFile(ParamStr(3));
    Check(LLines.Count = 1, 'Invalid child token file');
    Check(LoadArgoRemoteTrustAnchor(ParamStr(4), LAnchor, LError), LError);
    LClient := TArgoRemoteClient.Create(ParamStr(2), Trim(LLines[0]));
    LClient.TransportAssurance := ataTestLoopback;
    LTransport := TArgoRemoteArtifactTransport.Create(LClient,
      LAnchor.RevisionID, LAnchor.ManifestSize, LAnchor.ManifestDigest, True);
    LReader := TArgoStore.Create(LAnchor.RevisionID, LTransport, 4);
    try
      Check(LReader.OpenStatus = rsReady, LReader.LastError);
      Check(LReader.FullValidation(LError) = rsReady, LError);
    finally
      LReader.Free;
      LTransport := nil;
    end;
    LLines.Text := 'ready' + LineEnding;
    LLines.SaveToFile(ParamStr(5));
  finally
    LLines.Free;
  end;
end;

procedure CheckLifecycleOverlap(const APeerPath, ARuntime,
  ATokenFile: String);
var
  LAllowlist: String;
  LAnchor: TArgoRemoteTrustAnchor;
  LAnchorPath: String;
  LArtifacts: TArgoRevisionArtifacts;
  LBuilder: TLearningRevisionBuilder;
  LChild: TProcess;
  LCollection: TCollectionReceipt;
  LError: String;
  LManager: TRevisionManager;
  LMultiAllowlist: String;
  LMultiAnchorV1: TArgoRemoteTrustAnchor;
  LMultiAnchorV2: TArgoRemoteTrustAnchor;
  LMultiPeer: TProcess;
  LMultiReaderV1: TArgoStore;
  LMultiReaderV2: TArgoStore;
  LMultiTransportV1: IArgoArtifactTransport;
  LMultiTransportV2: IArgoArtifactTransport;
  LPeer: TProcess;
  LPublication: TPublicationReceipt;
  LReloadClient: TArgoRemoteClient;
  LRequest: TStageRequest;
  LResultPath: String;
  LRoot: String;
  LSignalPath: String;
  LSources: TRevisionSources;
  LStage: TStageReceipt;
begin
  LRoot := IncludeTrailingPathDelimiter(ARuntime) + 'lifecycle-' +
    IntToStr(GetTickCount64);
  LAllowlist := LRoot + '.allowlist';
  LAnchorPath := LRoot + '.anchor';
  LSignalPath := LRoot + '.signal';
  LResultPath := LRoot + '.result';
  LMultiAllowlist := LAllowlist + '.multi';
  LBuilder := TLearningRevisionBuilder.Create(DefaultLearningLimits);
  LArtifacts := TArgoRevisionArtifacts.Create;
  LManager := TRevisionManager.Create(LRoot, 'remote-model',
    LBuilder, LArtifacts);
  try
    SetLength(LSources, 1);
    LSources[0].ContributionId := 'source-one';
    LSources[0].Bytes := TEncoding.UTF8.GetBytes('alpha beta alpha beta');
    LRequest := Default(TStageRequest);
    LRequest.ModelId := 'remote-model';
    LRequest.RevisionId := 'v1';
    LRequest.Mode := smRebuild;
    LRequest.ActorId := 'tester';
    Check(LManager.Stage(LRequest, LSources, LStage), LStage.Message);
    Check(LManager.Publish('v1', '', LPublication, 'tester'),
      LPublication.Message);
    LSources[0].ContributionId := 'source-two';
    LSources[0].Bytes := TEncoding.UTF8.GetBytes('beta gamma beta gamma');
    LRequest.RevisionId := 'v2';
    LRequest.BaseRevisionId := 'v1';
    LRequest.ExpectedDefaultRevision := 'v1';
    LRequest.Mode := smIncremental;
    Check(LManager.Stage(LRequest, LSources, LStage), LStage.Message);
    Check(not ExportArgoPeerRevisions(LManager.ModelRoot, ['v1', 'v1'], 'v1',
      LMultiAllowlist, LAnchorPath + '.duplicate', LAnchor, LError),
      'Multi-revision export accepted a duplicate revision');
    Check(ExportArgoPeerRevisions(LManager.ModelRoot, ['v1', 'v2'], 'v1',
      LMultiAllowlist, LAnchorPath + '.multi-v1', LMultiAnchorV1,
      LError), LError);
    Check(ExportArgoPeerRevisions(LManager.ModelRoot, ['v1', 'v2'], 'v2',
      LMultiAllowlist, LAnchorPath + '.multi-v2', LMultiAnchorV2,
      LError), LError);
    LMultiPeer := StartPeer(APeerPath, LManager.ModelRoot, LMultiAllowlist,
      ATokenFile, TestPort(5), 0, '', ArgoRemoteMaximumObjectBytes, '');
    try
      LMultiTransportV1 := TArgoRemoteArtifactTransport.Create(
        Client(TestPort(5), CToken), LMultiAnchorV1.RevisionID,
        LMultiAnchorV1.ManifestSize, LMultiAnchorV1.ManifestDigest, True);
      LMultiTransportV2 := TArgoRemoteArtifactTransport.Create(
        Client(TestPort(5), CToken), LMultiAnchorV2.RevisionID,
        LMultiAnchorV2.ManifestSize, LMultiAnchorV2.ManifestDigest, True);
      LMultiReaderV1 := TArgoStore.Create('v1', LMultiTransportV1, 2);
      LMultiReaderV2 := TArgoStore.Create('v2', LMultiTransportV2, 2);
      try
        Check((LMultiReaderV1.OpenStatus = rsReady) and
          (LMultiReaderV2.OpenStatus = rsReady),
          'One multi-revision allowlist did not open v1 and v2 concurrently');
        Check((LMultiReaderV1.FullValidation(LError) = rsReady) and
          (LMultiReaderV2.FullValidation(LError) = rsReady),
          'Multi-revision peer validation failed: ' + LError);
      finally
        LMultiReaderV2.Free;
        LMultiReaderV1.Free;
        LMultiTransportV2 := nil;
        LMultiTransportV1 := nil;
      end;
    finally
      LMultiPeer.Terminate(0);
      LMultiPeer.WaitOnExit;
      LMultiPeer.Free;
    end;
    Check(ExportArgoPeerRevision(LManager.ModelRoot, 'v1', LAllowlist,
      LAnchorPath, LAnchor, LError), LError);
    LPeer := StartPeer(APeerPath, LManager.ModelRoot, LAllowlist,
      ATokenFile, TestPort(4), 500, '', ArgoRemoteMaximumObjectBytes,
      LSignalPath);
    try
      LChild := TProcess.Create(nil);
      try
        LChild.Executable := ParamStr(0);
        LChild.Parameters.Add('--remote-read');
        LChild.Parameters.Add('http://127.0.0.1:' + IntToStr(TestPort(4)));
        LChild.Parameters.Add(ATokenFile);
        LChild.Parameters.Add(LAnchorPath);
        LChild.Parameters.Add(LResultPath);
        LChild.Options := [poNoConsole];
        LChild.Execute;
        WaitForPath(LSignalPath);
        Check(ExportArgoPeerRevision(LManager.ModelRoot, 'v2', LAllowlist,
          LAnchorPath + '.v2', LAnchor, LError), LError);
        LReloadClient := Client(TestPort(4), CToken);
        try
          Check(LReloadClient.ReloadPeer(LError) = arsUnavailable,
            'Reload removed an actively pinned revision');
        finally
          LReloadClient.Free;
        end;
        Check(LManager.Publish('v2', 'v1', LPublication, 'tester'),
          LPublication.Message);
        Check(LManager.Collect(LCollection, LError, 'tester'), LError);
        Check(TArgoWriter.RevisionExists(LManager.ModelRoot, 'v1'),
          'Publish-time collection removed the remotely pinned revision');
        WaitForPath(LResultPath);
        LChild.WaitOnExit;
        Check(LChild.ExitStatus = 0, 'Remote reader child failed');
        LReloadClient := Client(TestPort(4), CToken);
        try
          Check(LReloadClient.ReloadPeer(LError) = arsAvailable,
            'Reload did not recover after pin release: ' + LError);
        finally
          LReloadClient.Free;
        end;
        Check(LManager.Collect(LCollection, LError, 'tester'), LError);
        Check(not TArgoWriter.RevisionExists(LManager.ModelRoot, 'v1'),
          'Released remote revision pin survived collection');
        WriteLn('remote-lifecycle-overlap=publish+collect+pin-release');
      finally
        if LChild.Running then
        begin
          LChild.Terminate(1);
        end;
        LChild.Free;
      end;
    finally
      LPeer.Terminate(0);
      LPeer.WaitOnExit;
      LPeer.Free;
    end;
  finally
    LManager.Free;
    LArtifacts.Free;
    LBuilder.Free;
  end;
end;

procedure CheckStorageLeaseAndCorruptPins(const ARuntime: String);
var
  LError: String;
  LLease: TLifecycleLease;
  LRoot: String;
  LStream: TFileStream;
begin
  LRoot := IncludeTrailingPathDelimiter(ARuntime) + 'storage-lock-' +
    IntToStr(GetTickCount64);
  ForceDirectories(LRoot);
  Check(TryAcquireLifecycleLease(IncludeTrailingPathDelimiter(LRoot) +
    'storage.lease', LLease, LError), LError);
  try
    Check(not TArgoWriter.WriteModel(LRoot, 'remote-model',
      'lease-blocked', [], LError),
      'Direct WriteModel ignored the storage lease');
  finally
    LLease.Free;
  end;
  Check(TArgoWriter.WriteModel(LRoot, 'remote-model',
    'lease-blocked', [], LError), LError);
  ForceDirectories(IncludeTrailingPathDelimiter(LRoot) + 'pins');
  LStream := TFileStream.Create(IncludeTrailingPathDelimiter(LRoot) +
    'pins' + DirectorySeparator + 'broken.pin', fmCreate);
  LStream.Free;
  Check(not TArgoWriter.RemoveRevision(LRoot, 'lease-blocked', LError) and
    (Pos('pin', LowerCase(LError)) > 0),
    'Corrupt pin record did not fail closed');
end;

var
  LRuntime: String;
  LObjectPath: String;
  LAllowlist: String;
  LPeerPath: String;
  LTokenFile: String;
  LBytes: TBytes;
  LDigest: String;
  LLines: TStringList;

begin
  if (ParamCount = 5) and (ParamStr(1) = '--remote-read') then
  begin
    RunRemoteReadChild;
    Halt(0);
  end;
  if ParamCount <> 2 then
  begin
    raise EArgumentException.Create('Usage: muse.remote <runtime-dir> <argo-peer>');
  end;
  LRuntime := ExpandFileName(ParamStr(1));
  LPeerPath := ExpandFileName(ParamStr(2));
  ForceDirectories(LRuntime);
  LObjectPath := IncludeTrailingPathDelimiter(LRuntime) + 'bridge.island';
  LAllowlist := IncludeTrailingPathDelimiter(LRuntime) + 'allowlist.txt';
  LTokenFile := IncludeTrailingPathDelimiter(LRuntime) + 'peer-token.txt';
  LBytes := TEncoding.UTF8.GetBytes('target-island' + #0 + 'A-to-B');
  LDigest := ArgoSha256(LBytes);
  SaveBytes(LObjectPath, LBytes);
  LLines := TStringList.Create;
  try
    LLines.Add('# revision|object|kind|relative-path|size|sha256');
    LLines.Add(CRevision + '|' + CObject + '|' + CKind + '|bridge.island|' +
      IntToStr(Length(LBytes)) + '|' + LDigest);
    LLines.SaveToFile(LAllowlist);
    LLines.Clear;
    LLines.Add(CToken);
    LLines.SaveToFile(LTokenFile);
  finally
    LLines.Free;
  end;

  CheckConfiguration;
  CheckPeer(LPeerPath, LRuntime, LAllowlist, LTokenFile, LBytes, LDigest);
  CheckFailures(LPeerPath, LRuntime, LAllowlist, LTokenFile, LBytes, LDigest);
  CheckFault(LPeerPath, LRuntime, LAllowlist, LTokenFile, LBytes,
    LDigest, 'bad-request', ArgoRemoteMaximumObjectBytes, arsProtocolError);
  CheckFault(LPeerPath, LRuntime, LAllowlist, LTokenFile, LBytes,
    LDigest, 'truncated', ArgoRemoteMaximumObjectBytes, arsDamaged);
  CheckFault(LPeerPath, LRuntime, LAllowlist, LTokenFile, LBytes,
    LDigest, 'corrupt-body', ArgoRemoteMaximumObjectBytes, arsDamaged);
  CheckFault(LPeerPath, LRuntime, LAllowlist, LTokenFile, LBytes,
    LDigest, '', 1, arsDamaged);
  CheckMidRetryCancellation(LPeerPath, LRuntime, LTokenFile, LBytes, LDigest);
  CheckStoreIntegration(LPeerPath, LRuntime, LTokenFile);
  CheckLifecycleOverlap(LPeerPath, LRuntime, LTokenFile);
  CheckStorageLeaseAndCorruptPins(LRuntime);
  WriteLn('remote-bytes=', Length(LBytes), ' sha256=', LDigest);
  WriteLn('remote-parity=output+decision-graph');
  WriteLn('PASS Muse remote Argo');
end.
