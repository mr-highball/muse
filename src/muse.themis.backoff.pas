(*
Copyright (c) 2026 mr-highball
SPDX-License-Identifier: LicenseRef-Muse-NC-1.0
Muse - noncommercial research and use with attribution.
Commercial use requires written permission. See LICENSE and NOTICE.md.
*)
unit muse.themis.backoff;

{$mode delphi}
{$H+}

interface

uses
  Classes,
  muse.themis.graph;

type
  { Exact short-context counts complement the bounded longer-context graph.
    Choices retain their probability in the complete learned distribution,
    even when the caller requests only its highest-ranked members. }
  TThemisBackoff = class
  private type
    TCompactEdge = packed record
      Value: Byte;
      Hits: Cardinal;
    end;
  private
    FOne: array of Cardinal;
    FTwo: array of Cardinal;
    FTwoRows: array of Cardinal;
    FTwoEdges: array of TCompactEdge;
    FGlobal: array[Byte] of Cardinal;
    FHistory: array[0..1] of Byte;
    FHistoryCount: Integer;
    FTotal: Int64;
    function OneIndex(const AContext, AValue: Byte): Cardinal; inline;
    function TwoIndex(const AContext: Word; const AValue: Byte): Cardinal; inline;
    procedure EnsureDense;
  public
    constructor Create;
    procedure Feed(const ABytes: RawByteString);
    procedure SaveToStream(const AStream: TStream);
    procedure LoadFromStream(const AStream: TStream);
    function Choices(const AContext: RawByteString;
      const ALimit: Integer): TThemisChoices;
    property Total: Int64 read FTotal;
  end;

implementation

uses
  Math,
  SysUtils;

const
  CMagic: RawByteString = 'MUSTBK01';
  COneCells = 256 * 256;
  CTwoCells = 65536 * 256;
  CSmoothing = 2.0;

type
  TStoredEdge = TThemisBackoff.TCompactEdge;
  TStoredEdges = array of TStoredEdge;
  TChoiceWork = record
    Value: Byte;
    Hits: Cardinal;
    Probability: Double;
  end;

function TThemisBackoff.OneIndex(const AContext, AValue: Byte): Cardinal;
begin
  Result := Cardinal(AContext) * 256 + AValue;
end;

function TThemisBackoff.TwoIndex(const AContext: Word;
  const AValue: Byte): Cardinal;
begin
  Result := Cardinal(AContext) * 256 + AValue;
end;

constructor TThemisBackoff.Create;
begin
  inherited Create;
  SetLength(FOne, COneCells);
  SetLength(FTwo, CTwoCells);
end;

procedure TThemisBackoff.EnsureDense;
var
  LContext: Integer;
  LEdge: Cardinal;
begin
  if Length(FTwo) > 0 then
  begin
    Exit;
  end;
  SetLength(FTwo, CTwoCells);
  if Length(FTwoRows) = 65537 then
  begin
    for LContext := 0 to 65535 do
    begin
      if FTwoRows[LContext] = FTwoRows[LContext + 1] then
      begin
        Continue;
      end;
      for LEdge := FTwoRows[LContext] to FTwoRows[LContext + 1] - 1 do
      begin
        FTwo[TwoIndex(LContext, FTwoEdges[LEdge].Value)] :=
          FTwoEdges[LEdge].Hits;
      end;
    end;
  end;
  FTwoRows := nil;
  FTwoEdges := nil;
end;

procedure TThemisBackoff.Feed(const ABytes: RawByteString);
var
  LByte: Byte;
  LIndex: Integer;
  LOffset: Cardinal;
  LPair: Word;
begin
  EnsureDense;
  if Length(ABytes) > High(Int64) - FTotal then
  begin
    raise EIntOverflow.Create('Themis backoff byte count overflow');
  end;
  for LIndex := 1 to Length(ABytes) do
  begin
    LByte := Byte(ABytes[LIndex]);
    if FHistoryCount > 0 then
    begin
      LOffset := OneIndex(FHistory[FHistoryCount - 1], LByte);
      if (FOne[LOffset] = High(Cardinal)) or
          (FGlobal[LByte] = High(Cardinal)) then
      begin
        raise EIntOverflow.Create('Themis one-byte count overflow');
      end;
      Inc(FOne[LOffset]);
      Inc(FGlobal[LByte]);
    end;
    if FHistoryCount > 1 then
    begin
      LPair := Word(FHistory[0]) shl 8 or FHistory[1];
      LOffset := TwoIndex(LPair, LByte);
      if FTwo[LOffset] = High(Cardinal) then
      begin
        raise EIntOverflow.Create('Themis two-byte count overflow');
      end;
      Inc(FTwo[LOffset]);
    end;
    if FHistoryCount = 0 then
    begin
      FHistory[0] := LByte;
      FHistoryCount := 1;
    end
    else if FHistoryCount = 1 then
    begin
      FHistory[1] := LByte;
      FHistoryCount := 2;
    end
    else
    begin
      FHistory[0] := FHistory[1];
      FHistory[1] := LByte;
    end;
    Inc(FTotal);
  end;
