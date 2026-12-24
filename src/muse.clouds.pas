(*
Copyright (c) 2026 mr-highball
SPDX-License-Identifier: LicenseRef-Muse-NC-1.0
Muse - noncommercial research and use with attribution.
Commercial use requires written permission. See LICENSE and NOTICE.md.
*)
unit muse.clouds;

{$mode delphi}
{$H+}

interface

uses
  muse.model,
  muse.learning;

const
  CloudLearningVersion = 'muse.clouds.v1';

type
  TCloudSpanEntry = record
    Span: RawByteString;
    CloudIds: TCloudIds;
    Status: TReadStatus;
  end;

  TCloudObjectEntry = record
    CloudId: Cardinal;
    Cloud: TMuseCloud;
    Status: TReadStatus;
  end;

  TCloudExplorationCache = record
    Reader: TMuseReader;
    ModelId: String;
    Revision: String;
    SpanEntries: array of TCloudSpanEntry;
    CloudEntries: array of TCloudObjectEntry;
  end;

function EffectiveCloudLearnOptions(
  const AOptions: TCloudLearnOptions): TCloudLearnOptions;
function CloudOptionsFingerprint(const AOptions: TCloudLearnOptions): String;

procedure ResetCloudCache(var ACache: TCloudExplorationCache);

function MatchClouds(const AReader: TMuseReader; const APrompt: RawByteString;
  const AHistory, APartial: TMuseSpans; const ALimits: TCloudLookupLimits;
  const AMask: TCloudMask;
  var ACache: TCloudExplorationCache): TCloudActivation;

function LearnClouds(const ASources: array of TLearningSource;
  const AIslands: TMuseIslands; const AOptions: TCloudLearnOptions;
  out AStats: TCloudLearnStats): TMuseClouds;

function LearnModel(const ASources: array of TLearningSource;
  const ALimits: TLearningLimits; const ACloudOptions: TCloudLearnOptions;
  out AIslandResult: TLearningResult;
  out ACloudStats: TCloudLearnStats): TMuseModel;

function DisableCloudLink(var AClouds: TMuseClouds;
  const AFromCloudId, AConditionCloudId, AToCloudId: Cardinal;
  out AIntervention: TCloudLinkIntervention): Boolean;

function RestoreCloudLink(var AClouds: TMuseClouds;
  const AIntervention: TCloudLinkIntervention): Boolean;

procedure RemapCloudIslands(var AClouds: TMuseClouds;
  const AIslands: TMuseIslands);

implementation

uses
  Classes,
  Math,
  SysUtils,
  muse.lifecycle.lock,
  muse.spatial,
  {$IFDEF MSWINDOWS}
  Windows;
  {$ELSE}
  BaseUnix;
  {$ENDIF}

const
  CCloudBlockSize = 1048576;
  CCloudMemoryTape = 131072;
  CMaxCandidatePool = 16384;
  CWeightScale = 1000000;
  CMaxPairCues = 24;

type
  TDeleteOnCloseStream = class(THandleStream)
  public
    destructor Destroy; override;
  end;

  TSpanOwnerEntry = record
    Span: RawByteString;
    IslandId: Cardinal;
    Position: TIslandPosition;
    Next: Integer;
  end;

  TSpanOwnerMap = record
    Heads: array of Integer;
    Items: array of TSpanOwnerEntry;
    Count: Integer;
    MaxSpan: Integer;
    procedure Init(const AIslands: TMuseIslands);
    function Find(const ASpan: RawByteString; out AIslandId: Cardinal;
      out APosition: TIslandPosition): Boolean;
  end;

  TSourceSlice = record
    SourceIndex: Integer;
    TapeOffset: Int64;
    Length: Int64;
  end;
  TSourceSlices = array of TSourceSlice;

  TBlockSlice = record
    SourceSlot: Integer;
    SourceOffset: Int64;
    TapeOffset: Int64;
    LeftGuard: Integer;
    Count: Integer;
    RightGuard: Integer;
    IsLast: Boolean;
  end;
  TBlockSlices = array of TBlockSlice;

  TRawCandidate = record
    Bytes: RawByteString;
    Support: Int64;
    Gain: Int64;
    FirstSource: Integer;
    FirstOffset: Int64;
    RightDistinct: Integer;
    LastRightByte: Integer;
    LeftDistinct: Integer;
    LastLeftByte: Integer;
    Next: Integer;
  end;

  TCandidateMap = record
    Heads: array of Integer;
    Items: array of TRawCandidate;
    Count: Integer;
    procedure Init(const ACapacity: Integer);
    function AddOrUpdate(const ABytes: RawByteString; const ASource: Integer;
      const AOffset: Int64; const ALeftByte, ARightByte: Integer;
      const AWeight: Int64): Integer;
    function Find(const ABytes: RawByteString): Integer;
    function AddOrUpdateSlice(const ABuffer: TBytes;
      const AStart, ALength, ASource: Integer; const AOffset: Int64;
      const ALeftByte, ARightByte: Integer; const AWeight: Int64): Integer;
  end;

  TSeqMatcher = record
    Heads: array of Integer;
    Next: array of Integer;
    Sequences: array of RawByteString;
    TrieHeads: array of Integer;
    TrieNext: array of Integer;
    TrieParent: array of Integer;
    TrieByte: array of Byte;
    TrieCloud: array of Integer;
    TrieNodes: Integer;
    Count: Integer;
    MaxLen: Integer;
    MinLen: Integer;
    procedure Init(const ASequences: array of RawByteString);
    function Find(const ABytes: RawByteString): Integer;
    function FindSlice(const ABuffer: TBytes;
      const AStart, ALength: Integer): Integer;
    function Step(const ANode: Integer; const AByte: Byte): Integer;
    function LongestAt(const ABuffer: TBytes;
      const AStart, ALimit: Integer): Integer;
  end;

  TContextAggEntry = record
    SrcCloud: Integer;
    CondCloud: Integer;
    NextByte: Byte;
    TargetCloud: Integer;
    Scope: TCloudLinkScope;
    Support: Int64;
    MinDistance: Integer;
    MaxDistance: Integer;
    Next: Integer;
  end;

  TContextAggMap = record
    Heads: array of Integer;
    Items: array of TContextAggEntry;
    Count: Integer;
    procedure Init(const ACapacity: Integer);
    procedure AddHit(const ASrc, ACond: Integer; const ANextByte: Byte;
      const ATargetCloud: Integer; const AScope: TCloudLinkScope;
      const ADistance: Integer; const ADelta: Int64 = 1);
  end;

  TTrialAggEntry = record
    SrcCloud: Integer;
    CondCloud: Integer;
    Scope: TCloudLinkScope;
    Trials: Int64;
    Next: Integer;
  end;

  TTrialAggMap = record
    Heads: array of Integer;
    Items: array of TTrialAggEntry;
    Count: Integer;
    procedure Init(const ACapacity: Integer);
    procedure AddTrial(const ASrc, ACond: Integer;
      const AScope: TCloudLinkScope; const ADelta: Int64 = 1);
    function GetTrials(const ASrc, ACond: Integer;
      const AScope: TCloudLinkScope): Int64;
  end;

  TDiscoverWorker = class(TThread)
  private
    FBuffer: TBytes;
    FParts: TBlockSlices;
    FMaxSeq: Integer;
    FMaxGap: Integer;
    FStride: Integer;
    FMap: TCandidateMap;
  protected
    procedure Execute; override;
  end;

  TSeqHit = record
    CloudIdx: Integer;
    StartPos: Integer;
    EndPos: Integer;
  end;

  TBooleanArray = array of Boolean;
  PBooleanArray = ^TBooleanArray;

  TCountWorker = class(TThread)
  private
    FBuffer: TBytes;
    FParts: TBlockSlices;
    FMaxGap: Integer;
    FMatcher: ^TSeqMatcher;
    FOnlyStats: Boolean;
    FAmbiguous: PBooleanArray;
    FSupport: array of Int64;
    FNextTotals: array of Int64;
    FNextBytes: array of array of Int64;
    FLinks: TContextAggMap;
    FTrials: TTrialAggMap;
    FSourceClouds: array of array of Integer;
  protected
    procedure Execute; override;
  end;

  TXorOccurrence = record
    SrcCloud: Integer;
    NextByte: Byte;
    Cues: array of RawByteString;
    CueEnds: array of Integer;
    SrcStart: Integer;
  end;

  TPairCueStat = record
    FirstSpan: RawByteString;
    SecondSpan: RawByteString;
    NextByte: Byte;
    Support: Int64;
    MinDistance: Integer;
    MaxDistance: Integer;
  end;

destructor TDeleteOnCloseStream.Destroy;
begin
  FileClose(Handle);
  inherited Destroy;
end;

function CreateCloudScratchFile: TStream;
var
  LId: TGUID;
  LName: String;
  LHandle: THandle;
begin
  if CreateGUID(LId) <> 0 then
  begin
    raise EInOutError.Create('Cannot allocate cloud scratch file name');
  end;
  LName := NativePath(IncludeTrailingPathDelimiter(GetTempDir(False)) +
    'muse-cloud-' + GUIDToString(LId));
  {$IFDEF MSWINDOWS}
  LHandle := CreateFileW(PWideChar(UnicodeString(LName)),
    GENERIC_READ or GENERIC_WRITE, 0, nil, CREATE_NEW,
    FILE_ATTRIBUTE_TEMPORARY or FILE_FLAG_DELETE_ON_CLOSE, 0);
  if LHandle = INVALID_HANDLE_VALUE then
  begin
    raise EInOutError.Create('Cannot create private cloud scratch file');
  end;
  {$ELSE}
  LHandle := fpOpen(PChar(LName), O_CREAT or O_EXCL or O_RDWR, &600);
  if LHandle = THandle(-1) then
  begin
    raise EInOutError.Create('Cannot create private cloud scratch file');
  end;
  if fpUnlink(PChar(LName)) <> 0 then
  begin
    FileClose(LHandle);
    raise EInOutError.Create('Cannot unlink cloud scratch file');
  end;
  {$ENDIF}
  Result := TDeleteOnCloseStream.Create(LHandle);
end;

function HashRaw(const ABytes: RawByteString): Cardinal;
var
  LHash: QWord;
  I: Integer;
begin
  LHash := 2166136261;
  for I := 1 to Length(ABytes) do
  begin
    LHash := ((LHash xor Byte(ABytes[I])) * 16777619) and $FFFFFFFF;
  end;
  Result := Cardinal(LHash);
end;

function HashSlice(const ABuffer: TBytes;
  const AStart, ALength: Integer): Cardinal;
var
  LHash: QWord;
  I: Integer;
begin
  LHash := 2166136261;
  for I := 0 to ALength - 1 do
  begin
    LHash := ((LHash xor ABuffer[AStart + I]) * 16777619) and $FFFFFFFF;
  end;
  Result := Cardinal(LHash);
end;

function SliceEquals(const ABuffer: TBytes; const AStart, ALength: Integer;
  const ATarget: RawByteString): Boolean;
begin
  if ALength <> Length(ATarget) then
  begin
    Exit(False);
  end;
  if ALength = 0 then
  begin
    Exit(True);
  end;
  Result := CompareMem(@ABuffer[AStart], @ATarget[1], ALength);
end;

function NextPowerOfTwo(const AValue: Integer): Integer;
begin
  Result := 64;
  while (Result < AValue) and (Result < 1073741824) do
  begin
    Result := Result * 2;
  end;
end;

function EffectiveCloudLearnOptions(
  const AOptions: TCloudLearnOptions): TCloudLearnOptions;
var
  LDefault: TCloudLearnOptions;
begin
  LDefault := DefaultCloudLearnOptions;
  Result := AOptions;
  if Result.MaxClouds <= 0 then
  begin
    Result.MaxClouds := LDefault.MaxClouds;
  end;
  if Result.MaxSequenceBytes < 2 then
  begin
    Result.MaxSequenceBytes := LDefault.MaxSequenceBytes;
  end;
  if Result.MaxSequenceBytes > 128 then
  begin
    Result.MaxSequenceBytes := 128;
  end;
  if Result.MaxMembersPerCloud < 2 then
  begin
    Result.MaxMembersPerCloud := LDefault.MaxMembersPerCloud;
  end;
  if Result.MaxLinksPerCloud <= 0 then
  begin
    Result.MaxLinksPerCloud := LDefault.MaxLinksPerCloud;
  end;
  if Result.MaxGapBytes < 0 then
  begin
    Result.MaxGapBytes := LDefault.MaxGapBytes;
  end;
  if Result.MaxHistoryFrames < 0 then
  begin
    Result.MaxHistoryFrames := LDefault.MaxHistoryFrames;
  end;
  if Result.MinSupport <= 0 then
  begin
    Result.MinSupport := LDefault.MinSupport;
  end;
  if Result.MinDescriptionGain <= 0 then
  begin
    Result.MinDescriptionGain := LDefault.MinDescriptionGain;
  end;
  if Result.MaxScratchBytes <= 0 then
  begin
    Result.MaxScratchBytes := LDefault.MaxScratchBytes;
  end;
  if Result.Workers <= 0 then
  begin
    Result.Workers := Max(1, Min(4, Integer(TThread.ProcessorCount)));
  end;
  if Result.Workers > 16 then
  begin
    Result.Workers := 16;
  end;
end;

function CloudOptionsFingerprint(const AOptions: TCloudLearnOptions): String;
var
  LEffective: TCloudLearnOptions;
begin
  if not AOptions.Enabled then
  begin
    Exit(CloudLearningVersion + ':enabled=0');
  end;
  LEffective := EffectiveCloudLearnOptions(AOptions);
  { Exclude Workers from the semantic fingerprint; worker parity is exact. }
  Result := CloudLearningVersion + ':enabled=1' +
    ':clouds=' + IntToStr(LEffective.MaxClouds) +
    ':seq=' + IntToStr(LEffective.MaxSequenceBytes) +
    ':members=' + IntToStr(LEffective.MaxMembersPerCloud) +
    ':links=' + IntToStr(LEffective.MaxLinksPerCloud) +
    ':gap=' + IntToStr(LEffective.MaxGapBytes) +
    ':history=' + IntToStr(LEffective.MaxHistoryFrames) +
    ':minsup=' + IntToStr(LEffective.MinSupport) +
    ':mingain=' + IntToStr(LEffective.MinDescriptionGain) +
    ':scratch=' + IntToStr(LEffective.MaxScratchBytes);
end;

procedure ResetCloudCache(var ACache: TCloudExplorationCache);
begin
  ACache := Default(TCloudExplorationCache);
end;

procedure TSpanOwnerMap.Init(const AIslands: TMuseIslands);
var
  LTotal: Integer;
  LIsland: TMuseIsland;
  LSpan: RawByteString;
  LBucket: Integer;
  LSlot: Integer;
  LMask: Cardinal;
begin
  LTotal := 0;
  MaxSpan := 0;
  for LIsland in AIslands do
  begin
    Inc(LTotal, Length(LIsland.Spans));
  end;
  Count := 0;
  SetLength(Items, LTotal);
  SetLength(Heads, NextPowerOfTwo(Max(64, LTotal * 2)));
  FillChar(Heads[0], Length(Heads) * SizeOf(Integer), 0);
  LMask := Cardinal(High(Heads));
  for LIsland in AIslands do
  begin
    for LSpan in LIsland.Spans do
    begin
      if LSpan = '' then
      begin
        Continue;
      end;
      if Length(LSpan) > MaxSpan then
      begin
        MaxSpan := Length(LSpan);
      end;
      LSlot := Count;
      Inc(Count);
      Items[LSlot].Span := LSpan;
      Items[LSlot].IslandId := LIsland.Id;
      Items[LSlot].Position := LIsland.Position;
      LBucket := Integer(HashRaw(LSpan) and LMask);
      Items[LSlot].Next := Heads[LBucket] - 1;
      Heads[LBucket] := LSlot + 1;
    end;
  end;
end;

function TSpanOwnerMap.Find(const ASpan: RawByteString;
  out AIslandId: Cardinal; out APosition: TIslandPosition): Boolean;
var
  LSlot: Integer;
begin
  AIslandId := 0;
  APosition := Default(TIslandPosition);
  if (Length(Heads) = 0) or (ASpan = '') then
  begin
    Exit(False);
  end;
  LSlot := Heads[Integer(HashRaw(ASpan) and Cardinal(High(Heads)))] - 1;
  while LSlot >= 0 do
  begin
    if Items[LSlot].Span = ASpan then
    begin
      AIslandId := Items[LSlot].IslandId;
      APosition := Items[LSlot].Position;
      Exit(True);
    end;
    LSlot := Items[LSlot].Next;
  end;
  Result := False;
end;

procedure TCandidateMap.Init(const ACapacity: Integer);
begin
  Count := 0;
  SetLength(Heads, NextPowerOfTwo(Max(64, ACapacity * 2)));
  FillChar(Heads[0], Length(Heads) * SizeOf(Integer), 0);
  SetLength(Items, Max(64, ACapacity));
end;

function TCandidateMap.Find(const ABytes: RawByteString): Integer;
var
  LSlot: Integer;
begin
  if Length(Heads) = 0 then
  begin
    Exit(-1);
  end;
  LSlot := Heads[Integer(HashRaw(ABytes) and Cardinal(High(Heads)))] - 1;
  while LSlot >= 0 do
  begin
    if Items[LSlot].Bytes = ABytes then
    begin
      Exit(LSlot);
    end;
    LSlot := Items[LSlot].Next;
  end;
  Result := -1;
end;

function TCandidateMap.AddOrUpdate(const ABytes: RawByteString;
  const ASource: Integer; const AOffset: Int64;
  const ALeftByte, ARightByte: Integer; const AWeight: Int64): Integer;
var
  LBucket: Integer;
  LSlot: Integer;
  LNewHeads: array of Integer;
  I: Integer;
  LMask: Cardinal;
begin
  LSlot := Find(ABytes);
  if LSlot >= 0 then
  begin
    Inc(Items[LSlot].Support, AWeight);
    if (ASource < Items[LSlot].FirstSource) or
      ((ASource = Items[LSlot].FirstSource) and
      (AOffset < Items[LSlot].FirstOffset)) then
    begin
      Items[LSlot].FirstSource := ASource;
      Items[LSlot].FirstOffset := AOffset;
    end;
    if Items[LSlot].LastRightByte <> ARightByte then
    begin
      if Items[LSlot].RightDistinct < 2 then
      begin
        Inc(Items[LSlot].RightDistinct);
      end;
      Items[LSlot].LastRightByte := ARightByte;
    end;
    if Items[LSlot].LastLeftByte <> ALeftByte then
    begin
      if Items[LSlot].LeftDistinct < 2 then
      begin
        Inc(Items[LSlot].LeftDistinct);
      end;
      Items[LSlot].LastLeftByte := ALeftByte;
    end;
    Exit(LSlot);
  end;
  if Count >= CMaxCandidatePool then
  begin
    Exit(-1);
  end;
  if Count = Length(Items) then
  begin
    SetLength(Items, Length(Items) * 2);
  end;
  if Count * 2 >= Length(Heads) then
  begin
    SetLength(LNewHeads, Length(Heads) * 2);
    FillChar(LNewHeads[0], Length(LNewHeads) * SizeOf(Integer), 0);
    LMask := Cardinal(High(LNewHeads));
    for I := 0 to Count - 1 do
    begin
      LBucket := Integer(HashRaw(Items[I].Bytes) and LMask);
      Items[I].Next := LNewHeads[LBucket] - 1;
      LNewHeads[LBucket] := I + 1;
    end;
    Heads := LNewHeads;
  end;
  LSlot := Count;
  Inc(Count);
  Items[LSlot].Bytes := ABytes;
  Items[LSlot].Support := AWeight;
  Items[LSlot].Gain := 0;
  Items[LSlot].FirstSource := ASource;
  Items[LSlot].FirstOffset := AOffset;
  Items[LSlot].RightDistinct := 1;
  Items[LSlot].LastRightByte := ARightByte;
  Items[LSlot].LeftDistinct := 1;
  Items[LSlot].LastLeftByte := ALeftByte;
  LBucket := Integer(HashRaw(ABytes) and Cardinal(High(Heads)));
  Items[LSlot].Next := Heads[LBucket] - 1;
  Heads[LBucket] := LSlot + 1;
  Result := LSlot;
