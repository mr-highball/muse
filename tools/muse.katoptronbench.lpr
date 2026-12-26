(*
Copyright (c) 2026 mr-highball
SPDX-License-Identifier: LicenseRef-Muse-NC-1.0
Muse - noncommercial research and use with attribution.
Commercial use requires written permission. See LICENSE and NOTICE.md.
*)
program MuseKatoptronBench;

{$mode delphi}
{$H+}

uses
  Classes,
  Math,
  SysUtils,
  TypInfo,
  argo.store,
  muse.generation,
  muse.katoptron,
  muse.lynceus,
  muse.model,
  muse.termination,
  muse.themis,
  muse.themis.generation,
  muse.themis.graph,
  muse.themis.learning,
  muse.themis.links,
  muse.themis.stopping,
  muse.trust,
  muse.trust.store;

const
  PromptBytes = 256;
  SupportCapacity = 1 shl 22;

type
  TProbe = record
    Used: Boolean;
    Value: QWord;
  end;
  TSupport = array of TProbe;

function Locate(const AData: RawByteString; const AIndex: Integer;
  const ATable: TSupport; const AWidth: Integer): Integer;
var
  LKey: QWord;
  LValue: QWord;
begin
  LValue := 0;
  Move(AData[AIndex], LValue, AWidth);
  LKey := (LValue and $FFFFFFFF) * QWord(2654435761) xor
    ((LValue shr 32) * QWord(2246822519));
  Result := Integer((LKey shr 18) and (SupportCapacity - 1));
  while ATable[Result].Used and (ATable[Result].Value <> LValue) do
  begin
    Result := (Result + 1) and (SupportCapacity - 1);
  end;
end;

procedure Populate(var ATable: TSupport; const AData: RawByteString;
  const AWidth: Integer);
var
  LIndex: Integer;
  LSlot: Integer;
begin
  SetLength(ATable, SupportCapacity);
  for LIndex := 1 to Length(AData) - AWidth + 1 do
  begin
    LSlot := Locate(AData, LIndex, ATable, AWidth);
    ATable[LSlot].Used := True;
    Move(AData[LIndex], ATable[LSlot].Value, AWidth);
  end;
end;

function PrefixBytes(const AValue, AExpected: RawByteString): Integer;
begin
  Result := 0;
  while (Result < Length(AValue)) and (Result < Length(AExpected)) and
    (AValue[Result + 1] = AExpected[Result + 1]) do
  begin
    Inc(Result);
  end;
end;

function SupportedWindows(const AValue: RawByteString;
  const ATable: TSupport): Integer;
var
  LIndex: Integer;
begin
  Result := 0;
  for LIndex := 1 to Length(AValue) - 3 do
  begin
    Inc(Result, Ord(ATable[Locate(AValue, LIndex, ATable, 4)].Used));
  end;
end;

function JoinedWindows(const APrompt, AOutput: RawByteString;
  const ALong: TSupport): Integer;
var
  LCue: RawByteString;
  LIndex: Integer;
begin
  Result := 0;
  LCue := Copy(APrompt, Length(APrompt) - 6, 7) + AOutput;
  for LIndex := 1 to Length(AOutput) do
  begin
    Inc(Result, Ord(ALong[Locate(LCue, LIndex, ALong, 8)].Used));
  end;
end;

function RepeatedWindows(const AValue: RawByteString): Integer;
var
  LIndex: Integer;
  LOther: Integer;
begin
  Result := 0;
  for LIndex := 1 to Length(AValue) - 3 do
  begin
    for LOther := 1 to LIndex - 1 do
    begin
      if CompareByte(AValue[LIndex], AValue[LOther], 4) = 0 then
      begin
        Inc(Result);
        Break;
      end;
    end;
  end;
end;

procedure WriteRow(var AFile: TextFile; const AId: Integer;
  const AMode: String; const APrompt, AExpected: RawByteString;
  const AReply: TReplyGraph; const ATable, ALong: TSupport;
  const AFirstMs, AReflectMs, APasses, AReopened, AEditDistance,
  ATargetTop1, ATargetTop12: Integer);
begin
  WriteLn(AFile, AId, #9, AMode, #9, ThemisHex(APrompt), #9,
    ThemisHex(AReply.Output), #9, ThemisHex(AExpected), #9,
    GetEnumName(TypeInfo(TGenerationReason), Ord(AReply.Reason)), #9,
    PrefixBytes(AReply.Output, AExpected), #9,
    Max(0, Length(AReply.Output) - 3), #9,
    SupportedWindows(AReply.Output, ATable), #9,
    JoinedWindows(APrompt, AReply.Output, ALong), #9,
    RepeatedWindows(AReply.Output), #9, AReply.Diagnostics.RankedPaths, #9,
    AReply.Diagnostics.RankReward:0:7, #9, AFirstMs, #9, AReflectMs, #9,
    APasses, #9, AReopened, #9, AEditDistance, #9, ATargetTop1, #9,
    ATargetTop12);
