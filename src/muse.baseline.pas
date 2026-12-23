(*
Copyright (c) 2026 mr-highball
SPDX-License-Identifier: LicenseRef-Muse-NC-1.0
Muse - noncommercial research and use with attribution.
Commercial use requires written permission. See LICENSE and NOTICE.md.
*)
unit muse.baseline;

{$mode delphi}
{$H+}

interface

uses
  SysUtils;

const
  BaselineRevision = 'muse.local-sequence-baseline.v2';
  MaximumBaselineSamples = 256;
  MaximumBaselineBytes = 65536;
  MaximumBaselinePrefixBytes = 4095;
  MaximumBaselineOrder = 16;

type
  TMuseByteSample = TBytes;
  TMuseByteSamples = array of TMuseByteSample;

  TBaselineStatus = (bsInvalidRequest, bsModelRejected, bsNoEvidence, bsSearchLimit,
    bsContradiction, bsAdapterError, bsComplete);

  TBaselineRequest = record
    FixtureId: String;
    ModelRevision: String;
    Training: TMuseByteSamples;
    VisiblePrefix: TBytes;
    Order: Integer;
    Seed: Cardinal;
    MaxBacktracks: Integer;
  end;

  TBaselineReceipt = record
    Revision: String;
    FixtureId: String;
    ModelRevision: String;
    TrainingDigest: String;
    PromptDigest: String;
    Status: TBaselineStatus;
    Seed: Cardinal;
    Order: Integer;
    MaxBacktracks: Integer;
    TrainingSampleCount: Integer;
    TrainingObservationCount: Integer;
    VocabularySize: Integer;
    StateCount: Integer;
    DecisionCount: Integer;
    BackoffLength: Integer;
    MatchedObservationCount: Integer;
    SelectedSupport: Integer;
    BestSupport: Integer;
    BestTied: Boolean;
    VisiblePrefix: TBytes;
    Output: TBytes;
    BestOutput: TBytes;
    CompletionReason: String;
    ElapsedMilliseconds: QWord;
  end;

function RunLocalBaseline(const ARequest: TBaselineRequest): TBaselineReceipt;
function ShuffleSampleOutcomes(const ASamples: TMuseByteSamples;
  const AOrder: Integer; const ASeed: Cardinal): TMuseByteSamples;
function BaselineBytesDigest(const ABytes: TBytes): String;
function BaselineSamplesDigest(const ASamples: TMuseByteSamples): String;
function EncodeBaselineReceipt(const AReceipt: TBaselineReceipt;
  const AIncludeTiming: Boolean = False): String;

implementation

uses
  muse.internal.baseline;

procedure DigestByte(var AFirst, ASecond: Cardinal; const AValue: Byte);
begin
  AFirst := Cardinal((QWord(AFirst xor AValue) * 16777619) and $FFFFFFFF);
  ASecond := Cardinal((QWord(ASecond xor (AValue + 1)) * 2246822519) and $FFFFFFFF);
end;

procedure DigestLength(var AFirst, ASecond: Cardinal; const AValue: Integer);
var
  LShift: Integer;
begin
  for LShift := 0 to 3 do
  begin
    DigestByte(AFirst, ASecond, Byte(Cardinal(AValue) shr (LShift * 8)));
  end;
end;

function DigestText(const AFirst, ASecond: Cardinal): String;
begin
  Result := IntToHex(AFirst, 8) + IntToHex(ASecond, 8);
end;

function BaselineBytesDigest(const ABytes: TBytes): String;
var
  LFirst: Cardinal;
  LIndex: Integer;
  LSecond: Cardinal;
begin
  LFirst := 2166136261;
  LSecond := 3266489917;
  DigestLength(LFirst, LSecond, Length(ABytes));
  for LIndex := 0 to High(ABytes) do
  begin
    DigestByte(LFirst, LSecond, ABytes[LIndex]);
  end;
  Result := DigestText(LFirst, LSecond);
end;

function BaselineSamplesDigest(const ASamples: TMuseByteSamples): String;
var
  LFirst: Cardinal;
  LSampleIndex: Integer;
  LSecond: Cardinal;
  LTokenIndex: Integer;
