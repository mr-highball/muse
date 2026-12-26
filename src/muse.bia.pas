(*
Copyright (c) 2026 mr-highball
SPDX-License-Identifier: LicenseRef-Muse-NC-1.0
Muse - noncommercial research and use with attribution.
Commercial use requires written permission. See LICENSE and NOTICE.md.
*)
unit muse.bia;

(*
  +------------------------------------------------------------------------+
  |  B I A     /     Energy and decay                                      |
  +---------------------+--------------------------------------------------+
  |            /|       |  Credit new or stronger activations once.        |
  |          /  |       |  Charge for work and decay later recharge.       |
  |        /   _|       |  Byte generation and reflection share            |
  |      /___  \        |  the arithmetic and keep separate balances.      |
  |         /  /        |                                                  |
  |        /  /         |  Hesiod names Bia, the embodiment of force,      |
  |       / /           |  among the children of Styx and Pallas.          |
  |      |/             |  Hesiod, Theogony 383-388.                       |
  +---------------------+--------------------------------------------------+
*)

{$mode delphi}
{$H+}

interface

uses
  muse.termination,
  muse.topology;

type
  TBiaReading = record
    Present: Boolean;
    IslandScale: Double;
    CloudScale: Double;
    EnergyBefore: Double;
    Cost: Double;
    Recharge: Double;
    EnergyAfter: Double;
    Decay: Double;
    NewIslands: Integer;
    NewClouds: Integer;
  end;

  TBiaOptions = record
    Adaptive: Boolean;
    InitialEnergy: Double;
    ByteCost: Double;
    IslandPower: Double;
    CloudPower: Double;
    DensityFloor: Double;
    RechargeDecay: Double;
    MaximumRechargePerStep: Double;
    MaximumItemsPerStep: Integer;
    MaximumTrackedItems: Integer;
    SoftStopFloor: Double;
    PressureStopScale: Double;
    LimitedConfidence: Double;
    UseKirchhoffObservability: Boolean;
  end;

  TBiaProvider = class(TStopProviderBase, IStopConfiguration,
    IStopPrefixFluxProvider)
  private
    FOptions: TBiaOptions;
    function PopulationScale(const ACount: Cardinal): Double;
    function ItemPower(const AItem: TTopologyItem;
      const AReading: TBiaReading): Double;
  public
    constructor Create; overload; override;
    constructor Create(const AOptions: TBiaOptions); reintroduce;
      overload; virtual;
    class function Family: String; override;
    function ConfigurationKey: String;
    function NeedsTopology: Boolean; override;
    procedure Evaluate(const AStep: TStopStep; const AParent: IStopState;
      out AChild: IStopState; out AVote: TStopVote); override;
  end;
  TBiaProviderClass = class of TBiaProvider;

function BiaReading(const AVote: TStopVote): TBiaReading;
{ One balance update for a validated meter. The caller supplies new
  evidence only, a nonnegative work cost and an independent depth. }
procedure SettleBiaEnergy(var AReading: TBiaReading; const ADepth: Integer;
  const ARawPower, ACost, AMaximumRecharge, ARechargeDecay: Double);
function DefaultBiaOptions: TBiaOptions;
procedure ValidateBiaOptions(const AOptions: TBiaOptions);
function BiaProvider: IStopProvider; overload;
function BiaProvider(const AOptions: TBiaOptions): IStopProvider; overload;

implementation

uses
  Math,
  SysUtils,
  fpsha256;

const
  CEnergyEpsilon = 1.0e-12;
  CMaximumEnergyValue = 1.0e12;

type
  IBiaDetails = interface(IInterface)
    ['{CD988804-AF1B-4F11-B714-6E481CB8CAD9}']
    function Reading: TBiaReading;
  end;

  TBiaDetails = class(TInterfacedObject, IBiaDetails)
  private
    FReading: TBiaReading;
  public
    constructor Create(const AReading: TBiaReading);
    function Reading: TBiaReading;
  end;

  TBiaCredit = record
    Kind: TTopologyKind;
    Id: Cardinal;
    Power: Double;
  end;
  TBiaCredits = array of TBiaCredit;

  IBiaState = interface(IStopState)
    ['{205AC96F-83F1-47D2-B785-F58A1DC957B1}']
    function Energy: Double;
    function CreditCount: Integer;
    function FindCredit(const AKind: TTopologyKind; const AId: Cardinal;
      out APower: Double): Boolean;
  end;

  TBiaState = class(TInterfacedObject, IStopState, IBiaState)
  private
    FEnergy: Double;
    FCredits: TBiaCredits;
    FParent: IBiaState;
    FCreditCount: Integer;
  public
    constructor Create(const AEnergy: Double; const AParent: IBiaState;
      const ACredits: TBiaCredits; const ACreditCount: Integer);
    function Energy: Double;
    function CreditCount: Integer;
    function FindCredit(const AKind: TTopologyKind; const AId: Cardinal;
      out APower: Double): Boolean;
  end;

  TBiaCandidate = record
    Item: TTopologyItem;
    Power: Double;
  end;
  TBiaCandidates = array of TBiaCandidate;

