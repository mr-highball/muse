(*
Copyright (c) 2026 mr-highball
SPDX-License-Identifier: LicenseRef-Muse-NC-1.0
Muse - noncommercial research and use with attribution.
Commercial use requires written permission. See LICENSE and NOTICE.md.
*)
program MuseThemisAdmin;

{$mode delphi}
{$H+}

uses
  SysUtils,
  muse.themis,
  muse.themis.types,
  muse.themis.graph,
  muse.themis.links,
  muse.themis.learning;

procedure Usage;
begin
  WriteLn('muse.themisadmin providers');
  WriteLn('muse.themisadmin pretrain CORPUS BYTES PAIRS NEW.profile [KNOWN.tsv] [--examples]');
  WriteLn('muse.themisadmin inspect PROFILE');
  WriteLn('muse.themisadmin learn PROFILE CORPUS BYTES NEW.graph [BITS]');
  WriteLn('muse.themisadmin link PROFILE GRAPH CORPUS NEW.links');
  WriteLn('  Stores the training prefix inside the private link index.');
  WriteLn('muse.themisadmin verify PROFILE GRAPH [LINKS]');
end;

procedure Progress(const ADone, ATotal: Int64);
begin
  WriteLn('progress bytes=', ADone, ' total=', ATotal);
  Flush(Output);
end;

procedure Main;
var
  LBits: Integer;
  LCommand: String;
  LGraph: TThemisGraph;
  LLinks: TThemisLinks;
  LIndex: Integer;
  LJudge: TThemis;
  LStats: TThemisStats;
  LTime: QWord;
  LWeight: TThemisWeight;
  LActive: Integer;
  LExamples: Boolean;
  LKnown: String;
begin
  LCommand := ParamStr(1);
  LTime := GetTickCount64;
  if (LCommand = 'providers') and (ParamCount = 1) then
  begin
    WriteLn('providers=', ThemisCount, ' configurations=', ThemisCount *
      (ThemisLastVariant + 1));
    for LIndex := 0 to ThemisCount * (ThemisLastVariant + 1) - 1 do
    begin
      WriteLn(ThemisId(LIndex));
    end;
    Exit;
  end;
  LExamples := ParamStr(ParamCount) = '--examples';
  if (LCommand = 'pretrain') and ((ParamCount - Ord(LExamples)) in [5, 6]) then
  begin
    LKnown := '';
    if ParamCount - Ord(LExamples) = 6 then
    begin
      LKnown := ParamStr(6);
    end;
    LJudge := PretrainThemis(ParamStr(2), StrToInt64(ParamStr(3)),
      StrToInt(ParamStr(4)), LKnown, LStats, LExamples);
    try
      LJudge.Save(ParamStr(5));
      WriteLn('fit=', LStats.Wins, '/', LStats.Trials, ' ties=', LStats.Ties,
        ' known=', LStats.Known, ' frozen_check=', LStats.HeldWins, '/',
        LStats.HeldTrials, ' ties=', LStats.HeldTies, ' pilot=', LStats.SourceHash);
    except
      LJudge.Free;
      raise;
    end;
  end
  else if ((LCommand = 'inspect') and (ParamCount = 2)) or
    ((LCommand = 'learn') and (ParamCount in [5, 6])) or
    ((LCommand = 'link') and (ParamCount = 5)) or
    ((LCommand = 'verify') and (ParamCount in [3, 4])) then
  begin
    LJudge := TThemis.Load(ParamStr(2));
  end
  else
  begin
    Usage;
    if (LCommand <> '') and (LCommand <> 'help') then
    begin
      raise EArgumentException.Create('Check Themis arguments');
    end;
    Exit;
  end;
  try
    LActive := 0;
    for LIndex := 0 to LJudge.Count - 1 do
    begin
      LWeight := LJudge.Weight(LIndex);
      if LWeight.Weight <> 0 then
      begin
        Inc(LActive);
      end;
      if LCommand = 'inspect' then
      begin
        WriteLn(ThemisId(LIndex), #9, LWeight.Count, #9, LWeight.Center:0:6,
          #9, LWeight.Weight:0:8);
      end;
    end;
    WriteLn('frozen=', LJudge.Identity, ' configurations=', LJudge.Count,
      ' active=', LActive, ' updates=', LJudge.Updates);
    if LCommand = 'learn' then
    begin
      LBits := 20;
      if ParamCount = 6 then
      begin
        LBits := StrToInt(ParamStr(6));
      end;
      LearnThemis(ParamStr(3), StrToInt64(ParamStr(4)), LJudge, LBits,
        ParamStr(5), LStats, @Progress);
      WriteLn('omitted_follower_hits=', LStats.FollowerLoss);
      WriteLn('observed=', LStats.Observed, ' windows=', LStats.Windows,
        ' adjusted_bytes=', LStats.Reinforced, ' source=', LStats.SourceHash);
    end
    else if (LCommand = 'verify') or (LCommand = 'link') then
    begin
      LGraph := TThemisGraph.Open(ParamStr(3), LJudge.Identity);
      try
        LGraph.Verify;
        WriteLn('verified pages=', LGraph.PageReads, ' observed=', LGraph.Total,
          ' adjusted_bytes=', LGraph.Scored, ' source=', LGraph.SourceHash);
        WriteLn('retained_transition_hits=', LGraph.VerifiedHits, '/',
          LGraph.ObservationCount, ' unretained_transition_hits=',
          LGraph.ObservationCount - LGraph.VerifiedHits);
        WriteLn('context_replacements=', LGraph.Replaced,
          ' dropped_context_observations=', LGraph.Dropped, ' relations=',
          LGraph.Relations.Count, ' omitted_relations=', LGraph.Relations.Omitted);
        if LCommand = 'link' then
        begin
          LearnThemisLinks(ParamStr(4), LGraph.Total, LGraph.SourceHash, ParamStr(5));
        end;
        if ParamCount >= 4 then
        begin
          LLinks := TThemisLinks.Open(ParamStr(ParamCount), LGraph.SourceHash);
          try
            LLinks.Verify;
            WriteLn('verified link pages=', LLinks.Reads);
          finally
            LLinks.Free;
          end;
        end;
      finally
        LGraph.Free;
      end;
    end;
    WriteLn('elapsed_ms=', GetTickCount64 - LTime);
  finally
    LJudge.Free;
  end;
end;

begin
  try
    Main;
  except
    on LError: Exception do
    begin
      WriteLn(StdErr, LError.ClassName, ' ', LError.Message);
      Halt(1);
    end;
  end;
end.
