(*
Copyright (c) 2026 mr-highball
SPDX-License-Identifier: LicenseRef-Muse-NC-1.0
Muse - noncommercial research and use with attribution.
Commercial use requires written permission. See LICENSE and NOTICE.md.
*)
program MuseClouds;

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
  muse.baseline,
  muse.cases,
  muse.clouds,
  muse.evaluation,
  muse.generation,
  muse.learning,
  muse.lookup,
  muse.model,
  muse.spatial;

type
  TCloudMemoryReader = class(TMuseReader)
  private
    FModel: TMuseModel;
    FMaxSpan: Integer;
    FIslandReads: Integer;
    FCloudProbes: Integer;
    FCloudReads: Integer;
  public
    constructor Create(const AModel: TMuseModel; const AMaxSpan: Integer);
    function ModelId: String; override;
    function Revision: String; override;
    function MaxSpan: Integer; override;
    function FindSpan(const ASpan: RawByteString;
      out AId: Cardinal): TReadStatus; override;
    function ReadIsland(const AId: Cardinal;
      out AIsland: TMuseIsland): TReadStatus; override;
    function HasClouds: Boolean; override;
    function CloudCount: Cardinal; override;
    function FindCloudsBySpan(const ASpan: RawByteString;
      out ACloudIds: TCloudIds): TReadStatus; override;
    function ReadCloud(const AId: Cardinal;
      out ACloud: TMuseCloud): TReadStatus; override;
    function ListCloudIds(out AIds: TCloudIds): TReadStatus; override;
    property IslandReads: Integer read FIslandReads;
    property CloudProbes: Integer read FCloudProbes;
    property CloudReads: Integer read FCloudReads;
  end;

  TSyntheticLateStream = class(TStream)
  private
    FPos: Int64;
    FSize: Int64;
    FLateOffset: Int64;
    FMarker: RawByteString;
    FRepeats: Integer;
    FTile: TBytes;
  public
    constructor Create(const ASize, ALateOffset: Int64;
      const AMarker: RawByteString; const ARepeats: Integer);
    function Read(var ABuffer; ACount: Integer): Integer; override;
    function Seek(const AOffset: Int64; AOrigin: TSeekOrigin): Int64; override;
    function Write(const ABuffer; ACount: Integer): Integer; override;
  end;

procedure Check(const ACondition: Boolean; const AMessage: String);
begin
  if not ACondition then
  begin
    raise Exception.Create(AMessage);
  end;
end;

constructor TCloudMemoryReader.Create(const AModel: TMuseModel;
  const AMaxSpan: Integer);
begin
  inherited Create;
  FModel := AModel;
  FMaxSpan := AMaxSpan;
end;

function TCloudMemoryReader.ModelId: String;
begin
  Result := 'cloud-test';
end;

function TCloudMemoryReader.Revision: String;
begin
  Result := 'r1';
end;

function TCloudMemoryReader.MaxSpan: Integer;
begin
  Result := FMaxSpan;
end;

function TCloudMemoryReader.FindSpan(const ASpan: RawByteString;
  out AId: Cardinal): TReadStatus;
var
  I: Integer;
  J: Integer;
begin
  AId := 0;
  for I := 0 to High(FModel.Islands) do
  begin
    for J := 0 to High(FModel.Islands[I].Spans) do
    begin
      if FModel.Islands[I].Spans[J] = ASpan then
      begin
        AId := FModel.Islands[I].Id;
        Exit(rsReady);
      end;
    end;
  end;
  Result := rsMissing;
end;

function TCloudMemoryReader.ReadIsland(const AId: Cardinal;
  out AIsland: TMuseIsland): TReadStatus;
var
  I: Integer;
begin
  Inc(FIslandReads);
  AIsland := Default(TMuseIsland);
  for I := 0 to High(FModel.Islands) do
  begin
    if FModel.Islands[I].Id = AId then
    begin
      AIsland := FModel.Islands[I];
      Exit(rsReady);
    end;
  end;
  Result := rsMissing;
end;

function TCloudMemoryReader.HasClouds: Boolean;
begin
  Result := Length(FModel.Clouds) > 0;
end;

function TCloudMemoryReader.CloudCount: Cardinal;
begin
  Result := Cardinal(Length(FModel.Clouds));
end;

function TCloudMemoryReader.FindCloudsBySpan(const ASpan: RawByteString;
  out ACloudIds: TCloudIds): TReadStatus;
var
  I: Integer;
  J: Integer;
begin
  Inc(FCloudProbes);
  ACloudIds := nil;
  for I := 0 to High(FModel.Clouds) do
  begin
    for J := 0 to High(FModel.Clouds[I].Members) do
    begin
      if FModel.Clouds[I].Members[J].Span = ASpan then
      begin
        SetLength(ACloudIds, Length(ACloudIds) + 1);
        ACloudIds[High(ACloudIds)] := FModel.Clouds[I].Id;
        Break;
      end;
    end;
  end;
  if Length(ACloudIds) > 0 then
  begin
    Result := rsReady;
  end
  else
  begin
    Result := rsMissing;
  end;
end;

function TCloudMemoryReader.ReadCloud(const AId: Cardinal;
  out ACloud: TMuseCloud): TReadStatus;
var
  I: Integer;
begin
  Inc(FCloudReads);
  ACloud := Default(TMuseCloud);
  for I := 0 to High(FModel.Clouds) do
  begin
    if FModel.Clouds[I].Id = AId then
    begin
      ACloud := FModel.Clouds[I];
      Exit(rsReady);
    end;
  end;
  Result := rsMissing;
end;

function TCloudMemoryReader.ListCloudIds(out AIds: TCloudIds): TReadStatus;
var
  I: Integer;
begin
  SetLength(AIds, Length(FModel.Clouds));
  for I := 0 to High(FModel.Clouds) do
  begin
    AIds[I] := FModel.Clouds[I].Id;
  end;
  Result := rsReady;
end;

constructor TSyntheticLateStream.Create(const ASize, ALateOffset: Int64;
  const AMarker: RawByteString; const ARepeats: Integer);
var
  I: Integer;
  LState: Cardinal;
begin
  inherited Create;
  FPos := 0;
  FSize := ASize;
  FLateOffset := ALateOffset;
  FMarker := AMarker;
  FRepeats := ARepeats;
  SetLength(FTile, 65536);
  LState := 2463534242;
  for I := 0 to High(FTile) do
  begin
    LState := Cardinal((QWord(LState) * 1664525 + 1013904223) and $FFFFFFFF);
    FTile[I] := Byte(LState shr 24);
  end;
end;

function TSyntheticLateStream.Read(var ABuffer; ACount: Integer): Integer;
var
  LBuf: PByte;
  LOffset: Integer;
  LChunk: Integer;
  LP: Int64;
  LMarkerEnd: Int64;
  LTileOff: Integer;
  LRel: Int64;
  LI: Integer;
begin
  if (ACount <= 0) or (FPos >= FSize) then
  begin
    Exit(0);
  end;
  Result := Integer(Min(Int64(ACount), FSize - FPos));
  LBuf := @ABuffer;
  LMarkerEnd := FLateOffset + Int64(FRepeats) * Length(FMarker);
  LOffset := 0;
  while LOffset < Result do
  begin
    LP := FPos + LOffset;
    if (LP >= FLateOffset) and (LP < LMarkerEnd) then
    begin
      LChunk := Integer(Min(Int64(Result - LOffset), LMarkerEnd - LP));
      for LI := 0 to LChunk - 1 do
      begin
        LRel := (LP + LI - FLateOffset) mod Length(FMarker);
        LBuf[LOffset + LI] := Byte(FMarker[Integer(LRel) + 1]);
      end;
      Inc(LOffset, LChunk);
    end
    else
    begin
      LTileOff := Integer(LP and 65535);
      LChunk := Min(Result - LOffset, 65536 - LTileOff);
      if (LP < FLateOffset) and (LP + LChunk > FLateOffset) then
      begin
        LChunk := Integer(FLateOffset - LP);
      end;
      Move(FTile[LTileOff], LBuf[LOffset], LChunk);
      LI := (16 - Integer(LP and 15)) and 15;
      while LI < LChunk do
      begin
        LBuf[LOffset + LI] := LBuf[LOffset + LI] xor
          Byte(((LP + LI) shr 16) and $FF);
        Inc(LI, 16);
      end;
      Inc(LOffset, LChunk);
    end;
  end;
  Inc(FPos, Result);
