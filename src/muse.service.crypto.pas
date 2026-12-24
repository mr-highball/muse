(*
Copyright (c) 2026 mr-highball
SPDX-License-Identifier: LicenseRef-Muse-NC-1.0
Muse - noncommercial research and use with attribution.
Commercial use requires written permission. See LICENSE and NOTICE.md.
*)
unit muse.service.crypto;

{$mode delphi}
{$H+}

interface

uses
  SysUtils;

const
  Argon2idVersion = 19;
  DefaultArgon2idMemoryKiB = 19456;
  DefaultArgon2idIterations = 2;
  DefaultArgon2idParallelism = 1;
  DefaultArgon2idSaltBytes = 16;
  DefaultArgon2idTagBytes = 32;

type
  IMusePasswordHasher = interface
    ['{6D9F44A1-8B53-4E12-A3D0-71A53288C6F2}']
    function HashPassword(const APassword: String;
      out AEncoded, AError: String): Boolean;
    function VerifyPassword(const APassword,
      AEncoded: String): Boolean;
  end;

  TArgon2idPasswordHasher = class(TInterfacedObject, IMusePasswordHasher)
  private
    FMemoryKiB: Cardinal;
    FIterations: Cardinal;
    FParallelism: Cardinal;
    FSaltBytes: Integer;
    FTagBytes: Integer;
  public
    constructor Create(
      const AMemoryKiB: Cardinal = DefaultArgon2idMemoryKiB;
      const AIterations: Cardinal = DefaultArgon2idIterations;
      const AParallelism: Cardinal = DefaultArgon2idParallelism;
      const ASaltBytes: Integer = DefaultArgon2idSaltBytes;
      const ATagBytes: Integer = DefaultArgon2idTagBytes);
    function HashPassword(const APassword: String;
      out AEncoded, AError: String): Boolean;
    function VerifyPassword(const APassword,
      AEncoded: String): Boolean;
  end;

function CryptoRandomBytes(const ACount: Integer; out ABytes: TBytes;
  out AError: String): Boolean;
function CryptoRandomHex(const AByteCount: Integer; out AHex,
  AError: String): Boolean;
function ConstantTimeEquals(const ALeft,
  ARight: TBytes): Boolean; overload;
function ConstantTimeEquals(const ALeft,
  ARight: String): Boolean; overload;
function Sha256Hex(const ABytes: TBytes): String; overload;
function Sha256Hex(const AText: String): String; overload;
function BytesToHexLower(const ABytes: TBytes): String;
function Blake2bHash(const AInput: TBytes; const AOutLen: Integer;
  out AOut: TBytes): Boolean;
function Argon2idRaw(const APassword, ASalt, ASecret,
  AAssociatedData: TBytes; const AParallelism, ATagLength, AMemoryKiB,
  AIterations: Cardinal; out AOut: TBytes; out AError: String): Boolean;
function MuseArgon2idHash(const APassword, ASalt, ASecret,
  AAssociatedData: TBytes; const AParallelism, ATagLength, AMemoryKiB,
  AIterations: Cardinal; out AOut: TBytes; out AError: String): Boolean;
function Base64EncodeNoPad(const ABytes: TBytes): String;
function Base64DecodeNoPad(const AText: String;
  out ABytes: TBytes): Boolean;

implementation

uses
  {$IFDEF MSWINDOWS}
  Windows,
  {$ELSE}
  BaseUnix,
  {$ENDIF}
  Classes,
  argo.hash;

const
  CArgon2TypeId = 2;
  CSyncPoints = 4;
  CBlockWords = 128;
  CBlockBytes = 1024;
  CBlake2bIV: array[0..7] of QWord = (
    QWord($6A09E667F3BCC908), QWord($BB67AE8584CAA73B),
    QWord($3C6EF372FE94F82B), QWord($A54FF53A5F1D36F1),
    QWord($510E527FADE682D1), QWord($9B05688C2B3E6C1F),
    QWord($1F83D9ABFB41BD6B), QWord($5BE0CD19137E2179)
  );
  CBlake2bSigma: array[0..11, 0..15] of Byte = (
    (0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15),
    (14, 10, 4, 8, 9, 15, 13, 6, 1, 12, 0, 2, 11, 7, 5, 3),
    (11, 8, 12, 0, 5, 2, 15, 13, 10, 14, 3, 6, 7, 1, 9, 4),
    (7, 9, 3, 1, 13, 12, 11, 14, 2, 6, 5, 10, 4, 0, 15, 8),
    (9, 0, 5, 7, 2, 4, 10, 15, 14, 1, 11, 12, 6, 8, 3, 13),
    (2, 12, 6, 10, 0, 11, 8, 3, 4, 13, 7, 5, 15, 14, 1, 9),
    (12, 5, 1, 15, 14, 13, 4, 10, 0, 7, 6, 3, 9, 2, 8, 11),
    (13, 11, 7, 14, 12, 1, 3, 9, 5, 0, 15, 4, 8, 6, 2, 10),
    (6, 15, 14, 9, 11, 3, 0, 8, 12, 2, 13, 7, 1, 4, 10, 5),
    (10, 2, 8, 4, 7, 6, 1, 5, 15, 11, 9, 14, 3, 12, 13, 0),
    (0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15),
    (14, 10, 4, 8, 9, 15, 13, 6, 1, 12, 0, 2, 11, 7, 5, 3)
  );
  CBase64Chars: String =
    'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/';

