(*
Copyright (c) 2026 mr-highball
SPDX-License-Identifier: LicenseRef-Muse-NC-1.0
Muse - noncommercial research and use with attribution.
Commercial use requires written permission. See LICENSE and NOTICE.md.
*)
unit muse.corpus;

{$mode delphi}
{$H+}

interface

uses
  Classes,
  muse.learning;

type
  TCorpusSlice = record
    Registered: Boolean;
    UseTape: Boolean;
    StreamStart: Int64;
    TapeOffset: Int64;
  end;

  { Replay borrowed streams exactly once under adaptive admission. Short
    selections never touch disk. Excluded bytes never enter this tape. }
  TCorpus = class
  private
    FInput: TStream;
    FSlices: array of TCorpusSlice;
  public
    constructor Create;
    destructor Destroy; override;
    procedure BeginSource(const ASourceIndex: Integer;
      const ASeekable: Boolean; const AStreamStart: Int64);
    procedure Append(const ABuffer; const ACount: Integer);
    procedure Recount(var AData: TLearningResult; const ASources: array of TLearningSource);
  end;

implementation

uses
  {$IFDEF MSWINDOWS}
  Windows,
  {$ELSE}
  BaseUnix,
  {$ENDIF}
  SysUtils,
  Math,
  muse.model,
  muse.lifecycle.lock;

const
  CBlockSize = 1048576;
  CReplayMemory = 131072;
  CRunPage = 64;
  CMaxRunPage = 2048;
  CMergeBudgetBytes = Int64(32) * 1024 * 1024;
  CChannels = 65536;
  CSkipBuckets = 8192;
  CSkipMask = CSkipBuckets - 1;

type
  TCounts = array of Int64;
  TIds = array of Integer;
  TWordKey = packed record
    Bytes: array[0..DefaultMaximumSpan - 1] of Byte;
    Width: Byte;
  end;
  TWordList = array of TWordKey;
  TCandidate = record
    Key: TWordKey;
    Mass: Int64;
    Score: Int64;
  end;
  TCandidates = array of TCandidate;
  TMultiCondEntry = record
    GivenSpan: Integer;
    CueByte: Byte;
    ValByte: Byte;
    LinkId: Integer;
    TrialSlot: Integer;
  end;
  TMultiCondEntries = array of TMultiCondEntry;
  TMultiHitEntry = record
    GivenSpan: Integer;
    CueByte: Byte;
    ValByte: Byte;
    Support: Int64;
    Next: Integer;
  end;
  TMultiTrialEntry = record
    GivenSpan: Integer;
    CueByte: Byte;
    Trials: Int64;
    Next: Integer;
  end;
  TWorkerPass = (wpDiscover, wpMultiCond, wpCount);
  TRun = record
    Position: Int64;
    Left: Integer;
    Cursor: Integer;
    Available: Integer;
    Cache: TWordList;
  end;
  TRuns = array of TRun;
  TPart = record
    Start: Integer;
    Count: Integer;
    Source: Integer;
    Offset: Int64;
    SourceLength: Int64;
    Last: Boolean;
    Right: Integer;
  end;
  TParts = array of TPart;
  TStopTable = array of Boolean;
  TDictionary = record
    Heads: TIds;
    Next: TIds;
    Parents: TIds;
    Bytes: TBytes;
    Stop: TStopTable;
    Unigrams: array[0..255] of Integer;
    Edges: TIds;
    Distal: TIds;
    Condition: TIds;
    Forward: TIds;
    Pairs: TIds;
    Ends: TIds;
    SpanEnds: TIds;
    SpanCount: Integer;
    LocalCount: Integer;
    EndStart: Integer;
    LinkCount: Integer;
    Conditions: Integer;
    Distance: Integer;
    MultiDistance: Integer;
    Width: Integer;
    GivenHeads: TIds;
    GivenNext: TIds;
    GivenBytes: TBytes;
    MultiCueMask: array[0..255] of Boolean;
    MultiGivenMask: TIds;
    MultiConds: TMultiCondEntries;
    MultiCondCount: Integer;
    function FindCondition(const ASlot, AByte: Integer): Integer; inline;
    procedure AddCondition(const ASlot, AByte, ALink: Integer);

    function Child(const AParent, AByte: Integer): Integer; inline;
  end;
  PDictionary = ^TDictionary;
  TSample = record
    Source: Integer;
    Offset: Int64;
  end;
  TSamples = array of TSample;
  TSkipEntry = record
    Key: Cardinal;
    Mass: Int64;
  end;
  TSkipTable = array of TSkipEntry;

  TWorker = class(TThread)
  private
    FBytes: TBytes;
    FParts: TParts;
    FStride: Integer;
    FWidth: Integer;
    FDistance: Integer;
    FMultiDistance: Integer;
    FPass: TWorkerPass;
    FTrace: Integer;
    FDict: PDictionary;
    FWords: TWordList;
    FEndWords: TWordList;
    FBytesSeen: TCounts;
    FPairs: TCounts;
    FEnds: TCounts;
    FSkips: TSkipTable;
    FMultiHits: array of TMultiHitEntry;
    FMultiHitCount: Integer;
    FMultiHitHeads: TIds;
    FMultiTrials: array of TMultiTrialEntry;
    FMultiTrialCount: Integer;
    FMultiTrialHeads: TIds;
    FCount: TCounts;
    FStops: TCounts;
    FHistory: TCounts;
    FSpanEof: TCounts;
    FSpanPrunedOut: TCounts;
    FSpanHeuristicLeak: TCounts;
    FSpanStartCont: TCounts;
    FSpanNegSpace: array of TNegativeSpaceMask;
    FTraceData: array of TSamples;
    FBoundaries: Int64;
    FSpanTrials: Int64;
    FLocalTrials: Int64;
    FJointTrials: Int64;
    procedure Discover;
    procedure DiscoverMultiConds;
    procedure CountEvidence;
  protected
    procedure Execute; override;
  end;

type
  TDeleteOnCloseStream = class(THandleStream)
  public
    destructor Destroy; override;
  end;

destructor TDeleteOnCloseStream.Destroy;
begin
  FileClose(Handle);
  inherited Destroy;
end;

function ScratchFile: TStream;
var
  LId: TGUID;
  LName: String;
  LHandle: THandle;
begin
  if CreateGUID(LId) <> 0 then
  begin
    raise EInOutError.Create('Cannot allocate corpus scratch name');
  end;
  LName := NativePath(IncludeTrailingPathDelimiter(GetTempDir(False)) +
    'muse-' + GUIDToString(LId));
  {$IFDEF MSWINDOWS}
  LHandle := CreateFileW(PWideChar(UnicodeString(LName)),
    GENERIC_READ or GENERIC_WRITE, 0, nil, CREATE_NEW,
    FILE_ATTRIBUTE_TEMPORARY or FILE_FLAG_DELETE_ON_CLOSE, 0);
  if LHandle = INVALID_HANDLE_VALUE then
  begin
    raise EInOutError.Create('Cannot create private corpus scratch file');
  end;
  {$ELSE}
  LHandle := fpOpen(PChar(LName), O_CREAT or O_EXCL or O_RDWR, &600);
  if LHandle = THandle(-1) then
  begin
    raise EInOutError.Create('Cannot create private corpus scratch file');
  end;
  if fpUnlink(PChar(LName)) <> 0 then
  begin
    FileClose(LHandle);
    raise EInOutError.Create('Cannot unlink corpus scratch file');
  end;
  {$ENDIF}
  Result := TDeleteOnCloseStream.Create(LHandle);
end;

constructor TCorpus.Create;
begin
  inherited Create;
  FInput := TMemoryStream.Create;
end;

destructor TCorpus.Destroy;
begin
  FInput.Free;
  inherited Destroy;
end;

procedure TCorpus.BeginSource(const ASourceIndex: Integer;
  const ASeekable: Boolean; const AStreamStart: Int64);
begin
  if ASourceIndex < 0 then
  begin
    Exit;
  end;
  if ASourceIndex >= Length(FSlices) then
  begin
    SetLength(FSlices, ASourceIndex + 1);
  end;
  FSlices[ASourceIndex].Registered := True;
  FSlices[ASourceIndex].UseTape := not ASeekable;
  FSlices[ASourceIndex].StreamStart := AStreamStart;
  if ASeekable then
  begin
    FSlices[ASourceIndex].TapeOffset := 0;
  end
  else
  begin
    FSlices[ASourceIndex].TapeOffset := FInput.Size;
  end;
end;

procedure TCorpus.Append(const ABuffer; const ACount: Integer);
var
  LFile: TStream;
begin
  if (FInput is TMemoryStream) and
      (FInput.Size + ACount > CReplayMemory) then
  begin
    LFile := ScratchFile;
    try
      FInput.Position := 0;
      LFile.CopyFrom(FInput, FInput.Size);
    except
      LFile.Free;
      raise;
    end;
    FInput.Free;
    FInput := LFile;
  end;
  FInput.WriteBuffer(ABuffer, ACount);
end;

function CompareKey(const ALeft, ARight: TWordKey): Integer; inline;
begin
  Result := CompareByte(ALeft.Bytes, ARight.Bytes, Min(ALeft.Width, ARight.Width));
  if Result = 0 then
  begin
    Result := Integer(ALeft.Width) - Integer(ARight.Width);
  end;
end;

procedure SortWords(var AList: TWordList; const AFirst, ALast: Integer);
var
  I: Integer;
  J: Integer;
  LPivot: TWordKey;
  LSwap: TWordKey;
begin
  if AFirst >= ALast then
  begin
    Exit;
  end;
  I := AFirst;
  J := ALast;
  LPivot := AList[(I + J) div 2];
  repeat
    while CompareKey(AList[I], LPivot) < 0 do
    begin
      Inc(I);
    end;
    while CompareKey(AList[J], LPivot) > 0 do
    begin
      Dec(J);
    end;
    if I <= J then
    begin
      LSwap := AList[I];
      AList[I] := AList[J];
      AList[J] := LSwap;
      Inc(I);
      Dec(J);
    end;
  until I > J;
  SortWords(AList, AFirst, J);
  SortWords(AList, I, ALast);
end;

procedure AddSkip(var ATable: TSkipTable; const AGiven, ACue, AValue: Byte;
  const ADelta: Int64);
var
  LStored: Cardinal;
  LBucket: Integer;
  LProbe: Integer;
begin
  if Length(ATable) = 0 then
  begin
    SetLength(ATable, CSkipBuckets);
  end;
  LStored := ((Cardinal(AGiven) shl 16) or (Cardinal(ACue) shl 8) or
    Cardinal(AValue)) + 1;
  LBucket := Integer(((QWord(LStored) * 2654435761) shr 19) and CSkipMask);
  for LProbe := 0 to 31 do
  begin
    if ATable[LBucket].Key = 0 then
    begin
      ATable[LBucket].Key := LStored;
      ATable[LBucket].Mass := ADelta;
      Exit;
    end;
    if ATable[LBucket].Key = LStored then
    begin
      Inc(ATable[LBucket].Mass, ADelta);
      Exit;
    end;
    LBucket := (LBucket + 1) and CSkipMask;
  end;
end;

procedure TWorker.Discover;
var
  LPart: TPart;
  I: Integer;
  LAt: Integer;
  LEnd: Integer;
  LRight: Integer;
  LCount: Integer;
  LId: Integer;
  LStep: Integer;
  LPick: Integer;
  LItem: TWordKey;
  LEndCount: Integer;
  LEndW: Integer;
begin
  SetLength(FBytesSeen, 256);
  SetLength(FPairs, CChannels);
  SetLength(FEnds, 256);
  FSkips := nil;
  FEndWords := nil;
  LCount := 0;
  LEndCount := 0;
  LItem := Default(TWordKey);
  for LPart in FParts do
  begin
    LEnd := LPart.Start + LPart.Count;
    LRight := LEnd + LPart.Right;
    for I := LPart.Start to LEnd - 1 do
    begin
      Inc(FBytesSeen[FBytes[I]]);
      if (I + 1 < LEnd) or not LPart.Last then
      begin
        LId := Integer(FBytes[I]) * 256 + FBytes[I + 1];
        Inc(FPairs[LId]);
      end;
    end;
    if LPart.Last and (LPart.Count > 0) then
    begin
      Inc(FEnds[FBytes[LEnd - 1]]);
      LEndW := Min(FWidth, Min(LEnd, Integer(Min(Int64(FWidth),
        LPart.Offset + LPart.Count))));
      if LEndW >= 2 then
      begin
        LItem := Default(TWordKey);
        LItem.Width := Byte(LEndW);
        Move(FBytes[LEnd - LEndW], LItem.Bytes[0], LEndW);
        if LEndCount = Length(FEndWords) then
        begin
          SetLength(FEndWords, Max(16, LEndCount * 2));
        end;
        FEndWords[LEndCount] := LItem;
        Inc(LEndCount);
      end;
    end;
    { One deterministic site per stratum. Vary the phase so periodic
      inputs cannot systematically hide every second transition. }
    LAt := LPart.Start;
    while LAt < LEnd do
    begin
      LStep := Min(FStride, LEnd - LAt);
      LPick := LAt + Integer((((QWord(LPart.Offset + LAt - LPart.Start) and $FFFFFFFF) *
        2654435761) shr 16) mod QWord(LStep));
      LItem.Width := Min(FWidth, LRight - LPick);
      if LItem.Width >= 3 then
      begin
        Move(FBytes[LPick], LItem.Bytes[0], LItem.Width);
        if LCount = Length(FWords) then
        begin
          SetLength(FWords, Max(256, LCount * 2));
        end;
        FWords[LCount] := LItem;
        Inc(LCount);
      end;
      { Directly aggregate variable-middle skip patterns (Given _ Cue -> Value)
        so distal cues survive even when the middle byte varies or MaxSpan < 4. }
      if (FDistance > 0) and (LPick + FDistance + 1 < LRight) then
      begin
        AddSkip(FSkips, FBytes[LPick], FBytes[LPick + FDistance],
          FBytes[LPick + FDistance + 1], 1);
      end;
      Inc(LAt, LStep);
    end;
  end;
  SetLength(FWords, LCount);
  SortWords(FWords, 0, LCount - 1);
  SetLength(FEndWords, LEndCount);
