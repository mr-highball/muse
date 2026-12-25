(*
Copyright (c) 2026 mr-highball
SPDX-License-Identifier: LicenseRef-Muse-NC-1.0
Muse - noncommercial research and use with attribution.
Commercial use requires written permission. See LICENSE and NOTICE.md.
*)
unit muse.revisions.learning;

{$mode delphi}
{$H+}

interface

uses
  muse.learning,
  muse.model,
  muse.revisions;

type
  TLearningRevisionBuilder = class(TRevisionBuilder)
  private
    FLimits: TLearningLimits;
    FCloudOptions: TCloudLearnOptions;
    FCacheIds: array of String;
    FCacheDigests: array of String;
    FCacheResult: TLearningResult;
    FCacheValid: Boolean;
    function CachedPrefix(const ASources: TRevisionSources): Integer;
    procedure Remember(const ASources: TRevisionSources;
      const AResult: TLearningResult);
  public
    constructor Create(const ALimits: TLearningLimits); overload;
    constructor Create(const ALimits: TLearningLimits;
      const ACloudOptions: TCloudLearnOptions); overload;
    function Fingerprint: String; override;
    function Build(const ASources: TRevisionSources; const AMode: TStageMode;
      const AControl: IRevisionBuildControl; out AIslands: TMuseIslands;
      out AStats: TRevisionBuildStats; out AError: String): Boolean; override;
    function BuildModel(const ASources: TRevisionSources;
      const AMode: TStageMode; const AControl: IRevisionBuildControl;
      out AModel: TMuseModel; out AStats: TRevisionBuildStats;
      out AError: String): Boolean; override;
  end;

implementation

uses
  argo.hash,
  Classes,
  SysUtils,
  muse.clouds;

const
  CMaximumCachedSelectionBytes = 8 * 1024 * 1024;

constructor TLearningRevisionBuilder.Create(const ALimits: TLearningLimits);
begin
  inherited Create;
  FLimits := EffectiveLearningLimits(ALimits);
  FCloudOptions := Default(TCloudLearnOptions);
end;

constructor TLearningRevisionBuilder.Create(const ALimits: TLearningLimits;
  const ACloudOptions: TCloudLearnOptions);
begin
  inherited Create;
  FLimits := EffectiveLearningLimits(ALimits);
  if ACloudOptions.Enabled then
  begin
    FCloudOptions := EffectiveCloudLearnOptions(ACloudOptions);
  end
  else
  begin
    FCloudOptions := Default(TCloudLearnOptions);
  end;
end;

function TLearningRevisionBuilder.Fingerprint: String;
begin
  Result := LearningVersion + ':span=' + IntToStr(FLimits.MaxSpan) +
    ':distance=' + IntToStr(FLimits.MaxDistance) + ':evidence=' +
    IntToStr(FLimits.MaxEvidence) + ':links=' + IntToStr(FLimits.MaxLinks) +
    ':provenance=' + IntToStr(FLimits.MaxProvenance);
  if FCloudOptions.Enabled then
  begin
    Result := Result + ':' + CloudOptionsFingerprint(FCloudOptions);
  end;
end;

function TLearningRevisionBuilder.CachedPrefix(
  const ASources: TRevisionSources): Integer;
var
  LIndex: Integer;
begin
  if not FCacheValid or (Length(FCacheIds) > Length(ASources)) then
  begin
    Exit(0);
  end;
  for LIndex := 0 to High(FCacheIds) do
  begin
    if FCacheIds[LIndex] <> ASources[LIndex].ContentId then
    begin
      Exit(0);
    end;
    if FCacheDigests[LIndex] <> ArgoSha256(ASources[LIndex].Bytes) then
    begin
      Exit(0);
    end;
  end;
  Result := Length(FCacheIds);
end;

procedure TLearningRevisionBuilder.Remember(const ASources: TRevisionSources;
  const AResult: TLearningResult);
var
  LBytes: Int64;
  LIndex: Integer;
