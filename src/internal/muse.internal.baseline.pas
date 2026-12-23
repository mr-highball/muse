(*
Copyright (c) 2026 mr-highball
SPDX-License-Identifier: LicenseRef-Muse-NC-1.0
Muse - noncommercial research and use with attribution.
Commercial use requires written permission. See LICENSE and NOTICE.md.
*)
unit muse.internal.baseline;

{$mode delphi}
{$H+}

interface

uses
  muse.baseline;

function SolveLocalBaseline(const ARequest: TBaselineRequest;
  const AObservationCount: Integer): TBaselineReceipt;

implementation

uses
  SysUtils,
  wfc,
  muse.internal.bytes;

type
  TOutcomeCounts = array[Byte] of Integer;

function MatchesHistory(const ASample, AHistory: TBytes;
  const AOutcomeIndex: Integer): Boolean;
var
  LIndex: Integer;
  LStart: Integer;
begin
  Result := False;
  LStart := AOutcomeIndex - Length(AHistory);
  if LStart < 0 then
  begin
    Exit;
  end;
  for LIndex := 0 to High(AHistory) do
  begin
    if ASample[LStart + LIndex] <> AHistory[LIndex] then
    begin
      Exit;
    end;
  end;
  Result := True;
end;

function CountOutcomes(const ASamples: TMuseByteSamples;
  const AHistory: TBytes; out ACounts: TOutcomeCounts): Integer;
var
  LOutcome: Integer;
  LSample: Integer;
begin
  ACounts := Default(TOutcomeCounts);
  Result := 0;
  for LSample := 0 to High(ASamples) do
  begin
    for LOutcome := Length(AHistory) to High(ASamples[LSample]) do
    begin
      if MatchesHistory(ASamples[LSample], AHistory, LOutcome) then
      begin
        Inc(ACounts[ASamples[LSample][LOutcome]]);
        Inc(Result);
      end;
    end;
  end;
end;

function VocabularySize(const ASamples: TMuseByteSamples): Integer;
var
  LByte: Byte;
  LSample: Integer;
  LSeen: array[0..255] of Boolean;
begin
  FillChar(LSeen, SizeOf(LSeen), 0);
  Result := 0;
  for LSample := 0 to High(ASamples) do
  begin
    for LByte in ASamples[LSample] do
    begin
      if not LSeen[LByte] then
      begin
        LSeen[LByte] := True;
        Inc(Result);
      end;
    end;
  end;
end;

function SolveOutcome(const ACounts: TOutcomeCounts; const ASeed: Cardinal;
  const AMaxBacktracks: Integer; out AOutcome: Byte;
  out ADecisionCount: Integer): TBaselineStatus;
var
  LByte: Integer;
  LCandidateCount: Integer;
  LGraph: TGraph;
  LOptions: TGraphSolveOptions;
  LReport: TGraphSolveReport;
begin
  Result := bsNoEvidence;
  AOutcome := 0;
  ADecisionCount := 0;
  LCandidateCount := 0;
  LGraph := TGraph.Create;
  try
    LGraph.Reshape(1, 1, 1);
    LGraph.WrapNeighbors := False;
    LGraph.Seed := ASeed;
    for LByte := 0 to 255 do
    begin
      if ACounts[LByte] > 0 then
      begin
        LGraph.AddValue(EncodeByteToken(LByte), ACounts[LByte]);
        Inc(LCandidateCount);
      end;
    end;
    if LCandidateCount = 0 then
    begin
      Exit;
    end;
    LOptions := DefaultGraphSolveOptions;
    LOptions.MaxBacktracks := AMaxBacktracks;
    if not LGraph.TrySolve(LOptions, LReport) then
    begin
      if LReport.Status = gssBacktrackLimit then
      begin
        Exit(bsSearchLimit);
      end;
      Exit(bsContradiction);
    end;
    if Length(LReport.Passes) > 0 then
    begin
      ADecisionCount := LReport.Passes[High(LReport.Passes)].Decisions;
    end;
    if not TryDecodeByteToken(LGraph.Entry[0, 0, 0].Value, AOutcome) then
    begin
      Exit(bsAdapterError);
    end;
    Result := bsComplete;
  finally
    LGraph.Free;
  end;
end;

function SolveLocalBaseline(const ARequest: TBaselineRequest;
  const AObservationCount: Integer): TBaselineReceipt;
var
  LCounts: TOutcomeCounts;
  LHistory: TBytes;
  LHistoryLength: Integer;
  LMatches: Integer;
  LOutcome: Byte;
  LBestOutcome: Byte;
  LStart: QWord;
begin
  Result := Default(TBaselineReceipt);
  Result.Status := bsNoEvidence;
  Result.TrainingObservationCount := AObservationCount;
  Result.TrainingSampleCount := Length(ARequest.Training);
  Result.VocabularySize := VocabularySize(ARequest.Training);
  LStart := GetTickCount64;
  try
    LHistoryLength := ARequest.Order - 1;
    if LHistoryLength > Length(ARequest.VisiblePrefix) then
    begin
      LHistoryLength := Length(ARequest.VisiblePrefix);
    end;
    repeat
      LHistory := Copy(ARequest.VisiblePrefix,
        Length(ARequest.VisiblePrefix) - LHistoryLength, LHistoryLength);
      LMatches := CountOutcomes(ARequest.Training, LHistory, LCounts);
      if LMatches > 0 then
      begin
        Break;
      end;
      Dec(LHistoryLength);
    until LHistoryLength < 0;
    if LMatches = 0 then
    begin
      Result.CompletionReason := 'no-evidence';
      Exit;
    end;
    Result.BackoffLength := LHistoryLength;
    Result.MatchedObservationCount := LMatches;
    Result.StateCount := 0;
    LBestOutcome := 0;
    for LOutcome := 0 to 255 do
    begin
      Inc(Result.StateCount, Ord(LCounts[LOutcome] > 0));
      if LCounts[LOutcome] > Result.BestSupport then
      begin
        Result.BestSupport := LCounts[LOutcome];
        LBestOutcome := LOutcome;
        Result.BestTied := False;
      end
      else if (LCounts[LOutcome] > 0) and
          (LCounts[LOutcome] = Result.BestSupport) then
      begin
        Result.BestTied := True;
      end;
    end;
    SetLength(Result.BestOutput, 1);
    Result.BestOutput[0] := LBestOutcome;
    Result.Status := SolveOutcome(LCounts, ARequest.Seed,
      ARequest.MaxBacktracks, LOutcome, Result.DecisionCount);
    case Result.Status of
      bsNoEvidence: Result.CompletionReason := 'no-evidence';
      bsSearchLimit: Result.CompletionReason := 'search-limit';
      bsContradiction: Result.CompletionReason := 'contradiction';
      bsAdapterError: Result.CompletionReason := 'adapter-error';
      bsComplete:
      begin
        SetLength(Result.Output, 1);
        Result.Output[0] := LOutcome;
        Result.SelectedSupport := LCounts[LOutcome];
        Result.CompletionReason := 'complete';
      end;
    else
      Result.CompletionReason := 'invalid-request';
    end;
  finally
    Result.ElapsedMilliseconds := GetTickCount64 - LStart;
  end;
end;

end.
