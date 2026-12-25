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
  end;
  Result[0].Spans[0] := #0#$FF'A';
  for LIndex := 0 to ACount - 1 do
  begin
    SetLength(Result[LIndex].Links, 1);
    Result[LIndex].Links[0].Target := ((LIndex + 1) mod ACount) + 1;
    Result[LIndex].Links[0].Cue := RawByteString('cue-' + IntToStr(LIndex));
    Result[LIndex].Links[0].Given := #0#$FF;
    Result[LIndex].Links[0].Value := Result[(LIndex + 1) mod ACount].Spans[0];
    Result[LIndex].Links[0].Support := LIndex + 2;
    Result[LIndex].Links[0].Conflict := LIndex mod 3;
    Result[LIndex].Links[0].Stops := LIndex mod 2;
    Result[LIndex].Links[0].MaxDistance := LIndex + 4;
  end;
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
    LBytes[0] := ArgoCloudFormatVersion + 1;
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
  SetLength(LIslands[1].Spans, 2);
  LIslands[1].Spans[1] := 'revision-two-unique';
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
  SetLength(LIslands[1].Spans, 2);
  LIslands[1].Spans[1] := 'later-only-value';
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

type
  TPinChurnThread = class(TThread)
  private
    FFailed: Boolean;
    FError: String;
    FIterations: Integer;
    FRevision: String;
    FRoot: String;
  protected
    procedure Execute; override;
  public
    constructor Create(const ARoot, ARevision: String;
      const AIterations: Integer);
    property Failed: Boolean read FFailed;
    property ErrorText: String read FError;
  end;

  TDelayTransport = class(TInterfacedObject, IArgoArtifactTransport)
  private
    FDelayMs: Integer;
    FRoot: String;
  public
    constructor Create(const ARoot: String; const ADelayMs: Integer);
    function ReadObjectRange(const ARevisionID, AObjectID: String;
      const AKind: TArgoObjectKind; const AOffset: Int64;
      const ACount: Integer; const AExpectedSize: Int64;
      const AExpectedDigest: String; out ABytes: TBytes;
      out ATotalSize: Int64; out AError: String): TReadStatus;
  end;

  TReadIslandThread = class(TThread)
  private
    FError: String;
    FId: Cardinal;
    FIsland: TMuseIsland;
    FReader: TArgoStore;
    FStatus: TReadStatus;
  protected
    procedure Execute; override;
  public
    constructor Create(const AReader: TArgoStore; const AId: Cardinal);
    property Status: TReadStatus read FStatus;
    property ErrorText: String read FError;
  end;

constructor TPinChurnThread.Create(const ARoot, ARevision: String;
  const AIterations: Integer);
begin
  inherited Create(True);
  FreeOnTerminate := False;
  FRoot := ARoot;
  FRevision := ARevision;
  FIterations := AIterations;
  FFailed := False;
  FError := '';
end;

procedure TPinChurnThread.Execute;
var
  LError: String;
  LIndex: Integer;
  LStatus: TReadStatus;
  LToken: String;
begin
  for LIndex := 1 to FIterations do
  begin
    LStatus := TArgoWriter.AcquireRevisionPin(FRoot, FRevision,
      LToken, LError);
    if LStatus <> rsReady then
    begin
      FFailed := True;
      FError := 'acquire failed: ' + LError;
      Exit;
    end;
    if not TArgoWriter.ReleaseRevisionPin(FRoot, LToken, LError) then
    begin
      FFailed := True;
      FError := 'release failed: ' + LError;
      Exit;
    end;
  end;
end;

constructor TDelayTransport.Create(const ARoot: String;
  const ADelayMs: Integer);
begin
  inherited Create;
  FRoot := ExpandFileName(ARoot);
  FDelayMs := ADelayMs;
end;

function TDelayTransport.ReadObjectRange(const ARevisionID,
  AObjectID: String; const AKind: TArgoObjectKind; const AOffset: Int64;
  const ACount: Integer; const AExpectedSize: Int64;
  const AExpectedDigest: String; out ABytes: TBytes;
  out ATotalSize: Int64; out AError: String): TReadStatus;
var
  LFile: TFileStream;
  LPath: String;
  LReadCount: Int64;
begin
  ABytes := nil;
  ATotalSize := 0;
  AError := '';
  if AKind = aokIsland then
  begin
    Sleep(FDelayMs);
  end;
  if AKind = aokManifest then
  begin
    LPath := NativePath(IncludeTrailingPathDelimiter(FRoot) + 'revisions' +
      DirectorySeparator + ARevisionID + DirectorySeparator + 'manifest.argo');
  end
  else
  begin
    LPath := NativePath(IncludeTrailingPathDelimiter(FRoot) + 'objects' +
      DirectorySeparator + AObjectID + '.argo');
  end;
  if not FileExists(LPath) then
  begin
    AError := 'Missing delayed test artifact';
    Exit(rsMissing);
  end;
  LFile := TFileStream.Create(LPath, fmOpenRead or fmShareDenyWrite);
  try
    ATotalSize := LFile.Size;
    if ACount < 0 then
    begin
      LReadCount := ATotalSize - AOffset;
    end
    else
    begin
      LReadCount := ACount;
    end;
    SetLength(ABytes, LReadCount);
    LFile.Position := AOffset;
    if LReadCount > 0 then
    begin
      LFile.ReadBuffer(ABytes[0], LReadCount);
    end;
  finally
    LFile.Free;
  end;
  Result := rsReady;
end;

constructor TReadIslandThread.Create(const AReader: TArgoStore;
  const AId: Cardinal);
begin
  inherited Create(True);
  FreeOnTerminate := False;
  FReader := AReader;
  FId := AId;
  FStatus := rsUnavailable;
  FError := '';
end;

procedure TReadIslandThread.Execute;
begin
  FStatus := FReader.ReadIsland(FId, FIsland, FError);
end;

procedure ReplaceBytesInFile(const APath: String;
  const AOld, ANew: TBytes);
var
  LBytes: TBytes;
  LFile: TFileStream;
  LFound: Boolean;
  LIndex: Integer;
begin
  LFound := False;
  LFile := TFileStream.Create(NativePath(APath),
    fmOpenReadWrite or fmShareDenyWrite);
  try
    SetLength(LBytes, LFile.Size);
    if Length(LBytes) > 0 then
    begin
      LFile.ReadBuffer(LBytes[0], Length(LBytes));
    end;
    LIndex := 0;
    while LIndex <= Length(LBytes) - Length(AOld) do
    begin
      if CompareByte(LBytes[LIndex], AOld[0], Length(AOld)) = 0 then
      begin
        Move(ANew[0], LBytes[LIndex], Length(ANew));
        LFound := True;
        Inc(LIndex, Length(ANew));
      end
      else
      begin
        Inc(LIndex);
      end;
    end;
    if LFound then
    begin
      LFile.Position := 0;
      LFile.WriteBuffer(LBytes[0], Length(LBytes));
      Exit;
    end;
  finally
    LFile.Free;
  end;
  raise Exception.Create('Expected byte sequence was not found in ' + APath);
end;

procedure RehashObjectRef(const AFilePath, AOldID, ANewID: String;
  const AOldSize, ANewSize: Int64);
var
  LNew: TBytes;
  LOld: TBytes;
begin
  SetLength(LOld, 64 + 8);
  SetLength(LNew, 64 + 8);
  Move(AOldID[1], LOld[0], 64);
  Move(ANewID[1], LNew[0], 64);
  Move(AOldSize, LOld[64], 8);
  Move(ANewSize, LNew[64], 8);
  ReplaceBytesInFile(AFilePath, LOld, LNew);
end;

procedure PatchPackAndRehash(const ARoot, ARevision: String;
  const AReplacePack: Boolean; const AAppendBadTrailer: Boolean;
  const APatchTargetFrom, APatchTargetTo: Byte);
var
  LBytes: TBytes;
  LError: String;
  LFile: TFileStream;
  LIndex: Integer;
  LLeafDigest: String;
  LLeafNewDigest: String;
  LLeafPath: String;
  LManifestPath: String;
  LNewPackSize: Int64;
  LOldLeafSize: Int64;
  LOldPackSize: Int64;
  LPackDigest: String;
  LPackNewDigest: String;
  LPackPath: String;
  LReferences: TArgoArtifactReferences;
  LRootDigest: String;
  LRootNewDigest: String;
  LRootPath: String;
