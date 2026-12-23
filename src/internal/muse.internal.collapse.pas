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

type
  TCollapseState = (csResolved, csContradiction, csLimit);

function CollapseExtent(const AChoices: TPredictions; const AExtent: Integer;
  const ASeed: Cardinal; const ABacktracks: Integer; out ASelected: Integer): TCollapseState;

implementation

uses
  SysUtils,
  wfc;

const
  MaximumPieceStates = 256;

function StateName(const AChoice, AOffset: Integer): String;
begin
  Result := IntToStr(AChoice) + '/' + IntToStr(AOffset);
end;

function SolvePiece(const AChoices: TPredictions; const AExtent: Integer;
  const ASeed: Cardinal; const ABacktracks: Integer; out ASelected: Integer): TCollapseState;
var
  LGraph: TGraph;
  LOptions: TGraphSolveOptions;
  LReport: TGraphSolveReport;
  LDomains: array of TGraphValues;
  LIndex: Integer;
  LPosition: Integer;
  LCount: Integer;
  LState: String;
  LWeight: Integer;
begin
  ASelected := -1;
  Result := csContradiction;
  if (Length(AChoices) = 0) or (AExtent < 0) then
  begin
    Exit;
  end;
  if AExtent = 0 then
  begin
    if AChoices[0].Link.Value = '' then
    begin
      ASelected := 0;
      Result := csResolved;
    end;
    Exit;
  end;
  { One layer per output byte. Keep the originating alternative in the state
    identity so two paths sharing a byte cannot splice unobserved transitions. }
  LGraph := TGraph.Create;
  try
    LGraph.Reshape(AExtent, 1, 1);
    LGraph.WrapNeighbors := False;
    LGraph.Seed := ASeed;
    SetLength(LDomains, AExtent);
    LCount := 0;
    for LIndex := 0 to High(AChoices) do
    begin
      if Length(AChoices[LIndex].Link.Value) <> AExtent then
      begin
        Continue;
      end;
      LWeight := 1 + Round(AChoices[LIndex].Probability * 10000);
      for LPosition := 0 to AExtent - 1 do
      begin
        LState := StateName(LIndex, LPosition);
        LGraph.AddValue(LState, LWeight).DenyAll([gdWest, gdEast]);
        SetLength(LDomains[LPosition], LCount + 1);
        LDomains[LPosition][LCount] := LState;
        if LPosition > 0 then
        begin
          LGraph.AddValue(LDomains[LPosition - 1][LCount]).NewRule([gdWest], LState);
        end;
      end;
      Inc(LCount);
    end;
    if LCount = 0 then
    begin
      Exit;
    end;
    for LPosition := 0 to AExtent - 1 do
    begin
      LGraph.SetAllowedValues(LPosition, 0, 0, LDomains[LPosition]);
    end;
    LOptions := DefaultGraphSolveOptions;
    LOptions.MaxBacktracks := ABacktracks;
    if not LGraph.TrySolve(LOptions, LReport) then
    begin
      if LReport.Status = gssBacktrackLimit then
      begin
        Result := csLimit;
      end;
      Exit;
    end;
    for LIndex := 0 to High(AChoices) do
    begin
      if LGraph.Entry[0, 0, 0].Value = StateName(LIndex, 0) then
      begin
        for LPosition := 1 to AExtent - 1 do
        begin
          if LGraph.Entry[LPosition, 0, 0].Value <> StateName(LIndex, LPosition) then
          begin
            Exit;
          end;
        end;
        ASelected := LIndex;
        Exit(csResolved);
      end;
    end;
  finally
    LGraph.Free;
  end;
end;

function CollapseExtent(const AChoices: TPredictions; const AExtent: Integer;
  const ASeed: Cardinal; const ABacktracks: Integer; out ASelected: Integer): TCollapseState;
var
  LIndices: array of Integer;
  LBlocks: TPredictions;
  LPiece: TPredictions;
  LCapacity: Integer;
  LIndex: Integer;
  LCount: Integer;
  LBlock: Integer;
  LLocal: Integer;
begin
  ASelected := -1;
  if AExtent > MaximumPieceStates then
  begin
    Exit(csLimit);
  end;
  if (AExtent <= 0) or (Length(AChoices) <= MaximumPieceStates div AExtent) then
  begin
    Exit(SolvePiece(AChoices, AExtent, ASeed, ABacktracks, ASelected));
  end;
  { Partition whole paths, never the learned island. First choose a piece
    by its aggregate support, then solve only its byte layers. }
  LCapacity := MaximumPieceStates div AExtent;
  SetLength(LIndices, Length(AChoices));
  LCount := 0;
  for LIndex := 0 to High(AChoices) do
  begin
    if Length(AChoices[LIndex].Link.Value) = AExtent then
    begin
      LIndices[LCount] := LIndex;
      Inc(LCount);
    end;
  end;
  if LCount = 0 then
  begin
    Exit(csContradiction);
  end;
  SetLength(LBlocks, (LCount - 1) div LCapacity + 1);
  for LIndex := 0 to LCount - 1 do
  begin
    LBlock := LIndex div LCapacity;
    LBlocks[LBlock].Link.Value := 'p';
    LBlocks[LBlock].Probability := LBlocks[LBlock].Probability +
      AChoices[LIndices[LIndex]].Probability / LCapacity;
  end;
  Result := CollapseExtent(LBlocks, 1, ASeed, ABacktracks, LBlock);
  if Result <> csResolved then
  begin
    Exit;
  end;
  LIndex := LBlock * LCapacity;
  if LCapacity > LCount - LIndex then
  begin
    LCapacity := LCount - LIndex;
  end;
  SetLength(LPiece, LCapacity);
  for LLocal := 0 to High(LPiece) do
  begin
    LPiece[LLocal] := AChoices[LIndices[LIndex + LLocal]];
  end;
  Result := SolvePiece(LPiece, AExtent, ASeed xor Cardinal(LBlock + 1), ABacktracks, LLocal);
  if Result = csResolved then
  begin
    ASelected := LIndices[LIndex + LLocal];
  end;
end;

end.
