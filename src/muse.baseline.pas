(*
Copyright (c) 2026 mr-highball
SPDX-License-Identifier: LicenseRef-Muse-NC-1.0
Muse - noncommercial research and use with attribution.
Commercial use requires written permission. See LICENSE and NOTICE.md.
*)
unit muse.baseline;

{$mode delphi}
{$H+}

interface

uses
  SysUtils;

const
  BaselineRevision = 'muse.local-sequence-baseline.v1';
  MaximumBaselineSamples = 256;
  MaximumBaselineBytes = 65536;
  MaximumBaselinePrefixBytes = 4095;

type
  TMuseByteSample = TBytes;
  TMuseByteSamples = array of TMuseByteSample;

  TBaselineStatus = (bsInvalidRequest, bsModelRejected, bsSearchLimit,
    bsContradiction, bsAdapterError, bsComplete);

  TBaselineRequest = record
    FixtureId: String;
    ModelRevision: String;
    Training: TMuseByteSamples;
    VisiblePrefix: TBytes;
    Order: Integer;
    Seed: Cardinal;
    MaxBacktracks: Integer;
  end;

  TBaselineReceipt = record
    Revision: String;
    FixtureId: String;
    ModelRevision: String;
    TrainingDigest: String;
    PromptDigest: String;
    Status: TBaselineStatus;
    Seed: Cardinal;
    Order: Integer;
    MaxBacktracks: Integer;
    TrainingSampleCount: Integer;
    TrainingObservationCount: Integer;
    VocabularySize: Integer;
    StateCount: Integer;
    DecisionCount: Integer;
    VisiblePrefix: TBytes;
    Output: TBytes;
    CompletionReason: String;
    ElapsedMilliseconds: QWord;
  end;

function RunLocalBaseline(const ARequest: TBaselineRequest): TBaselineReceipt;
function ShuffleSampleOutcomes(const ASamples: TMuseByteSamples;
  const ASeed: Cardinal): TMuseByteSamples;
function BaselineBytesDigest(const ABytes: TBytes): String;
function BaselineSamplesDigest(const ASamples: TMuseByteSamples): String;
function EncodeBaselineReceipt(const AReceipt: TBaselineReceipt;
  const AIncludeTiming: Boolean = False): String;

implementation

uses
  wfc,
  wfc_model,
  wfc_sequence,
  wfc_sequence_graph,
  wfc_sequence_learn;

function ByteToken(const AValue: Byte): TWfcModelToken;
const
  CHex: array[0..15] of AnsiChar = '0123456789ABCDEF';
begin
  SetLength(Result, 3);
  Result[1] := 'b';
  Result[2] := CHex[AValue shr 4];
  Result[3] := CHex[AValue and $0F];
end;

function TokenByte(const AToken: TWfcModelToken): Byte;
var
  LCode: Integer;
begin
  if Length(AToken) <> 3 then
  begin
    raise EConvertError.Create('Baseline token length is invalid');
  end;
  Val('$' + Copy(String(AToken), 2, 2), Result, LCode);
  if (LCode <> 0) or (AToken[1] <> 'b') then
  begin
    raise EConvertError.Create('Baseline token is invalid');
  end;
end;

function TokensForBytes(const ABytes: TBytes): TWfcModelTokens;
var
  LIndex: Integer;
begin
  Result := nil;
  SetLength(Result, Length(ABytes));
  for LIndex := 0 to High(ABytes) do
  begin
    Result[LIndex] := ByteToken(ABytes[LIndex]);
  end;
end;

procedure DigestByte(var AFirst, ASecond: Cardinal; const AValue: Byte);
begin
  AFirst := Cardinal((QWord(AFirst xor AValue) * 16777619) and $FFFFFFFF);
  ASecond := Cardinal((QWord(ASecond xor (AValue + 1)) * 2246822519) and $FFFFFFFF);
end;

procedure DigestLength(var AFirst, ASecond: Cardinal; const AValue: Integer);
var
  LShift: Integer;
begin
  for LShift := 0 to 3 do
  begin
    DigestByte(AFirst, ASecond, Byte(Cardinal(AValue) shr (LShift * 8)));
  end;
end;

function DigestText(const AFirst, ASecond: Cardinal): String;
begin
  Result := IntToHex(AFirst, 8) + IntToHex(ASecond, 8);
