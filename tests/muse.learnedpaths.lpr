(*
Copyright (c) 2026 mr-highball
SPDX-License-Identifier: LicenseRef-Muse-NC-1.0
Muse - noncommercial research and use with attribution.
Commercial use requires written permission. See LICENSE and NOTICE.md.
*)
program MuseLearnedPaths;

{$mode delphi}
{$H+}

uses
  {$IFDEF UNIX}
  cthreads,
  {$ENDIF}
  Classes,
  SysUtils,
  argo.store,
  muse.checks,
  muse.generation,
  muse.internal.collapse,
  muse.learning,
  muse.model;

const
  RevisionId = 'g01-learned-paths-v2';
  Repetitions = 16;
  SeedCount = 128;

type
  { Test-only counterfactual. The normal reader returns an unmodified copy. }
  TProbeReader = class(TArgoStore)
  private
    FHideEmpty: Boolean;
    FSuppressStopCue: RawByteString;
  public
    function ReadIsland(const AId: Cardinal;
      out AIsland: TMuseIsland): TReadStatus; overload; override;
  end;

  TLearnedChain = record
    First: RawByteString;
    Middle: RawByteString;
    Last: RawByteString;
    FirstOwner: Cardinal;
    SecondOwner: Cardinal;
    FirstLink: TIslandLink;
    SecondLink: TIslandLink;
  end;
  TRelationCase = record
    Name: String;
    Chains: array[0..1] of TLearnedChain;
  end;
  TRelationCases = array of TRelationCase;
  TStreams = array of TMemoryStream;
  TCondition = (coNeither, coFirst, coSecond, coJoint, coShuffled,
    coMasked, coRestored);
  TCounts = array[TCondition, 0..1, Boolean] of Integer;
  TLeafMap = array[0..1] of Integer;

function TProbeReader.ReadIsland(const AId: Cardinal;
  out AIsland: TMuseIsland): TReadStatus;
var
  LIndex: Integer;
begin
  Result := inherited ReadIsland(AId, AIsland);
  if (Result <> rsReady) or ((FSuppressStopCue = '') and not FHideEmpty) then
  begin
    Exit;
  end;
  AIsland.Links := Copy(AIsland.Links);
  for LIndex := 0 to High(AIsland.Links) do
  begin
    if FHideEmpty and (AIsland.Links[LIndex].Value = '') then
    begin
      AIsland.Links[LIndex].Support := 0;
      AIsland.Links[LIndex].Conflict := 0;
      AIsland.Links[LIndex].Stops := 0;
    end;
    if (FSuppressStopCue <> '') and (AIsland.Links[LIndex].Cue = FSuppressStopCue) and
      (AIsland.Links[LIndex].Value <> '') then
    begin
      AIsland.Links[LIndex].Stops := 0;
    end;
  end;
end;

function SeedAt(const AIndex: Integer): Cardinal;
begin
  Result := Cardinal((QWord(AIndex) * 2654435761) and $FFFFFFFF);
end;

function BytesToHex(const AValue: RawByteString): String;
var
  LIndex: Integer;
begin
  Result := '';
  for LIndex := 1 to Length(AValue) do
  begin
    Result := Result + IntToHex(Byte(AValue[LIndex]), 2);
  end;
end;

function ConditionName(const ACondition: TCondition): String;
const
  Names: array[TCondition] of String = (
    'neither', 'first', 'second', 'joint', 'shuffled', 'masked', 'restored'
  );
begin
  Result := Names[ACondition];
end;

function PairStream(const ALeft, ARight: RawByteString): TMemoryStream;
var
  LPair: RawByteString;
begin
  Result := TMemoryStream.Create;
  try
    LPair := ALeft + ARight;
    Result.WriteBuffer(LPair[1], Length(LPair));
    Result.Position := 0;
  except
    Result.Free;
    raise;
  end;
end;

procedure AddPairSources(var ASources: array of TLearningSource;
  var AStreams: TStreams; var AIndex: Integer; const AName: String;
  const ALeft, ARight: RawByteString);
var
  LRepeat: Integer;
begin
  for LRepeat := 0 to Repetitions - 1 do
  begin
    Check(AIndex <= High(ASources), 'Learning source allocation is short');
    AStreams[AIndex] := PairStream(ALeft, ARight);
    ASources[AIndex] := Default(TLearningSource);
    ASources[AIndex].ContentId := AName + '-' + IntToStr(LRepeat);
    ASources[AIndex].Stream := AStreams[AIndex];
    ASources[AIndex].Selected := True;
    Inc(AIndex);
  end;
