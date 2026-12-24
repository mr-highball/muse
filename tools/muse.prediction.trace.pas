(*
Copyright (c) 2026 mr-highball
SPDX-License-Identifier: LicenseRef-Muse-NC-1.0
Muse - noncommercial research and use with attribution.
Commercial use requires written permission. See LICENSE and NOTICE.md.
*)
unit muse.prediction.trace;

{$mode delphi}
{$H+}

interface

uses
  muse.model,
  muse.generation;

const
  TraceHeader =
    'stage'#9'expected'#9'cue'#9'root_expected'#9'root_support'#9 +
    'root_status'#9'active_expected'#9'active_support'#9 +
    'reachable_tier_expected'#9'reachable_tier_support'#9 +
    'active_candidates'#9'pruned_events'#9'unavailable_events'#9 +
    'reply_has_candidate'#9'reply_first'#9'reason'#9'budget'#9 +
    'lookup_limited';

function TracePrediction(const AReader: TMuseReader;
  const APrompt: RawByteString; const AExpected: Byte;
  const AOptions: TGenerationOptions; const AReply: TReplyGraph): String;

implementation

uses
  SysUtils,
  Math,
  muse.lookup,
  muse.evaluation;

function ByteHex(const AValue: Byte): String;
begin
  Result := IntToHex(AValue, 2);
end;

function SpanHex(const AValue: RawByteString): String;
var
  LIndex: Integer;
begin
  Result := '';
  for LIndex := 1 to Length(AValue) do
  begin
    Result := Result + IntToHex(Ord(AValue[LIndex]), 2);
  end;
end;

function BooleanText(const AValue: Boolean): String;
begin
  if AValue then
  begin
    Result := '1';
  end
  else
  begin
    Result := '0';
  end;
end;

function ReadStatusText(const AStatus: TReadStatus): String;
const
  CNames: array[TReadStatus] of String = (
    'missing', 'ready', 'unavailable', 'damaged', 'incompatible'
  );
begin
  Result := CNames[AStatus];
end;

function GenerationReasonText(const AReason: TGenerationReason): String;
const
  CNames: array[TGenerationReason] of String = (
    'no-evidence', 'complete', 'budget', 'contradiction', 'repeated',
    'unavailable', 'incompatible'
  );
begin
  Result := CNames[AReason];
end;

function GenerationBudgetText(const ABudget: TGenerationBudget): String;
const
  CNames: array[TGenerationBudget] of String = (
    'none', 'bytes', 'rounds', 'backtracks', 'lookup', 'extent'
  );
begin
  Result := CNames[ABudget];
end;

function StartsWithExpected(const AValue: RawByteString;
  const AExpected: Byte): Boolean;
begin
  Result := (Length(AValue) > 0) and (Ord(AValue[1]) = AExpected);
end;

function FindExpected(const APredictions: TPredictions;
  const AExpected: Byte; out ASupport: Int64): Boolean;
var
  LPrediction: TPrediction;
begin
  Result := False;
  ASupport := 0;
  for LPrediction in APredictions do
  begin
    if StartsWithExpected(LPrediction.Link.Value, AExpected) then
    begin
      Result := True;
      ASupport := ASupport + LPrediction.Link.Support;
    end;
  end;
end;

function WorseStatus(const ALeft, ARight: TReadStatus): TReadStatus;
const
  CSeverity: array[TReadStatus] of Integer = (0, 1, 2, 3, 4);
begin
  if CSeverity[ARight] > CSeverity[ALeft] then
  begin
    Result := ARight;
  end
  else
  begin
    Result := ALeft;
  end;
end;

function HasIsland(const AIslands: TMuseIslands; const AId: Cardinal): Boolean;
var
  LIsland: TMuseIsland;
begin
  for LIsland in AIslands do
  begin
    if LIsland.Id = AId then
    begin
      Exit(True);
    end;
  end;
  Result := False;
end;

function ContainsValue(const AValues: TMuseSpans;
  const AValue: RawByteString): Boolean;
