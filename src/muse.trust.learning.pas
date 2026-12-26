(*
Copyright (c) 2026 mr-highball
SPDX-License-Identifier: LicenseRef-Muse-NC-1.0
Muse - noncommercial research and use with attribution.
Commercial use requires written permission. See LICENSE and NOTICE.md.
*)
unit muse.trust.learning;

{$mode delphi}
{$H+}
{$modeswitch advancedrecords}

interface

uses
  muse.model,
  muse.generation,
  muse.termination,
  muse.trust;

const
  MaximumPendingPredictions = 64;

type
  { A receipt identifies one blind prediction. Only the owner holds the
    original selected path and votes. Editing a returned copy cannot label
    a different prediction or cause a second reward. }
  TTrustPrediction = record
  private
    FOwner: IInterface;
    FId: QWord;
  public
    Output: RawByteString;
    HasCandidate: Boolean;
    Reason: TGenerationReason;
    property Id: QWord read FId;
  end;

  TTrustLearner = class
  private type
    TPending = record
      Id: QWord;
      Names: array of String;
      BoundaryProviders: array of Boolean;
      Reply: TReplyGraph;
      Trace: TStopTrace;
      Mode: TStopMode;
      SharedBoundaries: Boolean;
    end;
    TAccumulator = class
    private
      FEdges: TTrustEdges;
      FSlots: array of Integer;
      FCount: Integer;
      function Locate(const AKey: TTrustEdge): Integer;
      procedure Grow;
    public
      procedure Add(const AEdge: TTrustEdge);
      procedure Merge(const AOther: TAccumulator);
    end;
  private
    FReader: TMuseReader;
    FOwner: IInterface;
    FNextId: QWord;
    FPending: array of TPending;
    FData: TAccumulator;
    FFrames: Int64;
    FDecisions: Int64;
    FGaps: Int64;
    FSkipped: Int64;
    FBudgetSkipped: Int64;
    function PendingIndex(const APrediction: TTrustPrediction): Integer;
    procedure RemovePending(const AIndex: Integer);
  public
    constructor Create(const AReader: TMuseReader; const APrior: ITrustGraph = nil);
    destructor Destroy; override;
    function Predict(const APrompt: RawByteString; const AHistory: TMuseSpans;
      const AOptions: TGenerationOptions; const APolicy: TStopPolicy): TTrustPrediction;
    procedure Feedback(const APrediction: TTrustPrediction;
      const AExpected: RawByteString; const AIsEnd: Boolean = True);
    procedure Discard(const APrediction: TTrustPrediction);
    procedure LearnWindow(const APrompt, AExpected: RawByteString; const AHistory: TMuseSpans;
      const AOptions: TGenerationOptions; const APolicy: TStopPolicy; const AIsEnd: Boolean);
    procedure LearnFrame(const APrompt, AExpected: RawByteString; const AHistory: TMuseSpans;
      const AOptions: TGenerationOptions; const APolicy: TStopPolicy);
    function Snapshot: ITrustGraph;
    property Frames: Int64 read FFrames;
    property Decisions: Int64 read FDecisions;
    property Gaps: Int64 read FGaps;
    property Skipped: Int64 read FSkipped;
    property BudgetSkipped: Int64 read FBudgetSkipped;
  end;

implementation

uses
  SysUtils,
  Math;

{ Inspired by mr-highball's WTF model manager and its feedback receipts:
  https://github.com/mr-highball/wtf
  Here the driver scores each provider's probability after revealing the
  withheld bytes. No label is available to a provider while WFC predicts. }

function TTrustLearner.TAccumulator.Locate(const AKey: TTrustEdge): Integer;
var
  LHash: QWord;
  LIndex: Integer;
