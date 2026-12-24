(*
Copyright (c) 2026 mr-highball
SPDX-License-Identifier: LicenseRef-Muse-NC-1.0
Muse - noncommercial research and use with attribution.
Commercial use requires written permission. See LICENSE and NOTICE.md.
*)
program MuseAdaptiveChecks;

{$mode delphi}
{$H+}

uses
  {$IFDEF UNIX}
  cthreads,
  {$ENDIF}
  Classes,
  SysUtils,
  muse.learning,
  muse.spatial,
  muse.model;

const
  CSelectedSources = 24;
  CSourceBytes = 60000;
  CPrefixBytes = 2048;

procedure Check(const ACondition: Boolean; const AMessage: String);
begin
  if not ACondition then
  begin
    raise Exception.Create(AMessage);
  end;
end;

function SourceStream(const ASource: Integer; const ALateHeavy: Boolean): TStream;
var
  LByte: Byte;
  LIndex: Integer;
  LStream: TMemoryStream;
begin
  LStream := TMemoryStream.Create;
  for LIndex := 0 to CSourceBytes - 2 do
  begin
    if LIndex < CPrefixBytes then
    begin
      LByte := Ord('a') + Byte((LIndex * 5 + ASource * 3) and $0F);
    end
    else if ALateHeavy and (LIndex >= 10000) then
    begin
      case LIndex mod 3 of
        0: LByte := Ord('X');
        1: LByte := Ord('Y');
      else
        LByte := Ord('Z');
      end;
    end
    else
    begin
      LByte := Ord('A');
    end;
    LStream.WriteBuffer(LByte, 1);
  end;
  LByte := Ord('B');
  LStream.WriteBuffer(LByte, 1);
  LStream.Position := 0;
  Result := LStream;
end;

function ExcludedStream: TStream;
var
  LBuffer: array[0..4095] of Byte;
  LLeft: Integer;
  LStream: TMemoryStream;
begin
  FillChar(LBuffer, SizeOf(LBuffer), Ord('Q'));
  LStream := TMemoryStream.Create;
  LLeft := 200000;
  while LLeft > 0 do
  begin
    if LLeft < SizeOf(LBuffer) then
    begin
      LStream.WriteBuffer(LBuffer[0], LLeft);
      LLeft := 0;
    end
    else
    begin
      LStream.WriteBuffer(LBuffer[0], SizeOf(LBuffer));
      Dec(LLeft, SizeOf(LBuffer));
    end;
  end;
  LStream.Position := 0;
  Result := LStream;
end;

procedure OpenSources(out ASources: array of TLearningSource);
var
  LIndex: Integer;
begin
  for LIndex := 0 to CSelectedSources - 1 do
  begin
    ASources[LIndex].ContentId := 'selected-' + IntToStr(LIndex);
    ASources[LIndex].Selected := True;
    ASources[LIndex].Stream := SourceStream(LIndex,
      LIndex = CSelectedSources - 1);
  end;
  ASources[CSelectedSources].ContentId := 'excluded';
  ASources[CSelectedSources].Selected := False;
  ASources[CSelectedSources].Stream := ExcludedStream;
end;

procedure CloseSources(var ASources: array of TLearningSource);
var
  LIndex: Integer;
begin
  for LIndex := 0 to High(ASources) do
  begin
    ASources[LIndex].Stream.Free;
    ASources[LIndex].Stream := nil;
  end;
end;

function Learn(const AWorkers: Integer): TLearningResult;
var
  LLimits: TLearningLimits;
  LSources: array[0..CSelectedSources] of TLearningSource;
begin
  LLimits := DefaultLearningLimits;
  LLimits.MaxSpan := 4;
  LLimits.MaxDistance := 2;
  LLimits.MaxEvidence := 64;
  LLimits.MaxLinks := 32;
  LLimits.MaxProvenance := 4;
  LLimits.Workers := AWorkers;
  OpenSources(LSources);
  try
    Result := LearnIslands(LSources, LLimits);
  finally
    CloseSources(LSources);
  end;
