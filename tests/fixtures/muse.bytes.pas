(*
Copyright (c) 2026 mr-highball
SPDX-License-Identifier: LicenseRef-Muse-NC-1.0
Muse - noncommercial research and use with attribution.
Commercial use requires written permission. See LICENSE and NOTICE.md.
*)
unit muse.bytes;

{$mode delphi}
{$H+}

interface

procedure CheckByteContract;

implementation

uses
  Classes,
  SysUtils,
  muse.checks,
  muse.core;

procedure CheckFailure(const AResult: TMuseResult; const AStatus: TMuseStatus);
begin
  Check(AResult.Status = AStatus, 'Unexpected failure status ' + IntToStr(Ord(AResult.Status)));
  Check(AResult.Diagnostics.Message <> '', 'Failure requires a diagnostic');
  Check(Length(AResult.Output) = 0, 'Failure leaked bytes');
  Check(Length(AResult.SourceLengths) = 0, 'Failure leaked framing');
end;

procedure CheckBinary;
const
  CTail: array[0..10] of Byte = ($00, $00, $C0, $AF, $ED, $A0, $80, $F5, $FF, $00, $00);
  CSize = 256 + Length(CTail);
var
  LSource: TFileStream;
  LRequest: TMuseRequest;
  LResult: TMuseResult;
  LIndex: Integer;
begin
  LSource := TFileStream.Create('tests/fixtures/bytes.bin', fmOpenRead or fmShareDenyWrite);
  try
    LRequest := Default(TMuseRequest);
    SetLength(LRequest.Sources, 1);
    LRequest.Sources[0] := LSource;
    LRequest.Seed := High(Cardinal);
    LRequest.ModelRevision := ByteProbeRevision;
    LRequest.Limits.MaxOutputBytes := CSize;
    LRequest.Limits.MaxBacktracks := 8;
    LResult := RoundTripBytes(LRequest);
    Check(LResult.Status = msComplete, 'Full-range probe failed ' + LResult.Diagnostics.Message);
    Check(LResult.ModelRevision = ByteProbeRevision, 'Revision changed');
    Check(LResult.Seed = LRequest.Seed, 'Seed changed');
    Check(LResult.Diagnostics.Message = '', 'Unexpected diagnostic on success');
    Check(LResult.Diagnostics.VocabularySize = 256, 'Lost a byte value in WFC');
    Check(LResult.Diagnostics.ObservationCount = CSize, 'Changed the observation count');
    Check(LResult.Diagnostics.SampleCount = 1, 'Unexpected sample boundary');
    Check((Length(LResult.SourceLengths) = 1) and (LResult.SourceLengths[0] = CSize),
      'Wrong binary frame');
    Check(Length(LResult.Output) = CSize, 'Wrong binary length');
    for LIndex := 0 to 255 do
    begin
      Check(LResult.Output[LIndex] = LIndex, 'Changed byte ' + IntToStr(LIndex));
    end;
    for LIndex := 0 to High(CTail) do
    begin
      Check(LResult.Output[256 + LIndex] = CTail[LIndex], 'Changed binary tail');
    end;
    WriteLn('bytes=', Length(LResult.Output), ' vocabulary=', LResult.Diagnostics.VocabularySize,
      ' states=', LResult.Diagnostics.StateCount);

    { Reuse the borrowed stream at EOF. The probe must leave its cursor intact. }
    LResult := RoundTripBytes(LRequest);
    Check(LResult.Status = msComplete, 'Empty input failed');
    Check((Length(LResult.SourceLengths) = 1) and (LResult.SourceLengths[0] = 0),
      'Empty source lost its frame');
    Check(Length(LResult.Output) = 0, 'Empty input produced bytes');
    Check(LResult.Diagnostics.SampleCount = 0, 'Empty input created a sample');
  finally
    LSource.Free;
  end;
end;

procedure CheckStateLimit;
var
  LSource: TMemoryStream;
  LRequest: TMuseRequest;
  LResult: TMuseResult;
  LRow: Byte;
  LColumn: Byte;
