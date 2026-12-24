(*
Copyright (c) 2026 mr-highball
SPDX-License-Identifier: LicenseRef-Muse-NC-1.0
Muse - noncommercial research and use with attribution.
Commercial use requires written permission. See LICENSE and NOTICE.md.
*)
unit argo.store;

{$mode delphi}
{$H+}

interface

uses
  Classes,
  SysUtils,
  SyncObjs,
  muse.model;

const
  ArgoFormatVersion = 2;
  ArgoIndexPageEntries = 64;

type
  TArgoObjectKind = (aokManifest, aokIndexPage, aokIsland);

  IArgoArtifactTransport = interface
    ['{A40751B2-51CD-48AF-AF63-48C6C46E697A}']
    function ReadObjectRange(const ARevisionID, AObjectID: String;
      const AKind: TArgoObjectKind; const AOffset: Int64;
      const ACount: Integer; const AExpectedSize: Int64;
      const AExpectedDigest: String; out ABytes: TBytes;
      out ATotalSize: Int64; out AError: String): TReadStatus;
  end;

  IArgoRevisionPinTransport = interface
    ['{B481A634-FA83-40D0-B63E-EF2443E9DA16}']
    function AcquireRevisionPin(const ARevisionID: String;
      out APinToken, AError: String): TReadStatus;
    function ReleaseRevisionPin(const APinToken: String;
      out AError: String): Boolean;
  end;

  IArgoPinGuard = interface
    ['{F73DFD12-C47D-43D1-A249-05BD36D0F74D}']
  end;

  TArgoArtifactReference = record
    Kind: TArgoObjectKind;
    ObjectID: String;
    Size: Int64;
    Digest: String;
  end;
  TArgoArtifactReferences = array of TArgoArtifactReference;
  TArgoRevisionIDs = array of String;
  TArgoIslandIDs = array of Cardinal;

  TArgoPinInfo = record
    Token: String;
    RevisionID: String;
    OwnerDigest: String;
    OperationID: String;
  end;
  TArgoPinInfos = array of TArgoPinInfo;

  TArgoReadStats = record
    ManifestReads: QWord;
    PageReads: QWord;
    ArtifactReads: QWord;
    BytesRead: QWord;
    DecodedIslands: QWord;
    DecodedPages: QWord;
    CacheHits: QWord;
    Evictions: QWord;
    ElapsedMilliseconds: QWord;
  end;

  TArgoWriter = class
  public
    class function WriteModel(const ARoot, AModelID, ARevisionID: String;
      const AIslands: TMuseIslands; out AError: String): Boolean; static;
    class function RevisionExists(const ARoot, ARevisionID: String): Boolean; static;
    class function RemoveRevision(const ARoot, ARevisionID: String;
      out AError: String): Boolean; static;
    class function AcquireRevisionPin(const ARoot, ARevisionID: String;
      out APinToken, AError: String): TReadStatus; overload; static;
    class function AcquireRevisionPin(const ARoot, ARevisionID,
      AOwnerDigest, AOperationID: String; out APinToken,
      AError: String): TReadStatus; overload; static;
    class function ReleaseRevisionPin(const ARoot, APinToken: String;
      out AError: String): Boolean; static;
    class function ListRevisionObjects(const ARoot, ARevisionID: String;
      out AReferences: TArgoArtifactReferences;
      out AError: String): TReadStatus; static;
    class function ListRevisions(const ARoot: String;
      out ARevisionIDs: TArgoRevisionIDs; out AError: String): Boolean; static;
    class function ListPinnedRevisions(const ARoot: String;
      out ARevisionIDs: TArgoRevisionIDs; out AError: String): Boolean; static;
    class function ListPinRecords(const ARoot: String;
      out APins: TArgoPinInfos; out AError: String): Boolean; static;
    class function RecoverOrphanPin(const ARoot, APinToken, AActorID,
      AReason: String; out ARemoved: Boolean;
      out AError: String): Boolean; static;
    class function AcquirePinnedRevisionGuard(const ARoot: String;
      out ARevisionIDs: TArgoRevisionIDs; out AGuard: IArgoPinGuard;
      out AError: String): Boolean; static;
    class function CollectUnreferencedArtifacts(const ARoot: String;
      const ARetainedRevisionIDs: array of String; out ARemoved: Integer;
      out AError: String): Boolean; static;
  end;

  TArgoStore = class(TMuseReader)
  private
    type
      TObjectRef = record
        ObjectID: String;
        Size: Int64;
      end;
      TIdEntry = record
        Id: Cardinal;
        Artifact: TObjectRef;
        Offset: QWord;
        Length: Cardinal;
      end;
      TIdEntries = array of TIdEntry;
      TIdPage = record
        FirstID: Cardinal;
        LastID: Cardinal;
        Reference: TObjectRef;
      end;
      TIdPages = array of TIdPage;
      TSpanEntry = record
        Span: RawByteString;
        IslandID: Cardinal;
      end;
      TSpanEntries = array of TSpanEntry;
      TSpanPage = record
        FirstSpan: RawByteString;
        LastSpan: RawByteString;
        Reference: TObjectRef;
      end;
      TSpanPages = array of TSpanPage;
      TIndexPage = record
        Magic: RawByteString;
        IdEntries: TIdEntries;
        IdPages: TIdPages;
        SpanEntries: TSpanEntries;
        SpanPages: TSpanPages;
      end;
      PIndexPage = ^TIndexPage;
      TDecoded = record
        Island: TMuseIsland;
        LastUse: QWord;
      end;
      TCacheEntry = record
        Page: TIndexPage;
        Kind: TArgoObjectKind;
        ObjectID: String;
        Data: TBytes;
        LastUse: QWord;
      end;
  private
    FCache: array of TCacheEntry;
    FCacheCapacity: Integer;
    FClock: QWord;
    FDecoded: array of TDecoded;
    FError: String;
    FIdRootID: String;
    FIdRootSize: Int64;
    FIslandCount: Cardinal;
    FLinkCount: QWord;
    FLock: TCriticalSection;
    FMaxSpan: Integer;
    FModelID: String;
    FOpenStatus: TReadStatus;
    FPinToken: String;
    FPinTransport: IArgoRevisionPinTransport;
    FRevisionID: String;
    FSpanRootID: String;
    FSpanRootSize: Int64;
    FStats: TArgoReadStats;
    FTransport: IArgoArtifactTransport;
    function LoadManifest: TReadStatus;
    procedure SetError(const AMessage: String);
    function ReadVerifiedObject(const AKind: TArgoObjectKind;
      const AObjectID: String; const AExpectedSize: Int64;
      out AData: TBytes; out AError: String;
      const APage: PIndexPage = nil;
      const AExpectedPageMagic: RawByteString = ''): TReadStatus;
    procedure RemoveCachedObject(const AKind: TArgoObjectKind;
      const AObjectID: String);
    function LoadPage(const AObjectID: String; const ASize: Int64;
      const AMagic: RawByteString; out APage: TIndexPage;
      out AError: String): TReadStatus;
    procedure CacheIsland(const AIsland: TMuseIsland);
    function FindSpanUnlocked(const ASpan: RawByteString;
      out AId: Cardinal; out AError: String): TReadStatus;
    function ReadIslandUnlocked(const AId: Cardinal;
      out AIsland: TMuseIsland; out AError: String): TReadStatus;
    function FullValidationUnlocked(out AError: String): TReadStatus;
  public
    constructor Create(const ARoot, ARevisionID: String;
      const ACacheCapacity: Integer = 16); overload;
    constructor Create(const ARevisionID: String;
      const ATransport: IArgoArtifactTransport;
      const ACacheCapacity: Integer = 16); overload;
    destructor Destroy; override;
    function ModelId: String; override;
    function Revision: String; override;
    function MaxSpan: Integer; override;
    function FindSpan(const ASpan: RawByteString;
      out AId: Cardinal): TReadStatus; overload; override;
    function FindSpan(const ASpan: RawByteString; out AId: Cardinal;
      out AError: String): TReadStatus; overload;
    function ReadIsland(const AId: Cardinal;
      out AIsland: TMuseIsland): TReadStatus; overload; override;
    function ReadIsland(const AId: Cardinal; out AIsland: TMuseIsland;
      out AError: String): TReadStatus; overload;
    function FullValidation(out AError: String): TReadStatus;
    procedure ClearCache;
    procedure ResetStats;
    function Stats: TArgoReadStats;
    function LastError: String;
    function OpenStatus: TReadStatus;
    function IslandCount: Cardinal;
    function LinkCount: QWord;
    function ListIslandIDs(out AIDs: TArgoIslandIDs): TReadStatus; overload;
    function ListIslandIDs(out AIDs: TArgoIslandIDs;
      out AError: String): TReadStatus; overload;
  end;

implementation

uses
  {$IFNDEF MSWINDOWS}
  BaseUnix,
  {$ENDIF}
  DateUtils,
  argo.hash,
  argo.identifiers,
  muse.lifecycle.lock;

const
  CManifestMagic: RawByteString = 'ARGOMAN1';
  CIdRootMagic: RawByteString = 'ARGOIDR1';
  CIdLeafMagic: RawByteString = 'ARGOIDL1';
  CSpanRootMagic: RawByteString = 'ARGOSPR1';
  CSpanLeafMagic: RawByteString = 'ARGOSPL1';
  CIslandMagic: RawByteString = 'ARGOISL1';
  CMaximumObjectBytes = 64 * 1024 * 1024;
  CMaximumStringBytes = 16 * 1024 * 1024;
  CMaximumIslandItems = 1024 * 1024;
  CMaximumIslandCoordinate = 1000000;
  CMaximumRootPages = 1024 * 1024;
  CMaximumPinRecordBytes = 512;
  CPinOpenRetryCount = 8;
  CPinOpenRetryDelayMs = 2;
  {$IFDEF MSWINDOWS}
  CWinErrorFileNotFound = 2;
  CWinErrorNoMoreFiles = 18;
  {$ENDIF}

type
  TObjectRef = TArgoStore.TObjectRef;
  TIdEntry = TArgoStore.TIdEntry;
  TIdEntries = TArgoStore.TIdEntries;
  TIdPage = TArgoStore.TIdPage;
  TIdPages = TArgoStore.TIdPages;
  TSpanEntry = TArgoStore.TSpanEntry;
  TSpanEntries = TArgoStore.TSpanEntries;
  TSpanPage = TArgoStore.TSpanPage;
  TSpanPages = TArgoStore.TSpanPages;
  TByteArrays = array of TBytes;

  TLocalTransport = class(TInterfacedObject, IArgoArtifactTransport,
    IArgoRevisionPinTransport)
  private
    FRoot: String;
    FPinEnabled: Boolean;
  public
    constructor Create(const ARoot: String;
      const AEnablePins: Boolean = True);
    function ReadObjectRange(const ARevisionID, AObjectID: String;
      const AKind: TArgoObjectKind; const AOffset: Int64;
      const ACount: Integer; const AExpectedSize: Int64;
      const AExpectedDigest: String; out ABytes: TBytes;
      out ATotalSize: Int64; out AError: String): TReadStatus;
    function AcquireRevisionPin(const ARevisionID: String;
      out APinToken, AError: String): TReadStatus;
    function ReleaseRevisionPin(const APinToken: String;
      out AError: String): Boolean;
  end;

  TArgoPinGuard = class(TInterfacedObject, IArgoPinGuard)
  private
    FLease: TLifecycleLease;
  public
    constructor Create(const ALease: TLifecycleLease);
    destructor Destroy; override;
  end;

function IsDigest(const AValue: String): Boolean;
var
  LCharacter: Char;
begin
  if Length(AValue) <> 64 then
  begin
    Exit(False);
  end;
  for LCharacter in AValue do
  begin
    if not (LCharacter in ['0'..'9', 'a'..'f']) then
    begin
      Exit(False);
    end;
  end;
  Result := True;
end;

function Combine(const ALeft, ARight: String): String;
begin
  Result := NativePath(IncludeTrailingPathDelimiter(ALeft) + ARight);
end;

function RevisionDir(const ARoot, ARevision: String): String;
begin
  Result := Combine(Combine(ARoot, 'revisions'), ARevision);
end;

function ManifestFile(const ARoot, ARevision: String): String;
begin
  Result := Combine(RevisionDir(ARoot, ARevision), 'manifest.argo');
end;

function ObjectFile(const ARoot, AObjectID: String): String;
begin
  Result := Combine(Combine(ARoot, 'objects'), AObjectID + '.argo');
end;

function PinDir(const ARoot: String): String;
begin
  Result := Combine(ARoot, 'pins');
end;

function PinFile(const ARoot, APinToken: String): String;
begin
  Result := Combine(PinDir(ARoot), APinToken + '.pin');
end;

function AcquireStorageLease(const ARoot: String; const AMode: TLeaseMode;
  out ALease: TLifecycleLease; out AError: String): Boolean;
begin
  if not ForceDirectories(NativePath(ARoot)) then
  begin
    AError := 'Could not create Argo storage root';
    Exit(False);
  end;
  Result := AcquireLifecycleLease(Combine(ARoot, 'storage.lease'), AMode,
    30000, ALease, AError);
end;

function AsciiBytes(const AValue: String): TBytes;
var
  LIndex: Integer;
begin
  Result := nil;
  SetLength(Result, Length(AValue));
  for LIndex := 1 to Length(AValue) do
  begin
    Result[LIndex - 1] := Byte(Ord(AValue[LIndex]) and $FF);
  end;
end;

function PublishNewFile(const ATemporary, ATarget: String): Boolean;
begin
  {$IFDEF MSWINDOWS}
  Result := RenameFile(ATemporary, ATarget);
  {$ELSE}
  Result := fpLink(PChar(ATemporary), PChar(ATarget)) = 0;
  if Result then
  begin
    fpUnlink(PChar(ATemporary));
  end;
  {$ENDIF}
end;

function OperationPinToken(const AOwnerDigest, AOperationID: String): String;
begin
  Result := 'op_' + ArgoSha256(AsciiBytes(LowerCase(AOwnerDigest) + '|' +
    AOperationID));
end;

