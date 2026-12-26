(*
Copyright (c) 2026 mr-highball
SPDX-License-Identifier: LicenseRef-Muse-NC-1.0
Muse - noncommercial research and use with attribution.
Commercial use requires written permission. See LICENSE and NOTICE.md.
*)
program MuseThemisRelevance;

{$mode delphi}
{$H+}

uses
  Classes,
  Math,
  SysUtils;

const
  CMaximumPromptBytes = 4096;
  CFutureSkip = 256;
  CNeighborhoodBytes = 1024;
  CMaximumRows = 16384;
  CMaximumOutputBytes = 1024;
  CMaximumDevelopmentBytes = 5000000;

type
  TStringArray = array of String;

  TRunRow = record
    Id: Integer;
    Mode: String;
    Prompt: RawByteString;
    Output: RawByteString;
    ExpectedBytes: Integer;
    PromptIndex: Integer;
    Own4: Integer;
    Rotated4: Integer;
    Before4: Integer;
    OwnWeight4: Int64;
    RotatedWeight4: Int64;
    BeforeWeight4: Int64;
    Grams4: Integer;
    Own5: Integer;
    Rotated5: Integer;
    Before5: Integer;
    OwnWeight5: Int64;
    RotatedWeight5: Int64;
    BeforeWeight5: Int64;
    Grams5: Integer;
  end;
  TRunRows = array of TRunRow;

  TPrompt = record
    Id: Integer;
    Bytes: RawByteString;
    Position: Integer;
    Future: RawByteString;
    Before: RawByteString;
  end;
  TPrompts = array of TPrompt;

  TModeStat = record
    Name: String;
    Count: Integer;
    Wins4: Integer;
    Ties4: Integer;
    Losses4: Integer;
    Wins5: Integer;
    Ties5: Integer;
    Losses5: Integer;
    Own4: Int64;
    Rotated4: Int64;
    Before4: Int64;
    OwnWeight4: Int64;
    RotatedWeight4: Int64;
    BeforeWeight4: Int64;
    Grams4: Int64;
    Own5: Int64;
    Rotated5: Int64;
    Before5: Int64;
    OwnWeight5: Int64;
    RotatedWeight5: Int64;
    BeforeWeight5: Int64;
    Grams5: Int64;
  end;
  TModeStats = array of TModeStat;

procedure Usage;
begin
  WriteLn('Usage: muse.themisrelevance DEVELOPMENT_SLICE RUN.tsv NEW.tsv');
  WriteLn('Reports a local topical proxy. It is not a coherence or truth score.');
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

function DecodeHex(const AValue, ALabel: String;
  const AMaximumBytes: Integer): RawByteString;
var
  LHigh: Integer;
  LIndex: Integer;
  LLow: Integer;
begin
  if AValue = '' then
  begin
    Exit('');
  end;
  if (Length(AValue) > 2 * AMaximumBytes) or Odd(Length(AValue)) then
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

procedure ReadRun(const APath: String; out ARows: TRunRows);
var
  LFields: TStringArray;
  LFile: TextFile;
  LHeader: TStringArray;
  LExpectedColumn: Integer;
  LIdColumn: Integer;
  LLine: String;
  LModeColumn: Integer;
  LOutputColumn: Integer;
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
    LExpectedColumn := HeaderIndex(LHeader, 'expected_hex');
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
      if not TryStrToInt(LFields[LIdColumn], ARows[High(ARows)].Id) or
          (ARows[High(ARows)].Id < 0) then
      begin
        raise EReadError.Create('Expected nonnegative numeric id at row ' +
          IntToStr(LRow));
      end;
      ARows[High(ARows)].Mode := LFields[LModeColumn];
      if ARows[High(ARows)].Mode = '' then
      begin
        raise EReadError.Create('Empty mode at row ' + IntToStr(LRow));
      end;
      ARows[High(ARows)].Prompt := DecodeHex(LFields[LPromptColumn],
        'prompt_hex row ' + IntToStr(LRow), CMaximumPromptBytes);
      if Length(ARows[High(ARows)].Prompt) < 1 then
      begin
        raise EReadError.Create('Expected nonempty prompt bytes at row ' +
          IntToStr(LRow));
      end;
      ARows[High(ARows)].Output := DecodeHex(LFields[LOutputColumn],
        'output_hex row ' + IntToStr(LRow), CMaximumOutputBytes);
      if (Length(LFields[LExpectedColumn]) > 2 * CMaximumOutputBytes) or
          Odd(Length(LFields[LExpectedColumn])) then
      begin
        raise EReadError.Create('Invalid expected_hex length at row ' +
          IntToStr(LRow));
      end;
      ARows[High(ARows)].ExpectedBytes :=
        Length(LFields[LExpectedColumn]) div 2;
    end;
  finally
    CloseFile(LFile);
  end;
