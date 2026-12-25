(*
Copyright (c) 2026 mr-highball
SPDX-License-Identifier: LicenseRef-Muse-NC-1.0
Muse - noncommercial research and use with attribution.
Commercial use requires written permission. See LICENSE and NOTICE.md.
*)
program MuseStopping;

{$mode delphi}
{$H+}

uses
  {$IFDEF UNIX}
  cthreads,
  {$ENDIF}
  Classes,
  SysUtils,
  Math,
  muse.checks,
  muse.clouds,
  muse.continuation,
  muse.endings,
  muse.evaluation,
  muse.generation,
  muse.learning,
  muse.lookup,
  muse.model,
  muse.outcomes;

const
  ByteLimit = 64;
  Weights: array[0..3] of Integer = (0, 1, 4, 16);

type
  TExample = record
    Name: String;
    Prompt: RawByteString;
    Reference: RawByteString;
  end;
  TSet = record
    Training: TMuseSpans;
    Cases: array of TExample;
    HeaderPairs: Boolean;
  end;
  TMethod = (pmIslands, pmWfc, pmSuffix, pmLocal, pmPooled);
  TOutcome = record
    Bytes: RawByteString;
    HasCandidate: Boolean;
    Complete: Boolean;
    Reason: String;
    Metrics: TCompletionMetrics;
  end;
  TTotals = record
    Exact: Integer;
    Matched: Integer;
    Returned: Integer;
    Early: Integer;
    Overrun: Integer;
    FalseEmpty: Integer;
    ValidRepeat: Integer;
    UnsupportedCycle: Integer;
    Incomplete: Integer;
    Paired: Integer;
    PairedWfc: Integer;
    ExactPairs: Integer;
    Lengths: array[0..ByteLimit] of Integer;
  end;

const
  Names: array[TMethod] of String = ('islands', 'wfc', 'suffix', 'local', 'pooled');

function HexBytes(const AData: RawByteString): String;
var
  LByte: AnsiChar;
begin
  Result := '';
  for LByte in AData do
  begin
    Result := Result + IntToHex(Byte(LByte), 2);
  end;
end;

procedure AddSource(var ASet: TSet; const ABytes: RawByteString; const ACopies: Integer);
var
  LIndex: Integer;
begin
  for LIndex := 1 to ACopies do
  begin
    SetLength(ASet.Training, Length(ASet.Training) + 1);
    ASet.Training[High(ASet.Training)] := ABytes;
  end;
end;

procedure AddCase(var ASet: TSet; const AName: String; const APrompt, AReference: RawByteString);
var
  LIndex: Integer;
begin
  LIndex := Length(ASet.Cases);
  SetLength(ASet.Cases, LIndex + 1);
  ASet.Cases[LIndex].Name := AName;
  ASet.Cases[LIndex].Prompt := APrompt;
  ASet.Cases[LIndex].Reference := AReference;
end;

procedure AddFamily(var ASet: TSet; const AName: String;
  const ACue, ACommon, ARare, AReference: RawByteString);
var
  LIndex: Integer;
begin
  { One unusual source and six siblings. The held-out header occurs in
    neither population. Only the evaluator sees which boundary is intended. }
  AddSource(ASet, '!' + ACue + ARare, 1);
  for LIndex := 1 to 6 do
  begin
    AddSource(ASet, AnsiChar(Ord('0') + LIndex) + ACue + ACommon, 1);
  end;
  AddCase(ASet, AName, '~!' + ACue, AReference);
end;

function Calibration: TSet;
begin
  Result := Default(TSet);
  AddFamily(Result, 'rain', 'rain=', 'fall', 'f', 'fall');
  AddFamily(Result, 'box', '<box>', '1</box>', '1', '1</box>');
  AddFamily(Result, 'ready', 'ready?', 'ok', 'ok', 'ok');
  AddFamily(Result, 'none', 'skip=', '', '', '');
  AddFamily(Result, 'code', 'code=', '123', '1', '1');
end;

function Validation: TSet;
const
  CRun = #0#0#0#$FF#$FF;
  CMotif = #60#64#67#60#64#67;
