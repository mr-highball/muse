(*
Copyright (c) 2026 mr-highball
SPDX-License-Identifier: LicenseRef-Muse-NC-1.0
Muse - noncommercial research and use with attribution.
Commercial use requires written permission. See LICENSE and NOTICE.md.
*)
unit muse.trust.store;

{$mode delphi}
{$H+}

interface

uses
  muse.trust;

const
  TrustStorePageEntries = 64;
  TrustStoreCachePages = 1024;

type
  TTrustStoreStats = record
    PageReads: QWord;
    CacheHits: QWord;
    CachedPages: Integer;
  end;

procedure SaveTrustGraph(const APath: String; const AGraph: ITrustGraph);
function OpenTrustGraph(const APath: String): ITrustGraph; overload;
function OpenTrustGraph(const APath: String;
  const ACachePages: Integer): ITrustGraph; overload;
function TrustStoreStats(const AGraph: ITrustGraph): TTrustStoreStats;

implementation

uses
  Classes,
  Math,
  SyncObjs,
  SysUtils,
  argo.hash,
  {$IFDEF MSWINDOWS}
  Windows;
  {$ELSE}
  BaseUnix;
  {$ENDIF}

const
  CHeaderMagic: RawByteString = 'MTRUST01';
  CPageMagic: RawByteString = 'MTRPAGE1';
  CFormatVersion = 2;
  CChecksumBytes = 64;
  CPrefixBytes = 8 + 4 + 4 + CChecksumBytes;
  CMaximumHeaderBytes = 8 * 1024 * 1024;
  CMaximumPageBytes = 1024 * 1024;

type
  TTrustPageDescriptor = record
    Offset: Int64;
    Size: Cardinal;
    Count: Cardinal;
    FirstIndex: Integer;
    First: TTrustEdge;
    Last: TTrustEdge;
    Checksum: String;
  end;
  TTrustPageDescriptors = array of TTrustPageDescriptor;

  TTrustCachedPage = record
    PageIndex: Integer;
    Tick: QWord;
    Edges: TTrustEdges;
  end;

  ITrustStoreDiagnostics = interface(IInterface)
    ['{B89DA925-110F-4183-886A-90D4E04DF2B4}']
    function StoreStats: TTrustStoreStats;
  end;

  TStoredTrustGraph = class(TInterfacedObject, ITrustGraph,
    ITrustStoreDiagnostics)
  private
    FStream: TFileStream;
    FModelId: String;
    FRevision: String;
    FEdgeCount: Integer;
    FPages: TTrustPageDescriptors;
    FPageSlot: array of Integer;
    FCache: array of TTrustCachedPage;
    FLock: SyncObjs.TCriticalSection;
    FTick: QWord;
    FStats: TTrustStoreStats;
    function PageForIndex(const AIndex: Integer): Integer;
    function PageForKey(const AEdge: TTrustEdge): Integer;
    function LoadPage(const APage: Integer): TTrustEdges;
    function StoreStats: TTrustStoreStats;
  public
    constructor Create(const APath: String;
      const ACachePages: Integer = TrustStoreCachePages);
    destructor Destroy; override;
    function ModelId: String;
    function Revision: String;
    function EdgeCount: Integer;
    function EdgeAt(const AIndex: Integer): TTrustEdge;
    function Find(const AKind: TTrustKind; const AId: Cardinal;
      const AProvider: String; out AEdge: TTrustEdge): Boolean;
  end;

procedure PutU8(const AStream: TStream; const AValue: Byte);
begin
  AStream.WriteBuffer(AValue, SizeOf(AValue));
end;

procedure PutU16(const AStream: TStream; const AValue: Word);
begin
  PutU8(AStream, Byte(AValue));
  PutU8(AStream, Byte(AValue shr 8));
end;

procedure PutU32(const AStream: TStream; const AValue: Cardinal);
begin
  PutU16(AStream, Word(AValue));
  PutU16(AStream, Word(AValue shr 16));
end;

procedure PutU64(const AStream: TStream; const AValue: QWord);
var
  LIndex: Integer;
begin
  for LIndex := 0 to 7 do
  begin
    PutU8(AStream, Byte(AValue shr (LIndex * 8)));
  end;
