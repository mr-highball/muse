(*
Copyright (c) 2026 mr-highball
SPDX-License-Identifier: LicenseRef-Muse-NC-1.0
Muse - noncommercial research and use with attribution.
Commercial use requires written permission. See LICENSE and NOTICE.md.
*)
program MuseHistoryStop;

{$mode delphi}
{$H+}

uses
  {$IFDEF UNIX}
  cthreads,
  {$ENDIF}
  Classes,
  Math,
  SysUtils,
  argo.store,
  muse.bia,
  muse.checks,
  muse.clouds,
  muse.evaluation,
  muse.generation,
  muse.learning,
  muse.lookup,
  muse.model,
  muse.termination,
  muse.training;

type
  TCompareMode = (cmIslands, cmHints, cmScoring, cmWfc, cmWfcSpatial);

  TModeMetrics = record
    Whole: Integer;
    BriefWhole: Integer;
    DetailWhole: Integer;
    EarlyDetail: Integer;
    OverrunBrief: Integer;
    MatchedBytes: Integer;
    IslandBytes: Int64;
    CloudBytes: Int64;
  end;

const
  CModeNames: array[TCompareMode] of String = (
    'islands-only',
    'cloud-hints',
    'cloud-scoring',
    'cloud-wfc',
    'cloud-wfc-spatial'
  );
  CPrompts: array[0..5] of RawByteString = (
    'Q1:', 'Q2:', 'Q3:', 'Q4:', 'Q5:', 'Q6:'
  );
  CShortStops: array[0..5] of RawByteString = (
    '.', '!', '?', ';', '_', '~'
  );
  CLongReplies: array[0..5] of RawByteString = (
    'alpha.', 'bravo!', 'cedar?', 'delta;', 'ember_', 'frost~'
  );

function MakeModeOptions(const AMode: TCompareMode): TGenerationOptions;
begin
  Result := DefaultGenerationOptions;
  Result.Seed := 42;
  Result.Lookup.Islands := 128;
  Result.MaxBytes := 32;
  Result.MaxRounds := 32;
  case AMode of
    cmIslands:
      Result.CloudLookup := Default(TCloudLookupLimits);
    cmHints:
    begin
      Result.CloudLookup := DefaultCloudLookupLimits;
      Result.CloudLookup.UseScoring := False;
      Result.CloudLookup.UseInCollapse := False;
    end;
    cmScoring:
    begin
      Result.CloudLookup := DefaultCloudLookupLimits;
      Result.CloudLookup.UseScoring := True;
      Result.CloudLookup.UseInCollapse := False;
    end;
    cmWfc:
    begin
      Result.CloudLookup := DefaultCloudLookupLimits;
      Result.CloudLookup.UseScoring := True;
      Result.CloudLookup.UseInCollapse := True;
    end;
    cmWfcSpatial:
    begin
      Result.CloudLookup := DefaultCloudLookupLimits;
      Result.CloudLookup.UseScoring := True;
      Result.CloudLookup.UseInCollapse := True;
      Result.CloudLookup.UseSpatialBias := True;
    end;
  end;
end;

procedure AddSource(var ASources: array of TLearningSource; var AIndex: Integer;
  const AId: String; const ABytes: RawByteString);
begin
  ASources[AIndex] := Default(TLearningSource);
  ASources[AIndex].ContentId := AId;
  ASources[AIndex].Selected := True;
  ASources[AIndex].Stream := TMemoryStream.Create;
  if Length(ABytes) > 0 then
  begin
    ASources[AIndex].Stream.WriteBuffer(ABytes[1], Length(ABytes));
  end;
  ASources[AIndex].Stream.Position := 0;
  Inc(AIndex);
end;

function SharedPrefixLength(const ALeft, ARight: RawByteString): Integer;
begin
  Result := 0;
  while (Result < Length(ALeft)) and (Result < Length(ARight)) and
    (ALeft[Result + 1] = ARight[Result + 1]) do
  begin
    Inc(Result);
  end;
end;

function ReasonName(const AReason: TGenerationReason): String;
begin
  case AReason of
    grNoEvidence: Result := 'grNoEvidence';
    grComplete: Result := 'grComplete';
    grBudget: Result := 'grBudget';
    grContradiction: Result := 'grContradiction';
    grRepeated: Result := 'grRepeated';
    grUnavailable: Result := 'grUnavailable';
    grIncompatible: Result := 'grIncompatible';
  end;
end;

function CountHistoryLinks(const AClouds: TMuseClouds): Integer;
var
  LCloud: TMuseCloud;
  LLink: TCloudLink;
begin
  Result := 0;
  for LCloud in AClouds do
  begin
    for LLink in LCloud.Links do
    begin
      if LLink.Scope = clsHistory then
      begin
        Inc(Result);
      end;
    end;
  end;
end;

function FindCloudBySequence(const AClouds: TMuseClouds;
  const ASequence: RawByteString): Cardinal;
var
  LCloud: TMuseCloud;
begin
  Result := 0;
  for LCloud in AClouds do
  begin
    if (LCloud.Kind = ckSequence) and (LCloud.Sequence = ASequence) then
    begin
      Exit(LCloud.Id);
    end;
  end;
end;

function CloneModelClouds(const AModel: TMuseModel): TMuseModel;
var
  LI: Integer;
begin
  Result := AModel;
  SetLength(Result.Clouds, Length(AModel.Clouds));
  for LI := 0 to High(AModel.Clouds) do
  begin
    Result.Clouds[LI] := AModel.Clouds[LI];
    Result.Clouds[LI].Members := Copy(AModel.Clouds[LI].Members);
    Result.Clouds[LI].Links := Copy(AModel.Clouds[LI].Links);
  end;
end;

procedure RunContextualProposalSpanControls;
var
  LActivation: TCloudActivation;
  LSignal: TCloudCandidateSignal;
