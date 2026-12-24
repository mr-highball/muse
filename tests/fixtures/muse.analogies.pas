(*
Copyright (c) 2026 mr-highball
SPDX-License-Identifier: LicenseRef-Muse-NC-1.0
Muse - noncommercial research and use with attribution.
Commercial use requires written permission. See LICENSE and NOTICE.md.
*)

unit muse.analogies;

{$mode delphi}
{$H+}

interface

uses
  muse.model;

type
  TAnalogy = record
    Bytes: RawByteString;
    Paths: Integer;
    Bases: Integer;
  end;

function InferAnalogy(const APrompts, AOutputs: TMuseSpans;
  const APrompt: RawByteString): TAnalogy;
function InferRecordAnalogy(const ARecords: TMuseSpans; const APrompt: RawByteString;
  const AShuffle: Boolean; out AMarker: RawByteString): TAnalogy;
procedure CheckAnalogies;

implementation

uses
  SysUtils,
  muse.checks;

type
  TEdit = record
    Before: RawByteString;
    After: RawByteString;
  end;
  TVote = record
    Candidate: TAnalogy;
    LastBase: Integer;
  end;
  TVotes = array of TVote;

{ Extract the middle after removing the maximal common edges. This
  control has paired records, but no field boundaries or test answer. }
function Difference(const AFrom, ATo: RawByteString): TEdit;
var
  LStart: Integer;
  LLeft: Integer;
  LRight: Integer;
begin
  LStart := 1;
  LLeft := Length(AFrom);
  LRight := Length(ATo);
  while (LStart <= LLeft) and (LStart <= LRight) and
    (AFrom[LStart] = ATo[LStart]) do
  begin
    Inc(LStart);
  end;
  while (LLeft >= LStart) and (LRight >= LStart) and
    (AFrom[LLeft] = ATo[LRight]) do
  begin
    Dec(LLeft);
    Dec(LRight);
  end;
  Result.Before := Copy(AFrom, LStart, LLeft - LStart + 1);
  Result.After := Copy(ATo, LStart, LRight - LStart + 1);
end;

function Transfer(const AFrom, ATo, ABase: RawByteString;
  out AResult: RawByteString): Boolean;
var
  LEdit: TEdit;
  LIndex: Integer;
  LAt: Integer;
begin
  Result := False;
  LEdit := Difference(AFrom, ATo);
  if (LEdit.Before = '') or (LEdit.After = '') then
  begin
    Exit;
  end;
  { Repeated substitutions of the same byte can occur in non-adjacent
    positions. Admit that rule only if it reproduces the whole example. }
  if (Length(LEdit.Before) = Length(LEdit.After)) and
    (Length(LEdit.Before) > 1) then
  begin
    AResult := AFrom;
    for LIndex := 1 to Length(AResult) do
    begin
      if AResult[LIndex] = LEdit.Before[1] then
      begin
        AResult[LIndex] := LEdit.After[1];
      end;
    end;
    if AResult = ATo then
    begin
      AResult := ABase;
      for LIndex := 1 to Length(AResult) do
      begin
        if AResult[LIndex] = LEdit.Before[1] then
        begin
          AResult[LIndex] := LEdit.After[1];
        end;
      end;
      Exit(AResult <> ABase);
    end;
  end;
  LAt := Pos(LEdit.Before, ABase);
  if (LAt = 0) or (Pos(LEdit.Before, ABase, LAt + 1) > 0) then
  begin
    Exit;
  end;
  AResult := Copy(ABase, 1, LAt - 1) + LEdit.After +
    Copy(ABase, LAt + Length(LEdit.Before), MaxInt);
  Result := True;
end;

procedure Vote(var AVotes: TVotes; const ABase: Integer; const ABytes: RawByteString);
var
  LIndex: Integer;
begin
  LIndex := 0;
  while (LIndex < Length(AVotes)) and (AVotes[LIndex].Candidate.Bytes <> ABytes) do
  begin
    Inc(LIndex);
  end;
  if LIndex = Length(AVotes) then
  begin
    SetLength(AVotes, LIndex + 1);
    AVotes[LIndex].Candidate.Bytes := ABytes;
    AVotes[LIndex].LastBase := -1;
  end;
  Inc(AVotes[LIndex].Candidate.Paths);
  if AVotes[LIndex].LastBase <> ABase then
  begin
    Inc(AVotes[LIndex].Candidate.Bases);
    AVotes[LIndex].LastBase := ABase;
  end;
end;

{ For a base record B and query Q, find other records X and Y having
  the same prompt edit X -> Y as B -> Q. Transfer the response edit
  to B. Each distinct base votes at most once per candidate. }
function InferAnalogy(const APrompts, AOutputs: TMuseSpans;
  const APrompt: RawByteString): TAnalogy;
var
  LBase: Integer;
  LFrom: Integer;
  LTo: Integer;
  LNeeded: TEdit;
  LObserved: TEdit;
  LProposal: RawByteString;
  LVotes: TVotes;
  LVote: TVote;
  LTied: Boolean;
