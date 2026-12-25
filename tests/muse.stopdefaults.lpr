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
  muse.model,
  muse.stop.ensemble,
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
  Check((LPolicy.Count = 7) and LPolicy.AllowSoftDirectives and
    (LPolicy.Mode = smSupported), 'Default profile must contain seven soft voters');
  Check((LPolicy.ProviderName(2) = 'vacuum') and (LPolicy.ProviderName(3) = 'kirchhoff') and
    (LPolicy.ProviderName(4) = 'pid') and (LPolicy.ProviderName(5) = 'negspace') and
    (LPolicy.ProviderName(6) = 'petri'), 'Unexpected boundary provider order');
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
    Check((LPolicy.Count = 7) and (LPolicy.Trust = nil), 'Missing trust disabled the ensemble');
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
      (Length(LTrace.Steps[0].Votes) = 7), 'Generate did not follow the calibrated default');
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
  CheckCleanup(ParamStr(1));
  WriteLn('PASS lazy provider registry and calibrated default generation');
end.
