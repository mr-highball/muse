(*
Copyright (c) 2026 mr-highball
SPDX-License-Identifier: LicenseRef-Muse-NC-1.0
Muse - noncommercial research and use with attribution.
Commercial use requires written permission. See LICENSE and NOTICE.md.
*)
program MuseLearning;

{$mode delphi}
{$H+}

uses
  {$IFDEF UNIX}
  cthreads,
  {$ENDIF}
  Classes,
  Math,
  SysUtils,
  muse.checks,
  muse.clouds,
  muse.corpus,
  muse.learning,
  muse.spatial,
  muse.training,
  muse.model;

type
  ELargeStreamProbeHit = class(Exception);

  TVirtualLargeStream = class(TStream)
  private
    FVirtualSize: Int64;
    FPosition: Int64;
    FPayloadStart: Int64;
    FPayload: RawByteString;
    FProbeFirstRead: Boolean;
    FObservedPos: Int64;
    FObservedCount: Integer;
  protected
    function GetSize: Int64; override;
  public
    constructor Create(const AVirtualSize, APayloadStart: Int64;
      const APayload: RawByteString; const AProbeFirstRead: Boolean = False);
    function Read(var ABuffer; ACount: LongInt): LongInt; override;
    function Seek(const AOffset: Int64; AOrigin: TSeekOrigin): Int64; override;
    function Write(const ABuffer; ACount: LongInt): LongInt; override;
    property ObservedPos: Int64 read FObservedPos;
    property ObservedCount: Integer read FObservedCount;
  end;
  TShortStream = class(TStream)
  private
    FBytes: TBytes;
    FPosition: Integer;
    FMaximum: Integer;
  public
    constructor Create(const ABytes: TBytes; const AMaximum: Integer);
    function Read(var ABuffer; ACount: Integer): Integer; override;
    function Seek(const AOffset: Int64; AOrigin: TSeekOrigin): Int64; override;
    function Write(const ABuffer; ACount: Integer): Integer; override;
  end;

constructor TVirtualLargeStream.Create(const AVirtualSize, APayloadStart: Int64;
  const APayload: RawByteString; const AProbeFirstRead: Boolean);
begin
  inherited Create;
  FVirtualSize := AVirtualSize;
  FPayloadStart := APayloadStart;
  FPayload := APayload;
  FPosition := APayloadStart;
  FProbeFirstRead := AProbeFirstRead;
  FObservedPos := -1;
  FObservedCount := -1;
end;

function TVirtualLargeStream.GetSize: Int64;
begin
  Result := FVirtualSize;
end;

function TVirtualLargeStream.Read(var ABuffer; ACount: LongInt): LongInt;
var
  LAvail: Int64;
  LDst: PByte;
  LI: Integer;
  LIdx: Int64;
  LPLen: Integer;
begin
  { Allow 1-byte end-of-stream seekability probes in LearnClouds; trap the
    first real block read to verify 64-bit block sizing without scanning 4 GiB. }
  if FProbeFirstRead and not ((ACount = 1) and (FPosition = FVirtualSize - 1)) then
  begin
    FObservedPos := FPosition;
    FObservedCount := ACount;
    raise ELargeStreamProbeHit.Create('Probe hit');
  end;
  LAvail := FVirtualSize - FPosition;
  if (ACount <= 0) or (LAvail <= 0) then
  begin
    Exit(0);
  end;
  if Int64(ACount) > LAvail then
  begin
    Result := LongInt(LAvail);
  end
  else
  begin
    Result := ACount;
  end;
  LDst := @ABuffer;
  LPLen := Length(FPayload);
  for LI := 0 to Result - 1 do
  begin
    LIdx := FPosition + Int64(LI) - FPayloadStart;
    if (LPLen > 0) and (LIdx >= 0) then
    begin
      LDst[LI] := Byte(FPayload[Integer(LIdx mod Int64(LPLen)) + 1]);
    end
    else
    begin
      LDst[LI] := Ord('a');
    end;
  end;
  Inc(FPosition, Result);
end;

function TVirtualLargeStream.Seek(const AOffset: Int64;
  AOrigin: TSeekOrigin): Int64;
var
  LNext: Int64;
begin
  LNext := FPosition;
  case AOrigin of
    soBeginning:
      LNext := AOffset;
    soCurrent:
      LNext := FPosition + AOffset;
    soEnd:
      LNext := FVirtualSize + AOffset;
  end;
  if LNext < 0 then
  begin
    LNext := 0;
  end;
  if LNext > FVirtualSize then
  begin
    LNext := FVirtualSize;
  end;
  FPosition := LNext;
  Result := FPosition;
end;

function TVirtualLargeStream.Write(const ABuffer; ACount: LongInt): LongInt;
begin
  Result := 0;
  if ACount > 0 then
  begin
    raise EStreamError.Create('Read-only virtual stream');
  end;
end;

constructor TShortStream.Create(const ABytes: TBytes; const AMaximum: Integer);
begin
  inherited Create;
  FBytes := Copy(ABytes);
  FMaximum := AMaximum;
end;

function TShortStream.Read(var ABuffer; ACount: Integer): Integer;
begin
  Result := Length(FBytes) - FPosition;
  if Result > ACount then
  begin
    Result := ACount;
  end;
  if Result > FMaximum then
  begin
    Result := FMaximum;
  end;
  if Result > 0 then
  begin
    Move(FBytes[FPosition], ABuffer, Result);
    Inc(FPosition, Result);
  end;
end;

function TShortStream.Seek(const AOffset: Int64; AOrigin: TSeekOrigin): Int64;
begin
  Result := 0;
  raise EStreamError.Create('Learning test streams cannot seek');
end;

function TShortStream.Write(const ABuffer; ACount: Integer): Integer;
begin
  Result := 0;
  raise EWriteError.Create('Learning test streams are read-only');
end;

function BytesOf(const AText: RawByteString): TBytes;
begin
  Result := nil;
  SetLength(Result, Length(AText));
  if Length(AText) > 0 then
  begin
    Move(AText[1], Result[0], Length(AText));
  end;
end;

function FindLink(const AIslands: TMuseIslands; const ACue, AGiven,
  AValue: RawByteString; out AIsland, ALink: Integer): Boolean; forward;

procedure CheckMerge;
var
  LSources: array of TLearningSource;
  LParts: array[0..1] of TLearningResult;
  LWhole: TLearningResult;
  LMerged: TLearningResult;
  LLimits: TLearningLimits;
  LIsland: Integer;
  LLink: Integer;
  LWholeSupport: Int64;
  LEvidence: TSpanEvidence;
  LIndex: Integer;
