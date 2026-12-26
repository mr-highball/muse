(*
Copyright (c) 2026 mr-highball
SPDX-License-Identifier: LicenseRef-Muse-NC-1.0
Muse - noncommercial research and use with attribution.
Commercial use requires written permission. See LICENSE and NOTICE.md.
*)
unit muse.themis.graph;

{$mode delphi}
{$H+}

interface

uses
  Classes,
  muse.model,
  muse.rank,
  muse.rank.relations,
  muse.themis,
  muse.themis.types;

type
  TThemisChoice = record
    Value: Byte;
    Probability: Double; { Relative to retained choices only, up to four followers. }
    Depth: Integer;
    Exposure: Double;
  end;
  TThemisChoices = array of TThemisChoice;

  { A bounded companion to an atlas. Exact context keys protect against
    accidental links when two spans occupy the same bucket. Each node
    carries raw counts for ablation and an independent reinforced mass. }
  TThemisGraph = class
  private type
    TEdge = packed record
      Hits: Cardinal;
      Mass: Cardinal;
      Value: Byte;
    end;
    TNode = packed record
      Key: QWord;
      Edges: array[0..3] of TEdge;
    end;
    PNode = ^TNode;
    TNodePage = array[0..127] of TNode;
    TCachePage = record
      Index: Integer;
      Nodes: TNodePage;
    end;
    TPointEntry = record
      Key: QWord;
      Width: Integer;
      Value: Byte;
      Point: TThemisPoint;
    end;
    THeader = packed record
      Bits: Cardinal;
      Total: Int64;
      Marginals: array[Byte] of Int64;
      Scored: Int64;
      Replaced: Int64;
      Dropped: Int64;
    end;
  private
    FHeader: THeader;
    FBase: array[1..4] of Cardinal;
    FMasks: array[1..4] of Cardinal;
    FSize: Cardinal;
    FNodes: array of TNode;
    FFile: TFileStream;
    FOffset: Int64;
    FPages: array of TCachePage;
    FPoints: array of TPointEntry;
    FKey: QWord;
    FProfile: String;
    FSourceHash: String;
    FRelations: TRankRelations;
    FPageHashes: RawByteString;
    FPageReads: Int64;
    FOverflowHits: Int64;
    FVerifiedHits: Int64;
    procedure Layout(const ABits: Integer);
    function AtIndex(const AIndex: Cardinal): PNode;
    function Bucket(const AKey: QWord; const ALevel: Integer): Cardinal; inline;
    function Find(const AKey: QWord; const ALevel: Integer): PNode;
    procedure Add(const AKey: QWord; const ALevel: Integer; const AByte: Byte;
      const AMass: Cardinal);
    function PointFor(const AKey: QWord; const ADepth: Integer;
      const AByte: Byte): TThemisPoint;
    function GetTotal: Int64;
    function GetDropped: Int64;
    function GetReplaced: Int64;
    function GetScored: Int64;
  public
    constructor Create(const ABits: Integer);
    constructor Open(const AFile, AProfile: String);
    destructor Destroy; override;
    procedure Feed(const AData: RawByteString; const AMass: Cardinal);
    procedure Save(const AFile, AProfile, ASourceHash: String);
    procedure Verify;
    function Choices(const AContext: RawByteString;
      const AReinforced: Boolean): TThemisChoices;
    function Frame(const APrompt: RawByteString; const AHistory: TMuseSpans;
      const APath: TRankPath; const ATerminal: Boolean): TThemisFrame;
    property Relations: TRankRelations read FRelations;
    property Profile: String read FProfile;
    property SourceHash: String read FSourceHash;
    property Total: Int64 read GetTotal;
    property Scored: Int64 read GetScored;
    property Dropped: Int64 read GetDropped;
    property Replaced: Int64 read GetReplaced;
    property PageReads: Int64 read FPageReads;
    { Training counter for witnesses evicted or skipped at follower capacity.
      A disk graph exposes total retained observations after Verify, including
      the effects of context eviction, follower loss and count rescaling. }
    property TrainingFollowerLoss: Int64 read FOverflowHits;
    property VerifiedHits: Int64 read FVerifiedHits;
    function ObservationCount: Int64;
  end;

