(*
Copyright (c) 2026 mr-highball
SPDX-License-Identifier: LicenseRef-Muse-NC-1.0
Muse - noncommercial research and use with attribution.
Commercial use requires written permission. See LICENSE and NOTICE.md.
*)
program MuseGraphRank;

{$mode delphi}
{$H+}

uses
  {$IFDEF UNIX}
  cthreads,
  {$ENDIF}
  SysUtils,
  muse.model,
  muse.training,
  muse.generation,
  muse.termination,
  muse.rank,
  muse.checks;

type
  TRankCase = record
    Prompt: RawByteString;
    History: TMuseSpans;
    Preferred: RawByteString;
    Rejected: RawByteString;
  end;

  TMemoryReader = class(TMuseReader)
  private
    FIslands: TMuseIslands;
  public
    constructor Create(const AIslands: TMuseIslands);
    function ModelId: String; override;
    function Revision: String; override;
    function MaxSpan: Integer; override;
    function FindSpan(const ASpan: RawByteString;
      out AId: Cardinal): TReadStatus; override;
    function ReadIsland(const AId: Cardinal;
      out AIsland: TMuseIsland): TReadStatus; override;
  end;

constructor TMemoryReader.Create(const AIslands: TMuseIslands);
begin
  inherited Create;
  FIslands := Copy(AIslands);
end;

function TMemoryReader.ModelId: String;
begin
  Result := 'rank-generation';
end;

function TMemoryReader.Revision: String;
begin
  Result := 'v1';
end;

function TMemoryReader.MaxSpan: Integer;
begin
  Result := 1;
end;

function TMemoryReader.FindSpan(const ASpan: RawByteString;
  out AId: Cardinal): TReadStatus;
var
  LIsland: TMuseIsland;
  LSpan: RawByteString;
begin
  AId := 0;
  for LIsland in FIslands do
  begin
    for LSpan in LIsland.Spans do
    begin
      if LSpan = ASpan then
      begin
        AId := LIsland.Id;
        Exit(rsReady);
      end;
    end;
  end;
  Result := rsMissing;
end;

function TMemoryReader.ReadIsland(const AId: Cardinal;
  out AIsland: TMuseIsland): TReadStatus;
var
  LIsland: TMuseIsland;
begin
  AIsland := Default(TMuseIsland);
  for LIsland in FIslands do
  begin
    if LIsland.Id = AId then
    begin
      AIsland := LIsland;
      Exit(rsReady);
    end;
  end;
  Result := rsMissing;
end;

function CaseOf(const APrompt, AHistory, APreferred,
  ARejected: RawByteString): TRankCase;
begin
  Result := Default(TRankCase);
  Result.Prompt := APrompt;
  if AHistory <> '' then
  begin
    Result.History := [AHistory];
  end;
  Result.Preferred := APreferred;
  Result.Rejected := ARejected;
end;

function BestOf(const ARanker: IGraphRanker; const APrompt: RawByteString;
  const AHistory: TMuseSpans; const ACandidates: array of RawByteString;
  out AMargin: Double): Integer;
var
  LIndex: Integer;
  LRunnerUp: Double;
  LScore: TRankScore;
begin
  Result := -1;
  AMargin := 0;
  LRunnerUp := -1.0E300;
  for LIndex := 0 to High(ACandidates) do
  begin
    LScore := ARanker.Evaluate(APrompt, AHistory,
      BytePath(ACandidates[LIndex]), True);
    if (Result < 0) or (LScore.Reward > AMargin) then
    begin
      if Result >= 0 then
      begin
        LRunnerUp := AMargin;
      end;
      Result := LIndex;
      AMargin := LScore.Reward;
    end
    else if LScore.Reward > LRunnerUp then
    begin
      LRunnerUp := LScore.Reward;
    end;
  end;
  if Result >= 0 then
  begin
    AMargin := AMargin - LRunnerUp;
  end;
end;

procedure Teach(var ALearner: TRankLearner; const ACases: array of TRankCase);
var
  LCase: TRankCase;
  LCalibration: TMuseSpans;
  LFrame: Integer;
begin
  { Observations and comparisons are separate folds. This keeps the answer
    hidden while each calibration choice is made. }
  for LCase in ACases do
  begin
    ALearner.Observe(LCase.Prompt, LCase.History, LCase.Preferred);
  end;
  for LCase in ACases do
  begin
    LCalibration := Copy(LCase.History);
    for LFrame := 0 to High(LCalibration) do
    begin
      LCalibration[LFrame] := #$05 + LCalibration[LFrame];
    end;
    ALearner.Prefer(LCase.Prompt, LCalibration,
      BytePath(LCase.Preferred), BytePath(LCase.Rejected));
  end;
