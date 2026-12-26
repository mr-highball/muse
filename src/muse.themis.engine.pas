(*
Copyright (c) 2026 mr-highball
SPDX-License-Identifier: LicenseRef-Muse-NC-1.0
Muse - noncommercial research and use with attribution.
Commercial use requires written permission. See LICENSE and NOTICE.md.
*)
unit muse.themis.engine;

{$mode delphi}
{$H+}

interface

uses
  muse.context,
  muse.generation,
  muse.model,
  muse.themis,
  muse.themis.graph,
  muse.themis.links;

type
  { Explicit operator binding. Only a matching service revision uses
    these private graph files, which remain pinned while it is running. }
  TThemisEngine = class(TInterfacedObject, IMuseContextGenerator)
  private
    FModel: String;
    FRevision: String;
    FJudge: TThemis;
    FGraph: TThemisGraph;
    FLinks: TThemisLinks;
    FLock: TRTLCriticalSection;
  public
    constructor Create(const ABase, AModel, ARevision: String);
    destructor Destroy; override;
    function Matches(const AModelId, ARevision: String): Boolean;
    function Generate(const APrompt: RawByteString; const AHistory: TMuseSpans;
      const AOptions: TGenerationOptions): TReplyGraph;
  end;

implementation

uses
  Math,
  SysUtils,
  muse.themis.generation;

constructor TThemisEngine.Create(const ABase, AModel, ARevision: String);
begin
  inherited Create;
  InitCriticalSection(FLock);
  if (ABase = '') or (AModel = '') or (ARevision = '') then
  begin
    raise EArgumentException.Create('Provide a Themis base path, model and revision');
  end;
  FModel := AModel;
  FRevision := ARevision;
  FJudge := TThemis.Load(ABase + '.profile');
  FGraph := TThemisGraph.Open(ABase + '.graph', FJudge.Identity);
  FLinks := TThemisLinks.Open(ABase + '.links', FGraph.SourceHash);
end;

destructor TThemisEngine.Destroy;
begin
  FLinks.Free;
  FGraph.Free;
  FJudge.Free;
  DoneCriticalSection(FLock);
  inherited Destroy;
end;

function TThemisEngine.Matches(const AModelId, ARevision: String): Boolean;
begin
  Result := (AModelId = FModel) and (ARevision = FRevision);
end;

function TThemisEngine.Generate(const APrompt: RawByteString;
  const AHistory: TMuseSpans; const AOptions: TGenerationOptions): TReplyGraph;
var
  LExtent: Integer;
  LReads: Int64;
begin
  LExtent := Min(ThemisMaxExtent, Min(AOptions.MaxBytes, AOptions.MaxRounds));
  if LExtent <= 0 then
  begin
    Result := Default(TReplyGraph);
    Result.Reason := grBudget;
    Result.Diagnostics.Budget := gbBytes;
  end
  else
  begin
    EnterCriticalSection(FLock);
    try
      LReads := FLinks.Reads;
      FLinks.Activate(APrompt, AHistory);
      LReads := FLinks.Reads - LReads;
      Result := ContinueThemis(FJudge, FGraph, APrompt, AHistory, LExtent,
        AOptions.Seed, tmCombined, True, 1.0, FLinks, True, AOptions.MaxBacktracks);
      Inc(Result.Reads, LReads);
      if (Result.Diagnostics.Budget = gbBytes) and (AOptions.MaxRounds = LExtent)
        and (AOptions.MaxBytes > LExtent) then
      begin
        Result.Diagnostics.Budget := gbRounds;
      end;
    finally
      LeaveCriticalSection(FLock);
    end;
  end;
  Result.ModelId := FModel;
  Result.Revision := FRevision;
end;

end.
