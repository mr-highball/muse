(*
Copyright (c) 2026 mr-highball
SPDX-License-Identifier: LicenseRef-Muse-NC-1.0
Muse - noncommercial research and use with attribution.
Commercial use requires written permission. See LICENSE and NOTICE.md.
*)
unit muse.stop.vacuum;

{$mode delphi}
{$H+}

interface

uses
  muse.model,
  muse.termination;

type
  TVacuumStopOptions = record
    MinHardSupport: Int64;
    SoftPrior: Double;
    SoftPriorStopRate: Double;
    AllowUnconditioned: Boolean;
    AllowRootEmpty: Boolean;
  end;

  TVacuumReading = record
    Present: Boolean;
    Directive: TStopDirective;
    SourceCloudId: Cardinal;
    Conditioned: Boolean;
    Scope: TCloudLinkScope;
    Hard: Boolean;
    IsRootEmpty: Boolean;
    Support: Int64;
    Conflict: Int64;
    Trials: Int64;
    Weight: Integer;
  end;

function DefaultVacuumStopOptions: TVacuumStopOptions;
function VacuumReading(const AVote: TStopVote): TVacuumReading;
function VacuumStopProvider: IStopProvider; overload;
function VacuumStopProvider(const AOptions: TVacuumStopOptions): IStopProvider; overload;

implementation

uses
  Math,
  SysUtils,
  fpsha256;

type
  IVacuumDetails = interface(IInterface)
    ['{8A3F1C20-5E7B-4D41-9A2F-1C6B8E4039A1}']
    function Reading: TVacuumReading;
  end;

  TVacuumDetails = class(TInterfacedObject, IVacuumDetails)
  private
    FReading: TVacuumReading;
  public
    constructor Create(const AReading: TVacuumReading);
    function Reading: TVacuumReading;
  end;

  TVacuumStopProvider = class(TStopProviderBase,
    IStopConfiguration, IStopBoundaryProvider)
  private
    FOptions: TVacuumStopOptions;
  public
    constructor Create; overload; override;
    constructor Create(const AOptions: TVacuumStopOptions); reintroduce;
      overload; virtual;
    class function Family: String; override;
    function ConfigurationKey: String;
    function NeedsTopology: Boolean; override;
    procedure Evaluate(const AStep: TStopStep; const AParent: IStopState;
      out AChild: IStopState; out AVote: TStopVote); override;
  end;
  TVacuumStopProviderClass = class of TVacuumStopProvider;

function ClampUnit(const AValue: Double): Double;
begin
  if IsNan(AValue) or IsInfinite(AValue) then
  begin
    Exit(0.0);
  end;
  Result := Max(0.0, Min(1.0, AValue));
end;

function SaturatingEvidenceTotal(const ALeft, ARight: Int64): Int64;
begin
  if ALeft <= 0 then
  begin
    Exit(Max(Int64(0), ARight));
  end;
  if ARight <= 0 then
  begin
    Exit(ALeft);
  end;
  if ALeft > High(Int64) - ARight then
  begin
    Exit(High(Int64));
  end;
  Result := ALeft + ARight;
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

function DefaultVacuumStopOptions: TVacuumStopOptions;
begin
  Result := Default(TVacuumStopOptions);
  Result.MinHardSupport := 2;
  Result.SoftPrior := 1.0;
  Result.SoftPriorStopRate := 0.5;
  Result.AllowUnconditioned := True;
  Result.AllowRootEmpty := True;
end;

procedure CheckVacuumOptions(const AOptions: TVacuumStopOptions);
begin
  if (AOptions.MinHardSupport < 1) or
    IsNan(AOptions.SoftPrior) or IsInfinite(AOptions.SoftPrior) or
    (AOptions.SoftPrior < 0) or
    IsNan(AOptions.SoftPriorStopRate) or
    IsInfinite(AOptions.SoftPriorStopRate) or
    (AOptions.SoftPriorStopRate < 0) or (AOptions.SoftPriorStopRate > 1) then
  begin
    raise EArgumentException.Create('Invalid vacuum stopping options');
  end;
end;

function VacuumSettings(const AOptions: TVacuumStopOptions): RawByteString;
begin
  Result := 'vacuum-v1/' + IntToStr(AOptions.MinHardSupport) + '/' +
    EncodeDoubleHex(AOptions.SoftPrior) +
    EncodeDoubleHex(AOptions.SoftPriorStopRate) + '/' +
    IntToStr(Ord(AOptions.AllowUnconditioned)) + '/' +
    IntToStr(Ord(AOptions.AllowRootEmpty));