end;

function CohesionScore(const AKey: TWordKey; const AMass: Int64;
  const AByteCounts: TCounts): Int64;
var
  LMinEnd: Int64;
  LCohesion: Int64;
begin
  Result := AMass;
  if (AKey.Width < 3) or (AMass < 2) or (Length(AByteCounts) < 256) then
  begin
    Exit;
  end;
  LMinEnd := Min(AByteCounts[AKey.Bytes[0]],
    AByteCounts[AKey.Bytes[AKey.Width - 1]]);
  if LMinEnd <= 0 then
  begin
    Exit;
  end;
  if AMass >= LMinEnd then
  begin
    LCohesion := 1000;
  end
  else
  begin
    LCohesion := (AMass * 1000) div LMinEnd;
  end;
  Result := (AMass * (1000 + 4 * LCohesion)) div 1000;
end;

function Stronger(const A, B: TCandidate): Boolean; inline;
begin
  if A.Score <> B.Score then
  begin
    Exit(A.Score > B.Score);
  end;
  if A.Mass <> B.Mass then
  begin
    Exit(A.Mass > B.Mass);
  end;
  if A.Key.Width <> B.Key.Width then
  begin
    Exit(A.Key.Width < B.Key.Width);
  end;
  Result := CompareKey(A.Key, B.Key) < 0;
end;

procedure Sink(var AHeap: TCandidates; const ASize: Integer);
var
  LItem: TCandidate;
  I: Integer;
  J: Integer;
begin
  I := 0;
  LItem := AHeap[I];
  while I * 2 + 1 < ASize do
  begin
    J := I * 2 + 1;
    if (J + 1 < ASize) and Stronger(AHeap[J], AHeap[J + 1]) then
    begin
      Inc(J);
    end;
    if not Stronger(LItem, AHeap[J]) then
    begin
      Break;
    end;
    AHeap[I] := AHeap[J];
    I := J;
  end;
  AHeap[I] := LItem;
end;

procedure Offer(var AHeap: TCandidates; const AItem: TCandidate);
begin
  if (Length(AHeap) > 0) and Stronger(AItem, AHeap[0]) then
  begin
    AHeap[0] := AItem;
    Sink(AHeap, Length(AHeap));
  end;
end;

procedure OrderHeap(var AHeap: TCandidates);
var
  I: Integer;
  LItem: TCandidate;
begin
  for I := High(AHeap) downto 1 do
  begin
    LItem := AHeap[0];
    AHeap[0] := AHeap[I];
    AHeap[I] := LItem;
    Sink(AHeap, I);
  end;
end;

{ Merge sorted samples from every block. Only one page per run, one
  counter per active prefix width and the best K keys remain resident. }
procedure FoldRuns(const AFile: TStream; var ARuns: TRuns;
  const AByteCounts: TCounts; const AStride: Integer; var AHeap: TCandidates);
var
  LIds: TIds;
  LCount: Integer;
  LLast: TWordKey;
  LPrefix: array[0..DefaultMaximumSpan] of Int64;
  LKey: TWordKey;
  LIndex: Integer;
  LCommon: Integer;
  LNext: Integer;
  LPageCap: Integer;
  LBudgetKeys: Int64;
  I: Integer;

  procedure ReadPage(var ARun: TRun);
  begin
    ARun.Available := Min(Length(ARun.Cache), ARun.Left);
    AFile.Position := ARun.Position;
    AFile.ReadBuffer(ARun.Cache[0], SizeOf(TWordKey) * ARun.Available);
    ARun.Position := AFile.Position;
    Dec(ARun.Left, ARun.Available);
    ARun.Cursor := 0;
  end;

  function Less(const A, B: Integer): Boolean;
  begin
    Result := CompareKey(ARuns[A].Cache[ARuns[A].Cursor],
      ARuns[B].Cache[ARuns[B].Cursor]) < 0;
  end;

  procedure Down(const AStart: Integer);
  var
    LRoot: Integer;
    LChild: Integer;
    LValue: Integer;
  begin
    LRoot := AStart;
    LValue := LIds[LRoot];
    while 2 * LRoot + 1 < LCount do
    begin
      LChild := 2 * LRoot + 1;
      if (LChild + 1 < LCount) and Less(LIds[LChild + 1], LIds[LChild]) then
      begin
        Inc(LChild);
      end;
      if not Less(LIds[LChild], LValue) then
      begin
        Break;
      end;
      LIds[LRoot] := LIds[LChild];
      LRoot := LChild;
    end;
    LIds[LRoot] := LValue;
  end;

  procedure Emit(const ACommon: Integer);
  var
    LCandidate: TCandidate;
    LWidth: Integer;
  begin
    LCandidate.Key := LLast;
    for LWidth := LLast.Width downto Max(3, ACommon + 1) do
    begin
      LCandidate.Key.Width := LWidth;
      LCandidate.Mass := LPrefix[LWidth] * Int64(Max(1, AStride));
      LCandidate.Score := CohesionScore(LCandidate.Key, LCandidate.Mass,
        AByteCounts);
      Offer(AHeap, LCandidate);
      LPrefix[LWidth] := 0;
    end;
  end;

begin
  LCount := Length(ARuns);
  if LCount = 0 then
  begin
    Exit;
  end;
  LBudgetKeys := CMergeBudgetBytes div (Int64(LCount) * SizeOf(TWordKey));
  if LBudgetKeys < CRunPage then
  begin
    LPageCap := CRunPage;
  end
  else if LBudgetKeys > CMaxRunPage then
  begin
    LPageCap := CMaxRunPage;
  end
  else
  begin
    LPageCap := Integer(LBudgetKeys);
  end;
  SetLength(LIds, LCount);
  for I := 0 to LCount - 1 do
  begin
    LIds[I] := I;
    SetLength(ARuns[I].Cache, Max(1, Min(LPageCap, ARuns[I].Left)));
    ReadPage(ARuns[I]);
  end;
  for I := LCount div 2 - 1 downto 0 do
  begin
    Down(I);
  end;
  LLast := Default(TWordKey);
  FillChar(LPrefix, SizeOf(LPrefix), 0);
  while LCount > 0 do
  begin
    LIndex := LIds[0];
    LKey := ARuns[LIndex].Cache[ARuns[LIndex].Cursor];
    LCommon := 0;
    while (LCommon < Min(LLast.Width, LKey.Width)) and
      (LKey.Bytes[LCommon] = LLast.Bytes[LCommon]) do
    begin
      Inc(LCommon);
    end;
    Emit(LCommon);
    for LNext := 3 to LKey.Width do
    begin
      Inc(LPrefix[LNext]);
    end;
    LLast := LKey;
    Inc(ARuns[LIndex].Cursor);
    if ARuns[LIndex].Cursor = ARuns[LIndex].Available then
    begin
      if ARuns[LIndex].Left > 0 then
      begin
        ReadPage(ARuns[LIndex]);
      end
      else
      begin
        ARuns[LIndex].Cache := nil;
        Dec(LCount);
        LIds[0] := LIds[LCount];
      end;
    end;
    if LCount > 0 then
    begin
      Down(0);
    end;
  end;
  Emit(0);
end;

function Bucket(const AParent, AByte, AMask: Integer): Integer; inline;
begin
  Result := Integer((QWord(AParent + 1) * 2654435761 + QWord(AByte) * 2246822519)
    and QWord(AMask));
end;

function TDictionary.Child(const AParent, AByte: Integer): Integer;
begin
  Result := Heads[Bucket(AParent, AByte, High(Heads))] - 1;
  while (Result >= 0) and ((Parents[Result] <> AParent) or (Bytes[Result] <> AByte)) do
  begin
    Result := Next[Result];
  end;
end;

function ScaledRatio(const ANumerator, ADenominator, AScale: QWord): QWord;
var
  LNumerator: QWord;
  LDenominator: QWord;
  LLimit: QWord;
begin
  if (ANumerator = 0) or (ADenominator = 0) then
  begin
    Exit(0);
  end;
  LNumerator := ANumerator;
  LDenominator := ADenominator;
  LLimit := High(QWord) div AScale;
  while LDenominator > LLimit do
  begin
    LNumerator := LNumerator shr 1;
    LDenominator := LDenominator shr 1;
  end;
  if LDenominator = 0 then
  begin
    Exit(0);
  end;
  Result := (LNumerator * AScale) div LDenominator;
end;

{ Local maxima of successor diversity are candidates for internal ends.
  Require successor surprise above 1.5 times the collision entropy.
  This estimate sees the complete selection and has no delimiter list. }
procedure LearnBoundaries(const APairs: TCounts; var AStop: TStopTable);
const
  CCollisionScale = QWord(1000000000);
  CExactTotalLimit = QWord(4000000000);
var
  LCollision: array[0..255] of QWord;
  LTotal: array[0..255] of Int64;
  I: Integer;
  J: Integer;
  LAll: QWord;
  LScaledAll: QWord;
  LWeightLimit: QWord;
  LWeight: QWord;
  LMeanSum: QWord;
  LMeanDenom: QWord;
  LSum: QWord;
  LProbability: QWord;
  LSquare: QWord;
  LCube: QWord;
  LShift: Integer;
begin
  FillChar(LTotal, SizeOf(LTotal), 0);
  FillChar(LCollision, SizeOf(LCollision), 0);
  LAll := 0;
  for I := 0 to 255 do
  begin
    for J := 0 to 255 do
    begin
      Inc(LTotal[I], APairs[256 * I + J]);
    end;
    if LTotal[I] > 0 then
    begin
      LSum := 0;
      if QWord(LTotal[I]) <= CExactTotalLimit then
      begin
        for J := 0 to 255 do
        begin
          Inc(LSum, QWord(APairs[I * 256 + J]) * QWord(APairs[I * 256 + J]));
        end;
        LCollision[I] := ScaledRatio(LSum,
          QWord(LTotal[I]) * QWord(LTotal[I]), CCollisionScale);
      end
      else
      begin
        for J := 0 to 255 do
        begin
          LProbability := ScaledRatio(QWord(APairs[I * 256 + J]),
            QWord(LTotal[I]), CCollisionScale);
          Inc(LSum, LProbability * LProbability);
        end;
        LCollision[I] := LSum div CCollisionScale;
      end;
      Inc(LAll, QWord(LTotal[I]));
    end;
  end;
  AStop := nil;
  SetLength(AStop, CChannels);
  if LAll = 0 then
  begin
    Exit;
  end;
  LWeightLimit := High(QWord) div CCollisionScale;
  LShift := 0;
  LScaledAll := LAll;
  while LScaledAll > LWeightLimit do
  begin
    LScaledAll := LScaledAll shr 1;
    Inc(LShift);
  end;
  LMeanSum := 0;
  LMeanDenom := 0;
  for I := 0 to 255 do
  begin
    if LTotal[I] > 0 then
    begin
      LWeight := QWord(LTotal[I]) shr LShift;
      Inc(LMeanSum, LCollision[I] * LWeight);
      Inc(LMeanDenom, LWeight);
    end;
  end;
  if LMeanDenom = 0 then
  begin
    Exit;
  end;
  for I := 0 to 255 do
  begin
    if (LTotal[I] >= 8) and (LCollision[I] * LMeanDenom < LMeanSum) then
    begin
      LSquare := LCollision[I] * LCollision[I];
      LCube := (LSquare div CCollisionScale) * LCollision[I] +
        ((LSquare mod CCollisionScale) * LCollision[I]) div CCollisionScale;
      for J := 0 to 255 do
      begin
        if (APairs[256 * I + J] > 0) and (LCollision[J] >= LCollision[I]) then
        begin
          LProbability := ScaledRatio(QWord(APairs[256 * I + J]),
            QWord(LTotal[I]), CCollisionScale);
          AStop[256 * I + J] := LProbability * LProbability < LCube;
        end;
      end;
    end;
  end;
