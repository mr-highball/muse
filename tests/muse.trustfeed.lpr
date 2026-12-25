(*
Copyright (c) 2026 mr-highball
SPDX-License-Identifier: LicenseRef-Muse-NC-1.0
Muse - noncommercial research and use with attribution.
Commercial use requires written permission. See LICENSE and NOTICE.md.
*)
program MuseTrustFeed;

{$mode delphi}
{$H+}

uses
  Classes,
  Math,
  SysUtils,
  muse.checks,
  muse.clouds,
  muse.generation,
  muse.learning,
  muse.lookup,
  muse.model,
  muse.termination,
  muse.trust.feeder,
  muse.trust.learning;

type
  TForwardGateStream = class(TStream)
  private
    FAllowed: Integer;
    FData: RawByteString;
    FOffset: Integer;
    FReadCalls: Integer;
  public
    constructor Create(const AData: RawByteString; const AAllowed: Integer);
    procedure AllowAll;
    procedure Restrict(const AAllowed: Integer);
    function Read(var ABuffer; ACount: LongInt): LongInt; override;
    function Write(const ABuffer; ACount: LongInt): LongInt; override;
    function Seek(const AOffset: Int64; AOrigin: TSeekOrigin): Int64; override;
    property ReadCalls: Integer read FReadCalls;
  end;

  TTrapStream = class(TStream)
  public
    function Read(var ABuffer; ACount: LongInt): LongInt; override;
    function Write(const ABuffer; ACount: LongInt): LongInt; override;
    function Seek(const AOffset: Int64; AOrigin: TSeekOrigin): Int64; override;
  end;

  TGateProvider = class(TInterfacedObject, IStopProvider)
  private
    FOpened: Boolean;
    FStream: TForwardGateStream;
  public
    constructor Create(const AStream: TForwardGateStream);
    function Name: String;
    function NeedsTopology: Boolean;
    procedure Evaluate(const AStep: TStopStep; const AParent: IStopState;
      out AChild: IStopState; out AVote: TStopVote);
    property Opened: Boolean read FOpened;
  end;

constructor TForwardGateStream.Create(const AData: RawByteString;
  const AAllowed: Integer);
begin
  inherited Create;
  FData := AData;
  FAllowed := AAllowed;
end;

procedure TForwardGateStream.AllowAll;
begin
  FAllowed := Length(FData);
end;

procedure TForwardGateStream.Restrict(const AAllowed: Integer);
begin
  FAllowed := AAllowed;
end;

function TForwardGateStream.Read(var ABuffer; ACount: LongInt): LongInt;
begin
  Inc(FReadCalls);
  if ACount < 0 then
  begin
    raise EReadError.Create('Hidden continuation read before prediction');
  end;
  Result := Min(ACount, Length(FData) - FOffset);
  if FOffset + Result > FAllowed then
  begin
    raise EReadError.Create('Hidden continuation read before prediction');
  end;
  if Result > 0 then
  begin
    Move(FData[FOffset + 1], ABuffer, Result);
    Inc(FOffset, Result);
  end;
end;

function TForwardGateStream.Write(const ABuffer; ACount: LongInt): LongInt;
begin
  Result := 0;
  raise EWriteError.Create('Read-only calibration stream');
end;

function TForwardGateStream.Seek(const AOffset: Int64;
  AOrigin: TSeekOrigin): Int64;
begin
  Result := 0;
  raise EStreamError.Create('Calibration stream is forward-only');
end;

function TTrapStream.Read(var ABuffer; ACount: LongInt): LongInt;
begin
  Result := 0;
  raise EReadError.Create('Unselected stream was read');
end;

function TTrapStream.Write(const ABuffer; ACount: LongInt): LongInt;
begin
  Result := 0;
  raise EWriteError.Create('Unselected stream was written');
end;

function TTrapStream.Seek(const AOffset: Int64; AOrigin: TSeekOrigin): Int64;
begin
  Result := 0;
  raise EStreamError.Create('Unselected stream was inspected');
end;

constructor TGateProvider.Create(const AStream: TForwardGateStream);
begin
  inherited Create;
  FStream := AStream;
