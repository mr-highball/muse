(*
Copyright (c) 2026 mr-highball
SPDX-License-Identifier: LicenseRef-Muse-NC-1.0
Muse - noncommercial research and use with attribution.
Commercial use requires written permission. See LICENSE and NOTICE.md.
*)
unit muse.service.store;

{$mode delphi}
{$H+}

interface

uses
  SysUtils,
  muse.context,
  muse.generation,
  muse.lookup,
  muse.model;

const
  ServiceStoreFormatVersion = 2;

type
  TServiceRole = (srUser, srAdmin);

  TServiceStoreStatus = (sssOk, sssNotFound, sssConflict, sssDamaged,
    sssUnavailable, sssInvalid);

  TServiceAccount = record
    Id: QWord;
    Username: String;
    Role: TServiceRole;
    Enabled: Boolean;
    PasswordHash: String;
    SessionEpoch: QWord;
    CreatedUtc: Int64;
  end;
  TServiceAccounts = array of TServiceAccount;

  TServiceSession = record
    TokenDigest: String;
    UserId: QWord;
    Epoch: QWord;
    Revoked: Boolean;
    CreatedUtc: Int64;
  end;
  TServiceSessions = array of TServiceSession;

  TServiceModel = record
    ModelId: String;
    ManagerRoot: String;
    ArgoRoot: String;
    RegisteredUtc: Int64;
  end;
  TServiceModels = array of TServiceModel;

  TServiceBranch = record
    BranchId: String;
    OwnerUserId: QWord;
    ModelId: String;
    RevisionId: String;
    TipTurnId: String;
    CreatedUtc: Int64;
  end;
  TServiceBranches = array of TServiceBranch;

  TServiceTurn = record
    TurnId: String;
    OwnerUserId: QWord;
    BranchId: String;
    ParentTurnId: String;
    RequestId: String;
    RequestSignature: String;
    ModelId: String;
    RevisionId: String;
    PromptBytes: RawByteString;
    ReplyBytes: RawByteString;
    Graph: TReplyGraph;
    Options: TGenerationOptions;
    Diagnostic: TContextDiagnostic;
    HasSnapshot: Boolean;
    ImportedCheckpoint: Boolean;
    SnapshotVersion: Integer;
    SnapshotRef: String;
    ParentSnapshotRef: String;
    SnapshotBytes: TBytes;
    CreatedUtc: Int64;
  end;
  TServiceTurns = array of TServiceTurn;

  TMuseServiceStore = class
  private
    type
      TStateData = record
        NextAccountId: QWord;
        NextBranchSeq: QWord;
        NextTurnSeq: QWord;
        Accounts: TServiceAccounts;
        Sessions: TServiceSessions;
        Models: TServiceModels;
        Branches: TServiceBranches;
        Turns: TServiceTurns;
      end;
  private
    FFailNextTurnCommit: Boolean;
    FServiceRoot: String;
    function LeasePath: String;
    function StatePath: String;
    function LoadStateUnlocked(out AState: TStateData;
      out AError: String): TServiceStoreStatus;
    function SaveStateUnlocked(const AState: TStateData;
      out AError: String): TServiceStoreStatus;
  public
    constructor Create(const AServiceRoot: String);
    function BootstrapAdmin(const AUsername, APasswordHash: String;
      out AAccount: TServiceAccount;
      out AError: String): TServiceStoreStatus;
    function CreateAccount(const AUsername, APasswordHash: String;
      const ARole: TServiceRole; out AAccount: TServiceAccount;
      out AError: String): TServiceStoreStatus;
    function FindAccountByUsername(const AUsername: String;
      out AAccount: TServiceAccount;
      out AError: String): TServiceStoreStatus;
    function FindAccountById(const AUserId: QWord;
      out AAccount: TServiceAccount;
      out AError: String): TServiceStoreStatus;
    function ListAccounts(out AAccounts: TServiceAccounts;
      out AError: String): TServiceStoreStatus;
    function UpdateAccountPassword(const AUsername, ANewHash: String;
      out AAccount: TServiceAccount;
      out AError: String): TServiceStoreStatus;
    function UpdateAccountRole(const AUsername: String;
      const ANewRole: TServiceRole; out AAccount: TServiceAccount;
      out AError: String): TServiceStoreStatus;
    function UpdateAccountEnabled(const AUsername: String;
      const AEnabled: Boolean; out AAccount: TServiceAccount;
      out AError: String): TServiceStoreStatus;
    function CreateSession(const AUserId, AEpoch: QWord;
      const ATokenDigest: String; out AError: String): TServiceStoreStatus;
    function ValidateSession(const ATokenDigest: String;
      out AAccount: TServiceAccount;
      out AError: String): TServiceStoreStatus;
    function RevokeSession(const ATokenDigest: String;
      out AError: String): TServiceStoreStatus;
    function RegisterModel(const AModelId, AManagerRoot, AArgoRoot: String;
      out AError: String): TServiceStoreStatus;
    function FindModel(const AModelId: String; out AModel: TServiceModel;
      out AError: String): TServiceStoreStatus;
    function ListModels(out AModels: TServiceModels;
      out AError: String): TServiceStoreStatus;
    function CreateBranch(const AOwnerUserId: QWord; const AModelId,
      ARevisionId: String; out ABranch: TServiceBranch;
      out AError: String): TServiceStoreStatus;
    function FindBranchOwned(const AOwnerUserId: QWord;
      const ABranchId: String; out ABranch: TServiceBranch;
      out AError: String): TServiceStoreStatus;
    function ListBranchesOwned(const AOwnerUserId: QWord;
      out ABranches: TServiceBranches;
      out AError: String): TServiceStoreStatus;
    function FindTurnOwned(const AOwnerUserId: QWord; const ATurnId: String;
      out ATurn: TServiceTurn; out AError: String): TServiceStoreStatus;
    function FindTurnBySnapshotRefOwned(const AOwnerUserId: QWord;
      const ASnapshotRef: String; out ATurn: TServiceTurn;
      out AError: String): TServiceStoreStatus;
    function FindTurnByRequestIdOwned(const AOwnerUserId: QWord;
      const ARequestId, ASignature: String;
      out ATurn: TServiceTurn; out AError: String): TServiceStoreStatus;
    function ListBranchTurnsOwned(const AOwnerUserId: QWord;
      const ABranchId: String; out ATurns: TServiceTurns;
      out AError: String): TServiceStoreStatus;
    function CommitTurn(var ATurn: TServiceTurn;
      const AAutoCreateBranch: Boolean; out ABranch: TServiceBranch;
      out AAlreadyCommitted: Boolean; out AExistingTurn: TServiceTurn;
      out AError: String): TServiceStoreStatus;
    property ServiceRoot: String read FServiceRoot;
    property FailNextTurnCommit: Boolean read FFailNextTurnCommit
      write FFailNextTurnCommit;
  end;

function CopyServiceTurn(const ASource: TServiceTurn): TServiceTurn;
function GenerationRequestSignature(const ABranchId, AParentTurnId, AParentGraphRef,
  AModelId, ARevisionId: String; const APrompt: RawByteString;
  const ARebindOnly: Boolean; const AOptions: TGenerationOptions): String;

implementation

uses
  {$IFDEF MSWINDOWS}
  Windows,
  {$ELSE}
  BaseUnix,
  {$ENDIF}
  Classes,
  DateUtils,
  argo.hash,
  argo.identifiers,
  muse.lifecycle.lock;

const
  CStoreMagic: RawByteString = 'MUSESVC1';
  CLeaseTimeoutMs = 30000;
  CMaxStateBytes = 128 * 1024 * 1024;
  CMaxStringBytes = 32 * 1024 * 1024;
  CMaxCollectionItems = 1024 * 1024;
  CSha256HexBytes = 64;

type
  TDoubleBits = packed record
    case Boolean of
      False: (Value: Double);
      True: (Bits: QWord);
  end;

function NowUtcSeconds: Int64;
begin
  Result := DateTimeToUnix(LocalTimeToUniversal(Now), False);
end;

function CombinePath(const ALeft, ARight: String): String;
begin
  Result := NativePath(IncludeTrailingPathDelimiter(ALeft) + ARight);
end;

function ReplaceFileAtomic(const ATemporary, ATarget: String): Boolean;
{$IFDEF MSWINDOWS}
var
  LSource: UnicodeString;
  LDest: UnicodeString;
begin
  LSource := UnicodeString(NativePath(ATemporary));
  LDest := UnicodeString(NativePath(ATarget));
  Result := MoveFileExW(PWideChar(LSource), PWideChar(LDest),
    MOVEFILE_REPLACE_EXISTING or MOVEFILE_WRITE_THROUGH);
end;
{$ELSE}
begin
  Result := fpRename(PChar(ATemporary), PChar(ATarget)) = 0;
end;
{$ENDIF}

function CopyReplyGraph(const ASource: TReplyGraph): TReplyGraph;
var
  LIndex: Integer;
begin
  Result := ASource;
  Result.ActiveClouds := Copy(ASource.ActiveClouds);
  SetLength(Result.Nodes, Length(ASource.Nodes));
  for LIndex := 0 to High(ASource.Nodes) do
  begin
    Result.Nodes[LIndex] := ASource.Nodes[LIndex];
    Result.Nodes[LIndex].Domain := Copy(ASource.Nodes[LIndex].Domain);
    Result.Nodes[LIndex].CloudDependencies :=
      Copy(ASource.Nodes[LIndex].CloudDependencies);
  end;
