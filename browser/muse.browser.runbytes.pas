(*
Copyright (c) 2026 mr-highball
SPDX-License-Identifier: LicenseRef-Muse-NC-1.0
Muse - noncommercial research and use with attribution.
Commercial use requires written permission. See LICENSE and NOTICE.md.
*)
unit muse.browser.runbytes;

{$mode delphi}
{$H+}

interface

type
  TRunExcerpt = record
    BeforeMark: String;
    Mark: String;
    AfterMark: String;
    Clipped: Boolean;
  end;

function FirstRunDifference(const ALeftHex, ARightHex: String): Integer;
function NextRunBlock(const AHex: String; const AShowHex: Boolean;
  var AOffset: Integer): String;
function RunExcerpt(const AHex: String; const ADifference: Integer;
  const AShowHex: Boolean): TRunExcerpt;

implementation

const
  CContextTokens = 12;
  CExcerptBytes = 64;
  CMaximumTokens = (CExcerptBytes * 2) + 8;
  CHexDigits = '0123456789ABCDEF';

type
  TRunToken = record
    ByteStart: Integer;
    ByteLength: Integer;
    Text: String;
  end;
  TRunTokens = array[0..CMaximumTokens - 1] of TRunToken;

function HexNibble(const AValue: Char): Integer;
begin
  if (AValue >= '0') and (AValue <= '9') then
  begin
    Exit(Ord(AValue) - Ord('0'));
  end;
  Result := Ord(AValue) - Ord('A') + 10;
end;

function HexByte(const AHex: String; const AOffset: Integer): Byte;
var
  LIndex: Integer;
begin
  LIndex := (AOffset * 2) + 1;
  Result := Byte((HexNibble(AHex[LIndex]) shl 4) or
    HexNibble(AHex[LIndex + 1]));
end;

function ByteText(const AValue: Byte): String;
begin
  Result := '\x' + CHexDigits[(AValue shr 4) + 1] +
    CHexDigits[(AValue and 15) + 1];
end;

function CodePointText(const ACode: Integer): String;
{$ifdef PAS2JS}
var
  LAdjusted: Integer;
{$endif}
begin
{$ifdef PAS2JS}
  if ACode <= $FFFF then
  begin
    Exit(Chr(ACode));
  end;
  LAdjusted := ACode - $10000;
  Result := Chr($D800 + (LAdjusted shr 10)) +
    Chr($DC00 + (LAdjusted and $3FF));
{$else}
  if ACode <= $7F then
  begin
    Exit(Chr(ACode));
  end;
  if ACode <= $7FF then
  begin
    Exit(Chr($C0 or (ACode shr 6)) + Chr($80 or (ACode and $3F)));
  end;
  if ACode <= $FFFF then
  begin
    Exit(Chr($E0 or (ACode shr 12)) +
      Chr($80 or ((ACode shr 6) and $3F)) + Chr($80 or (ACode and $3F)));
  end;
  Result := Chr($F0 or (ACode shr 18)) +
    Chr($80 or ((ACode shr 12) and $3F)) +
    Chr($80 or ((ACode shr 6) and $3F)) + Chr($80 or (ACode and $3F));
{$endif}
end;

function FirstRunDifference(const ALeftHex, ARightHex: String): Integer;
var
  I: Integer;
  LCommon: Integer;
  LLeftLength: Integer;
  LRightLength: Integer;
begin
  LLeftLength := Length(ALeftHex) div 2;
  LRightLength := Length(ARightHex) div 2;
  LCommon := LLeftLength;
  if LRightLength < LCommon then
  begin
    LCommon := LRightLength;
  end;
  for I := 0 to LCommon - 1 do
  begin
    if (ALeftHex[(I * 2) + 1] <> ARightHex[(I * 2) + 1]) or
        (ALeftHex[(I * 2) + 2] <> ARightHex[(I * 2) + 2]) then
    begin
      Exit(I);
    end;
  end;
  if LLeftLength <> LRightLength then
  begin
    Exit(LCommon);
  end;
  Result := -1;
end;

procedure AddToken(var ATokens: TRunTokens; var ACount: Integer;
  const AStart, ALength: Integer; const AText: String);
begin
  ATokens[ACount].ByteStart := AStart;
  ATokens[ACount].ByteLength := ALength;
  ATokens[ACount].Text := AText;
  Inc(ACount);
end;

function IsContinuation(const AValue: Byte): Boolean;
begin
  Result := (AValue and $C0) = $80;
end;

function AlignedStart(const AHex: String; const AStart: Integer): Integer;
var
  LBack: Integer;
