(*
Copyright (c) 2026 mr-highball
SPDX-License-Identifier: LicenseRef-Muse-NC-1.0
Muse - noncommercial research and use with attribution.
Commercial use requires written permission. See LICENSE and NOTICE.md.
*)
unit muse.trust;

{$mode delphi}
{$H+}

interface

uses
  muse.model,
  muse.lookup,
  muse.rank;

const
  MaximumTrustName = 96;
  MaximumTrustEdges = 1048576;
  MaximumTrustTrials = 1000000000;
  TrustLossScale = 1000000;
  TrustCoverage = '@coverage';
  TrustContinuePrefix = '@0:';
  TrustStopPrefix = '@1:';
  MaximumRegionsPerKind = 8;

type
  TTrustKind = (trGlobal, trIsland, trCloud, trHistoryIsland, trHistoryCloud);
  TTrustRegion = record
    Kind: TTrustKind;
    Id: Cardinal;
    Span: Integer;
  end;
  TTrustRegions = array of TTrustRegion;

  { A bipartite edge joins a learned island or cloud to a provider. Its
    additive statistics retain no prompt, reply or session identifier. }
  TTrustEdge = record
    Kind: TTrustKind;
    Id: Cardinal;
    Provider: String;
    MinSpan: Cardinal;
    Trials: Int64;
    Loss: Int64;
  end;
  TTrustEdges = array of TTrustEdge;

  ITrustGraph = interface(IInterface)
    ['{3040FDCE-7C59-477F-9640-3F293437501A}']
    function ModelId: String;
    function Revision: String;
    function EdgeCount: Integer;
    function EdgeAt(const AIndex: Integer): TTrustEdge;
    function Find(const AKind: TTrustKind; const AId: Cardinal;
      const AProvider: String; out AEdge: TTrustEdge): Boolean;
  end;

  { A reader can pin optional calibration and graph ranking for its lifetime.
    Remote and in-memory readers without this capability remain neutral. }
  TCalibratedReader = class abstract(TMuseReader)
  protected
    FStoppingTrust: ITrustGraph;
    FGraphRanker: IGraphRanker;
  public
    property StoppingTrust: ITrustGraph read FStoppingTrust;
    property GraphRanker: IGraphRanker read FGraphRanker;
  end;

  TTrustEstimate = record
    Multiplier: Double;
    Trials: Int64;
    Kind: TTrustKind;
    Id: Cardinal;
  end;

function CompareTrustEdges(const ALeft, ARight: TTrustEdge): Integer;
function ValidTrustEdge(const AEdge: TTrustEdge): Boolean;
function CreateTrustGraph(const AModelId, ARevision: String;
  const AEdges: TTrustEdges): ITrustGraph;
procedure CheckTrustRevision(const AGraph: ITrustGraph; const AModelId, ARevision: String);
function TrustRegions(const AActive: TActivation; const AInputLength: Integer;
  const AExcludeClouds: TCloudIds = nil): TTrustRegions;
function EstimateTrust(const AGraph: ITrustGraph; const ARegions: TTrustRegions;
  const AProvider: String): TTrustEstimate;
function TrustClassProvider(const AProvider: String;
  const AStop: Boolean): String;
function FindTrustClasses(const AGraph: ITrustGraph; const AKind: TTrustKind;
  const AId: Cardinal; const AProvider: String;
  out AContinue, AStop: TTrustEdge): Boolean;
function TrustClassTrials(const AGraph: ITrustGraph; const AKind: TTrustKind;
  const AId: Cardinal; const AProvider: String;
  out AContinueTrials, AStopTrials: Int64): Boolean;

implementation

uses
  SysUtils,
  Math,
  argo.hash;

type
  TMemoryTrustGraph = class(TInterfacedObject, ITrustGraph)
  private
    FModelId: String;
    FRevision: String;
    FEdges: TTrustEdges;
  public
    constructor Create(const AModelId, ARevision: String; const AEdges: TTrustEdges);
    function ModelId: String;
    function Revision: String;
    function EdgeCount: Integer;
    function EdgeAt(const AIndex: Integer): TTrustEdge;
    function Find(const AKind: TTrustKind; const AId: Cardinal;
      const AProvider: String; out AEdge: TTrustEdge): Boolean;
  end;

