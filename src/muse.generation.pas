(*
Copyright (c) 2026 mr-highball
SPDX-License-Identifier: LicenseRef-Muse-NC-1.0
Muse - noncommercial research and use with attribution.
Commercial use requires written permission. See LICENSE and NOTICE.md.
*)
unit muse.generation;

{$mode delphi}
{$H+}

interface

uses
  muse.model,
  muse.lookup;

type
  TGenerationOptions = record
    Seed: Cardinal;
    MaxRounds: Integer;
    MaxBytes: Integer;
    MaxBacktracks: Integer;
    Lookup: TLookupLimits;
    Mask: TBridgeMask;
  end;

  TGenerationReason = (grNoEvidence, grComplete, grBudget, grContradiction,
    grRepeated, grUnavailable, grIncompatible);

  TReplyNode = record
    Parent: Integer;
    Cue: RawByteString;
    Given: RawByteString;
    Source: Cardinal;
    Target: Cardinal;
    Domain: TMuseSpans;
    Value: RawByteString;
    Strength: Double;
    StopChance: Double;
    Open: Boolean;
  end;
  TReplyNodes = array of TReplyNode;

  TReplyGraph = record
    ModelId: String;
    Revision: String;
    Nodes: TReplyNodes;
    Output: RawByteString;
    Reason: TGenerationReason;
    HasCandidate: Boolean;
    Uncertainty: Double;
    Rounds: Integer;
    Reopened: Integer;
    Reads: Integer;
    Unresolved: Integer;
  end;

function DefaultGenerationOptions: TGenerationOptions;
function Generate(const AReader: TMuseReader; const APrompt: RawByteString;
  const AHistory: TMuseSpans; const AOptions: TGenerationOptions): TReplyGraph;
function RefineGraph(const AReader: TMuseReader; const APrompt: RawByteString;
  const AHistory: TMuseSpans; const AOptions: TGenerationOptions;
  const AGraph: TReplyGraph): TReplyGraph;

implementation

uses
  SysUtils,
  Math,
  muse.evaluation,
  muse.internal.collapse;

function DefaultGenerationOptions: TGenerationOptions;
begin
  Result := Default(TGenerationOptions);
  Result.Seed := 42;
  Result.MaxRounds := 16;
  Result.MaxBytes := 256;
  Result.MaxBacktracks := 64;
  Result.Lookup := DefaultLookupLimits;
end;

function HasTarget(const AActive: TActivation; const AId: Cardinal): Boolean;
var
  LIsland: TMuseIsland;
begin
  for LIsland in AActive.Islands do
  begin
    if LIsland.Id = AId then
    begin
      Exit(True);
    end;
  end;
  Result := False;
end;

function ContainsValue(const ADomain: TMuseSpans; const AValue: RawByteString): Boolean;
var
  LValue: RawByteString;
begin
  for LValue in ADomain do
  begin
    if LValue = AValue then
    begin
      Exit(True);
    end;
  end;
  Result := False;
end;

function OriginalDomain(const AActive: TActivation; const ACue: RawByteString): TMuseSpans;
var
  LIsland: TMuseIsland;
  LLink: TIslandLink;
begin
  Result := nil;
  for LIsland in AActive.Islands do
  begin
    for LLink in LIsland.Links do
    begin
      if (LLink.Cue = ACue) and (LLink.Given = '') and
        not ContainsValue(Result, LLink.Value) then
      begin
        SetLength(Result, Length(Result) + 1);
        Result[High(Result)] := LLink.Value;
      end;
    end;
  end;
end;

function FailureReason(const AActive: TActivation): TGenerationReason;
begin
  if AActive.Unavailable then
  begin
    Exit(grUnavailable);
  end;
  if AActive.Limited then
  begin
    Exit(grBudget);
  end;
  Result := grNoEvidence;
end;

function ResolveNode(const AActive: TActivation; const ACue: RawByteString;
  const AContext: TMuseSpans; const AOptions: TGenerationOptions; const ARemaining: Integer;
  var ANode: TReplyNode): TGenerationReason;
