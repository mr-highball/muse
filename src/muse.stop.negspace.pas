(*
Copyright (c) 2026 mr-highball
SPDX-License-Identifier: LicenseRef-Muse-NC-1.0
Muse - noncommercial research and use with attribution.
Commercial use requires written permission. See LICENSE and NOTICE.md.
*)
unit muse.stop.negspace;

{$mode delphi}
{$H+}

interface

uses
  muse.model,
  muse.termination;

type
  TNegSpaceVerdictKind = (
    nsUnobserved,
    nsNeutral,
    nsUniversalSilence,
    nsDifferentialSilence,
    nsProhibitStop,
    nsForcedContinuation
  );

  TNegSpaceStopOptions = record
    MinBulkEof: Cardinal;
    MinCableTrials: Cardinal;
    CouponMultiplier: Cardinal;
    RequireValidatedCloud: Boolean;
  end;

  TNegSpaceReading = record
    Present: Boolean;
    Verdict: TNegSpaceVerdictKind;
    SuppressedBytes: TByteMask256;
    WitnessedBytes: TByteMask256;
    SourceIslandId: Cardinal;
    SourceCloudId: Cardinal;
    Exposures: Cardinal;
    EofExposures: Cardinal;
    DistinctFollowers: Word;
    ValidatedLocal: Boolean;
    AuthoredTurn: Boolean;
  end;

function DefaultNegSpaceStopOptions: TNegSpaceStopOptions;
function NegSpaceReading(const AVote: TStopVote): TNegSpaceReading;
function PopCount64(const AValue: QWord): Word; inline;
function PopCount256(const ABits: TByteMask256): Word; inline;
function EvaluateNegativeSpace(const AGlobal, AContext: TNegativeSpaceMask;
  const AIslandId, ACloudId: Cardinal; const AAuthoredTurn: Boolean;
  const AMinBulkEof: Cardinal = 2; const AMinCableTrials: Cardinal = 4;
  const ACouponMultiplier: Cardinal = 2): TNegSpaceReading;
function NegativeSpaceStopProvider: IStopProvider; overload;
function NegativeSpaceStopProvider(
  const AOptions: TNegSpaceStopOptions): IStopProvider; overload;

implementation

uses
  Math,
  SysUtils,
  fpsha256;

type
  INegSpaceDetails = interface(IInterface)
    ['{3B6A9E12-74D5-4F29-A18C-6D4E0B83F5D4}']
    function Reading: TNegSpaceReading;
  end;

  TNegSpaceDetails = class(TInterfacedObject, INegSpaceDetails)
  private
    FReading: TNegSpaceReading;
  public
    constructor Create(const AReading: TNegSpaceReading);
    function Reading: TNegSpaceReading;
  end;

  TNegativeSpaceStopProvider = class(TStopProviderBase,
    IStopConfiguration, IStopBoundaryProvider)
  private
    FOptions: TNegSpaceStopOptions;
  public
    constructor Create; overload; override;
    constructor Create(const AOptions: TNegSpaceStopOptions); reintroduce;
      overload; virtual;
    class function Family: String; override;
    function ConfigurationKey: String;
    function NeedsTopology: Boolean; override;
    procedure Evaluate(const AStep: TStopStep; const AParent: IStopState;
      out AChild: IStopState; out AVote: TStopVote); override;
  end;
  TNegativeSpaceStopProviderClass = class of TNegativeSpaceStopProvider;

function ClampUnit(const AValue: Double): Double;
begin
  if IsNan(AValue) or IsInfinite(AValue) then
  begin
    Exit(0.0);
  end;
  Result := Max(0.0, Min(1.0, AValue));
end;

function DefaultNegSpaceStopOptions: TNegSpaceStopOptions;
begin
  Result := Default(TNegSpaceStopOptions);
  Result.MinBulkEof := 2;
  Result.MinCableTrials := 4;
  Result.CouponMultiplier := 2;
  Result.RequireValidatedCloud := True;
end;

