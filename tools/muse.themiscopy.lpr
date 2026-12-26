(*
Copyright (c) 2026 mr-highball
SPDX-License-Identifier: LicenseRef-Muse-NC-1.0
Muse - noncommercial research and use with attribution.
Commercial use requires written permission. See LICENSE and NOTICE.md.
*)
program MuseThemisCopy;

{$mode delphi}
{$H+}

uses
  Classes,
  Math,
  SysUtils;

const
  CBufferBytes = 1024 * 1024;
  CMaximumRows = 4096;
  CMaximumOutputBytes = 1024;
  CMaximumPatternNodes = 4000000;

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
    FirstEdge: Integer;
    Depth: Integer;
    Terminal: Boolean;
    Reached: Boolean;
  end;
  TNodes = array of TNode;

  TRunRow = record
    Id: String;
    Mode: String;
    Output: RawByteString;
    Longest: Integer;
  end;
  TRunRows = array of TRunRow;

  TModeStat = record
    Name: String;
    Count: Integer;
    Nonempty: Integer;
    FullySeen: Integer;
    Copy16: Integer;
    Copy24: Integer;
    OutputBytes: Int64;
    LongestBytes: Int64;
  end;
  TModeStats = array of TModeStat;

var
  GEdges: TEdges;
  GNodes: TNodes;
  GOrder: array of Integer;
  GRoot: array[Byte] of Integer;

procedure Usage;
begin
  WriteLn('Usage: muse.themiscopy CORPUS BYTES RUN.tsv NEW.tsv');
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
  if (Length(AValue) > 2 * CMaximumOutputBytes) or Odd(Length(AValue)) then
  begin
    raise EReadError.Create('Invalid output hex length in ' + ALabel);
  end;
  SetLength(Result, Length(AValue) div 2);
  for LIndex := 0 to Length(Result) - 1 do
  begin
    LHigh := Nibble(AValue[2 * LIndex + 1]);
    LLow := Nibble(AValue[2 * LIndex + 2]);
    if (LHigh < 0) or (LLow < 0) then
    begin
      raise EReadError.Create('Invalid output hex byte in ' + ALabel);
    end;
    Result[LIndex + 1] := AnsiChar((LHigh shl 4) or LLow);
  end;
end;

function AddNode(const ADepth: Integer): Integer;
begin
  if Length(GNodes) >= CMaximumPatternNodes then
  begin
    raise EOutOfMemory.Create('Copy-pattern node limit exceeded');
  end;
  Result := Length(GNodes);
  SetLength(GNodes, Result + 1);
  GNodes[Result] := Default(TNode);
  GNodes[Result].FirstEdge := -1;
  GNodes[Result].Depth := ADepth;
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
  Result := AddNode(GNodes[ANode].Depth + 1);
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

procedure AddSubstrings(const ABytes: RawByteString);
var
  LEnd: Integer;
  LNode: Integer;
  LStart: Integer;
begin
  for LStart := 1 to Length(ABytes) do
  begin
    LNode := 0;
    for LEnd := LStart to Length(ABytes) do
    begin
      LNode := AddEdge(LNode, Byte(ABytes[LEnd]));
      GNodes[LNode].Terminal := True;
    end;
  end;
end;

procedure BuildFailures;
var
  LEdge: Integer;
  LFailure: Integer;
  LHead: Integer;
  LNode: Integer;
  LTarget: Integer;
  LTail: Integer;
begin
  SetLength(GOrder, Max(1, Length(GNodes)));
  GOrder[0] := 0;
  LHead := 1;
  LTail := 1;
  LEdge := GNodes[0].FirstEdge;
  while LEdge >= 0 do
  begin
    LTarget := GEdges[LEdge].Target;
    GNodes[LTarget].Fail := 0;
    GOrder[LTail] := LTarget;
    Inc(LTail);
    LEdge := GEdges[LEdge].Next;
  end;
  while LHead < LTail do
  begin
    LNode := GOrder[LHead];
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
      GOrder[LTail] := LTarget;
      Inc(LTail);
      LEdge := GEdges[LEdge].Next;
    end;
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
          GNodes[LNode].Reached := True;
        end
        else
        begin
          LNode := 0;
        end;
      end;
    end;
    for LIndex := High(GOrder) downto 1 do
    begin
      LNode := GOrder[LIndex];
      if GNodes[LNode].Reached then
      begin
        GNodes[GNodes[LNode].Fail].Reached := True;
      end;
    end;
  finally
    LStream.Free;
  end;
end;

function LongestCopy(const ABytes: RawByteString): Integer;
var
  LEnd: Integer;
  LNode: Integer;
  LStart: Integer;
