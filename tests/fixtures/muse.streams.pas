(*
Copyright (c) 2026 mr-highball
SPDX-License-Identifier: LicenseRef-Muse-NC-1.0
Muse - noncommercial research and use with attribution.
Commercial use requires written permission. See LICENSE and NOTICE.md.
*)
unit muse.streams;

{$mode delphi}
{$H+}

interface

procedure CheckStreamBoundaries;

implementation

uses
  Classes,
  SysUtils,
  muse.checks,
  muse.core;

type
  TShortReadStream = class(TStream)
  private
    FBytes: TBytes;
    FMaximumRead: Integer;
    FPosition: Integer;
  public
    constructor Create(const ABytes: array of Byte;
      const AMaximumRead: Integer);
    function Read(var ABuffer; ACount: Integer): Integer; override;
    function Seek(const AOffset: Int64; AOrigin: TSeekOrigin): Int64; override;
    function Write(const ABuffer; ACount: Integer): Integer; override;
  end;

  TFailingReadStream = class(TShortReadStream)
  private
    FSuccessfulReads: Integer;
  public
    function Read(var ABuffer; ACount: Integer): Integer; override;
  end;

  THostileReadStream = class(TStream)
  private
    FExcess: Boolean;
  public
    constructor Create(const AExcess: Boolean);
    function Read(var ABuffer; ACount: Integer): Integer; override;
    function Seek(const AOffset: Int64; AOrigin: TSeekOrigin): Int64; override;
    function Write(const ABuffer; ACount: Integer): Integer; override;
  end;

procedure CheckBytes(const AActual: TBytes; const AExpected: array of Byte;
  const AMessage: String);
var
  LIndex: Integer;
begin
  Check(Length(AActual) = Length(AExpected), AMessage + ': length changed');
  for LIndex := 0 to High(AExpected) do
  begin
    Check(AActual[LIndex] = AExpected[LIndex],
      AMessage + ': byte changed at ' + IntToStr(LIndex));
  end;
end;

constructor TShortReadStream.Create(const ABytes: array of Byte;
  const AMaximumRead: Integer);
var
  LIndex: Integer;
begin
  inherited Create;
  if AMaximumRead < 1 then
  begin
    raise EArgumentException.Create('Maximum read must be positive');
  end;
  SetLength(FBytes, Length(ABytes));
  for LIndex := 0 to High(ABytes) do
  begin
    FBytes[LIndex] := ABytes[LIndex];
  end;
  FMaximumRead := AMaximumRead;
  FPosition := 0;
end;

function TShortReadStream.Read(var ABuffer; ACount: Integer): Integer;
begin
  if ACount < 0 then
  begin
    raise EReadError.Create('Negative read size');
  end;
  Result := Length(FBytes) - FPosition;
  if Result > ACount then
  begin
    Result := ACount;
  end;
  if Result > FMaximumRead then
  begin
    Result := FMaximumRead;
  end;
  if Result > 0 then
  begin
    Move(FBytes[FPosition], ABuffer, Result);
    Inc(FPosition, Result);
  end;
end;

function TShortReadStream.Seek(const AOffset: Int64; AOrigin: TSeekOrigin): Int64;
begin
  Result := -1;
  raise EStreamError.Create('Test stream cannot seek');
end;

function TShortReadStream.Write(const ABuffer; ACount: Integer): Integer;
begin
  Result := 0;
  raise EWriteError.Create('Test stream is read-only');
end;

function TFailingReadStream.Read(var ABuffer; ACount: Integer): Integer;
begin
  if FSuccessfulReads > 0 then
  begin
    raise EReadError.Create('Forced read failure after partial input');
  end;
  Result := inherited Read(ABuffer, ACount);
  Inc(FSuccessfulReads);
end;

constructor THostileReadStream.Create(const AExcess: Boolean);
begin
  inherited Create;
  FExcess := AExcess;
end;

