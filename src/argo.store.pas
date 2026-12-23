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
  muse.model;

const
  ArgoFormatVersion = 1;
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

  TArgoReadStats = record
    ManifestReads: QWord;
    PageReads: QWord;
    ArtifactReads: QWord;
    BytesRead: QWord;
    DecodedIslands: QWord;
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
    class function CollectUnreferencedArtifacts(const ARoot: String;
      const ARetainedRevisionIDs: array of String; out ARemoved: Integer;
      out AError: String): Boolean; static;
  end;

  TArgoStore = class(TMuseReader)
  private
    type
      TCacheEntry = record
        Kind: TArgoObjectKind;
        ObjectID: String;
        Data: TBytes;
        LastUse: QWord;
      end;
  private
    FCache: array of TCacheEntry;
    FCacheCapacity: Integer;
    FClock: QWord;
    FError: String;
    FIdRootID: String;
    FIdRootSize: Int64;
    FIslandCount: Cardinal;
    FLinkCount: QWord;
    FMaxSpan: Integer;
    FModelID: String;
    FOpenStatus: TReadStatus;
    FRevisionID: String;
    FSpanRootID: String;
    FSpanRootSize: Int64;
    FStats: TArgoReadStats;
    FTransport: IArgoArtifactTransport;
    function LoadManifest: TReadStatus;
    function ReadVerifiedObject(const AKind: TArgoObjectKind;
      const AObjectID: String; const AExpectedSize: Int64;
      out AData: TBytes): TReadStatus;
  public
    constructor Create(const ARoot, ARevisionID: String;
      const ACacheCapacity: Integer = 16); overload;
    constructor Create(const ARevisionID: String;
      const ATransport: IArgoArtifactTransport;
      const ACacheCapacity: Integer = 16); overload;
    function ModelId: String; override;
    function Revision: String; override;
    function MaxSpan: Integer; override;
    function FindSpan(const ASpan: RawByteString;
      out AId: Cardinal): TReadStatus; override;
    function ReadIsland(const AId: Cardinal;
      out AIsland: TMuseIsland): TReadStatus; override;
    function FullValidation(out AError: String): TReadStatus;
    procedure ClearCache;
    procedure ResetStats;
    function Stats: TArgoReadStats;
    function LastError: String;
    function OpenStatus: TReadStatus;
    function IslandCount: Cardinal;
    function LinkCount: QWord;
  end;

implementation

uses
  argo.hash;

const
  ManifestMagic: RawByteString = 'ARGOMAN1';
  IdRootMagic: RawByteString = 'ARGOIDR1';
  IdLeafMagic: RawByteString = 'ARGOIDL1';
  SpanRootMagic: RawByteString = 'ARGOSPR1';
  SpanLeafMagic: RawByteString = 'ARGOSPL1';
  IslandMagic: RawByteString = 'ARGOISL1';
  MaximumObjectBytes = 64 * 1024 * 1024;
  MaximumStringBytes = 16 * 1024 * 1024;

type
  TObjectRef = record
    ObjectID: String;
    Size: Int64;
  end;
  TIdEntry = record
    Id: Cardinal;
    Artifact: TObjectRef;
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

  TLocalTransport = class(TInterfacedObject, IArgoArtifactTransport)
  private
    FRoot: String;
  public
    constructor Create(const ARoot: String);
    function ReadObjectRange(const ARevisionID, AObjectID: String;
      const AKind: TArgoObjectKind; const AOffset: Int64;
      const ACount: Integer; const AExpectedSize: Int64;
      const AExpectedDigest: String; out ABytes: TBytes;
      out ATotalSize: Int64; out AError: String): TReadStatus;
  end;

function IsSafeID(const AValue: String): Boolean;
var
  LCharacter: Char;
