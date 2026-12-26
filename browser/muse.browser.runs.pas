(*
Copyright (c) 2026 mr-highball
SPDX-License-Identifier: LicenseRef-Muse-NC-1.0
Muse - noncommercial research and use with attribution.
Commercial use requires written permission. See LICENSE and NOTICE.md.
*)
unit muse.browser.runs;

{$mode delphi}
{$H+}

interface

uses
  SysUtils;

const
  MaxRunBytes = 16777216;
  MaxRunRows = 20000;

type
  TRunFormat = (rfNeon, rfStopTrial, rfInputs);

  TRunRow = record
    Id: String;
    GroupId: String;
    Domain: String;
    Kind: String;
    PromptHex: String;
    HistoryHex: String;
    OutputHex: String;
    ExpectedHex: String;
    Reason: String;
    Budget: String;
    Cause: String;
    Latency: String;
    ColdBytes: String;
    WarmBytes: String;
    Votes: String;
    Abstained: String;
    Islands: String;
    Clouds: String;
    LookupLimited: String;
    CloudLimited: String;
    Early: String;
    Overrun: String;
    ModeKey: String;
    HasPrompt: Boolean;
    TrueEnd: Boolean;
    EndQualified: Boolean;
    Exact: Boolean;
    MatchBytes: Integer;
  end;
  TRunRows = array of TRunRow;
  TRunModes = array of String;

  TRunReport = record
    Format: TRunFormat;
    Rows: TRunRows;
    Modes: TRunModes;
    EndFlagsComplete: Boolean;
  end;

  TRunResult = (rrWin, rrLoss, rrChanged, rrSame, rrOnlyA, rrOnlyB,
    rrDuplicate, rrConflict);

  TRunPair = record
    LeftIndex: Integer;
    RightIndex: Integer;
    Outcome: TRunResult;
    Issue: String;
    InputIndex: Integer;
    IsEnd: Boolean;
  end;
  TRunPairs = array of TRunPair;

function ParseRunReport(const AText: String; const AInputs: Boolean;
  out AReport: TRunReport; out AError: String): Boolean;
function CompareRuns(const ABase, ATest, AInputs: TRunReport;
  out APairs: TRunPairs; out AError: String): Boolean;

implementation

const
  MaxRunColumns = 96;
  MaxRunFieldBytes = 1048576;
  MaxRunHistoryFrames = 256;
  MaxRunModes = 256;

type
  TStringArray = array of String;
  TRunIndexEntry = record
    Key: String;
    RowIndex: Integer;
  end;
  TRunIndex = array of TRunIndexEntry;

function SplitFields(const ALine: String; out AFields: TStringArray;
  out AError: String): Boolean;
var
  LI: Integer;
  LStart: Integer;
