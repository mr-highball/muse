(*
Copyright (c) 2026 mr-highball
SPDX-License-Identifier: LicenseRef-Muse-NC-1.0
Muse - noncommercial research and use with attribution.
Commercial use requires written permission. See LICENSE and NOTICE.md.
*)
unit muse.lookup;

{$mode delphi}
{$H+}

interface

uses
  muse.model,
  muse.clouds;

type
  TLookupLimits = record
    Probes: Integer;
    Islands: Integer;
    Links: Integer;
    Depth: Integer;
    PromptPriority: Boolean;
  end;

  TReadCause = (rcPrompt, rcHistory, rcOutput, rcBridge);
  TReadAction = (raMatched, raOpened, raAbsent, raPruned, raUnavailable, raReused, raInactive);
  TReadEvent = record
    Cause: TReadCause;
    Action: TReadAction;
    Status: TReadStatus;
    Frame: Integer;
    Offset: Integer;
    Parent: Cardinal;
    Island: Cardinal;
    Span: RawByteString;
    Weight: Double;
    Depth: Integer;
  end;
  TReadEvents = array of TReadEvent;

  TActivation = record
    ModelId: String;
    Revision: String;
    Islands: TMuseIslands;
    Clouds: TCloudActivation;
    Events: TReadEvents;
    Probes: Integer;
    Reads: Integer;
    Links: Integer;
    Scanned: Integer;
    ReadStatus: TReadStatus;
    Limited: Boolean;
    Unavailable: Boolean;
  end;

  { Request-scoped raw data. Link eligibility is rebuilt per pass. }
  TExplorationCache = record
    Reader: TMuseReader;
    ModelId: String;
    Revision: String;
    Probes: TReadEvents;
    Islands: TMuseIslands;
    CloudCache: TCloudExplorationCache;
  end;

  { Query-local ablation. Zero FromId leaves every bridge enabled. }
  TBridgeMask = record
    FromId: Cardinal;
    ToId: Cardinal;
  end;

  { In-memory reader supporting islands and optional Muse clouds. }
  TMemoryModelReader = class(TMuseReader)
  private
    FModelId: String;
    FRevision: String;
    FMaxSpan: Integer;
    FIslands: TMuseIslands;
    FClouds: TMuseClouds;
    FRevTotalStop: Int64;
    FRevTotalCont: Int64;
  public
    constructor Create(const AModelId, ARevision: String;
      const AIslands: TMuseIslands; const AMaxSpan: Integer = 16); overload;
    constructor Create(const AModelId, ARevision: String;
      const AModel: TMuseModel; const AMaxSpan: Integer = 16); overload;
    function ModelId: String; override;
    function Revision: String; override;
    function MaxSpan: Integer; override;
    function FindSpan(const ASpan: RawByteString;
      out AId: Cardinal): TReadStatus; override;
    function ReadIsland(const AId: Cardinal;
      out AIsland: TMuseIsland): TReadStatus; override;
    function IslandCount: Cardinal; override;
    function HasClouds: Boolean; override;
    function CloudCount: Cardinal; override;
    function FindCloudsBySpan(const ASpan: RawByteString;
      out ACloudIds: TCloudIds): TReadStatus; override;
    function ReadCloud(const AId: Cardinal;
      out ACloud: TMuseCloud): TReadStatus; override;
    function ListCloudIds(out AIds: TCloudIds): TReadStatus; override;
    function RevisionStopCount: Int64; override;
    function RevisionContCount: Int64; override;
  end;

function DefaultLookupLimits: TLookupLimits;
function Explore(const AReader: TMuseReader; const APrompt: RawByteString;
  const AHistory, APartial: TMuseSpans; const ALimits: TLookupLimits;
  const AMask: TBridgeMask): TActivation; overload;
function Explore(const AReader: TMuseReader; const APrompt: RawByteString;
  const AHistory, APartial: TMuseSpans; const ALimits: TLookupLimits;
  const AMask: TBridgeMask; const ACloudLimits: TCloudLookupLimits;
  const ACloudMask: TCloudMask): TActivation; overload;

function ExploreCached(const AReader: TMuseReader; const APrompt: RawByteString;
  const AHistory, APartial: TMuseSpans; const ALimits: TLookupLimits;
  const AMask: TBridgeMask; var ACache: TExplorationCache): TActivation; overload;
function ExploreCached(const AReader: TMuseReader; const APrompt: RawByteString;
  const AHistory, APartial: TMuseSpans; const ALimits: TLookupLimits;
  const AMask: TBridgeMask; const ACloudLimits: TCloudLookupLimits;
  const ACloudMask: TCloudMask;
  var ACache: TExplorationCache): TActivation; overload;

implementation

uses
  SysUtils,
  Math,
  muse.evaluation;

procedure ComputeConservativeRevisionTotals(const AIslands: TMuseIslands;
  const AClouds: TMuseClouds; out ARevTotalStop, ARevTotalCont: Int64);
var
  LCloud: TMuseCloud;
  LCloudLink: TCloudLink;
  LContSum: Int64;
  LIsland: TMuseIsland;
  LLink: TIslandLink;
  LStopSum: Int64;
  LStops: Int64;
  LSupport: Int64;
