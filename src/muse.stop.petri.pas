(*
Copyright (c) 2026 mr-highball
SPDX-License-Identifier: LicenseRef-Muse-NC-1.0
Muse - noncommercial research and use with attribution.
Commercial use requires written permission. See LICENSE and NOTICE.md.
*)
unit muse.stop.petri;

{$mode delphi}
{$H+}

interface

uses
  muse.model,
  muse.termination;

const
  CMinObligPrecisionMillionths = Int64(950000);
  CMinObligSupport = Int64(2);
  CPetriMaxSlots = 31;
  CPetriMaxDepth = 3;

type
  TPetriMarkingStatus = (
    pmsAccepting,
    pmsLive,
    pmsUnmarkedOod,
    pmsDeadlockCap,
    pmsDeadlockMissing,
    pmsDeadlockConflict,
    pmsLivelock
  );

  TPetriSlotTable = record
    Count: Byte;
    OverflowedSlots: Boolean;
    TargetClouds: array[1..CPetriMaxSlots] of Cardinal;
    MaxDepths: array[1..CPetriMaxSlots] of Byte;
  end;

  TPetriStopOptions = record
    MinSupport: Int64;
    MinPrecisionMillionths: Int64;
    RequireBroaderValidation: Boolean;
    SoftPrior: Double;
    DetectLivelock: Boolean;
  end;

  TPetriReading = record
    Present: Boolean;
    Status: TPetriMarkingStatus;
    MarkingBefore: UInt64;
    MarkingAfter: UInt64;
    OpenObligations: Word;
    SlotCount: Byte;
    DepthOverflow: Boolean;
    SlotOverflow: Boolean;
    LivelockDetected: Boolean;
    Accepting: Boolean;
    JustDischarged: Boolean;
    AcceptSupport: Int64;
    SourceCloudId: Cardinal;
  end;

function DefaultPetriStopOptions: TPetriStopOptions;
function PetriReading(const AVote: TStopVote): TPetriReading;
function ObligationIsActiveHard(const AOblig: TCloudObligation;
  const ARequireBroader: Boolean = False;
  const AMinSupport: Int64 = CMinObligSupport;
  const AMinPrecisionMillionths: Int64 = CMinObligPrecisionMillionths): Boolean;
function FindPetriSlot(const ATable: TPetriSlotTable;
  const ATargetCloudId: Cardinal): Integer;
function PlaceTokens(const AMarking: UInt64; const ASlot: Byte): Byte; inline;
procedure InjectPetriToken(var AMarking: UInt64; const ASlot, AMaxDepth: Byte;
  var ADepthOverflow: Boolean); inline;
procedure ConsumePetriToken(var AMarking: UInt64; const ASlot: Byte); inline;
function HasOpenObligations(const AMarking: UInt64): Boolean; inline;
function IsAcceptingMarking(const AMarking: UInt64): Boolean; inline;
function PetriStopProvider: IStopProvider; overload;
function PetriStopProvider(const AOptions: TPetriStopOptions): IStopProvider; overload;

implementation

uses
  Math,
  SysUtils,
  fpsha256;

