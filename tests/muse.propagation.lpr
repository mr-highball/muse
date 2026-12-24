(*
Copyright (c) 2026 mr-highball
SPDX-License-Identifier: LicenseRef-Muse-NC-1.0
Muse - noncommercial research and use with attribution.
Commercial use requires written permission. See LICENSE and NOTICE.md.
*)
program MusePropagation;

{$mode delphi}
{$H+}

uses
  {$IFDEF UNIX}
  cthreads,
  {$ENDIF}
  SysUtils,
  muse.checks,
  muse.internal.collapse;

const
  SeedCount = 128;

type
  TIntervention = (piScoring, piFirst, piSecond, piShuffled, piJoint,
    piMasked, piRestored);
  TOrder = (poOriginal, poReversed);
  TResults = array[TIntervention, TOrder] of Integer;

procedure SetTransition(var AState: TPathState; const AIndex: Integer;
  const APrevious, ANext: Byte; const AWeight: Integer);
begin
  AState.CloudTransitions[AIndex].PrevState := APrevious;
  AState.CloudTransitions[AIndex].NextState := ANext;
  AState.CloudTransitions[AIndex].Weight := AWeight;
end;

procedure SetRoot(var AState: TPathState; const ATarget: Cardinal);
begin
  AState := Default(TPathState);
  AState.Parent := -1;
  AState.Layer := 0;
  AState.Source := 1;
  AState.Target := ATarget;
  AState.Weight := 0.5;
  SetLength(AState.CloudTransitions, 1);
  SetTransition(AState, 0, 0, 0, 1);
end;

procedure SetLeaf(var AState: TPathState; const AParent: Integer;
  const ASource, ATarget: Cardinal);
begin
  AState := Default(TPathState);
  AState.Parent := AParent;
  AState.Layer := 1;
  AState.Source := ASource;
  AState.Target := ATarget;
  AState.FollowsValue := True;
  AState.Terminal := True;
  AState.Weight := 0.5;
  SetLength(AState.CloudTransitions, 1);
  SetTransition(AState, 0, 0, 0, 1);
end;

procedure BuildFixture(const AFirstEnabled, ASecondEnabled, AShuffleSecond,
  AReverse: Boolean; out AStates: TPathStates; out ASupportedLeaf: Integer);
var
  LRivalRoot: Integer;
  LSupportedRoot: Integer;
begin
  SetLength(AStates, 4);
  if AReverse then
  begin
    LRivalRoot := 0;
    LSupportedRoot := 1;
    ASupportedLeaf := 3;
    SetRoot(AStates[LRivalRoot], 4);
    SetRoot(AStates[LSupportedRoot], 2);
    SetLeaf(AStates[2], LRivalRoot, 4, 5);
    SetLeaf(AStates[ASupportedLeaf], LSupportedRoot, 2, 3);
  end
  else
  begin
    LSupportedRoot := 0;
    LRivalRoot := 1;
    ASupportedLeaf := 2;
    SetRoot(AStates[LSupportedRoot], 2);
    SetRoot(AStates[LRivalRoot], 4);
    SetLeaf(AStates[ASupportedLeaf], LSupportedRoot, 2, 3);
    SetLeaf(AStates[3], LRivalRoot, 4, 5);
  end;

  if AFirstEnabled then
  begin
    SetLength(AStates[LSupportedRoot].CloudTransitions, 2);
    SetTransition(AStates[LSupportedRoot], 1, 1, 2, 1000000);
  end;
  if ASecondEnabled then
  begin
    SetLength(AStates[ASupportedLeaf].CloudTransitions, 2);
    if AShuffleSecond then
    begin
      SetTransition(AStates[ASupportedLeaf], 1, 9, 3, 1000000);
    end
    else
    begin
      SetTransition(AStates[ASupportedLeaf], 1, 2, 3, 1000000);
    end;
  end;
end;

function ResolveFixture(const ASeed: Cardinal;
  const AIntervention: TIntervention; const AReverse: Boolean;
  out ASupported: Boolean; out AClouds: TCloudStateArray): TCollapseState;
var
  LInitial: TCloudStateArray;
  LLeaf: Integer;
  LSaved: TCloudStepTransitions;
  LStates: TPathStates;
  LSupportedLeaf: Integer;
begin
  BuildFixture(not (AIntervention in [piScoring, piSecond]),
    not (AIntervention in [piScoring, piFirst]), AIntervention = piShuffled,
    AReverse, LStates, LSupportedLeaf);
  if AIntervention in [piMasked, piRestored] then
  begin
    LSaved := Copy(LStates[LSupportedLeaf].CloudTransitions);
    SetLength(LStates[LSupportedLeaf].CloudTransitions, 1);
    if AIntervention = piRestored then
    begin
      LStates[LSupportedLeaf].CloudTransitions := LSaved;
    end;
  end;
  LInitial := [0, 1];
  Result := CollapsePaths(LStates, LInitial, ASeed, 32, LLeaf, AClouds);
  ASupported := (Result = csResolved) and (LLeaf = LSupportedLeaf);
end;

function InterventionName(const AIntervention: TIntervention): String;
begin
  case AIntervention of
    piScoring: Result := 'scoring';
    piFirst: Result := 'first';
    piSecond: Result := 'second';
    piShuffled: Result := 'shuffled';
    piJoint: Result := 'joint';
    piMasked: Result := 'masked';
    piRestored: Result := 'restored';
  end;
end;