begin
  LActivation := Default(TCloudActivation);
  SetLength(LActivation.Clouds, 2);
  LActivation.Clouds[0].Id := 1;
  LActivation.Clouds[0].Kind := ckSequence;
  LActivation.Clouds[0].Sequence := 'Q:';
  SetLength(LActivation.Clouds[0].Links, 1);
  LActivation.Clouds[0].Links[0].ConditionCloud := 2;
  LActivation.Clouds[0].Links[0].TargetIsland := 10;
  LActivation.Clouds[0].Links[0].TargetSpan := 'x';
  LActivation.Clouds[0].Links[0].Scope := clsHistory;
  LActivation.Clouds[0].Links[0].Support := 4;
  LActivation.Clouds[0].Links[0].Trials := 4;
  LActivation.Clouds[0].Links[0].Weight := 1000000;
  LActivation.Clouds[0].Links[0].Hard := True;
  LActivation.Clouds[1].Id := 2;
  LActivation.Clouds[1].Kind := ckSequence;
  LActivation.Clouds[1].Sequence := 'DT';
  SetLength(LActivation.Hypotheses, 2);
  LActivation.Hypotheses[0].CloudId := 1;
  LActivation.Hypotheses[0].Complete := True;
  LActivation.Hypotheses[0].Cause := ccPrompt;
  LActivation.Hypotheses[0].EndOffset := 2;
  LActivation.Hypotheses[0].Score := 1.0;
  LActivation.Hypotheses[1].CloudId := 2;
  LActivation.Hypotheses[1].Complete := True;
  LActivation.Hypotheses[1].Cause := ccHistory;
  LActivation.Hypotheses[1].Score := 1.0;

  LSignal := EvaluateCloudCandidate(LActivation, 10, 'x', 2,
    Default(TCloudMask), False, Default(TIslandPosition));
  Check(LSignal.Matched and LSignal.Hard and
    (LSignal.ConditionCloudId = 2),
    'Exact contextual next-byte proposal did not match its owner');
  LSignal := EvaluateCloudCandidate(LActivation, 30, 'xyz', 2,
    Default(TCloudMask), False, Default(TIslandPosition));
  Check(LSignal.Matched and LSignal.Hard and
    (LSignal.ConditionCloudId = 2),
    'Contextual next-byte link did not constrain a longer proposal prefix');
  LSignal := EvaluateCloudCandidate(LActivation, 30, 'ayz', 2,
    Default(TCloudMask), False, Default(TIslandPosition));
  Check(not LSignal.Matched,
    'Contextual next-byte link matched a different proposal prefix');
  LSignal := EvaluateCloudCandidate(LActivation, 30, 'x', 2,
    Default(TCloudMask), False, Default(TIslandPosition));
  Check(not LSignal.Matched,
    'Exact contextual proposal ignored target-island ownership');
  LActivation.Clouds[0].Links[0].Scope := clsPrompt;
  LActivation.Hypotheses[1].Cause := ccPrompt;
  LActivation.Hypotheses[1].EndOffset := 1;
  LSignal := EvaluateCloudCandidate(LActivation, 30, 'xyz', 2,
    Default(TCloudMask), False, Default(TIslandPosition));
  Check(not LSignal.Matched, 'Prompt cue widened into a history prefix match');
  LActivation.Clouds[0].Links[0].Scope := clsHistory;
  LActivation.Clouds[0].Links[0].ConditionCloud := 0;
  LSignal := EvaluateCloudCandidate(LActivation, 30, 'xyz', 2,
    Default(TCloudMask), False, Default(TIslandPosition));
  Check(not LSignal.Matched,
    'Unconditional island transition widened into a prefix match');
  WriteLn('CONTEXT-SPAN exact=pass longer_prefix=pass negative=pass owner=pass');
end;

{ Score after generation. The policies never receive the requested answer or
  its length. The same reopened Argo model supplies all six comparisons. }
procedure CompareStopProviders(const AReader: TMuseReader; const ALabel: String;
  const ASamePrefix: Boolean);
const
  CNames: array[0..5] of String = ('learned', 'bia', 'blend', 'three',
    'bia-explore', 'blend-explore');
var
  LPolicy: TStopPolicy;
  LOptions: TGenerationOptions;
  LTrace: TStopTrace;
  LReply: TReplyGraph;
  LBase: TReplyGraph;
  LProfile: Integer;
  LIndex: Integer;
  LWhole: Integer;
  LEarly: Integer;
  LLong: Integer;
  LMatched: Integer;
  LExplored: Integer;
  LTotal: Integer;
  LExhausted: Integer;
  LIncomplete: Integer;

  procedure Trial(const APrompt, AHistory, AExpected: RawByteString);
  var
    LStep: TStopDecision;
  begin
    LReply := GenerateWithStopping(AReader, APrompt, [AHistory], LOptions,
      LPolicy, LTrace);
    if LProfile = 0 then
    begin
      LBase := Generate(AReader, APrompt, [AHistory], LOptions);
      Check((LBase.Output = LReply.Output) and (LBase.Reason = LReply.Reason) and
        (LBase.HasCandidate = LReply.HasCandidate), 'Learned provider changed baseline');
    end;
    Inc(LTotal);
    if not LReply.HasCandidate or (LReply.Reason <> grComplete) then
    begin
      Inc(LIncomplete);
    end
    else if LReply.Output = AExpected then
    begin
      Inc(LWhole);
    end;
    if Length(LReply.Output) < Length(AExpected) then
    begin
      Inc(LEarly);
    end
    else if Length(LReply.Output) > Length(AExpected) then
    begin
      Inc(LLong);
    end;
    Inc(LMatched, SharedPrefixLength(LReply.Output, AExpected));
    for LStep in LTrace.Steps do
    begin
      if LStep.Exploratory then
      begin
        Inc(LExplored);
      end;
      if LStep.Exhausted then
      begin
        Inc(LExhausted);
      end;
    end;
    if ASamePrefix then
    begin
      WriteLn('PROVIDER-EOF policy=', CNames[LProfile], ' history=', AHistory,
        ' output=', LReply.Output, ' reason=', ReasonName(LReply.Reason));
    end;
  end;

