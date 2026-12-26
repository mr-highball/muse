(*
Copyright (c) 2026 mr-highball
SPDX-License-Identifier: LicenseRef-Muse-NC-1.0
Muse - noncommercial research and use with attribution.
Commercial use requires written permission. See LICENSE and NOTICE.md.
*)
{ Small diagnostic on two independent, framed development slices. This uses
  constructed contrasts. Never publishes weights or changes a reader. }
program MuseRankPairs;

{$mode delphi}
{$H+}

uses
  Classes,
  Math,
  SysUtils,
  muse.model,
  muse.rank.overlap,
  muse.rank;

type
  TStringArray = array of String;
  TCaseRow = record
    Id: String;
    GroupId: String;
    PromptHex: String;
    HistoryHex: String;
    Prompt: RawByteString;
    History: TMuseSpans;
    OutputHex: String;
    Output: RawByteString;
  end;
  TCaseRows = array of TCaseRow;

  TCounts = record
    Raw: Integer;
    Qualified: Integer;
    GroupOverlap: Integer;
    DuplicatePair: Integer;
    DuplicateQuestion: Integer;
    DuplicateAnswer: Integer;
    Retained: Integer;
  end;

function Split(const ALine: String; const ADelimiter: Char): TStringArray;
var
  LCount: Integer;
  LIndex: Integer;
  LStart: Integer;
begin
  Result := nil;
  LCount := 1;
  for LIndex := 1 to Length(ALine) do
  begin
    if ALine[LIndex] = ADelimiter then
    begin
      Inc(LCount);
    end;
  end;
  SetLength(Result, LCount);
  LCount := 0;
  LStart := 1;
  for LIndex := 1 to Length(ALine) + 1 do
  begin
    if (LIndex > Length(ALine)) or (ALine[LIndex] = ADelimiter) then
    begin
      Result[LCount] := Copy(ALine, LStart, LIndex - LStart);
      Inc(LCount);
      LStart := LIndex + 1;
    end;
  end;
end;

function Hex(const AText: String): RawByteString;
var
  LIndex: Integer;
  function Nibble(const AValue: Char): Integer;
  begin
    case AValue of
      '0'..'9': Result := Ord(AValue) - Ord('0');
      'A'..'F': Result := Ord(AValue) - Ord('A') + 10;
      'a'..'f': Result := Ord(AValue) - Ord('a') + 10;
      else Result := -1;
    end;
  end;
begin
  if (AText = '') or (AText = '-') then
  begin
    Exit('');
  end;
  if Odd(Length(AText)) then
  begin
    raise Exception.Create('Odd hex field');
  end;
  SetLength(Result, Length(AText) div 2);
  for LIndex := 0 to Length(Result) - 1 do
  begin
    if (Nibble(AText[LIndex * 2 + 1]) < 0) or
      (Nibble(AText[LIndex * 2 + 2]) < 0) then
    begin
      raise Exception.Create('Invalid hex field');
    end;
    Result[LIndex + 1] := AnsiChar(
      (Nibble(AText[LIndex * 2 + 1]) shl 4) or
      Nibble(AText[LIndex * 2 + 2]));
  end;
end;

function Frames(const AText: String): TMuseSpans;
var
  LIndex: Integer;
  LParts: TStringArray;
begin
  Result := nil;
  if (AText = '') or (AText = '-') then
  begin
    Exit;
  end;
  LParts := Split(StringReplace(AText, '|', ';', [rfReplaceAll]), ';');
  SetLength(Result, Length(LParts));
  for LIndex := 0 to High(LParts) do
  begin
    Result[LIndex] := Hex(LParts[LIndex]);
  end;
end;

function IndexOf(const AHeader: TStringArray; const AName: String): Integer;
begin
  for Result := 0 to High(AHeader) do
  begin
    if AHeader[Result] = AName then
    begin
      Exit;
    end;
  end;
  raise EReadError.Create('Missing framed column ' + AName);
end;

function Has(const AList: TStringList; const AValue: String): Boolean;
begin
  Result := AList.IndexOf(AValue) >= 0;
