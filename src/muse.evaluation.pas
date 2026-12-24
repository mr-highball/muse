(*
Copyright (c) 2026 mr-highball
SPDX-License-Identifier: LicenseRef-Muse-NC-1.0
Muse - noncommercial research and use with attribution.
Commercial use requires written permission. See LICENSE and NOTICE.md.
*)
unit muse.evaluation;

{$mode delphi}
{$H+}

interface

uses
  muse.model;

type
  TPrediction = record
    Source: Cardinal;
    Link: TIslandLink;
    Probability: Double;
    StopChance: Double;
    Preference: Double;
    Anchor: Cardinal;
    Distance: Integer;
  end;
  TPredictions = array of TPrediction;
  TExtents = array of Integer;
  TRanking = record
    Winner: Integer;
    Scores: array of Double;
    LogScores: array of Double;
    Uncertainty: Double;
    Evidence: TPredictions;
  end;

function Observed(const ASpan, APrompt: RawByteString; const AContext: TMuseSpans): Boolean;
function Strength(const ALink: TIslandLink): Double;
function SegmentScore(const AProbability, AStopChance: Double; const AStop: Boolean): Double;
function Predict(const AIslands: TMuseIslands; const APrompt: RawByteString;
  const AContext: TMuseSpans; const AInputLength: Integer = -1): TPredictions;
function PredictWithBackoff(const AIslands: TMuseIslands; const APrompt: RawByteString;
  const AContext: TMuseSpans; const AInputLength: Integer = -1): TPredictions;
function ProposeLengths(const APredictions: TPredictions; const AMaximum: Integer): TExtents;
function RankCandidates(const AIslands: TMuseIslands; const APrompt: RawByteString;
  const AContext, ACandidates: TMuseSpans): TRanking;

implementation

uses
  SysUtils,
  Math,
  muse.spatial;

function Observed(const ASpan, APrompt: RawByteString; const AContext: TMuseSpans): Boolean;
var
  LFrame: RawByteString;
begin
  if (ASpan = '') or (Pos(ASpan, Copy(APrompt, 1, Length(APrompt) - 1)) > 0) then
  begin
    Exit(True);
  end;
  for LFrame in AContext do
  begin
    if Pos(ASpan, LFrame) > 0 then
    begin
      Exit(True);
    end;
  end;
  Result := False;
end;

function Strength(const ALink: TIslandLink): Double;
begin
  if (ALink.Support <= 0) or (ALink.Conflict < 0) or (ALink.Stops < 0) or
    (ALink.Stops > ALink.Support) then
  begin
    Exit(0);
  end;
  Result := ALink.Support / (Double(ALink.Support) + ALink.Conflict);
end;

function SegmentScore(const AProbability, AStopChance: Double; const AStop: Boolean): Double;
begin
  if AStop then
  begin
    Result := AProbability * AStopChance;
  end
  else
  begin
    Result := AProbability * (1 - AStopChance);
  end;
end;

function MatchWeight(const ALink: TIslandLink; const APrompt: RawByteString;
  const AContext: TMuseSpans): Double;
var
  LEnd: Integer;
  LStart: Integer;
  LPosition: Integer;
  LFrame: Integer;
begin
  Result := 0;
  LEnd := Length(APrompt) - Length(ALink.Cue);
  if (LEnd < 0) or (Copy(APrompt, LEnd + 1, Length(ALink.Cue)) <> ALink.Cue) then
  begin
    Exit;
  end;
  if ALink.ExactDistance then
  begin
    if (ALink.Given = '') or (ALink.MaxDistance <= 0) then
    begin
      Exit;
    end;
    LPosition := LEnd - ALink.MaxDistance + 1;
    if (LPosition > 0) and (LPosition + Length(ALink.Given) - 1 <= LEnd) and
      (Copy(APrompt, LPosition, Length(ALink.Given)) = ALink.Given) then
    begin
      Exit(1 / (1 + 0.005 * ALink.MaxDistance));
    end;
    Exit;
  end;
  if ALink.Given = '' then
  begin
    Exit(1);
  end;
  { The cue cannot also be its own preceding condition. Allow one extra
    intervening byte at inference for a previously unseen separator. }
  LStart := 1;
  if ALink.MaxDistance > 0 then
  begin
    LStart := Max(1, LEnd - ALink.MaxDistance);
  end;
  for LPosition := LEnd - Length(ALink.Given) + 1 downto LStart do
  begin
    if Copy(APrompt, LPosition, Length(ALink.Given)) = ALink.Given then
    begin
      Exit(1 / (1 + 0.005 * Min(32, LEnd - LPosition + 1)));
    end;
  end;
  for LFrame := High(AContext) downto 0 do
  begin
    LEnd := Length(AContext[LFrame]) - Length(ALink.Given) + 1;
    for LPosition := LEnd downto 1 do
    begin
      if Copy(AContext[LFrame], LPosition, Length(ALink.Given)) = ALink.Given then
      begin
        Exit(0.85 / (1 + 0.2 * (High(AContext) - LFrame) +
          0.1 * (LEnd - LPosition) / Max(1, LEnd)));
      end;
    end;
  end;