begin
  if (AValue = '') or (AValue = '.') or (AValue = '..') or
      (Length(AValue) > 200) or (AValue[Length(AValue)] = '.') then
  begin
    Exit(False);
  end;
  for LCharacter in AValue do
  begin
    if not (LCharacter in ['A'..'Z', 'a'..'z', '0'..'9', '.', '_', '-']) then
    begin
      Exit(False);
    end;
  end;
  Result := True;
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
  Result := IncludeTrailingPathDelimiter(ALeft) + ARight;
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
  if Length(AValue) > MaximumStringBytes then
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

function GetRaw(const AStream: TStream): RawByteString;
var
  LLength: Cardinal;
begin
  LLength := GetU32(AStream);
  if LLength > MaximumStringBytes then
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
  if (not IsDigest(Result.ObjectID)) or (Result.Size > MaximumObjectBytes) then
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

function EncodeIsland(const AIsland: TMuseIsland): TBytes;
var
  LIndex: Integer;
  LStream: TMemoryStream;
begin
  LStream := TMemoryStream.Create;
  try
    PutMagic(LStream, IslandMagic);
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
  LStream: TMemoryStream;
begin
  AIsland := Default(TMuseIsland);
  AError := '';
  LStream := FromBytes(ABytes);
  try
    try
      GetMagic(LStream, IslandMagic);
      if GetU32(LStream) <> ArgoFormatVersion then
      begin
        raise EReadError.Create('Unsupported Argo island version');
      end;
      AIsland.Id := GetU32(LStream);
      SetLength(AIsland.Spans, GetU32(LStream));
      for LIndex := 0 to High(AIsland.Spans) do
      begin
        AIsland.Spans[LIndex] := GetRaw(LStream);
      end;
      SetLength(AIsland.Links, GetU32(LStream));
      for LIndex := 0 to High(AIsland.Links) do
      begin
        AIsland.Links[LIndex].Target := GetU32(LStream);
        AIsland.Links[LIndex].Cue := GetRaw(LStream);
        AIsland.Links[LIndex].Given := GetRaw(LStream);
        AIsland.Links[LIndex].Value := GetRaw(LStream);
        AIsland.Links[LIndex].Support := Int64(GetU64(LStream));
        AIsland.Links[LIndex].Conflict := Int64(GetU64(LStream));
        AIsland.Links[LIndex].Stops := Int64(GetU64(LStream));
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
    PutMagic(LStream, IdLeafMagic);
    PutU32(LStream, ArgoFormatVersion);
    PutU32(LStream, ACount);
    for LIndex := AStart to AStart + ACount - 1 do
    begin
      PutU32(LStream, AEntries[LIndex].Id);
      PutRef(LStream, AEntries[LIndex].Artifact);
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
      GetMagic(LStream, IdLeafMagic);
      if GetU32(LStream) <> ArgoFormatVersion then
      begin
        raise EReadError.Create('Unsupported Argo ID page version');
      end;
      SetLength(AEntries, GetU32(LStream));
      if Length(AEntries) > ArgoIndexPageEntries then
      begin
        raise EReadError.Create('Argo ID page exceeds its bound');
      end;
      for LIndex := 0 to High(AEntries) do
      begin
        AEntries[LIndex].Id := GetU32(LStream);
        AEntries[LIndex].Artifact := GetRef(LStream);
        if (AEntries[LIndex].Id = 0) or ((LIndex > 0) and
            (AEntries[LIndex - 1].Id >= AEntries[LIndex].Id)) then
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
    PutMagic(LStream, IdRootMagic);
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
      GetMagic(LStream, IdRootMagic);
      if GetU32(LStream) <> ArgoFormatVersion then
      begin
        raise EReadError.Create('Unsupported Argo ID root version');
      end;
      SetLength(APages, GetU32(LStream));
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
    PutMagic(LStream, SpanLeafMagic);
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
      GetMagic(LStream, SpanLeafMagic);
      if GetU32(LStream) <> ArgoFormatVersion then
      begin
        raise EReadError.Create('Unsupported Argo span page version');
      end;
      SetLength(AEntries, GetU32(LStream));
      if Length(AEntries) > ArgoIndexPageEntries then
      begin
        raise EReadError.Create('Argo span page exceeds its bound');
      end;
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
    PutMagic(LStream, SpanRootMagic);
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
      GetMagic(LStream, SpanRootMagic);
      if GetU32(LStream) <> ArgoFormatVersion then
      begin
        raise EReadError.Create('Unsupported Argo span root version');
      end;
      SetLength(APages, GetU32(LStream));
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

