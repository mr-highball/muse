(*
Copyright (c) 2026 mr-highball
SPDX-License-Identifier: LicenseRef-Muse-NC-1.0
Muse - noncommercial research and use with attribution.
Commercial use requires written permission. See LICENSE and NOTICE.md.
*)
program MuseAtlas;

{$mode delphi}
{$H+}

uses
  {$IFDEF MSWINDOWS}
  Windows,
  {$ELSE}
  BaseUnix,
  {$ENDIF}
  Classes,
  SysUtils,
  argo.store,
  muse.lifecycle.lock,
  muse.model;

const
  CWriteBufferSize = 65536;
  CLineFeed: RawByteString = #10;

type
  TAtlasWriter = record
    Stream: TStream;
    Buffer: TBytes;
    Used: Integer;
  end;

procedure InitWriter(out AWriter: TAtlasWriter; const AStream: TStream);
begin
  AWriter.Stream := AStream;
  SetLength(AWriter.Buffer, CWriteBufferSize);
  AWriter.Used := 0;
end;

procedure FlushWriter(var AWriter: TAtlasWriter);
begin
  if AWriter.Used > 0 then
  begin
    AWriter.Stream.WriteBuffer(AWriter.Buffer[0], AWriter.Used);
    AWriter.Used := 0;
  end;
end;

procedure PutRaw(var AWriter: TAtlasWriter; const AValue: RawByteString);
var
  LCapacity: Integer;
  LChunk: Integer;
  LOffset: Integer;
  LRemaining: Integer;
begin
  LRemaining := Length(AValue);
  if LRemaining = 0 then
  begin
    Exit;
  end;
  LCapacity := Length(AWriter.Buffer);
  LOffset := 1;
  while LRemaining > 0 do
  begin
    if (AWriter.Used = 0) and (LRemaining >= LCapacity) then
    begin
      AWriter.Stream.WriteBuffer(AValue[LOffset], LRemaining);
      Exit;
    end;
    LChunk := LCapacity - AWriter.Used;
    if LChunk = 0 then
    begin
      FlushWriter(AWriter);
      LChunk := LCapacity;
    end;
    if LRemaining < LChunk then
    begin
      LChunk := LRemaining;
    end;
    Move(AValue[LOffset], AWriter.Buffer[AWriter.Used], LChunk);
    Inc(AWriter.Used, LChunk);
    Inc(LOffset, LChunk);
    Dec(LRemaining, LChunk);
  end;
end;

procedure PutHex(var AWriter: TAtlasWriter; const AValue: RawByteString);
const
  CHex: array[0..15] of Byte = (
    Ord('0'), Ord('1'), Ord('2'), Ord('3'),
    Ord('4'), Ord('5'), Ord('6'), Ord('7'),
    Ord('8'), Ord('9'), Ord('a'), Ord('b'),
    Ord('c'), Ord('d'), Ord('e'), Ord('f')
  );
var
  LByte: Byte;
  LIndex: Integer;
begin
  for LIndex := 1 to Length(AValue) do
  begin
    if AWriter.Used + 2 > Length(AWriter.Buffer) then
    begin
      FlushWriter(AWriter);
    end;
    LByte := Byte(AValue[LIndex]);
    AWriter.Buffer[AWriter.Used] := CHex[LByte shr 4];
    AWriter.Buffer[AWriter.Used + 1] := CHex[LByte and $0F];
    Inc(AWriter.Used, 2);
  end;
end;

procedure PutInt(var AWriter: TAtlasWriter; const AValue: Int64);
begin
  PutRaw(AWriter, RawByteString(IntToStr(AValue)));
end;

procedure PutUInt(var AWriter: TAtlasWriter; const AValue: Cardinal);
begin
  PutRaw(AWriter, RawByteString(IntToStr(QWord(AValue))));
end;

