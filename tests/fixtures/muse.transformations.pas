(*
Copyright (c) 2026 mr-highball
SPDX-License-Identifier: LicenseRef-Muse-NC-1.0
Muse - noncommercial research and use with attribution.
Commercial use requires written permission. See LICENSE and NOTICE.md.
*)

unit muse.transformations;

{$mode delphi}
{$H+}

interface

uses
  muse.model;

const
  MaximumRecords = 32;
  MaximumRecordBytes = 96;
  MaximumViews = 64;
  MaximumPatches = 16;

type
  TChange = record
    Offset: Integer;
    Before: RawByteString;
    After: RawByteString;
    BeforeOwner: Cardinal;
    AfterOwner: Cardinal;
    Factor: Integer;
  end;
  TChanges = array of TChange;
  TEditEdge = record
    Source: Integer;
    Target: Integer;
    Input: TChange;
    Effects: TChanges;
    Support: Integer;
    Conflict: Integer;
  end;
  TEditEdges = array of TEditEdge;
  TView = record
    Marker: RawByteString;
    Prompts: TMuseSpans;
    Responses: TMuseSpans;
    Edges: TEditEdges;
  end;
  TViews = array of TView;
  TTransformModel = record
    ModelId: String;
    Revision: String;
    Records: Integer;
    Views: TViews;
  end;
  TFactor = record
    Input: TChange;
    Support: Integer;
    Conflict: Integer;
  end;
  TTransformGraph = record
    Marker: RawByteString;
    Base: RawByteString;
    Factors: array[0..1] of TFactor;
    Patches: TChanges;
    Matches: Integer;
    Reads: Integer;
  end;
  TGraphStatus = (gsReady, gsNoProposal, gsAmbiguous, gsIncompatible, gsMissingOwner, gsLimit);

function LearnTransformations(const ARecords: TMuseSpans; const AReader: TMuseReader;
  const AShuffle: Boolean): TTransformModel;
function Propose(const AModel: TTransformModel; const AReader: TMuseReader;
  const APrompt: RawByteString; out AGraph: TTransformGraph): TGraphStatus;
function Render(const AGraph: TTransformGraph; const AChanged: array of Boolean): RawByteString;

implementation

uses
  SysUtils;

{ A bounded research model, never published as a normal Argo revision.
  Learn each shared boundary hypothesis without seeing any query. }
function CanonicalRecords(const ARecords: TMuseSpans): TMuseSpans;
var
  LBytes: RawByteString;
  LAt: Integer;
  LIndex: Integer;
begin
  Result := nil;
  for LBytes in ARecords do
  begin
    if Length(LBytes) > MaximumRecordBytes then
    begin
      raise EArgumentException.Create('Transform record too large');
    end;
    LAt := 0;
    while (LAt < Length(Result)) and (Result[LAt] < LBytes) do
    begin
      Inc(LAt);
    end;
    if (LAt < Length(Result)) and (Result[LAt] = LBytes) then
    begin
      Continue;
    end;
    if Length(Result) >= MaximumRecords then
    begin
      raise EArgumentException.Create('Too many transform records');
    end;
    SetLength(Result, Length(Result) + 1);
    for LIndex := High(Result) downto LAt + 1 do
    begin
      Result[LIndex] := Result[LIndex - 1];
    end;
    Result[LAt] := LBytes;
  end;
end;

function SplitRecords(const ARecords: TMuseSpans; const AMarker: RawByteString;
  out AView: TView): Boolean;
var
  LAt: Integer;
  LIndex: Integer;
  LOther: Integer;
  LEnd: Integer;
begin
  Result := False;
  AView := Default(TView);
  AView.Marker := AMarker;
  SetLength(AView.Prompts, Length(ARecords));
  SetLength(AView.Responses, Length(ARecords));
  for LIndex := 0 to High(ARecords) do
  begin
    LAt := Pos(AMarker, ARecords[LIndex]);
    LEnd := LAt + Length(AMarker) - 1;
    if (LAt = 0) or (LEnd = Length(ARecords[LIndex])) or
      (Pos(AMarker, ARecords[LIndex], LAt + 1) <> 0) then
    begin
      Exit;
    end;
    AView.Prompts[LIndex] := Copy(ARecords[LIndex], 1, LEnd);
    AView.Responses[LIndex] := Copy(ARecords[LIndex], LEnd + 1, MaxInt);
    for LOther := 0 to LIndex - 1 do
    begin
      if AView.Prompts[LOther] = AView.Prompts[LIndex] then
      begin
        Exit;
      end;
    end;
  end;
  Result := True;
