(*
Copyright (c) 2026 mr-highball
SPDX-License-Identifier: LicenseRef-Muse-NC-1.0
Muse - noncommercial research and use with attribution.
Commercial use requires written permission. See LICENSE and NOTICE.md.
*)

unit muse.themis.stopping;

{$mode delphi}
{$H+}

interface

uses
  muse.model,
  muse.generation,
  muse.evaluation,
  muse.lookup,
  muse.termination;

type
  { One search owns a bounded projection of the pinned Argo reader. Each
    retained Themis byte has its own provider lineage. No state is shared
    across requests or between sibling continuations. }
  TThemisStopping = class
  private type
    TFrontier = record
      Step: TStopStep;
      Candidates: TPredictions;
      Trust: TStopTrust;
      States: TStopStates;
    end;
    TObservation = record
      Parent: Integer;
      Boundary: TStopDecision;
      Decision: TStopDecision;
    end;
  private
    FReader: TMuseReader;
    FOptions: TGenerationOptions;
    FPolicy: TStopPolicy;
    FCache: TExplorationCache;
    FFrontier: array of TFrontier;
    FObservations: array of TObservation;
    FTrace: TStopTrace;
    FBase: TStopStep;
    FKeepFlux: Boolean;
    FProbes: Integer;
    FReads: Integer;
    FTransitions: Integer;
    procedure Prepare(const AIndex: Integer; const ABytes: RawByteString;
      var AReply: TReplyGraph);
  public
    constructor Create(const AReader: TMuseReader; const AOptions: TGenerationOptions;
      const APolicy: TStopPolicy);
    function Fork: TThemisStopping;
    procedure Start(const APrompt: RawByteString; const AHistory: TMuseSpans;
      const ACapacity: Integer; var AReply: TReplyGraph);
    function Advance(const AParent, AIndex: Integer; const ABytes: RawByteString;
      const AProbability: Double; var AReply: TReplyGraph): Double;
    procedure ReleaseLayer(const AStart, AEnd: Integer);
    procedure Replay(const APrompt: RawByteString; const AHistory: TMuseSpans;
      var AReply: TReplyGraph);
    procedure SelectPath(const ALeaf, ALength: Integer);
    property Trace: TStopTrace read FTrace;
  end;

implementation

uses
  Classes,
  Math,
  SysUtils,
  muse.topology,
  muse.trust;

constructor TThemisStopping.Create(const AReader: TMuseReader;
  const AOptions: TGenerationOptions; const APolicy: TStopPolicy);
var
  LIndex: Integer;
begin
  inherited Create;
  if (AReader = nil) or not APolicy.AllowSoftDirectives or
    not APolicy.SharedBoundaries or (APolicy.Count = 0) then
  begin
    raise EArgumentException.Create('Themis requires a pinned reader and shared soft policy');
  end;
  CheckTrustRevision(APolicy.Trust, AReader.ModelId, AReader.Revision);
  CheckTrustProviders(APolicy);
  FReader := AReader;
  FOptions := AOptions;
  FPolicy := APolicy;
  for LIndex := 0 to FPolicy.Count - 1 do
  begin
    FKeepFlux := FKeepFlux or FPolicy.IsPrefixFluxProvider(LIndex);
  end;
  FBase.AtlasIslands := AReader.IslandCount;
  FBase.AtlasClouds := AReader.CloudCount;
  FBase.RevTotalStop := AReader.RevisionStopCount;
  FBase.RevTotalCont := AReader.RevisionContCount;
end;

function TThemisStopping.Fork: TThemisStopping;
begin
  Result := TThemisStopping.Create(FReader, FOptions, FPolicy);
end;

procedure TThemisStopping.Start(const APrompt: RawByteString;
  const AHistory: TMuseSpans; const ACapacity: Integer; var AReply: TReplyGraph);
begin
  FCache := Default(TExplorationCache);
  FTrace := Default(TStopTrace);
  FProbes := 0;
  FReads := 0;
  FTransitions := 0;
  FBase.Prompt := APrompt;
  FBase.History := AHistory;
  FFrontier := nil;
  FObservations := nil;
  SetLength(FFrontier, ACapacity + 1);
  SetLength(FObservations, ACapacity + 1);
  Prepare(0, '', AReply);
end;

procedure TThemisStopping.Prepare(const AIndex: Integer;
  const ABytes: RawByteString; var AReply: TReplyGraph);
var
  LActive: TActivation;
  LAll: TPredictions;
  LClouds: TCloudLookupLimits;
  LLookup: TLookupLimits;
  LPrefix: RawByteString;
  LPrevious: Integer;
  LStep: TStopStep;
  LPrediction: TPrediction;
  LDiscard: TStopStates;
