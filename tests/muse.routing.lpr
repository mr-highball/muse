(*
Copyright (c) 2026 mr-highball
SPDX-License-Identifier: LicenseRef-Muse-NC-1.0
Muse - noncommercial research and use with attribution.
Commercial use requires written permission. See LICENSE and NOTICE.md.
*)
program MuseRouting;

{$mode delphi}
{$H+}

uses
  {$IFDEF UNIX}
  cthreads,
  {$ENDIF}
  Classes,
  SysUtils,
  argo.hash,
  argo.store,
  muse.checks,
  muse.evaluation,
  muse.generation,
  muse.learning,
  muse.lookup,
  muse.model;

type
  TUnavailableReader = class(TMuseReader)
  private
    FInner: TMuseReader;
    FReadAttempts: Integer;
    FUnavailable: Cardinal;
    FStatus: TReadStatus;
  public
    constructor Create(const AInner: TMuseReader; const AUnavailable: Cardinal;
      const AStatus: TReadStatus = rsUnavailable);
    function ModelId: String; override;
    function Revision: String; override;
    function MaxSpan: Integer; override;
    function FindSpan(const ASpan: RawByteString; out AId: Cardinal): TReadStatus; override;
    function ReadIsland(const AId: Cardinal; out AIsland: TMuseIsland): TReadStatus; override;
    property ReadAttempts: Integer read FReadAttempts;
  end;

function FileDigest(const APath: String): String;
var
  LBytes: TBytes;
  LStream: TFileStream;
begin
  LStream := TFileStream.Create(APath, fmOpenRead or fmShareDenyWrite);
  try
    Check(LStream.Size <= High(Integer), 'Manifest is unexpectedly large');
    SetLength(LBytes, Integer(LStream.Size));
    if Length(LBytes) > 0 then
    begin
      LStream.ReadBuffer(LBytes[0], Length(LBytes));
    end;
  finally
    LStream.Free;
  end;
  Result := ArgoSha256(LBytes);
end;

procedure AddArtifactDigests(const ADirectory, AMask: String;
  const AItems: TStringList);
var
  LFound: TSearchRec;
begin
  if FindFirst(IncludeTrailingPathDelimiter(ADirectory) + AMask,
    faAnyFile and not faDirectory, LFound) = 0 then
  begin
    repeat
      AItems.Add(LFound.Name + '=' + FileDigest(
        IncludeTrailingPathDelimiter(ADirectory) + LFound.Name));
    until FindNext(LFound) <> 0;
    FindClose(LFound);
  end;
end;

function ArtifactsDigest(const ARoot: String): String;
const
  CRevisions: array[0..9] of String =
    ('small', 'large', 'huge', 'singletons', 'one', 'learned',
    'learned-grouped', 'learned-flat', 'locality-grouped',
    'locality-singletons');
var
  LBytes: TBytes;
  LItems: TStringList;
  LRevision: String;
  LText: RawByteString;
begin
  LItems := TStringList.Create;
  try
    LItems.Sorted := True;
    AddArtifactDigests(IncludeTrailingPathDelimiter(ARoot) + 'objects',
      '*.argo', LItems);
    for LRevision in CRevisions do
    begin
      AddArtifactDigests(IncludeTrailingPathDelimiter(ARoot) + 'revisions' +
        PathDelim + LRevision, '*.argo', LItems);
    end;
    LText := RawByteString(LItems.Text);
    SetLength(LBytes, Length(LText));
    if Length(LText) > 0 then
    begin
      Move(LText[1], LBytes[0], Length(LText));
    end;
    Result := ArgoSha256(LBytes);
  finally
    LItems.Free;
  end;
end;

constructor TUnavailableReader.Create(const AInner: TMuseReader;
  const AUnavailable: Cardinal; const AStatus: TReadStatus);
begin
  inherited Create;
  FInner := AInner;
  FUnavailable := AUnavailable;
  FStatus := AStatus;
end;

function TUnavailableReader.ModelId: String;
begin
  Result := FInner.ModelId;
end;

function TUnavailableReader.Revision: String;
begin
  Result := FInner.Revision;
end;

function TUnavailableReader.MaxSpan: Integer;
begin
  Result := FInner.MaxSpan;
end;

function TUnavailableReader.FindSpan(const ASpan: RawByteString;
  out AId: Cardinal): TReadStatus;
begin
  Result := FInner.FindSpan(ASpan, AId);
end;