end;

procedure PutRaw(const AStream: TStream; const AValue: RawByteString;
  const AMaximum: Integer);
begin
  if Length(AValue) > AMaximum then
  begin
    raise EWriteError.Create('Trust string exceeds its size limit');
  end;
  PutU16(AStream, Word(Length(AValue)));
  if AValue <> '' then
  begin
    AStream.WriteBuffer(AValue[1], Length(AValue));
  end;
end;

procedure PutFixed(const AStream: TStream; const AValue: RawByteString;
  const ALength: Integer);
begin
  if Length(AValue) <> ALength then
  begin
    raise EWriteError.Create('Invalid fixed trust field');
  end;
  AStream.WriteBuffer(AValue[1], ALength);
end;

function GetU8(const AStream: TStream): Byte;
begin
  AStream.ReadBuffer(Result, SizeOf(Result));
end;

function GetU16(const AStream: TStream): Word;
var
  LBytes: array[0..1] of Byte;
begin
  AStream.ReadBuffer(LBytes, SizeOf(LBytes));
  Result := Word(LBytes[0]) or (Word(LBytes[1]) shl 8);
end;

function GetU32(const AStream: TStream): Cardinal;
var
  LBytes: array[0..3] of Byte;
begin
  AStream.ReadBuffer(LBytes, SizeOf(LBytes));
  Result := Cardinal(LBytes[0]) or (Cardinal(LBytes[1]) shl 8) or
    (Cardinal(LBytes[2]) shl 16) or (Cardinal(LBytes[3]) shl 24);
end;

function GetU64(const AStream: TStream): QWord;
var
  LIndex: Integer;
  LBytes: array[0..7] of Byte;
begin
  AStream.ReadBuffer(LBytes, SizeOf(LBytes));
  Result := 0;
  for LIndex := 0 to 7 do
  begin
    Result := Result or (QWord(LBytes[LIndex]) shl (LIndex * 8));
  end;
end;

function GetRaw(const AStream: TStream; const AMaximum: Integer): RawByteString;
var
  LLength: Integer;
begin
  LLength := GetU16(AStream);
  if LLength > AMaximum then
  begin
    raise EReadError.Create('Trust string exceeds its size limit');
  end;
  SetLength(Result, LLength);
  if LLength > 0 then
  begin
    AStream.ReadBuffer(Result[1], LLength);
  end;
end;

function GetFixed(const AStream: TStream; const ALength: Integer): RawByteString;
begin
  SetLength(Result, ALength);
  if ALength > 0 then
  begin
    AStream.ReadBuffer(Result[1], ALength);
  end;
end;

function StreamBytes(const AStream: TMemoryStream): TBytes;
begin
  Result := nil;
  SetLength(Result, AStream.Size);
  if AStream.Size > 0 then
  begin
    Move(AStream.Memory^, Result[0], AStream.Size);
  end;
end;

procedure PutKey(const AStream: TStream; const AEdge: TTrustEdge);
begin
  PutU8(AStream, Ord(AEdge.Kind));
  PutU32(AStream, AEdge.Id);
  PutRaw(AStream, RawByteString(AEdge.Provider), MaximumTrustName);
end;

function GetKey(const AStream: TStream): TTrustEdge;
var
  LKind: Byte;
begin
  Result := Default(TTrustEdge);
  LKind := GetU8(AStream);
  if LKind > Ord(High(TTrustKind)) then
  begin
    raise EReadError.Create('Invalid trust kind');
  end;
  Result.Kind := TTrustKind(LKind);
  Result.Id := GetU32(AStream);
  Result.Provider := String(GetRaw(AStream, MaximumTrustName));
end;

procedure PutEdge(const AStream: TStream; const AEdge: TTrustEdge);
begin
  PutKey(AStream, AEdge);
  PutU32(AStream, AEdge.MinSpan);
  PutU64(AStream, QWord(AEdge.Trials));
  PutU64(AStream, QWord(AEdge.Loss));
end;

function GetEdge(const AStream: TStream): TTrustEdge;
var
  LLoss: QWord;
  LTrials: QWord;
