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
  muse.katoptron,
  muse.lynceus,
  muse.model,
  muse.termination,
  muse.themis,
  muse.themis.graph,
  muse.themis.links,
  muse.trust;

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
    FTrust: ITrustGraph;
    FPasses: Integer;
    FInspector: TInspectorClass;
    FLock: TRTLCriticalSection;
  public
    constructor Create(const ABase, AModel, ARevision: String;
      const ATrustPath: String = '';
      const APasses: Integer = DefaultReflectionPasses;
      const AInspector: String = DefaultInspector);
    destructor Destroy; override;
    function Matches(const AModelId, ARevision: String): Boolean;
    function Generate(const AReader: TMuseReader; const APrompt: RawByteString;
      const AHistory: TMuseSpans; const AOptions: TGenerationOptions;
      const APolicy: TStopPolicy; out ATrace: TStopTrace): TReplyGraph;
  end;

implementation

uses
  Math,
  SysUtils,
  muse.themis.generation,
  muse.themis.stopping,
  muse.trust.store;

constructor TThemisEngine.Create(const ABase, AModel, ARevision: String;
  const ATrustPath: String; const APasses: Integer; const AInspector: String);
begin
  inherited Create;
  InitCriticalSection(FLock);
  if (ABase = '') or (AModel = '') or (ARevision = '') then
  begin
    raise EArgumentException.Create('Provide a Themis base path, model and revision');
  end;
  if (APasses < 0) or (APasses > MaximumReflectionPasses) then
  begin
    raise EArgumentOutOfRangeException.Create('Expected 0..8 Katoptron passes');
  end;
  FPasses := APasses;
  FInspector := InspectorByName(AInspector);
  FModel := AModel;
  FRevision := ARevision;
  if ATrustPath <> '' then
  begin
    FTrust := OpenTrustGraph(ATrustPath);
    CheckTrustRevision(FTrust, FModel, FRevision);
  end;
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

function TThemisEngine.Generate(const AReader: TMuseReader;
  const APrompt: RawByteString; const AHistory: TMuseSpans;
  const AOptions: TGenerationOptions; const APolicy: TStopPolicy;
  out ATrace: TStopTrace): TReplyGraph;
var
  LDraft: TReplyGraph;
  LReflection: TKatoptronTrace;
  LExtent: Integer;
  LReads: Int64;
  LPolicy: TStopPolicy;
  LStopping: TThemisStopping;
begin
  ATrace := Default(TStopTrace);
  if (AReader = nil) or not Matches(AReader.ModelId, AReader.Revision) then
  begin
    raise EArgumentException.Create('Themis requires the matching pinned reader');
  end;
  LExtent := Min(ThemisMaxExtent, Min(AOptions.MaxBytes, AOptions.MaxRounds));
  if LExtent <= 0 then
  begin
    Result := Default(TReplyGraph);
    Result.Reason := grBudget;
    Result.Diagnostics.Budget := gbBytes;
  end
  else
  begin
    LStopping := nil;
    if APolicy.Count > 0 then
    begin
      LPolicy := APolicy;
      if FTrust <> nil then
      begin
        LPolicy.Trust := FTrust;
      end;
      LStopping := TThemisStopping.Create(AReader, AOptions, LPolicy);
    end;
    EnterCriticalSection(FLock);
    try
      LReads := FLinks.Reads;
      FLinks.Activate(APrompt, AHistory);
      LReads := FLinks.Reads - LReads;
      LDraft := ContinueThemis(FJudge, FGraph, APrompt, AHistory, LExtent,
        AOptions.Seed, tmCombined, True, 1.0, FLinks, True,
        AOptions.MaxBacktracks, LStopping);
      Result := ReflectThemis(FJudge, FGraph, FLinks, APrompt, AHistory,
        AOptions, LDraft, LStopping, FPasses, LReflection, ATrace, FInspector);
      Inc(Result.Reads, LReads);
      if (Result.Diagnostics.Budget = gbBytes) and (AOptions.MaxRounds = LExtent)
        and (AOptions.MaxBytes > LExtent) then
      begin
        Result.Diagnostics.Budget := gbRounds;
      end;
    finally
      LeaveCriticalSection(FLock);
      LStopping.Free;
    end;
  end;
  Result.ModelId := FModel;
  Result.Revision := FRevision;
end;

end.