function TUnavailableReader.ReadIsland(const AId: Cardinal;
  out AIsland: TMuseIsland): TReadStatus;
begin
  if AId = FUnavailable then
  begin
    Inc(FReadAttempts);
    AIsland := Default(TMuseIsland);
    Exit(FStatus);
  end;
  Result := FInner.ReadIsland(AId, AIsland);
end;

procedure CheckReadFailures(const AReader: TMuseReader);
var
  LStatus: TReadStatus;
  LFailing: TUnavailableReader;
  LReply: TReplyGraph;
begin
  for LStatus in [rsUnavailable, rsDamaged, rsIncompatible] do
  begin
    LFailing := TUnavailableReader.Create(AReader, 1, LStatus);
    try
      LReply := Generate(LFailing, 'crane', nil, DefaultGenerationOptions);
      Check(not LReply.HasCandidate and (LReply.Uncertainty = 1) and
        LReply.Diagnostics.LookupUnavailable and (LReply.Diagnostics.ReadStatus = LStatus)
        and (LReply.Reason in [grUnavailable, grIncompatible])
        and ((LReply.Reason = grIncompatible) = (LStatus = rsIncompatible)),
        'Generation lost the failed reader status');
    finally
      LFailing.Free;
    end;
  end;
end;

procedure AddSpan(var AIsland: TMuseIsland; const ASpan: RawByteString);
var
  LIndex: Integer;
begin
  LIndex := Length(AIsland.Spans);
  SetLength(AIsland.Spans, LIndex + 1);
  AIsland.Spans[LIndex] := ASpan;
end;

procedure AddLink(var AIsland: TMuseIsland; const ATarget: Cardinal;
  const ACue, AGiven, AValue: RawByteString; const ASupport,
  AConflict: Int64);
var
  LIndex: Integer;
begin
  LIndex := Length(AIsland.Links);
  SetLength(AIsland.Links, LIndex + 1);
  AIsland.Links[LIndex].Target := ATarget;
  AIsland.Links[LIndex].Cue := ACue;
  AIsland.Links[LIndex].Given := AGiven;
  AIsland.Links[LIndex].Value := AValue;
  AIsland.Links[LIndex].Support := ASupport;
  AIsland.Links[LIndex].Conflict := AConflict;
  AIsland.Links[LIndex].Stops := ASupport;
end;

function ControlledModel(const AExtras: Integer): TMuseIslands;
var
  LIndex: Integer;
begin
  Result := nil;
  SetLength(Result, 7 + AExtras);
  for LIndex := 0 to High(Result) do
  begin
    Result[LIndex].Id := LIndex + 1;
  end;
  AddSpan(Result[0], 'crane');
  AddSpan(Result[0], 'e');
  AddSpan(Result[0], '0123456789abcdef');
  AddLink(Result[0], 2, 'crane', 'marsh', 'reeds', 9, 1);
  AddLink(Result[0], 3, 'crane', 'site', 'beam', 8, 2);
  AddLink(Result[0], 3, 'crane', 'site', 'girder', 7, 2);
  AddSpan(Result[1], 'reeds');
  AddLink(Result[1], 5, 'reeds', 'water', 'heron', 7, 1);
  AddSpan(Result[2], 'beam');
  AddSpan(Result[2], 'girder');
  AddSpan(Result[3], 'marsh');
  AddSpan(Result[4], 'heron');
  AddSpan(Result[5], 'loopa');
  AddLink(Result[5], 7, 'loopa', '', 'loopb', 3, 0);
  AddSpan(Result[6], 'loopb');
  AddLink(Result[6], 6, 'loopb', '', 'loopa', 3, 0);
  for LIndex := 0 to AExtras - 1 do
  begin
    AddSpan(Result[7 + LIndex], RawByteString(Format('unique%.3d', [LIndex])));
    AddLink(Result[7 + LIndex], 8 + LIndex,
      RawByteString(Format('unique%.3d', [LIndex])), '',
      RawByteString(Format('unique%.3d', [LIndex])), 1, 0);
  end;
end;

function AllSingletonsModel(const AExtras: Integer): TMuseIslands;
begin
  Result := ControlledModel(AExtras);
  SetLength(Result, Length(Result) + 1);
  Result[High(Result)].Id := Length(Result);
  AddSpan(Result[High(Result)], 'e');
  SetLength(Result[0].Spans, 1);
end;

