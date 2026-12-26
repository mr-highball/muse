(*
Copyright (c) 2026 mr-highball
SPDX-License-Identifier: LicenseRef-Muse-NC-1.0
Muse - noncommercial research and use with attribution.
Commercial use requires written permission. See LICENSE and NOTICE.md.
*)
unit muse.themis.cd;

{$mode delphi}
{$H+}

interface

implementation

uses
  Math,
  SysUtils,
  muse.themis.types;

type
  TRunContinuationProvider = class(TThemisProvider)
  public
    function Score(const AFrame: TThemisFrame; const AVariant: Integer;
      out AValue: Double): Boolean; override;
  end;
  TPeriodConsistencyProvider = class(TThemisProvider)
  public
    function Score(const AFrame: TThemisFrame; const AVariant: Integer;
      out AValue: Double): Boolean; override;
  end;
  TNestedRepeatProvider = class(TThemisProvider)
  public
    function Score(const AFrame: TThemisFrame; const AVariant: Integer;
      out AValue: Double): Boolean; override;
  end;
  TMultiscaleRecurrenceProvider = class(TThemisProvider)
  public
    function Score(const AFrame: TThemisFrame; const AVariant: Integer;
      out AValue: Double): Boolean; override;
  end;
  TAntiCopyResidualProvider = class(TThemisProvider)
  public
    function Score(const AFrame: TThemisFrame; const AVariant: Integer;
      out AValue: Double): Boolean; override;
  end;
  TByteEntropyProvider = class(TThemisProvider)
  public
    function Score(const AFrame: TThemisFrame; const AVariant: Integer;
      out AValue: Double): Boolean; override;
  end;
  TCompressionGainProvider = class(TThemisProvider)
  public
    function Score(const AFrame: TThemisFrame; const AVariant: Integer;
      out AValue: Double): Boolean; override;
  end;
  TDistinctSpanGrowthProvider = class(TThemisProvider)
  public
    function Score(const AFrame: TThemisFrame; const AVariant: Integer;
      out AValue: Double): Boolean; override;
  end;
  TChunkCompressionDistanceProvider = class(TThemisProvider)
  public
    function Score(const AFrame: TThemisFrame; const AVariant: Integer;
      out AValue: Double): Boolean; override;
  end;
  TContextBranchingEntropyProvider = class(TThemisProvider)
  public
    function Score(const AFrame: TThemisFrame; const AVariant: Integer;
      out AValue: Double): Boolean; override;
  end;

function ValidVariant(const AVariant: Integer): Boolean;
begin
  Result := (AVariant >= 0) and (AVariant <= ThemisLastVariant);
end;

function SameSpanAt(const ABytes: RawByteString; const ALeft, ARight,
  AWidth: Integer): Boolean;
var
  LIndex: Integer;
begin
  Result := False;
  if (AWidth <= 0) or (ALeft < 1) or (ARight < 1) or
    (ALeft + AWidth - 1 > Length(ABytes)) or
    (ARight + AWidth - 1 > Length(ABytes)) then
  begin
    Exit;
  end;
  for LIndex := 0 to AWidth - 1 do
  begin
    if ABytes[ALeft + LIndex] <> ABytes[ARight + LIndex] then
    begin
      Exit;
    end;
  end;
  Result := True;
end;

function DistinctRatio(const ABytes: RawByteString;
  const AWidth: Integer): Double;
var
  LCount: Integer;
  LIndex: Integer;
  LPrior: Integer;
  LUnique: Integer;
begin
  LCount := Length(ABytes) - AWidth + 1;
  if LCount <= 0 then
  begin
    Exit(0);
  end;
  LUnique := 0;
  for LIndex := 1 to LCount do
  begin
    LPrior := 1;
    while (LPrior < LIndex) and
      not SameSpanAt(ABytes, LPrior, LIndex, AWidth) do
    begin
      Inc(LPrior);
    end;
    if LPrior = LIndex then
    begin
      Inc(LUnique);
    end;
  end;
  Result := LUnique / LCount;
end;

function RepeatedRatio(const ABytes: RawByteString;
  const AWidth: Integer): Double;