begin
  if ParamStr(2) <> '--providers' then
  begin
    Exit;
  end;
  LOptions := MakeModeOptions(cmWfc);
  for LProfile := Low(CNames) to High(CNames) do
  begin
    LPolicy := Default(TStopPolicy);
    if LProfile >= 4 then
    begin
      LPolicy.Mode := smExplore;
    end;
    if not (LProfile in [1, 4]) then
    begin
      AddStopProvider(LPolicy, LearnedStopProvider);
    end;
    if LProfile <> 0 then
    begin
      AddStopProvider(LPolicy, BiaProvider);
    end;
    if LProfile = 3 then
    begin
      AddStopProvider(LPolicy, CloudStopProvider);
    end;
    LWhole := 0;
    LEarly := 0;
    LLong := 0;
    LIncomplete := 0;
    LExplored := 0;
    LExhausted := 0;
    LMatched := 0;
    LTotal := 0;
    if ASamePrefix then
    begin
      Trial('S1>', 'BR#XYZ', 'ok');
      Trial('S1>', 'DT#XYZ', 'ok+more!');
    end
    else
    begin
      for LIndex := Low(CPrompts) to High(CPrompts) do
      begin
        Trial(CPrompts[LIndex], 'BR#XYZ', CShortStops[LIndex]);
        Trial(CPrompts[LIndex], 'DT#XYZ', CLongReplies[LIndex]);
      end;
    end;
    WriteLn('PROVIDER regime=', ALabel, ' policy=', CNames[LProfile],
      ' whole=', LWhole, '/', LTotal, ' short=', LEarly, ' long=', LLong,
      ' incomplete=', LIncomplete, ' matched=', LMatched,
      ' exploratory_edges=', LExplored, ' depleted_steps=', LExhausted);
  end;
end;

procedure RunLearnedHistoryRegime(const ARoot, ALabel: String;
  const ABriefCount, ADetailCount: Integer;
  const AExpectScoringSeparation: Boolean);
var
  LAct: TActivation;
  LBaselineDetail: Integer;
  LBriefCloudId: Cardinal;
  LCloud: TMuseCloud;
  LCloudOpts: TCloudLearnOptions;
  LCloudStats: TCloudLearnStats;
  LDetailCloudId: Cardinal;
  LDisabledCount: Integer;
  LError: String;
  LFoundLink: Boolean;
  LHistBrief: RawByteString;
  LHistDetail: RawByteString;
  LHistLinks: Integer;
  LI: Integer;
  LIdx: Integer;
  LInt: TCloudLinkIntervention;
  LInts: array of TCloudLinkIntervention;
  LIslandRes: TLearningResult;
  LJ: Integer;
  LLimits: TLearningLimits;
  LLink: TCloudLink;
  LMaskCondId: Cardinal;
  LMaskExpectedFlip: Integer;
  LMaskExpectedRest: Integer;
  LMaskHist: RawByteString;
  LMaskTargetFlipped: RawByteString;
  LMaskTargetRestored: RawByteString;
  LMaskedFlip: Integer;
  LMaskedModel: TMuseModel;
  LMetrics: array[TCompareMode] of TModeMetrics;
  LMode: TCompareMode;
  LModel: TMuseModel;
  LOpts: TGenerationOptions;
  LReply: TReplyGraph;
  LRestoredCount: Integer;
  LSig: TCloudCandidateSignal;
  LSources: array of TLearningSource;
  LStartCloud: QWord;
  LStartIsland: QWord;
  LStore: TArgoStore;
  LStoreAlt: TArgoStore;
  LStructMaskedFlip: Integer;
  LStructRestoredCount: Integer;
  LTraceLink: TCloudLink;
  LTraceFromId: Cardinal;
  LTraceSeq: RawByteString;
  LTurnByte: Byte;
