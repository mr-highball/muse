(*
Copyright (c) 2026 mr-highball
SPDX-License-Identifier: LicenseRef-Muse-NC-1.0
Muse - noncommercial research and use with attribution.
Commercial use requires written permission. See LICENSE and NOTICE.md.
*)
program MuseStopTrial;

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
  muse.termination;

const
  SampleCount = 32;
  SliceSize = 5000000;
  GlobalBase = 90000000;
  PromptBytes = 16;
  ReferenceBytes = 24;
  IslandBudget = 64;
  PreparedSliceSha256 =
    '16b8b889f05ebeb5684d497d49383e8e55eb3634cee2f9a023dcab68cbf64f17';
  FreePrompts: array[0..5] of RawByteString = (
    'The capital of France is ',
    'In the year ',
    'A bird can ',
    'What is a computer?',
    '<title>History of ',
    'Wikipedia is a '
  );

type
  TEvalMode = (
    emIslandsOnly,
    emCloudHints,
    emCloudScoring,
    emCloudWfc,
    emCloudWfcSpatial
  );
  TTrialPolicy = (tpBaseline, tpLearned, tpBia, tpBlend);
  TTrialConfig = record
    LearnedWeight: Double;
    BiaWeight: Double;
    CloudWeight: Double;
    Bia: TBiaOptions;
  end;

var
  GConfig: TTrialConfig;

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

function ParseInvariantFloat(const AText, AName: String): Double;
begin
  if not TryStrToFloat(AText, Result, TFormatSettings.Invariant) or
    IsNan(Result) or IsInfinite(Result) then
  begin
    raise EArgumentException.Create('Invalid ' + AName + ' value');
  end;
end;

procedure CheckArguments;
var
  LArg: String;
  LEval: Boolean;
  LIndex: Integer;
  LPromptCount: Integer;
  LSeen: TStringList;
begin
  LEval := ParamStr(1) = 'eval';
  LIndex := 4;
  if LEval then
  begin
    LIndex := 6;
  end;
  LPromptCount := 0;
  LSeen := TStringList.Create;
  try
    while LIndex <= ParamCount do
    begin
      LArg := ParamStr(LIndex);
      if (LArg <> '--history-file') and (LArg <> '--history-hex') then
      begin
        if LSeen.IndexOf(LArg) >= 0 then
        begin
          raise EArgumentException.Create('Duplicate switch ' + LArg);
        end;
        LSeen.Add(LArg);
      end;
      Inc(LIndex);
      if (LArg = '--explore') or (LArg = '--fixed-power') or
          ((not LEval) and (LArg = '--validate')) then
      begin
        Continue;
      end;
      if (not LEval) and ((LArg = '--prompt-hex') or (LArg = '--prompt-file')) then
      begin
        Inc(LPromptCount);
      end
      else if (LArg <> '--weights') and (LArg <> '--initial-energy') and
        (LArg <> '--byte-cost') and (LArg <> '--decay') and (LEval or
        ((LArg <> '--policy') and (LArg <> '--cloud-mode') and
        (LArg <> '--history-file') and (LArg <> '--history-hex'))) then
      begin
        raise EArgumentException.Create('Unknown switch ' + LArg);
      end;
      if (LIndex > ParamCount) or ParamStr(LIndex).StartsWith('--') or
        ((ParamStr(LIndex) = '') and (LArg <> '--prompt-hex') and
        (LArg <> '--history-hex')) then
      begin
        raise EArgumentException.Create('Missing value for ' + LArg);
      end;
      Inc(LIndex);
    end;
    if (not LEval) and (LPromptCount <> 1) then
    begin
      raise EArgumentException.Create('Expected one prompt source');
    end;
  finally
    LSeen.Free;
  end;
end;

procedure LoadConfiguration;
var
  LFirst: Integer;
  LSecond: Integer;
  LText: String;
