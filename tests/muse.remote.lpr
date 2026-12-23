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
  Classes,
  SysUtils,
  Process,
  argo.remote,
  argo.remote.store,
  argo.store,
  muse.generation,
  muse.model;

const
  CToken = 'muse-m12-loopback-secret';
  CRevision = 'revision-v3';
  CObject = 'island-bridge';
  CKind = 'island';
  CPort = 48121;
  CSlowPort = 48122;

type
  TCancel = class(TInterfacedObject, IArgoCancellation)
  public
    function IsCancelled: Boolean;
  end;


function TCancel.IsCancelled: Boolean;
begin
  Result := True;
end;

procedure Check(const ACondition: Boolean; const AMessage: String);
begin
  if not ACondition then
  begin
    raise Exception.Create(AMessage);
  end;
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
  LBytes: TBytes;
  LLines: TStringList;
  LManifestPath: String;
  LObjectID: String;
  LSearch: TSearchRec;
begin
  LLines := TStringList.Create;
  try
    LLines.Add('# revision|object|kind|relative-path|size|sha256');
    LManifestPath := IncludeTrailingPathDelimiter(ARoot) + 'revisions' +
      DirectorySeparator + ARevisionID + DirectorySeparator + 'manifest.argo';
    LBytes := LoadBytes(LManifestPath);
    AManifestSize := Length(LBytes);
    AManifestDigest := ArgoSha256(LBytes);
    LLines.Add(ARevisionID + '|manifest|manifest|revisions/' + ARevisionID +
      '/manifest.argo|' + IntToStr(Length(LBytes)) + '|' + AManifestDigest);
    if FindFirst(IncludeTrailingPathDelimiter(ARoot) + 'objects' +
        DirectorySeparator + '*.argo', faAnyFile, LSearch) = 0 then
    begin
      repeat
        if (LSearch.Attr and faDirectory) = 0 then
        begin
          LBytes := LoadBytes(IncludeTrailingPathDelimiter(ARoot) + 'objects' +
            DirectorySeparator + LSearch.Name);
          LObjectID := ChangeFileExt(LSearch.Name, '');
          LLines.Add(ARevisionID + '|' + LObjectID + '|' + ArtifactKind(LBytes) +
            '|objects/' + LSearch.Name + '|' + IntToStr(Length(LBytes)) + '|' +
            ArgoSha256(LBytes));
        end;
      until FindNext(LSearch) <> 0;
      FindClose(LSearch);
    end;
    LLines.SaveToFile(AAllowlist);
  finally
    LLines.Free;
  end;
end;

function StartPeer(const APeerPath, ARoot, AAllowlist, ATokenFile: String;
  const APort, ADelay: Integer): TProcess;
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
  Result.Options := [poNoConsole];
  Result.Execute;
  Sleep(300);
  Check(Result.Running, 'Argo peer failed to start');
end;

function Client(const APort: Integer; const AToken: String): TArgoRemoteClient;
begin
  Result := TArgoRemoteClient.Create('http://127.0.0.1:' + IntToStr(APort), AToken);
  Result.TransportAssurance := ataTestLoopback;
  Result.ConnectTimeout := 300;
  Result.IOTimeout := 1000;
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
begin
  LPeer := StartPeer(APeerPath, ARoot, AAllowlist, ATokenFile, CPort, 0);
  try
    LClient := Client(CPort, CToken);
    try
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
      Check(LResult.Status = arsWrongRevision, 'Wrong revision was not rejected');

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

    LClient := Client(CPort, 'wrong-token');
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

  LPeer := StartPeer(APeerPath, ARoot, AAllowlist, ATokenFile, CSlowPort, 500);
  try
    LClient := Client(CSlowPort, CToken);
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

procedure CheckReplyParity(const ALocal, ARemote: TReplyGraph);
var
  LIndex: Integer;
begin
  Check(ALocal.Output = ARemote.Output, 'Remote generation output changed');
  Check(ALocal.Reason = ARemote.Reason, 'Remote generation reason changed');
  Check(ALocal.HasCandidate = ARemote.HasCandidate,
    'Remote generation candidate state changed');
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
  end;
end;

procedure CheckStoreIntegration(const APeerPath, ARuntime, ATokenFile: String);
const
  CStoreRevision = 'remote-store-v3';
var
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
  LRoot := IncludeTrailingPathDelimiter(ARuntime) + 'store';
  LAllowlist := IncludeTrailingPathDelimiter(ARuntime) + 'store-allowlist.txt';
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
    LLocalReply := Generate(LLocal, 'A', [], LOptions);
    Check(LLocalReply.Output = 'B', 'Local integration reply did not reach target island');

    LPeer := StartPeer(APeerPath, LRoot, LAllowlist, ATokenFile, CPort, 0);
    try
      LClient := Client(CPort, CToken);
      LClient.TransportAssurance := ataTestLoopback;
      LTransportObject := TArgoRemoteArtifactTransport.Create(LClient,
        CStoreRevision, LManifestSize, LManifestDigest, True);
      LTransport := LTransportObject;
      LRemote := TArgoStore.Create(CStoreRevision, LTransport, 8);
      try
        Check(LRemote.OpenStatus = rsReady,
          'Remote integration store did not open ' + LRemote.LastError);
        LMetricsBefore := LTransportObject.Metrics;
        LRemoteReply := Generate(LRemote, 'A', [], LOptions);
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
        LWarmReply := Generate(LRemote, 'A', [], LOptions);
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
  CheckStoreIntegration(LPeerPath, LRuntime, LTokenFile);
  WriteLn('remote-bytes=', Length(LBytes), ' sha256=', LDigest);
  WriteLn('remote-parity=output+decision-graph');
  WriteLn('PASS Muse remote Argo');
end.
