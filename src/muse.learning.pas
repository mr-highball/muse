(*
Copyright (c) 2026 mr-highball
SPDX-License-Identifier: LicenseRef-Muse-NC-1.0
Muse - noncommercial research and use with attribution.
Commercial use requires written permission. See LICENSE and NOTICE.md.
*)
unit muse.learning;

{$mode delphi}
{$H+}

interface

uses
  Classes,
  muse.model;

const
  DefaultMaximumSpan = 16;
  DefaultMaximumDistance = 16;
  DefaultMaximumEvidence = 65536;
  DefaultMaximumLinks = 65536;

type
  TLearningSource = record
    ContentId: String;
    Stream: TStream;
    Selected: Boolean;
  end;

  TLearningLimits = record
    MaxSpan: Integer;
    MaxDistance: Integer;
    MaxEvidence: Integer;
    MaxLinks: Integer;
  end;

  TSourceContribution = record
    SourceIndex: Integer;
    ContentId: String;
    SourceDigest: String;
    OccurrenceOrdinal: Int64;
    Offset: Int64;
  end;
  TSourceContributions = array of TSourceContribution;

  TSpanEvidence = record
    Span: RawByteString;
    Count: Int64;
    Contributions: TSourceContributions;
  end;
  TSpanEvidenceList = array of TSpanEvidence;

  { Additive sufficient statistics retained before grouping and conflict
    calculation. They allow selected source results to be merged exactly. }
  TLinkEvidence = record
    Cue: RawByteString;
    Given: RawByteString;
    Value: RawByteString;
    Support: Int64;
    Stops: Int64;
  end;
  TLinkEvidenceList = array of TLinkEvidence;

  TLearningResult = record
    Islands: TMuseIslands;
    Evidence: TSpanEvidenceList;
    LinkEvidence: TLinkEvidenceList;
    SourceLengths: array of Int64;
    SourceDigests: array of String;
    SelectedBytes: Int64;
    SpanObservations: Int64;
    PairObservations: Int64;
    JointObservations: Int64;
    PrunedEvidence: Int64;
    PrunedLinks: Int64;
  end;

  TLinkIntervention = record
    Active: Boolean;
    IslandIndex: Integer;
    LinkIndex: Integer;
    Link: TIslandLink;
  end;

function LearnIslands(const ASources: array of TLearningSource;
  const ALimits: TLearningLimits): TLearningResult;
function MergeLearningResults(const AResults: array of TLearningResult): TLearningResult;
function FindSpanEvidence(const AResult: TLearningResult;
  const ASpan: RawByteString; out AEvidence: TSpanEvidence): Boolean;
function FindIsland(const AIslands: TMuseIslands; const ASpan: RawByteString;
  out AIslandIndex: Integer): Boolean;
function DisableLink(var AIslands: TMuseIslands; const AIslandIndex,
  ALinkIndex: Integer): TLinkIntervention;
procedure RestoreLink(var AIslands: TMuseIslands;
  var AIntervention: TLinkIntervention);

implementation

uses
  SysUtils,
  fpsha256;

type
  TSourceBytes = TBytes;

  { One chain per context bucket. Entries use position + 1 so zero means
    empty. The evidence array retains its original observation order. }
  TContextIndex = record
    Heads: array[0..4095] of Integer;
    Next: array of Integer;
  end;

function EffectiveLimit(const AValue, ADefault: Integer): Integer;
begin
  if AValue = 0 then
  begin
    Result := ADefault;
  end
  else
  begin
    Result := AValue;
  end;
end;

procedure Validate(const ASources: array of TLearningSource;
  const ALimits: TLearningLimits);
var
  LIndex: Integer;
begin
  if (ALimits.MaxSpan < 0) or (ALimits.MaxDistance < 0) or
    (ALimits.MaxEvidence < 0) or (ALimits.MaxLinks < 0) then
  begin
    raise EArgumentException.Create('Learning limits must be nonnegative');
  end;
  for LIndex := 0 to High(ASources) do
  begin
    if ASources[LIndex].Stream = nil then
    begin
      raise EArgumentException.CreateFmt('Source %d has no stream', [LIndex]);
    end;
  end;
end;

function ReadBytes(const AStream: TStream): TBytes;
const
  CChunk = 257;
var
  LBuffer: array[0..CChunk - 1] of Byte;
  LRead: Integer;
  LOffset: Integer;