constructor TBiaDetails.Create(const AReading: TBiaReading);
begin
  inherited Create;
  FReading := AReading;
end;

function TBiaDetails.Reading: TBiaReading;
begin
  Result := FReading;
end;

function BiaReading(const AVote: TStopVote): TBiaReading;
var
  LDetails: IBiaDetails;
begin
  Result := Default(TBiaReading);
  if Supports(AVote.Details, IBiaDetails, LDetails) then
  begin
    Result := LDetails.Reading;
  end;
end;

function ClampUnit(const AValue: Double): Double;
begin
  if IsNan(AValue) or IsInfinite(AValue) then
  begin
    Exit(0);
  end;
  Result := Max(0.0, Min(1.0, AValue));
end;

procedure SettleBiaEnergy(var AReading: TBiaReading; const ADepth: Integer;
  const ARawPower, ACost, AMaximumRecharge, ARechargeDecay: Double);
begin
  AReading.Decay := Power(ARechargeDecay, Max(0, ADepth));
  AReading.Recharge := Min(AMaximumRecharge, ARawPower) * AReading.Decay;
  AReading.Cost := ACost;
  AReading.EnergyAfter := Max(0.0,
    AReading.EnergyBefore + AReading.Recharge - AReading.Cost);
end;

function DefaultBiaOptions: TBiaOptions;
begin
  Result := Default(TBiaOptions);
  Result.Adaptive := True;
  Result.InitialEnergy := 0.5;
  Result.ByteCost := 1.0;
  Result.IslandPower := 1.0;
  Result.CloudPower := 2.0;
  Result.DensityFloor := 0.25;
  Result.RechargeDecay := 0.65;
  Result.MaximumRechargePerStep := 8.0;
  Result.MaximumItemsPerStep := 256;
  Result.MaximumTrackedItems := 4096;
  Result.SoftStopFloor := 0.02;
  Result.PressureStopScale := 0.35;
  Result.LimitedConfidence := 0.25;
  Result.UseKirchhoffObservability := False;
end;

procedure ValidateBiaOptions(const AOptions: TBiaOptions);
begin
  if IsNan(AOptions.InitialEnergy) or IsInfinite(AOptions.InitialEnergy) or
      IsNan(AOptions.ByteCost) or IsInfinite(AOptions.ByteCost) or
      IsNan(AOptions.IslandPower) or IsInfinite(AOptions.IslandPower) or
      IsNan(AOptions.CloudPower) or IsInfinite(AOptions.CloudPower) or
      IsNan(AOptions.DensityFloor) or IsInfinite(AOptions.DensityFloor) or
      IsNan(AOptions.RechargeDecay) or IsInfinite(AOptions.RechargeDecay) or
      IsNan(AOptions.MaximumRechargePerStep) or
      IsInfinite(AOptions.MaximumRechargePerStep) or
      IsNan(AOptions.SoftStopFloor) or
      IsInfinite(AOptions.SoftStopFloor) or
      IsNan(AOptions.PressureStopScale) or
      IsInfinite(AOptions.PressureStopScale) or
      IsNan(AOptions.LimitedConfidence) or
      IsInfinite(AOptions.LimitedConfidence) or
      (AOptions.InitialEnergy > CMaximumEnergyValue) or
      (AOptions.ByteCost > CMaximumEnergyValue) or
      (AOptions.IslandPower > CMaximumEnergyValue) or
      (AOptions.CloudPower > CMaximumEnergyValue) or
      (AOptions.MaximumRechargePerStep > CMaximumEnergyValue) or
      (AOptions.InitialEnergy < 0) or (AOptions.ByteCost <= 0) or
      (AOptions.IslandPower < 0) or (AOptions.CloudPower < 0) or
      (AOptions.DensityFloor < 0) or (AOptions.DensityFloor > 1) or
      (AOptions.RechargeDecay < 0) or (AOptions.RechargeDecay >= 1) or
      (AOptions.MaximumRechargePerStep < 0) or
      (AOptions.MaximumItemsPerStep < 1) or
      (AOptions.MaximumTrackedItems < 1) or
      (AOptions.MaximumItemsPerStep > AOptions.MaximumTrackedItems) or
      (AOptions.SoftStopFloor < 0) or (AOptions.SoftStopFloor > 1) or
      (AOptions.PressureStopScale < 0) or
      (AOptions.SoftStopFloor + AOptions.PressureStopScale > 1) or
      (AOptions.LimitedConfidence < 0) or
      (AOptions.LimitedConfidence > 1) then
  begin
    raise EArgumentException.Create('Invalid Bia stopping options');
  end;