begin
  GConfig := Default(TTrialConfig);
  GConfig.LearnedWeight := 1;
  GConfig.BiaWeight := 1;
  GConfig.CloudWeight := 0;
  GConfig.Bia := DefaultBiaOptions;
  GConfig.Bia.Adaptive := not HasArgument('--fixed-power');
  LText := ArgumentValue('--weights');
  if LText <> '' then
  begin
    LFirst := Pos(',', LText);
    LSecond := Pos(',', Copy(LText, LFirst + 1, MaxInt));
    if (LFirst < 2) or (LSecond < 2) then
    begin
      raise EArgumentException.Create(
        '--weights expects learned,bia,cloud invariant decimals');
    end;
    Inc(LSecond, LFirst);
    GConfig.LearnedWeight := ParseInvariantFloat(
      Copy(LText, 1, LFirst - 1), 'learned weight');
    GConfig.BiaWeight := ParseInvariantFloat(
      Copy(LText, LFirst + 1, LSecond - LFirst - 1), 'Bia weight');
    GConfig.CloudWeight := ParseInvariantFloat(
      Copy(LText, LSecond + 1, MaxInt), 'cloud weight');
  end;
  if ArgumentValue('--initial-energy') <> '' then
  begin
    GConfig.Bia.InitialEnergy := ParseInvariantFloat(
      ArgumentValue('--initial-energy'), 'initial energy');
  end;
  if ArgumentValue('--byte-cost') <> '' then
  begin
    GConfig.Bia.ByteCost := ParseInvariantFloat(
      ArgumentValue('--byte-cost'), 'byte cost');
  end;
  if ArgumentValue('--decay') <> '' then
  begin
    GConfig.Bia.RechargeDecay := ParseInvariantFloat(
      ArgumentValue('--decay'), 'decay');
  end;
  if (GConfig.LearnedWeight < 0) or (GConfig.BiaWeight < 0) or
      (GConfig.CloudWeight < 0) then
  begin
    raise EArgumentException.Create('Provider weights must not be negative');
  end;
  if (GConfig.LearnedWeight = 0) and (GConfig.BiaWeight = 0) and
    (GConfig.CloudWeight = 0) then
  begin
    raise EArgumentException.Create('Supply at least one positive blend weight');
  end;
  { Validate before opening the model or creating the output file. }
  BiaProvider(GConfig.Bia);
end;

function HexBytes(const ABytes: RawByteString): String;
var
  LIndex: Integer;
begin
  Result := '';
  for LIndex := 1 to Length(ABytes) do
  begin
    Result := Result + IntToHex(Byte(ABytes[LIndex]), 2);
  end;
end;

function ParseHex(const AText: String): RawByteString;
var
  LIndex: Integer;
  LValue: Integer;
begin
  if Odd(Length(AText)) then
  begin
    raise EArgumentException.Create('Hex input must contain complete bytes');
  end;
  SetLength(Result, Length(AText) div 2);
  for LIndex := 1 to Length(Result) do
  begin
    if not TryStrToInt('$' + Copy(AText, 2 * LIndex - 1, 2), LValue) then
    begin
      raise EArgumentException.Create('Invalid hex byte at position ' +
        IntToStr(2 * LIndex - 1));
    end;
    Result[LIndex] := AnsiChar(Byte(LValue));
  end;
end;

function ReadAllBytes(const APath: String): RawByteString;
var
  LInput: TFileStream;
begin
  LInput := TFileStream.Create(APath, fmOpenRead or fmShareDenyWrite);
  try
    if LInput.Size > High(Integer) then
    begin
      raise EReadError.Create('Input is too large for one prompt or history frame');
    end;
    SetLength(Result, Integer(LInput.Size));
    if Length(Result) > 0 then
    begin
      LInput.ReadBuffer(Result[1], Length(Result));
    end;
  finally
    LInput.Free;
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

function ModeName(const AMode: TEvalMode): String;
const
  Names: array[TEvalMode] of String = (
    'islands-only',
    'cloud-hints',
    'cloud-scoring',
    'cloud-wfc',
    'cloud-wfc-spatial'
  );
begin
  Result := Names[AMode];
end;

function PolicyName(const APolicy: TTrialPolicy): String;
const
  Names: array[TTrialPolicy] of String = (
    'baseline', 'learned', 'bia', 'blend'
  );
