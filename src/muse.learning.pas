(*
Copyright (c) 2026 mr-highball
SPDX-License-Identifier: LicenseRef-Muse-NC-1.0
Muse - noncommercial research and use with attribution.
Commercial use requires written permission. See LICENSE and NOTICE.md.
*)
unit muse.learning;

{$mode delphi}
{$H+}

interface

uses
  Classes,
  muse.model;

const
  LearningVersion = 'muse.learn.v6.1';
  DefaultMaximumSpan = 16;
  DefaultMaximumDistance = 16;
  DefaultMaximumEvidence = 65536;
  DefaultMaximumLinks = 65536;

type
  TLearningSource = record
    ContentId: String;
    Stream: TStream;
    Selected: Boolean;
  end;

  TLearningLimits = record
    MaxSpan: Integer;
    MaxDistance: Integer;
    MaxEvidence: Integer;
    MaxLinks: Integer;
    MaxProvenance: Integer;
    Workers: Integer;
    RankedEndSpans: Boolean;
  end;

  TSourceContribution = record
    SourceIndex: Integer;
    ContentId: String;
    SourceDigest: String;
    OccurrenceOrdinal: Int64;
    Offset: Int64;
  end;
  TSourceContributions = array of TSourceContribution;

  TSpanEvidence = record
    Span: RawByteString;
    Count: Int64;
    EofCount: Int64;
    PrunedOutFlux: Int64;
    HeuristicLeakFlux: Int64;
    MaxSingleLeakTail: Int64;
    StartContCount: Int64;
    NegSpace: TNegativeSpaceMask;
    Contributions: TSourceContributions;
  end;
  TSpanEvidenceList = array of TSpanEvidence;

  { Additive sufficient statistics retained before grouping and conflict
    calculation. They allow selected source results to be merged exactly. }
  TLinkEvidence = record
    Cue: RawByteString;
    Given: RawByteString;
    Value: RawByteString;
    Support: Int64;
    Stops: Int64;
    Trials: Int64;
    Contributions: TSourceContributions;
  end;
  TLinkEvidenceList = array of TLinkEvidence;

  TLearningResult = record
    Limits: TLearningLimits;
    Adaptive: Boolean;
    InternalStops: Int64;
    EvidenceBytes: Int64;
    WorkersUsed: Integer;
    DroppedProvenance: Int64;
    ConsolidationRounds: Integer;
    Consolidated: Integer;
    LargestIsland: Integer;
    Islands: TMuseIslands;
    Evidence: TSpanEvidenceList;
    LinkEvidence: TLinkEvidenceList;
    SourceLengths: array of Int64;
    SourceDigests: array of String;
    SelectedBytes: Int64;
    SpanObservations: Int64;
    PairObservations: Int64;
    JointObservations: Int64;
    PrunedEvidence: Int64;
    PrunedLinks: Int64;
    RevTotalStop: Int64;
    RevTotalCont: Int64;
  end;

  TLinkIntervention = record
    Active: Boolean;
    IslandId: Cardinal;
    IslandIndex: Integer;
    LinkIndex: Integer;
    Link: TIslandLink;
  end;

function DefaultLearningLimits: TLearningLimits;
function EffectiveLearningLimits(const ALimits: TLearningLimits): TLearningLimits;
function LearnIslands(const ASources: array of TLearningSource;
  const ALimits: TLearningLimits): TLearningResult;
function MergeLearningResults(const AResults: array of TLearningResult): TLearningResult;
function FindSpanEvidence(const AResult: TLearningResult;
  const ASpan: RawByteString; out AEvidence: TSpanEvidence): Boolean;
function FindIsland(const AIslands: TMuseIslands; const ASpan: RawByteString;
  out AIslandIndex: Integer): Boolean;
function DisableLink(var AIslands: TMuseIslands; const AIslandIndex,
  ALinkIndex: Integer): TLinkIntervention;
procedure RestoreLink(var AIslands: TMuseIslands;
  var AIntervention: TLinkIntervention);
procedure RecordFollowerByte(var AMask: TNegativeSpaceMask; const AByte: Byte;
  const ACount: Int64 = 1);
procedure RecordEofExposure(var AMask: TNegativeSpaceMask;
  const ACount: Int64 = 1);
function MergeNegativeSpace(const ALeft,
  ARight: TNegativeSpaceMask): TNegativeSpaceMask;

implementation

uses
  SysUtils,
  Math,
  fpsha256,
  muse.spatial,
  muse.corpus;

type
  TIndices = array of Integer;
  TKey = record
    Left: Integer;
    Right: Integer;
    Next: Integer;
  end;
  TKeys = array of TKey;

  { Dense IDs start at zero. A bucket stores ID + 1, reserving zero for
    an empty chain. Prefix ID plus the last byte uniquely identifies a span. }
  TIndex = record
    Heads: TIndices;
    Keys: TKeys;
    Count: Integer;
    function Locate(const ALeft, ARight, ALimit: Integer): Integer;
  end;
  TContextCount = record
    Trials: Int64;
    Ends: Int64;
    Contributions: TSourceContributions;
  end;
  TSpanWindow = array[0..DefaultMaximumSpan] of Integer;

  TLearner = class
  private
    FData: TLearningResult;
    FCorpus: TCorpus;
    FRecount: Boolean;
    FEnds: TIndex;
    FEndCounts: array of TContextCount;
    FSpans: TIndex;
    FContexts: TIndex;
    FLinks: TIndex;
    FCounts: array of TContextCount;
    FWindow: array of TSpanWindow;
    FSeen: array of Int64;
    FSite: Int64;
    FHead: Integer;
    FSource: Integer;
    FPosition: Int64;
    function Span(const AEndBack, AWidth: Integer): Integer; inline;
    procedure Trace(var AList: TSourceContributions; const AOffset, AOrdinal: Int64);
    procedure RecordLink(const ACue, AContext, AValue: Integer; const AStop: Boolean;
      const AOffset: Int64);
    procedure Observe(const ACue, AGiven, AValue, AWidth: Integer; const ALast: Boolean);
    procedure Consume(const AByte: Byte; const ALast: Boolean);
    procedure ReadSource(const ASource: TLearningSource);
    procedure Finish;
  public
    function Learn(const ASources: array of TLearningSource;
      const ALimits: TLearningLimits): TLearningResult;
  end;

function SaturatingAddU32(const ALeft: Cardinal; const ARight: Int64): Cardinal;
begin
  if ARight <= 0 then
  begin
    Exit(ALeft);
  end;
  if QWord(ARight) >= QWord(High(Cardinal)) - QWord(ALeft) then
  begin
    Exit(High(Cardinal));
  end;
  Result := Cardinal(QWord(ALeft) + QWord(ARight));
end;

procedure RecordFollowerByte(var AMask: TNegativeSpaceMask; const AByte: Byte;
  const ACount: Int64);
begin
  if ACount <= 0 then
  begin
    Exit;
  end;
  AMask.SeenFollowers[AByte shr 6] :=
    AMask.SeenFollowers[AByte shr 6] or (QWord(1) shl (AByte and 63));
  AMask.TotalExposures := SaturatingAddU32(AMask.TotalExposures, ACount);
end;

procedure RecordEofExposure(var AMask: TNegativeSpaceMask; const ACount: Int64);
begin
  if ACount <= 0 then
  begin
    Exit;
  end;
  AMask.TotalExposures := SaturatingAddU32(AMask.TotalExposures, ACount);
  AMask.EofExposures := SaturatingAddU32(AMask.EofExposures, ACount);
end;

function MergeNegativeSpace(const ALeft,
  ARight: TNegativeSpaceMask): TNegativeSpaceMask;
var
  LIdx: Integer;
begin
  for LIdx := 0 to 3 do
  begin
    Result.SeenFollowers[LIdx] :=
      ALeft.SeenFollowers[LIdx] or ARight.SeenFollowers[LIdx];
  end;
  Result.TotalExposures :=
    SaturatingAddU32(ALeft.TotalExposures, Int64(ARight.TotalExposures));
  Result.EofExposures :=
    SaturatingAddU32(ALeft.EofExposures, Int64(ARight.EofExposures));
end;

function DefaultLearningLimits: TLearningLimits;
begin
  Result := Default(TLearningLimits);
  Result.MaxSpan := DefaultMaximumSpan;
  Result.MaxDistance := DefaultMaximumDistance;
  Result.MaxEvidence := DefaultMaximumEvidence;
  Result.MaxLinks := DefaultMaximumLinks;
  Result.MaxProvenance := 8;
  Result.Workers := 2;
  Result.RankedEndSpans := False;
end;

