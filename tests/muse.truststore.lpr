(*
Copyright (c) 2026 mr-highball
SPDX-License-Identifier: LicenseRef-Muse-NC-1.0
Muse - noncommercial research and use with attribution.
Commercial use requires written permission. See LICENSE and NOTICE.md.
*)
program MuseTrustStore;

{$mode delphi}
{$H+}

uses
  {$IFDEF UNIX}
  cthreads,
  {$ENDIF}
  Classes,
  SysUtils,
  muse.trust,
  muse.trust.store;

type
  TBadTrustGraph = class(TInterfacedObject, ITrustGraph)
  private
    FEdges: TTrustEdges;
  public
    constructor Create(const AEdges: TTrustEdges);
    function ModelId: String;
    function Revision: String;
    function EdgeCount: Integer;
    function EdgeAt(const AIndex: Integer): TTrustEdge;
    function Find(const AKind: TTrustKind; const AId: Cardinal;
      const AProvider: String; out AEdge: TTrustEdge): Boolean;
  end;

  TTrustReaderThread = class(TThread)
  private
    FGraph: ITrustGraph;
    FFailure: String;
  protected
    procedure Execute; override;
  public
    constructor Create(const AGraph: ITrustGraph);
    property Failure: String read FFailure;
  end;

var
  GSink: Int64;

procedure Check(const ACondition: Boolean; const AMessage: String);
begin
  if not ACondition then
  begin
    raise Exception.Create(AMessage);
  end;
end;

constructor TBadTrustGraph.Create(const AEdges: TTrustEdges);
begin
  inherited Create;
  FEdges := Copy(AEdges);
end;

function TBadTrustGraph.ModelId: String;
begin
  Result := 'model';
end;

function TBadTrustGraph.Revision: String;
begin
  Result := 'revision';
end;

function TBadTrustGraph.EdgeCount: Integer;
begin
  Result := Length(FEdges);
end;

function TBadTrustGraph.EdgeAt(const AIndex: Integer): TTrustEdge;
begin
  Result := FEdges[AIndex];
end;

function TBadTrustGraph.Find(const AKind: TTrustKind; const AId: Cardinal;
  const AProvider: String; out AEdge: TTrustEdge): Boolean;
begin
  AEdge := Default(TTrustEdge);
  Result := False;
end;

constructor TTrustReaderThread.Create(const AGraph: ITrustGraph);
begin
  inherited Create(True);
  FreeOnTerminate := False;
  FGraph := AGraph;
end;

procedure TTrustReaderThread.Execute;
var
  LEdge: TTrustEdge;
  LFound: TTrustEdge;
  LIndex: Integer;
begin
  try
    for LIndex := 0 to 999 do
    begin
      LEdge := FGraph.EdgeAt((LIndex * 67) mod FGraph.EdgeCount);
      if not FGraph.Find(LEdge.Kind, LEdge.Id, LEdge.Provider, LFound) or
        (LFound.Trials <> LEdge.Trials) then
      begin
        raise Exception.Create('Concurrent trust lookup mismatch');
      end;
    end;
  except
    on LException: Exception do
    begin
      FFailure := LException.Message;
    end;
  end;
end;

function Edge(const AKind: TTrustKind; const AId: Cardinal;
  const AProvider: String; const ATrials, ALoss: Int64;
  const AMinSpan: Cardinal = 0): TTrustEdge;
begin
  Result := Default(TTrustEdge);
  Result.Kind := AKind;
  Result.Id := AId;
  Result.Provider := AProvider;
  Result.MinSpan := AMinSpan;
  Result.Trials := ATrials;
  Result.Loss := ALoss;
end;

function ReadFileBytes(const APath: String): TBytes;
var
  LFile: TFileStream;
begin
  Result := nil;
  LFile := TFileStream.Create(APath, fmOpenRead or fmShareDenyWrite);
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

procedure WriteFileBytes(const APath: String; const ABytes: TBytes);
var
  LFile: TFileStream;
begin
  LFile := TFileStream.Create(APath, fmCreate);
  try
    if Length(ABytes) > 0 then
    begin
      LFile.WriteBuffer(ABytes[0], Length(ABytes));
    end;
  finally
    LFile.Free;
  end;
end;

procedure ExpectFailure(const AAction: TProcedure; const ALabel: String);
var
  LFailed: Boolean;
begin
  LFailed := False;
  try
    AAction;
  except
    on Exception do
    begin
      LFailed := True;
    end;
  end;
  Check(LFailed, ALabel + ' was accepted');
end;