end;

constructor TVacuumDetails.Create(const AReading: TVacuumReading);
begin
  inherited Create;
  FReading := AReading;
end;

function TVacuumDetails.Reading: TVacuumReading;
begin
  Result := FReading;
end;

function VacuumReading(const AVote: TStopVote): TVacuumReading;
var
  LDetails: IVacuumDetails;
begin
  Result := Default(TVacuumReading);
  if Supports(AVote.Details, IVacuumDetails, LDetails) then
  begin
    Result := LDetails.Reading;
  end;
end;

function VacuumStopProvider: IStopProvider;
begin
  Result := StopProviders.Instantiate(TVacuumStopProvider.Family);
end;

function VacuumStopProvider(const AOptions: TVacuumStopOptions): IStopProvider;
begin
  Result := TVacuumStopProviderClass(
    StopProviders.Require(TVacuumStopProvider.Family)).Create(AOptions);
end;

constructor TVacuumStopProvider.Create;
begin
  Create(DefaultVacuumStopOptions);
end;

constructor TVacuumStopProvider.Create(const AOptions: TVacuumStopOptions);
begin
  inherited Create;
  CheckVacuumOptions(AOptions);
  FOptions := AOptions;
end;

class function TVacuumStopProvider.Family: String;
begin
  Result := 'vacuum';
end;

function TVacuumStopProvider.ConfigurationKey: String;
var
  LBytes: TBytes;
  LDigest: AnsiString;
  LSettings: RawByteString;
begin
  LSettings := VacuumSettings(FOptions);
  if LSettings = VacuumSettings(DefaultVacuumStopOptions) then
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

function TVacuumStopProvider.NeedsTopology: Boolean;
begin
  Result := False;
end;

function ScopeRank(const AConditioned: Boolean;
  const AScope: TCloudLinkScope): Integer;
begin
  if not AConditioned then
  begin
    Exit(0);
  end;
  if AScope = clsHistory then
  begin
    Exit(2);
  end;
  Result := 1;
end;

function BetterVacuumCandidate(const ANew, ACurrent: TStopCloudEvidence): Boolean;
var
  LCurRank: Integer;
  LNewRank: Integer;
begin
  LNewRank := ScopeRank(ANew.VacuumConditioned, ANew.VacuumScope);
  LCurRank := ScopeRank(ACurrent.VacuumConditioned, ACurrent.VacuumScope);
  if LNewRank <> LCurRank then
  begin
    Exit(LNewRank > LCurRank);
  end;
  if ANew.VacuumWeight <> ACurrent.VacuumWeight then
  begin
    Exit(ANew.VacuumWeight > ACurrent.VacuumWeight);
  end;
  if ANew.VacuumSupport <> ACurrent.VacuumSupport then
  begin
    Exit(ANew.VacuumSupport > ACurrent.VacuumSupport);
  end;
  Result := ANew.CloudId < ACurrent.CloudId;
end;

function BetterCondCandidate(const ANew, ACurrent: TStopCloudEvidence): Boolean;
var
  LCurRank: Integer;
  LNewRank: Integer;
begin
  LNewRank := ScopeRank(ANew.CondLinkConditioned, ANew.CondLinkScope);
  LCurRank := ScopeRank(ACurrent.CondLinkConditioned, ACurrent.CondLinkScope);
  if LNewRank <> LCurRank then
  begin
    Exit(LNewRank > LCurRank);
  end;
  if ANew.CondLinkSupport <> ACurrent.CondLinkSupport then
  begin
    Exit(ANew.CondLinkSupport > ACurrent.CondLinkSupport);
  end;
  Result := ANew.CloudId < ACurrent.CloudId;
end;

procedure TVacuumStopProvider.Evaluate(const AStep: TStopStep;
  const AParent: IStopState; out AChild: IStopState; out AVote: TStopVote);
var
  LBestForbid: TStopCloudEvidence;
  LBestRequire: TStopCloudEvidence;
  LBestRootCloudId: Cardinal;
  LBestRootSupport: Int64;
  LBestSoft: TStopCloudEvidence;
  LCloud: TStopCloudEvidence;
  LForbidRank: Integer;
  LHasForbid: Boolean;
  LHasRequire: Boolean;
  LHasSoft: Boolean;
  LIndex: Integer;
  LReading: TVacuumReading;
  LRequireRank: Integer;
  LTrials: Int64;
