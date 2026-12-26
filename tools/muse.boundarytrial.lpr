(*
Copyright (c) 2026 mr-highball
SPDX-License-Identifier: LicenseRef-Muse-NC-1.0
Muse - noncommercial research and use with attribution.
Commercial use requires written permission. See LICENSE and NOTICE.md.
*)
program MuseBoundaryTrial;

{$mode delphi}
{$H+}

uses
  {$IFDEF UNIX}
  cthreads,
  {$ENDIF}
  Classes,
  Math,
  SysUtils,
  TypInfo,
  fpsha256,
  argo.store,
  muse.bia,
  muse.clouds,
  muse.generation,
  muse.model,
  muse.stop.ensemble,
  muse.termination,
  muse.trust,
  muse.trust.store;

const
  SliceSize = 5000000;
  PromptBytes = 32;
  ReferenceBytes = 64;
  DefaultSamples = 12;
  MaximumSamples = 64;
  PreparedSliceSha256 =
    '16b8b889f05ebeb5684d497d49383e8e55eb3634cee2f9a023dcab68cbf64f17';
  FamilyCount = 6;
  FamilyNames: array[0..FamilyCount - 1] of String = (
    'bia', 'vacuum', 'kirchhoff', 'pid', 'negspace', 'petri'
  );
  ProbeCaps: array[0..4] of Integer = (0, 2, 4, 8, -1);

type
  TFamilyMetric = record
    StepOpportunities: Int64;
    StepActive: Int64;
    BoundaryOpportunities: Int64;
    BoundaryActive: Int64;
    StopVotes: Int64;
    ContinueVotes: Int64;
  end;
  TFamilyMetrics = array[0..FamilyCount - 1] of TFamilyMetric;
  TArm = record
    Name: String;
    Policy: TStopPolicy;
    Cap: Integer;
    BiaCount: Integer;
    Trust: Boolean;
    Omitted: String;
  end;
  TArms = array of TArm;
  TArmTotal = record
    Rows: Integer;
    Changed: Integer;
    Matched: Int64;
    OutputBytes: Int64;
    Proposals: Int64;
    TopologyPasses: Int64;
    BoundaryProbes: Int64;
    BoundarySkipped: Int64;
    BoundariesFused: Int64;
    Elapsed: array of QWord;
    Families: TFamilyMetrics;
  end;
  TArmTotals = array of TArmTotal;
  TStringArray = array of String;

function ArgumentValue(const AName: String): String;
var
  LIndex: Integer;
begin
  Result := '';
  for LIndex := 1 to ParamCount - 1 do
  begin
    if ParamStr(LIndex) = AName then
    begin
      Exit(ParamStr(LIndex + 1));
    end;
  end;
end;

function HasArgument(const AName: String): Boolean;
var
  LIndex: Integer;
begin
  for LIndex := 1 to ParamCount do
  begin
    if ParamStr(LIndex) = AName then
    begin
      Exit(True);
    end;
  end;
  Result := False;
end;

function ParseBounded(const AName: String; const ADefault, AMinimum,
  AMaximum: Integer): Integer;
var
  LText: String;
begin
  LText := ArgumentValue(AName);
  if LText = '' then
  begin
    Exit(ADefault);
  end;
  Result := StrToInt(LText);
  if (Result < AMinimum) or (Result > AMaximum) then
  begin
    raise EArgumentOutOfRangeException.Create(AName + ' is out of range');
  end;
end;

function ReadBytes(const AInput: TStream; const ACount: Integer): RawByteString;
begin
  SetLength(Result, ACount);
  if ACount > 0 then
  begin
    AInput.ReadBuffer(Result[1], ACount);
  end;
end;

procedure VerifyPreparedSlice(const AInput: TStream);
const
  BufferBytes = 65536;
var
  LBuffer: array[0..BufferBytes - 1] of Byte;
  LCount: Integer;
  LDigest: AnsiString;
  LHash: TSHA256;
