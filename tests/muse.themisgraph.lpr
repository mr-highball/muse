(*
Copyright (c) 2026 mr-highball
SPDX-License-Identifier: LicenseRef-Muse-NC-1.0
Muse - noncommercial research and use with attribution.
Commercial use requires written permission. See LICENSE and NOTICE.md.
*)
program MuseThemisGraphTest;

{$mode delphi}
{$H+}

uses
  Classes,
  Math,
  SysUtils,
  muse.generation,
  muse.lookup,
  muse.training,
  muse.termination,
  muse.model,
  muse.rank,
  muse.themis,
  muse.themis.generation,
  muse.themis.graph,
  muse.themis.learning,
  muse.themis.links,
  muse.themis.engine,
  muse.context,
  muse.trust,
  muse.trust.store,
  muse.themis.types;

const
  CCalibrationBytes = 8192;
  CCorpusBytes = 8192;
  CExtent = 24;

procedure Check(const ACondition: Boolean; const AMessage: String);
begin
  if not ACondition then
  begin
    raise Exception.Create(AMessage);
  end;
end;

function Sequence(const AOffset, ACount: Integer): RawByteString;
var
  LIndex: Integer;
begin
  SetLength(Result, ACount);
  for LIndex := 0 to ACount - 1 do
  begin
    Result[LIndex + 1] := AnsiChar((AOffset + LIndex) mod 31);
  end;
end;

procedure WriteBytes(const APath: String; const AValue: RawByteString);
var
  LStream: TFileStream;
begin
  LStream := TFileStream.Create(APath, fmCreate or fmShareExclusive);
  try
    if AValue <> '' then
    begin
      LStream.WriteBuffer(AValue[1], Length(AValue));
    end;
  finally
    LStream.Free;
  end;
end;

function ReadBytes(const APath: String): RawByteString;
var
  LStream: TFileStream;
begin
  LStream := TFileStream.Create(APath, fmOpenRead or fmShareDenyWrite);
  try
    SetLength(Result, LStream.Size);
    if Result <> '' then
    begin
      LStream.ReadBuffer(Result[1], Length(Result));
    end;
  finally
    LStream.Free;
  end;
end;

procedure WriteSources(const ARoot: String; out AFirst, ASecond: String);
var
  LPrefix: RawByteString;
