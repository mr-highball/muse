(*
Copyright (c) 2026 mr-highball
SPDX-License-Identifier: LicenseRef-Muse-NC-1.0
Muse - noncommercial research and use with attribution.
Commercial use requires written permission. See LICENSE and NOTICE.md.
*)
program MuseStopDefaults;

{$mode delphi}
{$H+}

uses
  SysUtils,
  argo.store,
  muse.bia,
  muse.checks,
  muse.context,
  muse.generation,
  muse.lazyprovider,
  muse.lookup,
  muse.model,
  muse.stop.ensemble,
  muse.stop.negspace,
  muse.termination,
  muse.training,
  muse.trust,
  muse.trust.learning,
  muse.trust.store;

procedure CheckRegistry;
var
  LBiaClass: TBiaProviderClass;
  LClass: TStopProviderClass;
  LCount: Integer;
  LFirst: IStopProvider;
  LIndex: Integer;
  LOptions: TBiaOptions;
  LPolicy: TStopPolicy;
  LRejected: Boolean;
  LSecond: IStopProvider;
begin
  LCount := StopProviders.Count;
  for LIndex := 0 to LCount - 1 do
  begin
    LClass := StopProviders.Items[LIndex];
    Check(StopProviders.Require(LClass.Family) = LClass, 'Registry lookup changed class');
  end;
  Check(StopProviders.Require('lazy-probe') = TProbeProvider, 'Test unit failed to register');
  Check(TProbeProvider.Constructions = 0, 'Registration instantiated a provider');
  LRejected := False;
  try
    StopProviders.RegisterProvider(TProbeProvider);
  except
    on EArgumentException do
    begin
      LRejected := True;
    end;
  end;
  Check(LRejected and (StopProviders.Count = LCount), 'Duplicate family entered the pool');
  LRejected := False;
  try
    StopProviders.Require('unlinked-provider');
  except
    on EArgumentException do
    begin
      LRejected := True;
    end;
  end;
  Check(LRejected, 'Unknown provider did not fail');
  LPolicy := DefaultStoppingPolicy;
  Check((LPolicy.Count = 10) and LPolicy.AllowSoftDirectives and
    (LPolicy.Mode = smSupported), 'Default profile must contain ten soft voters');
  Check((LPolicy.ProviderName(5) = 'vacuum') and (LPolicy.ProviderName(6) = 'kirchhoff') and
    (LPolicy.ProviderName(7) = 'pid') and (LPolicy.ProviderName(8) = 'negspace') and
    (LPolicy.ProviderName(9) = 'petri'), 'Unexpected boundary provider order');
  Check(TProbeProvider.Constructions = 0, 'An unused provider joined the calibrated policy');
  LFirst := StopProviders.Instantiate('lazy-probe');
  LSecond := StopProviders.Require('lazy-probe').Create;
  Check((TProbeProvider.Constructions = 2) and (LFirst <> LSecond), 'Shared provider instance');
  LBiaClass := TBiaProviderClass(StopProviders.Require('bia'));
  LOptions := DefaultBiaOptions;
  LOptions.RechargeDecay := 0.2;
  LFirst := LBiaClass.Create(LOptions);
  LOptions.InitialEnergy := 1.5;
  LOptions.RechargeDecay := 0.7;
  LSecond := LBiaClass.Create(LOptions);
  Check((LFirst <> LSecond) and (LFirst.Name = 'bia') and (LSecond.Name = 'bia'),
    'Bia metaclass did not create independent instances');
  LPolicy := Default(TStopPolicy);
  AddStopProvider(LPolicy, LFirst);
  AddStopProvider(LPolicy, LSecond);
  Check((LPolicy.ProviderName(0) <> LPolicy.ProviderName(1)) and
    (LPolicy.ProviderName(0) = DefaultStoppingPolicy.ProviderName(0)) and
    (LPolicy.ProviderName(1) = DefaultStoppingPolicy.ProviderName(1)),
    'Default Bia configuration identities changed');
end;

procedure CheckDefaults(const ARoot: String);
var
  LDiagnostic: TContextDiagnostic;
  LError: String;
  LExpected: TReplyGraph;
  LGraph: ITrustGraph;
  LIslands: TMuseIslands;
  LLearner: TTrustLearner;
  LOptions: TGenerationOptions;
  LPath: String;
  LPolicy: TStopPolicy;
  LReader: TArgoStore;
  LReply: TReplyGraph;
  LSnapshot: TContextSnapshot;
  LTrace: TStopTrace;