begin
  LHash := (QWord(AKey.Id) * 31 + Ord(AKey.Kind)) and $FFFFFFFF;
  for LIndex := 1 to Length(AKey.Provider) do
  begin
    LHash := (LHash * 16777619 xor Byte(AKey.Provider[LIndex])) and $FFFFFFFF;
  end;
  Result := Integer(LHash and QWord(High(FSlots)));
  while FSlots[Result] <> 0 do
  begin
    if CompareTrustEdges(FEdges[FSlots[Result] - 1], AKey) = 0 then
    begin
      Exit;
    end;
    Result := (Result + 1) and High(FSlots);
  end;
end;

procedure TTrustLearner.TAccumulator.Grow;
var
  LIndex: Integer;
  LSize: Integer;
begin
  if FCount >= MaximumTrustEdges then
  begin
    raise ERangeError.Create('Provider trust graph capacity reached');
  end;
  LSize := Max(16, FCount * 2);
  SetLength(FEdges, LSize);
  SetLength(FSlots, LSize * 2);
  FillChar(FSlots[0], Length(FSlots) * SizeOf(Integer), 0);
  for LIndex := 0 to FCount - 1 do
  begin
    FSlots[Locate(FEdges[LIndex])] := LIndex + 1;
  end;
end;

procedure TTrustLearner.TAccumulator.Add(const AEdge: TTrustEdge);
var
  LIndex: Integer;
  LSlot: Integer;
begin
  if not ValidTrustEdge(AEdge) then
  begin
    raise EArgumentException.Create('Invalid provider feedback');
  end;
  if Length(FSlots) = 0 then
  begin
    Grow;
  end;
  LSlot := Locate(AEdge);
  LIndex := FSlots[LSlot] - 1;
  if LIndex < 0 then
  begin
    if FCount = Length(FEdges) then
    begin
      Grow;
      LSlot := Locate(AEdge);
    end;
    FEdges[FCount] := AEdge;
    Inc(FCount);
    FSlots[LSlot] := FCount;
    Exit;
  end;
  if FEdges[LIndex].Trials > MaximumTrustTrials - AEdge.Trials then
  begin
    raise ERangeError.Create('Provider trust trial capacity reached');
  end;
  Inc(FEdges[LIndex].Trials, AEdge.Trials);
  Inc(FEdges[LIndex].Loss, AEdge.Loss);
  if AEdge.MinSpan < FEdges[LIndex].MinSpan then
  begin
    FEdges[LIndex].MinSpan := AEdge.MinSpan;
  end;
end;

procedure TTrustLearner.TAccumulator.Merge(const AOther: TAccumulator);
var
  LIndex: Integer;
  LExisting: Integer;
  LNew: Integer;
begin
  { Check all bounds first. An overflowing frame must not partly update
    the graph or consume its receipt. }
  LNew := 0;
  for LIndex := 0 to AOther.FCount - 1 do
  begin
    LExisting := -1;
    if FCount > 0 then
    begin
      LExisting := FSlots[Locate(AOther.FEdges[LIndex])] - 1;
    end;
    if LExisting < 0 then
    begin
      Inc(LNew);
    end
    else if FEdges[LExisting].Trials > MaximumTrustTrials - AOther.FEdges[LIndex].Trials then
    begin
      raise ERangeError.Create('Provider trust trial capacity reached');
    end;
  end;
  if LNew > MaximumTrustEdges - FCount then
  begin
    raise ERangeError.Create('Provider trust graph capacity reached');
  end;
  for LIndex := 0 to AOther.FCount - 1 do
  begin
    Add(AOther.FEdges[LIndex]);
  end;
end;

constructor TTrustLearner.Create(const AReader: TMuseReader; const APrior: ITrustGraph);
var
  LIndex: Integer;
begin
  inherited Create;
  if AReader = nil then
  begin
    raise EArgumentException.Create('A pinned model is required for feedback');
  end;
  CheckTrustRevision(APrior, AReader.ModelId, AReader.Revision);
  FReader := AReader;
  FOwner := TInterfacedObject.Create;
  FData := TAccumulator.Create;
  if APrior <> nil then
  begin
    for LIndex := 0 to APrior.EdgeCount - 1 do
    begin
      FData.Add(APrior.EdgeAt(LIndex));
    end;
  end;