begin
  if AInput.Size <> SliceSize then
  begin
    raise EReadError.Create(
      'Refusing a validation slice that is not exactly 5,000,000 bytes');
  end;
  AInput.Position := 0;
  LHash.Init;
  repeat
    LCount := AInput.Read(LBuffer[0], SizeOf(LBuffer));
    if LCount > 0 then
    begin
      LHash.Update(@LBuffer[0], LCount);
    end;
  until LCount = 0;
  LHash.Final;
  LHash.OutputHexa(LDigest);
  if LowerCase(String(LDigest)) <> PreparedSliceSha256 then
  begin
    raise EReadError.Create('Refusing an unexpected validation slice digest');
  end;
  AInput.Position := 0;
end;

function HexBytes(const AValue: RawByteString): String;
const
  Hex = '0123456789ABCDEF';
var
  LIndex: Integer;
  LValue: Byte;
begin
  SetLength(Result, Length(AValue) * 2);
  for LIndex := 1 to Length(AValue) do
  begin
    LValue := Byte(AValue[LIndex]);
    Result[2 * LIndex - 1] := Hex[1 + LValue shr 4];
    Result[2 * LIndex] := Hex[1 + LValue and $0F];
  end;
end;

function PrefixMatch(const AOutput, AReference: RawByteString): Integer;
begin
  Result := 0;
  while (Result < Length(AOutput)) and (Result < Length(AReference)) and
      (AOutput[Result + 1] = AReference[Result + 1]) do
  begin
    Inc(Result);
  end;
end;

function DecisionTrace(const ATrace: TStopTrace;
  const AFused: Boolean): String;
var
  LDecision: TStopDecision;
begin
  Result := '';
  for LDecision in ATrace.Steps do
  begin
    if Result <> '' then
    begin
      Result := Result + ',';
    end;
    if AFused then
    begin
      Result := Result + IntToStr(Ord(LDecision.Fused));
    end
    else
    begin
      Result := Result + FloatToStrF(LDecision.Effective, ffFixed, 12, 9,
        TFormatSettings.Invariant);
    end;
  end;
end;

function ProviderFamily(const AName: String): String;
var
  LAt: Integer;
begin
  LAt := Pos('@', AName);
  if LAt > 0 then
  begin
    Result := Copy(AName, 1, LAt - 1);
  end
  else
  begin
    Result := AName;
  end;
end;

function FamilyIndex(const AName: String): Integer;
begin
  for Result := 0 to FamilyCount - 1 do
  begin
    if ProviderFamily(AName) = FamilyNames[Result] then
    begin
      Exit;
    end;
  end;
  Result := -1;
end;

procedure AddDecisionMetrics(const APolicy: TStopPolicy;
  const ADecision: TStopDecision; const ABoundary: Boolean;
  var AMetrics: TFamilyMetrics);
var
  LFamily: Integer;
  LIndex: Integer;
  LVote: TStopVote;
begin
  for LIndex := 0 to Min(APolicy.Count - 1, High(ADecision.Votes)) do
  begin
    LFamily := FamilyIndex(APolicy.ProviderName(LIndex));
    if LFamily < 0 then
    begin
      Continue;
    end;
    if ABoundary then
    begin
      Inc(AMetrics[LFamily].BoundaryOpportunities);
    end
    else
    begin
      Inc(AMetrics[LFamily].StepOpportunities);
    end;
    LVote := ADecision.Votes[LIndex];
    if (LVote.Confidence <= 0) or
        (LVote.Directive in [sdVoidNoEvidence, sdVoidBudget, sdConflict]) then
    begin
      Continue;
    end;
    if ABoundary then
    begin
      Inc(AMetrics[LFamily].BoundaryActive);
    end
    else
    begin
      Inc(AMetrics[LFamily].StepActive);
    end;
    if LVote.StopChance > 0.5 then
    begin
      Inc(AMetrics[LFamily].StopVotes);
    end
    else if LVote.StopChance < 0.5 then
    begin
      Inc(AMetrics[LFamily].ContinueVotes);
    end;
  end;
