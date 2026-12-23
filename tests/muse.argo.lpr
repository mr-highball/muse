(*
Copyright (c) 2026 mr-highball
SPDX-License-Identifier: LicenseRef-Muse-NC-1.0
Muse - noncommercial research and use with attribution.
Commercial use requires written permission. See LICENSE and NOTICE.md.
*)
program MuseArgoChecks;

{$mode delphi}
{$H+}

uses
  {$IFDEF UNIX}
  cthreads,
  {$ENDIF}
  Classes,
  SysUtils,
  argo.hash,
  argo.identifiers,
  argo.store,
  muse.lifecycle.lock,
  muse.model;

type
  TIdRootCorruption = (ircVersion, ircCount, ircWrongMagic, ircRange);

  TOpenReaderThread = class(TThread)
  private
    FRevision: String;
    FRoot: String;
    FStatus: TReadStatus;
  protected
    procedure Execute; override;
  public
    constructor Create(const ARoot, ARevision: String);
    property Status: TReadStatus read FStatus;
  end;

constructor TOpenReaderThread.Create(const ARoot, ARevision: String);
begin
  inherited Create(True);
  FreeOnTerminate := False;
  FRoot := ARoot;
  FRevision := ARevision;
  FStatus := rsUnavailable;
end;

procedure Check(const ACondition: Boolean; const AMessage: String); forward;
function MakeIslands(const ACount: Integer): TMuseIslands; forward;

procedure CheckConcurrency(const AScratchRoot: String);
var
  LError: String;
  LGuard: IArgoPinGuard;
  LIslands: TMuseIslands;
  LLease: TLifecycleLease;
  LPinned: TArgoRevisionIDs;
  LReader: TArgoStore;
  LRoot: String;
  LThread: TOpenReaderThread;
begin
  LRoot := IncludeTrailingPathDelimiter(AScratchRoot) + 'concurrency';
  LIslands := MakeIslands(2);
  Check(TArgoWriter.WriteModel(LRoot, 'concurrency-model', 'revision',
    LIslands, LError), LError);
  Check(AcquireLifecycleLease(IncludeTrailingPathDelimiter(LRoot) +
    'storage.lease', lmExclusive, 1000, LLease, LError), LError);
  LThread := TOpenReaderThread.Create(LRoot, 'revision');
  try
    LThread.Start;
    Sleep(100);
    LLease.Free;
    LLease := nil;
    LThread.WaitFor;
    Check(LThread.Status = rsReady,
      'Reader open failed while waiting for exclusive collection lease');
  finally
    LLease.Free;
    LThread.Free;
  end;
  Check(TArgoWriter.ListPinnedRevisions(LRoot, LPinned, LError), LError);
  Check(Length(LPinned) = 0,
    'Reader destruction leaked a revision pin');
  LReader := TArgoStore.Create(LRoot, 'revision', 1);
  try
    Check(LReader.OpenStatus = rsReady, LReader.LastError);
    Check(TArgoWriter.AcquirePinnedRevisionGuard(LRoot, LPinned,
      LGuard, LError), LError);
    Check((Length(LPinned) = 1) and (LPinned[0] = 'revision'),
      'Exclusive pin guard omitted the active revision');
    LGuard := nil;
    Check(AcquireLifecycleLease(IncludeTrailingPathDelimiter(LRoot) +
      'storage.lease', lmExclusive, 1000, LLease, LError), LError);
    LReader.Free;
    LReader := nil;
    LLease.Free;
    LLease := nil;
  finally
    LReader.Free;
    LLease.Free;
  end;
  Check(TArgoWriter.ListPinnedRevisions(LRoot, LPinned, LError), LError);
  Check(Length(LPinned) = 0,
    'Reader destruction leaked a pin during exclusive collection');
end;

procedure CheckLongPaths(const AScratchRoot: String);
var
  LError: String;
  LID: Cardinal;
  LIslands: TMuseIslands;
  LModelID: String;
  LReader: TArgoStore;
  LRevisionID: String;
  LRoot: String;
