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
  Classes,
  SysUtils,
  argo.store,
  muse.model;

function HexOf(const AValue: RawByteString): String;
const
  CHex: array[0..15] of Char = '0123456789abcdef';
var
  LIndex: Integer;
begin
  SetLength(Result, Length(AValue) * 2);
  for LIndex := 1 to Length(AValue) do
  begin
    Result[(LIndex - 1) * 2 + 1] := CHex[Byte(AValue[LIndex]) shr 4];
    Result[(LIndex - 1) * 2 + 2] := CHex[Byte(AValue[LIndex]) and $0F];
  end;
end;

procedure WriteText(const AStream: TStream; const AValue: RawByteString);
begin
  if Length(AValue) > 0 then
  begin
    AStream.WriteBuffer(AValue[1], Length(AValue));
  end;
end;

function IslandJSON(const AIsland: TMuseIsland): RawByteString;
var
  LIndex: Integer;
  LSpanHex: String;
  LWeight: Int64;
begin
  LSpanHex := '';
  if Length(AIsland.Spans) > 0 then
  begin
    LSpanHex := HexOf(AIsland.Spans[0]);
  end;
  Result := RawByteString('{"id":' + IntToStr(AIsland.Id) +
    ',"x":' + IntToStr(AIsland.Position.X) +
    ',"y":' + IntToStr(AIsland.Position.Y) +
    ',"z":' + IntToStr(AIsland.Position.Z) +
    ',"span_hex":"' + LSpanHex + '","links":[');
  for LIndex := 0 to High(AIsland.Links) do
  begin
    if LIndex > 0 then
    begin
      Result := Result + ',';
    end;
    LWeight := AIsland.Links[LIndex].Support -
      AIsland.Links[LIndex].Conflict;
    Result := Result + RawByteString('{"target":' +
      IntToStr(AIsland.Links[LIndex].Target) +
      ',"weight":' + IntToStr(LWeight) +
      ',"support":' + IntToStr(AIsland.Links[LIndex].Support) +
      ',"conflict":' + IntToStr(AIsland.Links[LIndex].Conflict) +
      ',"stops":' + IntToStr(AIsland.Links[LIndex].Stops) + '}');
  end;
  Result := Result + ']}' + LineEnding;
end;

var
  LID: Cardinal;
  LIDs: TArgoIslandIDs;
  LIsland: TMuseIsland;
  LOutput: TFileStream;
  LReader: TArgoStore;
  LStatus: TReadStatus;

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
    if LReader.ListIslandIDs(LIDs) <> rsReady then
    begin
      raise Exception.Create(LReader.LastError);
    end;
    LOutput := TFileStream.Create(ParamStr(3), fmCreate);
    try
      for LID in LIDs do
      begin
        LStatus := LReader.ReadIsland(LID, LIsland);
        if LStatus <> rsReady then
        begin
          raise Exception.Create('Could not read island ' + IntToStr(LID) +
            ': ' + LReader.LastError);
        end;
        if LIsland.Position.Placed then
        begin
          WriteText(LOutput, IslandJSON(LIsland));
        end;
      end;
      if not FileFlush(LOutput.Handle) then
      begin
        raise EWriteError.Create('Could not flush atlas output');
      end;
    finally
      LOutput.Free;
    end;
  finally
    LReader.Free;
  end;
end.
