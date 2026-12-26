(*
Copyright (c) 2026 mr-highball
SPDX-License-Identifier: LicenseRef-Muse-NC-1.0
Muse - noncommercial research and use with attribution.
Commercial use requires written permission. See LICENSE and NOTICE.md.
*)
unit argo.store;

(*
  +------------------------------------------------------------------------+
  |  A R G O     /     A disk-backed atlas                                 |
  +---------------------+--------------------------------------------------+
  |           |\        |  Pin a revision by its manifest. Fetch           |
  |           | \       |  index pages, islands and cloud packs            |
  |        /| |  \      |  as the traversal reaches them.                  |
  |       / | |___\     |                                                  |
  |      /__| |      /  |  Jason and his crew sailed the Argo to           |
  |    \____|_|_____/   |  Colchis in search of the Golden Fleece.         |
  |     \__________/    |  One ship carried them from shore to shore.      |
  |   ~~~  ~~~  ~~~     |  Apollonius, Argonautica I.                      |
  +---------------------+--------------------------------------------------+
*)

{$mode delphi}
{$H+}

interface

uses
  Classes,
  SysUtils,
  SyncObjs,
  muse.model,
  muse.trust;

const
  ArgoFormatVersion = 2;
  ArgoCloudFormatVersion = 3;
  ArgoIslandV4FormatVersion = 4;
  ArgoCloudV4FormatVersion = 4;
  ArgoIndexPageEntries = 64;
  ArgoStoppingTrustFile = 'adaptive-soft-v1.trust';
  ArgoGraphRankFile = 'graph-rank-v1.rank';

type
  TArgoObjectKind = (aokManifest, aokIndexPage, aokIsland, aokCloudPack);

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

  TArgoRecoveryOutcome = (aroFailedBeforeRemoval, aroRemovedPendingAudit,
    aroRecovered, aroReconciled, aroAlreadyRecovered);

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
    CloudPageReads: QWord;
    CloudPackReads: QWord;
    CloudBytesRead: QWord;
    DecodedClouds: QWord;
    CloudCacheHits: QWord;
  end;

  TArgoWriter = class
  public
    class var FailNextRecoveryCompleteAudit: Boolean;
    class function WriteModel(const ARoot, AModelID, ARevisionID: String;
      const AIslands: TMuseIslands; out AError: String): Boolean; overload; static;
    class function WriteModel(const ARoot, AModelID, ARevisionID: String;
      const AModel: TMuseModel; out AError: String): Boolean; overload; static;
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
      out AError: String): Boolean; overload; static;
    class function RecoverOrphanPin(const ARoot, APinToken, AActorID,
      AReason: String; out AOutcome: TArgoRecoveryOutcome;
      out AError: String): Boolean; overload; static;
    class function AcquirePinnedRevisionGuard(const ARoot: String;
      out ARevisionIDs: TArgoRevisionIDs; out AGuard: IArgoPinGuard;
      out AError: String): Boolean; static;
    class function CollectUnreferencedArtifacts(const ARoot: String;
      const ARetainedRevisionIDs: array of String; out ARemoved: Integer;
      out AError: String): Boolean; static;
  end;

  TArgoStore = class(TCalibratedReader)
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
      TSpanCloudEntry = record
        Span: RawByteString;
        CloudIDs: TCloudIds;
      end;
      TSpanCloudEntries = array of TSpanCloudEntry;
      TIndexPage = record
        Magic: RawByteString;
        IdEntries: TIdEntries;
        IdPages: TIdPages;
        SpanEntries: TSpanEntries;
        SpanPages: TSpanPages;
        SpanCloudEntries: TSpanCloudEntries;
      end;
      PIndexPage = ^TIndexPage;
      TDecoded = record
        Island: TMuseIsland;
        LastUse: QWord;
      end;
      TDecodedCloud = record
        Cloud: TMuseCloud;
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
    FCloudCount: Cardinal;
    FCloudIdRootID: String;
    FCloudIdRootSize: Int64;
    FCloudLinkCount: QWord;
    FDecoded: array of TDecoded;
    FDecodedClouds: array of TDecodedCloud;
    FError: String;
    FFormatVersion: Cardinal;
    FIdRootID: String;
    FIdRootSize: Int64;
    FIslandCount: Cardinal;
    FLinkCount: QWord;
    FLock: TCriticalSection;
    FMaxCloudBytes: Cardinal;
    FMaxSpan: Integer;
    FModelID: String;
    FOpenStatus: TReadStatus;
    FPinToken: String;
    FPinTransport: IArgoRevisionPinTransport;
    FRevTotalCont: Int64;
    FRevTotalStop: Int64;
    FRevisionID: String;
    FSpanCloudRootID: String;
    FSpanCloudRootSize: Int64;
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
    procedure CacheCloud(const ACloud: TMuseCloud);
    function FindSpanUnlocked(const ASpan: RawByteString;
      out AId: Cardinal; out AError: String): TReadStatus;
    function ReadIslandUnlocked(const AId: Cardinal;
      out AIsland: TMuseIsland; out AError: String): TReadStatus;
    function FindCloudsBySpanUnlocked(const ASpan: RawByteString;
      out ACloudIds: TCloudIds; out AError: String): TReadStatus;
    function ReadCloudUnlocked(const AId: Cardinal;
      out ACloud: TMuseCloud; out AError: String): TReadStatus;
    function ListCloudIdsUnlocked(out AIds: TCloudIds;
      out AError: String): TReadStatus;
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
    function HasClouds: Boolean; override;
    function CloudCount: Cardinal; override;
    function CloudLinkCount: QWord;
    function MaxCloudBytes: Cardinal;
    function FindCloudsBySpan(const ASpan: RawByteString;
      out ACloudIds: TCloudIds): TReadStatus; overload; override;
    function FindCloudsBySpan(const ASpan: RawByteString;
      out ACloudIds: TCloudIds; out AError: String): TReadStatus; overload;
    function ReadCloud(const AId: Cardinal;
      out ACloud: TMuseCloud): TReadStatus; overload; override;
    function ReadCloud(const AId: Cardinal; out ACloud: TMuseCloud;
      out AError: String): TReadStatus; overload;
    function ListCloudIds(out AIds: TCloudIds): TReadStatus; overload; override;
    function ListCloudIds(out AIds: TCloudIds;
      out AError: String): TReadStatus; overload;
    function RevisionStopCount: Int64; override;
    function RevisionContCount: Int64; override;
    function FullValidation(out AError: String): TReadStatus;
    procedure ClearCache;
    procedure ResetStats;
    function Stats: TArgoReadStats;
    function LastError: String;
    function OpenStatus: TReadStatus;
    function FormatVersion: Cardinal;
    function IslandCount: Cardinal; override;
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
  muse.rank,
  muse.trust.store,
  muse.lifecycle.lock;

const
  CManifestMagic: RawByteString = 'ARGOMAN1';
  CIdRootMagic: RawByteString = 'ARGOIDR1';
  CIdLeafMagic: RawByteString = 'ARGOIDL1';
  CSpanRootMagic: RawByteString = 'ARGOSPR1';
  CSpanLeafMagic: RawByteString = 'ARGOSPL1';
  CIslandMagic: RawByteString = 'ARGOISL1';
  CCloudMagic: RawByteString = 'ARGOCLD1';
  CCloudIdRootMagic: RawByteString = 'ARGOCIR1';
  CCloudIdLeafMagic: RawByteString = 'ARGOCIL1';
  CSpanCloudRootMagic: RawByteString = 'ARGOSCR1';
  CSpanCloudLeafMagic: RawByteString = 'ARGOSCL1';
  CMaximumObjectBytes = 64 * 1024 * 1024;
  CMaximumStringBytes = 16 * 1024 * 1024;
  CMaximumIslandItems = 1024 * 1024;
  CMaximumIslandCoordinate = 1000000;
  CMaximumCloudWeight = 1000000;
  CMaximumCloudObligations = 8;
  CMaximumRootPages = 1024 * 1024;
  CMaximumPinRecordBytes = 512;
  CWriteBatchWorkers = 8;
  CWriteBatchMaxObjects = 256;
  CWriteBatchMaxBytes = 4 * 1024 * 1024;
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
  TSpanCloudEntry = TArgoStore.TSpanCloudEntry;
  TSpanCloudEntries = TArgoStore.TSpanCloudEntries;
  TSpanCloudPair = record
    Span: RawByteString;
    CloudID: Cardinal;
  end;
  TSpanCloudPairs = array of TSpanCloudPair;
  TByteArrays = array of TBytes;
  TArgoPendingObject = record
    ObjectID: String;
    Data: TBytes;
  end;
  TArgoPendingObjects = array of TArgoPendingObject;
  PArgoPendingObjects = ^TArgoPendingObjects;

  TArgoObjectWriteWorker = class(TThread)
  private
    FRoot: String;
    FItems: PArgoPendingObjects;
    FCount: Integer;
    FNextIndex: PLongInt;
    FAbortFlag: PLongInt;
    FFailed: Boolean;
    FError: String;
  protected
    procedure Execute; override;
  public
    constructor Create(const ARoot: String;
      const AItems: PArgoPendingObjects; const ACount: Integer;
      const ANextIndex, AAbortFlag: PLongInt);
    property Failed: Boolean read FFailed;
    property Error: String read FError;
  end;

  TArgoObjectBatch = class
  private
    FRoot: String;
    FObjectsDir: String;
    FDirReady: Boolean;
    FItems: TArgoPendingObjects;
    FCount: Integer;
    FBytes: Int64;
    function HasPending(const AObjectID: String): Boolean;
  public
    constructor Create(const ARoot: String);
    function Add(const ABytes: TBytes; out AReference: TObjectRef;
      out AError: String): Boolean;
    function Flush(out AError: String): Boolean;
  end;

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

function IsCloudIndexMagic(const AMagic: RawByteString): Boolean;
begin
  Result := (AMagic = CCloudIdRootMagic) or (AMagic = CCloudIdLeafMagic) or
    (AMagic = CSpanCloudRootMagic) or (AMagic = CSpanCloudLeafMagic);
end;

procedure PutU8(const AStream: TStream; const AValue: Byte);
begin
  AStream.WriteBuffer(AValue, 1);
end;

procedure PutU16(const AStream: TStream; const AValue: Word);
begin
  PutU8(AStream, Byte(AValue));
  PutU8(AStream, Byte(AValue shr 8));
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

procedure PutOptionalRef(const AStream: TStream; const AValue: TObjectRef);
begin
  PutString(AStream, AValue.ObjectID);
  PutU64(AStream, QWord(AValue.Size));
end;

procedure Need(const AStream: TStream; const ACount: Int64);
begin
  if (ACount < 0) or (AStream.Position > AStream.Size) or
      (ACount > AStream.Size - AStream.Position) then
  begin
    raise EReadError.Create('Truncated Argo object');
  end;
end;

function GetU8(const AStream: TStream): Byte;
begin
  Need(AStream, 1);
  AStream.ReadBuffer(Result, 1);
end;

function GetU16(const AStream: TStream): Word;
var
  LBytes: array[0..1] of Byte;
begin
  Need(AStream, 2);
  AStream.ReadBuffer(LBytes, 2);
  Result := Word(LBytes[0]) or (Word(LBytes[1]) shl 8);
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

function GetOptionalRef(const AStream: TStream;
  const ARequired: Boolean): TObjectRef;
var
  LSize: QWord;
begin
  Result.ObjectID := GetString(AStream);
  LSize := GetU64(AStream);
  if ARequired then
  begin
    if (not IsDigest(Result.ObjectID)) or (LSize > CMaximumObjectBytes) then
    begin
      raise EReadError.Create('Invalid Argo object reference');
    end;
    Result.Size := Int64(LSize);
  end
  else
  begin
    if (Result.ObjectID <> '') or (LSize <> 0) then
    begin
      raise EReadError.Create('Unexpected Argo optional object reference');
    end;
    Result.Size := 0;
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

function CopyCloud(const ACloud: TMuseCloud): TMuseCloud;
begin
  Result := ACloud;
  Result.Members := Copy(ACloud.Members);
  Result.Links := Copy(ACloud.Links);
  Result.NegSpaces := Copy(ACloud.NegSpaces);
  Result.Obligations := Copy(ACloud.Obligations);
end;

function PopCount64(const AValue: QWord): Word;
var
  LWork: QWord;
begin
  LWork := AValue - ((AValue shr 1) and QWord($5555555555555555));
  LWork := (LWork and QWord($3333333333333333)) +
    ((LWork shr 2) and QWord($3333333333333333));
  LWork := (LWork + (LWork shr 4)) and QWord($0F0F0F0F0F0F0F0F);
  LWork := LWork + (LWork shr 8);
  LWork := LWork + (LWork shr 16);
  LWork := LWork + (LWork shr 32);
  Result := Word(LWork and $7F);
end;

function PopCount256(const ABits: TByteMask256): Word;
begin
  Result := PopCount64(ABits[0]) + PopCount64(ABits[1]) +
    PopCount64(ABits[2]) + PopCount64(ABits[3]);
end;

function ValidateKirchhoffFlux(const AFlux: TKirchhoffFlux;
  out AError: String): Boolean;
begin
  AError := '';
  if (AFlux.InFlux < 0) or (AFlux.OutFlux < 0) or (AFlux.SinkFlux < 0) or
      (AFlux.LeakFlux < 0) or (AFlux.HeuristicLeakFlux < 0) then
  begin
    AError := 'Argo flux values must be non-negative';
    Exit(False);
  end;
  if AFlux.HeuristicLeakFlux > AFlux.LeakFlux then
  begin
    AError := 'Argo heuristic leak flux exceeds total leak flux';
    Exit(False);
  end;
  if (AFlux.OutFlux > AFlux.InFlux) or
      (AFlux.SinkFlux > AFlux.InFlux - AFlux.OutFlux) or
      (AFlux.LeakFlux <> AFlux.InFlux - AFlux.OutFlux - AFlux.SinkFlux) then
  begin
    AError := 'Argo flux conservation failed (InFlux <> Out+Sink+Leak)';
    Exit(False);
  end;
  Result := True;
end;

function ValidateNegativeSpaceMask(const AMask: TNegativeSpaceMask;
  out AError: String): Boolean;
var
  LPop: Word;
begin
  AError := '';
  if AMask.EofExposures > AMask.TotalExposures then
  begin
    AError := 'Argo negative-space EOF exposures exceed total exposures';
    Exit(False);
  end;
  LPop := PopCount256(AMask.SeenFollowers);
  if Cardinal(LPop) > AMask.TotalExposures - AMask.EofExposures then
  begin
    AError := 'Argo negative-space followers exceed non-EOF exposures';
    Exit(False);
  end;
  if (LPop = 0) and (AMask.TotalExposures <> AMask.EofExposures) then
  begin
    AError := 'Argo negative-space empty followers disagree with exposures';
    Exit(False);
  end;
  Result := True;
