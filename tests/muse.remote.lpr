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
  Sockets,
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
  else if LMagic = 'ARGOCLD1' then
  begin
    Result := 'cloud';
  end
  else if (Copy(LMagic, 1, 6) = 'ARGOID') or
      (Copy(LMagic, 1, 6) = 'ARGOSP') or
      (Copy(LMagic, 1, 6) = 'ARGOCI') or
      (Copy(LMagic, 1, 6) = 'ARGOSC') then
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
          Check(RawManagementCode(TestPort(4), 'POST', '/v1/reload', CToken,
            '1', '') = 409,
            'Pinned-revision reload did not return deterministic HTTP 409');
          Check(LReloadClient.ReloadPeer(LError) = arsWrongRevision,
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

type
  TDropFirstPinProxy = class(TThread)
  private
    FAccepted: Integer;
    FDropCount: Integer;
    FFailed: Boolean;
    FError: String;
    FFirstToken: String;
    FMaxConnections: Integer;
    FServer: TSocket;
    FTargetPort: Integer;
  protected
    procedure Execute; override;
  public
    constructor Create(const ATargetPort, ADropCount,
      AMaxConnections: Integer);
    destructor Destroy; override;
    function Port: Integer;
    procedure StopListening;
    property Accepted: Integer read FAccepted;
    property Failed: Boolean read FFailed;
    property ErrorText: String read FError;
    property FirstToken: String read FFirstToken;
  end;

  TMgmtStubMode = (msmDropThen204, msm503Then204, msmStall);

  TMgmtStubThread = class(TThread)
  private
    FAccepted: Integer;
    FMaxConnections: Integer;
    FMode: TMgmtStubMode;
    FServer: TSocket;
  protected
    procedure Execute; override;
  public
    constructor Create(const AMode: TMgmtStubMode;
      const AMaxConnections: Integer);
    destructor Destroy; override;
    function Port: Integer;
    procedure StopListening;
    property Accepted: Integer read FAccepted;
  end;

  TReloadThread = class(TThread)
  private
    FError: String;
    FPort: Integer;
    FStatus: TArgoRemoteStatus;
    FToken: String;
  protected
    procedure Execute; override;
  public
    constructor Create(const APort: Integer; const AToken: String);
    property Status: TArgoRemoteStatus read FStatus;
    property ErrorText: String read FError;
  end;

function BindLoopbackSocket(out APort: Integer): TSocket;
var
  LAddr: TInetSockAddr;
  LLen: TSockLen;
begin
  Result := fpSocket(AF_INET, SOCK_STREAM, 0);
  Check(Result <> TSocket(-1), 'Could not create loopback test socket');
  LAddr := Default(TInetSockAddr);
  LAddr.sin_family := AF_INET;
  LAddr.sin_addr := StrToNetAddr('127.0.0.1');
  LAddr.sin_port := 0;
  LLen := SizeOf(LAddr);
  Check(fpBind(Result, @LAddr, LLen) = 0, 'Could not bind loopback socket');
  Check(fpGetSockName(Result, @LAddr, @LLen) = 0, 'Could not query port');
  Check(fpListen(Result, 8) = 0, 'Could not listen on loopback socket');
  APort := ntohs(LAddr.sin_port);
end;

function ExtractHeaderValue(const ARaw, AName: RawByteString): String;
var
  LLines: TStringList;
  LIndex: Integer;
  LPrefix: String;
begin
  Result := '';
  LPrefix := LowerCase(String(AName)) + ':';
  LLines := TStringList.Create;
  try
    LLines.Text := String(ARaw);
    for LIndex := 0 to LLines.Count - 1 do
    begin
      if Pos(LPrefix, LowerCase(LLines[LIndex])) = 1 then
      begin
        Result := Trim(Copy(LLines[LIndex], Length(LPrefix) + 1, MaxInt));
        Exit;
      end;
    end;
  finally
    LLines.Free;
  end;
end;

constructor TDropFirstPinProxy.Create(const ATargetPort, ADropCount,
  AMaxConnections: Integer);
var
  LPort: Integer;
begin
  inherited Create(True);
  FreeOnTerminate := False;
  FTargetPort := ATargetPort;
  FDropCount := ADropCount;
  FMaxConnections := AMaxConnections;
  FAccepted := 0;
  FFailed := False;
  FError := '';
  FFirstToken := '';
  FServer := BindLoopbackSocket(LPort);
end;

destructor TDropFirstPinProxy.Destroy;
begin
  StopListening;
  inherited Destroy;
end;

function TDropFirstPinProxy.Port: Integer;
var
  LAddr: TInetSockAddr;
  LLen: TSockLen;
begin
  LLen := SizeOf(LAddr);
  Check(fpGetSockName(FServer, @LAddr, @LLen) = 0, 'proxy getsockname');
  Result := ntohs(LAddr.sin_port);
end;

procedure TDropFirstPinProxy.StopListening;
begin
  if FServer <> TSocket(-1) then
  begin
    CloseSocket(FServer);
    FServer := TSocket(-1);
  end;
end;

procedure TDropFirstPinProxy.Execute;
var
  LAddr: TInetSockAddr;
  LBuffer: array[0..4095] of Byte;
  LClient: TSocket;
  LCount: Integer;
  LReply: RawByteString;
  LRequest: RawByteString;
  LSize: Integer;
  LUpstream: TSocket;
begin
  try
    while FAccepted < FMaxConnections do
    begin
      LClient := fpAccept(FServer, nil, nil);
      if LClient = TSocket(-1) then
      begin
        Exit;
      end;
      try
        LRequest := '';
        repeat
          LSize := fpRecv(LClient, @LBuffer[0], SizeOf(LBuffer), 0);
          if LSize <= 0 then
          begin
            Break;
          end;
          SetLength(LRequest, Length(LRequest) + LSize);
          Move(LBuffer[0], LRequest[Length(LRequest) - LSize + 1], LSize);
        until Pos(#13#10#13#10, LRequest) <> 0;
        LUpstream := fpSocket(AF_INET, SOCK_STREAM, 0);
        if LUpstream = TSocket(-1) then
        begin
          raise Exception.Create('proxy upstream socket failed');
        end;
        try
          LAddr := Default(TInetSockAddr);
          LAddr.sin_family := AF_INET;
          LAddr.sin_addr := StrToNetAddr('127.0.0.1');
          LAddr.sin_port := htons(FTargetPort);
          if fpConnect(LUpstream, @LAddr, SizeOf(LAddr)) <> 0 then
          begin
            raise Exception.Create('proxy connect failed');
          end;
          if Length(LRequest) > 0 then
          begin
            LCount := fpSend(LUpstream, @LRequest[1], Length(LRequest), 0);
            if LCount <> Length(LRequest) then
            begin
              raise Exception.Create('proxy send failed');
            end;
          end;
          LReply := '';
          repeat
            LSize := fpRecv(LUpstream, @LBuffer[0], SizeOf(LBuffer), 0);
            if LSize <= 0 then
            begin
              Break;
            end;
            SetLength(LReply, Length(LReply) + LSize);
            Move(LBuffer[0], LReply[Length(LReply) - LSize + 1], LSize);
          until False;
        finally
          CloseSocket(LUpstream);
        end;
        Inc(FAccepted);
        if FFirstToken = '' then
        begin
          FFirstToken := ExtractHeaderValue(LReply, ArgoHeaderPin);
        end;
        if FAccepted > FDropCount then
        begin
          if Length(LReply) > 0 then
          begin
            fpSend(LClient, @LReply[1], Length(LReply), 0);
          end;
        end;
      finally
        CloseSocket(LClient);
      end;
    end;
  except
    on LException: Exception do
    begin
      FFailed := True;
      FError := LException.Message;
    end;
  end;
end;

constructor TMgmtStubThread.Create(const AMode: TMgmtStubMode;
  const AMaxConnections: Integer);
var
  LPort: Integer;
begin
  inherited Create(True);
  FreeOnTerminate := False;
  FMode := AMode;
  FMaxConnections := AMaxConnections;
  FAccepted := 0;
  FServer := BindLoopbackSocket(LPort);
end;

destructor TMgmtStubThread.Destroy;
begin
  StopListening;
  inherited Destroy;
end;

function TMgmtStubThread.Port: Integer;
var
  LAddr: TInetSockAddr;
  LLen: TSockLen;
begin
  LLen := SizeOf(LAddr);
  Check(fpGetSockName(FServer, @LAddr, @LLen) = 0, 'stub getsockname');
  Result := ntohs(LAddr.sin_port);
end;

procedure TMgmtStubThread.StopListening;
begin
  if FServer <> TSocket(-1) then
  begin
    CloseSocket(FServer);
    FServer := TSocket(-1);
  end;
end;

procedure TMgmtStubThread.Execute;
var
  LBuffer: array[0..2047] of Byte;
  LClient: TSocket;
  LReply: RawByteString;
  LRequest: RawByteString;
  LSize: Integer;
begin
  while FAccepted < FMaxConnections do
  begin
    LClient := fpAccept(FServer, nil, nil);
    if LClient = TSocket(-1) then
    begin
      Exit;
    end;
    try
      LRequest := '';
      repeat
        LSize := fpRecv(LClient, @LBuffer[0], SizeOf(LBuffer), 0);
        if LSize <= 0 then
        begin
          Break;
        end;
        SetLength(LRequest, Length(LRequest) + LSize);
        Move(LBuffer[0], LRequest[Length(LRequest) - LSize + 1], LSize);
      until Pos(#13#10#13#10, LRequest) <> 0;
      Inc(FAccepted);
      case FMode of
        msmDropThen204:
          begin
            if FAccepted >= 2 then
            begin
              LReply := 'HTTP/1.1 204 No Content'#13#10 +
                'Connection: close'#13#10#13#10;
              fpSend(LClient, @LReply[1], Length(LReply), 0);
            end;
          end;
        msm503Then204:
          begin
            if FAccepted = 1 then
            begin
              LReply := 'HTTP/1.1 503 Service Unavailable'#13#10 +
                'Connection: close'#13#10'Content-Length: 4'#13#10#13#10 +
                'busy';
            end
            else
            begin
              LReply := 'HTTP/1.1 204 No Content'#13#10 +
                'Connection: close'#13#10#13#10;
            end;
            fpSend(LClient, @LReply[1], Length(LReply), 0);
          end;
        msmStall:
          begin
            Sleep(500);
          end;
      end;
    finally
      CloseSocket(LClient);
    end;
  end;
end;

constructor TReloadThread.Create(const APort: Integer; const AToken: String);
begin
  inherited Create(True);
  FreeOnTerminate := False;
  FPort := APort;
  FToken := AToken;
  FStatus := arsUnavailable;
  FError := '';
end;

procedure TReloadThread.Execute;
var
  LClient: TArgoRemoteClient;
begin
  LClient := Client(FPort, FToken);
  try
    LClient.IOTimeout := 10000;
    FStatus := LClient.ReloadPeer(FError);
  finally
    LClient.Free;
  end;
end;

procedure CheckIdempotentPinReplayAndRestart(const APeerPath, ARuntime,
  ATokenFile: String);
var
  LAllowlist: String;
  LAnchor: TArgoRemoteTrustAnchor;
  LAnchorPath: String;
  LAutoToken: String;
  LClient: TArgoRemoteClient;
  LCommittedToken: String;
  LError: String;
  LIsland: TMuseIsland;
  LIslands: TMuseIslands;
  LNoOpToken: String;
  LPeer: TProcess;
  LPinRecords: TArgoPinInfos;
  LProxy: TDropFirstPinProxy;
  LReader2: TArgoStore;
  LRecovered: Boolean;
  LRemoved: Integer;
  LRoot: String;
  LStatus: TArgoRemoteStatus;
  LToken1: String;
  LTransport2: IArgoArtifactTransport;
begin
  LRoot := IncludeTrailingPathDelimiter(ARuntime) + 'pin-replay-' +
    IntToStr(GetTickCount64);
  LAllowlist := LRoot + '-allowlist.txt';
  LAnchorPath := LRoot + '-anchor.txt';
  SetLength(LIslands, 2);
  LIslands[0].Id := 1;
  SetLength(LIslands[0].Spans, 1);
  LIslands[0].Spans[0] := 'A';
  SetLength(LIslands[0].Links, 1);
  LIslands[0].Links[0].Target := 2;
  LIslands[0].Links[0].Cue := 'A';
  LIslands[0].Links[0].Value := 'B';
  LIslands[0].Links[0].Support := 1;
  LIslands[0].Links[0].Stops := 1;
  LIslands[1].Id := 2;
  SetLength(LIslands[1].Spans, 1);
  LIslands[1].Spans[0] := 'B';
  Check(TArgoWriter.WriteModel(LRoot, 'replay-model', 'v1', LIslands, LError),
    LError);
  Check(ExportArgoPeerRevision(LRoot, 'v1', LAllowlist, LAnchorPath, LAnchor,
    LError), LError);

  LPeer := StartPeer(APeerPath, LRoot, LAllowlist, ATokenFile, TestPort(6), 0);
  try
    { Independent Reader 2 stays alive throughout Reader 1's drop+restart. }
    LTransport2 := TArgoRemoteArtifactTransport.Create(
      Client(TestPort(6), CToken), LAnchor.RevisionID, LAnchor.ManifestSize,
      LAnchor.ManifestDigest, True);
    LReader2 := TArgoStore.Create('v1', LTransport2, 4);
    try
      Check(LReader2.OpenStatus = rsReady, LReader2.LastError);

      { Drop first committed 201 reply for op_restart_replay. }
      LProxy := TDropFirstPinProxy.Create(TestPort(6), 1, 1);
      try
        LProxy.Start;
        LClient := Client(LProxy.Port, CToken);
        try
          LClient.MaximumAttempts := 1;
          LStatus := LClient.AcquireRevisionPin('v1', 'op_restart_replay',
            LToken1, LError);
          Check(LStatus = arsUnavailable,
            'Dropped pin reply unexpectedly reported success');
        finally
          LClient.Free;
        end;
        LProxy.WaitFor;
        Check(not LProxy.Failed, LProxy.ErrorText);
        LCommittedToken := LProxy.FirstToken;
        Check(LCommittedToken <> '',
          'Proxy did not observe committed first pin token');
      finally
        LProxy.Free;
      end;
      Check(TArgoWriter.ListPinRecords(LRoot, LPinRecords, LError) and
        (Length(LPinRecords) = 2),
        'Expected 2 durable pins (Reader 2 + committed op_restart_replay)');

      { Restart peer completely; replay same operation ID -> same durable token. }
      LPeer.Terminate(0);
      LPeer.WaitOnExit;
      LPeer.Free;
      LPeer := StartPeer(APeerPath, LRoot, LAllowlist, ATokenFile,
        TestPort(6), 0);

      LClient := Client(TestPort(6), CToken);
      try
        LStatus := LClient.AcquireRevisionPin('v1', 'op_restart_replay',
          LToken1, LError);
        Check((LStatus = arsAvailable) and (LToken1 = LCommittedToken),
          'Post-restart operation replay did not return exact durable token');
      finally
        LClient.Free;
      end;
      Check(TArgoWriter.ListPinRecords(LRoot, LPinRecords, LError) and
        (Length(LPinRecords) = 2),
        'Post-restart replay created a duplicate stranded pin');

      { Automatic in-call retry with auto-generated operation ID leaves 1 pin. }
      LProxy := TDropFirstPinProxy.Create(TestPort(6), 1, 2);
      try
        LProxy.Start;
        LClient := Client(LProxy.Port, CToken);
        try
          LClient.MaximumAttempts := 2;
          LStatus := LClient.AcquireRevisionPin('v1', LAutoToken, LError);
          Check((LStatus = arsAvailable) and
            (LAutoToken = LProxy.FirstToken),
            'Automatic retry did not reuse durable operation token: ' + LError);
        finally
          LClient.Free;
        end;
        LProxy.WaitFor;
        Check((not LProxy.Failed) and (LProxy.Accepted = 2),
          'Expected 2 attempts on drop-first automatic retry');
      finally
        LProxy.Free;
      end;
      Check(TArgoWriter.ListPinRecords(LRoot, LPinRecords, LError) and
        (Length(LPinRecords) = 3),
        'Automatic retry created more than one pin');
      LClient := Client(TestPort(6), CToken);
      try
        Check(LClient.ReleaseRevisionPin(LAutoToken, LError) = arsAvailable,
          LError);
      finally
        LClient.Free;
      end;

      { Explicit empty operation ID must NEVER automatically replay on drop. }
      LProxy := TDropFirstPinProxy.Create(TestPort(6), 1, 2);
      try
        LProxy.Start;
        LClient := Client(LProxy.Port, CToken);
        try
          LClient.MaximumAttempts := 3;
          LStatus := LClient.AcquireRevisionPin('v1', '', LNoOpToken, LError);
          Check(LStatus = arsUnavailable,
            'Ambiguous no-operation pin write unexpectedly succeeded');
        finally
          LClient.Free;
        end;
        LProxy.StopListening;
        LProxy.WaitFor;
        Check(LProxy.Accepted = 1,
          'Client replayed an ambiguous pin write without an operation ID');
        Check(TArgoWriter.RecoverOrphanPin(LRoot, LProxy.FirstToken,
          'tester', 'cleanup ambiguous no-op test pin', LRecovered, LError) and
          LRecovered, LError);
      finally
        LProxy.Free;
      end;

      { Release Reader 1 -> Reader 2 still works; release Reader 2 -> 0 pins. }
      LClient := Client(TestPort(6), CToken);
      try
        Check(LClient.ReleaseRevisionPin(LToken1, LError) = arsAvailable,
          LError);
      finally
        LClient.Free;
      end;
      Check(LReader2.ReadIsland(1, LIsland) = rsReady,
        'Releasing Reader 1 broke independent Reader 2');
      Check(not TArgoWriter.RemoveRevision(LRoot, 'v1', LError),
        'Revision was removed while Reader 2 was still pinned');
    finally
      LReader2.Free;
      LTransport2 := nil;
    end;
    Check(TArgoWriter.ListPinRecords(LRoot, LPinRecords, LError) and
      (Length(LPinRecords) = 0),
      'Pins remained after both readers released');
    Check(TArgoWriter.RemoveRevision(LRoot, 'v1', LError), LError);
    Check(TArgoWriter.CollectUnreferencedArtifacts(LRoot, [], LRemoved,
      LError) and (LRemoved > 0), LError);
  finally
    LPeer.Terminate(0);
    LPeer.WaitOnExit;
    LPeer.Free;
  end;
end;

procedure CheckReloadNonBlockingAndTransportErrors(const APeerPath, ARuntime,
  ATokenFile: String);
var
  LAllowlist: String;
  LAnchor: TArgoRemoteTrustAnchor;
  LAnchorPath: String;
  LBytes: TBytes;
  LClient: TArgoRemoteClient;
  LError: String;
  LIslands: TMuseIslands;
  LLease: TLifecycleLease;
  LPeer: TProcess;
  LReloadThread: TReloadThread;
  LResult: TArgoRemoteResult;
  LRoot: String;
  LStatus: TArgoRemoteStatus;
  LStub: TMgmtStubThread;
  LTotal: Int64;
  LTransport: TArgoRemoteArtifactTransport;
begin
  LRoot := IncludeTrailingPathDelimiter(ARuntime) + 'reload-nonblock-' +
    IntToStr(GetTickCount64);
  LAllowlist := LRoot + '-allowlist.txt';
  LAnchorPath := LRoot + '-anchor.txt';
  SetLength(LIslands, 1);
  LIslands[0].Id := 1;
  SetLength(LIslands[0].Spans, 1);
  LIslands[0].Spans[0] := 'A';
  Check(TArgoWriter.WriteModel(LRoot, 'reload-model', 'v1', LIslands, LError),
    LError);
  Check(ExportArgoPeerRevision(LRoot, 'v1', LAllowlist, LAnchorPath, LAnchor,
    LError), LError);

  { 1. Blocked Reload holding storage.lease wait must NOT stall GET /v1/artifact. }
  LPeer := StartPeer(APeerPath, LRoot, LAllowlist, ATokenFile, TestPort(7), 0);
  try
    Check(AcquireLifecycleLease(IncludeTrailingPathDelimiter(LRoot) +
      'storage.lease', lmShared, 1000, LLease, LError), LError);
    LReloadThread := TReloadThread.Create(TestPort(7), CToken);
    try
      LReloadThread.Start;
      Sleep(150);
      LClient := Client(TestPort(7), CToken);
      try
        LClient.IOTimeout := 600;
        LResult := LClient.FetchObject('v1', 'manifest', 'manifest',
          LAnchor.ManifestSize, LAnchor.ManifestDigest);
        Check(LResult.Status = arsAvailable,
          'GET /v1/artifact stalled behind blocked Reload: ' + LResult.Error);
      finally
        LClient.Free;
      end;
      LLease.Free;
      LLease := nil;
      LReloadThread.WaitFor;
      Check(LReloadThread.Status = arsAvailable,
        'Reload did not finish after shared lease release: ' +
        LReloadThread.ErrorText);
    finally
      LLease.Free;
      LReloadThread.Free;
    end;
  finally
    LPeer.Terminate(0);
    LPeer.WaitOnExit;
    LPeer.Free;
  end;

  { 2. Management retry on drop & 503->204 clean AError + arsTimeout. }
  LStub := TMgmtStubThread.Create(msmDropThen204, 2);
  try
    LStub.Start;
    LClient := Client(LStub.Port, CToken);
    try
      LClient.MaximumAttempts := 3;
      LStatus := LClient.ReloadPeer(LError);
      Check((LStatus = arsAvailable) and (LError = ''),
        'Drop-then-204 management retry failed: ' + LError);
    finally
      LClient.Free;
    end;
    LStub.WaitFor;
    Check(LStub.Accepted = 2, 'Expected 2 attempts on drop-then-204');
  finally
    LStub.Free;
  end;

  LStub := TMgmtStubThread.Create(msm503Then204, 2);
  try
    LStub.Start;
    LClient := Client(LStub.Port, CToken);
    try
      LClient.MaximumAttempts := 3;
      LStatus := LClient.ReloadPeer(LError);
      Check((LStatus = arsAvailable) and (LError = ''),
        '503-then-204 management retry leaked stale error: ' + LError);
    finally
      LClient.Free;
    end;
    LStub.WaitFor;
  finally
    LStub.Free;
  end;

  LStub := TMgmtStubThread.Create(msmStall, 1);
  try
    LStub.Start;
    LClient := Client(LStub.Port, CToken);
    try
      LClient.MaximumAttempts := 1;
      LClient.IOTimeout := 200;
      LStatus := LClient.ReloadPeer(LError);
      Check(LStatus = arsTimeout,
        'Stalled management request was not classified as arsTimeout');
    finally
      LClient.Free;
    end;
    LStub.WaitFor;
  finally
    LStub.Free;
  end;

  { 3. Unset transport assurance must map to rsIncompatible (not rsDamaged). }
  LClient := TArgoRemoteClient.Create('http://127.0.0.1:' +
    IntToStr(TestPort(7)), CToken);
  LTransport := TArgoRemoteArtifactTransport.Create(LClient,
    LAnchor.RevisionID, LAnchor.ManifestSize, LAnchor.ManifestDigest, True);
  try
    Check((LTransport.ReadObjectRange(LAnchor.RevisionID, 'manifest',
      aokManifest, 0, -1, LAnchor.ManifestSize, LAnchor.ManifestDigest,
      LBytes, LTotal, LError) = rsIncompatible) and
      (LTransport.LastRemoteStatus = arsProtocolError),
      'ataUnset transport error was not mapped to rsIncompatible');
  finally
    LTransport.Free;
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

procedure CheckCloudPeerV3(const APeerPath, ARuntime, ATokenFile: String);
var
  LAllowlist: String;
  LAllowLines: TStringList;
  LAnchorV2: TArgoRemoteTrustAnchor;
  LAnchorV2Path: String;
  LAnchorV3: TArgoRemoteTrustAnchor;
  LAnchorV3Path: String;
  LBeforeMetrics: TArgoRemoteMetrics;
  LBeforeStats: TArgoReadStats;
  LClient: TArgoRemoteClient;
  LCloud: TMuseCloud;
  LCloudIds: TCloudIds;
  LCorruptPeer: TProcess;
  LCorruptReader: TArgoStore;
  LCorruptResult: TArgoRemoteResult;
  LCorruptTransport: IArgoArtifactTransport;
  LError: String;
  LHasCloudKind: Boolean;
  LIndex: Integer;
  LIsland: TMuseIsland;
  LModelV2: TMuseModel;
  LModelV3: TMuseModel;
  LPackBytes: TBytes;
  LPackID: String;
  LPackPath: String;
  LPackSize: Int64;
  LPeer: TProcess;
  LPinRecords: TArgoPinInfos;
  LRefs: TArgoArtifactReferences;
  LRemoteV2: TArgoStore;
  LRemoteV3: TArgoStore;
  LRemoved: Integer;
  LRoot: String;
  LStats: TArgoReadStats;
  LTransportV2: IArgoArtifactTransport;
  LTransportV3: IArgoArtifactTransport;
  LTransportV3Obj: TArgoRemoteArtifactTransport;
begin
  LRoot := IncludeTrailingPathDelimiter(ARuntime) + 'cloud-peer-' +
    IntToStr(GetTickCount64);
  LAllowlist := LRoot + '-allowlist.txt';
  LAnchorV2Path := LRoot + '-v2.anchor';
  LAnchorV3Path := LRoot + '-v3.anchor';

  LModelV2 := Default(TMuseModel);
  SetLength(LModelV2.Islands, 2);
  LModelV2.Islands[0].Id := 1;
  SetLength(LModelV2.Islands[0].Spans, 1);
  LModelV2.Islands[0].Spans[0] := 'cr';
  LModelV2.Islands[1].Id := 2;
  SetLength(LModelV2.Islands[1].Spans, 1);
  LModelV2.Islands[1].Spans[0] := 'wings';

  LModelV3 := LModelV2;
  SetLength(LModelV3.Clouds, 2);
  LModelV3.Clouds[0].Id := 1;
  LModelV3.Clouds[0].Level := 1;
  LModelV3.Clouds[0].Kind := ckSequence;
  LModelV3.Clouds[0].Sequence := 'crane';
  LModelV3.Clouds[0].Position.Placed := True;
  LModelV3.Clouds[0].Position.X := 11;
  LModelV3.Clouds[0].Position.Y := -22;
  LModelV3.Clouds[0].Position.Z := 33;
  LModelV3.Clouds[0].Support := 8;
  LModelV3.Clouds[0].DescriptionGain := 120;
  SetLength(LModelV3.Clouds[0].Members, 1);
  LModelV3.Clouds[0].Members[0].Span := 'cr';
  LModelV3.Clouds[0].Members[0].IslandId := 1;
  LModelV3.Clouds[0].Members[0].Ordinal := 0;
  LModelV3.Clouds[0].Members[0].Support := 8;
  LModelV3.Clouds[0].Members[0].Trials := 10;
  LModelV3.Clouds[0].Members[0].Weight := 900000;
  SetLength(LModelV3.Clouds[0].Links, 1);
  LModelV3.Clouds[0].Links[0].ConditionCloud := 2;
  LModelV3.Clouds[0].Links[0].TargetCloud := 2;
  LModelV3.Clouds[0].Links[0].TargetIsland := 2;
  LModelV3.Clouds[0].Links[0].TargetSpan := 'wings';
  LModelV3.Clouds[0].Links[0].Scope := clsPrompt;
  LModelV3.Clouds[0].Links[0].Support := 7;
  LModelV3.Clouds[0].Links[0].Conflict := 1;
  LModelV3.Clouds[0].Links[0].Trials := 8;
  LModelV3.Clouds[0].Links[0].MinDistance := 1;
  LModelV3.Clouds[0].Links[0].MaxDistance := 12;
  LModelV3.Clouds[0].Links[0].Weight := 875000;
  LModelV3.Clouds[0].Links[0].Hard := True;

  LModelV3.Clouds[1].Id := 2;
  LModelV3.Clouds[1].Level := 1;
  LModelV3.Clouds[1].Kind := ckContext;
  LModelV3.Clouds[1].Sequence := '';
  LModelV3.Clouds[1].Support := 6;
  LModelV3.Clouds[1].DescriptionGain := 40;
  SetLength(LModelV3.Clouds[1].Members, 2);
  LModelV3.Clouds[1].Members[0].Span := 'cr';
  LModelV3.Clouds[1].Members[0].IslandId := 1;
  LModelV3.Clouds[1].Members[0].Ordinal := -1;
  LModelV3.Clouds[1].Members[0].Support := 6;
  LModelV3.Clouds[1].Members[0].Trials := 8;
  LModelV3.Clouds[1].Members[0].Weight := 750000;
  LModelV3.Clouds[1].Members[1].Span := 'wings';
  LModelV3.Clouds[1].Members[1].IslandId := 2;
  LModelV3.Clouds[1].Members[1].Ordinal := -1;
  LModelV3.Clouds[1].Members[1].Support := 6;
  LModelV3.Clouds[1].Members[1].Trials := 8;
  LModelV3.Clouds[1].Members[1].Weight := 750000;

  Check(TArgoWriter.WriteModel(LRoot, 'cloud-peer', 'rev-v2', LModelV2,
    LError), LError);
  Check(TArgoWriter.WriteModel(LRoot, 'cloud-peer', 'rev-v3', LModelV3,
    LError), LError);
  Check(ExportArgoPeerRevisions(LRoot, ['rev-v2', 'rev-v3'], 'rev-v2',
    LAllowlist, LAnchorV2Path, LAnchorV2, LError), LError);
  Check(ExportArgoPeerRevisions(LRoot, ['rev-v2', 'rev-v3'], 'rev-v3',
    LAllowlist, LAnchorV3Path, LAnchorV3, LError), LError);

  LHasCloudKind := False;
  LAllowLines := TStringList.Create;
  try
    LAllowLines.LoadFromFile(LAllowlist);
    for LIndex := 0 to LAllowLines.Count - 1 do
    begin
      if Pos('|cloud|', LAllowLines[LIndex]) > 0 then
      begin
        LHasCloudKind := True;
        Break;
      end;
    end;
  finally
    LAllowLines.Free;
  end;
  Check(LHasCloudKind, 'Exported v3 peer allowlist omitted cloud kind');

  LPeer := StartPeer(APeerPath, LRoot, LAllowlist, ATokenFile, TestPort(8), 0);
  try
    LTransportV2 := TArgoRemoteArtifactTransport.Create(
      Client(TestPort(8), CToken), LAnchorV2.RevisionID,
      LAnchorV2.ManifestSize, LAnchorV2.ManifestDigest, True);
    LTransportV3Obj := TArgoRemoteArtifactTransport.Create(
      Client(TestPort(8), CToken), LAnchorV3.RevisionID,
      LAnchorV3.ManifestSize, LAnchorV3.ManifestDigest, True);
    LTransportV3 := LTransportV3Obj;
    LRemoteV2 := TArgoStore.Create('rev-v2', LTransportV2, 8);
    LRemoteV3 := TArgoStore.Create('rev-v3', LTransportV3, 16);
    try
      Check((LRemoteV2.OpenStatus = rsReady) and (not LRemoteV2.HasClouds) and
        (LRemoteV2.CloudCount = 0) and
        (LRemoteV2.FindCloudsBySpan('cr', LCloudIds, LError) = rsMissing) and
        (LRemoteV2.ReadIsland(1, LIsland, LError) = rsReady) and
        (LRemoteV2.FullValidation(LError) = rsReady),
        'Remote v2 store failed alongside v3: ' + LError);

      Check((LRemoteV3.OpenStatus = rsReady) and
        (LRemoteV3.FormatVersion = ArgoCloudFormatVersion) and
        LRemoteV3.HasClouds and (LRemoteV3.CloudCount = 2),
        'Remote v3 store failed to open clouds: ' + LRemoteV3.LastError);
      LRemoteV3.ResetStats;
      Check((LRemoteV3.FindCloudsBySpan('cr', LCloudIds, LError) = rsReady) and
        (Length(LCloudIds) = 2) and (LCloudIds[0] = 1) and
        (LCloudIds[1] = 2), 'Remote FindCloudsBySpan failed: ' + LError);
      LStats := LRemoteV3.Stats;
      Check((LStats.PageReads = 0) and (LStats.ArtifactReads = 0) and
        (LStats.DecodedIslands = 0) and (LStats.CloudPageReads = 2),
        'Remote FindCloudsBySpan opened islands or missed cloud stats');
      Check((LRemoteV3.ReadCloud(1, LCloud, LError) = rsReady) and
        (LCloud.Sequence = 'crane') and LCloud.Position.Placed and
        (LCloud.Position.X = 11) and (LCloud.Links[0].ConditionCloud = 2) and
        LCloud.Links[0].Hard,
        'Remote ReadCloud did not preserve cloud payload: ' + LError);
      Check((LRemoteV3.Stats.ArtifactReads = 0) and
        (LRemoteV3.Stats.DecodedIslands = 0) and
        (LRemoteV3.Stats.CloudPackReads = 1) and
        (LRemoteV3.Stats.DecodedClouds = 1),
        'Remote ReadCloud opened islands or miscounted packs');
      Check((LRemoteV3.ListCloudIds(LCloudIds, LError) = rsReady) and
        (Length(LCloudIds) = 2), 'Remote ListCloudIds failed: ' + LError);

      { Warm repeat must incur zero network attempts and zero network bytes. }
      LBeforeMetrics := LTransportV3Obj.Metrics;
      LBeforeStats := LRemoteV3.Stats;
      Check((LRemoteV3.FindCloudsBySpan('cr', LCloudIds, LError) = rsReady) and
        (LRemoteV3.ReadCloud(1, LCloud, LError) = rsReady), LError);
      Check((LTransportV3Obj.Metrics.Attempts = LBeforeMetrics.Attempts) and
        (LTransportV3Obj.Metrics.NetworkBytes = LBeforeMetrics.NetworkBytes) and
        (LRemoteV3.Stats.CloudCacheHits > LBeforeStats.CloudCacheHits),
        'Warm remote cloud read hit the network');
      Check(LRemoteV3.FullValidation(LError) = rsReady,
        'Remote v3 FullValidation failed: ' + LError);

      { Reload dropping pinned rev-v2 must fail with 409 (arsWrongRevision). }
      Check(ExportArgoPeerRevisions(LRoot, ['rev-v3'], 'rev-v3', LAllowlist,
        LAnchorV3Path, LAnchorV3, LError), LError);
      LClient := Client(TestPort(8), CToken);
      try
        Check(LClient.ReloadPeer(LError) = arsWrongRevision,
          'Reload dropped actively pinned v2 revision');
      finally
        LClient.Free;
      end;

      { Release v2 reader -> reload, remove v2, collect while v3 stays pinned. }
      LRemoteV2.Free;
      LRemoteV2 := nil;
      LTransportV2 := nil;
      LClient := Client(TestPort(8), CToken);
      try
        Check(LClient.ReloadPeer(LError) = arsAvailable,
          'Reload failed after v2 release: ' + LError);
      finally
        LClient.Free;
      end;
      Check(TArgoWriter.RemoveRevision(LRoot, 'rev-v2', LError), LError);
      Check(TArgoWriter.CollectUnreferencedArtifacts(LRoot, ['rev-v3'],
        LRemoved, LError), LError);
      LRemoteV3.ClearCache;
      Check((LRemoteV3.ReadCloud(2, LCloud, LError) = rsReady) and
        (LCloud.Kind = ckContext),
        'Pinned v3 remote cloud failed after v2 retirement: ' + LError);
    finally
      LRemoteV2.Free;
      LRemoteV3.Free;
      LTransportV2 := nil;
      LTransportV3 := nil;
    end;
    Check(TArgoWriter.ListPinRecords(LRoot, LPinRecords, LError) and
      (Length(LPinRecords) = 0), 'Cloud peer test leaked a pin record');

    { Corrupted cloud payload in transit must fail as arsDamaged with 0 bytes. }
    Check(TArgoWriter.ListRevisionObjects(LRoot, 'rev-v3', LRefs, LError) =
      rsReady, LError);
    LPackPath := '';
    LPackID := '';
    LPackSize := 0;
    for LIndex := 0 to High(LRefs) do
    begin
      if LRefs[LIndex].Kind = aokCloudPack then
      begin
        LPackID := LRefs[LIndex].ObjectID;
        LPackSize := LRefs[LIndex].Size;
        LPackPath := IncludeTrailingPathDelimiter(LRoot) + 'objects' +
          DirectorySeparator + LPackID + '.argo';
        Break;
      end;
    end;
    Check(LPackPath <> '', 'Could not locate v3 cloud pack for corruption');
    LCorruptPeer := StartPeer(APeerPath, LRoot, LAllowlist, ATokenFile,
      TestPort(9), 0, 'corrupt-body');
    try
      LClient := Client(TestPort(9), CToken);
      try
        LCorruptResult := LClient.FetchObject('rev-v3', LPackID, 'cloud',
          LPackSize, LPackID);
        Check((LCorruptResult.Status = arsDamaged) and
          (Length(LCorruptResult.Bytes) = 0),
          'In-transit corrupted cloud pack was not rejected as arsDamaged');
      finally
        LClient.Free;
      end;
    finally
      LCorruptPeer.Terminate(0);
      LCorruptPeer.WaitOnExit;
      LCorruptPeer.Free;
    end;

    { On-disk corrupted cloud pack on peer must fail closed and never cache. }
    LPackBytes := LoadBytes(LPackPath);
    LPackBytes[Length(LPackBytes) - 1] :=
      LPackBytes[Length(LPackBytes) - 1] xor $FF;
    SaveBytes(LPackPath, LPackBytes);

    LCorruptTransport := TArgoRemoteArtifactTransport.Create(
      Client(TestPort(8), CToken), LAnchorV3.RevisionID,
      LAnchorV3.ManifestSize, LAnchorV3.ManifestDigest, True);
    LCorruptReader := TArgoStore.Create('rev-v3', LCorruptTransport, 8);
    try
      Check(LCorruptReader.OpenStatus = rsReady, LCorruptReader.LastError);
      Check(LCorruptReader.ReadCloud(1, LCloud, LError) = rsUnavailable,
        'Tampered on-disk peer cloud pack was not refused by peer');
      LBeforeStats := LCorruptReader.Stats;
      Check((LBeforeStats.CloudPackReads = 0) and
        (LBeforeStats.DecodedClouds = 0),
        'Refused remote cloud pack counted as decoded or admitted');
      Check((LCorruptReader.ReadCloud(1, LCloud, LError) = rsUnavailable) and
        (LCorruptReader.Stats.CloudPackReads = 0) and
        (LCorruptReader.Stats.DecodedClouds = 0),
        'Refused remote cloud pack was cached across calls');
    finally
      LCorruptReader.Free;
      LCorruptTransport := nil;
    end;
  finally
    LPeer.Terminate(0);
    LPeer.WaitOnExit;
    LPeer.Free;
  end;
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
  CheckIdempotentPinReplayAndRestart(LPeerPath, LRuntime, LTokenFile);
  CheckReloadNonBlockingAndTransportErrors(LPeerPath, LRuntime, LTokenFile);
  CheckStorageLeaseAndCorruptPins(LRuntime);
  CheckCloudPeerV3(LPeerPath, LRuntime, LTokenFile);
  WriteLn('remote-bytes=', Length(LBytes), ' sha256=', LDigest);
  WriteLn('remote-parity=output+decision-graph');
  WriteLn('PASS Muse remote Argo');
end.
