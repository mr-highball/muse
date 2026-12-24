(*
Copyright (c) 2026 mr-highball
SPDX-License-Identifier: LicenseRef-Muse-NC-1.0
Muse - noncommercial research and use with attribution.
Commercial use requires written permission. See LICENSE and NOTICE.md.
*)

unit muse.linktransfer;

{$mode delphi}
{$H+}

interface

uses
  muse.model,
  muse.transformations;

type
  TPathMode = (pmInterior, pmBoundary, pmRepeat, pmJoint);
  TPathResolution = (prUnavailable, prConflict, prTied, prResolved);
  TLinkTransferStep = record
    Patch: Integer;
    ByteIndex: Integer;
    Factor: Integer;
    Source: Cardinal;
    Target: Cardinal;
    Cue: RawByteString;
    Given: RawByteString;
    Value: RawByteString;
    Support: Int64;
    Excluded: Boolean;
  end;
  TLinkTransferSteps = array of TLinkTransferStep;
  TLinkTransferTrace = record
    Steps: TLinkTransferSteps;
    MaskedSource: Cardinal;
    MaskedTarget: Cardinal;
    MaskedCue: RawByteString;
    MaskedGiven: RawByteString;
    MaskedValue: RawByteString;
  end;

function Reconstruct(const AReader: TMuseReader; const AGraph: TTransformGraph;
  const AMaskedFactor: Integer; out ARebuilt: TTransformGraph;
  out AReads: Integer): Boolean; overload;
function Reconstruct(const AReader: TMuseReader; const AGraph: TTransformGraph;
  const AMaskedFactor: Integer; out ARebuilt: TTransformGraph;
  out AReads: Integer; out ATrace: TLinkTransferTrace): Boolean; overload;

function ResolveTies(const AReader: TMuseReader; const AGraph: TTransformGraph;
  const AMode: TPathMode; out ARebuilt: TTransformGraph;
  out AReads, ARemoved: Integer): TPathResolution;

implementation

uses
  SysUtils,
  wfc_solver_reference;

type
  TCandidate = record
    Source: Cardinal;
    Target: Cardinal;
    Cue: RawByteString;
    Given: RawByteString;
    Value: RawByteString;
    Support: Int64;
  end;
  TCandidates = array of TCandidate;

function HasSpan(const AIsland: TMuseIsland;
  const ASpan: RawByteString): Boolean;
var
  LSpan: RawByteString;
begin
  for LSpan in AIsland.Spans do
  begin
    if LSpan = ASpan then
    begin
      Exit(True);
    end;
  end;
  Result := False;
end;

function ReadOwner(const AReader: TMuseReader; const ASpan: RawByteString;
  out AOwner: Cardinal; out AIsland: TMuseIsland;
  var AReads: Integer): Boolean;
begin
  Result := False;
  AOwner := 0;
  AIsland := Default(TMuseIsland);
  if ASpan = '' then
  begin
    Exit;
  end;
  Inc(AReads);
  if AReader.FindSpan(ASpan, AOwner) <> rsReady then
  begin
    Exit;
  end;
  Inc(AReads);
  if (AReader.ReadIsland(AOwner, AIsland) <> rsReady) or
    (AIsland.Id <> AOwner) or not HasSpan(AIsland, ASpan) then
  begin
    Exit;
  end;
  Result := True;
end;

function SameCandidate(const ALeft, ARight: TCandidate): Boolean;
begin
  Result := (ALeft.Source = ARight.Source) and
    (ALeft.Target = ARight.Target) and
    (ALeft.Cue = ARight.Cue) and
    (ALeft.Given = ARight.Given) and
    (ALeft.Value = ARight.Value);
end;

function SameMasked(const AItem: TCandidate;
  const ATrace: TLinkTransferTrace): Boolean;
begin
  Result := (ATrace.MaskedSource > 0) and
    (AItem.Source = ATrace.MaskedSource) and
    (AItem.Target = ATrace.MaskedTarget) and
    (AItem.Cue = ATrace.MaskedCue) and
    (AItem.Given = ATrace.MaskedGiven) and
    (AItem.Value = ATrace.MaskedValue);
end;

procedure AddCandidate(var AItems: TCandidates; const AItem: TCandidate);
var
  LIndex: Integer;
