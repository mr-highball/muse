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
  muse.learning,
  muse.model,
  muse.stop.ensemble,
  muse.termination,
  muse.trust,
  muse.trust.feeder,
  muse.trust.learning,
  muse.trust.store;

const
  SampleCount = 32;
  SliceSize = 5000000;
  GlobalBase = 90000000;
  PromptBytes = 16;
  ReferenceBytes = 24;
  DefaultIslandBudget = 64;
  MaximumFrameLineBytes = 1024 * 1024;
  FrameReadBufferBytes = 65536;
  MaximumHistoryFrames = 4096;
  MaximumBiaVariants = 16;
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
  TBiaVariant = record
    Options: TBiaOptions;
    Weight: Double;
    Specification: String;
  end;
  TBiaVariants = array of TBiaVariant;
  TWinnerWeights = array[0..4] of Double;
  TTrialConfig = record
    IslandBudget: Integer;
    CloudBudget: Integer;
    MaxRounds: Integer;
    MaxBytes: Integer;
    LearnedWeight: Double;
    BiaWeight: Double;
    CloudWeight: Double;
    Bia: TBiaOptions;
    BiaVariants: TBiaVariants;
    Providers: TStringArray;
    DefaultProfile: Boolean;
    EqualEnsemble: Boolean;
    HasWinnerFlags: Boolean;
    SoftWinners: Boolean;
    BiaKirchhoff: Boolean;
    WinnerWeights: TWinnerWeights;
  end;

  THexFields = array of String;

  TBoundedLineReader = class
  private
    FBuffer: array[0..FrameReadBufferBytes - 1] of Byte;
    FCount: Integer;
    FOffset: Integer;
    FStream: TStream;
    function ReadByte(out AValue: Byte): Boolean;
  public
    constructor Create(const AStream: TStream);
    function ReadLine(out ALine: RawByteString): Boolean;
  end;

var
  GConfig: TTrialConfig;
  GTrust: ITrustGraph;

constructor TBoundedLineReader.Create(const AStream: TStream);
begin
  inherited Create;
  if AStream = nil then
  begin
    raise EArgumentNilException.Create('Expected a frame input stream');
  end;
  FStream := AStream;
  FCount := 0;
  FOffset := 0;
end;

function TBoundedLineReader.ReadByte(out AValue: Byte): Boolean;
begin
  if FOffset >= FCount then
  begin
    FCount := FStream.Read(FBuffer[0], SizeOf(FBuffer));
    FOffset := 0;
    if FCount = 0 then
    begin
      Exit(False);
    end;
  end;
  AValue := FBuffer[FOffset];
  Inc(FOffset);
  Result := True;
end;

function TBoundedLineReader.ReadLine(out ALine: RawByteString): Boolean;
var
  LByte: Byte;
  LLength: Integer;