begin
  Result := nil;
  repeat
    LRead := AStream.Read(LBuffer, SizeOf(LBuffer));
    if (LRead < 0) or (LRead > SizeOf(LBuffer)) then
    begin
      raise EReadError.Create('Invalid source byte count');
    end;
    if LRead > 0 then
    begin
      LOffset := Length(Result);
      SetLength(Result, LOffset + LRead);
      Move(LBuffer[0], Result[LOffset], LRead);
    end;
  until LRead = 0;
end;

function MakeSpan(const ABytes: TBytes; const AOffset, ALength: Integer): RawByteString;
begin
  SetLength(Result, ALength);
  if ALength > 0 then
  begin
    Move(ABytes[AOffset], Result[1], ALength);
  end;
end;

function EvidenceIndex(const AEvidence: TSpanEvidenceList;
  const ASpan: RawByteString): Integer;
var
  LIndex: Integer;
begin
  for LIndex := 0 to High(AEvidence) do
  begin
    if AEvidence[LIndex].Span = ASpan then
    begin
      Exit(LIndex);
    end;
  end;
  Result := -1;
end;

procedure AddEvidence(var AResult: TLearningResult; const ASpan: RawByteString;
  const ASourceIndex: Integer; const AContentId, ASourceDigest: String;
  const AOffset: Int64; const AMaximum: Integer);
var
  LIndex: Integer;
  LContribution: Integer;
begin
  Inc(AResult.SpanObservations);
  LIndex := EvidenceIndex(AResult.Evidence, ASpan);
  if LIndex < 0 then
  begin
    if Length(AResult.Evidence) >= AMaximum then
    begin
      Inc(AResult.PrunedEvidence);
      Exit;
    end;
    LIndex := Length(AResult.Evidence);
    SetLength(AResult.Evidence, LIndex + 1);
    AResult.Evidence[LIndex].Span := ASpan;
  end;
  Inc(AResult.Evidence[LIndex].Count);
  LContribution := Length(AResult.Evidence[LIndex].Contributions);
  SetLength(AResult.Evidence[LIndex].Contributions, LContribution + 1);
  AResult.Evidence[LIndex].Contributions[LContribution].SourceIndex := ASourceIndex;
  AResult.Evidence[LIndex].Contributions[LContribution].ContentId := AContentId;
  AResult.Evidence[LIndex].Contributions[LContribution].SourceDigest :=
    ASourceDigest;
  AResult.Evidence[LIndex].Contributions[LContribution].OccurrenceOrdinal :=
    LContribution;
  AResult.Evidence[LIndex].Contributions[LContribution].Offset := AOffset;
end;

procedure ObserveSpans(var AResult: TLearningResult; const ABytes: TBytes;
  const ASourceIndex: Integer; const AContentId, ASourceDigest: String;
  const AMaximumSpan, AMaximumEvidence: Integer);
var
  LOffset: Integer;
  LLength: Integer;
  LAvailable: Integer;
begin
  for LOffset := 0 to High(ABytes) do
  begin
    LAvailable := Length(ABytes) - LOffset;
    if LAvailable > AMaximumSpan then
    begin
      LAvailable := AMaximumSpan;
    end;
    for LLength := 1 to LAvailable do
    begin
      AddEvidence(AResult, MakeSpan(ABytes, LOffset, LLength), ASourceIndex,
        AContentId, ASourceDigest, LOffset, AMaximumEvidence);
    end;
  end;
end;

function ContextBucket(const ACue, AGiven: RawByteString): Integer;
var
  LIndex: Integer;
begin
  Result := Length(ACue);
  for LIndex := 1 to Length(ACue) do
  begin
    Result := (Result * 31 + Ord(ACue[LIndex])) and 4095;
  end;
  for LIndex := 1 to Length(AGiven) do
  begin
    Result := (Result * 31 + Ord(AGiven[LIndex])) and 4095;
  end;
end;

procedure IndexLink(var AIndex: TContextIndex; const APosition: Integer;
  const ALink: TLinkEvidence);
var
  LBucket: Integer;
begin
  LBucket := ContextBucket(ALink.Cue, ALink.Given);
  SetLength(AIndex.Next, APosition + 1);
  AIndex.Next[APosition] := AIndex.Heads[LBucket];
  AIndex.Heads[LBucket] := APosition + 1;