end;

procedure SortEdges(var AEdges: TStoredEdges);
var
  LEdge: TStoredEdge;
  LIndex: Integer;
  LPosition: Integer;
begin
  for LIndex := 1 to High(AEdges) do
  begin
    LEdge := AEdges[LIndex];
    LPosition := LIndex;
    while (LPosition > 0) and
        ((AEdges[LPosition - 1].Hits < LEdge.Hits) or
        ((AEdges[LPosition - 1].Hits = LEdge.Hits) and
        (AEdges[LPosition - 1].Value > LEdge.Value))) do
    begin
      AEdges[LPosition] := AEdges[LPosition - 1];
      Dec(LPosition);
    end;
    AEdges[LPosition] := LEdge;
  end;
end;

procedure WriteCardinal(const AStream: TStream; const AValue: Cardinal);
begin
  AStream.WriteBuffer(AValue, SizeOf(AValue));
end;

procedure WriteWord(const AStream: TStream; const AValue: Word);
begin
  AStream.WriteBuffer(AValue, SizeOf(AValue));
end;

procedure WriteByte(const AStream: TStream; const AValue: Byte);
begin
  AStream.WriteBuffer(AValue, SizeOf(AValue));
end;

procedure TThemisBackoff.SaveToStream(const AStream: TStream);
var
  LByteContext: Byte;
  LContext: Integer;
  LCount: Word;
  LEdges: TStoredEdges;
  LIndex: Integer;
  LRows: Cardinal;
  LStart: Cardinal;
  LWordContext: Word;

  function RowEdges(const AStart: Cardinal; const ATable: array of Cardinal):
    TStoredEdges;
  var
    LByte: Integer;
  begin
    Result := nil;
    for LByte := 0 to 255 do
    begin
      if ATable[AStart + Cardinal(LByte)] > 0 then
      begin
        SetLength(Result, Length(Result) + 1);
        Result[High(Result)].Value := LByte;
        Result[High(Result)].Hits := ATable[AStart + Cardinal(LByte)];
      end;
    end;
    SortEdges(Result);
  end;

  function TwoRowEdges(const AContext: Integer): TStoredEdges;
  var
    LEdge: Cardinal;
  begin
    if Length(FTwo) > 0 then
    begin
      Exit(RowEdges(Cardinal(AContext) * 256, FTwo));
    end;
    Result := nil;
    if FTwoRows[AContext] = FTwoRows[AContext + 1] then
    begin
      Exit;
    end;
    for LEdge := FTwoRows[AContext] to FTwoRows[AContext + 1] - 1 do
    begin
      SetLength(Result, Length(Result) + 1);
      Result[High(Result)] := FTwoEdges[LEdge];
    end;
    SortEdges(Result);
  end;

