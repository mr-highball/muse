(*
Copyright (c) 2026 mr-highball
SPDX-License-Identifier: LicenseRef-Muse-NC-1.0
Muse - noncommercial research and use with attribution.
Commercial use requires written permission. See LICENSE and NOTICE.md.
*)
unit muse.browser.runexamples;

{$mode delphi}
{$H+}

interface

procedure RunExample(out ABaseline, ACandidate, AInputs: String);

implementation

uses
  SysUtils;

const
  ReportHeader = 'id'#9'group_id'#9'domain'#9'record_kind'#9'expected_hex'#9 +
    'output_hex'#9'reason'#9'budget_kind'#9'exact_match'#9'true_end'#9 +
    'matched_prefix_b'#9'matched_common_b'#9'common_len_b'#9'emitted_b'#9 +
    'early_stop'#9'overrun_b'#9'target_in_domain'#9'first_div_pos'#9 +
    'first_div_cause'#9'cold_bytes'#9'warm_bytes'#9'island_reads'#9 +
    'cloud_reads'#9'trust_page_reads'#9'active_islands'#9'active_clouds'#9 +
    'latency_us'#9'votes_active'#9'votes_abstained'#9 +
    'boundary_votes_active'#9'boundary_votes_abstained';
  InputHeader = 'id'#9'group_id'#9'domain'#9'record_kind'#9'history_hex'#9 +
    'prompt_hex'#9'expected_hex'#9'true_end'#9'truncated'#9'censored';

function HexBytes(const AValue: String): String;
const
  HexDigits = '0123456789ABCDEF';
var
  LI: Integer;
begin
  SetLength(Result, Length(AValue) * 2);
  for LI := 1 to Length(AValue) do
  begin
    Result[(LI - 1) * 2 + 1] := HexDigits[(Ord(AValue[LI]) shr 4) + 1];
    Result[(LI - 1) * 2 + 2] := HexDigits[(Ord(AValue[LI]) and $0F) + 1];
  end;
end;

function MatchedPrefix(const AExpected, AOutput: String): Integer;
begin
  Result := 0;
  while (Result < Length(AExpected)) and (Result < Length(AOutput)) and
    (AExpected[Result + 1] = AOutput[Result + 1]) do
  begin
    Inc(Result);
  end;
end;

procedure AddInput(var AText: String; const AId, AGroup, ADomain,
  AKind: String; const APrompt, AExpected: String;
  const ATrueEnd, ACensored: Boolean);
begin
  AText := AText + AId + #9 + AGroup + #9 + ADomain + #9 + AKind + #9#9 +
    HexBytes(APrompt) + #9 + HexBytes(AExpected) + #9 +
    IntToStr(Ord(ATrueEnd)) + #9'0'#9 + IntToStr(Ord(ACensored)) + #10;
end;

procedure AddReport(var AText: String; const AId, AGroup, ADomain,
  AKind: String; const AExpected, AOutput: String;
  const ATrueEnd, ACensored: Boolean; const AReason, ABudget: String;
  const AColdBytes, AIslandReads, ACloudReads, ALatency: Integer);
var
  LCause: String;
  LCommon: Integer;
  LDivPos: Integer;
  LEarly: Boolean;
  LExact: Boolean;
  LOverrun: Integer;
  LPrefix: Integer;
