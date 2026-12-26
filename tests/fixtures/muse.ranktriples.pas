(*
Copyright (c) 2026 mr-highball
SPDX-License-Identifier: LicenseRef-Muse-NC-1.0
Muse - noncommercial research and use with attribution.
Commercial use requires written permission. See LICENSE and NOTICE.md.
*)
unit muse.ranktriples;

{$mode delphi}
{$H+}

interface

procedure CheckRankTriples(const ARoot: String);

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
  CSecond: array[0..2] of RawByteString = ('fox', 'cat', 'hen');
  CThird: array[0..2] of RawByteString = ('ran', 'hid', 'ate');
  CPrompt: RawByteString = '>';

function HeldOut(const AIndex: Integer): Boolean;
begin
  { Every pair occurs in training. Each triple occurs in only one split. }
  Result := ((AIndex div 9 + AIndex div 3 mod 3 + AIndex mod 3) mod 3) = 0;
end;

function Cues(const AIndex: Integer): TMuseSpans;
begin
  Result := [RawByteString(AnsiChar(128 + AIndex div 9)),
    RawByteString(AnsiChar(160 + AIndex div 3 mod 3)),
    RawByteString(AnsiChar(192 + AIndex mod 3))];
end;

function Triple(const AIndex: Integer): RawByteString;
begin
  Result := CFirst[AIndex div 9] + ' ' + CSecond[AIndex div 3 mod 3] +
    ' ' + CThird[AIndex mod 3] + '.';
end;

function Fit(const AReader: TArgoStore): IGraphRanker;
var
  LIndex: Integer;
  LOther: Integer;
  LTrainer: TRankLearner;
begin
  LTrainer := TRankLearner.Create(AReader.ModelId, AReader.Revision);
  try
    for LIndex := 0 to 26 do
    begin
      if not HeldOut(LIndex) then
      begin
        LTrainer.Observe(CPrompt, Cues(LIndex), Triple(LIndex));
      end;
    end;
    for LIndex := 0 to 26 do
    begin
      if HeldOut(LIndex) then
      begin
        Continue;
      end;
      for LOther := 0 to 26 do
      begin
        if (LOther <> LIndex) and not HeldOut(LOther) then
        begin
          LTrainer.Prefer(CPrompt, Cues(LIndex), BytePath(Triple(LIndex)),
            BytePath(Triple(LOther)));
        end;
      end;
    end;
    Result := LTrainer.Freeze;
  finally
    LTrainer.Free;
  end;
end;

procedure RunTriples(const ARoot: String; const ASpan: Integer);
var
  LBase: TReplyGraph;
  LBaseHits: Integer;
  LCandidates: TRankPaths;
  LChoice: TRankPath;
  LContext: TMuseSpans;
  LCovered: Boolean;
  LCoverage: Integer;
  LError: String;
  LExamples: TMuseSpans;
  LExpected: RawByteString;
  LFixed: Integer;
  LHits: Integer;
  LIndex: Integer;
  LOptions: TGenerationOptions;
  LOther: Integer;
  LPolicy: TStopPolicy;
  LReader: TArgoStore;
  LReply: TReplyGraph;
  LReassigned: Integer;
  LShifted: Integer;
  LSwap: TReplyGraph;
  LScore: Double;
  LWin: Boolean;
begin
  LExamples := nil;
  for LIndex := 0 to 26 do
  begin
    if not HeldOut(LIndex) then
    begin
      SetLength(LExamples, Length(LExamples) + 1);
      LExamples[High(LExamples)] := CPrompt + Triple(LIndex);
    end;
  end;
  Check(Length(LExamples) = 18, 'Unexpected triple split');
  Check(TArgoWriter.WriteModel(ARoot, 'rank-grid', 'triples-' + IntToStr(ASpan),
    Train(LExamples, ASpan, 0), LError), LError);
  LReader := TArgoStore.Create(ARoot, 'triples-' + IntToStr(ASpan));
  try
    Check(LReader.OpenStatus = rsReady, LReader.LastError);
    LOptions := DefaultGenerationOptions;
    LPolicy := DefaultGenerationPolicy(LReader, LOptions);
    LPolicy.GraphRanker := Fit(LReader);
    LFixed := 0;
    LBaseHits := 0;
    LHits := 0;
    LCoverage := 0;
    LReassigned := 0;
    for LIndex := 0 to 26 do
    begin
      if not HeldOut(LIndex) then
      begin
        Continue;
      end;
      LContext := Cues(LIndex);
      LExpected := Triple(LIndex);
      LScore := LPolicy.GraphRanker.Evaluate(CPrompt, LContext,
        BytePath(LExpected), True).Reward;
      LWin := True;
      for LOther := 0 to 26 do
      begin
        if (LOther <> LIndex) and (LPolicy.GraphRanker.Evaluate(CPrompt,
          LContext, BytePath(Triple(LOther)), True).Reward >= LScore) then
        begin
          LWin := False;
        end;
      end;
      Inc(LFixed, Ord(LWin));
      LBase := Generate(LReader, CPrompt, LContext, LOptions);
      LReply := GenerateWithCandidates(LReader, CPrompt, LContext, LOptions,
        LPolicy, LCandidates);
      LCovered := False;
      for LChoice in LCandidates do
      begin
        if LChoice.Output = LExpected then
        begin
          LCovered := True;
        end;
      end;
      Inc(LCoverage, Ord(LCovered));
      Inc(LBaseHits, Ord((LBase.Reason = grComplete) and (LBase.Output = LExpected)));
      Inc(LHits, Ord((LReply.Reason = grComplete) and (LReply.Output = LExpected)));
      { Reassign all three cues cyclically, staying in the withheld split. }
      LShifted := (LIndex div 9 + 1) mod 3 * 9 +
        (LIndex div 3 + 1) mod 3 * 3 + (LIndex + 1) mod 3;
      Check(HeldOut(LShifted), 'Reassignment crossed a split');
      LSwap := GenerateWithCandidates(LReader, CPrompt, Cues(LShifted), LOptions,
        LPolicy, LCandidates);
      Inc(LReassigned, Ord((LSwap.Reason = grComplete) and (LSwap.Output = LExpected)));
      WriteLn('triple span=', ASpan, ' expected=', LExpected, ' fixed=', Ord(LWin),
        ' offered=', Ord(LCovered), ' ranked=', LReply.Output, ' base=', LBase.Output);
    end;
    WriteLn('triples span=', ASpan, ' heldout=9 fixed=', LFixed, ' coverage=', LCoverage,
      ' baseline=', LBaseHits, ' ranked=', LHits, ' reassigned=', LReassigned);
    Check(LFixed = 9, 'Lost a supported triple from the 27-way fixed comparison');
    if ASpan = 4 then
    begin
      Check((LCoverage = 9) and (LHits = 9) and (LReassigned = 0),
        'Learned expansion lost a three-cue composition');
    end;
  finally
    LReader.Free;
  end;
end;

procedure CheckRankTriples(const ARoot: String);
begin
  { Record the reduced-context result as a stress diagnostic. }
  RunTriples(ARoot, 2);
  RunTriples(ARoot, 4);
end;

end.