type
  TArgonBlock = array[0..CBlockWords - 1] of QWord;
  TBlakeState = array[0..7] of QWord;
  TBlakeBlock = array[0..15] of QWord;

{$IFDEF MSWINDOWS}
const
  CBcryptUseSystemPreferredRng = $00000002;

function BCryptGenRandom(AAlgorithm: Pointer; ABuffer: PByte;
  ACount: ULONG; AFlags: ULONG): LongInt; stdcall;
  external 'bcrypt.dll' name 'BCryptGenRandom';
{$ENDIF}

function BytesToHexLower(const ABytes: TBytes): String;
const
  CHex: array[0..15] of Char = '0123456789abcdef';
var
  LIndex: Integer;
begin
  SetLength(Result, Length(ABytes) * 2);
  for LIndex := 0 to High(ABytes) do
  begin
    Result[LIndex * 2 + 1] := CHex[ABytes[LIndex] shr 4];
    Result[LIndex * 2 + 2] := CHex[ABytes[LIndex] and $0F];
  end;
end;

function Utf8Bytes(const AText: String): TBytes;
var
  LRaw: RawByteString;
begin
  Result := nil;
  LRaw := UTF8Encode(AText);
  SetLength(Result, Length(LRaw));
  if Length(LRaw) > 0 then
  begin
    Move(LRaw[1], Result[0], Length(LRaw));
  end;
end;

function Sha256Hex(const ABytes: TBytes): String;
begin
  Result := ArgoSha256(ABytes);
end;

function Sha256Hex(const AText: String): String;
begin
  Result := ArgoSha256(Utf8Bytes(AText));
end;

function CryptoRandomBytes(const ACount: Integer; out ABytes: TBytes;
  out AError: String): Boolean;
{$IFNDEF MSWINDOWS}
var
  LFd: cint;
  LGot: ssize_t;
  LOffset: Integer;
{$ENDIF}
begin
  ABytes := nil;
  AError := '';
  if ACount < 0 then
  begin
    AError := 'Random byte count must be nonnegative';
    Exit(False);
  end;
  if ACount = 0 then
  begin
    Exit(True);
  end;
  SetLength(ABytes, ACount);
  {$IFDEF MSWINDOWS}
  if BCryptGenRandom(nil, @ABytes[0], ULONG(ACount),
      CBcryptUseSystemPreferredRng) <> 0 then
  begin
    ABytes := nil;
    AError := 'OS random generator failed';
    Exit(False);
  end;
  Result := True;
  {$ELSE}
  LFd := fpOpen('/dev/urandom', O_RdOnly);
  if LFd < 0 then
  begin
    ABytes := nil;
    AError := 'Could not open /dev/urandom';
    Exit(False);
  end;
  try
    LOffset := 0;
    while LOffset < ACount do
    begin
      LGot := fpRead(LFd, @ABytes[LOffset], ACount - LOffset);
      if LGot <= 0 then
      begin
        ABytes := nil;
        AError := 'Short read from /dev/urandom';
        Exit(False);
      end;
      Inc(LOffset, Integer(LGot));
    end;
    Result := True;
  finally
    fpClose(LFd);
  end;
  {$ENDIF}
end;

function CryptoRandomHex(const AByteCount: Integer; out AHex,
  AError: String): Boolean;
var
  LBytes: TBytes;
begin
  AHex := '';
  Result := CryptoRandomBytes(AByteCount, LBytes, AError);
  if Result then
  begin
    AHex := BytesToHexLower(LBytes);
  end;
end;

function ConstantTimeEquals(const ALeft, ARight: TBytes): Boolean;
var
  LDiff: Byte;
  LIndex: Integer;
begin
  if Length(ALeft) <> Length(ARight) then
  begin
    Exit(False);
  end;
  LDiff := 0;
  for LIndex := 0 to High(ALeft) do
  begin
    LDiff := LDiff or (ALeft[LIndex] xor ARight[LIndex]);
  end;
  Result := LDiff = 0;
end;

function ConstantTimeEquals(const ALeft, ARight: String): Boolean;
begin
  Result := ConstantTimeEquals(Utf8Bytes(ALeft), Utf8Bytes(ARight));
end;

function Base64EncodeNoPad(const ABytes: TBytes): String;
var
  LB0: Byte;
  LB1: Byte;
  LB2: Byte;
  LIndex: Integer;
  LLen: Integer;
  LOut: Integer;
