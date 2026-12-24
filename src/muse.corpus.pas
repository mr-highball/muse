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
  { Replay borrowed streams exactly once under adaptive admission. Short
    selections never touch disk. Excluded bytes never enter this tape. }
  TCorpus = class
  private
    FInput: TStream;
  public
    constructor Create;
    destructor Destroy; override;
    procedure Append(const ABuffer; const ACount: Integer);
    procedure Recount(var AData: TLearningResult; const ASources: array of TLearningSource);
  end;

implementation

uses
  SysUtils,
  Math,
  muse.lifecycle.lock,
  {$IFDEF MSWINDOWS}
  Windows;
  {$ELSE}
  BaseUnix;
  {$ENDIF}

const
  CBlockSize = 1048576;
  CReplayMemory = 131072;
  CRunPage = 64;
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
  end;
  TCandidates = array of TCandidate;
  TRun = record
    Position: Int64;
    Left: Integer;
    Cursor: Integer;
    Available: Integer;
    Cache: array[0..CRunPage - 1] of TWordKey;
  end;
  TRuns = array of TRun;
  TPart = record
    Start: Integer;
    Count: Integer;
    Source: Integer;
    Offset: Int64;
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
    SpanCount: Integer;
    LocalCount: Integer;
    EndStart: Integer;
    LinkCount: Integer;
    Conditions: Integer;
    Distance: Integer;
    Width: Integer;
    GivenHeads: TIds;
    GivenNext: TIds;
    GivenBytes: TBytes;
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
    FTrace: Integer;
    FDict: PDictionary;
    FWords: TWordList;
    FBytesSeen: TCounts;
    FPairs: TCounts;
    FEnds: TCounts;
    FSkips: TSkipTable;
    FCount: TCounts;
    FStops: TCounts;
    FHistory: TCounts;
    FTraceData: array of TSamples;
    FBoundaries: Int64;
    FSpanTrials: Int64;
    FLocalTrials: Int64;
    FJointTrials: Int64;
    procedure Discover;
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
begin
  SetLength(FBytesSeen, 256);
  SetLength(FPairs, CChannels);
  SetLength(FEnds, 256);
  FSkips := nil;
  LCount := 0;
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
end;

function Stronger(const A, B: TCandidate): Boolean; inline;
begin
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
procedure FoldRuns(const AFile: TStream; var ARuns: TRuns; var AHeap: TCandidates);
var
  LIds: TIds;
  LCount: Integer;
  LLast: TWordKey;
  LPrefix: array[0..DefaultMaximumSpan] of Int64;
  LKey: TWordKey;
  LIndex: Integer;
  LCommon: Integer;
  LNext: Integer;
  I: Integer;

  procedure ReadPage(var ARun: TRun);
  begin
    ARun.Available := Min(CRunPage, ARun.Left);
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
      LCandidate.Mass := LPrefix[LWidth];
      Offer(AHeap, LCandidate);
      LPrefix[LWidth] := 0;
    end;
  end;

begin
  LCount := Length(ARuns);
  SetLength(LIds, LCount);
  for I := 0 to LCount - 1 do
  begin
    LIds[I] := I;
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
  const AByteCounts, APairs, AEndCounts: TCounts; const ASkips: TSkipTable;
  const AStride: Integer; const AFile: TStream; var ARuns: TRuns);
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

  function NewEndLink(const ACue: Integer): Integer;
  begin
    Result := ADict.LinkCount;
    Inc(ADict.LinkCount);
    AData.LinkEvidence[Result].Cue := AData.Evidence[ACue].Span;
    AData.LinkEvidence[Result].Value := '';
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
    frequent multi-byte spans compete on equal mass footing with bigrams. }
  LMultiHeap := nil;
  if ADict.Width >= 3 then
  begin
    SetLength(LMultiHeap, Max(LMax, LBudget));
    FoldRuns(AFile, ARuns, LMultiHeap);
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
    Offer(LHeap, LItem);
  end;
  OrderHeap(LHeap);
  { Combine bigrams and stride-scaled 3..MaxSpan candidates into one unified
    mass-ranked order (shorter prefixes first on tie). }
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
    LUnified[LUnifiedCount].Mass := LItem.Mass * Int64(Max(1, AStride));
    Inc(LUnifiedCount);
  end;
  if LUnifiedCount > 1 then
  begin
    SortCandidates(0, LUnifiedCount - 1);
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
  LLocalBudget := LBudget;
  if (ADict.Distance > 0) and (LSkipCount > 0) then
  begin
    Dec(LLocalBudget, LBudget div 8);
  end;
  LDeferred := nil;
  LDeferredCount := 0;
  { Pass A (Spans): admit 2..MaxSpan spans strictly in unified mass order so
    high-frequency multi-byte spans are never evicted by count-1 bigrams. }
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
      for J := 1 to LItem.Key.Width - 2 do
      begin
        if LParent < 0 then
        begin
          Break;
        end;
        LParent := ADict.Child(LParent, LItem.Key.Bytes[J]);
      end;
      LByte := LItem.Key.Bytes[LItem.Key.Width - 1];
      if (LParent < 0) or (ADict.Unigrams[LByte] < 0) or
        (ADict.Child(LParent, LByte) >= 0) then
      begin
        Continue;
      end;
      SetString(LText, PAnsiChar(@LItem.Key.Bytes[0]), LItem.Key.Width);
      Insert(LParent, LByte, LText);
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
  LCount := Min(LSkipCount, LBudget - LLocalBudget);
  for I := 0 to LDeferredCount - 1 do
  begin
    if ADict.LinkCount >= LBudget - LCount then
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
      if ADict.LinkCount >= LBudget then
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
  { Preserve every admitted positive-length continuation before spending any
    remaining link capacity on one-byte immediate end-of-source evidence. }
  ADict.EndStart := ADict.LinkCount;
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
  SetLength(AData.Evidence, ADict.SpanCount);
  SetLength(AData.LinkEvidence, ADict.LinkCount);