begin
  LLimits := DefaultLearningLimits;
  LLimits.MaxSpan := 3;
  LLimits.MaxDistance := 5;
  SetLength(LSources, 2);
  LSources[0].ContentId := 'merge-a';
  LSources[0].Selected := True;
  LSources[0].Stream := TShortStream.Create(BytesOf('A1PX!'), 2);
  LSources[1].ContentId := 'merge-b';
  LSources[1].Selected := True;
  LSources[1].Stream := TShortStream.Create(BytesOf('B2PY!'), 2);
  try
    LWhole := LearnIslands(LSources, LLimits);
  finally
    LSources[1].Stream.Free;
    LSources[0].Stream.Free;
  end;
  SetLength(LSources, 1);
  LSources[0].ContentId := 'merge-a';
  LSources[0].Selected := True;
  LSources[0].Stream := TShortStream.Create(BytesOf('A1PX!'), 1);
  try
    LParts[0] := LearnIslands(LSources, LLimits);
  finally
    LSources[0].Stream.Free;
  end;
  LSources[0].ContentId := 'merge-b';
  LSources[0].Stream := TShortStream.Create(BytesOf('B2PY!'), 3);
  try
    LParts[1] := LearnIslands(LSources, LLimits);
  finally
    LSources[0].Stream.Free;
  end;
  LMerged := MergeLearningResults(LParts);
  Check(FindSpanEvidence(LMerged, 'P', LEvidence) and
    (Length(LEvidence.Contributions) = 2) and
    (LEvidence.Contributions[1].OccurrenceOrdinal = 1) and
    (LEvidence.Contributions[1].SourceIndex = 1),
    'Merged occurrences must keep distinct ordinals and source frames');
  for LIndex := 0 to High(LMerged.LinkEvidence) do
  begin
    Check(Length(LMerged.LinkEvidence[LIndex].Cue) <= LLimits.MaxSpan,
      'A context exceeded the configured span bound');
  end;
  Check((Length(LMerged.SourceLengths) = 2) and
    (LMerged.SourceLengths[0] = 5) and (LMerged.SourceLengths[1] = 5),
    'Merged source frames changed');
  Check(FindLink(LWhole.Islands, 'P', '', 'X', LIsland, LLink),
    'Whole learning lost merge comparison link');
  LWholeSupport := LWhole.Islands[LIsland].Links[LLink].Support;
  Check(FindLink(LMerged.Islands, 'P', '', 'X', LIsland, LLink),
    'Merged learning lost comparison link');
  Check((LMerged.Islands[LIsland].Links[LLink].Support = LWholeSupport) and
    (LMerged.Islands[LIsland].Links[LLink].Conflict = 1),
    'Per-source merge differs from whole learning');
end;

function FindLink(const AIslands: TMuseIslands; const ACue, AGiven,
  AValue: RawByteString; out AIsland, ALink: Integer): Boolean;
var
  I: Integer;
  J: Integer;
begin
  for I := 0 to High(AIslands) do
  begin
    for J := 0 to High(AIslands[I].Links) do
    begin
      if (AIslands[I].Links[J].Cue = ACue) and
        (AIslands[I].Links[J].Given = AGiven) and
        (AIslands[I].Links[J].Value = AValue) then
      begin
        AIsland := I;
        ALink := J;
        Exit(True);
      end;
    end;
  end;
  Result := False;
end;

procedure CheckRollingEvidence;
var
  LBytes: TBytes;
  LFirst: TLearningResult;
  LSecond: TLearningResult;
  LEvidence: TSpanEvidence;
  LSources: array of TLearningSource;
  LLimits: TLearningLimits;
  LIndex: Integer;