var
  LChoices: TPredictions;
  LAllowed: TPredictions;
  LChoice: TPrediction;
  LSelected: Integer;
  LExtents: TExtents;
  LExtent: Integer;
  LBest: Double;
  LScore: Double;
  LTooLong: Boolean;
  LMissing: Boolean;
begin
  LChoices := Predict(AActive.Islands, ACue, AContext);
  if Length(LChoices) = 0 then
  begin
    Exit(FailureReason(AActive));
  end;
  if (ANode.Cue <> LChoices[0].Link.Cue) or (Length(ANode.Domain) = 0) then
  begin
    ANode.Cue := LChoices[0].Link.Cue;
    ANode.Domain := OriginalDomain(AActive, ANode.Cue);
  end;

  { A conditional observation can favor an edge but cannot create a local
    transition. Compute a fresh mask each round over the saved domain. }
  LAllowed := nil;
  LBest := -1;
  LTooLong := False;
  LMissing := False;
  for LChoice in LChoices do
  begin
    if (LChoice.Link.Cue <> ANode.Cue) or
      not ContainsValue(ANode.Domain, LChoice.Link.Value) then
    begin
      Continue;
    end;
    if not HasTarget(AActive, LChoice.Link.Target) then
    begin
      LMissing := True;
      Continue;
    end;
    if Length(LChoice.Link.Value) > ARemaining then
    begin
      LTooLong := True;
      Continue;
    end;
    LScore := SegmentScore(LChoice.Probability, LChoice.StopChance, LChoice.StopChance >= 0.5);
    if LScore > LBest then
    begin
      LAllowed := nil;
      LBest := LScore;
    end;
    if LScore = LBest then
    begin
      SetLength(LAllowed, Length(LAllowed) + 1);
      LAllowed[High(LAllowed)] := LChoice;
    end;
  end;
  if Length(LAllowed) = 0 then
  begin
    if LMissing then
    begin
      Exit(FailureReason(AActive));
    end;
    if LTooLong then
    begin
      Exit(grBudget);
    end;
    Exit(grContradiction);
  end;

  { Prefer the most complete equally supported extent. A stable selection
    stays fixed when a change elsewhere does not affect its support. }
  LExtents := ProposeLengths(LAllowed, Length(LAllowed));
  LExtent := 0;
  for LSelected := 0 to High(LExtents) do
  begin
    LExtent := Max(LExtent, LExtents[LSelected]);
  end;
  for LChoice in LAllowed do
  begin
    if not ANode.Open and (ANode.Source = LChoice.Source) and
      (ANode.Target = LChoice.Link.Target) and (ANode.Value = LChoice.Link.Value) and
      (ANode.Given = LChoice.Link.Given) and (ANode.Strength = LChoice.Probability) and
      (ANode.StopChance = LChoice.StopChance) then
    begin
      Exit(grComplete);
    end;
  end;
  case CollapseExtent(LAllowed, LExtent, AOptions.Seed, AOptions.MaxBacktracks, LSelected) of
    csLimit:
    begin
      Exit(grBudget);
    end;
    csContradiction:
    begin
      Exit(grContradiction);
    end;
    csResolved:
    begin
      LChoice := LAllowed[LSelected];
    end;
  end;
  ANode.Value := LChoice.Link.Value;
  ANode.Given := LChoice.Link.Given;
  ANode.Source := LChoice.Source;
  ANode.Target := LChoice.Link.Target;
  ANode.Strength := LChoice.Probability;
  ANode.StopChance := LChoice.StopChance;
  ANode.Open := False;
  Result := grComplete;
end;

function SameNodes(const ALeft, ARight: TReplyNodes): Boolean;
var
  LIndex: Integer;
  LSpan: Integer;