end;

function ReadDevelopment(const APath: String): RawByteString;
var
  LStream: TFileStream;
begin
  LStream := TFileStream.Create(APath, fmOpenRead or fmShareDenyNone);
  try
    if (LStream.Size < 4096) or (LStream.Size > CMaximumDevelopmentBytes) or
        Odd(LStream.Size) then
    begin
      raise EReadError.Create('Expected an even 4 KiB to 5,000,000 byte development slice');
    end;
    SetLength(Result, LStream.Size);
    LStream.ReadBuffer(Result[1], Length(Result));
  finally
    LStream.Free;
  end;
end;

function FindPrompt(const APrompts: TPrompts; const AId: Integer): Integer;
begin
  for Result := 0 to High(APrompts) do
  begin
    if APrompts[Result].Id = AId then
    begin
      Exit;
    end;
  end;
  Result := -1;
end;

procedure BuildPrompts(const AData: RawByteString; var ARows: TRunRows;
  out APrompts: TPrompts; out ALayout: String);
var
  LFirstSize: Integer;
  LIndex: Integer;
  LPosition: Integer;
  LPrompt: Integer;
  LRows: Integer;
  LExtent: Integer;
  LStandard: Integer;
  LMid: Integer;
  LLinked: Integer;
  LPromptSize: Integer;
  LStride: Integer;
  LUsesMid: Boolean;
  LUsesLinked: Boolean;
  LUsesStandard: Boolean;