begin
  LPrefix := Sequence(0, CCorpusBytes);
  AFirst := IncludeTrailingPathDelimiter(ARoot) + 'source-a.bin';
  ASecond := IncludeTrailingPathDelimiter(ARoot) + 'source-b.bin';
  WriteBytes(AFirst, LPrefix + RawByteString(StringOfChar(#$A5, 4096)));
  WriteBytes(ASecond, LPrefix + RawByteString(StringOfChar(#$5A, 4096)));
end;

procedure WritePreferences(const APath: String);
var
  LFile: TextFile;
begin
  AssignFile(LFile, APath);
  Rewrite(LFile);
  try
    WriteLn(LFile, 'prompt_hex'#9'history_hex'#9'preferred_hex'#9'rejected_hex');
    WriteLn(LFile, ThemisHex(Sequence(0, 16)), #9,
      ThemisHex(Sequence(16, 16)), #9, ThemisHex(Sequence(32, 12)), #9,
      ThemisHex(Sequence(33, 12)));
    WriteLn(LFile, ThemisHex(Sequence(100, 16)), #9,
      ThemisHex(Sequence(116, 16)), #9, ThemisHex(Sequence(132, 16)), #9,
      ThemisHex(Sequence(139, 16)));
    WriteLn(LFile, ThemisHex(Sequence(500, 24)), #9'-'#9,
      ThemisHex(Sequence(524, 20)), #9, ThemisHex(Sequence(540, 20)));
  finally
    CloseFile(LFile);
  end;
end;

procedure CheckHex;
var
  LBytes: RawByteString;
begin
  LBytes := #0#1#$7F#$80#$FF;
  Check(ThemisBytes(ThemisHex(LBytes)) = LBytes, 'Hex round trip changed bytes');
  Check(ThemisHex('') = '-', 'Empty byte encoding changed');
  try
    ThemisBytes('0');
    Check(False, 'Odd hex accepted');
  except
    on EArgumentException do
    begin
    end;
  end;
end;

procedure CompareJudges(const ALeft, ARight: TThemis);
var
  LIndex: Integer;
begin
  Check(ALeft.Frozen and ARight.Frozen, 'Pretraining did not freeze judges');
  Check((ALeft.Identity = ARight.Identity) and
    (ALeft.Updates = ARight.Updates) and (ALeft.Count = ARight.Count),
    'Hidden suffix changed the frozen profile');
  for LIndex := 0 to ALeft.Count - 1 do
  begin
    Check((ALeft.Weight(LIndex).Weight = ARight.Weight(LIndex).Weight) and
      (ALeft.Weight(LIndex).Center = ARight.Weight(LIndex).Center) and
      (ALeft.Weight(LIndex).Count = ARight.Weight(LIndex).Count),
      'Hidden suffix changed weight ' + ThemisId(LIndex));
  end;
end;

procedure ExpectGraphFailure(const APath, AIdentity, ALabel: String;
  const AVerify: Boolean);
var
  LGraph: TThemisGraph;
begin
  try
    LGraph := TThemisGraph.Open(APath, AIdentity);
    try
      if AVerify then
      begin
        LGraph.Verify;
      end;
    finally
      LGraph.Free;
    end;
    Check(False, ALabel + ' graph opened');
  except
    on EReadError do
    begin
    end;
    on EFOpenError do
    begin
    end;
    on EInOutError do
    begin
    end;
  end;
end;

procedure CorruptLastByte(const ASource, ATarget: String);
var
  LData: RawByteString;
begin
  LData := ReadBytes(ASource);
  Check(Length(LData) > 0, 'Cannot corrupt empty graph');
  LData[Length(LData)] := AnsiChar(Byte(LData[Length(LData)]) xor $5A);
  WriteBytes(ATarget, LData);
end;

procedure CheckContinue(const AJudge: TThemis; const AGraph: TThemisGraph;
  const AMode: TThemisMode);
var
  LExpected: RawByteString;
  LPrompt: RawByteString;
  LReply: TReplyGraph;
begin
  LPrompt := Sequence(1000, 8);
  LExpected := Sequence(1008, CExtent);
  LReply := ContinueThemis(AJudge, AGraph, LPrompt, nil, CExtent, 42, AMode);
  Check(LReply.HasCandidate and (Length(LReply.Output) = CExtent) and
    (LReply.Output = LExpected), 'Continuous WFC changed the known continuation');
  Check((LReply.Rounds = CExtent) and (LReply.Reason = grBudget) and
    (LReply.Diagnostics.Budget = gbBytes), 'Continuous extent lost its byte budget');
  Check((Length(LReply.Nodes) = CExtent + 1) and
    LReply.Nodes[CExtent].Open, 'Continuous boundary was closed');
  if AMode in [tmRanked, tmCombined] then
  begin
    Check(LReply.Diagnostics.RankedPaths > 0, 'Ranked mode did not query Themis');
  end
  else
  begin
    Check(LReply.Diagnostics.RankedPaths = 0, 'Unranked mode queried Themis');
  end;
end;

type
  TDepthVote = class(TStopProviderBase, IStopBoundaryProvider)
  public
    Preferred: Integer;
    class function Family: String; override;
    function NeedsTopology: Boolean; override;
    procedure Evaluate(const AStep: TStopStep; const AParent: IStopState;
      out AChild: IStopState; out AVote: TStopVote); override;
  end;

class function TDepthVote.Family: String;
begin
  Result := 'depth-fixture';
end;

function TDepthVote.NeedsTopology: Boolean;
begin
  Result := False;
end;

procedure TDepthVote.Evaluate(const AStep: TStopStep; const AParent: IStopState;
  out AChild: IStopState; out AVote: TStopVote);
begin
  AChild := nil;
  AVote := Default(TStopVote);
  if AStep.Choice.Link.Value = '' then
  begin
    AVote.Confidence := 1.0;
    AVote.StopChance := Ord(AStep.Depth = Preferred);
  end;
end;

procedure CheckDepthVote(const AReader: TMuseReader;
  const AEngine: IMuseContextGenerator; const APrompt: RawByteString;
  const AOptions: TGenerationOptions; const ADepth: Integer);
var
  LPolicy: TStopPolicy;
  LProbe: TDepthVote;
  LReply: TReplyGraph;
  LTrace: TStopTrace;
begin
  LProbe := TDepthVote.Create;
  LProbe.Preferred := ADepth;
  LPolicy := Default(TStopPolicy);
  LPolicy.AllowSoftDirectives := True;
  LPolicy.SharedBoundaries := True;
  AddStopProvider(LPolicy, LProbe);
  LReply := AEngine.Generate(AReader, APrompt, nil, AOptions, LPolicy, LTrace);
  Check((Length(LReply.Output) = ADepth) and (LTrace.BoundariesFused > 0) and
    (Length(LTrace.Steps) = ADepth) and LTrace.Steps[ADepth - 1].Fused and
    (LTrace.Steps[ADepth - 1].Effective > 0.99) and
    (LReply.Reason = grBudget) and LReply.Nodes[ADepth].Open,
    'Boundary-only provider failed to select a different open WFC horizon');
end;

procedure CheckEngine(const ARoot, ASource, AHash: String; const AJudge: TThemis;
  const AGraph: TThemisGraph);
var
  LBase: String;
  LEngine: IMuseContextGenerator;
  LRejected: Boolean;
  LReader: TMemoryModelReader;
  LTrace: TStopTrace;
  LPrompt: RawByteString;
  LSnapshot: TContextSnapshot;
  LDiagnostic: TContextDiagnostic;
  LOptions: TGenerationOptions;
  LReply: TReplyGraph;
begin
  LBase := IncludeTrailingPathDelimiter(ARoot) + 'broad-a';
  AJudge.Save(LBase + '.profile');
  LearnThemisLinks(ASource, CCorpusBytes, AHash, LBase + '.links');
  SaveTrustGraph(LBase + '.trust', CreateTrustGraph('target', 'r1', nil));
  LRejected := False;
  try
    LEngine := TThemisEngine.Create(LBase, 'target', 'r2', LBase + '.trust');
  except
    on EArgumentException do
    begin
      LRejected := True;
    end;
  end;
  Check(LRejected, 'Engine accepted a trust graph from another revision');
  LEngine := TThemisEngine.Create(LBase, 'target', 'r1', LBase + '.trust');
  Check(LEngine.Matches('target', 'r1') and not LEngine.Matches('target', 'r2')
    and not LEngine.Matches('other', 'r1'), 'Engine revision scope');
  LOptions := DefaultGenerationOptions;
  LOptions.MaxRounds := 4;
  LOptions.MaxBytes := 12;
  LPrompt := Sequence(400, 32);
  LReader := TMemoryModelReader.Create('target', 'r1',
    Train([LPrompt + 'ABC', LPrompt + 'BCA'], 1, 2));
  try
    LReply := LEngine.Generate(LReader, LPrompt, nil, LOptions,
      DefaultGenerationPolicy(LReader, LOptions), LTrace);
    Check(LReply.HasCandidate and (Length(LReply.Output) <= 4) and
      (LReply.ModelId = 'target') and (LReply.Revision = 'r1') and
      (LReply.Reason = grBudget) and LReply.Nodes[High(LReply.Nodes)].Open,
      'Engine did not respect prompt budget and revision');
    Check((Length(LTrace.Steps) = Length(LReply.Output)) and
      (Length(LTrace.Steps[0].Votes) = 10) and (LTrace.TopologyPasses > 0) and
      (LTrace.Steps[0].Votes[0].Confidence > 0) and
      (LTrace.Steps[0].Effective = LReply.Nodes[0].StopChance),
      'Themis did not consult the pinned stopping ensemble');
    Check(StartContextWithGenerator(LReader, LPrompt, LOptions, LEngine,
      LSnapshot, LDiagnostic) and (LSnapshot.Graph.Output = LReply.Output),
      'Context missed the shared stopping path');
    CheckDepthVote(LReader, LEngine, LPrompt, LOptions, 1);
    CheckDepthVote(LReader, LEngine, LPrompt, LOptions, 3);
    LOptions.MaxBytes := 0;
    LReply := LEngine.Generate(LReader, LPrompt, nil, LOptions,
      DefaultGenerationPolicy(LReader, LOptions), LTrace);
    Check(not LReply.HasCandidate and (LReply.Output = '') and
      (LReply.Diagnostics.Budget = gbBytes), 'Engine lost zero budget');
  finally
    LReader.Free;
  end;
  LReply := ContinueThemis(AJudge, AGraph, Sequence(400, 32), nil,
    256, 42, tmRaw);
  Check(LReply.HasCandidate and (Length(LReply.Output) = 256) and
    (LReply.Reason = grBudget) and LReply.Nodes[256].Open,
    'Full 256-byte continuous WFC horizon');
  LReply := ContinueThemis(AJudge, AGraph, Sequence(400, 32), nil,
    ThemisMaxExtent - 17, 42, tmRaw);
  Check(LReply.HasCandidate and (Length(LReply.Output) = ThemisMaxExtent - 17) and
    (LReply.Reason = grBudget) and LReply.Nodes[ThemisMaxExtent - 17].Open,
    'Extended horizon failed to reserve later WFC states');
end;

procedure CheckBroad(const ARoot, AFirst: String; const AJudge: TThemis);
var
  LBadPage: String;
  LBefore: String;
  LGraphA: String;
  LGraph: TThemisGraph;
  LIdentity: String;
  LIndex: Integer;
  LRanker: IGraphRanker;
  LRejectedStats: TThemisStats;
  LScore: TRankScore;
  LStatsA: TThemisStats;
  LTruncated: String;
  LWeights: TThemisWeights;
begin
  LGraphA := IncludeTrailingPathDelimiter(ARoot) + 'broad-a.graph';
  LIdentity := AJudge.Identity;
  SetLength(LWeights, AJudge.Count);
  for LIndex := 0 to AJudge.Count - 1 do
  begin
    LWeights[LIndex] := AJudge.Weight(LIndex);
  end;
  LearnThemis(AFirst, CCorpusBytes, AJudge, 12, LGraphA, LStatsA);
  Check(AJudge.Frozen and (AJudge.Identity = LIdentity),
    'Broad learning mutated the frozen judge');
  Check((LStatsA.Observed = CCorpusBytes) and (LStatsA.Windows > 0) and
    (LStatsA.Reinforced > 0), 'Broad learning statistics are incomplete');
  for LIndex := 0 to AJudge.Count - 1 do
  begin
    Check((AJudge.Weight(LIndex).Weight = LWeights[LIndex].Weight) and
      (AJudge.Weight(LIndex).Center = LWeights[LIndex].Center) and
      (AJudge.Weight(LIndex).Count = LWeights[LIndex].Count),
      'Broad learning changed weight ' + ThemisId(LIndex));
  end;

  try
    LearnThemis(AFirst, CCorpusBytes, AJudge, 12, LGraphA, LRejectedStats);
    Check(False, 'Broad graph overwrite accepted');
  except
    on EArgumentException do
    begin
    end;
  end;

  LGraph := TThemisGraph.Open(LGraphA, AJudge.Identity);
  try
    Check((LGraph.Profile = AJudge.Identity) and
      (LGraph.SourceHash = LStatsA.SourceHash) and
      (LGraph.Total = CCorpusBytes), 'Broad graph metadata changed profile=' +
      IntToStr(Ord(LGraph.Profile = AJudge.Identity)) + ' source=' +
      IntToStr(Ord(LGraph.SourceHash = LStatsA.SourceHash)) + ' total=' +
      IntToStr(LGraph.Total) + ' graph-hash=' + LGraph.SourceHash +
      ' stats-hash=' + LStatsA.SourceHash);
    LBefore := ThemisHash(ReadBytes(LGraphA));
    LGraph.Verify;
    Check(ThemisHash(ReadBytes(LGraphA)) = LBefore,
      'Verification mutated the broad graph');
    CheckContinue(AJudge, LGraph, tmRaw);
    CheckContinue(AJudge, LGraph, tmReinforced);
    CheckContinue(AJudge, LGraph, tmRanked);
    CheckContinue(AJudge, LGraph, tmCombined);
    CheckEngine(ARoot, AFirst, LStatsA.SourceHash, AJudge, LGraph);
    Check(ContinueThemis(AJudge, LGraph, Sequence(1000, 8), nil,
      24, 42, tmCombined, True, 2.5).HasCandidate, 'Adaptive discounted continuation');
    try
      LGraph.Feed(#1, 32);
      Check(False, 'Disk graph accepted mutation');
    except
      on EArgumentException do
      begin
      end;
    end;
  finally
    LGraph.Free;
  end;

  ExpectGraphFailure(LGraphA, StringOfChar('0', 64), 'Wrong-identity', False);
  ExpectGraphFailure(IncludeTrailingPathDelimiter(ARoot) + 'missing.graph',
    AJudge.Identity, 'Missing', False);

  LTruncated := IncludeTrailingPathDelimiter(ARoot) + 'truncated.graph';
  WriteBytes(LTruncated, 'MUST');
  ExpectGraphFailure(LTruncated, AJudge.Identity, 'Truncated', False);

  LBadPage := IncludeTrailingPathDelimiter(ARoot) + 'bad-page.graph';
  CorruptLastByte(LGraphA, LBadPage);
  ExpectGraphFailure(LBadPage, AJudge.Identity, 'Damaged-page', True);

  LRanker := OpenThemisRanker(
    IncludeTrailingPathDelimiter(ARoot) + 'profile.themis', LGraphA,
    'synthetic-model', 'synthetic-revision');
  Check((LRanker.ModelId = 'synthetic-model') and
    (LRanker.Revision = 'synthetic-revision'), 'Argo ranker identity changed');
  LScore := LRanker.Evaluate(Sequence(1000, 8), nil,
    BytePath(Sequence(1008, 16)), False);
  Check(not IsNan(LScore.Reward) and not IsInfinite(LScore.Reward) and
    (Abs(LScore.Reward) <= 4.0000001), 'Argo ranker returned invalid reward');
end;

procedure CheckFollowerLimit;
var
  LGraph: TThemisGraph;
  LPath: TRankPath;
  LFrame: TThemisFrame;
begin
  LGraph := TThemisGraph.Create(12);
  try
    LGraph.Feed(#0#1#2#0#1#3#0#1#4#0#1#5#0#1#6, 32);
    Check(Length(LGraph.Choices(#0#1, False)) = 4, 'Follower cap');
    Check(LGraph.TrainingFollowerLoss = 1, 'Missing follower loss');
    LGraph.Verify;
    Check(LGraph.VerifiedHits + 1 = LGraph.ObservationCount,
      'Retained follower accounting');
    LPath := BytePath(Sequence(0, ThemisWindow + 1));
    AddRankEdge(LPath, 1, 2, 1, 2, True, 1);
    LFrame := LGraph.Frame('', nil, LPath, False);
    Check((LFrame.Path.Output = Copy(LPath.Output, 2, ThemisWindow)) and
      (LFrame.Path.Edges = ThemisWindow) and (LFrame.Path.CloudLinks = 0),
      'Whole-path topology leaked into a suffix');
  finally
    LGraph.Free;
  end;
end;

procedure Main;
var
  LFirst: String;
  LJudgeA: TThemis;
  LJudgeB: TThemis;
  LKnown: String;
  LProfile: String;
  LRoot: String;
  LSecond: String;
  LStatsA: TThemisStats;
  LStatsB: TThemisStats;
  LTick: QWord;
begin
  LTick := GetTickCount64;
  Check(ParamCount = 1, 'Supply a fresh test directory');
  LRoot := ParamStr(1);
  Check(ForceDirectories(LRoot), 'Could not create test directory');
  CheckHex;
  CheckFollowerLimit;
  WriteSources(LRoot, LFirst, LSecond);
  LKnown := IncludeTrailingPathDelimiter(LRoot) + 'preferences.tsv';
  WritePreferences(LKnown);

  LJudgeA := PretrainThemis(LFirst, CCalibrationBytes, 32, LKnown, LStatsA);
  try
    LJudgeB := PretrainThemis(LSecond, CCalibrationBytes, 32, LKnown, LStatsB);
    try
      Check((LStatsA.SourceHash = LStatsB.SourceHash) and
        (LStatsA.Observed = CCalibrationBytes) and
        (LStatsA.Known = 3) and (LStatsB.Known = 3) and
        (LStatsA.Trials = LStatsB.Trials) and
        (LStatsA.HeldTrials = LStatsB.HeldTrials),
        'Hidden suffix changed pretraining statistics');
      CompareJudges(LJudgeA, LJudgeB);
      WriteLn('pretrain-ms=', GetTickCount64 - LTick);
    finally
      LJudgeB.Free;
    end;
    LProfile := IncludeTrailingPathDelimiter(LRoot) + 'profile.themis';
    LJudgeA.Save(LProfile);
    try
      LJudgeA.Save(LProfile);
      Check(False, 'Profile overwrite accepted');
    except
      on EWriteError do
      begin
      end;
    end;
    CheckBroad(LRoot, LFirst, LJudgeA);
    WriteLn('total-ms=', GetTickCount64 - LTick);
  finally
    LJudgeA.Free;
  end;
end;

begin
  Main;
  WriteLn('PASS hidden suffix, pretraining, broad graph, WFC and Argo adapter');
end.