end;

function Difference(const AFrom, ATo: RawByteString): TChange;
var
  LStart: Integer;
  LLeft: Integer;
  LRight: Integer;
begin
  Result := Default(TChange);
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
  Result.Offset := LStart;
  Result.Before := Copy(AFrom, LStart, LLeft - LStart + 1);
  Result.After := Copy(ATo, LStart, LRight - LStart + 1);
end;

{ Try one repeated substitution across separated sites before accepting
  the whole differing middle as a single patch. Verify the entire edit. }
function RepeatedEdit(const ADelta: TChange; const AWidth, ANewWidth: Integer;
  out AEffects: TChanges): Boolean;
var
  LOld: RawByteString;
  LNew: RawByteString;
  LLeft: Integer;
  LRight: Integer;
  LCount: Integer;
begin
  Result := False;
  AEffects := nil;
  LOld := Copy(ADelta.Before, 1, AWidth);
  LNew := Copy(ADelta.After, 1, ANewWidth);
  LLeft := 1;
  LRight := 1;
  while (LLeft <= Length(ADelta.Before)) and (LRight <= Length(ADelta.After)) do
  begin
    if ADelta.Before[LLeft] = ADelta.After[LRight] then
    begin
      Inc(LLeft);
      Inc(LRight);
      Continue;
    end;
    if (Copy(ADelta.Before, LLeft, AWidth) <> LOld) or
      (Copy(ADelta.After, LRight, ANewWidth) <> LNew) then
    begin
      Exit;
    end;
    LCount := Length(AEffects);
    if LCount >= MaximumPatches then
    begin
      Exit;
    end;
    SetLength(AEffects, LCount + 1);
    AEffects[LCount].Offset := ADelta.Offset + LLeft - 1;
    AEffects[LCount].Before := LOld;
    AEffects[LCount].After := LNew;
    Inc(LLeft, AWidth);
    Inc(LRight, ANewWidth);
  end;
  Result := (Length(AEffects) > 1) and (LLeft > Length(ADelta.Before)) and
    (LRight > Length(ADelta.After));
end;

function Effects(const AFrom, ATo: RawByteString): TChanges;
var
  LDelta: TChange;
  LWidth: Integer;
  LNewWidth: Integer;
begin
  Result := nil;
  if AFrom = ATo then
  begin
    Exit;
  end;
  LDelta := Difference(AFrom, ATo);
  for LWidth := 1 to Length(LDelta.Before) div 2 do
  begin
    if Copy(LDelta.Before, 1, LWidth) <>
      Copy(LDelta.Before, Length(LDelta.Before) - LWidth + 1, LWidth) then
    begin
      Continue;
    end;
    for LNewWidth := 1 to Length(LDelta.After) div 2 do
    begin
      if (Copy(LDelta.After, 1, LNewWidth) =
        Copy(LDelta.After, Length(LDelta.After) - LNewWidth + 1, LNewWidth)) and
        RepeatedEdit(LDelta, LWidth, LNewWidth, Result) then
      begin
        Exit;
      end;
    end;
  end;
  SetLength(Result, 1);
  Result[0] := LDelta;
end;

function SameEdit(const ALeft, ARight: TChange): Boolean;
begin
  Result := (ALeft.Before = ARight.Before) and (ALeft.After = ARight.After);
end;

function SameEffects(const ALeft, ARight: TChanges): Boolean;
var
  LIndex: Integer;
begin
  if Length(ALeft) <> Length(ARight) then
  begin
    Exit(False);
  end;
  for LIndex := 0 to High(ALeft) do
  begin
    if not SameEdit(ALeft[LIndex], ARight[LIndex]) then
    begin
      Exit(False);
    end;
  end;
  Result := True;
end;

procedure BuildEdges(var AView: TView; const AShuffle: Boolean);
var
  LSource: Integer;
  LTarget: Integer;
  LIndex: Integer;
  LOther: Integer;
  LState: Cardinal;
  LTemp: RawByteString;
  LCount: Integer;
  LVotes: array[0..MaximumRecords - 1] of Integer;