end;

function CopyServiceTurn(const ASource: TServiceTurn): TServiceTurn;
begin
  Result := ASource;
  Result.Graph := CopyReplyGraph(ASource.Graph);
  Result.SnapshotBytes := Copy(ASource.SnapshotBytes);
end;

procedure PutU8(const AStream: TStream; const AValue: Byte);
begin
  AStream.WriteByte(AValue);
end;

procedure PutBool(const AStream: TStream; const AValue: Boolean);
begin
  AStream.WriteByte(Byte(Ord(AValue)));
end;

procedure PutU32(const AStream: TStream; const AValue: Cardinal);
begin
  AStream.WriteByte(Byte(AValue and $FF));
  AStream.WriteByte(Byte((AValue shr 8) and $FF));
  AStream.WriteByte(Byte((AValue shr 16) and $FF));
  AStream.WriteByte(Byte((AValue shr 24) and $FF));
end;

procedure PutI32(const AStream: TStream; const AValue: Integer);
begin
  PutU32(AStream, Cardinal(AValue));
end;

procedure PutU64(const AStream: TStream; const AValue: QWord);
var
  LIndex: Integer;
begin
  for LIndex := 0 to 7 do
  begin
    AStream.WriteByte(Byte((AValue shr (LIndex * 8)) and $FF));
  end;
end;

procedure PutI64(const AStream: TStream; const AValue: Int64);
begin
  PutU64(AStream, QWord(AValue));
end;

procedure PutDouble(const AStream: TStream; const AValue: Double);
var
  LBits: TDoubleBits;
begin
  LBits.Value := AValue;
  PutU64(AStream, LBits.Bits);
end;

procedure PutRaw(const AStream: TStream; const AValue: RawByteString);
begin
  if Length(AValue) > CMaxStringBytes then
  begin
    raise ERangeError.Create('Service binary payload exceeds limit');
  end;
  PutU32(AStream, Cardinal(Length(AValue)));
  if Length(AValue) > 0 then
  begin
    AStream.WriteBuffer(AValue[1], Length(AValue));
  end;
end;

procedure PutStr(const AStream: TStream; const AValue: String);
begin
  PutRaw(AStream, UTF8Encode(AValue));
end;

procedure PutBytes(const AStream: TStream; const AValue: TBytes);
begin
  if Length(AValue) > CMaxStringBytes then
  begin
    raise ERangeError.Create('Service byte buffer exceeds limit');
  end;
  PutU32(AStream, Cardinal(Length(AValue)));
  if Length(AValue) > 0 then
  begin
    AStream.WriteBuffer(AValue[0], Length(AValue));
  end;
end;

procedure NeedBytes(const AStream: TStream; const ACount: Int64);
begin
  if (ACount < 0) or (AStream.Position > AStream.Size) or
      (ACount > AStream.Size - AStream.Position) then
  begin
    raise EReadError.Create('Truncated service state');
  end;
end;

function GetU8(const AStream: TStream): Byte;
begin
  NeedBytes(AStream, 1);
  Result := AStream.ReadByte;
end;

function GetBool(const AStream: TStream): Boolean;
var
  LVal: Byte;
begin
  LVal := GetU8(AStream);
  if LVal > 1 then
  begin
    raise EReadError.Create('Invalid boolean byte in service state');
  end;
  Result := LVal = 1;
end;

function GetU32(const AStream: TStream): Cardinal;
var
  LB0: Byte;
  LB1: Byte;
  LB2: Byte;
  LB3: Byte;
begin
  NeedBytes(AStream, 4);
  LB0 := AStream.ReadByte;
  LB1 := AStream.ReadByte;
  LB2 := AStream.ReadByte;
  LB3 := AStream.ReadByte;
  Result := Cardinal(LB0) or (Cardinal(LB1) shl 8) or
    (Cardinal(LB2) shl 16) or (Cardinal(LB3) shl 24);
end;

function GetI32(const AStream: TStream): Integer;
begin
  Result := Integer(GetU32(AStream));
end;

function GetU64(const AStream: TStream): QWord;
var
  LIndex: Integer;
begin
  NeedBytes(AStream, 8);
  Result := 0;
  for LIndex := 0 to 7 do
  begin
    Result := Result or (QWord(AStream.ReadByte) shl (LIndex * 8));
  end;
end;

function GetI64(const AStream: TStream): Int64;
begin
  Result := Int64(GetU64(AStream));
end;

function GetDouble(const AStream: TStream): Double;
var
  LBits: TDoubleBits;
begin
  LBits.Bits := GetU64(AStream);
  Result := LBits.Value;
end;

function GetCount(const AStream: TStream; const AMax: Cardinal;
  const AMinElemBytes: Integer): Integer;
var
  LCount: Cardinal;
  LRemain: Int64;
begin
  LCount := GetU32(AStream);
  LRemain := AStream.Size - AStream.Position;
  if (LCount > AMax) or (AMinElemBytes < 1) or
      (QWord(LCount) > QWord(LRemain div AMinElemBytes)) then
  begin
    raise EReadError.Create('Service collection count exceeds bound');
  end;
  Result := Integer(LCount);
end;

function GetRaw(const AStream: TStream): RawByteString;
var
  LLen: Cardinal;
begin
  LLen := GetU32(AStream);
  if LLen > CMaxStringBytes then
  begin
    raise EReadError.Create('Service binary payload exceeds limit');
  end;
  NeedBytes(AStream, LLen);
  SetLength(Result, LLen);
  if LLen > 0 then
  begin
    AStream.ReadBuffer(Result[1], LLen);
  end;
end;

function GetStr(const AStream: TStream): String;
begin
  Result := String(GetRaw(AStream));
end;

function GetBytes(const AStream: TStream): TBytes;
var
  LLen: Cardinal;
begin
  Result := nil;
  LLen := GetU32(AStream);
  if LLen > CMaxStringBytes then
  begin
    raise EReadError.Create('Service byte buffer exceeds limit');
  end;
  NeedBytes(AStream, LLen);
  SetLength(Result, LLen);
  if LLen > 0 then
  begin
    AStream.ReadBuffer(Result[0], LLen);
  end;
end;

procedure PutGenDiagnostics(const AStream: TStream;
  const ADiag: TGenerationDiagnostics);
begin
  PutBool(AStream, ADiag.SearchLimited);
  PutBool(AStream, ADiag.LookupLimited);
  PutBool(AStream, ADiag.LookupUnavailable);
  PutU8(AStream, Byte(Ord(ADiag.ReadStatus)));
  PutU8(AStream, Byte(Ord(ADiag.Budget)));
end;

function GetGenDiagnostics(const AStream: TStream): TGenerationDiagnostics;
var
  LVal: Byte;
begin
  Result := Default(TGenerationDiagnostics);
  Result.SearchLimited := GetBool(AStream);
  Result.LookupLimited := GetBool(AStream);
  Result.LookupUnavailable := GetBool(AStream);
  LVal := GetU8(AStream);
  if LVal > Ord(High(TReadStatus)) then
  begin
    raise EReadError.Create('Invalid read status in service state');
  end;
  Result.ReadStatus := TReadStatus(LVal);
  LVal := GetU8(AStream);
  if LVal > Ord(High(TGenerationBudget)) then
  begin
    raise EReadError.Create('Invalid generation budget in service state');
  end;
  Result.Budget := TGenerationBudget(LVal);
end;

procedure PutOptions(const AStream: TStream; const AOpt: TGenerationOptions);
begin
  PutU32(AStream, AOpt.Seed);
  PutI32(AStream, AOpt.MaxRounds);
  PutI32(AStream, AOpt.MaxBytes);
  PutI32(AStream, AOpt.MaxBacktracks);
  PutI32(AStream, AOpt.Lookup.Probes);
  PutI32(AStream, AOpt.Lookup.Islands);
  PutI32(AStream, AOpt.Lookup.Links);
  PutI32(AStream, AOpt.Lookup.Depth);
  PutU32(AStream, AOpt.Mask.FromId);
  PutU32(AStream, AOpt.Mask.ToId);
  PutBool(AStream, AOpt.CloudLookup.Enabled);
  PutI32(AStream, AOpt.CloudLookup.Probes);
  PutI32(AStream, AOpt.CloudLookup.Clouds);
  PutI32(AStream, AOpt.CloudLookup.Transitions);
  PutI32(AStream, AOpt.CloudLookup.MaxActiveStates);
  PutBool(AStream, AOpt.CloudLookup.UseSpatialBias);
  PutBool(AStream, AOpt.CloudLookup.UseInCollapse);
  PutBool(AStream, AOpt.CloudLookup.UseScoring);
  PutU32(AStream, AOpt.CloudMask.FromCloudId);
  PutU32(AStream, AOpt.CloudMask.ConditionCloudId);
  PutU32(AStream, AOpt.CloudMask.ToCloudId);
end;

function GenerationRequestSignature(const ABranchId, AParentTurnId, AParentGraphRef,
  AModelId, ARevisionId: String; const APrompt: RawByteString;
  const ARebindOnly: Boolean; const AOptions: TGenerationOptions): String;
var
  LBytes: TBytes;
  LStream: TMemoryStream;
