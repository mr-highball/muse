(*
Copyright (c) 2026 mr-highball
SPDX-License-Identifier: LicenseRef-Muse-NC-1.0
Muse - noncommercial research and use with attribution.
Commercial use requires written permission. See LICENSE and NOTICE.md.
*)
unit muse.rankguards;

{$mode delphi}
{$H+}

interface

procedure CheckRankGuards;

implementation

uses
  SysUtils,
  muse.checks,
  muse.generation,
  muse.lookup,
  muse.model,
  muse.rank,
  muse.termination,
  muse.training;

type
  TRankGuardReader = class(TMuseReader)
  private
    FIslands: TMuseIslands;
  public
    constructor Create(const AIslands: TMuseIslands);
    function ModelId: String; override;
    function Revision: String; override;
    function MaxSpan: Integer; override;
    function FindSpan(const ASpan: RawByteString;
      out AId: Cardinal): TReadStatus; override;
    function ReadIsland(const AId: Cardinal;
      out AIsland: TMuseIsland): TReadStatus; override;
  end;

  TRankGuardRanker = class(TInterfacedObject, IGraphRanker)
  private
    FCalls: Integer;
    FPrefix: RawByteString;
    FReward: Double;
  public
    constructor Create(const APrefix: RawByteString; const AReward: Double);
    function ModelId: String;
    function Revision: String;
    function Evaluate(const APrompt: RawByteString; const AHistory: TMuseSpans;
      const APath: TRankPath; const ATerminal: Boolean): TRankScore;
    property Calls: Integer read FCalls;
  end;

constructor TRankGuardReader.Create(const AIslands: TMuseIslands);
begin
  inherited Create;
  FIslands := Copy(AIslands);
end;

function TRankGuardReader.ModelId: String;
begin
  Result := 'rank-guard';
end;

function TRankGuardReader.Revision: String;
begin
  Result := 'v1';
end;

function TRankGuardReader.MaxSpan: Integer;
begin
  Result := 1;
end;

function TRankGuardReader.FindSpan(const ASpan: RawByteString;
  out AId: Cardinal): TReadStatus;
var
  LIsland: TMuseIsland;
  LSpan: RawByteString;
begin
  AId := 0;
  for LIsland in FIslands do
  begin
    for LSpan in LIsland.Spans do
    begin
      if LSpan = ASpan then
      begin
        AId := LIsland.Id;
        Exit(rsReady);
      end;
    end;
  end;
  Result := rsMissing;
end;

function TRankGuardReader.ReadIsland(const AId: Cardinal;
  out AIsland: TMuseIsland): TReadStatus;
var
  LIsland: TMuseIsland;
begin
  AIsland := Default(TMuseIsland);
  for LIsland in FIslands do
  begin
    if LIsland.Id = AId then
    begin
      AIsland := LIsland;
      Exit(rsReady);
    end;
  end;
  Result := rsMissing;
end;

constructor TRankGuardRanker.Create(const APrefix: RawByteString;
  const AReward: Double);
begin
  inherited Create;
  FPrefix := APrefix;
  FReward := AReward;
end;

function TRankGuardRanker.ModelId: String;
begin
  Result := 'rank-guard';
end;

function TRankGuardRanker.Revision: String;
begin
  Result := 'v1';
end;

function TRankGuardRanker.Evaluate(const APrompt: RawByteString;
  const AHistory: TMuseSpans; const APath: TRankPath;
  const ATerminal: Boolean): TRankScore;
begin
  Result := Default(TRankScore);
  Inc(FCalls);
  if (FPrefix <> '') and
    (Copy(APath.Output, 1, Length(FPrefix)) = FPrefix) then
  begin
    Result.Reward := FReward;
  end;
end;

function RankPolicy(const ARanker: IGraphRanker): TStopPolicy;
begin
  Result := Default(TStopPolicy);
  Result.GraphRanker := ARanker;
end;

function RankOptions: TGenerationOptions;
begin
  Result := DefaultGenerationOptions;
  Result.CloudLookup := Default(TCloudLookupLimits);
  Result.MaxRounds := 4;
end;

procedure AddLink(var AIsland: TMuseIsland; const ATarget: Cardinal;
  const AValue: RawByteString; const AStops: Int64);
var
  LIndex: Integer;