begin
  LCount := Length(AView.Prompts);
  if AShuffle then
  begin
    LState := 42;
    for LIndex := LCount - 1 downto 1 do
    begin
      LState := Cardinal((QWord(LState) * 1664525 + 1013904223) and $FFFFFFFF);
      LOther := Integer(LState mod Cardinal(LIndex));
      LTemp := AView.Responses[LIndex];
      AView.Responses[LIndex] := AView.Responses[LOther];
      AView.Responses[LOther] := LTemp;
    end;
  end;
  SetLength(AView.Edges, LCount * (LCount - 1));
  LIndex := 0;
  for LSource := 0 to LCount - 1 do
  begin
    for LTarget := 0 to LCount - 1 do
    begin
      if LSource = LTarget then
      begin
        Continue;
      end;
      AView.Edges[LIndex].Source := LSource;
      AView.Edges[LIndex].Target := LTarget;
      AView.Edges[LIndex].Input := Difference(AView.Prompts[LSource], AView.Prompts[LTarget]);
      AView.Edges[LIndex].Effects := Effects(AView.Responses[LSource], AView.Responses[LTarget]);
      Inc(LIndex);
    end;
  end;
  { Count across distinct sources. Offsets can drift as context changes. }
  for LIndex := 0 to High(AView.Edges) do
  begin
    FillChar(LVotes, SizeOf(LVotes), 0);
    for LOther := 0 to High(AView.Edges) do
    begin
      if not SameEdit(AView.Edges[LIndex].Input, AView.Edges[LOther].Input) then
      begin
        Continue;
      end;
      LSource := AView.Edges[LOther].Source;
      if not SameEffects(AView.Edges[LIndex].Effects, AView.Edges[LOther].Effects) then
      begin
        LVotes[LSource] := -1;
      end
      else if LVotes[LSource] = 0 then
      begin
        LVotes[LSource] := 1;
      end;
    end;
    for LSource := 0 to LCount - 1 do
    begin
      if LVotes[LSource] > 0 then
      begin
        Inc(AView.Edges[LIndex].Support);
      end
      else if LVotes[LSource] < 0 then
      begin
        Inc(AView.Edges[LIndex].Conflict);
      end;
    end;
  end;
end;

function LearnTransformations(const ARecords: TMuseSpans; const AReader: TMuseReader;
  const AShuffle: Boolean): TTransformModel;
var
  LRecords: TMuseSpans;
  LWidth: Integer;
  LAt: Integer;
  LIndex: Integer;
  LMarker: RawByteString;
  LView: TView;
  LExisting: TView;
  LDuplicate: Boolean;
begin
  Result := Default(TTransformModel);
  Result.ModelId := AReader.ModelId;
  Result.Revision := AReader.Revision;
  LRecords := CanonicalRecords(ARecords);
  Result.Records := Length(LRecords);
  if Result.Records < 3 then
  begin
    Exit;
  end;
  for LWidth := 1 to 4 do
  begin
    for LAt := 1 to Length(LRecords[0]) - LWidth do
    begin
      LMarker := Copy(LRecords[0], LAt, LWidth);
      if not SplitRecords(LRecords, LMarker, LView) then
      begin
        Continue;
      end;
      LDuplicate := False;
      for LExisting in Result.Views do
      begin
        if Copy(LMarker, Length(LMarker) - Length(LExisting.Marker) + 1, MaxInt) =
          LExisting.Marker then
        begin
          LDuplicate := True;
          Break;
        end;
      end;
      if LDuplicate then
      begin
        Continue;
      end;
      LIndex := Length(Result.Views);
      if LIndex >= MaximumViews then
      begin
        raise EArgumentException.Create('Too many transform boundaries');
      end;
      BuildEdges(LView, AShuffle);
      SetLength(Result.Views, LIndex + 1);
      Result.Views[LIndex] := LView;
    end;
  end;
end;

function Active(const AEdge: TEditEdge): Boolean;
begin
  Result := (Length(AEdge.Effects) > 0) and (AEdge.Support >= 2) and
    (AEdge.Support > AEdge.Conflict);
end;

