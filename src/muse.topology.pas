(*
Copyright (c) 2026 mr-highball
SPDX-License-Identifier: LicenseRef-Muse-NC-1.0
Muse - noncommercial research and use with attribution.
Commercial use requires written permission. See LICENSE and NOTICE.md.
*)
unit muse.topology;

{$mode delphi}
{$H+}

interface

uses
  muse.model,
  muse.lookup;

const
  MaximumTopologyItems = 4096;
  MaximumTopologyEdges = 65536;

type
  TTopologyKind = (tkIsland, tkCloud);

  TTopologyItem = record
    Kind: TTopologyKind;
    Id: Cardinal;
    Grounding: Double;
    Density: Double;
    Reliability: Double;
    Proximity: Double;
  end;
  TTopologyItems = array of TTopologyItem;

  TActiveTopology = record
    Items: TTopologyItems;
    IslandCount: Integer;
    CloudCount: Integer;
    IslandLinks: Integer;
    CloudLinks: Integer;
    Limited: Boolean;
  end;

function ActiveTopology(const AActive: TActivation; const AInputLength: Integer;
  const AMask: TBridgeMask; const ACloudMask: TCloudMask): TActiveTopology;

implementation

uses
  Math,
  muse.evaluation,
  muse.spatial;

const
  CGroundingAttenuation = 0.75;
  CPositionScale = 1000000.0;
  CMaximumTopologyHashBuckets = 131071;
  CMaximumEdgeInspections = MaximumTopologyEdges * 2;
  CMaximumHeapEntries = MaximumTopologyEdges + MaximumTopologyItems;

type
  TTopologyEdge = record
    Source: Integer;
    Target: Integer;
    Reliability: Double;
    Counted: Boolean;
    NextFromSource: Integer;
    NextFromTarget: Integer;
    NextHash: Integer;
  end;
  TTopologyEdges = array of TTopologyEdge;
  TTopologyEdgeKey = record
    Kind: TTopologyKind;
    SourceId: Cardinal;
    TargetKind: TTopologyKind;
    TargetId: Cardinal;
    Cue: RawByteString;
    Given: RawByteString;
    Value: RawByteString;
    Condition: Cardinal;
    Scope: TCloudLinkScope;
  end;
  TTopologyEdgeKeys = array of TTopologyEdgeKey;
  TNeighborKey = record
    Left: Integer;
    Right: Integer;
    NextHash: Integer;
  end;
  TNeighborKeys = array of TNeighborKey;

function ClampUnit(const AValue: Double): Double;
begin
  if AValue <= 0 then
  begin
    Exit(0);
  end;
  if AValue >= 1 then
  begin
    Exit(1);
  end;
  Result := AValue;
end;

function ActiveTopology(const AActive: TActivation; const AInputLength: Integer;
  const AMask: TBridgeMask; const ACloudMask: TCloudMask): TActiveTopology;
