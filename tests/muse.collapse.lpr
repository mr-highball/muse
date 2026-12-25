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
  Classes,
  Math,
  SysUtils,
  argo.store,
  muse.checks,
  muse.model,
  muse.learning,
  muse.clouds,
  muse.lookup,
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

procedure CheckCloudLattice;
var
  LClouds: TCloudStateArray;
  LHighWins: Integer;
  LInitial: TCloudStateArray;
  LLeaf: Integer;
  LPathAWins: Integer;
  LSeed: Cardinal;
  LStates: TPathStates;
  LSwappedWins: Integer;
begin
  { Hold proposals, owners, endings and seed identical; only the WFC 4th
    (cloud transition) lane varies. }
  SetLength(LStates, 4);
  LStates[0].Parent := -1;
  LStates[0].Layer := 0;
  LStates[0].Source := 1;
  LStates[0].Target := 2;
  LStates[0].Weight := 0.5;
  SetLength(LStates[0].CloudTransitions, 1);
  LStates[0].CloudTransitions[0].PrevState := 1;
  LStates[0].CloudTransitions[0].NextState := 2;
  LStates[0].CloudTransitions[0].Weight := 1000000;

  LStates[1].Parent := -1;
  LStates[1].Layer := 0;
  LStates[1].Source := 1;
  LStates[1].Target := 3;
  LStates[1].Weight := 0.5;
  SetLength(LStates[1].CloudTransitions, 1);
  LStates[1].CloudTransitions[0].PrevState := 1;
  LStates[1].CloudTransitions[0].NextState := 4;
  LStates[1].CloudTransitions[0].Weight := 1000000;

  LStates[2].Parent := 0;
  LStates[2].Layer := 1;
  LStates[2].Source := 2;
  LStates[2].Target := 4;
  LStates[2].FollowsValue := True;
  LStates[2].Weight := 0.5;
  LStates[2].Terminal := True;
  SetLength(LStates[2].CloudTransitions, 1);
  LStates[2].CloudTransitions[0].PrevState := 9;
  LStates[2].CloudTransitions[0].NextState := 3;
  LStates[2].CloudTransitions[0].Weight := 1000000;

  LStates[3].Parent := 1;
  LStates[3].Layer := 1;
  LStates[3].Source := 3;
  LStates[3].Target := 5;
  LStates[3].FollowsValue := True;
  LStates[3].Weight := 0.5;
  LStates[3].Terminal := True;
  SetLength(LStates[3].CloudTransitions, 1);
  LStates[3].CloudTransitions[0].PrevState := 4;
  LStates[3].CloudTransitions[0].NextState := 5;
  LStates[3].CloudTransitions[0].Weight := 1000000;

  LInitial := [1];
  { Path A's 2->3 cloud link is disabled (mismatch 9->3): WFC 4th lane alone
    must eliminate Path A and select Path B with cloud states [4, 5]. }
  Check((CollapsePaths(LStates, LInitial, 42, 32, LLeaf, LClouds) = csResolved) and
    (LLeaf = 3) and (Length(LClouds) = 2) and (LClouds[0] = 4) and
    (LClouds[1] = 5),
    'WFC cloud lane failed to eliminate broken hard cloud path A');

  { Restore 2->3 and disable Path B's 4->5: same seed now selects Path A. }
  LStates[2].CloudTransitions[0].PrevState := 2;
  LStates[3].CloudTransitions[0].PrevState := 9;
  Check((CollapsePaths(LStates, LInitial, 42, 32, LLeaf, LClouds) = csResolved) and
    (LLeaf = 2) and (Length(LClouds) = 2) and (LClouds[0] = 2) and
    (LClouds[1] = 3),
    'WFC cloud lane failed to flip feasibility when cloud link restored');

  { Disable both hard transitions: WFC must report contradiction. }
  LStates[2].CloudTransitions[0].PrevState := 9;
  Check(CollapsePaths(LStates, LInitial, 42, 32, LLeaf, LClouds) = csContradiction,
    'WFC cloud lane resolved despite all cloud transitions broken');

  { Soft cloud preference: both paths retain uncovered (0->0) fallback while
    Path A adds strong (1->2)->(2->3) cloud transitions. Path A dominates
    across seeds while Path B remains feasible when Path A is non-terminal. }
  LInitial := [0, 1];
  SetLength(LStates[0].CloudTransitions, 2);
  LStates[0].CloudTransitions[0].PrevState := 0;
  LStates[0].CloudTransitions[0].NextState := 0;
  LStates[0].CloudTransitions[0].Weight := 1;
  LStates[0].CloudTransitions[1].PrevState := 1;
  LStates[0].CloudTransitions[1].NextState := 2;
  LStates[0].CloudTransitions[1].Weight := 100000;

  SetLength(LStates[1].CloudTransitions, 1);
  LStates[1].CloudTransitions[0].PrevState := 0;
  LStates[1].CloudTransitions[0].NextState := 0;
  LStates[1].CloudTransitions[0].Weight := 1;

  SetLength(LStates[2].CloudTransitions, 2);
  LStates[2].CloudTransitions[0].PrevState := 0;
  LStates[2].CloudTransitions[0].NextState := 0;
  LStates[2].CloudTransitions[0].Weight := 1;
  LStates[2].CloudTransitions[1].PrevState := 2;
  LStates[2].CloudTransitions[1].NextState := 3;
  LStates[2].CloudTransitions[1].Weight := 100000;

  SetLength(LStates[3].CloudTransitions, 1);
  LStates[3].CloudTransitions[0].PrevState := 0;
  LStates[3].CloudTransitions[0].NextState := 0;
  LStates[3].CloudTransitions[0].Weight := 1;

  LPathAWins := 0;
  for LSeed := 1 to 50 do
  begin
    Check(CollapsePaths(LStates, LInitial, LSeed, 32, LLeaf, LClouds) = csResolved,
      'Soft cloud lattice failed to solve');
    if LLeaf = 2 then
    begin
      Inc(LPathAWins);
    end;
  end;
  Check(LPathAWins >= 45, 'Soft cloud transition weights failed to steer WFC');
  LStates[2].Terminal := False;
  Check((CollapsePaths(LStates, LInitial, 42, 32, LLeaf, LClouds) = csResolved) and
    (LLeaf = 3) and (Length(LClouds) = 2) and (LClouds[0] = 0) and
    (LClouds[1] = 0),
    'Soft cloud preference wrongly made uncovered alternative infeasible');

  { Proposal-specific transition strengths must survive when two equal-weight
    proposals share the exact same (PrevState, NextState) pair, and swapping
    the two strengths with fixed topology, local scores and seeds must flip
    selection cleanly. }
  LStates := nil;
  SetLength(LStates, 2);
  LStates[0].Parent := -1;
  LStates[0].Layer := 0;
  LStates[0].Terminal := True;
  LStates[0].Weight := 1.0;
  SetLength(LStates[0].CloudTransitions, 1);
  LStates[0].CloudTransitions[0].PrevState := 1;
  LStates[0].CloudTransitions[0].NextState := 2;
  LStates[0].CloudTransitions[0].Weight := 1000000;

  LStates[1].Parent := -1;
  LStates[1].Layer := 0;
  LStates[1].Terminal := True;
  LStates[1].Weight := 1.0;
  SetLength(LStates[1].CloudTransitions, 1);
  LStates[1].CloudTransitions[0].PrevState := 1;
  LStates[1].CloudTransitions[0].NextState := 2;
  LStates[1].CloudTransitions[0].Weight := 1;

  LInitial := [1];
  LHighWins := 0;
  for LSeed := 0 to 999 do
  begin
    Check(CollapsePaths(LStates, LInitial, LSeed, 1024, LLeaf, LClouds) =
      csResolved, 'Shared-pair weighted cloud solve failed');
    if LLeaf = 0 then
    begin
      Inc(LHighWins);
    end;
  end;
  Check(LHighWins = 1000,
    'Shared (Prev,Next) cloud pair merged proposal-specific strengths');

  LStates[0].CloudTransitions[0].Weight := 1;
  LStates[1].CloudTransitions[0].Weight := 1000000;
  LSwappedWins := 0;
  for LSeed := 0 to 999 do
  begin
    Check(CollapsePaths(LStates, LInitial, LSeed, 1024, LLeaf, LClouds) =
      csResolved, 'Swapped shared-pair weighted cloud solve failed');
    if LLeaf = 1 then
    begin
      Inc(LSwappedWins);
    end;
  end;
  Check(LSwappedWins = 1000,
    'Swapping proposal-specific strengths on shared pair failed to flip');

  { Distinct-pair control with identical seeds. }
  LStates[0].CloudTransitions[0].Weight := 1000000;
  LStates[1].CloudTransitions[0].NextState := 3;
  LStates[1].CloudTransitions[0].Weight := 1;
  LHighWins := 0;
  for LSeed := 0 to 999 do
  begin
    Check(CollapsePaths(LStates, LInitial, LSeed, 1024, LLeaf, LClouds) =
      csResolved, 'Distinct-pair weighted cloud solve failed');
    if LLeaf = 0 then
    begin
      Inc(LHighWins);
    end;
  end;
  Check(LHighWins = 1000,
    'Distinct-pair high-strength proposal did not dominate');

  { Arc-consistency pruning of an infeasible high-weight transition must not
    leave ghost weight on the surviving uncovered (0->0) path. }
  LStates := nil;
  SetLength(LStates, 4);
  LStates[0].Parent := -1;
  LStates[0].Layer := 0;
  LStates[0].Source := 1;
  LStates[0].Target := 2;
  LStates[0].Weight := 0.5;
  SetLength(LStates[0].CloudTransitions, 2);
  LStates[0].CloudTransitions[0].PrevState := 0;
  LStates[0].CloudTransitions[0].NextState := 0;
  LStates[0].CloudTransitions[0].Weight := 1;
  LStates[0].CloudTransitions[1].PrevState := 1;
  LStates[0].CloudTransitions[1].NextState := 2;
  LStates[0].CloudTransitions[1].Weight := 1000000;

  LStates[1].Parent := -1;
  LStates[1].Layer := 0;
  LStates[1].Source := 1;
  LStates[1].Target := 3;
  LStates[1].Weight := 0.5;
  SetLength(LStates[1].CloudTransitions, 1);
  LStates[1].CloudTransitions[0].PrevState := 0;
  LStates[1].CloudTransitions[0].NextState := 0;
  LStates[1].CloudTransitions[0].Weight := 1;

  LStates[2].Parent := 0;
  LStates[2].Layer := 1;
  LStates[2].Source := 2;
  LStates[2].Target := 4;
  LStates[2].FollowsValue := True;
  LStates[2].Weight := 0.5;
  LStates[2].Terminal := True;
  SetLength(LStates[2].CloudTransitions, 1);
  LStates[2].CloudTransitions[0].PrevState := 0;
  LStates[2].CloudTransitions[0].NextState := 0;
  LStates[2].CloudTransitions[0].Weight := 1;

  LStates[3].Parent := 1;
  LStates[3].Layer := 1;
  LStates[3].Source := 3;
  LStates[3].Target := 5;
  LStates[3].FollowsValue := True;
  LStates[3].Weight := 0.5;
  LStates[3].Terminal := True;
  SetLength(LStates[3].CloudTransitions, 1);
  LStates[3].CloudTransitions[0].PrevState := 0;
  LStates[3].CloudTransitions[0].NextState := 0;
  LStates[3].CloudTransitions[0].Weight := 1;

  LInitial := [0, 1];
  LPathAWins := 0;
  for LSeed := 0 to 199 do
  begin
    Check((CollapsePaths(LStates, LInitial,
      Cardinal((QWord(LSeed) * 2654435761) and $FFFFFFFF), 32, LLeaf,
      LClouds) = csResolved) and (Length(LClouds) = 2) and
      (LClouds[0] = 0) and (LClouds[1] = 0),
      'Pruned-transition fallback failed');
    if LLeaf = 2 then
    begin
      Inc(LPathAWins);
    end;
  end;
  Check((LPathAWins >= 70) and (LPathAWins <= 130),
    'Pruned cloud transition biased the surviving uncovered tie');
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

procedure CheckCloudEndToEnd;
var
  LActA: TCloudActivation;
  LActB: TCloudActivation;
  LCacheA: TCloudExplorationCache;
  LCacheB: TCloudExplorationCache;
  LIndex: Integer;
  LIntervention: TCloudLinkIntervention;
  LModel: TMuseModel;
  LOptions: TGenerationOptions;
  LReader: TMemoryModelReader;
  LReply: TReplyGraph;
  LReplyAlt: TReplyGraph;
  LSignal: TCloudCandidateSignal;
begin
  { Build a controlled model with strictly equal local island probabilities
    for A->X->1 and A->Y->2 (0.5 each) plus a hard two-step cloud chain
    C1(A)->C2(X)->C4(1) and C1(A)->C3(Y)->C5(2). }
  LModel := Default(TMuseModel);
  SetLength(LModel.Islands, 5);
  for LIndex := 0 to 4 do
  begin
    LModel.Islands[LIndex].Id := Cardinal(LIndex + 1);
    LModel.Islands[LIndex].Spans := [Copy('AXY12', LIndex + 1, 1)];
  end;
  AddSyntheticLink(LModel.Islands[0], 2, 'X', 5, 5, 0);
  AddSyntheticLink(LModel.Islands[0], 3, 'Y', 5, 5, 0);
  AddSyntheticLink(LModel.Islands[1], 4, '1', 5, 0, 5);
  AddSyntheticLink(LModel.Islands[2], 5, '2', 5, 0, 5);

  SetLength(LModel.Clouds, 5);
  for LIndex := 0 to 4 do
  begin
    LModel.Clouds[LIndex].Id := Cardinal(LIndex + 1);
    LModel.Clouds[LIndex].Level := 1;
    LModel.Clouds[LIndex].Kind := ckSequence;
    LModel.Clouds[LIndex].Sequence := Copy('AXY12', LIndex + 1, 1);
    LModel.Clouds[LIndex].Support := 10;
    SetLength(LModel.Clouds[LIndex].Members, 1);
    LModel.Clouds[LIndex].Members[0].Span := LModel.Clouds[LIndex].Sequence;
    LModel.Clouds[LIndex].Members[0].IslandId := Cardinal(LIndex + 1);
    LModel.Clouds[LIndex].Members[0].Ordinal := 0;
    LModel.Clouds[LIndex].Members[0].Support := 10;
    LModel.Clouds[LIndex].Members[0].Trials := 10;
    LModel.Clouds[LIndex].Members[0].Weight := 1000000;
  end;
  SetLength(LModel.Clouds[0].Links, 2);
  LModel.Clouds[0].Links[0].TargetCloud := 2;
  LModel.Clouds[0].Links[0].TargetIsland := 2;
  LModel.Clouds[0].Links[0].TargetSpan := 'X';
  LModel.Clouds[0].Links[0].Scope := clsPrompt;
  LModel.Clouds[0].Links[0].Support := 10;
  LModel.Clouds[0].Links[0].Trials := 10;
  LModel.Clouds[0].Links[0].Weight := 900000;
  LModel.Clouds[0].Links[0].Hard := True;

  LModel.Clouds[0].Links[1].TargetCloud := 3;
  LModel.Clouds[0].Links[1].TargetIsland := 3;
  LModel.Clouds[0].Links[1].TargetSpan := 'Y';
  LModel.Clouds[0].Links[1].Scope := clsPrompt;
  LModel.Clouds[0].Links[1].Support := 10;
  LModel.Clouds[0].Links[1].Trials := 10;
  LModel.Clouds[0].Links[1].Weight := 900000;
  LModel.Clouds[0].Links[1].Hard := True;

  SetLength(LModel.Clouds[1].Links, 1);
  LModel.Clouds[1].Links[0].TargetCloud := 4;
  LModel.Clouds[1].Links[0].TargetIsland := 4;
  LModel.Clouds[1].Links[0].TargetSpan := '1';
  LModel.Clouds[1].Links[0].Scope := clsPrompt;
  LModel.Clouds[1].Links[0].Support := 10;
  LModel.Clouds[1].Links[0].Trials := 10;
  LModel.Clouds[1].Links[0].Weight := 900000;
  LModel.Clouds[1].Links[0].Hard := True;

  SetLength(LModel.Clouds[2].Links, 1);
  LModel.Clouds[2].Links[0].TargetCloud := 5;
  LModel.Clouds[2].Links[0].TargetIsland := 5;
  LModel.Clouds[2].Links[0].TargetSpan := '2';
  LModel.Clouds[2].Links[0].Scope := clsPrompt;
  LModel.Clouds[2].Links[0].Support := 10;
  LModel.Clouds[2].Links[0].Trials := 10;
  LModel.Clouds[2].Links[0].Weight := 900000;
  LModel.Clouds[2].Links[0].Hard := True;

  LOptions := DefaultGenerationOptions;
  LOptions.Seed := 42;
  LOptions.CloudLookup := DefaultCloudLookupLimits;

  { Masking C1->C3 forces X1; masking C1->C2 forces Y2 under identical seed
    and identical local proposals. }
  LReader := TMemoryModelReader.Create('cloud-wfc', 'v1', LModel);
  try
    LOptions.CloudMask.FromCloudId := 1;
    LOptions.CloudMask.ToCloudId := 3;
    LReply := Generate(LReader, 'A', nil, LOptions);
    Check(LReply.HasCandidate and (LReply.Reason = grComplete) and
      (LReply.Output = 'X1') and (LReply.CloudReads > 0) and
      (Length(LReply.ActiveClouds) > 0) and (LReply.Nodes[0].CloudId = 2) and
      (LReply.Nodes[1].CloudId = 4),
      'Hard cloud link mask failed to select cloud-feasible X1');

    LOptions.CloudMask.ToCloudId := 2;
    LReplyAlt := Generate(LReader, 'A', nil, LOptions);
    Check(LReplyAlt.HasCandidate and (LReplyAlt.Reason = grComplete) and
      (LReplyAlt.Output = 'Y2') and (LReplyAlt.Nodes[0].CloudId = 3) and
      (LReplyAlt.Nodes[1].CloudId = 5),
      'Swapping cloud link mask did not flip feasibility to Y2');
  finally
    LReader.Free;
  end;

  { Disable step-2 link C2->C4 via DisableCloudLink while keeping step-1
    C1->C2 intact: WFC 4th lane temporal adjacency (q1=p2) alone must
    eliminate X1 and select Y2, and RestoreCloudLink must restore C2->C4. }
  LOptions.CloudMask := Default(TCloudMask);
  Check(DisableCloudLink(LModel.Clouds, 2, 0, 4, LIntervention),
    'DisableCloudLink failed on C2->C4');
  LReader := TMemoryModelReader.Create('cloud-wfc', 'v2', LModel);
  try
    LReply := Generate(LReader, 'A', nil, LOptions);
    Check(LReply.HasCandidate and (LReply.Reason = grComplete) and
      (LReply.Output = 'Y2'),
      'Disabling second-step hard cloud transition failed to eliminate X1');
  finally
    LReader.Free;
  end;
  Check(RestoreCloudLink(LModel.Clouds, LIntervention),
    'RestoreCloudLink failed on C2->C4');

  { Soft cloud link (Hard=False): steers preference toward X1 without making
    Y2 infeasible when X is masked out at the island layer. }
  LModel.Clouds[0].Links[0].Hard := False;
  LModel.Clouds[0].Links[1].Support := 0;
  LModel.Clouds[0].Links[1].Hard := False;
  LModel.Clouds[1].Links[0].Hard := False;
  LModel.Clouds[2].Links[0].Support := 0;
  LModel.Clouds[2].Links[0].Hard := False;
  LReader := TMemoryModelReader.Create('cloud-soft', 'v1', LModel);
  try
    LOptions.CloudMask := Default(TCloudMask);
    LReply := Generate(LReader, 'A', nil, LOptions);
    Check(LReply.HasCandidate and (LReply.Reason = grComplete) and
      (LReply.Output = 'X1'),
      'Soft cloud preference did not favor X1 over tied Y2');
    LOptions.Mask.FromId := 1;
    LOptions.Mask.ToId := 2;
    LReplyAlt := Generate(LReader, 'A', nil, LOptions);
    Check(LReplyAlt.HasCandidate and (LReplyAlt.Reason = grComplete) and
      (LReplyAlt.Output = 'Y2'),
      'Soft cloud preference prevented uncovered Y2 fallback');
  finally
    LReader.Free;
  end;

  { Segment-invariant cloud matching: 'cr'+'an'+'e' produces identical
    hypotheses to 'crane'. }
  LModel := Default(TMuseModel);
  SetLength(LModel.Islands, 3);
  LModel.Islands[0].Id := 1;
  LModel.Islands[0].Spans := ['cr'];
  LModel.Islands[1].Id := 2;
  LModel.Islands[1].Spans := ['an'];
  LModel.Islands[2].Id := 3;
  LModel.Islands[2].Spans := ['e'];
  SetLength(LModel.Clouds, 1);
  LModel.Clouds[0].Id := 1;
  LModel.Clouds[0].Level := 1;
  LModel.Clouds[0].Kind := ckSequence;
  LModel.Clouds[0].Sequence := 'crane';
  LModel.Clouds[0].Support := 5;
  SetLength(LModel.Clouds[0].Members, 3);
  LModel.Clouds[0].Members[0].Span := 'cr';
  LModel.Clouds[0].Members[0].IslandId := 1;
  LModel.Clouds[0].Members[0].Ordinal := 0;
  LModel.Clouds[0].Members[1].Span := 'an';
  LModel.Clouds[0].Members[1].IslandId := 2;
  LModel.Clouds[0].Members[1].Ordinal := 1;
  LModel.Clouds[0].Members[2].Span := 'e';
  LModel.Clouds[0].Members[2].IslandId := 3;
  LModel.Clouds[0].Members[2].Ordinal := 2;
  LReader := TMemoryModelReader.Create('seg-inv', 'v1', LModel);
  try
    LCacheA := Default(TCloudExplorationCache);
    LCacheB := Default(TCloudExplorationCache);
    LActA := MatchClouds(LReader, 'crane', nil, nil, DefaultCloudLookupLimits,
      Default(TCloudMask), LCacheA);
    LActB := MatchClouds(LReader, 'cr', nil, ['an', 'e'],
      DefaultCloudLookupLimits, Default(TCloudMask), LCacheB);
    Check((Length(LActA.Hypotheses) = 1) and (Length(LActB.Hypotheses) = 1) and
      LActA.Hypotheses[0].Complete and LActB.Hypotheses[0].Complete and
      (LActA.Hypotheses[0].CloudId = LActB.Hypotheses[0].CloudId) and
      (LActA.Hypotheses[0].EndOffset = LActB.Hypotheses[0].EndOffset),
      'Segmented output cloud match differed from single-segment match');
  finally
    LReader.Free;
  end;

  { Soft TargetCloud > 0 on Step 0 + uncovered Step 1 ('A -> X -> Z') must
    complete cleanly under both UseInCollapse=False and UseInCollapse=True,
    while an explicit Hard=True chain still contradicts when Step 1 is
    uncovered. }
  LModel := Default(TMuseModel);
  SetLength(LModel.Islands, 3);
  LModel.Islands[0].Id := 1;
  LModel.Islands[0].Spans := ['A'];
  LModel.Islands[1].Id := 2;
  LModel.Islands[1].Spans := ['X'];
  LModel.Islands[2].Id := 3;
  LModel.Islands[2].Spans := ['Z'];
  AddSyntheticLink(LModel.Islands[0], 2, 'X', 10, 0, 0);
  AddSyntheticLink(LModel.Islands[1], 3, 'Z', 10, 0, 10);
  SetLength(LModel.Clouds, 2);
  LModel.Clouds[0].Id := 1;
  LModel.Clouds[0].Level := 1;
  LModel.Clouds[0].Kind := ckSequence;
  LModel.Clouds[0].Sequence := 'A';
  LModel.Clouds[0].Support := 10;
  SetLength(LModel.Clouds[0].Members, 1);
  LModel.Clouds[0].Members[0].Span := 'A';
  LModel.Clouds[0].Members[0].IslandId := 1;
  LModel.Clouds[0].Members[0].Ordinal := 0;
  SetLength(LModel.Clouds[0].Links, 1);
  LModel.Clouds[0].Links[0].TargetCloud := 2;
  LModel.Clouds[0].Links[0].TargetIsland := 2;
  LModel.Clouds[0].Links[0].TargetSpan := 'X';
  LModel.Clouds[0].Links[0].Scope := clsPrompt;
  LModel.Clouds[0].Links[0].Support := 10;
  LModel.Clouds[0].Links[0].Trials := 10;
  LModel.Clouds[0].Links[0].Weight := 900000;
  LModel.Clouds[0].Links[0].Hard := False;
  LModel.Clouds[1].Id := 2;
  LModel.Clouds[1].Level := 1;
  LModel.Clouds[1].Kind := ckSequence;
  LModel.Clouds[1].Sequence := 'X';
  LModel.Clouds[1].Support := 10;
  SetLength(LModel.Clouds[1].Members, 1);
  LModel.Clouds[1].Members[0].Span := 'X';
  LModel.Clouds[1].Members[0].IslandId := 2;
  LModel.Clouds[1].Members[0].Ordinal := 0;

  LReader := TMemoryModelReader.Create('soft-uncovered', 'v1', LModel);
  try
    LOptions := DefaultGenerationOptions;
    LOptions.CloudLookup := DefaultCloudLookupLimits;
    LOptions.CloudLookup.UseInCollapse := False;
    LReply := Generate(LReader, 'A', nil, LOptions);
    Check(LReply.HasCandidate and (LReply.Reason = grComplete) and
      (LReply.Output = 'XZ'),
      'Soft cloud TargetCloud>0 + uncovered step failed without WFC lane');
    LOptions.CloudLookup.UseInCollapse := True;
    LReplyAlt := Generate(LReader, 'A', nil, LOptions);
    Check(LReplyAlt.HasCandidate and (LReplyAlt.Reason = grComplete) and
      (LReplyAlt.Output = 'XZ') and (LReplyAlt.Nodes[0].CloudId = 2) and
      not LReplyAlt.CloudLimited,
      'Soft cloud TargetCloud>0 stranded uncovered continuation in WFC lane');
    { Deliberate soft exit must survive MaxActiveStates=1 while recording
      exhaustion and keeping resolved bindings consistent with state 0. }
    LOptions.CloudLookup.MaxActiveStates := 1;
    LReplyAlt := Generate(LReader, 'A', nil, LOptions);
    Check(LReplyAlt.HasCandidate and (LReplyAlt.Reason = grComplete) and
      (LReplyAlt.Output = 'XZ') and LReplyAlt.CloudLimited and
      (LReplyAlt.Nodes[0].CloudId = 0) and
      (LReplyAlt.Nodes[0].PriorCloudId = 0) and
      (Length(LReplyAlt.Nodes[0].CloudDependencies) = 0),
      'Soft cloud exit at MaxActiveStates=1 lost exit or leaked cloud binding');
  finally
    LReader.Free;
  end;

  LModel.Clouds[0].Links[0].Hard := True;
  LReader := TMemoryModelReader.Create('hard-uncovered', 'v1', LModel);
  try
    LOptions := DefaultGenerationOptions;
    LOptions.CloudLookup := DefaultCloudLookupLimits;
    LOptions.CloudLookup.UseInCollapse := True;
    LReply := Generate(LReader, 'A', nil, LOptions);
    Check(LReply.HasCandidate and (LReply.Reason = grContradiction) and
      (LReply.Output = 'X') and (not LReply.CloudLimited) and
      (LReply.Nodes[0].CloudId = 2),
      'Explicit Hard TargetCloud>0 link did not reject uncovered Step 1');
    { MaxActiveStates=1 and MaxActiveStates=2 cannot represent C1->C2 without
      aliasing onto uncovered slot 0; reject the hard proposal cleanly and
      record cloud/search exhaustion. }
    LOptions.CloudLookup.MaxActiveStates := 1;
    LReplyAlt := Generate(LReader, 'A', nil, LOptions);
    Check((not LReplyAlt.HasCandidate) and (LReplyAlt.Output = '') and
      (Length(LReplyAlt.Nodes) = 0) and (LReplyAlt.Reason = grBudget) and
      (LReplyAlt.Diagnostics.Budget = gbExtent) and
      LReplyAlt.Diagnostics.SearchLimited and LReplyAlt.CloudLimited,
      'MaxActiveStates=1 aliased hard cloud transition onto uncovered slot 0');
    LOptions.CloudLookup.MaxActiveStates := 2;
    LReplyAlt := Generate(LReader, 'A', nil, LOptions);
    Check((not LReplyAlt.HasCandidate) and (LReplyAlt.Output = '') and
      (Length(LReplyAlt.Nodes) = 0) and (LReplyAlt.Reason = grBudget) and
      (LReplyAlt.Diagnostics.Budget = gbExtent) and
      LReplyAlt.Diagnostics.SearchLimited and LReplyAlt.CloudLimited,
      'MaxActiveStates=2 accepted unrepresentable two-cloud hard transition');
  finally
    LReader.Free;
  end;

  { Later pass exhausting active cloud state slots: Step 0 (C1->C2) fits in
    MaxActiveStates=3 (slots 0, 1, 2), while Step 1 (C2->C3) overflows. Must
    reject Step 1 cleanly, record exhaustion, and return the best previously
    feasible bytes ('X') with consistent bindings and open suffix domain. }
  SetLength(LModel.Clouds, 3);
  SetLength(LModel.Clouds[1].Links, 1);
  LModel.Clouds[1].Links[0].TargetCloud := 3;
  LModel.Clouds[1].Links[0].TargetIsland := 3;
  LModel.Clouds[1].Links[0].TargetSpan := 'Z';
  LModel.Clouds[1].Links[0].Scope := clsPrompt;
  LModel.Clouds[1].Links[0].Support := 10;
  LModel.Clouds[1].Links[0].Trials := 10;
  LModel.Clouds[1].Links[0].Weight := 900000;
  LModel.Clouds[1].Links[0].Hard := True;
  LModel.Clouds[2].Id := 3;
  LModel.Clouds[2].Level := 1;
  LModel.Clouds[2].Kind := ckSequence;
  LModel.Clouds[2].Sequence := 'Z';
  LModel.Clouds[2].Support := 10;
  SetLength(LModel.Clouds[2].Members, 1);
  LModel.Clouds[2].Members[0].Span := 'Z';
  LModel.Clouds[2].Members[0].IslandId := 3;
  LModel.Clouds[2].Members[0].Ordinal := 0;

  LReader := TMemoryModelReader.Create('hard-later-overflow', 'v1', LModel);
  try
    LOptions := DefaultGenerationOptions;
    LOptions.CloudLookup := DefaultCloudLookupLimits;
    LOptions.CloudLookup.UseInCollapse := True;
    LReply := Generate(LReader, 'A', nil, LOptions);
    Check(LReply.HasCandidate and (LReply.Reason = grComplete) and
      (LReply.Output = 'XZ') and (not LReply.CloudLimited) and
      (LReply.Nodes[0].CloudId = 2) and (LReply.Nodes[1].CloudId = 3) and
      (LReply.Nodes[1].PriorCloudId = 2),
      'Two-step hard cloud chain failed at default MaxActiveStates');
    LOptions.CloudLookup.MaxActiveStates := 3;
    LReplyAlt := Generate(LReader, 'A', nil, LOptions);
    Check(LReplyAlt.HasCandidate and (LReplyAlt.Output = 'X') and
      (LReplyAlt.Reason = grBudget) and
      (LReplyAlt.Diagnostics.Budget = gbExtent) and
      LReplyAlt.Diagnostics.SearchLimited and LReplyAlt.CloudLimited and
      (LReplyAlt.Unresolved = 1) and (Length(LReplyAlt.Nodes) = 2) and
      (LReplyAlt.Nodes[0].Value = 'X') and (LReplyAlt.Nodes[0].CloudId = 2) and
      LReplyAlt.Nodes[1].Open and (LReplyAlt.Nodes[1].Cue = 'X') and
      (Length(LReplyAlt.Nodes[1].Domain) = 1) and
      (LReplyAlt.Nodes[1].Domain[0] = 'Z'),
      'Later-pass cloud slot overflow did not preserve best feasible prefix');
  finally
    LReader.Free;
  end;

  { Evaluation ownership check: (TargetIsland = 0, TargetSpan <> '') must
    never act as a wildcard span match, while owned (TargetIsland > 0) and
    cloud-only (TargetCloud > 0, TargetIsland = 0, TargetSpan = '') match. }
  LActA := Default(TCloudActivation);
  SetLength(LActA.Clouds, 2);
  LActA.Clouds[0].Id := 1;
  LActA.Clouds[0].Level := 1;
  LActA.Clouds[0].Kind := ckSequence;
  LActA.Clouds[0].Sequence := 'A';
  LActA.Clouds[0].Support := 10;
  SetLength(LActA.Clouds[0].Links, 1);
  LActA.Clouds[0].Links[0].TargetCloud := 2;
  LActA.Clouds[0].Links[0].TargetIsland := 0;
  LActA.Clouds[0].Links[0].TargetSpan := 'X';
  LActA.Clouds[0].Links[0].Scope := clsPrompt;
  LActA.Clouds[0].Links[0].Support := 10;
  LActA.Clouds[0].Links[0].Trials := 10;
  LActA.Clouds[0].Links[0].Weight := 900000;
  LActA.Clouds[1].Id := 2;
  LActA.Clouds[1].Level := 1;
  LActA.Clouds[1].Kind := ckSequence;
  LActA.Clouds[1].Sequence := 'X';
  LActA.Clouds[1].Support := 10;
  SetLength(LActA.Hypotheses, 1);
  LActA.Hypotheses[0].CloudId := 1;
  LActA.Hypotheses[0].Cause := ccPrompt;
  LActA.Hypotheses[0].Complete := True;
  LActA.Hypotheses[0].EndOffset := 1;
  LActA.Hypotheses[0].Score := 1.0;

  LSignal := EvaluateCloudCandidate(LActA, 2, 'X', 1, Default(TCloudMask),
    False, Default(TIslandPosition));
  Check(not LSignal.Matched,
    'EvaluateCloudCandidate wildcard-matched unowned TargetSpan');
  LActA.Clouds[0].Links[0].TargetIsland := 2;
  LSignal := EvaluateCloudCandidate(LActA, 2, 'X', 1, Default(TCloudMask),
    False, Default(TIslandPosition));
  Check(LSignal.Matched and (LSignal.TargetCloudId = 2),
    'EvaluateCloudCandidate failed to match owned TargetIsland + TargetSpan');
  LSignal := EvaluateCloudCandidate(LActA, 3, 'X', 1, Default(TCloudMask),
    False, Default(TIslandPosition));
  Check(not LSignal.Matched,
    'EvaluateCloudCandidate matched wrong TargetIsland for owned TargetSpan');
  LActA.Clouds[0].Links[0].TargetIsland := 0;
  LActA.Clouds[0].Links[0].TargetSpan := '';
  LSignal := EvaluateCloudCandidate(LActA, 2, 'X', 1, Default(TCloudMask),
    False, Default(TIslandPosition));
  Check(LSignal.Matched and (LSignal.TargetCloudId = 2),
    'EvaluateCloudCandidate failed valid cloud-only TargetCloud>0 transition');

  { Request-level CloudLookup.Clouds budget must hold across multi-step
    Generate expansions on models with > 64 clouds. }
  LModel := Default(TMuseModel);
  SetLength(LModel.Islands, 4);
  for LIndex := 0 to 3 do
  begin
    LModel.Islands[LIndex].Id := Cardinal(LIndex + 1);
    LModel.Islands[LIndex].Spans := [Copy('ABCD', LIndex + 1, 1)];
  end;
  AddSyntheticLink(LModel.Islands[0], 2, 'B', 10, 0, 0);
  AddSyntheticLink(LModel.Islands[1], 3, 'C', 10, 0, 0);
  AddSyntheticLink(LModel.Islands[2], 4, 'D', 10, 0, 10);
  SetLength(LModel.Clouds, 72);
  for LIndex := 0 to High(LModel.Clouds) do
  begin
    LModel.Clouds[LIndex].Id := Cardinal(LIndex + 1);
    LModel.Clouds[LIndex].Level := 1;
    LModel.Clouds[LIndex].Kind := ckSequence;
    LModel.Clouds[LIndex].Sequence := Copy('ABCD', (LIndex mod 3) + 1, 1);
    LModel.Clouds[LIndex].Support := 10;
    SetLength(LModel.Clouds[LIndex].Members, 1);
    LModel.Clouds[LIndex].Members[0].Span := LModel.Clouds[LIndex].Sequence;
    LModel.Clouds[LIndex].Members[0].IslandId := Cardinal((LIndex mod 3) + 1);
    LModel.Clouds[LIndex].Members[0].Ordinal := 0;
  end;
  LReader := TMemoryModelReader.Create('cloud-budget', 'v1', LModel);
  try
    LOptions := DefaultGenerationOptions;
    LOptions.CloudLookup := DefaultCloudLookupLimits;
    LOptions.CloudLookup.Clouds := 8;
    LReply := Generate(LReader, 'A', nil, LOptions);
    Check(LReply.HasCandidate and (LReply.Reason = grComplete) and
      (LReply.Output = 'BCD') and
      (LReply.CloudReads <= LOptions.CloudLookup.Clouds) and
      LReply.CloudLimited,
      'Multi-step Generate exceeded request-level CloudLookup.Clouds budget');
  finally
    LReader.Free;
  end;
end;

procedure CheckSequenceCloudWfc;
var
  LFoundSeed: Boolean;
  LHintsReply: TReplyGraph;
  LIndex: Integer;
  LIslandReply: TReplyGraph;
  LMaskReply: TReplyGraph;
  LModel: TMuseModel;
  LOptions: TGenerationOptions;
  LReader: TMemoryModelReader;
  LRestoredReply: TReplyGraph;
  LScoringReply: TReplyGraph;
  LSeed: Cardinal;
  LWfcReply: TReplyGraph;
  LWins: Integer;
begin
  { Part 1: Frozen local island proposals (A->B->C vs A->B->D, strictly 50/50
    at Step 1) with ckSequence cloud C1='ABC'. Step 0 ('B') is identical on
    both paths; only multi-step (CloudId, StepPos) sequence transitions in
    WFC's 4th lane differentiate Step 1 ('C' vs 'D') when UseScoring=False. }
  LModel := Default(TMuseModel);
  SetLength(LModel.Islands, 4);
  for LIndex := 0 to 3 do
  begin
    LModel.Islands[LIndex].Id := Cardinal(LIndex + 1);
    LModel.Islands[LIndex].Spans := [Copy('ABCD', LIndex + 1, 1)];
  end;
  AddSyntheticLink(LModel.Islands[0], 2, 'B', 10, 0, 0);
  AddSyntheticLink(LModel.Islands[1], 3, 'C', 5, 5, 5);
  AddSyntheticLink(LModel.Islands[1], 4, 'D', 5, 5, 5);

  SetLength(LModel.Clouds, 1);
  LModel.Clouds[0].Id := 1;
  LModel.Clouds[0].Level := 1;
  LModel.Clouds[0].Kind := ckSequence;
  LModel.Clouds[0].Sequence := 'ABC';
  LModel.Clouds[0].Support := 10;
  SetLength(LModel.Clouds[0].Members, 3);
  for LIndex := 0 to 2 do
  begin
    LModel.Clouds[0].Members[LIndex].Span := Copy('ABC', LIndex + 1, 1);
    LModel.Clouds[0].Members[LIndex].IslandId := Cardinal(LIndex + 1);
    LModel.Clouds[0].Members[LIndex].Ordinal := LIndex;
  end;

  LReader := TMemoryModelReader.Create('seq-wfc', 'v1', LModel);
  try
    LFoundSeed := False;
    LSeed := 0;
    for LIndex := 0 to 63 do
    begin
      LOptions := BaselineGenerationOptions;
      LOptions.Seed := Cardinal(LIndex);
      LIslandReply := Generate(LReader, 'A', nil, LOptions);
      if LIslandReply.Output = 'BD' then
      begin
        LSeed := Cardinal(LIndex);
        LFoundSeed := True;
        Break;
      end;
    end;
    Check(LFoundSeed, 'Could not find tied seed favoring BD in baseline');

    { Under the exact same seed, cloud-hints stays BD, while cloud-wfc with
      frozen local proposals (UseScoring=False, UseInCollapse=True) flips
      Step 1 from D to C ('BC'). Masking C1 reverts to 'BD'; clearing the mask
      restores 'BC'. }
    LOptions := BaselineGenerationOptions;
    LOptions.Seed := LSeed;
    LOptions.CloudLookup := DefaultCloudLookupLimits;
    LOptions.CloudLookup.UseScoring := False;
    LOptions.CloudLookup.UseInCollapse := False;
    LHintsReply := Generate(LReader, 'A', nil, LOptions);
    Check(LHintsReply.HasCandidate and (LHintsReply.Reason = grComplete) and
      (LHintsReply.Output = 'BD'),
      'cloud-hints altered frozen local tie without scoring or WFC');

    LOptions.CloudLookup.UseInCollapse := True;
    LWfcReply := Generate(LReader, 'A', nil, LOptions);
    Check(LWfcReply.HasCandidate and (LWfcReply.Reason = grComplete) and
      (LWfcReply.Output = 'BC') and (LWfcReply.Nodes[0].CloudId = 1) and
      (LWfcReply.Nodes[1].CloudId = 1),
      'Sequence WFC 4th lane failed to steer Step 1 beyond first byte');

    LOptions.CloudMask.FromCloudId := 1;
    LMaskReply := Generate(LReader, 'A', nil, LOptions);
    Check(LMaskReply.HasCandidate and (LMaskReply.Reason = grComplete) and
      (LMaskReply.Output = 'BD'),
      'Masking sequence cloud C1 did not revert Step 1 to BD');

    LOptions.CloudMask := Default(TCloudMask);
    LRestoredReply := Generate(LReader, 'A', nil, LOptions);
    Check(LRestoredReply.HasCandidate and (LRestoredReply.Output = 'BC'),
      'Restoring sequence cloud C1 did not recover BC');

    LWins := 0;
    for LIndex := 0 to 19 do
    begin
      LOptions.Seed := Cardinal(LIndex);
      LWfcReply := Generate(LReader, 'A', nil, LOptions);
      if LWfcReply.Output = 'BC' then
      begin
        Inc(LWins);
      end;
    end;
    Check(LWins = 20, 'Sequence WFC failed to hold BC across 20 seeds');
  finally
    LReader.Free;
  end;

  { Owner compatibility check: changing C1's Step-1 member owner away from
    island 3 prevents C1 from matching island 3 ('C'). }
  LModel.Clouds[0].Members[2].IslandId := 99;
  LReader := TMemoryModelReader.Create('seq-owner', 'v1', LModel);
  try
    LOptions := BaselineGenerationOptions;
    LOptions.Seed := LSeed;
    LOptions.CloudLookup := DefaultCloudLookupLimits;
    LOptions.CloudLookup.UseScoring := False;
    LOptions.CloudLookup.UseInCollapse := True;
    LWfcReply := Generate(LReader, 'A', nil, LOptions);
    Check(LWfcReply.HasCandidate and (LWfcReply.Output = 'BD'),
      'Sequence WFC matched incompatible member owner');
  finally
    LReader.Free;
  end;

  { Part 2: Early path cutoff & full 5-mode separation on A->B (StopChance
    0.55) -> C with ckSequence cloud C1='ABC'. islands-only, cloud-hints and
    cloud-scoring all stop early at 'B' (0.55 > 0.45), whereas cloud-wfc
    retains mid-sequence (C1, 2) past the cutoff and completes 'BC', while
    masking C1 reverts to 'B' and masking B->C cleanly soft-escapes to 'B'. }
  LModel := Default(TMuseModel);
  SetLength(LModel.Islands, 3);
  for LIndex := 0 to 2 do
  begin
    LModel.Islands[LIndex].Id := Cardinal(LIndex + 1);
    LModel.Islands[LIndex].Spans := [Copy('ABC', LIndex + 1, 1)];
  end;
  AddSyntheticLink(LModel.Islands[0], 2, 'B', 20, 0, 11);
  AddSyntheticLink(LModel.Islands[1], 3, 'C', 9, 0, 9);
  SetLength(LModel.Clouds, 1);
  LModel.Clouds[0].Id := 1;
  LModel.Clouds[0].Level := 1;
  LModel.Clouds[0].Kind := ckSequence;
  LModel.Clouds[0].Sequence := 'ABC';
  LModel.Clouds[0].Support := 10;
  SetLength(LModel.Clouds[0].Members, 3);
  for LIndex := 0 to 2 do
  begin
    LModel.Clouds[0].Members[LIndex].Span := Copy('ABC', LIndex + 1, 1);
    LModel.Clouds[0].Members[LIndex].IslandId := Cardinal(LIndex + 1);
    LModel.Clouds[0].Members[LIndex].Ordinal := LIndex;
  end;

  LReader := TMemoryModelReader.Create('seq-cutoff', 'v1', LModel);
  try
    LOptions := BaselineGenerationOptions;
    LOptions.Seed := 42;
    LIslandReply := Generate(LReader, 'A', nil, LOptions);
    Check(LIslandReply.HasCandidate and (LIslandReply.Output = 'B'),
      'Baseline did not take premature 1-byte stop B');

    LOptions.CloudLookup := DefaultCloudLookupLimits;
    LOptions.CloudLookup.UseScoring := False;
    LOptions.CloudLookup.UseInCollapse := False;
    LHintsReply := Generate(LReader, 'A', nil, LOptions);
    Check(LHintsReply.Output = 'B', 'cloud-hints unexpectedly changed B');

    LOptions.CloudLookup.UseScoring := True;
    LScoringReply := Generate(LReader, 'A', nil, LOptions);
    Check(LScoringReply.Output = 'B',
      'cloud-scoring without WFC unexpectedly completed past cutoff');

    LOptions.CloudLookup.UseInCollapse := True;
    LWfcReply := Generate(LReader, 'A', nil, LOptions);
    Check(LWfcReply.HasCandidate and (LWfcReply.Reason = grComplete) and
      (LWfcReply.Output = 'BC') and (LWfcReply.Nodes[0].CloudId = 1) and
      (LWfcReply.Nodes[1].CloudId = 1),
      'Sequence WFC did not overcome premature 1-byte stop via (Cloud,StepPos)');

    LOptions.CloudMask.FromCloudId := 1;
    LMaskReply := Generate(LReader, 'A', nil, LOptions);
    Check(LMaskReply.HasCandidate and (LMaskReply.Reason = grComplete) and
      (LMaskReply.Output = 'B'),
      'Masking sequence cloud did not revert BC to B');

    LOptions.CloudMask := Default(TCloudMask);
    LOptions.Mask.FromId := 2;
    LOptions.Mask.ToId := 3;
    LMaskReply := Generate(LReader, 'A', nil, LOptions);
    Check(LMaskReply.HasCandidate and (LMaskReply.Reason = grComplete) and
      (LMaskReply.Output = 'B'),
      'Sequence cloud mid-sequence soft escape failed when B->C was masked');
  finally
    LReader.Free;
  end;
end;

procedure CheckStoppingAndRepetition;
var
  LIslands: TMuseIslands;
  LModel: TMuseModel;
  LOptions: TGenerationOptions;
  LReader: TMemoryModelReader;
  LReply: TReplyGraph;
begin
  { 1. Negative controls (ungrounded cycles): URL loop, single-byte '[[[[['
    loop without learned 4-copy span, and 3-byte fragment 'abcabc' loop must
    all damp cleanly with grRepeated before repeating. }
  LModel := Default(TMuseModel);
  SetLength(LModel.Islands, 3);
  LModel.Islands[0].Id := 1;
  LModel.Islands[0].Spans := ['[h'];
  LModel.Islands[1].Id := 2;
  LModel.Islands[1].Spans := ['ttp://example.org', 'example.org'];
  LModel.Islands[2].Id := 3;
  LModel.Islands[2].Spans := ['/'];
  AddSyntheticLink(LModel.Islands[0], 2, 'ttp://example.org', 10, 0, 0);
  SetLength(LModel.Islands[1].Links, 1);
  LModel.Islands[1].Links[0].Cue := 'example.org';
  LModel.Islands[1].Links[0].Target := 3;
  LModel.Islands[1].Links[0].Value := '/';
  LModel.Islands[1].Links[0].Support := 10;
  LModel.Islands[1].Links[0].Stops := 0;
  AddSyntheticLink(LModel.Islands[2], 2, '/example.org', 10, 0, 0);

  LReader := TMemoryModelReader.Create('url-loop', 'v1', LModel, 16);
  try
    LOptions := BaselineGenerationOptions;
    LOptions.MaxBytes := 64;
    LOptions.MaxRounds := 64;
    LReply := Generate(LReader, '[h', nil, LOptions);
    Check(LReply.HasCandidate and (LReply.Reason = grRepeated) and
      (LReply.Output = 'ttp://example.org') and
      (Pos('//example.org//example.org', LReply.Output) = 0),
      'Ungrounded URL cycle was not damped before repeating: ' +
      String(LReply.Output));
  finally
    LReader.Free;
  end;

  { Negative control: ungrounded single-byte '[[[[[' loop (model only ever
    saw '[[' -> '[', never 4 consecutive '[' bytes). }
  LModel := Default(TMuseModel);
  SetLength(LModel.Islands, 1);
  LModel.Islands[0].Id := 1;
  LModel.Islands[0].Spans := ['[', '[['];
  SetLength(LModel.Islands[0].Links, 1);
  LModel.Islands[0].Links[0].Cue := '[[';
  LModel.Islands[0].Links[0].Target := 1;
  LModel.Islands[0].Links[0].Value := '[';
  LModel.Islands[0].Links[0].Support := 10;
  LModel.Islands[0].Links[0].Stops := 0;
  LReader := TMemoryModelReader.Create('bracket-loop', 'v1', LModel, 16);
  try
    LOptions := BaselineGenerationOptions;
    LOptions.MaxBytes := 32;
    LOptions.MaxRounds := 32;
    LReply := Generate(LReader, '[[', nil, LOptions);
    Check(LReply.HasCandidate and (LReply.Reason = grRepeated) and
      (Length(LReply.Output) < 4) and (Pos('[[[[', '[[' + LReply.Output) = 0),
      'Ungrounded single-byte bracket loop escaped damping: ' +
      String(LReply.Output));
  finally
    LReader.Free;
  end;

  { Negative control: ungrounded 3-byte fragment loop ('S' -> 'a'->'b'->'c'
    -> 'a' without ever observing 'abcabc'). }
  LModel := Default(TMuseModel);
  SetLength(LModel.Islands, 4);
  LModel.Islands[0].Id := 1;
  LModel.Islands[0].Spans := ['S'];
  LModel.Islands[1].Id := 2;
  LModel.Islands[1].Spans := ['a'];
  LModel.Islands[2].Id := 3;
  LModel.Islands[2].Spans := ['b'];
  LModel.Islands[3].Id := 4;
  LModel.Islands[3].Spans := ['c'];
  AddSyntheticLink(LModel.Islands[0], 2, 'a', 10, 0, 0);
  AddSyntheticLink(LModel.Islands[1], 3, 'b', 10, 0, 0);
  AddSyntheticLink(LModel.Islands[2], 4, 'c', 10, 0, 0);
  AddSyntheticLink(LModel.Islands[3], 2, 'a', 10, 0, 0);
  LReader := TMemoryModelReader.Create('frag-loop', 'v1', LModel, 16);
  try
    LOptions := BaselineGenerationOptions;
    LOptions.MaxBytes := 32;
    LOptions.MaxRounds := 32;
    LReply := Generate(LReader, 'S', nil, LOptions);
    Check(LReply.HasCandidate and (LReply.Reason = grRepeated) and
      (Pos('abcabc', LReply.Output) = 0) and (Length(LReply.Output) <= 5),
      'Ungrounded 3-byte fragment loop escaped damping: ' +
      String(LReply.Output));
  finally
    LReader.Free;
  end;

  { 2. Learned URL without pruning completes exact 21-byte continuation, plus
    short, deliberate empty and binary exact replies. }
  LIslands := Train(['[http://example.org/doc', '[http://example.org/doc',
    'Q:ok', 'Q:ok', 'E:', 'E:', #$00#$FE#$80#$00#$FF, #$00#$FE#$80#$00#$FF],
    16, 0);
  LReader := TMemoryModelReader.Create('stop-exact', 'v1', LIslands, 16);
  try
    LOptions := BaselineGenerationOptions;
    LOptions.Lookup.Islands := 128;
    LOptions.MaxBytes := 64;
    LOptions.MaxRounds := 64;
    LReply := Generate(LReader, '[h', nil, LOptions);
    Check(LReply.HasCandidate and (LReply.Reason = grComplete) and
      (LReply.Output = 'ttp://example.org/doc'),
      'Exact URL completion failed: ' + String(LReply.Output));
    LReply := Generate(LReader, 'Q:', nil, LOptions);
    Check(LReply.HasCandidate and (LReply.Reason = grComplete) and
      (LReply.Output = 'ok'), 'Short exact reply failed');
    LReply := Generate(LReader, 'E:', nil, LOptions);
    Check(LReply.HasCandidate and (LReply.Reason = grComplete) and
      (LReply.Output = ''), 'Deliberate empty reply failed');
    LReply := Generate(LReader, #$00#$FE, nil, LOptions);
    Check(LReply.HasCandidate and (LReply.Reason = grComplete) and
      (LReply.Output = #$80#$00#$FF), 'Binary exact reply failed');
  finally
    LReader.Free;
  end;

  { 3. Positive controls (grounded repetitions, byte-agnostic): whitespace
    indentation, prompt-#3 style 4-space-to-7-space run, non-space '====='
    heading rule, repeated binary #$AA padding, nested markup, and repeated
    musical motif must all complete intact without hardcoding byte 32. }
  LIslands := Train(['</comment>'#10'      <text>', '<a><b></b></a>',
    'M:C4 E4 G4 C4 E4 G4 .', 'H:===== Title.', 'H:===== Title.',
    #$01#$AA#$AA#$AA#$AA#$AA#$AA#$02, #$01#$AA#$AA#$AA#$AA#$AA#$AA#$02],
    16, 0);
  LReader := TMemoryModelReader.Create('valid-repeats', 'v1', LIslands, 16);
  try
    LOptions := BaselineGenerationOptions;
    LOptions.Lookup.Islands := 256;
    LOptions.MaxBytes := 64;
    LOptions.MaxRounds := 64;
    LReply := Generate(LReader, '</comment>'#10, nil, LOptions);
    Check(LReply.HasCandidate and (LReply.Reason = grComplete) and
      (LReply.Output = '      <text>'),
      'Valid repeated XML indentation spaces were damped: ' +
      String(LReply.Output));
    LReply := Generate(LReader, '<a>', nil, LOptions);
    Check(LReply.HasCandidate and (LReply.Reason = grComplete) and
      (LReply.Output = '<b></b></a>'),
      'Valid nested markup was damped: ' + String(LReply.Output));
    LReply := Generate(LReader, 'M:C4 E4 G4 ', nil, LOptions);
    Check(LReply.HasCandidate and (LReply.Reason = grComplete) and
      (LReply.Output = 'C4 E4 G4 .'),
      'Valid repeated musical motif was damped: ' + String(LReply.Output));
    LReply := Generate(LReader, 'H:===', nil, LOptions);
    Check(LReply.HasCandidate and (LReply.Reason = grComplete) and
      (LReply.Output = '== Title.'),
      'Valid non-space ===== repetition was damped: ' + String(LReply.Output));
    LReply := Generate(LReader, #$01#$AA#$AA, nil, LOptions);
    Check(LReply.HasCandidate and (LReply.Reason = grComplete) and
      (LReply.Output = #$AA#$AA#$AA#$AA#$02),
      'Valid repeated binary #$AA padding was damped');
  finally
    LReader.Free;
  end;

  { Prompt-#3 style regression: prompt ends with 4 copies of a byte where a
    shorter 3-byte homogeneous cue has higher concentration than the 4-byte
    and 5-byte cues, while active islands own a 5-byte -> 6-byte transition
    leading to ':'. Uses non-space '=' to prove zero byte-32 hardcoding. }
  LModel := Default(TMuseModel);
  SetLength(LModel.Islands, 5);
  LModel.Islands[0].Id := 1;
  LModel.Islands[0].Spans := ['==='];
  LModel.Islands[1].Id := 2;
  LModel.Islands[1].Spans := ['===='];
  LModel.Islands[2].Id := 3;
  LModel.Islands[2].Spans := ['====='];
  LModel.Islands[3].Id := 4;
  LModel.Islands[3].Spans := ['======'];
  LModel.Islands[4].Id := 5;
  LModel.Islands[4].Spans := ['=', ':'];
  AddSyntheticLink(LModel.Islands[0], 5, '=', 80, 20, 0);
  AddSyntheticLink(LModel.Islands[1], 5, '=', 65, 35, 0);
  AddSyntheticLink(LModel.Islands[2], 5, '=', 60, 40, 0);
  AddSyntheticLink(LModel.Islands[3], 5, ':', 100, 0, 100);
  LReader := TMemoryModelReader.Create('p3-nonspace', 'v1', LModel, 16);
  try
    LOptions := BaselineGenerationOptions;
    LOptions.MaxBytes := 16;
    LOptions.MaxRounds := 16;
    LReply := Generate(LReader, 'X====', nil, LOptions);
    Check(LReply.HasCandidate and (LReply.Reason = grComplete) and
      (LReply.Output = '==:'),
      'Grounded non-space Prompt-#3 run was damped after 1 byte: ' +
      String(LReply.Output));
  finally
    LReader.Free;
  end;

  { Unrelated-active-run negative controls: an active span or transition
    containing a repeated run in an earlier prompt prefix or prior history
    frame must NOT sustain an unrelated ungrounded 1-byte or 3-byte loop. }
  LModel := Default(TMuseModel);
  SetLength(LModel.Islands, 4);
  LModel.Islands[0].Id := 1;
  LModel.Islands[0].Spans := ['==='];
  LModel.Islands[1].Id := 2;
  LModel.Islands[1].Spans := ['='];
  LModel.Islands[2].Id := 3;
  LModel.Islands[2].Spans := ['ref:'];
  LModel.Islands[3].Id := 4;
  LModel.Islands[3].Spans := ['ref:========'];
  AddSyntheticLink(LModel.Islands[0], 2, '=', 80, 0, 0);
  AddSyntheticLink(LModel.Islands[2], 4, '========', 50, 0, 50);
  LReader := TMemoryModelReader.Create('unrel-1b-ctrl', 'v1', LModel, 16);
  try
    LOptions := BaselineGenerationOptions;
    LOptions.MaxBytes := 16;
    LOptions.MaxRounds := 16;
    LReply := Generate(LReader, 'ref:|loop:===', nil, LOptions);
    Check(LReply.HasCandidate and (LReply.Reason = grRepeated) and
      (LReply.Output = '='),
      'Unrelated active prefix extended 1-byte loop: ' +
      String(LReply.Output));
    LReply := Generate(LReader, 'loop:===', ['ref:'], LOptions);
    Check(LReply.HasCandidate and (LReply.Reason = grRepeated) and
      (LReply.Output = '='),
      'Unrelated active history extended 1-byte loop: ' +
      String(LReply.Output));
  finally
    LReader.Free;
  end;

  LModel := Default(TMuseModel);
  SetLength(LModel.Islands, 6);
  LModel.Islands[0].Id := 1;
  LModel.Islands[0].Spans := ['S'];
  LModel.Islands[1].Id := 2;
  LModel.Islands[1].Spans := ['a'];
  LModel.Islands[2].Id := 3;
  LModel.Islands[2].Spans := ['b'];
  LModel.Islands[3].Id := 4;
  LModel.Islands[3].Spans := ['c'];
  LModel.Islands[4].Id := 5;
  LModel.Islands[4].Spans := ['doc:'];
  LModel.Islands[5].Id := 6;
  LModel.Islands[5].Spans := ['doc:abcabcabc'];
  AddSyntheticLink(LModel.Islands[0], 2, 'a', 10, 0, 0);
  AddSyntheticLink(LModel.Islands[1], 3, 'b', 10, 0, 0);
  AddSyntheticLink(LModel.Islands[2], 4, 'c', 10, 0, 0);
  AddSyntheticLink(LModel.Islands[3], 2, 'a', 10, 0, 0);
  AddSyntheticLink(LModel.Islands[4], 6, 'abcabcabc', 10, 0, 10);
  LReader := TMemoryModelReader.Create('unrel-3b-ctrl', 'v1', LModel, 16);
  try
    LOptions := BaselineGenerationOptions;
    LOptions.MaxBytes := 16;
    LOptions.MaxRounds := 16;
    LReply := Generate(LReader, 'doc:|S', nil, LOptions);
    Check(LReply.HasCandidate and (LReply.Reason = grRepeated) and
      (LReply.Output = 'abc'),
      'Unrelated active prefix extended 3-byte loop: ' +
      String(LReply.Output));
    LReply := Generate(LReader, 'S', ['doc:'], LOptions);
    Check(LReply.HasCandidate and (LReply.Reason = grRepeated) and
      (LReply.Output = 'abc'),
      'Unrelated active history extended 3-byte loop: ' +
      String(LReply.Output));
  finally
    LReader.Free;
  end;
end;

procedure CheckFramedCloudContinueStop(const ARoot: String);
type
  TCompareMode = (cmIslands, cmHints, cmScoring, cmWfc, cmWfcSpatial);
const
  CModeNames: array[TCompareMode] of String = (
    'islands-only', 'cloud-hints', 'cloud-scoring', 'cloud-wfc',
    'cloud-wfc-spatial'
  );
  CPrompts: array[0..5] of RawByteString = (
    'P1>', 'P2>', 'P3>', 'P4>', 'P5>', 'P6>'
  );
  CStep0: array[0..5] of RawByteString = (
    'a', 'c', 'e', 'g', 'k', 'm'
  );
  CStep1: array[0..5] of RawByteString = (
    'b!', 'd!', 'f!', 'h!', 'l!', 'n!'
  );
  CHistFrames: array[0..5] of RawByteString = (
    '[doc:full-1]', '[doc:full-2]', '[doc:full-3]',
    '[doc:full-4]', '[doc:full-5]', '[doc:full-6]'
  );
var
  LAct: TActivation;
  LCloudBytes: Int64;
  LCloudStats: TCloudLearnStats;
  LEarly: Integer;
  LError: String;
  LHistoryLinks: Integer;
  LI: Integer;
  LIslandBytes: Int64;
  LIslandResult: TLearningResult;
  LLearned: TMuseModel;
  LLimits: TLearningLimits;
  LLink: TCloudLink;
  LMatched: Integer;
  LMode: TCompareMode;
  LModel: TMuseModel;
  LOpts: TGenerationOptions;
  LOverruns: Integer;
  LReply: TReplyGraph;
  LReplyMask: TReplyGraph;
  LReplyRest: TReplyGraph;
  LSig: TCloudCandidateSignal;
  LSources: array of TLearningSource;
  LStartCloud: QWord;
  LStartIsland: QWord;
  LStore: TArgoStore;
  LWhole: Integer;
  LWholeCounts: array[TCompareMode] of Integer;
  LEarlyCounts: array[TCompareMode] of Integer;
  LCloudIdx: Integer;
  LExpected: RawByteString;
  LPrefixMatch: Integer;
begin
  { Part 1: Disjoint multi-turn framed corpus with explicit source boundaries
    so LearnModel genuinely discovers recurring clouds and clsHistory links
    disambiguating identical Turn-2 prompts from Turn-1 frames. }
  SetLength(LSources, 24);
  try
    for LI := 0 to 5 do
    begin
      LSources[4 * LI] := Default(TLearningSource);
      LSources[4 * LI].ContentId := 'brief-frame-' + IntToStr(LI);
      LSources[4 * LI].Selected := True;
      LSources[4 * LI].Stream := TMemoryStream.Create;
      LExpected := '[mode:brief]';
      LSources[4 * LI].Stream.WriteBuffer(LExpected[1], Length(LExpected));
      LSources[4 * LI].Stream.Position := 0;

      LSources[4 * LI + 1] := Default(TLearningSource);
      LSources[4 * LI + 1].ContentId := 'brief-turn-' + IntToStr(LI);
      LSources[4 * LI + 1].Selected := True;
      LSources[4 * LI + 1].Stream := TMemoryStream.Create;
      LExpected := 'turn>P1>a';
      LSources[4 * LI + 1].Stream.WriteBuffer(LExpected[1], Length(LExpected));
      LSources[4 * LI + 1].Stream.Position := 0;

      LSources[4 * LI + 2] := Default(TLearningSource);
      LSources[4 * LI + 2].ContentId := 'full-frame-' + IntToStr(LI);
      LSources[4 * LI + 2].Selected := True;
      LSources[4 * LI + 2].Stream := TMemoryStream.Create;
      LExpected := '[mode:full]';
      LSources[4 * LI + 2].Stream.WriteBuffer(LExpected[1], Length(LExpected));
      LSources[4 * LI + 2].Stream.Position := 0;

      LSources[4 * LI + 3] := Default(TLearningSource);
      LSources[4 * LI + 3].ContentId := 'full-turn-' + IntToStr(LI);
      LSources[4 * LI + 3].Selected := True;
      LSources[4 * LI + 3].Stream := TMemoryStream.Create;
      LExpected := 'turn>P1>b!';
      LSources[4 * LI + 3].Stream.WriteBuffer(LExpected[1], Length(LExpected));
      LSources[4 * LI + 3].Stream.Position := 0;
    end;
    LLimits := DefaultLearningLimits;
    LLimits.MaxSpan := 16;
    LLimits.MaxDistance := 32;
    LLearned := LearnModel(LSources, LLimits, DefaultCloudLearnOptions,
      LIslandResult, LCloudStats);
  finally
    for LI := 0 to High(LSources) do
    begin
      LSources[LI].Stream.Free;
    end;
  end;
  LHistoryLinks := 0;
  for LCloudIdx := 0 to High(LLearned.Clouds) do
  begin
    for LLink in LLearned.Clouds[LCloudIdx].Links do
    begin
      if LLink.Scope = clsHistory then
      begin
        Inc(LHistoryLinks);
      end;
    end;
  end;
  Check((Length(LLearned.Clouds) > 0) and (LHistoryLinks > 0),
    'Disjoint multi-document framed corpus did not learn clsHistory links');
  WriteLn('framed-learn clouds=', Length(LLearned.Clouds),
    ' clsHistory_links=', LHistoryLinks);

  { Part 2: Controlled frozen-local-proposal continue/stop suite published to a
    real Argo v3 store across 6 distinct framed prompts. Local proposals have
    StopChance=0.55 at Step 0 (favoring early 1-byte stop without sequence WFC)
    while each prompt's framed ckSequence cloud covers Step 0 + Step 1. }
  LModel := Default(TMuseModel);
  SetLength(LModel.Islands, 18);
  SetLength(LModel.Clouds, 6);
  for LI := 0 to 5 do
  begin
    LModel.Islands[3 * LI].Id := Cardinal(3 * LI + 1);
    LModel.Islands[3 * LI].Spans := [CPrompts[LI]];
    LModel.Islands[3 * LI + 1].Id := Cardinal(3 * LI + 2);
    LModel.Islands[3 * LI + 1].Spans := [CStep0[LI]];
    LModel.Islands[3 * LI + 2].Id := Cardinal(3 * LI + 3);
    LModel.Islands[3 * LI + 2].Spans := [CStep1[LI]];
    AddSyntheticLink(LModel.Islands[3 * LI], Cardinal(3 * LI + 2),
      CStep0[LI], 20, 0, 11);
    AddSyntheticLink(LModel.Islands[3 * LI + 1], Cardinal(3 * LI + 3),
      CStep1[LI], 9, 0, 9);

    LModel.Clouds[LI].Id := Cardinal(LI + 1);
    LModel.Clouds[LI].Level := 1;
    LModel.Clouds[LI].Kind := ckSequence;
    LModel.Clouds[LI].Sequence := CPrompts[LI] + CStep0[LI] + CStep1[LI];
    LModel.Clouds[LI].Support := 12;
    SetLength(LModel.Clouds[LI].Members, 3);
    LModel.Clouds[LI].Members[0].Span := CPrompts[LI];
    LModel.Clouds[LI].Members[0].IslandId := Cardinal(3 * LI + 1);
    LModel.Clouds[LI].Members[0].Ordinal := 0;
    LModel.Clouds[LI].Members[1].Span := CStep0[LI];
    LModel.Clouds[LI].Members[1].IslandId := Cardinal(3 * LI + 2);
    LModel.Clouds[LI].Members[1].Ordinal := 1;
    LModel.Clouds[LI].Members[2].Span := CStep1[LI];
    LModel.Clouds[LI].Members[2].IslandId := Cardinal(3 * LI + 3);
    LModel.Clouds[LI].Members[2].Ordinal := 2;
  end;

  if not TArgoWriter.WriteModel(ARoot, 'framed-stop', 'framed-v1', LModel,
    LError) then
  begin
    raise Exception.Create(LError);
  end;
  LStore := TArgoStore.Create(ARoot, 'framed-v1', 256);
  try
    Check(LStore.OpenStatus = rsReady, LStore.LastError);
    FillChar(LWholeCounts, SizeOf(LWholeCounts), 0);
    FillChar(LEarlyCounts, SizeOf(LEarlyCounts), 0);
    for LMode := Low(TCompareMode) to High(TCompareMode) do
    begin
      LStore.ClearCache;
      LStartIsland := LStore.Stats.BytesRead;
      LStartCloud := LStore.Stats.CloudBytesRead;
      LWhole := 0;
      LEarly := 0;
      LOverruns := 0;
      LMatched := 0;
      for LI := 0 to 5 do
      begin
        LExpected := CStep0[LI] + CStep1[LI];
        LOpts := BaselineGenerationOptions;
        LOpts.Seed := 42;
        LOpts.Lookup.Islands := 64;
        case LMode of
          cmIslands:
            LOpts.CloudLookup := Default(TCloudLookupLimits);
          cmHints:
          begin
            LOpts.CloudLookup := DefaultCloudLookupLimits;
            LOpts.CloudLookup.UseScoring := False;
            LOpts.CloudLookup.UseInCollapse := False;
          end;
          cmScoring:
          begin
            LOpts.CloudLookup := DefaultCloudLookupLimits;
            LOpts.CloudLookup.UseScoring := True;
            LOpts.CloudLookup.UseInCollapse := False;
          end;
          cmWfc:
          begin
            LOpts.CloudLookup := DefaultCloudLookupLimits;
            LOpts.CloudLookup.UseScoring := True;
            LOpts.CloudLookup.UseInCollapse := True;
          end;
          cmWfcSpatial:
          begin
            LOpts.CloudLookup := DefaultCloudLookupLimits;
            LOpts.CloudLookup.UseScoring := True;
            LOpts.CloudLookup.UseInCollapse := True;
            LOpts.CloudLookup.UseSpatialBias := True;
          end;
        end;
        LReply := Generate(LStore, CPrompts[LI], [CHistFrames[LI]], LOpts);
        LPrefixMatch := 0;
        while (LPrefixMatch < Length(LExpected)) and
          (LPrefixMatch < Length(LReply.Output)) and
          (LReply.Output[LPrefixMatch + 1] = LExpected[LPrefixMatch + 1]) do
        begin
          Inc(LPrefixMatch);
        end;
        Inc(LMatched, LPrefixMatch);
        if LReply.Output = LExpected then
        begin
          Inc(LWhole);
        end
        else if (Length(LReply.Output) < Length(LExpected)) and
          (LPrefixMatch = Length(LReply.Output)) then
        begin
          Inc(LEarly);
        end
        else if Length(LReply.Output) > Length(LExpected) then
        begin
          Inc(LOverruns);
        end;
        if (LMode = cmWfc) and (LI = 0) then
        begin
          { Trace exact cloud ID, step position, supported next byte/end,
            local stop chance, and selected transition on prompt 0. }
          LAct := Explore(LStore, CPrompts[LI] + CStep0[LI], [CHistFrames[LI]],
            nil, LOpts.Lookup, LOpts.Mask, LOpts.CloudLookup, LOpts.CloudMask);
          LSig := EvaluateCloudCandidate(LAct.Clouds, Cardinal(3 * LI + 3),
            CStep1[LI], Length(CPrompts[LI] + CStep0[LI]), LOpts.CloudMask,
            False, Default(TIslandPosition));
          Check(LSig.Matched and LSig.IsSequence and
            (LSig.FromCloudId = 1) and (LSig.FromStepPos = 4) and
            (LSig.NextStepPos = 0),
            'Sequence trace lost active cloud ID or step position');
          WriteLn('framed-trace prompt=', CPrompts[LI],
            ' cloud=', LSig.FromCloudId, ' step=', LSig.FromStepPos,
            '->', LSig.NextStepPos, ' next=', CStep1[LI],
            ' localStop0=', LReply.Nodes[0].StopChance:0:2,
            ' localStop1=', LReply.Nodes[1].StopChance:0:2,
            ' out=', LReply.Output);
        end;
        if LMode = cmWfc then
        begin
          { Mask just the winning continuation cloud, verify flip to early
            stop, then restore and verify exact full sequence restoration. }
          LOpts.CloudMask.FromCloudId := Cardinal(LI + 1);
          LReplyMask := Generate(LStore, CPrompts[LI], [CHistFrames[LI]], LOpts);
          Check(LReplyMask.HasCandidate and (LReplyMask.Reason = grComplete) and
            (LReplyMask.Output = CStep0[LI]),
            'Masking winning continuation cloud did not revert to early stop');
          LOpts.CloudMask := Default(TCloudMask);
          LReplyRest := Generate(LStore, CPrompts[LI], [CHistFrames[LI]], LOpts);
          Check(LReplyRest.HasCandidate and (LReplyRest.Reason = grComplete) and
            (LReplyRest.Output = LExpected),
            'Restoring continuation cloud did not recover full sequence');
        end;
      end;
      LIslandBytes := Int64(LStore.Stats.BytesRead - LStartIsland);
      LCloudBytes := Int64(LStore.Stats.CloudBytesRead - LStartCloud);
      LWholeCounts[LMode] := LWhole;
      LEarlyCounts[LMode] := LEarly;
      WriteLn('framed-mode mode=', CModeNames[LMode],
        ' prompts=6 whole=', LWhole, '/6 early=', LEarly,
        ' overruns=', LOverruns, ' matched=', LMatched, '/18',
        ' argo_island_bytes=', LIslandBytes,
        ' argo_cloud_bytes=', LCloudBytes);
    end;
    Check((LWholeCounts[cmIslands] = 0) and (LEarlyCounts[cmIslands] = 6) and
      (LWholeCounts[cmHints] = 0) and (LWholeCounts[cmScoring] = 0) and
      (LWholeCounts[cmWfc] = 6) and (LEarlyCounts[cmWfc] = 0) and
      (LWholeCounts[cmWfcSpatial] = 6),
      'Framed continue/stop suite did not separate WFC from hints/scoring');
  finally
    LStore.Free;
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
  CheckCloudLattice;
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
  CheckCloudEndToEnd;
  CheckSequenceCloudWfc;
  CheckStoppingAndRepetition;
  CheckFramedCloudContinueStop(LRoot);
  CheckMass;
  CheckContinuation(LRoot);
  CheckCycle(LRoot);
  CheckEmpty(LRoot);
  CheckWideIsland(LRoot);
  WriteLn('PASS iterative WFC collapse');
end.