begin
  SetLength(LSources, 3);
  SetLength(LBytes, 5005);
  FillByte(LBytes[0], Length(LBytes), Ord('z'));
  LBytes[256] := Ord('A');
  LBytes[257] := 0;
  LBytes[258] := Ord('B');
  LBytes[4094] := Ord('A');
  LBytes[4095] := 0;
  LBytes[4096] := Ord('B');
  LLimits := DefaultLearningLimits;
  LLimits.MaxSpan := 3;
  LLimits.MaxDistance := 4;
  LSources[0].ContentId := 'same-content';
  LSources[0].Selected := True;
  LSources[1].ContentId := 'reserved';
  LSources[1].Selected := False;
  LSources[2].ContentId := 'empty';
  LSources[2].Selected := True;
  LSources[0].Stream := TShortStream.Create(LBytes, 1);
  LSources[1].Stream := TShortStream.Create(BytesOf('A'#0'B'), 1);
  LSources[2].Stream := TShortStream.Create(nil, 1);
  try
    LFirst := LearnIslands(LSources, LLimits);
  finally
    for LIndex := 0 to High(LSources) do
    begin
      LSources[LIndex].Stream.Free;
    end;
  end;
  Check(FindSpanEvidence(LFirst, 'A'#0'B', LEvidence),
    'Cross-chunk NUL span was not learned');
  Check(LEvidence.Count = 2, 'Cross-chunk span count changed');
  Check((Length(LEvidence.Contributions) = 2) and
    (LEvidence.Contributions[0].Offset = 256) and
    (LEvidence.Contributions[1].Offset = 4094),
    'Span contributions lost exact offsets');
  Check(LEvidence.Contributions[0].ContentId = 'same-content',
    'Contribution lost content identity');
  Check((LEvidence.Contributions[0].SourceIndex = 0) and
    (LEvidence.Contributions[0].SourceDigest = LFirst.SourceDigests[0]) and
    (LEvidence.Contributions[0].OccurrenceOrdinal <>
      LEvidence.Contributions[1].OccurrenceOrdinal),
    'Repeated contributions lost digest or ordinal provenance');
  Check((Length(LFirst.SourceLengths) = 3) and
    (LFirst.SourceLengths[0] = 5005) and (LFirst.SourceLengths[1] = 3) and
    (LFirst.SourceLengths[2] = 0), 'Source lengths changed');

  LSources[0].ContentId := 'renamed-metadata-does-not-enter-bytes';
  LSources[0].Selected := True;
  LSources[0].Stream := TShortStream.Create(LBytes, 233);
  SetLength(LSources, 1);
  try
    LSecond := LearnIslands(LSources, LLimits);
  finally
    LSources[0].Stream.Free;
  end;
  Check(FindSpanEvidence(LSecond, 'A'#0'B', LEvidence) and
    (LEvidence.Count = 2), 'Read size or metadata changed evidence');
  Check((Length(LFirst.SourceDigests[0]) = 64) and
    (LFirst.SourceDigests[0] = LSecond.SourceDigests[0]), 'Content identity changed');

  SetLength(LSources, 2);
  LSources[0].ContentId := 'left';
  LSources[0].Selected := True;
  LSources[0].Stream := TShortStream.Create(BytesOf('X'), 1);
  LSources[1].ContentId := 'right';
  LSources[1].Selected := True;
  LSources[1].Stream := TShortStream.Create(BytesOf('Y'), 1);
  try
    LSecond := LearnIslands(LSources, LLimits);
  finally
    LSources[1].Stream.Free;
    LSources[0].Stream.Free;
  end;
  Check(not FindSpanEvidence(LSecond, 'XY', LEvidence),
    'A span crossed independent sources');
end;

procedure CheckSpanGroupsAndJointContext;
const
  CExamples: array[0..5] of RawByteString =
    ('MARSH1PX', 'MARSH1PX', 'MARSH1PX',
     'FIELD2PY', 'FIELD2PY', 'FIELD2PY');
var
  LSources: array of TLearningSource;
  LLimits: TLearningLimits;
  LResult: TLearningResult;
  LIndex: Integer;
  LIsland: Integer;
  LOther: Integer;
  LLink: Integer;
begin
  SetLength(LSources, Length(CExamples));
  for LIndex := 0 to High(LSources) do
  begin
    LSources[LIndex].ContentId := 'span-' + IntToStr(LIndex);
    LSources[LIndex].Selected := True;
    LSources[LIndex].Stream := TShortStream.Create(BytesOf(CExamples[LIndex]), 2);
  end;
  LLimits := DefaultLearningLimits;
  LLimits.MaxSpan := 5;
  LLimits.MaxDistance := 8;
  try
    LResult := LearnIslands(LSources, LLimits);
  finally
    for LIndex := 0 to High(LSources) do
    begin
      LSources[LIndex].Stream.Free;
    end;
  end;
  Check(FindLink(LResult.Islands, 'P', 'MARS', 'X', LIsland, LLink),
    'Repeated multi-byte joint cue was not retained');
  Check((LResult.Islands[LIsland].Links[LLink].Support >= 3) and
    (LResult.Islands[LIsland].Links[LLink].Support >
      LResult.Islands[LIsland].Links[LLink].Conflict),
    Format('Multi-byte joint support=%d conflict=%d',
      [LResult.Islands[LIsland].Links[LLink].Support,
       LResult.Islands[LIsland].Links[LLink].Conflict]));
  Check(FindIsland(LResult.Islands, 'MARSH', LIsland) and
    FindIsland(LResult.Islands, 'FIELD', LOther) and (LIsland <> LOther),
    'Unrelated training contexts collapsed into one island');
end;

procedure CheckSplitAndCollision;
var
  LModel: TMuseIslands;
  LSource: Integer;
  LTarget: Integer;
  LLink: Integer;
begin
  { Keep two contexts distinct even if their index hashes collide. }
  LModel := Train([' AX', ' AX', #1'BY', #1'BY'], 1, 3);
  Check(FindIsland(LModel, 'A', LSource) and FindIsland(LModel, 'X', LTarget)
    and (LSource = LTarget), 'Strong recurrent transition did not join spans');
  Check(FindLink(LModel, 'A', ' ', 'X', LSource, LLink) and
    (LModel[LSource].Links[LLink].Conflict = 0),
    'Another context in the same bucket counted as a conflict');
  LModel := Train([' AX', ' AX', #1'BY', #1'BY', ' AZ', ' AZ'], 1, 3);
  Check(FindIsland(LModel, 'A', LSource) and FindIsland(LModel, 'X', LTarget)
    and (LSource <> LTarget), 'Counterexamples failed to split the learned group');
  Check(FindLink(LModel, 'A', ' ', 'X', LSource, LLink) and
    (LModel[LSource].Links[LLink].Support = 2) and
    (LModel[LSource].Links[LLink].Conflict = 2),
    'The weaker relationship did not survive the split');
end;

procedure CheckConditionalLinks;
const
  CTraining: array[0..7] of RawByteString =
    ('A1PX!', 'A2QY!', 'B3PY!', 'B4QX!',
     'A5PX!', 'A6QY!', 'B7PY!', 'B8QX!');
var
  LSources: array of TLearningSource;
  LLimits: TLearningLimits;
  LResult: TLearningResult;
  LControl: TLearningResult;
  LIsland: Integer;
  LLink: Integer;
  LIndex: Integer;
  LIntervention: TLinkIntervention;
  LSupport: Int64;
begin
  SetLength(LSources, Length(CTraining));
  for LIndex := 0 to High(LSources) do
  begin
    LSources[LIndex].ContentId := 'triple-' + IntToStr(LIndex);
    LSources[LIndex].Selected := True;
    LSources[LIndex].Stream := TShortStream.Create(BytesOf(CTraining[LIndex]), 2);
  end;
  LLimits := DefaultLearningLimits;
  LLimits.MaxSpan := 3;
  LLimits.MaxDistance := 5;
  try
    LResult := LearnIslands(LSources, LLimits);
  finally
    for LIndex := 0 to High(LSources) do
    begin
      LSources[LIndex].Stream.Free;
    end;
  end;
  Check(FindLink(LResult.Islands, 'P', '', 'X', LIsland, LLink),
    'Missing local P to X alternative');
  Check((LResult.Islands[LIsland].Links[LLink].Support = 2) and
    (LResult.Islands[LIsland].Links[LLink].Conflict = 2),
    'P alone should give equal X and Y support');
  Check(FindLink(LResult.Islands, 'P', 'A', 'X', LIsland, LLink),
    'Missing joint A, P to X evidence');
  Check((LResult.Islands[LIsland].Links[LLink].Support = 2) and
    (LResult.Islands[LIsland].Links[LLink].Conflict = 0),
    'A should reverse the ambiguous P alternative');
  Check(FindLink(LResult.Islands, 'P', 'A', 'X!', LIsland, LLink),
    'Multi-byte learned alternative is missing');
  Check(LResult.Islands[LIsland].Links[LLink].Stops = 2,
    'Source-end evidence was not attached to the exact value');
  LSupport := LResult.Islands[LIsland].Links[LLink].Support;
  LIntervention := DisableLink(LResult.Islands, LIsland, LLink);
  Check(LResult.Islands[LIsland].Links[LLink].Support = 0,
    'Controlled intervention did not disable the link');
  RestoreLink(LResult.Islands, LIntervention);
  Check(LResult.Islands[LIsland].Links[LLink].Support = LSupport,
    'Controlled intervention did not restore the link');

  SetLength(LSources, 8);
  for LIndex := 0 to 3 do
  begin
    LSources[LIndex * 2].ContentId := 'balanced-a-' + IntToStr(LIndex);
    LSources[LIndex * 2].Selected := True;
    LSources[LIndex * 2].Stream := TShortStream.Create(
      BytesOf(CTraining[LIndex]), 3);
    LSources[LIndex * 2 + 1].ContentId := 'balanced-b-' + IntToStr(LIndex);
    LSources[LIndex * 2 + 1].Selected := True;
    if CTraining[LIndex][4] = 'X' then
    begin
      LSources[LIndex * 2 + 1].Stream := TShortStream.Create(
        BytesOf(Copy(CTraining[LIndex], 1, 3) + 'Y!'), 3);
    end
    else
    begin
      LSources[LIndex * 2 + 1].Stream := TShortStream.Create(
        BytesOf(Copy(CTraining[LIndex], 1, 3) + 'X!'), 3);
    end;
  end;
  try
    LControl := LearnIslands(LSources, LLimits);
  finally
    for LIndex := 0 to High(LSources) do
    begin
      LSources[LIndex].Stream.Free;
    end;
  end;
  Check(FindLink(LControl.Islands, 'P', 'A', 'X', LIsland, LLink),
    'Balanced control lost its joint observation');
  Check(LControl.Islands[LIsland].Links[LLink].Support =
    LControl.Islands[LIsland].Links[LLink].Conflict,
    'Balanced control retained a false joint preference');
end;

function LearnExamples(const AValues: array of RawByteString;
  const ALimits: TLearningLimits): TLearningResult;
var
  LSources: array of TLearningSource;
  I: Integer;
begin
  SetLength(LSources, Length(AValues));
  try
    for I := 0 to High(AValues) do
    begin
      LSources[I].Stream := TShortStream.Create(BytesOf(AValues[I]), 2);
      LSources[I].Selected := True;
    end;
    Result := LearnIslands(LSources, ALimits);
  finally
    for I := 0 to High(LSources) do
    begin
      LSources[I].Stream.Free;
    end;
  end;
end;

procedure CheckLimits;
var
  LData: TLearningResult;
  LLimits: TLearningLimits;
  LSpan: TSpanEvidence;
  LParts: array[0..1] of TLearningResult;
  LIndex: Integer;
  LLink: Integer;
  LRejected: Boolean;
  LItem: TLinkEvidence;
begin
  LLimits := DefaultLearningLimits;
  LLimits.MaxSpan := 1;
  LLimits.MaxDistance := 0;
  LLimits.MaxProvenance := 2;
  LData := LearnExamples(['abc', 'aaaa'], LLimits);
  Check((LData.SourceDigests[0] =
    'ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad') and
    (LData.JointObservations = 0), 'Digest or local-only control failed');
  Check(FindSpanEvidence(LData, 'a', LSpan) and (LSpan.Count = 5) and
    (Length(LSpan.Contributions) = 2) and (LData.DroppedProvenance > 0),
    'Bounded provenance changed counts');
  LLimits.MaxLinks := 2;
  LData := LearnExamples(['AX', 'AY', 'AZ', 'AZ', 'AZ', 'AZ'], LLimits);
  Check((LData.PrunedLinks >= 4) and (Length(LData.LinkEvidence) <= 2) and
    FindLink(LData.Islands, 'A', '', 'X', LIndex, LLink) and
    (LData.Islands[LIndex].Links[LLink].Conflict = 5), 'Pruning inflated support');
  LRejected := False;
  try
    MergeLearningResults([LData]);
  except
    on EInvalidOperation do
    begin
      LRejected := True;
    end;
  end;
  Check(LRejected, 'Accepted an inexact merge');
  LLimits.MaxLinks := 100;
  LLimits.MaxEvidence := 3;
  LData := LearnExamples(['AX', 'AY', 'AZ'], LLimits);
  Check((LData.PrunedEvidence = 1) and (LData.PrunedLinks > 0) and
    FindLink(LData.Islands, 'A', '', 'X', LIndex, LLink) and
    (LData.Islands[LIndex].Links[LLink].Conflict = 1), 'Ghost span conflict');
  for LItem in LData.LinkEvidence do
  begin
    Check((LItem.Value <> 'Z') and (LItem.Cue <> 'Z'), 'Pruned endpoint leaked');
  end;
  LParts[0] := LearnExamples(['AB'], LLimits);
  LParts[1] := LearnExamples(['CD'], LLimits);
  LRejected := False;
  try
    MergeLearningResults(LParts);
  except
    on EInvalidOperation do
    begin
      LRejected := True;
    end;
  end;
  Check(LRejected, 'Merge bypassed aggregate span budget');
  LLimits.MaxEvidence := 100;
  LLimits.MaxDistance := 4;
  LData := LearnExamples([#0#0#0#0'PX', #0#1#2#3'PY'], LLimits);
  Check(FindLink(LData.Islands, 'P', #0, 'X', LIndex, LLink) and
    (LData.Islands[LIndex].Links[LLink].Support = 1) and
    (LData.Islands[LIndex].Links[LLink].Conflict = 1), 'Repeated condition voted twice');
  for LItem in LData.LinkEvidence do
  begin
    if (LItem.Cue = 'P') and (LItem.Given = #0) and (LItem.Value = 'Y') then
    begin
      Check((Length(LItem.Contributions) = 1) and
        (LItem.Contributions[0].SourceDigest = LData.SourceDigests[1]) and
        (LItem.Contributions[0].Offset = 5), 'Wrong conditional provenance');
      Exit;
    end;
  end;
  Check(False, 'Conditional link evidence missing');
end;

procedure CheckConsolidation;
var
  LBefore: TLearningResult;
  LAfter: TLearningResult;
  LAdded: TLearningResult;
  LLimits: TLearningLimits;
  LA: Integer;
  LB: Integer;
  LC: Integer;
  LD: Integer;
  LIndex: Integer;
  LLink: Integer;
begin
  LLimits := DefaultLearningLimits;
  LLimits.MaxSpan := 1;
  LLimits.MaxDistance := 4;
  LAfter := LearnExamples(['AB', 'AB', 'AB', 'AB', 'AB', 'AB', 'AB',
    'AC', 'AC', 'AC'], LLimits);
  Check(FindIsland(LAfter.Islands, 'A', LA) and FindIsland(LAfter.Islands, 'B', LB)
    and (LA = LB), 'Exact 7/10 attraction threshold was rounded away');
  LAfter := LearnExamples(['AB', 'AB', 'AB', 'AB', 'AB', 'AB',
    'AC', 'AC', 'AC', 'AC'], LLimits);
  Check(FindIsland(LAfter.Islands, 'A', LA) and FindIsland(LAfter.Islands, 'B', LB)
    and (LA <> LB), 'Below-threshold attraction forced a union');
  LBefore := LearnExamples(['AB', 'AB', 'CD', 'CD', 'EF', 'EF'], LLimits);
  Check(FindIsland(LBefore.Islands, 'A', LA) and FindIsland(LBefore.Islands, 'B', LB)
    and FindIsland(LBefore.Islands, 'C', LC) and FindIsland(LBefore.Islands, 'D', LD)
    and (LA = LB) and (LC = LD) and (LA <> LC), 'Missing initial communities');
  LAdded := LearnExamples(['ABCD'], LLimits);
  LAfter := MergeLearningResults([LBefore, LAdded]);
  Check(Length(LAfter.Islands) = 3, 'Incidental contact joined independent groups');
  LAdded := LearnExamples(['ABCD', 'ABCD', 'ABCD', 'ABCD', 'ABCD', 'ABCD'], LLimits);
  LAfter := MergeLearningResults([LBefore, LAdded]);
  Check((Length(LBefore.Islands) = 3) and (Length(LAfter.Islands) = 2) and
    (LAfter.LargestIsland = 4) and (LAfter.ConsolidationRounds >= 2),
    'Reinforced connections failed to join independent groups');
  Check(FindLink(LAfter.Islands, 'A', '', 'B', LA, LLink) and
    (LAfter.Islands[LA].Links[LLink].Support = 8) and
    FindLink(LAfter.Islands, 'C', '', 'D', LC, LLink) and (LC = LA) and
    (LAfter.Islands[LC].Links[LLink].Support = 8) and
    FindLink(LAfter.Islands, 'C', 'A', 'D', LIndex, LLink) and
    (LAfter.Islands[LIndex].Links[LLink].Target = LAfter.Islands[LA].Id),
    'Union lost constraints or retained a stale destination');
  WriteLn('groups before=3 after=', Length(LAfter.Islands),
    ' largest=', LAfter.LargestIsland, ' rounds=', LAfter.ConsolidationRounds);
  { Both cross-links have support 3/8. Neither is enough alone. }
  LAdded := LearnExamples(['ABCD', 'CDAB', 'ABCD', 'CDAB', 'ABCD', 'CDAB'], LLimits);
  LAfter := MergeLearningResults([LBefore, LAdded]);
  Check((Length(LAfter.Islands) = 2) and (LAfter.LargestIsland = 4) and
    FindIsland(LAfter.Islands, 'B', LB) and FindIsland(LAfter.Islands, 'D', LD)
    and (LB = LD), 'Separate bridges failed to reinforce each other');
  LBefore := LearnExamples(['EF', 'CDAB', 'ABCD', 'CDAB', 'AB', 'CD', 'CD',
    'ABCD', 'AB', 'CDAB', 'ABCD', 'EF'], LLimits);
  Check((Length(LBefore.Islands) = 2) and FindIsland(LBefore.Islands, 'B', LA)
    and FindIsland(LBefore.Islands, 'D', LC) and (LA = LB) and (LC = LD),
    'Reordered rebuild changed island membership');
  LAfter := LearnExamples(['ABCDEFGHIJKL', 'ABCDEFGHIJKL'], LLimits);
  Check((LAfter.LargestIsland <= 4) and (Length(LAfter.Islands) >= 3),
    'One bridge kept absorbing the rest of a chain');
  WriteLn('chain groups=', Length(LAfter.Islands), ' largest=', LAfter.LargestIsland);
  LLimits.MaxSpan := 5;
  LAfter := LearnExamples(['mars ', 'mars ', 'site ', 'site '], LLimits);
  Check(FindIsland(LAfter.Islands, 'mars', LA) and FindIsland(LAfter.Islands, 'site', LB)
    and (LA <> LB), 'Shared separator joined unrelated topics');
  LAfter := LearnExamples(['abc', 'abc', 'DEF', 'DEF'], LLimits);
  Check(FindIsland(LAfter.Islands, 'abc', LC) and FindIsland(LAfter.Islands, 'ab', LD)
    and (LC = LD), 'Multi-byte evidence cannot consolidate');
end;

procedure CheckSpatialLearning;
const
  CWidths: array[0..2] of Integer = (2, 4, 16);
var
  LData: TLearningResult;
  LRepeat: TLearningResult;
  LBefore: TLearningResult;
  LAfter: TLearningResult;
  LLimits: TLearningLimits;
  LWidth: Integer;
  LIndex: Integer;
  LLink: Integer;
  LDistance: Integer;
  LNear: Integer;

  function AtSpan(const AData: TLearningResult; const ASpan: RawByteString): Integer;
  begin
    Check(FindIsland(AData.Islands, ASpan, Result), 'Missing spatial endpoint');
    Check(AData.Islands[Result].Position.Placed, 'Learned island has no position');
  end;

  function Gap(const AData: TLearningResult; const A, B: RawByteString): Integer;
  begin
    Result := IslandDistance(AData.Islands[AtSpan(AData, A)].Position,
      AData.Islands[AtSpan(AData, B)].Position);
  end;

begin
  LLimits := DefaultLearningLimits;
  LLimits.MaxLinks := 2;
  LLimits.MaxSpan := 1;
  LLimits.MaxDistance := 0;
  LLimits.MaxProvenance := 0;
  LData := LearnExamples(['AB', 'CD'], LLimits);
  Check((Length(LData.LinkEvidence) = 2) and
    FindLink(LData.Islands, 'A', '', 'B', LIndex, LLink) and
    FindLink(LData.Islands, 'C', '', 'D', LIndex, LLink),
    'An early end preempted a positive continuation');
  Check((Length(LData.Evidence[0].Contributions) = 0) and
    (Length(LData.LinkEvidence[0].Contributions) = 0) and (LData.DroppedProvenance > 0),
    'Zero provenance limit still recorded audit entries');
  LLimits := DefaultLearningLimits;
  LLimits.MaxSpan := 1;
  LBefore := LearnExamples(['AB', 'AB', 'AC', 'AC', 'AC', 'AC'], LLimits);
  LDistance := Gap(LBefore, 'A', 'B');
  LAfter := MergeLearningResults([LBefore, LearnExamples(['AB', 'AB', 'AB'], LLimits)]);
  LNear := Gap(LAfter, 'A', 'B');
  Check((LDistance > LNear) and (LNear > 0), 'Reinforcement did not move distinct islands');
  LAfter := MergeLearningResults([LAfter,
    LearnExamples(['AB', 'AB', 'AB', 'AB', 'AB'], LLimits)]);
  Check(AtSpan(LAfter, 'A') = AtSpan(LAfter, 'B'), 'Nearby strong islands failed to merge');
  LAfter := MergeLearningResults([LAfter, LearnExamples(['AC', 'AC', 'AC', 'AC'], LLimits)]);
  Check(Gap(LAfter, 'A', 'B') > 0, 'Contradictory learning failed to separate islands');
  WriteLn('3d drift=', LDistance, ' -> ', LNear, ' -> merged -> ', Gap(LAfter, 'A', 'B'));
  for LWidth in CWidths do
  begin
    LLimits.MaxSpan := LWidth;
    LData := LearnExamples(['AB', 'AB', 'AB', 'AB', 'AC', 'AC', 'AC', 'AC', 'AC',
      'AC'], LLimits);
    Check((Gap(LData, 'A', 'B') > 0) and (Gap(LData, 'A', 'C') > 0),
      'Overlapping evidence amplified a 6/10 bridge');
    LData := LearnExamples(['AB', 'AB', 'AB', 'AB', 'AB', 'AC', 'AC', 'AC', 'AC',
      'AC'], LLimits);
    Check((Gap(LData, 'A', 'B') > 0) and (Gap(LData, 'A', 'C') > 0),
      'Balanced evidence acquired a union');
    LData := LearnExamples(['AB', 'AB', 'AB', 'AB', 'AB', 'AB', 'AB',
      'AC', 'AC', 'AC'], LLimits);
    Check(AtSpan(LData, 'A') = AtSpan(LData, 'B'), '7/10 evidence was lost');
    LData := LearnExamples([' AX', ' AX', #1'BY', #1'BY', ' AZ', ' AZ'], LLimits);
    Check((Gap(LData, 'A', 'X') > 0) and (Gap(LData, 'A', 'Z') > 0),
      'Conflict did not split a multi-byte association');
    LData := LearnExamples(['AB', 'AB', 'AC', 'AC', 'AD', 'AD', 'AE', 'AE',
      'AF', 'AF', 'AG', 'AG'], LLimits);
    Check((Gap(LData, 'A', 'B') > 0) and (Gap(LData, 'A', 'G') > 0),
      'High-degree hub absorbed unrelated destinations');
    LData := LearnExamples(['ABCDEFGHIJKL', 'ABCDEFGHIJKL', 'KL'], LLimits);
    LRepeat := LearnExamples(['KL', 'ABCDEFGHIJKL', 'ABCDEFGHIJKL'], LLimits);
    if LWidth <= 2 then
    begin
      Check(LData.LargestIsland <= 4, 'Unbounded short-width chain');
    end
    else
    begin
      Check(LData.LargestIsland <= Min(128, Max(8, Ceil(Sqrt(Length(LData.Evidence))))),
        'Multi-byte chain exceeded community bound');
    end;
    Check(Length(LData.Islands) = Length(LRepeat.Islands),
      'Reordered evidence changed island count');
    for LIndex := 0 to High(LData.Islands) do
    begin
      Check((LData.Islands[LIndex].Spans[0] = LRepeat.Islands[LIndex].Spans[0]) and
        (IslandDistance(LData.Islands[LIndex].Position, LRepeat.Islands[LIndex].Position) = 0),
        'Reordered evidence changed the layout');
    end;
  end;
end;

procedure CheckMultiByteCeilingAndRelabeling;
var
  LLimits: TLearningLimits;
  LData: TLearningResult;
  LMapped: TLearningResult;
  LIsland: TMuseIsland;
  LSpan: RawByteString;
  LPureMulti: Boolean;
  LFoundLargeMulti: Boolean;
  LExamples: array of RawByteString;
  LRelabeled: array of RawByteString;
  I: Integer;
  J: Integer;
  LP1: TIslandPosition;
  LP2: TIslandPosition;
  LP3: TIslandPosition;

  function RelabelBytes(const AInput: RawByteString;
    const AMask: Byte): RawByteString;
  var
    K: Integer;
  begin
    SetLength(Result, Length(AInput));
    for K := 1 to Length(AInput) do
    begin
      Result[K] := AnsiChar(Byte(AInput[K]) xor AMask);
    end;
  end;

  function IslandPosOf(const AResult: TLearningResult;
    const ASpan: RawByteString): TIslandPosition;
  var
    LIdx: Integer;
  begin
    Check(FindIsland(AResult.Islands, ASpan, LIdx), 'Span missing: ' + ASpan);
    Result := AResult.Islands[LIdx].Position;
  end;

  function IslandIdOf(const AResult: TLearningResult;
    const ASpan: RawByteString): Cardinal;
  var
    LIdx: Integer;
  begin
    Check(FindIsland(AResult.Islands, ASpan, LIdx), 'Span missing: ' + ASpan);
    Result := AResult.Islands[LIdx].Id;
  end;

begin
  { 1. Dense recurring multi-byte phrase escapes the old <=4 pure-multi ceiling
       while remaining bounded by LLimit. }
  LLimits := DefaultLearningLimits;
  LLimits.MaxSpan := 8;
  LLimits.MaxDistance := 8;
  SetLength(LExamples, 8);
  for I := 0 to High(LExamples) do
  begin
    LExamples[I] := 'encyclopedia';
  end;
  LData := LearnExamples(LExamples, LLimits);
  LFoundLargeMulti := False;
  for LIsland in LData.Islands do
  begin
    if Length(LIsland.Spans) > 4 then
    begin
      LPureMulti := True;
      for LSpan in LIsland.Spans do
      begin
        if Length(LSpan) < 2 then
        begin
          LPureMulti := False;
          Break;
        end;
      end;
      if LPureMulti then
      begin
        LFoundLargeMulti := True;
        Break;
      end;
    end;
  end;
  Check(LFoundLargeMulti, 'Pure multi-byte phrase stayed trapped at <= 4 spans');
  Check(LData.LargestIsland <= Min(128, Max(8, Ceil(Sqrt(Length(LData.Evidence))))),
    'Multi-byte consolidation exceeded community limit');

  { 2. Single-bridge 1D chain stays bounded at <= 4 spans. }
  LLimits.MaxSpan := 1;
  LLimits.MaxDistance := 4;
  LData := LearnExamples(['ABCDEFGHIJKL', 'ABCDEFGHIJKL', 'ABCDEFGHIJKL',
    'ABCDEFGHIJKL'], LLimits);
  Check(LData.LargestIsland <= 4, '1D single-bridge chain exceeded 4 spans');

  { 3. Balanced 50/50 twins keep identical 3D distance to anchor. }
  LData := LearnExamples(['APX', 'APY', 'APX', 'APY'], LLimits);
  LP1 := IslandPosOf(LData, 'A');
  LP2 := IslandPosOf(LData, 'X');
  LP3 := IslandPosOf(LData, 'Y');
  Check(IslandDistance(LP1, LP2) = IslandDistance(LP1, LP3),
    'Balanced 50/50 twins got unequal 3D distances from byte-hash bias');

  { 4. One-to-one byte relabeling preserves island clusters and distances. }
  SetLength(LExamples, 10);
  for I := 0 to 6 do
  begin
    LExamples[I] := 'UABV';
  end;
  for I := 7 to 9 do
  begin
    LExamples[I] := 'UAC';
  end;
  SetLength(LRelabeled, Length(LExamples));
  for I := 0 to High(LExamples) do
  begin
    LRelabeled[I] := RelabelBytes(LExamples[I], $5A);
  end;
  LData := LearnExamples(LExamples, LLimits);
  LMapped := LearnExamples(LRelabeled, LLimits);
  Check((Length(LData.Islands) = Length(LMapped.Islands)) and
    (LData.LargestIsland = LMapped.LargestIsland) and
    (LData.ConsolidationRounds = LMapped.ConsolidationRounds),
    'Byte relabeling changed 1-byte island consolidation');
  for I := 0 to High(LData.Evidence) do
  begin
    for J := I + 1 to High(LData.Evidence) do
    begin
      Check((IslandIdOf(LData, LData.Evidence[I].Span) =
        IslandIdOf(LData, LData.Evidence[J].Span)) =
        (IslandIdOf(LMapped, RelabelBytes(LData.Evidence[I].Span, $5A)) =
        IslandIdOf(LMapped, RelabelBytes(LData.Evidence[J].Span, $5A))),
        'Byte relabeling changed island membership partition');
      Check(IslandDistance(IslandPosOf(LData, LData.Evidence[I].Span),
        IslandPosOf(LData, LData.Evidence[J].Span)) =
        IslandDistance(IslandPosOf(LMapped, RelabelBytes(LData.Evidence[I].Span, $5A)),
        IslandPosOf(LMapped, RelabelBytes(LData.Evidence[J].Span, $5A))),
        'Byte relabeling changed pairwise 3D island distances');
    end;
  end;
end;

procedure MeasurePrefix(const APath: String);
const
  PrefixSize = 512;
var
  LFile: TFileStream;
  LBytes: TBytes;
  LSource: TLearningSource;
  LLimits: TLearningLimits;
  LResult: TLearningResult;
  LStart: QWord;
begin
  SetLength(LBytes, PrefixSize);
  LFile := TFileStream.Create(APath, fmOpenRead or fmShareDenyWrite);
  try
    LFile.ReadBuffer(LBytes[0], Length(LBytes));
  finally
    LFile.Free;
  end;
  LLimits := DefaultLearningLimits;
  LLimits.MaxSpan := 4;
  LLimits.MaxDistance := 4;
  LSource.ContentId := 'prefix';
  LSource.Selected := True;
  LSource.Stream := TShortStream.Create(LBytes, 233);
  try
    LStart := GetTickCount64;
    LResult := LearnIslands([LSource], LLimits);
    WriteLn('prefix bytes=', LResult.SelectedBytes, ' sha256=', LResult.SourceDigests[0],
      ' elapsed-ms=', GetTickCount64 - LStart);
    WriteLn('spans=', Length(LResult.Evidence), ' links=', Length(LResult.LinkEvidence),
      ' islands=', Length(LResult.Islands), ' pruned-spans=', LResult.PrunedEvidence,
      ' pruned-links=', LResult.PrunedLinks);
    Check((LResult.SelectedBytes = PrefixSize) and
      (LResult.SpanObservations = 4 * PrefixSize - 6), 'Incorrect rolling span count');
  finally
    LSource.Stream.Free;
  end;
end;

procedure CheckSpatialArithmetic;
var
  LA: TIslandPosition;
  LB: TIslandPosition;
  LC: TIslandPosition;
begin
  LA.X := -2000000000;
  LA.Y := 0;
  LA.Z := 0;
  LA.Placed := True;
  LB.X := 2000000000;
  LB.Y := 0;
  LB.Z := 0;
  LB.Placed := True;
  Check(IslandDistance(LA, LB) = High(Integer),
    'Wide axis IslandDistance did not clamp cleanly');

  LA.X := -800000000;
  LA.Y := -800000000;
  LA.Z := -800000000;
  LB.X := 800000000;
  LB.Y := 800000000;
  LB.Z := 800000000;
  Check(IslandDistance(LA, LB) = High(Integer),
    'Wide diagonal IslandDistance did not clamp cleanly');

  LA.X := Low(Integer);
  LA.Y := Low(Integer);
  LA.Z := Low(Integer);
  LB.X := High(Integer);
  LB.Y := High(Integer);
  LB.Z := High(Integer);
  Check(IslandDistance(LA, LB) = High(Integer),
    'Extreme Int32 IslandDistance did not clamp cleanly');

  LA.X := 0;
  LA.Y := 0;
  LA.Z := 0;
  LB.X := 3;
  LB.Y := 4;
  LB.Z := 0;
  Check(IslandDistance(LA, LB) = 5, 'Exact 3-4-5 IslandDistance failed');

  LA.X := -1000000;
  LA.Y := -1000000;
  LA.Z := -1000000;
  LB.X := 1000000;
  LB.Y := 1000000;
  LB.Z := 1000000;
  Check(IslandDistance(LA, LB) = 3464101,
    'Integer cube diagonal IslandDistance mismatch');

  LA.X := 10;
  LA.Y := 20;
  LA.Z := 30;
  LB.X := 40;
  LB.Y := 50;
  LB.Z := 60;
  LC := Centroid(LA, LB, 0, 0);
  Check((not LC.Placed) and (LC.X = 0) and (LC.Y = 0) and (LC.Z = 0),
    'Zero-mass Centroid did not return unplaced origin');
  LC := Centroid(LA, LB, -1, 5);
  Check(not LC.Placed, 'Negative-mass Centroid did not return unplaced origin');
  LC := Centroid(LA, LB, 1, 2);
  Check(LC.Placed and (LC.X = 30) and (LC.Y = 40) and (LC.Z = 50),
    'Weighted Centroid calculation mismatch');
end;

procedure CheckSymmetricWlGeometry;
var
  LLimits: TLearningLimits;
  LOrig: TLearningResult;
  LPerm: TLearningResult;
  LSwapped: TLearningResult;
  I: Integer;
  LIdxX: Integer;
  LIdxY: Integer;
  LAnchorPos: TIslandPosition;
  LPosX: TIslandPosition;
  LPosY: TIslandPosition;
  LTransA: TIslandPosition;
  LTransX: TIslandPosition;
  LTransY: TIslandPosition;
  LReflA: TIslandPosition;
  LReflX: TIslandPosition;
  LReflY: TIslandPosition;
  LSpan: RawByteString;
  LAnchors: array[0..5] of RawByteString;
begin
  { Truly isomorphic balanced siblings ('cue >x' / 'cue >y') must keep equal
    WL 3D distances from every shared anchor under permutation, byte swap,
    translation, and reflection. }
  LLimits := DefaultLearningLimits;
  LLimits.MaxSpan := 8;
  LLimits.MaxDistance := 16;
  LOrig := LearnExamples([
    'cue >x', 'cue >y', 'cue >x', 'cue >y',
    'cue >x', 'cue >y', 'cue >x', 'cue >y'
  ], LLimits);
  LPerm := LearnExamples([
    'cue >y', 'cue >x', 'cue >y', 'cue >x',
    'cue >y', 'cue >x', 'cue >y', 'cue >x'
  ], LLimits);
  LSwapped := LearnExamples([
    'cue >1', 'cue >2', 'cue >1', 'cue >2',
    'cue >1', 'cue >2', 'cue >1', 'cue >2'
  ], LLimits);
  Check(FindIsland(LOrig.Islands, 'x', LIdxX) and
    FindIsland(LOrig.Islands, 'y', LIdxY) and (LIdxX <> LIdxY),
    'Balanced isomorphic siblings merged arbitrarily');
  LPosX := LOrig.Islands[LIdxX].Position;
  LPosY := LOrig.Islands[LIdxY].Position;
  Check(LPosX.Placed and LPosY.Placed, 'Balanced siblings were not placed');
  LAnchors[0] := '>';
  LAnchors[1] := 'cue >';
  LAnchors[2] := 'c';
  LAnchors[3] := 'u';
  LAnchors[4] := 'e';
  LAnchors[5] := ' ';
  for I := 0 to High(LAnchors) do
  begin
    LSpan := LAnchors[I];
    Check(FindIsland(LOrig.Islands, LSpan, LIdxX), 'Missing anchor: ' + LSpan);
    LAnchorPos := LOrig.Islands[LIdxX].Position;
    Check(IslandDistance(LAnchorPos, LPosX) = IslandDistance(LAnchorPos, LPosY),
      'WL 3D geometry broke symmetry between isomorphic siblings at ' + LSpan);
    LTransA := LAnchorPos;
    LTransX := LPosX;
    LTransY := LPosY;
    Inc(LTransA.X, 500000);
    Inc(LTransX.X, 500000);
    Inc(LTransY.X, 500000);
    Check(IslandDistance(LTransA, LTransX) = IslandDistance(LTransA, LTransY),
      'Translation broke symmetric sibling distances');
    LReflA := LAnchorPos;
    LReflX := LPosX;
    LReflY := LPosY;
    LReflA.X := -LReflA.X;
    LReflX.X := -LReflX.X;
    LReflY.X := -LReflY.X;
    Check(IslandDistance(LReflA, LReflX) = IslandDistance(LReflA, LReflY),
      'Reflection broke symmetric sibling distances');
  end;
  Check(Length(LOrig.Islands) = Length(LPerm.Islands),
    'Source permutation changed island count on symmetric siblings');
  Check(FindIsland(LPerm.Islands, 'x', LIdxX) and
    FindIsland(LPerm.Islands, 'y', LIdxY) and
    (IslandDistance(LPosX, LPosY) =
    IslandDistance(LPerm.Islands[LIdxX].Position,
    LPerm.Islands[LIdxY].Position)),
    'Source permutation changed sibling separation');
  Check(FindIsland(LSwapped.Islands, '1', LIdxX) and
    FindIsland(LSwapped.Islands, '2', LIdxY) and
    (IslandDistance(LPosX, LPosY) =
    IslandDistance(LSwapped.Islands[LIdxX].Position,
    LSwapped.Islands[LIdxY].Position)),
    'Sibling relabeling changed separation');
end;

procedure CheckLarge64BitStreamBoundaries;
const
  CBlockBytes = 1048576;
  COver4GiB = Int64(4295352205);
  CExact4GiB = Int64(4294967296);
  CHighStart = Int64(4294967296) + 4096;
  CPayloadLen = 2048;
var
  LCloudOpts: TCloudLearnOptions;
  LCloudStats: TCloudLearnStats;
  LClouds: TMuseClouds;
  LCorpus: TCorpus;
  LData: TLearningResult;
  LHit: Boolean;
  LLimits: TLearningLimits;
  LProbeIslands: TMuseIslands;
  LSources: array[0..0] of TLearningSource;
  LStream: TVirtualLargeStream;
begin
  Check(Min(Int64(CBlockBytes), COver4GiB) = Int64(CBlockBytes),
    '64-bit Math.Min truncated >4 GiB operand');
  Check(Max(Int64(0), COver4GiB) = COver4GiB,
    '64-bit Math.Max truncated >4 GiB operand');

  { 1. End-to-end seekable slice starting past 4 GiB through TCorpus & LearnClouds. }
  LStream := TVirtualLargeStream.Create(CHighStart + CPayloadLen, CHighStart,
    'alpha->beta->gamma->done.'#10, False);
  try
    LSources[0] := Default(TLearningSource);
    LSources[0].ContentId := 'high-4gib-slice';
    LSources[0].Selected := True;
    LSources[0].Stream := LStream;

    LLimits := DefaultLearningLimits;
    LLimits.MaxSpan := 8;
    LLimits.MaxDistance := 8;
    LLimits.MaxEvidence := 256;
    LLimits.MaxLinks := 256;
    LLimits.Workers := 1;

    LData := Default(TLearningResult);
    LData.Limits := LLimits;
    SetLength(LData.SourceLengths, 1);
    SetLength(LData.SourceDigests, 1);
    LData.SourceLengths[0] := CPayloadLen;
    LData.SourceDigests[0] := 'high4gib';
    LData.SelectedBytes := CPayloadLen;

    LCorpus := TCorpus.Create;
    try
      LCorpus.BeginSource(0, True, CHighStart);
      LCorpus.Recount(LData, LSources);
    finally
      LCorpus.Free;
    end;
    Check((Length(LData.Evidence) > 0) and (Length(LData.LinkEvidence) > 0),
      'TCorpus.Recount failed on >4 GiB seekable offset');

    LStream.Position := CHighStart;
    LProbeIslands := LearnExamples(['alpha->beta->gamma->done.'#10,
      'alpha->beta->gamma->done.'#10], LLimits).Islands;
    LCloudOpts := DefaultCloudLearnOptions;
    LCloudOpts.MaxClouds := 64;
    LCloudOpts.Workers := 1;
    LClouds := LearnClouds(LSources, LProbeIslands, LCloudOpts, LCloudStats);
    Check((LCloudStats.SelectedBytes = CPayloadLen) and
      (LCloudStats.ProcessedBytes = CPayloadLen) and (Length(LClouds) >= 0),
      'LearnClouds failed on >4 GiB seekable offset');
  finally
    LStream.Free;
  end;

  { 2. Exact >4 GiB and exact 2^32 length probes into TCorpus.Recount. }
  for LHit := False to True do
  begin
    if LHit then
    begin
      LStream := TVirtualLargeStream.Create(CExact4GiB, 0, 'ab', True);
    end
    else
    begin
      LStream := TVirtualLargeStream.Create(COver4GiB, 0, 'ab', True);
    end;
    try
      LSources[0] := Default(TLearningSource);
      LSources[0].ContentId := 'probe-4gib-corpus';
      LSources[0].Selected := True;
      LSources[0].Stream := LStream;

      LData := Default(TLearningResult);
      LData.Limits := DefaultLearningLimits;
      LData.Limits.Workers := 1;
      SetLength(LData.SourceLengths, 1);
      SetLength(LData.SourceDigests, 1);
      LData.SourceLengths[0] := LStream.Size;
      LData.SourceDigests[0] := 'probe4gib';
      LData.SelectedBytes := LStream.Size;

      LCorpus := TCorpus.Create;
      try
        LCorpus.BeginSource(0, True, 0);
        try
          LCorpus.Recount(LData, LSources);
          Check(False, 'Expected first-block probe hit in TCorpus.Recount');
        except
          on ELargeStreamProbeHit do
          begin
          end;
        end;
      finally
        LCorpus.Free;
      end;
      Check((LStream.ObservedPos = 0) and
        (LStream.ObservedCount = CBlockBytes + DefaultMaximumSpan + 1),
        'TCorpus.Recount truncated >4 GiB block size (got ' +
        IntToStr(LStream.ObservedCount) + ')');
    finally
      LStream.Free;
    end;
  end;

  { 3. Exact >4 GiB length probe into LearnClouds block partitioning. }
  LStream := TVirtualLargeStream.Create(COver4GiB, 0, 'ab', True);
  try
    LSources[0] := Default(TLearningSource);
    LSources[0].ContentId := 'probe-4gib-clouds';
    LSources[0].Selected := True;
    LSources[0].Stream := LStream;
    LCloudOpts := DefaultCloudLearnOptions;
    LCloudOpts.MaxClouds := 64;
    LCloudOpts.Workers := 1;
    try
      LearnClouds(LSources, LProbeIslands, LCloudOpts, LCloudStats);
      Check(False, 'Expected first-block probe hit in LearnClouds');
    except
      on ELargeStreamProbeHit do
      begin
      end;
    end;
    Check((LStream.ObservedPos = 0) and (LStream.ObservedCount >= CBlockBytes),
      'LearnClouds truncated >4 GiB block size (got ' +
      IntToStr(LStream.ObservedCount) + ')');
  finally
    LStream.Free;
  end;
end;

procedure CheckRankedEndSpansOptIn;
var
  LDefault: TLearningResult;
  LHasLateDefault: Boolean;
  LHasLateRanked: Boolean;
  LHasOneByteRanked: Boolean;
  LI: Integer;
  LLink: TLinkEvidence;
  LLimits: TLearningLimits;
  LRanked: TLearningResult;
  LSources: array of TLearningSource;
  LStreams: array of TMemoryStream;
  LText: RawByteString;
  LA: Byte;
  LB: Byte;
begin
  FillChar(LLimits, SizeOf(LLimits), $FF);
  LLimits := DefaultLearningLimits;
  Check(not LLimits.RankedEndSpans,
    'DefaultLearningLimits left RankedEndSpans uninitialized');
  { Build 520 unique 2-byte early EOF suffixes (filling the 512-slot FIFO)
    followed by 12 occurrences of recurring late EOF suffix 'Q:E:'. }
  SetLength(LSources, 532);
  SetLength(LStreams, 532);
  try
    for LI := 0 to 519 do
    begin
      LA := Byte(Ord('a') + (LI div 20));
      LB := Byte(Ord('a') + (LI mod 20));
      LText := 'xxx' + AnsiChar(LA) + AnsiChar(LB);
      LStreams[LI] := TMemoryStream.Create;
      LStreams[LI].WriteBuffer(LText[1], Length(LText));
      LStreams[LI].Position := 0;
      LSources[LI] := Default(TLearningSource);
      LSources[LI].ContentId := 'early-' + IntToStr(LI);
      LSources[LI].Selected := True;
      LSources[LI].Stream := LStreams[LI];
    end;
    LText := 'Z!Q:E:';
    for LI := 520 to 531 do
    begin
      LStreams[LI] := TMemoryStream.Create;
      LStreams[LI].WriteBuffer(LText[1], Length(LText));
      LStreams[LI].Position := 0;
      LSources[LI] := Default(TLearningSource);
      LSources[LI].ContentId := 'late-' + IntToStr(LI);
      LSources[LI].Selected := True;
      LSources[LI].Stream := LStreams[LI];
    end;

    LLimits := DefaultLearningLimits;
    LLimits.MaxEvidence := 1024;
    LLimits.MaxLinks := 1024;
    LLimits.Workers := 1;
    LDefault := LearnIslands(LSources, LLimits);

    for LI := 0 to High(LStreams) do
    begin
      LStreams[LI].Position := 0;
    end;
    LLimits.RankedEndSpans := True;
    LRanked := LearnIslands(LSources, LLimits);
  finally
    for LI := 0 to High(LStreams) do
    begin
      LStreams[LI].Free;
    end;
  end;

  LHasLateDefault := False;
  for LLink in LDefault.LinkEvidence do
  begin
    if (LLink.Value = '') and (LLink.Cue = 'Q:E:') then
    begin
      LHasLateDefault := True;
      Break;
    end;
  end;
  LHasLateRanked := False;
  LHasOneByteRanked := False;
  for LLink in LRanked.LinkEvidence do
  begin
    if (LLink.Value = '') and (LLink.Cue = 'Q:E:') and (LLink.Support = 12) then
    begin
      LHasLateRanked := True;
    end;
    if (LLink.Value = '') and (Length(LLink.Cue) = 1) and (LLink.Support > 0) then
    begin
      LHasOneByteRanked := True;
    end;
  end;
  Check(LDefault.Adaptive and LRanked.Adaptive,
    'CheckRankedEndSpansOptIn must exercise adaptive TCorpus path');
  Check(not LHasLateDefault,
    'Default FIFO path unexpectedly admitted late suffix beyond 512 slots');
  Check(LHasLateRanked,
    'RankedEndSpans=True failed to retain recurring late EOF suffix Q:E:');
  Check(LHasOneByteRanked,
    'RankedEndSpans=True starved 1-byte ADict.Ends links');
end;

begin
  CheckRollingEvidence;
  CheckConditionalLinks;
  CheckSplitAndCollision;
  CheckSpanGroupsAndJointContext;
  CheckMerge;
  CheckLimits;
  CheckConsolidation;
  CheckSpatialLearning;
  CheckMultiByteCeilingAndRelabeling;
  CheckSpatialArithmetic;
  CheckSymmetricWlGeometry;
  CheckLarge64BitStreamBoundaries;
  CheckRankedEndSpansOptIn;
  if ParamCount = 1 then
  begin
    MeasurePrefix(ParamStr(1));
  end;
  WriteLn('PASS Muse source evidence and learned islands');
end.