end;

function LinkCountIndex(const AIndex: TContextIndex; const ACounts: TLinkEvidenceList;
  const ACue, AGiven, AValue: RawByteString): Integer;
var
  LIndex: Integer;
begin
  LIndex := AIndex.Heads[ContextBucket(ACue, AGiven)] - 1;
  while LIndex >= 0 do
  begin
    if (ACounts[LIndex].Cue = ACue) and (ACounts[LIndex].Given = AGiven) and
      (ACounts[LIndex].Value = AValue) then
    begin
      Exit(LIndex);
    end;
    LIndex := AIndex.Next[LIndex] - 1;
  end;
  Result := -1;
end;

procedure AddLinkCount(var AIndex: TContextIndex; var ACounts: TLinkEvidenceList;
  var AResult: TLearningResult;
  const ACue, AGiven, AValue: RawByteString; const AStops: Boolean;
  const AMaximum: Integer);
var
  LIndex: Integer;
begin
  LIndex := LinkCountIndex(AIndex, ACounts, ACue, AGiven, AValue);
  if LIndex < 0 then
  begin
    if Length(ACounts) >= AMaximum then
    begin
      Inc(AResult.PrunedLinks);
      Exit;
    end;
    LIndex := Length(ACounts);
    SetLength(ACounts, LIndex + 1);
    ACounts[LIndex].Cue := ACue;
    ACounts[LIndex].Given := AGiven;
    ACounts[LIndex].Value := AValue;
    IndexLink(AIndex, LIndex, ACounts[LIndex]);
  end;
  Inc(ACounts[LIndex].Support);
  if AStops then
  begin
    Inc(ACounts[LIndex].Stops);
  end;
end;

procedure ObserveLinks(var AIndex: TContextIndex; var ACounts: TLinkEvidenceList;
  var AResult: TLearningResult;
  const ABytes: TBytes; const AMaximumSpan, AMaximumDistance,
  AMaximumLinks: Integer);
var
  I: Integer;
  K: Integer;
  LCueIndex: Integer;
  LGivenIndex: Integer;
  LLength: Integer;
  LLast: Integer;
  LCueStart: Integer;
  LMaximum: Integer;
  LCues: array[0..1] of RawByteString;
  LGivens: array[0..1] of RawByteString;
  LCue: RawByteString;
  LGiven: RawByteString;
  LValue: RawByteString;
begin
  LLast := High(ABytes);
  for K := 1 to LLast do
  begin
    { An empty Given is a local WFC alternative: Cue immediately precedes
      Value. A nonempty Given is bounded earlier context for that same edge. }
    LCues[0] := MakeSpan(ABytes, K - 1, 1);
    if (K >= 4) and (AMaximumSpan >= 4) then
    begin
      LCues[1] := MakeSpan(ABytes, K - 4, 4);
    end
    else
    begin
      LCues[1] := '';
    end;
    for LCueIndex := 0 to High(LCues) do
    begin
      LCue := LCues[LCueIndex];
      if LCue = '' then
      begin
        Continue;
      end;
      LCueStart := K - Length(LCue);
      for LLength := 1 to AMaximumSpan do
      begin
        if K + LLength - 1 > LLast then
        begin
          Break;
        end;
        LValue := MakeSpan(ABytes, K, LLength);
        AddLinkCount(AIndex, ACounts, AResult, LCue, '', LValue,
          K + LLength - 1 = LLast,
          AMaximumLinks);
        Inc(AResult.PairObservations);
        for I := LCueStart - 1 downto 0 do
        begin
          if LCueStart - I > AMaximumDistance then
          begin
            Break;
          end;
          LGivens[0] := MakeSpan(ABytes, I, 1);
          LMaximum := LCueStart - I;
          if LMaximum > AMaximumSpan then
          begin
            LMaximum := AMaximumSpan;
          end;
          if LMaximum >= 4 then
          begin
            LGivens[1] := MakeSpan(ABytes, I, 4);
          end
          else
          begin
            LGivens[1] := '';
          end;
          for LGivenIndex := 0 to High(LGivens) do
          begin
            LGiven := LGivens[LGivenIndex];
            if (LGiven = '') or ((LGivenIndex > 0) and
              (LGiven = LGivens[0])) then
            begin
              Continue;
            end;
            AddLinkCount(AIndex, ACounts, AResult, LCue, LGiven, LValue,
              K + LLength - 1 = LLast, AMaximumLinks);
            Inc(AResult.JointObservations);
          end;
        end;
      end;
    end;
  end;
