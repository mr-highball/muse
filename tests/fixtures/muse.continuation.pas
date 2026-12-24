(*
Copyright (c) 2026 mr-highball
SPDX-License-Identifier: LicenseRef-Muse-NC-1.0
Muse - noncommercial research and use with attribution.
Commercial use requires written permission. See LICENSE and NOTICE.md.
*)
unit muse.continuation;

{$mode delphi}
{$H+}

interface

uses
  muse.model;

function SuffixContinuation(const ATraining: TMuseSpans;
  const APrompt: RawByteString; const AMaxBytes: Integer): RawByteString; overload;
function SuffixContinuation(const ATraining: TMuseSpans;
  const APrompt: RawByteString; const AMaxBytes: Integer;
  out AStopped: Boolean): RawByteString; overload;

implementation

uses
  SysUtils;

const
  MaximumSuffixOrder = 16;
  EndEvent = 256;

type
  TEventCounts = array[0..EndEvent] of QWord;

function MatchesSuffix(const ARecord, AHistory: RawByteString;
  const AStart, AOrder: Integer): Boolean;
var
  LIndex: Integer;
  LSuffixStart: Integer;
begin
  LSuffixStart := Length(AHistory) - AOrder + 1;
  for LIndex := 0 to AOrder - 1 do
  begin
    if ARecord[AStart + LIndex] <> AHistory[LSuffixStart + LIndex] then
    begin
      Exit(False);
    end;
  end;
  Result := True;
end;

procedure CountRoot(const ATraining: TMuseSpans; out ACounts: TEventCounts;
  out ATotal: QWord);
var
  LByte: Byte;
  LRecord: Integer;
  LPosition: Integer;
begin
  ACounts := Default(TEventCounts);
  ATotal := 0;
  for LRecord := 0 to High(ATraining) do
  begin
    for LPosition := 1 to Length(ATraining[LRecord]) do
    begin
      LByte := Byte(ATraining[LRecord][LPosition]);
      Inc(ACounts[LByte]);
      Inc(ATotal);
    end;
    Inc(ACounts[EndEvent]);
    Inc(ATotal);
  end;
end;

procedure CountOrder(const ATraining: TMuseSpans;
  const AHistory: RawByteString; const AOrder: Integer;
  out ACounts: TEventCounts; out ATotal: QWord);
var
  LEvent: Integer;
  LLastStart: Integer;
  LRecord: Integer;
  LStart: Integer;
begin
  ACounts := Default(TEventCounts);
  ATotal := 0;
  for LRecord := 0 to High(ATraining) do
  begin
    LLastStart := Length(ATraining[LRecord]) - AOrder + 1;
    for LStart := 1 to LLastStart do
    begin
      if MatchesSuffix(ATraining[LRecord], AHistory, LStart, AOrder) then
      begin
        LEvent := LStart + AOrder;
        if LEvent > Length(ATraining[LRecord]) then
        begin
          LEvent := EndEvent;
        end
        else
        begin
          LEvent := Byte(ATraining[LRecord][LEvent]);
        end;
        Inc(ACounts[LEvent]);
        Inc(ATotal);
      end;
    end;
  end;
end;

procedure CountLongest(const ATraining: TMuseSpans;
  const AHistory: RawByteString; out ACounts: TEventCounts);
var
  LMaximumOrder: Integer;
  LOrder: Integer;
  LTotal: QWord;
begin
  LMaximumOrder := Length(AHistory);
  if LMaximumOrder > MaximumSuffixOrder then
  begin
    LMaximumOrder := MaximumSuffixOrder;
  end;
  for LOrder := LMaximumOrder downto 1 do
  begin
    CountOrder(ATraining, AHistory, LOrder, ACounts, LTotal);
    if LTotal > 0 then
    begin
      Exit;
    end;
  end;
  CountRoot(ATraining, ACounts, LTotal);
end;

function WinningEvent(const ACounts: TEventCounts): Integer;
var
  LEvent: Integer;
begin
  Result := 0;
  { Strict comparison keeps the lowest byte and places the end event last. }
  for LEvent := 1 to EndEvent do
  begin
    if ACounts[LEvent] > ACounts[Result] then
    begin
      Result := LEvent;
    end;
  end;
end;

function SuffixContinuation(const ATraining: TMuseSpans;
  const APrompt: RawByteString; const AMaxBytes: Integer;
  out AStopped: Boolean): RawByteString;
var
  LCounts: TEventCounts;
  LEvent: Integer;
  LHistory: RawByteString;
begin
  if AMaxBytes < 0 then
  begin
    raise EArgumentOutOfRangeException.Create(
      'Maximum continuation length cannot be negative');
  end;
  Result := '';
  AStopped := False;
  if Length(ATraining) = 0 then
  begin
    Exit;
  end;
  LHistory := APrompt;
  while Length(Result) < AMaxBytes do
  begin
    CountLongest(ATraining, LHistory, LCounts);
    LEvent := WinningEvent(LCounts);
    if LEvent = EndEvent then
    begin
      AStopped := True;
      Exit;
    end;
    Result := Result + AnsiChar(LEvent);
    LHistory := LHistory + AnsiChar(LEvent);
  end;
  { Probe once at the cap so stopping is known without emitting another byte. }
  CountLongest(ATraining, LHistory, LCounts);
  AStopped := WinningEvent(LCounts) = EndEvent;
end;

function SuffixContinuation(const ATraining: TMuseSpans;
  const APrompt: RawByteString; const AMaxBytes: Integer): RawByteString;
var
  LStopped: Boolean;
begin
  Result := SuffixContinuation(ATraining, APrompt, AMaxBytes, LStopped);
end;

end.