begin
  Result := AStart;
  LBack := 0;
  while (Result > 0) and (LBack < 3) and
      IsContinuation(HexByte(AHex, Result)) do
  begin
    Dec(Result);
    Inc(LBack);
  end;
end;

procedure TextTokens(const AHex: String; const AStart, AEnd: Integer;
  var ATokens: TRunTokens; out ACount: Integer);
var
  I: Integer;
  LB0: Byte;
  LB1: Byte;
  LB2: Byte;
  LB3: Byte;
  LCode: Integer;
  LCount: Integer;
begin
  ACount := 0;
  I := AStart;
  while I < AEnd do
  begin
    LB0 := HexByte(AHex, I);
    LCount := 0;
    LCode := 0;
    if (LB0 >= $20) and (LB0 <= $7E) then
    begin
      LCount := 1;
      LCode := LB0;
    end
    else if (LB0 >= $C2) and (LB0 <= $DF) and (I + 1 < AEnd) then
    begin
      LB1 := HexByte(AHex, I + 1);
      if IsContinuation(LB1) then
      begin
        LCount := 2;
        LCode := ((LB0 and $1F) shl 6) or (LB1 and $3F);
      end;
    end
    else if (LB0 >= $E0) and (LB0 <= $EF) and (I + 2 < AEnd) then
    begin
      LB1 := HexByte(AHex, I + 1);
      LB2 := HexByte(AHex, I + 2);
      LCode := ((LB0 and $0F) shl 12) or ((LB1 and $3F) shl 6) or
        (LB2 and $3F);
      if IsContinuation(LB1) and IsContinuation(LB2) and
          (LCode >= $800) and not ((LCode >= $D800) and (LCode <= $DFFF)) then
      begin
        LCount := 3;
      end;
    end
    else if (LB0 >= $F0) and (LB0 <= $F4) and (I + 3 < AEnd) then
    begin
      LB1 := HexByte(AHex, I + 1);
      LB2 := HexByte(AHex, I + 2);
      LB3 := HexByte(AHex, I + 3);
      LCode := ((LB0 and $07) shl 18) or ((LB1 and $3F) shl 12) or
        ((LB2 and $3F) shl 6) or (LB3 and $3F);
      if IsContinuation(LB1) and IsContinuation(LB2) and
          IsContinuation(LB3) and (LCode >= $10000) and (LCode <= $10FFFF) then
      begin
        LCount := 4;
      end;
    end;
    if LCount = 0 then
    begin
      AddToken(ATokens, ACount, I, 1, ByteText(LB0));
      Inc(I);
    end
    else
    begin
      AddToken(ATokens, ACount, I, LCount, CodePointText(LCode));
      Inc(I, LCount);
    end;
  end;
end;

procedure HexTokens(const AHex: String; const AStart, AEnd: Integer;
  var ATokens: TRunTokens; out ACount: Integer);
var
  I: Integer;
begin
  ACount := 0;
  for I := AStart to AEnd - 1 do
  begin
    AddToken(ATokens, ACount, I, 1, Copy(AHex, (I * 2) + 1, 2));
  end;
end;

function JoinTokens(const ATokens: TRunTokens; const AFirst, ALast: Integer;
  const AHex: Boolean): String;
var
  I: Integer;
begin
  Result := '';
  for I := AFirst to ALast do
  begin
    if AHex and (Result <> '') then
    begin
      Result := Result + ' ';
    end;
    Result := Result + ATokens[I].Text;
  end;
end;

function NextRunBlock(const AHex: String; const AShowHex: Boolean;
  var AOffset: Integer): String;
var
  LCount: Integer;
  LEnd: Integer;
  LTokens: TRunTokens;
begin
  Result := '';
  if (AOffset < 0) or (AOffset >= Length(AHex) div 2) then
  begin
    Exit;
  end;
  LEnd := AOffset + CMaximumTokens - 4;
  if LEnd >= Length(AHex) div 2 then
  begin
    LEnd := Length(AHex) div 2;
  end
  else if not AShowHex then
  begin
    LEnd := AlignedStart(AHex, LEnd);
  end;
  if AShowHex then
  begin
    HexTokens(AHex, AOffset, LEnd, LTokens, LCount);
  end
  else
  begin
    TextTokens(AHex, AOffset, LEnd, LTokens, LCount);
  end;
  Result := JoinTokens(LTokens, 0, LCount - 1, AShowHex);
  AOffset := LEnd;
end;

function RunExcerpt(const AHex: String; const ADifference: Integer;
  const AShowHex: Boolean): TRunExcerpt;
