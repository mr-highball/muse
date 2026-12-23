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
  end;
  TPredictions = array of TPrediction;
  TExtents = array of Integer;
  TRanking = record
    Winner: Integer;
    Scores: array of Double;
    Uncertainty: Double;
    Evidence: TPredictions;
  end;

function Observed(const ASpan, APrompt: RawByteString; const AContext: TMuseSpans): Boolean;
function Strength(const ALink: TIslandLink): Double;
function SegmentScore(const AProbability, AStopChance: Double; const AStop: Boolean): Double;
function Predict(const AIslands: TMuseIslands; const APrompt: RawByteString;
  const AContext: TMuseSpans): TPredictions;
function ProposeLengths(const APredictions: TPredictions; const AMaximum: Integer): TExtents;
function RankCandidates(const AIslands: TMuseIslands; const APrompt: RawByteString;
  const AContext, ACandidates: TMuseSpans): TRanking;

implementation

uses
  SysUtils;

function Observed(const ASpan, APrompt: RawByteString; const AContext: TMuseSpans): Boolean;
var
  LFrame: RawByteString;
begin
  if (ASpan = '') or (Pos(ASpan, APrompt) > 0) then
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
  if ALink.Support <= 0 then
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

function Better(const ALeft, ARight: TPrediction): Boolean;
begin
  if ALeft.Probability <> ARight.Probability then
  begin
    Exit(ALeft.Probability > ARight.Probability);
  end;
  if ALeft.Link.Support <> ARight.Link.Support then
  begin
    Exit(ALeft.Link.Support > ARight.Link.Support);
  end;
  Result := ALeft.Link.Value < ARight.Link.Value;
end;

procedure InsertPrediction(var AList: TPredictions; const AItem: TPrediction);
var
  LIndex: Integer;
begin
  LIndex := 0;
  while (LIndex < Length(AList)) and (AList[LIndex].Link.Value <> AItem.Link.Value) do
  begin
    Inc(LIndex);
  end;
  if LIndex = Length(AList) then
  begin
    SetLength(AList, LIndex + 1);
  end
  else if not Better(AItem, AList[LIndex]) then
  begin
    Exit;
  end;
  while (LIndex > 0) and Better(AItem, AList[LIndex - 1]) do
  begin
    AList[LIndex] := AList[LIndex - 1];
    Dec(LIndex);
  end;
  AList[LIndex] := AItem;
end;

function Predict(const AIslands: TMuseIslands; const APrompt: RawByteString;
  const AContext: TMuseSpans): TPredictions;
var
  LIsland: TMuseIsland;
  LLink: TIslandLink;
  LPrediction: TPrediction;
  LWidth: Integer;
  LSpecificity: Integer;
  LBest: Integer;
begin
  { Variable-order backoff. Compare alternatives under the most specific
    observed joint context. No reward depends on a task or on byte spelling. }
  Result := nil;
  LBest := -1;
  LPrediction := Default(TPrediction);
  for LIsland in AIslands do
  begin
    for LLink in LIsland.Links do
    begin
      LWidth := Length(LLink.Cue);
      if (LLink.Support <= 0) or (LWidth > Length(APrompt)) or
        (Copy(APrompt, Length(APrompt) - LWidth + 1, LWidth) <> LLink.Cue) or
        not Observed(LLink.Given, APrompt, AContext) then
      begin
        Continue;
      end;
      LSpecificity := LWidth + Length(LLink.Given);
      if LSpecificity < LBest then
      begin
        Continue;
      end;
      if LSpecificity > LBest then
      begin
        Result := nil;
        LBest := LSpecificity;
      end;
      LPrediction.Source := LIsland.Id;
      LPrediction.Link := LLink;
      LPrediction.Probability := Strength(LLink);
      LPrediction.StopChance := LLink.Stops / LLink.Support;
      InsertPrediction(Result, LPrediction);
    end;
  end;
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
  Result := 0;
  SetLength(LBest, Length(ACandidate) + 1);
  LBest[0] := 1;
  for LIndex := 0 to Length(ACandidate) do
  begin
    if LBest[LIndex] = 0 then
    begin
      Continue;
    end;
    if LIndex = 0 then
    begin
      LChoices := AFirst;
    end
    else
    begin
      LChoices := Predict(AIslands, APrompt + Copy(ACandidate, 1, LIndex), AContext);
    end;
    for LChoice in LChoices do
    begin
      LEnd := LIndex + Length(LChoice.Link.Value);
      if (LEnd > Length(ACandidate)) or (Copy(ACandidate, LIndex + 1,
        Length(LChoice.Link.Value)) <> LChoice.Link.Value) then
      begin
        Continue;
      end;
      LScore := LBest[LIndex] * SegmentScore(LChoice.Probability,
        LChoice.StopChance, LEnd = Length(ACandidate));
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
  LBest := 0;
  LTotal := 0;
  for LIndex := 0 to High(ACandidates) do
  begin
    LScore := CandidateScore(AIslands, APrompt, ACandidates[LIndex], AContext, Result.Evidence);
    Result.Scores[LIndex] := LScore;
    LTotal := LTotal + LScore;
    if (LScore > LBest) or ((LScore = LBest) and (Result.Winner >= 0) and
      (ACandidates[LIndex] < ACandidates[Result.Winner])) then
    begin
      LBest := LScore;
      Result.Winner := LIndex;
    end;
  end;
  if LTotal > 0 then
  begin
    Result.Uncertainty := 1 - LBest / LTotal;
  end;
end;

end.
