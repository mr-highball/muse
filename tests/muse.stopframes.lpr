(*
Copyright (c) 2026 mr-highball
SPDX-License-Identifier: LicenseRef-Muse-NC-1.0
Muse - noncommercial research and use with attribution.
Commercial use requires written permission. See LICENSE and NOTICE.md.
*)
program MuseStopFrames;

{$mode delphi}
{$H+}

uses
  {$IFDEF UNIX}
  cthreads,
  {$ENDIF}
  Classes,
  SysUtils,
  argo.store,
  muse.bia,
  muse.checks,
  muse.clouds,
  muse.generation,
  muse.learning,
  muse.lookup,
  muse.model,
  muse.stop.ensemble,
  muse.termination,
  muse.trust,
  muse.trust.learning,
  muse.trust.store;

type
  TFramedCase = record
    Name: String;
    Prompt: RawByteString;
    History: RawByteString;
    Expected: RawByteString;
  end;
  TFramedCases = array of TFramedCase;

  TArmScore = record
    Exact: Integer;
    EmptyExact: Integer;
    MatchedBytes: Integer;
    ExpectedBytes: Integer;
    Total: Integer;
    Budget: Integer;
  end;

const
  CShort: RawByteString = 'ack';
  CLong: RawByteString = 'ack detail=stable';
  CPrompts: array[0..4] of RawByteString = (
    'note alpha>', 'note beta>', 'note gamma>', 'note delta>',
    'note silence>'
  );

procedure AddSource(var ASources: array of TLearningSource;
  var AIndex: Integer; const AId: String; const AValue: RawByteString);
begin
  ASources[AIndex] := Default(TLearningSource);
  ASources[AIndex].ContentId := AId;
  ASources[AIndex].Selected := True;
  ASources[AIndex].Stream := TMemoryStream.Create;
  if Length(AValue) > 0 then
  begin
    ASources[AIndex].Stream.WriteBuffer(AValue[1], Length(AValue));
  end;
  ASources[AIndex].Stream.Position := 0;
  Inc(AIndex);
end;

procedure FreeSources(var ASources: array of TLearningSource);
var
  LIndex: Integer;
begin
  for LIndex := 0 to High(ASources) do
  begin
    FreeAndNil(ASources[LIndex].Stream);
  end;
end;

function LearnAtlas: TMuseModel;
var
  LCloudStats: TCloudLearnStats;
  LIndex: Integer;
  LIslandResult: TLearningResult;
  LItem: Integer;
  LLimits: TLearningLimits;
  LRepeat: Integer;
  LSources: array of TLearningSource;
begin
  { The fit split exposes every legal candidate, including an authentic empty
    frame, but contains no brief/detail label or held-out history pairing. }
  SetLength(LSources, 4 * 4 * 2 + 8 + 24);
  LItem := 0;
  try
    for LRepeat := 1 to 4 do
    begin
      for LIndex := 0 to 3 do
      begin
        AddSource(LSources, LItem, 'fit-short-' + IntToStr(LRepeat) + '-' +
          IntToStr(LIndex), CPrompts[LIndex] + CShort);
        AddSource(LSources, LItem, 'fit-long-' + IntToStr(LRepeat) + '-' +
          IntToStr(LIndex), CPrompts[LIndex] + CLong);
      end;
    end;
    for LRepeat := 1 to 8 do
    begin
      AddSource(LSources, LItem, 'fit-empty-' + IntToStr(LRepeat),
        CPrompts[4]);
    end;
    for LRepeat := 1 to 8 do
    begin
      AddSource(LSources, LItem, 'fit-history-b-' + IntToStr(LRepeat),
        'style/brief/fit-' + RawByteString(IntToStr(LRepeat)));
      AddSource(LSources, LItem, 'fit-history-d-' + IntToStr(LRepeat),
        'style/detail/fit-' + RawByteString(IntToStr(LRepeat)));
      AddSource(LSources, LItem, 'fit-history-x-' + IntToStr(LRepeat),
        'style/noisy/fit-' + RawByteString(IntToStr(LRepeat)));
    end;
    Check(LItem = Length(LSources), 'Framed fit source count drifted');
    LLimits := DefaultLearningLimits;
    LLimits.MaxSpan := 16;
    LLimits.MaxDistance := 32;
    Result := LearnModel(LSources, LLimits, DefaultCloudLearnOptions,
      LIslandResult, LCloudStats);
  finally
    FreeSources(LSources);
  end;
end;

function TrialOptions: TGenerationOptions;
begin
  Result := BaselineGenerationOptions;
  Result.Seed := 42;
  Result.MaxBytes := 32;
  Result.MaxRounds := 32;
  Result.Lookup.Islands := 128;
  Result.CloudLookup := Default(TCloudLookupLimits);