end;

function TCandidateMap.AddOrUpdateSlice(const ABuffer: TBytes;
  const AStart, ALength, ASource: Integer; const AOffset: Int64;
  const ALeftByte, ARightByte: Integer; const AWeight: Int64): Integer;
var
  LSlot: Integer;
  LSpan: RawByteString;
begin
  if Length(Heads) > 0 then
  begin
    LSlot := Heads[Integer(HashSlice(ABuffer, AStart, ALength) and
      Cardinal(High(Heads)))] - 1;
    while LSlot >= 0 do
    begin
      if SliceEquals(ABuffer, AStart, ALength, Items[LSlot].Bytes) then
      begin
        Inc(Items[LSlot].Support, AWeight);
        if (ASource < Items[LSlot].FirstSource) or
          ((ASource = Items[LSlot].FirstSource) and
          (AOffset < Items[LSlot].FirstOffset)) then
        begin
          Items[LSlot].FirstSource := ASource;
          Items[LSlot].FirstOffset := AOffset;
        end;
        if Items[LSlot].LastRightByte <> ARightByte then
        begin
          if Items[LSlot].RightDistinct < 2 then
          begin
            Inc(Items[LSlot].RightDistinct);
          end;
          Items[LSlot].LastRightByte := ARightByte;
        end;
        if Items[LSlot].LastLeftByte <> ALeftByte then
        begin
          if Items[LSlot].LeftDistinct < 2 then
          begin
            Inc(Items[LSlot].LeftDistinct);
          end;
          Items[LSlot].LastLeftByte := ALeftByte;
        end;
        Exit(LSlot);
      end;
      LSlot := Items[LSlot].Next;
    end;
  end;
  if Count >= CMaxCandidatePool then
  begin
    Exit(-1);
  end;
  SetString(LSpan, PAnsiChar(@ABuffer[AStart]), ALength);
  Result := AddOrUpdate(LSpan, ASource, AOffset, ALeftByte, ARightByte, AWeight);
end;

function TrieBucket(const AParent: Integer; const AByte: Byte;
  const AMask: Integer): Integer; inline;
begin
  Result := Integer((QWord(AParent + 1) * 2654435761 +
    QWord(AByte) * 2246822519) and QWord(AMask));
end;

procedure TSeqMatcher.Init(const ASequences: array of RawByteString);
var
  I: Integer;
  J: Integer;
  LBucket: Integer;
  LMask: Cardinal;
  LTotalNodes: Integer;
  LNode: Integer;
  LChild: Integer;
  LByte: Byte;
  LTrieMask: Integer;
begin
  Count := Length(ASequences);
  MaxLen := 0;
  MinLen := MaxInt;
  LTotalNodes := 1;
  SetLength(Sequences, Count);
  SetLength(Next, Count);
  SetLength(Heads, NextPowerOfTwo(Max(64, Count * 2)));
  FillChar(Heads[0], Length(Heads) * SizeOf(Integer), 0);
  LMask := Cardinal(High(Heads));
  for I := 0 to Count - 1 do
  begin
    Sequences[I] := ASequences[I];
    Inc(LTotalNodes, Length(ASequences[I]));
    if Length(ASequences[I]) > MaxLen then
    begin
      MaxLen := Length(ASequences[I]);
    end;
    if (Length(ASequences[I]) > 0) and (Length(ASequences[I]) < MinLen) then
    begin
      MinLen := Length(ASequences[I]);
    end;
    LBucket := Integer(HashRaw(ASequences[I]) and LMask);
    Next[I] := Heads[LBucket] - 1;
    Heads[LBucket] := I + 1;
  end;
  if MinLen = MaxInt then
  begin
    MinLen := 0;
  end;
  { Build compact open-chained byte trie for O(depth) scanning. }
  TrieNodes := 1;
  SetLength(TrieParent, LTotalNodes);
  SetLength(TrieByte, LTotalNodes);
  SetLength(TrieNext, LTotalNodes);
  SetLength(TrieCloud, LTotalNodes);
  SetLength(TrieHeads, NextPowerOfTwo(Max(128, LTotalNodes * 2)));
  FillChar(TrieHeads[0], Length(TrieHeads) * SizeOf(Integer), 0);
  TrieParent[0] := -1;
  TrieCloud[0] := -1;
  LTrieMask := High(TrieHeads);
  for I := 0 to Count - 1 do
  begin
    LNode := 0;
    for J := 1 to Length(ASequences[I]) do
    begin
      LByte := Byte(ASequences[I][J]);
      LChild := Step(LNode, LByte);
      if LChild < 0 then
      begin
        LChild := TrieNodes;
        Inc(TrieNodes);
        TrieParent[LChild] := LNode;
        TrieByte[LChild] := LByte;
        TrieCloud[LChild] := -1;
        LBucket := TrieBucket(LNode, LByte, LTrieMask);
        TrieNext[LChild] := TrieHeads[LBucket] - 1;
        TrieHeads[LBucket] := LChild + 1;
      end;
      LNode := LChild;
    end;
    TrieCloud[LNode] := I;
  end;
end;

function TSeqMatcher.Step(const ANode: Integer; const AByte: Byte): Integer;
begin
  Result := TrieHeads[TrieBucket(ANode, AByte, High(TrieHeads))] - 1;
  while (Result >= 0) and ((TrieParent[Result] <> ANode) or
    (TrieByte[Result] <> AByte)) do
  begin
    Result := TrieNext[Result];
  end;
end;

function TSeqMatcher.LongestAt(const ABuffer: TBytes;
  const AStart, ALimit: Integer): Integer;
var
  LNode: Integer;
  LPos: Integer;
begin
  Result := -1;
  if (Count = 0) or (AStart >= ALimit) then
  begin
    Exit;
  end;
  LNode := 0;
  LPos := AStart;
  while (LPos < ALimit) and (LPos - AStart < MaxLen) do
  begin
    LNode := Step(LNode, ABuffer[LPos]);
    if LNode < 0 then
    begin
      Break;
    end;
    if TrieCloud[LNode] >= 0 then
    begin
      Result := TrieCloud[LNode];
    end;
    Inc(LPos);
  end;
end;

function TSeqMatcher.Find(const ABytes: RawByteString): Integer;
var
  LSlot: Integer;
begin
  if (Count = 0) or (Length(ABytes) < MinLen) or (Length(ABytes) > MaxLen) then
  begin
    Exit(-1);
  end;
  LSlot := Heads[Integer(HashRaw(ABytes) and Cardinal(High(Heads)))] - 1;
  while LSlot >= 0 do
  begin
    if Sequences[LSlot] = ABytes then
    begin
      Exit(LSlot);
    end;
    LSlot := Next[LSlot];
  end;
  Result := -1;
end;

function TSeqMatcher.FindSlice(const ABuffer: TBytes;
  const AStart, ALength: Integer): Integer;
var
  LSlot: Integer;
begin
  if (Count = 0) or (ALength < MinLen) or (ALength > MaxLen) then
  begin
    Exit(-1);
  end;
  LSlot := Heads[Integer(HashSlice(ABuffer, AStart, ALength) and
    Cardinal(High(Heads)))] - 1;
  while LSlot >= 0 do
  begin
    if SliceEquals(ABuffer, AStart, ALength, Sequences[LSlot]) then
    begin
      Exit(LSlot);
    end;
    LSlot := Next[LSlot];
  end;
  Result := -1;
end;

function HashContextKey(const ASrc, ACond: Integer; const ANextByte: Byte;
  const ATargetCloud: Integer; const AScope: TCloudLinkScope): Cardinal;
var
  LHash: QWord;
begin
  LHash := 2166136261;
  LHash := ((LHash xor QWord(ASrc + 1)) * 16777619) and $FFFFFFFF;
  LHash := ((LHash xor QWord(ACond + 2)) * 16777619) and $FFFFFFFF;
  LHash := ((LHash xor QWord(ANextByte)) * 16777619) and $FFFFFFFF;
  LHash := ((LHash xor QWord(ATargetCloud + 2)) * 16777619) and $FFFFFFFF;
  LHash := ((LHash xor QWord(Ord(AScope) + 1)) * 16777619) and $FFFFFFFF;
  Result := Cardinal(LHash);
end;

procedure TContextAggMap.Init(const ACapacity: Integer);
begin
  Count := 0;
  SetLength(Heads, NextPowerOfTwo(Max(64, ACapacity * 2)));
  FillChar(Heads[0], Length(Heads) * SizeOf(Integer), 0);
  SetLength(Items, Max(64, ACapacity));
end;

procedure TContextAggMap.AddHit(const ASrc, ACond: Integer;
  const ANextByte: Byte; const ATargetCloud: Integer;
  const AScope: TCloudLinkScope; const ADistance: Integer;
  const ADelta: Int64);
var
  LBucket: Integer;
  LSlot: Integer;
  LNewHeads: array of Integer;
  I: Integer;
  LMask: Cardinal;
begin
  if Length(Heads) = 0 then
  begin
    Init(64);
  end;
  LBucket := Integer(HashContextKey(ASrc, ACond, ANextByte, ATargetCloud,
    AScope) and Cardinal(High(Heads)));
  LSlot := Heads[LBucket] - 1;
  while LSlot >= 0 do
  begin
    if (Items[LSlot].SrcCloud = ASrc) and (Items[LSlot].CondCloud = ACond) and
      (Items[LSlot].NextByte = ANextByte) and
      (Items[LSlot].TargetCloud = ATargetCloud) and
      (Items[LSlot].Scope = AScope) then
    begin
      Inc(Items[LSlot].Support, ADelta);
      if ADistance < Items[LSlot].MinDistance then
      begin
        Items[LSlot].MinDistance := ADistance;
      end;
      if ADistance > Items[LSlot].MaxDistance then
      begin
        Items[LSlot].MaxDistance := ADistance;
      end;
      Exit;
    end;
    LSlot := Items[LSlot].Next;
  end;
  if Count >= CMaxCandidatePool * 4 then
  begin
    Exit;
  end;
  if Count = Length(Items) then
  begin
    SetLength(Items, Length(Items) * 2);
  end;
  if Count * 2 >= Length(Heads) then
  begin
    SetLength(LNewHeads, Length(Heads) * 2);
    FillChar(LNewHeads[0], Length(LNewHeads) * SizeOf(Integer), 0);
    LMask := Cardinal(High(LNewHeads));
    for I := 0 to Count - 1 do
    begin
      LBucket := Integer(HashContextKey(Items[I].SrcCloud, Items[I].CondCloud,
        Items[I].NextByte, Items[I].TargetCloud, Items[I].Scope) and LMask);
      Items[I].Next := LNewHeads[LBucket] - 1;
      LNewHeads[LBucket] := I + 1;
    end;
    Heads := LNewHeads;
    LBucket := Integer(HashContextKey(ASrc, ACond, ANextByte, ATargetCloud,
      AScope) and LMask);
  end;
  LSlot := Count;
  Inc(Count);
  Items[LSlot].SrcCloud := ASrc;
  Items[LSlot].CondCloud := ACond;
  Items[LSlot].NextByte := ANextByte;
  Items[LSlot].TargetCloud := ATargetCloud;
  Items[LSlot].Scope := AScope;
  Items[LSlot].Support := ADelta;
  Items[LSlot].MinDistance := ADistance;
  Items[LSlot].MaxDistance := ADistance;
  Items[LSlot].Next := Heads[LBucket] - 1;
  Heads[LBucket] := LSlot + 1;
end;

function HashTrialKey(const ASrc, ACond: Integer;
  const AScope: TCloudLinkScope): Cardinal;
var
  LHash: QWord;
begin
  LHash := 2166136261;
  LHash := ((LHash xor QWord(ASrc + 1)) * 16777619) and $FFFFFFFF;
  LHash := ((LHash xor QWord(ACond + 2)) * 16777619) and $FFFFFFFF;
  LHash := ((LHash xor QWord(Ord(AScope) + 1)) * 16777619) and $FFFFFFFF;
  Result := Cardinal(LHash);
end;

procedure TTrialAggMap.Init(const ACapacity: Integer);
begin
  Count := 0;
  SetLength(Heads, NextPowerOfTwo(Max(64, ACapacity * 2)));
  FillChar(Heads[0], Length(Heads) * SizeOf(Integer), 0);
  SetLength(Items, Max(64, ACapacity));
end;

procedure TTrialAggMap.AddTrial(const ASrc, ACond: Integer;
  const AScope: TCloudLinkScope; const ADelta: Int64);
var
  LBucket: Integer;
  LSlot: Integer;
  LNewHeads: array of Integer;
  I: Integer;
  LMask: Cardinal;
begin
  if Length(Heads) = 0 then
  begin
    Init(64);
  end;
  LBucket := Integer(HashTrialKey(ASrc, ACond, AScope) and
    Cardinal(High(Heads)));
  LSlot := Heads[LBucket] - 1;
  while LSlot >= 0 do
  begin
    if (Items[LSlot].SrcCloud = ASrc) and (Items[LSlot].CondCloud = ACond) and
      (Items[LSlot].Scope = AScope) then
    begin
      Inc(Items[LSlot].Trials, ADelta);
      Exit;
    end;
    LSlot := Items[LSlot].Next;
  end;
  if Count >= CMaxCandidatePool * 4 then
  begin
    Exit;
  end;
  if Count = Length(Items) then
  begin
    SetLength(Items, Length(Items) * 2);
  end;
  if Count * 2 >= Length(Heads) then
  begin
    SetLength(LNewHeads, Length(Heads) * 2);
    FillChar(LNewHeads[0], Length(LNewHeads) * SizeOf(Integer), 0);
    LMask := Cardinal(High(LNewHeads));
    for I := 0 to Count - 1 do
    begin
      LBucket := Integer(HashTrialKey(Items[I].SrcCloud, Items[I].CondCloud,
        Items[I].Scope) and LMask);
      Items[I].Next := LNewHeads[LBucket] - 1;
      LNewHeads[LBucket] := I + 1;
    end;
    Heads := LNewHeads;
    LBucket := Integer(HashTrialKey(ASrc, ACond, AScope) and LMask);
  end;
  LSlot := Count;
  Inc(Count);
  Items[LSlot].SrcCloud := ASrc;
  Items[LSlot].CondCloud := ACond;
  Items[LSlot].Scope := AScope;
  Items[LSlot].Trials := ADelta;
  Items[LSlot].Next := Heads[LBucket] - 1;
  Heads[LBucket] := LSlot + 1;
end;

function TTrialAggMap.GetTrials(const ASrc, ACond: Integer;
  const AScope: TCloudLinkScope): Int64;
var
  LSlot: Integer;
begin
  if Length(Heads) = 0 then
  begin
    Exit(0);
  end;
  LSlot := Heads[Integer(HashTrialKey(ASrc, ACond, AScope) and
    Cardinal(High(Heads)))] - 1;
  while LSlot >= 0 do
  begin
    if (Items[LSlot].SrcCloud = ASrc) and (Items[LSlot].CondCloud = ACond) and
      (Items[LSlot].Scope = AScope) then
    begin
      Exit(Items[LSlot].Trials);
    end;
    LSlot := Items[LSlot].Next;
  end;
  Result := 0;
end;

procedure TDiscoverWorker.Execute;
var
  LPart: TBlockSlice;
  LAt: Integer;
  LStart: Integer;
  LEnd: Integer;
  LRight: Integer;
  I: Integer;
  LLen: Integer;
  LMaxLen: Integer;
  LLeftByte: Integer;
  LRightByte: Integer;
  LPairCount: array[0..65535] of Integer;
  LPair: Integer;
  LUsePairFilter: Boolean;
  LTotalBytes: Integer;
begin
  FMap.Init(512);
  LTotalBytes := 0;
  for LPart in FParts do
  begin
    Inc(LTotalBytes, LPart.Count);
  end;
  LUsePairFilter := LTotalBytes > 4096;
  if LUsePairFilter then
  begin
    FillChar(LPairCount, SizeOf(LPairCount), 0);
    LAt := 0;
    for LPart in FParts do
    begin
      LStart := LAt + LPart.LeftGuard;
      LEnd := LStart + LPart.Count;
      LRight := LEnd + LPart.RightGuard;
      for I := LStart to LEnd - 1 do
      begin
        if I + 1 < LRight then
        begin
          LPair := Integer(FBuffer[I]) * 256 + Integer(FBuffer[I + 1]);
          if LPairCount[LPair] < 4 then
          begin
            Inc(LPairCount[LPair]);
          end;
        end;
      end;
      Inc(LAt, LPart.LeftGuard + LPart.Count + LPart.RightGuard);
    end;
  end;
  LAt := 0;
  for LPart in FParts do
  begin
    LStart := LAt + LPart.LeftGuard;
    LEnd := LStart + LPart.Count;
    LRight := LEnd + LPart.RightGuard;
    I := LStart;
    while I < LEnd do
    begin
      if I + 1 < LRight then
      begin
        LPair := Integer(FBuffer[I]) * 256 + Integer(FBuffer[I + 1]);
        if (not LUsePairFilter) or (LPairCount[LPair] >= 2) then
        begin
          LMaxLen := Min(FMaxSeq, LRight - I);
          if I > LAt then
          begin
            LLeftByte := Integer(FBuffer[I - 1]);
          end
          else
          begin
            LLeftByte := -1;
          end;
          for LLen := 2 to LMaxLen do
          begin
            if LUsePairFilter and (LLen > 2) and
              (LPairCount[Integer(FBuffer[I + LLen - 2]) * 256 +
              Integer(FBuffer[I + LLen - 1])] < 2) then
            begin
              Break;
            end;
            if I + LLen < LRight then
            begin
              LRightByte := Integer(FBuffer[I + LLen]);
            end
            else
            begin
              LRightByte := -1;
            end;
            FMap.AddOrUpdateSlice(FBuffer, I, LLen, LPart.SourceSlot,
              LPart.SourceOffset + (I - LStart), LLeftByte, LRightByte, 1);
          end;
        end;
      end;
      Inc(I, FStride);
    end;
    Inc(LAt, LPart.LeftGuard + LPart.Count + LPart.RightGuard);
  end;
end;

procedure TCountWorker.Execute;
const
  CRecentCap = 32;
var
  LPart: TBlockSlice;
  LAt: Integer;
  LStart: Integer;
  LEnd: Integer;
  LRight: Integer;
  LBufStart: Integer;
  I: Integer;
  LPos: Integer;
  LNode: Integer;
  LId: Integer;
  LTargetCloud: Integer;
  LNextByte: Byte;
  LSrcSlot: Integer;
  LRecent: array[0..CRecentCap - 1] of TSeqHit;
  LRecentCount: Integer;
  LRecentIdx: Integer;
  LScanIdx: Integer;
  LDist: Integer;
  LSeenSource: array of Boolean;
  LReplaceIdx: Integer;
  LOldestEnd: Integer;

  procedure PushRecent(const ACloudIdx, AStartPos, AEndPos: Integer);
  var
    LI: Integer;
  begin
    for LI := 0 to LRecentCount - 1 do
    begin
      if LRecent[LI].CloudIdx = ACloudIdx then
      begin
        if AEndPos >= LRecent[LI].EndPos then
        begin
          LRecent[LI].StartPos := AStartPos;
          LRecent[LI].EndPos := AEndPos;
        end;
        Exit;
      end;
    end;
    if LRecentCount < CRecentCap then
    begin
      LRecent[LRecentCount].CloudIdx := ACloudIdx;
      LRecent[LRecentCount].StartPos := AStartPos;
      LRecent[LRecentCount].EndPos := AEndPos;
      Inc(LRecentCount);
      Exit;
    end;
    LReplaceIdx := 0;
    LOldestEnd := LRecent[0].EndPos;
    for LI := 1 to CRecentCap - 1 do
    begin
      if LRecent[LI].EndPos < LOldestEnd then
      begin
        LOldestEnd := LRecent[LI].EndPos;
        LReplaceIdx := LI;
      end;
    end;
    LRecent[LReplaceIdx].CloudIdx := ACloudIdx;
    LRecent[LReplaceIdx].StartPos := AStartPos;
    LRecent[LReplaceIdx].EndPos := AEndPos;
  end;

