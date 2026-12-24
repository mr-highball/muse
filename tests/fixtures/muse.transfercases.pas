(*
Copyright (c) 2026 mr-highball
SPDX-License-Identifier: LicenseRef-Muse-NC-1.0
Muse - noncommercial research and use with attribution.
Commercial use requires written permission. See LICENSE and NOTICE.md.
*)
unit muse.transfercases;

{$mode delphi}
{$H+}

interface

uses
  muse.model;

type
  TTransferFold = record
    Name: String;
    Training: TMuseSpans;
    Prompts: TMuseSpans;
    Targets: TMuseSpans;
  end;
  TTransferFolds = array of TTransferFold;

function TransferFolds: TTransferFolds;
procedure CheckTransferFolds(const AFolds: TTransferFolds);

implementation

uses
  SysUtils;

const
  FactorCount = 5;
  HeldOut: array[0..FactorCount - 1] of Integer = (1, 3, 0, 4, 2);

type
  TCell = record
    Prompt: RawByteString;
    Output: RawByteString;
    FirstPart: RawByteString;
    SecondPart: RawByteString;
  end;
  TGrid = array[0..FactorCount - 1, 0..FactorCount - 1] of TCell;

procedure Require(const ACondition: Boolean; const AMessage: String);
begin
  if not ACondition then
  begin
    raise Exception.Create(AMessage);
  end;
end;

function Contains(const AValues: TMuseSpans;
  const AValue: RawByteString): Boolean;
var
  LItem: RawByteString;
begin
  for LItem in AValues do
  begin
    if Pos(AValue, LItem) > 0 then
    begin
      Exit(True);
    end;
  end;
  Result := False;
end;

procedure CheckGrid(const AName: String; const AGrid: TGrid;
  const ACue: RawByteString);
var
  LFirst: Integer;
  LOtherFirst: Integer;
  LOtherSecond: Integer;
  LSecond: Integer;
  LTarget: TCell;
  LFirstFound: Boolean;
  LSecondFound: Boolean;
begin
  Require(ACue <> '', AName + ' has an empty cue');
  for LFirst := 0 to FactorCount - 1 do
  begin
    LSecond := HeldOut[LFirst];
    LTarget := AGrid[LFirst, LSecond];
    Require(Copy(LTarget.Prompt, Length(LTarget.Prompt) - Length(ACue) + 1,
      Length(ACue)) = ACue, AName + ' query does not end in its cue');
    LFirstFound := False;
    LSecondFound := False;
    for LOtherFirst := 0 to FactorCount - 1 do
    begin
      for LOtherSecond := 0 to FactorCount - 1 do
      begin
        if HeldOut[LOtherFirst] = LOtherSecond then
        begin
          Continue;
        end;
        Require(Pos(LTarget.Prompt, AGrid[LOtherFirst, LOtherSecond].Prompt +
          AGrid[LOtherFirst, LOtherSecond].Output) = 0,
          AName + ' held-out prompt leaked');
        Require(Pos(LTarget.Output, AGrid[LOtherFirst, LOtherSecond].Prompt +
          AGrid[LOtherFirst, LOtherSecond].Output) = 0,
          AName + ' held-out output leaked');
        if Pos(LTarget.FirstPart, AGrid[LOtherFirst, LOtherSecond].Output) > 0 then
        begin
          LFirstFound := True;
        end;
        if Pos(LTarget.SecondPart, AGrid[LOtherFirst, LOtherSecond].Output) > 0 then
        begin
          LSecondFound := True;
        end;
      end;
    end;
    Require(LFirstFound, AName + ' first output part has no training support');
    Require(LSecondFound, AName + ' second output part has no training support');
  end;
end;

function MakeFold(const AName: String; const AGrid: TGrid;
  const ACue: RawByteString): TTransferFold;
var
  LFirst: Integer;
  LIndex: Integer;
  LSecond: Integer;
begin
  CheckGrid(AName, AGrid, ACue);
  Result := Default(TTransferFold);
  Result.Name := AName;
  SetLength(Result.Training, FactorCount * (FactorCount - 1));
  SetLength(Result.Prompts, FactorCount);
  SetLength(Result.Targets, FactorCount);
  LIndex := 0;
  for LFirst := 0 to FactorCount - 1 do
  begin
    for LSecond := 0 to FactorCount - 1 do
    begin
      if HeldOut[LFirst] = LSecond then
      begin
        Result.Prompts[LFirst] := AGrid[LFirst, LSecond].Prompt;
        Result.Targets[LFirst] := AGrid[LFirst, LSecond].Output;
      end
      else
      begin
        Result.Training[LIndex] := AGrid[LFirst, LSecond].Prompt +
          AGrid[LFirst, LSecond].Output;
        Inc(LIndex);
      end;
    end;
  end;
  Require(LIndex = Length(Result.Training), AName + ' training count changed');
end;