begin
  if Length(ABytes) < AWidth then
  begin
    Exit(0);
  end;
  Result := 1.0 - DistinctRatio(ABytes, AWidth);
end;

function TRunContinuationProvider.Score(const AFrame: TThemisFrame;
  const AVariant: Integer; out AValue: Double): Boolean;
var
  LIndex: Integer;
  LScale: Integer;
  LRun: Integer;
begin
  Result := ValidVariant(AVariant) and (AFrame.Output <> '');
  if not Result then
  begin
    Exit;
  end;
  LRun := 1;
  LIndex := Length(AFrame.Output);
  while (LIndex > 1) and
    (AFrame.Output[LIndex] = AFrame.Output[LIndex - 1]) do
  begin
    Inc(LRun);
    Dec(LIndex);
  end;
  if AVariant = 0 then
  begin
    LScale := 4;
  end
  else
  begin
    LScale := 12;
  end;
  AValue := Min(1.0, LRun / LScale);
end;

function TPeriodConsistencyProvider.Score(const AFrame: TThemisFrame;
  const AVariant: Integer; out AValue: Double): Boolean;
var
  LBest: Double;
  LEqual: Integer;
  LIndex: Integer;
  LLimit: Integer;
  LPeriod: Integer;
begin
  Result := ValidVariant(AVariant) and (Length(AFrame.Output) >= 4);
  if not Result then
  begin
    Exit;
  end;
  if AVariant = 0 then
  begin
    LLimit := Min(8, Length(AFrame.Output) div 2);
  end
  else
  begin
    LLimit := Min(32, Length(AFrame.Output) div 2);
  end;
  LBest := 0;
  for LPeriod := 1 to LLimit do
  begin
    LEqual := 0;
    for LIndex := LPeriod + 1 to Length(AFrame.Output) do
    begin
      Inc(LEqual, Ord(AFrame.Output[LIndex] =
        AFrame.Output[LIndex - LPeriod]));
    end;
    LBest := Max(LBest, LEqual / (Length(AFrame.Output) - LPeriod));
  end;
  AValue := LBest;
end;

function TNestedRepeatProvider.Score(const AFrame: TThemisFrame;
  const AVariant: Integer; out AValue: Double): Boolean;
var
  LHits: Integer;
  LIndex: Integer;
  LLimit: Integer;
  LTests: Integer;
  LWidth: Integer;
begin
  Result := ValidVariant(AVariant) and (Length(AFrame.Output) >= 4);
  if not Result then
  begin
    Exit;
  end;
  if AVariant = 0 then
  begin
    LLimit := 4;
  end
  else
  begin
    LLimit := 12;
  end;
  LHits := 0;
  LTests := 0;
  for LWidth := 1 to Min(LLimit, Length(AFrame.Output) div 2) do
  begin
    for LIndex := 1 to Length(AFrame.Output) - 2 * LWidth + 1 do
    begin
      Inc(LTests);
      Inc(LHits, Ord(SameSpanAt(AFrame.Output, LIndex,
        LIndex + LWidth, LWidth)));
    end;
  end;
  Result := LTests > 0;
  if Result then
  begin
    AValue := Sqrt(LHits / LTests);
  end;
end;

function TMultiscaleRecurrenceProvider.Score(const AFrame: TThemisFrame;
  const AVariant: Integer; out AValue: Double): Boolean;
var
  LScale: Integer;
  LStart: Integer;
  LValue: Double;
  LWidth: Integer;
begin
  Result := ValidVariant(AVariant) and (Length(AFrame.Output) >= 4);
  if not Result then
  begin
    Exit;
  end;
  if AVariant = 0 then
  begin
    LStart := 1;
  end
  else
  begin
    LStart := 2;
  end;
  LValue := 0;
  LScale := 0;
  LWidth := LStart;
  while (LWidth <= Min(16, Length(AFrame.Output) div 2)) do
  begin
    LValue := LValue + RepeatedRatio(AFrame.Output, LWidth);
    Inc(LScale);
    LWidth := LWidth * 2;
  end;
  Result := LScale > 0;
  if Result then
  begin
    AValue := LValue / LScale;
  end;
