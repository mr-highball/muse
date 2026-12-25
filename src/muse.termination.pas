(*
Copyright (c) 2026 mr-highball
SPDX-License-Identifier: LicenseRef-Muse-NC-1.0
Muse - noncommercial research and use with attribution.
Commercial use requires written permission. See LICENSE and NOTICE.md.
*)
unit muse.termination;

{$mode delphi}
{$H+}
{$modeswitch advancedrecords}

interface

uses
  muse.model,
  muse.evaluation,
  muse.topology;

type
  { Providers are immutable. Each proposed byte span advances a private lineage
    once, before its stop/continue split. An ancestor may have many children. }
  IStopState = interface(IInterface)
    ['{C6F5B6AE-62C8-488E-994F-7F7B764FCDA9}']
  end;
  TStopStates = array of IStopState;

  TStopStep = record
    Prompt: RawByteString;
    Prefix: RawByteString;
    History: TMuseSpans;
    Depth: Integer;
    { Populations of the pinned revision, independent of the working set. }
    AtlasIslands: Cardinal;
    AtlasClouds: Cardinal;
    Choice: TPrediction;
    Signal: TCloudCandidateSignal;
    Topology: TActiveTopology;
  end;

  TStopVote = record
    Confidence: Double;
    StopChance: Double;
    Exhausted: Boolean;
    { Optional immutable, provider-specific evidence. Never retain mutable
      search state, the model reader, or a reference to a caller's buffers. }
    Details: IInterface;
  end;
  TStopVotes = array of TStopVote;

  IStopProvider = interface(IInterface)
    ['{5572BF61-A1F0-427D-AE93-13F6BA50412A}']
    function Name: String;
    function NeedsTopology: Boolean;
    procedure Evaluate(const AStep: TStopStep; const AParent: IStopState;
      out AChild: IStopState; out AVote: TStopVote);
  end;

  TStopMode = (smSupported, smExplore);
  TWeightedStopProvider = record
    Provider: IStopProvider;
    Weight: Double;
  end;
  TStopProviders = array of TWeightedStopProvider;
  TStopPolicy = record
  private
    FProviders: TStopProviders;
    FNeedsTopology: Boolean;
    function GetCount: Integer;
  public
    Mode: TStopMode;
    CaptureTopology: Boolean;
    property Count: Integer read GetCount;
    property NeedsTopology: Boolean read FNeedsTopology;
    function ProviderName(const AIndex: Integer): String;
  end;

  TStopDecision = record
    Learned: Double;
    Effective: Double;
    Exhausted: Boolean;
    Exploratory: Boolean;
    Terminal: Boolean;
    Votes: TStopVotes;
    Topology: TActiveTopology;
  end;
  TStopDecisions = array of TStopDecision;

  TStopTrace = record
    Proposals: Integer;
    TopologyPasses: Integer;
    Steps: TStopDecisions;
  end;

function LearnedStopProvider: IStopProvider;
function CloudStopProvider: IStopProvider;
procedure AddStopProvider(var APolicy: TStopPolicy; const AProvider: IStopProvider;
  const AWeight: Double = 1.0);
procedure EvaluateStopping(const APolicy: TStopPolicy; const AStep: TStopStep;
  const AParents: TStopStates; out AChildren: TStopStates; out ADecision: TStopDecision);

implementation

uses
  Math,
  SysUtils;

type
  TLearnedStopProvider = class(TInterfacedObject, IStopProvider)
  public
    function Name: String;
    function NeedsTopology: Boolean;
    procedure Evaluate(const AStep: TStopStep; const AParent: IStopState;
      out AChild: IStopState; out AVote: TStopVote);
  end;

  TCloudStopProvider = class(TInterfacedObject, IStopProvider)
  public
    function Name: String;
    function NeedsTopology: Boolean;
    procedure Evaluate(const AStep: TStopStep; const AParent: IStopState;
      out AChild: IStopState; out AVote: TStopVote);
  end;

function TLearnedStopProvider.Name: String;
begin
  Result := 'learned';
end;

function TLearnedStopProvider.NeedsTopology: Boolean;
begin
  Result := False;
end;

procedure TLearnedStopProvider.Evaluate(const AStep: TStopStep; const AParent: IStopState;
  out AChild: IStopState; out AVote: TStopVote);
begin
  AChild := nil;
  AVote := Default(TStopVote);
  AVote.Confidence := 1;
  AVote.StopChance := AStep.Choice.StopChance;
end;

function TCloudStopProvider.Name: String;
begin
  Result := 'cloud';
end;

function TCloudStopProvider.NeedsTopology: Boolean;
begin
  Result := False;
end;

procedure TCloudStopProvider.Evaluate(const AStep: TStopStep; const AParent: IStopState;
  out AChild: IStopState; out AVote: TStopVote);
begin
  AChild := nil;
  AVote := Default(TStopVote);
  if not AStep.Signal.Matched or not AStep.Signal.IsSequence or
    (AStep.Signal.SequenceLength = 0) or (AStep.Signal.NextStepPos = 0) then
  begin
    Exit;
  end;
  { A matched fragment with unfulfilled members supplies continuation
    evidence. Finishing a group says nothing about ending the reply. }
  AVote.Confidence := AStep.Signal.NextStepPos / AStep.Signal.SequenceLength;
  AVote.StopChance := 0;
end;

function LearnedStopProvider: IStopProvider;
begin
  Result := TLearnedStopProvider.Create;
end;

function CloudStopProvider: IStopProvider;
begin
  Result := TCloudStopProvider.Create;
end;

function TStopPolicy.GetCount: Integer;
begin
  Result := Length(FProviders);
end;

function TStopPolicy.ProviderName(const AIndex: Integer): String;
begin
  if (AIndex < 0) or (AIndex >= Count) then
  begin
    raise EArgumentOutOfRangeException.Create('Unknown stop provider index');
  end;
  Result := FProviders[AIndex].Provider.Name;
end;

procedure AddStopProvider(var APolicy: TStopPolicy; const AProvider: IStopProvider;
  const AWeight: Double);
var
  LIndex: Integer;
  LNeedsTopology: Boolean;
begin
  if (AProvider = nil) or IsNan(AWeight) or IsInfinite(AWeight) or (AWeight <= 0) then
  begin
    raise EArgumentException.Create('Expected a stop provider and a finite positive weight');
  end;
  LNeedsTopology := AProvider.NeedsTopology;
  LIndex := APolicy.Count;
  { SetLength detaches a copied policy before extending its provider list. }
  SetLength(APolicy.FProviders, LIndex + 1);
  APolicy.FProviders[LIndex].Provider := AProvider;
  APolicy.FProviders[LIndex].Weight := AWeight;
  APolicy.FNeedsTopology := APolicy.FNeedsTopology or LNeedsTopology;
end;

procedure ValidateProbability(const AValue: Double);
begin
  if IsNan(AValue) or IsInfinite(AValue) or (AValue < 0) or (AValue > 1) then
  begin
    raise EArgumentException.Create('Stop provider returned an invalid probability');
  end;
end;

procedure EvaluateStopping(const APolicy: TStopPolicy; const AStep: TStopStep;
  const AParents: TStopStates; out AChildren: TStopStates; out ADecision: TStopDecision);
var
  LIndex: Integer;
  LParent: IStopState;
  LVote: TStopVote;
  LScale: Double;
  LMass: Double;
  LWeight: Double;
  LSum: Double;
begin
  ADecision := Default(TStopDecision);
  ADecision.Learned := AStep.Choice.StopChance;
  ADecision.Effective := ADecision.Learned;
  if APolicy.CaptureTopology then
  begin
    ADecision.Topology := AStep.Topology;
  end;
  if (Length(AParents) <> 0) and (Length(AParents) <> APolicy.Count) then
  begin
    raise EArgumentException.Create('Stop state and provider count differ');
  end;
  SetLength(AChildren, APolicy.Count);
  SetLength(ADecision.Votes, APolicy.Count);
  LScale := 0;
  for LIndex := 0 to APolicy.Count - 1 do
  begin
    LParent := nil;
    if Length(AParents) > 0 then
    begin
      LParent := AParents[LIndex];
    end;
    LVote := Default(TStopVote);
    APolicy.FProviders[LIndex].Provider.Evaluate(AStep, LParent,
      AChildren[LIndex], LVote);
    ValidateProbability(LVote.Confidence);
    ValidateProbability(LVote.StopChance);
    ADecision.Votes[LIndex] := LVote;
    if LVote.Confidence > 0 then
    begin
      LScale := Max(LScale, APolicy.FProviders[LIndex].Weight);
      ADecision.Exhausted := ADecision.Exhausted or LVote.Exhausted;
    end;
  end;
  if (LScale = 0) or (AStep.Choice.Link.Value = '') or
    ((APolicy.Mode = smSupported) and
    ((ADecision.Learned = 0) or (ADecision.Learned = 1))) then
  begin
    Exit;
  end;
  LMass := 0;
  LSum := 0;
  for LIndex := 0 to APolicy.Count - 1 do
  begin
    LVote := ADecision.Votes[LIndex];
    if LVote.Confidence > 0 then
    begin
      LWeight := (APolicy.FProviders[LIndex].Weight / LScale) * LVote.Confidence;
      LMass := LMass + LWeight;
      LSum := LSum + LWeight * LVote.StopChance;
    end;
  end;
  if LMass > 0 then
  begin
    ADecision.Effective := EnsureRange(LSum / LMass, 0.0, 1.0);
  end;
end;

end.
