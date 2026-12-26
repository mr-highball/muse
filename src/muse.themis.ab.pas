(*
Copyright (c) 2026 mr-highball
SPDX-License-Identifier: LicenseRef-Muse-NC-1.0
Muse - noncommercial research and use with attribution.
Commercial use requires written permission. See LICENSE and NOTICE.md.
*)
unit muse.themis.ab;

{$mode delphi}
{$H+}

interface

implementation

uses
  Math,
  SysUtils,
  muse.themis.types;

type
  TSymmetricPromptOutputCoverage = class(TThemisProvider)
  public
    function Score(const AFrame: TThemisFrame; const AVariant: Integer;
      out AValue: Double): Boolean; override;
  end;

  TPromptReconstructionLikelihood = class(TThemisProvider)
  public
    function Score(const AFrame: TThemisFrame; const AVariant: Integer;
      out AValue: Double): Boolean; override;
  end;

  TConditionalOutputLift = class(TThemisProvider)
  public
    function Score(const AFrame: TThemisFrame; const AVariant: Integer;
      out AValue: Double): Boolean; override;
  end;

  TPromptLongestSharedSpan = class(TThemisProvider)
  public
    function Score(const AFrame: TThemisFrame; const AVariant: Integer;
      out AValue: Double): Boolean; override;
  end;

  TBidirectionalRelationCoverage = class(TThemisProvider)
  public
    function Score(const AFrame: TThemisFrame; const AVariant: Integer;
      out AValue: Double): Boolean; override;
  end;

  TRecentFrameConditionalLift = class(TThemisProvider)
  public
    function Score(const AFrame: TThemisFrame; const AVariant: Integer;
      out AValue: Double): Boolean; override;
  end;

  TMultiLagCueDecay = class(TThemisProvider)
  public
    function Score(const AFrame: TThemisFrame; const AVariant: Integer;
      out AValue: Double): Boolean; override;
  end;

  TCrossFrameRelationChain = class(TThemisProvider)
  public
    function Score(const AFrame: TThemisFrame; const AVariant: Integer;
      out AValue: Double): Boolean; override;
  end;

  THistoryFrameRetrievalRank = class(TThemisProvider)
  public
    function Score(const AFrame: TThemisFrame; const AVariant: Integer;
      out AValue: Double): Boolean; override;
  end;

  TFrameTransitionCompatibility = class(TThemisProvider)
  public
    function Score(const AFrame: TThemisFrame; const AVariant: Integer;
      out AValue: Double): Boolean; override;
  end;

function WindowMatch(const ALeft, ARight: RawByteString;
  const AWidth: Integer): Double;
var
  LHits: Integer;
  LIndex: Integer;
  LOther: Integer;
  LWindows: Integer;
begin
  Result := 0;
  LWindows := Length(ARight) - AWidth + 1;
  if (AWidth <= 0) or (Length(ALeft) < AWidth) or (LWindows <= 0) then
  begin
    Exit;
  end;
  LHits := 0;
  for LIndex := 1 to LWindows do
  begin
    for LOther := 1 to Length(ALeft) - AWidth + 1 do
    begin
      if CompareByte(ALeft[LOther], ARight[LIndex], AWidth) = 0 then
      begin
        Inc(LHits);
        Break;
      end;
    end;
  end;
  Result := LHits / LWindows;
end;

function LongestShared(const ALeft, ARight: RawByteString): Integer;
var
  LIndex: Integer;
  LLength: Integer;
  LOther: Integer;
begin
  Result := 0;
  for LIndex := 1 to Length(ALeft) do
  begin
    for LOther := 1 to Length(ARight) do
    begin
      LLength := 0;
      while (LIndex + LLength <= Length(ALeft)) and
        (LOther + LLength <= Length(ARight)) and
        (ALeft[LIndex + LLength] = ARight[LOther + LLength]) do
      begin
        Inc(LLength);
      end;
      Result := Max(Result, LLength);
    end;
  end;
end;

function Harmonic(const ALeft, ARight: Double): Double;
begin
  if (ALeft <= 0) or (ARight <= 0) then
  begin
    Exit(0);
  end;
  Result := 2 * ALeft * ARight / (ALeft + ARight);
end;

function TSymmetricPromptOutputCoverage.Score(const AFrame: TThemisFrame;
  const AVariant: Integer; out AValue: Double): Boolean;
