(*
Copyright (c) 2026 mr-highball
SPDX-License-Identifier: LicenseRef-Muse-NC-1.0
Muse - noncommercial research and use with attribution.
Commercial use requires written permission. See LICENSE and NOTICE.md.
*)
unit muse.themis.gh;

{$mode delphi}
{$H+}

interface

implementation

uses
  Math,
  SysUtils,
  muse.themis.types;

type
  TOrdinalTransitionProvider = class(TThemisProvider)
  public
    function Score(const AFrame: TThemisFrame; const AVariant: Integer;
      out AValue: Double): Boolean; override;
  end;

  TBidirectionalOrderProvider = class(TThemisProvider)
  public
    function Score(const AFrame: TThemisFrame; const AVariant: Integer;
      out AValue: Double): Boolean; override;
  end;

  TPrefixSuffixRankProvider = class(TThemisProvider)
  public
    function Score(const AFrame: TThemisFrame; const AVariant: Integer;
      out AValue: Double): Boolean; override;
  end;

  TReflectedAdjacencyProvider = class(TThemisProvider)
  public
    function Score(const AFrame: TThemisFrame; const AVariant: Integer;
      out AValue: Double): Boolean; override;
  end;

  TAffinePositionProvider = class(TThemisProvider)
  public
    function Score(const AFrame: TThemisFrame; const AVariant: Integer;
      out AValue: Double): Boolean; override;
  end;

  TTerminalEdgeSupportProvider = class(TThemisProvider)
  public
    function Score(const AFrame: TThemisFrame; const AVariant: Integer;
      out AValue: Double): Boolean; override;
  end;

  TTerminalSpecificityProvider = class(TThemisProvider)
  public
    function Score(const AFrame: TThemisFrame; const AVariant: Integer;
      out AValue: Double): Boolean; override;
  end;

  TEndInteriorContrastProvider = class(TThemisProvider)
  public
    function Score(const AFrame: TThemisFrame; const AVariant: Integer;
      out AValue: Double): Boolean; override;
  end;

  TSuffixSurvivalProvider = class(TThemisProvider)
  public
    function Score(const AFrame: TThemisFrame; const AVariant: Integer;
      out AValue: Double): Boolean; override;
  end;

  TContinuationDeficitProvider = class(TThemisProvider)
  public
    function Score(const AFrame: TThemisFrame; const AVariant: Integer;
      out AValue: Double): Boolean; override;
  end;

function WindowStart(const ALength, AVariant: Integer): Integer;
var
  LWindow: Integer;
begin
  if AVariant = 0 then
  begin
    LWindow := 32;
  end
  else
  begin
    LWindow := 96;
  end;
  Result := Max(1, ALength - LWindow + 1);
end;

function ValidVariant(const AVariant: Integer; out AValue: Double): Boolean;
begin
  AValue := 0;
  Result := (AVariant >= 0) and (AVariant <= ThemisLastVariant);
end;

function ClampScore(const AValue: Double): Double;
begin
  Result := EnsureRange(AValue, 0.0, 1.0);
end;

function TOrdinalTransitionProvider.Score(const AFrame: TThemisFrame;
  const AVariant: Integer; out AValue: Double): Boolean;
var
  LConcordant: Integer;
  LIndex: Integer;
  LStart: Integer;
  LTotal: Integer;
begin
  Result := ValidVariant(AVariant, AValue);
  if not Result or (Length(AFrame.Points) <> Length(AFrame.Output)) or
    (Length(AFrame.Points) < 2) then
  begin
    Exit(False);
  end;
  LStart := WindowStart(Length(AFrame.Points), AVariant);
  LConcordant := 0;
  LTotal := 0;
  for LIndex := LStart to High(AFrame.Points) do
  begin
    if (AFrame.Points[LIndex - 1].Depth > 0) and
      (AFrame.Points[LIndex].Depth > 0) then
    begin
      Inc(LTotal);
      Inc(LConcordant, Ord(AFrame.Points[LIndex].Depth >=
        AFrame.Points[LIndex - 1].Depth));
    end;
  end;
  Result := LTotal > 0;
  if Result then
  begin
    AValue := LConcordant / LTotal;
  end;
end;

function TBidirectionalOrderProvider.Score(const AFrame: TThemisFrame;
  const AVariant: Integer; out AValue: Double): Boolean;
var
  LForward: Integer;
  LIndex: Integer;
  LOther: Integer;
  LPairs: Integer;
  LReverse: Integer;
  LStart: Integer;
begin
  Result := ValidVariant(AVariant, AValue);
  if not Result or (Length(AFrame.Output) < 3) then
  begin
    Exit(False);
  end;
  LStart := WindowStart(Length(AFrame.Output), AVariant);
  LForward := 0;
  LReverse := 0;
  LPairs := 0;
  for LIndex := LStart to Length(AFrame.Output) - 1 do
  begin
    for LOther := LStart to Length(AFrame.Output) - 1 do
    begin
      if (AFrame.Output[LIndex] = AFrame.Output[LOther]) and
        (AFrame.Output[LIndex + 1] = AFrame.Output[LOther + 1]) then
      begin
        Inc(LForward);
      end;
      if (AFrame.Output[LIndex] = AFrame.Output[LOther + 1]) and
        (AFrame.Output[LIndex + 1] = AFrame.Output[LOther]) then
      begin
        Inc(LReverse);
      end;
      Inc(LPairs);
    end;
  end;
  Result := LPairs > 0;
  if Result then
  begin
    AValue := LForward / Max(1, LForward + LReverse);
  end;