begin
  { Preserve omitted selectors. The current branch tip can change before
    a retry and is deliberately absent from this caller-supplied identity. }
  LStream := TMemoryStream.Create;
  try
    PutStr(LStream, ABranchId);
    PutStr(LStream, AParentTurnId);
    PutStr(LStream, AParentGraphRef);
    PutStr(LStream, AModelId);
    PutStr(LStream, ARevisionId);
    PutRaw(LStream, APrompt);
    PutBool(LStream, ARebindOnly);
    PutOptions(LStream, AOptions);
    SetLength(LBytes, LStream.Size);
    LStream.Position := 0;
    LStream.ReadBuffer(LBytes[0], Length(LBytes));
    Result := ArgoSha256(LBytes);
  finally
    LStream.Free;
  end;
end;

function GetOptions(const AStream: TStream): TGenerationOptions;
begin
  Result := Default(TGenerationOptions);
  Result.Seed := GetU32(AStream);
  Result.MaxRounds := GetI32(AStream);
  Result.MaxBytes := GetI32(AStream);
  Result.MaxBacktracks := GetI32(AStream);
  Result.Lookup.Probes := GetI32(AStream);
  Result.Lookup.Islands := GetI32(AStream);
  Result.Lookup.Links := GetI32(AStream);
  Result.Lookup.Depth := GetI32(AStream);
  Result.Mask.FromId := GetU32(AStream);
  Result.Mask.ToId := GetU32(AStream);
  Result.CloudLookup.Enabled := GetBool(AStream);
  Result.CloudLookup.Probes := GetI32(AStream);
  Result.CloudLookup.Clouds := GetI32(AStream);
  Result.CloudLookup.Transitions := GetI32(AStream);
  Result.CloudLookup.MaxActiveStates := GetI32(AStream);
  Result.CloudLookup.UseSpatialBias := GetBool(AStream);
  Result.CloudLookup.UseInCollapse := GetBool(AStream);
  Result.CloudLookup.UseScoring := GetBool(AStream);
  Result.CloudMask.FromCloudId := GetU32(AStream);
  Result.CloudMask.ConditionCloudId := GetU32(AStream);
  Result.CloudMask.ToCloudId := GetU32(AStream);
end;

procedure PutGraph(const AStream: TStream; const AGraph: TReplyGraph);
var
  LIndex: Integer;
  LSub: Integer;
begin
  PutStr(AStream, AGraph.ModelId);
  PutStr(AStream, AGraph.Revision);
  PutRaw(AStream, AGraph.Output);
  PutU8(AStream, Byte(Ord(AGraph.Reason)));
  PutBool(AStream, AGraph.HasCandidate);
  PutDouble(AStream, AGraph.Uncertainty);
  PutI32(AStream, AGraph.Rounds);
  PutI32(AStream, AGraph.Reopened);
  PutI32(AStream, AGraph.Reads);
  PutI32(AStream, AGraph.Unresolved);
  PutGenDiagnostics(AStream, AGraph.Diagnostics);
  PutI32(AStream, AGraph.CloudReads);
  PutBool(AStream, AGraph.CloudLimited);
  PutU32(AStream, Cardinal(Length(AGraph.ActiveClouds)));
  for LIndex := 0 to High(AGraph.ActiveClouds) do
  begin
    PutU32(AStream, AGraph.ActiveClouds[LIndex]);
  end;
  PutU32(AStream, Cardinal(Length(AGraph.Nodes)));
  for LIndex := 0 to High(AGraph.Nodes) do
  begin
    PutI32(AStream, AGraph.Nodes[LIndex].Parent);
    PutRaw(AStream, AGraph.Nodes[LIndex].Cue);
    PutRaw(AStream, AGraph.Nodes[LIndex].Given);
    PutU32(AStream, AGraph.Nodes[LIndex].Source);
    PutU32(AStream, AGraph.Nodes[LIndex].Target);
    PutU32(AStream, Cardinal(Length(AGraph.Nodes[LIndex].Domain)));
    for LSub := 0 to High(AGraph.Nodes[LIndex].Domain) do
    begin
      PutRaw(AStream, AGraph.Nodes[LIndex].Domain[LSub]);
    end;
    PutRaw(AStream, AGraph.Nodes[LIndex].Value);
    PutDouble(AStream, AGraph.Nodes[LIndex].Strength);
    PutDouble(AStream, AGraph.Nodes[LIndex].StopChance);
    PutBool(AStream, AGraph.Nodes[LIndex].Open);
    PutU32(AStream, AGraph.Nodes[LIndex].CloudId);
    PutU32(AStream, AGraph.Nodes[LIndex].PriorCloudId);
    PutU32(AStream, Cardinal(Length(AGraph.Nodes[LIndex].CloudDependencies)));
    for LSub := 0 to High(AGraph.Nodes[LIndex].CloudDependencies) do
    begin
      PutU32(AStream, AGraph.Nodes[LIndex].CloudDependencies[LSub]);
    end;
  end;
end;

function GetGraph(const AStream: TStream): TReplyGraph;
var
  LIndex: Integer;
  LSub: Integer;
  LVal: Byte;
begin
  Result := Default(TReplyGraph);
  Result.ModelId := GetStr(AStream);
  Result.Revision := GetStr(AStream);
  Result.Output := GetRaw(AStream);
  LVal := GetU8(AStream);
  if LVal > Ord(High(TGenerationReason)) then
  begin
    raise EReadError.Create('Invalid generation reason in service state');
  end;
  Result.Reason := TGenerationReason(LVal);
  Result.HasCandidate := GetBool(AStream);
  Result.Uncertainty := GetDouble(AStream);
  Result.Rounds := GetI32(AStream);
  Result.Reopened := GetI32(AStream);
  Result.Reads := GetI32(AStream);
  Result.Unresolved := GetI32(AStream);
  Result.Diagnostics := GetGenDiagnostics(AStream);
  Result.CloudReads := GetI32(AStream);
  Result.CloudLimited := GetBool(AStream);
  SetLength(Result.ActiveClouds,
    GetCount(AStream, MaximumContextActiveClouds, 4));
  for LIndex := 0 to High(Result.ActiveClouds) do
  begin
    Result.ActiveClouds[LIndex] := GetU32(AStream);
  end;
  SetLength(Result.Nodes, GetCount(AStream, MaximumContextNodes, 40));
  for LIndex := 0 to High(Result.Nodes) do
  begin
    Result.Nodes[LIndex].Parent := GetI32(AStream);
    Result.Nodes[LIndex].Cue := GetRaw(AStream);
    Result.Nodes[LIndex].Given := GetRaw(AStream);
    Result.Nodes[LIndex].Source := GetU32(AStream);
    Result.Nodes[LIndex].Target := GetU32(AStream);
    SetLength(Result.Nodes[LIndex].Domain,
      GetCount(AStream, MaximumContextNodes, 4));
    for LSub := 0 to High(Result.Nodes[LIndex].Domain) do
    begin
      Result.Nodes[LIndex].Domain[LSub] := GetRaw(AStream);
    end;
    Result.Nodes[LIndex].Value := GetRaw(AStream);
    Result.Nodes[LIndex].Strength := GetDouble(AStream);
    Result.Nodes[LIndex].StopChance := GetDouble(AStream);
    Result.Nodes[LIndex].Open := GetBool(AStream);
    Result.Nodes[LIndex].CloudId := GetU32(AStream);
    Result.Nodes[LIndex].PriorCloudId := GetU32(AStream);
    SetLength(Result.Nodes[LIndex].CloudDependencies,
      GetCount(AStream, MaximumContextCloudDependencies, 4));
    for LSub := 0 to High(Result.Nodes[LIndex].CloudDependencies) do
    begin
      Result.Nodes[LIndex].CloudDependencies[LSub] := GetU32(AStream);
    end;
  end;
end;

procedure PutContextDiag(const AStream: TStream;
  const ADiag: TContextDiagnostic);
begin
  PutU8(AStream, Byte(Ord(ADiag.Status)));
  PutStr(AStream, ADiag.Message);
  PutBool(AStream, ADiag.Rebound);
  PutBool(AStream, ADiag.NeutralRebind);
  PutStr(AStream, ADiag.RetryReference);
  PutU8(AStream, Byte(Ord(ADiag.GenerationReason)));
  PutGenDiagnostics(AStream, ADiag.Generation);
end;

function GetContextDiag(const AStream: TStream): TContextDiagnostic;
var
  LVal: Byte;
begin
  Result := Default(TContextDiagnostic);
  LVal := GetU8(AStream);
  if LVal > Ord(High(TContextStatus)) then
  begin
    raise EReadError.Create('Invalid context status in service state');
  end;
  Result.Status := TContextStatus(LVal);
  Result.Message := GetStr(AStream);
  Result.Rebound := GetBool(AStream);
  Result.NeutralRebind := GetBool(AStream);
  Result.RetryReference := GetStr(AStream);
  LVal := GetU8(AStream);
  if LVal > Ord(High(TGenerationReason)) then
  begin
    raise EReadError.Create('Invalid diagnostic reason in service state');
  end;
  Result.GenerationReason := TGenerationReason(LVal);
  Result.Generation := GetGenDiagnostics(AStream);
end;

constructor TMuseServiceStore.Create(const AServiceRoot: String);
begin
  inherited Create;
  FServiceRoot := ExpandFileName(AServiceRoot);
  FFailNextTurnCommit := False;