begin
  LStopSum := 0;
  LContSum := 0;
  for LIsland in AIslands do
  begin
    if (LIsland.Flux.InFlux > 0) or (LIsland.Flux.SinkFlux > 0) or
      (LIsland.Flux.OutFlux > 0) then
    begin
      if LIsland.Flux.SinkFlux > 0 then
      begin
        Inc(LStopSum, LIsland.Flux.SinkFlux);
      end;
      if LIsland.Flux.OutFlux > 0 then
      begin
        Inc(LContSum, LIsland.Flux.OutFlux);
      end;
    end
    else
    begin
      for LLink in LIsland.Links do
      begin
        LStops := Max(Int64(0), LLink.Stops);
        LSupport := Max(Int64(0), LLink.Support);
        Inc(LStopSum, LStops);
        if LSupport > LStops then
        begin
          Inc(LContSum, LSupport - LStops);
        end;
      end;
    end;
  end;
  for LCloud in AClouds do
  begin
    if LCloud.CloudStop > LStopSum then
    begin
      LStopSum := LCloud.CloudStop;
    end;
    if LCloud.CloudCont > LContSum then
    begin
      LContSum := LCloud.CloudCont;
    end;
    for LCloudLink in LCloud.Links do
    begin
      LStopSum := Max(LStopSum, Int64(LCloudLink.Pid.JointStop) +
        Int64(LCloudLink.Pid.LocalOnlyStop));
      LContSum := Max(LContSum, Int64(LCloudLink.Pid.JointCont) +
        Int64(LCloudLink.Pid.LocalOnlyCont));
    end;
  end;
  ARevTotalStop := LStopSum;
  ARevTotalCont := LContSum;
end;

constructor TMemoryModelReader.Create(const AModelId, ARevision: String;
  const AIslands: TMuseIslands; const AMaxSpan: Integer);
begin
  inherited Create;
  FModelId := AModelId;
  FRevision := ARevision;
  FMaxSpan := Max(1, AMaxSpan);
  FIslands := Copy(AIslands);
  FClouds := nil;
  ComputeConservativeRevisionTotals(FIslands, FClouds,
    FRevTotalStop, FRevTotalCont);
end;

constructor TMemoryModelReader.Create(const AModelId, ARevision: String;
  const AModel: TMuseModel; const AMaxSpan: Integer);
begin
  inherited Create;
  FModelId := AModelId;
  FRevision := ARevision;
  FMaxSpan := Max(1, AMaxSpan);
  FIslands := Copy(AModel.Islands);
  FClouds := Copy(AModel.Clouds);
  if (AModel.RevTotalStop > 0) or (AModel.RevTotalCont > 0) then
  begin
    FRevTotalStop := Max(Int64(0), AModel.RevTotalStop);
    FRevTotalCont := Max(Int64(0), AModel.RevTotalCont);
  end
  else
  begin
    ComputeConservativeRevisionTotals(FIslands, FClouds,
      FRevTotalStop, FRevTotalCont);
  end;
end;

function TMemoryModelReader.ModelId: String;
begin
  Result := FModelId;
end;

function TMemoryModelReader.Revision: String;
begin
  Result := FRevision;
end;

function TMemoryModelReader.MaxSpan: Integer;
begin
  Result := FMaxSpan;
end;

function TMemoryModelReader.FindSpan(const ASpan: RawByteString;
  out AId: Cardinal): TReadStatus;
var
  LIsland: TMuseIsland;
  LSpan: RawByteString;
begin
  AId := 0;
  for LIsland in FIslands do
  begin
    for LSpan in LIsland.Spans do
    begin
      if LSpan = ASpan then
      begin
        AId := LIsland.Id;
        Exit(rsReady);
      end;
    end;
  end;
  Result := rsMissing;
end;

function TMemoryModelReader.ReadIsland(const AId: Cardinal;
  out AIsland: TMuseIsland): TReadStatus;
var
  LIsland: TMuseIsland;
begin
  AIsland := Default(TMuseIsland);
  for LIsland in FIslands do
  begin
    if LIsland.Id = AId then
    begin
      AIsland := LIsland;
      Exit(rsReady);
    end;
  end;
  Result := rsMissing;
end;

function TMemoryModelReader.IslandCount: Cardinal;
begin
  Result := Cardinal(Length(FIslands));
end;

function TMemoryModelReader.HasClouds: Boolean;
begin
  Result := Length(FClouds) > 0;
end;

function TMemoryModelReader.CloudCount: Cardinal;
begin
  Result := Cardinal(Length(FClouds));
end;

function TMemoryModelReader.FindCloudsBySpan(const ASpan: RawByteString;
  out ACloudIds: TCloudIds): TReadStatus;
var
  LCloud: TMuseCloud;
  LMember: TCloudMember;
  LCount: Integer;