function Independent(const ALeft, ARight: TChange): Boolean;
begin
  Result := (ALeft.Offset < ARight.Offset) and
    (ALeft.Offset + Length(ALeft.Before) <= ARight.Offset);
end;

function Rewrites(const ABase, AQuery: RawByteString;
  const AFirst, ASecond: TChange): Boolean;
var
  LStart: Integer;
begin
  if not Independent(AFirst, ASecond) then
  begin
    Exit(False);
  end;
  LStart := AFirst.Offset + Length(AFirst.Before);
  Result := AQuery = Copy(ABase, 1, AFirst.Offset - 1) + AFirst.After +
    Copy(ABase, LStart, ASecond.Offset - LStart) + ASecond.After +
    Copy(ABase, ASecond.Offset + Length(ASecond.Before), MaxInt);
end;

function Combine(const ALeft, ARight: TChanges; out AResult: TChanges): Boolean;
var
  LIndex: Integer;
  LLeft: Integer;
  LRight: Integer;
begin
  Result := False;
  LLeft := 0;
  LRight := 0;
  SetLength(AResult, Length(ALeft) + Length(ARight));
  for LIndex := 0 to High(AResult) do
  begin
    if (LRight >= Length(ARight)) or ((LLeft < Length(ALeft)) and
      (ALeft[LLeft].Offset < ARight[LRight].Offset)) then
    begin
      AResult[LIndex] := ALeft[LLeft];
      AResult[LIndex].Factor := 0;
      Inc(LLeft);
    end
    else
    begin
      AResult[LIndex] := ARight[LRight];
      AResult[LIndex].Factor := 1;
      Inc(LRight);
    end;
    if (LIndex > 0) and not Independent(AResult[LIndex - 1], AResult[LIndex]) then
    begin
      Exit;
    end;
  end;
  Result := True;
end;

function BindChange(const AReader: TMuseReader; var AChange: TChange;
  var AReads: Integer): Boolean;

  function Bind(const ASpan: RawByteString; out AOwner: Cardinal): Boolean;
  var
    LIsland: TMuseIsland;
    LSpan: RawByteString;
  begin
    AOwner := 0;
    if ASpan = '' then
    begin
      Exit(True);
    end;
    Inc(AReads);
    if AReader.FindSpan(ASpan, AOwner) <> rsReady then
    begin
      Exit(False);
    end;
    Inc(AReads);
    if (AReader.ReadIsland(AOwner, LIsland) <> rsReady) or (LIsland.Id <> AOwner) then
    begin
      Exit(False);
    end;
    for LSpan in LIsland.Spans do
    begin
      if LSpan = ASpan then
      begin
        Exit(True);
      end;
    end;
    Result := False;
  end;

begin
  Result := Bind(AChange.Before, AChange.BeforeOwner) and
    Bind(AChange.After, AChange.AfterOwner);
end;

function Factor(const AEdge: TEditEdge): TFactor;
begin
  Result.Input := AEdge.Input;
  Result.Support := AEdge.Support;
  Result.Conflict := AEdge.Conflict;
end;

function Propose(const AModel: TTransformModel; const AReader: TMuseReader;
  const APrompt: RawByteString; out AGraph: TTransformGraph): TGraphStatus;
var
  LView: TView;
  LBase: Integer;
  LFirst: Integer;
  LLast: Integer;
  LLeft: Integer;
  LRight: Integer;
  LScore: Integer;
  LBest: Integer;
  LIndex: Integer;
  LPatches: TChanges;
  LAmbiguous: Boolean;

  function Projection(const ABase: RawByteString; const APatches: TChanges): RawByteString;
  var
    LProposed: TTransformGraph;
    LUse: array of Boolean;
    LSlot: Integer;
  begin
    LProposed := Default(TTransformGraph);
    LProposed.Base := ABase;
    LProposed.Patches := APatches;
    LUse := nil;
    SetLength(LUse, Length(APatches));
    for LSlot := 0 to High(LUse) do
    begin
      LUse[LSlot] := True;
    end;
    Result := Render(LProposed, LUse);
  end;