end;

procedure CheckContribution(const ALeft, ARight: TSourceContribution);
begin
  Check((ALeft.SourceIndex = ARight.SourceIndex) and
    (ALeft.ContentId = ARight.ContentId) and
    (ALeft.SourceDigest = ARight.SourceDigest) and
    (ALeft.OccurrenceOrdinal = ARight.OccurrenceOrdinal) and
    (ALeft.Offset = ARight.Offset), 'Worker count changed provenance');
end;

procedure CheckEqual(const ALeft, ARight: TLearningResult);
var
  I: Integer;
  J: Integer;
begin
  Check((ALeft.Adaptive = ARight.Adaptive) and
    (ALeft.InternalStops = ARight.InternalStops) and
    (ALeft.SelectedBytes = ARight.SelectedBytes) and
    (ALeft.SpanObservations = ARight.SpanObservations) and
    (ALeft.PairObservations = ARight.PairObservations) and
    (ALeft.JointObservations = ARight.JointObservations) and
    (ALeft.PrunedEvidence = ARight.PrunedEvidence) and
    (ALeft.PrunedLinks = ARight.PrunedLinks),
    'Worker count changed adaptive totals');
  Check(Length(ALeft.SourceLengths) = Length(ARight.SourceLengths),
    'Worker count changed source frames');
  for I := 0 to High(ALeft.SourceLengths) do
  begin
    Check((ALeft.SourceLengths[I] = ARight.SourceLengths[I]) and
      (ALeft.SourceDigests[I] = ARight.SourceDigests[I]),
      'Worker count changed source metadata');
  end;
  Check(Length(ALeft.Evidence) = Length(ARight.Evidence),
    'Worker count changed retained spans');
  for I := 0 to High(ALeft.Evidence) do
  begin
    Check((ALeft.Evidence[I].Span = ARight.Evidence[I].Span) and
      (ALeft.Evidence[I].Count = ARight.Evidence[I].Count) and
      (Length(ALeft.Evidence[I].Contributions) =
      Length(ARight.Evidence[I].Contributions)),
      'Worker count changed span evidence');
    for J := 0 to High(ALeft.Evidence[I].Contributions) do
    begin
      CheckContribution(ALeft.Evidence[I].Contributions[J],
        ARight.Evidence[I].Contributions[J]);
    end;
  end;
  Check(Length(ALeft.LinkEvidence) = Length(ARight.LinkEvidence),
    'Worker count changed retained links');
  for I := 0 to High(ALeft.LinkEvidence) do
  begin
    Check((ALeft.LinkEvidence[I].Cue = ARight.LinkEvidence[I].Cue) and
      (ALeft.LinkEvidence[I].Given = ARight.LinkEvidence[I].Given) and
      (ALeft.LinkEvidence[I].Value = ARight.LinkEvidence[I].Value) and
      (ALeft.LinkEvidence[I].Support = ARight.LinkEvidence[I].Support) and
      (ALeft.LinkEvidence[I].Trials = ARight.LinkEvidence[I].Trials) and
      (ALeft.LinkEvidence[I].Stops = ARight.LinkEvidence[I].Stops) and
      (Length(ALeft.LinkEvidence[I].Contributions) =
      Length(ARight.LinkEvidence[I].Contributions)),
      'Worker count changed support, conflict trials or stops');
    for J := 0 to High(ALeft.LinkEvidence[I].Contributions) do
    begin
      CheckContribution(ALeft.LinkEvidence[I].Contributions[J],
        ARight.LinkEvidence[I].Contributions[J]);
    end;
  end;
  Check(Length(ALeft.Islands) = Length(ARight.Islands),
    'Worker count changed materialized islands');
  for I := 0 to High(ALeft.Islands) do
  begin
    Check(ALeft.Islands[I].Position.Placed and ARight.Islands[I].Position.Placed and
      (IslandDistance(ALeft.Islands[I].Position, ARight.Islands[I].Position) = 0),
      'Parallel recount changed the embedding');
    Check((ALeft.Islands[I].Id = ARight.Islands[I].Id) and
      (Length(ALeft.Islands[I].Spans) = Length(ARight.Islands[I].Spans)) and
      (Length(ALeft.Islands[I].Links) = Length(ARight.Islands[I].Links)),
      'Worker count changed island shape');
    for J := 0 to High(ALeft.Islands[I].Links) do
    begin
      Check((ALeft.Islands[I].Links[J].Target =
        ARight.Islands[I].Links[J].Target) and
        (ALeft.Islands[I].Links[J].Cue = ARight.Islands[I].Links[J].Cue) and
        (ALeft.Islands[I].Links[J].Given = ARight.Islands[I].Links[J].Given) and
        (ALeft.Islands[I].Links[J].Value = ARight.Islands[I].Links[J].Value) and
        (ALeft.Islands[I].Links[J].Support =
        ARight.Islands[I].Links[J].Support) and
        (ALeft.Islands[I].Links[J].Conflict =
        ARight.Islands[I].Links[J].Conflict) and
        (ALeft.Islands[I].Links[J].Stops =
        ARight.Islands[I].Links[J].Stops),
        'Worker count changed materialized conflict or stop evidence');
    end;
  end;