implementation

uses
  Math,
  SysUtils,
  fpsha256;

const
  CMagic: RawByteString = 'MUSTHG01';
  CKeyMask: array[1..4] of QWord = ($FFFF, $FFFFFFFF, $FFFFFFFFFFFF, High(QWord));
  CPageSize = SizeOf(TThemisGraph.TNodePage);

function ContextKey(const AValue: RawByteString): QWord;
var
  LIndex: Integer;
begin
  Result := 0;
  for LIndex := Max(1, Length(AValue) - 7) to Length(AValue) do
  begin
    Result := (Result shl 8) or Byte(AValue[LIndex]);
  end;
end;

function PageHash(const APage): RawByteString;
var
  LHash: TSHA256;
  LHex: AnsiString;
begin
  LHash.Init;
  LHash.Update(@APage, CPageSize);
  LHash.Final;
  LHash.OutputHexa(LHex);
  Result := LHex;
end;

procedure TThemisGraph.Layout(const ABits: Integer);
var
  LLevel: Integer;
  LBits: Integer;
begin
  if (ABits < 12) or (ABits > 21) then
  begin
    raise EArgumentException.Create('Themis graph bits must be 12..21');
  end;
  FHeader.Bits := ABits;
  FBase[1] := 0;
  FMasks[1] := 65535;
  FSize := 65536;
  for LLevel := 2 to 4 do
  begin
    LBits := ABits;
    if LLevel = 2 then
    begin
      Dec(LBits);
    end;
    FBase[LLevel] := FSize;
    FMasks[LLevel] := (Cardinal(1) shl LBits) - 1;
    Inc(FSize, FMasks[LLevel] + 1);
  end;
end;

constructor TThemisGraph.Create(const ABits: Integer);
begin
  inherited Create;
  Layout(ABits);
  SetLength(FNodes, FSize);
  FRelations := TRankRelations.Create;
end;

destructor TThemisGraph.Destroy;
begin
  FRelations.Free;
  FFile.Free;
  inherited Destroy;
end;

function TThemisGraph.GetTotal: Int64;
begin
  Result := FHeader.Total;
end;

function TThemisGraph.GetDropped: Int64;
begin
  Result := FHeader.Dropped;
end;

function TThemisGraph.GetReplaced: Int64;
begin
  Result := FHeader.Replaced;
end;

function TThemisGraph.GetScored: Int64;
begin
  Result := FHeader.Scored;
end;

function TThemisGraph.AtIndex(const AIndex: Cardinal): PNode;
var
  LPage: Integer;
  LSlot: Integer;
begin
  if FFile = nil then
  begin
    Exit(@FNodes[AIndex]);
  end;
  LPage := AIndex shr 7;
  LSlot := LPage mod Length(FPages);
  if FPages[LSlot].Index <> LPage + 1 then
  begin
    FPages[LSlot].Index := 0;
    FFile.Position := FOffset + Int64(LPage) * CPageSize;
    FFile.ReadBuffer(FPages[LSlot].Nodes, CPageSize);
    if PageHash(FPages[LSlot].Nodes) <> Copy(FPageHashes, 1 + LPage * 64, 64) then
    begin
      raise EReadError.Create('Damaged Themis graph page ' + IntToStr(LPage));
    end;
    Inc(FPageReads);
    FPages[LSlot].Index := LPage + 1;
  end;
  Result := @FPages[LSlot].Nodes[AIndex and 127];
end;

function TThemisGraph.Bucket(const AKey: QWord; const ALevel: Integer): Cardinal;
var
  LHash: QWord;
begin
  if ALevel = 1 then
  begin
    Exit(Cardinal(AKey));
  end;
  LHash := AKey xor (AKey shr 29);
  LHash := (LHash and $FFFFFFFF) * QWord(2654435761) xor
    ((LHash shr 32) * QWord(2246822519));
  Result := FBase[ALevel] + Cardinal((LHash shr 15) and (FMasks[ALevel] - 3));
end;