begin
  if FOnlyStats then
  begin
    SetLength(FSupport, FMatcher^.Count);
    SetLength(FNextTotals, FMatcher^.Count);
    SetLength(FNextBytes, FMatcher^.Count);
    SetLength(FSourceClouds, Length(FParts));
  end;
  FLinks.Init(128);
  FTrials.Init(128);
  SetLength(LSeenSource, FMatcher^.Count);
  LAt := 0;
  for LSrcSlot := 0 to High(FParts) do
  begin
    LPart := FParts[LSrcSlot];
    LBufStart := LAt;
    LStart := LAt + LPart.LeftGuard;
    LEnd := LStart + LPart.Count;
    LRight := LEnd + LPart.RightGuard;
    if FOnlyStats then
    begin
      if FMatcher^.Count > 0 then
      begin
        FillChar(LSeenSource[0], FMatcher^.Count * SizeOf(Boolean), 0);
      end;
      for I := LStart to LEnd - 1 do
      begin
        LNode := 0;
        LPos := I;
        while (LPos < LRight) and (LPos - I < FMatcher^.MaxLen) do
        begin
          LNode := FMatcher^.Step(LNode, FBuffer[LPos]);
          if LNode < 0 then
          begin
            Break;
          end;
          LId := FMatcher^.TrieCloud[LNode];
          if LId >= 0 then
          begin
            Inc(FSupport[LId]);
            if not LSeenSource[LId] then
            begin
              LSeenSource[LId] := True;
              SetLength(FSourceClouds[LSrcSlot],
                Length(FSourceClouds[LSrcSlot]) + 1);
              FSourceClouds[LSrcSlot][High(FSourceClouds[LSrcSlot])] := LId;
            end;
            if LPos + 1 < LRight then
            begin
              LNextByte := FBuffer[LPos + 1];
              Inc(FNextTotals[LId]);
              if Length(FNextBytes[LId]) = 0 then
              begin
                SetLength(FNextBytes[LId], 256);
              end;
              Inc(FNextBytes[LId][LNextByte]);
              LTargetCloud := FMatcher^.LongestAt(FBuffer, LPos + 1, LRight);
              if (LTargetCloud >= 0) and (LTargetCloud <> LId) then
              begin
                FLinks.AddHit(LId, -1, LNextByte, LTargetCloud, clsPrompt, 0, 1);
                FTrials.AddTrial(LId, -1, clsPrompt, 1);
              end;
            end;
          end;
          Inc(LPos);
        end;
      end;
    end
    else
    begin
      { Pass 2b: contextual lookback using fixed 32-entry ring, evaluated only
        for ambiguous trigger clouds so repetitive runs stay O(N). }
      LRecentCount := 0;
      for I := LBufStart to LEnd - 1 do
      begin
        LNode := 0;
        LPos := I;
        while (LPos < LRight) and (LPos - I < FMatcher^.MaxLen) do
        begin
          LNode := FMatcher^.Step(LNode, FBuffer[LPos]);
          if LNode < 0 then
          begin
            Break;
          end;
          LId := FMatcher^.TrieCloud[LNode];
          if LId >= 0 then
          begin
            if (I >= LStart) and (LPos + 1 < LRight) and (FAmbiguous <> nil) and
              FAmbiguous^[LId] then
            begin
              LNextByte := FBuffer[LPos + 1];
              LTargetCloud := FMatcher^.LongestAt(FBuffer, LPos + 1, LRight);
              if LTargetCloud = LId then
              begin
                LTargetCloud := -1;
              end;
              for LScanIdx := 0 to LRecentCount - 1 do
              begin
                LRecentIdx := LRecent[LScanIdx].CloudIdx;
                if (LRecentIdx = LId) or (LRecent[LScanIdx].EndPos >= I) then
                begin
                  Continue;
                end;
                LDist := I - LRecent[LScanIdx].EndPos - 1;
                if LDist > FMaxGap then
                begin
                  Continue;
                end;
                FLinks.AddHit(LId, LRecentIdx, LNextByte, LTargetCloud,
                  clsPrompt, LDist, 1);
                FTrials.AddTrial(LId, LRecentIdx, clsPrompt, 1);
              end;
            end;
            PushRecent(LId, I, LPos);
          end;
          Inc(LPos);
        end;
      end;
    end;
    Inc(LAt, LPart.LeftGuard + LPart.Count + LPart.RightGuard);
  end;
end;

function DecomposeSequence(const ASequence: RawByteString;
  const AMap: TSpanOwnerMap; const AMaxMembers: Integer;
  const ASupport: Int64; const APreferPrefix: RawByteString;
  out AMembers: TCloudMembers): Boolean;
var
  LLen: Integer;
  LDp: array of Integer;
  LPrev: array of Integer;
  LPos: Integer;
  LWidth: Integer;
  LMaxW: Integer;
  LSub: RawByteString;
  LIslandId: Cardinal;
  LPos3D: TIslandPosition;
  LSpans: array of RawByteString;
  LIslands: array of Cardinal;
  LCount: Integer;
  LIndex: Integer;
  LPrefixLen: Integer;
  LPrefixIsland: Cardinal;
  LSuffixSpan: RawByteString;
  LSuffixIsland: Cardinal;
  LExactIsland: Cardinal;
  LTwoIsland: Cardinal;
  LAnchor2: RawByteString;
  LHasExact: Boolean;
  LHasTwo: Boolean;

  procedure AddMember(const ASpan: RawByteString; const AIsland: Cardinal;
    const AOrdinal: Integer);
  var
    LSlot: Integer;
  begin
    if Length(AMembers) >= AMaxMembers then
    begin
      Exit;
    end;
    LSlot := Length(AMembers);
    SetLength(AMembers, LSlot + 1);
    AMembers[LSlot].Span := ASpan;
    AMembers[LSlot].IslandId := AIsland;
    AMembers[LSlot].Ordinal := AOrdinal;
    AMembers[LSlot].Support := ASupport;
    AMembers[LSlot].Trials := ASupport;
    AMembers[LSlot].Weight := CWeightScale;
  end;

  function HasSpan(const ASpan: RawByteString): Boolean;
  var
    I: Integer;
  begin
    for I := 0 to High(AMembers) do
    begin
      if AMembers[I].Span = ASpan then
      begin
        Exit(True);
      end;
    end;
    Result := False;
  end;

begin
  AMembers := nil;
  LLen := Length(ASequence);
  if (LLen = 0) or (AMap.MaxSpan = 0) then
  begin
    Exit(False);
  end;
  { If a strictly higher-support owned prefix splits this sequence cleanly into
    two owned spans, preserve that shared-prefix boundary so FindCloudsBySpan
    discovers competing extensions without opening islands. }
  LPrefixLen := Length(APreferPrefix);
  if (LPrefixLen > 0) and (LPrefixLen < LLen) and
    (Copy(ASequence, 1, LPrefixLen) = APreferPrefix) then
  begin
    LSuffixSpan := Copy(ASequence, LPrefixLen + 1, LLen - LPrefixLen);
    if AMap.Find(APreferPrefix, LPrefixIsland, LPos3D) and
      AMap.Find(LSuffixSpan, LSuffixIsland, LPos3D) then
    begin
      AddMember(APreferPrefix, LPrefixIsland, 0);
      AddMember(LSuffixSpan, LSuffixIsland, 1);
      if AMap.Find(ASequence, LExactIsland, LPos3D) and
        not HasSpan(ASequence) then
      begin
        AddMember(ASequence, LExactIsland, -1);
      end;
      if LLen > 2 then
      begin
        LAnchor2 := Copy(ASequence, 1, 2);
        if AMap.Find(LAnchor2, LTwoIsland, LPos3D) and
          not HasSpan(LAnchor2) then
        begin
          AddMember(LAnchor2, LTwoIsland, -1);
        end;
      end;
      Exit(True);
    end;
  end;
  { Minimum-span DP decomposition over owned island spans. }
  SetLength(LDp, LLen + 1);
  SetLength(LPrev, LLen + 1);
  for LPos := 1 to LLen do
  begin
    LDp[LPos] := MaxInt div 4;
    LPrev[LPos] := -1;
  end;
  LDp[0] := 0;
  LPrev[0] := 0;
  for LPos := 0 to LLen - 1 do
  begin
    if LDp[LPos] >= MaxInt div 4 then
    begin
      Continue;
    end;
    LMaxW := Min(AMap.MaxSpan, LLen - LPos);
    for LWidth := LMaxW downto 1 do
    begin
      LSub := Copy(ASequence, LPos + 1, LWidth);
      if AMap.Find(LSub, LIslandId, LPos3D) then
      begin
        if LDp[LPos] + 1 < LDp[LPos + LWidth] then
        begin
          LDp[LPos + LWidth] := LDp[LPos] + 1;
          LPrev[LPos + LWidth] := LPos;
        end;
      end;
    end;
  end;
  if (LDp[LLen] >= MaxInt div 4) or (LDp[LLen] > AMaxMembers) then
  begin
    Exit(False);
  end;
  LCount := LDp[LLen];
  SetLength(LSpans, LCount);
  SetLength(LIslands, LCount);
  LPos := LLen;
  for LIndex := LCount - 1 downto 0 do
  begin
    LSub := Copy(ASequence, LPrev[LPos] + 1, LPos - LPrev[LPos]);
    AMap.Find(LSub, LIslandId, LPos3D);
    LSpans[LIndex] := LSub;
    LIslands[LIndex] := LIslandId;
    LPos := LPrev[LPos];
  end;
  for LIndex := 0 to LCount - 1 do
  begin
    AddMember(LSpans[LIndex], LIslands[LIndex], LIndex);
  end;
  { Add unordered lookup anchors for exact sequence and 2-byte prefix when
    owned so partial prefixes ('cr', 'cran') resolve via FindCloudsBySpan. }
  LHasExact := AMap.Find(ASequence, LExactIsland, LPos3D);
  if LHasExact and not HasSpan(ASequence) then
  begin
    AddMember(ASequence, LExactIsland, -1);
  end;
  if LLen > 2 then
  begin
    LAnchor2 := Copy(ASequence, 1, 2);
    LHasTwo := AMap.Find(LAnchor2, LTwoIsland, LPos3D);
    if LHasTwo and not HasSpan(LAnchor2) then
    begin
      AddMember(LAnchor2, LTwoIsland, -1);
    end;
  end;
  Result := True;
end;

function CandidateBetter(const ALeft, ARight: TRawCandidate): Boolean;
begin
  { Relabeling-invariant total order: Gain, Support, Length, FirstSeen. }
  if ALeft.Gain <> ARight.Gain then
  begin
    Exit(ALeft.Gain > ARight.Gain);
  end;
  if ALeft.Support <> ARight.Support then
  begin
    Exit(ALeft.Support > ARight.Support);
  end;
  if Length(ALeft.Bytes) <> Length(ARight.Bytes) then
  begin
    Exit(Length(ALeft.Bytes) > Length(ARight.Bytes));
  end;
  if ALeft.FirstSource <> ARight.FirstSource then
  begin
    Exit(ALeft.FirstSource < ARight.FirstSource);
  end;
  Result := ALeft.FirstOffset < ARight.FirstOffset;
end;

procedure SortCandidates(var AItems: array of TRawCandidate;
  const ACount: Integer);

  procedure Quick(const AFirst, ALast: Integer);
  var
    LLeft: Integer;
    LRight: Integer;
    LPivot: TRawCandidate;
    LSwap: TRawCandidate;
  begin
    if AFirst >= ALast then
    begin
      Exit;
    end;
    LLeft := AFirst;
    LRight := ALast;
    LPivot := AItems[(AFirst + ALast) div 2];
    repeat
      while CandidateBetter(AItems[LLeft], LPivot) do
      begin
        Inc(LLeft);
      end;
      while CandidateBetter(LPivot, AItems[LRight]) do
      begin
        Dec(LRight);
      end;
      if LLeft <= LRight then
      begin
        LSwap := AItems[LLeft];
        AItems[LLeft] := AItems[LRight];
        AItems[LRight] := LSwap;
        Inc(LLeft);
        Dec(LRight);
      end;
    until LLeft > LRight;
    if AFirst < LRight then
    begin
      Quick(AFirst, LRight);
    end;
    if LLeft < ALast then
    begin
      Quick(LLeft, ALast);
    end;
  end;

begin
  if ACount > 1 then
  begin
    Quick(0, ACount - 1);
  end;
end;

procedure SortCloudLinks(var ALinks: TCloudLinks);
var
  I: Integer;
  J: Integer;
  LSwap: TCloudLink;

  function LinkBetter(const ALeft, ARight: TCloudLink): Boolean;
  begin
    if ALeft.Hard <> ARight.Hard then
    begin
      Exit(ALeft.Hard);
    end;
    if ALeft.Weight <> ARight.Weight then
    begin
      Exit(ALeft.Weight > ARight.Weight);
    end;
    if ALeft.Support <> ARight.Support then
    begin
      Exit(ALeft.Support > ARight.Support);
    end;
    if ALeft.Conflict <> ARight.Conflict then
    begin
      Exit(ALeft.Conflict < ARight.Conflict);
    end;
    if ALeft.ConditionCloud <> ARight.ConditionCloud then
    begin
      Exit(ALeft.ConditionCloud < ARight.ConditionCloud);
    end;
    if ALeft.TargetCloud <> ARight.TargetCloud then
    begin
      Exit(ALeft.TargetCloud < ARight.TargetCloud);
    end;
    Result := ALeft.TargetIsland < ARight.TargetIsland;
  end;

begin
  for I := 0 to High(ALinks) - 1 do
  begin
    for J := I + 1 to High(ALinks) do
    begin
      if LinkBetter(ALinks[J], ALinks[I]) then
      begin
        LSwap := ALinks[I];
        ALinks[I] := ALinks[J];
        ALinks[J] := LSwap;
      end;
    end;
  end;
end;

function ComputeLinkWeight(const ASupport, ATrials, ABaseSupport,
  ABaseTotal: Int64): Integer;
var
  LShrunk: Int64;
  LPBase: Int64;
  LPCond: Int64;
  LLift: Int64;
  LScore: Int64;
begin
  if (ASupport <= 0) or (ATrials <= 0) or (ABaseTotal <= 0) then
  begin
    Exit(0);
  end;
  LShrunk := (ASupport * CWeightScale) div (ATrials + 1);
  LPCond := (ASupport * CWeightScale) div ATrials;
  LPBase := (ABaseSupport * CWeightScale) div ABaseTotal;
  if (LPCond > LPBase) and (LPBase < CWeightScale) then
  begin
    LLift := ((LPCond - LPBase) * CWeightScale) div (CWeightScale - LPBase);
  end
  else
  begin
    LLift := 0;
  end;
  LScore := (LShrunk * (500000 + LLift div 2)) div CWeightScale;
  if LScore < 0 then
  begin
    LScore := 0;
  end;
  if LScore > CWeightScale then
  begin
    LScore := CWeightScale;
  end;
  Result := Integer(LScore);
end;

function CloudCentroidFromMembers(const ACloud: TMuseCloud;
  const AMap: TSpanOwnerMap; const ACloudIndex: Integer): TIslandPosition;
var
  LSumX: Int64;
  LSumY: Int64;
  LSumZ: Int64;
  LMass: Int64;
  LMember: TCloudMember;
  LIslandId: Cardinal;
  LPos: TIslandPosition;
  LW: Int64;
  LSig: QWord;
begin
  LSumX := 0;
  LSumY := 0;
  LSumZ := 0;
  LMass := 0;
  for LMember in ACloud.Members do
  begin
    if AMap.Find(LMember.Span, LIslandId, LPos) and LPos.Placed then
    begin
      LW := Max(Int64(1), Int64(LMember.Weight));
      Inc(LSumX, Int64(LPos.X) * LW);
      Inc(LSumY, Int64(LPos.Y) * LW);
      Inc(LSumZ, Int64(LPos.Z) * LW);
      Inc(LMass, LW);
    end;
  end;
  if LMass > 0 then
  begin
    Result.X := Integer(LSumX div LMass);
    Result.Y := Integer(LSumY div LMass);
    Result.Z := Integer(LSumZ div LMass);
    Result.Placed := True;
    Exit;
  end;
  { Relabeling-invariant structural anchor fallback when islands are unplaced. }
  LSig := MixSignature(QWord(Length(ACloud.Sequence)),
    QWord(Length(ACloud.Members)));
  LSig := MixSignature(LSig, QWord(Ord(ACloud.Kind) + 1));
  LSig := MixSignature(LSig, QWord(ACloud.Support));
  LSig := MixSignature(LSig, QWord(ACloudIndex + 1));
  Result := StructuralAnchor(LSig);
end;

procedure RelaxAndEvolveClouds(var AClouds: TMuseClouds;
  const AMap: TSpanOwnerMap; const AOptions: TCloudLearnOptions;
  var AStats: TCloudLearnStats);