end;

function TraceMetrics(const APolicy: TStopPolicy; const ATrace: TStopTrace;
  out AMetrics: TFamilyMetrics): String;
var
  LDecision: TStopDecision;
  LFamily: Integer;
begin
  AMetrics := Default(TFamilyMetrics);
  for LDecision in ATrace.Steps do
  begin
    AddDecisionMetrics(APolicy, LDecision, False, AMetrics);
  end;
  for LDecision in ATrace.Boundaries do
  begin
    AddDecisionMetrics(APolicy, LDecision, True, AMetrics);
  end;
  Result := '';
  for LFamily := 0 to FamilyCount - 1 do
  begin
    if Result <> '' then
    begin
      Result := Result + ';';
    end;
    Result := Result + FamilyNames[LFamily] + ':' +
      IntToStr(AMetrics[LFamily].StepOpportunities) + ',' +
      IntToStr(AMetrics[LFamily].StepActive) + ',' +
      IntToStr(AMetrics[LFamily].BoundaryOpportunities) + ',' +
      IntToStr(AMetrics[LFamily].BoundaryActive) + ',' +
      IntToStr(AMetrics[LFamily].StopVotes) + ',' +
      IntToStr(AMetrics[LFamily].ContinueVotes);
  end;
end;

procedure AddMetrics(var ATarget: TFamilyMetrics;
  const ASource: TFamilyMetrics);
var
  LFamily: Integer;
begin
  for LFamily := 0 to FamilyCount - 1 do
  begin
    Inc(ATarget[LFamily].StepOpportunities,
      ASource[LFamily].StepOpportunities);
    Inc(ATarget[LFamily].StepActive, ASource[LFamily].StepActive);
    Inc(ATarget[LFamily].BoundaryOpportunities,
      ASource[LFamily].BoundaryOpportunities);
    Inc(ATarget[LFamily].BoundaryActive, ASource[LFamily].BoundaryActive);
    Inc(ATarget[LFamily].StopVotes, ASource[LFamily].StopVotes);
    Inc(ATarget[LFamily].ContinueVotes, ASource[LFamily].ContinueVotes);
  end;
end;

function MetricsText(const AMetrics: TFamilyMetrics): String;
var
  LFamily: Integer;
begin
  Result := '';
  for LFamily := 0 to FamilyCount - 1 do
  begin
    if Result <> '' then
    begin
      Result := Result + ';';
    end;
    Result := Result + FamilyNames[LFamily] + ':' +
      IntToStr(AMetrics[LFamily].StepOpportunities) + ',' +
      IntToStr(AMetrics[LFamily].StepActive) + ',' +
      IntToStr(AMetrics[LFamily].BoundaryOpportunities) + ',' +
      IntToStr(AMetrics[LFamily].BoundaryActive) + ',' +
      IntToStr(AMetrics[LFamily].StopVotes) + ',' +
      IntToStr(AMetrics[LFamily].ContinueVotes);
  end;
end;

function TrustEdgeCount(const APolicy: TStopPolicy): Integer;
begin
  if APolicy.Trust = nil then
  begin
    Exit(0);
  end;
  Result := APolicy.Trust.EdgeCount;
end;

function DefaultPolicyWithout(const AOmitted: String;
  const ATrust: ITrustGraph; const AShared: Boolean;
  const AProbeCap, ABiaCount: Integer): TStopPolicy;
var
  LBia: TBiaOptions;
  LIndex: Integer;
  LVariant: TDefaultBiaVariant;