end;

procedure TargetCoverage(const AGraph: TThemisGraph; const ALinks: TThemisLinks;
  const APrompt, AExpected: RawByteString; out ATop1, ATop12: Integer);
var
  LChoice: TThemisChoice;
  LChoices: TThemisChoices;
  LContext: RawByteString;
  LIndex: Integer;
  LPosition: Integer;
begin
  ATop1 := 0;
  ATop12 := 0;
  for LIndex := 1 to Length(AExpected) do
  begin
    LContext := APrompt + Copy(AExpected, 1, LIndex - 1);
    LChoices := ALinks.Choices(LContext, AGraph.Choices(LContext, True), True);
    LPosition := 0;
    for LChoice in LChoices do
    begin
      Inc(LPosition);
      if LChoice.Value = Byte(AExpected[LIndex]) then
      begin
        Inc(ATop12);
        Inc(ATop1, Ord(LPosition = 1));
        Break;
      end;
    end;
  end;
end;

function EditDistance(const ABefore, AAfter: RawByteString): Integer;
var
  LAbove: array[0..ThemisMaxExtent] of Integer;
  LCurrent: array[0..ThemisMaxExtent] of Integer;
  LIndex: Integer;
  LOther: Integer;
begin
  if (Length(ABefore) > ThemisMaxExtent) or
      (Length(AAfter) > ThemisMaxExtent) then
  begin
    raise ERangeError.Create('Reflection output exceeds edit-distance bound');
  end;
  for LOther := 0 to Length(AAfter) do
  begin
    LAbove[LOther] := LOther;
  end;
  for LIndex := 1 to Length(ABefore) do
  begin
    LCurrent[0] := LIndex;
    for LOther := 1 to Length(AAfter) do
    begin
      LCurrent[LOther] := Min(Min(LAbove[LOther] + 1,
        LCurrent[LOther - 1] + 1), LAbove[LOther - 1] +
        Ord(ABefore[LIndex] <> AAfter[LOther]));
    end;
    for LOther := 0 to Length(AAfter) do
    begin
      LAbove[LOther] := LCurrent[LOther];
    end;
  end;
  Result := LAbove[Length(AAfter)];
end;

function FirstChangedOffset(const ABefore, AAfter: RawByteString): Integer;
begin
  Result := 1;
  while (Result <= Length(ABefore)) and (Result <= Length(AAfter)) and
      (ABefore[Result] = AAfter[Result]) do
  begin
    Inc(Result);
  end;
  if (Result > Length(ABefore)) and (Result > Length(AAfter)) then
  begin
    Result := 0;
  end;
end;

procedure LogPasses(const AId: Integer; const ATrace: TKatoptronTrace);
var
  LIndex: Integer;
  LPass: TKatoptronPass;
  LCell: TOutputIsland;
begin
  for LIndex := 0 to High(ATrace.Passes) do
  begin
    LPass := ATrace.Passes[LIndex];
    WriteLn('katoptron id=', AId, ' pass=', LIndex + 1,
      ' inspector=', ATrace.Inspector, ' limit=', LPass.CellLimit,
      ' selected=', LPass.Selected, ' energy_before=', LPass.Energy.EnergyBefore:0:5,
      ' cost=', LPass.Energy.Cost:0:5, ' recharge=', LPass.Energy.Recharge:0:5,
      ' decay=', LPass.Energy.Decay:0:5, ' energy_after=', LPass.Energy.EnergyAfter:0:5,
      ' input_links=', LPass.InputLinks, ' island_links=', LPass.IslandLinks,
      ' cloud_links=', LPass.CloudLinks, ' remote_pairs=', LPass.RemotePairs,
      ' feedback_regions=', LPass.FeedbackRegions,
      ' sites=', LPass.Sites, ' candidates=', LPass.Candidates,
      ' changed=', LPass.Changed, ' accepted=', Ord(LPass.Accepted),
      ' before_score=', LPass.ScoreBefore:0:7,
      ' after_score=', LPass.ScoreAfter:0:7,
      ' before_bytes=', Length(LPass.Before),
      ' proposed_bytes=', Length(LPass.Proposed),
      ' after_bytes=', Length(LPass.After),
      ' edit_distance=', EditDistance(LPass.Before, LPass.After),
      ' first_changed_offset=', FirstChangedOffset(LPass.Before, LPass.After));
    Write('katoptron-cells id=', AId, ' pass=', LIndex + 1, ' spans=');
    for LCell in LPass.Layout do
    begin
      if LCell.Selected then
      begin
        Write(' ', LCell.First, '+', LCell.Width);
      end;
    end;
    WriteLn;
    WriteLn('katoptron-raw id=', AId, ' pass=', LIndex + 1,
      ' before_hex=', ThemisHex(LPass.Before),
      ' proposed_hex=', ThemisHex(LPass.Proposed),
      ' after_hex=', ThemisHex(LPass.After));
  end;
