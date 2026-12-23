(*
Copyright (c) 2026 mr-highball
SPDX-License-Identifier: LicenseRef-Muse-NC-1.0
Muse - noncommercial research and use with attribution.
Commercial use requires written permission. See LICENSE and NOTICE.md.
*)
program MuseArgoChecks;

{$mode delphi}
{$H+}

uses
  Classes,
  SysUtils,
  argo.hash,
  argo.store,
  muse.model;

procedure Check(const ACondition: Boolean; const AMessage: String);
begin
  if not ACondition then
  begin
    raise Exception.Create(AMessage);
  end;
end;

function BytesOf(const AValue: RawByteString): TBytes;
begin
  Result := nil;
  SetLength(Result, Length(AValue));
  if Length(AValue) > 0 then
  begin
    Move(AValue[1], Result[0], Length(AValue));
  end;
end;

function MakeIslands(const ACount: Integer): TMuseIslands;
var
  LIndex: Integer;
begin
  Result := nil;
  SetLength(Result, ACount);
  for LIndex := 0 to ACount - 1 do
  begin
    Result[LIndex].Id := LIndex + 1;
    SetLength(Result[LIndex].Spans, 1);
    Result[LIndex].Spans[0] := RawByteString(Format('span-%0.3d', [LIndex + 1]));
    SetLength(Result[LIndex].Links, 1);
    Result[LIndex].Links[0].Target := ((LIndex + 1) mod ACount) + 1;
    Result[LIndex].Links[0].Cue := RawByteString('cue-' + IntToStr(LIndex));
    Result[LIndex].Links[0].Given := #0#$FF;
    Result[LIndex].Links[0].Value := RawByteString('value-' + IntToStr(LIndex));
    Result[LIndex].Links[0].Support := LIndex + 2;
    Result[LIndex].Links[0].Conflict := LIndex mod 3;
    Result[LIndex].Links[0].Stops := LIndex mod 2;
  end;
  Result[0].Spans[0] := #0#$FF'A';
end;

procedure CorruptManifestVersion(const ARoot, ARevision: String);
var
  LBytes: array[0..3] of Byte;
  LFile: TFileStream;
begin
  LFile := TFileStream.Create(IncludeTrailingPathDelimiter(ARoot) +
    'revisions' + DirectorySeparator + ARevision + DirectorySeparator +
    'manifest.argo', fmOpenReadWrite or fmShareDenyWrite);
  try
    LFile.Position := 8;
    LBytes[0] := 2;
    LBytes[1] := 0;
    LBytes[2] := 0;
    LBytes[3] := 0;
    LFile.WriteBuffer(LBytes[0], SizeOf(LBytes));
  finally
    LFile.Free;
  end;
end;

procedure TruncateOneObject(const ARoot: String);
var
  LFile: TFileStream;
  LPath: String;
  LSearch: TSearchRec;
begin
  LPath := IncludeTrailingPathDelimiter(ARoot) + 'objects' + DirectorySeparator;
  Check(FindFirst(LPath + '*.argo', faAnyFile, LSearch) = 0,
    'No Argo object was available to damage');
  try
    LFile := TFileStream.Create(LPath + LSearch.Name,
      fmOpenReadWrite or fmShareDenyWrite);
    try
      Check(LFile.Size > 1, 'Argo object is unexpectedly short');
      LFile.Size := LFile.Size - 1;
    finally
      LFile.Free;
    end;
  finally
    FindClose(LSearch);
  end;
end;

procedure CheckStore;
var
  LBadRoot: String;
  LDamageRoot: String;
  LError: String;
  LID: Cardinal;
  LIsland: TMuseIsland;
  LIslands: TMuseIslands;
  LReader: TArgoStore;
  LRemoved: Integer;
  LRoot: String;
  LStats: TArgoReadStats;
