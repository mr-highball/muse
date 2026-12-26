(*
Copyright (c) 2026 mr-highball
SPDX-License-Identifier: LicenseRef-Muse-NC-1.0
Muse - noncommercial research and use with attribution.
Commercial use requires written permission. See LICENSE and NOTICE.md.
*)
program MuseThemisReview;

{$mode delphi}
{$H+}

uses
  Classes,
  SysUtils,
  muse.themis,
  muse.themis.types;

const
  CHeader = 'ID'#9'Key'#9'Mechanism'#9'F1'#9'F2'#9'F3'#9'F4'#9'F5'#9'F6'#9+
    'F7'#9'F8'#9'F9'#9'F10'#9'Total'#9'Stress'#9'Critique'#9'Selected';
  CMaximumFileBytes = 2 * 1024 * 1024;
  CFamilyCount = 10;
  CRowsPerFamily = 50;
  CRowCount = CFamilyCount * CRowsPerFamily;

type
  TStringArray = array of String;
  TReviewRow = record
    Fields: TStringArray;
    Id: String;
    Key: String;
    Mechanism: String;
    Total: Integer;
    Selected: Boolean;
    Family: Char;
    FamilyRank: Integer;
    GlobalRank: Integer;
    RegistryClass: String;
    Similar: String;
    ScoreTwin: String;
  end;
  TReviewRows = array of TReviewRow;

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
    Inc(LCount, Ord(ALine[LIndex] = #9));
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

function IsKey(const AValue: String): Boolean;
var
  LChar: Char;
begin
  Result := (AValue <> '') and (AValue[1] <> '-') and
    (AValue[Length(AValue)] <> '-');
  if not Result then
  begin
    Exit;
  end;
  for LChar in AValue do
  begin
    if not (LChar in ['a'..'z', '0'..'9', '-']) then
    begin
      Exit(False);
    end;
  end;
end;

function IsStress(const AValue: String): Boolean;
var
  LChar: Char;
begin
  Result := Length(AValue) = 8;
  if not Result then
  begin
    Exit;
  end;
  for LChar in AValue do
  begin
    if not (LChar in ['P', 'A', 'R', 'X']) then
    begin
      Exit(False);
    end;
  end;
end;

function JoinFields(const AFields: TStringArray): String;
var
  LIndex: Integer;
begin
  Result := '';
  for LIndex := 0 to High(AFields) do
  begin
    if LIndex > 0 then
    begin
      Result := Result + #9;
    end;
    Result := Result + AFields[LIndex];
  end;
end;

function WordSet(const AValue: String): TStringList;
var
  LChar: Char;
  LText: String;
  LWord: String;
begin
  Result := TStringList.Create;
  Result.Sorted := True;
  Result.Duplicates := dupIgnore;
  Result.CaseSensitive := True;
  LText := LowerCase(AValue);
  LWord := '';
  for LChar in LText + ' ' do
  begin
    if LChar in ['a'..'z', '0'..'9'] then
    begin
      LWord := LWord + LChar;
    end
    else if LWord <> '' then
    begin
      if Length(LWord) >= 3 then
      begin
        Result.Add(LWord);
      end;
      LWord := '';
    end;
  end;
end;

function Similarity(const ALeft, ARight: String): Double;
var
  LCommon: Integer;
  LIndex: Integer;
  LLeft: TStringList;
  LRight: TStringList;
begin
  LLeft := WordSet(ALeft);
  LRight := WordSet(ARight);
  try
    if (LLeft.Count < 4) or (LRight.Count < 4) then
    begin
      Exit(0);
    end;
    LCommon := 0;
    for LIndex := 0 to LLeft.Count - 1 do
    begin
      Inc(LCommon, Ord(LRight.IndexOf(LLeft[LIndex]) >= 0));
    end;
    Result := LCommon / (LLeft.Count + LRight.Count - LCommon);
  finally
    LRight.Free;
    LLeft.Free;
  end;
end;

procedure ReadFamily(const ADirectory: String; const AFirst, ASecond: Char;
  var ARows: TReviewRows; var ACount: Integer);
var
  LExpected: String;
  LFields: TStringArray;
  LFile: TStringList;
  LIndex: Integer;
  LPath: String;
  LRow: TReviewRow;
  LScore: Integer;
  LSelected: Integer;
  LSum: Integer;
begin
  LPath := IncludeTrailingPathDelimiter(ADirectory) + AFirst + ASecond + '.tsv';
  if not FileExists(LPath) then
  begin
    raise EReadError.Create('Missing review ledger ' + LPath);
  end;
  LFile := TStringList.Create;
  try
    LFile.LoadFromFile(LPath);
    if (LFile.Text.Length > CMaximumFileBytes) or
      (LFile.Count <> 2 * CRowsPerFamily + 1) or (LFile[0] <> CHeader) then
    begin
      raise EReadError.Create('Invalid review ledger shape ' + LPath);
    end;
    for LIndex := 1 to LFile.Count - 1 do
    begin
      LFields := SplitTabs(LFile[LIndex]);
      if Length(LFields) <> 17 then
      begin
        raise EReadError.Create('Expected 17 fields at ' + LPath + ':' +
          IntToStr(LIndex + 1));
      end;
      LRow := Default(TReviewRow);
      LRow.Fields := LFields;
      LRow.Id := LFields[0];
      LRow.Key := LFields[1];
      LRow.Mechanism := LFields[2];
      if LIndex <= CRowsPerFamily then
      begin
        LRow.Family := AFirst;
        LExpected := AFirst + Format('%.2d', [LIndex]);
      end
      else
      begin
        LRow.Family := ASecond;
        LExpected := ASecond + Format('%.2d', [LIndex - CRowsPerFamily]);
      end;
      if LRow.Id <> LExpected then
      begin
        raise EReadError.Create('Unexpected review ID ' + LRow.Id +
          ', expected ' + LExpected);
      end;
      if not IsKey(LRow.Key) or (LRow.Mechanism = '') or
        not IsStress(LFields[14]) or (Length(LFields[15]) < 20) then
      begin
        raise EReadError.Create('Invalid review text at ' + LRow.Id);
      end;
      LSum := 0;
      for LScore := 3 to 12 do
      begin
        if not TryStrToInt(LFields[LScore], LSelected) or
          (LSelected < 0) or (LSelected > 10) then
        begin
          raise EReadError.Create('Invalid factor at ' + LRow.Id);
        end;
        Inc(LSum, LSelected);
      end;
      if not TryStrToInt(LFields[13], LRow.Total) or
        (LRow.Total <> LSum) then
      begin
        raise EReadError.Create('Invalid total at ' + LRow.Id);
      end;
      if not TryStrToInt(LFields[16], LSelected) or
        not (LSelected in [0, 1]) then
      begin
        raise EReadError.Create('Invalid selection at ' + LRow.Id);
      end;
      LRow.Selected := LSelected = 1;
      ARows[ACount] := LRow;
      Inc(ACount);
    end;
  finally
    LFile.Free;
  end;
end;

procedure ValidateUnique(const ARows: TReviewRows);
var
  LIndex: Integer;
  LPrior: Integer;
begin
  for LIndex := 0 to High(ARows) do
  begin
    for LPrior := 0 to LIndex - 1 do
    begin
      if ARows[LIndex].Id = ARows[LPrior].Id then
      begin
        raise EReadError.Create('Duplicate review ID ' + ARows[LIndex].Id);
      end;
      if ARows[LIndex].Key = ARows[LPrior].Key then
      begin
        raise EReadError.Create('Duplicate provider key ' + ARows[LIndex].Key);
      end;
    end;
  end;
end;

procedure RankRows(var ARows: TReviewRows);
var
  LIndex: Integer;
  LOther: Integer;
begin
  for LIndex := 0 to High(ARows) do
  begin
    ARows[LIndex].FamilyRank := 1;
    ARows[LIndex].GlobalRank := 1;
    for LOther := 0 to High(ARows) do
    begin
      if ARows[LOther].Total > ARows[LIndex].Total then
      begin
        Inc(ARows[LIndex].GlobalRank);
        if ARows[LOther].Family = ARows[LIndex].Family then
        begin
          Inc(ARows[LIndex].FamilyRank);
        end;
      end;
    end;
  end;
end;

procedure FindSimilar(var ARows: TReviewRows; out APairs, AExact,
  ACrossFamily, ASelected: Integer);
var
  LIndex: Integer;
  LOther: Integer;
  LSimilarity: Double;
begin
  APairs := 0;
  AExact := 0;
  ACrossFamily := 0;
  ASelected := 0;
  for LIndex := 0 to High(ARows) do
  begin
    for LOther := LIndex + 1 to High(ARows) do
    begin
      LSimilarity := Similarity(ARows[LIndex].Mechanism,
        ARows[LOther].Mechanism);
      if LSimilarity >= 0.72 then
      begin
        Inc(APairs);
        Inc(AExact, Ord(ARows[LIndex].Mechanism = ARows[LOther].Mechanism));
        Inc(ACrossFamily, Ord(ARows[LIndex].Family <> ARows[LOther].Family));
        Inc(ASelected, Ord(ARows[LIndex].Selected or ARows[LOther].Selected));
        if ARows[LIndex].Similar = '' then
        begin
          ARows[LIndex].Similar := ARows[LOther].Id;
        end
        else
        begin
          ARows[LIndex].Similar := ARows[LIndex].Similar + ',' + ARows[LOther].Id;
        end;
        if ARows[LOther].Similar = '' then
        begin
          ARows[LOther].Similar := ARows[LIndex].Id;
        end
        else
        begin
          ARows[LOther].Similar := ARows[LOther].Similar + ',' + ARows[LIndex].Id;
        end;
      end;
    end;
  end;
end;

function FindRow(const ARows: TReviewRows; const AId: String): Integer;
begin
  for Result := 0 to High(ARows) do
  begin
    if ARows[Result].Id = AId then
    begin
      Exit;
    end;
  end;
  Result := -1;
end;

procedure MatchRegistry(var ARows: TReviewRows);
var
  LEntry: TThemisEntry;
  LIndex: Integer;
  LRow: Integer;
  LSeen: array of Boolean;
begin
  SetLength(LSeen, Length(ARows));
  if ThemisCount <> CFamilyCount * 5 then
  begin
    raise EReadError.Create('Expected 50 registered Themis providers, found ' +
      IntToStr(ThemisCount));
  end;
  for LIndex := 0 to ThemisCount - 1 do
  begin
    LEntry := ThemisEntry(LIndex);
    for LRow := 0 to LIndex - 1 do
    begin
      if ThemisEntry(LRow).Provider = LEntry.Provider then
      begin
        raise EReadError.Create('Registry reuses scoring class ' +
          LEntry.Provider.ClassName);
      end;
    end;
    LRow := FindRow(ARows, LEntry.Id);
    if (LRow < 0) or not ARows[LRow].Selected or
      (ARows[LRow].Key <> LEntry.Key) then
    begin
      raise EReadError.Create('Registry does not match selected review ' +
        LEntry.Id + '/' + LEntry.Key);
    end;
    if LSeen[LRow] then
    begin
      raise EReadError.Create('Registry repeats review ' + LEntry.Id);
    end;
    LSeen[LRow] := True;
    ARows[LRow].RegistryClass := LEntry.Provider.ClassName;
  end;
  for LIndex := 0 to High(ARows) do
  begin
    if ARows[LIndex].Selected <> LSeen[LIndex] then
    begin
      raise EReadError.Create('Selected review is absent from registry ' +
        ARows[LIndex].Id);
    end;
  end;
end;

procedure Fixture(const AIndex: Integer; out AFrame: TThemisFrame);
var
  LPoint: Integer;
begin
  AFrame := Default(TThemisFrame);
  case AIndex of
    0: AFrame.Output := '';
    1: AFrame.Output := 'a';
    2: AFrame.Output := 'aaaaaaaaaaaa';
    3: AFrame.Output := 'abcabcabcxyz';
    4: AFrame.Output := #0#1#2#3#4#5#6#7#8#9;
    5: AFrame.Output := 'abcdefghijklmno';
    6: AFrame.Output := 'ababaXababaY';
    7: AFrame.Output := #255#0#255#0#128#64#128#64;
    else AFrame.Output := 'aabc';
  end;
  AFrame.Prompt := 'prompt' + Chr(Ord('0') + AIndex);
  AFrame.Terminal := (AIndex and 1) = 0;
  AFrame.HasEvidence := True;
  AFrame.Evidence.Relevance := (AIndex + 1) / 10;
  AFrame.Evidence.Coherence := (9 - AIndex) / 10;
  AFrame.Evidence.Completeness := (AIndex + 2) / 11;
  AFrame.Evidence.Grounding := (8 - AIndex) / 9;
  AFrame.Evidence.Novelty := (AIndex + 1) / 9;
  AFrame.Evidence.CoverageKnown := True;
  AFrame.Path.Edges := AIndex + 1;
  AFrame.Path.Joins := AIndex div 2;
  AFrame.Path.Conditioned := AIndex mod 4;
  AFrame.Path.CloudLinks := AIndex mod 3;
  AFrame.Path.Support := 0.5 * AFrame.Path.Edges;
  SetLength(AFrame.Points, Length(AFrame.Output));
  for LPoint := 0 to High(AFrame.Points) do
  begin
    AFrame.Points[LPoint].Conditional :=
      (1 + ((LPoint + AIndex) mod 8)) / 10;
    AFrame.Points[LPoint].Marginal :=
      (1 + ((2 * LPoint + AIndex) mod 7)) / 10;
    AFrame.Points[LPoint].Depth := (LPoint + AIndex) mod 6;
  end;
  if AIndex = 8 then
  begin
    for LPoint := 0 to High(AFrame.Points) do
    begin
      AFrame.Points[LPoint].Depth := 2;
    end;
  end;
end;

function SameScores(const ALeft, ARight: TThemisClass): Boolean;
var
  LActive: Integer;
  LFrame: TThemisFrame;
  LIndex: Integer;
  LLeft: TThemisProvider;
  LLeftActive: Boolean;
  LLeftValue: Double;
  LRight: TThemisProvider;
  LRightActive: Boolean;
  LRightValue: Double;
  LVariant: Integer;
begin
  Result := False;
  LActive := 0;
  LLeft := ALeft.Create;
  LRight := ARight.Create;
  try
    for LIndex := 0 to 8 do
    begin
      Fixture(LIndex, LFrame);
      for LVariant := 0 to ThemisLastVariant do
      begin
        LLeftValue := 0;
        LRightValue := 0;
        LLeftActive := LLeft.Score(LFrame, LVariant, LLeftValue);
        LRightActive := LRight.Score(LFrame, LVariant, LRightValue);
        if LLeftActive <> LRightActive then
        begin
          Exit;
        end;
        if LLeftActive then
        begin
          Inc(LActive);
          if Abs(LLeftValue - LRightValue) > 1e-10 then
          begin
            Exit;
          end;
        end;
      end;
    end;
    Result := LActive >= 4;
  finally
    LRight.Free;
    LLeft.Free;
  end;
end;

procedure FindScoreTwins(var ARows: TReviewRows; out APairs: Integer);
var
  LLeft: Integer;
  LLeftRow: Integer;
  LRight: Integer;
  LRightRow: Integer;
begin
  APairs := 0;
  for LLeft := 0 to ThemisCount - 1 do
  begin
    for LRight := LLeft + 1 to ThemisCount - 1 do
    begin
      if SameScores(ThemisEntry(LLeft).Provider,
        ThemisEntry(LRight).Provider) then
      begin
        Inc(APairs);
        LLeftRow := FindRow(ARows, ThemisEntry(LLeft).Id);
        LRightRow := FindRow(ARows, ThemisEntry(LRight).Id);
        ARows[LLeftRow].ScoreTwin := ARows[LRightRow].Id;
        ARows[LRightRow].ScoreTwin := ARows[LLeftRow].Id;
      end;
    end;
  end;
end;

procedure ValidateFamilies(const ARows: TReviewRows);
var
  LFamily: Char;
  LIndex: Integer;
  LSelected: Integer;
  LTotal: Integer;
begin
  for LFamily := 'A' to 'J' do
  begin
    LSelected := 0;
    LTotal := 0;
    for LIndex := 0 to High(ARows) do
    begin
      if ARows[LIndex].Family = LFamily then
      begin
        Inc(LTotal);
        Inc(LSelected, Ord(ARows[LIndex].Selected));
      end;
    end;
    if (LTotal <> CRowsPerFamily) or (LSelected <> 5) then
    begin
      raise EReadError.Create('Family ' + LFamily + ' has ' +
        IntToStr(LTotal) + ' rows and ' + IntToStr(LSelected) + ' selections');
    end;
  end;
end;

procedure WriteReport(const APath: String; const ARows: TReviewRows);
var
  LFile: TextFile;
  LIndex: Integer;
begin
  if FileExists(APath) or DirectoryExists(APath) then
  begin
    raise EWriteError.Create('Report path must be new');
  end;
  AssignFile(LFile, APath);
  Rewrite(LFile);
  try
    WriteLn(LFile, CHeader, #9, 'FamilyRank', #9, 'GlobalRank', #9,
      'RegistryClass', #9, 'SimilarMechanism', #9, 'SimilarScore');
    for LIndex := 0 to High(ARows) do
    begin
      WriteLn(LFile, JoinFields(ARows[LIndex].Fields), #9,
        ARows[LIndex].FamilyRank, #9, ARows[LIndex].GlobalRank, #9,
        ARows[LIndex].RegistryClass, #9, ARows[LIndex].Similar, #9,
        ARows[LIndex].ScoreTwin);
    end;
  finally
    CloseFile(LFile);
  end;
end;

procedure Main;
var
  LCount: Integer;
  LCrossFamily: Integer;
  LDirectory: String;
  LExact: Integer;
  LFamily: Integer;
  LPairs: Integer;
  LReport: String;
  LRows: TReviewRows;
  LScorePairs: Integer;
  LSelectedSimilar: Integer;
begin
  if ParamCount <> 2 then
  begin
    raise EArgumentException.Create(
      'Usage: muse.themisreview SOURCE_DIRECTORY NEW_REPORT.tsv');
  end;
  LDirectory := ExpandFileName(ParamStr(1));
  LReport := ExpandFileName(ParamStr(2));
  SetLength(LRows, CRowCount);
  LCount := 0;
  for LFamily := 0 to 4 do
  begin
    ReadFamily(LDirectory, Chr(Ord('A') + 2 * LFamily),
      Chr(Ord('A') + 2 * LFamily + 1), LRows, LCount);
  end;
  if LCount <> CRowCount then
  begin
    raise EReadError.Create('Expected 500 review rows');
  end;
  ValidateUnique(LRows);
  ValidateFamilies(LRows);
  RankRows(LRows);
  FindSimilar(LRows, LPairs, LExact, LCrossFamily, LSelectedSimilar);
  MatchRegistry(LRows);
  FindScoreTwins(LRows, LScorePairs);
  WriteReport(LReport, LRows);
  WriteLn('PASS rows=', Length(LRows), ' selected=', ThemisCount,
    ' configurations=', ThemisCount * (ThemisLastVariant + 1),
    ' similar_pairs=', LPairs, ' exact_pairs=', LExact,
    ' cross_family_pairs=', LCrossFamily,
    ' selected_similar_pairs=', LSelectedSimilar,
    ' score_twin_pairs=', LScorePairs);
end;

begin
  try
    Main;
  except
    on LException: Exception do
    begin
      WriteLn(StdErr, LException.ClassName, ': ', LException.Message);
      Halt(1);
    end;
  end;
end.