function AllInOneModel(const AExtras: Integer): TMuseIslands;
var
  LCopy: TIslandLink;
  LIsland: TMuseIsland;
  LLink: TIslandLink;
  LOriginal: TMuseIslands;
  LSpan: RawByteString;
begin
  LOriginal := ControlledModel(AExtras);
  Result := nil;
  SetLength(Result, 1);
  Result[0].Id := 1;
  for LIsland in LOriginal do
  begin
    for LSpan in LIsland.Spans do
    begin
      AddSpan(Result[0], LSpan);
    end;
    for LLink in LIsland.Links do
    begin
      LCopy := LLink;
      LCopy.Target := 1;
      SetLength(Result[0].Links, Length(Result[0].Links) + 1);
      Result[0].Links[High(Result[0].Links)] := LCopy;
    end;
  end;
end;

function FindSpanIsland(const AIslands: TMuseIslands;
  const ASpan: RawByteString): Integer;
var
  LIndex: Integer;
  LSpan: RawByteString;
begin
  for LIndex := 0 to High(AIslands) do
  begin
    for LSpan in AIslands[LIndex].Spans do
    begin
      if LSpan = ASpan then
      begin
        Exit(LIndex);
      end;
    end;
  end;
  Result := -1;
end;

function FlattenModel(const ASource: TMuseIslands): TMuseIslands;
var
  LCopy: TIslandLink;
  LIsland: TMuseIsland;
  LLink: TIslandLink;
  LSource: Integer;
  LSpan: RawByteString;
  LTarget: Integer;
begin
  Result := nil;
  for LIsland in ASource do
  begin
    for LSpan in LIsland.Spans do
    begin
      SetLength(Result, Length(Result) + 1);
      Result[High(Result)].Id := Length(Result);
      AddSpan(Result[High(Result)], LSpan);
    end;
  end;
  for LIsland in ASource do
  begin
    for LLink in LIsland.Links do
    begin
      LSource := FindSpanIsland(Result, LLink.Cue);
      LTarget := FindSpanIsland(Result, LLink.Value);
      if (LSource >= 0) and (LTarget >= 0) then
      begin
        LCopy := LLink;
        LCopy.Target := Result[LTarget].Id;
        SetLength(Result[LSource].Links,
          Length(Result[LSource].Links) + 1);
        Result[LSource].Links[High(Result[LSource].Links)] := LCopy;
      end;
    end;
  end;
end;

function HasIsland(const AActivation: TActivation; const AId: Cardinal): Boolean;
var
  LIsland: TMuseIsland;
begin
  for LIsland in AActivation.Islands do
  begin
    if LIsland.Id = AId then
    begin
      Exit(True);
    end;
  end;
  Result := False;
end;

function HasEvent(const AActivation: TActivation; const AAction: TReadAction;
  const AIsland: Cardinal): Boolean;
var
  LEvent: TReadEvent;
begin
  for LEvent in AActivation.Events do
  begin
    if (LEvent.Action = AAction) and
      ((AIsland = 0) or (LEvent.Island = AIsland)) then
    begin
      Exit(True);
    end;
  end;
  Result := False;
end;

function ReedsPreference(const AActivation: TActivation;
  const APrompt: RawByteString; const AContext: TMuseSpans): Double;
var
  LPrediction: TPrediction;
begin
  for LPrediction in PredictWithBackoff(AActivation.Islands, APrompt,
    AContext) do
  begin
    if LPrediction.Link.Value = 'reeds' then
    begin
      Exit(LPrediction.Preference);
    end;
  end;
  Result := -1;
end;

procedure CheckTopologyInvariance(const ARoot: String);
var
  LActivation: array[0..2] of TActivation;
  LCandidates: TMuseSpans;
  LContext: TMuseSpans;
  LIndex: Integer;
  LLimits: TLookupLimits;
  LMask: TBridgeMask;
  LRank: array[0..2] of TRanking;
  LReaders: array[0..2] of TArgoStore;
  LRevisions: array[0..2] of String;
