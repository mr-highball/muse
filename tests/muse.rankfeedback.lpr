(*
Copyright (c) 2026 mr-highball
SPDX-License-Identifier: LicenseRef-Muse-NC-1.0
Muse - noncommercial research and use with attribution.
Commercial use requires written permission. See LICENSE and NOTICE.md.
*)
program MuseRankFeedback;

{$mode delphi}
{$H+}

uses
  {$IFDEF UNIX}
  cthreads,
  {$ENDIF}
  Classes,
  SysUtils,
  argo.store,
  muse.model,
  muse.generation,
  muse.termination,
  muse.rank,
  muse.rankguards,
  muse.rankgrid,
  muse.ranktriples,
  muse.training,
  muse.checks;

function PathFor(const ARoot, ARevision: String): String;
begin
  Result := IncludeTrailingPathDelimiter(ARoot) + 'revisions' + PathDelim +
    ARevision + PathDelim + ArgoGraphRankFile;
end;

procedure CheckStructuralPreference;
var
  LBad: TRankPath;
  LBefore: IGraphRanker;
  LGood: TRankPath;
  LAfter: IGraphRanker;
  LTrainer: TRankLearner;
begin
  LTrainer := TRankLearner.Create('fixture', 'graph');
  try
    LTrainer.Observe(#0, [#$FF], #$81#$00);
    LGood := BytePath(#$81#$00);
    AddRankEdge(LGood, 4, 5, 1, 2, True, 0.9);
    LBad := LGood;
    AddRankEdge(LGood, 5, 6, 2, 3, True, 0.9);
    AddRankEdge(LBad, 7, 6, 4, 3, False, 0.9);
    LBefore := LTrainer.Freeze;
    LTrainer.Prefer(#0, [#$FF], LGood, LBad);
    LAfter := LTrainer.Freeze;
    Check(LTrainer.Comparisons = 1, 'No comparison for different edges on identical bytes');
    Check(LTrainer.PrefixComparisons = 0, 'Shared bytes got false prefix credit');
    Check(LAfter.Evaluate(#0, [#$FF], LGood, True).Reward >
      LAfter.Evaluate(#0, [#$FF], LBad, True).Reward,
      'Ignored graph structure in a preference on identical outputs');
    Check(LBefore.Evaluate(#0, [#$FF], LGood, True).Reward = 0,
      'Training mutated a frozen evaluator');
    LTrainer.Prefer(#0, [#$FF], BytePath(LGood.Output), LBad);
    Check(LTrainer.Comparisons = 1, 'Missing topology became a training label');
    LTrainer.Observe(#$A0, nil, '');
    Check(LTrainer.Freeze.Evaluate(#$A0, nil, BytePath(''), True).Evidence.Completeness >
      LTrainer.Freeze.Evaluate(#$A0, nil, BytePath(''), False).Evidence.Completeness,
      'Observed empty did not carry terminal evidence');
    Check(LAfter.Evaluate(#0, [#$FF], BytePath(#$EE#$FE), True).Evidence.Novelty = 0,
      'Unsupported noise earned a novelty bonus');
  finally
    LTrainer.Free;
  end;
end;

procedure CheckLearnedNovelty;
var
  LGood: TRankPath;
  LSeen: TRankPath;
  LScore: TRankScore;
  LTrainer: TRankLearner;
begin
  LTrainer := TRankLearner.Create('fixture', 'novelty');
  try
    LTrainer.Observe(#0, [#$80], 'ab xy.');
    LTrainer.Observe(#1, [#$81], 'cd uv.');
    LTrainer.Observe(#1, [#$80], 'cd xy.');
    LGood := BytePath('ab uv.');
    LSeen := BytePath('cd xy.');
    LTrainer.Prefer(#0, [#$81], LGood, LSeen, 0);
    LScore := LTrainer.Freeze.Evaluate(#0, [#$81], LGood, True);
    Check((LTrainer.Comparisons = 0) and (LScore.Evidence.Novelty > 0) and
      (LScore.Contributions[rfNovelty] = 0), 'Zero confidence rewarded novelty');
    LTrainer.Prefer(#0, [#$81], LGood, LSeen);
    LScore := LTrainer.Freeze.Evaluate(#0, [#$81], LGood, True);
    Check(LScore.Contributions[rfNovelty] > 0, 'Failed to learn supported novelty');
    Check(LTrainer.Freeze.Evaluate(#0, [#$81], LGood, False).Evidence.Novelty = 0,
      'Live branch claimed novelty');
    LTrainer.Observe(#0, [#$81], LGood.Output);
    LScore := LTrainer.Freeze.Evaluate(#0, [#$81], LGood, True);
    Check(LScore.Evidence.SeenOutput and (LScore.Contributions[rfNovelty] = 0),
      'Already observed output earned novelty credit');
  finally
    LTrainer.Free;
  end;
end;

procedure CheckStorage(const ARoot: String);
var
  LByte: Byte;
  LError: String;
  LGraph: TReplyGraph;
  LGraphs: TRankPaths;
  LIndex: Integer;
  LIslands: TMuseIslands;
  LPath: String;
  LPolicy: TStopPolicy;
  LRanker: IGraphRanker;
  LReader: TArgoStore;
  LRejected: Boolean;
  LReward: Double;
  LStream: TFileStream;
  LTrace: TStopTrace;
  LTrainer: TRankLearner;
begin
  LIslands := Train(['ABC', 'ADE'], 1, 0);
  Check(TArgoWriter.WriteModel(ARoot, 'ranking', 'one', LIslands, LError), LError);
  Check(TArgoWriter.WriteModel(ARoot, 'ranking', 'two', LIslands, LError), LError);
  LPath := PathFor(ARoot, 'one');
  LReader := TArgoStore.Create(ARoot, 'one');
  try
    Check(LReader.OpenStatus = rsReady, LReader.LastError);
    LPolicy := DefaultGenerationPolicy(LReader, DefaultGenerationOptions);
    Check(LPolicy.GraphRanker = nil, 'Unexpected ranker on a legacy revision');
    LGraph := GenerateWithCandidates(LReader, 'A', [#0], DefaultGenerationOptions,
      LPolicy, LGraphs);
    Check((Length(LGraphs) = 2) and (LGraphs[0].Edges = 2) and
      (LGraphs[1].Edges = 2), 'Missing blind terminal proposals');
    Check((LGraph.Diagnostics.RankedPaths = 0) and LGraph.HasCandidate and
      (ReplyPath(LGraph).Edges = 2), 'Collection affected unranked generation');
    LTrainer := TRankLearner.Create('ranking', 'one');
    try
      for LIndex := 1 to 24 do
      begin
        LTrainer.Prefer('A', [#0], BytePath('BC'), BytePath('DE'));
        LTrainer.Observe('A', [#0], 'BC');
        LTrainer.Prefer('A', [#$FF], BytePath('DE'), BytePath('BC'));
        LTrainer.Observe('A', [#$FF], 'DE');
      end;
      Check((LTrainer.PrefixComparisons > 0) and (LTrainer.Omitted = 0),
        'Expected live preference updates without omitted edges');
      LRanker := LTrainer.Freeze;
      LTrainer.SaveToFile(LPath);
      LRejected := False;
      try
        LTrainer.SaveToFile(LPath);
      except
        on EWriteError do
        begin
          LRejected := True;
        end;
      end;
      Check(LRejected, 'Replaced an existing ranker');
      Check(DefaultGenerationPolicy(LReader, DefaultGenerationOptions).GraphRanker = nil,
        'A running reader changed its ranking profile');
    finally
      LTrainer.Free;
    end;
  finally
    LReader.Free;
  end;

  LReader := TArgoStore.Create(ARoot, 'one');
  try
    Check(LReader.OpenStatus = rsReady, LReader.LastError);
    LPolicy := DefaultGenerationPolicy(LReader, DefaultGenerationOptions);
    Check((LPolicy.GraphRanker <> nil) and (LPolicy.GraphRanker = LReader.GraphRanker),
      'Rank profile was not pinned by the default policy');
    LReward := LPolicy.GraphRanker.Evaluate('A', [#0], BytePath('BC'), True).Reward;
    Check(Abs(LReward - LRanker.Evaluate('A', [#0], BytePath('BC'), True).Reward) < 1e-12,
      'Rank file changed the score');
    LGraph := Generate(LReader, 'A', [#0], DefaultGenerationOptions);
    Check((LGraph.Diagnostics.RankedPaths > 0) and (LGraph.Output = 'BC'),
      'Default WFC missed the first learned condition');
    LGraph := Generate(LReader, 'A', [#$FF], DefaultGenerationOptions);
    Check(LGraph.Output = 'DE', 'Changing only history did not change the answer');
    Check(DefaultGenerationPolicy(LReader, BaselineGenerationOptions).GraphRanker = nil,
      'Baseline retained the profile');
  finally
    LReader.Free;
  end;
  LReader := TArgoStore.Create(ARoot, 'two');
  try
    Check(LReader.GraphRanker = nil, 'Rank profile escaped its revision');
    LRejected := False;
    try
      GenerateWithStopping(LReader, 'A', nil, DefaultGenerationOptions, LPolicy, LTrace);
    except
      on EArgumentException do
      begin
        LRejected := True;
      end;
    end;
    Check(LRejected, 'Unpinned generation accepted a foreign evaluator');
  finally
    LReader.Free;
  end;
  LStream := TFileStream.Create(LPath, fmOpenReadWrite);
  try
    LStream.Position := LStream.Size - 1;
    LByte := LStream.ReadByte;
    LStream.Position := LStream.Size - 1;
    LStream.WriteByte(LByte xor 1);
  finally
    LStream.Free;
  end;
  LReader := TArgoStore.Create(ARoot, 'one');
  try
    Check((LReader.OpenStatus = rsDamaged) and (LReader.GraphRanker = nil),
      'Damaged rank profile was accepted');
  finally
    LReader.Free;
  end;
  Check(TArgoWriter.RemoveRevision(ARoot, 'one', LError), LError);
  Check(not FileExists(LPath), 'Rank sidecar stranded after revision removal');
end;

begin
  Check(ParamCount = 1, 'Supply a fresh test directory');
  CheckRankGuards;
  CheckStructuralPreference;
  CheckLearnedNovelty;
  CheckStorage(ParamStr(1));
  CheckRankGrid(ParamStr(1));
  CheckRankTriples(ParamStr(1));
  WriteLn('PASS graph preferences, blind proposals, WFC guards and Argo pinning');
end.