begin
  LLen := Length(ABytes);
  if LLen = 0 then
  begin
    Exit('');
  end;
  SetLength(Result, ((LLen div 3) * 4) +
    Ord((LLen mod 3) = 1) * 2 + Ord((LLen mod 3) = 2) * 3);
  LIndex := 0;
  LOut := 1;
  while LIndex < LLen do
  begin
    LB0 := ABytes[LIndex];
    Result[LOut] := CBase64Chars[(LB0 shr 2) + 1];
    Inc(LOut);
    if LIndex + 1 < LLen then
    begin
      LB1 := ABytes[LIndex + 1];
      Result[LOut] := CBase64Chars[(((LB0 and $03) shl 4) or (LB1 shr 4)) + 1];
      Inc(LOut);
      if LIndex + 2 < LLen then
      begin
        LB2 := ABytes[LIndex + 2];
        Result[LOut] := CBase64Chars[
          (((LB1 and $0F) shl 2) or (LB2 shr 6)) + 1];
        Inc(LOut);
        Result[LOut] := CBase64Chars[(LB2 and $3F) + 1];
        Inc(LOut);
      end
      else
      begin
        Result[LOut] := CBase64Chars[((LB1 and $0F) shl 2) + 1];
        Inc(LOut);
      end;
    end
    else
    begin
      Result[LOut] := CBase64Chars[((LB0 and $03) shl 4) + 1];
      Inc(LOut);
    end;
    Inc(LIndex, 3);
  end;
end;

function Base64CharValue(const AChar: Char): Integer;
begin
  if (AChar >= 'A') and (AChar <= 'Z') then
  begin
    Exit(Ord(AChar) - Ord('A'));
  end;
  if (AChar >= 'a') and (AChar <= 'z') then
  begin
    Exit(Ord(AChar) - Ord('a') + 26);
  end;
  if (AChar >= '0') and (AChar <= '9') then
  begin
    Exit(Ord(AChar) - Ord('0') + 52);
  end;
  if AChar = '+' then
  begin
    Exit(62);
  end;
  if AChar = '/' then
  begin
    Exit(63);
  end;
  Result := -1;
end;

function Base64DecodeNoPad(const AText: String; out ABytes: TBytes): Boolean;
var
  LAccum: Cardinal;
  LBits: Integer;
  LIndex: Integer;
  LOut: Integer;
  LVal: Integer;
begin
  ABytes := nil;
  if (Length(AText) mod 4) = 1 then
  begin
    Exit(False);
  end;
  SetLength(ABytes, (Length(AText) * 3) div 4);
  LAccum := 0;
  LBits := 0;
  LOut := 0;
  for LIndex := 1 to Length(AText) do
  begin
    LVal := Base64CharValue(AText[LIndex]);
    if LVal < 0 then
    begin
      ABytes := nil;
      Exit(False);
    end;
    LAccum := (LAccum shl 6) or Cardinal(LVal);
    Inc(LBits, 6);
    if LBits >= 8 then
    begin
      Dec(LBits, 8);
      ABytes[LOut] := Byte((LAccum shr LBits) and $FF);
      Inc(LOut);
    end;
  end;
  if (LBits > 0) and ((LAccum and ((Cardinal(1) shl LBits) - 1)) <> 0) then
  begin
    ABytes := nil;
    Exit(False);
  end;
  SetLength(ABytes, LOut);
  Result := True;
end;

{$PUSH}
{$Q-}
{$R-}

function RotRight64(const AValue: QWord; const AShift: Byte): QWord; inline;
begin
  Result := (AValue shr AShift) or (AValue shl (64 - AShift));
end;

function LoadLE64(const ABytes: TBytes; const AOffset: Integer): QWord; inline;
begin
  Result :=
    QWord(ABytes[AOffset]) or
    (QWord(ABytes[AOffset + 1]) shl 8) or
    (QWord(ABytes[AOffset + 2]) shl 16) or
    (QWord(ABytes[AOffset + 3]) shl 24) or
    (QWord(ABytes[AOffset + 4]) shl 32) or
    (QWord(ABytes[AOffset + 5]) shl 40) or
    (QWord(ABytes[AOffset + 6]) shl 48) or
    (QWord(ABytes[AOffset + 7]) shl 56);
end;

procedure StoreLE64(var ABytes: TBytes; const AOffset: Integer;
  const AValue: QWord); inline;
var
  LIndex: Integer;
begin
  for LIndex := 0 to 7 do
  begin
    if AOffset + LIndex < Length(ABytes) then
    begin
      ABytes[AOffset + LIndex] := Byte((AValue shr (LIndex * 8)) and $FF);
    end;
  end;
end;

procedure AppendLE32(var ABytes: TBytes; var ALen: Integer;
  const AValue: Cardinal);
begin
  if ALen + 4 > Length(ABytes) then
  begin
    SetLength(ABytes, ALen * 2 + 64);
  end;
  ABytes[ALen] := Byte(AValue and $FF);
  ABytes[ALen + 1] := Byte((AValue shr 8) and $FF);
  ABytes[ALen + 2] := Byte((AValue shr 16) and $FF);
  ABytes[ALen + 3] := Byte((AValue shr 24) and $FF);
  Inc(ALen, 4);
end;

procedure AppendBytes(var ABytes: TBytes; var ALen: Integer;
  const ASource: TBytes);
begin
  if Length(ASource) = 0 then
  begin
    Exit;
  end;
  if ALen + Length(ASource) > Length(ABytes) then
  begin
    SetLength(ABytes, (ALen + Length(ASource)) * 2);
  end;
  Move(ASource[0], ABytes[ALen], Length(ASource));
  Inc(ALen, Length(ASource));