begin
  Result := Default(TSet);
  AddFamily(Result, 'prose-dusk', 'At dusk ', 'birds sing.', 'b', 'birds sing.');
  AddFamily(Result, 'prose-water', 'The bay ', 'is calm.', 'is', 'is calm.');
  AddFamily(Result, 'word-1', 'lan', 'tern', 'tern', 'tern');
  AddCase(Result, 'word-2', '~!lant', 'ern');
  AddCase(Result, 'word-3', '~!lante', 'rn');
  AddFamily(Result, 'markup-1', '<id>', '7</id>', '7', '7</id>');
  AddFamily(Result, 'markup-2', '<p>', 'up</p>', 'up', 'up</p>');
  AddFamily(Result, 'url', '[http://', 'oak.io/go/go/end', 'oak.io/go/go/end',
    'oak.io/go/go/end');
  AddFamily(Result, 'short', 'Flag?', 'on', 'on', 'on');
  AddFamily(Result, 'short-exception', 'Size?', 'large', 'l', 'l');
  AddFamily(Result, 'empty', 'Blank?', '', '', '');
  AddFamily(Result, 'empty-exception', 'Reply?', 'yes', '', '');
  AddFamily(Result, 'uncut', 'Wind?', 'east', '', 'east');
  AddFamily(Result, 'binary', #$F2#$E0, CRun, CRun, CRun);
  AddFamily(Result, 'notes', #$F3#$E1, CMotif, CMotif, CMotif);
end;

{ Separate records for the second experiment. Freeze the singleton
  restriction and fit its weight before looking at these replies. }
function Replication: TSet;
const
  CRun = #$FF#$FF#$FF#$FF#0#0;
  CMotif = #72#71#67#72#71#67;
begin
  Result := Default(TSet);
  AddFamily(Result, 'prose-hill', 'On the hill ', 'sheep graze.', 'sheep', 'sheep graze.');
  AddFamily(Result, 'prose-port', 'In port ', 'ships wait.', 'sh', 'ships wait.');
  AddFamily(Result, 'prose-light', 'Light ', 'fills the room.', 'f', 'fills the room.');
  AddFamily(Result, 'word', 'cinn', 'amon', 'a', 'amon');
  AddFamily(Result, 'markup-tag', '<tag>', 'v</tag>', 'v', 'v</tag>');
  AddFamily(Result, 'markup-key', '<key>', '32</key>', '32', '32</key>');
  AddFamily(Result, 'markup-x', '<x>', 'abc</x>', 'abc', 'abc</x>');
  AddFamily(Result, 'path', '/bin/', 'cat/cat/out', 'cat/cat/out', 'cat/cat/out');
  AddFamily(Result, 'yes', 'Pass?', 'y', 'y', 'y');
  AddFamily(Result, 'abbr', 'Month?', 'march', 'mar', 'mar');
  AddFamily(Result, 'number', 'Count?', '245', '2', '2');
  AddFamily(Result, 'silent', 'Ignore?', '', '', '');
  AddFamily(Result, 'decline', 'Print?', 'copy', '', '');
  AddFamily(Result, 'needed', 'Color?', 'blue', '', 'blue');
  AddFamily(Result, 'bytes', #$F4#$E2, CRun, CRun, CRun);
  AddFamily(Result, 'tune', #$F5#$E3, CMotif, CMotif, CMotif);
end;

{ A countercheck for over-generalization. Both headers have direct
  evidence. Each cue is queried twice, changing only the header.
  Half of the families have extra short records, half extra long. }
procedure AddPair(var ASet: TSet; const AName: String;
  const ACue, AShort, ALong: RawByteString; const APreferShort: Boolean);
var
  LIndex: Integer;
  LShared: RawByteString;
begin
  Check((AShort <> ALong) and (Copy(ALong, 1, Length(AShort)) = AShort),
    'Pair must share the shorter answer');
  AddSource(ASet, '!' + ACue + AShort, 1);
  AddSource(ASet, '+' + ACue + ALong, 1);
  if APreferShort then
  begin
    LShared := AShort;
  end
  else
  begin
    LShared := ALong;
  end;
  for LIndex := 1 to 5 do
  begin
    AddSource(ASet, AnsiChar(Ord('0') + LIndex) + ACue + LShared, 1);
  end;
  AddCase(ASet, AName + '-short', '~!' + ACue, AShort);
  AddCase(ASet, AName + '-long', '~+' + ACue, ALong);
end;

function PairedHeaders(const AReverse: Boolean): TSet;
var
  LIndex: Integer;
begin
  Result := Default(TSet);
  Result.HeaderPairs := True;
  AddPair(Result, 'river', 'A river ', 'runs', 'runs south.', True);
  AddPair(Result, 'tide', 'The tide ', 'is', 'is out.', False);
  AddPair(Result, 'depth', 'Depth?', '10', '100', True);
  AddPair(Result, 'day', 'Day?', 'sun', 'sunday', False);
  AddPair(Result, 'comment', 'Note?', '', 'later', True);
  AddPair(Result, 'choice', 'Choose?', '', 'left', False);
  AddPair(Result, 'run', #$F6#$E4, #0, #0#0#$FF, True);
  AddPair(Result, 'sequence', #$F7#$E5, #62#66, #62#66#62#66, False);
  if AReverse then
  begin
    for LIndex := 0 to High(Result.Training) do
    begin
      case Result.Training[LIndex][1] of
        '!': Result.Training[LIndex][1] := '+';
        '+': Result.Training[LIndex][1] := '!';
      end;
    end;
    for LIndex := 0 to High(Result.Cases) do
    begin
      case Result.Cases[LIndex].Prompt[2] of
        '!': Result.Cases[LIndex].Prompt[2] := '+';
        '+': Result.Cases[LIndex].Prompt[2] := '!';
      end;
    end;
  end;
end;

function Legacy: TSet;
var
  LNoise: RawByteString;
  LState: Cardinal;
  LIndex: Integer;
begin
  Result := Default(TSet);
  SetLength(LNoise, 4096);
  LState := 7654321;
  for LIndex := 1 to Length(LNoise) do
  begin
    LState := Cardinal((QWord(LState) * 1664525 + 1013904223) and $FFFFFFFF);
    LNoise[LIndex] := AnsiChar(Ord('a') + ((LState shr 16) mod 26));
  end;
  AddSource(Result, LNoise, 1);
  AddSource(Result, '[http://example.org/doc', 8);
  AddSource(Result, 'Q:ok', 6);
  AddSource(Result, 'E:', 6);
  AddSource(Result, #0#$FE#$80#0#$FF, 6);
  AddCase(Result, 'legacy-url', '[h', 'ttp://example.org/doc');
  AddCase(Result, 'legacy-short', 'Q:', 'ok');
  AddCase(Result, 'legacy-empty', 'E:', '');
  AddCase(Result, 'legacy-binary', #0#$FE, #$80#0#$FF);
end;

function Learn(const ATraining: TMuseSpans; const ALegacy: Boolean): TMuseModel;
var
  LSources: array of TLearningSource;
  LLimits: TLearningLimits;
  LReport: TLearningResult;
  LCloudStats: TCloudLearnStats;
  LIndex: Integer;
begin
  LLimits := DefaultLearningLimits;
  LLimits.MaxDistance := 2;
  if ALegacy then
  begin
    LLimits.MaxDistance := 32;
    LLimits.MaxEvidence := 1024;
    LLimits.MaxLinks := 1024;
  end;
  SetLength(LSources, Length(ATraining));
  try
    for LIndex := 0 to High(LSources) do
    begin
      LSources[LIndex].ContentId := 'src-' + IntToStr(LIndex);
      LSources[LIndex].Selected := True;
      LSources[LIndex].Stream := TMemoryStream.Create;
      LSources[LIndex].Stream.WriteBuffer(ATraining[LIndex][1], Length(ATraining[LIndex]));
      LSources[LIndex].Stream.Position := 0;
    end;
    Result := LearnModel(LSources, LLimits, DefaultCloudLearnOptions, LReport, LCloudStats);
  finally
    for LIndex := 0 to High(LSources) do
    begin
      LSources[LIndex].Stream.Free;
    end;
  end;
  if not ALegacy then
  begin
    Check((LReport.PrunedEvidence = 0) and (LReport.PrunedLinks = 0),
      'Pooling requires nested, unpruned source counts');
  end;
  WriteLn('TRAIN sources=', Length(ATraining), ' bytes=', LReport.SelectedBytes,
    ' islands=', Length(Result.Islands), ' clouds=', Length(Result.Clouds),
    ' adaptive=', LReport.Adaptive, ' pruned-links=', LReport.PrunedLinks);
end;

function Calibrate(const ASet: TSet; const ASingletonsOnly: Boolean): Integer;
var
  LReader: TMemoryModelReader;
  LExample: TExample;
  LPath: TEndingPath;
  LHits: array[0..High(Weights)] of Integer;
  LIndex: Integer;
  LStopped: Boolean;
  LOutput: RawByteString;
  LBest: Integer;
begin
  LReader := TMemoryModelReader.Create('calibrate', 'v1', Learn(ASet.Training, False));
  try
    FillChar(LHits, SizeOf(LHits), 0);
    for LExample in ASet.Cases do
    begin
      LPath := FreezePath(LReader, LExample.Prompt, ByteLimit);
      if LExample.Name = 'rain' then
      begin
        Check((Length(LPath.Boundaries) >= 2) and
          (LPath.Boundaries[1].Total = 1) and (LPath.Boundaries[1].Ends = 1) and
          (LPath.Boundaries[1].OtherTotal = 6) and (LPath.Boundaries[1].OtherEnds = 0),
          'Shorter cue counts must exclude the longer cue observations');
      end;
      for LIndex := Low(Weights) to High(Weights) do
      begin
        LOutput := SelectEnding(LPath, Weights[LIndex], LStopped, ASingletonsOnly);
        WriteLn('FIT case=', LExample.Name, ' weight=', Weights[LIndex],
          ' bytes=', HexBytes(LOutput), ' stopped=', LStopped,
          ' correct=', LStopped and (LOutput = LExample.Reference));
        Inc(LHits[LIndex], Ord(LStopped and (LOutput = LExample.Reference)));
      end;
    end;
    LBest := 0;
    for LIndex := Low(Weights) to High(Weights) do
    begin
      WriteLn('CALIBRATION singleton=', ASingletonsOnly, ' weight=', Weights[LIndex],
        ' exact=', LHits[LIndex],
        '/', Length(ASet.Cases));
      if LHits[LIndex] > LHits[LBest] then
      begin
        LBest := LIndex;
      end;
    end;
    Result := Weights[LBest];
  finally
    LReader.Free;
  end;
end;

function NativeOutcome(const AReader: TMuseReader; const APrompt: RawByteString;
  const AClouds: Boolean): TOutcome;
var
  LOptions: TGenerationOptions;
  LGraph: TReplyGraph;
begin
  Result := Default(TOutcome);
  LOptions := BaselineGenerationOptions;
  LOptions.Seed := 42;
  LOptions.MaxBytes := ByteLimit;
  LOptions.MaxRounds := ByteLimit;
  if AClouds then
  begin
    LOptions.CloudLookup := DefaultCloudLookupLimits;
  end;
  LGraph := Generate(AReader, APrompt, nil, LOptions);
  Result.Bytes := LGraph.Output;
  Result.Complete := LGraph.Reason = grComplete;
  Result.HasCandidate := LGraph.HasCandidate;
  WriteStr(Result.Reason, LGraph.Reason, '/', LGraph.Diagnostics.Budget,
    '/lookup=', Ord(LGraph.Diagnostics.LookupLimited),
    '/cloud=', Ord(LGraph.CloudLimited), '/search=', Ord(LGraph.Diagnostics.SearchLimited));
end;

{ Diagnostic at the first differing byte. Look across all matching learned
  tiers, before the bounded generator selects one and applies path constraints.
  No reference prefix is used until all compared replies have been frozen. }
function Evidence(const AModel: TMuseModel; const ACase: TExample;
  const AMetrics: TCompletionMetrics): String;
var
  LPrefix: RawByteString;
  LNext: RawByteString;
  LItem: TPrediction;
  LChoices: TPredictions;
begin
  if AMetrics.Exact then
  begin
    Exit('exact');
  end;
  LPrefix := ACase.Prompt + Copy(ACase.Reference, 1, AMetrics.Matched);
  LNext := Copy(ACase.Reference, AMetrics.Matched + 1, 1);
  LChoices := PredictWithBackoff(AModel.Islands, LPrefix, nil, Length(ACase.Prompt));
  for LItem in LChoices do
  begin
    if Copy(LItem.Link.Value, 1, 1) = LNext then
    begin
      if LNext = '' then
      begin
        Result := 'end-link';
      end
      else
      begin
        Result := 'byte-link';
      end;
      if (LItem.Link.Cue = LChoices[0].Link.Cue) and
        (LItem.Link.Given = LChoices[0].Link.Given) then
      begin
        Exit(Result + '/first');
      end;
      Exit(Result + '/backoff');
    end;
  end;
  Result := 'absent';
end;

procedure Observe(const AModel: TMuseModel; const ACase: TExample; const AMethod: TMethod;
  const AResult, AWfc: TOutcome; var ATotals: TTotals);
var
  LShared: Integer;
  LMetrics: TCompletionMetrics;
begin
  LMetrics := AResult.Metrics;
  LShared := Min(Length(AResult.Bytes), Length(AWfc.Bytes));
  Inc(ATotals.Lengths[Length(AResult.Bytes)]);
  Inc(ATotals.Exact, Ord(LMetrics.Exact));
  Inc(ATotals.Matched, LMetrics.Matched);
  Inc(ATotals.Returned, Length(AResult.Bytes));
  Inc(ATotals.Early, Ord(LMetrics.Early));
  Inc(ATotals.Overrun, Ord(LMetrics.Overrun));
  Inc(ATotals.FalseEmpty, Ord(LMetrics.FalseEmpty));
  Inc(ATotals.ValidRepeat, Ord(LMetrics.ValidRepeat));
  Inc(ATotals.UnsupportedCycle, Ord(LMetrics.UnsupportedCycle));
  Inc(ATotals.Incomplete, Ord(not AResult.HasCandidate or not AResult.Complete));
  Inc(ATotals.Paired, Min(LMetrics.Matched, LShared));
  Inc(ATotals.PairedWfc, Min(AWfc.Metrics.Matched, LShared));
  WriteLn('REPLY case=', ACase.Name, ' method=', Names[AMethod],
    ' bytes=', HexBytes(AResult.Bytes), ' length=', Length(AResult.Bytes),
    ' candidate=', AResult.HasCandidate, ' complete=', AResult.Complete,
    ' reason=', AResult.Reason, ' exact=', LMetrics.Exact,
    ' prefix=', LMetrics.Matched, ' shared=', LShared,
    ' paired=', Min(LMetrics.Matched, LShared), '/', Min(AWfc.Metrics.Matched, LShared),
    ' next=', Evidence(AModel, ACase, LMetrics),
    ' early=', Ord(LMetrics.Early), ' false-empty=', Ord(LMetrics.FalseEmpty),
    ' overrun=', Ord(LMetrics.Overrun), ' valid-repeat=', Ord(LMetrics.ValidRepeat),
    ' unsupported-repeat=', Ord(LMetrics.UnsupportedCycle));
end;

function Histogram(const ATotals: TTotals): String;
var
  LLength: Integer;
begin
  Result := '';
  for LLength := 0 to ByteLimit do
  begin
    if ATotals.Lengths[LLength] > 0 then
    begin
      if Result <> '' then
      begin
        Result := Result + ',';
      end;
      Result := Result + IntToStr(LLength) + 'x' + IntToStr(ATotals.Lengths[LLength]);
    end;
  end;
end;

procedure Measure(const AName: String; const ASet: TSet; const AWeight: Integer;
  const ALegacy, ASingletonsOnly: Boolean);
var
  LReader: TMemoryModelReader;
  LModel: TMuseModel;
  LCase: TExample;
  LPath: TEndingPath;
  LResults: array[TMethod] of TOutcome;
  LTotals: array[TMethod] of TTotals;
  LMethod: TMethod;
  LLast: TMethod;
  LOther: TMethod;
  LShared: Integer;
  LPaired: array[TMethod, TMethod] of Integer;
  LShortExact: array[TMethod] of Boolean;
  LCaseIndex: Integer;
  LSource: RawByteString;
begin
  LModel := Learn(ASet.Training, ALegacy);
  LReader := TMemoryModelReader.Create('measure', 'v1', LModel);
  try
    LLast := pmPooled;
    if ALegacy then
    begin
      LLast := pmSuffix;
    end;
    FillChar(LTotals, SizeOf(LTotals), 0);
    FillChar(LPaired, SizeOf(LPaired), 0);
    FillChar(LShortExact, SizeOf(LShortExact), 0);
    for LCaseIndex := 0 to High(ASet.Cases) do
    begin
      LCase := ASet.Cases[LCaseIndex];
      if not ALegacy then
      begin
        for LSource in ASet.Training do
        begin
          Check(Pos(LCase.Prompt, LSource) = 0, 'Test prompt occurs in training');
        end;
      end;
      LResults[pmIslands] := NativeOutcome(LReader, LCase.Prompt, False);
      LResults[pmWfc] := NativeOutcome(LReader, LCase.Prompt, True);
      LResults[pmSuffix].Bytes := SuffixContinuation(ASet.Training, LCase.Prompt,
        ByteLimit, LResults[pmSuffix].Complete);
      if not ALegacy then
      begin
        LPath := FreezePath(LReader, LCase.Prompt, ByteLimit);
        LResults[pmLocal].Bytes := SelectEnding(LPath, 0, LResults[pmLocal].Complete);
        LResults[pmPooled].Bytes := SelectEnding(LPath, AWeight,
          LResults[pmPooled].Complete, ASingletonsOnly);
        Check(Length(LPath.Boundaries) = Length(LPath.Bytes) + 1, 'Boundary count');
      end;
      WriteLn('CASE name=', LCase.Name, ' prompt=', HexBytes(LCase.Prompt),
        ' expected=', HexBytes(LCase.Reference));
      for LMethod := Low(TMethod) to LLast do
      begin
        if LMethod >= pmSuffix then
        begin
          LResults[LMethod].HasCandidate := LResults[LMethod].Complete or
            (LResults[LMethod].Bytes <> '');
          if LResults[LMethod].Complete then
          begin
            LResults[LMethod].Reason := 'end';
          end
          else
          begin
            LResults[LMethod].Reason := 'unfinished';
          end;
        end;
        Check(Length(LResults[LMethod].Bytes) <= ByteLimit, 'Exceeded byte limit');
        LResults[LMethod].Metrics := CompletionMetrics(LCase.Reference,
          LResults[LMethod].Bytes, LResults[LMethod].HasCandidate, LResults[LMethod].Complete);
      end;
      for LMethod := Low(TMethod) to LLast do
      begin
        Observe(LModel, LCase, LMethod, LResults[LMethod], LResults[pmWfc], LTotals[LMethod]);
        if ASet.HeaderPairs then
        begin
          if Odd(LCaseIndex) then
          begin
            Inc(LTotals[LMethod].ExactPairs,
              Ord(LShortExact[LMethod] and LResults[LMethod].Metrics.Exact));
          end
          else
          begin
            LShortExact[LMethod] := LResults[LMethod].Metrics.Exact;
          end;
        end;
        for LOther := Low(TMethod) to LLast do
        begin
          LShared := Min(Length(LResults[LMethod].Bytes), Length(LResults[LOther].Bytes));
          Inc(LPaired[LMethod, LOther], Min(LResults[LMethod].Metrics.Matched, LShared));
        end;
      end;
    end;
    for LMethod := Low(TMethod) to LLast do
    begin
      WriteLn('TOTAL set=', AName, ' method=', Names[LMethod],
        ' cases=', Length(ASet.Cases), ' exact=', LTotals[LMethod].Exact,
        ' prefix=', LTotals[LMethod].Matched, ' emitted=', LTotals[LMethod].Returned,
        ' paired=', LTotals[LMethod].Paired, '/', LTotals[LMethod].PairedWfc,
        ' early=', LTotals[LMethod].Early, ' overrun=', LTotals[LMethod].Overrun,
        ' false-empty=', LTotals[LMethod].FalseEmpty,
        ' incomplete=', LTotals[LMethod].Incomplete,
        ' repeats=', LTotals[LMethod].ValidRepeat,
        ' unsupported=', LTotals[LMethod].UnsupportedCycle,
        ' lengths=', Histogram(LTotals[LMethod]));
      if ASet.HeaderPairs then
      begin
        WriteLn('BOTH set=', AName, ' method=', Names[LMethod],
          ' exact-pairs=', LTotals[LMethod].ExactPairs, '/', Length(ASet.Cases) div 2);
      end;
      for LOther := Low(TMethod) to LLast do
      begin
        if LMethod < LOther then
        begin
          WriteLn('PAIR set=', AName, ' left=', Names[LMethod], ' right=', Names[LOther],
            ' matched=', LPaired[LMethod, LOther], '/', LPaired[LOther, LMethod]);
        end;
      end;
    end;
  finally
    LReader.Free;
  end;
end;

procedure CheckBaseline;
var
  LStopped: Boolean;
  LAnswer: RawByteString;
begin
  LAnswer := SuffixContinuation(['A'#0#$FF, 'A'#0#$FF], 'A', 2, LStopped);
  Check(LStopped and (LAnswer = #0#$FF), 'Binary or exact-cap end');
  LAnswer := SuffixContinuation(['A', 'A'#0], 'A', 0, LStopped);
  Check(not LStopped and (LAnswer = ''), 'Cap or byte-before-end tie');
  LAnswer := SuffixContinuation(['X', 'QZ'], 'X', 4, LStopped);
  Check(LStopped and (LAnswer = ''), 'Source boundary');
end;

procedure CheckEndings;
var
  LPath: TEndingPath;
  LStopped: Boolean;
  LOutput: RawByteString;
begin
  LPath := Default(TEndingPath);
  LPath.Bytes := #0;
  SetLength(LPath.Boundaries, 2);
  LOutput := SelectEnding(LPath, 4, LStopped, True);
  Check(not LStopped, 'Missing evidence treated as a valid ending');
  LPath.Boundaries[0].Ends := 1;
  LPath.Boundaries[0].Total := 1;
  LPath.Boundaries[0].OtherTotal := 6;
  LPath.Boundaries[1].Ends := 6;
  LPath.Boundaries[1].Total := 6;
  LOutput := SelectEnding(LPath, 0, LStopped);
  Check(LStopped and (LOutput = ''), 'Local empty ending');
  LOutput := SelectEnding(LPath, 4, LStopped, True);
  Check(LStopped and (LOutput = #0), 'Pooled singleton on frozen binary path');
  LPath.Boundaries[0].Ends := 2;
  LPath.Boundaries[0].Total := 2;
  LOutput := SelectEnding(LPath, 4, LStopped, True);
  Check(LStopped and (LOutput = ''), 'Multiple local ends should stay local');
  LOutput := SelectEnding(LPath, 4, LStopped);
  Check(LStopped and (LOutput = #0), 'Unrestricted pooling');
end;

procedure Run;
var
  LWeight: Integer;
begin
  CheckCompletionMetrics;
  CheckBaseline;
  CheckEndings;
  LWeight := Calibrate(Calibration, False);
  WriteLn('FROZEN set=validation weight=', LWeight, ' seed=42 max-bytes=', ByteLimit);
  Measure('validation', Validation, LWeight, False, False);
  LWeight := Calibrate(Calibration, True);
  WriteLn('FROZEN set=replication weight=', LWeight, ' seed=42 max-bytes=', ByteLimit);
  Measure('replication', Replication, LWeight, False, True);
  Measure('headers', PairedHeaders(False), LWeight, False, True);
  Measure('reversed', PairedHeaders(True), LWeight, False, True);
  Measure('legacy', Legacy, 0, True, False);
  WriteLn('PASS P02 continuation measurements');
end;

begin
  Run;
end.
