(*
Copyright (c) 2026 mr-highball
SPDX-License-Identifier: LicenseRef-Muse-NC-1.0
Muse - noncommercial research and use with attribution.
Commercial use requires written permission. See LICENSE and NOTICE.md.
*)
program MuseGrounding;

{$mode delphi}
{$H+}

uses
  {$IFDEF UNIX}
  cthreads,
  {$ENDIF}
  Math,
  SysUtils,
  muse.lookup,
  muse.model,
  muse.topology;

procedure Check(const ACondition: Boolean; const AMessage: String);
begin
  if not ACondition then
  begin
    raise Exception.Create(AMessage);
  end;
end;

function Placed(const AX: Integer): TIslandPosition;
begin
  Result := Default(TIslandPosition);
  Result.X := AX;
  Result.Placed := True;
end;

function Island(const AId: Cardinal; const AX: Integer): TMuseIsland;
begin
  Result := Default(TMuseIsland);
  Result.Id := AId;
  Result.Position := Placed(AX);
end;

function Link(const ATarget: Cardinal; const ACue, AValue: RawByteString;
  const ASupport, AConflict: Int64): TIslandLink;
begin
  Result := Default(TIslandLink);
  Result.Target := ATarget;
  Result.Cue := ACue;
  Result.Value := AValue;
  Result.Support := ASupport;
  Result.Conflict := AConflict;
end;

function ItemIndex(const ATopology: TActiveTopology;
  const AKind: TTopologyKind; const AId: Cardinal): Integer;
var
  LIndex: Integer;
begin
  for LIndex := 0 to High(ATopology.Items) do
  begin
    if (ATopology.Items[LIndex].Kind = AKind) and
      (ATopology.Items[LIndex].Id = AId) then
    begin
      Exit(LIndex);
    end;
  end;
  Result := -1;
end;

procedure CheckUnitMetrics(const ATopology: TActiveTopology);
var
  LItem: TTopologyItem;
begin
  for LItem in ATopology.Items do
  begin
    Check((LItem.Grounding >= 0) and (LItem.Grounding <= 1),
      'grounding outside unit interval');
    Check((LItem.Density >= 0) and (LItem.Density <= 1),
      'density outside unit interval');
    Check((LItem.Reliability >= 0) and (LItem.Reliability <= 1),
      'reliability outside unit interval');
    Check((LItem.Proximity >= 0) and (LItem.Proximity <= 1),
      'proximity outside unit interval');
  end;
end;

procedure TestIslandGrounding;
var
  LActive: TActivation;
  LMask: TBridgeMask;
  LCloudMask: TCloudMask;
  LTopology: TActiveTopology;
  LCached: TActiveTopology;
  LFirst: Integer;
  LSecond: Integer;
  LThird: Integer;
begin
  LActive := Default(TActivation);
  SetLength(LActive.Islands, 3);
  LActive.Islands[0] := Island(1, 0);
  LActive.Islands[1] := Island(2, 1000000);
  LActive.Islands[2] := Island(3, 2000000);
  SetLength(LActive.Islands[0].Links, 2);
  LActive.Islands[0].Links[0] := Link(2, 'a', 'b', 8, 2);
  LActive.Islands[0].Links[1] := LActive.Islands[0].Links[0];
  SetLength(LActive.Events, 2);
  LActive.Events[0].Cause := rcPrompt;
  LActive.Events[0].Action := raMatched;
  LActive.Events[0].Island := 1;
  LActive.Events[0].Span := 'a';
  LActive.Events[0].Offset := 0;
  LActive.Events[1].Cause := rcPrompt;
  LActive.Events[1].Action := raMatched;
  LActive.Events[1].Island := 3;
  LActive.Events[1].Span := 'z';
  LActive.Events[1].Offset := 1;

  LMask := Default(TBridgeMask);
  LCloudMask := Default(TCloudMask);
  LTopology := ActiveTopology(LActive, 1, LMask, LCloudMask);
  LCached := ActiveTopology(LActive, 1, LMask, LCloudMask);
  LFirst := ItemIndex(LTopology, tkIsland, 1);
  LSecond := ItemIndex(LTopology, tkIsland, 2);
  LThird := ItemIndex(LTopology, tkIsland, 3);
  Check(LTopology.IslandCount = 3, 'island count mismatch');
  Check(LTopology.IslandLinks = 1, 'duplicate island link was counted');
  Check(Abs(LTopology.Items[LFirst].Grounding - 1) < 1e-12,
    'input island did not receive direct grounding');
  Check(Abs(LTopology.Items[LSecond].Grounding - 0.6) < 1e-12,
    'linked output island did not receive attenuated grounding');
  Check(LTopology.Items[LThird].Grounding = 0,
    'output-only island received input grounding');
  Check(Abs(LTopology.Items[LSecond].Proximity - 0.5) < 1e-12,
    'spatial proximity mismatch');
  Check(LTopology.Items[LFirst].Grounding =
    LCached.Items[LFirst].Grounding, 'same activation changed topology');
  CheckUnitMetrics(LTopology);

  LMask.FromId := 1;
  LMask.ToId := 2;
  LTopology := ActiveTopology(LActive, 1, LMask, LCloudMask);
  LSecond := ItemIndex(LTopology, tkIsland, 2);
  Check(LTopology.IslandLinks = 0, 'masked island link was counted');
  Check(LTopology.Items[LSecond].Grounding = 0,
    'masked island link propagated grounding');