procedure TestStore(const ARoot: String);
var
  LBad: ITrustGraph;
  LBounded: ITrustGraph;
  LBytes: TBytes;
  LCopy: TBytes;
  LEdge: TTrustEdge;
  LEdges: TTrustEdges;
  LEmpty: ITrustGraph;
  LFound: TTrustEdge;
  LGraph: ITrustGraph;
  LOpened: ITrustGraph;
  LPath: String;
  LPath2: String;
  LStats: TTrustStoreStats;
  LThreads: array[0..3] of TTrustReaderThread;
  LIndex: Integer;

  procedure OpenBadHeader;
  var
    LBroken: ITrustGraph;
  begin
    LBroken := OpenTrustGraph(LPath2);
    GSink := LBroken.EdgeCount;
  end;

  procedure ReadBadPage;
  var
    LBroken: ITrustGraph;
    LIgnored: TTrustEdge;
  begin
    LBroken := OpenTrustGraph(LPath2);
    LIgnored := LBroken.EdgeAt(LBroken.EdgeCount - 1);
    GSink := LIgnored.Trials;
  end;

  procedure SaveOverExisting;
  begin
    SaveTrustGraph(LPath, LGraph);
  end;

  procedure SaveBadGraph;
  begin
    SaveTrustGraph(LPath2, LBad);
  end;

  procedure OpenZeroCache;
  var
    LInvalid: ITrustGraph;
  begin
    LInvalid := OpenTrustGraph(LPath, 0);
    GSink := LInvalid.EdgeCount;
  end;