begin
  Result := GetKey(AStream);
  Result.MinSpan := GetU32(AStream);
  LTrials := GetU64(AStream);
  LLoss := GetU64(AStream);
  if (LTrials > QWord(High(Int64))) or (LLoss > QWord(High(Int64))) then
  begin
    raise EReadError.Create('Trust statistics exceed their size limit');
  end;
  Result.Trials := Int64(LTrials);
  Result.Loss := Int64(LLoss);
  if not ValidTrustEdge(Result) then
  begin
    raise EReadError.Create('Invalid trust edge');
  end;
end;

function ValidKey(const AEdge: TTrustEdge): Boolean;
begin
  Result := ((AEdge.Kind = trGlobal) = (AEdge.Id = 0)) and
    (Length(AEdge.Provider) > 0) and
    (Length(AEdge.Provider) <= MaximumTrustName);
end;

function EncodePage(const AGraph: ITrustGraph; const AFirst,
  ACount: Integer): TBytes;
var
  LIndex: Integer;
  LStream: TMemoryStream;
begin
  LStream := TMemoryStream.Create;
  try
    PutFixed(LStream, CPageMagic, 8);
    PutU32(LStream, CFormatVersion);
    PutU32(LStream, ACount);
    for LIndex := 0 to ACount - 1 do
    begin
      PutEdge(LStream, AGraph.EdgeAt(AFirst + LIndex));
    end;
    Result := StreamBytes(LStream);
  finally
    LStream.Free;
  end;
end;

function EncodeHeader(const AGraph: ITrustGraph;
  const APages: TTrustPageDescriptors): TBytes;
var
  LPage: TTrustPageDescriptor;
  LStream: TMemoryStream;
begin
  LStream := TMemoryStream.Create;
  try
    PutRaw(LStream, RawByteString(AGraph.ModelId), 1024);
    PutRaw(LStream, RawByteString(AGraph.Revision), 1024);
    PutU32(LStream, AGraph.EdgeCount);
    PutU32(LStream, Length(APages));
    for LPage in APages do
    begin
      PutU64(LStream, QWord(LPage.Offset));
      PutU32(LStream, LPage.Size);
      PutU32(LStream, LPage.Count);
      PutKey(LStream, LPage.First);
      PutKey(LStream, LPage.Last);
      PutFixed(LStream, RawByteString(LPage.Checksum), CChecksumBytes);
    end;
    Result := StreamBytes(LStream);
  finally
    LStream.Free;
  end;
end;

procedure CheckGraph(const AGraph: ITrustGraph);
var
  LCurrent: TTrustEdge;
  LIndex: Integer;
  LPrevious: TTrustEdge;
begin
  if AGraph = nil then
  begin
    raise EArgumentNilException.Create('Trust graph is required');
  end;
  if (AGraph.ModelId = '') or (Length(RawByteString(AGraph.ModelId)) > 1024) or
    (AGraph.Revision = '') or
    (Length(RawByteString(AGraph.Revision)) > 1024) or
    (AGraph.EdgeCount < 0) or (AGraph.EdgeCount > MaximumTrustEdges) then
  begin
    raise EWriteError.Create('Invalid trust graph identity or size');
  end;
  LPrevious := Default(TTrustEdge);
  for LIndex := 0 to AGraph.EdgeCount - 1 do
  begin
    LCurrent := AGraph.EdgeAt(LIndex);
    if not ValidTrustEdge(LCurrent) then
    begin
      raise EWriteError.Create('Invalid trust edge');
    end;
    if (LIndex > 0) and (CompareTrustEdges(LPrevious, LCurrent) >= 0) then
    begin
      raise EWriteError.Create('Trust edges are not strictly sorted');
    end;
    LPrevious := LCurrent;
  end;
end;

procedure SaveTrustGraph(const APath: String; const AGraph: ITrustGraph);
var
  LBytes: TBytes;
  LChecksum: String;
  LDirectory: TTrustPageDescriptors;
  LFile: TFileStream;
  LFirst: Integer;
  LGuid: TGuid;
  LHeader: TBytes;
  LPage: Integer;
  LPageCount: Integer;
  LPayloadOffset: Int64;
  LTemp: String;