begin
  LOptions := DefaultGenerationOptions;
  Check(LOptions.CloudLookup.Enabled and LOptions.CloudLookup.UseInCollapse and
    LOptions.CloudLookup.UseScoring and not LOptions.CloudLookup.UseSpatialBias,
    'Cloud WFC must be enabled by default');
  LIslands := Train(['ABC', 'AB', 'ABC', 'AB'], 1, 2);
  Check(TArgoWriter.WriteModel(ARoot, 'defaults', 'one', LIslands, LError), LError);
  Check(TArgoWriter.WriteModel(ARoot, 'defaults', 'two', LIslands, LError), LError);
  LPath := IncludeTrailingPathDelimiter(ARoot) + 'revisions' + PathDelim + 'one' +
    PathDelim + ArgoStoppingTrustFile;
  LReader := TArgoStore.Create(ARoot, 'one');
  try
    Check(LReader.OpenStatus = rsReady, LReader.LastError);
    LPolicy := DefaultGenerationPolicy(LReader, LOptions);
    Check((LPolicy.Count = 10) and (LPolicy.Trust = nil), 'Missing trust disabled the ensemble');
    Check(DefaultGenerationPolicy(LReader, BaselineGenerationOptions).Count = 0,
      'Baseline included providers');
    LLearner := TTrustLearner.Create(LReader);
    try
      LLearner.LearnFrame('A', 'B', nil, LOptions, LPolicy);
      LGraph := LLearner.Snapshot;
      Check(LGraph.EdgeCount > 0, 'No trust evidence for the default profile');
      SaveTrustGraph(LPath, LGraph);
      Check(DefaultGenerationPolicy(LReader, LOptions).Trust = nil,
        'A published graph changed a pinned reader');
    finally
      LLearner.Free;
    end;
  finally
    LReader.Free;
  end;
  LReader := TArgoStore.Create(ARoot, 'one');
  try
    Check(LReader.OpenStatus = rsReady, LReader.LastError);
    LPolicy := DefaultGenerationPolicy(LReader, LOptions);
    Check((LPolicy.Trust <> nil) and (LPolicy.Trust.EdgeCount = LGraph.EdgeCount) and
      (LPolicy.Trust = DefaultGenerationPolicy(LReader, LOptions).Trust),
      'New readers must pin the matching calibration');
    LExpected := GenerateWithStopping(LReader, 'A', nil, LOptions, LPolicy, LTrace);
    LReply := Generate(LReader, 'A', nil, LOptions);
    Check(LReply.HasCandidate and (LReply.Output = LExpected.Output) and
      (LReply.Reason = LExpected.Reason) and (Length(LTrace.Steps) > 0) and
      (Length(LTrace.Steps[0].Votes) = 10), 'Generate did not follow the calibrated default');
    Check(StartContext(LReader, 'A', LOptions, LSnapshot, LDiagnostic) and
      (LSnapshot.Graph.Output = LExpected.Output), 'Context default differs from Generate');
    LPolicy.Trust := nil;
  finally
    LReader.Free;
  end;
  LReader := TArgoStore.Create(ARoot, 'two');
  try
    Check((LReader.OpenStatus = rsReady) and (LReader.StoppingTrust = nil),
      'Another revision borrowed trust');
  finally
    LReader.Free;
  end;
  SaveTrustGraph(IncludeTrailingPathDelimiter(ARoot) + 'revisions' + PathDelim +
    'two' + PathDelim + ArgoStoppingTrustFile, LGraph);
  LReader := TArgoStore.Create(ARoot, 'two');
  try
    Check((LReader.OpenStatus = rsDamaged) and (LReader.StoppingTrust = nil),
      'A foreign trust graph was accepted');
  finally
    LReader.Free;
  end;
  {$IFDEF MSWINDOWS}
  LGraph := OpenTrustGraph(LPath);
  Check(not TArgoWriter.RemoveRevision(ARoot, 'one', LError) and
    TArgoWriter.RevisionExists(ARoot, 'one') and FileExists(LPath),
    'A locked calibration left a partially deleted revision');
  {$ENDIF}
end;

procedure CheckStage5OptInInference;
var
  LAct: TActivation;
  LChild: TStopStates;
  LCloudLookup: TCloudLookupLimits;
  LDec: TStopDecision;
  LHasPromptCloud: Boolean;
  LHasPromptIsland: Boolean;
  LI: Integer;
  LLookup: TLookupLimits;
  LModel: TMuseModel;
  LOpts: TGenerationOptions;
  LPolicy: TStopPolicy;
  LReader: TMemoryModelReader;
  LReplyDef: TReplyGraph;
  LReplyOpt: TReplyGraph;
  LReplyUn: TReplyGraph;
  LStep: TStopStep;