end;

function TDictionary.FindCondition(const ASlot, AByte: Integer): Integer;
begin
  Result := GivenHeads[ASlot] - 1;
  while (Result >= 0) and (GivenBytes[Result] <> AByte) do
  begin
    Result := GivenNext[Result];
  end;
end;

procedure TDictionary.AddCondition(const ASlot, AByte, ALink: Integer);
begin
  GivenBytes[ALink] := AByte;
  GivenNext[ALink] := GivenHeads[ASlot] - 1;
  GivenHeads[ASlot] := ALink + 1;
  Condition[ALink] := ASlot;
end;

procedure BuildDictionary(var AData: TLearningResult; var ADict: TDictionary;
  const AByteCounts, APairs, AEndCounts: TCounts;
  const AEndSpans: TCandidates; const ASkips: TSkipTable;
  const AStride: Integer; const AFile: TStream; var ARuns: TRuns;
  out AReserveEnd, AReserveMulti: Integer);
type
  TSkipCandidate = record
    Key: Cardinal;
    Mass: Int64;
    NonRedundant: Boolean;
  end;
  TDeferredLink = record
    IsPair: Boolean;
    PairIndex: Integer;
    SpanId: Integer;
    ParentId: Integer;
    NextByte: Integer;
  end;
var
  LHeap: TCandidates;
  LMultiHeap: TCandidates;
  LUnified: TCandidates;
  LUnifiedCount: Integer;
  LDeferred: array of TDeferredLink;
  LDeferredCount: Integer;
  LSkipList: array of TSkipCandidate;
  LSkipCount: Integer;
  LSkipSwap: TSkipCandidate;
  LItem: TCandidate;
  I: Integer;
  J: Integer;
  LMax: Integer;
  LId: Integer;
  LPair: Integer;
  LBudget: Integer;
  LLocalBudget: Integer;
  LCount: Integer;
  LSlot: Integer;
  LParent: Integer;
  LByte: Integer;
  LHistory: Integer;
  LKey: Cardinal;
  LGivenByte: Integer;
  LCueByte: Integer;
  LValByte: Integer;
  LText: RawByteString;
  LEndSpanLimit: Integer;
  LMultiCueCount: Integer;
  LDistinctSucc: Integer;
  LMaxCueCount: Int64;
  LNextIdx: Integer;

  procedure Insert(const AParent, AValue: Integer; const AText: RawByteString);
  var
    LHash: Integer;
  begin
    LId := ADict.SpanCount;
    Inc(ADict.SpanCount);
    AData.Evidence[LId].Span := AText;
    ADict.Parents[LId] := AParent;
    ADict.Bytes[LId] := AValue;
    LHash := Bucket(AParent, AValue, High(ADict.Heads));
    ADict.Next[LId] := ADict.Heads[LHash] - 1;
    ADict.Heads[LHash] := LId + 1;
  end;

  function NewLink(const ACue, AValue, AGiven: Integer): Integer;
  begin
    Result := ADict.LinkCount;
    Inc(ADict.LinkCount);
    AData.LinkEvidence[Result].Cue := AData.Evidence[ACue].Span;
    AData.LinkEvidence[Result].Value := AData.Evidence[AValue].Span;
    if AGiven >= 0 then
    begin
      AData.LinkEvidence[Result].Given := AData.Evidence[AGiven].Span;
    end;
    ADict.Condition[Result] := ACue;
  end;

  procedure DeferLink(const AIsPair: Boolean;
    const APairIndex, ASpanId, AParentId, ANextByte: Integer);
  begin
    if LDeferredCount = Length(LDeferred) then
    begin
      SetLength(LDeferred, Max(32, LDeferredCount * 2));
    end;
    LDeferred[LDeferredCount].IsPair := AIsPair;
    LDeferred[LDeferredCount].PairIndex := APairIndex;
    LDeferred[LDeferredCount].SpanId := ASpanId;
    LDeferred[LDeferredCount].ParentId := AParentId;
    LDeferred[LDeferredCount].NextByte := ANextByte;
    Inc(LDeferredCount);
  end;

  function SkipBetter(const ALeft, ARight: TSkipCandidate): Boolean;
  begin
    if ALeft.NonRedundant <> ARight.NonRedundant then
    begin
      Exit(ALeft.NonRedundant);
    end;
    if ALeft.Mass <> ARight.Mass then
    begin
      Exit(ALeft.Mass > ARight.Mass);
    end;
    Result := ALeft.Key < ARight.Key;
  end;

  procedure SortCandidates(const AFirst, ALast: Integer);
  var
    LLeft: Integer;
    LRight: Integer;
    LPivot: TCandidate;
    LSwap: TCandidate;
  begin
    if AFirst >= ALast then
    begin
      Exit;
    end;
    LLeft := AFirst;
    LRight := ALast;
    LPivot := LUnified[(AFirst + ALast) div 2];
    repeat
      while Stronger(LUnified[LLeft], LPivot) do
      begin
        Inc(LLeft);
      end;
      while Stronger(LPivot, LUnified[LRight]) do
      begin
        Dec(LRight);
      end;
      if LLeft <= LRight then
      begin
        LSwap := LUnified[LLeft];
        LUnified[LLeft] := LUnified[LRight];
        LUnified[LRight] := LSwap;
        Inc(LLeft);
        Dec(LRight);
      end;
    until LLeft > LRight;
    if AFirst < LRight then
    begin
      SortCandidates(AFirst, LRight);
    end;
    if LLeft < ALast then
    begin
      SortCandidates(LLeft, ALast);
    end;
  end;

  procedure SortSkips(const AFirst, ALast: Integer);
  var
    LLeft: Integer;
    LRight: Integer;
    LPivot: TSkipCandidate;
  begin
    if AFirst >= ALast then
    begin
      Exit;
    end;
    LLeft := AFirst;
    LRight := ALast;
    LPivot := LSkipList[(AFirst + ALast) div 2];
    repeat
      while SkipBetter(LSkipList[LLeft], LPivot) do
      begin
        Inc(LLeft);
      end;
      while SkipBetter(LPivot, LSkipList[LRight]) do
      begin
        Dec(LRight);
      end;
      if LLeft <= LRight then
      begin
        LSkipSwap := LSkipList[LLeft];
        LSkipList[LLeft] := LSkipList[LRight];
        LSkipList[LRight] := LSkipSwap;
        Inc(LLeft);
        Dec(LRight);
      end;
    until LLeft > LRight;
    if AFirst < LRight then
    begin
      SortSkips(AFirst, LRight);
    end;
    if LLeft < ALast then
    begin
      SortSkips(LLeft, ALast);
    end;
  end;