begin
  LIndex := Length(AIsland.Links);
  SetLength(AIsland.Links, LIndex + 1);
  AIsland.Links[LIndex] := Default(TIslandLink);
  AIsland.Links[LIndex].Target := ATarget;
  AIsland.Links[LIndex].Cue := AIsland.Spans[0];
  AIsland.Links[LIndex].Value := AValue;
  AIsland.Links[LIndex].Support := 16;
  AIsland.Links[LIndex].Stops := AStops;
end;

function OwnerGuardModel: TMuseIslands;
begin
  Result := nil;
  SetLength(Result, 6);
  Result[0].Id := 1;
  Result[0].Spans := ['A'];
  { FindSpan intentionally resolves B to island 6. The root proposal owns B
    through island 2, so following B through island 6 violates the owner lane. }
  Result[1].Id := 6;
  Result[1].Spans := ['B'];
  Result[2].Id := 2;
  Result[2].Spans := ['B'];
  Result[3].Id := 3;
  Result[3].Spans := ['D'];
  Result[4].Id := 4;
  Result[4].Spans := ['C'];
  Result[5].Id := 5;
  Result[5].Spans := ['E'];
  AddLink(Result[0], 2, 'B', 0);
  AddLink(Result[0], 3, 'D', 0);
  AddLink(Result[1], 4, 'C', 16);
  AddLink(Result[3], 5, 'E', 16);
end;

procedure CheckAbstentionAndRescue;
var
  LAbstain: TRankGuardRanker;
  LBase: TReplyGraph;
  LOptions: TGenerationOptions;
  LPolicy: TStopPolicy;
  LRanked: TReplyGraph;
  LRanker: TRankGuardRanker;
  LReader: TRankGuardReader;
  LTrace: TStopTrace;
begin
  LReader := TRankGuardReader.Create(Train(['AZ', 'AZ', 'AZ', 'AXY'], 1, 1));
  try
    LOptions := RankOptions;
    LBase := GenerateWithStopping(LReader, 'A', nil, LOptions,
      Default(TStopPolicy), LTrace);
    Check((LBase.Reason = grComplete) and (LBase.Output = 'Z'),
      'Rank guard requires the short high-mass baseline');

    LAbstain := TRankGuardRanker.Create('', 0);
    LPolicy := RankPolicy(LAbstain);
    LRanked := GenerateWithStopping(LReader, 'A', nil, LOptions, LPolicy, LTrace);
    Check((LRanked.Output = LBase.Output) and (LRanked.Reason = LBase.Reason),
      'Abstaining graph ranker changed generation');
    Check((LAbstain.Calls > 0) and (LRanked.Diagnostics.RankedPaths > 0),
      'Abstaining graph ranker was not observed');

    LRanker := TRankGuardRanker.Create('X', 4);
    LPolicy := RankPolicy(LRanker);
    LRanked := GenerateWithStopping(LReader, 'A', nil, LOptions, LPolicy, LTrace);
    Check((LRanked.Reason = grComplete) and (LRanked.Output = 'XY'),
      'Graph reward did not rescue the coherent live branch');
    Check((LRanker.Calls > 0) and (LRanked.Diagnostics.RankedPaths > 0),
      'Rescued branch did not produce ranking receipts');
  finally
    LReader.Free;
  end;
end;

procedure CheckOwnerConstraint;
var
  LOptions: TGenerationOptions;
  LPolicy: TStopPolicy;
  LRanked: TReplyGraph;
  LRanker: TRankGuardRanker;
  LReader: TRankGuardReader;
  LTrace: TStopTrace;
begin
  LReader := TRankGuardReader.Create(OwnerGuardModel);
  try
    LRanker := TRankGuardRanker.Create('B', 4);
    LPolicy := RankPolicy(LRanker);
    LOptions := RankOptions;
    LRanked := GenerateWithStopping(LReader, 'A', nil, LOptions, LPolicy, LTrace);
    Check((LRanked.Reason = grComplete) and (LRanked.Output = 'DE'),
      'Graph reward escaped the WFC owner constraint');
    Check(LRanked.Output <> 'BC',
      'Owner-incompatible high-reward graph was selected');
  finally
    LReader.Free;
  end;
end;

procedure CheckRankGuards;
begin
  CheckAbstentionAndRescue;
  CheckOwnerConstraint;
end;

end.
