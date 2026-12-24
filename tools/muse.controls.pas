(*
Copyright (c) 2026 mr-highball
SPDX-License-Identifier: LicenseRef-Muse-NC-1.0
Muse - noncommercial research and use with attribution.
Commercial use requires written permission. See LICENSE and NOTICE.md.
*)
unit muse.controls;

{$mode delphi}
{$H+}

interface

uses
  muse.model;

procedure BuildControls(const ABinary: Boolean; out ATraining,
  APrompts: TMuseSpans; out AReferences: RawByteString);

implementation

uses
  SysUtils;

const
  TrainingCount = 512;
  ValidationCount = 256;
  PromptLength = 16;

function StructuredPrompt(const AIdentifier, ACombination: Integer): RawByteString;
var
  LKind: AnsiChar;
  LLane: AnsiChar;
begin
  if (ACombination and 1) = 0 then
  begin
    LKind := 'A';
  end
  else
  begin
    LKind := 'B';
  end;
  LLane := AnsiChar(Ord('0') + ((ACombination shr 1) and 1));
  Result := RawByteString(Format('<r%.4d|kind=%s%s>x',
    [AIdentifier, String(LKind), String(LLane)]));
end;

function BinaryPrompt(const AIdentifier, ACombination: Integer): RawByteString;
var
  LIndex: Integer;
begin
  SetLength(Result, PromptLength);
  Result[1] := #$00;
  Result[2] := #$FF;
  Result[3] := AnsiChar((AIdentifier shr 8) and $FF);
  Result[4] := AnsiChar(AIdentifier and $FF);
  for LIndex := 5 to 12 do
  begin
    Result[LIndex] := AnsiChar(
      (AIdentifier * (2 * LIndex + 1) + LIndex * 29) and $FF);
  end;
  Result[13] := #$F0;
  if (ACombination and 1) = 0 then
  begin
    Result[14] := #$11;
  end
  else
  begin
    Result[14] := #$22;
  end;
  if (ACombination and 2) = 0 then
  begin
    Result[15] := #$00;
  end
  else
  begin
    Result[15] := #$FF;
  end;
  Result[16] := #$FE;
end;

function ReferenceByte(const ABinary: Boolean;
  const ACombination: Integer): AnsiChar;
var
  LFirst: Boolean;
  LSecond: Boolean;
begin
  LFirst := (ACombination and 1) <> 0;
  LSecond := (ACombination and 2) <> 0;
  if ABinary then
  begin
    if LFirst <> LSecond then
    begin
      Exit(#$80);
    end;
    Exit(#$01);
  end;
  if LFirst <> LSecond then
  begin
    Exit('Y');
  end;
  Result := 'N';
end;

function ControlPrompt(const ABinary: Boolean; const AIdentifier,
  ACombination: Integer): RawByteString;
begin
  if ABinary then
  begin
    Exit(BinaryPrompt(AIdentifier, ACombination));
  end;
  Result := StructuredPrompt(AIdentifier, ACombination);
end;

function TrainingRecord(const ABinary: Boolean; const AIdentifier,
  ACombination: Integer): RawByteString;
begin
  Result := ControlPrompt(ABinary, AIdentifier, ACombination) +
    ReferenceByte(ABinary, ACombination);
  if ABinary then
  begin
    Result := Result + #$00#$7F#$FF;
  end
  else
  begin
    Result := Result + '</r>';
  end;
end;

procedure ValidateControls(const ATraining, APrompts: TMuseSpans;
  const AReferences: RawByteString);
var
  LPrompt: Integer;
  LEarlier: Integer;
  LTraining: Integer;
begin
  if (Length(ATraining) <> TrainingCount) or
    (Length(APrompts) <> ValidationCount) or
    (Length(AReferences) <> ValidationCount) then
  begin
    raise EInvalidOpException.Create('Invalid control set size');
  end;
  for LTraining := 0 to High(ATraining) do
  begin
    for LEarlier := 0 to LTraining - 1 do
    begin
      if ATraining[LEarlier] = ATraining[LTraining] then
      begin
        raise EInvalidOpException.Create('Duplicate control training record');
      end;
    end;
  end;
  for LPrompt := 0 to High(APrompts) do
  begin
    if Length(APrompts[LPrompt]) <> PromptLength then
    begin
      raise EInvalidOpException.Create('Invalid control prompt length');
    end;
    for LEarlier := 0 to LPrompt - 1 do
    begin
      if APrompts[LEarlier] = APrompts[LPrompt] then
      begin
        raise EInvalidOpException.Create('Duplicate control prompt');
      end;
    end;
    for LTraining := 0 to High(ATraining) do
    begin
      if Pos(APrompts[LPrompt], ATraining[LTraining]) > 0 then
      begin
        raise EInvalidOpException.Create('Control prompt leaked into training');
      end;
    end;
  end;
end;

procedure BuildControls(const ABinary: Boolean; out ATraining,
  APrompts: TMuseSpans; out AReferences: RawByteString);
const
  CValidationIdentifierStart = 4096;
var
  LIndex: Integer;
  LCombination: Integer;
begin
  SetLength(ATraining, TrainingCount);
  for LIndex := 0 to High(ATraining) do
  begin
    LCombination := LIndex and 3;
    { Each identifier occurs with all four combinations. }
    ATraining[LIndex] := TrainingRecord(ABinary, LIndex div 4, LCombination);
  end;

  SetLength(APrompts, ValidationCount);
  SetLength(AReferences, ValidationCount);
  for LIndex := 0 to High(APrompts) do
  begin
    LCombination := LIndex and 3;
    APrompts[LIndex] := ControlPrompt(ABinary,
      CValidationIdentifierStart + LIndex div 4, LCombination);
    { Change the separator directly before the useful suffix. Even an
      identifier with familiar trailing digits cannot extend the match. }
    if ABinary then
    begin
      APrompts[LIndex][13] := #$F1;
    end
    else
    begin
      APrompts[LIndex][12] := ':';
    end;
    AReferences[LIndex + 1] := ReferenceByte(ABinary, LCombination);
  end;

  ValidateControls(ATraining, APrompts, AReferences);
end;

end.
