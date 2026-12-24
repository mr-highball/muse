(*
Copyright (c) 2026 mr-highball
SPDX-License-Identifier: LicenseRef-Muse-NC-1.0
Muse - noncommercial research and use with attribution.
Commercial use requires written permission. See LICENSE and NOTICE.md.
*)
program MuseNextByte;

{$mode delphi}
{$H+}

uses
  {$IFDEF UNIX}
  cthreads,
  {$ENDIF}
  SysUtils,
  muse.checks,
  muse.model,
  muse.generation,
  muse.lookup,
  muse.suffix,
  muse.controls,
  muse.prediction,
  muse.prediction.trace;

procedure CheckSuffix;
var
  LCounts: TSuffixCounts;
  LEstimate: TByteEstimate;
  LIndex: Integer;
  LMass: Double;
  LRejected: Boolean;
begin
  LCounts := TSuffixCounts.Create(['BA', 'XA', 'AA', 'W', #0, #$FF, 'BA']);
  try
    LCounts.Observe('BA'#0'BA'#$FF);
    LCounts.Observe('AAAA');
    LCounts.Observe(#0#$FF);
    LEstimate := Estimate(LCounts, 'BA', 16, 255);
    Check((LEstimate.Order = 2) and (LEstimate.Winner = 0) and
      (LEstimate.Support = 1) and (LEstimate.Total = 2), 'Unsigned tie or duplicate suffix');
    LEstimate := Estimate(LCounts, 'AA', 16, Ord('A'));
    Check((LEstimate.Support = 2) and (LEstimate.Total = 2), 'Overlapping suffixes');
    LEstimate := Estimate(LCounts, 'XA', 16, Ord('A'));
    Check((LEstimate.Order = 1) and (LEstimate.Winner = Ord('A')) and
      (LEstimate.Total = 5), 'Unseen suffix backoff');
    Check(Estimate(LCounts, 'BA', 1, 0).Total = 5, 'Maximum context ignored');
    Check(Estimate(LCounts, #$FF, 16, 0).Order = 0, 'Crossed independent streams');
    Check(Estimate(LCounts, 'W', 16, 0).Total = 12, 'Root counts');
    LMass := 0;
    for LIndex := 0 to 255 do
    begin
      LEstimate := Estimate(LCounts, 'BA', 16, LIndex);
      LMass := LMass + Exp(-LEstimate.Bits * Ln(2.0));
    end;
    Check(Abs(LMass - 1) < 1e-8, 'Smoothed distribution lost mass');
    LRejected := False;
    try
      Estimate(LCounts, 'unknown', 16, 0);
    except
      on LException: EArgumentException do
      begin
        LRejected := True;
      end;
    end;
    Check(LRejected, 'Unregistered prompt accepted');
  finally
    LCounts.Free;
  end;
end;

procedure CheckWindows;
var
  LIndex: Integer;
  LProbe: Integer;
  LOldStart: Integer;
  LStart: Integer;
  LResults: TPairedResults;
begin
  LResults := Default(TPairedResults);
  for LIndex := 0 to ValidationCount - 1 do
  begin
    LStart := PromptStart(LIndex);
    Check((LStart >= TrainingSize) and
      (LStart + VisibleBytes < TrainingSize + ValidationSize), 'Corpus boundary');
    if LIndex > 0 then
    begin
      Check(LStart > PromptStart(LIndex - 1) + VisibleBytes, 'Overlapping prompts');
    end;
    for LProbe := 0 to 31 do
    begin
      LOldStart := TrainingSize + LProbe * (ValidationSize - 17) div 31;
      Check(Abs(LStart - LOldStart) > 900, 'Original probe reused');
      LOldStart := TrainingSize + LProbe * (ValidationSize - 88) div 31;
      Check(Abs(LStart - LOldStart) > 900, 'History probe reused');
    end;
    LResults.Observe(LIndex < RegionSize, LIndex >= RegionSize, 1);
  end;
  Check((LResults.MuseOnly = RegionSize) and
    (LResults.SuffixOnly = ValidationCount - RegionSize), 'Paired wins');
  Check(Abs(LResults.Difference * 31 + 29) < 1e-10, 'Paired difference sign');
  Check(Abs(LResults.Margin * 31 - 4.08454) < 1e-10, 'Regional standard error');
end;

procedure CheckControls(const ABinary: Boolean);
var
  LTraining: TMuseSpans;
  LPrompts: TMuseSpans;
  LReferences: RawByteString;
  LSource: RawByteString;
  LCounts: TSuffixCounts;
  LIndex: Integer;
  LFirst: Integer;
  LEstimate: TByteEstimate;
begin
  BuildControls(ABinary, LTraining, LPrompts, LReferences);
  LCounts := TSuffixCounts.Create(LPrompts);
  try
    for LSource in LTraining do
    begin
      LCounts.Observe(LSource);
    end;
    LFirst := 0;
    for LIndex := 0 to High(LPrompts) do
    begin
      Inc(LFirst, Ord(LReferences[LIndex + 1] = LReferences[1]));
      LEstimate := Estimate(LCounts, LPrompts[LIndex], 16, Byte(LReferences[LIndex + 1]));
      Check((LEstimate.Order = 4 - Ord(ABinary)) and (LEstimate.Total = 128) and
        (LEstimate.Support = LEstimate.Total), 'Control suffix alias or wrong target');
      LEstimate := Estimate(LCounts, LPrompts[LIndex], LEstimate.Order - 1,
        Byte(LReferences[LIndex + 1]));
      Check(LEstimate.Support * 2 = LEstimate.Total, 'Single control cue can predict target');
    end;
    Check(2 * LFirst = Length(LPrompts), 'Unbalanced validation');
  finally
    LCounts.Free;
  end;
end;

procedure CheckTrace;
var
  LIslands: TMuseIslands;
  LOptions: TGenerationOptions;
  LReader: TMemoryModelReader;
  LReply: TReplyGraph;
  LRow: String;
begin
  SetLength(LIslands, 2);
  LIslands[0].Id := 1;
  LIslands[0].Spans := ['A'];
  SetLength(LIslands[0].Links, 1);
  LIslands[0].Links[0].Target := 2;
  LIslands[0].Links[0].Cue := 'A';
  LIslands[0].Links[0].Value := #0;
  LIslands[0].Links[0].Support := 4;
  LIslands[0].Links[0].Stops := 4;
  LIslands[1].Id := 2;
  LIslands[1].Spans := [#0];
  LOptions := DefaultGenerationOptions;
  LReader := TMemoryModelReader.Create('trace', 'one', LIslands);
  try
    LReply := Generate(LReader, 'A', nil, LOptions);
    LRow := TracePrediction(LReader, 'A', 0, LOptions, LReply);
    Check(Pos('hit'#9'00'#9'41'#9, LRow) = 1, 'Binary trace');
    Check(Length(LRow.Split([#9])) = Length(String(TraceHeader).Split([#9])),
      'Trace shape changed');
    LReply.Output := '';
    LReply.Diagnostics.LookupLimited := True;
    Check(Pos('selection'#9, TracePrediction(LReader, 'A', 0, LOptions, LReply)) = 1,
      'A cap alone cannot attribute a selection error to lookup');
    Check(Pos('no-model-link'#9, TracePrediction(LReader, 'A', 255, LOptions, LReply)) = 1,
      'Missing byte attributed to a later stage');
  finally
    LReader.Free;
  end;
end;

begin
  CheckSuffix;
  CheckWindows;
  CheckControls(False);
  CheckControls(True);
  CheckTrace;
  WriteLn('PASS exact suffix, paired intervals, corpus boundaries, controls and loss trace');
end.