end;

function BaselineBytesDigest(const ABytes: TBytes): String;
var
  LFirst: Cardinal;
  LIndex: Integer;
  LSecond: Cardinal;
begin
  LFirst := 2166136261;
  LSecond := 3266489917;
  DigestLength(LFirst, LSecond, Length(ABytes));
  for LIndex := 0 to High(ABytes) do
  begin
    DigestByte(LFirst, LSecond, ABytes[LIndex]);
  end;
  Result := DigestText(LFirst, LSecond);
end;

function BaselineSamplesDigest(const ASamples: TMuseByteSamples): String;
var
  LFirst: Cardinal;
  LSampleIndex: Integer;
  LSecond: Cardinal;
  LTokenIndex: Integer;
begin
  LFirst := 2166136261;
  LSecond := 3266489917;
  DigestLength(LFirst, LSecond, Length(ASamples));
  for LSampleIndex := 0 to High(ASamples) do
  begin
    DigestLength(LFirst, LSecond, Length(ASamples[LSampleIndex]));
    for LTokenIndex := 0 to High(ASamples[LSampleIndex]) do
    begin
      DigestByte(LFirst, LSecond, ASamples[LSampleIndex][LTokenIndex]);
    end;
  end;
  Result := DigestText(LFirst, LSecond);
end;

function CopySamples(const ASamples: TMuseByteSamples): TMuseByteSamples;
var
  LSampleIndex: Integer;
  LTokenIndex: Integer;
begin
  Result := nil;
  SetLength(Result, Length(ASamples));
  for LSampleIndex := 0 to High(ASamples) do
  begin
    SetLength(Result[LSampleIndex], Length(ASamples[LSampleIndex]));
    for LTokenIndex := 0 to High(ASamples[LSampleIndex]) do
    begin
      Result[LSampleIndex][LTokenIndex] := ASamples[LSampleIndex][LTokenIndex];
    end;
  end;
end;

function ShuffleSampleOutcomes(const ASamples: TMuseByteSamples;
  const ASeed: Cardinal): TMuseByteSamples;
var
  LIndex: Integer;
  LOutcomes: TBytes;
  LTemporary: Byte;
begin
  Result := CopySamples(ASamples);
  SetLength(LOutcomes, Length(Result));
  for LIndex := 0 to High(Result) do
  begin
    if Length(Result[LIndex]) = 0 then
    begin
      raise EArgumentException.Create('Baseline shuffle samples cannot be empty');
    end;
    LOutcomes[LIndex] := Result[LIndex][High(Result[LIndex])];
  end;
  if Length(LOutcomes) > 1 then
  begin
    if (ASeed and 1) = 0 then
    begin
      LTemporary := LOutcomes[0];
      for LIndex := 0 to High(LOutcomes) - 1 do
      begin
        LOutcomes[LIndex] := LOutcomes[LIndex + 1];
      end;
      LOutcomes[High(LOutcomes)] := LTemporary;
    end
    else
    begin
      LTemporary := LOutcomes[High(LOutcomes)];
      for LIndex := High(LOutcomes) downto 1 do
      begin
        LOutcomes[LIndex] := LOutcomes[LIndex - 1];
      end;
      LOutcomes[0] := LTemporary;
    end;
  end;
  for LIndex := 0 to High(Result) do
  begin
    Result[LIndex][High(Result[LIndex])] := LOutcomes[LIndex];
  end;
end;

function ValidateRequest(const ARequest: TBaselineRequest;
  out AObservationCount: Integer; out AMessage: String): Boolean;
var
  LSampleIndex: Integer;