procedure CheckNegSpaceOptions(const AOptions: TNegSpaceStopOptions);
begin
  if (AOptions.MinBulkEof < 1) or (AOptions.MinCableTrials < 1) or
    (AOptions.CouponMultiplier < 1) then
  begin
    raise EArgumentException.Create('Invalid negative-space stopping options');
  end;
end;

function NegSpaceSettings(const AOptions: TNegSpaceStopOptions): RawByteString;
begin
  Result := 'negspace-v1/' + IntToStr(AOptions.MinBulkEof) + '/' +
    IntToStr(AOptions.MinCableTrials) + '/' +
    IntToStr(AOptions.CouponMultiplier) + '/' +
    IntToStr(Ord(AOptions.RequireValidatedCloud));
end;

constructor TNegSpaceDetails.Create(const AReading: TNegSpaceReading);
begin
  inherited Create;
  FReading := AReading;
end;

function TNegSpaceDetails.Reading: TNegSpaceReading;
begin
  Result := FReading;
end;

function NegSpaceReading(const AVote: TStopVote): TNegSpaceReading;
var
  LDetails: INegSpaceDetails;
begin
  Result := Default(TNegSpaceReading);
  if Supports(AVote.Details, INegSpaceDetails, LDetails) then
  begin
    Result := LDetails.Reading;
  end;
end;

function PopCount64(const AValue: QWord): Word; inline;
var
  LWork: QWord;
begin
  { Overflow-safe SWAR bit count without 64-bit wraparound multiplication. }
  LWork := AValue - ((AValue shr 1) and QWord($5555555555555555));
  LWork := (LWork and QWord($3333333333333333)) +
    ((LWork shr 2) and QWord($3333333333333333));
  LWork := (LWork + (LWork shr 4)) and QWord($0F0F0F0F0F0F0F0F);
  LWork := LWork + (LWork shr 8);
  LWork := LWork + (LWork shr 16);
  LWork := LWork + (LWork shr 32);
  Result := Word(LWork and QWord($7F));
end;

function PopCount256(const ABits: TByteMask256): Word; inline;
begin
  Result := PopCount64(ABits[0]) + PopCount64(ABits[1]) +
    PopCount64(ABits[2]) + PopCount64(ABits[3]);
end;

function EvaluateNegativeSpace(const AGlobal, AContext: TNegativeSpaceMask;
  const AIslandId, ACloudId: Cardinal; const AAuthoredTurn: Boolean;
  const AMinBulkEof: Cardinal; const AMinCableTrials: Cardinal;
  const ACouponMultiplier: Cardinal): TNegSpaceReading;
var
  LCtxPop: Word;
  LGlobalPop: Word;
  LIdx: Integer;
  LMinEof: Cardinal;
  LNonStop: Cardinal;
  LSuppPop: Word;
begin
  Result := Default(TNegSpaceReading);
  Result.Present := True;
  Result.SourceIslandId := AIslandId;
  Result.SourceCloudId := ACloudId;
  Result.Exposures := AContext.TotalExposures;
  Result.EofExposures := AContext.EofExposures;
  Result.AuthoredTurn := AAuthoredTurn;
  Result.WitnessedBytes := AContext.SeenFollowers;
  LCtxPop := PopCount256(AContext.SeenFollowers);
  Result.DistinctFollowers := LCtxPop;
  if AContext.TotalExposures = 0 then
  begin
    Result.Verdict := nsUnobserved;
    Exit;
  end;
  if AAuthoredTurn then
  begin
    LMinEof := 1;
  end
  else
  begin
    LMinEof := AMinBulkEof;
  end;
  if AContext.TotalExposures >= AContext.EofExposures then
  begin
    LNonStop := AContext.TotalExposures - AContext.EofExposures;
  end
  else
  begin
    LNonStop := 0;
  end;
  if (AContext.EofExposures = 0) and (LNonStop >= AMinCableTrials) and
    (LCtxPop >= 2) then
  begin
    Result.Verdict := nsProhibitStop;
    Exit;
  end;
  if (AContext.EofExposures = 0) and (LNonStop >= LMinEof) and
    (LCtxPop = 1) then
  begin
    Result.Verdict := nsForcedContinuation;
    for LIdx := 0 to 3 do
    begin
      Result.SuppressedBytes[LIdx] :=
        AGlobal.SeenFollowers[LIdx] and (not AContext.SeenFollowers[LIdx]);
    end;
    Exit;
  end;
  if (AContext.EofExposures >= LMinEof) and (LCtxPop = 0) then
  begin
    Result.Verdict := nsUniversalSilence;
    Result.SuppressedBytes := AGlobal.SeenFollowers;
    Exit;
  end;
  LGlobalPop := PopCount256(AGlobal.SeenFollowers);
  for LIdx := 0 to 3 do
  begin
    Result.SuppressedBytes[LIdx] :=
      AGlobal.SeenFollowers[LIdx] and (not AContext.SeenFollowers[LIdx]);
  end;
  LSuppPop := PopCount256(Result.SuppressedBytes);
  if (AContext.EofExposures >= LMinEof) and (LSuppPop > 0) and
    (QWord(AContext.TotalExposures) >=
    QWord(ACouponMultiplier) * QWord(LGlobalPop)) then
  begin
    Result.Verdict := nsDifferentialSilence;
    Exit;
  end;
  Result.SuppressedBytes := Default(TByteMask256);
  Result.Verdict := nsNeutral;
