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
  muse.model;

type
  TLookupLimits = record
    Probes: Integer;
    Islands: Integer;
    Links: Integer;
    Depth: Integer;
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
  end;

  { Query-local ablation. Zero FromId leaves every bridge enabled. }
  TBridgeMask = record
    FromId: Cardinal;
    ToId: Cardinal;
  end;

function DefaultLookupLimits: TLookupLimits;
function Explore(const AReader: TMuseReader; const APrompt: RawByteString;
  const AHistory, APartial: TMuseSpans; const ALimits: TLookupLimits;
  const AMask: TBridgeMask): TActivation;

function ExploreCached(const AReader: TMuseReader; const APrompt: RawByteString;
  const AHistory, APartial: TMuseSpans; const ALimits: TLookupLimits;
  const AMask: TBridgeMask; var ACache: TExplorationCache): TActivation;

implementation

uses
  SysUtils,
  Math,
  muse.evaluation;

function DefaultLookupLimits: TLookupLimits;
begin
  Result.Probes := 1024;
  Result.Islands := 64;
  Result.Links := 4096;
  Result.Depth := 3;
end;

function Explore(const AReader: TMuseReader; const APrompt: RawByteString;
  const AHistory, APartial: TMuseSpans; const ALimits: TLookupLimits;
  const AMask: TBridgeMask): TActivation;
var
  LCache: TExplorationCache;
begin
  LCache := Default(TExplorationCache);
  Result := ExploreCached(AReader, APrompt, AHistory, APartial, ALimits, AMask, LCache);
end;

function ExploreCached(const AReader: TMuseReader; const APrompt: RawByteString;
  const AHistory, APartial: TMuseSpans; const ALimits: TLookupLimits;
  const AMask: TBridgeMask; var ACache: TExplorationCache): TActivation;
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
        if (AEvent.Depth < LQueue[I].Depth) or
          ((AEvent.Depth = LQueue[I].Depth) and (AEvent.Weight > LQueue[I].Weight)) then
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
    repeat
      LWork := NextMatch(LCursors[0], rcPrompt, LPrompt);
      LWork := NextMatch(LCursors[1], rcOutput, APartial) or LWork;
      LWork := NextMatch(LCursors[2], rcHistory, AHistory) or LWork;
    until not LWork;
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
    (ALimits.Links < 0) or (ALimits.Depth < 0) then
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
  while Length(LQueue) > 0 do
  begin
    LBest := 0;
    for I := 1 to High(LQueue) do
    begin
      if (LQueue[I].Depth < LQueue[LBest].Depth) or
        ((LQueue[I].Depth = LQueue[LBest].Depth) and
        (LQueue[I].Weight > LQueue[LBest].Weight)) then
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