begin
  { 1. Verify default choices even on a dirty stack. }
  FillChar(LLookup, SizeOf(LLookup), $FF);
  LLookup := DefaultLookupLimits;
  Check(not LLookup.PromptPriority, 'DefaultLookupLimits left PromptPriority uninitialized');
  FillChar(LCloudLookup, SizeOf(LCloudLookup), $FF);
  LCloudLookup := DefaultCloudLookupLimits;
  Check(not LCloudLookup.PromptPriority,
    'DefaultCloudLookupLimits left PromptPriority uninitialized');
  FillChar(LOpts, SizeOf(LOpts), $FF);
  LOpts := DefaultGenerationOptions;
  LPolicy := DefaultStoppingPolicy;
  Check(not LOpts.GroundPromptRuns, 'GroundPromptRuns must default to False');
  Check(not LOpts.Lookup.PromptPriority, 'Lookup.PromptPriority must default to False');
  Check(not LOpts.CloudLookup.PromptPriority,
    'CloudLookup.PromptPriority must default to False');
  Check(LPolicy.SharedBoundaries and LPolicy.SoftByteSuppression,
    'Shared soft policy must leave byte eligibility intact');

  { 2. P3a (GroundPromptRuns): 15-byte dash cue on 24-dash prompt. }
  LModel := Default(TMuseModel);
  SetLength(LModel.Islands, 3);
  LModel.Islands[0].Id := 1;
  SetLength(LModel.Islands[0].Spans, 1);
  LModel.Islands[0].Spans[0] := '---------------';
  SetLength(LModel.Islands[0].Links, 1);
  LModel.Islands[0].Links[0].Cue := '---------------';
  LModel.Islands[0].Links[0].Value := '-';
  LModel.Islands[0].Links[0].Target := 2;
  LModel.Islands[0].Links[0].Support := 100;
  LModel.Islands[0].Links[0].Conflict := 1;
  LModel.Islands[0].Links[0].Stops := 0;

  LModel.Islands[1].Id := 2;
  SetLength(LModel.Islands[1].Spans, 1);
  LModel.Islands[1].Spans[0] := '-';

  LModel.Islands[2].Id := 3;
  SetLength(LModel.Islands[2].Spans, 1);
  LModel.Islands[2].Spans[0] := 'b';
  SetLength(LModel.Islands[2].Links, 1);
  LModel.Islands[2].Links[0].Cue := 'b';
  LModel.Islands[2].Links[0].Value := 'b';
  LModel.Islands[2].Links[0].Target := 3;
  LModel.Islands[2].Links[0].Support := 100;
  LModel.Islands[2].Links[0].Conflict := 1;
  LModel.Islands[2].Links[0].Stops := 0;

  LReader := TMemoryModelReader.Create('p3a-test', 'r1', LModel, 16);
  try
    LOpts := BaselineGenerationOptions;
    LOpts.MaxRounds := 6;
    LOpts.MaxBytes := 6;
    LReplyDef := Generate(LReader, '------------------------', nil, LOpts);
    Check(Length(LReplyDef.Output) < 6,
      'Default HasUngroundedCycle unexpectedly allowed MaxSpan-1 dash run');

    LOpts.GroundPromptRuns := True;
    LReplyOpt := Generate(LReader, '------------------------', nil, LOpts);
    Check(LReplyOpt.Output = '------',
      'GroundPromptRuns=True failed to ground 15-byte prompt dash run');

    { Ungrounded 1-byte output cycle on non-repeating prompt must still trigger. }
    LReplyUn := Generate(LReader, 'ab', nil, LOpts);
    Check(Length(LReplyUn.Output) < 6,
      'GroundPromptRuns=True failed to catch ungrounded output-only 1-byte loop');
  finally
    LReader.Free;
  end;

  { 3. P3b (SoftByteSuppression): respects AllowSoftDirectives in smSoft only. }
  LPolicy := Default(TStopPolicy);
  LPolicy.AllowSoftDirectives := True;
  AddStopProvider(LPolicy, NegativeSpaceStopProvider, 1.0);
  LStep := Default(TStopStep);
  LStep.Choice.Source := 1;
  LStep.Choice.Link.Cue := ':\n';
  LStep.Choice.Link.Value := '>';
  LStep.Choice.Link.Support := 10;
  LStep.SourceIslandNegSpace.TotalExposures := 20;
  LStep.SourceIslandNegSpace.SeenFollowers[Ord(#10) shr 6] :=
    LStep.SourceIslandNegSpace.SeenFollowers[Ord(#10) shr 6] or
    (QWord(1) shl (Ord(#10) and 63));
  LStep.SourceIslandNegSpace.SeenFollowers[Ord('>') shr 6] :=
    LStep.SourceIslandNegSpace.SeenFollowers[Ord('>') shr 6] or
    (QWord(1) shl (Ord('>') and 63));
  SetLength(LStep.ActiveClouds, 1);
  LStep.ActiveClouds[0].CloudId := 10;
  LStep.ActiveClouds[0].HasNegSpace := True;
  LStep.ActiveClouds[0].NegSpaceFlags := CNegSpaceFlagValidatedLocal;
  LStep.ActiveClouds[0].NegSpace.TotalExposures := 10;
  LStep.ActiveClouds[0].NegSpace.EofExposures := 0;
  LStep.ActiveClouds[0].NegSpace.SeenFollowers[Ord(#10) shr 6] :=
    QWord(1) shl (Ord(#10) and 63);

  EvaluateStopping(LPolicy, LStep, nil, LChild, LDec);
  Check(LDec.HasSuppressedBytes,
    'Explicit legacy soft policy must preserve legacy SuppressedBytes parity');

  LPolicy.SoftByteSuppression := True;
  EvaluateStopping(LPolicy, LStep, nil, LChild, LDec);
  Check(not LDec.HasSuppressedBytes,
    'SoftByteSuppression=True must suppress hard byte filtering in smSoft');

  LPolicy.AllowSoftDirectives := False;
  EvaluateStopping(LPolicy, LStep, nil, LChild, LDec);
  Check(LDec.HasSuppressedBytes,
    'SoftByteSuppression=True must keep hard byte suppression in smHard');

  { 4. P3c (PromptPriority): prompt island/cloud admitted ahead of history. }
  LModel := Default(TMuseModel);
  SetLength(LModel.Islands, 4);
  SetLength(LModel.Clouds, 4);
  for LI := 0 to 3 do
  begin
    LModel.Islands[LI].Id := Cardinal(LI + 1);
    SetLength(LModel.Islands[LI].Spans, 1);
    LModel.Islands[LI].Spans[0] :=
      RawByteString(AnsiChar(Ord('a') + LI)) + RawByteString(AnsiChar(Ord('a') + LI));
    LModel.Clouds[LI].Id := Cardinal(LI + 1);
    LModel.Clouds[LI].Kind := ckSequence;
    LModel.Clouds[LI].Sequence := LModel.Islands[LI].Spans[0];
    SetLength(LModel.Clouds[LI].Members, 1);
    LModel.Clouds[LI].Members[0].IslandId := LModel.Islands[LI].Id;
    LModel.Clouds[LI].Members[0].Span := LModel.Islands[LI].Spans[0];
    LModel.Clouds[LI].Members[0].Ordinal := 0;
  end;
  LReader := TMemoryModelReader.Create('p3c-test', 'r1', LModel, 16);
  try
    LOpts := DefaultGenerationOptions;
    LOpts.Lookup.Islands := 2;
    LOpts.Lookup.PromptPriority := True;
    LOpts.CloudLookup.Clouds := 2;
    LOpts.CloudLookup.PromptPriority := True;
    LAct := Explore(LReader, 'dd', ['aa', 'bb', 'cc'], nil,
      LOpts.Lookup, LOpts.Mask, LOpts.CloudLookup, LOpts.CloudMask);
    LHasPromptIsland := False;
    for LI := 0 to High(LAct.Islands) do
    begin
      if LAct.Islands[LI].Id = 4 then
      begin
        LHasPromptIsland := True;
      end;
    end;
    LHasPromptCloud := False;
    for LI := 0 to High(LAct.Clouds.Clouds) do
    begin
      if LAct.Clouds.Clouds[LI].Id = 4 then
      begin
        LHasPromptCloud := True;
      end;
    end;
    Check(LHasPromptIsland and LHasPromptCloud,
      'PromptPriority=True failed to prioritize prompt island/cloud over history');
  finally
    LReader.Free;
  end;
end;

procedure CheckCleanup(const ARoot: String);
var
  LError: String;
begin
  Check(TArgoWriter.RemoveRevision(ARoot, 'one', LError), LError);
  Check(not FileExists(IncludeTrailingPathDelimiter(ARoot) + 'revisions' + PathDelim +
    'one' + PathDelim + ArgoStoppingTrustFile), 'Removed revision left a trust file behind');
end;

begin
  Check(ParamCount = 1, 'Supply a fresh test directory');
  CheckRegistry;
  CheckDefaults(ParamStr(1));
  CheckStage5OptInInference;
  CheckCleanup(ParamStr(1));
  WriteLn('PASS lazy provider registry and calibrated default generation');
end.