begin
  LModelID := StringOfChar('m', MaximumArgoIdentifierLength);
  LRevisionID := StringOfChar('r', MaximumArgoIdentifierLength);
  LRoot := IncludeTrailingPathDelimiter(AScratchRoot) + 'long' +
    DirectorySeparator + LModelID;
  LIslands := MakeIslands(2);
  Check(TArgoWriter.WriteModel(LRoot, LModelID, LRevisionID,
    LIslands, LError), LError);
  LReader := TArgoStore.Create(LRoot, LRevisionID, 2);
  try
    Check(LReader.OpenStatus = rsReady, LReader.LastError);
    Check(LReader.FindSpan('span-002', LID) = rsReady,
      'Maximum-length Windows path model was not readable');
    Check(LID = 2, 'Maximum-length path returned the wrong island');
  finally
    LReader.Free;
  end;
end;

procedure TOpenReaderThread.Execute;
var
  LReader: TArgoStore;
begin
  LReader := TArgoStore.Create(FRoot, FRevision, 1);
  try
    FStatus := LReader.OpenStatus;
  finally
    LReader.Free;
  end;
end;

procedure Check(const ACondition: Boolean; const AMessage: String);
begin
  if not ACondition then
  begin
    raise Exception.Create(AMessage);
  end;
end;

function BytesOf(const AValue: RawByteString): TBytes;
begin
  Result := nil;
  SetLength(Result, Length(AValue));
  if Length(AValue) > 0 then
  begin
    Move(AValue[1], Result[0], Length(AValue));
  end;
end;

function MakeIslands(const ACount: Integer): TMuseIslands;
var
  LIndex: Integer;
begin
  Result := nil;
  SetLength(Result, ACount);
  for LIndex := 0 to ACount - 1 do
  begin
    Result[LIndex].Id := LIndex + 1;
    SetLength(Result[LIndex].Spans, 1);
    Result[LIndex].Spans[0] := RawByteString(Format('span-%0.3d', [LIndex + 1]));
    SetLength(Result[LIndex].Links, 1);
    Result[LIndex].Links[0].Target := ((LIndex + 1) mod ACount) + 1;
    Result[LIndex].Links[0].Cue := RawByteString('cue-' + IntToStr(LIndex));
    Result[LIndex].Links[0].Given := #0#$FF;
    Result[LIndex].Links[0].Value := RawByteString('value-' + IntToStr(LIndex));
    Result[LIndex].Links[0].Support := LIndex + 2;
    Result[LIndex].Links[0].Conflict := LIndex mod 3;
    Result[LIndex].Links[0].Stops := LIndex mod 2;
    Result[LIndex].Links[0].MaxDistance := LIndex + 4;
  end;
  Result[0].Spans[0] := #0#$FF'A';
  Result[0].Position.X := -123;
  Result[0].Position.Y := 456;
  Result[0].Position.Z := -789;
  Result[0].Position.Placed := True;
  Result[0].Links[0].ExactDistance := True;
end;

procedure CorruptManifestVersion(const ARoot, ARevision: String);
var
  LBytes: array[0..3] of Byte;
  LFile: TFileStream;
begin
  LFile := TFileStream.Create(IncludeTrailingPathDelimiter(ARoot) +
    'revisions' + DirectorySeparator + ARevision + DirectorySeparator +
    'manifest.argo', fmOpenReadWrite or fmShareDenyWrite);
  try
    LFile.Position := 8;
    LBytes[0] := ArgoFormatVersion + 1;
    LBytes[1] := 0;
    LBytes[2] := 0;
    LBytes[3] := 0;
    LFile.WriteBuffer(LBytes[0], SizeOf(LBytes));
  finally
    LFile.Free;
  end;
end;

procedure CorruptIdRoot(const ARoot, ARevision: String;
  const ACorruption: TIdRootCorruption);