begin
  ForceDirectories(ARoot);
  LPath := IncludeTrailingPathDelimiter(ARoot) + 'trust-a.bin';
  LPath2 := IncludeTrailingPathDelimiter(ARoot) + 'trust-b.bin';
  SetLength(LEdges, 202);
  LEdges[0] := Edge(trGlobal, 0, 'bia', 20, 4000000);
  LEdges[1] := Edge(trGlobal, 0, TrustCoverage, 20, 1000000);
  for LIndex := 2 to High(LEdges) - 1 do
  begin
    LEdges[LIndex] := Edge(trIsland, Cardinal(High(LEdges) - LIndex + 1),
      'provider-' + Format('%.4d', [LIndex]), 10 + LIndex,
      Int64(LIndex) * 1000);
  end;
  LEdges[High(LEdges)] := Edge(trHistoryCloud, 900,
    'binary' + #0 + #255, 7, 3, 17);
  LGraph := CreateTrustGraph('model-' + #0 + 'bytes', 'revision-7', LEdges);
  SaveTrustGraph(LPath, LGraph);
  SaveTrustGraph(LPath2, LGraph);
  LBytes := ReadFileBytes(LPath);
  LCopy := ReadFileBytes(LPath2);
  Check(Length(LBytes) = Length(LCopy), 'deterministic trust size mismatch');
  Check(CompareByte(LBytes[0], LCopy[0], Length(LBytes)) = 0,
    'deterministic trust bytes mismatch');

  LOpened := OpenTrustGraph(LPath);
  Check(LOpened.ModelId = LGraph.ModelId, 'stored model ID mismatch');
  Check(LOpened.Revision = LGraph.Revision, 'stored revision mismatch');
  Check(LOpened.EdgeCount = LGraph.EdgeCount, 'stored edge count mismatch');
  LStats := TrustStoreStats(LOpened);
  Check(LStats.PageReads = 0, 'open eagerly read trust pages');
  LEdge := LOpened.EdgeAt(0);
  Check(CompareTrustEdges(LEdge, LGraph.EdgeAt(0)) = 0,
    'first stored edge mismatch');
  LStats := TrustStoreStats(LOpened);
  Check(LStats.PageReads = 1, 'first edge did not read one page');
  LEdge := LOpened.EdgeAt(1);
  LStats := TrustStoreStats(LOpened);
  Check((LStats.PageReads = 1) and (LStats.CacheHits > 0),
    'page cache did not serve adjacent edge');
  LEdge := LOpened.EdgeAt(130);
  LStats := TrustStoreStats(LOpened);
  Check(LStats.PageReads = 2, 'distant edge page read mismatch');
  Check(LOpened.Find(LEdge.Kind, LEdge.Id, LEdge.Provider, LFound),
    'find missed stored edge');
  Check(not LOpened.Find(trCloud, 999999, 'missing', LEdge),
    'find returned absent edge');
  Check(LOpened.Find(trHistoryCloud, 900, 'binary' + #0 + #255, LEdge),
    'binary provider did not round trip');
  Check(LEdge.MinSpan = 17, 'minimum span metadata did not round trip');
  for LIndex := 0 to High(LThreads) do
  begin
    LThreads[LIndex] := TTrustReaderThread.Create(LOpened);
    LThreads[LIndex].Start;
  end;
  for LIndex := 0 to High(LThreads) do
  begin
    LThreads[LIndex].WaitFor;
    Check(LThreads[LIndex].Failure = '', LThreads[LIndex].Failure);
    LThreads[LIndex].Free;
  end;
  LStats := TrustStoreStats(LOpened);
  Check(LStats.CachedPages <= TrustStoreCachePages, 'cache exceeded page bound');

  LBounded := OpenTrustGraph(LPath, 2);
  LStats := TrustStoreStats(LBounded);
  Check((LStats.PageReads = 0) and (LStats.CachedPages = 0),
    'bounded cache eagerly read trust pages');
  LEdge := LBounded.EdgeAt(0);
  Check(CompareTrustEdges(LEdge, LGraph.EdgeAt(0)) = 0,
    'bounded cache page 0 mismatch');
  LEdge := LBounded.EdgeAt(TrustStorePageEntries);
  Check(CompareTrustEdges(LEdge, LGraph.EdgeAt(TrustStorePageEntries)) = 0,
    'bounded cache page 1 mismatch');
  LStats := TrustStoreStats(LBounded);
  Check((LStats.PageReads = 2) and (LStats.CachedPages = 2),
    'bounded cache did not populate 2 pages');
  LEdge := LBounded.EdgeAt(1);
  LStats := TrustStoreStats(LBounded);
  Check((LStats.PageReads = 2) and (LStats.CacheHits = 1),
    'bounded cache did not hit page 0');
  LEdge := LBounded.EdgeAt(TrustStorePageEntries * 2);
  Check(CompareTrustEdges(LEdge,
    LGraph.EdgeAt(TrustStorePageEntries * 2)) = 0,
    'bounded cache page 2 mismatch');
  LStats := TrustStoreStats(LBounded);
  Check((LStats.PageReads = 3) and (LStats.CachedPages = 2),
    'bounded cache exceeded 2-page eviction bound');
  LEdge := LBounded.EdgeAt(2);
  LStats := TrustStoreStats(LBounded);
  Check((LStats.PageReads = 3) and (LStats.CacheHits = 2),
    'bounded cache evicted MRU page 0 instead of LRU page 1');
  LEdge := LBounded.EdgeAt(TrustStorePageEntries + 1);
  Check(CompareTrustEdges(LEdge,
    LGraph.EdgeAt(TrustStorePageEntries + 1)) = 0,
    'bounded cache reloaded page 1 mismatch');
  LStats := TrustStoreStats(LBounded);
  Check((LStats.PageReads = 4) and (LStats.CachedPages = 2),
    'bounded cache did not evict LRU page 1');
  LBounded := nil;
  ExpectFailure(@OpenZeroCache, 'zero-page trust cache');

  ExpectFailure(@SaveOverExisting, 'existing trust path overwrite');
  LCopy := ReadFileBytes(LPath);
  Check(CompareByte(LBytes[0], LCopy[0], Length(LBytes)) = 0,
    'existing trust file changed after rejected overwrite');

  LCopy := Copy(LBytes);
  LCopy[20] := LCopy[20] xor $80;
  WriteFileBytes(LPath2, LCopy);
  ExpectFailure(@OpenBadHeader, 'damaged trust header');
  WriteFileBytes(LPath2, LBytes);
  LCopy := Copy(LBytes);
  LCopy[High(LCopy)] := LCopy[High(LCopy)] xor $80;
  WriteFileBytes(LPath2, LCopy);
  ExpectFailure(@ReadBadPage, 'damaged trust page');
  SetLength(LCopy, 12);
  WriteFileBytes(LPath2, LCopy);
  ExpectFailure(@OpenBadHeader, 'truncated trust graph');

  SetLength(LEdges, 2);
  LEdges[0] := Edge(trIsland, 2, 'z', 1, 0);
  LEdges[1] := Edge(trIsland, 1, 'a', 1, 0);
  LBad := TBadTrustGraph.Create(LEdges);
  if FileExists(LPath2) then
  begin
    SysUtils.DeleteFile(LPath2);
  end;
  ExpectFailure(@SaveBadGraph, 'unsorted trust graph');

  LEmpty := CreateTrustGraph('empty-model', 'empty-revision', nil);
  SaveTrustGraph(LPath2, LEmpty);
  LEmpty := OpenTrustGraph(LPath2);
  Check((LEmpty.EdgeCount = 0) and
    (TrustStoreStats(LEmpty).PageReads = 0), 'empty trust graph mismatch');
  Check(GSink >= 0, 'corruption probe sink mismatch');
  WriteLn('TRUST pages=', (LGraph.EdgeCount + TrustStorePageEntries - 1) div
    TrustStorePageEntries, ' bytes=', Length(LBytes));
end;

var
  LRoot: String;
begin
  if ParamCount <> 1 then
  begin
    WriteLn(StdErr, 'Usage: muse.truststore <private-output-directory>');
    Halt(2);
  end;
  LRoot := ExpandFileName(ParamStr(1));
  TestStore(LRoot);
  WriteLn('PASS Muse disk-backed trust graph store');
end.