begin
  FCacheValid := False;
  FCacheIds := nil;
  FCacheDigests := nil;
  if AResult.Adaptive or (AResult.PrunedEvidence <> 0) or
      (AResult.PrunedLinks <> 0) then
  begin
    Exit;
  end;
  LBytes := 0;
  for LIndex := 0 to High(ASources) do
  begin
    Inc(LBytes, Length(ASources[LIndex].Bytes));
    if LBytes > CMaximumCachedSelectionBytes then
    begin
      Exit;
    end;
  end;
  SetLength(FCacheIds, Length(ASources));
  SetLength(FCacheDigests, Length(ASources));
  for LIndex := 0 to High(ASources) do
  begin
    FCacheIds[LIndex] := ASources[LIndex].ContentId;
    FCacheDigests[LIndex] := ArgoSha256(ASources[LIndex].Bytes);
  end;
  FCacheResult := AResult;
  FCacheValid := True;
end;

function TLearningRevisionBuilder.Build(const ASources: TRevisionSources;
  const AMode: TStageMode; const AControl: IRevisionBuildControl;
  out AIslands: TMuseIslands; out AStats: TRevisionBuildStats;
  out AError: String): Boolean;
var
  LParts: array of TLearningResult;
  LPrefix: Integer;
  LResult: TLearningResult;
  LReused: Integer;
  LIsland: TMuseIsland;

  function LearnRange(const AFirst: Integer): TLearningResult;
  var
    LLearningSources: array of TLearningSource;
    LStreams: array of TMemoryStream;
    LIndex: Integer;
    LSource: Integer;
  begin
    SetLength(LLearningSources, Length(ASources) - AFirst);
    SetLength(LStreams, Length(LLearningSources));
    try
      for LIndex := 0 to High(LLearningSources) do
      begin
        if (AControl <> nil) and AControl.Cancelled then
        begin
          raise EAbort.Create('Learning cancelled while preparing sources');
        end;
        LSource := AFirst + LIndex;
        LStreams[LIndex] := TMemoryStream.Create;
        if Length(ASources[LSource].Bytes) > 0 then
        begin
          LStreams[LIndex].WriteBuffer(ASources[LSource].Bytes[0],
            Length(ASources[LSource].Bytes));
        end;
        LStreams[LIndex].Position := 0;
        LLearningSources[LIndex].ContentId := ASources[LSource].ContentId;
        LLearningSources[LIndex].Stream := LStreams[LIndex];
        LLearningSources[LIndex].Selected := True;
        if AControl <> nil then
        begin
          AControl.Report('prepare', LSource + 1, Length(ASources));
        end;
      end;
      Result := LearnIslands(LLearningSources, FLimits);
    finally
      for LIndex := 0 to High(LStreams) do
      begin
        LStreams[LIndex].Free;
      end;
    end;
  end;

begin
  AIslands := nil;
  AStats := Default(TRevisionBuildStats);
  AError := '';
  LReused := 0;
  try
    if AControl <> nil then
    begin
      AControl.Report('learn', 0, Length(ASources));
    end;
    LPrefix := 0;
    if AMode = smIncremental then
    begin
      LPrefix := CachedPrefix(ASources);
    end;
    if LPrefix > 0 then
    begin
      try
        if LPrefix = Length(ASources) then
        begin
          LResult := FCacheResult;
        end
        else
        begin
          SetLength(LParts, 2);
          LParts[0] := FCacheResult;
          LParts[1] := LearnRange(LPrefix);
          LResult := MergeLearningResults(LParts);
        end;
        LReused := LPrefix;
      except
        on EInvalidOperation do
        begin
          LResult := LearnRange(0);
          LReused := 0;
        end;
      end;
    end
    else
    begin
      LResult := LearnRange(0);
    end;
    if (AControl <> nil) and AControl.Cancelled then
    begin
      AError := 'Learning cancelled after aggregation';
      Exit(False);
    end;
    AIslands := LResult.Islands;
    AStats.SourceCount := Length(ASources);
    AStats.ReusedSourceCount := LReused;
    AStats.LearnedSourceCount := Length(ASources) - LReused;
    AStats.ObservationCount := LResult.SelectedBytes;
    AStats.IslandCount := Length(AIslands);
    AStats.PrunedEvidence := LResult.PrunedEvidence;
    AStats.PrunedLinks := LResult.PrunedLinks;
    AStats.DroppedProvenance := LResult.DroppedProvenance;
    AStats.Adaptive := LResult.Adaptive;
    AStats.WorkersUsed := LResult.WorkersUsed;
    AStats.InternalStops := LResult.InternalStops;
    AStats.EvidenceBytes := LResult.EvidenceBytes;
    AStats.SelectedBytes := LResult.SelectedBytes;
    AStats.ProcessedBytes := LResult.SelectedBytes;
    for LIsland in AIslands do
    begin
      Inc(AStats.LinkCount, Length(LIsland.Links));
    end;
    Remember(ASources, LResult);
    if AControl <> nil then
    begin
      AControl.Report('learn', Length(ASources), Length(ASources));
    end;
    Result := True;
  except
    on LException: Exception do
    begin
      AIslands := nil;
      AError := LException.Message;
      Result := False;
    end;
  end;