begin
  SetLength(ALine, MaximumFrameLineBytes);
  LLength := 0;
  while ReadByte(LByte) do
  begin
    if LByte = 10 then
    begin
      if (LLength > 0) and (ALine[LLength] = #13) then
      begin
        Dec(LLength);
      end;
      SetLength(ALine, LLength);
      Exit(True);
    end;
    if LLength >= MaximumFrameLineBytes then
    begin
      raise EReadError.Create('Frame line exceeds the 1 MiB bound');
    end;
    Inc(LLength);
    ALine[LLength] := AnsiChar(LByte);
  end;
  SetLength(ALine, LLength);
  Result := LLength > 0;
end;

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

function ParseBoundedInteger(const AText, AName: String;
  const AMinimum, AMaximum: Integer): Integer;
begin
  if not TryStrToInt(AText, Result) or (Result < AMinimum) or
      (Result > AMaximum) then
  begin
    raise EArgumentException.Create('Invalid ' + AName + ' value');
  end;
end;

function ParsePositiveInt64(const AText, AName: String): Int64;
begin
  if not TryStrToInt64(AText, Result) or (Result < 1) then
  begin
    raise EArgumentException.Create('Invalid ' + AName + ' value');
  end;
end;

procedure CheckArguments;
var
  LArg: String;
  LEval: Boolean;
  LLearn: Boolean;
  LIndex: Integer;
  LPromptCount: Integer;
  LPrompt: Boolean;
  LSeen: TStringList;
begin
  LEval := ParamStr(1) = 'eval';
  LLearn := ParamStr(1) = 'learn';
  LPrompt := ParamStr(1) = 'prompt';
  LIndex := 4;
  if LEval or LLearn then
  begin
    LIndex := 6;
  end;
  LPromptCount := 0;
  LSeen := TStringList.Create;
  try
    while LIndex <= ParamCount do
    begin
      LArg := ParamStr(LIndex);
      if (LArg <> '--history-file') and (LArg <> '--history-hex') and
          (LArg <> '--bia-variant') and (LArg <> '--provider') then
      begin
        if LSeen.IndexOf(LArg) >= 0 then
        begin
          raise EArgumentException.Create('Duplicate switch ' + LArg);
        end;
        LSeen.Add(LArg);
      end;
      Inc(LIndex);
      if (LArg = '--fixed-power') or (LLearn and (LArg = '--source')) or
          (LEval and (LArg = '--midpoints')) or
          ((LEval or LPrompt) and (LArg = '--explore')) or
          (LPrompt and (LArg = '--validate')) or
          (LArg = '--vacuum') or (LArg = '--kirchhoff') or
          (LArg = '--pid') or (LArg = '--negspace') or
          (LArg = '--petri') or (LArg = '--all-winners') or
          (LArg = '--equal-ensemble') or (LArg = '--soft-winners') or
          (LArg = '--hard-winners') or (LArg = '--no-trust') or
          (LArg = '--bia-kirchhoff') then
      begin
        Continue;
      end;
      if LPrompt and
          ((LArg = '--prompt-hex') or (LArg = '--prompt-file')) then
      begin
        Inc(LPromptCount);
      end
      else if (LArg <> '--weights') and (LArg <> '--winner-weights') and
        (LArg <> '--bia-variant') and (LArg <> '--provider') and
        (LArg <> '--initial-energy') and
        (LArg <> '--byte-cost') and (LArg <> '--decay') and
        (LArg <> '--trust') and (LArg <> '--island-budget') and
        (LArg <> '--cloud-budget') and (LArg <> '--max-rounds') and
        (LArg <> '--max-bytes') and
        ((LEval and (LArg <> '--policy') and (LArg <> '--cloud-mode')) or
        (LLearn and (LArg <> '--cloud-mode') and
        (LArg <> '--prompt-bytes') and (LArg <> '--lookahead') and
        (LArg <> '--stride') and (LArg <> '--examples')) or
        (LPrompt and (LArg <> '--policy') and (LArg <> '--cloud-mode') and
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
    if LPrompt and (LPromptCount <> 1) then
    begin
      raise EArgumentException.Create('Expected one prompt source');
    end;
    if LLearn and not HasArgument('--source') and
        (HasArgument('--prompt-bytes') or HasArgument('--lookahead') or
        HasArgument('--stride') or HasArgument('--examples')) then
    begin
      raise EArgumentException.Create(
        'Source window options require --source');
    end;
  finally
    LSeen.Free;
  end;
end;

function HasExplicitProviderComposition: Boolean;
begin
  Result := HasArgument('--weights') or
    HasArgument('--winner-weights') or HasArgument('--bia-variant') or
    HasArgument('--provider') or
    HasArgument('--initial-energy') or HasArgument('--byte-cost') or
    HasArgument('--decay') or HasArgument('--vacuum') or
    HasArgument('--kirchhoff') or HasArgument('--pid') or
    HasArgument('--negspace') or HasArgument('--petri') or
    HasArgument('--all-winners') or HasArgument('--equal-ensemble');
end;

procedure ApplyDefaultTrialProfile;
var
  LIndex: Integer;
  LVariant: TDefaultBiaVariant;
begin
  GConfig.LearnedWeight := 0;
  GConfig.BiaWeight := 0;
  GConfig.CloudWeight := 0;
  SetLength(GConfig.BiaVariants, Length(DefaultBiaVariants));
  for LIndex := 0 to High(DefaultBiaVariants) do
  begin
    LVariant := DefaultBiaVariants[LIndex];
    GConfig.BiaVariants[LIndex].Options := DefaultBiaOptions;
    GConfig.BiaVariants[LIndex].Options.Adaptive :=
      not HasArgument('--fixed-power');
    GConfig.BiaVariants[LIndex].Options.UseKirchhoffObservability :=
      GConfig.BiaKirchhoff;
    GConfig.BiaVariants[LIndex].Options.InitialEnergy := LVariant.InitialEnergy;
    GConfig.BiaVariants[LIndex].Options.ByteCost := LVariant.ByteCost;
    GConfig.BiaVariants[LIndex].Options.RechargeDecay := LVariant.RechargeDecay;
    GConfig.BiaVariants[LIndex].Weight := LVariant.Weight;
    GConfig.BiaVariants[LIndex].Specification :=
      FloatToStr(LVariant.InitialEnergy, TFormatSettings.Invariant) + ',' +
      FloatToStr(LVariant.ByteCost, TFormatSettings.Invariant) + ',' +
      FloatToStr(LVariant.RechargeDecay, TFormatSettings.Invariant) + ',' +
      FloatToStr(LVariant.Weight, TFormatSettings.Invariant);
  end;
  for LIndex := 0 to High(GConfig.WinnerWeights) do
  begin
    GConfig.WinnerWeights[LIndex] := 1.0;
  end;
  GConfig.HasWinnerFlags := True;
end;

function ParseBiaVariant(const AText: String): TBiaVariant;
var
  LFields: TStringArray;
begin
  Result := Default(TBiaVariant);
  Result.Options := DefaultBiaOptions;
  Result.Options.Adaptive := not HasArgument('--fixed-power');
  Result.Options.UseKirchhoffObservability := HasArgument('--bia-kirchhoff');
  LFields := AText.Split([',']);
  if (Length(LFields) <> 4) and (Length(LFields) <> 6) then
  begin
    raise EArgumentException.Create(
      '--bia-variant expects INITIAL_ENERGY,BYTE_COST,DECAY,WEIGHT[,ISLAND_POWER,CLOUD_POWER]');
  end;
  Result.Options.InitialEnergy := ParseInvariantFloat(LFields[0], 'variant initial energy');
  Result.Options.ByteCost := ParseInvariantFloat(LFields[1], 'variant byte cost');
  Result.Options.RechargeDecay := ParseInvariantFloat(LFields[2], 'variant decay');
  Result.Weight := ParseInvariantFloat(LFields[3], 'variant weight');
  if Length(LFields) = 6 then
  begin
    Result.Options.IslandPower := ParseInvariantFloat(LFields[4], 'variant island power');
    Result.Options.CloudPower := ParseInvariantFloat(LFields[5], 'variant cloud power');
  end;
  if Result.Weight <= 0 then
  begin
    raise EArgumentException.Create('Variant weight must be positive');
  end;
  Result.Specification := AText;
  { Validate every profile before model or output access. }
  ValidateBiaOptions(Result.Options);
end;

function ParseWinnerWeights(const AText: String): TWinnerWeights;
const
  CNames: array[0..4] of String = (
    'vacuum weight', 'kirchhoff weight', 'pid weight',
    'negspace weight', 'petri weight'
  );
var
  LField: Integer;
  LPos: Integer;
  LRest: String;
  LToken: String;
begin
  Result := Default(TWinnerWeights);
  LRest := AText;
  for LField := 0 to 4 do
  begin
    if LField < 4 then
    begin
      LPos := Pos(',', LRest);
      if LPos < 2 then
      begin
        raise EArgumentException.Create(
          '--winner-weights expects W_vac,W_kir,W_pid,W_neg,W_pet decimals');
      end;
      LToken := Copy(LRest, 1, LPos - 1);
      Delete(LRest, 1, LPos);
    end
    else
    begin
      if (LRest = '') or (Pos(',', LRest) > 0) then
      begin
        raise EArgumentException.Create(
          '--winner-weights expects W_vac,W_kir,W_pid,W_neg,W_pet decimals');
      end;
      LToken := LRest;
    end;
    Result[LField] := ParseInvariantFloat(LToken, CNames[LField]);
    if Result[LField] < 0 then
    begin
      raise EArgumentException.Create('Winner weights must not be negative');
    end;
  end;
end;

function HasPositiveWinnerWeight: Boolean;
var
  LIndex: Integer;
begin
  for LIndex := 0 to High(GConfig.WinnerWeights) do
  begin
    if GConfig.WinnerWeights[LIndex] > 0 then
    begin
      Exit(True);
    end;
  end;
  Result := False;
end;

procedure LoadConfiguration;
var
  LDefaultProfile: Boolean;
  LIndex: Integer;
  LFirst: Integer;
  LSecond: Integer;
  LText: String;
  LVariant: TBiaVariant;
begin
  GConfig := Default(TTrialConfig);
  if HasArgument('--soft-winners') and HasArgument('--hard-winners') then
  begin
    raise EArgumentException.Create(
      'Choose either --soft-winners or --hard-winners');
  end;
  if HasArgument('--trust') and HasArgument('--no-trust') then
  begin
    raise EArgumentException.Create('Choose either --trust or --no-trust');
  end;
  LDefaultProfile := not HasExplicitProviderComposition and
    ((ArgumentValue('--policy') = '') or
    SameText(ArgumentValue('--policy'), 'blend'));
  GConfig.DefaultProfile := LDefaultProfile;
  GConfig.IslandBudget := DefaultIslandBudget;
  GConfig.CloudBudget := DefaultCloudLookupLimits.Clouds;
  GConfig.MaxRounds := DefaultGenerationOptions.MaxRounds;
  GConfig.MaxBytes := DefaultGenerationOptions.MaxBytes;
  if HasArgument('--max-rounds') then
  begin
    GConfig.MaxRounds := ParseBoundedInteger(
      ArgumentValue('--max-rounds'), '--max-rounds', 1, High(Integer));
  end;
  if HasArgument('--max-bytes') then
  begin
    GConfig.MaxBytes := ParseBoundedInteger(
      ArgumentValue('--max-bytes'), '--max-bytes', 0, High(Integer));
  end;
  if HasArgument('--cloud-budget') then
  begin
    GConfig.CloudBudget := ParseBoundedInteger(
      ArgumentValue('--cloud-budget'), '--cloud-budget', 1, High(Integer));
  end;
  if HasArgument('--island-budget') then
  begin
    GConfig.IslandBudget := ParseBoundedInteger(
      ArgumentValue('--island-budget'), '--island-budget', 1, High(Integer));
  end;
  GConfig.EqualEnsemble := HasArgument('--equal-ensemble');
  GConfig.SoftWinners := HasArgument('--soft-winners') or
    (LDefaultProfile and not HasArgument('--hard-winners'));
  GConfig.BiaKirchhoff := HasArgument('--bia-kirchhoff');
  GConfig.LearnedWeight := 1;
  if GConfig.EqualEnsemble then
  begin
    GConfig.LearnedWeight := 0;
  end;
  GConfig.BiaWeight := 1;
  if (ParamStr(1) = 'learn') and not HasArgument('--weights') and
      not GConfig.EqualEnsemble then
  begin
    GConfig.CloudWeight := 1;
  end
  else
  begin
    GConfig.CloudWeight := 0;
  end;
  if HasArgument('--provider') and GConfig.EqualEnsemble then
  begin
    raise EArgumentException.Create('Choose either --provider or --equal-ensemble');
  end;
  if HasArgument('--provider') and not HasArgument('--weights') then
  begin
    GConfig.LearnedWeight := 0;
    GConfig.BiaWeight := 0;
    GConfig.CloudWeight := 0;
  end;
  GConfig.Bia := DefaultBiaOptions;
  GConfig.Bia.Adaptive := not HasArgument('--fixed-power');
  GConfig.Bia.UseKirchhoffObservability := GConfig.BiaKirchhoff;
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
  LText := ArgumentValue('--winner-weights');
  if LText <> '' then
  begin
    GConfig.WinnerWeights := ParseWinnerWeights(LText);
    GConfig.HasWinnerFlags := True;
  end
  else if GConfig.EqualEnsemble or HasArgument('--all-winners') then
  begin
    for LIndex := 0 to High(GConfig.WinnerWeights) do
    begin
      GConfig.WinnerWeights[LIndex] := 1.0;
    end;
    GConfig.HasWinnerFlags := True;
  end
  else
  begin
    if HasArgument('--vacuum') then
    begin
      GConfig.WinnerWeights[0] := 1.0;
      GConfig.HasWinnerFlags := True;
    end;
    if HasArgument('--kirchhoff') then
    begin
      GConfig.WinnerWeights[1] := 1.0;
      GConfig.HasWinnerFlags := True;
    end;
    if HasArgument('--pid') then
    begin
      GConfig.WinnerWeights[2] := 1.0;
      GConfig.HasWinnerFlags := True;
    end;
    if HasArgument('--negspace') then
    begin
      GConfig.WinnerWeights[3] := 1.0;
      GConfig.HasWinnerFlags := True;
    end;
    if HasArgument('--petri') then
    begin
      GConfig.WinnerWeights[4] := 1.0;
      GConfig.HasWinnerFlags := True;
    end;
  end;
  if GConfig.SoftWinners then
  begin
    GConfig.HasWinnerFlags := True;
  end;
  LIndex := 1;
  while LIndex < ParamCount do
  begin
    if ParamStr(LIndex) = '--bia-variant' then
    begin
      if Length(GConfig.BiaVariants) >= MaximumBiaVariants then
      begin
        raise EArgumentException.Create('Too many Bia variants (maximum 16)');
      end;
      LVariant := ParseBiaVariant(ParamStr(LIndex + 1));
      SetLength(GConfig.BiaVariants, Length(GConfig.BiaVariants) + 1);
      GConfig.BiaVariants[High(GConfig.BiaVariants)] := LVariant;
      Inc(LIndex, 2);
    end
    else if ParamStr(LIndex) = '--provider' then
    begin
      if Length(GConfig.Providers) >= StopProviders.Count then
      begin
        raise EArgumentException.Create('More provider names than registered families');
      end;
      SetLength(GConfig.Providers, Length(GConfig.Providers) + 1);
      GConfig.Providers[High(GConfig.Providers)] := ParamStr(LIndex + 1);
      Inc(LIndex, 2);
    end
    else
    begin
      Inc(LIndex);
    end;
  end;
  if LDefaultProfile then
  begin
    ApplyDefaultTrialProfile;
  end;
  if (GConfig.LearnedWeight < 0) or (GConfig.BiaWeight < 0) or
      (GConfig.CloudWeight < 0) then
  begin
    raise EArgumentException.Create('Provider weights must not be negative');
  end;
  if (GConfig.LearnedWeight = 0) and (GConfig.BiaWeight = 0) and
    (GConfig.CloudWeight = 0) and (Length(GConfig.BiaVariants) = 0) and
    (Length(GConfig.Providers) = 0) and not HasPositiveWinnerWeight then
  begin
    raise EArgumentException.Create('Supply at least one positive blend weight');
  end;
  { Validate before opening the model or creating the output file. }
  ValidateBiaOptions(GConfig.Bia);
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

function ProviderOrder(const APolicy: TStopPolicy): String;
var
  LIndex: Integer;
begin
  Result := '';
  for LIndex := 0 to APolicy.Count - 1 do
  begin
    if Result <> '' then
    begin
      Result := Result + ',';
    end;
    Result := Result + APolicy.ProviderName(LIndex);
  end;
end;

function BiaVariantSpecifications: String;
var
  LVariant: TBiaVariant;
begin
  Result := '';
  for LVariant in GConfig.BiaVariants do
  begin
    if Result <> '' then
    begin
      Result := Result + ';';
    end;
    Result := Result + LVariant.Specification;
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
  Result.Lookup.Islands := GConfig.IslandBudget;
  Result.MaxRounds := GConfig.MaxRounds;
  Result.MaxBytes := GConfig.MaxBytes;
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
  if Result.CloudLookup.Enabled then
  begin
    Result.CloudLookup.Clouds := GConfig.CloudBudget;
  end;
end;

function UsesCentralDefaultProfile: Boolean;
begin
  Result := GConfig.DefaultProfile and
    not HasArgument('--soft-winners') and
    not HasArgument('--hard-winners') and
    not HasArgument('--fixed-power') and
    not HasArgument('--bia-kirchhoff');
end;

function MakeStopPolicy(const AKind: TTrialPolicy;
  const AExplore, AUseTrust: Boolean): TStopPolicy;
var
  LCustomBia: Boolean;
  LProvider: String;
  LUseEqualHelper: Boolean;
  LVariant: TBiaVariant;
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
  if (AKind = tpBlend) and UsesCentralDefaultProfile then
  begin
    Result := DefaultStoppingPolicy;
    if AExplore then
    begin
      Result.Mode := smExplore;
    end;
    if AUseTrust then
    begin
      Result.Trust := GTrust;
    end;
    Exit;
  end;
  Result.AllowSoftDirectives := GConfig.SoftWinners;
  case AKind of
    tpBaseline:
      ;
    tpLearned:
      AddStopProvider(Result, LearnedStopProvider);
    tpBia:
      AddStopProvider(Result, BiaProvider(GConfig.Bia));
    tpBlend:
    begin
      if AUseTrust then
      begin
        Result.Trust := GTrust;
      end;
      LCustomBia := (not GConfig.Bia.Adaptive) or
        (ArgumentValue('--initial-energy') <> '') or
        (ArgumentValue('--byte-cost') <> '') or
        (ArgumentValue('--decay') <> '');
      LUseEqualHelper := GConfig.EqualEnsemble and (not LCustomBia) and
        (not HasArgument('--winner-weights')) and (GConfig.BiaWeight = 1.0);
      if LUseEqualHelper then
      begin
        if (GConfig.LearnedWeight > 0) and (GConfig.LearnedWeight <> 1.0) then
        begin
          AddStopProvider(Result, LearnedStopProvider, GConfig.LearnedWeight);
          AddEqualStoppingEnsemble(Result, False, 1.0, GConfig.BiaKirchhoff);
        end
        else
        begin
          AddEqualStoppingEnsemble(Result, GConfig.LearnedWeight > 0, 1.0,
            GConfig.BiaKirchhoff);
        end;
        for LVariant in GConfig.BiaVariants do
        begin
          AddStopProvider(Result, BiaProvider(LVariant.Options), LVariant.Weight);
        end;
        for LProvider in GConfig.Providers do
        begin
          AddStopProvider(Result, StopProviders.Instantiate(LProvider));
        end;
        if GConfig.CloudWeight > 0 then
        begin
          AddStopProvider(Result, CloudStopProvider, GConfig.CloudWeight);
        end;
      end
      else
      begin
        if GConfig.LearnedWeight > 0 then
        begin
          AddStopProvider(Result, LearnedStopProvider, GConfig.LearnedWeight);
        end;
        if GConfig.BiaWeight > 0 then
        begin
          AddStopProvider(Result, BiaProvider(GConfig.Bia), GConfig.BiaWeight);
        end;
        for LVariant in GConfig.BiaVariants do
        begin
          AddStopProvider(Result, BiaProvider(LVariant.Options), LVariant.Weight);
        end;
        for LProvider in GConfig.Providers do
        begin
          AddStopProvider(Result, StopProviders.Instantiate(LProvider));
        end;
        if GConfig.CloudWeight > 0 then
        begin
          AddStopProvider(Result, CloudStopProvider, GConfig.CloudWeight);
        end;
        if HasPositiveWinnerWeight then
        begin
          AddWinnerProvidersWithWeights(Result,
            GConfig.WinnerWeights[0], GConfig.WinnerWeights[1],
            GConfig.WinnerWeights[2], GConfig.WinnerWeights[3],
            GConfig.WinnerWeights[4]);
        end;
      end;
    end;
  end;
end;

function TrialPolicy(const AReader: TMuseReader; const AOptions: TGenerationOptions;
  const AKind: TTrialPolicy; const AExplore: Boolean): TStopPolicy;
begin
  if (AKind = tpBlend) and UsesCentralDefaultProfile and
      not AExplore and not HasArgument('--trust') and
      not HasArgument('--no-trust') then
  begin
    Result := DefaultGenerationPolicy(AReader, AOptions);
  end
  else
  begin
    Result := MakeStopPolicy(AKind, AExplore, True);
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
        9: LValue := LVote.Trust;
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
      2: LValue := LDecision.Exploratory;
    else
      LValue := LDecision.BudgetVoid;
    end;
    if not LFirst then
    begin
      Result := Result + ',';
    end;
    Result := Result + IntToStr(Ord(LValue));
    LFirst := False;
  end;
end;

function TraceDirectives(const ATrace: TStopTrace): String;
var
  LDecision: TStopDecision;
  LFirst: Boolean;
begin
  Result := '';
  LFirst := True;
  for LDecision in ATrace.Steps do
  begin
    if not LFirst then
    begin
      Result := Result + ',';
    end;
    Result := Result + GetEnumName(TypeInfo(TStopDirective),
      Ord(LDecision.Directive));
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

function VoteTrustTrials(const ATrace: TStopTrace): String;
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
      Result := Result + IntToStr(LVote.TrustTrials);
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
  if LDecision.Directive = sdRequireStop then
  begin
    Exit('provider-require-stop');
  end;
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
  Write(AOutput, 'policy'#9'provider_order'#9'trust_active'#9 +
    'trust_edges'#9'learned_weight'#9 +
    'bia_weight'#9'cloud_weight'#9'bia_variants'#9 +
    'adaptive_power'#9'initial_energy'#9 +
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
    'island_scale'#9'cloud_scale'#9'applied_trust'#9'trust_trials'#9 +
    'island_budget'#9'cloud_budget'#9'soft_winners'#9'max_rounds'#9'max_bytes');
  if GConfig.HasWinnerFlags then
  begin
    Write(AOutput, #9'directive_path'#9'budget_void_path');
  end;
  WriteLn(AOutput);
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
  const AStopping: TStopPolicy;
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
  Write(AOutput, PolicyName(APolicy), #9, ProviderOrder(AStopping), #9,
    Ord(AStopping.Trust <> nil), #9);
  if AStopping.Trust <> nil then
  begin
    Write(AOutput, AStopping.Trust.EdgeCount);
  end
  else
  begin
    Write(AOutput, 0);
  end;
  Write(AOutput, #9,
    GConfig.LearnedWeight:0:6, #9, GConfig.BiaWeight:0:6, #9,
    GConfig.CloudWeight:0:6, #9, BiaVariantSpecifications, #9,
    Ord(GConfig.Bia.Adaptive), #9,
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
    VoteValues(ATrace, 8), #9, VoteValues(ATrace, 9), #9,
    VoteTrustTrials(ATrace), #9, GConfig.IslandBudget, #9,
    ModeOptions(AMode).CloudLookup.Clouds, #9, Ord(GConfig.SoftWinners), #9,
    GConfig.MaxRounds, #9, GConfig.MaxBytes);
  if GConfig.HasWinnerFlags then
  begin
    Write(AOutput, #9, TraceDirectives(ATrace), #9, TraceFlags(ATrace, 3));
  end;
  WriteLn(AOutput);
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
  LStopping: TStopPolicy;
  LTrace: TStopTrace;
begin
  LOptions := ModeOptions(AMode);
  LStopping := TrialPolicy(AReader, LOptions, APolicy, AExplore);
  AReader.ClearCache;
  AReader.ResetStats;
  LStart := GetTickCount64;
  LReply := GenerateWithStopping(AReader, APrompt, AHistory, LOptions, LStopping, LTrace);
  LElapsed := GetTickCount64 - LStart;
  LStats := AReader.Stats;
  WriteHeader(Output);
  WriteResult(Output, APolicy, LStopping, AExplore, AMode, 0, -1, APrompt, '', LReply,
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
  LStopping: array[TTrialPolicy] of TStopPolicy;
  LTrace: TStopTrace;
  LFirstHits: array[TTrialPolicy, TEvalMode] of Integer;
  LTwoHits: array[TTrialPolicy, TEvalMode] of Integer;
  LMatched: array[TTrialPolicy, TEvalMode] of Integer;
  LPremature: array[TTrialPolicy, TEvalMode] of Integer;
  LFirstMode: TEvalMode;
  LLastMode: TEvalMode;
  LFirstPolicy: TTrialPolicy;
  LLastPolicy: TTrialPolicy;
  LMidpoints: Boolean;
  LSamples: Integer;
begin
  LMidpoints := HasArgument('--midpoints');
  LSamples := SampleCount - Ord(LMidpoints);
  LFirstMode := Low(TEvalMode);
  LLastMode := High(TEvalMode);
  if HasArgument('--cloud-mode') then
  begin
    LFirstMode := ParseMode(ArgumentValue('--cloud-mode'));
    LLastMode := LFirstMode;
  end;
  LFirstPolicy := Low(TTrialPolicy);
  LLastPolicy := High(TTrialPolicy);
  if HasArgument('--policy') then
  begin
    LFirstPolicy := ParsePolicy(ArgumentValue('--policy'));
    LLastPolicy := LFirstPolicy;
  end;
  { Construct only requested policies. Provider instances are immutable,
    while each call to GenerateWithStopping creates fresh branch state. }
  for LPolicy := LFirstPolicy to LLastPolicy do
  begin
    LStopping[LPolicy] := TrialPolicy(AReader, ModeOptions(LFirstMode), LPolicy, AExplore);
  end;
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
      for LPolicy := LFirstPolicy to LLastPolicy do
      begin
        for LMode := LFirstMode to LLastMode do
        begin
          LOptions := ModeOptions(LMode);
          AReader.ClearCache;
          for LIndex := 0 to LSamples + Length(FreePrompts) - 1 do
          begin
            if LIndex < LSamples then
            begin
              { The alternate grid is strictly between the usual prompts.
                Both grids are confined to the same preverified slice. }
              LOffset := Int64(2 * LIndex + Ord(LMidpoints)) *
                (SliceSize - PromptBytes - 1) div (2 * (SampleCount - 1));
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
              LPrompt := FreePrompts[LIndex - LSamples];
              LReference := '';
            end;
            AReader.ResetStats;
            LStart := GetTickCount64;
            LReply := GenerateWithStopping(AReader, LPrompt, nil, LOptions,
              LStopping[LPolicy], LTrace);
            LElapsed := GetTickCount64 - LStart;
            LStats := AReader.Stats;
            if LOffset >= 0 then
            begin
              WriteResult(LOutput, LPolicy, LStopping[LPolicy], AExplore, LMode, LIndex,
                GlobalBase + LOffset, LPrompt, LReference, LReply, LTrace,
                LStats, LElapsed, AReader.IslandCount, AReader.CloudCount);
            end
            else
            begin
              WriteResult(LOutput, LPolicy, LStopping[LPolicy], AExplore, LMode, LIndex, -1,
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
  for LPolicy := LFirstPolicy to LLastPolicy do
  begin
    for LMode := LFirstMode to LLastMode do
    begin
      WriteLn('summary policy=', PolicyName(LPolicy),
        ' stop-mode=', StopModeName(AExplore),
        ' cloud-mode=', ModeName(LMode),
        ' referenced=', LSamples,
        ' midpoints=', Ord(LMidpoints),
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

function SplitHexFields(const ALine: RawByteString): THexFields;
var
  LField: Integer;
  LIndex: Integer;
  LStart: Integer;
begin
  Result := nil;
  SetLength(Result, 1);
  LField := 0;
  LStart := 1;
  for LIndex := 1 to Length(ALine) do
  begin
    if ALine[LIndex] = #9 then
    begin
      Result[LField] := String(Copy(ALine, LStart, LIndex - LStart));
      Inc(LField);
      if LField > MaximumHistoryFrames + 1 then
      begin
        raise EReadError.Create('Too many history frames');
      end;
      SetLength(Result, LField + 1);
      LStart := LIndex + 1;
    end;
  end;
  Result[LField] := String(Copy(ALine, LStart, MaxInt));
end;

procedure FeedRawSource(const APath: String;
  const AGeneration: TGenerationOptions; const APolicy: TStopPolicy;
  const ALearner: TTrustLearner; out AOptions: TTrustFeedOptions;
  out AStats: TTrustFeedStats);
var
  LSources: array of TLearningSource;
begin
  AOptions := DefaultTrustFeedOptions;
  if ArgumentValue('--prompt-bytes') <> '' then
  begin
    AOptions.PromptBytes := ParseBoundedInteger(
      ArgumentValue('--prompt-bytes'), 'prompt bytes', 1,
      16 * 1024 * 1024);
  end;
  if ArgumentValue('--lookahead') <> '' then
  begin
    AOptions.LookaheadBytes := ParseBoundedInteger(
      ArgumentValue('--lookahead'), 'lookahead bytes', 1,
      16 * 1024 * 1024);
  end;
  if ArgumentValue('--stride') <> '' then
  begin
    AOptions.Stride := ParseBoundedInteger(
      ArgumentValue('--stride'), 'stride', 1, 16 * 1024 * 1024);
  end;
  if ArgumentValue('--examples') <> '' then
  begin
    AOptions.MaxExamples := ParsePositiveInt64(
      ArgumentValue('--examples'), 'examples');
  end;
  SetLength(LSources, 1);
  LSources[0].ContentId := 'source-0';
  LSources[0].Selected := True;
  LSources[0].Stream := TFileStream.Create(APath,
    fmOpenRead or fmShareDenyWrite);
  try
    FeedTrustSources(LSources, AOptions, AGeneration, APolicy, ALearner,
      AStats);
  finally
    LSources[0].Stream.Free;
    LSources[0].Stream := nil;
  end;
end;

procedure RunLearning(const AReader: TArgoStore; const AFramesPath,
  AGraphPath: String; const AMode: TEvalMode);
var
  LExpected: RawByteString;
  LFeedOptions: TTrustFeedOptions;
  LFeedStats: TTrustFeedStats;
  LFields: THexFields;
  LHistory: TMuseSpans;
  LIndex: Integer;
  LInput: TFileStream;
  LLearner: TTrustLearner;
  LLine: RawByteString;
  LLineNumber: Int64;
  LOptions: TGenerationOptions;
  LPolicy: TStopPolicy;
  LPriorEdges: Integer;
  LPrompt: RawByteString;
  LReader: TBoundedLineReader;
  LSnapshot: ITrustGraph;
  LContinueTrials: Int64;
  LStopTrials: Int64;
  LEstimate: TTrustEstimate;
  LEdge: TTrustEdge;
  LSourceMode: Boolean;
begin
  if SameFileName(ExpandFileName(AFramesPath), ExpandFileName(AGraphPath)) then
  begin
    raise EArgumentException.Create(
      'The new trust graph must not replace its frame input');
  end;
  if HasArgument('--trust') and SameFileName(
      ExpandFileName(ArgumentValue('--trust')), ExpandFileName(AGraphPath)) then
  begin
    raise EArgumentException.Create(
      'The new trust graph must not replace its prior graph');
  end;
  LOptions := ModeOptions(AMode);
  LPolicy := MakeStopPolicy(tpBlend, False, False);
  LPriorEdges := 0;
  if GTrust <> nil then
  begin
    LPriorEdges := GTrust.EdgeCount;
  end;
  LLearner := TTrustLearner.Create(AReader, GTrust);
  try
    LFeedStats := Default(TTrustFeedStats);
    LFeedOptions := Default(TTrustFeedOptions);
    LSourceMode := HasArgument('--source');
    if LSourceMode then
    begin
      FeedRawSource(AFramesPath, LOptions, LPolicy, LLearner,
        LFeedOptions, LFeedStats);
    end
    else
    begin
      LInput := TFileStream.Create(AFramesPath,
        fmOpenRead or fmShareDenyWrite);
      try
        LReader := TBoundedLineReader.Create(LInput);
        try
          LLineNumber := 0;
          while LReader.ReadLine(LLine) do
          begin
            Inc(LLineNumber);
            try
              LFields := SplitHexFields(LLine);
              if Length(LFields) < 2 then
              begin
                raise EReadError.Create(
                  'Expected prompt and expected-reply fields');
              end;
              LPrompt := ParseHex(LFields[0]);
              LExpected := ParseHex(LFields[1]);
              SetLength(LHistory, Length(LFields) - 2);
              for LIndex := 2 to High(LFields) do
              begin
                LHistory[LIndex - 2] := ParseHex(LFields[LIndex]);
              end;
              LLearner.LearnFrame(LPrompt, LExpected, LHistory, LOptions,
                LPolicy);
            except
              on LException: Exception do
              begin
                raise EReadError.Create('Frame line ' +
                  IntToStr(LLineNumber) + ': ' + LException.Message);
              end;
            end;
          end;
        finally
          LReader.Free;
        end;
      finally
        LInput.Free;
      end;
    end;
    if not LSourceMode then
    begin
      { A framed TSV supplies a real end for every expected reply, even
        when no matching candidate ultimately earned credit. }
      LFeedStats.Examples := LLearner.Frames;
      LFeedStats.EndLabels := LLearner.Frames;
    end;
    if LLearner.Frames = 0 then
    begin
      raise EReadError.Create('No trust-learning frames were supplied');
    end;
    if LLearner.Decisions = 0 then
    begin
      raise EReadError.Create(
        'No trust decisions were learned; no graph was written');
    end;
    LSnapshot := LLearner.Snapshot;
    CheckTrustRevision(LSnapshot, AReader.ModelId, AReader.Revision);
    SaveTrustGraph(AGraphPath, LSnapshot);
    for LIndex := 0 to LPolicy.Count - 1 do
    begin
      if not LSnapshot.Find(trGlobal, 0, LPolicy.ProviderName(LIndex), LEdge) then
      begin
        LEdge := Default(TTrustEdge);
      end;
      TrustClassTrials(LSnapshot, trGlobal, 0, LPolicy.ProviderName(LIndex),
        LContinueTrials, LStopTrials);
      LEstimate := EstimateTrust(LSnapshot, nil, LPolicy.ProviderName(LIndex));
      WriteLn('trust-provider key=', LPolicy.ProviderName(LIndex),
        ' trials=', LEdge.Trials, ' loss-millionths=', LEdge.Loss,
        ' continue-trials=', LContinueTrials, ' stop-trials=', LStopTrials,
        ' multiplier=', LEstimate.Multiplier:0:6);
    end;
    WriteLn('trust-learn model=', AReader.ModelId,
      ' revision=', AReader.Revision,
      ' prior=', Ord(GTrust <> nil),
      ' prior-edges=', LPriorEdges,
      ' source=', Ord(LSourceMode),
      ' prompt-bytes=', LFeedOptions.PromptBytes,
      ' lookahead=', LFeedOptions.LookaheadBytes,
      ' stride=', LFeedOptions.Stride,
      ' max-examples=', LFeedOptions.MaxExamples,
      ' island-budget=', GConfig.IslandBudget,
      ' cloud-budget=', LOptions.CloudLookup.Clouds,
      ' max-rounds=', GConfig.MaxRounds, ' max-bytes=', GConfig.MaxBytes,
      ' soft-winners=', Ord(GConfig.SoftWinners),
      ' mode=', ModeName(AMode),
      ' learned-weight=', GConfig.LearnedWeight:0:6,
      ' bia-weight=', GConfig.BiaWeight:0:6,
      ' cloud-weight=', GConfig.CloudWeight:0:6,
      ' bia-variants=', BiaVariantSpecifications,
      ' adaptive=', Ord(GConfig.Bia.Adaptive),
      ' frames=', LLearner.Frames,
      ' decisions=', LLearner.Decisions,
      ' gaps=', LLearner.Gaps,
      ' skipped=', LLearner.Skipped,
      ' budget_skipped=', LLearner.BudgetSkipped,
      ' selected-sources=', LFeedStats.SelectedSources,
      ' source-bytes=', LFeedStats.BytesRead,
      ' examples=', LFeedStats.Examples,
      ' end-labels=', LFeedStats.EndLabels,
      ' censored-labels=', LFeedStats.CensoredLabels,
      ' edges=', LSnapshot.EdgeCount,
      ' graph=', ExpandFileName(AGraphPath));
  finally
    LLearner.Free;
  end;
end;

procedure ShowUsage;
begin
  WriteLn('Usage:');
  WriteLn('  muse.stoptrial providers');
  WriteLn('  muse.stoptrial prompt ARGO_ROOT REVISION (--prompt-hex HEX | --prompt-file PATH)');
  WriteLn('    [--history-hex HEX | --history-file PATH]...');
  WriteLn('    [--policy baseline|learned|bia|blend]');
  WriteLn('    [--cloud-mode islands-only|cloud-hints|cloud-scoring|cloud-wfc|cloud-wfc-spatial]');
  WriteLn('    [--explore] [--validate]');
  WriteLn('    [--weights LEARNED,BIA,CLOUD] [--initial-energy N] [--byte-cost N] [--decay N]');
  WriteLn('    [--bia-variant INITIAL_ENERGY,BYTE_COST,DECAY,WEIGHT]...');
  WriteLn('    [--provider FAMILY]...');
  WriteLn('    [--fixed-power] [--trust TRUST_GRAPH | --no-trust]');
  WriteLn('  muse.stoptrial eval ARGO_ROOT REVISION PREPARED_5M_SLICE OUTPUT_TSV');
  WriteLn('    [--policy POLICY] [--cloud-mode MODE] [--midpoints]');
  WriteLn('    [--explore] [--fixed-power] [--weights LEARNED,BIA,CLOUD]');
  WriteLn('    [--initial-energy N] [--byte-cost N] [--decay N]');
  WriteLn('    [--bia-variant INITIAL_ENERGY,BYTE_COST,DECAY,WEIGHT]...');
  WriteLn('    [--provider FAMILY]...');
  WriteLn('    [--trust TRUST_GRAPH | --no-trust]');
  WriteLn('  muse.stoptrial learn ARGO_ROOT REVISION FRAMES_TSV NEW_GRAPH');
  WriteLn('    [--trust PRIOR_GRAPH] [--cloud-mode MODE] [--fixed-power]');
  WriteLn('    [--weights LEARNED,BIA,CLOUD] [--initial-energy N]');
  WriteLn('    [--byte-cost N] [--decay N]');
  WriteLn('    [--bia-variant INITIAL_ENERGY,BYTE_COST,DECAY,WEIGHT]...');
  WriteLn('    [--provider FAMILY]...');
  WriteLn('    [--source [--prompt-bytes N] [--lookahead N] [--stride N]');
  WriteLn('      [--examples N]]');
  WriteLn('  All commands accept [--island-budget N] (default 64),');
  WriteLn('    [--cloud-budget N] (default 32 when clouds are enabled),');
  WriteLn('    [--max-rounds N] [--max-bytes N].');
  WriteLn('    Bia variants may append ,ISLAND_POWER,CLOUD_POWER after the weight.');
  WriteLn('    [--vacuum] [--kirchhoff] [--pid] [--negspace] [--petri]');
  WriteLn('    [--all-winners] [--equal-ensemble]');
  WriteLn('    [--winner-weights W_VAC,W_KIR,W_PID,W_NEG,W_PET]');
  WriteLn('    [--soft-winners | --hard-winners] [--bia-kirchhoff].');
  WriteLn('  Prompt and learn default to the adaptive soft seven-provider');
  WriteLn('    profile. Explicit provider composition retains legacy defaults.');
end;

procedure ListProviders;
var
  LIndex: Integer;
begin
  for LIndex := 0 to StopProviders.Count - 1 do
  begin
    WriteLn(StopProviders.Items[LIndex].Family);
  end;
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
  if ParamStr(1) = 'providers' then
  begin
    if ParamCount <> 1 then
    begin
      raise EArgumentException.Create(
        'The providers command accepts no arguments');
    end;
    ListProviders;
    Exit;
  end;
  if (ParamStr(1) <> 'prompt') and (ParamStr(1) <> 'eval') and
      (ParamStr(1) <> 'learn') then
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
    if ((ParamStr(1) = 'eval') or (ParamStr(1) = 'learn') or
      HasArgument('--validate')) and
      (LReader.FullValidation(LError) <> rsReady) then
    begin
      raise EReadError.Create('Revision validation failed: ' + LError);
    end;
    GTrust := nil;
    if HasArgument('--trust') then
    begin
      GTrust := OpenTrustGraph(ArgumentValue('--trust'));
      CheckTrustRevision(GTrust, LReader.ModelId, LReader.Revision);
    end;
    LExplore := HasArgument('--explore');
    if ParamStr(1) = 'eval' then
    begin
      RunEvaluation(LReader, ParamStr(4), ParamStr(5), LExplore);
    end
    else if ParamStr(1) = 'learn' then
    begin
      if ArgumentValue('--cloud-mode') = '' then
      begin
        if GConfig.DefaultProfile then
        begin
          LMode := emCloudWfc;
        end
        else
        begin
          LMode := emIslandsOnly;
        end;
      end
      else
      begin
        LMode := ParseMode(ArgumentValue('--cloud-mode'));
      end;
      RunLearning(LReader, ParamStr(4), ParamStr(5), LMode);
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
        if GConfig.DefaultProfile then
        begin
          LMode := emCloudWfc;
        end
        else
        begin
          LMode := emIslandsOnly;
        end;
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
