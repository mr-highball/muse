(*
Copyright (c) 2026 mr-highball
SPDX-License-Identifier: LicenseRef-Muse-NC-1.0
Muse - noncommercial research and use with attribution.
Commercial use requires written permission. See LICENSE and NOTICE.md.
*)
unit muse.browser.compare;

{$mode delphi}
{$H+}

interface

uses
  SysUtils,
  JS,
  Web,
  nyx.types,
  nyx.element.browser,
  muse.browser.runs;

type
  TRunSlot = (rsBaseline, rsCandidate, rsInputs);

  TRunSource = record
    Name: String;
    Report: TRunReport;
    SelectedMode: Integer;
    Reader: TJSFileReader;
    Error: String;
  end;

  { Owned by the admin tab. No service client, session token or persistent store. }
  TRunViewer = class
  private
    FContainer: INyxContainer;
    FRoot: TJSElement;
    FList: TJSElement;
    FDetail: TJSElement;
    FSearch: TJSHTMLInputElement;
    FFilter: TJSHTMLSelectElement;
    FSources: array[TRunSlot] of TRunSource;
    FReports: array[TRunSlot] of TRunReport;
    FPairs: TRunPairs;
    FMatches: array of Integer;
    FPage: Integer;
    FSelected: Integer;
    FHex: Boolean;
    FExample: Boolean;
    FError: String;
    procedure ClearSource(const ASlot: TRunSlot);
    procedure Reset;
    procedure Parse(const ASlot: TRunSlot; const AName, AText: String);
    procedure OpenFile(const ASlot: TRunSlot; const AFile: TJSFile);
    procedure LoadExample(AEvent: TJSEvent);
    procedure ClearAll(AEvent: TJSEvent);
    procedure Rebuild;
    procedure Render;
    procedure RenderSource(const AHost: TJSElement; const ASlot: TRunSlot);
    procedure RenderSummary;
    procedure FilterCases(AEvent: TJSEvent);
    procedure RenderList;
    procedure RenderCase(const AIndex: Integer);
    procedure RenderDetail;
    procedure RenderReply(const AHost: TJSElement; const ASlot: TRunSlot;
      const AIndex, ADifference: Integer);
  public
    constructor Create;
    destructor Destroy; override;
    procedure Mount(const AHost: TJSElement);
  end;

implementation

uses
  muse.browser.runbytes,
  muse.browser.runexamples;

const
  PageSize = 10;
  SlotNames: array[TRunSlot] of String = ('Baseline', 'Candidate', 'Inputs (optional)');
  OutcomeNames: array[TRunResult] of String = (
    'Win', 'Regression', 'Changed', 'Same', 'Baseline only', 'Candidate only',
    'Duplicate', 'Conflict'
  );
  OutcomeClasses: array[TRunResult] of String = (
    'win', 'loss', 'changed', 'same', 'issue', 'issue', 'issue', 'issue'
  );

function AddNode(const AHost: TJSElement; const ATag, AClass: String;
  const AText: String = ''): TJSElement;
begin
  Result := document.createElement(ATag);
  Result.className := AClass;
  if AText <> '' then
  begin
    Result.textContent := AText;
  end;
  AHost.appendChild(Result);
end;

function Action(const AHost: TJSElement; const ATitle: String;
  const AHandler: TJSRawEventHandler): TJSHTMLButtonElement;
begin
  Result := TJSHTMLButtonElement(AddNode(AHost, 'button', 'muse-btn', ATitle));
  Result.setAttribute('type', 'button');
  Result.addEventListener('click', AHandler);
end;

procedure ShowBytes(const AHost: TJSElement; const AHex: String;
  const ADifference: Integer; const AShowHex: Boolean);