var
  LBytes: TBytes;
  LError: String;
  LFile: TFileStream;
  LIndex: Integer;
  LNewDigest: String;
  LOldDigest: String;
  LReferences: TArgoArtifactReferences;
  LRootPath: String;
begin
  Check(TArgoWriter.ListRevisionObjects(ARoot, ARevision,
    LReferences, LError) = rsReady, LError);
  Check((Length(LReferences) > 1) and
    (LReferences[1].Kind = aokIndexPage),
    'ID root reference was not exported');
  LOldDigest := LReferences[1].ObjectID;
  LRootPath := IncludeTrailingPathDelimiter(ARoot) + 'objects' +
    DirectorySeparator + LOldDigest + '.argo';
  LFile := TFileStream.Create(LRootPath, fmOpenRead or fmShareDenyWrite);
  try
    SetLength(LBytes, LFile.Size);
    LFile.ReadBuffer(LBytes[0], LFile.Size);
  finally
    LFile.Free;
  end;
  case ACorruption of
    ircVersion:
      begin
        LBytes[8] := ArgoFormatVersion + 1;
      end;
    ircCount:
      begin
        { Valid digest, implausible count. Reject before allocating pages. }
        FillChar(LBytes[12], SizeOf(Cardinal), $FF);
      end;
    ircWrongMagic:
      begin
        LBytes[0] := Ord('X');
      end;
    ircRange:
      begin
        { Keep the root internally ordered but disagree with its first leaf. }
        LBytes[16] := 2;
        LBytes[17] := 0;
        LBytes[18] := 0;
        LBytes[19] := 0;
      end;
  end;
  LNewDigest := ArgoSha256(LBytes);
  LRootPath := IncludeTrailingPathDelimiter(ARoot) + 'objects' +
    DirectorySeparator + LNewDigest + '.argo';
  LFile := TFileStream.Create(LRootPath, fmCreate);
  try
    LFile.WriteBuffer(LBytes[0], Length(LBytes));
  finally
    LFile.Free;
  end;
  LRootPath := IncludeTrailingPathDelimiter(ARoot) + 'revisions' +
    DirectorySeparator + ARevision + DirectorySeparator + 'manifest.argo';
  LFile := TFileStream.Create(LRootPath, fmOpenReadWrite or fmShareDenyWrite);
  try
    SetLength(LBytes, LFile.Size);
    LFile.ReadBuffer(LBytes[0], LFile.Size);
    for LIndex := 0 to Length(LBytes) - Length(LOldDigest) do
    begin
      if CompareByte(LBytes[LIndex], LOldDigest[1], Length(LOldDigest)) = 0 then
      begin
        Move(LNewDigest[1], LBytes[LIndex], Length(LNewDigest));
        LFile.Position := 0;
        LFile.WriteBuffer(LBytes[0], Length(LBytes));
        Exit;
      end;
    end;
  finally
    LFile.Free;
  end;
  raise Exception.Create('ID root digest was not found in manifest');
end;

procedure TruncateOneObject(const ARoot: String);
var
  LFile: TFileStream;
  LPath: String;
  LSearch: TSearchRec;
begin
  LPath := IncludeTrailingPathDelimiter(ARoot) + 'objects' + DirectorySeparator;
  Check(FindFirst(LPath + '*.argo', faAnyFile, LSearch) = 0,
    'No Argo object was available to damage');
  try
    LFile := TFileStream.Create(LPath + LSearch.Name,
      fmOpenReadWrite or fmShareDenyWrite);
    try
      Check(LFile.Size > 1, 'Argo object is unexpectedly short');
      LFile.Size := LFile.Size - 1;
    finally
      LFile.Free;
    end;
  finally
    FindClose(LSearch);
  end;
end;

procedure BitFlipObject(const ARoot, AObjectID: String);
var
  LByte: Byte;
  LFile: TFileStream;
