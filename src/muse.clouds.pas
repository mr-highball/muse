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
  CloudLearningVersion = 'muse.clouds.v3.1';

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

procedure FinalizeModelRevisionTotals(var AModel: TMuseModel);

implementation

uses
  {$IFDEF MSWINDOWS}
  Windows,
  {$ELSE}
  BaseUnix,
  {$ENDIF}
  Classes,
  Math,
  SysUtils,
  muse.lifecycle.lock,
  muse.spatial;

const
  CCloudBlockSize = 1048576;
  CCloudMemoryTape = 131072;
  CScratchBufferBytes = 262144;
  CBloomWords = 16384;
  CBloomBitMask = (CBloomWords * 64) - 1;
  CWorkerCandidatePool = 16384;
  CGlobalCandidatePool = 32768;
  CMaxCandidatePool = 16384;
  CMaxXorOccurrences = 4096;
  CMaxSourceClouds = 256;
  CWeightScale = 1000000;
  CMaxPairCues = 24;
  CNextOutcomeVacuum = 256;
  CMaxObligWindow = 64;
  CMaxObligDelayBytes = 256;
  CMaxObligsPerCloud = 8;
  CMaxObligCandSlots = 32;
  CMaxOpenSeen = 32;
  CMaxObligScanBytes = Int64(4) * 1024 * 1024;
  CObligSampleWindow = 65536;
  CMinObligPrecisionMillionths = Int64(950000);

type
  TDeleteOnCloseStream = class(THandleStream)
  public
    destructor Destroy; override;
  end;

  TSpanOwnerEntry = record
    Span: RawByteString;
    IslandId: Cardinal;
    IslandIndex: Integer;
    Position: TIslandPosition;
    Next: Integer;
  end;

  TSpanOwnerMap = record
    Heads: array of Integer;
    Items: array of TSpanOwnerEntry;
    IslandNegSpaces: array of TNegativeSpaceMask;
    Count: Integer;
    MaxSpan: Integer;
    procedure Init(const AIslands: TMuseIslands);
    function Find(const ASpan: RawByteString; out AIslandId: Cardinal;
      out APosition: TIslandPosition): Boolean;
    function FindWithIndex(const ASpan: RawByteString; out AIslandId: Cardinal;
      out APosition: TIslandPosition; out AIslandIndex: Integer): Boolean;
  end;

  TSourceSlice = record
    SourceIndex: Integer;
    StreamStart: Int64;
    TapeOffset: Int64;
    Length: Int64;
    UseTape: Boolean;
  end;
  TSourceSlices = array of TSourceSlice;

  TBlockSlice = record
    SourceSlot: Integer;
    SourceOffset: Int64;
    SourceLength: Int64;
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
    MaxPool: Integer;
    procedure Init(const ACapacity: Integer;
      const AMaxPool: Integer = CWorkerCandidatePool);
    procedure Compact;
    function AddOrUpdate(const ABytes: RawByteString; const ASource: Integer;
      const AOffset: Int64; const ALeftByte, ARightByte: Integer;
      const AWeight: Int64): Integer;
    function Find(const ABytes: RawByteString): Integer;
    function AddOrUpdateSlice(const ABuffer: TBytes;
      const AStart, ALength, ASource: Integer; const AOffset: Int64;
      const ALeftByte, ARightByte: Integer; const AWeight: Int64): Integer;
    function AddOrUpdateSliceHashed(const ABuffer: TBytes;
      const AStart, ALength, ASource: Integer; const AOffset: Int64;
      const ALeftByte, ARightByte: Integer; const AWeight: Int64;
      const AHash: Cardinal): Integer;
  end;

  TSeqTrieNode = record
    Parent: Integer;
    Next: Integer;
    Cloud: Integer;
    Symbol: Byte;
  end;

  TSeqMatcher = record
    Heads: array of Integer;
    Next: array of Integer;
    Sequences: array of RawByteString;
    RootStep: array[0..255] of Integer;
    TrieHeads: array of Integer;
    Trie: array of TSeqTrieNode;
    TrieNodes: Integer;
    Count: Integer;
    MaxLen: Integer;
    MinLen: Integer;
    procedure Init(const ASequences: array of RawByteString);
    function Find(const ABytes: RawByteString): Integer;
    function FindSlice(const ABuffer: TBytes;
      const AStart, ALength: Integer): Integer;
    function Step(const ANode: Integer; const AByte: Byte): Integer; inline;
    function LongestAt(const ABuffer: TBytes;
      const AStart, ALimit: Integer): Integer;
  end;

  TContextAggEntry = record
    SrcCloud: Integer;
    CondCloud: Integer;
    NextOutcome: Word;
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
    Bloom: array of QWord;
    BloomActive: Boolean;
    Count: Integer;
    procedure Init(const ACapacity: Integer);
    procedure AddHit(const ASrc, ACond: Integer; const ANextOutcome: Word;
      const ATargetCloud: Integer; const AScope: TCloudLinkScope;
      const ADistance: Integer; const ADelta: Int64 = 1);
    function GetSupport(const ASrc, ACond: Integer; const ANextOutcome: Word;
      const AScope: TCloudLinkScope): Int64;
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
    Bloom: array of QWord;
    BloomActive: Boolean;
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
    FSampledBytes: Int64;
    FMap: TCandidateMap;
  protected
    procedure Execute; override;
  end;

  TSeqHit = record
    CloudIdx: Integer;
    StartPos: Integer;
    EndPos: Integer;
    PrevEndPos: Integer;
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
    FEmptyEof: array of Int64;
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
    Cues: array of Byte;
    CueEnds: array of Integer;
    SrcStart: Integer;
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
    ':scratch=' + IntToStr(LEffective.MaxScratchBytes) +
    ':v4=1';
end;

function PopCount64(const AValue: QWord): Word;
var
  LWork: QWord;
begin
  LWork := AValue - ((AValue shr 1) and QWord($5555555555555555));
  LWork := (LWork and QWord($3333333333333333)) +
    ((LWork shr 2) and QWord($3333333333333333));
  LWork := (LWork + (LWork shr 4)) and QWord($0F0F0F0F0F0F0F0F);
  LWork := LWork + (LWork shr 8);
  LWork := LWork + (LWork shr 16);
  LWork := LWork + (LWork shr 32);
  Result := Word(LWork and $7F);
end;

function PopCount256(const ABits: TByteMask256): Word;
begin
  Result := PopCount64(ABits[0]) + PopCount64(ABits[1]) +
    PopCount64(ABits[2]) + PopCount64(ABits[3]);
end;

function PackPidContingency(const AJointStop, AJointCont, ALocalOnlyStop,
  ALocalOnlyCont: Int64): TPidContingency;
var
  LJStop: Int64;
  LJCont: Int64;
  LLStop: Int64;
  LLCont: Int64;
begin
  LJStop := Max(Int64(0), AJointStop);
  LJCont := Max(Int64(0), AJointCont);
  LLStop := Max(Int64(0), ALocalOnlyStop);
  LLCont := Max(Int64(0), ALocalOnlyCont);
  while (LJStop > Int64(High(Cardinal))) or (LJCont > Int64(High(Cardinal))) or
    (LLStop > Int64(High(Cardinal))) or (LLCont > Int64(High(Cardinal))) do
  begin
    LJStop := LJStop shr 1;
    LJCont := LJCont shr 1;
    LLStop := LLStop shr 1;
    LLCont := LLCont shr 1;
  end;
  Result.JointStop := Cardinal(LJStop);
  Result.JointCont := Cardinal(LJCont);
  Result.LocalOnlyStop := Cardinal(LLStop);
  Result.LocalOnlyCont := Cardinal(LLCont);
end;

procedure ResetCloudCache(var ACache: TCloudExplorationCache);
begin
  ACache := Default(TCloudExplorationCache);
end;

procedure TSpanOwnerMap.Init(const AIslands: TMuseIslands);
var
  LTotal: Integer;
  LIslandIdx: Integer;
  LIsland: TMuseIsland;
  LSpan: RawByteString;
  LBucket: Integer;
  LSlot: Integer;
  LMask: Cardinal;
begin
  LTotal := 0;
  MaxSpan := 0;
  SetLength(IslandNegSpaces, Length(AIslands));
  for LIslandIdx := 0 to High(AIslands) do
  begin
    IslandNegSpaces[LIslandIdx] := AIslands[LIslandIdx].NegSpace;
    Inc(LTotal, Length(AIslands[LIslandIdx].Spans));
  end;
  Count := 0;
  SetLength(Items, LTotal);
  SetLength(Heads, NextPowerOfTwo(Max(64, LTotal * 2)));
  FillChar(Heads[0], Length(Heads) * SizeOf(Integer), 0);
  LMask := Cardinal(High(Heads));
  for LIslandIdx := 0 to High(AIslands) do
  begin
    LIsland := AIslands[LIslandIdx];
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
      Items[LSlot].IslandIndex := LIslandIdx;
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
  LIslandIndex: Integer;
begin
  Result := FindWithIndex(ASpan, AIslandId, APosition, LIslandIndex);
end;

function TSpanOwnerMap.FindWithIndex(const ASpan: RawByteString;
  out AIslandId: Cardinal; out APosition: TIslandPosition;
  out AIslandIndex: Integer): Boolean;
var
  LSlot: Integer;
begin
  AIslandId := 0;
  APosition := Default(TIslandPosition);
  AIslandIndex := -1;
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
      AIslandIndex := Items[LSlot].IslandIndex;
      Exit(True);
    end;
    LSlot := Items[LSlot].Next;
  end;
  Result := False;
end;

procedure TCandidateMap.Init(const ACapacity: Integer;
  const AMaxPool: Integer);
begin
  Count := 0;
  MaxPool := Max(64, AMaxPool);
  SetLength(Heads, NextPowerOfTwo(Max(64, ACapacity * 2)));
  FillChar(Heads[0], Length(Heads) * SizeOf(Integer), 0);
  SetLength(Items, Max(64, ACapacity));
end;

procedure TCandidateMap.Compact;
var
  I: Integer;
  LMinSup: Int64;
  LMaxSup: Int64;
  LKeep: Integer;
  LBucket: Integer;
  LMask: Cardinal;
  LPass: Integer;
begin
  if Count <= 0 then
  begin
    Exit;
  end;
  { Deterministic Misra-Gries heavy-hitter compaction: subtract the minimum
    support so late recurring patterns displace early noise regardless of
    source order while preserving relabeling invariance. }
  for LPass := 1 to 2 do
  begin
    if Count <= 0 then
    begin
      Break;
    end;
    LMinSup := Items[0].Support;
    LMaxSup := Items[0].Support;
    for I := 1 to Count - 1 do
    begin
      if Items[I].Support < LMinSup then
      begin
        LMinSup := Items[I].Support;
      end;
      if Items[I].Support > LMaxSup then
      begin
        LMaxSup := Items[I].Support;
      end;
    end;
    if LMinSup < 1 then
    begin
      LMinSup := 1;
    end;
    LKeep := 0;
    if LMinSup = LMaxSup then
    begin
      for I := 0 to Count - 1 do
      begin
        if (LKeep < MaxPool div 2) and
          ((Length(Items[I].Bytes) >= 4) or ((I and 1) = 0)) then
        begin
          if LKeep <> I then
          begin
            Items[LKeep] := Items[I];
          end;
          Inc(LKeep);
        end;
      end;
    end
    else
    begin
      for I := 0 to Count - 1 do
      begin
        if Items[I].Support > LMinSup then
        begin
          Dec(Items[I].Support, LMinSup);
          if LKeep <> I then
          begin
            Items[LKeep] := Items[I];
          end;
          Inc(LKeep);
        end;
      end;
    end;
    Count := LKeep;
    if Count <= (MaxPool * 3) div 4 then
    begin
      Break;
    end;
  end;
  FillChar(Heads[0], Length(Heads) * SizeOf(Integer), 0);
  LMask := Cardinal(High(Heads));
  for I := 0 to Count - 1 do
  begin
    LBucket := Integer(HashRaw(Items[I].Bytes) and LMask);
    Items[I].Next := Heads[LBucket] - 1;
    Heads[LBucket] := I + 1;
  end;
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
  if Count >= MaxPool then
  begin
    Compact;
  end;
  if Count >= MaxPool then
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

function TCandidateMap.AddOrUpdateSliceHashed(const ABuffer: TBytes;
  const AStart, ALength, ASource: Integer; const AOffset: Int64;
  const ALeftByte, ARightByte: Integer; const AWeight: Int64;
  const AHash: Cardinal): Integer;
var
  LSlot: Integer;
  LSpan: RawByteString;
begin
  if Length(Heads) > 0 then
  begin
    LSlot := Heads[Integer(AHash and Cardinal(High(Heads)))] - 1;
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
  if Count >= MaxPool then
  begin
    Compact;
  end;
  SetString(LSpan, PAnsiChar(@ABuffer[AStart]), ALength);
  Result := AddOrUpdate(LSpan, ASource, AOffset, ALeftByte, ARightByte, AWeight);
end;

function TCandidateMap.AddOrUpdateSlice(const ABuffer: TBytes;
  const AStart, ALength, ASource: Integer; const AOffset: Int64;
  const ALeftByte, ARightByte: Integer; const AWeight: Int64): Integer;
begin
  Result := AddOrUpdateSliceHashed(ABuffer, AStart, ALength, ASource, AOffset,
    ALeftByte, ARightByte, AWeight, HashSlice(ABuffer, AStart, ALength));
end;

function TrieBucket(const AParent: Integer; const AByte: Byte;
  const AMask: Integer): Integer; inline;
begin
  Result := Integer((QWord(AParent + 1) * 2654435761 +
    QWord(AByte) * 2246822519) and QWord(AMask));
end;

function TSeqMatcher.Step(const ANode: Integer; const AByte: Byte): Integer;
begin
  if ANode = 0 then
  begin
    Exit(RootStep[AByte]);
  end;
  Result := TrieHeads[TrieBucket(ANode, AByte, High(TrieHeads))] - 1;
  while (Result >= 0) and ((Trie[Result].Parent <> ANode) or
    (Trie[Result].Symbol <> AByte)) do
  begin
    Result := Trie[Result].Next;
  end;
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
  { Build compact packed byte trie with O(1) root jump table for O(depth) scanning. }
  for I := 0 to 255 do
  begin
    RootStep[I] := -1;
  end;
  TrieNodes := 1;
  SetLength(Trie, LTotalNodes);
  SetLength(TrieHeads, NextPowerOfTwo(Max(128, LTotalNodes * 2)));
  FillChar(TrieHeads[0], Length(TrieHeads) * SizeOf(Integer), 0);
  Trie[0].Parent := -1;
  Trie[0].Next := -1;
  Trie[0].Cloud := -1;
  Trie[0].Symbol := 0;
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
        Trie[LChild].Parent := LNode;
        Trie[LChild].Symbol := LByte;
        Trie[LChild].Cloud := -1;
        LBucket := TrieBucket(LNode, LByte, LTrieMask);
        Trie[LChild].Next := TrieHeads[LBucket] - 1;
        TrieHeads[LBucket] := LChild + 1;
        if LNode = 0 then
        begin
          RootStep[LByte] := LChild;
        end;
      end;
      LNode := LChild;
    end;
    Trie[LNode].Cloud := I;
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
    if Trie[LNode].Cloud >= 0 then
    begin
      Result := Trie[LNode].Cloud;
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

function HashContextKey(const ASrc, ACond: Integer; const ANextOutcome: Word;
  const ATargetCloud: Integer; const AScope: TCloudLinkScope): Cardinal;
var
  LHash: QWord;
  LKeyTarget: Integer;
begin
  if ACond >= 0 then
  begin
    LKeyTarget := -1;
  end
  else
  begin
    LKeyTarget := ATargetCloud;
  end;
  LHash := 2166136261;
  LHash := ((LHash xor QWord(ASrc + 1)) * 16777619) and $FFFFFFFF;
  LHash := ((LHash xor QWord(ACond + 2)) * 16777619) and $FFFFFFFF;
  LHash := ((LHash xor QWord(ANextOutcome)) * 16777619) and $FFFFFFFF;
  LHash := ((LHash xor QWord(LKeyTarget + 2)) * 16777619) and $FFFFFFFF;
  LHash := ((LHash xor QWord(Ord(AScope) + 1)) * 16777619) and $FFFFFFFF;
  Result := Cardinal(LHash);
end;

function BloomSecondHash(const AHash: Cardinal): Cardinal; inline;
begin
  Result := Cardinal((QWord(AHash xor (AHash shr 16)) * 2246822519) and
    $FFFFFFFF);
end;

procedure TContextAggMap.Init(const ACapacity: Integer);
begin
  Count := 0;
  Bloom := nil;
  BloomActive := False;
  SetLength(Heads, NextPowerOfTwo(Max(64, ACapacity * 2)));
  FillChar(Heads[0], Length(Heads) * SizeOf(Integer), 0);
  SetLength(Items, Max(64, ACapacity));
end;

procedure TContextAggMap.AddHit(const ASrc, ACond: Integer;
  const ANextOutcome: Word; const ATargetCloud: Integer;
  const AScope: TCloudLinkScope; const ADistance: Integer;
  const ADelta: Int64);
var
  LBucket: Integer;
  LSlot: Integer;
  LNewHeads: array of Integer;
  I: Integer;
  LMask: Cardinal;
  LMatchTarget: Boolean;
  LH1: Cardinal;
  LBit1: Cardinal;
  LBit2: Cardinal;