begin
  if (APath = '') or FileExists(APath) or DirectoryExists(APath) then
  begin
    raise EWriteError.Create('Trust path must be new');
  end;
  CheckGraph(AGraph);
  LPageCount := (AGraph.EdgeCount + TrustStorePageEntries - 1) div
    TrustStorePageEntries;
  SetLength(LDirectory, LPageCount);
  LFirst := 0;
  for LPage := 0 to LPageCount - 1 do
  begin
    LDirectory[LPage].FirstIndex := LFirst;
    LDirectory[LPage].Count := Min(TrustStorePageEntries,
      AGraph.EdgeCount - LFirst);
    LDirectory[LPage].First := AGraph.EdgeAt(LFirst);
    LDirectory[LPage].Last := AGraph.EdgeAt(
      LFirst + Integer(LDirectory[LPage].Count) - 1);
    LBytes := EncodePage(AGraph, LFirst, LDirectory[LPage].Count);
    LDirectory[LPage].Size := Length(LBytes);
    LDirectory[LPage].Checksum := ArgoSha256(LBytes);
    Inc(LFirst, LDirectory[LPage].Count);
  end;
  { Header length is stable after offsets are filled because every offset has
    a fixed-width encoding. }
  LHeader := EncodeHeader(AGraph, LDirectory);
  LPayloadOffset := CPrefixBytes + Length(LHeader);
  for LPage := 0 to High(LDirectory) do
  begin
    LDirectory[LPage].Offset := LPayloadOffset;
    Inc(LPayloadOffset, LDirectory[LPage].Size);
  end;
  LHeader := EncodeHeader(AGraph, LDirectory);
  if Length(LHeader) > CMaximumHeaderBytes then
  begin
    raise EWriteError.Create('Trust header exceeds its size limit');
  end;
  LChecksum := ArgoSha256(LHeader);
  if not ForceDirectories(ExtractFileDir(ExpandFileName(APath))) then
  begin
    raise EWriteError.Create('Could not create trust directory');
  end;
  CreateGUID(LGuid);
  LTemp := APath + '.tmp-' + GUIDToString(LGuid);
  try
    LFile := TFileStream.Create(LTemp, fmCreate);
    try
      PutFixed(LFile, CHeaderMagic, 8);
      PutU32(LFile, CFormatVersion);
      PutU32(LFile, Length(LHeader));
      PutFixed(LFile, RawByteString(LChecksum), CChecksumBytes);
      if Length(LHeader) > 0 then
      begin
        LFile.WriteBuffer(LHeader[0], Length(LHeader));
      end;
      LFirst := 0;
      for LPage := 0 to High(LDirectory) do
      begin
        LBytes := EncodePage(AGraph, LFirst, LDirectory[LPage].Count);
        if (Length(LBytes) <> LDirectory[LPage].Size) or
          (ArgoSha256(LBytes) <> LDirectory[LPage].Checksum) then
        begin
          raise EWriteError.Create('Trust graph changed while saving');
        end;
        if Length(LBytes) > 0 then
        begin
          LFile.WriteBuffer(LBytes[0], Length(LBytes));
        end;
        Inc(LFirst, LDirectory[LPage].Count);
      end;
      if not FileFlush(LFile.Handle) then
      begin
        raise EWriteError.Create('Could not flush trust graph');
      end;
    finally
      LFile.Free;
    end;
    {$IFDEF MSWINDOWS}
    if FileExists(APath) or DirectoryExists(APath) or
      (not MoveFileExW(PWideChar(UnicodeString(LTemp)),
      PWideChar(UnicodeString(APath)), MOVEFILE_WRITE_THROUGH)) then
    {$ELSE}
    if FileExists(APath) or DirectoryExists(APath) or
      (fpLink(PAnsiChar(AnsiString(LTemp)),
      PAnsiChar(AnsiString(APath))) <> 0) then
    {$ENDIF}
    begin
      raise EWriteError.Create('Could not publish new trust graph');
    end;
    {$IFNDEF MSWINDOWS}
    fpUnlink(PAnsiChar(AnsiString(LTemp)));
    {$ENDIF}
    LTemp := '';
  finally
    if (LTemp <> '') and FileExists(LTemp) then
    begin
      SysUtils.DeleteFile(LTemp);
    end;
  end;