begin
  Result := Default(TStopPolicy);
  Result.AllowSoftDirectives := True;
  Result.UseLearnedPrior := True;
  Result.SharedBoundaries := AShared;
  Result.SoftByteSuppression := AShared;
  Result.MaxSoftBoundaryProbes := AProbeCap;
  Result.Trust := ATrust;
  if AOmitted <> 'bia' then
  begin
    LBia := DefaultBiaOptions;
    for LIndex := 0 to ABiaCount - 1 do
    begin
      LVariant := DefaultBiaVariants[LIndex];
      LBia.InitialEnergy := LVariant.InitialEnergy;
      LBia.ByteCost := LVariant.ByteCost;
      LBia.RechargeDecay := LVariant.RechargeDecay;
      AddStopProvider(Result, BiaProvider(LBia), 1.0 / Double(ABiaCount));
    end;
  end;
  AddWinnerProvidersWithWeights(Result,
    Ord(AOmitted <> 'vacuum'), Ord(AOmitted <> 'kirchhoff'),
    Ord(AOmitted <> 'pid'), Ord(AOmitted <> 'negspace'),
    Ord(AOmitted <> 'petri'));
end;

procedure AddArm(var AArms: TArms; const AName: String;
  const ATrust: ITrustGraph; const AShared: Boolean;
  const AProbeCap, ABiaCount: Integer; const AOmitted: String);
var
  LExpected: Double;
  LIndex: Integer;
  LProvider: Integer;
  LProvidersInFamily: Integer;
begin
  LIndex := Length(AArms);
  SetLength(AArms, LIndex + 1);
  AArms[LIndex].Name := AName;
  AArms[LIndex].Policy := DefaultPolicyWithout(AOmitted, ATrust, AShared,
    AProbeCap, ABiaCount);
  AArms[LIndex].Cap := AProbeCap;
  AArms[LIndex].BiaCount := ABiaCount;
  AArms[LIndex].Trust := ATrust <> nil;
  AArms[LIndex].Omitted := AOmitted;
  for LProvider := 0 to AArms[LIndex].Policy.Count - 1 do
  begin
    if ProviderFamily(AArms[LIndex].Policy.ProviderName(LProvider)) = 'bia' then
    begin
      LProvidersInFamily := ABiaCount;
    end
    else
    begin
      LProvidersInFamily := 1;
    end;
    LExpected := 1.0 / Double(LProvidersInFamily);
    if Abs(AArms[LIndex].Policy.ProviderShare(LProvider) - LExpected) > 1E-12 then
    begin
      raise EInvalidOpException.CreateFmt(
        '%s provider %d expected %.12f share and received %.12f',
        [AName, LProvider, LExpected, AArms[LIndex].Policy.ProviderShare(LProvider)]);
    end;
  end;
end;

function BuildArms(const ATrust: ITrustGraph): TArms;
var
  LCap: Integer;
  LFamily: String;
begin
  Result := nil;
  if ATrust <> nil then
  begin
    AddArm(Result, 'legacy-learned-2bia', ATrust, False, 0, 2, '');
  end;
  AddArm(Result, 'legacy-prior-2bia', nil, False, 0, 2, '');
  AddArm(Result, 'shared-equal-2bia', nil, True, -1, 2, '');
  AddArm(Result, 'shared-equal-5bia', nil, True, -1, 5, '');
  if ATrust <> nil then
  begin
    AddArm(Result, 'shared-learned-2bia', ATrust, True, -1, 2, '');
    for LCap in ProbeCaps do
    begin
      AddArm(Result, 'shared-learned-5bia-cap-' + IntToStr(LCap), ATrust,
        True, LCap, 5, '');
    end;
    for LFamily in FamilyNames do
    begin
      AddArm(Result, 'shared-learned-5bia-lofo-' + LFamily, ATrust,
        True, -1, 5, LFamily);
    end;
  end;
end;

function GenerationOptions(const AMaxRounds, AMaxBytes: Integer):
  TGenerationOptions;