var
  LParts: TRunExcerpt;
  LText: TJSElement;
  LMore: TJSHTMLButtonElement;
  LOffset: Integer;

  procedure Expand(AEvent: TJSEvent);
  var
    LIndex: Integer;
    LBlock: String;
  begin
    if LOffset = 0 then
    begin
      LText.textContent := '';
    end;
    for LIndex := 1 to 8 do
    begin
      if AShowHex and (LOffset > 0) then
      begin
        LText.appendChild(document.createTextNode(' '));
      end;
      LBlock := NextRunBlock(AHex, AShowHex, LOffset);
      LText.appendChild(document.createTextNode(LBlock));
      if LOffset >= Length(AHex) div 2 then
      begin
        AHost.removeChild(LMore);
        Exit;
      end;
    end;
    LMore.textContent := 'Read more · ' + IntToStr(LOffset) + ' of ' +
      IntToStr(Length(AHex) div 2) + ' bytes';
  end;

begin
  LParts := RunExcerpt(AHex, ADifference, AShowHex);
  LText := AddNode(AHost, 'pre', 'run-bytes');
  LText.appendChild(document.createTextNode(LParts.BeforeMark));
  if LParts.Mark <> '' then
  begin
    if ADifference >= Length(AHex) div 2 then
    begin
      AddNode(LText, 'mark', 'run-end', 'End');
    end
    else
    begin
      AddNode(LText, 'mark', '', LParts.Mark);
    end;
  end;
  LText.appendChild(document.createTextNode(LParts.AfterMark));
  if LParts.Clipped then
  begin
    LOffset := 0;
    LMore := Action(AHost, 'Read from start · ' + IntToStr(Length(AHex) div 2) +
      ' bytes', @Expand);
    LMore.className := 'muse-btn muse-btn-sm';
  end;
end;

constructor TRunViewer.Create;
var
  LElement: INyxElement;
begin
  inherited Create;
  FContainer := NewNyxContainer;
  LElement := FContainer;
  FRoot := (LElement as INyxElementBrowser).JSElement;
  FRoot.className := 'run-viewer';
  Reset;
  Render;
end;

destructor TRunViewer.Destroy;
begin
  Reset;
  FRoot.textContent := '';
  if FRoot.parentElement <> nil then
  begin
    FRoot.parentElement.removeChild(FRoot);
  end;
  inherited Destroy;
end;

procedure TRunViewer.Mount(const AHost: TJSElement);
begin
  AHost.appendChild(FRoot);
end;

procedure TRunViewer.ClearSource(const ASlot: TRunSlot);
var
  LReader: TJSFileReader;
begin
  LReader := FSources[ASlot].Reader;
  FSources[ASlot] := Default(TRunSource);
  FReports[ASlot] := Default(TRunReport);
  if LReader <> nil then
  begin
    LReader.onload := nil;
    LReader.onerror := nil;
    LReader.abort;
  end;
end;

procedure TRunViewer.Reset;
var
  LSlot: TRunSlot;
begin
  for LSlot := Low(TRunSlot) to High(TRunSlot) do
  begin
    ClearSource(LSlot);
  end;
  FPairs := nil;
  FMatches := nil;
  FSelected := -1;
  FHex := False;
  FExample := False;
  FError := '';
end;

procedure TRunViewer.ClearAll(AEvent: TJSEvent);
begin
  Reset;
  Render;
end;

procedure TRunViewer.Parse(const ASlot: TRunSlot; const AName, AText: String);
var
  LReport: TRunReport;
  LError: String;
begin
  FSources[ASlot].Name := AName;
  if ParseRunReport(AText, ASlot = rsInputs, LReport, LError) then
  begin
    FSources[ASlot].Report := LReport;
  end
  else
  begin
    FSources[ASlot].Error := LError;
  end;
end;

procedure TRunViewer.OpenFile(const ASlot: TRunSlot; const AFile: TJSFile);
var
  LReader: TJSFileReader;

  function Finish(AEvent: TJSEvent): Boolean;
  begin
    Result := True;
    if FSources[ASlot].Reader <> LReader then
    begin
      Exit;
    end;
    FSources[ASlot].Reader := nil;
    if LReader.Error <> nil then
    begin
      FSources[ASlot].Error := 'The browser could not read this file.';
    end
    else
    begin
      Parse(ASlot, AFile.Name, String(LReader.Result));
    end;
    Rebuild;
  end;