end;

function TMuseServiceStore.LeasePath: String;
begin
  Result := CombinePath(FServiceRoot, 'service.lease');
end;

function TMuseServiceStore.StatePath: String;
begin
  Result := CombinePath(FServiceRoot, 'service.state');
end;

function TMuseServiceStore.LoadStateUnlocked(out AState: TStateData;
  out AError: String): TServiceStoreStatus;
var
  LActualDigest: String;
  LBytes: TBytes;
  LExpectedDigest: String;
  LFile: TFileStream;
  LFormatVersion: Cardinal;
  LIndex: Integer;
  LMagic: RawByteString;
  LPayload: TBytes;
  LRoleByte: Byte;
  LStream: TMemoryStream;
begin
  AState := Default(TStateData);
  AState.NextAccountId := 1;
  AState.NextBranchSeq := 1;
  AState.NextTurnSeq := 1;
  AError := '';
  if DirectoryExists(StatePath) then
  begin
    AError := 'Service state path is a directory';
    Exit(sssDamaged);
  end;
  if not FileExists(StatePath) then
  begin
    Exit(sssOk);
  end;
  try
    LFile := TFileStream.Create(StatePath, fmOpenRead or fmShareDenyWrite);
    try
      if (LFile.Size < 12 + CSha256HexBytes) or
          (LFile.Size > CMaxStateBytes) then
      begin
        AError := 'Service state file size is invalid';
        Exit(sssDamaged);
      end;
      SetLength(LBytes, LFile.Size);
      LFile.ReadBuffer(LBytes[0], LFile.Size);
    finally
      LFile.Free;
    end;
  except
    on Exception do
    begin
      AError := 'Could not read service state';
      Exit(sssUnavailable);
    end;
  end;
  LPayload := Copy(LBytes, 0, Length(LBytes) - CSha256HexBytes);
  SetLength(LExpectedDigest, CSha256HexBytes);
  Move(LBytes[Length(LBytes) - CSha256HexBytes], LExpectedDigest[1],
    CSha256HexBytes);
  LActualDigest := ArgoSha256(LPayload);
  if LActualDigest <> LExpectedDigest then
  begin
    AError := 'Service state failed SHA-256 verification';
    Exit(sssDamaged);
  end;

  LStream := TMemoryStream.Create;
  try
    if Length(LPayload) > 0 then
    begin
      LStream.WriteBuffer(LPayload[0], Length(LPayload));
    end;
    LStream.Position := 0;
    try
      NeedBytes(LStream, 8);
      SetLength(LMagic, 8);
      LStream.ReadBuffer(LMagic[1], 8);
      if LMagic <> CStoreMagic then
      begin
        AError := 'Unexpected service state magic';
        Exit(sssDamaged);
      end;
      LFormatVersion := GetU32(LStream);
      if (LFormatVersion <> 1) and (LFormatVersion <> ServiceStoreFormatVersion) then
      begin
        AError := 'Unsupported service state format version';
        Exit(sssDamaged);
      end;
      AState.NextAccountId := GetU64(LStream);
      AState.NextBranchSeq := GetU64(LStream);
      AState.NextTurnSeq := GetU64(LStream);

      SetLength(AState.Accounts,
        GetCount(LStream, CMaxCollectionItems, 30));
      for LIndex := 0 to High(AState.Accounts) do
      begin
        AState.Accounts[LIndex].Id := GetU64(LStream);
        AState.Accounts[LIndex].Username := GetStr(LStream);
        LRoleByte := GetU8(LStream);
        if LRoleByte > Ord(High(TServiceRole)) then
        begin
          raise EReadError.Create('Invalid role in service state');
        end;
        AState.Accounts[LIndex].Role := TServiceRole(LRoleByte);
        AState.Accounts[LIndex].Enabled := GetBool(LStream);
        AState.Accounts[LIndex].PasswordHash := GetStr(LStream);
        AState.Accounts[LIndex].SessionEpoch := GetU64(LStream);
        AState.Accounts[LIndex].CreatedUtc := GetI64(LStream);
      end;

      SetLength(AState.Sessions,
        GetCount(LStream, CMaxCollectionItems, 25));
      for LIndex := 0 to High(AState.Sessions) do
      begin
        AState.Sessions[LIndex].TokenDigest := GetStr(LStream);
        AState.Sessions[LIndex].UserId := GetU64(LStream);
        AState.Sessions[LIndex].Epoch := GetU64(LStream);
        AState.Sessions[LIndex].Revoked := GetBool(LStream);
        AState.Sessions[LIndex].CreatedUtc := GetI64(LStream);
      end;

      SetLength(AState.Models,
        GetCount(LStream, CMaxCollectionItems, 20));
      for LIndex := 0 to High(AState.Models) do
      begin
        AState.Models[LIndex].ModelId := GetStr(LStream);
        AState.Models[LIndex].ManagerRoot := GetStr(LStream);
        AState.Models[LIndex].ArgoRoot := GetStr(LStream);
        AState.Models[LIndex].RegisteredUtc := GetI64(LStream);
      end;

      SetLength(AState.Branches,
        GetCount(LStream, CMaxCollectionItems, 30));
      for LIndex := 0 to High(AState.Branches) do
      begin
        AState.Branches[LIndex].BranchId := GetStr(LStream);
        AState.Branches[LIndex].OwnerUserId := GetU64(LStream);
        AState.Branches[LIndex].ModelId := GetStr(LStream);
        AState.Branches[LIndex].RevisionId := GetStr(LStream);
        AState.Branches[LIndex].TipTurnId := GetStr(LStream);
        AState.Branches[LIndex].CreatedUtc := GetI64(LStream);
      end;

      SetLength(AState.Turns,
        GetCount(LStream, CMaxCollectionItems, 64));
      for LIndex := 0 to High(AState.Turns) do
      begin
        AState.Turns[LIndex].TurnId := GetStr(LStream);
        AState.Turns[LIndex].OwnerUserId := GetU64(LStream);
        AState.Turns[LIndex].BranchId := GetStr(LStream);
        AState.Turns[LIndex].ParentTurnId := GetStr(LStream);
        AState.Turns[LIndex].RequestId := GetStr(LStream);
        if LFormatVersion >= 2 then
        begin
          AState.Turns[LIndex].RequestSignature := GetStr(LStream);
        end;
        AState.Turns[LIndex].ModelId := GetStr(LStream);
        AState.Turns[LIndex].RevisionId := GetStr(LStream);
        AState.Turns[LIndex].PromptBytes := GetRaw(LStream);
        AState.Turns[LIndex].ReplyBytes := GetRaw(LStream);
        AState.Turns[LIndex].Graph := GetGraph(LStream);
        AState.Turns[LIndex].Options := GetOptions(LStream);
        AState.Turns[LIndex].Diagnostic := GetContextDiag(LStream);
        AState.Turns[LIndex].HasSnapshot := GetBool(LStream);
        AState.Turns[LIndex].ImportedCheckpoint := GetBool(LStream);
        AState.Turns[LIndex].SnapshotVersion := GetI32(LStream);
        AState.Turns[LIndex].SnapshotRef := GetStr(LStream);
        AState.Turns[LIndex].ParentSnapshotRef := GetStr(LStream);
        AState.Turns[LIndex].SnapshotBytes := GetBytes(LStream);
        AState.Turns[LIndex].CreatedUtc := GetI64(LStream);
      end;

      if LStream.Position <> LStream.Size then
      begin
        raise EReadError.Create('Trailing bytes in service state');
      end;
      Result := sssOk;
    except
      on LException: Exception do
      begin
        AState := Default(TStateData);
        AError := LException.Message;
        Result := sssDamaged;
      end;
    end;
  finally
    LStream.Free;
  end;
end;

function TMuseServiceStore.SaveStateUnlocked(const AState: TStateData;
  out AError: String): TServiceStoreStatus;
var
  LDigest: RawByteString;
  LFile: TFileStream;
  LGuid: TGuid;
  LIndex: Integer;
  LPayload: TBytes;
  LStream: TMemoryStream;
  LTempPath: String;