begin
  ADict.Width := AData.Limits.MaxSpan;
  ADict.Distance := Min(2, AData.Limits.MaxDistance);
  ADict.MultiDistance := Min(64, AData.Limits.MaxDistance);
  LMax := AData.Limits.MaxEvidence;
  LBudget := AData.Limits.MaxLinks;
  SetLength(AData.Evidence, LMax);
  SetLength(AData.LinkEvidence, LBudget);
  SetLength(ADict.Condition, LBudget);
  SetLength(ADict.GivenHeads, CChannels);
  SetLength(ADict.GivenNext, LBudget);
  SetLength(ADict.GivenBytes, LBudget);
  SetLength(ADict.Edges, LMax);
  SetLength(ADict.Bytes, LMax);
  SetLength(ADict.Next, LMax);
  SetLength(ADict.Parents, LMax);
  SetLength(ADict.Pairs, CChannels);
  SetLength(ADict.Forward, CChannels);
  SetLength(ADict.Distal, CChannels);
  SetLength(ADict.Ends, 256);
  SetLength(ADict.SpanEnds, LMax);
  FillChar(ADict.MultiCueMask, SizeOf(ADict.MultiCueMask), 0);
  ADict.MultiCondCount := 0;
  AReserveEnd := 0;
  AReserveMulti := 0;
  LCount := 64;
  while LCount < LMax do
  begin
    LCount := LCount * 2;
  end;
  SetLength(ADict.Heads, LCount * 2);
  FillChar(ADict.Unigrams, SizeOf(ADict.Unigrams), $FF);
  LearnBoundaries(APairs, ADict.Stop);
  SetLength(LHeap, Min(256, LMax));
  LItem := Default(TCandidate);
  LItem.Key.Width := 1;
  for I := 0 to 255 do
  begin
    LItem.Key.Bytes[0] := I;
    LItem.Mass := AByteCounts[I];
    LItem.Score := LItem.Mass;
    Offer(LHeap, LItem);
  end;
  OrderHeap(LHeap);
  for LItem in LHeap do
  begin
    if LItem.Mass > 0 then
    begin
      LByte := LItem.Key.Bytes[0];
      Insert(-1, LByte, RawByteString(AnsiChar(LByte)));
      ADict.Unigrams[LByte] := LId;
    end;
  end;
  { Fold 3..MaxSpan runs BEFORE filling span slots with rare bigrams so
    cohesive and frequent multi-byte spans compete fairly with bigrams. }
  LMultiHeap := nil;
  if ADict.Width >= 3 then
  begin
    SetLength(LMultiHeap, Max(1024, Max(LMax, LBudget)));
    FoldRuns(AFile, ARuns, AByteCounts, AStride, LMultiHeap);
    OrderHeap(LMultiHeap);
  end;
  LHeap := nil;
  SetLength(LHeap, Min(CChannels, Max(LBudget, LMax)));
  LItem := Default(TCandidate);
  LItem.Key.Width := 2;
  for I := 0 to CChannels - 1 do
  begin
    if (APairs[I] = 0) or (ADict.Unigrams[I shr 8] < 0) or
      (ADict.Unigrams[I and 255] < 0) then
    begin
      Continue;
    end;
    LItem.Key.Bytes[0] := I shr 8;
    LItem.Key.Bytes[1] := I and 255;
    LItem.Mass := APairs[I];
    LItem.Score := LItem.Mass;
    Offer(LHeap, LItem);
  end;
  OrderHeap(LHeap);
  { Combine bigrams and cohesion-scored 3..MaxSpan candidates into one unified
    ranked order (shorter prefixes first on tie). }
  SetLength(LUnified, Length(LHeap) + Length(LMultiHeap));
  LUnifiedCount := 0;
  for LItem in LHeap do
  begin
    if LItem.Mass = 0 then
    begin
      Break;
    end;
    LUnified[LUnifiedCount] := LItem;
    Inc(LUnifiedCount);
  end;
  for LItem in LMultiHeap do
  begin
    if LItem.Mass = 0 then
    begin
      Break;
    end;
    LUnified[LUnifiedCount] := LItem;
    Inc(LUnifiedCount);
  end;
  if LUnifiedCount > 1 then
  begin
    SortCandidates(0, LUnifiedCount - 1);
  end;
  { Detect recurring multi-byte EOF suffixes and ambiguous non-ubiquitous 1B
    cues before allocating local vs distal link budgets. }
  if AData.Limits.RankedEndSpans then
  begin
    LEndSpanLimit := Min(64, LBudget div 16);
  end
  else
  begin
    LEndSpanLimit := Min(32, LBudget div 32);
  end;
  for I := 0 to High(AEndSpans) do
  begin
    if (AEndSpans[I].Mass >= 2) and (AEndSpans[I].Key.Width >= 2) and
      (AReserveEnd < LEndSpanLimit) then
    begin
      Inc(AReserveEnd);
    end;
  end;
  if AData.Limits.RankedEndSpans then
  begin
    LCount := 0;
    for I := 0 to 255 do
    begin
      if (AEndCounts[I] > 0) and (ADict.Unigrams[I] >= 0) then
      begin
        Inc(LCount);
      end;
    end;
    Inc(AReserveEnd, Min(LCount, Min(64, LBudget div 16)));
  end;
  LMultiCueCount := 0;
  if (AData.Limits.MaxDistance > 2) and (ADict.Width >= 3) then
  begin
    LMaxCueCount := Min(Int64(4096), Max(Int64(64), AData.SelectedBytes div 16));
    for I := 0 to 255 do
    begin
      if (ADict.Unigrams[I] < 0) or (AByteCounts[I] < 4) or
        (AByteCounts[I] > LMaxCueCount) then
      begin
        Continue;
      end;
      LDistinctSucc := 0;
      for LNextIdx := 0 to 255 do
      begin
        if (ADict.Unigrams[LNextIdx] >= 0) and
          (APairs[I * 256 + LNextIdx] >= 2) then
        begin
          Inc(LDistinctSucc);
        end;
      end;
      if LDistinctSucc >= 2 then
      begin
        ADict.MultiCueMask[I] := True;
        Inc(LMultiCueCount);
      end;
    end;
    if LMultiCueCount > 0 then
    begin
      AReserveMulti := Min(32, LBudget div 8);
    end;
  end;
  { Prepare skip-gram candidates before choosing the distal reserve. }
  LSkipList := nil;
  LSkipCount := 0;
  if (ADict.Distance > 0) and (Length(ASkips) > 0) then
  begin
    for I := 0 to High(ASkips) do
    begin
      if (ASkips[I].Key = 0) or (ASkips[I].Mass <= 0) then
      begin
        Continue;
      end;
      LKey := ASkips[I].Key - 1;
      LGivenByte := Integer((LKey shr 16) and $FF);
      LCueByte := Integer((LKey shr 8) and $FF);
      LValByte := Integer(LKey and $FF);
      if (ADict.Unigrams[LGivenByte] < 0) or (ADict.Unigrams[LCueByte] < 0) or
        (ADict.Unigrams[LValByte] < 0) or
        (APairs[LCueByte * 256 + LValByte] = 0) then
      begin
        Continue;
      end;
      if LSkipCount = Length(LSkipList) then
      begin
        SetLength(LSkipList, Max(64, LSkipCount * 2));
      end;
      LSkipList[LSkipCount].Key := LKey;
      LSkipList[LSkipCount].Mass := ASkips[I].Mass;
      LSkipList[LSkipCount].NonRedundant :=
        not ((LGivenByte = LCueByte) and (LCueByte = LValByte) and
        (APairs[LCueByte * 256 + LValByte] >= AByteCounts[LCueByte] - 1));
      Inc(LSkipCount);
    end;
    if LSkipCount > 1 then
    begin
      SortSkips(0, LSkipCount - 1);
    end;
  end;
  LLocalBudget := LBudget - AReserveEnd - AReserveMulti;
  if LLocalBudget < LBudget div 2 then
  begin
    LLocalBudget := LBudget div 2;
    AReserveMulti := Min(AReserveMulti, LBudget - LLocalBudget);
    AReserveEnd := Min(AReserveEnd, LBudget - LLocalBudget - AReserveMulti);
  end;
  if (ADict.Distance > 0) and (LSkipCount > 0) then
  begin
    Dec(LLocalBudget, Min(LLocalBudget div 4, LBudget div 8));
  end;
  LDeferred := nil;
  LDeferredCount := 0;
  { Reserve recurring multi-byte EOF suffix spans (e.g. deliberate empty 'E:')
    before noise bigrams fill MaxEvidence. }
  if AData.Limits.RankedEndSpans then
  begin
    LEndSpanLimit := Min(64, LMax div 16);
  end
  else
  begin
    LEndSpanLimit := Min(32, LMax div 16);
  end;
  LCount := 0;
  for I := 0 to High(AEndSpans) do
  begin
    if (AEndSpans[I].Mass < 2) or (AEndSpans[I].Key.Width < 2) or
      (LCount >= LEndSpanLimit) or (ADict.SpanCount >= LMax) then
    begin
      Continue;
    end;
    LParent := ADict.Unigrams[AEndSpans[I].Key.Bytes[0]];
    if LParent < 0 then
    begin
      Continue;
    end;
    for J := 1 to AEndSpans[I].Key.Width - 1 do
    begin
      LByte := AEndSpans[I].Key.Bytes[J];
      if (ADict.Unigrams[LByte] < 0) or (ADict.SpanCount >= LMax) then
      begin
        LParent := -1;
        Break;
      end;
      if J = 1 then
      begin
        LPair := Integer(AEndSpans[I].Key.Bytes[0]) * 256 + LByte;
        if ADict.Pairs[LPair] = 0 then
        begin
          SetString(LText, PAnsiChar(@AEndSpans[I].Key.Bytes[0]), 2);
          Insert(LParent, LByte, LText);
          ADict.Pairs[LPair] := LId + 1;
        end;
        LParent := ADict.Pairs[LPair] - 1;
      end
      else
      begin
        LId := ADict.Child(LParent, LByte);
        if LId < 0 then
        begin
          SetString(LText, PAnsiChar(@AEndSpans[I].Key.Bytes[0]), J + 1);
          Insert(LParent, LByte, LText);
        end;
        LParent := LId;
      end;
    end;
    if LParent >= 0 then
    begin
      Inc(LCount);
    end;
  end;
  { Pass A (Spans): admit 2..MaxSpan spans strictly in unified ranked order so
    cohesive multi-byte spans are never evicted by rare bigrams. }
  for I := 0 to LUnifiedCount - 1 do
  begin
    LItem := LUnified[I];
    if ADict.SpanCount >= LMax then
    begin
      Break;
    end;
    if LItem.Key.Width = 2 then
    begin
      LParent := ADict.Unigrams[LItem.Key.Bytes[0]];
      LByte := LItem.Key.Bytes[1];
      LPair := Integer(LItem.Key.Bytes[0]) * 256 + LByte;
      if (ADict.Width >= 2) and (ADict.Pairs[LPair] = 0) then
      begin
        SetString(LText, PAnsiChar(@LItem.Key.Bytes[0]), 2);
        Insert(LParent, LByte, LText);
        ADict.Pairs[LPair] := LId + 1;
      end;
    end
    else
    begin
      LParent := ADict.Unigrams[LItem.Key.Bytes[0]];
      if LParent < 0 then
      begin
        Continue;
      end;
      LCount := 0;
      for J := 1 to LItem.Key.Width - 1 do
      begin
        LByte := LItem.Key.Bytes[J];
        if ADict.Unigrams[LByte] < 0 then
        begin
          LParent := -1;
          Break;
        end;
        if J = 1 then
        begin
          LPair := Integer(LItem.Key.Bytes[0]) * 256 + LByte;
          if ADict.Pairs[LPair] = 0 then
          begin
            Inc(LCount);
          end
          else
          begin
            LParent := ADict.Pairs[LPair] - 1;
          end;
        end
        else if (LCount > 0) or (ADict.Child(LParent, LByte) < 0) then
        begin
          Inc(LCount);
        end
        else
        begin
          LParent := ADict.Child(LParent, LByte);
        end;
      end;
      if (LParent < 0) or (LCount = 0) or (ADict.SpanCount + LCount > LMax) then
      begin
        Continue;
      end;
      LParent := ADict.Unigrams[LItem.Key.Bytes[0]];
      for J := 1 to LItem.Key.Width - 1 do
      begin
        LByte := LItem.Key.Bytes[J];
        if J = 1 then
        begin
          LPair := Integer(LItem.Key.Bytes[0]) * 256 + LByte;
          if ADict.Pairs[LPair] = 0 then
          begin
            SetString(LText, PAnsiChar(@LItem.Key.Bytes[0]), 2);
            Insert(LParent, LByte, LText);
            ADict.Pairs[LPair] := LId + 1;
          end;
          LParent := ADict.Pairs[LPair] - 1;
        end
        else
        begin
          LId := ADict.Child(LParent, LByte);
          if LId < 0 then
          begin
            SetString(LText, PAnsiChar(@LItem.Key.Bytes[0]), J + 1);
            Insert(LParent, LByte, LText);
          end;
          LParent := LId;
        end;
      end;
    end;
  end;
  { Pass B (Links): preserve recurring (Mass >= 2) 1-byte transitions first so
    rare multi-byte expansions do not drop base continuation coverage, then
    admit multi-byte edges and singleton bigrams in unified mass order. }
  for LItem in LHeap do
  begin
    if LItem.Mass < 2 then
    begin
      Break;
    end;
    LParent := ADict.Unigrams[LItem.Key.Bytes[0]];
    LByte := LItem.Key.Bytes[1];
    LPair := Integer(LItem.Key.Bytes[0]) * 256 + LByte;
    if ADict.Forward[LPair] = 0 then
    begin
      if ADict.LinkCount < LLocalBudget then
      begin
        ADict.Forward[LPair] := 1 + NewLink(LParent, ADict.Unigrams[LByte], -1);
      end
      else
      begin
        DeferLink(True, LPair, -1, LParent, LByte);
      end;
    end;
  end;
  for I := 0 to LUnifiedCount - 1 do
  begin
    LItem := LUnified[I];
    if LItem.Key.Width = 2 then
    begin
      LParent := ADict.Unigrams[LItem.Key.Bytes[0]];
      LByte := LItem.Key.Bytes[1];
      LPair := Integer(LItem.Key.Bytes[0]) * 256 + LByte;
      if ADict.Forward[LPair] = 0 then
      begin
        if ADict.LinkCount < LLocalBudget then
        begin
          ADict.Forward[LPair] := 1 + NewLink(LParent, ADict.Unigrams[LByte], -1);
        end
        else
        begin
          DeferLink(True, LPair, -1, LParent, LByte);
        end;
      end;
    end
    else
    begin
      LParent := ADict.Unigrams[LItem.Key.Bytes[0]];
      for J := 1 to LItem.Key.Width - 2 do
      begin
        if LParent < 0 then
        begin
          Break;
        end;
        LParent := ADict.Child(LParent, LItem.Key.Bytes[J]);
      end;
      LByte := LItem.Key.Bytes[LItem.Key.Width - 1];
      if (LParent < 0) or (ADict.Unigrams[LByte] < 0) then
      begin
        Continue;
      end;
      LId := ADict.Child(LParent, LByte);
      if (LId < 0) or (ADict.Edges[LId] <> 0) then
      begin
        Continue;
      end;
      if ADict.LinkCount < LLocalBudget then
      begin
        ADict.Edges[LId] := 1 + NewLink(LParent, ADict.Unigrams[LByte], -1);
      end
      else
      begin
        DeferLink(False, -1, LId, LParent, LByte);
      end;
    end;
  end;
  { Reclaim any unused distal slots for deferred local links before admitting
    distal links if there are fewer distal candidates than reserved slots. }
  LCount := Min(LSkipCount, LBudget - AReserveEnd - AReserveMulti - LLocalBudget);
  if LCount < 0 then
  begin
    LCount := 0;
  end;
  for I := 0 to LDeferredCount - 1 do
  begin
    if ADict.LinkCount >= LBudget - AReserveEnd - AReserveMulti - LCount then
    begin
      Break;
    end;
    if LDeferred[I].IsPair then
    begin
      if ADict.Forward[LDeferred[I].PairIndex] = 0 then
      begin
        ADict.Forward[LDeferred[I].PairIndex] := 1 + NewLink(
          LDeferred[I].ParentId, ADict.Unigrams[LDeferred[I].NextByte], -1);
      end;
    end
    else if ADict.Edges[LDeferred[I].SpanId] = 0 then
    begin
      ADict.Edges[LDeferred[I].SpanId] := 1 + NewLink(LDeferred[I].ParentId,
        ADict.Unigrams[LDeferred[I].NextByte], -1);
    end;
  end;
  ADict.LocalCount := ADict.LinkCount;
  { Admit variable-middle distal skip-grams using aggregated skip mass. }
  if (ADict.Distance > 0) and (LSkipCount > 0) then
  begin
    for I := 0 to LSkipCount - 1 do
    begin
      if ADict.LinkCount >= LBudget - AReserveEnd - AReserveMulti then
      begin
        Break;
      end;
      LKey := LSkipList[I].Key;
      LGivenByte := Integer((LKey shr 16) and $FF);
      LCueByte := Integer((LKey shr 8) and $FF);
      LValByte := Integer(LKey and $FF);
      if ADict.Forward[LCueByte * 256 + LValByte] = 0 then
      begin
        Continue;
      end;
      LHistory := LGivenByte * 256 + LCueByte;
      if ADict.Distal[LHistory] = 0 then
      begin
        Inc(ADict.Conditions);
        ADict.Distal[LHistory] := ADict.Conditions;
      end;
      LSlot := ADict.Distal[LHistory] - 1;
      if ADict.FindCondition(LSlot, LValByte) < 0 then
      begin
        LId := NewLink(ADict.Unigrams[LCueByte], ADict.Unigrams[LValByte],
          ADict.Unigrams[LGivenByte]);
        ADict.AddCondition(LSlot, LValByte, LId);
      end;
    end;
  end;
  SetLength(ADict.MultiGivenMask, ADict.SpanCount);
  SetLength(AData.Evidence, ADict.SpanCount);
  for I := 0 to CChannels - 1 do
  begin
    if (APairs[I] > 0) and (ADict.Forward[I] = 0) then
    begin
      LParent := ADict.Unigrams[I shr 8];
      if (LParent >= 0) and
        (APairs[I] > AData.Evidence[LParent].MaxSingleLeakTail) then
      begin
        AData.Evidence[LParent].MaxSingleLeakTail := APairs[I];
      end;
    end;
  end;
  for I := 0 to LUnifiedCount - 1 do
  begin
    LItem := LUnified[I];
    if LItem.Key.Width < 3 then
    begin
      Continue;
    end;
    LParent := ADict.Unigrams[LItem.Key.Bytes[0]];
    for J := 1 to LItem.Key.Width - 2 do
    begin
      if LParent < 0 then
      begin
        Break;
      end;
      LParent := ADict.Child(LParent, LItem.Key.Bytes[J]);
    end;
    if LParent < 0 then
    begin
      Continue;
    end;
    LId := ADict.Child(LParent, LItem.Key.Bytes[LItem.Key.Width - 1]);
    if ((LId < 0) or (ADict.Edges[LId] = 0)) and
      (LItem.Mass > AData.Evidence[LParent].MaxSingleLeakTail) then
    begin
      AData.Evidence[LParent].MaxSingleLeakTail := LItem.Mass;
    end;
  end;