begin
  ACloudIds := nil;
  LCount := 0;
  if ASpan = '' then
  begin
    Exit(rsMissing);
  end;
  for LCloud in FClouds do
  begin
    for LMember in LCloud.Members do
    begin
      if LMember.Span = ASpan then
      begin
        SetLength(ACloudIds, LCount + 1);
        ACloudIds[LCount] := LCloud.Id;
        Inc(LCount);
        Break;
      end;
    end;
  end;
  if LCount = 0 then
  begin
    Exit(rsMissing);
  end;
  Result := rsReady;
end;

function TMemoryModelReader.ReadCloud(const AId: Cardinal;
  out ACloud: TMuseCloud): TReadStatus;
var
  LCloud: TMuseCloud;
begin
  ACloud := Default(TMuseCloud);
  for LCloud in FClouds do
  begin
    if LCloud.Id = AId then
    begin
      ACloud := LCloud;
      Exit(rsReady);
    end;
  end;
  Result := rsMissing;
end;

function TMemoryModelReader.ListCloudIds(out AIds: TCloudIds): TReadStatus;
var
  LIndex: Integer;
begin
  SetLength(AIds, Length(FClouds));
  for LIndex := 0 to High(FClouds) do
  begin
    AIds[LIndex] := FClouds[LIndex].Id;
  end;
  Result := rsReady;
end;

function TMemoryModelReader.RevisionStopCount: Int64;
begin
  Result := FRevTotalStop;
end;

function TMemoryModelReader.RevisionContCount: Int64;
begin
  Result := FRevTotalCont;
end;

function DefaultLookupLimits: TLookupLimits;
begin
  Result := Default(TLookupLimits);
  Result.Probes := 1024;
  Result.Islands := 64;
  Result.Links := 4096;
  Result.Depth := 3;
  Result.PromptPriority := False;
end;

function Explore(const AReader: TMuseReader; const APrompt: RawByteString;
  const AHistory, APartial: TMuseSpans; const ALimits: TLookupLimits;
  const AMask: TBridgeMask): TActivation;
var
  LCache: TExplorationCache;
begin
  LCache := Default(TExplorationCache);
  Result := ExploreCached(AReader, APrompt, AHistory, APartial, ALimits, AMask,
    Default(TCloudLookupLimits), Default(TCloudMask), LCache);
end;

function Explore(const AReader: TMuseReader; const APrompt: RawByteString;
  const AHistory, APartial: TMuseSpans; const ALimits: TLookupLimits;
  const AMask: TBridgeMask; const ACloudLimits: TCloudLookupLimits;
  const ACloudMask: TCloudMask): TActivation;
var
  LCache: TExplorationCache;
begin
  LCache := Default(TExplorationCache);
  Result := ExploreCached(AReader, APrompt, AHistory, APartial, ALimits, AMask,
    ACloudLimits, ACloudMask, LCache);
end;

function ExploreCached(const AReader: TMuseReader; const APrompt: RawByteString;
  const AHistory, APartial: TMuseSpans; const ALimits: TLookupLimits;
  const AMask: TBridgeMask; var ACache: TExplorationCache): TActivation;
begin
  Result := ExploreCached(AReader, APrompt, AHistory, APartial, ALimits, AMask,
    Default(TCloudLookupLimits), Default(TCloudMask), ACache);
end;

function ExploreCached(const AReader: TMuseReader; const APrompt: RawByteString;
  const AHistory, APartial: TMuseSpans; const ALimits: TLookupLimits;
  const AMask: TBridgeMask; const ACloudLimits: TCloudLookupLimits;
  const ACloudMask: TCloudMask;
  var ACache: TExplorationCache): TActivation;
type
  TCursor = record
    Frame: Integer;
    Last: Integer;
    Width: Integer;
    Remaining: Int64;
  end;
  TFailedIsland = record
    Id: Cardinal;
    Status: TReadStatus;
  end;
  TLinkIndexEntry = record
    Cue: RawByteString;
    Index: Integer;
  end;
  TLinkIndex = array of TLinkIndexEntry;