end;

function LoadRelation(const AReader: TArgoStore; const ACue,
  AValue: RawByteString; out AOwner: Cardinal;
  out ALink: TIslandLink): Boolean;
var
  LIsland: TMuseIsland;
  LItem: TIslandLink;
begin
  Result := False;
  if AReader.FindSpan(ACue, AOwner) <> rsReady then
  begin
    Exit;
  end;
  if AReader.ReadIsland(AOwner, LIsland) <> rsReady then
  begin
    Exit;
  end;
  for LItem in LIsland.Links do
  begin
    if (LItem.Cue = ACue) and (LItem.Given = '') and
      (LItem.Value = AValue) then
    begin
      ALink := LItem;
      Exit(True);
    end;
  end;
end;

function SlotFor(const ACase: TRelationCase;
  const AValue: RawByteString): Byte;
var
  LChain: Integer;
  LItems: array[0..5] of RawByteString;
  LIndex: Integer;
  LOther: Integer;
  LSwap: RawByteString;
begin
  for LChain := 0 to 1 do
  begin
    LItems[3 * LChain] := ACase.Chains[LChain].First;
    LItems[3 * LChain + 1] := ACase.Chains[LChain].Middle;
    LItems[3 * LChain + 2] := ACase.Chains[LChain].Last;
  end;
  for LIndex := 0 to High(LItems) do
  begin
    for LOther := LIndex + 1 to High(LItems) do
    begin
      if LItems[LOther] < LItems[LIndex] then
      begin
        LSwap := LItems[LIndex];
        LItems[LIndex] := LItems[LOther];
        LItems[LOther] := LSwap;
      end;
    end;
  end;
  for LIndex := 1 to High(LItems) do
  begin
    Check(LItems[LIndex] <> LItems[LIndex - 1],
      ACase.Name + ' endpoints must be distinct');
  end;
  for LIndex := 0 to High(LItems) do
  begin
    if LItems[LIndex] = AValue then
    begin
      Exit(LIndex + 1);
    end;
  end;
  raise Exception.Create('Relationship endpoint has no state slot');
end;

procedure AddTransition(var AState: TPathState; const APrevious,
  ANext: Byte; const AWeight: Integer);
var
  LIndex: Integer;
begin
  LIndex := Length(AState.CloudTransitions);
  SetLength(AState.CloudTransitions, LIndex + 1);
  AState.CloudTransitions[LIndex].PrevState := APrevious;
  AState.CloudTransitions[LIndex].NextState := ANext;
  AState.CloudTransitions[LIndex].Weight := AWeight;
end;

procedure SetRoot(var AState: TPathState; const AChain: TLearnedChain);
begin
  AState := Default(TPathState);
  AState.Parent := -1;
  AState.Layer := 0;
  AState.Source := AChain.FirstOwner;
  AState.Target := AChain.FirstLink.Target;
  AState.Weight := 0.5;
  AddTransition(AState, 0, 0, 1);
end;

procedure SetLeaf(var AState: TPathState; const AParent: Integer;
  const AChain: TLearnedChain);
begin
  AState := Default(TPathState);
  AState.Parent := AParent;
  AState.Layer := 1;
  AState.Source := AChain.SecondOwner;
  AState.Target := AChain.SecondLink.Target;
  AState.FollowsValue := True;
  AState.Terminal := True;
  AState.Weight := 0.5;
  AddTransition(AState, 0, 0, 1);
end;

procedure BuildStates(const ACase: TRelationCase; const ACondition: TCondition;
  const AInputCue: RawByteString; const AReverse: Boolean;
  out AStates: TPathStates; out ALeafMap: TLeafMap;
  out AInitial: TCloudStateArray);
var
  LChain: Integer;
  LFirstEnabled: Boolean;
  LLeaf: Integer;
  LRoot: Integer;
  LSecondEnabled: Boolean;
  LSecondPrevious: Byte;