begin
  LRoot := 'build/m07/argo-store-' + IntToHex(GetTickCount64, 16);
  LBadRoot := 'build/m07/argo-version-' + IntToHex(GetTickCount64 + 1, 16);
  LDamageRoot := 'build/m07/argo-damage-' + IntToHex(GetTickCount64 + 2, 16);
  LIslands := MakeIslands(70);
  Check(not TArgoWriter.WriteModel(LRoot, 'fixture-model', '..',
    LIslands, LError), 'Parent revision ID was accepted');
  Check(not TArgoWriter.WriteModel(LRoot, 'fixture-model', 'bad.',
    LIslands, LError), 'Trailing-period revision ID was accepted');
  Check(TArgoWriter.WriteModel(LRoot, 'fixture-model', 'v1', LIslands, LError), LError);
  Check(TArgoWriter.WriteModel(LRoot, 'fixture-model', 'v2', LIslands, LError), LError);
  Check(TArgoWriter.RevisionExists(LRoot, 'v1'), 'Revision was not published');

  LReader := TArgoStore.Create(LRoot, 'v1', 3);
  try
    Check(LReader.OpenStatus = rsReady, LReader.LastError);
    Check(LReader.ModelId = 'fixture-model', 'Wrong model ID');
    Check(LReader.Revision = 'v1', 'Wrong revision ID');
    Check(LReader.IslandCount = 70, 'Wrong island summary');
    Check(LReader.FindSpan(RawByteString('span-065'), LID) = rsReady,
      'Span was not indexed');
    Check(LID = 65, 'Span points to the wrong island');
    Check(LReader.ReadIsland(LID, LIsland) = rsReady, LReader.LastError);
    Check(LIsland.Links[0].Target = 66, 'Linked neighbor was not preserved');
    LStats := LReader.Stats;
    Check((LStats.PageReads > 0) and (LStats.ArtifactReads > 0),
      'Cold read costs were not recorded');
    Check(LReader.ReadIsland(LID, LIsland) = rsReady, LReader.LastError);
    Check(LReader.Stats.CacheHits > LStats.CacheHits, 'Warm read missed the cache');
    Check(LReader.FullValidation(LError) = rsReady, LError);
    LReader.ClearCache;
    Check(LReader.ReadIsland(1, LIsland) = rsReady, LReader.LastError);
    Check(LReader.ReadIsland(65, LIsland) = rsReady, LReader.LastError);
    Check(LReader.Stats.Evictions > 0, 'Bounded cache did not evict');
  finally
    LReader.Free;
  end;

  Check(TArgoWriter.RemoveRevision(LRoot, 'v2', LError), LError);
  Check(TArgoWriter.CollectUnreferencedArtifacts(LRoot, ['v1'], LRemoved, LError), LError);
  LReader := TArgoStore.Create(LRoot, 'v1', 0);
  try
    Check(LReader.FullValidation(LError) = rsReady, LError);
  finally
    LReader.Free;
  end;

  Check(TArgoWriter.WriteModel(LDamageRoot, 'fixture-model', 'damaged',
    LIslands, LError), LError);
  TruncateOneObject(LDamageRoot);
  LReader := TArgoStore.Create(LDamageRoot, 'damaged', 0);
  try
    Check(LReader.FullValidation(LError) = rsDamaged,
      'A truncated referenced object was accepted');
  finally
    LReader.Free;
  end;

  Check(TArgoWriter.WriteModel(LBadRoot, 'fixture-model', 'bad', LIslands, LError), LError);
  CorruptManifestVersion(LBadRoot, 'bad');
  LReader := TArgoStore.Create(LBadRoot, 'bad', 0);
  try
    Check(LReader.OpenStatus = rsIncompatible,
      'Unsupported manifest version was accepted');
  finally
    LReader.Free;
  end;
end;

procedure CheckHash;
begin
  Check(ArgoSha256(nil) =
    'e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855',
    'SHA-256 empty vector failed');
  Check(ArgoSha256(BytesOf('abc')) =
    'ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad',
    'SHA-256 short vector failed');
  Check(ArgoSha256(BytesOf(
    'abcdbcdecdefdefgefghfghighijhijkijkljklmklmnlmnomnopnopq')) =
    '248d6a61d20638b8e5c026930c3e6039a33ce45964ff2167f6ecedd419db06c1',
    'SHA-256 multi-block vector failed');
end;

begin
  CheckHash;
  CheckStore;
  WriteLn('PASS Argo local storage');
end.
