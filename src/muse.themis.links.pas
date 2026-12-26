(*
Copyright (c) 2026 mr-highball
SPDX-License-Identifier: LicenseRef-Muse-NC-1.0
Muse - noncommercial research and use with attribution.
Commercial use requires written permission. See LICENSE and NOTICE.md.
*)
unit muse.themis.links;

{$mode delphi}
{$H+}

interface

uses
  Classes,
  muse.model,
  muse.themis.graph,
  muse.themis.backoff;

const
  ThemisShortlist = 12;
  ThemisLinkMaximum = 128 * 1024 * 1024;

type
  TThemisBridge = record
    Value: RawByteString;
    LeftMatch: Integer;
    RightMatch: Integer;
    Support: Integer;
  end;
  TThemisBridges = array of TThemisBridge;

  { This artifact contains training witnesses. Keep it private with its
    source. A prompt activates local transitions, never a saved answer. }
  TThemisLinks = class
  private type
    TPosting = packed record
      Key: Cardinal;
      Offset: Cardinal;
      Next: Byte;
    end;
    TBucket = packed record
      Start: Cardinal;
      Count: Cardinal;
    end;
    TDirectory = array of TBucket;
    TPage = record
      Number: Integer;
      Data: RawByteString;
    end;
    TRegion = record
      First: Integer;
      Strength: Double;
    end;
    TArc = record
      Previous: Integer;
      Weight: Double;
      Region: Integer;
      Position: Integer;
    end;
  private
    FReader: TFileStream;
    FBackoff: TThemisBackoff;
    FDirectory: TDirectory;
    FOffset: Int64;
    FSize: Integer;
    FPages: array of TPage;
    FChecks: RawByteString;
    FReads: Int64;
    FHeads: array of Integer;
    FArcs: array of TArc;
    FSpans: array of RawByteString;
    FSpanStarts: array of Integer;
    FActive: Integer;
    FPromptLength: Integer;
    FReflectionSpans: array of RawByteString;
    FReflectionStarts: array of Integer;
    function Page(const ANumber: Integer): RawByteString;
    procedure ReadAt(const AOffset: Int64; var AData; const ACount: Integer);
    function ReadPosting(const AIndex: Cardinal): TPosting;
    procedure ClearRegions;
  public
    constructor Open(const AFile, ASourceHash: String);
    destructor Destroy; override;
    procedure Verify;
    procedure Activate(const APrompt: RawByteString; const AHistory: TMuseSpans);
    function BeginReflection(const APrompt: RawByteString;
      const AOutput: RawByteString): Integer;
    procedure EndReflection;
    function Choices(const AContext: RawByteString; const ABase: TThemisChoices;
      const AUseCues: Boolean): TThemisChoices;
    function Bridges(const ALeft, ARight: RawByteString;
      const AMaxBytes: Integer): TThemisBridges;
    property Reads: Int64 read FReads;
    property ActiveRegions: Integer read FActive;
  end;

procedure LearnThemisLinks(const ASource: String; const ABytes: Int64;
  const ASourceHash, AOutput: String);

implementation

uses
  Math,
  SysUtils,
  muse.themis;

const
  CMagic: RawByteString = 'MUSLNK01';
  CBuckets = 1 shl 20;
  CReservoir = 64;
  CPageSize = 8192;
  CRegionSize = 768;
  CRegions = 32;
  CMaxKeys = 128;

function BucketOf(const AKey: Cardinal): Cardinal; inline;
begin
  Result := Cardinal(((QWord(AKey xor (AKey shr 16)) * 2654435761) shr 12)
    and (CBuckets - 1));
end;

function KeyAt(const AData: RawByteString; const AStart: Integer): Cardinal; inline;
begin
  Move(AData[AStart], Result, 4);
end;

procedure LearnThemisLinks(const ASource: String; const ABytes: Int64;
  const ASourceHash, AOutput: String);
var
  LData: RawByteString;
  LBackoff: TThemisBackoff;
  LInput: TFileStream;
  LOutput: TFileStream;
  LDirectory: TThemisLinks.TDirectory;
  LCursor: array of Cardinal;
  LPostings: array of TThemisLinks.TPosting;
  LBody: RawByteString;
  LDirectoryStream: TMemoryStream;
  LIndex: Integer;
  LBucket: Cardinal;
  LStart: Cardinal;
  LSlot: Cardinal;
  LTotal: Cardinal;
  LPosition: Cardinal;
  LCount: Cardinal;
  LKey: Cardinal;
  LHash: RawByteString;
  LChecks: RawByteString;
  LSize: Cardinal;
  LPage: RawByteString;
  LPages: Integer;
  LStage: String;
  LId: TGuid;
  LBytes: Integer;
  LWritten: Integer;

  procedure WritePages(const AData; const ALength: Integer);
  var
    LRemaining: Integer;
    LNext: Integer;
    LSource: PByte;
  begin
    LSource := @AData;
    LRemaining := ALength;
    while LRemaining > 0 do
    begin
      LNext := Min(LRemaining, CPageSize - LWritten);
      Move(LSource^, LPage[LWritten + 1], LNext);
      Inc(LSource, LNext);
      Inc(LWritten, LNext);
      Dec(LRemaining, LNext);
      if LWritten = CPageSize then
      begin
        LOutput.WriteBuffer(LPage[1], CPageSize);
        LHash := ThemisHash(LPage);
        Move(LHash[1], LChecks[1 + 64 * LPages], 64);
        Inc(LPages);
        LWritten := 0;
      end;
    end;
  end;