begin
  for LIndex := 0 to High(AItems) do
  begin
    if SameCandidate(AItems[LIndex], AItem) then
    begin
      if AItem.Support > AItems[LIndex].Support then
      begin
        AItems[LIndex].Support := AItem.Support;
      end;
      Exit;
    end;
  end;
  SetLength(AItems, Length(AItems) + 1);
  AItems[High(AItems)] := AItem;
end;

function Candidates(const AReader: TMuseReader; const ACue, AGiven: RawByteString;
  var AReads: Integer): TCandidates;
var
  LSource: Cardinal;
  LTarget: Cardinal;
  LIsland: TMuseIsland;
  LTargetIsland: TMuseIsland;
  LLink: TIslandLink;
  LItem: TCandidate;
begin
  Result := nil;
  if not ReadOwner(AReader, ACue, LSource, LIsland, AReads) then
  begin
    Exit;
  end;
  for LLink in LIsland.Links do
  begin
    if (LLink.Cue <> ACue) or (LLink.Given <> AGiven) or
      (Length(LLink.Value) <> 1) or (LLink.Support <= 0) then
    begin
      Continue;
    end;
    if not ReadOwner(AReader, LLink.Value, LTarget, LTargetIsland, AReads) or
      (LTarget <> LLink.Target) then
    begin
      Continue;
    end;
    LItem.Source := LSource;
    LItem.Target := LTarget;
    LItem.Cue := ACue;
    LItem.Given := AGiven;
    LItem.Value := LLink.Value;
    LItem.Support := LLink.Support;
    AddCandidate(Result, LItem);
  end;
end;

function Winner(const AItems: TCandidates; const AExclude: Boolean;
  const ATrace: TLinkTransferTrace; out AItem: TCandidate): Boolean;
var
  LCandidate: TCandidate;
  LFound: Boolean;
  LTied: Boolean;
begin
  AItem := Default(TCandidate);
  LFound := False;
  LTied := False;
  for LCandidate in AItems do
  begin
    if AExclude and SameMasked(LCandidate, ATrace) then
    begin
      Continue;
    end;
    if not LFound or (LCandidate.Support > AItem.Support) then
    begin
      AItem := LCandidate;
      LFound := True;
      LTied := False;
    end
    else if (LCandidate.Support = AItem.Support) and
      not SameCandidate(LCandidate, AItem) then
    begin
      LTied := True;
    end;
  end;
  Result := LFound and not LTied;
end;

procedure AddStep(var ATrace: TLinkTransferTrace; const APatch,
  AByteIndex, AFactor: Integer; const AItem: TCandidate;
  const AExcluded: Boolean);
var
  LIndex: Integer;
begin
  LIndex := Length(ATrace.Steps);
  SetLength(ATrace.Steps, LIndex + 1);
  ATrace.Steps[LIndex].Patch := APatch;
  ATrace.Steps[LIndex].ByteIndex := AByteIndex;
  ATrace.Steps[LIndex].Factor := AFactor;
  ATrace.Steps[LIndex].Source := AItem.Source;
  ATrace.Steps[LIndex].Target := AItem.Target;
  ATrace.Steps[LIndex].Cue := AItem.Cue;
  ATrace.Steps[LIndex].Given := AItem.Given;
  ATrace.Steps[LIndex].Value := AItem.Value;
  ATrace.Steps[LIndex].Support := AItem.Support;
  ATrace.Steps[LIndex].Excluded := AExcluded;
end;

function GivenSuffix(const AValue: RawByteString): RawByteString;
var
  LLength: Integer;
begin
  LLength := Length(AValue);
  if LLength > 4 then
  begin
    LLength := 4;
  end;
  Result := Copy(AValue, Length(AValue) - LLength + 1, LLength);
end;

function Reconstruct(const AReader: TMuseReader; const AGraph: TTransformGraph;
  const AMaskedFactor: Integer; out ARebuilt: TTransformGraph;
  out AReads: Integer; out ATrace: TLinkTransferTrace): Boolean;
var
  LByteIndex: Integer;
  LCandidates: TCandidates;
  LChange: TChange;
  LCue: RawByteString;
  LGiven: RawByteString;
  LIndex: Integer;
  LOrdinary: TCandidate;
  LOwner: Cardinal;
  LOwnerIsland: TMuseIsland;
  LSelected: TCandidate;
  LWidth: Integer;
