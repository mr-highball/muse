(*
Copyright (c) 2026 mr-highball
SPDX-License-Identifier: LicenseRef-Muse-NC-1.0
Muse - noncommercial research and use with attribution.
Commercial use requires written permission. See LICENSE and NOTICE.md.
*)

unit muse.katoptron;

(*
  +------------------------------------------------------------------------+
  |  K A T O P T R O N     /     Reflection on output graphs               |
  +---------------------+--------------------------------------------------+
  |        .-----.      |  Use later evidence to reopen earlier cells.     |
  |      .'  //   '.    |  Collapse compatible edits together, replay      |
  |     /   //   /  \   |  stopping, then keep the better graph.           |
  |    |   //   /    |  |                                                  |
  |     \      /    /   |  Katoptron is Greek for mirror. Perseus          |
  |      '._______.'    |  looked at Medusa reflected in a shield.         |
  |          | |        |  The reflection gave him another view.           |
  |          |_|        |  Apollodorus, Library II.4.2.                    |
  +---------------------+--------------------------------------------------+
*)

{$mode delphi}
{$H+}

interface

uses
  muse.bia,
  muse.lynceus,
  muse.model,
  muse.generation,
  muse.termination,
  muse.themis,
  muse.themis.graph,
  muse.themis.links,
  muse.themis.stopping;

const
  MaximumReflectionPasses = 8;
  DefaultReflectionPasses = MaximumReflectionPasses;

type
  TReflectionReason = (krDisabled, krNoDraft, krStable, krRepeated, krNoGain,
    krConflict, krLimit, krUnsupported, krExhausted);
  TReflectionMeter = record
  private
    FBalance: Double;
    FPrevious: Integer;
    FCellLimit: Integer;
    FPeak: Double;
    FDepth: Integer;
  public
    procedure Start;
    property CellLimit: Integer read FCellLimit;
    function Allocate(const ALayout: TOutputIslands; const AChanges: Integer;
      const ATrace: TStopTrace;
      out AReading: TBiaReading): Integer;
  end;
  TKatoptronPass = record
    Before: RawByteString;
    Proposed: RawByteString;
    After: RawByteString;
    Layout: TOutputIslands;
    ScoreBefore: Double;
    ScoreAfter: Double;
    InputLinks: Integer;
    IslandLinks: Integer;
    CloudLinks: Integer;
    RemotePairs: Integer;
    FeedbackRegions: Integer;
    CellLimit: Integer;
    Selected: Integer;
    Energy: TBiaReading;
    Sites: Integer;
    Candidates: Integer;
    Changed: Integer;
    Accepted: Boolean;
  end;
  TKatoptronTrace = record
    Inspector: String;
    Passes: array of TKatoptronPass;
    Islands: Integer;
    Reopened: Integer;
    Reason: TReflectionReason;
  end;

{ The caller holds the bound engine lock. Links must still be activated
  for this prompt. The graph, judge, first pass and original provider
  lineage remain immutable. No reflected bytes are ever fed as training. }
function ReflectThemis(const AJudge: TThemis; const AGraph: TThemisGraph;
  const ALinks: TThemisLinks; const APrompt: RawByteString;
  const AHistory: TMuseSpans; const AOptions: TGenerationOptions;
  const ADraft: TReplyGraph; const AStopping: TThemisStopping;
  const AMaxPasses: Integer; out ATrace: TKatoptronTrace;
  out ASelected: TStopTrace; const AInspector: TInspectorClass = nil): TReplyGraph;

implementation

uses
  Math,
  SysUtils,
  muse.rank,
  muse.themis.types,
  muse.themis.generation,
  muse.internal.collapse,
  muse.internal.reflection;

const
  CMaxVariants = 6;
  CMaxBridge = 12;
  CMinGain = 1.0e-9;
  CContext = 24;

type
  TEdit = record
    Island: Integer;
    Value: RawByteString;
    Gain: Double;
  end;
  TEdits = array of TEdit;
  TDomainEntry = record
    Key: RawByteString;
    Choices: TThemisChoices;
  end;
  TReflection = class
  private
    FInspector: TInspectorClass;
    FDepth: Integer;
    FJudge: TThemis;
    FGraph: TThemisGraph;
    FLinks: TThemisLinks;
    FPrompt: RawByteString;
    FHistory: TMuseSpans;
    FExtent: Integer;
    FCache: array[0..2047] of TDomainEntry;
    FLayout: TOutputIslands;
    FEdits: TEdits;
    FSelected: TReflectionSelection;
    FLastVertex: Cardinal;
    FChanged: array of Boolean;
    FCurrent: RawByteString;
    FSupport: Double;
    FRanked: Integer;
    function Choices(const APrefix: RawByteString): TThemisChoices;
    function Measure(const AText: RawByteString; out AValue: Double;
      const ABuild: Boolean; var AReply: TReplyGraph): Boolean;
    procedure Split(const AReply: TReplyGraph);
    function Join(const AIndices: TReflectionSelection; out AChanges: Integer): RawByteString;
    procedure Relink(const AOld: TReplyGraph; var ANew: TReplyGraph);
    function ImprovesFlank(const ALeft, AOld, ANew, ARight: RawByteString): Boolean;
    procedure Propose(const AIsland: Integer; var APass: TKatoptronPass);
    function Resolve(const AOptions: TGenerationOptions; var APass: TKatoptronPass;
      out AReason: TReflectionReason): Boolean;
  end;