end;

function Preferred(const ALeft, ARight: TPrediction): Boolean;
begin
  if ALeft.Preference <> ARight.Preference then
  begin
    Exit(ALeft.Preference > ARight.Preference);
  end;
  if ALeft.Link.Cue <> ARight.Link.Cue then
  begin
    Exit(ALeft.Link.Cue < ARight.Link.Cue);
  end;
  if ALeft.Link.Given <> ARight.Link.Given then
  begin
    Exit(ALeft.Link.Given < ARight.Link.Given);
  end;
  if ALeft.Probability <> ARight.Probability then
  begin
    Exit(ALeft.Probability > ARight.Probability);
  end;
  if ALeft.Link.Support <> ARight.Link.Support then
  begin
    Exit(ALeft.Link.Support > ARight.Link.Support);
  end;
  if ALeft.StopChance <> ARight.StopChance then
  begin
    Exit(ALeft.StopChance > ARight.StopChance);
  end;
  Result := ALeft.Link.Value < ARight.Link.Value;
end;

procedure OrderPredictions(var AItems: TPredictions; const AFirst, ALast: Integer);
var
  I: Integer;
  J: Integer;
  LPivot: TPrediction;
  LSwap: TPrediction;
begin
  if AFirst >= ALast then
  begin
    Exit;
  end;
  I := AFirst;
  J := ALast;
  LPivot := AItems[(I + J) div 2];
  repeat
    while Preferred(AItems[I], LPivot) do
    begin
      Inc(I);
    end;
    while Preferred(LPivot, AItems[J]) do
    begin
      Dec(J);
    end;
    if I <= J then
    begin
      LSwap := AItems[I];
      AItems[I] := AItems[J];
      AItems[J] := LSwap;
      Inc(I);
      Dec(J);
    end;
  until I > J;
  OrderPredictions(AItems, AFirst, J);
  OrderPredictions(AItems, I, ALast);
end;

procedure BiasByPosition(const AIslands: TMuseIslands; const APrompt: RawByteString;
  var AItems: TPredictions; const AFirst, AEnd, AInputLength: Integer);
var
  LAnchor: Integer;
  LWidth: Integer;
  LEnd: Integer;
  LSpan: RawByteString;
  LMass: Double;
  LWeighted: Double;
  I: Integer;
  J: Integer;

  function Kernel(const ADistance: Integer): Double;
  begin
    Result := 1 + 0.25 / (1 + Sqr(ADistance / 500000.0));
  end;

begin
  { Only redistribute competing next-byte mass. Preserve termination,
    overlapping longer proposals and the raw observed frequencies. }
  LEnd := Length(APrompt) - Length(AItems[AFirst].Link.Cue);
  if AInputLength >= 0 then
  begin
    LEnd := Min(LEnd, AInputLength - 1);
  end;
  if (AEnd - AFirst < 2) or (LEnd <= 0) then
  begin
    Exit;
  end;
  LAnchor := -1;
  LWidth := Min(1, LEnd - 1);
  for I := 0 to High(AIslands) do
  begin
    if AIslands[I].Position.Placed then
    begin
      for LSpan in AIslands[I].Spans do
      begin
        if (Length(LSpan) > LWidth) and (Length(LSpan) <= LEnd) and
          (Copy(APrompt, LEnd - Length(LSpan) + 1, Length(LSpan)) = LSpan) then
        begin
          LWidth := Length(LSpan);
          LAnchor := I;
        end;
      end;
    end;
  end;
  if LAnchor < 0 then
  begin
    Exit;
  end;
  LMass := 0;
  LWeighted := 0;
  for I := AFirst to AEnd - 1 do
  begin
    if Length(AItems[I].Link.Value) <> 1 then
    begin
      Continue;
    end;
    J := 0;
    while (J < Length(AIslands)) and (AIslands[J].Id <> AItems[I].Link.Target) do
    begin
      Inc(J);
    end;
    if (J = Length(AIslands)) or not AIslands[J].Position.Placed then
    begin
      Continue;
    end;
    AItems[I].Anchor := AIslands[LAnchor].Id;
    AItems[I].Distance := IslandDistance(AIslands[LAnchor].Position, AIslands[J].Position);
    LMass := LMass + AItems[I].Probability;
    LWeighted := LWeighted + AItems[I].Probability * Kernel(AItems[I].Distance);
  end;
  if LWeighted > 0 then
  begin
    for I := AFirst to AEnd - 1 do
    begin
      if AItems[I].Anchor <> 0 then
      begin
        AItems[I].Probability := Min(1.0, AItems[I].Probability *
          Kernel(AItems[I].Distance) * LMass / LWeighted);
      end;
    end;
  end;
