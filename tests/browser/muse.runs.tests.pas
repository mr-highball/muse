(*
Copyright (c) 2026 mr-highball
SPDX-License-Identifier: LicenseRef-Muse-NC-1.0
Muse - noncommercial research and use with attribution.
Commercial use requires written permission. See LICENSE and NOTICE.md.
*)
unit muse.runs.tests;

{$mode delphi}
{$H+}

interface

procedure CheckRunComparison;

implementation

uses
  SysUtils,
  muse.browser.runs;

procedure Check(const ACondition: Boolean; const AMessage: String);
begin
  if not ACondition then
  begin
    raise Exception.Create(AMessage);
  end;
end;

procedure CheckRunComparison;
const
  InputText = 'id'#9'group_id'#9'domain'#9'record_kind'#9'history_hex'#9 +
    'prompt_hex'#9'expected_hex'#9'true_end'#9'truncated'#9'censored'#10 +
    'one'#9'g'#9'd'#9'k'#9'aa;Bb'#9'0a'#9'0102'#9'1'#9'0'#9'0'#10 +
    'two'#9'g'#9'd'#9'k'#9'-'#9'0b'#9'03'#9'1'#9'1'#9'0';
  Header = 'id'#9'group_id'#9'domain'#9'record_kind'#9'expected_hex'#9 +
    'output_hex'#9'reason'#9'budget_kind'#9'exact_match'#9'true_end'#9 +
    'matched_prefix_b'#9'latency_us';
  BaseText = Header + #10 +
    'one'#9'g'#9'd'#9'k'#9'0102'#9'01'#9'grComplete'#9'gbNone'#9'0'#9'1'#9'1'#9'8'#10 +
    'two'#9'g'#9'd'#9'k'#9'03'#9'03'#9'grComplete'#9'gbNone'#9'1'#9'1'#9'1'#9'9';
  TestText = Header + #10 +
    'one'#9'g'#9'd'#9'k'#9'0102'#9'0102'#9'grComplete'#9'gbNone'#9'1'#9'1'#9'2'#9'7'#10 +
    'two'#9'g'#9'd'#9'k'#9'03'#9'03'#9'grComplete'#9'gbNone'#9'1'#9'1'#9'1'#9'9';
var
  LBase: TRunReport;
  LError: String;
  LInputs: TRunReport;
  LPairs: TRunPairs;
  LTest: TRunReport;
  LText: String;
