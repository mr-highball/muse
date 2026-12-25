(*
Copyright (c) 2026 mr-highball
SPDX-License-Identifier: LicenseRef-Muse-NC-1.0
Muse - noncommercial research and use with attribution.
Commercial use requires written permission. See LICENSE and NOTICE.md.
*)
program MuseTrustCollapse;

{$mode delphi}
{$H+}

uses
  {$IFDEF UNIX}
  cthreads,
  {$ENDIF}
  Math,
  SysUtils,
  muse.checks,
  muse.generation,
  muse.lookup,
  muse.model,
  muse.termination,
  muse.trust,
  muse.trust.learning;

type
  TFixedProvider = class(TInterfacedObject, IStopProvider)
  private
    FName: String;
    FStopChance: Double;
  public
    constructor Create(const AName: String; const AStopChance: Double);
    function Name: String;
    function NeedsTopology: Boolean;
    procedure Evaluate(const AStep: TStopStep; const AParent: IStopState;
      out AChild: IStopState; out AVote: TStopVote);
  end;

constructor TFixedProvider.Create(const AName: String;
  const AStopChance: Double);
begin
  inherited Create;
  FName := AName;
  FStopChance := AStopChance;
end;

function TFixedProvider.Name: String;
begin
  Result := FName;
end;

function TFixedProvider.NeedsTopology: Boolean;
begin
  Result := False;
end;

procedure TFixedProvider.Evaluate(const AStep: TStopStep;
  const AParent: IStopState; out AChild: IStopState; out AVote: TStopVote);
begin
  AChild := nil;
  AVote := Default(TStopVote);
  AVote.Confidence := 1;
  AVote.StopChance := FStopChance;
end;

procedure AddLink(var AIsland: TMuseIsland; const ATarget: Cardinal;
  const AValue: RawByteString; const ASupport, AStops: Int64);
var
  LLink: TIslandLink;
begin
  LLink := Default(TIslandLink);
  LLink.Target := ATarget;
  LLink.Cue := AIsland.Spans[0];
  LLink.Value := AValue;
  LLink.Support := ASupport;
  LLink.Stops := AStops;
  SetLength(AIsland.Links, Length(AIsland.Links) + 1);
  AIsland.Links[High(AIsland.Links)] := LLink;
end;

function AmbiguousModel(const AReverse: Boolean): TMuseIslands;
const
  CNormalIds: array[0..8] of Cardinal = (11, 12, 13, 21, 22, 31, 32, 41, 42);
  CReverseIds: array[0..8] of Cardinal = (72, 71, 70, 62, 61, 52, 51, 82, 81);
var
  LIds: array[0..8] of Cardinal;
  LIndex: Integer;
