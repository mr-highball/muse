(*
Copyright (c) 2026 mr-highball
SPDX-License-Identifier: LicenseRef-Muse-NC-1.0
Muse - noncommercial research and use with attribution.
Commercial use requires written permission. See LICENSE and NOTICE.md.
*)
unit argo.remote.files;

{$mode delphi}
{$H+}

interface

uses
  Classes,
  SysUtils,
  muse.model,
  argo.remote.server;

type
  TArgoFilePeerSource = class(TInterfacedObject, IArgoPeerSource,
    IArgoPeerReloadable, IArgoPeerReloadStatus, IArgoPeerRevisionPins,
    IArgoPeerIdempotentPins)
  private
    FRoot: String;
    FAllowlistPath: String;
    FEntries: TStringList;
    { Lock hierarchy: FControlLock -> storage.lease -> FEntriesLock.
      FEntriesLock is held only for in-memory pointer lookups/swaps so
      artifact reads never block behind storage lease waits. }
    FControlLock: TRTLCriticalSection;
    FEntriesLock: TRTLCriticalSection;
    function EntryKey(const ARevisionID, AObjectID, AKind: String): String;
    function ResolvePath(const ARelativePath: String): String;
    function LoadEntries(out AEntries: TStringList; out AError: String): Boolean;
    function ContainsRevision(const AEntries: TStringList;
      const ARevisionID: String): Boolean;
  public
    constructor Create(const ARoot, AAllowlistPath: String);
    destructor Destroy; override;
    function ReadAuthorizedObject(const ARevisionID, AObjectID,
      AKind: String; out ABytes: TBytes; out ADigest, AError: String): Boolean;
    function Reload(out AError: String): Boolean;
    function ReloadWithStatus(out AError: String): TArgoReloadStatus;
    function AcquireRevisionPin(const ARevisionID: String;
      out APinToken, AError: String): TReadStatus;
    function AcquireRevisionPinForOperation(const ARevisionID,
      AOwnerDigest, AOperationID: String;
      out APinToken, AError: String): TReadStatus;
    function ReleaseRevisionPin(const APinToken: String;
      out AError: String): Boolean;
  end;

implementation

uses
  argo.hash,
  argo.identifiers,
  argo.remote,
  muse.lifecycle.lock,
  argo.store;

function IsObjectKind(const AValue: String): Boolean;
begin
  Result := (AValue = 'manifest') or (AValue = 'index') or
    (AValue = 'island') or (AValue = 'cloud');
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

function TArgoFilePeerSource.EntryKey(const ARevisionID, AObjectID,
  AKind: String): String;
begin
  Result := ARevisionID + '|' + AKind + '|' + AObjectID;
end;

function TArgoFilePeerSource.ResolvePath(const ARelativePath: String): String;
var
  LRootPrefix: String;
