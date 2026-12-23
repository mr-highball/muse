(*
Copyright (c) 2026 mr-highball
SPDX-License-Identifier: LicenseRef-Muse-NC-1.0
Muse - noncommercial research and use with attribution.
Commercial use requires written permission. See LICENSE and NOTICE.md.
*)
unit muse.internal.bytes;

{$mode delphi}
{$H+}

interface

uses
  muse.core;

function ProbeSequence(const ARequest: TMuseRequest): TMuseResult;
function EncodeByteToken(const AValue: Byte): AnsiString;
function TryDecodeByteToken(const AToken: AnsiString; out AValue: Byte): Boolean;

implementation

uses
  Classes,
  SysUtils,
  wfc,
  wfc_model,
  wfc_sequence,
  wfc_sequence_graph,
  wfc_sequence_learn;

type
  TByteVocabulary = array[Byte] of TWfcModelToken;
  TProbeBuffer = array[0..MaximumProbeBytes] of Byte;

  EProbeFailure = class(Exception)
  private
    FStatus: TMuseStatus;
  public
    constructor Create(const AStatus: TMuseStatus; const AMessage: String);
    property Status: TMuseStatus read FStatus;
  end;

function EncodeByteToken(const AValue: Byte): AnsiString;
const
  CHex: array[0..15] of AnsiChar = '0123456789ABCDEF';
begin
  SetLength(Result, 3);
  Result[1] := 'b';
  Result[2] := CHex[AValue shr 4];
  Result[3] := CHex[AValue and $0F];
end;

function TryDecodeByteToken(const AToken: AnsiString; out AValue: Byte): Boolean;
const
  CHex = '0123456789ABCDEF';
var
  LHigh: Integer;
  LLow: Integer;
begin
  Result := False;
  AValue := 0;
  if (Length(AToken) <> 3) or (AToken[1] <> 'b') then
  begin
    Exit;
  end;
  LHigh := Pos(AToken[2], CHex) - 1;
  LLow := Pos(AToken[3], CHex) - 1;
  if (LHigh < 0) or (LLow < 0) then
  begin
    Exit;
  end;
  AValue := LHigh * 16 + LLow;
  Result := True;
end;

constructor EProbeFailure.Create(const AStatus: TMuseStatus; const AMessage: String);
begin
  inherited Create(AMessage);
  FStatus := AStatus;
end;

procedure ValidateRequest(const ARequest: TMuseRequest);
var
  LSource: TStream;
begin
  if (ARequest.ModelRevision <> '') and (ARequest.ModelRevision <> ByteProbeRevision) then
  begin
    raise EProbeFailure.Create(msInvalidRequest, 'Unknown byte probe revision');
  end;
  if ARequest.PriorGraph <> '' then
  begin
    raise EProbeFailure.Create(msInvalidRequest, 'This probe cannot resume a graph');
  end;
  if (ARequest.Limits.MaxOutputBytes < 0) or (ARequest.Limits.MaxBacktracks < 0) then
  begin
    raise EProbeFailure.Create(msInvalidRequest, 'Limits must be nonnegative');
  end;
  if ARequest.Limits.MaxOutputBytes > MaximumProbeBytes then
  begin
    raise EProbeFailure.Create(msInvalidRequest,
      Format('The byte probe accepts at most %d output bytes', [MaximumProbeBytes]));
  end;
  if Length(ARequest.Sources) > MaximumProbeSources then
  begin
    raise EProbeFailure.Create(msInvalidRequest,
      Format('The byte probe accepts at most %d sources', [MaximumProbeSources]));
  end;
  for LSource in ARequest.Sources do
  begin
    if LSource = nil then
    begin
      raise EProbeFailure.Create(msInvalidRequest, 'Missing source stream');
    end;
  end;
end;

function ReadSource(const ASource: TStream; const ARemaining: Integer;
  var ABuffer: TProbeBuffer): Integer;
var
  LRead: Integer;
  LRequested: Integer;
begin
  Result := 0;
  repeat
    { One extra byte distinguishes exact EOF from a truncated prefix. }
    LRequested := ARemaining - Result + 1;
    try
      LRead := ASource.Read(ABuffer[Result], LRequested);
    except
      on LException: Exception do
      begin
        if (LException is EOutOfMemory) or (LException is EExternal) then
        begin
          raise;
        end;
        raise EProbeFailure.Create(msInputError, LException.Message);
      end;
    end;
    if (LRead < 0) or (LRead > LRequested) then
    begin
      raise EProbeFailure.Create(msInputError, 'Invalid stream read count');
    end;
    Inc(Result, LRead);
    if Result > ARemaining then
    begin
      raise EProbeFailure.Create(msByteLimit, 'Input exceeds the byte probe output budget');
    end;
  until LRead = 0;
end;

function CollectSamples(const ARequest: TMuseRequest;
  var AResult: TMuseResult): TWfcSequenceSamples;
var
  LBuffer: TProbeBuffer;
  LVocabulary: TByteVocabulary;
  LRemaining: Integer;
  LSource: Integer;
  LCount: Integer;
  LSample: Integer;
  LIndex: Integer;
  LByte: Byte;