type
  IPetriDetails = interface(IInterface)
    ['{F28C4D61-63E9-4B15-97A0-2C8F5E17A8E5}']
    function Reading: TPetriReading;
  end;

  TPetriDetails = class(TInterfacedObject, IPetriDetails)
  private
    FReading: TPetriReading;
  public
    constructor Create(const AReading: TPetriReading);
    function Reading: TPetriReading;
  end;

  TPetriOpenerClouds = array[1..CPetriMaxSlots] of Cardinal;
  TPetriOpenerFlags = array[1..CPetriMaxSlots] of Boolean;

  IPetriStopState = interface(IStopState)
    ['{9D5B7A03-14F2-4E83-B629-4A1E7C39B2F6}']
    function Marking: UInt64;
    function SourceIsland: Cardinal;
    function TargetIsland: Cardinal;
    function ChoiceValue: RawByteString;
    function DepthOverflow: Boolean;
    function Slots: TPetriSlotTable;
    function SlotOpeners: TPetriOpenerClouds;
    function SlotOpenerSelfNest: TPetriOpenerFlags;
    function ParentState: IPetriStopState;
    function HasSeenRootCloud(const ACloudId: Cardinal): Boolean;
    function HasAncestorState(const ASourceIsland, ATargetIsland: Cardinal;
      const AChoiceValue: RawByteString; const AMarking: UInt64): Boolean;
  end;

  TPetriStopState = class(TInterfacedObject, IStopState, IPetriStopState)
  private
    FMarking: UInt64;
    FSourceIsland: Cardinal;
    FTargetIsland: Cardinal;
    FChoiceValue: RawByteString;
    FDepthOverflow: Boolean;
    FSlots: TPetriSlotTable;
    FSlotOpeners: TPetriOpenerClouds;
    FSlotOpenerSelfNest: TPetriOpenerFlags;
    FSeenRootClouds: TCloudIds;
    FParent: IPetriStopState;
  public
    constructor Create(const AMarking: UInt64;
      const ASourceIsland, ATargetIsland: Cardinal;
      const AChoiceValue: RawByteString; const ADepthOverflow: Boolean;
      const ASlots: TPetriSlotTable; const ASlotOpeners: TPetriOpenerClouds;
      const ASlotOpenerSelfNest: TPetriOpenerFlags;
      const ASeenRootClouds: TCloudIds; const AParent: IPetriStopState);
    function Marking: UInt64;
    function SourceIsland: Cardinal;
    function TargetIsland: Cardinal;
    function ChoiceValue: RawByteString;
    function DepthOverflow: Boolean;
    function Slots: TPetriSlotTable;
    function SlotOpeners: TPetriOpenerClouds;
    function SlotOpenerSelfNest: TPetriOpenerFlags;
    function ParentState: IPetriStopState;
    function HasSeenRootCloud(const ACloudId: Cardinal): Boolean;
    function HasAncestorState(const ASourceIsland, ATargetIsland: Cardinal;
      const AChoiceValue: RawByteString; const AMarking: UInt64): Boolean;
  end;

  TPetriStopProvider = class(TStopProviderBase,
    IStopConfiguration, IStopBoundaryProvider)
  private
    FOptions: TPetriStopOptions;
  public
    constructor Create; overload; override;
    constructor Create(const AOptions: TPetriStopOptions); reintroduce;
      overload; virtual;
    class function Family: String; override;
    function ConfigurationKey: String;
    function NeedsTopology: Boolean; override;
    procedure Evaluate(const AStep: TStopStep; const AParent: IStopState;
      out AChild: IStopState; out AVote: TStopVote); override;
  end;
  TPetriStopProviderClass = class of TPetriStopProvider;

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

function DefaultPetriStopOptions: TPetriStopOptions;
begin
  Result := Default(TPetriStopOptions);
  Result.MinSupport := CMinObligSupport;
  Result.MinPrecisionMillionths := CMinObligPrecisionMillionths;
  Result.RequireBroaderValidation := False;
  Result.SoftPrior := 1.0;
  Result.DetectLivelock := True;
end;

procedure CheckPetriOptions(const AOptions: TPetriStopOptions);
begin
  if (AOptions.MinSupport < 1) or
    (AOptions.MinPrecisionMillionths < 0) or
    (AOptions.MinPrecisionMillionths > 1000000) or
    IsNan(AOptions.SoftPrior) or IsInfinite(AOptions.SoftPrior) or
    (AOptions.SoftPrior < 0) then
  begin
    raise EArgumentException.Create('Invalid Petri stopping options');
  end;
end;

function PetriSettings(const AOptions: TPetriStopOptions): RawByteString;
begin
  Result := 'petri-v1/' + IntToStr(AOptions.MinSupport) + '/' +
    IntToStr(AOptions.MinPrecisionMillionths) + '/' +
    IntToStr(Ord(AOptions.RequireBroaderValidation)) + '/' +
    EncodeDoubleHex(AOptions.SoftPrior) + '/' +
    IntToStr(Ord(AOptions.DetectLivelock));
end;

constructor TPetriDetails.Create(const AReading: TPetriReading);
begin
  inherited Create;
  FReading := AReading;
end;

function TPetriDetails.Reading: TPetriReading;
begin
  Result := FReading;
end;

function PetriReading(const AVote: TStopVote): TPetriReading;
var
  LDetails: IPetriDetails;
begin
  Result := Default(TPetriReading);
  if Supports(AVote.Details, IPetriDetails, LDetails) then
  begin
    Result := LDetails.Reading;
  end;
end;

function ObligationIsActiveHard(const AOblig: TCloudObligation;
  const ARequireBroader: Boolean; const AMinSupport: Int64;
  const AMinPrecisionMillionths: Int64): Boolean;
var
  LTrials: Int64;
