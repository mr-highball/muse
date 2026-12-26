(*
Copyright (c) 2026 mr-highball
SPDX-License-Identifier: LicenseRef-Muse-NC-1.0
Muse - noncommercial research and use with attribution.
Commercial use requires written permission. See LICENSE and NOTICE.md.
*)
unit muse.themis.learning;

{$mode delphi}
{$H+}

interface

uses
  muse.themis,
  muse.themis.graph;

type
  TThemisProgress = procedure(const ADone, ATotal: Int64);
  TThemisProgressMethod = procedure(const ADone, ATotal: Int64) of object;
  TThemisStats = record
    SourceHash: String;
    Observed: Int64;
    Reinforced: Int64;
    FollowerLoss: Int64;
    Windows: Int64;
    Wins: Integer;
    Ties: Integer;
    Trials: Integer;
    Known: Integer;
    HeldWins: Integer;
    HeldTies: Integer;
    HeldTrials: Integer;
  end;

function PretrainThemis(const ASource: String; const ABytes: Int64;
  const APairs: Integer; const AKnown: String; out AStats: TThemisStats;
  const AExamples: Boolean = False): TThemis;
procedure LearnThemis(const ASource: String; const ABytes: Int64;
  const AJudge: TThemis; const ABits: Integer; const AOutput: String;
  out AStats: TThemisStats; const AProgress: TThemisProgress = nil;
  const AOnProgress: TThemisProgressMethod = nil);
function ThemisHex(const AValue: RawByteString): String;
function ThemisBytes(const AValue: String): RawByteString;

implementation

uses
  Classes,
  SysUtils,
  Math,
  fpsha256,
  muse.model,
  muse.rank,
  muse.themis.types,
  muse.themis.examples;

function ThemisHex(const AValue: RawByteString): String;
const
  CDigits: String = '0123456789ABCDEF';
var
  LIndex: Integer;
begin
  if AValue = '' then
  begin
    Exit('-');
  end;
  SetLength(Result, 2 * Length(AValue));
  for LIndex := 1 to Length(AValue) do
  begin
    Result[2 * LIndex - 1] := CDigits[1 + (Byte(AValue[LIndex]) shr 4)];
    Result[2 * LIndex] := CDigits[1 + (Byte(AValue[LIndex]) and 15)];
  end;
end;

function ThemisBytes(const AValue: String): RawByteString;
var
  LIndex: Integer;

  function Nibble(const AChar: Char): Integer;
  begin
    case AChar of
      '0'..'9': Result := Ord(AChar) - Ord('0');
      'A'..'F': Result := Ord(AChar) - Ord('A') + 10;
      'a'..'f': Result := Ord(AChar) - Ord('a') + 10;
    else
      raise EArgumentException.Create('Invalid Themis hex byte');
    end;
  end;

begin
  if AValue = '-' then
  begin
    Exit('');
  end;
  if (AValue = '') or Odd(Length(AValue)) then
  begin
    raise EArgumentException.Create('Expected even hex or -');
  end;
  SetLength(Result, Length(AValue) div 2);
  for LIndex := 1 to Length(Result) do
  begin
    Result[LIndex] := AnsiChar(16 * Nibble(AValue[LIndex * 2 - 1]) +
      Nibble(AValue[LIndex * 2]));
  end;
end;

procedure Trial(const AJudge: TThemis; const AGraph: TThemisGraph;
  const APrompt: RawByteString; const AHistory: TMuseSpans;
  const AGood, ABad: RawByteString; const ATerminal: Boolean;
  var AWins, ATies, ATrials: Integer);
var
  LGood: TThemisVotes;
  LBad: TThemisVotes;
  LMargin: Double;
begin
  if AGood = ABad then
  begin
    Exit;
  end;
  LGood := AJudge.Votes(AGraph.Frame(APrompt, AHistory, BytePath(AGood), ATerminal));
  LBad := AJudge.Votes(AGraph.Frame(APrompt, AHistory, BytePath(ABad), ATerminal));
  LMargin := AJudge.Compare(LGood, LBad);
  Inc(AWins, Ord(LMargin > 1e-10));
  Inc(ATies, Ord(Abs(LMargin) <= 1e-10));
  Inc(ATrials);
  if not AJudge.Frozen then
  begin
    AJudge.Prefer(LGood, LBad);
  end;
end;

procedure KnownPairs(const AJudge: TThemis; const AGraph: TThemisGraph;
  const AFile: String; var AStats: TThemisStats);
var
  LFile: TextFile;
  LRow: String;
  LFields: TStringList;
  LPrompt: RawByteString;
  LHistory: TMuseSpans;
  LGood: RawByteString;
  LBad: RawByteString;
