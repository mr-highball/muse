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
    Limited: Boolean;
    Unavailable: Boolean;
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
  LGraph: TActivation;
  LQueue: TReadEvents;
  LVisited: array of Cardinal;

  procedure LogEvent(const AEvent: TReadEvent; const AAction: TReadAction);
  var
    LIndex: Integer;
  begin
    LIndex := Length(LGraph.Events);
    SetLength(LGraph.Events, LIndex + 1);
    LGraph.Events[LIndex] := AEvent;
    LGraph.Events[LIndex].Action := AAction;
    if AAction = raUnavailable then
    begin
      LGraph.Unavailable := True;
    end;
    if AAction = raPruned then
    begin
      LGraph.Limited := True;
    end;
  end;

  procedure Enqueue(const AEvent: TReadEvent);
  var
    LId: Cardinal;
    LIndex: Integer;
  begin
    for LId in LVisited do
    begin
      if LId = AEvent.Island then
      begin
        LogEvent(AEvent, raReused);
        Exit;
      end;
    end;
    for LIndex := 0 to High(LQueue) do
    begin
      if LQueue[LIndex].Island = AEvent.Island then
      begin
        if AEvent.Weight > LQueue[LIndex].Weight then
        begin
          LQueue[LIndex] := AEvent;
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

  procedure Match(const ABytes: RawByteString; const ACause: TReadCause; const AFrame: Integer);
  var
    LEvent: TReadEvent;
    LEnd: Integer;
    LWidth: Integer;
  begin
    LEvent := Default(TReadEvent);
    LEvent.Cause := ACause;
    LEvent.Frame := AFrame;
    LEvent.Weight := 1;
    { Visit suffixes first. Keep all overlapping matches and their byte offsets. }
    for LEnd := Length(ABytes) downto 1 do
    begin
      for LWidth := Min(AReader.MaxSpan, LEnd) downto 1 do
      begin
        LEvent.Offset := LEnd - LWidth;
        LEvent.Island := 0;
        if LGraph.Probes >= ALimits.Probes then
        begin
          LEvent.Span := '';
          LogEvent(LEvent, raPruned);
          Exit;
        end;
        LEvent.Span := Copy(ABytes, LEvent.Offset + 1, LWidth);
        Inc(LGraph.Probes);
        LEvent.Status := AReader.FindSpan(LEvent.Span, LEvent.Island);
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
      end;
    end;
  end;

  function Active(const ASpan: RawByteString): Boolean;
  begin
    Result := Observed(ASpan, APrompt, AHistory) or Observed(ASpan, '', APartial);
  end;

  procedure Expand(const AEvent: TReadEvent; const AIsland: TMuseIsland);
  var
    LLink: TIslandLink;
    LNext: TReadEvent;
    LAllowed: TIslandLinks;
    LCount: Integer;
    LIndex: Integer;
  begin
    LIndex := Length(LGraph.Islands);
    SetLength(LGraph.Islands, LIndex + 1);
    LGraph.Islands[LIndex] := AIsland;
    LAllowed := nil;
    LCount := 0;
    LNext := Default(TReadEvent);
    LNext.Cause := rcBridge;
    LNext.Parent := AIsland.Id;
    LNext.Depth := AEvent.Depth + 1;
    for LLink in AIsland.Links do
    begin
      if LGraph.Links >= ALimits.Links then
      begin
        LNext.Island := 0;
        LNext.Span := '';
        LogEvent(LNext, raPruned);
        Break;
      end;
      Inc(LGraph.Links);
      LNext.Island := LLink.Target;
      LNext.Span := LLink.Value;
      LNext.Weight := AEvent.Weight * Strength(LLink);
      if ((AMask.FromId = AIsland.Id) and (AMask.ToId = LLink.Target)) or
        (LNext.Weight <= 0) or not Active(LLink.Given) or
        ((AEvent.Span <> LLink.Cue) and not Active(LLink.Cue)) then
      begin
        LogEvent(LNext, raInactive);
        Continue;
      end;
      if LCount = Length(LAllowed) then
      begin
        SetLength(LAllowed, Max(4, LCount * 2));
      end;
      LAllowed[LCount] := LLink;
      Inc(LCount);
      Enqueue(LNext);
    end;
    SetLength(LAllowed, LCount);
    { Replace only the borrowed record copy. The reader's links stay immutable. }
    LGraph.Islands[LIndex].Links := LAllowed;
  end;

var
  LIndex: Integer;
  LBest: Integer;
  LEvent: TReadEvent;
  LIsland: TMuseIsland;
begin
  if (AReader = nil) or (ALimits.Probes < 0) or (ALimits.Islands < 0) or
    (ALimits.Links < 0) or (ALimits.Depth < 0) then
  begin
    raise EArgumentException.Create('Invalid exploration request');
  end;
  LGraph := Default(TActivation);
  LGraph.ModelId := AReader.ModelId;
  LGraph.Revision := AReader.Revision;
  LQueue := nil;
  LVisited := nil;
  Match(APrompt, rcPrompt, 0);
  for LIndex := High(APartial) downto 0 do
  begin
    Match(APartial[LIndex], rcOutput, LIndex);
  end;
  for LIndex := High(AHistory) downto 0 do
  begin
    Match(AHistory[LIndex], rcHistory, LIndex);
  end;
  while Length(LQueue) > 0 do
  begin
    LBest := 0;
    for LIndex := 1 to High(LQueue) do
    begin
      if LQueue[LIndex].Weight > LQueue[LBest].Weight then
      begin
        LBest := LIndex;
      end;
    end;
    LEvent := LQueue[LBest];
    Delete(LQueue, LBest, 1);
    if LGraph.Reads >= ALimits.Islands then
    begin
      LogEvent(LEvent, raPruned);
      Continue;
    end;
    Inc(LGraph.Reads);
    SetLength(LVisited, LGraph.Reads);
    LVisited[High(LVisited)] := LEvent.Island;
    LEvent.Status := AReader.ReadIsland(LEvent.Island, LIsland);
    if LEvent.Status = rsReady then
    begin
      LogEvent(LEvent, raOpened);
      Expand(LEvent, LIsland);
    end
    else
    begin
      LogEvent(LEvent, raUnavailable);
    end;
  end;
  Result := LGraph;
end;

end.