function EffectiveLearningLimits(const ALimits: TLearningLimits): TLearningLimits;
begin
  Result := DefaultLearningLimits;
  if (ALimits.MaxSpan = 0) and (ALimits.MaxDistance = 0) and (ALimits.MaxEvidence = 0)
    and (ALimits.MaxLinks = 0) and (ALimits.MaxProvenance = 0) and (ALimits.Workers = 0)
    and (not ALimits.RankedEndSpans) then
  begin
    Exit;
  end;
  if (ALimits.MaxSpan < 0) or (ALimits.MaxSpan > DefaultMaximumSpan)
    or (ALimits.MaxDistance < 0) or (ALimits.MaxDistance > 4096)
    or (ALimits.MaxEvidence < 0) or (ALimits.MaxEvidence > 16777216)
    or (ALimits.MaxLinks < 0) or (ALimits.MaxLinks > 16777216)
    or (ALimits.MaxProvenance < 0) or (ALimits.Workers < 0) or (ALimits.Workers > 16) then
  begin
    raise EArgumentException.Create('Invalid learning limits');
  end;
  Result.MaxDistance := ALimits.MaxDistance;
  if ALimits.MaxSpan > 0 then
  begin
    Result.MaxSpan := ALimits.MaxSpan;
  end;
  if ALimits.MaxEvidence > 0 then
  begin
    Result.MaxEvidence := ALimits.MaxEvidence;
  end;
  if ALimits.MaxLinks > 0 then
  begin
    Result.MaxLinks := ALimits.MaxLinks;
  end;
  Result.MaxProvenance := ALimits.MaxProvenance;
  if ALimits.Workers > 0 then
  begin
    Result.Workers := ALimits.Workers;
  end;
  Result.RankedEndSpans := ALimits.RankedEndSpans;
end;

function Bucket(const ALeft, ARight, AMask: Integer): Integer; inline;
var
  LHash: QWord;
begin
  LHash := QWord(ALeft + 2) * 2654435761 + QWord(ARight + 2) * 2246822519;
  Result := (LHash xor (LHash shr 17)) and QWord(AMask);
end;

function TIndex.Locate(const ALeft, ARight, ALimit: Integer): Integer;
var
  LBucket: Integer;
  LIndex: Integer;
begin
  if Count > 0 then
  begin
    LBucket := Bucket(ALeft, ARight, High(Heads));
    LIndex := Heads[LBucket] - 1;
    while LIndex >= 0 do
    begin
      if (Keys[LIndex].Left = ALeft) and (Keys[LIndex].Right = ARight) then
      begin
        Exit(LIndex);
      end;
      LIndex := Keys[LIndex].Next;
    end;
  end;
  if Count >= ALimit then
  begin
    Exit(-1);
  end;
  if Count = Length(Keys) then
  begin
    SetLength(Keys, Max(64, 2 * Count));
    Heads := nil;
    SetLength(Heads, Length(Keys) * 2);
    for LIndex := 0 to Count - 1 do
    begin
      LBucket := Bucket(Keys[LIndex].Left, Keys[LIndex].Right, High(Heads));
      Keys[LIndex].Next := Heads[LBucket] - 1;
      Heads[LBucket] := LIndex + 1;
    end;
  end;
  LBucket := Bucket(ALeft, ARight, High(Heads));
  Result := Count;
  Keys[Result].Left := ALeft;
  Keys[Result].Right := ARight;
  Keys[Result].Next := Heads[LBucket] - 1;
  Inc(Count);
  Heads[LBucket] := Count;
end;

function TLearner.Span(const AEndBack, AWidth: Integer): Integer;
var
  LSlot: Integer;
begin
  LSlot := FHead - AEndBack;
  if LSlot < 0 then
  begin
    Inc(LSlot, Length(FWindow));
  end;
  Result := FWindow[LSlot][AWidth];
end;

procedure TLearner.Trace(var AList: TSourceContributions; const AOffset, AOrdinal: Int64);
var
  LIndex: Integer;
begin
  LIndex := Length(AList);
  if LIndex >= FData.Limits.MaxProvenance then
  begin
    Inc(FData.DroppedProvenance);
    Exit;
  end;
  SetLength(AList, LIndex + 1);
  AList[LIndex].SourceIndex := FSource;
  AList[LIndex].Offset := AOffset;
  AList[LIndex].OccurrenceOrdinal := AOrdinal;
end;

procedure TLearner.RecordLink(const ACue, AContext, AValue: Integer;
  const AStop: Boolean; const AOffset: Int64);
var
  LId: Integer;
begin
  if (AContext < 0) or (AValue < 0) then
  begin
    Inc(FData.PrunedLinks);
    if ACue >= 0 then
    begin
      Inc(FData.Evidence[ACue].PrunedOutFlux);
      if FData.Evidence[ACue].MaxSingleLeakTail < 1 then
      begin
        FData.Evidence[ACue].MaxSingleLeakTail := 1;
      end;
    end;
    Exit;
  end;
  LId := FLinks.Locate(AContext, AValue, FData.Limits.MaxLinks);
  if LId < 0 then
  begin
    Inc(FData.PrunedLinks);
    if ACue >= 0 then
    begin
      Inc(FData.Evidence[ACue].PrunedOutFlux);
      if FData.Evidence[ACue].MaxSingleLeakTail < 1 then
      begin
        FData.Evidence[ACue].MaxSingleLeakTail := 1;
      end;
    end;
    Exit;
  end;
  if LId >= Length(FData.LinkEvidence) then
  begin
    SetLength(FData.LinkEvidence, Length(FLinks.Keys));
  end;
  Trace(FData.LinkEvidence[LId].Contributions, AOffset, FData.LinkEvidence[LId].Support);
  Inc(FData.LinkEvidence[LId].Support);
  if AStop then
  begin
    Inc(FData.LinkEvidence[LId].Stops);
  end;
end;

procedure TLearner.Observe(const ACue, AGiven, AValue, AWidth: Integer; const ALast: Boolean);
var
  LId: Integer;