procedure PutBool(var AWriter: TAtlasWriter; const AValue: Boolean);
begin
  if AValue then
  begin
    PutRaw(AWriter, 'true');
  end
  else
  begin
    PutRaw(AWriter, 'false');
  end;
end;

function CloudKindText(const AKind: TCloudKind): RawByteString;
const
  CNames: array[TCloudKind] of RawByteString = (
    'sequence',
    'context',
    'hybrid'
  );
begin
  Result := CNames[AKind];
end;

function CloudScopeText(const AScope: TCloudLinkScope): RawByteString;
const
  CNames: array[TCloudLinkScope] of RawByteString = (
    'prompt',
    'history'
  );
begin
  Result := CNames[AScope];
end;

procedure WriteIsland(var AWriter: TAtlasWriter; const AIsland: TMuseIsland);
var
  LIndex: Integer;
  LWeight: Int64;
begin
  PutRaw(AWriter, '{"kind":"island","id":');
  PutUInt(AWriter, AIsland.Id);
  PutRaw(AWriter, ',"x":');
  PutInt(AWriter, AIsland.Position.X);
  PutRaw(AWriter, ',"y":');
  PutInt(AWriter, AIsland.Position.Y);
  PutRaw(AWriter, ',"z":');
  PutInt(AWriter, AIsland.Position.Z);
  PutRaw(AWriter, ',"placed":');
  PutBool(AWriter, AIsland.Position.Placed);
  PutRaw(AWriter, ',"span_hex":"');
  if Length(AIsland.Spans) > 0 then
  begin
    PutHex(AWriter, AIsland.Spans[0]);
  end;
  PutRaw(AWriter, '","spans":[');
  for LIndex := 0 to High(AIsland.Spans) do
  begin
    if LIndex > 0 then
    begin
      PutRaw(AWriter, ',');
    end;
    PutRaw(AWriter, '"');
    PutHex(AWriter, AIsland.Spans[LIndex]);
    PutRaw(AWriter, '"');
  end;
  PutRaw(AWriter, '],"links":[');
  for LIndex := 0 to High(AIsland.Links) do
  begin
    if LIndex > 0 then
    begin
      PutRaw(AWriter, ',');
    end;
    LWeight := AIsland.Links[LIndex].Support -
      AIsland.Links[LIndex].Conflict;
    PutRaw(AWriter, '{"target":');
    PutUInt(AWriter, AIsland.Links[LIndex].Target);
    PutRaw(AWriter, ',"weight":');
    PutInt(AWriter, LWeight);
    PutRaw(AWriter, ',"support":');
    PutInt(AWriter, AIsland.Links[LIndex].Support);
    PutRaw(AWriter, ',"conflict":');
    PutInt(AWriter, AIsland.Links[LIndex].Conflict);
    PutRaw(AWriter, ',"stops":');
    PutInt(AWriter, AIsland.Links[LIndex].Stops);
    PutRaw(AWriter, '}');
  end;
  PutRaw(AWriter, ']}');
  PutRaw(AWriter, CLineFeed);
end;

procedure WriteCloud(var AWriter: TAtlasWriter; const ACloud: TMuseCloud);
var
  LIndex: Integer;
  LLink: TCloudLink;
  LMember: TCloudMember;