begin
  AError := '';
  LTempPath := '';
  if not ForceDirectories(NativePath(FServiceRoot)) then
  begin
    AError := 'Could not create service state directory';
    Exit(sssUnavailable);
  end;
  LStream := TMemoryStream.Create;
  try
    try
      LStream.WriteBuffer(CStoreMagic[1], 8);
      if (Length(AState.Accounts) > CMaxCollectionItems) or
        (Length(AState.Sessions) > CMaxCollectionItems) or
        (Length(AState.Models) > CMaxCollectionItems) or
        (Length(AState.Branches) > CMaxCollectionItems) or
        (Length(AState.Turns) > CMaxCollectionItems) then
      begin
        AError := 'Service state collection limit reached';
        Exit(sssUnavailable);
      end;
      PutU32(LStream, ServiceStoreFormatVersion);
      PutU64(LStream, AState.NextAccountId);
      PutU64(LStream, AState.NextBranchSeq);
      PutU64(LStream, AState.NextTurnSeq);

      PutU32(LStream, Cardinal(Length(AState.Accounts)));
      for LIndex := 0 to High(AState.Accounts) do
      begin
        PutU64(LStream, AState.Accounts[LIndex].Id);
        PutStr(LStream, AState.Accounts[LIndex].Username);
        PutU8(LStream, Byte(Ord(AState.Accounts[LIndex].Role)));
        PutBool(LStream, AState.Accounts[LIndex].Enabled);
        PutStr(LStream, AState.Accounts[LIndex].PasswordHash);
        PutU64(LStream, AState.Accounts[LIndex].SessionEpoch);
        PutI64(LStream, AState.Accounts[LIndex].CreatedUtc);
      end;

      PutU32(LStream, Cardinal(Length(AState.Sessions)));
      for LIndex := 0 to High(AState.Sessions) do
      begin
        PutStr(LStream, AState.Sessions[LIndex].TokenDigest);
        PutU64(LStream, AState.Sessions[LIndex].UserId);
        PutU64(LStream, AState.Sessions[LIndex].Epoch);
        PutBool(LStream, AState.Sessions[LIndex].Revoked);
        PutI64(LStream, AState.Sessions[LIndex].CreatedUtc);
      end;

      PutU32(LStream, Cardinal(Length(AState.Models)));
      for LIndex := 0 to High(AState.Models) do
      begin
        PutStr(LStream, AState.Models[LIndex].ModelId);
        PutStr(LStream, AState.Models[LIndex].ManagerRoot);
        PutStr(LStream, AState.Models[LIndex].ArgoRoot);
        PutI64(LStream, AState.Models[LIndex].RegisteredUtc);
      end;

      PutU32(LStream, Cardinal(Length(AState.Branches)));
      for LIndex := 0 to High(AState.Branches) do
      begin
        PutStr(LStream, AState.Branches[LIndex].BranchId);
        PutU64(LStream, AState.Branches[LIndex].OwnerUserId);
        PutStr(LStream, AState.Branches[LIndex].ModelId);
        PutStr(LStream, AState.Branches[LIndex].RevisionId);
        PutStr(LStream, AState.Branches[LIndex].TipTurnId);
        PutI64(LStream, AState.Branches[LIndex].CreatedUtc);
      end;

      PutU32(LStream, Cardinal(Length(AState.Turns)));
      for LIndex := 0 to High(AState.Turns) do
      begin
        PutStr(LStream, AState.Turns[LIndex].TurnId);
        PutU64(LStream, AState.Turns[LIndex].OwnerUserId);
        PutStr(LStream, AState.Turns[LIndex].BranchId);
        PutStr(LStream, AState.Turns[LIndex].ParentTurnId);
        PutStr(LStream, AState.Turns[LIndex].RequestId);
        PutStr(LStream, AState.Turns[LIndex].RequestSignature);
        PutStr(LStream, AState.Turns[LIndex].ModelId);
        PutStr(LStream, AState.Turns[LIndex].RevisionId);
        PutRaw(LStream, AState.Turns[LIndex].PromptBytes);
        PutRaw(LStream, AState.Turns[LIndex].ReplyBytes);
        PutGraph(LStream, AState.Turns[LIndex].Graph);
        PutOptions(LStream, AState.Turns[LIndex].Options);
        PutContextDiag(LStream, AState.Turns[LIndex].Diagnostic);
        PutBool(LStream, AState.Turns[LIndex].HasSnapshot);
        PutBool(LStream, AState.Turns[LIndex].ImportedCheckpoint);
        PutI32(LStream, AState.Turns[LIndex].SnapshotVersion);
        PutStr(LStream, AState.Turns[LIndex].SnapshotRef);
        PutStr(LStream, AState.Turns[LIndex].ParentSnapshotRef);
        PutBytes(LStream, AState.Turns[LIndex].SnapshotBytes);
        PutI64(LStream, AState.Turns[LIndex].CreatedUtc);
      end;

      if LStream.Size > CMaxStateBytes - CSha256HexBytes then
      begin
        AError := 'Service state size limit reached';
        Exit(sssUnavailable);
      end;
      SetLength(LPayload, LStream.Size);
      if LStream.Size > 0 then
      begin
        Move(LStream.Memory^, LPayload[0], LStream.Size);
      end;
      LDigest := RawByteString(ArgoSha256(LPayload));

      CreateGUID(LGuid);
      LTempPath := StatePath + '.tmp-' + GUIDToString(LGuid);
      LFile := TFileStream.Create(LTempPath, fmCreate);
      try
        if Length(LPayload) > 0 then
        begin
          LFile.WriteBuffer(LPayload[0], Length(LPayload));
        end;
        LFile.WriteBuffer(LDigest[1], Length(LDigest));
        if not FileFlush(LFile.Handle) then
        begin
          raise EWriteError.Create('Could not flush service state file');
        end;
      finally
        LFile.Free;
      end;
      if not ReplaceFileAtomic(LTempPath, StatePath) then
      begin
        raise EWriteError.Create('Could not atomically replace service state');
      end;
      LTempPath := '';
      Result := sssOk;
    except
      on Exception do
      begin
        if (LTempPath <> '') and FileExists(LTempPath) then
        begin
          SysUtils.DeleteFile(LTempPath);
        end;
        AError := 'Could not persist service state';
        Result := sssUnavailable;
      end;
    end;
  finally
    LStream.Free;
  end;
end;

function AcquireStoreLease(const ARoot, ALeasePath: String;
  const AMode: TLeaseMode; out ALease: TLifecycleLease;
  out AError: String): Boolean;
begin
  if not ForceDirectories(NativePath(ARoot)) then
  begin
    AError := 'Could not create service root directory';
    Exit(False);
  end;
  Result := AcquireLifecycleLease(ALeasePath, AMode, CLeaseTimeoutMs,
    ALease, AError);
end;

function TMuseServiceStore.BootstrapAdmin(const AUsername,
  APasswordHash: String; out AAccount: TServiceAccount;
  out AError: String): TServiceStoreStatus;
var
  LLease: TLifecycleLease;
  LState: TStateData;
begin
  AAccount := Default(TServiceAccount);
  AError := '';
  if (not IsArgoIdentifier(AUsername)) or (APasswordHash = '') then
  begin
    AError := 'Invalid bootstrap administrator username or password hash';
    Exit(sssInvalid);
  end;
  if not AcquireStoreLease(FServiceRoot, LeasePath, lmExclusive, LLease,
      AError) then
  begin
    Exit(sssUnavailable);
  end;
  try
    Result := LoadStateUnlocked(LState, AError);
    if Result <> sssOk then
    begin
      Exit;
    end;
    if Length(LState.Accounts) > 0 then
    begin
      AError := 'Administrator bootstrap has already been completed';
      Exit(sssConflict);
    end;
    AAccount.Id := LState.NextAccountId;
    Inc(LState.NextAccountId);
    AAccount.Username := AUsername;
    AAccount.Role := srAdmin;
    AAccount.Enabled := True;
    AAccount.PasswordHash := APasswordHash;
    AAccount.SessionEpoch := 1;
    AAccount.CreatedUtc := NowUtcSeconds;
    SetLength(LState.Accounts, 1);
    LState.Accounts[0] := AAccount;
    Result := SaveStateUnlocked(LState, AError);
  finally
    LLease.Free;
  end;
end;

function TMuseServiceStore.CreateAccount(const AUsername,
  APasswordHash: String; const ARole: TServiceRole;
  out AAccount: TServiceAccount; out AError: String): TServiceStoreStatus;
var
  LIndex: Integer;
  LLease: TLifecycleLease;
  LState: TStateData;
begin
  AAccount := Default(TServiceAccount);
  AError := '';
  if (not IsArgoIdentifier(AUsername)) or (APasswordHash = '') then
  begin
    AError := 'Invalid account username or password hash';
    Exit(sssInvalid);
  end;
  if not AcquireStoreLease(FServiceRoot, LeasePath, lmExclusive, LLease,
      AError) then
  begin
    Exit(sssUnavailable);
  end;
  try
    Result := LoadStateUnlocked(LState, AError);
    if Result <> sssOk then
    begin
      Exit;
    end;
    for LIndex := 0 to High(LState.Accounts) do
    begin
      if LState.Accounts[LIndex].Username = AUsername then
      begin
        AError := 'Account already exists';
        Exit(sssConflict);
      end;
    end;
    AAccount.Id := LState.NextAccountId;
    Inc(LState.NextAccountId);
    AAccount.Username := AUsername;
    AAccount.Role := ARole;
    AAccount.Enabled := True;
    AAccount.PasswordHash := APasswordHash;
    AAccount.SessionEpoch := 1;
    AAccount.CreatedUtc := NowUtcSeconds;
    SetLength(LState.Accounts, Length(LState.Accounts) + 1);
    LState.Accounts[High(LState.Accounts)] := AAccount;
    Result := SaveStateUnlocked(LState, AError);
  finally
    LLease.Free;
  end;
end;

function TMuseServiceStore.FindAccountByUsername(const AUsername: String;
  out AAccount: TServiceAccount; out AError: String): TServiceStoreStatus;
var
  LIndex: Integer;
  LLease: TLifecycleLease;
  LState: TStateData;
