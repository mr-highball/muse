(*
Copyright (c) 2026 mr-highball
SPDX-License-Identifier: LicenseRef-Muse-NC-1.0
Muse - noncommercial research and use with attribution.
Commercial use requires written permission. See LICENSE and NOTICE.md.
*)
program ArgoScale;

{$mode delphi}
{$H+}

uses
  SysUtils,
  argo.store,
  muse.model;

var
  LCold: TArgoReadStats;
  LCount: Integer;
  LError: String;
  LFound: Cardinal;
  LIndex: Integer;
  LIsland: TMuseIsland;
  LIslands: TMuseIslands;
  LLookupSpan: RawByteString;
  LReader: TArgoStore;
  LRoot: String;
  LStarted: QWord;
  LWarm: TArgoReadStats;
  LWarmMilliseconds: QWord;

begin
  if ParamCount < 2 then
  begin
    WriteLn('usage: argo.scale <root> <island-count>');
    Halt(2);
  end;
  LRoot := ParamStr(1);
  LCount := StrToInt(ParamStr(2));
  if LCount < 1 then
  begin
    raise EArgumentException.Create('Island count must be positive');
  end;
  SetLength(LIslands, LCount);
  for LIndex := 0 to LCount - 1 do
  begin
    LIslands[LIndex].Id := LIndex + 1;
    SetLength(LIslands[LIndex].Spans, 1);
    LIslands[LIndex].Spans[0] := RawByteString('span-' +
      IntToHex(LIndex + 1, 8));
    SetLength(LIslands[LIndex].Links, 1);
    LIslands[LIndex].Links[0].Target := ((LIndex + 1) mod LCount) + 1;
    LIslands[LIndex].Links[0].Cue := 'cue';
    LIslands[LIndex].Links[0].Value := RawByteString('span-' +
      IntToHex(((LIndex + 1) mod LCount) + 1, 8));
    LIslands[LIndex].Links[0].Support := 1;
  end;
  LStarted := GetTickCount64;
  if not TArgoWriter.WriteModel(LRoot, 'scale-model', 'scale-revision',
      LIslands, LError) then
  begin
    raise Exception.Create(LError);
  end;
  WriteLn('write_ms=', GetTickCount64 - LStarted);
  LReader := TArgoStore.Create(LRoot, 'scale-revision', 1);
  try
    LStarted := GetTickCount64;
    if LReader.FullValidation(LError) <> rsReady then
    begin
      raise Exception.Create(LError);
    end;
    WriteLn('validate_ms=', GetTickCount64 - LStarted);
    WriteLn('bytes_read=', LReader.Stats.BytesRead);
    WriteLn('artifact_reads=', LReader.Stats.ArtifactReads);
    WriteLn('page_reads=', LReader.Stats.PageReads);
  finally
    LReader.Free;
  end;
  LLookupSpan := RawByteString('span-' + IntToHex(LCount, 8));
  LStarted := GetTickCount64;
  LReader := TArgoStore.Create(LRoot, 'scale-revision', 8);
  try
    if LReader.FindSpan(LLookupSpan, LFound) <> rsReady then
    begin
      raise Exception.Create(LReader.LastError);
    end;
    if LReader.ReadIsland(LFound, LIsland) <> rsReady then
    begin
      raise Exception.Create(LReader.LastError);
    end;
    LCold := LReader.Stats;
    WriteLn('cold_lookup_ms=', GetTickCount64 - LStarted);
    WriteLn('cold_bytes=', LCold.BytesRead);
    WriteLn('cold_opens=', LCold.ManifestReads + LCold.PageReads +
      LCold.ArtifactReads);
    WriteLn('cold_decoded=', LCold.DecodedIslands);
    WriteLn('cold_hits=', LCold.CacheHits);
    WriteLn('cold_evictions=', LCold.Evictions);
    LStarted := GetTickCount64;
    if LReader.FindSpan(LLookupSpan, LFound) <> rsReady then
    begin
      raise Exception.Create(LReader.LastError);
    end;
    if LReader.ReadIsland(LFound, LIsland) <> rsReady then
    begin
      raise Exception.Create(LReader.LastError);
    end;
    LWarmMilliseconds := GetTickCount64 - LStarted;
    LWarm := LReader.Stats;
    WriteLn('warm_lookup_ms=', LWarmMilliseconds);
    WriteLn('warm_bytes_delta=', LWarm.BytesRead - LCold.BytesRead);
    WriteLn('warm_opens_delta=',
      (LWarm.ManifestReads + LWarm.PageReads + LWarm.ArtifactReads) -
      (LCold.ManifestReads + LCold.PageReads + LCold.ArtifactReads));
    WriteLn('warm_decoded_delta=',
      LWarm.DecodedIslands - LCold.DecodedIslands);
    WriteLn('warm_decoded_pages_delta=', LWarm.DecodedPages - LCold.DecodedPages);
    if (LWarm.DecodedPages <> LCold.DecodedPages) or
      (LWarm.DecodedIslands <> LCold.DecodedIslands) or
      (LWarm.BytesRead <> LCold.BytesRead) then
    begin
      raise Exception.Create('Warm lookup did additional decoding or I/O');
    end;
    WriteLn('warm_hits_delta=', LWarm.CacheHits - LCold.CacheHits);
    WriteLn('warm_evictions_delta=', LWarm.Evictions - LCold.Evictions);
  finally
    LReader.Free;
  end;
end.