begin
  Result := False;
  AReads := 0;
  ATrace := Default(TLinkTransferTrace);
  ARebuilt := Default(TTransformGraph);
  if (AReader = nil) or (AMaskedFactor < -1) or (AMaskedFactor > 1) then
  begin
    Exit;
  end;
  ARebuilt.Marker := AGraph.Marker;
  ARebuilt.Base := AGraph.Base;
  ARebuilt.Factors := AGraph.Factors;
  ARebuilt.Matches := AGraph.Matches;
  SetLength(ARebuilt.Patches, Length(AGraph.Patches));
  for LIndex := 0 to High(AGraph.Patches) do
  begin
    LChange := AGraph.Patches[LIndex];
    if (LChange.Factor < 0) or (LChange.Factor > 1) or
      (Length(AGraph.Factors[LChange.Factor].Input.After) = 0) then
    begin
      Exit;
    end;
    ARebuilt.Patches[LIndex].Offset := LChange.Offset;
    ARebuilt.Patches[LIndex].Before := LChange.Before;
    ARebuilt.Patches[LIndex].BeforeOwner := LChange.BeforeOwner;
    ARebuilt.Patches[LIndex].Factor := LChange.Factor;
    LWidth := Length(LChange.After);
    if LWidth <= 0 then
    begin
      Exit;
    end;
    LGiven := GivenSuffix(AGraph.Factors[LChange.Factor].Input.After);
    if LChange.Offset = 1 then
    begin
      LCue := Copy(AGraph.Marker, Length(AGraph.Marker), 1);
    end
    else
    begin
      LCue := Copy(AGraph.Base, LChange.Offset - 1, 1);
    end;
    if LCue = '' then
    begin
      Exit;
    end;
    for LByteIndex := 1 to LWidth do
    begin
      LCandidates := Candidates(AReader, LCue, LGiven, AReads);
      if not Winner(LCandidates, False, ATrace, LOrdinary) then
      begin
        Exit;
      end;
      if (AMaskedFactor = LChange.Factor) and
        (ATrace.MaskedSource = 0) then
      begin
        ATrace.MaskedSource := LOrdinary.Source;
        ATrace.MaskedTarget := LOrdinary.Target;
        ATrace.MaskedCue := LOrdinary.Cue;
        ATrace.MaskedGiven := LOrdinary.Given;
        ATrace.MaskedValue := LOrdinary.Value;
        AddStep(ATrace, LIndex, LByteIndex, LChange.Factor, LOrdinary, True);
      end;
      if not Winner(LCandidates, AMaskedFactor >= 0, ATrace, LSelected) then
      begin
        Exit;
      end;
      AddStep(ATrace, LIndex, LByteIndex, LChange.Factor, LSelected, False);
      ARebuilt.Patches[LIndex].After :=
        ARebuilt.Patches[LIndex].After + LSelected.Value;
      LCue := LSelected.Value;
    end;
    if not ReadOwner(AReader, ARebuilt.Patches[LIndex].After, LOwner,
      LOwnerIsland, AReads) then
    begin
      Exit;
    end;
    ARebuilt.Patches[LIndex].AfterOwner := LOwner;
  end;
  ARebuilt.Reads := AReads;
  Result := True;
end;

function Reconstruct(const AReader: TMuseReader; const AGraph: TTransformGraph;
  const AMaskedFactor: Integer; out ARebuilt: TTransformGraph;
  out AReads: Integer): Boolean;
var
  LTrace: TLinkTransferTrace;
begin
  Result := Reconstruct(AReader, AGraph, AMaskedFactor, ARebuilt, AReads,
    LTrace);
end;

{ Each solve handles the sites of one learned edit. All sites use the
  same input condition, so they share a byte adjacency relation. The
  reference kernel propagates domains without drawing a random value.
  A non-singleton site is an abstention, even if a sampled path exists. }
function ResolveFactor(const AReader: TMuseReader; const AGraph: TTransformGraph;
  const AFactor: Integer; const AMode: TPathMode; var AResult: TTransformGraph;
  var AReads, ARemoved: Integer): TPathResolution;
const
  Alphabet = 256;
