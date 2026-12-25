(*
Copyright (c) 2026 mr-highball
SPDX-License-Identifier: LicenseRef-Muse-NC-1.0
Muse - noncommercial research and use with attribution.
Commercial use requires written permission. See LICENSE and NOTICE.md.
*)
program MuseStopContext;

{$mode delphi}
{$H+}

uses
  {$IFDEF UNIX}
  cthreads,
  {$ENDIF}
  SysUtils,
  muse.checks,
  muse.context,
  muse.generation,
  muse.lookup,
  muse.model,
  muse.termination;

type
  TContextStopState = class(TInterfacedObject, IStopState)
  end;

  TContextStopProvider = class(TInterfacedObject, IStopProvider)
  private
    FStopChance: Double;
    FRootCalls: Integer;
    FLastHistoryCount: Integer;
  public
    constructor Create(const AStopChance: Double);
    function Name: String;
    function NeedsTopology: Boolean;
    procedure Evaluate(const AStep: TStopStep; const AParent: IStopState;
      out AChild: IStopState; out AVote: TStopVote);
    property RootCalls: Integer read FRootCalls;
    property LastHistoryCount: Integer read FLastHistoryCount;
  end;

constructor TContextStopProvider.Create(const AStopChance: Double);
begin
  inherited Create;
  FStopChance := AStopChance;
end;

function TContextStopProvider.Name: String;
begin
  Result := 'context-probe';
end;

function TContextStopProvider.NeedsTopology: Boolean;
begin
  Result := False;
end;

procedure TContextStopProvider.Evaluate(const AStep: TStopStep;
  const AParent: IStopState; out AChild: IStopState; out AVote: TStopVote);
begin
  if AParent = nil then
  begin
    Inc(FRootCalls);
  end;
  FLastHistoryCount := Length(AStep.History);
  AChild := TContextStopState.Create;
  AVote := Default(TStopVote);
  AVote.Confidence := 1;
  AVote.StopChance := FStopChance;
end;

procedure AddLink(var AIsland: TMuseIsland; const ATarget: Cardinal;
  const AValue: RawByteString; const AStops: Int64);
var
  LLink: TIslandLink;
begin
  LLink := Default(TIslandLink);
  LLink.Target := ATarget;
  LLink.Cue := AIsland.Spans[0];
  LLink.Value := AValue;
  LLink.Support := 16;
  LLink.Stops := AStops;
  SetLength(AIsland.Links, Length(AIsland.Links) + 1);
  AIsland.Links[High(AIsland.Links)] := LLink;
end;

function ChainModel: TMuseIslands;
begin
  Result := nil;
  SetLength(Result, 4);
  Result[0].Id := 1;
  Result[0].Spans := ['A'];
  Result[1].Id := 2;
  Result[1].Spans := ['B'];
  Result[2].Id := 3;
  Result[2].Spans := ['C'];
  Result[3].Id := 4;
  Result[3].Spans := ['D'];
  AddLink(Result[0], 2, 'B', 0);
  AddLink(Result[1], 3, 'C', 0);
  AddLink(Result[2], 4, 'D', 16);
end;

function ExplorePolicy(const AProvider: IStopProvider): TStopPolicy;
begin
  Result := Default(TStopPolicy);
  Result.Mode := smExplore;
  AddStopProvider(Result, AProvider);
end;

procedure CheckWrapperParity(const AReader: TMuseReader);
var
  LBaseline: TContextSnapshot;
  LDiagnostic: TContextDiagnostic;
  LPolicy: TStopPolicy;
  LSnapshot: TContextSnapshot;
  LTrace: TStopTrace;
begin
  Check(StartContext(AReader, 'A', BaselineGenerationOptions, LBaseline,
    LDiagnostic), 'Baseline context start failed');
  LPolicy := Default(TStopPolicy);
  Check(StartContextWithStopping(AReader, 'A', BaselineGenerationOptions,
    LPolicy, LSnapshot, LDiagnostic, LTrace),
    'Provider-off context start failed');
  Check(LBaseline.Reference = LSnapshot.Reference,
    'Opt-in context wrapper changed provider-off snapshot bytes');
  Check(Length(EncodeContextSnapshot(LBaseline)) =
    Length(EncodeContextSnapshot(LSnapshot)),
    'Opt-in context wrapper changed provider-off snapshot size');
  Check((LTrace.Proposals = 0) and (Length(LTrace.Steps) = 0),
    'Provider-off context emitted a stopping trace');
end;