begin
  LPrefix := FBase.Prompt + ABytes;
  LClouds := StepCloudLimits(FOptions.CloudLookup, FProbes, FReads,
    FTransitions, AReply.CloudLimited);
  LLookup := FOptions.Lookup;
  { The byte graph already owns proposal search. Bound the additional
    per-node evidence projection independently of the 256-layer beam. }
  LLookup.Probes := Min(LLookup.Probes, 48);
  LLookup.Islands := Min(LLookup.Islands, 12);
  LLookup.Links := Min(LLookup.Links, 512);
  LActive := ExploreCached(FReader, LPrefix, FBase.History, nil, LLookup,
    FOptions.Mask, LClouds, FOptions.CloudMask, FCache);
  Inc(FProbes, LActive.Clouds.Probes);
  Inc(FReads, LActive.Clouds.Reads);
  Inc(FTransitions, LActive.Clouds.Transitions);
  ObserveRead(AReply, LActive);
  if LActive.Unavailable then
  begin
    raise EReadError.Create('Pinned stop evidence is unavailable');
  end;
  LStep := FBase;
  LStep.Prefix := ABytes;
  LStep.Depth := Length(ABytes);
  LStep.LookupLimited := LActive.Limited;
  LStep.CloudLimited := LActive.Clouds.Limited or
    (FOptions.CloudLookup.Enabled and not LClouds.Enabled);
  if FPolicy.NeedsTopology or FPolicy.CaptureTopology then
  begin
    LStep.Topology := ActiveTopology(LActive, Length(FBase.Prompt),
      FOptions.Mask, FOptions.CloudMask);
    Inc(FTrace.TopologyPasses);
  end;
  if (FPolicy.Trust <> nil) or FPolicy.CaptureRegions then
  begin
    LStep.Regions := TrustRegions(LActive, Length(FBase.Prompt));
    FFrontier[AIndex].Trust := ResolveStopTrust(FPolicy, LStep.Regions);
  end;
  LAll := PredictWithBackoff(LActive.Islands, LPrefix, FBase.History,
    Length(FBase.Prompt));
  FFrontier[AIndex].Candidates := LAll;
  if Length(LAll) > 0 then
  begin
    LStep.Choice.Source := LAll[0].Source;
    LStep.Choice.Link.Cue := LAll[0].Link.Cue;
    LStep.Choice.Link.Target := LAll[0].Source;
    for LPrediction in LAll do
    begin
      if LPrediction.Link.Value = '' then
      begin
        LStep.Choice := LPrediction;
        LStep.IsRootEmpty := AIndex = 0;
        Break;
      end;
    end;
    PopulateSourceIslandEvidence(LActive, LStep.Choice.Source,
      LStep.Choice.Link.Cue, LStep);
  end;
  LPrevious := 0;
  if AIndex <> 0 then
  begin
    LPrevious := Length(LPrefix) - 1;
  end;
  LStep.ActiveClouds := BuildActiveCloudEvidences(LActive, LPrefix,
    FBase.Prompt, Length(ABytes), LPrevious, LStep.Choice.Source,
    LStep.Choice.Link.Cue, FOptions.CloudMask);
  PopulateConditionedCueEvidence(LActive, LAll, LStep);
  FFrontier[AIndex].Step := LStep;
  EvaluateStopping(FPolicy, LStep, FFrontier[AIndex].States, LDiscard,
    FObservations[AIndex].Boundary, FFrontier[AIndex].Trust);
  Inc(FTrace.Proposals);
end;

function TThemisStopping.Advance(const AParent, AIndex: Integer;
  const ABytes: RawByteString; const AProbability: Double;
  var AReply: TReplyGraph): Double;
var
  LStep: TStopStep;
  LPrediction: TPrediction;
  LTransition: TStopDecision;
  LParent: Integer;
  LIndex: Integer;
begin
  LParent := AParent + 1;
  LIndex := AIndex + 1;
  LStep := FFrontier[LParent].Step;
  LStep.IsRootEmpty := False;
  LStep.Choice := Default(TPrediction);
  LStep.Choice.Link.Value := ABytes[Length(ABytes)];
  for LPrediction in FFrontier[LParent].Candidates do
  begin
    if (LPrediction.Link.Value = LStep.Choice.Link.Value) and
      (LPrediction.Source = FFrontier[LParent].Step.Choice.Source) and
      (LPrediction.Link.Cue = FFrontier[LParent].Step.Choice.Link.Cue) then
    begin
      LStep.Choice := LPrediction;
      Break;
    end;
  end;
  { Themis proposes a byte under an open horizon. There is no authored
    stop label for it. Preserve observed counts for evidence providers,
    but never import a forced endpoint from a different proposal graph. }
  LStep.Choice.Probability := AProbability;
  LStep.Choice.StopChance := 0.5;
  StripPreEmissionBoundaryEvidence(LStep, FKeepFlux);
  EvaluateStopping(FPolicy, LStep, FFrontier[LParent].States,
    FFrontier[LIndex].States, LTransition, FFrontier[LParent].Trust);
  Inc(FTrace.Proposals);
  FObservations[LIndex].Parent := LParent;
  Prepare(LIndex, ABytes, AReply);
  if FuseStopBoundary(FPolicy, LTransition, FObservations[LIndex].Boundary,
    FObservations[LIndex].Decision) then
  begin
    Inc(FTrace.BoundariesFused);
  end;
  Result := FObservations[LIndex].Decision.Effective;
