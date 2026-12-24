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
  {$IFDEF UNIX}
  cthreads,
  {$ENDIF}
  Math,
  SysUtils,
  argo.store,
  muse.checks,
  muse.model,
  muse.learning,
  muse.evaluation,
  muse.internal.collapse,
  muse.generation,
  muse.training;

type
  TMemoryReader = class(TMuseReader)
  private
    FModelId: String;
    FRevision: String;
    FIslands: TMuseIslands;
    FMaxSpan: Integer;
  public
    constructor Create(const AModelId, ARevision: String;
      const AIslands: TMuseIslands; const AMaxSpan: Integer = 16);
    function ModelId: String; override;
    function Revision: String; override;
    function MaxSpan: Integer; override;
    function FindSpan(const ASpan: RawByteString;
      out AId: Cardinal): TReadStatus; override;
    function ReadIsland(const AId: Cardinal;
      out AIsland: TMuseIsland): TReadStatus; override;
  end;

constructor TMemoryReader.Create(const AModelId, ARevision: String;
  const AIslands: TMuseIslands; const AMaxSpan: Integer);
begin
  inherited Create;
  FModelId := AModelId;
  FRevision := ARevision;
  FIslands := Copy(AIslands);
  FMaxSpan := AMaxSpan;
end;

function TMemoryReader.ModelId: String;
begin
  Result := FModelId;
end;

function TMemoryReader.Revision: String;
begin
  Result := FRevision;
end;

function TMemoryReader.MaxSpan: Integer;
begin
  Result := FMaxSpan;
end;

function TMemoryReader.FindSpan(const ASpan: RawByteString;
  out AId: Cardinal): TReadStatus;
var
  LIsland: TMuseIsland;
  LSpan: RawByteString;
begin
  AId := 0;
  for LIsland in FIslands do
  begin
    for LSpan in LIsland.Spans do
    begin
      if LSpan = ASpan then
      begin
        AId := LIsland.Id;
        Exit(rsReady);
      end;
    end;
  end;
  Result := rsMissing;
end;

function TMemoryReader.ReadIsland(const AId: Cardinal;
  out AIsland: TMuseIsland): TReadStatus;
var
  LIsland: TMuseIsland;
begin
  AIsland := Default(TMuseIsland);
  for LIsland in FIslands do
  begin
    if LIsland.Id = AId then
    begin
      AIsland := LIsland;
      Exit(rsReady);
    end;
  end;
  Result := rsMissing;
end;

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

procedure CheckLattice;
var
  LStates: TPathStates;
  LLeaf: Integer;
  LStart: QWord;
  I: Integer;
