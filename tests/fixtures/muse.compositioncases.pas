(*
Copyright (c) 2026 mr-highball
SPDX-License-Identifier: LicenseRef-Muse-NC-1.0
Muse - noncommercial research and use with attribution.
Commercial use requires written permission. See LICENSE and NOTICE.md.
*)
unit muse.compositioncases;

{$mode delphi}
{$H+}

interface

uses
  muse.model,
  muse.transfercases;

const
  CFactorCount = 4;
  CRepeats = 2;

type
  TDomain = (cdStructured, cdQuestion, cdBinary);
  TCombination = record
    Prompt: RawByteString;
    Output: RawByteString;
    First: RawByteString;
    Second: RawByteString;
  end;
  TMatrix = array[0..CFactorCount - 1, 0..CFactorCount - 1] of TCombination;
  TTraining = record
    Bytes: TMuseSpans;
    Prompts: TMuseSpans;
    Outputs: TMuseSpans;
  end;

procedure BuildMatrix(const ADomain: TDomain; out AMatrix: TMatrix);
procedure BuildTraining(const AMatrix: TMatrix; const ASplit: Integer;
  out ATraining: TTraining);
procedure PermuteBinaryMatrix(var AMatrix: TMatrix);
function ReferenceFolds: TTransferFolds;

implementation

uses
  SysUtils;

procedure Require(const ACondition: Boolean; const AMessage: String);
begin
  if not ACondition then
  begin
    raise Exception.Create(AMessage);
  end;
end;

procedure BuildMatrix(const ADomain: TDomain; out AMatrix: TMatrix);
const
  CTags: array[0..CFactorCount - 1] of RawByteString = ('A', 'B', 'C', 'D');
  CColors: array[0..CFactorCount - 1] of RawByteString =
    ('red', 'blue', 'gold', 'cyan');
  CThings: array[0..CFactorCount - 1] of RawByteString =
    ('Sky', 'Ocean', 'Grass', 'Snow');
  CAnswers: array[0..CFactorCount - 1] of RawByteString =
    ('blue', 'deep', 'green', 'white');
  CPlaces: array[0..CFactorCount - 1] of RawByteString =
    ('Coal', 'Milk', 'Sun', 'Night');
  CQualities: array[0..CFactorCount - 1] of RawByteString =
    ('black', 'pale', 'bright', 'dark');
var
  LFirst: Integer;
  LSecond: Integer;
begin
  AMatrix := Default(TMatrix);
  for LFirst := 0 to CFactorCount - 1 do
  begin
    for LSecond := 0 to CFactorCount - 1 do
    begin
      case ADomain of
        cdStructured:
        begin
          AMatrix[LFirst, LSecond].Prompt := 'M:' + CTags[LFirst] + '+' +
            CColors[LSecond] + '=>';
          AMatrix[LFirst, LSecond].Output := '<' + CTags[LFirst] + '>' +
            CColors[LSecond] + '</' + CTags[LFirst] + '>';
          AMatrix[LFirst, LSecond].First := CTags[LFirst];
          AMatrix[LFirst, LSecond].Second := CColors[LSecond];
        end;
        cdQuestion:
        begin
          AMatrix[LFirst, LSecond].Prompt := 'Q:' + CThings[LFirst] + '+' +
            CPlaces[LSecond] + '?=>';
          AMatrix[LFirst, LSecond].Output := CAnswers[LFirst] + '|' +
            CQualities[LSecond];
          AMatrix[LFirst, LSecond].First := CAnswers[LFirst];
          AMatrix[LFirst, LSecond].Second := CQualities[LSecond];
        end;
        cdBinary:
        begin
          AMatrix[LFirst, LSecond].Prompt := #$F0 +
            AnsiChar($10 + LFirst) + AnsiChar($20 + LSecond) + #$7E;
          AMatrix[LFirst, LSecond].Output := #$AA +
            AnsiChar($40 + LFirst) + AnsiChar($50 + LSecond) + #$55;
          AMatrix[LFirst, LSecond].First := AnsiChar($40 + LFirst);
          AMatrix[LFirst, LSecond].Second := AnsiChar($50 + LSecond);
        end;
      end;
    end;
  end;
end;

procedure BuildTraining(const AMatrix: TMatrix; const ASplit: Integer;
  out ATraining: TTraining);
var
  LFirst: Integer;
  LIndex: Integer;
  LRepeat: Integer;
  LSecond: Integer;