begin
  if Length(ALeft) <> Length(ARight) then
  begin
    Exit(False);
  end;
  for LIndex := 0 to High(ALeft) do
  begin
    if (ALeft[LIndex].Open <> ARight[LIndex].Open) or
      (ALeft[LIndex].Cue <> ARight[LIndex].Cue) or
      (ALeft[LIndex].Parent <> ARight[LIndex].Parent) or
      (ALeft[LIndex].Strength <> ARight[LIndex].Strength) or
      (ALeft[LIndex].StopChance <> ARight[LIndex].StopChance) or
      (Length(ALeft[LIndex].Domain) <> Length(ARight[LIndex].Domain)) or
      (ALeft[LIndex].Value <> ARight[LIndex].Value) or
      (ALeft[LIndex].Given <> ARight[LIndex].Given) or
      (ALeft[LIndex].Source <> ARight[LIndex].Source) or
      (ALeft[LIndex].Target <> ARight[LIndex].Target) then
    begin
      Exit(False);
    end;
    for LSpan := 0 to High(ALeft[LIndex].Domain) do
    begin
      if ALeft[LIndex].Domain[LSpan] <> ARight[LIndex].Domain[LSpan] then
      begin
        Exit(False);
      end;
    end;
  end;
  Result := True;
end;

procedure AppendOpen(var ANodes: TReplyNodes);
var
  LIndex: Integer;
begin
  LIndex := Length(ANodes);
  SetLength(ANodes, LIndex + 1);
  ANodes[LIndex].Parent := LIndex - 1;
  ANodes[LIndex].Open := True;
end;

function RunRounds(const AReader: TMuseReader; const APrompt: RawByteString;
  const AHistory: TMuseSpans; const AOptions: TGenerationOptions;
  const AInitial: TReplyGraph; const AExtend: Boolean): TReplyGraph;
var
  LCurrent: TReplyGraph;
  LNext: TReplyGraph;
  LBest: TReplyGraph;
  LSeen: array of TReplyNodes;
  LActive: TActivation;
  LPartial: TMuseSpans;
  LContext: TMuseSpans;
  LCue: RawByteString;
  LRound: Integer;
  LIndex: Integer;
  LOther: Integer;
  LParent: Integer;
  LReason: TGenerationReason;
  LReads: Integer;
  LReopened: Integer;
  LScore: Double;
  LBestScore: Double;
  LExtend: Boolean;
  LChanged: Boolean;
  LUnresolved: Integer;