end;

constructor TStoredTrustGraph.Create(const APath: String;
  const ACachePages: Integer);
var
  LBytes: TBytes;
  LChecksum: String;
  LExpectedOffset: Int64;
  LHeaderLength: Cardinal;
  LIndex: Integer;
  LPageCount: Cardinal;
  LTotalCount: Integer;
  LStream: TMemoryStream;
begin
  inherited Create;
  if ACachePages < 1 then
  begin
    raise EArgumentOutOfRangeException.Create(
      'Trust store cache capacity must be at least 1');
  end;
  FLock := SyncObjs.TCriticalSection.Create;
  if not FileExists(APath) then
  begin
    raise EReadError.Create('Trust graph does not exist');
  end;
  FStream := TFileStream.Create(APath, fmOpenRead or fmShareDenyWrite);
  try
    if FStream.Size < CPrefixBytes then
    begin
      raise EReadError.Create('Trust graph is truncated');
    end;
    if GetFixed(FStream, 8) <> CHeaderMagic then
    begin
      raise EReadError.Create('Invalid trust graph magic');
    end;
    if GetU32(FStream) <> CFormatVersion then
    begin
      raise EReadError.Create('Unsupported trust graph version');
    end;
    LHeaderLength := GetU32(FStream);
    if (LHeaderLength > CMaximumHeaderBytes) or
      (Int64(CPrefixBytes) + LHeaderLength > FStream.Size) then
    begin
      raise EReadError.Create('Invalid trust header length');
    end;
    LChecksum := String(GetFixed(FStream, CChecksumBytes));
    SetLength(LBytes, LHeaderLength);
    if LHeaderLength > 0 then
    begin
      FStream.ReadBuffer(LBytes[0], LHeaderLength);
    end;
    if ArgoSha256(LBytes) <> LChecksum then
    begin
      raise EReadError.Create('Trust header checksum failed');
    end;
    LStream := TMemoryStream.Create;
    try
      if Length(LBytes) > 0 then
      begin
        LStream.WriteBuffer(LBytes[0], Length(LBytes));
      end;
      LStream.Position := 0;
      FModelId := String(GetRaw(LStream, 1024));
      FRevision := String(GetRaw(LStream, 1024));
      FEdgeCount := GetU32(LStream);
      LPageCount := GetU32(LStream);
      if (FModelId = '') or (FRevision = '') or
        (FEdgeCount < 0) or (FEdgeCount > MaximumTrustEdges) or
        (LPageCount > Cardinal((MaximumTrustEdges +
        TrustStorePageEntries - 1) div TrustStorePageEntries)) or
        ((FEdgeCount = 0) <> (LPageCount = 0)) then
      begin
        raise EReadError.Create('Invalid trust graph header');
      end;
      SetLength(FPages, LPageCount);
      LExpectedOffset := CPrefixBytes + LHeaderLength;
      LTotalCount := 0;
      for LIndex := 0 to Integer(LPageCount) - 1 do
      begin
        FPages[LIndex].Offset := Int64(GetU64(LStream));
        FPages[LIndex].Size := GetU32(LStream);
        FPages[LIndex].Count := GetU32(LStream);
        FPages[LIndex].First := GetKey(LStream);
        FPages[LIndex].Last := GetKey(LStream);
        FPages[LIndex].Checksum := String(GetFixed(LStream, CChecksumBytes));
        FPages[LIndex].FirstIndex := LTotalCount;
        if (FPages[LIndex].Offset <> LExpectedOffset) or
          (FPages[LIndex].Size < 16) or
          (FPages[LIndex].Size > CMaximumPageBytes) or
          (FPages[LIndex].Count = 0) or
          (FPages[LIndex].Count > TrustStorePageEntries) or
          ((LIndex < Integer(LPageCount) - 1) and
          (FPages[LIndex].Count <> TrustStorePageEntries)) or
          (not ValidKey(FPages[LIndex].First)) or
          (not ValidKey(FPages[LIndex].Last)) or
          (CompareTrustEdges(FPages[LIndex].First,
          FPages[LIndex].Last) > 0) or
          ((LIndex > 0) and (CompareTrustEdges(FPages[LIndex - 1].Last,
          FPages[LIndex].First) >= 0)) then
        begin
          raise EReadError.Create('Invalid trust page directory');
        end;
        Inc(LExpectedOffset, FPages[LIndex].Size);
        Inc(LTotalCount, FPages[LIndex].Count);
      end;
      if (LStream.Position <> LStream.Size) or
        (LExpectedOffset <> FStream.Size) or
        ((LPageCount > 0) and
        (LTotalCount <> FEdgeCount)) then
      begin
        raise EReadError.Create('Trust directory extent mismatch');
      end;
    finally
      LStream.Free;
    end;
    SetLength(FPageSlot, Length(FPages));
    for LIndex := 0 to High(FPageSlot) do
    begin
      FPageSlot[LIndex] := -1;
    end;
    SetLength(FCache, ACachePages);
    for LIndex := 0 to High(FCache) do
    begin
      FCache[LIndex].PageIndex := -1;
    end;
  except
    FStream.Free;
    FStream := nil;
    raise;
  end;
