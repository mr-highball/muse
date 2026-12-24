(*
Copyright (c) 2026 mr-highball
SPDX-License-Identifier: LicenseRef-Muse-NC-1.0
Muse - noncommercial research and use with attribution.
Commercial use requires written permission. See LICENSE and NOTICE.md.
*)
program MuseRanking;

{$mode delphi}
{$H+}

uses
  {$IFDEF UNIX}
  cthreads,
  {$ENDIF}
  Classes,
  SysUtils,
  muse.model,
  muse.learning,
  muse.training,
  muse.evaluation,
  muse.checks;

function Choose(const AIslands: TMuseIslands; const AHistory, APrompt, AFirst,
  ASecond: RawByteString): RawByteString;
var
  LForward: TRanking;
  LReverse: TRanking;
  LLengths: TExtents;
begin
  LForward := RankCandidates(AIslands, APrompt, [AHistory], [AFirst, ASecond]);
  LReverse := RankCandidates(AIslands, APrompt, [AHistory], [ASecond, AFirst]);
  Check(LForward.Winner >= 0, 'No completion evidence');
  Check(LForward.Scores[0] <> LForward.Scores[1], 'Expected a strict preference');
  Check(LForward.Winner + LReverse.Winner = 1, 'Option order affected ranking');
  Check(LForward.Scores[0] = LReverse.Scores[1], 'Scores changed during replay');
  LLengths := ProposeLengths(LForward.Evidence, 3);
  Check((Length(LLengths) > 0) and (Length(LLengths) <= 3), 'Extent bound failed');
  WriteLn('scores=', LForward.Scores[0]:0:5, ',', LForward.Scores[1]:0:5,
    ' uncertainty=', LForward.Uncertainty:0:3, ' winner=', LForward.Winner);
  if LForward.Winner = 0 then
  begin
    Result := AFirst;
  end
  else
  begin
    Result := ASecond;
  end;
end;

procedure CheckCrane;
const
  CWings = 'spread its wings';
  CBeam = 'lifted the beam';
var
  LModel: TMuseIslands;
  LShuffled: TMuseIslands;
  LCorrect: Integer;
  LReversed: Integer;
begin
  LModel := Train(['marsh crane>' + CWings, 'site crane>' + CBeam], 16, 13);
  LShuffled := Train(['marsh crane>' + CBeam, 'site crane>' + CWings], 16, 13);
  LCorrect := Ord(Choose(LModel, 'marsh', 'A crane>', CWings, CBeam) = CWings);
  Inc(LCorrect, Ord(Choose(LModel, 'building site', 'A crane>', CWings, CBeam) = CBeam));
  LReversed := Ord(Choose(LShuffled, 'marsh', 'A crane>', CWings, CBeam) = CBeam);
  Inc(LReversed, Ord(Choose(LShuffled, 'building site', 'A crane>', CWings, CBeam) = CWings));
  WriteLn('crane correct=', LCorrect, '/2 after swapping associations reversed=', LReversed, '/2');
  Check((LCorrect = 2) and (LReversed = 2), 'Crane evidence stopped changing rankings');
end;

procedure CheckQuestion;
const
  CQuestion = 'What is two plus two?>';
  CList = '3. Next?';
  CAnswer = '4';
var
  LModel: TMuseIslands;
  LFirst: RawByteString;
  LSecond: RawByteString;
begin
  LModel := Train(['1. A? 2. B?>' + CList, 'Q? A! Q?>' + CAnswer], 8, 14);
  LFirst := Choose(LModel, '1. When? 2. Where?', CQuestion, CList, CAnswer);
  LSecond := Choose(LModel, 'Q? A! Q? A!', CQuestion, CList, CAnswer);
  Check((LFirst = CList) and (LSecond = CAnswer), 'Question form regression');
  Check((Choose(LModel, '1. Who? 2. How?', 'What is the sum of two and two?>',
    CList, CAnswer) = CList) and
    (Choose(LModel, 'Q? A! Q? A!', 'What is the sum of two and two?>',
    CList, CAnswer) = CAnswer), 'Held-out question paraphrase changed the requested form');
  WriteLn('question form=', Ord(LFirst = CList) + Ord(LSecond = CAnswer),
    '/2 factual match on answer turn=', Ord(LSecond = '4'), '/1 (fixed choices)');
end;

procedure CheckJointInfluence;
var
  LModel: TMuseIslands;
  LCopy: TMuseIslands;
  LIndex: Integer;
  LSource: Integer;
  LIntervention: TLinkIntervention;
  LPredictions: TPredictions;