end;

function BiaProvider: IStopProvider;
begin
  Result := StopProviders.Instantiate(TBiaProvider.Family);
end;

function BiaProvider(const AOptions: TBiaOptions): IStopProvider;
begin
  Result := TBiaProviderClass(
    StopProviders.Require(TBiaProvider.Family)).Create(AOptions);
end;

constructor TBiaState.Create(const AEnergy: Double; const AParent: IBiaState;
  const ACredits: TBiaCredits; const ACreditCount: Integer);
begin
  inherited Create;
  FEnergy := Max(0.0, AEnergy);
  FParent := AParent;
  FCredits := Copy(ACredits);
  FCreditCount := ACreditCount;
end;

function TBiaState.Energy: Double;
begin
  Result := FEnergy;
end;

function TBiaState.CreditCount: Integer;
begin
  Result := FCreditCount;
end;

function TBiaState.FindCredit(const AKind: TTopologyKind;
  const AId: Cardinal; out APower: Double): Boolean;
var
  LCompare: Integer;
  LHigh: Integer;
  LLow: Integer;
  LMiddle: Integer;
begin
  LLow := 0;
  LHigh := High(FCredits);
  while LLow <= LHigh do
  begin
    LMiddle := (LLow + LHigh) div 2;
    LCompare := Ord(FCredits[LMiddle].Kind) - Ord(AKind);
    if (LCompare = 0) and (FCredits[LMiddle].Id < AId) then
    begin
      LCompare := -1;
    end
    else if (LCompare = 0) and (FCredits[LMiddle].Id > AId) then
    begin
      LCompare := 1;
    end;
    if LCompare = 0 then
    begin
      APower := FCredits[LMiddle].Power;
      Exit(True);
    end;
    if LCompare < 0 then
    begin
      LLow := LMiddle + 1;
    end
    else
    begin
      LHigh := LMiddle - 1;
    end;
  end;
  if FParent <> nil then
  begin
    Exit(FParent.FindCredit(AKind, AId, APower));
  end;
  APower := 0;
  Result := False;
end;

constructor TBiaProvider.Create;
begin
  Create(DefaultBiaOptions);
end;

constructor TBiaProvider.Create(const AOptions: TBiaOptions);
begin
  inherited Create;
  ValidateBiaOptions(AOptions);
  FOptions := AOptions;
end;

class function TBiaProvider.Family: String;
begin
  Result := 'bia';
end;

function BiaSettings(const AOptions: TBiaOptions): RawByteString;

  function Encoded(const AValue: Double): String;
  var
    LBits: QWord;
  begin
    LBits := 0;
    if AValue <> 0 then
    begin
      Move(AValue, LBits, SizeOf(LBits));
    end;
    Result := IntToHex(LBits, 16);
  end;

begin
  { Use numeric bit patterns, independent of ABI padding and decimal locale. }
  Result := 'bia-v1/' + IntToStr(Ord(AOptions.Adaptive)) + '/' +
    Encoded(AOptions.InitialEnergy) + Encoded(AOptions.ByteCost) +
    Encoded(AOptions.IslandPower) + Encoded(AOptions.CloudPower) +
    Encoded(AOptions.DensityFloor) + Encoded(AOptions.RechargeDecay) +
    Encoded(AOptions.MaximumRechargePerStep) + Encoded(AOptions.SoftStopFloor) +
    Encoded(AOptions.PressureStopScale) + Encoded(AOptions.LimitedConfidence) +
    '/' + IntToStr(AOptions.MaximumItemsPerStep) +
    '/' + IntToStr(AOptions.MaximumTrackedItems);
  if AOptions.UseKirchhoffObservability then
  begin
    Result := Result + '/ko1';
  end;
end;

function TBiaProvider.ConfigurationKey: String;
var
  LSettings: RawByteString;
  LBytes: TBytes;
  LDigest: AnsiString;