begin
  Result := DefaultGenerationOptions;
  Result.MaxRounds := AMaxRounds;
  Result.MaxBytes := AMaxBytes;
  Result.Lookup.Islands := 64;
  Result.CloudLookup := DefaultCloudLookupLimits;
  Result.CloudLookup.Clouds := 32;
  Result.CloudLookup.UseScoring := True;
  Result.CloudLookup.UseInCollapse := True;
  Result.CloudLookup.UseSpatialBias := False;
end;

procedure SortTimes(var AValues: array of QWord);
var
  I: Integer;
  J: Integer;
  LValue: QWord;
begin
  for I := 1 to High(AValues) do
  begin
    LValue := AValues[I];
    J := I;
    while (J > 0) and (AValues[J - 1] > LValue) do
    begin
      AValues[J] := AValues[J - 1];
      Dec(J);
    end;
    AValues[J] := LValue;
  end;
end;

function Percentile(const AValues: array of QWord;
  const APercent: Integer): QWord;
var
  LIndex: Integer;
begin
  if Length(AValues) = 0 then
  begin
    Exit(0);
  end;
  LIndex := ((Length(AValues) - 1) * APercent + 99) div 100;
  Result := AValues[Min(High(AValues), LIndex)];
end;

procedure Run(const AReader: TArgoStore; const ASlicePath, AOutputPath: String;
  const ATrust: ITrustGraph; const ASamples, AMaxRounds, AMaxBytes: Integer);
var
  LArm: Integer;
  LArms: TArms;
  LBaseOutput: RawByteString;
  LChanged: Boolean;
  LComparedTo: String;
  LElapsed: QWord;
  LIndex: Integer;
  LInput: TFileStream;
  LMetrics: TFamilyMetrics;
  LOffset: Int64;
  LOptions: TGenerationOptions;
  LOutput: TextFile;
  LPrompt: RawByteString;
  LReference: RawByteString;
  LReply: TReplyGraph;
  LSharedReady: Boolean;
  LSharedOutput: RawByteString;
  LStart: QWord;
  LTotals: TArmTotals;
  LTrace: TStopTrace;
  LTraceText: String;
  LTrustEdges: Integer;