function WrapperFold: TTransferFold;
const
  CKeys: array[0..FactorCount - 1] of RawByteString =
    ('cedar', 'mica', 'quartz', 'reed', 'thistle');
  CValues: array[0..FactorCount - 1] of RawByteString =
    ('amber', 'blue', 'copper', 'dove', 'emerald');
var
  LFirst: Integer;
  LGrid: TGrid;
  LSecond: Integer;
begin
  LGrid := Default(TGrid);
  for LFirst := 0 to FactorCount - 1 do
  begin
    for LSecond := 0 to FactorCount - 1 do
    begin
      LGrid[LFirst, LSecond].Prompt := 'bind[' + CKeys[LFirst] + '|' +
        CValues[LSecond] + ']=>';
      LGrid[LFirst, LSecond].FirstPart := '<' + CKeys[LFirst] + '>';
      LGrid[LFirst, LSecond].SecondPart := '{' + CValues[LSecond] + '}';
      LGrid[LFirst, LSecond].Output := '[[' +
        LGrid[LFirst, LSecond].FirstPart + '::' +
        LGrid[LFirst, LSecond].SecondPart + '::' +
        LGrid[LFirst, LSecond].FirstPart + ']]';
    end;
  end;
  Result := MakeFold('repeated-wrapper', LGrid, '=>');
end;

function QuestionFold: TTransferFold;
const
  CSubjects: array[0..FactorCount - 1] of RawByteString =
    ('ash', 'bronze bell', 'cold river', 'distant lantern', 'elm');
  CSubjectAnswers: array[0..FactorCount - 1] of RawByteString =
    ('quiet', 'resonant', 'swift', 'watchful', 'rooted');
  CPlaces: array[0..FactorCount - 1] of RawByteString =
    ('cove', 'high meadow', 'ink room', 'north gate', 'orchard');
  CPlaceAnswers: array[0..FactorCount - 1] of RawByteString =
    ('sheltered', 'windy', 'dim', 'open', 'sweet');
var
  LFirst: Integer;
  LGrid: TGrid;
  LSecond: Integer;
begin
  LGrid := Default(TGrid);
  for LFirst := 0 to FactorCount - 1 do
  begin
    for LSecond := 0 to FactorCount - 1 do
    begin
      LGrid[LFirst, LSecond].Prompt := 'describe ' + CSubjects[LFirst] +
        ' beside ' + CPlaces[LSecond] + '? answer>';
      LGrid[LFirst, LSecond].FirstPart := CSubjectAnswers[LFirst];
      LGrid[LFirst, LSecond].SecondPart := CPlaceAnswers[LSecond];
      LGrid[LFirst, LSecond].Output :=
        LGrid[LFirst, LSecond].FirstPart + ' / ' +
        LGrid[LFirst, LSecond].SecondPart;
    end;
  end;
  Result := MakeFold('variable-question', LGrid, 'answer>');
end;

function ReorderedFold: TTransferFold;
const
  CMarks: array[0..FactorCount - 1] of RawByteString =
    ('alpha', 'bravo', 'charlie', 'delta', 'echo');
  CMarkOutputs: array[0..FactorCount - 1] of RawByteString =
    ('A1', 'B22', 'C333', 'D4444', 'E55555');
  CTones: array[0..FactorCount - 1] of RawByteString =
    ('low', 'mid', 'sharp', 'soft', 'wide');
  CToneOutputs: array[0..FactorCount - 1] of RawByteString =
    ('lo', 'mi', 'sh', 'so', 'wi');
var
  LFirst: Integer;
  LGrid: TGrid;
  LSecond: Integer;
begin
  LGrid := Default(TGrid);
  for LFirst := 0 to FactorCount - 1 do
  begin
    for LSecond := 0 to FactorCount - 1 do
    begin
      LGrid[LFirst, LSecond].Prompt := 'route ' + CMarks[LFirst] + ' + ' +
        CTones[LSecond] + ' ->';
      LGrid[LFirst, LSecond].FirstPart := CMarkOutputs[LFirst];
      LGrid[LFirst, LSecond].SecondPart := CToneOutputs[LSecond];
      LGrid[LFirst, LSecond].Output :=
        LGrid[LFirst, LSecond].SecondPart + '<-' +
        LGrid[LFirst, LSecond].FirstPart;
    end;
  end;
  Result := MakeFold('reordered-fields', LGrid, '->');
end;

function BinaryFold: TTransferFold;
var
  LFirst: Integer;
  LGrid: TGrid;
  LSecond: Integer;