end;

function IslandHasV4Data(const AIsland: TMuseIsland): Boolean;
begin
  if AIsland.FluxLegacySynthesized then
  begin
    Exit(False);
  end;
  Result := (AIsland.Flux.InFlux <> 0) or (AIsland.Flux.OutFlux <> 0) or
    (AIsland.Flux.SinkFlux <> 0) or (AIsland.Flux.LeakFlux <> 0) or
    (AIsland.Flux.HeuristicLeakFlux <> 0) or
    (AIsland.Glue.StartGlueFlux <> 0) or
    (AIsland.Glue.MaxSingleLeakTail <> 0) or
    (AIsland.NegSpace.TotalExposures <> 0) or
    (AIsland.NegSpace.EofExposures <> 0) or
    (AIsland.NegSpace.SeenFollowers[0] <> 0) or
    (AIsland.NegSpace.SeenFollowers[1] <> 0) or
    (AIsland.NegSpace.SeenFollowers[2] <> 0) or
    (AIsland.NegSpace.SeenFollowers[3] <> 0);
end;

function IslandHasLegacyOnlyConflict(const AIsland: TMuseIsland): Boolean;
begin
  Result := AIsland.FluxLegacySynthesized and
    ((AIsland.Glue.StartGlueFlux <> 0) or
    (AIsland.Glue.MaxSingleLeakTail <> 0) or
    (AIsland.NegSpace.TotalExposures <> 0) or
    (AIsland.NegSpace.EofExposures <> 0) or
    (AIsland.NegSpace.SeenFollowers[0] <> 0) or
    (AIsland.NegSpace.SeenFollowers[1] <> 0) or
    (AIsland.NegSpace.SeenFollowers[2] <> 0) or
    (AIsland.NegSpace.SeenFollowers[3] <> 0));
end;

function ValidateIslandV4(const AIsland: TMuseIsland;
  out AError: String): Boolean;
var
  LIndex: Integer;
  LOutSum: Int64;
begin
  if not ValidateKirchhoffFlux(AIsland.Flux, AError) then
  begin
    Exit(False);
  end;
  if (AIsland.Glue.StartGlueFlux < 0) or
      (AIsland.Glue.MaxSingleLeakTail < 0) then
  begin
    AError := 'Argo island glue flux values must be non-negative';
    Exit(False);
  end;
  LOutSum := 0;
  for LIndex := 0 to High(AIsland.Links) do
  begin
    if AIsland.Links[LIndex].Value <> '' then
    begin
      if AIsland.Links[LIndex].Support > AIsland.Flux.OutFlux - LOutSum then
      begin
        AError := 'Argo island link support sum exceeds OutFlux';
        Exit(False);
      end;
      Inc(LOutSum, AIsland.Links[LIndex].Support);
    end;
  end;
  if LOutSum <> AIsland.Flux.OutFlux then
  begin
    AError := 'Argo island retained link support sum disagrees with OutFlux';
    Exit(False);
  end;
  if not ValidateNegativeSpaceMask(AIsland.NegSpace, AError) then
  begin
    Exit(False);
  end;
  Result := True;
end;

function ValidateCloudLinkLocal(const ACloud: TMuseCloud;
  const ALink: TCloudLink; out AError: String): Boolean;
begin
  AError := '';
  if (Ord(ALink.Scope) > Ord(High(TCloudLinkScope))) or
      (Ord(ALink.TargetKind) > Ord(High(TCloudLinkTargetKind))) or
      (ALink.Support < 0) or (ALink.Conflict < 0) or (ALink.Trials < 0) or
      (ALink.MinDistance < 0) or (ALink.MaxDistance < ALink.MinDistance) or
      (ALink.Weight < 0) or (ALink.Weight > CMaximumCloudWeight) or
      (ALink.SinkFlux < 0) or (ALink.LeakFlux < 0) then
  begin
    AError := 'Invalid Argo cloud link values';
    Exit(False);
  end;
  if ALink.TargetKind = tkVacuum then
  begin
    if (ALink.TargetCloud <> 0) or (ALink.TargetIsland <> 0) or
        (ALink.TargetSpan <> '') then
    begin
      AError := 'Argo vacuum cloud link requires zero target node and empty span';
      Exit(False);
    end;
    if (ALink.Support > ALink.Trials) or
        (ALink.Conflict > ALink.Trials - ALink.Support) then
    begin
      AError := 'Argo vacuum cloud link support/conflict exceed trials';
      Exit(False);
    end;
  end
  else
  begin
    if (ALink.TargetCloud = 0) and (ALink.TargetIsland = 0) then
    begin
      AError := 'Invalid Argo cloud link target';
      Exit(False);
    end;
    if (ALink.TargetIsland = 0) and (ALink.TargetSpan <> '') then
    begin
      AError := 'Argo cloud link target span requires an owning target island';
      Exit(False);
    end;
  end;
  if (Int64(ALink.Pid.JointStop) > ACloud.CloudStop) or
      (Int64(ALink.Pid.JointCont) > ACloud.CloudCont) then
  begin
    AError := 'Argo cloud link PID joint counts exceed cloud totals';
    Exit(False);
  end;
  Result := True;
end;

function ValidateCloudV4Local(const ACloud: TMuseCloud;
  out AError: String): Boolean;
var
  LIndex: Integer;
  LNeg: TCloudNegativeSpace;
  LOblig: TCloudObligation;
begin
  if not ValidateKirchhoffFlux(ACloud.Flux, AError) then
  begin
    Exit(False);
  end;
  if (ACloud.CloudStop < 0) or (ACloud.CloudCont < 0) then
  begin
    AError := 'Argo cloud stop/continuation totals must be non-negative';
    Exit(False);
  end;
  if (ACloud.AcceptSupport < 0) or (ACloud.EmptyAcceptSupport < 0) or
      (ACloud.AcceptSupport > ACloud.CloudStop) or
      (ACloud.EmptyAcceptSupport > ACloud.AcceptSupport) then
  begin
    AError := 'Argo cloud accept support disagrees with stop evidence';
    Exit(False);
  end;
  for LIndex := 0 to High(ACloud.Links) do
  begin
    if not ValidateCloudLinkLocal(ACloud, ACloud.Links[LIndex], AError) then
    begin
      Exit(False);
    end;
  end;
  if Length(ACloud.NegSpaces) > CMaximumIslandItems then
  begin
    AError := 'Argo cloud negative-space count exceeds limit';
    Exit(False);
  end;
  for LIndex := 0 to High(ACloud.NegSpaces) do
  begin
    LNeg := ACloud.NegSpaces[LIndex];
    if (LNeg.TargetIsland = 0) or (LNeg.TargetSpan = '') or
        (Ord(LNeg.Scope) > Ord(High(TCloudLinkScope))) or
        ((LNeg.Flags and Byte(not 7)) <> 0) then
    begin
      AError := 'Invalid Argo cloud negative-space header';
      Exit(False);
    end;
    if not ValidateNegativeSpaceMask(LNeg.Mask, AError) then
    begin
      Exit(False);
    end;
  end;
  if Length(ACloud.Obligations) > CMaximumCloudObligations then
  begin
    AError := 'Argo cloud obligation count exceeds bound';
    Exit(False);
  end;
  for LIndex := 0 to High(ACloud.Obligations) do
  begin
    LOblig := ACloud.Obligations[LIndex];
    if (LOblig.TargetCloudId = 0) or (LOblig.TargetCloudId = ACloud.Id) or
        ((LIndex > 0) and
        (LOblig.TargetCloudId <= ACloud.Obligations[LIndex - 1].TargetCloudId)) or
        ((LOblig.Flags and Byte(not 15)) <> 0) or
        (LOblig.MaxDepth < 1) or (LOblig.MaxDepth > 3) or
        (LOblig.FulfillSupport < 0) or (LOblig.UnfulfilledConflict < 0) or
        ((LOblig.FulfillSupport = 0) and (LOblig.UnfulfilledConflict = 0)) then
    begin
      AError := 'Invalid Argo cloud obligation values';
      Exit(False);
    end;
  end;
  Result := True;
end;

function EncodeCloud(const ACloud: TMuseCloud): TBytes;
var
  LError: String;
  LIndex: Integer;
  LLink: TCloudLink;
  LMember: TCloudMember;
  LNeg: TCloudNegativeSpace;
  LOblig: TCloudObligation;
  LStream: TMemoryStream;
  LWordIndex: Integer;
begin
  if (ACloud.Id = 0) or (ACloud.Level < 1) or
      (Ord(ACloud.Kind) > Ord(High(TCloudKind))) or
      (ACloud.Support < 0) then
  begin
    raise ERangeError.Create('Invalid Argo cloud header');
  end;
  if not ValidateCloudV4Local(ACloud, LError) then
  begin
    raise ERangeError.Create(LError);
  end;
  LStream := TMemoryStream.Create;
  try
    PutMagic(LStream, CCloudMagic);
    PutU32(LStream, ArgoCloudV4FormatVersion);
    PutU32(LStream, ACloud.Id);
    PutU8(LStream, ACloud.Level);
    PutU8(LStream, Byte(Ord(ACloud.Kind)));
    PutRaw(LStream, ACloud.Sequence);
    PutU64(LStream, QWord(ACloud.Support));
    PutU64(LStream, QWord(ACloud.DescriptionGain));
    PutU8(LStream, Byte(Ord(ACloud.Position.Placed)));
    if ACloud.Position.Placed then
    begin
      if (Abs(Int64(ACloud.Position.X)) > CMaximumIslandCoordinate) or
          (Abs(Int64(ACloud.Position.Y)) > CMaximumIslandCoordinate) or
          (Abs(Int64(ACloud.Position.Z)) > CMaximumIslandCoordinate) then
      begin
        raise ERangeError.Create('Argo cloud position is outside its bound');
      end;
      PutU32(LStream, Cardinal(ACloud.Position.X));
      PutU32(LStream, Cardinal(ACloud.Position.Y));
      PutU32(LStream, Cardinal(ACloud.Position.Z));
    end;
    PutU32(LStream, Length(ACloud.Members));
    for LIndex := 0 to High(ACloud.Members) do
    begin
      LMember := ACloud.Members[LIndex];
      if (LMember.Span = '') or (LMember.IslandId = 0) or
          (LMember.Ordinal < -1) or (LMember.Support < 0) or
          (LMember.Trials < 0) or (LMember.Weight < 0) or
          (LMember.Weight > CMaximumCloudWeight) then
      begin
        raise ERangeError.Create('Invalid Argo cloud member values');
      end;
      PutRaw(LStream, LMember.Span);
      PutU32(LStream, LMember.IslandId);
      PutU32(LStream, Cardinal(LMember.Ordinal));
      PutU64(LStream, QWord(LMember.Support));
      PutU64(LStream, QWord(LMember.Trials));
      PutU32(LStream, Cardinal(LMember.Weight));
    end;
    PutU32(LStream, Length(ACloud.Links));
    for LIndex := 0 to High(ACloud.Links) do
    begin
      LLink := ACloud.Links[LIndex];
      PutU32(LStream, LLink.ConditionCloud);
      PutU32(LStream, LLink.TargetCloud);
      PutU32(LStream, LLink.TargetIsland);
      PutRaw(LStream, LLink.TargetSpan);
      PutU8(LStream, Byte(Ord(LLink.TargetKind)));
      PutU8(LStream, Byte(Ord(LLink.Scope)));
      PutU64(LStream, QWord(LLink.Support));
      PutU64(LStream, QWord(LLink.Conflict));
      PutU64(LStream, QWord(LLink.Trials));
      PutU32(LStream, Cardinal(LLink.MinDistance));
      PutU32(LStream, Cardinal(LLink.MaxDistance));
      PutU32(LStream, Cardinal(LLink.Weight));
      PutU8(LStream, Byte(Ord(LLink.Hard)));
      PutU64(LStream, QWord(LLink.SinkFlux));
      PutU64(LStream, QWord(LLink.LeakFlux));
      PutU32(LStream, LLink.Pid.JointStop);
      PutU32(LStream, LLink.Pid.JointCont);
      PutU32(LStream, LLink.Pid.LocalOnlyStop);
      PutU32(LStream, LLink.Pid.LocalOnlyCont);
    end;
    PutU64(LStream, QWord(ACloud.Flux.InFlux));
    PutU64(LStream, QWord(ACloud.Flux.OutFlux));
    PutU64(LStream, QWord(ACloud.Flux.SinkFlux));
    PutU64(LStream, QWord(ACloud.Flux.LeakFlux));
    PutU64(LStream, QWord(ACloud.Flux.HeuristicLeakFlux));
    PutU64(LStream, QWord(ACloud.CloudStop));
    PutU64(LStream, QWord(ACloud.CloudCont));
    PutU64(LStream, QWord(ACloud.AcceptSupport));
    PutU64(LStream, QWord(ACloud.EmptyAcceptSupport));
    PutU32(LStream, Length(ACloud.NegSpaces));
    for LIndex := 0 to High(ACloud.NegSpaces) do
    begin
      LNeg := ACloud.NegSpaces[LIndex];
      PutU32(LStream, LNeg.TargetIsland);
      PutRaw(LStream, LNeg.TargetSpan);
      PutU8(LStream, Byte(Ord(LNeg.Scope)));
      PutU8(LStream, LNeg.Flags);
      for LWordIndex := 0 to 3 do
      begin
        PutU64(LStream, LNeg.Mask.SeenFollowers[LWordIndex]);
      end;
      PutU32(LStream, LNeg.Mask.TotalExposures);
      PutU32(LStream, LNeg.Mask.EofExposures);
    end;
    PutU32(LStream, Length(ACloud.Obligations));
    for LIndex := 0 to High(ACloud.Obligations) do
    begin
      LOblig := ACloud.Obligations[LIndex];
      PutU32(LStream, LOblig.TargetCloudId);
      PutU8(LStream, LOblig.Flags);
      PutU8(LStream, LOblig.MaxDepth);
      PutU16(LStream, LOblig.MaxDelayBytes);
      PutU64(LStream, QWord(LOblig.FulfillSupport));
      PutU64(LStream, QWord(LOblig.UnfulfilledConflict));
    end;
    Result := ToBytes(LStream);
  finally
    LStream.Free;
  end;
end;

function DecodeCloud(const ABytes: TBytes; out ACloud: TMuseCloud;
  out AError: String): Boolean;
var
  LFlag: Byte;
  LIndex: Integer;
  LMinLinkBytes: Integer;
  LStream: TMemoryStream;
  LValError: String;
  LVersion: Cardinal;
  LWordIndex: Integer;