begin
  LFirst := 2166136261;
  LSecond := 3266489917;
  DigestLength(LFirst, LSecond, Length(ASamples));
  for LSampleIndex := 0 to High(ASamples) do
  begin
    DigestLength(LFirst, LSecond, Length(ASamples[LSampleIndex]));
    for LTokenIndex := 0 to High(ASamples[LSampleIndex]) do
    begin
      DigestByte(LFirst, LSecond, ASamples[LSampleIndex][LTokenIndex]);
    end;
  end;
  Result := DigestText(LFirst, LSecond);
end;

function CopySamples(const ASamples: TMuseByteSamples): TMuseByteSamples;
var
  LSampleIndex: Integer;
  LTokenIndex: Integer;
begin
  Result := nil;
  SetLength(Result, Length(ASamples));
  for LSampleIndex := 0 to High(ASamples) do
  begin
    SetLength(Result[LSampleIndex], Length(ASamples[LSampleIndex]));
    for LTokenIndex := 0 to High(ASamples[LSampleIndex]) do
    begin
      Result[LSampleIndex][LTokenIndex] := ASamples[LSampleIndex][LTokenIndex];
    end;
  end;
end;

function SameOutcomeContext(const ALeft, ARight: TBytes;
  const AOrder: Integer): Boolean;
var
  LContextLength: Integer;
  LIndex: Integer;
  LRightContextLength: Integer;
begin
  LContextLength := AOrder - 1;
  if LContextLength > Length(ALeft) - 1 then
  begin
    LContextLength := Length(ALeft) - 1;
  end;
  LRightContextLength := AOrder - 1;
  if LRightContextLength > Length(ARight) - 1 then
  begin
    LRightContextLength := Length(ARight) - 1;
  end;
  if LContextLength <> LRightContextLength then
  begin
    Exit(False);
  end;
  for LIndex := 0 to LContextLength - 1 do
  begin
    if ALeft[Length(ALeft) - LContextLength + LIndex - 1] <>
        ARight[Length(ARight) - LContextLength + LIndex - 1] then
    begin
      Exit(False);
    end;
  end;
  Result := True;
end;

function NextRandom(var AState: Cardinal): Cardinal;
begin
  if AState = 0 then
  begin
    AState := $9E3779B9;
  end;
  AState := AState xor (AState shl 13);
  AState := AState xor (AState shr 17);
  AState := AState xor (AState shl 5);
  Result := AState;
end;

function ShuffleSampleOutcomes(const ASamples: TMuseByteSamples;
  const AOrder: Integer; const ASeed: Cardinal): TMuseByteSamples;
var
  LGroup: array of Integer;
  LGroupIndex: Integer;
  LIndex: Integer;
  LOther: Integer;
  LRandom: Cardinal;
  LSelected: Integer;
  LState: Cardinal;
  LTemporary: Byte;
  LVisited: array of Boolean;
begin
  if AOrder < 1 then
  begin
    raise EArgumentException.Create('Baseline shuffle order must be positive');
  end;
  Result := CopySamples(ASamples);
  SetLength(LVisited, Length(Result));
  LState := ASeed;
  for LIndex := 0 to High(Result) do
  begin
    if Length(Result[LIndex]) = 0 then
    begin
      raise EArgumentException.Create('Baseline shuffle samples cannot be empty');
    end;
    if LVisited[LIndex] then
    begin
      Continue;
    end;
    LGroup := nil;
    for LOther := LIndex to High(Result) do
    begin
      if not LVisited[LOther] and
          SameOutcomeContext(Result[LIndex], Result[LOther], AOrder) then
      begin
        LGroupIndex := Length(LGroup);
        SetLength(LGroup, LGroupIndex + 1);
        LGroup[LGroupIndex] := LOther;
        LVisited[LOther] := True;
      end;
    end;
    for LGroupIndex := High(LGroup) downto 1 do
    begin
      LRandom := NextRandom(LState);
      LSelected := LRandom mod Cardinal(LGroupIndex + 1);
      LTemporary := Result[LGroup[LGroupIndex]][High(Result[LGroup[LGroupIndex]])];
      Result[LGroup[LGroupIndex]][High(Result[LGroup[LGroupIndex]])] :=
        Result[LGroup[LSelected]][High(Result[LGroup[LSelected]])];
      Result[LGroup[LSelected]][High(Result[LGroup[LSelected]])] := LTemporary;
    end;
  end;