end;

procedure CheckFixedCandidates;
const
  CPrompt = #$F0'>' ;
var
  LLearner: TRankLearner;
  LRanker: IGraphRanker;
  LText: array[0..5] of TRankCase;
  LBinary: array[0..5] of TRankCase;
  LCandidates: array[0..5] of RawByteString;
  LSlate: array[0..5] of RawByteString;
  LReverse: array[0..5] of RawByteString;
  LTextHistory: array[0..2] of RawByteString;
  LTextExpected: array[0..2] of RawByteString;
  LBinaryHistory: array[0..2] of RawByteString;
  LBinaryExpected: array[0..2] of RawByteString;
  LIndex: Integer;
  LMargin: Double;
  LWinner: Integer;
  LCorrect: Integer;
begin
  { Each output component occurs during learning, while these two component
    combinations are withheld. The prompt suffix stays identical. }
  LText[0] := CaseOf(CPrompt, 'material=cedar;shape=round',
    'cedar round.', 'cedar narrow.');
  LText[1] := CaseOf(CPrompt, 'material=cedar;shape=narrow',
    'cedar narrow.', 'birch narrow.');
  LText[2] := CaseOf(CPrompt, 'material=birch;shape=narrow',
    'birch narrow.', 'cedar narrow.');
  LText[3] := CaseOf(CPrompt, 'material=birch;shape=tall',
    'birch tall.', 'maple tall.');
  LText[4] := CaseOf(CPrompt, 'material=maple;shape=round',
    'maple round.', 'cedar round.');
  LText[5] := CaseOf(CPrompt, 'material=maple;shape=tall',
    'maple tall.', 'birch tall.');

  LBinary[0] := CaseOf(#$00#$FE, #$10#$A0, #$10#$A0#$7F, #$10#$B0#$7F);
  LBinary[1] := CaseOf(#$00#$FE, #$10#$B0, #$10#$B0#$7F, #$20#$B0#$7F);
  LBinary[2] := CaseOf(#$00#$FE, #$20#$B0, #$20#$B0#$7F, #$10#$B0#$7F);
  LBinary[3] := CaseOf(#$00#$FE, #$20#$C0, #$20#$C0#$7F, #$30#$C0#$7F);
  LBinary[4] := CaseOf(#$00#$FE, #$30#$A0, #$30#$A0#$7F, #$10#$A0#$7F);
  LBinary[5] := CaseOf(#$00#$FE, #$30#$C0, #$30#$C0#$7F, #$20#$C0#$7F);

  LLearner := TRankLearner.Create('rank-fixture', 'v1');
  try
    Teach(LLearner, LText);
    Teach(LLearner, LBinary);
    LRanker := LLearner.Freeze;
  finally
    LLearner.Free;
  end;

  for LWinner := 0 to High(LText) do
  begin
    Check((LText[LWinner].Preferred <> 'cedar tall.') and
      (LText[LWinner].Preferred <> 'birch round.') and
      (LText[LWinner].Preferred <> 'maple narrow.') and
      (LText[LWinner].Rejected <> 'cedar tall.') and
      (LText[LWinner].Rejected <> 'birch round.') and
      (LText[LWinner].Rejected <> 'maple narrow.'),
      'Text holdout leaked into rank training');
    Check((LBinary[LWinner].Preferred <> #$10#$C0#$7F) and
      (LBinary[LWinner].Preferred <> #$20#$A0#$7F) and
      (LBinary[LWinner].Preferred <> #$30#$B0#$7F),
      'Binary holdout leaked into positive rank training');
    Check((LBinary[LWinner].Rejected <> #$10#$C0#$7F) and
      (LBinary[LWinner].Rejected <> #$20#$A0#$7F) and
      (LBinary[LWinner].Rejected <> #$30#$B0#$7F),
      'Binary holdout leaked into rank training');
  end;

  LTextHistory[0] := #$06'material=cedar;shape=tall';
  LTextHistory[1] := #$06'material=birch;shape=round';
  LTextHistory[2] := #$06'material=maple;shape=narrow';
  LTextExpected[0] := 'cedar tall.';
  LTextExpected[1] := 'birch round.';
  LTextExpected[2] := 'maple narrow.';
  LBinaryHistory[0] := #$06#$10#$C0;
  LBinaryHistory[1] := #$06#$20#$A0;
  LBinaryHistory[2] := #$06#$30#$B0;
  LBinaryExpected[0] := #$10#$C0#$7F;
  LBinaryExpected[1] := #$20#$A0#$7F;
  LBinaryExpected[2] := #$30#$B0#$7F;
  LCorrect := 0;
  for LIndex := 0 to 2 do
  begin
    LSlate[0] := LTextExpected[LIndex];
    LSlate[1] := LTextExpected[(LIndex + 1) mod 3];
    LSlate[2] := Copy(LTextExpected[LIndex], 1,
      Length(LTextExpected[LIndex]) - 5);
    LSlate[3] := LTextExpected[(LIndex + 2) mod 3];
    LSlate[4] := LTextExpected[LIndex] + LTextExpected[LIndex];
    LSlate[5] := Copy(LTextExpected[LIndex], 1,
      Length(LTextExpected[LIndex]) - 1);
    for LWinner := 0 to High(LCandidates) do
    begin
      LCandidates[(LWinner + LIndex * 2) mod 6] := LSlate[LWinner];
    end;
    LWinner := BestOf(LRanker, CPrompt, [LTextHistory[LIndex]],
      LCandidates, LMargin);
    Inc(LCorrect, Ord(LCandidates[LWinner] = LTextExpected[LIndex]));
    Check((LCandidates[LWinner] = LTextExpected[LIndex]) and (LMargin > 0),
      'Withheld text combination was not preferred');
    for LWinner := 0 to High(LCandidates) do
    begin
      LReverse[High(LCandidates) - LWinner] := LCandidates[LWinner];
    end;
    LWinner := BestOf(LRanker, CPrompt, [LTextHistory[LIndex]],
      LReverse, LMargin);
    Check(LReverse[LWinner] = LTextExpected[LIndex],
      'Candidate order changed text ranking');

    LSlate[0] := LBinaryExpected[LIndex];
    LSlate[1] := LBinaryExpected[(LIndex + 1) mod 3];
    LSlate[2] := Copy(LBinaryExpected[LIndex], 1, 2);
    LSlate[3] := LBinaryExpected[(LIndex + 2) mod 3];
    LSlate[4] := LBinaryExpected[LIndex] + LBinaryExpected[LIndex];
    LSlate[5] := Copy(LBinaryExpected[LIndex], 1, 2) + #$00;
    for LWinner := 0 to High(LCandidates) do
    begin
      LCandidates[(LWinner + LIndex * 2 + 1) mod 6] := LSlate[LWinner];
    end;
    LWinner := BestOf(LRanker, #$00#$FE, [LBinaryHistory[LIndex]],
      LCandidates, LMargin);
    Inc(LCorrect, Ord(LCandidates[LWinner] = LBinaryExpected[LIndex]));
    Check((LCandidates[LWinner] = LBinaryExpected[LIndex]) and (LMargin > 0),
      'Withheld binary combination was not preferred');
    for LWinner := 0 to High(LCandidates) do
    begin
      LReverse[High(LCandidates) - LWinner] := LCandidates[LWinner];
    end;
    LWinner := BestOf(LRanker, #$00#$FE, [LBinaryHistory[LIndex]],
      LReverse, LMargin);
    Check(LReverse[LWinner] = LBinaryExpected[LIndex],
      'Candidate order changed binary ranking');
  end;
  WriteLn('fixed-slate heldout=', LCorrect, '/6 candidates=36');
end;

function ProposalModel: TMuseIslands;
var
  LFrom: Integer;
  LIndex: Integer;
  LLink: TIslandLink;
  LSource: Integer;
  LSpan: RawByteString;
begin
  Result := Train([
    'Q>A1.', 'Q>A1.', 'R>A0.', 'S>B1.', 'T>B2.',
    'Z>C3.', 'Z>C3.'], 1, 4);
  LSource := -1;
  LFrom := -1;
  for LIndex := 0 to High(Result) do
  begin
    for LSpan in Result[LIndex].Spans do
    begin
      if LSpan = 'A' then
      begin
        LSource := LIndex;
      end;
      if LSpan = 'B' then
      begin
        LFrom := LIndex;
      end;
    end;
  end;
  Check((LSource >= 0) and (LFrom >= 0),
    'Proposal graph lacks component islands');
  LLink := Default(TIslandLink);
  for LIndex := 0 to High(Result[LFrom].Links) do
  begin
    if (Result[LFrom].Links[LIndex].Cue = 'B') and
      (Result[LFrom].Links[LIndex].Value = '2') then
    begin
      LLink := Result[LFrom].Links[LIndex];
      Break;
    end;
  end;
  Check(LLink.Value = '2', 'Proposal graph lacks reusable second component');
  { This represents a separately learned loose island linkage. No proposal
    corpus record contains the withheld A2 reply or even that adjacency. }
  LLink.Cue := 'A';
  LLink.Given := '';
  LLink.MaxDistance := 0;
  LLink.ExactDistance := False;
  SetLength(Result[LSource].Links, Length(Result[LSource].Links) + 1);
  Result[LSource].Links[High(Result[LSource].Links)] := LLink;
end;

procedure CheckWfcFeedback;
var
  LLearner: TRankLearner;
  LRanker: IGraphRanker;
  LReader: TMemoryReader;
  LOptions: TGenerationOptions;
  LPolicy: TStopPolicy;
  LBaseline: TReplyGraph;
  LRanked: TReplyGraph;
  LConstrained: TReplyGraph;
  LCandidates: TRankPaths;
  LCandidate: TRankPath;
  LHasTarget: Boolean;
  LFirstScore: TRankScore;
  LSecondScore: TRankScore;
begin
  { The proposal atlas is deliberately separate from rank training. It knows
    how to emit every pair. Rank training withholds A2, so the requested reply
    is a novel combination to that learner while remaining reachable. }
  LReader := TMemoryReader.Create(ProposalModel);
  try
    LLearner := TRankLearner.Create(LReader.ModelId, LReader.Revision);
    try
      LLearner.Observe('Q>', ['x=A;y=1'], 'A1.');
      LLearner.Observe('Q>', ['x=B;y=1'], 'B1.');
      LLearner.Observe('Q>', ['x=B;y=2'], 'B2.');
      LLearner.Prefer('Q>', [#$05'x=A;y=1'],
        BytePath('A1.'), BytePath('B2.'));
      LLearner.Prefer('Q>', [#$05'x=B;y=1'],
        BytePath('B1.'), BytePath('A1.'));
      LLearner.Prefer('Q>', [#$05'x=B;y=2'],
        BytePath('B2.'), BytePath('B1.'));
      LRanker := LLearner.Freeze;
    finally
      LLearner.Free;
    end;

    LOptions := DefaultGenerationOptions;
    LOptions.MaxRounds := 4;
    LOptions.MaxBytes := 3;
    LOptions.MaxBacktracks := 128;
    LPolicy := DefaultGenerationPolicy(LReader, LOptions);
    LFirstScore := LRanker.Evaluate('Q>', [#$06'x=A;y=2'],
      BytePath('A1.'), True);
    LSecondScore := LRanker.Evaluate('Q>', [#$06'x=A;y=2'],
      BytePath('A2.'), True);
    Check(LSecondScore.Reward > LFirstScore.Reward,
      'Fixed candidate ranker did not prefer withheld WFC reply');
    WriteLn('wfc fixed A1=', LFirstScore.Reward:0:4,
      ' A2=', LSecondScore.Reward:0:4);
    LBaseline := GenerateWithCandidates(LReader, 'Q>', [#$06'x=A;y=2'],
      LOptions, LPolicy, LCandidates);
    LPolicy.GraphRanker := LRanker;
    LRanked := GenerateWithCandidates(LReader, 'Q>', [#$06'x=A;y=2'],
      LOptions, LPolicy, LCandidates);
    Check(LRanked.Diagnostics.RankedPaths > 0,
      'WFC did not consult the learned graph ranker');
    Check(Length(LRanked.Nodes) >= 2,
      'Ranked output did not traverse a multi-span graph');
    LHasTarget := False;
    for LCandidate in LCandidates do
    begin
      LHasTarget := LHasTarget or (LCandidate.Output = 'A2.');
    end;
    WriteLn('wfc baseline=', LBaseline.Output, ' ranked=', LRanked.Output,
      ' reward=', LRanked.Diagnostics.RankReward:0:4,
      ' paths=', LRanked.Diagnostics.RankedPaths,
      ' target-offered=', Ord(LHasTarget));
    if not LHasTarget then
    begin
      Check(LRanked.Output = LBaseline.Output,
        'Ranker invented an output absent from the proposal set');
    end;
    LConstrained := GenerateWithCandidates(LReader, 'Z>', [#$06'x=A;y=2'],
      LOptions, LPolicy, LCandidates);
    Check(LConstrained.Output = 'C3.',
      'Graph reward displaced the only constraint-compatible output');
    WriteLn('wfc constrained=', LConstrained.Output);
  finally
    LReader.Free;
  end;
end;

begin
  CheckFixedCandidates;
  CheckWfcFeedback;
  WriteLn('PASS graph ranking and WFC proposal-boundary experiment');
end.