end;

procedure TThemisStopping.Replay(const APrompt: RawByteString;
  const AHistory: TMuseSpans; var AReply: TReplyGraph);
var
  LAccounting: TReplyGraph;
  LCloud: Cardinal;
  LFound: Boolean;
  LIndex: Integer;
  LNode: TReplyNode;
  LNodes: TReplyNodes;
  LPrefix: RawByteString;
  LProbability: Double;
  LStopChances: array of Double;
begin
  if Length(AReply.Nodes) < Length(AReply.Output) then
  begin
    raise EArgumentException.Create(
      'Reflected output requires one graph node per emitted byte');
  end;
  for LIndex := 1 to Length(AReply.Output) do
  begin
    LNode := AReply.Nodes[LIndex - 1];
    if LNode.Value <> AReply.Output[LIndex] then
    begin
      raise EArgumentException.Create(
        'Reflected output bytes and graph nodes differ');
    end;
    if IsNan(LNode.Strength) or IsInfinite(LNode.Strength) or
      (LNode.Strength < 0) or (LNode.Strength > 1) then
    begin
      raise EArgumentException.Create(
        'Reflected output contains an invalid node strength');
    end;
  end;

  LAccounting := Default(TReplyGraph);
  SetLength(LStopChances, Length(AReply.Output));
  Start(APrompt, AHistory, Length(AReply.Output), LAccounting);
  LPrefix := '';
  for LIndex := 0 to Length(AReply.Output) - 1 do
  begin
    LPrefix := LPrefix + AReply.Output[LIndex + 1];
    LProbability := AReply.Nodes[LIndex].Strength;
    LStopChances[LIndex] := Advance(LIndex - 1, LIndex, LPrefix,
      LProbability, LAccounting);
    ReleaseLayer(LIndex - 1, LIndex - 1);
  end;
  SelectPath(Length(AReply.Output) - 1, Length(AReply.Output));

  { Commit the replay only after every lookup and provider evaluation succeeds.
    Dynamic reply nodes are shared by record assignment, so detach them before
    replacing the selected path's stopping evidence. }
  LNodes := Copy(AReply.Nodes);
  for LIndex := 0 to High(LStopChances) do
  begin
    LNodes[LIndex].StopChance := LStopChances[LIndex];
  end;
  AReply.Nodes := LNodes;
  Inc(AReply.Reads, LAccounting.Reads);
  Inc(AReply.CloudReads, LAccounting.CloudReads);
  AReply.CloudLimited := AReply.CloudLimited or LAccounting.CloudLimited;
  AReply.Diagnostics.LookupLimited :=
    AReply.Diagnostics.LookupLimited or LAccounting.Diagnostics.LookupLimited;
  AReply.Diagnostics.LookupUnavailable :=
    AReply.Diagnostics.LookupUnavailable or
    LAccounting.Diagnostics.LookupUnavailable;
  for LCloud in LAccounting.ActiveClouds do
  begin
    LFound := False;
    for LIndex := 0 to High(AReply.ActiveClouds) do
    begin
      if AReply.ActiveClouds[LIndex] = LCloud then
      begin
        LFound := True;
        Break;
      end;
    end;
    if not LFound and (Length(AReply.ActiveClouds) < 256) then
    begin
      SetLength(AReply.ActiveClouds, Length(AReply.ActiveClouds) + 1);
      AReply.ActiveClouds[High(AReply.ActiveClouds)] := LCloud;
    end;
  end;
end;

procedure TThemisStopping.ReleaseLayer(const AStart, AEnd: Integer);
var
  LIndex: Integer;
begin
  for LIndex := AStart + 1 to AEnd + 1 do
  begin
    FFrontier[LIndex] := Default(TFrontier);
  end;
end;

procedure TThemisStopping.SelectPath(const ALeaf, ALength: Integer);
var
  LIndex: Integer;
  LNode: Integer;
begin
  SetLength(FTrace.Steps, ALength);
  SetLength(FTrace.Boundaries, ALength + 1);
  LNode := ALeaf + 1;
  for LIndex := ALength - 1 downto 0 do
  begin
    FTrace.Steps[LIndex] := FObservations[LNode].Decision;
    FTrace.Steps[LIndex].Terminal := LIndex = ALength - 1;
    FTrace.Boundaries[LIndex + 1] := FObservations[LNode].Boundary;
    LNode := FObservations[LNode].Parent;
  end;
  FTrace.Boundaries[0] := FObservations[0].Boundary;
end;

end.
