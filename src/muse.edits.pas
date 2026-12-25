(*
Copyright (c) 2026 mr-highball
SPDX-License-Identifier: LicenseRef-Muse-NC-1.0
Muse - noncommercial research and use with attribution.
Commercial use requires written permission. See LICENSE and NOTICE.md.
*)
unit muse.edits;

{$mode delphi}
{$H+}

interface

uses
  Classes,
  SysUtils,
  muse.learning,
  muse.model;

const
  GraphEditIndexVersion = 'muse.edits.v2';
  GraphEditFormatVersionV1 = 1;
  GraphEditFormatVersion = 2;
  DefaultMaxEditAnchors = 64;
  DefaultMaxEditTemplates = 256;
  DefaultMaxEditRules = 16384;
  DefaultMaxKnownPrompts = 32768;
  DefaultMaxEditRecordBytes = 256;
  DefaultMaxEditScratchBytes = Int64(16) * 1024 * 1024;
  DefaultMinEditSupport = 2;
  DefaultEditCachePages = 64;
  MaximumDistinctEditRecords = 65536;

type
  TGraphEditStatus = (
    gesReady,
    gesNoProposal,
    gesUnchanged,
    gesAmbiguous,
    gesIncompatible,
    gesMissingOwner,
    gesDamaged,
    gesLimit
  );

  TGraphEditOptions = record
    MaxAnchors: Integer;
    MaxTemplates: Integer;
    MaxRules: Integer;
    MaxKnownPrompts: Integer;
    MaxRecordBytes: Integer;
    MaxScratchBytes: Int64;
    MinSupport: Integer;
    MinDistinctCollections: Integer;
    RetainCompetingRules: Boolean;
    CachePages: Integer;
  end;

  TGraphEditLearnStats = record
    SourceRecords: Int64;
    DistinctRecords: Int64;
    DistinctCollections: Int64;
    AnchorCount: Integer;
    TemplateCount: Integer;
    RuleCount: Integer;
    KnownPromptCount: Integer;
    RecordLimitReached: Boolean;
    ScratchLimitReached: Boolean;
    PrunedAnchors: Int64;
    PrunedRules: Int64;
    PrunedPrompts: Int64;
    AnchorLiteralBytes: Int64;
    RuleSpanBytes: Int64;
    UniqueRuleSpanBytes: Int64;
    PromptHashBytes: Int64;
    PageHashBytes: Int64;
    IndexBytes: Int64;
  end;

  TGraphEditReadStats = record
    ColdBytesRead: Int64;
    WarmBytesRead: Int64;
    IndexPageReads: Integer;
    RuleReads: Integer;
    CacheHits: Integer;
    PagesVerified: Integer;
    ActiveIslands: Integer;
  end;

  TGraphEditValidationStats = record
    BytesRead: Int64;
    WallMs: QWord;
    VerifiedPages: Integer;
    Passed: Boolean;
  end;

  TGraphEditSlotSpec = record
    GapIndex: SmallInt;
    SubOffset: SmallInt;
    SubWidth: SmallInt;
    MinWidth: SmallInt;
    MaxWidth: SmallInt;
  end;
  TGraphEditSlotSpecs = array of TGraphEditSlotSpec;

  TGraphEditAnchor = record
    AnchorId: Cardinal;
    Literals: TMuseSpans;
    Slots: TGraphEditSlotSpecs;
    ObservedRoutes: array of Word;
    DistinctRecords: Int64;
  end;
  TGraphEditAnchors = array of TGraphEditAnchor;

  TGraphEditRule = record
    AnchorId: Cardinal;
    SrcSlot: SmallInt;
    DstSlot: SmallInt;
    ConditionSpan: RawByteString;
    BaseOutputSpan: RawByteString;
    TargetOutputSpan: RawByteString;
    LearnedExtent: Word;
    Support: Int64;
    Trials: Int64;
    Conflict: Int64;
    DistinctSources: Int64;
    DistinctCollections: Int64;
    SourceMask: QWord;
    CondOwnerIslandId: Cardinal;
    BaseOwnerIslandId: Cardinal;
    TargetOwnerIslandId: Cardinal;
  end;
  TGraphEditRules = array of TGraphEditRule;

  TGraphEditPromptHash = record
    AnchorId: Cardinal;
    BoundaryLit: Word;
    HashLo: QWord;
    HashHi: QWord;
  end;
  TGraphEditPromptHashes = array of TGraphEditPromptHash;

  TGraphEditMask = record
    AnchorId: Cardinal;
    SrcSlot: SmallInt;
    DstSlot: SmallInt;
    ConditionSpan: RawByteString;
    TargetSpan: RawByteString;
    CondOwnerIslandId: Cardinal;
    TargetOwnerIslandId: Cardinal;
  end;

  TGraphEditSiteProposal = record
    DstSlot: SmallInt;
    SrcSlot: SmallInt;
    OutputOffset: Integer;
    ConditionSpan: RawByteString;
    BaseSpan: RawByteString;
    TargetSpan: RawByteString;
    LearnedExtent: Word;
    Support: Int64;
    Conflict: Int64;
    DistinctSources: Int64;
    DistinctCollections: Int64;
    CondOwnerIslandId: Cardinal;
    BaseOwnerIslandId: Cardinal;
    TargetOwnerIslandId: Cardinal;
    UsedSetRule: Boolean;
  end;
  TGraphEditSiteProposals = array of TGraphEditSiteProposal;

  TGraphEditProposal = record
    Status: TGraphEditStatus;
    ModelId: String;
    Revision: String;
    AnchorId: Cardinal;
    Output: RawByteString;
    Sites: TGraphEditSiteProposals;
    TotalSupport: Int64;
    TotalConflict: Int64;
    ReadStats: TGraphEditReadStats;
  end;

  TGraphEditAlternative = record
    DstSlot: SmallInt;
    SrcSlot: SmallInt;
    ConditionSpan: RawByteString;
    BaseSpan: RawByteString;
    TargetSpan: RawByteString;
    LearnedExtent: Word;
    Support: Int64;
    Trials: Int64;
    Conflict: Int64;
    DistinctSources: Int64;
    DistinctCollections: Int64;
    CondOwnerIslandId: Cardinal;
    BaseOwnerIslandId: Cardinal;
    TargetOwnerIslandId: Cardinal;
    UsedSetRule: Boolean;
  end;
  TGraphEditAlternatives = array of TGraphEditAlternative;

  TGraphEditSiteDiscovery = record
    DstSlot: SmallInt;
    SrcSlot: SmallInt;
    LeftLiteral: RawByteString;
    RightLiteral: RawByteString;
    JoinedNext: Boolean;
    ConditionSpan: RawByteString;
    CondOwnerIslandId: Cardinal;
    Alternatives: TGraphEditAlternatives;
  end;
  TGraphEditSiteDiscoveries = array of TGraphEditSiteDiscovery;

  TGraphEditDiscovery = record
    Status: TGraphEditStatus;
    ModelId: String;
    Revision: String;
    AnchorId: Cardinal;
    PrefixLiteral: RawByteString;
    SuffixLiteral: RawByteString;
    Sites: TGraphEditSiteDiscoveries;
    ReadStats: TGraphEditReadStats;
  end;

  TGraphEditFieldCandidate = record
    AnchorId: Cardinal;
    SrcSlot: SmallInt;
    DstSlot: SmallInt;
    ConditionSpan: RawByteString;
    NextSpan: RawByteString;
    RemainingOutput: RawByteString;
    FullOutput: RawByteString;
    LearnedExtent: Word;
    Support: Int64;
    Conflict: Int64;
    DistinctSources: Int64;
    DistinctCollections: Int64;
    CondOwnerIslandId: Cardinal;
    TargetOwnerIslandId: Cardinal;
  end;
  TGraphEditFieldCandidates = array of TGraphEditFieldCandidate;

  TGraphEditIndex = record
    ModelId: String;
    Revision: String;
    ManifestDigest: String;
    Options: TGraphEditOptions;
    Stats: TGraphEditLearnStats;
    Anchors: TGraphEditAnchors;
    Rules: TGraphEditRules;
    KnownPromptHashes: TGraphEditPromptHashes;
  end;

  TGraphEditWriter = class
  public
    class function WriteIndex(const AIndexPath: String;
      const AIndex: TGraphEditIndex; out AError: String): Boolean;
  end;

  TGraphEditStore = class
  private
    type
      TPageCacheEntry = record
        PageKey: Int64;
        Data: TBytes;
        LastUse: QWord;
      end;
      TRuleBucketCacheEntry = record
        AnchorId: Cardinal;
        SrcSlot: SmallInt;
        ConditionSpan: RawByteString;
        Rules: TGraphEditRules;
        LastUse: QWord;
      end;
      TRuleDirEntry = record
        KeyHash: QWord;
        AnchorId: Cardinal;
        SrcSlot: SmallInt;
        Reserved: Word;
        DataOffset: Int64;
        DataBytes: Cardinal;
      end;
      TPageDigest128 = record
        Lo: QWord;
        Hi: QWord;
      end;
    var
      FPath: String;
      FStream: TFileStream;
      FOpenStatus: TGraphEditStatus;
      FLastError: String;
      FVersion: Cardinal;
      FModelId: String;
      FRevision: String;
      FManifestDigest: String;
      FExpectedManifestDigest: String;
      FMinSupport: Integer;
      FMinDistinctCollections: Integer;
      FStats: TGraphEditLearnStats;
      FAnchors: TGraphEditAnchors;
      FPromptDirOffset: Int64;
      FPromptDirCount: Cardinal;
      FRuleDirOffset: Int64;
      FRuleDirCount: Cardinal;
      FRuleDataOffset: Int64;
      FRuleDataBytes: Int64;
      FPageHashOffset: Int64;
      FPageHashCount: Cardinal;
      FPageHashes: array of TPageDigest128;
      FCacheCapacity: Integer;
      FUseTick: QWord;
      FPageCache: array of TPageCacheEntry;
      FBucketCache: array of TRuleBucketCacheEntry;
      FSeenPages: array of Int64;
      FSeenBuckets: array of QWord;
      FCumulative: TGraphEditReadStats;
      FLastValidationStats: TGraphEditValidationStats;
    function VerifyPageBytes(const APageOffset: Int64;
      const AData: TBytes): Boolean;
    function ReadPageCached(const APageOffset: Int64;
      var AStats: TGraphEditReadStats; out AOk: Boolean): TBytes;
    function ReadRangePaged(const AOffset: Int64; const ACount: Integer;
      var AStats: TGraphEditReadStats; out AOk: Boolean): TBytes;
    function HasSeenPage(const APageOffset: Int64): Boolean;
    procedure MarkSeenPage(const APageOffset: Int64);
    function HasSeenBucket(const AKeyHash: QWord): Boolean;
    procedure MarkSeenBucket(const AKeyHash: QWord);
    function PromptExistsOnDisk(const AHash: TGraphEditPromptHash;
      var AStats: TGraphEditReadStats; out AOk: Boolean): Boolean;
    function LoadRuleBucket(const AAnchorId: Cardinal; const ASrcSlot: SmallInt;
      const ACondition: RawByteString; var AStats: TGraphEditReadStats;
      out AOk: Boolean): TGraphEditRules;
    function ReadDirEntryAt(const AIndex: Cardinal;
      var AStats: TGraphEditReadStats; out AOk: Boolean): TRuleDirEntry;
    function ReadPromptEntryAt(const AIndex: Cardinal;
      var AStats: TGraphEditReadStats; out AOk: Boolean): TGraphEditPromptHash;
    procedure AccumulateStats(const ADelta: TGraphEditReadStats);
  public
    constructor Create(const AIndexPath: String;
      const ACachePages: Integer = DefaultEditCachePages); overload;
    constructor Create(const AIndexPath, AExpectedManifestDigest: String;
      const ACachePages: Integer = DefaultEditCachePages); overload;
    destructor Destroy; override;
    function FullValidation(out AError: String): Boolean;
    procedure ClearCache;
    function Propose(const AReader: TMuseReader; const APrompt: RawByteString;
      const AMask: TGraphEditMask;
      out AProposal: TGraphEditProposal): TGraphEditStatus;
    function DiscoverCandidates(const AReader: TMuseReader;
      const APrompt: RawByteString; const AMask: TGraphEditMask;
      out ADiscovery: TGraphEditDiscovery): TGraphEditStatus;
    function RetrieveCandidatesAfterPrefix(const AReader: TMuseReader;
      const APrompt, AForcedPrefix: RawByteString; const AMask: TGraphEditMask;
      out ACandidates: TGraphEditFieldCandidates;
      out AReadStats: TGraphEditReadStats): TGraphEditStatus;
    property OpenStatus: TGraphEditStatus read FOpenStatus;
    property LastError: String read FLastError;
    property FormatVersion: Cardinal read FVersion;
    property ModelId: String read FModelId;
    property Revision: String read FRevision;
    property ManifestDigest: String read FManifestDigest;
    property ExpectedManifestDigest: String read FExpectedManifestDigest;
    property MinDistinctCollections: Integer read FMinDistinctCollections;
    property Stats: TGraphEditLearnStats read FStats;
    property CumulativeReadStats: TGraphEditReadStats read FCumulative;
    property LastValidationStats: TGraphEditValidationStats
      read FLastValidationStats;
  end;

function DefaultGraphEditOptions: TGraphEditOptions;
function EffectiveGraphEditOptions(
  const AOptions: TGraphEditOptions): TGraphEditOptions;
function EmptyGraphEditMask: TGraphEditMask;

function LearnGraphEditIndex(const AModelId, ARevision, AManifestDigest: String;
  const ARecords: TMuseSpans; const AIslands: TMuseIslands;
  const AOptions: TGraphEditOptions; out AIndex: TGraphEditIndex): Boolean;
  overload;
function LearnGraphEditIndex(const AModelId, ARevision, AManifestDigest: String;
  const ARecords: TMuseSpans; const ACollectionIds: array of String;
  const AIslands: TMuseIslands; const AOptions: TGraphEditOptions;
  out AIndex: TGraphEditIndex): Boolean; overload;
function LearnGraphEditIndex(const AModelId, ARevision, AManifestDigest: String;
  const ASources: array of TLearningSource; const AIslands: TMuseIslands;
  const AOptions: TGraphEditOptions; out AIndex: TGraphEditIndex): Boolean;
  overload;
function LearnGraphEditIndex(const AModelId, ARevision, AManifestDigest: String;
  const ASources: array of TLearningSource;
  const ACollectionIds: array of String; const AIslands: TMuseIslands;
  const AOptions: TGraphEditOptions; out AIndex: TGraphEditIndex): Boolean;
  overload;

implementation

uses
  {$IFDEF WINDOWS}
  Windows,
  {$ELSE}
  BaseUnix,
  {$ENDIF}
  Math,
  argo.hash;

const
  CIndexMagic: array[0..7] of AnsiChar = 'MUSEEDX1';
  CPageSize = 4096;
  CDirEntrySize = 28;
  CPromptEntrySize = 22;
  CPageHashEntrySize = 16;
  CMaxLiteralsPerAnchor = 16;
  CMaxSlotsPerAnchor = 16;
  CMaxSubSplitWidth = 4;
  CMaxLiteralExtractLen = 24;

type
  TCollectionEntry = record
    Name: String;
    Ordinal: Integer;
    Next: Integer;
  end;

  TCollectionMap = record
    Heads: array of Integer;
    Items: array of TCollectionEntry;
    Count: Integer;
    procedure Init(const ABuckets: Integer);
    function ResolveOrdinal(const AName: String): Integer;
  end;

  TSpanOwnerEntry = record
    Span: RawByteString;
    IslandId: Cardinal;
    Next: Integer;
  end;

  TSpanOwnerTable = record
    Heads: array of Integer;
    Items: array of TSpanOwnerEntry;
    Count: Integer;
    MaxSpan: Integer;
    procedure Init(const AIslands: TMuseIslands);
    function Find(const ASpan: RawByteString; out AIslandId: Cardinal): Boolean;
  end;

  TDigest128 = record
    Lo: QWord;
    Hi: QWord;
  end;

  TDigestSet = record
    Heads: array of Integer;
    Lo: array of QWord;
    Hi: array of QWord;
    Next: array of Integer;
    Count: Integer;
    Capacity: Integer;
    Overflow: Boolean;
    procedure Init(const AMaxEntries: Integer);
    function InsertIfNew(const ADigest: TDigest128): Boolean;
  end;

  TSubCountEntry = record
    Span: RawByteString;
    DocCount: Integer;
    LastDoc: Integer;
    Next: Integer;
  end;

  TSubCountMap = record
    Heads: array of Integer;
    Items: array of TSubCountEntry;
    Count: Integer;
    procedure Init(const ABuckets: Integer);
    procedure Touch(const ASpan: RawByteString; const ADocId: Integer);
    function GetCount(const ASpan: RawByteString): Integer;
  end;

  TTrialAggEntry = record
    AnchorId: Cardinal;
    SrcSlot: SmallInt;
    DstSlot: SmallInt;
    ConditionSpan: RawByteString;
    Trials: Int64;
    Next: Integer;
  end;

  TTrialAggMap = record
    Heads: array of Integer;
    Items: array of TTrialAggEntry;
    Count: Integer;
    procedure Init(const ABuckets: Integer);
    procedure AddTrial(const AAnchorId: Cardinal;
      const ASrcSlot, ADstSlot: SmallInt; const ACond: RawByteString);
    function GetTrials(const AAnchorId: Cardinal;
      const ASrcSlot, ADstSlot: SmallInt;
      const ACond: RawByteString): Int64;
  end;

  TRuleAggEntry = record
    AnchorId: Cardinal;
    SrcSlot: SmallInt;
    DstSlot: SmallInt;
    ConditionSpan: RawByteString;
    TargetSpan: RawByteString;
    Support: Int64;
    SourceMask: QWord;
    ColIds: array of Integer;
    CondOwner: Cardinal;
    TargetOwner: Cardinal;
    Next: Integer;
  end;

  TRuleAggMap = record
    Heads: array of Integer;
    Items: array of TRuleAggEntry;
    Count: Integer;
    MaxEntries: Integer;
    Pruned: Int64;
    procedure Init(const AMaxEntries: Integer);
    procedure Compact(const ATrials: TTrialAggMap;
      const ARetainCompeting: Boolean; const AMinSupport: Integer);
    procedure AddHit(const AAnchorId: Cardinal;
      const ASrcSlot, ADstSlot: SmallInt;
      const ACond, ATarget: RawByteString; const AColOrdinal: Integer;
      const ACondOwner, ATargetOwner: Cardinal; const ATrials: TTrialAggMap;
      const ARetainCompeting: Boolean; const AMinSupport: Integer);
    function FindHit(const AAnchorId: Cardinal;
      const ASrcSlot, ADstSlot: SmallInt;
      const ACond, ATarget: RawByteString): Integer;
  end;

  TDstBaseEntry = record
    AnchorId: Cardinal;
    DstSlot: SmallInt;
    TargetSpan: RawByteString;
    TargetOwner: Cardinal;
    Count: Int64;
    Next: Integer;
  end;

  TDstBaseMap = record
    Heads: array of Integer;
    Items: array of TDstBaseEntry;
    Count: Integer;
    procedure Init(const ABuckets: Integer);
    procedure AddValue(const AAnchorId: Cardinal; const ADstSlot: SmallInt;
      const ASpan: RawByteString; const AOwner: Cardinal);
    procedure FindAlternate(const AAnchorId: Cardinal; const ADstSlot: SmallInt;
      const AExclude: RawByteString; out ABaseSpan: RawByteString;
      out ABaseOwner: Cardinal);
  end;

  TFamilyGapStat = record
    MinWidth: Integer;
    MaxWidth: Integer;
    PosMasks: array[0..CMaxSubSplitWidth - 1, 0..7] of Cardinal;
    DistinctFull: Integer;
    FullSeen: TDigestSet;
  end;

  TFamilyBuilder = record
    Signature: RawByteString;
    RecordCount: Integer;
    SubCounts: TSubCountMap;
    Literals: TMuseSpans;
    GapStats: array of TFamilyGapStat;
    Slots: TGraphEditSlotSpecs;
    ObservedRoutes: array of Word;
    Valid: Boolean;
  end;

function NextPow2(const AValue: Integer): Integer;
begin
  Result := 16;
  while (Result < AValue) and (Result < (1 shl 20)) do
  begin
    Result := Result shl 1;
  end;
end;

function Mix64(const AState, AValue: QWord): QWord; inline;
var
  LLo: QWord;
  LHi: QWord;
begin
  { Overflow-safe (-Co clean) 64-bit mixer using 32x32->64-bit products. }
  LLo := ((AState xor (AValue and $FFFFFFFF)) and $FFFFFFFF) * QWord(2246822519);
  LHi := (((AState shr 32) xor (AValue shr 32)) and $FFFFFFFF) * QWord(3266489917);
  Result := ((LLo xor (LLo shr 16)) and $FFFFFFFF) or
    (((LHi xor (LHi shr 13)) and $FFFFFFFF) shl 32);
end;

function Fnv1a64(const AData: Pointer; const ALen: Integer;
  const ASeed: QWord = QWord($CBF29CE484222325)): QWord;
var
  LP: PByte;
  I: Integer;
begin
  Result := ASeed;
  if (AData = nil) or (ALen <= 0) then
  begin
    Exit;
  end;
  LP := PByte(AData);
  for I := 0 to ALen - 1 do
  begin
    Result := Mix64(Result, QWord(LP[I]) or (QWord(I and 255) shl 32));
  end;
end;

function HashRaw64(const ASpan: RawByteString;
  const ASeed: QWord = QWord($CBF29CE484222325)): QWord;
begin
  if Length(ASpan) = 0 then
  begin
    Result := ASeed;
  end
  else
  begin
    Result := Fnv1a64(@ASpan[1], Length(ASpan), ASeed);
  end;
end;

function RawToBytes(const ASpan: RawByteString): TBytes;
begin
  Result := nil;
  SetLength(Result, Length(ASpan));
  if Length(ASpan) > 0 then
  begin
    Move(ASpan[1], Result[0], Length(ASpan));
  end;
end;

function HexNibble(const ACh: Char): Byte;
begin
  if (ACh >= '0') and (ACh <= '9') then
  begin
    Result := Byte(Ord(ACh) - Ord('0'));
  end
  else if (ACh >= 'a') and (ACh <= 'f') then
  begin
    Result := Byte(Ord(ACh) - Ord('a') + 10);
  end
  else if (ACh >= 'A') and (ACh <= 'F') then
  begin
    Result := Byte(Ord(ACh) - Ord('A') + 10);
  end
  else
  begin
    Result := 0;
  end;
end;

function DigestFromHex128(const AHex: String): TDigest128;
var
  I: Integer;
  LByte: Byte;
begin
  Result.Lo := 0;
  Result.Hi := 0;
  if Length(AHex) < 32 then
  begin
    Exit;
  end;
  for I := 0 to 7 do
  begin
    LByte := (HexNibble(AHex[I * 2 + 1]) shl 4) or HexNibble(AHex[I * 2 + 2]);
    Result.Lo := Result.Lo or (QWord(LByte) shl (I * 8));
  end;
  for I := 0 to 7 do
  begin
    LByte := (HexNibble(AHex[16 + I * 2 + 1]) shl 4) or
      HexNibble(AHex[16 + I * 2 + 2]);
    Result.Hi := Result.Hi or (QWord(LByte) shl (I * 8));
  end;
end;

function RecordDigest128(const ABytes: RawByteString): TDigest128;
var
  LBuf: TBytes;
begin
  LBuf := RawToBytes(ABytes);
  Result := DigestFromHex128(ArgoSha256(LBuf));
end;

function ComputePromptHash(const AAnchorId: Cardinal; const ABoundaryLit: Word;
  const ASlotValues: TMuseSpans;
  const ACount: Integer): TGraphEditPromptHash;
var
  LStream: TMemoryStream;
  LBuf: TBytes;
  I: Integer;
  LLen: Cardinal;
  LDig: TDigest128;
begin
  LStream := TMemoryStream.Create;
  try
    LStream.WriteBuffer(AAnchorId, SizeOf(AAnchorId));
    LStream.WriteBuffer(ABoundaryLit, SizeOf(ABoundaryLit));
    LLen := Cardinal(ACount);
    LStream.WriteBuffer(LLen, SizeOf(LLen));
    for I := 0 to ACount - 1 do
    begin
      LLen := Cardinal(Length(ASlotValues[I]));
      LStream.WriteBuffer(LLen, SizeOf(LLen));
      if LLen > 0 then
      begin
        LStream.WriteBuffer(ASlotValues[I][1], LLen);
      end;
    end;
    SetLength(LBuf, LStream.Size);
    if LStream.Size > 0 then
    begin
      LStream.Position := 0;
      LStream.ReadBuffer(LBuf[0], LStream.Size);
    end;
    LDig := DigestFromHex128(ArgoSha256(LBuf));
    Result.AnchorId := AAnchorId;
    Result.BoundaryLit := ABoundaryLit;
    Result.HashLo := LDig.Lo;
    Result.HashHi := LDig.Hi;
  finally
    LStream.Free;
  end;
end;

function RuleBucketHash(const AAnchorId: Cardinal; const ASrcSlot: SmallInt;
  const ACondition: RawByteString): QWord;
var
  LH: QWord;
begin
  LH := Mix64(QWord($CBF29CE484222325), QWord(AAnchorId));
  LH := Mix64(LH, QWord(Word(ASrcSlot)));
  Result := HashRaw64(ACondition, LH);
end;

function ComparePromptHash(const ALeft, ARight: TGraphEditPromptHash): Integer;
begin
  if ALeft.AnchorId <> ARight.AnchorId then
  begin
    if ALeft.AnchorId < ARight.AnchorId then
    begin
      Exit(-1);
    end;
    Exit(1);
  end;
  if ALeft.BoundaryLit <> ARight.BoundaryLit then
  begin
    if ALeft.BoundaryLit < ARight.BoundaryLit then
    begin
      Exit(-1);
    end;
    Exit(1);
  end;
  if ALeft.HashHi <> ARight.HashHi then
  begin
    if ALeft.HashHi < ARight.HashHi then
    begin
      Exit(-1);
    end;
    Exit(1);
  end;
  if ALeft.HashLo <> ARight.HashLo then
  begin
    if ALeft.HashLo < ARight.HashLo then
    begin
      Exit(-1);
    end;
    Exit(1);
  end;
  Result := 0;
end;

function CompareRaw(const ALeft, ARight: RawByteString): Integer;
var
  I: Integer;
  LMin: Integer;
begin
  LMin := Min(Length(ALeft), Length(ARight));
  for I := 1 to LMin do
  begin
    if Byte(ALeft[I]) <> Byte(ARight[I]) then
    begin
      if Byte(ALeft[I]) < Byte(ARight[I]) then
      begin
        Exit(-1);
      end;
      Exit(1);
    end;
  end;
  if Length(ALeft) < Length(ARight) then
  begin
    Exit(-1);
  end;
  if Length(ALeft) > Length(ARight) then
  begin
    Exit(1);
  end;
  Result := 0;
end;

function FindSubstringRaw(const AHaystack, ANeedle: RawByteString;
  const AStart: Integer): Integer;
var
  I: Integer;
  LLen: Integer;