begin
  LRevisions[0] := 'small';
  LRevisions[1] := 'singletons';
  LRevisions[2] := 'one';
  LContext := nil;
  SetLength(LCandidates, 2);
  LCandidates[0] := 'reeds';
  LCandidates[1] := 'beam';
  LLimits := DefaultLookupLimits;
  LMask := Default(TBridgeMask);
  for LIndex := 0 to High(LReaders) do
  begin
    LReaders[LIndex] := TArgoStore.Create(ARoot, LRevisions[LIndex], 64);
  end;
  try
    for LIndex := 0 to High(LReaders) do
    begin
      Check(LReaders[LIndex].OpenStatus = rsReady,
        'Topology revision did not open');
      LActivation[LIndex] := Explore(LReaders[LIndex], 'marsh crane',
        LContext, LContext, LLimits, LMask);
      LRank[LIndex] := RankCandidates(LActivation[LIndex].Islands,
        'marsh crane', LContext, LCandidates);
      Check(LRank[LIndex].Winner = 0,
        'Topology changed the M06 winning alternative at ' +
        LRevisions[LIndex] + ': ' + IntToStr(LRank[LIndex].Winner));
      if LIndex = 2 then
      begin
        Check(LActivation[LIndex].Scanned <= 8,
          'One-island hub scanned links for unrelated cues');
      end;
    end;
    for LIndex := 1 to High(LReaders) do
    begin
      Check(Abs(LRank[LIndex].Scores[0] - LRank[0].Scores[0]) < 1E-12,
        'Topology changed the M06 candidate score');
      Check(Abs(ReedsPreference(LActivation[LIndex], 'marsh crane',
        LContext) - ReedsPreference(LActivation[0], 'marsh crane',
        LContext)) < 1E-12, 'Topology changed exploratory preference');
    end;
  finally
    for LIndex := 0 to High(LReaders) do
    begin
      LReaders[LIndex].Free;
    end;
  end;
end;

procedure CheckLearnedGrouping(const ARoot: String);
var
  LActivation: array[0..1] of TActivation;
  LCandidates: TMuseSpans;
  LEmpty: TMuseSpans;
  LError: String;
  LGrouped: TLearningResult;
  LIndex: Integer;
  LLimits: TLearningLimits;
  LLookup: TLookupLimits;
  LMask: TBridgeMask;
  LRank: array[0..1] of TRanking;
  LReaders: array[0..1] of TArgoStore;
  LSources: array[0..2] of TLearningSource;
  LStreams: array[0..2] of TStringStream;
begin
  LEmpty := nil;
  LStreams[0] := TStringStream.Create('abc');
  LStreams[1] := TStringStream.Create('abc');
  LStreams[2] := TStringStream.Create('abd');
  try
    for LIndex := 0 to High(LSources) do
    begin
      LSources[LIndex].ContentId := 'group-' + IntToStr(LIndex);
      LSources[LIndex].Stream := LStreams[LIndex];
      LSources[LIndex].Selected := True;
    end;
    LLimits := Default(TLearningLimits);
    LLimits.MaxSpan := 1;
    LLimits.MaxDistance := 4;
    LGrouped := LearnIslands(LSources, LLimits);
  finally
    for LIndex := 0 to High(LStreams) do
    begin
      LStreams[LIndex].Free;
    end;
  end;
  Check(TArgoWriter.WriteModel(ARoot, 'routing', 'learned-grouped',
    LGrouped.Islands, LError), 'Could not write learned grouped model');
  Check(TArgoWriter.WriteModel(ARoot, 'routing', 'learned-flat',
    FlattenModel(LGrouped.Islands), LError),
    'Could not write learned flat model');
  LReaders[0] := TArgoStore.Create(ARoot, 'learned-grouped', 32);
  LReaders[1] := TArgoStore.Create(ARoot, 'learned-flat', 32);
  try
    Check(LReaders[0].IslandCount < LReaders[1].IslandCount,
      'Learned grouping fixture did not create different topology');
    SetLength(LCandidates, 2);
    LCandidates[0] := 'bc';
    LCandidates[1] := 'bd';
    LLookup := DefaultLookupLimits;
    LMask := Default(TBridgeMask);
    for LIndex := 0 to High(LReaders) do
    begin
      LActivation[LIndex] := Explore(LReaders[LIndex], 'a', LEmpty,
        LEmpty, LLookup, LMask);
      LRank[LIndex] := RankCandidates(LActivation[LIndex].Islands, 'a',
        LEmpty, LCandidates);
      Check(LRank[LIndex].Winner = 0,
        'Learned topology lost the reachable winning path');
    end;
    Check(Abs(LRank[0].Scores[0] - LRank[1].Scores[0]) < 1E-12,
      'Learned grouping changed reachable candidate evidence');
  finally
    LReaders[1].Free;
    LReaders[0].Free;
  end;
end;

