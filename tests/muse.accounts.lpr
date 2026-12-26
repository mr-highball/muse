(*
Copyright (c) 2026 mr-highball
SPDX-License-Identifier: LicenseRef-Muse-NC-1.0
Muse - noncommercial research and use with attribution.
Commercial use requires written permission. See LICENSE and NOTICE.md.
*)
program MuseAccounts;

{$mode delphi}
{$H+}

uses
  {$IFDEF UNIX}
  cthreads,
  {$ENDIF}
  Classes,
  Process,
  SysUtils,
  argo.hash,
  argo.store,
  muse.checks,
  muse.context,
  muse.generation,
  muse.lookup,
  muse.model,
  muse.service,
  muse.service.crypto,
  muse.service.http,
  muse.service.store,
  muse.training;

const
  CExpectedBytes267Sha256 =
    'c553c4786769b40f14efdd9b72e5d563b3f75f00cbb77932760077652740de4d';
  CExpectedRfc9106Argon2idHex =
    '0d640df58d78766c08c037a34a8b53c9d01ef0452d75b65eb52520e96b01e659';
  CExpectedGenuineV3Ref =
    'ctx-26ea826f95f727ff508914e8644540f82b7ee72793727108c3249fdf158c6ad7';

  { Authentic 513-byte Context v3 fixture (model='crossing', rev='v1'). }
  CGenuineV3Snapshot: array[0..512] of Byte = (
    $4D,$55,$53,$45,$43,$54,$58,$00,$03,$00,$00,$00,$44,$00,$00,$00,
    $63,$74,$78,$2D,$32,$36,$65,$61,$38,$32,$36,$66,$39,$35,$66,$37,
    $32,$37,$66,$66,$35,$30,$38,$39,$31,$34,$65,$38,$36,$34,$34,$35,
    $34,$30,$66,$38,$32,$62,$37,$65,$65,$37,$32,$37,$39,$33,$37,$32,
    $37,$31,$30,$38,$63,$33,$32,$34,$39,$66,$64,$66,$31,$35,$38,$63,
    $36,$61,$64,$37,$44,$00,$00,$00,$63,$74,$78,$2D,$36,$30,$66,$31,
    $61,$38,$63,$33,$31,$33,$39,$66,$35,$37,$35,$38,$63,$66,$66,$33,
    $35,$62,$38,$39,$31,$38,$63,$37,$65,$30,$36,$38,$61,$34,$32,$34,
    $36,$38,$37,$63,$65,$37,$62,$64,$33,$32,$38,$30,$39,$66,$37,$66,
    $64,$30,$33,$38,$36,$64,$66,$61,$62,$32,$38,$35,$08,$00,$00,$00,
    $63,$72,$6F,$73,$73,$69,$6E,$67,$02,$00,$00,$00,$76,$31,$04,$00,
    $00,$00,$01,$00,$00,$00,$00,$00,$00,$00,$00,$04,$00,$00,$00,$72,
    $61,$69,$6E,$08,$00,$00,$00,$63,$72,$6F,$73,$73,$69,$6E,$67,$02,
    $00,$00,$00,$76,$31,$00,$00,$00,$00,$00,$00,$01,$00,$00,$00,$00,
    $00,$00,$00,$01,$03,$00,$00,$00,$64,$72,$79,$08,$00,$00,$00,$63,
    $72,$6F,$73,$73,$69,$6E,$67,$02,$00,$00,$00,$76,$31,$01,$01,$01,
    $00,$00,$00,$02,$00,$00,$00,$00,$00,$00,$00,$00,$04,$00,$00,$00,
    $64,$61,$77,$6E,$08,$00,$00,$00,$63,$72,$6F,$73,$73,$69,$6E,$67,
    $02,$00,$00,$00,$76,$31,$00,$00,$00,$00,$00,$00,$02,$00,$00,$00,
    $00,$00,$00,$00,$01,$04,$00,$00,$00,$62,$6F,$61,$74,$08,$00,$00,
    $00,$63,$72,$6F,$73,$73,$69,$6E,$67,$02,$00,$00,$00,$76,$31,$01,
    $01,$01,$00,$00,$00,$08,$00,$00,$00,$63,$72,$6F,$73,$73,$69,$6E,
    $67,$02,$00,$00,$00,$76,$31,$01,$00,$00,$00,$FF,$FF,$FF,$FF,$04,
    $00,$00,$00,$64,$61,$77,$6E,$00,$00,$00,$00,$4C,$04,$00,$00,$4C,
    $04,$00,$00,$01,$00,$00,$00,$04,$00,$00,$00,$62,$6F,$61,$74,$04,
    $00,$00,$00,$62,$6F,$61,$74,$00,$00,$00,$00,$00,$00,$F0,$3F,$00,
    $00,$00,$00,$00,$00,$F0,$3F,$00,$04,$00,$00,$00,$62,$6F,$61,$74,
    $01,$00,$00,$00,$01,$00,$00,$00,$00,$00,$00,$00,$00,$01,$00,$00,
    $00,$00,$00,$00,$00,$02,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,
    $01,$00,$00,$00,$00,$00,$00,$00,$2A,$00,$00,$00,$10,$00,$00,$00,
    $00,$01,$00,$00,$40,$00,$00,$00,$00,$04,$00,$00,$40,$00,$00,$00,
    $00,$10,$00,$00,$03,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,
    $00
  );

type
  TUnavailableIslandWrapper = class(TMuseReader)
  private
    FBlockedId: Cardinal;
    FInner: TArgoStore;
  public
    constructor Create(const AInner: TArgoStore; const ABlockedId: Cardinal);
    destructor Destroy; override;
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
  end;

  TMidTurnFaultProvider = class(TInterfacedObject, IMuseServiceReaderProvider)
  private
    FAllUnavailable: Boolean;
    FBlockedSpan: RawByteString;
    FTargetModelId: String;
  public
    constructor Create(const ATargetModelId: String;
      const ABlockedSpan: RawByteString; const AAllUnavailable: Boolean);
    function OpenReader(const AModelId, ARevisionId, AArgoRoot: String;
      out AReader: TMuseReader; out AError: String): TReadStatus;
  end;

constructor TUnavailableIslandWrapper.Create(const AInner: TArgoStore;
  const ABlockedId: Cardinal);
begin
  inherited Create;
  FInner := AInner;
  FBlockedId := ABlockedId;
end;

destructor TUnavailableIslandWrapper.Destroy;
begin
  FInner.Free;
  inherited Destroy;
end;

function TUnavailableIslandWrapper.ModelId: String;
begin
  Result := FInner.ModelId;
end;

function TUnavailableIslandWrapper.Revision: String;
begin
  Result := FInner.Revision;
end;

function TUnavailableIslandWrapper.MaxSpan: Integer;
begin
  Result := FInner.MaxSpan;
end;

function TUnavailableIslandWrapper.FindSpan(const ASpan: RawByteString;
  out AId: Cardinal): TReadStatus;
begin
  Result := FInner.FindSpan(ASpan, AId);
end;

function TUnavailableIslandWrapper.ReadIsland(const AId: Cardinal;
  out AIsland: TMuseIsland): TReadStatus;
begin
  if (FBlockedId <> 0) and (AId = FBlockedId) then
  begin
    AIsland := Default(TMuseIsland);
    Exit(rsUnavailable);
  end;
  Result := FInner.ReadIsland(AId, AIsland);
end;

function TUnavailableIslandWrapper.HasClouds: Boolean;
begin
  Result := FInner.HasClouds;
end;

function TUnavailableIslandWrapper.CloudCount: Cardinal;
begin
  Result := FInner.CloudCount;
end;

function TUnavailableIslandWrapper.FindCloudsBySpan(const ASpan: RawByteString;
  out ACloudIds: TCloudIds): TReadStatus;
begin
  Result := FInner.FindCloudsBySpan(ASpan, ACloudIds);
end;

function TUnavailableIslandWrapper.ReadCloud(const AId: Cardinal;
  out ACloud: TMuseCloud): TReadStatus;
begin
  Result := FInner.ReadCloud(AId, ACloud);
end;

function TUnavailableIslandWrapper.ListCloudIds(
  out AIds: TCloudIds): TReadStatus;
begin
  Result := FInner.ListCloudIds(AIds);
end;

constructor TMidTurnFaultProvider.Create(const ATargetModelId: String;
  const ABlockedSpan: RawByteString; const AAllUnavailable: Boolean);
begin
  inherited Create;
  FTargetModelId := ATargetModelId;
  FBlockedSpan := ABlockedSpan;
  FAllUnavailable := AAllUnavailable;
end;

function TMidTurnFaultProvider.OpenReader(const AModelId, ARevisionId,
  AArgoRoot: String; out AReader: TMuseReader;
  out AError: String): TReadStatus;
var
  LBlockedId: Cardinal;
  LStore: TArgoStore;
begin
  AReader := nil;
  AError := '';
  if FAllUnavailable and (AModelId = FTargetModelId) then
  begin
    AError := 'Injected model unavailability';
    Exit(rsUnavailable);
  end;
  LStore := TArgoStore.Create(AArgoRoot, ARevisionId, 64);
  if LStore.OpenStatus <> rsReady then
  begin
    Result := LStore.OpenStatus;
    AError := LStore.LastError;
    LStore.Free;
    Exit;
  end;
  if (AModelId = FTargetModelId) and (FBlockedSpan <> '') then
  begin
    LBlockedId := 0;
    if LStore.FindSpan(FBlockedSpan, LBlockedId) = rsReady then
    begin
      AReader := TUnavailableIslandWrapper.Create(LStore, LBlockedId);
      Exit(rsReady);
    end;
  end;
  AReader := LStore;
  Result := rsReady;
end;

function ServiceTestPort(const AOffset: Integer): Word;
begin
  Result := Word(45000 + (GetProcessID mod 1500) * 10 + AOffset);
end;

function SameByteArrays(const ALeft, ARight: TBytes): Boolean;
begin
  if Length(ALeft) <> Length(ARight) then
  begin
    Exit(False);
  end;
  if Length(ALeft) = 0 then
  begin
    Exit(True);
  end;
  Result := CompareMem(@ALeft[0], @ARight[0], Length(ALeft));
end;

function BuildBytes267Fixture: TBytes;
const
  CTail: array[0..10] of Byte = (
    $00, $00, $C0, $AF, $ED, $A0, $80, $F5, $FF, $00, $00
  );
var
  LIndex: Integer;
begin
  Result := nil;
  SetLength(Result, 256 + Length(CTail));
  for LIndex := 0 to 255 do
  begin
    Result[LIndex] := Byte(LIndex);
  end;
  for LIndex := 0 to High(CTail) do
  begin
    Result[256 + LIndex] := CTail[LIndex];
  end;
  Check(ArgoSha256(Result) = CExpectedBytes267Sha256,
    '267-byte fixture digest mismatch');
end;

function GenuineV3Bytes: TBytes;
begin
  Result := nil;
  SetLength(Result, Length(CGenuineV3Snapshot));
  Move(CGenuineV3Snapshot[0], Result[0], Length(CGenuineV3Snapshot));
end;

procedure PutU32(var AData: TBytes; const AOffset: Integer;
  const AValue: Cardinal);
begin
  AData[AOffset] := Byte(AValue and $FF);
  AData[AOffset + 1] := Byte((AValue shr 8) and $FF);
  AData[AOffset + 2] := Byte((AValue shr 16) and $FF);
  AData[AOffset + 3] := Byte((AValue shr 24) and $FF);
end;

function BuildGenuineV4Bytes(out AV4Ref: String): TBytes;
var
  LDecoded: TContextSnapshot;
  LError: String;
  LV4NoRef: TBytes;
  LV5: TContextSnapshot;
  LV5Bytes: TBytes;