function THostileReadStream.Read(var ABuffer; ACount: Integer): Integer;
begin
  if FExcess then
  begin
    Result := ACount + 1;
  end
  else
  begin
    Result := -1;
  end;
end;

function THostileReadStream.Seek(const AOffset: Int64;
  AOrigin: TSeekOrigin): Int64;
begin
  Result := 0;
  raise EStreamError.Create('Hostile stream cannot seek');
end;

function THostileReadStream.Write(const ABuffer; ACount: Integer): Integer;
begin
  Result := 0;
  raise EWriteError.Create('Hostile stream is read-only');
end;

procedure CheckSplitMultilingualInput;
const
  CBytes: array[0..9] of Byte =
    ($41, $C3, $A9, $E7, $8C, $AB, $F0, $9F, $8E, $B5);
var
  LRequest: TMuseRequest;
  LResult: TMuseResult;
  LStream: TShortReadStream;
  LReadSize: Integer;
begin
  LRequest := Default(TMuseRequest);
  SetLength(LRequest.Sources, 1);
  LRequest.Seed := 42;
  LRequest.Limits.MaxOutputBytes := Length(CBytes);
  for LReadSize := Length(CBytes) downto 1 do
  begin
    LStream := TShortReadStream.Create(CBytes, LReadSize);
    try
      LRequest.Sources[0] := LStream;
      LResult := RoundTripBytes(LRequest);
      Check(LResult.Status = msComplete, 'Split multilingual input failed');
      CheckBytes(LResult.Output, CBytes, 'Split multilingual input');
      Check((Length(LResult.SourceLengths) = 1) and
        (LResult.SourceLengths[0] = Length(CBytes)), 'Split multilingual frame changed');
      Check((LResult.Diagnostics.SampleCount = 1) and
        (LResult.Diagnostics.StateCount = Length(CBytes)), 'Read boundary reset history');
    finally
      LStream.Free;
    end;
  end;
end;

procedure CheckExplicitSourceBoundaries;
var
  LJoined: TShortReadStream;
  LFirst: TShortReadStream;
  LEmpty: TShortReadStream;
  LLast: TShortReadStream;
  LRequest: TMuseRequest;
  LJoinedResult: TMuseResult;
  LSplitResult: TMuseResult;
begin
  LJoined := TShortReadStream.Create([$00, $00], 1);
  LFirst := TShortReadStream.Create([$00], 1);
  LEmpty := TShortReadStream.Create([], 1);
  LLast := TShortReadStream.Create([$00], 1);
  try
    LRequest := Default(TMuseRequest);
    SetLength(LRequest.Sources, 1);
    LRequest.Sources[0] := LJoined;
    LRequest.Seed := 42;
    LRequest.Limits.MaxOutputBytes := 2;
    LJoinedResult := RoundTripBytes(LRequest);
    Check(LJoinedResult.Status = msComplete, 'Joined zero sample failed');
    Check(LJoinedResult.Diagnostics.SampleCount = 1,
      'Joined zero sample count changed');
    Check(LJoinedResult.Diagnostics.StateCount = 2,
      'Joined zero history did not produce two states');

    LRequest := Default(TMuseRequest);
    SetLength(LRequest.Sources, 3);
    LRequest.Sources[0] := LFirst;
    LRequest.Sources[1] := LEmpty;
    LRequest.Sources[2] := LLast;
    LRequest.Seed := 42;
    LRequest.Limits.MaxOutputBytes := 2;
    LSplitResult := RoundTripBytes(LRequest);
    Check(LSplitResult.Status = msComplete, 'Split zero samples failed');
    CheckBytes(LSplitResult.Output, [$00, $00], 'Split zero samples');
    Check((Length(LSplitResult.SourceLengths) = 3) and
      (LSplitResult.SourceLengths[0] = 1) and
      (LSplitResult.SourceLengths[1] = 0) and
      (LSplitResult.SourceLengths[2] = 1),
      'Explicit empty source framing changed');
    Check(LSplitResult.Diagnostics.SampleCount = 2,
      'Empty source entered the WFC sample corpus');
    Check(LSplitResult.Diagnostics.StateCount = 1,
      'Explicit boundaries did not reset order-2 history');
    Check(LSplitResult.Diagnostics.VocabularySize = 1,
      'Repeated zero created more than one public token');
  finally
    LLast.Free;
    LEmpty.Free;
    LFirst.Free;
    LJoined.Free;
  end;