function EncodeManifest(const AModel, ARevision: String;
  const AIslandCount: Cardinal; const ALinkCount: QWord;
  const AMaxSpan: Cardinal; const AIdRoot, ASpanRoot: TObjectRef): TBytes;
var
  LStream: TMemoryStream;
begin
  LStream := TMemoryStream.Create;
  try
    PutMagic(LStream, ManifestMagic);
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

procedure SortIslands(var AValues: TMuseIslands);
var
  LIndex: Integer;
  LInsert: Integer;
  LValue: TMuseIsland;
begin
  for LIndex := 1 to High(AValues) do
  begin
    LValue := AValues[LIndex];
    LInsert := LIndex;
    while (LInsert > 0) and (AValues[LInsert - 1].Id > LValue.Id) do
    begin
      AValues[LInsert] := AValues[LInsert - 1];
      Dec(LInsert);
    end;
    AValues[LInsert] := LValue;
  end;
end;

procedure SortSpans(var AValues: TSpanEntries);
var
  LIndex: Integer;
  LInsert: Integer;
  LValue: TSpanEntry;
begin
  for LIndex := 1 to High(AValues) do
  begin
    LValue := AValues[LIndex];
    LInsert := LIndex;
    while (LInsert > 0) and
        (CompareRaw(AValues[LInsert - 1].Span, LValue.Span) > 0) do
    begin
      AValues[LInsert] := AValues[LInsert - 1];
      Dec(LInsert);
    end;
    AValues[LInsert] := LValue;
  end;
end;

function HasIsland(const AValues: TMuseIslands; const AID: Cardinal): Boolean;
var
  LIsland: TMuseIsland;
begin
  for LIsland in AValues do
  begin
    if LIsland.Id = AID then
    begin
      Exit(True);
    end;
  end;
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
begin
  Result := False;
  AError := '';
  if Length(ABytes) > MaximumObjectBytes then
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
    LTemporary := LPath + '.tmp-' + IntToHex(GetTickCount64, 16);
    LFile := TFileStream.Create(LTemporary, fmCreate);
    try
      if Length(ABytes) > 0 then
      begin
        LFile.WriteBuffer(ABytes[0], Length(ABytes));
      end;
    finally
      LFile.Free;
    end;
    if not RenameFile(LTemporary, LPath) then
    begin
      if FileExists(LPath) then
      begin
        DeleteFile(LTemporary);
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
  LIslands: TMuseIslands;
  LLink: TIslandLink;
  LLinkCount: QWord;
  LManifest: TBytes;
  LManifestStream: TFileStream;
  LMaxSpan: Cardinal;
  LPage: Integer;
  LRoot: TObjectRef;
  LSpan: RawByteString;
  LSpanEntries: TSpanEntries;
  LSpanExpected: QWord;
  LSpanIndex: Integer;
  LSpanPage: TSpanPage;
  LSpanPages: TSpanPages;
  LSpanTotal: QWord;
  LSpanEntries: TSpanEntries;
  LSpanIndex: Integer;
  LSpanPages: TSpanPages;
  LSpanRoot: TObjectRef;
  LTarget: String;
  LTemporary: String;