end;

function PredictWithBackoff(const AIslands: TMuseIslands; const APrompt: RawByteString;
  const AContext: TMuseSpans; const AInputLength: Integer): TPredictions;
var
  LIsland: TMuseIsland;
  LLink: TIslandLink;
  LCount: Integer;
  LStart: Integer;
  LEnd: Integer;
  LIndex: Integer;
  LWeight: Double;
  LConcentration: Double;
  LTrials: Double;
  LOther: Double;
  LProbability: Double;
begin
  Result := nil;
  LCount := 0;
  for LIsland in AIslands do
  begin
    for LLink in LIsland.Links do
    begin
      LProbability := Strength(LLink);
      if (LProbability <= 0) or (MatchWeight(LLink, APrompt, AContext) <= 0) then
      begin
        Continue;
      end;
      if LCount = Length(Result) then
      begin
        SetLength(Result, Max(8, LCount * 2));
      end;
      Result[LCount].Source := LIsland.Id;
      Result[LCount].Link := LLink;
      Result[LCount].Probability := LProbability;
      Result[LCount].StopChance := LLink.Stops / LLink.Support;
      Inc(LCount);
    end;
  end;
  SetLength(Result, LCount);
  { Compare distributions, not maxima pooled from incompatible conditions.
    Collision probability sums p^2 over exclusive next-byte/EOF outcomes.
    Longer values overlap those events and must not count twice. }
  OrderPredictions(Result, 0, High(Result));
  LStart := 0;
  while LStart < LCount do
  begin
    LLink := Result[LStart].Link;
    LEnd := LStart;
    LConcentration := 0;
    LOther := 0;
    while (LEnd < LCount) and (Result[LEnd].Link.Cue = LLink.Cue) and
      (Result[LEnd].Link.Given = LLink.Given) do
    begin
      if Length(Result[LEnd].Link.Value) <= 1 then
      begin
        LConcentration := LConcentration + Sqr(Result[LEnd].Probability);
      end
      else
      begin
        LOther := LOther + Sqr(Result[LEnd].Probability);
      end;
      Inc(LEnd);
    end;
    if LConcentration = 0 then
    begin
      LConcentration := Min(1.0, LOther);
    end;
    { Small-sample shrinkage is a preference for the more reliable tier.
      It never changes the support, conflict or stop counts of a link. }
    LTrials := Double(LLink.Support) + LLink.Conflict;
    LWeight := MatchWeight(LLink, APrompt, AContext) * LConcentration *
      (LTrials / (LTrials + 0.025)) *
      (1 + 0.02 * (Length(LLink.Cue) + Length(LLink.Given)));
    for LIndex := LStart to LEnd - 1 do
    begin
      Result[LIndex].Preference := LWeight;
    end;
    BiasByPosition(AIslands, APrompt, Result, LStart, LEnd, AInputLength);
    LStart := LEnd;
  end;
  OrderPredictions(Result, 0, High(Result));
end;

function Predict(const AIslands: TMuseIslands; const APrompt: RawByteString;
  const AContext: TMuseSpans; const AInputLength: Integer): TPredictions;
var
  LCount: Integer;
begin
  Result := PredictWithBackoff(AIslands, APrompt, AContext, AInputLength);
  LCount := 0;
  while (LCount < Length(Result)) and (Result[LCount].Link.Cue = Result[0].Link.Cue)
    and (Result[LCount].Link.Given = Result[0].Link.Given) do
  begin
    Inc(LCount);
  end;
  SetLength(Result, LCount);
