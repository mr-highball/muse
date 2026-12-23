(*
Copyright (c) 2026 mr-highball
SPDX-License-Identifier: LicenseRef-Muse-NC-1.0
Muse - noncommercial research and use with attribution.
Commercial use requires written permission. See LICENSE and NOTICE.md.
*)
unit muse.internal.solver;

{$mode delphi}
{$H+}

interface

uses
  muse.core;

function SolveGraphPath(const ATransitions: array of TTransition;
  const AFirst, ALast: Cardinal; const ALength: Integer; const ASeed: Cardinal): TPathResult;

implementation

uses
  SysUtils,
  wfc;

procedure AddTransitions(const AGraph: TGraph; const ATransitions: array of TTransition);
var
  LEdge: TTransition;
begin
  { WFC treats a missing rule as a wildcard. Close both directions first. }
  for LEdge in ATransitions do
  begin
    AGraph.AddValue(UIntToStr(LEdge.Source)).DenyAll([gdEast, gdWest]);
    AGraph.AddValue(UIntToStr(LEdge.Target)).DenyAll([gdEast, gdWest]);
  end;
  { The rule direction is the source's position relative to the target.
    A predecessor is west of its successor. NewRule supplies the inverse. }
  for LEdge in ATransitions do
  begin
    AGraph.AddValue(UIntToStr(LEdge.Source)).NewRule([gdWest], UIntToStr(LEdge.Target));
  end;
end;

function SolveGraphPath(const ATransitions: array of TTransition;
  const AFirst, ALast: Cardinal; const ALength: Integer; const ASeed: Cardinal): TPathResult;
var
  LGraph: TGraph;
  LOptions: TGraphSolveOptions;
  LReport: TGraphSolveReport;
  LIndex: Integer;
begin
  Result.States := nil;
  LGraph := TGraph.Create;
  try
    LGraph.Reshape(ALength, 1, 1);
    LGraph.WrapNeighbors := False;
    LGraph.Seed := ASeed;
    LGraph.AddValue(UIntToStr(AFirst)).DenyAll([gdEast, gdWest]);
    LGraph.AddValue(UIntToStr(ALast)).DenyAll([gdEast, gdWest]);
    AddTransitions(LGraph, ATransitions);
    LGraph.SetAllowedValues(0, 0, 0, UIntToStr(AFirst));
    LGraph.SetAllowedValues(ALength - 1, 0, 0, UIntToStr(ALast));

    LOptions := DefaultGraphSolveOptions;
    if not LGraph.TrySolve(LOptions, LReport) then
    begin
      if LReport.Status = gssBacktrackLimit then
      begin
        Result.Status := psSearchLimit;
      end
      else
      begin
        Result.Status := psContradiction;
      end;
      Exit;
    end;

    Result.Status := psSolved;
    SetLength(Result.States, ALength);
    for LIndex := 0 to ALength - 1 do
    begin
      Result.States[LIndex] := StrToQWord(LGraph.Entry[LIndex, 0, 0].Value);
    end;
  finally
    LGraph.Free;
  end;
end;

end.
