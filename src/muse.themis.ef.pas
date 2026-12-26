(*
Copyright (c) 2026 mr-highball
SPDX-License-Identifier: LicenseRef-Muse-NC-1.0
Muse - noncommercial research and use with attribution.
Commercial use requires written permission. See LICENSE and NOTICE.md.
*)
unit muse.themis.ef;

{$mode delphi}
{$H+}

interface

implementation

uses
  Math,
  SysUtils,
  muse.themis.types;

type
  TSeamConditional = class(TThemisProvider)
  public
    function Score(const AFrame: TThemisFrame; const AVariant: Integer;
      out AValue: Double): Boolean; override;
  end;
  TSeamLift = class(TThemisProvider)
  public
    function Score(const AFrame: TThemisFrame; const AVariant: Integer;
      out AValue: Double): Boolean; override;
  end;
  TSeamDepth = class(TThemisProvider)
  public
    function Score(const AFrame: TThemisFrame; const AVariant: Integer;
      out AValue: Double): Boolean; override;
  end;
  TSeamReciprocalCoverage = class(TThemisProvider)
  public
    function Score(const AFrame: TThemisFrame; const AVariant: Integer;
      out AValue: Double): Boolean; override;
  end;
  TSeamPathSupport = class(TThemisProvider)
  public
    function Score(const AFrame: TThemisFrame; const AVariant: Integer;
      out AValue: Double): Boolean; override;
  end;
  TWorstPredictiveWindow = class(TThemisProvider)
  public
    function Score(const AFrame: TThemisFrame; const AVariant: Integer;
      out AValue: Double): Boolean; override;
  end;
  TTrimmedSurprisal = class(TThemisProvider)
  public
    function Score(const AFrame: TThemisFrame; const AVariant: Integer;
      out AValue: Double): Boolean; override;
  end;
  TDepthConsistency = class(TThemisProvider)
  public
    function Score(const AFrame: TThemisFrame; const AVariant: Integer;
      out AValue: Double): Boolean; override;
  end;
  TConditionalMarginalGain = class(TThemisProvider)
  public
    function Score(const AFrame: TThemisFrame; const AVariant: Integer;
      out AValue: Double): Boolean; override;
  end;
  TSurpriseRecovery = class(TThemisProvider)
  public
    function Score(const AFrame: TThemisFrame; const AVariant: Integer;
      out AValue: Double): Boolean; override;
  end;

function PointCount(const AFrame: TThemisFrame): Integer;
begin
  Result := Min(ThemisWindow, Min(Length(AFrame.Output), Length(AFrame.Points)));
end;

procedure CheckVariant(const AVariant: Integer);
begin
  if (AVariant < 0) or (AVariant > ThemisLastVariant) then
  begin
    raise EArgumentOutOfRangeException.Create('Themis variant outside [0, 1]');
  end;
end;

function Probability(const AValue: Double): Boolean;
begin
  Result := not IsNan(AValue) and not IsInfinite(AValue) and
    (AValue >= 0) and (AValue <= 1);
end;

function ValidPoints(const AFrame: TThemisFrame; const ACount: Integer): Boolean;
var
  LIndex: Integer;
begin
  if (ACount <= 0) or (ACount > PointCount(AFrame)) then
  begin
    Exit(False);
  end;
  for LIndex := 0 to ACount - 1 do
  begin
    if not Probability(AFrame.Points[LIndex].Conditional) or
      not Probability(AFrame.Points[LIndex].Marginal) or
      (AFrame.Points[LIndex].Depth < 0) then
    begin
      Exit(False);
    end;
  end;
  Result := True;
end;

function InitialCount(const AFrame: TThemisFrame; const AVariant: Integer): Integer;
const
  CWindows: array[0..1] of Integer = (4, 12);
begin
  CheckVariant(AVariant);
  Result := Min(PointCount(AFrame), CWindows[AVariant]);
end;

function GeometricConditional(const AFrame: TThemisFrame;
  const AStart, ACount: Integer): Double;
