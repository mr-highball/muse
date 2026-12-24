(*
Copyright (c) 2026 mr-highball
SPDX-License-Identifier: LicenseRef-Muse-NC-1.0
Muse - noncommercial research and use with attribution.
Commercial use requires written permission. See LICENSE and NOTICE.md.
*)
unit muse.prediction;

{$mode delphi}
{$H+}

interface

uses
  muse.suffix;

const
  TrainingSize = 90000000;
  ValidationSize = 5000000;
  RegionCount = 31;
  RegionSize = 80;
  ValidationCount = RegionSize * RegionCount;
  VisibleBytes = 16;
  Orders: array[0..2] of Integer = (4, 8, 16);

type
  TByteEstimate = record
    Order: Integer;
    Winner: Byte;
    Support: QWord;
    Total: QWord;
    Bits: Double;
  end;

  TPairedResults = record
    Samples: Integer;
    Both: Integer;
    MuseOnly: Integer;
    SuffixOnly: Integer;
    Bits: Double;
    RegionDelta: array[0..RegionCount - 1] of Integer;
    procedure Observe(const AMuseHit, ASuffixHit: Boolean; const ABits: Double);
    function Difference: Double;
    function Margin: Double;
  end;

function PromptStart(const AIndex: Integer): Integer;
function Estimate(const ACounts: TSuffixCounts; const APrompt: RawByteString;
  const AOrder: Integer; const AExpected: Byte): TByteEstimate;

implementation

uses
  Math,
  SysUtils;

function PromptStart(const AIndex: Integer): Integer;
begin
  if (AIndex < 0) or (AIndex >= ValidationCount) then
  begin
    raise ERangeError.Create('Invalid validation index');
  end;
  Result := TrainingSize + Int64(2 * AIndex + 1) * ValidationSize div (2 * ValidationCount);
end;

function Estimate(const ACounts: TSuffixCounts; const APrompt: RawByteString;
  const AOrder: Integer; const AExpected: Byte): TByteEstimate;
var
  LHistogram: TSuffixHistogram;
  LByte: Integer;
begin
  Result := Default(TByteEstimate);
  ACounts.Predict(APrompt, AOrder, Result.Order, LHistogram);
  if Result.Order < 0 then
  begin
    raise EInvalidOpException.Create('No training bytes');
  end;
  for LByte := 0 to 255 do
  begin
    Inc(Result.Total, LHistogram[LByte]);
    if LHistogram[LByte] > LHistogram[Result.Winner] then
    begin
      Result.Winner := LByte;
    end;
  end;
  Result.Support := LHistogram[AExpected];
  Result.Bits := Log2((Result.Total + 128.0) / (Result.Support + 0.5));
end;

procedure TPairedResults.Observe(const AMuseHit, ASuffixHit: Boolean; const ABits: Double);
begin
  if Samples >= ValidationCount then
  begin
    raise ERangeError.Create('Too many predictions');
  end;
  Inc(Both, Ord(AMuseHit and ASuffixHit));
  Inc(MuseOnly, Ord(AMuseHit and not ASuffixHit));
  Inc(SuffixOnly, Ord(ASuffixHit and not AMuseHit));
  Inc(RegionDelta[Samples div RegionSize], Ord(AMuseHit) - Ord(ASuffixHit));
  Inc(Samples);
  Bits := Bits + ABits;
end;

function TPairedResults.Difference: Double;
begin
  Result := (MuseOnly - SuffixOnly) / Samples;
end;

function TPairedResults.Margin: Double;
const
  CCriticalValue = 2.04227;
var
  LSum: Double;
  LDelta: Integer;
begin
  if Samples <> ValidationCount then
  begin
    raise EInvalidOpException.Create('Incomplete validation regions');
  end;
  LSum := 0;
  for LDelta in RegionDelta do
  begin
    LSum := LSum + Sqr(LDelta / RegionSize - Difference);
  end;
  Result := CCriticalValue * Sqrt(LSum / (RegionCount * (RegionCount - 1)));
end;

end.