end;

function TSyntheticLateStream.Seek(const AOffset: Int64;
  AOrigin: TSeekOrigin): Int64;
begin
  case AOrigin of
    soBeginning:
      FPos := AOffset;
    soCurrent:
      FPos := FPos + AOffset;
    soEnd:
      FPos := FSize + AOffset;
  end;
  if FPos < 0 then
  begin
    FPos := 0;
  end;
  if FPos > FSize then
  begin
    FPos := FSize;
  end;
  Result := FPos;
end;

function TSyntheticLateStream.Write(const ABuffer; ACount: Integer): Integer;
begin
  Result := 0;
  raise EWriteError.Create('Synthetic late stream is read-only');
end;

function BytesToRaw(const ABytes: TBytes): RawByteString;
begin
  Result := '';
  SetLength(Result, Length(ABytes));
  if Length(ABytes) > 0 then
  begin
    Move(ABytes[0], Result[1], Length(ABytes));
  end;
end;

function BuildModelFromExamples(const AExamples: array of RawByteString;
  const AMaxSpan, AMaxDistance: Integer; const AWorkers: Integer;
  out AIslandResult: TLearningResult;
  out ACloudStats: TCloudLearnStats): TMuseModel;
var
  LSources: array of TLearningSource;
  LLimits: TLearningLimits;
  LCloudOpts: TCloudLearnOptions;
  I: Integer;
begin
  SetLength(LSources, Length(AExamples));
  for I := 0 to High(AExamples) do
  begin
    LSources[I].ContentId := 'src-' + IntToStr(I);
    LSources[I].Selected := True;
    LSources[I].Stream := TStringStream.Create(AExamples[I]);
  end;
  try
    LLimits := DefaultLearningLimits;
    LLimits.MaxSpan := AMaxSpan;
    LLimits.MaxDistance := AMaxDistance;
    LLimits.Workers := AWorkers;
    LCloudOpts := DefaultCloudLearnOptions;
    LCloudOpts.Workers := AWorkers;
    Result := LearnModel(LSources, LLimits, LCloudOpts, AIslandResult,
      ACloudStats);
  finally
    for I := 0 to High(LSources) do
    begin
      LSources[I].Stream.Free;
    end;
  end;
end;

function IslandOwnsSpan(const AIslands: TMuseIslands; const AIslandId: Cardinal;
  const ASpan: RawByteString): Boolean;
var
  I: Integer;
  J: Integer;
begin
  for I := 0 to High(AIslands) do
  begin
    if AIslands[I].Id = AIslandId then
    begin
      for J := 0 to High(AIslands[I].Spans) do
      begin
        if AIslands[I].Spans[J] = ASpan then
        begin
          Exit(True);
        end;
      end;
      Exit(False);
    end;
  end;
  Result := False;
end;

procedure VerifyCloudOwnershipAndRecovery(const AModel: TMuseModel);
var
  LCloud: TMuseCloud;
  LMember: TCloudMember;
  LLink: TCloudLink;
  LOrd: Integer;
  LMaxOrd: Integer;
  LConcat: RawByteString;
  LFound: Boolean;
begin
  for LCloud in AModel.Clouds do
  begin
    Check((LCloud.Id > 0) and (LCloud.Level >= 1), 'Invalid cloud header');
    Check(Length(LCloud.Members) > 0, 'Cloud has no members');
    LMaxOrd := -1;
    for LMember in LCloud.Members do
    begin
      Check(IslandOwnsSpan(AModel.Islands, LMember.IslandId, LMember.Span),
        'Cloud member span not owned by its IslandId');
      if LMember.Ordinal > LMaxOrd then
      begin
        LMaxOrd := LMember.Ordinal;
      end;
    end;
    if LCloud.Kind = ckSequence then
    begin
      Check(LMaxOrd >= 0, 'Sequence cloud lacked ordered members');
      LConcat := '';
      for LOrd := 0 to LMaxOrd do
      begin
        LFound := False;
        for LMember in LCloud.Members do
        begin
          if LMember.Ordinal = LOrd then
          begin
            LConcat := LConcat + LMember.Span;
            LFound := True;
            Break;
          end;
        end;
        Check(LFound, 'Missing ordinal in sequence cloud');
      end;
      Check(LConcat = LCloud.Sequence,
        'Ordered members did not recover exact Sequence bytes');
    end;
    for LLink in LCloud.Links do
    begin
      if LLink.TargetKind = tkVacuum then
      begin
        Check((LLink.TargetCloud = 0) and (LLink.TargetIsland = 0) and
          (LLink.TargetSpan = ''),
          'Vacuum cloud link carried non-zero target or TargetSpan');
      end
      else
      begin
        Check((LLink.TargetCloud > 0) or (LLink.TargetIsland > 0),
          'Cloud link lacked both TargetCloud and TargetIsland');
        if LLink.TargetSpan <> '' then
        begin
          Check(LLink.TargetIsland > 0,
            'Cloud link with nonempty TargetSpan lacked TargetIsland');
          Check(IslandOwnsSpan(AModel.Islands, LLink.TargetIsland,
            LLink.TargetSpan), 'Cloud link TargetIsland does not own TargetSpan');
        end;
      end;
    end;
  end;
end;

procedure CheckC02SequenceDiscovery;
var
  LModel: TMuseModel;
  LIslandRes: TLearningResult;
  LStats: TCloudLearnStats;
  LLongSeq: RawByteString;
  LBinSeq: RawByteString;
  LFoundLong: Boolean;
  LFoundBin: Boolean;
  LFoundCrane: Boolean;
  LFoundCrank: Boolean;
  LReader: TCloudMemoryReader;
  LCache: TCloudExplorationCache;
  LActPartial: TCloudActivation;
  LActWhole: TCloudActivation;
  LActSeg: TCloudActivation;
  LCloud: TMuseCloud;
  LHyp: TCloudHypothesis;
  LMask: TCloudMask;
  LMatchedCrane: Boolean;
  LMatchedCrank: Boolean;
  LWholeComplete: Cardinal;
  LSegComplete: Cardinal;
  LPartialFrames: TMuseSpans;
  LFirst: RawByteString;
  LSecond: RawByteString;
  LThird: RawByteString;
  LSources: array[0..2] of TLearningSource;
  LClouds1: TMuseClouds;
  LClouds2: TMuseClouds;
  LClouds4: TMuseClouds;
  LStats1: TCloudLearnStats;
  LStats2: TCloudLearnStats;
  LStats4: TCloudLearnStats;
  LCloudOpts: TCloudLearnOptions;
  LIslandData: TLearningResult;
  LLimits: TLearningLimits;
  I: Integer;
  J: Integer;

  procedure CheckCloudsBitEqual(const ALeft, ARight: TMuseClouds);
  var
    LI: Integer;
    LJ: Integer;
  begin
    Check(Length(ALeft) = Length(ARight), 'Worker count changed cloud count');
    for LI := 0 to High(ALeft) do
    begin
      Check((ALeft[LI].Id = ARight[LI].Id) and
        (ALeft[LI].Kind = ARight[LI].Kind) and
        (ALeft[LI].Sequence = ARight[LI].Sequence) and
        (ALeft[LI].Support = ARight[LI].Support) and
        (ALeft[LI].DescriptionGain = ARight[LI].DescriptionGain) and
        (IslandDistance(ALeft[LI].Position, ARight[LI].Position) = 0) and
        (Length(ALeft[LI].Members) = Length(ARight[LI].Members)) and
        (Length(ALeft[LI].Links) = Length(ARight[LI].Links)),
        'Worker count changed cloud metadata or position');
      for LJ := 0 to High(ALeft[LI].Links) do
      begin
        Check((ALeft[LI].Links[LJ].ConditionCloud = ARight[LI].Links[LJ].ConditionCloud) and
          (ALeft[LI].Links[LJ].TargetKind = ARight[LI].Links[LJ].TargetKind) and
          (ALeft[LI].Links[LJ].TargetCloud = ARight[LI].Links[LJ].TargetCloud) and
          (ALeft[LI].Links[LJ].TargetIsland = ARight[LI].Links[LJ].TargetIsland) and
          (ALeft[LI].Links[LJ].Support = ARight[LI].Links[LJ].Support) and
          (ALeft[LI].Links[LJ].Conflict = ARight[LI].Links[LJ].Conflict) and
          (ALeft[LI].Links[LJ].Weight = ARight[LI].Links[LJ].Weight),
          'Worker count changed cloud link');
      end;
    end;
  end;