var
  LPoints: TPositions;
  LEdges: TAttractions;
  LEdgeCount: Integer;
  I: Integer;
  J: Integer;
  K: Integer;
  M: Integer;
  LShared: Integer;
  LUnion: Integer;
  LWeight: Int64;
  LLink: TCloudLink;
  LMerged: array of Boolean;
  LIdMap: array of Cardinal;
  LOut: TMuseClouds;
  LNewId: Cardinal;
  LSplitAdded: TMuseClouds;
  LSplitCloud: TMuseCloud;
  LTargets: array of RawByteString;
  LHasDistinctTargets: Boolean;
  LChanged: Boolean;
  LSynAdded: TMuseClouds;
  LSynCloud: TMuseCloud;
  LCondA: Integer;
  LCondB: Integer;
  LLinkA: TCloudLink;
  LLinkB: TCloudLink;
  LSeqA: RawByteString;
  LSeqB: RawByteString;
  LSynIdx: Integer;
  LSynExists: Boolean;
  LConflictConds: array of Cardinal;
  LTargetIdx: Integer;
  LNewLink: TCloudLink;

  function RawContains(const AHaystack, ANeedle: RawByteString): Boolean;
  var
    LP: Integer;
  begin
    if (Length(ANeedle) = 0) or (Length(ANeedle) > Length(AHaystack)) then
    begin
      Exit(False);
    end;
    for LP := 1 to Length(AHaystack) - Length(ANeedle) + 1 do
    begin
      if CompareMem(@AHaystack[LP], @ANeedle[1], Length(ANeedle)) then
      begin
        Exit(True);
      end;
    end;
    Result := False;
  end;

  procedure AddUniqueMember(var AMembers: TCloudMembers;
    const ASource: TCloudMember);
  var
    LI: Integer;
    LSlot: Integer;
  begin
    if Length(AMembers) >= AOptions.MaxMembersPerCloud then
    begin
      Exit;
    end;
    for LI := 0 to High(AMembers) do
    begin
      if AMembers[LI].Span = ASource.Span then
      begin
        Exit;
      end;
    end;
    LSlot := Length(AMembers);
    SetLength(AMembers, LSlot + 1);
    AMembers[LSlot] := ASource;
    AMembers[LSlot].Ordinal := -1;
  end;

  procedure AddAttraction(const ALeft, ARight: Integer; const AWeight: Int64);
  begin
    if (ALeft < 0) or (ARight < 0) or (ALeft = ARight) or (AWeight < 1000) then
    begin
      Exit;
    end;
    if LEdgeCount = Length(LEdges) then
    begin
      SetLength(LEdges, Max(32, LEdgeCount * 2));
    end;
    LEdges[LEdgeCount].Left := ALeft;
    LEdges[LEdgeCount].Right := ARight;
    LEdges[LEdgeCount].Weight := AWeight;
    Inc(LEdgeCount);
  end;

  function CloudTargetMatch(const ALeft, ARight: TMuseCloud): Boolean;
  var
    LI: Integer;
    LJ: Integer;
    LFound: Boolean;
  begin
    if (Length(ALeft.Links) = 0) and (Length(ARight.Links) = 0) then
    begin
      Exit(True);
    end;
    if Length(ALeft.Links) <> Length(ARight.Links) then
    begin
      Exit(False);
    end;
    for LI := 0 to High(ALeft.Links) do
    begin
      if ALeft.Links[LI].Conflict > 0 then
      begin
        Exit(False);
      end;
      LFound := False;
      for LJ := 0 to High(ARight.Links) do
      begin
        if (ALeft.Links[LI].TargetSpan = ARight.Links[LJ].TargetSpan) and
          (ARight.Links[LJ].Conflict = 0) then
        begin
          LFound := True;
          Break;
        end;
      end;
      if not LFound then
      begin
        Exit(False);
      end;
    end;
    Result := True;
  end;

  procedure BuildCloudEdges;
  var
    LI: Integer;
    LJ: Integer;
    LK: Integer;
    LM: Integer;
  begin
    LEdgeCount := 0;
    LEdges := nil;
    for LI := 0 to High(AClouds) do
    begin
      for LLink in AClouds[LI].Links do
      begin
        if (LLink.ConditionCloud > 0) and
          (LLink.ConditionCloud <= Cardinal(Length(AClouds))) then
        begin
          AddAttraction(LI, Integer(LLink.ConditionCloud) - 1,
            Max(Int64(100000), Int64(LLink.Weight)));
        end;
        if (LLink.TargetCloud > 0) and
          (LLink.TargetCloud <= Cardinal(Length(AClouds))) then
        begin
          AddAttraction(LI, Integer(LLink.TargetCloud) - 1,
            Max(Int64(100000), Int64(LLink.Weight)));
        end;
      end;
      if Length(AClouds) <= 256 then
      begin
        for LJ := LI + 1 to High(AClouds) do
        begin
          LShared := 0;
          for LK := 0 to High(AClouds[LI].Members) do
          begin
            for LM := 0 to High(AClouds[LJ].Members) do
            begin
              if AClouds[LI].Members[LK].Span = AClouds[LJ].Members[LM].Span then
              begin
                Inc(LShared);
                Break;
              end;
            end;
          end;
          if LShared > 0 then
          begin
            LUnion := Length(AClouds[LI].Members) +
              Length(AClouds[LJ].Members) - LShared;
            if LUnion > 0 then
            begin
              LWeight := (Int64(LShared) * 500000) div LUnion;
              AddAttraction(LI, LJ, LWeight);
            end;
          end;
        end;
      end;
    end;
    SetLength(LEdges, LEdgeCount);
  end;

  procedure CompactAndRemap;
  var
    LI: Integer;
    LJ: Integer;
    LOldId: Cardinal;
    LKeepLinks: TCloudLinks;
    LCountLinks: Integer;
  begin
    SetLength(LIdMap, Length(AClouds) + 1);
    FillChar(LIdMap[0], Length(LIdMap) * SizeOf(Cardinal), 0);
    LNewId := 0;
    LOut := nil;
    for LI := 0 to High(AClouds) do
    begin
      if LMerged[LI] then
      begin
        Continue;
      end;
      Inc(LNewId);
      LIdMap[AClouds[LI].Id] := LNewId;
      SetLength(LOut, LNewId);
      LOut[LNewId - 1] := AClouds[LI];
      LOut[LNewId - 1].Id := LNewId;
    end;
    for LI := 0 to High(LOut) do
    begin
      LKeepLinks := nil;
      LCountLinks := 0;
      for LJ := 0 to High(LOut[LI].Links) do
      begin
        LLink := LOut[LI].Links[LJ];
        if LLink.ConditionCloud > 0 then
        begin
          LOldId := LLink.ConditionCloud;
          if (LOldId < Cardinal(Length(LIdMap))) and (LIdMap[LOldId] > 0) then
          begin
            LLink.ConditionCloud := LIdMap[LOldId];
          end
          else
          begin
            Continue;
          end;
        end;
        if LLink.TargetCloud > 0 then
        begin
          LOldId := LLink.TargetCloud;
          if (LOldId < Cardinal(Length(LIdMap))) and (LIdMap[LOldId] > 0) then
          begin
            LLink.TargetCloud := LIdMap[LOldId];
          end
          else
          begin
            LLink.TargetCloud := 0;
          end;
        end;
        if (LLink.TargetCloud = 0) and (LLink.TargetIsland = 0) then
        begin
          Continue;
        end;
        SetLength(LKeepLinks, LCountLinks + 1);
        LKeepLinks[LCountLinks] := LLink;
        Inc(LCountLinks);
      end;
      LOut[LI].Links := LKeepLinks;
    end;
    AClouds := LOut;
  end;

begin
  if Length(AClouds) = 0 then
  begin
    Exit;
  end;
  SetLength(LPoints, Length(AClouds));
  for I := 0 to High(AClouds) do
  begin
    LPoints[I] := CloudCentroidFromMembers(AClouds[I], AMap, I);
    AClouds[I].Position := LPoints[I];
  end;
  BuildCloudEdges;
  if Length(LEdges) > 0 then
  begin
    RelaxPositions(LPoints, LEdges);
    Inc(AStats.DriftRounds);
    for I := 0 to High(AClouds) do
    begin
      AClouds[I].Position := LPoints[I];
    end;
  end;
  { Evaluate cloud merges for non-sequence context/hybrid clouds with high
    member overlap (>= 2/3) and zero conflicting targets. }
  LChanged := False;
  SetLength(LMerged, Length(AClouds));
  FillChar(LMerged[0], Length(LMerged) * SizeOf(Boolean), 0);
  if Length(AClouds) <= 512 then
  begin
    for I := 0 to High(AClouds) do
    begin
      if LMerged[I] or (AClouds[I].Kind = ckSequence) then
      begin
        Continue;
      end;
      for J := I + 1 to High(AClouds) do
      begin
        if LMerged[J] or (AClouds[J].Kind <> AClouds[I].Kind) or
          (AClouds[I].Sequence <> AClouds[J].Sequence) then
        begin
          Continue;
        end;
        LShared := 0;
        for K := 0 to High(AClouds[I].Members) do
        begin
          for M := 0 to High(AClouds[J].Members) do
          begin
            if AClouds[I].Members[K].Span = AClouds[J].Members[M].Span then
            begin
              Inc(LShared);
              Break;
            end;
          end;
        end;
        LUnion := Length(AClouds[I].Members) +
          Length(AClouds[J].Members) - LShared;
        if (LUnion > 0) and (LShared * 3 >= LUnion * 2) and
          CloudTargetMatch(AClouds[I], AClouds[J]) then
        begin
          AClouds[I].Position := Centroid(AClouds[I].Position,
            AClouds[J].Position, Max(Int64(1), AClouds[I].Support),
            Max(Int64(1), AClouds[J].Support));
          Inc(AClouds[I].Support, AClouds[J].Support);
          for M := 0 to High(AClouds[J].Members) do
          begin
            if Length(AClouds[I].Members) >= AOptions.MaxMembersPerCloud then
            begin
              Break;
            end;
            LHasDistinctTargets := False;
            for K := 0 to High(AClouds[I].Members) do
            begin
              if AClouds[I].Members[K].Span = AClouds[J].Members[M].Span then
              begin
                LHasDistinctTargets := True;
                Break;
              end;
            end;
            if not LHasDistinctTargets then
            begin
              K := Length(AClouds[I].Members);
              SetLength(AClouds[I].Members, K + 1);
              AClouds[I].Members[K] := AClouds[J].Members[M];
              AClouds[I].Members[K].Ordinal := -1;
            end;
          end;
          { Redirect links referencing merged cloud J to surviving cloud I. }
          for K := 0 to High(AClouds) do
          begin
            for M := 0 to High(AClouds[K].Links) do
            begin
              if AClouds[K].Links[M].ConditionCloud = AClouds[J].Id then
              begin
                AClouds[K].Links[M].ConditionCloud := AClouds[I].Id;
              end;
              if AClouds[K].Links[M].TargetCloud = AClouds[J].Id then
              begin
                AClouds[K].Links[M].TargetCloud := AClouds[I].Id;
              end;
            end;
          end;
          LMerged[J] := True;
          Inc(AStats.CloudMerges);
          LChanged := True;
        end;
      end;
    end;
  end;
  if LChanged then
  begin
    CompactAndRemap;
  end;
  { Merge disjoint zero-conflict contextual cue clouds that predict the same
    (Trigger, TargetSpan) into a shared unordered ckContext equivalence cloud. }
  LSynAdded := nil;
  if Length(AClouds) <= 512 then
  begin
    for I := 0 to High(AClouds) do
    begin
      if (AClouds[I].Kind <> ckSequence) or (Length(AClouds[I].Links) < 2) then
      begin
        Continue;
      end;
      for J := 0 to High(AClouds[I].Links) - 1 do
      begin
        LLinkA := AClouds[I].Links[J];
        if (LLinkA.ConditionCloud = 0) or (LLinkA.Scope <> clsPrompt) or
          (LLinkA.Conflict > 0) or (LLinkA.Support < AOptions.MinSupport) or
          (LLinkA.TargetSpan = '') then
        begin
          Continue;
        end;
        LCondA := Integer(LLinkA.ConditionCloud) - 1;
        if (LCondA < 0) or (LCondA > High(AClouds)) or
          (AClouds[LCondA].Kind <> ckSequence) then
        begin
          Continue;
        end;
        LSeqA := AClouds[LCondA].Sequence;
        for K := J + 1 to High(AClouds[I].Links) do
        begin
          if Length(AClouds) + Length(LSynAdded) >= AOptions.MaxClouds then
          begin
            Break;
          end;
          LLinkB := AClouds[I].Links[K];
          if (LLinkB.ConditionCloud = 0) or
            (LLinkB.ConditionCloud = LLinkA.ConditionCloud) or
            (LLinkB.Scope <> clsPrompt) or (LLinkB.Conflict > 0) or
            (LLinkB.Support < AOptions.MinSupport) or
            (LLinkB.TargetSpan <> LLinkA.TargetSpan) then
          begin
            Continue;
          end;
          LCondB := Integer(LLinkB.ConditionCloud) - 1;
          if (LCondB < 0) or (LCondB > High(AClouds)) or
            (AClouds[LCondB].Kind <> ckSequence) then
          begin
            Continue;
          end;
          LSeqB := AClouds[LCondB].Sequence;
          if RawContains(LSeqA, LSeqB) or RawContains(LSeqB, LSeqA) then
          begin
            Continue;
          end;
          { Deduplicate equivalent cue pair across overlapping triggers. }
          LSynExists := False;
          for LSynIdx := 0 to High(LSynAdded) do
          begin
            if (Length(LSynAdded[LSynIdx].Members) >= 2) and
              ((LSynAdded[LSynIdx].Members[0].Span =
              AClouds[LCondA].Members[0].Span) or
              (LSynAdded[LSynIdx].Members[0].Span = LSeqA)) and
              ((LSynAdded[LSynIdx].Members[1].Span =
              AClouds[LCondB].Members[0].Span) or
              (LSynAdded[LSynIdx].Members[1].Span = LSeqB)) then
            begin
              LSynExists := True;
              Break;
            end;
          end;
          if LSynExists then
          begin
            Continue;
          end;
          LSynCloud := Default(TMuseCloud);
          LSynCloud.Id := Cardinal(Length(AClouds) + Length(LSynAdded) + 1);
          LSynCloud.Level := 1;
          LSynCloud.Kind := ckContext;
          LSynCloud.Sequence := '';
          LSynCloud.Support := AClouds[LCondA].Support + AClouds[LCondB].Support;
          LSynCloud.DescriptionGain := AClouds[LCondA].DescriptionGain +
            AClouds[LCondB].DescriptionGain;
          LSynCloud.Position := Centroid(AClouds[LCondA].Position,
            AClouds[LCondB].Position, Max(Int64(1), AClouds[LCondA].Support),
            Max(Int64(1), AClouds[LCondB].Support));
          for M := 0 to High(AClouds[LCondA].Members) do
          begin
            AddUniqueMember(LSynCloud.Members, AClouds[LCondA].Members[M]);
          end;
          for M := 0 to High(AClouds[LCondB].Members) do
          begin
            AddUniqueMember(LSynCloud.Members, AClouds[LCondB].Members[M]);
          end;
          if Length(LSynCloud.Members) < 2 then
          begin
            Continue;
          end;
          SetLength(LSynAdded, Length(LSynAdded) + 1);
          LSynAdded[High(LSynAdded)] := LSynCloud;
          if Length(AClouds[I].Links) < AOptions.MaxLinksPerCloud then
          begin
            LNewLink := LLinkA;
            LNewLink.ConditionCloud := LSynCloud.Id;
            LNewLink.Support := LLinkA.Support + LLinkB.Support;
            LNewLink.Trials := LLinkA.Trials + LLinkB.Trials;
            LNewLink.Conflict := 0;
            LNewLink.MinDistance := Min(LLinkA.MinDistance, LLinkB.MinDistance);
            LNewLink.MaxDistance := Max(LLinkA.MaxDistance, LLinkB.MaxDistance);
            LNewLink.Weight := Max(LLinkA.Weight, LLinkB.Weight);
            LNewLink.Hard := LNewLink.TargetCloud = 0;
            SetLength(AClouds[I].Links, Length(AClouds[I].Links) + 1);
            AClouds[I].Links[High(AClouds[I].Links)] := LNewLink;
          end;
          Inc(AStats.CloudMerges);
          LChanged := True;
          Break;
        end;
      end;
    end;
  end;
  if Length(LSynAdded) > 0 then
  begin
    K := Length(AClouds);
    SetLength(AClouds, K + Length(LSynAdded));
    for I := 0 to High(LSynAdded) do
    begin
      AClouds[K + I] := LSynAdded[I];
      AClouds[K + I].Id := Cardinal(K + I + 1);
    end;
  end;
  { Evaluate cloud splits when a context/hybrid cloud carries contrary
    competing targets (Conflict > 0 with >= 2 distinct targets and room in
    MaxClouds), or when a condition cloud splits across competing lifted
    targets on a trigger. }
  LSplitAdded := nil;
  LConflictConds := nil;
  for I := 0 to High(AClouds) do
  begin
    if Length(AClouds) + Length(LSplitAdded) >= AOptions.MaxClouds then
    begin
      Break;
    end;
    if (AClouds[I].Kind = ckSequence) and (Length(AClouds[I].Links) >= 2) then
    begin
      for J := 0 to High(AClouds[I].Links) do
      begin
        LLinkA := AClouds[I].Links[J];
        if (LLinkA.ConditionCloud = 0) or (LLinkA.Conflict <= 0) or
          (LLinkA.Support < AOptions.MinSupport) or (LLinkA.TargetSpan = '') then
        begin
          Continue;
        end;
        LSynExists := False;
        for K := 0 to High(LConflictConds) do
        begin
          if LConflictConds[K] = LLinkA.ConditionCloud then
          begin
            LSynExists := True;
            Break;
          end;
        end;
        if LSynExists then
        begin
          Continue;
        end;
        LTargets := nil;
        SetLength(LTargets, 1);
        LTargets[0] := LLinkA.TargetSpan;
        for K := J + 1 to High(AClouds[I].Links) do
        begin
          if (AClouds[I].Links[K].ConditionCloud = LLinkA.ConditionCloud) and
            (AClouds[I].Links[K].Conflict > 0) and
            (AClouds[I].Links[K].Support >= AOptions.MinSupport) and
            (AClouds[I].Links[K].TargetSpan <> '') then
          begin
            LHasDistinctTargets := False;
            for M := 0 to High(LTargets) do
            begin
              if LTargets[M] = AClouds[I].Links[K].TargetSpan then
              begin
                LHasDistinctTargets := True;
                Break;
              end;
            end;
            if not LHasDistinctTargets then
            begin
              SetLength(LTargets, Length(LTargets) + 1);
              LTargets[High(LTargets)] := AClouds[I].Links[K].TargetSpan;
            end;
          end;
        end;
        if (Length(LTargets) >= 2) and
          (Length(AClouds) + Length(LSplitAdded) + 2 <= AOptions.MaxClouds) then
        begin
          LCondA := Integer(LLinkA.ConditionCloud) - 1;
          if (LCondA >= 0) and (LCondA <= High(AClouds)) and
            (Length(AClouds[LCondA].Members) > 0) then
          begin
            SetLength(LConflictConds, Length(LConflictConds) + 1);
            LConflictConds[High(LConflictConds)] := LLinkA.ConditionCloud;
            for LTargetIdx := 0 to 1 do
            begin
              LSplitCloud := Default(TMuseCloud);
              LSplitCloud.Id := Cardinal(Length(AClouds) +
                Length(LSplitAdded) + 1);
              LSplitCloud.Level := 1;
              LSplitCloud.Kind := ckHybrid;
              LSplitCloud.Sequence := AClouds[LCondA].Sequence;
              LSplitCloud.Support := AClouds[LCondA].Support;
              LSplitCloud.DescriptionGain := AClouds[LCondA].DescriptionGain;
              LSplitCloud.Position := AClouds[LCondA].Position;
              LSplitCloud.Members := Copy(AClouds[LCondA].Members);
              for K := 0 to High(AClouds[I].Links) do
              begin
                if (AClouds[I].Links[K].ConditionCloud = LLinkA.ConditionCloud) and
                  (AClouds[I].Links[K].TargetSpan = LTargets[LTargetIdx]) then
                begin
                  LNewLink := AClouds[I].Links[K];
                  LNewLink.ConditionCloud := 0;
                  LNewLink.Hard := False;
                  SetLength(LSplitCloud.Links, Length(LSplitCloud.Links) + 1);
                  LSplitCloud.Links[High(LSplitCloud.Links)] := LNewLink;
                end;
              end;
              SetLength(LSplitAdded, Length(LSplitAdded) + 1);
              LSplitAdded[High(LSplitAdded)] := LSplitCloud;
            end;
            Inc(AStats.CloudSplits);
            LChanged := True;
          end;
        end;
      end;
      Continue;
    end;
    if (AClouds[I].Kind = ckSequence) or (Length(AClouds[I].Links) < 2) then
    begin
      Continue;
    end;
    LTargets := nil;
    for J := 0 to High(AClouds[I].Links) do
    begin
      if AClouds[I].Links[J].Conflict > 0 then
      begin
        LHasDistinctTargets := False;
        for K := 0 to High(LTargets) do
        begin
          if LTargets[K] = AClouds[I].Links[J].TargetSpan then
          begin
            LHasDistinctTargets := True;
            Break;
          end;
        end;
        if not LHasDistinctTargets then
        begin
          SetLength(LTargets, Length(LTargets) + 1);
          LTargets[High(LTargets)] := AClouds[I].Links[J].TargetSpan;
        end;
      end;
    end;
    if Length(LTargets) >= 2 then
    begin
      LSplitCloud := AClouds[I];
      LSplitCloud.Id := Cardinal(Length(AClouds) + Length(LSplitAdded) + 1);
      LSplitCloud.Links := nil;
      K := 0;
      for J := 0 to High(AClouds[I].Links) do
      begin
        if AClouds[I].Links[J].TargetSpan = LTargets[1] then
        begin
          SetLength(LSplitCloud.Links, Length(LSplitCloud.Links) + 1);
          LSplitCloud.Links[High(LSplitCloud.Links)] := AClouds[I].Links[J];
        end
        else
        begin
          AClouds[I].Links[K] := AClouds[I].Links[J];
          Inc(K);
        end;
      end;
      SetLength(AClouds[I].Links, K);
      SetLength(LSplitAdded, Length(LSplitAdded) + 1);
      LSplitAdded[High(LSplitAdded)] := LSplitCloud;
      Inc(AStats.CloudSplits);
      LChanged := True;
    end;
  end;
  if Length(LSplitAdded) > 0 then
  begin
    K := Length(AClouds);
    SetLength(AClouds, K + Length(LSplitAdded));
    for I := 0 to High(LSplitAdded) do
    begin
      AClouds[K + I] := LSplitAdded[I];
      AClouds[K + I].Id := Cardinal(K + I + 1);
    end;
  end;
  { Recompute centroids and neighboring forces after merges or splits. }
  if LChanged then
  begin
    SetLength(LPoints, Length(AClouds));
    for I := 0 to High(AClouds) do
    begin
      LPoints[I] := AClouds[I].Position;
    end;
    BuildCloudEdges;
    if Length(LEdges) > 0 then
    begin
      RelaxPositionsPasses(LPoints, LEdges, 4);
      Inc(AStats.DriftRounds);
      for I := 0 to High(AClouds) do
      begin
        AClouds[I].Position := LPoints[I];
      end;
    end;
  end;