var
  LModel: TReferenceModel;
  LReport: TReferenceDomainReport;
  LDomains: TReferenceByteArray;
  LGiven: RawByteString;
  LCount: Integer;
  LWidth: Integer;
  LIndices: array[0..MaximumPatches - 1] of Integer;
  LIndex: Integer;
  LSite: Integer;
  LCell: Integer;
  LValue: Integer;
  LChoice: Integer;
  LChange: TChange;
  LCue: RawByteString;
  LNext: RawByteString;
  LOwner: Cardinal;
  LIsland: TMuseIsland;
  LStart: Integer;
  LEnd: Integer;
  LBefore: Integer;

  procedure Connect(const ALeft, ARight, AAxis: Integer);
  begin
    LModel.Neighbors[ALeft * 6 + AAxis] := ARight;
    LModel.Neighbors[ARight * 6 + AAxis + 2] := ALeft;
  end;

  procedure Admit(const ACell: Integer; const ACue: RawByteString; const AInitial: Boolean);
  var
    LItems: TCandidates;
    LItem: TCandidate;
    LBest: Int64;
    LCurrent: Integer;
    LDestination: Integer;
  begin
    LItems := Candidates(AReader, ACue, LGiven, AReads);
    LBest := 0;
    for LItem in LItems do
    begin
      if LItem.Support > LBest then
      begin
        LBest := LItem.Support;
      end;
    end;
    LCurrent := Byte(ACue[1]);
    for LItem in LItems do
    begin
      if LItem.Support <> LBest then
      begin
        Continue;
      end;
      LDestination := Byte(LItem.Value[1]);
      LModel.InitialAllowed[ACell * Alphabet + LDestination] := 1;
      if not AInitial then
      begin
        LModel.Compatibility[(Alphabet + LCurrent) * Alphabet + LDestination] := 1;
        LModel.Compatibility[(3 * Alphabet + LDestination) * Alphabet + LCurrent] := 1;
      end;
    end;
  end;

  function CanEnd(const AByte: Integer; const AFollowing: RawByteString): Boolean;
  var
    LSource: Cardinal;
    LEntry: TMuseIsland;
    LLink: TIslandLink;
    LKey: RawByteString;
  begin
    LKey := AnsiChar(AByte);
    if not ReadOwner(AReader, LKey, LSource, LEntry, AReads) then
    begin
      Exit(False);
    end;
    for LLink in LEntry.Links do
    begin
      if (LLink.Cue = LKey) and (LLink.Given = LGiven) and
        (LLink.Value = AFollowing) and (LLink.Support > 0) then
      begin
        Exit(True);
      end;
    end;
    Result := False;
  end;