begin
  Result := False;
  AError := '';
  try
    if (not IsSafeID(AModelID)) or (not IsSafeID(ARevisionID)) then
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
    SetLength(LIdEntries, Length(LIslands));
    LSpanIndex := 0;
    LLinkCount := 0;
    LMaxSpan := 0;
    for LIndex := 0 to High(LIslands) do
    begin
      LIsland := LIslands[LIndex];
      if (LIsland.Id = 0) or ((LIndex > 0) and
          (LIslands[LIndex - 1].Id = LIsland.Id)) then
        raise EArgumentException.Create('Island IDs must be unique and positive');
      Inc(LSpanIndex, Length(LIsland.Spans));
      Inc(LLinkCount, Length(LIsland.Links));
      for LSpan in LIsland.Spans do
      begin
        if Cardinal(Length(LSpan)) > LMaxSpan then
        begin
          LMaxSpan := Length(LSpan);
        end;
      end;
      for LLink in LIsland.Links do
      begin
        if not HasIsland(LIslands, LLink.Target) then
        begin
          raise EArgumentException.Create('Island link target is missing');
        end;
      end;
      LBytes := EncodeIsland(LIsland);
      if not WriteObject(ARoot, LBytes, LIdEntries[LIndex].Artifact, AError) then
      begin
        Exit;
      end;
      LIdEntries[LIndex].Id := LIsland.Id;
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
      if CompareRaw(LSpanEntries[LIndex - 1].Span, LSpanEntries[LIndex].Span) = 0 then
      begin
        raise EArgumentException.Create('A span may belong to only one island');
      end;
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

    SetLength(LSpanPages, (Length(LSpanEntries) + ArgoIndexPageEntries - 1) div ArgoIndexPageEntries);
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
    LTemporary := LTarget + '.tmp-' + IntToHex(GetTickCount64, 16);
    LManifestStream := TFileStream.Create(LTemporary, fmCreate);
    try
      if Length(LManifest) > 0 then
      begin
        LManifestStream.WriteBuffer(LManifest[0], Length(LManifest));
      end;
    finally
      LManifestStream.Free;
    end;
    if not RenameFile(LTemporary, LTarget) then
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
end;

class function TArgoWriter.RevisionExists(const ARoot,
  ARevisionID: String): Boolean;
begin
  Result := IsSafeID(ARevisionID) and FileExists(ManifestFile(ARoot, ARevisionID));
end;

class function TArgoWriter.RemoveRevision(const ARoot,
  ARevisionID: String; out AError: String): Boolean;
var
  LPath: String;
begin
  AError := '';
  if not IsSafeID(ARevisionID) then
  begin
    AError := 'Invalid Argo revision ID';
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
end;

constructor TLocalTransport.Create(const ARoot: String);
begin
  inherited Create;
  FRoot := ExpandFileName(ARoot);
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
  if not IsSafeID(ARevisionID) then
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
      if LReadCount > MaximumObjectBytes then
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
      AError := LException.Message;
      Exit(rsUnavailable);
    end;
  end;
  if (AExpectedDigest <> '') and (AOffset = 0) and
      (Length(ABytes) = ATotalSize) and
      (ArgoSha256(ABytes) <> AExpectedDigest) then
  begin
    ABytes := nil;
    AError := 'Argo object digest does not match its reference';
    Exit(rsDamaged);
  end;
  Result := rsReady;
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
    FOpenStatus := LoadManifest;
  end;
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
  if (LTotal <> Length(LBytes)) or (Length(LBytes) > MaximumObjectBytes) then
  begin
    FError := 'Invalid Argo manifest length';
    Exit(rsDamaged);
  end;
  LStream := FromBytes(LBytes);
  try
    try
      GetMagic(LStream, ManifestMagic);
      if GetU32(LStream) <> ArgoFormatVersion then
      begin
        FError := 'Unsupported Argo manifest version';
        Exit(rsIncompatible);
      end;
      FModelID := GetString(LStream);
      if GetString(LStream) <> FRevisionID then
      begin
        raise EReadError.Create('Argo revision does not match its manifest');
      end;
      FIslandCount := GetU32(LStream);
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

function TArgoStore.ReadVerifiedObject(const AKind: TArgoObjectKind;
  const AObjectID: String; const AExpectedSize: Int64;
  out AData: TBytes): TReadStatus;
var
  LError: String;
  LIndex: Integer;
  LOldest: Integer;
  LStarted: QWord;
  LTotal: Int64;