end;

procedure Run;
var
  LAtlas: TArgoStore;
  LData: RawByteString;
  LExpected: RawByteString;
  LFile: TextFile;
  LFirst: TReplyGraph;
  LFirstMs: Integer;
  LGraph: TThemisGraph;
  LIndex: Integer;
  LJudge: TThemis;
  LLinks: TThemisLinks;
  LOptions: TGenerationOptions;
  LPasses: Integer;
  LInspector: TInspectorClass;
  LPolicy: TStopPolicy;
  LPosition: Integer;
  LPrompt: RawByteString;
  LReflectMs: Integer;
  LReflected: TReplyGraph;
  LRows: Integer;
  LSelected: TStopTrace;
  LSize: Integer;
  LSource: TFileStream;
  LStart: Integer;
  LStopping: TThemisStopping;
  LSupport: TSupport;
  LLong: TSupport;
  LTargetTop1: Integer;
  LTargetTop12: Integer;
  LTick: QWord;
  LTrace: TKatoptronTrace;
  LTrust: ITrustGraph;
  LUnused: TStopTrace;
  LExtent: Integer;
begin
  if (ParamCount < 9) or (ParamCount > 10) then
  begin
    WriteLn('muse.katoptronbench BASE ATLAS_ROOT REVISION TRUST_OR_DASH ',
      'DEV ROWS EXTENT PASSES NEW.tsv [INSPECTOR]');
    Exit;
  end;
  if ParamCount = 10 then
  begin
    LInspector := InspectorByName(ParamStr(10));
  end
  else
  begin
    LInspector := InspectorByName(DefaultInspector);
  end;
  LRows := StrToInt(ParamStr(6));
  LExtent := StrToInt(ParamStr(7));
  LPasses := StrToInt(ParamStr(8));
  if (LRows < 1) or (LRows > 4096) or (LExtent < 1) or
    (LExtent > ThemisMaxExtent) or (LPasses < 0) or (LPasses > MaximumReflectionPasses) or
    FileExists(ParamStr(9)) then
  begin
    raise EArgumentException.Create(
      'Choose 1..4096 rows, 1..512 bytes, 0..8 passes and a new report');
  end;
  LSource := TFileStream.Create(ParamStr(5), fmOpenRead or fmShareDenyWrite);
  try
    if (LSource.Size < 1024) or (LSource.Size > 5000000) then
    begin
      raise EArgumentException.Create('Use an independent 1 KB..5 MB slice');
    end;
    SetLength(LData, LSource.Size);
    LSource.ReadBuffer(LData[1], Length(LData));
  finally
    LSource.Free;
  end;
  LSize := Length(LData) div 2;
  if LRows > LSize div (PromptBytes + LExtent) then
  begin
    raise EArgumentException.Create('Too many rows for disjoint prompt windows');
  end;
  Populate(LSupport, Copy(LData, LSize + 1, MaxInt), 4);
  Populate(LLong, Copy(LData, LSize + 1, MaxInt), 8);
  LJudge := TThemis.Load(ParamStr(1) + '.profile');
  try
    LGraph := TThemisGraph.Open(ParamStr(1) + '.graph', LJudge.Identity);
    try
      LLinks := TThemisLinks.Open(ParamStr(1) + '.links', LGraph.SourceHash);
      try
        LAtlas := TArgoStore.Create(ParamStr(2), ParamStr(3), 64);
        try
          if LAtlas.OpenStatus <> rsReady then
          begin
            raise EReadError.Create(LAtlas.LastError);
          end;
          LOptions := DefaultGenerationOptions;
          LOptions.MaxRounds := LExtent;
          LOptions.MaxBytes := LExtent;
          LPolicy := DefaultGenerationPolicy(LAtlas, LOptions);
          if ParamStr(4) <> '-' then
          begin
            LTrust := OpenTrustGraph(ParamStr(4));
            CheckTrustRevision(LTrust, LAtlas.ModelId, LAtlas.Revision);
            LPolicy.Trust := LTrust;
          end;
          AssignFile(LFile, ParamStr(9));
          Rewrite(LFile);
          try
            WriteLn(LFile, 'id'#9'mode'#9'prompt_hex'#9'output_hex'#9,
              'expected_hex'#9'reason'#9'prefix'#9'windows'#9'supported'#9,
              'joined8'#9'repeated'#9'paths'#9'reward'#9'first_ms'#9,
              'reflect_ms'#9'passes'#9'reopened'#9'edit_distance'#9,
              'target_top1'#9'target_top12');
            for LIndex := 0 to LRows - 1 do
            begin
              LStart := 1 + (Int64(LIndex) * LSize) div LRows;
              LPosition := EnsureRange((LSize div LRows - 80) div 2 + 32 -
                PromptBytes, 0, LSize div LRows - PromptBytes - LExtent);
              Inc(LStart, LPosition);
              LPrompt := Copy(LData, LStart, PromptBytes);
              LExpected := Copy(LData, LStart + PromptBytes, LExtent);
              LLinks.Activate(LPrompt, nil);
              LStopping := TThemisStopping.Create(LAtlas, LOptions, LPolicy);
              try
                LTick := GetTickCount64;
                LFirst := ContinueThemis(LJudge, LGraph, LPrompt, nil, LExtent,
                  42, tmCombined, True, 1.0, LLinks, True,
                  LOptions.MaxBacktracks, LStopping);
                LFirstMs := GetTickCount64 - LTick;
                LTick := GetTickCount64;
                LReflected := ReflectThemis(LJudge, LGraph, LLinks, LPrompt,
                  nil, LOptions, LFirst, LStopping, LPasses, LTrace,
                  LSelected, LInspector);
                LReflectMs := GetTickCount64 - LTick;
                { Replay the reference only after both predictions and their
                  timings. It may page new witnesses into the shared link
                  cache and must never influence either measured arm. }
                TargetCoverage(LGraph, LLinks, LPrompt, LExpected,
                  LTargetTop1, LTargetTop12);
                WriteRow(LFile, LIndex, 'calibrated', LPrompt, LExpected,
                  LFirst, LSupport, LLong, LFirstMs, 0, 0, 0, 0,
                  LTargetTop1, LTargetTop12);
                WriteRow(LFile, LIndex, 'katoptron', LPrompt, LExpected,
                  LReflected, LSupport, LLong, LFirstMs, LReflectMs,
                  Length(LTrace.Passes), LTrace.Reopened,
                  EditDistance(LFirst.Output, LReflected.Output),
                  LTargetTop1, LTargetTop12);
                if Length(LSelected.Steps) <> Length(LReflected.Output) then
                begin
                  raise EInvalidOpException.Create('Selected stopping trace length mismatch');
                end;
                LogPasses(LIndex, LTrace);
                WriteLn('katoptron-summary id=', LIndex,
                  ' first_ms=', LFirstMs, ' reflect_ms=', LReflectMs,
                  ' before_bytes=', Length(LFirst.Output),
                  ' after_bytes=', Length(LReflected.Output),
                  ' edit_distance=', EditDistance(LFirst.Output,
                  LReflected.Output),
                  ' first_changed_offset=', FirstChangedOffset(LFirst.Output,
                  LReflected.Output),
                  ' prefix_before=', PrefixBytes(LFirst.Output, LExpected),
                  ' prefix_after=', PrefixBytes(LReflected.Output, LExpected),
                  ' passes=', Length(LTrace.Passes),
                  ' reopened=', LTrace.Reopened,
                  ' reason=', GetEnumName(TypeInfo(TReflectionReason), Ord(LTrace.Reason)),
                  ' target_top1=', LTargetTop1,
                  ' target_top12=', LTargetTop12,
                  ' selected_steps=', Length(LSelected.Steps));
                Flush(Output);
                LUnused := LStopping.Trace;
                if Length(LUnused.Steps) <> Length(LFirst.Output) then
                begin
                  raise EInvalidOpException.Create(
                    'Reflection mutated the original stopping trace');
                end;
              finally
                LStopping.Free;
              end;
              Flush(LFile);
            end;
          finally
            CloseFile(LFile);
          end;
        finally
          LAtlas.Free;
        end;
      finally
        LLinks.Free;
      end;
    finally
      LGraph.Free;
    end;
  finally
    LJudge.Free;
  end;
end;

begin
  try
    Run;
  except
    on LError: Exception do
    begin
      WriteLn(StdErr, 'muse.katoptronbench: ', LError.Message);
      Halt(1);
    end;
  end;
end.
