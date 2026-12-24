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
  LAuditText: TStringList;
  LChurnA: TPinChurnThread;
  LChurnB: TPinChurnThread;
  LEnumRoot: String;
  LError: String;
  LIndex: Integer;
  LIslands: TMuseIslands;
  LLocked: TFileStream;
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
  Check(TArgoWriter.RecoverOrphanPin(LRoot, LToken2, 'operator',
    'confirmed dead reader', LRecovered, LError) and LRecovered, LError);
  Check(TArgoWriter.ListPinRecords(LRoot, LPinRecords, LError) and
    (Length(LPinRecords) = 0), 'Recovered orphan pin still present');
  LAuditText := TStringList.Create;
  try
    LAuditText.LoadFromFile(NativePath(IncludeTrailingPathDelimiter(LRoot) +
      'pins' + DirectorySeparator + 'recovery.audit'));
    Check((LAuditText.Count = 1) and
      (Pos('|operator|' + LToken2 + '|v1|confirmed dead reader',
      LAuditText[0]) > 0), 'Orphan recovery audit entry was not recorded');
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
  WriteLn('PASS Argo local storage');
end.