begin
  Result := nil;
  for LIndex := 0 to High(LIds) do
  begin
    if AReverse then
    begin
      LIds[LIndex] := CReverseIds[LIndex];
    end
    else
    begin
      LIds[LIndex] := CNormalIds[LIndex];
    end;
  end;
  SetLength(Result, 9);
  for LIndex := 0 to High(Result) do
  begin
    Result[LIndex].Id := LIds[LIndex];
  end;
  Result[0].Spans := ['A'];
  Result[1].Spans := ['B'];
  Result[2].Spans := ['C'];
  Result[3].Spans := ['X'];
  Result[4].Spans := ['Y'];
  Result[5].Spans := [#$00];
  Result[6].Spans := [#$01];
  Result[7].Spans := [#$FF];
  Result[8].Spans := [#$80];
  AddLink(Result[0], LIds[3], 'X', 20, 10);
  AddLink(Result[1], LIds[3], 'X', 20, 10);
  AddLink(Result[2], LIds[3], 'X', 20, 10);
  AddLink(Result[3], LIds[4], 'Y', 20, 20);
  AddLink(Result[5], LIds[7], #$FF, 20, 10);
  AddLink(Result[6], LIds[7], #$FF, 20, 10);
  AddLink(Result[7], LIds[8], #$80, 20, 20);
end;

function Providers(const AReverse: Boolean): TStopPolicy;
begin
  Result := Default(TStopPolicy);
  if AReverse then
  begin
    AddStopProvider(Result, TFixedProvider.Create('continue-soft', 0.15));
    AddStopProvider(Result, TFixedProvider.Create('stop-soft', 0.85));
  end
  else
  begin
    AddStopProvider(Result, TFixedProvider.Create('stop-soft', 0.85));
    AddStopProvider(Result, TFixedProvider.Create('continue-soft', 0.15));
  end;
end;

procedure TrainRegion(const ALearner: TTrustLearner; const APromptSuffix,
  AExpected: RawByteString; const AOptions: TGenerationOptions;
  const APolicy: TStopPolicy);
var
  LIndex: Integer;
  LPrompt: RawByteString;
begin
  for LIndex := 0 to 39 do
  begin
    LPrompt := RawByteString('train-' + IntToStr(LIndex) + '-') +
      APromptSuffix;
    ALearner.LearnFrame(LPrompt, AExpected, nil, AOptions, APolicy);
  end;
end;

procedure TrainBinaryRegion(const ALearner: TTrustLearner;
  const APromptByte, AExpected: RawByteString;
  const AOptions: TGenerationOptions; const APolicy: TStopPolicy);
var
  LIndex: Integer;
begin
  for LIndex := 0 to 39 do
  begin
    ALearner.LearnFrame(RawByteString(AnsiChar(33 + LIndex)) + APromptByte,
      AExpected, nil, AOptions, APolicy);
  end;
end;

function GenerateTrusted(const AReader: TMuseReader;
  const APrompt: RawByteString; const AOptions: TGenerationOptions;
  const AGraph: ITrustGraph; const AReverseProviders: Boolean;
  out ATrace: TStopTrace): TReplyGraph;
var
  LPolicy: TStopPolicy;
begin
  LPolicy := Providers(AReverseProviders);
  LPolicy.Trust := AGraph;
  Result := GenerateWithStopping(AReader, APrompt, nil, AOptions, LPolicy,
    ATrace);
end;

procedure CheckRegion(const ATrace: TStopTrace; const AExpectedStop,
  AReverseProviders: Boolean);
var
  LContinueTrust: Double;
  LStopTrust: Double;
begin
  Check((Length(ATrace.Steps) > 0) and
    (Length(ATrace.Steps[0].Votes) = 2),
    'Trusted generation returned no provider evidence');
  if not AReverseProviders then
  begin
    LStopTrust := ATrace.Steps[0].Votes[0].Trust;
    LContinueTrust := ATrace.Steps[0].Votes[1].Trust;
  end
  else
  begin
    LStopTrust := ATrace.Steps[0].Votes[1].Trust;
    LContinueTrust := ATrace.Steps[0].Votes[0].Trust;
  end;
  Check((ATrace.Steps[0].Votes[0].TrustTrials >= 30) and
    (ATrace.Steps[0].Votes[1].TrustTrials >= 30),
    'Trust region lacked the frozen training trials');
  if AExpectedStop then
  begin
    Check(LStopTrust > LContinueTrust,
      'Stop region trusted the opposing provider');
  end
  else
  begin
    Check(LContinueTrust > LStopTrust,
      'Continuation region trusted the opposing provider');
  end;
  WriteLn('TRUST region-stop=', Ord(AExpectedStop),
    ' stop=', LStopTrust:0:4, ' continue=', LContinueTrust:0:4,
    ' trials=', ATrace.Steps[0].Votes[0].TrustTrials);
end;

procedure RunSuite(const AReverseLabels: Boolean);
var
  LBaseline: TReplyGraph;
  LForeign: TMemoryModelReader;
  LGraph: ITrustGraph;
  LLearner: TTrustLearner;
  LOptions: TGenerationOptions;
  LPolicy: TStopPolicy;
  LReader: TMemoryModelReader;
  LRejected: Boolean;
  LReplyA: TReplyGraph;
  LReplyB: TReplyGraph;
  LReplyBinaryA: TReplyGraph;
  LReplyBinaryB: TReplyGraph;
  LSibling: TReplyGraph;
  LTrace: TStopTrace;
begin
  LReader := TMemoryModelReader.Create('trust-collapse', 'v1',
    AmbiguousModel(AReverseLabels), 16);
  try
    LOptions := DefaultGenerationOptions;
    LOptions.Lookup.Depth := 2;
    LPolicy := Providers(False);
    LBaseline := GenerateWithStopping(LReader, 'holdout-C', nil, LOptions,
      LPolicy, LTrace);
    LLearner := TTrustLearner.Create(LReader);
    try
      TrainRegion(LLearner, 'A', 'X', LOptions, LPolicy);
      TrainRegion(LLearner, 'B', 'XY', LOptions, LPolicy);
      TrainBinaryRegion(LLearner, #$00, #$FF, LOptions, LPolicy);
      TrainBinaryRegion(LLearner, #$01, #$FF#$80, LOptions, LPolicy);
      LGraph := LLearner.Snapshot;
    finally
      LLearner.Free;
    end;

    LReplyA := GenerateTrusted(LReader, 'unseen-A', LOptions, LGraph, False,
      LTrace);
    Check(LReplyA.Output = 'X', 'Trusted A region did not stop early');
    CheckRegion(LTrace, True, False);
    LReplyB := GenerateTrusted(LReader, 'unseen-B', LOptions, LGraph, True,
      LTrace);
    Check(LReplyB.Output = 'XY',
      'Trusted B region did not continue after provider reordering');
    CheckRegion(LTrace, False, True);

    LReplyBinaryA := GenerateTrusted(LReader, #$7F#$00, LOptions, LGraph,
      True, LTrace);
    Check(LReplyBinaryA.Output = #$FF,
      'Trusted opaque-byte stop region changed bytes');
    LReplyBinaryB := GenerateTrusted(LReader, #$7E#$01, LOptions, LGraph,
      False, LTrace);
    Check(LReplyBinaryB.Output = #$FF#$80,
      'Trusted opaque-byte continuation region changed bytes');

    LSibling := GenerateTrusted(LReader, 'holdout-C', LOptions, LGraph,
      False, LTrace);
    Check((LSibling.Output = LBaseline.Output) and
      (LSibling.Reason = LBaseline.Reason),
      'Region trust changed an untouched sibling');

    LForeign := TMemoryModelReader.Create('foreign-model', 'v1',
      AmbiguousModel(False), 16);
    try
      LRejected := False;
      try
        LReplyA := GenerateTrusted(LForeign, 'unseen-A', LOptions, LGraph,
          False, LTrace);
      except
        on EArgumentException do
        begin
          LRejected := True;
        end;
      end;
      Check(LRejected, 'Foreign-model trust graph was accepted');
    finally
      LForeign.Free;
    end;
    LForeign := TMemoryModelReader.Create('trust-collapse', 'v2',
      AmbiguousModel(False), 16);
    try
      LRejected := False;
      try
        LReplyA := GenerateTrusted(LForeign, 'unseen-A', LOptions, LGraph,
          False, LTrace);
      except
        on EArgumentException do
        begin
          LRejected := True;
        end;
      end;
      Check(LRejected, 'Foreign-revision trust graph was accepted');
    finally
      LForeign.Free;
    end;
    WriteLn('TRUST labels-reversed=', Ord(AReverseLabels),
      ' short=', Length('X'), ' long=', Length(LReplyB.Output),
      ' binary-stop=', Length(LReplyBinaryA.Output),
      ' binary-continue=', Length(LReplyBinaryB.Output));
  finally
    LReader.Free;
  end;
end;

begin
  RunSuite(False);
  RunSuite(True);
  WriteLn('PASS trust-weighted collapse causal controls');
end.