begin
  if AStream = nil then
  begin
    raise EArgumentNilException.Create('Themis backoff stream is required');
  end;
  AStream.WriteBuffer(CMagic[1], Length(CMagic));
  AStream.WriteBuffer(FTotal, SizeOf(FTotal));
  AStream.WriteBuffer(FHistoryCount, SizeOf(FHistoryCount));
  AStream.WriteBuffer(FHistory, SizeOf(FHistory));
  AStream.WriteBuffer(FGlobal, SizeOf(FGlobal));

  LRows := 0;
  for LContext := 0 to 255 do
  begin
    LStart := Cardinal(LContext) * 256;
    for LIndex := 0 to 255 do
    begin
      if FOne[LStart + Cardinal(LIndex)] > 0 then
      begin
        Inc(LRows);
        Break;
      end;
    end;
  end;
  WriteCardinal(AStream, LRows);
  for LContext := 0 to 255 do
  begin
    LEdges := RowEdges(Cardinal(LContext) * 256, FOne);
    if Length(LEdges) = 0 then
    begin
      Continue;
    end;
    LByteContext := LContext;
    WriteByte(AStream, LByteContext);
    LCount := Length(LEdges);
    WriteWord(AStream, LCount);
    for LIndex := 0 to High(LEdges) do
    begin
      AStream.WriteBuffer(LEdges[LIndex], SizeOf(TStoredEdge));
    end;
  end;

  LRows := 0;
  for LContext := 0 to 65535 do
  begin
    if Length(FTwo) = 0 then
    begin
      if FTwoRows[LContext] <> FTwoRows[LContext + 1] then
      begin
        Inc(LRows);
      end;
    end;
    if Length(FTwo) > 0 then
    begin
      LStart := Cardinal(LContext) * 256;
      for LIndex := 0 to 255 do
      begin
        if FTwo[LStart + Cardinal(LIndex)] > 0 then
        begin
          Inc(LRows);
          Break;
        end;
      end;
    end;
  end;
  WriteCardinal(AStream, LRows);
  for LContext := 0 to 65535 do
  begin
    LEdges := TwoRowEdges(LContext);
    if Length(LEdges) = 0 then
    begin
      Continue;
    end;
    LCount := Length(LEdges);
    LWordContext := LContext;
    WriteWord(AStream, LWordContext);
    WriteWord(AStream, LCount);
    for LIndex := 0 to High(LEdges) do
    begin
      AStream.WriteBuffer(LEdges[LIndex], SizeOf(TStoredEdge));
    end;
  end;
end;

procedure TThemisBackoff.LoadFromStream(const AStream: TStream);
var
  LContext: Cardinal;
  LCount: Word;
  LEdge: TStoredEdge;
  LExpected: Int64;
  LHistoryCount: Integer;
  LIndex: Cardinal;
  LLastContext: Cardinal;
  LMagic: RawByteString;
  LRows: Cardinal;
  LSum: Int64;
  LTotal: Int64;
  LTwoDistinct: Cardinal;
  LValue: Integer;

  procedure Need(const ABytes: Int64);
  begin
    if (ABytes < 0) or (AStream.Position > AStream.Size - ABytes) then
    begin
      raise EReadError.Create('Truncated Themis backoff');
    end;
  end;

  procedure ReadRows(const ATwoByte: Boolean);
  var
    LByteContext: Byte;
    LEdgeIndex: Integer;
    LOffset: Cardinal;
    LPreviousHits: Cardinal;
    LPreviousValue: Integer;
    LRowIndex: Cardinal;
    LRowSum: Int64;
    LSeen: array[Byte] of Boolean;
    LTableLimit: Cardinal;
    LWordContext: Word;
  begin
    Need(SizeOf(LRows));
    AStream.ReadBuffer(LRows, SizeOf(LRows));
    if (not ATwoByte and (LRows > 256)) or
        (ATwoByte and (LRows > 65536)) then
    begin
      raise EReadError.Create('Invalid Themis backoff row count');
    end;
    LLastContext := 0;
    if LRows = 0 then
    begin
      Exit;
    end;
    for LRowIndex := 0 to LRows - 1 do
    begin
      if ATwoByte then
      begin
        Need(SizeOf(LWordContext) + SizeOf(LCount));
        AStream.ReadBuffer(LWordContext, SizeOf(LWordContext));
        LContext := LWordContext;
        LTableLimit := CTwoCells;
      end
      else
      begin
        Need(SizeOf(LByteContext) + SizeOf(LCount));
        AStream.ReadBuffer(LByteContext, SizeOf(LByteContext));
        LContext := LByteContext;
        LTableLimit := COneCells;
      end;
      AStream.ReadBuffer(LCount, SizeOf(LCount));
      if (LCount = 0) or (LCount > 256) or
          ((LRowIndex > 0) and (LContext <= LLastContext)) then
      begin
        raise EReadError.Create('Invalid Themis backoff row');
      end;
      LLastContext := LContext;
      LOffset := LContext * 256;
      if (LOffset > LTableLimit - 256) then
      begin
        raise EReadError.Create('Invalid Themis backoff context');
      end;
      LPreviousValue := -1;
      LPreviousHits := High(Cardinal);
      LRowSum := 0;
      FillChar(LSeen, SizeOf(LSeen), 0);
      Need(Int64(LCount) * SizeOf(TStoredEdge));
      if ATwoByte then
      begin
        if LTwoDistinct > CTwoCells - LCount then
        begin
          raise EReadError.Create('Too many Themis backoff edges');
        end;
        Inc(LTwoDistinct, LCount);
      end;
      for LEdgeIndex := 0 to LCount - 1 do
      begin
        AStream.ReadBuffer(LEdge, SizeOf(LEdge));
        if (LEdge.Hits = 0) or LSeen[LEdge.Value] or
            (LEdge.Hits > LPreviousHits) or
            ((LEdge.Hits = LPreviousHits) and
            (LPreviousValue >= 0) and (LEdge.Value < LPreviousValue)) then
        begin
          raise EReadError.Create('Invalid Themis backoff edge');
        end;
        LSeen[LEdge.Value] := True;
        LPreviousValue := LEdge.Value;
        LPreviousHits := LEdge.Hits;
        Inc(LRowSum, LEdge.Hits);
        if ATwoByte then
        begin
          FTwo[LOffset + LEdge.Value] := LEdge.Hits;
        end
        else
        begin
          FOne[LOffset + LEdge.Value] := LEdge.Hits;
        end;
      end;
      Inc(LSum, LRowSum);
    end;
  end;