end;

procedure FinishEndLinks(var AData: TLearningResult; var ADict: TDictionary;
  const AEndCounts: TCounts; const AEndSpans: TCandidates);
var
  LHeap: TCandidates;
  LItem: TCandidate;
  I: Integer;
  J: Integer;
  LByte: Integer;
  LPair: Integer;
  LId: Integer;
  LMultiAdded: Integer;
  LMultiCap: Integer;
  LByteReserve: Integer;

  function NewEndLink(const ACue: Integer): Integer;
  begin
    Result := ADict.LinkCount;
    Inc(ADict.LinkCount);
    AData.LinkEvidence[Result].Cue := AData.Evidence[ACue].Span;
    AData.LinkEvidence[Result].Value := '';
    ADict.Condition[Result] := ACue;
  end;

begin
  { Admit recurring multi-byte EOF cues (e.g. 'E:' with StopChance=1.0)
    followed by 1-byte immediate end-of-source evidence. }
  ADict.EndStart := ADict.LinkCount;
  LMultiAdded := 0;
  LByteReserve := 0;
  LMultiCap := High(Integer);
  if AData.Limits.RankedEndSpans then
  begin
    for I := 0 to 255 do
    begin
      if (AEndCounts[I] > 0) and (ADict.Unigrams[I] >= 0) then
      begin
        Inc(LByteReserve);
      end;
    end;
    LByteReserve := Min(LByteReserve, Min(64, AData.Limits.MaxLinks div 16));
    LMultiCap := Min(64, AData.Limits.MaxLinks div 16);
  end;
  for I := 0 to High(AEndSpans) do
  begin
    if (AEndSpans[I].Mass < 2) or (AEndSpans[I].Key.Width < 2) or
      (LMultiAdded >= LMultiCap) or
      (ADict.LinkCount >= AData.Limits.MaxLinks - LByteReserve) then
    begin
      Continue;
    end;
    LPair := Integer(AEndSpans[I].Key.Bytes[0]) * 256 +
      Integer(AEndSpans[I].Key.Bytes[1]);
    LId := ADict.Pairs[LPair] - 1;
    if LId < 0 then
    begin
      Continue;
    end;
    for J := 2 to AEndSpans[I].Key.Width - 1 do
    begin
      LId := ADict.Child(LId, AEndSpans[I].Key.Bytes[J]);
      if LId < 0 then
      begin
        Break;
      end;
    end;
    if (LId >= 0) and (ADict.SpanEnds[LId] = 0) then
    begin
      ADict.SpanEnds[LId] := 1 + NewEndLink(LId);
      Inc(LMultiAdded);
    end;
  end;
  LHeap := nil;
  SetLength(LHeap, Min(256, AData.Limits.MaxLinks - ADict.LinkCount));
  LItem := Default(TCandidate);
  LItem.Key.Width := 1;
  for I := 0 to 255 do
  begin
    if (AEndCounts[I] = 0) or (ADict.Unigrams[I] < 0) then
    begin
      Continue;
    end;
    LItem.Key.Bytes[0] := I;
    LItem.Mass := AEndCounts[I];
    LItem.Score := LItem.Mass;
    Offer(LHeap, LItem);
  end;
  OrderHeap(LHeap);
  for LItem in LHeap do
  begin
    if (LItem.Mass = 0) or
        (ADict.LinkCount >= AData.Limits.MaxLinks) then
    begin
      Break;
    end;
    LByte := LItem.Key.Bytes[0];
    ADict.Ends[LByte] := 1 + NewEndLink(ADict.Unigrams[LByte]);
  end;
  SetLength(AData.LinkEvidence, ADict.LinkCount);
end;

procedure TWorker.DiscoverMultiConds;
const
  CRingCap = 128;
  CHitBuckets = 4096;
  CHitMask = CHitBuckets - 1;
type
  TRingItem = record
    SpanId: Integer;
    EndPos: Integer;
  end;
var
  LPart: TPart;
  I: Integer;
  J: Integer;
  K: Integer;
  LBufStart: Integer;
  LEnd: Integer;
  LRight: Integer;
  LLast: Integer;
  LId: Integer;
  LPair: Integer;
  LRing: array[0..CRingCap - 1] of TRingItem;
  LRingCount: Integer;
  LReplaceIdx: Integer;
  LOldestEnd: Integer;
  LCueByte: Byte;
  LNextByte: Byte;
  LDist: Integer;

  procedure PushRing(const ASpanId, AEndPos: Integer);
  var
    LI: Integer;
  begin
    for LI := 0 to LRingCount - 1 do
    begin
      if LRing[LI].SpanId = ASpanId then
      begin
        if AEndPos >= LRing[LI].EndPos then
        begin
          LRing[LI].EndPos := AEndPos;
        end;
        Exit;
      end;
    end;
    if LRingCount < CRingCap then
    begin
      LRing[LRingCount].SpanId := ASpanId;
      LRing[LRingCount].EndPos := AEndPos;
      Inc(LRingCount);
      Exit;
    end;
    LReplaceIdx := 0;
    LOldestEnd := LRing[0].EndPos;
    for LI := 1 to CRingCap - 1 do
    begin
      if LRing[LI].EndPos < LOldestEnd then
      begin
        LOldestEnd := LRing[LI].EndPos;
        LReplaceIdx := LI;
      end;
    end;
    LRing[LReplaceIdx].SpanId := ASpanId;
    LRing[LReplaceIdx].EndPos := AEndPos;
  end;

  procedure AddHit(const AGiven: Integer; const ACue, AVal: Byte);
  var
    LB: Integer;
    LS: Integer;
  begin
    LB := Integer(((QWord(AGiven + 1) * 2654435761) xor
      (QWord(ACue) * 2246822519) xor (QWord(AVal) * 3266489917)) and
      QWord(CHitMask));
    LS := FMultiHitHeads[LB] - 1;
    while LS >= 0 do
    begin
      if (FMultiHits[LS].GivenSpan = AGiven) and
        (FMultiHits[LS].CueByte = ACue) and (FMultiHits[LS].ValByte = AVal) then
      begin
        Inc(FMultiHits[LS].Support);
        Exit;
      end;
      LS := FMultiHits[LS].Next;
    end;
    if FMultiHitCount >= 4096 then
    begin
      Exit;
    end;
    if FMultiHitCount = Length(FMultiHits) then
    begin
      SetLength(FMultiHits, Max(64, FMultiHitCount * 2));
    end;
    LS := FMultiHitCount;
    Inc(FMultiHitCount);
    FMultiHits[LS].GivenSpan := AGiven;
    FMultiHits[LS].CueByte := ACue;
    FMultiHits[LS].ValByte := AVal;
    FMultiHits[LS].Support := 1;
    FMultiHits[LS].Next := FMultiHitHeads[LB] - 1;
    FMultiHitHeads[LB] := LS + 1;
  end;

  procedure AddTrial(const AGiven: Integer; const ACue: Byte);
  var
    LB: Integer;
    LS: Integer;
  begin
    LB := Integer(((QWord(AGiven + 1) * 2654435761) xor
      (QWord(ACue) * 2246822519)) and QWord(CHitMask));
    LS := FMultiTrialHeads[LB] - 1;
    while LS >= 0 do
    begin
      if (FMultiTrials[LS].GivenSpan = AGiven) and
        (FMultiTrials[LS].CueByte = ACue) then
      begin
        Inc(FMultiTrials[LS].Trials);
        Exit;
      end;
      LS := FMultiTrials[LS].Next;
    end;
    if FMultiTrialCount >= 4096 then
    begin
      Exit;
    end;
    if FMultiTrialCount = Length(FMultiTrials) then
    begin
      SetLength(FMultiTrials, Max(64, FMultiTrialCount * 2));
    end;
    LS := FMultiTrialCount;
    Inc(FMultiTrialCount);
    FMultiTrials[LS].GivenSpan := AGiven;
    FMultiTrials[LS].CueByte := ACue;
    FMultiTrials[LS].Trials := 1;
    FMultiTrials[LS].Next := FMultiTrialHeads[LB] - 1;
    FMultiTrialHeads[LB] := LS + 1;
  end;

begin
  FMultiHitCount := 0;
  FMultiTrialCount := 0;
  SetLength(FMultiHitHeads, CHitBuckets);
  SetLength(FMultiTrialHeads, CHitBuckets);
  FillChar(FMultiHitHeads[0], Length(FMultiHitHeads) * SizeOf(Integer), 0);
  FillChar(FMultiTrialHeads[0], Length(FMultiTrialHeads) * SizeOf(Integer), 0);
  for LPart in FParts do
  begin
    LEnd := LPart.Start + LPart.Count;
    LRight := LEnd + LPart.Right;
    LBufStart := LPart.Start - Min(LPart.Start,
      Integer(Min(LPart.Offset, Int64(FMultiDistance))));
    LRingCount := 0;
    for I := LBufStart to LEnd - 1 do
    begin
      if (I >= LPart.Start) and (I + 1 < LRight) and
        FDict^.MultiCueMask[FBytes[I]] then
      begin
        LCueByte := FBytes[I];
        LNextByte := FBytes[I + 1];
        for K := 0 to LRingCount - 1 do
        begin
          if LRing[K].EndPos >= I then
          begin
            Continue;
          end;
          LDist := I - LRing[K].EndPos;
          if LDist > FMultiDistance then
          begin
            Continue;
          end;
          AddTrial(LRing[K].SpanId, LCueByte);
          AddHit(LRing[K].SpanId, LCueByte, LNextByte);
        end;
      end;
      if I + 1 >= LRight then
      begin
        Continue;
      end;
      LPair := Integer(FBytes[I]) * 256 + Integer(FBytes[I + 1]);
      LId := FDict^.Pairs[LPair] - 1;
      if LId < 0 then
      begin
        Continue;
      end;
      LLast := Min(LRight - 1, I + FWidth - 1);
      for J := I + 2 to LLast do
      begin
        LId := FDict^.Child(LId, FBytes[J]);
        if LId < 0 then
        begin
          Break;
        end;
        if J < LEnd then
        begin
          PushRing(LId, J);
        end;
      end;
    end;
  end;
end;

procedure TWorker.CountEvidence;
const
  CRingCap = 128;
type
  TRingItem = record
    SpanId: Integer;
    EndPos: Integer;
  end;
var
  LPart: TPart;
  I: Integer;
  J: Integer;
  K: Integer;
  LId: Integer;
  LEdge: Integer;
  LPair: Integer;
  LLast: Integer;
  LRight: Integer;
  LEnd: Integer;
  LBufStart: Integer;
  LSlot: Integer;
  LOrigin: Int64;
  LStop: Boolean;
  LEndW: Integer;
  LEndMaxW: Integer;
  LRing: array[0..CRingCap - 1] of TRingItem;
  LRingCount: Integer;
  LReplaceIdx: Integer;
  LOldestEnd: Integer;
  LTrialSeen: array[0..CRingCap - 1] of Integer;
  LTrialSeenCount: Integer;
  LSeenFlag: Boolean;
  LMCIdx: Integer;
  LDist: Integer;
  LHasFwd: Boolean;
  LChildId: Integer;

  procedure PushMultiRing(const ASpanId, AEndPos: Integer);
  var
    LI: Integer;
  begin
    for LI := 0 to LRingCount - 1 do
    begin
      if LRing[LI].SpanId = ASpanId then
      begin
        if AEndPos >= LRing[LI].EndPos then
        begin
          LRing[LI].EndPos := AEndPos;
        end;
        Exit;
      end;
    end;
    if LRingCount < CRingCap then
    begin
      LRing[LRingCount].SpanId := ASpanId;
      LRing[LRingCount].EndPos := AEndPos;
      Inc(LRingCount);
      Exit;
    end;
    LReplaceIdx := 0;
    LOldestEnd := LRing[0].EndPos;
    for LI := 1 to CRingCap - 1 do
    begin
      if LRing[LI].EndPos < LOldestEnd then
      begin
        LOldestEnd := LRing[LI].EndPos;
        LReplaceIdx := LI;
      end;
    end;
    LRing[LReplaceIdx].SpanId := ASpanId;
    LRing[LReplaceIdx].EndPos := AEndPos;
  end;

  procedure RecordHit(const AId, APosition: Integer); inline;
  var
    LOrdinal: Integer;
  begin
    if FCount[AId] < FTrace then
    begin
      LOrdinal := FCount[AId];
      SetLength(FTraceData[AId], LOrdinal + 1);
      FTraceData[AId][LOrdinal].Source := LPart.Source;
      FTraceData[AId][LOrdinal].Offset := LOrigin + APosition;
    end;
    Inc(FCount[AId]);
  end;

  procedure RecordSpanObs(const ASpanId, AEndPos: Integer;
    const AHasRetainedForward: Boolean); inline;
  begin
    if LOrigin + AEndPos + 1 = LPart.SourceLength then
    begin
      Inc(FSpanEof[ASpanId]);
      RecordEofExposure(FSpanNegSpace[ASpanId]);
    end
    else if AEndPos + 1 < LRight then
    begin
      RecordFollowerByte(FSpanNegSpace[ASpanId], FBytes[AEndPos + 1]);
      if LOrigin + I = 0 then
      begin
        Inc(FSpanStartCont[ASpanId]);
      end;
      if not AHasRetainedForward then
      begin
        Inc(FSpanPrunedOut[ASpanId]);
      end;
    end;
  end;

  procedure RecordEdge(const AId, APosition, ASpanId: Integer); inline;
  var
    LAtEof: Boolean;
    LCueSpan: Integer;
  begin
    RecordHit(FDict^.SpanCount + AId, APosition);
    LAtEof := (LOrigin + APosition + 1 = LPart.SourceLength);
    if LAtEof then
    begin
      Inc(FStops[AId]);
      Exit;
    end;
    if APosition + 1 >= LRight then
    begin
      Exit;
    end;
    if not FDict^.Stop[Integer(FBytes[APosition]) * 256 +
      FBytes[APosition + 1]] then
    begin
      Exit;
    end;
    { Multi-byte cues do not inherit global byte-pair stops when the longer
      cue itself has an admitted continuation byte at this position. }
    if (ASpanId >= 0) and
      (FDict^.Child(ASpanId, FBytes[APosition + 1]) >= 0) then
    begin
      Exit;
    end;
    Inc(FStops[AId]);
    if AId < FDict^.LocalCount then
    begin
      LCueSpan := FDict^.Condition[AId];
    end
    else if (APosition > 0) and (AId < FDict^.EndStart) then
    begin
      LCueSpan := FDict^.Unigrams[FBytes[APosition - 1]];
    end
    else
    begin
      LCueSpan := -1;
    end;
    if (LCueSpan >= 0) and (LCueSpan < FDict^.SpanCount) then
    begin
      Inc(FSpanHeuristicLeak[LCueSpan]);
    end;
  end;