begin
  Result := 0;
  for LStart := 1 to Length(ABytes) do
  begin
    LNode := 0;
    for LEnd := LStart to Length(ABytes) do
    begin
      LNode := DirectEdge(LNode, Byte(ABytes[LEnd]));
      if LNode < 0 then
      begin
        Break;
      end;
      if GNodes[LNode].Terminal and GNodes[LNode].Reached then
      begin
        Result := Max(Result, LEnd - LStart + 1);
      end;
    end;
  end;
end;

procedure ReadRun(const APath: String; out ARows: TRunRows);
var
  LFields: TStringArray;
  LFile: TextFile;
  LHeader: TStringArray;
  LIdColumn: Integer;
  LLine: String;
  LModeColumn: Integer;
  LOutputColumn: Integer;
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
      SetLength(ARows, Length(ARows) + 1);
      ARows[High(ARows)] := Default(TRunRow);
      ARows[High(ARows)].Id := LFields[LIdColumn];
      ARows[High(ARows)].Mode := LFields[LModeColumn];
      ARows[High(ARows)].Output := DecodeHex(LFields[LOutputColumn],
        'output_hex row ' + IntToStr(LRow));
      AddSubstrings(ARows[High(ARows)].Output);
    end;
  finally
    CloseFile(LFile);
  end;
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
end;

function Ratio1000(const ANumerator, ADenominator: Int64): Int64;
begin
  if ADenominator = 0 then
  begin
    Exit(0);
  end;
  Result := (1000 * ANumerator + ADenominator div 2) div ADenominator;
end;

procedure WriteReport(const APath: String; const ARows: TRunRows);
var
  LFile: TextFile;
  LIndex: Integer;
  LMode: Integer;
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
      'longest_copy', #9, 'copy_fraction_x1000', #9, 'count', #9,
      'nonempty', #9, 'fully_seen', #9, 'copy_ge16', #9, 'copy_ge24', #9,
      'output_bytes_total', #9, 'longest_copy_total', #9,
      'mean_longest_x1000', #9, 'copy_fraction_total_x1000');
    for LIndex := 0 to High(ARows) do
    begin
      LMode := ModeIndex(LStats, ARows[LIndex].Mode);
      Inc(LStats[LMode].Count);
      Inc(LStats[LMode].Nonempty, Ord(Length(ARows[LIndex].Output) > 0));
      Inc(LStats[LMode].FullySeen, Ord((Length(ARows[LIndex].Output) > 0) and
        (ARows[LIndex].Longest = Length(ARows[LIndex].Output))));
      Inc(LStats[LMode].Copy16, Ord(ARows[LIndex].Longest >= 16));
      Inc(LStats[LMode].Copy24, Ord(ARows[LIndex].Longest >= 24));
      Inc(LStats[LMode].OutputBytes, Length(ARows[LIndex].Output));
      Inc(LStats[LMode].LongestBytes, ARows[LIndex].Longest);
      WriteLn(LFile, 'row', #9, ARows[LIndex].Id, #9, ARows[LIndex].Mode,
        #9, Length(ARows[LIndex].Output), #9, ARows[LIndex].Longest, #9,
        Ratio1000(ARows[LIndex].Longest, Length(ARows[LIndex].Output)),
        #9#9#9#9#9#9#9#9#9);
    end;
    for LMode := 0 to High(LStats) do
    begin
      WriteLn(LFile, 'summary', #9#9, LStats[LMode].Name, #9#9#9#9,
        LStats[LMode].Count, #9, LStats[LMode].Nonempty, #9,
        LStats[LMode].FullySeen, #9, LStats[LMode].Copy16, #9,
        LStats[LMode].Copy24, #9, LStats[LMode].OutputBytes, #9,
        LStats[LMode].LongestBytes, #9,
        Ratio1000(LStats[LMode].LongestBytes, LStats[LMode].Count), #9,
        Ratio1000(LStats[LMode].LongestBytes, LStats[LMode].OutputBytes));
    end;
  finally
    CloseFile(LFile);
  end;
end;

procedure Run;
var
  LBytes: Int64;
  LCode: Integer;
  LIndex: Integer;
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
  GOrder := nil;
  AddNode(0);
  ReadRun(ParamStr(3), LRows);
  BuildFailures;
  ScanCorpus(ParamStr(1), LBytes);
  for LIndex := 0 to High(LRows) do
  begin
    LRows[LIndex].Longest := LongestCopy(LRows[LIndex].Output);
  end;
  WriteReport(ParamStr(4), LRows);
  WriteLn('rows=', Length(LRows), ' nodes=', Length(GNodes),
    ' edges=', Length(GEdges), ' scanned_bytes=', LBytes);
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
