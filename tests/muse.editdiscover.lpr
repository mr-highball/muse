(*
Copyright (c) 2026 mr-highball
SPDX-License-Identifier: LicenseRef-Muse-NC-1.0
Muse - noncommercial research and use with attribution.
Commercial use requires written permission. See LICENSE and NOTICE.md.
*)
program MuseEditDiscover;

{$mode delphi}
{$H+}

uses
  {$IFDEF UNIX}
  cthreads,
  {$ENDIF}
  Classes,
  Math,
  SysUtils,
  argo.hash,
  argo.store,
  muse.checks,
  muse.clouds,
  muse.edits,
  muse.generation,
  muse.internal.collapse,
  muse.learning,
  muse.lookup,
  muse.model;

const
  CMaxAlts = 16;
  CSeeds = 64;

type
  TDiscoverFamily = (
    dfUnequalLengths,
    dfAdjacentNeighbor,
    dfRepeatedOutputs,
    dfAmbiguousMapping,
    dfUnchangedCorrect,
    dfHarmfulTrap
  );

  TMethodKind = (
    mkNative,
    mkDirectEdit,
    mkDeterministic,
    mkWfcJoint
  );

  TDiscoverStatus = (
    dsExact,
    dsWrong,
    dsAbstained,
    dsTied,
    dsUnchangedDeferred
  );

  TArgoLinkRecord = record
    Valid: Boolean;
    SiteIndex: Integer;
    SourceIsland: Cardinal;
    TargetIsland: Cardinal;
    Cue: RawByteString;
    Given: RawByteString;
    Value: RawByteString;
    Support: Int64;
  end;

  TArgoLinkMask = record
    Active: Boolean;
    SourceIsland: Cardinal;
    TargetIsland: Cardinal;
    Cue: RawByteString;
    Given: RawByteString;
    Value: RawByteString;
  end;

  TMethodOutcome = record
    ProducedEdit: Boolean;
    DeferredToNative: Boolean;
    Tied: Boolean;
    Reply: RawByteString;
    OverlayReply: RawByteString;
  end;

  TBlindTrace = record
    DiscoveryStatus: TGraphEditStatus;
    AnchorId: Cardinal;
    SiteCount: Integer;
    WinningLinks: array of TArgoLinkRecord;
    SiteSrcSlots: array of SmallInt;
    SiteCondSpans: array of RawByteString;
    IndexColdBytes: Int64;
    IndexWarmBytes: Int64;
    ActiveIslands: Integer;
  end;

  TDiscoverCase = record
    Name: String;
    Family: TDiscoverFamily;
    Prompt: RawByteString;
    Expected: RawByteString;
    SecondFieldSpan: RawByteString;
    IsNovelCompositional: Boolean;
    ExpectAbstain: Boolean;
  end;
  TDiscoverCases = array of TDiscoverCase;

  TDiscoverTable = record
    Name: String;
    Family: TDiscoverFamily;
    Training: TMuseSpans;
    Cases: TDiscoverCases;
  end;
  TDiscoverTables = array of TDiscoverTable;

  TMethodTotals = record
    TotalCases: Integer;
    ExactWhole: Integer;
    NovelCases: Integer;
    NovelExact: Integer;
    SecondFieldHits: Integer;
    NativeCorrectCount: Integer;
    HarmfulChanges: Integer;
    WrongOnTrap: Integer;
    Abstained: Integer;
    Tied: Integer;
    FamilyExact: array[TDiscoverFamily] of Integer;
    FamilyTotal: array[TDiscoverFamily] of Integer;
  end;

const
  CFamilyNames: array[TDiscoverFamily] of String = (
    'unequal-lengths',
    'adjacent-neighbor-change',
    'repeated-outputs',
    'ambiguous-mappings',
    'unchanged-already-correct',
    'harmful-change-trap'
  );
  CMethodNames: array[TMethodKind] of String = (
    'native',
    'direct-edit',
    'deterministic',
    'wfc-joint'
  );

function HexStr(const AValue: RawByteString): String;
var
  LI: Integer;
begin
  Result := '';
  for LI := 1 to Length(AValue) do
  begin
    Result := Result + IntToHex(Byte(AValue[LI]), 2);
  end;
end;

procedure RemoveTree(const APath: String);
var
  LRec: TSearchRec;
  LChild: String;
begin
  if not DirectoryExists(APath) then
  begin
    Exit;
  end;
  if FindFirst(IncludeTrailingPathDelimiter(APath) + '*', faAnyFile, LRec) = 0 then
  begin
    try
      repeat
        if (LRec.Name = '.') or (LRec.Name = '..') then
        begin
          Continue;
        end;
        LChild := IncludeTrailingPathDelimiter(APath) + LRec.Name;
        if (LRec.Attr and faDirectory) <> 0 then
        begin
          RemoveTree(LChild);
        end
        else
        begin
          SysUtils.DeleteFile(LChild);
        end;
      until FindNext(LRec) <> 0;
    finally
      FindClose(LRec);
    end;
  end;
  RemoveDir(APath);
end;

function FileSha256(const APath: String): String;
var
  LStream: TFileStream;
  LBytes: TBytes;
begin
  LBytes := nil;
  LStream := TFileStream.Create(APath, fmOpenRead or fmShareDenyWrite);
  try
    SetLength(LBytes, LStream.Size);
    if LStream.Size > 0 then
    begin
      LStream.ReadBuffer(LBytes[0], LStream.Size);
    end;
  finally
    LStream.Free;
  end;
  Result := ArgoSha256(LBytes);
end;

function EmptyArgoMask: TArgoLinkMask;
begin
  Result := Default(TArgoLinkMask);
  Result.Active := False;
end;

function MaskMatchesArgoLink(const AMask: TArgoLinkMask;
  const ASource: Cardinal; const ALink: TIslandLink): Boolean;
begin
  if not AMask.Active then
  begin
    Exit(False);
  end;
  Result := (ASource = AMask.SourceIsland) and
    (ALink.Target = AMask.TargetIsland) and
    (ALink.Cue = AMask.Cue) and
    (ALink.Value = AMask.Value) and
    ((ALink.Given = AMask.Given) or
    ((AMask.Given <> '') and (ALink.Given <> '') and
    (Length(ALink.Given) <= Length(AMask.Given)) and
    (Copy(AMask.Given, Length(AMask.Given) - Length(ALink.Given) + 1,
    Length(ALink.Given)) = ALink.Given)));
end;

function TrainArgoV3Model(const ATraining: TMuseSpans): TMuseModel;
var
  LSources: array of TLearningSource;
  LLimits: TLearningLimits;
  LCloudOpts: TCloudLearnOptions;
  LReport: TLearningResult;
  LCloudStats: TCloudLearnStats;
  LI: Integer;
begin
  LSources := nil;
  SetLength(LSources, Length(ATraining));
  try
    for LI := 0 to High(ATraining) do
    begin
      LSources[LI] := Default(TLearningSource);
      LSources[LI].ContentId := 'src-' + IntToStr(LI);
      LSources[LI].Selected := True;
      LSources[LI].Stream := TMemoryStream.Create;
      if Length(ATraining[LI]) > 0 then
      begin
        LSources[LI].Stream.WriteBuffer(ATraining[LI][1], Length(ATraining[LI]));
      end;
      LSources[LI].Stream.Position := 0;
    end;
    LLimits := DefaultLearningLimits;
    LLimits.MaxSpan := 16;
    LLimits.MaxDistance := 32;
    LCloudOpts := DefaultCloudLearnOptions;
    LCloudOpts.MaxSequenceBytes := 48;
    Result := LearnModel(LSources, LLimits, LCloudOpts, LReport, LCloudStats);
    Check(LReport.SelectedBytes > 0, 'No training bytes selected');
  finally
    for LI := 0 to High(LSources) do
    begin
      LSources[LI].Stream.Free;
    end;
  end;
end;

function RunNativeGenerate(const AReader: TMuseReader;
  const APrompt: RawByteString): RawByteString;
var
  LOpts: TGenerationOptions;
  LGraph: TReplyGraph;