end;

destructor TTrustLearner.Destroy;
begin
  FData.Free;
  inherited Destroy;
end;

function TTrustLearner.Predict(const APrompt: RawByteString; const AHistory: TMuseSpans;
  const AOptions: TGenerationOptions; const APolicy: TStopPolicy): TTrustPrediction;
var
  LPolicy: TStopPolicy;
  LPending: TPending;
  LIndex: Integer;
begin
  if Length(FPending) >= MaximumPendingPredictions then
  begin
    raise ERangeError.Create('Feedback or discard required before another prediction');
  end;
  CheckTrustProviders(APolicy);
  LPolicy := APolicy;
  LPolicy.CaptureRegions := True;
  LPending := Default(TPending);
  LPending.Mode := LPolicy.Mode;
  LPending.SharedBoundaries := LPolicy.SharedBoundaries and
    LPolicy.AllowSoftDirectives;
  SetLength(LPending.Names, LPolicy.Count);
  SetLength(LPending.BoundaryProviders, LPolicy.Count);
  for LIndex := 0 to LPolicy.Count - 1 do
  begin
    LPending.Names[LIndex] := LPolicy.ProviderName(LIndex);
    LPending.BoundaryProviders[LIndex] := LPolicy.IsBoundaryProvider(LIndex);
  end;
  LPending.Reply := GenerateWithStopping(FReader, APrompt, AHistory, AOptions,
    LPolicy, LPending.Trace);
  Inc(FNextId);
  LPending.Id := FNextId;
  SetLength(FPending, Length(FPending) + 1);
  FPending[High(FPending)] := LPending;
  Result := Default(TTrustPrediction);
  Result.FOwner := FOwner;
  Result.FId := LPending.Id;
  Result.Output := LPending.Reply.Output;
  Result.HasCandidate := LPending.Reply.HasCandidate;
  Result.Reason := LPending.Reply.Reason;
end;

function TTrustLearner.PendingIndex(const APrediction: TTrustPrediction): Integer;
var
  LIndex: Integer;
begin
  if APrediction.FOwner = FOwner then
  begin
    for LIndex := 0 to High(FPending) do
    begin
      if FPending[LIndex].Id = APrediction.Id then
      begin
        Exit(LIndex);
      end;
    end;
  end;
  raise EArgumentException.Create('Unknown, foreign or consumed feedback receipt');
end;

procedure TTrustLearner.RemovePending(const AIndex: Integer);
begin
  if AIndex <> High(FPending) then
  begin
    FPending[AIndex] := FPending[High(FPending)];
  end;
  SetLength(FPending, High(FPending));
end;

procedure TTrustLearner.Discard(const APrediction: TTrustPrediction);
begin
  RemovePending(PendingIndex(APrediction));
end;

procedure TTrustLearner.Feedback(const APrediction: TTrustPrediction;
  const AExpected: RawByteString; const AIsEnd: Boolean);