begin
  if FExample then
  begin
    Reset;
  end;
  ClearSource(ASlot);
  FSources[ASlot].Name := AFile.Name;
  if AFile.size > MaxRunBytes then
  begin
    FSources[ASlot].Error := 'Choose a report of 16 MiB or less.';
  end
  else
  begin
    LReader := TJSFileReader.new;
    FSources[ASlot].Reader := LReader;
    LReader.onload := @Finish;
    LReader.onerror := @Finish;
    LReader.readAsText(AFile, 'utf-8');
  end;
  Rebuild;
end;

procedure TRunViewer.LoadExample(AEvent: TJSEvent);
var
  LA: String;
  LB: String;
  LInputs: String;
begin
  Reset;
  RunExample(LA, LB, LInputs);
  FExample := True;
  Parse(rsBaseline, 'Example A', LA);
  Parse(rsCandidate, 'Example B', LB);
  Parse(rsInputs, 'Example prompts', LInputs);
  Rebuild;
end;

function SelectedReport(const ASource: TRunSource): TRunReport;
var
  LIndex: Integer;
  LCount: Integer;
  LMode: String;
begin
  if Length(ASource.Report.Modes) <= 1 then
  begin
    Exit(ASource.Report);
  end;
  Result := Default(TRunReport);
  Result.Format := ASource.Report.Format;
  LMode := ASource.Report.Modes[ASource.SelectedMode];
  LCount := 0;
  SetLength(Result.Rows, Length(ASource.Report.Rows));
  for LIndex := 0 to High(ASource.Report.Rows) do
  begin
    if ASource.Report.Rows[LIndex].ModeKey = LMode then
    begin
      Result.Rows[LCount] := ASource.Report.Rows[LIndex];
      Inc(LCount);
    end;
  end;
  SetLength(Result.Rows, LCount);
end;

procedure TRunViewer.Rebuild;
var
  LReady: Boolean;
  LSlot: TRunSlot;
begin
  FError := '';
  FPairs := nil;
  FMatches := nil;
  FSelected := -1;
  LReady := (Length(FSources[rsBaseline].Report.Rows) > 0) and
    (Length(FSources[rsCandidate].Report.Rows) > 0);
  for LSlot := Low(TRunSlot) to High(TRunSlot) do
  begin
    if (FSources[LSlot].Reader <> nil) or (FSources[LSlot].Error <> '') then
    begin
      LReady := False;
    end;
  end;
  if LReady then
  begin
    for LSlot := Low(TRunSlot) to High(TRunSlot) do
    begin
      FReports[LSlot] := SelectedReport(FSources[LSlot]);
    end;
    CompareRuns(FReports[rsBaseline], FReports[rsCandidate], FReports[rsInputs],
      FPairs, FError);
  end;
  Render;
end;

procedure TRunViewer.RenderSource(const AHost: TJSElement; const ASlot: TRunSlot);
var
  LCard: TJSElement;
  LPicker: TJSElement;
  LFile: TJSHTMLInputElement;
  LInfo: String;
  LRemove: TJSHTMLButtonElement;
  LMode: TJSHTMLSelectElement;
  LIndex: Integer;

  procedure ChangeMode(AEvent: TJSEvent);
  begin
    FSources[ASlot].SelectedMode := LMode.selectedIndex;
    Rebuild;
  end;

  procedure Pick(AEvent: TJSEvent);
  begin
    if (LFile.files <> nil) and (LFile.files.length > 0) then
    begin
      OpenFile(ASlot, LFile.files[0]);
    end;
  end;

  procedure Remove(AEvent: TJSEvent);
  begin
    ClearSource(ASlot);
    Rebuild;
  end;

