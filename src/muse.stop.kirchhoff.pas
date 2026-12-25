(*
Copyright (c) 2026 mr-highball
SPDX-License-Identifier: LicenseRef-Muse-NC-1.0
Muse - noncommercial research and use with attribution.
Commercial use requires written permission. See LICENSE and NOTICE.md.
*)
unit muse.stop.kirchhoff;

{$mode delphi}
{$H+}

interface

uses
  muse.model,
  muse.termination;

type
  TKirchhoffVerdict = (
    kvZeroCurrent,
    kvNoDrain,
    kvConservedDrain,
    kvHiddenOutflowBudget,
    kvLeakyAmbiguous,
    kvGluedFragment,
    kvLegacySkipped
  );

  TKirchhoffStopOptions = record
    MinNoDrainSupport: Int64;
    AllowLegacySynthesized: Boolean;
    QuarantineGluedFragments: Boolean;
    GluedConfidence: Double;
    LeakyConfidenceFloor: Double;
  end;

  TKirchhoffReading = record
    Present: Boolean;
    Verdict: TKirchhoffVerdict;
    UsedCloudScope: Boolean;
    SourceCloudId: Cardinal;
    Flux: TKirchhoffFlux;
    LoadedSupportSum: Int64;
    UnloadedOutFlux: Int64;
    MaxSingleLeakTail: Int64;
    StartGlueFlux: Int64;
    Observability: Double;
    GluedQuarantined: Boolean;
    LegacySkipped: Boolean;
  end;

function DefaultKirchhoffStopOptions: TKirchhoffStopOptions;
function KirchhoffReading(const AVote: TStopVote): TKirchhoffReading;
procedure EvaluateKirchhoffScope(const AFlux: TKirchhoffFlux;
  const ALoadedSupportSum, AMaxSingleLeakTail: Int64;
  out AUnloadedOutFlux: Int64; out AVerdict: TKirchhoffVerdict);
function KirchhoffStopProvider: IStopProvider; overload;
function KirchhoffStopProvider(const AOptions: TKirchhoffStopOptions): IStopProvider; overload;

implementation

uses
  Math,
  SysUtils,
  fpsha256;

type
  IKirchhoffDetails = interface(IInterface)
    ['{4E9D2B74-81C3-4A68-B51E-7F2A6D91C4B2}']
    function Reading: TKirchhoffReading;
  end;

  TKirchhoffDetails = class(TInterfacedObject, IKirchhoffDetails)
  private
    FReading: TKirchhoffReading;
  public
    constructor Create(const AReading: TKirchhoffReading);
    function Reading: TKirchhoffReading;
  end;

  TKirchhoffStopProvider = class(TStopProviderBase,
    IStopConfiguration, IStopBoundaryProvider)
  private
    FOptions: TKirchhoffStopOptions;
  public
    constructor Create; overload; override;
    constructor Create(const AOptions: TKirchhoffStopOptions); reintroduce;
      overload; virtual;
    class function Family: String; override;
    function ConfigurationKey: String;
    function NeedsTopology: Boolean; override;
    procedure Evaluate(const AStep: TStopStep; const AParent: IStopState;
      out AChild: IStopState; out AVote: TStopVote); override;
  end;
  TKirchhoffStopProviderClass = class of TKirchhoffStopProvider;

function ClampUnit(const AValue: Double): Double;
begin
  if IsNan(AValue) or IsInfinite(AValue) then
  begin
    Exit(0.0);
  end;
  Result := Max(0.0, Min(1.0, AValue));
end;

function EncodeDoubleHex(const AValue: Double): String;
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

function DefaultKirchhoffStopOptions: TKirchhoffStopOptions;
begin
  Result := Default(TKirchhoffStopOptions);
  Result.MinNoDrainSupport := 2;
  Result.AllowLegacySynthesized := False;
  Result.QuarantineGluedFragments := True;
  Result.GluedConfidence := 0.5;
  Result.LeakyConfidenceFloor := 0.25;
end;

