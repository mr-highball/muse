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
  Classes,
  SysUtils,
  muse.checks,
  muse.learning,
  muse.training,
  muse.model;

type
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
  LLimits := Default(TLearningLimits);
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
  LLimits := Default(TLearningLimits);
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
  LLimits := Default(TLearningLimits);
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
    FindIsland(LResult.Islands, 'MAR', LOther) and (LIsland <> LOther),
    'Span membership collapsed to a shared first-byte bucket');
end;

procedure CheckSplitAndCollision;
var
  LModel: TMuseIslands;
  LSource: Integer;
  LTarget: Integer;
  LLink: Integer;
begin
  { The contexts (A, space) and (B, #1) share a lookup bucket. }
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
  LLimits := Default(TLearningLimits);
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
  LLimits := Default(TLearningLimits);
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

begin
  CheckRollingEvidence;
  CheckConditionalLinks;
  CheckSplitAndCollision;
  CheckSpanGroupsAndJointContext;
  CheckMerge;
  if ParamCount = 1 then
  begin
    MeasurePrefix(ParamStr(1));
  end;
  WriteLn('PASS Muse source evidence and learned islands');
end.