begin
  LLen := Length(ANeedle);
  if (LLen = 0) or (AStart < 1) or (AStart + LLen - 1 > Length(AHaystack)) then
  begin
    Exit(0);
  end;
  for I := AStart to Length(AHaystack) - LLen + 1 do
  begin
    if CompareMem(@AHaystack[I], @ANeedle[1], LLen) then
    begin
      Exit(I);
    end;
  end;
  Result := 0;
end;

procedure TSpanOwnerTable.Init(const AIslands: TMuseIslands);
var
  LTotal: Integer;
  LIsland: TMuseIsland;
  LSpan: RawByteString;
  LBucket: Integer;
  LSlot: Integer;
begin
  Count := 0;
  MaxSpan := 0;
  LTotal := 0;
  for LIsland in AIslands do
  begin
    Inc(LTotal, Length(LIsland.Spans));
  end;
  SetLength(Heads, NextPow2(Max(64, LTotal * 2)));
  FillChar(Heads[0], Length(Heads) * SizeOf(Integer), 0);
  SetLength(Items, Max(16, LTotal));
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
      if Count = Length(Items) then
      begin
        SetLength(Items, Length(Items) * 2);
      end;
      LSlot := Count;
      Inc(Count);
      Items[LSlot].Span := LSpan;
      Items[LSlot].IslandId := LIsland.Id;
      LBucket := Integer(HashRaw64(LSpan) and QWord(High(Heads)));
      Items[LSlot].Next := Heads[LBucket] - 1;
      Heads[LBucket] := LSlot + 1;
    end;
  end;
end;

function TSpanOwnerTable.Find(const ASpan: RawByteString;
  out AIslandId: Cardinal): Boolean;
var
  LSlot: Integer;
begin
  AIslandId := 0;
  if (ASpan = '') or (Length(Heads) = 0) then
  begin
    Exit(False);
  end;
  LSlot := Heads[Integer(HashRaw64(ASpan) and QWord(High(Heads)))] - 1;
  while LSlot >= 0 do
  begin
    if Items[LSlot].Span = ASpan then
    begin
      AIslandId := Items[LSlot].IslandId;
      Exit(True);
    end;
    LSlot := Items[LSlot].Next;
  end;
  Result := False;
end;

procedure TDigestSet.Init(const AMaxEntries: Integer);
begin
  Count := 0;
  Overflow := False;
  Capacity := Max(16, AMaxEntries);
  SetLength(Heads, NextPow2(Min(65536, Capacity * 2)));
  FillChar(Heads[0], Length(Heads) * SizeOf(Integer), 0);
  Lo := nil;
  Hi := nil;
  Next := nil;
end;

function TDigestSet.InsertIfNew(const ADigest: TDigest128): Boolean;
var
  LBucket: Integer;
  LSlot: Integer;
  LNewLen: Integer;
begin
  if Length(Heads) = 0 then
  begin
    Exit(False);
  end;
  LBucket := Integer(ADigest.Lo and QWord(High(Heads)));
  LSlot := Heads[LBucket] - 1;
  while LSlot >= 0 do
  begin
    if (Lo[LSlot] = ADigest.Lo) and (Hi[LSlot] = ADigest.Hi) then
    begin
      Exit(False);
    end;
    LSlot := Next[LSlot];
  end;
  if Count >= Capacity then
  begin
    Overflow := True;
    Exit(False);
  end;
  if Count = Length(Lo) then
  begin
    LNewLen := Min(Capacity, Max(32, Length(Lo) * 2));
    SetLength(Lo, LNewLen);
    SetLength(Hi, LNewLen);
    SetLength(Next, LNewLen);
  end;
  LSlot := Count;
  Inc(Count);
  Lo[LSlot] := ADigest.Lo;
  Hi[LSlot] := ADigest.Hi;
  Next[LSlot] := Heads[LBucket] - 1;
  Heads[LBucket] := LSlot + 1;
  Result := True;
end;

procedure TSubCountMap.Init(const ABuckets: Integer);
begin
  Count := 0;
  SetLength(Heads, NextPow2(Max(64, ABuckets)));
  FillChar(Heads[0], Length(Heads) * SizeOf(Integer), 0);
  Items := nil;
end;

procedure TSubCountMap.Touch(const ASpan: RawByteString; const ADocId: Integer);
var
  LBucket: Integer;
  LSlot: Integer;
begin
  if ASpan = '' then
  begin
    Exit;
  end;
  LBucket := Integer(HashRaw64(ASpan) and QWord(High(Heads)));
  LSlot := Heads[LBucket] - 1;
  while LSlot >= 0 do
  begin
    if Items[LSlot].Span = ASpan then
    begin
      if Items[LSlot].LastDoc <> ADocId then
      begin
        Items[LSlot].LastDoc := ADocId;
        Inc(Items[LSlot].DocCount);
      end;
      Exit;
    end;
    LSlot := Items[LSlot].Next;
  end;
  if Count = Length(Items) then
  begin
    SetLength(Items, Max(64, Length(Items) * 2));
  end;
  LSlot := Count;
  Inc(Count);
  Items[LSlot].Span := ASpan;
  Items[LSlot].DocCount := 1;
  Items[LSlot].LastDoc := ADocId;
  Items[LSlot].Next := Heads[LBucket] - 1;
  Heads[LBucket] := LSlot + 1;
end;

function TSubCountMap.GetCount(const ASpan: RawByteString): Integer;
var
  LSlot: Integer;
begin
  if (ASpan = '') or (Length(Heads) = 0) then
  begin
    Exit(0);
  end;
  LSlot := Heads[Integer(HashRaw64(ASpan) and QWord(High(Heads)))] - 1;
  while LSlot >= 0 do
  begin
    if Items[LSlot].Span = ASpan then
    begin
      Exit(Items[LSlot].DocCount);
    end;
    LSlot := Items[LSlot].Next;
  end;
  Result := 0;
end;

function RuleAggKeyHash(const AAnchorId: Cardinal;
  const ASrcSlot, ADstSlot: SmallInt;
  const ACond, ATarget: RawByteString): QWord;
var
  LH: QWord;
begin
  LH := RuleBucketHash(AAnchorId, ASrcSlot, ACond);
  LH := Mix64(LH, QWord(Word(ADstSlot)));
  Result := HashRaw64(ATarget, LH);
end;

procedure TCollectionMap.Init(const ABuckets: Integer);
begin
  Count := 0;
  SetLength(Heads, NextPow2(Max(32, ABuckets)));
  FillChar(Heads[0], Length(Heads) * SizeOf(Integer), 0);
  Items := nil;
end;

function TCollectionMap.ResolveOrdinal(const AName: String): Integer;
var
  LRaw: RawByteString;
  LBucket: Integer;
  LSlot: Integer;
begin
  LRaw := RawByteString(AName);
  LBucket := Integer(HashRaw64(LRaw, QWord($9E3779B97F4A7C15)) and
    QWord(High(Heads)));
  LSlot := Heads[LBucket] - 1;
  while LSlot >= 0 do
  begin
    if Items[LSlot].Name = AName then
    begin
      Exit(Items[LSlot].Ordinal);
    end;
    LSlot := Items[LSlot].Next;
  end;
  if Count = Length(Items) then
  begin
    SetLength(Items, Max(32, Length(Items) * 2));
  end;
  LSlot := Count;
  Inc(Count);
  Items[LSlot].Name := AName;
  Items[LSlot].Ordinal := Count;
  Items[LSlot].Next := Heads[LBucket] - 1;
  Heads[LBucket] := LSlot + 1;
  Result := Items[LSlot].Ordinal;
end;

procedure AddRuleColId(var AEntry: TRuleAggEntry; const AColOrdinal: Integer);
var
  LLo: Integer;
  LHi: Integer;
  LMid: Integer;
  LLen: Integer;
begin
  if AColOrdinal <= 0 then
  begin
    Exit;
  end;
  LLen := Length(AEntry.ColIds);
  LLo := 0;
  LHi := LLen;
  while LLo < LHi do
  begin
    LMid := LLo + (LHi - LLo) div 2;
    if AEntry.ColIds[LMid] < AColOrdinal then
    begin
      LLo := LMid + 1;
    end
    else
    begin
      LHi := LMid;
    end;
  end;
  if (LLo < LLen) and (AEntry.ColIds[LLo] = AColOrdinal) then
  begin
    Exit;
  end;
  SetLength(AEntry.ColIds, LLen + 1);
  if LLo < LLen then
  begin
    Move(AEntry.ColIds[LLo], AEntry.ColIds[LLo + 1],
      (LLen - LLo) * SizeOf(Integer));
  end;
  AEntry.ColIds[LLo] := AColOrdinal;
end;

procedure TRuleAggMap.Init(const AMaxEntries: Integer);
begin
  Count := 0;
  Pruned := 0;
  MaxEntries := Max(64, AMaxEntries);
  SetLength(Heads, NextPow2(Min(65536, MaxEntries * 2)));
  FillChar(Heads[0], Length(Heads) * SizeOf(Integer), 0);
  Items := nil;
end;

procedure TRuleAggMap.Compact(const ATrials: TTrialAggMap;
  const ARetainCompeting: Boolean; const AMinSupport: Integer);
var
  LMinSup: Int64;
  LTrials: Int64;
  I: Integer;
  LKeep: Integer;
  LBucket: Integer;