begin
  if (ABytes < 8192) or (ABytes > ThemisLinkMaximum) or
    (Length(ASourceHash) <> 64) or FileExists(AOutput) or (CreateGuid(LId) <> 0) then
  begin
    raise EArgumentException.Create('Expected 8 KiB to 128 MiB, source digest and a new link file');
  end;
  LInput := TFileStream.Create(ASource, fmOpenRead or fmShareDenyWrite);
  try
    SetLength(LData, ABytes);
    LInput.ReadBuffer(LData[1], ABytes);
  finally
    LInput.Free;
  end;
  if ThemisHash(LData) <> ASourceHash then
  begin
    raise EReadError.Create('Themis link source differs from the learned graph');
  end;
  LBytes := ABytes;
  LBackoff := TThemisBackoff.Create;
  LDirectoryStream := TMemoryStream.Create;
  LStage := AOutput + GUIDToString(LId) + '.part';
  try
    LBackoff.Feed(LData);
    SetLength(LDirectory, CBuckets);
    for LIndex := 1 to LBytes - 4 do
    begin
      LKey := KeyAt(LData, LIndex);
      Inc(LDirectory[BucketOf(LKey)].Count);
    end;
    LTotal := 0;
    for LIndex := 0 to CBuckets - 1 do
    begin
      LDirectory[LIndex].Start := LTotal;
      Inc(LTotal, Min(Cardinal(CReservoir), LDirectory[LIndex].Count));
    end;
    SetLength(LCursor, CBuckets);
    SetLength(LPostings, LTotal);
    { Evenly stratify occurrences over the whole training prefix. Verify
      exact keys at lookup so unrelated bucket occupants cannot vote. }
    for LIndex := 1 to LBytes - 4 do
    begin
      LKey := KeyAt(LData, LIndex);
      LBucket := BucketOf(LKey);
      LPosition := LCursor[LBucket];
      Inc(LCursor[LBucket]);
      LCount := LDirectory[LBucket].Count;
      LSlot := LPosition;
      if LCount > CReservoir then
      begin
        LSlot := (Int64(LPosition) * CReservoir) div LCount;
        if (LPosition > 0) and
          ((Int64(LPosition - 1) * CReservoir) div LCount = LSlot) then
        begin
          Continue;
        end;
      end;
      LStart := LDirectory[LBucket].Start + LSlot;
      LPostings[LStart].Key := LKey;
      LPostings[LStart].Offset := LIndex - 1;
      LPostings[LStart].Next := Byte(LData[LIndex + 4]);
    end;
    LCursor := nil;
    LDirectoryStream.WriteBuffer(CMagic[1], 8);
    LDirectoryStream.WriteBuffer(ASourceHash[1], 64);
    LDirectoryStream.WriteBuffer(LBytes, SizeOf(LBytes));
    LDirectoryStream.WriteBuffer(LDirectory[0], CBuckets * SizeOf(LDirectory[0]));
    LBackoff.SaveToStream(LDirectoryStream);
    LPages := (Int64(LTotal) * SizeOf(LPostings[0]) + LBytes + CPageSize - 1) div CPageSize;
    SetLength(LChecks, LPages * 64);
    LSize := LDirectoryStream.Size + Length(LChecks);
    SetLength(LPage, CPageSize);
    LPages := 0;
    LWritten := 0;
    LOutput := TFileStream.Create(LStage, fmCreate or fmShareExclusive);
    try
      LOutput.Position := 68 + LSize;
      WritePages(LData[1], LBytes);
      WritePages(LPostings[0], Length(LPostings) * SizeOf(LPostings[0]));
      if LWritten <> 0 then
      begin
        LBody := StringOfChar(#0, CPageSize - LWritten);
        WritePages(LBody[1], Length(LBody));
      end;
      LDirectoryStream.WriteBuffer(LChecks[1], Length(LChecks));
      SetLength(LBody, LSize);
      Move(LDirectoryStream.Memory^, LBody[1], LSize);
      LHash := ThemisHash(LBody);
      LOutput.Position := 0;
      LOutput.WriteBuffer(LSize, 4);
      LOutput.WriteBuffer(LHash[1], 64);
      LOutput.WriteBuffer(LBody[1], LSize);
    finally
      LOutput.Free;
    end;
    PublishThemis(LStage, AOutput);
  finally
    LDirectoryStream.Free;
    LBackoff.Free;
    if FileExists(LStage) then
    begin
      DeleteFile(LStage);
    end;
  end;
end;

constructor TThemisLinks.Open(const AFile, ASourceHash: String);
var
  LSize: Cardinal;
  LMeta: TMemoryStream;
  LHash: RawByteString;
  LBody: RawByteString;
  LIndex: Integer;
  LTotal: Cardinal;
  LPages: Integer;
  LCount: Int64;
begin
  inherited Create;
  FReader := TFileStream.Create(AFile, fmOpenRead or fmShareDenyWrite);
  FReader.ReadBuffer(LSize, 4);
  if (LSize < 76 + CBuckets * SizeOf(TBucket)) or (LSize > 128 * 1024 * 1024) then
  begin
    raise EReadError.Create('Invalid Themis link directory size');
  end;
  SetLength(LHash, 64);
  SetLength(LBody, LSize);
  FReader.ReadBuffer(LHash[1], 64);
  FReader.ReadBuffer(LBody[1], LSize);
  if (ThemisHash(LBody) <> LHash) or (Copy(LBody, 1, 8) <> CMagic) or
    (Copy(LBody, 9, 64) <> ASourceHash) then
  begin
    raise EReadError.Create('Damaged or unrelated Themis links');
  end;
  FOffset := FReader.Position;
  LMeta := TMemoryStream.Create;
  try
    LMeta.WriteBuffer(LBody[1], LSize);
    LMeta.Position := 72;
    LMeta.ReadBuffer(FSize, SizeOf(FSize));
    if (FSize < 8192) or (FSize > ThemisLinkMaximum) then
    begin
      raise EReadError.Create('Invalid witness length');
    end;
    SetLength(FDirectory, CBuckets);
    LMeta.ReadBuffer(FDirectory[0], CBuckets * SizeOf(TBucket));
    LTotal := 0;
    LCount := 0;
    for LIndex := 0 to CBuckets - 1 do
    begin
      if FDirectory[LIndex].Start <> LTotal then
      begin
        raise EReadError.Create('Invalid posting offset');
      end;
      Inc(LTotal, Min(Cardinal(CReservoir), FDirectory[LIndex].Count));
      Inc(LCount, FDirectory[LIndex].Count);
    end;
    if LCount <> FSize - 4 then
    begin
      raise EReadError.Create('Unexpected link count');
    end;
    FBackoff := TThemisBackoff.Create;
    FBackoff.LoadFromStream(LMeta);
    if FBackoff.Total <> FSize then
    begin
      raise EReadError.Create('Mismatched Themis backoff data');
    end;
    LPages := (Int64(LTotal) * SizeOf(TPosting) + FSize + CPageSize - 1) div CPageSize;
    SetLength(FChecks, LPages * 64);
    LMeta.ReadBuffer(FChecks[1], Length(FChecks));
    if (LMeta.Position <> LMeta.Size) or
      (FReader.Size <> FOffset + Int64(LPages) * CPageSize) then
    begin
      raise EReadError.Create('Inconsistent Themis link file length');
    end;
  finally
    LMeta.Free;
  end;
  SetLength(FPages, 2039);
  SetLength(FHeads, 65536);
  SetLength(FArcs, CRegions * CRegionSize);
end;

destructor TThemisLinks.Destroy;
begin
  FReader.Free;
  FBackoff.Free;
  inherited Destroy;
end;

function TThemisLinks.Page(const ANumber: Integer): RawByteString;
var
  LSlot: Integer;
begin
  if (ANumber < 0) or (ANumber >= Length(FChecks) div 64) then
  begin
    raise EReadError.Create('Themis link page out of bounds');
  end;
  LSlot := ANumber mod Length(FPages);
  if FPages[LSlot].Number <> ANumber + 1 then
  begin
    FPages[LSlot].Number := 0;
    SetLength(FPages[LSlot].Data, CPageSize);
    FReader.Position := FOffset + Int64(ANumber) * CPageSize;
    FReader.ReadBuffer(FPages[LSlot].Data[1], CPageSize);
    if ThemisHash(FPages[LSlot].Data) <> Copy(FChecks, 1 + ANumber * 64, 64) then
    begin
      raise EReadError.Create('Damaged Themis link page ' + IntToStr(ANumber));
    end;
    Inc(FReads);
    FPages[LSlot].Number := ANumber + 1;
  end;
  Result := FPages[LSlot].Data;
end;

procedure TThemisLinks.Verify;
var
  LIndex: Integer;
begin
  for LIndex := 0 to Length(FChecks) div 64 - 1 do
  begin
    Page(LIndex);
  end;
end;

procedure TThemisLinks.ReadAt(const AOffset: Int64; var AData; const ACount: Integer);
var
  LPosition: Integer;
  LPage: RawByteString;
  LNext: Integer;
  LRead: Integer;
begin
  LRead := 0;
  while LRead < ACount do
  begin
    LPage := Page((AOffset + LRead) div CPageSize);
    LPosition := (AOffset + LRead) mod CPageSize;
    LNext := Min(ACount - LRead, CPageSize - LPosition);
    Move(LPage[1 + LPosition], PByte(@AData)[LRead], LNext);
    Inc(LRead, LNext);
  end;
end;

function TThemisLinks.ReadPosting(const AIndex: Cardinal): TPosting;
begin
  ReadAt(FSize + Int64(AIndex) * SizeOf(TPosting), Result, SizeOf(TPosting));
  if Result.Offset > Cardinal(FSize - 5) then
  begin
    raise EReadError.Create('Themis link witness offset out of range');
  end;
end;

procedure TThemisLinks.ClearRegions;
begin
  FActive := 0;
  FillChar(FHeads[0], Length(FHeads) * SizeOf(Integer), 0);
  FSpans := nil;
  FSpanStarts := nil;
end;

procedure TThemisLinks.EndReflection;
begin
  FReflectionSpans := nil;
  FReflectionStarts := nil;
end;

function TThemisLinks.BeginReflection(const APrompt: RawByteString;
  const AOutput: RawByteString): Integer;
const
  CReflectionKeys = 16;
  CReflectionPostings = 16;
  CReflectionRegions = 8;
var
  LAdded: Integer;
  LAt: Integer;
  LBucket: TBucket;
  LCues: array[0..CReflectionKeys - 1] of Cardinal;
  LCueCount: Integer;
  LData: RawByteString;
  LIndex: Integer;
  LKey: Cardinal;
  LPost: TPosting;
  LSlot: Integer;
  LStart: Integer;

  procedure AddCues(const AData: RawByteString; const AMaximum: Integer);
  var
    LAt: Integer;
    LDuplicate: Boolean;
    LKey: Cardinal;
    LOther: Integer;
    LPosition: Integer;
  begin
    if Length(AData) < 4 then
    begin
      Exit;
    end;
    for LAt := 0 to Min(AMaximum, Length(AData) - 3) - 1 do
    begin
      LPosition := 1 + Int64(LAt) * (Length(AData) - 4) div
        Max(1, Min(AMaximum, Length(AData) - 3) - 1);
      LKey := KeyAt(AData, LPosition);
      LDuplicate := False;
      for LOther := 0 to LCueCount - 1 do
      begin
        if LCues[LOther] = LKey then
        begin
          LDuplicate := True;
          Break;
        end;
      end;
      if not LDuplicate and (FDirectory[BucketOf(LKey)].Count <> 0) and
          (LCueCount < Length(LCues)) then
      begin
        LCues[LCueCount] := LKey;
        Inc(LCueCount);
      end;
    end;
  end;

  function OverlapsActive(const AStart: Integer): Boolean;
  var
    LRegion: Integer;
  begin
    for LRegion := 0 to High(FSpans) do
    begin
      if (AStart < FSpanStarts[LRegion] + Length(FSpans[LRegion])) and
          (FSpanStarts[LRegion] < AStart + CRegionSize) then
      begin
        Exit(True);
      end;
    end;
    for LRegion := 0 to High(FReflectionSpans) do
    begin
      if (AStart < FReflectionStarts[LRegion] +
          Length(FReflectionSpans[LRegion])) and
          (FReflectionStarts[LRegion] < AStart + CRegionSize) then
      begin
        Exit(True);
      end;
    end;
    Result := False;
  end;

begin
  EndReflection;
  Result := 0;
  if AOutput = '' then
  begin
    Exit;
  end;
  LCueCount := 0;
  FillChar(LCues, SizeOf(LCues), 0);
  { These three fourgrams cross the actual prompt/output seam. }
  LData := Copy(APrompt, Max(1, Length(APrompt) - 2), 3) +
    Copy(AOutput, 1, 3);
  AddCues(LData, 3);
  { Evenly sampled cues include both ends and the output interior. }
  AddCues(AOutput, 13);
  LAdded := 0;
  for LAt := 0 to LCueCount - 1 do
  begin
    LKey := LCues[LAt];
    LBucket := FDirectory[BucketOf(LKey)];
    for LSlot := 0 to Min(Integer(LBucket.Count), CReflectionPostings) - 1 do
    begin
      LPost := ReadPosting(LBucket.Start + Cardinal(LSlot));
      if LPost.Key <> LKey then
      begin
        Continue;
      end;
      LStart := Min(FSize - CRegionSize,
        Max(0, (Integer(LPost.Offset) div 128) * 128 - 48));
      if OverlapsActive(LStart) then
      begin
        Continue;
      end;
      LIndex := Length(FReflectionSpans);
      SetLength(FReflectionSpans, LIndex + 1);
      SetLength(FReflectionStarts, LIndex + 1);
      SetLength(FReflectionSpans[LIndex], CRegionSize);
      FReflectionStarts[LIndex] := LStart;
      ReadAt(LStart, FReflectionSpans[LIndex][1], CRegionSize);
      Inc(LAdded);
      { Give each independent cue one region before considering another. }
      Break;
    end;
    if LAdded = CReflectionRegions then
    begin
      Break;
    end;
  end;
  Result := LAdded;
end;

procedure TThemisLinks.Activate(const APrompt: RawByteString;
  const AHistory: TMuseSpans);
type
  TAnchor = record
    Key: Cardinal;
    Band: Integer;
    Strength: Double;
  end;
var
  LAnchors: array[0..CMaxKeys - 1] of TAnchor;
  LAnchorCount: Integer;
  LNear: array[1..CRegionSize] of Double;
  LOwners: array of Integer;
  LSource: array of Integer;
  LOrigin: Integer;
  LPrevious: Integer;
  LAnchorHead: array[0..1023] of Integer;
  LNext: array[0..CMaxKeys - 1] of Integer;
  LSeen: array[0..CMaxKeys - 1] of Integer;
  LKey: Cardinal;
  LAnchor: Integer;
  LScore: Double;
  LBands: array[0..8] of Double;
  LBand: Integer;
  LCarry: Double;
  LRegions: array of TRegion;
  LTable: array of Integer;
  LCount: Integer;
  LIndex: Integer;
  LSlot: Integer;
  LRegion: Integer;
  LBucket: TBucket;
  LPost: TPosting;
  LWeight: Double;
  LBest: Integer;
  LPosition: Integer;
  LArc: Integer;
  LHead: Word;
  LStart: Integer;
  LTotal: Integer;

  procedure Anchor(const AData: RawByteString; const AWeight: Double;
    const ASlots: Integer);
  var
    LKey: Cardinal;
    LAt: Integer;
    LOther: Integer;
    LPick: Integer;
    LStep: Integer;
    LFirst: Integer;
    LWidth: Integer;
    LRank: Double;
    LFound: Boolean;
  begin
    { Include the beginning, end and rare interior cues even when the
      prompt is much longer than a single scoring window. }
    LWidth := Min(4096, Length(AData) - 3);
    if LWidth <= 0 then
    begin
      Exit;
    end;
    LFirst := LAnchorCount;
    LStep := Length(AData) - 4;
    for LAt := 0 to LWidth - 1 do
    begin
      LKey := KeyAt(AData, 1 + Int64(LAt) * LStep div Max(1, LWidth - 1));
      if FDirectory[BucketOf(LKey)].Count = 0 then
      begin
        Continue;
      end;
      LRank := AWeight / Ln(2.0 + FDirectory[BucketOf(LKey)].Count);
      LFound := False;
      LPick := LFirst;
      for LOther := 0 to LAnchorCount - 1 do
      begin
        if LAnchors[LOther].Key = LKey then
        begin
          LFound := True;
          Break;
        end;
        if (LOther >= LFirst) and
          (LAnchors[LOther].Strength < LAnchors[LPick].Strength) then
        begin
          LPick := LOther;
        end;
      end;
      if LFound then
      begin
        Continue;
      end;
      if LAnchorCount - LFirst < ASlots then
      begin
        LPick := LAnchorCount;
        Inc(LAnchorCount);
      end
      else if LRank <= LAnchors[LPick].Strength then
      begin
        Continue;
      end;
      LAnchors[LPick].Key := LKey;
      if AWeight < 1 then
      begin
        LAnchors[LPick].Band := 8;
      end
      else
      begin
        LAnchors[LPick].Band := (LAt * 8) div Max(512, LWidth);
      end;
      LAnchors[LPick].Strength := LRank;
    end;
  end;

begin
  EndReflection;
  ClearRegions;
  FPromptLength := Length(APrompt);
  LAnchorCount := 0;
  Anchor(APrompt, 1, 96);
  for LIndex := High(AHistory) downto Max(0, Length(AHistory) - 4) do
  begin
    Anchor(AHistory[LIndex], 0.4 / (Length(AHistory) - LIndex), 8);
  end;
  if LAnchorCount = 0 then
  begin
    Exit;
  end;
  SetLength(LRegions, CMaxKeys * CReservoir);
  SetLength(LTable, CMaxKeys * CReservoir * 2);
  LCount := 0;
  for LIndex := 0 to LAnchorCount - 1 do
  begin
    LBucket := FDirectory[BucketOf(LAnchors[LIndex].Key)];
    LTotal := Min(Integer(LBucket.Count), CReservoir);
    for LSlot := 0 to LTotal - 1 do
    begin
      LPost := ReadPosting(LBucket.Start + Cardinal(LSlot));
      if LPost.Key <> LAnchors[LIndex].Key then
      begin
        Continue;
      end;
      { Overlapping 768-byte neighborhoods pool different cues even
        across a 128-byte boundary. Score repeated witnesses softly. }
      LStart := Min(FSize - CRegionSize, Max(0, (Integer(LPost.Offset) div 128) * 128 - 48));
      LPosition := (LStart div 128) and High(LTable);
      while (LTable[LPosition] <> 0) and
        (LRegions[LTable[LPosition] - 1].First <> LStart) do
      begin
        LPosition := (LPosition + 1) and High(LTable);
      end;
      if LTable[LPosition] = 0 then
      begin
        LRegions[LCount].First := LStart;
        Inc(LCount);
        LTable[LPosition] := LCount;
      end;
      LRegion := LTable[LPosition] - 1;
      LWeight := LAnchors[LIndex].Strength / Sqrt(LTotal);
      LRegions[LRegion].Strength := LRegions[LRegion].Strength + LWeight;
    end;
  end;
  FActive := Min(CRegions, LCount);
  SetLength(FSpans, FActive);
  SetLength(FSpanStarts, FActive);
  FillChar(LAnchorHead, SizeOf(LAnchorHead), 0);
  FillChar(LSeen, SizeOf(LSeen), 0);
  for LAnchor := 0 to LAnchorCount - 1 do
  begin
    LSlot := BucketOf(LAnchors[LAnchor].Key) and High(LAnchorHead);
    LNext[LAnchor] := LAnchorHead[LSlot];
    LAnchorHead[LSlot] := LAnchor + 1;
  end;
  SetLength(LOwners, 65536);
  SetLength(LSource, Length(LOwners));
  LArc := 0;
  for LIndex := 0 to FActive - 1 do
  begin
    LBest := 0;
    for LRegion := 1 to LCount - 1 do
    begin
      if LRegions[LRegion].Strength > LRegions[LBest].Strength then
      begin
        LBest := LRegion;
      end;
    end;
    SetLength(FSpans[LIndex], CRegionSize);
    FSpanStarts[LIndex] := LRegions[LBest].First;
    ReadAt(LRegions[LBest].First, FSpans[LIndex][1], CRegionSize);
    { Verify adjacent anchors against their original bytes. An occurrence
      near several distinct cues is more informative than an isolated
      common match. Distance is measured along the region in both directions. }
    FillChar(LBands, SizeOf(LBands), 0);
    LScore := 0;
    FillChar(LNear, SizeOf(LNear), 0);
    for LPosition := 1 to CRegionSize - 3 do
    begin
      LKey := KeyAt(FSpans[LIndex], LPosition);
      LAnchor := LAnchorHead[BucketOf(LKey) and High(LAnchorHead)] - 1;
      while LAnchor >= 0 do
      begin
        if LAnchors[LAnchor].Key = LKey then
        begin
          LNear[LPosition] := LAnchors[LAnchor].Strength;
          if LSeen[LAnchor] <> LIndex + 1 then
          begin
            LBand := LAnchors[LAnchor].Band;
            LBands[LBand] := LBands[LBand] + LNear[LPosition];
            LSeen[LAnchor] := LIndex + 1;
          end;
          Break;
        end;
        LAnchor := LNext[LAnchor] - 1;
      end;
    end;
    { Additional independent matches remain informative even after a
      large common suffix. Preserve their influence instead of clipping
      all well-attested neighborhoods to the same score. }
    for LBand := 0 to High(LBands) do
    begin
      LScore := LScore + Ln(1.0 + LBands[LBand]);
    end;
    { Nearby overlapping anchors share evidence. Matches in separated
      parts of the prompt can corroborate one another independently. }
    LWeight := Sqrt(LRegions[LBest].Strength) *
      (0.1 + Sqr(Exp(Min(12.0, LScore)) - 1));
    LCarry := 0;
    for LPosition := CRegionSize downto 1 do
    begin
      LNear[LPosition] := LNear[LPosition] + 0.982 * LCarry;
      LCarry := LNear[LPosition];
    end;
    LCarry := 0;
    for LPosition := 1 to CRegionSize do
    begin
      LCarry := 0.982 * LCarry + 0.018 * LNear[LPosition];
      LNear[LPosition] := LCarry;
    end;
    for LPosition := 3 to CRegionSize do
    begin
      Move(FSpans[LIndex][LPosition - 2], LHead, 2);
      { A source transition shared by overlapping active windows gets
        one vote using the strongest witness, including its left context. }
      LOrigin := LRegions[LBest].First + LPosition;
      LSlot := LOrigin and High(LOwners);
      while (LOwners[LSlot] <> 0) and (LSource[LSlot] <> LOrigin) do
      begin
        LSlot := (LSlot + 1) and High(LOwners);
      end;
      LPrevious := LOwners[LSlot] - 1;
      if LPrevious >= 0 then
      begin
        FArcs[LPrevious].Weight := Max(FArcs[LPrevious].Weight,
          LWeight * (0.05 + LNear[LPosition]));
        if LPosition > FArcs[LPrevious].Position then
        begin
          FArcs[LPrevious].Region := LIndex;
          FArcs[LPrevious].Position := LPosition;
        end;
        Continue;
      end;
      LOwners[LSlot] := LArc + 1;
      LSource[LSlot] := LOrigin;
      FArcs[LArc].Previous := FHeads[LHead];
      FArcs[LArc].Weight := LWeight * (0.05 + LNear[LPosition]);
      FArcs[LArc].Region := LIndex;
      FArcs[LArc].Position := LPosition;
      Inc(LArc);
      FHeads[LHead] := LArc;
    end;
    LRegions[LBest].Strength := -1;
  end;
end;

function TThemisLinks.Bridges(const ALeft, ARight: RawByteString;
  const AMaxBytes: Integer): TThemisBridges;
const
  CMaximumBoundary = 16;
  CMaximumResults = 4;
type
  TBridgeCandidate = record
    Bridge: TThemisBridge;
  end;
  TBridgeCandidates = array of TBridgeCandidate;
var
  LCandidates: TBridgeCandidates;
  LCandidateSlots: array of Integer;
  LBridge: RawByteString;
  LBridgeLength: Integer;
  LCandidate: Integer;
  LIndex: Integer;
  LLeft: Integer;
  LLeftRequired: Integer;
  LPosition: Integer;
  LPrevious: Integer;
  LRegion: Integer;
  LRight: Integer;
  LRightRequired: Integer;
  LSpan: RawByteString;
  LTop: array[0..CMaximumResults - 1] of Integer;
  LTopCount: Integer;

  function BinaryLess(const ALeftValue, ARightValue: RawByteString): Boolean;
  var
    LAt: Integer;
    LLimit: Integer;
  begin
    LLimit := Min(Length(ALeftValue), Length(ARightValue));
    for LAt := 1 to LLimit do
    begin
      if Byte(ALeftValue[LAt]) <> Byte(ARightValue[LAt]) then
      begin
        Exit(Byte(ALeftValue[LAt]) < Byte(ARightValue[LAt]));
      end;
    end;
    Result := Length(ALeftValue) < Length(ARightValue);
  end;

  function Better(const ALeftCandidate,
    ARightCandidate: TBridgeCandidate): Boolean;
  var
    LLeftBoundary: Integer;
    LRightBoundary: Integer;
  begin
    LLeftBoundary := ALeftCandidate.Bridge.LeftMatch +
      ALeftCandidate.Bridge.RightMatch;
    LRightBoundary := ARightCandidate.Bridge.LeftMatch +
      ARightCandidate.Bridge.RightMatch;
    if LLeftBoundary <> LRightBoundary then
    begin
      Exit(LLeftBoundary > LRightBoundary);
    end;
    LLeftBoundary := Min(ALeftCandidate.Bridge.LeftMatch,
      ALeftCandidate.Bridge.RightMatch);
    LRightBoundary := Min(ARightCandidate.Bridge.LeftMatch,
      ARightCandidate.Bridge.RightMatch);
    if LLeftBoundary <> LRightBoundary then
    begin
      Exit(LLeftBoundary > LRightBoundary);
    end;
    if ALeftCandidate.Bridge.Support <> ARightCandidate.Bridge.Support then
    begin
      Exit(ALeftCandidate.Bridge.Support > ARightCandidate.Bridge.Support);
    end;
    if Length(ALeftCandidate.Bridge.Value) <>
        Length(ARightCandidate.Bridge.Value) then
    begin
      Exit(Length(ALeftCandidate.Bridge.Value) >
        Length(ARightCandidate.Bridge.Value));
    end;
    Result := BinaryLess(ALeftCandidate.Bridge.Value,
      ARightCandidate.Bridge.Value);
  end;

  function HashBridge(const AValue: RawByteString): Cardinal;
  var
    LAt: Integer;
  begin
    Result := Cardinal(2166136261);
    for LAt := 1 to Length(AValue) do
    begin
      Result := Cardinal((QWord(Result xor Byte(AValue[LAt])) * 16777619)
        and $FFFFFFFF);
    end;
    Result := Result xor Cardinal((QWord(Length(AValue)) * 2246822519)
      and $FFFFFFFF);
  end;

  procedure Rehash(const ASize: Integer);
  var
    LAt: Integer;
    LSlot: Integer;
  begin
    SetLength(LCandidateSlots, ASize);
    FillChar(LCandidateSlots[0],
      Length(LCandidateSlots) * SizeOf(Integer), 0);
    for LAt := 0 to High(LCandidates) do
    begin
      LSlot := HashBridge(LCandidates[LAt].Bridge.Value) and
        High(LCandidateSlots);
      while LCandidateSlots[LSlot] <> 0 do
      begin
        LSlot := (LSlot + 1) and High(LCandidateSlots);
      end;
      LCandidateSlots[LSlot] := LAt + 1;
    end;
  end;

  function CandidateFor(const AValue: RawByteString): Integer;
  var
    LSlot: Integer;
  begin
    if Length(LCandidates) * 2 >= Length(LCandidateSlots) then
    begin
      Rehash(Length(LCandidateSlots) * 2);
    end;
    LSlot := HashBridge(AValue) and High(LCandidateSlots);
    while LCandidateSlots[LSlot] <> 0 do
    begin
      Result := LCandidateSlots[LSlot] - 1;
      if LCandidates[Result].Bridge.Value = AValue then
      begin
        Exit;
      end;
      LSlot := (LSlot + 1) and High(LCandidateSlots);
    end;
    Result := Length(LCandidates);
    SetLength(LCandidates, Result + 1);
    LCandidates[Result].Bridge.Value := AValue;
    LCandidateSlots[LSlot] := Result + 1;
  end;

  function RegionCount: Integer;
  begin
    Result := Length(FSpans) + Length(FReflectionSpans);
  end;

  function RegionSpan(const ARegion: Integer): RawByteString;
  begin
    if ARegion < Length(FSpans) then
    begin
      Exit(FSpans[ARegion]);
    end;
    Result := FReflectionSpans[ARegion - Length(FSpans)];
  end;

  function RegionStart(const ARegion: Integer): Integer;
  begin
    if ARegion < Length(FSpanStarts) then
    begin
      Exit(FSpanStarts[ARegion]);
    end;
    Result := FReflectionStarts[ARegion - Length(FSpanStarts)];
  end;

  function OverlapsEarlierRegion(const ARegion, APosition,
    ALength: Integer): Boolean;
  var
    LAbsolute: Integer;
    LAt: Integer;
  begin
    LAbsolute := RegionStart(ARegion) + APosition - 1;
    for LAt := 0 to ARegion - 1 do
    begin
      if (LAbsolute - LLeftRequired >= RegionStart(LAt)) and
          (LAbsolute + ALength + LRightRequired <=
          RegionStart(LAt) + Length(RegionSpan(LAt))) then
      begin
        Exit(True);
      end;
    end;
    Result := False;
  end;

begin
  Result := nil;
  if (ALeft = '') or (ARight = '') or
      (AMaxBytes < 1) or (AMaxBytes > 16) then
  begin
    raise EArgumentException.Create(
      'Two-sided bridges require boundaries and a span of 1..16 bytes');
  end;
  LLeftRequired := Min(2, Length(ALeft));
  LRightRequired := Min(2, Length(ARight));
  LCandidates := nil;
  SetLength(LCandidateSlots, 256);
  FillChar(LCandidateSlots[0],
    Length(LCandidateSlots) * SizeOf(Integer), 0);
  for LRegion := 0 to RegionCount - 1 do
  begin
    LSpan := RegionSpan(LRegion);
    for LPosition := 1 to Length(LSpan) - 1 do
    begin
      LLeft := 0;
      while (LLeft < CMaximumBoundary) and
          (LLeft < Length(ALeft)) and (LPosition - LLeft - 1 >= 1) and
          (LSpan[LPosition - LLeft - 1] =
          ALeft[Length(ALeft) - LLeft]) do
      begin
        Inc(LLeft);
      end;
      if LLeft < LLeftRequired then
      begin
        Continue;
      end;
      for LBridgeLength := 1 to Min(AMaxBytes,
          Length(LSpan) - LPosition) do
      begin
        LRight := 0;
        while (LRight < CMaximumBoundary) and
            (LRight < Length(ARight)) and
            (LPosition + LBridgeLength + LRight <= Length(LSpan)) and
            (LSpan[LPosition + LBridgeLength + LRight] =
            ARight[LRight + 1]) do
        begin
          Inc(LRight);
        end;
        if LRight < LRightRequired then
        begin
          Continue;
        end;
        if OverlapsEarlierRegion(LRegion, LPosition, LBridgeLength) then
        begin
          Continue;
        end;
        LBridge := Copy(LSpan, LPosition, LBridgeLength);
        LCandidate := CandidateFor(LBridge);
        Inc(LCandidates[LCandidate].Bridge.Support);
        LCandidates[LCandidate].Bridge.LeftMatch :=
          Max(LCandidates[LCandidate].Bridge.LeftMatch, LLeft);
        LCandidates[LCandidate].Bridge.RightMatch :=
          Max(LCandidates[LCandidate].Bridge.RightMatch, LRight);
      end;
    end;
  end;
  FillChar(LTop, SizeOf(LTop), 0);
  LTopCount := 0;
  for LIndex := 0 to High(LCandidates) do
  begin
    LPrevious := LTopCount;
    while (LPrevious > 0) and
        Better(LCandidates[LIndex], LCandidates[LTop[LPrevious - 1]]) do
    begin
      Dec(LPrevious);
    end;
    if LPrevious < CMaximumResults then
    begin
      if LTopCount < CMaximumResults then
      begin
        Inc(LTopCount);
      end;
      for LCandidate := LTopCount - 1 downto LPrevious + 1 do
      begin
        LTop[LCandidate] := LTop[LCandidate - 1];
      end;
      LTop[LPrevious] := LIndex;
    end;
  end;
  SetLength(Result, LTopCount);
  for LIndex := 0 to High(Result) do
  begin
    Result[LIndex] := LCandidates[LTop[LIndex]].Bridge;
  end;
end;

function TThemisLinks.Choices(const AContext: RawByteString;
  const ABase: TThemisChoices; const AUseCues: Boolean): TThemisChoices;
type
  TMass = array[Byte] of Double;
var
  LMass: TMass;
  LLocal: TMass;
  LHits: TMass;
  LReuse: array[Byte] of Integer;
  LDepth: array[Byte] of Integer;
  LExposure: TMass;
  LBase: TThemisChoice;
  LShort: TThemisChoices;
  LKey: Cardinal;
  LBucket: TBucket;
  LPost: TPosting;
  LIndex: Integer;
  LByte: Integer;
  LValue: Byte;
  LLength: Integer;
  LHead: Word;
  LArc: Integer;
  LItem: TArc;
  LSize: Integer;
  LTotal: Double;
  LScale: Double;
  LFactor: Double;
  LBest: Integer;
  LBestDepth: Integer;
  LCount: Integer;
  LDepthWeight: Double;
begin
  LLength := Length(AContext);
  if LLength = 0 then
  begin
    Exit(ABase);
  end;
  FillChar(LMass, SizeOf(LMass), 0);
  FillChar(LDepth, SizeOf(LDepth), 0);
  FillChar(LExposure, SizeOf(LExposure), 0);
  LShort := FBackoff.Choices(AContext, ThemisShortlist);
  for LBase in LShort do
  begin
    LValue := LBase.Value;
    LMass[LValue] := LBase.Probability;
    LDepth[LValue] := LBase.Depth;
    LExposure[LValue] := LBase.Exposure;
  end;
  if LLength >= 4 then
  begin
    LKey := KeyAt(AContext, LLength - 3);
    LBucket := FDirectory[BucketOf(LKey)];
    FillChar(LHits, SizeOf(LHits), 0);
    LCount := 0;
    for LIndex := 0 to Min(Integer(LBucket.Count), CReservoir) - 1 do
    begin
      LPost := ReadPosting(LBucket.Start + Cardinal(LIndex));
      if LPost.Key = LKey then
      begin
        Inc(LCount);
        LHits[LPost.Next] := LHits[LPost.Next] + 1;
        LDepth[LPost.Next] := 4;
      end;
    end;
    if LCount > 0 then
    begin
      LScale := 4 / (LCount + 3);
      for LByte := 0 to 255 do
      begin
        LMass[LByte] := LMass[LByte] + LHits[LByte] * LScale;
      end;
    end;
  end;
  for LBase in ABase do
  begin
    LValue := LBase.Value;
    LScale := 0.25;
    if LBase.Depth >= 4 then
    begin
      LScale := 2.0 * (LBase.Depth - 3);
    end;
    LMass[LValue] := LMass[LValue] + LScale * LBase.Probability;
    LDepth[LValue] := Max(LDepth[LValue], LBase.Depth);
    LExposure[LValue] := LBase.Exposure;
  end;
  if AUseCues and (FActive > 0) and (LLength >= 2) then
  begin
    { Vote from the active regions on every step. Local continuation
      evidence saturates at eight matching bytes. The distant cues that
      selected these regions remain fixed as the generated prefix grows. }
    FillChar(LLocal, SizeOf(LLocal), 0);
    FillChar(LReuse, SizeOf(LReuse), 0);
    Move(AContext[LLength - 1], LHead, 2);
    LArc := FHeads[LHead];
    LBestDepth := 0;
    LTotal := 0;
    while LArc > 0 do
    begin
      LItem := FArcs[LArc - 1];
      LArc := LItem.Previous;
      LValue := Byte(FSpans[LItem.Region][LItem.Position]);
      LSize := 2;
      LDepthWeight := LItem.Weight;
      while (LSize < 8) and (LSize < LLength) and (LSize < LItem.Position - 1)
        and (AContext[LLength - LSize] =
          FSpans[LItem.Region][LItem.Position - LSize - 1]) do
      begin
        Inc(LSize);
        LDepthWeight := LDepthWeight * 3.5;
      end;
      LLocal[LValue] := LLocal[LValue] + LDepthWeight;
      LTotal := LTotal + LDepthWeight;
      LDepth[LValue] := Max(LSize, LDepth[LValue]);
      LBestDepth := Max(LSize, LBestDepth);
      if (LSize = 8) and (LLength - FPromptLength >= 12) then
      begin
        while (LSize < 24) and (LSize < LLength - FPromptLength) and
          (LSize < LItem.Position - 1) and (AContext[LLength - LSize] =
          FSpans[LItem.Region][LItem.Position - LSize - 1]) do
        begin
          Inc(LSize);
        end;
        LReuse[LValue] := Max(LReuse[LValue], LSize);
      end;
    end;
    if LTotal > 0 then
    begin
      LFactor := 0.45 * Sqr(LBestDepth - 1);
      LScale := LFactor / (LTotal + 1);
      for LByte := 0 to 255 do
      begin
        { A long verbatim continuation remains eligible. Release some
          of its local boost as other plausible paths become available. }
        LMass[LByte] := LMass[LByte] + LLocal[LByte] * LScale /
          (1 + 0.18 * Sqr(Max(0, LReuse[LByte] - 12)));
      end;
    end;
  end;
  LTotal := 0;
  for LByte := 0 to 255 do
  begin
    LTotal := LTotal + LMass[LByte];
  end;
  SetLength(Result, ThemisShortlist);
  LCount := 0;
  while LCount < ThemisShortlist do
  begin
    LBest := -1;
    for LByte := 0 to 255 do
    begin
      if (LMass[LByte] > 0) and ((LBest < 0) or (LMass[LByte] > LMass[LBest])) then
      begin
        LBest := LByte;
      end;
    end;
    if LBest < 0 then
    begin
      Break;
    end;
    Result[LCount].Value := LBest;
    Result[LCount].Depth := LDepth[LBest];
    Result[LCount].Exposure := LExposure[LBest];
    Result[LCount].Probability := LMass[LBest] / LTotal;
    LMass[LBest] := 0;
    Inc(LCount);
  end;
  SetLength(Result, LCount);
end;

end.