var
  LGraph: TActivation;
  LQueue: TReadEvents;
  LExpanded: TReadEvents;
  LSeen: TMuseSpans;
  LRaw: TMuseIslands;
  LFailed: array of TFailedIsland;
  LIndexes: array of TLinkIndex;
  LEventCount: Integer;
  LMaxWidth: Integer;
  LScanCap: Int64;
  LUseClouds: Boolean;

  function EventPriorityRank(const AEvent: TReadEvent): Integer;
  begin
    if AEvent.Weight >= 3.5 then
    begin
      Exit(3);
    end;
    if AEvent.Weight >= 3.0 then
    begin
      Exit(2);
    end;
    if AEvent.Weight >= 2.0 then
    begin
      Exit(1);
    end;
    Result := 0;
  end;

  function HigherPriority(const ALeft, ARight: TReadEvent): Boolean;
  var
    LLeftRank: Integer;
    LRightRank: Integer;
  begin
    if LUseClouds then
    begin
      LLeftRank := EventPriorityRank(ALeft);
      LRightRank := EventPriorityRank(ARight);
      if LLeftRank <> LRightRank then
      begin
        Exit(LLeftRank > LRightRank);
      end;
    end;
    Result := (ALeft.Depth < ARight.Depth) or
      ((ALeft.Depth = ARight.Depth) and (ALeft.Weight > ARight.Weight));
  end;

  procedure LogEvent(const AEvent: TReadEvent; const AAction: TReadAction);
  begin
    if AAction = raUnavailable then
    begin
      LGraph.Unavailable := True;
      if (LGraph.ReadStatus = rsReady) or (AEvent.Status in [rsDamaged, rsIncompatible]) then
      begin
        LGraph.ReadStatus := AEvent.Status;
      end;
    end;
    if AAction = raPruned then
    begin
      LGraph.Limited := True;
    end;
    if LEventCount = Length(LGraph.Events) then
    begin
      SetLength(LGraph.Events, Max(16, 2 * LEventCount));
    end;
    LGraph.Events[LEventCount] := AEvent;
    LGraph.Events[LEventCount].Action := AAction;
    Inc(LEventCount);
  end;

  procedure Enqueue(const AEvent: TReadEvent);
  var
    LItem: TReadEvent;
    I: Integer;
  begin
    if AEvent.Span = '' then
    begin
      Exit;
    end;
    for LItem in LExpanded do
    begin
      if (LItem.Island = AEvent.Island) and (LItem.Span = AEvent.Span) then
      begin
        LogEvent(AEvent, raReused);
        Exit;
      end;
    end;
    for I := 0 to High(LQueue) do
    begin
      if (LQueue[I].Island = AEvent.Island) and (LQueue[I].Span = AEvent.Span) then
      begin
        if HigherPriority(AEvent, LQueue[I]) then
        begin
          LQueue[I] := AEvent;
        end;
        LogEvent(AEvent, raReused);
        Exit;
      end;
    end;
    if AEvent.Depth > ALimits.Depth then
    begin
      LogEvent(AEvent, raPruned);
      Exit;
    end;
    SetLength(LQueue, Length(LQueue) + 1);
    LQueue[High(LQueue)] := AEvent;
  end;

  procedure Probe(var AEvent: TReadEvent);
  var
    LItem: TReadEvent;
  begin
    for LItem in ACache.Probes do
    begin
      if LItem.Span = AEvent.Span then
      begin
        AEvent.Island := LItem.Island;
        AEvent.Status := LItem.Status;
        Exit;
      end;
    end;
    AEvent.Status := AReader.FindSpan(AEvent.Span, AEvent.Island);
    if (AEvent.Status in [rsReady, rsMissing]) and
      (Length(ACache.Probes) < ALimits.Probes) then
    begin
      SetLength(ACache.Probes, Length(ACache.Probes) + 1);
      ACache.Probes[High(ACache.Probes)] := AEvent;
    end;
  end;

  function NextMatch(var ACursor: TCursor; const ACause: TReadCause;
    const AFrames: TMuseSpans): Boolean;
  var
    LEvent: TReadEvent;
    LDuplicate: Boolean;
    I: Integer;
  begin
    Result := False;
    LEvent := Default(TReadEvent);
    LEvent.Cause := ACause;
    LEvent.Weight := 1;
    while ACursor.Frame >= 0 do
    begin
      if ACursor.Last < 0 then
      begin
        ACursor.Last := Length(AFrames[ACursor.Frame]);
      end;
      if ACursor.Last = 0 then
      begin
        Dec(ACursor.Frame);
        ACursor.Last := -1;
        Continue;
      end;
      if ACursor.Width >= Min(LMaxWidth, ACursor.Last) then
      begin
        Dec(ACursor.Last);
        ACursor.Width := 0;
        Continue;
      end;
      Inc(ACursor.Width);
      Dec(ACursor.Remaining);
      LEvent.Frame := ACursor.Frame;
      LEvent.Offset := ACursor.Last - ACursor.Width;
      LEvent.Span := Copy(AFrames[ACursor.Frame], LEvent.Offset + 1, ACursor.Width);
      LDuplicate := False;
      for I := 0 to LGraph.Probes - 1 do
      begin
        if LSeen[I] = LEvent.Span then
        begin
          LDuplicate := True;
          Break;
        end;
      end;
      if LDuplicate then
      begin
        if ACursor.Remaining <= 0 then
        begin
          LogEvent(LEvent, raPruned);
          ACursor.Frame := -1;
          Exit(False);
        end;
        Continue;
      end;
      Result := True;
      if LGraph.Probes >= ALimits.Probes then
      begin
        LEvent.Span := '';
        LogEvent(LEvent, raPruned);
        ACursor.Frame := -1;
        Exit;
      end;
      if Length(LSeen) = LGraph.Probes then
      begin
        SetLength(LSeen, Max(8, 2 * LGraph.Probes));
      end;
      LSeen[LGraph.Probes] := LEvent.Span;
      Inc(LGraph.Probes);
      Probe(LEvent);
      case LEvent.Status of
        rsReady:
        begin
          if LUseClouds then
          begin
            if (ACause = rcPrompt) and
              (LEvent.Offset + ACursor.Width = Length(APrompt)) then
            begin
              LEvent.Weight := 4.0 + 0.05 * ACursor.Width;
            end
            else if (ACause = rcOutput) and (ACursor.Frame = High(APartial)) and
              (LEvent.Offset + ACursor.Width = Length(APartial[ACursor.Frame])) then
            begin
              LEvent.Weight := 3.5 + 0.05 * ACursor.Width;
            end;
          end;
          LogEvent(LEvent, raMatched);
          Enqueue(LEvent);
        end;
        rsMissing:
        begin
          LogEvent(LEvent, raAbsent);
        end;
      else
        LogEvent(LEvent, raUnavailable);
      end;
      Exit;
    end;
  end;

  procedure MatchFrames;
  var
    LCursors: array[0..2] of TCursor;
    LPrompt: TMuseSpans;
    LWork: Boolean;
    I: Integer;
  begin
    SetLength(LPrompt, 1);
    LPrompt[0] := APrompt;
    for I := 0 to 2 do
    begin
      LCursors[I] := Default(TCursor);
      LCursors[I].Last := -1;
      LCursors[I].Remaining := Int64(ALimits.Probes) * LMaxWidth + LMaxWidth;
    end;
    LCursors[1].Frame := High(APartial);
    LCursors[2].Frame := High(AHistory);
    if ALimits.PromptPriority then
    begin
      repeat
        LWork := NextMatch(LCursors[0], rcPrompt, LPrompt);
        LWork := NextMatch(LCursors[1], rcOutput, APartial) or LWork;
      until not LWork;
      LCursors[2].Remaining := Max(Int64(LMaxWidth),
        (Int64(ALimits.Probes) div 4) * LMaxWidth);
      while NextMatch(LCursors[2], rcHistory, AHistory) do
      begin
      end;
    end
    else
    begin
      repeat
        LWork := NextMatch(LCursors[0], rcPrompt, LPrompt);
        LWork := NextMatch(LCursors[1], rcOutput, APartial) or LWork;
        LWork := NextMatch(LCursors[2], rcHistory, AHistory) or LWork;
      until not LWork;
    end;
  end;

  procedure EnqueueCloudHints;
  var
    LCloud: TMuseCloud;
    LCondActive: Boolean;
    LCondHyp: TCloudHypothesis;
    LEvent: TReadEvent;
    LHyp: TCloudHypothesis;
    LIdx: Integer;
    LLink: TCloudLink;
    LMaxOrd: Integer;
    LMember: TCloudMember;
    LOffset: Integer;
    LStreamLen: Integer;
    LTargetCloud: TMuseCloud;
    LTargetSpan: RawByteString;
    LFoundTarget: Boolean;

    function FindLoadedCloud(const AId: Cardinal; out ACloud: TMuseCloud): Boolean;
    var
      K: Integer;
    begin
      for K := 0 to High(LGraph.Clouds.Clouds) do
      begin
        if LGraph.Clouds.Clouds[K].Id = AId then
        begin
          ACloud := LGraph.Clouds.Clouds[K];
          Exit(True);
        end;
      end;
      ACloud := Default(TMuseCloud);
      Result := False;
    end;

  begin
    if (Length(LGraph.Clouds.Clouds) = 0) or
      (Length(LGraph.Clouds.Hypotheses) = 0) then
    begin
      Exit;
    end;
    LStreamLen := Length(APrompt);
    for LIdx := 0 to High(APartial) do
    begin
      Inc(LStreamLen, Length(APartial[LIdx]));
    end;
    for LHyp in LGraph.Clouds.Hypotheses do
    begin
      if not FindLoadedCloud(LHyp.CloudId, LCloud) then
      begin
        Continue;
      end;
      { Incomplete sequence cloud at cursor: hint the cue and next member islands. }
      if not LHyp.Complete and (LHyp.Cause in [ccPrompt, ccOutput]) and
        (LHyp.EndOffset = LStreamLen) and (LHyp.MatchedBytes > 0) then
      begin
        if CloudSequenceMasked(LCloud.Id, ACloudMask) then
        begin
          Continue;
        end;
        LOffset := 0;
        for LMember in LCloud.Members do
        begin
          if (LMember.Ordinal >= 0) and (LMember.Span <> '') then
          begin
            if (LOffset + Length(LMember.Span) = LHyp.MatchedBytes) and
              (LMember.IslandId > 0) and (Length(APartial) = 0) and
              (Length(APrompt) >= Length(LMember.Span)) then
            begin
              LEvent := Default(TReadEvent);
              LEvent.Cause := rcPrompt;
              LEvent.Depth := 0;
              LEvent.Island := LMember.IslandId;
              LEvent.Span := LMember.Span;
              LEvent.Offset := Length(APrompt) - Length(LMember.Span);
              LEvent.Weight := 4.0 + LHyp.Score;
              Enqueue(LEvent);
            end;
            if (LOffset <= LHyp.MatchedBytes) and
              (LOffset + Length(LMember.Span) > LHyp.MatchedBytes) then
            begin
              if LMember.IslandId > 0 then
              begin
                LEvent := Default(TReadEvent);
                LEvent.Cause := rcBridge;
                LEvent.Depth := 0;
                LEvent.Island := LMember.IslandId;
                LEvent.Span := LMember.Span;
                LEvent.Weight := 3.2 + LHyp.Score;
                Enqueue(LEvent);
              end;
              Break;
            end;
            Inc(LOffset, Length(LMember.Span));
          end;
        end;
        Continue;
      end;
      if not LHyp.Complete then
      begin
        Continue;
      end;
      { Complete cloud at cursor: prioritize its terminal trigger island. }
      if (LHyp.Cause in [ccPrompt, ccOutput]) and
        (LHyp.EndOffset = LStreamLen) then
      begin
        LMaxOrd := -1;
        LTargetSpan := '';
        LEvent := Default(TReadEvent);
        for LMember in LCloud.Members do
        begin
          if (LMember.Span <> '') and (LMember.IslandId > 0) and
            (LMember.Ordinal >= LMaxOrd) then
          begin
            LMaxOrd := LMember.Ordinal;
            LEvent.Island := LMember.IslandId;
            LTargetSpan := LMember.Span;
          end;
        end;
        if (LEvent.Island > 0) and (LTargetSpan <> '') then
        begin
          LEvent.Cause := rcPrompt;
          LEvent.Depth := 0;
          LEvent.Span := LTargetSpan;
          LEvent.Offset := Max(0, Length(APrompt) - Length(LTargetSpan));
          LEvent.Weight := 4.2 + 0.05 * Length(LTargetSpan);
          Enqueue(LEvent);
        end;
      end;
      { Hint distinguishing target islands from active contextual cloud links. }
      for LLink in LCloud.Links do
      begin
        if (LLink.TargetKind = tkVacuum) or (LLink.Support <= 0) or
          CloudLinkMasked(LCloud.Id, LLink, ACloudMask) then
        begin
          Continue;
        end;
        LCondActive := False;
        if LLink.ConditionCloud = 0 then
        begin
          LCondActive := ((LHyp.Cause in [ccPrompt, ccOutput]) and
            (LHyp.EndOffset = LStreamLen)) or
            ((LLink.Scope = clsPrompt) and
            (LHyp.Cause in [ccPrompt, ccOutput])) or
            ((LLink.Scope = clsHistory) and (LHyp.Cause = ccHistory));
        end
        else if (LHyp.Cause in [ccPrompt, ccOutput]) and
          (LHyp.EndOffset = LStreamLen) then
        begin
          for LCondHyp in LGraph.Clouds.Hypotheses do
          begin
            if (LCondHyp.CloudId <> LLink.ConditionCloud) or
              not LCondHyp.Complete then
            begin
              Continue;
            end;
            if ((LLink.Scope = clsPrompt) and
              (LCondHyp.Cause in [ccPrompt, ccOutput]) and
              (LCondHyp.EndOffset <= LHyp.EndOffset - LHyp.MatchedBytes)) or
              ((LLink.Scope = clsHistory) and (LCondHyp.Cause = ccHistory)) then
            begin
              LCondActive := True;
              Break;
            end;
          end;
        end;
        if not LCondActive then
        begin
          Continue;
        end;
        LTargetSpan := LLink.TargetSpan;
        LEvent := Default(TReadEvent);
        LEvent.Cause := rcBridge;
        LEvent.Depth := 0;
        LEvent.Island := LLink.TargetIsland;
        if (LTargetSpan = '') and (LLink.TargetCloud > 0) then
        begin
          LFoundTarget := FindLoadedCloud(LLink.TargetCloud, LTargetCloud);
          if LFoundTarget and (Length(LTargetCloud.Members) > 0) then
          begin
            LTargetSpan := LTargetCloud.Members[0].Span;
            if LEvent.Island = 0 then
            begin
              LEvent.Island := LTargetCloud.Members[0].IslandId;
            end;
          end;
        end;
        if LTargetSpan = '' then
        begin
          Continue;
        end;
        LEvent.Span := LTargetSpan;
        if LEvent.Island = 0 then
        begin
          Probe(LEvent);
          if LEvent.Status <> rsReady then
          begin
            Continue;
          end;
        end;
        if ALimits.PromptPriority and
          ((LHyp.Cause = ccHistory) or (LLink.Scope = clsHistory)) then
        begin
          LEvent.Weight := 1.5 + 0.4 * (LLink.Weight / 1000000.0);
        end
        else
        begin
          LEvent.Weight := 3.0 + (LLink.Weight / 1000000.0);
        end;
        Enqueue(LEvent);
      end;
    end;
  end;

  procedure SortLinkIndex(var AIndex: TLinkIndex;
    const AFirst, ALast: Integer);
  var
    LLeft: Integer;
    LPivot: TLinkIndexEntry;
    LRight: Integer;
    LSwap: TLinkIndexEntry;
  begin
    LLeft := AFirst;
    LRight := ALast;
    LPivot := AIndex[(AFirst + ALast) div 2];
    repeat
      while (AIndex[LLeft].Cue < LPivot.Cue) or
          ((AIndex[LLeft].Cue = LPivot.Cue) and
          (AIndex[LLeft].Index < LPivot.Index)) do
      begin
        Inc(LLeft);
      end;
      while (AIndex[LRight].Cue > LPivot.Cue) or
          ((AIndex[LRight].Cue = LPivot.Cue) and
          (AIndex[LRight].Index > LPivot.Index)) do
      begin
        Dec(LRight);
      end;
      if LLeft <= LRight then
      begin
        LSwap := AIndex[LLeft];
        AIndex[LLeft] := AIndex[LRight];
        AIndex[LRight] := LSwap;
        Inc(LLeft);
        Dec(LRight);
      end;
    until LLeft > LRight;
    if AFirst < LRight then
    begin
      SortLinkIndex(AIndex, AFirst, LRight);
    end;
    if LLeft < ALast then
    begin
      SortLinkIndex(AIndex, LLeft, ALast);
    end;
  end;

  procedure BuildLinkIndex(const AIsland: TMuseIsland;
    out AIndex: TLinkIndex);
  var
    LIndex: Integer;
  begin
    SetLength(AIndex, Length(AIsland.Links));
    for LIndex := 0 to High(AIsland.Links) do
    begin
      AIndex[LIndex].Cue := AIsland.Links[LIndex].Cue;
      AIndex[LIndex].Index := LIndex;
    end;
    if Length(AIndex) > 1 then
    begin
      SortLinkIndex(AIndex, 0, High(AIndex));
    end;
  end;

  function OpenIsland(var AEvent: TReadEvent): Integer;
  var
    LIsland: TMuseIsland;
    I: Integer;
    LFound: Boolean;
  begin
    for I := 0 to High(LRaw) do
    begin
      if LRaw[I].Id = AEvent.Island then
      begin
        LogEvent(AEvent, raReused);
        Exit(I);
      end;
    end;
    for I := 0 to High(LFailed) do
    begin
      if LFailed[I].Id = AEvent.Island then
      begin
        AEvent.Status := LFailed[I].Status;
        LogEvent(AEvent, raUnavailable);
        Exit(-1);
      end;
    end;
    if LGraph.Reads >= ALimits.Islands then
    begin
      LogEvent(AEvent, raPruned);
      Exit(-1);
    end;
    Inc(LGraph.Reads);
    LFound := False;
    for LIsland in ACache.Islands do
    begin
      if LIsland.Id = AEvent.Island then
      begin
        LFound := True;
        Break;
      end;
    end;
    if not LFound then
    begin
      AEvent.Status := AReader.ReadIsland(AEvent.Island, LIsland);
      if AEvent.Status <> rsReady then
      begin
        SetLength(LFailed, Length(LFailed) + 1);
        LFailed[High(LFailed)].Id := AEvent.Island;
        LFailed[High(LFailed)].Status := AEvent.Status;
        LogEvent(AEvent, raUnavailable);
        Exit(-1);
      end;
      if Length(ACache.Islands) < ALimits.Islands then
      begin
        SetLength(ACache.Islands, Length(ACache.Islands) + 1);
        ACache.Islands[High(ACache.Islands)] := LIsland;
      end;
    end;
    AEvent.Status := rsReady;
    LogEvent(AEvent, raOpened);
    Result := Length(LRaw);
    SetLength(LRaw, Result + 1);
    LRaw[Result] := LIsland;
    SetLength(LIndexes, Result + 1);
    BuildLinkIndex(LIsland, LIndexes[Result]);
    SetLength(LGraph.Islands, Result + 1);
    LGraph.Islands[Result] := LIsland;
    LGraph.Islands[Result].Links := nil;
  end;

  function ConditionActive(const AEvent: TReadEvent; const ALink: TIslandLink): Boolean;
  var
    LPosition: Integer;
    LFirst: Integer;
  begin
    if ALink.ExactDistance then
    begin
      if (AEvent.Cause <> rcPrompt) or (ALink.Given = '') or
        (ALink.MaxDistance <= 0) then
      begin
        Exit(False);
      end;
      LPosition := AEvent.Offset - ALink.MaxDistance + 1;
      Exit((LPosition > 0) and
        (LPosition + Length(ALink.Given) - 1 <= AEvent.Offset) and
        (Copy(APrompt, LPosition, Length(ALink.Given)) = ALink.Given));
    end;
    if (ALink.Given = '') or Observed(ALink.Given, '', AHistory) or
      Observed(ALink.Given, '', APartial) then
    begin
      Exit(True);
    end;
    if AEvent.Cause <> rcPrompt then
    begin
      Exit(Pos(ALink.Given, APrompt) > 0);
    end;
    { The prompt hit carries a zero-based byte offset. Do not spend
      retrieval budget on conditions inside or after this very cue. }
    LFirst := 1;
    if ALink.MaxDistance > 0 then
    begin
      LFirst := Max(1, AEvent.Offset - ALink.MaxDistance);
    end;
    LPosition := Pos(ALink.Given, APrompt, LFirst);
    Result := (LPosition > 0) and (LPosition + Length(ALink.Given) - 1 <= AEvent.Offset);
  end;

  procedure Expand(const AEvent: TReadEvent; const AIndex: Integer);
  var
    LNext: TReadEvent;
    LLink: TIslandLink;
    LCount: Integer;
    LFirst: Integer;
    LLast: Integer;
    LMiddle: Integer;
    LPosition: Integer;
  begin
    LNext := Default(TReadEvent);
    LNext.Cause := rcBridge;
    LNext.Parent := AEvent.Island;
    LNext.Depth := AEvent.Depth + 1;
    LFirst := 0;
    LLast := Length(LIndexes[AIndex]);
    while LFirst < LLast do
    begin
      LMiddle := LFirst + (LLast - LFirst) div 2;
      if LIndexes[AIndex][LMiddle].Cue < AEvent.Span then
      begin
        LFirst := LMiddle + 1;
      end
      else
      begin
        LLast := LMiddle;
      end;
    end;
    LPosition := LFirst;
    while (LPosition < Length(LIndexes[AIndex])) and
        (LIndexes[AIndex][LPosition].Cue = AEvent.Span) do
    begin
      if LGraph.Scanned >= LScanCap then
      begin
        LogEvent(LNext, raPruned);
        Exit;
      end;
      Inc(LGraph.Scanned);
      LLink := LRaw[AIndex].Links[LIndexes[AIndex][LPosition].Index];
      Inc(LPosition);
      LNext.Island := LLink.Target;
      LNext.Span := LLink.Value;
      LNext.Weight := AEvent.Weight * Strength(LLink);
      if ((AMask.FromId = AEvent.Island) and (AMask.ToId = LLink.Target)) or
        (LNext.Weight <= 0) or not ConditionActive(AEvent, LLink) then
      begin
        LogEvent(LNext, raInactive);
        Continue;
      end;
      if LUseClouds and (AEvent.Depth = 0) and (AEvent.Weight >= 3.5) then
      begin
        if LLink.Given <> '' then
        begin
          LNext.Weight := 2.5 + Strength(LLink);
        end
        else
        begin
          LNext.Weight := 2.0 + Strength(LLink);
        end;
      end;
      if LGraph.Links >= ALimits.Links then
      begin
        LogEvent(LNext, raPruned);
        Exit;
      end;
      Inc(LGraph.Links);
      LCount := Length(LGraph.Islands[AIndex].Links);
      SetLength(LGraph.Islands[AIndex].Links, LCount + 1);
      LGraph.Islands[AIndex].Links[LCount] := LLink;
      Enqueue(LNext);
    end;
  end;

