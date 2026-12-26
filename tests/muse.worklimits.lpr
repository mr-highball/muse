(*
Copyright (c) 2026 mr-highball
SPDX-License-Identifier: LicenseRef-Muse-NC-1.0
Muse - noncommercial research and use with attribution.
Commercial use requires written permission. See LICENSE and NOTICE.md.
*)

program MuseWorklimits;

{$mode delphi}
{$H+}

uses
  SysUtils,
  muse.adaptive,
  muse.checks,
  muse.generation,
  muse.lookup,
  muse.model,
  muse.training;

procedure Main;
var
  LReader: TMemoryModelReader;
  LBase: TGenerationOptions;
  LShort: TGenerationOptions;
  LLong: TGenerationOptions;
  LEmpty: TGenerationOptions;
  LBounded: TGenerationOptions;
  LHistory: TMuseSpans;
begin
  LReader := TMemoryModelReader.Create('study', 'r1',
    Train(['ABCDEFGHIJK', 'ABCDHJKL', 'ABCDXYZ', 'X'#0#255'XYZ'], 1, 2));
  try
    LBase := AdaptiveWorkLimits(DefaultGenerationOptions);
    LShort := AdaptiveGenerationOptions(LReader, 'A', LBase);
    LLong := AdaptiveGenerationOptions(LReader, 'ABCDEFGH', LBase);
    LEmpty := AdaptiveGenerationOptions(LReader, '!!!!!!!!', LBase);
    WriteLn('rounds short=', LShort.MaxRounds, ' active=', LLong.MaxRounds,
      ' unseen=', LEmpty.MaxRounds, ' clouds=', LLong.CloudLookup.Clouds);
    Check((LLong.MaxRounds > LShort.MaxRounds) and
      (LLong.MaxRounds > LEmpty.MaxRounds) and
      (LLong.Lookup.Islands > LShort.Lookup.Islands) and
      (LLong.CloudLookup.Clouds > LShort.CloudLookup.Clouds),
      'Adaptive survey did not respond to learned prompt evidence');
    LHistory := ['ABCDEFGHIJK'];
    LBounded := AdaptiveGenerationOptions(LReader, 'A', LBase, LHistory);
    Check(LBounded.MaxRounds > LShort.MaxRounds, 'History missing from work estimate');
    LBase.MaxBytes := 0;
    LBase.MaxRounds := 3;
    LBase.MaxBacktracks := 0;
    LBase.CloudLookup.Clouds := 1;
    LBase.CloudLookup.MaxActiveStates := 1;
    LBase.Seed := 9;
    LBounded := AdaptiveGenerationOptions(LReader, 'ABCDEFGH', LBase);
    Check((LBounded.MaxBytes = 0) and (LBounded.MaxRounds = 3) and
      (LBounded.MaxBacktracks = 0) and (LBounded.CloudLookup.Clouds = 1) and
      (LBounded.CloudLookup.MaxActiveStates = 1) and (LBounded.Seed = 9),
      'An explicit ceiling or seed was lost');
    LBase := AdaptiveWorkLimits(DefaultGenerationOptions);
    LBase.CloudLookup.Enabled := False;
    LBounded := AdaptiveGenerationOptions(LReader, #0#255, LBase);
    Check(not LBounded.CloudLookup.Enabled and (LBounded.MaxRounds > 0),
      'Disabled cloud mode or binary prompt was lost');
  finally
    LReader.Free;
  end;
  WriteLn('PASS prompt-adaptive work and manual ceilings');
end;

begin
  Main;
end.
