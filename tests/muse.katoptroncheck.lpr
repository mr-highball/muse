(*
Copyright (c) 2026 mr-highball
SPDX-License-Identifier: LicenseRef-Muse-NC-1.0
Muse - noncommercial research and use with attribution.
Commercial use requires written permission. See LICENSE and NOTICE.md.
*)

program MuseKatoptron;

{$mode delphi}
{$H+}

uses
  SysUtils,
  muse.generation,
  muse.katoptron,
  muse.model,
  muse.termination,
  muse.themis,
  muse.themis.graph,
  muse.themis.stopping,
  muse.lookup,
  muse.training,
  muse.stop.ensemble;

const
  CPrompt: RawByteString = '12345678';

procedure Check(const ACondition: Boolean; const AMessage: String);
begin
  if not ACondition then
  begin
    raise Exception.Create(AMessage);
  end;
end;

procedure FreezeJudge(const AJudge: TThemis);
var
  LA: TThemisVotes;
  LB: TThemisVotes;
begin
  SetLength(LA, AJudge.Count);
  SetLength(LB, AJudge.Count);
  LA[0].Active := True;
  LB[0].Active := True;
  LA[0].Value := 0.51;
  LB[0].Value := 0.49;
  AJudge.Prefer(LA, LB);
  AJudge.Freeze;
end;

procedure PrepareGraph(const AJudge: TThemis; const APath: String);
var
  LData: RawByteString;
  LGraph: TThemisGraph;
  LIndex: Integer;
begin
  { Both first bytes are equally likely. Only an observation three
    positions later distinguishes their conditional likelihood. }
  LData := CPrompt + 'XpqC'#0#255'!' + CPrompt + 'YpqD'#255#0'!';
  for LIndex := 1 to 128 do
  begin
    LData := LData + CPrompt + 'YpqC'#0#255'!' + CPrompt + 'XpqD'#255#0'!';
  end;
  LGraph := TThemisGraph.Create(12);
  try
    LGraph.Feed(LData, 32);
    LGraph.Save(APath, AJudge.Identity, ThemisHash(LData));
  finally
    LGraph.Free;
  end;
end;

function Draft(const AGraph: TThemisGraph; const AText: RawByteString): TReplyGraph;
var
  LChoices: TThemisChoices;
  LIndex: Integer;
  LOther: Integer;
  LContext: RawByteString;
  LNode: TReplyNode;
begin
  Result := Default(TReplyGraph);
  Result.Output := AText;
  Result.Rounds := Length(AText);
  Result.Unresolved := 1;
  Result.Reason := grBudget;
  Result.Diagnostics.Budget := gbExtent;
  Result.HasCandidate := True;
  SetLength(Result.Nodes, Length(AText) + 1);
  Result.Nodes[Length(AText)].Open := True;
  Result.Nodes[Length(AText)].Parent := Length(AText) - 1;
  LContext := CPrompt;
  for LIndex := 1 to Length(AText) do
  begin
    LChoices := AGraph.Choices(LContext, True);
    LNode := Default(TReplyNode);
    LNode.Value := AText[LIndex];
    LNode.Parent := LIndex - 2;
    LNode.Source := LIndex;
    LNode.Target := LIndex + 1;
    SetLength(LNode.Domain, Length(LChoices));
    for LOther := 0 to High(LChoices) do
    begin
      LNode.Domain[LOther] := AnsiChar(LChoices[LOther].Value);
      if LChoices[LOther].Value = Byte(AText[LIndex]) then
      begin
        LNode.Strength := LChoices[LOther].Probability;
        LNode.Cue := Copy(LContext, Length(LContext) - LChoices[LOther].Depth + 1, 8);
      end;
    end;
    Check(LNode.Strength > 0, 'Fixture outside learned domain');
    Result.Nodes[LIndex - 1] := LNode;
    LContext := LContext + AText[LIndex];
  end;
end;