end;

procedure RemapCloudIslands(var AClouds: TMuseClouds;
  const AIslands: TMuseIslands);
var
  LMap: TSpanOwnerMap;
  I: Integer;
  J: Integer;
  LKeep: Integer;
  LIslandId: Cardinal;
  LPos: TIslandPosition;
  LValidIslands: array of Cardinal;

  function IslandExists(const AId: Cardinal): Boolean;
  var
    K: Integer;
  begin
    for K := 0 to High(LValidIslands) do
    begin
      if LValidIslands[K] = AId then
      begin
        Exit(True);
      end;
    end;
    Result := False;
  end;

begin
  LMap.Init(AIslands);
  SetLength(LValidIslands, Length(AIslands));
  for I := 0 to High(AIslands) do
  begin
    LValidIslands[I] := AIslands[I].Id;
  end;
  for I := 0 to High(AClouds) do
  begin
    for J := 0 to High(AClouds[I].Members) do
    begin
      if LMap.Find(AClouds[I].Members[J].Span, LIslandId, LPos) then
      begin
        AClouds[I].Members[J].IslandId := LIslandId;
      end;
    end;
    LKeep := 0;
    for J := 0 to High(AClouds[I].Links) do
    begin
      if AClouds[I].Links[J].TargetSpan <> '' then
      begin
        if LMap.Find(AClouds[I].Links[J].TargetSpan, LIslandId, LPos) and
          (LIslandId > 0) then
        begin
          AClouds[I].Links[J].TargetIsland := LIslandId;
        end
        else
        begin
          AClouds[I].Links[J].TargetIsland := 0;
          AClouds[I].Links[J].TargetSpan := '';
        end;
      end
      else if (AClouds[I].Links[J].TargetIsland > 0) and
        not IslandExists(AClouds[I].Links[J].TargetIsland) then
      begin
        AClouds[I].Links[J].TargetIsland := 0;
      end;
      if (AClouds[I].Links[J].TargetCloud > 0) or
        (AClouds[I].Links[J].TargetIsland > 0) then
      begin
        if LKeep <> J then
        begin
          AClouds[I].Links[LKeep] := AClouds[I].Links[J];
        end;
        Inc(LKeep);
      end;
    end;
    SetLength(AClouds[I].Links, LKeep);
  end;
end;

function LearnClouds(const ASources: array of TLearningSource;
  const AIslands: TMuseIslands; const AOptions: TCloudLearnOptions;
  out AStats: TCloudLearnStats): TMuseClouds;
