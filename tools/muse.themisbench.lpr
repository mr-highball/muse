(*
Copyright (c) 2026 mr-highball
SPDX-License-Identifier: LicenseRef-Muse-NC-1.0
Muse - noncommercial research and use with attribution.
Commercial use requires written permission. See LICENSE and NOTICE.md.
*)
program MuseThemisBench;

{$mode delphi}
{$H+}

uses
  Classes,
  Math,
  SysUtils,
  TypInfo,
  argo.store,
  muse.model,
  muse.generation,
  muse.rank,
  muse.termination,
  muse.themis,
  muse.themis.graph,
  muse.themis.learning,
  muse.themis.generation;

const
  CLabels: array[TThemisMode] of String = ('raw', 'reinforced', 'ranked', 'combined');
  CCapacity = 1 shl 22;

type
  TProbe = record
    Used: Boolean;
    Value: QWord;
  end;
  TSupport = array of TProbe;
  TOutputs = array of RawByteString;
  TTotals = record
    Cases: Integer;
    Bytes: Int64;
    Prefix: Int64;
    Windows: Int64;
    Supported: Int64;
    Repeated: Int64;
    Joined: Int64;
    Changed: Integer;
    Complete: Integer;
  end;

function Locate(const AData: RawByteString; const AIndex: Integer;
  const ATable: TSupport; const AWidth: Integer): Integer;
var
  LValue: QWord;
  LKey: QWord;
begin
  LValue := 0;
  Move(AData[AIndex], LValue, AWidth);
  LKey := (LValue and $FFFFFFFF) * QWord(2654435761) xor
    ((LValue shr 32) * QWord(2246822519));
  Result := Integer((LKey shr 18) and (CCapacity - 1));
  while ATable[Result].Used and (ATable[Result].Value <> LValue) do
  begin
    Result := (Result + 1) and (CCapacity - 1);
  end;
end;

procedure Populate(var ATable: TSupport; const AWitness: RawByteString;
  const AWidth: Integer);
var
  LIndex: Integer;
  LSlot: Integer;
begin
  SetLength(ATable, CCapacity);
  for LIndex := 1 to Length(AWitness) - AWidth + 1 do
  begin
    LSlot := Locate(AWitness, LIndex, ATable, AWidth);
    ATable[LSlot].Used := True;
    Move(AWitness[LIndex], ATable[LSlot].Value, AWidth);
  end;
end;

procedure Measure(var ATotals: TTotals; var AFile: TextFile; const AId: Integer;
  const AMode: String; const APrompt, AExpected, ABaseline: RawByteString;
  const AReply: TReplyGraph; const ATable, ALong: TSupport);
var
  LIndex: Integer;
  LEcho: Integer;
  LJoined: Integer;
  LCue: RawByteString;
  LHits: Integer;
  LOther: Integer;
  LPrefix: Integer;
  LValue: RawByteString;
  LWindows: Integer;
begin
  LPrefix := 0;
  LHits := 0;
  LEcho := 0;
  LValue := AReply.Output;
  while (LPrefix < Length(LValue)) and (LPrefix < Length(AExpected)) and
    (LValue[LPrefix + 1] = AExpected[LPrefix + 1]) do
  begin
    Inc(LPrefix);
  end;
  LCue := Copy(APrompt, Length(APrompt) - 6, 7) + LValue;
  LJoined := 0;
  for LIndex := 1 to Length(LValue) do
  begin
    Inc(LJoined, Ord(ALong[Locate(LCue, LIndex, ALong, 8)].Used));
  end;
  LWindows := Max(0, Length(LValue) - 3);
  for LIndex := 1 to LWindows do
  begin
    Inc(LHits, Ord(ATable[Locate(LValue, LIndex, ATable, 4)].Used));
    for LOther := 1 to LIndex - 1 do
    begin
      if CompareByte(LValue[LIndex], LValue[LOther], 4) = 0 then
      begin
        Inc(LEcho);
        Break;
      end;
    end;
  end;
  Inc(ATotals.Joined, LJoined);
  Inc(ATotals.Cases);
  Inc(ATotals.Bytes, Length(LValue));
  Inc(ATotals.Prefix, LPrefix);
  Inc(ATotals.Supported, LHits);
  Inc(ATotals.Windows, LWindows);
  Inc(ATotals.Repeated, LEcho);
  Inc(ATotals.Changed, Ord(LValue <> ABaseline));
  Inc(ATotals.Complete, Ord(AReply.HasCandidate and (AReply.Reason = grComplete)));
  WriteLn(AFile, AId, #9, AMode, #9, ThemisHex(APrompt), #9, ThemisHex(LValue),
    #9, ThemisHex(AExpected), #9, GetEnumName(TypeInfo(TGenerationReason),
    Ord(AReply.Reason)), #9, LPrefix, #9, LWindows, #9, LHits, #9, LJoined, #9, LEcho, #9,
    AReply.Diagnostics.RankedPaths, #9, AReply.Diagnostics.RankReward:0:7);