begin
  SetLength(LStates, 3);
  LStates[0].Parent := -1;
  LStates[0].Source := 1;
  LStates[0].Target := 2;
  LStates[0].Weight := 1;
  LStates[1].Layer := 1;
  LStates[1].FollowsValue := True;
  LStates[1].Source := 3;
  LStates[1].Target := 4;
  LStates[1].Weight := 0.99;
  LStates[1].Terminal := True;
  LStates[2] := LStates[1];
  LStates[2].Source := 2;
  LStates[2].Weight := 0.01;
  Check((CollapsePaths(LStates, 42, 0, LLeaf) = csResolved) and (LLeaf = 2),
    'Island lane allowed a repeated value to change owner');
  LStates[2].Terminal := False;
  Check(CollapsePaths(LStates, 42, 32, LLeaf) = csContradiction,
    'Boundary lane allowed padding after a live prefix');
  LStates[1].FollowsValue := False;
  Check((CollapsePaths(LStates, 42, 0, LLeaf) = csResolved) and (LLeaf = 1),
    'A wider cue could not cross the previous ownership boundary');

  { Non-BFS (DFS-ordered) valid tree where the deepest layer precedes a
    shallower sibling leaf at the end of the array. }
  LStates := nil;
  SetLength(LStates, 4);
  LStates[0].Parent := -1;
  LStates[0].Layer := 0;
  LStates[0].Source := 1;
  LStates[0].Target := 2;
  LStates[0].Weight := 1.0;
  LStates[1].Parent := 0;
  LStates[1].Layer := 1;
  LStates[1].Source := 2;
  LStates[1].Target := 3;
  LStates[1].FollowsValue := True;
  LStates[1].Weight := 1.0;
  LStates[2].Parent := 1;
  LStates[2].Layer := 2;
  LStates[2].Source := 3;
  LStates[2].Target := 4;
  LStates[2].FollowsValue := True;
  LStates[2].Weight := 1.0;
  LStates[2].Terminal := True;
  LStates[3].Parent := 0;
  LStates[3].Layer := 1;
  LStates[3].Source := 2;
  LStates[3].Target := 5;
  LStates[3].FollowsValue := True;
  LStates[3].Weight := 1.0;
  LStates[3].Terminal := False;
  Check((CollapsePaths(LStates, 42, 32, LLeaf) = csResolved) and (LLeaf = 2),
    'DFS-ordered tree failed to resolve its deep leaf');
  LStates[2].Terminal := False;
  LStates[3].Terminal := True;
  Check((CollapsePaths(LStates, 42, 32, LLeaf) = csResolved) and (LLeaf = 3),
    'DFS-ordered tree failed to resolve its shallow trailing leaf');

  LStates := nil;
  SetLength(LStates, 511);
  for I := 0 to High(LStates) do
  begin
    LStates[I].Parent := (I + 1) div 2 - 1;
    if I > 0 then
    begin
      LStates[I].Layer := LStates[LStates[I].Parent].Layer + 1;
      LStates[I].Source := LStates[LStates[I].Parent].Target;
      LStates[I].FollowsValue := True;
    end;
    LStates[I].Target := 1 + (I mod 97);
    LStates[I].Weight := 0.5;
    LStates[I].Terminal := I >= 255;
  end;
  LStart := GetTickCount64;
  Check((CollapsePaths(LStates, 42, 32, LLeaf) = csResolved) and (LLeaf >= 255),
    'Full binary lattice failed');
  WriteLn('wfc states=511 layers=9 owners=97 elapsed-ms=', GetTickCount64 - LStart);
end;

procedure CheckBinding(const ARoot: String);
var
  LModel: TMuseIslands;
  LIndex: Integer;
  LPosition: Integer;
  LStore: TArgoStore;
  LGraph: TReplyGraph;
  LReply: TReplyGraph;
begin
  LModel := Train(['APX', 'BPY'], 1, 0);
  for LIndex := 0 to 3 do
  begin
    Check(FindIsland(LModel, Copy('AXBY', LIndex + 1, 1), LPosition),
      'Missing spatial fixture point');
    LModel[LPosition].Position.X := 0;
    LModel[LPosition].Position.Y := 0;
    LModel[LPosition].Position.Z := (LIndex div 2) * 1000000;
  end;
  LStore := Stage(ARoot, 'anchor', LModel);
  try
    Check(Generate(LStore, 'AP', nil, DefaultGenerationOptions).Output = 'X',
      'Stored Z position did not bias free generation toward X');
    Check(Generate(LStore, 'BP', nil, DefaultGenerationOptions).Output = 'Y',
      'Stored Z position did not bias free generation toward Y');
  finally
    LStore.Free;
  end;
  LStore := Stage(ARoot, 'open-parent', Train(['ABC'], 1, 0));
  try
    LGraph := Layout('A?');
    LGraph.Nodes[1].Parent := 0;
    LReply := RefineGraph(LStore, 'A', nil, DefaultGenerationOptions, LGraph);
    Check((LReply.Reason = grComplete) and (LReply.Output = 'BC') and
      (LReply.Nodes[1].Cue = LReply.Nodes[0].Value),
      'Open parent and child failed to establish a consistent binding');
  finally
    LStore.Free;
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

procedure CheckRankingParity(const ARoot: String);
var
  LCandidates: TMuseSpans;
  LExamples: TMuseSpans;
  LModel: TMuseIslands;
  LOptions: TGenerationOptions;
  LRanking: TRanking;
  LReply: TReplyGraph;
  LStore: TArgoStore;