procedure CheckRepair(const AJudge: TThemis; const AGraph: TThemisGraph;
  const AOriginal, AExpected: RawByteString; const AStopping: TThemisStopping);
var
  LBefore: TReplyGraph;
  LAfter: TReplyGraph;
  LOptions: TGenerationOptions;
  LTrace: TKatoptronTrace;
  LSelected: TStopTrace;
  LIndex: Integer;
begin
  LBefore := Draft(AGraph, AOriginal);
  LOptions := DefaultGenerationOptions;
  if AStopping <> nil then
  begin
    AStopping.Replay(CPrompt, nil, LBefore);
  end;
  LAfter := ReflectThemis(AJudge, AGraph, nil, CPrompt, nil, LOptions,
    LBefore, AStopping, 0, LTrace, LSelected);
  Check((LAfter.Output = AOriginal) and (LTrace.Reason = krDisabled) and
    (Length(LTrace.Passes) = 0), 'Disabled reflection changed draft');
  LAfter := ReflectThemis(AJudge, AGraph, nil, CPrompt, nil, LOptions,
    LBefore, AStopping, 3, LTrace, LSelected);
  WriteLn('mirror first=', AOriginal[1], ' later=', Copy(AOriginal, 4, 1),
    ' revised=', LAfter.Output[1], ' passes=', Length(LTrace.Passes),
    ' opened=', LTrace.Reopened, ' reason=', Ord(LTrace.Reason));
  Check((LAfter.Output = AExpected) and (LBefore.Output = AOriginal) and
    (LBefore.Nodes[0].Value = AOriginal[1]), 'Wrong early revision or mutated draft');
  Check((LAfter.Reason = grBudget) and LAfter.Nodes[Length(AExpected)].Open and
    (Length(LAfter.Output) = Length(AOriginal)), 'Reflection closed an open path');
  if AOriginal <> AExpected then
  begin
    Check((LTrace.Reopened = 1) and (LAfter.Reopened = 1) and
      (Length(LTrace.Passes) = 2) and LTrace.Passes[0].Accepted and
      (LTrace.Passes[0].ScoreAfter > LTrace.Passes[0].ScoreBefore) and
      (LTrace.Passes[1].Before = LTrace.Passes[0].After) and
      not LTrace.Passes[1].Accepted, 'Failed to converge from an improved graph');
  end
  else
  begin
    Check(LAfter.Reopened = 0, 'Confirmed path drifted');
  end;
  for LIndex := 1 to Length(AExpected) - 1 do
  begin
    Check((LBefore.Nodes[LIndex].Value = LAfter.Nodes[LIndex].Value) and
      (LBefore.Nodes[LIndex].Target = LAfter.Nodes[LIndex].Target) and
      (LAfter.Nodes[LIndex].Source = LAfter.Nodes[LIndex - 1].Target),
      'Unaffected later assignment changed');
  end;
  if AStopping <> nil then
  begin
    Check((Length(LSelected.Steps) = Length(AExpected)) and
      (Length(LSelected.Steps[0].Votes) = 10) and
      (LSelected.Steps[0].Effective = LAfter.Nodes[0].StopChance) and
      (AStopping.Trace.Steps[0].Effective = LBefore.Nodes[0].StopChance),
      'Reflected vote lineage or selected trace mismatch');
  end;
  LOptions.MaxBacktracks := 0;
  LAfter := ReflectThemis(AJudge, AGraph, nil, CPrompt, nil, LOptions,
    LBefore, AStopping, 1, LTrace, LSelected);
  Check((LAfter.Output = AExpected) and (Length(LTrace.Passes) = 1) and
    ((AOriginal = AExpected) or ((LTrace.Reason = krLimit) and
      (LAfter.Nodes[0].Target <> LBefore.Nodes[0].Target))),
    'One-pass budget or fresh edit identity failed');
end;

procedure CheckSuccessivePasses(const AJudge: TThemis; const AGraph: TThemisGraph;
  const AUnits: Integer);
