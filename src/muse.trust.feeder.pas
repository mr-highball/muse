(*
Copyright (c) 2026 mr-highball
SPDX-License-Identifier: LicenseRef-Muse-NC-1.0
Muse - noncommercial research and use with attribution.
Commercial use requires written permission. See LICENSE and NOTICE.md.
*)
unit muse.trust.feeder;

{$mode delphi}
{$H+}

interface

uses
  muse.clouds,
  muse.generation,
  muse.learning,
  muse.model,
  muse.termination,
  muse.trust,
  muse.trust.learning;

type
  TTrustFeedOptions = record
    PromptBytes: Integer;
    LookaheadBytes: Integer;
    Stride: Integer;
    MaxExamples: Int64;
  end;

  TTrustFeedStats = record
    SelectedSources: Integer;
    BytesRead: Int64;
    Examples: Int64;
    EndLabels: Int64;
    CensoredLabels: Int64;
    Frames: Int64;
    Decisions: Int64;
    Gaps: Int64;
    Skipped: Int64;
  end;

  TTrustTrainingResult = record
    Model: TMuseModel;
    Trust: ITrustGraph;
    IslandResult: TLearningResult;
    CloudStats: TCloudLearnStats;
    Feed: TTrustFeedStats;
  end;

function DefaultTrustFeedOptions: TTrustFeedOptions;
procedure FeedTrustSources(const ASources: array of TLearningSource;
  const AOptions: TTrustFeedOptions;
  const AGeneration: TGenerationOptions; const APolicy: TStopPolicy;
  const ALearner: TTrustLearner; out AStats: TTrustFeedStats);
function LearnModelWithTrust(const AModelId, ARevision: String;
  const AFitSources, ACalibrationSources: array of TLearningSource;
  const ALearningLimits: TLearningLimits;
  const ACloudOptions: TCloudLearnOptions;
  const AFeedOptions: TTrustFeedOptions;
  const AGeneration: TGenerationOptions;
  const APolicy: TStopPolicy): TTrustTrainingResult;

implementation

uses
  Classes,
  Math,
  SysUtils,
  muse.lookup;

const
  CMaximumWindowBytes = 16 * 1024 * 1024;
  CReadBlockBytes = 65536;

type
  TSourceIdentities = record
    Ids: array of String;
    Streams: array of TStream;
  end;

function DefaultTrustFeedOptions: TTrustFeedOptions;
begin
  Result := Default(TTrustFeedOptions);
  Result.PromptBytes := 32;
  Result.LookaheadBytes := 16;
  Result.Stride := 16;
  Result.MaxExamples := 100000;
end;

procedure CheckFeedOptions(const AOptions: TTrustFeedOptions);
var
  LWindow: Int64;
begin
  LWindow := Int64(AOptions.PromptBytes) + AOptions.LookaheadBytes +
    AOptions.Stride + 1;
  if (AOptions.PromptBytes < 1) or (AOptions.LookaheadBytes < 1) or
      (AOptions.Stride < 1) or (AOptions.MaxExamples < 1) or
      (LWindow > CMaximumWindowBytes) then
  begin
    raise EArgumentException.Create('Invalid trust feed sampling limits');
  end;
end;

function FindId(const AItems: TSourceIdentities; const AId: String): Boolean;
var
  LIndex: Integer;
begin
  for LIndex := 0 to High(AItems.Ids) do
  begin
    if AItems.Ids[LIndex] = AId then
    begin
      Exit(True);
    end;
  end;
  Result := False;
end;

function FindStream(const AItems: TSourceIdentities;
  const AStream: TStream): Boolean;
var
  LIndex: Integer;
begin
  for LIndex := 0 to High(AItems.Streams) do
  begin
    if AItems.Streams[LIndex] = AStream then
    begin
      Exit(True);
    end;
  end;
  Result := False;
end;

procedure AddIdentities(const ASources: array of TLearningSource;
  var AAll: TSourceIdentities; const ASplit: String);
var
  LIndex: Integer;
  LItem: Integer;
begin
  for LIndex := 0 to High(ASources) do
  begin
    if not ASources[LIndex].Selected then
    begin
      Continue;
    end;
    if (ASources[LIndex].ContentId = '') or
        (ASources[LIndex].Stream = nil) then
    begin
      raise EArgumentException.Create(
        'Selected ' + ASplit + ' sources need an ID and stream');
    end;
    if FindId(AAll, ASources[LIndex].ContentId) or
        FindStream(AAll, ASources[LIndex].Stream) then
    begin
      raise EArgumentException.Create(
        'Training and trust sources must have distinct identities');
    end;
    LItem := Length(AAll.Ids);
    SetLength(AAll.Ids, LItem + 1);
    SetLength(AAll.Streams, LItem + 1);
    AAll.Ids[LItem] := ASources[LIndex].ContentId;
    AAll.Streams[LItem] := ASources[LIndex].Stream;
  end;