var
  LForward: Double;
  LReverse: Double;
  LWidth: Integer;
begin
  LWidth := 1 + EnsureRange(AVariant, 0, 1);
  Result := (Length(AFrame.Prompt) >= LWidth) and
    (Length(AFrame.Output) >= LWidth);
  if not Result then
  begin
    Exit;
  end;
  LForward := WindowMatch(AFrame.Prompt, AFrame.Output, LWidth);
  LReverse := WindowMatch(AFrame.Output, AFrame.Prompt, LWidth);
  AValue := Sqrt(LForward * LReverse);
end;

function TPromptReconstructionLikelihood.Score(const AFrame: TThemisFrame;
  const AVariant: Integer; out AValue: Double): Boolean;
var
  LWidth: Integer;
begin
  LWidth := 2 + EnsureRange(AVariant, 0, 1) * 2;
  Result := (Length(AFrame.Prompt) >= LWidth) and
    (Length(AFrame.Output) >= LWidth);
  if Result then
  begin
    AValue := WindowMatch(AFrame.Output, AFrame.Prompt, LWidth);
  end;
end;

function TConditionalOutputLift.Score(const AFrame: TThemisFrame;
  const AVariant: Integer; out AValue: Double): Boolean;
begin
  Result := AFrame.HasEvidence;
  if not Result then
  begin
    Exit;
  end;
  if AVariant = 0 then
  begin
    AValue := AFrame.Evidence.Relevance;
  end
  else
  begin
    AValue := Harmonic(AFrame.Evidence.Relevance,
      AFrame.Evidence.Grounding);
  end;
end;

function TPromptLongestSharedSpan.Score(const AFrame: TThemisFrame;
  const AVariant: Integer; out AValue: Double): Boolean;
var
  LLongest: Integer;
  LScale: Integer;
begin
  Result := (AFrame.Prompt <> '') and (AFrame.Output <> '');
  if not Result then
  begin
    Exit;
  end;
  LLongest := LongestShared(AFrame.Prompt, AFrame.Output);
  if AVariant = 0 then
  begin
    LScale := Min(Length(AFrame.Prompt), Length(AFrame.Output));
  end
  else
  begin
    LScale := Max(1, Length(AFrame.Output));
  end;
  AValue := Sqrt(LLongest / LScale);
end;

function TBidirectionalRelationCoverage.Score(const AFrame: TThemisFrame;
  const AVariant: Integer; out AValue: Double): Boolean;
var
  LBytes: Double;
  LRelation: Double;
begin
  Result := AFrame.HasEvidence and (AFrame.Prompt <> '') and
    (AFrame.Output <> '');
  if not Result then
  begin
    Exit;
  end;
  LBytes := Harmonic(WindowMatch(AFrame.Prompt, AFrame.Output, 1),
    WindowMatch(AFrame.Output, AFrame.Prompt, 1));
  if AVariant = 0 then
  begin
    LRelation := AFrame.Evidence.Relevance;
  end
  else
  begin
    LRelation := Harmonic(AFrame.Evidence.Relevance,
      AFrame.Evidence.Grounding);
  end;
  AValue := Harmonic(LBytes, LRelation);
end;

function TRecentFrameConditionalLift.Score(const AFrame: TThemisFrame;
  const AVariant: Integer; out AValue: Double): Boolean;
var
  LWidth: Integer;
begin
  LWidth := 1 + EnsureRange(AVariant, 0, 1) * 2;
  Result := (Length(AFrame.History) > 0) and
    (Length(AFrame.History[High(AFrame.History)]) >= LWidth) and
    (Length(AFrame.Output) >= LWidth);
  if Result then
  begin
    AValue := WindowMatch(AFrame.History[High(AFrame.History)],
      AFrame.Output, LWidth);
  end;
end;

function TMultiLagCueDecay.Score(const AFrame: TThemisFrame;
  const AVariant: Integer; out AValue: Double): Boolean;
var
  LDecay: Double;
  LFrame: Integer;
  LTotal: Double;
  LWeight: Double;
  LWidth: Integer;
