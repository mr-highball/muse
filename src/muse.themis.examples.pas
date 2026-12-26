(*
Copyright (c) 2026 mr-highball
SPDX-License-Identifier: LicenseRef-Muse-NC-1.0
Muse - noncommercial research and use with attribution.
Commercial use requires written permission. See LICENSE and NOTICE.md.
*)
unit muse.themis.examples;

{$mode delphi}
{$H+}

interface

uses
  muse.themis;

procedure TeachThemisExamples(const AJudge: TThemis);

implementation

uses
  SysUtils,
  muse.model,
  muse.rank,
  muse.themis.graph,
  muse.themis.types;

function Span(const ASeed, ACount: Integer): RawByteString;
var
  LIndex: Integer;
begin
  SetLength(Result, ACount);
  for LIndex := 0 to ACount - 1 do
  begin
    Result[LIndex + 1] := AnsiChar((ASeed + 29 * LIndex) mod 251);
  end;
end;

function SupportedPath(const AOutput: RawByteString;
  const AJoined: Boolean): TRankPath;
var
  LCloud: Cardinal;
  LIndex: Integer;
  LSource: Cardinal;
begin
  Result := BytePath(AOutput);
  LCloud := 11;
  for LIndex := 1 to Length(AOutput) do
  begin
    if AJoined then
    begin
      LSource := LIndex;
      AddRankEdge(Result, LSource, LSource + 1, LCloud, LCloud, True, 0.8);
    end
    else
    begin
      LSource := 2 * LIndex + 100;
      AddRankEdge(Result, LSource, LSource + 1, LCloud + 3 * LIndex,
        LCloud + 3 * LIndex + 1, False, 0.8);
    end;
  end;
end;

procedure Prefer(const AJudge: TThemis; const AGraph: TThemisGraph;
  const APrompt: RawByteString; const AHistory: TMuseSpans;
  const AGood, ABad: TRankPath; const ATerminal: Boolean);
var
  LGood: TThemisVotes;
  LBad: TThemisVotes;
begin
  LGood := AJudge.Votes(AGraph.Frame(APrompt, AHistory, AGood, ATerminal));
  LBad := AJudge.Votes(AGraph.Frame(APrompt, AHistory, ABad, ATerminal));
  AJudge.Prefer(LGood, LBad);
end;

procedure TeachThemisExamples(const AJudge: TThemis);
const
  CCaseCount = 16;
var
  LA: RawByteString;
  LB: RawByteString;
  LBad: RawByteString;
  LC: RawByteString;
  LCase: Integer;
  LEmptyPrompt: RawByteString;
  LFamiliar: RawByteString;
  LForeign: RawByteString;
  LGood: RawByteString;
  LGraph: TThemisGraph;
  LH0: RawByteString;
  LH1: RawByteString;
  LH2: RawByteString;
  LHistory: TMuseSpans;
  LNovelDamaged: RawByteString;
  LPrompt: RawByteString;
  LRepeat: RawByteString;
begin
  if (AJudge = nil) or AJudge.Frozen then
  begin
    raise EArgumentException.Create('Expected an evolving Themis judge');
  end;
  LGraph := TThemisGraph.Create(12);
  try
    { Establish support before any preference is revealed. No complete
      A+B+C output is observed, so its familiar parts and joins can form a
      genuinely unseen whole. }
    for LCase := 0 to CCaseCount - 1 do
    begin
      LA := Span(1 + 13 * LCase, 4);
      LB := Span(53 + 13 * LCase, 4);
      LC := Span(107 + 13 * LCase, 4);
      LH0 := Span(173 + 7 * LCase, 4) + LA;
      LH1 := LA + LB;
      LH2 := LB + LA;
      LHistory := [LH0, LH1, LH2];
      LPrompt := Span(211 + 11 * LCase, 8);
      LFamiliar := LA + LB;
      LForeign := Span(239 + 19 * LCase, 12);
      { The transition graph sees both legitimate joins in separate framed
        neighborhoods. It never sees the complete A+B+C sequence. }
      LGraph.Feed(LH0 + LH1 + LH2 + LPrompt + LA + LB +
        LForeign + LB + LC + LForeign, 32);
      LGraph.Relations.Observe(LPrompt, LHistory, LA + LB, True);
      LGraph.Relations.Observe(LPrompt, LHistory, LB + LC, True);
      LGraph.Relations.Observe(LPrompt, LHistory, LA + LA + LA, True);

      LEmptyPrompt := Span(31 + 17 * LCase, 8);
      LGraph.Relations.Observe(LEmptyPrompt, LHistory, '', True);
      LGraph.Feed(LEmptyPrompt + LFamiliar, 32);
    end;

    for LCase := 0 to CCaseCount - 1 do
    begin
      LA := Span(1 + 13 * LCase, 4);
      LB := Span(53 + 13 * LCase, 4);
      LC := Span(107 + 13 * LCase, 4);
      LH0 := Span(173 + 7 * LCase, 4) + LA;
      LH1 := LA + LB;
      LH2 := LB + LA;
      LHistory := [LH0, LH1, LH2];
      LPrompt := Span(211 + 11 * LCase, 8);
      LGood := LA + LB + LC;
      LNovelDamaged := LA + LC + LB;
      LFamiliar := LA + LB;

      { Both wholes are unseen. Only the preferred graph preserves the two
        independently witnessed joins and the framed cue chain. }
      Prefer(AJudge, LGraph, LPrompt, LHistory,
        SupportedPath(LGood, True), SupportedPath(LNovelDamaged, False), True);

      { Familiar supported content beats a novel graph with broken joins.
        This prevents novelty from receiving an unconditional direction. }
      Prefer(AJudge, LGraph, LPrompt, LHistory,
        SupportedPath(LFamiliar, True),
        SupportedPath(LNovelDamaged, False), True);

      { Identical bytes isolate joined, conditioned and cloud-linked paths
        from damaged topology. }
      Prefer(AJudge, LGraph, LPrompt, LHistory,
        SupportedPath(LGood, True), SupportedPath(LGood, False), False);

      { A three-frame chain supports the preferred continuation. The rejected
        bytes are equally sized and individually witnessed elsewhere. }
      LBad := LC + LA;
      Prefer(AJudge, LGraph, LPrompt, LHistory,
        SupportedPath(LB + LC, True), SupportedPath(LBad, True), False);

      if (LCase and 1) = 0 then
      begin
        { Repetition is legitimate when its count and joins are witnessed. }
        LRepeat := LA + LA + LA;
        Prefer(AJudge, LGraph, LPrompt, LHistory,
          SupportedPath(LRepeat, True),
          SupportedPath(LA + LA + LC, False), True);
      end
      else
      begin
        { A separately witnessed empty frame is a legitimate preferred
          terminal outcome for its own opaque prompt and history. }
        LEmptyPrompt := Span(31 + 17 * LCase, 8);
        Prefer(AJudge, LGraph, LEmptyPrompt, LHistory,
          BytePath(''), SupportedPath(LFamiliar, True), True);
      end;
    end;
  finally
    LGraph.Free;
  end;
end;

end.