begin
  APrompts := nil;
  for LIndex := 0 to High(ARows) do
  begin
    LPrompt := FindPrompt(APrompts, ARows[LIndex].Id);
    if LPrompt < 0 then
    begin
      LPrompt := Length(APrompts);
      SetLength(APrompts, LPrompt + 1);
      APrompts[LPrompt].Id := ARows[LIndex].Id;
      APrompts[LPrompt].Bytes := ARows[LIndex].Prompt;
    end
    else if APrompts[LPrompt].Bytes <> ARows[LIndex].Prompt then
    begin
      raise EReadError.Create('Run id has conflicting prompt bytes');
    end;
    ARows[LIndex].PromptIndex := LPrompt;
  end;
  LRows := Length(APrompts);
  if LRows < 2 then
  begin
    raise EReadError.Create('Need at least two distinct prompt ids');
  end;
  for LIndex := 0 to High(APrompts) do
  begin
    if (APrompts[LIndex].Id < 0) or (APrompts[LIndex].Id >= LRows) then
    begin
      raise EReadError.Create('Prompt ids must be dense from zero');
    end;
  end;
  LFirstSize := Length(AData) div 2;
  LExtent := ARows[0].ExpectedBytes;
  if (LExtent < 1) or (LExtent > CMaximumOutputBytes) then
  begin
    raise EReadError.Create('Invalid benchmark extent');
  end;
  for LIndex := 1 to High(ARows) do
  begin
    if ARows[LIndex].ExpectedBytes <> LExtent then
    begin
      raise EReadError.Create('Run rows use different benchmark extents');
    end;
  end;
  LPromptSize := Length(APrompts[0].Bytes);
  if (LPromptSize < 1) or (LPromptSize > CMaximumPromptBytes) then
  begin
    raise EReadError.Create('Invalid benchmark prompt width');
  end;
  for LIndex := 1 to High(APrompts) do
  begin
    if Length(APrompts[LIndex].Bytes) <> LPromptSize then
    begin
      raise EReadError.Create('Run prompts use different widths');
    end;
  end;
  LStride := LFirstSize div LRows;
  if LStride < LPromptSize + LExtent then
  begin
    raise EReadError.Create('Prompt and extent exceed their benchmark stratum');
  end;
  LUsesMid := True;
  LUsesLinked := True;
  LUsesStandard := True;
  for LIndex := 0 to High(APrompts) do
  begin
    LStandard := 1 + (Int64(APrompts[LIndex].Id) * LFirstSize) div LRows;
    LMid := LStandard + Max(0,
      LStride - LPromptSize - LExtent) div 2;
    LLinked := LStandard + EnsureRange((LStride - 80) div 2 + 32 -
      LPromptSize, 0, LStride - LPromptSize - LExtent);
    LUsesStandard := LUsesStandard and
      (Copy(AData, LStandard, LPromptSize) = APrompts[LIndex].Bytes);
    LUsesMid := LUsesMid and
      (Copy(AData, LMid, LPromptSize) = APrompts[LIndex].Bytes);
    LUsesLinked := LUsesLinked and
      (Copy(AData, LLinked, LPromptSize) = APrompts[LIndex].Bytes);
  end;
  if not (LUsesStandard or LUsesMid or LUsesLinked) or
      (LUsesStandard and (LUsesMid or LUsesLinked)) then
  begin
    raise EReadError.Create('Could not uniquely verify benchmark prompt placement');
  end;
  if LUsesLinked then
  begin
    ALayout := 'midpoint-linked';
  end
  else if LUsesMid then
  begin
    ALayout := 'midpoint';
  end
  else
  begin
    ALayout := 'start';
  end;
  for LIndex := 0 to High(APrompts) do
  begin
    LPosition := 1 +
      (Int64(APrompts[LIndex].Id) * LFirstSize) div LRows;
    if ALayout = 'midpoint-linked' then
    begin
      Inc(LPosition, EnsureRange((LStride - 80) div 2 + 32 -
        LPromptSize, 0, LStride - LPromptSize - LExtent));
    end
    else if ALayout = 'midpoint' then
    begin
      Inc(LPosition, Max(0,
        LStride - LPromptSize - LExtent) div 2);
    end;
    APrompts[LIndex].Position := LPosition;
    APrompts[LIndex].Future := Copy(AData,
      LPosition + LPromptSize + Max(CFutureSkip, LExtent), CNeighborhoodBytes);
    APrompts[LIndex].Before := Copy(AData,
      Max(1, LPosition - CNeighborhoodBytes), CNeighborhoodBytes);
    if (Length(APrompts[LIndex].Future) <> CNeighborhoodBytes) or
        (Length(APrompts[LIndex].Before) <> CNeighborhoodBytes) then
    begin
      raise EReadError.Create('Prompt neighborhood falls outside the development slice');
    end;
  end;
end;

function ContainsBytes(const AHaystack, ANeedle: RawByteString): Boolean;
begin
  Result := (ANeedle <> '') and (Pos(ANeedle, AHaystack) > 0);
end;

function AddDistinctGram(const AList: TStringList;
  const AGram: RawByteString): Boolean;
var
  LIndex: Integer;
begin
  LIndex := AList.IndexOf(String(AGram));
  Result := LIndex < 0;
  if Result then
  begin
    AList.Add(String(AGram));
  end;
end;

procedure ScoreWidth(const AOutput, APrompt: RawByteString;
  const APrompts: TPrompts; const AOwn, ARotated, AWidth: Integer;
  out AOwnCount, ARotatedCount, ABeforeCount: Integer;
  out AOwnWeight, ARotatedWeight, ABeforeWeight: Int64;
  out AGrams: Integer);
var
  LDocumentCount: Integer;
  LGram: RawByteString;
  LGrams: TStringList;
  LIndex: Integer;
  LPrompt: Integer;
  LWeight: Integer;