begin
  LFile := TFileStream.Create(IncludeTrailingPathDelimiter(ARoot) +
    'objects' + DirectorySeparator + AObjectID + '.argo',
    fmOpenReadWrite or fmShareDenyWrite);
  try
    Check(LFile.Size > 0, 'Argo object is unexpectedly empty');
    LFile.Position := LFile.Size div 2;
    LFile.ReadBuffer(LByte, 1);
    LByte := LByte xor $80;
    LFile.Position := LFile.Size div 2;
    LFile.WriteBuffer(LByte, 1);
  finally
    LFile.Free;
  end;
end;

function ContainsArtifact(const AReferences: TArgoArtifactReferences;
  const AObjectID: String): Boolean;
var
  LReference: TArgoArtifactReference;
begin
  for LReference in AReferences do
  begin
    if LReference.ObjectID = AObjectID then
    begin
      Exit(True);
    end;
  end;
  Result := False;
end;

procedure CheckStore(const AScratchRoot: String);
var
  LBadRoot: String;
  LReferences: TArgoArtifactReferences;
  LLaterReferences: TArgoArtifactReferences;
  LPriorReferences: TArgoArtifactReferences;
  LReference: TArgoArtifactReference;
  LRevisions: TArgoRevisionIDs;
  LDamageRoot: String;
  LError: String;
  LFlipped: Boolean;
  LID: Cardinal;
  LIsland: TMuseIsland;
  LIslands: TMuseIslands;
  LReader: TArgoStore;
  LPinnedReader: TArgoStore;
  LRemoved: Integer;
  LRoot: String;
  LStats: TArgoReadStats;