begin
  { Build disjoint framed multi-turn sources: Turn-1 framing sources carry
    atomic regime tags ('BR' vs 'DT') plus varied training IDs; Turn-2 sources
    carry the 6 shared prompts ending in either 1-byte immediate stops or
    6-byte continuations. Ten neutral separator frames exceed default
    MaxHistoryFrames=8 so brief and detail regimes stay cleanly isolated. }
  SetLength(LSources, 6 * 2 * ABriefCount + 10 + 6 * 2 * ADetailCount);
  LIdx := 0;
  try
    for LJ := 1 to ABriefCount do
    begin
      for LI := 0 to 5 do
      begin
        LTurnByte := Byte(Ord('H') + ((LJ * 5 + LI) mod 9));
        AddSource(LSources, LIdx,
          'brief-f-' + IntToStr(LJ) + '-' + IntToStr(LI),
          'BR' + RawByteString(AnsiChar(LTurnByte)) +
          RawByteString(IntToStr(LJ * 10 + LI)));
        AddSource(LSources, LIdx,
          'brief-t-' + IntToStr(LJ) + '-' + IntToStr(LI),
          CPrompts[LI] + CShortStops[LI]);
      end;
    end;
    for LJ := 1 to 10 do
    begin
      AddSource(LSources, LIdx, 'sep-' + IntToStr(LJ),
        RawByteString('NV' + IntToStr(100 + LJ)));
    end;
    for LJ := 1 to ADetailCount do
    begin
      for LI := 0 to 5 do
      begin
        LTurnByte := Byte(Ord('g') + ((LJ * 5 + LI) mod 9));
        AddSource(LSources, LIdx,
          'detail-f-' + IntToStr(LJ) + '-' + IntToStr(LI),
          'DT' + RawByteString(AnsiChar(LTurnByte)) +
          RawByteString(IntToStr(LJ * 10 + LI)));
        AddSource(LSources, LIdx,
          'detail-t-' + IntToStr(LJ) + '-' + IntToStr(LI),
          CPrompts[LI] + CLongReplies[LI]);
      end;
    end;
    LLimits := DefaultLearningLimits;
    LLimits.MaxSpan := 16;
    LLimits.MaxDistance := 32;
    LCloudOpts := DefaultCloudLearnOptions;
    LModel := LearnModel(LSources, LLimits, LCloudOpts, LIslandRes,
      LCloudStats);
  finally
    for LI := 0 to High(LSources) do
    begin
      LSources[LI].Stream.Free;
    end;
  end;

  LHistLinks := CountHistoryLinks(LModel.Clouds);
  LBriefCloudId := FindCloudBySequence(LModel.Clouds, 'BR');
  LDetailCloudId := FindCloudBySequence(LModel.Clouds, 'DT');
  Check((Length(LModel.Islands) > 0) and (Length(LModel.Clouds) > 0) and
    (LHistLinks > 0) and (LBriefCloudId > 0) and (LDetailCloudId > 0),
    'Learned framed model failed to discover BR/DT clouds and clsHistory links');

  WriteLn('LEARN regime=', ALabel, ' brief=', ABriefCount,
    ' detail=', ADetailCount, ' islands=', Length(LModel.Islands),
    ' clouds=', Length(LModel.Clouds), ' clsHistory_links=', LHistLinks,
    ' br_cloud=', LBriefCloudId, ' dt_cloud=', LDetailCloudId);

  { Publish actual learned model to Argo v3 and reopen cold from disk. }
  if not TArgoWriter.WriteModel(ARoot, 'historystop-' + ALabel, 'v1', LModel,
    LError) then
  begin
    raise Exception.Create(LError);
  end;
  LStore := TArgoStore.Create(ARoot, 'v1', 256);
  try
    Check((LStore.OpenStatus = rsReady) and LStore.HasClouds,
      'Published Argo v3 model failed cold reopen with clouds');

    { Held-out Turn-1 framings use '#XYZ' characters unseen in any training
      frame so ONLY the learned BR/DT clouds can condition Turn 2. }
    LHistBrief := 'BR#XYZ';
    LHistDetail := 'DT#XYZ';
    FillChar(LMetrics, SizeOf(LMetrics), 0);
    for LMode := Low(TCompareMode) to High(TCompareMode) do
    begin
      LStore.ClearCache;
      LStartIsland := LStore.Stats.BytesRead;
      LStartCloud := LStore.Stats.CloudBytesRead;
      for LI := 0 to 5 do
      begin
        LOpts := MakeModeOptions(LMode);
        LReply := Generate(LStore, CPrompts[LI], [LHistBrief], LOpts);
        if LReply.Output = CShortStops[LI] then
        begin
          Inc(LMetrics[LMode].Whole);
          Inc(LMetrics[LMode].BriefWhole);
        end
        else if Length(LReply.Output) > Length(CShortStops[LI]) then
        begin
          Inc(LMetrics[LMode].OverrunBrief);
        end;
        Inc(LMetrics[LMode].MatchedBytes,
          SharedPrefixLength(LReply.Output, CShortStops[LI]));

        LReply := Generate(LStore, CPrompts[LI], [LHistDetail], LOpts);
        if LReply.Output = CLongReplies[LI] then
        begin
          Inc(LMetrics[LMode].Whole);
          Inc(LMetrics[LMode].DetailWhole);
        end
        else if Length(LReply.Output) < Length(CLongReplies[LI]) then
        begin
          Inc(LMetrics[LMode].EarlyDetail);
        end;
        Inc(LMetrics[LMode].MatchedBytes,
          SharedPrefixLength(LReply.Output, CLongReplies[LI]));

        if (LMode = cmWfc) and (LI = 0) then
        begin
          Check((Length(LReply.Nodes) >= 1) and
            (LReply.Output = CLongReplies[0]),
            'WFC detail trace did not complete Q1:alpha.');
          LAct := Explore(LStore, CPrompts[0], [LHistDetail], nil,
            LOpts.Lookup, LOpts.Mask, LOpts.CloudLookup, LOpts.CloudMask);
          LSig := EvaluateCloudCandidate(LAct.Clouds, LReply.Nodes[0].Target,
            LReply.Nodes[0].Value, Length(CPrompts[0]), LOpts.CloudMask,
            False, Default(TIslandPosition));
          LFoundLink := False;
          LTraceFromId := 0;
          LTraceSeq := '';
          LTraceLink := Default(TCloudLink);
          for LCloud in LAct.Clouds.Clouds do
          begin
            if LCloud.Id = LSig.FromCloudId then
            begin
              for LLink in LCloud.Links do
              begin
                if (LLink.Scope = clsHistory) and
                  (LLink.ConditionCloud = LSig.ConditionCloudId) and
                  (LLink.TargetSpan = LReply.Nodes[0].Value) then
                begin
                  LFoundLink := True;
                  LTraceFromId := LCloud.Id;
                  LTraceSeq := LCloud.Sequence;
                  LTraceLink := LLink;
                  Break;
                end;
              end;
            end;
          end;
          Check(LSig.Matched and LFoundLink and
            (LSig.ConditionCloudId = LDetailCloudId) and
            (LTraceLink.Support > 0) and (LTraceLink.Conflict = 0) and
            LTraceLink.Hard,
            'Trace did not resolve exact learned DT clsHistory link');
          WriteLn('TRACE regime=', ALabel, ' prompt=', CPrompts[0],
            ' history=', LHistDetail, ' cloud=', LTraceFromId,
            '(', LTraceSeq, ') cond=', LSig.ConditionCloudId,
            ' step=', LSig.FromStepPos, '->', LSig.NextStepPos,
            ' localStop0=', LReply.Nodes[0].StopChance:0:2,
            ' sup=', LTraceLink.Support, ' conf=', LTraceLink.Conflict,
            ' hard=', LTraceLink.Hard,
            ' selected=', LReply.Nodes[0].Value, ' out=', LReply.Output);
        end;
      end;
      LMetrics[LMode].IslandBytes :=
        Int64(LStore.Stats.BytesRead - LStartIsland);
      LMetrics[LMode].CloudBytes :=
        Int64(LStore.Stats.CloudBytesRead - LStartCloud);
      WriteLn('MODE regime=', ALabel, ' mode=', CModeNames[LMode],
        ' prompts=12 whole=', LMetrics[LMode].Whole, '/12',
        ' brief=', LMetrics[LMode].BriefWhole, '/6',
        ' detail=', LMetrics[LMode].DetailWhole, '/6',
        ' early_stops=', LMetrics[LMode].EarlyDetail,
        ' overruns=', LMetrics[LMode].OverrunBrief,
        ' matched=', LMetrics[LMode].MatchedBytes, '/42',
        ' argo_island_bytes=', LMetrics[LMode].IslandBytes,
        ' argo_cloud_bytes=', LMetrics[LMode].CloudBytes);
    end;

    CompareStopProviders(LStore, ALabel, False);
    LBaselineDetail := LMetrics[cmWfc].DetailWhole;
    Check((LMetrics[cmIslands].Whole = 6) and
      (LMetrics[cmIslands].BriefWhole = 6) and
      (LMetrics[cmIslands].DetailWhole = 0) and
      (LMetrics[cmIslands].EarlyDetail = 6) and
      (LMetrics[cmHints].Whole = 6) and
      (LMetrics[cmWfc].BriefWhole = 6) and
      (LMetrics[cmWfc].OverrunBrief = 0) and
      (LMetrics[cmWfcSpatial].Whole = LMetrics[cmWfc].Whole),
      'Learned framed clsHistory regime failed expected 5-mode separation');
    if AExpectScoringSeparation then
    begin
      Check((LMetrics[cmScoring].Whole = 6) and
        (LMetrics[cmScoring].DetailWhole = 0) and
        (LMetrics[cmScoring].EarlyDetail = 6) and
        (LBaselineDetail >= 5),
        'Skewed regime did not separate cloud-scoring from cloud-wfc');
    end
    else
    begin
      Check((LMetrics[cmScoring].Whole = 12) and
        (LMetrics[cmScoring].DetailWhole = 6) and
        (LBaselineDetail = 6),
        'Balanced regime did not allow cloud-scoring to flip stopping');
    end;

    { Causal Interventions:
      - In skewed 9:3 (AExpectScoringSeparation=True), mask/disable ONLY DT's
        learned clsHistory links -> detail turns flip from 6-byte continuation
        back to 1-byte early stop (6/6 early stops), then restore -> 6/6 full!
      - In balanced 5:4 (AExpectScoringSeparation=False), mask/disable ONLY
        BR's learned clsHistory links -> brief turns lose their hard stop
        override against the learned unconditioned ckSequence cloud and overrun
        to 6 bytes (6/6 overruns), then restore -> 6/6 exact 1-byte stops! }
    if AExpectScoringSeparation then
    begin
      LMaskCondId := LDetailCloudId;
      LMaskHist := LHistDetail;
    end
    else
    begin
      LMaskCondId := LBriefCloudId;
      LMaskHist := LHistBrief;
    end;
    LMaskedFlip := 0;
    LRestoredCount := 0;
    for LI := 0 to 5 do
    begin
      if AExpectScoringSeparation then
      begin
        LMaskTargetFlipped := CShortStops[LI];
        LMaskTargetRestored := CLongReplies[LI];
      end
      else
      begin
        LMaskTargetFlipped := CLongReplies[LI];
        LMaskTargetRestored := CShortStops[LI];
      end;
      LOpts := MakeModeOptions(cmWfc);
      LOpts.CloudMask.ConditionCloudId := LMaskCondId;
      LReply := Generate(LStore, CPrompts[LI], [LMaskHist], LOpts);
      if LReply.Output = LMaskTargetFlipped then
      begin
        Inc(LMaskedFlip);
      end;
      LOpts.CloudMask := Default(TCloudMask);
      LReply := Generate(LStore, CPrompts[LI], [LMaskHist], LOpts);
      if LReply.Output = LMaskTargetRestored then
      begin
        Inc(LRestoredCount);
      end;
    end;
    LMaskExpectedFlip := 6;
    if AExpectScoringSeparation then
    begin
      LMaskExpectedRest := LBaselineDetail;
    end
    else
    begin
      LMaskExpectedRest := 6;
    end;
    Check((LMaskedFlip = LMaskExpectedFlip) and
      (LRestoredCount = LMaskExpectedRest),
      'Query-local CloudMask of clsHistory did not cleanly flip and restore');

    { Causal Intervention 2: Structural DisableCloudLink + RestoreCloudLink on
      published model copy, republished and reopened cold from Argo v3. }
    LMaskedModel := CloneModelClouds(LModel);
    LDisabledCount := 0;
    LInts := nil;
    for LI := 0 to High(LMaskedModel.Clouds) do
    begin
      for LJ := High(LMaskedModel.Clouds[LI].Links) downto 0 do
      begin
        if (LMaskedModel.Clouds[LI].Links[LJ].Scope = clsHistory) and
          (LMaskedModel.Clouds[LI].Links[LJ].ConditionCloud = LMaskCondId) then
        begin
          if DisableCloudLink(LMaskedModel.Clouds, LMaskedModel.Clouds[LI].Id,
            LMaskCondId, LMaskedModel.Clouds[LI].Links[LJ].TargetCloud,
            LInt) then
          begin
            SetLength(LInts, Length(LInts) + 1);
            LInts[High(LInts)] := LInt;
            Inc(LDisabledCount);
          end;
        end;
      end;
    end;
    Check(LDisabledCount >= 6,
      'Expected at least 6 learned clsHistory links disabled');
    if not TArgoWriter.WriteModel(ARoot, 'historystop-' + ALabel,
      'v2-disabled', LMaskedModel, LError) then
    begin
      raise Exception.Create(LError);
    end;
    LStoreAlt := TArgoStore.Create(ARoot, 'v2-disabled', 256);
    try
      LStructMaskedFlip := 0;
      for LI := 0 to 5 do
      begin
        if AExpectScoringSeparation then
        begin
          LMaskTargetFlipped := CShortStops[LI];
        end
        else
        begin
          LMaskTargetFlipped := CLongReplies[LI];
        end;
        LReply := Generate(LStoreAlt, CPrompts[LI], [LMaskHist],
          MakeModeOptions(cmWfc));
        if LReply.Output = LMaskTargetFlipped then
        begin
          Inc(LStructMaskedFlip);
        end;
      end;
    finally
      LStoreAlt.Free;
    end;
    for LI := High(LInts) downto 0 do
    begin
      Check(RestoreCloudLink(LMaskedModel.Clouds, LInts[LI]),
        'RestoreCloudLink failed to restore learned clsHistory link');
    end;
    if not TArgoWriter.WriteModel(ARoot, 'historystop-' + ALabel,
      'v3-restored', LMaskedModel, LError) then
    begin
      raise Exception.Create(LError);
    end;
    LStoreAlt := TArgoStore.Create(ARoot, 'v3-restored', 256);
    try
      LStructRestoredCount := 0;
      for LI := 0 to 5 do
      begin
        if AExpectScoringSeparation then
        begin
          LMaskTargetRestored := CLongReplies[LI];
        end
        else
        begin
          LMaskTargetRestored := CShortStops[LI];
        end;
        LReply := Generate(LStoreAlt, CPrompts[LI], [LMaskHist],
          MakeModeOptions(cmWfc));
        if LReply.Output = LMaskTargetRestored then
        begin
          Inc(LStructRestoredCount);
        end;
      end;
    finally
      LStoreAlt.Free;
    end;
    Check((LStructMaskedFlip = LMaskExpectedFlip) and
      (LStructRestoredCount = LMaskExpectedRest),
      'DisableCloudLink/RestoreCloudLink did not cleanly flip and restore');
    WriteLn('CAUSAL regime=', ALabel, ' cond_cloud=', LMaskCondId,
      ' query_mask_flip=', LMaskedFlip, '/6 query_restore=',
      LRestoredCount, '/', LMaskExpectedRest, ' struct_disabled_links=',
      LDisabledCount, ' struct_disable_flip=', LStructMaskedFlip,
      '/6 struct_restore=', LStructRestoredCount, '/', LMaskExpectedRest);
  finally
    LStore.Free;
  end;