end;

function TLearningRevisionBuilder.BuildModel(const ASources: TRevisionSources;
  const AMode: TStageMode; const AControl: IRevisionBuildControl;
  out AModel: TMuseModel; out AStats: TRevisionBuildStats;
  out AError: String): Boolean;
var
  LLearningSources: array of TLearningSource;
  LStreams: array of TMemoryStream;
  LCloudStats: TCloudLearnStats;
  LIndex: Integer;
begin
  AModel := Default(TMuseModel);
  AStats := Default(TRevisionBuildStats);
  AError := '';
  Result := Build(ASources, AMode, AControl, AModel.Islands, AStats, AError);
  if not Result then
  begin
    Exit;
  end;
  if not FCloudOptions.Enabled then
  begin
    FinalizeModelRevisionTotals(AModel);
    Exit;
  end;
  SetLength(LLearningSources, Length(ASources));
  SetLength(LStreams, Length(ASources));
  try
    try
      if AControl <> nil then
      begin
        AControl.Report('clouds', 0, Length(ASources));
      end;
      for LIndex := 0 to High(ASources) do
      begin
        if (AControl <> nil) and AControl.Cancelled then
        begin
          AModel := Default(TMuseModel);
          AError := 'Learning cancelled before cloud discovery';
          Exit(False);
        end;
        LStreams[LIndex] := TMemoryStream.Create;
        if Length(ASources[LIndex].Bytes) > 0 then
        begin
          LStreams[LIndex].WriteBuffer(ASources[LIndex].Bytes[0],
            Length(ASources[LIndex].Bytes));
        end;
        LStreams[LIndex].Position := 0;
        LLearningSources[LIndex].ContentId := ASources[LIndex].ContentId;
        LLearningSources[LIndex].Stream := LStreams[LIndex];
        LLearningSources[LIndex].Selected := True;
      end;
      AModel.Clouds := LearnClouds(LLearningSources, AModel.Islands,
        FCloudOptions, LCloudStats);
      FinalizeModelRevisionTotals(AModel);
      if (AControl <> nil) and AControl.Cancelled then
      begin
        AModel := Default(TMuseModel);
        AError := 'Learning cancelled after cloud discovery';
        Exit(False);
      end;
      AStats.CloudCount := LCloudStats.CloudCount;
      AStats.CloudLinkCount := LCloudStats.CloudLinkCount;
      AStats.PrunedClouds := LCloudStats.PrunedClouds;
      AStats.PrunedCloudLinks := LCloudStats.PrunedCloudLinks;
      AStats.SelectedBytes := LCloudStats.SelectedBytes;
      AStats.ProcessedBytes := LCloudStats.ProcessedBytes;
      AStats.OmittedBytes := LCloudStats.OmittedBytes;
      AStats.SampledBytes := LCloudStats.SampledBytes;
      AStats.TruncatedStages := LCloudStats.TruncatedStages;
      if AControl <> nil then
      begin
        AControl.Report('clouds', Length(ASources), Length(ASources));
      end;
      Result := True;
    except
      on LException: Exception do
      begin
        AModel := Default(TMuseModel);
        AError := LException.Message;
        Result := False;
      end;
    end;
  finally
    for LIndex := 0 to High(LStreams) do
    begin
      LStreams[LIndex].Free;
    end;
  end;
end;

end.