begin
  LRoot := IncludeTrailingPathDelimiter(AScratchRoot) + 'store';
  LBadRoot := IncludeTrailingPathDelimiter(AScratchRoot) + 'version';
  LDamageRoot := IncludeTrailingPathDelimiter(AScratchRoot) + 'damage';
  LIslands := MakeIslands(70);
  LIslands[1].Links[0].Conflict := -1;
  Check(not TArgoWriter.WriteModel(LRoot, 'fixture-model', 'invalid',
    LIslands, LError), 'Negative conflict was written');
  LIslands := MakeIslands(70);
  LIslands[1].Links[0].Stops := LIslands[1].Links[0].Support + 1;
  Check(not TArgoWriter.WriteModel(LRoot, 'fixture-model', 'invalid',
    LIslands, LError), 'Impossible stop count was written');
  LIslands := MakeIslands(70);
  LIslands[0].Position.X := 1000001;
  Check(not TArgoWriter.WriteModel(LRoot, 'fixture-model', 'invalid',
    LIslands, LError), 'Out-of-range island position was written');
  LIslands := MakeIslands(70);
  Check(not TArgoWriter.WriteModel(LRoot, 'fixture-model', '..',
    LIslands, LError), 'Parent revision ID was accepted');
  Check(not TArgoWriter.WriteModel(LRoot, 'fixture-model', 'bad.',
    LIslands, LError), 'Trailing-period revision ID was accepted');
  Check(TArgoWriter.WriteModel(LRoot, 'fixture-model', 'v1', LIslands, LError), LError);
  LIslands[0].Links[0].Value := 'revision-two-unique';
  Check(TArgoWriter.WriteModel(LRoot, 'fixture-model', 'v2', LIslands, LError), LError);
  Check(TArgoWriter.RevisionExists(LRoot, 'v1'), 'Revision was not published');

  LReader := TArgoStore.Create(LRoot, 'v1', 3);
  try
    Check(LReader.OpenStatus = rsReady, LReader.LastError);
    Check(LReader.ModelId = 'fixture-model', 'Wrong model ID');
    Check(LReader.Revision = 'v1', 'Wrong revision ID');
    Check(LReader.IslandCount = 70, 'Wrong island summary');
    Check(LReader.FindSpan(RawByteString('span-065'), LID) = rsReady,
      'Span was not indexed');
    Check(LID = 65, 'Span points to the wrong island');
    Check(LReader.FindSpan(#0#$FF'A', LID) = rsReady,
      'Binary span was not indexed');
    Check(LID = 1, 'Binary span points to the wrong island');
    LStats := LReader.Stats;
    Check((LReader.FindSpan(#0#$FF'A', LID) = rsReady) and
      (LReader.Stats.DecodedPages = LStats.DecodedPages) and
      (LReader.Stats.BytesRead = LStats.BytesRead), 'Warm page was parsed again');
    LID := 65;
    Check(LReader.ReadIsland(LID, LIsland) = rsReady, LReader.LastError);
    Check(LIsland.Links[0].Target = 66, 'Linked neighbor was not preserved');
    Check(LIsland.Links[0].MaxDistance = 68,
      'Link distance bound was not preserved');
    Check(not LIsland.Position.Placed,
      'Unset island position was unexpectedly materialized');
    LStats := LReader.Stats;
    Check((LStats.PageReads > 0) and (LStats.ArtifactReads > 0),
      'Cold read costs were not recorded');
    Check(LReader.ReadIsland(LID, LIsland) = rsReady, LReader.LastError);
    Check(LReader.Stats.CacheHits > LStats.CacheHits, 'Warm read missed the cache');
    Check(LReader.Stats.BytesRead = LStats.BytesRead,
      'Warm island read performed transport I/O');
    Check(LReader.Stats.DecodedIslands = LStats.DecodedIslands,
      'Warm island read decoded the artifact again');
    Check((LReader.ReadIsland(66, LIsland) = rsReady) and
      (LReader.ReadIsland(65, LIsland) = rsReady) and
      (LReader.Stats.DecodedIslands = LStats.DecodedIslands + 1),
      'Alternating cached islands decoded twice');
    Check(LReader.FullValidation(LError) = rsReady, LError);
    LReader.ClearCache;
    Check(LReader.ReadIsland(1, LIsland) = rsReady, LReader.LastError);
    Check(LIsland.Links[0].ExactDistance and (LIsland.Links[0].MaxDistance = 4),
      'Fixed lag did not round-trip');
    Check(LIsland.Position.Placed and (LIsland.Position.X = -123) and
      (LIsland.Position.Y = 456) and (LIsland.Position.Z = -789),
      'Island position did not round-trip');
    Check(LReader.ReadIsland(65, LIsland) = rsReady, LReader.LastError);
    Check(LReader.Stats.Evictions > 0, 'Bounded cache did not evict');
  finally
    LReader.Free;
  end;

  Check(TArgoWriter.ListRevisionObjects(LRoot, 'v1', LReferences,
    LError) = rsReady, LError);
  Check((Length(LReferences) > 4) and
    (LReferences[0].Kind = aokManifest) and
    (Length(LReferences[0].Digest) = 64),
    'Revision artifact export omitted its manifest trust anchor');
  Check(TArgoWriter.ListRevisions(LRoot, LRevisions, LError), LError);
  Check(Length(LRevisions) = 2, 'Revision enumeration was incomplete');

  LPinnedReader := TArgoStore.Create(LRoot, 'v2', 1);
  try
    Check(LPinnedReader.OpenStatus = rsReady, LPinnedReader.LastError);
    Check(TArgoWriter.ListPinnedRevisions(LRoot, LRevisions, LError), LError);
    Check((Length(LRevisions) = 1) and (LRevisions[0] = 'v2'),
      'Pinned revision snapshot omitted the active reader');
    Check(not TArgoWriter.RemoveRevision(LRoot, 'v2', LError),
      'Pinned revision manifest was removed');
    Check(TArgoWriter.CollectUnreferencedArtifacts(LRoot, ['v1'],
      LRemoved, LError), LError);
    Check(LPinnedReader.ReadIsland(1, LIsland) = rsReady,
      'Collection removed an active reader artifact');
  finally
    LPinnedReader.Free;
  end;
  Check(TArgoWriter.RemoveRevision(LRoot, 'v2', LError), LError);
  Check(TArgoWriter.CollectUnreferencedArtifacts(LRoot, ['v1'], LRemoved, LError), LError);
  Check(LRemoved > 0, 'Collection did not remove the unique later artifact');
  LReader := TArgoStore.Create(LRoot, 'v1', 0);
  try
    Check((LReader.ReadIsland(1, LIsland) = rsReady) and
      (LReader.ReadIsland(1, LIsland) = rsReady) and
      (LReader.Stats.DecodedIslands = 2) and (LReader.Stats.CacheHits = 0),
      'Cache capacity zero retained an island');
    Check(LReader.FullValidation(LError) = rsReady, LError);
  finally
    LReader.Free;
  end;

  LDamageRoot := IncludeTrailingPathDelimiter(LDamageRoot) + 'truncate';
  Check(TArgoWriter.WriteModel(LDamageRoot, 'fixture-model', 'damaged',
    LIslands, LError), LError);
  TruncateOneObject(LDamageRoot);
  LReader := TArgoStore.Create(LDamageRoot, 'damaged', 0);
  try
    Check(LReader.FullValidation(LError) = rsDamaged,
      'A truncated referenced object was accepted');
  finally
    LReader.Free;
  end;

  LDamageRoot := IncludeTrailingPathDelimiter(AScratchRoot) +
    'damage' + DirectorySeparator + 'bitflip';
  LIslands := MakeIslands(70);
  Check(TArgoWriter.WriteModel(LDamageRoot, 'fixture-model', 'prior',
    LIslands, LError), LError);
  LIslands[0].Links[0].Value := 'later-only-value';
  Check(TArgoWriter.WriteModel(LDamageRoot, 'fixture-model', 'later',
    LIslands, LError), LError);
  Check(TArgoWriter.ListRevisionObjects(LDamageRoot, 'prior',
    LPriorReferences, LError) = rsReady, LError);
  Check(TArgoWriter.ListRevisionObjects(LDamageRoot, 'later',
    LLaterReferences, LError) = rsReady, LError);
  LFlipped := False;
  for LReference in LLaterReferences do
  begin
    if (LReference.Kind = aokIsland) and
        (not ContainsArtifact(LPriorReferences, LReference.ObjectID)) then
    begin
      BitFlipObject(LDamageRoot, LReference.ObjectID);
      LFlipped := True;
      Break;
    end;
  end;
  Check(LFlipped,
    'No unique later island artifact was available to damage');
  LReader := TArgoStore.Create(LDamageRoot, 'later', 3);
  try
    Check(LReader.FullValidation(LError) = rsDamaged,
      'A same-size bit-flipped object was accepted');
    Check(LReader.FullValidation(LError) = rsDamaged,
      'Damaged content was admitted by a nonzero cache');
  finally
    LReader.Free;
  end;
  LReader := TArgoStore.Create(LDamageRoot, 'prior', 3);
  try
    Check(LReader.FullValidation(LError) = rsReady,
      'Damaged later revision harmed its prior revision');
  finally
    LReader.Free;
  end;

  Check(TArgoWriter.WriteModel(LBadRoot, 'fixture-model', 'bad', LIslands, LError), LError);
  CorruptManifestVersion(LBadRoot, 'bad');
  LReader := TArgoStore.Create(LBadRoot, 'bad', 0);
  try
    Check(LReader.OpenStatus = rsIncompatible,
      'Unsupported manifest version was accepted');
  finally
    LReader.Free;
  end;
  LBadRoot := IncludeTrailingPathDelimiter(AScratchRoot) +
    'version' + DirectorySeparator + 'object';
  Check(TArgoWriter.WriteModel(LBadRoot, 'fixture-model', 'bad-object',
    LIslands, LError), LError);
  CorruptIdRoot(LBadRoot, 'bad-object', ircVersion);
  LReader := TArgoStore.Create(LBadRoot, 'bad-object', 3);
  try
    Check(LReader.ReadIsland(1, LIsland) = rsIncompatible,
      'Unsupported non-manifest object version was accepted');
    LStats := LReader.Stats;
    Check(LReader.ReadIsland(1, LIsland) = rsIncompatible,
      'Unsupported object was admitted by a nonzero cache');
    Check(LReader.Stats.CacheHits = LStats.CacheHits,
      'Unsupported object was reused from cache');
  finally
    LReader.Free;
  end;
  Check(TArgoWriter.WriteModel(LBadRoot, 'fixture-model', 'bad-count',
    LIslands, LError), LError);
  CorruptIdRoot(LBadRoot, 'bad-count', ircCount);
  LReader := TArgoStore.Create(LBadRoot, 'bad-count', 3);
  try
    Check((LReader.ReadIsland(1, LIsland) = rsDamaged) and
      (LReader.ReadIsland(1, LIsland) = rsDamaged) and (LReader.Stats.CacheHits = 0),
      'Invalid count was accepted or cached');
  finally
    LReader.Free;
  end;
  Check(TArgoWriter.WriteModel(LBadRoot, 'fixture-model', 'wrong-magic',
    LIslands, LError), LError);
  CorruptIdRoot(LBadRoot, 'wrong-magic', ircWrongMagic);
  LReader := TArgoStore.Create(LBadRoot, 'wrong-magic', 3);
  try
    Check((LReader.ReadIsland(1, LIsland) = rsDamaged) and
      (LReader.ReadIsland(1, LIsland) = rsDamaged) and
      (LReader.Stats.CacheHits = 0),
      'Wrong-magic page was accepted or cached');
  finally
    LReader.Free;
  end;
  Check(TArgoWriter.WriteModel(LBadRoot, 'fixture-model', 'bad-range',
    LIslands, LError), LError);
  CorruptIdRoot(LBadRoot, 'bad-range', ircRange);
  LReader := TArgoStore.Create(LBadRoot, 'bad-range', 3);
  try
    Check(LReader.FullValidation(LError) = rsDamaged,
      'ID root range disagreement was accepted');
  finally
    LReader.Free;
  end;
end;

procedure CheckIdentifiers;
begin
  Check(IsArgoIdentifier('model_1-alpha'), 'Canonical identifier was rejected');
  Check(not IsArgoIdentifier('Model'), 'Uppercase identifier was accepted');
  Check(not IsArgoIdentifier('a.b'), 'Dotted identifier was accepted');
  Check(not IsArgoIdentifier('con'), 'Windows device identifier was accepted');
  Check(not IsArgoIdentifier(StringOfChar('a', 129)),
    'Oversize identifier was accepted');
end;

procedure CheckHash;
begin
  Check(ArgoSha256(nil) =
    'e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855',
    'SHA-256 empty vector failed');
  Check(ArgoSha256(BytesOf('abc')) =
    'ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad',
    'SHA-256 short vector failed');
  Check(ArgoSha256(BytesOf(
    'abcdbcdecdefdefgefghfghighijhijkijkljklmklmnlmnomnopnopq')) =
    '248d6a61d20638b8e5c026930c3e6039a33ce45964ff2167f6ecedd419db06c1',
    'SHA-256 multi-block vector failed');
end;

var
  LScratchRoot: String;
begin
  if ParamCount > 0 then
  begin
    LScratchRoot := ParamStr(1);
  end
  else
  begin
    LScratchRoot := 'build/neon-storage/argo-check-' +
      IntToHex(GetTickCount64, 16);
  end;
  CheckHash;
  CheckIdentifiers;
  CheckStore(LScratchRoot);
  CheckConcurrency(LScratchRoot);
  CheckLongPaths(LScratchRoot);
  WriteLn('PASS Argo local storage');
end.
