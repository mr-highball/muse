(*
Copyright (c) 2026 mr-highball
SPDX-License-Identifier: LicenseRef-Muse-NC-1.0
Muse - noncommercial research and use with attribution.
Commercial use requires written permission. See LICENSE and NOTICE.md.
*)
unit muse.endings;

{$mode delphi}
{$H+}

interface

uses
  muse.model;

type
  TBoundary = record
    Ends: Int64;
    Total: Int64;
    OtherEnds: Int64;
    OtherTotal: Int64;
  end;
  TEndingPath = record
    Bytes: RawByteString;
    Boundaries: array of TBoundary;
  end;

function FreezePath(const AReader: TMuseReader; const APrompt: RawByteString;
  const AMaxBytes: Integer): TEndingPath;
function SelectEnding(const APath: TEndingPath; const AWeight: Integer;
  out AStopped: Boolean; const ASingletonsOnly: Boolean = False): RawByteString;

implementation

uses
  Classes,
  SysUtils,
  Math;

{ Count only unconditional one-byte successors and explicit source ends.
  Multi-byte spans can overlap those events and would double-count them. }
function ReadBoundary(const AReader: TMuseReader; const APrefix: RawByteString;
  out ACounts: TBoundary; out ANext: AnsiChar): Boolean;
var
  LWidth: Integer;
  LCue: RawByteString;
  LOwner: Cardinal;
  LIsland: TMuseIsland;
  LLink: TIslandLink;
  LEnds: Int64;
  LTotal: Int64;
  LBest: Int64;
  LStatus: TReadStatus;
begin
  Result := False;
  ACounts := Default(TBoundary);
  ANext := #0;
  for LWidth := Min(Length(APrefix), AReader.MaxSpan) downto 1 do
  begin
    LCue := Copy(APrefix, Length(APrefix) - LWidth + 1, LWidth);
    LStatus := AReader.FindSpan(LCue, LOwner);
    if LStatus = rsMissing then
    begin
      Continue;
    end;
    if (LStatus <> rsReady) or (AReader.ReadIsland(LOwner, LIsland) <> rsReady) then
    begin
      raise EReadError.Create('Unavailable ending evidence');
    end;
    LEnds := 0;
    LTotal := 0;
    LBest := 0;
    for LLink in LIsland.Links do
    begin
      if (LLink.Cue <> LCue) or (LLink.Given <> '') or
        (Length(LLink.Value) > 1) or (LLink.Support <= 0) then
      begin
        Continue;
      end;
      Inc(LTotal, LLink.Support);
      if LLink.Value = '' then
      begin
        Inc(LEnds, LLink.Support);
      end
      else if not Result and ((LLink.Support > LBest) or
        ((LLink.Support = LBest) and (LLink.Value[1] < ANext))) then
      begin
        LBest := LLink.Support;
        ANext := LLink.Value[1];
      end;
    end;
    Result := Result or (LBest > 0);
    if ACounts.Total = 0 then
    begin
      ACounts.Total := LTotal;
      ACounts.Ends := LEnds;
    end
    else if (LTotal > ACounts.Total) and (LEnds >= ACounts.Ends) and
      (LTotal - LEnds >= ACounts.Total - ACounts.Ends) then
    begin
      { On unpruned evidence, subtract the longer cue's observations
        from the first shorter cue with additional observations. }
      ACounts.OtherTotal := LTotal - ACounts.Total;
      ACounts.OtherEnds := LEnds - ACounts.Ends;
      Exit;
    end;
  end;
end;

function FreezePath(const AReader: TMuseReader; const APrompt: RawByteString;
  const AMaxBytes: Integer): TEndingPath;
var
  LIndex: Integer;
  LCounts: TBoundary;
  LNext: AnsiChar;
  LHasNext: Boolean;
begin
  if (AReader = nil) or (AMaxBytes < 0) then
  begin
    raise EArgumentException.Create('Invalid path request');
  end;
  Result := Default(TEndingPath);
  SetLength(Result.Boundaries, AMaxBytes + 1);
  for LIndex := 0 to AMaxBytes do
  begin
    LHasNext := ReadBoundary(AReader, APrompt + Result.Bytes, LCounts, LNext);
    Result.Boundaries[LIndex] := LCounts;
    if not LHasNext or (LIndex = AMaxBytes) then
    begin
      Break;
    end;
    Result.Bytes := Result.Bytes + LNext;
  end;
  SetLength(Result.Boundaries, Length(Result.Bytes) + 1);
end;

function SelectEnding(const APath: TEndingPath; const AWeight: Integer;
  out AStopped: Boolean; const ASingletonsOnly: Boolean): RawByteString;
var
  LIndex: Integer;
  LCounts: TBoundary;
  LWeight: Integer;
  LEnds: Double;
  LProbability: Double;
  LSurvival: Double;
  LBest: Double;
  LLength: Integer;
begin
  if (AWeight < 0) or (Length(APath.Boundaries) <> Length(APath.Bytes) + 1) then
  begin
    raise EArgumentException.Create('Invalid ending comparison');
  end;
  LSurvival := 1;
  LBest := 0;
  LLength := 0;
  for LIndex := 0 to High(APath.Boundaries) do
  begin
    LCounts := APath.Boundaries[LIndex];
    if LCounts.Total = 0 then
    begin
      Break;
    end;
    LWeight := Min(Int64(AWeight), LCounts.OtherTotal);
    if ASingletonsOnly and (LCounts.Total > 1) then
    begin
      LWeight := 0;
    end;
    LEnds := LCounts.Ends;
    if LWeight > 0 then
    begin
      LEnds := LEnds + LWeight * (LCounts.OtherEnds / LCounts.OtherTotal);
    end;
    LProbability := LEnds / (LCounts.Total + LWeight);
    if LSurvival * LProbability > LBest then
    begin
      LBest := LSurvival * LProbability;
      LLength := LIndex;
    end;
    LSurvival := LSurvival * (1 - LProbability);
  end;
  { Remaining mass represents an unfinished answer. Never turn a cap
    or a lack of evidence into a successful empty completion. }
  AStopped := (LBest > 0) and (LBest >= LSurvival);
  if AStopped then
  begin
    Exit(Copy(APath.Bytes, 1, LLength));
  end;
  Result := APath.Bytes;
end;

end.
