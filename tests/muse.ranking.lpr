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
  Check((Length(LLengths) = 2) and (LLengths[1] = 2), 'Wrong observed binary lengths');
  Check(RankCandidates(LModel, #99#254, [#2], [#254#255]).Winner = -1,
    'Unobserved output acquired a score');
end;

begin
  CheckJointInfluence;
  CheckCrane;
  CheckQuestion;
  CheckBinary;
  WriteLn('PASS learned evaluation');
end.