const
  CProbabilityFloor = 1.0E-12;
var
  LIndex: Integer;
  LLog: Double;
begin
  LLog := 0;
  for LIndex := AStart to AStart + ACount - 1 do
  begin
    LLog := LLog + Ln(Max(CProbabilityFloor,
      AFrame.Points[LIndex].Conditional));
  end;
  Result := Exp(LLog / ACount);
end;

function TSeamConditional.Score(const AFrame: TThemisFrame;
  const AVariant: Integer; out AValue: Double): Boolean;
var
  LCount: Integer;
begin
  LCount := InitialCount(AFrame, AVariant);
  Result := ValidPoints(AFrame, LCount);
  if Result then
  begin
    AValue := GeometricConditional(AFrame, 0, LCount);
  end;
end;

function TSeamLift.Score(const AFrame: TThemisFrame;
  const AVariant: Integer; out AValue: Double): Boolean;
const
  CPseudocount: array[0..1] of Double = (1.0E-6, 1.0E-4);
var
  LCount: Integer;
  LIndex: Integer;
  LLift: Double;
  LLogLift: Double;
begin
  LCount := InitialCount(AFrame, AVariant);
  Result := ValidPoints(AFrame, LCount);
  if not Result then
  begin
    Exit;
  end;
  LLogLift := 0;
  for LIndex := 0 to LCount - 1 do
  begin
    LLift := (AFrame.Points[LIndex].Conditional + CPseudocount[AVariant]) /
      (AFrame.Points[LIndex].Marginal + CPseudocount[AVariant]);
    LLogLift := LLogLift + Ln(LLift);
  end;
  AValue := 1 / (1 + Exp(-EnsureRange(LLogLift / LCount, -40.0, 40.0)));
end;

function TSeamDepth.Score(const AFrame: TThemisFrame;
  const AVariant: Integer; out AValue: Double): Boolean;
const
  CDepthCaps: array[0..1] of Integer = (4, 8);
var
  LCount: Integer;
  LIndex: Integer;
  LSum: Double;
begin
  LCount := InitialCount(AFrame, AVariant);
  Result := ValidPoints(AFrame, LCount);
  if not Result then
  begin
    Exit;
  end;
  LSum := 0;
  for LIndex := 0 to LCount - 1 do
  begin
    LSum := LSum + Min(CDepthCaps[AVariant],
      AFrame.Points[LIndex].Depth) / CDepthCaps[AVariant];
  end;
  AValue := LSum / LCount;
end;

function TSeamReciprocalCoverage.Score(const AFrame: TThemisFrame;
  const AVariant: Integer; out AValue: Double): Boolean;
var
  LCount: Integer;
  LCoverage: Double;
  LEvidence: Double;
  LIndex: Integer;
  LLinked: Integer;
begin
  LCount := InitialCount(AFrame, AVariant);
  Result := AFrame.HasEvidence and ValidPoints(AFrame, LCount);
  if not Result then
  begin
    Exit;
  end;
  LLinked := 0;
  for LIndex := 0 to LCount - 1 do
  begin
    Inc(LLinked, Ord((AFrame.Points[LIndex].Depth > 0) and
      (AFrame.Points[LIndex].Conditional >
      AFrame.Points[LIndex].Marginal)));
  end;
  LCoverage := LLinked / LCount;
  if AVariant = 0 then
  begin
    LEvidence := AFrame.Evidence.Relevance;
  end
  else
  begin
    LEvidence := AFrame.Evidence.Grounding;
  end;
  if not Probability(LEvidence) then
  begin
    Exit(False);
  end;
  if LCoverage + LEvidence = 0 then
  begin
    AValue := 0;
  end
  else
  begin
    AValue := 2 * LCoverage * LEvidence / (LCoverage + LEvidence);
  end;
end;

function TSeamPathSupport.Score(const AFrame: TThemisFrame;
  const AVariant: Integer; out AValue: Double): Boolean;
var
  LConditioned: Double;
  LSupport: Double;
