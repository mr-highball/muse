(*
Copyright (c) 2026 mr-highball
SPDX-License-Identifier: LicenseRef-Muse-NC-1.0
Muse - noncommercial research and use with attribution.
Commercial use requires written permission. See LICENSE and NOTICE.md.
*)
program muse.browserstate;

{$mode delphi}
{$H+}

uses
  SysUtils,
  muse.browser.runexamples,
  muse.browser.runs,
  muse.runbytes.tests,
  muse.runs.tests,
  muse.browser.state;

procedure Check(const ACondition: Boolean; const AMessage: String);
begin
  if not ACondition then
  begin
    raise Exception.Create(AMessage);
  end;
end;

procedure CheckViewerExample;
var
  LBaseline: String;
  LCandidate: String;
  LInputs: String;
  LError: String;
  LBase: TRunReport;
  LTest: TRunReport;
  LPrompts: TRunReport;
  LPairs: TRunPairs;
  LId: String;
  LIndex: Integer;
begin
  RunExample(LBaseline, LCandidate, LInputs);
  Check(ParseRunReport(LBaseline, False, LBase, LError), 'Example baseline ' + LError);
  Check(ParseRunReport(LCandidate, False, LTest, LError), 'Example candidate ' + LError);
  Check(ParseRunReport(LInputs, True, LPrompts, LError), 'Example inputs ' + LError);
  Check(CompareRuns(LBase, LTest, LPrompts, LPairs, LError), 'Example comparison ' + LError);
  Check(Length(LPairs) = 7, 'Expected seven synthetic cases');
  for LIndex := 0 to High(LPairs) do
  begin
    Check((LPairs[LIndex].InputIndex >= 0) and (LPairs[LIndex].Outcome <= rrSame),
      'Unpaired synthetic case');
    LId := LBase.Rows[LPairs[LIndex].LeftIndex].Id;
    if LId = 'regression' then
    begin
      Check(LPairs[LIndex].Outcome = rrLoss, 'Example regression');
    end
    else if LId = 'open-end' then
    begin
      Check((LPairs[LIndex].Outcome = rrChanged) and not LPairs[LIndex].IsEnd,
        'Censored data changed the exact score');
    end
    else if LId = 'empty' then
    begin
      Check(LPairs[LIndex].IsEnd and (LPairs[LIndex].Outcome = rrSame),
        'Example empty reply');
    end
    else if LId = 'binary' then
    begin
      Check(LPairs[LIndex].Outcome = rrWin, 'Example binary comparison');
    end;
  end;
end;

procedure CheckConversation(const AState: TMuseBrowserState);
var
  LBranch: TBrowserBranchInfo;
  LPrompt: TByteArray;
  LRequest: TBrowserGenerateRequest;
  LResponse: TBrowserGenerateResponse;
begin
  LBranch := Default(TBrowserBranchInfo);
  LBranch.BranchId := 'empty';
  LBranch.ModelId := 'a';
  LBranch.RevisionId := 'rev1';
  AState.StartFreshBranchLocal(LBranch);
  AState.SelectModel('b', 'rev2');
  SetLength(LPrompt, 3);
  LPrompt[0] := 0;
  LPrompt[1] := 255;
  LPrompt[2] := 128;
  LRequest := AState.BuildTurnRequest(LPrompt, True, DefaultBrowserGenOptions);
  Check(LRequest.AdaptiveWork,
    'Adaptive work was not enabled by default on a new browser state');
  AState.AdaptiveWork := False;
  LRequest := AState.BuildTurnRequest(LPrompt, True, DefaultBrowserGenOptions);
  Check(not LRequest.AdaptiveWork,
    'Manual work selection was not preserved on the request');
  AState.AdaptiveWork := True;
  Check((LRequest.ModelId = 'b') and (LRequest.BranchId = '') and
    (LRequest.ParentTurnId = ''), 'Model switch kept an empty branch from another model');

  LResponse := Default(TBrowserGenerateResponse);
  AState.RecordFailedTurn(LRequest, 'network_error', 'lost response', False, LResponse);
  LRequest.PromptBytes[0] := 42;
  Check(AState.PendingRetry.Active and (AState.TurnsTotal = 0) and
    (AState.PendingRetry.Request.RequestId = LRequest.RequestId) and
    BytesEqual(AState.PendingRetry.Request.PromptBytes, LPrompt),
    'Retry lost the original request or advanced the conversation');

  LRequest := AState.PendingRetry.Request;
  LResponse.Committed := True;
  LResponse.HasCandidate := True;
  LResponse.ModelId := LRequest.ModelId;
  LResponse.RevisionId := LRequest.RevisionId;
  LResponse.BranchId := 'b1';
  LResponse.TurnId := 't1';
  AState.RecordCommittedTurn(LRequest, LResponse);
  LResponse.IdempotentReplay := True;
  AState.RecordCommittedTurn(LRequest, LResponse);
  Check((AState.TurnsTotal = 1) and (Length(AState.Turns) = 1) and
    (AState.ActiveBranch.TipTurnId = 't1') and (not AState.PendingRetry.Active),
    'Replay duplicated the turn or left a pending retry');
  Check(AState.NeedsModelSwitchPrompt('a', 'rev1'), 'Populated chat lost its switch prompt');
