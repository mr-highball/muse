(*
Copyright (c) 2026 mr-highball
SPDX-License-Identifier: LicenseRef-Muse-NC-1.0
Muse - noncommercial research and use with attribution.
Commercial use requires written permission. See LICENSE and NOTICE.md.
*)
program MuseReplay;

{$mode delphi}
{$H+}

uses
  Classes,
  SysUtils,
  muse.baseline,
  muse.cases,
  muse.checks;

procedure CheckSameBytes(const ALeft, ARight: TBytes;
  const AMessage: String); forward;

function ReadFileText(const APath: String): String;
var
  LStream: TFileStream;
begin
  LStream := TFileStream.Create(APath, fmOpenRead or fmShareDenyWrite);
  try
    SetLength(Result, LStream.Size);
    if Length(Result) > 0 then
    begin
      LStream.ReadBuffer(Result[1], Length(Result));
    end;
  finally
    LStream.Free;
  end;
end;

function ReadWithChunks(const ABytes: TBytes; const AChunkSize: Integer): TBytes;
var
  LBuffer: array[0..15] of Byte;
  LCount: Integer;
  LIndex: Integer;
  LStream: TBytesStream;
begin
  Result := nil;
  if (AChunkSize < 1) or (AChunkSize > SizeOf(LBuffer)) then
  begin
    raise EArgumentException.Create('Chunk size is outside the test buffer');
  end;
  SetLength(Result, Length(ABytes));
  LIndex := 0;
  LStream := TBytesStream.Create(ABytes);
  try
    repeat
      LCount := LStream.Read(LBuffer, AChunkSize);
      if LCount > 0 then
      begin
        Move(LBuffer[0], Result[LIndex], LCount);
        Inc(LIndex, LCount);
      end;
    until LCount = 0;
  finally
    LStream.Free;
  end;
end;

function ContainsBytes(const AHaystack, ANeedle: TBytes): Boolean;
var
  LIndex: Integer;
begin
  Result := False;
  if (Length(ANeedle) = 0) or (Length(ANeedle) > Length(AHaystack)) then
  begin
    Exit;
  end;
  for LIndex := 0 to Length(AHaystack) - Length(ANeedle) do
  begin
    if CompareMem(@AHaystack[LIndex], @ANeedle[0], Length(ANeedle)) then
    begin
      Exit(True);
    end;
  end;
end;

procedure WriteFileText(const APath, AText: String);
var
  LStream: TFileStream;
begin
  LStream := TFileStream.Create(APath, fmCreate or fmShareExclusive);
  try
    if Length(AText) > 0 then
    begin
      LStream.WriteBuffer(AText[1], Length(AText));
    end;
  finally
    LStream.Free;
  end;
end;

function ByteHistogram(const ASamples: TMuseByteSamples): TBytes;
var
  LIndex: Integer;
  LSample: Integer;
begin
  Result := nil;
  SetLength(Result, 256 * SizeOf(Cardinal));
  FillChar(Result[0], Length(Result), 0);
  for LSample := 0 to High(ASamples) do
  begin
    for LIndex := 0 to High(ASamples[LSample]) do
    begin
      Inc(PCardinal(@Result[ASamples[LSample][LIndex] * SizeOf(Cardinal)])^);
    end;
  end;
end;

procedure CheckSameBytes(const ALeft, ARight: TBytes; const AMessage: String);
var
  LIndex: Integer;
begin
  Check(Length(ALeft) = Length(ARight), AMessage + ': length');
  for LIndex := 0 to High(ALeft) do
  begin
    Check(ALeft[LIndex] = ARight[LIndex], AMessage + ': content');
  end;
end;

function RunAllCases: String;
var
  LCase: Integer;
  LChangedAssociations: Integer;
  LControl: TBaselineRequest;
  LControlReceipt: TBaselineReceipt;
  LExpected: Byte;
  LHistogram: TBytes;
  LSample: Integer;
  LReceipt: TBaselineReceipt;
  LReadOneReceipt: TBaselineReceipt;
  LReadTenReceipt: TBaselineReceipt;
  LReadRequest: TBaselineRequest;
  LRequest: TBaselineRequest;
  LShuffledHistogram: TBytes;
  LTrainingObservations: Integer;
  LCorrect: Integer;