end;

procedure Configure(const AList: TStringList);
begin
  AList.Sorted := True;
  AList.Duplicates := dupIgnore;
  AList.CaseSensitive := True;
end;

function PairKey(const ARow: TCaseRow): String;
begin
  Result := ARow.HistoryHex + '|' + ARow.PromptHex + '|' + ARow.OutputHex;
end;

function QuestionKey(const ARow: TCaseRow): String;
begin
  Result := ARow.HistoryHex + '|' + ARow.PromptHex;
end;

procedure AddCase(var ARows: TCaseRows; const ARow: TCaseRow);
begin
  SetLength(ARows, Length(ARows) + 1);
  ARows[High(ARows)] := ARow;
end;

procedure LoadCases(const APath, ADomain: String; const ATraining: Boolean;
  const ATrainGroups, ATrainPairs, ATrainQuestions, ATrainAnswers: TStringList;
  out ARows: TCaseRows; out ACounts: TCounts);
var
  LFields: TStringArray;
  LFile: TextFile;
  LHeader: TStringArray;
  LLine: String;
  LRow: TCaseRow;
  LSeenAnswers: TStringList;
  LSeenGroups: TStringList;
  LSeenPairs: TStringList;
  LSeenQuestions: TStringList;
begin
  ARows := nil;
  ACounts := Default(TCounts);
  LSeenGroups := TStringList.Create;
  LSeenPairs := TStringList.Create;
  LSeenQuestions := TStringList.Create;
  LSeenAnswers := TStringList.Create;
  try
    Configure(LSeenGroups);
    Configure(LSeenPairs);
    Configure(LSeenQuestions);
    Configure(LSeenAnswers);
    AssignFile(LFile, APath);
    Reset(LFile);
    try
      ReadLn(LFile, LLine);
      LHeader := Split(LLine, #9);
      while not Eof(LFile) do
      begin
        ReadLn(LFile, LLine);
        Inc(ACounts.Raw);
        LFields := Split(LLine, #9);
        if (Length(LFields) <> Length(LHeader)) or (Length(LFields) > 64) then
        begin
          raise EReadError.Create('Malformed framed record');
        end;
        if (LFields[IndexOf(LHeader, 'domain')] <> ADomain) or
          (LFields[IndexOf(LHeader, 'true_end')] <> '1') or
          (LFields[IndexOf(LHeader, 'truncated')] <> '0') or
          (LFields[IndexOf(LHeader, 'censored')] <> '0') or
          (LFields[IndexOf(LHeader, 'expected_hex')] = '') or
          (LFields[IndexOf(LHeader, 'expected_hex')] = '-') then
        begin
          Continue;
        end;
        Inc(ACounts.Qualified);
        LRow := Default(TCaseRow);
        LRow.Id := LFields[IndexOf(LHeader, 'id')];
        LRow.GroupId := LFields[IndexOf(LHeader, 'group_id')];
        LRow.PromptHex := UpperCase(LFields[IndexOf(LHeader, 'prompt_hex')]);
        LRow.HistoryHex := StringReplace(UpperCase(LFields[IndexOf(LHeader,
          'history_hex')]), '|', ';', [rfReplaceAll]);
        if LRow.HistoryHex = '' then
        begin
          LRow.HistoryHex := '-';
        end;
        if LRow.PromptHex = '' then
        begin
          LRow.PromptHex := '-';
        end;
        LRow.OutputHex := UpperCase(LFields[IndexOf(LHeader, 'expected_hex')]);
        LRow.Prompt := Hex(LRow.PromptHex);
        LRow.History := Frames(LRow.HistoryHex);
        LRow.Output := Hex(LRow.OutputHex);
        if (not ATraining) and Has(ATrainGroups, LRow.GroupId) then
        begin
          Inc(ACounts.GroupOverlap);
          Continue;
        end;
        if Has(LSeenPairs, PairKey(LRow)) or
          ((not ATraining) and Has(ATrainPairs, PairKey(LRow))) then
        begin
          Inc(ACounts.DuplicatePair);
          Continue;
        end;
        if Has(LSeenQuestions, QuestionKey(LRow)) or
          ((not ATraining) and Has(ATrainQuestions, QuestionKey(LRow))) then
        begin
          Inc(ACounts.DuplicateQuestion);
          Continue;
        end;
        if Has(LSeenAnswers, LRow.OutputHex) or
          ((not ATraining) and Has(ATrainAnswers, LRow.OutputHex)) then
        begin
          Inc(ACounts.DuplicateAnswer);
        end;
        LSeenGroups.Add(LRow.GroupId);
        LSeenPairs.Add(PairKey(LRow));
        LSeenQuestions.Add(QuestionKey(LRow));
        LSeenAnswers.Add(LRow.OutputHex);
        AddCase(ARows, LRow);
      end;
    finally
      CloseFile(LFile);
    end;
    ACounts.Retained := Length(ARows);
    if ATraining then
    begin
      ATrainGroups.Assign(LSeenGroups);
      ATrainPairs.Assign(LSeenPairs);
      ATrainQuestions.Assign(LSeenQuestions);
      ATrainAnswers.Assign(LSeenAnswers);
    end;
  finally
    LSeenAnswers.Free;
    LSeenQuestions.Free;
    LSeenPairs.Free;
    LSeenGroups.Free;
  end;
end;

procedure PreferIfDifferent(const ALearner: TRankLearner;
  const ARow: TCaseRow; const ARejected: RawByteString;
  var AComparisons: Integer);
begin
  if ARow.Output = ARejected then
  begin
    Exit;
  end;
  ALearner.Prefer(ARow.Prompt, ARow.History, BytePath(ARow.Output),
    BytePath(ARejected));
  Inc(AComparisons);
end;

function Reward(const ARanker: IGraphRanker; const ARow: TCaseRow;
  const AOutput: RawByteString): Double;
begin
  Result := ARanker.Evaluate(ARow.Prompt, ARow.History,
    BytePath(AOutput), True).Reward;
end;

function OtherIndex(const ARows: TCaseRows; const AIndex: Integer): Integer;
var
  LOffset: Integer;
begin
  for LOffset := 1 to Length(ARows) - 1 do
  begin
    Result := (AIndex + LOffset) mod Length(ARows);
    if (ARows[Result].GroupId <> ARows[AIndex].GroupId) and
      (ARows[Result].Output <> ARows[AIndex].Output) then
    begin
      Exit;
    end;
  end;
  Result := -1;
end;

procedure Compare(const ACorrect, AOther: Double;
  var AWins, ALosses, ATies: Integer);
const
  CEpsilon = 1.0E-12;
begin
  if ACorrect > AOther + CEpsilon then
  begin
    Inc(AWins);
  end
  else if ACorrect + CEpsilon < AOther then
  begin
    Inc(ALosses);
  end
  else
  begin
    Inc(ATies);
  end;
end;

procedure Main;
var
  LAnswer: TStringList;
  LAllWin: Integer;
  LAllLoss: Integer;
  LAllTie: Integer;
  LControlWin: Integer;
  LControlLoss: Integer;
  LControlTie: Integer;
  LComparisons: Integer;
  LCorrect: Double;
  LDev: TCaseRows;
  LDevCounts: TCounts;
  LFragment: RawByteString;
  LFragmentScore: Double;
  LRepeated: RawByteString;
  LRepeatedScore: Double;
  LFragLoss: Integer;
  LFragTie: Integer;
  LFragWin: Integer;
  LGroups: TStringList;
  LIndex: Integer;
  LLearner: TRankLearner;
  LOther: Double;
  LOtherIndex: Integer;
  LOverlapWin: Integer;
  LOverlapLoss: Integer;
  LOverlapTie: Integer;
  LPairs: TStringList;
  LPrevious: RawByteString;
  LQuestions: TStringList;
  LRanker: IGraphRanker;
  LRepeatLoss: Integer;
  LRepeatTie: Integer;
  LRepeatWin: Integer;
  LRows: TCaseRows;
  LScoreLoss: Integer;
  LScoreTie: Integer;
  LScoreWin: Integer;
  LSensitivityLoss: Integer;
  LSensitivityTie: Integer;
  LSensitivityWin: Integer;
  LTrainCounts: TCounts;
begin
  if ParamCount <> 3 then
  begin
    raise EArgumentException.Create('muse.rankpairs CALIBRATION.tsv DEVELOPMENT.tsv DOMAIN');
  end;
  LGroups := TStringList.Create;
  LPairs := TStringList.Create;
  LQuestions := TStringList.Create;
  LAnswer := TStringList.Create;
  try
    LoadCases(ParamStr(1), ParamStr(3), True, LGroups, LPairs, LQuestions, LAnswer,
      LRows, LTrainCounts);
    LoadCases(ParamStr(2), ParamStr(3), False, LGroups, LPairs, LQuestions, LAnswer,
      LDev, LDevCounts);
    if (Length(LRows) < 2) or (Length(LDev) < 2) then
    begin
      raise EReadError.Create('Insufficient disjoint examples');
    end;
    LLearner := TRankLearner.Create('framed-pairs', 'development');
    try
      LPrevious := '';
      LComparisons := 0;
      for LIndex := 0 to High(LRows) do
      begin
        PreferIfDifferent(LLearner, LRows[LIndex], LPrevious, LComparisons);
        if Length(LRows[LIndex].Output) > 1 then
        begin
          LFragment := Copy(LRows[LIndex].Output, 1,
            Length(LRows[LIndex].Output) div 2);
          PreferIfDifferent(LLearner, LRows[LIndex], LFragment, LComparisons);
        end;
        PreferIfDifferent(LLearner, LRows[LIndex],
          LRows[LIndex].Output + LRows[LIndex].Output, LComparisons);
        LLearner.Observe(LRows[LIndex].Prompt, LRows[LIndex].History,
          LRows[LIndex].Output);
        LPrevious := LRows[LIndex].Output;
      end;
      LRanker := LLearner.Freeze;
      LOverlapWin := 0;
      LOverlapLoss := 0;
      LOverlapTie := 0;
      LAllWin := 0;
      LAllLoss := 0;
      LAllTie := 0;
      LControlWin := 0;
      LControlLoss := 0;
      LControlTie := 0;
      WriteLn('train raw=', LTrainCounts.Raw, ' qualified=',
        LTrainCounts.Qualified, ' retained=', LTrainCounts.Retained,
        ' duplicate_pair=', LTrainCounts.DuplicatePair,
        ' duplicate_question=', LTrainCounts.DuplicateQuestion,
        ' repeated_answer_retained=', LTrainCounts.DuplicateAnswer);
      WriteLn('dev raw=', LDevCounts.Raw, ' qualified=',
        LDevCounts.Qualified, ' retained=', LDevCounts.Retained,
        ' group_overlap=', LDevCounts.GroupOverlap,
        ' duplicate_pair=', LDevCounts.DuplicatePair,
        ' duplicate_question=', LDevCounts.DuplicateQuestion,
        ' repeated_answer_retained=', LDevCounts.DuplicateAnswer);
      WriteLn('preferences=', LComparisons, ' updates=', LLearner.Comparisons,
        ' relations=',
        LLearner.RelationCount, ' omitted=', LLearner.Omitted);
      LScoreWin := 0;
      LScoreLoss := 0;
      LScoreTie := 0;
      LFragWin := 0;
      LFragLoss := 0;
      LFragTie := 0;
      LRepeatWin := 0;
      LRepeatLoss := 0;
      LRepeatTie := 0;
      for LIndex := 0 to High(LDev) do
      begin
        LCorrect := Reward(LRanker, LDev[LIndex], LDev[LIndex].Output);
        LOtherIndex := OtherIndex(LDev, LIndex);
        if LOtherIndex >= 0 then
        begin
          LOther := Reward(LRanker, LDev[LIndex],
            LDev[LOtherIndex].Output);
          Compare(LCorrect, LOther, LScoreWin, LScoreLoss, LScoreTie);
          Compare(MeasureOverlap(LDev[LIndex].Prompt, LDev[LIndex].History,
            LDev[LIndex].Output).Shared, MeasureOverlap(LDev[LIndex].Prompt,
            LDev[LIndex].History, LDev[LOtherIndex].Output).Shared,
            LOverlapWin, LOverlapLoss, LOverlapTie);
        end;
        LFragment := Copy(LDev[LIndex].Output, 1,
          Length(LDev[LIndex].Output) div 2);
        LRepeated := LDev[LIndex].Output + LDev[LIndex].Output;
        LFragmentScore := Reward(LRanker, LDev[LIndex], LFragment);
        LRepeatedScore := Reward(LRanker, LDev[LIndex], LRepeated);
        Compare(LCorrect, LFragmentScore, LFragWin, LFragLoss, LFragTie);
        Compare(LCorrect, LRepeatedScore, LRepeatWin, LRepeatLoss, LRepeatTie);
        if LOtherIndex >= 0 then
        begin
          Compare(LCorrect, Max(LOther, Max(LFragmentScore, LRepeatedScore)),
            LAllWin, LAllLoss, LAllTie);
          Compare(MeasureOverlap(LDev[LIndex].Prompt, LDev[LIndex].History,
            LDev[LIndex].Output).Shared,
            Max(MeasureOverlap(LDev[LIndex].Prompt, LDev[LIndex].History,
              LDev[LOtherIndex].Output).Shared,
            Max(MeasureOverlap(LDev[LIndex].Prompt, LDev[LIndex].History,
              LFragment).Shared, MeasureOverlap(LDev[LIndex].Prompt,
              LDev[LIndex].History, LRepeated).Shared)),
            LControlWin, LControlLoss, LControlTie);
        end;
      end;
      WriteLn('cyclic_real_answer win=', LScoreWin, ' loss=', LScoreLoss,
        ' tie=', LScoreTie);
      WriteLn('fragment win=', LFragWin, ' loss=', LFragLoss,
        ' tie=', LFragTie);
      WriteLn('repetition win=', LRepeatWin, ' loss=', LRepeatLoss,
        ' tie=', LRepeatTie);
      LSensitivityWin := 0;
      LSensitivityLoss := 0;
      LSensitivityTie := 0;
      for LIndex := 0 to High(LDev) do
      begin
        LOtherIndex := OtherIndex(LDev, LIndex);
        if LOtherIndex < 0 then
        begin
          Continue;
        end;
        LCorrect := Reward(LRanker, LDev[LIndex], LDev[LIndex].Output) +
          Reward(LRanker, LDev[LOtherIndex], LDev[LOtherIndex].Output);
        LOther := Reward(LRanker, LDev[LIndex], LDev[LOtherIndex].Output) +
          Reward(LRanker, LDev[LOtherIndex], LDev[LIndex].Output);
        Compare(LCorrect, LOther, LSensitivityWin, LSensitivityLoss,
          LSensitivityTie);
      end;
      WriteLn('paired_sensitivity win=', LSensitivityWin, ' loss=',
        LSensitivityLoss, ' tie=', LSensitivityTie, ' pairs=',
        LSensitivityWin + LSensitivityLoss + LSensitivityTie);
      WriteLn('untrained_overlap win=', LOverlapWin, ' loss=', LOverlapLoss,
        ' tie=', LOverlapTie);
      WriteLn('four_way win=', LAllWin, ' loss=', LAllLoss, ' tie=', LAllTie);
      WriteLn('four_way_overlap win=', LControlWin, ' loss=', LControlLoss,
        ' tie=', LControlTie);
    finally
      LLearner.Free;
    end;
  finally
    LAnswer.Free;
    LQuestions.Free;
    LPairs.Free;
    LGroups.Free;
  end;
end;

begin
  try
    Main;
  except
    on LException: Exception do
    begin
      WriteLn(StdErr, LException.Message);
      Halt(1);
    end;
  end;
end.