procedure TReflectionMeter.Start;
begin
  FBalance := 0;
  FPrevious := 0;
  FCellLimit := 0;
  FPeak := 0;
  FDepth := 0;
end;

function TracePower(const ATrace: TStopTrace): Double;
var
  LStep: TStopDecision;
  LVote: TStopVote;
  LReading: TBiaReading;
  LSum: Double;
  LCount: Integer;
begin
  Result := 0;
  for LStep in ATrace.Steps do
  begin
    { Bia already discounts repeated island/cloud activations, applies
      density and atlas scaling, and decays by byte depth. Count a family
      mean here so five configurations do not grant five energy pools. }
    LSum := 0;
    LCount := 0;
    for LVote in LStep.Votes do
    begin
      LReading := BiaReading(LVote);
      if LReading.Present then
      begin
        LSum := LSum + LReading.Recharge;
        Inc(LCount);
      end;
    end;
    if LCount > 0 then
    begin
      Result := Result + LSum / LCount;
    end;
  end;
end;

function TReflectionMeter.Allocate(const ALayout: TOutputIslands;
  const AChanges: Integer; const ATrace: TStopTrace;
  out AReading: TBiaReading): Integer;
var
  LCell: TOutputIsland;
  LOptions: TBiaOptions;
  LPower: Double;
  LDelta: Double;
  LUncertainty: Double;
  LDemand: Double;
  LRetention: Double;
  LSignal: Double;
