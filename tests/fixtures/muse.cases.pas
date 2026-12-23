(*
Copyright (c) 2026 mr-highball
SPDX-License-Identifier: LicenseRef-Muse-NC-1.0
Muse - noncommercial research and use with attribution.
Commercial use requires written permission. See LICENSE and NOTICE.md.
*)
unit muse.cases;

{$mode delphi}
{$H+}

interface

uses
  muse.baseline;

const
  BaselineCaseCount = 5;

function BaselineCase(const AIndex: Integer): TBaselineRequest;
function BaselineExpectedByte(const AIndex: Integer): Byte;
function BaselineAlternativeByte(const AIndex: Integer): Byte;

implementation

uses
  SysUtils;

function Bytes(const AValues: array of Byte): TBytes;
var
  LIndex: Integer;
begin
  Result := nil;
  SetLength(Result, Length(AValues));
  for LIndex := 0 to High(AValues) do
  begin
    Result[LIndex] := AValues[LIndex];
  end;
end;

function TextBytes(const AValue: RawByteString): TBytes;
var
  LIndex: Integer;
begin
  Result := nil;
  SetLength(Result, Length(AValue));
  for LIndex := 1 to Length(AValue) do
  begin
    Result[LIndex - 1] := Ord(AValue[LIndex]);
  end;
end;

procedure AddSample(var ASamples: TMuseByteSamples; const ABytes: TBytes);
var
  LIndex: Integer;
begin
  LIndex := Length(ASamples);
  SetLength(ASamples, LIndex + 1);
  ASamples[LIndex] := ABytes;
end;

function BaselineCase(const AIndex: Integer): TBaselineRequest;
begin
  Result := Default(TBaselineRequest);
  Result.ModelRevision := 'fixtures.v1';
  Result.Order := 3;
  Result.Seed := 42;
  Result.MaxBacktracks := 64;
  case AIndex of
    0, 1:
    begin
      Result.FixtureId := 'crane-' + IntToStr(AIndex);
      AddSample(Result.Training, TextBytes('At the marsh the crane s'));
      AddSample(Result.Training, TextBytes('At the site the crane l'));
      AddSample(Result.Training, TextBytes('Near the marsh the crane s'));
      AddSample(Result.Training, TextBytes('Near the site the crane l'));
      if AIndex = 0 then
      begin
        Result.VisiblePrefix := TextBytes('Beyond the marsh the crane ');
      end
      else
      begin
        Result.VisiblePrefix := TextBytes('Beyond the site the crane ');
      end;
    end;
    2, 3:
    begin
      Result.FixtureId := 'history-' + IntToStr(AIndex);
      AddSample(Result.Training, TextBytes('An amber key. Which key? >a'));
      AddSample(Result.Training, TextBytes('A blue key. Which key? >b'));
      AddSample(Result.Training, TextBytes('Use amber. Which key? >a'));
      AddSample(Result.Training, TextBytes('Use blue. Which key? >b'));
      if AIndex = 2 then
      begin
        Result.VisiblePrefix := TextBytes('I chose amber. Which key? >');
      end
      else
      begin
        Result.VisiblePrefix := TextBytes('I chose blue. Which key? >');
      end;
    end;
    4:
    begin
      Result.FixtureId := 'binary-two-cue.v1';
      AddSample(Result.Training, Bytes([$00, $A0, $10, $B0, $FE, $FF, $7F]));
      AddSample(Result.Training, Bytes([$00, $A0, $11, $B0, $FE, $FF, $80]));
      AddSample(Result.Training, Bytes([$01, $A0, $10, $B0, $FE, $FF, $80]));
      AddSample(Result.Training, Bytes([$01, $A0, $11, $B0, $FE, $FF, $7F]));
      Result.VisiblePrefix := Bytes([$00, $C1, $11, $D1, $FE, $FF]);
    end;
  else
    raise ERangeError.CreateFmt('Unknown baseline case [%d]', [AIndex]);
  end;
end;

function BaselineExpectedByte(const AIndex: Integer): Byte;
const
  CExpected: array[0..BaselineCaseCount - 1] of Byte =
    (Ord('s'), Ord('l'), Ord('a'), Ord('b'), $80);
begin
  Result := CExpected[AIndex];
end;

function BaselineAlternativeByte(const AIndex: Integer): Byte;
const
  CAlternative: array[0..BaselineCaseCount - 1] of Byte =
    (Ord('l'), Ord('s'), Ord('b'), Ord('a'), $7F);
begin
  Result := CAlternative[AIndex];
end;

end.