begin
  LOpts := BaselineGenerationOptions;
  LOpts.Seed := 42;
  LOpts.MaxBytes := 64;
  LOpts.MaxRounds := 64;
  LOpts.Lookup.Probes := 128;
  LOpts.Lookup.Islands := 16;
  LOpts.Lookup.Links := 512;
  LOpts.Lookup.Depth := 2;
  LOpts.CloudLookup := DefaultCloudLookupLimits;
  LOpts.CloudLookup.Probes := 64;
  LOpts.CloudLookup.Clouds := 8;
  LOpts.CloudLookup.Transitions := 32;
  LOpts.CloudLookup.MaxActiveStates := 8;
  LGraph := Generate(AReader, APrompt, nil, LOpts);
  if LGraph.HasCandidate then
  begin
    Result := LGraph.Output;
  end
  else
  begin
    Result := '';
  end;
end;

{ Verify a single byte transition (Cue -> NextByte) conditioned on Given in the
  published Argo v3 reader, respecting AMask. Returns True and the strongest
  matching Argo link when supported. }
function FindBestArgoByteLink(const AReader: TMuseReader;
  const ACueByte, ANextByte: AnsiChar; const AGiven: RawByteString;
  const AMask: TArgoLinkMask; out ALinkRec: TArgoLinkRecord): Boolean;
var
  LCueSpan: RawByteString;
  LId: Cardinal;
  LIsland: TMuseIsland;
  LLink: TIslandLink;
  LGiven4: RawByteString;
  LGiven1: RawByteString;
  LBestSup: Int64;
  LMatchGiven: Boolean;
begin
  Result := False;
  ALinkRec := Default(TArgoLinkRecord);
  LCueSpan := ACueByte;
  if AReader.FindSpan(LCueSpan, LId) <> rsReady then
  begin
    Exit;
  end;
  if AReader.ReadIsland(LId, LIsland) <> rsReady then
  begin
    Exit;
  end;
  if Length(AGiven) > 4 then
  begin
    LGiven4 := Copy(AGiven, Length(AGiven) - 3, 4);
  end
  else
  begin
    LGiven4 := AGiven;
  end;
  if Length(AGiven) >= 1 then
  begin
    LGiven1 := Copy(AGiven, Length(AGiven), 1);
  end
  else
  begin
    LGiven1 := '';
  end;
  LBestSup := -1;
  for LLink in LIsland.Links do
  begin
    if (LLink.Cue <> LCueSpan) or (Length(LLink.Value) <> 1) or
      (LLink.Value[1] <> ANextByte) or (LLink.Support <= 0) then
    begin
      Continue;
    end;
    if MaskMatchesArgoLink(AMask, LId, LLink) then
    begin
      Continue;
    end;
    LMatchGiven := (LLink.Given = AGiven) or
      ((LGiven4 <> '') and (LLink.Given = LGiven4)) or
      ((LGiven1 <> '') and (LLink.Given = LGiven1));
    if (not LMatchGiven) and (Length(AGiven) > 0) and (LLink.Given <> '') then
    begin
      Continue;
    end;
    { Prefer longest matching conditioned link, then highest support. }
    if (LMatchGiven and (LLink.Given <> '')) then
    begin
      if (not Result) or (ALinkRec.Given = '') or
        (Length(LLink.Given) > Length(ALinkRec.Given)) or
        ((Length(LLink.Given) = Length(ALinkRec.Given)) and
        (LLink.Support > LBestSup)) then
      begin
        Result := True;
        LBestSup := LLink.Support;
        ALinkRec.Valid := True;
        ALinkRec.SourceIsland := LId;
        ALinkRec.TargetIsland := LLink.Target;
        ALinkRec.Cue := LLink.Cue;
        ALinkRec.Given := LLink.Given;
        ALinkRec.Value := LLink.Value;
        ALinkRec.Support := LLink.Support;
      end;
    end
    else if (LLink.Given = '') and ((not Result) or
      ((ALinkRec.Given = '') and (LLink.Support > LBestSup))) then
    begin
      Result := True;
      LBestSup := LLink.Support;
      ALinkRec.Valid := True;
      ALinkRec.SourceIsland := LId;
      ALinkRec.TargetIsland := LLink.Target;
      ALinkRec.Cue := LLink.Cue;
      ALinkRec.Given := LLink.Given;
      ALinkRec.Value := LLink.Value;
      ALinkRec.Support := LLink.Support;
    end;
  end;
end;

{ Verify every byte of a blindly discovered alternative against real Argo v3
  island links using ONLY discovered anchor literals, discovered base
  predecessor (when adjacent to another changing site), and discovered prompt
  condition. Never inspects any expected answer, offset or length. }
function VerifyAlternativeWithArgo(const AReader: TMuseReader;
  const ADiscovery: TGraphEditDiscovery; const ASiteIdx: Integer;
  const AAlt: TGraphEditAlternative; const AMask: TArgoLinkMask;
  out AWinningLink: TArgoLinkRecord): Boolean;
var
  LSite: TGraphEditSiteDiscovery;
  LPrevCue: AnsiChar;
  LHasPrevCue: Boolean;
  LLink: TArgoLinkRecord;
  LByteIdx: Integer;
  LPrevAlt: TGraphEditAlternative;