begin
  AOwnCount := 0;
  ARotatedCount := 0;
  ABeforeCount := 0;
  AOwnWeight := 0;
  ARotatedWeight := 0;
  ABeforeWeight := 0;
  AGrams := 0;
  LGrams := TStringList.Create;
  try
    LGrams.CaseSensitive := True;
    LGrams.Sorted := True;
    LGrams.Duplicates := dupIgnore;
    for LIndex := 1 to Length(AOutput) - AWidth + 1 do
    begin
      LGram := Copy(AOutput, LIndex, AWidth);
      if not ContainsBytes(APrompt, LGram) then
      begin
        AddDistinctGram(LGrams, LGram);
      end;
    end;
    AGrams := LGrams.Count;
    for LIndex := 0 to LGrams.Count - 1 do
    begin
      LGram := RawByteString(LGrams[LIndex]);
      LDocumentCount := 0;
      for LPrompt := 0 to High(APrompts) do
      begin
        Inc(LDocumentCount, Ord(ContainsBytes(APrompts[LPrompt].Future, LGram)));
      end;
      LWeight := 1 + Round(1000 * Ln((Length(APrompts) + 1.0) /
        (LDocumentCount + 1.0)));
      if ContainsBytes(APrompts[AOwn].Future, LGram) then
      begin
        Inc(AOwnCount);
        Inc(AOwnWeight, LWeight);
      end;
      if ContainsBytes(APrompts[ARotated].Future, LGram) then
      begin
        Inc(ARotatedCount);
        Inc(ARotatedWeight, LWeight);
      end;
      if ContainsBytes(APrompts[AOwn].Before, LGram) then
      begin
        Inc(ABeforeCount);
        Inc(ABeforeWeight, LWeight);
      end;
    end;
  finally
    LGrams.Free;
  end;
end;

procedure ScoreRows(var ARows: TRunRows; const APrompts: TPrompts);
var
  LIndex: Integer;
  LRotated: Integer;
begin
  for LIndex := 0 to High(ARows) do
  begin
    LRotated := FindPrompt(APrompts, (ARows[LIndex].Id +
      Length(APrompts) div 2) mod Length(APrompts));
    if LRotated < 0 then
    begin
      raise EReadError.Create('Rotated prompt id is missing');
    end;
    ScoreWidth(ARows[LIndex].Output, ARows[LIndex].Prompt, APrompts,
      ARows[LIndex].PromptIndex, LRotated, 4, ARows[LIndex].Own4,
      ARows[LIndex].Rotated4, ARows[LIndex].Before4,
      ARows[LIndex].OwnWeight4, ARows[LIndex].RotatedWeight4,
      ARows[LIndex].BeforeWeight4, ARows[LIndex].Grams4);
    ScoreWidth(ARows[LIndex].Output, ARows[LIndex].Prompt, APrompts,
      ARows[LIndex].PromptIndex, LRotated, 5, ARows[LIndex].Own5,
      ARows[LIndex].Rotated5, ARows[LIndex].Before5,
      ARows[LIndex].OwnWeight5, ARows[LIndex].RotatedWeight5,
      ARows[LIndex].BeforeWeight5, ARows[LIndex].Grams5);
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

procedure AddComparison(const AOwn, ARotated: Int64;
  var AWins, ATies, ALosses: Integer);
begin
  if AOwn > ARotated then
  begin
    Inc(AWins);
  end
  else if AOwn < ARotated then
  begin
    Inc(ALosses);
  end
  else
  begin
    Inc(ATies);
  end;
end;

