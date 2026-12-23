(*
Copyright (c) 2026 mr-highball
SPDX-License-Identifier: LicenseRef-Muse-NC-1.0
Muse - noncommercial research and use with attribution.
Commercial use requires written permission. See LICENSE and NOTICE.md.
*)
unit muse.internal.collapse;

{$mode delphi}
{$H+}

interface

uses
  muse.evaluation;

const
  MaximumPathStates = 512;

type
  TCollapseState = (csResolved, csContradiction, csLimit);
  TPathState = record
    Parent: Integer;
    Layer: Integer;
    Terminal: Boolean;
    Weight: Double;
  end;
  TPathStates = array of TPathState;

function CollapseExtent(const AChoices: TPredictions; const AExtent: Integer;
  const ASeed: Cardinal; const ABacktracks: Integer; out ASelected: Integer): TCollapseState;
function CollapsePaths(const AStates: TPathStates; const ASeed: Cardinal;
  const ABacktracks: Integer; out ALeaf: Integer): TCollapseState;

implementation

uses
  SysUtils,
  Math,
  wfc;

function CollapseExtent(const AChoices: TPredictions; const AExtent: Integer;
  const ASeed: Cardinal; const ABacktracks: Integer; out ASelected: Integer): TCollapseState;
var
  LTotal: Double;
  LPick: Double;
  LIndex: Integer;
  LState: QWord;
begin
  { No spatial constraint exists for an independent choice. Sample its
    original double masses once, without rounding or partitioning. }
  ASelected := -1;
  if ABacktracks < 0 then
  begin
    Exit(csLimit);
  end;
  LTotal := 0;
  for LIndex := 0 to High(AChoices) do
  begin
    if (Length(AChoices[LIndex].Link.Value) = AExtent) and
      (AChoices[LIndex].Probability > 0) then
    begin
      LTotal := LTotal + AChoices[LIndex].Probability;
    end;
  end;
  if LTotal <= 0 then
  begin
    Exit(csContradiction);
  end;
  LState := (QWord(ASeed) * 2654435761 + 1013904223) and $FFFFFFFF;
  LPick := LTotal * (LState / 4294967296.0);
  for LIndex := 0 to High(AChoices) do
  begin
    if (Length(AChoices[LIndex].Link.Value) = AExtent) and
      (AChoices[LIndex].Probability > 0) then
    begin
      ASelected := LIndex;
      LPick := LPick - AChoices[LIndex].Probability;
      if LPick < 0 then
      begin
        Break;
      end;
    end;
  end;
  Result := csResolved;
end;

function CollapsePaths(const AStates: TPathStates; const ASeed: Cardinal;
  const ABacktracks: Integer; out ALeaf: Integer): TCollapseState;
const
  CEnd = 'end';
var
  LGraph: TGraph;
  LOptions: TGraphSolveOptions;
  LReport: TGraphSolveReport;
  LDomains: array of TGraphValues;
  LLayer: Integer;
  LLast: Integer;
  LState: String;
  LWeight: Integer;
  I: Integer;

  procedure Allow(const ALayer: Integer; const AValue: String);
  var
    LCount: Integer;
  begin
    LCount := Length(LDomains[ALayer]);
    SetLength(LDomains[ALayer], LCount + 1);
    LDomains[ALayer][LCount] := AValue;
  end;

begin
  ALeaf := -1;
  if Length(AStates) = 0 then
  begin
    Exit(csContradiction);
  end;
  if Length(AStates) > MaximumPathStates then
  begin
    Exit(csLimit);
  end;
  { Each position contains all proposals at this depth, including dead
    ends. Only learned predecessor edges and terminal transitions exist.
    The final cell forces propagation back through the complete chain. }
  LLast := AStates[High(AStates)].Layer + 1;
  SetLength(LDomains, LLast + 1);
  LGraph := TGraph.Create;
  try
    LGraph.Reshape(LLast + 1, 1, 1);
    LGraph.WrapNeighbors := False;
    LGraph.Seed := ASeed;
    LGraph.AddValue(CEnd).DenyAll([gdWest, gdEast]);
    LGraph.AddValue(CEnd).NewRule([gdWest], CEnd);
    for I := 0 to High(AStates) do
    begin
      LState := IntToStr(I);
      LWeight := Max(1, Round(AStates[I].Weight * 1000000));
      LGraph.AddValue(LState, LWeight).DenyAll([gdWest, gdEast]);
      LLayer := AStates[I].Layer;
      Allow(LLayer, LState);
      if AStates[I].Parent >= 0 then
      begin
        LGraph.AddValue(IntToStr(AStates[I].Parent)).NewRule([gdWest], LState);
      end;
      if AStates[I].Terminal then
      begin
        LGraph.AddValue(LState).NewRule([gdWest], CEnd);
      end;
    end;
    for I := 0 to LLast do
    begin
      if I > 0 then
      begin
        Allow(I, CEnd);
      end;
      LGraph.SetAllowedValues(I, 0, 0, LDomains[I]);
    end;
    LOptions := DefaultGraphSolveOptions;
    LOptions.MaxBacktracks := ABacktracks;
    if not LGraph.TrySolve(LOptions, LReport) then
    begin
      if LReport.Status = gssBacktrackLimit then
      begin
        Exit(csLimit);
      end;
      Exit(csContradiction);
    end;
    for I := 0 to LLast - 1 do
    begin
      LState := LGraph.Entry[I, 0, 0].Value;
      if LState = CEnd then
      begin
        Break;
      end;
      LLayer := StrToInt(LState);
      if AStates[LLayer].Parent <> ALeaf then
      begin
        Exit(csContradiction);
      end;
      ALeaf := LLayer;
    end;
    if (ALeaf < 0) or not AStates[ALeaf].Terminal then
    begin
      Exit(csContradiction);
    end;
    Result := csResolved;
  finally
    LGraph.Free;
  end;
end;

end.