begin
  Result := False;
  AObservationCount := 0;
  AMessage := '';
  if (ARequest.FixtureId = '') or (ARequest.ModelRevision = '') then
  begin
    AMessage := 'Fixture and model revisions are required';
    Exit;
  end;
  if (Length(ARequest.Training) = 0) or
      (Length(ARequest.Training) > MaximumBaselineSamples) then
  begin
    AMessage := 'Training sample count is outside the baseline limit';
    Exit;
  end;
  if (Length(ARequest.VisiblePrefix) = 0) or
      (Length(ARequest.VisiblePrefix) > MaximumBaselinePrefixBytes) then
  begin
    AMessage := 'Visible prefix length is outside the baseline limit';
    Exit;
  end;
  if (ARequest.Order < 1) or (ARequest.Order > WFC_SEQUENCE_MAX_ORDER) then
  begin
    AMessage := 'Sequence order is outside the WFC limit';
    Exit;
  end;
  if ARequest.MaxBacktracks < 0 then
  begin
    AMessage := 'Backtrack limit cannot be negative';
    Exit;
  end;
  for LSampleIndex := 0 to High(ARequest.Training) do
  begin
    if Length(ARequest.Training[LSampleIndex]) = 0 then
    begin
      AMessage := 'Baseline training samples cannot be empty';
      Exit;
    end;
    if AObservationCount > MaximumBaselineBytes -
        Length(ARequest.Training[LSampleIndex]) then
    begin
      AMessage := 'Training observations exceed the baseline limit';
      Exit;
    end;
    Inc(AObservationCount, Length(ARequest.Training[LSampleIndex]));
  end;
  Result := True;
end;

function MakeCorpus(const ASamples: TMuseByteSamples): TWfcSequenceSamples;
var
  LIndex: Integer;
begin
  Result := nil;
  SetLength(Result, Length(ASamples));
  for LIndex := 0 to High(ASamples) do
  begin
    Result[LIndex] := MakeWfcSequenceSample(TokensForBytes(ASamples[LIndex]));
  end;
end;

function ReasonForStatus(const AStatus: TBaselineStatus): String;
begin
  case AStatus of
    bsInvalidRequest: Result := 'invalid-request';
    bsModelRejected: Result := 'model-rejected';
    bsSearchLimit: Result := 'search-limit';
    bsContradiction: Result := 'contradiction';
    bsAdapterError: Result := 'adapter-error';
    bsComplete: Result := 'complete';
  end;
end;

function RunLocalBaseline(const ARequest: TBaselineRequest): TBaselineReceipt;
var
  LCorpus: TWfcSequenceSamples;
  LHistory: TBytes;
  LGenerated: TWfcGeneratedSequence;
  LGraph: TGraph;
  LIndex: Integer;
  LModel: TWfcSequenceModel;
  LObservationCount: Integer;
  LOptions: TGraphSolveOptions;
  LReport: TGraphSolveReport;
  LStart: QWord;
  LValidation: TWfcSequenceGraphValidationReport;
