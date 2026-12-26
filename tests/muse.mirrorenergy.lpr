(*
Copyright (c) 2026 mr-highball
SPDX-License-Identifier: LicenseRef-Muse-NC-1.0
Muse - noncommercial research and use with attribution.
Commercial use requires written permission. See LICENSE and NOTICE.md.
*)
program MuseMirrorEnergy;

{$mode delphi}
{$H+}

uses
  Math,
  SysUtils,
  muse.bia,
  muse.checks,
  muse.evaluation,
  muse.katoptron,
  muse.lynceus,
  muse.model,
  muse.termination,
  muse.topology;

function Cloud(const AId: Cardinal): TTopologyItem;
begin
  Result := Default(TTopologyItem);
  Result.Kind := tkCloud;
  Result.Id := AId;
  Result.Grounding := 1;
  Result.Density := 1;
  Result.Reliability := 1;
  Result.Proximity := 1;
end;

function BiaVote(const ADepth: Integer; const AFirst, ACount: Cardinal): TStopVote;
var
  LChild: IStopState;
  LIndex: Integer;
  LProvider: IStopProvider;
  LStep: TStopStep;
begin
  LProvider := BiaProvider;
  LStep := Default(TStopStep);
  LStep.Depth := ADepth;
  LStep.Choice := Default(TPrediction);
  SetLength(LStep.Topology.Items, ACount);
  for LIndex := 0 to Integer(ACount) - 1 do
  begin
    LStep.Topology.Items[LIndex] := Cloud(AFirst + Cardinal(LIndex));
  end;
  LStep.Topology.CloudCount := ACount;
  LProvider.Evaluate(LStep, nil, LChild, Result);
end;

function Trace(const AVotes: array of TStopVote): TStopTrace;
var
  LIndex: Integer;
begin
  Result := Default(TStopTrace);
  SetLength(Result.Steps, 1);
  SetLength(Result.Steps[0].Votes, Length(AVotes));
  for LIndex := 0 to High(AVotes) do
  begin
    Result.Steps[0].Votes[LIndex] := AVotes[LIndex];
  end;
end;

function Extend(const ATrace: TStopTrace; const AVote: TStopVote): TStopTrace;
var
  LIndex: Integer;
begin
  Result := ATrace;
  LIndex := Length(Result.Steps);
  SetLength(Result.Steps, LIndex + 1);
  SetLength(Result.Steps[LIndex].Votes, 1);
  Result.Steps[LIndex].Votes[0] := AVote;
end;

function Layout(const ACount: Integer; const AUncertainty: Double): TOutputIslands;
var
  LIndex: Integer;
begin
  Result := nil;
  SetLength(Result, ACount);
  for LIndex := 0 to High(Result) do
  begin
    Result[LIndex].First := LIndex + 1;
    Result[LIndex].Width := 1;
    Result[LIndex].Previous := LIndex - 1;
    Result[LIndex].Following := LIndex + 1;
    Result[LIndex].Uncertainty := AUncertainty;
  end;
  if ACount > 0 then
  begin
    Result[High(Result)].Following := -1;
  end;
end;

procedure CheckNear(const AActual, AExpected: Double; const AMessage: String);
begin
  Check(Abs(AActual - AExpected) < 1.0e-9, AMessage +
    ' actual=' + FloatToStr(AActual) + ' expected=' + FloatToStr(AExpected));
end;

procedure Main;
var
  LDuplicate: TStopTrace;
  LEmpty: TStopTrace;
  LFull: TStopTrace;
  LHigh: TOutputIslands;
  LLow: TOutputIslands;
  LMeter: TReflectionMeter;
  LMeterChanged: TReflectionMeter;
  LMeterUnchanged: TReflectionMeter;
  LPrevious: Integer;
  LReading: TBiaReading;
  LReadingChanged: TBiaReading;
  LReadingUnchanged: TBiaReading;
  LResult: Integer;
  LSmall: TOutputIslands;
  LStrong: TStopTrace;
  LWeak: TStopTrace;
  LVote: TStopVote;
  LIndex: Integer;