begin
  if AStream = nil then
  begin
    raise EArgumentNilException.Create('Themis backoff stream is required');
  end;
  EnsureDense;
  Need(Length(CMagic) + SizeOf(LTotal) + SizeOf(LHistoryCount) +
    SizeOf(FHistory) + SizeOf(FGlobal) + 2 * SizeOf(Cardinal));
  SetLength(LMagic, Length(CMagic));
  AStream.ReadBuffer(LMagic[1], Length(LMagic));
  if LMagic <> CMagic then
  begin
    raise EReadError.Create('Invalid Themis backoff magic');
  end;
  AStream.ReadBuffer(LTotal, SizeOf(LTotal));
  AStream.ReadBuffer(LHistoryCount, SizeOf(LHistoryCount));
  if (LTotal < 0) or (LHistoryCount < 0) or (LHistoryCount > 2) or
      (LHistoryCount <> Min(Int64(2), LTotal)) then
  begin
    raise EReadError.Create('Invalid Themis backoff totals');
  end;
  FillChar(FOne[0], Length(FOne) * SizeOf(Cardinal), 0);
  FillChar(FTwo[0], Length(FTwo) * SizeOf(Cardinal), 0);
  FillChar(FGlobal, SizeOf(FGlobal), 0);
  AStream.ReadBuffer(FHistory, SizeOf(FHistory));
  AStream.ReadBuffer(FGlobal, SizeOf(FGlobal));
  LSum := 0;
  for LIndex := 0 to 255 do
  begin
    Inc(LSum, FGlobal[LIndex]);
  end;
  LExpected := Max(Int64(0), LTotal - 1);
  if LSum <> LExpected then
  begin
    raise EReadError.Create('Invalid Themis backoff global counts');
  end;
  LSum := 0;
  ReadRows(False);
  if LSum <> LExpected then
  begin
    raise EReadError.Create('Invalid Themis one-byte counts');
  end;
  LSum := 0;
  LTwoDistinct := 0;
  ReadRows(True);
  if LSum <> Max(Int64(0), LTotal - 2) then
  begin
    raise EReadError.Create('Invalid Themis two-byte counts');
  end;
  FTotal := LTotal;
  FHistoryCount := LHistoryCount;
  SetLength(FTwoRows, 65537);
  SetLength(FTwoEdges, LTwoDistinct);
  LIndex := 0;
  for LContext := 0 to 65535 do
  begin
    FTwoRows[LContext] := LIndex;
    for LValue := 0 to 255 do
    begin
      if FTwo[TwoIndex(LContext, LValue)] > 0 then
      begin
        FTwoEdges[LIndex].Value := LValue;
        FTwoEdges[LIndex].Hits := FTwo[TwoIndex(LContext, LValue)];
        Inc(LIndex);
      end;
    end;
  end;
  FTwoRows[65536] := LIndex;
  SetLength(FTwoEdges, LIndex);
  FTwo := nil;
end;

function TThemisBackoff.Choices(const AContext: RawByteString;
  const ALimit: Integer): TThemisChoices;
