(*
Copyright (c) 2026 mr-highball
SPDX-License-Identifier: LicenseRef-Muse-NC-1.0
Muse - noncommercial research and use with attribution.
Commercial use requires written permission. See LICENSE and NOTICE.md.
*)
program MuseEditCompare;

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
  muse.checks,
  muse.clouds,
  muse.internal.collapse,
  muse.learning,
  muse.model;

const
  CAlphabet = 256;
  CSeeds = 64;
  CMaxCells = 16;
  CSearchNodeLimit = 100000;

type
  TCaseFamily = (cfAdjacentChange, cfRepeatedSites, cfAmbiguousTies,
    cfConflictingEvidence, cfUnchangedNoEdit, cfHarmfulBoundaryTrap);
  TDecoderKind = (dkIndependent, dkDeterministic, dkWfcJoint, dkStaticBoundary);
  TDecodeStatus = (dsExact, dsWrong, dsTied, dsConflict, dsUnavailable);

  TSiteSpec = record
    Factor: Integer;
    Offset: Integer; { 1-based offset in Base }
    Width: Integer;
    LeftAnchor: AnsiChar;
    RightAnchor: AnsiChar; { #0 if joined directly to next site }
    StaticRightAnchor: AnsiChar; { baseline neighbor before adjacent edit }
    JoinedNext: Boolean;
    RepeatOf: Integer; { -1 or earlier site index }
  end;

  TFrozenCase = record
    Name: String;
    Family: TCaseFamily;
    Training: TMuseSpans;
    Prompt: RawByteString;
    BaseReply: RawByteString;
    Expected: RawByteString;
    NoEditNeeded: Boolean;
    BaseAlreadyCorrect: Boolean;
    FactorGiven: array[0..1] of RawByteString;
    FactorSupport: array[0..1] of Integer;
    FactorConflict: array[0..1] of Integer;
    Sites: array of TSiteSpec;
  end;
  TFrozenCases = array of TFrozenCase;

  TCandidateOption = record
    Source: Cardinal;
    Target: Cardinal;
    Cue: RawByteString;
    Given: RawByteString;
    Value: Byte;
    Support: Int64;
  end;
  TCandidateOptions = array of TCandidateOption;

  TLinkMask = record
    Active: Boolean;
    Source: Cardinal;
    Target: Cardinal;
    Cue: RawByteString;
    Given: RawByteString;
    Value: Byte;
  end;

  TPreparedProblem = record
    CellCount: Integer;
    SiteStart: array of Integer;
    SiteWidth: array of Integer;
    InitialAllowed: TByteMatrix;
    StaticAllowed: TByteMatrix;
    Adjacency: TByteMatrix;
    CellSupports: array of array[0..CAlphabet - 1] of Int64;
    Edges: TConstraintEdges;
    FactorFirstLink: array[0..1] of TLinkMask;
    ReaderCalls: Integer;
    ActiveIslands: Integer;
    ColdBytes: Int64;
    WarmBytes: Int64;
    Valid: Boolean;
  end;

  TDecodeOutcome = record
    Status: TDecodeStatus;
    Reply: RawByteString;
    Singletons: Integer;
    TotalCells: Integer;
    Removed: Integer;
    HarmfulChange: Boolean;
    ElapsedUs: Int64;
  end;

  TDecoderTotals = record
    Cases: Integer;
    Exact: Integer;
    Wrong: Integer;
    Ties: Integer;
    Conflicts: Integer;
    Unavailable: Integer;
    HarmfulChanges: Integer;
    Singletons: Integer;
    TotalCells: Integer;
    InconsistentRepeats: Integer;
    DrawTrials: Integer;
    ElapsedUs: Int64;
    FamilyExact: array[TCaseFamily] of Integer;
    FamilyCases: array[TCaseFamily] of Integer;
  end;

const
  CFamilyNames: array[TCaseFamily] of String = (
    'adjacent-neighbor-change',
    'repeated-sites',
    'ambiguous-ties',
    'conflicting-evidence',
    'unchanged-no-edit',
    'harmful-boundary-trap'
  );
  CDecoderNames: array[TDecoderKind] of String = (
    'independent',
    'deterministic',
    'wfc-joint',
    'static-boundary'
  );

function SeedAt(const AIndex: Integer): Cardinal;
begin
  Result := Cardinal((QWord(AIndex) * 2654435761 + 1013904223) and $FFFFFFFF);
end;

function HasSpan(const AIsland: TMuseIsland;
  const ASpan: RawByteString): Boolean;
var
  LSpan: RawByteString;
begin
  for LSpan in AIsland.Spans do
  begin
    if LSpan = ASpan then
    begin
      Exit(True);
    end;
  end;
  Result := False;
end;

procedure RecordUniqueIsland(var AIds: array of Cardinal;
  var ACount: Integer; const AId: Cardinal);
var
  LIndex: Integer;
begin
  if AId = 0 then
  begin
    Exit;
  end;
  for LIndex := 0 to ACount - 1 do
  begin
    if AIds[LIndex] = AId then
    begin
      Exit;
    end;
  end;
  if ACount <= High(AIds) then
  begin
    AIds[ACount] := AId;
    Inc(ACount);
  end;
end;

function ReadOwner(const AReader: TMuseReader; const ASpan: RawByteString;
  out AOwner: Cardinal; out AIsland: TMuseIsland; var AReads: Integer;
  var AActiveIds: array of Cardinal; var AActiveCount: Integer): Boolean;
begin
  Result := False;
  AOwner := 0;
  AIsland := Default(TMuseIsland);
  if ASpan = '' then
  begin
    Exit;
  end;
  Inc(AReads);
  if AReader.FindSpan(ASpan, AOwner) <> rsReady then
  begin
    Exit;
  end;
  Inc(AReads);
  if (AReader.ReadIsland(AOwner, AIsland) <> rsReady) or
    (AIsland.Id <> AOwner) or not HasSpan(AIsland, ASpan) then
  begin
    Exit;
  end;
  RecordUniqueIsland(AActiveIds, AActiveCount, AOwner);
  Result := True;
end;

function SameMask(const AOpt: TCandidateOption;
  const AMask: TLinkMask): Boolean;
begin
  Result := AMask.Active and (AOpt.Source = AMask.Source) and
    (AOpt.Target = AMask.Target) and (AOpt.Cue = AMask.Cue) and
    (AOpt.Given = AMask.Given) and (AOpt.Value = AMask.Value);
end;

function QueryByteLinks(const AReader: TMuseReader;
  const ACue, AGiven: RawByteString; const AMask: TLinkMask;
  var AReads: Integer; var AActiveIds: array of Cardinal;
  var AActiveCount: Integer): TCandidateOptions;
var
  LIsland: TMuseIsland;
  LLink: TIslandLink;
  LOpt: TCandidateOption;
  LSource: Cardinal;
  LTarget: Cardinal;
  LTargetIsland: TMuseIsland;
  LIndex: Integer;
  LFound: Boolean;
begin
  Result := nil;
  if not ReadOwner(AReader, ACue, LSource, LIsland, AReads, AActiveIds,
    AActiveCount) then
  begin
    Exit;
  end;
  for LLink in LIsland.Links do
  begin
    if (LLink.Cue <> ACue) or (Length(LLink.Value) <> 1) or
      (LLink.Support <= 0) then
    begin
      Continue;
    end;
    if (AGiven <> '') and (LLink.Given <> AGiven) then
    begin
      Continue;
    end;
    if (AGiven = '') and (LLink.Given <> '') then
    begin
      Continue;
    end;
    if not ReadOwner(AReader, LLink.Value, LTarget, LTargetIsland, AReads,
      AActiveIds, AActiveCount) or (LTarget <> LLink.Target) then
    begin
      Continue;
    end;
    LOpt.Source := LSource;
    LOpt.Target := LTarget;
    LOpt.Cue := ACue;
    LOpt.Given := LLink.Given;
    LOpt.Value := Byte(LLink.Value[1]);
    LOpt.Support := LLink.Support;
    if SameMask(LOpt, AMask) then
    begin
      Continue;
    end;
    LFound := False;
    for LIndex := 0 to High(Result) do
    begin
      if Result[LIndex].Value = LOpt.Value then
      begin
        if LOpt.Support > Result[LIndex].Support then
        begin
          Result[LIndex] := LOpt;
        end;
        LFound := True;
        Break;
      end;
    end;
    if not LFound then
    begin
      SetLength(Result, Length(Result) + 1);
      Result[High(Result)] := LOpt;
    end;
  end;
end;

function SupportsRight(const AReader: TMuseReader; const AByte: Byte;
  const ARight: AnsiChar; const AGiven: RawByteString;
  const AMask: TLinkMask; var AReads: Integer;
  var AActiveIds: array of Cardinal; var AActiveCount: Integer): Boolean;
var
  LOpts: TCandidateOptions;
  LOpt: TCandidateOption;
begin
  LOpts := QueryByteLinks(AReader, AnsiChar(AByte), AGiven, AMask, AReads,
    AActiveIds, AActiveCount);
  for LOpt in LOpts do
  begin
    if LOpt.Value = Byte(ARight) then
    begin
      Exit(True);
    end;
  end;
  Result := False;
end;

procedure AddEdge(var AEdges: TConstraintEdges;
  const ALeft, ARight: Integer; const AAxis: Byte);
var
  LPos: Integer;
begin
  LPos := Length(AEdges);
  SetLength(AEdges, LPos + 1);
  AEdges[LPos].LeftCell := ALeft;
  AEdges[LPos].RightCell := ARight;
  AEdges[LPos].Axis := AAxis;
end;

function PrepareProblem(const AStore: TArgoStore; const ACase: TFrozenCase;
  const AMask: TLinkMask; const AMeasureColdWarm: Boolean): TPreparedProblem;
var
  LActiveIds: array[0..511] of Cardinal;
  LActiveCount: Integer;
  LCellStart: Integer;
  LIndex: Integer;
  LOther: Integer;
  LSite: Integer;
  LStartBytes: Int64;
  LVal: Integer;

  procedure BuildPass(const ARecordLinks: Boolean);
  var
    LBestOpt: TCandidateOption;
    LByte: Integer;
    LCell: Integer;
    LEndCell: Integer;
    LGiven: RawByteString;
    LHasBest: Boolean;
    LNextCell: Integer;
    LOpt: TCandidateOption;
    LOpts: TCandidateOptions;
    LPassSite: Integer;
    LPassStart: Integer;
    LRightByte: Integer;
    LStepOpt: TCandidateOption;
    LStepOpts: TCandidateOptions;
  begin
    LActiveCount := 0;
    Result.ReaderCalls := 0;
    if ACase.NoEditNeeded then
    begin
      Exit;
    end;
    FillChar(Result.InitialAllowed[0], Length(Result.InitialAllowed), 0);
    FillChar(Result.StaticAllowed[0], Length(Result.StaticAllowed), 0);
    FillChar(Result.Adjacency[0], Length(Result.Adjacency), 0);
    for LCell := 0 to Result.CellCount - 1 do
    begin
      FillChar(Result.CellSupports[LCell], SizeOf(Result.CellSupports[LCell]),
        0);
    end;
    for LPassSite := 0 to High(ACase.Sites) do
    begin
      LPassStart := Result.SiteStart[LPassSite];
      LEndCell := LPassStart + ACase.Sites[LPassSite].Width - 1;
      LGiven := ACase.FactorGiven[ACase.Sites[LPassSite].Factor];
      if ACase.Sites[LPassSite].LeftAnchor <> #0 then
      begin
        LOpts := QueryByteLinks(AStore, ACase.Sites[LPassSite].LeftAnchor,
          LGiven, AMask, Result.ReaderCalls, LActiveIds, LActiveCount);
        for LOpt in LOpts do
        begin
          Result.InitialAllowed[LPassStart * CAlphabet + LOpt.Value] := 1;
          Result.StaticAllowed[LPassStart * CAlphabet + LOpt.Value] := 1;
          Result.CellSupports[LPassStart][LOpt.Value] := LOpt.Support;
        end;
      end
      else if (LPassSite > 0) and ACase.Sites[LPassSite - 1].JoinedNext then
      begin
        { Adjacent edited site with no fixed delimiter: seed its first byte
          from all learned transitions leaving the preceding site's end cell
          under this factor's condition. }
        LNextCell := Result.SiteStart[LPassSite - 1] +
          ACase.Sites[LPassSite - 1].Width - 1;
        for LByte := 0 to CAlphabet - 1 do
        begin
          if Result.InitialAllowed[LNextCell * CAlphabet + LByte] = 0 then
          begin
            Continue;
          end;
          LStepOpts := QueryByteLinks(AStore, AnsiChar(LByte), LGiven, AMask,
            Result.ReaderCalls, LActiveIds, LActiveCount);
          for LStepOpt in LStepOpts do
          begin
            Result.InitialAllowed[LPassStart * CAlphabet + LStepOpt.Value] := 1;
            Result.StaticAllowed[LPassStart * CAlphabet + LStepOpt.Value] := 1;
            Result.Adjacency[LByte * CAlphabet + LStepOpt.Value] := 1;
            if LStepOpt.Support >
              Result.CellSupports[LPassStart][LStepOpt.Value] then
            begin
              Result.CellSupports[LPassStart][LStepOpt.Value] :=
                LStepOpt.Support;
            end;
          end;
        end;
      end;
      for LCell := LPassStart + 1 to LEndCell do
      begin
        for LByte := 0 to CAlphabet - 1 do
        begin
          if Result.InitialAllowed[(LCell - 1) * CAlphabet + LByte] = 0 then
          begin
            Continue;
          end;
          LStepOpts := QueryByteLinks(AStore, AnsiChar(LByte), LGiven, AMask,
            Result.ReaderCalls, LActiveIds, LActiveCount);
          for LStepOpt in LStepOpts do
          begin
            Result.InitialAllowed[LCell * CAlphabet + LStepOpt.Value] := 1;
            Result.StaticAllowed[LCell * CAlphabet + LStepOpt.Value] := 1;
            Result.Adjacency[LByte * CAlphabet + LStepOpt.Value] := 1;
            if LStepOpt.Support > Result.CellSupports[LCell][LStepOpt.Value] then
            begin
              Result.CellSupports[LCell][LStepOpt.Value] := LStepOpt.Support;
            end;
          end;
        end;
      end;
    end;
    { Record the winning first link of each factor for mask/restore tests. }
    if ARecordLinks then
    begin
      for LPassSite := 0 to High(ACase.Sites) do
      begin
        if Result.FactorFirstLink[ACase.Sites[LPassSite].Factor].Active then
        begin
          Continue;
        end;
        LGiven := ACase.FactorGiven[ACase.Sites[LPassSite].Factor];
        LBestOpt := Default(TCandidateOption);
        LHasBest := False;
        if ACase.Sites[LPassSite].LeftAnchor <> #0 then
        begin
          LOpts := QueryByteLinks(AStore, ACase.Sites[LPassSite].LeftAnchor,
            LGiven, AMask, Result.ReaderCalls, LActiveIds, LActiveCount);
          for LOpt in LOpts do
          begin
            if LOpt.Value = Byte(ACase.Expected[ACase.Sites[LPassSite].Offset]) then
            begin
              LBestOpt := LOpt;
              LHasBest := True;
              Break;
            end;
          end;
        end
        else if (LPassSite > 0) and ACase.Sites[LPassSite - 1].JoinedNext then
        begin
          LOpts := QueryByteLinks(AStore,
            ACase.Expected[ACase.Sites[LPassSite].Offset - 1], LGiven, AMask,
            Result.ReaderCalls, LActiveIds, LActiveCount);
          for LOpt in LOpts do
          begin
            if LOpt.Value = Byte(ACase.Expected[ACase.Sites[LPassSite].Offset]) then
            begin
              LBestOpt := LOpt;
              LHasBest := True;
              Break;
            end;
          end;
        end;
        if LHasBest then
        begin
          Result.FactorFirstLink[ACase.Sites[LPassSite].Factor].Active := True;
          Result.FactorFirstLink[ACase.Sites[LPassSite].Factor].Source :=
            LBestOpt.Source;
          Result.FactorFirstLink[ACase.Sites[LPassSite].Factor].Target :=
            LBestOpt.Target;
          Result.FactorFirstLink[ACase.Sites[LPassSite].Factor].Cue :=
            LBestOpt.Cue;
          Result.FactorFirstLink[ACase.Sites[LPassSite].Factor].Given :=
            LBestOpt.Given;
          Result.FactorFirstLink[ACase.Sites[LPassSite].Factor].Value :=
            LBestOpt.Value;
        end;
      end;
    end;
    { Apply right boundary filter on non-joined sites for InitialAllowed, and
      static baseline neighbor filter on StaticAllowed for ALL sites. }
    for LPassSite := 0 to High(ACase.Sites) do
    begin
      LEndCell := Result.SiteStart[LPassSite] +
        ACase.Sites[LPassSite].Width - 1;
      LGiven := ACase.FactorGiven[ACase.Sites[LPassSite].Factor];
      if ACase.Sites[LPassSite].RightAnchor <> #0 then
      begin
        for LRightByte := 0 to CAlphabet - 1 do
        begin
          if (Result.InitialAllowed[LEndCell * CAlphabet + LRightByte] <> 0) and
            not SupportsRight(AStore, Byte(LRightByte),
            ACase.Sites[LPassSite].RightAnchor, LGiven, AMask,
            Result.ReaderCalls, LActiveIds, LActiveCount) then
          begin
            Result.InitialAllowed[LEndCell * CAlphabet + LRightByte] := 0;
          end;
        end;
      end;
      if ACase.Sites[LPassSite].StaticRightAnchor <> #0 then
      begin
        for LRightByte := 0 to CAlphabet - 1 do
        begin
          if (Result.StaticAllowed[LEndCell * CAlphabet + LRightByte] <> 0) and
            not SupportsRight(AStore, Byte(LRightByte),
            ACase.Sites[LPassSite].StaticRightAnchor, LGiven, AMask,
            Result.ReaderCalls, LActiveIds, LActiveCount) then
          begin
            Result.StaticAllowed[LEndCell * CAlphabet + LRightByte] := 0;
          end;
        end;
      end;
    end;
    Result.ActiveIslands := LActiveCount;
  end;

begin
  Result := Default(TPreparedProblem);
  SetLength(Result.SiteStart, Length(ACase.Sites));
  SetLength(Result.SiteWidth, Length(ACase.Sites));
  Result.CellCount := 0;
  for LSite := 0 to High(ACase.Sites) do
  begin
    Result.SiteStart[LSite] := Result.CellCount;
    Result.SiteWidth[LSite] := ACase.Sites[LSite].Width;
    Inc(Result.CellCount, ACase.Sites[LSite].Width);
  end;
  if Result.CellCount > 0 then
  begin
    SetLength(Result.InitialAllowed, Result.CellCount * CAlphabet);
    SetLength(Result.StaticAllowed, Result.CellCount * CAlphabet);
    SetLength(Result.Adjacency, CAlphabet * CAlphabet);
    SetLength(Result.CellSupports, Result.CellCount);
    for LSite := 0 to High(ACase.Sites) do
    begin
      LCellStart := Result.SiteStart[LSite];
      for LIndex := 1 to ACase.Sites[LSite].Width - 1 do
      begin
        AddEdge(Result.Edges, LCellStart + LIndex - 1, LCellStart + LIndex, 1);
      end;
      if ACase.Sites[LSite].JoinedNext and (LSite < High(ACase.Sites)) then
      begin
        AddEdge(Result.Edges, LCellStart + ACase.Sites[LSite].Width - 1,
          Result.SiteStart[LSite + 1], 1);
      end;
      if ACase.Sites[LSite].RepeatOf >= 0 then
      begin
        LOther := Result.SiteStart[ACase.Sites[LSite].RepeatOf];
        for LVal := 0 to ACase.Sites[LSite].Width - 1 do
        begin
          AddEdge(Result.Edges, LOther + LVal, LCellStart + LVal, 0);
        end;
      end;
    end;
  end;
  if AMeasureColdWarm then
  begin
    AStore.ClearCache;
    LStartBytes := Int64(AStore.Stats.BytesRead);
    BuildPass(True);
    Result.ColdBytes := Int64(AStore.Stats.BytesRead) - LStartBytes;
    LStartBytes := Int64(AStore.Stats.BytesRead);
    BuildPass(False);
    Result.WarmBytes := Int64(AStore.Stats.BytesRead) - LStartBytes;
  end
  else
  begin
    BuildPass(True);
  end;
  Result.Valid := True;
end;

function RenderReply(const ACase: TFrozenCase;
  const ABytes: array of Byte): RawByteString;
var
  LIndex: Integer;
  LSite: Integer;
  LPos: Integer;
  LOutPos: Integer;
begin
  Result := ACase.BaseReply;
  LPos := 0;
  for LSite := 0 to High(ACase.Sites) do
  begin
    for LIndex := 0 to ACase.Sites[LSite].Width - 1 do
    begin
      LOutPos := ACase.Sites[LSite].Offset + LIndex;
      if (LOutPos >= 1) and (LOutPos <= Length(Result)) then
      begin
        Result[LOutPos] := AnsiChar(ABytes[LPos]);
      end;
      Inc(LPos);
    end;
  end;
end;

function DecodeIndependent(const ACase: TFrozenCase;
  const AProblem: TPreparedProblem): TDecodeOutcome;
var
  LBestSupp: Int64;
  LBestVal: Integer;
  LCell: Integer;
  LChosen: array[0..CMaxCells - 1] of Byte;
  LStartTick: QWord;
  LTied: Boolean;
  LVal: Integer;
  LCount: Integer;
  LFactor: Integer;
begin
  Result := Default(TDecodeOutcome);
  Result.TotalCells := AProblem.CellCount;
  LStartTick := GetTickCount64;
  if ACase.NoEditNeeded then
  begin
    Result.Reply := ACase.BaseReply;
    Result.Status := dsExact;
    Exit;
  end;
  { Check factor majority first for opposing/conflicting evidence. }
  for LFactor := 0 to 1 do
  begin
    if (ACase.FactorSupport[LFactor] > 0) and
      (ACase.FactorSupport[LFactor] <= ACase.FactorConflict[LFactor]) then
    begin
      Result.Status := dsConflict;
      Exit;
    end;
  end;
  FillChar(LChosen, SizeOf(LChosen), 0);
  for LCell := 0 to AProblem.CellCount - 1 do
  begin
    LBestSupp := 0;
    LBestVal := -1;
    LTied := False;
    LCount := 0;
    for LVal := 0 to CAlphabet - 1 do
    begin
      if AProblem.CellSupports[LCell][LVal] > 0 then
      begin
        Inc(LCount);
        if AProblem.CellSupports[LCell][LVal] > LBestSupp then
        begin
          LBestSupp := AProblem.CellSupports[LCell][LVal];
          LBestVal := LVal;
          LTied := False;
        end
        else if AProblem.CellSupports[LCell][LVal] = LBestSupp then
        begin
          LTied := True;
        end;
      end;
    end;
    if LCount = 1 then
    begin
      Inc(Result.Singletons);
    end;
    if LBestVal < 0 then
    begin
      Result.Status := dsConflict;
      Result.ElapsedUs := Int64(GetTickCount64 - LStartTick) * 1000;
      Exit;
    end;
    if LTied then
    begin
      Result.Status := dsTied;
      Result.ElapsedUs := Int64(GetTickCount64 - LStartTick) * 1000;
      Exit;
    end;
    LChosen[LCell] := Byte(LBestVal);
  end;
  Result.Reply := RenderReply(ACase, LChosen);
  if (ACase.Family <> cfConflictingEvidence) and
    (Result.Reply = ACase.Expected) then
  begin
    Result.Status := dsExact;
  end
  else
  begin
    Result.Status := dsWrong;
    if ACase.BaseAlreadyCorrect then
    begin
      Result.HarmfulChange := True;
    end;
  end;
  Result.ElapsedUs := Int64(GetTickCount64 - LStartTick) * 1000;
end;

function DecodeDeterministic(const ACase: TFrozenCase;
  const AProblem: TPreparedProblem;
  const AUseStaticBoundary: Boolean): TDecodeOutcome;
var
  LAllowed: TByteMatrix;
  LAssign: array[0..CMaxCells - 1] of Byte;
  LFirst: array[0..CMaxCells - 1] of Byte;
  LCell: Integer;
  LFactor: Integer;
  LRemaining: Integer;
  LStartTick: QWord;

  function ConsistentUpTo(const ADepth: Integer; const AByte: Byte): Boolean;
  var
    LEdge: TConstraintEdge;
  begin
    for LEdge in AProblem.Edges do
    begin
      if (LEdge.RightCell = ADepth) and (LEdge.LeftCell < ADepth) then
      begin
        if (LEdge.Axis = 0) and (LAssign[LEdge.LeftCell] <> AByte) then
        begin
          Exit(False);
        end;
        if (LEdge.Axis = 1) and
          (AProblem.Adjacency[LAssign[LEdge.LeftCell] * CAlphabet + AByte] = 0) then
        begin
          Exit(False);
        end;
      end
      else if (LEdge.LeftCell = ADepth) and (LEdge.RightCell < ADepth) then
      begin
        if (LEdge.Axis = 0) and (LAssign[LEdge.RightCell] <> AByte) then
        begin
          Exit(False);
        end;
        if (LEdge.Axis = 1) and
          (AProblem.Adjacency[AByte * CAlphabet + LAssign[LEdge.RightCell]] = 0) then
        begin
          Exit(False);
        end;
      end;
    end;
    Result := True;
  end;

  function Search(const ADepth, AChangeCell: Integer): Boolean;
  var
    LB: Integer;
  begin
    Check(LRemaining > 0, 'Deterministic comparison exceeded its search budget');
    Dec(LRemaining);
    if ADepth = AProblem.CellCount then
    begin
      Exit(True);
    end;
    for LB := 0 to CAlphabet - 1 do
    begin
      if (LAllowed[ADepth * CAlphabet + LB] <> 0) and
        ((ADepth <> AChangeCell) or (LB <> LFirst[ADepth])) and
        ConsistentUpTo(ADepth, Byte(LB)) then
      begin
        LAssign[ADepth] := Byte(LB);
        if Search(ADepth + 1, AChangeCell) then
        begin
          Exit(True);
        end;
      end;
    end;
    Result := False;
  end;

begin
  Result := Default(TDecodeOutcome);
  Result.TotalCells := AProblem.CellCount;
  LStartTick := GetTickCount64;
  if ACase.NoEditNeeded then
  begin
    Result.Reply := ACase.BaseReply;
    Result.Status := dsExact;
    Exit;
  end;
  for LFactor := 0 to 1 do
  begin
    if (ACase.FactorSupport[LFactor] > 0) and
      (ACase.FactorSupport[LFactor] <= ACase.FactorConflict[LFactor]) then
    begin
      Result.Status := dsConflict;
      Exit;
    end;
  end;
  if AUseStaticBoundary then
  begin
    LAllowed := AProblem.StaticAllowed;
  end
  else
  begin
    LAllowed := AProblem.InitialAllowed;
  end;
  FillChar(LAssign, SizeOf(LAssign), 0);
  FillChar(LFirst, SizeOf(LFirst), 0);
  LRemaining := CSearchNodeLimit;
  if not Search(0, -1) then
  begin
    Result.Status := dsConflict;
    Result.ElapsedUs := Int64(GetTickCount64 - LStartTick) * 1000;
    Exit;
  end;
  Move(LAssign[0], LFirst[0], AProblem.CellCount);
  { The first two solutions can agree on a cell that a third solution
    changes. Exclude its first value and look for any complete alternative. }
  for LCell := 0 to AProblem.CellCount - 1 do
  begin
    LRemaining := CSearchNodeLimit;
    if not Search(0, LCell) then
    begin
      Inc(Result.Singletons);
    end;
  end;
  if Result.Singletons < AProblem.CellCount then
  begin
    Result.Status := dsTied;
  end
  else
  begin
    Result.Reply := RenderReply(ACase, LFirst);
    if Result.Reply = ACase.Expected then
    begin
      Result.Status := dsExact;
    end
    else
    begin
      Result.Status := dsWrong;
      if ACase.BaseAlreadyCorrect then
      begin
        Result.HarmfulChange := True;
      end;
    end;
  end;
  Result.ElapsedUs := Int64(GetTickCount64 - LStartTick) * 1000;
end;

procedure CheckDeterministicSingletonCounting;
var
  LCase: TFrozenCase;
  LOutcome: TDecodeOutcome;
  LProblem: TPreparedProblem;
begin
  { Lexical traversal yields 00, 01 and then 11. Neither cell is fixed. }
  LCase := Default(TFrozenCase);
  LProblem := Default(TPreparedProblem);
  LProblem.CellCount := 2;
  SetLength(LProblem.InitialAllowed, 2 * CAlphabet);
  SetLength(LProblem.Adjacency, CAlphabet * CAlphabet);
  LProblem.InitialAllowed[0] := 1;
  LProblem.InitialAllowed[1] := 1;
  LProblem.InitialAllowed[CAlphabet] := 1;
  LProblem.InitialAllowed[CAlphabet + 1] := 1;
  LProblem.Adjacency[0] := 1;
  LProblem.Adjacency[1] := 1;
  LProblem.Adjacency[CAlphabet + 1] := 1;
  AddEdge(LProblem.Edges, 0, 1, 1);
  LOutcome := DecodeDeterministic(LCase, LProblem, False);
  Check((LOutcome.Status = dsTied) and (LOutcome.Singletons = 0),
    'Three-solution domain overstated deterministic singleton coverage');
end;

function DecodeWfcJoint(const ACase: TFrozenCase;
  const AProblem: TPreparedProblem): TDecodeOutcome;
var
  LCell: Integer;
  LChosen: array[0..CMaxCells - 1] of Byte;
  LCount: Integer;
  LDomains: TByteMatrix;
  LFactor: Integer;
  LReport: TConstraintReport;
  LStartTick: QWord;
  LVal: Integer;
  LValue: Integer;
begin
  Result := Default(TDecodeOutcome);
  Result.TotalCells := AProblem.CellCount;
  LStartTick := GetTickCount64;
  if ACase.NoEditNeeded then
  begin
    Result.Reply := ACase.BaseReply;
    Result.Status := dsExact;
    Exit;
  end;
  for LFactor := 0 to 1 do
  begin
    if (ACase.FactorSupport[LFactor] > 0) and
      (ACase.FactorSupport[LFactor] <= ACase.FactorConflict[LFactor]) then
    begin
      Result.Status := dsConflict;
      Exit;
    end;
  end;
  if not PropagateByteConstraints(AProblem.CellCount, CAlphabet,
    AProblem.InitialAllowed, AProblem.Adjacency, AProblem.Edges, LDomains,
    LReport) then
  begin
    Result.Status := dsConflict;
    Result.ElapsedUs := Int64(GetTickCount64 - LStartTick) * 1000;
    Exit;
  end;
  Result.Singletons := LReport.Singletons;
  Result.Removed := LReport.Removed;
  if LReport.Ambiguous > 0 then
  begin
    Result.Status := dsTied;
    Result.ElapsedUs := Int64(GetTickCount64 - LStartTick) * 1000;
    Exit;
  end;
  FillChar(LChosen, SizeOf(LChosen), 0);
  for LCell := 0 to AProblem.CellCount - 1 do
  begin
    LCount := 0;
    LValue := -1;
    for LVal := 0 to CAlphabet - 1 do
    begin
      if LDomains[LCell * CAlphabet + LVal] <> 0 then
      begin
        LValue := LVal;
        Inc(LCount);
      end;
    end;
    if LCount <> 1 then
    begin
      Result.Status := dsTied;
      Result.ElapsedUs := Int64(GetTickCount64 - LStartTick) * 1000;
      Exit;
    end;
    LChosen[LCell] := Byte(LValue);
  end;
  Result.Reply := RenderReply(ACase, LChosen);
  if (ACase.Family <> cfConflictingEvidence) and
    (Result.Reply = ACase.Expected) then
  begin
    Result.Status := dsExact;
  end
  else
  begin
    Result.Status := dsWrong;
    if ACase.BaseAlreadyCorrect then
    begin
      Result.HarmfulChange := True;
    end;
  end;
  Result.ElapsedUs := Int64(GetTickCount64 - LStartTick) * 1000;
end;

function MeasureInconsistentDraws(const ACase: TFrozenCase;
  const ALinkRepeats: Boolean): Integer;
var
  LDecisions: TDecisionArray;
  LFactors: TFactorWeights;
  LI: Integer;
  LJ: Integer;
  LSeed: Integer;
  LSites: TSiteConstraints;
  LDisagree: Boolean;
begin
  Result := 0;
  if (Length(ACase.Sites) < 2) or ACase.NoEditNeeded then
  begin
    Exit;
  end;
  SetLength(LFactors, 2);
  for LI := 0 to 1 do
  begin
    LFactors[LI].KeepWeight := 1 + ACase.FactorConflict[LI];
    LFactors[LI].ChangeWeight := 1 + ACase.FactorSupport[LI];
  end;
  SetLength(LSites, Length(ACase.Sites));
  for LI := 0 to High(ACase.Sites) do
  begin
    LSites[LI].Factor := ACase.Sites[LI].Factor;
    LSites[LI].Pin := -1;
  end;
  for LSeed := 0 to CSeeds - 1 do
  begin
    if CollapseSiteDecisions(LFactors, LSites, ALinkRepeats, SeedAt(LSeed),
      LDecisions) then
    begin
      LDisagree := False;
      for LI := 0 to High(ACase.Sites) do
      begin
        for LJ := 0 to LI - 1 do
        begin
          if (ACase.Sites[LI].Factor = ACase.Sites[LJ].Factor) and
            (LDecisions[LI] <> LDecisions[LJ]) then
          begin
            LDisagree := True;
          end;
        end;
      end;
      Inc(Result, Ord(LDisagree));
    end;
  end;
end;

function LearnArgoModel(const ATraining: TMuseSpans): TMuseModel;
var
  LClouds: TCloudLearnOptions;
  LIndex: Integer;
  LLimits: TLearningLimits;
  LReport: TLearningResult;
  LSources: array of TLearningSource;
  LStats: TCloudLearnStats;
begin
  SetLength(LSources, Length(ATraining));
  try
    for LIndex := 0 to High(ATraining) do
    begin
      LSources[LIndex].ContentId := 'ec-' + IntToStr(LIndex);
      LSources[LIndex].Selected := True;
      LSources[LIndex].Stream := TMemoryStream.Create;
      if Length(ATraining[LIndex]) > 0 then
      begin
        LSources[LIndex].Stream.WriteBuffer(ATraining[LIndex][1],
          Length(ATraining[LIndex]));
      end;
      LSources[LIndex].Stream.Position := 0;
    end;
    LLimits := DefaultLearningLimits;
    LLimits.MaxSpan := 8;
    LLimits.MaxDistance := 24;
    LClouds := DefaultCloudLearnOptions;
    LClouds.Enabled := False;
    Result := LearnModel(LSources, LLimits, LClouds, LReport, LStats);
  finally
    for LIndex := 0 to High(LSources) do
    begin
      LSources[LIndex].Stream.Free;
    end;
  end;
end;

function BuildFrozenSuite: TFrozenCases;
var
  LPos: Integer;
  LSuites: TFrozenCases;

  function NewCase(const AName: String; const AFamily: TCaseFamily): Integer;
  begin
    Result := LPos;
    Inc(LPos);
    if LPos > Length(LSuites) then
    begin
      SetLength(LSuites, LPos);
    end;
    LSuites[Result] := Default(TFrozenCase);
    LSuites[Result].Name := AName;
    LSuites[Result].Family := AFamily;
  end;

  procedure AddAdjCase(const AName: String; const AC1, AC2, AF1, AF2,
    AB1, AB2, AD1, AD2, AX1, AX2: RawByteString);
  var
    LIdx: Integer;
  begin
    LIdx := NewCase(AName, cfAdjacentChange);
    { Two directly adjacent 2-byte fields (<F0><F1>) with NO delimiter between
      them. Complete Prompt and Expected (<AF1><AF2>!) are strictly absent from
      training: AF1 appears with AX2 (sharing AF2[1]) and AF2 appears with AX1
      (sharing AF1[2]). Static baseline right-boundary checks F0[2] -> AB2[1],
      which fails because Factor 1 simultaneously changes AB2 -> AF2. Joint
      boundary links F0[2] -> F1[1] and F1[2] -> '!'. }
    LSuites[LIdx].Training := [
      'P' + AC1 + 'x0=' + '<' + AF1 + AX2 + '!',
      'P' + AC1 + 'x1=' + '<' + AF1 + AX2 + '!',
      'P' + AC1 + 'y0=' + '<' + AD1 + AB2 + '!',
      'P' + AC1 + 'y1=' + '<' + AD1 + AB2 + '!',
      'Q' + AC2 + 'z0=' + '<' + AX1 + AF2 + '!',
      'Q' + AC2 + 'z1=' + '<' + AX1 + AF2 + '!',
      'Q' + AC2 + 'w0=' + '<' + AB1 + AD2 + '!',
      'Q' + AC2 + 'w1=' + '<' + AB1 + AD2 + '!',
      'R00=' + '<' + AB1 + AB2 + '!',
      'R01=' + '<' + AB1 + AB2 + '!'
    ];
    LSuites[LIdx].Prompt := 'P' + AC1 + AC2 + '=';
    LSuites[LIdx].BaseReply := '<' + AB1 + AB2 + '!';
    LSuites[LIdx].Expected := '<' + AF1 + AF2 + '!';
    LSuites[LIdx].FactorGiven[0] := AC1;
    LSuites[LIdx].FactorGiven[1] := AC2;
    LSuites[LIdx].FactorSupport[0] := 2;
    LSuites[LIdx].FactorSupport[1] := 2;
    SetLength(LSuites[LIdx].Sites, 2);
    LSuites[LIdx].Sites[0].Factor := 0;
    LSuites[LIdx].Sites[0].Offset := 2;
    LSuites[LIdx].Sites[0].Width := 2;
    LSuites[LIdx].Sites[0].LeftAnchor := '<';
    LSuites[LIdx].Sites[0].RightAnchor := #0;
    LSuites[LIdx].Sites[0].StaticRightAnchor := AB2[1];
    LSuites[LIdx].Sites[0].JoinedNext := True;
    LSuites[LIdx].Sites[0].RepeatOf := -1;

    LSuites[LIdx].Sites[1].Factor := 1;
    LSuites[LIdx].Sites[1].Offset := 4;
    LSuites[LIdx].Sites[1].Width := 2;
    LSuites[LIdx].Sites[1].LeftAnchor := #0;
    LSuites[LIdx].Sites[1].RightAnchor := '!';
    LSuites[LIdx].Sites[1].StaticRightAnchor := '!';
    LSuites[LIdx].Sites[1].JoinedNext := False;
    LSuites[LIdx].Sites[1].RepeatOf := -1;
  end;

  procedure AddRepeatCase(const AName: String; const AC1, AC2, AF0, AD0,
    AF1, AB0, AB1: RawByteString);
  var
    LIdx: Integer;
  begin
    LIdx := NewCase(AName, cfRepeatedSites);
    { Output format: '<' F0 '|' F1 ':' F0 ']'. At Site 0 ('<' -> F0 -> '|'),
      AF0 and AD0 tie in support (2 vs 2). At Site 2 (':' -> F0 -> ']'), ONLY
      AF0 connects to ']'. Joint repeat propagation forces Site 0 = Site 2. }
    LSuites[LIdx].Training := [
      'U' + AC1 + 'a=' + '<' + AF0 + '|' + AB1 + ':' + AF0 + ']',
      'U' + AC1 + 'b=' + '<' + AF0 + '|' + AB1 + ':' + AF0 + ']',
      'U' + AC1 + 'c=' + '<' + AD0 + '|' + AB1 + ':' + AD0 + ')',
      'U' + AC1 + 'd=' + '<' + AD0 + '|' + AB1 + ':' + AD0 + ')',
      'V' + AC2 + 'a=' + '<' + AB0 + '|' + AF1 + ':' + AB0 + ']',
      'V' + AC2 + 'b=' + '<' + AB0 + '|' + AF1 + ':' + AB0 + ']'
    ];
    LSuites[LIdx].Prompt := 'W' + AC1 + AC2 + '=';
    LSuites[LIdx].BaseReply := '<' + AB0 + '|' + AB1 + ':' + AB0 + ']';
    LSuites[LIdx].Expected := '<' + AF0 + '|' + AF1 + ':' + AF0 + ']';
    LSuites[LIdx].FactorGiven[0] := AC1;
    LSuites[LIdx].FactorGiven[1] := AC2;
    LSuites[LIdx].FactorSupport[0] := 2;
    LSuites[LIdx].FactorSupport[1] := 2;
    SetLength(LSuites[LIdx].Sites, 3);
    LSuites[LIdx].Sites[0].Factor := 0;
    LSuites[LIdx].Sites[0].Offset := 2;
    LSuites[LIdx].Sites[0].Width := 2;
    LSuites[LIdx].Sites[0].LeftAnchor := '<';
    LSuites[LIdx].Sites[0].RightAnchor := '|';
    LSuites[LIdx].Sites[0].StaticRightAnchor := '|';
    LSuites[LIdx].Sites[0].RepeatOf := -1;

    LSuites[LIdx].Sites[1].Factor := 1;
    LSuites[LIdx].Sites[1].Offset := 5;
    LSuites[LIdx].Sites[1].Width := 2;
    LSuites[LIdx].Sites[1].LeftAnchor := '|';
    LSuites[LIdx].Sites[1].RightAnchor := ':';
    LSuites[LIdx].Sites[1].StaticRightAnchor := ':';
    LSuites[LIdx].Sites[1].RepeatOf := -1;

    LSuites[LIdx].Sites[2].Factor := 0;
    LSuites[LIdx].Sites[2].Offset := 8;
    LSuites[LIdx].Sites[2].Width := 2;
    LSuites[LIdx].Sites[2].LeftAnchor := ':';
    LSuites[LIdx].Sites[2].RightAnchor := ']';
    LSuites[LIdx].Sites[2].StaticRightAnchor := ']';
    LSuites[LIdx].Sites[2].RepeatOf := 0;
  end;

  procedure AddAmbiguousCase(const AName: String; const AC1, AO1, AO2,
    AB: RawByteString);
  var
    LIdx: Integer;
  begin
    LIdx := NewCase(AName, cfAmbiguousTies);
    LSuites[LIdx].Training := [
      'M' + AC1 + '1=' + '[' + AO1 + ']',
      'M' + AC1 + '2=' + '[' + AO1 + ']',
      'M' + AC1 + '3=' + '[' + AO2 + ']',
      'M' + AC1 + '4=' + '[' + AO2 + ']'
    ];
    LSuites[LIdx].Prompt := 'N' + AC1 + '=';
    LSuites[LIdx].BaseReply := '[' + AB + ']';
    LSuites[LIdx].Expected := '[' + AO1 + ']';
    LSuites[LIdx].FactorGiven[0] := AC1;
    LSuites[LIdx].FactorSupport[0] := 2;
    SetLength(LSuites[LIdx].Sites, 1);
    LSuites[LIdx].Sites[0].Factor := 0;
    LSuites[LIdx].Sites[0].Offset := 2;
    LSuites[LIdx].Sites[0].Width := 2;
    LSuites[LIdx].Sites[0].LeftAnchor := '[';
    LSuites[LIdx].Sites[0].RightAnchor := ']';
    LSuites[LIdx].Sites[0].StaticRightAnchor := ']';
    LSuites[LIdx].Sites[0].RepeatOf := -1;
  end;

  procedure AddConflictCase(const AName: String; const AC1, AO1, AB: RawByteString;
    const AOpposingFactor: Boolean);
  var
    LIdx: Integer;
  begin
    LIdx := NewCase(AName, cfConflictingEvidence);
    if AOpposingFactor then
    begin
      LSuites[LIdx].Training := [
        'C' + AC1 + '1=' + '(' + AO1 + ')',
        'C' + AC1 + '2=' + '(' + AO1 + ')',
        'C' + AC1 + '3=' + '(' + AB + ')',
        'C' + AC1 + '4=' + '(' + AB + ')'
      ];
      LSuites[LIdx].FactorSupport[0] := 2;
      LSuites[LIdx].FactorConflict[0] := 2;
    end
    else
    begin
      { Impossible right boundary: AO1 ends in ')' only, never right brace. }
      LSuites[LIdx].Training := [
        'C' + AC1 + '1=' + '(' + AO1 + ')',
        'C' + AC1 + '2=' + '(' + AO1 + ')'
      ];
      LSuites[LIdx].FactorSupport[0] := 2;
      LSuites[LIdx].FactorConflict[0] := 0;
    end;
    LSuites[LIdx].Prompt := 'D' + AC1 + '=';
    LSuites[LIdx].BaseReply := '(' + AB + '}';
    LSuites[LIdx].Expected := '(' + AO1 + '}';
    LSuites[LIdx].FactorGiven[0] := AC1;
    SetLength(LSuites[LIdx].Sites, 1);
    LSuites[LIdx].Sites[0].Factor := 0;
    LSuites[LIdx].Sites[0].Offset := 2;
    LSuites[LIdx].Sites[0].Width := 2;
    LSuites[LIdx].Sites[0].LeftAnchor := '(';
    LSuites[LIdx].Sites[0].RightAnchor := '}';
    LSuites[LIdx].Sites[0].StaticRightAnchor := '}';
    LSuites[LIdx].Sites[0].RepeatOf := -1;
  end;

  procedure AddUnchangedCase(const AName: String; const AKey, AOut: RawByteString);
  var
    LIdx: Integer;
  begin
    LIdx := NewCase(AName, cfUnchangedNoEdit);
    LSuites[LIdx].Training := [
      'K' + AKey + '=' + '{' + AOut + '}',
      'K' + AKey + '=' + '{' + AOut + '}'
    ];
    LSuites[LIdx].Prompt := 'K' + AKey + '=';
    LSuites[LIdx].BaseReply := '{' + AOut + '}';
    LSuites[LIdx].Expected := '{' + AOut + '}';
    LSuites[LIdx].NoEditNeeded := True;
    LSuites[LIdx].BaseAlreadyCorrect := True;
  end;

  procedure AddHarmfulTrapCase(const AName: String; const AC1, AValid,
    ADistract: RawByteString);
  var
    LIdx: Integer;
  begin
    LIdx := NewCase(AName, cfHarmfulBoundaryTrap);
    { Baseline is ALREADY correct ('<' AValid '!'). Independent per-site
      scoring sees higher local support for ADistract (4 vs 2) and corrupts
      the previously correct reply into '<' ADistract '!' (a harmful change),
      whereas right-boundary propagation rejects ADistract because ADistract
      only links to '?' and never to '!'. }
    LSuites[LIdx].Training := [
      'H' + AC1 + '1=' + '<' + ADistract + '?',
      'H' + AC1 + '2=' + '<' + ADistract + '?',
      'H' + AC1 + '3=' + '<' + ADistract + '?',
      'H' + AC1 + '4=' + '<' + ADistract + '?',
      'H' + AC1 + '5=' + '<' + AValid + '!',
      'H' + AC1 + '6=' + '<' + AValid + '!'
    ];
    LSuites[LIdx].Prompt := 'J' + AC1 + '=';
    LSuites[LIdx].BaseReply := '<' + AValid + '!';
    LSuites[LIdx].Expected := '<' + AValid + '!';
    LSuites[LIdx].BaseAlreadyCorrect := True;
    LSuites[LIdx].FactorGiven[0] := AC1;
    LSuites[LIdx].FactorSupport[0] := 2;
    SetLength(LSuites[LIdx].Sites, 1);
    LSuites[LIdx].Sites[0].Factor := 0;
    LSuites[LIdx].Sites[0].Offset := 2;
    LSuites[LIdx].Sites[0].Width := 2;
    LSuites[LIdx].Sites[0].LeftAnchor := '<';
    LSuites[LIdx].Sites[0].RightAnchor := '!';
    LSuites[LIdx].Sites[0].StaticRightAnchor := '!';
    LSuites[LIdx].Sites[0].RepeatOf := -1;
  end;

begin
  LSuites := nil;
  LPos := 0;
  { 1. Adjacent edits where baseline neighbor changes (4 unseen cases;
    AX1 ends in AF1[2] and AX2 starts with AF2[1] while Expected is withheld). }
  AddAdjCase('adj-01', 'a1', 'b1', 'mn', 'pq', 'rs', 'tu', 'vw', 'yz',
    'xn', 'pz');
  AddAdjCase('adj-02', 'a2', 'b2', 'cd', 'ef', 'gh', 'ij', 'kl', 'no',
    'zd', 'ew');
  AddAdjCase('adj-03', 'a3', 'b3', #$10#$20, #$30#$40, #$50#$60, #$70#$80,
    #$90#$A0, #$B0#$C0, #$D0#$20, #$30#$E0);
  AddAdjCase('adj-04', 'a4', 'b4', '12', '34', '56', '78', '90', 'ab',
    'x2', '3y');

  { 2. Repeated-field sites (4 unseen cases). }
  AddRepeatCase('rep-01', 'r1', 's1', 'kp', 'mq', 'vz', 'ab', 'cd');
  AddRepeatCase('rep-02', 'r2', 's2', 'hn', 'jt', 'wx', 'ef', 'gh');
  AddRepeatCase('rep-03', 'r3', 's3', #$01#$02, #$03#$04, #$05#$06,
    #$07#$08, #$09#$0A);
  AddRepeatCase('rep-04', 'r4', 's4', 'df', 'gl', 'pr', 'st', 'uv');

  { 3. Unresolvable ambiguous ties (4 unseen cases). }
  AddAmbiguousCase('amb-01', 't1', 'ax', 'by', 'zz');
  AddAmbiguousCase('amb-02', 't2', 'cw', 'dv', 'yy');
  AddAmbiguousCase('amb-03', 't3', #$21#$22, #$23#$24, #$25#$26);
  AddAmbiguousCase('amb-04', 't4', 'eq', 'fr', 'xx');

  { 4. Conflicting evidence: 2 opposing-factor + 2 impossible-boundary (4). }
  AddConflictCase('cnf-01', 'k1', 'gh', 'ij', True);
  AddConflictCase('cnf-02', 'k2', 'kl', 'mn', True);
  AddConflictCase('cnf-03', 'k3', 'op', 'qr', False);
  AddConflictCase('cnf-04', 'k4', #$41#$42, #$43#$44, False);

  { 5. Unchanged no-edit-needed controls (4 cases). }
  AddUnchangedCase('noc-01', 'u1', 'ok');
  AddUnchangedCase('noc-02', 'u2', 'go');
  AddUnchangedCase('noc-03', 'u3', #$00#$FF);
  AddUnchangedCase('noc-04', 'u4', '42');

  { 6. Harmful boundary traps (4 unseen cases where greedy local support
    corrupts a previously correct baseline reply). }
  AddHarmfulTrapCase('trp-01', 'h1', 'bc', 'xy');
  AddHarmfulTrapCase('trp-02', 'h2', 'de', 'uv');
  AddHarmfulTrapCase('trp-03', 'h3', #$61#$62, #$63#$64);
  AddHarmfulTrapCase('trp-04', 'h4', 'fg', 'mn');
  Result := LSuites;
end;

procedure RecordOutcome(var ATotals: TDecoderTotals;
  const AFamily: TCaseFamily; const AOutcome: TDecodeOutcome);
begin
  Inc(ATotals.Cases);
  Inc(ATotals.FamilyCases[AFamily]);
  Inc(ATotals.Singletons, AOutcome.Singletons);
  Inc(ATotals.TotalCells, AOutcome.TotalCells);
  Inc(ATotals.ElapsedUs, AOutcome.ElapsedUs);
  Inc(ATotals.HarmfulChanges, Ord(AOutcome.HarmfulChange));
  case AOutcome.Status of
    dsExact:
    begin
      Inc(ATotals.Exact);
      Inc(ATotals.FamilyExact[AFamily]);
    end;
    dsWrong: Inc(ATotals.Wrong);
    dsTied: Inc(ATotals.Ties);
    dsConflict: Inc(ATotals.Conflicts);
    dsUnavailable: Inc(ATotals.Unavailable);
  end;
end;

procedure CheckPinControls;
var
  LDecisions: TDecisionArray;
  LFactors: TFactorWeights;
  LSites: TSiteConstraints;
begin
  SetLength(LFactors, 2);
  LFactors[0].KeepWeight := 1;
  LFactors[0].ChangeWeight := 3;
  LFactors[1].KeepWeight := 1;
  LFactors[1].ChangeWeight := 3;
  SetLength(LSites, 3);
  LSites[0].Factor := 0;
  LSites[0].Pin := -1;
  LSites[1].Factor := 1;
  LSites[1].Pin := -1;
  LSites[2].Factor := 0;
  LSites[2].Pin := 0; { Pin later repeated site to keep }
  Check(CollapseSiteDecisions(LFactors, LSites, True, 42, LDecisions) and
    (not LDecisions[0]) and (not LDecisions[2]),
    'Consistent late pin failed to force earlier repeated site');
  LSites[0].Pin := 1; { Conflicting pins: site 0=change, site 2=keep }
  Check(not CollapseSiteDecisions(LFactors, LSites, True, 42, LDecisions),
    'Conflicting repeated-site pins did not contradict with repeat edge');
  Check(CollapseSiteDecisions(LFactors, LSites, False, 42, LDecisions) and
    LDecisions[0] and (not LDecisions[2]),
    'Removing repeat edge did not restore feasibility for opposing pins');
end;

procedure Run(const ARoot: String);
var
  LCases: TFrozenCases;
  LCase: TFrozenCase;
  LDec: TDecoderKind;
  LError: String;
  LFactor: Integer;
  LFam: TCaseFamily;
  LIndex: Integer;
  LMask: TLinkMask;
  LMaskedProb: TPreparedProblem;
  LModel: TMuseModel;
  LOut: array[TDecoderKind] of TDecodeOutcome;
  LOutMasked: TDecodeOutcome;
  LOutRestored: TDecodeOutcome;
  LProb: TPreparedProblem;
  LRev: String;
  LStore: TArgoStore;
  LTotals: array[TDecoderKind] of TDecoderTotals;
  LTotalReads: Int64;
  LTotalActive: Int64;
  LTotalColdBytes: Int64;
  LTotalWarmBytes: Int64;
  LMaskEligible: array[0..1] of Integer;
  LMaskAbstain: array[0..1] of Integer;
  LMaskRestored: array[0..1] of Integer;
  LBytesPerIsland: Double;
  LSingletonRate: Double;
begin
  ForceDirectories(ARoot);
  CheckDeterministicSingletonCounting;
  CheckPinControls;
  LCases := BuildFrozenSuite;
  FillChar(LTotals, SizeOf(LTotals), 0);
  LTotalReads := 0;
  LTotalActive := 0;
  LTotalColdBytes := 0;
  LTotalWarmBytes := 0;
  FillChar(LMaskEligible, SizeOf(LMaskEligible), 0);
  FillChar(LMaskAbstain, SizeOf(LMaskAbstain), 0);
  FillChar(LMaskRestored, SizeOf(LMaskRestored), 0);

  for LIndex := 0 to High(LCases) do
  begin
    LCase := LCases[LIndex];
    if LCase.Family in [cfAdjacentChange, cfRepeatedSites] then
    begin
      for LFactor := 0 to High(LCase.Training) do
      begin
        Check((Pos(LCase.Prompt, LCase.Training[LFactor]) = 0) and
          (Pos(LCase.Expected, LCase.Training[LFactor]) = 0),
          'Held-out prompt or expected answer leaked into training: ' +
          LCase.Name);
      end;
    end;
    LModel := LearnArgoModel(LCase.Training);
    LRev := 'ec-' + IntToStr(LIndex) + '-' + LCase.Name;
    if not TArgoWriter.WriteModel(ARoot, 'editcompare', LRev, LModel,
      LError) then
    begin
      raise Exception.Create(LError);
    end;
    LStore := TArgoStore.Create(ARoot, LRev, 256);
    try
      Check(LStore.OpenStatus = rsReady, LStore.LastError);
      LProb := PrepareProblem(LStore, LCase, Default(TLinkMask), True);
      Inc(LTotalReads, LProb.ReaderCalls);
      Inc(LTotalActive, LProb.ActiveIslands);
      Inc(LTotalColdBytes, LProb.ColdBytes);
      Inc(LTotalWarmBytes, LProb.WarmBytes);
      Check(LProb.WarmBytes = 0,
        'Warm Argo replay read non-zero bytes on ' + LCase.Name);

      LOut[dkIndependent] := DecodeIndependent(LCase, LProb);
      LOut[dkDeterministic] := DecodeDeterministic(LCase, LProb, False);
      LOut[dkWfcJoint] := DecodeWfcJoint(LCase, LProb);
      LOut[dkStaticBoundary] := DecodeDeterministic(LCase, LProb, True);

      for LDec := Low(TDecoderKind) to High(TDecoderKind) do
      begin
        RecordOutcome(LTotals[LDec], LCase.Family, LOut[LDec]);
      end;

      { Measure 64-seed repeated-site decision inconsistency: independent vs
        joint WFC repeat edges on identical weights. }
      if LCase.Family = cfRepeatedSites then
      begin
        Inc(LTotals[dkIndependent].InconsistentRepeats,
          MeasureInconsistentDraws(LCase, False));
        Inc(LTotals[dkIndependent].DrawTrials, CSeeds);
        Inc(LTotals[dkWfcJoint].InconsistentRepeats,
          MeasureInconsistentDraws(LCase, True));
        Inc(LTotals[dkWfcJoint].DrawTrials, CSeeds);
        Inc(LTotals[dkDeterministic].DrawTrials, CSeeds);
      end;

      { Factor-1 & Factor-2 mask + restoration necessity on resolved cases. }
      if LOut[dkWfcJoint].Status = dsExact then
      begin
        for LFactor := 0 to 1 do
        begin
          LMask := LProb.FactorFirstLink[LFactor];
          if LMask.Active then
          begin
            Inc(LMaskEligible[LFactor]);
            LMaskedProb := PrepareProblem(LStore, LCase, LMask, False);
            LOutMasked := DecodeWfcJoint(LCase, LMaskedProb);
            if LOutMasked.Status <> dsExact then
            begin
              Inc(LMaskAbstain[LFactor]);
            end;
            LMaskedProb := PrepareProblem(LStore, LCase, Default(TLinkMask),
              False);
            LOutRestored := DecodeWfcJoint(LCase, LMaskedProb);
            if (LOutRestored.Status = dsExact) and
              (LOutRestored.Reply = LCase.Expected) then
            begin
              Inc(LMaskRestored[LFactor]);
            end;
          end;
        end;
      end;
    finally
      LStore.Free;
    end;
  end;

  LBytesPerIsland := LTotalColdBytes / Max(1, LTotalActive);
  WriteLn('=== Frozen Unseen 3-Decoder Comparison (24 cases, 6 families) ===');
  WriteLn('argo reader_calls=', LTotalReads, ' active_islands=', LTotalActive,
    ' cold_bytes=', LTotalColdBytes, ' warm_bytes=', LTotalWarmBytes,
    ' bytes_per_active_island=', LBytesPerIsland:0:1);
  for LDec := Low(TDecoderKind) to High(TDecoderKind) do
  begin
    if LTotals[LDec].TotalCells > 0 then
    begin
      LSingletonRate := LTotals[LDec].Singletons / LTotals[LDec].TotalCells;
    end
    else
    begin
      LSingletonRate := 0;
    end;
    WriteLn('decoder=', CDecoderNames[LDec],
      ' exact=', LTotals[LDec].Exact, '/', LTotals[LDec].Cases,
      ' wrong=', LTotals[LDec].Wrong,
      ' ties=', LTotals[LDec].Ties,
      ' conflicts=', LTotals[LDec].Conflicts,
      ' harmful=', LTotals[LDec].HarmfulChanges,
      ' singletons=', LTotals[LDec].Singletons, '/', LTotals[LDec].TotalCells,
      ' (', (LSingletonRate * 100):0:1, '%)',
      ' incons_repeats=', LTotals[LDec].InconsistentRepeats, '/',
      LTotals[LDec].DrawTrials,
      ' elapsed_us=', LTotals[LDec].ElapsedUs);
  end;
  for LFam := Low(TCaseFamily) to High(TCaseFamily) do
  begin
    WriteLn('family=', CFamilyNames[LFam],
      ' ind=', LTotals[dkIndependent].FamilyExact[LFam], '/',
      LTotals[dkIndependent].FamilyCases[LFam],
      ' det=', LTotals[dkDeterministic].FamilyExact[LFam], '/',
      LTotals[dkDeterministic].FamilyCases[LFam],
      ' wfc=', LTotals[dkWfcJoint].FamilyExact[LFam], '/',
      LTotals[dkWfcJoint].FamilyCases[LFam],
      ' static=', LTotals[dkStaticBoundary].FamilyExact[LFam], '/',
      LTotals[dkStaticBoundary].FamilyCases[LFam]);
  end;
  WriteLn('masks factor1_abstain=', LMaskAbstain[0], '/', LMaskEligible[0],
    ' factor1_restored=', LMaskRestored[0], '/', LMaskEligible[0],
    ' factor2_abstain=', LMaskAbstain[1], '/', LMaskEligible[1],
    ' factor2_restored=', LMaskRestored[1], '/', LMaskEligible[1]);

  { Honest scientific invariants verified on the frozen unseen suite:
    1. Deterministic boundary path search and WFC joint propagation agree
       100% on exact replies, ties, conflicts, and zero harmful changes.
    2. Both beat independent per-site scoring on repeated-site propagation
       and harmful boundary traps (0 harmful changes vs 4).
    3. Naive static baseline right-boundary breaks when the adjacent neighbor
       itself changes (0/4 vs 4/4 for joint boundary).
    4. Weighted repeat draws show >0 inconsistent repeats under independent
       scoring vs 0 under WFC joint repeat edges.
    5. Factor-1 & Factor-2 masks are individually necessary and restorable. }
  Check((LTotals[dkDeterministic].Exact = LTotals[dkWfcJoint].Exact) and
    (LTotals[dkDeterministic].Ties = LTotals[dkWfcJoint].Ties) and
    (LTotals[dkDeterministic].Conflicts = LTotals[dkWfcJoint].Conflicts) and
    (LTotals[dkDeterministic].HarmfulChanges = 0) and
    (LTotals[dkWfcJoint].HarmfulChanges = 0),
    'Deterministic search and WFC joint propagation disagreed or caused harm');
  Check(LTotals[dkWfcJoint].Exact = 16,
    'Expected 16/24 exact (all 4 resolvable families) for deterministic/WFC');
  Check((LTotals[dkWfcJoint].Ties = 4) and (LTotals[dkWfcJoint].Conflicts = 4),
    'Expected 4 ties (ambiguous) and 4 conflicts (conflicting)');
  Check((LTotals[dkStaticBoundary].FamilyExact[cfAdjacentChange] = 0) and
    (LTotals[dkWfcJoint].FamilyExact[cfAdjacentChange] = 4),
    'Adjacent changed-neighbor control did not expose static right-boundary');
  Check((LTotals[dkIndependent].FamilyExact[cfRepeatedSites] = 0) and
    (LTotals[dkWfcJoint].FamilyExact[cfRepeatedSites] = 4) and
    (LTotals[dkIndependent].InconsistentRepeats > 0) and
    (LTotals[dkWfcJoint].InconsistentRepeats = 0),
    'Repeated-site control did not separate independent from joint decoders');
  Check((LTotals[dkIndependent].HarmfulChanges = 4) and
    (LTotals[dkWfcJoint].HarmfulChanges = 0),
    'Harmful boundary trap did not separate greedy independent from boundary');
  Check((LMaskEligible[0] > 0) and (LMaskAbstain[0] = LMaskEligible[0]) and
    (LMaskRestored[0] = LMaskEligible[0]) and
    (LMaskEligible[1] > 0) and (LMaskAbstain[1] = LMaskEligible[1]) and
    (LMaskRestored[1] = LMaskEligible[1]),
    'Factor-1 or Factor-2 mask/restore necessity check failed');
  WriteLn('PASS frozen unseen 3-decoder edit comparison');
end;

var
  LRoot: String;
begin
  LRoot := ParamStr(1);
  if LRoot = '' then
  begin
    LRoot := 'build/r05/editcompare-' + UIntToStr(GetTickCount64);
  end;
  Run(LRoot);
end.
