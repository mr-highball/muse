(*
Copyright (c) 2026 mr-highball
SPDX-License-Identifier: LicenseRef-Muse-NC-1.0
Muse - noncommercial research and use with attribution.
Commercial use requires written permission. See LICENSE and NOTICE.md.
*)
program MuseThemisNovel;

{$mode delphi}
{$H+}

uses
  Classes,
  Math,
  SysUtils;

const
  CBufferBytes = 1024 * 1024;
  CMaximumRows = 1000000;
  CMaximumFieldBytes = 16 * 1024 * 1024;

type
  TStringArray = array of String;

  TEdge = record
    Value: Byte;
    Target: Integer;
    Next: Integer;
  end;
  TEdges = array of TEdge;

  TNode = record
    Fail: Integer;
    OutputLink: Integer;
    FirstEdge: Integer;
    FirstPattern: Integer;
  end;
  TNodes = array of TNode;

  TPattern = record
    Bytes: RawByteString;
    Seen: Boolean;
    NextAtNode: Integer;
  end;
  TPatterns = array of TPattern;

  TRunRow = record
    Id: String;
    Mode: String;
    OutputHex: String;
    OutputBytes: Integer;
    OutputPattern: Integer;
    PairPattern: Integer;
  end;
  TRunRows = array of TRunRow;

  TModeStat = record
    Name: String;
    Outputs: TStringList;
    Count: Integer;
    NovelWhole: Integer;
    NovelPairs: Integer;
    NovelUnder16: Integer;
    Novel16To23: Integer;
    Novel16: Integer;
    Novel24: Integer;
  end;
  TModeStats = array of TModeStat;

var
  GEdges: TEdges;
  GNodes: TNodes;
  GPatterns: TPatterns;
  GRoot: array[Byte] of Integer;

procedure Usage;
begin
  WriteLn('Usage: muse.themisnovel CORPUS BYTES RUN.tsv NEW-REPORT.tsv');
  WriteLn('Scans exactly the first BYTES corpus bytes once.');
end;

function SplitTabs(const ALine: String): TStringArray;
var
  LCount: Integer;
  LIndex: Integer;
  LStart: Integer;