begin
  if Length(Heads) = 0 then
  begin
    Init(64);
  end;
  LH1 := HashContextKey(ASrc, ACond, ANextOutcome, ATargetCloud, AScope);
  if BloomActive then
  begin
    LBit1 := LH1 and CBloomBitMask;
    if (Bloom[LBit1 shr 6] and (QWord(1) shl (LBit1 and 63))) = 0 then
    begin
      Exit;
    end;
    LBit2 := BloomSecondHash(LH1) and CBloomBitMask;
    if (Bloom[LBit2 shr 6] and (QWord(1) shl (LBit2 and 63))) = 0 then
    begin
      Exit;
    end;
  end;
  LBucket := Integer(LH1 and Cardinal(High(Heads)));
  LSlot := Heads[LBucket] - 1;
  while LSlot >= 0 do
  begin
    if ACond >= 0 then
    begin
      LMatchTarget := True;
    end
    else
    begin
      LMatchTarget := Items[LSlot].TargetCloud = ATargetCloud;
    end;
    if (Items[LSlot].SrcCloud = ASrc) and (Items[LSlot].CondCloud = ACond) and
      (Items[LSlot].NextOutcome = ANextOutcome) and LMatchTarget and
      (Items[LSlot].Scope = AScope) then
    begin
      Inc(Items[LSlot].Support, ADelta);
      if (ACond >= 0) and (Items[LSlot].TargetCloud <> ATargetCloud) then
      begin
        Items[LSlot].TargetCloud := -1;
      end;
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
  if Count >= CMaxCandidatePool * 8 then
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
        Items[I].NextOutcome, Items[I].TargetCloud, Items[I].Scope) and LMask);
      Items[I].Next := LNewHeads[LBucket] - 1;
      LNewHeads[LBucket] := I + 1;
    end;
    Heads := LNewHeads;
    LBucket := Integer(LH1 and LMask);
  end;
  LSlot := Count;
  Inc(Count);
  Items[LSlot].SrcCloud := ASrc;
  Items[LSlot].CondCloud := ACond;
  Items[LSlot].NextOutcome := ANextOutcome;
  Items[LSlot].TargetCloud := ATargetCloud;
  Items[LSlot].Scope := AScope;
  Items[LSlot].Support := ADelta;
  Items[LSlot].MinDistance := ADistance;
  Items[LSlot].MaxDistance := ADistance;
  Items[LSlot].Next := Heads[LBucket] - 1;
  Heads[LBucket] := LSlot + 1;
  if Count >= CMaxCandidatePool * 8 then
  begin
    SetLength(Bloom, CBloomWords);
    FillChar(Bloom[0], CBloomWords * SizeOf(QWord), 0);
    for I := 0 to Count - 1 do
    begin
      LH1 := HashContextKey(Items[I].SrcCloud, Items[I].CondCloud,
        Items[I].NextOutcome, Items[I].TargetCloud, Items[I].Scope);
      LBit1 := LH1 and CBloomBitMask;
      Bloom[LBit1 shr 6] := Bloom[LBit1 shr 6] or (QWord(1) shl (LBit1 and 63));
      LBit2 := BloomSecondHash(LH1) and CBloomBitMask;
      Bloom[LBit2 shr 6] := Bloom[LBit2 shr 6] or (QWord(1) shl (LBit2 and 63));
    end;
    BloomActive := True;
  end;
end;

function TContextAggMap.GetSupport(const ASrc, ACond: Integer;
  const ANextOutcome: Word; const AScope: TCloudLinkScope): Int64;
var
  LSlot: Integer;
begin
  if Length(Heads) = 0 then
  begin
    Exit(0);
  end;
  LSlot := Heads[Integer(HashContextKey(ASrc, ACond, ANextOutcome, -1,
    AScope) and Cardinal(High(Heads)))] - 1;
  while LSlot >= 0 do
  begin
    if (Items[LSlot].SrcCloud = ASrc) and (Items[LSlot].CondCloud = ACond) and
      (Items[LSlot].NextOutcome = ANextOutcome) and
      (Items[LSlot].Scope = AScope) then
    begin
      Exit(Items[LSlot].Support);
    end;
    LSlot := Items[LSlot].Next;
  end;
  Result := 0;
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
  Bloom := nil;
  BloomActive := False;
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
  LH1: Cardinal;
  LBit1: Cardinal;
  LBit2: Cardinal;
begin
  if Length(Heads) = 0 then
  begin
    Init(64);
  end;
  LH1 := HashTrialKey(ASrc, ACond, AScope);
  if BloomActive then
  begin
    LBit1 := LH1 and CBloomBitMask;
    if (Bloom[LBit1 shr 6] and (QWord(1) shl (LBit1 and 63))) = 0 then
    begin
      Exit;
    end;
    LBit2 := BloomSecondHash(LH1) and CBloomBitMask;
    if (Bloom[LBit2 shr 6] and (QWord(1) shl (LBit2 and 63))) = 0 then
    begin
      Exit;
    end;
  end;
  LBucket := Integer(LH1 and Cardinal(High(Heads)));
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
  if Count >= CMaxCandidatePool * 8 then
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
    LBucket := Integer(LH1 and LMask);
  end;
  LSlot := Count;
  Inc(Count);
  Items[LSlot].SrcCloud := ASrc;
  Items[LSlot].CondCloud := ACond;
  Items[LSlot].Scope := AScope;
  Items[LSlot].Trials := ADelta;
  Items[LSlot].Next := Heads[LBucket] - 1;
  Heads[LBucket] := LSlot + 1;
  if Count >= CMaxCandidatePool * 8 then
  begin
    SetLength(Bloom, CBloomWords);
    FillChar(Bloom[0], CBloomWords * SizeOf(QWord), 0);
    for I := 0 to Count - 1 do
    begin
      LH1 := HashTrialKey(Items[I].SrcCloud, Items[I].CondCloud,
        Items[I].Scope);
      LBit1 := LH1 and CBloomBitMask;
      Bloom[LBit1 shr 6] := Bloom[LBit1 shr 6] or (QWord(1) shl (LBit1 and 63));
      LBit2 := BloomSecondHash(LH1) and CBloomBitMask;
      Bloom[LBit2 shr 6] := Bloom[LBit2 shr 6] or (QWord(1) shl (LBit2 and 63));
    end;
    BloomActive := True;
  end;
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
  LStepToggle: Integer;
  LLocalStride: Integer;
  LRollHash: QWord;
begin
  FMap.Init(512, CWorkerCandidatePool);
  FSampledBytes := 0;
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
    LStepToggle := 0;
    if LPart.Count <= 4096 then
    begin
      LLocalStride := 1;
    end
    else
    begin
      LLocalStride := FStride;
    end;
    while I < LEnd do
    begin
      Inc(FSampledBytes);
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
          LRollHash := ((QWord(2166136261) xor QWord(FBuffer[I])) * 16777619) and
            $FFFFFFFF;
          for LLen := 2 to LMaxLen do
          begin
            if LUsePairFilter and (LLen > 2) and
              (LPairCount[Integer(FBuffer[I + LLen - 2]) * 256 +
              Integer(FBuffer[I + LLen - 1])] < 2) then
            begin
              Break;
            end;
            LRollHash := ((LRollHash xor QWord(FBuffer[I + LLen - 1])) *
              16777619) and $FFFFFFFF;
            if I + LLen < LRight then
            begin
              LRightByte := Integer(FBuffer[I + LLen]);
            end
            else
            begin
              LRightByte := -1;
            end;
            FMap.AddOrUpdateSliceHashed(FBuffer, I, LLen, LPart.SourceSlot,
              LPart.SourceOffset + (I - LStart), LLeftByte, LRightByte, 1,
              Cardinal(LRollHash));
          end;
        end;
      end;
      if LLocalStride <= 1 then
      begin
        Inc(I);
      end
      else
      begin
        if (LStepToggle and 1) = 0 then
        begin
          Inc(I, LLocalStride);
        end
        else
        begin
          Inc(I, LLocalStride + 1);
        end;
        Inc(LStepToggle);
      end;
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
  LNextOutcome: Word;
  LHasOutcome: Boolean;
  LSrcSlot: Integer;
  LRecent: array[0..CRecentCap - 1] of TSeqHit;
  LRecentCount: Integer;
  LRecentIdx: Integer;
  LScanIdx: Integer;
  LCondEnd: Integer;
  LDist: Integer;
  LSeenSource: array of Boolean;
  LRecentSlot: array of Integer;
  LReplaceIdx: Integer;
  LOldestEnd: Integer;

  procedure PushRecent(const ACloudIdx, AStartPos, AEndPos: Integer);
  var
    LI: Integer;
  begin
    LI := LRecentSlot[ACloudIdx];
    if LI >= 0 then
    begin
      if AEndPos > LRecent[LI].EndPos then
      begin
        LRecent[LI].PrevEndPos := LRecent[LI].EndPos;
        LRecent[LI].StartPos := AStartPos;
        LRecent[LI].EndPos := AEndPos;
      end
      else if AEndPos = LRecent[LI].EndPos then
      begin
        LRecent[LI].StartPos := AStartPos;
      end;
      Exit;
    end;
    if LRecentCount < CRecentCap then
    begin
      LRecent[LRecentCount].CloudIdx := ACloudIdx;
      LRecent[LRecentCount].StartPos := AStartPos;
      LRecent[LRecentCount].EndPos := AEndPos;
      LRecent[LRecentCount].PrevEndPos := -1;
      LRecentSlot[ACloudIdx] := LRecentCount;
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
    LRecentSlot[LRecent[LReplaceIdx].CloudIdx] := -1;
    LRecent[LReplaceIdx].CloudIdx := ACloudIdx;
    LRecent[LReplaceIdx].StartPos := AStartPos;
    LRecent[LReplaceIdx].EndPos := AEndPos;
    LRecent[LReplaceIdx].PrevEndPos := -1;
    LRecentSlot[ACloudIdx] := LReplaceIdx;
  end;

begin
  if FOnlyStats then
  begin
    SetLength(FSupport, FMatcher^.Count);
    SetLength(FEmptyEof, FMatcher^.Count);
    SetLength(FNextTotals, FMatcher^.Count);
    SetLength(FNextBytes, FMatcher^.Count);
    SetLength(FSourceClouds, Length(FParts));
  end
  else
  begin
    SetLength(LRecentSlot, FMatcher^.Count);
    for I := 0 to High(LRecentSlot) do
    begin
      LRecentSlot[I] := -1;
    end;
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
          LId := FMatcher^.Trie[LNode].Cloud;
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
                SetLength(FNextBytes[LId], 257);
              end;
              Inc(FNextBytes[LId][LNextByte]);
              LTargetCloud := FMatcher^.LongestAt(FBuffer, LPos + 1, LRight);
              if (LTargetCloud >= 0) and (LTargetCloud <> LId) then
              begin
                FLinks.AddHit(LId, -1, LNextByte, LTargetCloud, clsPrompt, 0, 1);
                FTrials.AddTrial(LId, -1, clsPrompt, 1);
              end;
            end
            else if LPart.SourceOffset + Int64(LPos - LStart) + 1 =
              LPart.SourceLength then
            begin
              Inc(FNextTotals[LId]);
              if Length(FNextBytes[LId]) = 0 then
              begin
                SetLength(FNextBytes[LId], 257);
              end;
              Inc(FNextBytes[LId][CNextOutcomeVacuum]);
              if LPart.SourceOffset + Int64(I - LStart) = 0 then
              begin
                Inc(FEmptyEof[LId]);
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
          LId := FMatcher^.Trie[LNode].Cloud;
          if LId >= 0 then
          begin
            if (I >= LStart) and (FAmbiguous <> nil) and FAmbiguous^[LId] then
            begin
              LHasOutcome := False;
              LNextOutcome := 0;
              LTargetCloud := -1;
              if LPos + 1 < LRight then
              begin
                LHasOutcome := True;
                LNextOutcome := FBuffer[LPos + 1];
                LTargetCloud := FMatcher^.LongestAt(FBuffer, LPos + 1, LRight);
                if LTargetCloud = LId then
                begin
                  LTargetCloud := -1;
                end;
              end
              else if LPart.SourceOffset + Int64(LPos - LStart) + 1 =
                LPart.SourceLength then
              begin
                LHasOutcome := True;
                LNextOutcome := CNextOutcomeVacuum;
              end;
              if LHasOutcome then
              begin
                for LScanIdx := 0 to LRecentCount - 1 do
                begin
                  LRecentIdx := LRecent[LScanIdx].CloudIdx;
                  if LRecentIdx = LId then
                  begin
                    Continue;
                  end;
                  LCondEnd := LRecent[LScanIdx].EndPos;
                  if LCondEnd >= I then
                  begin
                    LCondEnd := LRecent[LScanIdx].PrevEndPos;
                    if (LCondEnd < 0) or (LCondEnd >= I) then
                    begin
                      Continue;
                    end;
                  end;
                  LDist := I - LCondEnd - 1;
                  if LDist > FMaxGap then
                  begin
                    Continue;
                  end;
                  FLinks.AddHit(LId, LRecentIdx, LNextOutcome, LTargetCloud,
                    clsPrompt, LDist, 1);
                  FTrials.AddTrial(LId, LRecentIdx, clsPrompt, 1);
                end;
              end;
            end;
            PushRecent(LId, I, LPos);
          end;
          Inc(LPos);
        end;
      end;
      for LScanIdx := 0 to LRecentCount - 1 do
      begin
        LRecentSlot[LRecent[LScanIdx].CloudIdx] := -1;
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
    if ALeft.TargetIsland <> ARight.TargetIsland then
    begin
      Exit(ALeft.TargetIsland < ARight.TargetIsland);
    end;
    Result := Ord(ALeft.TargetKind) < Ord(ARight.TargetKind);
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
  ABaseTotal, ACondSupport: Int64; const ACondLen: Integer;
  const ATotalBytes: Int64): Integer;