procedure CheckKirchhoffOptions(const AOptions: TKirchhoffStopOptions);
begin
  if (AOptions.MinNoDrainSupport < 1) or
    IsNan(AOptions.GluedConfidence) or IsInfinite(AOptions.GluedConfidence) or
    (AOptions.GluedConfidence < 0) or (AOptions.GluedConfidence > 1) or
    IsNan(AOptions.LeakyConfidenceFloor) or
    IsInfinite(AOptions.LeakyConfidenceFloor) or
    (AOptions.LeakyConfidenceFloor < 0) or
    (AOptions.LeakyConfidenceFloor > 1) then
  begin
    raise EArgumentException.Create('Invalid Kirchhoff stopping options');
  end;
end;

function KirchhoffSettings(const AOptions: TKirchhoffStopOptions): RawByteString;
begin
  Result := 'kirchhoff-v1/' + IntToStr(AOptions.MinNoDrainSupport) + '/' +
    IntToStr(Ord(AOptions.AllowLegacySynthesized)) + '/' +
    IntToStr(Ord(AOptions.QuarantineGluedFragments)) + '/' +
    EncodeDoubleHex(AOptions.GluedConfidence) +
    EncodeDoubleHex(AOptions.LeakyConfidenceFloor);
end;

constructor TKirchhoffDetails.Create(const AReading: TKirchhoffReading);
begin
  inherited Create;
  FReading := AReading;
end;

function TKirchhoffDetails.Reading: TKirchhoffReading;
begin
  Result := FReading;
end;

function KirchhoffReading(const AVote: TStopVote): TKirchhoffReading;
var
  LDetails: IKirchhoffDetails;
begin
  Result := Default(TKirchhoffReading);
  if Supports(AVote.Details, IKirchhoffDetails, LDetails) then
  begin
    Result := LDetails.Reading;
  end;
end;

procedure EvaluateKirchhoffScope(const AFlux: TKirchhoffFlux;
  const ALoadedSupportSum, AMaxSingleLeakTail: Int64;
  out AUnloadedOutFlux: Int64; out AVerdict: TKirchhoffVerdict);
var
  LLoaded: Int64;
  LMaxLeak: Int64;
begin
  AUnloadedOutFlux := 0;
  if AFlux.InFlux <= 0 then
  begin
    AVerdict := kvZeroCurrent;
    Exit;
  end;
  LLoaded := Max(Int64(0), ALoadedSupportSum);
  LMaxLeak := Max(Int64(0), AMaxSingleLeakTail);
  if AFlux.OutFlux > LLoaded then
  begin
    AUnloadedOutFlux := AFlux.OutFlux - LLoaded;
  end
  else
  begin
    AUnloadedOutFlux := 0;
  end;
  if AFlux.SinkFlux <= 0 then
  begin
    if AFlux.OutFlux > 0 then
    begin
      AVerdict := kvNoDrain;
    end
    else
    begin
      AVerdict := kvLeakyAmbiguous;
    end;
    Exit;
  end;
  if AFlux.SinkFlux > AUnloadedOutFlux + LMaxLeak then
  begin
    AVerdict := kvConservedDrain;
  end
  else if AUnloadedOutFlux >= AFlux.SinkFlux then
  begin
    AVerdict := kvHiddenOutflowBudget;
  end
  else
  begin
    AVerdict := kvLeakyAmbiguous;
  end;
end;

function KirchhoffStopProvider: IStopProvider;
begin
  Result := StopProviders.Instantiate(TKirchhoffStopProvider.Family);
end;

function KirchhoffStopProvider(
  const AOptions: TKirchhoffStopOptions): IStopProvider;
begin
  Result := TKirchhoffStopProviderClass(
    StopProviders.Require(TKirchhoffStopProvider.Family)).Create(AOptions);
end;

constructor TKirchhoffStopProvider.Create;
begin
  Create(DefaultKirchhoffStopOptions);
end;

constructor TKirchhoffStopProvider.Create(const AOptions: TKirchhoffStopOptions);
begin
  inherited Create;
  CheckKirchhoffOptions(AOptions);
  FOptions := AOptions;
end;

class function TKirchhoffStopProvider.Family: String;
begin
  Result := 'kirchhoff';
end;