var
  LTopology: TActiveTopology;
  LEdges: TTopologyEdges;
  LKeys: TTopologyEdgeKeys;
  LNeighbors: TNeighborKeys;
  LPositions: array of TIslandPosition;
  LDirect: array of Double;
  LReliabilitySums: array of Double;
  LReliabilityCounts: array of Integer;
  LDegrees: array of Integer;
  LComponentSizes: array of Integer;
  LAdjacency: array of Integer;
  LVisited: array of Boolean;
  LEdgeBuckets: array of Integer;
  LNeighborBuckets: array of Integer;
  LItemBuckets: array of Integer;
  LItemNext: array of Integer;
  LSequenceMasked: array of Boolean;
  LHeapItems: array of Integer;
  LHeapValues: array of Double;
  LQueue: array of Integer;
  LComponent: array of Integer;
  LHeapCount: Integer;
  LHashBucketCount: Integer;
  LItemCount: Integer;
  LEdgeCount: Integer;
  LNeighborCount: Integer;
  LEdgeAttempts: Integer;
  LStopEdges: Boolean;
  LIndex: Integer;
  LOther: Integer;
  LSource: Integer;
  LTarget: Integer;
  LBest: Integer;
  LEdgeIndex: Integer;
  LInputLength: Integer;
  LOverlap: Integer;
  LStart: Integer;
  LEnd: Integer;
  LSeed: Double;
  LCandidate: Double;
  LMinimumDistance: Integer;
  LHasInputPosition: Boolean;
  LInputX: Int64;
  LInputY: Int64;
  LInputZ: Int64;
  LInputPositions: Integer;
  LInputCentroid: TIslandPosition;
  LIsland: TMuseIsland;
  LLink: TIslandLink;
  LCloud: TMuseCloud;
  LCloudLink: TCloudLink;
  LMember: TCloudMember;
  LEvent: TReadEvent;
  LHypothesis: TCloudHypothesis;

  function MixHash(const AHash, AValue: QWord): QWord;
  begin
    Result := (((AHash mod QWord(LHashBucketCount)) * 257) +
      (AValue mod QWord(LHashBucketCount))) mod QWord(LHashBucketCount);
  end;

  function HashBytes(const AHash: QWord; const AValue: RawByteString): QWord;
  var
    K: Integer;
  begin
    Result := AHash;
    for K := 1 to Length(AValue) do
    begin
      Result := MixHash(Result, Byte(AValue[K]));
    end;
    Result := MixHash(Result, Cardinal(Length(AValue)));
  end;

  function KeyHash(const AKey: TTopologyEdgeKey): QWord;
  begin
    Result := 2166136261 mod QWord(LHashBucketCount);
    Result := MixHash(Result, Ord(AKey.Kind));
    Result := MixHash(Result, AKey.SourceId);
    Result := MixHash(Result, Ord(AKey.TargetKind));
    Result := MixHash(Result, AKey.TargetId);
    Result := HashBytes(Result, AKey.Cue);
    Result := HashBytes(Result, AKey.Given);
    Result := HashBytes(Result, AKey.Value);
    Result := MixHash(Result, AKey.Condition);
    Result := MixHash(Result, Ord(AKey.Scope));
  end;

  function FindItem(const AKind: TTopologyKind; const AId: Cardinal): Integer;
  var
    K: Integer;
    LBucket: Integer;
  begin
    LBucket := Integer(MixHash(Ord(AKind) + 1, AId));
    K := LItemBuckets[LBucket];
    while K >= 0 do
    begin
      if (LTopology.Items[K].Kind = AKind) and
        (LTopology.Items[K].Id = AId) then
      begin
        Exit(K);
      end;
      K := LItemNext[K];
    end;
    Result := -1;
  end;

  procedure AddItem(const AKind: TTopologyKind; const AId: Cardinal;
    const APosition: TIslandPosition);
  var
    K: Integer;
    LBucket: Integer;
  begin
    if (AId = 0) or (FindItem(AKind, AId) >= 0) then
    begin
      Exit;
    end;
    if LItemCount >= Length(LTopology.Items) then
    begin
      LTopology.Limited := True;
      Exit;
    end;
    K := LItemCount;
    Inc(LItemCount);
    LTopology.Items[K].Kind := AKind;
    LTopology.Items[K].Id := AId;
    LBucket := Integer(MixHash(Ord(AKind) + 1, AId));
    LItemNext[K] := LItemBuckets[LBucket];
    LItemBuckets[LBucket] := K;
    LPositions[K] := APosition;
  end;

  function SameKey(const ALeft, ARight: TTopologyEdgeKey): Boolean;
  begin
    Result := (ALeft.Kind = ARight.Kind) and
      (ALeft.SourceId = ARight.SourceId) and
      (ALeft.TargetKind = ARight.TargetKind) and
      (ALeft.TargetId = ARight.TargetId) and
      (ALeft.Cue = ARight.Cue) and (ALeft.Given = ARight.Given) and
      (ALeft.Value = ARight.Value) and
      (ALeft.Condition = ARight.Condition) and
      (ALeft.Scope = ARight.Scope);
  end;

  procedure AddEdge(const AKey: TTopologyEdgeKey; const AReliability: Double;
    const ACounted: Boolean);
  var
    K: Integer;
    LEdge: Integer;
    LBucket: Integer;
    LLeft: Integer;
    LRight: Integer;
    LNeighbor: Integer;
  begin
    if (AKey.SourceId = 0) or (AKey.TargetId = 0) then
    begin
      Exit;
    end;
    LSource := FindItem(AKey.Kind, AKey.SourceId);
    LTarget := FindItem(AKey.TargetKind, AKey.TargetId);
    if (LSource < 0) or (LTarget < 0) or (LSource = LTarget) then
    begin
      Exit;
    end;
    LBucket := Integer(KeyHash(AKey));
    K := LEdgeBuckets[LBucket];
    while K >= 0 do
    begin
      if SameKey(LKeys[K], AKey) then
      begin
        Exit;
      end;
      K := LEdges[K].NextHash;
    end;
    if LEdgeCount >= MaximumTopologyEdges then
    begin
      LTopology.Limited := True;
      LStopEdges := True;
      Exit;
    end;
    { Grow together. Each new distinct neighbor pair requires a new edge,
      but several directed links can share a single pair. }
    LEdge := LEdgeCount;
    if LEdge = Length(LEdges) then
    begin
      SetLength(LEdges, Min(MaximumTopologyEdges, Max(16, 2 * LEdge)));
      SetLength(LKeys, Length(LEdges));
      SetLength(LNeighbors, Length(LEdges));
    end;
    Inc(LEdgeCount);
    LKeys[LEdge] := AKey;
    LEdges[LEdge].Source := LSource;
    LEdges[LEdge].Target := LTarget;
    LEdges[LEdge].Reliability := ClampUnit(AReliability);
    LEdges[LEdge].Counted := ACounted;
    LEdges[LEdge].NextFromSource := LAdjacency[LSource];
    LEdges[LEdge].NextFromTarget := LAdjacency[LTarget];
    LEdges[LEdge].NextHash := LEdgeBuckets[LBucket];
    LAdjacency[LSource] := LEdge;
    LAdjacency[LTarget] := LEdge;
    LEdgeBuckets[LBucket] := LEdge;
    LLeft := Min(LSource, LTarget);
    LRight := Max(LSource, LTarget);
    LBucket := Integer((MixHash(QWord(LLeft + 1), QWord(LRight + 1))) mod
      LHashBucketCount);
    LNeighbor := LNeighborBuckets[LBucket];
    while LNeighbor >= 0 do
    begin
      if (LNeighbors[LNeighbor].Left = LLeft) and
        (LNeighbors[LNeighbor].Right = LRight) then
      begin
        Exit;
      end;
      LNeighbor := LNeighbors[LNeighbor].NextHash;
    end;
    LNeighbor := LNeighborCount;
    Inc(LNeighborCount);
    LNeighbors[LNeighbor].Left := LLeft;
    LNeighbors[LNeighbor].Right := LRight;
    LNeighbors[LNeighbor].NextHash := LNeighborBuckets[LBucket];
    LNeighborBuckets[LBucket] := LNeighbor;
    Inc(LDegrees[LLeft]);
    Inc(LDegrees[LRight]);
  end;

  function InspectEdge: Boolean;
  begin
    Inc(LEdgeAttempts);
    Result := LEdgeAttempts <= CMaximumEdgeInspections;
    if not Result then
    begin
      LTopology.Limited := True;
      LStopEdges := True;
    end;
  end;

  procedure HeapPush(const AItem: Integer; const AValue: Double);
  var
    K: Integer;
    LParent: Integer;
  begin
    if LHeapCount >= Length(LHeapItems) then
    begin
      LTopology.Limited := True;
      Exit;
    end;
    K := LHeapCount;
    Inc(LHeapCount);
    while K > 0 do
    begin
      LParent := (K - 1) div 2;
      if (LHeapValues[LParent] > AValue) or
        ((LHeapValues[LParent] = AValue) and
        (LHeapItems[LParent] <= AItem)) then
      begin
        Break;
      end;
      LHeapItems[K] := LHeapItems[LParent];
      LHeapValues[K] := LHeapValues[LParent];
      K := LParent;
    end;
    LHeapItems[K] := AItem;
    LHeapValues[K] := AValue;
  end;

  function HeapPop(out AValue: Double): Integer;
  var
    K: Integer;
    LChild: Integer;
    LItem: Integer;
    LValue: Double;
  begin
    Result := LHeapItems[0];
    AValue := LHeapValues[0];
    Dec(LHeapCount);
    if LHeapCount = 0 then
    begin
      Exit;
    end;
    LItem := LHeapItems[LHeapCount];
    LValue := LHeapValues[LHeapCount];
    K := 0;
    while True do
    begin
      LChild := K * 2 + 1;
      if LChild >= LHeapCount then
      begin
        Break;
      end;
      if (LChild + 1 < LHeapCount) and
        ((LHeapValues[LChild + 1] > LHeapValues[LChild]) or
        ((LHeapValues[LChild + 1] = LHeapValues[LChild]) and
        (LHeapItems[LChild + 1] < LHeapItems[LChild]))) then
      begin
        Inc(LChild);
      end;
      if (LValue > LHeapValues[LChild]) or
        ((LValue = LHeapValues[LChild]) and
        (LItem <= LHeapItems[LChild])) then
      begin
        Break;
      end;
      LHeapItems[K] := LHeapItems[LChild];
      LHeapValues[K] := LHeapValues[LChild];
      K := LChild;
    end;
    LHeapItems[K] := LItem;
    LHeapValues[K] := LValue;
  end;

  function IslandLinkKey(const AIsland: TMuseIsland;
    const ALink: TIslandLink): TTopologyEdgeKey;
  begin
    Result := Default(TTopologyEdgeKey);
    Result.Kind := tkIsland;
    Result.SourceId := AIsland.Id;
    Result.TargetKind := tkIsland;
    Result.TargetId := ALink.Target;
    Result.Cue := ALink.Cue;
    Result.Given := ALink.Given;
    Result.Value := ALink.Value;
  end;

  function CloudLinkKey(const ACloud: TMuseCloud;
    const ALink: TCloudLink): TTopologyEdgeKey;
  begin
    Result := Default(TTopologyEdgeKey);
    Result.Kind := tkCloud;
    Result.SourceId := ACloud.Id;
    if ALink.TargetCloud <> 0 then
    begin
      Result.TargetKind := tkCloud;
      Result.TargetId := ALink.TargetCloud;
    end
    else
    begin
      Result.TargetKind := tkIsland;
      Result.TargetId := ALink.TargetIsland;
    end;
    Result.Value := ALink.TargetSpan;
    Result.Condition := ALink.ConditionCloud;
    Result.Scope := ALink.Scope;
  end;

  function MemberKey(const ACloud: TMuseCloud;
    const AMember: TCloudMember): TTopologyEdgeKey;
  begin
    Result := Default(TTopologyEdgeKey);
    Result.Kind := tkCloud;
    Result.SourceId := ACloud.Id;
    Result.TargetKind := tkIsland;
    Result.TargetId := AMember.IslandId;
    Result.Value := AMember.Span;
    Result.Condition := Cardinal(AMember.Ordinal + 1);
  end;

  function CloudReliability(const ALink: TCloudLink): Double;
  var
    LTrials: Double;
  begin
    if (ALink.Support <= 0) or (ALink.Conflict < 0) or (ALink.Trials < 0) then
    begin
      Exit(0);
    end;
    LTrials := Max(Double(ALink.Trials),
      Double(ALink.Support) + ALink.Conflict);
    Result := ClampUnit(ALink.Support / Max(1.0, LTrials));
  end;

  function MemberReliability(const AMember: TCloudMember): Double;
  begin
    if (AMember.Support <= 0) or (AMember.Trials <= 0) then
    begin
      Exit(0);
    end;
    Result := ClampUnit(AMember.Support / Double(AMember.Trials));
  end;