end;

procedure RunSamePrefixEofBoundary(const ARoot: String);
var
  LCloud: TMuseCloud;
  LCloudStats: TCloudLearnStats;
  LEofHistLinks: Integer;
  LError: String;
  LIdx: Integer;
  LIslandRes: TLearningResult;
  LJ: Integer;
  LLimits: TLearningLimits;
  LLink: TCloudLink;
  LMode: TCompareMode;
  LModel: TMuseModel;
  LOpts: TGenerationOptions;
  LReplyBrief: TReplyGraph;
  LReplyDetail: TReplyGraph;
  LSources: array of TLearningSource;
  LStore: TArgoStore;
begin
  { Honest P02 boundary check: brief Turn 2 ends at EOF immediately after
    'S1>ok' while detail Turn 2 continues 'S1>ok+more!'. Because
    DiscoverHistoryLinks only records non-EOF next bytes (LScan + 1 < Len),
    LearnModel cannot yet attach a clsHistory link on 'ok' distinguishing EOF
    from '+'. Record the exact 5-mode behavior without hand-building. }
  SetLength(LSources, 2 * 6 + 10 + 2 * 5);
  LIdx := 0;
  try
    for LJ := 1 to 6 do
    begin
      AddSource(LSources, LIdx, 'eof-bf-' + IntToStr(LJ),
        'BR' + RawByteString(IntToStr(10 + LJ)));
      AddSource(LSources, LIdx, 'eof-bt-' + IntToStr(LJ), 'S1>ok');
    end;
    for LJ := 1 to 10 do
    begin
      AddSource(LSources, LIdx, 'eof-sep-' + IntToStr(LJ),
        RawByteString('NV' + IntToStr(200 + LJ)));
    end;
    for LJ := 1 to 5 do
    begin
      AddSource(LSources, LIdx, 'eof-df-' + IntToStr(LJ),
        'DT' + RawByteString(IntToStr(10 + LJ)));
      AddSource(LSources, LIdx, 'eof-dt-' + IntToStr(LJ), 'S1>ok+more!');
    end;
    LLimits := DefaultLearningLimits;
    LLimits.MaxSpan := 16;
    LLimits.MaxDistance := 32;
    LModel := LearnModel(LSources, LLimits, DefaultCloudLearnOptions,
      LIslandRes, LCloudStats);
  finally
    for LJ := 0 to High(LSources) do
    begin
      LSources[LJ].Stream.Free;
    end;
  end;

  LEofHistLinks := 0;
  for LCloud in LModel.Clouds do
  begin
    if (LCloud.Sequence = 'ok') or (LCloud.Sequence = 'S1>ok') or
      (LCloud.Sequence = '1>ok') then
    begin
      for LLink in LCloud.Links do
      begin
        if LLink.Scope = clsHistory then
        begin
          Inc(LEofHistLinks);
        end;
      end;
    end;
  end;
  WriteLn('EOF-BOUNDARY islands=', Length(LModel.Islands),
    ' clouds=', Length(LModel.Clouds),
    ' ok_clsHistory_links=', LEofHistLinks);
  Check(LEofHistLinks = 0,
    'Unexpected EOF clsHistory link on ok boundary (update P02 boundary check)');

  if not TArgoWriter.WriteModel(ARoot, 'historystop-eof', 'v1', LModel,
    LError) then
  begin
    raise Exception.Create(LError);
  end;
  LStore := TArgoStore.Create(ARoot, 'v1', 256);
  try
    Check(LStore.OpenStatus = rsReady, LStore.LastError);
    CompareStopProviders(LStore, 'eof', True);
    for LMode := Low(TCompareMode) to High(TCompareMode) do
    begin
      LOpts := MakeModeOptions(LMode);
      LReplyBrief := Generate(LStore, 'S1>', ['BR#XYZ'], LOpts);
      LReplyDetail := Generate(LStore, 'S1>', ['DT#XYZ'], LOpts);
      WriteLn('EOF-MODE mode=', CModeNames[LMode],
        ' brief=', LReplyBrief.Output, '(', ReasonName(LReplyBrief.Reason), ')',
        ' detail=', LReplyDetail.Output, '(', ReasonName(LReplyDetail.Reason),
        ')');
      Check((LReplyBrief.Output = 'ok') and (LReplyDetail.Output = 'ok'),
        'Same-prefix EOF boundary unexpectedly diverged from documented limit');
    end;
  finally
    LStore.Free;
  end;