end;

function FindRoot(var AParents: array of Integer; const AIndex: Integer): Integer;
var
  LCurrent: Integer;
  LParent: Integer;
begin
  LCurrent := AIndex;
  while AParents[LCurrent] <> LCurrent do
  begin
    LCurrent := AParents[LCurrent];
  end;
  Result := LCurrent;
  LCurrent := AIndex;
  while AParents[LCurrent] <> LCurrent do
  begin
    LParent := AParents[LCurrent];
    AParents[LCurrent] := Result;
    LCurrent := LParent;
  end;
end;

procedure Join(var AParents: array of Integer; const ALeft, ARight: Integer);
var
  LLeft: Integer;
  LRight: Integer;
begin
  LLeft := FindRoot(AParents, ALeft);
  LRight := FindRoot(AParents, ARight);
  if LLeft <> LRight then
  begin
    if LLeft < LRight then
    begin
      AParents[LRight] := LLeft;
    end
    else
    begin
      AParents[LLeft] := LRight;
    end;
  end;
end;

procedure BuildGroups(const AEvidence: TSpanEvidenceList;
  const ACounts: TLinkEvidenceList; var AIslands: TMuseIslands;
  var AEvidenceIsland: array of Integer);
var
  LParents: array of Integer;
  LRootIsland: array of Integer;
  LTotals: array of Int64;
  LIndex: Integer;
  LCue: Integer;
  LValue: Integer;
  LRoot: Integer;
  LIsland: Integer;
  LSpan: Integer;
begin
  SetLength(LParents, Length(AEvidence));
  SetLength(LRootIsland, Length(AEvidence));
  SetLength(LTotals, Length(AEvidence));
  for LIndex := 0 to High(AEvidence) do
  begin
    LParents[LIndex] := LIndex;
    LRootIsland[LIndex] := -1;
    AEvidenceIsland[LIndex] := -1;
  end;
  for LIndex := 0 to High(ACounts) do
  begin
    if (ACounts[LIndex].Given = '') and
      (Length(ACounts[LIndex].Value) = 1) then
    begin
      LCue := EvidenceIndex(AEvidence, ACounts[LIndex].Cue);
      if LCue >= 0 then
      begin
        Inc(LTotals[LCue], ACounts[LIndex].Support);
      end;
    end;
  end;
  { Strong recurrent span-to-span predictions form groups. Weak and ambiguous
    observations remain links and never inherit a file or chunk boundary. }
  for LIndex := 0 to High(ACounts) do
  begin
    if (ACounts[LIndex].Given <> '') or
      (Length(ACounts[LIndex].Value) <> 1) then
    begin
      Continue;
    end;
    LCue := EvidenceIndex(AEvidence, ACounts[LIndex].Cue);
    LValue := EvidenceIndex(AEvidence, ACounts[LIndex].Value);
    if (LCue >= 0) and (LValue >= 0) and
      (AEvidence[LCue].Count >= 2) and (AEvidence[LValue].Count >= 2) and
      (ACounts[LIndex].Support >= 2) and (LTotals[LCue] > 0) and
      (ACounts[LIndex].Support * 4 >= LTotals[LCue] * 3) then
    begin
      Join(LParents, LCue, LValue);
    end;
  end;
  for LIndex := 0 to High(AEvidence) do
  begin
    LRoot := FindRoot(LParents, LIndex);
    if LRootIsland[LRoot] < 0 then
    begin
      LIsland := Length(AIslands);
      SetLength(AIslands, LIsland + 1);
      AIslands[LIsland].Id := LIsland + 1;
      LRootIsland[LRoot] := LIsland;
    end;
    AEvidenceIsland[LIndex] := LRootIsland[LRoot];
  end;
  for LIndex := 0 to High(AEvidence) do
  begin
    LIsland := AEvidenceIsland[LIndex];
    LSpan := Length(AIslands[LIsland].Spans);
    SetLength(AIslands[LIsland].Spans, LSpan + 1);
    AIslands[LIsland].Spans[LSpan] := AEvidence[LIndex].Span;
  end;
end;