end;

function FindLinkEvidence(const AResult: TLearningResult;
  const ACue, AGiven, AValue: RawByteString; out ALink: TLinkEvidence): Boolean;
var
  LItem: TLinkEvidence;
begin
  for LItem in AResult.LinkEvidence do
  begin
    if (LItem.Cue = ACue) and (LItem.Given = AGiven) and
        (LItem.Value = AValue) then
    begin
      ALink := LItem;
      Exit(True);
    end;
  end;
  ALink := Default(TLinkEvidence);
  Result := False;
end;

function FindMaterializedLink(const AResult: TLearningResult;
  const ACue, AGiven, AValue: RawByteString; out ALink: TIslandLink): Boolean;
var
  LIsland: TMuseIsland;
  LItem: TIslandLink;
begin
  for LIsland in AResult.Islands do
  begin
    for LItem in LIsland.Links do
    begin
      if (LItem.Cue = ACue) and (LItem.Given = AGiven) and
          (LItem.Value = AValue) then
      begin
        ALink := LItem;
        Exit(True);
      end;
    end;
  end;
  ALink := Default(TIslandLink);
  Result := False;
end;

function LateHeavyRetained(const AResult: TLearningResult): Boolean;
var
  LByte: AnsiChar;
  LEvidence: TSpanEvidence;
begin
  for LEvidence in AResult.Evidence do
  begin
    if (Length(LEvidence.Span) < 3) or (LEvidence.Count <= 10000) then
    begin
      Continue;
    end;
    Result := True;
    for LByte in LEvidence.Span do
    begin
      if not (LByte in ['X', 'Y', 'Z']) then
      begin
        Result := False;
        Break;
      end;
    end;
    if Result then
    begin
      Exit;
    end;
  end;
  Result := False;
end;

procedure CheckEndBudget;
var
  LSource: TLearningSource;
  LLimits: TLearningLimits;
  LResult: TLearningResult;
  LEdge: TLinkEvidence;