end;

procedure TWorker.CountEvidence;
var
  LPart: TPart;
  I: Integer;
  J: Integer;
  LId: Integer;
  LEdge: Integer;
  LPair: Integer;
  LLast: Integer;
  LRight: Integer;
  LEnd: Integer;
  LSlot: Integer;
  LOrigin: Int64;
  LStop: Boolean;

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

  procedure RecordEdge(const AId, APosition, ASpanId: Integer); inline;
  var
    LAtEof: Boolean;
  begin
    RecordHit(FDict^.SpanCount + AId, APosition);
    LAtEof := (APosition + 1 >= LRight) and
      (LPart.Last or (APosition + 1 < LEnd));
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
  end;

begin
  SetLength(FCount, FDict^.SpanCount + FDict^.LinkCount);
  SetLength(FTraceData, Length(FCount));
  SetLength(FStops, FDict^.LinkCount);
  SetLength(FHistory, FDict^.Conditions);
  for LPart in FParts do
  begin
    LEnd := LPart.Start + LPart.Count;
    LOrigin := LPart.Offset - LPart.Start;
    LRight := LEnd + LPart.Right;
    for I := LPart.Start to LEnd - 1 do
    begin
      LLast := Min(LRight - 1, I + FWidth - 1);
      Inc(FSpanTrials, LLast - I + 1);
      Inc(FLocalTrials, Min(LRight - I - 1, Max(1, FWidth - 1)));
      LId := FDict^.Unigrams[FBytes[I]];
      if LId >= 0 then
      begin
        RecordHit(LId, I);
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
      for J := I + 2 to LLast do
      begin
        LId := FDict^.Child(LId, FBytes[J]);
        if LId < 0 then
        begin
          Break;
        end;
        RecordHit(LId, I);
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
  if Assigned(FDict) then
  begin
    CountEvidence;
  end
  else
  begin
    Discover;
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
  LSkips: TSkipTable;
  LTrials: TCounts;
  LStride: Integer;

  function Prepare(const AWorker: TWorker): Boolean;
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
    AWorker.FWidth := AData.Limits.MaxSpan;
    AWorker.FDistance := Min(2, AData.Limits.MaxDistance);
    AWorker.FTrace := AData.Limits.MaxProvenance;
    AWorker.FStride := LStride;
    SetLength(AWorker.FBytes, CBlockSize + DefaultMaximumSpan + 2);
    while (LSource < Length(ASources)) and (LCount > 0) do
    begin
      if not ASources[LSource].Selected or (AData.SourceLengths[LSource] = 0) then
      begin
        Inc(LSource);
        Continue;
      end;
      LRemain := AData.SourceLengths[LSource] - LOffset;
      LLeft := Min(LOffset, Int64(2));
      LPart.Source := LSource;
      LPart.Offset := LOffset;
      LPart.Start := LAt + LLeft;
      LPart.Count := Min(Int64(LCount), LRemain);
      LPart.Last := LPart.Count = LRemain;
      LRight := Min(LRemain - LPart.Count, Int64(DefaultMaximumSpan));
      LPart.Right := LRight;
      FInput.Position := LBase + LOffset - LLeft;
      FInput.ReadBuffer(AWorker.FBytes[LAt], LLeft + LPart.Count + LRight);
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

  procedure RunPass(const ACounting: Boolean);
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
          if not Prepare(LJob) then
          begin
            Dec(LCount);
            FreeAndNil(LBatch[LCount]);
            Break;
          end;
          if ACounting then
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
          if ACounting then
          begin
            Merge(LJob);
          end
          else
          begin
            Store(LJob);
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
  SetLength(LBytesSeen, 256);
  SetLength(LPairs, CChannels);
  SetLength(LEndCounts, 256);
  LSkips := nil;
  LDisk := ScratchFile;
  try
    RunPass(False);
    AData.EvidenceBytes := LDisk.Size;
    BuildDictionary(AData, LDict, LBytesSeen, LPairs, LEndCounts,
      LSkips, LStride, LDisk, LRuns);
  finally
    LDisk.Free;
  end;
  LRuns := nil;
  SetLength(LTrials, LDict.Conditions);
  RunPass(True);
  AData.PrunedEvidence := AData.SpanObservations;
  for LIndex := 0 to High(AData.Evidence) do
  begin
    Dec(AData.PrunedEvidence, AData.Evidence[LIndex].Count);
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