function ContextTotal(const AIndex: TContextIndex; const ACounts: TLinkEvidenceList;
  const ACue, AGiven: RawByteString): Int64;
var
  LIndex: Integer;
begin
  Result := 0;
  LIndex := AIndex.Heads[ContextBucket(ACue, AGiven)] - 1;
  while LIndex >= 0 do
  begin
    if (Length(ACounts[LIndex].Value) = 1) and
      (ACounts[LIndex].Cue = ACue) and (ACounts[LIndex].Given = AGiven) then
    begin
      Inc(Result, ACounts[LIndex].Support);
    end;
    LIndex := AIndex.Next[LIndex] - 1;
  end;
end;

procedure BuildLinks(const AIndex: TContextIndex; const AEvidence: TSpanEvidenceList;
  const ACounts: TLinkEvidenceList; var AIslands: TMuseIslands;
  const AEvidenceIsland: array of Integer);
var
  LIndex: Integer;
  LSource: Integer;
  LTarget: Integer;
  LLink: Integer;
  LTotal: Int64;
  LCue: Integer;
  LValue: Integer;
begin
  for LIndex := 0 to High(ACounts) do
  begin
    LCue := EvidenceIndex(AEvidence, ACounts[LIndex].Cue);
    LValue := EvidenceIndex(AEvidence, ACounts[LIndex].Value);
    if (LCue < 0) or (LValue < 0) then
    begin
      Continue;
    end;
    LSource := AEvidenceIsland[LCue];
    LTarget := AEvidenceIsland[LValue];
    if (LSource < 0) or (LTarget < 0) then
    begin
      Continue;
    end;
    LLink := Length(AIslands[LSource].Links);
    SetLength(AIslands[LSource].Links, LLink + 1);
    AIslands[LSource].Links[LLink].Target := AIslands[LTarget].Id;
    AIslands[LSource].Links[LLink].Cue := ACounts[LIndex].Cue;
    AIslands[LSource].Links[LLink].Given := ACounts[LIndex].Given;
    AIslands[LSource].Links[LLink].Value := ACounts[LIndex].Value;
    AIslands[LSource].Links[LLink].Support := ACounts[LIndex].Support;
    LTotal := ContextTotal(AIndex, ACounts, ACounts[LIndex].Cue,
      ACounts[LIndex].Given);
    AIslands[LSource].Links[LLink].Conflict := LTotal - ACounts[LIndex].Support;
    AIslands[LSource].Links[LLink].Stops := ACounts[LIndex].Stops;
  end;
end;

function LearnIslands(const ASources: array of TLearningSource;
  const ALimits: TLearningLimits): TLearningResult;
var
  LBytes: TSourceBytes;
  LDigest: AnsiString;
  LIndex: TContextIndex;
  LCounts: TLinkEvidenceList;
  LEvidenceIsland: array of Integer;
  LMaximumSpan: Integer;
  LMaximumDistance: Integer;
  LMaximumEvidence: Integer;
  LMaximumLinks: Integer;
  LSource: Integer;
begin
  Result := Default(TLearningResult);
  LIndex := Default(TContextIndex);
  Validate(ASources, ALimits);
  LMaximumSpan := EffectiveLimit(ALimits.MaxSpan, DefaultMaximumSpan);
  LMaximumDistance := EffectiveLimit(ALimits.MaxDistance,
    DefaultMaximumDistance);
  LMaximumEvidence := EffectiveLimit(ALimits.MaxEvidence,
    DefaultMaximumEvidence);
  LMaximumLinks := EffectiveLimit(ALimits.MaxLinks, DefaultMaximumLinks);
  if LMaximumSpan > DefaultMaximumSpan then
  begin
    raise EArgumentException.CreateFmt('MaxSpan exceeds %d',
      [DefaultMaximumSpan]);
  end;
  SetLength(Result.SourceDigests, Length(ASources));
  SetLength(Result.SourceLengths, Length(ASources));
  for LSource := 0 to High(ASources) do
  begin
    LBytes := ReadBytes(ASources[LSource].Stream);
    Result.SourceLengths[LSource] := Length(LBytes);
    TSHA256.DigestHexa(LBytes, LDigest);
    Result.SourceDigests[LSource] := LowerCase(LDigest);
    if not ASources[LSource].Selected then
    begin
      Continue;
    end;
    Inc(Result.SelectedBytes, Length(LBytes));
    ObserveSpans(Result, LBytes, LSource,
      ASources[LSource].ContentId, Result.SourceDigests[LSource],
      LMaximumSpan, LMaximumEvidence);
    ObserveLinks(LIndex, LCounts, Result, LBytes, LMaximumSpan,
      LMaximumDistance, LMaximumLinks);
  end;
  SetLength(LEvidenceIsland, Length(Result.Evidence));
  BuildGroups(Result.Evidence, LCounts, Result.Islands, LEvidenceIsland);
  BuildLinks(LIndex, Result.Evidence, LCounts, Result.Islands, LEvidenceIsland);
  Result.LinkEvidence := LCounts;