end;

function ValidateRequest(const ARequest: TBaselineRequest;
  out AObservationCount: Integer; out AMessage: String): Boolean;
var
  LSampleIndex: Integer;
begin
  Result := False;
  AObservationCount := 0;
  AMessage := '';
  if (ARequest.FixtureId = '') or (ARequest.ModelRevision = '') then
  begin
    AMessage := 'Fixture and model revisions are required';
    Exit;
  end;
  if (Length(ARequest.Training) = 0) or
      (Length(ARequest.Training) > MaximumBaselineSamples) then
  begin
    AMessage := 'Training sample count is outside the baseline limit';
    Exit;
  end;
  if (Length(ARequest.VisiblePrefix) = 0) or
      (Length(ARequest.VisiblePrefix) > MaximumBaselinePrefixBytes) then
  begin
    AMessage := 'Visible prefix length is outside the baseline limit';
    Exit;
  end;
  if (ARequest.Order < 1) or (ARequest.Order > MaximumBaselineOrder) then
  begin
    AMessage := 'Sequence order is outside the baseline limit';
    Exit;
  end;
  if ARequest.MaxBacktracks < 0 then
  begin
    AMessage := 'Backtrack limit cannot be negative';
    Exit;
  end;
  for LSampleIndex := 0 to High(ARequest.Training) do
  begin
    if Length(ARequest.Training[LSampleIndex]) = 0 then
    begin
      AMessage := 'Baseline training samples cannot be empty';
      Exit;
    end;
    if AObservationCount > MaximumBaselineBytes -
        Length(ARequest.Training[LSampleIndex]) then
    begin
      AMessage := 'Training observations exceed the baseline limit';
      Exit;
    end;
    Inc(AObservationCount, Length(ARequest.Training[LSampleIndex]));
  end;
  Result := True;
end;

function ReasonForStatus(const AStatus: TBaselineStatus): String;
begin
  case AStatus of
    bsInvalidRequest: Result := 'invalid-request';
    bsModelRejected: Result := 'model-rejected';
    bsNoEvidence: Result := 'no-evidence';
    bsSearchLimit: Result := 'search-limit';
    bsContradiction: Result := 'contradiction';
    bsAdapterError: Result := 'adapter-error';
    bsComplete: Result := 'complete';
  end;
end;

function RunLocalBaseline(const ARequest: TBaselineRequest): TBaselineReceipt;
var
  LIndex: Integer;
  LObservationCount: Integer;
  LSolved: TBaselineReceipt;
begin
  Result := Default(TBaselineReceipt);
  Result.Revision := BaselineRevision;
  Result.FixtureId := ARequest.FixtureId;
  Result.ModelRevision := ARequest.ModelRevision;
  Result.TrainingDigest := BaselineSamplesDigest(ARequest.Training);
  Result.PromptDigest := BaselineBytesDigest(ARequest.VisiblePrefix);
  SetLength(Result.VisiblePrefix, Length(ARequest.VisiblePrefix));
  for LIndex := 0 to High(ARequest.VisiblePrefix) do
  begin
    Result.VisiblePrefix[LIndex] := ARequest.VisiblePrefix[LIndex];
  end;
  Result.Seed := ARequest.Seed;
  Result.Order := ARequest.Order;
  Result.MaxBacktracks := ARequest.MaxBacktracks;
  Result.TrainingSampleCount := Length(ARequest.Training);
  Result.Status := bsInvalidRequest;
  if not ValidateRequest(ARequest, LObservationCount,
      Result.CompletionReason) then
  begin
    Exit;
  end;
  try
    LSolved := SolveLocalBaseline(ARequest, LObservationCount);
  except
    on LException: EOutOfMemory do
    begin
      raise;
    end;
    on LException: EExternal do
    begin
      raise;
    end;
    on LException: Exception do
    begin
      Result.Status := bsAdapterError;
      Result.CompletionReason := LException.Message;
      Exit;
    end;
  end;
  Result.Status := LSolved.Status;
  Result.TrainingObservationCount := LSolved.TrainingObservationCount;
  Result.VocabularySize := LSolved.VocabularySize;
  Result.StateCount := LSolved.StateCount;
  Result.DecisionCount := LSolved.DecisionCount;
  Result.BackoffLength := LSolved.BackoffLength;
  Result.MatchedObservationCount := LSolved.MatchedObservationCount;
  Result.SelectedSupport := LSolved.SelectedSupport;
  Result.BestSupport := LSolved.BestSupport;
  Result.BestTied := LSolved.BestTied;
  Result.Output := LSolved.Output;
  Result.BestOutput := LSolved.BestOutput;
  Result.CompletionReason := LSolved.CompletionReason;
  Result.ElapsedMilliseconds := LSolved.ElapsedMilliseconds;