begin
  LSource := Default(TLearningSource);
  LSource.Selected := True;
  LSource.Stream := TStringStream.Create(StringOfChar('A', 4096) + 'B');
  try
    LLimits := DefaultLearningLimits;
    LLimits.MaxDistance := 0;
    LLimits.MaxEvidence := 3;
    LLimits.MaxLinks := 3;
    LLimits.MaxProvenance := 0;
    LResult := LearnIslands([LSource], LLimits);
    Check(LResult.Adaptive and FindLinkEvidence(LResult, 'B', '', '', LEdge) and
      (LEdge.Trials = 1) and (LEdge.Support = 1) and (LEdge.Stops = 1),
      'Adaptive recount omitted the final one-byte cue despite spare capacity');
    LSource.Stream.Position := 0;
    LLimits.MaxLinks := 2;
    LResult := LearnIslands([LSource], LLimits);
    Check(LResult.Adaptive and FindLinkEvidence(LResult, 'A', '', 'B', LEdge) and
      (LEdge.Support = 1) and (LEdge.Stops = 1) and (LEdge.Trials = 4096) and
      not FindLinkEvidence(LResult, 'B', '', '', LEdge),
      'An immediate stop evicted a retained continuation');
  finally
    LSource.Stream.Free;
  end;
end;

procedure CheckAdaptive;
var
  LExcluded: Integer;
  LFailed: Boolean;
  LLink: TLinkEvidence;
  LMaterialized: TIslandLink;
  LOne: TLearningResult;
  LTwo: TLearningResult;
  I: Integer;
  J: Integer;
begin
  LOne := Learn(1);
  LTwo := Learn(2);
  Check(LOne.Adaptive and LTwo.Adaptive,
    'Tight budgets did not enter adaptive recount');
  Check((LOne.WorkersUsed = 1) and (LTwo.WorkersUsed = 2),
    'Adaptive recount did not use the requested worker blocks');
  Check((LOne.SelectedBytes = Int64(CSelectedSources) * CSourceBytes) and
    (LOne.SelectedBytes > 131072) and (LOne.EvidenceBytes > 0),
    'Disk-spooled adaptive selection accounting is wrong');
  Check((Length(LOne.SourceLengths) = CSelectedSources + 1) and
    (LOne.SourceLengths[CSelectedSources] = 200000),
    'Excluded source metadata was not retained');
  LExcluded := CSelectedSources;
  for I := 0 to High(LOne.Evidence) do
  begin
    for J := 0 to High(LOne.Evidence[I].Contributions) do
    begin
      Check(LOne.Evidence[I].Contributions[J].SourceIndex <> LExcluded,
        'Excluded source entered retained span evidence');
    end;
  end;
  for I := 0 to High(LOne.LinkEvidence) do
  begin
    for J := 0 to High(LOne.LinkEvidence[I].Contributions) do
    begin
      Check(LOne.LinkEvidence[I].Contributions[J].SourceIndex <> LExcluded,
        'Excluded source entered retained link evidence');
    end;
  end;
  CheckEqual(LOne, LTwo);
  Check(LateHeavyRetained(LOne),
    'Late heavy three-byte span was not adaptively retained');
  Check(FindLinkEvidence(LOne, 'A', '', 'A', LLink) and
    (LLink.Support = 1340801) and (LLink.Trials = 1340825) and
    (LLink.Stops = 0), 'Worker block boundary was learned as EOF');
  Check(FindLinkEvidence(LOne, 'A', '', 'B', LLink) and
    (LLink.Support = CSelectedSources - 1) and
    (LLink.Trials = 1340825) and
    (LLink.Stops = CSelectedSources - 1),
    'Real selected-source EOF evidence was not counted exactly');
  Check(FindMaterializedLink(LOne, 'A', '', 'B', LMaterialized) and
    (LMaterialized.Support = 23) and
    (LMaterialized.Conflict = 1340802) and
    (LMaterialized.Stops = 23),
    'Materialized adaptive support, conflict or stops are not exact');
  Check(LOne.InternalStops > 0,
    'Adaptive learning did not retain learned internal boundaries');
  LFailed := False;
  try
    MergeLearningResults([LOne, LTwo]);
  except
    on EInvalidOperation do
    begin
      LFailed := True;
    end;
  end;
  Check(LFailed, 'Adaptive results were accepted by exact merge');
end;