function CompareTrustEdges(const ALeft, ARight: TTrustEdge): Integer;
begin
  Result := Ord(ALeft.Kind) - Ord(ARight.Kind);
  if Result <> 0 then
  begin
    Exit;
  end;
  if ALeft.Id < ARight.Id then
  begin
    Exit(-1);
  end;
  if ALeft.Id > ARight.Id then
  begin
    Exit(1);
  end;
  if ALeft.Provider < ARight.Provider then
  begin
    Exit(-1);
  end;
  if ALeft.Provider > ARight.Provider then
  begin
    Exit(1);
  end;
end;

function ValidTrustEdge(const AEdge: TTrustEdge): Boolean;
begin
  Result := ((AEdge.Kind = trGlobal) = (AEdge.Id = 0)) and
    ((AEdge.Kind <> trGlobal) or (AEdge.MinSpan = 0)) and
    (Length(AEdge.Provider) > 0) and (Length(AEdge.Provider) <= MaximumTrustName) and
    (AEdge.Trials > 0) and (AEdge.Trials <= MaximumTrustTrials) and
    (AEdge.Loss >= 0) and (AEdge.Loss <= AEdge.Trials * TrustLossScale);
end;

procedure SortEdges(var AEdges: TTrustEdges; const ALeft, ARight: Integer);
var
  LLeft: Integer;
  LRight: Integer;
  LPivot: TTrustEdge;
  LTemp: TTrustEdge;
begin
  LLeft := ALeft;
  LRight := ARight;
  LPivot := AEdges[(ALeft + ARight) div 2];
  repeat
    while CompareTrustEdges(AEdges[LLeft], LPivot) < 0 do
    begin
      Inc(LLeft);
    end;
    while CompareTrustEdges(AEdges[LRight], LPivot) > 0 do
    begin
      Dec(LRight);
    end;
    if LLeft <= LRight then
    begin
      LTemp := AEdges[LLeft];
      AEdges[LLeft] := AEdges[LRight];
      AEdges[LRight] := LTemp;
      Inc(LLeft);
      Dec(LRight);
    end;
  until LLeft > LRight;
  if ALeft < LRight then
  begin
    SortEdges(AEdges, ALeft, LRight);
  end;
  if LLeft < ARight then
  begin
    SortEdges(AEdges, LLeft, ARight);
  end;
end;

constructor TMemoryTrustGraph.Create(const AModelId, ARevision: String;
  const AEdges: TTrustEdges);
var
  LIndex: Integer;
begin
  inherited Create;
  if (AModelId = '') or (ARevision = '') or (Length(AModelId) > 1024) or
    (Length(ARevision) > 1024) or (Length(AEdges) > MaximumTrustEdges) then
  begin
    raise EArgumentException.Create('Invalid trust graph identity or size');
  end;
  FModelId := AModelId;
  FRevision := ARevision;
  FEdges := Copy(AEdges);
  if Length(FEdges) > 1 then
  begin
    SortEdges(FEdges, 0, High(FEdges));
  end;
  for LIndex := 0 to High(FEdges) do
  begin
    if not ValidTrustEdge(FEdges[LIndex]) or ((LIndex > 0) and
      (CompareTrustEdges(FEdges[LIndex - 1], FEdges[LIndex]) = 0)) then
    begin
      raise EArgumentException.Create('Invalid or duplicate trust edge');
    end;
  end;
end;

function TMemoryTrustGraph.ModelId: String;
begin
  Result := FModelId;
end;

function TMemoryTrustGraph.Revision: String;
begin
  Result := FRevision;
end;

function TMemoryTrustGraph.EdgeCount: Integer;
begin
  Result := Length(FEdges);
end;

function TMemoryTrustGraph.EdgeAt(const AIndex: Integer): TTrustEdge;
begin
  if (AIndex < 0) or (AIndex >= EdgeCount) then
  begin
    raise EArgumentOutOfRangeException.Create('Trust edge index outside graph');
  end;
  Result := FEdges[AIndex];
end;

function TMemoryTrustGraph.Find(const AKind: TTrustKind; const AId: Cardinal;
  const AProvider: String; out AEdge: TTrustEdge): Boolean;