begin
  AAccount := Default(TServiceAccount);
  AError := '';
  if not AcquireStoreLease(FServiceRoot, LeasePath, lmShared, LLease,
      AError) then
  begin
    Exit(sssUnavailable);
  end;
  try
    Result := LoadStateUnlocked(LState, AError);
    if Result <> sssOk then
    begin
      Exit;
    end;
    for LIndex := 0 to High(LState.Accounts) do
    begin
      if LState.Accounts[LIndex].Username = AUsername then
      begin
        AAccount := LState.Accounts[LIndex];
        Exit(sssOk);
      end;
    end;
    AError := 'Account not found';
    Result := sssNotFound;
  finally
    LLease.Free;
  end;
end;

function TMuseServiceStore.FindAccountById(const AUserId: QWord;
  out AAccount: TServiceAccount; out AError: String): TServiceStoreStatus;
var
  LIndex: Integer;
  LLease: TLifecycleLease;
  LState: TStateData;
begin
  AAccount := Default(TServiceAccount);
  AError := '';
  if not AcquireStoreLease(FServiceRoot, LeasePath, lmShared, LLease,
      AError) then
  begin
    Exit(sssUnavailable);
  end;
  try
    Result := LoadStateUnlocked(LState, AError);
    if Result <> sssOk then
    begin
      Exit;
    end;
    for LIndex := 0 to High(LState.Accounts) do
    begin
      if LState.Accounts[LIndex].Id = AUserId then
      begin
        AAccount := LState.Accounts[LIndex];
        Exit(sssOk);
      end;
    end;
    AError := 'Account not found';
    Result := sssNotFound;
  finally
    LLease.Free;
  end;
end;

function TMuseServiceStore.ListAccounts(out AAccounts: TServiceAccounts;
  out AError: String): TServiceStoreStatus;
var
  LLease: TLifecycleLease;
  LState: TStateData;
begin
  AAccounts := nil;
  AError := '';
  if not AcquireStoreLease(FServiceRoot, LeasePath, lmShared, LLease,
      AError) then
  begin
    Exit(sssUnavailable);
  end;
  try
    Result := LoadStateUnlocked(LState, AError);
    if Result = sssOk then
    begin
      AAccounts := Copy(LState.Accounts);
    end;
  finally
    LLease.Free;
  end;
end;

function TMuseServiceStore.UpdateAccountPassword(const AUsername,
  ANewHash: String; out AAccount: TServiceAccount;
  out AError: String): TServiceStoreStatus;
var
  LIndex: Integer;
  LLease: TLifecycleLease;
  LState: TStateData;
begin
  AAccount := Default(TServiceAccount);
  AError := '';
  if ANewHash = '' then
  begin
    AError := 'New password hash must not be empty';
    Exit(sssInvalid);
  end;
  if not AcquireStoreLease(FServiceRoot, LeasePath, lmExclusive, LLease,
      AError) then
  begin
    Exit(sssUnavailable);
  end;
  try
    Result := LoadStateUnlocked(LState, AError);
    if Result <> sssOk then
    begin
      Exit;
    end;
    for LIndex := 0 to High(LState.Accounts) do
    begin
      if LState.Accounts[LIndex].Username = AUsername then
      begin
        LState.Accounts[LIndex].PasswordHash := ANewHash;
        Inc(LState.Accounts[LIndex].SessionEpoch);
        AAccount := LState.Accounts[LIndex];
        Exit(SaveStateUnlocked(LState, AError));
      end;
    end;
    AError := 'Account not found';
    Result := sssNotFound;
  finally
    LLease.Free;
  end;
end;

function TMuseServiceStore.UpdateAccountRole(const AUsername: String;
  const ANewRole: TServiceRole; out AAccount: TServiceAccount;
  out AError: String): TServiceStoreStatus;
var
  LIndex: Integer;
  LLease: TLifecycleLease;
  LState: TStateData;
begin
  AAccount := Default(TServiceAccount);
  AError := '';
  if not AcquireStoreLease(FServiceRoot, LeasePath, lmExclusive, LLease,
      AError) then
  begin
    Exit(sssUnavailable);
  end;
  try
    Result := LoadStateUnlocked(LState, AError);
    if Result <> sssOk then
    begin
      Exit;
    end;
    for LIndex := 0 to High(LState.Accounts) do
    begin
      if LState.Accounts[LIndex].Username = AUsername then
      begin
        LState.Accounts[LIndex].Role := ANewRole;
        Inc(LState.Accounts[LIndex].SessionEpoch);
        AAccount := LState.Accounts[LIndex];
        Exit(SaveStateUnlocked(LState, AError));
      end;
    end;
    AError := 'Account not found';
    Result := sssNotFound;
  finally
    LLease.Free;
  end;
end;

function TMuseServiceStore.UpdateAccountEnabled(const AUsername: String;
  const AEnabled: Boolean; out AAccount: TServiceAccount;
  out AError: String): TServiceStoreStatus;
var
  LIndex: Integer;
  LLease: TLifecycleLease;
  LState: TStateData;
begin
  AAccount := Default(TServiceAccount);
  AError := '';
  if not AcquireStoreLease(FServiceRoot, LeasePath, lmExclusive, LLease,
      AError) then
  begin
    Exit(sssUnavailable);
  end;
  try
    Result := LoadStateUnlocked(LState, AError);
    if Result <> sssOk then
    begin
      Exit;
    end;
    for LIndex := 0 to High(LState.Accounts) do
    begin
      if LState.Accounts[LIndex].Username = AUsername then
      begin
        LState.Accounts[LIndex].Enabled := AEnabled;
        Inc(LState.Accounts[LIndex].SessionEpoch);
        AAccount := LState.Accounts[LIndex];
        Exit(SaveStateUnlocked(LState, AError));
      end;
    end;
    AError := 'Account not found';
    Result := sssNotFound;
  finally
    LLease.Free;
  end;
end;

function TMuseServiceStore.CreateSession(const AUserId, AEpoch: QWord;
  const ATokenDigest: String; out AError: String): TServiceStoreStatus;
var
  LLease: TLifecycleLease;
  LSession: TServiceSession;
  LState: TStateData;
begin
  AError := '';
  if ATokenDigest = '' then
  begin
    AError := 'Session token digest must not be empty';
    Exit(sssInvalid);
  end;
  if not AcquireStoreLease(FServiceRoot, LeasePath, lmExclusive, LLease,
      AError) then
  begin
    Exit(sssUnavailable);
  end;
  try
    Result := LoadStateUnlocked(LState, AError);
    if Result <> sssOk then
    begin
      Exit;
    end;
    LSession.TokenDigest := ATokenDigest;
    LSession.UserId := AUserId;
    LSession.Epoch := AEpoch;
    LSession.Revoked := False;
    LSession.CreatedUtc := NowUtcSeconds;
    SetLength(LState.Sessions, Length(LState.Sessions) + 1);
    LState.Sessions[High(LState.Sessions)] := LSession;
    Result := SaveStateUnlocked(LState, AError);
  finally
    LLease.Free;
  end;
end;

function TMuseServiceStore.ValidateSession(const ATokenDigest: String;
  out AAccount: TServiceAccount; out AError: String): TServiceStoreStatus;
var
  LAccIdx: Integer;
  LIndex: Integer;
  LLease: TLifecycleLease;
  LState: TStateData;
begin
  AAccount := Default(TServiceAccount);
  AError := '';
  if ATokenDigest = '' then
  begin
    AError := 'Missing session token';
    Exit(sssNotFound);
  end;
  if not AcquireStoreLease(FServiceRoot, LeasePath, lmShared, LLease,
      AError) then
  begin
    Exit(sssUnavailable);
  end;
  try
    Result := LoadStateUnlocked(LState, AError);
    if Result <> sssOk then
    begin
      Exit;
    end;
    for LIndex := 0 to High(LState.Sessions) do
    begin
      if LState.Sessions[LIndex].TokenDigest = ATokenDigest then
      begin
        if LState.Sessions[LIndex].Revoked then
        begin
          AError := 'Session has been signed out';
          Exit(sssNotFound);
        end;
        for LAccIdx := 0 to High(LState.Accounts) do
        begin
          if LState.Accounts[LAccIdx].Id = LState.Sessions[LIndex].UserId then
          begin
            if (not LState.Accounts[LAccIdx].Enabled) or
                (LState.Accounts[LAccIdx].SessionEpoch <>
                LState.Sessions[LIndex].Epoch) then
            begin
              AError := 'Session is no longer valid';
              Exit(sssNotFound);
            end;
            AAccount := LState.Accounts[LAccIdx];
            Exit(sssOk);
          end;
        end;
        AError := 'Session account not found';
        Exit(sssNotFound);
      end;
    end;
    AError := 'Session not found';
    Result := sssNotFound;
  finally
    LLease.Free;
  end;
end;

function TMuseServiceStore.RevokeSession(const ATokenDigest: String;
  out AError: String): TServiceStoreStatus;
var
  LIndex: Integer;
  LLease: TLifecycleLease;
  LState: TStateData;
begin
  AError := '';
  if ATokenDigest = '' then
  begin
    AError := 'Missing session token';
    Exit(sssNotFound);
  end;
  if not AcquireStoreLease(FServiceRoot, LeasePath, lmExclusive, LLease,
      AError) then
  begin
    Exit(sssUnavailable);
  end;
  try
    Result := LoadStateUnlocked(LState, AError);
    if Result <> sssOk then
    begin
      Exit;
    end;
    for LIndex := 0 to High(LState.Sessions) do
    begin
      if LState.Sessions[LIndex].TokenDigest = ATokenDigest then
      begin
        LState.Sessions[LIndex].Revoked := True;
        Exit(SaveStateUnlocked(LState, AError));
      end;
    end;
    AError := 'Session not found';
    Result := sssNotFound;
  finally
    LLease.Free;
  end;
