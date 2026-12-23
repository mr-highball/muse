(*
Copyright (c) 2026 mr-highball
SPDX-License-Identifier: LicenseRef-Muse-NC-1.0
Muse - noncommercial research and use with attribution.
Commercial use requires written permission. See LICENSE and NOTICE.md.
*)
unit muse.source.store;

{$mode delphi}
{$H+}

interface

uses
  SysUtils;

type
  TStringArray = array of String;

  IRevisionSourceStore = interface
    ['{E7DDB02A-E327-48DE-9396-0DF1C607624D}']
    function Identity(const ABytes: TBytes): String;
    function Put(const ABytes: TBytes; out AContentId, AError: String): Boolean;
    function Read(const AContentId: String; out ABytes: TBytes;
      out AError: String): Boolean;
    function Remove(const AContentId: String; out AError: String): Boolean;
    function List(out AContentIds: TStringArray; out AError: String): Boolean;
  end;

  TFileRevisionSourceStore = class(TInterfacedObject, IRevisionSourceStore)
  private
    FRoot: String;
    function ContentPath(const AContentId: String): String;
  public
    constructor Create(const ARoot: String);
    function Identity(const ABytes: TBytes): String;
    function Put(const ABytes: TBytes; out AContentId, AError: String): Boolean;
    function Read(const AContentId: String; out ABytes: TBytes;
      out AError: String): Boolean;
    function Remove(const AContentId: String; out AError: String): Boolean;
    function List(out AContentIds: TStringArray; out AError: String): Boolean;
  end;

implementation

uses
  Classes,
  argo.hash,
  argo.identifiers,
  muse.lifecycle.lock;

constructor TFileRevisionSourceStore.Create(const ARoot: String);
begin
  inherited Create;
  FRoot := ExcludeTrailingPathDelimiter(NativePath(ARoot));
  if not ForceDirectories(FRoot) then
  begin
    raise EInOutError.Create('Cannot create revision source store');
  end;
end;

function TFileRevisionSourceStore.ContentPath(const AContentId: String): String;
begin
  RequireArgoIdentifier(AContentId, 'Content ID');
  Result := IncludeTrailingPathDelimiter(FRoot) + AContentId + '.source';
end;

function TFileRevisionSourceStore.Identity(const ABytes: TBytes): String;
begin
  Result := ArgoSha256(ABytes);
end;

function TFileRevisionSourceStore.Put(const ABytes: TBytes;
  out AContentId, AError: String): Boolean;
var
  LExisting: TBytes;
  LPath: String;
  LStream: TFileStream;
  LTemporary: String;
  LGuid: TGuid;
  LToken: String;
begin
  AContentId := Identity(ABytes);
  AError := '';
  LPath := ContentPath(AContentId);
  if FileExists(LPath) then
  begin
    if not Read(AContentId, LExisting, AError) then
    begin
      Exit(False);
    end;
    Result := (Length(LExisting) = Length(ABytes)) and
      ((Length(ABytes) = 0) or CompareMem(@LExisting[0], @ABytes[0], Length(ABytes)));
    if not Result then
    begin
      AError := 'Content digest collision or damaged source payload';
    end;
    Exit;
  end;
  CreateGUID(LGuid);
  LToken := LowerCase(GUIDToString(LGuid));
  LToken := StringReplace(LToken, '{', '', [rfReplaceAll]);
  LToken := StringReplace(LToken, '}', '', [rfReplaceAll]);
  LTemporary := LPath + '.pending-' + LToken;
  try
    try
      LStream := TFileStream.Create(LTemporary, fmCreate);
      try
        if Length(ABytes) > 0 then
        begin
          LStream.WriteBuffer(ABytes[0], Length(ABytes));
        end;
        if not FileFlush(LStream.Handle) then
        begin
          raise EWriteError.Create('Cannot flush revision source content');
        end;
      finally
        LStream.Free;
      end;
      if not RenameFile(LTemporary, LPath) then
      begin
        if FileExists(LPath) and Read(AContentId, LExisting, AError) and
            (Length(LExisting) = Length(ABytes)) and
            ((Length(ABytes) = 0) or
            CompareMem(@LExisting[0], @ABytes[0], Length(ABytes))) then
        begin
          Exit(True);
        end;
        if AError = '' then
        begin
          AError := 'Cannot publish revision source content';
        end;
        Exit(False);
      end;
      Result := True;
    finally
      if FileExists(LTemporary) then
      begin
        SysUtils.DeleteFile(LTemporary);
      end;
    end;
  except
    on LException: Exception do
    begin
      AError := LException.Message;
      Result := False;
    end;
  end;
end;

function TFileRevisionSourceStore.Read(const AContentId: String;
  out ABytes: TBytes; out AError: String): Boolean;
var
  LPath: String;
  LStream: TFileStream;
begin
  ABytes := nil;
  AError := '';
  try
    LPath := ContentPath(AContentId);
    if not FileExists(LPath) then
    begin
      AError := 'Revision source content is missing';
      Exit(False);
    end;
    LStream := TFileStream.Create(LPath, fmOpenRead or fmShareDenyWrite);
    try
      if LStream.Size > High(Integer) then
      begin
        AError := 'Revision source exceeds the native array limit';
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
    if Identity(ABytes) <> AContentId then
    begin
      ABytes := nil;
      AError := 'Revision source digest does not match its identity';
      Exit(False);
    end;
    Result := True;
  except
    on LException: Exception do
    begin
      ABytes := nil;
      AError := LException.Message;
      Result := False;
    end;
  end;
end;

function TFileRevisionSourceStore.Remove(const AContentId: String;
  out AError: String): Boolean;
begin
  AError := '';
  try
    Result := (not FileExists(ContentPath(AContentId))) or
      SysUtils.DeleteFile(ContentPath(AContentId));
    if not Result then
    begin
      AError := 'Cannot remove unreferenced source content';
    end;
  except
    on LException: Exception do
    begin
      AError := LException.Message;
      Result := False;
    end;
  end;
end;

function TFileRevisionSourceStore.List(out AContentIds: TStringArray;
  out AError: String): Boolean;
var
  LSearch: TSearchRec;
  LIndex: Integer;
begin
  AContentIds := nil;
  AError := '';
  try
    if FindFirst(IncludeTrailingPathDelimiter(FRoot) + '*.source', faAnyFile,
        LSearch) = 0 then
    begin
      try
        repeat
          LIndex := Length(AContentIds);
          SetLength(AContentIds, LIndex + 1);
          AContentIds[LIndex] := ChangeFileExt(LSearch.Name, '');
        until FindNext(LSearch) <> 0;
      finally
        FindClose(LSearch);
      end;
    end;
    Result := True;
  except
    on LException: Exception do
    begin
      AContentIds := nil;
      AError := LException.Message;
      Result := False;
    end;
  end;
end;

end.