var
  LLow: Integer;
  LHigh: Integer;
  LMid: Integer;
  LOrder: Integer;
  LKey: TTrustEdge;
begin
  LKey := Default(TTrustEdge);
  LKey.Kind := AKind;
  LKey.Id := AId;
  LKey.Provider := AProvider;
  LLow := 0;
  LHigh := High(FEdges);
  while LLow <= LHigh do
  begin
    LMid := (LLow + LHigh) div 2;
    LOrder := CompareTrustEdges(FEdges[LMid], LKey);
    if LOrder = 0 then
    begin
      AEdge := FEdges[LMid];
      Exit(True);
    end;
    if LOrder < 0 then
    begin
      LLow := LMid + 1;
    end
    else
    begin
      LHigh := LMid - 1;
    end;
  end;
  AEdge := Default(TTrustEdge);
  Result := False;
end;

function CreateTrustGraph(const AModelId, ARevision: String;
  const AEdges: TTrustEdges): ITrustGraph;
begin
  Result := TMemoryTrustGraph.Create(AModelId, ARevision, AEdges);
end;

procedure CheckTrustRevision(const AGraph: ITrustGraph; const AModelId, ARevision: String);
begin
  if Assigned(AGraph) and ((AGraph.ModelId <> AModelId) or
    (AGraph.Revision <> ARevision)) then
  begin
    raise EArgumentException.Create('Trust graph belongs to a different model or revision');
  end;
end;

function TrustRegions(const AActive: TActivation; const AInputLength: Integer;
  const AExcludeClouds: TCloudIds): TTrustRegions;
var
  LEvent: TReadEvent;
  LHypothesis: TCloudHypothesis;
  LRegion: TTrustRegion;
  LKind: TTrustKind;
  LCount: Integer;
  LGroups: array[TTrustKind] of TTrustRegions;

  function IsExcludedCloud(const ACloudId: Cardinal): Boolean;
  var
    LIndex: Integer;
  begin
    for LIndex := 0 to High(AExcludeClouds) do
    begin
      if AExcludeClouds[LIndex] = ACloudId then
      begin
        Exit(True);
      end;
    end;
    Result := False;
  end;

  procedure IncludeRegion(const AKind: TTrustKind; const AId: Cardinal; const ASpan: Integer);
  var
    LIndex: Integer;
    LPosition: Integer;
  begin
    if (AId = 0) or (ASpan < 1) then
    begin
      Exit;
    end;
    LPosition := Length(LGroups[AKind]);
    for LIndex := 0 to High(LGroups[AKind]) do
    begin
      if LGroups[AKind][LIndex].Id = AId then
      begin
        if LGroups[AKind][LIndex].Span >= ASpan then
        begin
          Exit;
        end;
        LPosition := LIndex;
        Break;
      end;
    end;
    if LPosition = Length(LGroups[AKind]) then
    begin
      if LPosition < MaximumRegionsPerKind then
      begin
        SetLength(LGroups[AKind], LPosition + 1);
      end
      else
      begin
        Dec(LPosition);
        if LGroups[AKind][LPosition].Span >= ASpan then
        begin
          Exit;
        end;
      end;
    end;
    while (LPosition > 0) and (LGroups[AKind][LPosition - 1].Span < ASpan) do
    begin
      LGroups[AKind][LPosition] := LGroups[AKind][LPosition - 1];
      Dec(LPosition);
    end;
    LGroups[AKind][LPosition].Kind := AKind;
    LGroups[AKind][LPosition].Id := AId;
    LGroups[AKind][LPosition].Span := ASpan;
  end;