procedure CheckBoundaryDeterminism;
const
  CA: array[0..11] of Integer = (1, 3, 1, 4, 1, 6, 1, 2, 3, 1, 2, 4);
  CB: array[0..11] of Integer = (6, 4, 4, 3, 3, 2, 2, 1, 1, 1, 1, 1);
var
  LText: RawByteString;
  LSource: TLearningSource;
  LLimits: TLearningLimits;
  LOne: TLearningResult;
  LTwo: TLearningResult;
  LLinkA: TLinkEvidence;
  LLinkB: TLinkEvidence;
  I: Integer;
  J: Integer;
begin
  { Equal-collision multiset in different successor orders (c = 1/9). }
  LText := '';
  for I := 0 to High(CA) do
  begin
    for J := 1 to CA[I] do
    begin
      LText := LText + 'A' + AnsiChar(Ord('c') + I) + 'Z';
    end;
  end;
  for I := 0 to High(CB) do
  begin
    for J := 1 to CB[I] do
    begin
      LText := LText + 'B' + AnsiChar(Ord('c') + I) + 'Z';
    end;
  end;
  LText := LText + 'AB' + 'BA' + StringOfChar('Z', 2500);
  LLimits := DefaultLearningLimits;
  LLimits.MaxSpan := 4;
  LLimits.MaxDistance := 2;
  LLimits.MaxEvidence := 16;
  LLimits.MaxLinks := 16;
  LLimits.MaxProvenance := 0;
  LSource := Default(TLearningSource);
  LSource.ContentId := 'boundary-equal';
  LSource.Selected := True;
  LSource.Stream := TStringStream.Create(LText);
  try
    LLimits.Workers := 1;
    LOne := LearnIslands([LSource], LLimits);
    LSource.Stream.Position := 0;
    LLimits.Workers := 2;
    LTwo := LearnIslands([LSource], LLimits);
    Check(LOne.Adaptive and (LOne.InternalStops = 14),
      'Fixed-point boundary estimator diverged on equal-collision multiset');
    CheckEqual(LOne, LTwo);
  finally
    LSource.Stream.Free;
  end;

  { Identity fixture checking symmetric Z->A and Z->B stop counts. }
  LText := StringOfChar('Z', 2500) + 'ABCZBACZ';
  for I := 0 to 11 do
  begin
    for J := 1 + Ord(I = 0) to CA[I] do
    begin
      LText := LText + 'A' + AnsiChar(Ord('C') + I) + 'Z';
    end;
    for J := 1 + Ord(I = 0) to CB[I] do
    begin
      LText := LText + 'B' + AnsiChar(Ord('C') + I) + 'Z';
    end;
  end;
  LLimits.MaxEvidence := 32;
  LLimits.MaxLinks := 128;
  LLimits.Workers := 1;
  LSource.ContentId := 'boundary-identity';
  LSource.Stream := TStringStream.Create(LText);
  try
    LOne := LearnIslands([LSource], LLimits);
    Check(LOne.Adaptive and (LOne.InternalStops = 12),
      'Fixed-point boundary estimator changed identity stop total');
    Check(FindLinkEvidence(LOne, 'Z', '', 'A', LLinkA) and
      FindLinkEvidence(LOne, 'Z', '', 'B', LLinkB) and
      (LLinkA.Support = 29) and (LLinkA.Stops = 5) and
      (LLinkB.Support = 29) and (LLinkB.Stops = 6),
      'Fixed-point boundary estimator changed Z->A / Z->B stop counts');
  finally
    LSource.Stream.Free;
  end;
end;

procedure CheckSeamWorkerParity;
const
  CBlockSeam = 1048576;