end;

function TGateProvider.Name: String;
begin
  Result := 'gate';
end;

function TGateProvider.NeedsTopology: Boolean;
begin
  Result := False;
end;

procedure TGateProvider.Evaluate(const AStep: TStopStep;
  const AParent: IStopState; out AChild: IStopState; out AVote: TStopVote);
begin
  AChild := nil;
  AVote := Default(TStopVote);
  AVote.Confidence := 1;
  AVote.StopChance := AStep.Choice.StopChance;
  FOpened := True;
  FStream.AllowAll;
end;

function MemoryStream(const ABytes: RawByteString): TMemoryStream;
begin
  Result := TMemoryStream.Create;
  if ABytes <> '' then
  begin
    Result.WriteBuffer(ABytes[1], Length(ABytes));
  end;
  Result.Position := 0;
end;

procedure FillFit(out ASources: array of TLearningSource);
var
  LIndex: Integer;
begin
  for LIndex := 0 to High(ASources) do
  begin
    ASources[LIndex] := Default(TLearningSource);
    ASources[LIndex].ContentId := 'fit-' + IntToStr(LIndex);
    ASources[LIndex].Selected := True;
    ASources[LIndex].Stream := MemoryStream('Q:answer' + #0#$FF#$80#0);
  end;
end;

procedure FreeSources(var ASources: array of TLearningSource);
var
  LIndex: Integer;
begin
  for LIndex := 0 to High(ASources) do
  begin
    ASources[LIndex].Stream.Free;
    ASources[LIndex].Stream := nil;
  end;
end;

function FeedOptions(const AExamples: Int64): TTrustFeedOptions;
begin
  Result := DefaultTrustFeedOptions;
  Result.PromptBytes := 2;
  Result.LookaheadBytes := 6;
  Result.Stride := 2;
  Result.MaxExamples := AExamples;
end;

function GateOptions: TTrustFeedOptions;
begin
  Result := FeedOptions(1);
  Result.PromptBytes := 7;
  Result.LookaheadBytes := 1;
  Result.Stride := 7;
end;

procedure Main;
var
  LCalibration: array[0..1] of TLearningSource;
  LCloudOptions: TCloudLearnOptions;
  LFeed: TTrustFeedStats;
  LFit: array[0..3] of TLearningSource;
  LGate: TGateProvider;
  LGateStream: TForwardGateStream;
  LGeneration: TGenerationOptions;
  LIslandIndex: Integer;
  LLearner: TTrustLearner;
  LLimits: TLearningLimits;
  LPolicy: TStopPolicy;
  LReader: TMemoryModelReader;
  LRejected: Boolean;
  LResult: TTrustTrainingResult;
  LShared: TMemoryStream;
begin
  LPolicy := Default(TStopPolicy);
  AddStopProvider(LPolicy, LearnedStopProvider);
  FillFit(LFit);
  LFit[High(LFit)].Stream.Free;
  LFit[High(LFit)].Selected := False;
  LFit[High(LFit)].Stream := TTrapStream.Create;
  LLimits := DefaultLearningLimits;
  LLimits.MaxDistance := 16;
  LCloudOptions := DefaultCloudLearnOptions;
  LCloudOptions.Enabled := False;
  LGeneration := DefaultGenerationOptions;
  LGeneration.MaxBytes := 16;
  LGeneration.MaxRounds := 16;

  LCalibration[0] := Default(TLearningSource);
  LCalibration[0].ContentId := 'calibration-hidden';
  LCalibration[0].Selected := True;
  LCalibration[0].Stream := MemoryStream('Q:answer' + #$DE#$AD);
  LCalibration[1] := Default(TLearningSource);
  LCalibration[1].ContentId := 'holdout-unselected';
  LCalibration[1].Selected := False;
  LCalibration[1].Stream := TTrapStream.Create;
  try
    LResult := LearnModelWithTrust('feed-model', 'v1', LFit, LCalibration,
      LLimits, LCloudOptions, FeedOptions(1), LGeneration, LPolicy);
    Check(LResult.Trust <> nil, 'Combined feeder returned no trust graph');
    Check((LResult.Feed.SelectedSources = 1) and
      (LResult.Feed.Examples = 1), 'Combined feeder selected the wrong inputs');
    Check(not FindIsland(LResult.Model.Islands, #$DE#$AD, LIslandIndex),
      'Calibration-only bytes leaked into atlas fitting');
  finally
    FreeSources(LCalibration);
  end;

  LReader := TMemoryModelReader.Create('feed-model', 'v1', LResult.Model);
  try
    LGateStream := TForwardGateStream.Create('Q:answer', 7);
    try
      LPolicy := Default(TStopPolicy);
      LGate := TGateProvider.Create(LGateStream);
      AddStopProvider(LPolicy, LGate);
      LLearner := TTrustLearner.Create(LReader);
      try
        LCalibration[0] := Default(TLearningSource);
        LCalibration[0].ContentId := 'forward-only-end';
        LCalibration[0].Selected := True;
        LCalibration[0].Stream := LGateStream;
        FeedTrustSources(Slice(LCalibration, 1), GateOptions, LGeneration,
          LPolicy, LLearner, LFeed);
        Check(LGate.Opened,
          'Prediction did not precede hidden-byte reading');
        Check((LFeed.EndLabels = 1) and (LFeed.CensoredLabels = 0),
          'True source end was not the stop label');
        Check((LFeed.BytesRead = 8) and (LFeed.Examples = 1),
          'Forward-only feed accounting changed');
      finally
        LLearner.Free;
      end;
    finally
      LGateStream.Free;
    end;

    LGateStream := TForwardGateStream.Create('Q:answerM', 7);
    try
      LPolicy := Default(TStopPolicy);
      LGate := TGateProvider.Create(LGateStream);
      AddStopProvider(LPolicy, LGate);
      LLearner := TTrustLearner.Create(LReader);
      try
        LCalibration[0].ContentId := 'forward-only-cut';
        LCalibration[0].Stream := LGateStream;
        FeedTrustSources(Slice(LCalibration, 1), GateOptions, LGeneration,
          LPolicy, LLearner, LFeed);
        Check((LFeed.EndLabels = 0) and (LFeed.CensoredLabels = 1),
          'Sampled window cut was mislabeled as source end');
        Check(LFeed.BytesRead = 9, 'One-byte future probe was not retained');
      finally
        LLearner.Free;
      end;
    finally
      LGateStream.Free;
    end;
  finally
    LReader.Free;
  end;

  LCalibration[0] := Default(TLearningSource);
  LCalibration[0].ContentId := LFit[0].ContentId;
  LCalibration[0].Selected := True;
  LCalibration[0].Stream := MemoryStream('Q:answer');
  LRejected := False;
  try
    try
      LResult := LearnModelWithTrust('duplicate-id', 'v1', LFit,
        Slice(LCalibration, 1), LLimits, LCloudOptions, FeedOptions(1),
        LGeneration, LPolicy);
    except
      on EArgumentException do
      begin
        LRejected := True;
      end;
    end;
    Check(LRejected, 'Repeated fit/calibration content ID was accepted');
  finally
    LCalibration[0].Stream.Free;
  end;

  LShared := MemoryStream('Q:answer');
  LCalibration[0] := Default(TLearningSource);
  LCalibration[0].ContentId := 'shared-calibration';
  LCalibration[0].Selected := True;
  LCalibration[0].Stream := LShared;
  LFit[0].Stream.Free;
  LFit[0].Stream := LShared;
  LRejected := False;
  try
    try
      LResult := LearnModelWithTrust('duplicate-stream', 'v1', LFit,
        Slice(LCalibration, 1), LLimits, LCloudOptions, FeedOptions(1),
        LGeneration, LPolicy);
    except
      on EArgumentException do
      begin
        LRejected := True;
      end;
    end;
    Check(LRejected, 'Repeated fit/calibration stream was accepted');
  finally
    LFit[0].Stream := nil;
    LShared.Free;
  end;

  FreeSources(LFit);
  WriteLn('PASS native blind trust feeder and fit/calibration separation');
end;

begin
  Main;
end.