begin
  { Match only existing context. Generated bytes and the withheld answer
    cannot create a region that will later be rewarded for predicting itself. }
  Result := nil;
  for LEvent in AActive.Events do
  begin
    if LEvent.Action <> raMatched then
    begin
      Continue;
    end;
    if LEvent.Cause = rcHistory then
    begin
      IncludeRegion(trHistoryIsland, LEvent.Island, Length(LEvent.Span));
    end
    else if (LEvent.Cause = rcPrompt) and (LEvent.Offset >= 0) and
      (LEvent.Offset + Length(LEvent.Span) <= AInputLength) then
    begin
      IncludeRegion(trIsland, LEvent.Island, Length(LEvent.Span));
    end;
  end;
  for LHypothesis in AActive.Clouds.Hypotheses do
  begin
    if IsExcludedCloud(LHypothesis.CloudId) then
    begin
      Continue;
    end;
    if LHypothesis.Cause = ccHistory then
    begin
      IncludeRegion(trHistoryCloud, LHypothesis.CloudId, LHypothesis.MatchedBytes);
    end
    else if (LHypothesis.Cause = ccPrompt) and (LHypothesis.EndOffset <= AInputLength) then
    begin
      IncludeRegion(trCloud, LHypothesis.CloudId, LHypothesis.MatchedBytes);
    end;
  end;
  LCount := 1;
  for LKind := trIsland to trHistoryCloud do
  begin
    Inc(LCount, Length(LGroups[LKind]));
  end;
  SetLength(Result, LCount);
  Result[0] := Default(TTrustRegion);
  LCount := 1;
  for LKind := trIsland to trHistoryCloud do
  begin
    for LRegion in LGroups[LKind] do
    begin
      Result[LCount] := LRegion;
      Inc(LCount);
    end;
  end;
end;

function EstimateTrust(const AGraph: ITrustGraph; const ARegions: TTrustRegions;
  const AProvider: String): TTrustEstimate;
const
  CPrior = 8.0;
var
  LContinue: TTrustEdge;
  LStop: TTrustEdge;
  LRegion: TTrustRegion;
  LEdge: TTrustEdge;
  LBase: Double;
  LContinueBase: Double;
  LStopBase: Double;
  LContinueFound: Boolean;
  LStopFound: Boolean;
  LClassTrials: Int64;
  LMean: Double;
  LSupport: Double;
  LContrast: Double;
  LSpecificity: Double;
  LBest: Double;
  LError: Double;
begin
  Result := Default(TTrustEstimate);
  Result.Multiplier := 1;
  if AGraph = nil then
  begin
    Exit;
  end;
  { Shrink sparse regions toward the global error. Several overlapping
    matches can describe the very same trials, so take one contrast per
    provider instead of counting every correlated match independently. }
  { New graphs retain stop and continuation losses separately. Do not let
    the much more common continuation class make an always-continue provider
    appear reliable. Both classes must be observed before either can move a
    provider away from neutral. Old aggregate-only graphs retain their exact
    legacy interpretation. }
  LContinueFound := AGraph.Find(trGlobal, 0,
    TrustClassProvider(AProvider, False), LContinue);
  LStopFound := AGraph.Find(trGlobal, 0,
    TrustClassProvider(AProvider, True), LStop);
  if LContinueFound or LStopFound then
  begin
    { One observed class is deliberately neutral. Applicability is learned
      only after the provider has faced both an ending and a continuation. }
    if not (LContinueFound and LStopFound) then
    begin
      Exit;
    end;
    LContinueBase := LContinue.Loss /
      (Double(LContinue.Trials) * TrustLossScale);
    LStopBase := LStop.Loss / (Double(LStop.Trials) * TrustLossScale);
    LClassTrials := Min(LContinue.Trials, LStop.Trials);
    LSupport := LClassTrials / (LClassTrials + CPrior);
    LBase := 0.25 + ((LContinueBase + LStopBase) / 2 - 0.25) *
      LSupport;
    Result.Trials := Min(LContinue.Trials, LStop.Trials);
    LError := LBase;
    LBest := 0;
    for LRegion in ARegions do
    begin
      if (LRegion.Kind = trGlobal) or not FindTrustClasses(AGraph,
        LRegion.Kind, LRegion.Id, AProvider, LContinue, LStop) then
      begin
        Continue;
      end;
      if (LRegion.Span < Int64(LContinue.MinSpan)) or
        (LRegion.Span < Int64(LStop.MinSpan)) then
      begin
        Continue;
      end;
      LClassTrials := Min(LContinue.Trials, LStop.Trials);
      LSupport := LClassTrials / (LClassTrials + CPrior);
      LMean := LBase + ((LContinue.Loss /
        (Double(LContinue.Trials) * TrustLossScale) +
        LStop.Loss / (Double(LStop.Trials) * TrustLossScale)) / 2 -
        LBase) * LSupport;
      LContrast := LMean - LBase;
      LSpecificity := Abs(LContrast) * Sqrt(Max(1, LRegion.Span));
      if LSpecificity > LBest then
      begin
        LBest := LSpecificity;
        LError := LBase + LContrast;
        Result.Kind := LRegion.Kind;
        Result.Id := LRegion.Id;
        Result.Trials := Min(LContinue.Trials, LStop.Trials);
      end;
    end;
    Result.Multiplier := Exp(4 * (0.25 - LError));
    Exit;
  end;
  LBase := 0.25;
  if AGraph.Find(trGlobal, 0, AProvider, LEdge) then
  begin
    LBase := (LEdge.Loss / Double(TrustLossScale) + CPrior * 0.25) /
      (LEdge.Trials + CPrior);
    Result.Trials := LEdge.Trials;
  end;
  LError := LBase;
  LBest := 0;
  for LRegion in ARegions do
  begin
    if (LRegion.Kind = trGlobal) or
      not AGraph.Find(LRegion.Kind, LRegion.Id, AProvider, LEdge) then
    begin
      Continue;
    end;
    { An island may own both a group and one of its fragments. A shorter
      fragment alone cannot invoke trust learned only for the whole group. }
    if LRegion.Span < Int64(LEdge.MinSpan) then
    begin
      Continue;
    end;
    LMean := LEdge.Loss / (Double(LEdge.Trials) * TrustLossScale);
    LSupport := LEdge.Trials / (LEdge.Trials + CPrior);
    LContrast := (LMean - LBase) * LSupport;
    { Prefer longer direct evidence over a stray byte in a distractor.
      Specificity selects the edge only. It never inflates its reward. }
    LSpecificity := Abs(LContrast) * Sqrt(Max(1, LRegion.Span));
    if LSpecificity > LBest then
    begin
      LBest := LSpecificity;
      LError := LBase + LContrast;
      Result.Kind := LEdge.Kind;
      Result.Id := LEdge.Id;
      Result.Trials := LEdge.Trials;
    end;
  end;
  Result.Multiplier := Exp(4 * (0.25 - LError));