end;

procedure Blake2bG(var AV: TBlakeBlock; const AA, AB, AC, AD: Integer;
  const AX, AY: QWord); inline;
begin
  AV[AA] := AV[AA] + AV[AB] + AX;
  AV[AD] := RotRight64(AV[AD] xor AV[AA], 32);
  AV[AC] := AV[AC] + AV[AD];
  AV[AB] := RotRight64(AV[AB] xor AV[AC], 24);
  AV[AA] := AV[AA] + AV[AB] + AY;
  AV[AD] := RotRight64(AV[AD] xor AV[AA], 16);
  AV[AC] := AV[AC] + AV[AD];
  AV[AB] := RotRight64(AV[AB] xor AV[AC], 63);
end;

procedure Blake2bCompress(var AH: TBlakeState; const AM: TBlakeBlock;
  const AT0, AT1: QWord; const ALast: Boolean);
var
  LIndex: Integer;
  LRound: Integer;
  LV: TBlakeBlock;
begin
  for LIndex := 0 to 7 do
  begin
    LV[LIndex] := AH[LIndex];
    LV[LIndex + 8] := CBlake2bIV[LIndex];
  end;
  LV[12] := LV[12] xor AT0;
  LV[13] := LV[13] xor AT1;
  if ALast then
  begin
    LV[14] := LV[14] xor (not QWord(0));
  end;
  for LRound := 0 to 11 do
  begin
    Blake2bG(LV, 0, 4, 8, 12, AM[CBlake2bSigma[LRound, 0]],
      AM[CBlake2bSigma[LRound, 1]]);
    Blake2bG(LV, 1, 5, 9, 13, AM[CBlake2bSigma[LRound, 2]],
      AM[CBlake2bSigma[LRound, 3]]);
    Blake2bG(LV, 2, 6, 10, 14, AM[CBlake2bSigma[LRound, 4]],
      AM[CBlake2bSigma[LRound, 5]]);
    Blake2bG(LV, 3, 7, 11, 15, AM[CBlake2bSigma[LRound, 6]],
      AM[CBlake2bSigma[LRound, 7]]);
    Blake2bG(LV, 0, 5, 10, 15, AM[CBlake2bSigma[LRound, 8]],
      AM[CBlake2bSigma[LRound, 9]]);
    Blake2bG(LV, 1, 6, 11, 12, AM[CBlake2bSigma[LRound, 10]],
      AM[CBlake2bSigma[LRound, 11]]);
    Blake2bG(LV, 2, 7, 8, 13, AM[CBlake2bSigma[LRound, 12]],
      AM[CBlake2bSigma[LRound, 13]]);
    Blake2bG(LV, 3, 4, 9, 14, AM[CBlake2bSigma[LRound, 14]],
      AM[CBlake2bSigma[LRound, 15]]);
  end;
  for LIndex := 0 to 7 do
  begin
    AH[LIndex] := AH[LIndex] xor LV[LIndex] xor LV[LIndex + 8];
  end;
end;

function Blake2bHash(const AInput: TBytes; const AOutLen: Integer;
  out AOut: TBytes): Boolean;
var
  LBuf: TBytes;
  LH: TBlakeState;
  LIndex: Integer;
  LM: TBlakeBlock;
  LOffset: Integer;
  LRemain: Integer;
  LT0: QWord;
  LT1: QWord;
begin
  AOut := nil;
  if (AOutLen < 1) or (AOutLen > 64) then
  begin
    Exit(False);
  end;
  for LIndex := 0 to 7 do
  begin
    LH[LIndex] := CBlake2bIV[LIndex];
  end;
  LH[0] := LH[0] xor $01010000 xor QWord(AOutLen);
  LT0 := 0;
  LT1 := 0;
  LOffset := 0;
  while Length(AInput) - LOffset > 128 do
  begin
    for LIndex := 0 to 15 do
    begin
      LM[LIndex] := LoadLE64(AInput, LOffset + LIndex * 8);
    end;
    Inc(LT0, 128);
    if LT0 < 128 then
    begin
      Inc(LT1);
    end;
    Blake2bCompress(LH, LM, LT0, LT1, False);
    Inc(LOffset, 128);
  end;
  LRemain := Length(AInput) - LOffset;
  SetLength(LBuf, 128);
  FillChar(LBuf[0], 128, 0);
  if LRemain > 0 then
  begin
    Move(AInput[LOffset], LBuf[0], LRemain);
  end;
  for LIndex := 0 to 15 do
  begin
    LM[LIndex] := LoadLE64(LBuf, LIndex * 8);
  end;
  Inc(LT0, QWord(LRemain));
  if LT0 < QWord(LRemain) then
  begin
    Inc(LT1);
  end;
  Blake2bCompress(LH, LM, LT0, LT1, True);
  SetLength(AOut, AOutLen);
  for LIndex := 0 to 7 do
  begin
    StoreLE64(AOut, LIndex * 8, LH[LIndex]);
  end;
  Result := True;
end;