begin
  { 1. Recurring text > MaxSpan and arbitrary binary (NUL/$FF) sequences. }
  LLongSeq := 'alpha-beta-gamma-delta!!';
  LBinSeq := #0#$FF#1#$FE#2#$FD#3#$FC#4#$FB#5#$FA;
  LModel := BuildModelFromExamples([
    '1:' + LLongSeq + ':x',
    '2:' + LLongSeq + ':y',
    '3:' + LLongSeq + ':z',
    '4:' + LLongSeq + ':w',
    #$10 + LBinSeq + #$20,
    #$11 + LBinSeq + #$21,
    #$12 + LBinSeq + #$22,
    #$13 + LBinSeq + #$23
  ], 8, 8, 1, LIslandRes, LStats);
  VerifyCloudOwnershipAndRecovery(LModel);
  LFoundLong := False;
  LFoundBin := False;
  for LCloud in LModel.Clouds do
  begin
    if (LCloud.Kind = ckSequence) and (Length(LCloud.Sequence) > 8) and
      (Pos(LLongSeq, LCloud.Sequence) > 0) then
    begin
      LFoundLong := True;
    end;
    if (LCloud.Kind = ckSequence) and (Length(LCloud.Sequence) > 8) and
      (Pos(LBinSeq, LCloud.Sequence) > 0) then
    begin
      LFoundBin := True;
    end;
  end;
  Check(LFoundLong, 'Did not discover text sequence longer than MaxSpan');
  Check(LFoundBin, 'Did not discover binary sequence (NUL/$FF) > MaxSpan');

  { 2. Ambiguous shared prefix ('cran' -> 'crane' / 'crank'), zero island
       reads in MatchClouds, and segment-invariant matching ('cr'+'an'+'e'). }
  LModel := BuildModelFromExamples([
    'the crane flies',
    'see crane now',
    'the crank turns',
    'see crank now'
  ], 8, 16, 1, LIslandRes, LStats);
  VerifyCloudOwnershipAndRecovery(LModel);
  LFoundCrane := False;
  LFoundCrank := False;
  for LCloud in LModel.Clouds do
  begin
    if Pos('crane', LCloud.Sequence) > 0 then
    begin
      LFoundCrane := True;
    end;
    if Pos('crank', LCloud.Sequence) > 0 then
    begin
      LFoundCrank := True;
    end;
  end;
  Check(LFoundCrane and LFoundCrank,
    'Competing shared-prefix sequences crane/crank were not both retained');

  LReader := TCloudMemoryReader.Create(LModel, 8);
  try
    ResetCloudCache(LCache);
    LMask := Default(TCloudMask);
    LActPartial := MatchClouds(LReader, 'cran', nil, nil,
      DefaultCloudLookupLimits, LMask, LCache);
    Check(LReader.IslandReads = 0,
      'MatchClouds opened an underlying island before/during cloud lookup');
    LMatchedCrane := False;
    LMatchedCrank := False;
    for LHyp in LActPartial.Hypotheses do
    begin
      for LCloud in LActPartial.Clouds do
      begin
        if LCloud.Id = LHyp.CloudId then
        begin
          if (not LHyp.Complete) and (LHyp.MatchedBytes = 4) and
            (Copy(LCloud.Sequence, 1, 5) = 'crane') then
          begin
            LMatchedCrane := True;
          end;
          if (not LHyp.Complete) and (LHyp.MatchedBytes = 4) and
            (Copy(LCloud.Sequence, 1, 5) = 'crank') then
          begin
            LMatchedCrank := True;
          end;
        end;
      end;
    end;
    Check(LMatchedCrane and LMatchedCrank,
      'Incomplete prefix "cran" did not retain competing crane/crank hypotheses');

    ResetCloudCache(LCache);
    LActWhole := MatchClouds(LReader, 'crane ', nil, nil,
      DefaultCloudLookupLimits, LMask, LCache);
    ResetCloudCache(LCache);
    SetLength(LPartialFrames, 2);
    LPartialFrames[0] := 'an';
    LPartialFrames[1] := 'e ';
    LActSeg := MatchClouds(LReader, 'cr', nil, LPartialFrames,
      DefaultCloudLookupLimits, LMask, LCache);
    Check(Length(LActWhole.Hypotheses) = Length(LActSeg.Hypotheses),
      'Segmented output changed cloud hypothesis count');
    LWholeComplete := 0;
    LSegComplete := 0;
    for LHyp in LActWhole.Hypotheses do
    begin
      if LHyp.Complete and (LHyp.MatchedBytes >= 5) and (LHyp.EndOffset = 6) then
      begin
        LWholeComplete := LHyp.CloudId;
      end;
    end;
    for LHyp in LActSeg.Hypotheses do
    begin
      if LHyp.Complete and (LHyp.MatchedBytes >= 5) and (LHyp.EndOffset = 6) then
      begin
        LSegComplete := LHyp.CloudId;
      end;
    end;
    Check((LWholeComplete > 0) and (LWholeComplete = LSegComplete),
      'Segmented output "cr"+"an"+"e " did not match "crane " identically');
  finally
    LReader.Free;
  end;

  { 3. Worker 1/2/4 parity across 1 MiB seam + source boundary isolation. }
  LFirst := StringOfChar('a', 1048560) + 'SEAM_TOKEN_ONE!';
  LSecond := 'SEAM_TOKEN_TWO!' + StringOfChar('b', 1048560) + 'SEAM_TOKEN_ONE!';
  LThird := StringOfChar('q', 4096);
  LLimits := DefaultLearningLimits;
  LLimits.MaxSpan := 8;
  LLimits.MaxDistance := 2;
  LLimits.MaxEvidence := 128;
  LLimits.MaxLinks := 128;
  LLimits.MaxProvenance := 0;
  LLimits.Workers := 1;
  LSources[0].ContentId := 'w0';
  LSources[0].Selected := True;
  LSources[0].Stream := TStringStream.Create(LFirst);
  LSources[1].ContentId := 'w1';
  LSources[1].Selected := True;
  LSources[1].Stream := TStringStream.Create(LSecond);
  LSources[2].ContentId := 'w2-excl';
  LSources[2].Selected := False;
  LSources[2].Stream := TStringStream.Create(LThird);
  try
    LIslandData := LearnIslands(LSources, LLimits);
    LCloudOpts := DefaultCloudLearnOptions;
    LCloudOpts.MaxClouds := 64;
    LCloudOpts.MaxSequenceBytes := 24;
    for I := 0 to 2 do
    begin
      LSources[I].Stream.Position := 0;
    end;
    LCloudOpts.Workers := 1;
    LClouds1 := LearnClouds(LSources, LIslandData.Islands, LCloudOpts, LStats1);
    for I := 0 to 2 do
    begin
      LSources[I].Stream.Position := 0;
    end;
    LCloudOpts.Workers := 2;
    LClouds2 := LearnClouds(LSources, LIslandData.Islands, LCloudOpts, LStats2);
    for I := 0 to 2 do
    begin
      LSources[I].Stream.Position := 0;
    end;
    LCloudOpts.Workers := 4;
    LClouds4 := LearnClouds(LSources, LIslandData.Islands, LCloudOpts, LStats4);
    CheckCloudsBitEqual(LClouds1, LClouds2);
    CheckCloudsBitEqual(LClouds1, LClouds4);
    Check((LStats1.ScratchBytes > 0) and (LStats1.ScratchBytes = LStats4.ScratchBytes),
      'Bounded disk scratch tape was not exercised consistently');
    for I := 0 to High(LClouds1) do
    begin
      Check(Pos('!SEAM_TOKEN_TWO', LClouds1[I].Sequence) = 0,
        'Cloud sequence bled across source boundary');
      for J := 0 to High(LClouds1[I].Members) do
      begin
        Check(Pos('q', LClouds1[I].Members[J].Span) = 0,
          'Excluded source leaked into clouds');
      end;
    end;
  finally
    for I := 0 to 2 do
    begin
      LSources[I].Stream.Free;
    end;
  end;
  WriteLn('C02 sequence discovery & worker parity: OK');