begin
  ACloud := Default(TMuseCloud);
  AError := '';
  LStream := FromBytes(ABytes);
  try
    try
      GetMagic(LStream, CCloudMagic);
      LVersion := GetU32(LStream);
      if (LVersion <> ArgoCloudFormatVersion) and
          (LVersion <> ArgoCloudV4FormatVersion) then
      begin
        raise EReadError.Create('Unsupported Argo cloud version');
      end;
      ACloud.Id := GetU32(LStream);
      ACloud.Level := GetU8(LStream);
      LFlag := GetU8(LStream);
      if (ACloud.Id = 0) or (ACloud.Level < 1) or
          (LFlag > Ord(High(TCloudKind))) then
      begin
        raise EReadError.Create('Invalid Argo cloud header');
      end;
      ACloud.Kind := TCloudKind(LFlag);
      ACloud.Sequence := GetRaw(LStream);
      ACloud.Support := Int64(GetU64(LStream));
      ACloud.DescriptionGain := Int64(GetU64(LStream));
      if ACloud.Support < 0 then
      begin
        raise EReadError.Create('Invalid Argo cloud support');
      end;
      LFlag := GetU8(LStream);
      if LFlag > 1 then
      begin
        raise EReadError.Create('Invalid Argo cloud position flag');
      end;
      if LFlag = 1 then
      begin
        ACloud.Position.X := Integer(GetU32(LStream));
        ACloud.Position.Y := Integer(GetU32(LStream));
        ACloud.Position.Z := Integer(GetU32(LStream));
        ACloud.Position.Placed := True;
        if (Abs(Int64(ACloud.Position.X)) > CMaximumIslandCoordinate) or
            (Abs(Int64(ACloud.Position.Y)) > CMaximumIslandCoordinate) or
            (Abs(Int64(ACloud.Position.Z)) > CMaximumIslandCoordinate) then
        begin
          raise EReadError.Create('Argo cloud position is outside its bound');
        end;
      end;
      SetLength(ACloud.Members, GetBoundedCount(LStream,
        CMaximumIslandItems, 33, 'Argo cloud member'));
      for LIndex := 0 to High(ACloud.Members) do
      begin
        ACloud.Members[LIndex].Span := GetRaw(LStream);
        ACloud.Members[LIndex].IslandId := GetU32(LStream);
        ACloud.Members[LIndex].Ordinal := Integer(GetU32(LStream));
        ACloud.Members[LIndex].Support := Int64(GetU64(LStream));
        ACloud.Members[LIndex].Trials := Int64(GetU64(LStream));
        ACloud.Members[LIndex].Weight := Integer(GetU32(LStream));
        if (ACloud.Members[LIndex].Span = '') or
            (ACloud.Members[LIndex].IslandId = 0) or
            (ACloud.Members[LIndex].Ordinal < -1) or
            (ACloud.Members[LIndex].Support < 0) or
            (ACloud.Members[LIndex].Trials < 0) or
            (ACloud.Members[LIndex].Weight < 0) or
            (ACloud.Members[LIndex].Weight > CMaximumCloudWeight) then
        begin
          raise EReadError.Create('Invalid Argo cloud member values');
        end;
      end;
      if LVersion = ArgoCloudV4FormatVersion then
      begin
        LMinLinkBytes := 87;
      end
      else
      begin
        LMinLinkBytes := 54;
      end;
      SetLength(ACloud.Links, GetBoundedCount(LStream,
        CMaximumIslandItems, LMinLinkBytes, 'Argo cloud link'));
      for LIndex := 0 to High(ACloud.Links) do
      begin
        ACloud.Links[LIndex].ConditionCloud := GetU32(LStream);
        ACloud.Links[LIndex].TargetCloud := GetU32(LStream);
        ACloud.Links[LIndex].TargetIsland := GetU32(LStream);
        ACloud.Links[LIndex].TargetSpan := GetRaw(LStream);
        if LVersion = ArgoCloudV4FormatVersion then
        begin
          LFlag := GetU8(LStream);
          if LFlag > Ord(High(TCloudLinkTargetKind)) then
          begin
            raise EReadError.Create('Invalid Argo cloud link target kind');
          end;
          ACloud.Links[LIndex].TargetKind := TCloudLinkTargetKind(LFlag);
        end
        else
        begin
          ACloud.Links[LIndex].TargetKind := tkNode;
        end;
        LFlag := GetU8(LStream);
        if LFlag > Ord(High(TCloudLinkScope)) then
        begin
          raise EReadError.Create('Invalid Argo cloud link scope');
        end;
        ACloud.Links[LIndex].Scope := TCloudLinkScope(LFlag);
        ACloud.Links[LIndex].Support := Int64(GetU64(LStream));
        ACloud.Links[LIndex].Conflict := Int64(GetU64(LStream));
        ACloud.Links[LIndex].Trials := Int64(GetU64(LStream));
        ACloud.Links[LIndex].MinDistance := Integer(GetU32(LStream));
        ACloud.Links[LIndex].MaxDistance := Integer(GetU32(LStream));
        ACloud.Links[LIndex].Weight := Integer(GetU32(LStream));
        LFlag := GetU8(LStream);
        if LFlag > 1 then
        begin
          raise EReadError.Create('Invalid Argo cloud link hard flag');
        end;
        ACloud.Links[LIndex].Hard := LFlag = 1;
        if LVersion = ArgoCloudV4FormatVersion then
        begin
          ACloud.Links[LIndex].SinkFlux := Int64(GetU64(LStream));
          ACloud.Links[LIndex].LeakFlux := Int64(GetU64(LStream));
          ACloud.Links[LIndex].Pid.JointStop := GetU32(LStream);
          ACloud.Links[LIndex].Pid.JointCont := GetU32(LStream);
          ACloud.Links[LIndex].Pid.LocalOnlyStop := GetU32(LStream);
          ACloud.Links[LIndex].Pid.LocalOnlyCont := GetU32(LStream);
        end;
      end;
      if LVersion = ArgoCloudV4FormatVersion then
      begin
        ACloud.Flux.InFlux := Int64(GetU64(LStream));
        ACloud.Flux.OutFlux := Int64(GetU64(LStream));
        ACloud.Flux.SinkFlux := Int64(GetU64(LStream));
        ACloud.Flux.LeakFlux := Int64(GetU64(LStream));
        ACloud.Flux.HeuristicLeakFlux := Int64(GetU64(LStream));
        ACloud.CloudStop := Int64(GetU64(LStream));
        ACloud.CloudCont := Int64(GetU64(LStream));
        ACloud.AcceptSupport := Int64(GetU64(LStream));
        ACloud.EmptyAcceptSupport := Int64(GetU64(LStream));
        SetLength(ACloud.NegSpaces, GetBoundedCount(LStream,
          CMaximumIslandItems, 51, 'Argo cloud negative space'));
        for LIndex := 0 to High(ACloud.NegSpaces) do
        begin
          ACloud.NegSpaces[LIndex].TargetIsland := GetU32(LStream);
          ACloud.NegSpaces[LIndex].TargetSpan := GetRaw(LStream);
          LFlag := GetU8(LStream);
          if LFlag > Ord(High(TCloudLinkScope)) then
          begin
            raise EReadError.Create('Invalid Argo negative-space scope');
          end;
          ACloud.NegSpaces[LIndex].Scope := TCloudLinkScope(LFlag);
          ACloud.NegSpaces[LIndex].Flags := GetU8(LStream);
          for LWordIndex := 0 to 3 do
          begin
            ACloud.NegSpaces[LIndex].Mask.SeenFollowers[LWordIndex] :=
              GetU64(LStream);
          end;
          ACloud.NegSpaces[LIndex].Mask.TotalExposures := GetU32(LStream);
          ACloud.NegSpaces[LIndex].Mask.EofExposures := GetU32(LStream);
        end;
        SetLength(ACloud.Obligations, GetBoundedCount(LStream,
          CMaximumCloudObligations, 24, 'Argo cloud obligation'));
        for LIndex := 0 to High(ACloud.Obligations) do
        begin
          ACloud.Obligations[LIndex].TargetCloudId := GetU32(LStream);
          ACloud.Obligations[LIndex].Flags := GetU8(LStream);
          ACloud.Obligations[LIndex].MaxDepth := GetU8(LStream);
          ACloud.Obligations[LIndex].MaxDelayBytes := GetU16(LStream);
          ACloud.Obligations[LIndex].FulfillSupport := Int64(GetU64(LStream));
          ACloud.Obligations[LIndex].UnfulfilledConflict :=
            Int64(GetU64(LStream));
        end;
      end;
      AtEnd(LStream);
      if not ValidateCloudV4Local(ACloud, LValError) then
      begin
        raise EReadError.Create(LValError);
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

function EncodeIsland(const AIsland: TMuseIsland): TBytes;
var
  LError: String;
  LIndex: Integer;
  LIsV4: Boolean;
  LStream: TMemoryStream;
  LWordIndex: Integer;
begin
  LIsV4 := IslandHasV4Data(AIsland);
  if LIsV4 and (not ValidateIslandV4(AIsland, LError)) then
  begin
    raise ERangeError.Create(LError);
  end;
  LStream := TMemoryStream.Create;
  try
    PutMagic(LStream, CIslandMagic);
    if LIsV4 then
    begin
      PutU32(LStream, ArgoIslandV4FormatVersion);
    end
    else
    begin
      PutU32(LStream, ArgoFormatVersion);
    end;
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
    if LIsV4 then
    begin
      PutU8(LStream, Byte(Ord(AIsland.Position.Placed)));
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
      PutU64(LStream, QWord(AIsland.Flux.InFlux));
      PutU64(LStream, QWord(AIsland.Flux.OutFlux));
      PutU64(LStream, QWord(AIsland.Flux.SinkFlux));
      PutU64(LStream, QWord(AIsland.Flux.LeakFlux));
      PutU64(LStream, QWord(AIsland.Flux.HeuristicLeakFlux));
      PutU64(LStream, QWord(AIsland.Glue.StartGlueFlux));
      PutU64(LStream, QWord(AIsland.Glue.MaxSingleLeakTail));
      for LWordIndex := 0 to 3 do
      begin
        PutU64(LStream, AIsland.NegSpace.SeenFollowers[LWordIndex]);
      end;
      PutU32(LStream, AIsland.NegSpace.TotalExposures);
      PutU32(LStream, AIsland.NegSpace.EofExposures);
    end
    else if AIsland.Position.Placed then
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
  LDistance: Cardinal;
  LFlag: Byte;
  LIndex: Integer;
  LOutSum: Int64;
  LSinkSum: Int64;
  LStream: TMemoryStream;
  LValError: String;
  LVersion: Cardinal;
  LWordIndex: Integer;
begin
  AIsland := Default(TMuseIsland);
  AError := '';
  LStream := FromBytes(ABytes);
  try
    try
      GetMagic(LStream, CIslandMagic);
      LVersion := GetU32(LStream);
      if (LVersion <> ArgoFormatVersion) and
          (LVersion <> ArgoIslandV4FormatVersion) then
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
      if LVersion = ArgoIslandV4FormatVersion then
      begin
        LFlag := GetU8(LStream);
        if LFlag > 1 then
        begin
          raise EReadError.Create('Invalid Argo island position flag');
        end;
        if LFlag = 1 then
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
        end;
        AIsland.Flux.InFlux := Int64(GetU64(LStream));
        AIsland.Flux.OutFlux := Int64(GetU64(LStream));
        AIsland.Flux.SinkFlux := Int64(GetU64(LStream));
        AIsland.Flux.LeakFlux := Int64(GetU64(LStream));
        AIsland.Flux.HeuristicLeakFlux := Int64(GetU64(LStream));
        AIsland.Glue.StartGlueFlux := Int64(GetU64(LStream));
        AIsland.Glue.MaxSingleLeakTail := Int64(GetU64(LStream));
        for LWordIndex := 0 to 3 do
        begin
          AIsland.NegSpace.SeenFollowers[LWordIndex] := GetU64(LStream);
        end;
        AIsland.NegSpace.TotalExposures := GetU32(LStream);
        AIsland.NegSpace.EofExposures := GetU32(LStream);
        AIsland.FluxLegacySynthesized := False;
        AtEnd(LStream);
        if not ValidateIslandV4(AIsland, LValError) then
        begin
          raise EReadError.Create(LValError);
        end;
      end
      else
      begin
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
        AIsland.FluxLegacySynthesized := True;
        LOutSum := 0;
        LSinkSum := 0;
        for LIndex := 0 to High(AIsland.Links) do
        begin
          if AIsland.Links[LIndex].Value <> '' then
          begin
            if AIsland.Links[LIndex].Support <= High(Int64) - LOutSum then
            begin
              Inc(LOutSum, AIsland.Links[LIndex].Support);
            end;
          end
          else
          begin
            if AIsland.Links[LIndex].Support <= High(Int64) - LSinkSum then
            begin
              Inc(LSinkSum, AIsland.Links[LIndex].Support);
            end;
          end;
        end;
        AIsland.Flux.OutFlux := LOutSum;
        AIsland.Flux.SinkFlux := LSinkSum;
        if LSinkSum <= High(Int64) - LOutSum then
        begin
          AIsland.Flux.InFlux := LOutSum + LSinkSum;
        end
        else
        begin
          AIsland.Flux.InFlux := High(Int64);
        end;
      end;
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

function EncodeIdLeafEx(const AMagic: RawByteString;
  const AVersion: Cardinal; const AEntries: TIdEntries; const AStart,
  ACount: Integer): TBytes;
var
  LIndex: Integer;
  LStream: TMemoryStream;
begin
  LStream := TMemoryStream.Create;
  try
    PutMagic(LStream, AMagic);
    PutU32(LStream, AVersion);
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

function EncodeIdLeaf(const AEntries: TIdEntries; const AStart,
  ACount: Integer): TBytes;
begin
  Result := EncodeIdLeafEx(CIdLeafMagic, ArgoFormatVersion, AEntries,
    AStart, ACount);
end;

function EncodeCloudIdLeaf(const AEntries: TIdEntries; const AStart,
  ACount: Integer): TBytes;
begin
  Result := EncodeIdLeafEx(CCloudIdLeafMagic, ArgoCloudFormatVersion,
    AEntries, AStart, ACount);
end;

