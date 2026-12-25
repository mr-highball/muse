(*
Copyright (c) 2026 mr-highball
SPDX-License-Identifier: LicenseRef-Muse-NC-1.0
Muse - noncommercial research and use with attribution.
Commercial use requires written permission. See LICENSE and NOTICE.md.
*)
program MuseTrustHistory;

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
  muse.model,
  muse.termination,
  muse.training,
  muse.trust,
  muse.trust.learning;

const
  CShortReply: RawByteString = 'ok';
  CLongReply: RawByteString = 'ok+more!';
  CModelPrompts: array[0..3] of RawByteString = (
    'T1>', 'T2>', 'H1>', 'H2>'
  );

type
  TEndpointSet = record
    Brief: RawByteString;
    Detail: RawByteString;
    Unseen: RawByteString;
    BriefTrust: Double;
    DetailTrust: Double;
    BriefTrustId: Cardinal;
    DetailTrustId: Cardinal;
    BriefTrustKind: TTrustKind;
    DetailTrustKind: TTrustKind;
  end;

procedure AddSource(var ASources: array of TLearningSource;
  var AIndex: Integer; const AId: String; const ABytes: RawByteString);
begin
  ASources[AIndex] := Default(TLearningSource);
  ASources[AIndex].ContentId := AId;
  ASources[AIndex].Selected := True;
  ASources[AIndex].Stream := TMemoryStream.Create;
  if Length(ABytes) > 0 then
  begin
    ASources[AIndex].Stream.WriteBuffer(ABytes[1], Length(ABytes));
  end;
  ASources[AIndex].Stream.Position := 0;
  Inc(AIndex);
end;

function HexBytes(const AValue: RawByteString): String;
var
  LIndex: Integer;
begin
  Result := '';
  for LIndex := 1 to Length(AValue) do
  begin
    Result := Result + IntToHex(Byte(AValue[LIndex]), 2);
  end;
  if Result = '' then
  begin
    Result := '-';
  end;
end;

function TrialOptions: TGenerationOptions;
begin
  Result := DefaultGenerationOptions;
  Result.Seed := 42;
  Result.MaxBytes := 16;
  Result.MaxRounds := 16;
  Result.Lookup.Islands := 128;
  Result.CloudLookup := Default(TCloudLookupLimits);
end;

function FixedPolicy: TStopPolicy;
begin
  Result := Default(TStopPolicy);
  AddStopProvider(Result, LearnedStopProvider, 1.0);
  AddStopProvider(Result, BiaProvider, 1.0);
end;

function BuildModel: TMuseModel;
const
  CRepeats = 8;
  CSeparators = 10;
var
  LCloudStats: TCloudLearnStats;
  LIndex: Integer;
  LLimits: TLearningLimits;
  LPrompt: Integer;
  LRepeat: Integer;
  LResult: TLearningResult;
  LSources: array of TLearningSource;
begin
  { Four prompts times eight repetitions give 32 observations per history
    region. BR and DT have identical support. Each expected reply shares the
    exact `ok` prefix, so ordinary learned stopping has no history-specific EOF
    representation at that boundary. }
  SetLength(LSources, 4 * Length(CModelPrompts) * CRepeats + CSeparators);
  LIndex := 0;
  try
    for LRepeat := 0 to CRepeats - 1 do
    begin
      for LPrompt := Low(CModelPrompts) to High(CModelPrompts) do
      begin
        AddSource(LSources, LIndex,
          'base-br-frame-' + IntToStr(LRepeat) + '-' + IntToStr(LPrompt),
          { The two region tags intentionally have different learned local
            topology. Equal observation counts do not require them to be
            structurally interchangeable islands. }
          'BRb' +
          RawByteString(IntToStr(LPrompt)));
        AddSource(LSources, LIndex,
          'base-br-turn-' + IntToStr(LRepeat) + '-' + IntToStr(LPrompt),
          CModelPrompts[LPrompt] + CShortReply);
      end;
    end;
    for LRepeat := 0 to CSeparators - 1 do
    begin
      AddSource(LSources, LIndex, 'base-separator-' + IntToStr(LRepeat),
        'NV' + RawByteString(IntToStr(100 + LRepeat)));
    end;
    for LRepeat := 0 to CRepeats - 1 do
    begin
      for LPrompt := Low(CModelPrompts) to High(CModelPrompts) do
      begin
        AddSource(LSources, LIndex,
          'base-dt-frame-' + IntToStr(LRepeat) + '-' + IntToStr(LPrompt),
          'DT' + RawByteString(AnsiChar(Ord('k') + LRepeat)) +
          RawByteString(IntToStr(LPrompt)));
        AddSource(LSources, LIndex,
          'base-dt-turn-' + IntToStr(LRepeat) + '-' + IntToStr(LPrompt),
          CModelPrompts[LPrompt] + CLongReply);
      end;
    end;
    Check(LIndex = Length(LSources), 'Base framed source count changed');
    LLimits := DefaultLearningLimits;
    LLimits.MaxSpan := 16;
    LLimits.MaxDistance := 32;
    Result := LearnModel(LSources, LLimits, DefaultCloudLearnOptions,
      LResult, LCloudStats);
  finally
    for LIndex := 0 to High(LSources) do
    begin
      LSources[LIndex].Stream.Free;
    end;
  end;