begin
  SetLength(FCount, FDict^.SpanCount + FDict^.LinkCount);
  SetLength(FTraceData, Length(FCount));
  SetLength(FStops, FDict^.LinkCount);
  SetLength(FHistory, FDict^.Conditions);
  SetLength(FSpanEof, FDict^.SpanCount);
  SetLength(FSpanPrunedOut, FDict^.SpanCount);
  SetLength(FSpanHeuristicLeak, FDict^.SpanCount);
  SetLength(FSpanStartCont, FDict^.SpanCount);
  SetLength(FSpanNegSpace, FDict^.SpanCount);
  for LPart in FParts do
  begin
    LEnd := LPart.Start + LPart.Count;
    LOrigin := LPart.Offset - LPart.Start;
    LRight := LEnd + LPart.Right;
    LRingCount := 0;
    if FDict^.MultiCondCount > 0 then
    begin
      LBufStart := LPart.Start - Min(LPart.Start,
        Integer(Min(LPart.Offset, Int64(FDict^.MultiDistance))));
      for I := LBufStart to LPart.Start - 1 do
      begin
        if I + 1 >= LRight then
        begin
          Break;
        end;
        LPair := Integer(FBytes[I]) * 256 + Integer(FBytes[I + 1]);
        LId := FDict^.Pairs[LPair] - 1;
        if LId < 0 then
        begin
          Continue;
        end;
        LLast := Min(LRight - 1, I + FWidth - 1);
        for J := I + 2 to LLast do
        begin
          LId := FDict^.Child(LId, FBytes[J]);
          if LId < 0 then
          begin
            Break;
          end;
          if (J < LPart.Start) and (FDict^.MultiGivenMask[LId] > 0) then
          begin
            PushMultiRing(LId, J);
          end;
        end;
      end;
    end;
    for I := LPart.Start to LEnd - 1 do
    begin
      LLast := Min(LRight - 1, I + FWidth - 1);
      Inc(FSpanTrials, LLast - I + 1);
      Inc(FLocalTrials, Min(LRight - I - 1, Max(1, FWidth - 1)));
      LId := FDict^.Unigrams[FBytes[I]];
      if LId >= 0 then
      begin
        RecordHit(LId, I);
        LHasFwd := (I + 1 < LRight) and
          (FDict^.Forward[Integer(FBytes[I]) * 256 + FBytes[I + 1]] > 0);
        RecordSpanObs(LId, I, LHasFwd);
      end;
      if LPart.Last and (I = LEnd - 1) then
      begin
        Inc(FLocalTrials);
        LEdge := FDict^.Ends[FBytes[I]] - 1;
        if LEdge >= 0 then
        begin
          RecordHit(FDict^.SpanCount + LEdge, I + 1);
          Inc(FStops[LEdge]);
        end;
        LEndMaxW := Min(FWidth, Min(LEnd, Integer(Min(Int64(FWidth),
          LPart.Offset + LPart.Count))));
        for LEndW := 2 to LEndMaxW do
        begin
          LPair := Integer(FBytes[LEnd - LEndW]) * 256 +
            Integer(FBytes[LEnd - LEndW + 1]);
          LId := FDict^.Pairs[LPair] - 1;
          if LId < 0 then
          begin
            Continue;
          end;
          for J := 2 to LEndW - 1 do
          begin
            LId := FDict^.Child(LId, FBytes[LEnd - LEndW + J]);
            if LId < 0 then
            begin
              Break;
            end;
          end;
          if (LId >= 0) and (FDict^.SpanEnds[LId] > 0) then
          begin
            LEdge := FDict^.SpanEnds[LId] - 1;
            Inc(FLocalTrials);
            RecordHit(FDict^.SpanCount + LEdge, I + 1);
            Inc(FStops[LEdge]);
          end;
        end;
      end;
      if (FDict^.MultiCondCount > 0) and FDict^.MultiCueMask[FBytes[I]] and
        (I + 1 < LRight) and (LRingCount > 0) then
      begin
        FillChar(LTrialSeen, SizeOf(LTrialSeen), 0);
        LTrialSeenCount := 0;
        for K := 0 to LRingCount - 1 do
        begin
          if LRing[K].EndPos >= I then
          begin
            Continue;
          end;
          LDist := I - LRing[K].EndPos;
          if LDist > FDict^.MultiDistance then
          begin
            Continue;
          end;
          for LMCIdx := 0 to FDict^.MultiCondCount - 1 do
          begin
            if (FDict^.MultiConds[LMCIdx].GivenSpan = LRing[K].SpanId) and
              (FDict^.MultiConds[LMCIdx].CueByte = FBytes[I]) then
            begin
              LSlot := FDict^.MultiConds[LMCIdx].TrialSlot;
              LSeenFlag := False;
              for J := 0 to LTrialSeenCount - 1 do
              begin
                if LTrialSeen[J] = LSlot then
                begin
                  LSeenFlag := True;
                  Break;
                end;
              end;
              if not LSeenFlag then
              begin
                if LTrialSeenCount < CRingCap then
                begin
                  LTrialSeen[LTrialSeenCount] := LSlot;
                  Inc(LTrialSeenCount);
                end;
                Inc(FHistory[LSlot]);
              end;
              if FDict^.MultiConds[LMCIdx].ValByte = FBytes[I + 1] then
              begin
                Inc(FJointTrials);
                RecordEdge(FDict^.MultiConds[LMCIdx].LinkId, I + 1, -1);
              end;
            end;
          end;
        end;
      end;
      if (FDict^.Distance > 0) and (LOrigin + I >= FDict^.Distance) then
      begin
        LSlot := FDict^.Distal[Integer(FBytes[I - FDict^.Distance]) * 256 + FBytes[I]] - 1;
        if LSlot >= 0 then
        begin
          Inc(FHistory[LSlot]);
          if I + 1 < LRight then
          begin
            Inc(FJointTrials);
            LEdge := FDict^.FindCondition(LSlot, FBytes[I + 1]);
            if LEdge >= 0 then
            begin
              RecordEdge(LEdge, I + 1, -1);
            end;
          end;
        end;
      end;
      if I + 1 >= LRight then
      begin
        Continue;
      end;
      LPair := Integer(FBytes[I]) * 256 + FBytes[I + 1];
      LStop := FDict^.Stop[LPair];
      if LStop then
      begin
        Inc(FBoundaries);
      end;
      LEdge := FDict^.Forward[LPair] - 1;
      if LEdge >= 0 then
      begin
        RecordEdge(LEdge, I + 1, -1);
      end;
      LId := FDict^.Pairs[LPair] - 1;
      if LId < 0 then
      begin
        Continue;
      end;
      RecordHit(LId, I);
      LHasFwd := False;
      if (I + 2 < LRight) and (FWidth > 2) then
      begin
        LChildId := FDict^.Child(LId, FBytes[I + 2]);
        LHasFwd := (LChildId >= 0) and (FDict^.Edges[LChildId] > 0);
      end;
      RecordSpanObs(LId, I + 1, LHasFwd);
      for J := I + 2 to LLast do
      begin
        LId := FDict^.Child(LId, FBytes[J]);
        if LId < 0 then
        begin
          Break;
        end;
        RecordHit(LId, I);
        LHasFwd := False;
        if (J + 1 < LRight) and (J - I + 1 < FWidth) then
        begin
          LChildId := FDict^.Child(LId, FBytes[J + 1]);
          LHasFwd := (LChildId >= 0) and (FDict^.Edges[LChildId] > 0);
        end;
        RecordSpanObs(LId, J, LHasFwd);
        if (FDict^.MultiCondCount > 0) and (FDict^.MultiGivenMask[LId] > 0) then
        begin
          PushMultiRing(LId, J);
        end;
        LEdge := FDict^.Edges[LId] - 1;
        if LEdge >= 0 then
        begin
          RecordEdge(LEdge, J, LId);
        end;
      end;
    end;
  end;
end;

procedure TWorker.Execute;
begin
  case FPass of
    wpDiscover:
      Discover;
    wpMultiCond:
      DiscoverMultiConds;
    wpCount:
      CountEvidence;
  end;
end;