begin
  Result := '';
  LCorrect := 0;
  for LCase := 0 to BaselineCaseCount - 1 do
  begin
    LRequest := BaselineCase(LCase);
    LTrainingObservations := 0;
    for LSample := 0 to High(LRequest.Training) do
    begin
      Inc(LTrainingObservations, Length(LRequest.Training[LSample]));
      Check(not ContainsBytes(LRequest.Training[LSample], LRequest.VisiblePrefix),
        'Held-out prefix occurs in the training set');
      Check(Length(LRequest.Training[LSample]) >= 3,
        'Control sample is too short for local history');
      Check((LRequest.Training[LSample][High(LRequest.Training[LSample]) - 2] =
        LRequest.Training[0][High(LRequest.Training[0]) - 2]) and
        (LRequest.Training[LSample][High(LRequest.Training[LSample]) - 1] =
        LRequest.Training[0][High(LRequest.Training[0]) - 1]),
        'Control samples do not share the same local suffix');
    end;
    CheckSameBytes(ReadWithChunks(LRequest.VisiblePrefix, 1),
      ReadWithChunks(LRequest.VisiblePrefix, 10),
      'Prompt read size changed observations');
    LReadRequest := LRequest;
    LReadRequest.VisiblePrefix := ReadWithChunks(LRequest.VisiblePrefix, 1);
    LReadOneReceipt := RunLocalBaseline(LReadRequest);
    LReadRequest.VisiblePrefix := ReadWithChunks(LRequest.VisiblePrefix, 10);
    LReadTenReceipt := RunLocalBaseline(LReadRequest);
    Check(EncodeBaselineReceipt(LReadOneReceipt) =
      EncodeBaselineReceipt(LReadTenReceipt),
      'Read size changed the baseline receipt');
    LExpected := BaselineExpectedByte(LCase);
    LHistogram := ByteHistogram(LRequest.Training);
    LReceipt := RunLocalBaseline(LRequest);
    Check(LReceipt.Status = bsComplete, 'Baseline case did not complete');
    Check(Length(LReceipt.Output) = 1, 'Baseline returned the wrong output length');
    Check(LReceipt.TrainingObservationCount = LTrainingObservations,
      'Held-out suffix reached the learner');
    Check(LReceipt.PromptDigest = BaselineBytesDigest(LRequest.VisiblePrefix),
      'Visible prompt receipt changed');

    LControl := LRequest;
    LControl.FixtureId := LControl.FixtureId + '.shuffled';
    LControl.Training := ShuffleSampleOutcomes(LRequest.Training,
      LRequest.Order, 8);
    Check(BaselineSamplesDigest(LControl.Training) <>
      BaselineSamplesDigest(LRequest.Training),
      'Shuffle did not break the association');
    LChangedAssociations := 0;
    for LSample := 0 to High(LRequest.Training) do
    begin
      if LControl.Training[LSample][High(LControl.Training[LSample])] <>
          LRequest.Training[LSample][High(LRequest.Training[LSample])] then
      begin
        Inc(LChangedAssociations);
      end;
    end;
    Check(LChangedAssociations >= 2,
      'Shuffle retained too many cue/outcome associations');
    LShuffledHistogram := ByteHistogram(LControl.Training);
    CheckSameBytes(LHistogram, LShuffledHistogram,
      'Shuffle changed byte marginals');
    LControlReceipt := RunLocalBaseline(LControl);
    Check(LControlReceipt.Status = bsComplete, 'Shuffled control did not complete');

    Inc(LCorrect, Ord(LReceipt.Output[0] = LExpected));
    WriteLn('case=', LCase, ' elapsed-ms=', LReceipt.ElapsedMilliseconds,
      ' control-ms=', LControlReceipt.ElapsedMilliseconds);
    Result := Result + EncodeBaselineReceipt(LReceipt) +
      'expected=' + IntToHex(LExpected, 2) + #10 +
      'matched=' + IntToStr(Ord(LReceipt.Output[0] = LExpected)) + #10 +
      'control-output=' + IntToHex(LControlReceipt.Output[0], 2) + #10 +
      '--' + #10;
  end;
  Result := Result + 'correct=' + IntToStr(LCorrect) + '/' +
    IntToStr(BaselineCaseCount) + #10;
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

