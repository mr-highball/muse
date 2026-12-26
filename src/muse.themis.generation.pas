(*
Copyright (c) 2026 mr-highball
SPDX-License-Identifier: LicenseRef-Muse-NC-1.0
Muse - noncommercial research and use with attribution.
Commercial use requires written permission. See LICENSE and NOTICE.md.
*)
unit muse.themis.generation;

{$mode delphi}
{$H+}

interface

uses
  muse.model,
  muse.generation,
  muse.rank,
  muse.themis,
  muse.themis.graph,
  muse.themis.links,
  muse.themis.stopping;

const
  ThemisMaxExtent = MaximumGraphPathStates;

type
  TThemisMode = (tmRaw, tmReinforced, tmRanked, tmCombined);

{ Bind independently owned profile and disk reader to an existing Argo
  revision. The native generator and its stop providers retain all hard
  constraints. No graph or policy changes on the caller's reader. }
function OpenThemisRanker(const AProfile, AGraph, AModelId,
  ARevision: String): IGraphRanker;

{ Continuous data has no authored EOF at a sampled horizon. WFC resolves
  a segment for further use. The reply stays open at that boundary. }
function ContinueThemis(const AJudge: TThemis; const AGraph: TThemisGraph;
  const APrompt: RawByteString; const AHistory: TMuseSpans;
  const AExtent: Integer; const ASeed: Cardinal; const AMode: TThemisMode;
  const AAdaptive: Boolean = False; const AExposureWeight: Double = 1.0;
  const ALinks: TThemisLinks = nil; const AUseCues: Boolean = True;
  const ABacktracks: Integer = 64;
  const AStopping: TThemisStopping = nil): TReplyGraph;

implementation

uses
  Math,
  SysUtils,
  muse.internal.collapse,
  muse.themis.types;

type
  TThemisRanker = class(TInterfacedObject, IGraphRanker)
  private
    FModel: String;
    FRevision: String;
    FGraph: TThemisGraph;
    FJudge: TThemis;
    FLock: TRTLCriticalSection;
  public
    constructor Create(const AProfile, AGraph, AModelId, ARevision: String);
    destructor Destroy; override;
    function ModelId: String;
    function Revision: String;
    function Evaluate(const APrompt: RawByteString; const AHistory: TMuseSpans;
      const APath: TRankPath; const ATerminal: Boolean): TRankScore;
  end;

constructor TThemisRanker.Create(const AProfile, AGraph, AModelId, ARevision: String);
begin
  inherited Create;
  InitCriticalSection(FLock);
  FModel := AModelId;
  FRevision := ARevision;
  FJudge := TThemis.Load(AProfile);
  FGraph := TThemisGraph.Open(AGraph, FJudge.Identity);
end;

destructor TThemisRanker.Destroy;
begin
  FGraph.Free;
  FJudge.Free;
  DoneCriticalSection(FLock);
  inherited Destroy;
end;

function TThemisRanker.ModelId: String;
begin
  Result := FModel;
end;

function TThemisRanker.Revision: String;
begin
  Result := FRevision;
end;

function TThemisRanker.Evaluate(const APrompt: RawByteString;
  const AHistory: TMuseSpans; const APath: TRankPath;
  const ATerminal: Boolean): TRankScore;
var
  LFrame: TThemisFrame;
begin
  Result := Default(TRankScore);
  EnterCriticalSection(FLock);
  try
    LFrame := FGraph.Frame(APrompt, AHistory, APath, ATerminal);
    Result.Evidence := LFrame.Evidence;
    Result.Reward := FJudge.Judge(LFrame);
  finally
    LeaveCriticalSection(FLock);
  end;
end;

function OpenThemisRanker(const AProfile, AGraph, AModelId,
  ARevision: String): IGraphRanker;
begin
  Result := TThemisRanker.Create(AProfile, AGraph, AModelId, ARevision);
end;

function ContinueThemis(const AJudge: TThemis; const AGraph: TThemisGraph;
  const APrompt: RawByteString; const AHistory: TMuseSpans;
  const AExtent: Integer; const ASeed: Cardinal; const AMode: TThemisMode;
  const AAdaptive: Boolean; const AExposureWeight: Double;
  const ALinks: TThemisLinks; const AUseCues: Boolean;
  const ABacktracks: Integer; const AStopping: TThemisStopping): TReplyGraph;
const
  CMaximumWidth = 3;
type
  TBranch = record
    Bytes: RawByteString;
    Parent: Integer;
    Score: Double;
    LogSupport: Double;
    Exposure: Double;
    Echo: Double;
    StopChance: Double;
    Judgment: Double;
    Choice: TThemisChoice;
  end;
var
  LBranches: array of TBranch;
  LStates: TPathStates;
  LProposals: array[0..ThemisShortlist * CMaximumWidth - 1] of TBranch;
  LWidth: Integer;
  LSpan: Integer;
  LPenalty: Double;
  LShort: Integer;
  LInitialLinkReads: Int64;
  LStart: Integer;
  LCount: Integer;
  LDepth: Integer;
  LParent: Integer;
  LLive: Integer;
  LNext: Integer;
  LChoice: TThemisChoice;
  LChoices: TThemisChoices;
  LProposal: TBranch;
  LPrefix: RawByteString;
  LIndex: Integer;
  LOther: Integer;
  LLeaf: Integer;
  LState: TCollapseState;
  LInitialReads: Int64;
  LUseJudge: Boolean;
  LReinforced: Boolean;
  LBest: Double;
  LUtility: Double;
  LBestUtility: Double;
  LStopMass: Double;
  LLayerMass: Double;
  LPreferredCount: Integer;
  LPreferredStart: Integer;

  function Domain(const AContext: RawByteString): TThemisChoices;
  begin
    Result := AGraph.Choices(AContext, LReinforced);
    if ALinks <> nil then
    begin
      Result := ALinks.Choices(AContext, Result, AUseCues);
    end;
  end;

begin
  if IsNan(AExposureWeight) or (AExposureWeight < 0) or (AExposureWeight > 12) then
  begin
    raise EArgumentException.Create('Expected a finite exposure discount between 0 and 12');
  end;
  if not Assigned(AJudge) or not AJudge.Frozen or (AGraph = nil) or
    (AGraph.Profile <> AJudge.Identity) or (AExtent < 1) or
    (AExtent > ThemisMaxExtent) or (ABacktracks < 0) then
  begin
    raise EArgumentException.CreateFmt(
      'Expected matching Themis graph and an extent of 1..%d bytes',
      [ThemisMaxExtent]);
  end;
  Result := Default(TReplyGraph);
  Result.ModelId := AGraph.SourceHash;
  Result.Revision := AGraph.Profile;
  Result.Reason := grNoEvidence;
  Result.Unresolved := 1;
  LInitialReads := AGraph.PageReads;
  LUseJudge := AMode in [tmRanked, tmCombined];
  LReinforced := AMode in [tmReinforced, tmCombined];
  { Keep the existing short-horizon beam. Above half the solver capacity
    reserve a path through every remaining layer, spending spare states
    on alternatives near the input where they affect the longest suffix. }
  LWidth := Min(CMaximumWidth, Max(2, MaximumPathStates div AExtent));
  LInitialLinkReads := 0;
  if ALinks <> nil then
  begin
    LInitialLinkReads := ALinks.Reads;
  end;
  SetLength(LBranches, Min(MaximumPathStates, AExtent * LWidth));
  SetLength(LStates, Length(LBranches));
  if AStopping <> nil then
  begin
    AStopping.Start(APrompt, AHistory, Length(LBranches), Result);
  end;
  for LIndex := 0 to High(LProposals) do
  begin
    LProposals[LIndex] := Default(TBranch);
  end;
  LBestUtility := NegInfinity;
  LPreferredCount := 0;
  LPreferredStart := 0;
  LStart := -1;
  LCount := 0;
  for LDepth := 0 to AExtent - 1 do
  begin
    LLive := 0;
    for LParent := LStart to LCount - 1 do
    begin
      LPrefix := '';
      if LParent >= 0 then
      begin
        LPrefix := LBranches[LParent].Bytes;
      end;
      LChoices := Domain(APrompt + LPrefix);
      for LChoice in LChoices do
      begin
        LProposal := Default(TBranch);
        LProposal.Parent := LParent;
        LProposal.Bytes := LPrefix + AnsiChar(LChoice.Value);
        LProposal.Choice := LChoice;
        LProposal.LogSupport := Ln(LChoice.Probability);
        LProposal.Exposure := LChoice.Exposure;
        if LParent >= 0 then
        begin
          LProposal.Exposure := LProposal.Exposure + LBranches[LParent].Exposure;
          LProposal.LogSupport := LProposal.LogSupport + LBranches[LParent].LogSupport;
          LProposal.Echo := LBranches[LParent].Echo;
        end;
        { Long horizons keep per-byte propagation but refresh the
          expensive joint vote in groups. All siblings inherit exactly
          the same previous reward between assessments. }
        if LUseJudge and (ALinks <> nil) and (LDepth >= 48) and
          ((LDepth + 1) mod 6 <> 0) and (LDepth + 1 < AExtent) then
        begin
          LProposal.Judgment := LBranches[LParent].Judgment;
        end
        else if LUseJudge then
        begin
          LProposal.Judgment := AJudge.Judge(AGraph.Frame(APrompt, AHistory,
            BytePath(LProposal.Bytes), False));
          Inc(Result.Diagnostics.RankedPaths);
        end;
        { No summing the same quality reward at every byte. Beam entries
          compete at equal lengths. The same soft discount for entering a
          very common context is applied in every arm, including raw. }
        if (ALinks <> nil) and (LDepth >= 6) then
        begin
          { Discount repeated internal spans gradually. A witnessed run
            can still outweigh the cost. No byte class is special. }
          LSpan := Min(12, LDepth);
          LPenalty := 0;
          for LShort := 6 to LSpan do
          begin
            if Pos(Copy(LProposal.Bytes, LDepth + 2 - LShort, LShort), LPrefix) = 0 then
            begin
              Break;
            end;
            LPenalty := LPenalty + 0.18;
          end;
          LProposal.Echo := LProposal.Echo + LPenalty;
        end;
        LProposal.Score := (LProposal.LogSupport - AExposureWeight * LProposal.Exposure -
          LProposal.Echo) /
          Sqrt(LDepth + 1.0) +
          LProposal.Judgment;
        if (AStopping <> nil) and (LParent >= 0) then
        begin
          { The incoming edge inherits its parent's continuation share
            exactly once. The judge still compares the competing paths. }
          LProposal.Score := LProposal.Score +
            Ln(2.0 * (1.0 - LBranches[LParent].StopChance));
        end;
        LNext := LLive;
        while (LNext > 0) and (LProposals[LNext - 1].Score < LProposal.Score) do
        begin
          LProposals[LNext] := LProposals[LNext - 1];
          Dec(LNext);
        end;
        LProposals[LNext] := LProposal;
        Inc(LLive);
      end;
    end;
    if LLive = 0 then
    begin
      Break;
    end;
    Result.Rounds := LDepth + 1;
    LOther := LStart;
    LStart := LCount;
    LStopMass := 0;
    LLayerMass := 0;
    LBest := LProposals[0].Score;
    for LIndex := 0 to Min(Min(LWidth, LLive),
      Length(LBranches) - LCount - (AExtent - LDepth - 1)) - 1 do
    begin
      LBranches[LCount] := LProposals[LIndex];
      LParent := LBranches[LCount].Parent;
      LStates[LCount].Parent := LParent;
      LStates[LCount].Layer := LDepth;
      LStates[LCount].Source := LParent + 2;
      LStates[LCount].Target := LCount + 2;
      LStates[LCount].FollowsValue := LParent >= 0;
      LStates[LCount].Weight := Exp(Max(-12.0, LBranches[LCount].Score - LBest));
      if AStopping <> nil then
      begin
        LBranches[LCount].StopChance := AStopping.Advance(LParent, LCount,
          LBranches[LCount].Bytes, LBranches[LCount].Choice.Probability, Result);
        LLayerMass := LLayerMass + LStates[LCount].Weight;
        LStopMass := LStopMass + LStates[LCount].Weight * LBranches[LCount].StopChance;
      end;
      Inc(LCount);
    end;
    if AStopping <> nil then
    begin
      AStopping.ReleaseLayer(LOther, LStart - 1);
    end;
    { Optional receding horizon. The value of returning n supported bytes
      is discounted by path uncertainty and adjusted by the frozen judge.
      Compare every reachable depth, retaining all competitors there.
      This chooses a useful span and never claims an observed end. }
    LUtility := Ln(Result.Rounds) + LProposals[0].LogSupport / Sqrt(Result.Rounds);
    if ALinks <> nil then
    begin
      { The expanded distribution retains substantially more alternatives.
        Score the horizon separately from the relative branch weights. }
      LUtility := Ln(Result.Rounds) + (0.36 * LProposals[0].LogSupport -
        LProposals[0].Echo) / Sqrt(Result.Rounds);
    end;
    if LUseJudge then
    begin
      { Positive margins indicate support. Diminishing returns prevent
        high margins on tiny prefixes from overwhelming a longer answer. }
      LUtility := LUtility - Ln(1.0 + Exp(-LProposals[0].Judgment));
    end;
    if AStopping <> nil then
    begin
      { The open-length utility is the Themis prior. The expected stop
        share of this WFC frontier changes which length competes. Equal
        stop and continue support leaves the original utility unchanged. }
      LUtility := LUtility + Ln(2.0 * LStopMass / LLayerMass);
    end;
    if LUtility > LBestUtility then
    begin
      LBestUtility := LUtility;
      LPreferredCount := LCount;
      LPreferredStart := LStart;
    end;
  end;
  if AAdaptive and (LPreferredCount > 0) then
  begin
    LCount := LPreferredCount;
    LStart := LPreferredStart;
    Result.Rounds := LStates[LStart].Layer + 1;
  end;
  if LCount = 0 then
  begin
    Inc(Result.Reads, AGraph.PageReads - LInitialReads);
    Exit;
  end;
  SetLength(LStates, LCount);
  for LIndex := LStart to LCount - 1 do
  begin
    LStates[LIndex].Terminal := True;
    if AStopping <> nil then
    begin
      LStates[LIndex].Weight := LStates[LIndex].Weight * LBranches[LIndex].StopChance;
    end;
  end;
  LState := CollapsePaths(LStates, ASeed, ABacktracks, LLeaf);
  if LState <> csResolved then
  begin
    Inc(Result.Reads, AGraph.PageReads - LInitialReads);
    Result.Reason := grContradiction;
    if LState = csLimit then
    begin
      Result.Reason := grBudget;
      Result.Diagnostics.Budget := gbBacktracks;
    end;
    Exit;
  end;
  Result.HasCandidate := True;
  Result.Output := LBranches[LLeaf].Bytes;
  if AStopping <> nil then
  begin
    AStopping.SelectPath(LLeaf, Result.Rounds);
  end;
  Result.Diagnostics.RankReward := LBranches[LLeaf].Judgment;
  if Result.Rounds = AExtent then
  begin
    Result.Reason := grBudget;
    Result.Diagnostics.Budget := gbBytes;
  end
  else if AAdaptive then
  begin
    Result.Reason := grBudget;
    Result.Diagnostics.Budget := gbExtent;
  end;
  SetLength(Result.Nodes, Result.Rounds + 1);
  Result.Nodes[Result.Rounds].Open := True;
  Result.Nodes[Result.Rounds].Parent := Result.Rounds - 1;
  for LIndex := Result.Rounds - 1 downto 0 do
  begin
    Result.Nodes[LIndex].Value := AnsiChar(LBranches[LLeaf].Choice.Value);
    Result.Nodes[LIndex].Parent := LIndex - 1;
    Result.Nodes[LIndex].Source := LStates[LLeaf].Source;
    Result.Nodes[LIndex].Target := LStates[LLeaf].Target;
    Result.Nodes[LIndex].Strength := LBranches[LLeaf].Choice.Probability;
    Result.Nodes[LIndex].StopChance := LBranches[LLeaf].StopChance;
    LPrefix := APrompt + Copy(Result.Output, 1, LIndex);
    Result.Nodes[LIndex].Cue := Copy(LPrefix,
      Length(LPrefix) - LBranches[LLeaf].Choice.Depth + 1, LBranches[LLeaf].Choice.Depth);
    LChoices := Domain(LPrefix);
    SetLength(Result.Nodes[LIndex].Domain, Length(LChoices));
    for LOther := 0 to High(LChoices) do
    begin
      Result.Nodes[LIndex].Domain[LOther] := AnsiChar(LChoices[LOther].Value);
    end;
    LLeaf := LStates[LLeaf].Parent;
  end;
  Inc(Result.Reads, AGraph.PageReads - LInitialReads);
  if ALinks <> nil then
  begin
    Inc(Result.Reads, ALinks.Reads - LInitialLinkReads);
  end;
end;

end.