begin
  Check(DecodeContextSnapshot(GenuineV3Bytes, LDecoded, LError),
    'Could not decode embedded v3 snapshot: ' + LError);
  LV5 := CopyContextSnapshot(LDecoded);
  LV5.Version := ContextSnapshotVersion;
  LV5.Reference := '';
  LV5.Options.CloudLookup := DefaultCloudLookupLimits;
  LV5Bytes := EncodeContextSnapshot(LV5);
  { Strip the trailing 1-byte v5 UseScoring flag and tag version=4. }
  LV4NoRef := Copy(LV5Bytes, 0, Length(LV5Bytes) - 1);
  PutU32(LV4NoRef, 8, 4);
  AV4Ref := 'ctx-' + ArgoSha256(LV4NoRef);
  LV5.Reference := AV4Ref;
  LV5Bytes := EncodeContextSnapshot(LV5);
  Result := Copy(LV5Bytes, 0, Length(LV5Bytes) - 1);
  PutU32(Result, 8, 4);
  Check(Length(Result) = 565,
    'Expected authentic v4 snapshot size 565 B, got ' +
    IntToStr(Length(Result)));
  Check(DecodeContextSnapshot(Result, LDecoded, LError) and
    (LDecoded.Version = 4) and (LDecoded.Reference = AV4Ref),
    'Constructed v4 snapshot failed validation: ' + LError);
end;

function LoadFileBytes(const APath: String): TBytes;
var
  LStream: TFileStream;
begin
  Result := nil;
  LStream := TFileStream.Create(APath, fmOpenRead or fmShareDenyWrite);
  try
    SetLength(Result, Integer(LStream.Size));
    if Length(Result) > 0 then
    begin
      LStream.ReadBuffer(Result[0], Length(Result));
    end;
  finally
    LStream.Free;
  end;
end;

procedure WriteDefaultRevisionMarker(const AManagerRoot, ARevisionId: String);
var
  LLifeDir: String;
  LLines: TStringList;
begin
  LLifeDir := IncludeTrailingPathDelimiter(AManagerRoot) + 'lifecycle';
  ForceDirectories(LLifeDir);
  LLines := TStringList.Create;
  try
    LLines.Add(ARevisionId);
    LLines.SaveToFile(IncludeTrailingPathDelimiter(LLifeDir) + 'default');
  finally
    LLines.Free;
  end;
end;

procedure CheckReplyGraphExactParity(const AExpected, AActual: TReplyGraph;
  const ALabel: String);
var
  LIndex: Integer;
  LSub: Integer;
begin
  Check(AExpected.ModelId = AActual.ModelId, ALabel + ' model mismatch');
  Check(AExpected.Revision = AActual.Revision, ALabel + ' revision mismatch');
  Check(AExpected.Output = AActual.Output, ALabel + ' output mismatch');
  Check(AExpected.Reason = AActual.Reason, ALabel + ' reason mismatch');
  Check(AExpected.HasCandidate = AActual.HasCandidate,
    ALabel + ' candidate mismatch');
  Check(AExpected.Uncertainty = AActual.Uncertainty,
    ALabel + ' uncertainty mismatch');
  Check((AExpected.Rounds = AActual.Rounds) and
    (AExpected.Reopened = AActual.Reopened) and
    (AExpected.Reads = AActual.Reads) and
    (AExpected.Unresolved = AActual.Unresolved),
    ALabel + ' counters mismatch');
  Check((AExpected.Diagnostics.SearchLimited =
    AActual.Diagnostics.SearchLimited) and
    (AExpected.Diagnostics.LookupLimited =
    AActual.Diagnostics.LookupLimited) and
    (AExpected.Diagnostics.LookupUnavailable =
    AActual.Diagnostics.LookupUnavailable) and
    (AExpected.Diagnostics.ReadStatus = AActual.Diagnostics.ReadStatus) and
    (AExpected.Diagnostics.Budget = AActual.Diagnostics.Budget),
    ALabel + ' diagnostics mismatch');
  Check((AExpected.CloudReads = AActual.CloudReads) and
    (AExpected.CloudLimited = AActual.CloudLimited) and
    (Length(AExpected.ActiveClouds) = Length(AActual.ActiveClouds)),
    ALabel + ' cloud summary mismatch');
  for LIndex := 0 to High(AExpected.ActiveClouds) do
  begin
    Check(AExpected.ActiveClouds[LIndex] = AActual.ActiveClouds[LIndex],
      ALabel + ' active cloud mismatch');
  end;
  Check(Length(AExpected.Nodes) = Length(AActual.Nodes),
    ALabel + ' node count mismatch');
  for LIndex := 0 to High(AExpected.Nodes) do
  begin
    Check((AExpected.Nodes[LIndex].Parent = AActual.Nodes[LIndex].Parent) and
      (AExpected.Nodes[LIndex].Cue = AActual.Nodes[LIndex].Cue) and
      (AExpected.Nodes[LIndex].Given = AActual.Nodes[LIndex].Given) and
      (AExpected.Nodes[LIndex].Source = AActual.Nodes[LIndex].Source) and
      (AExpected.Nodes[LIndex].Target = AActual.Nodes[LIndex].Target) and
      (AExpected.Nodes[LIndex].Value = AActual.Nodes[LIndex].Value) and
      (AExpected.Nodes[LIndex].Strength = AActual.Nodes[LIndex].Strength) and
      (AExpected.Nodes[LIndex].StopChance = AActual.Nodes[LIndex].StopChance) and
      (AExpected.Nodes[LIndex].Open = AActual.Nodes[LIndex].Open) and
      (AExpected.Nodes[LIndex].CloudId = AActual.Nodes[LIndex].CloudId) and
      (AExpected.Nodes[LIndex].PriorCloudId =
      AActual.Nodes[LIndex].PriorCloudId),
      ALabel + ' node fields mismatch');
    Check(Length(AExpected.Nodes[LIndex].Domain) =
      Length(AActual.Nodes[LIndex].Domain),
      ALabel + ' node domain length mismatch');
    for LSub := 0 to High(AExpected.Nodes[LIndex].Domain) do
    begin
      Check(AExpected.Nodes[LIndex].Domain[LSub] =
        AActual.Nodes[LIndex].Domain[LSub],
        ALabel + ' node domain mismatch');
    end;
    Check(Length(AExpected.Nodes[LIndex].CloudDependencies) =
      Length(AActual.Nodes[LIndex].CloudDependencies),
      ALabel + ' node cloud dependency length mismatch');
    for LSub := 0 to High(AExpected.Nodes[LIndex].CloudDependencies) do
    begin
      Check(AExpected.Nodes[LIndex].CloudDependencies[LSub] =
        AActual.Nodes[LIndex].CloudDependencies[LSub],
        ALabel + ' node cloud dependency mismatch');
    end;
  end;
end;

procedure CheckArgon2idRfc9106;
var
  LAd: TBytes;
  LEncoded1: String;
  LEncoded2: String;
  LError: String;
  LHasher: IMusePasswordHasher;
  LOut: TBytes;
  LPass: TBytes;
  LSalt: TBytes;
  LSecret: TBytes;
begin
  SetLength(LPass, 32);
  FillChar(LPass[0], Length(LPass), $01);
  SetLength(LSalt, 16);
  FillChar(LSalt[0], Length(LSalt), $02);
  SetLength(LSecret, 8);
  FillChar(LSecret[0], Length(LSecret), $03);
  SetLength(LAd, 12);
  FillChar(LAd[0], Length(LAd), $04);
  Check(MuseArgon2idHash(LPass, LSalt, LSecret, LAd, 4, 32, 32, 3, LOut,
    LError), 'RFC 9106 Argon2id vector failed: ' + LError);
  Check(BytesToHexLower(LOut) = CExpectedRfc9106Argon2idHex,
    'RFC 9106 Section 5.3 Argon2id digest mismatch: ' +
    BytesToHexLower(LOut));

  { Verify OWASP default parameters (m=19456, t=2, p=1) and random salt. }
  LHasher := TArgon2idPasswordHasher.Create;
  Check(LHasher.HashPassword('Muse#Default!2026', LEncoded1, LError),
    'Default Argon2id hash failed: ' + LError);
  Check(LHasher.HashPassword('Muse#Default!2026', LEncoded2, LError),
    'Second default Argon2id hash failed: ' + LError);
  Check(Pos('$argon2id$v=19$m=19456,t=2,p=1$', LEncoded1) = 1,
    'Unexpected Argon2id PHC header: ' + LEncoded1);
  Check(LEncoded1 <> LEncoded2, 'Argon2id reused salt across hashes');
  Check(LHasher.VerifyPassword('Muse#Default!2026', LEncoded1),
    'Default Argon2id rejected valid password');
  Check(not LHasher.VerifyPassword('Muse#Wrong!2026', LEncoded1),
    'Default Argon2id accepted wrong password');
  WriteLn('argon2id-rfc9106=PASS owasp-default=PASS');
end;

procedure AddIslandLink(var AIsland: TMuseIsland; const ATarget: Cardinal;
  const ACue, AGiven, AValue: RawByteString;
  const ASupport, AConflict, AStops: Int64);
var
  LPos: Integer;
begin
  LPos := Length(AIsland.Links);
  SetLength(AIsland.Links, LPos + 1);
  AIsland.Links[LPos].Target := ATarget;
  AIsland.Links[LPos].Cue := ACue;
  AIsland.Links[LPos].Given := AGiven;
  AIsland.Links[LPos].Value := AValue;
  AIsland.Links[LPos].Support := ASupport;
  AIsland.Links[LPos].Conflict := AConflict;
  AIsland.Links[LPos].Stops := AStops;
end;

procedure BuildV2AlphaModel(const AManagerRoot, AArgoRoot: String;
  const ABytes267: RawByteString);
var
  LError: String;
  LIslands: TMuseIslands;
  LReader: TArgoStore;
  LTailCue: RawByteString;