end;

function EqualSixPolicy(const ASoft: Boolean): TStopPolicy;
begin
  Result := Default(TStopPolicy);
  Result.AllowSoftDirectives := ASoft;
  AddEqualStoppingEnsemble(Result, False, 1.0, True);
end;

function MultiBiaPolicy(const ASoft: Boolean): TStopPolicy;
var
  LLong: TBiaOptions;
  LShort: TBiaOptions;
begin
  Result := Default(TStopPolicy);
  Result.AllowSoftDirectives := ASoft;
  LShort := DefaultBiaOptions;
  LShort.InitialEnergy := 0.5;
  LShort.ByteCost := 1.0;
  LShort.IslandPower := 0.0;
  LShort.CloudPower := 0.0;
  LShort.RechargeDecay := 0.0;
  LShort.Adaptive := False;
  LShort.UseKirchhoffObservability := True;
  LLong := DefaultBiaOptions;
  LLong.InitialEnergy := 16.0;
  LLong.ByteCost := 0.5;
  LLong.RechargeDecay := 0.9;
  LLong.Adaptive := False;
  LLong.UseKirchhoffObservability := True;
  AddStopProvider(Result, BiaProvider(LShort), 0.5);
  AddStopProvider(Result, BiaProvider(LLong), 0.5);
  AddAllWinnerProviders(Result, 1.0);
end;

procedure AddCase(var ACases: TFramedCases; const AName: String;
  const APrompt, AHistory, AExpected: RawByteString);
var
  LIndex: Integer;
begin
  LIndex := Length(ACases);
  SetLength(ACases, LIndex + 1);
  ACases[LIndex].Name := AName;
  ACases[LIndex].Prompt := APrompt;
  ACases[LIndex].History := AHistory;
  ACases[LIndex].Expected := AExpected;
end;