function Blake2bLong(const AInput: TBytes; const AOutLen: Cardinal;
  out AOut: TBytes): Boolean;
var
  LBuf: TBytes;
  LChunk: TBytes;
  LLen: Integer;
  LNext: TBytes;
  LOffset: Integer;
  LRemaining: Cardinal;
begin
  AOut := nil;
  if AOutLen < 1 then
  begin
    Exit(False);
  end;
  LBuf := nil;
  LLen := 0;
  AppendLE32(LBuf, LLen, AOutLen);
  AppendBytes(LBuf, LLen, AInput);
  SetLength(LBuf, LLen);
  if AOutLen <= 64 then
  begin
    Exit(Blake2bHash(LBuf, Integer(AOutLen), AOut));
  end;
  SetLength(AOut, AOutLen);
  if not Blake2bHash(LBuf, 64, LChunk) then
  begin
    AOut := nil;
    Exit(False);
  end;
  Move(LChunk[0], AOut[0], 32);
  LOffset := 32;
  LRemaining := AOutLen - 32;
  while LRemaining > 64 do
  begin
    if not Blake2bHash(LChunk, 64, LNext) then
    begin
      AOut := nil;
      Exit(False);
    end;
    LChunk := LNext;
    Move(LChunk[0], AOut[LOffset], 32);
    Inc(LOffset, 32);
    Dec(LRemaining, 32);
  end;
  if not Blake2bHash(LChunk, Integer(LRemaining), LNext) then
  begin
    AOut := nil;
    Exit(False);
  end;
  Move(LNext[0], AOut[LOffset], LRemaining);
  Result := True;
end;

procedure Argon2GB(var AA, AB, AC, AD: QWord); inline;
var
  LLowA: QWord;
  LLowB: QWord;
  LLowC: QWord;
  LLowD: QWord;
begin
  LLowA := AA and $FFFFFFFF;
  LLowB := AB and $FFFFFFFF;
  AA := AA + AB + (QWord(2) * LLowA * LLowB);
  AD := RotRight64(AD xor AA, 32);

  LLowC := AC and $FFFFFFFF;
  LLowD := AD and $FFFFFFFF;
  AC := AC + AD + (QWord(2) * LLowC * LLowD);
  AB := RotRight64(AB xor AC, 24);

  LLowA := AA and $FFFFFFFF;
  LLowB := AB and $FFFFFFFF;
  AA := AA + AB + (QWord(2) * LLowA * LLowB);
  AD := RotRight64(AD xor AA, 16);

  LLowC := AC and $FFFFFFFF;
  LLowD := AD and $FFFFFFFF;
  AC := AC + AD + (QWord(2) * LLowC * LLowD);
  AB := RotRight64(AB xor AC, 63);
end;

procedure Argon2P(var AV0, AV1, AV2, AV3, AV4, AV5, AV6, AV7, AV8, AV9,
  AV10, AV11, AV12, AV13, AV14, AV15: QWord); inline;
begin
  Argon2GB(AV0, AV4, AV8, AV12);
  Argon2GB(AV1, AV5, AV9, AV13);
  Argon2GB(AV2, AV6, AV10, AV14);
  Argon2GB(AV3, AV7, AV11, AV15);
  Argon2GB(AV0, AV5, AV10, AV15);
  Argon2GB(AV1, AV6, AV11, AV12);
  Argon2GB(AV2, AV7, AV8, AV13);
  Argon2GB(AV3, AV4, AV9, AV14);
end;

procedure Argon2Compress(const AX, AY: TArgonBlock; var AOut: TArgonBlock;
  const AXorOut: Boolean);
var
  LBase: Integer;
  LIndex: Integer;
  LR: TArgonBlock;
  LZ: TArgonBlock;
begin
  for LIndex := 0 to CBlockWords - 1 do
  begin
    LR[LIndex] := AX[LIndex] xor AY[LIndex];
    LZ[LIndex] := LR[LIndex];
  end;
  for LIndex := 0 to 7 do
  begin
    LBase := LIndex * 16;
    Argon2P(
      LZ[LBase], LZ[LBase + 1], LZ[LBase + 2], LZ[LBase + 3],
      LZ[LBase + 4], LZ[LBase + 5], LZ[LBase + 6], LZ[LBase + 7],
      LZ[LBase + 8], LZ[LBase + 9], LZ[LBase + 10], LZ[LBase + 11],
      LZ[LBase + 12], LZ[LBase + 13], LZ[LBase + 14], LZ[LBase + 15]);
  end;
  for LIndex := 0 to 7 do
  begin
    LBase := LIndex * 2;
    Argon2P(
      LZ[LBase], LZ[LBase + 1], LZ[LBase + 16], LZ[LBase + 17],
      LZ[LBase + 32], LZ[LBase + 33], LZ[LBase + 48], LZ[LBase + 49],
      LZ[LBase + 64], LZ[LBase + 65], LZ[LBase + 80], LZ[LBase + 81],
      LZ[LBase + 96], LZ[LBase + 97], LZ[LBase + 112], LZ[LBase + 113]);
  end;
  if AXorOut then
  begin
    for LIndex := 0 to CBlockWords - 1 do
    begin
      AOut[LIndex] := AOut[LIndex] xor LZ[LIndex] xor LR[LIndex];
    end;
  end
  else
  begin
    for LIndex := 0 to CBlockWords - 1 do
    begin
      AOut[LIndex] := LZ[LIndex] xor LR[LIndex];
    end;
  end;