var
  LIndex: Integer;
  LPast: TPending;
  LStep: TStopDecision;
  LBoundary: TStopDecision;
  LRegions: TTrustRegions;
  LSpan: RawByteString;
  LDepth: Integer;
  LOffset: Integer;
  LProvider: Integer;
  LVote: TStopVote;
  LStop: Boolean;
  LCorrect: Boolean;
  LObserved: Boolean;
  LExplicitEnd: Boolean;
  LCanScoreStep: Boolean;
  LError: Double;
  LDelta: TAccumulator;
  LDecisions: Integer;
  LGaps: Integer;
  LBudgetSkipped: Int64;

  function HasHardDirectiveOrOverride(const AStep: TStopDecision): Boolean;
  var
    LVoteIndex: Integer;
    LStepVote: TStopVote;
  begin
    if AStep.Effective <> AStep.Learned then
    begin
      Exit(True);
    end;
    for LVoteIndex := 0 to High(AStep.Votes) do
    begin
      LStepVote := AStep.Votes[LVoteIndex];
      if (LStepVote.Confidence > 0) and
        (LStepVote.Directive in [sdRequireStop, sdForbidStop]) then
      begin
        Exit(True);
      end;
    end;
    Result := False;
  end;

  procedure ObserveEdge(const AProvider: String; const ALoss: Int64);
  var
    LEdge: TTrustEdge;
    LRegion: TTrustRegion;
  begin
    LEdge := Default(TTrustEdge);
    LEdge.Provider := AProvider;
    LEdge.Trials := 1;
    LEdge.Loss := ALoss;
    for LRegion in LRegions do
    begin
      LEdge.Kind := LRegion.Kind;
      LEdge.Id := LRegion.Id;
      LEdge.MinSpan := LRegion.Span;
      LDelta.Add(LEdge);
    end;
  end;

  procedure Observe(const AProvider: String; const ALoss: Int64;
    const AStop, AClassBalanced: Boolean);
  var
    LClass: String;
  begin
    ObserveEdge(AProvider, ALoss);
    LClass := TrustClassProvider(AProvider, AStop);
    if AClassBalanced and (LClass <> '') then
    begin
      ObserveEdge(LClass, ALoss);
    end;
  end;