begin
  if ((AOblig.Flags and CObligFlagInject) = 0) or
    ((AOblig.Flags and CObligFlagValidatedLocal) = 0) then
  begin
    Exit(False);
  end;
  if ARequireBroader and
    ((AOblig.Flags and CObligFlagValidatedBroader) = 0) then
  begin
    Exit(False);
  end;
  if (AOblig.TargetCloudId = 0) or (AOblig.FulfillSupport < AMinSupport) or
    (AOblig.UnfulfilledConflict < 0) then
  begin
    Exit(False);
  end;
  if AOblig.UnfulfilledConflict > High(Int64) - AOblig.FulfillSupport then
  begin
    Result := (Double(AOblig.FulfillSupport) /
      (Double(AOblig.FulfillSupport) +
      Double(AOblig.UnfulfilledConflict))) >=
      (Double(AMinPrecisionMillionths) / 1000000.0);
    Exit;
  end;
  LTrials := AOblig.FulfillSupport + AOblig.UnfulfilledConflict;
  if LTrials <= 0 then
  begin
    Exit(False);
  end;
  if (AOblig.FulfillSupport <= Int64(9000000000000)) and
    (LTrials <= Int64(9000000000000)) then
  begin
    Result := (AOblig.FulfillSupport * Int64(1000000)) >=
      (AMinPrecisionMillionths * LTrials);
  end
  else
  begin
    Result := (Double(AOblig.FulfillSupport) / Double(LTrials)) >=
      (Double(AMinPrecisionMillionths) / 1000000.0);
  end;
end;

function FindPetriSlot(const ATable: TPetriSlotTable;
  const ATargetCloudId: Cardinal): Integer;
var
  LHi: Integer;
  LLo: Integer;
  LMid: Integer;
begin
  LLo := 1;
  LHi := ATable.Count;
  while LLo <= LHi do
  begin
    LMid := (LLo + LHi) shr 1;
    if ATable.TargetClouds[LMid] = ATargetCloudId then
    begin
      Exit(LMid);
    end;
    if ATable.TargetClouds[LMid] < ATargetCloudId then
    begin
      LLo := LMid + 1;
    end
    else
    begin
      LHi := LMid - 1;
    end;
  end;
  Result := 0;
end;

function PlaceTokens(const AMarking: UInt64; const ASlot: Byte): Byte; inline;
begin
  Result := Byte((AMarking shr (ASlot shl 1)) and UInt64(3));
end;

procedure SetPlaceTokens(var AMarking: UInt64; const ASlot, AValue: Byte); inline;
var
  LShift: Byte;
begin
  LShift := ASlot shl 1;
  AMarking := (AMarking and (not (UInt64(3) shl LShift))) or
    (UInt64(AValue and 3) shl LShift);
end;

procedure InjectPetriToken(var AMarking: UInt64; const ASlot, AMaxDepth: Byte;
  var ADepthOverflow: Boolean); inline;
var
  LCap: Byte;
  LCurr: Byte;
begin
  if (ASlot < 1) or (ASlot > CPetriMaxSlots) then
  begin
    Exit;
  end;
  LCap := AMaxDepth;
  if LCap < 1 then
  begin
    LCap := 1;
  end
  else if LCap > CPetriMaxDepth then
  begin
    LCap := CPetriMaxDepth;
  end;
  LCurr := PlaceTokens(AMarking, ASlot);
  if LCurr >= LCap then
  begin
    ADepthOverflow := True;
    Exit;
  end;
  SetPlaceTokens(AMarking, ASlot, LCurr + 1);
end;

procedure ConsumePetriToken(var AMarking: UInt64; const ASlot: Byte); inline;
var
  LCurr: Byte;
begin
  if (ASlot < 1) or (ASlot > CPetriMaxSlots) then
  begin
    Exit;
  end;
  LCurr := PlaceTokens(AMarking, ASlot);
  if LCurr > 0 then
  begin
    SetPlaceTokens(AMarking, ASlot, LCurr - 1);
  end;
end;

function HasOpenObligations(const AMarking: UInt64): Boolean; inline;
begin
  Result := (AMarking shr 2) <> 0;
end;

function IsAcceptingMarking(const AMarking: UInt64): Boolean; inline;
begin
  Result := ((AMarking shr 2) = 0) and ((AMarking and UInt64(3)) >= 1);
end;

function TotalOpenTokens(const AMarking: UInt64; const ASlotCount: Byte): Word;
var
  LSlot: Byte;