end;

function HexBytes(const ABytes: TBytes): String;
var
  LIndex: Integer;
begin
  Result := '';
  for LIndex := 0 to High(ABytes) do
  begin
    Result := Result + IntToHex(ABytes[LIndex], 2);
  end;
end;

function EscapeReceiptText(const AText: String): String;
var
  LByte: Byte;
  LIndex: Integer;
begin
  Result := '';
  for LIndex := 1 to Length(AText) do
  begin
    LByte := Ord(AText[LIndex]);
    if (LByte >= 32) and (LByte <= 126) and
        not (AText[LIndex] in ['%', '=', #92]) then
    begin
      Result := Result + AText[LIndex];
    end
    else
    begin
      Result := Result + '%' + IntToHex(LByte, 2);
    end;
  end;
end;

function EncodeBaselineReceipt(const AReceipt: TBaselineReceipt;
  const AIncludeTiming: Boolean): String;
begin
  Result :=
    'revision=' + EscapeReceiptText(AReceipt.Revision) + #10 +
    'fixture=' + EscapeReceiptText(AReceipt.FixtureId) + #10 +
    'model=' + EscapeReceiptText(AReceipt.ModelRevision) + #10 +
    'training-digest=' + AReceipt.TrainingDigest + #10 +
    'prompt-digest=' + AReceipt.PromptDigest + #10 +
    'status=' + ReasonForStatus(AReceipt.Status) + #10 +
    'seed=' + UIntToStr(AReceipt.Seed) + #10 +
    'order=' + IntToStr(AReceipt.Order) + #10 +
    'max-backtracks=' + IntToStr(AReceipt.MaxBacktracks) + #10 +
    'samples=' + IntToStr(AReceipt.TrainingSampleCount) + #10 +
    'observations=' + IntToStr(AReceipt.TrainingObservationCount) + #10 +
    'vocabulary=' + IntToStr(AReceipt.VocabularySize) + #10 +
    'states=' + IntToStr(AReceipt.StateCount) + #10 +
    'decisions=' + IntToStr(AReceipt.DecisionCount) + #10 +
    'backoff-length=' + IntToStr(AReceipt.BackoffLength) + #10 +
    'matched-observations=' + IntToStr(AReceipt.MatchedObservationCount) + #10 +
    'selected-support=' + IntToStr(AReceipt.SelectedSupport) + #10 +
    'best-support=' + IntToStr(AReceipt.BestSupport) + #10 +
    'best-tied=' + IntToStr(Ord(AReceipt.BestTied)) + #10 +
    'visible=' + HexBytes(AReceipt.VisiblePrefix) + #10 +
    'output=' + HexBytes(AReceipt.Output) + #10 +
    'best-output=' + HexBytes(AReceipt.BestOutput) + #10 +
    'reason=' + EscapeReceiptText(AReceipt.CompletionReason) + #10;
  if AIncludeTiming then
  begin
    Result := Result + 'elapsed-ms=' + UIntToStr(AReceipt.ElapsedMilliseconds) +
      #10;
  end;
end;

end.