begin
  LIndex := PendingIndex(APrediction);
  LPast := FPending[LIndex];
  LOffset := 0;
  LDecisions := 0;
  LGaps := 0;
  LBudgetSkipped := 0;
  LDelta := TAccumulator.Create;
  try
    if (Length(LPast.Trace.Steps) = 0) and (LPast.Reply.Reason = grBudget) and
      (LPast.Reply.Diagnostics.Budget in [gbLookup, gbExtent]) then
    begin
      Inc(LBudgetSkipped);
    end;
    { At most one observation per configuration and byte offset. A root
      probe precedes the first byte. The transition and the next prefix
      probe refer to the same boundary, even when the path ends in ''. }
    for LDepth := -1 to High(LPast.Trace.Steps) do
    begin
      LStep := Default(TStopDecision);
      if LDepth >= 0 then
      begin
        LStep := LPast.Trace.Steps[LDepth];
        LSpan := LPast.Reply.Nodes[LDepth].Value;
        if LSpan = '' then
        begin
          Break;
        end;
        { A wrong byte gives no trustworthy label for an ending on that
          divergent path. A truncated lookahead is never an EOF label. }
        if (Length(LSpan) > Length(AExpected) - LOffset) or
          (Copy(AExpected, LOffset + 1, Length(LSpan)) <> LSpan) then
        begin
          Break;
        end;
        Inc(LOffset, Length(LSpan));
      end;
      if (LOffset = Length(AExpected)) and not AIsEnd then
      begin
        Break;
      end;
      LBoundary := Default(TStopDecision);
      LExplicitEnd := (LDepth + 1 < Length(LPast.Trace.Steps)) and
        (LPast.Reply.Nodes[LDepth + 1].Value = '');
      if LExplicitEnd then
      begin
        LBoundary := LPast.Trace.Steps[LDepth + 1];
      end
      else if LDepth + 1 < Length(LPast.Trace.Boundaries) then
      begin
        LBoundary := LPast.Trace.Boundaries[LDepth + 1];
      end;
      if LStep.BudgetVoid or LBoundary.BudgetVoid then
      begin
        Inc(LBudgetSkipped);
        Continue;
      end;
      { A matching emitted transition carries a real prediction even if
        the pinned Argo link had only one legal outcome. The same provider
        also serves open Themis paths. Learn its calibration without changing
        that link or granting credit for a synthetic empty transition. }
      LCanScoreStep := (LDepth >= 0) and (LPast.SharedBoundaries or
        (LPast.Mode <> smSupported) or
        ((LStep.Learned <> 0) and (LStep.Learned <> 1)) or
        HasHardDirectiveOrOverride(LStep));
      LStop := LOffset = Length(AExpected);
      LCorrect := False;
      LObserved := False;
      LRegions := nil;
      for LProvider := 0 to High(LPast.Names) do
      begin
        { A synthetic empty probe has a placeholder probability of one.
          Only actual boundary providers may earn credit on that probe.
          Prefer the observed prefix over a stripped transition vote. }
        if LStep.Fused and LCanScoreStep and
          (LProvider < Length(LStep.Votes)) and
          (LStep.Votes[LProvider].Confidence > 0) then
        begin
          { Shared-boundary generation already replaced the transition vote
            with the applicable boundary vote. Score that one decision once. }
          LVote := LStep.Votes[LProvider];
          LRegions := LStep.Regions;
          if LPast.BoundaryProviders[LProvider] and
            (LProvider < Length(LBoundary.Votes)) and
            (LBoundary.Votes[LProvider].Directive = sdSoft) and
            (LBoundary.Votes[LProvider].Confidence > 0) then
          begin
            LRegions := LBoundary.Regions;
          end;
        end
        else if (LProvider < Length(LBoundary.Votes)) and
          (LPast.BoundaryProviders[LProvider] or
          (LExplicitEnd and not LCanScoreStep)) and
          (LBoundary.Votes[LProvider].Confidence > 0) then
        begin
          LVote := LBoundary.Votes[LProvider];
          LRegions := LBoundary.Regions;
        end
        else if LCanScoreStep then
        begin
          LVote := LStep.Votes[LProvider];
          LRegions := LStep.Regions;
        end
        else
        begin
          Continue;
        end;
        if (LVote.Confidence <= 0) or
          (LVote.Directive in [sdVoidNoEvidence, sdVoidBudget, sdConflict]) then
        begin
          Continue;
        end;
        LObserved := True;
        LError := LVote.StopChance - Ord(LStop);
        Observe(LPast.Names[LProvider],
          Round(Sqr(LError) * TrustLossScale), LStop,
          LPast.SharedBoundaries);
        if (LStop and (LVote.StopChance > 0.5)) or
          (not LStop and (LVote.StopChance < 0.5)) then
        begin
          LCorrect := True;
        end;
      end;
      if LObserved then
      begin
        Inc(LDecisions);
        if not LCorrect then
        begin
          Inc(LGaps);
        end;
        if Length(LBoundary.Regions) > 0 then
        begin
          LRegions := LBoundary.Regions;
        end
        else
        begin
          LRegions := LStep.Regions;
        end;
        ObserveEdge(TrustCoverage,
          Int64(Ord(not LCorrect)) * TrustLossScale);
      end;
    end;
    FData.Merge(LDelta);
  finally
    LDelta.Free;
  end;
  Inc(FFrames);
  Inc(FDecisions, LDecisions);
  Inc(FGaps, LGaps);
  Inc(FBudgetSkipped, LBudgetSkipped);
  if LDecisions = 0 then
  begin
    Inc(FSkipped);
  end;
  RemovePending(LIndex);
end;

procedure TTrustLearner.LearnWindow(const APrompt, AExpected: RawByteString;
  const AHistory: TMuseSpans; const AOptions: TGenerationOptions;
  const APolicy: TStopPolicy; const AIsEnd: Boolean);
var
  LReceipt: TTrustPrediction;
begin
  LReceipt := Predict(APrompt, AHistory, AOptions, APolicy);
  try
    Feedback(LReceipt, AExpected, AIsEnd);
  except
    Discard(LReceipt);
    raise;
  end;
end;

procedure TTrustLearner.LearnFrame(const APrompt, AExpected: RawByteString;
  const AHistory: TMuseSpans; const AOptions: TGenerationOptions;
  const APolicy: TStopPolicy);
begin
  LearnWindow(APrompt, AExpected, AHistory, AOptions, APolicy, True);
end;

function TTrustLearner.Snapshot: ITrustGraph;
begin
  Result := CreateTrustGraph(FReader.ModelId, FReader.Revision,
    Copy(FData.FEdges, 0, FData.FCount));
end;

end.