begin
  Result := 0;
  for LSlot := 1 to ASlotCount do
  begin
    Inc(Result, PlaceTokens(AMarking, LSlot));
  end;
end;

function EnsureSlotSorted(var ATable: TPetriSlotTable; var AMarking: UInt64;
  var AOpeners: TPetriOpenerClouds; var AOpenerSelfNest: TPetriOpenerFlags;
  const ATargetCloudId: Cardinal; const AMaxDepth: Byte): Integer;
var
  LCap: Byte;
  LExisting: Integer;
  LInsertPos: Integer;
  LNewMarking: UInt64;
  LOldTokens: array[1..CPetriMaxSlots] of Byte;
  LSlot: Integer;
begin
  if ATargetCloudId = 0 then
  begin
    Exit(0);
  end;
  LCap := AMaxDepth;
  if LCap < 1 then
  begin
    LCap := 1;
  end
  else if LCap > CPetriMaxDepth then
  begin
    LCap := CPetriMaxDepth;
  end;
  LExisting := FindPetriSlot(ATable, ATargetCloudId);
  if LExisting > 0 then
  begin
    if LCap > ATable.MaxDepths[LExisting] then
    begin
      ATable.MaxDepths[LExisting] := LCap;
    end;
    Exit(LExisting);
  end;
  if ATable.Count >= CPetriMaxSlots then
  begin
    ATable.OverflowedSlots := True;
    Exit(0);
  end;
  for LSlot := 1 to ATable.Count do
  begin
    LOldTokens[LSlot] := PlaceTokens(AMarking, Byte(LSlot));
  end;
  LInsertPos := 1;
  while (LInsertPos <= ATable.Count) and
    (ATable.TargetClouds[LInsertPos] < ATargetCloudId) do
  begin
    Inc(LInsertPos);
  end;
  for LSlot := ATable.Count downto LInsertPos do
  begin
    ATable.TargetClouds[LSlot + 1] := ATable.TargetClouds[LSlot];
    ATable.MaxDepths[LSlot + 1] := ATable.MaxDepths[LSlot];
    AOpeners[LSlot + 1] := AOpeners[LSlot];
    AOpenerSelfNest[LSlot + 1] := AOpenerSelfNest[LSlot];
  end;
  ATable.TargetClouds[LInsertPos] := ATargetCloudId;
  ATable.MaxDepths[LInsertPos] := LCap;
  AOpeners[LInsertPos] := 0;
  AOpenerSelfNest[LInsertPos] := False;
  Inc(ATable.Count);
  LNewMarking := AMarking and UInt64(3);
  for LSlot := 1 to LInsertPos - 1 do
  begin
    SetPlaceTokens(LNewMarking, Byte(LSlot), LOldTokens[LSlot]);
  end;
  for LSlot := LInsertPos + 1 to ATable.Count do
  begin
    SetPlaceTokens(LNewMarking, Byte(LSlot), LOldTokens[LSlot - 1]);
  end;
  AMarking := LNewMarking;
  Result := LInsertPos;
end;

function ContainsCloudId(const AIds: TCloudIds; const ACloudId: Cardinal): Boolean;
var
  LIndex: Integer;
begin
  for LIndex := 0 to High(AIds) do
  begin
    if AIds[LIndex] = ACloudId then
    begin
      Exit(True);
    end;
  end;
  Result := False;
end;

procedure AddUniqueCloudId(var AIds: TCloudIds; const ACloudId: Cardinal);
begin
  if (ACloudId = 0) or ContainsCloudId(AIds, ACloudId) then
  begin
    Exit;
  end;
  SetLength(AIds, Length(AIds) + 1);
  AIds[High(AIds)] := ACloudId;
end;

constructor TPetriStopState.Create(const AMarking: UInt64;
  const ASourceIsland, ATargetIsland: Cardinal;
  const AChoiceValue: RawByteString; const ADepthOverflow: Boolean;
  const ASlots: TPetriSlotTable; const ASlotOpeners: TPetriOpenerClouds;
  const ASlotOpenerSelfNest: TPetriOpenerFlags;
  const ASeenRootClouds: TCloudIds; const AParent: IPetriStopState);
begin
  inherited Create;
  FMarking := AMarking;
  FSourceIsland := ASourceIsland;
  FTargetIsland := ATargetIsland;
  FChoiceValue := AChoiceValue;
  FDepthOverflow := ADepthOverflow;
  FSlots := ASlots;
  FSlotOpeners := ASlotOpeners;
  FSlotOpenerSelfNest := ASlotOpenerSelfNest;
  FSeenRootClouds := Copy(ASeenRootClouds);
  FParent := AParent;
