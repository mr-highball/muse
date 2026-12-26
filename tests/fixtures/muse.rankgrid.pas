(*
Copyright (c) 2026 mr-highball
SPDX-License-Identifier: LicenseRef-Muse-NC-1.0
Muse - noncommercial research and use with attribution.
Commercial use requires written permission. See LICENSE and NOTICE.md.
*)
unit muse.rankgrid;

{$mode delphi}
{$H+}

interface

procedure CheckRankGrid(const ARoot: String);

implementation

uses
  SysUtils,
  argo.store,
  muse.checks,
  muse.training,
  muse.model,
  muse.rank,
  muse.termination,
  muse.generation;

const
  CFirst: array[0..2] of RawByteString = ('red', 'tan', 'big');
  CSecond: array[0..2] of RawByteString = ('fox', 'sky', 'cup');
  CPrompt: RawByteString = '>';

function ContextFor(const AFirst, ASecond: Integer): TMuseSpans;
begin
  { Two opaque cues. Neither their byte identities nor the output vocabulary
    are shared. The same prompt and same atlas serve every question. }
  Result := [RawByteString(AnsiChar(128 + AFirst)), RawByteString(AnsiChar(192 + ASecond))];
end;

function Phrase(const AFirst, ASecond: Integer): RawByteString;
begin
  Result := CFirst[AFirst] + ' ' + CSecond[ASecond] + '.';
end;

function BuildGrid(const ARoot: String; const AFold: Integer): TArgoStore;
var
  LExamples: TMuseSpans;
  LError: String;
  LFirst: Integer;
  LSecond: Integer;
  LName: String;
begin
  LExamples := nil;
  for LFirst := 0 to 2 do
  begin
    for LSecond := 0 to 2 do
    begin
      if (LFirst + AFold) mod 3 <> LSecond then
      begin
        SetLength(LExamples, Length(LExamples) + 1);
        LExamples[High(LExamples)] := CPrompt + Phrase(LFirst, LSecond);
      end;
    end;
  end;
  { A real first-order learner. Each half can cross the common join.
    No full withheld phrase participates in either learner. }
  LName := 'fold-' + IntToStr(AFold);
  Check(TArgoWriter.WriteModel(ARoot, 'rank-grid', LName, Train(LExamples, 1, 0),
    LError), LError);
  Result := TArgoStore.Create(ARoot, LName);
end;

function TrainGrid(const AReader: TMuseReader; const AFold: Integer): IGraphRanker;
var
  LTrainer: TRankLearner;
  LContext: TMuseSpans;
  LFirst: Integer;
  LSecond: Integer;
  LOther: Integer;
  LPass: Integer;
  LGood: TRankPath;
begin
  LTrainer := TRankLearner.Create(AReader.ModelId, AReader.Revision);
  try
    for LFirst := 0 to 2 do
    begin
      for LSecond := 0 to 2 do
      begin
        if (LFirst + AFold) mod 3 <> LSecond then
        begin
          LTrainer.Observe(CPrompt, ContextFor(LFirst, LSecond), Phrase(LFirst, LSecond));
        end;
      end;
    end;
    { Only preferences among the six training combinations. Two otherwise
      plausible replies each change one of the two input relationships. }
    for LPass := 1 to 4 do
    begin
      for LFirst := 0 to 2 do
      begin
        for LSecond := 0 to 2 do
        begin
          if (LFirst + AFold) mod 3 = LSecond then
          begin
            Continue;
          end;
          LContext := ContextFor(LFirst, LSecond);
          LGood := BytePath(Phrase(LFirst, LSecond));
          for LOther := 0 to 2 do
          begin
            if (LOther <> LFirst) and ((LOther + AFold) mod 3 <> LSecond) then
            begin
              LTrainer.Prefer(CPrompt, LContext, LGood, BytePath(Phrase(LOther, LSecond)));
            end;
            if (LOther <> LSecond) and ((LFirst + AFold) mod 3 <> LOther) then
            begin
              LTrainer.Prefer(CPrompt, LContext, LGood, BytePath(Phrase(LFirst, LOther)));
            end;
          end;
        end;
      end;
    end;
    Result := LTrainer.Freeze;
  finally
    LTrainer.Free;
  end;
end;

procedure CheckRankGrid(const ARoot: String);
var
  LBase: TReplyGraph;
  LBaseCount: Integer;
  LChoices: TRankPaths;
  LChoice: TRankPath;
  LContext: TMuseSpans;
  LCovered: Boolean;
  LCoverage: Integer;
  LExpected: RawByteString;
  LFirst: Integer;
  LFold: Integer;
  LHits: Integer;
  LOptions: TGenerationOptions;
  LPolicy: TStopPolicy;
  LReader: TArgoStore;
  LReply: TReplyGraph;
  LSecond: Integer;
  LSwapped: TReplyGraph;
  LShuffledHits: Integer;
begin
  LBaseCount := 0;
  LCoverage := 0;
  LHits := 0;
  LShuffledHits := 0;
  LOptions := DefaultGenerationOptions;
  for LFold := 0 to 2 do
  begin
    LReader := BuildGrid(ARoot, LFold);
    try
      Check(LReader.OpenStatus = rsReady, LReader.LastError);
      LPolicy := DefaultGenerationPolicy(LReader, LOptions);
      LPolicy.GraphRanker := TrainGrid(LReader, LFold);
      for LFirst := 0 to 2 do
      begin
        LSecond := (LFirst + LFold) mod 3;
        LExpected := Phrase(LFirst, LSecond);
        LContext := ContextFor(LFirst, LSecond);
        LBase := Generate(LReader, CPrompt, LContext, LOptions);
        LReply := GenerateWithCandidates(LReader, CPrompt, LContext, LOptions,
          LPolicy, LChoices);
        LCovered := False;
        for LChoice in LChoices do
        begin
          if LChoice.Output = LExpected then
          begin
            LCovered := True;
          end;
        end;
        Inc(LCoverage, Ord(LCovered));
        Inc(LBaseCount, Ord((LBase.Reason = grComplete) and (LBase.Output = LExpected)));
        Inc(LHits, Ord((LReply.Reason = grComplete) and (LReply.Output = LExpected)));
        WriteLn('grid fold=', LFold, ' expected=', LExpected, ' base=', LBase.Output,
          ' ranked=', LReply.Output, ' proposals=', Length(LChoices));
        LSwapped := GenerateWithCandidates(LReader, CPrompt,
          ContextFor((LFirst + 1) mod 3, (LSecond + 1) mod 3), LOptions, LPolicy, LChoices);
        Inc(LShuffledHits, Ord((LSwapped.Reason = grComplete) and
          (LSwapped.Output = LExpected)));
      end;
    finally
      LReader.Free;
    end;
  end;
  WriteLn('grid heldout=9 coverage=', LCoverage, ' baseline=', LBaseCount,
    ' ranked=', LHits, ' reassigned=', LShuffledHits);
  Check(LCoverage = 9, 'Missing a withheld phrase from the terminal proposals');
  Check((LHits = 9) and (LBaseCount < LHits) and (LShuffledHits = 0),
    'Graph preferences failed to reconstruct all withheld pairs from their cues');
end;

end.