begin
  if (ARelativePath = '') or (ExtractFileDrive(ARelativePath) <> '') or
      (ARelativePath[1] in ['/', #92]) or (Pos('..', ARelativePath) > 0) then
  begin
    raise EArgumentException.Create('Argo peer allowlist path is invalid');
  end;
  LRootPrefix := IncludeTrailingPathDelimiter(ExpandFileName(FRoot));
  Result := ExpandFileName(LRootPrefix + ARelativePath);
  if Pos(LowerCase(LRootPrefix), LowerCase(Result)) <> 1 then
  begin
    raise EArgumentException.Create('Argo peer allowlist path leaves its root');
  end;
end;

constructor TArgoFilePeerSource.Create(const ARoot, AAllowlistPath: String);
var
  LInput: TStringList;
  LFields: TStringList;
  LLine: String;
  LIndex: Integer;
  LKey: String;
  LValue: String;
  LSize: Int64;
begin
  inherited Create;
  FRoot := ExpandFileName(ARoot);
  FAllowlistPath := ExpandFileName(AAllowlistPath);
  if not DirectoryExists(NativePath(FRoot)) then
  begin
    raise EArgumentException.Create('Argo peer root does not exist');
  end;
  InitCriticalSection(FControlLock);
  InitCriticalSection(FEntriesLock);
  try
    FEntries := TStringList.Create;
    FEntries.NameValueSeparator := '=';
    FEntries.Sorted := True;
    FEntries.Duplicates := dupError;
    LInput := TStringList.Create;
    LFields := TStringList.Create;
    try
      LInput.LoadFromFile(NativePath(FAllowlistPath));
      LFields.StrictDelimiter := True;
      LFields.Delimiter := '|';
      for LIndex := 0 to LInput.Count - 1 do
      begin
        LLine := Trim(LInput[LIndex]);
        if (LLine = '') or (LLine[1] = '#') then
        begin
          Continue;
        end;
        LFields.DelimitedText := LLine;
        if LFields.Count <> 6 then
        begin
          raise EArgumentException.CreateFmt('Invalid Argo allowlist line %d',
            [LIndex + 1]);
        end;
        if not IsArgoIdentifier(LFields[0]) or
            not IsArgoIdentifier(LFields[1]) or
            not IsObjectKind(LFields[2]) then
        begin
          raise EArgumentException.CreateFmt(
            'Invalid Argo allowlist identity on line %d', [LIndex + 1]);
        end;
        LKey := EntryKey(LFields[0], LFields[1], LFields[2]);
        LValue := LFields[3] + '|' + LFields[4] + '|' +
          LowerCase(LFields[5]);
        ResolvePath(LFields[3]);
        if not TryStrToInt64(LFields[4], LSize) or (LSize < 0) or
            (LSize > ArgoRemoteMaximumObjectBytes) or
            not IsDigest(LFields[5]) then
        begin
          raise EArgumentException.CreateFmt(
            'Invalid Argo allowlist metadata on line %d', [LIndex + 1]);
        end;
        FEntries.Add(LKey + '=' + LValue);
      end;
    finally
      LFields.Free;
      LInput.Free;
    end;
  except
    FEntries.Free;
    FEntries := nil;
    DoneCriticalSection(FEntriesLock);
    DoneCriticalSection(FControlLock);
    raise;
  end;
end;

destructor TArgoFilePeerSource.Destroy;
begin
  FEntries.Free;
  DoneCriticalSection(FEntriesLock);
  DoneCriticalSection(FControlLock);
  inherited Destroy;
end;

function TArgoFilePeerSource.ReadAuthorizedObject(const ARevisionID,
  AObjectID, AKind: String; out ABytes: TBytes; out ADigest,
  AError: String): Boolean;
var
  LIndex: Integer;
  LFields: TStringList;
  LStream: TFileStream;
  LPath: String;
  LExpectedSize: Int64;
begin
  ABytes := nil;
  ADigest := '';
  AError := '';
  if not IsArgoIdentifier(ARevisionID) or
      not IsArgoIdentifier(AObjectID) then
  begin
    AError := 'not_found';
    Exit(False);
  end;
  EnterCriticalSection(FEntriesLock);
  try
    LIndex := FEntries.IndexOfName(EntryKey(ARevisionID, AObjectID, AKind));
    if LIndex >= 0 then
    begin
      LPath := FEntries.ValueFromIndex[LIndex];
    end;
  finally
    LeaveCriticalSection(FEntriesLock);
  end;
  if LIndex < 0 then
  begin
    AError := 'not_found';
    Exit(False);
  end;
  LFields := TStringList.Create;
  try
    LFields.StrictDelimiter := True;
    LFields.Delimiter := '|';
    LFields.DelimitedText := LPath;
    if LFields.Count <> 3 then
    begin
      AError := 'unavailable';
      Exit(False);
    end;
    LExpectedSize := StrToInt64Def(LFields[1], -1);
    LPath := ResolvePath(LFields[0]);
    if not FileExists(NativePath(LPath)) then
    begin
      AError := 'unavailable';
      Exit(False);
    end;
    try
      LStream := TFileStream.Create(NativePath(LPath),
        fmOpenRead or fmShareDenyWrite);
      try
      if (LStream.Size <> LExpectedSize) or
          (LStream.Size < 0) or (LStream.Size > ArgoRemoteMaximumObjectBytes) then
      begin
        AError := 'unavailable';
        Exit(False);
      end;
      SetLength(ABytes, Integer(LStream.Size));
      if Length(ABytes) > 0 then
      begin
        LStream.ReadBuffer(ABytes[0], Length(ABytes));
      end;
      finally
        LStream.Free;
      end;
    except
      on LException: Exception do
      begin
        AError := 'unavailable';
        Exit(False);
      end;
    end;
    ADigest := LFields[2];
    if ArgoSha256(ABytes) <> ADigest then
    begin
      ABytes := nil;
      ADigest := '';
      AError := 'unavailable';
      Exit(False);
    end;
    Result := True;
  finally
    LFields.Free;
  end;
end;

function TArgoFilePeerSource.ContainsRevision(const AEntries: TStringList;
  const ARevisionID: String): Boolean;
var
  LIndex: Integer;
  LPrefix: String;
begin
  LPrefix := ARevisionID + '|';
  for LIndex := 0 to AEntries.Count - 1 do
  begin
    if Pos(LPrefix, AEntries.Names[LIndex]) = 1 then
    begin
      Exit(True);
    end;
  end;
  Result := False;
end;

function TArgoFilePeerSource.LoadEntries(out AEntries: TStringList;
  out AError: String): Boolean;
var
  LSource: TArgoFilePeerSource;
begin
  AEntries := nil;
  AError := '';
  LSource := nil;
  try
    LSource := TArgoFilePeerSource.Create(FRoot, FAllowlistPath);
    AEntries := LSource.FEntries;
    LSource.FEntries := nil;
    Result := True;
  except
    on LException: Exception do
    begin
      AError := LException.Message;
      Result := False;
    end;
  end;
  LSource.Free;
end;

function TArgoFilePeerSource.Reload(out AError: String): Boolean;
begin
  Result := ReloadWithStatus(AError) = arlsReloaded;
end;

function TArgoFilePeerSource.ReloadWithStatus(
  out AError: String): TArgoReloadStatus;
var
  LIndex: Integer;
  LNewEntries: TStringList;
  LOldEntries: TStringList;
  LPinned: TArgoRevisionIDs;
  LPinGuard: IArgoPinGuard;
begin
  if not LoadEntries(LNewEntries, AError) then
  begin
    Exit(arlsInvalidAllowlist);
  end;
  LOldEntries := nil;
  EnterCriticalSection(FControlLock);
  try
    if not TArgoWriter.AcquirePinnedRevisionGuard(FRoot, LPinned,
        LPinGuard, AError) then
    begin
      LNewEntries.Free;
      Exit(arlsUnavailable);
    end;
    for LIndex := 0 to High(LPinned) do
    begin
      if not ContainsRevision(LNewEntries, LPinned[LIndex]) then
      begin
        AError := 'Reload would remove pinned revision ' + LPinned[LIndex];
        LNewEntries.Free;
        Exit(arlsPinnedConflict);
      end;
    end;
    EnterCriticalSection(FEntriesLock);
    try
      LOldEntries := FEntries;
      FEntries := LNewEntries;
    finally
      LeaveCriticalSection(FEntriesLock);
    end;
    LPinGuard := nil;
    Result := arlsReloaded;
  finally
    LeaveCriticalSection(FControlLock);
  end;
  LOldEntries.Free;
end;

function TArgoFilePeerSource.AcquireRevisionPin(const ARevisionID: String;
  out APinToken, AError: String): TReadStatus;
begin
  Result := AcquireRevisionPinForOperation(ARevisionID, '', '',
    APinToken, AError);
end;

function TArgoFilePeerSource.AcquireRevisionPinForOperation(
  const ARevisionID, AOwnerDigest, AOperationID: String;
  out APinToken, AError: String): TReadStatus;
var
  LAllowed: Boolean;
begin
  EnterCriticalSection(FControlLock);
  try
    EnterCriticalSection(FEntriesLock);
    try
      LAllowed := ContainsRevision(FEntries, ARevisionID);
    finally
      LeaveCriticalSection(FEntriesLock);
    end;
    if not LAllowed then
    begin
      APinToken := '';
      AError := 'Revision is not present in the peer allowlist';
      Exit(rsMissing);
    end;
    Result := TArgoWriter.AcquireRevisionPin(FRoot, ARevisionID,
      AOwnerDigest, AOperationID, APinToken, AError);
  finally
    LeaveCriticalSection(FControlLock);
  end;
end;

function TArgoFilePeerSource.ReleaseRevisionPin(const APinToken: String;
  out AError: String): Boolean;
begin
  Result := TArgoWriter.ReleaseRevisionPin(FRoot, APinToken, AError);
end;

end.