end;

procedure BytesToBlock(const ABytes: TBytes; out ABlock: TArgonBlock);
var
  LIndex: Integer;
begin
  for LIndex := 0 to CBlockWords - 1 do
  begin
    ABlock[LIndex] := LoadLE64(ABytes, LIndex * 8);
  end;
end;

procedure BlockToBytes(const ABlock: TArgonBlock; out ABytes: TBytes);
var
  LIndex: Integer;
begin
  SetLength(ABytes, CBlockBytes);
  for LIndex := 0 to CBlockWords - 1 do
  begin
    StoreLE64(ABytes, LIndex * 8, ABlock[LIndex]);
  end;
end;

procedure NextAddressBlock(var AInput, AAddress: TArgonBlock;
  const AZero: TArgonBlock);
var
  LTemp: TArgonBlock;
begin
  Inc(AInput[6]);
  Argon2Compress(AZero, AInput, LTemp, False);
  Argon2Compress(AZero, LTemp, AAddress, False);
end;

function Argon2idRaw(const APassword, ASalt, ASecret,
  AAssociatedData: TBytes; const AParallelism, ATagLength, AMemoryKiB,
  AIterations: Cardinal; out AOut: TBytes; out AError: String): Boolean;
var
  LAddress: TArgonBlock;
  LBlocks: array of TArgonBlock;
  LCurrOffset: Cardinal;
  LDataIndep: Boolean;
  LFinalBlock: TArgonBlock;
  LFinalBytes: TBytes;
  LH0: TBytes;
  LH0Input: TBytes;
  LIndex: Cardinal;
  LInitBytes: TBytes;
  LInitInput: TBytes;
  LInputBlock: TArgonBlock;
  LJ1: Cardinal;
  LJ2: Cardinal;
  LLane: Cardinal;
  LLaneLength: Cardinal;
  LLen: Integer;
  LMemoryBlocks: Cardinal;
  LPass: Cardinal;
  LPrevOffset: Cardinal;
  LPseudo: QWord;
  LRefArea: Cardinal;
  LRefIndex: Cardinal;
  LRefLane: Cardinal;
  LRelPos: Cardinal;
  LSegLength: Cardinal;
  LSlice: Cardinal;
  LStartIdx: Cardinal;
  LStartPos: Cardinal;
  LWord: Integer;
  LX: QWord;
  LY: QWord;
  LZero: TArgonBlock;