begin
  PutRaw(AWriter, '{"kind":"cloud","id":');
  PutUInt(AWriter, ACloud.Id);
  PutRaw(AWriter, ',"level":');
  PutUInt(AWriter, ACloud.Level);
  PutRaw(AWriter, ',"cloud_kind":"');
  PutRaw(AWriter, CloudKindText(ACloud.Kind));
  PutRaw(AWriter, '","x":');
  PutInt(AWriter, ACloud.Position.X);
  PutRaw(AWriter, ',"y":');
  PutInt(AWriter, ACloud.Position.Y);
  PutRaw(AWriter, ',"z":');
  PutInt(AWriter, ACloud.Position.Z);
  PutRaw(AWriter, ',"placed":');
  PutBool(AWriter, ACloud.Position.Placed);
  PutRaw(AWriter, ',"sequence_hex":"');
  PutHex(AWriter, ACloud.Sequence);
  PutRaw(AWriter, '","support":');
  PutInt(AWriter, ACloud.Support);
  PutRaw(AWriter, ',"description_gain":');
  PutInt(AWriter, ACloud.DescriptionGain);
  PutRaw(AWriter, ',"members":[');
  for LIndex := 0 to High(ACloud.Members) do
  begin
    if LIndex > 0 then
    begin
      PutRaw(AWriter, ',');
    end;
    LMember := ACloud.Members[LIndex];
    PutRaw(AWriter, '{"span_hex":"');
    PutHex(AWriter, LMember.Span);
    PutRaw(AWriter, '","island":');
    PutUInt(AWriter, LMember.IslandId);
    PutRaw(AWriter, ',"ordinal":');
    PutInt(AWriter, LMember.Ordinal);
    PutRaw(AWriter, ',"support":');
    PutInt(AWriter, LMember.Support);
    PutRaw(AWriter, ',"trials":');
    PutInt(AWriter, LMember.Trials);
    PutRaw(AWriter, ',"weight":');
    PutInt(AWriter, LMember.Weight);
    PutRaw(AWriter, '}');
  end;
  PutRaw(AWriter, '],"links":[');
  for LIndex := 0 to High(ACloud.Links) do
  begin
    if LIndex > 0 then
    begin
      PutRaw(AWriter, ',');
    end;
    LLink := ACloud.Links[LIndex];
    PutRaw(AWriter, '{"condition_cloud":');
    PutUInt(AWriter, LLink.ConditionCloud);
    PutRaw(AWriter, ',"target_cloud":');
    PutUInt(AWriter, LLink.TargetCloud);
    PutRaw(AWriter, ',"target_island":');
    PutUInt(AWriter, LLink.TargetIsland);
    PutRaw(AWriter, ',"target_span_hex":"');
    PutHex(AWriter, LLink.TargetSpan);
    PutRaw(AWriter, '","scope":"');
    PutRaw(AWriter, CloudScopeText(LLink.Scope));
    PutRaw(AWriter, '","support":');
    PutInt(AWriter, LLink.Support);
    PutRaw(AWriter, ',"conflict":');
    PutInt(AWriter, LLink.Conflict);
    PutRaw(AWriter, ',"trials":');
    PutInt(AWriter, LLink.Trials);
    PutRaw(AWriter, ',"min_dist":');
    PutInt(AWriter, LLink.MinDistance);
    PutRaw(AWriter, ',"max_dist":');
    PutInt(AWriter, LLink.MaxDistance);
    PutRaw(AWriter, ',"weight":');
    PutInt(AWriter, LLink.Weight);
    PutRaw(AWriter, ',"hard":');
    PutBool(AWriter, LLink.Hard);
    PutRaw(AWriter, '}');
  end;
  PutRaw(AWriter, ']}');
  PutRaw(AWriter, CLineFeed);
end;

function TemporaryPath(const ATargetPath: String): String;
var
  LGuid: TGuid;
  LToken: String;
begin
  if CreateGUID(LGuid) <> 0 then
  begin
    raise EWriteError.Create('Cannot allocate atlas temporary file name');
  end;
  LToken := LowerCase(GUIDToString(LGuid));
  LToken := StringReplace(LToken, '{', '', [rfReplaceAll]);
  LToken := StringReplace(LToken, '}', '', [rfReplaceAll]);
  Result := ATargetPath + '.pending-' + LToken;
end;

procedure RemoveTemporaryFile(const APath: String);
begin
  {$IFDEF MSWINDOWS}
  DeleteFileW(PWideChar(UnicodeString(APath)));
  {$ELSE}
  fpUnlink(PChar(APath));
  {$ENDIF}
end;