begin
  Check(TArgoWriter.ListRevisionObjects(ARoot, ARevision, LReferences,
    LError) = rsReady, LError);
  { Export order: [0]=manifest, [1]=IdRoot, [2]=SpanRoot, [3]=IdLeaf, [4]=Pack. }
  Check(Length(LReferences) >= 5, 'Expected manifest, roots, leaf, and pack');
  LRootDigest := LReferences[1].ObjectID;
  LLeafDigest := LReferences[3].ObjectID;
  LPackDigest := LReferences[4].ObjectID;
  LPackPath := IncludeTrailingPathDelimiter(ARoot) + 'objects' +
    DirectorySeparator + LPackDigest + '.argo';
  LFile := TFileStream.Create(NativePath(LPackPath),
    fmOpenRead or fmShareDenyWrite);
  try
    LOldPackSize := LFile.Size;
    SetLength(LBytes, LOldPackSize);
    LFile.ReadBuffer(LBytes[0], LOldPackSize);
  finally
    LFile.Free;
  end;
  if AAppendBadTrailer then
  begin
    SetLength(LBytes, Length(LBytes) + 11);
    for LIndex := 0 to 10 do
    begin
      LBytes[LOldPackSize + LIndex] := LIndex + 1;
    end;
  end;
  if AReplacePack then
  begin
    { In our 5-island owner fixture, replace link 0 target U32 3 -> 2 in pack. }
    for LIndex := 0 to Length(LBytes) - 9 do
    begin
      if (LBytes[LIndex] = APatchTargetFrom) and
          (LBytes[LIndex + 1] = 0) and (LBytes[LIndex + 2] = 0) and
          (LBytes[LIndex + 3] = 0) and (LBytes[LIndex + 4] = 1) and
          (LBytes[LIndex + 5] = 0) and (LBytes[LIndex + 6] = 0) and
          (LBytes[LIndex + 7] = 0) and (LBytes[LIndex + 8] = Ord('A')) then
      begin
        LBytes[LIndex] := APatchTargetTo;
        Break;
      end;
    end;
  end;
  LNewPackSize := Length(LBytes);
  LPackNewDigest := ArgoSha256(LBytes);
  LFile := TFileStream.Create(NativePath(IncludeTrailingPathDelimiter(ARoot) +
    'objects' + DirectorySeparator + LPackNewDigest + '.argo'), fmCreate);
  try
    LFile.WriteBuffer(LBytes[0], Length(LBytes));
  finally
    LFile.Free;
  end;

  LLeafPath := IncludeTrailingPathDelimiter(ARoot) + 'objects' +
    DirectorySeparator + LLeafDigest + '.argo';
  LFile := TFileStream.Create(NativePath(LLeafPath),
    fmOpenRead or fmShareDenyWrite);
  try
    LOldLeafSize := LFile.Size;
    SetLength(LBytes, LOldLeafSize);
    LFile.ReadBuffer(LBytes[0], LOldLeafSize);
  finally
    LFile.Free;
  end;
  LLeafPath := IncludeTrailingPathDelimiter(ARoot) + 'objects' +
    DirectorySeparator + 'tmp_leaf.argo';
  LFile := TFileStream.Create(NativePath(LLeafPath), fmCreate);
  try
    LFile.WriteBuffer(LBytes[0], Length(LBytes));
  finally
    LFile.Free;
  end;
  RehashObjectRef(LLeafPath, LPackDigest, LPackNewDigest, LOldPackSize,
    LNewPackSize);
  if AAppendBadTrailer then
  begin
    LFile := TFileStream.Create(NativePath(LLeafPath),
      fmOpenReadWrite or fmShareDenyWrite);
    try
      SetLength(LBytes, LFile.Size);
      LFile.ReadBuffer(LBytes[0], LFile.Size);
      for LIndex := 8 to Length(LBytes) - 4 do
      begin
        if (LBytes[LIndex] = Byte(LOldPackSize)) and
            (LBytes[LIndex + 1] = Byte(LOldPackSize shr 8)) and
            (LBytes[LIndex + 2] = 0) and (LBytes[LIndex + 3] = 0) and
            (LBytes[LIndex - 8] = 0) and (LBytes[LIndex - 7] = 0) then
        begin
          LBytes[LIndex] := Byte(LNewPackSize);
          LBytes[LIndex + 1] := Byte(LNewPackSize shr 8);
          LBytes[LIndex + 2] := Byte(LNewPackSize shr 16);
          LBytes[LIndex + 3] := Byte(LNewPackSize shr 24);
          LFile.Position := 0;
          LFile.WriteBuffer(LBytes[0], Length(LBytes));
          Break;
        end;
      end;
    finally
      LFile.Free;
    end;
  end;
  LFile := TFileStream.Create(NativePath(LLeafPath),
    fmOpenRead or fmShareDenyWrite);
  try
    SetLength(LBytes, LFile.Size);
    LFile.ReadBuffer(LBytes[0], LFile.Size);
  finally
    LFile.Free;
  end;
  DeleteFile(NativePath(LLeafPath));
  LLeafNewDigest := ArgoSha256(LBytes);
  LFile := TFileStream.Create(NativePath(IncludeTrailingPathDelimiter(ARoot) +
    'objects' + DirectorySeparator + LLeafNewDigest + '.argo'), fmCreate);
  try
    LFile.WriteBuffer(LBytes[0], Length(LBytes));
  finally
    LFile.Free;
  end;

  LRootPath := IncludeTrailingPathDelimiter(ARoot) + 'objects' +
    DirectorySeparator + LRootDigest + '.argo';
  LFile := TFileStream.Create(NativePath(LRootPath),
    fmOpenRead or fmShareDenyWrite);
  try
    SetLength(LBytes, LFile.Size);
    LFile.ReadBuffer(LBytes[0], LFile.Size);
  finally
    LFile.Free;
  end;
  LRootPath := IncludeTrailingPathDelimiter(ARoot) + 'objects' +
    DirectorySeparator + 'tmp_root.argo';
  LFile := TFileStream.Create(NativePath(LRootPath), fmCreate);
  try
    LFile.WriteBuffer(LBytes[0], Length(LBytes));
  finally
    LFile.Free;
  end;
  RehashObjectRef(LRootPath, LLeafDigest, LLeafNewDigest, LOldLeafSize,
    LOldLeafSize);
  LFile := TFileStream.Create(NativePath(LRootPath),
    fmOpenRead or fmShareDenyWrite);
  try
    SetLength(LBytes, LFile.Size);
    LFile.ReadBuffer(LBytes[0], LFile.Size);
  finally
    LFile.Free;
  end;
  DeleteFile(NativePath(LRootPath));
  LRootNewDigest := ArgoSha256(LBytes);
  LFile := TFileStream.Create(NativePath(IncludeTrailingPathDelimiter(ARoot) +
    'objects' + DirectorySeparator + LRootNewDigest + '.argo'), fmCreate);
  try
    LFile.WriteBuffer(LBytes[0], Length(LBytes));
  finally
    LFile.Free;
  end;

  LManifestPath := IncludeTrailingPathDelimiter(ARoot) + 'revisions' +
    DirectorySeparator + ARevision + DirectorySeparator + 'manifest.argo';
  RehashObjectRef(LManifestPath, LRootDigest, LRootNewDigest,
    LReferences[1].Size, LReferences[1].Size);
end;

procedure CheckTargetOwnership(const AScratchRoot: String);
const
  CSpans = 'AYX12';
var
  LError: String;
  LIndex: Integer;
  LIslands: TMuseIslands;
  LReader: TArgoStore;
  LRoot: String;
begin
  LRoot := IncludeTrailingPathDelimiter(AScratchRoot) + 'ownership';
  SetLength(LIslands, Length(CSpans));
  for LIndex := 0 to High(LIslands) do
  begin
    LIslands[LIndex].Id := LIndex + 1;
    SetLength(LIslands[LIndex].Spans, 1);
    LIslands[LIndex].Spans[0] := CSpans[LIndex + 1];
  end;
  SetLength(LIslands[0].Links, 2);
  LIslands[0].Links[0].Cue := 'A';
  LIslands[0].Links[0].Target := 2;
  LIslands[0].Links[0].Value := 'X';
  LIslands[0].Links[0].Support := 8;
  LIslands[0].Links[0].Conflict := 2;
  LIslands[0].Links[1].Cue := 'A';
  LIslands[0].Links[1].Target := 2;
  LIslands[0].Links[1].Value := 'Y';
  LIslands[0].Links[1].Support := 2;
  LIslands[0].Links[1].Conflict := 8;
  Check(not TArgoWriter.WriteModel(LRoot, 'owner-model', 'bad-owner',
    LIslands, LError) and (Pos('own', LowerCase(LError)) > 0),
    'Writer accepted link whose target does not own its value');

  LIslands[0].Links[0].Target := 3;
  SetLength(LIslands[0].Links, 3);
  LIslands[0].Links[2].Cue := 'A';
  LIslands[0].Links[2].Target := 1;
  LIslands[0].Links[2].Value := '';
  LIslands[0].Links[2].Support := 1;
  LIslands[0].Links[2].Stops := 1;
  Check(TArgoWriter.WriteModel(LRoot, 'owner-model', 'good-owner',
    LIslands, LError), LError);
  LReader := TArgoStore.Create(LRoot, 'good-owner', 4);
  try
    Check(LReader.FullValidation(LError) = rsReady,
      'Valid owned links + empty terminal failed validation: ' + LError);
  finally
    LReader.Free;
  end;

  { Tamper pack so A->X points to Island 2 ('Y') while keeping SHA-256 valid. }
  PatchPackAndRehash(LRoot, 'good-owner', True, False, 3, 2);
  LReader := TArgoStore.Create(LRoot, 'good-owner', 4);
  try
    Check((LReader.FullValidation(LError) = rsDamaged) and
      (Pos('own', LowerCase(LError)) > 0),
      'FullValidation accepted link target that does not own its value');
  finally
    LReader.Free;
  end;
end;

procedure CheckPinHardeningAndRecovery(const AScratchRoot: String);
var
  LAuditPath: String;
  LAuditText: TStringList;
  LChurnA: TPinChurnThread;
  LChurnB: TPinChurnThread;
  LEnumRoot: String;
  LError: String;
  LIndex: Integer;
  LIslands: TMuseIslands;
  LLocked: TFileStream;
  LOutcome: TArgoRecoveryOutcome;
  LOwnerA: String;
  LOwnerB: String;
  LPinDirPath: String;
  LPinFile: TFileStream;
  LPinRecords: TArgoPinInfos;
  LPinned: TArgoRevisionIDs;
  LRemoved: Integer;
  LRecovered: Boolean;
  LRoot: String;
  LToken1: String;
  LToken2: String;
  LToken3: String;
  LToken4: String;
  LTokenReplay: String;