begin
  Result := Names[APolicy];
end;

function StopModeName(const AExplore: Boolean): String;
begin
  if AExplore then
  begin
    Result := 'explore';
  end
  else
  begin
    Result := 'supported';
  end;
end;

function ProviderOrder(const APolicy: TTrialPolicy): String;
begin
  Result := '';
  if (APolicy = tpLearned) or ((APolicy = tpBlend) and (GConfig.LearnedWeight > 0)) then
  begin
    Result := 'learned';
  end;
  if (APolicy = tpBia) or ((APolicy = tpBlend) and (GConfig.BiaWeight > 0)) then
  begin
    if Result <> '' then
    begin
      Result := Result + ',';
    end;
    Result := Result + 'bia';
  end;
  if (APolicy = tpBlend) and (GConfig.CloudWeight > 0) then
  begin
    if Result <> '' then
    begin
      Result := Result + ',';
    end;
    Result := Result + 'cloud';
  end;
end;

function ParseMode(const AName: String): TEvalMode;
var
  LMode: TEvalMode;
begin
  for LMode := Low(TEvalMode) to High(TEvalMode) do
  begin
    if SameText(AName, ModeName(LMode)) then
    begin
      Exit(LMode);
    end;
  end;
  raise EArgumentException.Create('Unknown cloud mode: ' + AName);
end;

function ParsePolicy(const AName: String): TTrialPolicy;
var
  LPolicy: TTrialPolicy;
begin
  for LPolicy := Low(TTrialPolicy) to High(TTrialPolicy) do
  begin
    if SameText(AName, PolicyName(LPolicy)) then
    begin
      Exit(LPolicy);
    end;
  end;
  raise EArgumentException.Create('Unknown stopping policy: ' + AName);
end;

function ModeOptions(const AMode: TEvalMode): TGenerationOptions;
begin
  Result := DefaultGenerationOptions;
  Result.Lookup.Islands := IslandBudget;
  case AMode of
    emIslandsOnly:
      Result.CloudLookup := Default(TCloudLookupLimits);
    emCloudHints:
    begin
      Result.CloudLookup := DefaultCloudLookupLimits;
      Result.CloudLookup.UseScoring := False;
      Result.CloudLookup.UseInCollapse := False;
      Result.CloudLookup.UseSpatialBias := False;
    end;
    emCloudScoring:
    begin
      Result.CloudLookup := DefaultCloudLookupLimits;
      Result.CloudLookup.UseScoring := True;
      Result.CloudLookup.UseInCollapse := False;
      Result.CloudLookup.UseSpatialBias := False;
    end;
    emCloudWfc:
    begin
      Result.CloudLookup := DefaultCloudLookupLimits;
      Result.CloudLookup.UseScoring := True;
      Result.CloudLookup.UseInCollapse := True;
      Result.CloudLookup.UseSpatialBias := False;
    end;
    emCloudWfcSpatial:
    begin
      Result.CloudLookup := DefaultCloudLookupLimits;
      Result.CloudLookup.UseScoring := True;
      Result.CloudLookup.UseInCollapse := True;
      Result.CloudLookup.UseSpatialBias := True;
    end;
  end;
end;

function MakeStopPolicy(const AKind: TTrialPolicy;
  const AExplore: Boolean): TStopPolicy;
begin
  Result := Default(TStopPolicy);
  if AExplore then
  begin
    Result.Mode := smExplore;
  end
  else
  begin
    Result.Mode := smSupported;
  end;
  case AKind of
    tpBaseline:
      ;
    tpLearned:
      AddStopProvider(Result, LearnedStopProvider);
    tpBia:
      AddStopProvider(Result, BiaProvider(GConfig.Bia));
    tpBlend:
    begin
      if GConfig.LearnedWeight > 0 then
      begin
        AddStopProvider(Result, LearnedStopProvider, GConfig.LearnedWeight);
      end;
      if GConfig.BiaWeight > 0 then
      begin
        AddStopProvider(Result, BiaProvider(GConfig.Bia), GConfig.BiaWeight);
      end;
      if GConfig.CloudWeight > 0 then
      begin
        AddStopProvider(Result, CloudStopProvider, GConfig.CloudWeight);
      end;
    end;
  end;
