(*
Copyright (c) 2026 mr-highball
SPDX-License-Identifier: LicenseRef-Muse-NC-1.0
Muse - noncommercial research and use with attribution.
Commercial use requires written permission. See LICENSE and NOTICE.md.
*)
program MuseStopCounts;

{$mode delphi}
{$H+}

uses
  Classes,
  SysUtils,
  muse.clouds,
  muse.learning,
  muse.model;

const
  CEpisodes = 160;
  CFollowers = 40;
  CFollowersPerEpisode = 32;

procedure Check(const ACondition: Boolean; const AMessage: String);
begin
  if not ACondition then
  begin
    raise Exception.Create(AMessage);
  end;
end;

function ByteIslands: TMuseIslands;
var
  LByte: Integer;
begin
  Result := nil;
  SetLength(Result, 1);
  Result[0].Id := 1;
  SetLength(Result[0].Spans, 256);
  for LByte := 0 to 255 do
  begin
    Result[0].Spans[LByte] := RawByteString(AnsiChar(LByte));
  end;
end;

function Episode(const AIndex: Integer): RawByteString;
var
  LFollower: Integer;
  LIndex: Integer;
begin
  Result := 'OP-';
  for LIndex := 0 to CFollowersPerEpisode - 1 do
  begin
    LFollower := (AIndex + LIndex) mod CFollowers;
    Result := Result + RawByteString(AnsiChar(128 + LFollower)) +
      RawByteString(AnsiChar(224 + (LFollower mod 16))) + '-';
  end;
end;

function FindCloud(const AClouds: TMuseClouds;
  const ASequence: RawByteString): Integer;
var
  LIndex: Integer;
begin
  for LIndex := 0 to High(AClouds) do
  begin
    if AClouds[LIndex].Sequence = ASequence then
    begin
      Exit(LIndex);
    end;
  end;
  Result := -1;
end;

var
  LClouds: TMuseClouds;
  LCloudStats: TCloudLearnStats;
  LHardCount: Integer;
  LIndex: Integer;
  LOpener: Integer;
  LOptions: TCloudLearnOptions;
  LSources: array of TLearningSource;
begin
  SetLength(LSources, CEpisodes);
  for LIndex := 0 to High(LSources) do
  begin
    LSources[LIndex] := Default(TLearningSource);
    LSources[LIndex].ContentId := 'episode-' + IntToStr(LIndex);
    LSources[LIndex].Selected := True;
    LSources[LIndex].Stream := TStringStream.Create(Episode(LIndex));
  end;
  try
    LOptions := DefaultCloudLearnOptions;
    LOptions.MaxClouds := 512;
    LOptions.MaxSequenceBytes := 2;
    LOptions.MaxMembersPerCloud := 2;
    LOptions.MaxLinksPerCloud := 8;
    LOptions.MinSupport := 2;
    LOptions.MinDescriptionGain := -High(Integer);
    LOptions.Workers := 1;
    LClouds := LearnClouds(LSources, ByteIslands, LOptions, LCloudStats);
  finally
    for LIndex := 0 to High(LSources) do
    begin
      LSources[LIndex].Stream.Free;
    end;
  end;

  LOpener := FindCloud(LClouds, 'OP');
  Check(LOpener >= 0, 'Recurring opener cloud was not learned');
  LHardCount := 0;
  for LIndex := 0 to High(LClouds[LOpener].Obligations) do
  begin
    if (LClouds[LOpener].Obligations[LIndex].Flags and
        CObligFlagValidatedBroader) <> 0 then
    begin
      Inc(LHardCount);
    end;
  end;
  WriteLn('STOP-COUNTS clouds=', Length(LClouds),
    ' opener-episodes=', CEpisodes,
    ' obligations=', Length(LClouds[LOpener].Obligations),
    ' hard=', LHardCount);
  Check(Length(LClouds[LOpener].Obligations) = 0,
    'Space-Saving replacement promoted rotating follower counts');
  WriteLn('PASS obligation replacement keeps target-local counts');
end.