procedure CheckTightBudgetLocality(const ARoot: String);
const
  CValues: array[0..5] of String =
    ('marsh crane>wings', 'marsh crane>wings', 'marsh crane>wings',
    'site crane>beam', 'site crane>beam', 'site crane>beam');
var
  LActivation: TActivation;
  LCandidates: TMuseSpans;
  LEmpty: TMuseSpans;
  LError: String;
  LGrouped: TLearningResult;
  LIndex: Integer;
  LLimits: TLearningLimits;
  LLookup: TLookupLimits;
  LMask: TBridgeMask;
  LRank: TRanking;
  LReader: TArgoStore;
  LSources: array[0..5] of TLearningSource;
  LStreams: array[0..5] of TStringStream;
begin
  LEmpty := nil;
  for LIndex := 0 to High(CValues) do
  begin
    LStreams[LIndex] := TStringStream.Create(CValues[LIndex]);
  end;
  try
    for LIndex := 0 to High(LSources) do
    begin
      LSources[LIndex].ContentId := 'locality-' + IntToStr(LIndex);
      LSources[LIndex].Stream := LStreams[LIndex];
      LSources[LIndex].Selected := True;
    end;
    LLimits := DefaultLearningLimits;
    LGrouped := LearnIslands(LSources, LLimits);
  finally
    for LIndex := 0 to High(LStreams) do
    begin
      LStreams[LIndex].Free;
    end;
  end;
  Check(TArgoWriter.WriteModel(ARoot, 'routing', 'locality-grouped',
    LGrouped.Islands, LError), 'Could not persist locality groups: ' + LError);
  Check(TArgoWriter.WriteModel(ARoot, 'routing', 'locality-singletons',
    FlattenModel(LGrouped.Islands), LError),
    'Could not persist locality singletons: ' + LError);
  SetLength(LCandidates, 2);
  LCandidates[0] := 'wings';
  LCandidates[1] := 'beam';
  LLookup := DefaultLookupLimits;
  LLookup.Islands := 64;
  LMask := Default(TBridgeMask);
  LReader := TArgoStore.Create(ARoot, 'locality-grouped', 64);
  try
    LActivation := Explore(LReader, 'marsh crane>', LEmpty, LEmpty,
      LLookup, LMask);
    LRank := RankCandidates(LActivation.Islands, 'marsh crane>', LEmpty,
      LCandidates);
    Check((LRank.Winner = 0) and (LActivation.Reads <= LLookup.Islands),
      'Consolidated locality failed within the tight island budget');
  finally
    LReader.Free;
  end;
  LReader := TArgoStore.Create(ARoot, 'locality-singletons', 64);
  try
    LActivation := Explore(LReader, 'marsh crane>', LEmpty, LEmpty,
      LLookup, LMask);
    LRank := RankCandidates(LActivation.Islands, 'marsh crane>', LEmpty,
      LCandidates);
    Check(LActivation.Limited and (LRank.Winner < 0),
      'Singleton topology unexpectedly fit the same tight island budget');
  finally
    LReader.Free;
  end;
end;

procedure WriteModels(const ARoot: String);
var
  LError: String;
  LSmall: TMuseIslands;
  LLarge: TMuseIslands;
  LHuge: TMuseIslands;
  LOne: TMuseIslands;
  LSingletons: TMuseIslands;
begin
  LSmall := ControlledModel(0);
  LLarge := ControlledModel(160);
  Check(TArgoWriter.WriteModel(ARoot, 'routing', 'small', LSmall, LError),
    'Could not write small routing model: ' + LError);
  Check(TArgoWriter.WriteModel(ARoot, 'routing', 'large', LLarge, LError),
    'Could not write large routing model: ' + LError);
  LHuge := ControlledModel(4096);
  Check(TArgoWriter.WriteModel(ARoot, 'routing', 'huge', LHuge, LError),
    'Could not write huge routing model: ' + LError);
  LSingletons := AllSingletonsModel(0);
  Check(TArgoWriter.WriteModel(ARoot, 'routing', 'singletons',
    LSingletons, LError), 'Could not write singleton routing model: ' + LError);
  LOne := AllInOneModel(160);
  Check(TArgoWriter.WriteModel(ARoot, 'routing', 'one', LOne, LError),
    'Could not write one-island routing model: ' + LError);
end;