function SafeAuditText(const AValue: String): String;
begin
  Result := StringReplace(Trim(AValue), '|', '_', [rfReplaceAll]);
  Result := StringReplace(Result, #13, '_', [rfReplaceAll]);
  Result := StringReplace(Result, #10, '_', [rfReplaceAll]);
end;

function ParsePinRecord(const AToken: String; const AContent: RawByteString;
  out AInfo: TArgoPinInfo): Boolean;
var
  LBreak: Integer;
  LFirst: String;
  LOwner: String;
  LOp: String;
  LPipe: Integer;
  LSecond: String;
begin
  AInfo := Default(TArgoPinInfo);
  if (Length(AContent) < 1) or (Length(AContent) > CMaximumPinRecordBytes) or
      (Pos(#0, AContent) > 0) or (Pos(#13, AContent) > 0) then
  begin
    Exit(False);
  end;
  LBreak := Pos(#10, AContent);
  if LBreak = 0 then
  begin
    LFirst := String(AContent);
    if not IsArgoIdentifier(LFirst) then
    begin
      Exit(False);
    end;
    AInfo.Token := AToken;
    AInfo.RevisionID := LFirst;
    Exit(True);
  end;
  LFirst := String(Copy(AContent, 1, LBreak - 1));
  LSecond := String(Copy(AContent, LBreak + 1, MaxInt));
  if (not IsArgoIdentifier(LFirst)) or (Pos(#10, LSecond) > 0) or
      (Copy(LSecond, 1, 3) <> 'op=') then
  begin
    Exit(False);
  end;
  Delete(LSecond, 1, 3);
  LPipe := Pos('|', LSecond);
  if LPipe <= 1 then
  begin
    Exit(False);
  end;
  LOwner := Copy(LSecond, 1, LPipe - 1);
  LOp := Copy(LSecond, LPipe + 1, MaxInt);
  if (Pos('|', LOp) > 0) or (not IsDigest(LOwner)) or
      (not IsArgoIdentifier(LOp)) then
  begin
    Exit(False);
  end;
  AInfo.Token := AToken;
  AInfo.RevisionID := LFirst;
  AInfo.OwnerDigest := LOwner;
  AInfo.OperationID := LOp;
  Result := True;
end;

function ReadSinglePinRecord(const AToken, APinPath: String;
  out AInfo: TArgoPinInfo; out ADisappeared: Boolean;
  out AError: String): Boolean;
var
  LAttempt: Integer;
  LFile: TFileStream;
  LOpened: Boolean;
  LText: RawByteString;
begin
  AInfo := Default(TArgoPinInfo);
  ADisappeared := False;
  AError := '';
  LFile := nil;
  LOpened := False;
  for LAttempt := 0 to CPinOpenRetryCount - 1 do
  begin
    if DirectoryExists(APinPath) then
    begin
      AError := 'Invalid Argo pin directory entry';
      Exit(False);
    end;
    try
      LFile := TFileStream.Create(APinPath, fmOpenRead or fmShareDenyWrite);
      LOpened := True;
      Break;
    except
      on EFOpenError do
      begin
        if (not FileExists(APinPath)) and (not DirectoryExists(APinPath)) then
        begin
          ADisappeared := True;
          Exit(True);
        end;
        if LAttempt < CPinOpenRetryCount - 1 then
        begin
          Sleep(CPinOpenRetryDelayMs);
        end;
      end;
      on Exception do
      begin
        AError := 'Unreadable Argo pin record';
        Exit(False);
      end;
    end;
  end;
  if not LOpened then
  begin
    AError := 'Unreadable Argo pin record';
    Exit(False);
  end;
  try
    try
      if (LFile.Size < 1) or (LFile.Size > CMaximumPinRecordBytes) then
      begin
        AError := 'Invalid Argo pin record';
        Exit(False);
      end;
      SetLength(LText, LFile.Size);
      LFile.ReadBuffer(LText[1], LFile.Size);
    except
      on Exception do
      begin
        AError := 'Unreadable Argo pin record';
        Exit(False);
      end;
    end;
  finally
    LFile.Free;
  end;
  if not ParsePinRecord(AToken, LText, AInfo) then
  begin
    AError := 'Invalid Argo pin record';
    Exit(False);
  end;
  Result := True;
end;

function LoadPinRecords(const ARoot: String; out APins: TArgoPinInfos;
  out AError: String): Boolean;
var
  LCount: Integer;
  LDisappeared: Boolean;
  LFindError: LongInt;
  LPinDir: String;
  LPinPath: String;
  LRecord: TArgoPinInfo;
  LSearch: TSearchRec;
  LToken: String;
  {$IFNDEF MSWINDOWS}
  LDir: PDir;
  {$ENDIF}
begin
  APins := nil;
  AError := '';
  LPinDir := PinDir(ARoot);
  if FileExists(LPinDir) and (not DirectoryExists(LPinDir)) then
  begin
    AError := 'Argo pin path is not a directory';
    Exit(False);
  end;
  if not DirectoryExists(LPinDir) then
  begin
    Exit(True);
  end;
  {$IFNDEF MSWINDOWS}
  LDir := fpOpendir(PChar(LPinDir));
  if LDir = nil then
  begin
    AError := 'Could not enumerate Argo pin directory';
    Exit(False);
  end;
  fpClosedir(LDir);
  {$ENDIF}
  LCount := 0;
  LFindError := FindFirst(Combine(LPinDir, '*.pin'), faAnyFile, LSearch);
  if LFindError <> 0 then
  begin
    {$IFDEF MSWINDOWS}
    if (LFindError = CWinErrorFileNotFound) or
        (LFindError = CWinErrorNoMoreFiles) then
    begin
      Exit(True);
    end;
    AError := Format('Could not enumerate Argo pin directory (OS error %d)',
      [LFindError]);
    Exit(False);
    {$ELSE}
    Exit(True);
    {$ENDIF}
  end;
  try
    repeat
      if (LSearch.Attr and faDirectory) <> 0 then
      begin
        AError := 'Invalid Argo pin directory entry';
        Exit(False);
      end;
      if LowerCase(ExtractFileExt(LSearch.Name)) <> '.pin' then
      begin
        AError := 'Invalid Argo pin filename';
        Exit(False);
      end;
      LToken := ChangeFileExt(LSearch.Name, '');
      if not IsArgoIdentifier(LToken) then
      begin
        AError := 'Invalid Argo pin filename';
        Exit(False);
      end;
      LPinPath := Combine(LPinDir, LSearch.Name);
      if not ReadSinglePinRecord(LToken, LPinPath, LRecord,
          LDisappeared, AError) then
      begin
        Exit(False);
      end;
      if not LDisappeared then
      begin
        if LCount = Length(APins) then
        begin
          SetLength(APins, LCount * 2 + 16);
        end;
        APins[LCount] := LRecord;
        Inc(LCount);
      end;
      LFindError := FindNext(LSearch);
    until LFindError <> 0;
  finally
    FindClose(LSearch);
  end;
  {$IFDEF MSWINDOWS}
  if LFindError <> CWinErrorNoMoreFiles then
  begin
    APins := nil;
    AError := Format('Could not finish enumerating Argo pins (OS error %d)',
      [LFindError]);
    Exit(False);
  end;
  {$ENDIF}
  SetLength(APins, LCount);
  Result := True;
end;

function IsRevisionPinned(const ARoot, ARevisionID: String;
  out AError: String): Boolean;
var
  LIndex: Integer;
  LPins: TArgoPinInfos;
begin
  Result := False;
  AError := '';
  if not LoadPinRecords(ARoot, LPins, AError) then
  begin
    AError := AError + '; refusing to remove revision';
    Exit(True);
  end;
  for LIndex := 0 to High(LPins) do
  begin
    if LPins[LIndex].RevisionID = ARevisionID then
    begin
      Exit(True);
    end;
  end;
end;

function LoadPinnedRevisions(const ARoot: String;
  out ARevisionIDs: TArgoRevisionIDs; out AError: String): Boolean;
var
  LIndex: Integer;
  LList: TStringList;
  LPins: TArgoPinInfos;
begin
  ARevisionIDs := nil;
  AError := '';
  if not LoadPinRecords(ARoot, LPins, AError) then
  begin
    Exit(False);
  end;
  LList := TStringList.Create;
  try
    LList.Sorted := True;
    LList.Duplicates := dupIgnore;
    for LIndex := 0 to High(LPins) do
    begin
      LList.Add(LPins[LIndex].RevisionID);
    end;
    SetLength(ARevisionIDs, LList.Count);
    for LIndex := 0 to LList.Count - 1 do
    begin
      ARevisionIDs[LIndex] := LList[LIndex];
    end;
    Result := True;
  finally
    LList.Free;
  end;
end;

procedure PutU32(const AStream: TStream; const AValue: Cardinal);
var
  LBytes: array[0..3] of Byte;
begin
  LBytes[0] := Byte(AValue);
  LBytes[1] := Byte(AValue shr 8);
  LBytes[2] := Byte(AValue shr 16);
  LBytes[3] := Byte(AValue shr 24);
  AStream.WriteBuffer(LBytes[0], 4);
end;

procedure PutU64(const AStream: TStream; const AValue: QWord);
var
  LBytes: array[0..7] of Byte;
  LIndex: Integer;
begin
  for LIndex := 0 to 7 do
  begin
    LBytes[LIndex] := Byte(AValue shr (LIndex * 8));
  end;
  AStream.WriteBuffer(LBytes[0], 8);
end;

procedure PutRaw(const AStream: TStream; const AValue: RawByteString);
begin
  if Length(AValue) > CMaximumStringBytes then
  begin
    raise ERangeError.Create('Argo binary string exceeds its limit');
  end;
  PutU32(AStream, Length(AValue));
  if Length(AValue) > 0 then
  begin
    AStream.WriteBuffer(AValue[1], Length(AValue));
  end;
end;

procedure PutString(const AStream: TStream; const AValue: String);
begin
  PutRaw(AStream, UTF8Encode(AValue));
end;

procedure PutMagic(const AStream: TStream; const AValue: RawByteString);
begin
  AStream.WriteBuffer(AValue[1], 8);
end;

procedure PutRef(const AStream: TStream; const AValue: TObjectRef);
begin
  PutString(AStream, AValue.ObjectID);
  PutU64(AStream, AValue.Size);
end;

procedure Need(const AStream: TStream; const ACount: Int64);
begin
  if (ACount < 0) or (AStream.Position > AStream.Size) or
      (ACount > AStream.Size - AStream.Position) then
  begin
    raise EReadError.Create('Truncated Argo object');
  end;
end;

function GetU32(const AStream: TStream): Cardinal;
var
  LBytes: array[0..3] of Byte;
begin
  Need(AStream, 4);
  AStream.ReadBuffer(LBytes, 4);
  Result := Cardinal(LBytes[0]) or (Cardinal(LBytes[1]) shl 8) or
    (Cardinal(LBytes[2]) shl 16) or (Cardinal(LBytes[3]) shl 24);
end;

function GetU64(const AStream: TStream): QWord;
var
  LBytes: array[0..7] of Byte;
  LIndex: Integer;
begin
  Need(AStream, 8);
  AStream.ReadBuffer(LBytes, 8);
  Result := 0;
  for LIndex := 0 to 7 do
  begin
    Result := Result or (QWord(LBytes[LIndex]) shl (LIndex * 8));
  end;
end;

function GetBoundedCount(const AStream: TStream; const AMaximum: Cardinal;
  const AMinimumBytes: Integer; const ALabel: String): Cardinal;
var
  LCount: Cardinal;
  LRemaining: Int64;
begin
  LCount := GetU32(AStream);
  LRemaining := AStream.Size - AStream.Position;
  if (LCount > AMaximum) or (AMinimumBytes < 1) or
      (QWord(LCount) > QWord(LRemaining div AMinimumBytes)) then
  begin
    raise EReadError.Create(ALabel + ' count exceeds its bound');
  end;
  Result := LCount;
end;

function GetRaw(const AStream: TStream): RawByteString;
var
  LLength: Cardinal;
begin
  LLength := GetU32(AStream);
  if LLength > CMaximumStringBytes then
  begin
    raise EReadError.Create('Argo binary string exceeds its limit');
  end;
  Need(AStream, LLength);
  SetLength(Result, LLength);
  if LLength > 0 then
  begin
    AStream.ReadBuffer(Result[1], LLength);
  end;
end;

function GetString(const AStream: TStream): String;
begin
  Result := String(GetRaw(AStream));
end;

procedure GetMagic(const AStream: TStream; const AExpected: RawByteString);
var
  LActual: RawByteString;
begin
  Need(AStream, 8);
  SetLength(LActual, 8);
  AStream.ReadBuffer(LActual[1], 8);
  if LActual <> AExpected then
  begin
    raise EReadError.Create('Unexpected Argo object type');
  end;
end;

function GetRef(const AStream: TStream): TObjectRef;
begin
  Result.ObjectID := GetString(AStream);
  Result.Size := GetU64(AStream);
  if (not IsDigest(Result.ObjectID)) or (Result.Size < 0) or
      (Result.Size > CMaximumObjectBytes) then
  begin
    raise EReadError.Create('Invalid Argo object reference');
  end;
end;

procedure AtEnd(const AStream: TStream);
begin
  if AStream.Position <> AStream.Size then
  begin
    raise EReadError.Create('Trailing bytes in Argo object');
  end;
end;

function ToBytes(const AStream: TMemoryStream): TBytes;
begin
  Result := nil;
  SetLength(Result, AStream.Size);
  if AStream.Size > 0 then
  begin
    Move(AStream.Memory^, Result[0], AStream.Size);
  end;
end;

function FromBytes(const ABytes: TBytes): TMemoryStream;
begin
  Result := TMemoryStream.Create;
  if Length(ABytes) > 0 then
  begin
    Result.WriteBuffer(ABytes[0], Length(ABytes));
  end;
  Result.Position := 0;
end;

function CompareRaw(const ALeft, ARight: RawByteString): Integer;
var
  LCount: Integer;
  LIndex: Integer;
begin
  LCount := Length(ALeft);
  if Length(ARight) < LCount then
  begin
    LCount := Length(ARight);
  end;
  for LIndex := 1 to LCount do
  begin
    if Byte(ALeft[LIndex]) < Byte(ARight[LIndex]) then
    begin
      Exit(-1);
    end;
    if Byte(ALeft[LIndex]) > Byte(ARight[LIndex]) then
    begin
      Exit(1);
    end;
  end;
  if Length(ALeft) < Length(ARight) then
  begin
    Exit(-1);
  end;
  if Length(ALeft) > Length(ARight) then
  begin
    Exit(1);
  end;
  Result := 0;
end;

function CopyIsland(const AIsland: TMuseIsland): TMuseIsland;
begin
  Result := AIsland;
  Result.Spans := Copy(AIsland.Spans);
  Result.Links := Copy(AIsland.Links);
end;

function EncodeIsland(const AIsland: TMuseIsland): TBytes;
var
  LIndex: Integer;
  LStream: TMemoryStream;
begin
  LStream := TMemoryStream.Create;
  try
    PutMagic(LStream, CIslandMagic);
    PutU32(LStream, ArgoFormatVersion);
    PutU32(LStream, AIsland.Id);
    PutU32(LStream, Length(AIsland.Spans));
    for LIndex := 0 to High(AIsland.Spans) do
    begin
      PutRaw(LStream, AIsland.Spans[LIndex]);
    end;
    PutU32(LStream, Length(AIsland.Links));
    for LIndex := 0 to High(AIsland.Links) do
    begin
      PutU32(LStream, AIsland.Links[LIndex].Target);
      PutRaw(LStream, AIsland.Links[LIndex].Cue);
      PutRaw(LStream, AIsland.Links[LIndex].Given);
      PutRaw(LStream, AIsland.Links[LIndex].Value);
      PutU64(LStream, QWord(AIsland.Links[LIndex].Support));
      PutU64(LStream, QWord(AIsland.Links[LIndex].Conflict));
      PutU64(LStream, QWord(AIsland.Links[LIndex].Stops));
      PutU32(LStream, Cardinal(AIsland.Links[LIndex].MaxDistance) or
        (Cardinal(AIsland.Links[LIndex].ExactDistance) shl 31));
    end;
    if AIsland.Position.Placed then
    begin
      if (Abs(Int64(AIsland.Position.X)) > CMaximumIslandCoordinate) or
          (Abs(Int64(AIsland.Position.Y)) > CMaximumIslandCoordinate) or
          (Abs(Int64(AIsland.Position.Z)) > CMaximumIslandCoordinate) then
      begin
        raise ERangeError.Create('Argo island position is outside its bound');
      end;
      PutU32(LStream, Cardinal(AIsland.Position.X));
      PutU32(LStream, Cardinal(AIsland.Position.Y));
      PutU32(LStream, Cardinal(AIsland.Position.Z));
    end;
    Result := ToBytes(LStream);
  finally
    LStream.Free;
  end;
end;

function DecodeIsland(const ABytes: TBytes; out AIsland: TMuseIsland;
  out AError: String): Boolean;
var
  LIndex: Integer;
  LDistance: Cardinal;
  LStream: TMemoryStream;
begin
  AIsland := Default(TMuseIsland);
  AError := '';
  LStream := FromBytes(ABytes);
  try
    try
      GetMagic(LStream, CIslandMagic);
      if GetU32(LStream) <> ArgoFormatVersion then
      begin
        raise EReadError.Create('Unsupported Argo island version');
      end;
      AIsland.Id := GetU32(LStream);
      SetLength(AIsland.Spans, GetBoundedCount(LStream,
        CMaximumIslandItems, 4, 'Argo island span'));
      for LIndex := 0 to High(AIsland.Spans) do
      begin
        AIsland.Spans[LIndex] := GetRaw(LStream);
      end;
      SetLength(AIsland.Links, GetBoundedCount(LStream,
        CMaximumIslandItems, 44, 'Argo island link'));
      for LIndex := 0 to High(AIsland.Links) do
      begin
        AIsland.Links[LIndex].Target := GetU32(LStream);
        AIsland.Links[LIndex].Cue := GetRaw(LStream);
        AIsland.Links[LIndex].Given := GetRaw(LStream);
        AIsland.Links[LIndex].Value := GetRaw(LStream);
        AIsland.Links[LIndex].Support := Int64(GetU64(LStream));
        AIsland.Links[LIndex].Conflict := Int64(GetU64(LStream));
        AIsland.Links[LIndex].Stops := Int64(GetU64(LStream));
        LDistance := GetU32(LStream);
        AIsland.Links[LIndex].ExactDistance := (LDistance and $80000000) <> 0;
        AIsland.Links[LIndex].MaxDistance := LDistance and $7FFFFFFF;
        if (AIsland.Links[LIndex].Target = 0) or
            (AIsland.Links[LIndex].Cue = '') or
            (AIsland.Links[LIndex].Support < 0) or
            (AIsland.Links[LIndex].Conflict < 0) or
            (AIsland.Links[LIndex].Stops < 0) or
            (AIsland.Links[LIndex].Stops > AIsland.Links[LIndex].Support) or
            (AIsland.Links[LIndex].ExactDistance and
            ((AIsland.Links[LIndex].Given = '') or
            (AIsland.Links[LIndex].MaxDistance < Length(AIsland.Links[LIndex].Given)))) then
        begin
          raise EReadError.Create('Invalid Argo island link values');
        end;
      end;
      if LStream.Size - LStream.Position = 12 then
      begin
        AIsland.Position.X := Integer(GetU32(LStream));
        AIsland.Position.Y := Integer(GetU32(LStream));
        AIsland.Position.Z := Integer(GetU32(LStream));
        AIsland.Position.Placed := True;
        if (Abs(Int64(AIsland.Position.X)) > CMaximumIslandCoordinate) or
            (Abs(Int64(AIsland.Position.Y)) > CMaximumIslandCoordinate) or
            (Abs(Int64(AIsland.Position.Z)) > CMaximumIslandCoordinate) then
        begin
          raise EReadError.Create('Argo island position is outside its bound');
        end;
      end
      else if LStream.Position <> LStream.Size then
      begin
        raise EReadError.Create('Invalid Argo island position suffix');
      end;
      AtEnd(LStream);
      if AIsland.Id = 0 then
      begin
        raise EReadError.Create('Argo island ID is zero');
      end;
      Result := True;
    except
      on LException: Exception do
      begin
        AError := LException.Message;
        Result := False;
      end;
    end;
  finally
    LStream.Free;
  end;
end;

function EncodeIdLeaf(const AEntries: TIdEntries; const AStart,
  ACount: Integer): TBytes;
var
  LIndex: Integer;
  LStream: TMemoryStream;
begin
  LStream := TMemoryStream.Create;
  try
    PutMagic(LStream, CIdLeafMagic);
    PutU32(LStream, ArgoFormatVersion);
    PutU32(LStream, ACount);
    for LIndex := AStart to AStart + ACount - 1 do
    begin
      PutU32(LStream, AEntries[LIndex].Id);
      PutRef(LStream, AEntries[LIndex].Artifact);
      PutU64(LStream, AEntries[LIndex].Offset);
      PutU32(LStream, AEntries[LIndex].Length);
    end;
    Result := ToBytes(LStream);
  finally
    LStream.Free;
  end;
end;

function DecodeIdLeaf(const ABytes: TBytes; out AEntries: TIdEntries;
  out AError: String): Boolean;
var
  LIndex: Integer;
  LStream: TMemoryStream;
begin
  AEntries := nil;
  AError := '';
  LStream := FromBytes(ABytes);
  try
    try
      GetMagic(LStream, CIdLeafMagic);
      if GetU32(LStream) <> ArgoFormatVersion then
      begin
        raise EReadError.Create('Unsupported Argo ID page version');
      end;
      SetLength(AEntries, GetBoundedCount(LStream,
        ArgoIndexPageEntries, 92, 'Argo ID page'));
      for LIndex := 0 to High(AEntries) do
      begin
        AEntries[LIndex].Id := GetU32(LStream);
        AEntries[LIndex].Artifact := GetRef(LStream);
        AEntries[LIndex].Offset := GetU64(LStream);
        AEntries[LIndex].Length := GetU32(LStream);
        if (AEntries[LIndex].Id = 0) or ((LIndex > 0) and
            (AEntries[LIndex - 1].Id >= AEntries[LIndex].Id)) or
            (AEntries[LIndex].Length = 0) or
            (AEntries[LIndex].Offset > QWord(AEntries[LIndex].Artifact.Size)) or
            (AEntries[LIndex].Length > QWord(AEntries[LIndex].Artifact.Size) -
            AEntries[LIndex].Offset) then
        begin
          raise EReadError.Create('Invalid Argo ID page order');
        end;
      end;
      AtEnd(LStream);
      Result := True;
    except
      on LException: Exception do
      begin
        AError := LException.Message;
        Result := False;
      end;
    end;
  finally
    LStream.Free;
  end;
end;

function EncodeIdRoot(const APages: TIdPages): TBytes;
var
  LIndex: Integer;
  LStream: TMemoryStream;
begin
  LStream := TMemoryStream.Create;
  try
    PutMagic(LStream, CIdRootMagic);
    PutU32(LStream, ArgoFormatVersion);
    PutU32(LStream, Length(APages));
    for LIndex := 0 to High(APages) do
    begin
      PutU32(LStream, APages[LIndex].FirstID);
      PutU32(LStream, APages[LIndex].LastID);
      PutRef(LStream, APages[LIndex].Reference);
    end;
    Result := ToBytes(LStream);
  finally
    LStream.Free;
  end;
end;

function DecodeIdRoot(const ABytes: TBytes; out APages: TIdPages;
  out AError: String): Boolean;
var
  LIndex: Integer;
  LStream: TMemoryStream;
begin
  APages := nil;
  AError := '';
  LStream := FromBytes(ABytes);
  try
    try
      GetMagic(LStream, CIdRootMagic);
      if GetU32(LStream) <> ArgoFormatVersion then
      begin
        raise EReadError.Create('Unsupported Argo ID root version');
      end;
      SetLength(APages, GetBoundedCount(LStream,
        CMaximumRootPages, 84, 'Argo ID root'));
      for LIndex := 0 to High(APages) do
      begin
        APages[LIndex].FirstID := GetU32(LStream);
        APages[LIndex].LastID := GetU32(LStream);
        APages[LIndex].Reference := GetRef(LStream);
        if (APages[LIndex].FirstID = 0) or
            (APages[LIndex].LastID < APages[LIndex].FirstID) or
            ((LIndex > 0) and
            (APages[LIndex - 1].LastID >= APages[LIndex].FirstID)) then
        begin
          raise EReadError.Create('Invalid Argo ID root order');
        end;
      end;
      AtEnd(LStream);
      Result := True;
    except
      on LException: Exception do
      begin
        AError := LException.Message;
        Result := False;
      end;
    end;
  finally
    LStream.Free;
  end;
end;

function EncodeSpanLeaf(const AEntries: TSpanEntries; const AStart,
  ACount: Integer): TBytes;
var
  LIndex: Integer;
  LStream: TMemoryStream;
begin
  LStream := TMemoryStream.Create;
  try
    PutMagic(LStream, CSpanLeafMagic);
    PutU32(LStream, ArgoFormatVersion);
    PutU32(LStream, ACount);
    for LIndex := AStart to AStart + ACount - 1 do
    begin
      PutRaw(LStream, AEntries[LIndex].Span);
      PutU32(LStream, AEntries[LIndex].IslandID);
    end;
    Result := ToBytes(LStream);
  finally
    LStream.Free;
  end;
end;

function DecodeSpanLeaf(const ABytes: TBytes; out AEntries: TSpanEntries;
  out AError: String): Boolean;
var
  LIndex: Integer;
  LStream: TMemoryStream;
begin
  AEntries := nil;
  AError := '';
  LStream := FromBytes(ABytes);
  try
    try
      GetMagic(LStream, CSpanLeafMagic);
      if GetU32(LStream) <> ArgoFormatVersion then
      begin
        raise EReadError.Create('Unsupported Argo span page version');
      end;
      SetLength(AEntries, GetBoundedCount(LStream,
        ArgoIndexPageEntries, 8, 'Argo span page'));
      for LIndex := 0 to High(AEntries) do
      begin
        AEntries[LIndex].Span := GetRaw(LStream);
        AEntries[LIndex].IslandID := GetU32(LStream);
        if (AEntries[LIndex].IslandID = 0) or ((LIndex > 0) and
            (CompareRaw(AEntries[LIndex - 1].Span,
            AEntries[LIndex].Span) >= 0)) then
        begin
          raise EReadError.Create('Invalid Argo span page order');
        end;
      end;
      AtEnd(LStream);
      Result := True;
    except
      on LException: Exception do
      begin
        AError := LException.Message;
        Result := False;
      end;
    end;
  finally
    LStream.Free;
  end;
end;

function EncodeSpanRoot(const APages: TSpanPages): TBytes;
var
  LIndex: Integer;
  LStream: TMemoryStream;
begin
  LStream := TMemoryStream.Create;
  try
    PutMagic(LStream, CSpanRootMagic);
    PutU32(LStream, ArgoFormatVersion);
    PutU32(LStream, Length(APages));
    for LIndex := 0 to High(APages) do
    begin
      PutRaw(LStream, APages[LIndex].FirstSpan);
      PutRaw(LStream, APages[LIndex].LastSpan);
      PutRef(LStream, APages[LIndex].Reference);
    end;
    Result := ToBytes(LStream);
  finally
    LStream.Free;
  end;
end;

function DecodeSpanRoot(const ABytes: TBytes; out APages: TSpanPages;
  out AError: String): Boolean;
var
  LIndex: Integer;
  LStream: TMemoryStream;
begin
  APages := nil;
  AError := '';
  LStream := FromBytes(ABytes);
  try
    try
      GetMagic(LStream, CSpanRootMagic);
      if GetU32(LStream) <> ArgoFormatVersion then
      begin
        raise EReadError.Create('Unsupported Argo span root version');
      end;
      SetLength(APages, GetBoundedCount(LStream,
        CMaximumRootPages, 84, 'Argo span root'));
      for LIndex := 0 to High(APages) do
      begin
        APages[LIndex].FirstSpan := GetRaw(LStream);
        APages[LIndex].LastSpan := GetRaw(LStream);
        APages[LIndex].Reference := GetRef(LStream);
        if (CompareRaw(APages[LIndex].FirstSpan,
            APages[LIndex].LastSpan) > 0) or ((LIndex > 0) and
            (CompareRaw(APages[LIndex - 1].LastSpan,
            APages[LIndex].FirstSpan) >= 0)) then
        begin
          raise EReadError.Create('Invalid Argo span root order');
        end;
      end;
      AtEnd(LStream);
      Result := True;
    except
      on LException: Exception do
      begin
        AError := LException.Message;
        Result := False;
      end;
    end;
  finally
    LStream.Free;
  end;
end;

function ValidateDecodedObject(const AKind: TArgoObjectKind;
  const ABytes: TBytes; out APage: TArgoStore.TIndexPage; out AError: String): Boolean;
begin
  APage := Default(TArgoStore.TIndexPage);
  if AKind <> aokIndexPage then
  begin
    Exit(True);
  end;
  if Length(ABytes) < 8 then
  begin
    AError := 'Truncated Argo object';
    Exit(False);
  end;
  SetLength(APage.Magic, 8);
  Move(ABytes[0], APage.Magic[1], 8);
  if APage.Magic = CIdRootMagic then
  begin
    Exit(DecodeIdRoot(ABytes, APage.IdPages, AError));
  end;
  if APage.Magic = CIdLeafMagic then
  begin
    Exit(DecodeIdLeaf(ABytes, APage.IdEntries, AError));
  end;
  if APage.Magic = CSpanRootMagic then
  begin
    Exit(DecodeSpanRoot(ABytes, APage.SpanPages, AError));
  end;
  if APage.Magic = CSpanLeafMagic then
  begin
    Exit(DecodeSpanLeaf(ABytes, APage.SpanEntries, AError));
  end;
  AError := 'Unexpected Argo object type';
  Result := False;
end;

function EncodeManifest(const AModel, ARevision: String;
  const AIslandCount: Cardinal; const ALinkCount: QWord;
  const AMaxSpan: Cardinal; const AIdRoot, ASpanRoot: TObjectRef): TBytes;
var
  LStream: TMemoryStream;
begin
  LStream := TMemoryStream.Create;
  try
    PutMagic(LStream, CManifestMagic);
    PutU32(LStream, ArgoFormatVersion);
    PutString(LStream, AModel);
    PutString(LStream, ARevision);
    PutU32(LStream, AIslandCount);
    PutU64(LStream, ALinkCount);
    PutU32(LStream, AMaxSpan);
    PutRef(LStream, AIdRoot);
    PutRef(LStream, ASpanRoot);
    Result := ToBytes(LStream);
  finally
    LStream.Free;
  end;
end;

procedure QuickSortIslands(var AValues: TMuseIslands;
  const ALeft, ARight: Integer);
var
  LIndex: Integer;
  LOther: Integer;
  LPivot: Cardinal;
  LValue: TMuseIsland;
begin
  LIndex := ALeft;
  LOther := ARight;
  LPivot := AValues[(ALeft + ARight) div 2].Id;
  repeat
  begin
    while AValues[LIndex].Id < LPivot do
    begin
      Inc(LIndex);
    end;
    while AValues[LOther].Id > LPivot do
    begin
      Dec(LOther);
    end;
    if LIndex <= LOther then
    begin
      LValue := AValues[LIndex];
      AValues[LIndex] := AValues[LOther];
      AValues[LOther] := LValue;
      Inc(LIndex);
      Dec(LOther);
    end;
  end;
  until LIndex > LOther;
  if ALeft < LOther then
  begin
    QuickSortIslands(AValues, ALeft, LOther);
  end;
  if LIndex < ARight then
  begin
    QuickSortIslands(AValues, LIndex, ARight);
  end;
end;

procedure SortIslands(var AValues: TMuseIslands);
begin
  if Length(AValues) > 1 then
  begin
    QuickSortIslands(AValues, 0, High(AValues));
  end;
end;

procedure QuickSortSpans(var AValues: TSpanEntries;
  const ALeft, ARight: Integer);
var
  LIndex: Integer;
  LOther: Integer;
  LPivot: RawByteString;
  LValue: TSpanEntry;
begin
  LIndex := ALeft;
  LOther := ARight;
  LPivot := AValues[(ALeft + ARight) div 2].Span;
  repeat
  begin
    while CompareRaw(AValues[LIndex].Span, LPivot) < 0 do
    begin
      Inc(LIndex);
    end;
    while CompareRaw(AValues[LOther].Span, LPivot) > 0 do
    begin
      Dec(LOther);
    end;
    if LIndex <= LOther then
    begin
      LValue := AValues[LIndex];
      AValues[LIndex] := AValues[LOther];
      AValues[LOther] := LValue;
      Inc(LIndex);
      Dec(LOther);
    end;
  end;
  until LIndex > LOther;
  if ALeft < LOther then
  begin
    QuickSortSpans(AValues, ALeft, LOther);
  end;
  if LIndex < ARight then
  begin
    QuickSortSpans(AValues, LIndex, ARight);
  end;
end;

procedure SortSpans(var AValues: TSpanEntries);
begin
  if Length(AValues) > 1 then
  begin
    QuickSortSpans(AValues, 0, High(AValues));
  end;
end;

function HasIsland(const AValues: TMuseIslands; const AID: Cardinal): Boolean;
var
  LHigh: Integer;
  LLow: Integer;
  LMiddle: Integer;
begin
  LLow := 0;
  LHigh := High(AValues);
  while LLow <= LHigh do
  begin
    LMiddle := LLow + ((LHigh - LLow) div 2);
    if AValues[LMiddle].Id = AID then
    begin
      Exit(True);
    end;
    if AValues[LMiddle].Id < AID then
    begin
      LLow := LMiddle + 1;
    end
    else
    begin
      LHigh := LMiddle - 1;
    end;
  end;
  Result := False;
end;

function FindIslandIndex(const AValues: TMuseIslands; const AID: Cardinal;
  out AIndex: Integer): Boolean;
var
  LHigh: Integer;
  LLow: Integer;
begin
  LLow := 0;
  LHigh := High(AValues);
  while LLow <= LHigh do
  begin
    AIndex := LLow + ((LHigh - LLow) div 2);
    if AValues[AIndex].Id = AID then
    begin
      Exit(True);
    end;
    if AValues[AIndex].Id < AID then
    begin
      LLow := AIndex + 1;
    end
    else
    begin
      LHigh := AIndex - 1;
    end;
  end;
  AIndex := -1;
  Result := False;
end;

function IslandHasSpan(const AIsland: TMuseIsland;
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

function WriteObject(const ARoot: String; const ABytes: TBytes;
  out AReference: TObjectRef; out AError: String): Boolean;
var
  LExisting: TBytes;
  LFile: TFileStream;
  LPath: String;
  LTemporary: String;
  LGuid: TGuid;
begin
  Result := False;
  AError := '';
  if Length(ABytes) > CMaximumObjectBytes then
  begin
    AError := 'Argo object exceeds its size limit';
    Exit;
  end;
  AReference.ObjectID := ArgoSha256(ABytes);
  AReference.Size := Length(ABytes);
  LPath := ObjectFile(ARoot, AReference.ObjectID);
  try
    ForceDirectories(ExtractFileDir(LPath));
    if FileExists(LPath) then
    begin
      LFile := TFileStream.Create(LPath, fmOpenRead or fmShareDenyWrite);
      try
        if LFile.Size <> Length(ABytes) then
        begin
          raise EWriteError.Create('Existing Argo object has the wrong size');
        end;
        SetLength(LExisting, LFile.Size);
        if LFile.Size > 0 then
        begin
          LFile.ReadBuffer(LExisting[0], LFile.Size);
        end;
      finally
        LFile.Free;
      end;
      if ArgoSha256(LExisting) <> AReference.ObjectID then
      begin
        raise EWriteError.Create('Existing Argo object is damaged');
      end;
      Exit(True);
    end;
    CreateGUID(LGuid);
    LTemporary := ExtractFilePath(LPath) + GUIDToString(LGuid) + '.tmp';
    LFile := TFileStream.Create(LTemporary, fmCreate);
    try
      if Length(ABytes) > 0 then
      begin
        LFile.WriteBuffer(ABytes[0], Length(ABytes));
      end;
      if not FileFlush(LFile.Handle) then
      begin
        raise EWriteError.Create('Could not flush Argo object');
      end;
    finally
      LFile.Free;
    end;
    if not RenameFile(LTemporary, LPath) then
    begin
      if FileExists(LPath) then
      begin
        LFile := TFileStream.Create(LPath, fmOpenRead or fmShareDenyWrite);
        try
          if LFile.Size <> Length(ABytes) then
          begin
            raise EWriteError.Create(
              'Concurrent Argo object has the wrong size');
          end;
          SetLength(LExisting, LFile.Size);
          if LFile.Size > 0 then
          begin
            LFile.ReadBuffer(LExisting[0], LFile.Size);
          end;
        finally
          LFile.Free;
        end;
        if ArgoSha256(LExisting) <> AReference.ObjectID then
        begin
          raise EWriteError.Create('Concurrent Argo object is damaged');
        end;
      end
      else
      begin
        raise EWriteError.Create('Could not publish Argo object');
      end;
    end;
    Result := True;
  except
    on LException: Exception do
    begin
      AError := LException.Message;
    end;
  end;
  if (LTemporary <> '') and FileExists(LTemporary) then
  begin
    DeleteFile(LTemporary);
  end;
end;

class function TArgoWriter.WriteModel(const ARoot, AModelID,
  ARevisionID: String; const AIslands: TMuseIslands;
  out AError: String): Boolean;
var
  LBytes: TBytes;
  LCount: Integer;
  LIdEntries: TIdEntries;
  LIdPages: TIdPages;
  LIndex: Integer;
  LIsland: TMuseIsland;
  LIslandBytes: TByteArrays;
  LIslands: TMuseIslands;
  LLink: TIslandLink;
  LLinkCount: QWord;
  LManifest: TBytes;
  LManifestStream: TFileStream;
  LMaxSpan: Cardinal;
  LPage: Integer;
  LPack: TMemoryStream;
  LPackStart: Integer;
  LPackReference: TObjectRef;
  LRoot: TObjectRef;
  LSpan: RawByteString;
  LSpanEntries: TSpanEntries;
  LSpanIndex: Integer;
  LSpanPages: TSpanPages;
  LSpanRoot: TObjectRef;
  LTarget: String;
  LTargetIndex: Integer;
  LTemporary: String;
  LGuid: TGuid;
  LLease: TLifecycleLease;
begin
  Result := False;
  AError := '';
  if not AcquireStorageLease(ARoot, lmShared, LLease, AError) then
  begin
    Exit;
  end;
  try
  try
    if (not IsArgoIdentifier(AModelID)) or
        (not IsArgoIdentifier(ARevisionID)) then
    begin
      raise EArgumentException.Create('Argo model and revision IDs must be path-safe');
    end;
    LTarget := ManifestFile(ARoot, ARevisionID);
    if FileExists(LTarget) then
    begin
      raise EWriteError.Create('Argo revision already exists');
    end;
    LIslands := Copy(AIslands);
    SortIslands(LIslands);
    LSpanIndex := 0;
    for LIndex := 0 to High(LIslands) do
    begin
      LIsland := LIslands[LIndex];
      if (LIsland.Id = 0) or ((LIndex > 0) and
          (LIslands[LIndex - 1].Id = LIsland.Id)) then
      begin
        raise EArgumentException.Create(
          'Island IDs must be unique and positive');
      end;
      Inc(LSpanIndex, Length(LIsland.Spans));
      if LSpanIndex > CMaximumIslandItems then
      begin
        raise EArgumentException.Create('Argo model has too many spans');
      end;
      for LLink in LIsland.Links do
      begin
        if (not FindIslandIndex(LIslands, LLink.Target, LTargetIndex)) or
            (LLink.Cue = '') or (LLink.Support < 0) or
            (LLink.Conflict < 0) or (LLink.Stops < 0) or
            (LLink.Stops > LLink.Support) or (LLink.MaxDistance < 0) or
            (LLink.ExactDistance and ((LLink.Given = '') or
            (LLink.MaxDistance < Length(LLink.Given)))) then
        begin
          raise EArgumentException.Create('Invalid Argo island link');
        end;
        { Empty terminal values represent end-of-reply links and have no
          emitted span; nonempty emitted values must be owned by Target. }
        if (LLink.Value <> '') and
            (not IslandHasSpan(LIslands[LTargetIndex], LLink.Value)) then
        begin
          raise EArgumentException.Create(
            'Argo island link target does not own its value');
        end;
      end;
    end;
    SetLength(LSpanEntries, LSpanIndex);
    LSpanIndex := 0;
    for LIsland in LIslands do
    begin
      for LSpan in LIsland.Spans do
      begin
        LSpanEntries[LSpanIndex].Span := LSpan;
        LSpanEntries[LSpanIndex].IslandID := LIsland.Id;
        Inc(LSpanIndex);
      end;
    end;
    SortSpans(LSpanEntries);
    for LIndex := 1 to High(LSpanEntries) do
    begin
      if CompareRaw(LSpanEntries[LIndex - 1].Span,
          LSpanEntries[LIndex].Span) = 0 then
      begin
        raise EArgumentException.Create(
          'A span may belong to only one island');
      end;
    end;
    SetLength(LIdEntries, Length(LIslands));
    SetLength(LIslandBytes, Length(LIslands));
    LSpanIndex := 0;
    LLinkCount := 0;
    LMaxSpan := 0;
    for LIndex := 0 to High(LIslands) do
    begin
      LIsland := LIslands[LIndex];
      Inc(LLinkCount, Length(LIsland.Links));
      for LSpan in LIsland.Spans do
      begin
        if Cardinal(Length(LSpan)) > LMaxSpan then
        begin
          LMaxSpan := Length(LSpan);
        end;
      end;
      LIslandBytes[LIndex] := EncodeIsland(LIsland);
      LIdEntries[LIndex].Id := LIsland.Id;
    end;

    SetLength(LIdPages, (Length(LIdEntries) + ArgoIndexPageEntries - 1) div ArgoIndexPageEntries);
    for LPage := 0 to High(LIdPages) do
    begin
      LIndex := LPage * ArgoIndexPageEntries;
      LCount := Length(LIdEntries) - LIndex;
      if LCount > ArgoIndexPageEntries then
      begin
        LCount := ArgoIndexPageEntries;
      end;
      LPack := TMemoryStream.Create;
      try
        LPackStart := LIndex;
        for LSpanIndex := LIndex to LIndex + LCount - 1 do
        begin
          if Length(LIslandBytes[LSpanIndex]) > CMaximumObjectBytes then
          begin
            raise EWriteError.Create('Encoded Argo island exceeds object limit');
          end;
          if (LPack.Size > 0) and
              (Length(LIslandBytes[LSpanIndex]) >
              CMaximumObjectBytes - LPack.Size) then
          begin
            LBytes := ToBytes(LPack);
            if not WriteObject(ARoot, LBytes, LPackReference, AError) then
            begin
              Exit;
            end;
            while LPackStart < LSpanIndex do
            begin
              LIdEntries[LPackStart].Artifact := LPackReference;
              Inc(LPackStart);
            end;
            LPack.Clear;
          end;
          LIdEntries[LSpanIndex].Offset := LPack.Position;
          LIdEntries[LSpanIndex].Length := Length(LIslandBytes[LSpanIndex]);
          if Length(LIslandBytes[LSpanIndex]) > 0 then
          begin
            LPack.WriteBuffer(LIslandBytes[LSpanIndex][0],
              Length(LIslandBytes[LSpanIndex]));
          end;
        end;
        LBytes := ToBytes(LPack);
        if not WriteObject(ARoot, LBytes, LPackReference, AError) then
        begin
          Exit;
        end;
        while LPackStart < LIndex + LCount do
        begin
          LIdEntries[LPackStart].Artifact := LPackReference;
          Inc(LPackStart);
        end;
      finally
        LPack.Free;
      end;
      LBytes := EncodeIdLeaf(LIdEntries, LIndex, LCount);
      if not WriteObject(ARoot, LBytes, LIdPages[LPage].Reference, AError) then
      begin
        Exit;
      end;
      LIdPages[LPage].FirstID := LIdEntries[LIndex].Id;
      LIdPages[LPage].LastID := LIdEntries[LIndex + LCount - 1].Id;
    end;
    LBytes := EncodeIdRoot(LIdPages);
    if not WriteObject(ARoot, LBytes, LRoot, AError) then
    begin
      Exit;
    end;

    SetLength(LSpanPages, (Length(LSpanEntries) + ArgoIndexPageEntries - 1) div
      ArgoIndexPageEntries);
    for LPage := 0 to High(LSpanPages) do
    begin
      LIndex := LPage * ArgoIndexPageEntries;
      LCount := Length(LSpanEntries) - LIndex;
      if LCount > ArgoIndexPageEntries then
      begin
        LCount := ArgoIndexPageEntries;
      end;
      LBytes := EncodeSpanLeaf(LSpanEntries, LIndex, LCount);
      if not WriteObject(ARoot, LBytes, LSpanPages[LPage].Reference, AError) then
      begin
        Exit;
      end;
      LSpanPages[LPage].FirstSpan := LSpanEntries[LIndex].Span;
      LSpanPages[LPage].LastSpan := LSpanEntries[LIndex + LCount - 1].Span;
    end;
    LBytes := EncodeSpanRoot(LSpanPages);
    if not WriteObject(ARoot, LBytes, LSpanRoot, AError) then
    begin
      Exit;
    end;

    LManifest := EncodeManifest(AModelID, ARevisionID, Length(LIslands),
      LLinkCount, LMaxSpan, LRoot, LSpanRoot);
    ForceDirectories(ExtractFileDir(LTarget));
    CreateGUID(LGuid);
    LTemporary := LTarget + '.tmp-' + GUIDToString(LGuid);
    LManifestStream := TFileStream.Create(LTemporary, fmCreate);
    try
      if Length(LManifest) > 0 then
      begin
        LManifestStream.WriteBuffer(LManifest[0], Length(LManifest));
      end;
      if not FileFlush(LManifestStream.Handle) then
      begin
        raise EWriteError.Create('Could not flush Argo manifest');
      end;
    finally
      LManifestStream.Free;
    end;
    if not PublishNewFile(LTemporary, LTarget) then
    begin
      raise EWriteError.Create('Could not publish Argo manifest');
    end;
    Result := True;
  except
    on LException: Exception do
    begin
      AError := LException.Message;
    end;
  end;
  if (LTemporary <> '') and FileExists(LTemporary) then
  begin
    DeleteFile(LTemporary);
  end;
  finally
    LLease.Free;
  end;
end;

class function TArgoWriter.RevisionExists(const ARoot,
  ARevisionID: String): Boolean;
begin
  Result := IsArgoIdentifier(ARevisionID) and
    FileExists(ManifestFile(ARoot, ARevisionID));
end;

class function TArgoWriter.RemoveRevision(const ARoot,
  ARevisionID: String; out AError: String): Boolean;
var
  LLease: TLifecycleLease;
  LPath: String;
begin
  AError := '';
  if not IsArgoIdentifier(ARevisionID) then
  begin
    AError := 'Invalid Argo revision ID';
    Exit(False);
  end;
  if not AcquireStorageLease(ARoot, lmExclusive, LLease, AError) then
  begin
    Exit(False);
  end;
  try
  if IsRevisionPinned(ARoot, ARevisionID, AError) then
  begin
    if AError = '' then
    begin
      AError := 'Argo revision is pinned by an active reader';
    end;
    Exit(False);
  end;
  LPath := ManifestFile(ARoot, ARevisionID);
  if (not FileExists(LPath)) or DeleteFile(LPath) then
  begin
    RemoveDir(RevisionDir(ARoot, ARevisionID));
    Exit(True);
  end;
  AError := 'Could not remove Argo revision manifest';
  Result := False;
  finally
    LLease.Free;
  end;
end;

class function TArgoWriter.AcquireRevisionPin(const ARoot,
  ARevisionID: String; out APinToken, AError: String): TReadStatus;
begin
  Result := AcquireRevisionPin(ARoot, ARevisionID, '', '', APinToken, AError);
end;

class function TArgoWriter.AcquireRevisionPin(const ARoot,
  ARevisionID, AOwnerDigest, AOperationID: String; out APinToken,
  AError: String): TReadStatus;
var
  LDisappeared: Boolean;
  LExisting: TArgoPinInfo;
  LGuid: TGuid;
  LIdempotent: Boolean;
  LLease: TLifecycleLease;
  LOwner: String;
  LPath: String;
  LReadError: String;
  LStream: TFileStream;
  LTemporary: String;
  LText: RawByteString;
  LToken: String;
begin
  APinToken := '';
  AError := '';
  if not IsArgoIdentifier(ARevisionID) then
  begin
    AError := 'Invalid Argo revision ID';
    Exit(rsIncompatible);
  end;
  LIdempotent := (AOwnerDigest <> '') or (AOperationID <> '');
  LOwner := LowerCase(AOwnerDigest);
  if LIdempotent and
      ((not IsDigest(LOwner)) or (not IsArgoIdentifier(AOperationID))) then
  begin
    AError := 'Invalid Argo pin operation identity';
    Exit(rsIncompatible);
  end;
  if not AcquireStorageLease(ARoot, lmShared, LLease, AError) then
  begin
    Exit(rsUnavailable);
  end;
  LTemporary := '';
  LPath := '';
  try
    try
      if LIdempotent then
      begin
        LToken := OperationPinToken(LOwner, AOperationID);
        LPath := PinFile(ARoot, LToken);
        if DirectoryExists(LPath) then
        begin
          AError := 'Invalid Argo pin directory entry';
          Exit(rsDamaged);
        end;
        if FileExists(LPath) then
        begin
          if not ReadSinglePinRecord(LToken, LPath, LExisting,
              LDisappeared, LReadError) then
          begin
            AError := LReadError;
            Exit(rsDamaged);
          end;
          if not LDisappeared then
          begin
            if (LExisting.OwnerDigest <> LOwner) or
                (LExisting.OperationID <> AOperationID) or
                (LExisting.RevisionID <> ARevisionID) then
            begin
              AError := 'Operation ID already pinned a different revision';
              Exit(rsIncompatible);
            end;
            if not FileExists(ManifestFile(ARoot, ARevisionID)) then
            begin
              AError := 'Argo revision is missing';
              Exit(rsMissing);
            end;
            APinToken := LToken;
            Exit(rsReady);
          end;
        end;
      end;
      if not FileExists(ManifestFile(ARoot, ARevisionID)) then
      begin
        AError := 'Argo revision is missing';
        Exit(rsMissing);
      end;
      if not LIdempotent then
      begin
        CreateGUID(LGuid);
        LToken := LowerCase(StringReplace(StringReplace(
          GUIDToString(LGuid), '{', '', [rfReplaceAll]), '}', '', [rfReplaceAll]));
        LToken := StringReplace(LToken, '-', '_', [rfReplaceAll]);
        LPath := PinFile(ARoot, LToken);
      end;
      if not ForceDirectories(PinDir(ARoot)) then
      begin
        raise EWriteError.Create('Could not create Argo pin directory');
      end;
      CreateGUID(LGuid);
      LTemporary := LPath + '.tmp-' + GUIDToString(LGuid);
      LStream := TFileStream.Create(LTemporary, fmCreate);
      try
        if LIdempotent then
        begin
          LText := UTF8Encode(ARevisionID + #10 + 'op=' + LOwner + '|' +
            AOperationID);
        end
        else
        begin
          LText := UTF8Encode(ARevisionID);
        end;
        if Length(LText) > 0 then
        begin
          LStream.WriteBuffer(LText[1], Length(LText));
        end;
        if not FileFlush(LStream.Handle) then
        begin
          raise EWriteError.Create('Could not flush Argo revision pin');
        end;
      finally
        LStream.Free;
      end;
      if not PublishNewFile(LTemporary, LPath) then
      begin
        if LIdempotent and FileExists(LPath) then
        begin
          if FileExists(LTemporary) then
          begin
            DeleteFile(LTemporary);
          end;
          LTemporary := '';
          if not ReadSinglePinRecord(LToken, LPath, LExisting,
              LDisappeared, LReadError) or LDisappeared then
          begin
            AError := 'Could not verify concurrent Argo revision pin';
            Exit(rsUnavailable);
          end;
          if (LExisting.OwnerDigest <> LOwner) or
              (LExisting.OperationID <> AOperationID) or
              (LExisting.RevisionID <> ARevisionID) then
          begin
            AError := 'Operation ID already pinned a different revision';
            Exit(rsIncompatible);
          end;
          APinToken := LToken;
          Exit(rsReady);
        end;
        raise EWriteError.Create('Could not publish Argo revision pin');
      end;
      LTemporary := '';
      APinToken := LToken;
      Result := rsReady;
    except
      on LException: Exception do
      begin
        if (LTemporary <> '') and FileExists(LTemporary) then
        begin
          DeleteFile(LTemporary);
        end;
        APinToken := '';
        AError := 'Could not acquire Argo revision pin: ' +
          LException.Message;
        Result := rsUnavailable;
      end;
    end;
  finally
    LLease.Free;
  end;
end;

class function TArgoWriter.ReleaseRevisionPin(const ARoot,
  APinToken: String; out AError: String): Boolean;
var
  LAttempt: Integer;
  LPath: String;
begin
  AError := '';
  if not IsArgoIdentifier(APinToken) then
  begin
    AError := 'Invalid Argo pin token';
    Exit(False);
  end;
  LPath := PinFile(ARoot, APinToken);
  for LAttempt := 0 to 99 do
  begin
    if (not FileExists(LPath)) or DeleteFile(LPath) then
    begin
      Exit(True);
    end;
    Sleep(10);
  end;
  Result := False;
  if not Result then
  begin
    AError := 'Could not release Argo revision pin';
  end;
end;

procedure AddArtifactReference(var AReferences: TArgoArtifactReferences;
  const AKind: TArgoObjectKind; const AObjectID: String;
  const ASize: Int64; const ADigest: String);
var
  LIndex: Integer;
begin
  for LIndex := 0 to High(AReferences) do
  begin
    if (AReferences[LIndex].Kind = AKind) and
        (AReferences[LIndex].ObjectID = AObjectID) then
    begin
      Exit;
    end;
  end;
  SetLength(AReferences, Length(AReferences) + 1);
  AReferences[High(AReferences)].Kind := AKind;
  AReferences[High(AReferences)].ObjectID := AObjectID;
  AReferences[High(AReferences)].Size := ASize;
  AReferences[High(AReferences)].Digest := ADigest;
end;

class function TArgoWriter.ListRevisionObjects(const ARoot,
  ARevisionID: String; out AReferences: TArgoArtifactReferences;
  out AError: String): TReadStatus;
var
  LBytes: TBytes;
  LEntries: TIdEntries;
  LEntry: TIdEntry;
  LFile: TFileStream;
  LPage: TIdPage;
  LPages: TIdPages;
  LReader: TArgoStore;
  LSpanPage: TSpanPage;
  LSpanPages: TSpanPages;
begin
  AReferences := nil;
  AError := '';
  LReader := TArgoStore.Create(ARoot, ARevisionID, 0);
  try
    Result := LReader.OpenStatus;
    if Result <> rsReady then
    begin
      AError := LReader.LastError;
      Exit;
    end;
    LFile := TFileStream.Create(ManifestFile(ARoot, ARevisionID),
      fmOpenRead or fmShareDenyWrite);
    try
      SetLength(LBytes, LFile.Size);
      if LFile.Size > 0 then
      begin
        LFile.ReadBuffer(LBytes[0], LFile.Size);
      end;
    finally
      LFile.Free;
    end;
    AddArtifactReference(AReferences, aokManifest, 'manifest',
      Length(LBytes), ArgoSha256(LBytes));
    AddArtifactReference(AReferences, aokIndexPage, LReader.FIdRootID,
      LReader.FIdRootSize, LReader.FIdRootID);
    AddArtifactReference(AReferences, aokIndexPage, LReader.FSpanRootID,
      LReader.FSpanRootSize, LReader.FSpanRootID);
    Result := LReader.ReadVerifiedObject(aokIndexPage, LReader.FIdRootID,
      LReader.FIdRootSize, LBytes, AError);
    if (Result <> rsReady) or (not DecodeIdRoot(LBytes, LPages, AError)) then
    begin
      Exit(rsDamaged);
    end;
    for LPage in LPages do
    begin
      AddArtifactReference(AReferences, aokIndexPage,
        LPage.Reference.ObjectID, LPage.Reference.Size,
        LPage.Reference.ObjectID);
      Result := LReader.ReadVerifiedObject(aokIndexPage,
        LPage.Reference.ObjectID, LPage.Reference.Size, LBytes, AError);
      if (Result <> rsReady) or
          (not DecodeIdLeaf(LBytes, LEntries, AError)) then
      begin
        Exit(rsDamaged);
      end;
      for LEntry in LEntries do
      begin
        AddArtifactReference(AReferences, aokIsland,
          LEntry.Artifact.ObjectID, LEntry.Artifact.Size,
          LEntry.Artifact.ObjectID);
      end;
    end;
    Result := LReader.ReadVerifiedObject(aokIndexPage, LReader.FSpanRootID,
      LReader.FSpanRootSize, LBytes, AError);
    if (Result <> rsReady) or
        (not DecodeSpanRoot(LBytes, LSpanPages, AError)) then
    begin
      Exit(rsDamaged);
    end;
    for LSpanPage in LSpanPages do
    begin
      AddArtifactReference(AReferences, aokIndexPage,
        LSpanPage.Reference.ObjectID, LSpanPage.Reference.Size,
        LSpanPage.Reference.ObjectID);
    end;
    Result := rsReady;
  finally
    LReader.Free;
  end;
end;

class function TArgoWriter.ListRevisions(const ARoot: String;
  out ARevisionIDs: TArgoRevisionIDs; out AError: String): Boolean;
var
  LSearch: TSearchRec;
begin
  ARevisionIDs := nil;
  AError := '';
  Result := True;
  if FindFirst(Combine(Combine(ARoot, 'revisions'), '*'),
      faDirectory, LSearch) <> 0 then
  begin
    Exit;
  end;
  try
    repeat
      if ((LSearch.Attr and faDirectory) <> 0) and
          IsArgoIdentifier(LSearch.Name) and
          FileExists(ManifestFile(ARoot, LSearch.Name)) then
      begin
        SetLength(ARevisionIDs, Length(ARevisionIDs) + 1);
        ARevisionIDs[High(ARevisionIDs)] := LSearch.Name;
      end;
    until FindNext(LSearch) <> 0;
  finally
    FindClose(LSearch);
  end;
end;

class function TArgoWriter.ListPinnedRevisions(const ARoot: String;
  out ARevisionIDs: TArgoRevisionIDs; out AError: String): Boolean;
var
  LLease: TLifecycleLease;
begin
  ARevisionIDs := nil;
  AError := '';
  if not AcquireStorageLease(ARoot, lmShared, LLease, AError) then
  begin
    Exit(False);
  end;
  try
    Result := LoadPinnedRevisions(ARoot, ARevisionIDs, AError);
  finally
    LLease.Free;
  end;
end;

class function TArgoWriter.ListPinRecords(const ARoot: String;
  out APins: TArgoPinInfos; out AError: String): Boolean;
var
  LIndex: Integer;
  LLease: TLifecycleLease;
  LSort: Integer;
  LSwap: TArgoPinInfo;
begin
  APins := nil;
  AError := '';
  if not AcquireStorageLease(ARoot, lmShared, LLease, AError) then
  begin
    Exit(False);
  end;
  try
    Result := LoadPinRecords(ARoot, APins, AError);
    if Result then
    begin
      for LIndex := 0 to High(APins) - 1 do
      begin
        for LSort := LIndex + 1 to High(APins) do
        begin
          if APins[LSort].Token < APins[LIndex].Token then
          begin
            LSwap := APins[LIndex];
            APins[LIndex] := APins[LSort];
            APins[LSort] := LSwap;
          end;
        end;
      end;
    end;
  finally
    LLease.Free;
  end;
end;

class function TArgoWriter.RecoverOrphanPin(const ARoot, APinToken, AActorID,
  AReason: String; out ARemoved: Boolean; out AError: String): Boolean;
var
  LAuditLine: RawByteString;
  LAuditPath: String;
  LDisappeared: Boolean;
  LInfo: TArgoPinInfo;
  LLease: TLifecycleLease;
  LPath: String;
  LReadError: String;
  LRevisionLabel: String;
  LReasonText: String;
  LStream: TFileStream;
begin
  ARemoved := False;
  AError := '';
  Result := False;
  if not IsArgoIdentifier(APinToken) then
  begin
    AError := 'Invalid Argo pin token';
    Exit;
  end;
  if not IsArgoIdentifier(AActorID) then
  begin
    AError := 'Invalid Argo recovery actor ID';
    Exit;
  end;
  LReasonText := SafeAuditText(AReason);
  if LReasonText = '' then
  begin
    AError := 'Orphan pin recovery requires a non-empty reason';
    Exit;
  end;
  if not AcquireStorageLease(ARoot, lmExclusive, LLease, AError) then
  begin
    Exit;
  end;
  try
    LPath := PinFile(ARoot, APinToken);
    if DirectoryExists(LPath) then
    begin
      AError := 'Cannot recover a directory pin entry';
      Exit;
    end;
    if not FileExists(LPath) then
    begin
      Exit(True);
    end;
    if ReadSinglePinRecord(APinToken, LPath, LInfo, LDisappeared,
        LReadError) and (not LDisappeared) then
    begin
      LRevisionLabel := LInfo.RevisionID;
    end
    else
    begin
      LRevisionLabel := 'corrupt';
    end;
    if not DeleteFile(LPath) then
    begin
      AError := 'Could not remove orphan Argo revision pin';
      Exit;
    end;
    ARemoved := True;
    try
      LAuditPath := Combine(PinDir(ARoot), 'recovery.audit');
      LAuditLine := UTF8Encode(IntToStr(DateTimeToUnix(Now, False)) + '|' +
        AActorID + '|' + APinToken + '|' + LRevisionLabel + '|' +
        LReasonText + #10);
      if FileExists(LAuditPath) then
      begin
        LStream := TFileStream.Create(LAuditPath,
          fmOpenReadWrite or fmShareDenyWrite);
      end
      else
      begin
        LStream := TFileStream.Create(LAuditPath, fmCreate);
      end;
      try
        LStream.Position := LStream.Size;
        LStream.WriteBuffer(LAuditLine[1], Length(LAuditLine));
        FileFlush(LStream.Handle);
      finally
        LStream.Free;
      end;
    except
      on Exception do
      begin
        { Audit append is best-effort once the orphan pin has been removed. }
      end;
    end;
    Result := True;
  finally
    LLease.Free;
  end;
end;

constructor TArgoPinGuard.Create(const ALease: TLifecycleLease);
begin
  inherited Create;
  FLease := ALease;
end;

destructor TArgoPinGuard.Destroy;
begin
  FLease.Free;
  inherited Destroy;
end;

class function TArgoWriter.AcquirePinnedRevisionGuard(const ARoot: String;
  out ARevisionIDs: TArgoRevisionIDs; out AGuard: IArgoPinGuard;
  out AError: String): Boolean;
var
  LLease: TLifecycleLease;
begin
  ARevisionIDs := nil;
  AGuard := nil;
  AError := '';
  if not AcquireStorageLease(ARoot, lmExclusive, LLease, AError) then
  begin
    Exit(False);
  end;
  if not LoadPinnedRevisions(ARoot, ARevisionIDs, AError) then
  begin
    LLease.Free;
    Exit(False);
  end;
  AGuard := TArgoPinGuard.Create(LLease);
  Result := True;
end;

constructor TLocalTransport.Create(const ARoot: String;
  const AEnablePins: Boolean);
begin
  inherited Create;
  FRoot := ExpandFileName(ARoot);
  FPinEnabled := AEnablePins;
end;

function TLocalTransport.ReadObjectRange(const ARevisionID,
  AObjectID: String; const AKind: TArgoObjectKind; const AOffset: Int64;
  const ACount: Integer; const AExpectedSize: Int64;
  const AExpectedDigest: String; out ABytes: TBytes;
  out ATotalSize: Int64; out AError: String): TReadStatus;
var
  LFile: TFileStream;
  LPath: String;
  LReadCount: Int64;
begin
  ABytes := nil;
  ATotalSize := 0;
  AError := '';
  if not IsArgoIdentifier(ARevisionID) then
  begin
    AError := 'Invalid Argo revision ID';
    Exit(rsIncompatible);
  end;
  if AKind = aokManifest then
  begin
    LPath := ManifestFile(FRoot, ARevisionID);
  end
  else
  begin
    if not IsDigest(AObjectID) then
    begin
      AError := 'Invalid Argo object ID';
      Exit(rsIncompatible);
    end;
    LPath := ObjectFile(FRoot, AObjectID);
  end;
  if not FileExists(LPath) then
  begin
    AError := 'Argo object is missing';
    Exit(rsMissing);
  end;
  try
    LFile := TFileStream.Create(LPath, fmOpenRead or fmShareDenyNone);
    try
      ATotalSize := LFile.Size;
      if (AExpectedSize >= 0) and (ATotalSize <> AExpectedSize) then
      begin
        AError := 'Argo object size does not match its reference';
        Exit(rsDamaged);
      end;
      if (AOffset < 0) or (AOffset > ATotalSize) then
      begin
        AError := 'Invalid Argo object offset';
        Exit(rsIncompatible);
      end;
      if ACount < 0 then
      begin
        LReadCount := ATotalSize - AOffset;
      end
      else
      begin
        LReadCount := ACount;
      end;
      if (LReadCount < 0) or (LReadCount > ATotalSize - AOffset) then
      begin
        AError := 'Argo object range is truncated';
        Exit(rsDamaged);
      end;
      if LReadCount > CMaximumObjectBytes then
      begin
        AError := 'Argo object exceeds the read limit';
        Exit(rsIncompatible);
      end;
      SetLength(ABytes, LReadCount);
      LFile.Position := AOffset;
      if LReadCount > 0 then
      begin
        LFile.ReadBuffer(ABytes[0], LReadCount);
      end;
    finally
      LFile.Free;
    end;
  except
    on LException: Exception do
    begin
      AError := 'Argo local object read failed';
      Exit(rsUnavailable);
    end;
  end;
  Result := rsReady;
end;

function TLocalTransport.AcquireRevisionPin(const ARevisionID: String;
  out APinToken, AError: String): TReadStatus;
begin
  if not FPinEnabled then
  begin
    APinToken := '';
    AError := '';
    Exit(rsReady);
  end;
  Result := TArgoWriter.AcquireRevisionPin(FRoot, ARevisionID,
    APinToken, AError);
end;

function TLocalTransport.ReleaseRevisionPin(const APinToken: String;
  out AError: String): Boolean;
begin
  Result := TArgoWriter.ReleaseRevisionPin(FRoot, APinToken, AError);
end;

constructor TArgoStore.Create(const ARoot, ARevisionID: String;
  const ACacheCapacity: Integer);
begin
  Create(ARevisionID, TLocalTransport.Create(ARoot), ACacheCapacity);
end;

constructor TArgoStore.Create(const ARevisionID: String;
  const ATransport: IArgoArtifactTransport; const ACacheCapacity: Integer);
begin
  inherited Create;
  FLock := TCriticalSection.Create;
  FRevisionID := ARevisionID;
  FTransport := ATransport;
  if ACacheCapacity > 0 then
  begin
    FCacheCapacity := ACacheCapacity;
  end
  else
  begin
    FCacheCapacity := 0;
  end;
  if not Assigned(FTransport) then
  begin
    FOpenStatus := rsUnavailable;
    FError := 'Argo transport is not assigned';
  end
  else
  begin
    if Supports(FTransport, IArgoRevisionPinTransport, FPinTransport) then
    begin
      FOpenStatus := FPinTransport.AcquireRevisionPin(FRevisionID,
        FPinToken, FError);
    end
    else
    begin
      FOpenStatus := rsReady;
    end;
    if FOpenStatus = rsReady then
    begin
      FOpenStatus := LoadManifest;
    end;
  end;
end;

destructor TArgoStore.Destroy;
var
  LError: String;
begin
  if Assigned(FPinTransport) and (FPinToken <> '') then
  begin
    FPinTransport.ReleaseRevisionPin(FPinToken, LError);
  end;
  FLock.Free;
  inherited Destroy;
end;

function TArgoStore.LoadManifest: TReadStatus;
var
  LBytes: TBytes;
  LReference: TObjectRef;
  LStarted: QWord;
  LStream: TMemoryStream;
  LTotal: Int64;
begin
  LStarted := GetTickCount64;
  Result := FTransport.ReadObjectRange(FRevisionID, 'manifest', aokManifest,
    0, -1, -1, '', LBytes, LTotal, FError);
  Inc(FStats.ElapsedMilliseconds, GetTickCount64 - LStarted);
  if Result <> rsReady then
  begin
    Exit;
  end;
  Inc(FStats.ManifestReads);
  Inc(FStats.BytesRead, Length(LBytes));
  if (LTotal <> Length(LBytes)) or (Length(LBytes) > CMaximumObjectBytes) then
  begin
    FError := 'Invalid Argo manifest length';
    Exit(rsDamaged);
  end;
  LStream := FromBytes(LBytes);
  try
    try
      GetMagic(LStream, CManifestMagic);
      if GetU32(LStream) <> ArgoFormatVersion then
      begin
        FError := 'Unsupported Argo manifest version';
        Exit(rsIncompatible);
      end;
      FModelID := GetString(LStream);
      if not IsArgoIdentifier(FModelID) then
      begin
        raise EReadError.Create('Invalid Argo model ID');
      end;
      if GetString(LStream) <> FRevisionID then
      begin
        raise EReadError.Create('Argo revision does not match its manifest');
      end;
      FIslandCount := GetU32(LStream);
      if FIslandCount > CMaximumIslandItems then
      begin
        raise EReadError.Create('Argo manifest island count exceeds limit');
      end;
      FLinkCount := GetU64(LStream);
      FMaxSpan := GetU32(LStream);
      LReference := GetRef(LStream);
      FIdRootID := LReference.ObjectID;
      FIdRootSize := LReference.Size;
      LReference := GetRef(LStream);
      FSpanRootID := LReference.ObjectID;
      FSpanRootSize := LReference.Size;
      AtEnd(LStream);
      Result := rsReady;
    except
      on LException: Exception do
      begin
        FError := LException.Message;
        Result := rsDamaged;
      end;
    end;
  finally
    LStream.Free;
  end;
end;

procedure TArgoStore.SetError(const AMessage: String);
begin
  FLock.Acquire;
  try
    FError := AMessage;
  finally
    FLock.Release;
  end;
end;

function TArgoStore.ReadVerifiedObject(const AKind: TArgoObjectKind;
  const AObjectID: String; const AExpectedSize: Int64;
  out AData: TBytes; out AError: String; const APage: PIndexPage;
  const AExpectedPageMagic: RawByteString): TReadStatus;
var
  LPage: TIndexPage;
  LError: String;
  LIndex: Integer;
  LOldest: Integer;
  LSlot: Integer;
  LStarted: QWord;
  LTotal: Int64;
begin
  AData := nil;
  AError := '';
  FLock.Acquire;
  try
    Inc(FClock);
    for LIndex := 0 to High(FCache) do
    begin
      if (FCache[LIndex].Kind = AKind) and
          (FCache[LIndex].ObjectID = AObjectID) then
      begin
        FCache[LIndex].LastUse := FClock;
        if Length(FCache[LIndex].Data) <> AExpectedSize then
        begin
          AError := 'Argo object length disagrees with its reference';
          FError := AError;
          Exit(rsDamaged);
        end;
        if (AExpectedPageMagic <> '') and
            (FCache[LIndex].Page.Magic <> AExpectedPageMagic) then
        begin
          AError := 'Unexpected Argo index page kind';
          FError := AError;
          Exit(rsDamaged);
        end;
        AData := FCache[LIndex].Data;
        if Assigned(APage) then
        begin
          APage^ := FCache[LIndex].Page;
        end;
        Inc(FStats.CacheHits);
        Exit(rsReady);
      end;
    end;
  finally
    FLock.Release;
  end;
  LStarted := GetTickCount64;
  Result := FTransport.ReadObjectRange(FRevisionID, AObjectID, AKind,
    0, -1, AExpectedSize, AObjectID, AData, LTotal, LError);
  FLock.Acquire;
  try
    Inc(FStats.ElapsedMilliseconds, GetTickCount64 - LStarted);
  finally
    FLock.Release;
  end;
  if Result <> rsReady then
  begin
    AError := LError;
    SetError(AError);
    AData := nil;
    Exit;
  end;
  if (LTotal <> Length(AData)) or (LTotal <> AExpectedSize) or
    (ArgoSha256(AData) <> AObjectID) then
  begin
    AError := 'Argo transport returned unverified content';
    SetError(AError);
    AData := nil;
    Exit(rsDamaged);
  end;
  if not ValidateDecodedObject(AKind, AData, LPage, LError) then
  begin
    AError := LError;
    SetError(AError);
    AData := nil;
    if Pos('Unsupported Argo ', LError) = 1 then
    begin
      Exit(rsIncompatible);
    end;
    Exit(rsDamaged);
  end;
  if (AExpectedPageMagic <> '') and (LPage.Magic <> AExpectedPageMagic) then
  begin
    AError := 'Unexpected Argo index page kind';
    SetError(AError);
    AData := nil;
    Exit(rsDamaged);
  end;
  FLock.Acquire;
  try
    Inc(FStats.BytesRead, Length(AData));
    if AKind = aokIndexPage then
    begin
      Inc(FStats.PageReads);
      Inc(FStats.DecodedPages);
      if Assigned(APage) then
      begin
        APage^ := LPage;
      end;
    end
    else if AKind = aokIsland then
    begin
      Inc(FStats.ArtifactReads);
    end;
    if FCacheCapacity = 0 then
    begin
      Exit(rsReady);
    end;
    LSlot := -1;
    for LIndex := 0 to High(FCache) do
    begin
      if (FCache[LIndex].Kind = AKind) and
          (FCache[LIndex].ObjectID = AObjectID) then
      begin
        LSlot := LIndex;
        Break;
      end;
    end;
    if LSlot < 0 then
    begin
      if Length(FCache) < FCacheCapacity then
      begin
        LSlot := Length(FCache);
        SetLength(FCache, LSlot + 1);
      end
      else
      begin
        LOldest := 0;
        for LIndex := 1 to High(FCache) do
        begin
          if FCache[LIndex].LastUse < FCache[LOldest].LastUse then
          begin
            LOldest := LIndex;
          end;
        end;
        LSlot := LOldest;
        Inc(FStats.Evictions);
      end;
    end;
    Inc(FClock);
    FCache[LSlot].Kind := AKind;
    FCache[LSlot].ObjectID := AObjectID;
    FCache[LSlot].Data := AData;
    FCache[LSlot].Page := LPage;
    FCache[LSlot].LastUse := FClock;
  finally
    FLock.Release;
  end;
end;

procedure TArgoStore.RemoveCachedObject(const AKind: TArgoObjectKind;
  const AObjectID: String);
var
  LIndex: Integer;
begin
  FLock.Acquire;
  try
    for LIndex := High(FCache) downto 0 do
    begin
      if (FCache[LIndex].Kind = AKind) and
          (FCache[LIndex].ObjectID = AObjectID) then
      begin
        FCache[LIndex] := FCache[High(FCache)];
        SetLength(FCache, Length(FCache) - 1);
      end;
    end;
  finally
    FLock.Release;
  end;
end;

function TArgoStore.ModelId: String;
begin
  Result := FModelID;
end;

function TArgoStore.Revision: String;
begin
  Result := FRevisionID;
end;

function TArgoStore.MaxSpan: Integer;
begin
  Result := FMaxSpan;
end;

function TArgoStore.FindSpan(const ASpan: RawByteString;
  out AId: Cardinal): TReadStatus;
var
  LError: String;
begin
  Result := FindSpanUnlocked(ASpan, AId, LError);
end;

function TArgoStore.FindSpan(const ASpan: RawByteString;
  out AId: Cardinal; out AError: String): TReadStatus;
begin
  Result := FindSpanUnlocked(ASpan, AId, AError);
end;

function TArgoStore.ReadIsland(const AId: Cardinal;
  out AIsland: TMuseIsland): TReadStatus;
var
  LError: String;
begin
  Result := ReadIslandUnlocked(AId, AIsland, LError);
end;

function TArgoStore.ReadIsland(const AId: Cardinal;
  out AIsland: TMuseIsland; out AError: String): TReadStatus;
begin
  Result := ReadIslandUnlocked(AId, AIsland, AError);
end;

function TArgoStore.FullValidation(out AError: String): TReadStatus;
begin
  Result := FullValidationUnlocked(AError);
end;

function TArgoStore.LoadPage(const AObjectID: String; const ASize: Int64;
  const AMagic: RawByteString; out APage: TIndexPage;
  out AError: String): TReadStatus;
var
  LBytes: TBytes;
begin
  Result := ReadVerifiedObject(aokIndexPage, AObjectID, ASize, LBytes,
    AError, @APage, AMagic);
end;

function TArgoStore.FindSpanUnlocked(const ASpan: RawByteString;
  out AId: Cardinal; out AError: String): TReadStatus;
var
  LRoot: TIndexPage;
  LLeaf: TIndexPage;
  LPage: TSpanPage;
  LLow: Integer;
  LHigh: Integer;
  LMid: Integer;
  LOrder: Integer;
begin
  AId := 0;
  AError := '';
  if FOpenStatus <> rsReady then
  begin
    AError := LastError;
    Exit(FOpenStatus);
  end;
  SetError('');
  Result := LoadPage(FSpanRootID, FSpanRootSize, CSpanRootMagic, LRoot,
    AError);
  if Result <> rsReady then
  begin
    Exit;
  end;
  LLow := 0;
  LHigh := High(LRoot.SpanPages);
  while LLow <= LHigh do
  begin
    LMid := (LLow + LHigh) div 2;
    LPage := LRoot.SpanPages[LMid];
    if CompareRaw(ASpan, LPage.FirstSpan) < 0 then
    begin
      LHigh := LMid - 1;
    end
    else if CompareRaw(ASpan, LPage.LastSpan) > 0 then
    begin
      LLow := LMid + 1;
    end
    else
    begin
      Result := LoadPage(LPage.Reference.ObjectID, LPage.Reference.Size,
        CSpanLeafMagic, LLeaf, AError);
      if Result <> rsReady then
      begin
        Exit;
      end;
      LLow := 0;
      LHigh := High(LLeaf.SpanEntries);
      while LLow <= LHigh do
      begin
        LMid := (LLow + LHigh) div 2;
        LOrder := CompareRaw(ASpan, LLeaf.SpanEntries[LMid].Span);
        if LOrder = 0 then
        begin
          AId := LLeaf.SpanEntries[LMid].IslandID;
          Exit(rsReady);
        end;
        if LOrder < 0 then
        begin
          LHigh := LMid - 1;
        end
        else
        begin
          LLow := LMid + 1;
        end;
      end;
      Exit(rsMissing);
    end;
  end;
  Result := rsMissing;
end;

procedure TArgoStore.CacheIsland(const AIsland: TMuseIsland);
var
  LIndex: Integer;
  LSlot: Integer;
begin
  FLock.Acquire;
  try
    if FCacheCapacity = 0 then
    begin
      Exit;
    end;
    LSlot := -1;
    for LIndex := 0 to High(FDecoded) do
    begin
      if FDecoded[LIndex].Island.Id = AIsland.Id then
      begin
        LSlot := LIndex;
        Break;
      end;
    end;
    if LSlot < 0 then
    begin
      if Length(FDecoded) < FCacheCapacity then
      begin
        LSlot := Length(FDecoded);
        SetLength(FDecoded, LSlot + 1);
      end
      else
      begin
        LSlot := 0;
        for LIndex := 1 to High(FDecoded) do
        begin
          if FDecoded[LIndex].LastUse < FDecoded[LSlot].LastUse then
          begin
            LSlot := LIndex;
          end;
        end;
      end;
    end;
    Inc(FClock);
    FDecoded[LSlot].LastUse := FClock;
    FDecoded[LSlot].Island := CopyIsland(AIsland);
  finally
    FLock.Release;
  end;
end;

function TArgoStore.ReadIslandUnlocked(const AId: Cardinal;
  out AIsland: TMuseIsland; out AError: String): TReadStatus;
var
  LBytes: TBytes;
  LRoot: TIndexPage;
  LLeaf: TIndexPage;
  LEntry: TIdEntry;
  LPage: TIdPage;
  LLow: Integer;
  LHigh: Integer;
  LMid: Integer;
begin
  AIsland := Default(TMuseIsland);
  AError := '';
  if FOpenStatus <> rsReady then
  begin
    AError := LastError;
    Exit(FOpenStatus);
  end;
  SetError('');
  if AId = 0 then
  begin
    Exit(rsMissing);
  end;
  FLock.Acquire;
  try
    for LMid := 0 to High(FDecoded) do
    begin
      if FDecoded[LMid].Island.Id = AId then
      begin
        AIsland := CopyIsland(FDecoded[LMid].Island);
        Inc(FClock);
        FDecoded[LMid].LastUse := FClock;
        Inc(FStats.CacheHits);
        Exit(rsReady);
      end;
    end;
  finally
    FLock.Release;
  end;
  Result := LoadPage(FIdRootID, FIdRootSize, CIdRootMagic, LRoot, AError);
  if Result <> rsReady then
  begin
    Exit;
  end;
  LLow := 0;
  LHigh := High(LRoot.IdPages);
  while LLow <= LHigh do
  begin
    LMid := (LLow + LHigh) div 2;
    LPage := LRoot.IdPages[LMid];
    if AId < LPage.FirstID then
    begin
      LHigh := LMid - 1;
    end
    else if AId > LPage.LastID then
    begin
      LLow := LMid + 1;
    end
    else
    begin
      Result := LoadPage(LPage.Reference.ObjectID, LPage.Reference.Size,
        CIdLeafMagic, LLeaf, AError);
      if Result <> rsReady then
      begin
        Exit;
      end;
      LLow := 0;
      LHigh := High(LLeaf.IdEntries);
      while LLow <= LHigh do
      begin
        LMid := (LLow + LHigh) div 2;
        LEntry := LLeaf.IdEntries[LMid];
        if AId < LEntry.Id then
        begin
          LHigh := LMid - 1;
        end
        else if AId > LEntry.Id then
        begin
          LLow := LMid + 1;
        end
        else
        begin
          Result := ReadVerifiedObject(aokIsland, LEntry.Artifact.ObjectID,
            LEntry.Artifact.Size, LBytes, AError);
          if Result <> rsReady then
          begin
            Exit;
          end;
          if not DecodeIsland(Copy(LBytes, Integer(LEntry.Offset),
            Integer(LEntry.Length)), AIsland, AError) or (AIsland.Id <> AId) then
          begin
            AIsland := Default(TMuseIsland);
            RemoveCachedObject(aokIsland, LEntry.Artifact.ObjectID);
            if AError = '' then
            begin
              AError := 'Argo island ID does not match its index';
            end;
            SetError(AError);
            if Pos('Unsupported Argo ', AError) = 1 then
            begin
              Exit(rsIncompatible);
            end;
            Exit(rsDamaged);
          end;
          FLock.Acquire;
          try
            Inc(FStats.DecodedIslands);
          finally
            FLock.Release;
          end;
          CacheIsland(AIsland);
          Exit(rsReady);
        end;
      end;
      Exit(rsMissing);
    end;
  end;
  Result := rsMissing;
end;

function TArgoStore.FullValidationUnlocked(out AError: String): TReadStatus;
var
  LBytes: TBytes;
  LError: String;
  LPack: TBytes;
  LPackID: String;
  LEntries: TIdEntries;
  LEntry: TIdEntry;
  LIsland: TMuseIsland;
  LIslandTotal: Cardinal;
  LIslandIndex: Integer;
  LLink: TIslandLink;
  LLinkTotal: QWord;
  LIndexPage: TIndexPage;
  LPage: TIdPage;
  LPages: TIdPages;
  LSpan: RawByteString;
  LSpanEntries: TSpanEntries;
  LSpanExpected: QWord;
  LSpanIndex: Integer;
  LSpanPage: TSpanPage;
  LSpanPages: TSpanPages;
  LSpanTotal: QWord;
  LActualMaxSpan: Cardinal;
  LTargetIndex: Integer;
  LValidatedIslands: TMuseIslands;
begin
  AError := '';
  LError := '';
  LValidatedIslands := nil;
  if FOpenStatus <> rsReady then
  begin
    AError := LastError;
    Exit(FOpenStatus);
  end;
  SetError('');
  LPackID := '';
  Result := LoadPage(FIdRootID, FIdRootSize, CIdRootMagic, LIndexPage,
    LError);
  if Result <> rsReady then
  begin
    AError := LError;
    Exit;
  end;
  LPages := LIndexPage.IdPages;
  LIslandTotal := 0;
  LLinkTotal := 0;
  LSpanExpected := 0;
  LActualMaxSpan := 0;
  for LPage in LPages do
  begin
    Result := LoadPage(LPage.Reference.ObjectID, LPage.Reference.Size,
      CIdLeafMagic, LIndexPage, LError);
    if Result <> rsReady then
    begin
      Break;
    end;
    LEntries := LIndexPage.IdEntries;
    if (Length(LEntries) = 0) or
        (LEntries[0].Id <> LPage.FirstID) or
        (LEntries[High(LEntries)].Id <> LPage.LastID) then
    begin
      LError := 'Argo ID root range disagrees with its leaf';
      SetError(LError);
      Result := rsDamaged;
      Break;
    end;
    for LEntry in LEntries do
    begin
      if LPackID <> LEntry.Artifact.ObjectID then
      begin
        Result := ReadVerifiedObject(aokIsland, LEntry.Artifact.ObjectID,
          LEntry.Artifact.Size, LPack, LError);
        if Result <> rsReady then
        begin
          Break;
        end;
        LPackID := LEntry.Artifact.ObjectID;
      end;
      if Length(LPack) <> LEntry.Artifact.Size then
      begin
        RemoveCachedObject(aokIsland, LEntry.Artifact.ObjectID);
        Result := rsDamaged;
        LError := 'Argo pack has inconsistent size references';
        SetError(LError);
        Break;
      end;
      LBytes := Copy(LPack, Integer(LEntry.Offset),
        Integer(LEntry.Length));
      if not DecodeIsland(LBytes, LIsland, LError) then
      begin
        RemoveCachedObject(aokIsland, LEntry.Artifact.ObjectID);
        SetError(LError);
        Result := rsDamaged;
        if Pos('Unsupported Argo ', LError) = 1 then
        begin
          Result := rsIncompatible;
        end;
        Break;
      end;
      if LIsland.Id <> LEntry.Id then
      begin
        RemoveCachedObject(aokIsland, LEntry.Artifact.ObjectID);
        LError := 'Argo island ID does not match its index';
        SetError(LError);
        Result := rsDamaged;
        Break;
      end;
      FLock.Acquire;
      try
        Inc(FStats.DecodedIslands);
      finally
        FLock.Release;
      end;
      if LIslandTotal = Cardinal(Length(LValidatedIslands)) then
      begin
        SetLength(LValidatedIslands, 2 * Length(LValidatedIslands) + 64);
      end;
      LValidatedIslands[LIslandTotal] := LIsland;
      Inc(LIslandTotal);
      Inc(LLinkTotal, Length(LIsland.Links));
      Inc(LSpanExpected, Length(LIsland.Spans));
      for LSpan in LIsland.Spans do
      begin
        if Cardinal(Length(LSpan)) > LActualMaxSpan then
        begin
          LActualMaxSpan := Length(LSpan);
        end;
      end;
    end;
    if Result <> rsReady then
    begin
      Break;
    end;
  end;
  if Result = rsReady then
  begin
    SetLength(LValidatedIslands, LIslandTotal);
    for LIsland in LValidatedIslands do
    begin
      for LLink in LIsland.Links do
      begin
        if not FindIslandIndex(LValidatedIslands, LLink.Target,
            LTargetIndex) then
        begin
          LError := 'Argo island link target is missing';
          SetError(LError);
          Result := rsDamaged;
          Break;
        end;
        { Empty terminal values represent end-of-reply links; nonempty
          emitted values must be owned by Target. }
        if (LLink.Value <> '') and
            (not IslandHasSpan(LValidatedIslands[LTargetIndex],
            LLink.Value)) then
        begin
          LError := 'Argo island link target does not own its value';
          SetError(LError);
          Result := rsDamaged;
          Break;
        end;
      end;
      if Result <> rsReady then
      begin
        Break;
      end;
    end;
  end;
  if Result = rsReady then
  begin
    Result := LoadPage(FSpanRootID, FSpanRootSize,
      CSpanRootMagic, LIndexPage, LError);
  end;
  if Result = rsReady then
  begin
    LSpanPages := LIndexPage.SpanPages;
  end;
  LSpanTotal := 0;
  if Result = rsReady then
  begin
    for LSpanPage in LSpanPages do
    begin
      Result := LoadPage(LSpanPage.Reference.ObjectID,
        LSpanPage.Reference.Size, CSpanLeafMagic, LIndexPage, LError);
      if Result <> rsReady then
      begin
        Break;
      end;
      LSpanEntries := LIndexPage.SpanEntries;
      if (Length(LSpanEntries) = 0) or
          (CompareRaw(LSpanEntries[0].Span,
          LSpanPage.FirstSpan) <> 0) or
          (CompareRaw(LSpanEntries[High(LSpanEntries)].Span,
          LSpanPage.LastSpan) <> 0) then
      begin
        LError := 'Argo span root range disagrees with its leaf';
        SetError(LError);
        Result := rsDamaged;
        Break;
      end;
      Inc(LSpanTotal, Length(LSpanEntries));
      for LSpanIndex := 0 to High(LSpanEntries) do
      begin
        if (not FindIslandIndex(LValidatedIslands,
            LSpanEntries[LSpanIndex].IslandID, LIslandIndex)) or
            (not IslandHasSpan(LValidatedIslands[LIslandIndex],
            LSpanEntries[LSpanIndex].Span)) then
        begin
          LError := 'Argo span page disagrees with its island artifact';
          SetError(LError);
          Result := rsDamaged;
          Break;
        end;
      end;
      if Result <> rsReady then
      begin
        Break;
      end;
    end;
  end;
  if Result = rsReady then
  begin
    if (LIslandTotal <> FIslandCount) or (LLinkTotal <> FLinkCount) or
        (LSpanTotal <> LSpanExpected) or (LActualMaxSpan <> FMaxSpan) then
    begin
      LError := 'Argo manifest summary does not match its artifacts';
      SetError(LError);
      Result := rsDamaged;
    end;
  end;
  AError := LError;
end;

procedure TArgoStore.ClearCache;
begin
  FLock.Acquire;
  try
    FCache := nil;
    FDecoded := nil;
  finally
    FLock.Release;
  end;
end;

procedure TArgoStore.ResetStats;
begin
  FLock.Acquire;
  try
    FStats := Default(TArgoReadStats);
  finally
    FLock.Release;
  end;
end;

function TArgoStore.Stats: TArgoReadStats;
begin
  FLock.Acquire;
  try
    Result := FStats;
  finally
    FLock.Release;
  end;
end;

function TArgoStore.LastError: String;
begin
  FLock.Acquire;
  try
    Result := FError;
  finally
    FLock.Release;
  end;
end;

function TArgoStore.OpenStatus: TReadStatus;
begin
  Result := FOpenStatus;
end;

function TArgoStore.IslandCount: Cardinal;
begin
  Result := FIslandCount;
end;

function TArgoStore.LinkCount: QWord;
begin
  Result := FLinkCount;
end;

function TArgoStore.ListIslandIDs(out AIDs: TArgoIslandIDs): TReadStatus;
var
  LError: String;
begin
  Result := ListIslandIDs(AIDs, LError);
end;

function TArgoStore.ListIslandIDs(out AIDs: TArgoIslandIDs;
  out AError: String): TReadStatus;
var
  LCapacity: Integer;
  LEntry: TIdEntry;
  LIndex: Integer;
  LLeaf: TIndexPage;
  LPage: TIdPage;
  LRoot: TIndexPage;
begin
  AIDs := nil;
  AError := '';
  if FOpenStatus <> rsReady then
  begin
    AError := LastError;
    Exit(FOpenStatus);
  end;
  SetError('');
  Result := LoadPage(FIdRootID, FIdRootSize, CIdRootMagic, LRoot, AError);
  if Result <> rsReady then
  begin
    Exit;
  end;
  LCapacity := 0;
  LIndex := 0;
  for LPage in LRoot.IdPages do
  begin
    Result := LoadPage(LPage.Reference.ObjectID, LPage.Reference.Size,
      CIdLeafMagic, LLeaf, AError);
    if Result <> rsReady then
    begin
      AIDs := nil;
      Exit;
    end;
    if (Length(LLeaf.IdEntries) > CMaximumIslandItems) or
        (LIndex > CMaximumIslandItems - Length(LLeaf.IdEntries)) then
    begin
      AIDs := nil;
      AError := 'Argo island index exceeds limit';
      SetError(AError);
      Exit(rsDamaged);
    end;
    if LIndex + Length(LLeaf.IdEntries) > LCapacity then
    begin
      LCapacity := LCapacity * 2;
      if LCapacity < LIndex + Length(LLeaf.IdEntries) then
      begin
        LCapacity := LIndex + Length(LLeaf.IdEntries);
      end;
      if LCapacity > CMaximumIslandItems then
      begin
        LCapacity := CMaximumIslandItems;
      end;
      SetLength(AIDs, LCapacity);
    end;
    for LEntry in LLeaf.IdEntries do
    begin
      AIDs[LIndex] := LEntry.Id;
      Inc(LIndex);
    end;
  end;
  SetLength(AIDs, LIndex);
  if Cardinal(LIndex) <> FIslandCount then
  begin
    AIDs := nil;
    AError := 'Argo island index disagrees with its manifest count';
    SetError(AError);
    Exit(rsDamaged);
  end;
  Result := rsReady;
end;

function Marked(const AValues: TStringList; const AValue: String): Boolean;
begin
  Result := AValues.IndexOf(AValue) >= 0;
end;

procedure AddObjectMark(const AValues: TStringList; const AValue: String);
begin
  if not Marked(AValues, AValue) then
  begin
    AValues.Add(AValue);
  end;
end;

class function TArgoWriter.CollectUnreferencedArtifacts(const ARoot: String;
  const ARetainedRevisionIDs: array of String; out ARemoved: Integer;
  out AError: String): Boolean;
var
  LBytes: TBytes;
  LEntries: TIdEntries;
  LEntry: TIdEntry;
  LIndex: Integer;
  LLease: TLifecycleLease;
  LMarks: TStringList;
  LPinError: String;
  LPinned: TArgoRevisionIDs;
  LPins: TArgoPinInfos;
  LPage: TIdPage;
  LPages: TIdPages;
  LReader: TArgoStore;
  LSearch: TSearchRec;
  LSpanPage: TSpanPage;
  LSpanPages: TSpanPages;
  LStatus: TReadStatus;
begin
  ARemoved := 0;
  AError := '';
  Result := False;
  if not AcquireStorageLease(ARoot, lmExclusive, LLease, AError) then
  begin
    Exit;
  end;
  LMarks := TStringList.Create;
  LMarks.Sorted := True;
  LMarks.Duplicates := dupIgnore;
  try
    try
    SetLength(LPinned, Length(ARetainedRevisionIDs));
    for LIndex := 0 to High(ARetainedRevisionIDs) do
    begin
      LPinned[LIndex] := ARetainedRevisionIDs[LIndex];
    end;
    if not LoadPinRecords(ARoot, LPins, LPinError) then
    begin
      raise EReadError.Create(LPinError);
    end;
    for LIndex := 0 to High(LPins) do
    begin
      SetLength(LPinned, Length(LPinned) + 1);
      LPinned[High(LPinned)] := LPins[LIndex].RevisionID;
    end;
    for LIndex := 0 to High(LPinned) do
    begin
      LReader := TArgoStore.Create(LPinned[LIndex],
        TLocalTransport.Create(ARoot, False), 0);
      try
        if LReader.OpenStatus <> rsReady then
        begin
          raise EReadError.Create('Could not open retained Argo revision: ' +
            LReader.LastError);
        end;
        AddObjectMark(LMarks, LReader.FIdRootID);
        AddObjectMark(LMarks, LReader.FSpanRootID);
        LStatus := LReader.ReadVerifiedObject(aokIndexPage, LReader.FIdRootID,
          LReader.FIdRootSize, LBytes, LPinError);
        if (LStatus <> rsReady) or
            (not DecodeIdRoot(LBytes, LPages, AError)) then
        begin
          raise EReadError.Create('Could not inspect retained Argo ID index');
        end;
        for LPage in LPages do
        begin
          AddObjectMark(LMarks, LPage.Reference.ObjectID);
          LStatus := LReader.ReadVerifiedObject(aokIndexPage,
            LPage.Reference.ObjectID, LPage.Reference.Size, LBytes, LPinError);
          if (LStatus <> rsReady) or
              (not DecodeIdLeaf(LBytes, LEntries, AError)) then
          begin
            raise EReadError.Create('Could not inspect retained Argo ID page');
          end;
          for LEntry in LEntries do
          begin
            AddObjectMark(LMarks, LEntry.Artifact.ObjectID);
          end;
        end;
        LStatus := LReader.ReadVerifiedObject(aokIndexPage, LReader.FSpanRootID,
          LReader.FSpanRootSize, LBytes, LPinError);
        if (LStatus <> rsReady) or
            (not DecodeSpanRoot(LBytes, LSpanPages, AError)) then
        begin
          raise EReadError.Create('Could not inspect retained Argo span index');
        end;
        for LSpanPage in LSpanPages do
        begin
          AddObjectMark(LMarks, LSpanPage.Reference.ObjectID);
        end;
      finally
        LReader.Free;
      end;
    end;
    if FindFirst(Combine(Combine(ARoot, 'objects'), '*.argo'), faAnyFile, LSearch) = 0 then
    begin
      try
        repeat
          if (Length(LSearch.Name) = 69) and
              (Copy(LSearch.Name, 65, 5) = '.argo') and
              (not Marked(LMarks, Copy(LSearch.Name, 1, 64))) then
          begin
            if not DeleteFile(Combine(Combine(ARoot, 'objects'), LSearch.Name)) then
            begin
              raise EWriteError.Create('Could not remove unreferenced Argo object');
            end;
            Inc(ARemoved);
          end;
        until FindNext(LSearch) <> 0;
      finally
        FindClose(LSearch);
      end;
    end;
    Result := True;
  except
    on LException: Exception do
    begin
      AError := LException.Message;
    end;
  end;
  finally
    LMarks.Free;
    LLease.Free;
  end;
end;

end.