var
  LValue: RawByteString;
begin
  for LValue in AValues do
  begin
    if LValue = AValue then
    begin
      Exit(True);
    end;
  end;
  Result := False;
end;

function UnconditionedDomain(const AIslands: TMuseIslands;
  const ACue: RawByteString): TMuseSpans;
var
  LIsland: TMuseIsland;
  LLink: TIslandLink;
begin
  Result := nil;
  for LIsland in AIslands do
  begin
    for LLink in LIsland.Links do
    begin
      if (LLink.Cue = ACue) and (LLink.Given = '') and
        not ContainsValue(Result, LLink.Value) then
      begin
        SetLength(Result, Length(Result) + 1);
        Result[High(Result)] := LLink.Value;
      end;
    end;
  end;
end;

function ReachableTier(const AIslands: TMuseIslands;
  const APredictions: TPredictions): TPredictions;
var
  LCount: Integer;
  LDomain: TMuseSpans;
  LEnd: Integer;
  LIndex: Integer;
  LStart: Integer;
begin
  Result := nil;
  LStart := 0;
  while LStart < Length(APredictions) do
  begin
    LDomain := UnconditionedDomain(AIslands,
      APredictions[LStart].Link.Cue);
    LEnd := LStart + 1;
    while (LEnd < Length(APredictions)) and
      (APredictions[LEnd].Link.Cue = APredictions[LStart].Link.Cue) and
      (APredictions[LEnd].Link.Given = APredictions[LStart].Link.Given) do
    begin
      Inc(LEnd);
    end;
    LCount := 0;
    for LIndex := LStart to LEnd - 1 do
    begin
      if ContainsValue(LDomain, APredictions[LIndex].Link.Value) and
        HasIsland(AIslands, APredictions[LIndex].Link.Target) then
      begin
        SetLength(Result, LCount + 1);
        Result[LCount] := APredictions[LIndex];
        Inc(LCount);
      end;
    end;
    if LCount > 0 then
    begin
      Exit;
    end;
    LStart := LEnd;
  end;
end;

function RootEvidence(const AReader: TMuseReader;
  const APrompt: RawByteString; const AExpected: Byte;
  out ACue: RawByteString; out ASupport: Int64;
  out AStatus: TReadStatus): Boolean;
var
  LId: Cardinal;
  LIsland: TMuseIsland;
  LIslands: TMuseIslands;
  LPredictions: TPredictions;
  LStatus: TReadStatus;
  LPrediction: TPrediction;
  LQuery: RawByteString;
  LSupport: Int64;
  LWidth: Integer;
begin
  Result := False;
  ACue := '';
  ASupport := 0;
  AStatus := rsMissing;
  for LWidth := Min(AReader.MaxSpan, Length(APrompt)) downto 1 do
  begin
    LQuery := Copy(APrompt, Length(APrompt) - LWidth + 1, LWidth);
    LStatus := AReader.FindSpan(LQuery, LId);
    AStatus := WorseStatus(AStatus, LStatus);
    if LStatus <> rsReady then
    begin
      Continue;
    end;
    LStatus := AReader.ReadIsland(LId, LIsland);
    if LStatus <> rsReady then
    begin
      AStatus := WorseStatus(AStatus, LStatus);
      Continue;
    end;
    SetLength(LIslands, 1);
    LIslands[0] := LIsland;
    LPredictions := PredictWithBackoff(LIslands, APrompt, nil,
      Length(APrompt));
    LSupport := 0;
    for LPrediction in LPredictions do
    begin
      if (LPrediction.Link.Cue = LQuery) and
        StartsWithExpected(LPrediction.Link.Value, AExpected) then
      begin
        Inc(LSupport, LPrediction.Link.Support);
      end;
    end;
    if LSupport > 0 then
    begin
      ACue := LQuery;
      ASupport := LSupport;
      Exit(True);
    end;
  end;
end;