begin
  LModel := Train(['A1PX', 'A2QY', 'B3PY', 'B4QX', 'A5PX', 'A6QY', 'B7PY', 'B8QX'], 1, 4);
  LPredictions := Predict(LModel, 'A~P', nil);
  Check((Length(LPredictions) = 1) and (LPredictions[0].Link.Value = 'X'),
    'Held-out joint cue was lost');
  Check(LPredictions[0].Source <> LPredictions[0].Link.Target, 'Test requires a bridge');
  Check(Predict(LModel, 'B~P', nil)[0].Link.Value = 'Y', 'Joint cue did not reverse');
  Check(FindIsland(LModel, 'P', LSource), 'Missing cue island');
  LCopy := LModel;
  for LIndex := 0 to High(LModel[LSource].Links) do
  begin
    if (LModel[LSource].Links[LIndex].Cue = 'P') and
      (LModel[LSource].Links[LIndex].Given = 'A') and
      (LModel[LSource].Links[LIndex].Value = 'X') then
    begin
      LIntervention := DisableLink(LCopy, LSource, LIndex);
      Check(Predict(LCopy, 'A~P', nil)[0].Probability = 0.5, 'Ablation failed');
      Check(Predict(LModel, 'A~P', nil)[0].Probability = 1, 'Ablation changed original');
      RestoreLink(LCopy, LIntervention);
      Check(Predict(LCopy, 'A~P', nil)[0].Probability = 1, 'Restoration failed');
      Exit;
    end;
  end;
  raise Exception.Create('Missing A/P bridge');
end;

procedure CheckBinary;
const
  CLeft = #0#255;
  CRight = #128#0#1;
var
  LModel: TMuseIslands;
  LLengths: TExtents;