end;

{ Whole-output novelty can hide a phrase shared by many different
  prompts. Compare exact 16-byte spans across rows within one arm,
  after generation. Count every affected window in both directions. }
procedure SharedSpans(const AName: String; const AOutputs: TOutputs);
const
  CSpan = 16;
var
  LWindows: TStringList;
  LIndex: Integer;
  LStart: Integer;
  LNext: Integer;
  LRow: Integer;
  LCount: Integer;
  LShared: Integer;
  LAffected: array of Boolean;
  LMultiple: Boolean;
begin
  SetLength(LAffected, Length(AOutputs));
  LWindows := TStringList.Create;
  try
    LWindows.CaseSensitive := True;
    for LRow := 0 to High(AOutputs) do
    begin
      for LIndex := 1 to Length(AOutputs[LRow]) - CSpan + 1 do
      begin
        LWindows.AddObject(ThemisHex(Copy(AOutputs[LRow], LIndex, CSpan)),
          TObject(PtrInt(LRow)));
      end;
    end;
    LWindows.Sort;
    LStart := 0;
    LShared := 0;
    LCount := 0;
    while LStart < LWindows.Count do
    begin
      LMultiple := False;
      LNext := LStart + 1;
      while (LNext < LWindows.Count) and (LWindows[LNext] = LWindows[LStart]) do
      begin
        if LWindows.Objects[LNext] <> LWindows.Objects[LStart] then
        begin
          LMultiple := True;
        end;
        Inc(LNext);
      end;
      if LMultiple then
      begin
        Inc(LShared, LNext - LStart);
        for LIndex := LStart to LNext - 1 do
        begin
          LRow := PtrInt(LWindows.Objects[LIndex]);
          if not LAffected[LRow] then
          begin
            LAffected[LRow] := True;
            Inc(LCount);
          end;
        end;
      end;
      LStart := LNext;
    end;
    WriteLn(AName, ' shared_16gram=', LShared, '/', LWindows.Count,
      ' affected_rows=', LCount, '/', Length(AOutputs));
  finally
    LWindows.Free;
  end;
end;

procedure Summary(const AName: String; const AStats: TTotals);
begin
  WriteLn(AName, ' rows=', AStats.Cases, ' bytes=', AStats.Bytes,
    ' matched_prefix=', AStats.Prefix, ' independent_4gram=', AStats.Supported,
    '/', AStats.Windows, ' independent_8gram=', AStats.Joined, '/', AStats.Bytes,
    ' repeated_4gram=', AStats.Repeated, '/', AStats.Windows,
    ' changed=', AStats.Changed, ' complete=', AStats.Complete);
end;

function Visible(const AData: RawByteString): String;
var
  LByte: AnsiChar;
begin
  Result := '';
  for LByte in AData do
  begin
    if (Byte(LByte) >= 32) and (Byte(LByte) <= 126) then
    begin
      Result := Result + LByte;
    end
    else
    begin
      Result := Result + '\x' + IntToHex(Byte(LByte), 2);
    end;
  end;
end;

procedure Run(const AJudge: TThemis; const AGraph: TThemisGraph;
  const AExposureWeight: Double; const AMidpoint: Boolean);
var
  LAtlas: TArgoStore;
  LBase: RawByteString;
  LData: RawByteString;
  LExpected: RawByteString;
  LExtent: Integer;
  LFile: TextFile;
  LIndex: Integer;
  LMode: TThemisMode;
  LOptions: TGenerationOptions;
  LAvailable: Integer;
  LChoice: TThemisChoice;
  LChoices: TThemisChoices;
  LByte: Integer;
  LPolicy: TStopPolicy;
  LPrompt: RawByteString;
  LRank: IGraphRanker;
  LReply: TReplyGraph;
  LRows: Integer;
  LSource: TFileStream;
  LStart: Integer;
  LStats: array[TThemisMode] of TTotals;
  LOutputs: array[TThemisMode] of TOutputs;
  LSupport: TSupport;
  LLong: TSupport;
  LTrace: TStopTrace;
  LSize: Integer;
  LUseAtlas: Boolean;
  LLabel: String;