end;

procedure CheckC03ContextualLinksAndXor;
var
  LCase: TBaselineRequest;
  LExamples: array of RawByteString;
  LModel: TMuseModel;
  LConflictModel: TMuseModel;
  LIslandRes: TLearningResult;
  LStats: TCloudLearnStats;
  LReader: TCloudMemoryReader;
  LCache: TCloudExplorationCache;
  LAct: TCloudActivation;
  LMask: TCloudMask;
  LCloud: TMuseCloud;
  LLink: TCloudLink;
  LFoundS: Boolean;
  LFoundL: Boolean;
  LFoundA: Boolean;
  LFoundB: Boolean;
  LFoundXor80: Boolean;
  LFoundHistory: Boolean;
  LWeightClean: Integer;
  LWeightConflict: Integer;
  LConflictHard: Boolean;
  LIntervention: TCloudLinkIntervention;
  LOrigLinks: Integer;
  LHistory: TMuseSpans;
  I: Integer;
  LHyp: TCloudHypothesis;
  LCondActive: Boolean;

  function HasActiveHypothesis(const AAct: TCloudActivation;
    const ACloudId: Cardinal; const AScope: TCloudLinkScope): Boolean;
  var
    K: Integer;
  begin
    for K := 0 to High(AAct.Hypotheses) do
    begin
      if (AAct.Hypotheses[K].CloudId = ACloudId) and
        AAct.Hypotheses[K].Complete then
      begin
        if (AScope = clsHistory) and (AAct.Hypotheses[K].Cause = ccHistory) then
        begin
          Exit(True);
        end;
        if (AScope = clsPrompt) and
          (AAct.Hypotheses[K].Cause in [ccPrompt, ccOutput]) then
        begin
          Exit(True);
        end;
      end;
    end;
    Result := False;
  end;