begin
  Result := Default(TBaselineReceipt);
  Result.Revision := BaselineRevision;
  Result.FixtureId := ARequest.FixtureId;
  Result.ModelRevision := ARequest.ModelRevision;
  Result.TrainingDigest := BaselineSamplesDigest(ARequest.Training);
  Result.PromptDigest := BaselineBytesDigest(ARequest.VisiblePrefix);
  SetLength(Result.VisiblePrefix, Length(ARequest.VisiblePrefix));
  for LIndex := 0 to High(ARequest.VisiblePrefix) do
  begin
    Result.VisiblePrefix[LIndex] := ARequest.VisiblePrefix[LIndex];
  end;
  Result.Seed := ARequest.Seed;
  Result.Order := ARequest.Order;
  Result.MaxBacktracks := ARequest.MaxBacktracks;
  Result.TrainingSampleCount := Length(ARequest.Training);
  Result.Status := bsInvalidRequest;
  if not ValidateRequest(ARequest, LObservationCount,
      Result.CompletionReason) then
  begin
    Exit;
  end;
  if Length(ARequest.VisiblePrefix) < ARequest.Order - 1 then
  begin
    Result.CompletionReason := 'Insufficient visible history';
    Exit;
  end;
  LHistory := Copy(ARequest.VisiblePrefix, Length(ARequest.VisiblePrefix) -
    (ARequest.Order - 1), ARequest.Order - 1);
  LStart := GetTickCount64;
  LModel := nil;
  LGraph := nil;
  try
    try
      LCorpus := MakeCorpus(ARequest.Training);
      LModel := LearnSequenceModelCorpus(LCorpus, ARequest.Order, wmbOpen);
      Result.TrainingObservationCount := LModel.ObservationCount;
      Result.VocabularySize := LModel.PublicTokenCount;
      Result.StateCount := LModel.StateCount;
      LGraph := TGraph.Create;
      LGraph.Reshape(Length(LHistory) + 1, 1, 1);
      LGraph.WrapNeighbors := False;
      LGraph.Seed := ARequest.Seed;
      ApplySequenceModelToGraph(LModel, LGraph, wseFragment);
      if Length(LHistory) > 0 then
      begin
        IntersectSequencePrefix(LModel, LGraph, TokensForBytes(LHistory));
      end;
      LOptions := DefaultGraphSolveOptions;
      LOptions.MaxBacktracks := ARequest.MaxBacktracks;
      if not LGraph.TrySolve(LOptions, LReport) then
      begin
        if LReport.Status = gssBacktrackLimit then
        begin
          Result.Status := bsSearchLimit;
        end
        else
        begin
          Result.Status := bsContradiction;
        end;
        Result.CompletionReason := ReasonForStatus(Result.Status);
        Exit;
      end;
      if Length(LReport.Passes) > 0 then
      begin
        Result.DecisionCount := LReport.Passes[High(LReport.Passes)].Decisions;
      end;
      LGenerated := Default(TWfcGeneratedSequence);
      if not CaptureSolvedSequence(LModel, LGraph, wseFragment, LGenerated,
          LValidation) then
      begin
        Result.Status := bsAdapterError;
        Result.CompletionReason := DescribeSequenceGraphIssue(LValidation.Issue);
        Exit;
      end;
      if Length(LGenerated.Tokens) <> Length(LHistory) + 1 then
      begin
        raise Exception.Create('WFC returned an unexpected baseline length');
      end;
      SetLength(Result.Output, 1);
      Result.Output[0] := TokenByte(LGenerated.Tokens[High(LGenerated.Tokens)]);
      Result.Status := bsComplete;
      Result.CompletionReason := ReasonForStatus(Result.Status);
    except
      on LException: EWfcSequence do
      begin
        Result.Status := bsModelRejected;
        Result.CompletionReason := LException.Message;
      end;
      on LException: Exception do
      begin
        Result.Status := bsAdapterError;
        Result.CompletionReason := LException.Message;
      end;
    end;
  finally
    LGraph.Free;
    LModel.Free;
    Result.ElapsedMilliseconds := GetTickCount64 - LStart;
  end;
end;

function HexBytes(const ABytes: TBytes): String;
var
  LIndex: Integer;
begin
  Result := '';
  for LIndex := 0 to High(ABytes) do
  begin
    Result := Result + IntToHex(ABytes[LIndex], 2);
  end;
end;

function EncodeBaselineReceipt(const AReceipt: TBaselineReceipt;
  const AIncludeTiming: Boolean): String;
begin
  Result :=
    'revision=' + AReceipt.Revision + LineEnding +
    'fixture=' + AReceipt.FixtureId + LineEnding +
    'model=' + AReceipt.ModelRevision + LineEnding +
    'training-digest=' + AReceipt.TrainingDigest + LineEnding +
    'prompt-digest=' + AReceipt.PromptDigest + LineEnding +
    'status=' + ReasonForStatus(AReceipt.Status) + LineEnding +
    'seed=' + UIntToStr(AReceipt.Seed) + LineEnding +
    'order=' + IntToStr(AReceipt.Order) + LineEnding +
    'max-backtracks=' + IntToStr(AReceipt.MaxBacktracks) + LineEnding +
    'samples=' + IntToStr(AReceipt.TrainingSampleCount) + LineEnding +
    'observations=' + IntToStr(AReceipt.TrainingObservationCount) + LineEnding +
    'vocabulary=' + IntToStr(AReceipt.VocabularySize) + LineEnding +
    'states=' + IntToStr(AReceipt.StateCount) + LineEnding +
    'decisions=' + IntToStr(AReceipt.DecisionCount) + LineEnding +
    'visible=' + HexBytes(AReceipt.VisiblePrefix) + LineEnding +
    'output=' + HexBytes(AReceipt.Output) + LineEnding +
    'reason=' + AReceipt.CompletionReason + LineEnding;
  if AIncludeTiming then
  begin
    Result := Result + 'elapsed-ms=' + UIntToStr(AReceipt.ElapsedMilliseconds) +
      LineEnding;
  end;
end;

end.