begin
  LExamples := ['xABz', 'xABz', 'xABz', 'xAC', 'yAB', 'yAB', 'yAB',
    'yAB', 'yAB', 'yAB', 'yAB', 'yAB', 'yAB', 'uAD', 'uAD', 'uAD',
    'uAD', 'uAD', 'uAD', 'uAD', 'uAD', 'uAD', 'uAD', 'vAE', 'vAE',
    'vAE', 'vAE', 'vAE', 'vAE', 'vAE', 'vAE', 'vAE', 'vAE', 'wAF',
    'wAF', 'wAF', 'wAF', 'wAF', 'wAF', 'wAF', 'wAF', 'wAF', 'wAF'];
  LModel := Train(LExamples, 1, 1);
  LCandidates := ['B', 'C', 'Bz'];
  LRanking := RankCandidates(LModel, 'xA', nil, LCandidates);
  LStore := Stage(ARoot, 'empty-stop-parity', LModel);
  try
    LReply := Generate(LStore, 'xA', nil, DefaultGenerationOptions);
    Check((LRanking.Winner = 1) and LReply.HasCandidate and
      (LReply.Output = LCandidates[LRanking.Winner]) and
      (LReply.Reason = grComplete) and
      not LReply.Diagnostics.SearchLimited,
      'Free generation disagreed with complete-candidate empty-stop scoring');
  finally
    LStore.Free;
  end;

  LModel := Train(['a1XP', '12XPQ'], 3, 4);
  LStore := Stage(ARoot, 'byte-tier', LModel);
  try
    LOptions := DefaultGenerationOptions;
    LOptions.MaxBytes := 1;
    LReply := Generate(LStore, 'a12X', nil, LOptions);
    Check(LReply.HasCandidate and (LReply.Output = 'P') and
      (LReply.Reason = grBudget) and
      (LReply.Diagnostics.Budget = gbBytes),
      'Byte limit backed off to an overridden completion tier');
    LOptions.MaxBytes := 0;
    LReply := Generate(LStore, 'a12XP', nil, LOptions);
    Check(not LReply.HasCandidate and (LReply.Reason = grBudget) and
      (LReply.Diagnostics.Budget = gbBytes),
      'Zero-byte limit fabricated an unsupported empty completion');
  finally
    LStore.Free;
  end;
end;

procedure CheckSearchLimits(const ARoot: String);
var
  LFrom: Integer;
  LModel: TMuseIslands;
  LOptions: TGenerationOptions;
  LReply: TReplyGraph;
  LStore: TArgoStore;
  LTo: Integer;
begin
  LStore := Stage(ARoot, 'round-limit', Train(['AZ', 'AX1', 'AX1',
    'AX1', 'AY2', 'AY2', 'AY2', 'AY2', 'AY2'], 1, 4));
  try
    LOptions := DefaultGenerationOptions;
    LOptions.MaxRounds := 1;
    LReply := Generate(LStore, 'A', nil, LOptions);
    Check(LReply.HasCandidate and (LReply.Output = 'Z') and
      LReply.Diagnostics.SearchLimited and
      (LReply.Diagnostics.Budget = gbRounds),
      'Round-limited complete reply hid its search truncation');
  finally
    LStore.Free;
  end;

  LModel := Train(['AZ', 'AX1', 'AX1', 'AX1', 'AX1', 'AY2', 'AY2',
    'AY2', 'AY2'], 1, 4);
  Check(FindIsland(LModel, 'X', LFrom) and FindIsland(LModel, '1', LTo),
    'Backtrack fixture bridge is missing');
  LStore := Stage(ARoot, 'backtrack-limit', LModel);
  try
    LOptions := DefaultGenerationOptions;
    LOptions.MaxBacktracks := 0;
    LOptions.Mask.FromId := LModel[LFrom].Id;
    LOptions.Mask.ToId := LModel[LTo].Id;
    LReply := Generate(LStore, 'A', nil, LOptions);
    Check(LReply.HasCandidate and LReply.Diagnostics.SearchLimited and
      (LReply.Diagnostics.Budget = gbBacktracks),
      'Backtrack-limited reply hid its search truncation');
  finally
    LStore.Free;
  end;