begin
  LArms := BuildArms(ATrust);
  SetLength(LTotals, Length(LArms));
  LOptions := GenerationOptions(AMaxRounds, AMaxBytes);
  LInput := TFileStream.Create(ASlicePath, fmOpenRead or fmShareDenyWrite);
  try
    VerifyPreparedSlice(LInput);
    AssignFile(LOutput, AOutputPath);
    Rewrite(LOutput);
    try
      WriteLn(LOutput,
        'kind', #9, 'arm', #9, 'sample', #9, 'offset', #9, 'cap', #9,
        'bia_count', #9, 'trust', #9, 'trust_edges', #9, 'omitted', #9,
        'prompt_hex', #9,
        'output_hex', #9, 'reference_hex', #9, 'prefix', #9,
        'output_bytes', #9, 'changed', #9, 'compared_to', #9,
        'reason', #9, 'budget', #9,
        'elapsed_ms', #9, 'proposals', #9, 'topology_passes', #9,
        'soft_probes', #9, 'soft_skipped', #9, 'boundaries_fused', #9,
        'p95_ms', #9, 'selected_effective', #9, 'selected_fused', #9,
        'family_metrics');
      for LIndex := 0 to ASamples - 1 do
      begin
        LOffset := Int64(2 * LIndex + 1) *
          (SliceSize - PromptBytes - ReferenceBytes) div (2 * ASamples);
        LInput.Position := LOffset;
        LPrompt := ReadBytes(LInput, PromptBytes);
        LReference := ReadBytes(LInput, ReferenceBytes);
        LBaseOutput := '';
        LSharedReady := False;
        LSharedOutput := '';
        for LArm := 0 to High(LArms) do
        begin
          AReader.ResetStats;
          LStart := GetTickCount64;
          LReply := GenerateWithStopping(AReader, LPrompt, nil, LOptions,
            LArms[LArm].Policy, LTrace);
          LElapsed := GetTickCount64 - LStart;
          if LArm = 0 then
          begin
            LBaseOutput := LReply.Output;
          end;
          if LArms[LArm].Name = 'shared-learned-5bia-cap--1' then
          begin
            LSharedOutput := LReply.Output;
            LSharedReady := True;
          end;
          if LArms[LArm].Omitted <> '' then
          begin
            if not LSharedReady then
            begin
              raise EInvalidOpException.Create(
                'LOFO arm precedes its shared comparison');
            end;
            LComparedTo := 'shared-learned-5bia-cap--1';
            LChanged := LReply.Output <> LSharedOutput;
          end
          else
          begin
            LComparedTo := LArms[0].Name;
            LChanged := LReply.Output <> LBaseOutput;
          end;
          LTraceText := TraceMetrics(LArms[LArm].Policy, LTrace, LMetrics);
          Inc(LTotals[LArm].Rows);
          Inc(LTotals[LArm].Changed, Ord(LChanged));
          Inc(LTotals[LArm].Matched, PrefixMatch(LReply.Output, LReference));
          Inc(LTotals[LArm].OutputBytes, Length(LReply.Output));
          Inc(LTotals[LArm].Proposals, LTrace.Proposals);
          Inc(LTotals[LArm].TopologyPasses, LTrace.TopologyPasses);
          Inc(LTotals[LArm].BoundaryProbes, LTrace.SoftBoundaryProbes);
          Inc(LTotals[LArm].BoundarySkipped, LTrace.SoftBoundarySkipped);
          Inc(LTotals[LArm].BoundariesFused, LTrace.BoundariesFused);
          SetLength(LTotals[LArm].Elapsed, LTotals[LArm].Rows);
          LTotals[LArm].Elapsed[LTotals[LArm].Rows - 1] := LElapsed;
          AddMetrics(LTotals[LArm].Families, LMetrics);
          if LArms[LArm].Policy.Trust <> nil then
          begin
            LTrustEdges := LArms[LArm].Policy.Trust.EdgeCount;
          end
          else
          begin
            LTrustEdges := 0;
          end;
          WriteLn(LOutput,
            'row', #9, LArms[LArm].Name, #9, LIndex, #9, LOffset, #9,
            LArms[LArm].Cap, #9, LArms[LArm].BiaCount, #9,
            Ord(LArms[LArm].Trust), #9,
            LTrustEdges, #9, LArms[LArm].Omitted, #9, HexBytes(LPrompt), #9,
            HexBytes(LReply.Output), #9, HexBytes(LReference), #9,
            PrefixMatch(LReply.Output, LReference), #9,
            Length(LReply.Output), #9, Ord(LChanged), #9, LComparedTo, #9,
            GetEnumName(TypeInfo(TGenerationReason), Ord(LReply.Reason)), #9,
            GetEnumName(TypeInfo(TGenerationBudget),
              Ord(LReply.Diagnostics.Budget)), #9,
            LElapsed, #9, LTrace.Proposals, #9, LTrace.TopologyPasses, #9,
            LTrace.SoftBoundaryProbes, #9, LTrace.SoftBoundarySkipped, #9,
            LTrace.BoundariesFused, #9, '-', #9,
            DecisionTrace(LTrace, False), #9, DecisionTrace(LTrace, True), #9,
            LTraceText);
          Flush(LOutput);
        end;
      end;
      for LArm := 0 to High(LArms) do
      begin
        SortTimes(LTotals[LArm].Elapsed);
        if LArms[LArm].Omitted <> '' then
        begin
          LComparedTo := 'shared-learned-5bia-cap--1';
        end
        else
        begin
          LComparedTo := LArms[0].Name;
        end;
        WriteLn(LOutput,
          'summary', #9, LArms[LArm].Name, #9, LTotals[LArm].Rows, #9,
          '-', #9, LArms[LArm].Cap, #9, LArms[LArm].BiaCount, #9,
          Ord(LArms[LArm].Trust), #9,
          TrustEdgeCount(LArms[LArm].Policy), #9,
          LArms[LArm].Omitted, #9, '-', #9, '-', #9, '-', #9,
          LTotals[LArm].Matched, #9, LTotals[LArm].OutputBytes, #9,
          LTotals[LArm].Changed, #9, LComparedTo, #9,
          '-', #9, '-', #9,
          Percentile(LTotals[LArm].Elapsed, 50), #9,
          LTotals[LArm].Proposals, #9, LTotals[LArm].TopologyPasses, #9,
          LTotals[LArm].BoundaryProbes, #9,
          LTotals[LArm].BoundarySkipped, #9,
          LTotals[LArm].BoundariesFused, #9,
          Percentile(LTotals[LArm].Elapsed, 95), #9,
          '-', #9, '-', #9,
          MetricsText(LTotals[LArm].Families));
      end;
    finally
      CloseFile(LOutput);
    end;
  finally
    LInput.Free;
  end;