var
  LFirst: RawByteString;
  LSecond: RawByteString;
  LThird: RawByteString;
  LLimits: TLearningLimits;
  LSources: array[0..2] of TLearningSource;
  LOne: TLearningResult;
  LTwo: TLearningResult;
  LFour: TLearningResult;
  LLink: TLinkEvidence;
  LEvidence: TSpanEvidence;

  function RunWorkers(const AWorkers: Integer): TLearningResult;
  var
    LIndex: Integer;
  begin
    LLimits.Workers := AWorkers;
    LSources[0].ContentId := 'seam-0';
    LSources[0].Selected := True;
    LSources[0].Stream := TStringStream.Create(LFirst);
    LSources[1].ContentId := 'seam-1';
    LSources[1].Selected := True;
    LSources[1].Stream := TStringStream.Create(LSecond);
    LSources[2].ContentId := 'seam-excluded';
    LSources[2].Selected := False;
    LSources[2].Stream := TStringStream.Create(LThird);
    try
      Result := LearnIslands(LSources, LLimits);
    finally
      for LIndex := 0 to High(LSources) do
      begin
        LSources[LIndex].Stream.Free;
        LSources[LIndex].Stream := nil;
      end;
    end;
  end;

begin
  { Source 0 ends 1 byte before the 1 MiB worker block boundary; source 1
    starts with 'U' and places a 16-byte span directly across the 1 MiB seam. }
  LFirst := StringOfChar('A', CBlockSeam - 2) + 'Q';
  LSecond := 'U' + StringOfChar('R', CBlockSeam - 8) +
    '0123456789abcdef' + 'RRRRRRRR';
  LThird := StringOfChar('Z', 4096);
  LLimits := DefaultLearningLimits;
  LLimits.MaxSpan := 16;
  LLimits.MaxDistance := 2;
  LLimits.MaxEvidence := 128;
  LLimits.MaxLinks := 128;
  LLimits.MaxProvenance := 4;
  LOne := RunWorkers(1);
  LTwo := RunWorkers(2);
  LFour := RunWorkers(4);
  Check(LOne.Adaptive and (LOne.WorkersUsed = 1) and
    (LTwo.WorkersUsed = 2) and (LFour.WorkersUsed = 3),
    'Unexpected worker count across 1 MiB seam blocks');
  CheckEqual(LOne, LTwo);
  CheckEqual(LOne, LFour);
  Check(not FindLinkEvidence(LOne, 'Q', '', 'U', LLink),
    'Cross-source seam leaked Q->U link');
  for LEvidence in LOne.Evidence do
  begin
    Check(Pos('QU', LEvidence.Span) = 0, 'Cross-source seam leaked QU span');
  end;
  Check(FindLinkEvidence(LOne, 'A', '', 'A', LLink) and
    (LLink.Support = CBlockSeam - 3),
    '1 MiB seam miscounted A->A continuations');
  Check(FindLinkEvidence(LOne, 'A', '', 'Q', LLink) and
    (LLink.Support = 1) and (LLink.Stops = 1),
    '1 MiB seam miscounted A->Q source end');
end;

procedure CheckV6AdaptiveFixes;
var
  LText: RawByteString;
  LSource: TLearningSource;
  LLimits: TLearningLimits;
  LResult: TLearningResult;
  LLink: TLinkEvidence;
  LEvidence: TSpanEvidence;
  I: Integer;
  J: Integer;
  LFoundXyz: Boolean;
  LFoundXyzw: Boolean;
  LDistalCount: Integer;