procedure CheckLearnedStorage(const ARoot: String);
var
  LSources: array[0..3] of TLearningSource;
  LStreams: array[0..3] of TStringStream;
  LLimits: TLearningLimits;
  LLearned: TLearningResult;
  LError: String;
  LReader: TArgoStore;
  LActivation: TActivation;
  LIndex: Integer;
  LEmpty: TMuseSpans;
  LMask: TBridgeMask;
begin
  LEmpty := nil;
  LStreams[0] := TStringStream.Create('A1PX!');
  LStreams[1] := TStringStream.Create('A2QY!');
  LStreams[2] := TStringStream.Create('B3PY!');
  LStreams[3] := TStringStream.Create('B4QX!');
  try
    for LIndex := 0 to High(LSources) do
    begin
      LSources[LIndex].ContentId := 'learned-' + IntToStr(LIndex);
      LSources[LIndex].Stream := LStreams[LIndex];
      LSources[LIndex].Selected := True;
    end;
    LLimits := Default(TLearningLimits);
    LLimits.MaxSpan := 3;
    LLimits.MaxDistance := 5;
    LLearned := LearnIslands(LSources, LLimits);
  finally
    for LIndex := 0 to High(LStreams) do
    begin
      LStreams[LIndex].Free;
    end;
  end;
  Check(TArgoWriter.WriteModel(ARoot, 'routing', 'learned',
    LLearned.Islands, LError), 'Could not persist learned model: ' + LError);
  LReader := TArgoStore.Create(ARoot, 'learned', 32);
  try
    Check(LReader.OpenStatus = rsReady, 'Learned Argo revision did not open');
    LMask := Default(TBridgeMask);
    LActivation := Explore(LReader, 'A1P', LEmpty, LEmpty,
      DefaultLookupLimits, LMask);
    Check((LActivation.Reads > 0) and (Length(LActivation.Islands) > 0),
      'Actual learned islands were not routed through Argo');
    Check(LReader.Stats.DecodedIslands = QWord(Length(LActivation.Islands)),
      'Learned routing bypassed Argo island decoding');
  finally
    LReader.Free;
  end;
end;

procedure CheckRouting(const ARoot: String);
var
  LReader: TArgoStore;
  LFailing: TUnavailableReader;
  LLimits: TLookupLimits;
  LMask: TBridgeMask;
  LEmpty: TMuseSpans;
  LPartial: TMuseSpans;
  LHistory: TMuseSpans;
  LLongPrompt: RawByteString;
  LMarsh: TActivation;
  LSite: TActivation;
  LAblated: TActivation;
  LFailed: TActivation;
  LError: String;