function DecodeIdLeafEx(const ABytes: TBytes; const AMagic: RawByteString;
  const AVersion: Cardinal; const ALabel: String; out AEntries: TIdEntries;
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
      GetMagic(LStream, AMagic);
      if GetU32(LStream) <> AVersion then
      begin
        raise EReadError.Create('Unsupported ' + ALabel + ' version');
      end;
      SetLength(AEntries, GetBoundedCount(LStream,
        ArgoIndexPageEntries, 92, ALabel));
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
          raise EReadError.Create('Invalid ' + ALabel + ' order');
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

function DecodeIdLeaf(const ABytes: TBytes; out AEntries: TIdEntries;
  out AError: String): Boolean;
begin
  Result := DecodeIdLeafEx(ABytes, CIdLeafMagic, ArgoFormatVersion,
    'Argo ID page', AEntries, AError);
end;

function DecodeCloudIdLeaf(const ABytes: TBytes; out AEntries: TIdEntries;
  out AError: String): Boolean;
begin
  Result := DecodeIdLeafEx(ABytes, CCloudIdLeafMagic, ArgoCloudFormatVersion,
    'Argo cloud ID page', AEntries, AError);
end;

function EncodeIdRootEx(const AMagic: RawByteString;
  const AVersion: Cardinal; const APages: TIdPages): TBytes;
var
  LIndex: Integer;
  LStream: TMemoryStream;
begin
  LStream := TMemoryStream.Create;
  try
    PutMagic(LStream, AMagic);
    PutU32(LStream, AVersion);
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

function EncodeIdRoot(const APages: TIdPages): TBytes;
begin
  Result := EncodeIdRootEx(CIdRootMagic, ArgoFormatVersion, APages);
end;

function EncodeCloudIdRoot(const APages: TIdPages): TBytes;
begin
  Result := EncodeIdRootEx(CCloudIdRootMagic, ArgoCloudFormatVersion, APages);
end;

function DecodeIdRootEx(const ABytes: TBytes; const AMagic: RawByteString;
  const AVersion: Cardinal; const ALabel: String; out APages: TIdPages;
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
      GetMagic(LStream, AMagic);
      if GetU32(LStream) <> AVersion then
      begin
        raise EReadError.Create('Unsupported ' + ALabel + ' version');
      end;
      SetLength(APages, GetBoundedCount(LStream,
        CMaximumRootPages, 84, ALabel));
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
          raise EReadError.Create('Invalid ' + ALabel + ' order');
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

function DecodeIdRoot(const ABytes: TBytes; out APages: TIdPages;
  out AError: String): Boolean;
begin
  Result := DecodeIdRootEx(ABytes, CIdRootMagic, ArgoFormatVersion,
    'Argo ID root', APages, AError);
end;

function DecodeCloudIdRoot(const ABytes: TBytes; out APages: TIdPages;
  out AError: String): Boolean;
begin
  Result := DecodeIdRootEx(ABytes, CCloudIdRootMagic, ArgoCloudFormatVersion,
    'Argo cloud ID root', APages, AError);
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

function EncodeSpanRootEx(const AMagic: RawByteString;
  const AVersion: Cardinal; const APages: TSpanPages): TBytes;
var
  LIndex: Integer;
  LStream: TMemoryStream;
begin
  LStream := TMemoryStream.Create;
  try
    PutMagic(LStream, AMagic);
    PutU32(LStream, AVersion);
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

function EncodeSpanRoot(const APages: TSpanPages): TBytes;
begin
  Result := EncodeSpanRootEx(CSpanRootMagic, ArgoFormatVersion, APages);
end;

function EncodeSpanCloudRoot(const APages: TSpanPages): TBytes;
begin
  Result := EncodeSpanRootEx(CSpanCloudRootMagic, ArgoCloudFormatVersion,
    APages);
end;

function DecodeSpanRootEx(const ABytes: TBytes; const AMagic: RawByteString;
  const AVersion: Cardinal; const ALabel: String;
  const ARequireNonEmpty: Boolean; out APages: TSpanPages;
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
      GetMagic(LStream, AMagic);
      if GetU32(LStream) <> AVersion then
      begin
        raise EReadError.Create('Unsupported ' + ALabel + ' version');
      end;
      SetLength(APages, GetBoundedCount(LStream,
        CMaximumRootPages, 84, ALabel));
      for LIndex := 0 to High(APages) do
      begin
        APages[LIndex].FirstSpan := GetRaw(LStream);
        APages[LIndex].LastSpan := GetRaw(LStream);
        APages[LIndex].Reference := GetRef(LStream);
        if (ARequireNonEmpty and ((APages[LIndex].FirstSpan = '') or
            (APages[LIndex].LastSpan = ''))) or
            (CompareRaw(APages[LIndex].FirstSpan,
            APages[LIndex].LastSpan) > 0) or ((LIndex > 0) and
            (CompareRaw(APages[LIndex - 1].LastSpan,
            APages[LIndex].FirstSpan) >= 0)) then
        begin
          raise EReadError.Create('Invalid ' + ALabel + ' order');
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

function DecodeSpanRoot(const ABytes: TBytes; out APages: TSpanPages;
  out AError: String): Boolean;
begin
  Result := DecodeSpanRootEx(ABytes, CSpanRootMagic, ArgoFormatVersion,
    'Argo span root', False, APages, AError);
end;

function DecodeSpanCloudRoot(const ABytes: TBytes; out APages: TSpanPages;
  out AError: String): Boolean;
begin
  Result := DecodeSpanRootEx(ABytes, CSpanCloudRootMagic,
    ArgoCloudFormatVersion, 'Argo span cloud root', True, APages, AError);
end;

function EncodeSpanCloudLeaf(const AEntries: TSpanCloudEntries; const AStart,
  ACount: Integer): TBytes;
var
  LCloudIndex: Integer;
  LIndex: Integer;
  LStream: TMemoryStream;
begin
  LStream := TMemoryStream.Create;
  try
    PutMagic(LStream, CSpanCloudLeafMagic);
    PutU32(LStream, ArgoCloudFormatVersion);
    PutU32(LStream, ACount);
    for LIndex := AStart to AStart + ACount - 1 do
    begin
      PutRaw(LStream, AEntries[LIndex].Span);
      PutU32(LStream, Length(AEntries[LIndex].CloudIDs));
      for LCloudIndex := 0 to High(AEntries[LIndex].CloudIDs) do
      begin
        PutU32(LStream, AEntries[LIndex].CloudIDs[LCloudIndex]);
      end;
    end;
    Result := ToBytes(LStream);
  finally
    LStream.Free;
  end;
end;

function DecodeSpanCloudLeaf(const ABytes: TBytes;
  out AEntries: TSpanCloudEntries; out AError: String): Boolean;
var
  LCloudIndex: Integer;
  LIdCount: Cardinal;
  LIndex: Integer;
  LStream: TMemoryStream;
begin
  AEntries := nil;
  AError := '';
  LStream := FromBytes(ABytes);
  try
    try
      GetMagic(LStream, CSpanCloudLeafMagic);
      if GetU32(LStream) <> ArgoCloudFormatVersion then
      begin
        raise EReadError.Create('Unsupported Argo span cloud page version');
      end;
      SetLength(AEntries, GetBoundedCount(LStream,
        ArgoIndexPageEntries, 13, 'Argo span cloud page'));
      for LIndex := 0 to High(AEntries) do
      begin
        AEntries[LIndex].Span := GetRaw(LStream);
        if (AEntries[LIndex].Span = '') or ((LIndex > 0) and
            (CompareRaw(AEntries[LIndex - 1].Span,
            AEntries[LIndex].Span) >= 0)) then
        begin
          raise EReadError.Create('Invalid Argo span cloud page order');
        end;
        LIdCount := GetBoundedCount(LStream, CMaximumIslandItems, 4,
          'Argo span cloud IDs');
        if LIdCount = 0 then
        begin
          raise EReadError.Create('Empty Argo span cloud entry');
        end;
        SetLength(AEntries[LIndex].CloudIDs, LIdCount);
        for LCloudIndex := 0 to High(AEntries[LIndex].CloudIDs) do
        begin
          AEntries[LIndex].CloudIDs[LCloudIndex] := GetU32(LStream);
          if (AEntries[LIndex].CloudIDs[LCloudIndex] = 0) or
              ((LCloudIndex > 0) and
              (AEntries[LIndex].CloudIDs[LCloudIndex - 1] >=
              AEntries[LIndex].CloudIDs[LCloudIndex])) then
          begin
            raise EReadError.Create('Invalid Argo span cloud ID order');
          end;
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
  const ABytes: TBytes; out APage: TArgoStore.TIndexPage;
  out AError: String): Boolean;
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
  if APage.Magic = CCloudIdRootMagic then
  begin
    Exit(DecodeCloudIdRoot(ABytes, APage.IdPages, AError));
  end;
  if APage.Magic = CCloudIdLeafMagic then
  begin
    Exit(DecodeCloudIdLeaf(ABytes, APage.IdEntries, AError));
  end;
  if APage.Magic = CSpanCloudRootMagic then
  begin
    Exit(DecodeSpanCloudRoot(ABytes, APage.SpanPages, AError));
  end;
  if APage.Magic = CSpanCloudLeafMagic then
  begin
    Exit(DecodeSpanCloudLeaf(ABytes, APage.SpanCloudEntries, AError));
  end;
  AError := 'Unexpected Argo object type';
  Result := False;
end;

function EncodeManifest(const AModel, ARevision: String;
  const AIslandCount: Cardinal; const ALinkCount: QWord;
  const AMaxSpan: Cardinal; const AIdRoot, ASpanRoot: TObjectRef;
  const ARevTotalStop: Int64 = 0;
  const ARevTotalCont: Int64 = 0): TBytes;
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
    if (ARevTotalStop > 0) or (ARevTotalCont > 0) then
    begin
      PutU64(LStream, QWord(ARevTotalStop));
      PutU64(LStream, QWord(ARevTotalCont));
    end;
    Result := ToBytes(LStream);
  finally
    LStream.Free;
  end;
end;

function EncodeManifestV3(const AModel, ARevision: String;
  const AIslandCount: Cardinal; const ALinkCount: QWord;
  const AMaxSpan: Cardinal; const AIdRoot, ASpanRoot: TObjectRef;
  const ACloudCount: Cardinal; const ACloudLinkCount: QWord;
  const AMaxCloudBytes: Cardinal;
  const ACloudIdRoot, ASpanCloudRoot: TObjectRef;
  const ARevTotalStop: Int64 = 0;
  const ARevTotalCont: Int64 = 0): TBytes;
var
  LStream: TMemoryStream;
begin
  LStream := TMemoryStream.Create;
  try
    PutMagic(LStream, CManifestMagic);
    PutU32(LStream, ArgoCloudFormatVersion);
    PutString(LStream, AModel);
    PutString(LStream, ARevision);
    PutU32(LStream, AIslandCount);
    PutU64(LStream, ALinkCount);
    PutU32(LStream, AMaxSpan);
    PutRef(LStream, AIdRoot);
    PutRef(LStream, ASpanRoot);
    PutU32(LStream, ACloudCount);
    PutU64(LStream, ACloudLinkCount);
    PutU32(LStream, AMaxCloudBytes);
    PutOptionalRef(LStream, ACloudIdRoot);
    PutOptionalRef(LStream, ASpanCloudRoot);
    if (ARevTotalStop > 0) or (ARevTotalCont > 0) then
    begin
      PutU64(LStream, QWord(ARevTotalStop));
      PutU64(LStream, QWord(ARevTotalCont));
    end;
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

procedure QuickSortClouds(var AValues: TMuseClouds;
  const ALeft, ARight: Integer);
var
  LIndex: Integer;
  LOther: Integer;
  LPivot: Cardinal;
  LValue: TMuseCloud;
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
    QuickSortClouds(AValues, ALeft, LOther);
  end;
  if LIndex < ARight then
  begin
    QuickSortClouds(AValues, LIndex, ARight);
  end;
end;

procedure SortClouds(var AValues: TMuseClouds);
begin
  if Length(AValues) > 1 then
  begin
    QuickSortClouds(AValues, 0, High(AValues));
  end;
end;

function CompareSpanCloudPair(const ALeft, ARight: TSpanCloudPair): Integer;
begin
  Result := CompareRaw(ALeft.Span, ARight.Span);
  if Result = 0 then
  begin
    if ALeft.CloudID < ARight.CloudID then
    begin
      Exit(-1);
    end;
    if ALeft.CloudID > ARight.CloudID then
    begin
      Exit(1);
    end;
  end;
end;

procedure QuickSortSpanCloudPairs(var AValues: TSpanCloudPairs;
  const ALeft, ARight: Integer);
var
  LIndex: Integer;
  LOther: Integer;
  LPivot: TSpanCloudPair;
  LValue: TSpanCloudPair;
begin
  LIndex := ALeft;
  LOther := ARight;
  LPivot := AValues[(ALeft + ARight) div 2];
  repeat
  begin
    while CompareSpanCloudPair(AValues[LIndex], LPivot) < 0 do
    begin
      Inc(LIndex);
    end;
    while CompareSpanCloudPair(AValues[LOther], LPivot) > 0 do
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
    QuickSortSpanCloudPairs(AValues, ALeft, LOther);
  end;
  if LIndex < ARight then
  begin
    QuickSortSpanCloudPairs(AValues, LIndex, ARight);
  end;
end;

function BuildSpanCloudEntries(const AClouds: TMuseClouds): TSpanCloudEntries;
var
  LCloud: TMuseCloud;
  LCount: Integer;
  LEntryCount: Integer;
  LGroupEnd: Integer;
  LIdCount: Integer;
  LIndex: Integer;
  LMember: TCloudMember;
  LPairs: TSpanCloudPairs;
  LScan: Integer;
  LTotal: Int64;
begin
  Result := nil;
  LTotal := 0;
  for LCloud in AClouds do
  begin
    Inc(LTotal, Length(LCloud.Members));
  end;
  if LTotal = 0 then
  begin
    Exit;
  end;
  if LTotal > Int64(16) * CMaximumIslandItems then
  begin
    raise EArgumentException.Create('Argo model has too many cloud members');
  end;
  SetLength(LPairs, LTotal);
  LCount := 0;
  for LCloud in AClouds do
  begin
    for LMember in LCloud.Members do
    begin
      LPairs[LCount].Span := LMember.Span;
      LPairs[LCount].CloudID := LCloud.Id;
      Inc(LCount);
    end;
  end;
  if Length(LPairs) > 1 then
  begin
    QuickSortSpanCloudPairs(LPairs, 0, High(LPairs));
  end;
  LEntryCount := 0;
  LIndex := 0;
  while LIndex < Length(LPairs) do
  begin
    LGroupEnd := LIndex + 1;
    while (LGroupEnd < Length(LPairs)) and
        (CompareRaw(LPairs[LGroupEnd].Span, LPairs[LIndex].Span) = 0) do
    begin
      Inc(LGroupEnd);
    end;
    if LEntryCount = Length(Result) then
    begin
      SetLength(Result, LEntryCount * 2 + 16);
    end;
    Result[LEntryCount].Span := LPairs[LIndex].Span;
    SetLength(Result[LEntryCount].CloudIDs, LGroupEnd - LIndex);
    LIdCount := 0;
    for LScan := LIndex to LGroupEnd - 1 do
    begin
      if (LIdCount = 0) or
          (Result[LEntryCount].CloudIDs[LIdCount - 1] <>
          LPairs[LScan].CloudID) then
      begin
        Result[LEntryCount].CloudIDs[LIdCount] := LPairs[LScan].CloudID;
        Inc(LIdCount);
      end;
    end;
    SetLength(Result[LEntryCount].CloudIDs, LIdCount);
    Inc(LEntryCount);
    LIndex := LGroupEnd;
  end;
  SetLength(Result, LEntryCount);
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

function ValidateCloudCross(const ACloud: TMuseCloud;
  const AIslands: TMuseIslands; const ACloudCount: Cardinal;
  const ARevStop, ARevCont: Int64; out AError: String): Boolean;
var
  LIndex: Integer;
  LLink: TCloudLink;
  LNeg: TCloudNegativeSpace;
  LOblig: TCloudObligation;
  LTargetIndex: Integer;
  LWordIndex: Integer;
begin
  if not ValidateCloudV4Local(ACloud, AError) then
  begin
    Exit(False);
  end;
  if (ACloud.CloudStop > ARevStop) or (ACloud.CloudCont > ARevCont) then
  begin
    AError := 'Argo cloud stop/continuation totals exceed revision totals';
    Exit(False);
  end;
  for LIndex := 0 to High(ACloud.Links) do
  begin
    LLink := ACloud.Links[LIndex];
    if (LLink.ConditionCloud > ACloudCount) or
        (LLink.TargetCloud > ACloudCount) then
    begin
      AError := 'Argo cloud link target is out of range';
      Exit(False);
    end;
    if LLink.TargetKind = tkNode then
    begin
      if (LLink.TargetCloud = 0) and (LLink.TargetIsland = 0) then
      begin
        AError := 'Argo cloud link target is out of range';
        Exit(False);
      end;
      if (LLink.TargetIsland = 0) and (LLink.TargetSpan <> '') then
      begin
        AError := 'Argo cloud link target span requires an owning island';
        Exit(False);
      end;
      if LLink.TargetIsland > 0 then
      begin
        if not FindIslandIndex(AIslands, LLink.TargetIsland,
            LTargetIndex) then
        begin
          AError := 'Argo cloud link target island is missing';
          Exit(False);
        end;
        if (LLink.TargetSpan <> '') and
            (not IslandHasSpan(AIslands[LTargetIndex], LLink.TargetSpan)) then
        begin
          AError := 'Argo cloud link target island does not own its span';
          Exit(False);
        end;
      end;
    end;
    if (Int64(LLink.Pid.JointStop) > ARevStop) or
        (Int64(LLink.Pid.LocalOnlyStop) >
        ARevStop - Int64(LLink.Pid.JointStop)) or
        (Int64(LLink.Pid.JointCont) > ARevCont) or
        (Int64(LLink.Pid.LocalOnlyCont) >
        ARevCont - Int64(LLink.Pid.JointCont)) or
        (Int64(LLink.Pid.LocalOnlyStop) > ARevStop - ACloud.CloudStop) or
        (Int64(LLink.Pid.LocalOnlyCont) > ARevCont - ACloud.CloudCont) then
    begin
      AError := 'Argo cloud link PID counts exceed revision totals';
      Exit(False);
    end;
  end;
  for LIndex := 0 to High(ACloud.NegSpaces) do
  begin
    LNeg := ACloud.NegSpaces[LIndex];
    if not FindIslandIndex(AIslands, LNeg.TargetIsland, LTargetIndex) then
    begin
      AError := 'Argo cloud negative-space target island is missing';
      Exit(False);
    end;
    if not IslandHasSpan(AIslands[LTargetIndex], LNeg.TargetSpan) then
    begin
      AError := 'Argo cloud negative-space target island does not own its span';
      Exit(False);
    end;
    for LWordIndex := 0 to 3 do
    begin
      if (LNeg.Mask.SeenFollowers[LWordIndex] and
          (not AIslands[LTargetIndex].NegSpace.SeenFollowers[LWordIndex])) <> 0 then
      begin
        AError := 'Argo cloud negative-space followers exceed owning island mask';
        Exit(False);
      end;
    end;
  end;
  for LIndex := 0 to High(ACloud.Obligations) do
  begin
    LOblig := ACloud.Obligations[LIndex];
    if LOblig.TargetCloudId > ACloudCount then
    begin
      AError := 'Argo cloud obligation target cloud is out of range';
      Exit(False);
    end;
  end;
  Result := True;
end;

function WriteObjectPrepared(const ARoot, AObjectID: String;
  const ABytes: TBytes; out AError: String): Boolean;
var
  LExisting: TBytes;
  LFile: TFileStream;
  LPath: String;
  LTemporary: String;
  LGuid: TGuid;
begin
  Result := False;
  AError := '';
  LTemporary := '';
  LPath := ObjectFile(ARoot, AObjectID);
  try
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
      if ArgoSha256(LExisting) <> AObjectID then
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
        if ArgoSha256(LExisting) <> AObjectID then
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

constructor TArgoObjectWriteWorker.Create(const ARoot: String;
  const AItems: PArgoPendingObjects; const ACount: Integer;
  const ANextIndex, AAbortFlag: PLongInt);
begin
  inherited Create(True);
  FreeOnTerminate := False;
  FRoot := ARoot;
  FItems := AItems;
  FCount := ACount;
  FNextIndex := ANextIndex;
  FAbortFlag := AAbortFlag;
  FFailed := False;
  FError := '';
end;

procedure TArgoObjectWriteWorker.Execute;
var
  LIndex: LongInt;
  LError: String;
begin
  try
    while InterlockedCompareExchange(FAbortFlag^, 0, 0) = 0 do
    begin
      LIndex := InterlockedIncrement(FNextIndex^) - 1;
      if LIndex >= FCount then
      begin
        Break;
      end;
      if not WriteObjectPrepared(FRoot, FItems^[LIndex].ObjectID,
          FItems^[LIndex].Data, LError) then
      begin
        FFailed := True;
        FError := LError;
        InterlockedExchange(FAbortFlag^, 1);
        Break;
      end;
    end;
  except
    on LException: Exception do
    begin
      FFailed := True;
      FError := LException.Message;
      InterlockedExchange(FAbortFlag^, 1);
    end;
  end;
end;

constructor TArgoObjectBatch.Create(const ARoot: String);
begin
  inherited Create;
  FRoot := ARoot;
  FObjectsDir := Combine(ARoot, 'objects');
  FDirReady := False;
  FItems := nil;
  FCount := 0;
  FBytes := 0;
end;

function TArgoObjectBatch.HasPending(const AObjectID: String): Boolean;
var
  LIndex: Integer;
begin
  for LIndex := 0 to FCount - 1 do
  begin
    if FItems[LIndex].ObjectID = AObjectID then
    begin
      Exit(True);
    end;
  end;
  Result := False;
end;

function TArgoObjectBatch.Add(const ABytes: TBytes; out AReference: TObjectRef;
  out AError: String): Boolean;
begin
  AReference := Default(TObjectRef);
  AError := '';
  if Length(ABytes) > CMaximumObjectBytes then
  begin
    AError := 'Argo object exceeds its size limit';
    Exit(False);
  end;
  AReference.ObjectID := ArgoSha256(ABytes);
  AReference.Size := Length(ABytes);
  if HasPending(AReference.ObjectID) then
  begin
    Exit(True);
  end;
  if FCount = Length(FItems) then
  begin
    SetLength(FItems, FCount + 64);
  end;
  FItems[FCount].ObjectID := AReference.ObjectID;
  FItems[FCount].Data := ABytes;
  Inc(FCount);
  Inc(FBytes, Length(ABytes));
  if (FCount >= CWriteBatchMaxObjects) or (FBytes >= CWriteBatchMaxBytes) then
  begin
    Exit(Flush(AError));
  end;
  Result := True;
end;

function TArgoObjectBatch.Flush(out AError: String): Boolean;
var
  LAbortFlag: LongInt;
  LIndex: Integer;
  LNextIndex: LongInt;
  LStarted: Integer;
  LWorkerCount: Integer;
  LWorkers: array of TArgoObjectWriteWorker;
begin
  AError := '';
  if FCount = 0 then
  begin
    Exit(True);
  end;
  try
    if not FDirReady then
    begin
      ForceDirectories(FObjectsDir);
      FDirReady := True;
    end;
    if FCount = 1 then
    begin
      Exit(WriteObjectPrepared(FRoot, FItems[0].ObjectID, FItems[0].Data,
        AError));
    end;
    LWorkerCount := CWriteBatchWorkers;
    if FCount < LWorkerCount then
    begin
      LWorkerCount := FCount;
    end;
    LNextIndex := 0;
    LAbortFlag := 0;
    LStarted := 0;
    SetLength(LWorkers, LWorkerCount);
    for LIndex := 0 to LWorkerCount - 1 do
    begin
      LWorkers[LIndex] := nil;
    end;
    Result := True;
    try
      try
        for LIndex := 0 to LWorkerCount - 1 do
        begin
          LWorkers[LIndex] := TArgoObjectWriteWorker.Create(FRoot, @FItems,
            FCount, @LNextIndex, @LAbortFlag);
          LWorkers[LIndex].Start;
          Inc(LStarted);
        end;
      except
        on LException: Exception do
        begin
          InterlockedExchange(LAbortFlag, 1);
          Result := False;
          AError := LException.Message;
        end;
      end;
      for LIndex := 0 to LStarted - 1 do
      begin
        LWorkers[LIndex].WaitFor;
        if Result and LWorkers[LIndex].Failed then
        begin
          Result := False;
          AError := LWorkers[LIndex].Error;
        end;
      end;
    finally
      for LIndex := 0 to LWorkerCount - 1 do
      begin
        LWorkers[LIndex].Free;
      end;
    end;
  finally
    FItems := nil;
    FCount := 0;
    FBytes := 0;
  end;
end;

class function TArgoWriter.WriteModel(const ARoot, AModelID,
  ARevisionID: String; const AIslands: TMuseIslands;
  out AError: String): Boolean;
var
  LModel: TMuseModel;
begin
  LModel := Default(TMuseModel);
  LModel.Islands := AIslands;
  LModel.Clouds := nil;
  Result := WriteModel(ARoot, AModelID, ARevisionID, LModel, AError);
end;

class function TArgoWriter.WriteModel(const ARoot, AModelID,
  ARevisionID: String; const AModel: TMuseModel;
  out AError: String): Boolean;
var
  LBatch: TArgoObjectBatch;
  LBytes: TBytes;
  LCloud: TMuseCloud;
  LCloudBytes: TByteArrays;
  LCloudIdEntries: TIdEntries;
  LCloudIdPages: TIdPages;
  LCloudLinkCount: QWord;
  LCloudMember: TCloudMember;
  LCloudRoot: TObjectRef;
  LClouds: TMuseClouds;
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
  LMaxCloudBytes: Cardinal;
  LMaxSpan: Cardinal;
  LPage: Integer;
  LPack: TMemoryStream;
  LPackStart: Integer;
  LPackReference: TObjectRef;
  LRoot: TObjectRef;
  LSpan: RawByteString;
  LSpanCloudEntries: TSpanCloudEntries;
  LSpanCloudPages: TSpanPages;
  LSpanCloudRoot: TObjectRef;
  LSpanEntries: TSpanEntries;
  LSpanIndex: Integer;
  LSpanPages: TSpanPages;
  LSpanRoot: TObjectRef;
  LTarget: String;
  LTargetIndex: Integer;
  LTemporary: String;
  LValError: String;
  LGuid: TGuid;
  LLease: TLifecycleLease;
begin
  Result := False;
  AError := '';
  if not AcquireStorageLease(ARoot, lmShared, LLease, AError) then
  begin
    Exit;
  end;
  LTemporary := '';
  LBatch := TArgoObjectBatch.Create(ARoot);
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
    if (AModel.RevTotalStop < 0) or (AModel.RevTotalCont < 0) then
    begin
      raise EArgumentException.Create(
        'Argo revision stop/continuation totals must be non-negative');
    end;
    LIslands := Copy(AModel.Islands);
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
      if IslandHasV4Data(LIsland) and
          (not ValidateIslandV4(LIsland, LValError)) then
      begin
        raise EArgumentException.Create(LValError);
      end;
      if IslandHasLegacyOnlyConflict(LIsland) then
      begin
        raise EArgumentException.Create(
          'Legacy Argo island cannot carry v4 glue or negative-space evidence');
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

    LClouds := Copy(AModel.Clouds);
    SortClouds(LClouds);
    if Length(LClouds) > CMaximumIslandItems then
    begin
      raise EArgumentException.Create('Argo model has too many clouds');
    end;
    LCloudLinkCount := 0;
    LMaxCloudBytes := 0;
    for LIndex := 0 to High(LClouds) do
    begin
      LCloud := LClouds[LIndex];
      if LCloud.Id <> Cardinal(LIndex + 1) then
      begin
        raise EArgumentException.Create(
          'Cloud IDs must be sequential starting at 1');
      end;
      if (LCloud.Level < 1) or (Ord(LCloud.Kind) > Ord(High(TCloudKind))) or
          (Length(LCloud.Sequence) > CMaximumStringBytes) or
          (LCloud.Support < 0) then
      begin
        raise EArgumentException.Create('Invalid Argo cloud header');
      end;
      if LCloud.Position.Placed and
          ((Abs(Int64(LCloud.Position.X)) > CMaximumIslandCoordinate) or
          (Abs(Int64(LCloud.Position.Y)) > CMaximumIslandCoordinate) or
          (Abs(Int64(LCloud.Position.Z)) > CMaximumIslandCoordinate)) then
      begin
        raise EArgumentException.Create(
          'Argo cloud position is outside its bound');
      end;
      if (Length(LCloud.Members) > CMaximumIslandItems) or
          (Length(LCloud.Links) > CMaximumIslandItems) then
      begin
        raise EArgumentException.Create('Argo cloud exceeds item limit');
      end;
      for LCloudMember in LCloud.Members do
      begin
        if (LCloudMember.Span = '') or (LCloudMember.IslandId = 0) or
            (LCloudMember.Ordinal < -1) or (LCloudMember.Support < 0) or
            (LCloudMember.Trials < 0) or (LCloudMember.Weight < 0) or
            (LCloudMember.Weight > CMaximumCloudWeight) then
        begin
          raise EArgumentException.Create('Invalid Argo cloud member');
        end;
        if (not FindIslandIndex(LIslands, LCloudMember.IslandId,
            LTargetIndex)) or
            (not IslandHasSpan(LIslands[LTargetIndex], LCloudMember.Span)) then
        begin
          raise EArgumentException.Create(
            'Argo cloud member span does not exist on its island');
        end;
      end;
      if not ValidateCloudCross(LCloud, LIslands, Cardinal(Length(LClouds)),
          AModel.RevTotalStop, AModel.RevTotalCont, LValError) then
      begin
        raise EArgumentException.Create(LValError);
      end;
      Inc(LCloudLinkCount, Length(LCloud.Links));
      if Cardinal(Length(LCloud.Sequence)) > LMaxCloudBytes then
      begin
        LMaxCloudBytes := Length(LCloud.Sequence);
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

    SetLength(LIdPages, (Length(LIdEntries) + ArgoIndexPageEntries - 1) div
      ArgoIndexPageEntries);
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
            if not LBatch.Add(LBytes, LPackReference, AError) then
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
        if not LBatch.Add(LBytes, LPackReference, AError) then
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
      if not LBatch.Add(LBytes, LIdPages[LPage].Reference, AError) then
      begin
        Exit;
      end;
      LIdPages[LPage].FirstID := LIdEntries[LIndex].Id;
      LIdPages[LPage].LastID := LIdEntries[LIndex + LCount - 1].Id;
    end;
    LBytes := EncodeIdRoot(LIdPages);
    if not LBatch.Add(LBytes, LRoot, AError) then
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
      if not LBatch.Add(LBytes, LSpanPages[LPage].Reference, AError) then
      begin
        Exit;
      end;
      LSpanPages[LPage].FirstSpan := LSpanEntries[LIndex].Span;
      LSpanPages[LPage].LastSpan := LSpanEntries[LIndex + LCount - 1].Span;
    end;
    LBytes := EncodeSpanRoot(LSpanPages);
    if not LBatch.Add(LBytes, LSpanRoot, AError) then
    begin
      Exit;
    end;

    if Length(LClouds) = 0 then
    begin
      LManifest := EncodeManifest(AModelID, ARevisionID, Length(LIslands),
        LLinkCount, LMaxSpan, LRoot, LSpanRoot, AModel.RevTotalStop,
        AModel.RevTotalCont);
    end
    else
    begin
      SetLength(LCloudIdEntries, Length(LClouds));
      SetLength(LCloudBytes, Length(LClouds));
      for LIndex := 0 to High(LClouds) do
      begin
        LCloudBytes[LIndex] := EncodeCloud(LClouds[LIndex]);
        LCloudIdEntries[LIndex].Id := LClouds[LIndex].Id;
      end;
      SetLength(LCloudIdPages,
        (Length(LCloudIdEntries) + ArgoIndexPageEntries - 1) div
        ArgoIndexPageEntries);
      for LPage := 0 to High(LCloudIdPages) do
      begin
        LIndex := LPage * ArgoIndexPageEntries;
        LCount := Length(LCloudIdEntries) - LIndex;
        if LCount > ArgoIndexPageEntries then
        begin
          LCount := ArgoIndexPageEntries;
        end;
        LPack := TMemoryStream.Create;
        try
          LPackStart := LIndex;
          for LSpanIndex := LIndex to LIndex + LCount - 1 do
          begin
            if Length(LCloudBytes[LSpanIndex]) > CMaximumObjectBytes then
            begin
              raise EWriteError.Create(
                'Encoded Argo cloud exceeds object limit');
            end;
            if (LPack.Size > 0) and
                (Length(LCloudBytes[LSpanIndex]) >
                CMaximumObjectBytes - LPack.Size) then
            begin
              LBytes := ToBytes(LPack);
              if not LBatch.Add(LBytes, LPackReference, AError) then
              begin
                Exit;
              end;
              while LPackStart < LSpanIndex do
              begin
                LCloudIdEntries[LPackStart].Artifact := LPackReference;
                Inc(LPackStart);
              end;
              LPack.Clear;
            end;
            LCloudIdEntries[LSpanIndex].Offset := LPack.Position;
            LCloudIdEntries[LSpanIndex].Length :=
              Length(LCloudBytes[LSpanIndex]);
            if Length(LCloudBytes[LSpanIndex]) > 0 then
            begin
              LPack.WriteBuffer(LCloudBytes[LSpanIndex][0],
                Length(LCloudBytes[LSpanIndex]));
            end;
          end;
          LBytes := ToBytes(LPack);
          if not LBatch.Add(LBytes, LPackReference, AError) then
          begin
            Exit;
          end;
          while LPackStart < LIndex + LCount do
          begin
            LCloudIdEntries[LPackStart].Artifact := LPackReference;
            Inc(LPackStart);
          end;
        finally
          LPack.Free;
        end;
        LBytes := EncodeCloudIdLeaf(LCloudIdEntries, LIndex, LCount);
        if not LBatch.Add(LBytes, LCloudIdPages[LPage].Reference,
            AError) then
        begin
          Exit;
        end;
        LCloudIdPages[LPage].FirstID := LCloudIdEntries[LIndex].Id;
        LCloudIdPages[LPage].LastID := LCloudIdEntries[LIndex + LCount - 1].Id;
      end;
      LBytes := EncodeCloudIdRoot(LCloudIdPages);
      if not LBatch.Add(LBytes, LCloudRoot, AError) then
      begin
        Exit;
      end;

      LSpanCloudEntries := BuildSpanCloudEntries(LClouds);
      SetLength(LSpanCloudPages,
        (Length(LSpanCloudEntries) + ArgoIndexPageEntries - 1) div
        ArgoIndexPageEntries);
      for LPage := 0 to High(LSpanCloudPages) do
      begin
        LIndex := LPage * ArgoIndexPageEntries;
        LCount := Length(LSpanCloudEntries) - LIndex;
        if LCount > ArgoIndexPageEntries then
        begin
          LCount := ArgoIndexPageEntries;
        end;
        LBytes := EncodeSpanCloudLeaf(LSpanCloudEntries, LIndex, LCount);
        if not LBatch.Add(LBytes, LSpanCloudPages[LPage].Reference,
            AError) then
        begin
          Exit;
        end;
        LSpanCloudPages[LPage].FirstSpan := LSpanCloudEntries[LIndex].Span;
        LSpanCloudPages[LPage].LastSpan :=
          LSpanCloudEntries[LIndex + LCount - 1].Span;
      end;
      LBytes := EncodeSpanCloudRoot(LSpanCloudPages);
      if not LBatch.Add(LBytes, LSpanCloudRoot, AError) then
      begin
        Exit;
      end;

      LManifest := EncodeManifestV3(AModelID, ARevisionID, Length(LIslands),
        LLinkCount, LMaxSpan, LRoot, LSpanRoot, Length(LClouds),
        LCloudLinkCount, LMaxCloudBytes, LCloudRoot, LSpanCloudRoot,
        AModel.RevTotalStop, AModel.RevTotalCont);
    end;
    if not LBatch.Flush(AError) then
    begin
      Exit;
    end;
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
    LBatch.Free;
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
  LRank: String;
  LRankRetired: String;
  LRetired: String;
  LTrust: String;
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
  { A policy can hold an optional learned profile longer than the reader.
    If Windows still locks one, leave the manifest and revision intact. }
  LTrust := Combine(RevisionDir(ARoot, ARevisionID), ArgoStoppingTrustFile);
  LRetired := LTrust + '.retired';
  if FileExists(LTrust) and not RenameFile(LTrust, LRetired) then
  begin
    AError := 'Could not retire Argo revision stopping trust';
    Exit(False);
  end;
  LRank := Combine(RevisionDir(ARoot, ARevisionID), ArgoGraphRankFile);
  LRankRetired := LRank + '.retired';
  if FileExists(LRank) and not RenameFile(LRank, LRankRetired) then
  begin
    if FileExists(LRetired) then
    begin
      RenameFile(LRetired, LTrust);
    end;
    AError := 'Could not retire Argo revision graph ranker';
    Exit(False);
  end;
  LPath := ManifestFile(ARoot, ARevisionID);
  if (not FileExists(LPath)) or DeleteFile(LPath) then
  begin
    if FileExists(LRetired) then
    begin
      DeleteFile(LRetired);
    end;
    if FileExists(LRankRetired) then
    begin
      DeleteFile(LRankRetired);
    end;
    RemoveDir(RevisionDir(ARoot, ARevisionID));
    Exit(True);
  end;
  if FileExists(LRetired) then
  begin
    RenameFile(LRetired, LTrust);
  end;
  if FileExists(LRankRetired) then
  begin
    RenameFile(LRankRetired, LRank);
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
    if LReader.FCloudCount > 0 then
    begin
      AddArtifactReference(AReferences, aokIndexPage, LReader.FCloudIdRootID,
        LReader.FCloudIdRootSize, LReader.FCloudIdRootID);
      AddArtifactReference(AReferences, aokIndexPage, LReader.FSpanCloudRootID,
        LReader.FSpanCloudRootSize, LReader.FSpanCloudRootID);
      Result := LReader.ReadVerifiedObject(aokIndexPage,
        LReader.FCloudIdRootID, LReader.FCloudIdRootSize, LBytes, AError);
      if (Result <> rsReady) or
          (not DecodeCloudIdRoot(LBytes, LPages, AError)) then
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
            (not DecodeCloudIdLeaf(LBytes, LEntries, AError)) then
        begin
          Exit(rsDamaged);
        end;
        for LEntry in LEntries do
        begin
          AddArtifactReference(AReferences, aokCloudPack,
            LEntry.Artifact.ObjectID, LEntry.Artifact.Size,
            LEntry.Artifact.ObjectID);
        end;
      end;
      Result := LReader.ReadVerifiedObject(aokIndexPage,
        LReader.FSpanCloudRootID, LReader.FSpanCloudRootSize, LBytes, AError);
      if (Result <> rsReady) or
          (not DecodeSpanCloudRoot(LBytes, LSpanPages, AError)) then
      begin
        Exit(rsDamaged);
      end;
      for LSpanPage in LSpanPages do
      begin
        AddArtifactReference(AReferences, aokIndexPage,
          LSpanPage.Reference.ObjectID, LSpanPage.Reference.Size,
          LSpanPage.Reference.ObjectID);
      end;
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

function ParseRecoveryAuditLine(const ALine: RawByteString;
  out APhase, AToken, ARevision: String): Boolean;
var
  LField: Integer;
  LFields: array[0..5] of String;
  LIndex: Integer;
  LStart: Integer;
begin
  APhase := '';
  AToken := '';
  ARevision := '';
  LField := 0;
  LStart := 1;
  for LIndex := 1 to Length(ALine) do
  begin
    if ALine[LIndex] = '|' then
    begin
      if LField >= 5 then
      begin
        Exit(False);
      end;
      LFields[LField] := String(Copy(ALine, LStart, LIndex - LStart));
      Inc(LField);
      LStart := LIndex + 1;
    end;
  end;
  if LField <> 5 then
  begin
    Exit(False);
  end;
  LFields[5] := String(Copy(ALine, LStart, Length(ALine) - LStart + 1));
  if (LFields[1] <> 'intent') and (LFields[1] <> 'complete') then
  begin
    Exit(False);
  end;
  if not IsArgoIdentifier(LFields[3]) then
  begin
    Exit(False);
  end;
  APhase := LFields[1];
  AToken := LFields[3];
  ARevision := LFields[4];
  Result := True;
end;

function InspectRecoveryAuditState(const AAuditPath, APinToken: String;
  out AHasPendingIntent: Boolean; out APendingRevision: String;
  out AError: String): Boolean;
var
  LBytes: RawByteString;
  LEnd: Integer;
  LFile: TFileStream;
  LLine: RawByteString;
  LPhase: String;
  LRevision: String;
  LStart: Integer;
  LToken: String;
begin
  AHasPendingIntent := False;
  APendingRevision := '';
  AError := '';
  if DirectoryExists(AAuditPath) then
  begin
    AError := 'Argo orphan recovery audit path is a directory';
    Exit(False);
  end;
  if not FileExists(AAuditPath) then
  begin
    Exit(True);
  end;
  try
    LFile := TFileStream.Create(AAuditPath, fmOpenRead or fmShareDenyWrite);
    try
      if LFile.Size > CMaximumObjectBytes then
      begin
        AError := 'Argo orphan recovery audit exceeds size limit';
        Exit(False);
      end;
      SetLength(LBytes, LFile.Size);
      if LFile.Size > 0 then
      begin
        LFile.ReadBuffer(LBytes[1], LFile.Size);
      end;
    finally
      LFile.Free;
    end;
  except
    on LException: Exception do
    begin
      AError := 'Could not read Argo orphan recovery audit: ' +
        LException.Message;
      Exit(False);
    end;
  end;
  LStart := 1;
  while LStart <= Length(LBytes) do
  begin
    LEnd := LStart;
    while (LEnd <= Length(LBytes)) and (LBytes[LEnd] <> #10) do
    begin
      Inc(LEnd);
    end;
    if LEnd > Length(LBytes) then
    begin
      { Ignore an incomplete unterminated trailing line from a prior crash. }
      Break;
    end;
    LLine := Copy(LBytes, LStart, LEnd - LStart);
    if (Length(LLine) > 0) and (LLine[Length(LLine)] = #13) then
    begin
      SetLength(LLine, Length(LLine) - 1);
    end;
    if (LLine <> '') and
        ParseRecoveryAuditLine(LLine, LPhase, LToken, LRevision) and
        (LToken = APinToken) then
    begin
      if LPhase = 'intent' then
      begin
        AHasPendingIntent := True;
        APendingRevision := LRevision;
      end
      else if LPhase = 'complete' then
      begin
        AHasPendingIntent := False;
        APendingRevision := '';
      end;
    end;
    LStart := LEnd + 1;
  end;
  Result := True;
end;

function AppendDurableAuditRecord(const AAuditPath: String;
  const ALine: RawByteString; out AError: String): Boolean;
var
  LExpectedEnd: Int64;
  LLastByte: Byte;
  LStream: TFileStream;
begin
  Result := False;
  AError := '';
  if DirectoryExists(AAuditPath) then
  begin
    AError := 'Argo orphan recovery audit path is a directory';
    Exit;
  end;
  if not ForceDirectories(ExtractFileDir(AAuditPath)) then
  begin
    AError := 'Could not create Argo orphan recovery audit directory';
    Exit;
  end;
  try
    if FileExists(AAuditPath) then
    begin
      LStream := TFileStream.Create(AAuditPath,
        fmOpenReadWrite or fmShareExclusive);
    end
    else
    begin
      LStream := TFileStream.Create(AAuditPath, fmCreate);
    end;
    try
      if LStream.Size > 0 then
      begin
        LStream.Position := LStream.Size - 1;
        LStream.ReadBuffer(LLastByte, 1);
        if LLastByte <> Ord(#10) then
        begin
          LStream.Position := LStream.Size;
          LStream.WriteByte(Ord(#10));
        end;
      end;
      LStream.Position := LStream.Size;
      LExpectedEnd := LStream.Position + Length(ALine);
      if Length(ALine) > 0 then
      begin
        LStream.WriteBuffer(ALine[1], Length(ALine));
      end;
      if LStream.Position <> LExpectedEnd then
      begin
        AError := 'Short write on Argo orphan recovery audit';
        Exit;
      end;
      if not FileFlush(LStream.Handle) then
      begin
        AError := 'Could not flush Argo orphan recovery audit';
        Exit;
      end;
    finally
      LStream.Free;
    end;
    Result := True;
  except
    on LException: Exception do
    begin
      AError := 'Could not write Argo orphan recovery audit: ' +
        LException.Message;
    end;
  end;
end;

function FormatRecoveryAuditLine(const APhase, AActorID, APinToken,
  ARevisionLabel, AReasonText: String): RawByteString;
begin
  Result := UTF8Encode(IntToStr(DateTimeToUnix(Now, False)) + '|' +
    APhase + '|' + AActorID + '|' + APinToken + '|' + ARevisionLabel + '|' +
    AReasonText + #10);
end;

class function TArgoWriter.RecoverOrphanPin(const ARoot, APinToken, AActorID,
  AReason: String; out ARemoved: Boolean; out AError: String): Boolean;
var
  LOutcome: TArgoRecoveryOutcome;
begin
  Result := RecoverOrphanPin(ARoot, APinToken, AActorID, AReason,
    LOutcome, AError);
  ARemoved := Result and (LOutcome = aroRecovered);
end;

class function TArgoWriter.RecoverOrphanPin(const ARoot, APinToken, AActorID,
  AReason: String; out AOutcome: TArgoRecoveryOutcome;
  out AError: String): Boolean;
var
  LAuditLine: RawByteString;
  LAuditPath: String;
  LDisappeared: Boolean;
  LHasPendingIntent: Boolean;
  LInfo: TArgoPinInfo;
  LLease: TLifecycleLease;
  LPath: String;
  LPendingRevision: String;
  LPinDir: String;
  LReadError: String;
  LRevisionLabel: String;
  LReasonText: String;
begin
  AOutcome := aroFailedBeforeRemoval;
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
    LPinDir := PinDir(ARoot);
    if FileExists(LPinDir) and (not DirectoryExists(LPinDir)) then
    begin
      AError := 'Argo pin path is not a directory';
      Exit;
    end;
    LAuditPath := Combine(LPinDir, 'recovery.audit');
    if not InspectRecoveryAuditState(LAuditPath, APinToken,
        LHasPendingIntent, LPendingRevision, AError) then
    begin
      Exit;
    end;
    LPath := PinFile(ARoot, APinToken);
    if DirectoryExists(LPath) then
    begin
      AError := 'Cannot recover a directory pin entry';
      Exit;
    end;
    if not FileExists(LPath) then
    begin
      if LHasPendingIntent then
      begin
        if LPendingRevision <> '' then
        begin
          LRevisionLabel := LPendingRevision;
        end
        else
        begin
          LRevisionLabel := 'corrupt';
        end;
        LAuditLine := FormatRecoveryAuditLine('complete', AActorID, APinToken,
          LRevisionLabel, LReasonText);
        if not AppendDurableAuditRecord(LAuditPath, LAuditLine, AError) then
        begin
          AOutcome := aroRemovedPendingAudit;
          AError := 'Argo orphan pin was already removed and completion ' +
            'audit flush failed; retry to reconcile (' + AError + ')';
          Exit;
        end;
        AOutcome := aroReconciled;
        Exit(True);
      end;
      AOutcome := aroAlreadyRecovered;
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
    LAuditLine := FormatRecoveryAuditLine('intent', AActorID, APinToken,
      LRevisionLabel, LReasonText);
    if not AppendDurableAuditRecord(LAuditPath, LAuditLine, AError) then
    begin
      AOutcome := aroFailedBeforeRemoval;
      Exit;
    end;
    if not DeleteFile(LPath) then
    begin
      AOutcome := aroFailedBeforeRemoval;
      AError := 'Could not remove orphan Argo revision pin';
      Exit;
    end;
    LAuditLine := FormatRecoveryAuditLine('complete', AActorID, APinToken,
      LRevisionLabel, LReasonText);
    if FailNextRecoveryCompleteAudit then
    begin
      FailNextRecoveryCompleteAudit := False;
      AOutcome := aroRemovedPendingAudit;
      AError := 'Argo orphan pin removed but completion audit flush failed; ' +
        'retry to reconcile';
      Exit;
    end;
    if not AppendDurableAuditRecord(LAuditPath, LAuditLine, AError) then
    begin
      AOutcome := aroRemovedPendingAudit;
      AError := 'Argo orphan pin removed but completion audit flush failed; ' +
        'retry to reconcile (' + AError + ')';
      Exit;
    end;
    AOutcome := aroRecovered;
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
var
  LPath: String;
  LRanker: IGraphRanker;
  LTrust: ITrustGraph;
begin
  Create(ARevisionID, TLocalTransport.Create(ARoot), ACacheCapacity);
  if FOpenStatus <> rsReady then
  begin
    Exit;
  end;
  { Only local revision directories supply this optional, paged profile.
    Never accept a path from a prompt, remote peer or service request. }
  LPath := Combine(RevisionDir(ARoot, ARevisionID), ArgoStoppingTrustFile);
  if FileExists(LPath) then
  begin
    try
      LTrust := OpenTrustGraph(LPath);
      CheckTrustRevision(LTrust, FModelID, FRevisionID);
      FStoppingTrust := LTrust;
    except
      on LException: Exception do
      begin
        FOpenStatus := rsDamaged;
        FError := 'Invalid revision stopping trust: ' + LException.Message;
      end;
    end;
  end;
  if FOpenStatus <> rsReady then
  begin
    Exit;
  end;
  LPath := Combine(RevisionDir(ARoot, ARevisionID), ArgoGraphRankFile);
  if FileExists(LPath) then
  begin
    try
      LRanker := LoadGraphRanker(LPath, FModelID, FRevisionID);
      FGraphRanker := LRanker;
    except
      on LException: Exception do
      begin
        FOpenStatus := rsDamaged;
        FError := 'Invalid revision graph ranker: ' + LException.Message;
      end;
    end;
  end;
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
  FGraphRanker := nil;
  FStoppingTrust := nil;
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
  LVersion: Cardinal;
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
      LVersion := GetU32(LStream);
      if (LVersion <> ArgoFormatVersion) and
          (LVersion <> ArgoCloudFormatVersion) then
      begin
        FError := 'Unsupported Argo manifest version';
        Exit(rsIncompatible);
      end;
      FFormatVersion := LVersion;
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
      if LVersion = ArgoCloudFormatVersion then
      begin
        FCloudCount := GetU32(LStream);
        if FCloudCount > CMaximumIslandItems then
        begin
          raise EReadError.Create('Argo manifest cloud count exceeds limit');
        end;
        FCloudLinkCount := GetU64(LStream);
        FMaxCloudBytes := GetU32(LStream);
        if FMaxCloudBytes > CMaximumStringBytes then
        begin
          raise EReadError.Create(
            'Argo manifest max cloud bytes exceeds limit');
        end;
        if (FCloudCount = 0) and
            ((FCloudLinkCount <> 0) or (FMaxCloudBytes <> 0)) then
        begin
          raise EReadError.Create(
            'Argo manifest cloud summary disagrees with zero clouds');
        end;
        LReference := GetOptionalRef(LStream, FCloudCount > 0);
        FCloudIdRootID := LReference.ObjectID;
        FCloudIdRootSize := LReference.Size;
        LReference := GetOptionalRef(LStream, FCloudCount > 0);
        FSpanCloudRootID := LReference.ObjectID;
        FSpanCloudRootSize := LReference.Size;
      end
      else
      begin
        FCloudCount := 0;
        FCloudLinkCount := 0;
        FMaxCloudBytes := 0;
        FCloudIdRootID := '';
        FCloudIdRootSize := 0;
        FSpanCloudRootID := '';
        FSpanCloudRootSize := 0;
      end;
      if LStream.Size - LStream.Position = 16 then
      begin
        FRevTotalStop := Int64(GetU64(LStream));
        FRevTotalCont := Int64(GetU64(LStream));
        if (FRevTotalStop < 0) or (FRevTotalCont < 0) or
            ((FRevTotalStop = 0) and (FRevTotalCont = 0)) then
        begin
          raise EReadError.Create('Invalid Argo manifest revision totals');
        end;
      end
      else
      begin
        FRevTotalStop := 0;
        FRevTotalCont := 0;
      end;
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
        if (AKind = aokCloudPack) or
            ((AKind = aokIndexPage) and
            IsCloudIndexMagic(FCache[LIndex].Page.Magic)) then
        begin
          Inc(FStats.CloudCacheHits);
        end
        else
        begin
          Inc(FStats.CacheHits);
        end;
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
    if AKind = aokCloudPack then
    begin
      Inc(FStats.CloudBytesRead, Length(AData));
      Inc(FStats.CloudPackReads);
    end
    else if (AKind = aokIndexPage) and IsCloudIndexMagic(LPage.Magic) then
    begin
      Inc(FStats.CloudBytesRead, Length(AData));
      Inc(FStats.CloudPageReads);
      if Assigned(APage) then
      begin
        APage^ := LPage;
      end;
    end
    else
    begin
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

function TArgoStore.HasClouds: Boolean;
begin
  Result := FCloudCount > 0;
end;

function TArgoStore.CloudCount: Cardinal;
begin
  Result := FCloudCount;
end;

function TArgoStore.CloudLinkCount: QWord;
begin
  Result := FCloudLinkCount;
end;

function TArgoStore.MaxCloudBytes: Cardinal;
begin
  Result := FMaxCloudBytes;
end;

function TArgoStore.FindCloudsBySpan(const ASpan: RawByteString;
  out ACloudIds: TCloudIds): TReadStatus;
var
  LError: String;
begin
  Result := FindCloudsBySpanUnlocked(ASpan, ACloudIds, LError);
end;

function TArgoStore.FindCloudsBySpan(const ASpan: RawByteString;
  out ACloudIds: TCloudIds; out AError: String): TReadStatus;
begin
  Result := FindCloudsBySpanUnlocked(ASpan, ACloudIds, AError);
end;

function TArgoStore.ReadCloud(const AId: Cardinal;
  out ACloud: TMuseCloud): TReadStatus;
var
  LError: String;
begin
  Result := ReadCloudUnlocked(AId, ACloud, LError);
end;

function TArgoStore.ReadCloud(const AId: Cardinal; out ACloud: TMuseCloud;
  out AError: String): TReadStatus;
begin
  Result := ReadCloudUnlocked(AId, ACloud, AError);
end;

function TArgoStore.ListCloudIds(out AIds: TCloudIds): TReadStatus;
var
  LError: String;
begin
  Result := ListCloudIdsUnlocked(AIds, LError);
end;

function TArgoStore.ListCloudIds(out AIds: TCloudIds;
  out AError: String): TReadStatus;
begin
  Result := ListCloudIdsUnlocked(AIds, AError);
end;

function TArgoStore.RevisionStopCount: Int64;
begin
  Result := FRevTotalStop;
end;

function TArgoStore.RevisionContCount: Int64;
begin
  Result := FRevTotalCont;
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

procedure TArgoStore.CacheCloud(const ACloud: TMuseCloud);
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
    for LIndex := 0 to High(FDecodedClouds) do
    begin
      if FDecodedClouds[LIndex].Cloud.Id = ACloud.Id then
      begin
        LSlot := LIndex;
        Break;
      end;
    end;
    if LSlot < 0 then
    begin
      if Length(FDecodedClouds) < FCacheCapacity then
      begin
        LSlot := Length(FDecodedClouds);
        SetLength(FDecodedClouds, LSlot + 1);
      end
      else
      begin
        LSlot := 0;
        for LIndex := 1 to High(FDecodedClouds) do
        begin
          if FDecodedClouds[LIndex].LastUse <
              FDecodedClouds[LSlot].LastUse then
          begin
            LSlot := LIndex;
          end;
        end;
      end;
    end;
    Inc(FClock);
    FDecodedClouds[LSlot].LastUse := FClock;
    FDecodedClouds[LSlot].Cloud := CopyCloud(ACloud);
  finally
    FLock.Release;
  end;
end;

function TArgoStore.FindCloudsBySpanUnlocked(const ASpan: RawByteString;
  out ACloudIds: TCloudIds; out AError: String): TReadStatus;
var
  LHigh: Integer;
  LLeaf: TIndexPage;
  LLow: Integer;
  LMid: Integer;
  LOrder: Integer;
  LPage: TSpanPage;
  LRoot: TIndexPage;
begin
  ACloudIds := nil;
  AError := '';
  if FOpenStatus <> rsReady then
  begin
    AError := LastError;
    Exit(FOpenStatus);
  end;
  SetError('');
  if (ASpan = '') or (FCloudCount = 0) then
  begin
    Exit(rsMissing);
  end;
  Result := LoadPage(FSpanCloudRootID, FSpanCloudRootSize,
    CSpanCloudRootMagic, LRoot, AError);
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
        CSpanCloudLeafMagic, LLeaf, AError);
      if Result <> rsReady then
      begin
        Exit;
      end;
      LLow := 0;
      LHigh := High(LLeaf.SpanCloudEntries);
      while LLow <= LHigh do
      begin
        LMid := (LLow + LHigh) div 2;
        LOrder := CompareRaw(ASpan, LLeaf.SpanCloudEntries[LMid].Span);
        if LOrder = 0 then
        begin
          ACloudIds := Copy(LLeaf.SpanCloudEntries[LMid].CloudIDs);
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

function TArgoStore.ReadCloudUnlocked(const AId: Cardinal;
  out ACloud: TMuseCloud; out AError: String): TReadStatus;
var
  LBytes: TBytes;
  LEntry: TIdEntry;
  LHigh: Integer;
  LLeaf: TIndexPage;
  LLow: Integer;
  LMid: Integer;
  LPage: TIdPage;
  LRoot: TIndexPage;
begin
  ACloud := Default(TMuseCloud);
  AError := '';
  if FOpenStatus <> rsReady then
  begin
    AError := LastError;
    Exit(FOpenStatus);
  end;
  SetError('');
  if (AId = 0) or (FCloudCount = 0) then
  begin
    Exit(rsMissing);
  end;
  FLock.Acquire;
  try
    for LMid := 0 to High(FDecodedClouds) do
    begin
      if FDecodedClouds[LMid].Cloud.Id = AId then
      begin
        ACloud := CopyCloud(FDecodedClouds[LMid].Cloud);
        Inc(FClock);
        FDecodedClouds[LMid].LastUse := FClock;
        Inc(FStats.CloudCacheHits);
        Exit(rsReady);
      end;
    end;
  finally
    FLock.Release;
  end;
  Result := LoadPage(FCloudIdRootID, FCloudIdRootSize, CCloudIdRootMagic,
    LRoot, AError);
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
        CCloudIdLeafMagic, LLeaf, AError);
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
          Result := ReadVerifiedObject(aokCloudPack, LEntry.Artifact.ObjectID,
            LEntry.Artifact.Size, LBytes, AError);
          if Result <> rsReady then
          begin
            Exit;
          end;
          if (not DecodeCloud(Copy(LBytes, Integer(LEntry.Offset),
              Integer(LEntry.Length)), ACloud, AError)) or
              (ACloud.Id <> AId) then
          begin
            ACloud := Default(TMuseCloud);
            RemoveCachedObject(aokCloudPack, LEntry.Artifact.ObjectID);
            if AError = '' then
            begin
              AError := 'Argo cloud ID does not match its index';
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
            Inc(FStats.DecodedClouds);
          finally
            FLock.Release;
          end;
          CacheCloud(ACloud);
          Exit(rsReady);
        end;
      end;
      Exit(rsMissing);
    end;
  end;
  Result := rsMissing;
end;

function TArgoStore.ListCloudIdsUnlocked(out AIds: TCloudIds;
  out AError: String): TReadStatus;
var
  LCapacity: Integer;
  LEntry: TIdEntry;
  LIndex: Integer;
  LLeaf: TIndexPage;
  LPage: TIdPage;
  LRoot: TIndexPage;
begin
  AIds := nil;
  AError := '';
  if FOpenStatus <> rsReady then
  begin
    AError := LastError;
    Exit(FOpenStatus);
  end;
  SetError('');
  if FCloudCount = 0 then
  begin
    Exit(rsReady);
  end;
  Result := LoadPage(FCloudIdRootID, FCloudIdRootSize, CCloudIdRootMagic,
    LRoot, AError);
  if Result <> rsReady then
  begin
    Exit;
  end;
  LCapacity := 0;
  LIndex := 0;
  for LPage in LRoot.IdPages do
  begin
    Result := LoadPage(LPage.Reference.ObjectID, LPage.Reference.Size,
      CCloudIdLeafMagic, LLeaf, AError);
    if Result <> rsReady then
    begin
      AIds := nil;
      Exit;
    end;
    if (Length(LLeaf.IdEntries) = 0) or
        (LLeaf.IdEntries[0].Id <> LPage.FirstID) or
        (LLeaf.IdEntries[High(LLeaf.IdEntries)].Id <> LPage.LastID) then
    begin
      AIds := nil;
      AError := 'Argo cloud ID root range disagrees with its leaf';
      SetError(AError);
      Exit(rsDamaged);
    end;
    if (Length(LLeaf.IdEntries) > CMaximumIslandItems) or
        (LIndex > CMaximumIslandItems - Length(LLeaf.IdEntries)) then
    begin
      AIds := nil;
      AError := 'Argo cloud index exceeds limit';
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
      SetLength(AIds, LCapacity);
    end;
    for LEntry in LLeaf.IdEntries do
    begin
      AIds[LIndex] := LEntry.Id;
      Inc(LIndex);
    end;
  end;
  SetLength(AIds, LIndex);
  if Cardinal(LIndex) <> FCloudCount then
  begin
    AIds := nil;
    AError := 'Argo cloud index disagrees with its manifest count';
    SetError(AError);
    Exit(rsDamaged);
  end;
  Result := rsReady;
end;

function TArgoStore.FullValidationUnlocked(out AError: String): TReadStatus;
var
  LActualMaxCloudBytes: Cardinal;
  LActualMaxSpan: Cardinal;
  LBytes: TBytes;
  LCloud: TMuseCloud;
  LCloudIdIndex: Integer;
  LCloudLinkTotal: QWord;
  LCloudMember: TCloudMember;
  LCloudTotal: Cardinal;
  LEntries: TIdEntries;
  LEntry: TIdEntry;
  LError: String;
  LExpectedIndex: Integer;
  LExpectedSpanClouds: TSpanCloudEntries;
  LIndexPage: TIndexPage;
  LIsland: TMuseIsland;
  LIslandIndex: Integer;
  LIslandTotal: Cardinal;
  LLink: TIslandLink;
  LLinkTotal: QWord;
  LPack: TBytes;
  LPackID: String;
  LPage: TIdPage;
  LPages: TIdPages;
  LSpan: RawByteString;
  LSpanCloudEntries: TSpanCloudEntries;
  LSpanCloudIndex: Integer;
  LSpanEntries: TSpanEntries;
  LSpanExpected: QWord;
  LSpanIndex: Integer;
  LSpanPage: TSpanPage;
  LSpanPages: TSpanPages;
  LSpanTotal: QWord;
  LTargetIndex: Integer;
  LValidatedClouds: TMuseClouds;
  LValidatedIslands: TMuseIslands;
begin
  AError := '';
  LError := '';
  LValidatedClouds := nil;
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
  if (Result = rsReady) and (FCloudCount > 0) then
  begin
    LPackID := '';
    LCloudTotal := 0;
    LCloudLinkTotal := 0;
    LActualMaxCloudBytes := 0;
    Result := LoadPage(FCloudIdRootID, FCloudIdRootSize, CCloudIdRootMagic,
      LIndexPage, LError);
    if Result = rsReady then
    begin
      LPages := LIndexPage.IdPages;
      for LPage in LPages do
      begin
        Result := LoadPage(LPage.Reference.ObjectID, LPage.Reference.Size,
          CCloudIdLeafMagic, LIndexPage, LError);
        if Result <> rsReady then
        begin
          Break;
        end;
        LEntries := LIndexPage.IdEntries;
        if (Length(LEntries) = 0) or
            (LEntries[0].Id <> LPage.FirstID) or
            (LEntries[High(LEntries)].Id <> LPage.LastID) then
        begin
          LError := 'Argo cloud ID root range disagrees with its leaf';
          SetError(LError);
          Result := rsDamaged;
          Break;
        end;
        for LEntry in LEntries do
        begin
          if LPackID <> LEntry.Artifact.ObjectID then
          begin
            Result := ReadVerifiedObject(aokCloudPack,
              LEntry.Artifact.ObjectID, LEntry.Artifact.Size, LPack, LError);
            if Result <> rsReady then
            begin
              Break;
            end;
            LPackID := LEntry.Artifact.ObjectID;
          end;
          if Length(LPack) <> LEntry.Artifact.Size then
          begin
            RemoveCachedObject(aokCloudPack, LEntry.Artifact.ObjectID);
            Result := rsDamaged;
            LError := 'Argo cloud pack has inconsistent size references';
            SetError(LError);
            Break;
          end;
          LBytes := Copy(LPack, Integer(LEntry.Offset),
            Integer(LEntry.Length));
          if not DecodeCloud(LBytes, LCloud, LError) then
          begin
            RemoveCachedObject(aokCloudPack, LEntry.Artifact.ObjectID);
            SetError(LError);
            Result := rsDamaged;
            if Pos('Unsupported Argo ', LError) = 1 then
            begin
              Result := rsIncompatible;
            end;
            Break;
          end;
          if (LCloud.Id <> LEntry.Id) or
              (LCloud.Id <> LCloudTotal + 1) then
          begin
            RemoveCachedObject(aokCloudPack, LEntry.Artifact.ObjectID);
            LError := 'Argo cloud ID does not match its sequential index';
            SetError(LError);
            Result := rsDamaged;
            Break;
          end;
          FLock.Acquire;
          try
            Inc(FStats.DecodedClouds);
          finally
            FLock.Release;
          end;
          if LCloudTotal = Cardinal(Length(LValidatedClouds)) then
          begin
            SetLength(LValidatedClouds, 2 * Length(LValidatedClouds) + 64);
          end;
          LValidatedClouds[LCloudTotal] := LCloud;
          Inc(LCloudTotal);
          Inc(LCloudLinkTotal, Length(LCloud.Links));
          if Cardinal(Length(LCloud.Sequence)) > LActualMaxCloudBytes then
          begin
            LActualMaxCloudBytes := Length(LCloud.Sequence);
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
      SetLength(LValidatedClouds, LCloudTotal);
      if (LCloudTotal <> FCloudCount) or
          (LCloudLinkTotal <> FCloudLinkCount) or
          (LActualMaxCloudBytes <> FMaxCloudBytes) then
      begin
        LError := 'Argo manifest cloud summary does not match its artifacts';
        SetError(LError);
        Result := rsDamaged;
      end;
    end;
    if Result = rsReady then
    begin
      for LCloud in LValidatedClouds do
      begin
        for LCloudMember in LCloud.Members do
        begin
          if (not FindIslandIndex(LValidatedIslands, LCloudMember.IslandId,
              LIslandIndex)) or
              (not IslandHasSpan(LValidatedIslands[LIslandIndex],
              LCloudMember.Span)) then
          begin
            LError := 'Argo cloud member disagrees with its island artifact';
            SetError(LError);
            Result := rsDamaged;
            Break;
          end;
        end;
        if Result <> rsReady then
        begin
          Break;
        end;
        if not ValidateCloudCross(LCloud, LValidatedIslands, FCloudCount,
            FRevTotalStop, FRevTotalCont, LError) then
        begin
          SetError(LError);
          Result := rsDamaged;
          Break;
        end;
      end;
    end;
    if Result = rsReady then
    begin
      LExpectedSpanClouds := BuildSpanCloudEntries(LValidatedClouds);
      Result := LoadPage(FSpanCloudRootID, FSpanCloudRootSize,
        CSpanCloudRootMagic, LIndexPage, LError);
    end;
    if Result = rsReady then
    begin
      LSpanPages := LIndexPage.SpanPages;
      LExpectedIndex := 0;
      for LSpanPage in LSpanPages do
      begin
        Result := LoadPage(LSpanPage.Reference.ObjectID,
          LSpanPage.Reference.Size, CSpanCloudLeafMagic, LIndexPage, LError);
        if Result <> rsReady then
        begin
          Break;
        end;
        LSpanCloudEntries := LIndexPage.SpanCloudEntries;
        if (Length(LSpanCloudEntries) = 0) or
            (CompareRaw(LSpanCloudEntries[0].Span,
            LSpanPage.FirstSpan) <> 0) or
            (CompareRaw(LSpanCloudEntries[High(LSpanCloudEntries)].Span,
            LSpanPage.LastSpan) <> 0) then
        begin
          LError := 'Argo span cloud root range disagrees with its leaf';
          SetError(LError);
          Result := rsDamaged;
          Break;
        end;
        for LSpanCloudIndex := 0 to High(LSpanCloudEntries) do
        begin
          if (LExpectedIndex >= Length(LExpectedSpanClouds)) or
              (CompareRaw(LSpanCloudEntries[LSpanCloudIndex].Span,
              LExpectedSpanClouds[LExpectedIndex].Span) <> 0) or
              (Length(LSpanCloudEntries[LSpanCloudIndex].CloudIDs) <>
              Length(LExpectedSpanClouds[LExpectedIndex].CloudIDs)) then
          begin
            LError := 'Argo span cloud page disagrees with cloud artifacts';
            SetError(LError);
            Result := rsDamaged;
            Break;
          end;
          for LCloudIdIndex := 0 to
              High(LSpanCloudEntries[LSpanCloudIndex].CloudIDs) do
          begin
            if LSpanCloudEntries[LSpanCloudIndex].CloudIDs[LCloudIdIndex] <>
                LExpectedSpanClouds[LExpectedIndex].CloudIDs[LCloudIdIndex] then
            begin
              LError := 'Argo span cloud IDs disagree with cloud artifacts';
              SetError(LError);
              Result := rsDamaged;
              Break;
            end;
          end;
          if Result <> rsReady then
          begin
            Break;
          end;
          Inc(LExpectedIndex);
        end;
        if Result <> rsReady then
        begin
          Break;
        end;
      end;
      if (Result = rsReady) and
          (LExpectedIndex <> Length(LExpectedSpanClouds)) then
      begin
        LError := 'Argo span cloud index is incomplete';
        SetError(LError);
        Result := rsDamaged;
      end;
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
    FDecodedClouds := nil;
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

function TArgoStore.FormatVersion: Cardinal;
begin
  Result := FFormatVersion;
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
        if LReader.FCloudCount > 0 then
        begin
          AddObjectMark(LMarks, LReader.FCloudIdRootID);
          AddObjectMark(LMarks, LReader.FSpanCloudRootID);
          LStatus := LReader.ReadVerifiedObject(aokIndexPage,
            LReader.FCloudIdRootID, LReader.FCloudIdRootSize, LBytes,
            LPinError);
          if (LStatus <> rsReady) or
              (not DecodeCloudIdRoot(LBytes, LPages, AError)) then
          begin
            raise EReadError.Create(
              'Could not inspect retained Argo cloud ID index');
          end;
          for LPage in LPages do
          begin
            AddObjectMark(LMarks, LPage.Reference.ObjectID);
            LStatus := LReader.ReadVerifiedObject(aokIndexPage,
              LPage.Reference.ObjectID, LPage.Reference.Size, LBytes,
              LPinError);
            if (LStatus <> rsReady) or
                (not DecodeCloudIdLeaf(LBytes, LEntries, AError)) then
            begin
              raise EReadError.Create(
                'Could not inspect retained Argo cloud ID page');
            end;
            for LEntry in LEntries do
            begin
              AddObjectMark(LMarks, LEntry.Artifact.ObjectID);
            end;
          end;
          LStatus := LReader.ReadVerifiedObject(aokIndexPage,
            LReader.FSpanCloudRootID, LReader.FSpanCloudRootSize, LBytes,
            LPinError);
          if (LStatus <> rsReady) or
              (not DecodeSpanCloudRoot(LBytes, LSpanPages, AError)) then
          begin
            raise EReadError.Create(
              'Could not inspect retained Argo span cloud index');
          end;
          for LSpanPage in LSpanPages do
          begin
            AddObjectMark(LMarks, LSpanPage.Reference.ObjectID);
          end;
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