procedure TCorpus.Recount(var AData: TLearningResult; const ASources: array of TLearningSource);
var
  LDict: TDictionary;
  LSource: Integer;
  LBase: Int64;
  LOffset: Int64;
  LIndex: Integer;
  LRuns: TRuns;
  LDisk: TStream;
  LBytesSeen: TCounts;
  LPairs: TCounts;
  LEndCounts: TCounts;
  LEndSpans: TCandidates;
  LSkips: TSkipTable;
  LMultiHits: array of TMultiHitEntry;
  LMultiHitCount: Integer;
  LMultiTrials: array of TMultiTrialEntry;
  LMultiTrialCount: Integer;
  LReserveEnd: Integer;
  LReserveMulti: Integer;
  LTrials: TCounts;
  LStride: Integer;
  LMaxLeft: Integer;
  LEndSpanHash: array of Integer;

  function HashWordKey(const AKey: TWordKey): Cardinal;
  var
    LI: Integer;
    LHash: QWord;
  begin
    LHash := QWord(2166136261);
    LHash := ((LHash xor QWord(AKey.Width)) * QWord(16777619)) and QWord($FFFFFFFF);
    for LI := 0 to AKey.Width - 1 do
    begin
      LHash := ((LHash xor QWord(AKey.Bytes[LI])) * QWord(16777619)) and QWord($FFFFFFFF);
    end;
    Result := Cardinal(LHash);
  end;

  procedure SortEndSpans(const ALeft, ARight: Integer);
  var
    LI: Integer;
    LJ: Integer;
    LPivot: TCandidate;
    LSwap: TCandidate;

    function BetterEnd(const AFirst, ASecond: TCandidate): Boolean;
    var
      LCmp: Integer;
    begin
      if AFirst.Mass <> ASecond.Mass then
      begin
        Exit(AFirst.Mass > ASecond.Mass);
      end;
      if AFirst.Key.Width <> ASecond.Key.Width then
      begin
        Exit(AFirst.Key.Width > ASecond.Key.Width);
      end;
      LCmp := CompareKey(AFirst.Key, ASecond.Key);
      Result := LCmp < 0;
    end;

  begin
    LI := ALeft;
    LJ := ARight;
    LPivot := LEndSpans[(ALeft + ARight) div 2];
    repeat
      while BetterEnd(LEndSpans[LI], LPivot) do
      begin
        Inc(LI);
      end;
      while BetterEnd(LPivot, LEndSpans[LJ]) do
      begin
        Dec(LJ);
      end;
      if LI <= LJ then
      begin
        LSwap := LEndSpans[LI];
        LEndSpans[LI] := LEndSpans[LJ];
        LEndSpans[LJ] := LSwap;
        Inc(LI);
        Dec(LJ);
      end;
    until LI > LJ;
    if ALeft < LJ then
    begin
      SortEndSpans(ALeft, LJ);
    end;
    if LI < ARight then
    begin
      SortEndSpans(LI, ARight);
    end;
  end;

  procedure AddEndSpan(const AKey: TWordKey);
  const
    CRankedEndHashSize = 32768;
    CRankedEndHashMask = CRankedEndHashSize - 1;
    CRankedEndCap = 16384;
  var
    LI: Integer;
    LW: Integer;
    LSub: TWordKey;
    LFound: Boolean;
    LSlot: Integer;
    LEntry: Integer;
  begin
    if AData.Limits.RankedEndSpans then
    begin
      if Length(LEndSpanHash) = 0 then
      begin
        SetLength(LEndSpanHash, CRankedEndHashSize);
      end;
      for LW := 2 to AKey.Width do
      begin
        LSub := Default(TWordKey);
        LSub.Width := Byte(LW);
        Move(AKey.Bytes[AKey.Width - LW], LSub.Bytes[0], LW);
        LSlot := Integer(HashWordKey(LSub) and CRankedEndHashMask);
        while True do
        begin
          LEntry := LEndSpanHash[LSlot];
          if LEntry = 0 then
          begin
            if Length(LEndSpans) < CRankedEndCap then
            begin
              LI := Length(LEndSpans);
              SetLength(LEndSpans, LI + 1);
              LEndSpans[LI].Key := LSub;
              LEndSpans[LI].Mass := 1;
              LEndSpans[LI].Score := 1;
              LEndSpanHash[LSlot] := LI + 1;
            end;
            Break;
          end;
          if CompareKey(LEndSpans[LEntry - 1].Key, LSub) = 0 then
          begin
            Inc(LEndSpans[LEntry - 1].Mass);
            LEndSpans[LEntry - 1].Score := LEndSpans[LEntry - 1].Mass;
            Break;
          end;
          LSlot := (LSlot + 1) and CRankedEndHashMask;
        end;
      end;
      Exit;
    end;
    for LW := 2 to AKey.Width do
    begin
      LSub := Default(TWordKey);
      LSub.Width := Byte(LW);
      Move(AKey.Bytes[AKey.Width - LW], LSub.Bytes[0], LW);
      LFound := False;
      for LI := 0 to High(LEndSpans) do
      begin
        if CompareKey(LEndSpans[LI].Key, LSub) = 0 then
        begin
          Inc(LEndSpans[LI].Mass);
          LEndSpans[LI].Score := LEndSpans[LI].Mass;
          LFound := True;
          Break;
        end;
      end;
      if (not LFound) and (Length(LEndSpans) < 512) then
      begin
        LI := Length(LEndSpans);
        SetLength(LEndSpans, LI + 1);
        LEndSpans[LI].Key := LSub;
        LEndSpans[LI].Mass := 1;
        LEndSpans[LI].Score := 1;
      end;
    end;
  end;

  procedure MergeMultiConds(const AWorker: TWorker);
  var
    LI: Integer;
    LJ: Integer;
    LFound: Boolean;
  begin
    for LI := 0 to AWorker.FMultiTrialCount - 1 do
    begin
      LFound := False;
      for LJ := 0 to LMultiTrialCount - 1 do
      begin
        if (LMultiTrials[LJ].GivenSpan = AWorker.FMultiTrials[LI].GivenSpan) and
          (LMultiTrials[LJ].CueByte = AWorker.FMultiTrials[LI].CueByte) then
        begin
          Inc(LMultiTrials[LJ].Trials, AWorker.FMultiTrials[LI].Trials);
          LFound := True;
          Break;
        end;
      end;
      if (not LFound) and (LMultiTrialCount < 4096) then
      begin
        if LMultiTrialCount = Length(LMultiTrials) then
        begin
          SetLength(LMultiTrials, Max(64, LMultiTrialCount * 2));
        end;
        LMultiTrials[LMultiTrialCount] := AWorker.FMultiTrials[LI];
        Inc(LMultiTrialCount);
      end;
    end;
    for LI := 0 to AWorker.FMultiHitCount - 1 do
    begin
      LFound := False;
      for LJ := 0 to LMultiHitCount - 1 do
      begin
        if (LMultiHits[LJ].GivenSpan = AWorker.FMultiHits[LI].GivenSpan) and
          (LMultiHits[LJ].CueByte = AWorker.FMultiHits[LI].CueByte) and
          (LMultiHits[LJ].ValByte = AWorker.FMultiHits[LI].ValByte) then
        begin
          Inc(LMultiHits[LJ].Support, AWorker.FMultiHits[LI].Support);
          LFound := True;
          Break;
        end;
      end;
      if (not LFound) and (LMultiHitCount < 4096) then
      begin
        if LMultiHitCount = Length(LMultiHits) then
        begin
          SetLength(LMultiHits, Max(64, LMultiHitCount * 2));
        end;
        LMultiHits[LMultiHitCount] := AWorker.FMultiHits[LI];
        Inc(LMultiHitCount);
      end;
    end;
  end;

  procedure AdmitMultiConds;
  type
    TScoredCond = record
      GivenSpan: Integer;
      CueByte: Byte;
      ValByte: Byte;
      Support: Int64;
      Score: Int64;
    end;
  var
    LList: array of TScoredCond;
    LListCount: Integer;
    LI: Integer;
    LJ: Integer;
    LK: Integer;
    LSwap: TScoredCond;
    LTrialCnt: Int64;
    LBaseSup: Int64;
    LBaseTot: Int64;
    LLinkId: Integer;
    LSlot: Integer;
    LMaxAdd: Integer;
  begin
    LList := nil;
    LListCount := 0;
    for LI := 0 to LMultiHitCount - 1 do
    begin
      if LMultiHits[LI].Support < 2 then
      begin
        Continue;
      end;
      if LDict.Forward[Integer(LMultiHits[LI].CueByte) * 256 +
        Integer(LMultiHits[LI].ValByte)] = 0 then
      begin
        Continue;
      end;
      LTrialCnt := 0;
      for LJ := 0 to LMultiTrialCount - 1 do
      begin
        if (LMultiTrials[LJ].GivenSpan = LMultiHits[LI].GivenSpan) and
          (LMultiTrials[LJ].CueByte = LMultiHits[LI].CueByte) then
        begin
          LTrialCnt := LMultiTrials[LJ].Trials;
          Break;
        end;
      end;
      if LTrialCnt < LMultiHits[LI].Support then
      begin
        LTrialCnt := LMultiHits[LI].Support;
      end;
      LBaseSup := LPairs[Integer(LMultiHits[LI].CueByte) * 256 +
        Integer(LMultiHits[LI].ValByte)];
      LBaseTot := LBytesSeen[LMultiHits[LI].CueByte];
      if (LBaseTot <= 0) or (LBaseSup <= 0) then
      begin
        Continue;
      end;
      { Shrunk Bayesian lift gate: Support / (Trials + 1) > BaseSup / BaseTot. }
      if LMultiHits[LI].Support * LBaseTot <= LBaseSup * (LTrialCnt + 1) then
      begin
        Continue;
      end;
      if LListCount = Length(LList) then
      begin
        SetLength(LList, Max(32, LListCount * 2));
      end;
      LList[LListCount].GivenSpan := LMultiHits[LI].GivenSpan;
      LList[LListCount].CueByte := LMultiHits[LI].CueByte;
      LList[LListCount].ValByte := LMultiHits[LI].ValByte;
      LList[LListCount].Support := LMultiHits[LI].Support;
      LList[LListCount].Score := (LMultiHits[LI].Support * 1000000) div
        (LTrialCnt + 1) +
        Int64(Length(AData.Evidence[LMultiHits[LI].GivenSpan].Span)) * 50000;
      Inc(LListCount);
    end;
    for LI := 0 to LListCount - 2 do
    begin
      for LJ := LI + 1 to LListCount - 1 do
      begin
        if (LList[LJ].Score > LList[LI].Score) or
          ((LList[LJ].Score = LList[LI].Score) and
          ((LList[LJ].Support > LList[LI].Support) or
          ((LList[LJ].Support = LList[LI].Support) and
          (LList[LJ].GivenSpan < LList[LI].GivenSpan)))) then
        begin
          LSwap := LList[LI];
          LList[LI] := LList[LJ];
          LList[LJ] := LSwap;
        end;
      end;
    end;
    LMaxAdd := Min(LReserveMulti, AData.Limits.MaxLinks - LReserveEnd -
      LDict.LinkCount);
    for LI := 0 to LListCount - 1 do
    begin
      if (LDict.MultiCondCount >= LMaxAdd) or
        (LDict.LinkCount >= AData.Limits.MaxLinks - LReserveEnd) then
      begin
        Break;
      end;
      LSlot := -1;
      for LJ := 0 to LDict.MultiCondCount - 1 do
      begin
        if (LDict.MultiConds[LJ].GivenSpan = LList[LI].GivenSpan) and
          (LDict.MultiConds[LJ].CueByte = LList[LI].CueByte) then
        begin
          LSlot := LDict.MultiConds[LJ].TrialSlot;
          Break;
        end;
      end;
      if LSlot < 0 then
      begin
        LSlot := LDict.Conditions;
        Inc(LDict.Conditions);
      end;
      LLinkId := LDict.LinkCount;
      Inc(LDict.LinkCount);
      AData.LinkEvidence[LLinkId].Cue :=
        AData.Evidence[LDict.Unigrams[LList[LI].CueByte]].Span;
      AData.LinkEvidence[LLinkId].Value :=
        AData.Evidence[LDict.Unigrams[LList[LI].ValByte]].Span;
      AData.LinkEvidence[LLinkId].Given :=
        AData.Evidence[LList[LI].GivenSpan].Span;
      LDict.Condition[LLinkId] := LSlot;
      SetLength(LDict.MultiConds, LDict.MultiCondCount + 1);
      LDict.MultiConds[LDict.MultiCondCount].GivenSpan := LList[LI].GivenSpan;
      LDict.MultiConds[LDict.MultiCondCount].CueByte := LList[LI].CueByte;
      LDict.MultiConds[LDict.MultiCondCount].ValByte := LList[LI].ValByte;
      LDict.MultiConds[LDict.MultiCondCount].LinkId := LLinkId;
      LDict.MultiConds[LDict.MultiCondCount].TrialSlot := LSlot;
      Inc(LDict.MultiCondCount);
      LDict.MultiGivenMask[LList[LI].GivenSpan] := 1;
      { Admit sibling outcomes of the same (GivenSpan, CueByte) so the
        conditional distribution sums to 1.0 for unbiased collision scoring. }
      for LJ := 0 to LMultiHitCount - 1 do
      begin
        if (LDict.MultiCondCount >= LMaxAdd) or
          (LDict.LinkCount >= AData.Limits.MaxLinks - LReserveEnd) then
        begin
          Break;
        end;
        if (LMultiHits[LJ].GivenSpan <> LList[LI].GivenSpan) or
          (LMultiHits[LJ].CueByte <> LList[LI].CueByte) or
          (LMultiHits[LJ].ValByte = LList[LI].ValByte) or
          (LMultiHits[LJ].Support < 1) then
        begin
          Continue;
        end;
        if LDict.Forward[Integer(LMultiHits[LJ].CueByte) * 256 +
          Integer(LMultiHits[LJ].ValByte)] = 0 then
        begin
          Continue;
        end;
        LLinkId := -1;
        for LK := 0 to LDict.MultiCondCount - 1 do
        begin
          if (LDict.MultiConds[LK].GivenSpan = LMultiHits[LJ].GivenSpan) and
            (LDict.MultiConds[LK].CueByte = LMultiHits[LJ].CueByte) and
            (LDict.MultiConds[LK].ValByte = LMultiHits[LJ].ValByte) then
          begin
            LLinkId := LK;
            Break;
          end;
        end;
        if LLinkId >= 0 then
        begin
          Continue;
        end;
        LLinkId := LDict.LinkCount;
        Inc(LDict.LinkCount);
        AData.LinkEvidence[LLinkId].Cue :=
          AData.Evidence[LDict.Unigrams[LMultiHits[LJ].CueByte]].Span;
        AData.LinkEvidence[LLinkId].Value :=
          AData.Evidence[LDict.Unigrams[LMultiHits[LJ].ValByte]].Span;
        AData.LinkEvidence[LLinkId].Given :=
          AData.Evidence[LMultiHits[LJ].GivenSpan].Span;
        LDict.Condition[LLinkId] := LSlot;
        SetLength(LDict.MultiConds, LDict.MultiCondCount + 1);
        LDict.MultiConds[LDict.MultiCondCount].GivenSpan :=
          LMultiHits[LJ].GivenSpan;
        LDict.MultiConds[LDict.MultiCondCount].CueByte :=
          LMultiHits[LJ].CueByte;
        LDict.MultiConds[LDict.MultiCondCount].ValByte :=
          LMultiHits[LJ].ValByte;
        LDict.MultiConds[LDict.MultiCondCount].LinkId := LLinkId;
        LDict.MultiConds[LDict.MultiCondCount].TrialSlot := LSlot;
        Inc(LDict.MultiCondCount);
      end;
    end;
    FillChar(LDict.MultiCueMask, SizeOf(LDict.MultiCueMask), 0);
    for LI := 0 to LDict.MultiCondCount - 1 do
    begin
      LDict.MultiCueMask[LDict.MultiConds[LI].CueByte] := True;
    end;
  end;

  function Prepare(const AWorker: TWorker; const APass: TWorkerPass): Boolean;
  var
    LPart: TPart;
    LParts: Integer;
    LRemain: Int64;
    LCount: Integer;
    LAt: Integer;
    LLeft: Integer;
    LRight: Integer;
  begin
    LParts := 0;
    LCount := CBlockSize;
    LAt := 0;
    AWorker.FPass := APass;
    AWorker.FWidth := AData.Limits.MaxSpan;
    AWorker.FDistance := Min(2, AData.Limits.MaxDistance);
    AWorker.FMultiDistance := Min(64, AData.Limits.MaxDistance);
    AWorker.FTrace := AData.Limits.MaxProvenance;
    AWorker.FStride := LStride;
    SetLength(AWorker.FBytes, CBlockSize + DefaultMaximumSpan + 1 + LMaxLeft);
    while (LSource < Length(ASources)) and (LCount > 0) do
    begin
      if not ASources[LSource].Selected or (AData.SourceLengths[LSource] = 0) then
      begin
        Inc(LSource);
        Continue;
      end;
      LRemain := AData.SourceLengths[LSource] - LOffset;
      LLeft := Min(LOffset, Int64(LMaxLeft));
      LPart.Source := LSource;
      LPart.Offset := LOffset;
      LPart.SourceLength := AData.SourceLengths[LSource];
      LPart.Start := LAt + LLeft;
      LPart.Count := Min(Int64(LCount), LRemain);
      LPart.Last := LPart.Count = LRemain;
      LRight := Min(LRemain - LPart.Count, Int64(DefaultMaximumSpan + 1));
      LPart.Right := LRight;
      if (LSource < Length(FSlices)) and FSlices[LSource].Registered then
      begin
        if not FSlices[LSource].UseTape then
        begin
          ASources[LSource].Stream.Position :=
            FSlices[LSource].StreamStart + LOffset - LLeft;
          ASources[LSource].Stream.ReadBuffer(AWorker.FBytes[LAt],
            LLeft + LPart.Count + LRight);
        end
        else
        begin
          FInput.Position := FSlices[LSource].TapeOffset + LOffset - LLeft;
          FInput.ReadBuffer(AWorker.FBytes[LAt],
            LLeft + LPart.Count + LRight);
        end;
      end
      else
      begin
        FInput.Position := LBase + LOffset - LLeft;
        FInput.ReadBuffer(AWorker.FBytes[LAt], LLeft + LPart.Count + LRight);
      end;
      if LParts = Length(AWorker.FParts) then
      begin
        SetLength(AWorker.FParts, Max(8, LParts * 2));
      end;
      AWorker.FParts[LParts] := LPart;
      Inc(LParts);
      Inc(LAt, LPart.Count + LLeft);
      Inc(LOffset, LPart.Count);
      Dec(LCount, LPart.Count);
      if LPart.Last then
      begin
        Inc(LBase, LOffset);
        Inc(LSource);
        LOffset := 0;
      end;
    end;
    SetLength(AWorker.FParts, LParts);
    Result := LParts > 0;
  end;

  procedure Store(const AWorker: TWorker);
  var
    I: Integer;
    LNew: Integer;
  begin
    for I := 0 to 255 do
    begin
      Inc(LBytesSeen[I], AWorker.FBytesSeen[I]);
    end;
    for I := 0 to CChannels - 1 do
    begin
      Inc(LPairs[I], AWorker.FPairs[I]);
    end;
    for I := 0 to 255 do
    begin
      Inc(LEndCounts[I], AWorker.FEnds[I]);
    end;
    for I := 0 to High(AWorker.FEndWords) do
    begin
      AddEndSpan(AWorker.FEndWords[I]);
    end;
    for I := 0 to High(AWorker.FSkips) do
    begin
      if (AWorker.FSkips[I].Key <> 0) and (AWorker.FSkips[I].Mass > 0) then
      begin
        AddSkip(LSkips, Byte(((AWorker.FSkips[I].Key - 1) shr 16) and $FF),
          Byte(((AWorker.FSkips[I].Key - 1) shr 8) and $FF),
          Byte((AWorker.FSkips[I].Key - 1) and $FF), AWorker.FSkips[I].Mass);
      end;
    end;
    if Length(AWorker.FWords) > 0 then
    begin
      LNew := Length(LRuns);
      SetLength(LRuns, LNew + 1);
      LRuns[LNew].Position := LDisk.Position;
      LRuns[LNew].Left := Length(AWorker.FWords);
      LDisk.WriteBuffer(AWorker.FWords[0], LRuns[LNew].Left * SizeOf(TWordKey));
    end;
  end;

  procedure MergeTrace(var AList: TSourceContributions; const AWorker: TWorker;
    const AId: Integer; var ACount: Int64);
  var
    I: Integer;
    LStart: Integer;
    LKeep: Integer;
  begin
    LStart := Length(AList);
    LKeep := Min(Length(AWorker.FTraceData[AId]), AData.Limits.MaxProvenance - LStart);
    if LKeep > 0 then
    begin
      SetLength(AList, LStart + LKeep);
      for I := 0 to LKeep - 1 do
      begin
        AList[LStart + I].SourceIndex := AWorker.FTraceData[AId][I].Source;
        AList[LStart + I].Offset := AWorker.FTraceData[AId][I].Offset;
        AList[LStart + I].OccurrenceOrdinal := ACount + I;
      end;
    end;
    Inc(AData.DroppedProvenance, AWorker.FCount[AId] - LKeep);
    Inc(ACount, AWorker.FCount[AId]);
  end;

  procedure Merge(const AWorker: TWorker);
  var
    I: Integer;
  begin
    Inc(AData.InternalStops, AWorker.FBoundaries);
    Inc(AData.SpanObservations, AWorker.FSpanTrials);
    Inc(AData.PairObservations, AWorker.FLocalTrials);
    Inc(AData.JointObservations, AWorker.FJointTrials);
    for I := 0 to LDict.SpanCount - 1 do
    begin
      MergeTrace(AData.Evidence[I].Contributions, AWorker, I, AData.Evidence[I].Count);
      Inc(AData.Evidence[I].EofCount, AWorker.FSpanEof[I]);
      Inc(AData.Evidence[I].PrunedOutFlux, AWorker.FSpanPrunedOut[I]);
      Inc(AData.Evidence[I].HeuristicLeakFlux, AWorker.FSpanHeuristicLeak[I]);
      Inc(AData.Evidence[I].StartContCount, AWorker.FSpanStartCont[I]);
      AData.Evidence[I].NegSpace := MergeNegativeSpace(
        AData.Evidence[I].NegSpace, AWorker.FSpanNegSpace[I]);
    end;
    for I := 0 to LDict.LinkCount - 1 do
    begin
      MergeTrace(AData.LinkEvidence[I].Contributions, AWorker, LDict.SpanCount + I,
        AData.LinkEvidence[I].Support);
      Inc(AData.LinkEvidence[I].Stops, AWorker.FStops[I]);
    end;
    for I := 0 to High(LTrials) do
    begin
      Inc(LTrials[I], AWorker.FHistory[I]);
    end;
  end;

  procedure RunPass(const APass: TWorkerPass);
  var
    LBatch: array of TWorker;
    LCount: Integer;
    I: Integer;
    LJob: TWorker;
  begin
    LSource := 0;
    LOffset := 0;
    LBase := 0;
    SetLength(LBatch, AData.Limits.Workers);
    while LSource < Length(ASources) do
    begin
      LCount := 0;
      try
        while (LCount < Length(LBatch)) and (LSource < Length(ASources)) do
        begin
          LJob := TWorker.Create(True);
          LBatch[LCount] := LJob;
          Inc(LCount);
          if not Prepare(LJob, APass) then
          begin
            Dec(LCount);
            FreeAndNil(LBatch[LCount]);
            Break;
          end;
          if APass in [wpMultiCond, wpCount] then
          begin
            LJob.FDict := @LDict;
          end;
          LJob.Start;
        end;
        AData.WorkersUsed := Max(AData.WorkersUsed, LCount);
        for I := 0 to LCount - 1 do
        begin
          LJob := LBatch[I];
          LJob.WaitFor;
          if Assigned(LJob.FatalException) then
          begin
            if LJob.FatalException is EOutOfMemory then
            begin
              raise EOutOfMemory.Create(Exception(LJob.FatalException).Message);
            end;
            if LJob.FatalException is Exception then
            begin
              raise EInOutError.Create('Corpus worker failed: ' +
                Exception(LJob.FatalException).Message);
            end;
            raise EInOutError.Create('Corpus worker failed: ' +
              LJob.FatalException.ClassName);
          end;
          case APass of
            wpDiscover:
              Store(LJob);
            wpMultiCond:
              MergeMultiConds(LJob);
            wpCount:
              Merge(LJob);
          end;
        end;
      finally
        for I := 0 to LCount - 1 do
        begin
          LBatch[I].Free;
        end;
      end;
    end;
  end;