end;

procedure CheckWideWinner(const ARoot: String);
const
  CChoices = 600;
var
  LIndex: Integer;
  LModel: TMuseIslands;
  LOptions: TGenerationOptions;
  LReply: TReplyGraph;
  LSeed: Integer;
  LStore: TArgoStore;
begin
  SetLength(LModel, 1);
  LModel[0].Id := 1;
  SetLength(LModel[0].Spans, CChoices + 1);
  SetLength(LModel[0].Links, CChoices);
  LModel[0].Spans[CChoices] := '?';
  for LIndex := 0 to CChoices - 1 do
  begin
    LModel[0].Spans[LIndex] := Format('%.4d', [LIndex]);
    LModel[0].Links[LIndex].Cue := '?';
    LModel[0].Links[LIndex].Target := 1;
    LModel[0].Links[LIndex].Value := LModel[0].Spans[LIndex];
    LModel[0].Links[LIndex].Conflict := 1098;
    LModel[0].Links[LIndex].Support := 1;
    LModel[0].Links[LIndex].Stops := 1;
  end;
  LModel[0].Links[0].Support := 500;
  LModel[0].Links[0].Conflict := 599;
  LModel[0].Links[0].Stops := 500;
  LStore := Stage(ARoot, 'wide-winner', LModel);
  try
    LOptions := DefaultGenerationOptions;
    for LSeed := 1 to 50 do
    begin
      LOptions.Seed := LSeed;
      LReply := Generate(LStore, '?', nil, LOptions);
      Check(LReply.HasCandidate and (LReply.Output = '0000'),
        'Wide proposal sampled a suboptimal alternative');
    end;
  finally
    LStore.Free;
  end;
end;

procedure CheckTieFairness(const ARoot: String);
var
  LCounts: array[0..3] of Integer;
  LOptions: TGenerationOptions;
  LReply: TReplyGraph;
  LSeed: Integer;
  LStore: TArgoStore;
begin
  FillChar(LCounts, SizeOf(LCounts), 0);
  LStore := Stage(ARoot, 'tie-depth', Train(['Axy', 'Axz', 'Aw', 'Av'],
    1, 1));
  try
    LOptions := DefaultGenerationOptions;
    for LSeed := 0 to 999 do
    begin
      LOptions.Seed := LSeed;
      LReply := Generate(LStore, 'A', nil, LOptions);
      if LReply.Output = 'xy' then
      begin
        Inc(LCounts[0]);
      end
      else if LReply.Output = 'xz' then
      begin
        Inc(LCounts[1]);
      end
      else if LReply.Output = 'w' then
      begin
        Inc(LCounts[2]);
      end
      else if LReply.Output = 'v' then
      begin
        Inc(LCounts[3]);
      end
      else
      begin
        Check(False, 'Tied path fixture produced an unknown output');
      end;
    end;
    for LSeed := 0 to High(LCounts) do
    begin
      Check((LCounts[LSeed] > 150) and (LCounts[LSeed] < 350),
        'Equal path did not receive a fair seeded share');
    end;
  finally
    LStore.Free;
  end;
end;

procedure CheckRefineParity(const ARoot: String);
var
  LCandidates: TMuseSpans;
  LGraph: TReplyGraph;
  LModel: TMuseIslands;
  LRanking: TRanking;
  LReply: TReplyGraph;
  LStore: TArgoStore;