begin
  SetLength(AStates, 4);
  LFirstEnabled := ACondition in [coFirst, coJoint, coShuffled, coMasked,
    coRestored];
  LSecondEnabled := ACondition in [coSecond, coJoint, coShuffled, coMasked, coRestored];
  for LChain := 0 to 1 do
  begin
    if AReverse then
    begin
      LRoot := 1 - LChain;
      LLeaf := 3 - LChain;
    end
    else
    begin
      LRoot := LChain;
      LLeaf := LChain + 2;
    end;
    ALeafMap[LChain] := LLeaf;
    SetRoot(AStates[LRoot], ACase.Chains[LChain]);
    SetLeaf(AStates[LLeaf], LRoot, ACase.Chains[LChain]);
    if LFirstEnabled then
    begin
      AddTransition(AStates[LRoot],
        SlotFor(ACase, ACase.Chains[LChain].First),
        SlotFor(ACase, ACase.Chains[LChain].Middle),
        Integer(ACase.Chains[LChain].FirstLink.Support));
    end;
    if LSecondEnabled and (ACase.Chains[LChain].SecondLink.Support > 0) then
    begin
      LSecondPrevious := SlotFor(ACase, ACase.Chains[LChain].Middle);
      if ACondition = coShuffled then
      begin
        LSecondPrevious := SlotFor(ACase, ACase.Chains[LChain].Last);
      end;
      AddTransition(AStates[LLeaf], LSecondPrevious,
        SlotFor(ACase, ACase.Chains[LChain].Last),
        Integer(ACase.Chains[LChain].SecondLink.Support));
    end;
  end;
  AInitial := [0, SlotFor(ACase, AInputCue)];
end;

function ResolveChain(const ACase: TRelationCase;
  const ACondition: TCondition; const AInputCue: RawByteString;
  const AReverse: Boolean; const ASeed: Cardinal): Integer;
var
  LInitial: TCloudStateArray;
  LLeaf: Integer;
  LLeafMap: TLeafMap;
  LResolved: TCloudStateArray;
  LStates: TPathStates;
begin
  BuildStates(ACase, ACondition, AInputCue, AReverse, LStates,
    LLeafMap, LInitial);
  Check(CollapsePaths(LStates, LInitial, ASeed, 32, LLeaf,
    LResolved) = csResolved, ACase.Name + ' collapse did not resolve');
  if LLeaf = LLeafMap[0] then
  begin
    Exit(0);
  end;
  if LLeaf = LLeafMap[1] then
  begin
    Exit(1);
  end;
  raise Exception.Create(ACase.Name + ' collapse returned an unknown leaf');
end;

procedure MeasureCase(const ACase: TRelationCase);
var
  LCondition: TCondition;
  LCounts: TCounts;
  LProbe: TRelationCase;
  LEdges: TMuseIslands;
  LMask: array[0..1] of TLinkIntervention;
  LInput: Integer;
  LReverse: Boolean;
  LSeed: Integer;
begin
  LCounts := Default(TCounts);
  LProbe := ACase;
  SetLength(LEdges, 2);
  for LInput := 0 to 1 do
  begin
    LEdges[LInput].Id := ACase.Chains[LInput].SecondOwner;
    SetLength(LEdges[LInput].Links, 1);
    LEdges[LInput].Links[0] := ACase.Chains[LInput].SecondLink;
  end;
  for LCondition := Low(TCondition) to High(TCondition) do
  begin
    if LCondition in [coMasked, coRestored] then
    begin
      for LInput := 0 to 1 do
      begin
        if LCondition = coMasked then
        begin
          LMask[LInput] := DisableLink(LEdges, LInput, 0);
        end
        else
        begin
          RestoreLink(LEdges, LMask[LInput]);
        end;
        LProbe.Chains[LInput].SecondLink := LEdges[LInput].Links[0];
      end;
    end;
    for LInput := 0 to 1 do
    begin
      for LReverse := False to True do
      begin
        for LSeed := 0 to SeedCount - 1 do
        begin
          if ResolveChain(LProbe, LCondition, ACase.Chains[LInput].First,
            LReverse, SeedAt(LSeed)) = LInput then
          begin
            Inc(LCounts[LCondition, LInput, LReverse]);
          end;
        end;
        WriteLn('TRACE case=', ACase.Name,
          ' condition=', ConditionName(LCondition),
          ' input=', LInput,
          ' reversed=', Ord(LReverse),
          ' matched=', LCounts[LCondition, LInput, LReverse], '/', SeedCount);
      end;
    end;
  end;
  for LInput := 0 to 1 do
  begin
    for LReverse := False to True do
    begin
      Check(LCounts[coMasked, LInput, LReverse] =
        LCounts[coFirst, LInput, LReverse],
        ACase.Name + ' masking changed the first-only control');
      Check(LCounts[coRestored, LInput, LReverse] =
        LCounts[coJoint, LInput, LReverse],
        ACase.Name + ' restoration did not recover the joint result');
    end;
    Check(LCounts[coJoint, LInput, False] + LCounts[coJoint, LInput, True] >
      LCounts[coNeither, LInput, False] + LCounts[coNeither, LInput, True],
      ACase.Name + ' joint relations did not improve paired selection');
    Check(LCounts[coJoint, LInput, False] + LCounts[coJoint, LInput, True] >
      LCounts[coFirst, LInput, False] + LCounts[coFirst, LInput, True],
      ACase.Name + ' second relation added no paired influence');
    Check(LCounts[coJoint, LInput, False] + LCounts[coJoint, LInput, True] >
      LCounts[coSecond, LInput, False] + LCounts[coSecond, LInput, True],
      ACase.Name + ' first relation added no paired influence');
    Check(LCounts[coJoint, LInput, False] + LCounts[coJoint, LInput, True] >
      LCounts[coShuffled, LInput, False] + LCounts[coShuffled, LInput, True],
      ACase.Name + ' shuffled relation retained paired influence');
  end;