begin
  LSettings := BiaSettings(FOptions);
  if LSettings = BiaSettings(DefaultBiaOptions) then
  begin
    Exit('');
  end;
  SetLength(LBytes, Length(LSettings));
  Move(LSettings[1], LBytes[0], Length(LSettings));
  TSHA256.DigestHexa(LBytes, LDigest);
  Result := LowerCase(String(LDigest));
end;

function TBiaProvider.NeedsTopology: Boolean;
begin
  Result := True;
end;

function TBiaProvider.PopulationScale(const ACount: Cardinal): Double;
begin
  if not FOptions.Adaptive or (ACount = 0) then
  begin
    Exit(1.0);
  end;
  { Neutral at a byte alphabet's 256 values. Logarithmic growth keeps
    even a very large atlas from starving a sparse activation. }
  Result := 0.5 + 8.0 / (8.0 + Log2(Double(ACount)));
end;

function TBiaProvider.ItemPower(const AItem: TTopologyItem;
  const AReading: TBiaReading): Double;
var
  LKindPower: Double;
begin
  LKindPower := 0;
  case AItem.Kind of
    tkIsland:
      LKindPower := FOptions.IslandPower * AReading.IslandScale;
    tkCloud:
      LKindPower := FOptions.CloudPower * AReading.CloudScale;
  end;
  Result := LKindPower * ClampUnit(AItem.Grounding) *
    (FOptions.DensityFloor + (1 - FOptions.DensityFloor) *
    ClampUnit(AItem.Density)) * ClampUnit(AItem.Reliability) *
    ClampUnit(AItem.Proximity);
end;

function CreditBefore(const ALeft, ARight: TBiaCredit): Boolean;
begin
  if ALeft.Kind <> ARight.Kind then
  begin
    Exit(Ord(ALeft.Kind) < Ord(ARight.Kind));
  end;
  Result := ALeft.Id < ARight.Id;
end;

procedure SortCredits(var ACredits: TBiaCredits);
var
  LCurrent: TBiaCredit;
  LIndex: Integer;
  LInsert: Integer;
begin
  for LIndex := 1 to High(ACredits) do
  begin
    LCurrent := ACredits[LIndex];
    LInsert := LIndex;
    while (LInsert > 0) and CreditBefore(LCurrent, ACredits[LInsert - 1]) do
    begin
      ACredits[LInsert] := ACredits[LInsert - 1];
      Dec(LInsert);
    end;
    ACredits[LInsert] := LCurrent;
  end;
end;

function CandidateBefore(const ALeft, ARight: TBiaCandidate): Boolean;
begin
  if ALeft.Power <> ARight.Power then
  begin
    Exit(ALeft.Power > ARight.Power);
  end;
  if ALeft.Item.Kind <> ARight.Item.Kind then
  begin
    Exit(Ord(ALeft.Item.Kind) < Ord(ARight.Item.Kind));
  end;
  Result := ALeft.Item.Id < ARight.Item.Id;
end;

procedure SortCandidates(var ACandidates: TBiaCandidates;
  const ALeft, ARight: Integer);
var
  LHigh: Integer;
  LLow: Integer;
  LPivot: TBiaCandidate;
  LSwap: TBiaCandidate;
begin
  LLow := ALeft;
  LHigh := ARight;
  LPivot := ACandidates[(ALeft + ARight) div 2];
  repeat
  begin
    while CandidateBefore(ACandidates[LLow], LPivot) do
    begin
      Inc(LLow);
    end;
    while CandidateBefore(LPivot, ACandidates[LHigh]) do
    begin
      Dec(LHigh);
    end;
    if LLow <= LHigh then
    begin
      LSwap := ACandidates[LLow];
      ACandidates[LLow] := ACandidates[LHigh];
      ACandidates[LHigh] := LSwap;
      Inc(LLow);
      Dec(LHigh);
    end;
  end;
  until LLow > LHigh;
  if ALeft < LHigh then
  begin
    SortCandidates(ACandidates, ALeft, LHigh);
  end;
  if LLow < ARight then
  begin
    SortCandidates(ACandidates, LLow, ARight);
  end;
end;

procedure TBiaProvider.Evaluate(const AStep: TStopStep;
  const AParent: IStopState; out AChild: IStopState; out AVote: TStopVote);
var
  LBiaParent: IBiaState;
  LCandidates: TBiaCandidates;
  LChanges: TBiaCredits;
  LCreditCount: Integer;
  LChangeCount: Integer;
  LCurrentPower: Double;
  LDelta: Double;
  LEnergy: Double;
  LIndex: Integer;
  LItemLimit: Integer;
  LKnown: Boolean;
  LNewRawPower: Double;
  LObservability: Double;
  LPressure: Double;
  LReading: TBiaReading;