begin
  LModel := Train(['AB', 'AB', 'ABC', 'ABC', 'AD', 'AD', 'AD'], 2, 4);
  LCandidates := ['B', 'BC', 'D'];
  LRanking := RankCandidates(LModel, 'A', nil, LCandidates);
  LStore := Stage(ARoot, 'refine-parity', LModel);
  try
    LReply := Generate(LStore, 'A', nil, DefaultGenerationOptions);
    LGraph := RefineGraph(LStore, 'A', nil, DefaultGenerationOptions,
      Layout('A'));
    Check((LRanking.Winner = 2) and (LReply.Output = 'D') and
      (LGraph.Output = 'D'),
      'Terminal refinement disagreed with ranking and free generation');
    LGraph := Layout('A');
    LGraph.Uncertainty := NaN;
    LGraph := RefineGraph(LStore, 'A', nil, DefaultGenerationOptions,
      LGraph);
    Check(not LGraph.HasCandidate and (LGraph.Reason = grIncompatible) and
      not IsNan(LGraph.Uncertainty) and not IsInfinite(LGraph.Uncertainty),
      'Refinement propagated a non-finite input uncertainty');
  finally
    LStore.Free;
  end;
end;

procedure CheckByteParity(const ARoot: String);
var
  LGraph: TReplyGraph;
  LOptions: TGenerationOptions;
  LReply: TReplyGraph;
  LStore: TArgoStore;
begin
  LStore := Stage(ARoot, 'byte-parity-strong',
    Train(['A', 'AX', 'AX', 'AX'], 2, 0));
  try
    LOptions := DefaultGenerationOptions;
    LOptions.MaxBytes := 0;
    LReply := Generate(LStore, 'A', nil, LOptions);
    LGraph := RefineGraph(LStore, 'A', nil, LOptions, Layout('A'));
    Check(LReply.HasCandidate and (LReply.Reason = grComplete) and
      (LReply.Output = '') and (LReply.Diagnostics.Budget = gbBytes) and
      LReply.Diagnostics.SearchLimited,
      'Generate lost gbBytes search-limit diagnostic at MaxBytes=0');
    Check(LGraph.HasCandidate and (LGraph.Reason = grComplete) and
      (LGraph.Output = '') and (LGraph.Diagnostics.Budget = gbBytes) and
      LGraph.Diagnostics.SearchLimited,
      'RefineGraph disagreed with Generate on gbBytes at MaxBytes=0');
    LOptions.MaxBytes := 1;
    LReply := Generate(LStore, 'A', nil, LOptions);
    LGraph := RefineGraph(LStore, 'A', nil, LOptions, Layout('A'));
    Check(LReply.HasCandidate and (LReply.Reason = grComplete) and
      (LReply.Output = 'X') and (LReply.Diagnostics.Budget = gbNone) and
      not LReply.Diagnostics.SearchLimited,
      'Generate reported spurious byte limit at MaxBytes=1');
    Check(LGraph.HasCandidate and (LGraph.Reason = grComplete) and
      (LGraph.Output = 'X') and (LGraph.Diagnostics.Budget = gbNone) and
      not LGraph.Diagnostics.SearchLimited,
      'RefineGraph reported spurious byte limit at MaxBytes=1');
  finally
    LStore.Free;
  end;

  LStore := Stage(ARoot, 'byte-parity-weak',
    Train(['A', 'A', 'A', 'AX'], 2, 0));
  try
    LOptions := DefaultGenerationOptions;
    LOptions.MaxBytes := 0;
    LReply := Generate(LStore, 'A', nil, LOptions);
    LGraph := RefineGraph(LStore, 'A', nil, LOptions, Layout('A'));
    Check(LReply.HasCandidate and (LReply.Reason = grComplete) and
      (LReply.Output = '') and (LReply.Diagnostics.Budget = gbNone) and
      not LReply.Diagnostics.SearchLimited,
      'Generate flagged weaker over-budget option as search-limited');
    Check(LGraph.HasCandidate and (LGraph.Reason = grComplete) and
      (LGraph.Output = '') and (LGraph.Diagnostics.Budget = gbNone) and
      not LGraph.Diagnostics.SearchLimited,
      'RefineGraph flagged weaker over-budget option as search-limited');
  finally
    LStore.Free;
  end;

  LStore := Stage(ARoot, 'byte-parity-multistep',
    Train(['AZ', 'AX12', 'AX12', 'AX12'], 1, 4));
  try
    LOptions := DefaultGenerationOptions;
    LOptions.MaxBytes := 2;
    LReply := Generate(LStore, 'A', nil, LOptions);
    Check(LReply.HasCandidate and (LReply.Output = 'Z') and
      (LReply.Reason = grComplete) and (LReply.Diagnostics.Budget = gbBytes) and
      LReply.Diagnostics.SearchLimited,
      'Multi-step byte-limited completion erased gbBytes');
    LOptions.MaxBytes := 256;
    LReply := Generate(LStore, 'A', nil, LOptions);
    Check(LReply.HasCandidate and (LReply.Output = 'X12') and
      (LReply.Reason = grComplete) and (LReply.Diagnostics.Budget = gbNone) and
      not LReply.Diagnostics.SearchLimited,
      'Unconstrained multi-step completion reported spurious limit');
  finally
    LStore.Free;
  end;