begin
  AFields := nil;
  AError := '';
  LStart := 1;
  for LI := 1 to Length(ALine) + 1 do
  begin
    if (LI > Length(ALine)) or (ALine[LI] = #9) then
    begin
      if Length(AFields) >= MaxRunColumns then
      begin
        AError := 'too many TSV columns';
        Exit(False);
      end;
      SetLength(AFields, Length(AFields) + 1);
      AFields[High(AFields)] := Copy(ALine, LStart, LI - LStart);
      if Length(AFields[High(AFields)]) > MaxRunFieldBytes then
      begin
        AError := 'TSV field exceeds limit';
        Exit(False);
      end;
      LStart := LI + 1;
    end;
  end;
  Result := True;
end;

function ColumnIndex(const AHeader: TStringArray; const AName: String): Integer;
var
  LI: Integer;
begin
  for LI := 0 to High(AHeader) do
  begin
    if AHeader[LI] = AName then
    begin
      Exit(LI);
    end;
  end;
  Result := -1;
end;

function ValidateHeader(var AHeader: TStringArray; out AError: String): Boolean;
var
  LI: Integer;
  LJ: Integer;
begin
  for LI := 0 to High(AHeader) do
  begin
    AHeader[LI] := LowerCase(Trim(AHeader[LI]));
    if (AHeader[LI] = '') or (Length(AHeader[LI]) > 128) then
    begin
      AError := 'TSV column names must have 1 to 128 characters';
      Exit(False);
    end;
    for LJ := 0 to LI - 1 do
    begin
      if AHeader[LI] = AHeader[LJ] then
      begin
        AError := 'duplicate TSV column: ' + Trim(AHeader[LI]);
        Exit(False);
      end;
    end;
  end;
  Result := True;
end;

function HasColumns(const AHeader: TStringArray;
  const ANames: array of String; out AMissing: String): Boolean;
var
  LI: Integer;
begin
  for LI := Low(ANames) to High(ANames) do
  begin
    if ColumnIndex(AHeader, ANames[LI]) < 0 then
    begin
      AMissing := ANames[LI];
      Exit(False);
    end;
  end;
  Result := True;
end;

function HexPrefixBytes(const AOutput, AExpected: String): Integer;
var
  LI: Integer;
  LLimit: Integer;
begin
  Result := 0;
  LLimit := Length(AOutput);
  if Length(AExpected) < LLimit then
  begin
    LLimit := Length(AExpected);
  end;
  LI := 1;
  while (LI <= LLimit) and (AOutput[LI] = AExpected[LI]) do
  begin
    Inc(LI);
  end;
  Result := (LI - 1) div 2;
end;

function AddMode(var AModes: TRunModes; const AMode: String): Boolean;
var
  LI: Integer;
begin
  for LI := 0 to High(AModes) do
  begin
    if AModes[LI] = AMode then
    begin
      Exit(True);
    end;
  end;
  if Length(AModes) >= MaxRunModes then
  begin
    Exit(False);
  end;
  SetLength(AModes, Length(AModes) + 1);
  AModes[High(AModes)] := AMode;
  Result := True;
end;

function FieldValue(const AFields: TStringArray; const AIndex: Integer): String;
begin
  if (AIndex < 0) or (AIndex > High(AFields)) then
  begin
    Exit('');
  end;
  Result := Trim(AFields[AIndex]);
end;

function NormalizeHex(const AValue: String; out AHex: String): Boolean;
var
  LCh: Char;
  LI: Integer;
begin
  AHex := UpperCase(Trim(AValue));
  if AHex = '-' then
  begin
    AHex := '';
  end;
  if Odd(Length(AHex)) then
  begin
    Exit(False);
  end;
  for LI := 1 to Length(AHex) do
  begin
    LCh := AHex[LI];
    if not (LCh in ['0'..'9', 'A'..'F']) then
    begin
      Exit(False);
    end;
  end;
  Result := True;
end;

function NormalizeHistory(const AValue: String; out AHistory: String): Boolean;
var
  LFrames: Integer;
  LIndex: Integer;
  LStart: Integer;
begin
  AHistory := UpperCase(StringReplace(Trim(AValue), ';', '|', [rfReplaceAll]));
  if AHistory = '-' then
  begin
    AHistory := '';
  end;
  LFrames := 1;
  LStart := 1;
  for LIndex := 1 to Length(AHistory) do
  begin
    if AHistory[LIndex] = '|' then
    begin
      Inc(LFrames);
      if (LFrames > MaxRunHistoryFrames) or Odd(LIndex - LStart) then
      begin
        Exit(False);
      end;
      LStart := LIndex + 1;
    end
    else if not (AHistory[LIndex] in ['0'..'9', 'A'..'F']) then
    begin
      Exit(False);
    end;
  end;
  Result := not Odd(Length(AHistory) + 1 - LStart);
end;

function ParseInteger(const AValue: String; out AResult: Integer): Boolean;
var
  LIndex: Integer;
begin
  if AValue = '-1' then
  begin
    AResult := -1;
    Exit(True);
  end;
  AResult := 0;
  for LIndex := 1 to Length(AValue) do
  begin
    if not (AValue[LIndex] in ['0'..'9']) then
    begin
      Exit(False);
    end;
    AResult := AResult * 10 + Ord(AValue[LIndex]) - Ord('0');
    if AResult > MaxRunFieldBytes div 2 then
    begin
      Exit(False);
    end;
  end;
  Result := AValue <> '';
end;

function FlagValue(const AValue: String): String;
begin
  Result := Trim(AValue);
  if (Result <> '') and (Result <> '0') and (Result <> '1') then
  begin
    Result := '';
  end;
end;

function ValidFlag(const AValue: String): Boolean;
var
  LValue: String;
begin
  LValue := Trim(AValue);
  Result := (LValue = '') or (LValue = '0') or (LValue = '1');
end;

function IsOne(const AValue: String): Boolean;
begin
  Result := Trim(AValue) = '1';
end;

procedure AppendPair(var APairs: TRunPairs; var ACount: Integer;
  const ALeft, ARight: Integer;
  const AOutcome: TRunResult; const AIssue: String; const AInput: Integer;
  const AIsEnd: Boolean);
begin
  APairs[ACount].LeftIndex := ALeft;
  APairs[ACount].RightIndex := ARight;
  APairs[ACount].Outcome := AOutcome;
  APairs[ACount].Issue := AIssue;
  APairs[ACount].InputIndex := AInput;
  APairs[ACount].IsEnd := AIsEnd;
  Inc(ACount);
end;

function RowKey(const ARow: TRunRow; const AFormat: TRunFormat): String;
begin
  if AFormat = rfStopTrial then
  begin
    Result := ARow.Id + #0 + ARow.GroupId;
  end
  else
  begin
    Result := ARow.Id;
  end;
end;

procedure SortIndex(var AIndex, ABuffer: TRunIndex; const ALeft, ARight: Integer);
var
  LMiddle: Integer;
  LLeft: Integer;
  LRight: Integer;
  LIndex: Integer;
begin
  if ALeft >= ARight then
  begin
    Exit;
  end;
  LMiddle := (ALeft + ARight) div 2;
  SortIndex(AIndex, ABuffer, ALeft, LMiddle);
  SortIndex(AIndex, ABuffer, LMiddle + 1, ARight);
  if AIndex[LMiddle].Key <= AIndex[LMiddle + 1].Key then
  begin
    Exit;
  end;
  LLeft := ALeft;
  LRight := LMiddle + 1;
  for LIndex := ALeft to ARight do
  begin
    if (LRight > ARight) or ((LLeft <= LMiddle) and
      (AIndex[LLeft].Key <= AIndex[LRight].Key)) then
    begin
      ABuffer[LIndex] := AIndex[LLeft];
      Inc(LLeft);
    end
    else
    begin
      ABuffer[LIndex] := AIndex[LRight];
      Inc(LRight);
    end;
  end;
  for LIndex := ALeft to ARight do
  begin
    AIndex[LIndex] := ABuffer[LIndex];
  end;
end;

function BuildIndex(const ARows: TRunRows;
  const AFormat: TRunFormat): TRunIndex;
var
  LBuffer: TRunIndex;
  LI: Integer;
begin
  Result := nil;
  SetLength(Result, Length(ARows));
  for LI := 0 to High(ARows) do
  begin
    Result[LI].Key := RowKey(ARows[LI], AFormat);
    Result[LI].RowIndex := LI;
  end;
  if Length(Result) > 1 then
  begin
    SetLength(LBuffer, Length(Result));
    SortIndex(Result, LBuffer, 0, High(Result));
  end;
end;

procedure IndexRange(const AIndex: TRunIndex; const AKey: String;
  out AFirst, ACount: Integer);
var
  LHigh: Integer;
  LLow: Integer;
  LMid: Integer;
begin
  LLow := 0;
  LHigh := Length(AIndex);
  while LLow < LHigh do
  begin
    LMid := (LLow + LHigh) div 2;
    if AIndex[LMid].Key < AKey then
    begin
      LLow := LMid + 1;
    end
    else
    begin
      LHigh := LMid;
    end;
  end;
  AFirst := LLow;
  { Only absence, a unique match and ambiguity matter. A file of duplicate
    IDs must not cause a full scan per row. }
  while (LLow < Length(AIndex)) and (LLow < AFirst + 2) and
    (AIndex[LLow].Key = AKey) do
  begin
    Inc(LLow);
  end;
  ACount := LLow - AFirst;
end;

function ParseRunReport(const AText: String; const AInputs: Boolean;
  out AReport: TRunReport; out AError: String): Boolean;
var
  LCapacity: Integer;
  LCount: Integer;
  LFields: TStringArray;
  LHeader: TStringArray;
  LLine: String;
  LLineNo: Integer;
  LNext: Integer;
  LPos: Integer;
  LRow: TRunRow;
  LExpected: String;
  function C(const AName: String): Integer;
  begin
    Result := ColumnIndex(LHeader, AName);
  end;
  function V(const AName: String): String;
  begin
    Result := FieldValue(LFields, C(AName));
  end;
begin
  AReport := Default(TRunReport);
  AError := '';
  LCapacity := 0;
  LCount := 0;
  if Length(AText) > MaxRunBytes then
  begin
    AError := 'report exceeds 16 MiB limit';
    Exit(False);
  end;
  if Pos(#0, AText) > 0 then
  begin
    AError := 'report contains a NUL byte';
    Exit(False);
  end;
  LPos := 1;
  LLineNo := 0;
  LHeader := nil;
  while LPos <= Length(AText) + 1 do
  begin
    LNext := LPos;
    while (LNext <= Length(AText)) and not (AText[LNext] in [#10, #13]) do
    begin
      Inc(LNext);
    end;
    LLine := Copy(AText, LPos, LNext - LPos);
    while (LNext <= Length(AText)) and (AText[LNext] in [#10, #13]) do
    begin
      Inc(LNext);
    end;
    LPos := LNext;
    Inc(LLineNo);
    if Trim(LLine) = '' then
    begin
      if LPos > Length(AText) then
      begin
        Break;
      end;
      Continue;
    end;
    if not SplitFields(LLine, LFields, AError) then
    begin
      AError := 'line ' + IntToStr(LLineNo) + ': ' + AError;
      Exit(False);
    end;
    if Length(LHeader) = 0 then
    begin
      LHeader := Copy(LFields, 0, Length(LFields));
      if not ValidateHeader(LHeader, AError) then
      begin
        Exit(False);
      end;
      if AInputs then
      begin
        AReport.Format := rfInputs;
        if not HasColumns(LHeader, ['id', 'group_id', 'domain',
          'record_kind', 'history_hex', 'prompt_hex', 'expected_hex',
          'true_end', 'truncated', 'censored'], AError) then
        begin
          AError := 'input TSV is missing required column: ' + AError;
          Exit(False);
        end;
      end
      else if (C('id') >= 0) and (C('matched_prefix_b') >= 0) then
      begin
        AReport.Format := rfNeon;
        if not HasColumns(LHeader, ['id', 'group_id', 'domain',
          'record_kind', 'expected_hex', 'output_hex', 'reason',
          'budget_kind', 'exact_match', 'true_end', 'matched_prefix_b'],
          AError) then
        begin
          AError := 'Neon TSV is missing required column: ' + AError;
          Exit(False);
        end;
        AReport.EndFlagsComplete := (C('truncated') >= 0) and
          (C('censored') >= 0);
      end
      else if (C('index') >= 0) and (C('offset') >= 0) and
        (C('reference_hex') >= 0) and (C('match') >= 0) then
      begin
        AReport.Format := rfStopTrial;
        if not HasColumns(LHeader, ['policy', 'stop_mode', 'cloud_mode',
          'index', 'offset', 'prompt_hex', 'output_hex', 'reference_hex',
          'match', 'reason', 'budget'], AError) then
        begin
          AError := 'stoptrial TSV is missing required column: ' + AError;
          Exit(False);
        end;
      end
      else
      begin
        AError := 'unrecognized run TSV header';
        Exit(False);
      end;
      Continue;
    end;
    if Length(LFields) <> Length(LHeader) then
    begin
      AError := 'line ' + IntToStr(LLineNo) +
        ': field count differs from header';
      Exit(False);
    end;
    if LCount >= MaxRunRows then
    begin
      AError := 'report exceeds row limit';
      Exit(False);
    end;
    LRow := Default(TRunRow);
    if AReport.Format = rfStopTrial then
    begin
      if not ValidFlag(V('premature_stop')) or
        not ValidFlag(V('reference_overrun')) or
        not ValidFlag(V('lookup_limited')) or
        not ValidFlag(V('cloud_limited')) then
      begin
        AError := 'line ' + IntToStr(LLineNo) + ': invalid flag';
        Exit(False);
      end;
      LRow.Id := V('index');
      LRow.GroupId := V('offset');
      LRow.Kind := V('cloud_mode');
      LRow.Domain := V('policy') + '/' + V('stop_mode');
      LRow.ModeKey := V('policy') + ' / ' + V('stop_mode') + ' / ' +
        V('cloud_mode');
      if not AddMode(AReport.Modes, LRow.ModeKey) then
      begin
        AError := 'report exceeds mode limit';
        Exit(False);
      end;
      LRow.ExpectedHex := UpperCase(V('reference_hex'));
      LRow.MatchBytes := 0;
      if (LRow.GroupId = '') or (LRow.Kind = '') or (V('policy') = '') or
        (V('stop_mode') = '') or not ParseInteger(V('match'), LRow.MatchBytes) or
        ((LRow.MatchBytes = -1) <> (LRow.GroupId = '-1')) then
      begin
        AError := 'line ' + IntToStr(LLineNo) + ': invalid match';
        Exit(False);
      end;
      LRow.TrueEnd := False;
      LRow.Exact := False;
      LRow.Latency := V('elapsed_ms');
      if LRow.Latency <> '' then
      begin
        LRow.Latency := LRow.Latency + ' ms';
      end;
      LRow.ColdBytes := V('island_bytes');
      LRow.WarmBytes := V('cloud_bytes');
      LRow.Cause := V('stop_cause');
      LRow.Islands := V('model_islands');
      LRow.Clouds := V('model_clouds');
      LRow.Early := FlagValue(V('premature_stop'));
      LRow.Overrun := FlagValue(V('reference_overrun'));
    end
    else
    begin
      LRow.Id := V('id');
      LRow.GroupId := V('group_id');
      LRow.Domain := V('domain');
      LRow.Kind := V('record_kind');
      LRow.ExpectedHex := UpperCase(V('expected_hex'));
      if AReport.Format = rfNeon then
      begin
        if not ValidFlag(V('exact_match')) or
          not ValidFlag(V('true_end')) or
          not ValidFlag(V('truncated')) or not ValidFlag(V('censored')) or
          not ValidFlag(V('early_stop')) or
          not ValidFlag(V('lookup_limited')) or
          not ValidFlag(V('cloud_limited')) then
        begin
          AError := 'line ' + IntToStr(LLineNo) + ': invalid flag';
          Exit(False);
        end;
        if (V('exact_match') = '') or (V('true_end') = '') or
          not ParseInteger(V('matched_prefix_b'), LRow.MatchBytes) or
          (LRow.MatchBytes < 0) then
        begin
          AError := 'line ' + IntToStr(LLineNo) + ': invalid matched_prefix_b';
          Exit(False);
        end;
        LRow.Exact := IsOne(V('exact_match'));
        LRow.TrueEnd := IsOne(V('true_end'));
        LRow.EndQualified := LRow.TrueEnd and AReport.EndFlagsComplete and
          (V('truncated') = '0') and (V('censored') = '0');
        LRow.Latency := V('latency_us');
        if LRow.Latency <> '' then
        begin
          LRow.Latency := LRow.Latency + ' us';
        end;
        LRow.ColdBytes := V('cold_bytes');
        LRow.WarmBytes := V('warm_bytes');
        LRow.Votes := V('votes_active');
        LRow.Abstained := V('votes_abstained');
        LRow.Islands := V('active_islands');
        LRow.Clouds := V('active_clouds');
        LRow.Cause := V('first_div_cause');
        LRow.Early := FlagValue(V('early_stop'));
        LRow.Overrun := V('overrun_b');
      end
      else
      begin
        if not ValidFlag(V('true_end')) or
          not ValidFlag(V('truncated')) or not ValidFlag(V('censored')) then
        begin
          AError := 'line ' + IntToStr(LLineNo) + ': invalid input flag';
          Exit(False);
        end;
        LRow.TrueEnd := IsOne(V('true_end'));
        LRow.EndQualified := LRow.TrueEnd and (V('truncated') = '0') and
          (V('censored') = '0');
      end;
    end;
    if (LRow.Id = '') or (Length(LRow.Id) > 1024) then
    begin
      AError := 'line ' + IntToStr(LLineNo) + ': case id must have 1 to 1024 characters';
      Exit(False);
    end;
    if not NormalizeHex(V('prompt_hex'), LRow.PromptHex) or
      not NormalizeHex(V('output_hex'), LRow.OutputHex) or
      not NormalizeHex(LRow.ExpectedHex, LExpected) or
      not NormalizeHistory(V('history_hex'), LRow.HistoryHex) then
    begin
      AError := 'line ' + IntToStr(LLineNo) + ': invalid hex field';
      Exit(False);
    end;
    LRow.ExpectedHex := LExpected;
    LRow.HasPrompt := C('prompt_hex') >= 0;
    LRow.Reason := V('reason');
    LRow.Budget := V('budget_kind');
    if LRow.Budget = '' then
    begin
      LRow.Budget := V('budget');
    end;
    LRow.LookupLimited := FlagValue(V('lookup_limited'));
    LRow.CloudLimited := FlagValue(V('cloud_limited'));
    if (LRow.MatchBytes >= 0) and
      (LRow.MatchBytes <> HexPrefixBytes(LRow.OutputHex,
      LRow.ExpectedHex)) then
    begin
      AError := 'line ' + IntToStr(LLineNo) +
        ': prefix metric does not match output and reference';
      Exit(False);
    end;
    if LRow.Exact and ((LRow.OutputHex <> LRow.ExpectedHex) or
      not SameText(LRow.Reason, 'grComplete') or not SameText(LRow.Budget, 'gbNone')) then
    begin
      AError := 'line ' + IntToStr(LLineNo) +
        ': exact row requires equal bytes and a completed reply without a budget exit';
      Exit(False);
    end;
    if LCount = LCapacity then
    begin
      if LCapacity = 0 then
      begin
        LCapacity := 64;
      end
      else
      begin
        LCapacity := LCapacity * 2;
      end;
      if LCapacity > MaxRunRows then
      begin
        LCapacity := MaxRunRows;
      end;
      SetLength(AReport.Rows, LCapacity);
    end;
    AReport.Rows[LCount] := LRow;
    Inc(LCount);
    if LPos > Length(AText) then
    begin
      Break;
    end;
  end;
  if LCount = 0 then
  begin
    AError := 'empty report';
    Exit(False);
  end;
  SetLength(AReport.Rows, LCount);
  Result := True;
end;

function MetadataIssue(const ALeft, ARight: TRunRow;
  const AFormat: TRunFormat): String;
begin
  Result := '';
  if AFormat = rfStopTrial then
  begin
    if (ALeft.PromptHex <> ARight.PromptHex) or
      (ALeft.ExpectedHex <> ARight.ExpectedHex) then
    begin
      Exit('prompt or reference mismatch');
    end;
  end
  else if (ALeft.GroupId <> ARight.GroupId) or
    (ALeft.Domain <> ARight.Domain) or (ALeft.Kind <> ARight.Kind) or
    (ALeft.HasPrompt and ARight.HasPrompt and (ALeft.PromptHex <> ARight.PromptHex)) or
    (ALeft.ExpectedHex <> ARight.ExpectedHex) or
    (ALeft.TrueEnd <> ARight.TrueEnd) then
  begin
    Exit('group, domain, kind, prompt, reference or true_end mismatch');
  end;
end;

function InputMetadataIssue(const ARun, AInput: TRunRow): String;
begin
  Result := '';
  if (ARun.GroupId <> AInput.GroupId) or
    (ARun.Domain <> AInput.Domain) or (ARun.Kind <> AInput.Kind) or
    (ARun.ExpectedHex <> AInput.ExpectedHex) or
    (ARun.TrueEnd <> AInput.TrueEnd) then
  begin
    Result := 'companion group, domain, kind, reference, or true_end mismatch';
  end;
end;

function CompareRuns(const ABase, ATest, AInputs: TRunReport;
  out APairs: TRunPairs; out AError: String): Boolean;
var
  LBaseCount: Integer;
  LBaseFirst: Integer;
  LBaseIndex: TRunIndex;
  LInput: Integer;
  LInputIndex: TRunIndex;
  LInputFirst: Integer;
  LInputCount: Integer;
  LI: Integer;
  LJ: Integer;
  LIssue: String;
  LIsEnd: Boolean;
  LOutcome: TRunResult;
  LPairCount: Integer;
  LTestCount: Integer;
  LTestFirst: Integer;
  LTestIndex: TRunIndex;
begin
  APairs := nil;
  LPairCount := 0;
  AError := '';
  if ABase.Format <> ATest.Format then
  begin
    AError := 'run formats differ';
    Exit(False);
  end;
  if (Length(AInputs.Rows) > 0) and (AInputs.Format <> rfInputs) then
  begin
    AError := 'companion report is not an input TSV';
    Exit(False);
  end;
  SetLength(APairs, Length(ABase.Rows) + Length(ATest.Rows));
  LBaseIndex := BuildIndex(ABase.Rows, ABase.Format);
  LTestIndex := BuildIndex(ATest.Rows, ATest.Format);
  LInputIndex := BuildIndex(AInputs.Rows, rfInputs);
  for LI := 0 to High(ABase.Rows) do
  begin
    IndexRange(LBaseIndex, RowKey(ABase.Rows[LI], ABase.Format),
      LBaseFirst, LBaseCount);
    if LBaseCount > 1 then
    begin
      AppendPair(APairs, LPairCount, LI, -1, rrDuplicate,
        'duplicate key in base report', -1, False);
      Continue;
    end;
    IndexRange(LTestIndex, RowKey(ABase.Rows[LI], ABase.Format),
      LTestFirst, LTestCount);
    if LTestCount > 1 then
    begin
      AppendPair(APairs, LPairCount, LI, -1, rrDuplicate,
        'ambiguous key in test report', -1, False);
      Continue;
    end;
    if LTestCount = 0 then
    begin
      AppendPair(APairs, LPairCount, LI, -1, rrOnlyA,
        'missing from test report', -1,
        False);
      Continue;
    end;
    LJ := LTestIndex[LTestFirst].RowIndex;
    LIssue := MetadataIssue(ABase.Rows[LI], ATest.Rows[LJ], ABase.Format);
    LInput := -1;
    LIsEnd := False;
    if (LIssue = '') and (Length(AInputs.Rows) > 0) and
      (ABase.Format = rfNeon) then
    begin
      IndexRange(LInputIndex, ABase.Rows[LI].Id, LInputFirst, LInputCount);
      if LInputCount <> 1 then
      begin
        if LInputCount = 0 then
        begin
          LIssue := 'no companion input row';
        end
        else
        begin
          LIssue := 'ambiguous companion input rows';
        end;
      end
      else
      begin
        LInput := LInputIndex[LInputFirst].RowIndex;
        LIssue := InputMetadataIssue(ABase.Rows[LI], AInputs.Rows[LInput]);
        if (LIssue = '') and AInputs.Rows[LInput].HasPrompt and
          ((ABase.Rows[LI].HasPrompt and
          (ABase.Rows[LI].PromptHex <> AInputs.Rows[LInput].PromptHex)) or
          (ATest.Rows[LJ].HasPrompt and
          (ATest.Rows[LJ].PromptHex <> AInputs.Rows[LInput].PromptHex))) then
        begin
          LIssue := 'companion prompt mismatch';
        end;
        LIsEnd := (LIssue = '') and AInputs.Rows[LInput].EndQualified and
          (not ABase.EndFlagsComplete or ABase.Rows[LI].EndQualified) and
          (not ATest.EndFlagsComplete or ATest.Rows[LJ].EndQualified);
      end;
    end
    else if LIssue = '' then
    begin
      LIsEnd := ABase.Rows[LI].EndQualified and
        ATest.Rows[LJ].EndQualified;
    end;
    if LIssue <> '' then
    begin
      AppendPair(APairs, LPairCount, LI, LJ, rrConflict, LIssue, -1,
        False);
      Continue;
    end;
    if LIsEnd and (ABase.Rows[LI].Exact <> ATest.Rows[LJ].Exact) then
    begin
      if ATest.Rows[LJ].Exact then
      begin
        LOutcome := rrWin;
      end
      else
      begin
        LOutcome := rrLoss;
      end;
    end
    else if (ABase.Rows[LI].MatchBytes <> ATest.Rows[LJ].MatchBytes) or
      (ABase.Rows[LI].OutputHex <> ATest.Rows[LJ].OutputHex) or
      (ABase.Rows[LI].Reason <> ATest.Rows[LJ].Reason) or
      (ABase.Rows[LI].Budget <> ATest.Rows[LJ].Budget) then
    begin
      LOutcome := rrChanged;
    end
    else
    begin
      LOutcome := rrSame;
    end;
    AppendPair(APairs, LPairCount, LI, LJ, LOutcome, '', LInput, LIsEnd);
  end;
  for LJ := 0 to High(ATest.Rows) do
  begin
    IndexRange(LTestIndex, RowKey(ATest.Rows[LJ], ATest.Format),
      LTestFirst, LTestCount);
    IndexRange(LBaseIndex, RowKey(ATest.Rows[LJ], ATest.Format),
      LBaseFirst, LBaseCount);
    if LTestCount > 1 then
    begin
      if LBaseCount = 0 then
      begin
        AppendPair(APairs, LPairCount, -1, LJ, rrDuplicate,
          'duplicate candidate-only key in test report', -1, False);
      end;
      Continue;
    end;
    if LBaseCount = 0 then
    begin
      AppendPair(APairs, LPairCount, -1, LJ, rrOnlyB,
        'missing from base report', -1,
        False);
    end;
  end;
  SetLength(APairs, LPairCount);
  Result := True;
end;

end.