end;

function ProposeLengths(const APredictions: TPredictions; const AMaximum: Integer): TExtents;
var
  LPrediction: TPrediction;
  LIndex: Integer;
  LLength: Integer;
begin
  Result := nil;
  for LPrediction in APredictions do
  begin
    if Length(Result) >= AMaximum then
    begin
      Break;
    end;
    LLength := Length(LPrediction.Link.Value);
    LIndex := 0;
    while (LIndex < Length(Result)) and (Result[LIndex] <> LLength) do
    begin
      Inc(LIndex);
    end;
    if LIndex = Length(Result) then
    begin
      SetLength(Result, LIndex + 1);
      Result[LIndex] := LLength;
    end;
  end;
end;

function CandidateScore(const AIslands: TMuseIslands; const APrompt, ACandidate: RawByteString;
  const AContext: TMuseSpans; const AFirst: TPredictions): Double;
var
  LBest: array of Double;
  LIndex: Integer;
  LEnd: Integer;
  LScore: Double;
  LChoices: TPredictions;
  LChoice: TPrediction;
begin
  { Viterbi over complete segmentations. The last segment must have stop
    evidence. An impossible suffix contributes no successful completion. }
  Result := NegInfinity;
  SetLength(LBest, Length(ACandidate) + 1);
  for LIndex := 1 to High(LBest) do
  begin
    LBest[LIndex] := NegInfinity;
  end;
  LBest[0] := 0;
  for LIndex := 0 to Length(ACandidate) do
  begin
    if LBest[LIndex] = NegInfinity then
    begin
      Continue;
    end;
    if LIndex = 0 then
    begin
      LChoices := AFirst;
    end
    else
    begin
      LChoices := Predict(AIslands, APrompt + Copy(ACandidate, 1, LIndex), AContext,
        Length(APrompt));
    end;
    for LChoice in LChoices do
    begin
      LEnd := LIndex + Length(LChoice.Link.Value);
      if (LEnd > Length(ACandidate)) or (Copy(ACandidate, LIndex + 1,
        Length(LChoice.Link.Value)) <> LChoice.Link.Value) then
      begin
        Continue;
      end;
      LScore := SegmentScore(LChoice.Probability, LChoice.StopChance,
        LEnd = Length(ACandidate));
      if LScore <= 0 then
      begin
        Continue;
      end;
      LScore := LBest[LIndex] + Ln(LScore);
      if LEnd = Length(ACandidate) then
      begin
        if LScore > Result then
        begin
          Result := LScore;
        end;
      end
      else if LEnd > LIndex then
      begin
        if LScore > LBest[LEnd] then
        begin
          LBest[LEnd] := LScore;
        end;
      end;
    end;
  end;
end;

function RankCandidates(const AIslands: TMuseIslands; const APrompt: RawByteString;
  const AContext, ACandidates: TMuseSpans): TRanking;
var
  LIndex: Integer;
  LScore: Double;
  LBest: Double;
  LTotal: Double;
begin
  Result := Default(TRanking);
  Result.Winner := -1;
  Result.Uncertainty := 1;
  Result.Evidence := Predict(AIslands, APrompt, AContext);
  SetLength(Result.Scores, Length(ACandidates));
  SetLength(Result.LogScores, Length(ACandidates));
  LBest := NegInfinity;
  LTotal := 0;
  for LIndex := 0 to High(ACandidates) do
  begin
    LScore := CandidateScore(AIslands, APrompt, ACandidates[LIndex], AContext, Result.Evidence);
    Result.LogScores[LIndex] := LScore;
    if LScore <> NegInfinity then
    begin
      Result.Scores[LIndex] := Exp(Max(-700.0, LScore));
    end;
    if (LScore > LBest) or ((LScore = LBest) and (Result.Winner >= 0) and
      (ACandidates[LIndex] < ACandidates[Result.Winner])) then
    begin
      LBest := LScore;
      Result.Winner := LIndex;
    end;
  end;
  if Result.Winner >= 0 then
  begin
    for LScore in Result.LogScores do
    begin
      if LScore > LBest - 700 then
      begin
        LTotal := LTotal + Exp(LScore - LBest);
      end;
    end;
    Result.Uncertainty := 1 - 1 / LTotal;
  end;
end;

end.