end;

procedure AddSyntheticLink(var AIsland: TMuseIsland; const ATarget: Cardinal;
  const AValue: RawByteString; const ASupport, AConflict, AStops: Integer;
  const AGiven: RawByteString = ''; const AMaxDistance: Integer = 0;
  const AExactDistance: Boolean = False);
var
  LLink: TIslandLink;
begin
  LLink := Default(TIslandLink);
  LLink.Cue := AIsland.Spans[0];
  LLink.Target := ATarget;
  LLink.Value := AValue;
  LLink.Given := AGiven;
  LLink.MaxDistance := AMaxDistance;
  LLink.ExactDistance := AExactDistance;
  LLink.Support := ASupport;
  LLink.Conflict := AConflict;
  LLink.Stops := AStops;
  SetLength(AIsland.Links, Length(AIsland.Links) + 1);
  AIsland.Links[High(AIsland.Links)] := LLink;
end;

procedure CheckOwnerFallback;
const
  CSpans = 'AYXZ123';
var
  LIndex: Integer;
  LModel: TMuseIslands;
  LReader: TMemoryReader;
  LReply: TReplyGraph;
begin
  { External custom reader with a stronger infeasible owner link (A->X targets
    Y's island) alongside a legal fallback (A->Y->2). }
  SetLength(LModel, 5);
  for LIndex := 0 to 4 do
  begin
    LModel[LIndex].Id := Cardinal(LIndex + 1);
    LModel[LIndex].Spans := [Copy('AYX12', LIndex + 1, 1)];
  end;
  AddSyntheticLink(LModel[0], 2, 'X', 8, 2, 0);
  AddSyntheticLink(LModel[0], 2, 'Y', 2, 8, 0);
  AddSyntheticLink(LModel[1], 5, '2', 2, 0, 2);
  AddSyntheticLink(LModel[2], 4, '1', 8, 0, 8);
  LReader := TMemoryReader.Create('synthetic', 'v1', LModel);
  try
    LReply := Generate(LReader, 'A', nil, DefaultGenerationOptions);
    Check(LReply.HasCandidate and (LReply.Reason = grComplete) and
      (LReply.Output = 'Y2'),
      'Infeasible stronger owner branch downgraded legal fallback to contradiction');
  finally
    LReader.Free;
  end;

  { Two legal fallbacks plus one stronger infeasible branch: strongest legal
    fallback (Y2) must win. }
  LModel := nil;
  SetLength(LModel, Length(CSpans));
  for LIndex := 0 to High(LModel) do
  begin
    LModel[LIndex].Id := Cardinal(LIndex + 1);
    LModel[LIndex].Spans := [Copy(CSpans, LIndex + 1, 1)];
  end;
  AddSyntheticLink(LModel[0], 2, 'X', 6, 4, 0);
  AddSyntheticLink(LModel[0], 2, 'Y', 3, 7, 0);
  AddSyntheticLink(LModel[0], 4, 'Z', 1, 9, 0);
  AddSyntheticLink(LModel[1], 6, '2', 3, 0, 3);
  AddSyntheticLink(LModel[2], 5, '1', 6, 0, 6);
  AddSyntheticLink(LModel[3], 7, '3', 1, 0, 1);
  LReader := TMemoryReader.Create('synthetic', 'v2', LModel);
  try
    LReply := Generate(LReader, 'A', nil, DefaultGenerationOptions);
    Check(LReply.HasCandidate and (LReply.Reason = grComplete) and
      (LReply.Output = 'Y2'),
      'Infeasible branch prevented strongest legal fallback from winning');
  finally
    LReader.Free;
  end;

  { Only an infeasible owner branch exists: must still report contradiction. }
  LModel := nil;
  SetLength(LModel, 4);
  for LIndex := 0 to 3 do
  begin
    LModel[LIndex].Id := Cardinal(LIndex + 1);
    LModel[LIndex].Spans := [Copy('AYX1', LIndex + 1, 1)];
  end;
  AddSyntheticLink(LModel[0], 2, 'X', 10, 0, 0);
  AddSyntheticLink(LModel[2], 4, '1', 10, 0, 10);
  LReader := TMemoryReader.Create('synthetic', 'v3', LModel);
  try
    LReply := Generate(LReader, 'A', nil, DefaultGenerationOptions);
    Check(LReply.HasCandidate and (LReply.Reason = grContradiction) and
      (LReply.Output = 'X'),
      'Unresolvable owner mismatch failed to report contradiction');
  finally
    LReader.Free;
  end;
end;

procedure CheckExactDistanceOverlap;
var
  LModel: TMuseIslands;
  LRanking: TRanking;
  LReader: TMemoryReader;
  LReply: TReplyGraph;
begin
  SetLength(LModel, 3);
  LModel[0].Id := 1;
  LModel[0].Spans := ['P'];
  LModel[1].Id := 2;
  LModel[1].Spans := ['Y'];
  LModel[2].Id := 3;
  LModel[2].Spans := ['X'];
  AddSyntheticLink(LModel[0], 2, 'Y', 10, 10, 10);
  AddSyntheticLink(LModel[0], 3, 'X', 1, 19, 1);
  { Given='AP' at MaxDistance=1 overlaps cue 'P' and must never activate. }
  AddSyntheticLink(LModel[0], 3, 'X', 100, 0, 100, 'AP', 1, True);
  { Given='BA' at MaxDistance=2 precedes cue 'P' cleanly in 'BAP'. }
  AddSyntheticLink(LModel[0], 3, 'X', 100, 0, 100, 'BA', 2, True);
  LRanking := RankCandidates(LModel, 'AP', nil, ['Y', 'X']);
  Check(LRanking.Winner = 0,
    'ExactDistance self-cue overlap activated in RankCandidates');
  LRanking := RankCandidates(LModel, 'BAP', nil, ['Y', 'X']);
  Check(LRanking.Winner = 1,
    'Valid ExactDistance non-overlap failed in RankCandidates');
  LReader := TMemoryReader.Create('exact', 'v1', LModel);
  try
    LReply := Generate(LReader, 'AP', nil, DefaultGenerationOptions);
    Check(LReply.HasCandidate and (LReply.Reason = grComplete) and
      (LReply.Output = 'Y') and (LReply.Nodes[0].Given = ''),
      'ExactDistance self-cue overlap activated in Generate');
    LReply := Generate(LReader, 'BAP', nil, DefaultGenerationOptions);
    Check(LReply.HasCandidate and (LReply.Reason = grComplete) and
      (LReply.Output = 'X') and (LReply.Nodes[0].Given = 'BA'),
      'Valid ExactDistance non-overlap failed in Generate');
  finally
    LReader.Free;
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
  CheckLattice;
  CheckBinding(LRoot);
  CheckCrossing(LRoot);
  CheckFreePaths(LRoot);
  CheckRankingParity(LRoot);
  CheckSearchLimits(LRoot);
  CheckWideWinner(LRoot);
  CheckTieFairness(LRoot);
  CheckRefineParity(LRoot);
  CheckByteParity(LRoot);
  CheckOwnerFallback;
  CheckExactDistanceOverlap;
  CheckMass;
  CheckContinuation(LRoot);
  CheckCycle(LRoot);
  CheckEmpty(LRoot);
  CheckWideIsland(LRoot);
  WriteLn('PASS iterative WFC collapse');
end.