end;

function TPrefixSuffixRankProvider.Score(const AFrame: TThemisFrame;
  const AVariant: Integer; out AValue: Double): Boolean;
var
  LIndex: Integer;
  LMatches: Integer;
  LSize: Integer;
  LStart: Integer;
begin
  Result := ValidVariant(AVariant, AValue);
  if not Result or (Length(AFrame.Output) < 2) then
  begin
    Exit(False);
  end;
  if AVariant = 0 then
  begin
    LSize := Min(8, Length(AFrame.Output) div 2);
  end
  else
  begin
    LSize := Min(32, Length(AFrame.Output) div 2);
  end;
  LStart := Length(AFrame.Output) - LSize + 1;
  LMatches := 0;
  for LIndex := 0 to LSize - 1 do
  begin
    Inc(LMatches, Ord(AFrame.Output[LIndex + 1] =
      AFrame.Output[LStart + LIndex]));
  end;
  AValue := LMatches / LSize;
end;

function TReflectedAdjacencyProvider.Score(const AFrame: TThemisFrame;
  const AVariant: Integer; out AValue: Double): Boolean;
var
  LAgreements: Integer;
  LLeft: Integer;
  LOffset: Integer;
  LPairs: Integer;
  LRight: Integer;
  LWindow: Integer;
begin
  Result := ValidVariant(AVariant, AValue);
  if not Result or (Length(AFrame.Output) < 4) then
  begin
    Exit(False);
  end;
  if AVariant = 0 then
  begin
    LWindow := Min(16, Length(AFrame.Output) div 2);
  end
  else
  begin
    LWindow := Min(48, Length(AFrame.Output) div 2);
  end;
  LAgreements := 0;
  LPairs := 0;
  for LOffset := 0 to LWindow - 2 do
  begin
    LLeft := LOffset + 1;
    LRight := Length(AFrame.Output) - LOffset;
    Inc(LPairs);
    Inc(LAgreements, Ord((AFrame.Output[LLeft] = AFrame.Output[LLeft + 1]) =
      (AFrame.Output[LRight] = AFrame.Output[LRight - 1])));
  end;
  Result := LPairs > 0;
  if Result then
  begin
    AValue := LAgreements / LPairs;
  end;
end;

function TAffinePositionProvider.Score(const AFrame: TThemisFrame;
  const AVariant: Integer; out AValue: Double): Boolean;
var
  LCount: Integer;
  LIndex: Integer;
  LMeanDepth: Double;
  LMeanPosition: Double;
  LNumerator: Double;
  LPositionVariance: Double;
  LStart: Integer;
begin
  Result := ValidVariant(AVariant, AValue);
  if not Result or (Length(AFrame.Points) <> Length(AFrame.Output)) or
    (Length(AFrame.Points) < 3) then
  begin
    Exit(False);
  end;
  LStart := WindowStart(Length(AFrame.Points), AVariant);
  LCount := Length(AFrame.Points) - LStart + 1;
  LMeanDepth := 0;
  LMeanPosition := 0;
  for LIndex := LStart - 1 to High(AFrame.Points) do
  begin
    LMeanDepth := LMeanDepth + AFrame.Points[LIndex].Depth;
    LMeanPosition := LMeanPosition + LIndex;
  end;
  LMeanDepth := LMeanDepth / LCount;
  LMeanPosition := LMeanPosition / LCount;
  LNumerator := 0;
  LPositionVariance := 0;
  for LIndex := LStart - 1 to High(AFrame.Points) do
  begin
    LNumerator := LNumerator +
      (LIndex - LMeanPosition) * (AFrame.Points[LIndex].Depth - LMeanDepth);
    LPositionVariance := LPositionVariance + Sqr(LIndex - LMeanPosition);
  end;
  Result := LPositionVariance > 0;
  if Result then
  begin
    AValue := ClampScore(0.5 + 0.5 * LNumerator /
      Max(1.0, LPositionVariance * Max(1.0, LMeanDepth)));
  end;
end;

function TTerminalEdgeSupportProvider.Score(const AFrame: TThemisFrame;
  const AVariant: Integer; out AValue: Double): Boolean;
begin
  Result := ValidVariant(AVariant, AValue);
  if not Result or not AFrame.Terminal or not AFrame.HasEvidence then
  begin
    Exit(False);
  end;
  AValue := AFrame.Evidence.Completeness;
  if AVariant = 1 then
  begin
    AValue := Sqrt(AValue);
  end;
  AValue := ClampScore(AValue);
end;