var
  LShrunk: Int64;
  LPBase: Int64;
  LPCond: Int64;
  LLift: Int64;
  LSpec: Int64;
  LDensity: Int64;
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
  { Specificity scaling: prefer longer low-density cues over ubiquitous short
    fragments while keeping rare 1-byte binary cues eligible. }
  if ACondLen >= 4 then
  begin
    LSpec := 1000;
  end
  else if ACondLen = 3 then
  begin
    LSpec := 920;
  end
  else if ACondLen = 2 then
  begin
    LSpec := 800;
  end
  else
  begin
    LSpec := 850;
  end;
  if (ACondSupport > 0) and (ATotalBytes > 0) then
  begin
    LDensity := (ACondSupport * 250) div Max(Int64(64), ATotalBytes);
    if LDensity > 1000 then
    begin
      LDensity := 1000;
    end;
    LSpec := (LSpec * 1000) div (1000 + LDensity);
  end;
  LScore := (LScore * LSpec) div 1000;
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
  const AMap: TSpanOwnerMap): TIslandPosition;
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
  { Permutation- and relabeling-invariant structural anchor fallback when
    member islands are unplaced (zero array-index order bias). }
  LSig := MixSignature(QWord(Length(ACloud.Sequence)),
    QWord(Length(ACloud.Members)));
  LSig := MixSignature(LSig, QWord(Ord(ACloud.Kind) + 1));
  LSig := MixSignature(LSig, QWord(ACloud.Support));
  LSig := MixSignature(LSig, QWord(ACloud.DescriptionGain));
  LSig := MixSignature(LSig, QWord(Length(ACloud.Links)));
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
  LIa: Cardinal;
  LIb: Cardinal;
  LPa: TIslandPosition;
  LPb: TIslandPosition;
  LScanMax: Integer;
  LSynCap: Integer;
  LSplitCap: Integer;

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

  procedure AddWholeMember(var AMembers: TCloudMembers;
    const ASpan: RawByteString; const AIslandId: Cardinal;
    const ASupport: Int64);
  var
    LI: Integer;
    LSlot: Integer;
  begin
    if (Length(AMembers) >= AOptions.MaxMembersPerCloud) or (ASpan = '') or
      (AIslandId = 0) then
    begin
      Exit;
    end;
    for LI := 0 to High(AMembers) do
    begin
      if AMembers[LI].Span = ASpan then
      begin
        Exit;
      end;
    end;
    LSlot := Length(AMembers);
    SetLength(AMembers, LSlot + 1);
    AMembers[LSlot].Span := ASpan;
    AMembers[LSlot].IslandId := AIslandId;
    AMembers[LSlot].Ordinal := -1;
    AMembers[LSlot].Support := ASupport;
    AMembers[LSlot].Trials := ASupport;
    AMembers[LSlot].Weight := CWeightScale;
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
    LK: Integer;
    LOldId: Cardinal;
    LKeepLinks: TCloudLinks;
    LCountLinks: Integer;
    LKeepObligs: TCloudObligations;
    LCountObligs: Integer;
    LOblig: TCloudObligation;
    LObligSwap: TCloudObligation;
    LMergedOblig: Boolean;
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
        if (LLink.TargetKind = tkNode) and
          (LLink.TargetCloud = 0) and (LLink.TargetIsland = 0) then
        begin
          Continue;
        end;
        SetLength(LKeepLinks, LCountLinks + 1);
        LKeepLinks[LCountLinks] := LLink;
        Inc(LCountLinks);
      end;
      LOut[LI].Links := LKeepLinks;

      LKeepObligs := nil;
      LCountObligs := 0;
      for LJ := 0 to High(LOut[LI].Obligations) do
      begin
        LOblig := LOut[LI].Obligations[LJ];
        LOldId := LOblig.TargetCloudId;
        if (LOldId = 0) or (LOldId >= Cardinal(Length(LIdMap))) or
          (LIdMap[LOldId] = 0) or (LIdMap[LOldId] = LOut[LI].Id) then
        begin
          Continue;
        end;
        LOblig.TargetCloudId := LIdMap[LOldId];
        LMergedOblig := False;
        for LK := 0 to LCountObligs - 1 do
        begin
          if LKeepObligs[LK].TargetCloudId = LOblig.TargetCloudId then
          begin
            Inc(LKeepObligs[LK].FulfillSupport, LOblig.FulfillSupport);
            Inc(LKeepObligs[LK].UnfulfilledConflict, LOblig.UnfulfilledConflict);
            LKeepObligs[LK].Flags := LKeepObligs[LK].Flags or LOblig.Flags;
            if LOblig.MaxDepth > LKeepObligs[LK].MaxDepth then
            begin
              LKeepObligs[LK].MaxDepth := LOblig.MaxDepth;
            end;
            if LOblig.MaxDelayBytes > LKeepObligs[LK].MaxDelayBytes then
            begin
              LKeepObligs[LK].MaxDelayBytes := LOblig.MaxDelayBytes;
            end;
            LMergedOblig := True;
            Break;
          end;
        end;
        if (not LMergedOblig) and (LCountObligs < CMaxObligsPerCloud) then
        begin
          SetLength(LKeepObligs, LCountObligs + 1);
          LKeepObligs[LCountObligs] := LOblig;
          Inc(LCountObligs);
        end;
      end;
      for LJ := 0 to LCountObligs - 2 do
      begin
        for LK := LJ + 1 to LCountObligs - 1 do
        begin
          if LKeepObligs[LK].TargetCloudId < LKeepObligs[LJ].TargetCloudId then
          begin
            LObligSwap := LKeepObligs[LJ];
            LKeepObligs[LJ] := LKeepObligs[LK];
            LKeepObligs[LK] := LObligSwap;
          end;
        end;
      end;
      LOut[LI].Obligations := LKeepObligs;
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
    LPoints[I] := CloudCentroidFromMembers(AClouds[I], AMap);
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
          Inc(AClouds[I].Flux.InFlux, AClouds[J].Flux.InFlux);
          Inc(AClouds[I].Flux.OutFlux, AClouds[J].Flux.OutFlux);
          Inc(AClouds[I].Flux.SinkFlux, AClouds[J].Flux.SinkFlux);
          Inc(AClouds[I].Flux.LeakFlux, AClouds[J].Flux.LeakFlux);
          Inc(AClouds[I].Flux.HeuristicLeakFlux,
            AClouds[J].Flux.HeuristicLeakFlux);
          Inc(AClouds[I].CloudStop, AClouds[J].CloudStop);
          Inc(AClouds[I].CloudCont, AClouds[J].CloudCont);
          Inc(AClouds[I].AcceptSupport, AClouds[J].AcceptSupport);
          Inc(AClouds[I].EmptyAcceptSupport, AClouds[J].EmptyAcceptSupport);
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
          { Merge negative-space masks and obligations into surviving cloud I. }
          for M := 0 to High(AClouds[J].NegSpaces) do
          begin
            LHasDistinctTargets := False;
            for K := 0 to High(AClouds[I].NegSpaces) do
            begin
              if (AClouds[I].NegSpaces[K].TargetIsland =
                AClouds[J].NegSpaces[M].TargetIsland) and
                (AClouds[I].NegSpaces[K].TargetSpan =
                AClouds[J].NegSpaces[M].TargetSpan) and
                (AClouds[I].NegSpaces[K].Scope =
                AClouds[J].NegSpaces[M].Scope) then
              begin
                AClouds[I].NegSpaces[K].Mask := MergeNegativeSpace(
                  AClouds[I].NegSpaces[K].Mask, AClouds[J].NegSpaces[M].Mask);
                AClouds[I].NegSpaces[K].Flags :=
                  AClouds[I].NegSpaces[K].Flags or AClouds[J].NegSpaces[M].Flags;
                LHasDistinctTargets := True;
                Break;
              end;
            end;
            if (not LHasDistinctTargets) and
              (Length(AClouds[I].NegSpaces) < Min(AOptions.MaxLinksPerCloud, 64)) then
            begin
              K := Length(AClouds[I].NegSpaces);
              SetLength(AClouds[I].NegSpaces, K + 1);
              AClouds[I].NegSpaces[K] := AClouds[J].NegSpaces[M];
            end;
          end;
          for M := 0 to High(AClouds[J].Obligations) do
          begin
            K := Length(AClouds[I].Obligations);
            SetLength(AClouds[I].Obligations, K + 1);
            AClouds[I].Obligations[K] := AClouds[J].Obligations[M];
          end;
          { Redirect links and obligations referencing merged cloud J to I. }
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
            for M := 0 to High(AClouds[K].Obligations) do
            begin
              if AClouds[K].Obligations[M].TargetCloudId = AClouds[J].Id then
              begin
                AClouds[K].Obligations[M].TargetCloudId := AClouds[I].Id;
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
    (Trigger, TargetSpan) into a shared unordered ckContext equivalence cloud.
    Only whole owned sequences (>= 3 bytes) enter an OR-equivalence cloud so
    short 2-byte prefix anchors can never misfire on unrelated fillers. }
  LSynAdded := nil;
  LScanMax := Min(Length(AClouds), 512);
  LSynCap := Min(256, Max(0, AOptions.MaxClouds - Length(AClouds)));
  for I := 0 to LScanMax - 1 do
  begin
    if (AClouds[I].Kind <> ckSequence) or (Length(AClouds[I].Links) < 2) or
      (Length(LSynAdded) >= LSynCap) then
    begin
      Continue;
    end;
    for J := 0 to High(AClouds[I].Links) - 1 do
    begin
      if Length(LSynAdded) >= LSynCap then
      begin
        Break;
      end;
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
      if (Length(LSeqA) < 3) or (not AMap.Find(LSeqA, LIa, LPa)) or (LIa = 0) then
      begin
        Continue;
      end;
      for K := J + 1 to High(AClouds[I].Links) do
      begin
        if (Length(LSynAdded) >= LSynCap) or
          (Length(AClouds) + Length(LSynAdded) >= AOptions.MaxClouds) then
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
        if (Length(LSeqB) < 3) or (not AMap.Find(LSeqB, LIb, LPb)) or
          (LIb = 0) or RawContains(LSeqA, LSeqB) or
          RawContains(LSeqB, LSeqA) then
        begin
          Continue;
        end;
        LSynExists := False;
        for LSynIdx := 0 to High(LSynAdded) do
        begin
          if (Length(LSynAdded[LSynIdx].Members) = 2) and
            (((LSynAdded[LSynIdx].Members[0].Span = LSeqA) and
            (LSynAdded[LSynIdx].Members[1].Span = LSeqB)) or
            ((LSynAdded[LSynIdx].Members[0].Span = LSeqB) and
            (LSynAdded[LSynIdx].Members[1].Span = LSeqA))) then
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
        AddWholeMember(LSynCloud.Members, LSeqA, LIa, AClouds[LCondA].Support);
        AddWholeMember(LSynCloud.Members, LSeqB, LIb, AClouds[LCondB].Support);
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
          LNewLink.SinkFlux := Min(AClouds[I].CloudStop,
            LLinkA.SinkFlux + LLinkB.SinkFlux);
          LNewLink.LeakFlux := 0;
          LNewLink.Pid := PackPidContingency(
            Min(AClouds[I].CloudStop,
              Int64(LLinkA.Pid.JointStop) + Int64(LLinkB.Pid.JointStop)),
            Min(AClouds[I].CloudCont,
              Int64(LLinkA.Pid.JointCont) + Int64(LLinkB.Pid.JointCont)),
            Max(Int64(0), AClouds[I].CloudStop - Min(AClouds[I].CloudStop,
              Int64(LLinkA.Pid.JointStop) + Int64(LLinkB.Pid.JointStop))),
            Max(Int64(0), AClouds[I].CloudCont - Min(AClouds[I].CloudCont,
              Int64(LLinkA.Pid.JointCont) + Int64(LLinkB.Pid.JointCont))));
          SetLength(AClouds[I].Links, Length(AClouds[I].Links) + 1);
          AClouds[I].Links[High(AClouds[I].Links)] := LNewLink;
        end;
        Inc(AStats.CloudMerges);
        LChanged := True;
        Break;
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
  LSplitCap := Min(256, Max(0, AOptions.MaxClouds - Length(AClouds)));
  for I := 0 to Min(High(AClouds), 511) do
  begin
    if (Length(LSplitAdded) >= LSplitCap) or
      (Length(AClouds) + Length(LSplitAdded) >= AOptions.MaxClouds) then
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
                  LNewLink.SinkFlux := 0;
                  LNewLink.LeakFlux := 0;
                  LNewLink.Pid := Default(TPidContingency);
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
      LSplitCloud.Members := Copy(AClouds[I].Members);
      LSplitCloud.NegSpaces := Copy(AClouds[I].NegSpaces);
      LSplitCloud.Obligations := Copy(AClouds[I].Obligations);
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
  LIslandIdx: Integer;
  LPos: TIslandPosition;
  LValidIslands: array of Cardinal;
  LKeepNeg: Integer;
  LMaskOk: Boolean;
  LWordIdx: Integer;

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
      if AClouds[I].Links[J].TargetKind = tkVacuum then
      begin
        AClouds[I].Links[J].TargetCloud := 0;
        AClouds[I].Links[J].TargetIsland := 0;
        AClouds[I].Links[J].TargetSpan := '';
        if LKeep <> J then
        begin
          AClouds[I].Links[LKeep] := AClouds[I].Links[J];
        end;
        Inc(LKeep);
        Continue;
      end;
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

    LKeepNeg := 0;
    for J := 0 to High(AClouds[I].NegSpaces) do
    begin
      if (AClouds[I].NegSpaces[J].TargetSpan <> '') and
        LMap.FindWithIndex(AClouds[I].NegSpaces[J].TargetSpan, LIslandId,
          LPos, LIslandIdx) and (LIslandId > 0) and (LIslandIdx >= 0) then
      begin
        LMaskOk := True;
        for LWordIdx := 0 to 3 do
        begin
          if (AClouds[I].NegSpaces[J].Mask.SeenFollowers[LWordIdx] and
            (not LMap.IslandNegSpaces[LIslandIdx].SeenFollowers[LWordIdx])) <> 0 then
          begin
            LMaskOk := False;
            Break;
          end;
        end;
        if LMaskOk then
        begin
          AClouds[I].NegSpaces[J].TargetIsland := LIslandId;
          if LKeepNeg <> J then
          begin
            AClouds[I].NegSpaces[LKeepNeg] := AClouds[I].NegSpaces[J];
          end;
          Inc(LKeepNeg);
        end;
      end;
    end;
    SetLength(AClouds[I].NegSpaces, LKeepNeg);
  end;
end;

procedure FinalizeModelRevisionTotals(var AModel: TMuseModel);
var
  LCloud: TMuseCloud;
  LIsland: TMuseIsland;
  LLink: TCloudLink;
  LRevCont: Int64;
  LRevStop: Int64;
  LSumCont: Int64;
  LSumStop: Int64;