function OrderName(const AOrder: TOrder): String;
begin
  if AOrder = poOriginal then
  begin
    Result := 'original';
  end
  else
  begin
    Result := 'reversed';
  end;
end;

function SweepSeed(const AIndex: Cardinal): Cardinal;
begin
  { Consecutive small seeds explore a narrow interval of the first RNG draw. }
  Result := Cardinal((QWord(AIndex) * 2654435761) and $FFFFFFFF);
end;

function CountSupported(const AIntervention: TIntervention;
  const AOrder: TOrder; const ASpread: Boolean = True): Integer;
var
  LClouds: TCloudStateArray;
  LIndex: Cardinal;
  LSeed: Cardinal;
  LSupported: Boolean;
begin
  Result := 0;
  for LIndex := 0 to SeedCount - 1 do
  begin
    LSeed := SweepSeed(LIndex);
    if not ASpread then
    begin
      LSeed := LIndex;
    end;
    Check(ResolveFixture(LSeed, AIntervention, AOrder = poReversed,
      LSupported, LClouds) = csResolved,
      InterventionName(AIntervention) + ' did not resolve');
    if LSupported then
    begin
      Inc(Result);
      if AIntervention in [piJoint, piRestored] then
      begin
        Check((Length(LClouds) = 2) and (LClouds[0] = 2) and
          (LClouds[1] = 3), 'Joint result lost its relationship trace');
      end;
    end;
  end;
end;

procedure CheckReplay(const AOrder: TOrder);
var
  LClouds: TCloudStateArray;
  LFirst: Boolean;
  LJoint: Boolean;
  LMasked: Boolean;
  LRestored: Boolean;
  LIndex: Cardinal;
  LSeed: Cardinal;
begin
  for LIndex := 0 to SeedCount - 1 do
  begin
    LSeed := SweepSeed(LIndex);
    Check(ResolveFixture(LSeed, piJoint, AOrder = poReversed, LJoint,
      LClouds) = csResolved, 'Joint replay failed');
    Check(ResolveFixture(LSeed, piFirst, AOrder = poReversed, LFirst,
      LClouds) = csResolved, 'First-only replay failed');
    Check(ResolveFixture(LSeed, piMasked, AOrder = poReversed, LMasked,
      LClouds) = csResolved, 'Masked replay failed');
    Check(ResolveFixture(LSeed, piRestored, AOrder = poReversed, LRestored,
      LClouds) = csResolved, 'Restored replay failed');
    Check(LJoint = LRestored,
      'Restoring the second relationship changed deterministic replay');
    Check(LMasked = LFirst,
      'Masking the second relationship differed from first-only replay');
  end;
end;

procedure CheckSweep;
var
  LElapsed: QWord;
  LIntervention: TIntervention;
  LOrder: TOrder;
  LRepeat: Integer;
  LResults: TResults;
begin
  LElapsed := GetTickCount64;
  for LOrder := Low(TOrder) to High(TOrder) do
  begin
    WriteLn('TRACE consecutive-seed control order=', OrderName(LOrder),
      ' supported=', CountSupported(piScoring, LOrder, False), '/', SeedCount);
    for LIntervention := Low(TIntervention) to High(TIntervention) do
    begin
      LResults[LIntervention, LOrder] := CountSupported(LIntervention, LOrder);
      LRepeat := CountSupported(LIntervention, LOrder);
      Check(LRepeat = LResults[LIntervention, LOrder],
        'Repeated sweep changed a deterministic result');
      WriteLn('TRACE spread order=', OrderName(LOrder),
        ' intervention=', InterventionName(LIntervention),
        ' supported=', LResults[LIntervention, LOrder], '/', SeedCount);
    end;
    CheckReplay(LOrder);
    Check(LResults[piRestored, LOrder] = LResults[piJoint, LOrder],
      'Restored relationship did not reproduce the joint sweep');
    Check(LResults[piMasked, LOrder] = LResults[piFirst, LOrder],
      'Masking the second relationship differed from first-only control');
    Check(LResults[piShuffled, LOrder] = LResults[piScoring, LOrder],
      'Shuffled relationship changed the scoring-only distribution');
    Check(LResults[piFirst, LOrder] = LResults[piScoring, LOrder],
      'First relationship alone changed the scoring-only distribution');
    Check(LResults[piSecond, LOrder] = LResults[piScoring, LOrder],
      'Second relationship alone changed the scoring-only distribution');
  end;
  Check(LResults[piJoint, poOriginal] = LResults[piJoint, poReversed],
    'Proposal order changed joint support');
  Check((LResults[piJoint, poOriginal] = SeedCount) and
    (LResults[piJoint, poOriginal] + LResults[piJoint, poReversed] >
    LResults[piScoring, poOriginal] + LResults[piScoring, poReversed]),
    'Joint support did not improve the paired control');
  if LResults[piScoring, poOriginal] <> LResults[piScoring, poReversed] then
  begin
    WriteLn('Equal-score control changes with proposal order, ',
      LResults[piScoring, poOriginal], '/', SeedCount,
      ' versus ', LResults[piScoring, poReversed], '/', SeedCount);
  end;
  LElapsed := GetTickCount64 - LElapsed;
  WriteLn('PASS joint WFC propagation seeds=', SeedCount,
    ' orders=2 interventions=7 elapsed-ms=', LElapsed);
  WriteLn('Scope is a hand-built numeric fixture with two equal local weights.');
end;

begin
  CheckSweep;
end.