function TKirchhoffStopProvider.ConfigurationKey: String;
var
  LBytes: TBytes;
  LDigest: AnsiString;
  LSettings: RawByteString;
begin
  LSettings := KirchhoffSettings(FOptions);
  if LSettings = KirchhoffSettings(DefaultKirchhoffStopOptions) then
  begin
    Exit('');
  end;
  SetLength(LBytes, Length(LSettings));
  if Length(LSettings) > 0 then
  begin
    Move(LSettings[1], LBytes[0], Length(LSettings));
  end;
  TSHA256.DigestHexa(LBytes, LDigest);
  Result := LowerCase(String(LDigest));
end;

function TKirchhoffStopProvider.NeedsTopology: Boolean;
begin
  Result := False;
end;

function CloudFluxRank(const ACloud: TStopCloudEvidence): Integer;
begin
  if ACloud.VacuumConditioned or ACloud.CondLinkConditioned then
  begin
    Exit(3);
  end;
  if ACloud.Complete and (ACloud.Cause = ccHistory) then
  begin
    Exit(2);
  end;
  if ACloud.Complete and (ACloud.Cause = ccPrompt) then
  begin
    Exit(1);
  end;
  Result := 0;
end;

function BetterFluxCloud(const ANew, ACurrent: TStopCloudEvidence): Boolean;
var
  LCurHard: Boolean;
  LCurRank: Integer;
  LNewHard: Boolean;
  LNewRank: Integer;
begin
  LNewRank := CloudFluxRank(ANew);
  LCurRank := CloudFluxRank(ACurrent);
  if LNewRank <> LCurRank then
  begin
    Exit(LNewRank > LCurRank);
  end;
  LNewHard := ANew.VacuumHard or ANew.CondLinkHard;
  LCurHard := ACurrent.VacuumHard or ACurrent.CondLinkHard;
  if LNewHard <> LCurHard then
  begin
    Exit(LNewHard);
  end;
  if ANew.Flux.InFlux <> ACurrent.Flux.InFlux then
  begin
    Exit(ANew.Flux.InFlux > ACurrent.Flux.InFlux);
  end;
  Result := ANew.CloudId < ACurrent.CloudId;
end;

function ComputeObservability(const AFlux: TKirchhoffFlux;
  const AUnloadedOutFlux: Int64): Double;
var
  LObserved: Int64;
  LTotal: Int64;
begin
  LTotal := Max(Int64(0), AFlux.OutFlux) + Max(Int64(0), AFlux.SinkFlux);
  if LTotal <= 0 then
  begin
    Exit(0.0);
  end;
  LObserved := Max(Int64(0), AFlux.OutFlux - AUnloadedOutFlux) +
    Max(Int64(0), AFlux.SinkFlux);
  Result := ClampUnit(Double(LObserved) / Double(LTotal));
end;

procedure TKirchhoffStopProvider.Evaluate(const AStep: TStopStep;
  const AParent: IStopState; out AChild: IStopState; out AVote: TStopVote);
var
  LBestCloud: TStopCloudEvidence;
  LCloud: TStopCloudEvidence;
  LFlux: TKirchhoffFlux;
  LHasCloudScope: Boolean;
  LHasValidatedVacuum: Boolean;
  LIndex: Integer;
  LIslandUnloaded: Int64;
  LLoadedSupport: Int64;
  LMaxLeakTail: Int64;
  LObservability: Double;
  LReading: TKirchhoffReading;
  LUnloadedOutFlux: Int64;
  LVerdict: TKirchhoffVerdict;