begin
  LCard := AddNode(AHost, 'div', 'run-source');
  LPicker := AddNode(LCard, 'label', 'run-picker');
  AddNode(LPicker, 'span', 'run-caption', SlotNames[ASlot]);
  LFile := TJSHTMLInputElement(AddNode(LPicker, 'input', 'run-file'));
  LFile.setAttribute('type', 'file');
  LFile.setAttribute('accept', '.tsv,.txt,text/tab-separated-values');
  LFile.setAttribute('aria-label', SlotNames[ASlot]);
  LFile.addEventListener('change', @Pick);
  if FSources[ASlot].Name = '' then
  begin
    if ASlot = rsInputs then
    begin
      LInfo := 'Add evaluation prompts';
    end
    else
    begin
      LInfo := 'Choose report';
    end;
    AddNode(LPicker, 'strong', 'run-choose', '+  ' + LInfo);
    Exit;
  end;
  AddNode(LPicker, 'strong', 'run-filename', FSources[ASlot].Name);
  if FSources[ASlot].Reader <> nil then
  begin
    LInfo := 'Reading…';
  end
  else
  begin
    LInfo := IntToStr(Length(FSources[ASlot].Report.Rows)) + ' rows';
  end;
  if FSources[ASlot].Error <> '' then
  begin
    AddNode(LPicker, 'span', 'run-error', FSources[ASlot].Error);
  end
  else
  begin
    AddNode(LPicker, 'span', 'muse-muted', LInfo);
  end;
  LRemove := Action(LCard, '×', @Remove);
  LRemove.className := 'muse-btn muse-btn-sm run-remove';
  LRemove.setAttribute('aria-label', 'Remove ' + SlotNames[ASlot]);
  if Length(FSources[ASlot].Report.Modes) > 1 then
  begin
    LMode := TJSHTMLSelectElement(AddNode(LCard, 'select', 'muse-select run-mode'));
    LMode.setAttribute('aria-label', SlotNames[ASlot] + ' policy and mode');
    for LIndex := 0 to High(FSources[ASlot].Report.Modes) do
    begin
      AddNode(LMode, 'option', '', FSources[ASlot].Report.Modes[LIndex]);
    end;
    LMode.selectedIndex := FSources[ASlot].SelectedMode;
    LMode.addEventListener('change', @ChangeMode);
  end;
end;

procedure TRunViewer.Render;
var
  LBar: TJSElement;
  LHead: TJSElement;
  LFiles: TJSElement;
  LSlot: TRunSlot;
  LBtn: TJSHTMLButtonElement;
  LEmpty: Boolean;
begin
  FRoot.textContent := '';
  FList := nil;
  FDetail := nil;
  FSearch := nil;
  FFilter := nil;
  LBar := AddNode(FRoot, 'div', 'run-bar');
  LHead := AddNode(LBar, 'div', '');
  AddNode(LHead, 'h2', '', 'Compare runs');
  AddNode(LHead, 'p', 'muse-muted', 'Files stay in this tab. Leaving this view clears them.');
  LEmpty := True;
  for LSlot := Low(TRunSlot) to High(TRunSlot) do
  begin
    if FSources[LSlot].Name <> '' then
    begin
      LEmpty := False;
    end;
  end;
  if LEmpty then
  begin
    LBtn := Action(LBar, 'Try an example', @LoadExample);
    LBtn.className := 'muse-btn muse-btn-primary';
  end
  else
  begin
    Action(LBar, 'Clear files', @ClearAll);
  end;
  if FExample then
  begin
    AddNode(FRoot, 'div', 'run-notice',
      'Synthetic example · Choosing a local file will replace this example.');
  end;
  LFiles := AddNode(FRoot, 'div', 'run-files');
  for LSlot := Low(TRunSlot) to High(TRunSlot) do
  begin
    RenderSource(LFiles, LSlot);
  end;
  if FError <> '' then
  begin
    AddNode(FRoot, 'p', 'run-error', FError).setAttribute('role', 'alert');
  end
  else if Length(FPairs) > 0 then
  begin
    RenderSummary;
  end
  else
  begin
    AddNode(FRoot, 'p', 'muse-muted',
      'Choose two Neon evaluation reports or two stoptrial TSVs. ' +
      'For Neon, add the matching input TSV to verify endings and see prompts. ' +
      'Up to 16 MiB and 20,000 rows per file.');
  end;