begin
  Check(ParseRunReport(InputText, True, LInputs, LError), LError);
  Check(ParseRunReport(BaseText, False, LBase, LError), LError);
  Check(ParseRunReport(TestText, False, LTest, LError), LError);
  Check((LInputs.Rows[0].HistoryHex = 'AA|BB') and
    (not LInputs.Rows[1].EndQualified), 'Input normalization trusted truncation');
  Check(CompareRuns(LBase, LTest, LInputs, LPairs, LError), LError);
  Check((Length(LPairs) = 2) and (LPairs[0].Outcome = rrWin) and
    LPairs[0].IsEnd and (LPairs[0].InputIndex = 0),
    'Confirmed exact end was not a win');
  Check((LPairs[1].Outcome = rrSame) and (not LPairs[1].IsEnd),
    'Truncated label was trusted as end evidence');
  Check(CompareRuns(LBase, LTest, Default(TRunReport), LPairs, LError),
    LError);
  Check((LPairs[0].Outcome = rrChanged) and (not LPairs[0].IsEnd),
    'Plain Neon report promoted an unqualified exact result');

  Check(ParseRunReport(Header + #9'truncated'#10 +
    'one'#9'g'#9'd'#9'k'#9'0102'#9'0102'#9'grComplete'#9'gbNone'#9'1'#9'1'#9'2'#9'7'#9'1',
    False, LTest, LError), LError);
  Check(CompareRuns(LBase, LTest, LInputs, LPairs, LError), LError);
  Check((LPairs[0].Outcome = rrConflict) and (not LPairs[0].IsEnd),
    'Companion input overrode a truncated candidate');
  Check(ParseRunReport(Header + #9'censored'#10 +
    'one'#9'g'#9'd'#9'k'#9'0102'#9'0102'#9'grComplete'#9'gbNone'#9'1'#9'1'#9'2'#9'7'#9'1',
    False, LTest, LError), LError);
  Check(CompareRuns(LTest, LBase, LInputs, LPairs, LError), LError);
  Check((LPairs[0].Outcome = rrConflict) and (not LPairs[0].IsEnd),
    'Companion input overrode a censored baseline');
  Check(ParseRunReport(Header + #9'history_hex'#10 +
    'one'#9'g'#9'd'#9'k'#9'0102'#9'0102'#9'grComplete'#9'gbNone'#9'1'#9'1'#9'2'#9'7'#9'CC',
    False, LTest, LError), LError);
  Check(CompareRuns(LBase, LTest, LInputs, LPairs, LError), LError);
  Check((LPairs[0].Outcome = rrConflict) and (not LPairs[0].IsEnd),
    'Different questions in history were paired');

  Check(ParseRunReport(Header + #10 +
    'one'#9'g'#9'd'#9'k'#9'0102'#9'0102'#9'other'#9'gbNone'#9'0'#9'1'#9'2'#9'7',
    False, LTest, LError), LError);
  Check(CompareRuns(LBase, LTest, LInputs, LPairs, LError), LError);
  Check((LPairs[0].Outcome = rrChanged) and (not LPairs[0].IsEnd or
    (not LTest.Rows[0].Exact)),
    'Prefix improvement was incorrectly promoted to a win');

  Check(ParseRunReport(Header + #10 +
    'new'#9'g'#9'd'#9'k'#9'01'#9'01'#9'grComplete'#9'gbNone'#9'1'#9'1'#9'1'#9'7'#10 +
    'new'#9'g'#9'd'#9'k'#9'01'#9'01'#9'grComplete'#9'gbNone'#9'1'#9'1'#9'1'#9'7',
    False, LTest, LError), LError);
  Check(CompareRuns(Default(TRunReport), LTest, Default(TRunReport),
    LPairs, LError) and (Length(LPairs) = 2) and
    (LPairs[0].Outcome = rrDuplicate) and
    (LPairs[1].Outcome = rrDuplicate),
    'Candidate-only duplicates were hidden');

  Check(not ParseRunReport(Header + #10 +
    'bad'#9'g'#9'd'#9'k'#9'01'#9'01'#9'r'#9'b'#9'2'#9'1'#9'1'#9'7',
    False, LTest, LError), 'Invalid flag was accepted');

  LText := 'id'#9'group_id'#9'domain'#9'record_kind'#9'expected_hex'#9 +
    'output_hex'#9'reason'#9'budget_kind'#9'exact_match'#9'true_end'#9 +
    'matched_prefix_b'#9'matched_common_b'#9'common_len_b'#9'emitted_b'#9 +
    'early_stop'#9'overrun_b'#9'target_in_domain'#9'first_div_pos'#9 +
    'first_div_cause'#9'cold_bytes'#9'warm_bytes'#9'island_reads'#9 +
    'cloud_reads'#9'trust_page_reads'#9'active_islands'#9'active_clouds'#9 +
    'latency_us'#9'votes_active'#9'votes_abstained'#9 +
    'boundary_votes_active'#9'boundary_votes_abstained'#10 +
    'real'#9'g'#9'd'#9'k'#9'AA'#9'AA'#9'grComplete'#9'gbNone'#9 +
    '1'#9'1'#9'1'#9'1'#9'1'#9'1'#9'0'#9'0'#9'1'#9'-1'#9'-'#9 +
    '10'#9'0'#9'1'#9'0'#9'0'#9'1'#9'0'#9'5.5'#9'2'#9'1'#9'1'#9'0';
  Check(ParseRunReport(LText, False, LTest, LError) and
    (LTest.Rows[0].Latency = '5.5 us'),
    'Real Neon exporter header was not accepted: ' + LError);

  LText := 'policy'#9'stop_mode'#9'cloud_mode'#9'index'#9'offset'#9 +
    'prompt_hex'#9'output_hex'#9'reference_hex'#9'match'#9'reason'#9 +
    'budget'#10 +
    'baseline'#9'supported'#9'islands-only'#9'0'#9'10'#9'AA'#9 +
    'BB'#9'BC'#9'0'#9'grComplete'#9'gbNone'#10 +
    'blend'#9'explore'#9'cloud-wfc'#9'0'#9'10'#9'AA'#9 +
    'BB'#9'BC'#9'0'#9'grComplete'#9'gbNone';
  Check(ParseRunReport(LText, False, LTest, LError) and
    (Length(LTest.Modes) = 2) and
    (LTest.Rows[1].ModeKey = 'blend / explore / cloud-wfc'),
    'Stoptrial modes were not retained: ' + LError);

  Check(not ParseRunReport(Header + #9'id'#10, False, LTest, LError),
    'Duplicate header was accepted');
  Check(not ParseRunReport(Header + #10 + 'short'#9'g', False,
    LTest, LError), 'Short TSV row was accepted');
  Check(not ParseRunReport(Header + #10 +
    'metric'#9'g'#9'd'#9'k'#9'AA'#9'AA'#9'grComplete'#9'gbNone'#9 +
    '1'#9'1'#9'0'#9'1', False, LTest, LError),
    'Incorrect prefix metric was accepted');
end;

end.