end;

function TrustClassProvider(const AProvider: String;
  const AStop: Boolean): String;
begin
  if AStop then
  begin
    Result := TrustStopPrefix + AProvider;
  end
  else
  begin
    Result := TrustContinuePrefix + AProvider;
  end;
  if Length(Result) > MaximumTrustName then
  begin
    { Configuration keys may fill the entire legacy field. Keep a
      separate reserved namespace for their class edges. }
    Result := Copy(Result, 1, 2) + '#' + ArgoSha256(BytesOf(AProvider));
  end;
end;

function FindTrustClasses(const AGraph: ITrustGraph; const AKind: TTrustKind;
  const AId: Cardinal; const AProvider: String;
  out AContinue, AStop: TTrustEdge): Boolean;
var
  LContinueName: String;
  LStopName: String;
begin
  AContinue := Default(TTrustEdge);
  AStop := Default(TTrustEdge);
  if AGraph = nil then
  begin
    Exit(False);
  end;
  LContinueName := TrustClassProvider(AProvider, False);
  LStopName := TrustClassProvider(AProvider, True);
  Result := (LContinueName <> '') and (LStopName <> '') and
    AGraph.Find(AKind, AId, LContinueName, AContinue) and
    AGraph.Find(AKind, AId, LStopName, AStop);
end;

function TrustClassTrials(const AGraph: ITrustGraph; const AKind: TTrustKind;
  const AId: Cardinal; const AProvider: String;
  out AContinueTrials, AStopTrials: Int64): Boolean;
var
  LContinue: TTrustEdge;
  LName: String;
  LStop: TTrustEdge;
begin
  AContinueTrials := 0;
  AStopTrials := 0;
  if AGraph = nil then
  begin
    Exit(False);
  end;
  LName := TrustClassProvider(AProvider, False);
  if (LName <> '') and AGraph.Find(AKind, AId, LName, LContinue) then
  begin
    AContinueTrials := LContinue.Trials;
  end;
  LName := TrustClassProvider(AProvider, True);
  if (LName <> '') and AGraph.Find(AKind, AId, LName, LStop) then
  begin
    AStopTrials := LStop.Trials;
  end;
  Result := (AContinueTrials > 0) or (AStopTrials > 0);
end;

end.