end;

procedure TRunViewer.RenderSummary;
var
  LNumbers: TJSElement;
  LPane: TJSElement;
  LSidebar: TJSElement;
  LFilters: TJSElement;
  LCounts: array[TRunResult] of Integer;
  LMatched: Integer;
  LKnown: Integer;
  LCorrectA: Integer;
  LCorrectB: Integer;
  LIndex: Integer;
  LOutcome: TRunResult;

  procedure Counter(const ALabel, ACount, AStyle: String);
  var
    LBox: TJSElement;
  begin
    LBox := AddNode(LNumbers, 'div', 'run-count ' + AStyle);
    AddNode(LBox, 'span', 'run-caption', ALabel);
    AddNode(LBox, 'strong', '', ACount);
  end;

begin
  for LOutcome := Low(TRunResult) to High(TRunResult) do
  begin
    LCounts[LOutcome] := 0;
  end;
  LMatched := 0;
  LKnown := 0;
  LCorrectA := 0;
  LCorrectB := 0;
  for LIndex := 0 to High(FPairs) do
  begin
    LOutcome := FPairs[LIndex].Outcome;
    Inc(LCounts[LOutcome]);
    if LOutcome <= rrSame then
    begin
      Inc(LMatched);
      if FPairs[LIndex].IsEnd then
      begin
        Inc(LKnown);
        if FReports[rsBaseline].Rows[FPairs[LIndex].LeftIndex].Exact then
        begin
          Inc(LCorrectA);
        end;
        if FReports[rsCandidate].Rows[FPairs[LIndex].RightIndex].Exact then
        begin
          Inc(LCorrectB);
        end;
      end;
    end;
  end;
  LNumbers := AddNode(FRoot, 'div', 'run-counts');
  Counter('Matched cases', IntToStr(LMatched), '');
  if LKnown > 0 then
  begin
    Counter('Exact of ' + IntToStr(LKnown),
      IntToStr(LCorrectA) + ' → ' + IntToStr(LCorrectB), '');
    Counter('Wins', IntToStr(LCounts[rrWin]), 'run-win');
    Counter('Regressions', IntToStr(LCounts[rrLoss]), 'run-loss');
  end;
  Counter('Other changes', IntToStr(LCounts[rrChanged]), '');
  Counter('Unpaired', IntToStr(Length(FPairs) - LMatched), '');
  if LKnown = 0 then
  begin
    AddNode(FRoot, 'p', 'run-notice',
      'No matched case has a confirmed ending. Only differences are shown. ' +
      'For Neon, add the matching input TSV to check for clipped references.');
  end
  else
  begin
    AddNode(FRoot, 'p', 'muse-muted',
      'Wins gain an exact completion. Regressions lose one. ' +
      'Cases without a confirmed ending are excluded from both counts.');
  end;
  LPane := AddNode(FRoot, 'div', 'run-panel');
  LSidebar := AddNode(LPane, 'div', 'run-side');
  LFilters := AddNode(LSidebar, 'div', 'run-filters');
  FSearch := TJSHTMLInputElement(AddNode(LFilters, 'input', 'muse-input'));
  FSearch.setAttribute('type', 'search');
  FSearch.setAttribute('autocomplete', 'off');
  FSearch.setAttribute('placeholder', 'Find case or domain');
  FSearch.setAttribute('aria-label', 'Find case or domain');
  FSearch.addEventListener('input', @FilterCases);
  FFilter := TJSHTMLSelectElement(AddNode(LFilters, 'select', 'muse-select'));
  FFilter.setAttribute('aria-label', 'Filter outcomes');
  AddNode(FFilter, 'option', '', 'All outcomes');
  for LOutcome := Low(TRunResult) to High(TRunResult) do
  begin
    AddNode(FFilter, 'option', '', OutcomeNames[LOutcome] +
      ' (' + IntToStr(LCounts[LOutcome]) + ')');
  end;
  FFilter.addEventListener('change', @FilterCases);
  FList := AddNode(LSidebar, 'div', 'run-list');
  FDetail := AddNode(LPane, 'div', 'run-detail');
  FDetail.setAttribute('aria-live', 'polite');
  FilterCases(nil);