end;

procedure TestCloudGrounding;
var
  LActive: TActivation;
  LMask: TBridgeMask;
  LCloudMask: TCloudMask;
  LTopology: TActiveTopology;
  LCloud: Integer;
  LTarget: Integer;
begin
  LActive := Default(TActivation);
  SetLength(LActive.Islands, 2);
  LActive.Islands[0] := Island(1, 0);
  LActive.Islands[1] := Island(2, 1000000);
  LActive.Islands[1].Position.Placed := False;
  SetLength(LActive.Events, 1);
  LActive.Events[0].Cause := rcPrompt;
  LActive.Events[0].Action := raMatched;
  LActive.Events[0].Island := 1;
  LActive.Events[0].Span := 'a';
  LActive.Events[0].Offset := 0;
  SetLength(LActive.Clouds.Clouds, 1);
  LActive.Clouds.Clouds[0].Id := 10;
  LActive.Clouds.Clouds[0].Position := Placed(500000);
  SetLength(LActive.Clouds.Clouds[0].Members, 1);
  LActive.Clouds.Clouds[0].Members[0].IslandId := 1;
  LActive.Clouds.Clouds[0].Members[0].Span := 'a';
  LActive.Clouds.Clouds[0].Members[0].Support := 10;
  LActive.Clouds.Clouds[0].Members[0].Trials := 10;
  SetLength(LActive.Clouds.Clouds[0].Links, 2);
  LActive.Clouds.Clouds[0].Links[0].TargetIsland := 2;
  LActive.Clouds.Clouds[0].Links[0].TargetSpan := 'b';
  LActive.Clouds.Clouds[0].Links[0].Support := 9;
  LActive.Clouds.Clouds[0].Links[0].Conflict := 1;
  LActive.Clouds.Clouds[0].Links[0].Trials := 10;
  LActive.Clouds.Clouds[0].Links[1] :=
    LActive.Clouds.Clouds[0].Links[0];
  SetLength(LActive.Clouds.Hypotheses, 2);
  LActive.Clouds.Hypotheses[0].CloudId := 10;
  LActive.Clouds.Hypotheses[0].Cause := ccOutput;
  LActive.Clouds.Hypotheses[0].MatchedBytes := 1;
  LActive.Clouds.Hypotheses[0].EndOffset := 2;
  LActive.Clouds.Hypotheses[0].Score := 1;
  { A cached hypothesis for a cloud absent from Clouds is never an item. }
  LActive.Clouds.Hypotheses[1].CloudId := 99;
  LActive.Clouds.Hypotheses[1].Cause := ccPrompt;
  LActive.Clouds.Hypotheses[1].MatchedBytes := 1;
  LActive.Clouds.Hypotheses[1].EndOffset := 1;
  LActive.Clouds.Hypotheses[1].Score := 1;

  LMask := Default(TBridgeMask);
  LCloudMask := Default(TCloudMask);
  LTopology := ActiveTopology(LActive, 1, LMask, LCloudMask);
  LCloud := ItemIndex(LTopology, tkCloud, 10);
  LTarget := ItemIndex(LTopology, tkIsland, 2);
  Check(LTopology.CloudCount = 1, 'inactive cached cloud was admitted');
  Check(ItemIndex(LTopology, tkCloud, 99) < 0,
    'hypothesis-only cloud became active');
  Check(LTopology.CloudLinks = 1, 'duplicate cloud link was counted');
  Check(LTopology.Items[LCloud].Grounding > 0,
    'grounded cloud membership did not propagate');
  Check(LTopology.Items[LTarget].Grounding > 0,
    'cloud link did not ground newly activated island');
  Check(LTopology.Items[LTarget].Proximity = 1,
    'unplaced item proximity must be neutral');
  CheckUnitMetrics(LTopology);

  LCloudMask.FromCloudId := 10;
  LCloudMask.ToCloudId := 2;
  LTopology := ActiveTopology(LActive, 1, LMask, LCloudMask);
  LTarget := ItemIndex(LTopology, tkIsland, 2);
  Check(LTopology.CloudLinks = 0, 'masked cloud link was counted');
  Check(LTopology.Items[LTarget].Grounding = 0,
    'masked cloud link propagated grounding');

  LActive.Clouds.Clouds[0].Kind := ckSequence;
  LCloudMask.ToCloudId := 10;
  LTopology := ActiveTopology(LActive, 1, LMask, LCloudMask);
  LCloud := ItemIndex(LTopology, tkCloud, 10);
  Check(LTopology.Items[LCloud].Grounding = 0,
    'fully masked sequence retained membership grounding');
