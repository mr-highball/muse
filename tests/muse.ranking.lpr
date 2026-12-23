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
  CheckJointInfluence;
  CheckCrane;
  CheckQuestion;
  CheckBinary;
  WriteLn('PASS learned evaluation');
end.