end;

procedure CheckReadFailure;
var
  LRequest: TMuseRequest;
  LResult: TMuseResult;
  LStream: TFailingReadStream;
begin
  LStream := TFailingReadStream.Create([$10, $20, $30], 1);
  try
    LRequest := Default(TMuseRequest);
    SetLength(LRequest.Sources, 1);
    LRequest.Sources[0] := LStream;
    LRequest.Seed := 42;
    LRequest.Limits.MaxOutputBytes := 3;
    LResult := RoundTripBytes(LRequest);
    Check(LResult.Status = msInputError,
      'Partial read failure did not become an input error');
    Check(Length(LResult.Output) = 0,
      'Diagnostic data entered the failed output payload');
    Check(Length(LResult.SourceLengths) = 0,
      'Failed input published partial source framing');
    Check(LResult.Diagnostics.Message <> '',
      'Read failure omitted its separate diagnostic');
  finally
    LStream.Free;
  end;
end;

procedure CheckSourceOrder(const ABudget: Integer);
var
  LRequest: TMuseRequest;
  LResult: TMuseResult;
begin
  LRequest := Default(TMuseRequest);
  LRequest.Limits.MaxOutputBytes := ABudget;
  SetLength(LRequest.Sources, 2);
  try
    LRequest.Sources[0] := TShortReadStream.Create([$FF, $00], 1);
    LRequest.Sources[1] := TShortReadStream.Create([$C0], 1);
    LResult := RoundTripBytes(LRequest);
    if ABudget < 3 then
    begin
      Check(LResult.Status = msByteLimit, 'Each source received a fresh byte budget');
      Check((Length(LResult.Output) = 0) and (Length(LResult.SourceLengths) = 0),
        'Budget failure leaked a previous sample');
      Exit;
    end;
    Check(LResult.Status = msComplete, 'Ordered samples failed');
    CheckBytes(LResult.Output, [$FF, $00, $C0], 'Source order');
    Check((Length(LResult.SourceLengths) = 2) and (LResult.SourceLengths[0] = 2) and
      (LResult.SourceLengths[1] = 1), 'Source lengths out of order');
  finally
    LRequest.Sources[1].Free;
    LRequest.Sources[0].Free;
  end;
end;

procedure CheckInvalidReadCounts;
var
  LExcess: THostileReadStream;
  LNegative: THostileReadStream;
  LRequest: TMuseRequest;
  LResult: TMuseResult;
begin
  LExcess := THostileReadStream.Create(True);
  LNegative := THostileReadStream.Create(False);
  try
    LRequest := Default(TMuseRequest);
    SetLength(LRequest.Sources, 1);
    LRequest.Sources[0] := LNegative;
    LResult := RoundTripBytes(LRequest);
    Check(LResult.Status = msInputError, 'Negative read count was accepted');
    LRequest.Sources[0] := LExcess;
    LResult := RoundTripBytes(LRequest);
    Check(LResult.Status = msInputError, 'Excess read count was accepted');
  finally
    LNegative.Free;
    LExcess.Free;
  end;
end;

procedure CheckStreamBoundaries;
begin
  CheckSplitMultilingualInput;
  CheckExplicitSourceBoundaries;
  CheckSourceOrder(2);
  CheckSourceOrder(3);
  CheckReadFailure;
  CheckInvalidReadCounts;
end;

end.