begin
  LRevStop := Max(Int64(0), AModel.RevTotalStop);
  LRevCont := Max(Int64(0), AModel.RevTotalCont);
  LSumStop := 0;
  LSumCont := 0;
  for LIsland in AModel.Islands do
  begin
    if LIsland.Flux.SinkFlux > 0 then
    begin
      Inc(LSumStop, LIsland.Flux.SinkFlux);
    end;
    if LIsland.Flux.OutFlux > 0 then
    begin
      Inc(LSumCont, LIsland.Flux.OutFlux);
    end;
  end;
  if LSumStop > LRevStop then
  begin
    LRevStop := LSumStop;
  end;
  if LSumCont > LRevCont then
  begin
    LRevCont := LSumCont;
  end;
  for LCloud in AModel.Clouds do
  begin
    if LCloud.CloudStop > LRevStop then
    begin
      LRevStop := LCloud.CloudStop;
    end;
    if LCloud.CloudCont > LRevCont then
    begin
      LRevCont := LCloud.CloudCont;
    end;
    for LLink in LCloud.Links do
    begin
      if Int64(LLink.Pid.JointStop) + Int64(LLink.Pid.LocalOnlyStop) > LRevStop then
      begin
        LRevStop := Int64(LLink.Pid.JointStop) + Int64(LLink.Pid.LocalOnlyStop);
      end;
      if Int64(LLink.Pid.JointCont) + Int64(LLink.Pid.LocalOnlyCont) > LRevCont then
      begin
        LRevCont := Int64(LLink.Pid.JointCont) + Int64(LLink.Pid.LocalOnlyCont);
      end;
      if Int64(LLink.Pid.LocalOnlyStop) + LCloud.CloudStop > LRevStop then
      begin
        LRevStop := Int64(LLink.Pid.LocalOnlyStop) + LCloud.CloudStop;
      end;
      if Int64(LLink.Pid.LocalOnlyCont) + LCloud.CloudCont > LRevCont then
      begin
        LRevCont := Int64(LLink.Pid.LocalOnlyCont) + LCloud.CloudCont;
      end;
    end;
  end;
  AModel.RevTotalStop := LRevStop;
  AModel.RevTotalCont := LRevCont;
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
  LTotalSelected: Int64;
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
  LEmptyEof: array of Int64;
  LNextTotals: array of Int64;
  LNextBytes: array of array of Int64;
  LLinksAgg: TContextAggMap;
  LTrialsAgg: TTrialAggMap;
  LSourceClouds: array of array of Integer;
  LNegBuckets: array of TCloudNegativeSpaces;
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
  LCloudStop: Int64;
  LCloudCont: Int64;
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

  procedure ReadSourceWindow(const ASliceIdx: Integer; const AOffset: Int64;
    const ACount: Integer; var ABuffer: TBytes; const ADestOffset: Integer);
  var
    LStream: TStream;
  begin
    if ACount <= 0 then
    begin
      Exit;
    end;
    if LSlices[ASliceIdx].UseTape then
    begin
      LTape.Position := LSlices[ASliceIdx].TapeOffset + AOffset;
      LTape.ReadBuffer(ABuffer[ADestOffset], ACount);
    end
    else
    begin
      LStream := ASources[LSlices[ASliceIdx].SourceIndex].Stream;
      LStream.Position := LSlices[ASliceIdx].StreamStart + AOffset;
      LStream.ReadBuffer(ABuffer[ADestOffset], ACount);
    end;
  end;

  procedure BuildTapeAndBlocks;
  var
    LSrcIdx: Integer;
    LSrcBytes: Int64;
    LStreamStart: Int64;
    LStreamSize: Int64;
    LLo: Int64;
    LHi: Int64;
    LMid: Int64;
    LProbeByte: Byte;
    LSeekable: Boolean;
    LSliceIdx: Integer;
    LPos: Int64;
    LBlockIdx: Integer;
    LChunk: Int64;
    LMem: TMemoryStream;
    LTapeBytes: Int64;
    LOmittedHere: Boolean;
  begin
    LTotalBytes := 0;
    LTotalSelected := 0;
    LTapeBytes := 0;
    LSlices := nil;
    LUseDisk := False;
    LOmittedHere := False;
    LTape := nil;
    for LSrcIdx := 0 to High(ASources) do
    begin
      if (not ASources[LSrcIdx].Selected) or (ASources[LSrcIdx].Stream = nil) then
      begin
        Continue;
      end;
      LSeekable := False;
      LStreamStart := 0;
      LStreamSize := 0;
      try
        LStreamStart := ASources[LSrcIdx].Stream.Position;
        LStreamSize := ASources[LSrcIdx].Stream.Size;
        if (LStreamStart >= 0) and (LStreamSize >= LStreamStart) then
        begin
          { Verify the actual readable end in case the stream overrides Read
            with a prefix cap (e.g. TPrefixStream) without overriding Size. }
          if LStreamSize > LStreamStart then
          begin
            ASources[LSrcIdx].Stream.Position := LStreamSize - 1;
            if ASources[LSrcIdx].Stream.Read(LProbeByte, 1) <> 1 then
            begin
              LLo := LStreamStart;
              LHi := LStreamSize;
              while LLo < LHi do
              begin
                LMid := LLo + (LHi - LLo) div 2;
                ASources[LSrcIdx].Stream.Position := LMid;
                if ASources[LSrcIdx].Stream.Read(LProbeByte, 1) = 1 then
                begin
                  LLo := LMid + 1;
                end
                else
                begin
                  LHi := LMid;
                end;
              end;
              LStreamSize := LLo;
            end;
            ASources[LSrcIdx].Stream.Position := LStreamStart;
          end;
          LSeekable := True;
        end;
      except
        on EStreamError do
        begin
          LSeekable := False;
        end;
      end;
      LSliceIdx := Length(LSlices);
      SetLength(LSlices, LSliceIdx + 1);
      LSlices[LSliceIdx].SourceIndex := LSrcIdx;
      LSlices[LSliceIdx].StreamStart := LStreamStart;
      LSlices[LSliceIdx].TapeOffset := LTapeBytes;
      if LSeekable then
      begin
        { Stream directly in bounded 1 MiB windows over the full selected
          source without 64 MiB prefix truncation. }
        LSrcBytes := LStreamSize - LStreamStart;
        LSlices[LSliceIdx].UseTape := False;
        LSlices[LSliceIdx].Length := LSrcBytes;
        Inc(LTotalSelected, LSrcBytes);
        Inc(LTotalBytes, LSrcBytes);
      end
      else
      begin
        if LTape = nil then
        begin
          LTape := TMemoryStream.Create;
        end;
        LSlices[LSliceIdx].UseTape := True;
        LSrcBytes := 0;
        repeat
          LRead := ASources[LSrcIdx].Stream.Read(LBuffer[0], SizeOf(LBuffer));
          if LRead <= 0 then
          begin
            Break;
          end;
          Inc(LTotalSelected, LRead);
          LRemain := LOptions.MaxScratchBytes - LTapeBytes;
          if LRemain <= 0 then
          begin
            Inc(AStats.OmittedBytes, LRead);
            LOmittedHere := True;
            Continue;
          end;
          if LRead > LRemain then
          begin
            Inc(AStats.OmittedBytes, LRead - LRemain);
            LOmittedHere := True;
            LRead := Integer(LRemain);
          end;
          if (not LUseDisk) and (LTapeBytes + LRead > CCloudMemoryTape) then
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
          Inc(LTapeBytes, LRead);
          Inc(LTotalBytes, LRead);
          Inc(LSrcBytes, LRead);
        until False;
        LSlices[LSliceIdx].Length := LSrcBytes;
      end;
    end;
    AStats.SelectedBytes := LTotalSelected;
    AStats.ProcessedBytes := LTotalBytes;
    if LOmittedHere then
    begin
      Inc(AStats.TruncatedStages);
    end;
    if LUseDisk and (LTape <> nil) then
    begin
      AStats.ScratchBytes := LTape.Size;
    end;
    { Partition all selected sources into deterministic source-aligned <= 1 MiB
      blocks covering 100% of every seekable source. }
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
        LBlocks[LBlockIdx].SourceLength := LSlices[LSliceIdx].Length;
        LBlocks[LBlockIdx].TapeOffset := LSlices[LSliceIdx].TapeOffset + LPos;
        LBlocks[LBlockIdx].LeftGuard := Integer(Min(LPos,
          Int64(LOptions.MaxGapBytes + LOptions.MaxSequenceBytes)));
        LBlocks[LBlockIdx].Count := Integer(LChunk);
        LBlocks[LBlockIdx].RightGuard := Integer(Min(
          LSlices[LSliceIdx].Length - (LPos + LChunk),
          Int64(LOptions.MaxSequenceBytes + 1)));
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
      ReadSourceWindow(LBlocks[LB].SourceSlot,
        LBlocks[LB].SourceOffset - LBlocks[LB].LeftGuard, LNeed, ABuffer, LAt);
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
    LRunScratch: TStream;
    LSpoolCount: Int64;
    LSpoolIdx: Int64;
    LRecLen: Word;
    LLeftD: Byte;
    LRightD: Byte;
    LLeftB: SmallInt;
    LRightB: SmallInt;
    LRecBytes: RawByteString;
    LRecSup: Int64;
    LRecSrc: Integer;
    LRecOff: Int64;
    LScratchBuf: TBytes;
    LScratchBufUsed: Integer;
    LScratchBufPos: Integer;
    LScratchWritten: Int64;

    procedure FlushScratchWrite;
    begin
      if LScratchBufUsed > 0 then
      begin
        LRunScratch.WriteBuffer(LScratchBuf[0], LScratchBufUsed);
        LScratchBufUsed := 0;
      end;
    end;

    procedure WriteScratchBytes(const AData; const ASize: Integer);
    begin
      if ASize <= 0 then
      begin
        Exit;
      end;
      if LScratchBufUsed + ASize > Length(LScratchBuf) then
      begin
        FlushScratchWrite;
      end;
      if ASize > Length(LScratchBuf) then
      begin
        LRunScratch.WriteBuffer(AData, ASize);
      end
      else
      begin
        Move(AData, LScratchBuf[LScratchBufUsed], ASize);
        Inc(LScratchBufUsed, ASize);
      end;
      Inc(LScratchWritten, ASize);
    end;

    procedure ReadScratchBytes(out AData; const ASize: Integer);
    var
      LDest: PByte;
      LNeed: Integer;
      LTake: Integer;
    begin
      if ASize <= 0 then
      begin
        Exit;
      end;
      if LScratchBufPos + ASize <= LScratchBufUsed then
      begin
        Move(LScratchBuf[LScratchBufPos], AData, ASize);
        Inc(LScratchBufPos, ASize);
        Exit;
      end;
      LDest := @AData;
      LNeed := ASize;
      while LNeed > 0 do
      begin
        if LScratchBufPos >= LScratchBufUsed then
        begin
          LScratchBufUsed := LRunScratch.Read(LScratchBuf[0],
            Length(LScratchBuf));
          LScratchBufPos := 0;
          if LScratchBufUsed <= 0 then
          begin
            raise EReadError.Create('Unexpected EOF reading cloud scratch');
          end;
        end;
        LTake := Min(LNeed, LScratchBufUsed - LScratchBufPos);
        Move(LScratchBuf[LScratchBufPos], LDest^, LTake);
        Inc(LScratchBufPos, LTake);
        Inc(LDest, LTake);
        Dec(LNeed, LTake);
      end;
    end;

    procedure FoldCandidate(const ABytes: RawByteString; const ASrc: Integer;
      const AOff: Int64; const ALeftB, ARightB, ALeftD, ARightD: Integer;
      const ASup: Int64);
    begin
      LSlot := LCandMap.AddOrUpdate(ABytes, ASrc, AOff, ALeftB, ARightB, ASup);
      if LSlot >= 0 then
      begin
        if ARightD >= 2 then
        begin
          LCandMap.Items[LSlot].RightDistinct := 2;
        end;
        if ALeftD >= 2 then
        begin
          LCandMap.Items[LSlot].LeftDistinct := 2;
        end;
      end;
    end;

  begin
    LCandMap.Init(512, CGlobalCandidatePool);
    if Length(LBlocks) = 0 then
    begin
      Exit;
    end;
    LStride := Integer(Max(Int64(1),
      Min(Int64(128), (LTotalBytes + 65535) div 65536)));
    LRunScratch := nil;
    LSpoolCount := 0;
    LScratchBuf := nil;
    LScratchBufUsed := 0;
    LScratchBufPos := 0;
    LScratchWritten := 0;
    if LTotalBytes > CCloudMemoryTape then
    begin
      LRunScratch := CreateCloudScratchFile;
      SetLength(LScratchBuf, CScratchBufferBytes);
    end;
    try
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
            Inc(AStats.SampledBytes, LWorkers[LW].FSampledBytes);
            { Deterministic block-order spool or fold for exact worker parity. }
            for LIdx := 0 to LWorkers[LW].FMap.Count - 1 do
            begin
              LItem := LWorkers[LW].FMap.Items[LIdx];
              if (LRunScratch <> nil) and
                (LScratchWritten + Int64(Length(LItem.Bytes)) + 32 <=
                LOptions.MaxScratchBytes) then
              begin
                LRecLen := Word(Length(LItem.Bytes));
                LLeftD := Byte(Min(2, LItem.LeftDistinct));
                LRightD := Byte(Min(2, LItem.RightDistinct));
                LLeftB := SmallInt(LItem.LastLeftByte);
                LRightB := SmallInt(LItem.LastRightByte);
                WriteScratchBytes(LRecLen, SizeOf(LRecLen));
                if LRecLen > 0 then
                begin
                  WriteScratchBytes(LItem.Bytes[1], LRecLen);
                end;
                WriteScratchBytes(LItem.Support, SizeOf(LItem.Support));
                WriteScratchBytes(LItem.FirstSource,
                  SizeOf(LItem.FirstSource));
                WriteScratchBytes(LItem.FirstOffset,
                  SizeOf(LItem.FirstOffset));
                WriteScratchBytes(LLeftD, SizeOf(LLeftD));
                WriteScratchBytes(LRightD, SizeOf(LRightD));
                WriteScratchBytes(LLeftB, SizeOf(LLeftB));
                WriteScratchBytes(LRightB, SizeOf(LRightB));
                Inc(LSpoolCount);
              end
              else
              begin
                FoldCandidate(LItem.Bytes, LItem.FirstSource, LItem.FirstOffset,
                  LItem.LastLeftByte, LItem.LastRightByte, LItem.LeftDistinct,
                  LItem.RightDistinct, LItem.Support);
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
      if LRunScratch <> nil then
      begin
        FlushScratchWrite;
        if LScratchWritten > AStats.ScratchBytes then
        begin
          AStats.ScratchBytes := LScratchWritten;
        end;
        LRunScratch.Position := 0;
        LScratchBufUsed := 0;
        LScratchBufPos := 0;
        LSpoolIdx := 0;
        while LSpoolIdx < LSpoolCount do
        begin
          ReadScratchBytes(LRecLen, SizeOf(LRecLen));
          SetLength(LRecBytes, LRecLen);
          if LRecLen > 0 then
          begin
            ReadScratchBytes(LRecBytes[1], LRecLen);
          end;
          ReadScratchBytes(LRecSup, SizeOf(LRecSup));
          ReadScratchBytes(LRecSrc, SizeOf(LRecSrc));
          ReadScratchBytes(LRecOff, SizeOf(LRecOff));
          ReadScratchBytes(LLeftD, SizeOf(LLeftD));
          ReadScratchBytes(LRightD, SizeOf(LRightD));
          ReadScratchBytes(LLeftB, SizeOf(LLeftB));
          ReadScratchBytes(LRightB, SizeOf(LRightB));
          FoldCandidate(LRecBytes, LRecSrc, LRecOff, LLeftB, LRightB,
            LLeftD, LRightD, LRecSup);
          Inc(LSpoolIdx);
        end;
      end;
    finally
      LRunScratch.Free;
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
      SetLength(LEmptyEof, LSeqMatcher.Count);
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
              Inc(LEmptyEof[LI], LWorkers[LW].FEmptyEof[LI]);
              Inc(LNextTotals[LI], LWorkers[LW].FNextTotals[LI]);
              if Length(LWorkers[LW].FNextBytes[LI]) > 0 then
              begin
                if Length(LNextBytes[LI]) = 0 then
                begin
                  SetLength(LNextBytes[LI], 257);
                end;
                for LB := 0 to 256 do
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
              if (not LFound) and (Length(LSourceClouds[LSlot]) < CMaxSourceClouds) then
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
            LLinksAgg.AddHit(LItem.SrcCloud, LItem.CondCloud, LItem.NextOutcome,
              LItem.TargetCloud, LItem.Scope, LItem.MinDistance, LItem.Support);
            if LItem.MaxDistance > LItem.MinDistance then
            begin
              LLinksAgg.AddHit(LItem.SrcCloud, LItem.CondCloud, LItem.NextOutcome,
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
    LChunkBuf: TBytes;
    LOffset: Int64;
    LChunk: Integer;
    LRight: Integer;
    LPos: Integer;
    LScan: Integer;
    LNode: Integer;
    LId: Integer;
    LNextOut: Word;
    LHasOut: Boolean;
    LCondIdx: Integer;
    LCond: Integer;
    LPriorHasTrigger: Boolean;
    LK: Integer;
  begin
    if (LOptions.MaxHistoryFrames <= 0) or (Length(LSlices) < 2) then
    begin
      Exit;
    end;
    LChunkBuf := nil;
    for LSliceIdx := 1 to High(LSlices) do
    begin
      if LSlices[LSliceIdx].Length <= 0 then
      begin
        Continue;
      end;
      LOffset := 0;
      while LOffset < LSlices[LSliceIdx].Length do
      begin
        LChunk := Integer(Min(Int64(CCloudBlockSize),
          LSlices[LSliceIdx].Length - LOffset));
        LRight := Integer(Min(Int64(LSeqMatcher.MaxLen + 1),
          LSlices[LSliceIdx].Length - (LOffset + LChunk)));
        if Length(LChunkBuf) < LChunk + LRight then
        begin
          SetLength(LChunkBuf, LChunk + LRight);
        end;
        ReadSourceWindow(LSliceIdx, LOffset, LChunk + LRight, LChunkBuf, 0);
        for LPos := 0 to LChunk - 1 do
        begin
          LNode := 0;
          LScan := LPos;
          while (LScan < LChunk + LRight) and
            (LScan - LPos < LSeqMatcher.MaxLen) do
          begin
            LNode := LSeqMatcher.Step(LNode, LChunkBuf[LScan]);
            if LNode < 0 then
            begin
              Break;
            end;
            LId := LSeqMatcher.Trie[LNode].Cloud;
            if (LId >= 0) and LIsAmbiguous[LId] and
              (not LHasSingleZeroConflict[LId]) then
            begin
              LHasOut := False;
              LNextOut := 0;
              if LScan + 1 < LChunk + LRight then
              begin
                LHasOut := True;
                LNextOut := LChunkBuf[LScan + 1];
              end
              else if LOffset + Int64(LScan) + 1 = LSlices[LSliceIdx].Length then
              begin
                LHasOut := True;
                LNextOut := CNextOutcomeVacuum;
              end;
              if LHasOut then
              begin
                for LFrameDist := 1 to Min(LOptions.MaxHistoryFrames, LSliceIdx) do
                begin
                  LPrior := LSliceIdx - LFrameDist;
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
                    LLinksAgg.AddHit(LId, LCond, LNextOut, -1, clsHistory,
                      LFrameDist, 1);
                    LTrialsAgg.AddTrial(LId, LCond, clsHistory, 1);
                  end;
                end;
              end;
            end;
            Inc(LScan);
          end;
        end;
        Inc(LOffset, LChunk);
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

  procedure ResolveCloudTailSpan(const ACloudIdx: Integer;
    out AIslandId: Cardinal; out ASpan: RawByteString;
    out AIslandIdx: Integer);
  var
    LMemberIdx: Integer;
    LMaxOrd: Integer;
    LPosTmp: TIslandPosition;
  begin
    AIslandId := 0;
    ASpan := '';
    AIslandIdx := -1;
    if (ACloudIdx < 0) or (ACloudIdx > High(Result)) then
    begin
      Exit;
    end;
    if (Result[ACloudIdx].Sequence <> '') and
      LMap.FindWithIndex(Result[ACloudIdx].Sequence, AIslandId, LPosTmp,
        AIslandIdx) and (AIslandId > 0) then
    begin
      ASpan := Result[ACloudIdx].Sequence;
      Exit;
    end;
    LMaxOrd := -2;
    for LMemberIdx := 0 to High(Result[ACloudIdx].Members) do
    begin
      if (Result[ACloudIdx].Members[LMemberIdx].Span <> '') and
        (Result[ACloudIdx].Members[LMemberIdx].Ordinal >= LMaxOrd) then
      begin
        if LMap.FindWithIndex(Result[ACloudIdx].Members[LMemberIdx].Span,
          AIslandId, LPosTmp, AIslandIdx) and (AIslandId > 0) then
        begin
          LMaxOrd := Result[ACloudIdx].Members[LMemberIdx].Ordinal;
          ASpan := Result[ACloudIdx].Members[LMemberIdx].Span;
        end;
      end;
    end;
  end;

  procedure AccumulateNegSpacesFromAgg;
  var
    LAggIdx: Integer;
    LCondIdx: Integer;
    LSrcIdx: Integer;
    LOutCode: Word;
    LScope: TCloudLinkScope;
    LSup: Int64;
    LIslandId: Cardinal;
    LIslandIdx: Integer;
    LSpan: RawByteString;
    LEntryIdx: Integer;
    LFound: Boolean;
    LMaxBucket: Integer;
  begin
    if Length(LNegBuckets) = 0 then
    begin
      Exit;
    end;
    LMaxBucket := Max(LOptions.MaxLinksPerCloud * 2, 128);
    for LAggIdx := 0 to LLinksAgg.Count - 1 do
    begin
      LCondIdx := LLinksAgg.Items[LAggIdx].CondCloud;
      LSrcIdx := LLinksAgg.Items[LAggIdx].SrcCloud;
      if (LCondIdx < 0) or (LCondIdx > High(LNegBuckets)) or
        (LSrcIdx < 0) or (LSrcIdx > High(Result)) then
      begin
        Continue;
      end;
      LSup := LLinksAgg.Items[LAggIdx].Support;
      if LSup <= 0 then
      begin
        Continue;
      end;
      ResolveCloudTailSpan(LSrcIdx, LIslandId, LSpan, LIslandIdx);
      if (LIslandId = 0) or (LSpan = '') or (LIslandIdx < 0) or
        (LMap.IslandNegSpaces[LIslandIdx].TotalExposures = 0) then
      begin
        Continue;
      end;
      LOutCode := LLinksAgg.Items[LAggIdx].NextOutcome;
      if (LOutCode < CNextOutcomeVacuum) and
        ((LMap.IslandNegSpaces[LIslandIdx].SeenFollowers[LOutCode shr 6] and
        (QWord(1) shl (LOutCode and 63))) = 0) then
      begin
        Continue;
      end;
      LScope := LLinksAgg.Items[LAggIdx].Scope;
      LFound := False;
      for LEntryIdx := 0 to High(LNegBuckets[LCondIdx]) do
      begin
        if (LNegBuckets[LCondIdx][LEntryIdx].TargetIsland = LIslandId) and
          (LNegBuckets[LCondIdx][LEntryIdx].TargetSpan = LSpan) and
          (LNegBuckets[LCondIdx][LEntryIdx].Scope = LScope) then
        begin
          LFound := True;
          Break;
        end;
      end;
      if not LFound then
      begin
        if Length(LNegBuckets[LCondIdx]) >= LMaxBucket then
        begin
          Continue;
        end;
        LEntryIdx := Length(LNegBuckets[LCondIdx]);
        SetLength(LNegBuckets[LCondIdx], LEntryIdx + 1);
        LNegBuckets[LCondIdx][LEntryIdx] := Default(TCloudNegativeSpace);
        LNegBuckets[LCondIdx][LEntryIdx].TargetIsland := LIslandId;
        LNegBuckets[LCondIdx][LEntryIdx].TargetSpan := LSpan;
        LNegBuckets[LCondIdx][LEntryIdx].Scope := LScope;
      end;
      if LOutCode = CNextOutcomeVacuum then
      begin
        RecordEofExposure(LNegBuckets[LCondIdx][LEntryIdx].Mask, LSup);
      end
      else
      begin
        RecordFollowerByte(LNegBuckets[LCondIdx][LEntryIdx].Mask,
          Byte(LOutCode), LSup);
      end;
    end;
  end;

  procedure FinalizeNegSpaces;
  type
    TRankedNeg = record
      Entry: TCloudNegativeSpace;
      Score: QWord;
    end;
  var
    LCondIdx: Integer;
    LEntryIdx: Integer;
    LOtherIdx: Integer;
    LCap: Integer;
    LRanked: array of TRankedNeg;
    LSwap: TRankedNeg;
    LIslandId: Cardinal;
    LIslandIdx: Integer;
    LPosTmp: TIslandPosition;
    LDiffMask: TByteMask256;
    LDiffPop: Word;
    LCtxPop: Word;
    LGlobalPop: Word;
    LWordIdx: Integer;
    LFlags: Byte;
    LKeepCount: Integer;

    function RankedBetter(const ALeft, ARight: TRankedNeg): Boolean;
    begin
      if ALeft.Score <> ARight.Score then
      begin
        Exit(ALeft.Score > ARight.Score);
      end;
      if ALeft.Entry.Mask.TotalExposures <> ARight.Entry.Mask.TotalExposures then
      begin
        Exit(ALeft.Entry.Mask.TotalExposures > ARight.Entry.Mask.TotalExposures);
      end;
      if ALeft.Entry.TargetIsland <> ARight.Entry.TargetIsland then
      begin
        Exit(ALeft.Entry.TargetIsland < ARight.Entry.TargetIsland);
      end;
      if ALeft.Entry.Scope <> ARight.Entry.Scope then
      begin
        Exit(Ord(ALeft.Entry.Scope) < Ord(ARight.Entry.Scope));
      end;
      Result := ALeft.Entry.TargetSpan < ARight.Entry.TargetSpan;
    end;

  begin
    LCap := Min(LOptions.MaxLinksPerCloud, 64);
    if LCap <= 0 then
    begin
      Exit;
    end;
    for LCondIdx := 0 to High(LNegBuckets) do
    begin
      if (LCondIdx > High(Result)) or (Length(LNegBuckets[LCondIdx]) = 0) then
      begin
        Continue;
      end;
      SetLength(LRanked, Length(LNegBuckets[LCondIdx]));
      LKeepCount := 0;
      for LEntryIdx := 0 to High(LNegBuckets[LCondIdx]) do
      begin
        if LNegBuckets[LCondIdx][LEntryIdx].Mask.TotalExposures = 0 then
        begin
          Continue;
        end;
        if (not LMap.FindWithIndex(LNegBuckets[LCondIdx][LEntryIdx].TargetSpan,
          LIslandId, LPosTmp, LIslandIdx)) or (LIslandIdx < 0) then
        begin
          Continue;
        end;
        for LWordIdx := 0 to 3 do
        begin
          LDiffMask[LWordIdx] :=
            LMap.IslandNegSpaces[LIslandIdx].SeenFollowers[LWordIdx] and
            (not LNegBuckets[LCondIdx][LEntryIdx].Mask.SeenFollowers[LWordIdx]);
        end;
        LDiffPop := PopCount256(LDiffMask);
        LCtxPop := PopCount256(LNegBuckets[LCondIdx][LEntryIdx].Mask.SeenFollowers);
        LGlobalPop := PopCount256(LMap.IslandNegSpaces[LIslandIdx].SeenFollowers);
        LFlags := 0;
        if (QWord(LNegBuckets[LCondIdx][LEntryIdx].Mask.TotalExposures) >=
          QWord(LOptions.MinSupport)) and
          ((LNegBuckets[LCondIdx][LEntryIdx].Mask.EofExposures = 0) or
          (LCtxPop = 0) or
          (QWord(LNegBuckets[LCondIdx][LEntryIdx].Mask.TotalExposures) >=
          QWord(2) * QWord(LGlobalPop))) then
        begin
          LFlags := LFlags or CNegSpaceFlagValidatedLocal;
          if ((LNegBuckets[LCondIdx][LEntryIdx].Mask.EofExposures = 0) or
            (LCtxPop = 0)) and
            (QWord(LNegBuckets[LCondIdx][LEntryIdx].Mask.TotalExposures) >=
            QWord(Max(Int64(4), LOptions.MinSupport * 2))) then
          begin
            LFlags := LFlags or CNegSpaceFlagValidatedBroader;
          end;
        end;
        if LNegBuckets[LCondIdx][LEntryIdx].Scope = clsHistory then
        begin
          LFlags := LFlags or CNegSpaceFlagAuthoredTurn;
        end;
        LRanked[LKeepCount].Entry := LNegBuckets[LCondIdx][LEntryIdx];
        LRanked[LKeepCount].Entry.Flags := LFlags;
        LRanked[LKeepCount].Score := QWord(Max(1, Integer(LDiffPop))) *
          QWord(LNegBuckets[LCondIdx][LEntryIdx].Mask.TotalExposures);
        Inc(LKeepCount);
      end;
      for LEntryIdx := 0 to LKeepCount - 2 do
      begin
        for LOtherIdx := LEntryIdx + 1 to LKeepCount - 1 do
        begin
          if RankedBetter(LRanked[LOtherIdx], LRanked[LEntryIdx]) then
          begin
            LSwap := LRanked[LEntryIdx];
            LRanked[LEntryIdx] := LRanked[LOtherIdx];
            LRanked[LOtherIdx] := LSwap;
          end;
        end;
      end;
      if LKeepCount > LCap then
      begin
        LKeepCount := LCap;
      end;
      SetLength(Result[LCondIdx].NegSpaces, LKeepCount);
      for LEntryIdx := 0 to LKeepCount - 1 do
      begin
        Result[LCondIdx].NegSpaces[LEntryIdx] := LRanked[LEntryIdx].Entry;
      end;
    end;
  end;

  procedure DiscoverCloudObligations;
  type
    TOpenEntry = record
      CloudIdx: Integer;
      StartOff: Int64;
      EndOff: Int64;
      SeenCount: Integer;
      SeenTargets: array[0..CMaxOpenSeen - 1] of Integer;
      SeenDelays: array[0..CMaxOpenSeen - 1] of Word;
      SeenDepths: array[0..CMaxOpenSeen - 1] of Byte;
    end;
    TObligCand = record
      TargetCloudIdx: Integer;
      Estimate: Int64;
      Fulfill: Int64;
      MaxDelay: Word;
      MaxDepth: Byte;
    end;
    TObligSlotArr = array[0..CMaxObligCandSlots - 1] of TObligCand;
    TFlatOblig = record
      SrcIdx: Integer;
      TgtIdx: Integer;
      Flags: Byte;
      MaxDepth: Byte;
      MaxDelay: Word;
      Fulfill: Int64;
      Unfulfilled: Int64;
      Suppressed: Boolean;
    end;
  var
    LCloudCount: Integer;
    LEpisodes: array of Int64;
    LSlots: array of TObligSlotArr;
    LSlotCounts: array of Integer;
    LOpenRing: array of TOpenEntry;
    LOpenCount: Integer;
    LChunkBuf: TBytes;
    LSliceIdx: Integer;
    LOffset: Int64;
    LChunk: Integer;
    LRight: Integer;
    LPos: Integer;
    LScan: Integer;
    LNode: Integer;
    LId: Integer;
    LHitStart: Int64;
    LHitEnd: Int64;
    LUsedStamp: array of Integer;
    LOpenCloudCount: array of Integer;
    LHitStamp: Integer;
    LSrcCloud: Integer;
    LSampleStep: Int64;
    LWinLen: Int64;
    LK: Integer;
    LM: Integer;
    LKeepOpen: Integer;
    LDelay: Word;
    LDepth: Byte;
    LTgt: Integer;
    LFlat: array of TFlatOblig;
    LFlatCount: Integer;
    LFinalList: array of TCloudObligation;
    LFinalCount: Integer;
    LObligSwap: TCloudObligation;
    LUnfulfilled: Int64;
    LTrialsVal: Int64;
    LFlags: Byte;
    LCi: Integer;
    LSj: Integer;
    LSk: Integer;

    function SeqContains(const AHaystack, ANeedle: RawByteString): Boolean;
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

    function FlatCloserBeats(const ABetter, AWorse: TFlatOblig): Boolean;
    begin
      if ABetter.Fulfill <> AWorse.Fulfill then
      begin
        Exit(ABetter.Fulfill > AWorse.Fulfill);
      end;
      if ABetter.MaxDepth <> AWorse.MaxDepth then
      begin
        Exit(ABetter.MaxDepth > AWorse.MaxDepth);
      end;
      if ABetter.Unfulfilled <> AWorse.Unfulfilled then
      begin
        Exit(ABetter.Unfulfilled < AWorse.Unfulfilled);
      end;
      if Length(LSeqStrings[ABetter.TgtIdx]) <> Length(LSeqStrings[AWorse.TgtIdx]) then
      begin
        Exit(Length(LSeqStrings[ABetter.TgtIdx]) >
          Length(LSeqStrings[AWorse.TgtIdx]));
      end;
      Result := ABetter.TgtIdx < AWorse.TgtIdx;
    end;

    function FlatOpenerBeats(const ABetter, AWorse: TFlatOblig): Boolean;
    begin
      if ABetter.Fulfill <> AWorse.Fulfill then
      begin
        Exit(ABetter.Fulfill > AWorse.Fulfill);
      end;
      if ABetter.MaxDepth <> AWorse.MaxDepth then
      begin
        Exit(ABetter.MaxDepth > AWorse.MaxDepth);
      end;
      if ABetter.Unfulfilled <> AWorse.Unfulfilled then
      begin
        Exit(ABetter.Unfulfilled < AWorse.Unfulfilled);
      end;
      if Length(LSeqStrings[ABetter.SrcIdx]) <> Length(LSeqStrings[AWorse.SrcIdx]) then
      begin
        Exit(Length(LSeqStrings[ABetter.SrcIdx]) >
          Length(LSeqStrings[AWorse.SrcIdx]));
      end;
      Result := ABetter.SrcIdx < AWorse.SrcIdx;
    end;

    procedure AddCand(var ASlots: TObligSlotArr; var ACount: Integer;
      const ATargetIdx: Integer; const ADelay: Word; const ADepth: Byte);
    var
      LI: Integer;
      LMinSlot: Integer;
    begin
      for LI := 0 to ACount - 1 do
      begin
        if ASlots[LI].TargetCloudIdx = ATargetIdx then
        begin
          Inc(ASlots[LI].Estimate);
          Inc(ASlots[LI].Fulfill);
          if ADelay > ASlots[LI].MaxDelay then
          begin
            ASlots[LI].MaxDelay := ADelay;
          end;
          if ADepth > ASlots[LI].MaxDepth then
          begin
            ASlots[LI].MaxDepth := ADepth;
          end;
          Exit;
        end;
      end;
      if ACount < CMaxObligCandSlots then
      begin
        ASlots[ACount].TargetCloudIdx := ATargetIdx;
        ASlots[ACount].Estimate := 1;
        ASlots[ACount].Fulfill := 1;
        ASlots[ACount].MaxDelay := ADelay;
        ASlots[ACount].MaxDepth := ADepth;
        Inc(ACount);
        Exit;
      end;
      { The Space-Saving estimate includes evicted targets' observations.
        Use it only for admission. A hard obligation needs actual hits for
        this target, so restart the lower bound on every replacement. }
      LMinSlot := 0;
      for LI := 1 to CMaxObligCandSlots - 1 do
      begin
        if (ASlots[LI].Estimate < ASlots[LMinSlot].Estimate) or
          ((ASlots[LI].Estimate = ASlots[LMinSlot].Estimate) and
          (ASlots[LI].TargetCloudIdx > ASlots[LMinSlot].TargetCloudIdx)) then
        begin
          LMinSlot := LI;
        end;
      end;
      ASlots[LMinSlot].TargetCloudIdx := ATargetIdx;
      Inc(ASlots[LMinSlot].Estimate);
      ASlots[LMinSlot].Fulfill := 1;
      ASlots[LMinSlot].MaxDelay := ADelay;
      ASlots[LMinSlot].MaxDepth := ADepth;
    end;

    procedure CloseOpen(const AEntry: TOpenEntry);
    var
      LI: Integer;
    begin
      if LOpenCloudCount[AEntry.CloudIdx] > 0 then
      begin
        Dec(LOpenCloudCount[AEntry.CloudIdx]);
      end;
      Inc(LEpisodes[AEntry.CloudIdx]);
      for LI := 0 to AEntry.SeenCount - 1 do
      begin
        AddCand(LSlots[AEntry.CloudIdx], LSlotCounts[AEntry.CloudIdx],
          AEntry.SeenTargets[LI], AEntry.SeenDelays[LI],
          AEntry.SeenDepths[LI]);
      end;
    end;

    procedure AppendFinalOblig(const ATargetCloudId: Cardinal;
      const AFlags, AMaxDepth: Byte; const AMaxDelay: Word;
      const AFulfill, AConflict: Int64);
    var
      LI: Integer;
    begin
      for LI := 0 to LFinalCount - 1 do
      begin
        if LFinalList[LI].TargetCloudId = ATargetCloudId then
        begin
          if AFulfill > LFinalList[LI].FulfillSupport then
          begin
            LFinalList[LI].Flags := AFlags;
            LFinalList[LI].MaxDepth := AMaxDepth;
            LFinalList[LI].MaxDelayBytes := AMaxDelay;
            LFinalList[LI].FulfillSupport := AFulfill;
            LFinalList[LI].UnfulfilledConflict := AConflict;
          end;
          Exit;
        end;
      end;
      if LFinalCount = Length(LFinalList) then
      begin
        SetLength(LFinalList, Max(8, LFinalCount * 2));
      end;
      LFinalList[LFinalCount].TargetCloudId := ATargetCloudId;
      LFinalList[LFinalCount].Flags := AFlags;
      LFinalList[LFinalCount].MaxDepth := AMaxDepth;
      LFinalList[LFinalCount].MaxDelayBytes := AMaxDelay;
      LFinalList[LFinalCount].FulfillSupport := AFulfill;
      LFinalList[LFinalCount].UnfulfilledConflict := AConflict;
      Inc(LFinalCount);
    end;

    function OpenHasTarget(const AEntry: TOpenEntry;
      const ATargetIdx: Integer): Boolean;
    var
      LI: Integer;
    begin
      for LI := 0 to AEntry.SeenCount - 1 do
      begin
        if AEntry.SeenTargets[LI] = ATargetIdx then
        begin
          Exit(True);
        end;
      end;
      Result := False;
    end;

  begin
    LCloudCount := LSeqMatcher.Count;
    if (LCloudCount < 2) or (Length(LSlices) = 0) then
    begin
      Exit;
    end;
    SetLength(LEpisodes, LCloudCount);
    SetLength(LSlots, LCloudCount);
    SetLength(LSlotCounts, LCloudCount);
    SetLength(LOpenRing, CMaxObligWindow);
    SetLength(LUsedStamp, LCloudCount);
    SetLength(LOpenCloudCount, LCloudCount);
    LHitStamp := 0;
    if LTotalBytes > CMaxObligScanBytes then
    begin
      LSampleStep := (LTotalBytes + CMaxObligScanBytes - 1) div
        CMaxObligScanBytes;
    end
    else
    begin
      LSampleStep := 1;
    end;
    LChunkBuf := nil;

    { Single linear O(L * 64) streaming scan per source for in-source
      structural & nested framing obligations (intervening gap >= 1 byte,
      MaxDelayBytes <= 256, Depth 1..3). Corpora > 4 MiB sample deterministic
      64 KiB windows so 90 MB enwik8 completes in bounded time. Cross-turn
      history stopping is owned by Vacuum/PID/NegSpace clsHistory links. }
    for LSliceIdx := 0 to High(LSlices) do
    begin
      if LSlices[LSliceIdx].Length <= 0 then
      begin
        Continue;
      end;
      LOpenCount := 0;
      LOffset := 0;
      while LOffset < LSlices[LSliceIdx].Length do
      begin
        if LSampleStep > 1 then
        begin
          LWinLen := CObligSampleWindow;
        end
        else
        begin
          LWinLen := CCloudBlockSize;
        end;
        LChunk := Integer(Min(LWinLen, LSlices[LSliceIdx].Length - LOffset));
        LRight := Integer(Min(Int64(LSeqMatcher.MaxLen),
          LSlices[LSliceIdx].Length - (LOffset + LChunk)));
        if Length(LChunkBuf) < LChunk + LRight then
        begin
          SetLength(LChunkBuf, LChunk + LRight);
        end;
        ReadSourceWindow(LSliceIdx, LOffset, LChunk + LRight, LChunkBuf, 0);
        for LPos := 0 to LChunk - 1 do
        begin
          LNode := LSeqMatcher.Step(0, LChunkBuf[LPos]);
          if LNode < 0 then
          begin
            Continue;
          end;
          LScan := LPos;
          while True do
          begin
            LId := LSeqMatcher.Trie[LNode].Cloud;
            if LId >= 0 then
            begin
              LHitStart := LOffset + LPos;
              LHitEnd := LOffset + LScan;
              { Expire open entries older than CMaxObligDelayBytes. }
              LKeepOpen := 0;
              for LK := 0 to LOpenCount - 1 do
              begin
                if LHitStart - LOpenRing[LK].EndOff > CMaxObligDelayBytes then
                begin
                  CloseOpen(LOpenRing[LK]);
                end
                else
                begin
                  if LKeepOpen <> LK then
                  begin
                    LOpenRing[LKeepOpen] := LOpenRing[LK];
                  end;
                  Inc(LKeepOpen);
                end;
              end;
              LOpenCount := LKeepOpen;

              { LIFO single-consumption match against open entries with a
                non-adjacent interior gap (LHitStart - EndOff >= 2), using O(1)
                LUsedStamp and LOpenCloudCount short-circuits. }
              if LHitStamp = High(Integer) then
              begin
                FillChar(LUsedStamp[0], Length(LUsedStamp) * SizeOf(Integer), 0);
                LHitStamp := 1;
              end
              else
              begin
                Inc(LHitStamp);
              end;
              for LK := LOpenCount - 1 downto 0 do
              begin
                LSrcCloud := LOpenRing[LK].CloudIdx;
                if (LSrcCloud = LId) or (LUsedStamp[LSrcCloud] = LHitStamp) or
                  (LOpenRing[LK].SeenCount >= CMaxOpenSeen) or
                  (LHitStart - LOpenRing[LK].EndOff < 2) or
                  (LHitStart - LOpenRing[LK].EndOff > CMaxObligDelayBytes) then
                begin
                  Continue;
                end;
                if SeqContains(LSeqStrings[LSrcCloud], LSeqStrings[LId]) or
                  SeqContains(LSeqStrings[LId], LSeqStrings[LSrcCloud]) then
                begin
                  LUsedStamp[LSrcCloud] := LHitStamp;
                  Continue;
                end;
                if OpenHasTarget(LOpenRing[LK], LId) then
                begin
                  Continue;
                end;
                if LOpenCloudCount[LSrcCloud] <= 1 then
                begin
                  LDepth := 1;
                end
                else
                begin
                  LDepth := 0;
                  for LM := 0 to LK do
                  begin
                    if (LOpenRing[LM].CloudIdx = LSrcCloud) and
                      (LHitStart - LOpenRing[LM].EndOff >= 2) and
                      (not OpenHasTarget(LOpenRing[LM], LId)) then
                    begin
                      if LDepth < 3 then
                      begin
                        Inc(LDepth);
                      end;
                    end;
                  end;
                  if LDepth < 1 then
                  begin
                    LDepth := 1;
                  end;
                end;
                LDelay := Word(Min(Int64(65535),
                  LHitStart - LOpenRing[LK].EndOff));
                LOpenRing[LK].SeenTargets[LOpenRing[LK].SeenCount] := LId;
                LOpenRing[LK].SeenDelays[LOpenRing[LK].SeenCount] := LDelay;
                LOpenRing[LK].SeenDepths[LOpenRing[LK].SeenCount] := LDepth;
                Inc(LOpenRing[LK].SeenCount);
                LUsedStamp[LSrcCloud] := LHitStamp;
              end;

              if LOpenCount = CMaxObligWindow then
              begin
                CloseOpen(LOpenRing[0]);
                for LK := 0 to CMaxObligWindow - 2 do
                begin
                  LOpenRing[LK] := LOpenRing[LK + 1];
                end;
                Dec(LOpenCount);
              end;
              LOpenRing[LOpenCount] := Default(TOpenEntry);
              LOpenRing[LOpenCount].CloudIdx := LId;
              LOpenRing[LOpenCount].StartOff := LHitStart;
              LOpenRing[LOpenCount].EndOff := LHitEnd;
              Inc(LOpenCount);
              Inc(LOpenCloudCount[LId]);
            end;
            Inc(LScan);
            if (LScan >= LChunk + LRight) or
              (LScan - LPos >= LSeqMatcher.MaxLen) then
            begin
              Break;
            end;
            LNode := LSeqMatcher.Step(LNode, LChunkBuf[LScan]);
            if LNode < 0 then
            begin
              Break;
            end;
          end;
        end;
        if LSampleStep > 1 then
        begin
          for LK := 0 to LOpenCount - 1 do
          begin
            CloseOpen(LOpenRing[LK]);
          end;
          LOpenCount := 0;
          Inc(LOffset, Int64(CObligSampleWindow) * LSampleStep);
        end
        else
        begin
          Inc(LOffset, LChunk);
        end;
      end;
      for LK := 0 to LOpenCount - 1 do
      begin
        CloseOpen(LOpenRing[LK]);
      end;
    end;

    { Stage 1: collect all validated in-source framing candidates. }
    LFlat := nil;
    LFlatCount := 0;
    for LCi := 0 to LCloudCount - 1 do
    begin
      if LEpisodes[LCi] < Max(Int64(2), LOptions.MinSupport) then
      begin
        Continue;
      end;
      for LSj := 0 to LSlotCounts[LCi] - 1 do
      begin
        LTgt := LSlots[LCi][LSj].TargetCloudIdx;
        if (LTgt < 0) or (LTgt >= LCloudCount) or (LTgt = LCi) then
        begin
          Continue;
        end;
        if SeqContains(LSeqStrings[LCi], LSeqStrings[LTgt]) or
          SeqContains(LSeqStrings[LTgt], LSeqStrings[LCi]) then
        begin
          Continue;
        end;
        if LSlots[LCi][LSj].Fulfill < Max(Int64(2), LOptions.MinSupport) then
        begin
          Continue;
        end;
        if LSlots[LCi][LSj].Fulfill * 10 < LEpisodes[LTgt] then
        begin
          Continue;
        end;
        LUnfulfilled := Max(Int64(0), LEpisodes[LCi] - LSlots[LCi][LSj].Fulfill);
        LTrialsVal := LSlots[LCi][LSj].Fulfill + LUnfulfilled;
        if (LTrialsVal <= 0) or
          (LSlots[LCi][LSj].Fulfill * Int64(1000000) <
          CMinObligPrecisionMillionths * LTrialsVal) then
        begin
          Continue;
        end;
        LFlags := CObligFlagInject or CObligFlagValidatedLocal;
        if (LUnfulfilled = 0) and (LSlots[LCi][LSj].Fulfill >= 3) then
        begin
          LFlags := LFlags or CObligFlagValidatedBroader;
        end;
        if LSlots[LCi][LSj].MaxDepth >= 2 then
        begin
          LFlags := LFlags or CObligFlagAllowSelfNest;
        end;
        if LFlatCount = Length(LFlat) then
        begin
          SetLength(LFlat, Max(16, LFlatCount * 2));
        end;
        LFlat[LFlatCount].SrcIdx := LCi;
        LFlat[LFlatCount].TgtIdx := LTgt;
        LFlat[LFlatCount].Flags := LFlags;
        LFlat[LFlatCount].MaxDepth :=
          Byte(Min(3, Max(1, Integer(LSlots[LCi][LSj].MaxDepth))));
        LFlat[LFlatCount].MaxDelay := LSlots[LCi][LSj].MaxDelay;
        LFlat[LFlatCount].Fulfill := LSlots[LCi][LSj].Fulfill;
        LFlat[LFlatCount].Unfulfilled := LUnfulfilled;
        LFlat[LFlatCount].Suppressed := False;
        Inc(LFlatCount);
      end;
    end;

    { Stage 2a: suppress redundant substring/superstring closers for the same
      opener (e.g. '</a', '/a>', '</' dominated by '</a>'). }
    for LSj := 0 to LFlatCount - 1 do
    begin
      for LSk := 0 to LFlatCount - 1 do
      begin
        if (LSj = LSk) or (LFlat[LSj].SrcIdx <> LFlat[LSk].SrcIdx) then
        begin
          Continue;
        end;
        if (SeqContains(LSeqStrings[LFlat[LSk].TgtIdx],
          LSeqStrings[LFlat[LSj].TgtIdx]) or
          SeqContains(LSeqStrings[LFlat[LSj].TgtIdx],
          LSeqStrings[LFlat[LSk].TgtIdx])) and
          FlatCloserBeats(LFlat[LSk], LFlat[LSj]) then
        begin
          LFlat[LSj].Suppressed := True;
          Break;
        end;
      end;
    end;

    { Stage 2b: suppress redundant substring/superstring openers targeting the
      same closer (e.g. 'P:', 'P:<a>', '<a', '<a>x' dominated by '<a>'). }
    for LSj := 0 to LFlatCount - 1 do
    begin
      if LFlat[LSj].Suppressed then
      begin
        Continue;
      end;
      for LSk := 0 to LFlatCount - 1 do
      begin
        if (LSj = LSk) or (LFlat[LSj].TgtIdx <> LFlat[LSk].TgtIdx) then
        begin
          Continue;
        end;
        if (SeqContains(LSeqStrings[LFlat[LSk].SrcIdx],
          LSeqStrings[LFlat[LSj].SrcIdx]) or
          SeqContains(LSeqStrings[LFlat[LSj].SrcIdx],
          LSeqStrings[LFlat[LSk].SrcIdx])) and
          FlatOpenerBeats(LFlat[LSk], LFlat[LSj]) then
        begin
          LFlat[LSj].Suppressed := True;
          Break;
        end;
      end;
    end;

    { Stage 3: attach surviving obligations (<= 8/cloud, ascending TargetId). }
    for LCi := 0 to LCloudCount - 1 do
    begin
      LFinalList := nil;
      LFinalCount := 0;
      for LSj := 0 to LFlatCount - 1 do
      begin
        if (not LFlat[LSj].Suppressed) and (LFlat[LSj].SrcIdx = LCi) then
        begin
          AppendFinalOblig(Cardinal(LFlat[LSj].TgtIdx + 1), LFlat[LSj].Flags,
            LFlat[LSj].MaxDepth, LFlat[LSj].MaxDelay, LFlat[LSj].Fulfill,
            LFlat[LSj].Unfulfilled);
        end;
      end;
      if LFinalCount = 0 then
      begin
        Continue;
      end;
      if LFinalCount > CMaxObligsPerCloud then
      begin
        { Rank by descending FulfillSupport, ascending conflict, ascending Id. }
        for LSj := 0 to LFinalCount - 2 do
        begin
          for LSk := LSj + 1 to LFinalCount - 1 do
          begin
            if (LFinalList[LSk].FulfillSupport > LFinalList[LSj].FulfillSupport) or
              ((LFinalList[LSk].FulfillSupport = LFinalList[LSj].FulfillSupport) and
              ((LFinalList[LSk].UnfulfilledConflict < LFinalList[LSj].UnfulfilledConflict) or
              ((LFinalList[LSk].UnfulfilledConflict = LFinalList[LSj].UnfulfilledConflict) and
              (LFinalList[LSk].TargetCloudId < LFinalList[LSj].TargetCloudId)))) then
            begin
              LObligSwap := LFinalList[LSj];
              LFinalList[LSj] := LFinalList[LSk];
              LFinalList[LSk] := LObligSwap;
            end;
          end;
        end;
        LFinalCount := CMaxObligsPerCloud;
      end;
      { Sort retained obligations strictly ascending by TargetCloudId. }
      for LSj := 0 to LFinalCount - 2 do
      begin
        for LSk := LSj + 1 to LFinalCount - 1 do
        begin
          if LFinalList[LSk].TargetCloudId < LFinalList[LSj].TargetCloudId then
          begin
            LObligSwap := LFinalList[LSj];
            LFinalList[LSj] := LFinalList[LSk];
            LFinalList[LSk] := LObligSwap;
          end;
        end;
      end;
      SetLength(Result[LCi].Obligations, LFinalCount);
      for LSj := 0 to LFinalCount - 1 do
      begin
        Result[LCi].Obligations[LSj] := LFinalList[LSj];
      end;
    end;
  end;

  procedure AttachAggregatedLinks;
  var
    LAggIdx: Integer;
    LOutCode: Word;
    LJointStop: Int64;
    LJointCont: Int64;
    LLocalOnlyStop: Int64;
    LLocalOnlyCont: Int64;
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
      LOutCode := LLinksAgg.Items[LAggIdx].NextOutcome;
      LLink := Default(TCloudLink);
      if LOutCode = CNextOutcomeVacuum then
      begin
        if (LLinksAgg.Items[LAggIdx].CondCloud < 0) or
          (not LIsAmbiguous[LCloudIdx]) or
          (Length(LNextBytes[LCloudIdx]) <= CNextOutcomeVacuum) then
        begin
          Continue;
        end;
        LBaseCount := LNextBytes[LCloudIdx][CNextOutcomeVacuum];
        if LLinksAgg.Items[LAggIdx].Support * LNextTotals[LCloudIdx] <=
          LBaseCount * (LTrials + 1) then
        begin
          Continue;
        end;
        LLink.ConditionCloud := Cardinal(LLinksAgg.Items[LAggIdx].CondCloud + 1);
        LLink.TargetCloud := 0;
        LLink.TargetIsland := 0;
        LLink.TargetSpan := '';
        LLink.TargetKind := tkVacuum;
        LLink.Scope := LLinksAgg.Items[LAggIdx].Scope;
        LLink.Support := LLinksAgg.Items[LAggIdx].Support;
        LLink.Conflict := LConflict;
        LLink.Trials := LTrials;
        LLink.MinDistance := LLinksAgg.Items[LAggIdx].MinDistance;
        LLink.MaxDistance := LLinksAgg.Items[LAggIdx].MaxDistance;
        LLink.Weight := ComputeLinkWeight(LLink.Support, LLink.Trials,
          LBaseCount, LNextTotals[LCloudIdx],
          LSupport[LLinksAgg.Items[LAggIdx].CondCloud],
          Length(LSeqStrings[LLinksAgg.Items[LAggIdx].CondCloud]),
          LTotalBytes);
        LLink.Hard := (LConflict = 0) and (LLink.Support >= LOptions.MinSupport);
        LJointStop := Min(LLink.Support, Result[LCloudIdx].CloudStop);
        LJointCont := Min(Max(Int64(0), LTrials - LJointStop),
          Result[LCloudIdx].CloudCont);
        LLocalOnlyStop := Max(Int64(0), Result[LCloudIdx].CloudStop - LJointStop);
        LLocalOnlyCont := Max(Int64(0), Result[LCloudIdx].CloudCont - LJointCont);
        LLink.SinkFlux := LJointStop;
        LLink.LeakFlux := 0;
        LLink.Pid := PackPidContingency(LJointStop, LJointCont,
          LLocalOnlyStop, LLocalOnlyCont);
        if (LConflict = 0) and (LLink.Support >= LOptions.MinSupport) then
        begin
          LHasSingleZeroConflict[LCloudIdx] := True;
        end;
        SetLength(Result[LCloudIdx].Links, Length(Result[LCloudIdx].Links) + 1);
        Result[LCloudIdx].Links[High(Result[LCloudIdx].Links)] := LLink;
        Continue;
      end;

      LTgtSpan := RawByteString(AnsiChar(Byte(LOutCode)));
      if (not LMap.Find(LTgtSpan, LTgtIsland, LPos3D)) or (LTgtIsland = 0) then
      begin
        LTgtIsland := 0;
        LTgtSpan := '';
      end;
      LLink.TargetKind := tkNode;
      if LLinksAgg.Items[LAggIdx].CondCloud >= 0 then
      begin
        if (not LIsAmbiguous[LCloudIdx]) or
          (Length(LNextBytes[LCloudIdx]) = 0) then
        begin
          Continue;
        end;
        LBaseCount := LNextBytes[LCloudIdx][LOutCode];
        { Shrunk Bayesian lift gate: Support / (Trials + 1) > Base / Total
          eliminates noisy 2-vs-1 fragments and lucky distractors while keeping
          clean 2/2, counterexample 2/4, and multi-target split cues. }
        if LLinksAgg.Items[LAggIdx].Support * LNextTotals[LCloudIdx] <=
          LBaseCount * (LTrials + 1) then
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
          LBaseCount, LNextTotals[LCloudIdx],
          LSupport[LLinksAgg.Items[LAggIdx].CondCloud],
          Length(LSeqStrings[LLinksAgg.Items[LAggIdx].CondCloud]),
          LTotalBytes);
        LLink.Hard := (LConflict = 0) and (LLink.Support >= LOptions.MinSupport) and
          (LLink.TargetCloud = 0);
        LJointStop := Min(
          LLinksAgg.GetSupport(LCloudIdx, LLinksAgg.Items[LAggIdx].CondCloud,
            CNextOutcomeVacuum, LLinksAgg.Items[LAggIdx].Scope),
          Result[LCloudIdx].CloudStop);
        LJointCont := Min(Max(Int64(0), LTrials - LJointStop),
          Result[LCloudIdx].CloudCont);
        LLocalOnlyStop := Max(Int64(0), Result[LCloudIdx].CloudStop - LJointStop);
        LLocalOnlyCont := Max(Int64(0), Result[LCloudIdx].CloudCont - LJointCont);
        LLink.SinkFlux := LJointStop;
        LLink.LeakFlux := 0;
        LLink.Pid := PackPidContingency(LJointStop, LJointCont,
          LLocalOnlyStop, LLocalOnlyCont);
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
        LLink.SinkFlux := 0;
        LLink.LeakFlux := 0;
        LLink.Pid := PackPidContingency(Result[LCloudIdx].CloudStop,
          Result[LCloudIdx].CloudCont, 0, 0);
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
  const
    CMaxXorSlots = 32;
    CPairMatrix = CMaxXorSlots * CMaxXorSlots;
  var
    LSliceIdx: Integer;
    LChunkBuf: TBytes;
    LOffset: Int64;
    LLeftG: Integer;
    LChunk: Integer;
    LRightG: Integer;
    LPos: Integer;
    LScan: Integer;
    LNode: Integer;
    LId: Integer;
    LSuper: Integer;
    LIsResolvedSuffix: Boolean;
    LOccs: array of TXorOccurrence;
    LOccCount: Integer;
    LPerTriggerOcc: array of Integer;
    LTriggerActive: array of Boolean;
    LWinStart: Integer;
    LCuePos: Integer;
    LCueSpan: RawByteString;
    LCueIsland: Cardinal;
    LCuePos3D: TIslandPosition;
    LByteOwned: array[0..255] of Boolean;
    LUnresolved: Integer;
    LCandOrder: array[0..255] of Byte;
    LCandOrderLen: Integer;
    LCandCount: array[0..255] of Integer;
    LCandTarget: array[0..255] of SmallInt;
    LCandConflict: array[0..255] of Boolean;
    LSeenByte: array[0..255] of Boolean;
    LSlotOfByte: array[0..255] of SmallInt;
    LByteOfSlot: array[0..CMaxXorSlots - 1] of Byte;
    LSlotCount: Integer;
    LPairTarget: array[0..CPairMatrix - 1] of SmallInt;
    LPairSupport: array[0..CPairMatrix - 1] of Integer;
    LPairMinDist: array[0..CPairMatrix - 1] of Integer;
    LPairMaxDist: array[0..CPairMatrix - 1] of Integer;
    LOccIdx: Integer;
    LA: Integer;
    LB: Integer;
    LB1: Byte;
    LB2: Byte;
    LS1: Integer;
    LS2: Integer;
    LPIdx: Integer;
    LOtherSlot: Integer;
    LHasCompetitor: Boolean;
    LNewCloud: TMuseCloud;
    LNewLink: TCloudLink;
    LI1: Cardinal;
    LI2: Cardinal;
    LTgtI: Cardinal;
    LPos1: TIslandPosition;
    LPos2: TIslandPosition;
    LPosT: TIslandPosition;
    LDist: Integer;
    LSpan1: RawByteString;
    LSpan2: RawByteString;
    LTgtByteSpan: RawByteString;
    LOccByteIdx: Integer;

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
    { Discover non-adjacent ordered 2-cue compositional context clouds in
      bounded streaming windows when an ambiguous sequence cloud has no
      single-cloud resolution (e.g. XOR), without any 131 KiB corpus cliff. }
    if Length(Result) = 0 then
    begin
      Exit;
    end;
    SetLength(LTriggerActive, Length(LIsAmbiguous));
    SetLength(LPerTriggerOcc, Length(LIsAmbiguous));
    LUnresolved := 0;
    for LId := 0 to High(LIsAmbiguous) do
    begin
      LTriggerActive[LId] := False;
      LPerTriggerOcc[LId] := 0;
      if LIsAmbiguous[LId] and (not LHasSingleZeroConflict[LId]) and
        (LNextTotals[LId] >= 4) and (LUnresolved < 64) then
      begin
        { Skip short suffixes of an already-resolved longer trigger (e.g. 'e '
          inside ' the crane ') so single-byte pair discovery focuses on
          genuinely unresolved triggers such as XOR. }
        LIsResolvedSuffix := False;
        if Length(LSeqStrings[LId]) > 0 then
        begin
          for LSuper := 0 to High(LIsAmbiguous) do
          begin
            if (LSuper <> LId) and LHasSingleZeroConflict[LSuper] and
              (Length(LSeqStrings[LSuper]) > Length(LSeqStrings[LId])) and
              CompareMem(@LSeqStrings[LSuper][Length(LSeqStrings[LSuper]) -
              Length(LSeqStrings[LId]) + 1], @LSeqStrings[LId][1],
              Length(LSeqStrings[LId])) then
            begin
              LIsResolvedSuffix := True;
              Break;
            end;
          end;
        end;
        if not LIsResolvedSuffix then
        begin
          LTriggerActive[LId] := True;
          Inc(LUnresolved);
        end;
      end;
    end;
    if LUnresolved = 0 then
    begin
      Exit;
    end;
    for LA := 0 to 255 do
    begin
      LCueSpan := RawByteString(AnsiChar(LA));
      LByteOwned[LA] := LMap.Find(LCueSpan, LCueIsland, LCuePos3D) and
        (LCueIsland > 0);
    end;
    LOccs := nil;
    LOccCount := 0;
    LChunkBuf := nil;
    for LSliceIdx := 0 to High(LSlices) do
    begin
      if (LSlices[LSliceIdx].Length <= 0) or
        (LOccCount >= CMaxXorOccurrences) then
      begin
        Continue;
      end;
      LOffset := 0;
      while (LOffset < LSlices[LSliceIdx].Length) and
        (LOccCount < CMaxXorOccurrences) do
      begin
        LLeftG := Integer(Min(LOffset, Int64(LOptions.MaxGapBytes)));
        LChunk := Integer(Min(Int64(CCloudBlockSize),
          LSlices[LSliceIdx].Length - LOffset));
        LRightG := Integer(Min(Int64(LSeqMatcher.MaxLen),
          LSlices[LSliceIdx].Length - (LOffset + LChunk)));
        if Length(LChunkBuf) < LLeftG + LChunk + LRightG then
        begin
          SetLength(LChunkBuf, LLeftG + LChunk + LRightG);
        end;
        ReadSourceWindow(LSliceIdx, LOffset - LLeftG,
          LLeftG + LChunk + LRightG, LChunkBuf, 0);
        for LPos := LLeftG to LLeftG + LChunk - 1 do
        begin
          if LOccCount >= CMaxXorOccurrences then
          begin
            Break;
          end;
          LNode := 0;
          LScan := LPos;
          while (LScan < LLeftG + LChunk + LRightG) and
            (LScan - LPos < LSeqMatcher.MaxLen) do
          begin
            LNode := LSeqMatcher.Step(LNode, LChunkBuf[LScan]);
            if LNode < 0 then
            begin
              Break;
            end;
            LId := LSeqMatcher.Trie[LNode].Cloud;
            if (LId >= 0) and LTriggerActive[LId] and
              (LPerTriggerOcc[LId] < 128) and
              (LScan + 1 < LLeftG + LChunk + LRightG) and
              (LOccCount < CMaxXorOccurrences) then
            begin
              SetLength(LOccs, LOccCount + 1);
              LOccs[LOccCount].SrcCloud := LId;
              LOccs[LOccCount].NextByte := LChunkBuf[LScan + 1];
              LOccs[LOccCount].SrcStart := LPos;
              LOccs[LOccCount].Cues := nil;
              LOccs[LOccCount].CueEnds := nil;
              LWinStart := Max(0, LPos - LOptions.MaxGapBytes);
              for LCuePos := LWinStart to LPos - 1 do
              begin
                if LByteOwned[LChunkBuf[LCuePos]] then
                begin
                  LOccByteIdx := Length(LOccs[LOccCount].Cues);
                  SetLength(LOccs[LOccCount].Cues, LOccByteIdx + 1);
                  SetLength(LOccs[LOccCount].CueEnds, LOccByteIdx + 1);
                  LOccs[LOccCount].Cues[LOccByteIdx] := LChunkBuf[LCuePos];
                  LOccs[LOccCount].CueEnds[LOccByteIdx] := LCuePos;
                end;
              end;
              Inc(LOccCount);
              Inc(LPerTriggerOcc[LId]);
            end;
            Inc(LScan);
          end;
        end;
        Inc(LOffset, LChunk);
      end;
    end;
    for LId := 0 to High(LIsAmbiguous) do
    begin
      if not LTriggerActive[LId] then
      begin
        Continue;
      end;
      FillChar(LCandCount, SizeOf(LCandCount), 0);
      FillChar(LCandConflict, SizeOf(LCandConflict), 0);
      for LA := 0 to 255 do
      begin
        LCandTarget[LA] := -1;
        LSlotOfByte[LA] := -1;
      end;
      LCandOrderLen := 0;
      for LOccIdx := 0 to LOccCount - 1 do
      begin
        if LOccs[LOccIdx].SrcCloud <> LId then
        begin
          Continue;
        end;
        FillChar(LSeenByte, SizeOf(LSeenByte), 0);
        for LA := 0 to High(LOccs[LOccIdx].Cues) do
        begin
          LB1 := LOccs[LOccIdx].Cues[LA];
          if LSeenByte[LB1] then
          begin
            Continue;
          end;
          LSeenByte[LB1] := True;
          if LCandCount[LB1] = 0 then
          begin
            LCandOrder[LCandOrderLen] := LB1;
            Inc(LCandOrderLen);
          end;
          Inc(LCandCount[LB1]);
          if LCandTarget[LB1] < 0 then
          begin
            LCandTarget[LB1] := SmallInt(LOccs[LOccIdx].NextByte);
          end
          else if LCandTarget[LB1] <> SmallInt(LOccs[LOccIdx].NextByte) then
          begin
            LCandConflict[LB1] := True;
          end;
        end;
      end;
      { Map recurring non-ubiquitous conflict bytes in relabeling-invariant
        first-seen order to O(1) dense slots 0..CMaxXorSlots-1. }
      LSlotCount := 0;
      for LA := 0 to LCandOrderLen - 1 do
      begin
        LB1 := LCandOrder[LA];
        if (LCandCount[LB1] >= LOptions.MinSupport) and
          (LCandCount[LB1] < LNextTotals[LId]) and LCandConflict[LB1] then
        begin
          if LSlotCount < CMaxXorSlots then
          begin
            LSlotOfByte[LB1] := SmallInt(LSlotCount);
            LByteOfSlot[LSlotCount] := LB1;
            Inc(LSlotCount);
          end;
        end;
      end;
      if LSlotCount < 2 then
      begin
        Continue;
      end;
      for LPIdx := 0 to CPairMatrix - 1 do
      begin
        LPairTarget[LPIdx] := -1;
        LPairSupport[LPIdx] := 0;
        LPairMinDist[LPIdx] := MaxInt;
        LPairMaxDist[LPIdx] := 0;
      end;
      for LOccIdx := 0 to LOccCount - 1 do
      begin
        if LOccs[LOccIdx].SrcCloud <> LId then
        begin
          Continue;
        end;
        for LA := 0 to High(LOccs[LOccIdx].Cues) do
        begin
          LB1 := LOccs[LOccIdx].Cues[LA];
          LS1 := LSlotOfByte[LB1];
          if LS1 < 0 then
          begin
            Continue;
          end;
          for LB := LA + 1 to High(LOccs[LOccIdx].Cues) do
          begin
            if LOccs[LOccIdx].CueEnds[LB] <= LOccs[LOccIdx].CueEnds[LA] then
            begin
              Continue;
            end;
            LB2 := LOccs[LOccIdx].Cues[LB];
            if LB1 = LB2 then
            begin
              Continue;
            end;
            LS2 := LSlotOfByte[LB2];
            if LS2 < 0 then
            begin
              Continue;
            end;
            LPIdx := LS1 * CMaxXorSlots + LS2;
            if LPairTarget[LPIdx] = -2 then
            begin
              Continue;
            end;
            LDist := LOccs[LOccIdx].SrcStart - LOccs[LOccIdx].CueEnds[LB] - 1;
            if LDist < 0 then
            begin
              LDist := 0;
            end;
            if LPairTarget[LPIdx] = -1 then
            begin
              LPairTarget[LPIdx] := SmallInt(LOccs[LOccIdx].NextByte);
              LPairSupport[LPIdx] := 1;
              LPairMinDist[LPIdx] := LDist;
              LPairMaxDist[LPIdx] := LDist;
            end
            else if LPairTarget[LPIdx] = SmallInt(LOccs[LOccIdx].NextByte) then
            begin
              Inc(LPairSupport[LPIdx]);
              if LDist < LPairMinDist[LPIdx] then
              begin
                LPairMinDist[LPIdx] := LDist;
              end;
              if LDist > LPairMaxDist[LPIdx] then
              begin
                LPairMaxDist[LPIdx] := LDist;
              end;
            end
            else
            begin
              LPairTarget[LPIdx] := -2;
            end;
          end;
        end;
      end;
      { Admit conflict-free joint pairs that have a competing interaction pair. }
      for LS1 := 0 to LSlotCount - 1 do
      begin
        if (Length(Result) >= LOptions.MaxClouds) or
          (Length(Result[LId].Links) >= LOptions.MaxLinksPerCloud) then
        begin
          Break;
        end;
        for LS2 := 0 to LSlotCount - 1 do
        begin
          if (Length(Result) >= LOptions.MaxClouds) or
            (Length(Result[LId].Links) >= LOptions.MaxLinksPerCloud) then
          begin
            Break;
          end;
          if LS1 = LS2 then
          begin
            Continue;
          end;
          LPIdx := LS1 * CMaxXorSlots + LS2;
          if (LPairTarget[LPIdx] < 0) or (LPairSupport[LPIdx] < 1) then
          begin
            Continue;
          end;
          if LNextBytes[LId][Byte(LPairTarget[LPIdx])] < LOptions.MinSupport then
          begin
            Continue;
          end;
          LHasCompetitor := False;
          for LOtherSlot := 0 to LSlotCount - 1 do
          begin
            if (LOtherSlot <> LS2) and
              (LPairTarget[LS1 * CMaxXorSlots + LOtherSlot] >= 0) and
              (LPairTarget[LS1 * CMaxXorSlots + LOtherSlot] <>
              LPairTarget[LPIdx]) then
            begin
              LHasCompetitor := True;
              Break;
            end;
            if (LOtherSlot <> LS1) and
              (LPairTarget[LOtherSlot * CMaxXorSlots + LS2] >= 0) and
              (LPairTarget[LOtherSlot * CMaxXorSlots + LS2] <>
              LPairTarget[LPIdx]) then
            begin
              LHasCompetitor := True;
              Break;
            end;
          end;
          if not LHasCompetitor then
          begin
            Continue;
          end;
          LSpan1 := RawByteString(AnsiChar(LByteOfSlot[LS1]));
          LSpan2 := RawByteString(AnsiChar(LByteOfSlot[LS2]));
          LTgtByteSpan := RawByteString(AnsiChar(Byte(LPairTarget[LPIdx])));
          if not LMap.Find(LSpan1, LI1, LPos1) then
          begin
            Continue;
          end;
          if not LMap.Find(LSpan2, LI2, LPos2) then
          begin
            Continue;
          end;
          if (not LMap.Find(LTgtByteSpan, LTgtI, LPosT)) or (LTgtI = 0) then
          begin
            Continue;
          end;
          LNewLink := Default(TCloudLink);
          LNewLink.ConditionCloud := FindExistingContextCloud(Result,
            LSpan1, LSpan2);
          if LNewLink.ConditionCloud = 0 then
          begin
            LNewCloud := Default(TMuseCloud);
            LNewCloud.Id := Cardinal(Length(Result) + 1);
            LNewCloud.Level := 1;
            LNewCloud.Kind := ckContext;
            LNewCloud.Sequence := '';
            LNewCloud.Support := LPairSupport[LPIdx];
            LNewCloud.DescriptionGain := LPairSupport[LPIdx];
            SetLength(LNewCloud.Members, 2);
            LNewCloud.Members[0].Span := LSpan1;
            LNewCloud.Members[0].IslandId := LI1;
            LNewCloud.Members[0].Ordinal := 0;
            LNewCloud.Members[0].Support := LPairSupport[LPIdx];
            LNewCloud.Members[0].Trials := LPairSupport[LPIdx];
            LNewCloud.Members[0].Weight := CWeightScale;
            LNewCloud.Members[1].Span := LSpan2;
            LNewCloud.Members[1].IslandId := LI2;
            LNewCloud.Members[1].Ordinal := 1;
            LNewCloud.Members[1].Support := LPairSupport[LPIdx];
            LNewCloud.Members[1].Trials := LPairSupport[LPIdx];
            LNewCloud.Members[1].Weight := CWeightScale;
            SetLength(Result, Length(Result) + 1);
            Result[High(Result)] := LNewCloud;
            LNewLink.ConditionCloud := LNewCloud.Id;
          end;
          LNewLink.TargetCloud := 0;
          LNewLink.TargetIsland := LTgtI;
          LNewLink.TargetSpan := LTgtByteSpan;
          LNewLink.Scope := clsPrompt;
          LNewLink.Support := LPairSupport[LPIdx];
          LNewLink.Conflict := 0;
          LNewLink.Trials := LPairSupport[LPIdx];
          LNewLink.MinDistance := LPairMinDist[LPIdx];
          LNewLink.MaxDistance := LPairMaxDist[LPIdx];
          LNewLink.Weight := 780000 +
            Integer(Min(Int64(120000), Int64(LPairSupport[LPIdx]) * 20000));
          LNewLink.Hard := True;
          SetLength(Result[LId].Links, Length(Result[LId].Links) + 1);
          Result[LId].Links[High(Result[LId].Links)] := LNewLink;
        end;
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
    SetLength(LNegBuckets, LSeqMatcher.Count);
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
      LCloudStop := 0;
      if Length(LNextBytes[I]) > 0 then
      begin
        for J := 0 to 256 do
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
        LCloudStop := LNextBytes[I][CNextOutcomeVacuum];
      end;
      LCloudCont := Max(Int64(0), LNextTotals[I] - LCloudStop);
      Result[I].CloudStop := LCloudStop;
      Result[I].CloudCont := LCloudCont;
      Result[I].AcceptSupport := LCloudStop;
      Result[I].EmptyAcceptSupport := LEmptyEof[I];
      Result[I].Flux.SinkFlux := LCloudStop;
      Result[I].Flux.OutFlux := LCloudCont;
      Result[I].Flux.LeakFlux := Max(Int64(0), LSupport[I] - LNextTotals[I]);
      Result[I].Flux.HeuristicLeakFlux := 0;
      Result[I].Flux.InFlux := Result[I].Flux.OutFlux +
        Result[I].Flux.SinkFlux + Result[I].Flux.LeakFlux;
      LIsAmbiguous[I] := (LDistinctNext >= 2) and
        (LNextTotals[I] - LMaxNextCount >= LOptions.MinSupport);
      if LIsAmbiguous[I] then
      begin
        LHasAmbiguous := True;
      end;
      LHasSingleZeroConflict[I] := False;
    end;
    if LHasAmbiguous and (LLinksAgg.Count < CMaxCandidatePool * 8) then
    begin
      RunRecountPass(False);
    end;
    { Attach verified prompt-scope contextual and transition links first. }
    AccumulateNegSpacesFromAgg;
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
      AccumulateNegSpacesFromAgg;
      AttachAggregatedLinks;
    end;
    FinalizeNegSpaces;
    DiscoverCloudObligations;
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
    for I := 0 to High(LSlices) do
    begin
      if (not LSlices[I].UseTape) and
        (ASources[LSlices[I].SourceIndex].Stream <> nil) then
      begin
        ASources[LSlices[I].SourceIndex].Stream.Position :=
          LSlices[I].StreamStart + LSlices[I].Length;
      end;
    end;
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
  Result.RevTotalStop := AIslandResult.RevTotalStop;
  Result.RevTotalCont := AIslandResult.RevTotalCont;
  if not ACloudOptions.Enabled then
  begin
    FinalizeModelRevisionTotals(Result);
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
  FinalizeModelRevisionTotals(Result);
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
type
  TCloudCand = record
    CloudId: Cardinal;
    Score: Int64;
    Width: Integer;
    Cause: TCloudCause;
  end;
  TCloudCands = array of TCloudCand;