end;

function TMuseServiceStore.RegisterModel(const AModelId, AManagerRoot,
  AArgoRoot: String; out AError: String): TServiceStoreStatus;
var
  LIndex: Integer;
  LLease: TLifecycleLease;
  LModel: TServiceModel;
  LState: TStateData;
begin
  AError := '';
  if (not IsArgoIdentifier(AModelId)) or (Trim(AArgoRoot) = '') then
  begin
    AError := 'Invalid model registration parameters';
    Exit(sssInvalid);
  end;
  if not AcquireStoreLease(FServiceRoot, LeasePath, lmExclusive, LLease,
      AError) then
  begin
    Exit(sssUnavailable);
  end;
  try
    Result := LoadStateUnlocked(LState, AError);
    if Result <> sssOk then
    begin
      Exit;
    end;
    for LIndex := 0 to High(LState.Models) do
    begin
      if LState.Models[LIndex].ModelId = AModelId then
      begin
        AError := 'Model is already registered';
        Exit(sssConflict);
      end;
    end;
    LModel.ModelId := AModelId;
    if Trim(AManagerRoot) <> '' then
    begin
      LModel.ManagerRoot := ExpandFileName(AManagerRoot);
    end
    else
    begin
      LModel.ManagerRoot := ExpandFileName(AArgoRoot);
    end;
    LModel.ArgoRoot := ExpandFileName(AArgoRoot);
    LModel.RegisteredUtc := NowUtcSeconds;
    SetLength(LState.Models, Length(LState.Models) + 1);
    LState.Models[High(LState.Models)] := LModel;
    Result := SaveStateUnlocked(LState, AError);
  finally
    LLease.Free;
  end;
end;

function TMuseServiceStore.FindModel(const AModelId: String;
  out AModel: TServiceModel; out AError: String): TServiceStoreStatus;
var
  LIndex: Integer;
  LLease: TLifecycleLease;
  LState: TStateData;
begin
  AModel := Default(TServiceModel);
  AError := '';
  if not AcquireStoreLease(FServiceRoot, LeasePath, lmShared, LLease,
      AError) then
  begin
    Exit(sssUnavailable);
  end;
  try
    Result := LoadStateUnlocked(LState, AError);
    if Result <> sssOk then
    begin
      Exit;
    end;
    for LIndex := 0 to High(LState.Models) do
    begin
      if LState.Models[LIndex].ModelId = AModelId then
      begin
        AModel := LState.Models[LIndex];
        Exit(sssOk);
      end;
    end;
    AError := 'Model not found';
    Result := sssNotFound;
  finally
    LLease.Free;
  end;
end;

function TMuseServiceStore.ListModels(out AModels: TServiceModels;
  out AError: String): TServiceStoreStatus;
var
  LLease: TLifecycleLease;
  LState: TStateData;
begin
  AModels := nil;
  AError := '';
  if not AcquireStoreLease(FServiceRoot, LeasePath, lmShared, LLease,
      AError) then
  begin
    Exit(sssUnavailable);
  end;
  try
    Result := LoadStateUnlocked(LState, AError);
    if Result = sssOk then
    begin
      AModels := Copy(LState.Models);
    end;
  finally
    LLease.Free;
  end;
end;

function TMuseServiceStore.CreateBranch(const AOwnerUserId: QWord;
  const AModelId, ARevisionId: String; out ABranch: TServiceBranch;
  out AError: String): TServiceStoreStatus;
var
  LLease: TLifecycleLease;
  LState: TStateData;
begin
  ABranch := Default(TServiceBranch);
  AError := '';
  if (AOwnerUserId = 0) or (not IsArgoIdentifier(AModelId)) or
      (not IsArgoIdentifier(ARevisionId)) then
  begin
    AError := 'Invalid branch creation parameters';
    Exit(sssInvalid);
  end;
  if not AcquireStoreLease(FServiceRoot, LeasePath, lmExclusive, LLease,
      AError) then
  begin
    Exit(sssUnavailable);
  end;
  try
    Result := LoadStateUnlocked(LState, AError);
    if Result <> sssOk then
    begin
      Exit;
    end;
    ABranch.BranchId := Format('branch_%u', [LState.NextBranchSeq]);
    Inc(LState.NextBranchSeq);
    ABranch.OwnerUserId := AOwnerUserId;
    ABranch.ModelId := AModelId;
    ABranch.RevisionId := ARevisionId;
    ABranch.TipTurnId := '';
    ABranch.CreatedUtc := NowUtcSeconds;
    SetLength(LState.Branches, Length(LState.Branches) + 1);
    LState.Branches[High(LState.Branches)] := ABranch;
    Result := SaveStateUnlocked(LState, AError);
  finally
    LLease.Free;
  end;
end;

function TMuseServiceStore.FindBranchOwned(const AOwnerUserId: QWord;
  const ABranchId: String; out ABranch: TServiceBranch;
  out AError: String): TServiceStoreStatus;
var
  LIndex: Integer;
  LLease: TLifecycleLease;
  LState: TStateData;
begin
  ABranch := Default(TServiceBranch);
  AError := '';
  if not AcquireStoreLease(FServiceRoot, LeasePath, lmShared, LLease,
      AError) then
  begin
    Exit(sssUnavailable);
  end;
  try
    Result := LoadStateUnlocked(LState, AError);
    if Result <> sssOk then
    begin
      Exit;
    end;
    for LIndex := 0 to High(LState.Branches) do
    begin
      if (LState.Branches[LIndex].BranchId = ABranchId) and
          (LState.Branches[LIndex].OwnerUserId = AOwnerUserId) then
      begin
        ABranch := LState.Branches[LIndex];
        Exit(sssOk);
      end;
    end;
    AError := 'Resource is not accessible for this account';
    Result := sssNotFound;
  finally
    LLease.Free;
  end;
end;

function TMuseServiceStore.ListBranchesOwned(const AOwnerUserId: QWord;
  out ABranches: TServiceBranches; out AError: String): TServiceStoreStatus;
var
  LCount: Integer;
  LIndex: Integer;
  LLease: TLifecycleLease;
  LState: TStateData;
begin
  ABranches := nil;
  AError := '';
  if not AcquireStoreLease(FServiceRoot, LeasePath, lmShared, LLease,
      AError) then
  begin
    Exit(sssUnavailable);
  end;
  try
    Result := LoadStateUnlocked(LState, AError);
    if Result <> sssOk then
    begin
      Exit;
    end;
    LCount := 0;
    for LIndex := 0 to High(LState.Branches) do
    begin
      if LState.Branches[LIndex].OwnerUserId = AOwnerUserId then
      begin
        SetLength(ABranches, LCount + 1);
        ABranches[LCount] := LState.Branches[LIndex];
        Inc(LCount);
      end;
    end;
    Result := sssOk;
  finally
    LLease.Free;
  end;
end;

function TMuseServiceStore.FindTurnOwned(const AOwnerUserId: QWord;
  const ATurnId: String; out ATurn: TServiceTurn;
  out AError: String): TServiceStoreStatus;
var
  LIndex: Integer;
  LLease: TLifecycleLease;
  LState: TStateData;
begin
  ATurn := Default(TServiceTurn);
  AError := '';
  if not AcquireStoreLease(FServiceRoot, LeasePath, lmShared, LLease,
      AError) then
  begin
    Exit(sssUnavailable);
  end;
  try
    Result := LoadStateUnlocked(LState, AError);
    if Result <> sssOk then
    begin
      Exit;
    end;
    for LIndex := 0 to High(LState.Turns) do
    begin
      if (LState.Turns[LIndex].TurnId = ATurnId) and
          (LState.Turns[LIndex].OwnerUserId = AOwnerUserId) then
      begin
        ATurn := CopyServiceTurn(LState.Turns[LIndex]);
        Exit(sssOk);
      end;
    end;
    AError := 'Resource is not accessible for this account';
    Result := sssNotFound;
  finally
    LLease.Free;
  end;
end;

function TMuseServiceStore.FindTurnBySnapshotRefOwned(
  const AOwnerUserId: QWord; const ASnapshotRef: String;
  out ATurn: TServiceTurn; out AError: String): TServiceStoreStatus;
var
  LIndex: Integer;
  LLease: TLifecycleLease;
  LState: TStateData;
begin
  ATurn := Default(TServiceTurn);
  AError := '';
  if ASnapshotRef = '' then
  begin
    AError := 'Resource is not accessible for this account';
    Exit(sssNotFound);
  end;
  if not AcquireStoreLease(FServiceRoot, LeasePath, lmShared, LLease,
      AError) then
  begin
    Exit(sssUnavailable);
  end;
  try
    Result := LoadStateUnlocked(LState, AError);
    if Result <> sssOk then
    begin
      Exit;
    end;
    for LIndex := High(LState.Turns) downto 0 do
    begin
      if (LState.Turns[LIndex].OwnerUserId = AOwnerUserId) and
          (LState.Turns[LIndex].SnapshotRef = ASnapshotRef) then
      begin
        ATurn := CopyServiceTurn(LState.Turns[LIndex]);
        Exit(sssOk);
      end;
    end;
    AError := 'Resource is not accessible for this account';
    Result := sssNotFound;
  finally
    LLease.Free;
  end;