end;

function CaseRow(const ABase, ATest: TRunReport; const APair: TRunPair): TRunRow;
begin
  if APair.LeftIndex >= 0 then
  begin
    Result := ABase.Rows[APair.LeftIndex];
  end
  else
  begin
    Result := ATest.Rows[APair.RightIndex];
  end;
end;

procedure TRunViewer.FilterCases(AEvent: TJSEvent);
var
  LIndex: Integer;
  LCount: Integer;
  LRow: TRunRow;
  LQuery: String;
begin
  LQuery := LowerCase(Trim(FSearch.value));
  SetLength(FMatches, Length(FPairs));
  LCount := 0;
  for LIndex := 0 to High(FPairs) do
  begin
    if (FFilter.selectedIndex > 0) and
      (FFilter.selectedIndex <> Ord(FPairs[LIndex].Outcome) + 1) then
    begin
      Continue;
    end;
    if LQuery <> '' then
    begin
      LRow := CaseRow(FReports[rsBaseline], FReports[rsCandidate],
        FPairs[LIndex]);
      if Pos(LQuery, LowerCase(LRow.Id + ' ' + LRow.Domain + ' ' + LRow.GroupId)) = 0 then
      begin
        Continue;
      end;
    end;
    FMatches[LCount] := LIndex;
    Inc(LCount);
  end;
  SetLength(FMatches, LCount);
  FPage := 0;
  FSelected := -1;
  RenderList;
end;

procedure TRunViewer.RenderCase(const AIndex: Integer);
var
  LButton: TJSHTMLButtonElement;
  LRow: TRunRow;
  LOutcome: TRunResult;

  procedure SelectRow(AEvent: TJSEvent);
  var
    LPrevious: TJSElement;
  begin
    LPrevious := FList.querySelector('[aria-pressed="true"]');
    if LPrevious <> nil then
    begin
      LPrevious.setAttribute('aria-pressed', 'false');
    end;
    FSelected := AIndex;
    LButton.setAttribute('aria-pressed', 'true');
    RenderDetail;
  end;

begin
  LRow := CaseRow(FReports[rsBaseline], FReports[rsCandidate], FPairs[AIndex]);
  LOutcome := FPairs[AIndex].Outcome;
  LButton := Action(FList, '', @SelectRow);
  LButton.className := 'run-row';
  LButton.setAttribute('aria-pressed', LowerCase(BoolToStr(FSelected = AIndex, True)));
  AddNode(LButton, 'span', 'run-case-id', LRow.Id);
  AddNode(LButton, 'span', 'run-tag run-' + OutcomeClasses[LOutcome], OutcomeNames[LOutcome]);
end;

procedure TRunViewer.RenderList;
var
  LNav: TJSElement;
  LIndex: Integer;
  LStart: Integer;
  LFinish: Integer;

  procedure Previous(AEvent: TJSEvent);
  begin
    Dec(FPage);
    FSelected := -1;
    RenderList;
  end;

  procedure Next(AEvent: TJSEvent);
  begin
    Inc(FPage);
    FSelected := -1;
    RenderList;
  end;