procedure WriteReport(const APath: String; const ARows: TRunRows;
  const ALayout: String);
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
    WriteLn(LFile, 'kind', #9, 'id', #9, 'mode', #9, 'layout', #9,
      'grams4', #9, 'own4', #9, 'rotated4', #9, 'before4', #9,
      'own_weight4', #9, 'rotated_weight4', #9, 'before_weight4', #9,
      'grams5', #9, 'own5', #9, 'rotated5', #9, 'before5', #9,
      'own_weight5', #9, 'rotated_weight5', #9, 'before_weight5', #9,
      'count', #9, 'wins4', #9, 'ties4', #9, 'losses4', #9,
      'wins5', #9, 'ties5', #9, 'losses5');
    for LIndex := 0 to High(ARows) do
    begin
      LMode := ModeIndex(LStats, ARows[LIndex].Mode);
      Inc(LStats[LMode].Count);
      AddComparison(ARows[LIndex].OwnWeight4, ARows[LIndex].RotatedWeight4,
        LStats[LMode].Wins4, LStats[LMode].Ties4, LStats[LMode].Losses4);
      AddComparison(ARows[LIndex].OwnWeight5, ARows[LIndex].RotatedWeight5,
        LStats[LMode].Wins5, LStats[LMode].Ties5, LStats[LMode].Losses5);
      Inc(LStats[LMode].Own4, ARows[LIndex].Own4);
      Inc(LStats[LMode].Rotated4, ARows[LIndex].Rotated4);
      Inc(LStats[LMode].Before4, ARows[LIndex].Before4);
      Inc(LStats[LMode].OwnWeight4, ARows[LIndex].OwnWeight4);
      Inc(LStats[LMode].RotatedWeight4, ARows[LIndex].RotatedWeight4);
      Inc(LStats[LMode].BeforeWeight4, ARows[LIndex].BeforeWeight4);
      Inc(LStats[LMode].Grams4, ARows[LIndex].Grams4);
      Inc(LStats[LMode].Own5, ARows[LIndex].Own5);
      Inc(LStats[LMode].Rotated5, ARows[LIndex].Rotated5);
      Inc(LStats[LMode].Before5, ARows[LIndex].Before5);
      Inc(LStats[LMode].OwnWeight5, ARows[LIndex].OwnWeight5);
      Inc(LStats[LMode].RotatedWeight5, ARows[LIndex].RotatedWeight5);
      Inc(LStats[LMode].BeforeWeight5, ARows[LIndex].BeforeWeight5);
      Inc(LStats[LMode].Grams5, ARows[LIndex].Grams5);
      WriteLn(LFile, 'row', #9, ARows[LIndex].Id, #9,
        ARows[LIndex].Mode, #9,
        ALayout, #9,
        ARows[LIndex].Grams4, #9, ARows[LIndex].Own4, #9,
        ARows[LIndex].Rotated4, #9, ARows[LIndex].Before4, #9,
        ARows[LIndex].OwnWeight4, #9, ARows[LIndex].RotatedWeight4, #9,
        ARows[LIndex].BeforeWeight4, #9, ARows[LIndex].Grams5, #9,
        ARows[LIndex].Own5, #9, ARows[LIndex].Rotated5, #9,
        ARows[LIndex].Before5, #9, ARows[LIndex].OwnWeight5, #9,
        ARows[LIndex].RotatedWeight5, #9, ARows[LIndex].BeforeWeight5,
        #9#9#9#9#9#9#9#9);
    end;
    for LMode := 0 to High(LStats) do
    begin
      WriteLn(LFile, 'summary', #9#9, LStats[LMode].Name, #9,
        ALayout, #9,
        LStats[LMode].Grams4, #9, LStats[LMode].Own4, #9,
        LStats[LMode].Rotated4, #9, LStats[LMode].Before4, #9,
        LStats[LMode].OwnWeight4, #9, LStats[LMode].RotatedWeight4, #9,
        LStats[LMode].BeforeWeight4, #9, LStats[LMode].Grams5, #9,
        LStats[LMode].Own5, #9, LStats[LMode].Rotated5, #9,
        LStats[LMode].Before5, #9, LStats[LMode].OwnWeight5, #9,
        LStats[LMode].RotatedWeight5, #9, LStats[LMode].BeforeWeight5,
        #9, LStats[LMode].Count, #9, LStats[LMode].Wins4, #9,
        LStats[LMode].Ties4, #9, LStats[LMode].Losses4, #9,
        LStats[LMode].Wins5, #9, LStats[LMode].Ties5, #9,
        LStats[LMode].Losses5);
    end;
  finally
    CloseFile(LFile);
  end;
end;

procedure Run;
var
  LData: RawByteString;
  LLayout: String;
  LPrompts: TPrompts;
  LRows: TRunRows;
begin
  if ParamCount <> 3 then
  begin
    Usage;
    Halt(2);
  end;
  if SameFileName(ExpandFileName(ParamStr(2)),
    ExpandFileName(ParamStr(3))) then
  begin
    raise EArgumentException.Create('Run and report paths must differ');
  end;
  LData := ReadDevelopment(ParamStr(1));
  ReadRun(ParamStr(2), LRows);
  BuildPrompts(LData, LRows, LPrompts, LLayout);
  ScoreRows(LRows, LPrompts);
  WriteReport(ParamStr(3), LRows, LLayout);
  WriteLn('rows=', Length(LRows), ' prompts=', Length(LPrompts),
    ' layout=', LLayout, ' prompt_bytes=', Length(LPrompts[0].Bytes),
    ' future_skip=', Max(CFutureSkip, LRows[0].ExpectedBytes),
    ' neighborhood_bytes=', CNeighborhoodBytes);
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
