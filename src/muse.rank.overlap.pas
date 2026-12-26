(*
Copyright (c) 2026 mr-highball
SPDX-License-Identifier: LicenseRef-Muse-NC-1.0
Muse - noncommercial research and use with attribution.
Commercial use requires written permission. See LICENSE and NOTICE.md.
*)
unit muse.rank.overlap;

{$mode delphi}
{$H+}

interface

uses
  muse.model;

type
  TRankOverlap = record
    Shared: Double;
    Reuse: Double;
  end;

function MeasureOverlap(const APrompt: RawByteString; const AHistory: TMuseSpans;
  const AOutput: RawByteString): TRankOverlap;

implementation

uses
  Math;

const
  CWidth = SizeOf(Cardinal);
  COutputBudget = 8192;
  CInputBudget = 4096;
  CHistoryLimit = 8;

type
  TWindow = record
    Value: Cardinal;
    Used: Boolean;
    Linked: Boolean;
  end;
  TWindows = array of TWindow;

{ Exact, overlapping four-byte windows. No dictionary or character classes.
  Index the bounded output, so matching more than one occurrence in the input
  never confers extra credit. Both reuse and sharing can be useful or harmful.
  Their direction comes from paired feedback. }
function MeasureOverlap(const APrompt: RawByteString; const AHistory: TMuseSpans;
  const AOutput: RawByteString): TRankOverlap;
var
  LCapacity: Integer;
  LCount: Integer;
  LDistinct: Integer;
  LFrame: Integer;
  LFrames: Integer;
  LHits: Integer;
  LWindows: TWindows;

  procedure Visit(const ABytes: RawByteString; const ABudget: Integer;
    const ABuild: Boolean);
  var
    LAvailable: Integer;
    LIndex: Integer;
    LKey: Cardinal;
    LOffset: Integer;
    LSample: Integer;
    LSlot: Integer;
  begin
    LAvailable := Length(ABytes) - CWidth + 1;
    LSample := Min(ABudget, LAvailable);
    for LIndex := 0 to LSample - 1 do
    begin
      LOffset := 1 + (Int64(LAvailable - 1) * LIndex) div Max(1, LSample - 1);
      Move(ABytes[LOffset], LKey, CWidth);
      LSlot := Integer(((QWord(LKey) * 2654435761) shr 16) and QWord(LCapacity - 1));
      while LWindows[LSlot].Used and (LWindows[LSlot].Value <> LKey) do
      begin
        LSlot := (LSlot + 1) and (LCapacity - 1);
      end;
      if ABuild and not LWindows[LSlot].Used then
      begin
        LWindows[LSlot].Used := True;
        LWindows[LSlot].Value := LKey;
        Inc(LDistinct);
      end
      else if not ABuild and LWindows[LSlot].Used and not LWindows[LSlot].Linked then
      begin
        Inc(LHits);
        LWindows[LSlot].Linked := True;
      end;
    end;
  end;

begin
  Result := Default(TRankOverlap);
  if Length(AOutput) < CWidth then
  begin
    Exit;
  end;
  LCount := Min(COutputBudget, Length(AOutput) - CWidth + 1);
  LCapacity := 2;
  while LCapacity < 2 * LCount do
  begin
    LCapacity := 2 * LCapacity;
  end;
  LDistinct := 0;
  LHits := 0;
  SetLength(LWindows, LCapacity);
  Visit(AOutput, LCount, True);
  LFrames := Min(CHistoryLimit, Length(AHistory));
  if LFrames > 0 then
  begin
    Visit(APrompt, CInputBudget div 2, False);
    for LFrame := 0 to LFrames - 1 do
    begin
      Visit(AHistory[High(AHistory) - LFrame], CInputBudget div (2 * LFrames), False);
    end;
  end
  else
  begin
    Visit(APrompt, CInputBudget, False);
  end;
  Result.Shared := Sqrt(LHits / LDistinct);
  Result.Reuse := (LCount - LDistinct) / LCount;
end;

end.