begin
  AReading := Default(TBiaReading);
  FCellLimit := 0;
  if (Length(ALayout) = 0) or (FDepth >= MaximumReflectionPasses) then
  begin
    Exit(0);
  end;
  if (AChanges < 0) or (AChanges > FPrevious) then
  begin
    raise EArgumentOutOfRangeException.Create('Invalid previous edit count');
  end;
  LOptions := DefaultBiaOptions;
  LPower := TracePower(ATrace);
  LDelta := Max(0.0, LPower - FPeak);
  FPeak := Max(FPeak, LPower);
  LUncertainty := 0;
  for LCell in ALayout do
  begin
    LUncertainty := LUncertainty + EnsureRange(LCell.Uncertainty, 0.0, 1.0);
  end;
  LUncertainty := LUncertainty / Length(ALayout);
  { Logarithmic coverage for a confident graph. A less settled graph
    warrants a wider survey. Initialize the reserve once using the sum
    of a geometric series at Bia's ordinary rate of decay. }
  LDemand := Min(Min(Length(ALayout), MaximumReflectionSites),
    Log2(1.0 + Length(ALayout)) * (1 + 2 * Sqrt(LUncertainty)));
  if FDepth = 0 then
  begin
    FBalance := LDemand / (1 - LOptions.RechargeDecay);
  end;
  AReading.Present := True;
  AReading.EnergyBefore := FBalance;
  SettleBiaEnergy(AReading, FDepth, LDelta, 0,
    LOptions.MaximumRechargePerStep, LOptions.RechargeDecay);
  FCellLimit := Min(Length(ALayout), Min(MaximumReflectionSites,
    Ceil(LDemand + Sqrt(AReading.Recharge))));
  if FDepth > 0 then
  begin
    { Success, uncertainty and fresh credit slow the loss of breadth.
      A recharge can never reset the sweep or restore an earlier width. }
    LSignal := (AChanges / Max(1, FPrevious) + LUncertainty +
      AReading.Recharge / (1 + AReading.Recharge)) / 3;
    LRetention := Power(LOptions.RechargeDecay, 2 * (1 - LSignal));
    FCellLimit := Min(FCellLimit, Max(1, Min(FPrevious - 1,
      Round(FPrevious * LRetention))));
  end;
  Result := Min(FCellLimit, Floor(AReading.EnergyAfter));
  { Charge a full unit for each inspected cell, even when no legal
    change is found. Only this final settlement carries forward. }
  SettleBiaEnergy(AReading, FDepth, LDelta, Result,
    LOptions.MaximumRechargePerStep, LOptions.RechargeDecay);
  FBalance := AReading.EnergyAfter;
  FPrevious := Result;
  Inc(FDepth);
end;

function TReflection.Choices(const APrefix: RawByteString): TThemisChoices;
var
  LIndex: Integer;
  LKey: RawByteString;
  LSlot: Integer;
begin
  { This is the longest look-back used by the active links, including
    reuse. Short prompts also need the generated length to disambiguate
    context before 24 output bytes. Always confirm the entire key. }
  LKey := AnsiChar(Min(CContext, Length(APrefix) - Length(FPrompt))) +
    Copy(APrefix, Max(1, Length(APrefix) - CContext + 1), CContext);
  LSlot := 0;
  for LIndex := 1 to Length(LKey) do
  begin
    LSlot := (LSlot * 31 + Ord(LKey[LIndex])) and High(FCache);
  end;
  if FCache[LSlot].Key <> LKey then
  begin
    Result := FGraph.Choices(APrefix, True);
    if FLinks <> nil then
    begin
      Result := FLinks.Choices(APrefix, Result, True);
    end;
    FCache[LSlot].Key := LKey;
    FCache[LSlot].Choices := Result;
  end
  else
  begin
    Result := FCache[LSlot].Choices;
  end;
end;

function TReflection.Measure(const AText: RawByteString; out AValue: Double;
  const ABuild: Boolean; var AReply: TReplyGraph): Boolean;
var
  LChoices: TThemisChoices;
  LChoice: TThemisChoice;
  LFound: Boolean;
  LIndex: Integer;
  LItem: Integer;
  LLength: Integer;
  LNode: TReplyNode;
  LPrefix: RawByteString;
  LJudgment: Double;
  LEnd: Integer;
  LPrevious: Integer;
  LSupport: Double;
begin
  Result := False;
  AValue := 0;
  LLength := Length(AText);
  if (LLength < 1) or (LLength > FExtent) then
  begin
    Exit;
  end;
  LPrefix := FPrompt;
  LSupport := 0;
  if ABuild then
  begin
    AReply.Nodes := nil;
    SetLength(AReply.Nodes, LLength + 1);
    AReply.Nodes[LLength].Open := True;
    AReply.Nodes[LLength].Parent := LLength - 1;
    AReply.Output := AText;
    AReply.Rounds := LLength;
    AReply.Unresolved := 1;
    AReply.Uncertainty := 0;
  end;
  for LIndex := 1 to LLength do
  begin
    LChoices := Choices(LPrefix);
    LFound := False;
    for LChoice in LChoices do
    begin
      if LChoice.Value = Byte(AText[LIndex]) then
      begin
        LFound := True;
        Break;
      end;
    end;
    if not LFound or (LChoice.Probability <= 0) then
    begin
      Exit;
    end;
    LSupport := LSupport + Ln(LChoice.Probability);
    if ABuild then
    begin
      LNode := Default(TReplyNode);
      LNode.Value := AText[LIndex];
      LNode.Strength := LChoice.Probability;
      LNode.Parent := LIndex - 2;
      LNode.Cue := Copy(LPrefix, Length(LPrefix) - LChoice.Depth + 1, LChoice.Depth);
      SetLength(LNode.Domain, Length(LChoices));
      for LItem := 0 to High(LChoices) do
      begin
        LNode.Domain[LItem] := AnsiChar(LChoices[LItem].Value);
      end;
      AReply.Nodes[LIndex - 1] := LNode;
      AReply.Uncertainty := Max(AReply.Uncertainty, 1 - LNode.Strength);
    end;
    LPrefix := LPrefix + AText[LIndex];
  end;
  { Themis sees a bounded tail. Give every byte a vote in the comparison,
    including edits more than one scoring window from the end. }
  LJudgment := 0;
  LPrevious := 0;
  repeat
    LEnd := Min(LLength, LPrevious + ThemisWindow);
    LJudgment := LJudgment + (LEnd - LPrevious) * FJudge.Judge(
      FGraph.Frame(FPrompt, FHistory, BytePath(Copy(AText, 1, LEnd)), False));
    Inc(FRanked);
    LPrevious := LEnd;
  until LEnd = LLength;
  LJudgment := LJudgment / LLength;
  AValue := LJudgment + LSupport / LLength;
  if ABuild then
  begin
    AReply.Diagnostics.RankReward := LJudgment;
  end;
  Result := True;
end;

procedure TReflection.Split(const AReply: TReplyGraph);
var
  LIndex: Integer;
  LIsland: Integer;
  LWeak: Boolean;
  LNode: TReplyNode;
begin
  FLayout := nil;
  for LIndex := 0 to Length(AReply.Output) - 1 do
  begin
    LNode := AReply.Nodes[LIndex];
    { A local trough in learned support or loss of an established cue
      starts a new island. This uses no vocabulary, separator or codec. }
    LWeak := (LIndex > 0) and
      (((LNode.Strength < AReply.Nodes[LIndex - 1].Strength) and
        ((LIndex + 1 = Length(AReply.Output)) or
        (LNode.Strength <= AReply.Nodes[LIndex + 1].Strength))) or
       (Length(LNode.Cue) < Length(AReply.Nodes[LIndex - 1].Cue)));
    if (LIndex = 0) or LWeak then
    begin
      LIsland := Length(FLayout);
      SetLength(FLayout, LIsland + 1);
      FLayout[LIsland].First := LIndex + 1;
      FLayout[LIsland].Previous := LIsland - 1;
      FLayout[LIsland].Following := -1;
      FLayout[LIsland].Uncertainty := 1 - LNode.Strength;
      if LIsland > 0 then
      begin
        FLayout[LIsland - 1].Following := LIsland;
      end;
    end;
    Inc(FLayout[High(FLayout)].Width);
    if (Length(FChanged) > LIndex) and FChanged[LIndex] then
    begin
      FLayout[High(FLayout)].Affected := True;
    end;
  end;
end;

function TReflection.Join(const AIndices: TReflectionSelection;
  out AChanges: Integer): RawByteString;
var
  LAt: Integer;
  LEdit: TEdit;
  LIndex: Integer;
  LIsland: TOutputIsland;
  LOriginal: RawByteString;
begin
  Result := '';
  AChanges := 0;
  LAt := 1;
  for LIndex in AIndices do
  begin
    LEdit := FEdits[LIndex];
    LIsland := FLayout[LEdit.Island];
    LOriginal := Copy(FCurrent, LIsland.First, LIsland.Width);
    Inc(AChanges, Ord(LOriginal <> LEdit.Value));
    Result := Result + Copy(FCurrent, LAt, LIsland.First - LAt) + LEdit.Value;
    LAt := LIsland.First + LIsland.Width;
  end;
  Result := Result + Copy(FCurrent, LAt, MaxInt);
end;

function CommonTail(const ALeft, ARight: RawByteString): Integer;
begin
  Result := 0;
  while (Result < Length(ALeft)) and (Result < Length(ARight)) and
    (ALeft[Length(ALeft) - Result] = ARight[Length(ARight) - Result]) do
  begin
    Inc(Result);
  end;
end;

procedure TReflection.Relink(const AOld: TReplyGraph; var ANew: TReplyGraph);
var
  LEdit: TEdit;
  LIsland: TOutputIsland;
  LIndex: Integer;
  LCount: Integer;
  LNext: Integer;
  LOld: Integer;
  LTail: Integer;
  LSource: Cardinal;

  procedure Append(const AKeep: Boolean);
  begin
    ANew.Nodes[LNext].Source := LSource;
    if AKeep then
    begin
      LSource := AOld.Nodes[LOld].Target;
      Inc(LOld);
    end
    else
    begin
      FChanged[LNext] := True;
      Inc(FLastVertex);
      LSource := FLastVertex;
    end;
    ANew.Nodes[LNext].Target := LSource;
    Inc(LNext);
  end;

begin
  { Local beam vertex IDs survive edits to other islands, even when a
    replacement shifts their offsets. Only fresh vertices consume IDs. }
  FChanged := nil;
  SetLength(FChanged, Length(ANew.Output));
  LOld := 0;
  LNext := 0;
  LSource := AOld.Nodes[0].Source;
  for LIndex in FSelected do
  begin
    LEdit := FEdits[LIndex];
    LIsland := FLayout[LEdit.Island];
    while LOld < LIsland.First - 1 do
    begin
      Append(True);
    end;
    LTail := CommonTail(Copy(FCurrent, LIsland.First, LIsland.Width), LEdit.Value);
    LCount := 0;
    while (LCount < Min(LIsland.Width, Length(LEdit.Value)) - LTail) and
      (FCurrent[LOld + 1] = LEdit.Value[LCount + 1]) do
    begin
      Append(True);
      Inc(LCount);
    end;
    while LCount < Length(LEdit.Value) - LTail do
    begin
      Append(False);
      Inc(LCount);
    end;
    if LOld <> LIsland.First - 1 + LIsland.Width - LTail then
    begin
      { Even deletion-only edits change the join between neighbors. }
      FChanged[Min(LNext, High(FChanged))] := True;
    end;
    LOld := LIsland.First - 1 + LIsland.Width - LTail;
  end;
  while LOld < Length(FCurrent) do
  begin
    Append(True);
  end;
end;

function TReflection.ImprovesFlank(const ALeft, AOld, ANew,
  ARight: RawByteString): Boolean;
var
  LRight: RawByteString;
  LTail: Integer;

  function Evidence(const ASpan: RawByteString; out AScore: Double): Boolean;
  var
    LPrefix: RawByteString;
    LChoice: TThemisChoice;
    LIndex: Integer;
    LFound: Boolean;
  begin
    AScore := 0;
    LPrefix := FPrompt + ALeft + Copy(ASpan, 1, Length(ASpan) - LTail);
    for LIndex := 1 to Min(CContext, Length(LRight)) do
    begin
      LFound := False;
      for LChoice in Choices(LPrefix) do
      begin
        if (LChoice.Value = Byte(LRight[LIndex])) and (LChoice.Probability > 0) then
        begin
          AScore := AScore + Ln(LChoice.Probability);
          LFound := True;
          Break;
        end;
      end;
      if not LFound then
      begin
        Exit(False);
      end;
      LPrefix := LPrefix + LRight[LIndex];
    end;
    Result := True;
  end;

var
  LBefore: Double;
  LAfter: Double;
begin
  { Compare the same later observations, excluding every new byte.
    A longer, high-probability insertion alone cannot justify reopening. }
  LTail := CommonTail(AOld, ANew);
  LRight := Copy(AOld, Length(AOld) - LTail + 1, LTail) + ARight;
  Result := (LRight <> '') and Evidence(AOld, LBefore) and
    Evidence(ANew, LAfter) and (LAfter > LBefore + CMinGain);
end;

procedure TReflection.Propose(const AIsland: Integer; var APass: TKatoptronPass);
var
  LIsland: TOutputIsland;
  LLeft: RawByteString;
  LRight: RawByteString;
  LOriginal: RawByteString;
  LOffset: Integer;
  LChoice: TThemisChoice;
  LBridge: TThemisBridge;
  LCount: Integer;

  procedure Offer(const AValue: RawByteString);
  var
    LIndex: Integer;
    LScore: Double;
    LScratch: TReplyGraph;
  begin
    if (Length(FEdits) - LOffset >= CMaxVariants) or
      (Length(LLeft) + Length(AValue) + Length(LRight) > FExtent) then
    begin
      Exit;
    end;
    for LIndex := LOffset to High(FEdits) do
    begin
      if FEdits[LIndex].Value = AValue then
      begin
        Exit;
      end;
    end;
    if AValue = LOriginal then
    begin
      LScore := FSupport;
    end
    else
    begin
      Inc(APass.Candidates);
      if not ImprovesFlank(LLeft, LOriginal, AValue, LRight) or
        not Measure(LLeft + AValue + LRight, LScore, False, LScratch) then
      begin
        Exit;
      end;
    end;
    LIndex := Length(FEdits);
    SetLength(FEdits, LIndex + 1);
    FEdits[LIndex].Island := AIsland;
    FEdits[LIndex].Value := AValue;
    FEdits[LIndex].Gain := LScore - FSupport;
  end;

begin
  LIsland := FLayout[AIsland];
  LOffset := Length(FEdits);
  LOriginal := Copy(FCurrent, LIsland.First, LIsland.Width);
  LLeft := Copy(FCurrent, 1, LIsland.First - 1);
  LRight := Copy(FCurrent, LIsland.First + LIsland.Width, MaxInt);
  Offer(LOriginal);
  if (FLinks <> nil) and ((FPrompt <> '') or (LLeft <> '')) and
    (LIsland.Width <= CMaxBridge) and (LRight <> '') then
  begin
    { Both sides are fixed for a synchronous pass. A witness proposes
      a span. It is never added to the training counts or to trust. }
    for LBridge in FLinks.Bridges(FPrompt + LLeft, LRight, CMaxBridge) do
    begin
      Offer(LBridge.Value);
    end;
  end;
  LCount := 0;
  for LChoice in Choices(FPrompt + LLeft) do
  begin
    if LChoice.Value = Byte(LOriginal[1]) then
    begin
      Continue;
    end;
    Offer(AnsiChar(LChoice.Value) + Copy(LOriginal, 2, MaxInt));
    Inc(LCount);
    if LCount >= CMaxVariants - 1 then
    begin
      Break;
    end;
  end;
  if Length(FEdits) = LOffset + 1 then
  begin
    SetLength(FEdits, LOffset);
  end;
end;

function TReflection.Resolve(const AOptions: TGenerationOptions;
  var APass: TKatoptronPass; out AReason: TReflectionReason): Boolean;
var
  LIndex: Integer;
  LOther: Integer;
  LStart: Integer;
  LCount: Integer;
  LPeak: Double;
  LWeights: TReflectionChoices;
  LMask: TReflectionMask;
  LPair: TReflectionSelection;
  LScore: Double;
  LScratch: TReplyGraph;
  LText: RawByteString;
  LChanged: Integer;
  LStatus: TCollapseState;
  LSiteMap: array of Integer;
  LRelated: array of Integer;
  LEdges: TReflectionEdges;
  LLink: TOutputLink;
  LCell: TOutputIsland;

  procedure ConnectSites;
  var
    LFrom: Integer;
    LAt: Integer;
    LLink: TOutputLink;
    LStrength: Integer;
    LLeft: Integer;
    LRight: Integer;
    LBest: Integer;
    LTo: Integer;
  begin
    { Each WFC site has two sequence directions and one spare pair for
      a distant dependency. Match the strongest available pairs first.
      A shared ID requests a compatibility check, never byte equality. }
    SetLength(LRelated, APass.Sites);
    for LFrom := 0 to High(LRelated) do
    begin
      LRelated[LFrom] := -1;
    end;
    repeat
      LBest := 0;
      LLeft := -1;
      LRight := -1;
      for LAt := 0 to High(FLayout) do
      begin
        LFrom := LSiteMap[LAt];
        if (LFrom < 0) or (LRelated[LFrom] >= 0) then
        begin
          Continue;
        end;
        for LLink in FLayout[LAt].Links do
        begin
          if LLink.Target < 0 then
          begin
            Continue;
          end;
          LTo := LSiteMap[LLink.Target];
          if (LTo <= LFrom + 1) or (LRelated[LTo] >= 0) then
          begin
            Continue;
          end;
          LStrength := LLink.Islands + LLink.Clouds;
          if LStrength > LBest then
          begin
            LBest := LStrength;
            LLeft := LFrom;
            LRight := LTo;
          end;
        end;
      end;
      if LLeft >= 0 then
      begin
        LRelated[LLeft] := LRight;
        LRelated[LRight] := LLeft;
        SetLength(LEdges, Length(LEdges) + 1);
        LEdges[High(LEdges)].Left := LLeft;
        LEdges[High(LEdges)].Right := LRight;
      end;
    until LLeft < 0;
    APass.RemotePairs := Length(LEdges);
  end;

begin
  Result := False;
  AReason := krStable;
  FEdits := nil;
  SetLength(LSiteMap, Length(FLayout));
  for LIndex := 0 to High(FLayout) do
  begin
    LSiteMap[LIndex] := -1;
    LCell := FLayout[LIndex];
    for LLink in LCell.Links do
    begin
      if LLink.Target < 0 then
      begin
        Inc(APass.InputLinks, LLink.Islands + LLink.Clouds);
      end;
      if LLink.Target < LIndex then
      begin
        Inc(APass.IslandLinks, LLink.Islands);
        Inc(APass.CloudLinks, LLink.Clouds);
      end;
    end;
  end;
  SelectCells(FInspector, FLayout, APass.Selected, FDepth, AOptions.Seed);
  for LIndex := 0 to High(FLayout) do
  begin
    if FLayout[LIndex].Selected then
    begin
      Propose(LIndex, APass);
    end;
  end;
  LCount := Length(FEdits);
  if LCount = 0 then
  begin
    Exit;
  end;
  SetLength(LWeights, LCount);
  LStart := 0;
  while LStart < LCount do
  begin
    LIndex := LStart;
    LPeak := 0;
    while (LIndex < LCount) and (FEdits[LIndex].Island = FEdits[LStart].Island) do
    begin
      LPeak := Max(LPeak, FEdits[LIndex].Gain);
      Inc(LIndex);
    end;
    for LOther := LStart to LIndex - 1 do
    begin
      LWeights[LOther].Site := APass.Sites;
      { Convert per-byte score differences to relative joint mass.
        Ties keep the incumbent, which also remains a legal fallback. }
      LWeights[LOther].Weight := Exp(Max(-16.0,
        (FEdits[LOther].Gain - LPeak) * Length(FCurrent)));
    end;
    LSiteMap[FEdits[LStart].Island] := APass.Sites;
    Inc(APass.Sites);
    LStart := LIndex;
  end;

  ConnectSites;
  SetLength(LMask, LCount * LCount);
  SetLength(LPair, 2);
  for LIndex := 0 to LCount - 1 do
  begin
    for LOther := LIndex + 1 to LCount - 1 do
    begin
      if (LWeights[LOther].Site <> LWeights[LIndex].Site + 1) and
        (LWeights[LOther].Site <> LRelated[LWeights[LIndex].Site]) then
      begin
        Continue;
      end;
      LPair[0] := LIndex;
      LPair[1] := LOther;
      LText := Join(LPair, LChanged);
      { Pair compatibility is observed after both replacements, including
        the unchanged graph between these sites. An unchanged partner has
        already been checked during individual proposal. }
      if (LChanged < 2) or Measure(LText, LScore, False, LScratch) then
      begin
        LMask[LIndex * LCount + LOther] := 1;
      end;
    end;
  end;
  LStatus := CollapseReflection(LWeights, LMask, AOptions.Seed,
    AOptions.MaxBacktracks, FSelected, LEdges);
  if LStatus <> csResolved then
  begin
    if LStatus = csLimit then
    begin
      AReason := krLimit;
    end
    else
    begin
      AReason := krConflict;
    end;
    Exit;
  end;
  APass.Proposed := Join(FSelected, APass.Changed);
  Result := APass.Proposed <> FCurrent;
end;

procedure CopySearchCosts(const AFrom: TReplyGraph; var ATo: TReplyGraph);
begin
  { Replay adds its own reads to the supplied graph. Even a rejected
    proposal has spent these reads. Only the selected trace is path-local. }
  ATo.Reads := AFrom.Reads;
  ATo.CloudReads := AFrom.CloudReads;
  ATo.CloudLimited := AFrom.CloudLimited;
  ATo.ActiveClouds := AFrom.ActiveClouds;
  ATo.Diagnostics.LookupLimited := AFrom.Diagnostics.LookupLimited;
  ATo.Diagnostics.LookupUnavailable := AFrom.Diagnostics.LookupUnavailable;
  ATo.Diagnostics.ReadStatus := AFrom.Diagnostics.ReadStatus;
end;

function StopScore(const AReply: TReplyGraph): Double;
var
  LIndex: Integer;
  LLength: Integer;
begin
  Result := 0;
  LLength := Length(AReply.Output);
  for LIndex := 0 to LLength - 2 do
  begin
    Result := Result + Ln(2 * Max(CMinGain, 1 - AReply.Nodes[LIndex].StopChance));
  end;
  Result := Result / LLength + Ln(2 * Max(CMinGain,
    AReply.Nodes[LLength - 1].StopChance));
end;

function ReflectThemis(const AJudge: TThemis; const AGraph: TThemisGraph;
  const ALinks: TThemisLinks; const APrompt: RawByteString;
  const AHistory: TMuseSpans; const AOptions: TGenerationOptions;
  const ADraft: TReplyGraph; const AStopping: TThemisStopping;
  const AMaxPasses: Integer; out ATrace: TKatoptronTrace;
  out ASelected: TStopTrace; const AInspector: TInspectorClass): TReplyGraph;
var
  LRun: TReflection;
  LActivations: TThemisActivations;
  LResolved: Boolean;
  LMeter: TReflectionMeter;
  LChanges: Integer;
  LPass: TKatoptronPass;
  LIndex: Integer;
  LPrevious: Integer;
  LCycle: Boolean;
  LGraphReads: Int64;
  LLinkReads: Int64;
  LScore: Double;
  LBefore: Double;
  LTrial: TReplyGraph;
  LOriginal: TReplyGraph;
  LReplay: TThemisStopping;
  LReason: TReflectionReason;
begin
  ATrace := Default(TKatoptronTrace);
  ASelected := Default(TStopTrace);
  if AStopping <> nil then
  begin
    ASelected := AStopping.Trace;
    LActivations := AStopping.Activations;
  end;
  Result := ADraft;
  if (AMaxPasses < 0) or (AMaxPasses > MaximumReflectionPasses) then
  begin
    raise EArgumentOutOfRangeException.Create('Expected 0..8 reflection passes');
  end;
  if AMaxPasses = 0 then
  begin
    Exit;
  end;
  if not ADraft.HasCandidate or (Length(ADraft.Output) < 2) then
  begin
    ATrace.Reason := krNoDraft;
    Exit;
  end;
  if (AJudge = nil) or not AJudge.Frozen or (AGraph = nil) or
    (AGraph.Profile <> AJudge.Identity) or
    (Length(ADraft.Nodes) <> Length(ADraft.Output) + 1) or
    not ADraft.Nodes[High(ADraft.Nodes)].Open or
    (Length(ADraft.Output) > Min(ThemisMaxExtent, Min(AOptions.MaxRounds, AOptions.MaxBytes))) then
  begin
    raise EArgumentException.Create('Reflection requires a matching open Themis draft');
  end;

  LRun := TReflection.Create;
  LReplay := nil;
  try
    LGraphReads := AGraph.PageReads;
    LLinkReads := 0;
    if ALinks <> nil then
    begin
      LLinkReads := ALinks.Reads;
    end;
    LRun.FInspector := AInspector;
    if LRun.FInspector = nil then
    begin
      LRun.FInspector := InspectorByName(DefaultInspector);
    end;
    ATrace.Inspector := LRun.FInspector.Name;
    LRun.FJudge := AJudge;
    LRun.FGraph := AGraph;
    LRun.FLinks := ALinks;
    LRun.FExtent := Min(ThemisMaxExtent, Min(AOptions.MaxRounds, AOptions.MaxBytes));
    LRun.FPrompt := APrompt;
    LRun.FHistory := AHistory;
    LRun.FCurrent := Result.Output;
    for LIndex := 0 to High(ADraft.Nodes) do
    begin
      LRun.FLastVertex := Max(LRun.FLastVertex, ADraft.Nodes[LIndex].Target);
    end;
    if not LRun.Measure(Result.Output, LRun.FSupport, False, LTrial) then
    begin
      ATrace.Reason := krUnsupported;
      Exit;
    end;
    LBefore := LRun.FSupport;
    LMeter.Start;
    LChanges := 0;
    ATrace.Reason := krLimit;
    for LIndex := 0 to AMaxPasses - 1 do
    begin
      LRun.FDepth := LIndex;
      LRun.Split(Result);
      ATrace.Islands := Length(LRun.FLayout);
      LPass := Default(TKatoptronPass);
      LPass.Layout := LRun.FLayout;
      LPass.Selected := LMeter.Allocate(LPass.Layout, LChanges, ASelected, LPass.Energy);
      LPass.CellLimit := LMeter.CellLimit;
      if LPass.Selected = 0 then
      begin
        ATrace.Reason := krExhausted;
        Break;
      end;
      if AStopping <> nil then
      begin
        MapActivations(LRun.FLayout, AStopping.ReflectionPath(APrompt, AHistory,
          LActivations, Result, LPass.Selected));
      end;
      LPass.Before := Result.Output;
      LPass.After := Result.Output;
      LPass.Proposed := Result.Output;
      LPass.ScoreBefore := LBefore;
      LPass.ScoreAfter := LBefore;
      SetLength(ATrace.Passes, LIndex + 1);
      { Query the current output alongside the original input. Keep
        feedback local to proposals. The comparison always uses the
        same prompt-activated byte domains for both complete paths. }
      try
        if ALinks <> nil then
        begin
          LPass.FeedbackRegions := ALinks.BeginReflection(APrompt, LPass.Before);
        end;
        LResolved := LRun.Resolve(AOptions, LPass, LReason);
      finally
        if ALinks <> nil then
        begin
          ALinks.EndReflection;
        end;
      end;
      if not LResolved then
      begin
        ATrace.Passes[LIndex] := LPass;
        ATrace.Reason := LReason;
        Break;
      end;
      LCycle := False;
      for LPrevious := 0 to LIndex - 1 do
      begin
        if LPass.Proposed = ATrace.Passes[LPrevious].Before then
        begin
          LCycle := True;
          Break;
        end;
      end;
      if LCycle then
      begin
        ATrace.Passes[LIndex] := LPass;
        ATrace.Reason := krRepeated;
        Break;
      end;
      LTrial := Result;
      if not LRun.Measure(LPass.Proposed, LScore, True, LTrial) then
      begin
        ATrace.Passes[LIndex] := LPass;
        ATrace.Reason := krUnsupported;
        Break;
      end;
      LPass.ScoreAfter := LScore;
      if AStopping <> nil then
      begin
        { Compare like for like. A linear replay has a fresh per-pass
          evidence allowance, while the original search shared one across
          siblings. Never compare a fresh replay with a depleted beam. }
        if LReplay = nil then
        begin
          LReplay := AStopping.Fork;
          LOriginal := Result;
          LReplay.Replay(APrompt, AHistory, LOriginal);
          LBefore := LBefore + StopScore(LOriginal);
          LPass.ScoreBefore := LBefore;
          CopySearchCosts(LOriginal, LTrial);
        end;
        LReplay.Replay(APrompt, AHistory, LTrial);
        LPass.ScoreAfter := LScore + StopScore(LTrial);
        CopySearchCosts(LTrial, Result);
      end;
      LPass.Accepted := LPass.ScoreAfter > LBefore + CMinGain;
      if LPass.Accepted then
      begin
        LRun.Relink(Result, LTrial);
        LChanges := LPass.Changed;
        Inc(ATrace.Reopened, LChanges);
        LPass.After := LPass.Proposed;
        LBefore := LPass.ScoreAfter;
        LRun.FSupport := LScore;
        LRun.FCurrent := LTrial.Output;
        LTrial.Reopened := ADraft.Reopened + ATrace.Reopened;
        LTrial.Diagnostics.Budget := gbExtent;
        if Length(LTrial.Output) = LRun.FExtent then
        begin
          LTrial.Diagnostics.Budget := gbBytes;
        end;
        Result := LTrial;
        if LReplay <> nil then
        begin
          ASelected := LReplay.Trace;
          LActivations := LReplay.Activations;
        end;
      end;
      ATrace.Passes[LIndex] := LPass;
      if not LPass.Accepted then
      begin
        ATrace.Reason := krNoGain;
        Break;
      end;
    end;
  finally
    Inc(Result.Reads, AGraph.PageReads - LGraphReads);
    if ALinks <> nil then
    begin
      Inc(Result.Reads, ALinks.Reads - LLinkReads);
    end;
    Inc(Result.Diagnostics.RankedPaths, LRun.FRanked);
    LReplay.Free;
    LRun.Free;
  end;
end;

end.