end;

function GenerateTrial(const AReader: TMuseReader;
  const APrompt: RawByteString; const AHistory: TMuseSpans;
  const AOptions: TGenerationOptions; const AKind: TTrialPolicy;
  const AExplore: Boolean; out ATrace: TStopTrace): TReplyGraph;
var
  LPolicy: TStopPolicy;
begin
  ATrace := Default(TStopTrace);
  if AKind = tpBaseline then
  begin
    Exit(Generate(AReader, APrompt, AHistory, AOptions));
  end;
  LPolicy := MakeStopPolicy(AKind, AExplore);
  Result := GenerateWithStopping(AReader, APrompt, AHistory, AOptions,
    LPolicy, ATrace);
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

function VoteValues(const ATrace: TStopTrace; const AField: Integer): String;
var
  LDecision: TStopDecision;
  LFirst: Boolean;
  LVote: TStopVote;
  LValue: Double;
begin
  Result := '';
  LFirst := True;
  for LDecision in ATrace.Steps do
  begin
    for LVote in LDecision.Votes do
    begin
      case AField of
        0: LValue := BiaReading(LVote).EnergyBefore;
        1: LValue := BiaReading(LVote).Cost;
        2: LValue := BiaReading(LVote).Recharge;
        3: LValue := BiaReading(LVote).EnergyAfter;
        4: LValue := BiaReading(LVote).Decay;
        5: LValue := LVote.Confidence;
        7: LValue := BiaReading(LVote).IslandScale;
        8: LValue := BiaReading(LVote).CloudScale;
      else
        LValue := LVote.StopChance;
      end;
      if not LFirst then
      begin
        Result := Result + ',';
      end;
      Result := Result + FloatToStrF(LValue, ffFixed, 12, 6,
        TFormatSettings.Invariant);
      LFirst := False;
    end;
  end;
end;

function TraceFlags(const ATrace: TStopTrace; const AFlag: Integer): String;
var
  LDecision: TStopDecision;
  LFirst: Boolean;
  LValue: Boolean;
begin
  Result := '';
  LFirst := True;
  for LDecision in ATrace.Steps do
  begin
    case AFlag of
      0: LValue := LDecision.Terminal;
      1: LValue := LDecision.Exhausted;
    else
      LValue := LDecision.Exploratory;
    end;
    if not LFirst then
    begin
      Result := Result + ',';
    end;
    Result := Result + IntToStr(Ord(LValue));
    LFirst := False;
  end;
end;

function TraceNewCount(const ATrace: TStopTrace;
  const AClouds: Boolean): String;
var
  LDecision: TStopDecision;
  LFirst: Boolean;
  LVote: TStopVote;
begin
  Result := '';
  LFirst := True;
  for LDecision in ATrace.Steps do
  begin
    for LVote in LDecision.Votes do
    begin
      if not LFirst then
      begin
        Result := Result + ',';
      end;
      if AClouds then
      begin
        Result := Result + IntToStr(BiaReading(LVote).NewClouds);
      end
      else
      begin
        Result := Result + IntToStr(BiaReading(LVote).NewIslands);
      end;
      LFirst := False;
    end;
  end;
end;

function StopCause(const AReply: TReplyGraph; const ATrace: TStopTrace): String;
var
  LDecision: TStopDecision;
begin
  if not AReply.HasCandidate then
  begin
    Exit('no-candidate');
  end;
  if AReply.Reason <> grComplete then
  begin
    Exit(GetEnumName(TypeInfo(TGenerationReason), Ord(AReply.Reason)));
  end;
  if Length(ATrace.Steps) = 0 then
  begin
    Exit('native-terminal');
  end;
  LDecision := ATrace.Steps[High(ATrace.Steps)];
  if LDecision.Learned >= 1 then
  begin
    Exit('learned-terminal');
  end;
  if LDecision.Exploratory then
  begin
    Exit('provider-exploratory');
  end;
  if LDecision.Exhausted and LDecision.Terminal and
      (LDecision.Effective >= 0.5) then
  begin
    Exit('provider-depletion');
  end;
  if LDecision.Terminal then
  begin
    Exit('provider-supported');
  end;
  Result := 'learned-terminal';