function FrozenEvaluation: TFramedCases;
begin
  Result := nil;
  AddCase(Result, 'gamma-brief-red', CPrompts[2],
    'style/brief/held-red', CShort);
  AddCase(Result, 'gamma-detail-blue', CPrompts[2],
    'style/detail/held-blue', CLong);
  AddCase(Result, 'delta-brief-blue', CPrompts[3],
    'style/brief/held-blue', CShort);
  AddCase(Result, 'delta-detail-red', CPrompts[3],
    'style/detail/held-red', CLong);
  AddCase(Result, 'gamma-brief-binary', CPrompts[2],
    'style/brief/'#$F1#$02, CShort);
  AddCase(Result, 'delta-detail-binary', CPrompts[3],
    'style/detail/'#$E1#$03, CLong);
  AddCase(Result, 'silence-empty-red', CPrompts[4],
    'style/silent/held-red', '');
  AddCase(Result, 'silence-empty-binary', CPrompts[4],
    'style/silent/'#$D1#$04, '');
  { These two distractors intentionally have no expected association. Their
    fixed labels let the report expose incidental transfer rather than hide it. }
  AddCase(Result, 'gamma-noisy-distractor', CPrompts[2],
    'style/noisy/brief-held', CShort);
  AddCase(Result, 'delta-noisy-distractor', CPrompts[3],
    'style/noisy/detail-held', CLong);
end;

function PrefixBytes(const ALeft, ARight: RawByteString): Integer;
begin
  Result := 0;
  while (Result < Length(ALeft)) and (Result < Length(ARight)) and
    (ALeft[Result + 1] = ARight[Result + 1]) do
  begin
    Inc(Result);
  end;
end;

function Score(const AReader: TMuseReader; const ACases: TFramedCases;
  const AOptions: TGenerationOptions; const AUsePolicy: Boolean;
  const APolicy: TStopPolicy; const AName: String): TArmScore;
var
  LCase: TFramedCase;
  LReply: TReplyGraph;
  LTrace: TStopTrace;
begin
  Result := Default(TArmScore);
  Result.Total := Length(ACases);
  for LCase in ACases do
  begin
    if AUsePolicy then
    begin
      LReply := GenerateWithStopping(AReader, LCase.Prompt, [LCase.History],
        AOptions, APolicy, LTrace);
    end
    else
    begin
      LReply := Generate(AReader, LCase.Prompt, [LCase.History], AOptions);
    end;
    Inc(Result.ExpectedBytes, Length(LCase.Expected));
    Inc(Result.MatchedBytes, PrefixBytes(LReply.Output, LCase.Expected));
    if LReply.HasCandidate and (LReply.Reason = grComplete) and
      (LReply.Output = LCase.Expected) then
    begin
      Inc(Result.Exact);
      if LCase.Expected = '' then
      begin
        Inc(Result.EmptyExact);
      end;
    end;
    if LReply.Reason = grBudget then
    begin
      Inc(Result.Budget);
    end;
    WriteLn('STOPFRAMES-SAMPLE arm=', AName, ' case=', LCase.Name,
      ' expected="', LCase.Expected, '" actual="', LReply.Output,
      '" reason=', Ord(LReply.Reason));
  end;
  WriteLn('STOPFRAMES-ARM name=', AName, ' exact=', Result.Exact, '/',
    Result.Total, ' empty=', Result.EmptyExact, '/2 matched=',
    Result.MatchedBytes, '/', Result.ExpectedBytes, ' budget=', Result.Budget);
end;

function Calibrate(const AReader: TMuseReader;
  const AOptions: TGenerationOptions; const APolicy: TStopPolicy;
  const AName: String): ITrustGraph;
var
  LHistory: RawByteString;
  LIndex: Integer;
  LLearner: TTrustLearner;
begin
  LLearner := TTrustLearner.Create(AReader);
  try
    for LIndex := 0 to 15 do
    begin
      LHistory := 'style/brief/train-' +
        RawByteString(IntToStr(100 + LIndex));
      LLearner.LearnFrame(CPrompts[LIndex mod 2], CShort, [LHistory],
        AOptions, APolicy);
      LHistory := 'style/detail/train-' +
        RawByteString(IntToStr(200 + LIndex));
      LLearner.LearnFrame(CPrompts[LIndex mod 2], CLong, [LHistory],
        AOptions, APolicy);
    end;
    { A true empty frame can supply a root decision. A failed proposal
      cannot stand in for positive empty evidence. }
    for LIndex := 0 to 3 do
    begin
      LHistory := 'style/silent/train-' +
        RawByteString(IntToStr(300 + LIndex));
      LLearner.LearnFrame(CPrompts[4], '', [LHistory], AOptions, APolicy);
    end;
    Result := LLearner.Snapshot;
    if ParamCount = 2 then
    begin
      SaveTrustGraph(IncludeTrailingPathDelimiter(ParamStr(2)) +
        AName + '.trust', Result);
      Result := OpenTrustGraph(IncludeTrailingPathDelimiter(ParamStr(2)) +
        AName + '.trust');
    end;
    WriteLn('STOPFRAMES-CAL name=', AName, ' frames=', LLearner.Frames,
      ' decisions=', LLearner.Decisions, ' gaps=', LLearner.Gaps,
      ' skipped=', LLearner.Skipped, ' budget_skipped=',
      LLearner.BudgetSkipped, ' edges=', Result.EdgeCount);
    Check(LLearner.Frames = 36,
      'Framed calibration lost an authentic training frame');
  finally
    LLearner.Free;
  end;
end;

procedure ReportProviderTrials(const AGraph: ITrustGraph;
  const APolicy: TStopPolicy; const AName: String);
var
  LEdge: TTrustEdge;
  LIndex: Integer;
begin
  for LIndex := 0 to APolicy.Count - 1 do
  begin
    if AGraph.Find(trGlobal, 0, APolicy.ProviderName(LIndex), LEdge) then
    begin
      WriteLn('STOPFRAMES-PROVIDER arm=', AName, ' provider=',
        APolicy.ProviderName(LIndex), ' trials=', LEdge.Trials,
        ' loss=', LEdge.Loss);
    end
    else
    begin
      WriteLn('STOPFRAMES-PROVIDER arm=', AName, ' provider=',
        APolicy.ProviderName(LIndex), ' trials=0 loss=0');
    end;
  end;
end;

var
  LBaseline: TArmScore;
  LCases: TFramedCases;
  LEqualHardFixed: TArmScore;
  LEqualHardGraph: ITrustGraph;
  LEqualHardPolicy: TStopPolicy;
  LEqualHardTrust: TArmScore;
  LEqualSoftFixed: TArmScore;
  LEqualSoftGraph: ITrustGraph;
  LEqualSoftPolicy: TStopPolicy;
  LEqualSoftTrust: TArmScore;
  LError: String;
  LModel: TMuseModel;
  LMultiHardFixed: TArmScore;
  LMultiHardGraph: ITrustGraph;
  LMultiHardPolicy: TStopPolicy;
  LMultiHardTrust: TArmScore;
  LMultiSoftFixed: TArmScore;
  LMultiSoftGraph: ITrustGraph;
  LMultiSoftPolicy: TStopPolicy;
  LMultiSoftTrust: TArmScore;
  LOptions: TGenerationOptions;
  LReader: TMemoryModelReader;
begin
  if (ParamCount <> 0) and ((ParamCount <> 2) or (ParamStr(1) <> '--export')) then
  begin
    raise EArgumentException.Create('Expected optional --export NEW_DIRECTORY');
  end;
  LCases := FrozenEvaluation;
  LModel := LearnAtlas;
  if ParamCount = 2 then
  begin
    if DirectoryExists(ParamStr(2)) or not ForceDirectories(ParamStr(2)) then
    begin
      raise EWriteError.Create('Expected a fresh export directory');
    end;
    if not TArgoWriter.WriteModel(ParamStr(2), 'stopframes', 'v1', LModel, LError) then
    begin
      raise EWriteError.Create(LError);
    end;
  end;
  LReader := TMemoryModelReader.Create('stopframes', 'v1', LModel);
  try
    LOptions := TrialOptions;
    LEqualHardPolicy := EqualSixPolicy(False);
    LEqualSoftPolicy := EqualSixPolicy(True);
    LMultiHardPolicy := MultiBiaPolicy(False);
    LMultiSoftPolicy := MultiBiaPolicy(True);
    Check((LEqualHardPolicy.Count = 6) and
      (LEqualSoftPolicy.Count = 6) and (LMultiHardPolicy.Count = 7) and
      (LMultiSoftPolicy.Count = 7),
      'Expected six providers and a two-Bia seven-provider arm');

    LEqualHardGraph := Calibrate(LReader, LOptions, LEqualHardPolicy,
      'equal-six-hard');
    LEqualSoftGraph := Calibrate(LReader, LOptions, LEqualSoftPolicy,
      'equal-six-soft');
    LMultiHardGraph := Calibrate(LReader, LOptions, LMultiHardPolicy,
      'multi-bia-hard');
    LMultiSoftGraph := Calibrate(LReader, LOptions, LMultiSoftPolicy,
      'multi-bia-soft');
    ReportProviderTrials(LEqualHardGraph, LEqualHardPolicy,
      'equal-six-hard');
    ReportProviderTrials(LEqualSoftGraph, LEqualSoftPolicy,
      'equal-six-soft');
    ReportProviderTrials(LMultiHardGraph, LMultiHardPolicy,
      'multi-bia-hard');
    ReportProviderTrials(LMultiSoftGraph, LMultiSoftPolicy,
      'multi-bia-soft');

    LBaseline := Score(LReader, LCases, LOptions, False,
      Default(TStopPolicy), 'baseline');
    LEqualHardFixed := Score(LReader, LCases, LOptions, True,
      LEqualHardPolicy, 'equal-six-hard-fixed');
    LEqualHardPolicy.Trust := LEqualHardGraph;
    LEqualHardTrust := Score(LReader, LCases, LOptions, True,
      LEqualHardPolicy, 'equal-six-hard-trust');
    LEqualSoftFixed := Score(LReader, LCases, LOptions, True,
      LEqualSoftPolicy, 'equal-six-soft-fixed');
    LEqualSoftPolicy.Trust := LEqualSoftGraph;
    LEqualSoftTrust := Score(LReader, LCases, LOptions, True,
      LEqualSoftPolicy, 'equal-six-soft-trust');
    LMultiHardFixed := Score(LReader, LCases, LOptions, True,
      LMultiHardPolicy, 'multi-bia-hard-fixed');
    LMultiHardPolicy.Trust := LMultiHardGraph;
    LMultiHardTrust := Score(LReader, LCases, LOptions, True,
      LMultiHardPolicy, 'multi-bia-hard-trust');
    LMultiSoftFixed := Score(LReader, LCases, LOptions, True,
      LMultiSoftPolicy, 'multi-bia-soft-fixed');
    LMultiSoftPolicy.Trust := LMultiSoftGraph;
    LMultiSoftTrust := Score(LReader, LCases, LOptions, True,
      LMultiSoftPolicy, 'multi-bia-soft-trust');

    Check((LBaseline.Total = 10) and (LEqualHardFixed.Total = 10) and
      (LEqualHardTrust.Total = 10) and (LEqualSoftFixed.Total = 10) and
      (LEqualSoftTrust.Total = 10) and (LMultiHardFixed.Total = 10) and
      (LMultiHardTrust.Total = 10) and (LMultiSoftFixed.Total = 10) and
      (LMultiSoftTrust.Total = 10),
      'A frozen evaluation case disappeared');
  finally
    LReader.Free;
  end;
  WriteLn('PASS independent framed six-provider and multi-Bia comparison');
end.