begin
  LWidth := 1 + EnsureRange(AVariant, 0, 1);
  Result := (Length(AFrame.History) > 0) and
    (Length(AFrame.Output) >= LWidth);
  if not Result then
  begin
    Exit;
  end;
  LDecay := 0.5;
  if AVariant <> 0 then
  begin
    LDecay := 0.8;
  end;
  LWeight := 1;
  LTotal := 0;
  AValue := 0;
  for LFrame := High(AFrame.History) downto 0 do
  begin
    AValue := AValue + LWeight *
      WindowMatch(AFrame.History[LFrame], AFrame.Output, LWidth);
    LTotal := LTotal + LWeight;
    LWeight := LWeight * LDecay;
  end;
  AValue := AValue / LTotal;
end;

function TCrossFrameRelationChain.Score(const AFrame: TThemisFrame;
  const AVariant: Integer; out AValue: Double): Boolean;
var
  LCurrent: Double;
  LFrame: Integer;
  LLinks: Integer;
  LWidth: Integer;
begin
  LWidth := 1 + EnsureRange(AVariant, 0, 1);
  Result := (Length(AFrame.History) >= 2) and
    (Length(AFrame.Output) >= LWidth);
  if not Result then
  begin
    Exit;
  end;
  AValue := 0;
  LLinks := 0;
  for LFrame := 1 to High(AFrame.History) do
  begin
    if (Length(AFrame.History[LFrame - 1]) < LWidth) or
      (Length(AFrame.History[LFrame]) < LWidth) then
    begin
      Continue;
    end;
    LCurrent := Min(WindowMatch(AFrame.History[LFrame - 1],
      AFrame.History[LFrame], LWidth), WindowMatch(AFrame.History[LFrame],
      AFrame.Output, LWidth));
    AValue := Max(AValue, LCurrent);
    Inc(LLinks);
  end;
  Result := LLinks > 0;
end;

function THistoryFrameRetrievalRank.Score(const AFrame: TThemisFrame;
  const AVariant: Integer; out AValue: Double): Boolean;
var
  LBest: Double;
  LFrame: Integer;
  LSum: Double;
  LValue: Double;
  LWidth: Integer;
begin
  LWidth := 1 + EnsureRange(AVariant, 0, 1) * 2;
  Result := (Length(AFrame.History) > 0) and
    (Length(AFrame.Output) >= LWidth);
  if not Result then
  begin
    Exit;
  end;
  LBest := 0;
  LSum := 0;
  for LFrame := 0 to High(AFrame.History) do
  begin
    LValue := WindowMatch(AFrame.History[LFrame], AFrame.Output, LWidth);
    LBest := Max(LBest, LValue);
    LSum := LSum + LValue;
  end;
  if LSum = 0 then
  begin
    AValue := 0;
  end
  else
  begin
    AValue := LBest / LSum;
  end;
end;

function TFrameTransitionCompatibility.Score(const AFrame: TThemisFrame;
  const AVariant: Integer; out AValue: Double): Boolean;
var
  LWidth: Integer;
begin
  LWidth := 1 + EnsureRange(AVariant, 0, 1);
  Result := (Length(AFrame.History) > 0) and
    (Length(AFrame.History[High(AFrame.History)]) >= LWidth) and
    (Length(AFrame.Prompt) >= LWidth) and
    (Length(AFrame.Output) >= LWidth);
  if not Result then
  begin
    Exit;
  end;
  AValue := Min(WindowMatch(AFrame.History[High(AFrame.History)],
    AFrame.Prompt, LWidth), WindowMatch(AFrame.Prompt,
    AFrame.Output, LWidth));
end;

initialization
  RegisterThemis('A01', 'symmetric-prompt-output-coverage',
    TSymmetricPromptOutputCoverage);
  RegisterThemis('A02', 'prompt-reconstruction-likelihood',
    TPromptReconstructionLikelihood);
  RegisterThemis('A03', 'conditional-output-lift', TConditionalOutputLift);
  RegisterThemis('A04', 'prompt-longest-shared-span',
    TPromptLongestSharedSpan);
  RegisterThemis('A10', 'bidirectional-relation-coverage',
    TBidirectionalRelationCoverage);
  RegisterThemis('B01', 'recent-frame-conditional-lift',
    TRecentFrameConditionalLift);
  RegisterThemis('B02', 'multi-lag-cue-decay', TMultiLagCueDecay);
  RegisterThemis('B03', 'cross-frame-relation-chain',
    TCrossFrameRelationChain);
  RegisterThemis('B04', 'history-frame-retrieval-rank',
    THistoryFrameRetrievalRank);
  RegisterThemis('B10', 'frame-transition-compatibility',
    TFrameTransitionCompatibility);

end.