begin
  LEmpty := nil;
  LPartial := nil;
  SetLength(LHistory, 1);
  LHistory[0] := '012345678901234567890123456789marsh' +
    '0123456789012345678901234567890123456';
  Check(Length(LHistory[0]) = 72, 'Long-history fixture is not 72 bytes');
  LLongPrompt := RawByteString(StringOfChar('z', 67)) + 'crane';
  Check(Length(LLongPrompt) = 72, 'Long-prompt fixture is not 72 bytes');
  LReader := TArgoStore.Create(ARoot, 'large', 256);
  try
    Check(LReader.OpenStatus = rsReady, 'Large routing revision did not open');
    LLimits := DefaultLookupLimits;
    LMask := Default(TBridgeMask);
    LMarsh := Explore(LReader, 'marsh distant words crane', LEmpty,
      LEmpty, LLimits, LMask);
    Check(HasIsland(LMarsh, 2), 'Marsh bridge did not open reeds island');
    Check(not HasIsland(LMarsh, 3), 'Inactive building-site bridge opened');
    Check(HasEvent(LMarsh, raInactive, 3),
      'Inactive building-site bridge was not traced');

    LSite := Explore(LReader, 'crane site', LEmpty, LEmpty, LLimits, LMask);
    Check(not HasIsland(LSite, 3), 'A later prompt condition reached backwards');
    LSite := Explore(LReader, 'site distant words crane', LEmpty,
      LEmpty, LLimits, LMask);
    Check(HasIsland(LSite, 3), 'Building-site bridge did not open beam island');
    Check(not HasIsland(LSite, 2), 'Inactive marsh bridge opened');

    LMarsh := Explore(LReader, 'crane', LHistory, LEmpty, LLimits, LMask);
    Check(HasIsland(LMarsh, 2),
      'Bridge evidence beyond a short history prefix was ignored');
    LHistory[0] := 'marsh';
    LMarsh := Explore(LReader, LLongPrompt, LHistory, LEmpty, LLimits, LMask);
    Check(HasIsland(LMarsh, 2) and not LMarsh.Limited,
      'Long prompt starved independent history evidence');
    LLongPrompt := 'marsh crane' + RawByteString(StringOfChar('a', 530));
    LMarsh := Explore(LReader, LLongPrompt, LEmpty, LEmpty, LLimits, LMask);
    Check(HasIsland(LMarsh, 2) and not LMarsh.Limited,
      'Repetitive prompt exhausted lookup before distinct cues');
    SetLength(LHistory, 2);
    LHistory[0] := 'marsh';
    LHistory[1] := RawByteString(StringOfChar('a', 530));
    LMarsh := Explore(LReader, 'crane', LHistory, LEmpty, LLimits, LMask);
    Check(HasIsland(LMarsh, 2) and not LMarsh.Limited,
      'Repetitive recent history starved an earlier distinct frame');

    LMask.FromId := 1;
    LMask.ToId := 2;
    LAblated := Explore(LReader, 'marsh distant words crane', LEmpty,
      LEmpty, LLimits, LMask);
    Check(not HasIsland(LAblated, 2), 'Ablated marsh bridge still opened');
    Check(HasEvent(LAblated, raInactive, 2), 'Ablation omitted trace evidence');
    LMask := Default(TBridgeMask);
    LMarsh := Explore(LReader, 'marsh distant words crane', LEmpty,
      LEmpty, LLimits, LMask);
    Check(HasIsland(LMarsh, 2), 'Restored marsh bridge did not reopen');
    SetLength(LPartial, 1);
    LPartial[0] := 'water';
    LMarsh := Explore(LReader, 'marsh distant words crane', LEmpty,
      LPartial, LLimits, LMask);
    Check(HasIsland(LMarsh, 5),
      'Controlled partial answer did not activate downstream island');

    CheckReadFailures(LReader);
    LFailing := TUnavailableReader.Create(LReader, 3);
    try
      LFailed := Explore(LFailing, 'site distant words crane', LEmpty,
        LEmpty, LLimits, LMask);
      Check(LFailed.Unavailable and HasEvent(LFailed, raUnavailable, 3),
        'Unavailable island was not distinguished from missing evidence');
      Check(LFailing.ReadAttempts = 1,
        'Unavailable island was read repeatedly for queued spans');
    finally
      LFailing.Free;
    end;
    LFailing := TUnavailableReader.Create(LReader, 3, rsDamaged);
    try
      LFailed := Explore(LFailing, 'site distant words crane', LEmpty,
        LEmpty, LLimits, LMask);
      Check(LFailed.Unavailable and (LFailed.ReadStatus = rsDamaged),
        'Damaged island status was not preserved');
    finally
      LFailing.Free;
    end;
    LFailing := TUnavailableReader.Create(LReader, 3, rsIncompatible);
    try
      LFailed := Explore(LFailing, 'site distant words crane', LEmpty,
        LEmpty, LLimits, LMask);
      Check(LFailed.Unavailable and (LFailed.ReadStatus = rsIncompatible),
        'Incompatible island status was not preserved');
    finally
      LFailing.Free;
    end;
    LFailed := Explore(LReader, 'no-indexed-evidence', LEmpty, LEmpty,
      LLimits, LMask);
    Check(HasEvent(LFailed, raAbsent, 0) and not LFailed.Unavailable,
      'Missing evidence was not kept separate from unavailable data');
    Check(LReader.FullValidation(LError) = rsReady,
      'Read-only routing changed persisted artifacts: ' + LError);
  finally
    LReader.Free;
  end;
end;

procedure CheckCostsAndBounds(const ARoot: String);
var
  LSmall: TArgoStore;
  LLarge: TArgoStore;
  LLimits: TLookupLimits;
  LMask: TBridgeMask;
  LEmpty: TMuseSpans;
  LActivation: TActivation;
  LSmallStats: TArgoReadStats;
  LCold: TArgoReadStats;
  LWarm: TArgoReadStats;
  LSwitch: TArgoReadStats;