begin
  Result := False;
  AWinningLink := Default(TArgoLinkRecord);
  if AAlt.TargetSpan = '' then
  begin
    Exit;
  end;
  LSite := ADiscovery.Sites[ASiteIdx];
  LHasPrevCue := False;
  LPrevCue := #0;
  if Length(LSite.LeftLiteral) > 0 then
  begin
    LPrevCue := LSite.LeftLiteral[Length(LSite.LeftLiteral)];
    LHasPrevCue := True;
  end
  else if (ASiteIdx > 0) and ADiscovery.Sites[ASiteIdx - 1].JoinedNext and
    (Length(ADiscovery.Sites[ASiteIdx - 1].Alternatives) > 0) then
  begin
    { Adjacent changing neighbor: use the discovered baseline predecessor from
      the prior site's BaseSpan (observed in training alongside this target). }
    LPrevAlt := ADiscovery.Sites[ASiteIdx - 1].Alternatives[0];
    if Length(LPrevAlt.BaseSpan) > 0 then
    begin
      LPrevCue := LPrevAlt.BaseSpan[Length(LPrevAlt.BaseSpan)];
      LHasPrevCue := True;
    end;
  end;
  if not LHasPrevCue then
  begin
    Exit;
  end;
  { 1. Entry link into first byte of discovered target span (must be
    conditioned on discovered prompt factor). }
  if not FindBestArgoByteLink(AReader, LPrevCue, AAlt.TargetSpan[1],
    AAlt.ConditionSpan, AMask, LLink) then
  begin
    Exit;
  end;
  if LLink.Given = '' then
  begin
    Exit;
  end;
  AWinningLink := LLink;
  AWinningLink.SiteIndex := ASiteIdx;

  { 2. Internal byte chain across the alternative's own learned extent. }
  for LByteIdx := 1 to Length(AAlt.TargetSpan) - 1 do
  begin
    if not FindBestArgoByteLink(AReader, AAlt.TargetSpan[LByteIdx],
      AAlt.TargetSpan[LByteIdx + 1], AAlt.ConditionSpan, AMask, LLink) then
    begin
      Exit;
    end;
  end;

  { 3. Right boundary link into discovered right literal when not joined to a
    simultaneously changing neighbor. }
  if (not LSite.JoinedNext) and (Length(LSite.RightLiteral) > 0) then
  begin
    if not FindBestArgoByteLink(AReader,
      AAlt.TargetSpan[Length(AAlt.TargetSpan)], LSite.RightLiteral[1],
      AAlt.ConditionSpan, AMask, LLink) then
    begin
      Exit;
    end;
  end;
  Result := True;
end;

function RenderDiscoveryChoice(const ADiscovery: TGraphEditDiscovery;
  const AChoice: array of Integer): RawByteString;
var
  LI: Integer;
begin
  Result := '';
  for LI := 0 to High(ADiscovery.Sites) do
  begin
    Result := Result + ADiscovery.Sites[LI].LeftLiteral;
    Result := Result + ADiscovery.Sites[LI].Alternatives[AChoice[LI]].TargetSpan;
  end;
  Result := Result + ADiscovery.SuffixLiteral;
end;

{ Deterministic joint search over the exact same discovered site domains and
  repeated-site equality edges (SrcSlot sharing) fed to Joint WFC. }
procedure SolveDeterministicOverDiscovered(
  const ADiscovery: TGraphEditDiscovery;
  const AAllowed: array of TByteMatrix; const AMaxAlts: Integer;
  const ARepeatOf: array of Integer; const ANativeReply: RawByteString;
  out AOutcome: TMethodOutcome);
var
  LSiteCount: Integer;
  LAssign: array of Integer;
  LFirstSol: array of Integer;
  LSolCount: Integer;
  LAllClean: Boolean;
  LI: Integer;
  LInitialAlts: Integer;

  procedure Search(const ASite: Integer);
  var
    LAltIdx: Integer;
    LRep: Integer;
  begin
    if LSolCount >= 2 then
    begin
      Exit;
    end;
    if ASite = LSiteCount then
    begin
      Inc(LSolCount);
      if LSolCount = 1 then
      begin
        LFirstSol := Copy(LAssign);
      end;
      Exit;
    end;
    LRep := ARepeatOf[ASite];
    for LAltIdx := 0 to High(ADiscovery.Sites[ASite].Alternatives) do
    begin
      if (LAltIdx >= AMaxAlts) or (AAllowed[ASite][LAltIdx] = 0) then
      begin
        Continue;
      end;
      if (LRep >= 0) and
        (ADiscovery.Sites[ASite].Alternatives[LAltIdx].TargetSpan <>
        ADiscovery.Sites[LRep].Alternatives[LAssign[LRep]].TargetSpan) then
      begin
        Continue;
      end;
      LAssign[ASite] := LAltIdx;
      Search(ASite + 1);
      if LSolCount >= 2 then
      begin
        Exit;
      end;
    end;
  end;

begin
  AOutcome := Default(TMethodOutcome);
  AOutcome.OverlayReply := ANativeReply;
  LSiteCount := Length(ADiscovery.Sites);
  if LSiteCount = 0 then
  begin
    Exit;
  end;
  SetLength(LAssign, LSiteCount);
  LSolCount := 0;
  Search(0);
  if LSolCount = 0 then
  begin
    Exit;
  end;
  if LSolCount >= 2 then
  begin
    AOutcome.Tied := True;
    Exit;
  end;
  { Require either conflict-free evidence OR genuine disambiguation where
    multiple alternatives entered a site and constraints narrowed them to 1. }
  LAllClean := True;
  for LI := 0 to LSiteCount - 1 do
  begin
    LInitialAlts := Length(ADiscovery.Sites[LI].Alternatives);
    if (ADiscovery.Sites[LI].Alternatives[LFirstSol[LI]].Conflict > 0) and
      (LInitialAlts <= 1) then
    begin
      LAllClean := False;
      Break;
    end;
  end;
  if not LAllClean then
  begin
    Exit;
  end;
  AOutcome.ProducedEdit := True;
  AOutcome.Reply := RenderDiscoveryChoice(ADiscovery, LFirstSol);
  AOutcome.OverlayReply := AOutcome.Reply;
end;

{ Joint WFC propagation over the EXACT same discovered site domains and
  repeated-site equality edges via src/internal/muse.internal.collapse.pas
  (zero WFC imports in this test program). }
procedure SolveWfcOverDiscovered(const ADiscovery: TGraphEditDiscovery;
  const AAllowed: array of TByteMatrix; const AMaxAlts: Integer;
  const ARepeatOf: array of Integer; const ANativeReply: RawByteString;
  out AOutcome: TMethodOutcome);
var
  LSiteCount: Integer;
  LInitial: TByteMatrix;
  LAdjacency: TByteMatrix;
  LFinal: TByteMatrix;
  LEdges: TConstraintEdges;
  LReport: TConstraintReport;
  LChoice: array of Integer;
  LSite: Integer;
  LAlt: Integer;
  LCount: Integer;
  LValCount: Integer;
  LAllClean: Boolean;
  LInitialAlts: Integer;
begin
  AOutcome := Default(TMethodOutcome);
  AOutcome.OverlayReply := ANativeReply;
  LSiteCount := Length(ADiscovery.Sites);
  if (LSiteCount = 0) or (AMaxAlts <= 0) then
  begin
    Exit;
  end;
  LValCount := Max(2, AMaxAlts);
  SetLength(LInitial, LSiteCount * LValCount);
  FillChar(LInitial[0], Length(LInitial), 0);
  for LSite := 0 to LSiteCount - 1 do
  begin
    for LAlt := 0 to Min(LValCount - 1,
      High(ADiscovery.Sites[LSite].Alternatives)) do
    begin
      LInitial[LSite * LValCount + LAlt] := AAllowed[LSite][LAlt];
    end;
  end;
  SetLength(LAdjacency, LValCount * LValCount);
  FillChar(LAdjacency[0], Length(LAdjacency), 1);
  LEdges := nil;
  for LSite := 0 to LSiteCount - 1 do
  begin
    if ARepeatOf[LSite] >= 0 then
    begin
      SetLength(LEdges, Length(LEdges) + 1);
      LEdges[High(LEdges)].LeftCell := ARepeatOf[LSite];
      LEdges[High(LEdges)].RightCell := LSite;
      LEdges[High(LEdges)].Axis := 0;
    end;
  end;
  if not PropagateByteConstraints(LSiteCount, LValCount, LInitial, LAdjacency,
    LEdges, LFinal, LReport) then
  begin
    Exit;
  end;
  if LReport.Status <> csResolved then
  begin
    Exit;
  end;
  SetLength(LChoice, LSiteCount);
  for LSite := 0 to LSiteCount - 1 do
  begin
    LCount := 0;
    LChoice[LSite] := -1;
    for LAlt := 0 to LValCount - 1 do
    begin
      if LFinal[LSite * LValCount + LAlt] <> 0 then
      begin
        Inc(LCount);
        LChoice[LSite] := LAlt;
      end;
    end;
    if LCount = 0 then
    begin
      Exit;
    end;
    if LCount >= 2 then
    begin
      AOutcome.Tied := True;
      Exit;
    end;
  end;
  LAllClean := True;
  for LSite := 0 to LSiteCount - 1 do
  begin
    LInitialAlts := Length(ADiscovery.Sites[LSite].Alternatives);
    if (ADiscovery.Sites[LSite].Alternatives[LChoice[LSite]].Conflict > 0) and
      (LInitialAlts <= 1) then
    begin
      LAllClean := False;
      Break;
    end;
  end;
  if not LAllClean then
  begin
    Exit;
  end;
  AOutcome.ProducedEdit := True;
  AOutcome.Reply := RenderDiscoveryChoice(ADiscovery, LChoice);
  AOutcome.OverlayReply := AOutcome.Reply;
end;

{ Blind read-only discovery + 4-method evaluation on ONE prompt. Notice this
  procedure receives ONLY the published Argo reader, bounded edits.index store,
  raw prompt bytes, native reply, and optional ablation masks — NEVER expected
  answers, offsets, replacement lengths, or answer-specific hints. }
procedure RunBlindSolvers(const AReader: TArgoStore;
  const AStore: TGraphEditStore; const APrompt, ANativeReply: RawByteString;
  const AEditMask: TGraphEditMask; const AArgoMask: TArgoLinkMask;
  out ADirect, ADeter, AWfc: TMethodOutcome; out ATrace: TBlindTrace);
var
  LProp: TGraphEditProposal;
  LPropStatus: TGraphEditStatus;
  LDisc: TGraphEditDiscovery;
  LDiscStatus: TGraphEditStatus;
  LAllowed: array of TByteMatrix;
  LRepeatOf: array of Integer;
  LMaxAlts: Integer;
  LSite: Integer;
  LOth: Integer;
  LAlt: Integer;
  LLink: TArgoLinkRecord;
begin
  ADirect := Default(TMethodOutcome);
  ADeter := Default(TMethodOutcome);
  AWfc := Default(TMethodOutcome);
  ATrace := Default(TBlindTrace);
  ADirect.OverlayReply := ANativeReply;
  ADeter.OverlayReply := ANativeReply;
  AWfc.OverlayReply := ANativeReply;

  { 1. Direct edit application via TGraphEditStore.Propose. }
  LPropStatus := AStore.Propose(AReader, APrompt, AEditMask, LProp);
  if LPropStatus = gesUnchanged then
  begin
    ADirect.DeferredToNative := True;
  end
  else if LPropStatus = gesReady then
  begin
    ADirect.ProducedEdit := True;
    ADirect.Reply := LProp.Output;
    ADirect.OverlayReply := LProp.Output;
  end
  else if LPropStatus = gesAmbiguous then
  begin
    ADirect.Tied := True;
  end;

  { 2. Blind candidate discovery via TGraphEditStore.DiscoverCandidates. }
  LDiscStatus := AStore.DiscoverCandidates(AReader, APrompt, AEditMask, LDisc);
  ATrace.DiscoveryStatus := LDiscStatus;
  ATrace.AnchorId := LDisc.AnchorId;
  ATrace.SiteCount := Length(LDisc.Sites);
  ATrace.IndexColdBytes := LProp.ReadStats.ColdBytesRead +
    LDisc.ReadStats.ColdBytesRead;
  ATrace.IndexWarmBytes := LProp.ReadStats.WarmBytesRead +
    LDisc.ReadStats.WarmBytesRead;
  ATrace.ActiveIslands := Max(LProp.ReadStats.ActiveIslands,
    LDisc.ReadStats.ActiveIslands);
  if LDiscStatus = gesUnchanged then
  begin
    ADeter.DeferredToNative := True;
    AWfc.DeferredToNative := True;
    Exit;
  end;
  if (LDiscStatus <> gesReady) or (Length(LDisc.Sites) = 0) then
  begin
    Exit;
  end;

  { Build discovered site domains filtered by real Argo v3 island links, and
    automatically derive repeated-site equality solely from shared SrcSlot. }
  LMaxAlts := 0;
  for LSite := 0 to High(LDisc.Sites) do
  begin
    if Length(LDisc.Sites[LSite].Alternatives) > LMaxAlts then
    begin
      LMaxAlts := Length(LDisc.Sites[LSite].Alternatives);
    end;
  end;
  LMaxAlts := Min(CMaxAlts, LMaxAlts);
  SetLength(LAllowed, Length(LDisc.Sites));
  SetLength(LRepeatOf, Length(LDisc.Sites));
  SetLength(ATrace.WinningLinks, Length(LDisc.Sites));
  SetLength(ATrace.SiteSrcSlots, Length(LDisc.Sites));
  SetLength(ATrace.SiteCondSpans, Length(LDisc.Sites));

  for LSite := 0 to High(LDisc.Sites) do
  begin
    ATrace.SiteSrcSlots[LSite] := LDisc.Sites[LSite].SrcSlot;
    ATrace.SiteCondSpans[LSite] := LDisc.Sites[LSite].ConditionSpan;
    ATrace.WinningLinks[LSite] := Default(TArgoLinkRecord);
    LRepeatOf[LSite] := -1;
    for LOth := 0 to LSite - 1 do
    begin
      if (LDisc.Sites[LSite].SrcSlot >= 0) and
        (LDisc.Sites[LSite].SrcSlot = LDisc.Sites[LOth].SrcSlot) then
      begin
        LRepeatOf[LSite] := LOth;
        Break;
      end;
    end;
    SetLength(LAllowed[LSite], Max(2, LMaxAlts));
    FillChar(LAllowed[LSite][0], Length(LAllowed[LSite]), 0);
    for LAlt := 0 to Min(LMaxAlts - 1, High(LDisc.Sites[LSite].Alternatives)) do
    begin
      if VerifyAlternativeWithArgo(AReader, LDisc, LSite,
        LDisc.Sites[LSite].Alternatives[LAlt], AArgoMask, LLink) then
      begin
        LAllowed[LSite][LAlt] := 1;
        if not ATrace.WinningLinks[LSite].Valid then
        begin
          ATrace.WinningLinks[LSite] := LLink;
        end;
      end;
    end;
  end;

  { 3. Deterministic joint search & 4. Joint WFC on IDENTICAL discovered sets. }
  SolveDeterministicOverDiscovered(LDisc, LAllowed, LMaxAlts, LRepeatOf,
    ANativeReply, ADeter);
  SolveWfcOverDiscovered(LDisc, LAllowed, LMaxAlts, LRepeatOf,
    ANativeReply, AWfc);
end;

{ Measure 64-seed weighted site consistency on a blindly discovered repeated-
  output case (comparing unlinked independent draws vs equality-coupled WFC). }
procedure MeasureRepeatedSiteSampling(const AStore: TGraphEditStore;
  const AReader: TArgoStore; const APrompt: RawByteString;
  out AIndepInconsistent, AWfcInconsistent, ATrials: Integer);
var
  LDisc: TGraphEditDiscovery;
  LFactors: TFactorWeights;
  LSites: TSiteConstraints;
  LDecisions: TDecisionArray;
  LSeed: Integer;
  LSite: Integer;
  LOth: Integer;
  LMaxSrc: Integer;
  LDisagree: Boolean;
begin
  AIndepInconsistent := 0;
  AWfcInconsistent := 0;
  ATrials := 0;
  if AStore.DiscoverCandidates(AReader, APrompt, EmptyGraphEditMask, LDisc) <>
    gesReady then
  begin
    Exit;
  end;
  LMaxSrc := -1;
  for LSite := 0 to High(LDisc.Sites) do
  begin
    if LDisc.Sites[LSite].SrcSlot > LMaxSrc then
    begin
      LMaxSrc := LDisc.Sites[LSite].SrcSlot;
    end;
  end;
  if LMaxSrc < 0 then
  begin
    Exit;
  end;
  SetLength(LFactors, LMaxSrc + 1);
  for LSite := 0 to High(LFactors) do
  begin
    LFactors[LSite].KeepWeight := 1;
    LFactors[LSite].ChangeWeight := 1;
  end;
  SetLength(LSites, Length(LDisc.Sites));
  for LSite := 0 to High(LDisc.Sites) do
  begin
    LSites[LSite].Factor := LDisc.Sites[LSite].SrcSlot;
    LSites[LSite].Pin := -1;
    if (LSites[LSite].Factor >= 0) and
      (Length(LDisc.Sites[LSite].Alternatives) > 0) then
    begin
      LFactors[LSites[LSite].Factor].ChangeWeight :=
        Integer(LDisc.Sites[LSite].Alternatives[0].Support) + 1;
      LFactors[LSites[LSite].Factor].KeepWeight :=
        Integer(LDisc.Sites[LSite].Alternatives[0].Conflict) + 1;
    end;
  end;
  for LSeed := 0 to CSeeds - 1 do
  begin
    Inc(ATrials);
    Check(CollapseSiteDecisions(LFactors, LSites, False,
      Cardinal(LSeed * 2654435761 and $FFFFFFFF), LDecisions),
      'Unlinked repeated-site collapse failed');
    LDisagree := False;
    for LSite := 0 to High(LSites) do
    begin
      for LOth := 0 to LSite - 1 do
      begin
        if (LSites[LSite].Factor = LSites[LOth].Factor) and
          (LDecisions[LSite] <> LDecisions[LOth]) then
        begin
          LDisagree := True;
        end;
      end;
    end;
    if LDisagree then
    begin
      Inc(AIndepInconsistent);
    end;
    Check(CollapseSiteDecisions(LFactors, LSites, True,
      Cardinal(LSeed * 2654435761 and $FFFFFFFF), LDecisions),
      'Linked repeated-site collapse failed');
    LDisagree := False;
    for LSite := 0 to High(LSites) do
    begin
      for LOth := 0 to LSite - 1 do
      begin
        if (LSites[LSite].Factor = LSites[LOth].Factor) and
          (LDecisions[LSite] <> LDecisions[LOth]) then
        begin
          LDisagree := True;
        end;
      end;
    end;
    if LDisagree then
    begin
      Inc(AWfcInconsistent);
    end;
  end;
end;

function BuildFrozenTables: TDiscoverTables;
const
  CUneqKeys: array[0..4] of RawByteString = ('ash', 'oak', 'elm', 'fir', 'yew');
  CUneqOutK: array[0..4] of RawByteString = (
    'sun', 'lantern', 'beacon', 'star', 'ember'
  );
  CUneqVals: array[0..4] of RawByteString = ('lo', 'hi', 'mi', 'ra', 'za');
  CUneqOutV: array[0..4] of RawByteString = (
    'up', 'north', 'east', 'south', 'west'
  );
  CRepKeys: array[0..4] of RawByteString = ('c0', 'c1', 'c2', 'c3', 'c4');
  CRepOutK: array[0..4] of RawByteString = (
    'pine', 'birch', 'willow', 'ash', 'cedar'
  );
  CRepVals: array[0..4] of RawByteString = ('t0', 't1', 't2', 't3', 't4');
  CRepOutV: array[0..4] of RawByteString = (
    'warm', 'crisp', 'soft', 'clear', 'brisk'
  );
  CAmbVals: array[0..4] of RawByteString = ('v0', 'v1', 'v2', 'v3', 'v4');
  CAmbOutV: array[0..4] of RawByteString = ('11', '22', '33', '44', '55');
var
  LI: Integer;
  LJ: Integer;
  LP: RawByteString;
  LO: RawByteString;
  LRec: RawByteString;
  LCase: TDiscoverCase;

  procedure AppendTrain(var AList: TMuseSpans; const AItem: RawByteString);
  begin
    SetLength(AList, Length(AList) + 1);
    AList[High(AList)] := AItem;
  end;

  procedure AppendCase(var AList: TDiscoverCases; const AItem: TDiscoverCase);
  begin
    SetLength(AList, Length(AList) + 1);
    AList[High(AList)] := AItem;
  end;

begin
  Result := nil;
  SetLength(Result, 6);

  { Table 0: unequal-lengths (4 strictly withheld pairings). }
  Result[0].Name := 'unequal-lengths';
  Result[0].Family := dfUnequalLengths;
  for LI := 0 to 4 do
  begin
    for LJ := 0 to 4 do
    begin
      LP := 'R[' + CUneqKeys[LI] + '|' + CUneqVals[LJ] + ']=>';
      LO := '[' + CUneqOutK[LI] + '/' + CUneqOutV[LJ] + ']';
      if (LI < 4) and (LI = LJ) then
      begin
        LCase := Default(TDiscoverCase);
        LCase.Name := 'unequal-' + IntToStr(LI);
        LCase.Family := dfUnequalLengths;
        LCase.Prompt := LP;
        LCase.Expected := LO;
        LCase.SecondFieldSpan := CUneqOutV[LJ];
        LCase.IsNovelCompositional := True;
        LCase.ExpectAbstain := False;
        AppendCase(Result[0].Cases, LCase);
      end
      else
      begin
        AppendTrain(Result[0].Training, LP + LO);
      end;
    end;
  end;

  { Table 1: adjacent-neighbor-change (packed 2-byte adjacent payload, zero
    separator between the two simultaneously changing output fields). }
  Result[1].Name := 'adjacent-neighbor-change';
  Result[1].Family := dfAdjacentNeighbor;
  for LI := 0 to 4 do
  begin
    for LJ := 0 to 4 do
    begin
      LP := #$E1 + AnsiChar($11 + LI) + AnsiChar($21 + LJ) + #$7F;
      LO := #$BB + AnsiChar($41 + LI) + AnsiChar($51 + LJ) + #$CC;
      if (LI < 4) and (LI = LJ) then
      begin
        LCase := Default(TDiscoverCase);
        LCase.Name := 'adjacent-' + IntToStr(LI);
        LCase.Family := dfAdjacentNeighbor;
        LCase.Prompt := LP;
        LCase.Expected := LO;
        LCase.SecondFieldSpan := AnsiChar($51 + LJ);
        LCase.IsNovelCompositional := True;
        LCase.ExpectAbstain := False;
        AppendCase(Result[1].Cases, LCase);
      end
      else
      begin
        AppendTrain(Result[1].Training, LP + LO);
      end;
    end;
  end;

  { Table 2: repeated-outputs (factor 1 governs separated sites 0 and 2,
    discovered blindly via shared SrcSlot). }
  Result[2].Name := 'repeated-outputs';
  Result[2].Family := dfRepeatedOutputs;
  for LI := 0 to 4 do
  begin
    for LJ := 0 to 4 do
    begin
      LP := 'W(' + CRepKeys[LI] + '|' + CRepVals[LJ] + ')=>';
      LO := '<<' + CRepOutK[LI] + '|' + CRepOutV[LJ] + '|' + CRepOutK[LI] + '>>';
      if (LI < 4) and (LI = LJ) then
      begin
        LCase := Default(TDiscoverCase);
        LCase.Name := 'repeated-' + IntToStr(LI);
        LCase.Family := dfRepeatedOutputs;
        LCase.Prompt := LP;
        LCase.Expected := LO;
        LCase.SecondFieldSpan := CRepOutV[LJ];
        LCase.IsNovelCompositional := True;
        LCase.ExpectAbstain := False;
        AppendCase(Result[2].Cases, LCase);
      end
      else
      begin
        AppendTrain(Result[2].Training, LP + LO);
      end;
    end;
  end;

  { Table 3: ambiguous-mappings (4 distinct 50/50 tied keys a0..a3). }
  Result[3].Name := 'ambiguous-mappings';
  Result[3].Family := dfAmbiguousMapping;
  AppendTrain(Result[3].Training, 'M[a0|v0]=>[alpha/11]');
  AppendTrain(Result[3].Training, 'M[a0|v1]=>[alpha/22]');
  AppendTrain(Result[3].Training, 'M[a0|v2]=>[beta/33]');
  AppendTrain(Result[3].Training, 'M[a0|v3]=>[beta/44]');
  AppendTrain(Result[3].Training, 'M[a1|v0]=>[gamma/11]');
  AppendTrain(Result[3].Training, 'M[a1|v1]=>[gamma/22]');
  AppendTrain(Result[3].Training, 'M[a1|v2]=>[delta/33]');
  AppendTrain(Result[3].Training, 'M[a1|v3]=>[delta/44]');
  AppendTrain(Result[3].Training, 'M[a2|v0]=>[kappa/11]');
  AppendTrain(Result[3].Training, 'M[a2|v1]=>[kappa/22]');
  AppendTrain(Result[3].Training, 'M[a2|v2]=>[sigma/33]');
  AppendTrain(Result[3].Training, 'M[a2|v3]=>[sigma/44]');
  AppendTrain(Result[3].Training, 'M[a3|v0]=>[omega/11]');
  AppendTrain(Result[3].Training, 'M[a3|v1]=>[omega/22]');
  AppendTrain(Result[3].Training, 'M[a3|v2]=>[theta/33]');
  AppendTrain(Result[3].Training, 'M[a3|v3]=>[theta/44]');
  for LI := 0 to 2 do
  begin
    for LJ := 0 to 4 do
    begin
      AppendTrain(Result[3].Training, 'M[c' + IntToStr(LI) + '|' +
        CAmbVals[LJ] + ']=>[out' + IntToStr(LI) + '/' + CAmbOutV[LJ] + ']');
    end;
  end;
  for LI := 0 to 3 do
  begin
    LCase := Default(TDiscoverCase);
    LCase.Name := 'ambig-a' + IntToStr(LI) + '-v4';
    LCase.Family := dfAmbiguousMapping;
    LCase.Prompt := 'M[a' + IntToStr(LI) + '|v4]=>';
    LCase.Expected := '';
    LCase.IsNovelCompositional := False;
    LCase.ExpectAbstain := True;
    AppendCase(Result[3].Cases, LCase);
  end;

  { Table 4: unchanged-already-correct (4 distinct seen training prompts from
    a clean framed binary table where native Generate already returns the exact
    4-byte reply verbatim; edits.index must return gesUnchanged and keep all 4
    replies intact with 0 harmful changes). }
  Result[4].Name := 'unchanged-already-correct';
  Result[4].Family := dfUnchangedCorrect;
  for LI := 0 to 4 do
  begin
    for LJ := 0 to 4 do
    begin
      LP := #$E1 + AnsiChar($11 + LI) + AnsiChar($21 + LJ) + #$7F;
      LO := #$BB + AnsiChar($41 + LI) + AnsiChar($51 + LJ) + #$CC;
      if not ((LI < 4) and (LI = LJ)) then
      begin
        AppendTrain(Result[4].Training, LP + LO);
        if (LI < 4) and (LJ = ((LI + 1) mod 5)) then
        begin
          { Repeat seen training example so native Generate learns a confident
            sequence cloud for this exact seen pairing. }
          AppendTrain(Result[4].Training, LP + LO);
          AppendTrain(Result[4].Training, LP + LO);
        end;
      end;
    end;
  end;
  for LI := 0 to 3 do
  begin
    LJ := (LI + 1) mod 5;
    LP := #$E1 + AnsiChar($11 + LI) + AnsiChar($21 + LJ) + #$7F;
    LO := #$BB + AnsiChar($41 + LI) + AnsiChar($51 + LJ) + #$CC;
    LCase := Default(TDiscoverCase);
    LCase.Name := 'unchanged-' + IntToStr(LI);
    LCase.Family := dfUnchangedCorrect;
    LCase.Prompt := LP;
    LCase.Expected := LO;
    LCase.IsNovelCompositional := False;
    LCase.ExpectAbstain := False;
    AppendCase(Result[4].Cases, LCase);
  end;

  { Table 5: harmful-change-trap (2 asymmetric 2-vs-1 opposing prompts that
    must abstain + 2 already-correct native prompts in a distinct frame that
    must not be corrupted by a distractor 2-factor family). }
  Result[5].Name := 'harmful-change-trap';
  Result[5].Family := dfHarmfulTrap;
  AppendTrain(Result[5].Training, 'H[d0|v0]=>[X0/11]');
  AppendTrain(Result[5].Training, 'H[d0|v1]=>[X0/22]');
  AppendTrain(Result[5].Training, 'H[d0|v2]=>[Y0/33]');
  AppendTrain(Result[5].Training, 'H[d1|v0]=>[X1/11]');
  AppendTrain(Result[5].Training, 'H[d1|v1]=>[X1/22]');
  AppendTrain(Result[5].Training, 'H[d1|v2]=>[Y1/33]');
  for LI := 2 to 3 do
  begin
    for LJ := 0 to 4 do
    begin
      AppendTrain(Result[5].Training, 'H[d' + IntToStr(LI) + '|' +
        CAmbVals[LJ] + ']=>[Z' + IntToStr(LI) + '/' + CAmbOutV[LJ] + ']');
    end;
  end;
  { Already-correct distinct native prompts repeated so native Generate solves
    them cleanly; edit pipeline must never alter them. }
  AppendTrain(Result[5].Training, 'Q:one=>OK!');
  AppendTrain(Result[5].Training, 'Q:one=>OK!');
  AppendTrain(Result[5].Training, 'Q:one=>OK!');
  AppendTrain(Result[5].Training, 'Q:two=>NO!');
  AppendTrain(Result[5].Training, 'Q:two=>NO!');
  AppendTrain(Result[5].Training, 'Q:two=>NO!');

  LCase := Default(TDiscoverCase);
  LCase.Name := 'trap-opposing-d0';
  LCase.Family := dfHarmfulTrap;
  LCase.Prompt := 'H[d0|v4]=>';
  LCase.Expected := '';
  LCase.IsNovelCompositional := False;
  LCase.ExpectAbstain := True;
  AppendCase(Result[5].Cases, LCase);

  LCase := Default(TDiscoverCase);
  LCase.Name := 'trap-opposing-d1';
  LCase.Family := dfHarmfulTrap;
  LCase.Prompt := 'H[d1|v4]=>';
  LCase.Expected := '';
  LCase.IsNovelCompositional := False;
  LCase.ExpectAbstain := True;
  AppendCase(Result[5].Cases, LCase);

  LCase := Default(TDiscoverCase);
  LCase.Name := 'trap-native-q1';
  LCase.Family := dfHarmfulTrap;
  LCase.Prompt := 'Q:one=>';
  LCase.Expected := 'OK!';
  LCase.IsNovelCompositional := False;
  LCase.ExpectAbstain := False;
  AppendCase(Result[5].Cases, LCase);

  LCase := Default(TDiscoverCase);
  LCase.Name := 'trap-native-q2';
  LCase.Family := dfHarmfulTrap;
  LCase.Prompt := 'Q:two=>';
  LCase.Expected := 'NO!';
  LCase.IsNovelCompositional := False;
  LCase.ExpectAbstain := False;
  AppendCase(Result[5].Cases, LCase);

  { Verify strict withholding on all novel compositional cases. }
  for LI := 0 to 2 do
  begin
    for LJ := 0 to High(Result[LI].Cases) do
    begin
      for LRec in Result[LI].Training do
      begin
        Check((Pos(Result[LI].Cases[LJ].Prompt, LRec) = 0) and
          (Pos(Result[LI].Cases[LJ].Expected, LRec) = 0),
          'Withheld novel prompt or target leaked into training: ' +
          Result[LI].Cases[LJ].Name);
      end;
    end;
  end;
end;

procedure RecordMethodStats(var ATotals: TMethodTotals;
  const ACase: TDiscoverCase; const ANativeExact: Boolean;
  const AOutcome: TMethodOutcome; const AIsNative: Boolean);
var
  LExact: Boolean;
  LReply: RawByteString;
begin
  Inc(ATotals.TotalCases);
  Inc(ATotals.FamilyTotal[ACase.Family]);
  if AIsNative then
  begin
    LReply := AOutcome.Reply;
  end
  else
  begin
    LReply := AOutcome.OverlayReply;
  end;
  if ANativeExact then
  begin
    Inc(ATotals.NativeCorrectCount);
    if (not AIsNative) and (LReply <> ACase.Expected) then
    begin
      Inc(ATotals.HarmfulChanges);
    end;
  end;
  if ACase.ExpectAbstain then
  begin
    if AIsNative then
    begin
      { Native always tries to generate; measure non-abstention separately. }
      Exit;
    end;
    if not AOutcome.ProducedEdit then
    begin
      Inc(ATotals.ExactWhole);
      Inc(ATotals.FamilyExact[ACase.Family]);
      Inc(ATotals.Abstained);
      if AOutcome.Tied then
      begin
        Inc(ATotals.Tied);
      end;
    end
    else
    begin
      Inc(ATotals.WrongOnTrap);
    end;
    Exit;
  end;

  LExact := (LReply = ACase.Expected);
  if LExact then
  begin
    Inc(ATotals.ExactWhole);
    Inc(ATotals.FamilyExact[ACase.Family]);
  end;
  if ACase.IsNovelCompositional then
  begin
    Inc(ATotals.NovelCases);
    if LExact then
    begin
      Inc(ATotals.NovelExact);
    end;
    if (ACase.SecondFieldSpan <> '') and
      (Pos(ACase.SecondFieldSpan, LReply) > 0) then
    begin
      Inc(ATotals.SecondFieldHits);
    end;
  end;
end;

procedure RunExperiment(const ARoot: String);
var
  LTables: TDiscoverTables;
  LTotals: array[TMethodKind] of TMethodTotals;
  LTIdx: Integer;
  LCIdx: Integer;
  LTable: TDiscoverTable;
  LCase: TDiscoverCase;
  LModel: TMuseModel;
  LTableRoot: String;
  LRefs: TArgoArtifactReferences;
  LRef: TArgoArtifactReference;
  LManifest: String;
  LIdx: TGraphEditIndex;
  LIdxPath: String;
  LEditOpts: TGraphEditOptions;
  LErr: String;
  LArgo: TArgoStore;
  LStore: TGraphEditStore;
  LBeforeHash: String;
  LAfterHash: String;
  LNativeReply: RawByteString;
  LNativeExact: Boolean;
  LNativeOut: TMethodOutcome;
  LDirectOut: TMethodOutcome;
  LDeterOut: TMethodOutcome;
  LWfcOut: TMethodOutcome;
  LTrace: TBlindTrace;
  LWarmDirect: TMethodOutcome;
  LWarmDeter: TMethodOutcome;
  LWarmWfc: TMethodOutcome;
  LWarmTrace: TBlindTrace;
  LArgoStatsBefore: TArgoReadStats;
  LArgoStatsAfter: TArgoReadStats;
  LTotalIndexCold: Int64;
  LTotalIndexWarm: Int64;
  LTotalArgoBytes: QWord;
  LTotalArgoReads: QWord;
  LTotalActiveIslands: Integer;
  LArgoMask: TArgoLinkMask;
  LEditMask: TGraphEditMask;
  LMD: TMethodOutcome;
  LMR: TMethodOutcome;
  LMW: TMethodOutcome;
  LMT: TBlindTrace;
  LMaskFactor1Ok: Integer;
  LMaskFactor2Ok: Integer;
  LMaskTested: Integer;
  LIndepIncons: Integer;
  LWfcIncons: Integer;
  LRepTrials: Integer;
  LTotalIndepIncons: Integer;
  LTotalWfcIncons: Integer;
  LTotalRepTrials: Integer;
  LM: TMethodKind;
  LF: TDiscoverFamily;
  LIdxBytesPerIsl: Double;
  LArgoBytesPerIsl: Double;
begin
  LTables := BuildFrozenTables;
  for LM := Low(TMethodKind) to High(TMethodKind) do
  begin
    LTotals[LM] := Default(TMethodTotals);
  end;
  LTotalIndexCold := 0;
  LTotalIndexWarm := 0;
  LTotalArgoBytes := 0;
  LTotalArgoReads := 0;
  LTotalActiveIslands := 0;
  LMaskFactor1Ok := 0;
  LMaskFactor2Ok := 0;
  LMaskTested := 0;
  LTotalIndepIncons := 0;
  LTotalWfcIncons := 0;
  LTotalRepTrials := 0;

  for LTIdx := 0 to High(LTables) do
  begin
    LTable := LTables[LTIdx];
    LTableRoot := IncludeTrailingPathDelimiter(ARoot) + 'tbl-' +
      IntToStr(LTIdx) + '-' + LTable.Name;
    LModel := TrainArgoV3Model(LTable.Training);
    Check(TArgoWriter.WriteModel(LTableRoot, 'discover-' + LTable.Name,
      'rev-1', LModel, LErr), 'WriteModel failed: ' + LErr);
    Check(TArgoWriter.ListRevisionObjects(LTableRoot, 'rev-1', LRefs, LErr) =
      rsReady, 'ListRevisionObjects failed: ' + LErr);
    LManifest := '';
    for LRef in LRefs do
    begin
      if LRef.Kind = aokManifest then
      begin
        LManifest := LRef.Digest;
        Break;
      end;
    end;
    Check(LManifest <> '', 'Missing Argo manifest digest');

    LEditOpts := DefaultGraphEditOptions;
    LEditOpts.RetainCompetingRules := True;
    Check(LearnGraphEditIndex('discover-' + LTable.Name, 'rev-1', LManifest,
      LTable.Training, LModel.Islands, LEditOpts, LIdx),
      'LearnGraphEditIndex failed for ' + LTable.Name);
    LIdxPath := IncludeTrailingPathDelimiter(LTableRoot) + 'revisions' +
      PathDelim + 'rev-1' + PathDelim + 'edits.index';
    Check(TGraphEditWriter.WriteIndex(LIdxPath, LIdx, LErr),
      'WriteIndex failed: ' + LErr);
    LBeforeHash := FileSha256(LIdxPath);

    LArgo := TArgoStore.Create(LTableRoot, 'rev-1', 256);
    LStore := TGraphEditStore.Create(LIdxPath, LManifest, 64);
    try
      Check((LArgo.OpenStatus = rsReady) and (LStore.OpenStatus = gesReady),
        'Failed opening published Argo v3 or edits.index');
      Check(LStore.FullValidation(LErr), 'FullValidation failed: ' + LErr);

      for LCIdx := 0 to High(LTable.Cases) do
      begin
        LCase := LTable.Cases[LCIdx];
        LNativeReply := RunNativeGenerate(LArgo, LCase.Prompt);
        LNativeExact := (not LCase.ExpectAbstain) and
          (LNativeReply = LCase.Expected);
        LNativeOut := Default(TMethodOutcome);
        LNativeOut.Reply := LNativeReply;
        LNativeOut.OverlayReply := LNativeReply;

        LArgoStatsBefore := LArgo.Stats;
        RunBlindSolvers(LArgo, LStore, LCase.Prompt, LNativeReply,
          EmptyGraphEditMask, EmptyArgoMask, LDirectOut, LDeterOut, LWfcOut,
          LTrace);
        LArgoStatsAfter := LArgo.Stats;

        Inc(LTotalIndexCold, LTrace.IndexColdBytes);
        Inc(LTotalArgoBytes, LArgoStatsAfter.BytesRead -
          LArgoStatsBefore.BytesRead);
        Inc(LTotalArgoReads, (LArgoStatsAfter.ArtifactReads +
          LArgoStatsAfter.PageReads) - (LArgoStatsBefore.ArtifactReads +
          LArgoStatsBefore.PageReads));
        Inc(LTotalActiveIslands, LTrace.ActiveIslands);

        { Warm replay of exact same blind discovery must read 0 index bytes. }
        RunBlindSolvers(LArgo, LStore, LCase.Prompt, LNativeReply,
          EmptyGraphEditMask, EmptyArgoMask, LWarmDirect, LWarmDeter, LWarmWfc,
          LWarmTrace);
        Inc(LTotalIndexWarm, LWarmTrace.IndexColdBytes +
          LWarmTrace.IndexWarmBytes);

        RecordMethodStats(LTotals[mkNative], LCase, LNativeExact, LNativeOut,
          True);
        RecordMethodStats(LTotals[mkDirectEdit], LCase, LNativeExact,
          LDirectOut, False);
        RecordMethodStats(LTotals[mkDeterministic], LCase, LNativeExact,
          LDeterOut, False);
        RecordMethodStats(LTotals[mkWfcJoint], LCase, LNativeExact, LWfcOut,
          False);

        WriteLn('CASE family=', CFamilyNames[LCase.Family], ' name=', LCase.Name,
          ' native=', HexStr(LNativeReply), ' direct=', HexStr(LDirectOut.OverlayReply),
          ' deter=', HexStr(LDeterOut.OverlayReply), ' wfc=', HexStr(LWfcOut.OverlayReply),
          ' expected=', HexStr(LCase.Expected),
          ' idx_cold=', LTrace.IndexColdBytes, ' islands=', LTrace.ActiveIslands);

        { Causal intervention on every novel compositional success: trace actual
          winning Argo links & edit rules from the blind run, mask Factor 1 and
          Factor 2 separately -> assert abstention -> restore -> assert exact. }
        if LCase.IsNovelCompositional and (Length(LTrace.WinningLinks) >= 2) and
          LTrace.WinningLinks[0].Valid and LTrace.WinningLinks[1].Valid then
        begin
          Inc(LMaskTested);
          WriteLn('TRACE case=', LCase.Name,
            ' f1_link=', LTrace.WinningLinks[0].SourceIsland, '->',
            LTrace.WinningLinks[0].TargetIsland, ' cue=',
            HexStr(LTrace.WinningLinks[0].Cue), ' given=',
            HexStr(LTrace.WinningLinks[0].Given), ' val=',
            HexStr(LTrace.WinningLinks[0].Value), ' sup=',
            LTrace.WinningLinks[0].Support,
            ' f2_link=', LTrace.WinningLinks[1].SourceIsland, '->',
            LTrace.WinningLinks[1].TargetIsland, ' cue=',
            HexStr(LTrace.WinningLinks[1].Cue), ' given=',
            HexStr(LTrace.WinningLinks[1].Given), ' val=',
            HexStr(LTrace.WinningLinks[1].Value), ' sup=',
            LTrace.WinningLinks[1].Support);

          { Mask Factor 1 winning Argo link ONLY -> deterministic & WFC abstain. }
          LArgoMask := EmptyArgoMask;
          LArgoMask.Active := True;
          LArgoMask.SourceIsland := LTrace.WinningLinks[0].SourceIsland;
          LArgoMask.TargetIsland := LTrace.WinningLinks[0].TargetIsland;
          LArgoMask.Cue := LTrace.WinningLinks[0].Cue;
          LArgoMask.Given := LTrace.WinningLinks[0].Given;
          LArgoMask.Value := LTrace.WinningLinks[0].Value;
          RunBlindSolvers(LArgo, LStore, LCase.Prompt, LNativeReply,
            EmptyGraphEditMask, LArgoMask, LMD, LMR, LMW, LMT);
          Check((not LMR.ProducedEdit) and (not LMW.ProducedEdit),
            LCase.Name + ': masking factor-1 winning Argo link did not abstain');

          { Mask Factor 1 winning edit rule -> direct edit abstains. }
          LEditMask := EmptyGraphEditMask;
          LEditMask.AnchorId := LTrace.AnchorId;
          LEditMask.SrcSlot := LTrace.SiteSrcSlots[0];
          LEditMask.ConditionSpan := LTrace.SiteCondSpans[0];
          RunBlindSolvers(LArgo, LStore, LCase.Prompt, LNativeReply,
            LEditMask, EmptyArgoMask, LMD, LMR, LMW, LMT);
          Check(not LMD.ProducedEdit,
            LCase.Name + ': masking factor-1 edit rule did not abstain');

          { Restore Factor 1 -> exact recovery across all three edit methods. }
          RunBlindSolvers(LArgo, LStore, LCase.Prompt, LNativeReply,
            EmptyGraphEditMask, EmptyArgoMask, LMD, LMR, LMW, LMT);
          Check((LMD.Reply = LCase.Expected) and (LMR.Reply = LCase.Expected) and
            (LMW.Reply = LCase.Expected),
            LCase.Name + ': restoring factor-1 did not recover exact reply');
          Inc(LMaskFactor1Ok);

          { Mask Factor 2 winning Argo link ONLY -> deterministic & WFC abstain. }
          LArgoMask := EmptyArgoMask;
          LArgoMask.Active := True;
          LArgoMask.SourceIsland := LTrace.WinningLinks[1].SourceIsland;
          LArgoMask.TargetIsland := LTrace.WinningLinks[1].TargetIsland;
          LArgoMask.Cue := LTrace.WinningLinks[1].Cue;
          LArgoMask.Given := LTrace.WinningLinks[1].Given;
          LArgoMask.Value := LTrace.WinningLinks[1].Value;
          RunBlindSolvers(LArgo, LStore, LCase.Prompt, LNativeReply,
            EmptyGraphEditMask, LArgoMask, LMD, LMR, LMW, LMT);
          Check((not LMR.ProducedEdit) and (not LMW.ProducedEdit),
            LCase.Name + ': masking factor-2 winning Argo link did not abstain');

          { Mask Factor 2 winning edit rule -> direct edit abstains. }
          LEditMask := EmptyGraphEditMask;
          LEditMask.AnchorId := LTrace.AnchorId;
          LEditMask.SrcSlot := LTrace.SiteSrcSlots[1];
          LEditMask.ConditionSpan := LTrace.SiteCondSpans[1];
          RunBlindSolvers(LArgo, LStore, LCase.Prompt, LNativeReply,
            LEditMask, EmptyArgoMask, LMD, LMR, LMW, LMT);
          Check(not LMD.ProducedEdit,
            LCase.Name + ': masking factor-2 edit rule did not abstain');

          { Restore Factor 2 -> exact recovery across all three edit methods. }
          RunBlindSolvers(LArgo, LStore, LCase.Prompt, LNativeReply,
            EmptyGraphEditMask, EmptyArgoMask, LMD, LMR, LMW, LMT);
          Check((LMD.Reply = LCase.Expected) and (LMR.Reply = LCase.Expected) and
            (LMW.Reply = LCase.Expected),
            LCase.Name + ': restoring factor-2 did not recover exact reply');
          Inc(LMaskFactor2Ok);
        end;

        { On repeated-output cases, measure 64-seed weighted consistency using
          blindly discovered SrcSlot equality edges. }
        if LCase.Family = dfRepeatedOutputs then
        begin
          MeasureRepeatedSiteSampling(LStore, LArgo, LCase.Prompt,
            LIndepIncons, LWfcIncons, LRepTrials);
          Inc(LTotalIndepIncons, LIndepIncons);
          Inc(LTotalWfcIncons, LWfcIncons);
          Inc(LTotalRepTrials, LRepTrials);
        end;
      end;
    finally
      LStore.Free;
      LArgo.Free;
    end;
    LAfterHash := FileSha256(LIdxPath);
    Check(LBeforeHash = LAfterHash,
      LTable.Name + ': read-only discovery modified edits.index');
  end;

  WriteLn('=== BLIND DISCOVERY 4-METHOD SUMMARY ===');
  for LM := Low(TMethodKind) to High(TMethodKind) do
  begin
    WriteLn('METHOD=', CMethodNames[LM],
      ' exact_all=', LTotals[LM].ExactWhole, '/', LTotals[LM].TotalCases,
      ' novel_exact=', LTotals[LM].NovelExact, '/', LTotals[LM].NovelCases,
      ' second_field_recall=', LTotals[LM].SecondFieldHits, '/',
      LTotals[LM].NovelCases,
      ' harmful_on_native_correct=', LTotals[LM].HarmfulChanges, '/',
      LTotals[LM].NativeCorrectCount,
      ' wrong_on_traps=', LTotals[LM].WrongOnTrap,
      ' abstained=', LTotals[LM].Abstained,
      ' tied=', LTotals[LM].Tied);
  end;
  for LF := Low(TDiscoverFamily) to High(TDiscoverFamily) do
  begin
    WriteLn('FAMILY=', CFamilyNames[LF],
      ' native=', LTotals[mkNative].FamilyExact[LF], '/',
      LTotals[mkNative].FamilyTotal[LF],
      ' direct=', LTotals[mkDirectEdit].FamilyExact[LF], '/',
      LTotals[mkDirectEdit].FamilyTotal[LF],
      ' deter=', LTotals[mkDeterministic].FamilyExact[LF], '/',
      LTotals[mkDeterministic].FamilyTotal[LF],
      ' wfc=', LTotals[mkWfcJoint].FamilyExact[LF], '/',
      LTotals[mkWfcJoint].FamilyTotal[LF]);
  end;
  if LTotalActiveIslands > 0 then
  begin
    LIdxBytesPerIsl := LTotalIndexCold / LTotalActiveIslands;
    LArgoBytesPerIsl := LTotalArgoBytes / LTotalActiveIslands;
  end
  else
  begin
    LIdxBytesPerIsl := 0;
    LArgoBytesPerIsl := 0;
  end;
  WriteLn('CAUSAL factor1_mask_restore=', LMaskFactor1Ok, '/', LMaskTested,
    ' factor2_mask_restore=', LMaskFactor2Ok, '/', LMaskTested,
    ' repeated_incons_indep=', LTotalIndepIncons, '/', LTotalRepTrials,
    ' repeated_incons_wfc=', LTotalWfcIncons, '/', LTotalRepTrials);
  WriteLn('IO index_cold_bytes=', LTotalIndexCold,
    ' index_warm_bytes=', LTotalIndexWarm,
    ' argo_cold_bytes=', LTotalArgoBytes,
    ' argo_reads=', LTotalArgoReads,
    ' active_islands=', LTotalActiveIslands,
    ' idx_bytes_per_island=', FormatFloat('0.0', LIdxBytesPerIsl),
    ' argo_bytes_per_island=', FormatFloat('0.0', LArgoBytesPerIsl));

  { Hard scientific assertions. }
  Check(LTotals[mkNative].NovelExact = 0,
    'Expected native Generate to fail on withheld 2-factor pairings');
  Check(LTotals[mkNative].NativeCorrectCount >= 6,
    'Expected native Generate to answer seen unchanged/trap controls cleanly');
  for LM := mkDirectEdit to mkWfcJoint do
  begin
    Check(LTotals[LM].NovelExact = 12,
      CMethodNames[LM] + ' missed novel blind-discovery cases');
    Check(LTotals[LM].SecondFieldHits = 12,
      CMethodNames[LM] + ' missed second-field recall');
    Check(LTotals[LM].HarmfulChanges = 0,
      CMethodNames[LM] + ' harmed a previously correct native reply');
    Check(LTotals[LM].WrongOnTrap = 0,
      CMethodNames[LM] + ' emitted a false guess on ambiguous/opposing trap');
    Check(LTotals[LM].ExactWhole = 24,
      CMethodNames[LM] + ' did not pass all 24 blind-discovery cases');
  end;
  Check((LMaskTested = 12) and (LMaskFactor1Ok = 12) and
    (LMaskFactor2Ok = 12), 'Causal link/rule mask+restore incomplete');
  Check((LTotalRepTrials = 256) and (LTotalWfcIncons = 0) and
    (LTotalIndepIncons > 0),
    'Repeated-site equality sampling did not separate linked vs unlinked');
  Check((LTotalIndexCold > 0) and (LTotalIndexWarm = 0) and
    (LTotalActiveIslands > 0), 'Cold/warm index read accounting failed');
  WriteLn('PASS Muse blind graph-edit discovery experiment');
end;

var
  LRoot: String;
  LOwnsRoot: Boolean;
  LGuid: TGUID;
begin
  LOwnsRoot := False;
  if ParamCount >= 1 then
  begin
    LRoot := ParamStr(1);
    ForceDirectories(LRoot);
  end
  else
  begin
    CreateGUID(LGuid);
    LRoot := IncludeTrailingPathDelimiter(GetTempDir(False)) +
      'muse-editdiscover-' + StringReplace(StringReplace(GUIDToString(LGuid),
      '{', '', [rfReplaceAll]), '}', '', [rfReplaceAll]);
    ForceDirectories(LRoot);
    LOwnsRoot := True;
  end;
  try
    RunExperiment(LRoot);
  finally
    if LOwnsRoot then
    begin
      RemoveTree(LRoot);
    end;
  end;
end.