begin
  AChild := nil;
  AVote := Default(TStopVote);
  LReading := Default(TKirchhoffReading);
  LReading.Present := True;
  LReading.StartGlueFlux := AStep.SourceIslandGlue.StartGlueFlux;
  if AParent <> nil then
  begin
    { Stateless provider; parent state is intentionally unused. }
  end;

  LHasCloudScope := False;
  LHasValidatedVacuum := False;
  LBestCloud := Default(TStopCloudEvidence);
  for LIndex := 0 to High(AStep.ActiveClouds) do
  begin
    LCloud := AStep.ActiveClouds[LIndex];
    if LCloud.HasVacuumLink and LCloud.VacuumHard and
      (LCloud.VacuumConflict = 0) and (LCloud.VacuumSupport > 0) then
    begin
      LHasValidatedVacuum := True;
    end;
    if (LCloud.Flux.InFlux > 0) and (CloudFluxRank(LCloud) > 0) then
    begin
      if (not LHasCloudScope) or BetterFluxCloud(LCloud, LBestCloud) then
      begin
        LBestCloud := LCloud;
        LHasCloudScope := True;
      end;
    end;
  end;

  LIslandUnloaded := 0;
  if (not AStep.SourceIslandFluxLegacy) and
    (AStep.SourceIslandFlux.OutFlux > Max(Int64(0),
    AStep.SourceLoadedSupportSum)) then
  begin
    LIslandUnloaded := AStep.SourceIslandFlux.OutFlux -
      Max(Int64(0), AStep.SourceLoadedSupportSum);
  end;

  if LHasCloudScope then
  begin
    LFlux := LBestCloud.Flux;
    LLoadedSupport := Max(Int64(0), LFlux.OutFlux);
    LMaxLeakTail := 0;
    LReading.UsedCloudScope := True;
    LReading.SourceCloudId := LBestCloud.CloudId;
  end
  else
  begin
    if AStep.SourceIslandFluxLegacy and
      (not FOptions.AllowLegacySynthesized) then
    begin
      LReading.Verdict := kvLegacySkipped;
      LReading.LegacySkipped := True;
      LReading.Flux := AStep.SourceIslandFlux;
      AVote.Directive := sdSoft;
      AVote.Confidence := 0.0;
      AVote.StopChance := 0.0;
      AVote.Details := TKirchhoffDetails.Create(LReading);
      Exit;
    end;
    LFlux := AStep.SourceIslandFlux;
    LLoadedSupport := Max(Int64(0), AStep.SourceLoadedSupportSum);
    LMaxLeakTail := Max(Int64(0), AStep.SourceIslandGlue.MaxSingleLeakTail);
    LReading.UsedCloudScope := False;
  end;

  LReading.Flux := LFlux;
  LReading.LoadedSupportSum := LLoadedSupport;
  LReading.MaxSingleLeakTail := LMaxLeakTail;

  EvaluateKirchhoffScope(LFlux, LLoadedSupport, LMaxLeakTail,
    LUnloadedOutFlux, LVerdict);
  LReading.UnloadedOutFlux := LUnloadedOutFlux;
  LObservability := ComputeObservability(LFlux, LUnloadedOutFlux);
  LReading.Observability := LObservability;

  if LVerdict = kvZeroCurrent then
  begin
    LReading.Verdict := kvZeroCurrent;
    AVote.Directive := sdVoidNoEvidence;
    AVote.Confidence := 0.0;
    AVote.StopChance := 0.0;
    AVote.Details := TKirchhoffDetails.Create(LReading);
    Exit;
  end;

  { Island LookupLimited hidden outflow must not be masked by a cloud scope. }
  if LHasCloudScope and AStep.LookupLimited and
    (not AStep.SourceIslandFluxLegacy) and (LIslandUnloaded > 0) and
    (LFlux.SinkFlux > 0) and (LIslandUnloaded >= LFlux.SinkFlux) then
  begin
    LReading.UnloadedOutFlux := LIslandUnloaded;
    LReading.LoadedSupportSum := Max(Int64(0), AStep.SourceLoadedSupportSum);
    LReading.Verdict := kvHiddenOutflowBudget;
    LObservability := ComputeObservability(AStep.SourceIslandFlux,
      LIslandUnloaded);
    LReading.Observability := LObservability;
    AVote.Directive := sdVoidBudget;
    AVote.StopChance := ClampUnit(Double(LFlux.SinkFlux) /
      Double(Max(Int64(1), LFlux.SinkFlux + LFlux.OutFlux)));
    AVote.Observability := LObservability;
    AVote.HasObservability := True;
    AVote.Confidence := ClampUnit(1.0 - LObservability);
    AVote.Details := TKirchhoffDetails.Create(LReading);
    Exit;
  end;

  { G01 fragment quarantine: glued fragment ends act as leaks unless backed by
    a validated hard vacuum link. }
  if FOptions.QuarantineGluedFragments and (not LHasValidatedVacuum) and
    (not AStep.SourceIslandFluxLegacy) and (LFlux.SinkFlux > 0) and
    (AStep.SourceIslandGlue.StartGlueFlux > 0) and
    ((AStep.SourceIslandGlue.StartGlueFlux >= LFlux.SinkFlux) or
    ((AStep.SourceIslandFlux.SinkFlux > 0) and
    (AStep.SourceIslandGlue.StartGlueFlux >=
    AStep.SourceIslandFlux.SinkFlux))) then
  begin
    LReading.Verdict := kvGluedFragment;
    LReading.GluedQuarantined := True;
    AVote.Directive := sdSoft;
    AVote.StopChance := 0.0;
    AVote.Confidence := FOptions.GluedConfidence;
    AVote.Observability := LObservability;
    AVote.HasObservability := True;
    AVote.Details := TKirchhoffDetails.Create(LReading);
    Exit;
  end;

  LReading.Verdict := LVerdict;
  case LVerdict of
    kvNoDrain:
      begin
        AVote.StopChance := 0.0;
        AVote.Observability := LObservability;
        AVote.HasObservability := True;
        if (LFlux.OutFlux >= FOptions.MinNoDrainSupport) and
          (not AStep.LookupLimited) then
        begin
          AVote.Directive := sdForbidStop;
          AVote.Confidence := 1.0;
        end
        else
        begin
          AVote.Directive := sdSoft;
          AVote.Confidence := Max(FOptions.LeakyConfidenceFloor,
            LObservability);
        end;
      end;
    kvHiddenOutflowBudget:
      begin
        AVote.StopChance := ClampUnit(Double(LFlux.SinkFlux) /
          Double(Max(Int64(1), LFlux.SinkFlux + LFlux.OutFlux)));
        AVote.Observability := LObservability;
        AVote.HasObservability := True;
        if AStep.LookupLimited then
        begin
          AVote.Directive := sdVoidBudget;
          AVote.Confidence := ClampUnit(1.0 - LObservability);
        end
        else
        begin
          LReading.Verdict := kvLeakyAmbiguous;
          AVote.Directive := sdSoft;
          AVote.Confidence := ClampUnit(LObservability *
            FOptions.LeakyConfidenceFloor);
        end;
      end;
    kvConservedDrain:
      begin
        AVote.Directive := sdSoft;
        AVote.StopChance := ClampUnit(Double(LFlux.SinkFlux) /
          Double(Max(Int64(1), LFlux.SinkFlux + LFlux.OutFlux)));
        AVote.Observability := LObservability;
        AVote.HasObservability := True;
        AVote.Confidence := LObservability;
      end;
    kvLeakyAmbiguous:
      begin
        AVote.Observability := LObservability;
        AVote.HasObservability := True;
        if (LFlux.SinkFlux <= 0) and (LFlux.OutFlux <= 0) then
        begin
          if AStep.LookupLimited then
          begin
            AVote.Directive := sdVoidBudget;
            AVote.StopChance := 0.0;
            AVote.Confidence := 1.0;
          end
          else
          begin
            AVote.Directive := sdSoft;
            AVote.StopChance := 0.0;
            AVote.Confidence := 0.0;
          end;
        end
        else
        begin
          AVote.Directive := sdSoft;
          AVote.StopChance := ClampUnit(Double(LFlux.SinkFlux) /
            Double(Max(Int64(1),
            LFlux.SinkFlux + LFlux.OutFlux + LMaxLeakTail)));
          AVote.Confidence := ClampUnit(LObservability *
            FOptions.LeakyConfidenceFloor);
        end;
      end;
    kvZeroCurrent, kvGluedFragment, kvLegacySkipped:
      begin
      end;
  end;

  AVote.Details := TKirchhoffDetails.Create(LReading);
end;

initialization
  StopProviders.RegisterProvider(TKirchhoffStopProvider);

end.