end;

destructor TStoredTrustGraph.Destroy;
begin
  FStream.Free;
  FLock.Free;
  inherited Destroy;
end;

function TStoredTrustGraph.ModelId: String;
begin
  Result := FModelId;
end;

function TStoredTrustGraph.Revision: String;
begin
  Result := FRevision;
end;

function TStoredTrustGraph.EdgeCount: Integer;
begin
  Result := FEdgeCount;
end;

function TStoredTrustGraph.PageForIndex(const AIndex: Integer): Integer;
begin
  if (AIndex < 0) or (AIndex >= FEdgeCount) then
  begin
    raise ERangeError.Create('Trust edge index is out of range');
  end;
  Result := AIndex div TrustStorePageEntries;
end;

function TStoredTrustGraph.PageForKey(const AEdge: TTrustEdge): Integer;
var
  LFirst: Integer;
  LLast: Integer;
  LMiddle: Integer;
begin
  LFirst := 0;
  LLast := Length(FPages) - 1;
  while LFirst <= LLast do
  begin
    LMiddle := LFirst + (LLast - LFirst) div 2;
    if CompareTrustEdges(AEdge, FPages[LMiddle].First) < 0 then
    begin
      LLast := LMiddle - 1;
    end
    else if CompareTrustEdges(AEdge, FPages[LMiddle].Last) > 0 then
    begin
      LFirst := LMiddle + 1;
    end
    else
    begin
      Exit(LMiddle);
    end;
  end;
  Result := -1;
end;

function TStoredTrustGraph.LoadPage(const APage: Integer): TTrustEdges;
var
  LBytes: TBytes;
  LCache: Integer;
  LCount: Cardinal;
  LIndex: Integer;
  LOldest: Integer;
  LStream: TMemoryStream;
begin
  if (APage < 0) or (APage > High(FPages)) then
  begin
    raise ERangeError.Create('Trust page is out of range');
  end;
  Inc(FTick);
  LCache := FPageSlot[APage];
  if LCache >= 0 then
  begin
    FCache[LCache].Tick := FTick;
    Inc(FStats.CacheHits);
    Exit(FCache[LCache].Edges);
  end;
  SetLength(LBytes, FPages[APage].Size);
  FStream.Position := FPages[APage].Offset;
  FStream.ReadBuffer(LBytes[0], Length(LBytes));
  Inc(FStats.PageReads);
  if ArgoSha256(LBytes) <> FPages[APage].Checksum then
  begin
    raise EReadError.Create('Trust page checksum failed');
  end;
  LStream := TMemoryStream.Create;
  try
    LStream.WriteBuffer(LBytes[0], Length(LBytes));
    LStream.Position := 0;
    if GetFixed(LStream, 8) <> CPageMagic then
    begin
      raise EReadError.Create('Invalid trust page magic');
    end;
    if GetU32(LStream) <> CFormatVersion then
    begin
      raise EReadError.Create('Unsupported trust page version');
    end;
    LCount := GetU32(LStream);
    if LCount <> FPages[APage].Count then
    begin
      raise EReadError.Create('Trust page count mismatch');
    end;
    SetLength(Result, LCount);
    for LIndex := 0 to Integer(LCount) - 1 do
    begin
      Result[LIndex] := GetEdge(LStream);
      if (LIndex > 0) and
        (CompareTrustEdges(Result[LIndex - 1], Result[LIndex]) >= 0) then
      begin
        raise EReadError.Create('Trust page is not sorted');
      end;
    end;
    if (LStream.Position <> LStream.Size) or
      (CompareTrustEdges(Result[0], FPages[APage].First) <> 0) or
      (CompareTrustEdges(Result[High(Result)], FPages[APage].Last) <> 0) then
    begin
      raise EReadError.Create('Trust page boundary mismatch');
    end;
  finally
    LStream.Free;
  end;
  if FStats.CachedPages < Length(FCache) then
  begin
    LOldest := FStats.CachedPages;
    Inc(FStats.CachedPages);
  end
  else
  begin
    LOldest := 0;
    for LCache := 1 to High(FCache) do
    begin
      if FCache[LCache].Tick < FCache[LOldest].Tick then
      begin
        LOldest := LCache;
      end;
    end;
    if FCache[LOldest].PageIndex >= 0 then
    begin
      FPageSlot[FCache[LOldest].PageIndex] := -1;
    end;
  end;
  FCache[LOldest].PageIndex := APage;
  FCache[LOldest].Tick := FTick;
  FCache[LOldest].Edges := Result;
  FPageSlot[APage] := LOldest;