var
  LEvent: TReadEvent;
  LBest: Integer;
  I: Integer;
begin
  if (AReader = nil) or (ALimits.Probes < 0) or (ALimits.Islands < 0) or
    (ALimits.Links < 0) or (ALimits.Depth < 0) or
    (ACloudLimits.Probes < 0) or (ACloudLimits.Clouds < 0) or
    (ACloudLimits.Transitions < 0) or (ACloudLimits.MaxActiveStates < 0) then
  begin
    raise EArgumentException.Create('Invalid exploration request');
  end;
  if (ACache.Reader <> AReader) or (ACache.ModelId <> AReader.ModelId) or
    (ACache.Revision <> AReader.Revision) then
  begin
    ACache := Default(TExplorationCache);
    ACache.Reader := AReader;
    ACache.ModelId := AReader.ModelId;
    ACache.Revision := AReader.Revision;
  end;
  LGraph := Default(TActivation);
  LGraph.ModelId := AReader.ModelId;
  LGraph.Revision := AReader.Revision;
  LGraph.ReadStatus := rsReady;
  LUseClouds := ACloudLimits.Enabled and AReader.HasClouds;
  if LUseClouds then
  begin
    LGraph.Clouds := MatchClouds(AReader, APrompt, AHistory, APartial,
      ACloudLimits, ACloudMask, ACache.CloudCache);
    if LGraph.Clouds.Unavailable then
    begin
      LGraph.Unavailable := True;
      if (LGraph.ReadStatus = rsReady) or
        (LGraph.Clouds.ReadStatus in [rsDamaged, rsIncompatible]) then
      begin
        LGraph.ReadStatus := LGraph.Clouds.ReadStatus;
      end;
    end;
  end;
  LMaxWidth := Max(1, AReader.MaxSpan);
  LScanCap := Max(Int64(65536), Int64(ALimits.Links) * 32);
  LEventCount := 0;
  LQueue := nil;
  LExpanded := nil;
  LSeen := nil;
  LRaw := nil;
  LFailed := nil;
  LIndexes := nil;
  MatchFrames;
  if LUseClouds then
  begin
    EnqueueCloudHints;
  end;
  while Length(LQueue) > 0 do
  begin
    LBest := 0;
    for I := 1 to High(LQueue) do
    begin
      if HigherPriority(LQueue[I], LQueue[LBest]) then
      begin
        LBest := I;
      end;
    end;
    LEvent := LQueue[LBest];
    Delete(LQueue, LBest, 1);
    SetLength(LExpanded, Length(LExpanded) + 1);
    LExpanded[High(LExpanded)] := LEvent;
    I := OpenIsland(LEvent);
    if I >= 0 then
    begin
      Expand(LEvent, I);
    end;
  end;
  SetLength(LGraph.Events, LEventCount);
  Result := LGraph;
end;

end.