function TThemisGraph.Find(const AKey: QWord; const ALevel: Integer): PNode;
var
  LStart: Cardinal;
  LIndex: Integer;
begin
  LStart := Bucket(AKey, ALevel);
  for LIndex := 0 to 3 do
  begin
    Result := AtIndex(LStart + Cardinal(LIndex));
    if Result^.Edges[0].Hits = 0 then
    begin
      Exit(nil);
    end;
    if Result^.Key = AKey then
    begin
      Exit;
    end;
    if ALevel = 1 then
    begin
      Break;
    end;
  end;
  Result := nil;
end;

procedure TThemisGraph.Add(const AKey: QWord; const ALevel: Integer;
  const AByte: Byte; const AMass: Cardinal);
var
  LIndex: Integer;
  LStart: Cardinal;
  LNode: PNode;
  LWeak: PNode;
  LSlot: Integer;
  LSmall: Integer;
begin
  LStart := Bucket(AKey, ALevel);
  LWeak := @FNodes[LStart];
  LNode := LWeak;
  if ALevel <> 1 then
  begin
    for LIndex := 0 to 3 do
    begin
      LNode := @FNodes[LStart + Cardinal(LIndex)];
      if (LNode^.Edges[0].Hits = 0) or (LNode^.Key = AKey) then
      begin
        Break;
      end;
      if LNode^.Edges[0].Hits < LWeak^.Edges[0].Hits then
      begin
        LWeak := LNode;
      end;
    end;
  end;
  if LNode^.Key <> AKey then
  begin
    if LNode^.Edges[0].Hits <> 0 then
    begin
      { Preserve multi-witness contexts. Recycle a single witness before
        discarding a new span. Backoff levels are trained independently. }
      if LWeak^.Edges[0].Hits > 1 then
      begin
        Inc(FHeader.Dropped);
        Exit;
      end;
      LNode := LWeak;
      FillChar(LNode^, SizeOf(TNode), 0);
      Inc(FHeader.Replaced);
    end;
    LNode^.Key := AKey;
  end;
  LSmall := 0;
  for LSlot := 0 to 3 do
  begin
    if (LNode^.Edges[LSlot].Hits = 0) or (LNode^.Edges[LSlot].Value = AByte) then
    begin
      LNode^.Edges[LSlot].Value := AByte;
      if LNode^.Edges[LSlot].Mass > High(Cardinal) - AMass then
      begin
        for LIndex := 0 to 3 do
        begin
          LNode^.Edges[LIndex].Mass := LNode^.Edges[LIndex].Mass shr 1;
          LNode^.Edges[LIndex].Hits := (LNode^.Edges[LIndex].Hits + 1) shr 1;
        end;
      end;
      Inc(LNode^.Edges[LSlot].Hits);
      Inc(LNode^.Edges[LSlot].Mass, AMass);
      Exit;
    end;
    if LNode^.Edges[LSlot].Hits < LNode^.Edges[LSmall].Hits then
    begin
      LSmall := LSlot;
    end;
  end;
  { Weighted reservoir admission for a missing follower. Never transfer
    the outgoing symbol's count to the incoming one. }
  if (FHeader.Total mod (1 + Int64(LNode^.Edges[LSmall].Hits))) = 0 then
  begin
    Inc(FOverflowHits, LNode^.Edges[LSmall].Hits);
    LNode^.Edges[LSmall].Hits := 1;
    LNode^.Edges[LSmall].Mass := AMass;
    LNode^.Edges[LSmall].Value := AByte;
  end
  else
  begin
    Inc(FOverflowHits);
  end;
end;

procedure TThemisGraph.Feed(const AData: RawByteString; const AMass: Cardinal);
var
  LByte: Byte;
  LIndex: Integer;
  LLevel: Integer;
begin
  if (FFile <> nil) or (AMass < 2) or (AMass > 64) then
  begin
    raise EArgumentException.Create('Expected writable Themis graph and bounded credit');
  end;
  for LIndex := 1 to Length(AData) do
  begin
    LByte := Byte(AData[LIndex]);
    Inc(FHeader.Marginals[LByte]);
    for LLevel := 1 to 4 do
    begin
      if FHeader.Total >= 2 * LLevel then
      begin
        Add(FKey and CKeyMask[LLevel], LLevel, LByte, AMass);
      end;
    end;
    FKey := (FKey shl 8) or LByte;
    Inc(FHeader.Total);
  end;
  if AMass <> 32 then
  begin
    Inc(FHeader.Scored, Length(AData));
  end;
end;

function TThemisGraph.Choices(const AContext: RawByteString;
  const AReinforced: Boolean): TThemisChoices;
var
  LIndex: Integer;
  LKey: QWord;
  LLevel: Integer;
  LNode: PNode;
  LSum: Double;
begin
  Result := nil;
  LKey := ContextKey(AContext);
  for LLevel := Min(4, Length(AContext) div 2) downto 1 do
  begin
    LNode := Find(LKey and CKeyMask[LLevel], LLevel);
    if LNode = nil then
    begin
      Continue;
    end;
    LSum := 0;
    SetLength(Result, 4);
    for LIndex := 0 to 3 do
    begin
      if LNode^.Edges[LIndex].Hits = 0 then
      begin
        SetLength(Result, LIndex);
        Break;
      end;
      Result[LIndex].Value := LNode^.Edges[LIndex].Value;
      Result[LIndex].Depth := LLevel * 2;
      Result[LIndex].Exposure := Ln(1.0 + LNode^.Edges[LIndex].Hits) /
        Ln(1.0 + FHeader.Total);
      if AReinforced then
      begin
        Result[LIndex].Probability := LNode^.Edges[LIndex].Mass;
      end
      else
      begin
        Result[LIndex].Probability := LNode^.Edges[LIndex].Hits;
      end;
      LSum := LSum + Result[LIndex].Probability;
    end;
    for LIndex := 0 to High(Result) do
    begin
      Result[LIndex].Probability := Result[LIndex].Probability / LSum;
    end;
    Exit;
  end;
end;

function TThemisGraph.PointFor(const AKey: QWord; const ADepth: Integer;
  const AByte: Byte): TThemisPoint;
var
  LCache: Integer;
  LWidth: Integer;
  LLevel: Integer;
  LNode: PNode;
  LSlot: Integer;
  LSum: Double;
  LHits: Double;
begin
  { The same prefix may participate in many branches. Memoize only on
    an immutable reader, and always confirm the entire context key. }
  LWidth := Min(8, ADepth) + 1;
  LCache := Integer((AKey xor (AKey shr 23) xor (AKey shr 41) xor
    QWord(AByte * 241)) and 8191);
  if (FFile <> nil) and (FPoints[LCache].Width = LWidth) and
    (FPoints[LCache].Key = AKey) and (FPoints[LCache].Value = AByte) then
  begin
    Exit(FPoints[LCache].Point);
  end;
  Result := Default(TThemisPoint);
  Result.Marginal := (FHeader.Marginals[AByte] + 0.5) / (FHeader.Total + 128.0);
  Result.Conditional := Result.Marginal;
  for LLevel := 1 to Min(4, ADepth div 2) do
  begin
    LNode := Find(AKey and CKeyMask[LLevel], LLevel);
    if LNode = nil then
    begin
      Continue;
    end;
    LSum := 0;
    LHits := 0;
    for LSlot := 0 to 3 do
    begin
      LSum := LSum + LNode^.Edges[LSlot].Hits;
      if LNode^.Edges[LSlot].Value = AByte then
      begin
        LHits := Max(LHits, Double(LNode^.Edges[LSlot].Hits));
      end;
    end;
    if LHits > 0 then
    begin
      Result.Depth := LLevel * 2;
      Result.Conditional := (LHits + 2 * Result.Conditional) / (LSum + 2);
    end;
  end;
  if FFile <> nil then
  begin
    FPoints[LCache].Width := LWidth;
    FPoints[LCache].Key := AKey;
    FPoints[LCache].Value := AByte;
    FPoints[LCache].Point := Result;
  end;
end;

function TThemisGraph.Frame(const APrompt: RawByteString; const AHistory: TMuseSpans;
  const APath: TRankPath; const ATerminal: Boolean): TThemisFrame;
var
  LBase: Integer;
  LReconstruct: Boolean;
  LByte: Byte;
  LDepth: Integer;
  LIndex: Integer;
  LKey: QWord;
  LPoint: TThemisPoint;
  LContext: RawByteString;

  function Tail(const ABytes: RawByteString): RawByteString;
  begin
    Result := Copy(ABytes, Max(1, Length(ABytes) - ThemisWindow + 1), ThemisWindow);
  end;

begin
  Result := Default(TThemisFrame);
  Result.Prompt := Tail(APrompt);
  LBase := Max(0, Length(AHistory) - 8);
  SetLength(Result.History, Length(AHistory) - LBase);
  for LIndex := LBase to High(AHistory) do
  begin
    Result.History[LIndex - LBase] := Tail(AHistory[LIndex]);
  end;
  Result.Terminal := ATerminal;
  Result.Path := APath;
  Result.Output := Tail(APath.Output);
  { The caller may supply aggregate joins and cloud links for a full
    path. Those cannot be attributed to a suffix. Reconstruct only the
    supported transitions for the scored portion in that case. }
  LReconstruct := (APath.Edges = 0) or (Length(APath.Output) > ThemisWindow);
  if LReconstruct then
  begin
    Result.Path := BytePath(Result.Output);
  end;
  LContext := Result.Prompt;
  if Length(APath.Output) > ThemisWindow then
  begin
    LContext := Tail(LContext + Copy(APath.Output, 1, Length(APath.Output) - ThemisWindow));
  end;
  LKey := ContextKey(LContext);
  LDepth := Length(LContext);
  SetLength(Result.Points, Length(Result.Output));
  for LIndex := 1 to Length(Result.Output) do
  begin
    LByte := Byte(Result.Output[LIndex]);
    LPoint := PointFor(LKey, LDepth, LByte);
    Result.Points[LIndex - 1] := LPoint;
    if LReconstruct then
    begin
      { The query walks a suffix graph. A missing transition breaks the
        chain. No cloud identity is inferred from byte identity. }
      if LPoint.Depth > 0 then
      begin
        AddRankEdge(Result.Path, LIndex, LIndex + 1, 0, 0,
          LPoint.Depth > LIndex - 1, LPoint.Conditional);
      end
      else
      begin
        AddRankEdge(Result.Path, 0, 0, 0, 0, False, 0);
      end;
    end;
    LKey := (LKey shl 8) or LByte;
    Inc(LDepth);
  end;
  Result.HasEvidence := FRelations.Count > 0;
  if Result.HasEvidence then
  begin
    Result.Evidence := FRelations.Evidence(Result.Prompt, Result.History,
      Result.Output, ATerminal and (Length(Result.Output) = Length(APath.Output)));
  end;
end;

procedure TThemisGraph.Save(const AFile, AProfile, ASourceHash: String);
var
  LBody: RawByteString;
  LHash: RawByteString;
  LHashes: RawByteString;
  LId: TGuid;
  LIndex: Integer;
  LLength: Cardinal;
  LMeta: TMemoryStream;
  LStage: String;
  LStream: TFileStream;
begin
  if (FFile <> nil) or (Length(AProfile) <> 64) or (Length(ASourceHash) <> 64) or
    (Total < 1) or FileExists(AFile) or (CreateGuid(LId) <> 0) then
  begin
    raise EWriteError.Create('Invalid Themis graph publication or occupied path');
  end;
  SetLength(LHashes, (FSize div 128) * 64);
  for LIndex := 0 to (FSize div 128) - 1 do
  begin
    LHash := PageHash(FNodes[LIndex * 128]);
    Move(LHash[1], LHashes[1 + LIndex * 64], 64);
  end;
  LMeta := TMemoryStream.Create;
  try
    LMeta.WriteBuffer(CMagic[1], Length(CMagic));
    LMeta.WriteBuffer(AProfile[1], 64);
    LMeta.WriteBuffer(ASourceHash[1], 64);
    LMeta.WriteBuffer(FHeader, SizeOf(FHeader));
    LMeta.WriteBuffer(LHashes[1], Length(LHashes));
    FRelations.SaveToStream(LMeta);
    LLength := LMeta.Size;
    SetLength(LBody, LLength);
    Move(LMeta.Memory^, LBody[1], LLength);
  finally
    LMeta.Free;
  end;
  LHash := ThemisHash(LBody);
  LStage := AFile + GUIDToString(LId) + '.part';
  try
    LStream := TFileStream.Create(LStage, fmCreate or fmShareExclusive);
    try
      LStream.WriteBuffer(LLength, SizeOf(LLength));
      LStream.WriteBuffer(LHash[1], 64);
      LStream.WriteBuffer(LBody[1], LLength);
      LStream.WriteBuffer(FNodes[0], Length(FNodes) * SizeOf(TNode));
    finally
      LStream.Free;
    end;
    PublishThemis(LStage, AFile);
  finally
    if FileExists(LStage) then
    begin
      DeleteFile(LStage);
    end;
  end;
end;

constructor TThemisGraph.Open(const AFile, AProfile: String);
var
  LBody: RawByteString;
  LHash: RawByteString;
  LLength: Cardinal;
  LMeta: TMemoryStream;
begin
  inherited Create;
  FFile := TFileStream.Create(AFile, fmOpenRead or fmShareDenyWrite);
  FFile.ReadBuffer(LLength, SizeOf(LLength));
  if (LLength < 136 + SizeOf(FHeader)) or (LLength > 16777216) then
  begin
    raise EReadError.Create('Invalid Themis graph directory');
  end;
  SetLength(LHash, 64);
  SetLength(LBody, LLength);
  FFile.ReadBuffer(LHash[1], 64);
  FFile.ReadBuffer(LBody[1], LLength);
  if (ThemisHash(LBody) <> LHash) or (Copy(LBody, 1, 8) <> CMagic) then
  begin
    raise EReadError.Create('Invalid Themis graph');
  end;
  FOffset := FFile.Position;
  FProfile := Copy(LBody, 9, 64);
  FSourceHash := Copy(LBody, 73, 64);
  if FProfile <> AProfile then
  begin
    raise EReadError.Create('Graph requires its frozen Themis profile');
  end;
  LMeta := TMemoryStream.Create;
  try
    LMeta.WriteBuffer(LBody[1], LLength);
    LMeta.Position := 136;
    LMeta.ReadBuffer(FHeader, SizeOf(FHeader));
    Layout(FHeader.Bits);
    if (FFile.Size <> FOffset + Int64(FSize) * SizeOf(TNode)) or
      (FHeader.Total < 1) or (FHeader.Scored > FHeader.Total) then
    begin
      raise EReadError.Create('Inconsistent Themis graph size');
    end;
    SetLength(FPageHashes, (FSize div 128) * 64);
    LMeta.ReadBuffer(FPageHashes[1], Length(FPageHashes));
    FRelations := TRankRelations.Create;
    FRelations.LoadFromStream(LMeta);
    if LMeta.Position <> LMeta.Size then
    begin
      raise EReadError.Create('Extra Themis graph metadata');
    end;
  finally
    LMeta.Free;
  end;
  SetLength(FPages, 1021);
  SetLength(FPoints, 8192);
end;

function TThemisGraph.ObservationCount: Int64;
var
  LLevel: Integer;
begin
  Result := 0;
  for LLevel := 1 to 4 do
  begin
    if Total > 2 * LLevel then
    begin
      Inc(Result, Total - 2 * LLevel);
    end;
  end;
end;

procedure TThemisGraph.Verify;
var
  LIndex: Cardinal;
  LNode: PNode;
  LHits: Int64;
  LEdge: Integer;
begin
  FVerifiedHits := 0;
  LHits := 0;
  for LIndex := 0 to FSize - 1 do
  begin
    LNode := AtIndex(LIndex);
    for LEdge := 0 to High(LNode^.Edges) do
    begin
      Inc(LHits, LNode^.Edges[LEdge].Hits);
    end;
  end;
  if LHits > ObservationCount then
  begin
    raise EReadError.Create('Invalid retained Themis observation count');
  end;
  FVerifiedHits := LHits;
end;

end.