begin
  LAmbiguous := False;
  AGraph := Default(TTransformGraph);
  if (AModel.ModelId <> AReader.ModelId) or (AModel.Revision <> AReader.Revision) then
  begin
    Exit(gsIncompatible);
  end;
  if Length(APrompt) > MaximumRecordBytes then
  begin
    Exit(gsLimit);
  end;
  LBest := 0;
  for LView in AModel.Views do
  begin
    if (Length(APrompt) < Length(LView.Marker)) or
      (Copy(APrompt, Length(APrompt) - Length(LView.Marker) + 1, MaxInt) <> LView.Marker) then
    begin
      Continue;
    end;
    for LBase := 0 to High(LView.Prompts) do
    begin
      if APrompt = LView.Prompts[LBase] then
      begin
        Exit(gsNoProposal);
      end;
    end;
    for LBase := 0 to High(LView.Prompts) do
    begin
      LFirst := LBase * (AModel.Records - 1);
      LLast := LFirst + AModel.Records - 2;
      for LLeft := LFirst to LLast do
      begin
        if not Active(LView.Edges[LLeft]) then
        begin
          Continue;
        end;
        for LRight := LFirst to LLast do
        begin
          if not Active(LView.Edges[LRight]) or not Rewrites(LView.Prompts[LBase],
            APrompt, LView.Edges[LLeft].Input, LView.Edges[LRight].Input) or
            not Combine(LView.Edges[LLeft].Effects, LView.Edges[LRight].Effects, LPatches) then
          begin
            Continue;
          end;
          Inc(AGraph.Matches);
          LScore := LView.Edges[LLeft].Support - LView.Edges[LLeft].Conflict +
            LView.Edges[LRight].Support - LView.Edges[LRight].Conflict;
          if LScore > LBest then
          begin
            LAmbiguous := False;
            LBest := LScore;
            AGraph.Marker := LView.Marker;
            AGraph.Base := LView.Responses[LBase];
            AGraph.Factors[0] := Factor(LView.Edges[LLeft]);
            AGraph.Factors[1] := Factor(LView.Edges[LRight]);
            AGraph.Patches := Copy(LPatches);
          end
          else if (LScore = LBest) and not LAmbiguous then
          begin
            { Disagreement can only veto a proposal, never add evidence. }
            LAmbiguous := Projection(LView.Responses[LBase], LPatches) <>
              Projection(AGraph.Base, AGraph.Patches);
          end;
        end;
      end;
    end;
  end;
  if LAmbiguous then
  begin
    AGraph := Default(TTransformGraph);
    Exit(gsAmbiguous);
  end;
  if LBest = 0 then
  begin
    Exit(gsNoProposal);
  end;
  if Length(AGraph.Patches) > MaximumPatches then
  begin
    Exit(gsLimit);
  end;
  for LIndex := 0 to 1 do
  begin
    if not BindChange(AReader, AGraph.Factors[LIndex].Input, AGraph.Reads) then
    begin
      Exit(gsMissingOwner);
    end;
  end;
  for LIndex := 0 to High(AGraph.Patches) do
  begin
    if not BindChange(AReader, AGraph.Patches[LIndex], AGraph.Reads) then
    begin
      Exit(gsMissingOwner);
    end;
  end;
  Result := gsReady;
end;

function Render(const AGraph: TTransformGraph; const AChanged: array of Boolean): RawByteString;
var
  LIndex: Integer;
  LAt: Integer;
  LChange: TChange;
begin
  if Length(AChanged) <> Length(AGraph.Patches) then
  begin
    raise EArgumentException.Create('Transform assignment length mismatch');
  end;
  Result := '';
  LAt := 1;
  for LIndex := 0 to High(AGraph.Patches) do
  begin
    LChange := AGraph.Patches[LIndex];
    if (LChange.Offset < LAt) or (Copy(AGraph.Base, LChange.Offset,
      Length(LChange.Before)) <> LChange.Before) then
    begin
      raise EArgumentException.Create('Invalid transform source span');
    end;
    Result := Result + Copy(AGraph.Base, LAt, LChange.Offset - LAt);
    if AChanged[LIndex] then
    begin
      Result := Result + LChange.After;
    end
    else
    begin
      Result := Result + LChange.Before;
    end;
    LAt := LChange.Offset + Length(LChange.Before);
  end;
  Result := Result + Copy(AGraph.Base, LAt, MaxInt);
end;

end.