end;

procedure ConfigureCases(out ACases: TRelationCases);
begin
  SetLength(ACases, 3);
  ACases[0].Name := 'structured';
  { Uppercase tag names keep the adjacent b -> > pair out of the color fixture. }
  ACases[0].Chains[0].First := '<A>';
  ACases[0].Chains[0].Middle := 'X';
  ACases[0].Chains[0].Last := '</A>';
  ACases[0].Chains[1].First := '<B>';
  ACases[0].Chains[1].Middle := 'Y';
  ACases[0].Chains[1].Last := '</B>';
  ACases[1].Name := 'question';
  ACases[1].Chains[0].First := 'Sky?';
  ACases[1].Chains[0].Middle := 'b';
  ACases[1].Chains[0].Last := 'lue';
  ACases[1].Chains[1].First := 'Grass?';
  ACases[1].Chains[1].Middle := 'g';
  ACases[1].Chains[1].Last := 'reen';
  ACases[2].Name := 'binary';
  ACases[2].Chains[0].First := #$00;
  ACases[2].Chains[0].Middle := #$80;
  ACases[2].Chains[0].Last := #$FF;
  ACases[2].Chains[1].First := #$01;
  ACases[2].Chains[1].Middle := #$81;
  ACases[2].Chains[1].Last := #$FE;
end;

procedure CheckStops(const AReader: TProbeReader; const AChain: TLearnedChain);
var
  LHideEmpty: Boolean;
  LHideStops: Boolean;
  LOriginal: TReplyGraph;
  LProbe: TReplyGraph;
begin
  LOriginal := Generate(AReader, AChain.First, nil, DefaultGenerationOptions);
  for LHideStops := False to True do
  begin
    for LHideEmpty := False to True do
    begin
      AReader.FHideEmpty := LHideEmpty;
      if LHideStops then
      begin
        AReader.FSuppressStopCue := AChain.First;
      end;
      try
        LProbe := Generate(AReader, AChain.First, nil, DefaultGenerationOptions);
      finally
        AReader.FSuppressStopCue := '';
        AReader.FHideEmpty := False;
      end;
      WriteLn('FREE prompt=', BytesToHex(AChain.First),
        ' first-stops=', AChain.FirstLink.Stops, ' suppress-stop=', Ord(LHideStops),
        ' suppress-empty=', Ord(LHideEmpty), ' output=', BytesToHex(LProbe.Output),
        ' reason=', LProbe.Reason, ' exact=', LProbe.HasCandidate and
        (LProbe.Output = AChain.Middle + AChain.Last));
      if LHideStops and LHideEmpty then
      begin
        Check(LProbe.HasCandidate and (LProbe.Reason = grComplete) and
          (LProbe.Output = AChain.Middle + AChain.Last),
          'Stop intervention could not recover the learned continuation');
      end;
    end;
  end;
  LProbe := Generate(AReader, AChain.First, nil, DefaultGenerationOptions);
  Check((LOriginal.Output = LProbe.Output) and (LOriginal.Reason = LProbe.Reason) and
    (LOriginal.HasCandidate = LProbe.HasCandidate), 'Stop control leaked into normal generation');
end;

procedure LoadCase(const AReader: TProbeReader; var ACase: TRelationCase);
var
  LChain: Integer;