end;

function TPetriStopState.Marking: UInt64;
begin
  Result := FMarking;
end;

function TPetriStopState.SourceIsland: Cardinal;
begin
  Result := FSourceIsland;
end;

function TPetriStopState.TargetIsland: Cardinal;
begin
  Result := FTargetIsland;
end;

function TPetriStopState.ChoiceValue: RawByteString;
begin
  Result := FChoiceValue;
end;

function TPetriStopState.DepthOverflow: Boolean;
begin
  Result := FDepthOverflow;
end;

function TPetriStopState.Slots: TPetriSlotTable;
begin
  Result := FSlots;
end;

function TPetriStopState.SlotOpeners: TPetriOpenerClouds;
begin
  Result := FSlotOpeners;
end;

function TPetriStopState.SlotOpenerSelfNest: TPetriOpenerFlags;
begin
  Result := FSlotOpenerSelfNest;
end;

function TPetriStopState.ParentState: IPetriStopState;
begin
  Result := FParent;
end;

function TPetriStopState.HasSeenRootCloud(const ACloudId: Cardinal): Boolean;
begin
  if ContainsCloudId(FSeenRootClouds, ACloudId) then
  begin
    Exit(True);
  end;
  if FParent <> nil then
  begin
    Exit(FParent.HasSeenRootCloud(ACloudId));
  end;
  Result := False;
end;

function TPetriStopState.HasAncestorState(
  const ASourceIsland, ATargetIsland: Cardinal;
  const AChoiceValue: RawByteString; const AMarking: UInt64): Boolean;
var
  LCursor: IPetriStopState;
begin
  LCursor := Self;
  while LCursor <> nil do
  begin
    if (LCursor.SourceIsland = ASourceIsland) and
      (LCursor.TargetIsland = ATargetIsland) and
      (LCursor.ChoiceValue = AChoiceValue) and
      (LCursor.Marking = AMarking) then
    begin
      Exit(True);
    end;
    LCursor := LCursor.ParentState;
  end;
  Result := False;
end;

function PetriStopProvider: IStopProvider;
begin
  Result := StopProviders.Instantiate(TPetriStopProvider.Family);
end;

function PetriStopProvider(const AOptions: TPetriStopOptions): IStopProvider;
begin
  Result := TPetriStopProviderClass(
    StopProviders.Require(TPetriStopProvider.Family)).Create(AOptions);
end;

constructor TPetriStopProvider.Create;
begin
  Create(DefaultPetriStopOptions);
end;

constructor TPetriStopProvider.Create(const AOptions: TPetriStopOptions);
begin
  inherited Create;
  CheckPetriOptions(AOptions);
  FOptions := AOptions;
end;

class function TPetriStopProvider.Family: String;
begin
  Result := 'petri';
end;

function TPetriStopProvider.ConfigurationKey: String;
var
  LBytes: TBytes;
  LDigest: AnsiString;
  LSettings: RawByteString;
begin
  LSettings := PetriSettings(FOptions);
  if LSettings = PetriSettings(DefaultPetriStopOptions) then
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

function TPetriStopProvider.NeedsTopology: Boolean;
begin
  Result := False;
end;

procedure TPetriStopProvider.Evaluate(const AStep: TStopStep;
  const AParent: IStopState; out AChild: IStopState; out AVote: TStopVote);
var
  LAcceptCloudCont: Int64;
  LAcceptCloudHard: Boolean;
  LAcceptCloudId: Cardinal;
  LAdvancingSeq: Boolean;
  LCanDischarge: Boolean;
  LCanInject: Boolean;
  LChoiceValue: RawByteString;
  LCloud: TStopCloudEvidence;
  LConsumedThisStep: TCloudIds;
  LCurrTokens: Byte;
  LDepthOverflow: Boolean;
  LIndex: Integer;
  LInjectedThisStep: TCloudIds;
  LJustDischarged: Boolean;
  LLivelock: Boolean;
  LMarking: UInt64;
  LMarkingBefore: UInt64;
  LMaxAccept: Int64;
  LMaxEmptyAccept: Int64;
  LNewRootClouds: TCloudIds;
  LOblig: TCloudObligation;
  LObligIdx: Integer;
  LPetriParent: IPetriStopState;
  LReading: TPetriReading;
  LSelfNest: Boolean;
  LSlot: Integer;
  LSlotOpenerSelfNest: TPetriOpenerFlags;
  LSlotOpeners: TPetriOpenerClouds;
  LSlots: TPetriSlotTable;
  LSourceIsland: Cardinal;
  LTargetIsland: Cardinal;