begin
  LTailCue := #$F5#$FF#$00#$00;
  SetLength(LIslands, 13);

  { 1: base -> Z }
  LIslands[0].Id := 1;
  LIslands[0].Spans := ['base'];
  AddIslandLink(LIslands[0], 2, 'base', '', 'Z', 10, 0, 10);

  { 2: Z }
  LIslands[1].Id := 2;
  LIslands[1].Spans := ['Z'];

  { 3: dawn -> X }
  LIslands[2].Id := 3;
  LIslands[2].Spans := ['dawn'];
  AddIslandLink(LIslands[2], 4, 'dawn', '', 'X', 10, 0, 10);

  { 4: X }
  LIslands[3].Id := 4;
  LIslands[3].Spans := ['X'];

  { 5: train -> Y }
  LIslands[4].Id := 5;
  LIslands[4].Spans := ['train'];
  AddIslandLink(LIslands[4], 6, 'train', '', 'Y', 10, 0, 10);

  { 6: Y }
  LIslands[5].Id := 6;
  LIslands[5].Spans := ['Y'];

  { 7: P conditioned on X -> #0, conditioned on Y -> #255 }
  LIslands[6].Id := 7;
  LIslands[6].Spans := ['P'];
  AddIslandLink(LIslands[6], 8, 'P', '', #0, 1, 1, 1);
  AddIslandLink(LIslands[6], 9, 'P', '', #255, 1, 1, 1);
  AddIslandLink(LIslands[6], 8, 'P', 'X', #0, 10, 0, 10);
  AddIslandLink(LIslands[6], 9, 'P', 'Y', #255, 10, 0, 10);

  { 8: #0, 9: #255 }
  LIslands[7].Id := 8;
  LIslands[7].Spans := [#0];
  LIslands[8].Id := 9;
  LIslands[8].Spans := [#255];

  { 10: tail of 267-byte fixture -> full 267-byte fixture, plus empty cue }
  LIslands[9].Id := 10;
  LIslands[9].Spans := [LTailCue, 'empty'];
  AddIslandLink(LIslands[9], 11, LTailCue, '', ABytes267, 10, 0, 10);
  AddIslandLink(LIslands[9], 10, 'empty', '', '', 10, 0, 10);

  { 11: full 267-byte fixture owner }
  LIslands[10].Id := 11;
  LIslands[10].Spans := [ABytes267];

  { 12 -> 13 -> 14: 2-step chain for mid-turn unavailable storage test }
  LIslands[11].Id := 12;
  LIslands[11].Spans := ['stepA'];
  AddIslandLink(LIslands[11], 13, 'stepA', '', 'stepB', 10, 0, 0);

  LIslands[12].Id := 13;
  LIslands[12].Spans := ['stepB'];
  AddIslandLink(LIslands[12], 14, 'stepB', '', 'stepQ', 10, 0, 10);

  SetLength(LIslands, 14);
  LIslands[13].Id := 14;
  LIslands[13].Spans := ['stepQ'];

  Check(TArgoWriter.WriteModel(AArgoRoot, 'v2-alpha', 'rev1', LIslands,
    LError), 'WriteModel v2-alpha/rev1 failed: ' + LError);

  { Second revision rev2 shifts island IDs and changes base -> Z2. }
  LIslands[0].Links[0].Value := 'Z2';
  LIslands[1].Spans := ['Z2'];
  Check(TArgoWriter.WriteModel(AArgoRoot, 'v2-alpha', 'rev2', LIslands,
    LError), 'WriteModel v2-alpha/rev2 failed: ' + LError);

  { Share the native one-round stopping fixture with the service check. }
  LIslands := Train(['AZ', 'AX1', 'AX1', 'AX1', 'AY2', 'AY2', 'AY2', 'AY2', 'AY2'], 1, 4);
  Check(TArgoWriter.WriteModel(AArgoRoot, 'v2-alpha', 'round-limit', LIslands,
    LError), 'Could not stage round-limit revision');

  WriteDefaultRevisionMarker(AManagerRoot, 'rev1');
  LReader := TArgoStore.Create(AArgoRoot, 'rev1', 16);
  try
    Check((LReader.OpenStatus = rsReady) and (LReader.FormatVersion = 2) and
      (LReader.FullValidation(LError) = rsReady),
      'v2-alpha/rev1 failed Argo v2 validation: ' + LError);
  finally
    LReader.Free;
  end;
end;

procedure BuildV3CloudModel(const AManagerRoot, AArgoRoot: String);
var
  LError: String;
  LModel: TMuseModel;
  LReader: TArgoStore;
begin
  LModel := Default(TMuseModel);
  { Island 1 ('A') -> Island 2 ('B') -> Island 4 ('D') }
  SetLength(LModel.Islands, 3);
  LModel.Islands[0].Id := 1;
  LModel.Islands[0].Spans := ['A'];
  AddIslandLink(LModel.Islands[0], 2, 'A', '', 'B', 10, 0, 0);

  LModel.Islands[1].Id := 2;
  LModel.Islands[1].Spans := ['B'];
  AddIslandLink(LModel.Islands[1], 3, 'B', '', 'D', 10, 0, 10);

  LModel.Islands[2].Id := 3;
  LModel.Islands[2].Spans := ['D'];

  { Three-cloud hard chain C1 ('A') -> C2 ('B') -> C3 ('D'): completes 'BD'
    at MaxActiveStates=16 and hits hard exhaustion at MaxActiveStates=1. }
  SetLength(LModel.Clouds, 3);
  LModel.Clouds[0].Id := 1;
  LModel.Clouds[0].Level := 1;
  LModel.Clouds[0].Kind := ckSequence;
  LModel.Clouds[0].Sequence := 'A';
  LModel.Clouds[0].Support := 10;
  LModel.Clouds[0].DescriptionGain := 4;
  SetLength(LModel.Clouds[0].Members, 1);
  LModel.Clouds[0].Members[0].Span := 'A';
  LModel.Clouds[0].Members[0].IslandId := 1;
  LModel.Clouds[0].Members[0].Ordinal := 0;
  LModel.Clouds[0].Members[0].Support := 10;
  LModel.Clouds[0].Members[0].Trials := 10;
  LModel.Clouds[0].Members[0].Weight := 100;
  SetLength(LModel.Clouds[0].Links, 1);
  LModel.Clouds[0].Links[0].TargetCloud := 2;
  LModel.Clouds[0].Links[0].TargetIsland := 2;
  LModel.Clouds[0].Links[0].TargetSpan := 'B';
  LModel.Clouds[0].Links[0].Scope := clsPrompt;
  LModel.Clouds[0].Links[0].Support := 10;
  LModel.Clouds[0].Links[0].Trials := 10;
  LModel.Clouds[0].Links[0].Weight := 900000;
  LModel.Clouds[0].Links[0].Hard := True;

  LModel.Clouds[1].Id := 2;
  LModel.Clouds[1].Level := 1;
  LModel.Clouds[1].Kind := ckSequence;
  LModel.Clouds[1].Sequence := 'B';
  LModel.Clouds[1].Support := 10;
  LModel.Clouds[1].DescriptionGain := 4;
  SetLength(LModel.Clouds[1].Members, 1);
  LModel.Clouds[1].Members[0].Span := 'B';
  LModel.Clouds[1].Members[0].IslandId := 2;
  LModel.Clouds[1].Members[0].Ordinal := 0;
  LModel.Clouds[1].Members[0].Support := 10;
  LModel.Clouds[1].Members[0].Trials := 10;
  LModel.Clouds[1].Members[0].Weight := 100;
  SetLength(LModel.Clouds[1].Links, 1);
  LModel.Clouds[1].Links[0].TargetCloud := 3;
  LModel.Clouds[1].Links[0].TargetIsland := 3;
  LModel.Clouds[1].Links[0].TargetSpan := 'D';
  LModel.Clouds[1].Links[0].Scope := clsPrompt;
  LModel.Clouds[1].Links[0].Support := 10;
  LModel.Clouds[1].Links[0].Trials := 10;
  LModel.Clouds[1].Links[0].Weight := 900000;
  LModel.Clouds[1].Links[0].Hard := True;

  LModel.Clouds[2].Id := 3;
  LModel.Clouds[2].Level := 1;
  LModel.Clouds[2].Kind := ckSequence;
  LModel.Clouds[2].Sequence := 'D';
  LModel.Clouds[2].Support := 10;
  LModel.Clouds[2].DescriptionGain := 4;
  SetLength(LModel.Clouds[2].Members, 1);
  LModel.Clouds[2].Members[0].Span := 'D';
  LModel.Clouds[2].Members[0].IslandId := 3;
  LModel.Clouds[2].Members[0].Ordinal := 0;
  LModel.Clouds[2].Members[0].Support := 10;
  LModel.Clouds[2].Members[0].Trials := 10;
  LModel.Clouds[2].Members[0].Weight := 100;

  Check(TArgoWriter.WriteModel(AArgoRoot, 'v3-cloud', 'rev1', LModel, LError),
    'WriteModel v3-cloud/rev1 failed: ' + LError);
  WriteDefaultRevisionMarker(AManagerRoot, 'rev1');
  LReader := TArgoStore.Create(AArgoRoot, 'rev1', 16);
  try
    Check((LReader.OpenStatus = rsReady) and (LReader.FormatVersion = 3) and
      LReader.HasClouds and (LReader.FullValidation(LError) = rsReady),
      'v3-cloud/rev1 failed Argo v3 validation: ' + LError);
  finally
    LReader.Free;
  end;
end;

procedure BuildCrossingModel(const AManagerRoot, AArgoRoot: String);
var
  LError: String;
  LIslands: TMuseIslands;
  LReader: TArgoStore;
begin
  { Matches the authentic 513-byte v3 checkpoint model='crossing', rev='v1'. }
  SetLength(LIslands, 9);

  LIslands[0].Id := 1000 + Ord('d');
  LIslands[0].Spans := ['dawn'];
  AddIslandLink(LIslands[0], 1000 + Ord('b'), 'dawn', '', 'boat', 10, 0, 10);

  LIslands[1].Id := 1000 + Ord('r');
  LIslands[1].Spans := ['rain'];
  AddIslandLink(LIslands[1], 1200, 'rain', '', 'dry', 10, 0, 10);

  LIslands[2].Id := 1000 + Ord('b');
  LIslands[2].Spans := ['boat'];
  AddIslandLink(LIslands[2], 1201, 'boat', '', 'wake', 10, 0, 10);

  LIslands[3].Id := 1000 + Ord('t');
  LIslands[3].Spans := ['train'];
  AddIslandLink(LIslands[3], 1202, 'train', '', 'rail', 10, 0, 10);

  LIslands[4].Id := 1000 + Ord('n');
  LIslands[4].Spans := ['next'];
  AddIslandLink(LIslands[4], 1203, 'next', '', 'port', 1, 1, 1);
  AddIslandLink(LIslands[4], 1204, 'next', '', 'yard', 1, 1, 1);
  AddIslandLink(LIslands[4], 1203, 'next', 'dawn', 'port', 10, 0, 10);
  AddIslandLink(LIslands[4], 1204, 'next', 'train', 'yard', 10, 0, 10);
  AddIslandLink(LIslands[4], 1203, 'next', 'boat', 'port', 10, 0, 10);

  LIslands[5].Id := 1200;
  LIslands[5].Spans := ['dry'];
  LIslands[6].Id := 1201;
  LIslands[6].Spans := ['wake'];
  LIslands[7].Id := 1202;
  LIslands[7].Spans := ['rail'];
  LIslands[8].Id := 1203;
  LIslands[8].Spans := ['port'];
  SetLength(LIslands, 10);
  LIslands[9].Id := 1204;
  LIslands[9].Spans := ['yard'];

  Check(TArgoWriter.WriteModel(AArgoRoot, 'crossing', 'v1', LIslands, LError),
    'WriteModel crossing/v1 failed: ' + LError);
  WriteDefaultRevisionMarker(AManagerRoot, 'v1');
  LReader := TArgoStore.Create(AArgoRoot, 'v1', 16);
  try
    Check((LReader.OpenStatus = rsReady) and
      (LReader.FullValidation(LError) = rsReady),
      'crossing/v1 failed validation: ' + LError);
  finally
    LReader.Free;
  end;
end;

function StartDaemonProcess(const ADaemonPath, AServiceRoot: String;
  const APort: Word): TProcess;
var
  LClient: TMuseServiceHttpClient;
  LDeadline: QWord;
  LError: String;
  LProtocol: Integer;
begin
  Result := TProcess.Create(nil);
  Result.Executable := ADaemonPath;
  Result.Parameters.Add('--root');
  Result.Parameters.Add(AServiceRoot);
  Result.Parameters.Add('--port');
  Result.Parameters.Add(IntToStr(APort));
  Result.Parameters.Add('--argon2-memory-kib');
  Result.Parameters.Add('64');
  Result.Parameters.Add('--argon2-iterations');
  Result.Parameters.Add('2');
  Result.Parameters.Add('--argon2-parallelism');
  Result.Parameters.Add('1');
  Result.Options := [poNoConsole];
  try
    Result.Execute;
    LClient := TMuseServiceHttpClient.Create(
      'http://127.0.0.1:' + IntToStr(APort));
    try
      LClient.ConnectTimeout := 300;
      LClient.IOTimeout := 1500;
      LDeadline := GetTickCount64 + 10000;
      LError := '';
      repeat
        Check(Result.Running, 'muse.serviced exited during startup');
        if LClient.Health(LProtocol, LError) and
            (LProtocol = MuseServiceProtocolVersion) then
        begin
          Exit;
        end;
        Sleep(20);
      until GetTickCount64 >= LDeadline;
      raise Exception.Create('muse.serviced did not become ready: ' + LError);
    finally
      LClient.Free;
    end;
  except
    if Result.Running then
    begin
      Result.Terminate(1);
      Result.WaitOnExit;
    end;
    Result.Free;
    raise;
  end;
end;

procedure CheckDamagedPack(const AClient: TMuseServiceHttpClient;
  const AToken, AArgoRoot: String; const AParent: TServiceGenerateResponse);
var
  LBody: String;
  LBranch: TServiceBranchInfo;
  LCode: Integer;
  LError: String;
  LFile: TFileStream;
  LOriginal: TBytes;
  LPath: String;
  LReference: TArgoArtifactReference;
  LReferences: TArgoArtifactReferences;
  LRequest: TServiceGenerateRequest;
  LResponse: TServiceGenerateResponse;
  LTurns: TServiceTurnInfos;
begin
  Check(TArgoWriter.ListRevisionObjects(AArgoRoot, 'rev1', LReferences,
    LError) = rsReady, 'Could not list the test revision');
  LPath := '';
  for LReference in LReferences do
  begin
    if LReference.Kind = aokIsland then
    begin
      LPath := IncludeTrailingPathDelimiter(AArgoRoot) + 'objects' + PathDelim +
        LReference.ObjectID + '.argo';
      Break;
    end;
  end;
  Check(LPath <> '', 'Missing island pack for the test revision');
  LOriginal := LoadFileBytes(LPath);
  Check(Length(LOriginal) > 0, 'Empty test pack');
  LRequest := Default(TServiceGenerateRequest);
  LRequest.BranchId := AParent.BranchId;
  LRequest.ParentTurnId := AParent.TurnId;
  LRequest.RequestId := 'damaged_retry';
  LRequest.ModelId := 'v2-alpha';
  LRequest.RevisionId := 'rev1';
  LRequest.PromptBytes := 'dawn';
  LRequest.DeclaredByteLength := 4;

  { Only the disposable fixture pack changes. Restore before retrying. }
  LFile := TFileStream.Create(LPath, fmOpenReadWrite or fmShareDenyWrite);
  try
    LFile.WriteByte(LOriginal[0] xor $80);
    Check(AClient.RawJsonRequest('POST', '/v1/generate', AToken,
      '{"branch_id":"' + AParent.BranchId + '","parent_turn_id":"' +
      AParent.TurnId + '","request_id":"damaged_retry","model_id":"v2-alpha",' +
      '"revision_id":"rev1","byte_length":4,"payload_base64":"ZGF3bg=="}',
      LCode, LBody, LError) and (LCode = 500) and (Pos('"damaged"', LBody) > 0),
      'Damaged pack did not return HTTP 500 with a damaged status');
    Check(AClient.GenerateTurn(AToken, LRequest, LResponse) = ssDamaged,
      'Client did not distinguish a damaged read from an outage');
    Check((not LResponse.Committed) and (not LResponse.HasCandidate) and
      (LResponse.TurnId = '') and (LResponse.ReplyBytes = '') and
      (LResponse.Diagnostic.Status = csDamaged) and
      (LResponse.Diagnostic.Generation.ReadStatus = rsDamaged) and
      (LResponse.ParentGraphRef = AParent.GraphRef),
      'Damaged read did not retain the original parent and diagnostics');
  finally
    try
      LFile.Position := 0;
      LFile.WriteBuffer(LOriginal[0], 1);
    finally
      LFile.Free;
    end;
  end;
  Check(SameByteArrays(LOriginal, LoadFileBytes(LPath)), 'Pack restoration failed');
  Check((AClient.GetBranch(AToken, AParent.BranchId, LBranch, LError) = ssOk) and
    (LBranch.TipTurnId = AParent.TurnId), 'Damaged read changed the branch tip');
  Check((AClient.ListBranchTurns(AToken, AParent.BranchId, LTurns, LError) = ssOk) and
    (Length(LTurns) = 1), 'Damaged read appended a turn');
  Check((AClient.GenerateTurn(AToken, LRequest, LResponse) = ssOk) and
    LResponse.Committed and (not LResponse.IdempotentReplay) and
    (LResponse.ParentGraphRef = AParent.GraphRef) and (LResponse.ReplyBytes = 'X'),
    'Retry on restored revision failed');
  WriteLn('damaged-pack-http500-retry=PASS');
end;

procedure RunSuite(const ARoot, ADaemonPath: String);
var
  LAccount: TServiceAccountInfo;
  LAccounts: TServiceAccountInfos;
  LAdminToken: String;
  LAliceBranch: TServiceBranchInfo;
  LAliceBranch2: TServiceBranchInfo;
  LAliceToken: String;
  LAliceTurns: TServiceTurnInfos;
  LArgoV2: String;
  LArgoV3: String;
  LArgoCross: String;
  LBlockedAuditDir: String;
  LBobBranch: TServiceBranchInfo;
  LBobSavedCount: Integer;
  LBobToken: String;
  LBobToken2: String;
  LBobTurns: TServiceTurnInfos;
  LBranch: TServiceBranchInfo;
  LBranches: TServiceBranchInfos;
  LBytes267: TBytes;
  LBytes267Raw: RawByteString;
  LClient: TMuseServiceHttpClient;
  LCloudOpts: TGenerationOptions;
  LCode: Integer;
  LDaemon: TProcess;
  LDaemonPort: Word;
  LDecoded: TContextSnapshot;
  LError: String;
  LExportBytes: TBytes;
  LExportRef: String;
  LExportVer: Integer;
  LGenReq: TServiceGenerateRequest;
  LGenResp: TServiceGenerateResponse;
  LGenResp2: TServiceGenerateResponse;
  LHasher: IMusePasswordHasher;
  LManifestAfter: TBytes;
  LManifestBefore: TBytes;
  LManifestPath: String;
  LMgrCross: String;
  LMgrV2: String;
  LMgrV3: String;
  LModels: TServiceModelInfos;
  LNativeDiag: TContextDiagnostic;
  LNativeGraph: TReplyGraph;
  LNativeParent: TContextSnapshot;
  LNativeChild: TContextSnapshot;
  LNativeStore: TArgoStore;
  LOpaqueBobErr: String;
  LOpaqueMissingErr: String;
  LOutcome: TArgoRecoveryOutcome;
  LPinBlocked: String;
  LPinPending: String;
  LPins: TArgoPinInfos;
  LPinFound: Boolean;
  LPort: Word;
  LRawBody: String;
  LResp: TServiceGenerateResponse;
  LServer: TMuseServiceHttpServer;
  LService: TMuseService;
  LServiceRoot: String;
  LStatus: TServiceStatus;
  LTurn: TServiceTurnInfo;
  LTurn1: TServiceGenerateResponse;
  LTurn2: TServiceGenerateResponse;
  LTurnAtomic1: TServiceGenerateResponse;
  LTurnAtomic2: TServiceGenerateResponse;
  LV3Child: TServiceGenerateResponse;
  LV3Turn: TServiceTurnInfo;
  LV4Bytes: TBytes;
  LV4Ref: String;
  LV4Turn: TServiceTurnInfo;
  LIndex: Integer;

  procedure RestartInProcessServer;
  begin
    LServer.Stop;
    LServer.Free;
    LServer := nil;
    LHasher := TArgon2idPasswordHasher.Create(64, 2, 1);
    LService := TMuseService.Create(LServiceRoot, LHasher, 64);
    LServer := TMuseServiceHttpServer.Create(LService, LPort, True);
    Check(LServer.Start(LError), 'Restart HTTP server failed: ' + LError);
  end;

begin
  CheckArgon2idRfc9106;

  ForceDirectories(ARoot);
  LServiceRoot := IncludeTrailingPathDelimiter(ARoot) + 'service-root';
  LMgrV2 := IncludeTrailingPathDelimiter(ARoot) + 'mgr-v2-alpha';
  LArgoV2 := IncludeTrailingPathDelimiter(LMgrV2) + 'argo';
  LMgrV3 := IncludeTrailingPathDelimiter(ARoot) + 'mgr-v3-cloud';
  LArgoV3 := IncludeTrailingPathDelimiter(LMgrV3) + 'argo';
  LMgrCross := IncludeTrailingPathDelimiter(ARoot) + 'mgr-crossing';
  LArgoCross := IncludeTrailingPathDelimiter(LMgrCross) + 'argo';

  LBytes267 := BuildBytes267Fixture;
  LBytes267Raw := BytesToRaw(LBytes267);
  BuildV2AlphaModel(LMgrV2, LArgoV2, LBytes267Raw);
  BuildV3CloudModel(LMgrV3, LArgoV3);
  BuildCrossingModel(LMgrCross, LArgoCross);

  LManifestPath := IncludeTrailingPathDelimiter(LArgoV2) + 'revisions' +
    PathDelim + 'rev1' + PathDelim + 'manifest.argo';
  LManifestBefore := LoadFileBytes(LManifestPath);

  LPort := ServiceTestPort(1);
  LHasher := TArgon2idPasswordHasher.Create(64, 2, 1);
  LService := TMuseService.Create(LServiceRoot, LHasher, 64);
  LServer := TMuseServiceHttpServer.Create(LService, LPort, True);
  LClient := TMuseServiceHttpClient.Create(LServer.BaseURL);
  try
    Check(LServer.Start(LError), 'HTTP server failed to start: ' + LError);

    { 1. One-time local admin bootstrap + two ordinary users (alice, bob). }
    Check(LClient.SignIn('admin', 'Admin#Pass!2026', LAdminToken, LAccount,
      LError) = ssUnauthorized, 'Sign-in succeeded before bootstrap');
    Check(LClient.ListModels('', LModels, LError) = ssUnauthorized,
      'Unauthenticated model list was accepted');

    Check(LClient.BootstrapAdmin('admin', 'Admin#Pass!2026', LAccount,
      LError) = ssOk, 'BootstrapAdmin failed: ' + LError);
    Check((LAccount.Username = 'admin') and (LAccount.Role = srAdmin) and
      LAccount.Enabled, 'Bootstrapped admin account metadata invalid');
    Check(LClient.BootstrapAdmin('admin2', 'Other#Pass!2026', LAccount,
      LError) = ssConflict, 'Second BootstrapAdmin was not rejected');

    Check(LClient.SignIn('admin', 'wrong-pass', LAdminToken, LAccount,
      LError) = ssUnauthorized, 'Wrong admin password was accepted');
    Check(LClient.SignIn('admin', 'Admin#Pass!2026', LAdminToken, LAccount,
      LError) = ssOk, 'Admin SignIn failed: ' + LError);
    Check(LAdminToken <> '', 'Admin token was empty');

    Check(LClient.CreateAccount(LAdminToken, 'alice', 'Alice#Pass!2026',
      srUser, LAccount, LError) = ssOk, 'Create alice failed: ' + LError);
    Check(LAccount.Role = srUser, 'Alice role mismatch');
    Check(LClient.CreateAccount(LAdminToken, 'bob', 'Bob#Pass!2026',
      srUser, LAccount, LError) = ssOk, 'Create bob failed: ' + LError);
    Check(LClient.SignIn('alice', 'Alice#Pass!2026', LAliceToken, LAccount,
      LError) = ssOk, 'Alice SignIn failed: ' + LError);
    Check(LClient.SignIn('bob', 'Bob#Pass!2026', LBobToken, LAccount,
      LError) = ssOk, 'Bob SignIn failed: ' + LError);

    { Ordinary users are denied every administrative endpoint. }
    Check(LClient.CreateAccount(LAliceToken, 'charlie', 'Char#Pass!2026',
      srUser, LAccount, LError) = ssForbidden,
      'Ordinary user created an account');
    Check(LClient.ListAccounts(LAliceToken, LAccounts, LError) = ssForbidden,
      'Ordinary user listed accounts');
    Check(LClient.ResetPassword(LAliceToken, 'bob', 'Hack#Pass!2026',
      LError) = ssForbidden, 'Ordinary user reset password');
    Check(LClient.SetAccountRole(LAliceToken, 'alice', srAdmin,
      LError) = ssForbidden, 'Ordinary user changed role');
    Check(LClient.SetAccountEnabled(LAliceToken, 'bob', False,
      LError) = ssForbidden, 'Ordinary user disabled account');
    Check(LClient.RegisterModel(LAliceToken, 'rogue', LMgrV2, LArgoV2,
      LError) = ssForbidden, 'Ordinary user registered model');
    Check(LClient.RecoverOrphanPin(LAliceToken, 'v3-cloud', 'pin_x',
      'nope', LOutcome, LError) = ssForbidden,
      'Ordinary user recovered orphan pin');

    { Register models with separate manager roots; verify no path/hash leaks. }
    Check(LClient.RegisterModel(LAdminToken, 'v2-alpha', LMgrV2, LArgoV2,
      LError) = ssOk, 'Register v2-alpha failed: ' + LError);
    Check(LClient.RegisterModel(LAdminToken, 'v3-cloud', LMgrV3, LArgoV3,
      LError) = ssOk, 'Register v3-cloud failed: ' + LError);
    Check(LClient.RegisterModel(LAdminToken, 'crossing', LMgrCross, LArgoCross,
      LError) = ssOk, 'Register crossing failed: ' + LError);

    Check(LClient.RawJsonRequest('GET', '/v1/admin/accounts', LAdminToken, '',
      LCode, LRawBody, LError) and (LCode = 200),
      'Raw /v1/admin/accounts failed');
    Check((Pos('$argon2id$', LRawBody) = 0) and
      (Pos('Alice#Pass', LRawBody) = 0),
      'Password material leaked in /v1/admin/accounts');
    Check(LClient.RawJsonRequest('GET', '/v1/models', LAliceToken, '',
      LCode, LRawBody, LError) and (LCode = 200),
      'Raw /v1/models failed');
    Check((Pos(LArgoV2, LRawBody) = 0) and (Pos(LMgrV2, LRawBody) = 0) and
      (Pos(LServiceRoot, LRawBody) = 0),
      'Server filesystem paths leaked in /v1/models');
    Check(LClient.ListModels(LAliceToken, LModels, LError) = ssOk,
      'ListModels failed: ' + LError);
    Check(Length(LModels) = 3, 'Expected 3 registered models');
    WriteLn('accounts-and-models=PASS models=', Length(LModels));

    { 2. Two-user private chats + strict authz-before-resolve (Bob & Admin). }
    Check(LClient.CreateBranch(LAliceToken, 'v2-alpha', 'rev1', LAliceBranch,
      LError) = ssOk, 'Alice CreateBranch failed: ' + LError);
    LGenReq := Default(TServiceGenerateRequest);
    LGenReq.BranchId := LAliceBranch.BranchId;
    LGenReq.RequestId := 'alice_turn_1';
    LGenReq.ModelId := 'v2-alpha';
    LGenReq.RevisionId := 'rev1';
    LGenReq.PromptBytes := 'base';
    LGenReq.DeclaredByteLength := Length(LGenReq.PromptBytes);
    Check(LClient.GenerateTurn(LAliceToken, LGenReq, LTurn1) = ssOk,
      'Alice turn 1 failed: ' + LTurn1.ErrorMessage);
    Check(LTurn1.Committed and (LTurn1.ReplyBytes = 'Z') and
      (LTurn1.GraphRef <> ''), 'Alice turn 1 unexpected reply');

    LGenReq.RequestId := 'alice_turn_2';
    LGenReq.ParentTurnId := LTurn1.TurnId;
    LGenReq.PromptBytes := 'dawn';
    LGenReq.DeclaredByteLength := Length(LGenReq.PromptBytes);
    Check(LClient.GenerateTurn(LAliceToken, LGenReq, LTurn2) = ssOk,
      'Alice turn 2 failed: ' + LTurn2.ErrorMessage);
    Check(LTurn2.Committed and (LTurn2.ReplyBytes = 'X'),
      'Alice turn 2 unexpected reply');

    LGenReq.RequestId := 'alice_turn_3';
    LGenReq.ParentTurnId := LTurn2.TurnId;
    LGenReq.PromptBytes := 'P';
    LGenReq.DeclaredByteLength := 1;
    Check(LClient.GenerateTurn(LAliceToken, LGenReq, LResp) = ssOk,
      'Alice turn 3 failed: ' + LResp.ErrorMessage);
    Check(LResp.Committed and (LResp.ReplyBytes = #0),
      'Alice turn 3 NUL reply failed');

    Check(LClient.CreateBranch(LBobToken, 'v2-alpha', 'rev1', LBobBranch,
      LError) = ssOk, 'Bob CreateBranch failed: ' + LError);
    LGenReq := Default(TServiceGenerateRequest);
    LGenReq.BranchId := LBobBranch.BranchId;
    LGenReq.RequestId := 'bob_turn_1';
    LGenReq.ModelId := 'v2-alpha';
    LGenReq.RevisionId := 'rev1';
    LGenReq.PromptBytes := 'train';
    LGenReq.DeclaredByteLength := Length(LGenReq.PromptBytes);
    Check(LClient.GenerateTurn(LBobToken, LGenReq, LGenResp) = ssOk,
      'Bob turn 1 failed: ' + LGenResp.ErrorMessage);
    Check(LGenResp.Committed and (LGenResp.ReplyBytes = 'Y'),
      'Bob turn 1 unexpected reply');
    LGenReq.RequestId := 'bob_turn_2';
    LGenReq.ParentTurnId := LGenResp.TurnId;
    LGenReq.PromptBytes := 'P';
    LGenReq.DeclaredByteLength := 1;
    Check(LClient.GenerateTurn(LBobToken, LGenReq, LGenResp2) = ssOk,
      'Bob turn 2 failed: ' + LGenResp2.ErrorMessage);
    Check(LGenResp2.Committed and (LGenResp2.ReplyBytes = #255),
      'Bob turn 2 0xFF reply failed');

    { Bob denied Alice's valid branch, turn, checkpoint, and ctx-* ref,
      with exact opaque error matching a nonexistent reference. }
    Check(LClient.GetBranch(LBobToken, LAliceBranch.BranchId, LBranch,
      LOpaqueBobErr) = ssForbidden, 'Bob read Alice branch');
    Check(LClient.GetBranch(LBobToken, 'branch_999999', LBranch,
      LOpaqueMissingErr) = ssForbidden, 'Bob missing branch not opaque');
    Check(LOpaqueBobErr = LOpaqueMissingErr,
      'Branch access error leaked resource existence');
    Check(LClient.ListBranchTurns(LBobToken, LAliceBranch.BranchId,
      LAliceTurns, LError) = ssForbidden, 'Bob listed Alice turns');
    Check(LClient.GetTurn(LBobToken, LTurn2.TurnId, LTurn,
      LError) = ssForbidden, 'Bob read Alice turn');
    Check(LClient.ExportCheckpoint(LBobToken, LTurn2.TurnId, LExportBytes,
      LExportVer, LExportRef, LError) = ssForbidden,
      'Bob exported Alice turn');
    Check(LClient.ExportCheckpointByRef(LBobToken, LTurn2.GraphRef,
      LExportBytes, LExportVer, LExportRef, LError) = ssForbidden,
      'Bob exported Alice valid ctx-* ref');

    LGenReq := Default(TServiceGenerateRequest);
    LGenReq.ModelId := 'v2-alpha';
    LGenReq.RevisionId := 'rev1';
    LGenReq.ParentGraphRef := LTurn2.GraphRef;
    LGenReq.PromptBytes := 'P';
    LGenReq.DeclaredByteLength := 1;
    Check(LClient.GenerateTurn(LBobToken, LGenReq, LGenResp) = ssForbidden,
      'Bob continued from Alice valid ctx-* handle');
    LOpaqueBobErr := LGenResp.ErrorMessage;
    LGenReq.ParentGraphRef := 'ctx-' + StringOfChar('0', 64);
    Check(LClient.GenerateTurn(LBobToken, LGenReq, LGenResp) = ssForbidden,
      'Bob bogus ctx-* was not opaque forbidden');
    Check(LOpaqueBobErr = LGenResp.ErrorMessage,
      'ParentGraphRef leaked whether foreign ctx-* exists');

    { Administrator role alone grants ZERO access to Alice/Bob private chats. }
    Check(LClient.ListBranches(LAdminToken, LBranches, LError) = ssOk,
      'Admin ListBranches failed');
    Check(Length(LBranches) = 0,
      'Admin ListBranches exposed other users branches');
    Check(LClient.GetBranch(LAdminToken, LAliceBranch.BranchId, LBranch,
      LError) = ssForbidden, 'Admin read Alice private branch');
    Check(LClient.ListBranchTurns(LAdminToken, LAliceBranch.BranchId,
      LAliceTurns, LError) = ssForbidden,
      'Admin listed Alice private history');
    Check(LClient.GetTurn(LAdminToken, LTurn2.TurnId, LTurn,
      LError) = ssForbidden, 'Admin read Alice private turn/diagnostics');
    Check(LClient.ExportCheckpointByRef(LAdminToken, LTurn2.GraphRef,
      LExportBytes, LExportVer, LExportRef, LError) = ssForbidden,
      'Admin exported Alice private ctx-* graph');
    Check(LClient.GetBranch(LAdminToken, LBobBranch.BranchId, LBranch,
      LError) = ssForbidden, 'Admin read Bob private branch');
    LGenReq := Default(TServiceGenerateRequest);
    LGenReq.ModelId := 'v2-alpha';
    LGenReq.RevisionId := 'rev1';
    LGenReq.ParentTurnId := LTurn2.TurnId;
    LGenReq.PromptBytes := 'P';
    LGenReq.DeclaredByteLength := 1;
    Check(LClient.GenerateTurn(LAdminToken, LGenReq, LGenResp) = ssForbidden,
      'Admin generated from Alice private turn');
    WriteLn('authz-isolation=PASS (bob-denied=YES admin-denied=YES)');

    { 3. Fixed-seed native parity (Argo v2 + v3), 267-byte fixture, 0-byte
         empty frame, completed empty output vs hard state exhaustion,
         malformed byte_length rejection, missing revision never falls back. }
    LNativeStore := TArgoStore.Create(LArgoV2, 'rev1', 64);
    try
      Check(LNativeStore.OpenStatus = rsReady, 'Native v2 store open failed');
      Check(StartContext(LNativeStore, 'base', DefaultGenerationOptions,
        LNativeParent, LNativeDiag), 'Native StartContext failed');
      CheckReplyGraphExactParity(LNativeParent.Graph, LTurn1.Graph,
        'v2-start');
      Check(ContinueContext(LNativeStore, 'dawn', DefaultGenerationOptions,
        LNativeParent, LNativeChild, LNativeDiag),
        'Native ContinueContext failed');
      CheckReplyGraphExactParity(LNativeChild.Graph, LTurn2.Graph,
        'v2-continue');

      { 267-byte full-range binary fixture round-trip over HTTP + parity. }
      LGenReq := Default(TServiceGenerateRequest);
      LGenReq.ModelId := 'v2-alpha';
      LGenReq.RevisionId := 'rev1';
      LGenReq.PromptBytes := LBytes267Raw;
      LGenReq.DeclaredByteLength := Length(LBytes267Raw);
      LGenReq.UseOptions := True;
      LGenReq.Options := DefaultGenerationOptions;
      LGenReq.Options.Seed := High(Cardinal);
      LGenReq.Options.MaxBytes := 512;
      Check(LClient.GenerateTurn(LAliceToken, LGenReq, LGenResp) = ssOk,
        '267-byte HTTP generate failed: ' + LGenResp.ErrorMessage);
      Check(LGenResp.Committed and LGenResp.HasCandidate and
        (LGenResp.ReplyByteLength = 267) and
        (LGenResp.ReplyBytes = LBytes267Raw) and
        (ArgoSha256(RawToBytes(LGenResp.ReplyBytes)) =
        CExpectedBytes267Sha256),
        '267-byte reply did not preserve every byte and length');
      Check(LClient.GetTurn(LAliceToken, LGenResp.TurnId, LTurn,
        LError) = ssOk, 'GetTurn on 267-byte turn failed: ' + LError);
      Check((LTurn.PromptBytes = LBytes267Raw) and
        (LTurn.ReplyBytes = LBytes267Raw),
        'Persisted 267-byte prompt/reply changed');
      LNativeGraph := Generate(LNativeStore, LBytes267Raw, nil,
        LGenReq.Options);
      CheckReplyGraphExactParity(LNativeGraph, LGenResp.Graph, 'v2-267bytes');

      { 0-byte empty prompt frame is valid on wire (reaches service cleanly). }
      LGenReq := Default(TServiceGenerateRequest);
      LGenReq.ModelId := 'v2-alpha';
      LGenReq.RevisionId := 'rev1';
      LGenReq.PromptBytes := '';
      LGenReq.DeclaredByteLength := 0;
      Check(LClient.GenerateTurn(LAliceToken, LGenReq, LGenResp) =
        ssNoCandidate, '0-byte empty prompt returned wrong status');
      Check((not LGenResp.Committed) and (not LGenResp.HasCandidate) and
        (LGenResp.ReplyByteLength = 0),
        '0-byte empty prompt published a turn');

      { Completed empty answer (HasCandidate=True, ReplyBytes='', grComplete). }
      LGenReq := Default(TServiceGenerateRequest);
      LGenReq.ModelId := 'v2-alpha';
      LGenReq.RevisionId := 'rev1';
      LGenReq.PromptBytes := 'empty';
      LGenReq.DeclaredByteLength := 5;
      Check(LClient.GenerateTurn(LAliceToken, LGenReq, LGenResp) = ssOk,
        'Completed empty reply failed: ' + LGenResp.ErrorMessage);
      Check(LGenResp.Committed and LGenResp.HasCandidate and
        (LGenResp.Reason = grComplete) and (LGenResp.ReplyByteLength = 0) and
        (LGenResp.ReplyBytes = '') and (Length(LGenResp.Graph.Nodes) = 1),
        'Completed empty output metadata mismatch');

      LGenReq := Default(TServiceGenerateRequest);
      LGenReq.ModelId := 'v2-alpha';
      LGenReq.RevisionId := 'round-limit';
      LGenReq.PromptBytes := 'A';
      LGenReq.DeclaredByteLength := 1;
      LGenReq.UseOptions := True;
      LGenReq.Options := DefaultGenerationOptions;
      LGenReq.Options.MaxRounds := 1;
      FreeAndNil(LNativeStore);
      LNativeStore := TArgoStore.Create(LArgoV2, 'round-limit', 64);
      LNativeGraph := Generate(LNativeStore, 'A', nil, LGenReq.Options);
      Check((LNativeGraph.Reason = grComplete) and (LNativeGraph.Output = 'Z') and
        LNativeGraph.Diagnostics.SearchLimited and
        (LNativeGraph.Diagnostics.Budget = gbRounds),
        'Expected a complete answer with a truncated alternative');
      Check((LClient.GenerateTurn(LAliceToken, LGenReq, LGenResp) = ssOk) and
        LGenResp.Committed and LGenResp.HasCandidate and
        (LGenResp.Reason = grComplete) and (LGenResp.ReplyBytes = 'Z') and
        LGenResp.Diagnostic.Generation.SearchLimited,
        'Service lost the completed answer or its independent search limit');
      CheckReplyGraphExactParity(LNativeGraph, LGenResp.Graph, 'limited-complete');
      WriteLn('complete-limited-http=PASS');

      LGenReq.AdaptiveWork := True;
      LGenReq.RequestId := 'adaptive_round_limit';
      Check((LClient.GenerateTurn(LAliceToken, LGenReq, LGenResp) = ssOk) and
        LGenResp.Committed and (LGenResp.Options.MaxRounds = 1) and
        (LGenResp.Options.Lookup.Islands < LGenReq.Options.Lookup.Islands),
        'Adaptive service did not size lookup inside the caller ceiling');
      Check((LClient.GenerateTurn(LAliceToken, LGenReq, LResp) = ssOk) and
        LResp.IdempotentReplay and (LResp.GraphRef = LGenResp.GraphRef) and
        (LResp.Options.Lookup.Islands = LGenResp.Options.Lookup.Islands),
        'Adaptive replay lost the selected graph or its resolved options');
      LGenReq.AdaptiveWork := False;
      Check(LClient.GenerateTurn(LAliceToken, LGenReq, LResp) = ssConflict,
        'Manual request reused an adaptive signature');
      WriteLn('adaptive-http-ceiling-replay=PASS');
    finally
      LNativeStore.Free;
    end;

    { Malformed byte_length & bad base64 rejected with HTTP 400 cleanly. }
    Check(LClient.RawJsonRequest('POST', '/v1/generate', LAliceToken,
      '{"model_id":"v2-alpha","revision_id":"rev1","byte_length":5,' +
      '"payload_base64":"' + EncodeWireBase64(RawToBytes('base')) + '"}',
      LCode, LRawBody, LError) and (LCode = 400) and
      (Pos('"invalid_request"', LRawBody) > 0),
      'Mismatched byte_length (5 vs 4) was accepted');
    Check(LClient.RawJsonRequest('POST', '/v1/generate', LAliceToken,
      '{"model_id":"v2-alpha","revision_id":"rev1","byte_length":-1,' +
      '"payload_base64":""}', LCode, LRawBody, LError) and (LCode = 400),
      'Negative byte_length was accepted');
    Check(LClient.RawJsonRequest('POST', '/v1/generate', LAliceToken,
      '{"model_id":"v2-alpha","revision_id":"rev1","byte_length":4,' +
      '"payload_base64":"!!!bad!!!"}', LCode, LRawBody, LError) and
      (LCode = 400), 'Invalid base64 payload was accepted');

    { Missing revision never silently falls back to default revision 'rev1'. }
    LGenReq := Default(TServiceGenerateRequest);
    LGenReq.ModelId := 'v2-alpha';
    LGenReq.RevisionId := 'rev-missing';
    LGenReq.PromptBytes := 'base';
    LGenReq.DeclaredByteLength := 4;
    Check(LClient.GenerateTurn(LAliceToken, LGenReq, LGenResp) = ssNotFound,
      'Missing revision did not return ssNotFound');
    Check(not LGenResp.Committed, 'Missing revision committed a turn');

    { Explicit cross-revision RebindOnly works without adding a prompt. }
    LGenReq := Default(TServiceGenerateRequest);
    LGenReq.RequestId := 'fork_rebind';
    LGenReq.ParentTurnId := LTurn1.TurnId;
    LGenReq.ModelId := 'v2-alpha';
    LGenReq.RevisionId := 'rev2';
    LGenReq.PromptBytes := '';
    LGenReq.DeclaredByteLength := 0;
    LGenReq.RebindOnly := True;
    Check(LClient.GenerateTurn(LAliceToken, LGenReq, LGenResp) = ssOk,
      'Cross-revision neutral rebind failed: ' + LGenResp.ErrorMessage);
    Check(LGenResp.Committed and LGenResp.Diagnostic.Rebound and
      LGenResp.Diagnostic.NeutralRebind and (LGenResp.RevisionId = 'rev2') and
      (LGenResp.ReplyBytes = 'Z'),
      'Cross-revision neutral rebind lost authored bytes or flags');
    Check(LGenResp.BranchId <> LAliceBranch.BranchId, 'Rebind replaced source branch');
    LGenReq.RebindOnly := False;
    Check(LClient.GenerateTurn(LAliceToken, LGenReq, LResp) = ssConflict,
      'Empty prompt replayed a rebind operation');

    { Real Argo v3 cloud generation parity + MaxActiveStates=1 exhaustion. }
    LNativeStore := TArgoStore.Create(LArgoV3, 'rev1', 64);
    try
      Check((LNativeStore.OpenStatus = rsReady) and
        (LNativeStore.FormatVersion = 3), 'Native v3 store open failed');
      LCloudOpts := DefaultGenerationOptions;
      LCloudOpts.Seed := 42;
      LCloudOpts.CloudLookup := DefaultCloudLookupLimits;
      LCloudOpts.CloudLookup.Enabled := True;
      LCloudOpts.CloudLookup.UseInCollapse := True;
      LCloudOpts.CloudLookup.UseScoring := True;
      LCloudOpts.CloudLookup.MaxActiveStates := 16;

      LGenReq := Default(TServiceGenerateRequest);
      LGenReq.ModelId := 'v3-cloud';
      LGenReq.RevisionId := 'rev1';
      LGenReq.PromptBytes := 'A';
      LGenReq.DeclaredByteLength := 1;
      LGenReq.UseOptions := True;
      LGenReq.Options := LCloudOpts;
      Check(LClient.GenerateTurn(LAliceToken, LGenReq, LGenResp) = ssOk,
        'Argo v3 cloud generation failed: ' + LGenResp.ErrorMessage);
      LNativeGraph := Generate(LNativeStore, 'A', nil, LCloudOpts);
      CheckReplyGraphExactParity(LNativeGraph, LGenResp.Graph, 'v3-cloud');
      Check((LGenResp.ReplyBytes = 'BD') and
        (Length(LGenResp.Graph.ActiveClouds) > 0) and
        (LGenResp.Graph.CloudReads > 0) and
        (not LGenResp.Graph.CloudLimited),
        'Argo v3 cloud generation missed cloud path');

      { Hard state exhaustion: MaxActiveStates = 1 -> HasCandidate=False,
        grBudget, gbExtent, CloudLimited=True, SearchLimited=True. }
      LCloudOpts.CloudLookup.MaxActiveStates := 1;
      LGenReq.Options := LCloudOpts;
      LStatus := LClient.GenerateTurn(LAliceToken, LGenReq, LGenResp);
      Check(LStatus = ssNoCandidate,
        'MaxActiveStates=1 did not return ssNoCandidate, got ' +
        ServiceStatusName(LStatus));
      Check((not LGenResp.Committed) and (not LGenResp.HasCandidate) and
        (LGenResp.Reason = grBudget) and
        (LGenResp.Diagnostic.Generation.Budget = gbExtent) and
        LGenResp.Diagnostic.Generation.SearchLimited and
        LGenResp.Graph.CloudLimited and
        (Length(LGenResp.Graph.Nodes) = 0) and
        (LGenResp.ReplyByteLength = 0) and (LGenResp.ReplyBytes = ''),
        'MaxActiveStates=1 hard state exhaustion diagnostics mismatch');
    finally
      LNativeStore.Free;
    end;
    WriteLn('parity-bytes267-v2-v3-exhaustion=PASS');

    LGenReq := Default(TServiceGenerateRequest);
    LGenReq.ModelId := 'v2-alpha';
    LGenReq.RevisionId := 'rev1';
    LGenReq.PromptBytes := 'base';
    LGenReq.DeclaredByteLength := 4;
    Check(LClient.GenerateTurn(LAliceToken, LGenReq, LResp) = ssOk,
      'Could not start the damaged pack test');
    CheckDamagedPack(LClient, LAliceToken, LArgoV2, LResp);

    { 4. Atomic single-transaction commit + FailNextTurnCommit + idempotent
         RequestId retry + service restart persistence. }
    Check(LClient.CreateBranch(LAliceToken, 'v2-alpha', 'rev1', LAliceBranch2,
      LError) = ssOk, 'Create atomic branch failed: ' + LError);
    LGenReq := Default(TServiceGenerateRequest);
    LGenReq.BranchId := LAliceBranch2.BranchId;
    LGenReq.RequestId := 'req_atomic_parent';
    LGenReq.ModelId := 'v2-alpha';
    LGenReq.RevisionId := 'rev1';
    LGenReq.PromptBytes := 'base';
    LGenReq.DeclaredByteLength := 4;
    Check(LClient.GenerateTurn(LAliceToken, LGenReq, LTurnAtomic1) = ssOk,
      'Atomic parent turn failed: ' + LTurnAtomic1.ErrorMessage);

    LServer.Service.FailNextTurnCommit := True;
    LGenReq.RequestId := 'req_atomic_retry_01';
    LGenReq.ParentTurnId := LTurnAtomic1.TurnId;
    LGenReq.PromptBytes := 'dawn';
    LGenReq.DeclaredByteLength := 4;
    Check(LClient.GenerateTurn(LAliceToken, LGenReq, LGenResp) = ssUnavailable,
      'Injected FailNextTurnCommit did not fail with ssUnavailable');
    Check(not LGenResp.Committed, 'Failed commit reported Committed=True');
    Check(LClient.GetBranch(LAliceToken, LAliceBranch2.BranchId, LBranch,
      LError) = ssOk, 'GetBranch after failed commit failed');
    Check(LBranch.TipTurnId = LTurnAtomic1.TurnId,
      'Failed commit mutated branch tip');
    Check(LClient.ListBranchTurns(LAliceToken, LAliceBranch2.BranchId,
      LAliceTurns, LError) = ssOk, 'ListBranchTurns after fail failed');
    Check(Length(LAliceTurns) = 1, 'Failed commit persisted a stray turn');

    { Retry with exact same RequestId -> commits once cleanly. }
    Check(LClient.GenerateTurn(LAliceToken, LGenReq, LTurnAtomic2) = ssOk,
      'Retry after FailNextTurnCommit failed: ' + LTurnAtomic2.ErrorMessage);
    Check(LTurnAtomic2.Committed and (not LTurnAtomic2.IdempotentReplay) and
      (LTurnAtomic2.ReplyBytes = 'X'), 'Retry commit response invalid');
    Check(LClient.ListBranchTurns(LAliceToken, LAliceBranch2.BranchId,
      LAliceTurns, LError) = ssOk, 'ListBranchTurns after retry failed');
    Check(Length(LAliceTurns) = 2, 'Retry did not produce exact 2 turns');

    { Replaying the same RequestId returns exact committed turn, no dupe. }
    Check(LClient.GenerateTurn(LAliceToken, LGenReq, LGenResp) = ssOk,
      'Idempotent replay failed: ' + LGenResp.ErrorMessage);
    Check(LGenResp.Committed and LGenResp.IdempotentReplay and
      (LGenResp.TurnId = LTurnAtomic2.TurnId) and
      (LGenResp.ReplyBytes = 'X'), 'Idempotent replay changed turn');
    Check(LClient.ListBranchTurns(LAliceToken, LAliceBranch2.BranchId,
      LAliceTurns, LError) = ssOk, 'ListBranchTurns after replay failed');
    Check(Length(LAliceTurns) = 2, 'Idempotent replay duplicated turn');

    { Reusing RequestId with different prompt fails with ssConflict. }
    LGenReq.PromptBytes := 'train';
    LGenReq.DeclaredByteLength := 5;
    Check(LClient.GenerateTurn(LAliceToken, LGenReq, LGenResp) = ssConflict,
      'Conflicting RequestId reuse was not rejected');

    { Full server restart on same durable service root. }
    RestartInProcessServer;
    LGenReq.PromptBytes := 'dawn';
    LGenReq.DeclaredByteLength := 4;
    Check(LClient.GenerateTurn(LAliceToken, LGenReq, LGenResp) = ssOk,
      'Idempotent replay after restart failed: ' + LGenResp.ErrorMessage);
    Check(LGenResp.IdempotentReplay and
      (LGenResp.TurnId = LTurnAtomic2.TurnId),
      'Idempotent replay after restart lost turn identity');
    WriteLn('atomic-commit-fail-retry-restart=PASS');

    LGenReq := Default(TServiceGenerateRequest);
    LGenReq.BranchId := LAliceBranch2.BranchId;
    LGenReq.RequestId := 'req_atomic_parent';
    LGenReq.ModelId := 'v2-alpha';
    LGenReq.RevisionId := 'rev1';
    LGenReq.PromptBytes := 'base';
    LGenReq.DeclaredByteLength := 4;
    Check((LClient.GenerateTurn(LAliceToken, LGenReq, LResp) = ssOk) and
      LResp.IdempotentReplay and (LResp.TurnId = LTurnAtomic1.TurnId),
      'Retry with implicit parent duplicated a turn after tip advance');
    LGenReq.UseOptions := True;
    LGenReq.Options := DefaultGenerationOptions;
    Inc(LGenReq.Options.MaxBytes);
    Check(LClient.GenerateTurn(LAliceToken, LGenReq, LResp) = ssConflict,
      'Changed budget with a reused request ID was accepted');
    LGenReq.Options := DefaultGenerationOptions;
    Check((LClient.GenerateTurn(LAliceToken, LGenReq, LResp) = ssOk) and
      LResp.IdempotentReplay, 'Explicit defaults changed effective request identity');
    LGenReq.RequestId := 'req_atomic_stale';
    LGenReq.ParentTurnId := LTurnAtomic1.TurnId;
    Check(LClient.GenerateTurn(LAliceToken, LGenReq, LResp) = ssConflict,
      'Stale writer replaced a newer branch tip');
    Check((LClient.GetBranch(LAliceToken, LAliceBranch2.BranchId, LBranch,
      LError) = ssOk) and (LBranch.TipTurnId = LTurnAtomic2.TurnId),
      'Replay or stale write changed the current tip');
    WriteLn('implicit-replay-settings-stale-writer=PASS');

    { 5. Unchanged v3 (513 B) & v4 (565 B) import/export + v5 child linked
         to v3 parent across restart. }
    Check(LClient.ImportCheckpoint(LAliceToken, 'crossing', '',
      GenuineV3Bytes, LV3Turn, LError) = ssOk,
      'Import 513 B v3 checkpoint failed: ' + LError);
    Check((LV3Turn.SnapshotVersion = 3) and
      (LV3Turn.SnapshotRef = CExpectedGenuineV3Ref),
      'Imported v3 checkpoint lost version or digest');
    Check(LClient.ExportCheckpoint(LAliceToken, LV3Turn.TurnId, LExportBytes,
      LExportVer, LExportRef, LError) = ssOk,
      'Export v3 checkpoint by turn failed: ' + LError);
    Check((LExportVer = 3) and (LExportRef = CExpectedGenuineV3Ref) and
      (Length(LExportBytes) = 513) and
      SameByteArrays(LExportBytes, GenuineV3Bytes),
      'Exported v3 checkpoint altered 513 B canonical bytes');
    Check(LClient.ExportCheckpointByRef(LAliceToken, CExpectedGenuineV3Ref,
      LExportBytes, LExportVer, LExportRef, LError) = ssOk,
      'Export v3 checkpoint by ref failed: ' + LError);
    Check((LExportVer = 3) and SameByteArrays(LExportBytes, GenuineV3Bytes),
      'ExportByRef v3 checkpoint altered bytes');

    LV4Bytes := BuildGenuineV4Bytes(LV4Ref);
    Check(LClient.ImportCheckpoint(LAliceToken, 'crossing', '', LV4Bytes,
      LV4Turn, LError) = ssOk, 'Import 565 B v4 checkpoint failed: ' + LError);
    Check((LV4Turn.SnapshotVersion = 4) and (LV4Turn.SnapshotRef = LV4Ref),
      'Imported v4 checkpoint lost version or digest');
    Check(LClient.ExportCheckpoint(LAliceToken, LV4Turn.TurnId, LExportBytes,
      LExportVer, LExportRef, LError) = ssOk,
      'Export v4 checkpoint failed: ' + LError);
    Check((LExportVer = 4) and (LExportRef = LV4Ref) and
      (Length(LExportBytes) = 565) and
      SameByteArrays(LExportBytes, LV4Bytes),
      'Exported v4 checkpoint altered 565 B canonical bytes');

    { Continue from imported v3 parent -> v5 child linked to v3 parent. }
    LGenReq := Default(TServiceGenerateRequest);
    LGenReq.BranchId := LV3Turn.BranchId;
    LGenReq.ParentTurnId := LV3Turn.TurnId;
    LGenReq.RequestId := 'req_v3_to_v5_child';
    LGenReq.ModelId := 'crossing';
    LGenReq.RevisionId := 'v1';
    LGenReq.PromptBytes := 'next';
    LGenReq.DeclaredByteLength := 4;
    Check(LClient.GenerateTurn(LAliceToken, LGenReq, LV3Child) = ssOk,
      'Continue from v3 parent failed: ' + LV3Child.ErrorMessage);
    Check(LV3Child.Committed and (LV3Child.SnapshotVersion = 5) and
      (LV3Child.ParentGraphRef = CExpectedGenuineV3Ref) and
      (LV3Child.ReplyBytes = 'port'),
      'v5 child of v3 parent metadata or reply mismatch');
    Check(LClient.ExportCheckpoint(LAliceToken, LV3Child.TurnId, LExportBytes,
      LExportVer, LExportRef, LError) = ssOk,
      'Export v5 child failed: ' + LError);
    Check((LExportVer = 5) and
      DecodeContextSnapshot(LExportBytes, LDecoded, LError) and
      (LDecoded.Version = 5) and
      (LDecoded.ParentReference = CExpectedGenuineV3Ref),
      'Exported v5 child failed public decode or lost v3 parent ref');

    Check(LClient.ImportCheckpoint(LAliceToken, 'crossing', LV4Turn.BranchId,
      LExportBytes, LTurn, LError) = ssConflict,
      'Imported a v3 descendant under a different v4 parent');
    Check((LClient.GetBranch(LAliceToken, LV4Turn.BranchId, LBranch,
      LError) = ssOk) and (LBranch.TipTurnId = LV4Turn.TurnId),
      'Lineage conflict changed the v4 branch tip');
    Check(LClient.ImportCheckpoint(LAliceToken, 'crossing', '',
      GenuineV3Bytes, LTurn, LError) = ssOk, 'Could not create detached v3 root');
    LBranch.BranchId := LTurn.BranchId;
    Check((LClient.ImportCheckpoint(LAliceToken, 'crossing', LBranch.BranchId,
      LExportBytes, LTurn, LError) = ssOk) and
      (LTurn.ParentSnapshotRef = CExpectedGenuineV3Ref),
      'Failed to import a child with a matching v3 parent');
    WriteLn('checkpoint-parent-match=PASS');

    RestartInProcessServer;
    Check(LClient.ExportCheckpoint(LAliceToken, LV3Turn.TurnId, LExportBytes,
      LExportVer, LExportRef, LError) = ssOk,
      'Post-restart v3 parent export failed: ' + LError);
    Check((LExportVer = 3) and SameByteArrays(LExportBytes, GenuineV3Bytes),
      'Post-restart v3 parent bytes changed');
    Check(LClient.ExportCheckpoint(LAliceToken, LV3Child.TurnId, LExportBytes,
      LExportVer, LExportRef, LError) = ssOk,
      'Post-restart v5 child export failed: ' + LError);
    Check((LExportVer = 5) and
      DecodeContextSnapshot(LExportBytes, LDecoded, LError) and
      (LDecoded.ParentReference = CExpectedGenuineV3Ref),
      'Post-restart v5 child lost v3 parent linkage');
    WriteLn('checkpoints-v3-513b-v4-565b-v5child-restart=PASS');

    { 6. Mid-turn unavailable storage retains exact best-effort bytes without
         repinning; total outage returns ssUnavailable cleanly. }
    LServer.Service.ReaderProvider := TMidTurnFaultProvider.Create(
      'v2-alpha', 'stepQ', False);
    try
      LGenReq := Default(TServiceGenerateRequest);
      LGenReq.ModelId := 'v2-alpha';
      LGenReq.RevisionId := 'rev1';
      LGenReq.PromptBytes := 'stepA';
      LGenReq.DeclaredByteLength := 5;
      Check(LClient.GenerateTurn(LAliceToken, LGenReq, LGenResp) = ssOk,
        'Mid-turn unavailable best-effort failed: ' + LGenResp.ErrorMessage);
      Check(LGenResp.Committed and LGenResp.HasCandidate and
        (LGenResp.ReplyBytes = 'stepB') and
        (LGenResp.Reason = grUnavailable) and
        LGenResp.Diagnostic.Generation.LookupUnavailable and
        (LGenResp.Diagnostic.Generation.ReadStatus = rsUnavailable) and
        (LGenResp.RevisionId = 'rev1'),
        'Mid-turn unavailable lost best-effort bytes or repinned');

      LServer.Service.ReaderProvider := TMidTurnFaultProvider.Create(
        'v2-alpha', '', True);
      Check(LClient.GenerateTurn(LAliceToken, LGenReq, LGenResp) =
        ssUnavailable, 'Full unavailable outage did not return ssUnavailable');
      Check((not LGenResp.Committed) and (not LGenResp.HasCandidate),
        'Full unavailable outage committed a turn');
    finally
      LServer.Service.ReaderProvider := nil;
    end;
    WriteLn('midturn-unavailable-best-effort=PASS');

    { 7. Sign-out, password reset, role revocation, and disablement invalidate
         old sessions/credentials without deleting saved chats. }
    Check(LClient.ListBranchTurns(LBobToken, LBobBranch.BranchId, LBobTurns,
      LError) = ssOk, 'Bob pre-mutation turn list failed');
    LBobSavedCount := Length(LBobTurns);
    Check(LBobSavedCount = 2, 'Expected 2 saved Bob turns');

    { Sign-out }
    Check(LClient.SignOut(LBobToken, LError) = ssOk,
      'Bob SignOut failed: ' + LError);
    Check(LClient.CurrentAccount(LBobToken, LAccount, LError) = ssUnauthorized,
      'Signed-out Bob token still worked');
    Check(LClient.SignIn('bob', 'Bob#Pass!2026', LBobToken, LAccount,
      LError) = ssOk, 'Bob re-sign-in after SignOut failed');

    { Password reset }
    Check(LClient.ResetPassword(LAdminToken, 'bob', 'Bob#NewPass!2026',
      LError) = ssOk, 'ResetPassword failed: ' + LError);
    Check(LClient.CurrentAccount(LBobToken, LAccount, LError) = ssUnauthorized,
      'Pre-reset Bob token still worked after password reset');
    Check(LClient.SignIn('bob', 'Bob#Pass!2026', LBobToken2, LAccount,
      LError) = ssUnauthorized, 'Old Bob password still worked after reset');
    Check(LClient.SignIn('bob', 'Bob#NewPass!2026', LBobToken, LAccount,
      LError) = ssOk, 'New Bob password failed sign-in');

    { Role change: promote to admin -> invalidate old token; revoke ->
      invalidate admin token; verify admin Bob STILL denied Alice chats. }
    Check(LClient.SetAccountRole(LAdminToken, 'bob', srAdmin, LError) = ssOk,
      'Promote Bob to admin failed: ' + LError);
    Check(LClient.CurrentAccount(LBobToken, LAccount, LError) = ssUnauthorized,
      'Pre-promotion Bob token still worked');
    Check(LClient.SignIn('bob', 'Bob#NewPass!2026', LBobToken, LAccount,
      LError) = ssOk, 'Promoted Bob sign-in failed');
    Check((LAccount.Role = srAdmin) and
      (LClient.ListAccounts(LBobToken, LAccounts, LError) = ssOk) and
      (LClient.GetBranch(LBobToken, LAliceBranch.BranchId, LBranch,
      LError) = ssForbidden),
      'Promoted admin Bob role or private-chat boundary failed');

    Check(LClient.SetAccountRole(LAdminToken, 'bob', srUser, LError) = ssOk,
      'Revoke Bob admin role failed: ' + LError);
    Check(LClient.CurrentAccount(LBobToken, LAccount, LError) = ssUnauthorized,
      'Revoked admin Bob token still worked');
    Check(LClient.SignIn('bob', 'Bob#NewPass!2026', LBobToken, LAccount,
      LError) = ssOk, 'Demoted Bob sign-in failed');
    Check((LAccount.Role = srUser) and
      (LClient.ListAccounts(LBobToken, LAccounts, LError) = ssForbidden),
      'Demoted Bob retained admin access');

    { Disablement & re-enablement }
    Check(LClient.SetAccountEnabled(LAdminToken, 'bob', False, LError) = ssOk,
      'Disable Bob failed: ' + LError);
    Check(LClient.CurrentAccount(LBobToken, LAccount, LError) = ssUnauthorized,
      'Disabled Bob session token still worked');
    Check(LClient.SignIn('bob', 'Bob#NewPass!2026', LBobToken2, LAccount,
      LError) = ssUnauthorized, 'Disabled Bob signed in');
    Check(LClient.SetAccountEnabled(LAdminToken, 'bob', True, LError) = ssOk,
      'Re-enable Bob failed: ' + LError);
    Check(LClient.SignIn('bob', 'Bob#NewPass!2026', LBobToken, LAccount,
      LError) = ssOk, 'Re-enabled Bob sign-in failed');
    Check(LClient.ListBranchTurns(LBobToken, LBobBranch.BranchId, LBobTurns,
      LError) = ssOk, 'Re-enabled Bob lost saved turns');
    Check((Length(LBobTurns) = LBobSavedCount) and
      (LBobTurns[1].ReplyBytes = #255),
      'Account lifecycle mutations deleted or altered Bob saved chats');
    WriteLn('session-invalidation-and-chat-retention=PASS');

    { 8. Admin RecoverOrphanPin over HTTP: failed-before-removal AND
         failed-after-removal -> reconciled-on-retry. }
    Check(TArgoWriter.AcquireRevisionPin(LArgoV3, 'rev1', LPinBlocked,
      LError) = rsReady, 'Acquire blocked pin failed: ' + LError);
    Check(TArgoWriter.AcquireRevisionPin(LArgoV3, 'rev1', LPinPending,
      LError) = rsReady, 'Acquire pending pin failed: ' + LError);

    LBlockedAuditDir := IncludeTrailingPathDelimiter(LArgoV3) + 'pins' +
      PathDelim + 'recovery.audit';
    ForceDirectories(LBlockedAuditDir);
    LStatus := LClient.RecoverOrphanPin(LAdminToken, 'v3-cloud', LPinBlocked,
      'blocked-audit-test', LOutcome, LError);
    Check((LStatus <> ssOk) and (LOutcome = aroFailedBeforeRemoval),
      'Blocked audit did not return aroFailedBeforeRemoval');
    Check(TArgoWriter.ListPinRecords(LArgoV3, LPins, LError),
      'ListPinRecords failed');
    LPinFound := False;
    for LIndex := 0 to High(LPins) do
    begin
      if LPins[LIndex].Token = LPinBlocked then
      begin
        LPinFound := True;
      end;
    end;
    Check(LPinFound, 'Blocked pre-removal recovery deleted the pin');
    Check(RemoveDir(LBlockedAuditDir), 'Could not remove blocking audit dir');
    Check(LClient.RecoverOrphanPin(LAdminToken, 'v3-cloud', LPinBlocked,
      'blocked-audit-retry', LOutcome, LError) = ssOk,
      'Unblocked pin recovery failed: ' + LError);
    Check(LOutcome = aroRecovered, 'Expected aroRecovered after unblock');

    { Failed-after-removal -> reconciled-on-retry -> already-recovered. }
    TArgoWriter.FailNextRecoveryCompleteAudit := True;
    LStatus := LClient.RecoverOrphanPin(LAdminToken, 'v3-cloud', LPinPending,
      'post-removal-audit-fail', LOutcome, LError);
    Check((LStatus = ssInternalError) and
      (LOutcome = aroRemovedPendingAudit),
      'Post-removal audit failure did not report aroRemovedPendingAudit');
    Check(LClient.RecoverOrphanPin(LAdminToken, 'v3-cloud', LPinPending,
      'post-removal-audit-retry', LOutcome, LError) = ssOk,
      'Pending audit reconciliation retry failed: ' + LError);
    Check(LOutcome = aroReconciled,
      'Pending audit retry did not report aroReconciled');
    Check(LClient.RecoverOrphanPin(LAdminToken, 'v3-cloud', LPinPending,
      'post-removal-audit-repeat', LOutcome, LError) = ssOk,
      'Already-recovered repeat failed: ' + LError);
    Check(LOutcome = aroAlreadyRecovered,
      'Already-recovered repeat did not report aroAlreadyRecovered');
    WriteLn('orphan-pin-recovery-http=PASS');

    { Verify immutable Argo manifest on disk was never mutated. }
    LManifestAfter := LoadFileBytes(LManifestPath);
    Check(SameByteArrays(LManifestBefore, LManifestAfter),
      'Service operations modified the immutable Argo manifest');

    { 9. Optional real separate-process CLI daemon restart verification. }
    if (ADaemonPath <> '') and FileExists(ADaemonPath) then
    begin
      LServer.Stop;
      LServer.Free;
      LServer := nil;
      LDaemonPort := ServiceTestPort(3);
      LDaemon := StartDaemonProcess(ADaemonPath, LServiceRoot, LDaemonPort);
      try
        LClient.Free;
        LClient := TMuseServiceHttpClient.Create(
          'http://127.0.0.1:' + IntToStr(LDaemonPort));
        Check(LClient.CurrentAccount(LAliceToken, LAccount, LError) = ssOk,
          'Separate-process muse.serviced rejected Alice token: ' + LError);
        Check(LAccount.Username = 'alice',
          'Separate-process muse.serviced returned wrong account');
        Check(LClient.ExportCheckpoint(LAliceToken, LV3Turn.TurnId,
          LExportBytes, LExportVer, LExportRef, LError) = ssOk,
          'Separate-process v3 export failed: ' + LError);
        Check((LExportVer = 3) and (Length(LExportBytes) = 513) and
          SameByteArrays(LExportBytes, GenuineV3Bytes),
          'Separate-process v3 export changed 513 B fixture');
        Check(LClient.ExportCheckpoint(LAliceToken, LV3Child.TurnId,
          LExportBytes, LExportVer, LExportRef, LError) = ssOk,
          'Separate-process v5 child export failed: ' + LError);
        Check((LExportVer = 5) and
          DecodeContextSnapshot(LExportBytes, LDecoded, LError) and
          (LDecoded.ParentReference = CExpectedGenuineV3Ref),
          'Separate-process v5 child lost v3 parent reference');
        Check(LClient.GetTurn(LAdminToken, LV3Child.TurnId, LTurn,
          LError) = ssForbidden,
          'Separate-process admin accessed Alice private turn');
        LGenReq := Default(TServiceGenerateRequest);
        LGenReq.BranchId := LV3Turn.BranchId;
        LGenReq.ParentTurnId := LV3Child.TurnId;
        LGenReq.RequestId := 'req_cross_proc_child';
        LGenReq.ModelId := 'crossing';
        LGenReq.RevisionId := 'v1';
        LGenReq.PromptBytes := 'dawn';
        LGenReq.DeclaredByteLength := 4;
        Check(LClient.GenerateTurn(LAliceToken, LGenReq, LGenResp) = ssOk,
          'Separate-process continuation failed: ' + LGenResp.ErrorMessage);
        Check(LGenResp.Committed and (LGenResp.SnapshotVersion = 5) and
          (LGenResp.ReplyBytes = 'boat'),
          'Separate-process continuation reply mismatch');
        WriteLn('separate-process-daemon-restart=PASS');
      finally
        if LDaemon.Running then
        begin
          LDaemon.Terminate(0);
          LDaemon.WaitOnExit;
        end;
        LDaemon.Free;
      end;
    end;
  finally
    LClient.Free;
    LServer.Free;
  end;
  WriteLn('PASS Muse M13 service accounts, HTTP loopback and Argo v2/v3 parity');
end;

var
  LDaemonPath: String;
  LGuid: TGUID;
  LRoot: String;
begin
  if ParamCount >= 1 then
  begin
    LRoot := ParamStr(1);
  end
  else
  begin
    CreateGUID(LGuid);
    LRoot := IncludeTrailingPathDelimiter(GetTempDir(False)) +
      'muse-accounts-' + StringReplace(StringReplace(GUIDToString(LGuid),
      '{', '', [rfReplaceAll]), '}', '', [rfReplaceAll]);
  end;
  if ParamCount >= 2 then
  begin
    LDaemonPath := ParamStr(2);
  end
  else
  begin
    LDaemonPath := '';
  end;
  RunSuite(LRoot, LDaemonPath);
end.