begin
  { 1. N002-06: Cue-conditioned multi-byte stopping ('[h' -> 't' does not
       inherit global byte-pair 't'->'t' stop when '[htt' is admitted). }
  LText := '';
  for I := 0 to 19 do
  begin
    LText := LText + '[http://!';
  end;
  for I := 0 to 9 do
  begin
    for J := 1 to 100 do
    begin
      LText := LText + 't' + AnsiChar(Ord('0') + I);
    end;
  end;
  LText := LText + StringOfChar('Z', 3000);
  LSource := Default(TLearningSource);
  LSource.ContentId := 'conditioned-stop';
  LSource.Selected := True;
  LSource.Stream := TStringStream.Create(LText);
  try
    LLimits := DefaultLearningLimits;
    LLimits.MaxSpan := 8;
    LLimits.MaxDistance := 2;
    LLimits.MaxEvidence := 256;
    LLimits.MaxLinks := 256;
    LLimits.MaxProvenance := 0;
    LResult := LearnIslands([LSource], LLimits);
    Check(LResult.Adaptive, 'Conditioned-stop fixture did not enter adaptive mode');
    Check(FindLinkEvidence(LResult, '[h', '', 't', LLink) and
      (LLink.Support = 20) and (LLink.Stops = 0),
      'Global 1B boundary falsely stamped a stop onto deterministic [h->t');
  finally
    LSource.Stream.Free;
  end;

  { 2. N002-07: Unified mass-ranked admission prevents count-1 noise bigrams
       from evicting high-frequency multi-byte spans ('XYZ', 'XYZW'). }
  LText := '';
  for I := 1 to 16 do
  begin
    for J := 1 to 16 do
    begin
      LText := LText + AnsiChar(I) + AnsiChar(J) + #31;
    end;
  end;
  for I := 1 to 1000 do
  begin
    LText := LText + 'XYZW';
  end;
  LSource.ContentId := 'unified-admission';
  LSource.Stream := TStringStream.Create(LText);
  try
    LLimits := DefaultLearningLimits;
    LLimits.MaxSpan := 4;
    LLimits.MaxDistance := 2;
    LLimits.MaxEvidence := 256;
    LLimits.MaxLinks := 256;
    LLimits.MaxProvenance := 0;
    LResult := LearnIslands([LSource], LLimits);
    Check(LResult.Adaptive, 'Unified-admission fixture did not enter adaptive mode');
    LFoundXyz := False;
    LFoundXyzw := False;
    for LEvidence in LResult.Evidence do
    begin
      if (LEvidence.Span = 'XYZ') and (LEvidence.Count >= 1000) then
      begin
        LFoundXyz := True;
      end;
      if (LEvidence.Span = 'XYZW') and (LEvidence.Count >= 1000) then
      begin
        LFoundXyzw := True;
      end;
    end;
    Check(LFoundXyz and LFoundXyzw,
      'Count-1 noise bigrams evicted 1000x XYZ/XYZW under unified admission');
  finally
    LSource.Stream.Free;
  end;

  { 3. N002-05: Variable-middle skip-gram discovery captures A?PX across 16
       distinct middle bytes and works even when MaxSpan = 2 or 3. }
  LText := '';
  for I := 0 to 15 do
  begin
    for J := 1 to 20 do
    begin
      LText := LText + 'A' + AnsiChar(Ord('0') + I) + 'PX';
    end;
  end;
  LText := LText + StringOfChar('Z', 3000);
  LSource.ContentId := 'variable-skip';
  LSource.Stream := TStringStream.Create(LText);
  try
    LLimits := DefaultLearningLimits;
    LLimits.MaxSpan := 2;
    LLimits.MaxDistance := 2;
    LLimits.MaxEvidence := 128;
    LLimits.MaxLinks := 128;
    LLimits.MaxProvenance := 0;
    LResult := LearnIslands([LSource], LLimits);
    Check(LResult.Adaptive, 'Variable-skip fixture did not enter adaptive mode');
    Check(FindLinkEvidence(LResult, 'P', 'A', 'X', LLink) and
      (LLink.Support = 320),
      'Adaptive skip discovery missed A?PX across 16 variable middle bytes');
    LDistalCount := 0;
    for LLink in LResult.LinkEvidence do
    begin
      if LLink.Given <> '' then
      begin
        Inc(LDistalCount);
      end;
    end;
    Check(LDistalCount > 0, 'MaxSpan=2 admitted zero distal links');
  finally
    LSource.Stream.Free;
  end;
end;

begin
  CheckEndBudget;
  CheckAdaptive;
  CheckBoundaryDeterminism;
  CheckSeamWorkerParity;
  CheckV6AdaptiveFixes;
  WriteLn('PASS Muse adaptive corpus');
end.