var
  LOptions: TCloudLearnOptions;
  LMap: TSpanOwnerMap;
  LTape: TStream;
  LSlices: TSourceSlices;
  LBlocks: TBlockSlices;
  LTotalBytes: Int64;
  LUseDisk: Boolean;
  LBuffer: array[0..16383] of Byte;
  LRead: Integer;
  LRemain: Int64;
  I: Integer;
  J: Integer;
  K: Integer;
  LStride: Integer;
  LCandMap: TCandidateMap;
  LFiltered: array of TRawCandidate;
  LFilterCount: Integer;
  LMaxSeqClouds: Integer;
  LSeqStrings: array of RawByteString;
  LSeqMatcher: TSeqMatcher;
  LSupport: array of Int64;
  LNextTotals: array of Int64;
  LNextBytes: array of array of Int64;
  LLinksAgg: TContextAggMap;
  LTrialsAgg: TTrialAggMap;
  LSourceClouds: array of array of Integer;
  LMembers: TCloudMembers;
  LPreferPrefix: RawByteString;
  LPrefBestSup: Int64;
  LPrefIdx: Integer;
  LPrefixCandidate: RawByteString;
  LIslandId: Cardinal;
  LPos3D: TIslandPosition;
  LLink: TCloudLink;
  LTgtSpan: RawByteString;
  LTgtIsland: Cardinal;
  LMaxNextCount: Int64;
  LDistinctNext: Integer;
  LBaseCount: Int64;
  LTrials: Int64;
  LConflict: Int64;
  LIsAmbiguous: TBooleanArray;
  LHasAmbiguous: Boolean;
  LHasSingleZeroConflict: TBooleanArray;
  LCloudIdx: Integer;
  LSubSpan: RawByteString;
  LBaseFilterCount: Integer;
  LAfterLeftCount: Integer;
  LBestJ: Integer;
  LBestLen: Integer;
  LBestPos: Integer;
  LBestSup: Int64;
  LHasUnresolved: Boolean;

  procedure BuildTapeAndBlocks;
  var
    LSrcIdx: Integer;
    LSrcBytes: Int64;
    LSliceIdx: Integer;
    LPos: Int64;
    LBlockIdx: Integer;
    LChunk: Int64;
    LMem: TMemoryStream;
  begin
    LTotalBytes := 0;
    LSlices := nil;
    LUseDisk := False;
    LTape := TMemoryStream.Create;
    for LSrcIdx := 0 to High(ASources) do
    begin
      if (not ASources[LSrcIdx].Selected) or (ASources[LSrcIdx].Stream = nil) then
      begin
        Continue;
      end;
      if LTotalBytes >= LOptions.MaxScratchBytes then
      begin
        Break;
      end;
      LSrcBytes := 0;
      LSliceIdx := Length(LSlices);
      SetLength(LSlices, LSliceIdx + 1);
      LSlices[LSliceIdx].SourceIndex := LSrcIdx;
      LSlices[LSliceIdx].TapeOffset := LTotalBytes;
      repeat
        LRemain := LOptions.MaxScratchBytes - LTotalBytes;
        if LRemain <= 0 then
        begin
          Break;
        end;
        LRead := ASources[LSrcIdx].Stream.Read(LBuffer[0],
          Integer(Min(Int64(SizeOf(LBuffer)), LRemain)));
        if LRead <= 0 then
        begin
          Break;
        end;
        if (not LUseDisk) and (LTotalBytes + LRead > CCloudMemoryTape) then
        begin
          LMem := TMemoryStream(LTape);
          LTape := CreateCloudScratchFile;
          if LMem.Size > 0 then
          begin
            LMem.Position := 0;
            LTape.CopyFrom(LMem, LMem.Size);
          end;
          LMem.Free;
          LUseDisk := True;
        end;
        LTape.WriteBuffer(LBuffer[0], LRead);
        Inc(LTotalBytes, LRead);
        Inc(LSrcBytes, LRead);
      until False;
      LSlices[LSliceIdx].Length := LSrcBytes;
    end;
    if LUseDisk then
    begin
      AStats.ScratchBytes := LTape.Size;
    end;
    { Partition tape into deterministic source-aligned blocks <= 1 MiB. }
    LBlocks := nil;
    LBlockIdx := 0;
    for LSliceIdx := 0 to High(LSlices) do
    begin
      if LSlices[LSliceIdx].Length <= 0 then
      begin
        Continue;
      end;
      LPos := 0;
      while LPos < LSlices[LSliceIdx].Length do
      begin
        LChunk := Min(Int64(CCloudBlockSize), LSlices[LSliceIdx].Length - LPos);
        SetLength(LBlocks, LBlockIdx + 1);
        LBlocks[LBlockIdx].SourceSlot := LSliceIdx;
        LBlocks[LBlockIdx].SourceOffset := LPos;
        LBlocks[LBlockIdx].TapeOffset := LSlices[LSliceIdx].TapeOffset + LPos;
        LBlocks[LBlockIdx].LeftGuard := Integer(Min(LPos,
          Int64(LOptions.MaxGapBytes + LOptions.MaxSequenceBytes)));
        LBlocks[LBlockIdx].Count := Integer(LChunk);
        LBlocks[LBlockIdx].RightGuard := Integer(Min(
          LSlices[LSliceIdx].Length - (LPos + LChunk),
          Int64(LOptions.MaxSequenceBytes)));
        LBlocks[LBlockIdx].IsLast := (LPos + LChunk) = LSlices[LSliceIdx].Length;
        Inc(LBlockIdx);
        Inc(LPos, LChunk);
      end;
    end;
  end;

  procedure ReadBlocksToWorker(const AFirst, ALast: Integer;
    out ABuffer: TBytes; out AParts: TBlockSlices);
  var
    LTotalBuf: Integer;
    LB: Integer;
    LAt: Integer;
    LNeed: Integer;
  begin
    SetLength(AParts, ALast - AFirst + 1);
    LTotalBuf := 0;
    for LB := AFirst to ALast do
    begin
      AParts[LB - AFirst] := LBlocks[LB];
      Inc(LTotalBuf, LBlocks[LB].LeftGuard + LBlocks[LB].Count +
        LBlocks[LB].RightGuard);
    end;
    SetLength(ABuffer, LTotalBuf);
    LAt := 0;
    for LB := AFirst to ALast do
    begin
      LNeed := LBlocks[LB].LeftGuard + LBlocks[LB].Count + LBlocks[LB].RightGuard;
      LTape.Position := LBlocks[LB].TapeOffset - LBlocks[LB].LeftGuard;
      LTape.ReadBuffer(ABuffer[LAt], LNeed);
      Inc(LAt, LNeed);
    end;
  end;

  procedure RunDiscoveryPass;
  var
    LWorkers: array of TDiscoverWorker;
    LBatch: Integer;
    LBlock: Integer;
    LW: Integer;
    LIdx: Integer;
    LItem: TRawCandidate;
    LSlot: Integer;
  begin
    LCandMap.Init(512);
    if Length(LBlocks) = 0 then
    begin
      Exit;
    end;
    LStride := Integer(Max(Int64(1),
      Min(Int64(128), (LTotalBytes + 65535) div 65536)));
    LBlock := 0;
    while LBlock < Length(LBlocks) do
    begin
      LBatch := Min(LOptions.Workers, Length(LBlocks) - LBlock);
      SetLength(LWorkers, LBatch);
      try
        for LW := 0 to LBatch - 1 do
        begin
          LWorkers[LW] := TDiscoverWorker.Create(True);
          LWorkers[LW].FMaxSeq := LOptions.MaxSequenceBytes;
          LWorkers[LW].FMaxGap := LOptions.MaxGapBytes;
          LWorkers[LW].FStride := LStride;
          ReadBlocksToWorker(LBlock + LW, LBlock + LW,
            LWorkers[LW].FBuffer, LWorkers[LW].FParts);
          LWorkers[LW].Start;
        end;
        for LW := 0 to LBatch - 1 do
        begin
          LWorkers[LW].WaitFor;
          if Assigned(LWorkers[LW].FatalException) then
          begin
            if LWorkers[LW].FatalException is Exception then
            begin
              raise EInOutError.Create('Cloud discovery worker failed: ' +
                Exception(LWorkers[LW].FatalException).Message);
            end;
            raise EInOutError.Create('Cloud discovery worker failed');
          end;
          { Merge in deterministic block order for exact worker parity. }
          for LIdx := 0 to LWorkers[LW].FMap.Count - 1 do
          begin
            LItem := LWorkers[LW].FMap.Items[LIdx];
            LSlot := LCandMap.AddOrUpdate(LItem.Bytes, LItem.FirstSource,
              LItem.FirstOffset, LItem.LastLeftByte, LItem.LastRightByte,
              LItem.Support);
            if LSlot >= 0 then
            begin
              if LItem.RightDistinct >= 2 then
              begin
                LCandMap.Items[LSlot].RightDistinct := 2;
              end;
              if LItem.LeftDistinct >= 2 then
              begin
                LCandMap.Items[LSlot].LeftDistinct := 2;
              end;
            end;
          end;
        end;
      finally
        for LW := 0 to LBatch - 1 do
        begin
          LWorkers[LW].Free;
        end;
      end;
      Inc(LBlock, LBatch);
    end;
  end;

  procedure RunRecountPass(const AOnlyStats: Boolean);
  var
    LWorkers: array of TCountWorker;
    LBatch: Integer;
    LBlock: Integer;
    LW: Integer;
    LI: Integer;
    LJ: Integer;
    LB: Integer;
    LSlot: Integer;
    LItem: TContextAggEntry;
    LTrialItem: TTrialAggEntry;
    LFound: Boolean;
    LK: Integer;
  begin
    if AOnlyStats then
    begin
      SetLength(LSupport, LSeqMatcher.Count);
      SetLength(LNextTotals, LSeqMatcher.Count);
      SetLength(LNextBytes, LSeqMatcher.Count);
      LLinksAgg.Init(256);
      LTrialsAgg.Init(256);
      SetLength(LSourceClouds, Length(LSlices));
    end;
    if (Length(LBlocks) = 0) or (LSeqMatcher.Count = 0) then
    begin
      Exit;
    end;
    LBlock := 0;
    while LBlock < Length(LBlocks) do
    begin
      LBatch := Min(LOptions.Workers, Length(LBlocks) - LBlock);
      SetLength(LWorkers, LBatch);
      try
        for LW := 0 to LBatch - 1 do
        begin
          LWorkers[LW] := TCountWorker.Create(True);
          LWorkers[LW].FMaxGap := LOptions.MaxGapBytes;
          LWorkers[LW].FMatcher := @LSeqMatcher;
          LWorkers[LW].FOnlyStats := AOnlyStats;
          if not AOnlyStats then
          begin
            LWorkers[LW].FAmbiguous := @LIsAmbiguous;
          end;
          ReadBlocksToWorker(LBlock + LW, LBlock + LW,
            LWorkers[LW].FBuffer, LWorkers[LW].FParts);
          LWorkers[LW].Start;
        end;
        for LW := 0 to LBatch - 1 do
        begin
          LWorkers[LW].WaitFor;
          if Assigned(LWorkers[LW].FatalException) then
          begin
            if LWorkers[LW].FatalException is Exception then
            begin
              raise EInOutError.Create('Cloud recount worker failed: ' +
                Exception(LWorkers[LW].FatalException).Message);
            end;
            raise EInOutError.Create('Cloud recount worker failed');
          end;
          if AOnlyStats then
          begin
            for LI := 0 to LSeqMatcher.Count - 1 do
            begin
              Inc(LSupport[LI], LWorkers[LW].FSupport[LI]);
              Inc(LNextTotals[LI], LWorkers[LW].FNextTotals[LI]);
              if Length(LWorkers[LW].FNextBytes[LI]) > 0 then
              begin
                if Length(LNextBytes[LI]) = 0 then
                begin
                  SetLength(LNextBytes[LI], 256);
                end;
                for LB := 0 to 255 do
                begin
                  Inc(LNextBytes[LI][LB], LWorkers[LW].FNextBytes[LI][LB]);
                end;
              end;
            end;
            LSlot := LBlocks[LBlock + LW].SourceSlot;
            for LJ := 0 to High(LWorkers[LW].FSourceClouds[0]) do
            begin
              LFound := False;
              for LK := 0 to High(LSourceClouds[LSlot]) do
              begin
                if LSourceClouds[LSlot][LK] = LWorkers[LW].FSourceClouds[0][LJ] then
                begin
                  LFound := True;
                  Break;
                end;
              end;
              if not LFound then
              begin
                SetLength(LSourceClouds[LSlot], Length(LSourceClouds[LSlot]) + 1);
                LSourceClouds[LSlot][High(LSourceClouds[LSlot])] :=
                  LWorkers[LW].FSourceClouds[0][LJ];
              end;
            end;
          end;
          for LI := 0 to LWorkers[LW].FLinks.Count - 1 do
          begin
            LItem := LWorkers[LW].FLinks.Items[LI];
            LLinksAgg.AddHit(LItem.SrcCloud, LItem.CondCloud, LItem.NextByte,
              LItem.TargetCloud, LItem.Scope, LItem.MinDistance, LItem.Support);
            if LItem.MaxDistance > LItem.MinDistance then
            begin
              LLinksAgg.AddHit(LItem.SrcCloud, LItem.CondCloud, LItem.NextByte,
                LItem.TargetCloud, LItem.Scope, LItem.MaxDistance, 0);
            end;
          end;
          for LI := 0 to LWorkers[LW].FTrials.Count - 1 do
          begin
            LTrialItem := LWorkers[LW].FTrials.Items[LI];
            LTrialsAgg.AddTrial(LTrialItem.SrcCloud, LTrialItem.CondCloud,
              LTrialItem.Scope, LTrialItem.Trials);
          end;
        end;
      finally
        for LW := 0 to LBatch - 1 do
        begin
          LWorkers[LW].Free;
        end;
      end;
      Inc(LBlock, LBatch);
    end;
  end;

  procedure DiscoverHistoryLinks;
  var
    LSliceIdx: Integer;
    LPrior: Integer;
    LFrameDist: Integer;
    LSrcBuf: TBytes;
    LPos: Integer;
    LLen: Integer;
    LId: Integer;
    LNextB: Byte;
    LCondIdx: Integer;
    LCond: Integer;
    LPriorHasTrigger: Boolean;
    LK: Integer;
  begin
    if (LOptions.MaxHistoryFrames <= 0) or (Length(LSlices) < 2) or
      (LTotalBytes > CCloudMemoryTape) then
    begin
      Exit;
    end;
    for LSliceIdx := 1 to High(LSlices) do
    begin
      if LSlices[LSliceIdx].Length <= 0 then
      begin
        Continue;
      end;
      SetLength(LSrcBuf, Integer(LSlices[LSliceIdx].Length));
      LTape.Position := LSlices[LSliceIdx].TapeOffset;
      LTape.ReadBuffer(LSrcBuf[0], Length(LSrcBuf));
      for LPos := 0 to High(LSrcBuf) do
      begin
        for LLen := LSeqMatcher.MinLen to
          Min(LSeqMatcher.MaxLen, Length(LSrcBuf) - LPos) do
        begin
          LId := LSeqMatcher.FindSlice(LSrcBuf, LPos, LLen);
          if (LId < 0) or (not LIsAmbiguous[LId]) or
            LHasSingleZeroConflict[LId] or
            (LPos + LLen >= Length(LSrcBuf)) then
          begin
            Continue;
          end;
          LNextB := LSrcBuf[LPos + LLen];
          for LFrameDist := 1 to Min(LOptions.MaxHistoryFrames, LSliceIdx) do
          begin
            LPrior := LSliceIdx - LFrameDist;
            { Stop at an earlier episode of the same trigger so prior answered
              turns and independent training examples do not bleed across. }
            LPriorHasTrigger := False;
            for LK := 0 to High(LSourceClouds[LPrior]) do
            begin
              if LSourceClouds[LPrior][LK] = LId then
              begin
                LPriorHasTrigger := True;
                Break;
              end;
            end;
            if LPriorHasTrigger then
            begin
              Break;
            end;
            for LCondIdx := 0 to High(LSourceClouds[LPrior]) do
            begin
              LCond := LSourceClouds[LPrior][LCondIdx];
              if LCond = LId then
              begin
                Continue;
              end;
              LLinksAgg.AddHit(LId, LCond, LNextB, -1, clsHistory,
                LFrameDist, 1);
              LTrialsAgg.AddTrial(LId, LCond, clsHistory, 1);
            end;
          end;
        end;
      end;
    end;
  end;

  procedure TryAddResidualSpan(const ASpan: RawByteString);
  var
    LCandSlot: Integer;
    LExistIdx: Integer;
  begin
    if Length(ASpan) < 2 then
    begin
      Exit;
    end;
    LCandSlot := LCandMap.Find(ASpan);
    if (LCandSlot < 0) or (LCandMap.Items[LCandSlot].Support < LOptions.MinSupport) or
      (LCandMap.Items[LCandSlot].Gain < LOptions.MinDescriptionGain) then
    begin
      Exit;
    end;
    for LExistIdx := 0 to LFilterCount - 1 do
    begin
      if LFiltered[LExistIdx].Bytes = ASpan then
      begin
        Exit;
      end;
    end;
    if LFilterCount = Length(LFiltered) then
    begin
      SetLength(LFiltered, Max(64, LFilterCount * 2));
    end;
    LFiltered[LFilterCount] := LCandMap.Items[LCandSlot];
    Inc(LFilterCount);
  end;

  procedure AttachAggregatedLinks;
  var
    LAggIdx: Integer;
  begin
    for LAggIdx := 0 to LLinksAgg.Count - 1 do
    begin
      LCloudIdx := LLinksAgg.Items[LAggIdx].SrcCloud;
      if (LCloudIdx < 0) or (LCloudIdx >= Length(Result)) then
      begin
        Continue;
      end;
      if LLinksAgg.Items[LAggIdx].Support < LOptions.MinSupport then
      begin
        Continue;
      end;
      LTrials := LTrialsAgg.GetTrials(LCloudIdx,
        LLinksAgg.Items[LAggIdx].CondCloud, LLinksAgg.Items[LAggIdx].Scope);
      if LTrials < LLinksAgg.Items[LAggIdx].Support then
      begin
        LTrials := LLinksAgg.Items[LAggIdx].Support;
      end;
      LConflict := LTrials - LLinksAgg.Items[LAggIdx].Support;
      LTgtSpan := RawByteString(AnsiChar(LLinksAgg.Items[LAggIdx].NextByte));
      if (not LMap.Find(LTgtSpan, LTgtIsland, LPos3D)) or (LTgtIsland = 0) then
      begin
        LTgtIsland := 0;
        LTgtSpan := '';
      end;
      LLink := Default(TCloudLink);
      if LLinksAgg.Items[LAggIdx].CondCloud >= 0 then
      begin
        if (not LIsAmbiguous[LCloudIdx]) or
          (Length(LNextBytes[LCloudIdx]) = 0) then
        begin
          Continue;
        end;
        LBaseCount := LNextBytes[LCloudIdx][LLinksAgg.Items[LAggIdx].NextByte];
        if LLinksAgg.Items[LAggIdx].Support * LNextTotals[LCloudIdx] <=
          LBaseCount * LTrials then
        begin
          Continue;
        end;
        LLink.ConditionCloud := Cardinal(LLinksAgg.Items[LAggIdx].CondCloud + 1);
        LLink.TargetCloud := 0;
        if LLinksAgg.Items[LAggIdx].TargetCloud >= 0 then
        begin
          LLink.TargetCloud := Cardinal(LLinksAgg.Items[LAggIdx].TargetCloud + 1);
        end;
        LLink.TargetIsland := LTgtIsland;
        LLink.TargetSpan := LTgtSpan;
        LLink.Scope := LLinksAgg.Items[LAggIdx].Scope;
        LLink.Support := LLinksAgg.Items[LAggIdx].Support;
        LLink.Conflict := LConflict;
        LLink.Trials := LTrials;
        LLink.MinDistance := LLinksAgg.Items[LAggIdx].MinDistance;
        LLink.MaxDistance := LLinksAgg.Items[LAggIdx].MaxDistance;
        LLink.Weight := ComputeLinkWeight(LLink.Support, LLink.Trials,
          LBaseCount, LNextTotals[LCloudIdx]);
        LLink.Hard := (LConflict = 0) and (LLink.Support >= LOptions.MinSupport) and
          (LLink.TargetCloud = 0);
        if (LConflict = 0) and (LLink.Support >= LOptions.MinSupport) then
        begin
          LHasSingleZeroConflict[LCloudIdx] := True;
        end;
      end
      else
      begin
        if LLinksAgg.Items[LAggIdx].TargetCloud < 0 then
        begin
          Continue;
        end;
        LLink.ConditionCloud := 0;
        LLink.TargetCloud := Cardinal(LLinksAgg.Items[LAggIdx].TargetCloud + 1);
        LLink.TargetIsland := LTgtIsland;
        LLink.TargetSpan := LTgtSpan;
        LLink.Scope := clsPrompt;
        LLink.Support := LLinksAgg.Items[LAggIdx].Support;
        LLink.Conflict := LConflict;
        LLink.Trials := LTrials;
        LLink.MinDistance := 0;
        LLink.MaxDistance := 0;
        LLink.Weight := Integer((LLink.Support * CWeightScale) div (LTrials + 1));
        LLink.Hard := False;
      end;
      if (LLink.TargetCloud = 0) and (LLink.TargetIsland = 0) then
      begin
        Continue;
      end;
      SetLength(Result[LCloudIdx].Links, Length(Result[LCloudIdx].Links) + 1);
      Result[LCloudIdx].Links[High(Result[LCloudIdx].Links)] := LLink;
    end;
  end;

  procedure DiscoverMultiCueContextClouds;
  var
    LSliceIdx: Integer;
    LSrcBuf: TBytes;
    LPos: Integer;
    LLen: Integer;
    LId: Integer;
    LOccs: array of TXorOccurrence;
    LOccCount: Integer;
    LWinStart: Integer;
    LCuePos: Integer;
    LCueSpan: RawByteString;
    LCueIsland: Cardinal;
    LCuePos3D: TIslandPosition;
    LUnresolved: Integer;
    LCandSpan: array of RawByteString;
    LCandCount: array of Integer;
    LCandTarget: array of Integer;
    LCandConflict: array of Boolean;
    LCandLen: Integer;
    LOccIdx: Integer;
    LA: Integer;
    LB: Integer;
    LS1: RawByteString;
    LS2: RawByteString;
    LPairs: array of TPairCueStat;
    LPairCount: Integer;
    LPIdx: Integer;
    LFound: Boolean;
    LHasConflict: Boolean;
    LHasCompetitor: Boolean;
    LS1Idx: Integer;
    LS2Idx: Integer;
    LCompIdx: Integer;
    LNewCloud: TMuseCloud;
    LNewLink: TCloudLink;
    LI1: Cardinal;
    LI2: Cardinal;
    LTgtI: Cardinal;
    LPos1: TIslandPosition;
    LPos2: TIslandPosition;
    LPosT: TIslandPosition;
    LDist: Integer;
    LTgtByteSpan: RawByteString;
    LSeenInOcc: array of RawByteString;

    function FindOrAddCue(const ASpan: RawByteString): Integer;
    var
      LI: Integer;
    begin
      for LI := 0 to LCandLen - 1 do
      begin
        if LCandSpan[LI] = ASpan then
        begin
          Exit(LI);
        end;
      end;
      if LCandLen >= 128 then
      begin
        Exit(-1);
      end;
      Result := LCandLen;
      Inc(LCandLen);
      SetLength(LCandSpan, LCandLen);
      SetLength(LCandCount, LCandLen);
      SetLength(LCandTarget, LCandLen);
      SetLength(LCandConflict, LCandLen);
      LCandSpan[Result] := ASpan;
      LCandCount[Result] := 0;
      LCandTarget[Result] := -1;
      LCandConflict[Result] := False;
    end;

    function FindExistingContextCloud(const AClouds: TMuseClouds;
      const AS1, AS2: RawByteString): Cardinal;
    var
      LI: Integer;
    begin
      for LI := 0 to High(AClouds) do
      begin
        if (AClouds[LI].Kind = ckContext) and
          (Length(AClouds[LI].Members) = 2) and
          (AClouds[LI].Members[0].Span = AS1) and
          (AClouds[LI].Members[1].Span = AS2) then
        begin
          Exit(AClouds[LI].Id);
        end;
      end;
      Result := 0;
    end;

  begin
    { Discover non-adjacent ordered 2-cue compositional context clouds when
      an ambiguous sequence cloud has no single-cloud resolution (e.g. XOR). }
    if (LTotalBytes > CCloudMemoryTape) or (Length(Result) = 0) then
    begin
      Exit;
    end;
    LUnresolved := 0;
    for LId := 0 to High(LIsAmbiguous) do
    begin
      if LIsAmbiguous[LId] and (not LHasSingleZeroConflict[LId]) and
        (LNextTotals[LId] >= 4) then
      begin
        Inc(LUnresolved);
      end;
    end;
    if LUnresolved = 0 then
    begin
      Exit;
    end;
    LOccs := nil;
    LOccCount := 0;
    for LSliceIdx := 0 to High(LSlices) do
    begin
      if LSlices[LSliceIdx].Length <= 0 then
      begin
        Continue;
      end;
      SetLength(LSrcBuf, Integer(LSlices[LSliceIdx].Length));
      LTape.Position := LSlices[LSliceIdx].TapeOffset;
      LTape.ReadBuffer(LSrcBuf[0], Length(LSrcBuf));
      for LPos := 0 to High(LSrcBuf) do
      begin
        for LLen := LSeqMatcher.MinLen to
          Min(LSeqMatcher.MaxLen, Length(LSrcBuf) - LPos) do
        begin
          LId := LSeqMatcher.FindSlice(LSrcBuf, LPos, LLen);
          if (LId < 0) or (not LIsAmbiguous[LId]) or
            LHasSingleZeroConflict[LId] or (LPos + LLen >= Length(LSrcBuf)) then
          begin
            Continue;
          end;
          SetLength(LOccs, LOccCount + 1);
          LOccs[LOccCount].SrcCloud := LId;
          LOccs[LOccCount].NextByte := LSrcBuf[LPos + LLen];
          LOccs[LOccCount].SrcStart := LPos;
          LOccs[LOccCount].Cues := nil;
          LOccs[LOccCount].CueEnds := nil;
          LWinStart := Max(0, LPos - LOptions.MaxGapBytes);
          for LCuePos := LWinStart to LPos - 1 do
          begin
            SetString(LCueSpan, PAnsiChar(@LSrcBuf[LCuePos]), 1);
            if LMap.Find(LCueSpan, LCueIsland, LCuePos3D) then
            begin
              SetLength(LOccs[LOccCount].Cues,
                Length(LOccs[LOccCount].Cues) + 1);
              SetLength(LOccs[LOccCount].CueEnds,
                Length(LOccs[LOccCount].CueEnds) + 1);
              LOccs[LOccCount].Cues[High(LOccs[LOccCount].Cues)] := LCueSpan;
              LOccs[LOccCount].CueEnds[High(LOccs[LOccCount].CueEnds)] := LCuePos;
            end;
          end;
          Inc(LOccCount);
        end;
      end;
    end;
    for LId := 0 to High(LIsAmbiguous) do
    begin
      if (not LIsAmbiguous[LId]) or LHasSingleZeroConflict[LId] or
        (LNextTotals[LId] < 4) then
      begin
        Continue;
      end;
      LCandSpan := nil;
      LCandCount := nil;
      LCandTarget := nil;
      LCandConflict := nil;
      LCandLen := 0;
      for LOccIdx := 0 to LOccCount - 1 do
      begin
        if LOccs[LOccIdx].SrcCloud <> LId then
        begin
          Continue;
        end;
        LSeenInOcc := nil;
        for LA := 0 to High(LOccs[LOccIdx].Cues) do
        begin
          LS1 := LOccs[LOccIdx].Cues[LA];
          LFound := False;
          for LB := 0 to High(LSeenInOcc) do
          begin
            if LSeenInOcc[LB] = LS1 then
            begin
              LFound := True;
              Break;
            end;
          end;
          if LFound then
          begin
            Continue;
          end;
          SetLength(LSeenInOcc, Length(LSeenInOcc) + 1);
          LSeenInOcc[High(LSeenInOcc)] := LS1;
          LS1Idx := FindOrAddCue(LS1);
          if LS1Idx >= 0 then
          begin
            Inc(LCandCount[LS1Idx]);
            if LCandTarget[LS1Idx] < 0 then
            begin
              LCandTarget[LS1Idx] := LOccs[LOccIdx].NextByte;
            end
            else if LCandTarget[LS1Idx] <> LOccs[LOccIdx].NextByte then
            begin
              LCandConflict[LS1Idx] := True;
            end;
          end;
        end;
      end;
      { Keep only recurring non-ubiquitous cues with single-cue conflict. }
      LPairs := nil;
      LPairCount := 0;
      for LOccIdx := 0 to LOccCount - 1 do
      begin
        if LOccs[LOccIdx].SrcCloud <> LId then
        begin
          Continue;
        end;
        for LA := 0 to High(LOccs[LOccIdx].Cues) do
        begin
          LS1 := LOccs[LOccIdx].Cues[LA];
          LS1Idx := FindOrAddCue(LS1);
          if (LS1Idx < 0) or (LCandCount[LS1Idx] < LOptions.MinSupport) or
            (LCandCount[LS1Idx] >= LNextTotals[LId]) or
            (not LCandConflict[LS1Idx]) then
          begin
            Continue;
          end;
          for LB := LA + 1 to High(LOccs[LOccIdx].Cues) do
          begin
            if LOccs[LOccIdx].CueEnds[LB] <= LOccs[LOccIdx].CueEnds[LA] then
            begin
              Continue;
            end;
            LS2 := LOccs[LOccIdx].Cues[LB];
            if LS1 = LS2 then
            begin
              Continue;
            end;
            LS2Idx := FindOrAddCue(LS2);
            if (LS2Idx < 0) or (LCandCount[LS2Idx] < LOptions.MinSupport) or
              (LCandCount[LS2Idx] >= LNextTotals[LId]) or
              (not LCandConflict[LS2Idx]) then
            begin
              Continue;
            end;
            LDist := LOccs[LOccIdx].SrcStart - LOccs[LOccIdx].CueEnds[LB] - 1;
            if LDist < 0 then
            begin
              LDist := 0;
            end;
            LFound := False;
            for LPIdx := 0 to LPairCount - 1 do
            begin
              if (LPairs[LPIdx].FirstSpan = LS1) and
                (LPairs[LPIdx].SecondSpan = LS2) and
                (LPairs[LPIdx].NextByte = LOccs[LOccIdx].NextByte) then
              begin
                Inc(LPairs[LPIdx].Support);
                if LDist < LPairs[LPIdx].MinDistance then
                begin
                  LPairs[LPIdx].MinDistance := LDist;
                end;
                if LDist > LPairs[LPIdx].MaxDistance then
                begin
                  LPairs[LPIdx].MaxDistance := LDist;
                end;
                LFound := True;
                Break;
              end;
            end;
            if (not LFound) and (LPairCount < CMaxPairCues * CMaxPairCues) then
            begin
              SetLength(LPairs, LPairCount + 1);
              LPairs[LPairCount].FirstSpan := LS1;
              LPairs[LPairCount].SecondSpan := LS2;
              LPairs[LPairCount].NextByte := LOccs[LOccIdx].NextByte;
              LPairs[LPairCount].Support := 1;
              LPairs[LPairCount].MinDistance := LDist;
              LPairs[LPairCount].MaxDistance := LDist;
              Inc(LPairCount);
            end;
          end;
        end;
      end;
      { Admit conflict-free joint pairs that have a competing interaction pair. }
      for LPIdx := 0 to LPairCount - 1 do
      begin
        if Length(Result) >= LOptions.MaxClouds then
        begin
          Break;
        end;
        if Length(Result[LId].Links) >= LOptions.MaxLinksPerCloud then
        begin
          Break;
        end;
        LHasConflict := False;
        LHasCompetitor := False;
        for LCompIdx := 0 to LPairCount - 1 do
        begin
          if (LPairs[LCompIdx].FirstSpan = LPairs[LPIdx].FirstSpan) and
            (LPairs[LCompIdx].SecondSpan = LPairs[LPIdx].SecondSpan) and
            (LPairs[LCompIdx].NextByte <> LPairs[LPIdx].NextByte) then
          begin
            LHasConflict := True;
            Break;
          end;
          if ((LPairs[LCompIdx].FirstSpan = LPairs[LPIdx].FirstSpan) or
            (LPairs[LCompIdx].SecondSpan = LPairs[LPIdx].SecondSpan)) and
            (LPairs[LCompIdx].NextByte <> LPairs[LPIdx].NextByte) then
          begin
            LHasCompetitor := True;
          end;
        end;
        if LHasConflict or (not LHasCompetitor) then
        begin
          Continue;
        end;
        if (LPairs[LPIdx].Support < 1) or
          (LNextBytes[LId][LPairs[LPIdx].NextByte] < LOptions.MinSupport) then
        begin
          Continue;
        end;
        LTgtByteSpan := RawByteString(AnsiChar(LPairs[LPIdx].NextByte));
        if not LMap.Find(LPairs[LPIdx].FirstSpan, LI1, LPos1) then
        begin
          Continue;
        end;
        if not LMap.Find(LPairs[LPIdx].SecondSpan, LI2, LPos2) then
        begin
          Continue;
        end;
        if (not LMap.Find(LTgtByteSpan, LTgtI, LPosT)) or (LTgtI = 0) then
        begin
          Continue;
        end;
        LNewLink := Default(TCloudLink);
        LNewLink.ConditionCloud := FindExistingContextCloud(Result,
          LPairs[LPIdx].FirstSpan, LPairs[LPIdx].SecondSpan);
        if LNewLink.ConditionCloud = 0 then
        begin
          LNewCloud := Default(TMuseCloud);
          LNewCloud.Id := Cardinal(Length(Result) + 1);
          LNewCloud.Level := 1;
          LNewCloud.Kind := ckContext;
          LNewCloud.Sequence := '';
          LNewCloud.Support := LPairs[LPIdx].Support;
          LNewCloud.DescriptionGain := LPairs[LPIdx].Support;
          SetLength(LNewCloud.Members, 2);
          LNewCloud.Members[0].Span := LPairs[LPIdx].FirstSpan;
          LNewCloud.Members[0].IslandId := LI1;
          LNewCloud.Members[0].Ordinal := 0;
          LNewCloud.Members[0].Support := LPairs[LPIdx].Support;
          LNewCloud.Members[0].Trials := LPairs[LPIdx].Support;
          LNewCloud.Members[0].Weight := CWeightScale;
          LNewCloud.Members[1].Span := LPairs[LPIdx].SecondSpan;
          LNewCloud.Members[1].IslandId := LI2;
          LNewCloud.Members[1].Ordinal := 1;
          LNewCloud.Members[1].Support := LPairs[LPIdx].Support;
          LNewCloud.Members[1].Trials := LPairs[LPIdx].Support;
          LNewCloud.Members[1].Weight := CWeightScale;
          SetLength(Result, Length(Result) + 1);
          Result[High(Result)] := LNewCloud;
          LNewLink.ConditionCloud := LNewCloud.Id;
        end;
        LNewLink.TargetCloud := 0;
        LNewLink.TargetIsland := LTgtI;
        LNewLink.TargetSpan := LTgtByteSpan;
        LNewLink.Scope := clsPrompt;
        LNewLink.Support := LPairs[LPIdx].Support;
        LNewLink.Conflict := 0;
        LNewLink.Trials := LPairs[LPIdx].Support;
        LNewLink.MinDistance := LPairs[LPIdx].MinDistance;
        LNewLink.MaxDistance := LPairs[LPIdx].MaxDistance;
        LNewLink.Weight := 900000;
        LNewLink.Hard := True;
        SetLength(Result[LId].Links, Length(Result[LId].Links) + 1);
        Result[LId].Links[High(Result[LId].Links)] := LNewLink;
      end;
    end;
  end;