begin
  LDict := Default(TDictionary);
  AData.Evidence := nil;
  AData.LinkEvidence := nil;
  AData.DroppedProvenance := 0;
  AData.PairObservations := 0;
  AData.JointObservations := 0;
  AData.SpanObservations := 0;
  AData.Adaptive := True;
  LStride := Max(Int64(1), Min(Int64(128), (AData.SelectedBytes + 262143) div 262144));
  LMaxLeft := Max(2, Min(64, Max(AData.Limits.MaxSpan, AData.Limits.MaxDistance)));
  SetLength(LBytesSeen, 256);
  SetLength(LPairs, CChannels);
  SetLength(LEndCounts, 256);
  LEndSpans := nil;
  LEndSpanHash := nil;
  LSkips := nil;
  LMultiHits := nil;
  LMultiHitCount := 0;
  LMultiTrials := nil;
  LMultiTrialCount := 0;
  LReserveEnd := 0;
  LReserveMulti := 0;
  try
    LDisk := ScratchFile;
    try
      RunPass(wpDiscover);
      AData.EvidenceBytes := LDisk.Size;
      if AData.Limits.RankedEndSpans and (Length(LEndSpans) > 1) then
      begin
        SortEndSpans(0, High(LEndSpans));
        if Length(LEndSpans) > 512 then
        begin
          SetLength(LEndSpans, 512);
        end;
        LEndSpanHash := nil;
      end;
      BuildDictionary(AData, LDict, LBytesSeen, LPairs, LEndCounts,
        LEndSpans, LSkips, LStride, LDisk, LRuns, LReserveEnd, LReserveMulti);
    finally
      LDisk.Free;
    end;
    LRuns := nil;
    if LReserveMulti > 0 then
    begin
      RunPass(wpMultiCond);
      AdmitMultiConds;
    end;
    FinishEndLinks(AData, LDict, LEndCounts, LEndSpans);
    SetLength(LTrials, LDict.Conditions);
    RunPass(wpCount);
  finally
    for LIndex := 0 to High(ASources) do
    begin
      if ASources[LIndex].Selected and (ASources[LIndex].Stream <> nil) and
        (LIndex < Length(FSlices)) and FSlices[LIndex].Registered and
        (not FSlices[LIndex].UseTape) then
      begin
        ASources[LIndex].Stream.Position :=
          FSlices[LIndex].StreamStart + AData.SourceLengths[LIndex];
      end;
    end;
  end;
  AData.PrunedEvidence := AData.SpanObservations;
  for LIndex := 0 to High(AData.Evidence) do
  begin
    Dec(AData.PrunedEvidence, AData.Evidence[LIndex].Count);
    if AData.Evidence[LIndex].MaxSingleLeakTail >
      AData.Evidence[LIndex].PrunedOutFlux then
    begin
      AData.Evidence[LIndex].MaxSingleLeakTail :=
        AData.Evidence[LIndex].PrunedOutFlux;
    end
    else if (AData.Evidence[LIndex].PrunedOutFlux > 0) and
      (AData.Evidence[LIndex].MaxSingleLeakTail = 0) then
    begin
      AData.Evidence[LIndex].MaxSingleLeakTail := 1;
    end;
  end;
  AData.PrunedLinks := AData.PairObservations + AData.JointObservations;
  for LIndex := 0 to High(AData.LinkEvidence) do
  begin
    Dec(AData.PrunedLinks, AData.LinkEvidence[LIndex].Support);
    if (LIndex < LDict.LocalCount) or (LIndex >= LDict.EndStart) then
    begin
      AData.LinkEvidence[LIndex].Trials := AData.Evidence[LDict.Condition[LIndex]].Count;
    end
    else
    begin
      AData.LinkEvidence[LIndex].Trials := LTrials[LDict.Condition[LIndex]];
    end;
  end;
end;

end.
