(*
Copyright (c) 2026 mr-highball
SPDX-License-Identifier: LicenseRef-Muse-NC-1.0
Muse - noncommercial research and use with attribution.
Commercial use requires written permission. See LICENSE and NOTICE.md.
*)
program MuseRankTrial;

{$mode delphi}
{$H+}

uses
  {$IFDEF UNIX}
  cthreads,
  {$ENDIF}
  Classes,
  Math,
  SysUtils,
  TypInfo,
  argo.store,
  muse.generation,
  muse.model,
  muse.rank,
  muse.termination;

const
  MaximumLineBytes = 4 * 1024 * 1024;
  MaximumRows = 1000000;
  MaximumHistoryFrames = 4096;
  MaximumAlternatives = 256;
  ReadBufferBytes = 65536;

type
  TStringArray = array of String;

  TFrameRow = record
    Split: String;
    Id: String;
    Prompt: RawByteString;
    History: TMuseSpans;
    Output: RawByteString;
    Accepted: TMuseSpans;
    Alternatives: TMuseSpans;
  end;

  TBoundedLineReader = class
  private
    FBuffer: array[0..ReadBufferBytes - 1] of Byte;
    FCount: Integer;
    FOffset: Integer;
    FStream: TStream;
    function ReadByte(out AValue: Byte): Boolean;
  public
    constructor Create(const AStream: TStream);
    function ReadLine(out ALine: RawByteString): Boolean;
  end;

  TRowAction = procedure(const ARow: TFrameRow; const ARowNumber: Integer;
    const AContext: Pointer);

  TIdIndex = class
  private
    FIds: TStringList;
  public
    constructor Create;
    destructor Destroy; override;
    procedure Add(const AId, ALabel: String);
    function Contains(const AId: String): Boolean;
  end;

  TTrainContext = record
    Learner: TRankLearner;
    Reader: TMuseReader;
    Options: TGenerationOptions;
    Ids: TIdIndex;
    ForbiddenIds: TIdIndex;
    WeakContrasts: Boolean;
    PriorOutput: RawByteString;
    HasPriorOutput: Boolean;
    Rows: Integer;
    Preferences: Integer;
    GeneratedNegatives: Integer;
    CandidateRows: Integer;
    CandidatePreferences: Integer;
  end;
  PTrainContext = ^TTrainContext;

  TEvalContext = record
    Ranker: IGraphRanker;
    Reader: TMuseReader;
    Options: TGenerationOptions;
    TrainingIds: TIdIndex;
    Ids: TIdIndex;
    Report: TStream;
    Rows: Integer;
    RankedRows: Integer;
    RankedCorrect: Integer;
    BaselineExact: Integer;
    RankedExact: Integer;
    BaselinePrefix: Int64;
    RankedPrefix: Int64;
    RankedPaths: Int64;
    NovelAccepted: Integer;
    BaselineCoverage: Integer;
    RankedCoverage: Integer;
    BaselineConditional: Integer;
    RankedConditional: Integer;
  end;
  PEvalContext = ^TEvalContext;

constructor TBoundedLineReader.Create(const AStream: TStream);
begin
  inherited Create;
  if AStream = nil then
  begin
    raise EArgumentNilException.Create('Expected an input stream');
  end;
  FStream := AStream;
  FCount := 0;
  FOffset := 0;
end;

function TBoundedLineReader.ReadByte(out AValue: Byte): Boolean;
begin
  if FOffset >= FCount then
  begin
    FCount := FStream.Read(FBuffer[0], SizeOf(FBuffer));
    FOffset := 0;
    if FCount = 0 then
    begin
      Exit(False);
    end;
  end;
  AValue := FBuffer[FOffset];
  Inc(FOffset);
  Result := True;
end;

function TBoundedLineReader.ReadLine(out ALine: RawByteString): Boolean;
var
  LByte: Byte;
  LLength: Integer;