procedure CheckReloadAndBranches(const AReader: TMuseReader);
var
  LBytes: TBytes;
  LContinueProvider: TContextStopProvider;
  LContinuePolicy: TStopPolicy;
  LDiagnostic: TContextDiagnostic;
  LEarlyProvider: TContextStopProvider;
  LEarlyPolicy: TStopPolicy;
  LError: String;
  LLoaded: TContextSnapshot;
  LParent: TContextSnapshot;
  LLong: TContextSnapshot;
  LShort: TContextSnapshot;
  LTrace: TStopTrace;
begin
  LEarlyProvider := TContextStopProvider.Create(1);
  LEarlyPolicy := ExplorePolicy(LEarlyProvider);
  Check(StartContextWithStopping(AReader, 'A', BaselineGenerationOptions,
    LEarlyPolicy, LParent, LDiagnostic, LTrace),
    'Early-stop context start failed');
  Check((LParent.Graph.Output = 'B') and (Length(LTrace.Steps) = 1),
    'Early-stop context did not commit its selected graph');

  LBytes := EncodeContextSnapshot(LParent);
  Check(DecodeContextSnapshot(LBytes, LLoaded, LError),
    'Stopping context did not reload: ' + LError);
  Check((LLoaded.Reference = LParent.Reference) and
    (LLoaded.Graph.Output = 'B'),
    'Reload changed the stopping context graph');

  LContinueProvider := TContextStopProvider.Create(0);
  LContinuePolicy := ExplorePolicy(LContinueProvider);
  Check(ContinueContextWithStopping(AReader, 'A', BaselineGenerationOptions,
    LLoaded, LContinuePolicy, LLong, LDiagnostic, LTrace),
    'Continue-policy branch failed');
  Check(LLong.Graph.Output = 'BCD',
    'Continue-policy branch did not retain the normal continuation');
  Check(LContinueProvider.LastHistoryCount >= 2,
    'Reloaded frames were not supplied as provider history');

  Check(ContinueContextWithStopping(AReader, 'A', BaselineGenerationOptions,
    LLoaded, LEarlyPolicy, LShort, LDiagnostic, LTrace),
    'Early-policy sibling branch failed');
  Check(LShort.Graph.Output = 'B',
    'Early-policy sibling did not preserve branch-local stopping');
  Check((LLong.ParentReference = LLoaded.Reference) and
    (LShort.ParentReference = LLoaded.Reference) and
    (LLong.Reference <> LShort.Reference),
    'Sibling stopping branches lost their immutable parent');
  Check(LEarlyProvider.RootCalls >= 2,
    'Provider state was restored from a serialized snapshot');
  Check(DecodeContextSnapshot(LBytes, LLoaded, LError) and
    (LLoaded.Graph.Output = 'B'),
    'Sibling generation mutated the saved parent snapshot');
end;

procedure CheckSessionAndFailure(const AReader: TMuseReader);
var
  LBefore: Integer;
  LDiagnostic: TContextDiagnostic;
  LNoEvidence: TMemoryModelReader;
  LPolicy: TStopPolicy;
  LProvider: TContextStopProvider;
  LReference: String;
  LSession: TContextSession;
  LSnapshot: TContextSnapshot;
  LStore: TContextStore;
  LTrace: TStopTrace;
begin
  LStore := TContextStore.Create;
  try
    LProvider := TContextStopProvider.Create(1);
    LPolicy := ExplorePolicy(LProvider);
    LSession := TContextSession.Create(LStore);
    try
      Check(LSession.ContinueWithStopping(AReader, 'A',
        BaselineGenerationOptions, LPolicy, LSnapshot, LDiagnostic, LTrace),
        'Stopping session start failed');
      Check((LStore.Count = 1) and
        (LSession.LatestReference = LSnapshot.Reference),
        'Stopping session did not store its successful turn');
      LReference := LSession.LatestReference;
      LBefore := LStore.Count;
      LNoEvidence := TMemoryModelReader.Create('stop-context', 'v1', nil, 8);
      try
        Check(not LSession.ContinueWithStopping(LNoEvidence, '?',
          BaselineGenerationOptions, LPolicy, LSnapshot, LDiagnostic, LTrace),
          'No-evidence stopping turn unexpectedly committed');
        Check((LDiagnostic.Status = csNoCandidate) and
          (LStore.Count = LBefore) and
          (LSession.LatestReference = LReference),
          'Failed stopping turn advanced persistent session state');
      finally
        LNoEvidence.Free;
      end;
    finally
      LSession.Free;
    end;
  finally
    LStore.Free;
  end;
end;

var
  LReader: TMemoryModelReader;

begin
  LReader := TMemoryModelReader.Create('stop-context', 'v1', ChainModel, 8);
  try
    CheckWrapperParity(LReader);
    CheckReloadAndBranches(LReader);
    CheckSessionAndFailure(LReader);
  finally
    LReader.Free;
  end;
  WriteLn('PASS opt-in stopping contexts, reload and branch isolation');
end.