begin
  Result := nil;
  LCount := 1;
  for LIndex := 1 to Length(ALine) do
  begin
    if ALine[LIndex] = #9 then
    begin
      Inc(LCount);
    end;
  end;
  SetLength(Result, LCount);
  LCount := 0;
  LStart := 1;
  for LIndex := 1 to Length(ALine) + 1 do
  begin
    if (LIndex > Length(ALine)) or (ALine[LIndex] = #9) then
    begin
      Result[LCount] := Copy(ALine, LStart, LIndex - LStart);
      Inc(LCount);
      LStart := LIndex + 1;
    end;
  end;
end;

function HeaderIndex(const AHeader: TStringArray; const AName: String): Integer;
begin
  for Result := 0 to High(AHeader) do
  begin
    if AHeader[Result] = AName then
    begin
      Exit;
    end;
  end;
  raise EReadError.Create('Missing run column ' + AName);
end;

function Nibble(const AValue: Char): Integer;
begin
  case AValue of
    '0'..'9':
      Result := Ord(AValue) - Ord('0');
    'A'..'F':
      Result := Ord(AValue) - Ord('A') + 10;
    'a'..'f':
      Result := Ord(AValue) - Ord('a') + 10;
    else
      Result := -1;
  end;
end;

function DecodeHex(const AValue, ALabel: String): RawByteString;
var
  LHigh: Integer;
  LIndex: Integer;
  LLow: Integer;
begin
  if AValue = '' then
  begin
    Exit('');
  end;
  if (Length(AValue) > 2 * CMaximumFieldBytes) or Odd(Length(AValue)) then
  begin
    raise EReadError.Create('Invalid hex length in ' + ALabel);
  end;
  SetLength(Result, Length(AValue) div 2);
  for LIndex := 0 to Length(Result) - 1 do
  begin
    LHigh := Nibble(AValue[2 * LIndex + 1]);
    LLow := Nibble(AValue[2 * LIndex + 2]);
    if (LHigh < 0) or (LLow < 0) then
    begin
      raise EReadError.Create('Invalid hex byte in ' + ALabel);
    end;
    Result[LIndex + 1] := AnsiChar((LHigh shl 4) or LLow);
  end;
end;

function AddNode: Integer;
begin
  Result := Length(GNodes);
  SetLength(GNodes, Result + 1);
  GNodes[Result] := Default(TNode);
  GNodes[Result].FirstEdge := -1;
  GNodes[Result].FirstPattern := -1;
  GNodes[Result].OutputLink := -1;
end;

function DirectEdge(const ANode: Integer; const AValue: Byte): Integer;
var
  LEdge: Integer;
begin
  if ANode = 0 then
  begin
    Exit(GRoot[AValue]);
  end;
  LEdge := GNodes[ANode].FirstEdge;
  while LEdge >= 0 do
  begin
    if GEdges[LEdge].Value = AValue then
    begin
      Exit(GEdges[LEdge].Target);
    end;
    LEdge := GEdges[LEdge].Next;
  end;
  Result := -1;
end;

function AddEdge(const ANode: Integer; const AValue: Byte): Integer;
var
  LEdge: Integer;
begin
  Result := DirectEdge(ANode, AValue);
  if Result >= 0 then
  begin
    Exit;
  end;
  Result := AddNode;
  LEdge := Length(GEdges);
  SetLength(GEdges, LEdge + 1);
  GEdges[LEdge].Value := AValue;
  GEdges[LEdge].Target := Result;
  GEdges[LEdge].Next := GNodes[ANode].FirstEdge;
  GNodes[ANode].FirstEdge := LEdge;
  if ANode = 0 then
  begin
    GRoot[AValue] := Result;
  end;
end;

function AddPattern(const ABytes: RawByteString;
  const AIndex: TStringList): Integer;
var
  LByte: Integer;
  LNode: Integer;
  LPosition: Integer;
begin
  if ABytes = '' then
  begin
    Exit(-1);
  end;
  LPosition := AIndex.IndexOf(String(ABytes));
  if LPosition >= 0 then
  begin
    Exit(PtrInt(AIndex.Objects[LPosition]) - 1);
  end;
  Result := Length(GPatterns);
  SetLength(GPatterns, Result + 1);
  GPatterns[Result] := Default(TPattern);
  GPatterns[Result].Bytes := ABytes;
  GPatterns[Result].NextAtNode := -1;
  LNode := 0;
  for LByte := 1 to Length(ABytes) do
  begin
    LNode := AddEdge(LNode, Byte(ABytes[LByte]));
  end;
  GPatterns[Result].NextAtNode := GNodes[LNode].FirstPattern;
  GNodes[LNode].FirstPattern := Result;
  AIndex.AddObject(String(ABytes), TObject(PtrInt(Result + 1)));
end;

procedure BuildFailures;
var
  LEdge: Integer;
  LFailure: Integer;
  LHead: Integer;
  LNode: Integer;
  LQueue: array of Integer;
  LTail: Integer;
  LTarget: Integer;
begin
  SetLength(LQueue, Max(1, Length(GNodes)));
  LHead := 0;
  LTail := 0;
  LEdge := GNodes[0].FirstEdge;
  while LEdge >= 0 do
  begin
    LTarget := GEdges[LEdge].Target;
    GNodes[LTarget].Fail := 0;
    GNodes[LTarget].OutputLink := -1;
    LQueue[LTail] := LTarget;
    Inc(LTail);
    LEdge := GEdges[LEdge].Next;
  end;
  while LHead < LTail do
  begin
    LNode := LQueue[LHead];
    Inc(LHead);
    LEdge := GNodes[LNode].FirstEdge;
    while LEdge >= 0 do
    begin
      LTarget := GEdges[LEdge].Target;
      LFailure := GNodes[LNode].Fail;
      while (LFailure <> 0) and
        (DirectEdge(LFailure, GEdges[LEdge].Value) < 0) do
      begin
        LFailure := GNodes[LFailure].Fail;
      end;
      if DirectEdge(LFailure, GEdges[LEdge].Value) >= 0 then
      begin
        GNodes[LTarget].Fail := DirectEdge(LFailure, GEdges[LEdge].Value);
      end
      else
      begin
        GNodes[LTarget].Fail := 0;
      end;
      LFailure := GNodes[LTarget].Fail;
      if GNodes[LFailure].FirstPattern >= 0 then
      begin
        GNodes[LTarget].OutputLink := LFailure;
      end
      else
      begin
        GNodes[LTarget].OutputLink := GNodes[LFailure].OutputLink;
      end;
      LQueue[LTail] := LTarget;
      Inc(LTail);
      LEdge := GEdges[LEdge].Next;
    end;
  end;
end;

procedure MarkNode(const ANode: Integer);
var
  LNode: Integer;
  LPattern: Integer;
begin
  LNode := ANode;
  while LNode >= 0 do
  begin
    LPattern := GNodes[LNode].FirstPattern;
    while LPattern >= 0 do
    begin
      GPatterns[LPattern].Seen := True;
      LPattern := GPatterns[LPattern].NextAtNode;
    end;
    LNode := GNodes[LNode].OutputLink;
  end;
end;

procedure ScanCorpus(const APath: String; const ABytes: Int64);
var
  LBuffer: array[0..CBufferBytes - 1] of Byte;
  LCount: Integer;
  LIndex: Integer;
  LNext: Integer;
  LNode: Integer;
  LRemaining: Int64;
  LStream: TFileStream;
begin
  LStream := TFileStream.Create(APath, fmOpenRead or fmShareDenyNone);
  try
    if (ABytes < 0) or (LStream.Size < ABytes) then
    begin
      raise EReadError.Create('Corpus is shorter than requested byte limit');
    end;
    LRemaining := ABytes;
    LNode := 0;
    while LRemaining > 0 do
    begin
      LCount := LStream.Read(LBuffer, Min(Int64(SizeOf(LBuffer)), LRemaining));
      if LCount <= 0 then
      begin
        raise EReadError.Create('Unexpected corpus end');
      end;
      Dec(LRemaining, LCount);
      for LIndex := 0 to LCount - 1 do
      begin
        LNext := DirectEdge(LNode, LBuffer[LIndex]);
        while (LNode <> 0) and (LNext < 0) do
        begin
          LNode := GNodes[LNode].Fail;
          LNext := DirectEdge(LNode, LBuffer[LIndex]);
        end;
        if LNext >= 0 then
        begin
          LNode := LNext;
        end
        else
        begin
          LNode := 0;
        end;
        MarkNode(LNode);
      end;
    end;
  finally
    LStream.Free;
  end;
end;

procedure ReadRun(const APath: String; const APatterns: TStringList;
  out ARows: TRunRows);
var
  LFields: TStringArray;
  LFile: TextFile;
  LHeader: TStringArray;
  LIdColumn: Integer;
  LLine: String;
  LModeColumn: Integer;
  LOutput: RawByteString;
  LOutputColumn: Integer;
  LPrompt: RawByteString;
  LPromptColumn: Integer;
  LRow: Integer;
begin
  ARows := nil;
  AssignFile(LFile, APath);
  Reset(LFile);
  try
    if Eof(LFile) then
    begin
      raise EReadError.Create('Empty run TSV');
    end;
    ReadLn(LFile, LLine);
    LHeader := SplitTabs(LLine);
    LIdColumn := HeaderIndex(LHeader, 'id');
    LModeColumn := HeaderIndex(LHeader, 'mode');
    LPromptColumn := HeaderIndex(LHeader, 'prompt_hex');
    LOutputColumn := HeaderIndex(LHeader, 'output_hex');
    LRow := 1;
    while not Eof(LFile) do
    begin
      ReadLn(LFile, LLine);
      Inc(LRow);
      if LLine = '' then
      begin
        Continue;
      end;
      if Length(ARows) >= CMaximumRows then
      begin
        raise EReadError.Create('Run row limit exceeded');
      end;
      LFields := SplitTabs(LLine);
      if Length(LFields) <> Length(LHeader) then
      begin
        raise EReadError.Create('Malformed TSV row ' + IntToStr(LRow));
      end;
      LPrompt := DecodeHex(LFields[LPromptColumn],
        'prompt_hex row ' + IntToStr(LRow));
      LOutput := DecodeHex(LFields[LOutputColumn],
        'output_hex row ' + IntToStr(LRow));
      SetLength(ARows, Length(ARows) + 1);
      ARows[High(ARows)] := Default(TRunRow);
      ARows[High(ARows)].Id := LFields[LIdColumn];
      ARows[High(ARows)].Mode := LFields[LModeColumn];
      ARows[High(ARows)].OutputHex := LFields[LOutputColumn];
      ARows[High(ARows)].OutputBytes := Length(LOutput);
      ARows[High(ARows)].OutputPattern := AddPattern(LOutput, APatterns);
      if LOutput = '' then
      begin
        ARows[High(ARows)].PairPattern := -1;
      end
      else
      begin
        ARows[High(ARows)].PairPattern :=
          AddPattern(LPrompt + LOutput, APatterns);
      end;
    end;
  finally
    CloseFile(LFile);
  end;
end;

function Seen(const APattern: Integer): Boolean;
begin
  Result := (APattern >= 0) and GPatterns[APattern].Seen;
end;

function ModeIndex(var AStats: TModeStats; const AName: String): Integer;
begin
  for Result := 0 to High(AStats) do
  begin
    if AStats[Result].Name = AName then
    begin
      Exit;
    end;
  end;
  Result := Length(AStats);
  SetLength(AStats, Result + 1);
  AStats[Result] := Default(TModeStat);
  AStats[Result].Name := AName;
  AStats[Result].Outputs := TStringList.Create;
  AStats[Result].Outputs.Sorted := True;
  AStats[Result].Outputs.Duplicates := dupIgnore;
  AStats[Result].Outputs.CaseSensitive := True;
end;

function Flag(const AValue: Boolean): String;
begin
  Result := IntToStr(Ord(AValue));
end;

procedure WriteReport(const APath: String; const ARows: TRunRows);
var
  LFile: TextFile;
  LIndex: Integer;
  LMode: Integer;
  LNovelPair: Boolean;
  LNovelWhole: Boolean;
  LStats: TModeStats;
begin
  if FileExists(APath) or DirectoryExists(APath) then
  begin
    raise EWriteError.Create('Report path must be new');
  end;
  LStats := nil;
  AssignFile(LFile, APath);
  Rewrite(LFile);
  try
    WriteLn(LFile, 'kind', #9, 'id', #9, 'mode', #9, 'output_bytes', #9,
      'whole_seen', #9, 'pair_seen', #9, 'whole_novel', #9, 'pair_novel',
      #9, 'count', #9, 'distinct_outputs', #9, 'novel_whole', #9,
      'novel_pairs', #9, 'novel_lt16', #9, 'novel_16_23', #9,
      'novel_ge16', #9, 'novel_ge24');
    for LIndex := 0 to High(ARows) do
    begin
      LNovelWhole := (ARows[LIndex].OutputBytes > 0) and
        not Seen(ARows[LIndex].OutputPattern);
      LNovelPair := (ARows[LIndex].OutputBytes > 0) and
        not Seen(ARows[LIndex].PairPattern);
      LMode := ModeIndex(LStats, ARows[LIndex].Mode);
      Inc(LStats[LMode].Count);
      LStats[LMode].Outputs.Add(UpperCase(ARows[LIndex].OutputHex));
      Inc(LStats[LMode].NovelWhole, Ord(LNovelWhole));
      Inc(LStats[LMode].NovelPairs, Ord(LNovelPair));
      Inc(LStats[LMode].NovelUnder16,
        Ord(LNovelWhole and (ARows[LIndex].OutputBytes < 16)));
      Inc(LStats[LMode].Novel16To23, Ord(LNovelWhole and
        (ARows[LIndex].OutputBytes >= 16) and
        (ARows[LIndex].OutputBytes < 24)));
      Inc(LStats[LMode].Novel16,
        Ord(LNovelWhole and (ARows[LIndex].OutputBytes >= 16)));
      Inc(LStats[LMode].Novel24,
        Ord(LNovelWhole and (ARows[LIndex].OutputBytes >= 24)));
      WriteLn(LFile, 'row', #9, ARows[LIndex].Id, #9,
        ARows[LIndex].Mode, #9, ARows[LIndex].OutputBytes, #9,
        Flag(Seen(ARows[LIndex].OutputPattern)), #9,
        Flag(Seen(ARows[LIndex].PairPattern)), #9, Flag(LNovelWhole), #9,
        Flag(LNovelPair), #9#9#9#9#9#9#9#9);
    end;
    for LMode := 0 to High(LStats) do
    begin
      WriteLn(LFile, 'summary', #9#9, LStats[LMode].Name, #9#9#9#9#9#9,
        LStats[LMode].Count, #9, LStats[LMode].Outputs.Count, #9,
        LStats[LMode].NovelWhole, #9, LStats[LMode].NovelPairs, #9,
        LStats[LMode].NovelUnder16, #9, LStats[LMode].Novel16To23, #9,
        LStats[LMode].Novel16, #9, LStats[LMode].Novel24);
    end;
  finally
    CloseFile(LFile);
    for LMode := 0 to High(LStats) do
    begin
      LStats[LMode].Outputs.Free;
    end;
  end;
end;

procedure Run;
var
  LBytes: Int64;
  LCode: Integer;
  LPatternIndex: TStringList;
  LRows: TRunRows;
begin
  if ParamCount <> 4 then
  begin
    Usage;
    Halt(2);
  end;
  if SameFileName(ExpandFileName(ParamStr(3)),
    ExpandFileName(ParamStr(4))) then
  begin
    raise EArgumentException.Create('Run and report paths must differ');
  end;
  Val(ParamStr(2), LBytes, LCode);
  if (LCode <> 0) or (LBytes < 0) then
  begin
    raise EArgumentException.Create('BYTES must be a nonnegative integer');
  end;
  FillChar(GRoot, SizeOf(GRoot), $FF);
  GNodes := nil;
  GEdges := nil;
  GPatterns := nil;
  AddNode;
  LPatternIndex := TStringList.Create;
  try
    LPatternIndex.Sorted := True;
    LPatternIndex.Duplicates := dupError;
    LPatternIndex.CaseSensitive := True;
    ReadRun(ParamStr(3), LPatternIndex, LRows);
    BuildFailures;
    ScanCorpus(ParamStr(1), LBytes);
    WriteReport(ParamStr(4), LRows);
    WriteLn('rows=', Length(LRows), ' patterns=', Length(GPatterns),
      ' nodes=', Length(GNodes), ' scanned_bytes=', LBytes);
  finally
    LPatternIndex.Free;
  end;
end;

begin
  try
    Run;
  except
    on LException: Exception do
    begin
      WriteLn(StdErr, LException.ClassName, ': ', LException.Message);
      Halt(1);
    end;
  end;
end.