begin
  AOut := nil;
  AError := '';
  if (AParallelism < 1) or (AParallelism > 255) then
  begin
    AError := 'Invalid Argon2id parallelism';
    Exit(False);
  end;
  if (ATagLength < 4) or (ATagLength > 1024) then
  begin
    AError := 'Invalid Argon2id tag length';
    Exit(False);
  end;
  if (AIterations < 1) or (AIterations > 1024) then
  begin
    AError := 'Invalid Argon2id iterations';
    Exit(False);
  end;
  if (AMemoryKiB < 8 * AParallelism) or (AMemoryKiB > 524288) then
  begin
    AError := 'Invalid Argon2id memory size';
    Exit(False);
  end;
  if Length(ASalt) < 8 then
  begin
    AError := 'Argon2id salt must be at least 8 bytes';
    Exit(False);
  end;

  LSegLength := AMemoryKiB div (CSyncPoints * AParallelism);
  LLaneLength := LSegLength * CSyncPoints;
  LMemoryBlocks := LLaneLength * AParallelism;

  LH0Input := nil;
  LLen := 0;
  AppendLE32(LH0Input, LLen, AParallelism);
  AppendLE32(LH0Input, LLen, ATagLength);
  AppendLE32(LH0Input, LLen, AMemoryKiB);
  AppendLE32(LH0Input, LLen, AIterations);
  AppendLE32(LH0Input, LLen, Argon2idVersion);
  AppendLE32(LH0Input, LLen, CArgon2TypeId);
  AppendLE32(LH0Input, LLen, Cardinal(Length(APassword)));
  AppendBytes(LH0Input, LLen, APassword);
  AppendLE32(LH0Input, LLen, Cardinal(Length(ASalt)));
  AppendBytes(LH0Input, LLen, ASalt);
  AppendLE32(LH0Input, LLen, Cardinal(Length(ASecret)));
  AppendBytes(LH0Input, LLen, ASecret);
  AppendLE32(LH0Input, LLen, Cardinal(Length(AAssociatedData)));
  AppendBytes(LH0Input, LLen, AAssociatedData);
  SetLength(LH0Input, LLen);
  if not Blake2bHash(LH0Input, 64, LH0) then
  begin
    AError := 'Argon2id initial hash failed';
    Exit(False);
  end;

  SetLength(LBlocks, LMemoryBlocks);
  FillChar(LZero, SizeOf(LZero), 0);
  SetLength(LInitInput, 72);
  Move(LH0[0], LInitInput[0], 64);
  for LLane := 0 to AParallelism - 1 do
  begin
    LInitInput[64] := 0;
    LInitInput[65] := 0;
    LInitInput[66] := 0;
    LInitInput[67] := 0;
    LInitInput[68] := Byte(LLane and $FF);
    LInitInput[69] := Byte((LLane shr 8) and $FF);
    LInitInput[70] := Byte((LLane shr 16) and $FF);
    LInitInput[71] := Byte((LLane shr 24) and $FF);
    if not Blake2bLong(LInitInput, CBlockBytes, LInitBytes) then
    begin
      AError := 'Argon2id lane initialization failed';
      Exit(False);
    end;
    BytesToBlock(LInitBytes, LBlocks[LLane * LLaneLength]);

    LInitInput[64] := 1;
    if not Blake2bLong(LInitInput, CBlockBytes, LInitBytes) then
    begin
      AError := 'Argon2id lane initialization failed';
      Exit(False);
    end;
    BytesToBlock(LInitBytes, LBlocks[LLane * LLaneLength + 1]);
  end;

  for LPass := 0 to AIterations - 1 do
  begin
    for LSlice := 0 to CSyncPoints - 1 do
    begin
      LDataIndep := (LPass = 0) and (LSlice < 2);
      for LLane := 0 to AParallelism - 1 do
      begin
        LStartIdx := 0;
        if (LPass = 0) and (LSlice = 0) then
        begin
          LStartIdx := 2;
        end;
        if LDataIndep then
        begin
          FillChar(LInputBlock, SizeOf(LInputBlock), 0);
          LInputBlock[0] := LPass;
          LInputBlock[1] := LLane;
          LInputBlock[2] := LSlice;
          LInputBlock[3] := LMemoryBlocks;
          LInputBlock[4] := AIterations;
          LInputBlock[5] := CArgon2TypeId;
          if LStartIdx = 2 then
          begin
            NextAddressBlock(LInputBlock, LAddress, LZero);
          end;
        end;
        for LIndex := LStartIdx to LSegLength - 1 do
        begin
          LCurrOffset := LSlice * LSegLength + LIndex;
          if LCurrOffset = 0 then
          begin
            LPrevOffset := LLaneLength - 1;
          end
          else
          begin
            LPrevOffset := LCurrOffset - 1;
          end;
          if LDataIndep then
          begin
            if (LIndex mod CBlockWords) = 0 then
            begin
              NextAddressBlock(LInputBlock, LAddress, LZero);
            end;
            LPseudo := LAddress[LIndex mod CBlockWords];
          end
          else
          begin
            LPseudo := LBlocks[LLane * LLaneLength + LPrevOffset][0];
          end;
          LJ1 := Cardinal(LPseudo and $FFFFFFFF);
          LJ2 := Cardinal(LPseudo shr 32);
          LRefLane := LJ2 mod AParallelism;
          if (LPass = 0) and (LSlice = 0) then
          begin
            LRefLane := LLane;
          end;
          if LPass = 0 then
          begin
            if LSlice = 0 then
            begin
              LRefArea := LIndex - 1;
            end
            else if LRefLane = LLane then
            begin
              LRefArea := LSlice * LSegLength + LIndex - 1;
            end
            else
            begin
              LRefArea := LSlice * LSegLength - Cardinal(Ord(LIndex = 0));
            end;
            LStartPos := 0;
          end
          else
          begin
            if LRefLane = LLane then
            begin
              LRefArea := LLaneLength - LSegLength + LIndex - 1;
            end
            else
            begin
              LRefArea := LLaneLength - LSegLength - Cardinal(Ord(LIndex = 0));
            end;
            if LSlice = CSyncPoints - 1 then
            begin
              LStartPos := 0;
            end
            else
            begin
              LStartPos := (LSlice + 1) * LSegLength;
            end;
          end;
          LX := (QWord(LJ1) * QWord(LJ1)) shr 32;
          LY := (QWord(LRefArea) * LX) shr 32;
          LRelPos := LRefArea - 1 - Cardinal(LY);
          LRefIndex := (LStartPos + LRelPos) mod LLaneLength;
          Argon2Compress(
            LBlocks[LLane * LLaneLength + LPrevOffset],
            LBlocks[LRefLane * LLaneLength + LRefIndex],
            LBlocks[LLane * LLaneLength + LCurrOffset],
            LPass > 0);
        end;
      end;
    end;
  end;

  LFinalBlock := LBlocks[LLaneLength - 1];
  for LLane := 1 to AParallelism - 1 do
  begin
    for LWord := 0 to CBlockWords - 1 do
    begin
      LFinalBlock[LWord] := LFinalBlock[LWord] xor
        LBlocks[LLane * LLaneLength + LLaneLength - 1][LWord];
    end;
  end;
  BlockToBytes(LFinalBlock, LFinalBytes);
  if not Blake2bLong(LFinalBytes, ATagLength, AOut) then
  begin
    AError := 'Argon2id finalization failed';
    Exit(False);
  end;
  Result := True;
end;

{$POP}