end;

procedure RunRepeatAndUnrelatedControls(const ARoot: String);
var
  LBase1B: TReplyGraph;
  LBase3B: TReplyGraph;
  LCloudSeqUnrel: TReplyGraph;
  LCloudStats: TCloudLearnStats;
  LError: String;
  LHist1B: TReplyGraph;
  LHist3B: TReplyGraph;
  LIdx: Integer;
  LIslandRes: TLearningResult;
  LIslands: TMuseIslands;
  LJ: Integer;
  LLimits: TLearningLimits;
  LModel: TMuseModel;
  LOpts: TGenerationOptions;
  LPref1B: TReplyGraph;
  LPref3B: TReplyGraph;
  LReader: TMemoryModelReader;
  LReply: TReplyGraph;
  LSources: array of TLearningSource;
  LStore: TArgoStore;

  procedure AddLink(var AIsland: TMuseIsland; const ATarget: Cardinal;
    const AValue: RawByteString; const ASup, AConf, AStops: Int64);
  var
    LP: Integer;
  begin
    LP := Length(AIsland.Links);
    SetLength(AIsland.Links, LP + 1);
    AIsland.Links[LP].Cue := AIsland.Spans[0];
    AIsland.Links[LP].Target := ATarget;
    AIsland.Links[LP].Value := AValue;
    AIsland.Links[LP].Support := ASup;
    AIsland.Links[LP].Conflict := AConf;
    AIsland.Links[LP].Stops := AStops;
  end;