begin
  AData := nil;
  Inc(FClock);
  for LIndex := 0 to High(FCache) do
  begin
    if (FCache[LIndex].Kind = AKind) and
        (FCache[LIndex].ObjectID = AObjectID) then
    begin
      FCache[LIndex].LastUse := FClock;
      AData := Copy(FCache[LIndex].Data);
      Inc(FStats.CacheHits);
      Exit(rsReady);
    end;
  end;
  LStarted := GetTickCount64;
  Result := FTransport.ReadObjectRange(FRevisionID, AObjectID, AKind,
    0, -1, AExpectedSize, AObjectID, AData, LTotal, LError);
  Inc(FStats.ElapsedMilliseconds, GetTickCount64 - LStarted);
  if Result <> rsReady then
  begin
    FError := LError;
    AData := nil;
    Exit;
  end;
  if (LTotal <> Length(AData)) or (ArgoSha256(AData) <> AObjectID) then
  begin
    FError := 'Argo transport returned unverified content';
    AData := nil;
    Exit(rsDamaged);
  end;
  Inc(FStats.BytesRead, Length(AData));
  if AKind = aokIndexPage then
  begin
    Inc(FStats.PageReads);
  end
  else if AKind = aokIsland then
  begin
    Inc(FStats.ArtifactReads);
  end;
  if FCacheCapacity = 0 then
  begin
    Exit(rsReady);
  end;
  if Length(FCache) < FCacheCapacity then
  begin
    LIndex := Length(FCache);
    SetLength(FCache, LIndex + 1);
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
    LIndex := LOldest;
    Inc(FStats.Evictions);
  end;
  FCache[LIndex].Kind := AKind;
  FCache[LIndex].ObjectID := AObjectID;
  FCache[LIndex].Data := Copy(AData);
  FCache[LIndex].LastUse := FClock;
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
  LBytes: TBytes;
  LEntries: TSpanEntries;
  LEntry: TSpanEntry;
  LPage: TSpanPage;
  LPages: TSpanPages;
begin
  AId := 0;
  if FOpenStatus <> rsReady then
  begin
    Exit(FOpenStatus);
  end;
  Result := ReadVerifiedObject(aokIndexPage, FSpanRootID, FSpanRootSize, LBytes);
  if Result <> rsReady then
  begin
    Exit;
  end;
  if not DecodeSpanRoot(LBytes, LPages, FError) then
  begin
    Exit(rsDamaged);
  end;
  for LPage in LPages do
  begin
    if (CompareRaw(ASpan, LPage.FirstSpan) >= 0) and
        (CompareRaw(ASpan, LPage.LastSpan) <= 0) then
    begin
      Result := ReadVerifiedObject(aokIndexPage, LPage.Reference.ObjectID,
        LPage.Reference.Size, LBytes);
      if Result <> rsReady then
      begin
        Exit;
      end;
      if not DecodeSpanLeaf(LBytes, LEntries, FError) then
      begin
        Exit(rsDamaged);
      end;
      for LEntry in LEntries do
      begin
        if LEntry.Span = ASpan then
        begin
          AId := LEntry.IslandID;
          Exit(rsReady);
        end;
      end;
      Exit(rsMissing);
    end;
  end;
  Result := rsMissing;
end;

function TArgoStore.ReadIsland(const AId: Cardinal;
  out AIsland: TMuseIsland): TReadStatus;
var
  LBytes: TBytes;
  LEntries: TIdEntries;
  LEntry: TIdEntry;
  LPage: TIdPage;
  LPages: TIdPages;