begin
  LEmpty := Default(TStopTrace);
  LVote := BiaVote(0, 100, 4);
  CheckNear(BiaReading(LVote).Recharge, 8, 'Fixture did not fill Bia recharge');
  LFull := Trace([LVote]);
  LLow := Layout(2500, 0.02);
  LHigh := Layout(2500, 0.9);
  LSmall := Layout(64, 0.02);

  LMeter.Start;
  LResult := LMeter.Allocate(LHigh, 0, LFull, LReading);
  Check(LResult = 32, 'High-demand opening sweep did not reach the safety cap');
  CheckNear(LReading.Recharge, 8, 'Opening trace credit changed');
  CheckNear(LReading.Cost, LResult, 'Inspected cells were not fully charged');
  CheckNear(LReading.EnergyAfter,
    LReading.EnergyBefore + LReading.Recharge - LReading.Cost,
    'Bia settlement did not balance');
  LPrevious := LResult;
  for LIndex := 1 to MaximumReflectionPasses - 1 do
  begin
    LResult := LMeter.Allocate(LHigh, 0, LFull, LReading);
    Check(LResult >= 1, 'Adaptive sweep exhausted before the final pass');
    if LPrevious > 1 then
    begin
      Check(LResult < LPrevious, 'Subsequent reflection budget did not shrink: ' +
        IntToStr(LPrevious) + ' -> ' + IntToStr(LResult));
    end
    else
    begin
      Check(LResult = 1, 'Minimum reflection budget did not remain at one');
    end;
    CheckNear(LReading.Recharge, 0, 'Repeated trace received credit');
    LPrevious := LResult;
  end;
  Check(LResult = 1, 'Adaptive sweep did not taper to one cell');
  Check(LMeter.Allocate(LHigh, 0, LFull, LReading) = 0,
    'Meter exceeded the eight-pass safety limit');

  LMeter.Start;
  LResult := LMeter.Allocate(LLow, 0, LEmpty, LReading);
  LMeterChanged.Start;
  Check(LMeterChanged.Allocate(LHigh, 0, LEmpty, LReadingChanged) > LResult,
    'Mean uncertainty did not increase graph demand');
  LMeterUnchanged.Start;
  Check(LMeterUnchanged.Allocate(LSmall, 0, LEmpty, LReadingUnchanged) < LResult,
    'Graph size did not increase graph demand');
  Check(LMeterUnchanged.CellLimit <= Length(LSmall),
    'Small graph exceeded its cell count');

  LLow := Layout(2500, 0.3);
  LMeterChanged.Start;
  LPrevious := LMeterChanged.Allocate(LLow, 0, LEmpty, LReadingChanged);
  LMeterUnchanged.Start;
  Check(LMeterUnchanged.Allocate(LLow, 0, LEmpty, LReadingUnchanged) = LPrevious,
    'Identical opening sweeps diverged');
  Check(LMeterChanged.Allocate(LLow, LPrevious, LEmpty, LReadingChanged) >
    LMeterUnchanged.Allocate(LLow, 0, LEmpty, LReadingUnchanged),
    'Useful inspections did not retain more breadth');

  LSmall := Layout(3, 1);
  LMeter.Start;
  Check(LMeter.Allocate(LSmall, 0, LEmpty, LReading) <= 3,
    'Small graph did not cap reflection allocation');

  LDuplicate := Trace([LVote, BiaVote(0, 100, 4)]);
  LMeter.Start;
  LResult := LMeter.Allocate(LHigh, 0, LDuplicate, LReading);
  Check(LResult > 0, 'Duplicate Bia fixture allocated no work');
  CheckNear(LReading.Recharge, 8,
    'Duplicate Bia instances multiplied family energy');
  LMeter.Allocate(LHigh, 0, LDuplicate, LReading);
  CheckNear(LReading.Recharge, 0, 'Repeated trace received credit');

  LWeak := Trace([BiaVote(0, 200, 1)]);
  LStrong := Extend(LWeak, BiaVote(1, 201, 1));
  LMeter.Start;
  Check(LMeter.Allocate(LLow, 0, LWeak, LReading) > 0,
    'Weak trace allocated no work');
  CheckNear(LReading.Recharge, 2, 'Weak trace fixture changed');
  Check(LMeter.Allocate(LLow, 0, LStrong, LReading) > 0,
    'Stronger trace allocated no work');
  CheckNear(LReading.Recharge, 2 * Sqr(DefaultBiaOptions.RechargeDecay),
    'Stronger trace did not earn only depth-decayed growth');
  Check(LMeter.Allocate(LLow, 0, LStrong, LReading) > 0,
    'Repeated stronger trace exhausted prematurely');
  CheckNear(LReading.Recharge, 0, 'Repeated stronger trace earned energy');

  LMeter.Start;
  Check(LMeter.Allocate(LHigh, 0, LFull, LReading) = 32,
    'Independent Start did not restore adaptive opening allocation');
  CheckNear(LReading.Recharge, 8,
    'Independent Start retained prior trace peak');

  WriteLn('PASS Katoptron reflection meter follows bounded Bia energy');
end;

begin
  Main;
end.