begin
  FList.textContent := '';
  if Length(FMatches) = 0 then
  begin
    AddNode(FList, 'p', 'muse-muted', 'No matching cases.');
    FDetail.textContent := '';
    Exit;
  end;
  LStart := FPage * PageSize;
  LFinish := LStart + PageSize;
  if LFinish > Length(FMatches) then
  begin
    LFinish := Length(FMatches);
  end;
  if FSelected < 0 then
  begin
    FSelected := FMatches[LStart];
  end;
  for LIndex := LStart to LFinish - 1 do
  begin
    RenderCase(FMatches[LIndex]);
  end;
  LNav := AddNode(FList, 'div', 'run-pages');
  Action(LNav, 'Prev', @Previous).disabled := LStart = 0;
  AddNode(LNav, 'span', 'muse-muted', IntToStr(LStart + 1) + '–' +
    IntToStr(LFinish) + ' of ' + IntToStr(Length(FMatches)));
  Action(LNav, 'Next', @Next).disabled := LFinish = Length(FMatches);
  RenderDetail;
end;

procedure TRunViewer.RenderReply(const AHost: TJSElement; const ASlot: TRunSlot;
  const AIndex, ADifference: Integer);
var
  LCard: TJSElement;
  LRow: TRunRow;
  LValues: TJSElement;
  LTrial: Boolean;

  procedure Metric(const ALabel, AValue: String);
  begin
    if AValue <> '' then
    begin
      AddNode(LValues, 'dt', '', ALabel);
      AddNode(LValues, 'dd', '', AValue);
    end;
  end;

begin
  LCard := AddNode(AHost, 'section', 'run-output');
  AddNode(LCard, 'h4', 'run-caption', SlotNames[ASlot]);
  if AIndex < 0 then
  begin
    AddNode(LCard, 'p', 'muse-muted', 'No unique row');
    Exit;
  end;
  LRow := FReports[ASlot].Rows[AIndex];
  LTrial := FReports[ASlot].Format = rfStopTrial;
  ShowBytes(LCard, LRow.OutputHex, ADifference, FHex);
  if (FPairs[FSelected].Outcome >= rrOnlyA) and (LRow.MatchBytes >= 0) then
  begin
    AddNode(LCard, 'span', 'run-caption', 'Reported reference');
    ShowBytes(LCard, LRow.ExpectedHex, -1, FHex);
  end;
  LValues := AddNode(LCard, 'dl', 'run-values');
  Metric('Reason', LRow.Reason);
  Metric('Budget', LRow.Budget);
  Metric('Output bytes', IntToStr(Length(LRow.OutputHex) div 2));
  if LRow.MatchBytes >= 0 then
  begin
    Metric('Matching bytes', IntToStr(LRow.MatchBytes));
  end;
  if LRow.Early <> '' then
  begin
    if LRow.Early = '1' then
    begin
      Metric('Early stop', 'Yes');
    end
    else
    begin
      Metric('Early stop', 'No');
    end;
  end;
  if FPairs[FSelected].IsEnd then
  begin
    Metric('Extra bytes', LRow.Overrun);
  end;
  if LTrial then
  begin
    Metric('Policy', LRow.Domain);
    Metric('Cloud mode', LRow.Kind);
    Metric('Stop cause', LRow.Cause);
    Metric('Lookup limited', LRow.LookupLimited);
    Metric('Cloud limited', LRow.CloudLimited);
    Metric('Model islands', LRow.Islands);
    Metric('Model clouds', LRow.Clouds);
    Metric('Island bytes', LRow.ColdBytes);
    Metric('Cloud bytes', LRow.WarmBytes);
  end
  else
  begin
    Metric('Divergence cause', LRow.Cause);
    Metric('Active islands', LRow.Islands);
    Metric('Active clouds', LRow.Clouds);
    Metric('Active votes', LRow.Votes);
    Metric('Abstentions', LRow.Abstained);
    Metric('Cold bytes', LRow.ColdBytes);
    Metric('Warm bytes', LRow.WarmBytes);
  end;
  Metric('Latency', LRow.Latency);
end;