begin
  AIsland := Default(TMuseIsland);
  if FOpenStatus <> rsReady then
  begin
    Exit(FOpenStatus);
  end;
  if AId = 0 then
  begin
    Exit(rsMissing);
  end;
  Result := ReadVerifiedObject(aokIndexPage, FIdRootID, FIdRootSize, LBytes);
  if Result <> rsReady then
  begin
    Exit;
  end;
  if not DecodeIdRoot(LBytes, LPages, FError) then
  begin
    Exit(rsDamaged);
  end;
  for LPage in LPages do
  begin
    if (AId >= LPage.FirstID) and (AId <= LPage.LastID) then
    begin
      Result := ReadVerifiedObject(aokIndexPage, LPage.Reference.ObjectID,
        LPage.Reference.Size, LBytes);
      if Result <> rsReady then
      begin
        Exit;
      end;
      if not DecodeIdLeaf(LBytes, LEntries, FError) then
      begin
        Exit(rsDamaged);
      end;
      for LEntry in LEntries do
      begin
        if LEntry.Id = AId then
        begin
          Result := ReadVerifiedObject(aokIsland, LEntry.Artifact.ObjectID,
            LEntry.Artifact.Size, LBytes);
          if Result <> rsReady then
          begin
            Exit;
          end;
          if not DecodeIsland(LBytes, AIsland, FError) then
          begin
            Exit(rsDamaged);
          end;
          if AIsland.Id <> AId then
          begin
            AIsland := Default(TMuseIsland);
            FError := 'Argo island ID does not match its index';
            Exit(rsDamaged);
          end;
          Inc(FStats.DecodedIslands);
          Exit(rsReady);
        end;
      end;
      Exit(rsMissing);
    end;
  end;
  Result := rsMissing;
end;

function TArgoStore.FullValidation(out AError: String): TReadStatus;
var
  LBytes: TBytes;
  LEntries: TIdEntries;
  LEntry: TIdEntry;
  LFound: Cardinal;
  LIsland: TMuseIsland;
  LIslandTotal: Cardinal;
  LLink: TIslandLink;
  LLinkTotal: QWord;
  LPage: TIdPage;
  LPages: TIdPages;
  LSpan: RawByteString;
  LTargetIsland: TMuseIsland;
begin
  AError := '';
  if FOpenStatus <> rsReady then
  begin
    AError := FError;
    Exit(FOpenStatus);
  end;
  Result := ReadVerifiedObject(aokIndexPage, FIdRootID, FIdRootSize, LBytes);
  if Result <> rsReady then
  begin
    AError := FError;
    Exit;
  end;
  if not DecodeIdRoot(LBytes, LPages, FError) then
  begin
    AError := FError;
    Exit(rsDamaged);
  end;
  LIslandTotal := 0;
  LLinkTotal := 0;
  LSpanExpected := 0;
  for LPage in LPages do
  begin
    Result := ReadVerifiedObject(aokIndexPage, LPage.Reference.ObjectID,
      LPage.Reference.Size, LBytes);
    if Result <> rsReady then
    begin
      Break;
    end;
    if not DecodeIdLeaf(LBytes, LEntries, FError) then
    begin
      Result := rsDamaged;
      Break;
    end;
    for LEntry in LEntries do
    begin
      Result := ReadIsland(LEntry.Id, LIsland);
      if Result <> rsReady then
      begin
        Break;
      end;
      Inc(LIslandTotal);
      Inc(LLinkTotal, Length(LIsland.Links));
      Inc(LSpanExpected, Length(LIsland.Spans));
      for LSpan in LIsland.Spans do
      begin
        Result := FindSpan(LSpan, LFound);
        if (Result <> rsReady) or (LFound <> LIsland.Id) then
        begin
          if Result = rsReady then
          begin
            FError := 'Argo span points to the wrong island';
            Result := rsDamaged;
          end;
          Break;
        end;
      end;
      if Result <> rsReady then
      begin
        Break;
      end;
      for LLink in LIsland.Links do
      begin
        Result := ReadIsland(LLink.Target, LTargetIsland);
        if Result <> rsReady then
        begin
          Break;
        end;
      end;
      if Result <> rsReady then
      begin
        Break;
      end;
    end;
    if Result <> rsReady then
    begin
      Break;
    end;
  end;
  if Result = rsReady then
  begin
    Result := ReadVerifiedObject(aokIndexPage, FSpanRootID,
      FSpanRootSize, LBytes);
  end;
  if Result = rsReady then
  begin
    if not DecodeSpanRoot(LBytes, LSpanPages, FError) then
    begin
      Result := rsDamaged;
    end;
  end;
  LSpanTotal := 0;
  if Result = rsReady then
  begin
    for LSpanPage in LSpanPages do
    begin
      Result := ReadVerifiedObject(aokIndexPage,
        LSpanPage.Reference.ObjectID, LSpanPage.Reference.Size, LBytes);
      if Result <> rsReady then
      begin
        Break;
      end;
      if not DecodeSpanLeaf(LBytes, LSpanEntries, FError) then
      begin
        Result := rsDamaged;
        Break;
      end;
      Inc(LSpanTotal, Length(LSpanEntries));
      for LSpanIndex := 0 to High(LSpanEntries) do
      begin
        Result := ReadIsland(LSpanEntries[LSpanIndex].IslandID, LTargetIsland);
        if (Result <> rsReady) or
            (not IslandHasSpan(LTargetIsland,
            LSpanEntries[LSpanIndex].Span)) then
        begin
          if Result = rsReady then
          begin
            FError := 'Argo span page disagrees with its island artifact';
            Result := rsDamaged;
          end;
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
        (LSpanTotal <> LSpanExpected) then
    begin
      FError := 'Argo manifest summary does not match its artifacts';
      Result := rsDamaged;
    end;
  end;
  AError := FError;