begin
  LFields := TStringList.Create;
  try
    LFields.Delimiter := #9;
    LFields.StrictDelimiter := True;
    AssignFile(LFile, AFile);
    Reset(LFile);
    try
      ReadLn(LFile, LRow);
      if LRow <> 'prompt_hex'#9'history_hex'#9'preferred_hex'#9'rejected_hex' then
      begin
        raise EReadError.Create('Unexpected Themis preference header');
      end;
      while not Eof(LFile) do
      begin
        ReadLn(LFile, LRow);
        LFields.DelimitedText := LRow;
        if (Length(LRow) > 1048576) or (LFields.Count <> 4) then
        begin
          raise EReadError.Create('Malformed Themis preference');
        end;
        LPrompt := ThemisBytes(LFields[0]);
        LHistory := nil;
        if LFields[1] <> '-' then
        begin
          LHistory := [ThemisBytes(LFields[1])];
        end;
        LGood := ThemisBytes(LFields[2]);
        LBad := ThemisBytes(LFields[3]);
        if LGood = LBad then
        begin
          raise EReadError.Create('Identical Themis preference candidates');
        end;
        Trial(AJudge, AGraph, LPrompt, LHistory, LGood, LBad, True,
          AStats.Wins, AStats.Ties, AStats.Trials);
        AGraph.Relations.Observe(LPrompt, LHistory, LGood);
        Inc(AStats.Known);
      end;
    finally
      CloseFile(LFile);
    end;
  finally
    LFields.Free;
  end;
end;

procedure SamplePairs(const AJudge: TThemis; const AGraph: TThemisGraph;
  const AData: RawByteString; const APairs: Integer;
  var AWins, ATies, ATrials: Integer);
var
  LIndex: Integer;
  LStart: Integer;
  LSize: Integer;
  LOld: RawByteString;
  LPrompt: RawByteString;
  LGood: RawByteString;
  LBad: RawByteString;
  LHistory: TMuseSpans;
begin
  { Unframed corpus windows have no authored end. Compare equal extents.
    Include true but displaced text as well as broken internal transitions. }
  for LIndex := 0 to APairs - 1 do
  begin
    LStart := 65 + (Int64(LIndex) * (Length(AData) - 161)) div APairs;
    LSize := 12 + (LIndex * 7) mod 21;
    LPrompt := Copy(AData, LStart - 32, 32);
    LOld := Copy(AData, LStart - 64, 32);
    LHistory := [LOld];
    LGood := Copy(AData, LStart, LSize);
    LBad := Copy(AData, LStart + 43, LSize);
    case LIndex mod 5 of
      1: LBad := Copy(LGood, 1, LSize div 2) +
        Copy(LBad, 1, LSize - LSize div 2);
      2: LBad := Copy(LGood, LSize div 2 + 1, LSize) + Copy(LGood, 1, LSize div 2);
      3: LBad := Copy(LGood, 1, LSize div 2) + Copy(LGood, 1, LSize - LSize div 2);
    end;
    Trial(AJudge, AGraph, LPrompt, LHistory, LGood, LBad, False,
      AWins, ATies, ATrials);
  end;
end;

function PretrainThemis(const ASource: String; const ABytes: Int64;
  const APairs: Integer; const AKnown: String; out AStats: TThemisStats;
  const AExamples: Boolean): TThemis;
var
  LData: RawByteString;
  LFile: TFileStream;
  LGraph: TThemisGraph;
  LIndex: Integer;
  LSeed: Integer;
  LSplit: Integer;
  LStart: Integer;
begin
  if (ABytes < 8192) or (ABytes > 67108864) or (APairs < 1) or
    (APairs > 1000000) or (APairs > ABytes div 8) then
  begin
    raise EArgumentException.Create('Expected 8 KiB to 64 MiB calibration and a bounded pair count');
  end;
  AStats := Default(TThemisStats);
  LFile := TFileStream.Create(ASource, fmOpenRead or fmShareDenyWrite);
  try
    SetLength(LData, ABytes);
    LFile.ReadBuffer(LData[1], ABytes);
  finally
    LFile.Free;
  end;
  AStats.SourceHash := ThemisHash(LData);
  AStats.Observed := ABytes;
  LSeed := Length(LData) div 2;
  LSplit := LSeed + Length(LData) div 3;
  LGraph := TThemisGraph.Create(16);
  try
    LGraph.Feed(Copy(LData, 1, LSeed), 32);
    for LIndex := 0 to Min(255, LSeed div 64 - 1) do
    begin
      LStart := 1 + (LIndex * Int64(LSeed - 64)) div Min(256, LSeed div 64);
      LGraph.Relations.Observe(Copy(LData, LStart, 32), nil,
        Copy(LData, LStart + 32, 32), False);
    end;
    Result := TThemis.Create;
    try
      SamplePairs(Result, LGraph, Copy(LData, LSeed + 1, LSplit - LSeed), APairs,
        AStats.Wins, AStats.Ties, AStats.Trials);
      if AExamples then
      begin
        TeachThemisExamples(Result);
      end;
      if AKnown <> '' then
      begin
        KnownPairs(Result, LGraph, AKnown, AStats);
      end;
      Result.Freeze;
      SamplePairs(Result, LGraph, Copy(LData, LSplit + 1, MaxInt), Max(1, APairs div 4),
        AStats.HeldWins, AStats.HeldTies, AStats.HeldTrials);
    except
      Result.Free;
      raise;
    end;
  finally
    LGraph.Free;
  end;