begin
  CheckVariant(AVariant);
  Result := (AFrame.Path.Edges > 0) and
    not IsNan(AFrame.Path.Support) and not IsInfinite(AFrame.Path.Support);
  if not Result then
  begin
    Exit;
  end;
  LSupport := EnsureRange(AFrame.Path.Support / AFrame.Path.Edges, 0.0, 1.0);
  if AVariant = 0 then
  begin
    AValue := LSupport;
  end
  else
  begin
    LConditioned := EnsureRange(AFrame.Path.Conditioned /
      Double(AFrame.Path.Edges), 0.0, 1.0);
    AValue := LSupport * LConditioned;
  end;
end;

function TWorstPredictiveWindow.Score(const AFrame: TThemisFrame;
  const AVariant: Integer; out AValue: Double): Boolean;
var
  LCount: Integer;
  LIndex: Integer;
  LValue: Double;
begin
  CheckVariant(AVariant);
  LCount := PointCount(AFrame);
  Result := ValidPoints(AFrame, LCount);
  if not Result then
  begin
    Exit;
  end;
  if AVariant = 0 then
  begin
    AValue := 1;
    for LIndex := 0 to LCount - 1 do
    begin
      AValue := Min(AValue, AFrame.Points[LIndex].Conditional);
    end;
  end
  else
  begin
    if LCount < 4 then
    begin
      Exit(False);
    end;
    AValue := 1;
    for LIndex := 0 to LCount - 4 do
    begin
      LValue := GeometricConditional(AFrame, LIndex, 4);
      AValue := Min(AValue, LValue);
    end;
  end;
end;

procedure SortDoubles(var AValues: array of Double);
var
  I: Integer;
  J: Integer;
  LValue: Double;
begin
  for I := 1 to High(AValues) do
  begin
    LValue := AValues[I];
    J := I - 1;
    while (J >= 0) and (AValues[J] > LValue) do
    begin
      AValues[J + 1] := AValues[J];
      Dec(J);
    end;
    AValues[J + 1] := LValue;
  end;
end;

function TTrimmedSurprisal.Score(const AFrame: TThemisFrame;
  const AVariant: Integer; out AValue: Double): Boolean;
const
  CProbabilityFloor = 1.0E-12;
var
  LCount: Integer;
  LIndex: Integer;
  LKeep: Integer;
  LSum: Double;
  LTrim: Integer;
  LValues: array of Double;
begin
  CheckVariant(AVariant);
  LCount := PointCount(AFrame);
  Result := ValidPoints(AFrame, LCount);
  if not Result then
  begin
    Exit;
  end;
  LTrim := LCount div (8 div (1 + AVariant));
  if 2 * LTrim >= LCount then
  begin
    Exit(False);
  end;
  SetLength(LValues, LCount);
  for LIndex := 0 to LCount - 1 do
  begin
    LValues[LIndex] := -Ln(Max(CProbabilityFloor,
      AFrame.Points[LIndex].Conditional));
  end;
  SortDoubles(LValues);
  LSum := 0;
  LKeep := 0;
  for LIndex := LTrim to LCount - LTrim - 1 do
  begin
    LSum := LSum + LValues[LIndex];
    Inc(LKeep);
  end;
  AValue := Exp(-LSum / LKeep);
end;

function TDepthConsistency.Score(const AFrame: TThemisFrame;
  const AVariant: Integer; out AValue: Double): Boolean;
const
  CScales: array[0..1] of Integer = (4, 8);
var
  LCount: Integer;
  LIndex: Integer;
  LSum: Double;
begin
  CheckVariant(AVariant);
  LCount := PointCount(AFrame);
  Result := ValidPoints(AFrame, LCount) and (LCount > 1);
  if not Result then
  begin
    Exit;
  end;
  LSum := 0;
  for LIndex := 1 to LCount - 1 do
  begin
    LSum := LSum + Max(0.0, 1.0 - Abs(AFrame.Points[LIndex].Depth -
      AFrame.Points[LIndex - 1].Depth) / CScales[AVariant]);
  end;
  AValue := LSum / (LCount - 1);