begin
  { Five rows give 1,280 distinct ordered pairs, beyond the 1,024-state limit. }
  LSource := TMemoryStream.Create;
  try
    for LRow := 0 to 4 do
    begin
      for LColumn := 0 to 255 do
      begin
        LSource.WriteBuffer(LRow, 1);
        LSource.WriteBuffer(LColumn, 1);
      end;
    end;
    LSource.Position := 0;
    LRequest := Default(TMuseRequest);
    SetLength(LRequest.Sources, 1);
    LRequest.Sources[0] := LSource;
    LResult := RoundTripBytes(LRequest);
    CheckFailure(LResult, msModelRejected);
    Check(Pos('state count', LResult.Diagnostics.Message) > 0,
      'Expected the sequence state limit');
  finally
    LSource.Free;
  end;
end;

procedure CheckLimits;
var
  LSource: TMemoryStream;
  LRequest: TMuseRequest;
  LResult: TMuseResult;
begin
  LRequest := Default(TMuseRequest);
  LResult := RoundTripBytes(LRequest);
  Check((LResult.Status = msComplete) and (Length(LResult.SourceLengths) = 0),
    'No sources must produce no frames');
  SetLength(LRequest.Sources, 1);
  CheckFailure(RoundTripBytes(LRequest), msInvalidRequest);

  LSource := TMemoryStream.Create;
  try
    LSource.Size := MaximumProbeBytes + 1;
    FillChar(LSource.Memory^, LSource.Size, $FF);
    LRequest.Sources[0] := LSource;
    LRequest.ModelRevision := 'missing';
    CheckFailure(RoundTripBytes(LRequest), msInvalidRequest);
    LRequest.ModelRevision := '';
    LRequest.PriorGraph := 'unsupported';
    CheckFailure(RoundTripBytes(LRequest), msInvalidRequest);
    LRequest.PriorGraph := '';
    LRequest.Limits.MaxBacktracks := -1;
    CheckFailure(RoundTripBytes(LRequest), msInvalidRequest);
    Check(LSource.Position = 0, 'Invalid requests consumed input');
    LRequest.Limits.MaxBacktracks := 0;
    LRequest.Limits.MaxOutputBytes := -1;
    LResult := RoundTripBytes(LRequest);
    CheckFailure(LResult, msInvalidRequest);
    Check(LResult.ModelRevision = ByteProbeRevision,
      'Invalid request omitted the probe revision');
    LRequest.Limits.MaxOutputBytes := MaximumProbeBytes + 1;
    LResult := RoundTripBytes(LRequest);
    CheckFailure(LResult, msInvalidRequest);
    Check(LResult.ModelRevision = ByteProbeRevision,
      'Oversized request omitted the probe revision');
    Check(LSource.Position = 0, 'Oversized request consumed input');
    LRequest.Limits.MaxOutputBytes := 5;
    CheckFailure(RoundTripBytes(LRequest), msByteLimit);
    Check(LSource.Position = 6, 'Budget rejection read past the lookahead byte');
    LSource.Position := 0;
    LRequest.Limits.MaxOutputBytes := 0;
    CheckFailure(RoundTripBytes(LRequest), msByteLimit);
    LSource.Position := 1;
    LResult := RoundTripBytes(LRequest);
    Check(LResult.Status = msComplete, 'Exact byte limit rejected ' + LResult.Diagnostics.Message);
    Check(Length(LResult.Output) = MaximumProbeBytes, 'Exact byte limit truncated');
    Check(LResult.Output[MaximumProbeBytes - 1] = $FF, 'Lost the final byte');
  finally
    LSource.Free;
  end;
end;

procedure CheckSourceBudget;
var
  LRequest: TMuseRequest;
  LResult: TMuseResult;
  LSource: TMemoryStream;
  LIndex: Integer;
begin
  LRequest := Default(TMuseRequest);
  SetLength(LRequest.Sources, MaximumProbeSources + 1);
  LSource := TMemoryStream.Create;
  try
    for LIndex := 0 to High(LRequest.Sources) do
    begin
      LRequest.Sources[LIndex] := LSource;
    end;
    CheckFailure(RoundTripBytes(LRequest), msInvalidRequest);
    SetLength(LRequest.Sources, MaximumProbeSources);
    LResult := RoundTripBytes(LRequest);
    Check((LResult.Status = msComplete) and (Length(LResult.SourceLengths) = MaximumProbeSources),
      'Exact source limit lost empty frames');
  finally
    LSource.Free;
  end;
end;

procedure CheckByteContract;
begin
  CheckBinary;
  CheckStateLimit;
  CheckLimits;
  CheckSourceBudget;
end;

end.