begin
  if Count <= 1 then
  begin
    Exit;
  end;
  { Pass 1: evict entries already proven conflicting (Trials > Support + 1),
    preserving supported competing rules when ARetainCompeting is active. }
  FillChar(Heads[0], Length(Heads) * SizeOf(Integer), 0);
  LKeep := 0;
  for I := 0 to Count - 1 do
  begin
    LTrials := ATrials.GetTrials(Items[I].AnchorId, Items[I].SrcSlot,
      Items[I].DstSlot, Items[I].ConditionSpan);
    if (LTrials > Items[I].Support + 1) and
      ((not ARetainCompeting) or (Items[I].Support < AMinSupport)) then
    begin
      Inc(Pruned);
      Continue;
    end;
    if LKeep <> I then
    begin
      Items[LKeep] := Items[I];
    end;
    LBucket := Integer(RuleAggKeyHash(Items[LKeep].AnchorId,
      Items[LKeep].SrcSlot, Items[LKeep].DstSlot,
      Items[LKeep].ConditionSpan, Items[LKeep].TargetSpan) and
      QWord(High(Heads)));
    Items[LKeep].Next := Heads[LBucket] - 1;
    Heads[LBucket] := LKeep + 1;
    Inc(LKeep);
  end;
  Count := LKeep;
  if Count < (MaxEntries * 3) div 4 then
  begin
    Exit;
  end;
  { Pass 2 fallback: evict lowest-support entries without decrementing
    surviving rules' exact support counts. }
  LMinSup := Items[0].Support;
  for I := 1 to Count - 1 do
  begin
    if Items[I].Support < LMinSup then
    begin
      LMinSup := Items[I].Support;
    end;
  end;
  if LMinSup < 1 then
  begin
    LMinSup := 1;
  end;
  FillChar(Heads[0], Length(Heads) * SizeOf(Integer), 0);
  LKeep := 0;
  for I := 0 to Count - 1 do
  begin
    if Items[I].Support <= LMinSup then
    begin
      Inc(Pruned);
      Continue;
    end;
    if LKeep <> I then
    begin
      Items[LKeep] := Items[I];
    end;
    LBucket := Integer(RuleAggKeyHash(Items[LKeep].AnchorId,
      Items[LKeep].SrcSlot, Items[LKeep].DstSlot,
      Items[LKeep].ConditionSpan, Items[LKeep].TargetSpan) and
      QWord(High(Heads)));
    Items[LKeep].Next := Heads[LBucket] - 1;
    Heads[LBucket] := LKeep + 1;
    Inc(LKeep);
  end;
  Count := LKeep;
end;

procedure TRuleAggMap.AddHit(const AAnchorId: Cardinal;
  const ASrcSlot, ADstSlot: SmallInt; const ACond, ATarget: RawByteString;
  const AColOrdinal: Integer; const ACondOwner, ATargetOwner: Cardinal;
  const ATrials: TTrialAggMap; const ARetainCompeting: Boolean;
  const AMinSupport: Integer);
var
  LBucket: Integer;
  LSlot: Integer;
  LBit: QWord;
begin
  LBit := QWord(1) shl ((AColOrdinal - 1) and 63);
  LBucket := Integer(RuleAggKeyHash(AAnchorId, ASrcSlot, ADstSlot, ACond,
    ATarget) and QWord(High(Heads)));
  LSlot := Heads[LBucket] - 1;
  while LSlot >= 0 do
  begin
    if (Items[LSlot].AnchorId = AAnchorId) and
      (Items[LSlot].SrcSlot = ASrcSlot) and
      (Items[LSlot].DstSlot = ADstSlot) and
      (Items[LSlot].ConditionSpan = ACond) and
      (Items[LSlot].TargetSpan = ATarget) then
    begin
      Inc(Items[LSlot].Support);
      Items[LSlot].SourceMask := Items[LSlot].SourceMask or LBit;
      AddRuleColId(Items[LSlot], AColOrdinal);
      Exit;
    end;
    LSlot := Items[LSlot].Next;
  end;
  if Count >= MaxEntries then
  begin
    Compact(ATrials, ARetainCompeting, AMinSupport);
    if Count >= MaxEntries then
    begin
      Inc(Pruned);
      Exit;
    end;
    LBucket := Integer(RuleAggKeyHash(AAnchorId, ASrcSlot, ADstSlot, ACond,
      ATarget) and QWord(High(Heads)));
  end;
  if Count = Length(Items) then
  begin
    SetLength(Items, Min(MaxEntries, Max(128, Length(Items) * 2)));
  end;
  LSlot := Count;
  Inc(Count);
  Items[LSlot].AnchorId := AAnchorId;
  Items[LSlot].SrcSlot := ASrcSlot;
  Items[LSlot].DstSlot := ADstSlot;
  Items[LSlot].ConditionSpan := ACond;
  Items[LSlot].TargetSpan := ATarget;
  Items[LSlot].Support := 1;
  Items[LSlot].SourceMask := LBit;
  Items[LSlot].ColIds := nil;
  AddRuleColId(Items[LSlot], AColOrdinal);
  Items[LSlot].CondOwner := ACondOwner;
  Items[LSlot].TargetOwner := ATargetOwner;
  Items[LSlot].Next := Heads[LBucket] - 1;
  Heads[LBucket] := LSlot + 1;
end;

function TRuleAggMap.FindHit(const AAnchorId: Cardinal;
  const ASrcSlot, ADstSlot: SmallInt;
  const ACond, ATarget: RawByteString): Integer;
var
  LSlot: Integer;
begin
  if Length(Heads) = 0 then
  begin
    Exit(-1);
  end;
  LSlot := Heads[Integer(RuleAggKeyHash(AAnchorId, ASrcSlot, ADstSlot, ACond,
    ATarget) and QWord(High(Heads)))] - 1;
  while LSlot >= 0 do
  begin
    if (Items[LSlot].AnchorId = AAnchorId) and
      (Items[LSlot].SrcSlot = ASrcSlot) and
      (Items[LSlot].DstSlot = ADstSlot) and
      (Items[LSlot].ConditionSpan = ACond) and
      (Items[LSlot].TargetSpan = ATarget) then
    begin
      Exit(LSlot);
    end;
    LSlot := Items[LSlot].Next;
  end;
  Result := -1;
end;

function TrialKeyHash(const AAnchorId: Cardinal;
  const ASrcSlot, ADstSlot: SmallInt; const ACond: RawByteString): QWord;
var
  LH: QWord;
begin
  LH := RuleBucketHash(AAnchorId, ASrcSlot, ACond);
  Result := Mix64(LH, QWord(Word(ADstSlot)));
end;

procedure TTrialAggMap.Init(const ABuckets: Integer);
begin
  Count := 0;
  SetLength(Heads, NextPow2(Max(128, ABuckets)));
  FillChar(Heads[0], Length(Heads) * SizeOf(Integer), 0);
  Items := nil;
end;

procedure TTrialAggMap.AddTrial(const AAnchorId: Cardinal;
  const ASrcSlot, ADstSlot: SmallInt; const ACond: RawByteString);
var
  LBucket: Integer;
  LSlot: Integer;
begin
  LBucket := Integer(TrialKeyHash(AAnchorId, ASrcSlot, ADstSlot, ACond) and
    QWord(High(Heads)));
  LSlot := Heads[LBucket] - 1;
  while LSlot >= 0 do
  begin
    if (Items[LSlot].AnchorId = AAnchorId) and
      (Items[LSlot].SrcSlot = ASrcSlot) and
      (Items[LSlot].DstSlot = ADstSlot) and
      (Items[LSlot].ConditionSpan = ACond) then
    begin
      Inc(Items[LSlot].Trials);
      Exit;
    end;
    LSlot := Items[LSlot].Next;
  end;
  if Count = Length(Items) then
  begin
    SetLength(Items, Max(128, Length(Items) * 2));
  end;
  LSlot := Count;
  Inc(Count);
  Items[LSlot].AnchorId := AAnchorId;
  Items[LSlot].SrcSlot := ASrcSlot;
  Items[LSlot].DstSlot := ADstSlot;
  Items[LSlot].ConditionSpan := ACond;
  Items[LSlot].Trials := 1;
  Items[LSlot].Next := Heads[LBucket] - 1;
  Heads[LBucket] := LSlot + 1;
end;

function TTrialAggMap.GetTrials(const AAnchorId: Cardinal;
  const ASrcSlot, ADstSlot: SmallInt; const ACond: RawByteString): Int64;
var
  LSlot: Integer;
begin
  if Length(Heads) = 0 then
  begin
    Exit(0);
  end;
  LSlot := Heads[Integer(TrialKeyHash(AAnchorId, ASrcSlot, ADstSlot, ACond) and
    QWord(High(Heads)))] - 1;
  while LSlot >= 0 do
  begin
    if (Items[LSlot].AnchorId = AAnchorId) and
      (Items[LSlot].SrcSlot = ASrcSlot) and
      (Items[LSlot].DstSlot = ADstSlot) and
      (Items[LSlot].ConditionSpan = ACond) then
    begin
      Exit(Items[LSlot].Trials);
    end;
    LSlot := Items[LSlot].Next;
  end;
  Result := 0;
end;

procedure TDstBaseMap.Init(const ABuckets: Integer);
begin
  Count := 0;
  SetLength(Heads, NextPow2(Max(64, ABuckets)));
  FillChar(Heads[0], Length(Heads) * SizeOf(Integer), 0);
  Items := nil;
end;

procedure TDstBaseMap.AddValue(const AAnchorId: Cardinal;
  const ADstSlot: SmallInt; const ASpan: RawByteString;
  const AOwner: Cardinal);
var
  LH: QWord;
  LBucket: Integer;
  LSlot: Integer;
begin
  LH := Mix64(QWord(AAnchorId), QWord(Word(ADstSlot)));
  LBucket := Integer(HashRaw64(ASpan, LH) and QWord(High(Heads)));
  LSlot := Heads[LBucket] - 1;
  while LSlot >= 0 do
  begin
    if (Items[LSlot].AnchorId = AAnchorId) and
      (Items[LSlot].DstSlot = ADstSlot) and
      (Items[LSlot].TargetSpan = ASpan) then
    begin
      Inc(Items[LSlot].Count);
      Exit;
    end;
    LSlot := Items[LSlot].Next;
  end;
  if Count = Length(Items) then
  begin
    SetLength(Items, Max(64, Length(Items) * 2));
  end;
  LSlot := Count;
  Inc(Count);
  Items[LSlot].AnchorId := AAnchorId;
  Items[LSlot].DstSlot := ADstSlot;
  Items[LSlot].TargetSpan := ASpan;
  Items[LSlot].TargetOwner := AOwner;
  Items[LSlot].Count := 1;
  Items[LSlot].Next := Heads[LBucket] - 1;
  Heads[LBucket] := LSlot + 1;
end;

procedure TDstBaseMap.FindAlternate(const AAnchorId: Cardinal;
  const ADstSlot: SmallInt; const AExclude: RawByteString;
  out ABaseSpan: RawByteString; out ABaseOwner: Cardinal);
var
  I: Integer;
  LBestCount: Int64;
begin
  ABaseSpan := '';
  ABaseOwner := 0;
  LBestCount := -1;
  for I := 0 to Count - 1 do
  begin
    if (Items[I].AnchorId = AAnchorId) and (Items[I].DstSlot = ADstSlot) and
      (Items[I].TargetSpan <> AExclude) then
    begin
      if (Items[I].Count > LBestCount) or
        ((Items[I].Count = LBestCount) and
        ((Length(Items[I].TargetSpan) < Length(ABaseSpan)) or
        ((Length(Items[I].TargetSpan) = Length(ABaseSpan)) and
        (CompareRaw(Items[I].TargetSpan, ABaseSpan) < 0)))) then
      begin
        LBestCount := Items[I].Count;
        ABaseSpan := Items[I].TargetSpan;
        ABaseOwner := Items[I].TargetOwner;
      end;
    end;
  end;
end;

function DefaultGraphEditOptions: TGraphEditOptions;
begin
  Result.MaxAnchors := DefaultMaxEditAnchors;
  Result.MaxTemplates := DefaultMaxEditTemplates;
  Result.MaxRules := DefaultMaxEditRules;
  Result.MaxKnownPrompts := DefaultMaxKnownPrompts;
  Result.MaxRecordBytes := DefaultMaxEditRecordBytes;
  Result.MaxScratchBytes := DefaultMaxEditScratchBytes;
  Result.MinSupport := DefaultMinEditSupport;
  Result.MinDistinctCollections := 0;
  Result.RetainCompetingRules := False;
  Result.CachePages := DefaultEditCachePages;
end;

function EffectiveGraphEditOptions(
  const AOptions: TGraphEditOptions): TGraphEditOptions;
begin
  Result := AOptions;
  if Result.MaxAnchors <= 0 then
  begin
    Result.MaxAnchors := DefaultMaxEditAnchors;
  end;
  if Result.MaxTemplates <= 0 then
  begin
    Result.MaxTemplates := DefaultMaxEditTemplates;
  end;
  if Result.MaxRules <= 0 then
  begin
    Result.MaxRules := DefaultMaxEditRules;
  end;
  if Result.MaxKnownPrompts <= 0 then
  begin
    Result.MaxKnownPrompts := DefaultMaxKnownPrompts;
  end;
  if Result.MaxRecordBytes <= 0 then
  begin
    Result.MaxRecordBytes := DefaultMaxEditRecordBytes;
  end;
  if Result.MaxScratchBytes <= 0 then
  begin
    Result.MaxScratchBytes := DefaultMaxEditScratchBytes;
  end;
  if Result.MinSupport < 2 then
  begin
    Result.MinSupport := DefaultMinEditSupport;
  end;
  if Result.MinDistinctCollections < 0 then
  begin
    Result.MinDistinctCollections := 0;
  end;
  if Result.CachePages <= 0 then
  begin
    Result.CachePages := DefaultEditCachePages;
  end;
end;

function EmptyGraphEditMask: TGraphEditMask;
begin
  Result := Default(TGraphEditMask);
  Result.SrcSlot := -1;
  Result.DstSlot := -2;
end;

function PopCountMask256(const AMask: array of Cardinal): Integer;
var
  I: Integer;
  LV: Cardinal;
begin
  Result := 0;
  for I := 0 to High(AMask) do
  begin
    LV := AMask[I];
    while LV <> 0 do
    begin
      LV := LV and (LV - 1);
      Inc(Result);
    end;
  end;
end;

function ParseGapsByLiterals(const ARecord: RawByteString;
  const ALiterals: TMuseSpans; out AGaps: TMuseSpans): Boolean;
var
  LK: Integer;
  LPos: array of Integer;

  function MatchFrom(const ALitIdx, AMinPos: Integer): Boolean;
  var
    LAt: Integer;
    LLen: Integer;
  begin
    LLen := Length(ALiterals[ALitIdx]);
    if ALitIdx = LK - 1 then
    begin
      if LLen = 0 then
      begin
        LPos[ALitIdx] := Length(ARecord) + 1;
        Exit(AMinPos <= Length(ARecord) + 1);
      end;
      LAt := Length(ARecord) - LLen + 1;
      if (LAt >= AMinPos) and
        CompareMem(@ARecord[LAt], @ALiterals[ALitIdx][1], LLen) then
      begin
        LPos[ALitIdx] := LAt;
        Exit(True);
      end;
      Exit(False);
    end;
    if LLen = 0 then
    begin
      Exit(False);
    end;
    LAt := FindSubstringRaw(ARecord, ALiterals[ALitIdx], AMinPos);
    while LAt > 0 do
    begin
      LPos[ALitIdx] := LAt;
      if MatchFrom(ALitIdx + 1, LAt + LLen + 1) then
      begin
        Exit(True);
      end;
      LAt := FindSubstringRaw(ARecord, ALiterals[ALitIdx], LAt + 1);
    end;
    Result := False;
  end;

var
  I: Integer;
  LStart: Integer;
begin
  Result := False;
  AGaps := nil;
  LK := Length(ALiterals);
  if LK < 2 then
  begin
    Exit;
  end;
  SetLength(LPos, LK);
  if Length(ALiterals[0]) > 0 then
  begin
    if (Length(ARecord) < Length(ALiterals[0])) or
      (not CompareMem(@ARecord[1], @ALiterals[0][1], Length(ALiterals[0]))) then
    begin
      Exit;
    end;
    LPos[0] := 1;
    LStart := Length(ALiterals[0]) + 2;
  end
  else
  begin
    LPos[0] := 1;
    LStart := 2;
  end;
  if not MatchFrom(1, LStart) then
  begin
    Exit;
  end;
  SetLength(AGaps, LK - 1);
  for I := 0 to LK - 2 do
  begin
    LStart := LPos[I] + Length(ALiterals[I]);
    if LPos[I + 1] <= LStart then
    begin
      Exit;
    end;
    AGaps[I] := Copy(ARecord, LStart, LPos[I + 1] - LStart);
  end;
  Result := True;
end;

function ExtractSlotsFromRecord(const ARecord: RawByteString;
  const ALiterals: TMuseSpans; const ASlots: TGraphEditSlotSpecs;
  out AValues: TMuseSpans): Boolean;
var
  LGaps: TMuseSpans;
  I: Integer;
  LGap: RawByteString;
begin
  Result := False;
  AValues := nil;
  if not ParseGapsByLiterals(ARecord, ALiterals, LGaps) then
  begin
    Exit;
  end;
  SetLength(AValues, Length(ASlots));
  for I := 0 to High(ASlots) do
  begin
    if (ASlots[I].GapIndex < 0) or (ASlots[I].GapIndex > High(LGaps)) then
    begin
      Exit;
    end;
    LGap := LGaps[ASlots[I].GapIndex];
    if ASlots[I].SubWidth > 0 then
    begin
      if (Length(LGap) <> ASlots[I].MinWidth) or
        (ASlots[I].SubOffset + ASlots[I].SubWidth > Length(LGap)) then
      begin
        Exit;
      end;
      AValues[I] := Copy(LGap, ASlots[I].SubOffset + 1, ASlots[I].SubWidth);
    end
    else
    begin
      if LGap = '' then
      begin
        Exit;
      end;
      AValues[I] := LGap;
    end;
  end;
  Result := True;
end;

procedure ExtractLiteralsForRange(const ASegments: TMuseSpans;
  const ADepth: Integer; out ALiterals: TMuseSpans);
var
  LDocCount: Integer;
  LSample: RawByteString;
  LCounts: TSubCountMap;
  I: Integer;
  LPos: Integer;
  LLen: Integer;
  LMaxW: Integer;
  LSub: RawByteString;
  LAll: TMuseSpans;
  LMaximal: TMuseSpans;
  J: Integer;
  LSubsumed: Boolean;
  LOccStart: array of Integer;
  LOccLen: array of Integer;
  LOccSpan: TMuseSpans;
  LBestLen: Integer;
  LBestSpan: RawByteString;
  LSelected: TMuseSpans;
  LTrial: TMuseSpans;
  LGaps: TMuseSpans;
  LGapIdx: Integer;
  LSubSegs: TMuseSpans;
  LSubLits: TMuseSpans;
  LOut: TMuseSpans;
  LBytePres: array[0..255] of Integer;
  LSeen: array[0..255] of Boolean;
  LValidAll: Boolean;
  LDropIdx: Integer;
  LDropBestLen: Integer;
  LKeepToken: array of Boolean;
  LPrevKept: Integer;
  LChanged: Boolean;

  procedure AppendLit(var ADst: TMuseSpans; const AVal: RawByteString);
  begin
    SetLength(ADst, Length(ADst) + 1);
    ADst[High(ADst)] := AVal;
  end;

  function AllParseWith(const ALits: TMuseSpans): Boolean;
  var
    LI: Integer;
    LG: TMuseSpans;
  begin
    if (Length(ALits) < 2) or (Length(ALits) > CMaxLiteralsPerAnchor) then
    begin
      Exit(False);
    end;
    for LI := 0 to LDocCount - 1 do
    begin
      if not ParseGapsByLiterals(ASegments[LI], ALits, LG) then
      begin
        Exit(False);
      end;
    end;
    Result := True;
  end;

  function BuildLitsFromKept: TMuseSpans;
  var
    LI: Integer;
    LFirstKept: Integer;
    LLastKept: Integer;
  begin
    Result := nil;
    LFirstKept := -1;
    LLastKept := -1;
    for LI := 0 to High(LOccSpan) do
    begin
      if LKeepToken[LI] then
      begin
        if LFirstKept < 0 then
        begin
          LFirstKept := LI;
        end;
        LLastKept := LI;
      end;
    end;
    if LFirstKept < 0 then
    begin
      Exit;
    end;
    if LOccStart[LFirstKept] > 1 then
    begin
      AppendLit(Result, '');
    end;
    LPrevKept := -1;
    for LI := 0 to High(LOccSpan) do
    begin
      if not LKeepToken[LI] then
      begin
        Continue;
      end;
      if (LPrevKept >= 0) and
        (LOccStart[LI] = LOccStart[LPrevKept] + LOccLen[LPrevKept]) then
      begin
        Result[High(Result)] := Result[High(Result)] + LOccSpan[LI];
      end
      else
      begin
        AppendLit(Result, LOccSpan[LI]);
      end;
      LPrevKept := LI;
    end;
    if LOccStart[LLastKept] + LOccLen[LLastKept] - 1 < Length(LSample) then
    begin
      AppendLit(Result, '');
    end;
  end;

begin
  ALiterals := nil;
  LDocCount := Length(ASegments);
  if LDocCount < 3 then
  begin
    Exit;
  end;
  { Pick shortest segment solely to bound candidate enumeration; the set of
    100%-frequency substrings is identical for every segment in the family. }
  LSample := ASegments[0];
  for I := 1 to LDocCount - 1 do
  begin
    if Length(ASegments[I]) < Length(LSample) then
    begin
      LSample := ASegments[I];
    end;
  end;
  if Length(LSample) < 1 then
  begin
    Exit;
  end;
  FillChar(LBytePres, SizeOf(LBytePres), 0);
  for I := 0 to LDocCount - 1 do
  begin
    FillChar(LSeen, SizeOf(LSeen), 0);
    for LPos := 1 to Length(ASegments[I]) do
    begin
      if not LSeen[Byte(ASegments[I][LPos])] then
      begin
        LSeen[Byte(ASegments[I][LPos])] := True;
        Inc(LBytePres[Byte(ASegments[I][LPos])]);
      end;
    end;
  end;
  { Enumerate candidate substrings of LSample composed only of 100%-present
    bytes, then count exact document frequency across all segments. }
  LCounts.Init(Max(64, Length(LSample) * 8));
  LMaxW := Min(CMaxLiteralExtractLen, Length(LSample));
  for LPos := 1 to Length(LSample) do
  begin
    if LBytePres[Byte(LSample[LPos])] < LDocCount then
    begin
      Continue;
    end;
    for LLen := 1 to Min(LMaxW, Length(LSample) - LPos + 1) do
    begin
      if LBytePres[Byte(LSample[LPos + LLen - 1])] < LDocCount then
      begin
        Break;
      end;
      LSub := Copy(LSample, LPos, LLen);
      LCounts.Touch(LSub, 0);
    end;
  end;
  if LCounts.Count = 0 then
  begin
    Exit;
  end;
  for I := 0 to LCounts.Count - 1 do
  begin
    LCounts.Items[I].DocCount := 0;
    LCounts.Items[I].LastDoc := -1;
  end;
  for I := 0 to LDocCount - 1 do
  begin
    for J := 0 to LCounts.Count - 1 do
    begin
      if FindSubstringRaw(ASegments[I], LCounts.Items[J].Span, 1) > 0 then
      begin
        Inc(LCounts.Items[J].DocCount);
      end;
    end;
  end;
  LAll := nil;
  for I := 0 to LCounts.Count - 1 do
  begin
    if LCounts.Items[I].DocCount = LDocCount then
    begin
      AppendLit(LAll, LCounts.Items[I].Span);
    end;
  end;
  if Length(LAll) = 0 then
  begin
    Exit;
  end;
  { Keep only maximal 100%-frequency literals (not strictly contained inside
    another 100%-frequency literal). }
  LMaximal := nil;
  for I := 0 to High(LAll) do
  begin
    LSubsumed := False;
    for J := 0 to High(LAll) do
    begin
      if (I <> J) and (Length(LAll[J]) > Length(LAll[I])) and
        (FindSubstringRaw(LAll[J], LAll[I], 1) > 0) then
      begin
        LSubsumed := True;
        Break;
      end;
    end;
    if not LSubsumed then
    begin
      AppendLit(LMaximal, LAll[I]);
    end;
  end;
  if Length(LMaximal) = 0 then
  begin
    Exit;
  end;
  { Greedily tile LSample left-to-right with longest matching maximal literal. }
  LOccStart := nil;
  LOccLen := nil;
  LOccSpan := nil;
  LPos := 1;
  while LPos <= Length(LSample) do
  begin
    LBestLen := 0;
    LBestSpan := '';
    for I := 0 to High(LMaximal) do
    begin
      LLen := Length(LMaximal[I]);
      if (LLen > LBestLen) and (LPos + LLen - 1 <= Length(LSample)) and
        CompareMem(@LSample[LPos], @LMaximal[I][1], LLen) then
      begin
        LBestLen := LLen;
        LBestSpan := LMaximal[I];
      end;
    end;
    if LBestLen > 0 then
    begin
      J := Length(LOccSpan);
      SetLength(LOccStart, J + 1);
      SetLength(LOccLen, J + 1);
      SetLength(LOccSpan, J + 1);
      LOccStart[J] := LPos;
      LOccLen[J] := LBestLen;
      LOccSpan[J] := LBestSpan;
      Inc(LPos, LBestLen);
    end
    else
    begin
      Inc(LPos);
    end;
  end;
  if Length(LOccSpan) = 0 then
  begin
    Exit;
  end;
  SetLength(LKeepToken, Length(LOccSpan));
  for I := 0 to High(LKeepToken) do
  begin
    LKeepToken[I] := True;
  end;
  { Drop accidental in-slot characters that touch a neighboring literal in
    LSample when their concatenation does not occur across all records. }
  repeat
    LChanged := False;
    LPrevKept := -1;
    for I := 0 to High(LOccSpan) do
    begin
      if not LKeepToken[I] then
      begin
        Continue;
      end;
      if (LPrevKept >= 0) and
        (LOccStart[I] = LOccStart[LPrevKept] + LOccLen[LPrevKept]) then
      begin
        LSub := LOccSpan[LPrevKept] + LOccSpan[I];
        if (Length(LSub) <= CMaxLiteralExtractLen) and
          (LCounts.GetCount(LSub) < LDocCount) then
        begin
          if LOccLen[LPrevKept] <= LOccLen[I] then
          begin
            LKeepToken[LPrevKept] := False;
          end
          else
          begin
            LKeepToken[I] := False;
          end;
          LChanged := True;
          Break;
        end;
      end;
      LPrevKept := I;
    end;
  until not LChanged;

  { Verify all segments parse with strictly non-empty gaps; if a floating
    short token inside a variable slot still collides on another record,
    prune the shortest breaking token until all segments parse cleanly. }
  LSelected := BuildLitsFromKept;
  LValidAll := AllParseWith(LSelected);
  while not LValidAll do
  begin
    LDropIdx := -1;
    LDropBestLen := MaxInt;
    for I := 0 to High(LOccSpan) do
    begin
      if not LKeepToken[I] then
      begin
        Continue;
      end;
      LKeepToken[I] := False;
      LTrial := BuildLitsFromKept;
      if AllParseWith(LTrial) then
      begin
        if LOccLen[I] < LDropBestLen then
        begin
          LDropBestLen := LOccLen[I];
          LDropIdx := I;
        end;
      end;
      LKeepToken[I] := True;
    end;
    if LDropIdx >= 0 then
    begin
      LKeepToken[LDropIdx] := False;
      LSelected := BuildLitsFromKept;
      LValidAll := AllParseWith(LSelected);
      Break;
    end;
    { Otherwise remove the globally shortest remaining token and retry. }
    for I := 0 to High(LOccSpan) do
    begin
      if LKeepToken[I] and (LOccLen[I] < LDropBestLen) then
      begin
        LDropBestLen := LOccLen[I];
        LDropIdx := I;
      end;
    end;
    if LDropIdx < 0 then
    begin
      Break;
    end;
    LKeepToken[LDropIdx] := False;
    LSelected := BuildLitsFromKept;
    LValidAll := AllParseWith(LSelected);
  end;
  if not LValidAll then
  begin
    Exit;
  end;
  { One recursive residual-refinement pass discovers standalone repeated
    delimiters (e.g. '>' in structured or #$00 in binary-nul) masked by longer
    maximal literals in round 1. }
  if ADepth >= 1 then
  begin
    ALiterals := LSelected;
    Exit;
  end;
  LOut := nil;
  AppendLit(LOut, LSelected[0]);
  for LGapIdx := 0 to Length(LSelected) - 2 do
  begin
    SetLength(LSubSegs, LDocCount);
    for I := 0 to LDocCount - 1 do
    begin
      ParseGapsByLiterals(ASegments[I], LSelected, LGaps);
      LSubSegs[I] := LGaps[LGapIdx];
    end;
    ExtractLiteralsForRange(LSubSegs, ADepth + 1, LSubLits);
    if (Length(LSubLits) >= 2) and
      (Length(LOut) + Length(LSubLits) - 1 <= CMaxLiteralsPerAnchor) then
    begin
      { Splice sub-literals: LSubLits[0] appends to previous literal,
        LSubLits[High] prepends to next literal. }
      LOut[High(LOut)] := LOut[High(LOut)] + LSubLits[0];
      for J := 1 to High(LSubLits) - 1 do
      begin
        AppendLit(LOut, LSubLits[J]);
      end;
      AppendLit(LOut, LSubLits[High(LSubLits)] + LSelected[LGapIdx + 1]);
    end
    else
    begin
      AppendLit(LOut, LSelected[LGapIdx + 1]);
    end;
  end;
  ALiterals := LOut;
end;

function FamilySignature(const ARecord: RawByteString;
  const AFirstByteFreq: array of Integer;
  const APairFreq: array of Integer;
  const APre2Freq, APre3Freq, APre4Freq: TSubCountMap): RawByteString;
var
  LP: Integer;
  LBestPair: Integer;
  LBestCnt: Integer;
  LPair: Integer;
  LF1: Integer;
  LF2: Integer;
  LF3: Integer;
  LF4: Integer;
begin
  if Length(ARecord) = 0 then
  begin
    Exit('');
  end;
  LF1 := AFirstByteFreq[Byte(ARecord[1])];
  if LF1 >= 3 then
  begin
    { Extend prefix only while it does not split the family across variable
      slot values (e.g. 'M:' stays unified instead of splitting into 'M:A+'). }
    if Length(ARecord) >= 2 then
    begin
      LF2 := APre2Freq.GetCount(Copy(ARecord, 1, 2));
    end
    else
    begin
      LF2 := 0;
    end;
    if Length(ARecord) >= 3 then
    begin
      LF3 := APre3Freq.GetCount(Copy(ARecord, 1, 3));
    end
    else
    begin
      LF3 := 0;
    end;
    if Length(ARecord) >= 4 then
    begin
      LF4 := APre4Freq.GetCount(Copy(ARecord, 1, 4));
    end
    else
    begin
      LF4 := 0;
    end;
    if (LF4 = LF1) and (Length(ARecord) >= 4) then
    begin
      Exit('P4:' + Copy(ARecord, 1, 4));
    end;
    if (LF3 = LF1) and (Length(ARecord) >= 3) then
    begin
      Exit('P3:' + Copy(ARecord, 1, 3));
    end;
    if (LF2 = LF1) and (Length(ARecord) >= 2) then
    begin
      Exit('P2:' + Copy(ARecord, 1, 2));
    end;
    Exit('P1:' + Copy(ARecord, 1, 1));
  end;
  LBestCnt := 2;
  LBestPair := -1;
  for LP := 2 to Length(ARecord) - 2 do
  begin
    LPair := Integer(Byte(ARecord[LP])) * 256 + Integer(Byte(ARecord[LP + 1]));
    if APairFreq[LPair] > LBestCnt then
    begin
      LBestCnt := APairFreq[LPair];
      LBestPair := LPair;
    end;
  end;
  if LBestPair >= 0 then
  begin
    Exit('I2:' + AnsiChar(LBestPair shr 8) + AnsiChar(LBestPair and $FF));
  end;
  Result := '';
end;

function CompareRulesForStorage(const ALeft, ARight: TGraphEditRule): Integer;
var
  LHLeft: QWord;
  LHRight: QWord;
  LCmp: Integer;
begin
  LHLeft := RuleBucketHash(ALeft.AnchorId, ALeft.SrcSlot, ALeft.ConditionSpan);
  LHRight := RuleBucketHash(ARight.AnchorId, ARight.SrcSlot,
    ARight.ConditionSpan);
  if LHLeft <> LHRight then
  begin
    if LHLeft < LHRight then
    begin
      Exit(-1);
    end;
    Exit(1);
  end;
  if ALeft.AnchorId <> ARight.AnchorId then
  begin
    if ALeft.AnchorId < ARight.AnchorId then
    begin
      Exit(-1);
    end;
    Exit(1);
  end;
  if ALeft.SrcSlot <> ARight.SrcSlot then
  begin
    if ALeft.SrcSlot < ARight.SrcSlot then
    begin
      Exit(-1);
    end;
    Exit(1);
  end;
  LCmp := CompareRaw(ALeft.ConditionSpan, ARight.ConditionSpan);
  if LCmp <> 0 then
  begin
    Exit(LCmp);
  end;
  if ALeft.DstSlot <> ARight.DstSlot then
  begin
    if ALeft.DstSlot < ARight.DstSlot then
    begin
      Exit(-1);
    end;
    Exit(1);
  end;
  if (ALeft.Support - ALeft.Conflict) <> (ARight.Support - ARight.Conflict) then
  begin
    if (ALeft.Support - ALeft.Conflict) > (ARight.Support - ARight.Conflict) then
    begin
      Exit(-1);
    end;
    Exit(1);
  end;
  if ALeft.Support <> ARight.Support then
  begin
    if ALeft.Support > ARight.Support then
    begin
      Exit(-1);
    end;
    Exit(1);
  end;
  Result := CompareRaw(ALeft.TargetOutputSpan, ARight.TargetOutputSpan);
end;

procedure SortRulesForStorage(var ARules: TGraphEditRules);

  procedure Quick(const AFirst, ALast: Integer);
  var
    LLeft: Integer;
    LRight: Integer;
    LPivot: TGraphEditRule;
    LSwap: TGraphEditRule;
  begin
    if AFirst >= ALast then
    begin
      Exit;
    end;
    LLeft := AFirst;
    LRight := ALast;
    LPivot := ARules[(AFirst + ALast) div 2];
    repeat
      while CompareRulesForStorage(ARules[LLeft], LPivot) < 0 do
      begin
        Inc(LLeft);
      end;
      while CompareRulesForStorage(LPivot, ARules[LRight]) < 0 do
      begin
        Dec(LRight);
      end;
      if LLeft <= LRight then
      begin
        LSwap := ARules[LLeft];
        ARules[LLeft] := ARules[LRight];
        ARules[LRight] := LSwap;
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
  if Length(ARules) > 1 then
  begin
    Quick(0, High(ARules));
  end;
end;

procedure SortPromptHashes(var AHashes: TGraphEditPromptHashes);

  procedure Quick(const AFirst, ALast: Integer);
  var
    LLeft: Integer;
    LRight: Integer;
    LPivot: TGraphEditPromptHash;
    LSwap: TGraphEditPromptHash;
  begin
    if AFirst >= ALast then
    begin
      Exit;
    end;
    LLeft := AFirst;
    LRight := ALast;
    LPivot := AHashes[(AFirst + ALast) div 2];
    repeat
      while ComparePromptHash(AHashes[LLeft], LPivot) < 0 do
      begin
        Inc(LLeft);
      end;
      while ComparePromptHash(LPivot, AHashes[LRight]) < 0 do
      begin
        Dec(LRight);
      end;
      if LLeft <= LRight then
      begin
        LSwap := AHashes[LLeft];
        AHashes[LLeft] := AHashes[LRight];
        AHashes[LRight] := LSwap;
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

var
  I: Integer;
  LKeep: Integer;
begin
  if Length(AHashes) <= 1 then
  begin
    Exit;
  end;
  Quick(0, High(AHashes));
  LKeep := 1;
  for I := 1 to High(AHashes) do
  begin
    if ComparePromptHash(AHashes[I], AHashes[LKeep - 1]) <> 0 then
    begin
      if LKeep <> I then
      begin
        AHashes[LKeep] := AHashes[I];
      end;
      Inc(LKeep);
    end;
  end;
  SetLength(AHashes, LKeep);
end;

function CompareAnchorOrder(const ALeft, ARight: TGraphEditAnchor): Integer;
var
  I: Integer;
begin
  if ALeft.DistinctRecords <> ARight.DistinctRecords then
  begin
    if ALeft.DistinctRecords > ARight.DistinctRecords then
    begin
      Exit(-1);
    end;
    Exit(1);
  end;
  if Length(ALeft.Literals) <> Length(ARight.Literals) then
  begin
    if Length(ALeft.Literals) > Length(ARight.Literals) then
    begin
      Exit(-1);
    end;
    Exit(1);
  end;
  if Length(ALeft.Slots) <> Length(ARight.Slots) then
  begin
    if Length(ALeft.Slots) > Length(ARight.Slots) then
    begin
      Exit(-1);
    end;
    Exit(1);
  end;
  for I := 0 to High(ALeft.Literals) do
  begin
    if Length(ALeft.Literals[I]) <> Length(ARight.Literals[I]) then
    begin
      if Length(ALeft.Literals[I]) > Length(ARight.Literals[I]) then
      begin
        Exit(-1);
      end;
      Exit(1);
    end;
  end;
  for I := 0 to High(ALeft.Literals) do
  begin
    Result := CompareRaw(ALeft.Literals[I], ARight.Literals[I]);
    if Result <> 0 then
    begin
      Exit;
    end;
  end;
  Result := 0;
end;

function LearnGraphEditIndexCore(const AModelId, ARevision,
  AManifestDigest: String; const ARecords: TMuseSpans;
  const ASources: array of TLearningSource; const AUseSources: Boolean;
  const ACollectionIds: array of String; const AIslands: TMuseIslands;
  const AOptions: TGraphEditOptions; out AIndex: TGraphEditIndex): Boolean;
const
  CMaxSkeletonSample = 64;
type
  TFamRank = record
    Signature: RawByteString;
    RecordCount: Integer;
    Next: Integer;
  end;
var
  LOpts: TGraphEditOptions;
  LOwners: TSpanOwnerTable;
  LSeenRecs: TDigestSet;
  LFirstFreq: array[0..255] of Integer;
  LPairFreq: array[0..65535] of Integer;
  LPairSeen: array[0..65535] of Integer;
  LPre2: TSubCountMap;
  LPre3: TSubCountMap;
  LPre4: TSubCountMap;
  LFamRanks: array of TFamRank;
  LFamRankHeads: array of Integer;
  LSwapRank: TFamRank;
  LFamRankBucket: Integer;
  LFamRankSlot: Integer;
  LFamRankKeep: Integer;
  LFamilies: array of TFamilyBuilder;
  LFamSamples: array of TMuseSpans;
  LFamSampleKeys: array of array of QWord;
  LFamCount: Integer;
  LMaxSampleKey: QWord;
  LMaxSamplePos: Integer;
  LRecIdx: Integer;
  LRec: RawByteString;
  LDig: TDigest128;
  LSig: RawByteString;
  LFamIdx: Integer;
  LFound: Boolean;
  I: Integer;
  J: Integer;
  K: Integer;
  LP: Integer;
  LPair: Integer;
  LGaps: TMuseSpans;
  LGapDig: TDigest128;
  LPosDistSum: Integer;
  LPosDistProd: Int64;
  LPosDist: Integer;
  LCanSplit: Boolean;
  LSlotCount: Integer;
  LAnchorMap: array of Integer;
  LRuleAgg: TRuleAggMap;
  LTrialAgg: TTrialAggMap;
  LBaseMap: TDstBaseMap;
  LColMap: TCollectionMap;
  LColName: String;
  LColOrdinal: Integer;
  LSlotVals: TMuseSpans;
  LSrcIdx: Integer;
  LDstIdx: Integer;
  LCondOwner: Cardinal;
  LTgtOwner: Cardinal;
  LPromptHashes: TGraphEditPromptHashes;
  LPromptHashCount: Integer;
  LAnchorId: Cardinal;
  LBoundaryLit: Integer;
  LSlotBefore: Integer;
  LSlotAfter: Integer;
  LRouteCode: Word;
  LHasRoute: Boolean;
  LOutRules: TGraphEditRules;
  LRuleCount: Integer;
  LTrials: Int64;
  LConflict: Int64;
  LRuleCols: Int64;
  LMinCols: Int64;
  LBaseSpan: RawByteString;
  LBaseOwner: Cardinal;
  LSeenTargets: array of RawByteString;
  LTargetAlreadyCounted: Boolean;
  LNewAnchor: TGraphEditAnchor;
  LSwapAnchor: TGraphEditAnchor;
  LSwapRule: TGraphEditRule;
  LSetSlot: Integer;
  LSetTrials: Int64;
  LOldToNewId: array of Cardinal;
  LRecOrdinal: Integer;
  LMaxSlots: Integer;
  LPairClean: array of Integer;
  LPairSupported: array of Integer;
  LPairIdx: Integer;
  LSetCleanIdx: Integer;
  LRecordCount: Integer;
  LSampleBytes: Int64;
  LAdmitRule: Boolean;
  LUniqueSpans: TDigestSet;
  LJM: Int64;
  LKM: Int64;

  function ResolveCollectionName(const AIdx, AOrdinal: Integer): String;
  begin
    if (Length(ACollectionIds) > 0) and (AIdx >= 0) and
      (AIdx <= High(ACollectionIds)) and (ACollectionIds[AIdx] <> '') then
    begin
      Exit(ACollectionIds[AIdx]);
    end;
    if AUseSources and (AIdx >= 0) and (AIdx <= High(ASources)) and
      (ASources[AIdx].ContentId <> '') then
    begin
      Exit(ASources[AIdx].ContentId);
    end;
    Result := 'rec-' + IntToStr(AOrdinal);
  end;

  procedure CountUniqueRuleSpan(const ASpan: RawByteString);
  begin
    if ASpan = '' then
    begin
      Exit;
    end;
    if LUniqueSpans.InsertIfNew(RecordDigest128(ASpan)) then
    begin
      Inc(AIndex.Stats.UniqueRuleSpanBytes, Length(ASpan));
    end;
  end;

  function ReadRecord(const AIndex: Integer;
    out ARecord: RawByteString): Boolean;
  var
    LSavedPos: Int64;
    LBuffer: TBytes;
    LChunk: array[0..4095] of Byte;
    LRead: Integer;
    LTotal: Integer;
  begin
    ARecord := '';
    if not AUseSources then
    begin
      if (AIndex < 0) or (AIndex > High(ARecords)) then
      begin
        Exit(False);
      end;
      ARecord := ARecords[AIndex];
      Exit(True);
    end;
    if (AIndex < 0) or (AIndex > High(ASources)) or
      (not ASources[AIndex].Selected) or (ASources[AIndex].Stream = nil) then
    begin
      Exit(False);
    end;
    LSavedPos := ASources[AIndex].Stream.Position;
    LBuffer := nil;
    LTotal := 0;
    try
      repeat
        LRead := ASources[AIndex].Stream.Read(LChunk[0],
          Min(Int64(SizeOf(LChunk)), Int64(LOpts.MaxRecordBytes) - LTotal + 1));
        if LRead <= 0 then
        begin
          Break;
        end;
        if LRead > LOpts.MaxRecordBytes - LTotal then
        begin
          Exit(False);
        end;
        SetLength(LBuffer, LTotal + LRead);
        Move(LChunk[0], LBuffer[LTotal], LRead);
        Inc(LTotal, LRead);
      until False;
    finally
      ASources[AIndex].Stream.Position := LSavedPos;
    end;
    if (LTotal <= 0) or (LTotal > LOpts.MaxRecordBytes) then
    begin
      Exit(False);
    end;
    SetString(ARecord, PAnsiChar(@LBuffer[0]), LTotal);
    Result := True;
  end;

  procedure AddRoute(var AAnchor: TGraphEditAnchor; const ACode: Word);
  var
    LI: Integer;
  begin
    for LI := 0 to High(AAnchor.ObservedRoutes) do
    begin
      if AAnchor.ObservedRoutes[LI] = ACode then
      begin
        Exit;
      end;
    end;
    SetLength(AAnchor.ObservedRoutes, Length(AAnchor.ObservedRoutes) + 1);
    AAnchor.ObservedRoutes[High(AAnchor.ObservedRoutes)] := ACode;
  end;

  function CheckOwned(const ASpan: RawByteString;
    out AOwner: Cardinal): Boolean;
  begin
    Result := LOwners.Find(ASpan, AOwner) and (AOwner > 0);
  end;

begin
  Result := False;
  AIndex := Default(TGraphEditIndex);
  LOpts := EffectiveGraphEditOptions(AOptions);
  AIndex.ModelId := AModelId;
  AIndex.Revision := ARevision;
  AIndex.ManifestDigest := AManifestDigest;
  AIndex.Options := LOpts;
  if AUseSources then
  begin
    LRecordCount := Length(ASources);
  end
  else
  begin
    LRecordCount := Length(ARecords);
  end;
  if (AModelId = '') or (ARevision = '') or (Length(AIslands) = 0) or
    (LRecordCount < 3) then
  begin
    Exit;
  end;
  if Length(ACollectionIds) > 0 then
  begin
    if Length(ACollectionIds) <> LRecordCount then
    begin
      Exit;
    end;
    for I := 0 to High(ACollectionIds) do
    begin
      if Trim(ACollectionIds[I]) = '' then
      begin
        Exit;
      end;
    end;
  end;
  LOwners.Init(AIslands);
  if LOwners.Count = 0 then
  begin
    Exit;
  end;

  { Pass 1a: deduplicate records via irreversible 128-bit digests and collect
    bounded prefix/pair frequencies without storing raw records. }
  LSeenRecs.Init(Max(64, Min(MaximumDistinctEditRecords, LRecordCount)));
  FillChar(LFirstFreq, SizeOf(LFirstFreq), 0);
  FillChar(LPairFreq, SizeOf(LPairFreq), 0);
  FillChar(LPairSeen, SizeOf(LPairSeen), 0);
  LPre2.Init(256);
  LPre3.Init(256);
  LPre4.Init(256);
  LRecOrdinal := 0;
  for LRecIdx := 0 to LRecordCount - 1 do
  begin
    if not ReadRecord(LRecIdx, LRec) then
    begin
      Continue;
    end;
    Inc(AIndex.Stats.SourceRecords);
    if (Length(LRec) < 3) or (Length(LRec) > LOpts.MaxRecordBytes) then
    begin
      Continue;
    end;
    LDig := RecordDigest128(LRec);
    if not LSeenRecs.InsertIfNew(LDig) then
    begin
      if LSeenRecs.Overflow then
      begin
        AIndex.Stats.RecordLimitReached := True;
        Exit(False);
      end;
      Continue;
    end;
    Inc(LRecOrdinal);
    Inc(AIndex.Stats.DistinctRecords);
    Inc(LFirstFreq[Byte(LRec[1])]);
    if Length(LRec) >= 2 then
    begin
      LPre2.Touch(Copy(LRec, 1, 2), LRecOrdinal);
    end;
    if Length(LRec) >= 3 then
    begin
      LPre3.Touch(Copy(LRec, 1, 3), LRecOrdinal);
    end;
    if Length(LRec) >= 4 then
    begin
      LPre4.Touch(Copy(LRec, 1, 4), LRecOrdinal);
    end;
    for LP := 2 to Length(LRec) - 2 do
    begin
      LPair := Integer(Byte(LRec[LP])) * 256 + Integer(Byte(LRec[LP + 1]));
      if LPairSeen[LPair] <> LRecOrdinal then
      begin
        LPairSeen[LPair] := LRecOrdinal;
        Inc(LPairFreq[LPair]);
      end;
    end;
  end;
  if AIndex.Stats.DistinctRecords < 3 then
  begin
    Exit;
  end;

  { Pass 1b-rank: rank candidate structural families deterministically by
    (RecordCount desc, Signature asc) before allocating samples so saturated
    MaxAnchors eviction is 100% order-invariant and spends zero scratch on
    pruned families. }
  LFamRanks := nil;
  SetLength(LFamRankHeads, NextPow2(Max(64,
    Min(MaximumDistinctEditRecords, LRecordCount) * 2)));
  FillChar(LFamRankHeads[0], Length(LFamRankHeads) * SizeOf(Integer), 0);
  LSeenRecs.Init(Max(64, Min(MaximumDistinctEditRecords, LRecordCount)));
  for LRecIdx := 0 to LRecordCount - 1 do
  begin
    if not ReadRecord(LRecIdx, LRec) then
    begin
      Continue;
    end;
    if (Length(LRec) < 3) or (Length(LRec) > LOpts.MaxRecordBytes) then
    begin
      Continue;
    end;
    LDig := RecordDigest128(LRec);
    if not LSeenRecs.InsertIfNew(LDig) then
    begin
      Continue;
    end;
    LSig := FamilySignature(LRec, LFirstFreq, LPairFreq, LPre2, LPre3, LPre4);
    if LSig = '' then
    begin
      Continue;
    end;
    LFamRankBucket := Integer(HashRaw64(LSig) and QWord(High(LFamRankHeads)));
    LFamRankSlot := LFamRankHeads[LFamRankBucket] - 1;
    LFound := False;
    while LFamRankSlot >= 0 do
    begin
      if LFamRanks[LFamRankSlot].Signature = LSig then
      begin
        Inc(LFamRanks[LFamRankSlot].RecordCount);
        LFound := True;
        Break;
      end;
      LFamRankSlot := LFamRanks[LFamRankSlot].Next;
    end;
    if not LFound then
    begin
      SetLength(LFamRanks, Length(LFamRanks) + 1);
      LFamRankSlot := High(LFamRanks);
      LFamRanks[LFamRankSlot].Signature := LSig;
      LFamRanks[LFamRankSlot].RecordCount := 1;
      LFamRanks[LFamRankSlot].Next := LFamRankHeads[LFamRankBucket] - 1;
      LFamRankHeads[LFamRankBucket] := LFamRankSlot + 1;
    end;
  end;
  { Only the leading MaxAnchors entries need ordering. Keeping every family
    count is bounded by MaximumDistinctEditRecords and avoids source-order
    bias when more than the former MaxAnchors * 8 candidate window exists. }
  LFamRankKeep := Min(Length(LFamRanks), LOpts.MaxAnchors);
  for I := 0 to LFamRankKeep - 1 do
  begin
    K := I;
    for J := I + 1 to High(LFamRanks) do
    begin
      if (LFamRanks[J].RecordCount > LFamRanks[K].RecordCount) or
        ((LFamRanks[J].RecordCount = LFamRanks[K].RecordCount) and
        (CompareRaw(LFamRanks[J].Signature, LFamRanks[K].Signature) < 0)) then
      begin
        K := J;
      end;
    end;
    if K <> I then
    begin
      LSwapRank := LFamRanks[I];
      LFamRanks[I] := LFamRanks[K];
      LFamRanks[K] := LSwapRank;
    end;
  end;
  if Length(LFamRanks) > LOpts.MaxAnchors then
  begin
    Inc(AIndex.Stats.PrunedAnchors, Length(LFamRanks) - LOpts.MaxAnchors);
    SetLength(LFamRanks, LOpts.MaxAnchors);
  end;

  { Pass 1b: collect bounded deterministic bottom-k min-hash samples (<= 64)
    only for the admitted top-ranked structural families; all temporary
    samples are discarded before LearnGraphEditIndex returns. }
  LFamCount := Length(LFamRanks);
  SetLength(LFamilies, LFamCount);
  SetLength(LFamSamples, LFamCount);
  SetLength(LFamSampleKeys, LFamCount);
  for I := 0 to LFamCount - 1 do
  begin
    LFamilies[I] := Default(TFamilyBuilder);
    LFamilies[I].Signature := LFamRanks[I].Signature;
    LFamSamples[I] := nil;
    LFamSampleKeys[I] := nil;
  end;
  LSampleBytes := 0;
  LSeenRecs.Init(Max(64, Min(MaximumDistinctEditRecords, LRecordCount)));
  for LRecIdx := 0 to LRecordCount - 1 do
  begin
    if not ReadRecord(LRecIdx, LRec) then
    begin
      Continue;
    end;
    if (Length(LRec) < 3) or (Length(LRec) > LOpts.MaxRecordBytes) then
    begin
      Continue;
    end;
    LDig := RecordDigest128(LRec);
    if not LSeenRecs.InsertIfNew(LDig) then
    begin
      Continue;
    end;
    LSig := FamilySignature(LRec, LFirstFreq, LPairFreq, LPre2, LPre3, LPre4);
    if LSig = '' then
    begin
      Continue;
    end;
    LFamIdx := -1;
    for I := 0 to LFamCount - 1 do
    begin
      if LFamilies[I].Signature = LSig then
      begin
        LFamIdx := I;
        Break;
      end;
    end;
    if LFamIdx < 0 then
    begin
      Continue;
    end;
    Inc(LFamilies[LFamIdx].RecordCount);
    if Length(LFamSamples[LFamIdx]) < CMaxSkeletonSample then
    begin
      Inc(LSampleBytes, Length(LRec));
      if LSampleBytes > LOpts.MaxScratchBytes then
      begin
        AIndex.Stats.ScratchLimitReached := True;
        Exit(False);
      end;
      SetLength(LFamSamples[LFamIdx], Length(LFamSamples[LFamIdx]) + 1);
      SetLength(LFamSampleKeys[LFamIdx], Length(LFamSampleKeys[LFamIdx]) + 1);
      LFamSamples[LFamIdx][High(LFamSamples[LFamIdx])] := LRec;
      LFamSampleKeys[LFamIdx][High(LFamSampleKeys[LFamIdx])] := LDig.Hi;
    end
    else
    begin
      LMaxSampleKey := LFamSampleKeys[LFamIdx][0];
      LMaxSamplePos := 0;
      for J := 1 to High(LFamSampleKeys[LFamIdx]) do
      begin
        if LFamSampleKeys[LFamIdx][J] > LMaxSampleKey then
        begin
          LMaxSampleKey := LFamSampleKeys[LFamIdx][J];
          LMaxSamplePos := J;
        end;
      end;
      if LDig.Hi < LMaxSampleKey then
      begin
        Inc(LSampleBytes, Length(LRec) - Length(LFamSamples[LFamIdx][LMaxSamplePos]));
        if LSampleBytes > LOpts.MaxScratchBytes then
        begin
          AIndex.Stats.ScratchLimitReached := True;
          Exit(False);
        end;
        LFamSamples[LFamIdx][LMaxSamplePos] := LRec;
        LFamSampleKeys[LFamIdx][LMaxSamplePos] := LDig.Hi;
      end;
    end;
  end;

  { Extract literal skeletons per family using recursive residual splitting. }
  for I := 0 to LFamCount - 1 do
  begin
    if LFamilies[I].RecordCount < 3 then
    begin
      Continue;
    end;
    ExtractLiteralsForRange(LFamSamples[I], 0, LFamilies[I].Literals);
    LFamSamples[I] := nil;
    LFamSampleKeys[I] := nil;
    if Length(LFamilies[I].Literals) < 2 then
    begin
      Continue;
    end;
    LFamilies[I].Valid := True;
    SetLength(LFamilies[I].GapStats, Length(LFamilies[I].Literals) - 1);
    for J := 0 to High(LFamilies[I].GapStats) do
    begin
      LFamilies[I].GapStats[J] := Default(TFamilyGapStat);
      LFamilies[I].GapStats[J].MinWidth := MaxInt;
      LFamilies[I].GapStats[J].MaxWidth := 0;
      LFamilies[I].GapStats[J].FullSeen.Init(256);
    end;
  end;
  LFamSamples := nil;
  LFamSampleKeys := nil;

  { Pass 1c: stream gap width & byte-variety statistics across all distinct
    records to detect combinatorially factorized fixed-width multi-byte gaps. }
  LSeenRecs.Init(Max(64, Min(MaximumDistinctEditRecords, LRecordCount)));
  for LRecIdx := 0 to LRecordCount - 1 do
  begin
    if not ReadRecord(LRecIdx, LRec) then
    begin
      Continue;
    end;
    if (Length(LRec) < 3) or (Length(LRec) > LOpts.MaxRecordBytes) then
    begin
      Continue;
    end;
    LDig := RecordDigest128(LRec);
    if not LSeenRecs.InsertIfNew(LDig) then
    begin
      Continue;
    end;
    LSig := FamilySignature(LRec, LFirstFreq, LPairFreq, LPre2, LPre3, LPre4);
    for I := 0 to LFamCount - 1 do
    begin
      if (not LFamilies[I].Valid) or (LFamilies[I].Signature <> LSig) then
      begin
        Continue;
      end;
      if not ParseGapsByLiterals(LRec, LFamilies[I].Literals, LGaps) then
      begin
        LFamilies[I].Valid := False;
        Break;
      end;
      for J := 0 to High(LGaps) do
      begin
        if Length(LGaps[J]) < LFamilies[I].GapStats[J].MinWidth then
        begin
          LFamilies[I].GapStats[J].MinWidth := Length(LGaps[J]);
        end;
        if Length(LGaps[J]) > LFamilies[I].GapStats[J].MaxWidth then
        begin
          LFamilies[I].GapStats[J].MaxWidth := Length(LGaps[J]);
        end;
        if (Length(LGaps[J]) >= 2) and (Length(LGaps[J]) <= CMaxSubSplitWidth) then
        begin
          for K := 0 to Length(LGaps[J]) - 1 do
          begin
            LP := Byte(LGaps[J][K + 1]);
            LFamilies[I].GapStats[J].PosMasks[K, LP shr 5] :=
              LFamilies[I].GapStats[J].PosMasks[K, LP shr 5] or
              (Cardinal(1) shl (LP and 31));
          end;
          LGapDig := RecordDigest128(LGaps[J]);
          if LFamilies[I].GapStats[J].FullSeen.InsertIfNew(LGapDig) then
          begin
            Inc(LFamilies[I].GapStats[J].DistinctFull);
          end;
        end;
      end;
      Break;
    end;
  end;

  { Finalize atomic slot schemas and canonical relabeling-invariant anchor IDs. }
  SetLength(LAnchorMap, LFamCount);
  for I := 0 to LFamCount - 1 do
  begin
    LAnchorMap[I] := -1;
    if not LFamilies[I].Valid then
    begin
      Continue;
    end;
    LSlotCount := 0;
    LFamilies[I].Slots := nil;
    for J := 0 to High(LFamilies[I].GapStats) do
    begin
      LCanSplit := False;
      if (LFamilies[I].GapStats[J].MinWidth = LFamilies[I].GapStats[J].MaxWidth) and
        (LFamilies[I].GapStats[J].MinWidth >= 2) and
        (LFamilies[I].GapStats[J].MinWidth <= CMaxSubSplitWidth) then
      begin
        LCanSplit := True;
        LPosDistSum := 1;
        LPosDistProd := 1;
        for K := 0 to LFamilies[I].GapStats[J].MinWidth - 1 do
        begin
          LPosDist := PopCountMask256(LFamilies[I].GapStats[J].PosMasks[K]);
          if LPosDist < 2 then
          begin
            LCanSplit := False;
            Break;
          end;
          Inc(LPosDistSum, LPosDist - 1);
          if LPosDistProd < 10000000 then
          begin
            LPosDistProd := LPosDistProd * Int64(LPosDist);
          end;
        end;
        if LCanSplit and
          ((LFamilies[I].GapStats[J].DistinctFull <= LPosDistSum) or
          (Int64(LFamilies[I].GapStats[J].DistinctFull) * 2 <
          LPosDistProd)) then
        begin
          LCanSplit := False;
        end;
      end;
      if LCanSplit and
        (LSlotCount + LFamilies[I].GapStats[J].MinWidth <= CMaxSlotsPerAnchor) then
      begin
        for K := 0 to LFamilies[I].GapStats[J].MinWidth - 1 do
        begin
          SetLength(LFamilies[I].Slots, LSlotCount + 1);
          LFamilies[I].Slots[LSlotCount].GapIndex := SmallInt(J);
          LFamilies[I].Slots[LSlotCount].SubOffset := SmallInt(K);
          LFamilies[I].Slots[LSlotCount].SubWidth := 1;
          LFamilies[I].Slots[LSlotCount].MinWidth :=
            SmallInt(LFamilies[I].GapStats[J].MinWidth);
          LFamilies[I].Slots[LSlotCount].MaxWidth :=
            SmallInt(LFamilies[I].GapStats[J].MaxWidth);
          Inc(LSlotCount);
        end;
      end
      else if LSlotCount < CMaxSlotsPerAnchor then
      begin
        SetLength(LFamilies[I].Slots, LSlotCount + 1);
        LFamilies[I].Slots[LSlotCount].GapIndex := SmallInt(J);
        LFamilies[I].Slots[LSlotCount].SubOffset := 0;
        LFamilies[I].Slots[LSlotCount].SubWidth := 0;
        LFamilies[I].Slots[LSlotCount].MinWidth :=
          SmallInt(Min(High(SmallInt), LFamilies[I].GapStats[J].MinWidth));
        LFamilies[I].Slots[LSlotCount].MaxWidth :=
          SmallInt(Min(High(SmallInt), LFamilies[I].GapStats[J].MaxWidth));
        Inc(LSlotCount);
      end;
    end;
    if LSlotCount < 2 then
    begin
      LFamilies[I].Valid := False;
      Continue;
    end;
    LNewAnchor := Default(TGraphEditAnchor);
    LNewAnchor.AnchorId := Cardinal(Length(AIndex.Anchors) + 1);
    LNewAnchor.Literals := Copy(LFamilies[I].Literals);
    LNewAnchor.Slots := Copy(LFamilies[I].Slots);
    LNewAnchor.DistinctRecords := LFamilies[I].RecordCount;
    LAnchorMap[I] := Length(AIndex.Anchors);
    SetLength(AIndex.Anchors, Length(AIndex.Anchors) + 1);
    AIndex.Anchors[High(AIndex.Anchors)] := LNewAnchor;
  end;
  if Length(AIndex.Anchors) = 0 then
  begin
    Exit(True);
  end;

  { Canonically sort anchors so IDs are order-invariant across source order. }
  SetLength(LOldToNewId, Length(AIndex.Anchors) + 1);
  for I := 0 to High(AIndex.Anchors) - 1 do
  begin
    for J := I + 1 to High(AIndex.Anchors) do
    begin
      if CompareAnchorOrder(AIndex.Anchors[J], AIndex.Anchors[I]) < 0 then
      begin
        LSwapAnchor := AIndex.Anchors[I];
        AIndex.Anchors[I] := AIndex.Anchors[J];
        AIndex.Anchors[J] := LSwapAnchor;
      end;
    end;
  end;
  for I := 0 to High(AIndex.Anchors) do
  begin
    LOldToNewId[AIndex.Anchors[I].AnchorId] := Cardinal(I + 1);
    AIndex.Anchors[I].AnchorId := Cardinal(I + 1);
  end;
  for I := 0 to LFamCount - 1 do
  begin
    if LAnchorMap[I] >= 0 then
    begin
      LAnchorMap[I] := Integer(LOldToNewId[Cardinal(LAnchorMap[I] + 1)]) - 1;
    end;
  end;

  { Pass 2: stream distinct records once to populate bounded slot-conditioned
    substitution rules, slot-set rules, base alternates, collection provenance,
    and irreversible prompt hashes. ZERO raw records are retained. }
  LRuleAgg.Init(Min(Max(4096, LOpts.MaxRules * 4), 65536));
  LTrialAgg.Init(Min(Max(2048, LOpts.MaxRules * 2), 32768));
  LBaseMap.Init(Min(Max(1024, LOpts.MaxRules), 4096));
  LColMap.Init(Max(64, Min(8192, LRecordCount)));
  LPromptHashes := nil;
  LPromptHashCount := 0;
  LSeenRecs.Init(Max(64, Min(MaximumDistinctEditRecords, LRecordCount)));
  LRecOrdinal := 0;
  for LRecIdx := 0 to LRecordCount - 1 do
  begin
    if not ReadRecord(LRecIdx, LRec) then
    begin
      Continue;
    end;
    if (Length(LRec) < 3) or (Length(LRec) > LOpts.MaxRecordBytes) then
    begin
      Continue;
    end;
    LDig := RecordDigest128(LRec);
    if not LSeenRecs.InsertIfNew(LDig) then
    begin
      Continue;
    end;
    Inc(LRecOrdinal);
    LColName := ResolveCollectionName(LRecIdx, LRecOrdinal);
    LColOrdinal := LColMap.ResolveOrdinal(LColName);
    LSig := FamilySignature(LRec, LFirstFreq, LPairFreq, LPre2, LPre3, LPre4);
    LFamIdx := -1;
    for I := 0 to LFamCount - 1 do
    begin
      if LFamilies[I].Valid and (LFamilies[I].Signature = LSig) and
        (LAnchorMap[I] >= 0) then
      begin
        LFamIdx := LAnchorMap[I];
        Break;
      end;
    end;
    if LFamIdx < 0 then
    begin
      Continue;
    end;
    if not ExtractSlotsFromRecord(LRec, AIndex.Anchors[LFamIdx].Literals,
      AIndex.Anchors[LFamIdx].Slots, LSlotVals) then
    begin
      Continue;
    end;
    LAnchorId := AIndex.Anchors[LFamIdx].AnchorId;
    { Record irreversible prompt hashes for every interior boundary literal. }
    for LBoundaryLit := 1 to High(AIndex.Anchors[LFamIdx].Literals) - 1 do
    begin
      LSlotBefore := 0;
      LSlotAfter := 0;
      for I := 0 to High(AIndex.Anchors[LFamIdx].Slots) do
      begin
        if AIndex.Anchors[LFamIdx].Slots[I].GapIndex < LBoundaryLit then
        begin
          Inc(LSlotBefore);
        end
        else
        begin
          Inc(LSlotAfter);
        end;
      end;
      if (LSlotBefore > 0) and (LSlotAfter > 0) then
      begin
        if LPromptHashCount < LOpts.MaxKnownPrompts then
        begin
          if LPromptHashCount = Length(LPromptHashes) then
          begin
            SetLength(LPromptHashes,
              Min(LOpts.MaxKnownPrompts, Max(64, Length(LPromptHashes) * 2)));
          end;
          LPromptHashes[LPromptHashCount] := ComputePromptHash(LAnchorId,
            Word(LBoundaryLit), LSlotVals, LSlotBefore);
          Inc(LPromptHashCount);
        end
        else
        begin
          Inc(AIndex.Stats.PrunedPrompts);
        end;
      end;
    end;
    { Record owned slot base values and exact + slot-set substitution counts. }
    for LDstIdx := 1 to High(LSlotVals) do
    begin
      if CheckOwned(LSlotVals[LDstIdx], LTgtOwner) then
      begin
        LBaseMap.AddValue(LAnchorId, SmallInt(LDstIdx), LSlotVals[LDstIdx],
          LTgtOwner);
      end;
    end;
    for LSrcIdx := 0 to High(LSlotVals) - 1 do
    begin
      if not CheckOwned(LSlotVals[LSrcIdx], LCondOwner) then
      begin
        Continue;
      end;
      LTrialAgg.AddTrial(LAnchorId, SmallInt(LSrcIdx), -1, LSlotVals[LSrcIdx]);
      LSeenTargets := nil;
      for LDstIdx := LSrcIdx + 1 to High(LSlotVals) do
      begin
        LTrialAgg.AddTrial(LAnchorId, SmallInt(LSrcIdx), SmallInt(LDstIdx),
          LSlotVals[LSrcIdx]);
        if not CheckOwned(LSlotVals[LDstIdx], LTgtOwner) then
        begin
          Continue;
        end;
        LRuleAgg.AddHit(LAnchorId, SmallInt(LSrcIdx), SmallInt(LDstIdx),
          LSlotVals[LSrcIdx], LSlotVals[LDstIdx], LColOrdinal,
          LCondOwner, LTgtOwner, LTrialAgg, LOpts.RetainCompetingRules,
          LOpts.MinSupport);
        { Deduplicate target value per record for slot-set (DstSlot = -1) rule. }
        LTargetAlreadyCounted := False;
        for K := 0 to High(LSeenTargets) do
        begin
          if LSeenTargets[K] = LSlotVals[LDstIdx] then
          begin
            LTargetAlreadyCounted := True;
            Break;
          end;
        end;
        if not LTargetAlreadyCounted then
        begin
          SetLength(LSeenTargets, Length(LSeenTargets) + 1);
          LSeenTargets[High(LSeenTargets)] := LSlotVals[LDstIdx];
          LRuleAgg.AddHit(LAnchorId, SmallInt(LSrcIdx), -1,
            LSlotVals[LSrcIdx], LSlotVals[LDstIdx], LColOrdinal,
            LCondOwner, LTgtOwner, LTrialAgg, LOpts.RetainCompetingRules,
            LOpts.MinSupport);
        end;
      end;
    end;
  end;

  { Pre-count how many distinct conflict-free (and competing supported) rules
    each (Anchor, SrcSlot, DstSlot) pair exhibits so isolated coincidences
    under shuffled responses cannot smuggle rules or routes. }
  LMinCols := LOpts.MinDistinctCollections;
  LMaxSlots := 1;
  for I := 0 to High(AIndex.Anchors) do
  begin
    if Length(AIndex.Anchors[I].Slots) > LMaxSlots then
    begin
      LMaxSlots := Length(AIndex.Anchors[I].Slots);
    end;
  end;
  LPairClean := nil;
  LPairSupported := nil;
  if Length(AIndex.Anchors) > 0 then
  begin
    SetLength(LPairClean,
      Length(AIndex.Anchors) * LMaxSlots * (LMaxSlots + 1));
    SetLength(LPairSupported, Length(LPairClean));
    FillChar(LPairClean[0], Length(LPairClean) * SizeOf(Integer), 0);
    FillChar(LPairSupported[0], Length(LPairSupported) * SizeOf(Integer), 0);
    for I := 0 to LRuleAgg.Count - 1 do
    begin
      LRuleCols := Length(LRuleAgg.Items[I].ColIds);
      if (LRuleAgg.Items[I].CondOwner = 0) or
        (LRuleAgg.Items[I].TargetOwner = 0) or
        (LRuleAgg.Items[I].Support < LOpts.MinSupport) or
        ((LMinCols > 0) and (LRuleCols < LMinCols)) then
      begin
        Continue;
      end;
      LTrials := LTrialAgg.GetTrials(LRuleAgg.Items[I].AnchorId,
        LRuleAgg.Items[I].SrcSlot, LRuleAgg.Items[I].DstSlot,
        LRuleAgg.Items[I].ConditionSpan);
      if LTrials < LRuleAgg.Items[I].Support then
      begin
        LTrials := LRuleAgg.Items[I].Support;
      end;
      LFamIdx := Integer(LRuleAgg.Items[I].AnchorId) - 1;
      if (LFamIdx >= 0) and (LFamIdx <= High(AIndex.Anchors)) and
        (LRuleAgg.Items[I].SrcSlot >= 0) and
        (LRuleAgg.Items[I].SrcSlot < LMaxSlots) and
        (LRuleAgg.Items[I].DstSlot >= -1) and
        (LRuleAgg.Items[I].DstSlot < LMaxSlots) then
      begin
        LPairIdx := ((LFamIdx * LMaxSlots) + LRuleAgg.Items[I].SrcSlot) *
          (LMaxSlots + 1) + (LRuleAgg.Items[I].DstSlot + 1);
        Inc(LPairSupported[LPairIdx]);
        if (LTrials - LRuleAgg.Items[I].Support) = 0 then
        begin
          Inc(LPairClean[LPairIdx]);
        end;
      end;
    end;
  end;

  { Admit verified rules meeting MinSupport, MinDistinctCollections, island
    ownership, and zero-conflict systematicity (or competing alternatives when
    RetainCompetingRules is enabled for downstream joint solvers). }
  LOutRules := nil;
  LRuleCount := 0;
  for I := 0 to LRuleAgg.Count - 1 do
  begin
    LTrials := LTrialAgg.GetTrials(LRuleAgg.Items[I].AnchorId,
      LRuleAgg.Items[I].SrcSlot, LRuleAgg.Items[I].DstSlot,
      LRuleAgg.Items[I].ConditionSpan);
    if LTrials < LRuleAgg.Items[I].Support then
    begin
      LTrials := LRuleAgg.Items[I].Support;
    end;
    LConflict := LTrials - LRuleAgg.Items[I].Support;
    LRuleCols := Length(LRuleAgg.Items[I].ColIds);
    LFamIdx := Integer(LRuleAgg.Items[I].AnchorId) - 1;
    LPairIdx := -1;
    LSetCleanIdx := -1;
    if (LFamIdx >= 0) and (LFamIdx <= High(AIndex.Anchors)) and
      (LRuleAgg.Items[I].SrcSlot >= 0) and
      (LRuleAgg.Items[I].SrcSlot < LMaxSlots) and
      (LRuleAgg.Items[I].DstSlot >= -1) and
      (LRuleAgg.Items[I].DstSlot < LMaxSlots) then
    begin
      LPairIdx := ((LFamIdx * LMaxSlots) + LRuleAgg.Items[I].SrcSlot) *
        (LMaxSlots + 1) + (LRuleAgg.Items[I].DstSlot + 1);
      LSetCleanIdx := ((LFamIdx * LMaxSlots) + LRuleAgg.Items[I].SrcSlot) *
        (LMaxSlots + 1);
    end;
    if (LRuleAgg.Items[I].DstSlot >= 0) and (LRuleAgg.Items[I].Support >= 1) and
      (LFamIdx >= 0) and (LFamIdx <= High(AIndex.Anchors)) then
    begin
      LHasRoute := (LRuleAgg.Items[I].Support >= LOpts.MinSupport) and
        ((LMinCols = 0) or (LRuleCols >= LMinCols)) and
        (LConflict = 0) and (LPairIdx >= 0) and (LPairClean[LPairIdx] >= 2);
      if (not LHasRoute) and (LSetCleanIdx >= 0) and
        (LPairClean[LSetCleanIdx] >= 2) then
      begin
        LSetSlot := LRuleAgg.FindHit(LRuleAgg.Items[I].AnchorId,
          LRuleAgg.Items[I].SrcSlot, -1, LRuleAgg.Items[I].ConditionSpan,
          LRuleAgg.Items[I].TargetSpan);
        if LSetSlot >= 0 then
        begin
          LSetTrials := LTrialAgg.GetTrials(LRuleAgg.Items[LSetSlot].AnchorId,
            LRuleAgg.Items[LSetSlot].SrcSlot, -1,
            LRuleAgg.Items[LSetSlot].ConditionSpan);
          if (LRuleAgg.Items[LSetSlot].Support >= LOpts.MinSupport) and
            ((LMinCols = 0) or
            (Length(LRuleAgg.Items[LSetSlot].ColIds) >= LMinCols)) and
            ((LSetTrials - LRuleAgg.Items[LSetSlot].Support) = 0) then
          begin
            LHasRoute := True;
          end;
        end;
      end;
      if LHasRoute then
      begin
        LRouteCode := (Word(Byte(LRuleAgg.Items[I].SrcSlot)) shl 8) or
          Word(Byte(LRuleAgg.Items[I].DstSlot));
        AddRoute(AIndex.Anchors[LFamIdx], LRouteCode);
      end;
    end;
    if (LRuleAgg.Items[I].Support < LOpts.MinSupport) or
      ((LMinCols > 0) and (LRuleCols < LMinCols)) or (LPairIdx < 0) then
    begin
      Continue;
    end;
    LAdmitRule := (LConflict = 0) and (LPairClean[LPairIdx] >= 2);
    if (not LAdmitRule) and LOpts.RetainCompetingRules and
      (LPairSupported[LPairIdx] >= 2) then
    begin
      LAdmitRule := True;
    end;
    if not LAdmitRule then
    begin
      Continue;
    end;
    if (LRuleAgg.Items[I].CondOwner = 0) or
      (LRuleAgg.Items[I].TargetOwner = 0) then
    begin
      Continue;
    end;
    if LRuleCount = Length(LOutRules) then
    begin
      SetLength(LOutRules, Max(64, Length(LOutRules) * 2));
    end;
    LBaseSpan := '';
    LBaseOwner := 0;
    if LRuleAgg.Items[I].DstSlot >= 0 then
    begin
      LBaseMap.FindAlternate(LRuleAgg.Items[I].AnchorId,
        LRuleAgg.Items[I].DstSlot, LRuleAgg.Items[I].TargetSpan,
        LBaseSpan, LBaseOwner);
    end;
    LOutRules[LRuleCount].AnchorId := LRuleAgg.Items[I].AnchorId;
    LOutRules[LRuleCount].SrcSlot := LRuleAgg.Items[I].SrcSlot;
    LOutRules[LRuleCount].DstSlot := LRuleAgg.Items[I].DstSlot;
    LOutRules[LRuleCount].ConditionSpan := LRuleAgg.Items[I].ConditionSpan;
    LOutRules[LRuleCount].BaseOutputSpan := LBaseSpan;
    LOutRules[LRuleCount].TargetOutputSpan := LRuleAgg.Items[I].TargetSpan;
    LOutRules[LRuleCount].LearnedExtent :=
      Word(Min(High(Word), Length(LRuleAgg.Items[I].TargetSpan)));
    LOutRules[LRuleCount].Support := LRuleAgg.Items[I].Support;
    LOutRules[LRuleCount].Trials := LTrials;
    LOutRules[LRuleCount].Conflict := LConflict;
    LOutRules[LRuleCount].DistinctSources := LRuleAgg.Items[I].Support;
    LOutRules[LRuleCount].DistinctCollections := LRuleCols;
    LOutRules[LRuleCount].SourceMask := LRuleAgg.Items[I].SourceMask;
    LOutRules[LRuleCount].CondOwnerIslandId := LRuleAgg.Items[I].CondOwner;
    LOutRules[LRuleCount].BaseOwnerIslandId := LBaseOwner;
    LOutRules[LRuleCount].TargetOwnerIslandId := LRuleAgg.Items[I].TargetOwner;
    Inc(LRuleCount);
  end;
  SetLength(LOutRules, LRuleCount);
  { Cap admitted rules canonically by (margin desc, support desc, storage
    order asc) so saturated MaxRules truncation is 100% order-invariant. }
  if Length(LOutRules) > LOpts.MaxRules then
  begin
    for I := 0 to LOpts.MaxRules - 1 do
    begin
      K := I;
      for J := I + 1 to High(LOutRules) do
      begin
        LJM := LOutRules[J].Support - LOutRules[J].Conflict;
        LKM := LOutRules[K].Support - LOutRules[K].Conflict;
        if (LJM > LKM) or
          ((LJM = LKM) and (LOutRules[J].Support > LOutRules[K].Support)) or
          ((LJM = LKM) and (LOutRules[J].Support = LOutRules[K].Support) and
          (CompareRulesForStorage(LOutRules[J], LOutRules[K]) < 0)) then
        begin
          K := J;
        end;
      end;
      if K <> I then
      begin
        LSwapRule := LOutRules[I];
        LOutRules[I] := LOutRules[K];
        LOutRules[K] := LSwapRule;
      end;
    end;
    Inc(AIndex.Stats.PrunedRules, Length(LOutRules) - LOpts.MaxRules);
    SetLength(LOutRules, LOpts.MaxRules);
  end;
  SortRulesForStorage(LOutRules);
  SetLength(LPromptHashes, LPromptHashCount);
  SortPromptHashes(LPromptHashes);

  AIndex.Rules := LOutRules;
  AIndex.KnownPromptHashes := LPromptHashes;
  AIndex.Stats.DistinctCollections := LColMap.Count;
  AIndex.Stats.AnchorCount := Length(AIndex.Anchors);
  AIndex.Stats.TemplateCount := Length(AIndex.Anchors);
  AIndex.Stats.RuleCount := Length(AIndex.Rules);
  AIndex.Stats.KnownPromptCount := Length(AIndex.KnownPromptHashes);
  AIndex.Stats.PromptHashBytes :=
    Int64(Length(AIndex.KnownPromptHashes)) * CPromptEntrySize;
  AIndex.Stats.AnchorLiteralBytes := 0;
  for I := 0 to High(AIndex.Anchors) do
  begin
    for J := 0 to High(AIndex.Anchors[I].Literals) do
    begin
      Inc(AIndex.Stats.AnchorLiteralBytes,
        Length(AIndex.Anchors[I].Literals[J]));
    end;
  end;
  AIndex.Stats.RuleSpanBytes := 0;
  AIndex.Stats.UniqueRuleSpanBytes := 0;
  LUniqueSpans.Init(Max(64, Min(65536, Length(AIndex.Rules) * 3)));
  for I := 0 to High(AIndex.Rules) do
  begin
    Inc(AIndex.Stats.RuleSpanBytes,
      Length(AIndex.Rules[I].ConditionSpan) +
      Length(AIndex.Rules[I].BaseOutputSpan) +
      Length(AIndex.Rules[I].TargetOutputSpan));
    CountUniqueRuleSpan(AIndex.Rules[I].ConditionSpan);
    CountUniqueRuleSpan(AIndex.Rules[I].BaseOutputSpan);
    CountUniqueRuleSpan(AIndex.Rules[I].TargetOutputSpan);
  end;
  Inc(AIndex.Stats.PrunedRules, LRuleAgg.Pruned);
  Result := True;
end;

function LearnGraphEditIndex(const AModelId, ARevision, AManifestDigest: String;
  const ARecords: TMuseSpans; const AIslands: TMuseIslands;
  const AOptions: TGraphEditOptions; out AIndex: TGraphEditIndex): Boolean;
var
  LSources: array of TLearningSource;
  LCols: array of String;
begin
  LSources := nil;
  LCols := nil;
  Result := LearnGraphEditIndexCore(AModelId, ARevision, AManifestDigest,
    ARecords, LSources, False, LCols, AIslands, AOptions, AIndex);
end;

function LearnGraphEditIndex(const AModelId, ARevision, AManifestDigest: String;
  const ARecords: TMuseSpans; const ACollectionIds: array of String;
  const AIslands: TMuseIslands; const AOptions: TGraphEditOptions;
  out AIndex: TGraphEditIndex): Boolean;
var
  LSources: array of TLearningSource;
begin
  LSources := nil;
  Result := LearnGraphEditIndexCore(AModelId, ARevision, AManifestDigest,
    ARecords, LSources, False, ACollectionIds, AIslands, AOptions, AIndex);
end;

function LearnGraphEditIndex(const AModelId, ARevision, AManifestDigest: String;
  const ASources: array of TLearningSource; const AIslands: TMuseIslands;
  const AOptions: TGraphEditOptions; out AIndex: TGraphEditIndex): Boolean;
var
  LRecords: TMuseSpans;
  LCols: array of String;
begin
  LRecords := nil;
  LCols := nil;
  Result := LearnGraphEditIndexCore(AModelId, ARevision, AManifestDigest,
    LRecords, ASources, True, LCols, AIslands, AOptions, AIndex);
end;

function LearnGraphEditIndex(const AModelId, ARevision, AManifestDigest: String;
  const ASources: array of TLearningSource;
  const ACollectionIds: array of String; const AIslands: TMuseIslands;
  const AOptions: TGraphEditOptions; out AIndex: TGraphEditIndex): Boolean;
var
  LRecords: TMuseSpans;
begin
  LRecords := nil;
  Result := LearnGraphEditIndexCore(AModelId, ARevision, AManifestDigest,
    LRecords, ASources, True, ACollectionIds, AIslands, AOptions, AIndex);
end;

procedure WriteUInt16(const AStream: TStream; const AValue: Word);
begin
  AStream.WriteBuffer(AValue, SizeOf(AValue));
end;

procedure WriteInt16(const AStream: TStream; const AValue: SmallInt);
begin
  AStream.WriteBuffer(AValue, SizeOf(AValue));
end;

procedure WriteUInt32(const AStream: TStream; const AValue: Cardinal);
begin
  AStream.WriteBuffer(AValue, SizeOf(AValue));
end;

procedure WriteInt64(const AStream: TStream; const AValue: Int64);
begin
  AStream.WriteBuffer(AValue, SizeOf(AValue));
end;

procedure WriteUInt64(const AStream: TStream; const AValue: QWord);
begin
  AStream.WriteBuffer(AValue, SizeOf(AValue));
end;

procedure WriteRawSpan(const AStream: TStream; const ASpan: RawByteString);
var
  LLen: Cardinal;
begin
  LLen := Cardinal(Length(ASpan));
  WriteUInt32(AStream, LLen);
  if LLen > 0 then
  begin
    AStream.WriteBuffer(ASpan[1], LLen);
  end;
end;

procedure WriteUtf8Str(const AStream: TStream; const AStr: String);
var
  LRaw: RawByteString;
begin
  LRaw := RawByteString(AStr);
  WriteRawSpan(AStream, LRaw);
end;

function ReadUInt16Buf(const ABuf: TBytes; var AOff: Integer;
  out AVal: Word): Boolean;
begin
  if AOff + SizeOf(Word) > Length(ABuf) then
  begin
    AVal := 0;
    Exit(False);
  end;
  Move(ABuf[AOff], AVal, SizeOf(Word));
  Inc(AOff, SizeOf(Word));
  Result := True;
end;

function ReadInt16Buf(const ABuf: TBytes; var AOff: Integer;
  out AVal: SmallInt): Boolean;
begin
  if AOff + SizeOf(SmallInt) > Length(ABuf) then
  begin
    AVal := 0;
    Exit(False);
  end;
  Move(ABuf[AOff], AVal, SizeOf(SmallInt));
  Inc(AOff, SizeOf(SmallInt));
  Result := True;
end;

function ReadUInt32Buf(const ABuf: TBytes; var AOff: Integer;
  out AVal: Cardinal): Boolean;
begin
  if AOff + SizeOf(Cardinal) > Length(ABuf) then
  begin
    AVal := 0;
    Exit(False);
  end;
  Move(ABuf[AOff], AVal, SizeOf(Cardinal));
  Inc(AOff, SizeOf(Cardinal));
  Result := True;
end;

function ReadInt64Buf(const ABuf: TBytes; var AOff: Integer;
  out AVal: Int64): Boolean;
begin
  if AOff + SizeOf(Int64) > Length(ABuf) then
  begin
    AVal := 0;
    Exit(False);
  end;
  Move(ABuf[AOff], AVal, SizeOf(Int64));
  Inc(AOff, SizeOf(Int64));
  Result := True;
end;

function ReadUInt64Buf(const ABuf: TBytes; var AOff: Integer;
  out AVal: QWord): Boolean;
begin
  if AOff + SizeOf(QWord) > Length(ABuf) then
  begin
    AVal := 0;
    Exit(False);
  end;
  Move(ABuf[AOff], AVal, SizeOf(QWord));
  Inc(AOff, SizeOf(QWord));
  Result := True;
end;

function ReadRawSpanBuf(const ABuf: TBytes; var AOff: Integer;
  out ASpan: RawByteString): Boolean;
var
  LLen: Cardinal;
begin
  ASpan := '';
  if not ReadUInt32Buf(ABuf, AOff, LLen) then
  begin
    Exit(False);
  end;
  if Int64(AOff) + Int64(LLen) > Int64(Length(ABuf)) then
  begin
    Exit(False);
  end;
  if LLen > 0 then
  begin
    SetString(ASpan, PAnsiChar(@ABuf[AOff]), LLen);
    Inc(AOff, Integer(LLen));
  end;
  Result := True;
end;

function FlushAndSyncFile(const AHandle: THandle): Boolean;
begin
  {$IFDEF WINDOWS}
  Result := FlushFileBuffers(AHandle);
  {$ELSE}
  Result := fpFSync(AHandle) = 0;
  {$ENDIF}
end;

function ReplaceFileAtomic(const ATempPath, ADestPath: String;
  out AError: String): Boolean;
begin
  AError := '';
  {$IFDEF WINDOWS}
  Result := MoveFileExW(PWideChar(UnicodeString(ATempPath)),
    PWideChar(UnicodeString(ADestPath)),
    MOVEFILE_REPLACE_EXISTING or MOVEFILE_WRITE_THROUGH);
  if not Result then
  begin
    AError := 'MoveFileExW failed: ' + SysErrorMessage(GetLastOSError);
  end;
  {$ELSE}
  Result := fpRename(ATempPath, ADestPath) = 0;
  if not Result then
  begin
    AError := 'fpRename failed';
  end;
  {$ENDIF}
end;

class function TGraphEditWriter.WriteIndex(const AIndexPath: String;
  const AIndex: TGraphEditIndex; out AError: String): Boolean;
type
  TBucketMeta = record
    KeyHash: QWord;
    AnchorId: Cardinal;
    SrcSlot: SmallInt;
    DataOffset: Int64;
    DataBytes: Cardinal;
  end;
var
  LDir: String;
  LTempPath: String;
  LGuid: TGUID;
  LMem: TMemoryStream;
  LRuleData: TMemoryStream;
  LBuckets: array of TBucketMeta;
  LStartIdx: Integer;
  LEndIdx: Integer;
  LRuleIdx: Integer;
  LBucketIdx: Integer;
  LAnchorDirPos: Int64;
  LPromptDirPos: Int64;
  LRuleDirPos: Int64;
  LRuleDataPos: Int64;
  LRuleDataBytes: Int64;
  LPageHashPos: Int64;
  LPageHashCount: Cardinal;
  LPageHashBytes: Int64;
  LHeaderPatchPos: Int64;
  LVersion: Cardinal;
  LMinSup: Cardinal;
  LMinCols: Cardinal;
  LCount: Cardinal;
  I: Integer;
  J: Integer;
  LPageIdx: Integer;
  LPageLen: Integer;
  LPageBytes: TBytes;
  LPageDig: TDigest128;
  LPayload: TBytes;
  LShaHex: String;
  LShaRaw: TBytes;
  LFile: TFileStream;
begin
  Result := False;
  AError := '';
  if (AIndexPath = '') or (AIndex.ModelId = '') or (AIndex.Revision = '') then
  begin
    AError := 'Invalid graph edit index metadata or path';
    Exit;
  end;
  LDir := ExtractFileDir(AIndexPath);
  if (LDir <> '') and (not DirectoryExists(LDir)) then
  begin
    if not ForceDirectories(LDir) then
    begin
      AError := 'Cannot create directory: ' + LDir;
      Exit;
    end;
  end;
  LMem := TMemoryStream.Create;
  LRuleData := TMemoryStream.Create;
  try
    { 1. Build grouped rule buckets matching sorted storage order. }
    LBuckets := nil;
    LStartIdx := 0;
    while LStartIdx < Length(AIndex.Rules) do
    begin
      LEndIdx := LStartIdx + 1;
      while (LEndIdx < Length(AIndex.Rules)) and
        (AIndex.Rules[LEndIdx].AnchorId = AIndex.Rules[LStartIdx].AnchorId) and
        (AIndex.Rules[LEndIdx].SrcSlot = AIndex.Rules[LStartIdx].SrcSlot) and
        (AIndex.Rules[LEndIdx].ConditionSpan =
        AIndex.Rules[LStartIdx].ConditionSpan) do
      begin
        Inc(LEndIdx);
      end;
      LBucketIdx := Length(LBuckets);
      SetLength(LBuckets, LBucketIdx + 1);
      LBuckets[LBucketIdx].KeyHash := RuleBucketHash(
        AIndex.Rules[LStartIdx].AnchorId, AIndex.Rules[LStartIdx].SrcSlot,
        AIndex.Rules[LStartIdx].ConditionSpan);
      LBuckets[LBucketIdx].AnchorId := AIndex.Rules[LStartIdx].AnchorId;
      LBuckets[LBucketIdx].SrcSlot := AIndex.Rules[LStartIdx].SrcSlot;
      LBuckets[LBucketIdx].DataOffset := LRuleData.Position;
      WriteUInt32(LRuleData, Cardinal(LEndIdx - LStartIdx));
      for LRuleIdx := LStartIdx to LEndIdx - 1 do
      begin
        WriteUInt32(LRuleData, AIndex.Rules[LRuleIdx].AnchorId);
        WriteInt16(LRuleData, AIndex.Rules[LRuleIdx].SrcSlot);
        WriteInt16(LRuleData, AIndex.Rules[LRuleIdx].DstSlot);
        WriteUInt16(LRuleData, AIndex.Rules[LRuleIdx].LearnedExtent);
        WriteRawSpan(LRuleData, AIndex.Rules[LRuleIdx].ConditionSpan);
        WriteRawSpan(LRuleData, AIndex.Rules[LRuleIdx].BaseOutputSpan);
        WriteRawSpan(LRuleData, AIndex.Rules[LRuleIdx].TargetOutputSpan);
        WriteInt64(LRuleData, AIndex.Rules[LRuleIdx].Support);
        WriteInt64(LRuleData, AIndex.Rules[LRuleIdx].Trials);
        WriteInt64(LRuleData, AIndex.Rules[LRuleIdx].Conflict);
        WriteInt64(LRuleData, AIndex.Rules[LRuleIdx].DistinctSources);
        WriteInt64(LRuleData, AIndex.Rules[LRuleIdx].DistinctCollections);
        WriteUInt64(LRuleData, AIndex.Rules[LRuleIdx].SourceMask);
        WriteUInt32(LRuleData, AIndex.Rules[LRuleIdx].CondOwnerIslandId);
        WriteUInt32(LRuleData, AIndex.Rules[LRuleIdx].BaseOwnerIslandId);
        WriteUInt32(LRuleData, AIndex.Rules[LRuleIdx].TargetOwnerIslandId);
      end;
      LBuckets[LBucketIdx].DataBytes :=
        Cardinal(LRuleData.Position - LBuckets[LBucketIdx].DataOffset);
      LStartIdx := LEndIdx;
    end;

    { 2. Write v2 header + directory placeholders. }
    LMem.WriteBuffer(CIndexMagic[0], SizeOf(CIndexMagic));
    LVersion := GraphEditFormatVersion;
    WriteUInt32(LMem, LVersion);
    LMinSup := Cardinal(Max(2, AIndex.Options.MinSupport));
    WriteUInt32(LMem, LMinSup);
    LMinCols := Cardinal(Max(0, AIndex.Options.MinDistinctCollections));
    WriteUInt32(LMem, LMinCols);
    WriteUtf8Str(LMem, AIndex.ModelId);
    WriteUtf8Str(LMem, AIndex.Revision);
    WriteUtf8Str(LMem, AIndex.ManifestDigest);
    WriteInt64(LMem, AIndex.Stats.SourceRecords);
    WriteInt64(LMem, AIndex.Stats.DistinctRecords);
    WriteInt64(LMem, AIndex.Stats.DistinctCollections);
    WriteUInt32(LMem, Cardinal(Length(AIndex.Anchors)));
    WriteUInt32(LMem, Cardinal(Length(AIndex.Rules)));
    WriteUInt32(LMem, Cardinal(Length(AIndex.KnownPromptHashes)));
    WriteInt64(LMem, AIndex.Stats.PrunedAnchors);
    WriteInt64(LMem, AIndex.Stats.PrunedRules);
    WriteInt64(LMem, AIndex.Stats.PrunedPrompts);
    WriteInt64(LMem, AIndex.Stats.AnchorLiteralBytes);
    WriteInt64(LMem, AIndex.Stats.RuleSpanBytes);
    WriteInt64(LMem, AIndex.Stats.UniqueRuleSpanBytes);
    WriteInt64(LMem, Int64(Length(AIndex.KnownPromptHashes)) *
      CPromptEntrySize);

    LHeaderPatchPos := LMem.Position;
    WriteInt64(LMem, 0); { PageHashBytes }
    WriteInt64(LMem, 0); { AnchorDirOffset }
    WriteInt64(LMem, 0); { PromptDirOffset }
    WriteUInt32(LMem, Cardinal(Length(AIndex.KnownPromptHashes)));
    WriteInt64(LMem, 0); { RuleDirOffset }
    WriteUInt32(LMem, Cardinal(Length(LBuckets)));
    WriteInt64(LMem, 0); { RuleDataOffset }
    WriteInt64(LMem, LRuleData.Size);
    WriteInt64(LMem, 0); { PageHashOffset }
    WriteUInt32(LMem, 0); { PageHashCount }

    { 3. Write compact anchor skeleton table. }
    LAnchorDirPos := LMem.Position;
    WriteUInt32(LMem, Cardinal(Length(AIndex.Anchors)));
    for I := 0 to High(AIndex.Anchors) do
    begin
      WriteUInt32(LMem, AIndex.Anchors[I].AnchorId);
      WriteInt64(LMem, AIndex.Anchors[I].DistinctRecords);
      WriteUInt32(LMem, Cardinal(Length(AIndex.Anchors[I].Literals)));
      for J := 0 to High(AIndex.Anchors[I].Literals) do
      begin
        WriteRawSpan(LMem, AIndex.Anchors[I].Literals[J]);
      end;
      WriteUInt32(LMem, Cardinal(Length(AIndex.Anchors[I].Slots)));
      for J := 0 to High(AIndex.Anchors[I].Slots) do
      begin
        WriteInt16(LMem, AIndex.Anchors[I].Slots[J].GapIndex);
        WriteInt16(LMem, AIndex.Anchors[I].Slots[J].SubOffset);
        WriteInt16(LMem, AIndex.Anchors[I].Slots[J].SubWidth);
        WriteInt16(LMem, AIndex.Anchors[I].Slots[J].MinWidth);
        WriteInt16(LMem, AIndex.Anchors[I].Slots[J].MaxWidth);
      end;
      WriteUInt32(LMem, Cardinal(Length(AIndex.Anchors[I].ObservedRoutes)));
      for J := 0 to High(AIndex.Anchors[I].ObservedRoutes) do
      begin
        WriteUInt16(LMem, AIndex.Anchors[I].ObservedRoutes[J]);
      end;
    end;

    { 4. Write sorted prompt-hash table (fixed 22 B/entry for O(log N) seek). }
    LPromptDirPos := LMem.Position;
    for I := 0 to High(AIndex.KnownPromptHashes) do
    begin
      WriteUInt32(LMem, AIndex.KnownPromptHashes[I].AnchorId);
      WriteUInt16(LMem, AIndex.KnownPromptHashes[I].BoundaryLit);
      WriteUInt64(LMem, AIndex.KnownPromptHashes[I].HashLo);
      WriteUInt64(LMem, AIndex.KnownPromptHashes[I].HashHi);
    end;

    { 5. Write sorted rule-bucket directory (fixed 28 B/entry for O(log N)). }
    LRuleDirPos := LMem.Position;
    LRuleDataPos := LRuleDirPos + Int64(Length(LBuckets)) * CDirEntrySize;
    LRuleDataBytes := LRuleData.Size;
    for I := 0 to High(LBuckets) do
    begin
      WriteUInt64(LMem, LBuckets[I].KeyHash);
      WriteUInt32(LMem, LBuckets[I].AnchorId);
      WriteInt16(LMem, LBuckets[I].SrcSlot);
      WriteUInt16(LMem, 0);
      WriteInt64(LMem, LRuleDataPos + LBuckets[I].DataOffset);
      WriteUInt32(LMem, LBuckets[I].DataBytes);
    end;

    { 6. Append rule payload section. }
    if LRuleData.Size > 0 then
    begin
      LRuleData.Position := 0;
      LMem.CopyFrom(LRuleData, LRuleData.Size);
    end;

    { 7. Patch directory offsets in header BEFORE computing page hashes so
      page 0 digest matches finalized header bytes verbatim. }
    LPageHashPos := LMem.Position;
    LPageHashCount := Cardinal((LPageHashPos + CPageSize - 1) div CPageSize);
    LPageHashBytes := Int64(LPageHashCount) * CPageHashEntrySize;
    LMem.Position := LHeaderPatchPos;
    WriteInt64(LMem, LPageHashBytes);
    WriteInt64(LMem, LAnchorDirPos);
    WriteInt64(LMem, LPromptDirPos);
    LCount := Cardinal(Length(AIndex.KnownPromptHashes));
    WriteUInt32(LMem, LCount);
    WriteInt64(LMem, LRuleDirPos);
    LCount := Cardinal(Length(LBuckets));
    WriteUInt32(LMem, LCount);
    WriteInt64(LMem, LRuleDataPos);
    WriteInt64(LMem, LRuleDataBytes);
    WriteInt64(LMem, LPageHashPos);
    WriteUInt32(LMem, LPageHashCount);

    { 8. Append 128-bit SHA-256 page hashes over [0, LPageHashPos). }
    LMem.Position := LPageHashPos;
    for LPageIdx := 0 to Integer(LPageHashCount) - 1 do
    begin
      LPageLen := Integer(Min(Int64(CPageSize),
        LPageHashPos - Int64(LPageIdx) * CPageSize));
      SetLength(LPageBytes, LPageLen);
      Move(PByte(LMem.Memory)[Int64(LPageIdx) * CPageSize], LPageBytes[0],
        LPageLen);
      LPageDig := DigestFromHex128(ArgoSha256(LPageBytes));
      WriteUInt64(LMem, LPageDig.Lo);
      WriteUInt64(LMem, LPageDig.Hi);
    end;

    { 9. Compute SHA-256 footer over entire payload including page hashes. }
    SetLength(LPayload, LMem.Size);
    LMem.Position := 0;
    LMem.ReadBuffer(LPayload[0], LMem.Size);
    LShaHex := ArgoSha256(LPayload);
    SetLength(LShaRaw, 32);
    for I := 0 to 31 do
    begin
      LShaRaw[I] := (HexNibble(LShaHex[I * 2 + 1]) shl 4) or
        HexNibble(LShaHex[I * 2 + 2]);
    end;
    LMem.Position := LMem.Size;
    LMem.WriteBuffer(LShaRaw[0], Length(LShaRaw));

    { 10. Atomically write temp file + flush + replace target. }
    CreateGUID(LGuid);
    LTempPath := AIndexPath + '.tmp-' +
      StringReplace(StringReplace(GUIDToString(LGuid), '{', '', [rfReplaceAll]),
      '}', '', [rfReplaceAll]);
    LFile := TFileStream.Create(LTempPath, fmCreate or fmShareExclusive);
    try
      LMem.Position := 0;
      LFile.CopyFrom(LMem, LMem.Size);
      if not FlushAndSyncFile(LFile.Handle) then
      begin
        AError := 'Failed to flush temporary graph edit index';
        Exit;
      end;
    finally
      LFile.Free;
    end;
    if not ReplaceFileAtomic(LTempPath, AIndexPath, AError) then
    begin
      SysUtils.DeleteFile(LTempPath);
      Exit;
    end;
    Result := True;
  except
    on LExc: Exception do
    begin
      AError := LExc.Message;
      Result := False;
    end;
  end;
  LRuleData.Free;
  LMem.Free;
end;

{ TGraphEditStore }

constructor TGraphEditStore.Create(const AIndexPath: String;
  const ACachePages: Integer);
begin
  Create(AIndexPath, '', ACachePages);
end;

constructor TGraphEditStore.Create(const AIndexPath,
  AExpectedManifestDigest: String; const ACachePages: Integer);
var
  LHeadBuf: TBytes;
  LAnchorBuf: TBytes;
  LPageHashBuf: TBytes;
  LOff: Integer;
  LMagic: array[0..7] of AnsiChar;
  LVersion: Cardinal;
  LMinSup: Cardinal;
  LMinCols: Cardinal;
  LAnchorCount: Cardinal;
  LRuleCount: Cardinal;
  LPromptCount: Cardinal;
  LAnchorDirPos: Int64;
  LAnchorBytes: Int64;
  LRaw: RawByteString;
  I: Integer;
  J: Integer;
  LLitCount: Cardinal;
  LSlotCount: Cardinal;
  LRouteCount: Cardinal;
  LExpectedPages: Int64;
  LCheckPageOff: Int64;
  LCheckPageLen: Integer;
  LCheckBuf: TBytes;
begin
  inherited Create;
  FPath := AIndexPath;
  FExpectedManifestDigest := LowerCase(Trim(AExpectedManifestDigest));
  FCacheCapacity := Max(8, ACachePages);
  FOpenStatus := gesDamaged;
  FLastError := '';
  FVersion := 0;
  FMinDistinctCollections := 0;
  FPageHashOffset := 0;
  FPageHashCount := 0;
  FPageHashes := nil;
  FStream := nil;
  FUseTick := 0;
  FStats := Default(TGraphEditLearnStats);
  FCumulative := Default(TGraphEditReadStats);
  FLastValidationStats := Default(TGraphEditValidationStats);
  try
    if not FileExists(AIndexPath) then
    begin
      FLastError := 'Graph edit index file does not exist';
      Exit;
    end;
    FStream := TFileStream.Create(AIndexPath, fmOpenRead or fmShareDenyWrite);
    if FStream.Size < 96 then
    begin
      FLastError := 'Graph edit index is truncated';
      Exit;
    end;
    FStats.IndexBytes := FStream.Size;
    SetLength(LHeadBuf, Min(4096, Integer(FStream.Size)));
    FStream.Position := 0;
    if FStream.Read(LHeadBuf[0], Length(LHeadBuf)) <> Length(LHeadBuf) then
    begin
      FLastError := 'Unreadable graph edit index header';
      Exit;
    end;
    LOff := 0;
    Move(LHeadBuf[0], LMagic[0], SizeOf(LMagic));
    Inc(LOff, SizeOf(LMagic));
    if not CompareMem(@LMagic[0], @CIndexMagic[0], SizeOf(LMagic)) then
    begin
      FLastError := 'Invalid graph edit index magic';
      Exit;
    end;
    if (not ReadUInt32Buf(LHeadBuf, LOff, LVersion)) or
      ((LVersion <> GraphEditFormatVersion) and
      (LVersion <> GraphEditFormatVersionV1)) then
    begin
      FOpenStatus := gesIncompatible;
      FLastError := 'Unsupported graph edit index format version';
      Exit;
    end;
    FVersion := LVersion;
    if not ReadUInt32Buf(LHeadBuf, LOff, LMinSup) then
    begin
      FLastError := 'Truncated graph edit header';
      Exit;
    end;
    FMinSupport := Max(2, Integer(LMinSup));
    if FVersion >= GraphEditFormatVersion then
    begin
      if not ReadUInt32Buf(LHeadBuf, LOff, LMinCols) then
      begin
        FLastError := 'Truncated collection provenance threshold';
        Exit;
      end;
      FMinDistinctCollections := Integer(LMinCols);
    end;
    if not ReadRawSpanBuf(LHeadBuf, LOff, LRaw) then
    begin
      FLastError := 'Truncated model id';
      Exit;
    end;
    FModelId := String(LRaw);
    if not ReadRawSpanBuf(LHeadBuf, LOff, LRaw) then
    begin
      FLastError := 'Truncated revision id';
      Exit;
    end;
    FRevision := String(LRaw);
    if not ReadRawSpanBuf(LHeadBuf, LOff, LRaw) then
    begin
      FLastError := 'Truncated manifest digest';
      Exit;
    end;
    FManifestDigest := String(LRaw);
    if (FExpectedManifestDigest <> '') and
      (LowerCase(Trim(FManifestDigest)) <> FExpectedManifestDigest) then
    begin
      FOpenStatus := gesIncompatible;
      FLastError := 'Graph edit index manifest digest mismatch';
      Exit;
    end;
    if (not ReadInt64Buf(LHeadBuf, LOff, FStats.SourceRecords)) or
      (not ReadInt64Buf(LHeadBuf, LOff, FStats.DistinctRecords)) then
    begin
      FLastError := 'Truncated graph edit record stats';
      Exit;
    end;
    if FVersion >= GraphEditFormatVersion then
    begin
      if not ReadInt64Buf(LHeadBuf, LOff, FStats.DistinctCollections) then
      begin
        FLastError := 'Truncated collection stats';
        Exit;
      end;
    end
    else
    begin
      FStats.DistinctCollections := FStats.DistinctRecords;
    end;
    if (not ReadUInt32Buf(LHeadBuf, LOff, LAnchorCount)) or
      (not ReadUInt32Buf(LHeadBuf, LOff, LRuleCount)) or
      (not ReadUInt32Buf(LHeadBuf, LOff, LPromptCount)) or
      (not ReadInt64Buf(LHeadBuf, LOff, FStats.PrunedAnchors)) or
      (not ReadInt64Buf(LHeadBuf, LOff, FStats.PrunedRules)) or
      (not ReadInt64Buf(LHeadBuf, LOff, FStats.PrunedPrompts)) then
    begin
      FLastError := 'Truncated graph edit counts';
      Exit;
    end;
    if FVersion >= GraphEditFormatVersion then
    begin
      if (not ReadInt64Buf(LHeadBuf, LOff, FStats.AnchorLiteralBytes)) or
        (not ReadInt64Buf(LHeadBuf, LOff, FStats.RuleSpanBytes)) or
        (not ReadInt64Buf(LHeadBuf, LOff, FStats.UniqueRuleSpanBytes)) or
        (not ReadInt64Buf(LHeadBuf, LOff, FStats.PromptHashBytes)) or
        (not ReadInt64Buf(LHeadBuf, LOff, FStats.PageHashBytes)) then
      begin
        FLastError := 'Truncated graph edit storage accounting';
        Exit;
      end;
    end
    else
    begin
      FStats.PromptHashBytes := Int64(LPromptCount) * CPromptEntrySize;
    end;
    if (not ReadInt64Buf(LHeadBuf, LOff, LAnchorDirPos)) or
      (not ReadInt64Buf(LHeadBuf, LOff, FPromptDirOffset)) or
      (not ReadUInt32Buf(LHeadBuf, LOff, FPromptDirCount)) or
      (not ReadInt64Buf(LHeadBuf, LOff, FRuleDirOffset)) or
      (not ReadUInt32Buf(LHeadBuf, LOff, FRuleDirCount)) or
      (not ReadInt64Buf(LHeadBuf, LOff, FRuleDataOffset)) or
      (not ReadInt64Buf(LHeadBuf, LOff, FRuleDataBytes)) then
    begin
      FLastError := 'Truncated graph edit directory header';
      Exit;
    end;
    if FVersion >= GraphEditFormatVersion then
    begin
      if (not ReadInt64Buf(LHeadBuf, LOff, FPageHashOffset)) or
        (not ReadUInt32Buf(LHeadBuf, LOff, FPageHashCount)) then
      begin
        FLastError := 'Truncated graph edit page hash directory';
        Exit;
      end;
      LExpectedPages := (FPageHashOffset + CPageSize - 1) div CPageSize;
      if (LAnchorDirPos < LOff) or (FPromptDirOffset < LAnchorDirPos) or
        (FRuleDirOffset < FPromptDirOffset) or
        (FRuleDataOffset < FRuleDirOffset) or
        (FPageHashOffset <> FRuleDataOffset + FRuleDataBytes) or
        (Int64(FPageHashCount) <> LExpectedPages) or
        (FPageHashOffset + Int64(FPageHashCount) * CPageHashEntrySize + 32 <>
        FStream.Size) then
      begin
        FLastError := 'Invalid graph edit v2 directory bounds';
        Exit;
      end;
      SetLength(LPageHashBuf, Integer(FPageHashCount) * CPageHashEntrySize);
      FStream.Position := FPageHashOffset;
      if (Length(LPageHashBuf) > 0) and
        (FStream.Read(LPageHashBuf[0], Length(LPageHashBuf)) <>
        Length(LPageHashBuf)) then
      begin
        FLastError := 'Unreadable graph edit page hash table';
        Exit;
      end;
      SetLength(FPageHashes, FPageHashCount);
      LOff := 0;
      for I := 0 to Integer(FPageHashCount) - 1 do
      begin
        if (not ReadUInt64Buf(LPageHashBuf, LOff, FPageHashes[I].Lo)) or
          (not ReadUInt64Buf(LPageHashBuf, LOff, FPageHashes[I].Hi)) then
        begin
          FLastError := 'Corrupt graph edit page hash table';
          Exit;
        end;
      end;
      { Verify all header + anchor pages immediately so header tampering fails
        closed at open before trusting metadata or skeletons. }
      LCheckPageOff := 0;
      while LCheckPageOff < FPromptDirOffset do
      begin
        LCheckPageLen := Integer(Min(Int64(CPageSize),
          FPageHashOffset - LCheckPageOff));
        SetLength(LCheckBuf, LCheckPageLen);
        FStream.Position := LCheckPageOff;
        if FStream.Read(LCheckBuf[0], LCheckPageLen) <> LCheckPageLen then
        begin
          FLastError := 'Unreadable graph edit header/anchor page';
          Exit;
        end;
        if not VerifyPageBytes(LCheckPageOff, LCheckBuf) then
        begin
          FLastError := 'Graph edit header/anchor page digest mismatch';
          Exit;
        end;
        Inc(LCheckPageOff, CPageSize);
      end;
    end
    else
    begin
      FPageHashOffset := FStream.Size - 32;
      if (LAnchorDirPos < LOff) or (FPromptDirOffset < LAnchorDirPos) or
        (FRuleDirOffset < FPromptDirOffset) or
        (FRuleDataOffset < FRuleDirOffset) or
        (FRuleDataOffset + FRuleDataBytes + 32 > FStream.Size) then
      begin
        FLastError := 'Invalid graph edit directory bounds';
        Exit;
      end;
    end;
    FStats.AnchorCount := Integer(LAnchorCount);
    FStats.TemplateCount := Integer(LAnchorCount);
    FStats.RuleCount := Integer(LRuleCount);
    FStats.KnownPromptCount := Integer(LPromptCount);

    { Read ONLY the compact anchor skeletons at open; prompt hashes and rule
      buckets stay on disk and load on demand via verified paged binary search. }
    LAnchorBytes := FPromptDirOffset - LAnchorDirPos;
    if (LAnchorBytes < 4) or (LAnchorBytes > 4 * 1024 * 1024) then
    begin
      FLastError := 'Invalid anchor table length';
      Exit;
    end;
    SetLength(LAnchorBuf, Integer(LAnchorBytes));
    FStream.Position := LAnchorDirPos;
    if FStream.Read(LAnchorBuf[0], Length(LAnchorBuf)) <> Length(LAnchorBuf) then
    begin
      FLastError := 'Unreadable anchor table';
      Exit;
    end;
    LOff := 0;
    if (not ReadUInt32Buf(LAnchorBuf, LOff, LAnchorCount)) or
      (LAnchorCount > 4096) then
    begin
      FLastError := 'Corrupt anchor count';
      Exit;
    end;
    SetLength(FAnchors, LAnchorCount);
    for I := 0 to Integer(LAnchorCount) - 1 do
    begin
      if (not ReadUInt32Buf(LAnchorBuf, LOff, FAnchors[I].AnchorId)) or
        (not ReadInt64Buf(LAnchorBuf, LOff, FAnchors[I].DistinctRecords)) or
        (not ReadUInt32Buf(LAnchorBuf, LOff, LLitCount)) or
        (LLitCount > CMaxLiteralsPerAnchor) then
      begin
        FLastError := 'Corrupt anchor header';
        Exit;
      end;
      SetLength(FAnchors[I].Literals, LLitCount);
      for J := 0 to Integer(LLitCount) - 1 do
      begin
        if not ReadRawSpanBuf(LAnchorBuf, LOff, FAnchors[I].Literals[J]) then
        begin
          FLastError := 'Corrupt anchor literal';
          Exit;
        end;
      end;
      if (not ReadUInt32Buf(LAnchorBuf, LOff, LSlotCount)) or
        (LSlotCount > CMaxSlotsPerAnchor) then
      begin
        FLastError := 'Corrupt anchor slot count';
        Exit;
      end;
      SetLength(FAnchors[I].Slots, LSlotCount);
      for J := 0 to Integer(LSlotCount) - 1 do
      begin
        if (not ReadInt16Buf(LAnchorBuf, LOff, FAnchors[I].Slots[J].GapIndex)) or
          (not ReadInt16Buf(LAnchorBuf, LOff, FAnchors[I].Slots[J].SubOffset)) or
          (not ReadInt16Buf(LAnchorBuf, LOff, FAnchors[I].Slots[J].SubWidth)) or
          (not ReadInt16Buf(LAnchorBuf, LOff, FAnchors[I].Slots[J].MinWidth)) or
          (not ReadInt16Buf(LAnchorBuf, LOff, FAnchors[I].Slots[J].MaxWidth)) then
        begin
          FLastError := 'Corrupt anchor slot spec';
          Exit;
        end;
      end;
      if (not ReadUInt32Buf(LAnchorBuf, LOff, LRouteCount)) or
        (LRouteCount > 256) then
      begin
        FLastError := 'Corrupt anchor route count';
        Exit;
      end;
      SetLength(FAnchors[I].ObservedRoutes, LRouteCount);
      for J := 0 to Integer(LRouteCount) - 1 do
      begin
        if not ReadUInt16Buf(LAnchorBuf, LOff,
          FAnchors[I].ObservedRoutes[J]) then
        begin
          FLastError := 'Corrupt anchor route entry';
          Exit;
        end;
      end;
    end;
    FOpenStatus := gesReady;
  except
    on LExc: Exception do
    begin
      FOpenStatus := gesDamaged;
      FLastError := LExc.Message;
    end;
  end;
end;

destructor TGraphEditStore.Destroy;
begin
  FStream.Free;
  inherited Destroy;
end;

function TGraphEditStore.FullValidation(out AError: String): Boolean;
var
  LStartMs: QWord;
  LPayload: TBytes;
  LStored: array[0..31] of Byte;
  LComputedHex: String;
  LComputed: array[0..31] of Byte;
  LPageIdx: Integer;
  LPageLen: Integer;
  LPageBuf: TBytes;
  I: Integer;
begin
  Result := False;
  AError := '';
  FLastValidationStats := Default(TGraphEditValidationStats);
  LStartMs := GetTickCount64;
  if (FOpenStatus <> gesReady) or (FStream = nil) then
  begin
    AError := FLastError;
    if AError = '' then
    begin
      AError := 'Graph edit store is not open';
    end;
    FLastValidationStats.WallMs := GetTickCount64 - LStartMs;
    Exit;
  end;
  if FStream.Size < 64 then
  begin
    AError := 'Graph edit index too small for checksum';
    FLastValidationStats.WallMs := GetTickCount64 - LStartMs;
    Exit;
  end;
  try
    SetLength(LPayload, Integer(FStream.Size - 32));
    FStream.Position := 0;
    if (FStream.Read(LPayload[0], Length(LPayload)) <> Length(LPayload)) or
      (FStream.Read(LStored[0], SizeOf(LStored)) <> SizeOf(LStored)) then
    begin
      AError := 'Unreadable graph edit index during full validation';
      FOpenStatus := gesDamaged;
      FLastError := AError;
      FLastValidationStats.WallMs := GetTickCount64 - LStartMs;
      Exit;
    end;
    FLastValidationStats.BytesRead := FStream.Size;
    LComputedHex := ArgoSha256(LPayload);
    for I := 0 to 31 do
    begin
      LComputed[I] := (HexNibble(LComputedHex[I * 2 + 1]) shl 4) or
        HexNibble(LComputedHex[I * 2 + 2]);
    end;
    if not CompareMem(@LStored[0], @LComputed[0], SizeOf(LStored)) then
    begin
      AError := 'Graph edit index SHA-256 integrity mismatch';
      FOpenStatus := gesDamaged;
      FLastError := AError;
      FLastValidationStats.WallMs := GetTickCount64 - LStartMs;
      Exit;
    end;
    if (FVersion >= GraphEditFormatVersion) and (Length(FPageHashes) > 0) then
    begin
      for LPageIdx := 0 to High(FPageHashes) do
      begin
        LPageLen := Integer(Min(Int64(CPageSize),
          FPageHashOffset - Int64(LPageIdx) * CPageSize));
        SetLength(LPageBuf, LPageLen);
        Move(LPayload[Integer(Int64(LPageIdx) * CPageSize)], LPageBuf[0],
          LPageLen);
        if not VerifyPageBytes(Int64(LPageIdx) * CPageSize, LPageBuf) then
        begin
          AError := 'Graph edit index page digest mismatch during validation';
          FOpenStatus := gesDamaged;
          FLastError := AError;
          FLastValidationStats.WallMs := GetTickCount64 - LStartMs;
          Exit;
        end;
        Inc(FLastValidationStats.VerifiedPages);
      end;
    end;
    FLastValidationStats.WallMs := GetTickCount64 - LStartMs;
    FLastValidationStats.Passed := True;
    Result := True;
  except
    on LExc: Exception do
    begin
      AError := LExc.Message;
      FOpenStatus := gesDamaged;
      FLastError := AError;
      FLastValidationStats.WallMs := GetTickCount64 - LStartMs;
    end;
  end;
end;

procedure TGraphEditStore.ClearCache;
begin
  FPageCache := nil;
  FBucketCache := nil;
  FSeenPages := nil;
  FSeenBuckets := nil;
end;

function TGraphEditStore.HasSeenPage(const APageOffset: Int64): Boolean;
var
  I: Integer;
begin
  for I := 0 to High(FSeenPages) do
  begin
    if FSeenPages[I] = APageOffset then
    begin
      Exit(True);
    end;
  end;
  Result := False;
end;

procedure TGraphEditStore.MarkSeenPage(const APageOffset: Int64);
begin
  if HasSeenPage(APageOffset) then
  begin
    Exit;
  end;
  SetLength(FSeenPages, Length(FSeenPages) + 1);
  FSeenPages[High(FSeenPages)] := APageOffset;
end;

function TGraphEditStore.HasSeenBucket(const AKeyHash: QWord): Boolean;
var
  I: Integer;
begin
  for I := 0 to High(FSeenBuckets) do
  begin
    if FSeenBuckets[I] = AKeyHash then
    begin
      Exit(True);
    end;
  end;
  Result := False;
end;

procedure TGraphEditStore.MarkSeenBucket(const AKeyHash: QWord);
begin
  if HasSeenBucket(AKeyHash) then
  begin
    Exit;
  end;
  SetLength(FSeenBuckets, Length(FSeenBuckets) + 1);
  FSeenBuckets[High(FSeenBuckets)] := AKeyHash;
end;

function TGraphEditStore.VerifyPageBytes(const APageOffset: Int64;
  const AData: TBytes): Boolean;
var
  LPageIdx: Int64;
  LCheckLen: Integer;
  LSlice: TBytes;
  LDig: TDigest128;
begin
  if (FVersion < GraphEditFormatVersion) or (Length(FPageHashes) = 0) then
  begin
    Exit(True);
  end;
  if (APageOffset < 0) or ((APageOffset mod CPageSize) <> 0) then
  begin
    Exit(False);
  end;
  LPageIdx := APageOffset div CPageSize;
  if (LPageIdx < 0) or (LPageIdx > High(FPageHashes)) then
  begin
    Exit(False);
  end;
  LCheckLen := Integer(Min(Int64(Length(AData)), FPageHashOffset - APageOffset));
  if LCheckLen <= 0 then
  begin
    Exit(False);
  end;
  if LCheckLen = Length(AData) then
  begin
    LDig := DigestFromHex128(ArgoSha256(AData));
  end
  else
  begin
    SetLength(LSlice, LCheckLen);
    Move(AData[0], LSlice[0], LCheckLen);
    LDig := DigestFromHex128(ArgoSha256(LSlice));
  end;
  Result := (LDig.Lo = FPageHashes[Integer(LPageIdx)].Lo) and
    (LDig.Hi = FPageHashes[Integer(LPageIdx)].Hi);
end;

function TGraphEditStore.ReadPageCached(const APageOffset: Int64;
  var AStats: TGraphEditReadStats; out AOk: Boolean): TBytes;
var
  I: Integer;
  LVictim: Integer;
  LOldest: QWord;
  LCount: Integer;
  LGot: Integer;
  LWasSeen: Boolean;
begin
  Result := nil;
  AOk := False;
  Inc(FUseTick);
  for I := 0 to High(FPageCache) do
  begin
    if FPageCache[I].PageKey = APageOffset then
    begin
      FPageCache[I].LastUse := FUseTick;
      Inc(AStats.CacheHits);
      AOk := True;
      Exit(FPageCache[I].Data);
    end;
  end;
  if (FStream = nil) or (APageOffset < 0) or
    (APageOffset >= FPageHashOffset) then
  begin
    FOpenStatus := gesDamaged;
    FLastError := 'Graph edit page offset out of verified payload bounds';
    Exit;
  end;
  LCount := Integer(Min(Int64(CPageSize), FPageHashOffset - APageOffset));
  SetLength(Result, LCount);
  try
    FStream.Position := APageOffset;
    LGot := FStream.Read(Result[0], LCount);
  except
    on LExc: Exception do
    begin
      Result := nil;
      FOpenStatus := gesDamaged;
      FLastError := 'Unreadable graph edit index page: ' + LExc.Message;
      Exit;
    end;
  end;
  if LGot <> LCount then
  begin
    Result := nil;
    FOpenStatus := gesDamaged;
    FLastError := 'Short read on graph edit index page';
    Exit;
  end;
  if not VerifyPageBytes(APageOffset, Result) then
  begin
    Result := nil;
    FOpenStatus := gesDamaged;
    FLastError := 'Unverified graph edit index page digest mismatch';
    Exit;
  end;
  Inc(AStats.PagesVerified);
  Inc(AStats.IndexPageReads);
  LWasSeen := HasSeenPage(APageOffset);
  if LWasSeen then
  begin
    Inc(AStats.WarmBytesRead, LCount);
  end
  else
  begin
    Inc(AStats.ColdBytesRead, LCount);
    MarkSeenPage(APageOffset);
  end;
  if Length(FPageCache) < FCacheCapacity then
  begin
    LVictim := Length(FPageCache);
    SetLength(FPageCache, LVictim + 1);
  end
  else
  begin
    LVictim := 0;
    LOldest := FPageCache[0].LastUse;
    for I := 1 to High(FPageCache) do
    begin
      if FPageCache[I].LastUse < LOldest then
      begin
        LOldest := FPageCache[I].LastUse;
        LVictim := I;
      end;
    end;
  end;
  FPageCache[LVictim].PageKey := APageOffset;
  FPageCache[LVictim].Data := Result;
  FPageCache[LVictim].LastUse := FUseTick;
  AOk := True;
end;

function TGraphEditStore.ReadRangePaged(const AOffset: Int64;
  const ACount: Integer; var AStats: TGraphEditReadStats;
  out AOk: Boolean): TBytes;
var
  LPos: Int64;
  LDone: Integer;
  LPageOff: Int64;
  LInPage: Integer;
  LTake: Integer;
  LPage: TBytes;
  LPageOk: Boolean;
begin
  Result := nil;
  AOk := False;
  if ACount <= 0 then
  begin
    AOk := True;
    Exit;
  end;
  if (AOffset < 0) or (AOffset + Int64(ACount) > FPageHashOffset) then
  begin
    FOpenStatus := gesDamaged;
    FLastError := 'Graph edit paged read exceeded verified payload bounds';
    Exit;
  end;
  SetLength(Result, ACount);
  LPos := AOffset;
  LDone := 0;
  while LDone < ACount do
  begin
    LPageOff := (LPos div CPageSize) * CPageSize;
    LInPage := Integer(LPos - LPageOff);
    LPage := ReadPageCached(LPageOff, AStats, LPageOk);
    if (not LPageOk) or (LInPage >= Length(LPage)) then
    begin
      Result := nil;
      Exit;
    end;
    LTake := Min(ACount - LDone, Length(LPage) - LInPage);
    Move(LPage[LInPage], Result[LDone], LTake);
    Inc(LDone, LTake);
    Inc(LPos, LTake);
  end;
  AOk := True;
end;

function TGraphEditStore.ReadPromptEntryAt(const AIndex: Cardinal;
  var AStats: TGraphEditReadStats; out AOk: Boolean): TGraphEditPromptHash;
var
  LBuf: TBytes;
  LOff: Integer;
begin
  Result := Default(TGraphEditPromptHash);
  AOk := False;
  LBuf := ReadRangePaged(FPromptDirOffset + Int64(AIndex) * CPromptEntrySize,
    CPromptEntrySize, AStats, AOk);
  if (not AOk) or (Length(LBuf) <> CPromptEntrySize) then
  begin
    AOk := False;
    Exit;
  end;
  LOff := 0;
  AOk := ReadUInt32Buf(LBuf, LOff, Result.AnchorId) and
    ReadUInt16Buf(LBuf, LOff, Result.BoundaryLit) and
    ReadUInt64Buf(LBuf, LOff, Result.HashLo) and
    ReadUInt64Buf(LBuf, LOff, Result.HashHi);
end;

function TGraphEditStore.PromptExistsOnDisk(const AHash: TGraphEditPromptHash;
  var AStats: TGraphEditReadStats; out AOk: Boolean): Boolean;
var
  LLo: Int64;
  LHi: Int64;
  LMid: Int64;
  LEntry: TGraphEditPromptHash;
  LCmp: Integer;
begin
  Result := False;
  AOk := True;
  if FPromptDirCount = 0 then
  begin
    Exit;
  end;
  LLo := 0;
  LHi := Int64(FPromptDirCount) - 1;
  while LLo <= LHi do
  begin
    LMid := LLo + (LHi - LLo) div 2;
    LEntry := ReadPromptEntryAt(Cardinal(LMid), AStats, AOk);
    if not AOk then
    begin
      Exit(False);
    end;
    LCmp := ComparePromptHash(LEntry, AHash);
    if LCmp = 0 then
    begin
      Exit(True);
    end;
    if LCmp < 0 then
    begin
      LLo := LMid + 1;
    end
    else
    begin
      LHi := LMid - 1;
    end;
  end;
end;

function TGraphEditStore.ReadDirEntryAt(const AIndex: Cardinal;
  var AStats: TGraphEditReadStats; out AOk: Boolean): TRuleDirEntry;
var
  LBuf: TBytes;
  LOff: Integer;
begin
  Result := Default(TRuleDirEntry);
  AOk := False;
  LBuf := ReadRangePaged(FRuleDirOffset + Int64(AIndex) * CDirEntrySize,
    CDirEntrySize, AStats, AOk);
  if (not AOk) or (Length(LBuf) <> CDirEntrySize) then
  begin
    AOk := False;
    Exit;
  end;
  LOff := 0;
  AOk := ReadUInt64Buf(LBuf, LOff, Result.KeyHash) and
    ReadUInt32Buf(LBuf, LOff, Result.AnchorId) and
    ReadInt16Buf(LBuf, LOff, Result.SrcSlot) and
    ReadUInt16Buf(LBuf, LOff, Result.Reserved) and
    ReadInt64Buf(LBuf, LOff, Result.DataOffset) and
    ReadUInt32Buf(LBuf, LOff, Result.DataBytes);
end;

function TGraphEditStore.LoadRuleBucket(const AAnchorId: Cardinal;
  const ASrcSlot: SmallInt; const ACondition: RawByteString;
  var AStats: TGraphEditReadStats; out AOk: Boolean): TGraphEditRules;
var
  I: Integer;
  LKeyHash: QWord;
  LLo: Int64;
  LHi: Int64;
  LMid: Int64;
  LFirst: Int64;
  LEntry: TRuleDirEntry;
  LBuf: TBytes;
  LOff: Integer;
  LCount: Cardinal;
  LRule: TGraphEditRule;
  LMatched: TGraphEditRules;
  LVictim: Integer;
  LOldest: QWord;
  LRuleOk: Boolean;
begin
  Result := nil;
  AOk := True;
  Inc(FUseTick);
  for I := 0 to High(FBucketCache) do
  begin
    if (FBucketCache[I].AnchorId = AAnchorId) and
      (FBucketCache[I].SrcSlot = ASrcSlot) and
      (FBucketCache[I].ConditionSpan = ACondition) then
    begin
      FBucketCache[I].LastUse := FUseTick;
      Inc(AStats.CacheHits);
      Exit(FBucketCache[I].Rules);
    end;
  end;
  if (FRuleDirCount = 0) or (FStream = nil) then
  begin
    Exit;
  end;
  LKeyHash := RuleBucketHash(AAnchorId, ASrcSlot, ACondition);
  { Binary search lower bound of LKeyHash in sorted rule directory on disk. }
  LLo := 0;
  LHi := Int64(FRuleDirCount);
  while LLo < LHi do
  begin
    LMid := LLo + (LHi - LLo) div 2;
    LEntry := ReadDirEntryAt(Cardinal(LMid), AStats, AOk);
    if not AOk then
    begin
      Exit(nil);
    end;
    if LEntry.KeyHash < LKeyHash then
    begin
      LLo := LMid + 1;
    end
    else
    begin
      LHi := LMid;
    end;
  end;
  LMatched := nil;
  LFirst := LLo;
  while LFirst < Int64(FRuleDirCount) do
  begin
    LEntry := ReadDirEntryAt(Cardinal(LFirst), AStats, AOk);
    if not AOk then
    begin
      Exit(nil);
    end;
    if LEntry.KeyHash <> LKeyHash then
    begin
      Break;
    end;
    if (LEntry.AnchorId = AAnchorId) and (LEntry.SrcSlot = ASrcSlot) and
      (LEntry.DataBytes > 0) then
    begin
      if (LEntry.DataOffset < FRuleDataOffset) or
        (LEntry.DataOffset + Int64(LEntry.DataBytes) > FPageHashOffset) then
      begin
        AOk := False;
        FOpenStatus := gesDamaged;
        FLastError := 'Rule bucket offset exceeded verified bounds';
        Exit(nil);
      end;
      LBuf := ReadRangePaged(LEntry.DataOffset, Integer(LEntry.DataBytes),
        AStats, AOk);
      if not AOk then
      begin
        Exit(nil);
      end;
      Inc(AStats.RuleReads);
      MarkSeenBucket(LKeyHash);
      LOff := 0;
      if not ReadUInt32Buf(LBuf, LOff, LCount) then
      begin
        AOk := False;
        FOpenStatus := gesDamaged;
        FLastError := 'Corrupt rule bucket count';
        Exit(nil);
      end;
      for I := 0 to Integer(LCount) - 1 do
      begin
        LRule := Default(TGraphEditRule);
        LRuleOk := ReadUInt32Buf(LBuf, LOff, LRule.AnchorId) and
          ReadInt16Buf(LBuf, LOff, LRule.SrcSlot) and
          ReadInt16Buf(LBuf, LOff, LRule.DstSlot) and
          ReadUInt16Buf(LBuf, LOff, LRule.LearnedExtent) and
          ReadRawSpanBuf(LBuf, LOff, LRule.ConditionSpan) and
          ReadRawSpanBuf(LBuf, LOff, LRule.BaseOutputSpan) and
          ReadRawSpanBuf(LBuf, LOff, LRule.TargetOutputSpan) and
          ReadInt64Buf(LBuf, LOff, LRule.Support) and
          ReadInt64Buf(LBuf, LOff, LRule.Trials) and
          ReadInt64Buf(LBuf, LOff, LRule.Conflict) and
          ReadInt64Buf(LBuf, LOff, LRule.DistinctSources);
        if LRuleOk and (FVersion >= GraphEditFormatVersion) then
        begin
          LRuleOk := ReadInt64Buf(LBuf, LOff, LRule.DistinctCollections);
        end
        else if LRuleOk then
        begin
          LRule.DistinctCollections := LRule.DistinctSources;
        end;
        if LRuleOk then
        begin
          LRuleOk := ReadUInt64Buf(LBuf, LOff, LRule.SourceMask) and
            ReadUInt32Buf(LBuf, LOff, LRule.CondOwnerIslandId) and
            ReadUInt32Buf(LBuf, LOff, LRule.BaseOwnerIslandId) and
            ReadUInt32Buf(LBuf, LOff, LRule.TargetOwnerIslandId);
        end;
        if not LRuleOk then
        begin
          AOk := False;
          FOpenStatus := gesDamaged;
          FLastError := 'Corrupt rule payload entry';
          Exit(nil);
        end;
        if (LRule.AnchorId = AAnchorId) and (LRule.SrcSlot = ASrcSlot) and
          (LRule.ConditionSpan = ACondition) then
        begin
          SetLength(LMatched, Length(LMatched) + 1);
          LMatched[High(LMatched)] := LRule;
        end;
      end;
    end;
    Inc(LFirst);
  end;
  if Length(FBucketCache) < FCacheCapacity then
  begin
    LVictim := Length(FBucketCache);
    SetLength(FBucketCache, LVictim + 1);
  end
  else
  begin
    LVictim := 0;
    LOldest := FBucketCache[0].LastUse;
    for I := 1 to High(FBucketCache) do
    begin
      if FBucketCache[I].LastUse < LOldest then
      begin
        LOldest := FBucketCache[I].LastUse;
        LVictim := I;
      end;
    end;
  end;
  FBucketCache[LVictim].AnchorId := AAnchorId;
  FBucketCache[LVictim].SrcSlot := ASrcSlot;
  FBucketCache[LVictim].ConditionSpan := ACondition;
  FBucketCache[LVictim].Rules := LMatched;
  FBucketCache[LVictim].LastUse := FUseTick;
  Result := LMatched;
end;

procedure TGraphEditStore.AccumulateStats(const ADelta: TGraphEditReadStats);
begin
  Inc(FCumulative.ColdBytesRead, ADelta.ColdBytesRead);
  Inc(FCumulative.WarmBytesRead, ADelta.WarmBytesRead);
  Inc(FCumulative.IndexPageReads, ADelta.IndexPageReads);
  Inc(FCumulative.RuleReads, ADelta.RuleReads);
  Inc(FCumulative.CacheHits, ADelta.CacheHits);
  Inc(FCumulative.PagesVerified, ADelta.PagesVerified);
  Inc(FCumulative.ActiveIslands, ADelta.ActiveIslands);
end;

function RuleIsMasked(const ARule: TGraphEditRule;
  const AMask: TGraphEditMask): Boolean;
begin
  if (AMask.AnchorId = 0) and (AMask.SrcSlot < 0) and (AMask.DstSlot < -1) and
    (AMask.ConditionSpan = '') and (AMask.TargetSpan = '') and
    (AMask.CondOwnerIslandId = 0) and (AMask.TargetOwnerIslandId = 0) then
  begin
    Exit(False);
  end;
  if (AMask.AnchorId <> 0) and (AMask.AnchorId <> ARule.AnchorId) then
  begin
    Exit(False);
  end;
  if (AMask.SrcSlot >= 0) and (AMask.SrcSlot <> ARule.SrcSlot) then
  begin
    Exit(False);
  end;
  if (AMask.DstSlot >= -1) and (AMask.DstSlot <> ARule.DstSlot) then
  begin
    Exit(False);
  end;
  if (AMask.ConditionSpan <> '') and
    (AMask.ConditionSpan <> ARule.ConditionSpan) then
  begin
    Exit(False);
  end;
  if (AMask.TargetSpan <> '') and
    (AMask.TargetSpan <> ARule.TargetOutputSpan) then
  begin
    Exit(False);
  end;
  if (AMask.CondOwnerIslandId <> 0) and
    (AMask.CondOwnerIslandId <> ARule.CondOwnerIslandId) then
  begin
    Exit(False);
  end;
  if (AMask.TargetOwnerIslandId <> 0) and
    (AMask.TargetOwnerIslandId <> ARule.TargetOwnerIslandId) then
  begin
    Exit(False);
  end;
  Result := True;
end;

function HasObservedRoute(const AAnchor: TGraphEditAnchor;
  const ASrcSlot, ADstSlot: SmallInt): Boolean;
var
  LCode: Word;
  I: Integer;
begin
  LCode := (Word(Byte(ASrcSlot)) shl 8) or Word(Byte(ADstSlot));
  for I := 0 to High(AAnchor.ObservedRoutes) do
  begin
    if AAnchor.ObservedRoutes[I] = LCode then
    begin
      Exit(True);
    end;
  end;
  Result := False;
end;

function MatchPromptToAnchor(const AAnchor: TGraphEditAnchor;
  const APrompt: RawByteString; out ABoundaryLit: Integer;
  out ABoundaryPrefixLen: Integer; out APromptSlots: TMuseSpans;
  out AFirstOutSlot: Integer): Boolean;
var
  LB: Integer;
  LP: Integer;
  LMaxP: Integer;
  LLitPrefix: RawByteString;
  LPromptLits: TMuseSpans;
  LGaps: TMuseSpans;
  LSlotsBefore: Integer;
  LSlotsAfter: Integer;
  I: Integer;
  LSlotOk: Boolean;
  LGap: RawByteString;
begin
  Result := False;
  ABoundaryLit := -1;
  ABoundaryPrefixLen := 0;
  APromptSlots := nil;
  AFirstOutSlot := 0;
  if (Length(AAnchor.Literals) < 2) or (Length(APrompt) = 0) then
  begin
    Exit;
  end;
  if (Length(AAnchor.Literals[0]) > 0) and
    ((Length(APrompt) < Length(AAnchor.Literals[0])) or
    (not CompareMem(@APrompt[1], @AAnchor.Literals[0][1],
    Length(AAnchor.Literals[0])))) then
  begin
    Exit;
  end;
  for LB := 1 to High(AAnchor.Literals) - 1 do
  begin
    LSlotsBefore := 0;
    LSlotsAfter := 0;
    for I := 0 to High(AAnchor.Slots) do
    begin
      if AAnchor.Slots[I].GapIndex < LB then
      begin
        Inc(LSlotsBefore);
      end
      else
      begin
        Inc(LSlotsAfter);
      end;
    end;
    if (LSlotsBefore = 0) or (LSlotsAfter = 0) then
    begin
      Continue;
    end;
    LMaxP := Min(Length(AAnchor.Literals[LB]), Length(APrompt));
    for LP := LMaxP downto 1 do
    begin
      LLitPrefix := Copy(AAnchor.Literals[LB], 1, LP);
      if not CompareMem(@APrompt[Length(APrompt) - LP + 1],
        @LLitPrefix[1], LP) then
      begin
        Continue;
      end;
      SetLength(LPromptLits, LB + 1);
      for I := 0 to LB - 1 do
      begin
        LPromptLits[I] := AAnchor.Literals[I];
      end;
      LPromptLits[LB] := LLitPrefix;
      if not ParseGapsByLiterals(APrompt, LPromptLits, LGaps) then
      begin
        Continue;
      end;
      SetLength(APromptSlots, LSlotsBefore);
      LSlotOk := True;
      for I := 0 to LSlotsBefore - 1 do
      begin
        LGap := LGaps[AAnchor.Slots[I].GapIndex];
        if AAnchor.Slots[I].SubWidth > 0 then
        begin
          if (Length(LGap) <> AAnchor.Slots[I].MinWidth) or
            (AAnchor.Slots[I].SubOffset + AAnchor.Slots[I].SubWidth >
            Length(LGap)) then
          begin
            LSlotOk := False;
            Break;
          end;
          APromptSlots[I] := Copy(LGap, AAnchor.Slots[I].SubOffset + 1,
            AAnchor.Slots[I].SubWidth);
        end
        else
        begin
          if LGap = '' then
          begin
            LSlotOk := False;
            Break;
          end;
          APromptSlots[I] := LGap;
        end;
      end;
      if LSlotOk then
      begin
        ABoundaryLit := LB;
        ABoundaryPrefixLen := LP;
        AFirstOutSlot := LSlotsBefore;
        Exit(True);
      end;
    end;
  end;
end;

function VerifyOwnedInReader(const AReader: TMuseReader;
  const ASpan: RawByteString; const AExpectedIsland: Cardinal;
  var AActiveIds: array of Cardinal; var AActiveCount: Integer): Boolean;
var
  LId: Cardinal;
  LIsland: TMuseIsland;
  LS: RawByteString;
  I: Integer;
  LFound: Boolean;
begin
  Result := False;
  if (AReader = nil) or (ASpan = '') or (AExpectedIsland = 0) then
  begin
    Exit;
  end;
  if (AReader.FindSpan(ASpan, LId) <> rsReady) or (LId <> AExpectedIsland) then
  begin
    Exit;
  end;
  if (AReader.ReadIsland(LId, LIsland) <> rsReady) or (LIsland.Id <> LId) then
  begin
    Exit;
  end;
  LFound := False;
  for LS in LIsland.Spans do
  begin
    if LS = ASpan then
    begin
      LFound := True;
      Break;
    end;
  end;
  if not LFound then
  begin
    Exit;
  end;
  for I := 0 to AActiveCount - 1 do
  begin
    if AActiveIds[I] = LId then
    begin
      Exit(True);
    end;
  end;
  if AActiveCount <= High(AActiveIds) then
  begin
    AActiveIds[AActiveCount] := LId;
    Inc(AActiveCount);
  end;
  Result := True;
end;

function TGraphEditStore.Propose(const AReader: TMuseReader;
  const APrompt: RawByteString; const AMask: TGraphEditMask;
  out AProposal: TGraphEditProposal): TGraphEditStatus;
var
  LStats: TGraphEditReadStats;
  LActiveIds: array[0..127] of Cardinal;
  LActiveCount: Integer;
  LAnchorIdx: Integer;
  LAnchor: TGraphEditAnchor;
  LBoundaryLit: Integer;
  LBoundaryPref: Integer;
  LPromptSlots: TMuseSpans;
  LFirstOutSlot: Integer;
  LPromptHash: TGraphEditPromptHash;
  LOutCount: Integer;
  LBuckets: array of TGraphEditRules;
  LSrcIdx: Integer;
  LDstIdx: Integer;
  LOutPos: Integer;
  LRule: TGraphEditRule;
  LFilled: array of Boolean;
  LChosen: array of TGraphEditRule;
  LUsedSet: array of Boolean;
  LSrcUsedExact: array of Boolean;
  LBestMargin: Int64;
  LBestSup: Int64;
  LMargin: Int64;
  LHasBest: Boolean;
  LTiedDisagree: Boolean;
  LAllFilled: Boolean;
  LOutput: RawByteString;
  LSites: TGraphEditSiteProposals;
  LGapIdx: Integer;
  LPrevGap: Integer;
  LBestProposal: TGraphEditProposal;
  LHasProposal: Boolean;
  LAmbiguousAcrossAnchors: Boolean;
  LTotalMargin: Int64;
  LBestTotalMargin: Int64;
  LOpenRouteCount: Integer;
  LOthOutPos: Integer;
  LReadOk: Boolean;
  LSeenPrompt: Boolean;
  I: Integer;
begin
  AProposal := Default(TGraphEditProposal);
  LStats := Default(TGraphEditReadStats);
  LActiveCount := 0;
  if (FOpenStatus <> gesReady) or (FStream = nil) then
  begin
    AProposal.Status := FOpenStatus;
    Exit(FOpenStatus);
  end;
  if (FExpectedManifestDigest <> '') and
    (LowerCase(Trim(FManifestDigest)) <> FExpectedManifestDigest) then
  begin
    AProposal.Status := gesIncompatible;
    Exit(gesIncompatible);
  end;
  if (AReader = nil) or (AReader.ModelId <> FModelId) or
    (AReader.Revision <> FRevision) then
  begin
    AProposal.Status := gesIncompatible;
    Exit(gesIncompatible);
  end;
  LHasProposal := False;
  LAmbiguousAcrossAnchors := False;
  LBestTotalMargin := -1;
  LBestProposal := Default(TGraphEditProposal);

  for LAnchorIdx := 0 to High(FAnchors) do
  begin
    LAnchor := FAnchors[LAnchorIdx];
    if not MatchPromptToAnchor(LAnchor, APrompt, LBoundaryLit, LBoundaryPref,
      LPromptSlots, LFirstOutSlot) then
    begin
      Continue;
    end;
    { Check irreversible prompt-hash table on disk: unchanged/seen prompts must
      return gesUnchanged with zero false edit additions; unreadable or
      unverified pages must fail closed with gesDamaged. }
    LPromptHash := ComputePromptHash(LAnchor.AnchorId, Word(LBoundaryLit),
      LPromptSlots, LFirstOutSlot);
    LSeenPrompt := PromptExistsOnDisk(LPromptHash, LStats, LReadOk);
    if not LReadOk then
    begin
      LStats.ActiveIslands := LActiveCount;
      AccumulateStats(LStats);
      AProposal.Status := gesDamaged;
      AProposal.ReadStats := LStats;
      Exit(gesDamaged);
    end;
    if LSeenPrompt then
    begin
      LStats.ActiveIslands := LActiveCount;
      AccumulateStats(LStats);
      AProposal.Status := gesUnchanged;
      AProposal.ModelId := FModelId;
      AProposal.Revision := FRevision;
      AProposal.AnchorId := LAnchor.AnchorId;
      AProposal.ReadStats := LStats;
      Exit(gesUnchanged);
    end;
    { Absence from an incomplete table cannot establish novelty. }
    if FStats.PrunedPrompts > 0 then
    begin
      AccumulateStats(LStats);
      AProposal.Status := gesLimit;
      AProposal.ReadStats := LStats;
      Exit(gesLimit);
    end;
    LOutCount := Length(LAnchor.Slots) - LFirstOutSlot;
    if LOutCount <= 0 then
    begin
      Continue;
    end;
    { Load ONLY matching rule buckets for active prompt slots on demand. }
    SetLength(LBuckets, LFirstOutSlot);
    for LSrcIdx := 0 to LFirstOutSlot - 1 do
    begin
      LBuckets[LSrcIdx] := LoadRuleBucket(LAnchor.AnchorId, SmallInt(LSrcIdx),
        LPromptSlots[LSrcIdx], LStats, LReadOk);
      if not LReadOk then
      begin
        LStats.ActiveIslands := LActiveCount;
        AccumulateStats(LStats);
        AProposal.Status := gesDamaged;
        AProposal.ReadStats := LStats;
        Exit(gesDamaged);
      end;
    end;
    SetLength(LFilled, LOutCount);
    SetLength(LChosen, LOutCount);
    SetLength(LUsedSet, LOutCount);
    SetLength(LSrcUsedExact, LFirstOutSlot);
    FillChar(LFilled[0], LOutCount * SizeOf(Boolean), 0);
    FillChar(LUsedSet[0], LOutCount * SizeOf(Boolean), 0);
    FillChar(LSrcUsedExact[0], LFirstOutSlot * SizeOf(Boolean), 0);
    LTiedDisagree := False;

    { Pass A: exact slot-to-slot rules. }
    for LOutPos := 0 to LOutCount - 1 do
    begin
      LDstIdx := LFirstOutSlot + LOutPos;
      LHasBest := False;
      LBestMargin := -1;
      LBestSup := -1;
      for LSrcIdx := 0 to LFirstOutSlot - 1 do
      begin
        for LRule in LBuckets[LSrcIdx] do
        begin
          if (LRule.DstSlot <> LDstIdx) or RuleIsMasked(LRule, AMask) then
          begin
            Continue;
          end;
          if (LRule.Support < FMinSupport) or (LRule.Conflict > 0) or
            ((FMinDistinctCollections > 0) and
            (LRule.DistinctCollections < FMinDistinctCollections)) then
          begin
            Continue;
          end;
          if (not VerifyOwnedInReader(AReader, LRule.ConditionSpan,
            LRule.CondOwnerIslandId, LActiveIds, LActiveCount)) or
            (not VerifyOwnedInReader(AReader, LRule.TargetOutputSpan,
            LRule.TargetOwnerIslandId, LActiveIds, LActiveCount)) then
          begin
            Continue;
          end;
          LMargin := LRule.Support - LRule.Conflict;
          if (not LHasBest) or (LMargin > LBestMargin) or
            ((LMargin = LBestMargin) and (LRule.Support > LBestSup)) then
          begin
            LHasBest := True;
            LBestMargin := LMargin;
            LBestSup := LRule.Support;
            LChosen[LOutPos] := LRule;
            LTiedDisagree := False;
          end
          else if (LMargin = LBestMargin) and (LRule.Support = LBestSup) and
            (LRule.TargetOutputSpan <> LChosen[LOutPos].TargetOutputSpan) then
          begin
            LTiedDisagree := True;
          end;
        end;
      end;
      if LTiedDisagree then
      begin
        LStats.ActiveIslands := LActiveCount;
        AccumulateStats(LStats);
        AProposal.Status := gesAmbiguous;
        AProposal.ReadStats := LStats;
        Exit(gesAmbiguous);
      end;
      if LHasBest then
      begin
        LFilled[LOutPos] := True;
        LUsedSet[LOutPos] := False;
        if (LChosen[LOutPos].SrcSlot >= 0) and
          (LChosen[LOutPos].SrcSlot < LFirstOutSlot) then
        begin
          LSrcUsedExact[LChosen[LOutPos].SrcSlot] := True;
        end;
      end;
    end;

    { Pass B: slot-set rules for row-dependent reordered slots where another
      input slot fixed the layout and an unused input slot has an observed
      route to the remaining unfilled output slot. }
    for LOutPos := 0 to LOutCount - 1 do
    begin
      if LFilled[LOutPos] then
      begin
        Continue;
      end;
      LDstIdx := LFirstOutSlot + LOutPos;
      LHasBest := False;
      LBestMargin := -1;
      LBestSup := -1;
      for LSrcIdx := 0 to LFirstOutSlot - 1 do
      begin
        if LSrcUsedExact[LSrcIdx] then
        begin
          Continue;
        end;
        if not HasObservedRoute(LAnchor, SmallInt(LSrcIdx),
          SmallInt(LDstIdx)) then
        begin
          Continue;
        end;
        { Only use a slot-set rule when this unfilled output slot is the unique
          remaining open destination reachable from LSrcIdx. }
        LOpenRouteCount := 0;
        for LOthOutPos := 0 to LOutCount - 1 do
        begin
          if (not LFilled[LOthOutPos]) and
            HasObservedRoute(LAnchor, SmallInt(LSrcIdx),
            SmallInt(LFirstOutSlot + LOthOutPos)) then
          begin
            Inc(LOpenRouteCount);
          end;
        end;
        if LOpenRouteCount <> 1 then
        begin
          Continue;
        end;
        for LRule in LBuckets[LSrcIdx] do
        begin
          if (LRule.DstSlot <> -1) or RuleIsMasked(LRule, AMask) then
          begin
            Continue;
          end;
          if (LRule.Support < FMinSupport) or (LRule.Conflict > 0) or
            ((FMinDistinctCollections > 0) and
            (LRule.DistinctCollections < FMinDistinctCollections)) then
          begin
            Continue;
          end;
          if (not VerifyOwnedInReader(AReader, LRule.ConditionSpan,
            LRule.CondOwnerIslandId, LActiveIds, LActiveCount)) or
            (not VerifyOwnedInReader(AReader, LRule.TargetOutputSpan,
            LRule.TargetOwnerIslandId, LActiveIds, LActiveCount)) then
          begin
            Continue;
          end;
          LMargin := LRule.Support - LRule.Conflict;
          if (not LHasBest) or (LMargin > LBestMargin) or
            ((LMargin = LBestMargin) and (LRule.Support > LBestSup)) then
          begin
            LHasBest := True;
            LBestMargin := LMargin;
            LBestSup := LRule.Support;
            LChosen[LOutPos] := LRule;
            LTiedDisagree := False;
          end
          else if (LMargin = LBestMargin) and (LRule.Support = LBestSup) and
            (LRule.TargetOutputSpan <> LChosen[LOutPos].TargetOutputSpan) then
          begin
            LTiedDisagree := True;
          end;
        end;
      end;
      if LTiedDisagree then
      begin
        LStats.ActiveIslands := LActiveCount;
        AccumulateStats(LStats);
        AProposal.Status := gesAmbiguous;
        AProposal.ReadStats := LStats;
        Exit(gesAmbiguous);
      end;
      if LHasBest then
      begin
        LFilled[LOutPos] := True;
        LUsedSet[LOutPos] := True;
        if (LChosen[LOutPos].SrcSlot >= 0) and
          (LChosen[LOutPos].SrcSlot < LFirstOutSlot) then
        begin
          LSrcUsedExact[LChosen[LOutPos].SrcSlot] := True;
        end;
      end;
    end;

    LAllFilled := True;
    for LOutPos := 0 to LOutCount - 1 do
    begin
      if not LFilled[LOutPos] then
      begin
        LAllFilled := False;
        Break;
      end;
    end;
    if not LAllFilled then
    begin
      Continue;
    end;

    { Render output bytes cleanly from boundary literal suffix + disjoint
      output slots + trailing literals. }
    LOutput := Copy(LAnchor.Literals[LBoundaryLit], LBoundaryPref + 1, MaxInt);
    SetLength(LSites, LOutCount);
    LPrevGap := LAnchor.Slots[LFirstOutSlot].GapIndex;
    LTotalMargin := 0;
    for LOutPos := 0 to LOutCount - 1 do
    begin
      LDstIdx := LFirstOutSlot + LOutPos;
      LGapIdx := LAnchor.Slots[LDstIdx].GapIndex;
      while LPrevGap < LGapIdx do
      begin
        Inc(LPrevGap);
        LOutput := LOutput + LAnchor.Literals[LPrevGap];
      end;
      LSites[LOutPos].DstSlot := SmallInt(LDstIdx);
      LSites[LOutPos].SrcSlot := LChosen[LOutPos].SrcSlot;
      LSites[LOutPos].OutputOffset := Length(LOutput) + 1;
      LSites[LOutPos].ConditionSpan := LChosen[LOutPos].ConditionSpan;
      LSites[LOutPos].BaseSpan := LChosen[LOutPos].BaseOutputSpan;
      LSites[LOutPos].TargetSpan := LChosen[LOutPos].TargetOutputSpan;
      LSites[LOutPos].LearnedExtent := LChosen[LOutPos].LearnedExtent;
      LSites[LOutPos].Support := LChosen[LOutPos].Support;
      LSites[LOutPos].Conflict := LChosen[LOutPos].Conflict;
      LSites[LOutPos].DistinctSources := LChosen[LOutPos].DistinctSources;
      LSites[LOutPos].DistinctCollections :=
        LChosen[LOutPos].DistinctCollections;
      LSites[LOutPos].CondOwnerIslandId := LChosen[LOutPos].CondOwnerIslandId;
      LSites[LOutPos].BaseOwnerIslandId := LChosen[LOutPos].BaseOwnerIslandId;
      LSites[LOutPos].TargetOwnerIslandId :=
        LChosen[LOutPos].TargetOwnerIslandId;
      LSites[LOutPos].UsedSetRule := LUsedSet[LOutPos];
      LOutput := LOutput + LChosen[LOutPos].TargetOutputSpan;
      Inc(LTotalMargin, LChosen[LOutPos].Support - LChosen[LOutPos].Conflict);
    end;
    for I := LPrevGap + 1 to High(LAnchor.Literals) do
    begin
      LOutput := LOutput + LAnchor.Literals[I];
    end;

    if (not LHasProposal) or (LTotalMargin > LBestTotalMargin) then
    begin
      LHasProposal := True;
      LAmbiguousAcrossAnchors := False;
      LBestTotalMargin := LTotalMargin;
      LBestProposal := Default(TGraphEditProposal);
      LBestProposal.Status := gesReady;
      LBestProposal.ModelId := FModelId;
      LBestProposal.Revision := FRevision;
      LBestProposal.AnchorId := LAnchor.AnchorId;
      LBestProposal.Output := LOutput;
      LBestProposal.Sites := LSites;
      LBestProposal.TotalSupport := 0;
      LBestProposal.TotalConflict := 0;
      for I := 0 to High(LSites) do
      begin
        Inc(LBestProposal.TotalSupport, LSites[I].Support);
        Inc(LBestProposal.TotalConflict, LSites[I].Conflict);
      end;
    end
    else if (LTotalMargin = LBestTotalMargin) and
      (LOutput <> LBestProposal.Output) then
    begin
      LAmbiguousAcrossAnchors := True;
    end;
  end;

  LStats.ActiveIslands := LActiveCount;
  AccumulateStats(LStats);
  if LAmbiguousAcrossAnchors then
  begin
    AProposal.Status := gesAmbiguous;
    AProposal.ReadStats := LStats;
    Exit(gesAmbiguous);
  end;
  if not LHasProposal then
  begin
    AProposal.Status := gesNoProposal;
    AProposal.ReadStats := LStats;
    Exit(gesNoProposal);
  end;
  LBestProposal.ReadStats := LStats;
  AProposal := LBestProposal;
  Result := gesReady;
end;

function TGraphEditStore.DiscoverCandidates(const AReader: TMuseReader;
  const APrompt: RawByteString; const AMask: TGraphEditMask;
  out ADiscovery: TGraphEditDiscovery): TGraphEditStatus;
var
  LStats: TGraphEditReadStats;
  LActiveIds: array[0..127] of Cardinal;
  LActiveCount: Integer;
  LAnchorIdx: Integer;
  LAnchor: TGraphEditAnchor;
  LBoundaryLit: Integer;
  LBoundaryPref: Integer;
  LPromptSlots: TMuseSpans;
  LFirstOutSlot: Integer;
  LPromptHash: TGraphEditPromptHash;
  LOutCount: Integer;
  LBuckets: array of TGraphEditRules;
  LSrcIdx: Integer;
  LDstIdx: Integer;
  LOutPos: Integer;
  LRule: TGraphEditRule;
  LReadOk: Boolean;
  LSeenPrompt: Boolean;
  LSites: TGraphEditSiteDiscoveries;
  LAlts: TGraphEditAlternatives;
  LAlt: TGraphEditAlternative;
  LSwapAlt: TGraphEditAlternative;
  LFilledExact: array of Boolean;
  LSrcUsedExact: array of Boolean;
  LAllCovered: Boolean;
  LOpenRouteCount: Integer;
  LOthOutPos: Integer;
  LPrevGap: Integer;
  LGapIdx: Integer;
  LNextGapIdx: Integer;
  LLitPiece: RawByteString;
  LBestDisc: TGraphEditDiscovery;
  LHasDisc: Boolean;
  LBestScore: Int64;
  LDiscScore: Int64;
  I: Integer;

  procedure AppendUniqueAlt(var AList: TGraphEditAlternatives;
    const AItem: TGraphEditAlternative);
  var
    LI: Integer;
  begin
    for LI := 0 to High(AList) do
    begin
      if (AList[LI].SrcSlot = AItem.SrcSlot) and
        (AList[LI].TargetSpan = AItem.TargetSpan) then
      begin
        if AItem.Support > AList[LI].Support then
        begin
          AList[LI] := AItem;
        end;
        Exit;
      end;
    end;
    SetLength(AList, Length(AList) + 1);
    AList[High(AList)] := AItem;
  end;

  procedure SortAlternatives(var AList: TGraphEditAlternatives);
  var
    LI: Integer;
    LJ: Integer;
    LK: Integer;
    LMJ: Int64;
    LMK: Int64;
  begin
    for LI := 0 to High(AList) - 1 do
    begin
      LK := LI;
      for LJ := LI + 1 to High(AList) do
      begin
        LMJ := AList[LJ].Support - AList[LJ].Conflict;
        LMK := AList[LK].Support - AList[LK].Conflict;
        if (LMJ > LMK) or
          ((LMJ = LMK) and (AList[LJ].Support > AList[LK].Support)) or
          ((LMJ = LMK) and (AList[LJ].Support = AList[LK].Support) and
          (CompareRaw(AList[LJ].TargetSpan, AList[LK].TargetSpan) < 0)) then
        begin
          LK := LJ;
        end;
      end;
      if LK <> LI then
      begin
        LSwapAlt := AList[LI];
        AList[LI] := AList[LK];
        AList[LK] := LSwapAlt;
      end;
    end;
  end;

begin
  ADiscovery := Default(TGraphEditDiscovery);
  LStats := Default(TGraphEditReadStats);
  LActiveCount := 0;
  if (FOpenStatus <> gesReady) or (FStream = nil) then
  begin
    ADiscovery.Status := FOpenStatus;
    Exit(FOpenStatus);
  end;
  if (FExpectedManifestDigest <> '') and
    (LowerCase(Trim(FManifestDigest)) <> FExpectedManifestDigest) then
  begin
    ADiscovery.Status := gesIncompatible;
    Exit(gesIncompatible);
  end;
  if (AReader = nil) or (AReader.ModelId <> FModelId) or
    (AReader.Revision <> FRevision) then
  begin
    ADiscovery.Status := gesIncompatible;
    Exit(gesIncompatible);
  end;
  LHasDisc := False;
  LBestScore := -1;
  LBestDisc := Default(TGraphEditDiscovery);

  for LAnchorIdx := 0 to High(FAnchors) do
  begin
    LAnchor := FAnchors[LAnchorIdx];
    if not MatchPromptToAnchor(LAnchor, APrompt, LBoundaryLit, LBoundaryPref,
      LPromptSlots, LFirstOutSlot) then
    begin
      Continue;
    end;
    LPromptHash := ComputePromptHash(LAnchor.AnchorId, Word(LBoundaryLit),
      LPromptSlots, LFirstOutSlot);
    LSeenPrompt := PromptExistsOnDisk(LPromptHash, LStats, LReadOk);
    if not LReadOk then
    begin
      LStats.ActiveIslands := LActiveCount;
      AccumulateStats(LStats);
      ADiscovery.Status := gesDamaged;
      ADiscovery.ReadStats := LStats;
      Exit(gesDamaged);
    end;
    if LSeenPrompt then
    begin
      LStats.ActiveIslands := LActiveCount;
      AccumulateStats(LStats);
      ADiscovery.Status := gesUnchanged;
      ADiscovery.ModelId := FModelId;
      ADiscovery.Revision := FRevision;
      ADiscovery.AnchorId := LAnchor.AnchorId;
      ADiscovery.ReadStats := LStats;
      Exit(gesUnchanged);
    end;
    if FStats.PrunedPrompts > 0 then
    begin
      AccumulateStats(LStats);
      ADiscovery.Status := gesLimit;
      ADiscovery.ReadStats := LStats;
      Exit(gesLimit);
    end;
    LOutCount := Length(LAnchor.Slots) - LFirstOutSlot;
    if LOutCount <= 0 then
    begin
      Continue;
    end;
    SetLength(LBuckets, LFirstOutSlot);
    for LSrcIdx := 0 to LFirstOutSlot - 1 do
    begin
      LBuckets[LSrcIdx] := LoadRuleBucket(LAnchor.AnchorId, SmallInt(LSrcIdx),
        LPromptSlots[LSrcIdx], LStats, LReadOk);
      if not LReadOk then
      begin
        LStats.ActiveIslands := LActiveCount;
        AccumulateStats(LStats);
        ADiscovery.Status := gesDamaged;
        ADiscovery.ReadStats := LStats;
        Exit(gesDamaged);
      end;
    end;
    SetLength(LSites, LOutCount);
    SetLength(LFilledExact, LOutCount);
    SetLength(LSrcUsedExact, LFirstOutSlot);
    FillChar(LFilledExact[0], LOutCount * SizeOf(Boolean), 0);
    FillChar(LSrcUsedExact[0], LFirstOutSlot * SizeOf(Boolean), 0);

    { Pass A: gather exact-slot admitted alternatives verified in AReader. }
    for LOutPos := 0 to LOutCount - 1 do
    begin
      LDstIdx := LFirstOutSlot + LOutPos;
      LSites[LOutPos] := Default(TGraphEditSiteDiscovery);
      LSites[LOutPos].DstSlot := SmallInt(LDstIdx);
      LSites[LOutPos].SrcSlot := -1;
      LAlts := nil;
      for LSrcIdx := 0 to LFirstOutSlot - 1 do
      begin
        for LRule in LBuckets[LSrcIdx] do
        begin
          if (LRule.DstSlot <> LDstIdx) or RuleIsMasked(LRule, AMask) then
          begin
            Continue;
          end;
          if (LRule.Support < FMinSupport) or
            ((FMinDistinctCollections > 0) and
            (LRule.DistinctCollections < FMinDistinctCollections)) then
          begin
            Continue;
          end;
          if (not VerifyOwnedInReader(AReader, LRule.ConditionSpan,
            LRule.CondOwnerIslandId, LActiveIds, LActiveCount)) or
            (not VerifyOwnedInReader(AReader, LRule.TargetOutputSpan,
            LRule.TargetOwnerIslandId, LActiveIds, LActiveCount)) then
          begin
            Continue;
          end;
          LAlt := Default(TGraphEditAlternative);
          LAlt.DstSlot := LRule.DstSlot;
          LAlt.SrcSlot := LRule.SrcSlot;
          LAlt.ConditionSpan := LRule.ConditionSpan;
          LAlt.BaseSpan := LRule.BaseOutputSpan;
          LAlt.TargetSpan := LRule.TargetOutputSpan;
          LAlt.LearnedExtent := LRule.LearnedExtent;
          LAlt.Support := LRule.Support;
          LAlt.Trials := LRule.Trials;
          LAlt.Conflict := LRule.Conflict;
          LAlt.DistinctSources := LRule.DistinctSources;
          LAlt.DistinctCollections := LRule.DistinctCollections;
          LAlt.CondOwnerIslandId := LRule.CondOwnerIslandId;
          LAlt.BaseOwnerIslandId := LRule.BaseOwnerIslandId;
          LAlt.TargetOwnerIslandId := LRule.TargetOwnerIslandId;
          LAlt.UsedSetRule := False;
          AppendUniqueAlt(LAlts, LAlt);
        end;
      end;
      SortAlternatives(LAlts);
      if Length(LAlts) > 0 then
      begin
        LSites[LOutPos].Alternatives := LAlts;
        LSites[LOutPos].SrcSlot := LAlts[0].SrcSlot;
        LSites[LOutPos].ConditionSpan := LAlts[0].ConditionSpan;
        LSites[LOutPos].CondOwnerIslandId := LAlts[0].CondOwnerIslandId;
        LFilledExact[LOutPos] := True;
        if (LAlts[0].SrcSlot >= 0) and (LAlts[0].SrcSlot < LFirstOutSlot) and
          (LAlts[0].Conflict = 0) then
        begin
          LSrcUsedExact[LAlts[0].SrcSlot] := True;
        end;
      end;
    end;

    { Pass B: slot-set alternatives when Pass A fixed the layout and an unused
      source slot has a unique remaining open route. }
    for LOutPos := 0 to LOutCount - 1 do
    begin
      if LFilledExact[LOutPos] then
      begin
        Continue;
      end;
      LDstIdx := LFirstOutSlot + LOutPos;
      LAlts := nil;
      for LSrcIdx := 0 to LFirstOutSlot - 1 do
      begin
        if LSrcUsedExact[LSrcIdx] then
        begin
          Continue;
        end;
        if not HasObservedRoute(LAnchor, SmallInt(LSrcIdx),
          SmallInt(LDstIdx)) then
        begin
          Continue;
        end;
        LOpenRouteCount := 0;
        for LOthOutPos := 0 to LOutCount - 1 do
        begin
          if (not LFilledExact[LOthOutPos]) and
            HasObservedRoute(LAnchor, SmallInt(LSrcIdx),
            SmallInt(LFirstOutSlot + LOthOutPos)) then
          begin
            Inc(LOpenRouteCount);
          end;
        end;
        if LOpenRouteCount <> 1 then
        begin
          Continue;
        end;
        for LRule in LBuckets[LSrcIdx] do
        begin
          if (LRule.DstSlot <> -1) or RuleIsMasked(LRule, AMask) then
          begin
            Continue;
          end;
          if (LRule.Support < FMinSupport) or
            ((FMinDistinctCollections > 0) and
            (LRule.DistinctCollections < FMinDistinctCollections)) then
          begin
            Continue;
          end;
          if (not VerifyOwnedInReader(AReader, LRule.ConditionSpan,
            LRule.CondOwnerIslandId, LActiveIds, LActiveCount)) or
            (not VerifyOwnedInReader(AReader, LRule.TargetOutputSpan,
            LRule.TargetOwnerIslandId, LActiveIds, LActiveCount)) then
          begin
            Continue;
          end;
          LAlt := Default(TGraphEditAlternative);
          LAlt.DstSlot := SmallInt(LDstIdx);
          LAlt.SrcSlot := LRule.SrcSlot;
          LAlt.ConditionSpan := LRule.ConditionSpan;
          LAlt.BaseSpan := LRule.BaseOutputSpan;
          LAlt.TargetSpan := LRule.TargetOutputSpan;
          LAlt.LearnedExtent := LRule.LearnedExtent;
          LAlt.Support := LRule.Support;
          LAlt.Trials := LRule.Trials;
          LAlt.Conflict := LRule.Conflict;
          LAlt.DistinctSources := LRule.DistinctSources;
          LAlt.DistinctCollections := LRule.DistinctCollections;
          LAlt.CondOwnerIslandId := LRule.CondOwnerIslandId;
          LAlt.BaseOwnerIslandId := LRule.BaseOwnerIslandId;
          LAlt.TargetOwnerIslandId := LRule.TargetOwnerIslandId;
          LAlt.UsedSetRule := True;
          AppendUniqueAlt(LAlts, LAlt);
        end;
      end;
      SortAlternatives(LAlts);
      if Length(LAlts) > 0 then
      begin
        LSites[LOutPos].Alternatives := LAlts;
        LSites[LOutPos].SrcSlot := LAlts[0].SrcSlot;
        LSites[LOutPos].ConditionSpan := LAlts[0].ConditionSpan;
        LSites[LOutPos].CondOwnerIslandId := LAlts[0].CondOwnerIslandId;
        LFilledExact[LOutPos] := True;
        if (LAlts[0].SrcSlot >= 0) and (LAlts[0].SrcSlot < LFirstOutSlot) then
        begin
          LSrcUsedExact[LAlts[0].SrcSlot] := True;
        end;
      end;
    end;

    LAllCovered := True;
    LDiscScore := 0;
    for LOutPos := 0 to LOutCount - 1 do
    begin
      if Length(LSites[LOutPos].Alternatives) = 0 then
      begin
        LAllCovered := False;
        Break;
      end;
      Inc(LDiscScore, LSites[LOutPos].Alternatives[0].Support);
    end;
    if not LAllCovered then
    begin
      Continue;
    end;

    { Compute discovered boundary literals and JoinedNext purely from the
      matched anchor skeleton (zero access to any expected answer). }
    LLitPiece := Copy(LAnchor.Literals[LBoundaryLit], LBoundaryPref + 1,
      MaxInt);
    LPrevGap := LAnchor.Slots[LFirstOutSlot].GapIndex;
    for LOutPos := 0 to LOutCount - 1 do
    begin
      LDstIdx := LFirstOutSlot + LOutPos;
      LGapIdx := LAnchor.Slots[LDstIdx].GapIndex;
      if LOutPos = 0 then
      begin
        LSites[LOutPos].LeftLiteral := LLitPiece;
        for I := LBoundaryLit + 1 to LGapIdx do
        begin
          LSites[LOutPos].LeftLiteral := LSites[LOutPos].LeftLiteral +
            LAnchor.Literals[I];
        end;
      end
      else
      begin
        LSites[LOutPos].LeftLiteral := '';
        for I := LPrevGap + 1 to LGapIdx do
        begin
          LSites[LOutPos].LeftLiteral := LSites[LOutPos].LeftLiteral +
            LAnchor.Literals[I];
        end;
      end;
      LPrevGap := LGapIdx;
      if LOutPos < LOutCount - 1 then
      begin
        LNextGapIdx := LAnchor.Slots[LDstIdx + 1].GapIndex;
        LSites[LOutPos].RightLiteral := '';
        for I := LGapIdx + 1 to LNextGapIdx do
        begin
          LSites[LOutPos].RightLiteral := LSites[LOutPos].RightLiteral +
            LAnchor.Literals[I];
        end;
        LSites[LOutPos].JoinedNext := (LSites[LOutPos].RightLiteral = '');
      end
      else
      begin
        LSites[LOutPos].RightLiteral := '';
        for I := LGapIdx + 1 to High(LAnchor.Literals) do
        begin
          LSites[LOutPos].RightLiteral := LSites[LOutPos].RightLiteral +
            LAnchor.Literals[I];
        end;
        LSites[LOutPos].JoinedNext := False;
      end;
    end;

    if (not LHasDisc) or (LDiscScore > LBestScore) then
    begin
      LHasDisc := True;
      LBestScore := LDiscScore;
      LBestDisc := Default(TGraphEditDiscovery);
      LBestDisc.Status := gesReady;
      LBestDisc.ModelId := FModelId;
      LBestDisc.Revision := FRevision;
      LBestDisc.AnchorId := LAnchor.AnchorId;
      LBestDisc.PrefixLiteral := LSites[0].LeftLiteral;
      LBestDisc.SuffixLiteral := LSites[LOutCount - 1].RightLiteral;
      LBestDisc.Sites := LSites;
    end;
  end;

  LStats.ActiveIslands := LActiveCount;
  AccumulateStats(LStats);
  if not LHasDisc then
  begin
    ADiscovery.Status := gesNoProposal;
    ADiscovery.ReadStats := LStats;
    Exit(gesNoProposal);
  end;
  LBestDisc.ReadStats := LStats;
  ADiscovery := LBestDisc;
  Result := gesReady;
end;

function TGraphEditStore.RetrieveCandidatesAfterPrefix(
  const AReader: TMuseReader; const APrompt, AForcedPrefix: RawByteString;
  const AMask: TGraphEditMask; out ACandidates: TGraphEditFieldCandidates;
  out AReadStats: TGraphEditReadStats): TGraphEditStatus;
var
  LProposal: TGraphEditProposal;
  LPrefLen: Integer;
  I: Integer;
  LSite: TGraphEditSiteProposal;
  LNextIdx: Integer;
begin
  ACandidates := nil;
  AReadStats := Default(TGraphEditReadStats);
  Result := Propose(AReader, APrompt, AMask, LProposal);
  AReadStats := LProposal.ReadStats;
  if Result <> gesReady then
  begin
    Exit;
  end;
  LPrefLen := Length(AForcedPrefix);
  if (LPrefLen > Length(LProposal.Output)) or
    ((LPrefLen > 0) and
    (not CompareMem(@LProposal.Output[1], @AForcedPrefix[1], LPrefLen))) then
  begin
    Exit(gesNoProposal);
  end;
  if LPrefLen = Length(LProposal.Output) then
  begin
    Exit(gesNoProposal);
  end;
  { Locate the next output site at or immediately following AForcedPrefix. }
  LNextIdx := -1;
  for I := 0 to High(LProposal.Sites) do
  begin
    if LProposal.Sites[I].OutputOffset >= LPrefLen + 1 then
    begin
      LNextIdx := I;
      Break;
    end;
  end;
  SetLength(ACandidates, 1);
  ACandidates[0] := Default(TGraphEditFieldCandidate);
  ACandidates[0].AnchorId := LProposal.AnchorId;
  ACandidates[0].RemainingOutput := Copy(LProposal.Output, LPrefLen + 1, MaxInt);
  ACandidates[0].FullOutput := LProposal.Output;
  if LNextIdx >= 0 then
  begin
    LSite := LProposal.Sites[LNextIdx];
    ACandidates[0].SrcSlot := LSite.SrcSlot;
    ACandidates[0].DstSlot := LSite.DstSlot;
    ACandidates[0].ConditionSpan := LSite.ConditionSpan;
    ACandidates[0].NextSpan := Copy(LProposal.Output, LPrefLen + 1,
      LSite.OutputOffset - (LPrefLen + 1) + Length(LSite.TargetSpan));
    ACandidates[0].LearnedExtent := LSite.LearnedExtent;
    ACandidates[0].Support := LSite.Support;
    ACandidates[0].Conflict := LSite.Conflict;
    ACandidates[0].DistinctSources := LSite.DistinctSources;
    ACandidates[0].DistinctCollections := LSite.DistinctCollections;
    ACandidates[0].CondOwnerIslandId := LSite.CondOwnerIslandId;
    ACandidates[0].TargetOwnerIslandId := LSite.TargetOwnerIslandId;
  end
  else
  begin
    ACandidates[0].SrcSlot := -1;
    ACandidates[0].DstSlot := -1;
    ACandidates[0].NextSpan := ACandidates[0].RemainingOutput;
    ACandidates[0].LearnedExtent := Word(Length(ACandidates[0].NextSpan));
    ACandidates[0].Support := LProposal.TotalSupport;
    ACandidates[0].Conflict := LProposal.TotalConflict;
    ACandidates[0].DistinctSources := LProposal.TotalSupport;
    ACandidates[0].DistinctCollections := LProposal.TotalSupport;
  end;
  Result := gesReady;
end;

end.