end;

function TConditionalMarginalGain.Score(const AFrame: TThemisFrame;
  const AVariant: Integer; out AValue: Double): Boolean;
const
  CProbabilityFloor = 1.0E-12;
var
  LGain: Double;
  LIndex: Integer;
  LCount: Integer;
begin
  CheckVariant(AVariant);
  LCount := PointCount(AFrame);
  Result := ValidPoints(AFrame, LCount);
  if not Result then
  begin
    Exit;
  end;
  LGain := 0;
  for LIndex := 0 to LCount - 1 do
  begin
    if AVariant = 0 then
    begin
      LGain := LGain + Max(0.0, Ln(
        Max(CProbabilityFloor, AFrame.Points[LIndex].Conditional) /
        Max(CProbabilityFloor, AFrame.Points[LIndex].Marginal)));
    end
    else
    begin
      LGain := LGain + Ln(
        Max(CProbabilityFloor, AFrame.Points[LIndex].Conditional) /
        Max(CProbabilityFloor, AFrame.Points[LIndex].Marginal));
    end;
  end;
  LGain := LGain / LCount;
  if AVariant = 0 then
  begin
    AValue := 1 - Exp(-Min(40.0, LGain));
  end
  else
  begin
    AValue := 1 / (1 + Exp(-EnsureRange(LGain, -40.0, 40.0)));
  end;
end;

function TSurpriseRecovery.Score(const AFrame: TThemisFrame;
  const AVariant: Integer; out AValue: Double): Boolean;
var
  LBest: Double;
  LCount: Integer;
  LEnd: Integer;
  LIndex: Integer;
  LLook: Integer;
  LRecoveries: Double;
  LSurprises: Integer;
  LThreshold: Double;
  LValues: array of Double;
begin
  CheckVariant(AVariant);
  LCount := PointCount(AFrame);
  Result := ValidPoints(AFrame, LCount) and (LCount > 1);
  if not Result then
  begin
    Exit;
  end;
  SetLength(LValues, LCount);
  for LIndex := 0 to LCount - 1 do
  begin
    LValues[LIndex] := AFrame.Points[LIndex].Conditional;
  end;
  SortDoubles(LValues);
  LThreshold := LValues[(LCount - 1) div 4];
  LRecoveries := 0;
  LSurprises := 0;
  for LIndex := 0 to LCount - 2 do
  begin
    if AFrame.Points[LIndex].Conditional <= LThreshold then
    begin
      Inc(LSurprises);
      LEnd := Min(LCount - 1, LIndex + 1 + 3 * AVariant);
      LBest := 0;
      for LLook := LIndex + 1 to LEnd do
      begin
        LBest := Max(LBest, AFrame.Points[LLook].Conditional);
      end;
      LRecoveries := LRecoveries + LBest;
    end;
  end;
  Result := LSurprises > 0;
  if Result then
  begin
    AValue := LRecoveries / LSurprises;
  end;
end;

initialization
  RegisterThemis('E01', 'seam-conditional-likelihood', TSeamConditional);
  RegisterThemis('E02', 'seam-lift-over-marginal', TSeamLift);
  RegisterThemis('E06', 'seam-context-depth-support', TSeamDepth);
  RegisterThemis('E16', 'seam-reciprocal-coverage', TSeamReciprocalCoverage);
  RegisterThemis('E23', 'seam-island-path-support', TSeamPathSupport);
  RegisterThemis('F02', 'worst-window-log-score', TWorstPredictiveWindow);
  RegisterThemis('F04', 'trimmed-surprisal-mean', TTrimmedSurprisal);
  RegisterThemis('F10', 'depth-consistency', TDepthConsistency);
  RegisterThemis('F13', 'conditional-to-marginal-gain',
    TConditionalMarginalGain);
  RegisterThemis('F24', 'recovery-after-surprise', TSurpriseRecovery);

end.