begin
  Result := Default(TReplyGraph);
  if (AReader = nil) or (AOptions.MaxRounds < 1) or (AOptions.MaxBytes < 0) or
    (AOptions.MaxBacktracks < 0) then
  begin
    raise EArgumentException.Create('Invalid generation request');
  end;
  Result.ModelId := AReader.ModelId;
  Result.Revision := AReader.Revision;
  if ((AInitial.ModelId <> '') and (AInitial.ModelId <> Result.ModelId)) or
    ((AInitial.Revision <> '') and (AInitial.Revision <> Result.Revision)) then
  begin
    Result.Reason := grIncompatible;
    Exit;
  end;
  LCurrent := AInitial;
  LCurrent.ModelId := Result.ModelId;
  LCurrent.Revision := Result.Revision;
  LCurrent.Nodes := Copy(AInitial.Nodes);
  LBest := LCurrent;
  LBestScore := -1;
  if Length(LCurrent.Nodes) = 0 then
  begin
    AppendOpen(LCurrent.Nodes);
  end;
  LReads := 0;
  LReopened := 0;
  LUnresolved := 0;
  LSeen := nil;
  LReason := grBudget;
  LRound := 0;
  while LRound < AOptions.MaxRounds do
  begin
    Inc(LRound);
    { Only the last complete round is visible to peers in this pass. }
    SetLength(LPartial, 2 * Length(LCurrent.Nodes));
    for LIndex := 0 to High(LCurrent.Nodes) do
    begin
      LPartial[2 * LIndex] := LCurrent.Nodes[LIndex].Cue;
      LPartial[2 * LIndex + 1] := LCurrent.Nodes[LIndex].Value;
    end;
    LActive := Explore(AReader, APrompt, AHistory, LPartial, AOptions.Lookup, AOptions.Mask);
    Inc(LReads, LActive.Reads);
    LNext := LCurrent;
    LNext.Nodes := Copy(LCurrent.Nodes);
    LNext.Output := '';
    LNext.Uncertainty := 0;
    LScore := 1;
    LReason := grComplete;
    for LIndex := 0 to High(LCurrent.Nodes) do
    begin
      LParent := LCurrent.Nodes[LIndex].Parent;
      if (LParent >= LIndex) or (LParent < -1) then
      begin
        LReason := grContradiction;
        Break;
      end;
      LCue := LCurrent.Nodes[LIndex].Cue;
      if LParent >= 0 then
      begin
        LCue := LCurrent.Nodes[LParent].Value;
      end
      else if (LCue = '') or (AExtend and (LIndex = 0)) then
      begin
        LCue := APrompt;
      end;
      LContext := Copy(AHistory);
      SetLength(LContext, Length(AHistory) + Length(LCurrent.Nodes) + 1);
      LContext[High(LContext)] := APrompt;
      for LOther := 0 to High(LCurrent.Nodes) do
      begin
        if LOther <> LIndex then
        begin
          LContext[Length(AHistory) + LOther] := LCurrent.Nodes[LOther].Value;
        end;
      end;
      LReason := ResolveNode(LActive, LCue, LContext, AOptions,
        AOptions.MaxBytes - Length(LNext.Output), LNext.Nodes[LIndex]);
      if LReason <> grComplete then
      begin
        LUnresolved := Length(LNext.Nodes) - LIndex;
        Break;
      end;
      if not LCurrent.Nodes[LIndex].Open and
        (LCurrent.Nodes[LIndex].Value <> LNext.Nodes[LIndex].Value) then
      begin
        Inc(LReopened);
      end;
      LNext.Output := LNext.Output + LNext.Nodes[LIndex].Value;
      LScore := LScore * SegmentScore(LNext.Nodes[LIndex].Strength,
        LNext.Nodes[LIndex].StopChance, LNext.Nodes[LIndex].StopChance >= 0.5);
      LNext.Uncertainty := Max(LNext.Uncertainty, 1 - LNext.Nodes[LIndex].Strength);
    end;
    if LReason <> grComplete then
    begin
      Break;
    end;

    LNext.HasCandidate := True;
    LChanged := not SameNodes(LCurrent.Nodes, LNext.Nodes);
    LExtend := AExtend and (LNext.Nodes[High(LNext.Nodes)].StopChance < 0.5);
    LUnresolved := Ord(LExtend);
    if (not LBest.HasCandidate) or (LScore >= LBestScore) then
    begin
      LBest := LNext;
      LBestScore := LScore;
    end;
    if not LChanged and not LExtend then
    begin
      LBest := LNext;
      if LActive.Unavailable or LActive.Limited then
      begin
        LReason := FailureReason(LActive);
      end;
      Break;
    end;
    LReason := grBudget;
    for LIndex := 0 to High(LSeen) do
    begin
      if SameNodes(LSeen[LIndex], LNext.Nodes) then
      begin
        LReason := grRepeated;
        Break;
      end;
    end;
    if LReason = grRepeated then
    begin
      Break;
    end;
    SetLength(LSeen, Length(LSeen) + 1);
    LSeen[High(LSeen)] := LNext.Nodes;
    LCurrent := LNext;
    if LExtend then
    begin
      LCurrent.Nodes := Copy(LNext.Nodes);
      AppendOpen(LCurrent.Nodes);
    end;
  end;
  Result := LBest;
  Result.Reason := LReason;
  Result.Rounds := LRound;
  Result.Reads := LReads;
  Result.Reopened := LReopened;
  if LReason <> grComplete then
  begin
    LUnresolved := Max(1, LUnresolved);
  end;
  Result.Unresolved := LUnresolved;
end;

function Generate(const AReader: TMuseReader; const APrompt: RawByteString;
  const AHistory: TMuseSpans; const AOptions: TGenerationOptions): TReplyGraph;
begin
  Result := RunRounds(AReader, APrompt, AHistory, AOptions, Default(TReplyGraph), True);
end;

function RefineGraph(const AReader: TMuseReader; const APrompt: RawByteString;
  const AHistory: TMuseSpans; const AOptions: TGenerationOptions;
  const AGraph: TReplyGraph): TReplyGraph;
begin
  Result := RunRounds(AReader, APrompt, AHistory, AOptions, AGraph, False);
end;

end.