end;

procedure WriteHeader(var AOutput: TextFile);
begin
  WriteLn(AOutput, 'policy'#9'provider_order'#9'learned_weight'#9 +
    'bia_weight'#9'cloud_weight'#9'adaptive_power'#9'initial_energy'#9 +
    'byte_cost'#9'recharge_decay'#9 +
    'stop_mode'#9'cloud_mode'#9 +
    'index'#9'offset'#9 +
    'prompt_hex'#9'output_hex'#9'reference_hex'#9'match'#9'bytes'#9 +
    'premature_stop'#9'reference_overrun'#9'candidate'#9'reason'#9 +
    'budget'#9'stop_cause'#9'rounds'#9'unresolved'#9'lookup_limited'#9 +
    'cloud_limited'#9'model_islands'#9'model_clouds'#9'active_clouds'#9 +
    'cloud_reads'#9'uncertainty'#9 +
    'elapsed_ms'#9'island_bytes'#9'cloud_bytes'#9'decoded_islands'#9 +
    'decoded_clouds'#9'proposals'#9'topology_passes'#9'learned_path'#9 +
    'effective_path'#9'terminal_path'#9'exhausted_path'#9'exploratory_path'#9 +
    'energy_before'#9'cost'#9'recharge'#9'energy_after'#9'decay'#9 +
    'new_islands'#9'new_clouds'#9'vote_confidence'#9'vote_stop_chance'#9 +
    'island_scale'#9'cloud_scale');
end;

function DecisionValues(const ATrace: TStopTrace;
  const AEffective: Boolean): String;
var
  LDecision: TStopDecision;
  LFirst: Boolean;
  LValue: Double;
begin
  Result := '';
  LFirst := True;
  for LDecision in ATrace.Steps do
  begin
    if AEffective then
    begin
      LValue := LDecision.Effective;
    end
    else
    begin
      LValue := LDecision.Learned;
    end;
    if not LFirst then
    begin
      Result := Result + ',';
    end;
    Result := Result + FloatToStrF(LValue, ffFixed, 12, 6,
      TFormatSettings.Invariant);
    LFirst := False;
  end;
end;

procedure WriteResult(var AOutput: TextFile; const APolicy: TTrialPolicy;
  const AExplore: Boolean; const AMode: TEvalMode; const AIndex: Integer;
  const AOffset: Int64; const APrompt, AReference: RawByteString;
  const AReply: TReplyGraph; const ATrace: TStopTrace;
  const AStats: TArgoReadStats; const AElapsed: QWord;
  const AModelIslands, AModelClouds: Cardinal);
var
  LMatch: Integer;
  LPremature: Boolean;
  LReferenceOverrun: Boolean;
begin
  if AOffset >= 0 then
  begin
    LMatch := PrefixMatch(AReply.Output, AReference);
  end
  else
  begin
    LMatch := -1;
  end;
  LPremature := (AOffset >= 0) and (AReply.Reason = grComplete) and
    (Length(AReply.Output) > 0) and (LMatch = Length(AReply.Output)) and
    (Length(AReply.Output) < Length(AReference));
  LReferenceOverrun := (AOffset >= 0) and
    (LMatch = Length(AReference)) and
    (Length(AReply.Output) > Length(AReference));
  WriteLn(AOutput, PolicyName(APolicy), #9, ProviderOrder(APolicy), #9,
    GConfig.LearnedWeight:0:6, #9, GConfig.BiaWeight:0:6, #9,
    GConfig.CloudWeight:0:6, #9, Ord(GConfig.Bia.Adaptive), #9,
    GConfig.Bia.InitialEnergy:0:6, #9, GConfig.Bia.ByteCost:0:6, #9,
    GConfig.Bia.RechargeDecay:0:6, #9,
    StopModeName(AExplore), #9, ModeName(AMode), #9,
    AIndex, #9, AOffset, #9, HexBytes(APrompt), #9,
    HexBytes(AReply.Output), #9, HexBytes(AReference), #9, LMatch, #9,
    Length(AReply.Output), #9, Ord(LPremature), #9,
    Ord(LReferenceOverrun), #9, Ord(AReply.HasCandidate), #9,
    GetEnumName(TypeInfo(TGenerationReason), Ord(AReply.Reason)), #9,
    GetEnumName(TypeInfo(TGenerationBudget), Ord(AReply.Diagnostics.Budget)), #9,
    StopCause(AReply, ATrace), #9, AReply.Rounds, #9, AReply.Unresolved, #9,
    Ord(AReply.Diagnostics.LookupLimited), #9, Ord(AReply.CloudLimited), #9,
    AModelIslands, #9, AModelClouds, #9, Length(AReply.ActiveClouds), #9,
    AReply.CloudReads, #9,
    AReply.Uncertainty:0:6, #9, AElapsed, #9, AStats.BytesRead, #9,
    AStats.CloudBytesRead, #9, AStats.DecodedIslands, #9,
    AStats.DecodedClouds, #9, ATrace.Proposals, #9,
    ATrace.TopologyPasses, #9, DecisionValues(ATrace, False), #9,
    DecisionValues(ATrace, True), #9, TraceFlags(ATrace, 0), #9,
    TraceFlags(ATrace, 1), #9, TraceFlags(ATrace, 2), #9,
    VoteValues(ATrace, 0), #9, VoteValues(ATrace, 1), #9,
    VoteValues(ATrace, 2), #9, VoteValues(ATrace, 3), #9,
    VoteValues(ATrace, 4), #9, TraceNewCount(ATrace, False), #9,
    TraceNewCount(ATrace, True), #9, VoteValues(ATrace, 5), #9,
    VoteValues(ATrace, 6), #9, VoteValues(ATrace, 7), #9,
    VoteValues(ATrace, 8));
end;

procedure RunOne(const AReader: TArgoStore; const APrompt: RawByteString;
  const AHistory: TMuseSpans; const AMode: TEvalMode;
  const APolicy: TTrialPolicy; const AExplore: Boolean);
var
  LElapsed: QWord;
  LOptions: TGenerationOptions;
  LReply: TReplyGraph;
  LStart: QWord;
  LStats: TArgoReadStats;
  LTrace: TStopTrace;
begin
  LOptions := ModeOptions(AMode);
  AReader.ClearCache;
  AReader.ResetStats;
  LStart := GetTickCount64;
  LReply := GenerateTrial(AReader, APrompt, AHistory, LOptions, APolicy,
    AExplore, LTrace);
  LElapsed := GetTickCount64 - LStart;
  LStats := AReader.Stats;
  WriteHeader(Output);
  WriteResult(Output, APolicy, AExplore, AMode, 0, -1, APrompt, '', LReply,
    LTrace, LStats, LElapsed, AReader.IslandCount, AReader.CloudCount);
end;

procedure RunEvaluation(const AReader: TArgoStore; const ASlicePath,
  AOutputPath: String; const AExplore: Boolean);
var
  LElapsed: QWord;
  LIndex: Integer;
  LInput: TFileStream;
  LMatch: Integer;
  LMode: TEvalMode;
  LOffset: Int64;
  LOptions: TGenerationOptions;
  LOutput: TextFile;
  LPolicy: TTrialPolicy;
  LPrompt: RawByteString;
  LReference: RawByteString;
  LReply: TReplyGraph;
  LStart: QWord;
  LStats: TArgoReadStats;
  LTrace: TStopTrace;
  LFirstHits: array[TTrialPolicy, TEvalMode] of Integer;
  LTwoHits: array[TTrialPolicy, TEvalMode] of Integer;
  LMatched: array[TTrialPolicy, TEvalMode] of Integer;
  LPremature: array[TTrialPolicy, TEvalMode] of Integer;
begin
  FillChar(LFirstHits, SizeOf(LFirstHits), 0);
  FillChar(LTwoHits, SizeOf(LTwoHits), 0);
  FillChar(LMatched, SizeOf(LMatched), 0);
  FillChar(LPremature, SizeOf(LPremature), 0);
  LInput := TFileStream.Create(ASlicePath, fmOpenRead or fmShareDenyWrite);
  try
    VerifyPreparedSlice(LInput);
    AssignFile(LOutput, AOutputPath);
    Rewrite(LOutput);
    try
      WriteHeader(LOutput);
      for LPolicy := Low(TTrialPolicy) to High(TTrialPolicy) do
      begin
        for LMode := Low(TEvalMode) to High(TEvalMode) do
        begin
          LOptions := ModeOptions(LMode);
          AReader.ClearCache;
          for LIndex := 0 to SampleCount + Length(FreePrompts) - 1 do
          begin
            if LIndex < SampleCount then
            begin
              LOffset := Int64(LIndex) * (SliceSize - PromptBytes - 1) div
                (SampleCount - 1);
              LInput.Position := LOffset;
              LPrompt := ReadBytes(LInput, PromptBytes);
              if SliceSize - LInput.Position < ReferenceBytes then
              begin
                LReference := ReadBytes(LInput,
                  Integer(SliceSize - LInput.Position));
              end
              else
              begin
                LReference := ReadBytes(LInput, ReferenceBytes);
              end;
            end
            else
            begin
              LOffset := -1;
              LPrompt := FreePrompts[LIndex - SampleCount];
              LReference := '';
            end;
            AReader.ResetStats;
            LStart := GetTickCount64;
            LReply := GenerateTrial(AReader, LPrompt, nil, LOptions,
              LPolicy, AExplore, LTrace);
            LElapsed := GetTickCount64 - LStart;
            LStats := AReader.Stats;
            if LOffset >= 0 then
            begin
              WriteResult(LOutput, LPolicy, AExplore, LMode, LIndex,
                GlobalBase + LOffset, LPrompt, LReference, LReply, LTrace,
                LStats, LElapsed, AReader.IslandCount, AReader.CloudCount);
            end
            else
            begin
              WriteResult(LOutput, LPolicy, AExplore, LMode, LIndex, -1,
                LPrompt, LReference, LReply, LTrace, LStats, LElapsed,
                AReader.IslandCount, AReader.CloudCount);
            end;
            if LOffset >= 0 then
            begin
              LMatch := PrefixMatch(LReply.Output, LReference);
              Inc(LFirstHits[LPolicy, LMode], Ord(LMatch >= 1));
              Inc(LTwoHits[LPolicy, LMode], Ord(LMatch >= 2));
              Inc(LMatched[LPolicy, LMode], LMatch);
              Inc(LPremature[LPolicy, LMode], Ord(
                (LReply.Reason = grComplete) and
                (Length(LReply.Output) > 0) and
                (LMatch = Length(LReply.Output)) and
                (Length(LReply.Output) < Length(LReference))));
            end;
          end;
        end;
      end;
    finally
      CloseFile(LOutput);
    end;
  finally
    LInput.Free;
  end;
  for LPolicy := Low(TTrialPolicy) to High(TTrialPolicy) do
  begin
    for LMode := Low(TEvalMode) to High(TEvalMode) do
    begin
      WriteLn('summary policy=', PolicyName(LPolicy),
        ' stop-mode=', StopModeName(AExplore),
        ' cloud-mode=', ModeName(LMode),
        ' referenced=', SampleCount,
        ' free-prompts=', Length(FreePrompts),
        ' first=', LFirstHits[LPolicy, LMode],
        ' two=', LTwoHits[LPolicy, LMode],
        ' matched=', LMatched[LPolicy, LMode],
        ' premature=', LPremature[LPolicy, LMode]);
    end;
  end;
  WriteLn('slice-sha256-expected=', PreparedSliceSha256);
end;

function LoadHistory: TMuseSpans;
var
  LCount: Integer;
  LIndex: Integer;
begin
  Result := nil;
  LIndex := 1;
  while LIndex <= ParamCount do
  begin
    if (ParamStr(LIndex) = '--history-hex') and (LIndex < ParamCount) then
    begin
      LCount := Length(Result);
      SetLength(Result, LCount + 1);
      Result[LCount] := ParseHex(ParamStr(LIndex + 1));
      Inc(LIndex, 2);
      Continue;
    end;
    if (ParamStr(LIndex) = '--history-file') and (LIndex < ParamCount) then
    begin
      LCount := Length(Result);
      SetLength(Result, LCount + 1);
      Result[LCount] := ReadAllBytes(ParamStr(LIndex + 1));
      Inc(LIndex, 2);
      Continue;
    end;
    Inc(LIndex);
  end;
end;

procedure ShowUsage;
begin
  WriteLn('Usage:');
  WriteLn('  muse.stoptrial prompt ARGO_ROOT REVISION (--prompt-hex HEX | --prompt-file PATH)');
  WriteLn('    [--history-hex HEX | --history-file PATH]...');
  WriteLn('    [--policy baseline|learned|bia|blend]');
  WriteLn('    [--cloud-mode islands-only|cloud-hints|cloud-scoring|cloud-wfc|cloud-wfc-spatial]');
  WriteLn('    [--explore] [--validate]');
  WriteLn('    [--weights LEARNED,BIA,CLOUD] [--initial-energy N] [--byte-cost N] [--decay N]');
  WriteLn('    [--fixed-power]');
  WriteLn('  muse.stoptrial eval ARGO_ROOT REVISION PREPARED_5M_SLICE OUTPUT_TSV');
  WriteLn('    [--explore] [--fixed-power] [--weights LEARNED,BIA,CLOUD]');
  WriteLn('    [--initial-energy N] [--byte-cost N] [--decay N]');
end;

procedure Main;
var
  LError: String;
  LExplore: Boolean;
  LHistory: TMuseSpans;
  LMode: TEvalMode;
  LPolicy: TTrialPolicy;
  LPrompt: RawByteString;
  LReader: TArgoStore;
begin
  if ParamCount < 1 then
  begin
    ShowUsage;
    Halt(2);
  end;
  if (ParamStr(1) <> 'prompt') and (ParamStr(1) <> 'eval') then
  begin
    ShowUsage;
    Halt(2);
  end;
  if ParamCount < 5 then
  begin
    ShowUsage;
    Halt(2);
  end;
  CheckArguments;
  LoadConfiguration;
  LReader := TArgoStore.Create(ParamStr(2), ParamStr(3), 512);
  try
    if LReader.OpenStatus <> rsReady then
    begin
      raise EReadError.Create('Cannot open revision: ' + LReader.LastError);
    end;
    if ((ParamStr(1) = 'eval') or HasArgument('--validate')) and
      (LReader.FullValidation(LError) <> rsReady) then
    begin
      raise EReadError.Create('Revision validation failed: ' + LError);
    end;
    LExplore := HasArgument('--explore');
    if ParamStr(1) = 'eval' then
    begin
      RunEvaluation(LReader, ParamStr(4), ParamStr(5), LExplore);
    end
    else
    begin
      if HasArgument('--prompt-hex') then
      begin
        LPrompt := ParseHex(ArgumentValue('--prompt-hex'));
      end
      else if HasArgument('--prompt-file') then
      begin
        LPrompt := ReadAllBytes(ArgumentValue('--prompt-file'));
      end
      else
      begin
        raise EArgumentException.Create('One byte-exact prompt source is required');
      end;
      LHistory := LoadHistory;
      if ArgumentValue('--cloud-mode') = '' then
      begin
        LMode := emIslandsOnly;
      end
      else
      begin
        LMode := ParseMode(ArgumentValue('--cloud-mode'));
      end;
      if ArgumentValue('--policy') = '' then
      begin
        LPolicy := tpBlend;
      end
      else
      begin
        LPolicy := ParsePolicy(ArgumentValue('--policy'));
      end;
      RunOne(LReader, LPrompt, LHistory, LMode, LPolicy, LExplore);
    end;
  finally
    LReader.Free;
  end;
end;

begin
  try
    Main;
  except
    on E: Exception do
    begin
      WriteLn(StdErr, 'muse.stoptrial: ', E.Message);
      ExitCode := 2;
    end;
  end;
end.