begin
  LTopology := Default(TActiveTopology);
  LTopology.Limited := AActive.Limited or AActive.Clouds.Limited;
  LEdges := nil;
  LKeys := nil;
  LNeighbors := nil;
  LItemCount := 0;
  LEdgeCount := 0;
  LNeighborCount := 0;
  LEdgeAttempts := 0;
  LStopEdges := False;
  SetLength(LTopology.Items, Integer(Min(Int64(MaximumTopologyItems),
    Int64(Length(AActive.Islands)) + Length(AActive.Clouds.Clouds))));
  SetLength(LPositions, Length(LTopology.Items));
  SetLength(LItemNext, Length(LTopology.Items));
  LHashBucketCount := Integer(Min(Int64(CMaximumTopologyHashBuckets),
    Max(Int64(17), Int64(Length(AActive.Islands)) * 32 +
    Int64(Length(AActive.Clouds.Clouds)) * 32 + 1)));
  SetLength(LEdgeBuckets, LHashBucketCount);
  SetLength(LNeighborBuckets, LHashBucketCount);
  SetLength(LItemBuckets, LHashBucketCount);
  for LIndex := 0 to LHashBucketCount - 1 do
  begin
    LEdgeBuckets[LIndex] := -1;
    LNeighborBuckets[LIndex] := -1;
    LItemBuckets[LIndex] := -1;
  end;
  for LIsland in AActive.Islands do
  begin
    AddItem(tkIsland, LIsland.Id, LIsland.Position);
  end;
  for LCloud in AActive.Clouds.Clouds do
  begin
    AddItem(tkCloud, LCloud.Id, LCloud.Position);
  end;
  SetLength(LTopology.Items, LItemCount);
  for LIndex := 0 to High(LTopology.Items) do
  begin
    if LTopology.Items[LIndex].Kind = tkIsland then
    begin
      Inc(LTopology.IslandCount);
    end
    else
    begin
      Inc(LTopology.CloudCount);
    end;
  end;
  SetLength(LDirect, Length(LTopology.Items));
  SetLength(LReliabilitySums, Length(LTopology.Items));
  SetLength(LReliabilityCounts, Length(LTopology.Items));
  SetLength(LDegrees, Length(LTopology.Items));
  SetLength(LComponentSizes, Length(LTopology.Items));
  SetLength(LAdjacency, Length(LTopology.Items));
  SetLength(LVisited, Length(LTopology.Items));
  SetLength(LSequenceMasked, Length(LTopology.Items));
  SetLength(LQueue, Length(LTopology.Items));
  SetLength(LComponent, Length(LTopology.Items));
  for LIndex := 0 to High(LAdjacency) do
  begin
    LAdjacency[LIndex] := -1;
  end;
  for LCloud in AActive.Clouds.Clouds do
  begin
    LIndex := FindItem(tkCloud, LCloud.Id);
    if LIndex >= 0 then
    begin
      LSequenceMasked[LIndex] :=
        (LCloud.Kind in [ckSequence, ckHybrid]) and
        CloudSequenceMasked(LCloud.Id, ACloudMask);
    end;
  end;

  for LIsland in AActive.Islands do
  begin
    for LLink in LIsland.Links do
    begin
      if not InspectEdge then
      begin
        Break;
      end;
      if (AMask.FromId = LIsland.Id) and (AMask.ToId = LLink.Target) then
      begin
        Continue;
      end;
      AddEdge(IslandLinkKey(LIsland, LLink), Strength(LLink), True);
      if LStopEdges then
      begin
        Break;
      end;
    end;
    if LStopEdges then
    begin
      Break;
    end;
  end;
  if not LStopEdges then
  begin
    for LCloud in AActive.Clouds.Clouds do
    begin
      for LCloudLink in LCloud.Links do
      begin
        if not InspectEdge then
        begin
          Break;
        end;
        if CloudLinkMasked(LCloud.Id, LCloudLink, ACloudMask) then
        begin
          Continue;
        end;
        AddEdge(CloudLinkKey(LCloud, LCloudLink),
          CloudReliability(LCloudLink), True);
        if LStopEdges then
        begin
          Break;
        end;
      end;
      if LStopEdges then
      begin
        Break;
      end;
      for LMember in LCloud.Members do
      begin
        if not InspectEdge then
        begin
          Break;
        end;
        LSource := FindItem(tkCloud, LCloud.Id);
        if (LSource >= 0) and LSequenceMasked[LSource] then
        begin
          Break;
        end;
        AddEdge(MemberKey(LCloud, LMember), MemberReliability(LMember), False);
        if LStopEdges then
        begin
          Break;
        end;
      end;
      if LStopEdges then
      begin
        Break;
      end;
    end;
  end;

  for LEdgeIndex := 0 to LEdgeCount - 1 do
  begin
    LSource := LEdges[LEdgeIndex].Source;
    LTarget := LEdges[LEdgeIndex].Target;
    LReliabilitySums[LSource] := LReliabilitySums[LSource] +
      LEdges[LEdgeIndex].Reliability;
    LReliabilitySums[LTarget] := LReliabilitySums[LTarget] +
      LEdges[LEdgeIndex].Reliability;
    Inc(LReliabilityCounts[LSource]);
    Inc(LReliabilityCounts[LTarget]);
    if LEdges[LEdgeIndex].Counted then
    begin
      if LTopology.Items[LSource].Kind = tkIsland then
      begin
        Inc(LTopology.IslandLinks);
      end
      else
      begin
        Inc(LTopology.CloudLinks);
      end;
    end;
  end;

  LInputLength := Max(0, AInputLength);
  for LEvent in AActive.Events do
  begin
    if (LEvent.Cause <> rcPrompt) or (LEvent.Action <> raMatched) or
      (LEvent.Offset < 0) or (LEvent.Span = '') then
    begin
      Continue;
    end;
    LIndex := FindItem(tkIsland, LEvent.Island);
    if LIndex < 0 then
    begin
      Continue;
    end;
    LStart := LEvent.Offset;
    LEnd := LStart + Length(LEvent.Span);
    LOverlap := Max(0, Min(LEnd, LInputLength) - LStart);
    if LOverlap > 0 then
    begin
      LSeed := LOverlap / Double(Length(LEvent.Span));
      LDirect[LIndex] := Max(LDirect[LIndex], ClampUnit(LSeed));
    end;
  end;
  for LHypothesis in AActive.Clouds.Hypotheses do
  begin
    if (LHypothesis.Cause <> ccPrompt) or
      (LHypothesis.MatchedBytes <= 0) then
    begin
      Continue;
    end;
    LIndex := FindItem(tkCloud, LHypothesis.CloudId);
    if (LIndex < 0) or LSequenceMasked[LIndex] then
    begin
      Continue;
    end;
    LEnd := LHypothesis.EndOffset;
    LStart := LEnd - LHypothesis.MatchedBytes;
    LOverlap := Max(0, Min(LEnd, LInputLength) - Max(0, LStart));
    if LOverlap > 0 then
    begin
      LSeed := ClampUnit(LHypothesis.Score) *
        (LOverlap / Double(LHypothesis.MatchedBytes));
      LDirect[LIndex] := Max(LDirect[LIndex], ClampUnit(LSeed));
    end;
  end;
  for LIndex := 0 to High(LTopology.Items) do
  begin
    LTopology.Items[LIndex].Grounding := LDirect[LIndex];
  end;

  { A maximum-product traversal lets newly activated output nodes inherit
    attenuated input grounding without rewarding cycles or repeated edges. }
  SetLength(LHeapItems, Max(1, Min(CMaximumHeapEntries,
    LEdgeCount + Length(LTopology.Items))));
  SetLength(LHeapValues, Length(LHeapItems));
  LHeapCount := 0;
  for LIndex := 0 to High(LTopology.Items) do
  begin
    if LTopology.Items[LIndex].Grounding > 0 then
    begin
      HeapPush(LIndex, LTopology.Items[LIndex].Grounding);
    end;
  end;
  while LHeapCount > 0 do
  begin
    LBest := HeapPop(LSeed);
    if LVisited[LBest] or
      (LSeed < LTopology.Items[LBest].Grounding) then
    begin
      Continue;
    end;
    LVisited[LBest] := True;
    LEdgeIndex := LAdjacency[LBest];
    while LEdgeIndex >= 0 do
    begin
      if LEdges[LEdgeIndex].Source = LBest then
      begin
        LTarget := LEdges[LEdgeIndex].Target;
        LOther := LEdges[LEdgeIndex].NextFromSource;
      end
      else
      begin
        LTarget := LEdges[LEdgeIndex].Source;
        LOther := LEdges[LEdgeIndex].NextFromTarget;
      end;
      if not LVisited[LTarget] then
      begin
        LCandidate := LTopology.Items[LBest].Grounding *
          LEdges[LEdgeIndex].Reliability * CGroundingAttenuation;
        if LCandidate > LTopology.Items[LTarget].Grounding then
        begin
          LTopology.Items[LTarget].Grounding := ClampUnit(LCandidate);
          HeapPush(LTarget, LTopology.Items[LTarget].Grounding);
        end;
      end;
      LEdgeIndex := LOther;
    end;
  end;

  { Component-local density prevents unrelated disconnected activations from
    diluting the connected evidence that a provider is evaluating. }
  if Length(LVisited) > 0 then
  begin
    FillChar(LVisited[0], Length(LVisited) * SizeOf(Boolean), 0);
  end;
  LInputX := 0;
  LInputY := 0;
  LInputZ := 0;
  LInputPositions := 0;
  for LIndex := 0 to High(LTopology.Items) do
  begin
    if (LDirect[LIndex] > 0) and LPositions[LIndex].Placed then
    begin
      Inc(LInputX, LPositions[LIndex].X);
      Inc(LInputY, LPositions[LIndex].Y);
      Inc(LInputZ, LPositions[LIndex].Z);
      Inc(LInputPositions);
    end;
  end;
  LInputCentroid := Default(TIslandPosition);
  if LInputPositions > 0 then
  begin
    LInputCentroid.X := Integer(LInputX div LInputPositions);
    LInputCentroid.Y := Integer(LInputY div LInputPositions);
    LInputCentroid.Z := Integer(LInputZ div LInputPositions);
    LInputCentroid.Placed := True;
  end;
  for LIndex := 0 to High(LTopology.Items) do
  begin
    if not LVisited[LIndex] then
    begin
      LStart := 0;
      LEnd := 1;
      LQueue[0] := LIndex;
      LVisited[LIndex] := True;
      LOverlap := 0;
      while LStart < LEnd do
      begin
        LSource := LQueue[LStart];
        Inc(LStart);
        LComponent[LOverlap] := LSource;
        Inc(LOverlap);
        LEdgeIndex := LAdjacency[LSource];
        while LEdgeIndex >= 0 do
        begin
          if LEdges[LEdgeIndex].Source = LSource then
          begin
            LTarget := LEdges[LEdgeIndex].Target;
            LOther := LEdges[LEdgeIndex].NextFromSource;
          end
          else
          begin
            LTarget := LEdges[LEdgeIndex].Source;
            LOther := LEdges[LEdgeIndex].NextFromTarget;
          end;
          if not LVisited[LTarget] then
          begin
            LVisited[LTarget] := True;
            LQueue[LEnd] := LTarget;
            Inc(LEnd);
          end;
          LEdgeIndex := LOther;
        end;
      end;
      for LOther := 0 to LOverlap - 1 do
      begin
        LComponentSizes[LComponent[LOther]] := LOverlap;
      end;
    end;
  end;
  for LIndex := 0 to High(LTopology.Items) do
  begin
    if LComponentSizes[LIndex] > 1 then
    begin
      LTopology.Items[LIndex].Density := ClampUnit(
        LDegrees[LIndex] / Double(LComponentSizes[LIndex] - 1));
    end;
    if LReliabilityCounts[LIndex] > 0 then
    begin
      LTopology.Items[LIndex].Reliability := ClampUnit(
        LReliabilitySums[LIndex] / LReliabilityCounts[LIndex]);
    end;
    if not LPositions[LIndex].Placed then
    begin
      LTopology.Items[LIndex].Proximity := 1;
      Continue;
    end;
    LHasInputPosition := LInputCentroid.Placed;
    if LDirect[LIndex] > 0 then
    begin
      LMinimumDistance := 0;
    end
    else if LHasInputPosition then
    begin
      LMinimumDistance := IslandDistance(LPositions[LIndex], LInputCentroid);
    end;
    if LHasInputPosition then
    begin
      LTopology.Items[LIndex].Proximity := ClampUnit(
        1.0 / (1.0 + LMinimumDistance / CPositionScale));
    end;
    if not LHasInputPosition then
    begin
      LTopology.Items[LIndex].Proximity := 1;
    end;
  end;
  Result := LTopology;
end;

end.