var
  LBefore: TReplyGraph;
  LAfter: TReplyGraph;
  LOptions: TGenerationOptions;
  LTrace: TKatoptronTrace;
  LSelected: TStopTrace;
  LIndex: Integer;
  LOriginal: RawByteString;
  LExpected: RawByteString;
begin
  LOptions := DefaultGenerationOptions;
  LOptions.MaxRounds := 256;
  LOriginal := '';
  LExpected := '';
  for LIndex := 1 to AUnits do
  begin
    if LIndex > 1 then
    begin
      LOriginal := LOriginal + CPrompt;
      LExpected := LExpected + CPrompt;
    end;
    LOriginal := LOriginal + 'XpqC'#0#255'!';
    LExpected := LExpected + 'YpqC'#0#255'!';
  end;
  LBefore := Draft(AGraph, LOriginal);
  LAfter := ReflectThemis(AJudge, AGraph, nil, CPrompt, nil, LOptions,
    LBefore, nil, MaximumReflectionPasses, LTrace, LSelected);
  for LIndex := 0 to High(LTrace.Passes) do
  begin
    WriteLn('pass=', LIndex + 1, ' selected=', LTrace.Passes[LIndex].Selected,
      ' changed=', LTrace.Passes[LIndex].Changed,
      ' sites=', LTrace.Passes[LIndex].Sites, ' proposals=', LTrace.Passes[LIndex].Candidates);
  end;
  Check((LTrace.Reopened = AUnits) and (LAfter.Output = LExpected) and
    (Length(LTrace.Passes) >= 2) and LTrace.Passes[0].Accepted and
    (LTrace.Passes[0].After = LTrace.Passes[1].Before),
    'Failed to repair independent sites');
  if AUnits > LTrace.Passes[0].Selected then
  begin
    Check((Length(LTrace.Passes) >= 3) and LTrace.Passes[1].Accepted and
      (LTrace.Passes[0].After <> LAfter.Output),
      'Successive passes did not revisit unresolved sites');
  end;
end;

procedure Main;
var
  LPath: String;
  LJudge: TThemis;
  LGraph: TThemisGraph;
  LReader: TMemoryModelReader;
  LStopping: TThemisStopping;
begin
  Check((ParamCount = 1) and ForceDirectories(ParamStr(1)), 'Provide a new test folder');
  LPath := IncludeTrailingPathDelimiter(ParamStr(1)) + 'reflection.graph';
  LJudge := TThemis.Create;
  try
    FreezeJudge(LJudge);
    PrepareGraph(LJudge, LPath);
    LGraph := TThemisGraph.Open(LPath, LJudge.Identity);
    try
      CheckRepair(LJudge, LGraph, 'Xpq', 'Xpq', nil);
      CheckRepair(LJudge, LGraph, 'XpqC'#0#255'!', 'YpqC'#0#255'!', nil);
      CheckRepair(LJudge, LGraph, 'XpqD'#255#0'!', 'XpqD'#255#0'!', nil);
      CheckRepair(LJudge, LGraph, 'YpqD'#255#0'!', 'XpqD'#255#0'!', nil);
      CheckSuccessivePasses(LJudge, LGraph, 12);
      CheckSuccessivePasses(LJudge, LGraph, 17);
      LReader := TMemoryModelReader.Create('mirror', 'one',
        Train([CPrompt + 'YpqC'#0#255'!', CPrompt + 'XpqD'#255#0'!'], 1, 2));
      try
        LStopping := TThemisStopping.Create(LReader, DefaultGenerationOptions,
          DefaultStoppingPolicy);
        try
          CheckRepair(LJudge, LGraph, 'XpqC'#0#255'!', 'YpqC'#0#255'!', LStopping);
        finally
          LStopping.Free;
        end;
      finally
        LReader.Free;
      end;
    finally
      LGraph.Free;
    end;
  finally
    LJudge.Free;
  end;
  WriteLn('PASS Katoptron later evidence, binary preservation and bounded replay');
end;

begin
  Main;
end.