begin
  { 1. Crane pair contextual transfer across unseen intervening words. }
  LCase := BaselineCase(0);
  SetLength(LExamples, Length(LCase.Training));
  for I := 0 to High(LCase.Training) do
  begin
    LExamples[I] := BytesToRaw(LCase.Training[I]);
  end;
  LModel := BuildModelFromExamples(LExamples, 16, 32, 1, LIslandRes, LStats);
  VerifyCloudOwnershipAndRecovery(LModel);
  LReader := TCloudMemoryReader.Create(LModel, 16);
  try
    ResetCloudCache(LCache);
    LMask := Default(TCloudMask);
    LAct := MatchClouds(LReader, 'Beyond the marsh near a pond the crane ',
      nil, nil, DefaultCloudLookupLimits, LMask, LCache);
    Check(LReader.IslandReads = 0, 'Crane MatchClouds opened islands');
    LFoundS := False;
    LWeightClean := 0;
    for LCloud in LAct.Clouds do
    begin
      if (LCloud.Kind = ckSequence) and (Pos('crane ', LCloud.Sequence) > 0) then
      begin
        for LLink in LCloud.Links do
        begin
          if (LLink.ConditionCloud > 0) and (LLink.TargetSpan = 's') and
            LLink.Hard and (LLink.Conflict = 0) and
            HasActiveHypothesis(LAct, LLink.ConditionCloud, clsPrompt) then
          begin
            LFoundS := True;
            if LLink.Weight > LWeightClean then
            begin
              LWeightClean := LLink.Weight;
            end;
          end;
        end;
      end;
    end;
    ResetCloudCache(LCache);
    LAct := MatchClouds(LReader, 'Beyond the site near a pond the crane ',
      nil, nil, DefaultCloudLookupLimits, LMask, LCache);
    LFoundL := False;
    for LCloud in LAct.Clouds do
    begin
      if (LCloud.Kind = ckSequence) and (Pos('crane ', LCloud.Sequence) > 0) then
      begin
        for LLink in LCloud.Links do
        begin
          if (LLink.ConditionCloud > 0) and (LLink.TargetSpan = 'l') and
            LLink.Hard and (LLink.Conflict = 0) and
            HasActiveHypothesis(LAct, LLink.ConditionCloud, clsPrompt) then
          begin
            LFoundL := True;
          end;
        end;
      end;
    end;
    Check(LFoundS and LFoundL,
      'Crane contextual clouds failed to transfer across unseen intervening words');
  finally
    LReader.Free;
  end;

  { 2. Counterexample conflict discounting + Disable/RestoreCloudLink. }
  SetLength(LExamples, 6);
  LExamples[0] := 'At the marsh the crane s';
  LExamples[1] := 'Near the marsh the crane s';
  LExamples[2] := 'At the site the crane l';
  LExamples[3] := 'Near the site the crane l';
  LExamples[4] := 'By the marsh the crane l';
  LExamples[5] := 'From the marsh the crane l';
  LConflictModel := BuildModelFromExamples(LExamples, 16, 32, 1, LIslandRes,
    LStats);
  LWeightConflict := 0;
  LConflictHard := False;
  for LCloud in LConflictModel.Clouds do
  begin
    if (LCloud.Kind = ckSequence) and (Pos('crane ', LCloud.Sequence) > 0) then
    begin
      for LLink in LCloud.Links do
      begin
        if (LLink.ConditionCloud > 0) and (LLink.TargetSpan = 's') and
          (Pos('marsh', LConflictModel.Clouds[LLink.ConditionCloud - 1].Sequence) > 0) then
        begin
          if LLink.Hard then
          begin
            LConflictHard := True;
          end;
          if LLink.Weight > LWeightConflict then
          begin
            LWeightConflict := LLink.Weight;
          end;
        end;
      end;
    end;
  end;
  Check((not LConflictHard) and (LWeightConflict < LWeightClean),
    'Counterexamples failed to soften Hard flag and discount link weight');

  { DisableCloudLink / RestoreCloudLink reversibility. }
  LOrigLinks := 0;
  for I := 0 to High(LModel.Clouds) do
  begin
    if Length(LModel.Clouds[I].Links) > 0 then
    begin
      LOrigLinks := Length(LModel.Clouds[I].Links);
      LLink := LModel.Clouds[I].Links[0];
      Check(DisableCloudLink(LModel.Clouds, LModel.Clouds[I].Id,
        LLink.ConditionCloud, LLink.TargetCloud, LIntervention),
        'DisableCloudLink failed');
      Check(Length(LModel.Clouds[I].Links) = LOrigLinks - 1,
        'DisableCloudLink did not remove link');
      Check(RestoreCloudLink(LModel.Clouds, LIntervention),
        'RestoreCloudLink failed');
      Check(Length(LModel.Clouds[I].Links) = LOrigLinks,
        'RestoreCloudLink did not restore link');
      Break;
    end;
  end;
  Check(LOrigLinks > 0, 'No cloud link available for ablation test');

  { 3. Key pair contextual transfer across unseen prefix. }
  LCase := BaselineCase(2);
  SetLength(LExamples, Length(LCase.Training));
  for I := 0 to High(LCase.Training) do
  begin
    LExamples[I] := BytesToRaw(LCase.Training[I]);
  end;
  LModel := BuildModelFromExamples(LExamples, 16, 32, 1, LIslandRes, LStats);
  VerifyCloudOwnershipAndRecovery(LModel);
  LReader := TCloudMemoryReader.Create(LModel, 16);
  try
    ResetCloudCache(LCache);
    LMask := Default(TCloudMask);
    LAct := MatchClouds(LReader, 'I chose amber. Which key? >', nil, nil,
      DefaultCloudLookupLimits, LMask, LCache);
    LFoundA := False;
    for LCloud in LAct.Clouds do
    begin
      if (LCloud.Kind = ckSequence) and (Pos('Which key? >', LCloud.Sequence) > 0) then
      begin
        for LLink in LCloud.Links do
        begin
          if (LLink.ConditionCloud > 0) and (LLink.TargetSpan = 'a') and
            LLink.Hard and HasActiveHypothesis(LAct, LLink.ConditionCloud, clsPrompt) then
          begin
            LFoundA := True;
          end;
        end;
      end;
    end;
    ResetCloudCache(LCache);
    LAct := MatchClouds(LReader, 'I chose blue. Which key? >', nil, nil,
      DefaultCloudLookupLimits, LMask, LCache);
    LFoundB := False;
    for LCloud in LAct.Clouds do
    begin
      if (LCloud.Kind = ckSequence) and (Pos('Which key? >', LCloud.Sequence) > 0) then
      begin
        for LLink in LCloud.Links do
        begin
          if (LLink.ConditionCloud > 0) and (LLink.TargetSpan = 'b') and
            LLink.Hard and HasActiveHypothesis(LAct, LLink.ConditionCloud, clsPrompt) then
          begin
            LFoundB := True;
          end;
        end;
      end;
    end;
    Check(LFoundA and LFoundB,
      'Key pair contextual clouds failed to distinguish amber->a vs blue->b');
  finally
    LReader.Free;
  end;

  { 4. Binary two-cue XOR (BaselineCase(4)) with unseen fillers C1/D1 -> $80. }
  LCase := BaselineCase(4);
  SetLength(LExamples, Length(LCase.Training));
  for I := 0 to High(LCase.Training) do
  begin
    LExamples[I] := BytesToRaw(LCase.Training[I]);
  end;
  LModel := BuildModelFromExamples(LExamples, 16, 32, 1, LIslandRes, LStats);
  VerifyCloudOwnershipAndRecovery(LModel);
  LReader := TCloudMemoryReader.Create(LModel, 16);
  try
    ResetCloudCache(LCache);
    LMask := Default(TCloudMask);
    LAct := MatchClouds(LReader, BytesToRaw(LCase.VisiblePrefix), nil, nil,
      DefaultCloudLookupLimits, LMask, LCache);
    Check(LReader.IslandReads = 0, 'Binary XOR MatchClouds opened islands');
    LFoundXor80 := False;
    for LCloud in LAct.Clouds do
    begin
      if (LCloud.Kind = ckSequence) and (LCloud.Sequence = #$FE#$FF) then
      begin
        for LLink in LCloud.Links do
        begin
          if (LLink.ConditionCloud > 0) and (LLink.TargetSpan = #$80) and
            LLink.Hard and (LLink.Conflict = 0) and
            HasActiveHypothesis(LAct, LLink.ConditionCloud, clsPrompt) then
          begin
            LFoundXor80 := True;
          end;
        end;
      end;
    end;
    Check(LFoundXor80,
      'Binary 2-cue XOR ckContext cloud failed to select $80 with unseen fillers');
  finally
    LReader.Free;
  end;

  { 5. Separate earlier-turn history scope (clsHistory vs clsPrompt). }
  LModel := BuildModelFromExamples([
    'Remember amber token.',
    'Which key? >a',
    'Remember blue token.',
    'Which key? >b',
    'Remember amber token.',
    'Which key? >a',
    'Remember blue token.',
    'Which key? >b'
  ], 16, 32, 1, LIslandRes, LStats);
  VerifyCloudOwnershipAndRecovery(LModel);
  LReader := TCloudMemoryReader.Create(LModel, 16);
  try
    ResetCloudCache(LCache);
    LMask := Default(TCloudMask);
    SetLength(LHistory, 1);
    LHistory[0] := 'Remember amber token.';
    LAct := MatchClouds(LReader, 'Which key? >', LHistory, nil,
      DefaultCloudLookupLimits, LMask, LCache);
    LFoundHistory := False;
    for LCloud in LAct.Clouds do
    begin
      if (LCloud.Kind = ckSequence) and (Pos('Which key? >', LCloud.Sequence) > 0) then
      begin
        for LLink in LCloud.Links do
        begin
          LCondActive := False;
          for LHyp in LAct.Hypotheses do
          begin
            if (LHyp.CloudId = LLink.ConditionCloud) and LHyp.Complete and
              (LHyp.Cause = ccHistory) then
            begin
              LCondActive := True;
            end;
          end;
          if (LLink.Scope = clsHistory) and (LLink.TargetSpan = 'a') and
            LCondActive then
          begin
            LFoundHistory := True;
          end;
        end;
      end;
    end;
    Check(LFoundHistory,
      'Cross-turn clsHistory contextual link was not learned and activated');
  finally
    LReader.Free;
  end;
  WriteLn('C03 contextual links, XOR & history scope: OK');
end;

procedure CheckC03GeometryAndRelabeling;
var
  LExamples: array of RawByteString;
  LRelabeled: array of RawByteString;
  LModelA: TMuseModel;
  LModelB: TMuseModel;
  LIslandResA: TLearningResult;
  LIslandResB: TLearningResult;
  LStatsA: TCloudLearnStats;
  LStatsB: TCloudLearnStats;
  LShifted: TMuseIslands;
  LMergeExamples: array of RawByteString;
  LSplitExamples: array of RawByteString;
  LMergeModel: TMuseModel;
  LSplitModel: TMuseModel;
  LMergeIslandRes: TLearningResult;
  LSplitIslandRes: TLearningResult;
  LMergeStats: TCloudLearnStats;
  LSplitStats: TCloudLearnStats;
  LMultiExamples: array of RawByteString;
  LMultiModel: TMuseModel;
  LMultiIslandRes: TLearningResult;
  LMultiStats: TCloudLearnStats;
  LFoundSoftTargetCloud: Boolean;
  LCloudOnlyLink: TCloudLink;
  LDeadLink: TCloudLink;
  LBeforeRemapLinks: Integer;
  LRemappedModel: TMuseModel;
  LTempRoot: String;
  LArgoErr: String;
  LArgoOk: Boolean;
  LStore: TArgoStore;
  LGuid: TGuid;
  I: Integer;
  J: Integer;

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
            DeleteFile(LChild);
          end;
        until FindNext(LRec) <> 0;
      finally
        FindClose(LRec);
      end;
    end;
    RemoveDir(APath);
  end;

  function RelabelBytes(const AInput: RawByteString;
    const AMask: Byte): RawByteString;
  var
    K: Integer;
  begin
    SetLength(Result, Length(AInput));
    for K := 1 to Length(AInput) do
    begin
      Result[K] := AnsiChar(Byte(AInput[K]) xor AMask);
    end;
  end;

begin
  SetLength(LExamples, 4);
  LExamples[0] := 'At the marsh the crane s';
  LExamples[1] := 'At the site the crane l';
  LExamples[2] := 'Near the marsh the crane s';
  LExamples[3] := 'Near the site the crane l';
  SetLength(LRelabeled, Length(LExamples));
  for I := 0 to High(LExamples) do
  begin
    LRelabeled[I] := RelabelBytes(LExamples[I], $23);
  end;
  LModelA := BuildModelFromExamples(LExamples, 16, 32, 1, LIslandResA, LStatsA);
  LModelB := BuildModelFromExamples(LRelabeled, 16, 32, 1, LIslandResB, LStatsB);
  Check((LStatsA.CloudCount > 0) and (LStatsA.DriftRounds > 0),
    'Cloud 3D drift did not execute');
  Check((LStatsA.CloudCount = LStatsB.CloudCount) and
    (LStatsA.CloudLinkCount = LStatsB.CloudLinkCount) and
    (LStatsA.DriftRounds = LStatsB.DriftRounds),
    '1-to-1 byte relabeling changed learned cloud graph structure');
  for I := 0 to High(LModelA.Clouds) do
  begin
    Check(RelabelBytes(LModelA.Clouds[I].Sequence, $23) =
      LModelB.Clouds[I].Sequence,
      'Byte relabeling changed cloud sequence ordering/membership');
    for J := I + 1 to High(LModelA.Clouds) do
    begin
      Check(IslandDistance(LModelA.Clouds[I].Position, LModelA.Clouds[J].Position) =
        IslandDistance(LModelB.Clouds[I].Position, LModelB.Clouds[J].Position),
        'Byte relabeling changed pairwise cloud 3D distances');
    end;
  end;

  { Organic cloud merge: disjoint cues ('marsh' and 'swamp') sharing target 's'. }
  SetLength(LMergeExamples, 6);
  LMergeExamples[0] := 'At the marsh the crane s';
  LMergeExamples[1] := 'Near the marsh the crane s';
  LMergeExamples[2] := 'At the swamp the crane s';
  LMergeExamples[3] := 'Near the swamp the crane s';
  LMergeExamples[4] := 'At the site the crane l';
  LMergeExamples[5] := 'Near the site the crane l';
  LMergeModel := BuildModelFromExamples(LMergeExamples, 16, 32, 1,
    LMergeIslandRes, LMergeStats);
  VerifyCloudOwnershipAndRecovery(LMergeModel);
  Check((LMergeStats.CloudMerges > 0) and (LMergeStats.DriftRounds >= 2),
    'Disjoint equivalent context cues did not trigger cloud merge & re-drift');

  { Organic cloud split: single cue ('marsh') predicting two lifted targets. }
  SetLength(LSplitExamples, 8);
  LSplitExamples[0] := 'At the marsh the crane s';
  LSplitExamples[1] := 'Near the marsh the crane s';
  LSplitExamples[2] := 'By the marsh the crane l';
  LSplitExamples[3] := 'From the marsh the crane l';
  LSplitExamples[4] := 'At the site the crane x';
  LSplitExamples[5] := 'Near the site the crane x';
  LSplitExamples[6] := 'By the site the crane x';
  LSplitExamples[7] := 'From the site the crane x';
  LSplitModel := BuildModelFromExamples(LSplitExamples, 16, 32, 1,
    LSplitIslandRes, LSplitStats);
  VerifyCloudOwnershipAndRecovery(LSplitModel);
  Check((LSplitStats.CloudSplits > 0) and (LSplitStats.DriftRounds >= 2),
    'Conflicting multi-target context cue did not trigger cloud split & re-drift');

  { Learned contextual links targeting another cloud (TargetCloud > 0) stay
    soft (Hard = False) so uncovered continuations are never stranded. }
  SetLength(LMultiExamples, 4);
  LMultiExamples[0] := 'At the marsh the crane swims!';
  LMultiExamples[1] := 'Near the marsh the crane swims!';
  LMultiExamples[2] := 'At the site the crane lifts!';
  LMultiExamples[3] := 'Near the site the crane lifts!';
  LMultiModel := BuildModelFromExamples(LMultiExamples, 16, 32, 1,
    LMultiIslandRes, LMultiStats);
  VerifyCloudOwnershipAndRecovery(LMultiModel);
  LFoundSoftTargetCloud := False;
  for I := 0 to High(LMultiModel.Clouds) do
  begin
    for J := 0 to High(LMultiModel.Clouds[I].Links) do
    begin
      if LMultiModel.Clouds[I].Links[J].TargetCloud > 0 then
      begin
        Check(not LMultiModel.Clouds[I].Links[J].Hard,
          'Learned TargetCloud > 0 link must stay soft (Hard = False)');
        if LMultiModel.Clouds[I].Links[J].ConditionCloud > 0 then
        begin
          LFoundSoftTargetCloud := True;
        end;
      end;
    end;
  end;
  Check(LFoundSoftTargetCloud,
    'Multi-step corpus did not exercise a contextual TargetCloud > 0 link');

  { RemapCloudIslands updates Member.IslandId and Link.TargetIsland after
    island IDs change: (a) TargetCloud > 0 whose island was pruned clears
    TargetIsland=0 and TargetSpan='' (valid cloud-only Argo v3 link), and
    (b) TargetCloud = 0 whose island was pruned is dropped cleanly. }
  LShifted := Copy(LModelA.Islands);
  for I := 0 to High(LShifted) do
  begin
    Inc(LShifted[I].Id, 100);
  end;
  LCloudOnlyLink := Default(TCloudLink);
  LCloudOnlyLink.TargetCloud := LModelA.Clouds[High(LModelA.Clouds)].Id;
  LCloudOnlyLink.TargetIsland := 999998;
  LCloudOnlyLink.TargetSpan := 'pruned-cloud-span';
  LCloudOnlyLink.Support := 2;
  LCloudOnlyLink.Trials := 2;
  LDeadLink := Default(TCloudLink);
  LDeadLink.TargetCloud := 0;
  LDeadLink.TargetIsland := 999999;
  LDeadLink.TargetSpan := 'missing-span';
  LDeadLink.Support := 2;
  LDeadLink.Trials := 2;
  LBeforeRemapLinks := Length(LModelA.Clouds[0].Links);
  SetLength(LModelA.Clouds[0].Links, LBeforeRemapLinks + 2);
  LModelA.Clouds[0].Links[LBeforeRemapLinks] := LCloudOnlyLink;
  LModelA.Clouds[0].Links[LBeforeRemapLinks + 1] := LDeadLink;
  RemapCloudIslands(LModelA.Clouds, LShifted);
  Check(Length(LModelA.Clouds[0].Links) = LBeforeRemapLinks + 1,
    'RemapCloudIslands did not keep cloud-only link and prune dead link');
  Check((LModelA.Clouds[0].Links[LBeforeRemapLinks].TargetCloud =
    LCloudOnlyLink.TargetCloud) and
    (LModelA.Clouds[0].Links[LBeforeRemapLinks].TargetIsland = 0) and
    (LModelA.Clouds[0].Links[LBeforeRemapLinks].TargetSpan = ''),
    'RemapCloudIslands did not clear TargetSpan when TargetIsland became 0');
  for I := 0 to High(LModelA.Clouds) do
  begin
    for J := 0 to High(LModelA.Clouds[I].Members) do
    begin
      Check(LModelA.Clouds[I].Members[J].IslandId > 100,
        'RemapCloudIslands did not update Member.IslandId');
      Check(IslandOwnsSpan(LShifted, LModelA.Clouds[I].Members[J].IslandId,
        LModelA.Clouds[I].Members[J].Span),
        'RemapCloudIslands mapped member to non-owning island');
    end;
    for J := 0 to High(LModelA.Clouds[I].Links) do
    begin
      if LModelA.Clouds[I].Links[J].TargetKind = tkVacuum then
      begin
        Check((LModelA.Clouds[I].Links[J].TargetCloud = 0) and
          (LModelA.Clouds[I].Links[J].TargetIsland = 0) and
          (LModelA.Clouds[I].Links[J].TargetSpan = ''),
          'RemapCloudIslands corrupted vacuum cloud link');
      end
      else
      begin
        Check((LModelA.Clouds[I].Links[J].TargetCloud > 0) or
          (LModelA.Clouds[I].Links[J].TargetIsland > 0),
          'RemapCloudIslands left an orphan cloud link');
        if LModelA.Clouds[I].Links[J].TargetSpan <> '' then
        begin
          Check(LModelA.Clouds[I].Links[J].TargetIsland > 100,
            'RemapCloudIslands did not update Link.TargetIsland');
        end;
      end;
    end;
  end;
  { Verify remapped cloud-only (TargetCloud > 0, TargetIsland = 0,
    TargetSpan = '') + pruned dead link pass Argo v3 WriteModel & FullValidation. }
  LRemappedModel := BuildModelFromExamples(LExamples, 16, 32, 1,
    LIslandResA, LStatsA);
  LBeforeRemapLinks := Length(LRemappedModel.Clouds[0].Links);
  LCloudOnlyLink.TargetCloud :=
    LRemappedModel.Clouds[High(LRemappedModel.Clouds)].Id;
  SetLength(LRemappedModel.Clouds[0].Links, LBeforeRemapLinks + 2);
  LRemappedModel.Clouds[0].Links[LBeforeRemapLinks] := LCloudOnlyLink;
  LRemappedModel.Clouds[0].Links[LBeforeRemapLinks + 1] := LDeadLink;
  RemapCloudIslands(LRemappedModel.Clouds, LRemappedModel.Islands);
  Check(Length(LRemappedModel.Clouds[0].Links) = LBeforeRemapLinks + 1,
    'Argo remap did not keep cloud-only link and prune dead link');
  Check((LRemappedModel.Clouds[0].Links[LBeforeRemapLinks].TargetCloud =
    LCloudOnlyLink.TargetCloud) and
    (LRemappedModel.Clouds[0].Links[LBeforeRemapLinks].TargetIsland = 0) and
    (LRemappedModel.Clouds[0].Links[LBeforeRemapLinks].TargetSpan = ''),
    'Argo remap did not clear TargetSpan for pruned island');
  VerifyCloudOwnershipAndRecovery(LRemappedModel);
  CreateGUID(LGuid);
  LTempRoot := IncludeTrailingPathDelimiter(GetTempDir(False)) +
    'muse-cloud-remap-' + StringReplace(GUIDToString(LGuid), '{', '',
    [rfReplaceAll]);
  LTempRoot := StringReplace(LTempRoot, '}', '', [rfReplaceAll]);
  try
    LArgoOk := TArgoWriter.WriteModel(LTempRoot, 'cloud-remap-test', 'r1',
      LRemappedModel, LArgoErr);
    Check(LArgoOk,
      'TArgoWriter.WriteModel rejected remapped cloud-only model: ' + LArgoErr);
    LStore := TArgoStore.Create(LTempRoot, 'r1', 32);
    try
      Check(LStore.OpenStatus = rsReady,
        'TArgoStore failed to open remapped cloud-only model: ' +
        LStore.LastError);
      LArgoOk := LStore.FullValidation(LArgoErr) = rsReady;
      Check(LArgoOk,
        'TArgoStore.FullValidation failed on remapped cloud-only model: ' +
        LArgoErr);
    finally
      LStore.Free;
    end;
  finally
    RemoveTree(LTempRoot);
  end;
  WriteLn('C03 geometry, relabeling invariance & island remap: OK');
end;

procedure CheckWave2FullCorpusAndSpecificity;
const
  CNoiseBytes = 1100000;
  CTokenRepeats = 2000;
  CToken: RawByteString = 'UNLIKELY_TOKEN_987';
  C65MiB: Int64 = 65 * 1024 * 1024;
  CLateOff: Int64 = 64 * 1024 * 1024 + 524288;
  CLateMarker: RawByteString = 'LATE_65MIB_DIAG_CUE_42!';
var
  LModel0: TMuseModel;
  LModelPad: TMuseModel;
  LIR0: TLearningResult;
  LIRPad: TLearningResult;
  LStats0: TCloudLearnStats;
  LStatsPad: TCloudLearnStats;
  LHist0: Integer;
  LHistPad: Integer;
  LCtx0: Integer;
  LCtxPad: Integer;
  LByteIslands: TMuseIslands;
  LOpts: TCloudLearnOptions;
  LOrderSources: array[0..1] of TLearningSource;
  LOrderStatsA: TCloudLearnStats;
  LOrderStatsB: TCloudLearnStats;
  LCloudsA: TMuseClouds;
  LCloudsB: TMuseClouds;
  LLateStream: TSyntheticLateStream;
  LLateSource: TLearningSource;
  LLateStats: TCloudLearnStats;
  LLateClouds: TMuseClouds;
  LKeyModel: TMuseModel;
  LCraneModel: TMuseModel;
  LSymModel: TMuseModel;
  LSymPerm: TMuseModel;
  LSymRefl: TMuseModel;
  LSymTrans: TMuseModel;
  LKeyReader: TMemoryModelReader;
  LCraneReader: TMemoryModelReader;
  LSymReader: TMemoryModelReader;
  LGenOpts: TGenerationOptions;
  LReply: TReplyGraph;
  LCache: TCloudExplorationCache;
  LMask: TCloudMask;
  LAct: TCloudActivation;
  LFoundMarker: Boolean;
  I: Integer;
  LModeIdx: Integer;

  function CountHistoryAndContext(const AClouds: TMuseClouds;
    out AContext: Integer): Integer;
  var
    LC: TMuseCloud;
    LL: TCloudLink;
  begin
    Result := 0;
    AContext := 0;
    for LC in AClouds do
    begin
      if LC.Kind in [ckContext, ckHybrid] then
      begin
        Inc(AContext);
      end;
      for LL in LC.Links do
      begin
        if LL.Scope = clsHistory then
        begin
          Inc(Result);
        end;
      end;
    end;
  end;

  function MakeNoiseStream: TMemoryStream;
  var
    LBuf: TBytes;
    LCount: Integer;
    LIdx: Integer;
    LLeft: Integer;
    LState: Cardinal;
  begin
    Result := TMemoryStream.Create;
    SetLength(LBuf, 8192);
    LState := 1;
    LLeft := CNoiseBytes;
    while LLeft > 0 do
    begin
      LCount := Min(Length(LBuf), LLeft);
      for LIdx := 0 to LCount - 1 do
      begin
        LState := Cardinal((QWord(LState) * 1664525 + 1013904223) and $FFFFFFFF);
        LBuf[LIdx] := Byte(LState shr 24);
      end;
      Result.WriteBuffer(LBuf[0], LCount);
      Dec(LLeft, LCount);
    end;
    Result.Position := 0;
  end;

  function MakeTokenStream: TMemoryStream;
  var
    LIdx: Integer;
  begin
    Result := TMemoryStream.Create;
    for LIdx := 1 to CTokenRepeats do
    begin
      Result.WriteBuffer(CToken[1], Length(CToken));
    end;
    Result.Position := 0;
  end;

  function HasSeq(const AClouds: TMuseClouds;
    const ANeedle: RawByteString): Boolean;
  var
    LC: TMuseCloud;
  begin
    for LC in AClouds do
    begin
      if Pos(ANeedle, LC.Sequence) > 0 then
      begin
        Exit(True);
      end;
    end;
    Result := False;
  end;

  function GenModeOpts(const AModeIdx: Integer): TGenerationOptions;
  begin
    Result := DefaultGenerationOptions;
    Result.Lookup.Islands := 64;
    Result.CloudLookup := DefaultCloudLookupLimits;
    case AModeIdx of
      0:
      begin
        Result.CloudLookup.UseInCollapse := False;
        Result.CloudLookup.UseSpatialBias := False;
      end;
      1:
      begin
        Result.CloudLookup.UseInCollapse := True;
        Result.CloudLookup.UseSpatialBias := False;
      end;
    else
      Result.CloudLookup.UseInCollapse := True;
      Result.CloudLookup.UseSpatialBias := True;
    end;
  end;

begin
  { 1. Threshold parity across 128 KiB (no 131,072 B history/context cliff). }
  LModel0 := BuildModelFromExamples([
    'Remember amber token.', 'Which key? >a',
    'Remember blue token.', 'Which key? >b',
    'Remember amber token.', 'Which key? >a',
    'Remember blue token.', 'Which key? >b'
  ], 16, 32, 1, LIR0, LStats0);
  LModelPad := BuildModelFromExamples([
    'Remember amber token.', 'Which key? >a',
    'Remember blue token.', 'Which key? >b',
    'Remember amber token.', 'Which key? >a',
    'Remember blue token.', 'Which key? >b',
    StringOfChar('Q', 131000)
  ], 16, 32, 1, LIRPad, LStatsPad);
  LHist0 := CountHistoryAndContext(LModel0.Clouds, LCtx0);
  LHistPad := CountHistoryAndContext(LModelPad.Clouds, LCtxPad);
  Check((LHist0 > 0) and (LHist0 = LHistPad) and
    (LCtx0 > 0) and (LCtx0 = LCtxPad),
    '131 KiB padding broke cross-turn history links or context clouds');
  Check((LStatsPad.SelectedBytes = LStatsPad.ProcessedBytes) and
    (LStatsPad.OmittedBytes = 0) and (LStatsPad.TruncatedStages = 0) and
    (LStatsPad.ScratchBytes > 0),
    'Padded cloud run accounting or scratch spool mismatch');

  { 2. Order invariance across 1.1 MB noise before vs after recurring token. }
  SetLength(LByteIslands, 1);
  LByteIslands[0].Id := 1;
  SetLength(LByteIslands[0].Spans, 256);
  for I := 0 to 255 do
  begin
    LByteIslands[0].Spans[I] := RawByteString(AnsiChar(I));
  end;
  LOpts := DefaultCloudLearnOptions;
  LOpts.MaxClouds := 64;
  LOpts.MaxSequenceBytes := 24;
  LOpts.MaxMembersPerCloud := 24;
  LOpts.MaxGapBytes := 16;
  LOpts.MaxScratchBytes := 2 * 1024 * 1024;
  LOpts.Workers := 1;
  LOrderSources[0].ContentId := 'noise';
  LOrderSources[0].Selected := True;
  LOrderSources[0].Stream := MakeNoiseStream;
  LOrderSources[1].ContentId := 'token';
  LOrderSources[1].Selected := True;
  LOrderSources[1].Stream := MakeTokenStream;
  try
    LCloudsA := LearnClouds(LOrderSources, LByteIslands, LOpts, LOrderStatsA);
  finally
    LOrderSources[0].Stream.Free;
    LOrderSources[1].Stream.Free;
  end;
  LOrderSources[0].ContentId := 'token';
  LOrderSources[0].Stream := MakeTokenStream;
  LOrderSources[1].ContentId := 'noise';
  LOrderSources[1].Stream := MakeNoiseStream;
  try
    LCloudsB := LearnClouds(LOrderSources, LByteIslands, LOpts, LOrderStatsB);
  finally
    LOrderSources[0].Stream.Free;
    LOrderSources[1].Stream.Free;
  end;
  Check(HasSeq(LCloudsA, CToken) and HasSeq(LCloudsB, CToken),
    'Recurring token after 1.1 MB noise was dropped by candidate pool');
  Check((LOrderStatsA.OmittedBytes = 0) and (LOrderStatsA.TruncatedStages = 0) and
    (LOrderStatsA.SelectedBytes = LOrderStatsA.ProcessedBytes) and
    (LOrderStatsB.OmittedBytes = 0) and (LOrderStatsB.TruncatedStages = 0),
    'Order-invariance cloud run reported unexpected omissions');

  { 3. Full-corpus streaming past the old 64 MiB truncation wall (65 MiB). }
  LLateStream := TSyntheticLateStream.Create(C65MiB, CLateOff,
    CLateMarker, 4000);
  try
    LLateSource := Default(TLearningSource);
    LLateSource.ContentId := 'late-65mib';
    LLateSource.Selected := True;
    LLateSource.Stream := LLateStream;
    LOpts := DefaultCloudLearnOptions;
    LOpts.MaxClouds := 64;
    LOpts.MaxSequenceBytes := 24;
    LOpts.MaxMembersPerCloud := 24;
    LOpts.Workers := 4;
    LLateClouds := LearnClouds([LLateSource], LByteIslands, LOpts, LLateStats);
    LFoundMarker := HasSeq(LLateClouds, CLateMarker);
    Check(LFoundMarker,
      'Recurring marker at 64.5 MiB (beyond 64 MiB) was not discovered');
    Check((LLateStats.SelectedBytes = C65MiB) and
      (LLateStats.ProcessedBytes = C65MiB) and
      (LLateStats.OmittedBytes = 0) and
      (LLateStats.SampledBytes > 0) and
      (LLateStats.TruncatedStages = 0) and
      (LLateStats.ScratchBytes > 0),
      '65 MiB full-corpus cloud streaming accounting mismatch');
  finally
    LLateStream.Free;
  end;

  { 4. Hallway keys unseen filler & crane unseen gap across all cloud modes,
       plus MatchClouds retrieval diagnostics contract. }
  LKeyModel := BuildModelFromExamples([
    'An amber key. Which key? >a',
    'Use amber. Which key? >a',
    'Keep amber. Which key? >a',
    'A blue key. Which key? >b',
    'Use blue. Which key? >b',
    'Keep blue. Which key? >b'
  ], 16, 32, 1, LIR0, LStats0);
  LCraneModel := BuildModelFromExamples([
    'By the marsh the crane s',
    'Near the marsh the crane s',
    'At the marsh the crane s',
    'By the site the crane l',
    'Near the site the crane l',
    'At the site the crane l'
  ], 16, 32, 1, LIRPad, LStatsPad);
  LKeyReader := TMemoryModelReader.Create('key-gap', 'v2', LKeyModel, 16);
  LCraneReader := TMemoryModelReader.Create('crane-gap', 'v2', LCraneModel, 16);
  try
    ResetCloudCache(LCache);
    LMask := Default(TCloudMask);
    LAct := MatchClouds(LKeyReader, 'I chose amber down the hall. Which key? >',
      nil, nil, DefaultCloudLookupLimits, LMask, LCache);
    Check((LAct.CandidateCount >= Length(LAct.AdmittedIds)) and
      (Length(LAct.AdmittedIds) = Length(LAct.Clouds)) and
      (Length(LAct.AdmittedWidths) = Length(LAct.Clouds)) and
      (Length(LAct.AdmittedCauses) = Length(LAct.Clouds)) and
      (Length(LAct.Clouds) > 0),
      'MatchClouds retrieval diagnostics arrays are inconsistent');
    for LModeIdx := 0 to 2 do
    begin
      LGenOpts := GenModeOpts(LModeIdx);
      LReply := Generate(LKeyReader,
        'I chose amber down the hall. Which key? >', nil, LGenOpts);
      Check(LReply.Output = 'a',
        'Hallway key amber->a failed in mode ' + IntToStr(LModeIdx));
      LReply := Generate(LKeyReader,
        'I chose blue down the hall. Which key? >', nil, LGenOpts);
      Check(LReply.Output = 'b',
        'Hallway key blue->b failed in mode ' + IntToStr(LModeIdx));
      LReply := Generate(LCraneReader,
        'Beyond the marsh across the misty hills the crane ', nil, LGenOpts);
      Check(LReply.Output = 's',
        'Unseen crane marsh->s failed in mode ' + IntToStr(LModeIdx));
      LReply := Generate(LCraneReader,
        'Beyond the site across the misty hills the crane ', nil, LGenOpts);
      Check(LReply.Output = 'l',
        'Unseen crane site->l failed in mode ' + IntToStr(LModeIdx));
    end;
  finally
    LKeyReader.Free;
    LCraneReader.Free;
  end;

  { 5. Truly symmetric balanced siblings ('cue >x' / 'cue >y') must keep
       exact 0.500000 uncertainty under UseSpatialBias across learned,
       permuted, translated, and reflected placements. }
  LSymModel := BuildModelFromExamples([
    'cue >x', 'cue >y', 'cue >x', 'cue >y',
    'cue >x', 'cue >y', 'cue >x', 'cue >y'
  ], 16, 32, 1, LIR0, LStats0);
  LSymPerm := BuildModelFromExamples([
    'cue >y', 'cue >x', 'cue >y', 'cue >x',
    'cue >y', 'cue >x', 'cue >y', 'cue >x'
  ], 16, 32, 1, LIRPad, LStatsPad);
  LSymTrans := LSymModel;
  LSymTrans.Islands := Copy(LSymModel.Islands);
  LSymTrans.Clouds := Copy(LSymModel.Clouds);
  for I := 0 to High(LSymTrans.Islands) do
  begin
    Inc(LSymTrans.Islands[I].Position.X, 500000);
  end;
  for I := 0 to High(LSymTrans.Clouds) do
  begin
    Inc(LSymTrans.Clouds[I].Position.X, 500000);
  end;
  LSymRefl := LSymModel;
  LSymRefl.Islands := Copy(LSymModel.Islands);
  LSymRefl.Clouds := Copy(LSymModel.Clouds);
  for I := 0 to High(LSymRefl.Islands) do
  begin
    LSymRefl.Islands[I].Position.X := -LSymRefl.Islands[I].Position.X;
  end;
  for I := 0 to High(LSymRefl.Clouds) do
  begin
    LSymRefl.Clouds[I].Position.X := -LSymRefl.Clouds[I].Position.X;
  end;
  LGenOpts := GenModeOpts(2);
  for LModeIdx := 0 to 3 do
  begin
    case LModeIdx of
      0:
        LSymReader := TMemoryModelReader.Create('sym', 'learned', LSymModel, 16);
      1:
        LSymReader := TMemoryModelReader.Create('sym', 'perm', LSymPerm, 16);
      2:
        LSymReader := TMemoryModelReader.Create('sym', 'trans', LSymTrans, 16);
    else
      LSymReader := TMemoryModelReader.Create('sym', 'refl', LSymRefl, 16);
    end;
    try
      LReply := Generate(LSymReader, 'cue >', nil, LGenOpts);
      Check(Abs(LReply.Uncertainty - 0.5) < 1e-12,
        'Symmetric balanced spatial bias broke 0.500000 uncertainty on mode ' +
        IntToStr(LModeIdx));
    finally
      LSymReader.Free;
    end;
  end;
  WriteLn('Wave 2 full-corpus streaming, specificity & spatial symmetry: OK');
end;

begin
  CheckC02SequenceDiscovery;
  CheckC03ContextualLinksAndXor;
  CheckC03GeometryAndRelabeling;
  CheckWave2FullCorpusAndSpecificity;
  WriteLn('PASS Muse clouds');
end.