end;

procedure ShowUsage;
begin
  WriteLn('muse.boundarytrial ARGO_ROOT REVISION PREPARED_5M_SLICE OUTPUT.tsv');
  WriteLn('  [--trust GRAPH] [--samples 1..64] [--max-rounds 1..256]');
  WriteLn('  [--max-bytes 1..256]');
  WriteLn('family_metrics fields are step opportunities, step active, boundary');
  WriteLn('  opportunities, boundary active, stop votes, continue votes.');
  WriteLn('LOFO rows compare with the full shared learned five-Bia arm.');
end;

procedure CheckArguments;
var
  LIndex: Integer;
  LName: String;
begin
  if ParamCount < 4 then
  begin
    ShowUsage;
    Halt(2);
  end;
  LIndex := 5;
  while LIndex <= ParamCount do
  begin
    LName := ParamStr(LIndex);
    if not ((LName = '--trust') or (LName = '--samples') or
        (LName = '--max-rounds') or (LName = '--max-bytes')) then
    begin
      raise EArgumentException.Create('Unknown argument ' + LName);
    end;
    if LIndex = ParamCount then
    begin
      raise EArgumentException.Create('Missing value for ' + LName);
    end;
    Inc(LIndex, 2);
  end;
end;

procedure Main;
var
  LError: String;
  LReader: TArgoStore;
  LSamples: Integer;
  LMaxRounds: Integer;
  LMaxBytes: Integer;
  LTrust: ITrustGraph;
begin
  CheckArguments;
  LSamples := ParseBounded('--samples', DefaultSamples, 1, MaximumSamples);
  LMaxRounds := ParseBounded('--max-rounds', 48, 1, 256);
  LMaxBytes := ParseBounded('--max-bytes', 48, 1, 256);
  LReader := TArgoStore.Create(ParamStr(1), ParamStr(2), 512);
  try
    if LReader.OpenStatus <> rsReady then
    begin
      raise EReadError.Create('Cannot open revision: ' + LReader.LastError);
    end;
    if LReader.FullValidation(LError) <> rsReady then
    begin
      raise EReadError.Create('Revision validation failed: ' + LError);
    end;
    if ArgumentValue('--trust') <> '' then
    begin
      LTrust := OpenTrustGraph(ArgumentValue('--trust'));
      CheckTrustRevision(LTrust, LReader.ModelId, LReader.Revision);
    end
    else
    begin
      LTrust := LReader.StoppingTrust;
    end;
    Run(LReader, ParamStr(3), ParamStr(4), LTrust, LSamples,
      LMaxRounds, LMaxBytes);
  finally
    LReader.Free;
  end;
end;

begin
  try
    Main;
  except
    on LException: Exception do
    begin
      WriteLn(StdErr, 'muse.boundarytrial: ', LException.Message);
      ExitCode := 2;
    end;
  end;
end.