end;

procedure CheckSourceIdentities(const AFitSources,
  ACalibrationSources: array of TLearningSource);
var
  LAll: TSourceIdentities;
begin
  LAll := Default(TSourceIdentities);
  AddIdentities(AFitSources, LAll, 'fit');
  AddIdentities(ACalibrationSources, LAll, 'calibration');
end;

function SliceBytes(const ABuffer: RawByteString; const ABufferStart,
  AStart: Int64; const ACount: Integer): RawByteString;
var
  LRelative: Int64;
begin
  LRelative := AStart - ABufferStart;
  if (LRelative < 0) or (LRelative > High(Integer)) then
  begin
    raise EInvalidOpException.Create('Trust feed buffer lost its window');
  end;
  Result := Copy(ABuffer, Integer(LRelative) + 1, ACount);
end;

procedure FeedSource(const ASource: TLearningSource;
  const AOptions: TTrustFeedOptions;
  const AGeneration: TGenerationOptions; const APolicy: TStopPolicy;
  const ALearner: TTrustLearner; var AStats: TTrustFeedStats);
var
  LBuffer: RawByteString;
  LBufferStart: Int64;
  LEnd: Int64;
  LEndKnown: Boolean;
  LExpected: RawByteString;
  LExpectedAvailable: Integer;
  LExpectedStart: Int64;
  LIsEnd: Boolean;
  LNextStart: Int64;
  LPrediction: TTrustPrediction;
  LPrompt: RawByteString;
  LPromptAvailable: Integer;
  LReadBuffer: array of Byte;
  LReadCount: Integer;
  LRelativeTarget: Int64;
  LRequest: Integer;
  LWindowStart: Int64;

  procedure EnsureThrough(const ATarget: Int64);
  var
    LOldLength: Integer;
  begin
    if ATarget < LBufferStart then
    begin
      raise EInvalidOpException.Create('Trust feed target moved backwards');
    end;
    LRelativeTarget := ATarget - LBufferStart;
    while (Length(LBuffer) < LRelativeTarget) and not LEndKnown do
    begin
      LRequest := Integer(Min(Int64(CReadBlockBytes),
        LRelativeTarget - Length(LBuffer)));
      SetLength(LReadBuffer, LRequest);
      LReadCount := ASource.Stream.Read(LReadBuffer[0], LRequest);
      if (LReadCount < 0) or (LReadCount > LRequest) then
      begin
        raise EReadError.Create('Calibration stream returned an invalid byte count');
      end;
      if LReadCount = 0 then
      begin
        LEndKnown := True;
        Break;
      end;
      LOldLength := Length(LBuffer);
      SetLength(LBuffer, LOldLength + LReadCount);
      Move(LReadBuffer[0], LBuffer[LOldLength + 1], LReadCount);
      Inc(AStats.BytesRead, LReadCount);
    end;
  end;

  procedure DiscardBefore(const AOffset: Int64);
  var
    LDrop: Int64;
  begin
    LDrop := Min(Int64(Length(LBuffer)), Max(Int64(0),
      AOffset - LBufferStart));
    if LDrop > 0 then
    begin
      Delete(LBuffer, 1, Integer(LDrop));
      Inc(LBufferStart, LDrop);
    end;
  end;

begin
  LBuffer := '';
  LBufferStart := 0;
  LEndKnown := False;
  LWindowStart := 0;
  while AStats.Examples < AOptions.MaxExamples do
  begin
    EnsureThrough(LWindowStart + AOptions.PromptBytes);
    LEnd := LBufferStart + Length(LBuffer);
    if LEnd <= LWindowStart then
    begin
      Break;
    end;
    LPromptAvailable := Integer(Min(Int64(AOptions.PromptBytes),
      LEnd - LWindowStart));
    LPrompt := SliceBytes(LBuffer, LBufferStart, LWindowStart,
      LPromptAvailable);
    LPrediction := ALearner.Predict(LPrompt, nil, AGeneration, APolicy);
    LExpectedStart := LWindowStart + LPromptAvailable;
    try
      EnsureThrough(LExpectedStart + AOptions.LookaheadBytes + 1);
    except
      ALearner.Discard(LPrediction);
      raise;
    end;
    LEnd := LBufferStart + Length(LBuffer);
    LExpectedAvailable := Integer(Min(Int64(AOptions.LookaheadBytes),
      Max(Int64(0), LEnd - LExpectedStart)));
    LExpected := SliceBytes(LBuffer, LBufferStart, LExpectedStart,
      LExpectedAvailable);
    LIsEnd := LEndKnown and
      (LEnd <= LExpectedStart + AOptions.LookaheadBytes);
    ALearner.Feedback(LPrediction, LExpected, LIsEnd);
    Inc(AStats.Examples);
    if LIsEnd then
    begin
      Inc(AStats.EndLabels);
      Break;
    end;
    Inc(AStats.CensoredLabels);
    LNextStart := LWindowStart + AOptions.Stride;
    if LNextStart <= LWindowStart then
    begin
      raise EIntOverflow.Create('Trust feed offset overflow');
    end;
    LWindowStart := LNextStart;
    DiscardBefore(LWindowStart);
  end;
