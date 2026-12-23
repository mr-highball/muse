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
  Classes,
  SysUtils,
  argo.store,
  muse.checks,
  muse.learning,
  muse.lookup,
  muse.model;

type
  TUnavailableReader = class(TMuseReader)
  private
    FInner: TMuseReader;
    FUnavailable: Cardinal;
  public
    constructor Create(const AInner: TMuseReader; const AUnavailable: Cardinal);
    function ModelId: String; override;
    function Revision: String; override;
    function MaxSpan: Integer; override;
    function FindSpan(const ASpan: RawByteString; out AId: Cardinal): TReadStatus; override;
    function ReadIsland(const AId: Cardinal; out AIsland: TMuseIsland): TReadStatus; override;
  end;

constructor TUnavailableReader.Create(const AInner: TMuseReader;
  const AUnavailable: Cardinal);
begin
  inherited Create;
  FInner := AInner;
  FUnavailable := AUnavailable;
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
    AIsland := Default(TMuseIsland);
    Exit(rsUnavailable);
  end;
  Result := FInner.ReadIsland(AId, AIsland);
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
  AddLink(Result[0], 2, 'crane', 'marsh', 'reeds', 9, 1);
  AddLink(Result[0], 3, 'crane', 'site', 'beam', 8, 2);
  AddSpan(Result[1], 'reeds');
  AddLink(Result[1], 5, 'reeds', 'water', 'heron', 7, 1);
  AddSpan(Result[2], 'beam');
  AddSpan(Result[3], 'marsh');
  AddSpan(Result[4], 'heron');
  AddSpan(Result[5], 'loopa');
  AddLink(Result[5], 7, 'loopa', '', 'loopb', 3, 0);
  AddSpan(Result[6], 'loopb');
  AddLink(Result[6], 6, 'loopb', '', 'loopa', 3, 0);
  for LIndex := 0 to AExtras - 1 do
  begin
    AddSpan(Result[7 + LIndex], RawByteString(Format('unique%.3d', [LIndex])));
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

procedure WriteModels(const ARoot: String);
var
  LError: String;
  LSmall: TMuseIslands;
  LLarge: TMuseIslands;
begin
  LSmall := ControlledModel(0);
  LLarge := ControlledModel(160);
  Check(TArgoWriter.WriteModel(ARoot, 'routing', 'small', LSmall, LError),
    'Could not write small routing model: ' + LError);
  Check(TArgoWriter.WriteModel(ARoot, 'routing', 'large', LLarge, LError),
    'Could not write large routing model: ' + LError);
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
  LMarsh: TActivation;
  LSite: TActivation;
  LAblated: TActivation;
  LFailed: TActivation;
  LError: String;
begin
  LEmpty := nil;
  LPartial := nil;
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

    LSite := Explore(LReader, 'site distant words crane', LEmpty,
      LEmpty, LLimits, LMask);
    Check(HasIsland(LSite, 3), 'Building-site bridge did not open beam island');
    Check(not HasIsland(LSite, 2), 'Inactive marsh bridge opened');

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

    LFailing := TUnavailableReader.Create(LReader, 3);
    try
      LFailed := Explore(LFailing, 'site distant words crane', LEmpty,
        LEmpty, LLimits, LMask);
      Check(LFailed.Unavailable and HasEvent(LFailed, raUnavailable, 3),
        'Unavailable island was not distinguished from missing evidence');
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
  LLarge := TArgoStore.Create(ARoot, 'large', 256);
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
    LActivation := Explore(LLarge, 'unique159', LEmpty, LEmpty,
      LLimits, LMask);
    LSwitch := LLarge.Stats;
    WriteLn('decoded small=', LSmallStats.DecodedIslands, ' large=', LCold.DecodedIslands,
      ' switched=', LSwitch.DecodedIslands, ' cold bytes=', LCold.BytesRead,
      ' warm bytes=', LWarm.BytesRead, ' warm hits=', LWarm.CacheHits);
    Check(HasIsland(LActivation, 167), 'Topic switch missed rare indexed span');
    Check(LSwitch.DecodedIslands <= 2,
      'Topic switch decoded unrelated inactive islands');

    LLimits.Probes := 8;
    LActivation := Explore(LLarge, 'eeeeeeeeeeeeeeee', LEmpty, LEmpty,
      LLimits, LMask);
    Check(LActivation.Limited and HasEvent(LActivation, raPruned, 0),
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
  finally
    LLarge.Free;
    LSmall.Free;
  end;
end;

var
  LRoot: String;
begin
  LRoot := IncludeTrailingPathDelimiter('build') + 'm08' + PathDelim +
    'store-' + IntToStr(GetTickCount64);
  ForceDirectories(LRoot);
  WriteModels(LRoot);
  CheckRouting(LRoot);
  CheckCostsAndBounds(LRoot);
  CheckLearnedStorage(LRoot);
  WriteLn('PASS Muse adaptive lookup through Argo');
end.