begin
  LCount := 0;
  LWidth := 0;
  LGiven := GivenSuffix(AGraph.Factors[AFactor].Input.After);
  for LIndex := 0 to High(AGraph.Patches) do
  begin
    if AGraph.Patches[LIndex].Factor = AFactor then
    begin
      if LCount = 0 then
      begin
        LWidth := Length(AGraph.Patches[LIndex].After);
      end;
      if (LWidth <> Length(AGraph.Patches[LIndex].After)) or (LCount >= MaximumPatches) then
      begin
        Exit(prUnavailable);
      end;
      LIndices[LCount] := LIndex;
      Inc(LCount);
    end;
  end;
  if (LCount = 0) or (LWidth < 1) or (LWidth > AReader.MaxSpan) or (LGiven = '') then
  begin
    Exit(prUnavailable);
  end;
  LModel := Default(TReferenceModel);
  LModel.CellCount := LWidth * LCount;
  LModel.ValueCount := Alphabet;
  SetLength(LModel.Compatibility, 6 * Alphabet * Alphabet);
  SetLength(LModel.RequiredSupport, Length(LModel.Compatibility));
  SetLength(LModel.RequiredValues, Alphabet);
  SetLength(LModel.Neighbors, LModel.CellCount * 6);
  SetLength(LModel.InitialAllowed, LModel.CellCount * Alphabet);
  SetLength(LModel.InitialFailureKinds, LModel.CellCount);
  SetLength(LModel.LockedValues, LModel.CellCount);
  SetLength(LModel.CellOrder, LModel.CellCount);
  for LIndex := 0 to High(LModel.Neighbors) do
  begin
    LModel.Neighbors[LIndex] := -1;
  end;
  for LCell := 0 to LModel.CellCount - 1 do
  begin
    LModel.CellOrder[LCell] := LCell;
    LModel.LockedValues[LCell] := -1;
    LModel.InitialFailureKinds[LCell] := rckEntryDomain;
  end;
  for LValue := 0 to Alphabet - 1 do
  begin
    LModel.Compatibility[LValue * Alphabet + LValue] := 1;
    LModel.Compatibility[(2 * Alphabet + LValue) * Alphabet + LValue] := 1;
  end;
  for LSite := 0 to LCount - 1 do
  begin
    LChange := AGraph.Patches[LIndices[LSite]];
    if LChange.Offset = 1 then
    begin
      LCue := Copy(AGraph.Marker, Length(AGraph.Marker), 1);
    end
    else
    begin
      LCue := Copy(AGraph.Base, LChange.Offset - 1, 1);
    end;
    if LCue = '' then
    begin
      Exit(prUnavailable);
    end;
    LStart := LSite * LWidth;
    LEnd := LStart + LWidth - 1;
    Admit(LStart, LCue, True);
    for LCell := LStart + 1 to LEnd do
    begin
      Connect(LCell - 1, LCell, 1);
      for LValue := 0 to Alphabet - 1 do
      begin
        if LModel.InitialAllowed[(LCell - 1) * Alphabet + LValue] <> 0 then
        begin
          Admit(LCell, AnsiChar(LValue), False);
        end;
      end;
    end;
    if (LSite > 0) and (AMode in [pmRepeat, pmJoint]) then
    begin
      for LCell := LStart to LEnd do
      begin
        Connect(LCell - LWidth, LCell, 0);
      end;
    end;
    if AMode in [pmBoundary, pmJoint] then
    begin
      { The opposite side of this patch is still the observed anchor,
        even when another factor later changes that adjacent field. }
      LNext := Copy(AGraph.Base, LChange.Offset + Length(LChange.Before), 1);
      for LValue := 0 to Alphabet - 1 do
      begin
        if (LModel.InitialAllowed[LEnd * Alphabet + LValue] <> 0) and
          not CanEnd(LValue, LNext) then
        begin
          LModel.InitialAllowed[LEnd * Alphabet + LValue] := 0;
        end;
      end;
    end;
  end;
  LBefore := 0;
  for LIndex := 0 to High(LModel.InitialAllowed) do
  begin
    Inc(LBefore, LModel.InitialAllowed[LIndex]);
  end;
  LDomains := nil;
  if not PropagateReferenceModel(LModel, LDomains, LReport) then
  begin
    Exit(prConflict);
  end;
  for LIndex := 0 to High(LDomains) do
  begin
    Dec(LBefore, LDomains[LIndex]);
  end;
  Inc(ARemoved, LBefore);
  for LSite := 0 to LCount - 1 do
  begin
    LIndex := LIndices[LSite];
    AResult.Patches[LIndex].After := '';
    for LCell := LSite * LWidth to (LSite + 1) * LWidth - 1 do
    begin
      LChoice := -1;
      for LValue := 0 to Alphabet - 1 do
      begin
        if LDomains[LCell * Alphabet + LValue] <> 0 then
        begin
          if LChoice >= 0 then
          begin
            Exit(prTied);
          end;
          LChoice := LValue;
        end;
      end;
      if LChoice < 0 then
      begin
        Exit(prConflict);
      end;
      AResult.Patches[LIndex].After := AResult.Patches[LIndex].After + AnsiChar(LChoice);
    end;
    if not ReadOwner(AReader, AResult.Patches[LIndex].After, LOwner, LIsland, AReads) then
    begin
      Exit(prUnavailable);
    end;
    AResult.Patches[LIndex].AfterOwner := LOwner;
  end;
  Result := prResolved;
end;

function ResolveTies(const AReader: TMuseReader; const AGraph: TTransformGraph;
  const AMode: TPathMode; out ARebuilt: TTransformGraph;
  out AReads, ARemoved: Integer): TPathResolution;
var
  LFactor: Integer;
  LIndex: Integer;
begin
  AReads := 0;
  ARemoved := 0;
  ARebuilt := AGraph;
  ARebuilt.Patches := Copy(AGraph.Patches);
  for LIndex := 0 to High(ARebuilt.Patches) do
  begin
    ARebuilt.Patches[LIndex].AfterOwner := 0;
    ARebuilt.Patches[LIndex].After := '';
  end;
  for LFactor := 0 to 1 do
  begin
    Result := ResolveFactor(AReader, AGraph, LFactor, AMode, ARebuilt, AReads, ARemoved);
    if Result <> prResolved then
    begin
      ARebuilt := Default(TTransformGraph);
      Exit;
    end;
  end;
  ARebuilt.Reads := AReads;
  Result := prResolved;
end;

end.