end;

function MergeLearningResults(const AResults: array of TLearningResult): TLearningResult;
var
  LEvidenceIsland: array of Integer;
  LResultIndex: Integer;
  LSourceBase: Integer;
  LSource: Integer;
  LEvidence: Integer;
  LContribution: Integer;
  LTargetEvidence: Integer;
  LTargetContribution: Integer;
  LLink: Integer;
  LTargetLink: Integer;
  LIndex: TContextIndex;
begin
  Result := Default(TLearningResult);
  LIndex := Default(TContextIndex);
  LSourceBase := 0;
  for LResultIndex := 0 to High(AResults) do
  begin
    if (AResults[LResultIndex].PrunedEvidence <> 0) or
      (AResults[LResultIndex].PrunedLinks <> 0) then
    begin
      raise EInvalidOperation.Create('Cannot exactly merge pruned learning results');
    end;
    for LSource := 0 to High(AResults[LResultIndex].SourceLengths) do
    begin
      SetLength(Result.SourceDigests, Length(Result.SourceDigests) + 1);
      if LSource < Length(AResults[LResultIndex].SourceDigests) then
      begin
        Result.SourceDigests[High(Result.SourceDigests)] :=
          AResults[LResultIndex].SourceDigests[LSource];
      end;
      SetLength(Result.SourceLengths, Length(Result.SourceLengths) + 1);
      Result.SourceLengths[High(Result.SourceLengths)] :=
        AResults[LResultIndex].SourceLengths[LSource];
    end;
    Inc(Result.SelectedBytes, AResults[LResultIndex].SelectedBytes);
    Inc(Result.SpanObservations, AResults[LResultIndex].SpanObservations);
    Inc(Result.PairObservations, AResults[LResultIndex].PairObservations);
    Inc(Result.JointObservations, AResults[LResultIndex].JointObservations);
    for LEvidence := 0 to High(AResults[LResultIndex].Evidence) do
    begin
      LTargetEvidence := EvidenceIndex(Result.Evidence,
        AResults[LResultIndex].Evidence[LEvidence].Span);
      if LTargetEvidence < 0 then
      begin
        LTargetEvidence := Length(Result.Evidence);
        SetLength(Result.Evidence, LTargetEvidence + 1);
        Result.Evidence[LTargetEvidence].Span :=
          AResults[LResultIndex].Evidence[LEvidence].Span;
      end;
      Inc(Result.Evidence[LTargetEvidence].Count,
        AResults[LResultIndex].Evidence[LEvidence].Count);
      for LContribution := 0 to
        High(AResults[LResultIndex].Evidence[LEvidence].Contributions) do
      begin
        LTargetContribution :=
          Length(Result.Evidence[LTargetEvidence].Contributions);
        SetLength(Result.Evidence[LTargetEvidence].Contributions,
          LTargetContribution + 1);
        Result.Evidence[LTargetEvidence].Contributions[LTargetContribution] :=
          AResults[LResultIndex].Evidence[LEvidence].Contributions[LContribution];
        Inc(Result.Evidence[LTargetEvidence].Contributions[
          LTargetContribution].SourceIndex, LSourceBase);
        Result.Evidence[LTargetEvidence].Contributions[
          LTargetContribution].OccurrenceOrdinal := LTargetContribution;
      end;
    end;
    for LLink := 0 to High(AResults[LResultIndex].LinkEvidence) do
    begin
      LTargetLink := LinkCountIndex(LIndex, Result.LinkEvidence,
        AResults[LResultIndex].LinkEvidence[LLink].Cue,
        AResults[LResultIndex].LinkEvidence[LLink].Given,
        AResults[LResultIndex].LinkEvidence[LLink].Value);
      if LTargetLink < 0 then
      begin
        LTargetLink := Length(Result.LinkEvidence);
        SetLength(Result.LinkEvidence, LTargetLink + 1);
        Result.LinkEvidence[LTargetLink].Cue :=
          AResults[LResultIndex].LinkEvidence[LLink].Cue;
        Result.LinkEvidence[LTargetLink].Given :=
          AResults[LResultIndex].LinkEvidence[LLink].Given;
        Result.LinkEvidence[LTargetLink].Value :=
          AResults[LResultIndex].LinkEvidence[LLink].Value;
        IndexLink(LIndex, LTargetLink, Result.LinkEvidence[LTargetLink]);
      end;
      Inc(Result.LinkEvidence[LTargetLink].Support,
        AResults[LResultIndex].LinkEvidence[LLink].Support);
      Inc(Result.LinkEvidence[LTargetLink].Stops,
        AResults[LResultIndex].LinkEvidence[LLink].Stops);
    end;
    Inc(LSourceBase, Length(AResults[LResultIndex].SourceLengths));
  end;
  SetLength(LEvidenceIsland, Length(Result.Evidence));
  BuildGroups(Result.Evidence, Result.LinkEvidence, Result.Islands,
    LEvidenceIsland);
  BuildLinks(LIndex, Result.Evidence, Result.LinkEvidence, Result.Islands,
    LEvidenceIsland);