begin
  LGrid := Default(TGrid);
  for LFirst := 0 to FactorCount - 1 do
  begin
    for LSecond := 0 to FactorCount - 1 do
    begin
      LGrid[LFirst, LSecond].Prompt := #$F8 + AnsiChar($11 + 7 * LFirst) +
        #0 + AnsiChar($82 + 5 * LSecond) + #$00#$7E;
      LGrid[LFirst, LSecond].FirstPart := AnsiChar($31 + 9 * LFirst);
      LGrid[LFirst, LSecond].SecondPart := AnsiChar($C1 + 3 * LSecond);
      LGrid[LFirst, LSecond].Output := #$DA +
        LGrid[LFirst, LSecond].SecondPart + #0 +
        LGrid[LFirst, LSecond].FirstPart +
        LGrid[LFirst, LSecond].SecondPart + #$DB;
    end;
  end;
  Result := MakeFold('opaque-nul-reordered', LGrid, #$00#$7E);
end;

function IrregularFold: TTransferFold;
const
  CActors: array[0..FactorCount - 1] of RawByteString =
    ('fox', 'geese', 'ibis', 'lynx', 'mice');
  CActorOutputs: array[0..FactorCount - 1] of RawByteString =
    ('FOX', 'GOOSE', 'IBIS', 'LYNX', 'MOUSE');
  CActions: array[0..FactorCount - 1] of RawByteString =
    ('carry', 'drift', 'hide', 'sing', 'turn');
  CActionOutputs: array[0..FactorCount - 1] of RawByteString =
    ('carried', 'drifted', 'hid', 'sang', 'turned');
var
  LFirst: Integer;
  LGrid: TGrid;
  LSecond: Integer;
begin
  LGrid := Default(TGrid);
  for LFirst := 0 to FactorCount - 1 do
  begin
    for LSecond := 0 to FactorCount - 1 do
    begin
      LGrid[LFirst, LSecond].Prompt := 'event(' + CActors[LFirst] + ',' +
        CActions[LSecond] + ')::';
      LGrid[LFirst, LSecond].FirstPart := CActorOutputs[LFirst];
      LGrid[LFirst, LSecond].SecondPart := CActionOutputs[LSecond];
      if Odd(LFirst) then
      begin
        LGrid[LFirst, LSecond].Output := '<' +
          LGrid[LFirst, LSecond].SecondPart + '|' +
          LGrid[LFirst, LSecond].FirstPart + '>';
      end
      else
      begin
        LGrid[LFirst, LSecond].Output := '<' +
          LGrid[LFirst, LSecond].FirstPart + '|' +
          LGrid[LFirst, LSecond].SecondPart + '>';
      end;
    end;
  end;
  Result := MakeFold('irregular-inflection-order', LGrid, '::');
end;

function CommonSuffix(const AValues: TMuseSpans): RawByteString;
var
  LIndex: Integer;
  LOffset: Integer;
begin
  Result := '';
  if Length(AValues) = 0 then
  begin
    Exit;
  end;
  for LOffset := 1 to Length(AValues[0]) do
  begin
    for LIndex := 1 to High(AValues) do
    begin
      if (LOffset > Length(AValues[LIndex])) or
        (AValues[0][Length(AValues[0]) - LOffset + 1] <>
        AValues[LIndex][Length(AValues[LIndex]) - LOffset + 1]) then
      begin
        Exit;
      end;
    end;
    Result := Copy(AValues[0], Length(AValues[0]) - LOffset + 1, LOffset);
  end;
end;

procedure CheckTransferFolds(const AFolds: TTransferFolds);
var
  LCue: RawByteString;
  LFold: TTransferFold;
  LIndex: Integer;
  LOther: Integer;
begin
  Require(Length(AFolds) >= 4, 'Too few transfer folds');
  for LFold in AFolds do
  begin
    Require(LFold.Name <> '', 'Unnamed transfer fold');
    Require(Length(LFold.Training) = FactorCount * (FactorCount - 1),
      LFold.Name + ' training count');
    Require(Length(LFold.Prompts) = FactorCount,
      LFold.Name + ' prompt count');
    Require(Length(LFold.Targets) = FactorCount,
      LFold.Name + ' target count');
    LCue := CommonSuffix(LFold.Prompts);
    Require(LCue <> '', LFold.Name + ' has no shared prompt suffix');
    Require(Contains(LFold.Training, LCue),
      LFold.Name + ' cue cannot be recovered from training');
    for LIndex := 0 to High(LFold.Prompts) do
    begin
      Require(LFold.Prompts[LIndex] <> '', LFold.Name + ' has an empty prompt');
      Require(LFold.Targets[LIndex] <> '', LFold.Name + ' has an empty target');
      Require(not Contains(LFold.Training, LFold.Prompts[LIndex]),
        LFold.Name + ' prompt occurs in training');
      Require(not Contains(LFold.Training, LFold.Targets[LIndex]),
        LFold.Name + ' target occurs in training');
      for LOther := 0 to LIndex - 1 do
      begin
        Require(LFold.Prompts[LIndex] <> LFold.Prompts[LOther],
          LFold.Name + ' has duplicate prompts');
        Require(LFold.Targets[LIndex] <> LFold.Targets[LOther],
          LFold.Name + ' has duplicate targets');
      end;
    end;
  end;
end;

function TransferFolds: TTransferFolds;
begin
  Result := nil;
  SetLength(Result, 5);
  Result[0] := WrapperFold;
  Result[1] := QuestionFold;
  Result[2] := ReorderedFold;
  Result[3] := BinaryFold;
  Result[4] := IrregularFold;
  CheckTransferFolds(Result);
end;

end.