begin
  for LChain := 0 to 1 do
  begin
    Check(LoadRelation(AReader, ACase.Chains[LChain].First,
      ACase.Chains[LChain].Middle, ACase.Chains[LChain].FirstOwner,
      ACase.Chains[LChain].FirstLink), ACase.Name +
      ' first learned relation missing after reopen');
    Check(LoadRelation(AReader, ACase.Chains[LChain].Middle,
      ACase.Chains[LChain].Last, ACase.Chains[LChain].SecondOwner,
      ACase.Chains[LChain].SecondLink), ACase.Name +
      ' second learned relation missing after reopen');
    Check((ACase.Chains[LChain].FirstLink.Support = Repetitions) and
      (ACase.Chains[LChain].SecondLink.Support = Repetitions),
      ACase.Name + ' learned support changed');
    Check(ACase.Chains[LChain].FirstLink.Target =
      ACase.Chains[LChain].SecondOwner, ACase.Name +
      ' learned relations do not share the middle owner');
    WriteLn('LEARNED case=', ACase.Name,
      ' chain=', LChain,
      ' path=', BytesToHex(ACase.Chains[LChain].First), '->',
      BytesToHex(ACase.Chains[LChain].Middle), '->',
      BytesToHex(ACase.Chains[LChain].Last),
      ' support=', ACase.Chains[LChain].FirstLink.Support, ',',
      ACase.Chains[LChain].SecondLink.Support,
      ' owners=', ACase.Chains[LChain].FirstOwner, ',',
      ACase.Chains[LChain].SecondOwner);
    { Free generation uses its own proposals. Report it separately from
      the controlled comparison, with neither chain nor answer supplied. }
    CheckStops(AReader, ACase.Chains[LChain]);
  end;
end;

procedure Run(const ARoot: String);
var
  LCase: Integer;
  LCases: TRelationCases;
  LChain: Integer;
  LError: String;
  LIndex: Integer;
  LLimits: TLearningLimits;
  LModel: TLearningResult;
  LReader: TProbeReader;
  LSourceIndex: Integer;
  LBytes: Int64;
  LSources: array of TLearningSource;
  LStreams: TStreams;
begin
  ConfigureCases(LCases);
  SetLength(LSources, Length(LCases) * 4 * Repetitions);
  SetLength(LStreams, Length(LSources));
  LSourceIndex := 0;
  try
    for LCase := 0 to High(LCases) do
    begin
      for LChain := 0 to 1 do
      begin
        AddPairSources(LSources, LStreams, LSourceIndex,
          LCases[LCase].Name + '-' + IntToStr(LChain) + '-first',
          LCases[LCase].Chains[LChain].First,
          LCases[LCase].Chains[LChain].Middle);
        AddPairSources(LSources, LStreams, LSourceIndex,
          LCases[LCase].Name + '-' + IntToStr(LChain) + '-second',
          LCases[LCase].Chains[LChain].Middle,
          LCases[LCase].Chains[LChain].Last);
      end;
    end;
    Check(LSourceIndex = Length(LSources), 'Learning source count changed');
    LBytes := 0;
    for LIndex := 0 to High(LStreams) do
    begin
      Inc(LBytes, LStreams[LIndex].Size);
    end;
    LLimits := DefaultLearningLimits;
    LLimits.MaxSpan := 6;
    LLimits.MaxDistance := 1;
    LModel := LearnIslands(LSources, LLimits);
  finally
    for LIndex := 0 to High(LStreams) do
    begin
      LStreams[LIndex].Free;
    end;
  end;
  Check(LModel.SelectedBytes = LBytes,
    'Independent pair sources changed length');
  Check(TArgoWriter.WriteModel(ARoot, 'g01-learned', RevisionId,
    LModel.Islands, LError), 'Argo publication failed: ' + LError);
  LReader := TProbeReader.Create(ARoot, RevisionId, 16);
  try
    Check(LReader.OpenStatus = rsReady,
      'Argo open failed: ' + LReader.LastError);
    Check(LReader.FullValidation(LError) = rsReady,
      'Argo validation failed: ' + LError);
    for LCase := 0 to High(LCases) do
    begin
      LoadCase(LReader, LCases[LCase]);
      MeasureCase(LCases[LCase]);
    end;
  finally
    LReader.Free;
  end;
  WriteLn('PASS learned WFC paths cases=', Length(LCases),
    ' chains=2 seeds=', SeedCount, ' orders=2 revision=', RevisionId);
  WriteLn('The experimental adapter measures WFC on fixed paths. ',
    'Free generation uses its own candidates and stopping rules.');
end;

begin
  if ParamCount <> 1 then
  begin
    raise EArgumentException.Create('Usage: muse.learnedpaths ARGO_ROOT');
  end;
  ForceDirectories(ParamStr(1));
  Run(ParamStr(1));
end.
