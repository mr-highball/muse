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

begin
  CheckEndBudget;
  CheckAdaptive;
  WriteLn('PASS Muse adaptive corpus');
end.