begin
  AVote := Default(TStopVote);
  LReading := Default(TPetriReading);
  LReading.Present := True;
  LNewRootClouds := nil;
  LInjectedThisStep := nil;
  LConsumedThisStep := nil;

  if Supports(AParent, IPetriStopState, LPetriParent) then
  begin
    { Clear any previous step's p_accept seal while advancing live prefixes. }
    LMarking := LPetriParent.Marking and (not UInt64(3));
    LDepthOverflow := LPetriParent.DepthOverflow;
    LSlots := LPetriParent.Slots;
    LSlotOpeners := LPetriParent.SlotOpeners;
    LSlotOpenerSelfNest := LPetriParent.SlotOpenerSelfNest;
  end
  else
  begin
    LPetriParent := nil;
    LMarking := 0;
    LDepthOverflow := False;
    LSlots := Default(TPetriSlotTable);
    LSlotOpeners := Default(TPetriOpenerClouds);
    LSlotOpenerSelfNest := Default(TPetriOpenerFlags);
  end;
  LMarkingBefore := LMarking;
  LReading.MarkingBefore := LMarkingBefore;

  { Chronological pass over ActiveClouds (ccHistory first, then ccPrompt and
    ccOutput ordered by ascending EndOffset). Step 0 processes prompt
    injections and prompt discharges in order; Step > 0 skips previously seen
    prompt/history clouds and only processes newly completed output clouds. }
  for LIndex := 0 to High(AStep.ActiveClouds) do
  begin
    LCloud := AStep.ActiveClouds[LIndex];

    { A. Discharge matching open slot if this cloud completed in-turn. }
    LCanDischarge := LCloud.Complete and (
      ((LPetriParent = nil) and
        (LCloud.Cause in [ccPrompt, ccOutput, ccTransition])) or
      ((LPetriParent <> nil) and
        (LCloud.Cause in [ccOutput, ccTransition]) and
        (not ContainsCloudId(LConsumedThisStep, LCloud.CloudId))));
    if LCanDischarge then
    begin
      LSlot := FindPetriSlot(LSlots, LCloud.CloudId);
      if (LSlot > 0) and (PlaceTokens(LMarking, Byte(LSlot)) > 0) then
      begin
        ConsumePetriToken(LMarking, Byte(LSlot));
        if PlaceTokens(LMarking, Byte(LSlot)) = 0 then
        begin
          LSlotOpeners[LSlot] := 0;
          LSlotOpenerSelfNest[LSlot] := False;
        end;
        if LPetriParent <> nil then
        begin
          AddUniqueCloudId(LConsumedThisStep, LCloud.CloudId);
        end;
      end;
    end;

    { B. Inject validated obligations (deduplicating overlapping openers on the
      same slot while allowing repeated self-nesting occurrences). }
    if Length(LCloud.Obligations) = 0 then
    begin
      Continue;
    end;
    LCanInject := False;
    if LCloud.Cause = ccHistory then
    begin
      LCanInject := ((LPetriParent = nil) or
        (not LPetriParent.HasSeenRootCloud(LCloud.CloudId))) and
        (not ContainsCloudId(LNewRootClouds, LCloud.CloudId));
    end
    else if LCloud.Cause = ccPrompt then
    begin
      if LPetriParent = nil then
      begin
        LCanInject := True;
      end
      else
      begin
        LCanInject := (not LPetriParent.HasSeenRootCloud(LCloud.CloudId)) and
          (not ContainsCloudId(LNewRootClouds, LCloud.CloudId));
      end;
    end
    else if LCloud.Complete then
    begin
      LCanInject := True;
    end;
    if not LCanInject then
    begin
      Continue;
    end;

    for LObligIdx := 0 to High(LCloud.Obligations) do
    begin
      LOblig := LCloud.Obligations[LObligIdx];
      if not ObligationIsActiveHard(LOblig, FOptions.RequireBroaderValidation,
        FOptions.MinSupport, FOptions.MinPrecisionMillionths) then
      begin
        Continue;
      end;
      LSelfNest := (LOblig.Flags and CObligFlagAllowSelfNest) <> 0;
      if (LCloud.Cause in [ccOutput, ccTransition]) and (not LSelfNest) and
        ContainsCloudId(LInjectedThisStep, LOblig.TargetCloudId) then
      begin
        Continue;
      end;
      LSlot := EnsureSlotSorted(LSlots, LMarking, LSlotOpeners,
        LSlotOpenerSelfNest, LOblig.TargetCloudId, LOblig.MaxDepth);
      if LSlot <= 0 then
      begin
        Continue;
      end;
      LCurrTokens := PlaceTokens(LMarking, Byte(LSlot));
      if LCurrTokens = 0 then
      begin
        InjectPetriToken(LMarking, Byte(LSlot), LOblig.MaxDepth,
          LDepthOverflow);
        LSlotOpeners[LSlot] := LCloud.CloudId;
        LSlotOpenerSelfNest[LSlot] := LSelfNest;
      end
      else if LSelfNest then
      begin
        if not LSlotOpenerSelfNest[LSlot] then
        begin
          { Adopt slot opener from an overlapping non-nesting prefix without
            stacking a duplicate token on the first occurrence. }
          LSlotOpeners[LSlot] := LCloud.CloudId;
          LSlotOpenerSelfNest[LSlot] := True;
        end
        else if LSlotOpeners[LSlot] = LCloud.CloudId then
        begin
          InjectPetriToken(LMarking, Byte(LSlot), LOblig.MaxDepth,
            LDepthOverflow);
        end;
      end;
      if LCloud.Cause in [ccHistory, ccPrompt] then
      begin
        AddUniqueCloudId(LNewRootClouds, LCloud.CloudId);
      end
      else
      begin
        AddUniqueCloudId(LInjectedThisStep, LOblig.TargetCloudId);
      end;
    end;
  end;

  { Also discharge from AStep.Signal.TargetCloudId if not already consumed. }
  if AStep.Signal.Matched and (AStep.Signal.TargetCloudId <> 0) and
    ((not AStep.Signal.IsSequence) or (AStep.Signal.NextStepPos = 0)) and
    (not ContainsCloudId(LConsumedThisStep, AStep.Signal.TargetCloudId)) then
  begin
    LSlot := FindPetriSlot(LSlots, AStep.Signal.TargetCloudId);
    if (LSlot > 0) and (PlaceTokens(LMarking, Byte(LSlot)) > 0) then
    begin
      ConsumePetriToken(LMarking, Byte(LSlot));
      if PlaceTokens(LMarking, Byte(LSlot)) = 0 then
      begin
        LSlotOpeners[LSlot] := 0;
        LSlotOpenerSelfNest[LSlot] := False;
      end;
      AddUniqueCloudId(LConsumedThisStep, AStep.Signal.TargetCloudId);
    end;
  end;

  LJustDischarged := HasOpenObligations(LMarkingBefore) and
    (not HasOpenObligations(LMarking));
  LSourceIsland := AStep.Choice.Source;
  LTargetIsland := AStep.Choice.Link.Target;
  LChoiceValue := AStep.Choice.Link.Value;
  LLivelock := False;
  LAdvancingSeq := AStep.Signal.Matched and AStep.Signal.IsSequence and
    (AStep.Signal.NextStepPos > 0);

  { Step 3: Emit Petri directive and T-invariant livelock classification. }
  if LDepthOverflow or LSlots.OverflowedSlots then
  begin
    LReading.Status := pmsDeadlockCap;
    AVote.Directive := sdVoidBudget;
    AVote.StopChance := 0.0;
    AVote.Confidence := 1.0;
  end
  else if HasOpenObligations(LMarking) then
  begin
    if AStep.CloudLimited then
    begin
      if Length(AStep.ActiveClouds) = 0 then
      begin
        LReading.Status := pmsDeadlockCap;
        AVote.Directive := sdVoidBudget;
        AVote.StopChance := 0.0;
        AVote.Confidence := 1.0;
        AVote.Observability := 0.0;
        AVote.HasObservability := True;
      end
      else
      begin
        LReading.Status := pmsLive;
        AVote.Directive := sdForbidStop;
        AVote.StopChance := 0.0;
        AVote.Confidence := 1.0;
      end;
    end
    else
    begin
      if FOptions.DetectLivelock and (LPetriParent <> nil) and
        (LTargetIsland <> 0) and (LChoiceValue <> '') and
        (not LAdvancingSeq) and
        LPetriParent.HasAncestorState(LSourceIsland, LTargetIsland,
          LChoiceValue, LMarking) then
      begin
        LLivelock := True;
        LReading.Status := pmsLivelock;
        AVote.LivelockDetected := True;
      end
      else
      begin
        LReading.Status := pmsLive;
      end;
      AVote.Directive := sdForbidStop;
      AVote.StopChance := 0.0;
      AVote.Confidence := 1.0;
    end;
  end
  else
  begin
    LMaxAccept := 0;
    LMaxEmptyAccept := 0;
    LAcceptCloudId := 0;
    LAcceptCloudCont := 0;
    LAcceptCloudHard := False;
    for LIndex := 0 to High(AStep.ActiveClouds) do
    begin
      LCloud := AStep.ActiveClouds[LIndex];
      if AStep.IsRootEmpty then
      begin
        if LCloud.EmptyAcceptSupport > LMaxEmptyAccept then
        begin
          LMaxEmptyAccept := LCloud.EmptyAcceptSupport;
          LAcceptCloudId := LCloud.CloudId;
          LAcceptCloudCont := Max(Int64(0), LCloud.CloudCont);
          LAcceptCloudHard := LCloud.HasVacuumLink and LCloud.VacuumHard;
        end;
      end
      else if LCloud.AcceptSupport > LMaxAccept then
      begin
        LMaxAccept := LCloud.AcceptSupport;
        LAcceptCloudId := LCloud.CloudId;
        LAcceptCloudCont := Max(Int64(0), LCloud.CloudCont);
        LAcceptCloudHard := LCloud.HasVacuumLink and LCloud.VacuumHard;
      end;
    end;

    if AStep.IsRootEmpty and (LMaxEmptyAccept > 0) then
    begin
      LMarking := LMarking or UInt64(1);
      LReading.Status := pmsAccepting;
      LReading.AcceptSupport := LMaxEmptyAccept;
      LReading.SourceCloudId := LAcceptCloudId;
      AVote.Directive := sdRequireStop;
      AVote.StopChance := 1.0;
      AVote.Confidence := 1.0;
    end
    else if (not AStep.IsRootEmpty) and (LMaxAccept > 0) then
    begin
      LMarking := LMarking or UInt64(1);
      LReading.Status := pmsAccepting;
      LReading.AcceptSupport := LMaxAccept;
      LReading.SourceCloudId := LAcceptCloudId;
      if (LMaxAccept >= FOptions.MinSupport) and
        (LAcceptCloudHard or (LJustDischarged and (LAcceptCloudCont = 0))) then
      begin
        AVote.Directive := sdRequireStop;
        AVote.StopChance := 1.0;
        AVote.Confidence := 1.0;
      end
      else
      begin
        AVote.Directive := sdSoft;
        AVote.StopChance := ClampUnit(Double(LMaxAccept) /
          Max(1.0, Double(LMaxAccept) + Double(LAcceptCloudCont)));
        AVote.Confidence := ClampUnit(Double(LMaxAccept) /
          Max(1.0e-12, Double(LMaxAccept) + FOptions.SoftPrior));
      end;
    end
    else
    begin
      { Zero open obligations and no accept firing -> clean neutral pass-through. }
      if AStep.Choice.Link.Support > 0 then
      begin
        LReading.Status := pmsLive;
      end
      else
      begin
        LReading.Status := pmsUnmarkedOod;
      end;
      AVote.Directive := sdSoft;
      AVote.StopChance := 0.0;
      AVote.Confidence := 0.0;
    end;
  end;

  LReading.MarkingAfter := LMarking;
  LReading.OpenObligations := TotalOpenTokens(LMarking, LSlots.Count);
  LReading.SlotCount := LSlots.Count;
  LReading.DepthOverflow := LDepthOverflow;
  LReading.SlotOverflow := LSlots.OverflowedSlots;
  LReading.LivelockDetected := LLivelock;
  LReading.Accepting := IsAcceptingMarking(LMarking);
  LReading.JustDischarged := LJustDischarged;
  AVote.Details := TPetriDetails.Create(LReading);
  AChild := TPetriStopState.Create(LMarking, LSourceIsland, LTargetIsland,
    LChoiceValue, LDepthOverflow, LSlots, LSlotOpeners, LSlotOpenerSelfNest,
    LNewRootClouds, LPetriParent);
end;

initialization
  StopProviders.RegisterProvider(TPetriStopProvider);

end.