begin
  if AGiven < 0 then
  begin
    Inc(FData.PairObservations);
  end
  else
  begin
    Inc(FData.JointObservations);
  end;
  if (ACue < 0) or ((AValue < 0) and (AWidth > 0)) then
  begin
    Inc(FData.PrunedLinks);
    if (ACue >= 0) and (AWidth > 0) then
    begin
      Inc(FData.Evidence[ACue].PrunedOutFlux);
      if FData.Evidence[ACue].MaxSingleLeakTail < 1 then
      begin
        FData.Evidence[ACue].MaxSingleLeakTail := 1;
      end;
    end;
    Exit;
  end;
  { End-only contexts never preempt real successors in the global budget. }
  if AWidth = 0 then
  begin
    LId := FEnds.Locate(ACue, AGiven, FData.Limits.MaxLinks);
    if LId < 0 then
    begin
      Inc(FData.PrunedLinks);
      Exit;
    end;
    if LId >= Length(FEndCounts) then
    begin
      SetLength(FEndCounts, Length(FEnds.Keys));
    end;
    Trace(FEndCounts[LId].Contributions, FPosition + 1, FEndCounts[LId].Ends);
    Inc(FEndCounts[LId].Ends);
    Exit;
  end;
  LId := FContexts.Locate(ACue, AGiven, FData.Limits.MaxLinks);
  if LId < 0 then
  begin
    Inc(FData.PrunedLinks);
    Inc(FData.Evidence[ACue].PrunedOutFlux);
    if FData.Evidence[ACue].MaxSingleLeakTail < 1 then
    begin
      FData.Evidence[ACue].MaxSingleLeakTail := 1;
    end;
    Exit;
  end;
  if LId >= Length(FCounts) then
  begin
    SetLength(FCounts, Length(FContexts.Keys));
  end;
  { One vote per site, including terminal sites. Link pruning drops
    alternatives but never increases the survivors' probability. }
  if AWidth <= 1 then
  begin
    Inc(FCounts[LId].Trials);
  end;
  RecordLink(ACue, LId, AValue, ALast, FPosition - AWidth + 1);
end;

procedure TLearner.Consume(const AByte: Byte; const ALast: Boolean);
var
  LWidth: Integer;
  LMax: Integer;
  LValue: Integer;
  LPrefix: Integer;
  LCount: Integer;
  LId: Integer;
  LPrev: Integer;
  LCue: Integer;
  LGiven: Integer;
  LCueWidth: Integer;
  LGivenWidth: Integer;
  LGap: Integer;
  LHistory: Integer;
  LStart: Integer;
  LEnd: Integer;
begin
  FHead := (FHead + 1) mod Length(FWindow);
  LMax := FData.Limits.MaxSpan;
  if FPosition < LMax then
  begin
    LMax := Integer(FPosition) + 1;
  end;
  Inc(FData.SpanObservations, LMax);
  for LWidth := 1 to LMax do
  begin
    LPrefix := -1;
    if LWidth > 1 then
    begin
      LPrefix := Span(1, LWidth - 1);
      if LPrefix < 0 then
      begin
        Inc(FData.PrunedEvidence, LMax - LWidth + 1);
        for LEnd := LWidth to LMax do
        begin
          FWindow[FHead][LEnd] := -1;
        end;
        Break;
      end;
    end;
    LCount := FSpans.Count;
    LId := FSpans.Locate(LPrefix, AByte, FData.Limits.MaxEvidence);
    FWindow[FHead][LWidth] := LId;
    if LId < 0 then
    begin
      Inc(FData.PrunedEvidence);
      Continue;
    end;
    if LId = LCount then
    begin
      if LId >= Length(FData.Evidence) then
      begin
        SetLength(FData.Evidence, Length(FSpans.Keys));
        SetLength(FSeen, Length(FSpans.Keys));
      end;
      if LPrefix >= 0 then
      begin
        FData.Evidence[LId].Span := FData.Evidence[LPrefix].Span;
      end;
      FData.Evidence[LId].Span := FData.Evidence[LId].Span + AnsiChar(AByte);
    end;
    Trace(FData.Evidence[LId].Contributions, FPosition - LWidth + 1,
      FData.Evidence[LId].Count);
    Inc(FData.Evidence[LId].Count);
  end;

  if FPosition > 0 then
  begin
    for LWidth := 1 to Integer(Min(Int64(FData.Limits.MaxSpan), FPosition)) do
    begin
      LPrev := Span(1, LWidth);
      if LPrev >= 0 then
      begin
        RecordFollowerByte(FData.Evidence[LPrev].NegSpace, AByte);
        if FPosition = LWidth then
        begin
          Inc(FData.Evidence[LPrev].StartContCount);
        end;
      end;
    end;
  end;
  if ALast then
  begin
    for LWidth := 1 to LMax do
    begin
      LId := FWindow[FHead][LWidth];
      if LId >= 0 then
      begin
        Inc(FData.Evidence[LId].EofCount);
        RecordEofExposure(FData.Evidence[LId].NegSpace);
      end;
    end;
  end;

  { Record each local suffix as a possible cue. Longer values use one
    immediate byte. Earlier conditions predict one byte or the terminal
    suffix, avoiding a distance x span product at every byte. }
  LStart := 1;
  if ALast then
  begin
    LStart := 0;
  end;
  for LWidth := LStart to LMax do
  begin
    if FPosition < LWidth then
    begin
      Break;
    end;
    LValue := Span(0, LWidth);
    LEnd := 1;
    if LWidth <= 1 then
    begin
      LEnd := FData.Limits.MaxSpan;
      if FPosition - LWidth < LEnd then
      begin
        LEnd := Integer(FPosition - LWidth) + 1;
      end;
    end;
    for LCueWidth := 1 to LEnd do
    begin
      LCue := Span(LWidth, LCueWidth);
      Observe(LCue, -1, LValue, LWidth, ALast);
    end;
    if (LWidth > 1) and not ALast then
    begin
      Continue;
    end;
    LCue := Span(LWidth, 1);
    if LCue < 0 then
    begin
      Continue;
    end;
    Inc(FSite);
    LHistory := FData.Limits.MaxDistance;
    if FPosition - LWidth < LHistory then
    begin
      LHistory := Integer(FPosition - LWidth);
    end;
    for LGap := 1 to LHistory do
    begin
      for LGivenWidth := 1 to Min(4, Min(LGap, FData.Limits.MaxSpan)) do
      begin
        LGiven := Span(LWidth + LGap - LGivenWidth + 1, LGivenWidth);
        if (LGiven < 0) or (FSeen[LGiven] = FSite) then
        begin
          Continue;
        end;
        FSeen[LGiven] := FSite;
        Observe(LCue, LGiven, LValue, LWidth, ALast);
      end;
    end;
  end;
  Inc(FPosition);
end;

procedure TLearner.ReadSource(const ASource: TLearningSource);
const
  CReadBufferBytes = 262144;
var
  LBuffer: TBytes;
  LHash: TSHA256;
  LDigest: AnsiString;
  LRead: Integer;
  LIndex: Integer;
  LLast: Byte;
  LSeekable: Boolean;
  LStartPos: Int64;
  LStreamSize: Int64;
begin
  if ASource.Stream = nil then
  begin
    raise EArgumentException.Create('Missing learning stream');
  end;
  LSeekable := False;
  LStartPos := 0;
  if ASource.Selected then
  begin
    try
      LStartPos := ASource.Stream.Position;
      LStreamSize := ASource.Stream.Size;
      if (LStartPos >= 0) and (LStreamSize >= LStartPos) and
        (ASource.Stream.Seek(LStartPos, soBeginning) = LStartPos) then
      begin
        LSeekable := True;
      end;
    except
      on EStreamError do
      begin
        LSeekable := False;
      end;
    end;
    FCorpus.BeginSource(FSource, LSeekable, LStartPos);
  end;
  SetLength(LBuffer, CReadBufferBytes);
  LHash.Init;
  FPosition := 0;
  LLast := 0;
  repeat
    LRead := ASource.Stream.Read(LBuffer[0], Length(LBuffer));
    if (LRead < 0) or (LRead > Length(LBuffer)) then
    begin
      raise EReadError.Create('Invalid stream read length');
    end;
    if LRead = 0 then
    begin
      Break;
    end;
    LHash.Update(@LBuffer[0], LRead);
    if ASource.Selected then
    begin
      if not LSeekable then
      begin
        FCorpus.Append(LBuffer[0], LRead);
      end;
      for LIndex := 0 to LRead - 1 do
      begin
        if FRecount then
        begin
          Break;
        end;
        if FData.SourceLengths[FSource] + LIndex > 0 then
        begin
          Consume(LLast, False);
          FRecount := (FData.SelectedBytes + LIndex >= 2048) and
            ((FData.PrunedEvidence > 0) or (FData.PrunedLinks > 0));
        end;
        LLast := LBuffer[LIndex];
      end;
      Inc(FData.SelectedBytes, LRead);
    end;
    Inc(FData.SourceLengths[FSource], LRead);
  until False;
  if ASource.Selected and not FRecount and (FData.SourceLengths[FSource] > 0) then
  begin
    Consume(LLast, True);
  end;
  LHash.Final;
  LHash.OutputHexa(LDigest);
  FData.SourceDigests[FSource] := LowerCase(LDigest);
end;

procedure TLearner.Finish;
var
  LIndex: Integer;
  LContext: Integer;
  LLink: Integer;
  LId: Integer;
  LKey: TKey;
begin
  for LIndex := 0 to FEnds.Count - 1 do
  begin
    LKey := FEnds.Keys[LIndex];
    LContext := FContexts.Locate(LKey.Left, LKey.Right, FData.Limits.MaxLinks);
    if LContext < 0 then
    begin
      Inc(FData.PrunedLinks, FEndCounts[LIndex].Ends);
      Continue;
    end;
    if LContext >= Length(FCounts) then
    begin
      SetLength(FCounts, Length(FContexts.Keys));
    end;
    Inc(FCounts[LContext].Trials, FEndCounts[LIndex].Ends);
    FCounts[LContext].Ends := FEndCounts[LIndex].Ends;
    FCounts[LContext].Contributions := FEndCounts[LIndex].Contributions;
  end;
  { Give positive-length continuations first call on the link budget. }
  for LIndex := 0 to FContexts.Count - 1 do
  begin
    if FCounts[LIndex].Ends = 0 then
    begin
      Continue;
    end;
    LLink := FLinks.Locate(LIndex, -1, FData.Limits.MaxLinks);
    if LLink < 0 then
    begin
      Inc(FData.PrunedLinks, FCounts[LIndex].Ends);
      Continue;
    end;
    if LLink >= Length(FData.LinkEvidence) then
    begin
      SetLength(FData.LinkEvidence, Length(FLinks.Keys));
    end;
    FData.LinkEvidence[LLink].Support := FCounts[LIndex].Ends;
    FData.LinkEvidence[LLink].Stops := FCounts[LIndex].Ends;
    FData.LinkEvidence[LLink].Contributions := FCounts[LIndex].Contributions;
  end;
  SetLength(FData.Evidence, FSpans.Count);
  SetLength(FData.LinkEvidence, FLinks.Count);
  for LIndex := 0 to FLinks.Count - 1 do
  begin
    LContext := FLinks.Keys[LIndex].Left;
    LKey := FContexts.Keys[LContext];
    FData.LinkEvidence[LIndex].Cue := FData.Evidence[LKey.Left].Span;
    if LKey.Right >= 0 then
    begin
      FData.LinkEvidence[LIndex].Given := FData.Evidence[LKey.Right].Span;
    end;
    LId := FLinks.Keys[LIndex].Right;
    if LId >= 0 then
    begin
      FData.LinkEvidence[LIndex].Value := FData.Evidence[LId].Span;
    end;
    FData.LinkEvidence[LIndex].Trials := FCounts[LContext].Trials;
  end;
end;

function CompareLink(const ALeft, ARight: TLinkEvidence): Integer;
begin
  if ALeft.Cue <> ARight.Cue then
  begin
    Result := Ord(ALeft.Cue > ARight.Cue) * 2 - 1;
  end
  else if ALeft.Given <> ARight.Given then
  begin
    Result := Ord(ALeft.Given > ARight.Given) * 2 - 1;
  end
  else
  begin
    Result := Ord(ALeft.Value > ARight.Value) - Ord(ALeft.Value < ARight.Value);
  end;
end;

function SpanBefore(const ALeft, ARight: TSpanEvidence): Boolean;
begin
  Result := (ALeft.Span < ARight.Span) or
    ((ALeft.Span = ARight.Span) and (Length(ALeft.Contributions) > 0) and
    (Length(ARight.Contributions) > 0) and
    (ALeft.Contributions[0].SourceIndex < ARight.Contributions[0].SourceIndex));
end;

function LinkBefore(const ALeft, ARight: TLinkEvidence): Boolean;
var
  LOrder: Integer;
begin
  LOrder := CompareLink(ALeft, ARight);
  Result := (LOrder < 0) or ((LOrder = 0) and (Length(ALeft.Contributions) > 0) and
    (Length(ARight.Contributions) > 0) and
    (ALeft.Contributions[0].SourceIndex < ARight.Contributions[0].SourceIndex));
end;

procedure SortSpans(var AItems: TSpanEvidenceList; const AFirst, ALast: Integer);
var
  I: Integer;
  J: Integer;
  LPivot: TSpanEvidence;
  LTemp: TSpanEvidence;
begin
  if AFirst >= ALast then
  begin
    Exit;
  end;
  I := AFirst;
  J := ALast;
  LPivot := AItems[(I + J) div 2];
  repeat
    while SpanBefore(AItems[I], LPivot) do
    begin
      Inc(I);
    end;
    while SpanBefore(LPivot, AItems[J]) do
    begin
      Dec(J);
    end;
    if I <= J then
    begin
      LTemp := AItems[I];
      AItems[I] := AItems[J];
      AItems[J] := LTemp;
      Inc(I);
      Dec(J);
    end;
  until I > J;
  SortSpans(AItems, AFirst, J);
  SortSpans(AItems, I, ALast);
end;

procedure SortLinks(var AItems: TLinkEvidenceList; const AFirst, ALast: Integer);
var
  I: Integer;
  J: Integer;
  LPivot: TLinkEvidence;
  LTemp: TLinkEvidence;
begin
  if AFirst >= ALast then
  begin
    Exit;
  end;
  I := AFirst;
  J := ALast;
  LPivot := AItems[(I + J) div 2];
  repeat
    while LinkBefore(AItems[I], LPivot) do
    begin
      Inc(I);
    end;
    while LinkBefore(LPivot, AItems[J]) do
    begin
      Dec(J);
    end;
    if I <= J then
    begin
      LTemp := AItems[I];
      AItems[I] := AItems[J];
      AItems[J] := LTemp;
      Inc(I);
      Dec(J);
    end;
  until I > J;
  SortLinks(AItems, AFirst, J);
  SortLinks(AItems, I, ALast);
end;

function EvidenceIndex(const AEvidence: TSpanEvidenceList;
  const ASpan: RawByteString): Integer;
var
  LLow: Integer;
  LHigh: Integer;
  LMid: Integer;
begin
  LLow := 0;
  LHigh := High(AEvidence);
  while LLow <= LHigh do
  begin
    LMid := (LLow + LHigh) div 2;
    if AEvidence[LMid].Span = ASpan then
    begin
      Exit(LMid);
    end;
    if AEvidence[LMid].Span < ASpan then
    begin
      LLow := LMid + 1;
    end
    else
    begin
      LHigh := LMid - 1;
    end;
  end;
  Result := -1;
end;

procedure Consolidate(var AData: TLearningResult; const ASources, ATargets: TIndices;
  out AGroup: TIndices; out APoints: TPositions);
const
  CScale = 1000000;
  CMinimumEdge = 350000;
  CMinimumAffinity = 700000;
var
  LEdges: TAttractions;
  LEdgeMulti: array of Boolean;
  LDistance: Integer;
  LPairs: TIndex;
  LMass: array of Int64;
  LContainment: array of Int64;
  LMultiMass: array of Int64;
  LMultiBridges: TIndices;
  LPair: Integer;
  LScore: Int64;
  LLatticeScore: Int64;
  LSize: TIndices;
  LChoice: TIndices;
  LTied: array of Boolean;
  LBest: array of Int64;
  LGroupSig: array of QWord;
  LNextSig: array of QWord;
  LInDeg: TIndices;
  LOutDeg: TIndices;
  LDistSrc: TIndices;
  LDistSink: TIndices;
  LFwdHead: TIndices;
  LFwdNext: TIndices;
  LFwdTo: TIndices;
  LRevHead: TIndices;
  LRevNext: TIndices;
  LRevTo: TIndices;
  LDirCount: Integer;
  LQueue: TIndices;
  LHead: Integer;
  LTail: Integer;
  LCurr: Integer;
  LEdgeIdx: Integer;
  LNextNode: Integer;
  LEdgeCount: Integer;
  LLimit: Integer;
  LIndex: Integer;
  LLeft: Integer;
  LRight: Integer;
  LWidth: Integer;
  LSpan: RawByteString;
  LChanged: Boolean;
  LRootToDense: TIndices;
  LDenseToRoot: TIndices;
  LDenseCount: Integer;
  LGroupPoints: TPositions;
  LGroupEdges: TAttractions;
  LGroupEdgeCount: Integer;
  LSig: QWord;
  LWlRound: Integer;
  LInSum: QWord;
  LInXor: QWord;
  LOutSum: QWord;
  LOutXor: QWord;
  LColor: QWord;

  procedure Attract(const ALeft, ARight: Integer; const ASupport: Int64;
    const AContainment: Boolean);
  var
    LWeight: Int64;
    LSupport: Int64;
    LScale: Int64;
    LMaximum: Int64;
  begin
    if (ALeft < 0) or (ARight < 0) or (ALeft = ARight) then
    begin
      Exit;
    end;
    LMaximum := Max(AData.Evidence[ALeft].Count, AData.Evidence[ARight].Count);
    { Fixed-point comparison keeps membership independent of x87 vs SSE
      intermediate rounding. Both endpoint frequencies discount hubs. }
    LScale := CScale;
    if AContainment then
    begin
      if (ASupport = 1) and (Length(AData.Evidence[ARight].Span) < 2) then
      begin
        Exit;
      end;
      LScale := 900000;
    end
    else if ASupport < 2 then
    begin
      Exit;
    end;
    LSupport := ASupport;
    while LMaximum > High(Int64) div CScale do
    begin
      LMaximum := LMaximum div 10;
      LSupport := LSupport div 10;
    end;
    LWeight := (LSupport * LScale) div LMaximum;
    if LWeight < 1000 then
    begin
      Exit;
    end;
    if LEdgeCount = Length(LEdges) then
    begin
      SetLength(LEdges, Max(64, LEdgeCount * 2));
      SetLength(LEdgeMulti, Length(LEdges));
    end;
    LEdges[LEdgeCount].Left := ALeft;
    LEdges[LEdgeCount].Right := ARight;
    LEdgeMulti[LEdgeCount] := AContainment and
      (Length(AData.Evidence[ALeft].Span) >= 2) and
      (Length(AData.Evidence[ARight].Span) >= 2);
    if AContainment then
    begin
      LWeight := -LWeight;
    end;
    LEdges[LEdgeCount].Weight := LWeight;
    Inc(LEdgeCount);
  end;

  procedure Consider(const ALeft, ARight: Integer; const AStrength: Int64);
  begin
    if AStrength > LBest[ALeft] then
    begin
      LBest[ALeft] := AStrength;
      LChoice[ALeft] := ARight;
      LTied[ALeft] := False;
    end
    else if AStrength = LBest[ALeft] then
    begin
      if LChoice[ALeft] < 0 then
      begin
        LChoice[ALeft] := ARight;
        LTied[ALeft] := False;
      end
      else if LGroupSig[ARight] < LGroupSig[LChoice[ALeft]] then
      begin
        LChoice[ALeft] := ARight;
        LTied[ALeft] := False;
      end
      else if (LGroupSig[ARight] = LGroupSig[LChoice[ALeft]]) and
        (ARight <> LChoice[ALeft]) then
      begin
        LTied[ALeft] := True;
      end;
    end;
  end;

  procedure AddDirected(const AFrom, ATo: Integer);
  begin
    if (AFrom < 0) or (ATo < 0) or (AFrom = ATo) then
    begin
      Exit;
    end;
    if LDirCount = Length(LFwdTo) then
    begin
      SetLength(LFwdTo, Max(64, LDirCount * 2));
      SetLength(LFwdNext, Length(LFwdTo));
      SetLength(LRevTo, Length(LFwdTo));
      SetLength(LRevNext, Length(LFwdTo));
    end;
    LFwdTo[LDirCount] := ATo;
    LFwdNext[LDirCount] := LFwdHead[AFrom] - 1;
    LFwdHead[AFrom] := LDirCount + 1;
    LRevTo[LDirCount] := AFrom;
    LRevNext[LDirCount] := LRevHead[ATo] - 1;
    LRevHead[ATo] := LDirCount + 1;
    Inc(LOutDeg[AFrom]);
    Inc(LInDeg[ATo]);
    Inc(LDirCount);
  end;

  procedure RunBfs(const AHeads, ANext, ATo, ADegZero: TIndices;
    var ADist: TIndices);
  var
    LI: Integer;
  begin
    SetLength(ADist, Length(AGroup));
    for LI := 0 to High(ADist) do
    begin
      ADist[LI] := 17;
    end;
    LHead := 0;
    LTail := 0;
    for LI := 0 to High(AGroup) do
    begin
      if ADegZero[LI] = 0 then
      begin
        ADist[LI] := 0;
        LQueue[LTail] := LI;
        Inc(LTail);
      end;
    end;
    while LHead < LTail do
    begin
      LCurr := LQueue[LHead];
      Inc(LHead);
      if ADist[LCurr] >= 16 then
      begin
        Continue;
      end;
      LEdgeIdx := AHeads[LCurr] - 1;
      while LEdgeIdx >= 0 do
      begin
        LNextNode := ATo[LEdgeIdx];
        if ADist[LNextNode] > ADist[LCurr] + 1 then
        begin
          ADist[LNextNode] := ADist[LCurr] + 1;
          LQueue[LTail] := LNextNode;
          Inc(LTail);
        end;
        LEdgeIdx := ANext[LEdgeIdx];
      end;
    end;
  end;

begin
  SetLength(AGroup, Length(AData.Evidence));
  SetLength(APoints, Length(AGroup));
  SetLength(LSize, Length(AGroup));
  SetLength(LBest, Length(AGroup));
  SetLength(LChoice, Length(AGroup));
  SetLength(LTied, Length(AGroup));
  SetLength(LGroupSig, Length(AGroup));
  SetLength(LNextSig, Length(AGroup));
  SetLength(LInDeg, Length(AGroup));
  SetLength(LOutDeg, Length(AGroup));
  SetLength(LFwdHead, Length(AGroup));
  SetLength(LRevHead, Length(AGroup));
  SetLength(LQueue, Length(AGroup));
  LLimit := Min(128, Max(8, Ceil(Sqrt(Length(AGroup)))));
  if Length(AGroup) > 2 then
  begin
    LLimit := Min(LLimit, Length(AGroup) - 1);
  end;
  LEdgeCount := 0;
  LDirCount := 0;
  for LIndex := 0 to High(AGroup) do
  begin
    AGroup[LIndex] := LIndex;
    LSize[LIndex] := 1;
    LSpan := AData.Evidence[LIndex].Span;
    LWidth := Length(LSpan) - 1;
    if LWidth > 0 then
    begin
      LLeft := EvidenceIndex(AData.Evidence, Copy(LSpan, 1, LWidth));
      Attract(LIndex, LLeft, AData.Evidence[LIndex].Count, True);
      AddDirected(LLeft, LIndex);
      if Copy(LSpan, 1, LWidth) <> Copy(LSpan, 2, LWidth) then
      begin
        LRight := EvidenceIndex(AData.Evidence, Copy(LSpan, 2, LWidth));
        Attract(LIndex, LRight, AData.Evidence[LIndex].Count, True);
        AddDirected(LRight, LIndex);
      end;
    end;
  end;
  for LIndex := 0 to High(AData.LinkEvidence) do
  begin
    if (AData.LinkEvidence[LIndex].Given = '') and
      (Length(AData.LinkEvidence[LIndex].Cue) = 1) and
      (Length(AData.LinkEvidence[LIndex].Value) = 1) then
    begin
      Attract(ASources[LIndex], ATargets[LIndex],
        AData.LinkEvidence[LIndex].Support, False);
      AddDirected(ASources[LIndex], ATargets[LIndex]);
    end;
  end;
  { Relabeling-invariant 2-round Weisfeiler-Leman structural coordinates
    derived purely from graph topology (span length, in/out degrees, BFS
    source/sink distances, and order-invariant neighbor color multisets). }
  RunBfs(LFwdHead, LFwdNext, LFwdTo, LInDeg, LDistSrc);
  RunBfs(LRevHead, LRevNext, LRevTo, LOutDeg, LDistSink);
  for LIndex := 0 to High(AGroup) do
  begin
    LSig := MixSignature(QWord(Length(AData.Evidence[LIndex].Span)),
      QWord(LInDeg[LIndex]));
    LSig := MixSignature(LSig, QWord(LOutDeg[LIndex]));
    LSig := MixSignature(LSig, QWord(LDistSrc[LIndex]));
    LSig := MixSignature(LSig, QWord(LDistSink[LIndex]));
    LGroupSig[LIndex] := LSig;
  end;
  for LWlRound := 1 to 2 do
  begin
    for LIndex := 0 to High(AGroup) do
    begin
      LInSum := 0;
      LInXor := 0;
      LEdgeIdx := LRevHead[LIndex] - 1;
      while LEdgeIdx >= 0 do
      begin
        LColor := MixSignature(QWord($9E3779B97F4A7C15),
          LGroupSig[LRevTo[LEdgeIdx]]);
        LInSum := AddWrap64(LInSum, LColor);
        LInXor := LInXor xor LColor;
        LEdgeIdx := LRevNext[LEdgeIdx];
      end;
      LOutSum := 0;
      LOutXor := 0;
      LEdgeIdx := LFwdHead[LIndex] - 1;
      while LEdgeIdx >= 0 do
      begin
        LColor := MixSignature(QWord($BF58476D1CE4E5B9),
          LGroupSig[LFwdTo[LEdgeIdx]]);
        LOutSum := AddWrap64(LOutSum, LColor);
        LOutXor := LOutXor xor LColor;
        LEdgeIdx := LFwdNext[LEdgeIdx];
      end;
      LSig := MixSignature(LGroupSig[LIndex], LInSum);
      LSig := MixSignature(LSig, LInXor);
      LSig := MixSignature(LSig, LOutSum);
      LSig := MixSignature(LSig, LOutXor);
      LNextSig[LIndex] := LSig;
    end;
    for LIndex := 0 to High(AGroup) do
    begin
      LGroupSig[LIndex] := LNextSig[LIndex];
    end;
  end;
  for LIndex := 0 to High(AGroup) do
  begin
    APoints[LIndex] := StructuralAnchor(LGroupSig[LIndex]);
  end;

  SetLength(LEdges, LEdgeCount);
  SetLength(LEdgeMulti, LEdgeCount);
  RelaxPositions(APoints, LEdges);
  { Mutual best-neighbour agglomeration. Recompute neighbours and contracted
    centroid forces after every disjoint round. Rebuild from counts on each new
    revision so contrary evidence can separate a previously joined community. }
  SetLength(LMass, LEdgeCount);
  SetLength(LContainment, LEdgeCount);
  SetLength(LMultiMass, LEdgeCount);
  SetLength(LMultiBridges, LEdgeCount);
  SetLength(LRootToDense, Length(AGroup));
  SetLength(LDenseToRoot, Length(AGroup));
  repeat
    LChanged := False;
    LPairs := Default(TIndex);
    for LIndex := 0 to High(AGroup) do
    begin
      LBest[LIndex] := 0;
      LChoice[LIndex] := -1;
      LTied[LIndex] := False;
    end;
    for LIndex := 0 to LEdgeCount - 1 do
    begin
      if Abs(LEdges[LIndex].Weight) < CMinimumEdge then
      begin
        Continue;
      end;
      LLeft := AGroup[LEdges[LIndex].Left];
      LRight := AGroup[LEdges[LIndex].Right];
      if (LLeft = LRight) or (LSize[LLeft] + LSize[LRight] > LLimit) then
      begin
        Continue;
      end;
      LPair := LPairs.Locate(Min(LLeft, LRight), Max(LLeft, LRight), LEdgeCount);
      { An extension can describe the very same observation as a byte
        transition. Its strongest containment is an alternative witness, while
        multiple distinct multi-byte containment bridges form a dense lattice. }
      if LEdges[LIndex].Weight < 0 then
      begin
        LContainment[LPair] := Max(LContainment[LPair], -LEdges[LIndex].Weight);
        if LEdgeMulti[LIndex] then
        begin
          Inc(LMultiMass[LPair], -LEdges[LIndex].Weight);
          Inc(LMultiBridges[LPair]);
        end;
      end
      else
      begin
        Inc(LMass[LPair], LEdges[LIndex].Weight);
      end;
    end;
    for LPair := 0 to LPairs.Count - 1 do
    begin
      LLeft := LPairs.Keys[LPair].Left;
      LRight := LPairs.Keys[LPair].Right;
      { Several moderate connections can reinforce one another. A lone
        bridge cannot keep absorbing an arbitrarily long chain. }
      LScore := 2 * Max(LMass[LPair], LContainment[LPair]) div
        Max(2, Max(LSize[LLeft], LSize[LRight]));
      if LMultiBridges[LPair] >= 2 then
      begin
        LLatticeScore := (2 * LMultiMass[LPair]) div
          Max(2, LSize[LLeft] + LSize[LRight]);
        if LLatticeScore > LScore then
        begin
          LScore := LLatticeScore;
        end;
      end;
      LContainment[LPair] := 0;
      LMass[LPair] := 0;
      LMultiMass[LPair] := 0;
      LMultiBridges[LPair] := 0;
      if LScore >= CMinimumAffinity then
      begin
        { Neighbours must actually meet in the embedding. Among eligible
          partners prefer the stronger, closer centroid on both sides. }
        LDistance := IslandDistance(APoints[LLeft], APoints[LRight]);
        if LDistance > CScale then
        begin
          Continue;
        end;
        LScore := (LScore * CScale) div (CScale + LDistance);
        Consider(LLeft, LRight, LScore);
        Consider(LRight, LLeft, LScore);
      end;
    end;
    for LLeft := 0 to High(AGroup) do
    begin
      if LTied[LLeft] then
      begin
        Continue;
      end;
      LRight := LChoice[LLeft];
      if (LRight > LLeft) and (not LTied[LRight]) and
        (LChoice[LRight] = LLeft) then
      begin
        APoints[LLeft] := Centroid(APoints[LLeft], APoints[LRight],
          LSize[LLeft], LSize[LRight]);
        if LGroupSig[LLeft] <= LGroupSig[LRight] then
        begin
          LGroupSig[LLeft] := MixSignature(LGroupSig[LLeft], LGroupSig[LRight]);
        end
        else
        begin
          LGroupSig[LLeft] := MixSignature(LGroupSig[LRight], LGroupSig[LLeft]);
        end;
        AGroup[LRight] := LLeft;
        Inc(LSize[LLeft], LSize[LRight]);
        Inc(AData.Consolidated);
        LChanged := True;
      end;
    end;
    if LChanged then
    begin
      Inc(AData.ConsolidationRounds);
      LDenseCount := 0;
      for LIndex := 0 to High(AGroup) do
      begin
        AGroup[LIndex] := AGroup[AGroup[LIndex]];
        LRootToDense[LIndex] := -1;
      end;
      for LIndex := 0 to High(AGroup) do
      begin
        if AGroup[LIndex] = LIndex then
        begin
          LRootToDense[LIndex] := LDenseCount;
          LDenseToRoot[LDenseCount] := LIndex;
          Inc(LDenseCount);
        end;
      end;
      { Recompute neighboring forces on contracted community centroids. }
      SetLength(LGroupPoints, LDenseCount);
      for LIndex := 0 to LDenseCount - 1 do
      begin
        LGroupPoints[LIndex] := APoints[LDenseToRoot[LIndex]];
      end;
      LGroupEdges := nil;
      LGroupEdgeCount := 0;
      LPairs := Default(TIndex);
      for LIndex := 0 to LEdgeCount - 1 do
      begin
        LLeft := LRootToDense[AGroup[LEdges[LIndex].Left]];
        LRight := LRootToDense[AGroup[LEdges[LIndex].Right]];
        if (LLeft < 0) or (LRight < 0) or (LLeft = LRight) then
        begin
          Continue;
        end;
        LPair := LPairs.Locate(Min(LLeft, LRight), Max(LLeft, LRight),
          LEdgeCount);
        if LPair >= LGroupEdgeCount then
        begin
          if LGroupEdgeCount = Length(LGroupEdges) then
          begin
            SetLength(LGroupEdges, Max(32, LGroupEdgeCount * 2));
          end;
          LGroupEdges[LGroupEdgeCount].Left := Min(LLeft, LRight);
          LGroupEdges[LGroupEdgeCount].Right := Max(LLeft, LRight);
          LGroupEdges[LGroupEdgeCount].Weight := Abs(LEdges[LIndex].Weight);
          Inc(LGroupEdgeCount);
        end
        else
        begin
          LGroupEdges[LPair].Weight := Max(LGroupEdges[LPair].Weight,
            Abs(LEdges[LIndex].Weight));
        end;
      end;
      SetLength(LGroupEdges, LGroupEdgeCount);
      if LGroupEdgeCount > 0 then
      begin
        RelaxPositionsPasses(LGroupPoints, LGroupEdges, 4);
        for LIndex := 0 to LDenseCount - 1 do
        begin
          APoints[LDenseToRoot[LIndex]] := LGroupPoints[LIndex];
        end;
      end;
    end;
  until not LChanged;
end;

procedure Materialize(var AData: TLearningResult);
var
  LGroup: TIndices;
  LPoints: TPositions;
  LSource: TIndices;
  LTarget: TIndices;
  LRoot: TIndices;
  LSizes: TIndices;
  LLinks: TIndices;
  LIndex: Integer;
  LLinkIndex: Integer;
  LOwner: Integer;
  LLink: TIslandLink;
begin
  SetLength(LSource, Length(AData.LinkEvidence));
  SetLength(LTarget, Length(AData.LinkEvidence));
  for LIndex := 0 to High(LSource) do
  begin
    LSource[LIndex] := EvidenceIndex(AData.Evidence, AData.LinkEvidence[LIndex].Cue);
    if AData.LinkEvidence[LIndex].Value = '' then
    begin
      LTarget[LIndex] := LSource[LIndex];
    end
    else
    begin
      LTarget[LIndex] := EvidenceIndex(AData.Evidence, AData.LinkEvidence[LIndex].Value);
    end;
    if (LSource[LIndex] < 0) or (LTarget[LIndex] < 0) then
    begin
      raise EInvalidOperation.Create('Missing endpoint in training evidence');
    end;
  end;
  Consolidate(AData, LSource, LTarget, LGroup, LPoints);
  SetLength(AData.Islands, Length(AData.Evidence) - AData.Consolidated);
  SetLength(LRoot, Length(LGroup));
  SetLength(LSizes, Length(AData.Islands));
  SetLength(LLinks, Length(AData.Islands));
  LOwner := 0;
  for LIndex := 0 to High(LGroup) do
  begin
    if LGroup[LIndex] = LIndex then
    begin
      LRoot[LIndex] := LOwner;
      AData.Islands[LOwner].Id := LOwner + 1;
      AData.Islands[LOwner].Position := LPoints[LIndex];
      Inc(LOwner);
    end;
    LGroup[LIndex] := LRoot[LGroup[LIndex]];
    Inc(LSizes[LGroup[LIndex]]);
  end;
  for LIndex := 0 to High(LSource) do
  begin
    Inc(LLinks[LGroup[LSource[LIndex]]]);
  end;
  for LIndex := 0 to High(AData.Islands) do
  begin
    SetLength(AData.Islands[LIndex].Spans, LSizes[LIndex]);
    SetLength(AData.Islands[LIndex].Links, LLinks[LIndex]);
    AData.LargestIsland := Max(AData.LargestIsland, LSizes[LIndex]);
    LSizes[LIndex] := 0;
    LLinks[LIndex] := 0;
  end;
  for LIndex := 0 to High(LGroup) do
  begin
    LOwner := LGroup[LIndex];
    AData.Islands[LOwner].Spans[LSizes[LOwner]] := AData.Evidence[LIndex].Span;
    Inc(LSizes[LOwner]);
  end;
  LLink := Default(TIslandLink);
  for LIndex := 0 to High(LSource) do
  begin
    LOwner := LGroup[LSource[LIndex]];
    LLink.Target := LGroup[LTarget[LIndex]] + 1;
    LLink.Cue := AData.LinkEvidence[LIndex].Cue;
    LLink.Given := AData.LinkEvidence[LIndex].Given;
    LLink.ExactDistance := AData.Adaptive and (LLink.Given <> '') and
      (Length(LLink.Given) = 1);
    LLink.MaxDistance := AData.Limits.MaxDistance;
    if LLink.ExactDistance then
    begin
      LLink.MaxDistance := Min(2, LLink.MaxDistance);
    end;
    LLink.Value := AData.LinkEvidence[LIndex].Value;
    LLink.Support := AData.LinkEvidence[LIndex].Support;
    LLink.Stops := AData.LinkEvidence[LIndex].Stops;
    LLink.Conflict := AData.LinkEvidence[LIndex].Trials - LLink.Support;
    if LLink.Conflict < 0 then
    begin
      raise EInvalidOperation.Create('Inconsistent context denominator');
    end;
    AData.Islands[LOwner].Links[LLinks[LOwner]] := LLink;
    Inc(LLinks[LOwner]);
  end;
  AData.RevTotalStop := 0;
  AData.RevTotalCont := 0;
  for LIndex := 0 to High(AData.Islands) do
  begin
    AData.Islands[LIndex].Flux := Default(TKirchhoffFlux);
    AData.Islands[LIndex].Glue := Default(TFragmentGlueFlux);
    AData.Islands[LIndex].NegSpace := Default(TNegativeSpaceMask);
    AData.Islands[LIndex].FluxLegacySynthesized := False;
  end;
  for LIndex := 0 to High(LGroup) do
  begin
    LOwner := LGroup[LIndex];
    Inc(AData.Islands[LOwner].Flux.SinkFlux, AData.Evidence[LIndex].EofCount);
    Inc(AData.Islands[LOwner].Flux.HeuristicLeakFlux,
      AData.Evidence[LIndex].HeuristicLeakFlux);
    Inc(AData.Islands[LOwner].Flux.LeakFlux,
      AData.Evidence[LIndex].PrunedOutFlux +
      AData.Evidence[LIndex].HeuristicLeakFlux);
    if (AData.Evidence[LIndex].EofCount > 0) and
      (AData.Evidence[LIndex].StartContCount > 0) then
    begin
      Inc(AData.Islands[LOwner].Glue.StartGlueFlux,
        AData.Evidence[LIndex].StartContCount);
    end;
    if AData.Evidence[LIndex].MaxSingleLeakTail >
      AData.Islands[LOwner].Glue.MaxSingleLeakTail then
    begin
      AData.Islands[LOwner].Glue.MaxSingleLeakTail :=
        AData.Evidence[LIndex].MaxSingleLeakTail;
    end;
    AData.Islands[LOwner].NegSpace := MergeNegativeSpace(
      AData.Islands[LOwner].NegSpace, AData.Evidence[LIndex].NegSpace);
  end;
  for LIndex := 0 to High(AData.Islands) do
  begin
    for LLinkIndex := 0 to High(AData.Islands[LIndex].Links) do
    begin
      if AData.Islands[LIndex].Links[LLinkIndex].Value <> '' then
      begin
        Inc(AData.Islands[LIndex].Flux.OutFlux,
          AData.Islands[LIndex].Links[LLinkIndex].Support);
      end;
    end;
    AData.Islands[LIndex].Flux.InFlux :=
      AData.Islands[LIndex].Flux.OutFlux +
      AData.Islands[LIndex].Flux.SinkFlux +
      AData.Islands[LIndex].Flux.LeakFlux;
    Inc(AData.RevTotalStop, AData.Islands[LIndex].Flux.SinkFlux);
    Inc(AData.RevTotalCont, AData.Islands[LIndex].Flux.OutFlux);
  end;
end;

function TLearner.Learn(const ASources: array of TLearningSource;
  const ALimits: TLearningLimits): TLearningResult;
var
  LIndex: Integer;

  procedure BindSources(var AItems: TSourceContributions);
  var
    I: Integer;
    LId: Integer;
  begin
    for I := 0 to High(AItems) do
    begin
      LId := AItems[I].SourceIndex;
      AItems[I].ContentId := ASources[LId].ContentId;
      AItems[I].SourceDigest := FData.SourceDigests[LId];
    end;
  end;

begin
  FData.Limits := EffectiveLearningLimits(ALimits);
  SetLength(FWindow, 2 * FData.Limits.MaxSpan + FData.Limits.MaxDistance + 1);
  SetLength(FData.SourceLengths, Length(ASources));
  SetLength(FData.SourceDigests, Length(ASources));
  FCorpus := TCorpus.Create;
  try
    for LIndex := 0 to High(ASources) do
    begin
      FSource := LIndex;
      ReadSource(ASources[LIndex]);
    end;
    if FRecount or ((FData.SelectedBytes >= 2048) and
      ((FData.PrunedEvidence > 0) or (FData.PrunedLinks > 0))) then
    begin
      FCounts := nil;
      FEndCounts := nil;
      FContexts := Default(TIndex);
      FSpans := Default(TIndex);
      FLinks := Default(TIndex);
      FEnds := Default(TIndex);
      FCorpus.Recount(FData, ASources);
    end
    else
    begin
      Finish;
    end;
  finally
    FreeAndNil(FCorpus);
  end;
  for LIndex := 0 to High(FData.Evidence) do
  begin
    BindSources(FData.Evidence[LIndex].Contributions);
  end;
  for LIndex := 0 to High(FData.LinkEvidence) do
  begin
    BindSources(FData.LinkEvidence[LIndex].Contributions);
  end;
  SortSpans(FData.Evidence, 0, High(FData.Evidence));
  SortLinks(FData.LinkEvidence, 0, High(FData.LinkEvidence));
  Result := FData;
end;

function LearnIslands(const ASources: array of TLearningSource;
  const ALimits: TLearningLimits): TLearningResult;
var
  LLearner: TLearner;
begin
  LLearner := TLearner.Create;
  try
    Result := LLearner.Learn(ASources, ALimits);
  finally
    LLearner.Free;
  end;
  Materialize(Result);
end;

function MergeLearningResults(const AResults: array of TLearningResult): TLearningResult;
var
  LPart: TLearningResult;
  LSource: Integer;
  LBase: Integer;
  LSpan: TSpanEvidence;
  LLink: TLinkEvidence;
  LCount: Integer;
  LLinkCount: Integer;
  LIndex: Integer;
  LWrite: Integer;
  LEnd: Integer;
  LTotal: Int64;
  LSpans: TSpanEvidenceList;
  LLinks: TLinkEvidenceList;

  procedure AppendTrace(var ATarget: TSourceContributions;
    const AItems: TSourceContributions; const AOrdinal: Int64);
  var
    I: Integer;
    LAt: Integer;
  begin
    for I := 0 to High(AItems) do
    begin
      LAt := Length(ATarget);
      if LAt >= Result.Limits.MaxProvenance then
      begin
        Inc(Result.DroppedProvenance);
        Continue;
      end;
      SetLength(ATarget, LAt + 1);
      ATarget[LAt] := AItems[I];
      ATarget[LAt].OccurrenceOrdinal := AOrdinal + I;
    end;
  end;

  procedure Rebase(var AItems: TSourceContributions);
  var
    I: Integer;
  begin
    AItems := Copy(AItems);
    for I := 0 to High(AItems) do
    begin
      Inc(AItems[I].SourceIndex, LBase);
    end;
  end;

begin
  Result := Default(TLearningResult);
  if Length(AResults) = 0 then
  begin
    Exit;
  end;
  Result.Limits := AResults[0].Limits;
  LCount := 0;
  LLinkCount := 0;
  LBase := 0;
  for LPart in AResults do
  begin
    if LPart.Adaptive or (LPart.PrunedEvidence <> 0) or (LPart.PrunedLinks <> 0) or
      not CompareMem(@LPart.Limits, @Result.Limits, SizeOf(TLearningLimits) - SizeOf(Integer)) then
    begin
      raise EInvalidOperation.Create('Exact merge requires equal limits and unpruned inputs');
    end;
    Inc(LCount, Length(LPart.Evidence));
    Inc(LLinkCount, Length(LPart.LinkEvidence));
    Inc(LBase, Length(LPart.SourceLengths));
  end;
  SetLength(LSpans, LCount);
  SetLength(LLinks, LLinkCount);
  SetLength(Result.SourceLengths, LBase);
  SetLength(Result.SourceDigests, LBase);
  LCount := 0;
  LLinkCount := 0;
  LBase := 0;
  for LPart in AResults do
  begin
    for LSource := 0 to High(LPart.SourceLengths) do
    begin
      Result.SourceLengths[LBase + LSource] := LPart.SourceLengths[LSource];
      Result.SourceDigests[LBase + LSource] := LPart.SourceDigests[LSource];
    end;
    Inc(Result.SelectedBytes, LPart.SelectedBytes);
    Inc(Result.SpanObservations, LPart.SpanObservations);
    Inc(Result.PairObservations, LPart.PairObservations);
    Inc(Result.JointObservations, LPart.JointObservations);
    Inc(Result.DroppedProvenance, LPart.DroppedProvenance);
    for LSpan in LPart.Evidence do
    begin
      LSpans[LCount] := LSpan;
      Rebase(LSpans[LCount].Contributions);
      Inc(LCount);
    end;
    for LLink in LPart.LinkEvidence do
    begin
      LLinks[LLinkCount] := LLink;
      Rebase(LLinks[LLinkCount].Contributions);
      Inc(LLinkCount);
    end;
    Inc(LBase, Length(LPart.SourceLengths));
  end;
  SortSpans(LSpans, 0, High(LSpans));
  SortLinks(LLinks, 0, High(LLinks));
  SetLength(Result.Evidence, Min(LCount, Result.Limits.MaxEvidence));
  SetLength(Result.LinkEvidence, Min(LLinkCount, Result.Limits.MaxLinks));
  LWrite := -1;
  for LSpan in LSpans do
  begin
    if (LWrite < 0) or (Result.Evidence[LWrite].Span <> LSpan.Span) then
    begin
      Inc(LWrite);
      if LWrite >= Length(Result.Evidence) then
      begin
        raise EInvalidOperation.Create('Merge exceeds global span budget. Rebuild selection');
      end;
      Result.Evidence[LWrite].Span := LSpan.Span;
    end;
    AppendTrace(Result.Evidence[LWrite].Contributions, LSpan.Contributions,
      Result.Evidence[LWrite].Count);
    Inc(Result.Evidence[LWrite].Count, LSpan.Count);
    Inc(Result.Evidence[LWrite].EofCount, LSpan.EofCount);
    Inc(Result.Evidence[LWrite].PrunedOutFlux, LSpan.PrunedOutFlux);
    Inc(Result.Evidence[LWrite].HeuristicLeakFlux, LSpan.HeuristicLeakFlux);
    if LSpan.MaxSingleLeakTail > Result.Evidence[LWrite].MaxSingleLeakTail then
    begin
      Result.Evidence[LWrite].MaxSingleLeakTail := LSpan.MaxSingleLeakTail;
    end;
    Inc(Result.Evidence[LWrite].StartContCount, LSpan.StartContCount);
    Result.Evidence[LWrite].NegSpace := MergeNegativeSpace(
      Result.Evidence[LWrite].NegSpace, LSpan.NegSpace);
  end;
  SetLength(Result.Evidence, LWrite + 1);
  LWrite := -1;
  for LLink in LLinks do
  begin
    if (LWrite < 0) or (CompareLink(Result.LinkEvidence[LWrite], LLink) <> 0) then
    begin
      Inc(LWrite);
      if LWrite >= Length(Result.LinkEvidence) then
      begin
        raise EInvalidOperation.Create('Merge exceeds global link budget. Rebuild selection');
      end;
      Result.LinkEvidence[LWrite].Cue := LLink.Cue;
      Result.LinkEvidence[LWrite].Given := LLink.Given;
      Result.LinkEvidence[LWrite].Value := LLink.Value;
    end;
    AppendTrace(Result.LinkEvidence[LWrite].Contributions, LLink.Contributions,
      Result.LinkEvidence[LWrite].Support);
    Inc(Result.LinkEvidence[LWrite].Support, LLink.Support);
    Inc(Result.LinkEvidence[LWrite].Stops, LLink.Stops);
  end;
  SetLength(Result.LinkEvidence, LWrite + 1);
  LIndex := 0;
  while LIndex <= LWrite do
  begin
    LEnd := LIndex;
    LTotal := 0;
    while (LEnd <= LWrite) and
      (Result.LinkEvidence[LEnd].Cue = Result.LinkEvidence[LIndex].Cue) and
      (Result.LinkEvidence[LEnd].Given = Result.LinkEvidence[LIndex].Given) do
    begin
      if Length(Result.LinkEvidence[LEnd].Value) <= 1 then
      begin
        Inc(LTotal, Result.LinkEvidence[LEnd].Support);
      end;
      Inc(LEnd);
    end;
    while LIndex < LEnd do
    begin
      Result.LinkEvidence[LIndex].Trials := LTotal;
      Inc(LIndex);
    end;
  end;
  Materialize(Result);
end;

function FindSpanEvidence(const AResult: TLearningResult;
  const ASpan: RawByteString; out AEvidence: TSpanEvidence): Boolean;
var
  LIndex: Integer;
begin
  LIndex := EvidenceIndex(AResult.Evidence, ASpan);
  Result := LIndex >= 0;
  if Result then
  begin
    AEvidence := AResult.Evidence[LIndex];
  end
  else
  begin
    AEvidence := Default(TSpanEvidence);
  end;
end;

function FindIsland(const AIslands: TMuseIslands; const ASpan: RawByteString;
  out AIslandIndex: Integer): Boolean;
var
  LIsland: Integer;
  LSpan: Integer;
begin
  for LIsland := 0 to High(AIslands) do
  begin
    for LSpan := 0 to High(AIslands[LIsland].Spans) do
    begin
      if AIslands[LIsland].Spans[LSpan] = ASpan then
      begin
        AIslandIndex := LIsland;
        Exit(True);
      end;
    end;
  end;
  AIslandIndex := -1;
  Result := False;
end;

function DisableLink(var AIslands: TMuseIslands; const AIslandIndex,
  ALinkIndex: Integer): TLinkIntervention;
begin
  if (AIslandIndex < 0) or (AIslandIndex > High(AIslands)) or
    (ALinkIndex < 0) or (ALinkIndex > High(AIslands[AIslandIndex].Links)) then
  begin
    raise EArgumentOutOfRangeException.Create('Link intervention is out of range');
  end;
  AIslands := Copy(AIslands);
  AIslands[AIslandIndex].Links := Copy(AIslands[AIslandIndex].Links);
  Result := Default(TLinkIntervention);
  Result.Active := True;
  Result.IslandId := AIslands[AIslandIndex].Id;
  Result.IslandIndex := AIslandIndex;
  Result.LinkIndex := ALinkIndex;
  Result.Link := AIslands[AIslandIndex].Links[ALinkIndex];
  AIslands[AIslandIndex].Links[ALinkIndex].Support := 0;
  AIslands[AIslandIndex].Links[ALinkIndex].Conflict := 0;
  AIslands[AIslandIndex].Links[ALinkIndex].Stops := 0;
  if (not AIslands[AIslandIndex].FluxLegacySynthesized) and
    (Result.Link.Value <> '') and (Result.Link.Support > 0) and
    (AIslands[AIslandIndex].Flux.OutFlux >= Result.Link.Support) then
  begin
    Dec(AIslands[AIslandIndex].Flux.OutFlux, Result.Link.Support);
    Inc(AIslands[AIslandIndex].Flux.LeakFlux, Result.Link.Support);
  end;
end;

procedure RestoreLink(var AIslands: TMuseIslands;
  var AIntervention: TLinkIntervention);
begin
  if not AIntervention.Active then
  begin
    raise EInvalidOperation.Create('Link intervention is not active');
  end;
  if (AIntervention.IslandIndex < 0) or
    (AIntervention.IslandIndex > High(AIslands)) or
    (AIntervention.LinkIndex < 0) or
    (AIntervention.LinkIndex >
      High(AIslands[AIntervention.IslandIndex].Links)) then
  begin
    raise EInvalidOperation.Create('Link intervention target changed');
  end;
  if (AIslands[AIntervention.IslandIndex].Id <> AIntervention.IslandId) or
    (AIslands[AIntervention.IslandIndex].Links[AIntervention.LinkIndex].Support <> 0) or
    (AIslands[AIntervention.IslandIndex].Links[AIntervention.LinkIndex].Cue <>
      AIntervention.Link.Cue) or
    (AIslands[AIntervention.IslandIndex].Links[AIntervention.LinkIndex].Given <>
      AIntervention.Link.Given) or
    (AIslands[AIntervention.IslandIndex].Links[AIntervention.LinkIndex].Value <>
      AIntervention.Link.Value) or
    (AIslands[AIntervention.IslandIndex].Links[AIntervention.LinkIndex].ExactDistance <>
      AIntervention.Link.ExactDistance) or
    (AIslands[AIntervention.IslandIndex].Links[AIntervention.LinkIndex].MaxDistance <>
      AIntervention.Link.MaxDistance) or
    (AIslands[AIntervention.IslandIndex].Links[AIntervention.LinkIndex].Target <>
      AIntervention.Link.Target) then
  begin
    raise EInvalidOperation.Create('Mismatched ablation identity');
  end;
  AIslands := Copy(AIslands);
  AIslands[AIntervention.IslandIndex].Links :=
    Copy(AIslands[AIntervention.IslandIndex].Links);
  AIslands[AIntervention.IslandIndex].Links[AIntervention.LinkIndex] :=
    AIntervention.Link;
  if (not AIslands[AIntervention.IslandIndex].FluxLegacySynthesized) and
    (AIntervention.Link.Value <> '') and (AIntervention.Link.Support > 0) and
    (AIslands[AIntervention.IslandIndex].Flux.LeakFlux >=
    AIntervention.Link.Support) then
  begin
    Inc(AIslands[AIntervention.IslandIndex].Flux.OutFlux,
      AIntervention.Link.Support);
    Dec(AIslands[AIntervention.IslandIndex].Flux.LeakFlux,
      AIntervention.Link.Support);
  end;
  AIntervention.Active := False;
end;

end.
