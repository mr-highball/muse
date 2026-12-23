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
  SysUtils,
  muse.learning,
  muse.model,
  muse.revisions;

type
  TCachedLearningResult = record
    ContentId: String;
    Bytes: TBytes;
    Result: TLearningResult;
  end;

  TLearningRevisionBuilder = class(TRevisionBuilder)
  private
    FLimits: TLearningLimits;
    FCache: array of TCachedLearningResult;
    function FindCached(const AContentId: String; const ABytes: TBytes): Integer;
  public
    constructor Create(const ALimits: TLearningLimits);
    function Build(const ASources: TRevisionSources; out AIslands: TMuseIslands;
      out AStats: TRevisionBuildStats; out AError: String): Boolean; override;
  end;

implementation

uses
  Classes;

constructor TLearningRevisionBuilder.Create(const ALimits: TLearningLimits);
begin
  inherited Create;
  FLimits := ALimits;
end;

function TLearningRevisionBuilder.FindCached(const AContentId: String;
  const ABytes: TBytes): Integer;
begin
  for Result := 0 to High(FCache) do
  begin
    if (FCache[Result].ContentId = AContentId) and
      (Length(FCache[Result].Bytes) = Length(ABytes)) and
      ((Length(ABytes) = 0) or
      CompareMem(@FCache[Result].Bytes[0], @ABytes[0], Length(ABytes))) then
    begin
      Exit;
    end;
  end;
  Result := -1;
end;

function TLearningRevisionBuilder.Build(const ASources: TRevisionSources;
  out AIslands: TMuseIslands; out AStats: TRevisionBuildStats;
  out AError: String): Boolean;
var
  LLearningSources: array[0..0] of TLearningSource;
  LStream: TMemoryStream;
  LParts: array of TLearningResult;
  LResult: TLearningResult;
  LCacheIndex: Integer;
  LSourceIndex: Integer;
  LIsland: TMuseIsland;
begin
  AIslands := nil;
  AStats := Default(TRevisionBuildStats);
  AError := '';
  SetLength(LParts, Length(ASources));
  try
    for LSourceIndex := 0 to High(ASources) do
    begin
      LCacheIndex := FindCached(ASources[LSourceIndex].ContentId,
        ASources[LSourceIndex].Bytes);
      if LCacheIndex >= 0 then
      begin
        LParts[LSourceIndex] := FCache[LCacheIndex].Result;
        Inc(AStats.ReusedSourceCount);
        Continue;
      end;
      LStream := TMemoryStream.Create;
      try
        if Length(ASources[LSourceIndex].Bytes) > 0 then
        begin
          LStream.WriteBuffer(ASources[LSourceIndex].Bytes[0],
            Length(ASources[LSourceIndex].Bytes));
        end;
        LStream.Position := 0;
        LLearningSources[0].ContentId := ASources[LSourceIndex].ContentId;
        LLearningSources[0].Stream := LStream;
        LLearningSources[0].Selected := True;
        LParts[LSourceIndex] := LearnIslands(LLearningSources, FLimits);
      finally
        LStream.Free;
      end;
      LCacheIndex := Length(FCache);
      SetLength(FCache, LCacheIndex + 1);
      FCache[LCacheIndex].ContentId := ASources[LSourceIndex].ContentId;
      SetLength(FCache[LCacheIndex].Bytes, Length(ASources[LSourceIndex].Bytes));
      if Length(ASources[LSourceIndex].Bytes) > 0 then
      begin
        Move(ASources[LSourceIndex].Bytes[0], FCache[LCacheIndex].Bytes[0],
          Length(ASources[LSourceIndex].Bytes));
      end;
      FCache[LCacheIndex].Result := LParts[LSourceIndex];
      Inc(AStats.LearnedSourceCount);
    end;
    LResult := MergeLearningResults(LParts);
    AIslands := LResult.Islands;
    AStats.SourceCount := Length(ASources);
    AStats.ObservationCount := LResult.SelectedBytes;
    AStats.IslandCount := Length(AIslands);
    for LIsland in AIslands do
    begin
      Inc(AStats.LinkCount, Length(LIsland.Links));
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

end.