end;

function NegativeSpaceStopProvider: IStopProvider;
begin
  Result := StopProviders.Instantiate(TNegativeSpaceStopProvider.Family);
end;

function NegativeSpaceStopProvider(
  const AOptions: TNegSpaceStopOptions): IStopProvider;
begin
  Result := TNegativeSpaceStopProviderClass(
    StopProviders.Require(TNegativeSpaceStopProvider.Family)).Create(AOptions);
end;

constructor TNegativeSpaceStopProvider.Create;
begin
  Create(DefaultNegSpaceStopOptions);
end;

constructor TNegativeSpaceStopProvider.Create(
  const AOptions: TNegSpaceStopOptions);
begin
  inherited Create;
  CheckNegSpaceOptions(AOptions);
  FOptions := AOptions;
end;

class function TNegativeSpaceStopProvider.Family: String;
begin
  Result := 'negspace';
end;

function TNegativeSpaceStopProvider.ConfigurationKey: String;
var
  LBytes: TBytes;
  LDigest: AnsiString;
  LSettings: RawByteString;
begin
  LSettings := NegSpaceSettings(FOptions);
  if LSettings = NegSpaceSettings(DefaultNegSpaceStopOptions) then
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

function TNegativeSpaceStopProvider.NeedsTopology: Boolean;
begin
  Result := False;
end;

procedure OrMask(var ATarget: TByteMask256; const ASource: TByteMask256); inline;
var
  LWord: Integer;
begin
  for LWord := 0 to 3 do
  begin
    ATarget[LWord] := ATarget[LWord] or ASource[LWord];
  end;
end;

procedure TNegativeSpaceStopProvider.Evaluate(const AStep: TStopStep;
  const AParent: IStopState; out AChild: IStopState; out AVote: TStopVote);
var
  LAuthored: Boolean;
  LBestForbid: TNegSpaceReading;
  LBestRequire: TNegSpaceReading;
  LBestSoft: TNegSpaceReading;
  LCloud: TStopCloudEvidence;
  LCloudApplied: Boolean;
  LHasForbid: Boolean;
  LHasRequire: Boolean;
  LHasSoft: Boolean;
  LIndex: Integer;
  LIslandReading: TNegSpaceReading;
  LReading: TNegSpaceReading;
  LSuppressedUnion: TByteMask256;
  LValidated: Boolean;
  LWitnessedUnion: TByteMask256;
  LWord: Integer;