begin
  Result := nil;
  AStats := Default(TCloudLearnStats);
  if (not AOptions.Enabled) or (Length(AIslands) = 0) or
    (Length(ASources) = 0) then
  begin
    Exit;
  end;
  LOptions := EffectiveCloudLearnOptions(AOptions);
  LMap.Init(AIslands);
  if LMap.Count = 0 then
  begin
    Exit;
  end;
  LTape := nil;
  try
    BuildTapeAndBlocks;
    if LTotalBytes < 2 then
    begin
      Exit;
    end;
    RunDiscoveryPass;
    AStats.SequenceCandidates := LCandMap.Count;
    { Filter to recurring left- and right-maximal MDL-positive sequences, then
      extract clean higher-support residual prefixes/suffixes and 2-byte
      boundary triggers so variable-gap cues separate from downstream triggers
      without generating quadratic substring bloat. }
    SetLength(LFiltered, LCandMap.Count);
    LFilterCount := 0;
    for I := 0 to LCandMap.Count - 1 do
    begin
      if LCandMap.Items[I].Support < LOptions.MinSupport then
      begin
        Continue;
      end;
      LCandMap.Items[I].Gain := (LCandMap.Items[I].Support - 1) *
        (Int64(Length(LCandMap.Items[I].Bytes)) - 1) - 1;
      if LCandMap.Items[I].Gain < LOptions.MinDescriptionGain then
      begin
        Continue;
      end;
      if ((LCandMap.Items[I].RightDistinct >= 2) or
        (Length(LCandMap.Items[I].Bytes) = LOptions.MaxSequenceBytes) or
        (LCandMap.Items[I].LastRightByte = -1)) and
        ((LCandMap.Items[I].LeftDistinct >= 2) or
        (Length(LCandMap.Items[I].Bytes) = LOptions.MaxSequenceBytes) or
        (LCandMap.Items[I].LastLeftByte = -1)) then
      begin
        LFiltered[LFilterCount] := LCandMap.Items[I];
        Inc(LFilterCount);
      end;
    end;
    SortCandidates(LFiltered, LFilterCount);
    LBaseFilterCount := LFilterCount;
    { Rule B: extract left residual before the longest strictly higher-support
      maximal repeat occurring inside a longer repeat (e.g. ' the marsh' before
      ' the crane ' inside ' the marsh the crane s'). }
    for I := 0 to Min(LBaseFilterCount, 256) - 1 do
    begin
      LBestJ := -1;
      LBestLen := 0;
      LBestPos := 0;
      for J := 0 to Min(LBaseFilterCount, 256) - 1 do
      begin
        if (I = J) or
          (Length(LFiltered[J].Bytes) >= Length(LFiltered[I].Bytes)) or
          (LFiltered[J].Support <= LFiltered[I].Support) then
        begin
          Continue;
        end;
        if Length(LFiltered[J].Bytes) <= LBestLen then
        begin
          Continue;
        end;
        for K := 3 to Length(LFiltered[I].Bytes) -
          Length(LFiltered[J].Bytes) + 1 do
        begin
          if CompareMem(@LFiltered[I].Bytes[K], @LFiltered[J].Bytes[1],
            Length(LFiltered[J].Bytes)) then
          begin
            LBestJ := J;
            LBestLen := Length(LFiltered[J].Bytes);
            LBestPos := K;
            Break;
          end;
        end;
      end;
      if (LBestJ >= 0) and (LBestPos >= 3) then
      begin
        LSubSpan := Copy(LFiltered[I].Bytes, 1, LBestPos - 1);
        TryAddResidualSpan(LSubSpan);
      end;
    end;
    { Rule C: strip highest-support strictly higher-support maximal prefix to
      isolate reusable right residuals (e.g. 'marsh' after ' the ', 'crane '
      after 'e ' while keeping shared stems like 'cran' attached). }
    LAfterLeftCount := LFilterCount;
    for I := 0 to Min(LAfterLeftCount, 512) - 1 do
    begin
      LBestLen := 0;
      LBestSup := 0;
      for J := 0 to Min(LBaseFilterCount, 256) - 1 do
      begin
        if (Length(LFiltered[J].Bytes) >= Length(LFiltered[I].Bytes)) or
          (LFiltered[J].Support <= LFiltered[I].Support) then
        begin
          Continue;
        end;
        if (LFiltered[J].Support < LBestSup) or
          ((LFiltered[J].Support = LBestSup) and
          (Length(LFiltered[J].Bytes) <= LBestLen)) then
        begin
          Continue;
        end;
        if CompareMem(@LFiltered[I].Bytes[1], @LFiltered[J].Bytes[1],
          Length(LFiltered[J].Bytes)) then
        begin
          LBestSup := LFiltered[J].Support;
          LBestLen := Length(LFiltered[J].Bytes);
        end;
      end;
      if (LBestLen > 0) and (Length(LFiltered[I].Bytes) - LBestLen >= 2) then
      begin
        LSubSpan := Copy(LFiltered[I].Bytes, LBestLen + 1,
          Length(LFiltered[I].Bytes) - LBestLen);
        TryAddResidualSpan(LSubSpan);
      end;
    end;
    { Rule D: preserve 2-byte boundary suffix of branching triggers so an unseen
      immediately preceding separator still activates the trigger (e.g. $FE$FF). }
    for I := 0 to Min(LBaseFilterCount, 256) - 1 do
    begin
      if (LFiltered[I].RightDistinct >= 2) and
        (Length(LFiltered[I].Bytes) >= 3) then
      begin
        LSubSpan := Copy(LFiltered[I].Bytes, Length(LFiltered[I].Bytes) - 1, 2);
        TryAddResidualSpan(LSubSpan);
      end;
    end;
    SortCandidates(LFiltered, LFilterCount);
    if LOptions.MaxClouds >= 8 then
    begin
      LMaxSeqClouds := (LOptions.MaxClouds * 3) div 4;
    end
    else
    begin
      LMaxSeqClouds := LOptions.MaxClouds;
    end;
    { Admit decomposable sequences into the sequence matcher. }
    LSeqStrings := nil;
    for I := 0 to LFilterCount - 1 do
    begin
      if Length(LSeqStrings) >= LMaxSeqClouds then
      begin
        Inc(AStats.PrunedClouds);
        Continue;
      end;
      if not DecomposeSequence(LFiltered[I].Bytes, LMap,
        LOptions.MaxMembersPerCloud, LFiltered[I].Support, '', LMembers) then
      begin
        Inc(AStats.PrunedClouds);
        Continue;
      end;
      SetLength(LSeqStrings, Length(LSeqStrings) + 1);
      LSeqStrings[High(LSeqStrings)] := LFiltered[I].Bytes;
    end;
    if Length(LSeqStrings) = 0 then
    begin
      Exit;
    end;
    LSeqMatcher.Init(LSeqStrings);
    RunRecountPass(True);
    { Build initial ckSequence clouds using exact recounted support and
      shared-prefix decomposition. }
    SetLength(Result, LSeqMatcher.Count);
    SetLength(LIsAmbiguous, LSeqMatcher.Count);
    SetLength(LHasSingleZeroConflict, LSeqMatcher.Count);
    LHasAmbiguous := False;
    for I := 0 to LSeqMatcher.Count - 1 do
    begin
      LPreferPrefix := '';
      LPrefBestSup := LSupport[I];
      for LPrefIdx := 0 to LSeqMatcher.Count - 1 do
      begin
        if (LPrefIdx <> I) and
          (Length(LSeqStrings[LPrefIdx]) < Length(LSeqStrings[I])) and
          (LSupport[LPrefIdx] > LPrefBestSup) and
          (Copy(LSeqStrings[I], 1, Length(LSeqStrings[LPrefIdx])) =
          LSeqStrings[LPrefIdx]) then
        begin
          LPrefixCandidate := LSeqStrings[LPrefIdx];
          if LMap.Find(LPrefixCandidate, LIslandId, LPos3D) then
          begin
            LPreferPrefix := LPrefixCandidate;
            LPrefBestSup := LSupport[LPrefIdx];
          end;
        end;
      end;
      DecomposeSequence(LSeqStrings[I], LMap, LOptions.MaxMembersPerCloud,
        LSupport[I], LPreferPrefix, LMembers);
      Result[I] := Default(TMuseCloud);
      Result[I].Id := Cardinal(I + 1);
      Result[I].Level := 1;
      Result[I].Kind := ckSequence;
      Result[I].Sequence := LSeqStrings[I];
      Result[I].Support := LSupport[I];
      Result[I].DescriptionGain := (LSupport[I] - 1) *
        (Int64(Length(LSeqStrings[I])) - 1) - 1;
      if Result[I].DescriptionGain < 0 then
      begin
        Result[I].DescriptionGain := 0;
      end;
      Result[I].Members := LMembers;
      LMaxNextCount := 0;
      LDistinctNext := 0;
      if Length(LNextBytes[I]) > 0 then
      begin
        for J := 0 to 255 do
        begin
          if LNextBytes[I][J] > 0 then
          begin
            Inc(LDistinctNext);
            if LNextBytes[I][J] > LMaxNextCount then
            begin
              LMaxNextCount := LNextBytes[I][J];
            end;
          end;
        end;
      end;
      LIsAmbiguous[I] := (LDistinctNext >= 2) and
        (LNextTotals[I] - LMaxNextCount >= LOptions.MinSupport);
      if LIsAmbiguous[I] then
      begin
        LHasAmbiguous := True;
      end;
      LHasSingleZeroConflict[I] := False;
    end;
    if LHasAmbiguous then
    begin
      RunRecountPass(False);
    end;
    { Attach verified prompt-scope contextual and transition links first. }
    AttachAggregatedLinks;
    { Discover cross-source clsHistory links separately for triggers not yet
      resolved by a zero-conflict prompt cue. }
    LHasUnresolved := False;
    for I := 0 to High(LIsAmbiguous) do
    begin
      if LIsAmbiguous[I] and (not LHasSingleZeroConflict[I]) then
      begin
        LHasUnresolved := True;
        Break;
      end;
    end;
    if LHasUnresolved then
    begin
      LLinksAgg.Init(128);
      LTrialsAgg.Init(128);
      DiscoverHistoryLinks;
      AttachAggregatedLinks;
    end;
    { Discover multi-cue compositional context clouds for unresolved triggers. }
    DiscoverMultiCueContextClouds;
    { Sort and cap links per cloud cleanly. }
    for I := 0 to High(Result) do
    begin
      SortCloudLinks(Result[I].Links);
      if Length(Result[I].Links) > LOptions.MaxLinksPerCloud then
      begin
        Inc(AStats.PrunedCloudLinks,
          Length(Result[I].Links) - LOptions.MaxLinksPerCloud);
        SetLength(Result[I].Links, LOptions.MaxLinksPerCloud);
      end;
    end;
    { Evolve cloud 3D positions, evaluate merges & splits, and verify island
      ownership mappings. }
    RelaxAndEvolveClouds(Result, LMap, LOptions, AStats);
    RemapCloudIslands(Result, AIslands);
    AStats.CloudCount := Length(Result);
    AStats.CloudLinkCount := 0;
    for I := 0 to High(Result) do
    begin
      Inc(AStats.CloudLinkCount, Length(Result[I].Links));
    end;
  finally
    LTape.Free;
  end;
end;

function LearnModel(const ASources: array of TLearningSource;
  const ALimits: TLearningLimits; const ACloudOptions: TCloudLearnOptions;
  out AIslandResult: TLearningResult;
  out ACloudStats: TCloudLearnStats): TMuseModel;
var
  LSavedPos: array of Int64;
  I: Integer;
begin
  Result := Default(TMuseModel);
  AIslandResult := Default(TLearningResult);
  ACloudStats := Default(TCloudLearnStats);
  SetLength(LSavedPos, Length(ASources));
  for I := 0 to High(ASources) do
  begin
    if ASources[I].Selected and (ASources[I].Stream <> nil) then
    begin
      LSavedPos[I] := ASources[I].Stream.Position;
    end
    else
    begin
      LSavedPos[I] := 0;
    end;
  end;
  AIslandResult := LearnIslands(ASources, ALimits);
  Result.Islands := AIslandResult.Islands;
  if not ACloudOptions.Enabled then
  begin
    Exit;
  end;
  for I := 0 to High(ASources) do
  begin
    if ASources[I].Selected and (ASources[I].Stream <> nil) then
    begin
      ASources[I].Stream.Position := LSavedPos[I];
    end;
  end;
  Result.Clouds := LearnClouds(ASources, Result.Islands, ACloudOptions,
    ACloudStats);
end;

function DisableCloudLink(var AClouds: TMuseClouds;
  const AFromCloudId, AConditionCloudId, AToCloudId: Cardinal;
  out AIntervention: TCloudLinkIntervention): Boolean;
var
  I: Integer;
  J: Integer;
  K: Integer;
begin
  AIntervention := Default(TCloudLinkIntervention);
  for I := 0 to High(AClouds) do
  begin
    if AClouds[I].Id <> AFromCloudId then
    begin
      Continue;
    end;
    for J := 0 to High(AClouds[I].Links) do
    begin
      if ((AConditionCloudId = 0) or
        (AClouds[I].Links[J].ConditionCloud = AConditionCloudId)) and
        ((AToCloudId = 0) or
        (AClouds[I].Links[J].TargetCloud = AToCloudId) or
        (AClouds[I].Links[J].TargetIsland = AToCloudId)) then
      begin
        AIntervention.Active := True;
        AIntervention.CloudIndex := I;
        AIntervention.LinkIndex := J;
        AIntervention.Link := AClouds[I].Links[J];
        for K := J to High(AClouds[I].Links) - 1 do
        begin
          AClouds[I].Links[K] := AClouds[I].Links[K + 1];
        end;
        SetLength(AClouds[I].Links, Length(AClouds[I].Links) - 1);
        Exit(True);
      end;
    end;
  end;
  Result := False;
end;

function RestoreCloudLink(var AClouds: TMuseClouds;
  const AIntervention: TCloudLinkIntervention): Boolean;
var
  I: Integer;
  J: Integer;
  LPos: Integer;
begin
  if (not AIntervention.Active) or (AIntervention.CloudIndex < 0) or
    (AIntervention.CloudIndex > High(AClouds)) then
  begin
    Exit(False);
  end;
  I := AIntervention.CloudIndex;
  LPos := Min(Max(0, AIntervention.LinkIndex), Length(AClouds[I].Links));
  SetLength(AClouds[I].Links, Length(AClouds[I].Links) + 1);
  for J := High(AClouds[I].Links) downto LPos + 1 do
  begin
    AClouds[I].Links[J] := AClouds[I].Links[J - 1];
  end;
  AClouds[I].Links[LPos] := AIntervention.Link;
  Result := True;
end;

function MatchClouds(const AReader: TMuseReader; const APrompt: RawByteString;
  const AHistory, APartial: TMuseSpans; const ALimits: TCloudLookupLimits;
  const AMask: TCloudMask;
  var ACache: TCloudExplorationCache): TCloudActivation;
var
  LCombined: RawByteString;
  LPromptLen: Integer;
  LMaxSpan: Integer;
  LProbed: array of RawByteString;
  LCandidateIds: TCloudIds;
  I: Integer;
  J: Integer;
  LWidth: Integer;
  LPos: Integer;
  LFrame: Integer;
  LSpan: RawByteString;
  LIds: TCloudIds;
  LStatus: TReadStatus;
  LCloud: TMuseCloud;
  LCloudIdx: Integer;
  LLink: TCloudLink;
  LMatched: Integer;
  LTotal: Integer;
  LCursor: Integer;
  LFoundPos: Integer;
  LOrdered: array of RawByteString;
  LOrdIdx: Integer;
  LMinOrd: Integer;
  LBestMember: Integer;
  LUsedMember: array of Boolean;
  LComplete: Boolean;
  LCause: TCloudCause;
  LBestPartial: Integer;
  LWidths: array of Integer;
  LWidthIdx: Integer;
  LInteriorLimit: Integer;
  LSuffixIds: TCloudIds;
  LInteriorIds: TCloudIds;
  LHistoryIds: TCloudIds;
  LBucketStage: Integer;
  LSuffixQuota: Integer;
  LInteriorQuota: Integer;
  LHistoryQuota: Integer;
  LActivation: TCloudActivation;

  function AlreadyProbed(const ASpan: RawByteString): Boolean;
  var
    K: Integer;
  begin
    for K := 0 to High(LProbed) do
    begin
      if LProbed[K] = ASpan then
      begin
        Exit(True);
      end;
    end;
    Result := False;
  end;

  function LookupSpanCached(const ASpan: RawByteString;
    out ACloudIds: TCloudIds): TReadStatus;
  var
    K: Integer;
  begin
    ACloudIds := nil;
    for K := 0 to High(ACache.SpanEntries) do
    begin
      if ACache.SpanEntries[K].Span = ASpan then
      begin
        ACloudIds := ACache.SpanEntries[K].CloudIds;
        Exit(ACache.SpanEntries[K].Status);
      end;
    end;
    if (ALimits.Probes > 0) and (LActivation.Probes >= ALimits.Probes) then
    begin
      LActivation.Limited := True;
      Exit(rsMissing);
    end;
    Inc(LActivation.Probes);
    Result := AReader.FindCloudsBySpan(ASpan, ACloudIds);
    K := Length(ACache.SpanEntries);
    SetLength(ACache.SpanEntries, K + 1);
    ACache.SpanEntries[K].Span := ASpan;
    ACache.SpanEntries[K].CloudIds := ACloudIds;
    ACache.SpanEntries[K].Status := Result;
  end;

  function ReadCloudCached(const AId: Cardinal;
    out ACloud: TMuseCloud): TReadStatus;
  var
    K: Integer;
  begin
    ACloud := Default(TMuseCloud);
    for K := 0 to High(ACache.CloudEntries) do
    begin
      if ACache.CloudEntries[K].CloudId = AId then
      begin
        ACloud := ACache.CloudEntries[K].Cloud;
        Exit(ACache.CloudEntries[K].Status);
      end;
    end;
    if (ALimits.Clouds > 0) and (LActivation.Reads >= ALimits.Clouds) then
    begin
      LActivation.Limited := True;
      Exit(rsMissing);
    end;
    Inc(LActivation.Reads);
    Result := AReader.ReadCloud(AId, ACloud);
    K := Length(ACache.CloudEntries);
    SetLength(ACache.CloudEntries, K + 1);
    ACache.CloudEntries[K].CloudId := AId;
    ACache.CloudEntries[K].Cloud := ACloud;
    ACache.CloudEntries[K].Status := Result;
  end;

  procedure AppendUniqueId(var AList: TCloudIds; const AId: Cardinal);
  var
    K: Integer;
  begin
    if AId = 0 then
    begin
      Exit;
    end;
    for K := 0 to High(AList) do
    begin
      if AList[K] = AId then
      begin
        Exit;
      end;
    end;
    SetLength(AList, Length(AList) + 1);
    AList[High(AList)] := AId;
  end;

  procedure AddCandidateId(const AId: Cardinal);
  begin
    case LBucketStage of
      0:
        AppendUniqueId(LSuffixIds, AId);
      1:
        AppendUniqueId(LInteriorIds, AId);
    else
      AppendUniqueId(LHistoryIds, AId);
    end;
  end;

  function ProbeSpan(const ASpan: RawByteString): Boolean;
  var
    LFoundIds: TCloudIds;
    K: Integer;
  begin
    if (ASpan = '') or AlreadyProbed(ASpan) then
    begin
      Exit(True);
    end;
    SetLength(LProbed, Length(LProbed) + 1);
    LProbed[High(LProbed)] := ASpan;
    LStatus := LookupSpanCached(ASpan, LFoundIds);
    if LStatus in [rsUnavailable, rsDamaged, rsIncompatible] then
    begin
      LActivation.Unavailable := True;
      LActivation.ReadStatus := LStatus;
      Exit(False);
    end;
    if LStatus = rsReady then
    begin
      for K := 0 to High(LFoundIds) do
      begin
        AddCandidateId(LFoundIds[K]);
      end;
    end;
    Result := not LActivation.Limited;
  end;

  function HasCloudLoaded(const AId: Cardinal): Boolean;
  var
    K: Integer;
  begin
    for K := 0 to High(LActivation.Clouds) do
    begin
      if LActivation.Clouds[K].Id = AId then
      begin
        Exit(True);
      end;
    end;
    Result := False;
  end;

  procedure AddHypothesis(const ACloudId: Cardinal;
    const AMatchedBytes, ATotalBytes: Integer; const AComplete: Boolean;
    const ACause: TCloudCause; const AFrame, AEndOffset: Integer;
    const AScore: Double; const APosition: TIslandPosition);
  var
    K: Integer;
  begin
    for K := 0 to High(LActivation.Hypotheses) do
    begin
      if (LActivation.Hypotheses[K].CloudId = ACloudId) and
        (LActivation.Hypotheses[K].Complete = AComplete) and
        (LActivation.Hypotheses[K].Cause = ACause) and
        (LActivation.Hypotheses[K].Frame = AFrame) and
        (LActivation.Hypotheses[K].EndOffset = AEndOffset) then
      begin
        if AScore > LActivation.Hypotheses[K].Score then
        begin
          LActivation.Hypotheses[K].Score := AScore;
          LActivation.Hypotheses[K].MatchedBytes := AMatchedBytes;
        end;
        Exit;
      end;
    end;
    K := Length(LActivation.Hypotheses);
    SetLength(LActivation.Hypotheses, K + 1);
    LActivation.Hypotheses[K].CloudId := ACloudId;
    LActivation.Hypotheses[K].MatchedBytes := AMatchedBytes;
    LActivation.Hypotheses[K].TotalBytes := ATotalBytes;
    LActivation.Hypotheses[K].Complete := AComplete;
    LActivation.Hypotheses[K].Cause := ACause;
    LActivation.Hypotheses[K].Frame := AFrame;
    LActivation.Hypotheses[K].EndOffset := AEndOffset;
    LActivation.Hypotheses[K].Score := AScore;
    LActivation.Hypotheses[K].Position := APosition;
  end;

  function IsMasked(const AFromId: Cardinal; const ALink: TCloudLink): Boolean;
  begin
    if (AMask.FromCloudId = 0) and (AMask.ConditionCloudId = 0) and
      (AMask.ToCloudId = 0) then
    begin
      Exit(False);
    end;
    if (AMask.FromCloudId <> 0) and (AMask.FromCloudId <> AFromId) then
    begin
      Exit(False);
    end;
    if (AMask.ConditionCloudId <> 0) and
      (ALink.ConditionCloud <> AMask.ConditionCloudId) then
    begin
      Exit(False);
    end;
    if (AMask.ToCloudId <> 0) and (ALink.TargetCloud <> AMask.ToCloudId) and
      (ALink.TargetIsland <> AMask.ToCloudId) then
    begin
      Exit(False);
    end;
    Result := True;
  end;

  function ConditionActive(const ACondCloudId: Cardinal;
    const AScope: TCloudLinkScope): Boolean;
  var
    K: Integer;
  begin
    if ACondCloudId = 0 then
    begin
      Exit(True);
    end;
    for K := 0 to High(LActivation.Hypotheses) do
    begin
      if (LActivation.Hypotheses[K].CloudId = ACondCloudId) and
        LActivation.Hypotheses[K].Complete then
      begin
        if (AScope = clsHistory) and
          (LActivation.Hypotheses[K].Cause = ccHistory) then
        begin
          Exit(True);
        end;
        if (AScope = clsPrompt) and
          (LActivation.Hypotheses[K].Cause in [ccPrompt, ccOutput]) then
        begin
          Exit(True);
        end;
      end;
    end;
    Result := False;
  end;

  function FindSubstring(const AHaystack, ANeedle: RawByteString;
    const AStart: Integer): Integer;
  var
    LIdx: Integer;
    LLen: Integer;
  begin
    LLen := Length(ANeedle);
    if (LLen = 0) or (AStart < 1) or (AStart + LLen - 1 > Length(AHaystack)) then
    begin
      Exit(0);
    end;
    for LIdx := AStart to Length(AHaystack) - LLen + 1 do
    begin
      if CompareMem(@AHaystack[LIdx], @ANeedle[1], LLen) then
      begin
        Exit(LIdx);
      end;
    end;
    Result := 0;
  end;