function TracePrediction(const AReader: TMuseReader;
  const APrompt: RawByteString; const AExpected: Byte;
  const AOptions: TGenerationOptions; const AReply: TReplyGraph): String;
var
  LActivation: TActivation;
  LActiveExpected: Boolean;
  LActiveSupport: Int64;
  LBackoff: TPredictions;
  LCue: RawByteString;
  LEvent: TReadEvent;
  LPruned: Integer;
  LRootExpected: Boolean;
  LRootStatus: TReadStatus;
  LRootSupport: Int64;
  LStage: String;
  LTier: TPredictions;
  LTierExpected: Boolean;
  LTierSupport: Int64;
  LUnavailable: Integer;
  LReplyFirst: String;
begin
  if AReader = nil then
  begin
    raise EArgumentNilException.Create('Prediction trace reader is nil');
  end;

  LRootExpected := RootEvidence(AReader, APrompt, AExpected, LCue,
    LRootSupport, LRootStatus);
  LActivation := Explore(AReader, APrompt, nil, nil, AOptions.Lookup,
    AOptions.Mask, AOptions.CloudLookup, AOptions.CloudMask);
  LBackoff := PredictWithBackoff(LActivation.Islands, APrompt, nil,
    Length(APrompt));
  if AOptions.CloudLookup.Enabled and
    (Length(LActivation.Clouds.Clouds) > 0) and (Length(LBackoff) > 0) then
  begin
    ApplyCloudScores(LActivation.Islands, LActivation.Clouds,
      Length(APrompt), AOptions.CloudMask,
      AOptions.CloudLookup.UseSpatialBias, LBackoff);
  end;
  LActiveExpected := FindExpected(LBackoff, AExpected, LActiveSupport);
  LTier := ReachableTier(LActivation.Islands, LBackoff);
  LTierExpected := FindExpected(LTier, AExpected, LTierSupport);

  LPruned := 0;
  LUnavailable := 0;
  for LEvent in LActivation.Events do
  begin
    Inc(LPruned, Ord(LEvent.Action = raPruned));
    Inc(LUnavailable, Ord(LEvent.Action = raUnavailable));
  end;

  if AReply.HasCandidate and StartsWithExpected(AReply.Output, AExpected) then
  begin
    LStage := 'hit';
  end
  else if AReply.Diagnostics.LookupUnavailable or LActivation.Unavailable or
    (AReply.Reason in [grUnavailable, grIncompatible]) then
  begin
    LStage := 'reader';
  end
  else if LActiveExpected and not LTierExpected then
  begin
    LStage := 'tier';
  end
  else if LActiveExpected then
  begin
    LStage := 'selection';
  end
  else if LRootExpected then
  begin
    LStage := 'lookup';
  end
  else
  begin
    { This is bounded evidence. It means no applicable expected link was found
      through a suffix root, not that the full model contains no such link. }
    LStage := 'no-model-link';
  end;

  if AReply.HasCandidate and (Length(AReply.Output) > 0) then
  begin
    LReplyFirst := ByteHex(Ord(AReply.Output[1]));
  end
  else
  begin
    LReplyFirst := '-';
  end;
  Result := LStage + #9 + ByteHex(AExpected) + #9 + SpanHex(LCue) + #9 +
    BooleanText(LRootExpected) + #9 + IntToStr(LRootSupport) + #9 +
    ReadStatusText(LRootStatus) + #9 + BooleanText(LActiveExpected) + #9 +
    IntToStr(LActiveSupport) + #9 + BooleanText(LTierExpected) + #9 +
    IntToStr(LTierSupport) + #9 + IntToStr(Length(LBackoff)) + #9 +
    IntToStr(LPruned) + #9 + IntToStr(LUnavailable) + #9 +
    BooleanText(AReply.HasCandidate) + #9 + LReplyFirst + #9 +
    GenerationReasonText(AReply.Reason) + #9 +
    GenerationBudgetText(AReply.Diagnostics.Budget) + #9 +
    BooleanText(AReply.Diagnostics.LookupLimited);
end;

end.