begin
  { Part A: Genuine learned repeated runs (useful repeats on the winning route,
    including real LearnModel -> Argo v3 framed repeated motif). }
  LIslands := Train(['</comment>'#10'      <text>', 'H:===== Title.',
    'H:===== Title.', 'M:C4 E4 G4 C4 E4 G4 .',
    #$01#$AA#$AA#$AA#$AA#$AA#$AA#$02, #$01#$AA#$AA#$AA#$AA#$AA#$AA#$02],
    16, 0);
  LReader := TMemoryModelReader.Create('useful-repeats', 'v1', LIslands, 16);
  try
    LOpts := DefaultGenerationOptions;
    LOpts.Lookup.Islands := 256;
    LOpts.MaxBytes := 64;
    LOpts.MaxRounds := 64;
    LReply := Generate(LReader, '</comment>'#10, nil, LOpts);
    Check(LReply.HasCandidate and (LReply.Reason = grComplete) and
      (LReply.Output = '      <text>'), 'XML 6-space indent regressed');
    LReply := Generate(LReader, 'H:===', nil, LOpts);
    Check(LReply.HasCandidate and (LReply.Reason = grComplete) and
      (LReply.Output = '== Title.'), 'Non-space ===== rule regressed');
    LReply := Generate(LReader, 'M:C4 E4 G4 ', nil, LOpts);
    Check(LReply.HasCandidate and (LReply.Reason = grComplete) and
      (LReply.Output = 'C4 E4 G4 .'), 'Musical motif regressed');
    LReply := Generate(LReader, #$01#$AA#$AA, nil, LOpts);
    Check(LReply.HasCandidate and (LReply.Reason = grComplete) and
      (LReply.Output = #$AA#$AA#$AA#$AA#$02), 'Binary #$AA padding regressed');
  finally
    LReader.Free;
  end;

  { Real LearnModel -> Argo v3 learned repeated motif control. }
  SetLength(LSources, 6);
  LIdx := 0;
  try
    for LJ := 1 to 6 do
    begin
      AddSource(LSources, LIdx, 'rep-' + IntToStr(LJ), 'R1>======ok');
    end;
    LLimits := DefaultLearningLimits;
    LLimits.MaxSpan := 16;
    LLimits.MaxDistance := 32;
    LModel := LearnModel(LSources, LLimits, DefaultCloudLearnOptions,
      LIslandRes, LCloudStats);
  finally
    for LJ := 0 to High(LSources) do
    begin
      LSources[LJ].Stream.Free;
    end;
  end;
  if not TArgoWriter.WriteModel(ARoot, 'useful-rep-argo', 'v1', LModel,
    LError) then
  begin
    raise Exception.Create(LError);
  end;
  LStore := TArgoStore.Create(ARoot, 'v1', 256);
  try
    LReply := Generate(LStore, 'R1>===', nil, MakeModeOptions(cmWfc));
    Check(LReply.HasCandidate and (LReply.Reason = grComplete) and
      (LReply.Output = '===ok'),
      'Argo v3 learned repeated motif was damped: ' + String(LReply.Output));
    WriteLn('REPEAT-WINNING argo_motif="', LReply.Output,
      '" reason=', ReasonName(LReply.Reason));
  finally
    LStore.Free;
  end;

  { Part B: Matched winning-route vs unrelated-route controls.
    Control 1 (single-byte '=' loop): winning route has '=====' -> '=' ending
    at the cursor; unrelated routes only activate 'ref:' -> '========' or a
    ckSequence cloud 'hdr:========' from an earlier prefix or history frame. }
  LModel := Default(TMuseModel);
  SetLength(LModel.Islands, 5);
  LModel.Islands[0].Id := 1;
  LModel.Islands[0].Spans := ['==='];
  LModel.Islands[1].Id := 2;
  LModel.Islands[1].Spans := ['='];
  LModel.Islands[2].Id := 3;
  LModel.Islands[2].Spans := ['ref:'];
  LModel.Islands[3].Id := 4;
  LModel.Islands[3].Spans := ['ref:========'];
  LModel.Islands[4].Id := 5;
  LModel.Islands[4].Spans := ['hdr:'];
  AddLink(LModel.Islands[0], 2, '=', 80, 0, 0);
  AddLink(LModel.Islands[2], 4, '========', 50, 0, 50);
  SetLength(LModel.Clouds, 1);
  LModel.Clouds[0].Id := 1;
  LModel.Clouds[0].Level := 1;
  LModel.Clouds[0].Kind := ckSequence;
  LModel.Clouds[0].Sequence := 'hdr:========';
  LModel.Clouds[0].Support := 10;
  SetLength(LModel.Clouds[0].Members, 2);
  LModel.Clouds[0].Members[0].Span := 'hd';
  LModel.Clouds[0].Members[0].IslandId := 5;
  LModel.Clouds[0].Members[0].Support := 10;
  LModel.Clouds[0].Members[0].Trials := 10;
  LModel.Clouds[0].Members[0].Weight := 1000000;
  LModel.Clouds[0].Members[1].Span := 'hdr:========';
  LModel.Clouds[0].Members[1].IslandId := 5;
  LModel.Clouds[0].Members[1].Support := 10;
  LModel.Clouds[0].Members[1].Trials := 10;
  LModel.Clouds[0].Members[1].Weight := 1000000;
  LReader := TMemoryModelReader.Create('unrel-1b', 'v1', LModel, 16);
  try
    LOpts := DefaultGenerationOptions;
    LOpts.MaxBytes := 16;
    LOpts.MaxRounds := 16;
    LOpts.CloudLookup := Default(TCloudLookupLimits);
    LBase1B := Generate(LReader, 'loop:===', nil, LOpts);
    LPref1B := Generate(LReader, 'ref:|loop:===', nil, LOpts);
    LHist1B := Generate(LReader, 'loop:===', ['ref:'], LOpts);
    LOpts.CloudLookup := DefaultCloudLookupLimits;
    LCloudSeqUnrel := Generate(LReader, 'loop:===', ['hdr:========'], LOpts);
    WriteLn('UNRELATED-1B baseline_len=', Length(LBase1B.Output),
      '(', ReasonName(LBase1B.Reason), ') prefix_len=', Length(LPref1B.Output),
      '(', ReasonName(LPref1B.Reason), ') history_len=', Length(LHist1B.Output),
      '(', ReasonName(LHist1B.Reason), ') cloud_seq_len=',
      Length(LCloudSeqUnrel.Output), '(', ReasonName(LCloudSeqUnrel.Reason),
      ')');
  finally
    LReader.Free;
  end;

  { Control 2 (3-byte 'abc' loop): ungrounded 1-byte cycle 'a'->'b'->'c'->'a'
    alongside unrelated island 'doc:' -> 'abcabcabc' in prefix or history. }
  LModel := Default(TMuseModel);
  SetLength(LModel.Islands, 6);
  LModel.Islands[0].Id := 1;
  LModel.Islands[0].Spans := ['S'];
  LModel.Islands[1].Id := 2;
  LModel.Islands[1].Spans := ['a'];
  LModel.Islands[2].Id := 3;
  LModel.Islands[2].Spans := ['b'];
  LModel.Islands[3].Id := 4;
  LModel.Islands[3].Spans := ['c'];
  LModel.Islands[4].Id := 5;
  LModel.Islands[4].Spans := ['doc:'];
  LModel.Islands[5].Id := 6;
  LModel.Islands[5].Spans := ['doc:abcabcabc'];
  AddLink(LModel.Islands[0], 2, 'a', 10, 0, 0);
  AddLink(LModel.Islands[1], 3, 'b', 10, 0, 0);
  AddLink(LModel.Islands[2], 4, 'c', 10, 0, 0);
  AddLink(LModel.Islands[3], 2, 'a', 10, 0, 0);
  AddLink(LModel.Islands[4], 6, 'abcabcabc', 10, 0, 10);
  LReader := TMemoryModelReader.Create('unrel-3b', 'v1', LModel, 16);
  try
    LOpts := DefaultGenerationOptions;
    LOpts.MaxBytes := 16;
    LOpts.MaxRounds := 16;
    LBase3B := Generate(LReader, 'S', nil, LOpts);
    LPref3B := Generate(LReader, 'doc:|S', nil, LOpts);
    LHist3B := Generate(LReader, 'S', ['doc:'], LOpts);
    WriteLn('UNRELATED-3B baseline_len=', Length(LBase3B.Output),
      '(', ReasonName(LBase3B.Reason), ') prefix_len=', Length(LPref3B.Output),
      '(', ReasonName(LPref3B.Reason), ') history_len=', Length(LHist3B.Output),
      '(', ReasonName(LHist3B.Reason), ')');
  finally
    LReader.Free;
  end;

  Check((LBase1B.Reason = grRepeated) and (LBase1B.Output = '='),
    '1-byte baseline loop was not damped at 1 byte');
  Check((LPref1B.Reason = grRepeated) and (LPref1B.Output = '=') and
    (LHist1B.Reason = grRepeated) and (LHist1B.Output = '=') and
    (LCloudSeqUnrel.Reason = grRepeated) and (LCloudSeqUnrel.Output = '='),
    'Unrelated active 1-byte span or cloud sequence leaked into loop');
  Check((LBase3B.Reason = grRepeated) and (LBase3B.Output = 'abc'),
    '3-byte baseline loop was not damped at 3 bytes');
  Check((LPref3B.Reason = grRepeated) and (LPref3B.Output = 'abc') and
    (LHist3B.Reason = grRepeated) and (LHist3B.Output = 'abc'),
    'Unrelated active 3-byte span leaked into loop');
end;

var
  LRoot: String;
begin
  LRoot := ParamStr(1);
  if LRoot = '' then
  begin
    LRoot := 'build/r06/historystop-' + UIntToStr(GetTickCount64);
  end;
  RunContextualProposalSpanControls;
  RunLearnedHistoryRegime(LRoot + '/bal54', 'bal54', 5, 4, False);
  RunLearnedHistoryRegime(LRoot + '/skew93', 'skew93', 9, 3, True);
  RunSamePrefixEofBoundary(LRoot + '/eof');
  RunRepeatAndUnrelatedControls(LRoot + '/repeats');
  WriteLn('PASS learned framed clsHistory stopping and repeat controls');
end.
