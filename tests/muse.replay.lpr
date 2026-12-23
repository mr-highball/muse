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
  LStream := TBytesStream.Create(ABytes);
  try
    repeat
      LCount := LStream.Read(LBuffer, AChunkSize);
      for LIndex := 0 to LCount - 1 do
      begin
        SetLength(Result, Length(Result) + 1);
        Result[High(Result)] := LBuffer[LIndex];
      end;
    until LCount = 0;
  finally
    LStream.Free;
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
      Check((Length(LRequest.Training[LSample]) <> Length(LRequest.VisiblePrefix) + 1) or
        not CompareMem(@LRequest.Training[LSample][0], @LRequest.VisiblePrefix[0],
        Length(LRequest.VisiblePrefix)), 'Held-out prefix occurs in the training set');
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
    LControl.Training := ShuffleSampleOutcomes(LRequest.Training, 7);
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
      'expected=' + IntToHex(LExpected, 2) + LineEnding +
      'matched=' + IntToStr(Ord(LReceipt.Output[0] = LExpected)) + LineEnding +
      'control-output=' + IntToHex(LControlReceipt.Output[0], 2) + LineEnding +
      '--' + LineEnding;
  end;
  Result := Result + 'correct=' + IntToStr(LCorrect) + '/' + IntToStr(BaselineCaseCount) + LineEnding;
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