end;

function LearnTrust(const AReader: TMuseReader; const ASwapped: Boolean;
  out AFrames, ADecisions, AGaps, ASkipped: Int64): ITrustGraph;
var
  LBriefExpected: RawByteString;
  LDetailExpected: RawByteString;
  LHistory: TMuseSpans;
  LIndex: Integer;
  LLearner: TTrustLearner;
  LOptions: TGenerationOptions;
  LPolicy: TStopPolicy;
  LPrompt: RawByteString;
begin
  LOptions := TrialOptions;
  LPolicy := FixedPolicy;
  if ASwapped then
  begin
    LBriefExpected := CLongReply;
    LDetailExpected := CShortReply;
  end
  else
  begin
    LBriefExpected := CShortReply;
    LDetailExpected := CLongReply;
  end;
  LLearner := TTrustLearner.Create(AReader);
  try
    for LIndex := 0 to 31 do
    begin
      LPrompt := CModelPrompts[LIndex mod 2];
      LHistory := ['BR' + RawByteString(AnsiChar(1 + LIndex))];
      LLearner.LearnFrame(LPrompt, LBriefExpected, LHistory, LOptions,
        LPolicy);
      LHistory := ['DT' + RawByteString(AnsiChar(128 + LIndex))];
      LLearner.LearnFrame(LPrompt, LDetailExpected, LHistory, LOptions,
        LPolicy);
    end;
    Result := LLearner.Snapshot;
    AFrames := LLearner.Frames;
    ADecisions := LLearner.Decisions;
    AGaps := LLearner.Gaps;
    ASkipped := LLearner.Skipped;
  finally
    LLearner.Free;
  end;
end;

function Endpoints(const AReader: TMuseReader; const APrompt: RawByteString;
  const ABriefHistory, ADetailHistory, AUnseenHistory: RawByteString;
  const ATrust: ITrustGraph): TEndpointSet;
var
  LPolicy: TStopPolicy;
  LReply: TReplyGraph;
  LTrace: TStopTrace;
begin
  LPolicy := FixedPolicy;
  LPolicy.Trust := ATrust;
  LPolicy.CaptureRegions := True;
  LReply := GenerateWithStopping(AReader, APrompt, [ABriefHistory],
    TrialOptions, LPolicy, LTrace);
  Result.Brief := LReply.Output;
  if (Length(LTrace.Steps) > 0) and
      (Length(LTrace.Steps[High(LTrace.Steps)].Votes) > 1) then
  begin
    Result.BriefTrust := LTrace.Steps[High(LTrace.Steps)].Votes[1].Trust;
    Result.BriefTrustId := LTrace.Steps[High(LTrace.Steps)].Votes[1].TrustId;
    Result.BriefTrustKind :=
      LTrace.Steps[High(LTrace.Steps)].Votes[1].TrustKind;
  end;
  LReply := GenerateWithStopping(AReader, APrompt, [ADetailHistory],
    TrialOptions, LPolicy, LTrace);
  Result.Detail := LReply.Output;
  if (Length(LTrace.Steps) > 0) and
      (Length(LTrace.Steps[High(LTrace.Steps)].Votes) > 1) then
  begin
    Result.DetailTrust := LTrace.Steps[High(LTrace.Steps)].Votes[1].Trust;
    Result.DetailTrustId := LTrace.Steps[High(LTrace.Steps)].Votes[1].TrustId;
    Result.DetailTrustKind :=
      LTrace.Steps[High(LTrace.Steps)].Votes[1].TrustKind;
  end;
  LReply := GenerateWithStopping(AReader, APrompt, [AUnseenHistory],
    TrialOptions, LPolicy, LTrace);
  Result.Unseen := LReply.Output;