begin
  LActivation := Default(TCloudActivation);
  LActivation.ReadStatus := rsReady;
  try
    if (AReader = nil) or (not ALimits.Enabled) or (not AReader.HasClouds) then
    begin
      Exit;
    end;
    if (ACache.Reader <> AReader) or (ACache.ModelId <> AReader.ModelId) or
      (ACache.Revision <> AReader.Revision) then
    begin
      ResetCloudCache(ACache);
      ACache.Reader := AReader;
      ACache.ModelId := AReader.ModelId;
      ACache.Revision := AReader.Revision;
    end;
    { Flatten prompt + partial output into one stream so segmented output
      ('cr' + 'an' + 'e') produces identical matches to 'crane'. }
    LCombined := APrompt;
    LPromptLen := Length(APrompt);
    for I := 0 to High(APartial) do
    begin
      LCombined := LCombined + APartial[I];
    end;
    LMaxSpan := Max(1, Min(AReader.MaxSpan, 16));
    LProbed := nil;
    LCandidateIds := nil;
    LSuffixIds := nil;
    LInteriorIds := nil;
    LHistoryIds := nil;
    { Priority 1: suffixes of LCombined (triggers and incomplete prefixes). }
    LBucketStage := 0;
    if Length(LCombined) > 0 then
    begin
      for LWidth := Min(LMaxSpan, Length(LCombined)) downto 1 do
      begin
        LSpan := Copy(LCombined, Length(LCombined) - LWidth + 1, LWidth);
        if not ProbeSpan(LSpan) then
        begin
          Break;
        end;
      end;
    end;
    { Build anchor-first width order: 2B prefix anchors and 1B context cues
      first, then 3..LMaxSpan so wide non-existent interior windows never
      starve short/medium cues or history frames under ALimits.Probes. }
    LWidths := nil;
    if LMaxSpan >= 2 then
    begin
      SetLength(LWidths, Length(LWidths) + 1);
      LWidths[High(LWidths)] := 2;
    end;
    SetLength(LWidths, Length(LWidths) + 1);
    LWidths[High(LWidths)] := 1;
    for LWidth := 3 to LMaxSpan do
    begin
      SetLength(LWidths, Length(LWidths) + 1);
      LWidths[High(LWidths)] := LWidth;
    end;
    LInteriorLimit := ALimits.Probes;
    if (Length(AHistory) > 0) and (ALimits.Probes > 0) then
    begin
      LInteriorLimit := Max(1, ALimits.Probes - Min(64, ALimits.Probes div 3));
    end;
    { Priority 2: interior spans of LCombined (earlier context cues). }
    LBucketStage := 1;
    if (not LActivation.Unavailable) and (not LActivation.Limited) and
      (Length(LCombined) > 1) then
    begin
      for LWidthIdx := 0 to High(LWidths) do
      begin
        LWidth := LWidths[LWidthIdx];
        if LWidth >= Length(LCombined) then
        begin
          Continue;
        end;
        for LPos := Length(LCombined) - LWidth downto 1 do
        begin
          if (LInteriorLimit > 0) and (LActivation.Probes >= LInteriorLimit) then
          begin
            Break;
          end;
          LSpan := Copy(LCombined, LPos, LWidth);
          if not ProbeSpan(LSpan) then
          begin
            Break;
          end;
        end;
        if LActivation.Unavailable or LActivation.Limited or
          ((LInteriorLimit > 0) and (LActivation.Probes >= LInteriorLimit)) then
        begin
          Break;
        end;
      end;
    end;
    { Priority 3: earlier conversation history frames (most recent first). }
    LBucketStage := 2;
    if (not LActivation.Unavailable) and (not LActivation.Limited) then
    begin
      for LFrame := High(AHistory) downto 0 do
      begin
        for LWidthIdx := 0 to High(LWidths) do
        begin
          LWidth := LWidths[LWidthIdx];
          if LWidth > Length(AHistory[LFrame]) then
          begin
            Continue;
          end;
          for LPos := Length(AHistory[LFrame]) - LWidth + 1 downto 1 do
          begin
            LSpan := Copy(AHistory[LFrame], LPos, LWidth);
            if not ProbeSpan(LSpan) then
            begin
              Break;
            end;
          end;
          if LActivation.Unavailable or LActivation.Limited then
          begin
            Break;
          end;
        end;
        if LActivation.Unavailable or LActivation.Limited then
        begin
          Break;
        end;
      end;
    end;
    if LActivation.Unavailable then
    begin
      Exit;
    end;
    { Allocate cloud-read slots fairly across suffix, interior, and history
      buckets so high-fanout suffix anchors never starve context or history. }
    if ALimits.Clouds > 0 then
    begin
      if Length(LHistoryIds) > 0 then
      begin
        LHistoryQuota := Min(Length(LHistoryIds), Max(4, ALimits.Clouds div 3));
      end
      else
      begin
        LHistoryQuota := 0;
      end;
      if Length(LInteriorIds) > 0 then
      begin
        LInteriorQuota := Min(Length(LInteriorIds),
          Max(4, (ALimits.Clouds - LHistoryQuota) div 2));
      end
      else
      begin
        LInteriorQuota := 0;
      end;
      LSuffixQuota := Max(1, ALimits.Clouds - LHistoryQuota - LInteriorQuota);
    end
    else
    begin
      LSuffixQuota := Length(LSuffixIds);
      LInteriorQuota := Length(LInteriorIds);
      LHistoryQuota := Length(LHistoryIds);
    end;
    for I := 0 to Min(Length(LSuffixIds), LSuffixQuota) - 1 do
    begin
      AppendUniqueId(LCandidateIds, LSuffixIds[I]);
    end;
    for I := 0 to Min(Length(LInteriorIds), LInteriorQuota) - 1 do
    begin
      AppendUniqueId(LCandidateIds, LInteriorIds[I]);
    end;
    for I := 0 to Min(Length(LHistoryIds), LHistoryQuota) - 1 do
    begin
      AppendUniqueId(LCandidateIds, LHistoryIds[I]);
    end;
    for I := LSuffixQuota to High(LSuffixIds) do
    begin
      AppendUniqueId(LCandidateIds, LSuffixIds[I]);
    end;
    for I := LInteriorQuota to High(LInteriorIds) do
    begin
      AppendUniqueId(LCandidateIds, LInteriorIds[I]);
    end;
    for I := LHistoryQuota to High(LHistoryIds) do
    begin
      AppendUniqueId(LCandidateIds, LHistoryIds[I]);
    end;
    { Read candidate cloud objects within ALimits.Clouds without opening islands. }
    for I := 0 to High(LCandidateIds) do
    begin
      if HasCloudLoaded(LCandidateIds[I]) then
      begin
        Continue;
      end;
      LStatus := ReadCloudCached(LCandidateIds[I], LCloud);
      if LStatus in [rsUnavailable, rsDamaged, rsIncompatible] then
      begin
        LActivation.Unavailable := True;
        LActivation.ReadStatus := LStatus;
        Exit;
      end;
      if LStatus = rsReady then
      begin
        J := Length(LActivation.Clouds);
        SetLength(LActivation.Clouds, J + 1);
        LActivation.Clouds[J] := LCloud;
      end
      else if LActivation.Limited then
      begin
        Break;
      end;
    end;
    { Evaluate complete and partial hypotheses on loaded clouds. }
    for LCloudIdx := 0 to High(LActivation.Clouds) do
    begin
      LCloud := LActivation.Clouds[LCloudIdx];
      if (LCloud.Kind in [ckSequence, ckHybrid]) and (LCloud.Sequence <> '') then
      begin
        LPos := 1;
        while LPos <= Length(LCombined) do
        begin
          LFoundPos := FindSubstring(LCombined, LCloud.Sequence, LPos);
          if LFoundPos = 0 then
          begin
            Break;
          end;
          if LFoundPos + Length(LCloud.Sequence) - 1 <= LPromptLen then
          begin
            LCause := ccPrompt;
          end
          else
          begin
            LCause := ccOutput;
          end;
          AddHypothesis(LCloud.Id, Length(LCloud.Sequence),
            Length(LCloud.Sequence), True, LCause, -1,
            LFoundPos + Length(LCloud.Sequence) - 1, 1.0, LCloud.Position);
          LPos := LFoundPos + 1;
        end;
        { Check longest incomplete prefix at the end of LCombined (e.g. 'cran'). }
        LBestPartial := 0;
        for LWidth := Min(Length(LCombined), Length(LCloud.Sequence) - 1) downto 1 do
        begin
          if CompareMem(@LCombined[Length(LCombined) - LWidth + 1],
            @LCloud.Sequence[1], LWidth) then
          begin
            LBestPartial := LWidth;
            Break;
          end;
        end;
        if LBestPartial > 0 then
        begin
          if Length(LCombined) <= LPromptLen then
          begin
            LCause := ccPrompt;
          end
          else
          begin
            LCause := ccOutput;
          end;
          AddHypothesis(LCloud.Id, LBestPartial, Length(LCloud.Sequence), False,
            LCause, -1, Length(LCombined),
            LBestPartial / Length(LCloud.Sequence), LCloud.Position);
        end;
        for LFrame := High(AHistory) downto 0 do
        begin
          LFoundPos := FindSubstring(AHistory[LFrame], LCloud.Sequence, 1);
          if LFoundPos > 0 then
          begin
            AddHypothesis(LCloud.Id, Length(LCloud.Sequence),
              Length(LCloud.Sequence), True, ccHistory, LFrame,
              LFoundPos + Length(LCloud.Sequence) - 1, 0.85, LCloud.Position);
          end;
        end;
      end
      else if LCloud.Kind = ckContext then
      begin
        { Extract ordered non-adjacent cue members (Ordinal >= 0). }
        LOrdered := nil;
        SetLength(LUsedMember, Length(LCloud.Members));
        FillChar(LUsedMember[0], Length(LUsedMember) * SizeOf(Boolean), 0);
        repeat
          LMinOrd := MaxInt;
          LBestMember := -1;
          for I := 0 to High(LCloud.Members) do
          begin
            if (not LUsedMember[I]) and (LCloud.Members[I].Ordinal >= 0) and
              (LCloud.Members[I].Ordinal < LMinOrd) then
            begin
              LMinOrd := LCloud.Members[I].Ordinal;
              LBestMember := I;
            end;
          end;
          if LBestMember < 0 then
          begin
            Break;
          end;
          LUsedMember[LBestMember] := True;
          SetLength(LOrdered, Length(LOrdered) + 1);
          LOrdered[High(LOrdered)] := LCloud.Members[LBestMember].Span;
        until False;
        if Length(LOrdered) = 0 then
        begin
          { Unordered equivalence ckContext cloud (Ordinal = -1): complete when
            any member cue span matches in LCombined or AHistory. }
          for I := 0 to High(LCloud.Members) do
          begin
            LSpan := LCloud.Members[I].Span;
            if LSpan = '' then
            begin
              Continue;
            end;
            LPos := 1;
            while LPos <= Length(LCombined) do
            begin
              LFoundPos := FindSubstring(LCombined, LSpan, LPos);
              if LFoundPos = 0 then
              begin
                Break;
              end;
              if LFoundPos + Length(LSpan) - 1 <= LPromptLen then
              begin
                LCause := ccPrompt;
              end
              else
              begin
                LCause := ccOutput;
              end;
              AddHypothesis(LCloud.Id, Length(LSpan), Length(LSpan), True,
                LCause, -1, LFoundPos + Length(LSpan) - 1, 1.0,
                LCloud.Position);
              LPos := LFoundPos + 1;
            end;
            for LFrame := High(AHistory) downto 0 do
            begin
              LFoundPos := FindSubstring(AHistory[LFrame], LSpan, 1);
              if LFoundPos > 0 then
              begin
                AddHypothesis(LCloud.Id, Length(LSpan), Length(LSpan), True,
                  ccHistory, LFrame, LFoundPos + Length(LSpan) - 1, 0.85,
                  LCloud.Position);
              end;
            end;
          end;
          Continue;
        end;
        LTotal := 0;
        for I := 0 to High(LOrdered) do
        begin
          Inc(LTotal, Length(LOrdered[I]));
        end;
        { Match ordered cue spans inside LCombined across variable gaps. }
        LCursor := 1;
        LMatched := 0;
        LComplete := True;
        for LOrdIdx := 0 to High(LOrdered) do
        begin
          LFoundPos := FindSubstring(LCombined, LOrdered[LOrdIdx], LCursor);
          if LFoundPos = 0 then
          begin
            LComplete := False;
            Break;
          end;
          Inc(LMatched, Length(LOrdered[LOrdIdx]));
          LCursor := LFoundPos + Length(LOrdered[LOrdIdx]);
        end;
        if LMatched > 0 then
        begin
          if LCursor - 1 <= LPromptLen then
          begin
            LCause := ccPrompt;
          end
          else
          begin
            LCause := ccOutput;
          end;
          AddHypothesis(LCloud.Id, LMatched, LTotal, LComplete, LCause, -1,
            LCursor - 1, LMatched / Max(1, LTotal), LCloud.Position);
        end;
        { Also match ordered cue spans in prior history frames. }
        for LFrame := High(AHistory) downto 0 do
        begin
          LCursor := 1;
          LMatched := 0;
          LComplete := True;
          for LOrdIdx := 0 to High(LOrdered) do
          begin
            LFoundPos := FindSubstring(AHistory[LFrame], LOrdered[LOrdIdx],
              LCursor);
            if LFoundPos = 0 then
            begin
              LComplete := False;
              Break;
            end;
            Inc(LMatched, Length(LOrdered[LOrdIdx]));
            LCursor := LFoundPos + Length(LOrdered[LOrdIdx]);
          end;
          if LComplete and (LMatched > 0) then
          begin
            AddHypothesis(LCloud.Id, LMatched, LTotal, True, ccHistory, LFrame,
              LCursor - 1, 0.85, LCloud.Position);
          end;
        end;
      end;
    end;
    { Follow active cloud transitions within ALimits.Transitions & AMask. }
    LIds := nil;
    for LCloudIdx := 0 to High(LActivation.Clouds) do
    begin
      LCloud := LActivation.Clouds[LCloudIdx];
      for I := 0 to High(LCloud.Links) do
      begin
        LLink := LCloud.Links[I];
        if IsMasked(LCloud.Id, LLink) then
        begin
          Continue;
        end;
        if not ConditionActive(LLink.ConditionCloud, LLink.Scope) then
        begin
          Continue;
        end;
        if LLink.TargetCloud = 0 then
        begin
          Continue;
        end;
        if (ALimits.Transitions > 0) and
          (LActivation.Transitions >= ALimits.Transitions) then
        begin
          LActivation.Limited := True;
          Break;
        end;
        Inc(LActivation.Transitions);
        if not HasCloudLoaded(LLink.TargetCloud) then
        begin
          SetLength(LIds, Length(LIds) + 1);
          LIds[High(LIds)] := LLink.TargetCloud;
        end;
      end;
      if LActivation.Limited then
      begin
        Break;
      end;
    end;
    for I := 0 to High(LIds) do
    begin
      if HasCloudLoaded(LIds[I]) then
      begin
        Continue;
      end;
      LStatus := ReadCloudCached(LIds[I], LCloud);
      if LStatus in [rsUnavailable, rsDamaged, rsIncompatible] then
      begin
        LActivation.Unavailable := True;
        LActivation.ReadStatus := LStatus;
        Exit;
      end;
      if LStatus = rsReady then
      begin
        J := Length(LActivation.Clouds);
        SetLength(LActivation.Clouds, J + 1);
        LActivation.Clouds[J] := LCloud;
      end
      else if LActivation.Limited then
      begin
        Break;
      end;
    end;
  finally
    Result := LActivation;
  end;
end;

end.