var
  I: Integer;
  LAfterLast: Integer;
  LBeforeFirst: Integer;
  LByteLength: Integer;
  LCount: Integer;
  LMarkIndex: Integer;
  LWindowEnd: Integer;
  LWindowStart: Integer;
  LTokens: TRunTokens;
begin
  Result := Default(TRunExcerpt);
  LByteLength := Length(AHex) div 2;
  if LByteLength = 0 then
  begin
    if ADifference < 0 then
    begin
      Result.BeforeMark := '∅';
    end
    else
    begin
      Result.Mark := 'end';
    end;
    Exit;
  end;
  if ADifference < 0 then
  begin
    LWindowStart := 0;
    LWindowEnd := LByteLength;
    if LWindowEnd > CMaximumTokens then
    begin
      LWindowEnd := CMaximumTokens;
    end;
  end
  else if ADifference >= LByteLength then
  begin
    LWindowStart := LByteLength - CExcerptBytes;
    if LWindowStart < 0 then
    begin
      LWindowStart := 0;
    end;
    LWindowStart := AlignedStart(AHex, LWindowStart);
    LWindowEnd := LByteLength;
  end
  else
  begin
    LWindowStart := ADifference - CExcerptBytes;
    if LWindowStart < 0 then
    begin
      LWindowStart := 0;
    end;
    LWindowStart := AlignedStart(AHex, LWindowStart);
    LWindowEnd := ADifference + CExcerptBytes + 4;
    if LWindowEnd > LByteLength then
    begin
      LWindowEnd := LByteLength;
    end;
  end;
  if AShowHex then
  begin
    HexTokens(AHex, LWindowStart, LWindowEnd, LTokens, LCount);
  end
  else
  begin
    TextTokens(AHex, LWindowStart, LWindowEnd, LTokens, LCount);
  end;
  if ADifference < 0 then
  begin
    if LCount > (CContextTokens * 2) + 1 then
    begin
      Result.Clipped := True;
      Result.BeforeMark := JoinTokens(LTokens, 0, CContextTokens * 2,
        AShowHex) + '…';
    end
    else
    begin
      Result.BeforeMark := JoinTokens(LTokens, 0, LCount - 1, AShowHex);
    end;
    Exit;
  end;
  if ADifference >= LByteLength then
  begin
    LBeforeFirst := LCount - CContextTokens;
    if LBeforeFirst < 0 then
    begin
      LBeforeFirst := 0;
    end;
    Result.BeforeMark := JoinTokens(LTokens, LBeforeFirst,
      LCount - 1, AShowHex);
    if LWindowStart > 0 then
    begin
      Result.Clipped := True;
      Result.BeforeMark := '…' + Result.BeforeMark;
    end;
    if AShowHex and (Result.BeforeMark <> '') then
    begin
      Result.BeforeMark := Result.BeforeMark + ' ';
    end;
    Result.Mark := 'end';
    Exit;
  end;
  LMarkIndex := 0;
  for I := 0 to LCount - 1 do
  begin
    if (ADifference >= LTokens[I].ByteStart) and
        (ADifference < LTokens[I].ByteStart + LTokens[I].ByteLength) then
    begin
      LMarkIndex := I;
      Break;
    end;
  end;
  LBeforeFirst := LMarkIndex - CContextTokens;
  if LBeforeFirst < 0 then
  begin
    LBeforeFirst := 0;
  end;
  LAfterLast := LMarkIndex + CContextTokens;
  if LAfterLast >= LCount then
  begin
    LAfterLast := LCount - 1;
  end;
  Result.BeforeMark := JoinTokens(LTokens, LBeforeFirst, LMarkIndex - 1, AShowHex);
  Result.Mark := LTokens[LMarkIndex].Text;
  Result.AfterMark := JoinTokens(LTokens, LMarkIndex + 1, LAfterLast, AShowHex);
  if (LBeforeFirst > 0) or (LWindowStart > 0) then
  begin
    Result.Clipped := True;
    Result.BeforeMark := '…' + Result.BeforeMark;
  end;
  if (LAfterLast < LCount - 1) or (LWindowEnd < LByteLength) then
  begin
    Result.Clipped := True;
    Result.AfterMark := Result.AfterMark + '…';
  end;
  if AShowHex and (Result.BeforeMark <> '') then
  begin
    Result.BeforeMark := Result.BeforeMark + ' ';
  end;
  if AShowHex and (Result.AfterMark <> '') then
  begin
    Result.AfterMark := ' ' + Result.AfterMark;
  end;
end;

end.