function Request(const ATraining: array of RawByteString;
  const APrefix: RawByteString; const AOrder: Integer): TBaselineRequest;
var
  LIndex: Integer;
begin
  Result := Default(TBaselineRequest);
  Result.FixtureId := 'boundary';
  Result.ModelRevision := 'boundary.v1';
  Result.VisiblePrefix := BytesOf(APrefix);
  Result.Order := AOrder;
  Result.Seed := 42;
  Result.MaxBacktracks := 64;
  SetLength(Result.Training, Length(ATraining));
  for LIndex := 0 to High(ATraining) do
  begin
    Result.Training[LIndex] := BytesOf(ATraining[LIndex]);
  end;
end;

procedure CheckBoundaryCases;
var
  LXCount: Integer;
  LIndex: Integer;
  LReceipt: TBaselineReceipt;
  LRequest: TBaselineRequest;
  LText: String;
begin
  LReceipt := RunLocalBaseline(Request(['aQX', 'bQY'], 'aQ', 3));
  Check((LReceipt.Status = bsComplete) and (LReceipt.Output[0] = Ord('X')),
    'Short order-3 samples cannot predict');
  LReceipt := RunLocalBaseline(Request(['XabY'], 'ab', 3));
  Check((LReceipt.Status = bsComplete) and (LReceipt.Output[0] = Ord('Y')),
    'Interior short history cannot predict');
  LReceipt := RunLocalBaseline(Request(['AB'], 'A', 2));
  Check((LReceipt.Status = bsComplete) and (LReceipt.Output[0] = Ord('B')),
    'Order-2 sample cannot predict');
  LReceipt := RunLocalBaseline(Request(['XXX'], 'z', 1));
  Check((LReceipt.Status = bsComplete) and (LReceipt.Output[0] = Ord('X')) and
    (LReceipt.MatchedObservationCount = 3) and (LReceipt.BackoffLength = 0),
    'Order-1 model did not count all byte positions');
  LXCount := 0;
  for LIndex := 1 to 64 do
  begin
    LRequest := Request(['AX', 'AX', 'AX', 'AY'], 'A', 2);
    LRequest.Seed := LIndex;
    LReceipt := RunLocalBaseline(LRequest);
    Inc(LXCount, Ord(LReceipt.Output[0] = Ord('X')));
    Check((LReceipt.BestOutput[0] = Ord('X')) and
      (LReceipt.BestSupport = 3) and
      (LReceipt.MatchedObservationCount = 4),
      'Maximum-likelihood baseline statistics changed');
  end;
  Check((LXCount > 32) and (LXCount < 64),
    'Weighted WFC baseline ignored or fixed its empirical counts');
  LReceipt := RunLocalBaseline(Request(['AB', 'AC'], 'AZ', 3));
  Check((LReceipt.Status = bsComplete) and
    (LReceipt.BackoffLength < 2) and (LReceipt.Status <> bsAdapterError),
    'Unknown history did not back off cleanly');
  LRequest := Request(['AB'], 'A', 2);
  LRequest.FixtureId := 'line'#10'break';
  LText := EncodeBaselineReceipt(RunLocalBaseline(LRequest));
  Check(Pos('fixture=line%0Abreak'#10, LText) > 0,
    'Receipt did not escape its line field');
  Check(Pos(#13, LText) = 0, 'Receipt is not canonical LF text');
  LRequest.Order := 0;
  Check(RunLocalBaseline(LRequest).Status = bsInvalidRequest,
    'Order zero was accepted');
  LRequest.Order := MaximumBaselineOrder + 1;
  Check(RunLocalBaseline(LRequest).Status = bsInvalidRequest,
    'Oversized order was accepted');
  LRequest := Request(['AB'], 'A', 2);
  LRequest.MaxBacktracks := -1;
  Check(RunLocalBaseline(LRequest).Status = bsInvalidRequest,
    'Negative backtrack limit was accepted');
  LRequest := Request(['AB'], 'A', 2);
  SetLength(LRequest.Training, MaximumBaselineSamples + 1);
  for LIndex := 0 to High(LRequest.Training) do
  begin
    LRequest.Training[LIndex] := BytesOf('A');
  end;
  Check(RunLocalBaseline(LRequest).Status = bsInvalidRequest,
    'Oversized sample count was accepted');
  LRequest := Request(['AB'], 'A', 2);
  SetLength(LRequest.Training[0], MaximumBaselineBytes + 1);
  FillByte(LRequest.Training[0][0], Length(LRequest.Training[0]), Ord('A'));
  Check(RunLocalBaseline(LRequest).Status = bsInvalidRequest,
    'Oversized training corpus was accepted');
  LRequest := Request(['AB'], '', 2);
  Check(RunLocalBaseline(LRequest).Status = bsInvalidRequest,
    'Empty visible prefix was accepted');
  LRequest := Request(['AB'], 'A', 2);
  SetLength(LRequest.VisiblePrefix, MaximumBaselinePrefixBytes + 1);
  FillByte(LRequest.VisiblePrefix[0], Length(LRequest.VisiblePrefix), Ord('A'));
  Check(RunLocalBaseline(LRequest).Status = bsInvalidRequest,
    'Oversized visible prefix was accepted');
  LRequest := Request(['AB'], 'A', 2);
  SetLength(LRequest.Training, 2);
  SetLength(LRequest.Training[1], 0);
  Check(RunLocalBaseline(LRequest).Status = bsInvalidRequest,
    'Trailing empty training sample was accepted');
  try
    ReadWithChunks(BytesOf('unsafe'), 17);
    Check(False, 'Oversized chunk was accepted');
  except
    on EArgumentException do
    begin
    end;
  end;
end;

function SameSamples(const ALeft, ARight: TMuseByteSamples): Boolean;
var
  LIndex: Integer;
begin
  if Length(ALeft) <> Length(ARight) then
  begin
    Exit(False);
  end;
  for LIndex := 0 to High(ALeft) do
  begin
    if Length(ALeft[LIndex]) <> Length(ARight[LIndex]) then
    begin
      Exit(False);
    end;
    if (Length(ALeft[LIndex]) > 0) and
        not CompareMem(@ALeft[LIndex][0], @ARight[LIndex][0],
        Length(ALeft[LIndex])) then
    begin
      Exit(False);
    end;
  end;
  Result := True;
end;

procedure CheckStratifiedShuffle;
var
  LChanged: Integer;
  LDistinct: Integer;
  LIndex: Integer;
  LNul: TMuseByteSamples;
  LOriginal: TMuseByteSamples;
  LPrevious: TMuseByteSamples;
  LSeed: Cardinal;
  LShort: TMuseByteSamples;
  LShuffled: TMuseByteSamples;
  LTwoNul: TMuseByteSamples;
begin
  SetLength(LOriginal, 20);
  for LIndex := 0 to High(LOriginal) do
  begin
    if LIndex < 10 then
    begin
      LOriginal[LIndex] := BytesOf('abX');
    end
    else
    begin
      LOriginal[LIndex] := BytesOf('abY');
    end;
  end;
  for LSeed := 1 to 3 do
  begin
    LShuffled := ShuffleSampleOutcomes(LOriginal, 3, LSeed);
    CheckSameBytes(ByteHistogram(LOriginal), ByteHistogram(LShuffled),
      'Stratified shuffle changed byte counts');
    LChanged := 0;
    for LIndex := 0 to High(LOriginal) do
    begin
      Inc(LChanged, Ord(LOriginal[LIndex][2] <> LShuffled[LIndex][2]));
      Check((LShuffled[LIndex][0] = Ord('a')) and
        (LShuffled[LIndex][1] = Ord('b')),
        'Stratified shuffle changed local history');
    end;
    Check(LChanged >= 4, 'Stratified shuffle retained almost all associations');
  end;
  SetLength(LShort, 2);
  LShort[0] := BytesOf('aX');
  LShort[1] := BytesOf('bY');
  LShuffled := ShuffleSampleOutcomes(LShort, 3, 1);
  CheckSameBytes(LShort[0], LShuffled[0],
    'Short unequal contexts were mixed');
  CheckSameBytes(LShort[1], LShuffled[1],
    'Short unequal contexts were mixed');
  SetLength(LNul, 6);
  for LIndex := 0 to High(LNul) do
  begin
    if LIndex < 3 then
    begin
      LNul[LIndex] := BytesOf(#0'aX');
    end
    else
    begin
      LNul[LIndex] := BytesOf(#0'aY');
    end;
  end;
  LPrevious := nil;
  LDistinct := 0;
  for LSeed := 1 to 10 do
  begin
    LShuffled := ShuffleSampleOutcomes(LNul, 3, LSeed);
    CheckSameBytes(ByteHistogram(LNul), ByteHistogram(LShuffled),
      'NUL-context shuffle changed byte counts');
    for LIndex := 0 to High(LShuffled) do
    begin
      Check((LShuffled[LIndex][0] = 0) and
        (LShuffled[LIndex][1] = Ord('a')),
        'NUL-context shuffle changed local history');
    end;
    if (Length(LPrevious) = 0) or not SameSamples(LPrevious, LShuffled) then
    begin
      Inc(LDistinct);
    end;
    LPrevious := LShuffled;
  end;
  Check(LDistinct > 1, 'Multiple shuffle seeds produced one permutation');

  SetLength(LTwoNul, 8);
  LTwoNul[0] := BytesOf(#0#0'A');
  LTwoNul[1] := BytesOf(#0#0'B');
  LTwoNul[2] := BytesOf(#0#0'A');
  LTwoNul[3] := BytesOf(#0#0'B');
  LTwoNul[4] := BytesOf(#0#1'X');
  LTwoNul[5] := BytesOf(#0#1'Y');
  LTwoNul[6] := BytesOf(#0#1'X');
  LTwoNul[7] := BytesOf(#0#1'Y');
  LPrevious := nil;
  LDistinct := 0;
  for LSeed := 1 to 10 do
  begin
    LShuffled := ShuffleSampleOutcomes(LTwoNul, 3, LSeed);
    CheckSameBytes(ByteHistogram(LTwoNul), ByteHistogram(LShuffled),
      'Two-stratum NUL shuffle changed byte counts');
    for LIndex := 0 to High(LShuffled) do
    begin
      Check(LShuffled[LIndex][0] = 0,
        'Two-stratum NUL shuffle changed leading NUL byte');
      if LIndex < 4 then
      begin
        Check((LShuffled[LIndex][1] = 0) and
          ((LShuffled[LIndex][2] = Ord('A')) or
          (LShuffled[LIndex][2] = Ord('B'))),
          'Two-stratum NUL shuffle leaked across 00 00 and 00 01 strata');
      end
      else
      begin
        Check((LShuffled[LIndex][1] = 1) and
          ((LShuffled[LIndex][2] = Ord('X')) or
          (LShuffled[LIndex][2] = Ord('Y'))),
          'Two-stratum NUL shuffle leaked across 00 01 and 00 00 strata');
      end;
    end;
    if (Length(LPrevious) = 0) or not SameSamples(LPrevious, LShuffled) then
    begin
      Inc(LDistinct);
    end;
    LPrevious := LShuffled;
  end;
  Check(LDistinct > 1,
    'Two-stratum NUL shuffle seeds produced one permutation');
end;

procedure RunSelfTest;
var
  LFirst: String;
  LSecond: String;
begin
  LFirst := RunAllCases;
  LSecond := RunAllCases;
  Check(LFirst = LSecond, 'In-process baseline replay changed');
  Write(LFirst);
  WriteLn('PASS Muse replay baseline');
end;

procedure RunEmit(const APath: String);
var
  LText: String;
begin
  LText := RunAllCases;
  WriteFileText(APath, LText);
  Write(LText);
end;

procedure RunVerify(const APath: String);
var
  LActual: String;
  LExpected: String;
begin
  LExpected := ReadFileText(APath);
  LActual := RunAllCases;
  Check(LActual = LExpected, 'Separate-process replay receipt changed');
  WriteLn('PASS Muse separate-process replay');
end;

begin
  CheckBoundaryCases;
  CheckStratifiedShuffle;
  if ParamCount = 0 then
  begin
    RunSelfTest;
  end
  else if (ParamCount = 2) and (ParamStr(1) = 'emit') then
  begin
    RunEmit(ParamStr(2));
  end
  else if (ParamCount = 2) and (ParamStr(1) = 'verify') then
  begin
    RunVerify(ParamStr(2));
  end
  else
  begin
    raise EArgumentException.Create('Usage: muse.replay [emit|verify RECEIPT]');
  end;
end.