begin
  LPrefix := MatchedPrefix(AExpected, AOutput);
  LCommon := Length(AExpected);
  if Length(AOutput) < LCommon then
  begin
    LCommon := Length(AOutput);
  end;
  LExact := ATrueEnd and (AExpected = AOutput);
  LEarly := (AReason = 'grComplete') and ATrueEnd and
    (LPrefix = Length(AOutput)) and
    (Length(AOutput) < Length(AExpected));
  LOverrun := 0;
  if ATrueEnd and (LPrefix = Length(AExpected)) and
    (Length(AOutput) > Length(AExpected)) then
  begin
    LOverrun := Length(AOutput) - Length(AExpected);
  end;
  if LExact then
  begin
    LDivPos := -1;
    LCause := 'exact';
  end
  else if (not ATrueEnd) and ACensored and
    (LPrefix = Length(AExpected)) then
  begin
    LDivPos := -1;
    LCause := 'exact_prefix_censored';
  end
  else if LOverrun > 0 then
  begin
    LDivPos := Length(AExpected);
    LCause := 'overrun';
  end
  else if AReason = 'grBudget' then
  begin
    LDivPos := LPrefix;
    LCause := 'budget_exit';
  end
  else if LEarly then
  begin
    LDivPos := LPrefix;
    LCause := 'premature_stop';
  end
  else
  begin
    LDivPos := LPrefix;
    LCause := 'ranking_or_constraint';
  end;
  AText := AText + AId + #9 + AGroup + #9 + ADomain + #9 + AKind + #9 +
    HexBytes(AExpected) + #9 + HexBytes(AOutput) + #9 + AReason + #9 +
    ABudget + #9 + IntToStr(Ord(LExact)) + #9 + IntToStr(Ord(ATrueEnd)) +
    #9 + IntToStr(LPrefix) + #9 + IntToStr(LPrefix) + #9 +
    IntToStr(LCommon) + #9 + IntToStr(Length(AOutput)) + #9 +
    IntToStr(Ord(LEarly)) + #9 + IntToStr(LOverrun) + #9'1'#9 +
    IntToStr(LDivPos) + #9 + LCause + #9 + IntToStr(AColdBytes) + #9'0'#9 +
    IntToStr(AIslandReads) + #9 + IntToStr(ACloudReads) + #9'0'#9'8'#9'3'#9 +
    IntToStr(ALatency) + '.00'#9'2'#9'1'#9'1'#9'1'#10;
end;

procedure AddCase(var ABaseline, ACandidate, AInputs: String;
  const AId, AGroup, ADomain, AKind: String;
  const APrompt, AExpected, ABaselineOutput, ACandidateOutput: String;
  const ATrueEnd, ACensored: Boolean; const ABaselineReason,
  ACandidateReason, ABaselineBudget, ACandidateBudget: String);
begin
  AddInput(AInputs, AId, AGroup, ADomain, AKind, APrompt, AExpected,
    ATrueEnd, ACensored);
  AddReport(ABaseline, AId, AGroup, ADomain, AKind, AExpected,
    ABaselineOutput, ATrueEnd, ACensored, ABaselineReason, ABaselineBudget,
    96, 7, 2, 120);
  AddReport(ACandidate, AId, AGroup, ADomain, AKind, AExpected,
    ACandidateOutput, ATrueEnd, ACensored, ACandidateReason, ACandidateBudget,
    88, 6, 2, 105);
end;

procedure RunExample(out ABaseline, ACandidate, AInputs: String);
begin
  ABaseline := ReportHeader + #10;
  ACandidate := ReportHeader + #10;
  AInputs := InputHeader + #10;

  AddCase(ABaseline, ACandidate, AInputs, 'hello', 'plain-1', 'text',
    'reply', 'Say hello.', 'Hello!', 'Hello', 'Hello!', True, False,
    'grComplete', 'grComplete', 'gbNone', 'gbNone');
  AddCase(ABaseline, ACandidate, AInputs, 'continued', 'plain-2', 'text',
    'reply', 'Finish: The sky is ', 'blue.', 'bl', 'blue.', True, False,
    'grBudget', 'grComplete', 'gbBytes', 'gbNone');
  AddCase(ABaseline, ACandidate, AInputs, 'regression', 'plain-3', 'text',
    'reply', 'Name the color of grass.', 'green', 'green', 'great', True,
    False, 'grComplete', 'grComplete', 'gbNone', 'gbNone');
  AddCase(ABaseline, ACandidate, AInputs, 'open-end', 'plain-4', 'text',
    'reply', 'Begin a list: ', 'one, ', 'one, two', 'one, three', False,
    True, 'grBudget', 'grBudget', 'gbBytes', 'gbBytes');
  AddCase(ABaseline, ACandidate, AInputs, 'empty', 'plain-5', 'text',
    'reply', 'Return nothing.', '', '', '', True, False, 'grComplete',
    'grComplete', 'gbNone', 'gbNone');
  AddCase(ABaseline, ACandidate, AInputs, 'repetition', 'plain-6', 'text',
    'reply', 'Repeat twice, then stop.', 'go go stop', 'go go go',
    'go go stop', True, False, 'grRepeated', 'grComplete', 'gbNone',
    'gbNone');
  AddCase(ABaseline, ACandidate, AInputs, 'binary', 'bytes-1', 'binary',
    'machine', #$48#$89#$D8, #$48#$83#$C0#$01#$C3,
    #$48#$83#$C0, #$48#$83#$C0#$01#$C3, True, False, 'grBudget',
    'grComplete', 'gbBytes', 'gbNone');
end;

end.