end;

procedure ReportEndpoints(const APrompt, ACase, ALabel: String;
  const AEndpoints: TEndpointSet);
begin
  WriteLn('TRUST-ENDPOINT prompt=', APrompt, ' case=', ACase,
    ' view=', ALabel,
    ' brief_hex=', HexBytes(AEndpoints.Brief),
    ' detail_hex=', HexBytes(AEndpoints.Detail),
    ' unseen_hex=', HexBytes(AEndpoints.Unseen),
    ' brief_trust=', FormatFloat('0.000000', AEndpoints.BriefTrust),
    ' brief_kind=', Ord(AEndpoints.BriefTrustKind),
    ' brief_region=', AEndpoints.BriefTrustId,
    ' detail_trust=', FormatFloat('0.000000', AEndpoints.DetailTrust),
    ' detail_kind=', Ord(AEndpoints.DetailTrustKind),
    ' detail_region=', AEndpoints.DetailTrustId);
end;

procedure ReportHistoryTrust(const AReader: TMuseReader;
  const ALabel: String; const ATrust: ITrustGraph);
var
  LEdge: TTrustEdge;
  LId: Cardinal;
  LIsland: TMuseIsland;
  LProvider: String;
  LSpan: RawByteString;
  LStoredSpan: RawByteString;
begin
  for LSpan in ['BR', 'DT'] do
  begin
    LId := 0;
    Check(AReader.FindSpan(LSpan, LId) = rsReady,
      'Expected history-region span is absent from Argo');
    WriteLn('TRUST-REGION view=', ALabel, ' span=', LSpan, ' island=', LId);
    if AReader.ReadIsland(LId, LIsland) = rsReady then
    begin
      for LStoredSpan in LIsland.Spans do
      begin
        if Length(LStoredSpan) <= 2 then
        begin
          WriteLn('TRUST-REGION-SPAN island=', LId,
            ' span_hex=', HexBytes(LStoredSpan));
        end;
      end;
    end;
    for LProvider in ['learned', 'bia'] do
    begin
      if ATrust.Find(trHistoryIsland, LId, LProvider, LEdge) then
      begin
        WriteLn('TRUST-EDGE view=', ALabel, ' span=', LSpan,
          ' provider=', LProvider, ' trials=', LEdge.Trials,
          ' loss=', LEdge.Loss);
      end
      else
      begin
        WriteLn('TRUST-EDGE view=', ALabel, ' span=', LSpan,
          ' provider=', LProvider, ' absent=1');
      end;
    end;
  end;
end;

procedure CheckHeldOutPrompt(const AReader: TMuseReader;
  const APrompt, ABriefHistory, ADetailHistory, AUnseenHistory: RawByteString;
  const ACase: String; const ARequireFixedEquality: Boolean;
  const ATrust, ASwapped: ITrustGraph; var AFixedCorrectPairs: Integer);
var
  LFixed: TEndpointSet;
  LRepeat: TEndpointSet;
  LSwapped: TEndpointSet;
  LTrusted: TEndpointSet;
begin
  LFixed := Endpoints(AReader, APrompt, ABriefHistory, ADetailHistory,
    AUnseenHistory, nil);
  LTrusted := Endpoints(AReader, APrompt, ABriefHistory, ADetailHistory,
    AUnseenHistory, ATrust);
  LSwapped := Endpoints(AReader, APrompt, ABriefHistory, ADetailHistory,
    AUnseenHistory, ASwapped);
  LRepeat := Endpoints(AReader, APrompt, ABriefHistory, ADetailHistory,
    AUnseenHistory, ATrust);
  ReportEndpoints(String(APrompt), ACase, 'fixed', LFixed);
  ReportEndpoints(String(APrompt), ACase, 'trust', LTrusted);
  ReportEndpoints(String(APrompt), ACase, 'swapped', LSwapped);

  if (LFixed.Brief = CShortReply) and (LFixed.Detail = CLongReply) then
  begin
    Inc(AFixedCorrectPairs);
  end;
  if ARequireFixedEquality then
  begin
    Check(LFixed.Brief = LFixed.Detail,
      'Base learner unexpectedly differentiated the same-prefix EOF boundary');
  end
  else
  begin
    Check(not ((LFixed.Brief = CShortReply) and
      (LFixed.Detail = CLongReply)),
      'Base learner unexpectedly solved both opaque history endpoints');
  end;
  Check((LTrusted.Brief = CShortReply) and
    (LTrusted.Detail = CLongReply),
    'History trust failed on a held-out prompt and suffix');
  Check((LSwapped.Brief = CLongReply) and
    (LSwapped.Detail = CShortReply),
    'Swapped history trust did not reverse the held-out endpoint');
  Check((LRepeat.Brief = LTrusted.Brief) and
    (LRepeat.Detail = LTrusted.Detail) and
    (LRepeat.Unseen = LTrusted.Unseen),
    'Repeated trust view changed a held-out decision');
  { The unseen region deliberately exercises the graph's global fallback.
    Its endpoint is reported above rather than asserted to equal either
    history-specific answer. Repeated evaluation still has to be idempotent. }