var
  LCombined: RawByteString;
  LPromptLen: Integer;
  LMaxSpan: Integer;
  LProbed: array of RawByteString;
  LCandidateList: TCloudCands;
  LAllCandIds: TCloudIds;
  I: Integer;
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
  LInteriorLimit: Integer;
  LAnchorLimit: Integer;
  LSuffixCands: TCloudCands;
  LInteriorCands: TCloudCands;
  LHistoryCands: TCloudCands;
  LBucketStage: Integer;
  LSuffixQuota: Integer;
  LInteriorQuota: Integer;
  LHistoryQuota: Integer;
  LMinInteriorPos: Integer;
  LHitCount: Integer;
  LExpW: Integer;
  LMaxExpW: Integer;
  LHitPositions: array of Integer;
  LHitIdx: Integer;
  LCompCount: Integer;
  LCompTotalSup: Int64;
  LCompOwnSup: Int64;
  LCompOtherSup: Int64;
  LHypIdx: Integer;
  LOtherHyp: Integer;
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

  procedure RecordUniqueCandidateId(const AId: Cardinal);
  var
    K: Integer;
  begin
    if AId = 0 then
    begin
      Exit;
    end;
    for K := 0 to High(LAllCandIds) do
    begin
      if LAllCandIds[K] = AId then
      begin
        Exit;
      end;
    end;
    SetLength(LAllCandIds, Length(LAllCandIds) + 1);
    LAllCandIds[High(LAllCandIds)] := AId;
  end;

  procedure UpsertCand(var AList: TCloudCands; const AId: Cardinal;
    const AScore: Int64; const AWidth: Integer; const ACause: TCloudCause);
  var
    K: Integer;
  begin
    if AId = 0 then
    begin
      Exit;
    end;
    for K := 0 to High(AList) do
    begin
      if AList[K].CloudId = AId then
      begin
        if (AScore > AList[K].Score) or
          ((AScore = AList[K].Score) and (AWidth > AList[K].Width)) then
        begin
          AList[K].Score := AScore;
          AList[K].Width := AWidth;
          AList[K].Cause := ACause;
        end;
        Exit;
      end;
    end;
    K := Length(AList);
    SetLength(AList, K + 1);
    AList[K].CloudId := AId;
    AList[K].Score := AScore;
    AList[K].Width := AWidth;
    AList[K].Cause := ACause;
  end;

  procedure SortCands(var AList: TCloudCands);
  var
    LA: Integer;
    LB: Integer;
    LSwap: TCloudCand;
  begin
    for LA := 0 to High(AList) - 1 do
    begin
      for LB := LA + 1 to High(AList) do
      begin
        if (AList[LB].Score > AList[LA].Score) or
          ((AList[LB].Score = AList[LA].Score) and
          ((AList[LB].Width > AList[LA].Width) or
          ((AList[LB].Width = AList[LA].Width) and
          (AList[LB].CloudId < AList[LA].CloudId)))) then
        begin
          LSwap := AList[LA];
          AList[LA] := AList[LB];
          AList[LB] := LSwap;
        end;
      end;
    end;
  end;

  procedure AppendUniqueCand(var ADest: TCloudCands; const ACand: TCloudCand);
  var
    K: Integer;
  begin
    if ACand.CloudId = 0 then
    begin
      Exit;
    end;
    for K := 0 to High(ADest) do
    begin
      if ADest[K].CloudId = ACand.CloudId then
      begin
        Exit;
      end;
    end;
    K := Length(ADest);
    SetLength(ADest, K + 1);
    ADest[K] := ACand;
  end;

  procedure RecordAdmitted(const ACloud: TMuseCloud; const AWidth: Integer;
    const ACause: TCloudCause);
  var
    K: Integer;
  begin
    K := Length(LActivation.Clouds);
    SetLength(LActivation.Clouds, K + 1);
    LActivation.Clouds[K] := ACloud;
    SetLength(LActivation.AdmittedIds, K + 1);
    LActivation.AdmittedIds[K] := ACloud.Id;
    SetLength(LActivation.AdmittedWidths, K + 1);
    LActivation.AdmittedWidths[K] := AWidth;
    SetLength(LActivation.AdmittedCauses, K + 1);
    LActivation.AdmittedCauses[K] := ACause;
  end;

  function ProbeSpan(const ASpan: RawByteString; const ACause: TCloudCause;
    out AFoundCount: Integer): Boolean;
  var
    LFoundIds: TCloudIds;
    LSpecScore: Int64;
    K: Integer;
  begin
    AFoundCount := 0;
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
      AFoundCount := Length(LFoundIds);
      { Inverse fan-out specificity score: rare long spans rank far above
        high-fanout generic 1-2B anchors without opening extra clouds. }
      LSpecScore := (Int64(Length(ASpan)) * 10000) div Max(1, AFoundCount);
      if LBucketStage = 0 then
      begin
        Inc(LSpecScore, 20000);
      end;
      for K := 0 to High(LFoundIds) do
      begin
        RecordUniqueCandidateId(LFoundIds[K]);
        case LBucketStage of
          0:
            UpsertCand(LSuffixCands, LFoundIds[K], LSpecScore,
              Length(ASpan), ACause);
          1:
            UpsertCand(LInteriorCands, LFoundIds[K], LSpecScore,
              Length(ASpan), ACause);
        else
          UpsertCand(LHistoryCands, LFoundIds[K], LSpecScore,
            Length(ASpan), ACause);
        end;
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
    LAllCandIds := nil;
    LCandidateList := nil;
    LSuffixCands := nil;
    LInteriorCands := nil;
    LHistoryCands := nil;
    { Priority 1: suffixes of LCombined (triggers and incomplete prefixes),
      longest-first. }
    LBucketStage := 0;
    if Length(LCombined) > 0 then
    begin
      if Length(LCombined) <= LPromptLen then
      begin
        LCause := ccPrompt;
      end
      else
      begin
        LCause := ccOutput;
      end;
      for LWidth := Min(LMaxSpan, Length(LCombined)) downto 1 do
      begin
        LSpan := Copy(LCombined, Length(LCombined) - LWidth + 1, LWidth);
        if not ProbeSpan(LSpan, LCause, LHitCount) then
        begin
          Break;
        end;
      end;
    end;
    LInteriorLimit := ALimits.Probes;
    if (Length(AHistory) > 0) and (ALimits.Probes > 0) then
    begin
      LInteriorLimit := Max(1, ALimits.Probes - Min(64, ALimits.Probes div 3));
    end;
    { Priority 2: specificity-first anchor-guided interior probing. When a
      2-byte anchor hits, immediately expand longer widths (Min(MaxSpan, rem)
      downto 3) at that position to resolve exact low-fanout topic spans
      without burning probes on unanchored misses. }
    LBucketStage := 1;
    if (not LActivation.Unavailable) and (not LActivation.Limited) and
      (Length(LCombined) > 1) then
    begin
      LMinInteriorPos := Max(1, Length(LCombined) - 128);
      if LInteriorLimit > 0 then
      begin
        LAnchorLimit := Max(LActivation.Probes + 8,
          LInteriorLimit - Min(32, LInteriorLimit div 4));
      end
      else
      begin
        LAnchorLimit := 0;
      end;
      { Phase 2a: complete the 2-byte interior anchor scan FIRST so distant
        topic anchors (e.g. 'ma', 'si', ' a', ' b') are never starved by early
        long-span expansions near the suffix. }
      LHitPositions := nil;
      if LMaxSpan >= 2 then
      begin
        for LPos := Length(LCombined) - 2 downto LMinInteriorPos do
        begin
          if (LAnchorLimit > 0) and (LActivation.Probes >= LAnchorLimit) then
          begin
            Break;
          end;
          if LPos + 1 <= LPromptLen then
          begin
            LCause := ccPrompt;
          end
          else
          begin
            LCause := ccOutput;
          end;
          LSpan := Copy(LCombined, LPos, 2);
          if not ProbeSpan(LSpan, LCause, LHitCount) then
          begin
            Break;
          end;
          if LHitCount > 0 then
          begin
            SetLength(LHitPositions, Length(LHitPositions) + 1);
            LHitPositions[High(LHitPositions)] := LPos;
          end;
        end;
      end;
      { Phase 2b: 1-byte interior spans (keeps rare binary XOR cues eligible). }
      if (not LActivation.Unavailable) and (not LActivation.Limited) then
      begin
        for LPos := Length(LCombined) - 1 downto LMinInteriorPos do
        begin
          if (LInteriorLimit > 0) and (LActivation.Probes >= LInteriorLimit) then
          begin
            Break;
          end;
          if LPos <= LPromptLen then
          begin
            LCause := ccPrompt;
          end
          else
          begin
            LCause := ccOutput;
          end;
          LSpan := Copy(LCombined, LPos, 1);
          if not ProbeSpan(LSpan, LCause, LHitCount) then
          begin
            Break;
          end;
        end;
      end;
      { Phase 2c: expand longer widths at anchored 2-byte hit positions to
        resolve exact low-fanout multi-byte phrases before general fallback. }
      if (not LActivation.Unavailable) and (not LActivation.Limited) and
        (Length(LHitPositions) > 0) then
      begin
        for LHitIdx := 0 to High(LHitPositions) do
        begin
          LPos := LHitPositions[LHitIdx];
          LMaxExpW := Min(LMaxSpan, Length(LCombined) - LPos);
          for LExpW := LMaxExpW downto 3 do
          begin
            if (LInteriorLimit > 0) and (LActivation.Probes >= LInteriorLimit) then
            begin
              Break;
            end;
            if LPos + LExpW - 1 <= LPromptLen then
            begin
              LCause := ccPrompt;
            end
            else
            begin
              LCause := ccOutput;
            end;
            LSpan := Copy(LCombined, LPos, LExpW);
            if not ProbeSpan(LSpan, LCause, LHitCount) then
            begin
              Break;
            end;
            if LHitCount = 1 then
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
      { Phase 2d: remaining longer interior spans while probe budget remains. }
      if (not LActivation.Unavailable) and (not LActivation.Limited) then
      begin
        for LWidth := Min(LMaxSpan, 12) downto 3 do
        begin
          if LWidth >= Length(LCombined) then
          begin
            Continue;
          end;
          for LPos := Length(LCombined) - LWidth downto LMinInteriorPos do
          begin
            if (LInteriorLimit > 0) and (LActivation.Probes >= LInteriorLimit) then
            begin
              Break;
            end;
            if LPos + LWidth - 1 <= LPromptLen then
            begin
              LCause := ccPrompt;
            end
            else
            begin
              LCause := ccOutput;
            end;
            LSpan := Copy(LCombined, LPos, LWidth);
            if not ProbeSpan(LSpan, LCause, LHitCount) then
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
    end;
    { Priority 3: earlier conversation history frames (most recent first),
      scanning 2-byte anchors and 1-byte cues before long-span expansion. }
    LBucketStage := 2;
    if (not LActivation.Unavailable) and (not LActivation.Limited) then
    begin
      for LFrame := High(AHistory) downto 0 do
      begin
        LHitPositions := nil;
        if LMaxSpan >= 2 then
        begin
          for LPos := Length(AHistory[LFrame]) - 1 downto
            Max(1, Length(AHistory[LFrame]) - 128) do
          begin
            LSpan := Copy(AHistory[LFrame], LPos, 2);
            if not ProbeSpan(LSpan, ccHistory, LHitCount) then
            begin
              Break;
            end;
            if LHitCount > 0 then
            begin
              SetLength(LHitPositions, Length(LHitPositions) + 1);
              LHitPositions[High(LHitPositions)] := LPos;
            end;
          end;
        end;
        if (not LActivation.Unavailable) and (not LActivation.Limited) then
        begin
          for LPos := Length(AHistory[LFrame]) downto
            Max(1, Length(AHistory[LFrame]) - 64) do
          begin
            LSpan := Copy(AHistory[LFrame], LPos, 1);
            if not ProbeSpan(LSpan, ccHistory, LHitCount) then
            begin
              Break;
            end;
          end;
        end;
        if (not LActivation.Unavailable) and (not LActivation.Limited) then
        begin
          for LHitIdx := 0 to High(LHitPositions) do
          begin
            LPos := LHitPositions[LHitIdx];
            LMaxExpW := Min(LMaxSpan, Length(AHistory[LFrame]) - LPos + 1);
            for LExpW := LMaxExpW downto 3 do
            begin
              LSpan := Copy(AHistory[LFrame], LPos, LExpW);
              if not ProbeSpan(LSpan, ccHistory, LHitCount) then
              begin
                Break;
              end;
              if LHitCount = 1 then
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
    { Sort each bucket by descending specificity score (inverse fan-out *
      width), then allocate cloud-read slots fairly across suffix, interior,
      and history buckets. }
    LActivation.CandidateCount := Length(LAllCandIds);
    SortCands(LSuffixCands);
    SortCands(LInteriorCands);
    SortCands(LHistoryCands);
    if ALimits.Clouds > 0 then
    begin
      if ALimits.PromptPriority then
      begin
        if Length(LHistoryCands) > 0 then
        begin
          LHistoryQuota := Min(Length(LHistoryCands), Max(2, ALimits.Clouds div 8));
        end
        else
        begin
          LHistoryQuota := 0;
        end;
        LSuffixQuota := Min(Length(LSuffixCands),
          Max(4, (ALimits.Clouds - LHistoryQuota) div 2));
        LInteriorQuota := Max(0, ALimits.Clouds - LSuffixQuota - LHistoryQuota);
      end
      else
      begin
        if Length(LHistoryCands) > 0 then
        begin
          LHistoryQuota := Min(Length(LHistoryCands), Max(4, ALimits.Clouds div 3));
        end
        else
        begin
          LHistoryQuota := 0;
        end;
        if Length(LInteriorCands) > 0 then
        begin
          LInteriorQuota := Min(Length(LInteriorCands),
            Max(4, (ALimits.Clouds - LHistoryQuota) div 2));
        end
        else
        begin
          LInteriorQuota := 0;
        end;
        LSuffixQuota := Max(1, ALimits.Clouds - LHistoryQuota - LInteriorQuota);
      end;
    end
    else
    begin
      LSuffixQuota := Length(LSuffixCands);
      LInteriorQuota := Length(LInteriorCands);
      LHistoryQuota := Length(LHistoryCands);
    end;
    for I := 0 to Min(Length(LSuffixCands), LSuffixQuota) - 1 do
    begin
      AppendUniqueCand(LCandidateList, LSuffixCands[I]);
    end;
    for I := 0 to Min(Length(LInteriorCands), LInteriorQuota) - 1 do
    begin
      AppendUniqueCand(LCandidateList, LInteriorCands[I]);
    end;
    for I := 0 to Min(Length(LHistoryCands), LHistoryQuota) - 1 do
    begin
      AppendUniqueCand(LCandidateList, LHistoryCands[I]);
    end;
    for I := LSuffixQuota to High(LSuffixCands) do
    begin
      AppendUniqueCand(LCandidateList, LSuffixCands[I]);
    end;
    for I := LInteriorQuota to High(LInteriorCands) do
    begin
      AppendUniqueCand(LCandidateList, LInteriorCands[I]);
    end;
    for I := LHistoryQuota to High(LHistoryCands) do
    begin
      AppendUniqueCand(LCandidateList, LHistoryCands[I]);
    end;
    { Read specificity-ranked candidate cloud objects within ALimits.Clouds
      without opening underlying islands. }
    for I := 0 to High(LCandidateList) do
    begin
      if HasCloudLoaded(LCandidateList[I].CloudId) then
      begin
        Continue;
      end;
      LStatus := ReadCloudCached(LCandidateList[I].CloudId, LCloud);
      if LStatus in [rsUnavailable, rsDamaged, rsIncompatible] then
      begin
        LActivation.Unavailable := True;
        LActivation.ReadStatus := LStatus;
        Exit;
      end;
      if LStatus = rsReady then
      begin
        RecordAdmitted(LCloud, LCandidateList[I].Width,
          LCandidateList[I].Cause);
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
    { Scale competing incomplete partial-sequence hypotheses that share the
      same matched prefix by their empirical support share so ambiguous
      unconditioned continuations do not outweigh verified contextual links. }
    for LHypIdx := 0 to High(LActivation.Hypotheses) do
    begin
      if LActivation.Hypotheses[LHypIdx].Complete or
        (LActivation.Hypotheses[LHypIdx].MatchedBytes <= 0) then
      begin
        Continue;
      end;
      LCompCount := 0;
      LCompTotalSup := 0;
      LCompOwnSup := 1;
      for LCloudIdx := 0 to High(LActivation.Clouds) do
      begin
        if LActivation.Clouds[LCloudIdx].Id =
          LActivation.Hypotheses[LHypIdx].CloudId then
        begin
          LCompOwnSup := Max(Int64(1), LActivation.Clouds[LCloudIdx].Support);
          Break;
        end;
      end;
      for LOtherHyp := 0 to High(LActivation.Hypotheses) do
      begin
        if (not LActivation.Hypotheses[LOtherHyp].Complete) and
          (LActivation.Hypotheses[LOtherHyp].EndOffset =
          LActivation.Hypotheses[LHypIdx].EndOffset) and
          (LActivation.Hypotheses[LOtherHyp].MatchedBytes =
          LActivation.Hypotheses[LHypIdx].MatchedBytes) and
          (LActivation.Hypotheses[LOtherHyp].Cause =
          LActivation.Hypotheses[LHypIdx].Cause) then
        begin
          Inc(LCompCount);
          LCompOtherSup := 1;
          for LCloudIdx := 0 to High(LActivation.Clouds) do
          begin
            if LActivation.Clouds[LCloudIdx].Id =
              LActivation.Hypotheses[LOtherHyp].CloudId then
            begin
              LCompOtherSup := Max(Int64(1),
                LActivation.Clouds[LCloudIdx].Support);
              Break;
            end;
          end;
          Inc(LCompTotalSup, LCompOtherSup);
        end;
      end;
      if (LCompCount > 1) and (LCompTotalSup > 0) then
      begin
        LActivation.Hypotheses[LHypIdx].Score :=
          LActivation.Hypotheses[LHypIdx].Score *
          (Double(LCompOwnSup) / Double(LCompTotalSup));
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
        RecordAdmitted(LCloud, Length(LCloud.Sequence), ccTransition);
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