begin
  Require((ASplit = 0) or (ASplit = 1), 'Invalid composition split');
  ATraining := Default(TTraining);
  SetLength(ATraining.Bytes, 12 * CRepeats);
  SetLength(ATraining.Prompts, 12);
  SetLength(ATraining.Outputs, 12);
  LIndex := 0;
  for LFirst := 0 to CFactorCount - 1 do
  begin
    for LSecond := 0 to CFactorCount - 1 do
    begin
      if ((ASplit = 0) and (LSecond = LFirst)) or
        ((ASplit = 1) and (LSecond = CFactorCount - 1 - LFirst)) then
      begin
        Continue;
      end;
      ATraining.Prompts[LIndex div CRepeats] := AMatrix[LFirst, LSecond].Prompt;
      ATraining.Outputs[LIndex div CRepeats] := AMatrix[LFirst, LSecond].Output;
      for LRepeat := 0 to CRepeats - 1 do
      begin
        ATraining.Bytes[LIndex] := AMatrix[LFirst, LSecond].Prompt +
          AMatrix[LFirst, LSecond].Output;
        Inc(LIndex);
      end;
    end;
  end;
  Require(LIndex = Length(ATraining.Bytes), 'Training matrix size changed');
end;

procedure PermuteBinaryMatrix(var AMatrix: TMatrix);
var
  LFirst: Integer;
  LSecond: Integer;
begin
  for LFirst := 0 to CFactorCount - 1 do
  begin
    for LSecond := 0 to CFactorCount - 1 do
    begin
      AMatrix[LFirst, LSecond].Prompt[2] :=
        AnsiChar($30 + CFactorCount - 1 - LFirst);
      AMatrix[LFirst, LSecond].Prompt[3] :=
        AnsiChar($60 + ((LSecond + 1) mod CFactorCount));
      AMatrix[LFirst, LSecond].Output[2] :=
        AnsiChar($70 + CFactorCount - 1 - LFirst);
      AMatrix[LFirst, LSecond].Output[3] :=
        AnsiChar($90 + ((LSecond + 1) mod CFactorCount));
      AMatrix[LFirst, LSecond].First :=
        AMatrix[LFirst, LSecond].Output[2];
      AMatrix[LFirst, LSecond].Second :=
        AMatrix[LFirst, LSecond].Output[3];
    end;
  end;
end;

function DomainName(const ADomain: TDomain): String;
const
  CNames: array[TDomain] of String = ('structured', 'question', 'binary');
begin
  Result := CNames[ADomain];
end;

function SplitName(const ADomain: TDomain; const APermuted: Boolean;
  const ASplit: Integer): String;
begin
  Result := 'reference-' + DomainName(ADomain);
  if APermuted then
  begin
    Result := Result + '-permuted';
  end;
  Result := Result + '-split-' + IntToStr(ASplit);
end;

procedure AddReferenceFold(var AFolds: TTransferFolds; const ADomain: TDomain;
  const APermuted: Boolean; const ASplit: Integer);
var
  LFirst: Integer;
  LFold: TTransferFold;
  LMatrix: TMatrix;
  LSecond: Integer;
  LTraining: TTraining;
begin
  BuildMatrix(ADomain, LMatrix);
  if APermuted then
  begin
    Require(ADomain = cdBinary, 'Only binary reference cases can be permuted');
    PermuteBinaryMatrix(LMatrix);
  end;
  BuildTraining(LMatrix, ASplit, LTraining);
  LFold := Default(TTransferFold);
  LFold.Name := SplitName(ADomain, APermuted, ASplit);
  LFold.Training := LTraining.Bytes;
  SetLength(LFold.Prompts, CFactorCount);
  SetLength(LFold.Targets, CFactorCount);
  for LFirst := 0 to CFactorCount - 1 do
  begin
    if ASplit = 0 then
    begin
      LSecond := LFirst;
    end
    else
    begin
      LSecond := CFactorCount - 1 - LFirst;
    end;
    LFold.Prompts[LFirst] := LMatrix[LFirst, LSecond].Prompt;
    LFold.Targets[LFirst] := LMatrix[LFirst, LSecond].Output;
  end;
  SetLength(AFolds, Length(AFolds) + 1);
  AFolds[High(AFolds)] := LFold;
end;

function ReferenceFolds: TTransferFolds;
var
  LDomain: TDomain;
  LSplit: Integer;
begin
  Result := nil;
  for LDomain := Low(TDomain) to High(TDomain) do
  begin
    for LSplit := 0 to 1 do
    begin
      AddReferenceFold(Result, LDomain, False, LSplit);
    end;
  end;
  for LSplit := 0 to 1 do
  begin
    AddReferenceFold(Result, cdBinary, True, LSplit);
  end;
  Require(Length(Result) = 8, 'Reference fold count changed');
end;

end.