end;

procedure CheckGenerationDefaults;
var
  LOptions: TBrowserGenOptions;
begin
  LOptions := DefaultBrowserGenOptions;
  Check((LOptions.Seed = 42) and (LOptions.MaxRounds = 16) and
    (LOptions.MaxBytes = 256) and (LOptions.MaxBacktracks = 64),
    'Browser scalar generation defaults differ from the native service');
  Check((LOptions.LookupProbes = 1024) and
    (LOptions.LookupIslands = 64) and (LOptions.LookupLinks = 4096) and
    (LOptions.LookupDepth = 3),
    'Browser island lookup defaults differ from the native service');
  Check(LOptions.CloudEnabled and (LOptions.CloudProbes = 256) and
    (LOptions.CloudClouds = 32) and (LOptions.CloudTransitions = 128) and
    (LOptions.CloudMaxActiveStates = 16) and
    LOptions.CloudUseScoring and LOptions.CloudUseInCollapse and
    (not LOptions.CloudUseSpatialBias),
    'Browser default options do not select Cloud WFC');
end;

procedure CheckLearningInputs(const AState: TMuseBrowserState);
var
  LDiff: TBrowserCollectionDiff;
  LSelection: TBrowserSelectionInfo;
begin
  AState.AdminModelId := 'a';
  AState.SelectedCollectionId := 'one';
  LDiff := Default(TBrowserCollectionDiff);
  LDiff.CollectionId := 'one';
  LDiff.BaseRevision := 'rev1';
  LSelection := Default(TBrowserSelectionInfo);
  LSelection.CollectionId := 'one';
  LSelection.ModelId := 'a';
  LSelection.SelectionId := 'frozen';
  AState.SetDiff(LDiff);
  AState.SetSelection(LSelection);
  Check(AState.HasDiff and AState.HasSelection, 'Current learning input was discarded');
  AState.SelectedCollectionId := 'two';
  AState.SetDiff(LDiff);
  AState.SetSelection(LSelection);
  Check((not AState.HasDiff) and (not AState.HasSelection),
    'Stale collection reply replaced the selected inputs');
  AState.SetModelRevisions('a', 'rev1', nil);
  AState.AdminModelId := 'b';
  AState.SetModelRevisions('a', 'rev2', nil);
  Check((AState.ModelDefaultRevision = '') and (AState.SelectedCollectionId = '') and
    (AState.AdminModelId = 'b'), 'Stale release reply changed the current model');
end;

var
  LAccount: TBrowserAccount;
  LState: TMuseBrowserState;
begin
  CheckGenerationDefaults;
  LState := TMuseBrowserState.Create;
  try
    LAccount := Default(TBrowserAccount);
    LAccount.Username := 'first';
    LAccount.Role := 'admin';
    LState.SetSession('first-session', LAccount);
    CheckConversation(LState);
    CheckLearningInputs(LState);
    LState.HistoryQuery := 'private';
    LAccount.Username := 'second';
    LAccount.Role := 'user';
    LState.SetSession('second-session', LAccount);
    Check(LState.IsSignedIn and (not LState.IsAdmin) and
      (LState.HistoryQuery = '') and (LState.AdminModelId = '') and
      (LState.ActiveBranch.BranchId = '') and (Length(LState.Turns) = 0),
      'New account inherited previous session state');
    CheckRunBytes;
    CheckRunComparison;
    CheckViewerExample;
    WriteLn('PASS Muse browser state, retries, learning inputs and run comparisons');
  finally
    LState.Free;
  end;
end.