function MuseArgon2idHash(const APassword, ASalt, ASecret,
  AAssociatedData: TBytes; const AParallelism, ATagLength, AMemoryKiB,
  AIterations: Cardinal; out AOut: TBytes; out AError: String): Boolean;
begin
  Result := Argon2idRaw(APassword, ASalt, ASecret, AAssociatedData,
    AParallelism, ATagLength, AMemoryKiB, AIterations, AOut, AError);
end;

function ParsePositiveParam(const AText, APrefix: String;
  out AValue: Cardinal): Boolean;
var
  LParsed: Int64;
  LRaw: String;
begin
  AValue := 0;
  if Pos(APrefix, AText) <> 1 then
  begin
    Exit(False);
  end;
  LRaw := Copy(AText, Length(APrefix) + 1, MaxInt);
  if (LRaw = '') or (not TryStrToInt64(LRaw, LParsed)) or
      (LParsed < 1) or (LParsed > High(Cardinal)) then
  begin
    Exit(False);
  end;
  AValue := Cardinal(LParsed);
  Result := True;
end;

function ParsePhcArgon2id(const AEncoded: String; out AMemoryKiB, AIterations,
  AParallelism: Cardinal; out ASalt, ATag: TBytes): Boolean;
var
  LParamParts: TStringList;
  LParts: TStringList;
begin
  AMemoryKiB := 0;
  AIterations := 0;
  AParallelism := 0;
  ASalt := nil;
  ATag := nil;
  if (Length(AEncoded) < 20) or (AEncoded[1] <> '$') then
  begin
    Exit(False);
  end;
  LParts := TStringList.Create;
  LParamParts := TStringList.Create;
  try
    LParts.StrictDelimiter := True;
    LParts.Delimiter := '$';
    LParts.DelimitedText := AEncoded;
    if (LParts.Count <> 6) or (LParts[0] <> '') or
        (LParts[1] <> 'argon2id') or (LParts[2] <> 'v=19') then
    begin
      Exit(False);
    end;
    LParamParts.StrictDelimiter := True;
    LParamParts.Delimiter := ',';
    LParamParts.DelimitedText := LParts[3];
    if LParamParts.Count <> 3 then
    begin
      Exit(False);
    end;
    if (not ParsePositiveParam(LParamParts[0], 'm=', AMemoryKiB)) or
        (not ParsePositiveParam(LParamParts[1], 't=', AIterations)) or
        (not ParsePositiveParam(LParamParts[2], 'p=', AParallelism)) then
    begin
      Exit(False);
    end;
    if (not Base64DecodeNoPad(LParts[4], ASalt)) or
        (not Base64DecodeNoPad(LParts[5], ATag)) then
    begin
      Exit(False);
    end;
    Result := (Length(ASalt) >= 8) and (Length(ATag) >= 16);
  finally
    LParamParts.Free;
    LParts.Free;
  end;
end;

constructor TArgon2idPasswordHasher.Create(const AMemoryKiB, AIterations,
  AParallelism: Cardinal; const ASaltBytes, ATagBytes: Integer);
begin
  inherited Create;
  FMemoryKiB := AMemoryKiB;
  FIterations := AIterations;
  FParallelism := AParallelism;
  FSaltBytes := ASaltBytes;
  FTagBytes := ATagBytes;
end;

function TArgon2idPasswordHasher.HashPassword(const APassword: String;
  out AEncoded, AError: String): Boolean;
var
  LSalt: TBytes;
  LTag: TBytes;
begin
  AEncoded := '';
  AError := '';
  if APassword = '' then
  begin
    AError := 'Password must not be empty';
    Exit(False);
  end;
  if not CryptoRandomBytes(FSaltBytes, LSalt, AError) then
  begin
    Exit(False);
  end;
  if not Argon2idRaw(Utf8Bytes(APassword), LSalt, nil, nil, FParallelism,
      Cardinal(FTagBytes), FMemoryKiB, FIterations, LTag, AError) then
  begin
    Exit(False);
  end;
  AEncoded := Format('$argon2id$v=%d$m=%u,t=%u,p=%u$%s$%s', [
    Argon2idVersion, FMemoryKiB, FIterations, FParallelism,
    Base64EncodeNoPad(LSalt), Base64EncodeNoPad(LTag)
  ]);
  Result := True;
end;

function TArgon2idPasswordHasher.VerifyPassword(const APassword,
  AEncoded: String): Boolean;
var
  LComputed: TBytes;
  LError: String;
  LIterations: Cardinal;
  LMemoryKiB: Cardinal;
  LParallelism: Cardinal;
  LSalt: TBytes;
  LTag: TBytes;
begin
  if APassword = '' then
  begin
    Exit(False);
  end;
  if not ParsePhcArgon2id(AEncoded, LMemoryKiB, LIterations, LParallelism,
      LSalt, LTag) then
  begin
    Exit(False);
  end;
  if not Argon2idRaw(Utf8Bytes(APassword), LSalt, nil, nil, LParallelism,
      Cardinal(Length(LTag)), LMemoryKiB, LIterations, LComputed, LError) then
  begin
    Exit(False);
  end;
  Result := ConstantTimeEquals(LComputed, LTag);
end;

end.