end;

function FindSpanEvidence(const AResult: TLearningResult;
  const ASpan: RawByteString; out AEvidence: TSpanEvidence): Boolean;
var
  LIndex: Integer;
begin
  LIndex := EvidenceIndex(AResult.Evidence, ASpan);
  Result := LIndex >= 0;
  if Result then
  begin
    AEvidence := AResult.Evidence[LIndex];
  end
  else
  begin
    AEvidence := Default(TSpanEvidence);
  end;
end;

function FindIsland(const AIslands: TMuseIslands; const ASpan: RawByteString;
  out AIslandIndex: Integer): Boolean;
var
  LIsland: Integer;
  LSpan: Integer;
begin
  for LIsland := 0 to High(AIslands) do
  begin
    for LSpan := 0 to High(AIslands[LIsland].Spans) do
    begin
      if AIslands[LIsland].Spans[LSpan] = ASpan then
      begin
        AIslandIndex := LIsland;
        Exit(True);
      end;
    end;
  end;
  AIslandIndex := -1;
  Result := False;
end;

function DisableLink(var AIslands: TMuseIslands; const AIslandIndex,
  ALinkIndex: Integer): TLinkIntervention;
begin
  if (AIslandIndex < 0) or (AIslandIndex > High(AIslands)) or
    (ALinkIndex < 0) or (ALinkIndex > High(AIslands[AIslandIndex].Links)) then
  begin
    raise EArgumentOutOfRangeException.Create('Link intervention is out of range');
  end;
  AIslands := Copy(AIslands);
  AIslands[AIslandIndex].Links := Copy(AIslands[AIslandIndex].Links);
  Result := Default(TLinkIntervention);
  Result.Active := True;
  Result.IslandIndex := AIslandIndex;
  Result.LinkIndex := ALinkIndex;
  Result.Link := AIslands[AIslandIndex].Links[ALinkIndex];
  AIslands[AIslandIndex].Links[ALinkIndex].Support := 0;
  AIslands[AIslandIndex].Links[ALinkIndex].Conflict := 0;
  AIslands[AIslandIndex].Links[ALinkIndex].Stops := 0;
end;

procedure RestoreLink(var AIslands: TMuseIslands;
  var AIntervention: TLinkIntervention);
begin
  if not AIntervention.Active then
  begin
    raise EInvalidOperation.Create('Link intervention is not active');
  end;
  if (AIntervention.IslandIndex < 0) or
    (AIntervention.IslandIndex > High(AIslands)) or
    (AIntervention.LinkIndex < 0) or
    (AIntervention.LinkIndex >
      High(AIslands[AIntervention.IslandIndex].Links)) then
  begin
    raise EInvalidOperation.Create('Link intervention target changed');
  end;
  AIslands[AIntervention.IslandIndex].Links[AIntervention.LinkIndex] :=
    AIntervention.Link;
  AIntervention.Active := False;
end;

end.