begin
  SetLength(ALine, MaximumLineBytes);
  LLength := 0;
  while ReadByte(LByte) do
  begin
    if LByte = 10 then
    begin
      if (LLength > 0) and (ALine[LLength] = #13) then
      begin
        Dec(LLength);
      end;
      SetLength(ALine, LLength);
      Exit(True);
    end;
    if LLength >= MaximumLineBytes then
    begin
      raise EReadError.Create('TSV line exceeds the 4 MiB bound');
    end;
    Inc(LLength);
    ALine[LLength] := AnsiChar(LByte);
  end;
  SetLength(ALine, LLength);
  Result := LLength > 0;
end;

constructor TIdIndex.Create;
begin
  inherited Create;
  FIds := TStringList.Create;
  FIds.Sorted := True;
  FIds.Duplicates := dupError;
  FIds.CaseSensitive := True;
end;

destructor TIdIndex.Destroy;
begin
  FIds.Free;
  inherited Destroy;
end;

procedure TIdIndex.Add(const AId, ALabel: String);
begin
  if (AId = '') or (Length(AId) > 1024) then
  begin
    raise EArgumentException.Create(ALabel + ' ID must have 1 to 1024 bytes');
  end;
  if FIds.IndexOf(AId) >= 0 then
  begin
    raise EArgumentException.Create('Duplicate ' + ALabel + ' ID: ' + AId);
  end;
  FIds.Add(AId);
end;

function TIdIndex.Contains(const AId: String): Boolean;
begin
  Result := FIds.IndexOf(AId) >= 0;
end;

procedure Usage;
begin
  WriteLn('Usage');
  WriteLn('  muse.ranktrial trial ARGO_ROOT REVISION TRAIN.tsv EVAL.tsv RANK_FILE REPORT.tsv [--weak-contrasts]');
  WriteLn('  muse.ranktrial train ARGO_ROOT REVISION TRAIN.tsv RANK_FILE [--weak-contrasts]');
  WriteLn('  muse.ranktrial eval ARGO_ROOT REVISION EVAL.tsv RANK_FILE REPORT.tsv');
  WriteLn;
  WriteLn('TSV columns are split, id, prompt_hex, history_hex, output_hex, accepted_hex, rejected_hex.');
  WriteLn('history_hex, accepted_hex, and rejected_hex use semicolon-delimited hex frames.');
  WriteLn('Use [] for one empty frame and - for no frames.');
  WriteLn('Unlabelled generated and synthetic weak contrasts are disabled by default.');
  WriteLn('trial requires train/eval splits and rejects IDs shared across them.');
  WriteLn('eval has no training-ID manifest, so trial is the held-out comparison command.');
  WriteLn('RANK_FILE and REPORT.tsv must be new explicit paths.');
end;

function SplitTabs(const ALine: RawByteString): TStringArray;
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
      Result[LCount] := String(Copy(ALine, LStart, LIndex - LStart));
      Inc(LCount);
      LStart := LIndex + 1;
    end;
  end;
end;

function ParseHex(const AText, ALabel: String): RawByteString;
var
  LHigh: Integer;
  LIndex: Integer;
  LText: String;
  function Nibble(const AValue: Char): Integer;
  begin
    case AValue of
      '0'..'9': Result := Ord(AValue) - Ord('0');
      'A'..'F': Result := Ord(AValue) - Ord('A') + 10;
      'a'..'f': Result := Ord(AValue) - Ord('a') + 10;
      else Result := -1;
    end;
  end;
begin
  LText := Trim(AText);
  if LText = '-' then
  begin
    LText := '';
  end;
  if Odd(Length(LText)) then
  begin
    raise EArgumentException.Create(ALabel + ' has odd-length hex');
  end;
  SetLength(Result, Length(LText) div 2);
  for LIndex := 0 to Length(Result) - 1 do
  begin
    LHigh := Nibble(LText[LIndex * 2 + 1]);
    if (LHigh < 0) or (Nibble(LText[LIndex * 2 + 2]) < 0) then
    begin
      raise EArgumentException.Create(ALabel + ' has invalid hex');
    end;
    Result[LIndex + 1] := AnsiChar((LHigh shl 4) or
      Nibble(LText[LIndex * 2 + 2]));
  end;
end;

function HexBytes(const AValue: RawByteString): String;
const
  CHex = '0123456789ABCDEF';
var
  LIndex: Integer;
  LValue: Byte;
begin
  SetLength(Result, Length(AValue) * 2);
  for LIndex := 1 to Length(AValue) do
  begin
    LValue := Byte(AValue[LIndex]);
    Result[LIndex * 2 - 1] := CHex[(LValue shr 4) + 1];
    Result[LIndex * 2] := CHex[(LValue and $F) + 1];
  end;
end;

function HexFrames(const AValues: TMuseSpans): String;
var
  LIndex: Integer;
begin
  if Length(AValues) = 0 then
  begin
    Exit('-');
  end;
  if (Length(AValues) = 1) and (AValues[0] = '') then
  begin
    Exit('[]');
  end;
  Result := '';
  for LIndex := 0 to High(AValues) do
  begin
    if LIndex > 0 then
    begin
      Result := Result + ';';
    end;
    Result := Result + HexBytes(AValues[LIndex]);
  end;
end;

function ParseFrames(const AText, ALabel: String;
  const AMaximum: Integer): TMuseSpans;
var
  LParts: TStringArray;
  LIndex: Integer;
begin
  if (Trim(AText) = '') or (Trim(AText) = '-') then
  begin
    Exit(nil);
  end;
  if Trim(AText) = '[]' then
  begin
    SetLength(Result, 1);
    Result[0] := '';
    Exit;
  end;
  LParts := AText.Split([';']);
  if Length(LParts) > AMaximum then
  begin
    raise EArgumentException.Create(ALabel + ' exceeds its frame bound');
  end;
  SetLength(Result, Length(LParts));
  for LIndex := 0 to High(LParts) do
  begin
    Result[LIndex] := ParseHex(LParts[LIndex], ALabel);
  end;
end;

function ParseRow(const AFields: TStringArray;
  const ARowNumber: Integer): TFrameRow;
var
  LAccepted: RawByteString;
  LIndex: Integer;
  LPrior: Integer;
  LRejected: RawByteString;
begin
  if Length(AFields) <> 7 then
  begin
    raise EArgumentException.Create('Row ' + IntToStr(ARowNumber) +
      ' must contain seven fields');
  end;
  Result := Default(TFrameRow);
  Result.Split := AFields[0];
  Result.Id := AFields[1];
  Result.Prompt := ParseHex(AFields[2], 'prompt_hex at row ' +
    IntToStr(ARowNumber));
  Result.History := ParseFrames(AFields[3], 'history_hex at row ' +
    IntToStr(ARowNumber), MaximumHistoryFrames);
  Result.Output := ParseHex(AFields[4], 'output_hex at row ' +
    IntToStr(ARowNumber));
  Result.Accepted := ParseFrames(AFields[5], 'accepted_hex at row ' +
    IntToStr(ARowNumber), MaximumAlternatives);
  Result.Alternatives := ParseFrames(AFields[6], 'rejected_hex at row ' +
    IntToStr(ARowNumber), MaximumAlternatives);
  for LIndex := 0 to High(Result.Accepted) do
  begin
    if Result.Accepted[LIndex] = Result.Output then
    begin
      raise EArgumentException.Create('Row ' + IntToStr(ARowNumber) +
        ' repeats the primary output in accepted_hex');
    end;
    for LPrior := 0 to LIndex - 1 do
    begin
      if Result.Accepted[LIndex] = Result.Accepted[LPrior] then
      begin
        raise EArgumentException.Create('Row ' + IntToStr(ARowNumber) +
          ' contains a duplicate accepted output');
      end;
    end;
  end;
  for LIndex := 0 to High(Result.Alternatives) do
  begin
    for LPrior := 0 to LIndex - 1 do
    begin
      if Result.Alternatives[LIndex] = Result.Alternatives[LPrior] then
      begin
        raise EArgumentException.Create('Row ' + IntToStr(ARowNumber) +
          ' contains a duplicate rejected output');
      end;
    end;
  end;
  for LRejected in Result.Alternatives do
  begin
    if LRejected = Result.Output then
    begin
      raise EArgumentException.Create('Row ' + IntToStr(ARowNumber) +
        ' labels the primary output as rejected');
    end;
    for LAccepted in Result.Accepted do
    begin
      if LAccepted = LRejected then
      begin
        raise EArgumentException.Create('Row ' + IntToStr(ARowNumber) +
          ' labels one output as both accepted and rejected');
      end;
    end;
  end;
end;

procedure ReadRows(const APath, ASplit: String; const AAction: TRowAction;
  const AContext: Pointer);
const
  CHeader = 'split'#9'id'#9'prompt_hex'#9'history_hex'#9'output_hex'#9 +
    'accepted_hex'#9'rejected_hex';
var
  LFields: TStringArray;
  LFile: TFileStream;
  LLine: RawByteString;
  LReader: TBoundedLineReader;
  LRow: TFrameRow;
  LRowNumber: Integer;
begin
  LFile := TFileStream.Create(APath, fmOpenRead or fmShareDenyWrite);
  try
    LReader := TBoundedLineReader.Create(LFile);
    try
      if not LReader.ReadLine(LLine) or (LLine <> CHeader) then
      begin
        raise EReadError.Create('Unexpected TSV header in ' + APath);
      end;
      LRowNumber := 1;
      while LReader.ReadLine(LLine) do
      begin
        Inc(LRowNumber);
        if LLine = '' then
        begin
          Continue;
        end;
        if LRowNumber > MaximumRows + 1 then
        begin
          raise EReadError.Create('TSV exceeds the row bound');
        end;
        LFields := SplitTabs(LLine);
        LRow := ParseRow(LFields, LRowNumber);
        if LRow.Split <> ASplit then
        begin
          raise EReadError.Create('Row ' + IntToStr(LRowNumber) +
            ' must use split=' + ASplit);
        end;
        AAction(LRow, LRowNumber, AContext);
      end;
    finally
      LReader.Free;
    end;
  finally
    LFile.Free;
  end;
end;

function PrefixBytes(const ALeft, ARight: RawByteString): Integer;
begin
  Result := 0;
  while (Result < Length(ALeft)) and (Result < Length(ARight)) and
    (ALeft[Result + 1] = ARight[Result + 1]) do
  begin
    Inc(Result);
  end;
end;

function BestPrefix(const AOutput: RawByteString;
  const ARow: TFrameRow): Integer;
var
  LAccepted: RawByteString;
begin
  Result := PrefixBytes(AOutput, ARow.Output);
  for LAccepted in ARow.Accepted do
  begin
    Result := Max(Result, PrefixBytes(AOutput, LAccepted));
  end;
end;

function SameSpan(const ALeft, ARight: RawByteString): Boolean;
begin
  Result := ALeft = ARight;
end;

function IsAccepted(const ARow: TFrameRow;
  const AOutput: RawByteString): Boolean;
var
  LAccepted: RawByteString;
begin
  if SameSpan(ARow.Output, AOutput) then
  begin
    Exit(True);
  end;
  for LAccepted in ARow.Accepted do
  begin
    if SameSpan(LAccepted, AOutput) then
    begin
      Exit(True);
    end;
  end;
  Result := False;
end;

function IsCompleteAccepted(const ARow: TFrameRow;
  const AGraph: TReplyGraph): Boolean;
begin
  Result := AGraph.HasCandidate and (AGraph.Reason = grComplete) and
    IsAccepted(ARow, AGraph.Output);
end;

function AcceptanceStatus(const ARow: TFrameRow;
  const AGraph: TReplyGraph): String;
begin
  if not AGraph.HasCandidate then
  begin
    Exit('no_candidate');
  end;
  if AGraph.Reason <> grComplete then
  begin
    Exit('incomplete');
  end;
  if IsAccepted(ARow, AGraph.Output) then
  begin
    Exit('accepted');
  end;
  Result := 'other';
end;

function CandidateSeen(const ACandidates: TRankPaths;
  const AIndex: Integer): Boolean;
var
  LPrior: Integer;
begin
  for LPrior := 0 to AIndex - 1 do
  begin
    if ACandidates[LPrior].Output = ACandidates[AIndex].Output then
    begin
      Exit(True);
    end;
  end;
  Result := False;
end;

function ProposalFor(const ACandidates: TRankPaths;
  const AOutput: RawByteString): TRankPath;
var
  LPath: TRankPath;
begin
  for LPath in ACandidates do
  begin
    if LPath.Output = AOutput then
    begin
      Exit(LPath);
    end;
  end;
  Result := BytePath(AOutput);
end;

procedure TeachRejected(const AContext: PTrainContext;
  const ARow: TFrameRow; const ARejected: RawByteString;
  const AConfidence: Double; const ACandidates: TRankPaths = nil);
var
  LAccepted: RawByteString;
  LBad: TRankPath;

  procedure CompareAccepted(const AOutput: RawByteString);
  var
    LGood: TRankPath;
  begin
    LGood := ProposalFor(ACandidates, AOutput);
    if (LGood.Edges > 0) and (LBad.Edges > 0) then
    begin
      Inc(AContext^.CandidatePreferences);
    end;
    AContext^.Learner.Prefer(ARow.Prompt, ARow.History, LGood, LBad, AConfidence);
    Inc(AContext^.Preferences);
  end;

begin
  if IsAccepted(ARow, ARejected) then
  begin
    Exit;
  end;
  LBad := ProposalFor(ACandidates, ARejected);
  CompareAccepted(ARow.Output);
  for LAccepted in ARow.Accepted do
  begin
    CompareAccepted(LAccepted);
  end;
end;

procedure TrainRow(const ARow: TFrameRow; const ARowNumber: Integer;
  const AContext: Pointer);
var
  LCandidates: TRankPaths;
  LContext: PTrainContext;
  LGraph: TReplyGraph;
  LIndex: Integer;
  LPolicy: TStopPolicy;
  LWeak: Boolean;
  LPreferred: Integer;
  LPrefix: RawByteString;
  LRejectedCount: Integer;
  LRejected: RawByteString;
begin
  LContext := PTrainContext(AContext);
  if (LContext^.ForbiddenIds <> nil) and
    LContext^.ForbiddenIds.Contains(ARow.Id) then
  begin
    raise EReadError.Create('ID occurs in both training and evaluation: ' +
      ARow.Id);
  end;
  LContext^.Ids.Add(ARow.Id, 'training');
  { Generate and construct all rejected paths before revealing the preferred
    output to the learner. The input row is streamed and then discarded. }
  LWeak := LContext^.WeakContrasts and (Length(ARow.Alternatives) = 0);
  LCandidates := nil;
  if LWeak or (Length(ARow.Alternatives) > 0) then
  begin
    LPolicy := DefaultGenerationPolicy(LContext^.Reader, LContext^.Options);
    LPolicy.GraphRanker := nil;
    LGraph := GenerateWithCandidates(LContext^.Reader, ARow.Prompt,
      ARow.History, LContext^.Options, LPolicy, LCandidates);
    if LWeak and LGraph.HasCandidate and (LGraph.Reason = grComplete) and
      not IsAccepted(ARow, LGraph.Output) then
    begin
      TeachRejected(LContext, ARow, LGraph.Output, 0.1, LCandidates);
      Inc(LContext^.GeneratedNegatives);
    end;
    LPreferred := -1;
    for LIndex := 0 to High(LCandidates) do
    begin
      if IsAccepted(ARow, LCandidates[LIndex].Output) then
      begin
        LPreferred := LIndex;
        Break;
      end;
    end;
    if LPreferred >= 0 then
    begin
      Inc(LContext^.CandidateRows);
      LRejectedCount := 0;
      for LIndex := 0 to High(LCandidates) do
      begin
        if not LWeak or (LRejectedCount >= 8) then
        begin
          Break;
        end;
        if (LIndex <> LPreferred) and
          not IsAccepted(ARow, LCandidates[LIndex].Output) and
          not (LGraph.HasCandidate and (LGraph.Reason = grComplete) and
            (LGraph.Output = LCandidates[LIndex].Output)) and
          not CandidateSeen(LCandidates, LIndex) then
        begin
          LContext^.Learner.Prefer(ARow.Prompt, ARow.History,
            LCandidates[LPreferred], LCandidates[LIndex], 0.1);
          Inc(LContext^.Preferences);
          Inc(LContext^.CandidatePreferences);
          Inc(LRejectedCount);
        end;
      end;
    end;
  end;
  for LIndex := 0 to High(ARow.Alternatives) do
  begin
    TeachRejected(LContext, ARow, ARow.Alternatives[LIndex], 1.0, LCandidates);
  end;
  if LWeak and (Length(ARow.Output) > 1) then
  begin
    LPrefix := Copy(ARow.Output, 1, Length(ARow.Output) div 2);
    TeachRejected(LContext, ARow, LPrefix, 0.1);
  end;
  if LWeak and (ARow.Output <> '') then
  begin
    LRejected := ARow.Output + ARow.Output;
    TeachRejected(LContext, ARow, LRejected, 0.1);
  end;
  if LWeak and LContext^.HasPriorOutput then
  begin
    TeachRejected(LContext, ARow, LContext^.PriorOutput, 0.1);
  end;
  { All preferences for this row precede its positive observations. }
  LContext^.Learner.Observe(ARow.Prompt, ARow.History, ARow.Output);
  for LRejected in ARow.Accepted do
  begin
    LContext^.Learner.Observe(ARow.Prompt, ARow.History, LRejected);
  end;
  LContext^.PriorOutput := ARow.Output;
  LContext^.HasPriorOutput := True;
  Inc(LContext^.Rows);
end;

procedure WriteReport(const AStream: TStream; const ALine: RawByteString);
var
  LRecord: RawByteString;
begin
  LRecord := ALine + #10;
  if LRecord <> '' then
  begin
    AStream.WriteBuffer(LRecord[1], Length(LRecord));
  end;
end;

function FormatFloat(const AValue: Double): String;
begin
  Result := FloatToStr(AValue, TFormatSettings.Invariant);
end;

procedure EvalRow(const ARow: TFrameRow; const ARowNumber: Integer;
  const AContext: Pointer);
var
  LBaseline: TReplyGraph;
  LBaselineCandidates: TRankPaths;
  LBaselineCovered: Boolean;
  LBaselinePolicy: TStopPolicy;
  LBest: Double;
  LBestText: String;
  LAccepted: RawByteString;
  LExpectedScore: TRankScore;
  LIndex: Integer;
  LRanked: TReplyGraph;
  LRankedCandidates: TRankPaths;
  LRankedCovered: Boolean;
  LRankedPolicy: TStopPolicy;
  LScore: TRankScore;
  LWinningScore: TRankScore;
  LNovelAccepted: Boolean;
  LContext: PEvalContext;
begin
  LContext := PEvalContext(AContext);
  if (LContext^.TrainingIds <> nil) and
    LContext^.TrainingIds.Contains(ARow.Id) then
  begin
    raise EReadError.Create('Evaluation ID appears in training: ' + ARow.Id);
  end;
  LContext^.Ids.Add(ARow.Id, 'evaluation');
  LExpectedScore := LContext^.Ranker.Evaluate(ARow.Prompt, ARow.History,
    BytePath(ARow.Output), True);
  for LAccepted in ARow.Accepted do
  begin
    LScore := LContext^.Ranker.Evaluate(ARow.Prompt, ARow.History,
      BytePath(LAccepted), True);
    if LScore.Reward > LExpectedScore.Reward then
    begin
      LExpectedScore := LScore;
    end;
  end;
  LBest := -1.0E300;
  LBestText := '';
  for LIndex := 0 to High(ARow.Alternatives) do
  begin
    LScore := LContext^.Ranker.Evaluate(ARow.Prompt, ARow.History,
      BytePath(ARow.Alternatives[LIndex]), True);
    if LScore.Reward > LBest then
    begin
      LBest := LScore.Reward;
      LBestText := FormatFloat(LBest);
    end;
  end;
  if Length(ARow.Alternatives) > 0 then
  begin
    Inc(LContext^.RankedRows);
    if LExpectedScore.Reward > LBest then
    begin
      Inc(LContext^.RankedCorrect);
    end;
  end;
  LBaselinePolicy := DefaultGenerationPolicy(LContext^.Reader,
    LContext^.Options);
  LBaselinePolicy.GraphRanker := nil;
  LBaseline := GenerateWithCandidates(LContext^.Reader, ARow.Prompt,
    ARow.History, LContext^.Options, LBaselinePolicy, LBaselineCandidates);
  LRankedPolicy := DefaultGenerationPolicy(LContext^.Reader,
    LContext^.Options);
  LRankedPolicy.GraphRanker := LContext^.Ranker;
  LRanked := GenerateWithCandidates(LContext^.Reader, ARow.Prompt,
    ARow.History, LContext^.Options, LRankedPolicy, LRankedCandidates);
  LWinningScore := LContext^.Ranker.Evaluate(ARow.Prompt, ARow.History,
    ReplyPath(LRanked), True);
  LNovelAccepted := IsCompleteAccepted(ARow, LRanked) and
    (LRanked.Output <> '') and LWinningScore.Evidence.CoverageKnown and
    not LWinningScore.Evidence.SeenOutput;
  Inc(LContext^.NovelAccepted, Ord(LNovelAccepted));
  LBaselineCovered := False;
  for LIndex := 0 to High(LBaselineCandidates) do
  begin
    if IsAccepted(ARow, LBaselineCandidates[LIndex].Output) then
    begin
      LBaselineCovered := True;
      Break;
    end;
  end;
  LRankedCovered := False;
  for LIndex := 0 to High(LRankedCandidates) do
  begin
    if IsAccepted(ARow, LRankedCandidates[LIndex].Output) then
    begin
      LRankedCovered := True;
      Break;
    end;
  end;
  if LBaselineCovered then
  begin
    Inc(LContext^.BaselineCoverage);
    Inc(LContext^.BaselineConditional, Ord(IsCompleteAccepted(ARow,
      LBaseline)));
  end;
  if LRankedCovered then
  begin
    Inc(LContext^.RankedCoverage);
    Inc(LContext^.RankedConditional, Ord(IsCompleteAccepted(ARow,
      LRanked)));
  end;
  Inc(LContext^.BaselinePrefix, BestPrefix(LBaseline.Output, ARow));
  Inc(LContext^.RankedPrefix, BestPrefix(LRanked.Output, ARow));
  Inc(LContext^.BaselineExact, Ord(IsCompleteAccepted(ARow, LBaseline)));
  Inc(LContext^.RankedExact, Ord(IsCompleteAccepted(ARow, LRanked)));
  Inc(LContext^.RankedPaths, LRanked.Diagnostics.RankedPaths);
  WriteReport(LContext^.Report, RawByteString(ARow.Id + #9 +
    HexBytes(ARow.Prompt) + #9 + HexFrames(ARow.History) + #9 +
    HexBytes(ARow.Output) + #9 +
    HexFrames(ARow.Accepted) + #9 +
    HexBytes(LBaseline.Output) + #9 + HexBytes(LRanked.Output) + #9 +
    IntToStr(BestPrefix(LBaseline.Output, ARow)) + #9 +
    IntToStr(BestPrefix(LRanked.Output, ARow)) + #9 +
    FormatFloat(LExpectedScore.Reward) + #9 + LBestText + #9 +
    FormatFloat(LWinningScore.Reward) + #9 +
    AcceptanceStatus(ARow, LRanked) + #9 +
    IntToStr(Ord(LWinningScore.Evidence.CoverageKnown)) + #9 +
    IntToStr(Ord(LWinningScore.Evidence.SeenOutput)) + #9 +
    IntToStr(Ord(LNovelAccepted)) + #9 +
    IntToStr(Ord(LBaselineCovered)) + #9 +
    IntToStr(Ord(LRankedCovered)) + #9 +
    IntToStr(LRanked.Diagnostics.RankedPaths) + #9 +
    GetEnumName(TypeInfo(TGenerationReason), Ord(LBaseline.Reason)) + #9 +
    GetEnumName(TypeInfo(TGenerationReason), Ord(LRanked.Reason))));
  Inc(LContext^.Rows);
end;

function NewOutput(const APath, ALabel: String): TFileStream;
begin
  if FileExists(APath) or DirectoryExists(APath) then
  begin
    raise EWriteError.Create(ALabel + ' already exists: ' + APath);
  end;
  if not DirectoryExists(ExtractFileDir(ExpandFileName(APath))) then
  begin
    raise EWriteError.Create(ALabel + ' parent directory does not exist');
  end;
  Result := TFileStream.Create(APath, fmCreate or fmShareExclusive);
end;

function SamePath(const ALeft, ARight: String): Boolean;
begin
  {$IFDEF MSWINDOWS}
  Result := SameText(ExpandFileName(ALeft), ExpandFileName(ARight));
  {$ELSE}
  Result := ExpandFileName(ALeft) = ExpandFileName(ARight);
  {$ENDIF}
end;

function UnderPath(const APath, ARoot: String): Boolean;
var
  LPath: String;
  LRoot: String;
begin
  LPath := ExpandFileName(APath);
  LRoot := IncludeTrailingPathDelimiter(ExpandFileName(ARoot));
  {$IFDEF MSWINDOWS}
  Result := SameText(Copy(LPath, 1, Length(LRoot)), LRoot);
  {$ELSE}
  Result := Copy(LPath, 1, Length(LRoot)) = LRoot;
  {$ENDIF}
end;

procedure ValidateArtifactPath(const AArgoRoot, APath, ALabel: String;
  const AMustExist, AMustBeNew: Boolean);
var
  LRevisions: String;
begin
  if APath = '' then
  begin
    raise EArgumentException.Create(ALabel + ' path is empty');
  end;
  LRevisions := IncludeTrailingPathDelimiter(ExpandFileName(AArgoRoot)) +
    'revisions';
  if UnderPath(APath, LRevisions) then
  begin
    raise EArgumentException.Create(ALabel +
      ' path must be outside the Argo revisions directory');
  end;
  if SameText(ExtractFileName(APath), 'graph-rank-v1.rank') then
  begin
    raise EArgumentException.Create(ALabel +
      ' must not use the automatic graph rank filename');
  end;
  if AMustExist and not FileExists(APath) then
  begin
    raise EReadError.Create(ALabel + ' does not exist');
  end;
  if AMustBeNew and (FileExists(APath) or DirectoryExists(APath)) then
  begin
    raise EWriteError.Create(ALabel + ' must be a new path');
  end;
  if AMustBeNew and
    not DirectoryExists(ExtractFileDir(ExpandFileName(APath))) then
  begin
    raise EWriteError.Create(ALabel + ' parent directory does not exist');
  end;
end;

procedure ValidateDistinct(const ALeft, ARight: String);
begin
  if SamePath(ALeft, ARight) then
  begin
    raise EArgumentException.Create('Rank and report paths must differ');
  end;
end;

procedure CollectId(const ARow: TFrameRow; const ARowNumber: Integer;
  const AContext: Pointer);
begin
  TIdIndex(AContext).Add(ARow.Id, 'evaluation');
end;

procedure Train(const AReader: TMuseReader; const AInput, AOutput: String;
  const AForbiddenIds: TIdIndex; const AWeakContrasts: Boolean;
  out AIds: TIdIndex);
var
  LContext: TTrainContext;
  LLearner: TRankLearner;
begin
  if FileExists(AOutput) or DirectoryExists(AOutput) then
  begin
    raise EWriteError.Create('Rank file already exists: ' + AOutput);
  end;
  if not DirectoryExists(ExtractFileDir(ExpandFileName(AOutput))) then
  begin
    raise EWriteError.Create('Rank file parent directory does not exist');
  end;
  LLearner := TRankLearner.Create(AReader.ModelId, AReader.Revision);
  try
    AIds := TIdIndex.Create;
    try
      LContext := Default(TTrainContext);
      LContext.Learner := LLearner;
      LContext.Reader := AReader;
      LContext.Options := DefaultGenerationOptions;
      LContext.Ids := AIds;
      LContext.ForbiddenIds := AForbiddenIds;
      LContext.WeakContrasts := AWeakContrasts;
      ReadRows(AInput, 'train', @TrainRow, @LContext);
      if LContext.Rows = 0 then
      begin
        raise EReadError.Create('Training input has no rows');
      end;
      LLearner.SaveToFile(AOutput);
      WriteLn('trained_rows=', LContext.Rows, ' preferences=',
        LContext.Preferences, ' generated_negatives=',
        LContext.GeneratedNegatives, ' candidate_rows=',
        LContext.CandidateRows, ' candidate_preferences=',
        LContext.CandidatePreferences, ' relations=',
        LLearner.RelationCount, ' omitted=', LLearner.Omitted);
      WriteLn('comparisons=', LLearner.Comparisons,
        ' prefix_comparisons=', LLearner.PrefixComparisons,
        ' weak_contrasts=', Ord(AWeakContrasts));
    except
      AIds.Free;
      AIds := nil;
      raise;
    end;
  finally
    LLearner.Free;
  end;
end;

procedure Evaluate(const AReader: TMuseReader; const AInput, ARankPath,
  AReportPath: String; const ATrainingIds: TIdIndex);
var
  LContext: TEvalContext;
  LFile: TFileStream;
begin
  LContext := Default(TEvalContext);
  LContext.Ranker := LoadGraphRanker(ARankPath, AReader.ModelId,
    AReader.Revision);
  if LContext.Ranker = nil then
  begin
    raise EReadError.Create('Rank file did not contain a compatible ranker');
  end;
  LContext.Reader := AReader;
  LContext.Options := DefaultGenerationOptions;
  LContext.TrainingIds := ATrainingIds;
  LContext.Ids := TIdIndex.Create;
  LFile := NewOutput(AReportPath, 'Report');
  try
    try
      LContext.Report := LFile;
      WriteReport(LFile, 'id'#9'prompt_hex'#9'history_hex'#9 +
        'expected_hex'#9 +
        'accepted_hex'#9 +
        'baseline_hex'#9'ranked_hex'#9'baseline_prefix_b'#9 +
        'ranked_prefix_b'#9'expected_reward'#9'best_alternative_reward'#9 +
        'winning_reward'#9'acceptance_status'#9'coverage_known'#9 +
        'seen_output'#9'novel_accepted'#9 +
        'baseline_covered'#9'ranked_covered'#9'ranked_paths'#9 +
        'baseline_reason'#9'ranked_reason');
      ReadRows(AInput, 'eval', @EvalRow, @LContext);
      if LContext.Rows = 0 then
      begin
        raise EReadError.Create('Evaluation input has no rows');
      end;
    except
      LFile.Free;
      LFile := nil;
      DeleteFile(AReportPath);
      raise;
    end;
  finally
    LFile.Free;
    LContext.Ids.Free;
  end;
  WriteLn('eval_rows=', LContext.Rows, ' fixed_rank_correct=',
    LContext.RankedCorrect, '/', LContext.RankedRows,
    ' baseline_exact=', LContext.BaselineExact,
    ' ranked_exact=', LContext.RankedExact, ' baseline_prefix_b=',
    LContext.BaselinePrefix, ' ranked_prefix_b=', LContext.RankedPrefix,
    ' baseline_coverage=', LContext.BaselineCoverage,
    ' baseline_conditional=', LContext.BaselineConditional,
    ' ranked_coverage=', LContext.RankedCoverage,
    ' ranked_conditional=', LContext.RankedConditional,
    ' novel_accepted=', LContext.NovelAccepted,
    ' ranked_paths=', LContext.RankedPaths);
end;

procedure Run;
var
  LCommand: String;
  LReader: TArgoStore;
  LEvaluationIds: TIdIndex;
  LTrainingIds: TIdIndex;
  LWeakContrasts: Boolean;
begin
  if ParamCount = 0 then
  begin
    Usage;
    Exit;
  end;
  LCommand := LowerCase(ParamStr(1));
  LWeakContrasts := (ParamStr(ParamCount) = '--weak-contrasts');
  if ((LCommand = 'trial') and not (ParamCount in [7, 8])) or
    ((LCommand = 'train') and not (ParamCount in [5, 6])) or
    ((LCommand = 'eval') and (ParamCount <> 6)) then
  begin
    Usage;
    raise EArgumentException.Create('Unexpected arguments');
  end;
  if not (LCommand = 'trial') and not (LCommand = 'train') and
    not (LCommand = 'eval') then
  begin
    Usage;
    raise EArgumentException.Create('Unknown command');
  end;
  if LWeakContrasts and not (LCommand = 'trial') and
    not (LCommand = 'train') then
  begin
    raise EArgumentException.Create(
      '--weak-contrasts is available only for train and trial');
  end;
  if ((LCommand = 'trial') and (ParamCount = 8) and not LWeakContrasts) or
    ((LCommand = 'train') and (ParamCount = 6) and not LWeakContrasts) then
  begin
    raise EArgumentException.Create('Unexpected trailing argument');
  end;
  if LCommand = 'trial' then
  begin
    ValidateArtifactPath(ParamStr(2), ParamStr(6), 'Rank file', False, True);
    ValidateArtifactPath(ParamStr(2), ParamStr(7), 'Report', False, True);
    ValidateDistinct(ParamStr(6), ParamStr(7));
  end
  else if LCommand = 'train' then
  begin
    ValidateArtifactPath(ParamStr(2), ParamStr(5), 'Rank file', False, True);
  end
  else
  begin
    ValidateArtifactPath(ParamStr(2), ParamStr(5), 'Rank file', True, False);
    ValidateArtifactPath(ParamStr(2), ParamStr(6), 'Report', False, True);
    ValidateDistinct(ParamStr(5), ParamStr(6));
  end;
  LReader := TArgoStore.Create(ParamStr(2), ParamStr(3), 512);
  try
    if LReader.OpenStatus <> rsReady then
    begin
      raise EReadError.Create('Argo revision is not ready');
    end;
    LTrainingIds := nil;
    if LCommand = 'trial' then
    begin
      LEvaluationIds := TIdIndex.Create;
      try
        ReadRows(ParamStr(5), 'eval', @CollectId, LEvaluationIds);
        Train(LReader, ParamStr(4), ParamStr(6), LEvaluationIds,
          LWeakContrasts,
          LTrainingIds);
        try
          Evaluate(LReader, ParamStr(5), ParamStr(6), ParamStr(7),
            LTrainingIds);
        finally
          LTrainingIds.Free;
        end;
      finally
        LEvaluationIds.Free;
      end;
    end
    else if LCommand = 'train' then
    begin
      Train(LReader, ParamStr(4), ParamStr(5), nil, LWeakContrasts,
        LTrainingIds);
      LTrainingIds.Free;
    end
    else
    begin
      Evaluate(LReader, ParamStr(4), ParamStr(5), ParamStr(6), nil);
    end;
  finally
    LReader.Free;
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
