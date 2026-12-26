(*
Copyright (c) 2026 mr-highball
SPDX-License-Identifier: LicenseRef-Muse-NC-1.0
Muse - noncommercial research and use with attribution.
Commercial use requires written permission. See LICENSE and NOTICE.md.
*)
program MuseMirrorReplay;

{$mode delphi}
{$H+}

uses
  Math,
  SysUtils,
  muse.generation,
  muse.lookup,
  muse.model,
  muse.termination,
  muse.themis.stopping,
  muse.training;

type
  IReplayState = interface(IStopState)
    ['{2EA2BDCE-843B-47A3-9987-D9C116BB5C75}']
    function GetDepth: Integer;
  end;

  TReplayState = class(TInterfacedObject, IReplayState)
  private
    FDepth: Integer;
  public
    constructor Create(const ADepth: Integer);
    function GetDepth: Integer;
  end;

  TReplayProvider = class(TInterfacedObject, IStopProvider)
  public
    function Name: String;
    function NeedsTopology: Boolean;
    procedure Evaluate(const AStep: TStopStep; const AParent: IStopState;
      out AChild: IStopState; out AVote: TStopVote);
  end;

procedure Check(const ACondition: Boolean; const AMessage: String);
begin
  if not ACondition then
  begin
    raise Exception.Create(AMessage);
  end;
end;

constructor TReplayState.Create(const ADepth: Integer);
begin
  inherited Create;
  FDepth := ADepth;
end;

function TReplayState.GetDepth: Integer;
begin
  Result := FDepth;
end;

function TReplayProvider.Name: String;
begin
  Result := 'replay';
end;

function TReplayProvider.NeedsTopology: Boolean;
begin
  Result := False;
end;

procedure TReplayProvider.Evaluate(const AStep: TStopStep;
  const AParent: IStopState; out AChild: IStopState; out AVote: TStopVote);
var
  LChild: IReplayState;
  LDepth: Integer;
  LParent: IReplayState;
  LState: TReplayState;
begin
  AVote := Default(TStopVote);
  LDepth := 1;
  if Supports(AParent, IReplayState, LParent) then
  begin
    LDepth := LParent.GetDepth + 1;
  end;
  LState := TReplayState.Create(LDepth);
  LChild := LState;
  AChild := LChild;
  if AStep.Choice.Link.Value = '' then
  begin
    Exit;
  end;
  AVote.Confidence := 1;
  case LDepth of
    1:
      AVote.StopChance := 0.2;
    2:
      AVote.StopChance := 0.8;
  else
    AVote.StopChance := 0.9;
  end;
end;

function Reply(const AOutput: RawByteString): TReplyGraph;
var
  LIndex: Integer;
begin
  Result := Default(TReplyGraph);
  Result.HasCandidate := True;
  Result.Output := AOutput;
  Result.Rounds := Length(AOutput);
  SetLength(Result.Nodes, Length(AOutput) + 1);
  for LIndex := 0 to Length(AOutput) - 1 do
  begin
    Result.Nodes[LIndex].Parent := LIndex - 1;
    Result.Nodes[LIndex].Value := AOutput[LIndex + 1];
    Result.Nodes[LIndex].Strength := 0.5;
    Result.Nodes[LIndex].StopChance := 0.123;
  end;
  Result.Nodes[Length(AOutput)].Parent := Length(AOutput) - 1;
  Result.Nodes[Length(AOutput)].Open := True;
end;

procedure CheckReplay;
var
  LFirst: TReplyGraph;
  LFork: TThemisStopping;
  LOptions: TGenerationOptions;
  LOriginal: TReplyGraph;
  LPolicy: TStopPolicy;
  LReader: TMemoryModelReader;
  LSecond: TReplyGraph;
  LStopping: TThemisStopping;
begin
  LReader := TMemoryModelReader.Create('mirror', 'r1',
    Train(['ABC', 'ABD'], 1, 2), 8);
  try
    LOptions := DefaultGenerationOptions;
    LPolicy := Default(TStopPolicy);
    LPolicy.AllowSoftDirectives := True;
    LPolicy.SharedBoundaries := True;
    LPolicy.UseLearnedPrior := True;
    AddStopProvider(LPolicy, TReplayProvider.Create);
    LStopping := TThemisStopping.Create(LReader, LOptions, LPolicy);
    try
      LFirst := Reply('XYZ');
      LOriginal := LFirst;
      LFork := LStopping.Fork;
      try
        LFork.Replay('prompt', nil, LFirst);
        Check((Length(LFork.Trace.Steps) = 3) and
          (Length(LFork.Trace.Boundaries) = 4),
          'Replay trace does not cover the revised path');
        Check(Abs(LFirst.Nodes[0].StopChance - 0.35) < 1E-12,
          'Replay did not start provider state at the first byte');
        Check(Abs(LFirst.Nodes[1].StopChance - 0.65) < 1E-12,
          'Replay did not advance provider state at the second byte');
        Check(Abs(LFirst.Nodes[2].StopChance - 0.70) < 1E-12,
          'Replay did not advance provider state at the third byte');
      finally
        LFork.Free;
      end;
      Check(Abs(LOriginal.Nodes[0].StopChance - 0.123) < 1E-12,
        'Replay mutated the shared draft graph');
      Check(Length(LStopping.Trace.Steps) = 0,
        'Fork replay changed the draft stopping trace');

      LSecond := Reply('XYZ');
      LFork := LStopping.Fork;
      try
        LFork.Replay('prompt', nil, LSecond);
      finally
        LFork.Free;
      end;
      Check((LSecond.Nodes[0].StopChance = LFirst.Nodes[0].StopChance) and
        (LSecond.Nodes[1].StopChance = LFirst.Nodes[1].StopChance) and
        (LSecond.Nodes[2].StopChance = LFirst.Nodes[2].StopChance),
        'A fresh replay inherited provider state from an earlier pass');
    finally
      LStopping.Free;
    end;
  finally
    LReader.Free;
  end;
end;

begin
  CheckReplay;
  WriteLn('PASS Katoptron stopping replay and fork isolation');
end.