begin
  AChild := nil;
  AVote := Default(TStopVote);
  LReading := Default(TVacuumReading);
  LReading.Present := True;
  LReading.IsRootEmpty := AStep.IsRootEmpty;
  if AParent <> nil then
  begin
    { Stateless provider; parent state is intentionally unused. }
  end;

  LHasRequire := False;
  LHasForbid := False;
  LHasSoft := False;
  LBestRequire := Default(TStopCloudEvidence);
  LBestForbid := Default(TStopCloudEvidence);
  LBestSoft := Default(TStopCloudEvidence);
  LBestRootSupport := 0;
  LBestRootCloudId := 0;

  for LIndex := 0 to High(AStep.ActiveClouds) do
  begin
    LCloud := AStep.ActiveClouds[LIndex];
    if AStep.IsRootEmpty and (LCloud.EmptyAcceptSupport > LBestRootSupport) then
    begin
      LBestRootSupport := LCloud.EmptyAcceptSupport;
      LBestRootCloudId := LCloud.CloudId;
    end;
    if LCloud.HasVacuumLink and
      (FOptions.AllowUnconditioned or LCloud.VacuumConditioned) then
    begin
      if LCloud.VacuumHard and (LCloud.VacuumConflict = 0) and
        (LCloud.VacuumSupport >= FOptions.MinHardSupport) then
      begin
        if (not LHasRequire) or BetterVacuumCandidate(LCloud, LBestRequire) then
        begin
          LBestRequire := LCloud;
          LHasRequire := True;
        end;
      end
      else if (LCloud.VacuumSupport > 0) and
        ((LCloud.VacuumTrials > 0) or
        (LCloud.VacuumConflict > 0)) then
      begin
        if (not LHasSoft) or BetterVacuumCandidate(LCloud, LBestSoft) then
        begin
          LBestSoft := LCloud;
          LHasSoft := True;
        end;
      end;
    end;
    if LCloud.HasCondLink and LCloud.CondLinkHard and
      (LCloud.CondLinkConflict = 0) and
      (LCloud.CondLinkSupport >= FOptions.MinHardSupport) and
      (FOptions.AllowUnconditioned or LCloud.CondLinkConditioned) then
    begin
      if (not LHasForbid) or BetterCondCandidate(LCloud, LBestForbid) then
      begin
        LBestForbid := LCloud;
        LHasForbid := True;
      end;
    end;
  end;

  if LHasRequire and LHasForbid then
  begin
    LRequireRank := ScopeRank(LBestRequire.VacuumConditioned,
      LBestRequire.VacuumScope);
    LForbidRank := ScopeRank(LBestForbid.CondLinkConditioned,
      LBestForbid.CondLinkScope);
    if LRequireRank > LForbidRank then
    begin
      LHasForbid := False;
    end
    else if LForbidRank > LRequireRank then
    begin
      LHasRequire := False;
    end
    else
    begin
      AVote.Directive := sdConflict;
      AVote.StopChance := 0.5;
      AVote.Confidence := 1.0;
      LReading.Directive := sdConflict;
      LReading.SourceCloudId := LBestRequire.CloudId;
      LReading.Conditioned := LBestRequire.VacuumConditioned;
      LReading.Scope := LBestRequire.VacuumScope;
      LReading.Hard := True;
      LReading.Support := LBestRequire.VacuumSupport;
      LReading.Conflict := LBestForbid.CondLinkSupport;
      LReading.Trials := LBestRequire.VacuumTrials;
      LReading.Weight := LBestRequire.VacuumWeight;
      AVote.Details := TVacuumDetails.Create(LReading);
      Exit;
    end;
  end;

  if LHasRequire then
  begin
    AVote.Directive := sdRequireStop;
    AVote.StopChance := 1.0;
    AVote.Confidence := 1.0;
    LReading.Directive := sdRequireStop;
    LReading.SourceCloudId := LBestRequire.CloudId;
    LReading.Conditioned := LBestRequire.VacuumConditioned;
    LReading.Scope := LBestRequire.VacuumScope;
    LReading.Hard := True;
    LReading.Support := LBestRequire.VacuumSupport;
    LReading.Conflict := LBestRequire.VacuumConflict;
    LReading.Trials := LBestRequire.VacuumTrials;
    LReading.Weight := LBestRequire.VacuumWeight;
    AVote.Details := TVacuumDetails.Create(LReading);
    Exit;
  end;

  if LHasForbid then
  begin
    AVote.Directive := sdForbidStop;
    AVote.StopChance := 0.0;
    AVote.Confidence := 1.0;
    LReading.Directive := sdForbidStop;
    LReading.SourceCloudId := LBestForbid.CloudId;
    LReading.Conditioned := LBestForbid.CondLinkConditioned;
    LReading.Scope := LBestForbid.CondLinkScope;
    LReading.Hard := True;
    LReading.Support := LBestForbid.CondLinkSupport;
    LReading.Conflict := LBestForbid.CondLinkConflict;
    LReading.Trials := LBestForbid.CondLinkTrials;
    AVote.Details := TVacuumDetails.Create(LReading);
    Exit;
  end;

  if LHasSoft then
  begin
    LTrials := Max(LBestSoft.VacuumTrials,
      SaturatingEvidenceTotal(LBestSoft.VacuumSupport,
      LBestSoft.VacuumConflict));
    AVote.Directive := sdSoft;
    AVote.StopChance := ClampUnit((Double(LBestSoft.VacuumSupport) +
      FOptions.SoftPrior * FOptions.SoftPriorStopRate) /
      Max(1.0e-12, Double(LTrials) + FOptions.SoftPrior));
    AVote.Confidence := ClampUnit(Double(LTrials) /
      Max(1.0e-12, Double(LTrials) + FOptions.SoftPrior));
    LReading.Directive := sdSoft;
    LReading.SourceCloudId := LBestSoft.CloudId;
    LReading.Conditioned := LBestSoft.VacuumConditioned;
    LReading.Scope := LBestSoft.VacuumScope;
    LReading.Hard := False;
    LReading.Support := LBestSoft.VacuumSupport;
    LReading.Conflict := LBestSoft.VacuumConflict;
    LReading.Trials := LTrials;
    LReading.Weight := LBestSoft.VacuumWeight;
    AVote.Details := TVacuumDetails.Create(LReading);
    Exit;
  end;

  if AStep.IsRootEmpty and FOptions.AllowRootEmpty then
  begin
    if LBestRootSupport > 0 then
    begin
      if LBestRootSupport >= FOptions.MinHardSupport then
      begin
        AVote.Directive := sdRequireStop;
        AVote.StopChance := 1.0;
        AVote.Confidence := 1.0;
        LReading.Hard := True;
      end
      else
      begin
        AVote.Directive := sdSoft;
        AVote.StopChance := ClampUnit((Double(LBestRootSupport) +
          FOptions.SoftPrior * FOptions.SoftPriorStopRate) /
          Max(1.0e-12, Double(LBestRootSupport) + FOptions.SoftPrior));
        AVote.Confidence := ClampUnit(Double(LBestRootSupport) /
          Max(1.0e-12, Double(LBestRootSupport) + FOptions.SoftPrior));
      end;
      LReading.Directive := AVote.Directive;
      LReading.SourceCloudId := LBestRootCloudId;
      LReading.Support := LBestRootSupport;
      LReading.Trials := LBestRootSupport;
      AVote.Details := TVacuumDetails.Create(LReading);
      Exit;
    end;
    if (AStep.Choice.Link.Value = '') and (AStep.Choice.Link.Support > 0) and
      (AStep.Choice.Link.Stops > 0) then
    begin
      LTrials := SaturatingEvidenceTotal(AStep.Choice.Link.Support,
        AStep.Choice.Link.Conflict);
      if (AStep.Choice.Link.Conflict = 0) and
        (AStep.Choice.Link.Stops >= FOptions.MinHardSupport) and
        (AStep.SourceIslandFlux.OutFlux <= 0) then
      begin
        AVote.Directive := sdRequireStop;
        AVote.StopChance := 1.0;
        AVote.Confidence := 1.0;
        LReading.Hard := True;
      end
      else
      begin
        AVote.Directive := sdSoft;
        AVote.StopChance := ClampUnit((Double(AStep.Choice.Link.Stops) +
          FOptions.SoftPrior * FOptions.SoftPriorStopRate) /
          Max(1.0e-12, Double(LTrials) + FOptions.SoftPrior));
        AVote.Confidence := ClampUnit(Double(LTrials) /
          Max(1.0e-12, Double(LTrials) + FOptions.SoftPrior));
      end;
      LReading.Directive := AVote.Directive;
      LReading.Support := AStep.Choice.Link.Stops;
      LReading.Conflict := AStep.Choice.Link.Conflict;
      LReading.Trials := LTrials;
      AVote.Details := TVacuumDetails.Create(LReading);
      Exit;
    end;
  end;

  { Clean neutral abstention when no vacuum or hard continuation applies. }
  LReading.Directive := sdSoft;
  AVote.Details := TVacuumDetails.Create(LReading);
end;

initialization
  StopProviders.RegisterProvider(TVacuumStopProvider);

end.