begin
  Result := nil;
  LVocabulary := Default(TByteVocabulary);
  LRemaining := MaximumProbeBytes;
  if (ARequest.Limits.MaxOutputBytes > 0) and (ARequest.Limits.MaxOutputBytes < LRemaining) then
  begin
    LRemaining := ARequest.Limits.MaxOutputBytes;
  end;

  SetLength(AResult.SourceLengths, Length(ARequest.Sources));
  SetLength(Result, Length(ARequest.Sources));
  LSample := 0;
  for LSource := 0 to High(ARequest.Sources) do
  begin
    LCount := ReadSource(ARequest.Sources[LSource], LRemaining, LBuffer);
    AResult.SourceLengths[LSource] := LCount;
    if LCount = 0 then
    begin
      Continue;
    end;

    SetLength(Result[LSample].Tokens, LCount);
    for LIndex := 0 to LCount - 1 do
    begin
      LByte := LBuffer[LIndex];
      if LVocabulary[LByte] = '' then
      begin
        LVocabulary[LByte] := EncodeByteToken(LByte);
      end;
      Result[LSample].Tokens[LIndex] := LVocabulary[LByte];
    end;
    Dec(LRemaining, LCount);
    Inc(LSample);
  end;
  SetLength(Result, LSample);
end;

procedure SolveSample(const AModel: TWfcSequenceModel; const ATokens: TWfcModelTokens;
  const ARequest: TMuseRequest; var AOutput: TBytes; const AOffset: Integer);
var
  LGraph: TGraph;
  LOptions: TGraphSolveOptions;
  LReport: TGraphSolveReport;
  LSequence: TWfcGeneratedSequence;
  LValidation: TWfcSequenceGraphValidationReport;
  LIndex: Integer;
  LByte: Byte;
begin
  LSequence := Default(TWfcGeneratedSequence);
  LGraph := TGraph.Create;
  try
    LGraph.Reshape(Length(ATokens), 1, 1);
    LGraph.WrapNeighbors := False;
    LGraph.Seed := ARequest.Seed;
    ApplySequenceModelToGraph(AModel, LGraph, wseWhole);
    { Pin the public tokens. WFC still resolves and validates latent histories. }
    IntersectSequencePrefix(AModel, LGraph, ATokens);
    LOptions := DefaultGraphSolveOptions;
    LOptions.MaxBacktracks := ARequest.Limits.MaxBacktracks;
    if not LGraph.TrySolve(LOptions, LReport) then
    begin
      if LReport.Status = gssBacktrackLimit then
      begin
        raise EProbeFailure.Create(msSearchLimit, 'Backtrack limit reached');
      end;
      raise EProbeFailure.Create(msContradiction, 'No compatible sequence');
    end;
    if not CaptureSolvedSequence(AModel, LGraph, wseWhole, LSequence, LValidation) then
    begin
      raise EProbeFailure.Create(msAdapterError, DescribeSequenceGraphIssue(LValidation.Issue));
    end;
    if Length(LSequence.Tokens) <> Length(ATokens) then
    begin
      raise EProbeFailure.Create(msAdapterError, 'Unexpected solved sequence length');
    end;
    for LIndex := 0 to High(LSequence.Tokens) do
    begin
      if not TryDecodeByteToken(LSequence.Tokens[LIndex], LByte) then
      begin
        raise EProbeFailure.Create(msAdapterError, 'Invalid byte token');
      end;
      AOutput[AOffset + LIndex] := LByte;
    end;
  finally
    LGraph.Free;
  end;
end;

procedure ReplaySamples(const ASamples: TWfcSequenceSamples; const ARequest: TMuseRequest;
  var AResult: TMuseResult);
const
  COrder = 2;
var
  LModel: TWfcSequenceModel;
  LSample: TWfcSequenceSample;
  LOffset: Integer;
begin
  if Length(ASamples) = 0 then
  begin
    Exit;
  end;
  try
    LModel := LearnSequenceModelCorpus(ASamples, COrder, wmbOpen);
  except
    on LException: EWfcSequence do
    begin
      raise EProbeFailure.Create(msModelRejected, LException.Message);
    end;
  end;
  try
    AResult.Diagnostics.SampleCount := LModel.SampleCount;
    AResult.Diagnostics.ObservationCount := LModel.ObservationCount;
    AResult.Diagnostics.VocabularySize := LModel.PublicTokenCount;
    AResult.Diagnostics.StateCount := LModel.StateCount;
    SetLength(AResult.Output, LModel.ObservationCount);
    LOffset := 0;
    for LSample in ASamples do
    begin
      SolveSample(LModel, LSample.Tokens, ARequest, AResult.Output, LOffset);
      Inc(LOffset, Length(LSample.Tokens));
    end;
  finally
    LModel.Free;
  end;
end;

function ProbeSequence(const ARequest: TMuseRequest): TMuseResult;
var
  LSamples: TWfcSequenceSamples;
begin
  Result := Default(TMuseResult);
  Result.Seed := ARequest.Seed;
  Result.ModelRevision := ByteProbeRevision;
  try
    ValidateRequest(ARequest);
    LSamples := CollectSamples(ARequest, Result);
    ReplaySamples(LSamples, ARequest, Result);
    Result.Status := msComplete;
    Exit;
  except
    on LException: EProbeFailure do
    begin
      Result.Status := LException.Status;
      Result.Diagnostics.Message := LException.Message;
    end;
    on LException: Exception do
    begin
      if not ((LException is EWfcModel) or (LException is EArgumentException) or
        (LException is EInvalidOperation) or (LException is ERangeError)) then
      begin
        raise;
      end;
      Result.Status := msAdapterError;
      Result.Diagnostics.Message := LException.Message;
    end;
  end;
  Result.Output := nil;
  Result.SourceLengths := nil;
end;

end.
