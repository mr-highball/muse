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
    Check((LRetry.Reason = grContradiction) and LRetry.HasCandidate and
      (LRetry.Output = LDawn.Output), 'Failed pass overwrote last good output');
    LRetry := RefineGraph(LStore, 'd', nil, LOptions, Layout('WGV'));
    Check(LRetry.Output = 'ROB', 'Backward influence depended on node order');

    LOptions.MaxRounds := 1;
    LRetry := RefineGraph(LStore, 'd', nil, LOptions, LBase);
    Check((LRetry.Reason = grBudget) and LRetry.HasCandidate and
      (LRetry.Output = 'BCR'), 'Expected first round only');
    LOptions := DefaultGenerationOptions;
    LRetry := Generate(LStore, '?', nil, LOptions);
    Check((LRetry.Reason = grNoEvidence) and not LRetry.HasCandidate, 'Invented evidence');
    Check(LStore.FullValidation(LOptionsError) = rsReady, 'Generation changed the model');
    WriteLn('crossing=', LBase.Output, ' -> BCR -> ', LDawn.Output, ' rounds=', LDawn.Rounds);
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

var
  LRoot: String;
begin
  LRoot := 'build/m09/fixture-' + UIntToStr(GetTickCount64);
  CheckCrossing(LRoot);
  CheckContinuation(LRoot);
  CheckCycle(LRoot);
  CheckEmpty(LRoot);
  CheckWideIsland(LRoot);
  WriteLn('PASS iterative WFC collapse');
end.