end;

function CheckReplay(const AExisting: TServiceTurn; const ASignature: String;
  out AError: String): TServiceStoreStatus;
begin
  { Version 1 omitted the operation and original branch selectors. Replaying
    such a key cannot distinguish an empty prompt from a graph rebind. }
  if AExisting.RequestSignature = '' then
  begin
    AError := 'Legacy request ID already committed. Read the saved turn';
    Exit(sssConflict);
  end;
  if AExisting.RequestSignature <> ASignature then
  begin
    AError := 'Request ID was already used with different parameters';
    Exit(sssConflict);
  end;
  AError := '';
  Result := sssOk;
end;

function TMuseServiceStore.FindTurnByRequestIdOwned(const AOwnerUserId: QWord;
  const ARequestId, ASignature: String;
  out ATurn: TServiceTurn; out AError: String): TServiceStoreStatus;
var
  LIndex: Integer;
  LLease: TLifecycleLease;
  LState: TStateData;
begin
  ATurn := Default(TServiceTurn);
  AError := '';
  if ARequestId = '' then
  begin
    Exit(sssNotFound);
  end;
  if not AcquireStoreLease(FServiceRoot, LeasePath, lmShared, LLease,
      AError) then
  begin
    Exit(sssUnavailable);
  end;
  try
    Result := LoadStateUnlocked(LState, AError);
    if Result <> sssOk then
    begin
      Exit;
    end;
    for LIndex := High(LState.Turns) downto 0 do
    begin
      if (LState.Turns[LIndex].OwnerUserId = AOwnerUserId) and
          (LState.Turns[LIndex].RequestId = ARequestId) then
      begin
        Result := CheckReplay(LState.Turns[LIndex], ASignature, AError);
        if Result = sssOk then
        begin
          ATurn := CopyServiceTurn(LState.Turns[LIndex]);
        end;
        Exit;
      end;
    end;
    Result := sssNotFound;
  finally
    LLease.Free;
  end;
end;

function TMuseServiceStore.ListBranchTurnsOwned(const AOwnerUserId: QWord;
  const ABranchId: String; out ATurns: TServiceTurns;
  out AError: String): TServiceStoreStatus;
var
  LBranchFound: Boolean;
  LCount: Integer;
  LIndex: Integer;
  LLease: TLifecycleLease;
  LState: TStateData;
begin
  ATurns := nil;
  AError := '';
  if not AcquireStoreLease(FServiceRoot, LeasePath, lmShared, LLease,
      AError) then
  begin
    Exit(sssUnavailable);
  end;
  try
    Result := LoadStateUnlocked(LState, AError);
    if Result <> sssOk then
    begin
      Exit;
    end;
    LBranchFound := False;
    for LIndex := 0 to High(LState.Branches) do
    begin
      if (LState.Branches[LIndex].BranchId = ABranchId) and
          (LState.Branches[LIndex].OwnerUserId = AOwnerUserId) then
      begin
        LBranchFound := True;
        Break;
      end;
    end;
    if not LBranchFound then
    begin
      AError := 'Resource is not accessible for this account';
      Exit(sssNotFound);
    end;
    LCount := 0;
    for LIndex := 0 to High(LState.Turns) do
    begin
      if (LState.Turns[LIndex].BranchId = ABranchId) and
          (LState.Turns[LIndex].OwnerUserId = AOwnerUserId) then
      begin
        SetLength(ATurns, LCount + 1);
        ATurns[LCount] := CopyServiceTurn(LState.Turns[LIndex]);
        Inc(LCount);
      end;
    end;
    Result := sssOk;
  finally
    LLease.Free;
  end;
end;

function TMuseServiceStore.CommitTurn(var ATurn: TServiceTurn;
  const AAutoCreateBranch: Boolean; out ABranch: TServiceBranch;
  out AAlreadyCommitted: Boolean; out AExistingTurn: TServiceTurn;
  out AError: String): TServiceStoreStatus;
var
  LBranchIndex: Integer;
  LIndex: Integer;
  LLease: TLifecycleLease;
  LParentFound: Boolean;
  LState: TStateData;
begin
  ABranch := Default(TServiceBranch);
  AAlreadyCommitted := False;
  AExistingTurn := Default(TServiceTurn);
  AError := '';
  if ATurn.OwnerUserId = 0 then
  begin
    AError := 'Turn requires a valid owner';
    Exit(sssInvalid);
  end;
  if not AcquireStoreLease(FServiceRoot, LeasePath, lmExclusive, LLease,
      AError) then
  begin
    Exit(sssUnavailable);
  end;
  try
    Result := LoadStateUnlocked(LState, AError);
    if Result <> sssOk then
    begin
      Exit;
    end;
    LBranchIndex := -1;
    if ATurn.BranchId <> '' then
    begin
      for LIndex := 0 to High(LState.Branches) do
      begin
        if (LState.Branches[LIndex].BranchId = ATurn.BranchId) and
            (LState.Branches[LIndex].OwnerUserId = ATurn.OwnerUserId) then
        begin
          LBranchIndex := LIndex;
          Break;
        end;
      end;
      if LBranchIndex < 0 then
      begin
        AError := 'Resource is not accessible for this account';
        Exit(sssNotFound);
      end;
    end
    else if not AAutoCreateBranch then
    begin
      AError := 'Branch ID is required';
      Exit(sssInvalid);
    end;

    if ATurn.ParentTurnId <> '' then
    begin
      LParentFound := False;
      for LIndex := 0 to High(LState.Turns) do
      begin
        if (LState.Turns[LIndex].TurnId = ATurn.ParentTurnId) and
            (LState.Turns[LIndex].OwnerUserId = ATurn.OwnerUserId) then
        begin
          if LState.Turns[LIndex].SnapshotRef <> ATurn.ParentSnapshotRef then
          begin
            AError := 'Checkpoint lineage does not match the selected parent';
            Exit(sssConflict);
          end;
          LParentFound := True;
          Break;
        end;
      end;
      if not LParentFound then
      begin
        AError := 'Resource is not accessible for this account';
        Exit(sssNotFound);
      end;
    end;

    if ATurn.RequestId <> '' then
    begin
      for LIndex := High(LState.Turns) downto 0 do
      begin
        if (LState.Turns[LIndex].OwnerUserId = ATurn.OwnerUserId) and
            (LState.Turns[LIndex].RequestId = ATurn.RequestId) then
        begin
          Result := CheckReplay(LState.Turns[LIndex], ATurn.RequestSignature, AError);
          if Result <> sssOk then
          begin
            Exit;
          end;
          AAlreadyCommitted := True;
          AExistingTurn := CopyServiceTurn(LState.Turns[LIndex]);
          for LBranchIndex := 0 to High(LState.Branches) do
          begin
            if LState.Branches[LBranchIndex].BranchId =
                AExistingTurn.BranchId then
            begin
              ABranch := LState.Branches[LBranchIndex];
              Break;
            end;
          end;
          Exit(sssOk);
        end;
      end;
    end;

    { Replay wins over an intervening tip change. A new child can only
      extend the observed tip or start a separate branch. }
    if (LBranchIndex >= 0) and (LState.Branches[LBranchIndex].TipTurnId <> '') and
      (LState.Branches[LBranchIndex].TipTurnId <> ATurn.ParentTurnId) then
    begin
      AError := 'Branch tip changed. Refresh the branch or create a new branch';
      Exit(sssConflict);
    end;
    if LBranchIndex < 0 then
    begin
      LBranchIndex := Length(LState.Branches);
      SetLength(LState.Branches, LBranchIndex + 1);
      LState.Branches[LBranchIndex].BranchId :=
        Format('branch_%u', [LState.NextBranchSeq]);
      Inc(LState.NextBranchSeq);
      LState.Branches[LBranchIndex].OwnerUserId := ATurn.OwnerUserId;
      LState.Branches[LBranchIndex].ModelId := ATurn.ModelId;
      LState.Branches[LBranchIndex].RevisionId := ATurn.RevisionId;
      LState.Branches[LBranchIndex].TipTurnId := '';
      LState.Branches[LBranchIndex].CreatedUtc := NowUtcSeconds;
      ATurn.BranchId := LState.Branches[LBranchIndex].BranchId;
    end;

    ATurn.TurnId := Format('turn_%u', [LState.NextTurnSeq]);
    Inc(LState.NextTurnSeq);
    ATurn.CreatedUtc := NowUtcSeconds;

    if FFailNextTurnCommit then
    begin
      FFailNextTurnCommit := False;
      AError := 'Injected mid-transaction turn commit failure';
      Exit(sssUnavailable);
    end;

    SetLength(LState.Turns, Length(LState.Turns) + 1);
    LState.Turns[High(LState.Turns)] := CopyServiceTurn(ATurn);
    LState.Branches[LBranchIndex].ModelId := ATurn.ModelId;
    LState.Branches[LBranchIndex].RevisionId := ATurn.RevisionId;
    LState.Branches[LBranchIndex].TipTurnId := ATurn.TurnId;
    ABranch := LState.Branches[LBranchIndex];

    Result := SaveStateUnlocked(LState, AError);
  finally
    LLease.Free;
  end;
end;

end.