end;

function TAntiCopyResidualProvider.Score(const AFrame: TThemisFrame;
  const AVariant: Integer; out AValue: Double): Boolean;
var
  LGraph: Double;
  LWidth: Integer;
begin
  Result := ValidVariant(AVariant) and (Length(AFrame.Output) >= 2);
  if not Result then
  begin
    Exit;
  end;
  LWidth := 2 + 2 * AVariant;
  if AFrame.Path.Edges > 0 then
  begin
    LGraph := (AFrame.Path.Joins + AFrame.Path.Conditioned) /
      Max(1.0, 2.0 * AFrame.Path.Edges);
  end
  else if AFrame.HasEvidence then
  begin
    LGraph := 0.5 * (AFrame.Evidence.Coherence +
      AFrame.Evidence.Grounding);
  end
  else
  begin
    Exit(False);
  end;
  AValue := Min(1.0, DistinctRatio(AFrame.Output, LWidth) * LGraph);
end;

function TByteEntropyProvider.Score(const AFrame: TThemisFrame;
  const AVariant: Integer; out AValue: Double): Boolean;
var
  LCounts: array[Byte] of Integer;
  LIndex: Integer;
  LProbability: Double;
  LValue: Double;
begin
  Result := ValidVariant(AVariant) and (Length(AFrame.Output) >= 2);
  if not Result then
  begin
    Exit;
  end;
  FillChar(LCounts, SizeOf(LCounts), 0);
  for LIndex := 1 to Length(AFrame.Output) do
  begin
    Inc(LCounts[Byte(AFrame.Output[LIndex])]);
  end;
  LValue := 0;
  for LIndex := 0 to 255 do
  begin
    if LCounts[LIndex] > 0 then
    begin
      LProbability := LCounts[LIndex] / Length(AFrame.Output);
      LValue := LValue - LProbability * Ln(LProbability);
    end;
  end;
  if AVariant = 0 then
  begin
    AValue := LValue / Ln(Min(256, Length(AFrame.Output)));
  end
  else
  begin
    AValue := (Exp(LValue) - 1) /
      Max(1, Min(255, Length(AFrame.Output) - 1));
  end;
  AValue := EnsureRange(AValue, 0.0, 1.0);
end;

function TCompressionGainProvider.Score(const AFrame: TThemisFrame;
  const AVariant: Integer; out AValue: Double): Boolean;
var
  LFirst: Double;
  LSecond: Double;
begin
  Result := ValidVariant(AVariant) and (Length(AFrame.Output) >= 8);
  if not Result then
  begin
    Exit;
  end;
  if AVariant = 0 then
  begin
    LFirst := RepeatedRatio(AFrame.Output, 2);
    LSecond := RepeatedRatio(AFrame.Output, 4);
  end
  else
  begin
    LFirst := RepeatedRatio(AFrame.Output, 4);
    LSecond := RepeatedRatio(AFrame.Output, 8);
  end;
  AValue := EnsureRange(0.4 * LFirst + 0.6 * LSecond, 0.0, 1.0);
end;

function TDistinctSpanGrowthProvider.Score(const AFrame: TThemisFrame;
  const AVariant: Integer; out AValue: Double): Boolean;
var
  LBase: Double;
  LWide: Double;
  LWidth: Integer;
begin
  Result := ValidVariant(AVariant) and (Length(AFrame.Output) >= 6);
  if not Result then
  begin
    Exit;
  end;
  LWidth := 2 + AVariant;
  LBase := DistinctRatio(AFrame.Output, LWidth);
  LWide := DistinctRatio(AFrame.Output, 2 * LWidth);
  AValue := EnsureRange(0.5 + 0.5 * (LWide - LBase), 0.0, 1.0);
end;

function TChunkCompressionDistanceProvider.Score(const AFrame: TThemisFrame;
  const AVariant: Integer; out AValue: Double): Boolean;