begin
  LAtlas := nil;
  LAvailable := 0;
  LUseAtlas := ParamStr(1) = 'argo';
  LRows := StrToInt(ParamStr(5));
  LExtent := StrToInt(ParamStr(6));
  if (LRows < 1) or (LRows > 4096) or (LExtent < 1) or (LExtent > 128) or
    FileExists(ParamStr(7)) then
  begin
    raise EArgumentException.Create('Choose 1..4096 rows, 1..128 bytes and a new report');
  end;
  LSource := TFileStream.Create(ParamStr(4), fmOpenRead or fmShareDenyWrite);
  try
    if (LSource.Size < 1024) or (LSource.Size > 5000000) then
    begin
      raise EArgumentException.Create('Use an independent development slice of 1024..5000000 bytes');
    end;
    SetLength(LData, LSource.Size);
    LSource.ReadBuffer(LData[1], Length(LData));
  finally
    LSource.Free;
  end;
  LSize := Length(LData) div 2;
  if LRows > LSize div (32 + LExtent) then
  begin
    raise EArgumentException.Create('Too many rows for disjoint prompt windows');
  end;
  Populate(LSupport, Copy(LData, LSize + 1, MaxInt), 4);
  Populate(LLong, Copy(LData, LSize + 1, MaxInt), 8);
  LOptions := DefaultGenerationOptions;
  LOptions.MaxRounds := LExtent;
  LOptions.MaxBytes := LExtent;
  FillChar(LStats, SizeOf(LStats), 0);
  for LMode := Low(TThemisMode) to High(TThemisMode) do
  begin
    SetLength(LOutputs[LMode], LRows);
  end;
  try
    if LUseAtlas then
    begin
      LAtlas := TArgoStore.Create(ParamStr(8), ParamStr(9));
      if LAtlas.OpenStatus <> rsReady then
      begin
        raise EReadError.Create(LAtlas.LastError);
      end;
      LRank := OpenThemisRanker(ParamStr(2), ParamStr(3), LAtlas.ModelId, LAtlas.Revision);
    end;
    AssignFile(LFile, ParamStr(7));
    Rewrite(LFile);
    try
      WriteLn(LFile, 'id'#9'mode'#9'prompt_hex'#9'output_hex'#9'expected_hex'#9'reason'#9,
        'prefix'#9'windows'#9'supported'#9'joined8'#9'repeated'#9'paths'#9'reward');
      for LIndex := 0 to LRows - 1 do
      begin
        LStart := 1 + (Int64(LIndex) * LSize) div LRows;
        if AMidpoint then
        begin
          Inc(LStart, Max(0, LSize div LRows - 32 - LExtent) div 2);
        end;
        LPrompt := Copy(LData, LStart, 32);
        LExpected := Copy(LData, LStart + 32, LExtent);
        LBase := '';
        for LMode := Low(TThemisMode) to High(TThemisMode) do
        begin
          LLabel := CLabels[LMode];
          if LUseAtlas then
          begin
            if not (LMode in [tmRaw, tmCombined]) then
            begin
              Continue;
            end;
            LLabel := 'argo-' + LLabel;
            LPolicy := DefaultGenerationPolicy(LAtlas, LOptions);
            LPolicy.GraphRanker := nil;
            if LMode = tmCombined then
            begin
              LPolicy.GraphRanker := LRank;
            end;
            LReply := GenerateWithStopping(LAtlas, LPrompt, nil, LOptions, LPolicy, LTrace);
          end
          else
          begin
            LReply := ContinueThemis(AJudge, AGraph, LPrompt, nil, LExtent, 42, LMode,
              ParamStr(1) = 'adaptive', AExposureWeight);
          end;
          if LMode = tmRaw then
          begin
            LBase := LReply.Output;
          end;
          LOutputs[LMode][LIndex] := LReply.Output;
          Measure(LStats[LMode], LFile, LIndex, LLabel, LPrompt, LExpected, LBase,
            LReply, LSupport, LLong);
          if (LIndex < 4) and (LMode = tmCombined) then
          begin
            WriteLn(LIndex, ' prompt=[', Visible(LPrompt), '] baseline=[', Visible(LBase),
              '] combined=[', Visible(LReply.Output), ']');
          end;
        end;
        Flush(LFile);
        { Only after all arms generated independently, replay the true
          prefixes to measure the maximum next-byte coverage of the
          stored graph. Never feed this replay into the judge or beam. }
        if not LUseAtlas then
        begin
          for LByte := 1 to Length(LExpected) do
          begin
            LChoices := AGraph.Choices(LPrompt + Copy(LExpected, 1, LByte - 1), False);
            for LChoice in LChoices do
            begin
              if LChoice.Value = Byte(LExpected[LByte]) then
              begin
                Inc(LAvailable);
                Break;
              end;
            end;
          end;
        end;
      end;
    finally
      CloseFile(LFile);
    end;
  finally
    LAtlas.Free;
  end;
  if not LUseAtlas then
  begin
    WriteLn('true_context_coverage=', LAvailable, '/', LRows * LExtent);
  end;
  for LMode := Low(TThemisMode) to High(TThemisMode) do
  begin
    if LStats[LMode].Cases > 0 then
    begin
      Summary(CLabels[LMode], LStats[LMode]);
      SharedSpans(CLabels[LMode], LOutputs[LMode]);
    end;
  end;
end;

procedure Main;
var
  LGraph: TThemisGraph;
  LJudge: TThemis;
  LReply: TReplyGraph;
  LStart: QWord;
  LArguments: Integer;
  LMidpoint: Boolean;
  LExposureWeight: Double;
begin
  LArguments := ParamCount;
  LMidpoint := False;
  LExposureWeight := 1.0;
  while LArguments > 0 do
  begin
    if (ParamStr(LArguments) = '--midpoint') and not LMidpoint and
      (ParamStr(1) <> 'sample') then
    begin
      LMidpoint := True;
    end
    else if (ParamStr(LArguments) = '--strong-discount') and
      (LExposureWeight = 1.0) and (ParamStr(1) <> 'argo') then
    begin
      LExposureWeight := 2.5;
    end
    else
    begin
      Break;
    end;
    Dec(LArguments);
  end;
  if not (((ParamStr(1) = 'sample') and (LArguments = 5)) or
    (((ParamStr(1) = 'run') or (ParamStr(1) = 'adaptive')) and (LArguments = 7)) or
    ((ParamStr(1) = 'argo') and (LArguments = 9))) then
  begin
    WriteLn('muse.themisbench sample PROFILE GRAPH PROMPT_HEX EXTENT [--strong-discount]');
    WriteLn('muse.themisbench run|adaptive PROFILE GRAPH DEVELOPMENT ROWS EXTENT NEW.tsv [--midpoint] [--strong-discount]');
    WriteLn('muse.themisbench argo PROFILE GRAPH DEVELOPMENT ROWS EXTENT NEW.tsv ARGO_ROOT REVISION [--midpoint]');
    if ParamCount > 0 then
    begin
      raise EArgumentException.Create('Invalid benchmark arguments');
    end;
    Exit;
  end;
  LStart := GetTickCount64;
  LJudge := TThemis.Load(ParamStr(2));
  try
    LGraph := TThemisGraph.Open(ParamStr(3), LJudge.Identity);
    try
      WriteLn('frozen=', LJudge.Identity, ' graph_source=', LGraph.SourceHash);
      if ParamStr(1) = 'sample' then
      begin
        LReply := ContinueThemis(LJudge, LGraph, ThemisBytes(ParamStr(4)), nil,
          StrToInt(ParamStr(5)), 42, tmCombined, False, LExposureWeight);
        WriteLn('output_hex=', ThemisHex(LReply.Output), ' text=[', Visible(LReply.Output),
          '] ranked=', LReply.Diagnostics.RankedPaths, ' reason=', LReply.Reason);
      end
      else
      begin
        if ParamStr(1) <> 'argo' then
        begin
          WriteLn('exposure_weight=', LExposureWeight:0:1, ' midpoint=', LMidpoint);
        end;
        Run(LJudge, LGraph, LExposureWeight, LMidpoint);
      end;
      WriteLn('pages=', LGraph.PageReads, ' elapsed_ms=', GetTickCount64 - LStart);
    finally
      LGraph.Free;
    end;
  finally
    LJudge.Free;
  end;
end;

begin
  try
    Main;
  except
    on LError: Exception do
    begin
      WriteLn(StdErr, LError.Message);
      Halt(1);
    end;
  end;
end.