begin
  LRoot := IncludeTrailingPathDelimiter(AScratchRoot) + 'pin-hardening';
  LIslands := MakeIslands(2);
  Check(TArgoWriter.WriteModel(LRoot, 'pin-model', 'v1', LIslands, LError),
    LError);
  Check(TArgoWriter.WriteModel(LRoot, 'pin-model', 'v2', LIslands, LError),
    LError);

  { 1. Directory named valid_pin.pin must fail closed everywhere. }
  LPinDirPath := IncludeTrailingPathDelimiter(LRoot) + 'pins' +
    DirectorySeparator + 'valid_pin.pin';
  Check(ForceDirectories(NativePath(LPinDirPath)),
    'Could not create directory pin fixture');
  Check(not TArgoWriter.RemoveRevision(LRoot, 'v1', LError) and
    TArgoWriter.RevisionExists(LRoot, 'v1'),
    'Directory pin entry did not block RemoveRevision');
  Check(not TArgoWriter.ListPinnedRevisions(LRoot, LPinned, LError),
    'Directory pin entry did not fail ListPinnedRevisions');
  Check(not TArgoWriter.ListPinRecords(LRoot, LPinRecords, LError),
    'Directory pin entry did not fail ListPinRecords');
  Check(not TArgoWriter.CollectUnreferencedArtifacts(LRoot, ['v1', 'v2'],
    LRemoved, LError), 'Directory pin entry did not fail Collect');
  Check(RemoveDir(NativePath(LPinDirPath)),
    'Could not clean up directory pin fixture');

  { 2. Regular file at <root>/pins must fail closed (enumeration error). }
  LEnumRoot := IncludeTrailingPathDelimiter(AScratchRoot) + 'pin-enum-err';
  Check(TArgoWriter.WriteModel(LEnumRoot, 'pin-model', 'v1', LIslands, LError),
    LError);
  LPinFile := TFileStream.Create(NativePath(
    IncludeTrailingPathDelimiter(LEnumRoot) + 'pins'), fmCreate);
  LPinFile.Free;
  Check(not TArgoWriter.RemoveRevision(LEnumRoot, 'v1', LError) and
    TArgoWriter.RevisionExists(LEnumRoot, 'v1'),
    'Non-directory pins path did not block RemoveRevision');
  Check(not TArgoWriter.ListPinnedRevisions(LEnumRoot, LPinned, LError),
    'Non-directory pins path did not fail ListPinnedRevisions');
  Check(not TArgoWriter.CollectUnreferencedArtifacts(LEnumRoot, ['v1'],
    LRemoved, LError), 'Non-directory pins path did not fail Collect');

  { 3. Malformed record & locked unreadable file must fail closed. }
  LPinDirPath := IncludeTrailingPathDelimiter(LRoot) + 'pins' +
    DirectorySeparator + 'bad_record.pin';
  LPinFile := TFileStream.Create(NativePath(LPinDirPath), fmCreate);
  try
    LPinFile.WriteBuffer(PAnsiChar('v1'#10'junk')^, 7);
  finally
    LPinFile.Free;
  end;
  Check(not TArgoWriter.RemoveRevision(LRoot, 'v1', LError),
    'Malformed pin record did not block RemoveRevision');
  Check(not TArgoWriter.ListPinRecords(LRoot, LPinRecords, LError),
    'Malformed pin record did not fail ListPinRecords');
  Check(DeleteFile(NativePath(LPinDirPath)), 'Cleanup bad_record.pin');

  LPinDirPath := IncludeTrailingPathDelimiter(LRoot) + 'pins' +
    DirectorySeparator + 'locked_pin.pin';
  LLocked := TFileStream.Create(NativePath(LPinDirPath),
    fmCreate or fmShareExclusive);
  try
    LLocked.WriteBuffer(PAnsiChar('v1')^, 2);
    Check(not TArgoWriter.RemoveRevision(LRoot, 'v1', LError),
      'Locked unreadable pin did not block RemoveRevision');
    Check(not TArgoWriter.ListPinnedRevisions(LRoot, LPinned, LError),
      'Locked unreadable pin did not fail ListPinnedRevisions');
  finally
    LLocked.Free;
  end;
  Check(DeleteFile(NativePath(LPinDirPath)), 'Cleanup locked_pin.pin');

  { 4. Concurrent pin release churn must not trigger spurious failures. }
  LChurnA := TPinChurnThread.Create(LRoot, 'v1', 80);
  LChurnB := TPinChurnThread.Create(LRoot, 'v1', 80);
  try
    LChurnA.Start;
    LChurnB.Start;
    for LIndex := 1 to 60 do
    begin
      Check(TArgoWriter.ListPinnedRevisions(LRoot, LPinned, LError),
        'Concurrent pin churn failed ListPinnedRevisions: ' + LError);
    end;
    Check(TArgoWriter.RemoveRevision(LRoot, 'v2', LError),
      'Concurrent pin churn on v1 blocked RemoveRevision(v2): ' + LError);
    LChurnA.WaitFor;
    LChurnB.WaitFor;
    Check((not LChurnA.Failed) and (not LChurnB.Failed),
      'Pin churn worker failed: ' + LChurnA.ErrorText + ' ' + LChurnB.ErrorText);
  finally
    LChurnB.Free;
    LChurnA.Free;
  end;

  { 5. Operation-ID idempotency, conflict detection, and audited recovery. }
  Check(TArgoWriter.WriteModel(LRoot, 'pin-model', 'v2', LIslands, LError),
    LError);
  LOwnerA := ArgoSha256(BytesOf('peer-a'));
  LOwnerB := ArgoSha256(BytesOf('peer-b'));
  Check(TArgoWriter.AcquireRevisionPin(LRoot, 'v1', LOwnerA, 'op_one',
    LToken1, LError) = rsReady, LError);
  Check(TArgoWriter.AcquireRevisionPin(LRoot, 'v1', LOwnerA, 'op_one',
    LTokenReplay, LError) = rsReady, LError);
  Check(LTokenReplay = LToken1,
    'Operation replay did not return the same durable pin token');
  Check(TArgoWriter.AcquireRevisionPin(LRoot, 'v2', LOwnerA, 'op_one',
    LTokenReplay, LError) = rsIncompatible,
    'Operation replay against a different revision was not rejected');
  Check(TArgoWriter.AcquireRevisionPin(LRoot, 'v1', LOwnerB, 'op_one',
    LToken2, LError) = rsReady, LError);
  Check(LToken2 <> LToken1,
    'Distinct peer owners collided on the same pin token');
  Check(TArgoWriter.ListPinRecords(LRoot, LPinRecords, LError) and
    (Length(LPinRecords) = 2), 'Expected exactly two durable pin records');
  Check(TArgoWriter.ReleaseRevisionPin(LRoot, LToken1, LError), LError);
  Check(not TArgoWriter.RemoveRevision(LRoot, 'v1', LError),
    'Second owner pin did not keep revision protected');
  { 5a. Directory occupying pins/recovery.audit must fail closed leaving pin. }
  LAuditPath := IncludeTrailingPathDelimiter(LRoot) + 'pins' +
    DirectorySeparator + 'recovery.audit';
  Check(ForceDirectories(NativePath(LAuditPath)),
    'Could not create directory at recovery.audit');
  Check((not TArgoWriter.RecoverOrphanPin(LRoot, LToken2, 'operator',
    'blocked by audit directory', LRecovered, LError)) and (not LRecovered) and
    (LError <> ''), 'Orphan recovery succeeded when recovery.audit is a dir');
  Check(TArgoWriter.ListPinRecords(LRoot, LPinRecords, LError) and
    (Length(LPinRecords) = 1) and (LPinRecords[0].Token = LToken2),
    'Orphan recovery deleted pin despite directory audit failure');
  Check(RemoveDir(NativePath(LAuditPath)), 'Cleanup recovery.audit directory');

  { 5b. Unwritable/locked and read-only audit must fail closed leaving pin. }
  LLocked := TFileStream.Create(NativePath(LAuditPath),
    fmCreate or fmShareExclusive);
  try
    Check((not TArgoWriter.RecoverOrphanPin(LRoot, LToken2, 'operator',
      'blocked by locked audit', LRecovered, LError)) and (not LRecovered) and
      (LError <> ''), 'Orphan recovery succeeded while audit file was locked');
    Check(TArgoWriter.ListPinRecords(LRoot, LPinRecords, LError) and
      (Length(LPinRecords) = 1) and (LPinRecords[0].Token = LToken2),
      'Orphan recovery deleted pin despite locked audit file');
  finally
    LLocked.Free;
  end;
  Check(FileSetAttr(NativePath(LAuditPath), faReadOnly) = 0,
    'Could not mark recovery.audit read-only');
  try
    Check((not TArgoWriter.RecoverOrphanPin(LRoot, LToken2, 'operator',
      'blocked by read-only audit', LRecovered, LError)) and
      (not LRecovered) and (LError <> ''),
      'Orphan recovery succeeded while audit file was read-only');
    Check(TArgoWriter.ListPinRecords(LRoot, LPinRecords, LError) and
      (Length(LPinRecords) = 1) and (LPinRecords[0].Token = LToken2),
      'Orphan recovery deleted pin despite read-only audit file');
  finally
    Check(FileSetAttr(NativePath(LAuditPath), 0) = 0,
      'Could not clear read-only on recovery.audit');
  end;
  Check(DeleteFile(NativePath(LAuditPath)), 'Cleanup empty recovery.audit');

  { 5c. Normal recovery writes durable intent + complete records. }
  Check(TArgoWriter.RecoverOrphanPin(LRoot, LToken2, 'operator',
    'confirmed dead reader', LRecovered, LError) and LRecovered, LError);
  Check(TArgoWriter.ListPinRecords(LRoot, LPinRecords, LError) and
    (Length(LPinRecords) = 0), 'Recovered orphan pin still present');
  LAuditText := TStringList.Create;
  try
    LAuditText.LoadFromFile(NativePath(LAuditPath));
    Check((LAuditText.Count = 2) and
      (Pos('|intent|operator|' + LToken2 + '|v1|confirmed dead reader',
      LAuditText[0]) > 0) and
      (Pos('|complete|operator|' + LToken2 + '|v1|confirmed dead reader',
      LAuditText[1]) > 0),
      'Orphan recovery did not record both intent and complete entries');
  finally
    LAuditText.Free;
  end;

  { 5d. Interrupted recovery retry (pin deleted after intent) completes cleanly. }
  Check(TArgoWriter.AcquireRevisionPin(LRoot, 'v1', LToken3, LError) =
    rsReady, LError);
  LPinFile := TFileStream.Create(NativePath(LAuditPath),
    fmOpenReadWrite or fmShareDenyWrite);
  try
    LPinFile.Position := LPinFile.Size;
    LPinFile.WriteBuffer(PAnsiChar('1700000000|intent|operator|' + LToken3 +
      '|v1|interrupted crash'#10 + 'partial-torn-line')^,
      Length('1700000000|intent|operator|' + LToken3 +
      '|v1|interrupted crash'#10 + 'partial-torn-line'));
  finally
    LPinFile.Free;
  end;
  Check(DeleteFile(NativePath(IncludeTrailingPathDelimiter(LRoot) + 'pins' +
    DirectorySeparator + LToken3 + '.pin')),
    'Could not simulate post-intent pin deletion');
  Check(FileSetAttr(NativePath(LAuditPath), faReadOnly) = 0,
    'Could not mark audit read-only for retry failure check');
  try
    Check((not TArgoWriter.RecoverOrphanPin(LRoot, LToken3, 'operator',
      'retry while unwritable', LRecovered, LError)) and (not LRecovered) and
      (LError <> ''),
      'Interrupted recovery retry swallowed unwritable completion failure');
  finally
    Check(FileSetAttr(NativePath(LAuditPath), 0) = 0,
      'Could not restore audit writability');
  end;
  Check(TArgoWriter.RecoverOrphanPin(LRoot, LToken3, 'operator',
    'retry after crash', LRecovered, LError) and (not LRecovered), LError);
  LAuditText := TStringList.Create;
  try
    LAuditText.LoadFromFile(NativePath(LAuditPath));
    Check((LAuditText.Count = 5) and
      (Pos('|complete|operator|' + LToken3 + '|v1|retry after crash',
      LAuditText[4]) > 0),
      'Interrupted recovery retry did not flush completion record');
  finally
    LAuditText.Free;
  end;
  { Subsequent retry after completion is an idempotent no-op. }
  Check(TArgoWriter.RecoverOrphanPin(LRoot, LToken3, 'operator',
    'second retry', LRecovered, LError) and (not LRecovered), LError);
  LAuditText := TStringList.Create;
  try
    LAuditText.LoadFromFile(NativePath(LAuditPath));
    Check(LAuditText.Count = 5,
      'Completed recovery retry wrote duplicate audit entries');
  finally
    LAuditText.Free;
  end;

  { 5e. Failed completion after removal must NEVER report Removed=True alongside
        False, and retrying must reconcile the pending intent into complete. }
  Check(TArgoWriter.AcquireRevisionPin(LRoot, 'v1', LToken4, LError) =
    rsReady, LError);
  TArgoWriter.FailNextRecoveryCompleteAudit := True;
  Check((not TArgoWriter.RecoverOrphanPin(LRoot, LToken4, 'operator',
    'mid-audit failure', LRecovered, LError)) and (not LRecovered) and
    (Pos('reconcile', LowerCase(LError)) > 0),
    'Post-removal audit failure reported Removed=True or missed error');
  Check(TArgoWriter.ListPinRecords(LRoot, LPinRecords, LError) and
    (Length(LPinRecords) = 0),
    'Simulated post-removal audit failure did not remove pin first');
  Check(TArgoWriter.RecoverOrphanPin(LRoot, LToken4, 'operator',
    'reconcile retry', LOutcome, LError) and (LOutcome = aroReconciled),
    'Reconciliation retry did not return aroReconciled: ' + LError);
  Check(TArgoWriter.RecoverOrphanPin(LRoot, LToken4, 'operator',
    'post-reconcile noop', LOutcome, LError) and
    (LOutcome = aroAlreadyRecovered),
    'Second retry after reconciliation did not return aroAlreadyRecovered');
  LAuditText := TStringList.Create;
  try
    LAuditText.LoadFromFile(NativePath(LAuditPath));
    Check((LAuditText.Count = 7) and
      (Pos('|intent|operator|' + LToken4 + '|v1|mid-audit failure',
      LAuditText[5]) > 0) and
      (Pos('|complete|operator|' + LToken4 + '|v1|reconcile retry',
      LAuditText[6]) > 0),
      'Reconciled recovery did not persist intent followed by complete');
  finally
    LAuditText.Free;
  end;
  Check(TArgoWriter.RemoveRevision(LRoot, 'v1', LError), LError);
end;

procedure CheckManifestCapAndCorruptPackCache(const AScratchRoot: String);
var
  LBefore: TArgoReadStats;
  LError: String;
  LFile: TFileStream;
  LIDs: TArgoIslandIDs;
  LIsland: TMuseIsland;
  LIslands: TMuseIslands;
  LManifestPath: String;
  LReader: TArgoStore;
  LRoot: String;
begin
  LRoot := IncludeTrailingPathDelimiter(AScratchRoot) + 'cap-and-pack';
  SetLength(LIslands, 1);
  LIslands[0].Id := 1;
  SetLength(LIslands[0].Spans, 1);
  LIslands[0].Spans[0] := 'a';
  Check(TArgoWriter.WriteModel(LRoot, 'm', 'v1', LIslands, LError), LError);
  Check(TArgoWriter.WriteModel(LRoot, 'm', 'v2', LIslands, LError), LError);

  { 1. Huge manifest FIslandCount must fail at open and never OOM. }
  LManifestPath := IncludeTrailingPathDelimiter(LRoot) + 'revisions' +
    DirectorySeparator + 'v1' + DirectorySeparator + 'manifest.argo';
  LFile := TFileStream.Create(NativePath(LManifestPath),
    fmOpenReadWrite or fmShareDenyWrite);
  try
    { Magic(8) + Version(4) + Model('m': 4+1) + Rev('v1': 4+2) = offset 23. }
    LFile.Position := 23;
    LFile.WriteDWord($40000000);
  finally
    LFile.Free;
  end;
  LReader := TArgoStore.Create(LRoot, 'v1', 4);
  try
    Check(LReader.OpenStatus = rsDamaged,
      'Oversized manifest island count was accepted at open');
    Check((LReader.ListIslandIDs(LIDs, LError) = rsDamaged) and
      (Length(LIDs) = 0) and (LError <> ''),
      'ListIslandIDs did not safely reject oversized manifest');
  finally
    LReader.Free;
  end;

  { 2. Corrupt pack rejected by FullValidation must be evicted from FCache. }
  PatchPackAndRehash(LRoot, 'v2', False, True, 0, 0);
  LReader := TArgoStore.Create(LRoot, 'v2', 4);
  try
    Check(LReader.OpenStatus = rsReady, LReader.LastError);
    Check(LReader.FullValidation(LError) = rsDamaged,
      'Corrupt 11-byte spatial trailer passed FullValidation');
    LBefore := LReader.Stats;
    Check((LReader.ReadIsland(1, LIsland, LError) = rsDamaged) and
      (LError <> ''), 'Corrupt pack did not fail ReadIsland');
    Check(LReader.Stats.ArtifactReads = LBefore.ArtifactReads + 1,
      'FullValidation left corrupt island pack cached');
  finally
    LReader.Free;
  end;
end;

procedure CheckMultiThreadStoreCache(const AScratchRoot: String);
var
  LError: String;
  LIndex: Integer;
  LIsland: TMuseIsland;
  LIslands: TMuseIslands;
  LReader: TArgoStore;
  LRoot: String;
  LThreadA: TReadIslandThread;
  LThreadB: TReadIslandThread;
begin
  LRoot := IncludeTrailingPathDelimiter(AScratchRoot) + 'mt-cache';
  LIslands := MakeIslands(4);
  Check(TArgoWriter.WriteModel(LRoot, 'mt-model', 'v1', LIslands, LError),
    LError);
  LReader := TArgoStore.Create('v1', TDelayTransport.Create(LRoot, 30), 4);
  try
    Check(LReader.OpenStatus = rsReady, LReader.LastError);
    LThreadA := TReadIslandThread.Create(LReader, 1);
    LThreadB := TReadIslandThread.Create(LReader, 1);
    try
      LThreadA.Start;
      LThreadB.Start;
      LThreadA.WaitFor;
      LThreadB.WaitFor;
      Check((LThreadA.Status = rsReady) and (LThreadB.Status = rsReady),
        'Concurrent cold ReadIsland failed: ' + LThreadA.ErrorText + ' ' +
        LThreadB.ErrorText);
    finally
      LThreadB.Free;
      LThreadA.Free;
    end;
    for LIndex := 2 to 4 do
    begin
      Check(LReader.ReadIsland(LIndex, LIsland, LError) = rsReady, LError);
    end;
    Check(LReader.Stats.Evictions = 0,
      'Concurrent cold miss created duplicate cache slots causing eviction');
    Check(LReader.Stats.DecodedIslands = 5,
      'Concurrent ReadIsland lost DecodedIslands increments');
    Check(LReader.ReadIsland(1, LIsland, LError) = rsReady, LError);
    Check(LReader.Stats.Evictions = 0,
      'Cached island 1 was unexpectedly evicted');
  finally
    LReader.Free;
  end;
end;

function ReadWholeFileBytes(const APath: String): TBytes;
var
  LFile: TFileStream;
begin
  Result := nil;
  LFile := TFileStream.Create(NativePath(APath),
    fmOpenRead or fmShareDenyWrite);
  try
    SetLength(Result, LFile.Size);
    if LFile.Size > 0 then
    begin
      LFile.ReadBuffer(Result[0], LFile.Size);
    end;
  finally
    LFile.Free;
  end;
end;

procedure WriteWholeFileBytes(const APath: String; const ABytes: TBytes);
var
  LFile: TFileStream;
begin
  LFile := TFileStream.Create(NativePath(APath), fmCreate);
  try
    if Length(ABytes) > 0 then
    begin
      LFile.WriteBuffer(ABytes[0], Length(ABytes));
    end;
  finally
    LFile.Free;
  end;
end;

function ObjectMagicOf(const ARoot, AObjectID: String): RawByteString;
var
  LBytes: TBytes;
begin
  LBytes := ReadWholeFileBytes(IncludeTrailingPathDelimiter(ARoot) +
    'objects' + DirectorySeparator + AObjectID + '.argo');
  if Length(LBytes) < 8 then
  begin
    Exit('');
  end;
  SetLength(Result, 8);
  Move(LBytes[0], Result[1], 8);
end;

function FindObjectByMagic(const ARoot: String;
  const AReferences: TArgoArtifactReferences; const AKind: TArgoObjectKind;
  const AMagic: RawByteString; out ARef: TArgoArtifactReference): Boolean;
var
  LItem: TArgoArtifactReference;
begin
  ARef := Default(TArgoArtifactReference);
  for LItem in AReferences do
  begin
    if (LItem.Kind = AKind) and
        (ObjectMagicOf(ARoot, LItem.ObjectID) = AMagic) then
    begin
      ARef := LItem;
      Exit(True);
    end;
  end;
  Result := False;
end;

function ReplaceBytePattern(var ABytes: TBytes;
  const AOld, ANew: array of Byte): Boolean;
var
  LIndex: Integer;
begin
  Result := False;
  if (Length(AOld) = 0) or (Length(AOld) <> Length(ANew)) then
  begin
    Exit;
  end;
  for LIndex := 0 to Length(ABytes) - Length(AOld) do
  begin
    if CompareByte(ABytes[LIndex], AOld[0], Length(AOld)) = 0 then
    begin
      Move(ANew[0], ABytes[LIndex], Length(ANew));
      Exit(True);
    end;
  end;
end;

function ReplaceAllBytePatterns(var ABytes: TBytes;
  const AOld, ANew: array of Byte): Boolean;
var
  LIndex: Integer;
begin
  Result := False;
  if (Length(AOld) = 0) or (Length(AOld) <> Length(ANew)) then
  begin
    Exit;
  end;
  LIndex := 0;
  while LIndex <= Length(ABytes) - Length(AOld) do
  begin
    if CompareByte(ABytes[LIndex], AOld[0], Length(AOld)) = 0 then
    begin
      Move(ANew[0], ABytes[LIndex], Length(ANew));
      Result := True;
      Inc(LIndex, Length(ANew));
    end
    else
    begin
      Inc(LIndex);
    end;
  end;
end;

function RehashChildRef(const ARoot, AParentID, AOldChildID,
  ANewChildID: String; const AOldSize, ANewSize: Int64): String;
var
  LNew: array[0..71] of Byte;
  LOld: array[0..71] of Byte;
  LParent: TBytes;
begin
  LParent := ReadWholeFileBytes(IncludeTrailingPathDelimiter(ARoot) +
    'objects' + DirectorySeparator + AParentID + '.argo');
  Move(AOldChildID[1], LOld[0], 64);
  Move(ANewChildID[1], LNew[0], 64);
  Move(AOldSize, LOld[64], 8);
  Move(ANewSize, LNew[64], 8);
  Check(ReplaceAllBytePatterns(LParent, LOld, LNew),
    'Parent object did not reference expected child');
  Result := ArgoSha256(LParent);
  WriteWholeFileBytes(IncludeTrailingPathDelimiter(ARoot) + 'objects' +
    DirectorySeparator + Result + '.argo', LParent);
end;

function MakeCloudFixtureModel: TMuseModel;
begin
  Result := Default(TMuseModel);
  SetLength(Result.Islands, 4);
  Result.Islands[0].Id := 1;
  SetLength(Result.Islands[0].Spans, 1);
  Result.Islands[0].Spans[0] := 'cr';
  Result.Islands[1].Id := 2;
  SetLength(Result.Islands[1].Spans, 1);
  Result.Islands[1].Spans[0] := 'an';
  Result.Islands[2].Id := 3;
  SetLength(Result.Islands[2].Spans, 1);
  Result.Islands[2].Spans[0] := 'e';
  Result.Islands[3].Id := 4;
  SetLength(Result.Islands[3].Spans, 2);
  Result.Islands[3].Spans[0] := 'marsh';
  Result.Islands[3].Spans[1] := 'wings';

  SetLength(Result.Clouds, 3);
  Result.Clouds[0].Id := 1;
  Result.Clouds[0].Level := 1;
  Result.Clouds[0].Kind := ckSequence;
  Result.Clouds[0].Sequence := 'crane';
  Result.Clouds[0].Position.Placed := True;
  Result.Clouds[0].Position.X := -10;
  Result.Clouds[0].Position.Y := 20;
  Result.Clouds[0].Position.Z := -30;
  Result.Clouds[0].Support := 12;
  Result.Clouds[0].DescriptionGain := 345;
  SetLength(Result.Clouds[0].Members, 3);
  Result.Clouds[0].Members[0].Span := 'cr';
  Result.Clouds[0].Members[0].IslandId := 1;
  Result.Clouds[0].Members[0].Ordinal := 0;
  Result.Clouds[0].Members[0].Support := 12;
  Result.Clouds[0].Members[0].Trials := 14;
  Result.Clouds[0].Members[0].Weight := 900000;
  Result.Clouds[0].Members[1].Span := 'an';
  Result.Clouds[0].Members[1].IslandId := 2;
  Result.Clouds[0].Members[1].Ordinal := 1;
  Result.Clouds[0].Members[1].Support := 12;
  Result.Clouds[0].Members[1].Trials := 14;
  Result.Clouds[0].Members[1].Weight := 850000;
  Result.Clouds[0].Members[2].Span := 'e';
  Result.Clouds[0].Members[2].IslandId := 3;
  Result.Clouds[0].Members[2].Ordinal := 2;
  Result.Clouds[0].Members[2].Support := 12;
  Result.Clouds[0].Members[2].Trials := 14;
  Result.Clouds[0].Members[2].Weight := 800000;
  SetLength(Result.Clouds[0].Links, 2);
  Result.Clouds[0].Links[0].ConditionCloud := 2;
  Result.Clouds[0].Links[0].TargetCloud := 3;
  Result.Clouds[0].Links[0].TargetIsland := 4;
  Result.Clouds[0].Links[0].TargetSpan := 'wings';
  Result.Clouds[0].Links[0].Scope := clsPrompt;
  Result.Clouds[0].Links[0].Support := 10;
  Result.Clouds[0].Links[0].Conflict := 1;
  Result.Clouds[0].Links[0].Trials := 11;
  Result.Clouds[0].Links[0].MinDistance := 1;
  Result.Clouds[0].Links[0].MaxDistance := 8;
  Result.Clouds[0].Links[0].Weight := 850000;
  Result.Clouds[0].Links[0].Hard := True;
  Result.Clouds[0].Links[1].ConditionCloud := 0;
  Result.Clouds[0].Links[1].TargetCloud := 0;
  Result.Clouds[0].Links[1].TargetIsland := 4;
  Result.Clouds[0].Links[1].TargetSpan := 'marsh';
  Result.Clouds[0].Links[1].Scope := clsHistory;
  Result.Clouds[0].Links[1].Support := 4;
  Result.Clouds[0].Links[1].Conflict := 2;
  Result.Clouds[0].Links[1].Trials := 6;
  Result.Clouds[0].Links[1].MinDistance := 0;
  Result.Clouds[0].Links[1].MaxDistance := 16;
  Result.Clouds[0].Links[1].Weight := 500000;
  Result.Clouds[0].Links[1].Hard := False;

  Result.Clouds[1].Id := 2;
  Result.Clouds[1].Level := 1;
  Result.Clouds[1].Kind := ckContext;
  Result.Clouds[1].Sequence := '';
  Result.Clouds[1].Position.Placed := False;
  Result.Clouds[1].Support := 7;
  Result.Clouds[1].DescriptionGain := -5;
  SetLength(Result.Clouds[1].Members, 2);
  Result.Clouds[1].Members[0].Span := 'cr';
  Result.Clouds[1].Members[0].IslandId := 1;
  Result.Clouds[1].Members[0].Ordinal := -1;
  Result.Clouds[1].Members[0].Support := 7;
  Result.Clouds[1].Members[0].Trials := 9;
  Result.Clouds[1].Members[0].Weight := 700000;
  Result.Clouds[1].Members[1].Span := 'marsh';
  Result.Clouds[1].Members[1].IslandId := 4;
  Result.Clouds[1].Members[1].Ordinal := -1;
  Result.Clouds[1].Members[1].Support := 7;
  Result.Clouds[1].Members[1].Trials := 9;
  Result.Clouds[1].Members[1].Weight := 650000;
  SetLength(Result.Clouds[1].Links, 1);
  Result.Clouds[1].Links[0].ConditionCloud := 0;
  Result.Clouds[1].Links[0].TargetCloud := 1;
  Result.Clouds[1].Links[0].TargetIsland := 0;
  Result.Clouds[1].Links[0].TargetSpan := '';
  Result.Clouds[1].Links[0].Scope := clsPrompt;
  Result.Clouds[1].Links[0].Support := 5;
  Result.Clouds[1].Links[0].Conflict := 0;
  Result.Clouds[1].Links[0].Trials := 5;
  Result.Clouds[1].Links[0].MinDistance := 0;
  Result.Clouds[1].Links[0].MaxDistance := 4;
  Result.Clouds[1].Links[0].Weight := 1000000;
  Result.Clouds[1].Links[0].Hard := False;

  Result.Clouds[2].Id := 3;
  Result.Clouds[2].Level := 2;
  Result.Clouds[2].Kind := ckHybrid;
  Result.Clouds[2].Sequence := 'wings';
  Result.Clouds[2].Position.Placed := False;
  Result.Clouds[2].Support := 9;
  Result.Clouds[2].DescriptionGain := 42;
  SetLength(Result.Clouds[2].Members, 2);
  Result.Clouds[2].Members[0].Span := 'wings';
  Result.Clouds[2].Members[0].IslandId := 4;
  Result.Clouds[2].Members[0].Ordinal := 0;
  Result.Clouds[2].Members[0].Support := 9;
  Result.Clouds[2].Members[0].Trials := 10;
  Result.Clouds[2].Members[0].Weight := 900000;
  Result.Clouds[2].Members[1].Span := 'wings';
  Result.Clouds[2].Members[1].IslandId := 4;
  Result.Clouds[2].Members[1].Ordinal := 1;
  Result.Clouds[2].Members[1].Support := 3;
  Result.Clouds[2].Members[1].Trials := 10;
  Result.Clouds[2].Members[1].Weight := 300000;
end;

procedure CheckArgoV4(const AScratchRoot: String);
var
  LBad: TMuseModel;
  LCloud: TMuseCloud;
  LError: String;
  LIndex: Integer;
  LIsland: TMuseIsland;
  LModel: TMuseModel;
  LReader: TArgoStore;
  LRoot: String;
begin
  LRoot := IncludeTrailingPathDelimiter(AScratchRoot) + 'argo-v4';
  LModel := Default(TMuseModel);
  LModel.Islands := MakeIslands(2);
  for LIndex := 0 to High(LModel.Islands) do
  begin
    LModel.Islands[LIndex].Flux.InFlux :=
      LModel.Islands[LIndex].Links[0].Support + 2;
    LModel.Islands[LIndex].Flux.OutFlux :=
      LModel.Islands[LIndex].Links[0].Support;
    LModel.Islands[LIndex].Flux.SinkFlux := 1;
    LModel.Islands[LIndex].Flux.LeakFlux := 1;
    LModel.Islands[LIndex].Glue.StartGlueFlux := LIndex + 1;
    LModel.Islands[LIndex].Glue.MaxSingleLeakTail := LIndex + 2;
    LModel.Islands[LIndex].NegSpace.SeenFollowers[1] := QWord(1) shl 24;
    LModel.Islands[LIndex].NegSpace.TotalExposures := 2;
    LModel.Islands[LIndex].NegSpace.EofExposures := 1;
  end;
  SetLength(LModel.Clouds, 2);
  for LIndex := 0 to High(LModel.Clouds) do
  begin
    LModel.Clouds[LIndex].Id := LIndex + 1;
    LModel.Clouds[LIndex].Level := 1;
    LModel.Clouds[LIndex].Kind := ckSequence;
    LModel.Clouds[LIndex].Sequence := LModel.Islands[LIndex].Spans[0];
    LModel.Clouds[LIndex].Support := 3;
    SetLength(LModel.Clouds[LIndex].Members, 1);
    LModel.Clouds[LIndex].Members[0].Span :=
      LModel.Islands[LIndex].Spans[0];
    LModel.Clouds[LIndex].Members[0].IslandId := LIndex + 1;
    LModel.Clouds[LIndex].Members[0].Ordinal := 0;
    LModel.Clouds[LIndex].Members[0].Support := 3;
    LModel.Clouds[LIndex].Members[0].Trials := 3;
    LModel.Clouds[LIndex].Members[0].Weight := 1000000;
    LModel.Clouds[LIndex].Flux.InFlux := 3;
    LModel.Clouds[LIndex].Flux.OutFlux := 1;
    LModel.Clouds[LIndex].Flux.SinkFlux := 1;
    LModel.Clouds[LIndex].Flux.LeakFlux := 1;
    LModel.Clouds[LIndex].CloudStop := 1;
    LModel.Clouds[LIndex].CloudCont := 1;
    LModel.Clouds[LIndex].AcceptSupport := 1;
  end;
  LModel.Clouds[0].EmptyAcceptSupport := 1;
  SetLength(LModel.Clouds[0].Links, 1);
  LModel.Clouds[0].Links[0].TargetKind := tkVacuum;
  LModel.Clouds[0].Links[0].Scope := clsPrompt;
  LModel.Clouds[0].Links[0].Support := 1;
  LModel.Clouds[0].Links[0].Trials := 1;
  LModel.Clouds[0].Links[0].Weight := 1000000;
  LModel.Clouds[0].Links[0].Hard := True;
  LModel.Clouds[0].Links[0].SinkFlux := 1;
  LModel.Clouds[0].Links[0].Pid.JointStop := 1;
  SetLength(LModel.Clouds[0].NegSpaces, 1);
  LModel.Clouds[0].NegSpaces[0].TargetIsland := 1;
  LModel.Clouds[0].NegSpaces[0].TargetSpan := LModel.Islands[0].Spans[0];
  LModel.Clouds[0].NegSpaces[0].Scope := clsPrompt;
  LModel.Clouds[0].NegSpaces[0].Mask := LModel.Islands[0].NegSpace;
  SetLength(LModel.Clouds[0].Obligations, 1);
  LModel.Clouds[0].Obligations[0].TargetCloudId := 2;
  LModel.Clouds[0].Obligations[0].Flags := 1;
  LModel.Clouds[0].Obligations[0].MaxDepth := 2;
  LModel.Clouds[0].Obligations[0].MaxDelayBytes := 12;
  LModel.Clouds[0].Obligations[0].FulfillSupport := 2;
  LModel.Clouds[0].Obligations[0].UnfulfilledConflict := 1;
  LModel.RevTotalStop := 4;
  LModel.RevTotalCont := 5;

  Check(TArgoWriter.WriteModel(LRoot, 'v4-model', 'good', LModel, LError),
    LError);
  LReader := TArgoStore.Create(LRoot, 'good', 2);
  try
    Check(LReader.OpenStatus = rsReady, LReader.LastError);
    Check((LReader.RevisionStopCount = 4) and
      (LReader.RevisionContCount = 5),
      'Argo v4 revision totals did not round trip');
    Check((LReader.ReadIsland(1, LIsland, LError) = rsReady) and
      (not LIsland.FluxLegacySynthesized) and
      (LIsland.Flux.InFlux = 4) and (LIsland.Flux.OutFlux = 2) and
      (LIsland.Glue.StartGlueFlux = 1) and
      (LIsland.NegSpace.EofExposures = 1),
      'Argo v4 island evidence did not round trip: ' + LError);
    Check((LReader.ReadCloud(1, LCloud, LError) = rsReady) and
      (LCloud.Links[0].TargetKind = tkVacuum) and
      (LCloud.Links[0].Pid.JointStop = 1) and
      (Length(LCloud.NegSpaces) = 1) and
      (Length(LCloud.Obligations) = 1) and
      (LCloud.Obligations[0].TargetCloudId = 2),
      'Argo v4 cloud evidence did not round trip: ' + LError);
    Check(LReader.FullValidation(LError) = rsReady,
      'Argo v4 full validation failed: ' + LError);
  finally
    LReader.Free;
  end;

  LBad := LModel;
  LBad.Clouds := Copy(LModel.Clouds);
  LBad.Clouds[0].AcceptSupport := 2;
  Check(not TArgoWriter.WriteModel(LRoot, 'v4-model', 'bad-accept', LBad,
    LError), 'Argo accepted cloud support greater than stop evidence');
  LBad := LModel;
  LBad.Islands := Copy(LModel.Islands);
  LBad.Islands[0].FluxLegacySynthesized := True;
  Check(not TArgoWriter.WriteModel(LRoot, 'v4-model', 'bad-legacy', LBad,
    LError), 'Argo silently discarded v4 evidence from a legacy island');
end;

procedure CheckCloudsV3(const AScratchRoot: String);
const
  COldMember: array[0..13] of Byte = (2, 0, 0, 0, Ord('c'), Ord('r'),
    1, 0, 0, 0, 0, 0, 0, 0);
  CNewMember: array[0..13] of Byte = (2, 0, 0, 0, Ord('c'), Ord('r'),
    2, 0, 0, 0, 0, 0, 0, 0);
  COldCond: array[0..20] of Byte = (2, 0, 0, 0, 3, 0, 0, 0, 4, 0, 0, 0,
    5, 0, 0, 0, Ord('w'), Ord('i'), Ord('n'), Ord('g'), Ord('s'));
  CNewCond: array[0..20] of Byte = (99, 0, 0, 0, 3, 0, 0, 0, 4, 0, 0, 0,
    5, 0, 0, 0, Ord('w'), Ord('i'), Ord('n'), Ord('g'), Ord('s'));
  COldSpanCloud: array[0..16] of Byte = (5, 0, 0, 0, Ord('w'), Ord('i'),
    Ord('n'), Ord('g'), Ord('s'), 1, 0, 0, 0, 3, 0, 0, 0);
  CNewSpanCloud: array[0..16] of Byte = (5, 0, 0, 0, Ord('w'), Ord('i'),
    Ord('n'), Ord('g'), Ord('s'), 1, 0, 0, 0, 2, 0, 0, 0);
  COldOwnedLink: array[0..20] of Byte = (2, 0, 0, 0, 3, 0, 0, 0, 4, 0, 0, 0,
    5, 0, 0, 0, Ord('w'), Ord('i'), Ord('n'), Ord('g'), Ord('s'));
  CNewUnownedLink: array[0..20] of Byte = (2, 0, 0, 0, 3, 0, 0, 0, 0, 0, 0, 0,
    5, 0, 0, 0, Ord('w'), Ord('i'), Ord('n'), Ord('g'), Ord('s'));
var
  LBadModel: TMuseModel;
  LBefore: TArgoReadStats;
  LBytes: TBytes;
  LCloud: TMuseCloud;
  LCloud2: TMuseCloud;
  LCloud3: TMuseCloud;
  LCloudIds: TCloudIds;
  LCloudLeafRef: TArgoArtifactReference;
  LCloudPackRef: TArgoArtifactReference;
  LCloudRootRef: TArgoArtifactReference;
  LError: String;
  LIndex: Integer;
  LManifestA: TBytes;
  LManifestB: TBytes;
  LManifestPath: String;
  LModel: TMuseModel;
  LNewLeafID: String;
  LNewPackID: String;
  LNewRootID: String;
  LPackLenOld: array[0..3] of Byte;
  LPackLenNew: array[0..3] of Byte;
  LReader: TArgoStore;
  LRefs: TArgoArtifactReferences;
  LRemoved: Integer;
  LRoot: String;
  LRootA: String;
  LRootB: String;
  LScaleModel: TMuseModel;
  LSpanLeafRef: TArgoArtifactReference;
  LSpanRootRef: TArgoArtifactReference;
  LStats: TArgoReadStats;
  LTotalPacks: Integer;
  LItem: TArgoArtifactReference;
  LLastLen: Cardinal;
begin
  LRoot := IncludeTrailingPathDelimiter(AScratchRoot) + 'clouds-v3';
  LRootA := IncludeTrailingPathDelimiter(LRoot) + 'v2-a';
  LRootB := IncludeTrailingPathDelimiter(LRoot) + 'v2-b';

  { 1. Island-only WriteModel(..., TMuseModel) is bit-identical to v2. }
  LModel := Default(TMuseModel);
  LModel.Islands := MakeIslands(4);
  Check(TArgoWriter.WriteModel(LRootA, 'compat', 'v2', LModel.Islands, LError),
    LError);
  Check(TArgoWriter.WriteModel(LRootB, 'compat', 'v2', LModel, LError), LError);
  LManifestA := ReadWholeFileBytes(IncludeTrailingPathDelimiter(LRootA) +
    'revisions' + DirectorySeparator + 'v2' + DirectorySeparator +
    'manifest.argo');
  LManifestB := ReadWholeFileBytes(IncludeTrailingPathDelimiter(LRootB) +
    'revisions' + DirectorySeparator + 'v2' + DirectorySeparator +
    'manifest.argo');
  Check(ArgoSha256(LManifestA) = ArgoSha256(LManifestB),
    'Empty-cloud TMuseModel write did not stay bit-identical to v2');
  LReader := TArgoStore.Create(LRootA, 'v2', 4);
  try
    Check((LReader.OpenStatus = rsReady) and
      (LReader.FormatVersion = ArgoFormatVersion) and
      (not LReader.HasClouds) and (LReader.CloudCount = 0) and
      (LReader.CloudLinkCount = 0) and (LReader.MaxCloudBytes = 0),
      'v2 backward-read cloud metadata was wrong');
    Check((LReader.FindCloudsBySpan('span-001', LCloudIds, LError) =
      rsMissing) and (Length(LCloudIds) = 0),
      'v2 FindCloudsBySpan did not return rsMissing');
    Check(LReader.ReadCloud(1, LCloud, LError) = rsMissing,
      'v2 ReadCloud did not return rsMissing');
    Check((LReader.ListCloudIds(LCloudIds, LError) = rsReady) and
      (Length(LCloudIds) = 0),
      'v2 ListCloudIds did not return empty rsReady');
    LStats := LReader.Stats;
    Check((LStats.CloudPageReads = 0) and (LStats.CloudPackReads = 0) and
      (LStats.CloudBytesRead = 0) and (LStats.DecodedClouds = 0) and
      (LStats.CloudCacheHits = 0),
      'v2 cloud queries recorded unexpected cloud I/O stats');
  finally
    LReader.Free;
  end;

  { 2. Write-time bidirectional & bounds validation. }
  LBadModel := MakeCloudFixtureModel;
  LBadModel.Clouds[0].Id := 4;
  Check(not TArgoWriter.WriteModel(LRoot, 'c-model', 'bad-id', LBadModel,
    LError), 'Writer accepted non-sequential cloud ID');

  LBadModel := MakeCloudFixtureModel;
  LBadModel.Clouds[0].Members[0].IslandId := 2;
  Check(not TArgoWriter.WriteModel(LRoot, 'c-model', 'bad-member-island',
    LBadModel, LError), 'Writer accepted cloud member on wrong island');

  LBadModel := MakeCloudFixtureModel;
  LBadModel.Clouds[0].Links[0].ConditionCloud := 9;
  Check(not TArgoWriter.WriteModel(LRoot, 'c-model', 'bad-cond', LBadModel,
    LError), 'Writer accepted out-of-range ConditionCloud');

  LBadModel := MakeCloudFixtureModel;
  LBadModel.Clouds[0].Links[0].TargetCloud := 9;
  Check(not TArgoWriter.WriteModel(LRoot, 'c-model', 'bad-target-cloud',
    LBadModel, LError), 'Writer accepted out-of-range TargetCloud');

  LBadModel := MakeCloudFixtureModel;
  LBadModel.Clouds[0].Links[0].TargetCloud := 0;
  LBadModel.Clouds[0].Links[0].TargetIsland := 0;
  Check(not TArgoWriter.WriteModel(LRoot, 'c-model', 'bad-empty-target',
    LBadModel, LError), 'Writer accepted cloud link with zero targets');

  LBadModel := MakeCloudFixtureModel;
  LBadModel.Clouds[0].Links[0].TargetSpan := 'cr';
  Check(not TArgoWriter.WriteModel(LRoot, 'c-model', 'bad-target-span',
    LBadModel, LError), 'Writer accepted unowned cloud link TargetSpan');

  LBadModel := MakeCloudFixtureModel;
  LBadModel.Clouds[0].Links[0].TargetCloud := 3;
  LBadModel.Clouds[0].Links[0].TargetIsland := 0;
  LBadModel.Clouds[0].Links[0].TargetSpan := 'not-owned-anywhere';
  Check(not TArgoWriter.WriteModel(LRoot, 'c-model', 'bad-cloud-only-span',
    LBadModel, LError) and (Pos('island', LowerCase(LError)) > 0),
    'Writer accepted cloud-only TargetCloud>0 link with nonempty TargetSpan');

  LBadModel := MakeCloudFixtureModel;
  LBadModel.Clouds[0].Members[0].Weight := 1000001;
  Check(not TArgoWriter.WriteModel(LRoot, 'c-model', 'bad-weight', LBadModel,
    LError), 'Writer accepted cloud member weight above 1e6');

  LBadModel := MakeCloudFixtureModel;
  LBadModel.Clouds[0].Links[0].MinDistance := 9;
  LBadModel.Clouds[0].Links[0].MaxDistance := 8;
  Check(not TArgoWriter.WriteModel(LRoot, 'c-model', 'bad-dist', LBadModel,
    LError), 'Writer accepted MaxDistance < MinDistance');

  { 3. Valid v3 round-trip, zero-island-open FindCloudsBySpan & separate stats. }
  LModel := MakeCloudFixtureModel;
  Check(TArgoWriter.WriteModel(LRoot, 'c-model', 'v3-good', LModel, LError),
    LError);
  LReader := TArgoStore.Create(LRoot, 'v3-good', 8);
  try
    Check((LReader.OpenStatus = rsReady) and
      (LReader.FormatVersion = ArgoCloudFormatVersion) and
      LReader.HasClouds and (LReader.CloudCount = 3) and
      (LReader.CloudLinkCount = 3) and (LReader.MaxCloudBytes = 5),
      'v3 manifest cloud metadata mismatch');
    LReader.ResetStats;
    Check(LReader.FindCloudsBySpan('cr', LCloudIds, LError) = rsReady, LError);
    Check((Length(LCloudIds) = 2) and (LCloudIds[0] = 1) and
      (LCloudIds[1] = 2), 'FindCloudsBySpan("cr") returned wrong cloud IDs');
    LStats := LReader.Stats;
    Check((LStats.PageReads = 0) and (LStats.ArtifactReads = 0) and
      (LStats.BytesRead = 0) and (LStats.DecodedIslands = 0) and
      (LStats.DecodedPages = 0) and (LStats.CacheHits = 0),
      'FindCloudsBySpan opened island artifacts or polluted island stats');
    Check((LStats.CloudPageReads = 2) and (LStats.CloudPackReads = 0) and
      (LStats.CloudBytesRead > 0) and (LStats.DecodedClouds = 0) and
      (LStats.CloudCacheHits = 0),
      'Cold FindCloudsBySpan cloud stats mismatch');
    Check(LReader.FindCloudsBySpan('cr', LCloudIds, LError) = rsReady, LError);
    Check((LReader.Stats.CloudPageReads = LStats.CloudPageReads) and
      (LReader.Stats.CloudBytesRead = LStats.CloudBytesRead) and
      (LReader.Stats.CloudCacheHits = 2) and (LReader.Stats.CacheHits = 0),
      'Warm FindCloudsBySpan did not hit cloud cache cleanly');
    Check((LReader.FindCloudsBySpan('wings', LCloudIds, LError) = rsReady) and
      (Length(LCloudIds) = 1) and (LCloudIds[0] = 3),
      'Duplicate member span did not deduplicate CloudIDs');
    Check(LReader.ReadCloud(1, LCloud, LError) = rsReady, LError);
    Check(LReader.ReadCloud(2, LCloud2, LError) = rsReady, LError);
    Check(LReader.ReadCloud(3, LCloud3, LError) = rsReady, LError);
    Check((LCloud.Id = 1) and (LCloud.Level = 1) and
      (LCloud.Kind = ckSequence) and (LCloud.Sequence = 'crane') and
      LCloud.Position.Placed and (LCloud.Position.X = -10) and
      (LCloud.Position.Y = 20) and (LCloud.Position.Z = -30) and
      (LCloud.Support = 12) and (LCloud.DescriptionGain = 345) and
      (Length(LCloud.Members) = 3) and (Length(LCloud.Links) = 2) and
      (LCloud.Links[0].ConditionCloud = 2) and
      (LCloud.Links[0].TargetCloud = 3) and
      (LCloud.Links[0].TargetIsland = 4) and
      (LCloud.Links[0].TargetSpan = 'wings') and
      (LCloud.Links[0].Scope = clsPrompt) and LCloud.Links[0].Hard and
      (LCloud.Links[1].Scope = clsHistory) and (not LCloud.Links[1].Hard),
      'Cloud 1 did not round-trip intact');
    Check((LCloud2.Id = 2) and (LCloud2.Kind = ckContext) and
      (LCloud2.Sequence = '') and (not LCloud2.Position.Placed) and
      (LCloud2.DescriptionGain = -5) and (LCloud2.Members[0].Ordinal = -1) and
      (Length(LCloud2.Links) = 1) and (LCloud2.Links[0].TargetCloud = 1) and
      (LCloud2.Links[0].TargetIsland = 0) and
      (LCloud2.Links[0].TargetSpan = ''),
      'Cloud 2 negative gain/context/cloud-only fields did not round-trip');
    Check((LCloud3.Id = 3) and (LCloud3.Level = 2) and
      (LCloud3.Kind = ckHybrid) and (LCloud3.Sequence = 'wings'),
      'Cloud 3 did not round-trip intact');
    LStats := LReader.Stats;
    Check((LStats.PageReads = 0) and (LStats.ArtifactReads = 0) and
      (LStats.BytesRead = 0) and (LStats.DecodedIslands = 0) and
      (LStats.CloudPackReads = 1) and (LStats.DecodedClouds = 3),
      'ReadCloud polluted island stats or read wrong cloud pack count');
    Check(LReader.ReadCloud(1, LCloud, LError) = rsReady, LError);
    Check((LReader.Stats.CloudCacheHits = LStats.CloudCacheHits + 1) and
      (LReader.Stats.DecodedClouds = LStats.DecodedClouds) and
      (LReader.Stats.CloudBytesRead = LStats.CloudBytesRead),
      'Warm ReadCloud re-decoded or performed I/O');
    Check((LReader.ListCloudIds(LCloudIds, LError) = rsReady) and
      (Length(LCloudIds) = 3) and (LCloudIds[0] = 1) and
      (LCloudIds[1] = 2) and (LCloudIds[2] = 3),
      'ListCloudIds returned wrong sequence');
    Check(LReader.FullValidation(LError) = rsReady,
      'Valid v3 cloud model failed FullValidation: ' + LError);
  finally
    LReader.Free;
  end;

  { 4a. Corrupt ARGOCLD1 pack rejected by FullValidation & evicted from cache. }
  Check(TArgoWriter.WriteModel(LRoot, 'c-model', 'v3-corrupt-pack',
    LModel, LError), LError);
  Check(TArgoWriter.ListRevisionObjects(LRoot, 'v3-corrupt-pack', LRefs,
    LError) = rsReady, LError);
  Check(FindObjectByMagic(LRoot, LRefs, aokIndexPage, 'ARGOCIR1',
    LCloudRootRef), 'Missing ARGOCIR1');
  Check(FindObjectByMagic(LRoot, LRefs, aokIndexPage, 'ARGOCIL1',
    LCloudLeafRef), 'Missing ARGOCIL1');
  Check(FindObjectByMagic(LRoot, LRefs, aokCloudPack, 'ARGOCLD1',
    LCloudPackRef), 'Missing ARGOCLD1');
  LBytes := ReadWholeFileBytes(IncludeTrailingPathDelimiter(LRoot) +
    'objects' + DirectorySeparator + LCloudPackRef.ObjectID + '.argo');
  SetLength(LBytes, Length(LBytes) + 1);
  LBytes[High(LBytes)] := $AA;
  LNewPackID := ArgoSha256(LBytes);
  WriteWholeFileBytes(IncludeTrailingPathDelimiter(LRoot) + 'objects' +
    DirectorySeparator + LNewPackID + '.argo', LBytes);
  LNewLeafID := RehashChildRef(LRoot, LCloudLeafRef.ObjectID,
    LCloudPackRef.ObjectID, LNewPackID, LCloudPackRef.Size, Length(LBytes));
  { Also grow entry 3 length in ARGOCIL1 by 1 so trailing byte is inside slice. }
  LBytes := ReadWholeFileBytes(IncludeTrailingPathDelimiter(LRoot) +
    'objects' + DirectorySeparator + LNewLeafID + '.argo');
  LLastLen := Cardinal(LBytes[Length(LBytes) - 4]) or
    (Cardinal(LBytes[Length(LBytes) - 3]) shl 8) or
    (Cardinal(LBytes[Length(LBytes) - 2]) shl 16) or
    (Cardinal(LBytes[Length(LBytes) - 1]) shl 24);
  LPackLenOld[0] := Byte(LLastLen);
  LPackLenOld[1] := Byte(LLastLen shr 8);
  LPackLenOld[2] := Byte(LLastLen shr 16);
  LPackLenOld[3] := Byte(LLastLen shr 24);
  Inc(LLastLen);
  LPackLenNew[0] := Byte(LLastLen);
  LPackLenNew[1] := Byte(LLastLen shr 8);
  LPackLenNew[2] := Byte(LLastLen shr 16);
  LPackLenNew[3] := Byte(LLastLen shr 24);
  Move(LPackLenNew[0], LBytes[Length(LBytes) - 4], 4);
  Check((LPackLenOld[0] <> LPackLenNew[0]) or
    (LPackLenOld[1] <> LPackLenNew[1]), 'Length increment check');
  LNewLeafID := ArgoSha256(LBytes);
  WriteWholeFileBytes(IncludeTrailingPathDelimiter(LRoot) + 'objects' +
    DirectorySeparator + LNewLeafID + '.argo', LBytes);
  LNewRootID := RehashChildRef(LRoot, LCloudRootRef.ObjectID,
    LCloudLeafRef.ObjectID, LNewLeafID, LCloudLeafRef.Size, Length(LBytes));
  LManifestPath := IncludeTrailingPathDelimiter(LRoot) + 'revisions' +
    DirectorySeparator + 'v3-corrupt-pack' + DirectorySeparator +
    'manifest.argo';
  RehashObjectRef(LManifestPath, LCloudRootRef.ObjectID, LNewRootID,
    LCloudRootRef.Size, LCloudRootRef.Size);
  LReader := TArgoStore.Create(LRoot, 'v3-corrupt-pack', 8);
  try
    Check(LReader.FullValidation(LError) = rsDamaged,
      'Corrupt trailing byte in ARGOCLD1 pack passed FullValidation');
    LBefore := LReader.Stats;
    Check((LReader.ReadCloud(3, LCloud, LError) = rsDamaged) and
      (LError <> ''), 'Corrupt cloud pack did not fail ReadCloud');
    Check(LReader.Stats.CloudPackReads = LBefore.CloudPackReads + 1,
      'FullValidation left corrupt cloud pack cached');
  finally
    LReader.Free;
  end;

  { 4b. Tampered Member.IslandId mismatch caught by FullValidation. }
  Check(TArgoWriter.WriteModel(LRoot, 'c-model', 'v3-bad-member',
    LModel, LError), LError);
  Check(TArgoWriter.ListRevisionObjects(LRoot, 'v3-bad-member', LRefs,
    LError) = rsReady, LError);
  Check(FindObjectByMagic(LRoot, LRefs, aokIndexPage, 'ARGOCIR1',
    LCloudRootRef), 'Missing ARGOCIR1');
  Check(FindObjectByMagic(LRoot, LRefs, aokIndexPage, 'ARGOCIL1',
    LCloudLeafRef), 'Missing ARGOCIL1');
  Check(FindObjectByMagic(LRoot, LRefs, aokCloudPack, 'ARGOCLD1',
    LCloudPackRef), 'Missing ARGOCLD1');
  LBytes := ReadWholeFileBytes(IncludeTrailingPathDelimiter(LRoot) +
    'objects' + DirectorySeparator + LCloudPackRef.ObjectID + '.argo');
  Check(ReplaceBytePattern(LBytes, COldMember, CNewMember),
    'Could not patch member island ID in ARGOCLD1');
  LNewPackID := ArgoSha256(LBytes);
  WriteWholeFileBytes(IncludeTrailingPathDelimiter(LRoot) + 'objects' +
    DirectorySeparator + LNewPackID + '.argo', LBytes);
  LNewLeafID := RehashChildRef(LRoot, LCloudLeafRef.ObjectID,
    LCloudPackRef.ObjectID, LNewPackID, LCloudPackRef.Size, LCloudPackRef.Size);
  LNewRootID := RehashChildRef(LRoot, LCloudRootRef.ObjectID,
    LCloudLeafRef.ObjectID, LNewLeafID, LCloudLeafRef.Size, LCloudLeafRef.Size);
  LManifestPath := IncludeTrailingPathDelimiter(LRoot) + 'revisions' +
    DirectorySeparator + 'v3-bad-member' + DirectorySeparator +
    'manifest.argo';
  RehashObjectRef(LManifestPath, LCloudRootRef.ObjectID, LNewRootID,
    LCloudRootRef.Size, LCloudRootRef.Size);
  LReader := TArgoStore.Create(LRoot, 'v3-bad-member', 4);
  try
    Check((LReader.FullValidation(LError) = rsDamaged) and
      (Pos('island', LowerCase(LError)) > 0),
      'Tampered cloud member IslandId passed FullValidation');
  finally
    LReader.Free;
  end;

  { 4c. Tampered ARGOSCL1 span-cloud leaf caught by bidirectional validation. }
  Check(TArgoWriter.WriteModel(LRoot, 'c-model', 'v3-bad-spancloud',
    LModel, LError), LError);
  Check(TArgoWriter.ListRevisionObjects(LRoot, 'v3-bad-spancloud', LRefs,
    LError) = rsReady, LError);
  Check(FindObjectByMagic(LRoot, LRefs, aokIndexPage, 'ARGOSCR1',
    LSpanRootRef), 'Missing ARGOSCR1');
  Check(FindObjectByMagic(LRoot, LRefs, aokIndexPage, 'ARGOSCL1',
    LSpanLeafRef), 'Missing ARGOSCL1');
  LBytes := ReadWholeFileBytes(IncludeTrailingPathDelimiter(LRoot) +
    'objects' + DirectorySeparator + LSpanLeafRef.ObjectID + '.argo');
  Check(ReplaceBytePattern(LBytes, COldSpanCloud, CNewSpanCloud),
    'Could not patch ARGOSCL1 cloud ID');
  LNewLeafID := ArgoSha256(LBytes);
  WriteWholeFileBytes(IncludeTrailingPathDelimiter(LRoot) + 'objects' +
    DirectorySeparator + LNewLeafID + '.argo', LBytes);
  LNewRootID := RehashChildRef(LRoot, LSpanRootRef.ObjectID,
    LSpanLeafRef.ObjectID, LNewLeafID, LSpanLeafRef.Size, LSpanLeafRef.Size);
  LManifestPath := IncludeTrailingPathDelimiter(LRoot) + 'revisions' +
    DirectorySeparator + 'v3-bad-spancloud' + DirectorySeparator +
    'manifest.argo';
  RehashObjectRef(LManifestPath, LSpanRootRef.ObjectID, LNewRootID,
    LSpanRootRef.Size, LSpanRootRef.Size);
  LReader := TArgoStore.Create(LRoot, 'v3-bad-spancloud', 4);
  try
    Check((LReader.FullValidation(LError) = rsDamaged) and
      (Pos('span cloud', LowerCase(LError)) > 0),
      'Tampered ARGOSCL1 span-cloud entry passed FullValidation');
  finally
    LReader.Free;
  end;

  { 4d. Tampered ConditionCloud > CloudCount caught by FullValidation. }
  Check(TArgoWriter.WriteModel(LRoot, 'c-model', 'v3-bad-cond',
    LModel, LError), LError);
  Check(TArgoWriter.ListRevisionObjects(LRoot, 'v3-bad-cond', LRefs,
    LError) = rsReady, LError);
  Check(FindObjectByMagic(LRoot, LRefs, aokIndexPage, 'ARGOCIR1',
    LCloudRootRef), 'Missing ARGOCIR1');
  Check(FindObjectByMagic(LRoot, LRefs, aokIndexPage, 'ARGOCIL1',
    LCloudLeafRef), 'Missing ARGOCIL1');
  Check(FindObjectByMagic(LRoot, LRefs, aokCloudPack, 'ARGOCLD1',
    LCloudPackRef), 'Missing ARGOCLD1');
  LBytes := ReadWholeFileBytes(IncludeTrailingPathDelimiter(LRoot) +
    'objects' + DirectorySeparator + LCloudPackRef.ObjectID + '.argo');
  Check(ReplaceBytePattern(LBytes, COldCond, CNewCond),
    'Could not patch ConditionCloud in ARGOCLD1');
  LNewPackID := ArgoSha256(LBytes);
  WriteWholeFileBytes(IncludeTrailingPathDelimiter(LRoot) + 'objects' +
    DirectorySeparator + LNewPackID + '.argo', LBytes);
  LNewLeafID := RehashChildRef(LRoot, LCloudLeafRef.ObjectID,
    LCloudPackRef.ObjectID, LNewPackID, LCloudPackRef.Size, LCloudPackRef.Size);
  LNewRootID := RehashChildRef(LRoot, LCloudRootRef.ObjectID,
    LCloudLeafRef.ObjectID, LNewLeafID, LCloudLeafRef.Size, LCloudLeafRef.Size);
  LManifestPath := IncludeTrailingPathDelimiter(LRoot) + 'revisions' +
    DirectorySeparator + 'v3-bad-cond' + DirectorySeparator + 'manifest.argo';
  RehashObjectRef(LManifestPath, LCloudRootRef.ObjectID, LNewRootID,
    LCloudRootRef.Size, LCloudRootRef.Size);
  LReader := TArgoStore.Create(LRoot, 'v3-bad-cond', 4);
  try
    Check(LReader.FullValidation(LError) = rsDamaged,
      'Tampered out-of-range ConditionCloud passed FullValidation');
  finally
    LReader.Free;
  end;

  { 4e. Tampered TargetIsland=0 with nonempty TargetSpan caught on Read/Full. }
  Check(TArgoWriter.WriteModel(LRoot, 'c-model', 'v3-unowned-span',
    LModel, LError), LError);
  Check(TArgoWriter.ListRevisionObjects(LRoot, 'v3-unowned-span', LRefs,
    LError) = rsReady, LError);
  Check(FindObjectByMagic(LRoot, LRefs, aokIndexPage, 'ARGOCIR1',
    LCloudRootRef), 'Missing ARGOCIR1');
  Check(FindObjectByMagic(LRoot, LRefs, aokIndexPage, 'ARGOCIL1',
    LCloudLeafRef), 'Missing ARGOCIL1');
  Check(FindObjectByMagic(LRoot, LRefs, aokCloudPack, 'ARGOCLD1',
    LCloudPackRef), 'Missing ARGOCLD1');
  LBytes := ReadWholeFileBytes(IncludeTrailingPathDelimiter(LRoot) +
    'objects' + DirectorySeparator + LCloudPackRef.ObjectID + '.argo');
  Check(ReplaceBytePattern(LBytes, COldOwnedLink, CNewUnownedLink),
    'Could not patch TargetIsland=0 with TargetSpan in ARGOCLD1');
  LNewPackID := ArgoSha256(LBytes);
  WriteWholeFileBytes(IncludeTrailingPathDelimiter(LRoot) + 'objects' +
    DirectorySeparator + LNewPackID + '.argo', LBytes);
  LNewLeafID := RehashChildRef(LRoot, LCloudLeafRef.ObjectID,
    LCloudPackRef.ObjectID, LNewPackID, LCloudPackRef.Size, LCloudPackRef.Size);
  LNewRootID := RehashChildRef(LRoot, LCloudRootRef.ObjectID,
    LCloudLeafRef.ObjectID, LNewLeafID, LCloudLeafRef.Size, LCloudLeafRef.Size);
  LManifestPath := IncludeTrailingPathDelimiter(LRoot) + 'revisions' +
    DirectorySeparator + 'v3-unowned-span' + DirectorySeparator +
    'manifest.argo';
  RehashObjectRef(LManifestPath, LCloudRootRef.ObjectID, LNewRootID,
    LCloudRootRef.Size, LCloudRootRef.Size);
  LReader := TArgoStore.Create(LRoot, 'v3-unowned-span', 4);
  try
    Check(LReader.ReadCloud(1, LCloud, LError) = rsDamaged,
      'Rehashed TargetIsland=0 + TargetSpan<>"" passed ReadCloud');
    LBefore := LReader.Stats;
    Check(LReader.FullValidation(LError) = rsDamaged,
      'Rehashed TargetIsland=0 + TargetSpan<>"" passed FullValidation');
    Check(LReader.Stats.CloudPackReads = LBefore.CloudPackReads + 1,
      'Failed TargetIsland=0 cloud pack stayed cached');
  finally
    LReader.Free;
  end;

  { 5. GC preserves retained v3 cloud objects and collects orphaned packs. }
  LRoot := IncludeTrailingPathDelimiter(AScratchRoot) + 'clouds-gc';
  Check(TArgoWriter.WriteModel(LRoot, 'gc-model', 'gc-keep', LModel, LError),
    LError);
  LModel.Clouds[0].Sequence := 'crane-unique-drop';
  Check(TArgoWriter.WriteModel(LRoot, 'gc-model', 'gc-drop', LModel, LError),
    LError);
  Check(TArgoWriter.ListRevisionObjects(LRoot, 'gc-drop', LRefs, LError) =
    rsReady, LError);
  LTotalPacks := 0;
  for LItem in LRefs do
  begin
    if LItem.Kind = aokCloudPack then
    begin
      Inc(LTotalPacks);
    end;
  end;
  Check(LTotalPacks = 1, 'ListRevisionObjects did not list aokCloudPack');
  Check(TArgoWriter.RemoveRevision(LRoot, 'gc-drop', LError), LError);
  Check(TArgoWriter.CollectUnreferencedArtifacts(LRoot, ['gc-keep'],
    LRemoved, LError) and (LRemoved >= 3),
    'GC did not collect orphaned v3 cloud pack and indexes: ' + LError);
  LReader := TArgoStore.Create(LRoot, 'gc-keep', 4);
  try
    Check(LReader.FullValidation(LError) = rsReady,
      'GC harmed retained v3 revision: ' + LError);
    Check((LReader.ReadCloud(1, LCloud, LError) = rsReady) and
      (LCloud.Sequence = 'crane'), 'Retained v3 cloud unreadable after GC');
  finally
    LReader.Free;
  end;

  { 6. Bounded cloud activation cost with 520 unrelated clouds (9 leaves). }
  LRoot := IncludeTrailingPathDelimiter(AScratchRoot) + 'clouds-scale';
  LScaleModel := Default(TMuseModel);
  SetLength(LScaleModel.Islands, 520);
  SetLength(LScaleModel.Clouds, 520);
  for LIndex := 0 to 519 do
  begin
    LScaleModel.Islands[LIndex].Id := LIndex + 1;
    SetLength(LScaleModel.Islands[LIndex].Spans, 1);
    LScaleModel.Islands[LIndex].Spans[0] :=
      RawByteString(Format('sp-%.4d', [LIndex + 1]));
    LScaleModel.Clouds[LIndex].Id := LIndex + 1;
    LScaleModel.Clouds[LIndex].Level := 1;
    LScaleModel.Clouds[LIndex].Kind := ckSequence;
    LScaleModel.Clouds[LIndex].Sequence :=
      RawByteString(Format('cloud-seq-%.4d', [LIndex + 1]));
    LScaleModel.Clouds[LIndex].Support := 2;
    LScaleModel.Clouds[LIndex].DescriptionGain := 1;
    SetLength(LScaleModel.Clouds[LIndex].Members, 1);
    LScaleModel.Clouds[LIndex].Members[0].Span :=
      LScaleModel.Islands[LIndex].Spans[0];
    LScaleModel.Clouds[LIndex].Members[0].IslandId := LIndex + 1;
    LScaleModel.Clouds[LIndex].Members[0].Ordinal := 0;
    LScaleModel.Clouds[LIndex].Members[0].Support := 2;
    LScaleModel.Clouds[LIndex].Members[0].Trials := 2;
    LScaleModel.Clouds[LIndex].Members[0].Weight := 1000000;
  end;
  Check(TArgoWriter.WriteModel(LRoot, 'scale-model', 'scale-v3', LScaleModel,
    LError), LError);
  LReader := TArgoStore.Create(LRoot, 'scale-v3', 8);
  try
    Check(LReader.OpenStatus = rsReady, LReader.LastError);
    LReader.ResetStats;
    Check((LReader.FindCloudsBySpan('sp-0520', LCloudIds, LError) = rsReady) and
      (Length(LCloudIds) = 1) and (LCloudIds[0] = 520),
      'Bounded 520-cloud span lookup failed: ' + LError);
    Check((LReader.ReadCloud(520, LCloud, LError) = rsReady) and
      (LCloud.Sequence = 'cloud-seq-0520'),
      'Bounded 520-cloud ReadCloud failed: ' + LError);
    LStats := LReader.Stats;
    Check((LStats.CloudPageReads = 4) and (LStats.CloudPackReads = 1) and
      (LStats.DecodedClouds = 1) and (LStats.PageReads = 0) and
      (LStats.ArtifactReads = 0) and (LStats.DecodedIslands = 0) and
      (LStats.BytesRead = 0),
      '520-cloud activation was not strictly bounded (opened extra pages/islands)');
    Check((LReader.FindCloudsBySpan('sp-0520', LCloudIds, LError) = rsReady) and
      (LReader.ReadCloud(520, LCloud, LError) = rsReady), LError);
    Check((LReader.Stats.CloudPageReads = LStats.CloudPageReads) and
      (LReader.Stats.CloudPackReads = LStats.CloudPackReads) and
      (LReader.Stats.CloudBytesRead = LStats.CloudBytesRead) and
      (LReader.Stats.DecodedClouds = LStats.DecodedClouds) and
      (LReader.Stats.CloudCacheHits >= 3),
      'Warm 520-cloud repeat performed extra cloud I/O');
  finally
    LReader.Free;
  end;

  { 7. Multi-page ARGOCIR1 & ARGOSCR1 root boundary and magic corruption. }
  Check(TArgoWriter.WriteModel(LRoot, 'scale-model', 'scale-bad-cidroot',
    LScaleModel, LError), LError);
  Check(TArgoWriter.ListRevisionObjects(LRoot, 'scale-bad-cidroot', LRefs,
    LError) = rsReady, LError);
  Check(FindObjectByMagic(LRoot, LRefs, aokIndexPage, 'ARGOCIR1',
    LCloudRootRef), 'Missing multi-page ARGOCIR1');
  LBytes := ReadWholeFileBytes(IncludeTrailingPathDelimiter(LRoot) +
    'objects' + DirectorySeparator + LCloudRootRef.ObjectID + '.argo');
  { Shrink first page LastID from 64 to 63 while keeping root ordered. }
  Check(LBytes[20] = 64, 'Unexpected multi-page ARGOCIR1 first LastID');
  LBytes[20] := 63;
  LNewRootID := ArgoSha256(LBytes);
  WriteWholeFileBytes(IncludeTrailingPathDelimiter(LRoot) + 'objects' +
    DirectorySeparator + LNewRootID + '.argo', LBytes);
  LManifestPath := IncludeTrailingPathDelimiter(LRoot) + 'revisions' +
    DirectorySeparator + 'scale-bad-cidroot' + DirectorySeparator +
    'manifest.argo';
  RehashObjectRef(LManifestPath, LCloudRootRef.ObjectID, LNewRootID,
    LCloudRootRef.Size, LCloudRootRef.Size);
  LReader := TArgoStore.Create(LRoot, 'scale-bad-cidroot', 4);
  try
    Check((LReader.OpenStatus = rsReady) and
      (LReader.FullValidation(LError) = rsDamaged),
      'Multi-page ARGOCIR1 boundary corruption passed FullValidation');
  finally
    LReader.Free;
  end;

  Check(TArgoWriter.WriteModel(LRoot, 'scale-model', 'scale-bad-scmagic',
    LScaleModel, LError), LError);
  Check(TArgoWriter.ListRevisionObjects(LRoot, 'scale-bad-scmagic', LRefs,
    LError) = rsReady, LError);
  Check(FindObjectByMagic(LRoot, LRefs, aokIndexPage, 'ARGOSCR1',
    LSpanRootRef), 'Missing multi-page ARGOSCR1');
  LBytes := ReadWholeFileBytes(IncludeTrailingPathDelimiter(LRoot) +
    'objects' + DirectorySeparator + LSpanRootRef.ObjectID + '.argo');
  LBytes[0] := Ord('X');
  LNewRootID := ArgoSha256(LBytes);
  WriteWholeFileBytes(IncludeTrailingPathDelimiter(LRoot) + 'objects' +
    DirectorySeparator + LNewRootID + '.argo', LBytes);
  LManifestPath := IncludeTrailingPathDelimiter(LRoot) + 'revisions' +
    DirectorySeparator + 'scale-bad-scmagic' + DirectorySeparator +
    'manifest.argo';
  RehashObjectRef(LManifestPath, LSpanRootRef.ObjectID, LNewRootID,
    LSpanRootRef.Size, LSpanRootRef.Size);
  LReader := TArgoStore.Create(LRoot, 'scale-bad-scmagic', 4);
  try
    Check((LReader.OpenStatus = rsReady) and
      (LReader.FindCloudsBySpan('sp-0520', LCloudIds, LError) = rsDamaged) and
      (LReader.FullValidation(LError) = rsDamaged),
      'Wrong-magic multi-page ARGOSCR1 was accepted');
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
  CheckTargetOwnership(LScratchRoot);
  CheckPinHardeningAndRecovery(LScratchRoot);
  CheckManifestCapAndCorruptPackCache(LScratchRoot);
  CheckMultiThreadStoreCache(LScratchRoot);
  CheckArgoV4(LScratchRoot);
  CheckCloudsV3(LScratchRoot);
  WriteLn('PASS Argo local storage');
end.