function TTerminalSpecificityProvider.Score(const AFrame: TThemisFrame;
  const AVariant: Integer; out AValue: Double): Boolean;
begin
  Result := ValidVariant(AVariant, AValue);
  if not Result or not AFrame.Terminal or not AFrame.HasEvidence then
  begin
    Exit(False);
  end;
  if AVariant = 0 then
  begin
    AValue := Min(AFrame.Evidence.Completeness, AFrame.Evidence.Relevance);
  end
  else
  begin
    AValue := Sqrt(AFrame.Evidence.Completeness * AFrame.Evidence.Relevance);
  end;
  AValue := ClampScore(AValue);
end;

function TEndInteriorContrastProvider.Score(const AFrame: TThemisFrame;
  const AVariant: Integer; out AValue: Double): Boolean;
var
  LEnd: Integer;
  LIndex: Integer;
  LMatches: Integer;
  LSize: Integer;
  LSites: Integer;
begin
  Result := ValidVariant(AVariant, AValue);
  if not Result or not AFrame.Terminal or (Length(AFrame.Output) < 2) then
  begin
    Exit(False);
  end;
  if AVariant = 0 then
  begin
    LSize := 1;
  end
  else
  begin
    LSize := Min(4, Length(AFrame.Output) div 2);
  end;
  LEnd := Length(AFrame.Output) - LSize + 1;
  LMatches := 0;
  LSites := 0;
  for LIndex := 1 to LEnd - 1 do
  begin
    Inc(LSites);
    Inc(LMatches, Ord(Copy(AFrame.Output, LIndex, LSize) =
      Copy(AFrame.Output, LEnd, LSize)));
  end;
  Result := LSites > 0;
  if Result then
  begin
    AValue := 1.0 - LMatches / LSites;
  end;
end;

function TSuffixSurvivalProvider.Score(const AFrame: TThemisFrame;
  const AVariant: Integer; out AValue: Double): Boolean;
var
  LCount: Integer;
  LIndex: Integer;
  LStart: Integer;
begin
  Result := ValidVariant(AVariant, AValue);
  if not Result or not AFrame.Terminal or
    (Length(AFrame.Points) <> Length(AFrame.Output)) or
    (Length(AFrame.Points) = 0) then
  begin
    Exit(False);
  end;
  if AVariant = 0 then
  begin
    LStart := Max(0, Length(AFrame.Points) - 4);
  end
  else
  begin
    LStart := Max(0, Length(AFrame.Points) - 16);
  end;
  LCount := 0;
  AValue := 0;
  for LIndex := LStart to High(AFrame.Points) do
  begin
    AValue := AValue + AFrame.Points[LIndex].Conditional;
    Inc(LCount);
  end;
  Result := LCount > 0;
  if Result then
  begin
    AValue := ClampScore(AValue / LCount);
  end;
end;

function TContinuationDeficitProvider.Score(const AFrame: TThemisFrame;
  const AVariant: Integer; out AValue: Double): Boolean;
var
  LIndex: Integer;
  LMaximum: Double;
  LMean: Double;
begin
  Result := ValidVariant(AVariant, AValue);
  if not Result or not AFrame.Terminal or
    (Length(AFrame.Points) <> Length(AFrame.Output)) or
    (Length(AFrame.Points) < 2) then
  begin
    Exit(False);
  end;
  LMaximum := 0;
  LMean := 0;
  for LIndex := 0 to High(AFrame.Points) - 1 do
  begin
    LMaximum := Max(LMaximum, AFrame.Points[LIndex].Conditional);
    LMean := LMean + AFrame.Points[LIndex].Conditional;
  end;
  if AVariant = 0 then
  begin
    AValue := LMaximum - AFrame.Points[High(AFrame.Points)].Conditional;
  end
  else
  begin
    LMean := LMean / High(AFrame.Points);
    AValue := LMean - AFrame.Points[High(AFrame.Points)].Conditional;
  end;
  AValue := ClampScore(0.5 + 0.5 * AValue);
end;

initialization
  RegisterThemis('G01', 'ordinal-transition-lift', TOrdinalTransitionProvider);
  RegisterThemis('G02', 'bidirectional-order-agreement',
    TBidirectionalOrderProvider);
  RegisterThemis('G03', 'prefix-suffix-rank-concordance',
    TPrefixSuffixRankProvider);
  RegisterThemis('G12', 'reflected-adjacency-support',
    TReflectedAdjacencyProvider);
  RegisterThemis('G17', 'affine-position-agreement',
    TAffinePositionProvider);
  RegisterThemis('H01', 'learned-terminal-edge-support',
    TTerminalEdgeSupportProvider);
  RegisterThemis('H02', 'terminal-occurrence-specificity',
    TTerminalSpecificityProvider);
  RegisterThemis('H03', 'end-versus-interior-contrast',
    TEndInteriorContrastProvider);
  RegisterThemis('H04', 'suffix-survival-margin', TSuffixSurvivalProvider);
  RegisterThemis('H05', 'continuation-deficit-evidence',
    TContinuationDeficitProvider);

end.