end;

procedure FeedTrustSources(const ASources: array of TLearningSource;
  const AOptions: TTrustFeedOptions;
  const AGeneration: TGenerationOptions; const APolicy: TStopPolicy;
  const ALearner: TTrustLearner; out AStats: TTrustFeedStats);
var
  LBaseDecisions: Int64;
  LBaseFrames: Int64;
  LBaseGaps: Int64;
  LBaseSkipped: Int64;
  LIds: TSourceIdentities;
  LIndex: Integer;
begin
  CheckFeedOptions(AOptions);
  CheckTrustProviders(APolicy);
  if ALearner = nil then
  begin
    raise EArgumentNilException.Create('Expected a trust learner');
  end;
  LIds := Default(TSourceIdentities);
  AddIdentities(ASources, LIds, 'calibration');
  AStats := Default(TTrustFeedStats);
  LBaseFrames := ALearner.Frames;
  LBaseDecisions := ALearner.Decisions;
  LBaseGaps := ALearner.Gaps;
  LBaseSkipped := ALearner.Skipped;
  for LIndex := 0 to High(ASources) do
  begin
    if not ASources[LIndex].Selected then
    begin
      Continue;
    end;
    Inc(AStats.SelectedSources);
    FeedSource(ASources[LIndex], AOptions, AGeneration, APolicy,
      ALearner, AStats);
    if AStats.Examples >= AOptions.MaxExamples then
    begin
      Break;
    end;
  end;
  AStats.Frames := ALearner.Frames - LBaseFrames;
  AStats.Decisions := ALearner.Decisions - LBaseDecisions;
  AStats.Gaps := ALearner.Gaps - LBaseGaps;
  AStats.Skipped := ALearner.Skipped - LBaseSkipped;
end;

function LearnModelWithTrust(const AModelId, ARevision: String;
  const AFitSources, ACalibrationSources: array of TLearningSource;
  const ALearningLimits: TLearningLimits;
  const ACloudOptions: TCloudLearnOptions;
  const AFeedOptions: TTrustFeedOptions;
  const AGeneration: TGenerationOptions;
  const APolicy: TStopPolicy): TTrustTrainingResult;
var
  LLearner: TTrustLearner;
  LReader: TMemoryModelReader;
  LFit: array of TLearningSource;
  LSource: TLearningSource;
  LCount: Integer;
begin
  Result := Default(TTrustTrainingResult);
  if (AModelId = '') or (ARevision = '') then
  begin
    raise EArgumentException.Create('Expected a model and revision identity');
  end;
  CheckFeedOptions(AFeedOptions);
  CheckSourceIdentities(AFitSources, ACalibrationSources);
  CheckTrustProviders(APolicy);
  { Ordinary LearnModel also hashes unselected sources for provenance.
    A withheld stream must never reach even that step. }
  SetLength(LFit, Length(AFitSources));
  LCount := 0;
  for LSource in AFitSources do
  begin
    if LSource.Selected then
    begin
      LFit[LCount] := LSource;
      Inc(LCount);
    end;
  end;
  SetLength(LFit, LCount);
  Result.Model := LearnModel(LFit, ALearningLimits, ACloudOptions,
    Result.IslandResult, Result.CloudStats);
  LReader := TMemoryModelReader.Create(AModelId, ARevision, Result.Model);
  try
    LLearner := TTrustLearner.Create(LReader);
    try
      FeedTrustSources(ACalibrationSources, AFeedOptions, AGeneration,
        APolicy, LLearner, Result.Feed);
      Result.Trust := LLearner.Snapshot;
    finally
      LLearner.Free;
    end;
  finally
    LReader.Free;
  end;
end;

end.