begin
  AChild := nil;
  AVote := Default(TStopVote);
  LReading := Default(TNegSpaceReading);
  LReading.Present := True;
  LReading.SourceIslandId := AStep.Choice.Source;
  if AParent <> nil then
  begin
    { Stateless provider; parent state is intentionally unused. }
  end;

  LCloudApplied := False;
  LHasForbid := False;
  LHasRequire := False;
  LHasSoft := False;
  LBestForbid := Default(TNegSpaceReading);
  LBestRequire := Default(TNegSpaceReading);
  LBestSoft := Default(TNegSpaceReading);
  LSuppressedUnion := Default(TByteMask256);
  LWitnessedUnion := Default(TByteMask256);

  for LIndex := 0 to High(AStep.ActiveClouds) do
  begin
    LCloud := AStep.ActiveClouds[LIndex];
    if not LCloud.HasNegSpace then
    begin
      Continue;
    end;
    LValidated := (LCloud.NegSpaceFlags and CNegSpaceFlagValidatedLocal) <> 0;
    if FOptions.RequireValidatedCloud and (not LValidated) then
    begin
      Continue;
    end;
    LCloudApplied := True;
    LAuthored := AStep.IsRootEmpty or
      ((LCloud.NegSpaceFlags and CNegSpaceFlagAuthoredTurn) <> 0);
    LReading := EvaluateNegativeSpace(AStep.SourceIslandNegSpace,
      LCloud.NegSpace, AStep.Choice.Source, LCloud.CloudId, LAuthored,
      FOptions.MinBulkEof, FOptions.MinCableTrials, FOptions.CouponMultiplier);
    LReading.ValidatedLocal := LValidated;
    OrMask(LWitnessedUnion, LReading.WitnessedBytes);
    case LReading.Verdict of
      nsProhibitStop, nsForcedContinuation:
        begin
          if LReading.Verdict = nsForcedContinuation then
          begin
            OrMask(LSuppressedUnion, LReading.SuppressedBytes);
          end;
          if (not LHasForbid) or
            (LReading.Exposures > LBestForbid.Exposures) or
            ((LReading.Exposures = LBestForbid.Exposures) and
            (LReading.SourceCloudId < LBestForbid.SourceCloudId)) then
          begin
            LHasForbid := True;
            LBestForbid := LReading;
          end;
        end;
      nsUniversalSilence:
        begin
          OrMask(LSuppressedUnion, LReading.SuppressedBytes);
          if LValidated or AStep.IsRootEmpty then
          begin
            if (not LHasRequire) or
              (LReading.EofExposures > LBestRequire.EofExposures) or
              ((LReading.EofExposures = LBestRequire.EofExposures) and
              (LReading.SourceCloudId < LBestRequire.SourceCloudId)) then
            begin
              LHasRequire := True;
              LBestRequire := LReading;
            end;
          end
          else if (not LHasSoft) or
            (LReading.Exposures > LBestSoft.Exposures) then
          begin
            LHasSoft := True;
            LBestSoft := LReading;
          end;
        end;
      nsDifferentialSilence:
        begin
          OrMask(LSuppressedUnion, LReading.SuppressedBytes);
          if (not LHasSoft) or
            (LReading.Exposures > LBestSoft.Exposures) or
            ((LReading.Exposures = LBestSoft.Exposures) and
            (LReading.SourceCloudId < LBestSoft.SourceCloudId)) then
          begin
            LHasSoft := True;
            LBestSoft := LReading;
          end;
        end;
      nsUnobserved, nsNeutral:
        begin
        end;
    end;
  end;

  if not LCloudApplied then
  begin
    LIslandReading := EvaluateNegativeSpace(AStep.SourceIslandNegSpace,
      AStep.SourceIslandNegSpace, AStep.Choice.Source, 0, AStep.IsRootEmpty,
      FOptions.MinBulkEof, FOptions.MinCableTrials, FOptions.CouponMultiplier);
    LReading := LIslandReading;
    LWitnessedUnion := LIslandReading.WitnessedBytes;
    case LIslandReading.Verdict of
      nsUnobserved:
        begin
          AVote.Directive := sdVoidNoEvidence;
          AVote.StopChance := 0.0;
          AVote.Confidence := 0.0;
        end;
      nsProhibitStop, nsForcedContinuation:
        begin
          AVote.Directive := sdForbidStop;
          AVote.StopChance := 0.0;
          AVote.Confidence := 1.0;
          LSuppressedUnion := LIslandReading.SuppressedBytes;
        end;
      nsUniversalSilence:
        begin
          if AStep.IsRootEmpty then
          begin
            AVote.Directive := sdRequireStop;
            AVote.StopChance := 1.0;
            AVote.Confidence := 1.0;
            LSuppressedUnion := LIslandReading.SuppressedBytes;
          end
          else if (AStep.SourceIslandGlue.StartGlueFlux > 0) and
            (AStep.SourceIslandGlue.StartGlueFlux >=
            Int64(LIslandReading.EofExposures)) then
          begin
            { G01 fragment glue guard: avoid claiming universal silence on glued tips. }
            AVote.Directive := sdSoft;
            AVote.StopChance := 0.0;
            AVote.Confidence := 0.0;
          end
          else
          begin
            AVote.Directive := sdSoft;
            AVote.StopChance := 1.0;
            AVote.Confidence := ClampUnit(Double(LIslandReading.Exposures) /
              (Double(LIslandReading.Exposures) +
              Double(FOptions.MinBulkEof)));
            LSuppressedUnion := LIslandReading.SuppressedBytes;
          end;
        end;
      nsDifferentialSilence:
        begin
          AVote.Directive := sdSoft;
          AVote.StopChance := ClampUnit(Double(LIslandReading.EofExposures) /
            Double(Max(Cardinal(1), LIslandReading.Exposures)));
          AVote.Confidence := ClampUnit(Double(LIslandReading.Exposures) /
            (Double(LIslandReading.Exposures) +
            Double(FOptions.MinBulkEof)));
          LSuppressedUnion := LIslandReading.SuppressedBytes;
        end;
      nsNeutral:
        begin
          AVote.Directive := sdSoft;
          AVote.StopChance := 0.0;
          AVote.Confidence := 0.0;
        end;
    end;
  end
  else if LHasRequire and LHasForbid then
  begin
    AVote.Directive := sdConflict;
    AVote.StopChance := 0.5;
    AVote.Confidence := 1.0;
    LReading := LBestRequire;
  end
  else if LHasForbid then
  begin
    AVote.Directive := sdForbidStop;
    AVote.StopChance := 0.0;
    AVote.Confidence := 1.0;
    LReading := LBestForbid;
  end
  else if LHasRequire then
  begin
    AVote.Directive := sdRequireStop;
    AVote.StopChance := 1.0;
    AVote.Confidence := 1.0;
    LReading := LBestRequire;
  end
  else if LHasSoft then
  begin
    AVote.Directive := sdSoft;
    AVote.StopChance := ClampUnit(Double(LBestSoft.EofExposures) /
      Double(Max(Cardinal(1), LBestSoft.Exposures)));
    AVote.Confidence := ClampUnit(Double(LBestSoft.Exposures) /
      (Double(LBestSoft.Exposures) + Double(FOptions.MinBulkEof)));
    LReading := LBestSoft;
  end
  else
  begin
    { Strict abstention on unobserved / neutral context (e.g. unseen UX/XX). }
    if AStep.SourceIslandNegSpace.TotalExposures = 0 then
    begin
      AVote.Directive := sdVoidNoEvidence;
    end
    else
    begin
      AVote.Directive := sdSoft;
    end;
    AVote.StopChance := 0.0;
    AVote.Confidence := 0.0;
  end;

  AVote.WitnessedBytes := LWitnessedUnion;
  for LWord := 0 to 3 do
  begin
    AVote.SuppressedBytes[LWord] :=
      LSuppressedUnion[LWord] and (not LWitnessedUnion[LWord]);
  end;
  AVote.HasSuppressedBytes := PopCount256(AVote.SuppressedBytes) > 0;
  LReading.SuppressedBytes := AVote.SuppressedBytes;
  LReading.WitnessedBytes := AVote.WitnessedBytes;
  AVote.Details := TNegSpaceDetails.Create(LReading);
end;

initialization
  StopProviders.RegisterProvider(TNegativeSpaceStopProvider);

end.