var
  LCommon: Integer;
  LCountA: Integer;
  LCountB: Integer;
  LIndex: Integer;
  LMiddle: Integer;
  LOther: Integer;
  LWidth: Integer;
begin
  Result := ValidVariant(AVariant) and (Length(AFrame.Output) >= 8);
  if not Result then
  begin
    Exit;
  end;
  LWidth := 2 + 2 * AVariant;
  LMiddle := Length(AFrame.Output) div 2;
  LCountA := Max(0, LMiddle - LWidth + 1);
  LCountB := Max(0, Length(AFrame.Output) - LMiddle - LWidth + 1);
  LCommon := 0;
  for LIndex := 1 to LCountA do
  begin
    LOther := LMiddle + 1;
    while (LOther <= Length(AFrame.Output) - LWidth + 1) and
      not SameSpanAt(AFrame.Output, LIndex, LOther, LWidth) do
    begin
      Inc(LOther);
    end;
    Inc(LCommon, Ord(LOther <= Length(AFrame.Output) - LWidth + 1));
  end;
  Result := (LCountA > 0) and (LCountB > 0);
  if Result then
  begin
    AValue := 1.0 - LCommon / Max(LCountA, LCountB);
  end;
end;

function TContextBranchingEntropyProvider.Score(const AFrame: TThemisFrame;
  const AVariant: Integer; out AValue: Double): Boolean;
var
  LBranch: Integer;
  LCounts: array[Byte] of Integer;
  LContext: Integer;
  LEntropy: Double;
  LIndex: Integer;
  LOther: Integer;
  LProbability: Double;
  LSum: Double;
  LTotal: Integer;
  LTransitions: Integer;
  LWidth: Integer;
begin
  Result := ValidVariant(AVariant) and (Length(AFrame.Output) >= 4);
  if not Result then
  begin
    Exit;
  end;
  LWidth := 1 + AVariant;
  LSum := 0;
  LTotal := 0;
  for LContext := 1 to Length(AFrame.Output) - LWidth do
  begin
    FillChar(LCounts, SizeOf(LCounts), 0);
    LBranch := 0;
    LTransitions := 0;
    for LIndex := LContext to Length(AFrame.Output) - LWidth do
    begin
      if SameSpanAt(AFrame.Output, LContext, LIndex, LWidth) then
      begin
        LOther := Byte(AFrame.Output[LIndex + LWidth]);
        if LCounts[LOther] = 0 then
        begin
          Inc(LBranch);
        end;
        Inc(LCounts[LOther]);
        Inc(LTransitions);
      end;
    end;
    if LBranch > 1 then
    begin
      LEntropy := 0;
      for LIndex := 0 to 255 do
      begin
        if LCounts[LIndex] > 0 then
        begin
          LProbability := LCounts[LIndex] / LTransitions;
          LEntropy := LEntropy - LProbability * Ln(LProbability);
        end;
      end;
      LSum := LSum + LEntropy / Ln(LBranch);
      Inc(LTotal);
    end;
  end;
  Result := LTotal > 0;
  if Result then
  begin
    AValue := EnsureRange(LSum / LTotal, 0.0, 1.0);
  end;
end;

initialization
  RegisterThemis('C01', 'supported-run-continuation', TRunContinuationProvider);
  RegisterThemis('C04', 'period-consistency-posterior', TPeriodConsistencyProvider);
  RegisterThemis('C12', 'nested-repeat-balance', TNestedRepeatProvider);
  RegisterThemis('C28', 'multiscale-recurrence-agreement', TMultiscaleRecurrenceProvider);
  RegisterThemis('C44', 'anti-copy-residual', TAntiCopyResidualProvider);
  RegisterThemis('D01', 'byte-histogram-entropy', TByteEntropyProvider);
  RegisterThemis('D04', 'compression-gain-curve', TCompressionGainProvider);
  RegisterThemis('D06', 'distinct-span-growth', TDistinctSpanGrowthProvider);
  RegisterThemis('D30', 'chunk-compression-distance', TChunkCompressionDistanceProvider);
  RegisterThemis('D39', 'context-branching-entropy', TContextBranchingEntropyProvider);

end.