begin
  AVote := Default(TStopVote);
  LReading := Default(TBiaReading);
  LReading.Present := True;
  LReading.IslandScale := PopulationScale(AStep.AtlasIslands);
  LReading.CloudScale := PopulationScale(AStep.AtlasClouds);
  LEnergy := FOptions.InitialEnergy;
  LChanges := nil;
  LCreditCount := 0;
  if Supports(AParent, IBiaState, LBiaParent) then
  begin
    LEnergy := LBiaParent.Energy;
    LCreditCount := LBiaParent.CreditCount;
  end;
  LReading.EnergyBefore := LEnergy;
  SetLength(LCandidates, Length(AStep.Topology.Items));
  for LIndex := 0 to High(AStep.Topology.Items) do
  begin
    LCandidates[LIndex].Item := AStep.Topology.Items[LIndex];
    LCandidates[LIndex].Power := ItemPower(AStep.Topology.Items[LIndex], LReading);
  end;
  if Length(LCandidates) > 1 then
  begin
    SortCandidates(LCandidates, 0, High(LCandidates));
  end;
  LItemLimit := Min(Length(LCandidates), FOptions.MaximumItemsPerStep);
  SetLength(LChanges, LItemLimit);
  LChangeCount := 0;
  LNewRawPower := 0;
  for LIndex := 0 to LItemLimit - 1 do
  begin
    if LCandidates[LIndex].Power <= CEnergyEpsilon then
    begin
      Break;
    end;
    LCurrentPower := 0;
    LKnown := (LBiaParent <> nil) and LBiaParent.FindCredit(
      LCandidates[LIndex].Item.Kind, LCandidates[LIndex].Item.Id,
      LCurrentPower);
    { The inherited maximum can still be strengthened in this child. }
    LDelta := Max(0.0, LCandidates[LIndex].Power - LCurrentPower);
    if LDelta <= CEnergyEpsilon then
    begin
      Continue;
    end;
    if (not LKnown) and
        (LCreditCount >= FOptions.MaximumTrackedItems) then
    begin
      Continue;
    end;
    LChanges[LChangeCount].Kind := LCandidates[LIndex].Item.Kind;
    LChanges[LChangeCount].Id := LCandidates[LIndex].Item.Id;
    LChanges[LChangeCount].Power := LCandidates[LIndex].Power;
    Inc(LChangeCount);
    if not LKnown then
    begin
      Inc(LCreditCount);
      case LCandidates[LIndex].Item.Kind of
        tkIsland:
          Inc(LReading.NewIslands);
        tkCloud:
          Inc(LReading.NewClouds);
      end;
    end;
    LNewRawPower := LNewRawPower + LDelta;
  end;
  SetLength(LChanges, LChangeCount);
  SortCredits(LChanges);
  SettleBiaEnergy(LReading, AStep.Depth, LNewRawPower,
    Length(AStep.Choice.Link.Value) * FOptions.ByteCost,
    FOptions.MaximumRechargePerStep, FOptions.RechargeDecay);
  AVote.Exhausted := LReading.EnergyAfter <= CEnergyEpsilon;
  if AVote.Exhausted then
  begin
    AVote.StopChance := 1.0;
  end
  else
  begin
    LPressure := LReading.Cost /
      Max(CEnergyEpsilon, LReading.EnergyBefore + LReading.Recharge);
    AVote.StopChance := ClampUnit(FOptions.SoftStopFloor +
      FOptions.PressureStopScale * ClampUnit(LPressure));
  end;
  if Length(AStep.Topology.Items) = 0 then
  begin
    AVote.Confidence := 0;
  end
  else if AStep.Topology.Limited then
  begin
    AVote.Confidence := FOptions.LimitedConfidence;
    if FOptions.UseKirchhoffObservability and
      (AStep.SourceIslandFlux.OutFlux > 0) then
    begin
      LObservability := ClampUnit(Double(AStep.SourceLoadedSupportSum) /
        Double(AStep.SourceIslandFlux.OutFlux));
      AVote.Confidence := Max(FOptions.LimitedConfidence, LObservability);
      AVote.Observability := LObservability;
      AVote.HasObservability := True;
    end;
  end
  else
  begin
    AVote.Confidence := 1.0;
  end;
  AVote.Details := TBiaDetails.Create(LReading);
  AChild := TBiaState.Create(LReading.EnergyAfter, LBiaParent, LChanges,
    LCreditCount);
end;

initialization
  StopProviders.RegisterProvider(TBiaProvider);

end.