begin
  LEmpty := nil;
  LMask := Default(TBridgeMask);
  LLimits := DefaultLookupLimits;
  LSmall := TArgoStore.Create(ARoot, 'small', 256);
  LLarge := TArgoStore.Create(ARoot, 'huge', 256);
  try
    Check((LSmall.OpenStatus = rsReady) and (LLarge.OpenStatus = rsReady),
      'Cost comparison revisions did not open');
    LSmall.ResetStats;
    LActivation := Explore(LSmall, 'marsh crane', LEmpty, LEmpty,
      LLimits, LMask);
    LSmallStats := LSmall.Stats;
    Check(Length(LActivation.Islands) > 0, 'Small model activated nothing');

    LLarge.ResetStats;
    LActivation := Explore(LLarge, 'marsh crane', LEmpty, LEmpty,
      LLimits, LMask);
    LCold := LLarge.Stats;
    Check(LCold.DecodedIslands = LSmallStats.DecodedIslands,
      'Unrelated storage changed active island count');
    Check(LCold.PageReads <= LSmallStats.PageReads + 2,
      'Unrelated islands caused proportional index reads');
    LLarge.ResetStats;
    LActivation := Explore(LLarge, 'marsh crane', LEmpty, LEmpty,
      LLimits, LMask);
    LWarm := LLarge.Stats;
    Check((LWarm.CacheHits > 0) and
      (LWarm.ArtifactReads <= LCold.ArtifactReads),
      'Warm routing did not reuse verified Argo objects');
    LLarge.ResetStats;
    LActivation := Explore(LLarge, 'unique4095', LEmpty, LEmpty,
      LLimits, LMask);
    LSwitch := LLarge.Stats;
    WriteLn('decoded small=', LSmallStats.DecodedIslands, ' large=', LCold.DecodedIslands,
      ' switched=', LSwitch.DecodedIslands, ' cold bytes=', LCold.BytesRead,
      ' warm bytes=', LWarm.BytesRead, ' warm hits=', LWarm.CacheHits);
    Check(HasIsland(LActivation, 4103), 'Topic switch missed rare indexed span');
    Check(LSwitch.DecodedIslands <= 3,
      'Topic switch decoded unrelated inactive islands');

    LLimits.Probes := 8;
    LActivation := Explore(LLarge, 'eeeeeeeeeeeeeeee', LEmpty, LEmpty,
      LLimits, LMask);
    Check(LActivation.Limited and HasEvent(LActivation, raPruned, 0) and
      (LActivation.ReadStatus = rsReady),
      'Common cue probe budget did not report limited exploration');
    LLimits := DefaultLookupLimits;
    LLimits.Islands := 2;
    LLimits.Depth := 8;
    LActivation := Explore(LLarge, 'loopa', LEmpty, LEmpty,
      LLimits, LMask);
    Check((LActivation.Reads <= 2) and HasEvent(LActivation, raReused, 6),
      'Cycle did not terminate through visited-island reuse');
    LLimits.Islands := 1;
    LActivation := Explore(LLarge, 'marsh crane', LEmpty, LEmpty,
      LLimits, LMask);
    Check(LActivation.Limited, 'Island fanout budget did not report pruning');
    LLimits := DefaultLookupLimits;
    LLimits.Links := 0;
    LActivation := Explore(LLarge, 'marsh crane', LEmpty, LEmpty,
      LLimits, LMask);
    Check(LActivation.Limited and HasEvent(LActivation, raPruned, 0),
      'Link budget did not report pruning');
    LLimits := DefaultLookupLimits;
    LLimits.Depth := 0;
    LActivation := Explore(LLarge, 'loopa', LEmpty, LEmpty,
      LLimits, LMask);
    Check(LActivation.Limited and HasEvent(LActivation, raPruned, 0),
      'Depth budget did not report pruning');
  finally
    LLarge.Free;
    LSmall.Free;
  end;
end;

var
  LHashBefore: String;
  LRoot: String;
begin
  if ParamStr(1) <> '' then
  begin
    LRoot := ParamStr(1);
  end
  else
  begin
    LRoot := IncludeTrailingPathDelimiter('build') + 'm08' + PathDelim +
      'store-' + IntToStr(GetTickCount64);
  end;
  ForceDirectories(LRoot);
  WriteModels(LRoot);
  CheckLearnedStorage(LRoot);
  CheckLearnedGrouping(LRoot);
  CheckTightBudgetLocality(LRoot);
  LHashBefore := ArtifactsDigest(LRoot);
  CheckTopologyInvariance(LRoot);
  CheckRouting(LRoot);
  CheckCostsAndBounds(LRoot);
  Check(ArtifactsDigest(LRoot) = LHashBefore,
    'Routing changed a persisted model artifact hash');
  WriteLn('PASS Muse adaptive lookup through Argo');
end.