end;

procedure TestEdgeCapacity;
var
  LActive: TActivation;
  LIndex: Integer;
  LTopology: TActiveTopology;
begin
  LActive := Default(TActivation);
  SetLength(LActive.Islands, 3);
  LActive.Islands[0].Id := 1;
  LActive.Islands[1].Id := 2;
  LActive.Islands[2].Id := 2;
  SetLength(LActive.Islands[0].Links, MaximumTopologyEdges + 1);
  for LIndex := 0 to MaximumTopologyEdges do
  begin
    LActive.Islands[0].Links[LIndex] := Link(2, IntToStr(LIndex), 'x', 4, 0);
  end;
  LTopology := ActiveTopology(LActive, 0, Default(TBridgeMask), Default(TCloudMask));
  Check(LTopology.Limited, 'edge cap must report a partial topology');
  Check(LTopology.IslandLinks = MaximumTopologyEdges, 'edge cap counted spare storage');
  Check((Length(LTopology.Items) = 2) and (LTopology.IslandCount = 2),
    'duplicate island occupied an output slot');
  Check((LTopology.Items[0].Density = 1) and (LTopology.Items[1].Density = 1),
    'parallel links changed neighbor density');
end;

procedure TestDirectCloudAndBounds;
var
  LActive: TActivation;
  LMask: TBridgeMask;
  LCloudMask: TCloudMask;
  LTopology: TActiveTopology;
  LIndex: Integer;
begin
  LActive := Default(TActivation);
  SetLength(LActive.Clouds.Clouds, 1);
  LActive.Clouds.Clouds[0].Id := 20;
  SetLength(LActive.Clouds.Hypotheses, 1);
  LActive.Clouds.Hypotheses[0].CloudId := 20;
  LActive.Clouds.Hypotheses[0].Cause := ccPrompt;
  LActive.Clouds.Hypotheses[0].MatchedBytes := 1;
  LActive.Clouds.Hypotheses[0].EndOffset := 1;
  LActive.Clouds.Hypotheses[0].Score := 0.5;
  LMask := Default(TBridgeMask);
  LCloudMask := Default(TCloudMask);
  LTopology := ActiveTopology(LActive, 1, LMask, LCloudMask);
  Check(Abs(LTopology.Items[0].Grounding - 0.5) < 1e-12,
    'direct prompt cloud grounding mismatch');

  LActive := Default(TActivation);
  SetLength(LActive.Islands, 1);
  LActive.Islands[0] := Island(1, 500000);
  LTopology := ActiveTopology(LActive, 0, LMask, LCloudMask);
  Check(LTopology.Items[0].Proximity = 1,
    'placed island without input position was penalized');

  LActive := Default(TActivation);
  SetLength(LActive.Islands, MaximumTopologyItems + 3);
  for LIndex := 0 to High(LActive.Islands) do
  begin
    LActive.Islands[LIndex].Id := Cardinal(LIndex + 1);
  end;
  LTopology := ActiveTopology(LActive, 0, LMask, LCloudMask);
  Check(Length(LTopology.Items) = MaximumTopologyItems,
    'topology item cap mismatch');
  Check(LTopology.Limited, 'topology cap did not report limited');
  CheckUnitMetrics(LTopology);
end;

begin
  TestIslandGrounding;
  TestCloudGrounding;
  TestDirectCloudAndBounds;
  TestEdgeCapacity;
  WriteLn('PASS Muse active topology evidence');
end.