procedure TRunViewer.RenderDetail;
var
  LHeader: TJSElement;
  LToggle: TJSHTMLButtonElement;
  LHistory: TJSElement;
  LCards: TJSElement;
  LPair: TRunPair;
  LRow: TRunRow;
  LInput: TRunRow;
  LDifference: Integer;
  LOffset: Integer;
  LStart: Integer;
  LFrames: Integer;
  LTitle: String;

  procedure Toggle(AEvent: TJSEvent);
  begin
    FHex := not FHex;
    RenderDetail;
    TJSHTMLElement(FDetail.querySelector('button')).focus;
  end;

begin
  FDetail.textContent := '';
  LPair := FPairs[FSelected];
  LRow := CaseRow(FReports[rsBaseline], FReports[rsCandidate], LPair);
  LHeader := AddNode(FDetail, 'div', 'run-bar');
  AddNode(LHeader, 'h3', '', LRow.Id);
  LToggle := Action(LHeader, 'Hex', @Toggle);
  LToggle.setAttribute('aria-pressed', LowerCase(BoolToStr(FHex, True)));
  LToggle.className := 'muse-btn muse-btn-sm';
  if FHex then
  begin
    LToggle.classList.add('muse-btn-primary');
  end;
  if FReports[rsBaseline].Format = rfNeon then
  begin
    AddNode(FDetail, 'div', 'muse-muted', LRow.Domain + ' · ' + LRow.Kind +
      ' · ' + LRow.GroupId);
  end;
  LDifference := -1;
  if LPair.Issue <> '' then
  begin
    AddNode(FDetail, 'p', 'run-notice', LPair.Issue);
  end;
  if LPair.Outcome <= rrSame then
  begin
    LInput := LRow;
    if LPair.InputIndex >= 0 then
    begin
      LInput := FReports[rsInputs].Rows[LPair.InputIndex];
    end;
    if LInput.HistoryHex <> '' then
    begin
      LHistory := AddNode(FDetail, 'details', 'run-history');
      AddNode(LHistory, 'summary', '', 'Previous frames');
      LFrames := 0;
      LStart := 1;
      for LOffset := 1 to Length(LInput.HistoryHex) + 1 do
      begin
        if (LOffset > Length(LInput.HistoryHex)) or
          (LInput.HistoryHex[LOffset] = '|') then
        begin
          Inc(LFrames);
          if LFrames > 32 then
          begin
            AddNode(LHistory, 'p', 'muse-muted', 'Showing the first 32 frames.');
            Break;
          end;
          ShowBytes(LHistory, Copy(LInput.HistoryHex, LStart, LOffset - LStart), -1, FHex);
          LStart := LOffset + 1;
        end;
      end;
    end;
    if LInput.HasPrompt then
    begin
      AddNode(FDetail, 'div', 'run-caption', 'Prompt');
      ShowBytes(FDetail, LInput.PromptHex, -1, FHex);
    end
    else
    begin
      AddNode(FDetail, 'p', 'muse-muted', 'Add the matching input TSV to show the prompt.');
    end;
    if LPair.IsEnd then
    begin
      LTitle := 'Expected reply';
    end
    else
    begin
      LTitle := 'Reference prefix · ending unknown';
    end;
    if LRow.MatchBytes >= 0 then
    begin
      AddNode(FDetail, 'div', 'run-caption', LTitle);
      ShowBytes(FDetail, LRow.ExpectedHex, -1, FHex);
    end
    else
    begin
      AddNode(FDetail, 'p', 'muse-muted', 'No reference supplied.');
    end;
    LDifference := FirstRunDifference(LRow.OutputHex,
      FReports[rsCandidate].Rows[LPair.RightIndex].OutputHex);
    if LDifference < 0 then
    begin
      LTitle := 'Identical output bytes';
    end
    else
    begin
      LTitle := 'First difference at byte offset ' + IntToStr(LDifference) + ' (zero-based)';
    end;
    AddNode(FDetail, 'p', 'run-note', LTitle);
  end;
  LCards := AddNode(FDetail, 'div', 'run-outputs');
  RenderReply(LCards, rsBaseline, LPair.LeftIndex, LDifference);
  RenderReply(LCards, rsCandidate, LPair.RightIndex, LDifference);
end;

end.