function ReplacePublishedFile(const ATemporary, ATarget: String): Boolean;
begin
  {$IFDEF MSWINDOWS}
  Result := MoveFileExW(PWideChar(UnicodeString(ATemporary)),
    PWideChar(UnicodeString(ATarget)),
    MOVEFILE_REPLACE_EXISTING or MOVEFILE_WRITE_THROUGH);
  {$ELSE}
  Result := fpRename(PChar(ATemporary), PChar(ATarget)) = 0;
  {$ENDIF}
end;

function ErrorMessage(const ADetail, AFallback: String): String;
begin
  if ADetail <> '' then
  begin
    Result := ADetail;
  end
  else
  begin
    Result := AFallback;
  end;
end;

var
  LCloud: TMuseCloud;
  LCloudID: Cardinal;
  LCloudIDs: TCloudIds;
  LError: String;
  LIsland: TMuseIsland;
  LIslandID: Cardinal;
  LIslandIDs: TArgoIslandIDs;
  LOutput: TFileStream;
  LOutputDir: String;
  LReader: TArgoStore;
  LStatus: TReadStatus;
  LTargetPath: String;
  LTemporaryPath: String;
  LWriter: TAtlasWriter;

begin
  if ParamCount <> 3 then
  begin
    WriteLn('usage: muse.atlas <model-root> <revision-id> <output.jsonl>');
    Halt(2);
  end;
  LReader := TArgoStore.Create(ParamStr(1), ParamStr(2), 8);
  try
    if LReader.OpenStatus <> rsReady then
    begin
      raise Exception.Create(LReader.LastError);
    end;
    if LReader.ListIslandIDs(LIslandIDs, LError) <> rsReady then
    begin
      raise Exception.Create(ErrorMessage(LError, LReader.LastError));
    end;
    LCloudIDs := nil;
    if LReader.HasClouds then
    begin
      if LReader.ListCloudIds(LCloudIDs, LError) <> rsReady then
      begin
        raise Exception.Create(ErrorMessage(LError, LReader.LastError));
      end;
    end;
    LTargetPath := NativePath(ParamStr(3));
    LOutputDir := ExtractFilePath(LTargetPath);
    if (LOutputDir <> '') and (not DirectoryExists(LOutputDir)) then
    begin
      if not ForceDirectories(LOutputDir) then
      begin
        raise EWriteError.Create('Could not create atlas output directory');
      end;
    end;
    LTemporaryPath := TemporaryPath(LTargetPath);
    try
      LOutput := TFileStream.Create(LTemporaryPath, fmCreate);
      try
        InitWriter(LWriter, LOutput);
        for LIslandID in LIslandIDs do
        begin
          LStatus := LReader.ReadIsland(LIslandID, LIsland, LError);
          if LStatus <> rsReady then
          begin
            raise Exception.Create('Could not read island ' +
              IntToStr(QWord(LIslandID)) + ': ' +
              ErrorMessage(LError, LReader.LastError));
          end;
          WriteIsland(LWriter, LIsland);
        end;
        for LCloudID in LCloudIDs do
        begin
          LStatus := LReader.ReadCloud(LCloudID, LCloud, LError);
          if LStatus <> rsReady then
          begin
            raise Exception.Create('Could not read cloud ' +
              IntToStr(QWord(LCloudID)) + ': ' +
              ErrorMessage(LError, LReader.LastError));
          end;
          WriteCloud(LWriter, LCloud);
        end;
        FlushWriter(LWriter);
        if not FileFlush(LOutput.Handle) then
        begin
          raise EWriteError.Create('Could not flush atlas output');
        end;
      finally
        LOutput.Free;
      end;
      if not ReplacePublishedFile(LTemporaryPath, LTargetPath) then
      begin
        raise EWriteError.Create('Could not publish atlas output');
      end;
    except
      RemoveTemporaryFile(LTemporaryPath);
      raise;
    end;
  finally
    LReader.Free;
  end;
end.