end;

function TStoredTrustGraph.EdgeAt(const AIndex: Integer): TTrustEdge;
var
  LPage: Integer;
  LEdges: TTrustEdges;
begin
  FLock.Acquire;
  try
    LPage := PageForIndex(AIndex);
    LEdges := LoadPage(LPage);
    Result := LEdges[AIndex - FPages[LPage].FirstIndex];
  finally
    FLock.Release;
  end;
end;

function TStoredTrustGraph.Find(const AKind: TTrustKind; const AId: Cardinal;
  const AProvider: String; out AEdge: TTrustEdge): Boolean;
var
  LEdges: TTrustEdges;
  LFirst: Integer;
  LKey: TTrustEdge;
  LLast: Integer;
  LMiddle: Integer;
  LOrder: Integer;
  LPage: Integer;
begin
  AEdge := Default(TTrustEdge);
  LKey := Default(TTrustEdge);
  LKey.Kind := AKind;
  LKey.Id := AId;
  LKey.Provider := AProvider;
  if not ValidKey(LKey) then
  begin
    Exit(False);
  end;
  FLock.Acquire;
  try
    LPage := PageForKey(LKey);
    if LPage < 0 then
    begin
      Exit(False);
    end;
    LEdges := LoadPage(LPage);
    LFirst := 0;
    LLast := High(LEdges);
    while LFirst <= LLast do
    begin
      LMiddle := LFirst + (LLast - LFirst) div 2;
      LOrder := CompareTrustEdges(LKey, LEdges[LMiddle]);
      if LOrder < 0 then
      begin
        LLast := LMiddle - 1;
      end
      else if LOrder > 0 then
      begin
        LFirst := LMiddle + 1;
      end
      else
      begin
        AEdge := LEdges[LMiddle];
        Exit(True);
      end;
    end;
    Result := False;
  finally
    FLock.Release;
  end;
end;

function TStoredTrustGraph.StoreStats: TTrustStoreStats;
begin
  FLock.Acquire;
  try
    Result := FStats;
  finally
    FLock.Release;
  end;
end;

function OpenTrustGraph(const APath: String): ITrustGraph;
begin
  Result := TStoredTrustGraph.Create(APath, TrustStoreCachePages);
end;

function OpenTrustGraph(const APath: String;
  const ACachePages: Integer): ITrustGraph;
begin
  Result := TStoredTrustGraph.Create(APath, ACachePages);
end;

function TrustStoreStats(const AGraph: ITrustGraph): TTrustStoreStats;
var
  LDiagnostics: ITrustStoreDiagnostics;
begin
  Result := Default(TTrustStoreStats);
  if Supports(AGraph, ITrustStoreDiagnostics, LDiagnostics) then
  begin
    Result := LDiagnostics.StoreStats;
  end;
end;

end.