begin
  Check(Length(APrompts) = Length(AOutputs), 'Unpaired analogy examples');
  Result := Default(TAnalogy);
  LVotes := nil;
  for LBase := 0 to High(APrompts) do
  begin
    for LFrom := 0 to LBase - 1 do
    begin
      Check(APrompts[LBase] <> APrompts[LFrom], 'Duplicate analogy prompt');
    end;
    LNeeded := Difference(APrompts[LBase], APrompt);
    if (LNeeded.Before = '') or (LNeeded.After = '') then
    begin
      Continue;
    end;
    for LFrom := 0 to High(APrompts) do
    begin
      for LTo := 0 to High(APrompts) do
      begin
        if (LFrom = LTo) or (LFrom = LBase) or (LTo = LBase) then
        begin
          Continue;
        end;
        LObserved := Difference(APrompts[LFrom], APrompts[LTo]);
        if (LObserved.Before = LNeeded.Before) and (LObserved.After = LNeeded.After) and
          Transfer(AOutputs[LFrom], AOutputs[LTo], AOutputs[LBase], LProposal) then
        begin
          Vote(LVotes, LBase, LProposal);
        end;
      end;
    end;
  end;
  LTied := False;
  for LVote in LVotes do
  begin
    if LVote.Candidate.Bases > Result.Bases then
    begin
      Result := LVote.Candidate;
      LTied := False;
    end
    else if LVote.Candidate.Bases = Result.Bases then
    begin
      LTied := True;
    end;
  end;
  if LTied or (Result.Bases < 2) then
  begin
    Result := Default(TAnalogy);
  end;
end;

{ Use the shortest query suffix that occurs exactly once in every record.
  This assumption can be tested here because record boundaries are known.
  Reject conflicting responses and do not let duplicate records add votes. }
function InferRecordAnalogy(const ARecords: TMuseSpans; const APrompt: RawByteString;
  const AShuffle: Boolean; out AMarker: RawByteString): TAnalogy;
var
  LWidth: Integer;
  LAt: Integer;
  LEnd: Integer;
  LRecord: RawByteString;
  LPrompt: RawByteString;
  LOutput: RawByteString;
  LPrompts: TMuseSpans;
  LOutputs: TMuseSpans;
  LIndex: Integer;
  LOther: Integer;
  LUnique: Boolean;
  LState: Cardinal;
begin
  Result := Default(TAnalogy);
  AMarker := '';
  if Length(ARecords) < 3 then
  begin
    Exit;
  end;
  for LWidth := 1 to Length(APrompt) do
  begin
    AMarker := Copy(APrompt, Length(APrompt) - LWidth + 1, LWidth);
    LUnique := True;
    for LRecord in ARecords do
    begin
      LAt := Pos(AMarker, LRecord);
      if (LAt = 0) or (Pos(AMarker, LRecord, LAt + 1) > 0) then
      begin
        LUnique := False;
        Break;
      end;
    end;
    if LUnique then
    begin
      Break;
    end;
    AMarker := '';
  end;
  if AMarker = '' then
  begin
    Exit;
  end;
  LPrompts := nil;
  LOutputs := nil;
  for LRecord in ARecords do
  begin
    LEnd := Pos(AMarker, LRecord) + Length(AMarker) - 1;
    LPrompt := Copy(LRecord, 1, LEnd);
    LOutput := Copy(LRecord, LEnd + 1, MaxInt);
    LIndex := 0;
    while (LIndex < Length(LPrompts)) and (LPrompts[LIndex] <> LPrompt) do
    begin
      Inc(LIndex);
    end;
    if LIndex = Length(LPrompts) then
    begin
      SetLength(LPrompts, LIndex + 1);
      SetLength(LOutputs, LIndex + 1);
      LPrompts[LIndex] := LPrompt;
      LOutputs[LIndex] := LOutput;
    end
    else if LOutputs[LIndex] <> LOutput then
    begin
      Exit;
    end;
  end;
  if AShuffle then
  begin
    { Sattolo's algorithm moves every distinct record's response. }
    LState := 42;
    for LIndex := High(LOutputs) downto 1 do
    begin
      LState := Cardinal((QWord(LState) * 1664525 + 1013904223) and $FFFFFFFF);
      LOther := Integer(LState mod Cardinal(LIndex));
      LOutput := LOutputs[LIndex];
      LOutputs[LIndex] := LOutputs[LOther];
      LOutputs[LOther] := LOutput;
    end;
  end;
  Result := InferAnalogy(LPrompts, LOutputs, APrompt);
end;

procedure CheckAnalogies;
var
  LMarker: RawByteString;
  LResult: TAnalogy;
begin
  LResult := InferAnalogy(['Ax', 'Ay', 'Bx'], ['U'#0'U', 'U'#$FF'U', 'V'#0'V'], 'By');
  Check((LResult.Bytes = 'V'#$FF'V') and (LResult.Bases = 2) and
    (LResult.Paths = 2), 'Missing convergent byte edits');
  LResult := InferAnalogy(['Ax', 'Ay'], ['1', '2'], 'By');
  Check(LResult.Bases = 0, 'Accepted unsupported analogy');
  LResult := InferRecordAnalogy(['Ax:1a', 'Ay:1b', 'Bx:2a', 'Ax:1a'], 'By:', False, LMarker);
  Check((LMarker = ':') and (LResult.Bytes = '2b') and (LResult.Paths = 2),
    'Inferred boundary or repeated record');
  LResult := InferRecordAnalogy(['Ax:1a', 'Ay:1b', 'Bx:2a', 'Ax:30'], 'By:', False, LMarker);
  Check(LResult.Bases = 0, 'Accepted conflicting responses');
  LResult := InferRecordAnalogy(['Ax:1a', 'Ay:1b', 'Bx:2a'], 'By?', False, LMarker);
  Check((LMarker = '') and (LResult.Bases = 0), 'Accepted an absent boundary');
end;

end.