end;

procedure TArgoStore.ClearCache;
begin
  FCache := nil;
end;

procedure TArgoStore.ResetStats;
begin
  FStats := Default(TArgoReadStats);
end;

function TArgoStore.Stats: TArgoReadStats;
begin
  Result := FStats;
end;

function TArgoStore.LastError: String;
begin
  Result := FError;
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

function Marked(const AValues: array of String; const AValue: String): Boolean;
var
  LItem: String;
begin
  for LItem in AValues do
  begin
    if LItem = AValue then
    begin
      Exit(True);
    end;
  end;
  Result := False;
end;

type
  TStringArray = array of String;

procedure AddObjectMark(var AValues: TStringArray; const AValue: String);
begin
  if Marked(AValues, AValue) then
  begin
    Exit;
  end;
  SetLength(AValues, Length(AValues) + 1);
  AValues[High(AValues)] := AValue;
end;

class function TArgoWriter.CollectUnreferencedArtifacts(const ARoot: String;
  const ARetainedRevisionIDs: array of String; out ARemoved: Integer;
  out AError: String): Boolean;
var
  LBytes: TBytes;
  LEntries: TIdEntries;
  LEntry: TIdEntry;
  LIndex: Integer;
  LMarks: TStringArray;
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
  try
    for LIndex := 0 to High(ARetainedRevisionIDs) do
    begin
      LReader := TArgoStore.Create(ARoot, ARetainedRevisionIDs[LIndex], 0);
      try
        if LReader.OpenStatus <> rsReady then
        begin
          raise EReadError.Create('Could not open retained Argo revision: ' +
            LReader.LastError);
        end;
        AddObjectMark(LMarks, LReader.FIdRootID);
        AddObjectMark(LMarks, LReader.FSpanRootID);
        LStatus := LReader.ReadVerifiedObject(aokIndexPage, LReader.FIdRootID,
          LReader.FIdRootSize, LBytes);
        if (LStatus <> rsReady) or
            (not DecodeIdRoot(LBytes, LPages, AError)) then
        begin
          raise EReadError.Create('Could not inspect retained Argo ID index');
        end;
        for LPage in LPages do
        begin
          AddObjectMark(LMarks, LPage.Reference.ObjectID);
          LStatus := LReader.ReadVerifiedObject(aokIndexPage,
            LPage.Reference.ObjectID, LPage.Reference.Size, LBytes);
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
          LReader.FSpanRootSize, LBytes);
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
end;

end.