var
  LBackingSum: Double;
  LByte: Integer;
  LCandidate: TChoiceWork;
  LCount: Integer;
  LDepth: Integer;
  LDirectSum: Double;
  LIndex: Integer;
  LOneStart: Cardinal;
  LPair: Word;
  LPosition: Integer;
  LProbability: Double;
  LWork: array[Byte] of TChoiceWork;
  LRow: array[Byte] of Cardinal;
  LEdge: Cardinal;
  LGlobal: Boolean;
begin
  Result := nil;
  if (ALimit < 1) or (ALimit > 256) then
  begin
    raise EArgumentOutOfRangeException.Create('Themis choice limit must be 1..256');
  end;
  if (Length(AContext) = 0) or (FTotal < 2) then
  begin
    Exit;
  end;
  LOneStart := Cardinal(Byte(AContext[Length(AContext)])) * 256;
  LBackingSum := 0;
  for LByte := 0 to 255 do
  begin
    LBackingSum := LBackingSum + FOne[LOneStart + Cardinal(LByte)];
  end;
  LGlobal := LBackingSum = 0;
  if LGlobal then
  begin
    for LByte := 0 to 255 do
    begin
      LBackingSum := LBackingSum + FGlobal[LByte];
    end;
  end;
  LDepth := 1;
  LDirectSum := 0;
  if Length(AContext) >= 2 then
  begin
    LPair := Word(Byte(AContext[Length(AContext) - 1])) shl 8 or
      Byte(AContext[Length(AContext)]);
    if Length(FTwo) > 0 then
    begin
      Move(FTwo[TwoIndex(LPair, 0)], LRow[0], SizeOf(LRow));
    end
    else
    begin
      FillChar(LRow, SizeOf(LRow), 0);
      if (Length(FTwoRows) = 65537) and
        (FTwoRows[LPair] <> FTwoRows[Cardinal(LPair) + 1]) then
      begin
        for LEdge := FTwoRows[LPair] to FTwoRows[Cardinal(LPair) + 1] - 1 do
        begin
          LRow[FTwoEdges[LEdge].Value] := FTwoEdges[LEdge].Hits;
        end;
      end;
    end;
    for LByte := 0 to 255 do
    begin
      LDirectSum := LDirectSum + LRow[LByte];
    end;
    if LDirectSum > 0 then
    begin
      LDepth := 2;
    end;
  end;
  if (LDepth = 1) and (LBackingSum = 0) then
  begin
    Exit;
  end;

  LCount := 0;
  for LByte := 0 to 255 do
  begin
    if LBackingSum > 0 then
    begin
      if FOne[LOneStart + Cardinal(LByte)] > 0 then
      begin
        LProbability := FOne[LOneStart + Cardinal(LByte)] / LBackingSum;
      end
      else if LGlobal then
      begin
        LProbability := FGlobal[LByte] / LBackingSum;
      end
      else
      begin
        LProbability := 0;
      end;
    end
    else
    begin
      LProbability := 0;
    end;
    if LDepth = 2 then
    begin
      LWork[LCount].Hits := LRow[LByte];
      LProbability := (LWork[LCount].Hits + CSmoothing * LProbability) /
        (LDirectSum + CSmoothing);
    end
    else
    begin
      LWork[LCount].Hits := FOne[LOneStart + Cardinal(LByte)];
      if (LWork[LCount].Hits = 0) and
          LGlobal then
      begin
        LWork[LCount].Hits := FGlobal[LByte];
      end;
    end;
    if LProbability <= 0 then
    begin
      Continue;
    end;
    LWork[LCount].Value := LByte;
    LWork[LCount].Probability := LProbability;
    LCandidate := LWork[LCount];
    LPosition := LCount;
    while (LPosition > 0) and
        ((LWork[LPosition - 1].Probability < LCandidate.Probability) or
        ((LWork[LPosition - 1].Probability = LCandidate.Probability) and
        (LWork[LPosition - 1].Value > LCandidate.Value))) do
    begin
      LWork[LPosition] := LWork[LPosition - 1];
      Dec(LPosition);
    end;
    LWork[LPosition] := LCandidate;
    Inc(LCount);
  end;
  SetLength(Result, Min(ALimit, LCount));
  for LIndex := 0 to High(Result) do
  begin
    Result[LIndex].Value := LWork[LIndex].Value;
    Result[LIndex].Probability := LWork[LIndex].Probability;
    Result[LIndex].Depth := LDepth;
    Result[LIndex].Exposure := Ln(1.0 + LWork[LIndex].Hits) /
      Ln(1.0 + FTotal);
  end;
end;

end.
