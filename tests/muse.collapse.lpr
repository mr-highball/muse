(*
Copyright (c) 2026 mr-highball
SPDX-License-Identifier: LicenseRef-Muse-NC-1.0
Muse - noncommercial research and use with attribution.
Commercial use requires written permission. See LICENSE and NOTICE.md.
*)
program MuseCollapse;

{$mode delphi}
{$H+}

uses
  SysUtils,
  argo.store,
  muse.checks,
  muse.model,
  muse.learning,
  muse.evaluation,
  muse.internal.collapse,
  muse.generation,
  muse.training;

function Stage(const ARoot, AName: String; const AModel: TMuseIslands): TArgoStore;
var
  LError: String;
begin
  if not TArgoWriter.WriteModel(ARoot, 'crossing', AName, AModel, LError) then
  begin
    raise Exception.Create(LError);
  end;
  Result := TArgoStore.Create(ARoot, AName, 64);
  Check(Result.OpenStatus = rsReady, Result.LastError);
end;

function Layout(const ACues: RawByteString): TReplyGraph;
var
  LIndex: Integer;
begin
  Result := Default(TReplyGraph);
  SetLength(Result.Nodes, Length(ACues));
  for LIndex := 0 to High(Result.Nodes) do
  begin
    Result.Nodes[LIndex].Parent := -1;
    Result.Nodes[LIndex].Cue := ACues[LIndex + 1];
    Result.Nodes[LIndex].Open := True;
  end;
end;

procedure CheckCrossing(const ARoot: String);
var
  LStore: TArgoStore;
  LBase: TReplyGraph;
  LDawn: TReplyGraph;
  LOptionsError: String;
  LRetry: TReplyGraph;
  LOptions: TGenerationOptions;
begin
  { V = vehicle, G = gate and W = weather are test labels only. }
  LStore := Stage(ARoot, 'crossing', Train(['dVB', 'sVT', 'BGO', 'TGC', 'WR'], 1, 4));
  try
    LOptions := DefaultGenerationOptions;
    LBase := RefineGraph(LStore, 's', nil, LOptions, Layout('VGW'));
    Check((LBase.Output = 'TCR') and (LBase.Reason = grComplete), 'Initial crossing failed');
    LDawn := RefineGraph(LStore, 'd', nil, LOptions, LBase);
    Check((LDawn.Output = 'BOR') and (LDawn.Reason = grComplete), 'Dawn did not reach gate');
    Check((LDawn.Reopened = 2) and (LDawn.Rounds = 3), 'Expected two selective changes');
    Check((LDawn.Nodes[0].Given = 'd') and (LDawn.Nodes[1].Given = 'B'),
      'Conditional support chain missing');
    Check((LDawn.Nodes[2].Target = LBase.Nodes[2].Target) and
      (LDawn.Nodes[2].Value = LBase.Nodes[2].Value), 'Unrelated weather changed');
    Check((LBase.Output = 'TCR') and (LBase.Nodes[0].Value = 'T'), 'Mutated original');
    LRetry := RefineGraph(LStore, 's', nil, LOptions, LDawn);
    Check(LRetry.Output = LBase.Output, 'Failed to lift a temporary choice');

    LRetry := LDawn;
    LRetry.Nodes := Copy(LDawn.Nodes);
    LRetry.Nodes[0].Domain := ['T'];
    LRetry := RefineGraph(LStore, 'd', nil, LOptions, LRetry);
    Check((LRetry.Reason = grIncompatible) and not LRetry.HasCandidate,
      'Out-of-domain initial choice escaped validation');
    LOptions.Lookup.Probes := 0;
    LRetry := RefineGraph(LStore, 'd', nil, LOptions, LDawn);
    Check((LRetry.Reason = grBudget) and LRetry.HasCandidate and
      (LRetry.Diagnostics.Budget = gbLookup) and (LRetry.Output = LDawn.Output) and
      (LRetry.Nodes[0].Value + LRetry.Nodes[1].Value + LRetry.Nodes[2].Value = LRetry.Output)
      and (LRetry.Unresolved = 0), 'Failed pass overwrote a valid assignment');
    LOptions := DefaultGenerationOptions;
    LRetry := Layout('VGW');
    LRetry.Nodes[0].Domain := ['T'];
    LRetry := RefineGraph(LStore, 'd', nil, LOptions, LRetry);
    Check((LRetry.Reason = grComplete) and (LRetry.Nodes[0].Value = 'T'),
      'No backoff to a legal transition');
    LRetry := Layout('VGW');
    LRetry.Nodes[1].Domain := ['?'];
    LRetry := RefineGraph(LStore, 'd', nil, LOptions, LRetry);
    Check((LRetry.Reason = grContradiction) and not LRetry.HasCandidate and
      (LRetry.Unresolved = 3) and (LRetry.Uncertainty = 1), 'Invalid unresolved count');
    LRetry := RefineGraph(LStore, 'd', nil, LOptions, Layout('WGV'));
    Check(LRetry.Output = 'ROB', 'Backward influence depended on node order');

    LOptions.MaxRounds := 1;
    LRetry := RefineGraph(LStore, 'd', nil, LOptions, LBase);
    Check((LRetry.Reason = grBudget) and LRetry.HasCandidate and
      (LRetry.Output = 'BCR'), 'Expected first round only');
    WriteLn('crossing=', LBase.Output, ' -> ', LRetry.Output, ' -> ', LDawn.Output,
      ' rounds=', LDawn.Rounds);
    LOptions := DefaultGenerationOptions;
    LRetry := Generate(LStore, '?', nil, LOptions);
    Check((LRetry.Reason = grNoEvidence) and not LRetry.HasCandidate, 'Invented evidence');
    Check(LStore.FullValidation(LOptionsError) = rsReady, 'Generation changed the model');
  finally
    LStore.Free;
  end;