begin
  LModel := Train([#1#17#254 + CLeft, #2#17#254 + CRight], 3, 5);
  Check(Choose(LModel, #1, #99#254, CLeft, CRight) = CLeft, 'Binary left cue failed');
  Check(Choose(LModel, #2, #99#254, CLeft, CRight) = CRight, 'Binary right cue failed');
  LLengths := ProposeLengths(Predict(LModel, #99#254, [#1]), 3);
  Check((Length(LLengths) = 2) and (LLengths[0] + LLengths[1] = 3) and
    (LLengths[0] * LLengths[1] = 2), 'Wrong observed binary lengths');
  Check(RankCandidates(LModel, #99#254, [#2], [#254#255]).Winner = -1,
    'Unobserved output acquired a score');
end;

procedure CheckPositionBias;
var
  LModel: TMuseIslands;
  LRanking: TRanking;
begin
  SetLength(LModel, 5);
  LModel[0].Id := 1;
  LModel[0].Spans := ['A'];
  LModel[1].Id := 2;
  LModel[1].Spans := ['B'];
  LModel[2].Id := 3;
  LModel[2].Spans := ['P'];
  SetLength(LModel[2].Links, 2);
  LModel[2].Links[0].Target := 4;
  LModel[2].Links[0].Cue := 'P';
  LModel[2].Links[0].Value := 'X';
  LModel[2].Links[0].Support := 1;
  LModel[2].Links[0].Conflict := 1;
  LModel[2].Links[0].Stops := 1;
  LModel[2].Links[1] := LModel[2].Links[0];
  LModel[2].Links[1].Target := 5;
  LModel[2].Links[1].Value := 'Y';
  LModel[3].Id := 4;
  LModel[3].Spans := ['X'];
  LModel[4].Id := 5;
  LModel[4].Spans := ['Y'];

  LRanking := RankCandidates(LModel, 'AP', nil, ['X', 'Y']);
  Check(LRanking.LogScores[0] = LRanking.LogScores[1],
    'Unplaced islands biased equal alternatives');

  LModel[0].Position.Placed := True;
  LModel[1].Position.Placed := True;
  LModel[3].Position.Placed := True;
  LModel[4].Position.Placed := True;
  LModel[0].Position.Z := 0;
  LModel[1].Position.Z := 1000000;
  LModel[3].Position.Z := 0;
  LModel[4].Position.Z := 1000000;
  LRanking := RankCandidates(LModel, 'AP', nil, ['X', 'Y']);
  Check((LRanking.Winner = 0) and (LRanking.Scores[0] > LRanking.Scores[1]),
    'Z-axis proximity did not associate A with X');
  LRanking := RankCandidates(LModel, 'BP', nil, ['X', 'Y']);
  Check((LRanking.Winner = 1) and (LRanking.Scores[1] > LRanking.Scores[0]),
    'Z-axis proximity did not associate B with Y');

  LModel[2].Links[0].Support := 9;
  LModel[2].Links[0].Conflict := 1;
  LModel[2].Links[0].Stops := 9;
  LModel[2].Links[1].Support := 1;
  LModel[2].Links[1].Conflict := 9;
  LModel[2].Links[1].Stops := 1;
  LRanking := RankCandidates(LModel, 'BP', nil, ['X', 'Y']);
  Check((LRanking.Winner = 0) and (LRanking.Scores[0] > LRanking.Scores[1]),
    'Position bias displaced a stronger learned connection');

  SetLength(LModel[2].Links, 3);
  LModel[2].Links[2] := LModel[2].Links[1];
  LModel[2].Links[2].Conflict := 0;
  LModel[2].Links[2].Given := 'B';
  LModel[2].Links[2].ExactDistance := True;
  LModel[2].Links[2].MaxDistance := 2;
  Check((Predict(LModel, 'B.P', nil)[0].Link.Given = 'B') and
    (Predict(LModel, 'B..P', nil)[0].Link.Given = '') and
    (Predict(LModel, 'P', ['B'])[0].Link.Given = ''),
    'Fixed-lag condition matched a shifted or cross-frame occurrence');

  { Symmetric equidistant 50/50 placed control stays exact 0.50/0.50. }
  SetLength(LModel[2].Links, 2);
  LModel[2].Links[0].Support := 1;
  LModel[2].Links[0].Conflict := 1;
  LModel[2].Links[0].Stops := 1;
  LModel[2].Links[1].Support := 1;
  LModel[2].Links[1].Conflict := 1;
  LModel[2].Links[1].Stops := 1;
  LModel[0].Position.Z := 500000;
  LModel[3].Position.Z := 0;
  LModel[4].Position.Z := 1000000;
  LRanking := RankCandidates(LModel, 'AP', nil, ['X', 'Y']);
  Check((LRanking.LogScores[0] = LRanking.LogScores[1]) and
    (LRanking.Scores[0] = LRanking.Scores[1]) and
    (Abs(LRanking.Scores[0] - 0.5) < 1e-9) and
    (Abs(LRanking.Scores[1] - 0.5) < 1e-9),
    'Equidistant placed 50/50 control acquired asymmetric bias');

  { Strict 52:48 learned majority must never be inverted by opposite extreme
    positions, regardless of which candidate sits at distance 0. }
  LModel[2].Links[0].Support := 52;
  LModel[2].Links[0].Conflict := 48;
  LModel[2].Links[0].Stops := 52;
  LModel[2].Links[1].Support := 48;
  LModel[2].Links[1].Conflict := 52;
  LModel[2].Links[1].Stops := 48;
  LModel[0].Position.Z := 0;
  LModel[3].Position.Z := 1000000;
  LModel[4].Position.Z := 0;
  LRanking := RankCandidates(LModel, 'AP', nil, ['X', 'Y']);
  Check((LRanking.Winner = 0) and (LRanking.Scores[0] > LRanking.Scores[1]),
    'Position bias inverted a 52:48 majority');
  LModel[3].Position.Z := 0;
  LModel[4].Position.Z := 1000000;
  LRanking := RankCandidates(LModel, 'AP', nil, ['X', 'Y']);
  Check((LRanking.Winner = 0) and (LRanking.Scores[0] > LRanking.Scores[1]),
    'Swapped positions inverted a 52:48 majority');
end;

procedure CheckConditions;
var
  LModel: TMuseIslands;
  LCopy: TMuseIslands;
  LDisabled: TMuseIslands;
  LRanking: TRanking;
  LAlternate: TRanking;
  LPredictions: TPredictions;
  LChoices: array of RawByteString;
  LMasked: TLinkIntervention;
  LIndex: Integer;
  LRejected: Boolean;
  LBad: TIslandLink;
  LLong: RawByteString;
begin
  LModel := Train(['a1aX', 'b1aY', 'c1aY', 'd1aY'], 1, 4);
  LRanking := RankCandidates(LModel, 'z1a', nil, ['X', 'Y']);
  Check((LRanking.Winner = 1) and (Abs(LRanking.Scores[1] - 0.75) < 1e-9), 'Cue matched itself');
  LModel := Train(['crane marsh wings', 'crane beam lifted'], 3, 3);
  LRanking := RankCandidates(LModel, 'crane marsh ', nil, ['wings', 'lifted']);
  Check((LRanking.Winner = 0) and (LRanking.Scores[0] > LRanking.Scores[1]),
    'A stale given beat the immediate topic');
  LModel := Train(['marsh crane>spread its wings', 'site crane>lifted the beam'], 16, 13);
  LRanking := RankCandidates(LModel, 'A crane>', ['site', 'marsh'],
    ['spread its wings', 'lifted the beam']);
  LAlternate := RankCandidates(LModel, 'A crane>', ['marsh', 'site'],
    ['spread its wings', 'lifted the beam']);
  Check((LRanking.Winner = 0) and (LAlternate.Winner = 1),
    'Reversing conflicting history did not affect the answer');

  LModel := Train(['A1PX', 'B1PY'], 1, 4);
  Check(not Observed('P', 'P', nil),
    'Public condition matching treated the cue as prior evidence');
  LRanking := RankCandidates(LModel, 'BP', ['A'], ['X', 'Y']);
  Check((LRanking.Winner = 1) and (LRanking.Scores[1] > LRanking.Scores[0]),
    'Stale history overrode the current prompt');
  LRanking := RankCandidates(LModel, 'P', ['A then B'], ['X', 'Y']);
  LAlternate := RankCandidates(LModel, 'P', ['B then A'], ['X', 'Y']);
  Check((LRanking.Winner = 1) and (LAlternate.Winner = 0),
    'Rightmost condition inside one history frame lost recency');

  LModel := Train(['A1PX', 'B1PX!'], 1, 4);
  LRanking := RankCandidates(LModel, 'ABP', nil, ['X', 'X!']);
  LCopy := Train(['B1PX!', 'A1PX'], 1, 4);
  LAlternate := RankCandidates(LCopy, 'ABP', nil, ['X', 'X!']);
  Check((LRanking.Winner >= 0) and (LRanking.Winner = LAlternate.Winner) and
    (LRanking.Scores[0] = LAlternate.Scores[0]) and
    (LRanking.Scores[1] = LAlternate.Scores[1]), 'Source ordering changed stop evidence');

  LModel := Train(['AB1PX', 'AC2PY', 'DB3PY', 'DC4PX'], 4, 4);
  LRanking := RankCandidates(LModel, 'AB~P', nil, ['X', 'Y']);
  Check((LRanking.Winner = 0) and (LRanking.Scores[0] > LRanking.Scores[1]),
    'Two-byte conditioning missing');
  LModel := Train(['a~4X', 'b~4Y', '1234X', '1234Y', '1234Y'], 4, 4);
  LRanking := RankCandidates(LModel, 'a~1234', nil, ['X', 'Y']);
  Check((LRanking.Winner = 0) and (LRanking.Scores[0] > LRanking.Scores[1]),
    'Long ambiguous suffix displaced a discriminating condition');
  SetLength(LChoices, 101);
  for LIndex := 0 to 84 do
  begin
    LChoices[LIndex] := '0123456789abcdefY';
  end;
  for LIndex := 85 to 99 do
  begin
    LChoices[LIndex] := '0123456789abcdefZ';
  end;
  LChoices[100] := 'z~fX';
  LModel := Train(LChoices, 16, 16);
  LRanking := RankCandidates(LModel, '0123456789abcdef', ['z'],
    ['X', 'Y', 'Z']);
  Check((LRanking.Winner = 1) and (LRanking.Scores[1] > LRanking.Scores[0]),
    'One-shot condition overrode a high-support exact cue');

  { Calibrated shrinkage P2-L4(a) and P2-L4(b): 850:150 8B prompt cue and
    750:250 16B context cue must both beat 1-shot coincidences. }
  SetLength(LChoices, 1001);
  for LIndex := 0 to 849 do
  begin
    LChoices[LIndex] := '12345678Y';
  end;
  for LIndex := 850 to 999 do
  begin
    LChoices[LIndex] := '12345678Z';
  end;
  LChoices[1000] := 'z~8X';
  LModel := Train(LChoices, 8, 8);
  LRanking := RankCandidates(LModel, 'z12345678', nil, ['X', 'Y', 'Z']);
  Check((LRanking.Winner = 1) and (LRanking.Scores[1] > LRanking.Scores[0]),
    'One-shot prompt coincidence beat 850:150 8-byte cue');

  for LIndex := 0 to 749 do
  begin
    LChoices[LIndex] := '0123456789abcdefY';
  end;
  for LIndex := 750 to 999 do
  begin
    LChoices[LIndex] := '0123456789abcdefZ';
  end;
  LChoices[1000] := 'z~fX';
  LModel := Train(LChoices, 16, 16);
  LRanking := RankCandidates(LModel, '0123456789abcdef', ['z'],
    ['X', 'Y', 'Z']);
  Check((LRanking.Winner = 1) and (LRanking.Scores[1] > LRanking.Scores[0]),
    'One-shot context coincidence beat 750:250 16-byte cue');
  LModel := Train(['APCD', 'BPCE'], 2, 4);
  LRanking := RankCandidates(LModel, 'AP', nil, ['CD', 'CE']);
  Check((LRanking.Scores[0] > 0) and (LRanking.Scores[1] = 0),
    'Spliced incompatible partial matches');

  LModel := Train(['A1PX', 'A1PY', 'A2QY', 'A2QX', 'B3PY', 'B3PX', 'B4QX', 'B4QY'], 1, 4);
  LPredictions := Predict(LModel, 'A~P', nil);
  LRanking := RankCandidates(LModel, 'A~P', nil, ['X', 'Y']);
  WriteLn('balanced n=', Length(LPredictions), ' scores=', LRanking.Scores[0]:0:16,
    '/', LRanking.Scores[1]:0:16, ' logs=', LRanking.LogScores[0]:0:16);
  Check((Length(LPredictions) = 2) and (LRanking.LogScores[0] = LRanking.LogScores[1]) and
    (Abs(LRanking.Scores[0] - 0.5) < 1e-9) and
    (Abs(LRanking.Scores[1] - 0.5) < 1e-9), 'Balanced control acquired a preference');
  LCopy := LModel;
  LMasked := DisableLink(LCopy, 0, 0);
  LDisabled := LCopy;
  RestoreLink(LCopy, LMasked);
  Check(LDisabled[0].Links[0].Support = 0, 'Restoration mutated a retained snapshot');
  LMasked := DisableLink(LCopy, 0, 0);
  LCopy[0].Links[0].Cue := 'changed';
  LRejected := False;
  try
    RestoreLink(LCopy, LMasked);
  except
    on EInvalidOperation do
    begin
      LRejected := True;
    end;
  end;
  Check(LRejected, 'Restoration accepted a mismatched link');
  LBad := Default(TIslandLink);
  LBad.Support := 1;
  LBad.Conflict := -1;
  Check(Strength(LBad) = 0, 'Accepted negative conflict');
  LBad.Conflict := 0;
  LBad.Stops := 2;
  Check(Strength(LBad) = 0, 'Accepted impossible stop count');

  LModel := Train([#0'a'#0'X', #1'b'#0'Y'], 1, 4);
  LRanking := RankCandidates(LModel, #0'~'#0, nil, ['X', 'Y']);
  Check((LRanking.Winner = 0) and (LRanking.Scores[1] = 0),
    'NUL condition or cue was truncated');
  SetLength(LChoices, 100);
  for LIndex := 0 to 98 do
  begin
    LChoices[LIndex] := 'AB';
  end;
  LChoices[99] := 'ABC';
  LModel := Train(LChoices, 2, 4);
  LRanking := RankCandidates(LModel, 'AB', nil, ['', 'C']);
  Check((LRanking.Winner = 0) and (Abs(LRanking.Scores[0] - 0.99) < 1e-9) and
    (Abs(LRanking.Scores[1] - 0.01) < 1e-9), 'Lost immediate end probability');

  LModel := Train(['ABABA', 'ACACA', 'ABACA', 'ACABA'], 1, 0);
  LLong := '';
  for LIndex := 1 to 550 do
  begin
    LLong := LLong + 'BA';
  end;
  LRanking := RankCandidates(LModel, 'A', nil, [LLong, LLong + 'Z']);
  Check((LRanking.Winner = 0) and (LRanking.LogScores[0] < -745) and
    (LRanking.Scores[0] > 0) and (LRanking.Scores[1] = 0),
    'Log-domain comparison lost a supported long segmentation');
  WriteLn('long-candidate log score=', LRanking.LogScores[0]:0:3);
end;

begin
  CheckConditions;
  CheckPositionBias;
  CheckJointInfluence;
  CheckCrane;
  CheckQuestion;
  CheckBinary;
  WriteLn('PASS learned evaluation');
end.