end;

var
  LDecisions: Int64;
  LError: String;
  LFixedCorrectPairs: Integer;
  LFrames: Int64;
  LGaps: Int64;
  LModel: TMuseModel;
  LRoot: String;
  LSkipped: Int64;
  LStore: TArgoStore;
  LSwapDecisions: Int64;
  LSwapFrames: Int64;
  LSwapGaps: Int64;
  LSwapSkipped: Int64;
  LSwapped: ITrustGraph;
  LTrust: ITrustGraph;

begin
  if ParamCount <> 1 then
  begin
    WriteLn(StdErr, 'Usage: muse.trusthistory <output-dir>');
    Halt(2);
  end;
  LRoot := IncludeTrailingPathDelimiter(ExpandFileName(ParamStr(1))) +
    'trusthistory-' + UIntToStr(GetTickCount64);
  ForceDirectories(LRoot);
  LModel := BuildModel;
  Check(TArgoWriter.WriteModel(LRoot, 'trusthistory', 'v1', LModel, LError),
    'Could not persist trust-history model: ' + LError);
  LStore := TArgoStore.Create(LRoot, 'v1', 256);
  try
    Check(LStore.OpenStatus = rsReady,
      'Trust-history Argo model did not reopen: ' + LStore.LastError);
    LTrust := LearnTrust(LStore, False, LFrames, LDecisions, LGaps, LSkipped);
    LSwapped := LearnTrust(LStore, True, LSwapFrames, LSwapDecisions,
      LSwapGaps, LSwapSkipped);
    Check((LFrames = 64) and (LSwapFrames = 64),
      'Trust learner did not consume the two balanced 32-frame regions');
    Check((LDecisions > 0) and (LSwapDecisions > 0),
      'Trust learner found no stopping decisions');
    WriteLn('TRUST-LEARN normal_frames=', LFrames,
      ' normal_decisions=', LDecisions, ' normal_gaps=', LGaps,
      ' normal_skipped=', LSkipped, ' swapped_frames=', LSwapFrames,
      ' swapped_decisions=', LSwapDecisions, ' swapped_gaps=', LSwapGaps,
      ' swapped_skipped=', LSwapSkipped);
    ReportHistoryTrust(LStore, 'trust', LTrust);
    ReportHistoryTrust(LStore, 'swapped', LSwapped);
    LFixedCorrectPairs := 0;
    CheckHeldOutPrompt(LStore, CModelPrompts[2], 'BR#HELD-A', 'DT#HELD-A',
      'UX#HELD-A', 'text', True, LTrust, LSwapped, LFixedCorrectPairs);
    CheckHeldOutPrompt(LStore, CModelPrompts[3], 'BR#HELD-B', 'DT#HELD-B',
      'UX#HELD-B', 'text', True, LTrust, LSwapped, LFixedCorrectPairs);
    CheckHeldOutPrompt(LStore, CModelPrompts[2], 'BR'#$F1#$F2,
      'DT'#$E1#$E2, 'UX'#$D1#$D2, 'opaque', False, LTrust, LSwapped,
      LFixedCorrectPairs);
    CheckHeldOutPrompt(LStore, CModelPrompts[3], 'BR'#$F3#$F4,
      'DT'#$E3#$E4, 'UX'#$D3#$D4, 'opaque', False, LTrust, LSwapped,
      LFixedCorrectPairs);
    WriteLn('TRUST-BASE correct_pairs=', LFixedCorrectPairs,
      ' total_pairs=4');
  finally
    LStore.Free;
  end;
  WriteLn('PASS real Argo history trust generalizes without suffix leakage');
end.