end;

procedure CheckContinuation(const ARoot: String);
var
  LStore: TArgoStore;
  LOptions: TGenerationOptions;
  LReply: TReplyGraph;
begin
  LStore := Stage(ARoot, 'binary', Train([#250#0#255], 1, 4));
  try
    LOptions := DefaultGenerationOptions;
    LReply := Generate(LStore, #250, nil, LOptions);
    Check((LReply.Output = #0#255) and (LReply.Reason = grComplete), 'Binary solve failed');
    Check((Length(LReply.Nodes) = 2) and (LReply.Nodes[1].Parent = 0), 'No parent link');
    LOptions.MaxBytes := 1;
    LReply := Generate(LStore, #250, nil, LOptions);
    Check((LReply.Reason = grBudget) and (LReply.Unresolved = 1) and
      (LReply.Output = #0) and (LReply.Nodes[0].Value = #0), 'Lost the valid prefix');
    Check((LReply.Nodes[1].Cue = #0) and (Length(LReply.Nodes[1].Domain) = 1) and
      (LReply.Nodes[1].Domain[0] = #255), 'Lost the open suffix domain');
  finally
    LStore.Free;
  end;
  LStore := Stage(ARoot, 'paths', Train(['Axyz', 'Axpq'], 3, 4));
  try
    LReply := Generate(LStore, 'A', nil, DefaultGenerationOptions);
    Check((LReply.Reason = grComplete) and ((LReply.Output = 'xyz') or
      (LReply.Output = 'xpq')), 'WFC spliced an unobserved path');
  finally
    LStore.Free;
  end;
end;

procedure CheckCycle(const ARoot: String);
var
  LStore: TArgoStore;
  LBase: TReplyGraph;
  LReply: TReplyGraph;
begin
  LStore := Stage(ARoot, 'cycle', Train(['OVT', 'CVB', 'BGO', 'TGC'], 1, 4));
  try
    LBase := Layout('VG');
    LBase.Nodes[0].Value := 'B';
    LBase.Nodes[1].Value := 'O';
    LReply := RefineGraph(LStore, '?', nil, DefaultGenerationOptions, LBase);
    Check((LReply.Reason = grRepeated) and LReply.HasCandidate, 'Feedback cycle escaped');
  finally
    LStore.Free;
  end;
end;

procedure CheckWideIsland(const ARoot: String);
const
  CPaths = 70;
var
  LModel: TMuseIslands;
  LIndex: Integer;
  LStore: TArgoStore;
  LReply: TReplyGraph;
begin
  SetLength(LModel, 1);
  LModel[0].Id := 1;
  SetLength(LModel[0].Spans, CPaths + 1);
  SetLength(LModel[0].Links, CPaths);
  LModel[0].Spans[CPaths] := '?';
  for LIndex := 0 to CPaths - 1 do
  begin
    LModel[0].Spans[LIndex] := IntToHex(LIndex, 4);
    LModel[0].Links[LIndex].Cue := '?';
    LModel[0].Links[LIndex].Target := 1;
    LModel[0].Links[LIndex].Value := LModel[0].Spans[LIndex];
    LModel[0].Links[LIndex].Support := 1;
    LModel[0].Links[LIndex].Conflict := CPaths - 1;
    LModel[0].Links[LIndex].Stops := 1;
  end;
  LStore := Stage(ARoot, 'wide', LModel);
  try
    LReply := Generate(LStore, '?', nil, DefaultGenerationOptions);
    Check((LReply.Reason = grComplete) and (Length(LReply.Output) = 4),
      'Failed to collapse a multi-piece island');
    Check((LStore.IslandCount = 1) and (Length(LReply.Nodes[0].Domain) = CPaths),
      'Solver pieces changed the learned domain');
    LIndex := StrToInt('$' + String(LReply.Output));
    Check((LIndex >= 0) and (LIndex < CPaths), 'Unexpected path after piece selection');
  finally
    LStore.Free;
  end;
end;

procedure CheckEmpty(const ARoot: String);
var
  LModel: TMuseIslands;
  LStore: TArgoStore;
  LReply: TReplyGraph;
begin
  { An explicit, zero-length stop alternative carries no sentinel byte. }
  SetLength(LModel, 1);
  LModel[0].Id := 1;
  LModel[0].Spans := ['Z'];
  SetLength(LModel[0].Links, 1);
  LModel[0].Links[0].Cue := 'Z';
  LModel[0].Links[0].Target := 1;
  LModel[0].Links[0].Support := 1;
  LModel[0].Links[0].Stops := 1;
  LStore := Stage(ARoot, 'empty', LModel);
  try
    LReply := Generate(LStore, 'Z', nil, DefaultGenerationOptions);
    Check((LReply.Output = '') and (LReply.Reason = grComplete) and LReply.HasCandidate,
      'Empty answer confused with no candidate');
  finally
    LStore.Free;
  end;
end;

procedure CheckFreePaths(const ARoot: String);
var
  LOptions: TGenerationOptions;
  LStore: TArgoStore;
  LModel: TMuseIslands;
  LReply: TReplyGraph;
  LFrom: Integer;
  LTo: Integer;
begin
  LOptions := DefaultGenerationOptions;
  LOptions.MaxBytes := 2;
  LStore := Stage(ARoot, 'deadend', Train(['AX12', 'AX12', 'AX12', 'AY1'], 1, 4));
  try
    LReply := Generate(LStore, 'A', nil, LOptions);
    Check((LReply.Output = 'Y1') and (LReply.Reason = grComplete) and
      (Length(LReply.Nodes[0].Domain) = 2), 'Preferred an unfinished local maximum');
    WriteLn('byte-bound completion=', LReply.Output);
  finally
    LStore.Free;
  end;

  LModel := Train(['AXQ', 'AXQ', 'AXQ', 'AYR', 'AYR'], 1, 4);
  Check(FindIsland(LModel, 'X', LFrom) and FindIsland(LModel, 'Q', LTo), 'Missing bridge');
  LStore := Stage(ARoot, 'masked', LModel);
  try
    LOptions.Mask.FromId := LModel[LFrom].Id;
    LOptions.Mask.ToId := LModel[LTo].Id;
    LReply := Generate(LStore, 'A', nil, LOptions);
    Check((LReply.Output = 'YR') and (LReply.Reason = grComplete),
      'Masked path did not yield to a finishable alternative');
    WriteLn('masked completion=', LReply.Output);
  finally
    LStore.Free;
  end;

  LOptions := DefaultGenerationOptions;
  LOptions.MaxBytes := 2;
  LStore := Stage(ARoot, 'progress', Train(['ABc1', 'ABd1'], 1, 4));
  try
    LReply := Generate(LStore, 'A', nil, LOptions);
    Check((LReply.Reason = grBudget) and (Length(LReply.Output) = 2) and
      (LReply.Nodes[0].Value + LReply.Nodes[1].Value = LReply.Output) and
      (LReply.Unresolved = 1) and LReply.Nodes[2].Open and
      (LReply.Diagnostics.Budget = gbBytes), 'Length penalty discarded valid progress');
    LOptions.MaxRounds := 1;
    LReply := Generate(LStore, 'A', nil, LOptions);
    Check((LReply.Reason = grBudget) and (LReply.Diagnostics.Budget = gbRounds) and
      (LReply.Output = 'B'), 'Round bound did not retain a partial path');
    Check((LReply.Nodes[1].Cue = 'B') and (Length(LReply.Nodes[1].Domain) = 2),
      'Round bound discarded an active domain');
  finally
    LStore.Free;
  end;
  LStore := Stage(ARoot, 'one', Train(['tY', 'tY', 'tY', 'tY', 'tY', 'ttX'], 1, 4));
  try
    LReply := Generate(LStore, 't', nil, LOptions);
    Check((LReply.Reason = grComplete) and (LReply.Output = 'Y') and
      (LReply.Rounds = 1) and (LReply.Unresolved = 0), 'Self-cue or one-round error');
    LReply := Generate(LStore, '?', nil, LOptions);
    Check((LReply.Reason = grNoEvidence) and not LReply.HasCandidate and
      (LReply.Uncertainty = 1), 'No evidence looked certain');
  finally
    LStore.Free;
  end;
  LOptions := DefaultGenerationOptions;
  LStore := Stage(ARoot, 'suffix', Train(['abdcX', 'abdcX', 'abdcY',
    'adbcY', 'adbcY', 'adbcX'], 4, 4));
  try
    LReply := Generate(LStore, 'abd', nil, LOptions);
    Check(LReply.Output = 'cX', 'Cross-node suffix lost the first topic');
    LReply := Generate(LStore, 'adb', nil, LOptions);
    Check(LReply.Output = 'cY', 'Cross-node suffix lost the second topic');
  finally
    LStore.Free;
  end;
  LStore := Stage(ARoot, 'free', Train(['dVBOR', 'sVTCR'], 1, 5));
  try
    LReply := Generate(LStore, 'sV', nil, LOptions);
    Check((LReply.Output = 'TCR') and (Length(LReply.Nodes) = 3), 'Free train failed');
    LReply := Generate(LStore, 'dV', nil, LOptions);
    Check((LReply.Output = 'BOR') and (Length(LReply.Nodes) = 3), 'Free boat failed');
    WriteLn('free crossing=', LReply.Output);
  finally
    LStore.Free;
  end;
end;

procedure CheckMass;
var
  LItems: TPredictions;
  LIndex: Integer;
  LPick: Integer;
  LTail: Integer;
  LSize: Integer;
begin
  for LSize in [41, 50] do
  begin
    SetLength(LItems, LSize * 100);
    for LIndex := 0 to High(LItems) do
    begin
      LItems[LIndex].Probability := 1 / Length(LItems);
      LItems[LIndex].Link.Value := '0123456789abcdef';
    end;
    LTail := 0;
    for LIndex := 0 to 999 do
    begin
      Check(CollapseExtent(LItems, 16, LIndex, 0, LPick) = csResolved,
        'Wide weighted sample failed');
      Inc(LTail, Ord(LPick >= 4096));
    end;
    Check(Abs(LTail - 1000 * (Length(LItems) - 4096) / Length(LItems)) < 4,
      'Partition tail weight distorted');
    WriteLn('wide=', Length(LItems), ' tail=', LTail, '/1000');
  end;
end;

var
  LRoot: String;
begin
  LRoot := ParamStr(1);
  if LRoot = '' then
  begin
    LRoot := 'build/m09/fixture-' + UIntToStr(GetTickCount64);
  end;
  CheckCrossing(LRoot);
  CheckFreePaths(LRoot);
  CheckMass;
  CheckContinuation(LRoot);
  CheckCycle(LRoot);
  CheckEmpty(LRoot);
  CheckWideIsland(LRoot);
  WriteLn('PASS iterative WFC collapse');
end.