end;

procedure LearnThemis(const ASource: String; const ABytes: Int64;
  const AJudge: TThemis; const ABits: Integer; const AOutput: String;
  out AStats: TThemisStats; const AProgress: TThemisProgress;
  const AOnProgress: TThemisProgressMethod);
const
  CBlock = 128;
  CWindow = 32;
var
  LBuffer: RawByteString;
  LCredit: Cardinal;
  LDigest: AnsiString;
  LFile: TFileStream;
  LGraph: TThemisGraph;
  LHash: TSHA256;
  LIndex: Integer;
  LLength: Integer;
  LPrompt: RawByteString;
  LHistory: TMuseSpans;
  LOutput: RawByteString;
  LNextEvidence: Int64;
  LScore: Double;
begin
  if (AJudge = nil) or not AJudge.Frozen or (ABytes < 8192) or FileExists(AOutput) then
  begin
    raise EArgumentException.Create('Expected a frozen judge, 8 KiB or more and a fresh graph path');
  end;
  AStats := Default(TThemisStats);
  LFile := TFileStream.Create(ASource, fmOpenRead or fmShareDenyWrite);
  try
    if ABytes > LFile.Size then
    begin
      raise EReadError.Create('Requested byte range exceeds the corpus');
    end;
    LHash.Init;
    LGraph := TThemisGraph.Create(ABits);
    try
      LNextEvidence := 0;
      while LGraph.Total < ABytes do
      begin
        SetLength(LBuffer, Min(Int64(1048576), ABytes - LGraph.Total));
        LFile.ReadBuffer(LBuffer[1], Length(LBuffer));
        LHash.Update(@LBuffer[1], Length(LBuffer));
        LIndex := 1;
        while LIndex <= Length(LBuffer) do
        begin
          LLength := Min(CBlock, Length(LBuffer) - LIndex + 1);
          if LLength < CBlock then
          begin
            LGraph.Feed(Copy(LBuffer, LIndex, LLength), 32);
            Break;
          end;
          { Every byte enters the transition graph. For a systematic
            quarter sample the frozen judge also adjusts the strength
            of the observed links. No emitted guess trains the graph. }
          LGraph.Feed(Copy(LBuffer, LIndex, CBlock - CWindow), 32);
          LHistory := [Copy(LBuffer, LIndex + CBlock - 3 * CWindow, CWindow)];
          LPrompt := Copy(LBuffer, LIndex + CBlock - 2 * CWindow, CWindow);
          LOutput := Copy(LBuffer, LIndex + CBlock - CWindow, CWindow);
          LScore := AJudge.Judge(LGraph.Frame(LPrompt, LHistory, BytePath(LOutput), False));
          LCredit := Round(32 + 6 * LScore);
          LGraph.Feed(LOutput, LCredit);
          Inc(AStats.Windows);
          if LGraph.Total >= LNextEvidence then
          begin
            LGraph.Relations.Observe(LPrompt, LHistory, LOutput, False);
            LNextEvidence := LGraph.Total + Max(Int64(CBlock), ABytes div 448);
          end;
          Inc(LIndex, CBlock);
        end;
        if Assigned(AProgress) then
        begin
          AProgress(LGraph.Total, ABytes);
        end;
        if Assigned(AOnProgress) then
        begin
          AOnProgress(LGraph.Total, ABytes);
        end;
      end;
      LHash.Final;
      LHash.OutputHexa(LDigest);
      AStats.SourceHash := LowerCase(LDigest);
      AStats.Observed := LGraph.Total;
      AStats.Reinforced := LGraph.Scored;
      AStats.FollowerLoss := LGraph.TrainingFollowerLoss;
      LGraph.Save(AOutput, AJudge.Identity, AStats.SourceHash);
    finally
      LGraph.Free;
    end;
  finally
    LFile.Free;
  end;
end;

end.
