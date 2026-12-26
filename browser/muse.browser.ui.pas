(*
Copyright (c) 2026 mr-highball
SPDX-License-Identifier: LicenseRef-Muse-NC-1.0
Muse - noncommercial research and use with attribution.
Commercial use requires written permission. See LICENSE and NOTICE.md.
*)
unit muse.browser.ui;

{$mode delphi}
{$H+}
{$modeswitch externalclass}

interface

uses
  Math,
  SysUtils,
  JS,
  Web,
  nyx.types,
  nyx.settings.browser,
  nyx.element.browser,
  nyx.element.button,
  nyx.element.checkbox,
  nyx.element.input,
  nyx.element.inputmulti,
  nyx.element.statictext,
  muse.browser.compare,
  muse.browser.state,
  muse.browser.api;

type
  TMuseBrowserUi = class
  private
    FApi: TMuseBrowserApi;
    FState: TMuseBrowserState;
    FNyxUi: INyxUI;
    FRootEl: TJSElement;

    { Auth view (Nyx controls) }
    FAuthShell: INyxContainer;
    FAuthCard: INyxContainer;
    FAuthTitle: INyxElementStaticText;
    FAuthSubtitle: INyxElementStaticText;
    FBtnModeSignIn: INyxElementButton;
    FBtnModeBootstrap: INyxElementButton;
    FAuthUserInput: INyxElementInput;
    FAuthPassInput: INyxElementInput;
    FAuthSubmitBtn: INyxElementButton;
    FAuthBanner: INyxElementStaticText;
    FAuthBootstrapMode: Boolean;
    FAuthPending: Boolean;

    { Main authenticated workspace shell }
    FAppShell: INyxContainer;
    FHeader: INyxContainer;
    FHeaderRight: INyxContainer;
    FUserPill: INyxElementStaticText;
    FModelSelect: TJSHTMLSelectElement;
    FRevisionSelect: TJSHTMLSelectElement;
    FBtnNewChat: INyxElementButton;
    FBtnHistory: INyxElementButton;
    FBtnAdmin: INyxElementButton;
    FBtnSignOut: INyxElementButton;
    FAdminButtonMounted: Boolean;

    { Simple Chat Home view }
    FChatView: INyxContainer;
    FBranchStripText: INyxElementStaticText;
    FBtnLoadMoreTurns: INyxElementButton;
    FTranscriptScroll: INyxContainer;
    FTranscriptInner: INyxContainer;
    FRetryBar: INyxContainer;
    FRetryTitle: INyxElementStaticText;
    FRetryDetail: INyxElementStaticText;
    FBtnRetry: INyxElementButton;
    FBtnDismissRetry: INyxElementButton;
    FPendingBar: INyxElementStaticText;
    FComposerInput: INyxElementInputMulti;
    FBtnSend: INyxElementButton;
    FChkRawHex: INyxElementCheckbox;
    FBtnToggleAdv: INyxElementButton;
    FAdvPanel: INyxContainer;
    FOptAdaptive: INyxElementCheckbox;
    FManualWorkPanel: INyxContainer;
    FOptSeed: INyxElementInput;
    FOptMaxRounds: INyxElementInput;
    FOptMaxBytes: INyxElementInput;
    FOptMaxBacktracks: INyxElementInput;
    FOptCloudEnabled: INyxElementCheckbox;
    FOptCloudMaxStates: INyxElementInput;
    FOptCloudScoring: INyxElementCheckbox;
    FOptCloudCollapse: INyxElementCheckbox;
    FOptCloudSpatial: INyxElementCheckbox;

    { On-demand M15 Session History drawer }
    FHistoryBackdrop: INyxContainer;
    FHistorySearchInput: INyxElementInput;
    FHistorySearchBtn: INyxElementButton;
    FHistoryArchivedChk: INyxElementCheckbox;
    FHistoryRefreshBtn: INyxElementButton;
    FHistoryCloseBtn: INyxElementButton;
    FHistoryStatusText: INyxElementStaticText;
    FHistoryListHost: TJSElement;
    FCheckpointFileInput: TJSHTMLInputElement;
    FCheckpointImportBtn: INyxElementButton;

    { M16 Model Switch / Fork Modal }
    FSwitchBackdrop: INyxContainer;
    FSwitchSummary: INyxElementStaticText;
    FSwitchTitleInput: INyxElementInput;
    FSwitchErrorText: INyxElementStaticText;
    FSwitchFreshBtn: INyxElementButton;
    FSwitchForkBtn: INyxElementButton;
    FSwitchCancelBtn: INyxElementButton;
    FSwitchTargetModel: String;
    FSwitchTargetRev: String;
    FSwitchParentTurnId: String;

    { M15 Explicit Delete Confirmation Modal }
    FDeleteBackdrop: INyxContainer;
    FDeleteSummary: INyxElementStaticText;
    FDeleteConfirmBtn: INyxElementButton;
    FDeleteCancelBtn: INyxElementButton;
    FDeleteTargetBranchId: String;

    { M15 Rename Modal }
    FRenameBackdrop: INyxContainer;
    FRenameInput: INyxElementInput;
    FRenameSaveBtn: INyxElementButton;
    FRenameCancelBtn: INyxElementButton;
    FRenameTargetBranchId: String;

    { Admin-only workspace (mounted ONLY when Account.Role = 'admin') }
    FAdminView: INyxContainer;
    FAdminWorkspaceMounted: Boolean;
    FAdminBanner: INyxElementStaticText;
    FAdminContentHost: TJSElement;
    FRunViewer: TRunViewer;
    FJobPollTimerId: NativeInt;
    FAutoPollJobs: Boolean;
    FSelectedJobId: String;
    FLastUploadStatus: String;
    FLastJobRequestId: String;
    FReleaseReasonInput: String;
    FJobModelInput: TJSHTMLSelectElement;
    FJobSelectionInput: TJSHTMLInputElement;
    FJobBaseInput: TJSHTMLInputElement;
    FJobTargetInput: TJSHTMLInputElement;
    FJobModeInput: TJSHTMLSelectElement;
    FJobRequestInput: TJSHTMLInputElement;
    FJobCloudInput: TJSHTMLInputElement;
    FJobDraftModel: String;
    FJobDraftSelection: String;
    FJobDraftBase: String;
    FJobDraftTarget: String;
    FJobDraftMode: String;
    FJobDraftClouds: Boolean;
    FThemisHasJob: Boolean;
    FThemisJob: TBrowserThemisJob;
    FThemisHasProfile: Boolean;
    FThemisProfile: TBrowserThemisProfile;
    FThemisCollectionId: String;
    FThemisContributionId: String;
    FThemisProfileId: String;
    FThemisJobId: String;
    FThemisPretrainBytes: String;
    FThemisPairs: String;
    FThemisLearnBytes: String;
    FThemisBits: String;
    FThemisExamples: Boolean;
    FChatNoticeActive: Boolean;
    FChatNoticeTitle: String;
    FChatNoticeDetail: String;

    { DOM helpers }
    function NyxEl(const AElement: INyxElement): TJSElement;
    procedure SetHidden(const AEl: TJSElement; const AHidden: Boolean);
    procedure ClearDomChildren(const AEl: TJSElement);
    function CreateTag(const ATag, AClassName: String): TJSElement;
    function CreateTextTag(const ATag, AClassName, AText: String): TJSElement;
    function CreateDomButton(const ALabel, AClassName: String): TJSHTMLButtonElement;
    function CreateSelect(const AClassName: String): TJSHTMLSelectElement;
    procedure PopulateSelect(const ASelect: TJSHTMLSelectElement;
      const AItems: TStringListArray; const ASelected: String);
    function ReadOptionsFromInputs: TBrowserGenOptions;
    procedure ResetGenerationOptions;
    procedure SetAuthPending(const APending: Boolean);
    procedure TriggerBinaryDownload(const AFileName: String;
      const ABytes: TByteArray);

    { Build static shells }
    procedure BuildAuthView;
    procedure BuildMainShell;
    procedure BuildHistoryDrawer;
    procedure BuildModals;
    procedure MountAdminControlsIfAdmin;
    procedure UnmountAdminControls;

    { Render / refresh UI from state }
    procedure RenderAll;
    procedure RenderAuthState;
    procedure RenderHeaderPickers;
    procedure RenderBranchStrip;
    procedure RenderTranscript;
    procedure RenderRetryAndPending;
    procedure RenderHistoryList;
    procedure RenderAdminWorkspace;
    procedure RenderAdminAccountsTab(const AHost: TJSElement);
    procedure RenderAdminCollectionsTab(const AHost: TJSElement);
    procedure RenderAdminJobsTab(const AHost: TJSElement);
    procedure RenderAdminThemisTab(const AHost: TJSElement);
    procedure RenderAdminReleasesTab(const AHost: TJSElement);
    procedure SetAuthNotice(const AMessage: String; const AIsError: Boolean);
    procedure SetAdminNotice(const AMessage: String; const AIsError: Boolean);
    procedure SetHistoryNotice(const AMessage: String; const AIsError: Boolean);
    procedure ShowChatNotice(const ATitle, ADetail: String);
    procedure ClearChatNotice;
    procedure StopJobPolling;
    procedure CaptureAdminJobDraft;

    { Auth handlers }
    procedure OnModeSignInClick(const AElement: INyxElement;
      const AEvent: TElementEvent);
    procedure OnModeBootstrapClick(const AElement: INyxElement;
      const AEvent: TElementEvent);
    procedure OnAuthSubmitClick(const AElement: INyxElement;
      const AEvent: TElementEvent);
    procedure OnAuthKeyDown(AEvent: TJSEvent);
    procedure OnHealthDone(const AOk: Boolean; const AProtocol: Integer;
      const AError: String);
    procedure OnBootstrapDone(const AOk: Boolean;
      const AStatus, AError: String; const AAccount: TBrowserAccount);
    procedure OnSignInDone(const AOk: Boolean;
      const AStatus, AError, AToken: String; const AAccount: TBrowserAccount);
    procedure OnSignOutClick(const AElement: INyxElement;
      const AEvent: TElementEvent);
    procedure OnSignOutDone(const AOk: Boolean; const AStatus, AError: String);

    { Model & Chat handlers }
    procedure RefreshModelsAndBranches;
    procedure OnModelsDone(const AOk: Boolean; const AStatus, AError: String;
      const AModels: TBrowserModels);
    procedure OnBranchesDone(const AOk: Boolean; const AStatus, AError: String;
      const ABranches: TBrowserBranches);
    procedure OnModelSelectChange(AEvent: TJSEvent);
    procedure OnRevisionSelectChange(AEvent: TJSEvent);
    procedure OnNewChatClick(const AElement: INyxElement;
      const AEvent: TElementEvent);
    procedure OnCreateBranchDone(const AOk: Boolean;
      const AStatus, AError: String; const ABranch: TBrowserBranchInfo);
    procedure OnSendClick(const AElement: INyxElement;
      const AEvent: TElementEvent);
    procedure OnComposerKeyDown(AEvent: TJSEvent);
    procedure ExecuteGenerateRequest(const ARequest: TBrowserGenerateRequest);
    procedure OnRetryClick(const AElement: INyxElement;
      const AEvent: TElementEvent);
    procedure OnDismissRetryClick(const AElement: INyxElement;
      const AEvent: TElementEvent);
    procedure OnToggleAdvClick(const AElement: INyxElement;
      const AEvent: TElementEvent);
    procedure OnAdaptiveWorkClick(const AElement: INyxElement;
      const AEvent: TElementEvent);
    procedure OnLoadMoreTurnsClick(const AElement: INyxElement;
      const AEvent: TElementEvent);
    procedure LoadBranchTranscript(const ABranch: TBrowserBranchInfo;
      const ALoadOlder: Boolean = False);

    { History & Checkpoint handlers }
    procedure OnHistoryOpenClick(const AElement: INyxElement;
      const AEvent: TElementEvent);
    procedure OnHistoryCloseClick(const AElement: INyxElement;
      const AEvent: TElementEvent);
    procedure OnHistorySearchClick(const AElement: INyxElement;
      const AEvent: TElementEvent);
    procedure OnHistoryRefreshClick(const AElement: INyxElement;
      const AEvent: TElementEvent);
    procedure OnCheckpointImportClick(const AElement: INyxElement;
      const AEvent: TElementEvent);
    procedure OnCheckpointImportDone(const AOk: Boolean;
      const AStatus, AError: String; const ATurn: TBrowserTurn);
    procedure ExportTurnCheckpoint(const ATurnId: String);
    procedure OnCheckpointExportDone(const AOk: Boolean;
      const AStatus, AError, AReference: String; const AVersion: Integer;
      const ABytes: TByteArray);
    procedure OpenDeleteModal(const ABranch: TBrowserBranchInfo);
    procedure OnDeleteConfirmClick(const AElement: INyxElement;
      const AEvent: TElementEvent);
    procedure OnDeleteCancelClick(const AElement: INyxElement;
      const AEvent: TElementEvent);
    procedure OnDeleteBranchDone(const AOk: Boolean;
      const AStatus, AError: String);
    procedure OpenRenameModal(const ABranch: TBrowserBranchInfo);
    procedure OnRenameSaveClick(const AElement: INyxElement;
      const AEvent: TElementEvent);
    procedure OnRenameCancelClick(const AElement: INyxElement;
      const AEvent: TElementEvent);
    procedure OnRenameBranchDone(const AOk: Boolean;
      const AStatus, AError: String; const ABranch: TBrowserBranchInfo);
    procedure ToggleArchiveBranch(const ABranch: TBrowserBranchInfo);
    procedure OnArchiveBranchDone(const AOk: Boolean;
      const AStatus, AError: String; const ABranch: TBrowserBranchInfo);

    { M16 Model Switch Modal handlers }
    procedure OpenSwitchModal(const ATargetModel, ATargetRev,
      AParentTurnId: String);
    procedure CloseSwitchModal(const ARevertPicker: Boolean);
    procedure OnSwitchFreshClick(const AElement: INyxElement;
      const AEvent: TElementEvent);
    procedure OnSwitchForkClick(const AElement: INyxElement;
      const AEvent: TElementEvent);
    procedure OnSwitchCancelClick(const AElement: INyxElement;
      const AEvent: TElementEvent);
    procedure OnForkBranchDone(const AOk: Boolean;
      const AStatus, AError: String; const ABranch: TBrowserBranchInfo;
      const AHasResponse: Boolean; const AResponse: TBrowserGenerateResponse);

    { Admin workspace handlers }
    procedure OnAdminToggleClick(const AElement: INyxElement;
      const AEvent: TElementEvent);
    procedure SelectAdminTab(const ATab: String);
    procedure RefreshAdminAccounts;
    procedure OnAdminAccountsDone(const AOk: Boolean;
      const AStatus, AError: String; const AAccounts: TBrowserAccounts);
    procedure RefreshAdminCollections;
    procedure OnAdminCollectionsDone(const AOk: Boolean;
      const AStatus, AError: String; const ACollections: TBrowserCollections);
    procedure StartChunkedFileUpload(const ACollectionId, AContribId: String;
      const AChunkSize: Integer; const AReservedForEval: Boolean;
      const AFile: TJSFile);
    procedure RefreshAdminJobs;
    procedure OnAdminJobsDone(const AOk: Boolean;
      const AStatus, AError: String; const AJobs: TBrowserLearningJobs);
    procedure PollJobsTick;
    procedure RefreshAdminReleases;
    procedure OnAdminRevisionsDone(const AOk: Boolean;
      const AStatus, AError, ADefaultRevision: String;
      const ARevisions: TBrowserRevisions);
    procedure OnAdminAuditDone(const AOk: Boolean;
      const AStatus, AError: String;
      const AEntries: TBrowserReleaseAuditEntries);
  public
    constructor Create(const AState: TMuseBrowserState;
      const AApi: TMuseBrowserApi);
    destructor Destroy; override;
    procedure Mount(const ARoot: TJSElement);
  end;

implementation

const
  CDefaultPageLimit = 50;
  CDefaultChunkBytes = 65536;

type
  TJsBlobFile = class external name 'Blob' (TJSObject)
  private
    FSize: NativeInt; external name 'size';
  public
    property Size: NativeInt read FSize;
    function Slice(const AStart, AEnd: NativeInt): TJsBlobFile;
      external name 'slice';
    function ArrayBufferPromise: TJSPromise; external name 'arrayBuffer';
  end;

function MakeFileBlob(const ABytes: TByteArray): TJSBlob;
var
  LParts: TJSArray;
  LView: TJSUint8Array;
begin
  LView := BytesToUint8Array(ABytes);
  LParts := TJSArray.new;
  LParts.push(LView);
  Result := TJSBlob.new(LParts);
end;

{ TMuseBrowserUi }

constructor TMuseBrowserUi.Create(const AState: TMuseBrowserState;
  const AApi: TMuseBrowserApi);
begin
  inherited Create;
  FState := AState;
  FApi := AApi;
  FAuthBootstrapMode := False;
  FAdminButtonMounted := False;
  FAdminWorkspaceMounted := False;
  FJobPollTimerId := 0;
  FAutoPollJobs := False;
  FSelectedJobId := '';
  FLastUploadStatus := '';
  FLastJobRequestId := '';
  FReleaseReasonInput := 'admin release update';
  FJobDraftMode := 'rebuild';
  FJobDraftClouds := True;
  FThemisHasJob := False;
  FThemisJob := Default(TBrowserThemisJob);
  FThemisHasProfile := False;
  FThemisProfile := Default(TBrowserThemisProfile);
  FThemisCollectionId := '';
  FThemisContributionId := '';
  FThemisProfileId := '';
  FThemisJobId := '';
  FThemisPretrainBytes := '2000000';
  FThemisPairs := '2048';
  FThemisLearnBytes := '90000000';
  FThemisBits := '20';
  FThemisExamples := False;
  FChatNoticeActive := False;
  FChatNoticeTitle := '';
  FChatNoticeDetail := '';
end;

destructor TMuseBrowserUi.Destroy;
begin
  StopJobPolling;
  FreeAndNil(FRunViewer);
  FThemisHasJob := False;
  FThemisJob := Default(TBrowserThemisJob);
  FThemisHasProfile := False;
  FThemisProfile := Default(TBrowserThemisProfile);
  FThemisCollectionId := '';
  FThemisContributionId := '';
  FThemisProfileId := '';
  FThemisJobId := '';
  FThemisPretrainBytes := '2000000';
  FThemisPairs := '2048';
  FThemisLearnBytes := '90000000';
  FThemisBits := '20';
  FThemisExamples := False;
  inherited Destroy;
end;

function TMuseBrowserUi.NyxEl(const AElement: INyxElement): TJSElement;
begin
  Result := (AElement as INyxElementBrowser).JSElement;
end;

procedure TMuseBrowserUi.SetHidden(const AEl: TJSElement;
  const AHidden: Boolean);
begin
  if AEl = nil then
  begin
    Exit;
  end;
  if AHidden then
  begin
    AEl.classList.add('muse-hidden');
  end
  else
  begin
    AEl.classList.remove('muse-hidden');
  end;
end;

procedure TMuseBrowserUi.ClearDomChildren(const AEl: TJSElement);
begin
  if AEl = nil then
  begin
    Exit;
  end;
  while AEl.firstChild <> nil do
  begin
    AEl.removeChild(AEl.firstChild);
  end;
end;

function TMuseBrowserUi.CreateTag(const ATag, AClassName: String): TJSElement;
begin
  Result := document.createElement(ATag);
  if AClassName <> '' then
  begin
    Result.className := AClassName;
  end;
end;

function TMuseBrowserUi.CreateTextTag(const ATag, AClassName,
  AText: String): TJSElement;
begin
  Result := CreateTag(ATag, AClassName);
  Result.textContent := AText;
end;

function TMuseBrowserUi.CreateDomButton(const ALabel,
  AClassName: String): TJSHTMLButtonElement;
begin
  Result := TJSHTMLButtonElement(document.createElement('button'));
  Result.setAttribute('type', 'button');
  Result.className := AClassName;
  Result.textContent := ALabel;
end;

function TMuseBrowserUi.CreateSelect(
  const AClassName: String): TJSHTMLSelectElement;
begin
  Result := TJSHTMLSelectElement(document.createElement('select'));
  Result.className := AClassName;
end;

procedure TMuseBrowserUi.PopulateSelect(const ASelect: TJSHTMLSelectElement;
  const AItems: TStringListArray; const ASelected: String);
var
  I: Integer;
  LOpt: TJSHTMLOptionElement;
begin
  ClearDomChildren(ASelect);
  if Length(AItems) = 0 then
  begin
    LOpt := TJSHTMLOptionElement(document.createElement('option'));
    LOpt.value := '';
    LOpt.textContent := '(none)';
    ASelect.appendChild(LOpt);
    Exit;
  end;
  for I := 0 to Length(AItems) - 1 do
  begin
    LOpt := TJSHTMLOptionElement(document.createElement('option'));
    LOpt.value := AItems[I];
    LOpt.textContent := AItems[I];
    if AItems[I] = ASelected then
    begin
      LOpt.selected := True;
    end;
    ASelect.appendChild(LOpt);
  end;
end;

procedure TMuseBrowserUi.SetAuthPending(const APending: Boolean);
begin
  FAuthPending := APending;
  FAuthSubmitBtn.UpdateEnabled(not APending);
  FBtnModeSignIn.UpdateEnabled(not APending);
  FBtnModeBootstrap.UpdateEnabled(not APending);
end;

procedure TMuseBrowserUi.ResetGenerationOptions;
var
  LDefaults: TBrowserGenOptions;
begin
  LDefaults := DefaultBrowserGenOptions;
  FOptSeed.UpdateText(IntToStr(LDefaults.Seed));
  FOptMaxRounds.UpdateText(IntToStr(LDefaults.MaxRounds));
  FOptMaxBytes.UpdateText(IntToStr(LDefaults.MaxBytes));
  FOptMaxBacktracks.UpdateText(IntToStr(LDefaults.MaxBacktracks));
  FOptCloudMaxStates.UpdateText(IntToStr(LDefaults.CloudMaxActiveStates));
  FOptCloudEnabled.UpdateChecked(LDefaults.CloudEnabled);
  FOptCloudScoring.UpdateChecked(LDefaults.CloudUseScoring);
  FOptCloudCollapse.UpdateChecked(LDefaults.CloudUseInCollapse);
  FOptCloudSpatial.UpdateChecked(LDefaults.CloudUseSpatialBias);
  FOptAdaptive.UpdateChecked(True);
  FState.AdaptiveWork := True;
  FChkRawHex.UpdateChecked(False);
end;

function TMuseBrowserUi.ReadOptionsFromInputs: TBrowserGenOptions;
begin
  Result := DefaultBrowserGenOptions;
  Result.Seed := StrToIntDef(Trim(FOptSeed.Text), Integer(Result.Seed));
  Result.MaxRounds := StrToIntDef(Trim(FOptMaxRounds.Text), Result.MaxRounds);
  Result.MaxBytes := StrToIntDef(Trim(FOptMaxBytes.Text), Result.MaxBytes);
  Result.MaxBacktracks := StrToIntDef(Trim(FOptMaxBacktracks.Text),
    Result.MaxBacktracks);
  Result.CloudEnabled := FOptCloudEnabled.Checked;
  Result.CloudMaxActiveStates := StrToIntDef(Trim(FOptCloudMaxStates.Text),
    Result.CloudMaxActiveStates);
  Result.CloudUseScoring := FOptCloudScoring.Checked;
  Result.CloudUseInCollapse := FOptCloudCollapse.Checked;
  Result.CloudUseSpatialBias := FOptCloudSpatial.Checked;
end;

procedure TMuseBrowserUi.TriggerBinaryDownload(const AFileName: String;
  const ABytes: TByteArray);
var
  LAnchor: TJSHTMLAnchorElement;
  LBlob: TJSBlob;
  LUrl: String;
begin
  LBlob := MakeFileBlob(ABytes);
  LUrl := TJSURL.createObjectURL(LBlob);
  LAnchor := TJSHTMLAnchorElement(document.createElement('a'));
  LAnchor.href := LUrl;
  LAnchor.setAttribute('download', AFileName);
  document.body.appendChild(LAnchor);
  LAnchor.click;
  document.body.removeChild(LAnchor);
  TJSURL.revokeObjectURL(LUrl);
end;

procedure TMuseBrowserUi.Mount(const ARoot: TJSElement);
var
  LIdx: Integer;
  LSettings: INyxRenderSettingsBrowser;
begin
  FRootEl := ARoot;
  ClearDomChildren(FRootEl);

  FNyxUi := NewNyxUI;
  LSettings := TNyxRenderSettingsBrowserImpl.Create;
  LSettings.Target := FRootEl;
  FNyxUi.Settings := LSettings;

  BuildAuthView;
  BuildMainShell;
  BuildHistoryDrawer;
  BuildModals;

  FNyxUi
    .AddContainer(FAuthShell, LIdx)
    .AddContainer(FAppShell, LIdx)
    .AddContainer(FHistoryBackdrop, LIdx)
    .AddContainer(FSwitchBackdrop, LIdx)
    .AddContainer(FDeleteBackdrop, LIdx)
    .AddContainer(FRenameBackdrop, LIdx)
    .Render();

  RenderAll;
  FApi.Health(@OnHealthDone);
end;

procedure TMuseBrowserUi.BuildAuthView;
var
  LFieldPass: INyxContainer;
  LFieldUser: INyxContainer;
  LId: String;
  LLblPass: INyxElementStaticText;
  LLblUser: INyxElementStaticText;
  LTabs: INyxContainer;
begin
  FAuthShell := NewNyxContainer;
  NyxEl(FAuthShell).className := 'muse-auth-shell';

  FAuthCard := NewNyxContainer;
  NyxEl(FAuthCard).className := 'muse-auth-card';

  FAuthTitle := NewNyxStaticText;
  FAuthTitle.UpdateText('Muse');
  NyxEl(FAuthTitle).className := 'muse-auth-title';

  FAuthSubtitle := NewNyxStaticText;
  FAuthSubtitle.UpdateText('Sign in to continue your conversations.');
  NyxEl(FAuthSubtitle).className := 'muse-auth-subtitle';

  LTabs := NewNyxContainer;
  NyxEl(LTabs).className := 'muse-auth-tabs';

  FBtnModeSignIn := NewNyxButton;
  FBtnModeSignIn
    .UpdateText('Sign In')
    .Observe(evClick, @OnModeSignInClick, LId);
  NyxEl(FBtnModeSignIn).className := 'muse-btn muse-btn-primary';

  FBtnModeBootstrap := NewNyxButton;
  FBtnModeBootstrap
    .UpdateText('First-time setup')
    .Observe(evClick, @OnModeBootstrapClick, LId);
  NyxEl(FBtnModeBootstrap).className := 'muse-btn';

  LTabs.Add(FBtnModeSignIn).Add(FBtnModeBootstrap);

  LFieldUser := NewNyxContainer;
  NyxEl(LFieldUser).className := 'muse-field';
  LLblUser := NewNyxStaticText;
  LLblUser.UpdateText('Username');
  NyxEl(LLblUser).className := 'muse-label';
  FAuthUserInput := NewNyxInput;
  FAuthUserInput.UpdateTextPrompt('Enter username');
  NyxEl(FAuthUserInput).className := 'muse-input';
  NyxEl(FAuthUserInput).setAttribute('autocomplete', 'username');
  NyxEl(FAuthUserInput).setAttribute('aria-label', 'Username');
  NyxEl(FAuthUserInput).addEventListener('keydown', @OnAuthKeyDown);
  LFieldUser.Add(LLblUser).Add(FAuthUserInput);

  LFieldPass := NewNyxContainer;
  NyxEl(LFieldPass).className := 'muse-field';
  LLblPass := NewNyxStaticText;
  LLblPass.UpdateText('Password');
  NyxEl(LLblPass).className := 'muse-label';
  FAuthPassInput := NewNyxInput;
  FAuthPassInput.UpdateTextPrompt('Enter password');
  NyxEl(FAuthPassInput).className := 'muse-input';
  NyxEl(FAuthPassInput).setAttribute('type', 'password');
  NyxEl(FAuthPassInput).setAttribute('aria-label', 'Password');
  NyxEl(FAuthPassInput).setAttribute('autocomplete', 'current-password');
  NyxEl(FAuthPassInput).addEventListener('keydown', @OnAuthKeyDown);
  LFieldPass.Add(LLblPass).Add(FAuthPassInput);

  FAuthSubmitBtn := NewNyxButton;
  FAuthSubmitBtn
    .UpdateText('Sign In')
    .Observe(evClick, @OnAuthSubmitClick, LId);
  NyxEl(FAuthSubmitBtn).className := 'muse-btn muse-btn-primary';

  FAuthBanner := NewNyxStaticText;
  FAuthBanner.UpdateText('');
  NyxEl(FAuthBanner).className := 'muse-banner muse-hidden';

  FAuthCard
    .Add(FAuthTitle)
    .Add(FAuthSubtitle)
    .Add(LTabs)
    .Add(LFieldUser)
    .Add(LFieldPass)
    .Add(FAuthSubmitBtn)
    .Add(FAuthBanner);

  FAuthShell.Add(FAuthCard);
end;

procedure TMuseBrowserUi.BuildMainShell;
var
  LBrand: INyxElementStaticText;
  LBranchStrip: INyxContainer;
  LComposerDock: INyxContainer;
  LComposerInner: INyxContainer;
  LComposerRow: INyxContainer;
  LComposerTools: INyxContainer;
  LHeaderCenter: INyxContainer;
  LHeaderLeft: INyxContainer;
  LId: String;
  LPickerGroup: TJSElement;
  LRetryActions: INyxContainer;
  LRetryCopy: INyxContainer;

  function MakeOptField(const ALabel: String;
    const AInput: INyxElementInput): INyxContainer;
  var
    LLbl: INyxElementStaticText;
  begin
    Result := NewNyxContainer;
    NyxEl(Result).className := 'muse-field';
    LLbl := NewNyxStaticText;
    LLbl.UpdateText(ALabel);
    NyxEl(LLbl).className := 'muse-label';
    NyxEl(AInput).className := 'muse-input';
    NyxEl(AInput).setAttribute('aria-label', ALabel);
    Result.Add(LLbl).Add(AInput);
  end;

begin
  FAppShell := NewNyxContainer;
  NyxEl(FAppShell).className := 'muse-app-shell muse-hidden';

  { Header bar }
  FHeader := NewNyxContainer;
  NyxEl(FHeader).className := 'muse-header';

  LHeaderLeft := NewNyxContainer;
  NyxEl(LHeaderLeft).className := 'muse-header-left';
  LBrand := NewNyxStaticText;
  LBrand.UpdateText('Muse');
  NyxEl(LBrand).className := 'muse-brand';
  FUserPill := NewNyxStaticText;
  FUserPill.UpdateText('');
  NyxEl(FUserPill).className := 'muse-user-pill';
  LHeaderLeft.Add(LBrand).Add(FUserPill);

  LHeaderCenter := NewNyxContainer;
  NyxEl(LHeaderCenter).className := 'muse-header-center';
  LPickerGroup := CreateTag('div', 'muse-picker-group');
  FModelSelect := CreateSelect('muse-select muse-picker-select');
  FModelSelect.setAttribute('aria-label', 'Published model');
  FModelSelect.addEventListener('change', @OnModelSelectChange);
  FRevisionSelect := CreateSelect('muse-select muse-picker-select');
  FRevisionSelect.setAttribute('aria-label', 'Exact published revision');
  FRevisionSelect.addEventListener('change', @OnRevisionSelectChange);
  LPickerGroup.appendChild(FModelSelect);
  LPickerGroup.appendChild(FRevisionSelect);
  NyxEl(LHeaderCenter).appendChild(LPickerGroup);

  FHeaderRight := NewNyxContainer;
  NyxEl(FHeaderRight).className := 'muse-header-right';

  FBtnNewChat := NewNyxButton;
  FBtnNewChat
    .UpdateText('New Chat')
    .Observe(evClick, @OnNewChatClick, LId);
  NyxEl(FBtnNewChat).className := 'muse-btn';

  FBtnHistory := NewNyxButton;
  FBtnHistory
    .UpdateText('History')
    .Observe(evClick, @OnHistoryOpenClick, LId);
  NyxEl(FBtnHistory).className := 'muse-btn';

  FBtnSignOut := NewNyxButton;
  FBtnSignOut
    .UpdateText('Sign Out')
    .Observe(evClick, @OnSignOutClick, LId);
  NyxEl(FBtnSignOut).className := 'muse-btn';

  { NOTE: FBtnAdmin is NOT added here! It is created & mounted ONLY when
    FState.IsAdmin is True so ordinary users never have it in the DOM. }
  FHeaderRight
    .Add(FBtnNewChat)
    .Add(FBtnHistory)
    .Add(FBtnSignOut);

  FHeader
    .Add(LHeaderLeft)
    .Add(LHeaderCenter)
    .Add(FHeaderRight);

  { Chat Home view }
  FChatView := NewNyxContainer;
  NyxEl(FChatView).className := 'muse-chat-view';

  LBranchStrip := NewNyxContainer;
  NyxEl(LBranchStrip).className := 'muse-branch-strip';
  FBranchStripText := NewNyxStaticText;
  FBranchStripText.UpdateText('Fresh conversation');
  NyxEl(FBranchStripText).className := 'muse-branch-strip-text';
  FBtnLoadMoreTurns := NewNyxButton;
  FBtnLoadMoreTurns
    .UpdateText('Load Older Turns')
    .Observe(evClick, @OnLoadMoreTurnsClick, LId);
  NyxEl(FBtnLoadMoreTurns).className := 'muse-btn muse-btn-sm muse-hidden';
  LBranchStrip.Add(FBranchStripText).Add(FBtnLoadMoreTurns);

  FTranscriptScroll := NewNyxContainer;
  NyxEl(FTranscriptScroll).className := 'muse-transcript-scroll';
  FTranscriptInner := NewNyxContainer;
  NyxEl(FTranscriptInner).className := 'muse-transcript-inner';
  NyxEl(FTranscriptInner).setAttribute('role', 'log');
  NyxEl(FTranscriptInner).setAttribute('aria-label', 'Conversation');
  FTranscriptScroll.Add(FTranscriptInner);

  { Composer dock }
  LComposerDock := NewNyxContainer;
  NyxEl(LComposerDock).className := 'muse-composer-dock';
  LComposerInner := NewNyxContainer;
  NyxEl(LComposerInner).className := 'muse-composer-inner';

  { Retryable error banner (shown only on uncommitted failure) }
  FRetryBar := NewNyxContainer;
  NyxEl(FRetryBar).className := 'muse-retry-bar muse-hidden';
  LRetryCopy := NewNyxContainer;
  NyxEl(LRetryCopy).className := 'muse-retry-copy';
  FRetryTitle := NewNyxStaticText;
  FRetryTitle.UpdateText('');
  NyxEl(FRetryTitle).className := 'muse-retry-title';
  FRetryDetail := NewNyxStaticText;
  FRetryDetail.UpdateText('');
  NyxEl(FRetryDetail).className := 'muse-retry-detail';
  LRetryCopy.Add(FRetryTitle).Add(FRetryDetail);

  LRetryActions := NewNyxContainer;
  NyxEl(LRetryActions).className := 'muse-retry-actions';
  FBtnRetry := NewNyxButton;
  FBtnRetry
    .UpdateText('Retry')
    .Observe(evClick, @OnRetryClick, LId);
  NyxEl(FBtnRetry).className := 'muse-btn muse-btn-primary muse-btn-sm';
  FBtnDismissRetry := NewNyxButton;
  FBtnDismissRetry
    .UpdateText('Dismiss')
    .Observe(evClick, @OnDismissRetryClick, LId);
  NyxEl(FBtnDismissRetry).className := 'muse-btn muse-btn-sm';
  LRetryActions.Add(FBtnRetry).Add(FBtnDismissRetry);
  FRetryBar.Add(LRetryCopy).Add(LRetryActions);

  FPendingBar := NewNyxStaticText;
  FPendingBar.UpdateText('');
  NyxEl(FPendingBar).className := 'muse-pending-bar muse-hidden';

  { Single simple composer row }
  LComposerRow := NewNyxContainer;
  NyxEl(LComposerRow).className := 'muse-composer-row';
  FComposerInput := NewNyxInputMulti;
  NyxEl(FComposerInput).className := 'muse-textarea';
  NyxEl(FComposerInput).setAttribute('placeholder', 'Message Muse…');
  NyxEl(FComposerInput).setAttribute('title', 'Enter to send, Shift+Enter for a new line');
  NyxEl(FComposerInput).setAttribute('aria-label', 'Prompt composer');
  NyxEl(FComposerInput).addEventListener('keydown', @OnComposerKeyDown);

  FBtnSend := NewNyxButton;
  FBtnSend
    .UpdateText('Send')
    .Observe(evClick, @OnSendClick, LId);
  NyxEl(FBtnSend).className := 'muse-btn muse-btn-primary';
  LComposerRow.Add(FComposerInput).Add(FBtnSend);

  { Minimal secondary toggle row (Raw Hex Prompt + collapsible Options) }
  LComposerTools := NewNyxContainer;
  NyxEl(LComposerTools).className := 'muse-composer-tools';

  FChkRawHex := NewNyxCheckbox;
  FChkRawHex.UpdateText('Raw hex prompt');
  NyxEl(FChkRawHex).className := 'muse-checkbox-wrap';

  FBtnToggleAdv := NewNyxButton;
  FBtnToggleAdv
    .UpdateText('Options')
    .Observe(evClick, @OnToggleAdvClick, LId);
  NyxEl(FBtnToggleAdv).className := 'muse-btn muse-btn-sm';

  LComposerTools.Add(FChkRawHex).Add(FBtnToggleAdv);

  { Collapsible advanced generation options (collapsed by default) }
  FAdvPanel := NewNyxContainer;
  NyxEl(FAdvPanel).className := 'muse-adv-grid muse-hidden';
  FOptAdaptive := NewNyxCheckbox.UpdateText('Adaptive search (recommended)');
  NyxEl(FOptAdaptive).className := 'muse-checkbox-wrap';
  FOptAdaptive.Observe(evClick, @OnAdaptiveWorkClick, LId);
  FManualWorkPanel := NewNyxContainer;
  NyxEl(FManualWorkPanel).className := 'muse-adv-grid muse-hidden';
  FOptSeed := NewNyxInput;
  FOptMaxRounds := NewNyxInput;
  FOptMaxBytes := NewNyxInput;
  FOptMaxBacktracks := NewNyxInput;
  FOptCloudEnabled := NewNyxCheckbox.UpdateText('Enable Clouds');
  NyxEl(FOptCloudEnabled).className := 'muse-checkbox-wrap';
  FOptCloudMaxStates := NewNyxInput;
  FOptCloudScoring := NewNyxCheckbox.UpdateText('Cloud Scoring');
  NyxEl(FOptCloudScoring).className := 'muse-checkbox-wrap';
  FOptCloudCollapse := NewNyxCheckbox.UpdateText('Cloud in Collapse');
  NyxEl(FOptCloudCollapse).className := 'muse-checkbox-wrap';
  FOptCloudSpatial := NewNyxCheckbox.UpdateText('Cloud Spatial Bias');
  NyxEl(FOptCloudSpatial).className := 'muse-checkbox-wrap';
  ResetGenerationOptions;

  FManualWorkPanel
    .Add(MakeOptField('Max Rounds', FOptMaxRounds))
    .Add(MakeOptField('Max Bytes', FOptMaxBytes))
    .Add(MakeOptField('Max Backtracks', FOptMaxBacktracks))
    .Add(MakeOptField('Cloud Max States', FOptCloudMaxStates));
  FAdvPanel
    .Add(FOptAdaptive)
    .Add(MakeOptField('Seed', FOptSeed))
    .Add(FManualWorkPanel)
    .Add(FOptCloudEnabled)
    .Add(FOptCloudScoring)
    .Add(FOptCloudCollapse)
    .Add(FOptCloudSpatial);

  LComposerInner
    .Add(FRetryBar)
    .Add(FPendingBar)
    .Add(LComposerRow)
    .Add(LComposerTools)
    .Add(FAdvPanel);
  LComposerDock.Add(LComposerInner);

  FChatView
    .Add(LBranchStrip)
    .Add(FTranscriptScroll)
    .Add(LComposerDock);

  FAppShell
    .Add(FHeader)
    .Add(FChatView);
end;

procedure TMuseBrowserUi.BuildHistoryDrawer;
var
  LBoxTitle: INyxElementStaticText;
  LCheckpointBox: INyxContainer;
  LControls: INyxContainer;
  LDrawer: INyxContainer;
  LHead: INyxContainer;
  LId: String;
  LSearchRow: INyxContainer;
  LTitle: INyxElementStaticText;
  LToggleRow: INyxContainer;
begin
  FHistoryBackdrop := NewNyxContainer;
  NyxEl(FHistoryBackdrop).className := 'muse-backdrop muse-hidden';

  LDrawer := NewNyxContainer;
  NyxEl(LDrawer).className := 'muse-drawer';

  LHead := NewNyxContainer;
  NyxEl(LHead).className := 'muse-drawer-head';
  LTitle := NewNyxStaticText;
  LTitle.UpdateText('Private Session History');
  NyxEl(LTitle).className := 'muse-drawer-title';
  FHistoryCloseBtn := NewNyxButton;
  FHistoryCloseBtn
    .UpdateText('Close')
    .Observe(evClick, @OnHistoryCloseClick, LId);
  NyxEl(FHistoryCloseBtn).className := 'muse-btn muse-btn-sm';
  LHead.Add(LTitle).Add(FHistoryCloseBtn);

  LControls := NewNyxContainer;
  NyxEl(LControls).className := 'muse-drawer-controls';

  LSearchRow := NewNyxContainer;
  NyxEl(LSearchRow).className := 'muse-row';
  FHistorySearchInput := NewNyxInput;
  FHistorySearchInput.UpdateTextPrompt('Search your branches & turns...');
  NyxEl(FHistorySearchInput).className := 'muse-input';
  FHistorySearchBtn := NewNyxButton;
  FHistorySearchBtn
    .UpdateText('Search')
    .Observe(evClick, @OnHistorySearchClick, LId);
  NyxEl(FHistorySearchBtn).className := 'muse-btn muse-btn-sm muse-btn-primary';
  LSearchRow.Add(FHistorySearchInput).Add(FHistorySearchBtn);

  LToggleRow := NewNyxContainer;
  NyxEl(LToggleRow).className := 'muse-row';
  FHistoryArchivedChk := NewNyxCheckbox;
  FHistoryArchivedChk.UpdateText('Include archived');
  NyxEl(FHistoryArchivedChk).className := 'muse-checkbox-wrap';
  FHistoryRefreshBtn := NewNyxButton;
  FHistoryRefreshBtn
    .UpdateText('Refresh')
    .Observe(evClick, @OnHistoryRefreshClick, LId);
  NyxEl(FHistoryRefreshBtn).className := 'muse-btn muse-btn-sm';
  LToggleRow.Add(FHistoryArchivedChk).Add(FHistoryRefreshBtn);

  FHistoryStatusText := NewNyxStaticText;
  FHistoryStatusText.UpdateText('');
  NyxEl(FHistoryStatusText).className := 'muse-banner muse-hidden';

  LControls
    .Add(LSearchRow)
    .Add(LToggleRow)
    .Add(FHistoryStatusText);

  FHistoryListHost := CreateTag('div', 'muse-drawer-body');

  LCheckpointBox := NewNyxContainer;
  NyxEl(LCheckpointBox).className := 'muse-checkpoint-box';
  LBoxTitle := NewNyxStaticText;
  LBoxTitle.UpdateText('Import Context Checkpoint (v3 / v4 / v5)');
  NyxEl(LBoxTitle).className := 'muse-label';
  FCheckpointFileInput := TJSHTMLInputElement(document.createElement('input'));
  FCheckpointFileInput.setAttribute('type', 'file');
  FCheckpointFileInput.className := 'muse-input';
  FCheckpointImportBtn := NewNyxButton;
  FCheckpointImportBtn
    .UpdateText('Import Checkpoint Into New Branch')
    .Observe(evClick, @OnCheckpointImportClick, LId);
  NyxEl(FCheckpointImportBtn).className := 'muse-btn muse-btn-sm';
  LCheckpointBox.Add(LBoxTitle);
  NyxEl(LCheckpointBox).appendChild(FCheckpointFileInput);
  LCheckpointBox.Add(FCheckpointImportBtn);

  LDrawer.Add(LHead).Add(LControls);
  NyxEl(LDrawer).appendChild(FHistoryListHost);
  LDrawer.Add(LCheckpointBox);

  FHistoryBackdrop.Add(LDrawer);
end;

procedure TMuseBrowserUi.BuildModals;
var
  LDelActions: INyxContainer;
  LDelModal: INyxContainer;
  LDelTitle: INyxElementStaticText;
  LId: String;
  LRenActions: INyxContainer;
  LRenModal: INyxContainer;
  LRenTitle: INyxElementStaticText;
  LSwActions: INyxContainer;
  LSwModal: INyxContainer;
  LSwTitle: INyxElementStaticText;
  LSwTitleLbl: INyxElementStaticText;
begin
  { M16 Model Switch Modal }
  FSwitchBackdrop := NewNyxContainer;
  NyxEl(FSwitchBackdrop).className := 'muse-modal-backdrop muse-hidden';
  LSwModal := NewNyxContainer;
  NyxEl(LSwModal).className := 'muse-modal';
  LSwTitle := NewNyxStaticText;
  LSwTitle.UpdateText('Switch Model or Revision');
  NyxEl(LSwTitle).className := 'muse-modal-title';
  FSwitchSummary := NewNyxStaticText;
  FSwitchSummary.UpdateText('');
  NyxEl(FSwitchSummary).className := 'muse-modal-body';
  LSwTitleLbl := NewNyxStaticText;
  LSwTitleLbl.UpdateText('Optional title for new branch');
  NyxEl(LSwTitleLbl).className := 'muse-label';
  FSwitchTitleInput := NewNyxInput;
  FSwitchTitleInput.UpdateTextPrompt('Leave empty for default title');
  NyxEl(FSwitchTitleInput).className := 'muse-input';
  FSwitchErrorText := NewNyxStaticText;
  FSwitchErrorText.UpdateText('');
  NyxEl(FSwitchErrorText).className := 'muse-banner muse-banner-error muse-hidden';

  LSwActions := NewNyxContainer;
  NyxEl(LSwActions).className := 'muse-modal-actions';
  FSwitchCancelBtn := NewNyxButton;
  FSwitchCancelBtn
    .UpdateText('Cancel')
    .Observe(evClick, @OnSwitchCancelClick, LId);
  NyxEl(FSwitchCancelBtn).className := 'muse-btn';
  FSwitchFreshBtn := NewNyxButton;
  FSwitchFreshBtn
    .UpdateText('Start fresh chat')
    .Observe(evClick, @OnSwitchFreshClick, LId);
  NyxEl(FSwitchFreshBtn).className := 'muse-btn';
  FSwitchForkBtn := NewNyxButton;
  FSwitchForkBtn
    .UpdateText('Branch with history')
    .Observe(evClick, @OnSwitchForkClick, LId);
  NyxEl(FSwitchForkBtn).className := 'muse-btn muse-btn-primary';
  LSwActions.Add(FSwitchCancelBtn).Add(FSwitchFreshBtn).Add(FSwitchForkBtn);

  LSwModal
    .Add(LSwTitle)
    .Add(FSwitchSummary)
    .Add(LSwTitleLbl)
    .Add(FSwitchTitleInput)
    .Add(FSwitchErrorText)
    .Add(LSwActions);
  FSwitchBackdrop.Add(LSwModal);

  { M15 Explicit Delete Confirmation Modal }
  FDeleteBackdrop := NewNyxContainer;
  NyxEl(FDeleteBackdrop).className := 'muse-modal-backdrop muse-hidden';
  LDelModal := NewNyxContainer;
  NyxEl(LDelModal).className := 'muse-modal';
  LDelTitle := NewNyxStaticText;
  LDelTitle.UpdateText('Delete Private Conversation?');
  NyxEl(LDelTitle).className := 'muse-modal-title';
  FDeleteSummary := NewNyxStaticText;
  FDeleteSummary.UpdateText('');
  NyxEl(FDeleteSummary).className := 'muse-modal-body';
  LDelActions := NewNyxContainer;
  NyxEl(LDelActions).className := 'muse-modal-actions';
  FDeleteCancelBtn := NewNyxButton;
  FDeleteCancelBtn
    .UpdateText('Cancel')
    .Observe(evClick, @OnDeleteCancelClick, LId);
  NyxEl(FDeleteCancelBtn).className := 'muse-btn';
  FDeleteConfirmBtn := NewNyxButton;
  FDeleteConfirmBtn
    .UpdateText('Delete Conversation')
    .Observe(evClick, @OnDeleteConfirmClick, LId);
  NyxEl(FDeleteConfirmBtn).className := 'muse-btn muse-btn-danger';
  LDelActions.Add(FDeleteCancelBtn).Add(FDeleteConfirmBtn);
  LDelModal.Add(LDelTitle).Add(FDeleteSummary).Add(LDelActions);
  FDeleteBackdrop.Add(LDelModal);

  { M15 Rename Modal }
  FRenameBackdrop := NewNyxContainer;
  NyxEl(FRenameBackdrop).className := 'muse-modal-backdrop muse-hidden';
  LRenModal := NewNyxContainer;
  NyxEl(LRenModal).className := 'muse-modal';
  LRenTitle := NewNyxStaticText;
  LRenTitle.UpdateText('Rename Conversation');
  NyxEl(LRenTitle).className := 'muse-modal-title';
  FRenameInput := NewNyxInput;
  FRenameInput.UpdateTextPrompt('Conversation title');
  NyxEl(FRenameInput).className := 'muse-input';
  LRenActions := NewNyxContainer;
  NyxEl(LRenActions).className := 'muse-modal-actions';
  FRenameCancelBtn := NewNyxButton;
  FRenameCancelBtn
    .UpdateText('Cancel')
    .Observe(evClick, @OnRenameCancelClick, LId);
  NyxEl(FRenameCancelBtn).className := 'muse-btn';
  FRenameSaveBtn := NewNyxButton;
  FRenameSaveBtn
    .UpdateText('Save Title')
    .Observe(evClick, @OnRenameSaveClick, LId);
  NyxEl(FRenameSaveBtn).className := 'muse-btn muse-btn-primary';
  LRenActions.Add(FRenameCancelBtn).Add(FRenameSaveBtn);
  LRenModal.Add(LRenTitle).Add(FRenameInput).Add(LRenActions);
  FRenameBackdrop.Add(LRenModal);
end;

procedure TMuseBrowserUi.MountAdminControlsIfAdmin;
var
  LId: String;
  LInner: INyxContainer;
begin
  if not FState.IsAdmin then
  begin
    UnmountAdminControls;
    Exit;
  end;

  if not FAdminButtonMounted then
  begin
    FBtnAdmin := NewNyxButton;
    FBtnAdmin
      .UpdateText('Admin')
      .Observe(evClick, @OnAdminToggleClick, LId);
    NyxEl(FBtnAdmin).className := 'muse-btn';
    NyxEl(FHeaderRight).insertBefore(NyxEl(FBtnAdmin), NyxEl(FBtnSignOut));
    FAdminButtonMounted := True;
  end;

  if not FAdminWorkspaceMounted then
  begin
    FAdminView := NewNyxContainer;
    NyxEl(FAdminView).className := 'muse-admin-view muse-hidden';
    LInner := NewNyxContainer;
    NyxEl(LInner).className := 'muse-admin-inner';
    FAdminBanner := NewNyxStaticText;
    FAdminBanner.UpdateText('');
    NyxEl(FAdminBanner).className := 'muse-banner muse-hidden';
    FAdminContentHost := CreateTag('div', 'muse-admin-inner');
    LInner.Add(FAdminBanner);
    NyxEl(LInner).appendChild(FAdminContentHost);
    FAdminView.Add(LInner);
    NyxEl(FAppShell).appendChild(NyxEl(FAdminView));
    FAdminWorkspaceMounted := True;
  end;
end;

procedure TMuseBrowserUi.UnmountAdminControls;
var
  LParent: TJSElement;
begin
  StopJobPolling;
  FreeAndNil(FRunViewer);
  FThemisHasJob := False;
  FThemisJob := Default(TBrowserThemisJob);
  FThemisHasProfile := False;
  FThemisProfile := Default(TBrowserThemisProfile);
  FThemisCollectionId := '';
  FThemisContributionId := '';
  FThemisProfileId := '';
  FThemisJobId := '';
  FThemisPretrainBytes := '2000000';
  FThemisPairs := '2048';
  FThemisLearnBytes := '90000000';
  FThemisBits := '20';
  FThemisExamples := False;
  if FAdminButtonMounted and (FBtnAdmin <> nil) then
  begin
    LParent := NyxEl(FBtnAdmin).parentElement;
    if LParent <> nil then
    begin
      LParent.removeChild(NyxEl(FBtnAdmin));
    end;
    FBtnAdmin := nil;
    FAdminButtonMounted := False;
  end;
  if FAdminWorkspaceMounted and (FAdminView <> nil) then
  begin
    ClearDomChildren(FAdminContentHost);
    LParent := NyxEl(FAdminView).parentElement;
    if LParent <> nil then
    begin
      LParent.removeChild(NyxEl(FAdminView));
    end;
    FAdminContentHost := nil;
    FAdminBanner := nil;
    FAdminView := nil;
    FAdminWorkspaceMounted := False;
  end;
end;

procedure TMuseBrowserUi.StopJobPolling;
begin
  if FJobPollTimerId <> 0 then
  begin
    window.clearInterval(FJobPollTimerId);
    FJobPollTimerId := 0;
  end;
  FAutoPollJobs := False;
end;

procedure TMuseBrowserUi.CaptureAdminJobDraft;
begin
  if FJobModelInput <> nil then
  begin
    FJobDraftModel := FJobModelInput.value;
  end;
  if FJobSelectionInput <> nil then
  begin
    FJobDraftSelection := Trim(FJobSelectionInput.value);
  end;
  if FJobBaseInput <> nil then
  begin
    FJobDraftBase := Trim(FJobBaseInput.value);
  end;
  if FJobTargetInput <> nil then
  begin
    FJobDraftTarget := Trim(FJobTargetInput.value);
  end;
  if FJobModeInput <> nil then
  begin
    FJobDraftMode := FJobModeInput.value;
  end;
  if FJobRequestInput <> nil then
  begin
    FLastJobRequestId := Trim(FJobRequestInput.value);
  end;
  if FJobCloudInput <> nil then
  begin
    FJobDraftClouds := FJobCloudInput.checked;
  end;
end;

procedure TMuseBrowserUi.SetAuthNotice(const AMessage: String;
  const AIsError: Boolean);
begin
  FAuthBanner.UpdateText(AMessage);
  if AMessage = '' then
  begin
    NyxEl(FAuthBanner).className := 'muse-banner muse-hidden';
  end
  else if AIsError then
  begin
    NyxEl(FAuthBanner).className := 'muse-banner muse-banner-error';
  end
  else
  begin
    NyxEl(FAuthBanner).className := 'muse-banner muse-banner-ok';
  end;
end;

procedure TMuseBrowserUi.SetAdminNotice(const AMessage: String;
  const AIsError: Boolean);
begin
  if not FAdminWorkspaceMounted then
  begin
    Exit;
  end;
  FAdminBanner.UpdateText(AMessage);
  if AMessage = '' then
  begin
    NyxEl(FAdminBanner).className := 'muse-banner muse-hidden';
  end
  else if AIsError then
  begin
    NyxEl(FAdminBanner).className := 'muse-banner muse-banner-error';
  end
  else
  begin
    NyxEl(FAdminBanner).className := 'muse-banner muse-banner-ok';
  end;
end;

procedure TMuseBrowserUi.SetHistoryNotice(const AMessage: String;
  const AIsError: Boolean);
begin
  FHistoryStatusText.UpdateText(AMessage);
  if AMessage = '' then
  begin
    NyxEl(FHistoryStatusText).className := 'muse-banner muse-hidden';
  end
  else if AIsError then
  begin
    NyxEl(FHistoryStatusText).className := 'muse-banner muse-banner-error';
  end
  else
  begin
    NyxEl(FHistoryStatusText).className := 'muse-banner muse-banner-ok';
  end;
end;

procedure TMuseBrowserUi.ShowChatNotice(const ATitle, ADetail: String);
begin
  FChatNoticeActive := True;
  FChatNoticeTitle := ATitle;
  FChatNoticeDetail := ADetail;
end;

procedure TMuseBrowserUi.ClearChatNotice;
begin
  FChatNoticeActive := False;
  FChatNoticeTitle := '';
  FChatNoticeDetail := '';
end;

procedure TMuseBrowserUi.RenderAll;
var
  LSignedIn: Boolean;
begin
  LSignedIn := FState.IsSignedIn;
  if not (LSignedIn and FState.IsAdmin and FState.AdminOpen and
    (FState.AdminTab = 'compare')) then
  begin
    FreeAndNil(FRunViewer);
  end;
  SetHidden(NyxEl(FAuthShell), LSignedIn);
  SetHidden(NyxEl(FAppShell), not LSignedIn);

  if not LSignedIn then
  begin
    UnmountAdminControls;
    SetHidden(NyxEl(FHistoryBackdrop), True);
    SetHidden(NyxEl(FSwitchBackdrop), True);
    SetHidden(NyxEl(FDeleteBackdrop), True);
    SetHidden(NyxEl(FRenameBackdrop), True);
    ClearDomChildren(NyxEl(FTranscriptInner));
    ClearDomChildren(FHistoryListHost);
    RenderAuthState;
    Exit;
  end;

  MountAdminControlsIfAdmin;
  FUserPill.UpdateText(FState.Account.Username + ' (' + FState.Account.Role +
    ')');
  if FAdminButtonMounted then
  begin
    if FState.AdminOpen then
    begin
      FBtnAdmin.UpdateText('Back to Chat');
      NyxEl(FBtnAdmin).className := 'muse-btn muse-btn-primary';
    end
    else
    begin
      FBtnAdmin.UpdateText('Admin');
      NyxEl(FBtnAdmin).className := 'muse-btn';
    end;
  end;

  SetHidden(NyxEl(FChatView), FState.AdminOpen and FState.IsAdmin);
  if FAdminWorkspaceMounted then
  begin
    SetHidden(NyxEl(FAdminView), not (FState.AdminOpen and FState.IsAdmin));
  end;
  SetHidden(NyxEl(FHistoryBackdrop), not FState.HistoryOpen);
  SetHidden(NyxEl(FAdvPanel), not FState.ShowAdvancedOptions);
  SetHidden(NyxEl(FManualWorkPanel), FState.AdaptiveWork);

  RenderHeaderPickers;
  RenderBranchStrip;
  RenderTranscript;
  RenderRetryAndPending;
  if FState.HistoryOpen then
  begin
    RenderHistoryList;
  end;
  if FState.AdminOpen and FState.IsAdmin then
  begin
    RenderAdminWorkspace;
  end;
end;

procedure TMuseBrowserUi.RenderAuthState;
begin
  if FAuthBootstrapMode then
  begin
    FAuthSubmitBtn.UpdateText('Create Initial Administrator');
    NyxEl(FBtnModeSignIn).className := 'muse-btn';
    NyxEl(FBtnModeBootstrap).className := 'muse-btn muse-btn-primary';
  end
  else
  begin
    FAuthSubmitBtn.UpdateText('Sign In');
    NyxEl(FBtnModeSignIn).className := 'muse-btn muse-btn-primary';
    NyxEl(FBtnModeBootstrap).className := 'muse-btn';
  end;
end;

procedure TMuseBrowserUi.RenderHeaderPickers;
var
  I: Integer;
  LModel: TBrowserModelInfo;
  LModelNames: TStringListArray;
begin
  SetLength(LModelNames, Length(FState.Models));
  for I := 0 to Length(FState.Models) - 1 do
  begin
    LModelNames[I] := FState.Models[I].ModelId;
  end;
  PopulateSelect(FModelSelect, LModelNames, FState.SelectedModelId);

  if FState.FindModel(FState.SelectedModelId, LModel) then
  begin
    PopulateSelect(FRevisionSelect, LModel.Revisions,
      FState.SelectedRevisionId);
  end
  else
  begin
    PopulateSelect(FRevisionSelect, nil, '');
  end;
end;

procedure TMuseBrowserUi.RenderBranchStrip;
var
  LInfo: String;
  LTitle: String;
begin
  if FState.ActiveBranch.BranchId = '' then
  begin
    if FState.SelectedModelId <> '' then
    begin
      LInfo := 'New conversation · ' + FState.SelectedModelId + ' @ ' +
        FState.SelectedRevisionId;
    end
    else
    begin
      LInfo := 'No published models registered yet.';
    end;
    FBranchStripText.UpdateText(LInfo);
    SetHidden(NyxEl(FBtnLoadMoreTurns), True);
    Exit;
  end;

  LTitle := FState.ActiveBranch.Title;
  if LTitle = '' then
  begin
    LTitle := FState.ActiveBranch.BranchId;
  end;
  LInfo := LTitle + ' · ' + FState.ActiveBranch.ModelId + ' @ ' +
    FState.ActiveBranch.RevisionId + ' · ' +
    IntToStr(Length(FState.Turns)) + ' of ' + IntToStr(FState.TurnsTotal) +
    ' turns';
  if FState.ActiveBranch.Archived then
  begin
    LInfo := LInfo + ' · Archived';
  end;
  if FState.ActiveBranch.ParentBranchId <> '' then
  begin
    LInfo := LInfo + ' · Branched from ' + FState.ActiveBranch.ParentBranchId;
  end;
  FBranchStripText.UpdateText(LInfo);
  SetHidden(NyxEl(FBtnLoadMoreTurns),
    Length(FState.Turns) >= FState.TurnsTotal);
end;

procedure TMuseBrowserUi.RenderTranscript;
var
  I: Integer;
  LHost: TJSElement;

  procedure AppendTurnCard(const AIndex: Integer);
  var
    LActions: TJSElement;
    LBadgeRow: TJSElement;
    LBtnDiag: TJSHTMLButtonElement;
    LBtnExport: TJSHTMLButtonElement;
    LBtnFork: TJSHTMLButtonElement;
    LBtnHex: TJSHTMLButtonElement;
    LDiagBox: TJSElement;
    LHead: TJSElement;
    LHexBox: TJSElement;
    LMeta: TJSElement;
    LMuseBubble: TJSElement;
    LOutcome: TOutcomePresentation;
    LPair: TJSElement;
    LPromptBody: TJSElement;
    LReplyBody: TJSElement;
    LTurn: TBrowserTurn;
    LUserBubble: TJSElement;
    LUserHead: TJSElement;

    procedure OnToggleHex(AEvent: TJSEvent);
    begin
      if AEvent <> nil then
      begin
        AEvent.preventDefault;
      end;
      FState.ToggleTurnRawHex(AIndex);
      RenderTranscript;
    end;

    procedure OnToggleDiag(AEvent: TJSEvent);
    begin
      if AEvent <> nil then
      begin
        AEvent.preventDefault;
      end;
      FState.ToggleTurnDiagnostics(AIndex);
      RenderTranscript;
    end;

    procedure OnExportClick(AEvent: TJSEvent);
    begin
      if AEvent <> nil then
      begin
        AEvent.preventDefault;
      end;
      ExportTurnCheckpoint(LTurn.TurnId);
    end;

    procedure OnForkHereClick(AEvent: TJSEvent);
    begin
      if AEvent <> nil then
      begin
        AEvent.preventDefault;
      end;
      OpenSwitchModal(FState.SelectedModelId, FState.SelectedRevisionId,
        LTurn.TurnId);
    end;

  begin
    LTurn := FState.Turns[AIndex];
    LPair := CreateTag('div', 'muse-turn-pair');

    { User prompt bubble (strictly plain text via textContent) }
    if (not LTurn.Diagnostic.NeutralRebind) or (LTurn.PromptByteLength > 0) then
    begin
      LUserBubble := CreateTag('div', 'muse-bubble muse-bubble-user');
      LUserHead := CreateTag('div', 'muse-bubble-head');
      LUserHead.appendChild(CreateTextTag('span', 'muse-bubble-role', 'You'));
      LUserHead.appendChild(CreateTextTag('span', 'muse-badge',
        FormatByteCount(LTurn.PromptByteLength)));
      LUserBubble.appendChild(LUserHead);
      if LTurn.PromptByteLength = 0 then
      begin
        LUserBubble.appendChild(CreateTextTag('p', 'muse-empty-reply-note',
          'Empty prompt (0 bytes)'));
      end
      else
      begin
        LPromptBody := CreateTag('pre', 'muse-text-body');
        LPromptBody.textContent := DecodeUtf8Lossy(LTurn.PromptBytes);
        LUserBubble.appendChild(LPromptBody);
      end;
      LPair.appendChild(LUserBubble);
    end;

    { Muse reply bubble (strictly plain text via textContent) }
    LOutcome := DescribeTurnOutcome(LTurn.HasCandidate, LTurn.Reason,
      LTurn.ReplyByteLength, LTurn.Diagnostic, LTurn.Graph.CloudLimited);
    LMuseBubble := CreateTag('div', 'muse-bubble muse-bubble-muse');

    LHead := CreateTag('div', 'muse-bubble-head');
    LHead.appendChild(CreateTextTag('span', 'muse-bubble-role', 'Muse'));

    LBadgeRow := CreateTag('div', 'muse-badge-row');
    LBadgeRow.appendChild(CreateTextTag('span', LOutcome.BadgeCssClass,
      LOutcome.BadgeLabel));
    if LOutcome.SecondaryBadge <> '' then
    begin
      LBadgeRow.appendChild(CreateTextTag('span', LOutcome.SecondaryCssClass,
        LOutcome.SecondaryBadge));
    end;
    if HasBinaryOrInvalidUtf8(LTurn.ReplyBytes) then
    begin
      LBadgeRow.appendChild(CreateTextTag('span', 'muse-badge muse-badge-info',
        'Binary / Non-UTF-8'));
    end;
    if LTurn.IdempotentReplay then
    begin
      LBadgeRow.appendChild(CreateTextTag('span', 'muse-badge',
        'Idempotent Replay'));
    end;
    if LTurn.ImportedCheckpoint then
    begin
      LBadgeRow.appendChild(CreateTextTag('span', 'muse-badge',
        'Imported Checkpoint'));
    end;
    LHead.appendChild(LBadgeRow);
    LMuseBubble.appendChild(LHead);

    if LTurn.Diagnostic.NeutralRebind then
    begin
      LMuseBubble.appendChild(CreateTextTag('p', 'muse-empty-reply-note',
        LOutcome.SummaryText));
      if LTurn.ReplyByteLength > 0 then
      begin
        LReplyBody := CreateTag('pre', 'muse-text-body');
        LReplyBody.textContent := DecodeUtf8Lossy(LTurn.ReplyBytes);
        LMuseBubble.appendChild(LReplyBody);
      end;
    end
    else if LTurn.ReplyByteLength = 0 then
    begin
      LMuseBubble.appendChild(CreateTextTag('p', 'muse-empty-reply-note',
        LOutcome.SummaryText + ' (0 bytes)'));
    end
    else
    begin
      LReplyBody := CreateTag('pre', 'muse-text-body');
      LReplyBody.textContent := DecodeUtf8Lossy(LTurn.ReplyBytes);
      LMuseBubble.appendChild(LReplyBody);
    end;

    LMeta := CreateTag('div', 'muse-turn-meta');
    LMeta.appendChild(CreateTextTag('span', 'muse-meta-code',
      LTurn.ModelId + '@' + LTurn.RevisionId + ' · ' +
      FormatByteCount(LTurn.ReplyByteLength)));

    LActions := CreateTag('div', 'muse-turn-actions');
    if LTurn.ShowRawHex then
    begin
      LBtnHex := CreateDomButton('Hide Raw Hex', 'muse-btn muse-btn-sm');
    end
    else
    begin
      LBtnHex := CreateDomButton('Raw Bytes / Hex', 'muse-btn muse-btn-sm');
    end;
    LBtnHex.addEventListener('click', @OnToggleHex);

    if LTurn.ShowDiagnostics then
    begin
      LBtnDiag := CreateDomButton('Hide Diagnostics', 'muse-btn muse-btn-sm');
    end
    else
    begin
      LBtnDiag := CreateDomButton('Diagnostics', 'muse-btn muse-btn-sm');
    end;
    LBtnDiag.addEventListener('click', @OnToggleDiag);

    LBtnExport := CreateDomButton('Export .ctx', 'muse-btn muse-btn-sm');
    LBtnExport.addEventListener('click', @OnExportClick);

    LBtnFork := CreateDomButton('Fork Here', 'muse-btn muse-btn-sm');
    LBtnFork.addEventListener('click', @OnForkHereClick);

    LActions.appendChild(LBtnHex);
    LActions.appendChild(LBtnDiag);
    LActions.appendChild(LBtnExport);
    LActions.appendChild(LBtnFork);
    LMeta.appendChild(LActions);
    LMuseBubble.appendChild(LMeta);

    if LTurn.ShowRawHex then
    begin
      LHexBox := CreateTag('pre', 'muse-hex-box');
      LHexBox.textContent :=
        'Prompt (' + IntToStr(LTurn.PromptByteLength) + ' bytes):' + #10 +
        FormatHexDump(LTurn.PromptBytes) + #10 + #10 +
        'Reply (' + IntToStr(LTurn.ReplyByteLength) + ' bytes):' + #10 +
        FormatHexDump(LTurn.ReplyBytes);
      LMuseBubble.appendChild(LHexBox);
    end;

    if LTurn.ShowDiagnostics then
    begin
      LDiagBox := CreateTag('div', 'muse-diag-panel');
      LDiagBox.textContent := FormatDiagnosticsText(LTurn);
      LMuseBubble.appendChild(LDiagBox);
    end;

    LPair.appendChild(LMuseBubble);
    LHost.appendChild(LPair);
  end;

begin
  LHost := NyxEl(FTranscriptInner);
  ClearDomChildren(LHost);
  if Length(FState.Turns) = 0 then
  begin
    if FState.SelectedModelId <> '' then
    begin
      LHost.appendChild(CreateTextTag('h1', 'muse-empty-state',
        'What would you like to explore?'));
    end
    else
    begin
      LHost.appendChild(CreateTextTag('p', 'muse-empty-state',
        'A published model is needed to start chatting.'));
    end;
    Exit;
  end;
  for I := 0 to Length(FState.Turns) - 1 do
  begin
    AppendTurnCard(I);
  end;
  NyxEl(FTranscriptScroll).scrollTop := NyxEl(FTranscriptScroll).scrollHeight;
end;

procedure TMuseBrowserUi.RenderRetryAndPending;
var
  LCanRetry: Boolean;
begin
  if FState.PendingRetry.Active then
  begin
    LCanRetry := FState.PendingRetry.Outcome.SuggestRetry and
      (FState.PendingRetry.Request.RequestId <> '');
    FRetryTitle.UpdateText(FState.PendingRetry.Outcome.BadgeLabel + ' · ' +
      FState.PendingRetry.Outcome.SummaryText);
    FRetryDetail.UpdateText(FState.PendingRetry.DetailMessage +
      ' (RequestId: ' + FState.PendingRetry.Request.RequestId +
      ', target: ' + FState.PendingRetry.Request.ModelId + '@' +
      FState.PendingRetry.Request.RevisionId + ')');
    SetHidden(NyxEl(FRetryBar), False);
    SetHidden(NyxEl(FBtnRetry), not LCanRetry);
    FBtnRetry.UpdateEnabled(LCanRetry and (not FState.Busy));
  end
  else if FChatNoticeActive then
  begin
    FRetryTitle.UpdateText(FChatNoticeTitle);
    FRetryDetail.UpdateText(FChatNoticeDetail);
    SetHidden(NyxEl(FRetryBar), False);
    SetHidden(NyxEl(FBtnRetry), True);
    FBtnRetry.UpdateEnabled(False);
  end
  else
  begin
    SetHidden(NyxEl(FRetryBar), True);
  end;

  if FState.Busy then
  begin
    FPendingBar.UpdateText(FState.BusyLabel);
    SetHidden(NyxEl(FPendingBar), False);
  end
  else
  begin
    SetHidden(NyxEl(FPendingBar), True);
  end;

  FModelSelect.disabled := FState.Busy;
  FRevisionSelect.disabled := FState.Busy;
  FBtnNewChat.UpdateEnabled((not FState.Busy) and (FState.SelectedModelId <> ''));
  FBtnHistory.UpdateEnabled(not FState.Busy);
  FBtnLoadMoreTurns.UpdateEnabled(not FState.Busy);
  FBtnSend.UpdateEnabled(not FState.Busy);
  TJSHTMLTextAreaElement(NyxEl(FComposerInput)).readOnly := FState.Busy;
end;

procedure TMuseBrowserUi.RenderHistoryList;
var
  I: Integer;
  LGrouped: TBrowserGroupedBranches;

  procedure AppendBranchItem(const AEntry: TBrowserGroupedBranch);
  var
    LActions: TJSElement;
    LArchiveBtn: TJSHTMLButtonElement;
    LBranch: TBrowserBranchInfo;
    LCard: TJSElement;
    LClass: String;
    LDelBtn: TJSHTMLButtonElement;
    LRenameBtn: TJSHTMLButtonElement;
    LResumeBtn: TJSHTMLButtonElement;
    LSub: String;
    LTitle: String;

    procedure OnResume(AEvent: TJSEvent);
    begin
      if AEvent <> nil then
      begin
        AEvent.preventDefault;
      end;
      LoadBranchTranscript(LBranch);
    end;

    procedure OnRename(AEvent: TJSEvent);
    begin
      if AEvent <> nil then
      begin
        AEvent.preventDefault;
      end;
      OpenRenameModal(LBranch);
    end;

    procedure OnArchive(AEvent: TJSEvent);
    begin
      if AEvent <> nil then
      begin
        AEvent.preventDefault;
      end;
      ToggleArchiveBranch(LBranch);
    end;

    procedure OnDelete(AEvent: TJSEvent);
    begin
      if AEvent <> nil then
      begin
        AEvent.preventDefault;
      end;
      OpenDeleteModal(LBranch);
    end;

  begin
    LBranch := AEntry.Branch;
    LClass := 'muse-branch-card';
    if AEntry.IsChild then
    begin
      LClass := LClass + ' muse-branch-card-child';
    end;
    if LBranch.BranchId = FState.ActiveBranch.BranchId then
    begin
      LClass := LClass + ' muse-branch-card-active';
    end;
    LCard := CreateTag('div', LClass);

    LTitle := LBranch.Title;
    if LTitle = '' then
    begin
      LTitle := LBranch.BranchId;
    end;
    if LBranch.Archived then
    begin
      LTitle := LTitle + ' [Archived]';
    end;
    LCard.appendChild(CreateTextTag('p', 'muse-branch-title', LTitle));

    LSub := LBranch.ModelId + '@' + LBranch.RevisionId + ' · ' +
      LBranch.BranchId;
    if LBranch.ParentBranchId <> '' then
    begin
      LSub := LSub + ' ← ' + LBranch.ParentBranchId;
    end;
    LCard.appendChild(CreateTextTag('p', 'muse-branch-sub', LSub));

    LActions := CreateTag('div', 'muse-branch-actions');
    LResumeBtn := CreateDomButton('Resume',
      'muse-btn muse-btn-sm muse-btn-primary');
    LResumeBtn.addEventListener('click', @OnResume);

    LRenameBtn := CreateDomButton('Rename', 'muse-btn muse-btn-sm');
    LRenameBtn.addEventListener('click', @OnRename);

    if LBranch.Archived then
    begin
      LArchiveBtn := CreateDomButton('Restore', 'muse-btn muse-btn-sm');
    end
    else
    begin
      LArchiveBtn := CreateDomButton('Archive', 'muse-btn muse-btn-sm');
    end;
    LArchiveBtn.addEventListener('click', @OnArchive);

    LDelBtn := CreateDomButton('Delete',
      'muse-btn muse-btn-sm muse-btn-danger');
    LDelBtn.addEventListener('click', @OnDelete);

    LActions.appendChild(LResumeBtn);
    LActions.appendChild(LRenameBtn);
    LActions.appendChild(LArchiveBtn);
    LActions.appendChild(LDelBtn);
    LCard.appendChild(LActions);
    FHistoryListHost.appendChild(LCard);
  end;

begin
  ClearDomChildren(FHistoryListHost);
  LGrouped := FState.GroupedBranches;
  if Length(LGrouped) = 0 then
  begin
    FHistoryListHost.appendChild(CreateTextTag('p', 'muse-muted',
      'No saved conversations match your filter.'));
    Exit;
  end;
  for I := 0 to Length(LGrouped) - 1 do
  begin
    AppendBranchItem(LGrouped[I]);
  end;
end;

procedure TMuseBrowserUi.RenderAdminWorkspace;
var
  LNav: TJSElement;
  LTabBar: TJSElement;

  procedure AddTabBtn(const AKey, ALabel: String);
  var
    LBtn: TJSHTMLButtonElement;
    LClass: String;

    procedure OnClick(AEvent: TJSEvent);
    begin
      if AEvent <> nil then
      begin
        AEvent.preventDefault;
      end;
      SelectAdminTab(AKey);
    end;

  begin
    if FState.AdminTab = AKey then
    begin
      LClass := 'muse-btn muse-btn-primary';
    end
    else
    begin
      LClass := 'muse-btn';
    end;
    LBtn := CreateDomButton(ALabel, LClass);
    LBtn.addEventListener('click', @OnClick);
    LTabBar.appendChild(LBtn);
  end;

begin
  if (not FState.IsAdmin) or (not FAdminWorkspaceMounted) then
  begin
    Exit;
  end;
  ClearDomChildren(FAdminContentHost);

  LNav := CreateTag('div', 'muse-admin-nav');
  LTabBar := CreateTag('div', 'muse-tab-bar');
  AddTabBtn('accounts', 'Accounts');
  AddTabBtn('collections', 'Collections');
  AddTabBtn('themis', 'Themis');
  AddTabBtn('jobs', 'Learning Jobs');
  AddTabBtn('releases', 'Releases');
  AddTabBtn('compare', 'Compare Runs');
  LNav.appendChild(LTabBar);
  LNav.appendChild(CreateTextTag('p', 'muse-muted',
    'Administrator workspace · isolated from private user conversations'));
  FAdminContentHost.appendChild(LNav);

  if FState.AdminTab = 'collections' then
  begin
    RenderAdminCollectionsTab(FAdminContentHost);
  end
  else if FState.AdminTab = 'jobs' then
  begin
    RenderAdminJobsTab(FAdminContentHost);
  end
  else if FState.AdminTab = 'themis' then
  begin
    RenderAdminThemisTab(FAdminContentHost);
  end
  else if FState.AdminTab = 'releases' then
  begin
    RenderAdminReleasesTab(FAdminContentHost);
  end
  else if FState.AdminTab = 'compare' then
  begin
    if FRunViewer = nil then
    begin
      FRunViewer := TRunViewer.Create;
    end;
    FRunViewer.Mount(FAdminContentHost);
  end
  else
  begin
    RenderAdminAccountsTab(FAdminContentHost);
  end;
end;

procedure TMuseBrowserUi.RenderAdminAccountsTab(const AHost: TJSElement);
var
  I: Integer;
  LCreateBtn: TJSHTMLButtonElement;
  LCreateCard: TJSElement;
  LCreateGrid: TJSElement;
  LListCard: TJSElement;
  LListHead: TJSElement;
  LModelArgo: TJSHTMLInputElement;
  LModelBtn: TJSHTMLButtonElement;
  LModelCard: TJSElement;
  LModelGrid: TJSElement;
  LModelId: TJSHTMLInputElement;
  LModelMgr: TJSHTMLInputElement;
  LNewPass: TJSHTMLInputElement;
  LNewRole: TJSHTMLSelectElement;
  LNewUser: TJSHTMLInputElement;
  LRefreshBtn: TJSHTMLButtonElement;
  LRoles: TStringListArray;
  LTable: TJSElement;
  LTbody: TJSElement;
  LThead: TJSElement;
  LTr: TJSElement;
  LWrap: TJSElement;

  procedure OnCreateAccount(AEvent: TJSEvent);

    procedure Done(const AOk: Boolean; const AStatus, AError: String;
      const AAccount: TBrowserAccount);
    begin
      if AOk then
      begin
        SetAdminNotice('Created account ' + AAccount.Username + ' (' +
          AAccount.Role + ').', False);
        RefreshAdminAccounts;
      end
      else
      begin
        SetAdminNotice('Create account failed [' + AStatus + ']: ' + AError,
          True);
      end;
    end;

  begin
    if AEvent <> nil then
    begin
      AEvent.preventDefault;
    end;
    FApi.CreateAccount(FState.SessionToken, Trim(LNewUser.value),
      LNewPass.value, LNewRole.value, @Done);
  end;

  procedure OnRegisterModel(AEvent: TJSEvent);

    procedure Done(const AOk: Boolean; const AStatus, AError: String);
    begin
      if AOk then
      begin
        SetAdminNotice('Registered model ' + Trim(LModelId.value) + '.', False);
        RefreshModelsAndBranches;
      end
      else
      begin
        SetAdminNotice('Register model failed [' + AStatus + ']: ' + AError,
          True);
      end;
    end;

  begin
    if AEvent <> nil then
    begin
      AEvent.preventDefault;
    end;
    FApi.RegisterModel(FState.SessionToken, Trim(LModelId.value),
      Trim(LModelMgr.value), Trim(LModelArgo.value), @Done);
  end;

  procedure OnRefresh(AEvent: TJSEvent);
  begin
    if AEvent <> nil then
    begin
      AEvent.preventDefault;
    end;
    RefreshAdminAccounts;
  end;

  procedure AddAccountRow(const AAcc: TBrowserAccount);
  var
    LActCell: TJSElement;
    LActRow: TJSElement;
    LBtnEnable: TJSHTMLButtonElement;
    LBtnReset: TJSHTMLButtonElement;
    LBtnRole: TJSHTMLButtonElement;
    LPassword: TJSHTMLInputElement;
    LRow: TJSElement;

    procedure OnResetPwd(AEvent: TJSEvent);
    var
      LNewPwd: String;

      procedure Done(const AOk: Boolean; const AStatus, AError: String);
      begin
        if AOk then
        begin
          SetAdminNotice('Password reset for ' + AAcc.Username +
            ' (prior sessions invalidated).', False);
          RefreshAdminAccounts;
        end
        else
        begin
          SetAdminNotice('Reset password failed [' + AStatus + ']: ' + AError,
            True);
        end;
      end;

    begin
      if AEvent <> nil then
      begin
        AEvent.preventDefault;
      end;
      if LPassword.classList.contains('muse-hidden') then
      begin
        SetHidden(LPassword, False);
        LBtnReset.textContent := 'Apply password';
        LPassword.focus;
        Exit;
      end;
      LNewPwd := LPassword.value;
      LPassword.value := '';
      SetHidden(LPassword, True);
      LBtnReset.textContent := 'Reset Password';
      if LNewPwd <> '' then
      begin
        FApi.ResetPassword(FState.SessionToken, AAcc.Username, LNewPwd, @Done);
      end;
    end;

    procedure OnToggleRole(AEvent: TJSEvent);
    var
      LTargetRole: String;

      procedure Done(const AOk: Boolean; const AStatus, AError: String);
      begin
        if AOk then
        begin
          SetAdminNotice('Updated role for ' + AAcc.Username + ' to ' +
            LTargetRole + '.', False);
          RefreshAdminAccounts;
        end
        else
        begin
          SetAdminNotice('Role change failed [' + AStatus + ']: ' + AError,
            True);
        end;
      end;

    begin
      if AEvent <> nil then
      begin
        AEvent.preventDefault;
      end;
      if AAcc.Role = 'admin' then
      begin
        LTargetRole := 'user';
      end
      else
      begin
        LTargetRole := 'admin';
      end;
      FApi.SetAccountRole(FState.SessionToken, AAcc.Username, LTargetRole,
        @Done);
    end;

    procedure OnToggleEnabled(AEvent: TJSEvent);
    var
      LTargetEnabled: Boolean;

      procedure Done(const AOk: Boolean; const AStatus, AError: String);
      begin
        if AOk then
        begin
          SetAdminNotice('Updated enabled status for ' + AAcc.Username + '.',
            False);
          RefreshAdminAccounts;
        end
        else
        begin
          SetAdminNotice('Update enabled failed [' + AStatus + ']: ' + AError,
            True);
        end;
      end;

    begin
      if AEvent <> nil then
      begin
        AEvent.preventDefault;
      end;
      LTargetEnabled := not AAcc.Enabled;
      FApi.SetAccountEnabled(FState.SessionToken, AAcc.Username,
        LTargetEnabled, @Done);
    end;

  begin
    LRow := CreateTag('tr', '');
    LRow.appendChild(CreateTextTag('td', 'muse-mono', IntToStr(AAcc.Id)));
    LRow.appendChild(CreateTextTag('td', '', AAcc.Username));
    LRow.appendChild(CreateTextTag('td', '', AAcc.Role));
    if AAcc.Enabled then
    begin
      LRow.appendChild(CreateTextTag('td', '', 'Enabled'));
    end
    else
    begin
      LRow.appendChild(CreateTextTag('td', '', 'Disabled'));
    end;
    LRow.appendChild(CreateTextTag('td', 'muse-mono',
      IntToStr(AAcc.SessionEpoch)));

    LActCell := CreateTag('td', '');
    LActRow := CreateTag('div', 'muse-row');
    LBtnReset := CreateDomButton('Reset Password', 'muse-btn muse-btn-sm');
    LBtnReset.addEventListener('click', @OnResetPwd);
    if AAcc.Role = 'admin' then
    begin
      LBtnRole := CreateDomButton('Make User', 'muse-btn muse-btn-sm');
    end
    else
    begin
      LBtnRole := CreateDomButton('Make Admin', 'muse-btn muse-btn-sm');
    end;
    LBtnRole.addEventListener('click', @OnToggleRole);
    if AAcc.Enabled then
    begin
      LBtnEnable := CreateDomButton('Disable',
        'muse-btn muse-btn-sm muse-btn-danger');
    end
    else
    begin
      LBtnEnable := CreateDomButton('Enable', 'muse-btn muse-btn-sm');
    end;
    LBtnEnable.addEventListener('click', @OnToggleEnabled);
    LPassword := TJSHTMLInputElement(document.createElement('input'));
    LPassword.className := 'muse-input muse-hidden';
    LPassword.setAttribute('type', 'password');
    LPassword.setAttribute('autocomplete', 'new-password');
    LPassword.setAttribute('aria-label', 'New password for ' + AAcc.Username);
    LPassword.placeholder := 'Leave blank to cancel';
    LActRow.appendChild(LPassword);
    LActRow.appendChild(LBtnReset);
    LActRow.appendChild(LBtnRole);
    LActRow.appendChild(LBtnEnable);
    LActCell.appendChild(LActRow);
    LRow.appendChild(LActCell);
    LTbody.appendChild(LRow);
  end;

begin
  { Accounts table }
  LListCard := CreateTag('div', 'muse-card');
  LListHead := CreateTag('div', 'muse-row');
  LListHead.appendChild(CreateTextTag('h3', 'muse-card-title', 'Accounts'));
  LRefreshBtn := CreateDomButton('Refresh', 'muse-btn muse-btn-sm');
  LRefreshBtn.addEventListener('click', @OnRefresh);
  LListHead.appendChild(LRefreshBtn);
  LListCard.appendChild(LListHead);

  LWrap := CreateTag('div', 'muse-table-wrap');
  LTable := CreateTag('table', 'muse-table');
  LThead := CreateTag('thead', '');
  LTr := CreateTag('tr', '');
  LTr.appendChild(CreateTextTag('th', '', 'ID'));
  LTr.appendChild(CreateTextTag('th', '', 'Username'));
  LTr.appendChild(CreateTextTag('th', '', 'Role'));
  LTr.appendChild(CreateTextTag('th', '', 'State'));
  LTr.appendChild(CreateTextTag('th', '', 'Epoch'));
  LTr.appendChild(CreateTextTag('th', '', 'Actions'));
  LThead.appendChild(LTr);
  LTable.appendChild(LThead);
  LTbody := CreateTag('tbody', '');
  for I := 0 to Length(FState.AdminAccounts) - 1 do
  begin
    AddAccountRow(FState.AdminAccounts[I]);
  end;
  LTable.appendChild(LTbody);
  LWrap.appendChild(LTable);
  LListCard.appendChild(LWrap);
  AHost.appendChild(LListCard);

  { Create Account form }
  LCreateCard := CreateTag('div', 'muse-card');
  LCreateCard.appendChild(CreateTextTag('h3', 'muse-card-title',
    'Create Account'));
  LCreateGrid := CreateTag('div', 'muse-form-grid');
  LNewUser := TJSHTMLInputElement(document.createElement('input'));
  LNewUser.className := 'muse-input';
  LNewUser.placeholder := 'Username';
  LNewPass := TJSHTMLInputElement(document.createElement('input'));
  LNewPass.className := 'muse-input';
  LNewPass.setAttribute('type', 'password');
  LNewPass.placeholder := 'Initial password';
  LNewRole := CreateSelect('muse-select');
  SetLength(LRoles, 2);
  LRoles[0] := 'user';
  LRoles[1] := 'admin';
  PopulateSelect(LNewRole, LRoles, 'user');
  LCreateBtn := CreateDomButton('Create Account', 'muse-btn muse-btn-primary');
  LCreateBtn.addEventListener('click', @OnCreateAccount);
  LCreateGrid.appendChild(LNewUser);
  LCreateGrid.appendChild(LNewPass);
  LCreateGrid.appendChild(LNewRole);
  LCreateGrid.appendChild(LCreateBtn);
  LCreateCard.appendChild(LCreateGrid);
  AHost.appendChild(LCreateCard);

  { Register local model form }
  LModelCard := CreateTag('div', 'muse-card');
  LModelCard.appendChild(CreateTextTag('h3', 'muse-card-title',
    'Register Local Model (Server-Side Paths)'));
  LModelGrid := CreateTag('div', 'muse-form-grid');
  LModelId := TJSHTMLInputElement(document.createElement('input'));
  LModelId.className := 'muse-input';
  LModelId.placeholder := 'model_id';
  LModelMgr := TJSHTMLInputElement(document.createElement('input'));
  LModelMgr.className := 'muse-input';
  LModelMgr.placeholder := 'manager_root (optional)';
  LModelArgo := TJSHTMLInputElement(document.createElement('input'));
  LModelArgo.className := 'muse-input';
  LModelArgo.placeholder := 'argo_root';
  LModelBtn := CreateDomButton('Register Model', 'muse-btn');
  LModelBtn.addEventListener('click', @OnRegisterModel);
  LModelGrid.appendChild(LModelId);
  LModelGrid.appendChild(LModelMgr);
  LModelGrid.appendChild(LModelArgo);
  LModelGrid.appendChild(LModelBtn);
  LModelCard.appendChild(LModelGrid);
  AHost.appendChild(LModelCard);
end;

procedure TMuseBrowserUi.RenderAdminCollectionsTab(const AHost: TJSElement);
var
  I: Integer;
  LActiveCol: TBrowserCollectionInfo;
  LBaseRevInput: TJSHTMLInputElement;
  LBtnCreateCol: TJSHTMLButtonElement;
  LBtnDiff: TJSHTMLButtonElement;
  LBtnFreeze: TJSHTMLButtonElement;
  LBtnRefresh: TJSHTMLButtonElement;
  LBtnUpload: TJSHTMLButtonElement;
  LChunkInput: TJSHTMLInputElement;
  LColCard: TJSElement;
  LColGrid: TJSElement;
  LColIds: TStringListArray;
  LColNameInput: TJSHTMLInputElement;
  LColSel: TJSHTMLSelectElement;
  LContribInput: TJSHTMLInputElement;
  LDiffCard: TJSElement;
  LDiffGrid: TJSElement;
  LDiffTbl: TJSElement;
  LDiffTbody: TJSElement;
  LDiffThead: TJSElement;
  LDiffTr: TJSElement;
  LFileInput: TJSHTMLInputElement;
  LHasActive: Boolean;
  LModelNames: TStringListArray;
  LModelSel: TJSHTMLSelectElement;
  LResChk: TJSHTMLInputElement;
  LResLbl: TJSElement;
  LRow: TJSElement;
  LSrcCard: TJSElement;
  LSrcTbl: TJSElement;
  LSrcTbody: TJSElement;
  LSrcThead: TJSElement;
  LSrcTr: TJSElement;
  LUpCard: TJSElement;
  LUpGrid: TJSElement;

  procedure OnModelChange(AEvent: TJSEvent);
  begin
    if AEvent = nil then
    begin
      { Keep parameter referenced. }
    end;
    FState.AdminModelId := LModelSel.value;
    FLastUploadStatus := '';
    RenderAdminWorkspace;
    RefreshAdminCollections;
  end;

  procedure OnColSelectChange(AEvent: TJSEvent);
  begin
    if AEvent = nil then
    begin
      { Keep parameter referenced. }
    end;
    FState.SelectedCollectionId := LColSel.value;
    RenderAdminWorkspace;
  end;

  procedure OnRefresh(AEvent: TJSEvent);
  begin
    if AEvent <> nil then
    begin
      AEvent.preventDefault;
    end;
    RefreshAdminCollections;
  end;

  procedure OnCreateCollection(AEvent: TJSEvent);

    procedure Done(const AOk: Boolean; const AStatus, AError: String;
      const ACol: TBrowserCollectionInfo);
    begin
      if AOk then
      begin
        if ACol.ModelId <> FState.AdminModelId then
        begin
          Exit;
        end;
        FState.SelectedCollectionId := ACol.CollectionId;
        SetAdminNotice('Created collection ' + ACol.CollectionId + '.', False);
        RefreshAdminCollections;
      end
      else
      begin
        SetAdminNotice('Create collection failed [' + AStatus + ']: ' + AError,
          True);
      end;
    end;

  begin
    if AEvent <> nil then
    begin
      AEvent.preventDefault;
    end;
    FApi.CreateCollection(FState.SessionToken, LModelSel.value,
      Trim(LColNameInput.value), @Done);
  end;

  procedure OnUploadClick(AEvent: TJSEvent);
  var
    LChunkSize: Integer;
    LFile: TJSFile;
  begin
    if AEvent <> nil then
    begin
      AEvent.preventDefault;
    end;
    if FState.SelectedCollectionId = '' then
    begin
      SetAdminNotice('Create or select a collection first.', True);
      Exit;
    end;
    if (LFileInput.files = nil) or (LFileInput.files.length < 1) then
    begin
      SetAdminNotice('Choose a file to upload (including 0-byte or binary).',
        True);
      Exit;
    end;
    LFile := LFileInput.files[0];
    LChunkSize := StrToIntDef(Trim(LChunkInput.value), CDefaultChunkBytes);
    if LChunkSize < 1 then
    begin
      LChunkSize := CDefaultChunkBytes;
    end;
    StartChunkedFileUpload(FState.SelectedCollectionId,
      Trim(LContribInput.value), LChunkSize, LResChk.checked, LFile);
  end;

  procedure OnDiffClick(AEvent: TJSEvent);
  var
    LCollectionId: String;

    procedure Done(const AOk: Boolean; const AStatus, AError: String;
      const ADiff: TBrowserCollectionDiff);
    begin
      if FState.SelectedCollectionId <> LCollectionId then
      begin
        Exit;
      end;
      if AOk then
      begin
        FState.SetDiff(ADiff);
        SetAdminNotice('Diff computed against base revision "' +
          ADiff.BaseRevision + '".', False);
        RenderAdminWorkspace;
      end
      else
      begin
        SetAdminNotice('Diff failed [' + AStatus + ']: ' + AError, True);
      end;
    end;

  begin
    if AEvent <> nil then
    begin
      AEvent.preventDefault;
    end;
    if FState.SelectedCollectionId = '' then
    begin
      SetAdminNotice('Select a collection first.', True);
      Exit;
    end;
    LCollectionId := FState.SelectedCollectionId;
    FApi.DiffCollection(FState.SessionToken, LCollectionId,
      Trim(LBaseRevInput.value), @Done);
  end;

  procedure OnFreezeClick(AEvent: TJSEvent);
  var
    LCollectionId: String;

    procedure Done(const AOk: Boolean; const AStatus, AError: String;
      const ASel: TBrowserSelectionInfo);
    begin
      if FState.SelectedCollectionId <> LCollectionId then
      begin
        Exit;
      end;
      if AOk then
      begin
        FState.SetSelection(ASel);
        { A fresh immutable input gets a fresh job identity. }
        FJobDraftModel := ASel.ModelId;
        FJobDraftSelection := ASel.SelectionId;
        FJobDraftBase := ASel.BaseRevision;
        FJobDraftTarget := '';
        FLastJobRequestId := '';
        SetAdminNotice('Frozen immutable selection ' + ASel.SelectionId +
          ' (' + IntToStr(ASel.ItemCount) + ' items, ' +
          FormatByteCount(ASel.TotalBytes) +
          '). No learning job was started.', False);
        RenderAdminWorkspace;
      end
      else
      begin
        SetAdminNotice('Freeze selection failed [' + AStatus + ']: ' + AError,
          True);
      end;
    end;

  begin
    if AEvent <> nil then
    begin
      AEvent.preventDefault;
    end;
    if FState.SelectedCollectionId = '' then
    begin
      SetAdminNotice('Select a collection first.', True);
      Exit;
    end;
    LCollectionId := FState.SelectedCollectionId;
    FApi.FreezeSelection(FState.SessionToken, LCollectionId,
      Trim(LBaseRevInput.value), @Done);
  end;

  procedure AddSourceRow(const AItem: TBrowserSourceItem);
  var
    LBtnRem: TJSHTMLButtonElement;
    LR: TJSElement;
    LTd: TJSElement;

    procedure OnRemove(AEvent: TJSEvent);

      procedure Done(const AOk: Boolean; const AStatus, AError: String);
      begin
        if AOk then
        begin
          SetAdminNotice('Removed source ' + AItem.DisplayName + '.', False);
          RefreshAdminCollections;
        end
        else
        begin
          SetAdminNotice('Remove failed [' + AStatus + ']: ' + AError, True);
        end;
      end;

    begin
      if AEvent <> nil then
      begin
        AEvent.preventDefault;
      end;
      if LActiveCol.CollectionId <> FState.SelectedCollectionId then
      begin
        Exit;
      end;
      FApi.RemoveCollectionSource(FState.SessionToken,
        LActiveCol.CollectionId, AItem.ItemId, AItem.ContributionId, @Done);
    end;

  begin
    LR := CreateTag('tr', '');
    LR.appendChild(CreateTextTag('td', '', AItem.DisplayName));
    LR.appendChild(CreateTextTag('td', 'muse-mono', AItem.ContributionId));
    LR.appendChild(CreateTextTag('td', 'muse-mono', AItem.ContentId));
    LR.appendChild(CreateTextTag('td', 'muse-mono',
      IntToStr(AItem.ByteLength)));
    if AItem.ReservedForEval then
    begin
      LR.appendChild(CreateTextTag('td', '', 'Reserved (Eval)'));
    end
    else
    begin
      LR.appendChild(CreateTextTag('td', '', 'Trainable'));
    end;
    LTd := CreateTag('td', '');
    LBtnRem := CreateDomButton('Remove',
      'muse-btn muse-btn-sm muse-btn-danger');
    LBtnRem.addEventListener('click', @OnRemove);
    LTd.appendChild(LBtnRem);
    LR.appendChild(LTd);
    LSrcTbody.appendChild(LR);
  end;

begin
  LColCard := CreateTag('div', 'muse-card');
  LColCard.appendChild(CreateTextTag('h3', 'muse-card-title',
    'Source Collections (Isolated From Private Chat History)'));

  LColGrid := CreateTag('div', 'muse-form-grid');
  SetLength(LModelNames, Length(FState.Models));
  for I := 0 to Length(FState.Models) - 1 do
  begin
    LModelNames[I] := FState.Models[I].ModelId;
  end;
  LModelSel := CreateSelect('muse-select');
  PopulateSelect(LModelSel, LModelNames, FState.AdminModelId);
  LModelSel.addEventListener('change', @OnModelChange);

  LColNameInput := TJSHTMLInputElement(document.createElement('input'));
  LColNameInput.className := 'muse-input';
  LColNameInput.placeholder := 'New collection name';
  LBtnCreateCol := CreateDomButton('Create Collection',
    'muse-btn muse-btn-primary');
  LBtnCreateCol.addEventListener('click', @OnCreateCollection);

  LBtnRefresh := CreateDomButton('Refresh', 'muse-btn');
  LBtnRefresh.addEventListener('click', @OnRefresh);

  LColGrid.appendChild(LModelSel);
  LColGrid.appendChild(LColNameInput);
  LColGrid.appendChild(LBtnCreateCol);
  LColGrid.appendChild(LBtnRefresh);
  LColCard.appendChild(LColGrid);

  SetLength(LColIds, Length(FState.Collections));
  LHasActive := False;
  LActiveCol := Default(TBrowserCollectionInfo);
  for I := 0 to Length(FState.Collections) - 1 do
  begin
    LColIds[I] := FState.Collections[I].CollectionId;
    if FState.Collections[I].CollectionId = FState.SelectedCollectionId then
    begin
      LActiveCol := FState.Collections[I];
      LHasActive := True;
    end;
  end;
  LColSel := CreateSelect('muse-select');
  PopulateSelect(LColSel, LColIds, FState.SelectedCollectionId);
  LColSel.addEventListener('change', @OnColSelectChange);
  LColCard.appendChild(CreateTextTag('p', 'muse-label', 'Active collection'));
  LColCard.appendChild(LColSel);
  AHost.appendChild(LColCard);

  { Chunked Binary Upload Card }
  LUpCard := CreateTag('div', 'muse-card');
  LUpCard.appendChild(CreateTextTag('h3', 'muse-card-title',
    'Chunked Binary Source Upload (Exact Bytes · 0-Byte & NUL Safe)'));
  LUpGrid := CreateTag('div', 'muse-form-grid');
  LFileInput := TJSHTMLInputElement(document.createElement('input'));
  LFileInput.setAttribute('type', 'file');
  LFileInput.className := 'muse-input';
  LContribInput := TJSHTMLInputElement(document.createElement('input'));
  LContribInput.className := 'muse-input';
  LContribInput.placeholder := 'contribution_id (optional)';
  LChunkInput := TJSHTMLInputElement(document.createElement('input'));
  LChunkInput.className := 'muse-input';
  LChunkInput.value := IntToStr(CDefaultChunkBytes);
  LChunkInput.placeholder := 'Chunk bytes';
  LResLbl := CreateTag('label', 'muse-checkbox-wrap');
  LResChk := TJSHTMLInputElement(document.createElement('input'));
  LResChk.setAttribute('type', 'checkbox');
  LResLbl.appendChild(LResChk);
  LResLbl.appendChild(CreateTextTag('span', '', 'Reserved for eval'));
  LBtnUpload := CreateDomButton('Upload Chunks', 'muse-btn muse-btn-primary');
  LBtnUpload.addEventListener('click', @OnUploadClick);

  LUpGrid.appendChild(LFileInput);
  LUpGrid.appendChild(LContribInput);
  LUpGrid.appendChild(LChunkInput);
  LUpGrid.appendChild(LResLbl);
  LUpGrid.appendChild(LBtnUpload);
  LUpCard.appendChild(LUpGrid);
  if FLastUploadStatus <> '' then
  begin
    LUpCard.appendChild(CreateTextTag('p', 'muse-muted', FLastUploadStatus));
  end;
  AHost.appendChild(LUpCard);

  { Sources in Active Collection }
  LSrcCard := CreateTag('div', 'muse-card');
  LSrcCard.appendChild(CreateTextTag('h3', 'muse-card-title',
    'Collection Sources'));
  if LHasActive and (Length(LActiveCol.Items) > 0) then
  begin
    LSrcTbl := CreateTag('table', 'muse-table');
    LSrcThead := CreateTag('thead', '');
    LSrcTr := CreateTag('tr', '');
    LSrcTr.appendChild(CreateTextTag('th', '', 'Display Name'));
    LSrcTr.appendChild(CreateTextTag('th', '', 'Contribution ID'));
    LSrcTr.appendChild(CreateTextTag('th', '', 'Content SHA-256'));
    LSrcTr.appendChild(CreateTextTag('th', '', 'Bytes'));
    LSrcTr.appendChild(CreateTextTag('th', '', 'Eval Flag'));
    LSrcTr.appendChild(CreateTextTag('th', '', 'Action'));
    LSrcThead.appendChild(LSrcTr);
    LSrcTbl.appendChild(LSrcThead);
    LSrcTbody := CreateTag('tbody', '');
    for I := 0 to Length(LActiveCol.Items) - 1 do
    begin
      AddSourceRow(LActiveCol.Items[I]);
    end;
    LSrcTbl.appendChild(LSrcTbody);
    LSrcCard.appendChild(LSrcTbl);
  end
  else
  begin
    LSrcCard.appendChild(CreateTextTag('p', 'muse-muted',
      'No sources uploaded to this collection yet.'));
  end;
  AHost.appendChild(LSrcCard);

  { Diff & Freeze Selection Card }
  LDiffCard := CreateTag('div', 'muse-card');
  LDiffCard.appendChild(CreateTextTag('h3', 'muse-card-title',
    'Diff Against Base Revision & Freeze Immutable Selection'));
  LDiffGrid := CreateTag('div', 'muse-form-grid');
  LBaseRevInput := TJSHTMLInputElement(document.createElement('input'));
  LBaseRevInput.className := 'muse-input';
  LBaseRevInput.placeholder := 'Base revision (optional)';
  if FState.HasDiff then
  begin
    LBaseRevInput.value := FState.LastDiff.BaseRevision;
  end
  else if FState.HasSelection then
  begin
    LBaseRevInput.value := FState.LastSelection.BaseRevision;
  end;
  LBtnDiff := CreateDomButton('Compare Diff', 'muse-btn');
  LBtnDiff.addEventListener('click', @OnDiffClick);
  LBtnFreeze := CreateDomButton('Freeze Selection (No Learning)',
    'muse-btn muse-btn-primary');
  LBtnFreeze.addEventListener('click', @OnFreezeClick);
  LDiffGrid.appendChild(LBaseRevInput);
  LDiffGrid.appendChild(LBtnDiff);
  LDiffGrid.appendChild(LBtnFreeze);
  LDiffCard.appendChild(LDiffGrid);

  if FState.HasSelection then
  begin
    LDiffCard.appendChild(CreateTextTag('div', 'muse-banner muse-banner-ok',
      'Frozen selection_id: ' + FState.LastSelection.SelectionId +
      ' · items: ' + IntToStr(FState.LastSelection.ItemCount) +
      ' · bytes: ' + IntToStr(FState.LastSelection.TotalBytes) +
      ' · base: ' + FState.LastSelection.BaseRevision));
  end;

  if FState.HasDiff then
  begin
    LDiffCard.appendChild(CreateTextTag('p', 'muse-muted',
      'Selected: ' + IntToStr(FState.LastDiff.SelectedCount) + ' (' +
      FormatByteCount(FState.LastDiff.SelectedBytes) + ') · new=' +
      IntToStr(FState.LastDiff.NewCount) + ' unchanged=' +
      IntToStr(FState.LastDiff.UnchangedCount) + ' duplicate=' +
      IntToStr(FState.LastDiff.DuplicateCount) + ' replaced=' +
      IntToStr(FState.LastDiff.ReplacedCount) + ' removed=' +
      IntToStr(FState.LastDiff.RemovedCount) + ' reserved=' +
      IntToStr(FState.LastDiff.ReservedCount)));
    if Length(FState.LastDiff.Entries) > 0 then
    begin
      LDiffTbl := CreateTag('table', 'muse-table');
      LDiffThead := CreateTag('thead', '');
      LDiffTr := CreateTag('tr', '');
      LDiffTr.appendChild(CreateTextTag('th', '', 'Classification'));
      LDiffTr.appendChild(CreateTextTag('th', '', 'Display Name'));
      LDiffTr.appendChild(CreateTextTag('th', '', 'Contribution ID'));
      LDiffTr.appendChild(CreateTextTag('th', '', 'Content ID'));
      LDiffTr.appendChild(CreateTextTag('th', '', 'Bytes'));
      LDiffThead.appendChild(LDiffTr);
      LDiffTbl.appendChild(LDiffThead);
      LDiffTbody := CreateTag('tbody', '');
      for I := 0 to Length(FState.LastDiff.Entries) - 1 do
      begin
        LRow := CreateTag('tr', '');
        LRow.appendChild(CreateTextTag('td', 'muse-mono',
          FState.LastDiff.Entries[I].Classification));
        LRow.appendChild(CreateTextTag('td', '',
          FState.LastDiff.Entries[I].DisplayName));
        LRow.appendChild(CreateTextTag('td', 'muse-mono',
          FState.LastDiff.Entries[I].ContributionId));
        LRow.appendChild(CreateTextTag('td', 'muse-mono',
          FState.LastDiff.Entries[I].ContentId));
        LRow.appendChild(CreateTextTag('td', 'muse-mono',
          IntToStr(FState.LastDiff.Entries[I].ByteLength)));
        LDiffTbody.appendChild(LRow);
      end;
      LDiffTbl.appendChild(LDiffTbody);
      LDiffCard.appendChild(LDiffTbl);
    end;
  end;
  AHost.appendChild(LDiffCard);
end;

procedure TMuseBrowserUi.RenderAdminThemisTab(const AHost: TJSElement);
var
  I: Integer;
  J: Integer;
  LActiveCollection: TBrowserCollectionInfo;
  LBitsInput: TJSHTMLInputElement;
  LBytesInput: TJSHTMLInputElement;
  LCollectionIds: TStringListArray;
  LCollectionSelect: TJSHTMLSelectElement;
  LContributionIds: TStringListArray;
  LContributionSelect: TJSHTMLSelectElement;
  LExamplesCheck: TJSHTMLInputElement;
  LExamplesLabel: TJSElement;
  LHasCollection: Boolean;
  LHasContribution: Boolean;
  LLearnBytesInput: TJSHTMLInputElement;
  LModelIds: TStringListArray;
  LModelSelect: TJSHTMLSelectElement;
  LPairsInput: TJSHTMLInputElement;
  LProfileInput: TJSHTMLInputElement;
  LStartLearn: TJSHTMLButtonElement;
  LStartPretrain: TJSHTMLButtonElement;
  LInspectProfile: TJSHTMLButtonElement;
  LJobInput: TJSHTMLInputElement;
  LPollJob: TJSHTMLButtonElement;
  LCard: TJSElement;
  LGrid: TJSElement;
  LTable: TJSElement;
  LTBody: TJSElement;
  LTHead: TJSElement;
  LRow: TJSElement;
  LSourceBytes: NativeInt;
  LSourceName: String;

  function Labeled(const ALabel: String; const AControl: TJSElement): TJSElement;
  begin
    Result := CreateTag('label', 'muse-field');
    Result.appendChild(CreateTextTag('span', 'muse-label', ALabel));
    Result.appendChild(AControl);
  end;

  procedure OnDraftInput(AEvent: TJSEvent);
  begin
    if AEvent = nil then
    begin
      Exit;
    end;
    FThemisPretrainBytes := LBytesInput.value;
    FThemisPairs := LPairsInput.value;
    FThemisLearnBytes := LLearnBytesInput.value;
    FThemisBits := LBitsInput.value;
    FThemisExamples := LExamplesCheck.checked;
    FThemisProfileId := LProfileInput.value;
    FThemisJobId := LJobInput.value;
  end;

  procedure LoadProfile(const AProfileId: String);

    procedure Done(const AOk: Boolean; const AStatus, AError: String;
      const AProfile: TBrowserThemisProfile);
    begin
      if not FState.IsAdmin or (FState.AdminTab <> 'themis') then
      begin
        Exit;
      end;
      if AOk then
      begin
        if (AProfile.ProfileId <> AProfileId) or
          (AProfile.ModelId <> FState.AdminModelId) then
        begin
          Exit;
        end;
        FThemisProfile := AProfile;
        FThemisHasProfile := True;
        FThemisProfileId := AProfile.ProfileId;
        SetAdminNotice('Loaded frozen scoring profile ' +
          AProfile.ProfileId + '.', False);
        RenderAdminWorkspace;
      end
      else
      begin
        SetAdminNotice('Profile inspection failed [' + AStatus + ']: ' +
          AError, True);
      end;
    end;

  begin
    if AProfileId = '' then
    begin
      SetAdminNotice('Enter a profile ID or finish pretraining first.', True);
      Exit;
    end;
    FApi.GetThemisProfile(FState.SessionToken, AProfileId, @Done);
  end;

  procedure AcceptJob(const AJob: TBrowserThemisJob);
  begin
    if (AJob.ModelId <> '') and (AJob.ModelId <> FState.AdminModelId) then
    begin
      Exit;
    end;
    FThemisJob := AJob;
    FThemisHasJob := AJob.JobId <> '';
    FThemisJobId := AJob.JobId;
    if AJob.ProfileId <> '' then
    begin
      FThemisProfileId := AJob.ProfileId;
    end;
    RenderAdminWorkspace;
    if (AJob.Status = 'succeeded') and (AJob.ProfileId <> '') then
    begin
      LoadProfile(AJob.ProfileId);
    end;
  end;

  procedure OnModelChange(AEvent: TJSEvent);
  begin
    if AEvent <> nil then
    begin
      AEvent.preventDefault;
    end;
    FState.AdminModelId := LModelSelect.value;
    FThemisCollectionId := '';
    FThemisContributionId := '';
    FThemisHasProfile := False;
    FThemisHasJob := False;
    FThemisJobId := '';
    FThemisProfileId := '';
    FState.SetCollections(nil);
    RenderAdminWorkspace;
    RefreshAdminCollections;
  end;

  procedure OnCollectionChange(AEvent: TJSEvent);
  begin
    if AEvent <> nil then
    begin
      AEvent.preventDefault;
    end;
    FThemisCollectionId := LCollectionSelect.value;
    FThemisContributionId := '';
    RenderAdminWorkspace;
  end;

  procedure OnContributionChange(AEvent: TJSEvent);
  begin
    if AEvent <> nil then
    begin
      AEvent.preventDefault;
    end;
    FThemisContributionId := LContributionSelect.value;
    RenderAdminWorkspace;
  end;

  procedure OnPretrain(AEvent: TJSEvent);

    procedure Done(const AOk: Boolean; const AStatus, AError: String;
      const AJob: TBrowserThemisJob);
    begin
      if not FState.IsAdmin or (FState.AdminTab <> 'themis') then
      begin
        Exit;
      end;
      if AOk then
      begin
        if AJob.ModelId <> FState.AdminModelId then
        begin
          Exit;
        end;
        SetAdminNotice('Scoring pretraining job ' + AJob.JobId +
          ' started. No model revision was promoted.', False);
        AcceptJob(AJob);
      end
      else
      begin
        SetAdminNotice('Pretraining failed [' + AStatus + ']: ' + AError,
          True);
      end;
    end;

  var
    LBytes: NativeInt;
    LPairs: NativeInt;
  begin
    if AEvent <> nil then
    begin
      AEvent.preventDefault;
    end;
    LBytes := StrToIntDef(Trim(LBytesInput.value), 0);
    LPairs := StrToIntDef(Trim(LPairsInput.value), 0);
    if (FState.AdminModelId = '') or (FThemisCollectionId = '') or
      (FThemisContributionId = '') or (LBytes < 8192) or
      (LBytes > Min(LSourceBytes, 67108864)) or (LPairs < 1) or
      (LPairs > Min(1000000, LBytes div 8)) then
    begin
      SetAdminNotice('Choose 8 KiB to 64 MiB from the source and up to one pair per eight bytes, with a maximum of one million pairs.',
        True);
      Exit;
    end;
    FThemisHasProfile := False;
    FApi.StartThemisPretrain(FState.SessionToken,
      FState.NextRequestId('themis_pretrain'), FState.AdminModelId,
      FThemisCollectionId, FThemisContributionId, LBytes, LPairs,
      FThemisExamples, @Done);
  end;

  procedure OnPoll(AEvent: TJSEvent);
  var
    LRequestedId: String;

    procedure Done(const AOk: Boolean; const AStatus, AError: String;
      const AJob: TBrowserThemisJob);
    begin
      if not FState.IsAdmin or (FState.AdminTab <> 'themis') then
      begin
        Exit;
      end;
      if (AJob.JobId <> '') and (AJob.JobId <> LRequestedId) then
      begin
        Exit;
      end;
      if AOk then
      begin
        AcceptJob(AJob);
      end
      else
      begin
        SetAdminNotice('Job refresh failed [' + AStatus + ']: ' + AError,
          True);
      end;
    end;

  begin
    if AEvent <> nil then
    begin
      AEvent.preventDefault;
    end;
    FThemisJobId := Trim(LJobInput.value);
    if FThemisJobId = '' then
    begin
      SetAdminNotice('Enter a Themis job artifact ID.', True);
      Exit;
    end;
    LRequestedId := FThemisJobId;
    FApi.GetThemisJob(FState.SessionToken, LRequestedId, @Done);
  end;

  procedure OnInspect(AEvent: TJSEvent);
  begin
    if AEvent <> nil then
    begin
      AEvent.preventDefault;
    end;
    FThemisProfileId := Trim(LProfileInput.value);
    LoadProfile(FThemisProfileId);
  end;

  procedure OnLearn(AEvent: TJSEvent);

    procedure Done(const AOk: Boolean; const AStatus, AError: String;
      const AJob: TBrowserThemisJob);
    begin
      if not FState.IsAdmin or (FState.AdminTab <> 'themis') then
      begin
        Exit;
      end;
      if AOk then
      begin
        if AJob.ModelId <> FState.AdminModelId then
        begin
          Exit;
        end;
        SetAdminNotice('Phase-two job ' + AJob.JobId +
          ' started with frozen profile ' + AJob.ProfileId +
          '. The graph remains an unpromoted artifact.', False);
        AcceptJob(AJob);
      end
      else
      begin
        SetAdminNotice('Phase two failed [' + AStatus + ']: ' + AError, True);
      end;
    end;

  var
    LBits: NativeInt;
    LBytes: NativeInt;
  begin
    if AEvent <> nil then
    begin
      AEvent.preventDefault;
    end;
    LBytes := StrToIntDef(Trim(LLearnBytesInput.value), 0);
    LBits := StrToIntDef(Trim(LBitsInput.value), 0);
    if not FThemisHasProfile or
      (FThemisProfile.ProfileId <> FThemisProfileId) or
      (FThemisProfile.ModelId <> FState.AdminModelId) or
      (FThemisCollectionId = '') or (FThemisContributionId = '') or
      (LBytes < 8192) or (LBytes > LSourceBytes) or (LBits < 12) or (LBits > 21) then
    begin
      SetAdminNotice('Inspect a matching profile and select at least 8 KiB from the source. Choose 12 to 21 index bits.',
        True);
      Exit;
    end;
    FApi.StartThemisLearning(FState.SessionToken,
      FState.NextRequestId('themis_learn'), FState.AdminModelId,
      FThemisCollectionId, FThemisContributionId, FThemisProfileId,
      LBytes, LBits, @Done);
  end;

  procedure AddStat(const AParent: TJSElement;
    const ALabel, AValue: String);
  var
    LTile: TJSElement;
  begin
    LTile := CreateTag('div', 'muse-stat-tile');
    LTile.appendChild(CreateTextTag('div', 'muse-stat-key', ALabel));
    LTile.appendChild(CreateTextTag('div', 'muse-stat-val', AValue));
    AParent.appendChild(LTile);
  end;

begin
  LSourceBytes := 0;
  LSourceName := '';
  if (FState.AdminModelId = '') and (Length(FState.Models) > 0) then
  begin
    FState.AdminModelId := FState.Models[0].ModelId;
  end;
  SetLength(LModelIds, Length(FState.Models));
  for I := 0 to High(FState.Models) do
  begin
    LModelIds[I] := FState.Models[I].ModelId;
  end;

  LCard := CreateTag('section', 'muse-card themis-intro');
  LCard.appendChild(CreateTextTag('h3', 'muse-card-title',
    'Themis Scoring Ensemble'));
  LCard.appendChild(CreateTextTag('p', 'muse-muted',
    'Pretrain judgment weights on known comparisons, inspect the frozen profile, then use it for broad learning. Artifacts remain inactive until a separate future release workflow.'));
  AHost.appendChild(LCard);

  LCard := CreateTag('section', 'muse-card');
  LCard.appendChild(CreateTextTag('h3', 'muse-card-title',
    '1 · Choose a trainable collection source'));
  LGrid := CreateTag('div', 'muse-form-grid');
  LModelSelect := CreateSelect('muse-select');
  PopulateSelect(LModelSelect, LModelIds, FState.AdminModelId);
  LModelSelect.addEventListener('change', @OnModelChange);
  LGrid.appendChild(Labeled('Model', LModelSelect));

  SetLength(LCollectionIds, Length(FState.Collections));
  LHasCollection := False;
  LActiveCollection := Default(TBrowserCollectionInfo);
  for I := 0 to High(FState.Collections) do
  begin
    LCollectionIds[I] := FState.Collections[I].CollectionId;
    if FState.Collections[I].CollectionId = FThemisCollectionId then
    begin
      LActiveCollection := FState.Collections[I];
      LHasCollection := True;
    end;
  end;
  if (not LHasCollection) and (Length(FState.Collections) > 0) then
  begin
    FThemisCollectionId := FState.Collections[0].CollectionId;
    LActiveCollection := FState.Collections[0];
    LHasCollection := True;
  end;
  LCollectionSelect := CreateSelect('muse-select');
  PopulateSelect(LCollectionSelect, LCollectionIds, FThemisCollectionId);
  LCollectionSelect.addEventListener('change', @OnCollectionChange);
  LGrid.appendChild(Labeled('Collection', LCollectionSelect));

  SetLength(LContributionIds, 0);
  LHasContribution := False;
  if LHasCollection then
  begin
    for I := 0 to High(LActiveCollection.Items) do
    begin
      if not LActiveCollection.Items[I].ReservedForEval then
      begin
        J := Length(LContributionIds);
        SetLength(LContributionIds, J + 1);
        LContributionIds[J] := LActiveCollection.Items[I].ContributionId;
        if LContributionIds[J] = FThemisContributionId then
        begin
          LHasContribution := True;
        end;
      end;
    end;
  end;
  if (not LHasContribution) and (Length(LContributionIds) > 0) then
  begin
    FThemisContributionId := LContributionIds[0];
  end;
  if LHasCollection then
  begin
    for I := 0 to High(LActiveCollection.Items) do
    begin
      if LActiveCollection.Items[I].ContributionId = FThemisContributionId then
      begin
        LSourceBytes := LActiveCollection.Items[I].ByteLength;
        LSourceName := LActiveCollection.Items[I].DisplayName;
        Break;
      end;
    end;
  end;
  if LSourceBytes > 0 then
  begin
    FThemisPretrainBytes := IntToStr(Min(Min(LSourceBytes, 67108864),
      Max(8192, StrToIntDef(FThemisPretrainBytes, 2000000))));
    FThemisPairs := IntToStr(Min(Max(1, StrToIntDef(FThemisPairs, 2048)),
      Max(1, StrToIntDef(FThemisPretrainBytes, 2000000) div 8)));
    FThemisLearnBytes := IntToStr(Min(LSourceBytes,
      Max(1, StrToIntDef(FThemisLearnBytes, 90000000))));
  end;
  LContributionSelect := CreateSelect('muse-select');
  PopulateSelect(LContributionSelect, LContributionIds,
    FThemisContributionId);
  LContributionSelect.addEventListener('change', @OnContributionChange);
  LGrid.appendChild(Labeled('Trainable contribution', LContributionSelect));
  LCard.appendChild(LGrid);
  if LSourceBytes > 0 then
  begin
    LCard.appendChild(CreateTextTag('p', 'muse-muted',
      LSourceName + ' · ' +
      FormatByteCount(LSourceBytes) + ' · contribution ' +
      FThemisContributionId));
  end;
  if Length(LContributionIds) = 0 then
  begin
    LCard.appendChild(CreateTextTag('p', 'muse-muted',
      'This collection has no trainable source rows. Evaluation-reserved rows are excluded.'));
  end;
  AHost.appendChild(LCard);

  LCard := CreateTag('section', 'muse-card');
  LCard.appendChild(CreateTextTag('h3', 'muse-card-title',
    '2 · Pretrain scoring weights'));
  LGrid := CreateTag('div', 'muse-form-grid');
  LBytesInput := TJSHTMLInputElement(document.createElement('input'));
  LBytesInput.className := 'muse-input';
  LBytesInput.setAttribute('type', 'number');
  LBytesInput.setAttribute('min', '8192');
  if LSourceBytes > 0 then
  begin
    LBytesInput.setAttribute('max', IntToStr(Min(LSourceBytes, 67108864)));
  end;
  LBytesInput.placeholder := 'Training bytes';
  LBytesInput.value := FThemisPretrainBytes;
  LBytesInput.addEventListener('input', @OnDraftInput);
  LPairsInput := TJSHTMLInputElement(document.createElement('input'));
  LPairsInput.className := 'muse-input';
  LPairsInput.setAttribute('type', 'number');
  LPairsInput.setAttribute('min', '1');
  LPairsInput.setAttribute('max', '1000000');
  LPairsInput.placeholder := 'Known comparison pairs';
  LPairsInput.value := FThemisPairs;
  LPairsInput.addEventListener('input', @OnDraftInput);
  LExamplesLabel := CreateTag('label', 'muse-checkbox-wrap');
  LExamplesCheck := TJSHTMLInputElement(document.createElement('input'));
  LExamplesCheck.setAttribute('type', 'checkbox');
  LExamplesCheck.checked := FThemisExamples;
  LExamplesCheck.addEventListener('change', @OnDraftInput);
  LExamplesLabel.appendChild(LExamplesCheck);
  LExamplesLabel.appendChild(CreateTextTag('span', '',
    'Include framed examples'));
  LStartPretrain := CreateDomButton('Start Pretraining',
    'muse-btn muse-btn-primary');
  LStartPretrain.addEventListener('click', @OnPretrain);
  LGrid.appendChild(Labeled('Pretraining bytes', LBytesInput));
  LGrid.appendChild(Labeled('Comparison pairs', LPairsInput));
  LGrid.appendChild(LExamplesLabel);
  LGrid.appendChild(LStartPretrain);
  LCard.appendChild(LGrid);
  LCard.appendChild(CreateTextTag('p', 'muse-muted',
    'Optional framed examples add synthetic binary contrasts for boundary and graph specialists. Leave this off to fit only from the selected corpus source.'));
  AHost.appendChild(LCard);

  LCard := CreateTag('section', 'muse-card');
  LCard.appendChild(CreateTextTag('h3', 'muse-card-title',
    'Job status'));
  LGrid := CreateTag('div', 'muse-form-grid');
  LJobInput := TJSHTMLInputElement(document.createElement('input'));
  LJobInput.className := 'muse-input muse-mono';
  LJobInput.placeholder := 'Opaque Themis job ID';
  LJobInput.value := FThemisJobId;
  LJobInput.addEventListener('input', @OnDraftInput);
  LPollJob := CreateDomButton('Fetch Status', 'muse-btn');
  LPollJob.addEventListener('click', @OnPoll);
  LGrid.appendChild(Labeled('Job artifact ID', LJobInput));
  LGrid.appendChild(LPollJob);
  LCard.appendChild(LGrid);
  AHost.appendChild(LCard);

  if FThemisHasJob then
  begin
    LCard := CreateTag('section', 'muse-card');
    LCard.appendChild(CreateTextTag('h3', 'muse-card-title',
      'Current Themis Job'));
    LGrid := CreateTag('div', 'muse-stats-grid');
    AddStat(LGrid, 'Job', FThemisJob.JobId);
    AddStat(LGrid, 'Kind', FThemisJob.Kind);
    AddStat(LGrid, 'Status', FThemisJob.Status);
    AddStat(LGrid, 'Phase', FThemisJob.Phase);
    AddStat(LGrid, 'Progress', IntToStr(FThemisJob.ProgressDone) + ' / ' +
      IntToStr(FThemisJob.ProgressTotal));
    AddStat(LGrid, 'Profile', FThemisJob.ProfileId);
    AddStat(LGrid, 'Graph artifact', FThemisJob.GraphId);
    if FThemisJob.FrozenDigest <> '' then
    begin
      AddStat(LGrid, 'Frozen digest', FThemisJob.FrozenDigest);
    end;
    AddStat(LGrid, 'Observed', IntToStr(FThemisJob.Observed));
    AddStat(LGrid, 'Windows', IntToStr(FThemisJob.Windows));
    AddStat(LGrid, 'Reinforced', IntToStr(FThemisJob.Reinforced));
    LCard.appendChild(LGrid);
    if FThemisJob.ErrorMessage <> '' then
    begin
      LCard.appendChild(CreateTextTag('p', 'muse-banner muse-banner-error',
        FThemisJob.ErrorMessage));
    end;
    AHost.appendChild(LCard);
  end;

  LCard := CreateTag('section', 'muse-card');
  LCard.appendChild(CreateTextTag('h3', 'muse-card-title',
    '3 · Inspect and select a frozen profile'));
  LGrid := CreateTag('div', 'muse-form-grid');
  LProfileInput := TJSHTMLInputElement(document.createElement('input'));
  LProfileInput.className := 'muse-input muse-mono';
  LProfileInput.placeholder := 'Profile artifact ID';
  LProfileInput.value := FThemisProfileId;
  LProfileInput.addEventListener('input', @OnDraftInput);
  LInspectProfile := CreateDomButton('Inspect Profile', 'muse-btn');
  LInspectProfile.addEventListener('click', @OnInspect);
  LGrid.appendChild(Labeled('Profile artifact ID', LProfileInput));
  LGrid.appendChild(LInspectProfile);
  LCard.appendChild(LGrid);

  if FThemisHasProfile then
  begin
    LGrid := CreateTag('div', 'muse-stats-grid');
    AddStat(LGrid, 'Profile', FThemisProfile.ProfileId);
    AddStat(LGrid, 'Model', FThemisProfile.ModelId);
    AddStat(LGrid, 'Source content', FThemisProfile.SourceContentId);
    AddStat(LGrid, 'Source hash', FThemisProfile.SourceHash);
    if FThemisProfile.FrozenDigest <> '' then
    begin
      AddStat(LGrid, 'Frozen digest', FThemisProfile.FrozenDigest);
    end;
    AddStat(LGrid, 'Fit', IntToStr(FThemisProfile.Wins) + ' wins · ' +
      IntToStr(FThemisProfile.Ties) + ' ties / ' +
      IntToStr(FThemisProfile.Trials));
    AddStat(LGrid, 'Held out', IntToStr(FThemisProfile.HeldWins) +
      ' wins · ' + IntToStr(FThemisProfile.HeldTies) + ' ties / ' +
      IntToStr(FThemisProfile.HeldTrials));
    AddStat(LGrid, 'Updates', IntToStr(FThemisProfile.Updates));
    LCard.appendChild(LGrid);

    LTable := CreateTag('table', 'muse-table themis-weights');
    LTHead := CreateTag('thead', '');
    LRow := CreateTag('tr', '');
    LRow.appendChild(CreateTextTag('th', '', 'Provider'));
    LRow.appendChild(CreateTextTag('th', '', 'Samples'));
    LRow.appendChild(CreateTextTag('th', '', 'Center'));
    LRow.appendChild(CreateTextTag('th', '', 'Weight'));
    LTHead.appendChild(LRow);
    LTable.appendChild(LTHead);
    LTBody := CreateTag('tbody', '');
    for I := 0 to High(FThemisProfile.Weights) do
    begin
      LRow := CreateTag('tr', '');
      LRow.appendChild(CreateTextTag('td', 'muse-mono',
        FThemisProfile.Weights[I].Id));
      LRow.appendChild(CreateTextTag('td', 'muse-mono',
        IntToStr(FThemisProfile.Weights[I].Count)));
      LRow.appendChild(CreateTextTag('td', 'muse-mono',
        FloatToStrF(FThemisProfile.Weights[I].Center, ffFixed, 8, 5)));
      LRow.appendChild(CreateTextTag('td', 'muse-mono',
        FloatToStrF(FThemisProfile.Weights[I].Weight, ffFixed, 8, 5)));
      LTBody.appendChild(LRow);
    end;
    LTable.appendChild(LTBody);
    LCard.appendChild(LTable);
  end;
  AHost.appendChild(LCard);

  LCard := CreateTag('section', 'muse-card');
  LCard.appendChild(CreateTextTag('h3', 'muse-card-title',
    '4 · Learn broadly with fixed ensemble weights'));
  LCard.appendChild(CreateTextTag('p', 'muse-muted',
    'Phase two creates a graph artifact only. This screen cannot publish it or change the default model.'));
  LGrid := CreateTag('div', 'muse-form-grid');
  LLearnBytesInput := TJSHTMLInputElement(document.createElement('input'));
  LLearnBytesInput.className := 'muse-input';
  LLearnBytesInput.setAttribute('type', 'number');
  LLearnBytesInput.setAttribute('min', '8192');
  if LSourceBytes > 0 then
  begin
    LLearnBytesInput.setAttribute('max', IntToStr(LSourceBytes));
  end;
  LLearnBytesInput.placeholder := 'Corpus bytes';
  LLearnBytesInput.value := FThemisLearnBytes;
  LLearnBytesInput.addEventListener('input', @OnDraftInput);
  LBitsInput := TJSHTMLInputElement(document.createElement('input'));
  LBitsInput.className := 'muse-input';
  LBitsInput.setAttribute('type', 'number');
  LBitsInput.setAttribute('min', '12');
  LBitsInput.setAttribute('max', '21');
  LBitsInput.placeholder := 'Feature bits';
  LBitsInput.value := FThemisBits;
  LBitsInput.addEventListener('input', @OnDraftInput);
  LStartLearn := CreateDomButton('Start Phase Two',
    'muse-btn muse-btn-primary');
  LStartLearn.disabled := not FThemisHasProfile or
    (FThemisProfile.ModelId <> FState.AdminModelId);
  LStartLearn.addEventListener('click', @OnLearn);
  LGrid.appendChild(Labeled('Phase-two corpus bytes', LLearnBytesInput));
  LGrid.appendChild(Labeled('Feature index bits', LBitsInput));
  LGrid.appendChild(LStartLearn);
  LCard.appendChild(LGrid);
  AHost.appendChild(LCard);
end;


procedure TMuseBrowserUi.RenderAdminJobsTab(const AHost: TJSElement);
var
  I: Integer;
  LBaseInput: TJSHTMLInputElement;
  LBtnNewReq: TJSHTMLButtonElement;
  LBtnPoll: TJSHTMLButtonElement;
  LBtnRefresh: TJSHTMLButtonElement;
  LBtnStart: TJSHTMLButtonElement;
  LCloudChk: TJSHTMLInputElement;
  LCloudLbl: TJSElement;
  LDetailCard: TJSElement;
  LHead: TJSElement;
  LListCard: TJSElement;
  LModeItems: TStringListArray;
  LModeSel: TJSHTMLSelectElement;
  LModelNames: TStringListArray;
  LModelSel: TJSHTMLSelectElement;
  LReqInput: TJSHTMLInputElement;
  LSelInput: TJSHTMLInputElement;
  LStartCard: TJSElement;
  LStartGrid: TJSElement;
  LStatsGrid: TJSElement;
  LTable: TJSElement;
  LTargetInput: TJSHTMLInputElement;
  LTbody: TJSElement;
  LThead: TJSElement;
  LTr: TJSElement;

  procedure AddStatTile(const AKey, AVal: String);
  var
    LTile: TJSElement;
  begin
    LTile := CreateTag('div', 'muse-stat-tile');
    LTile.appendChild(CreateTextTag('div', 'muse-stat-key', AKey));
    LTile.appendChild(CreateTextTag('div', 'muse-stat-val', AVal));
    LStatsGrid.appendChild(LTile);
  end;

  procedure OnJobModelChange(AEvent: TJSEvent);
  begin
    if (AEvent.target <> LModelSel) or (LModelSel.value = FJobDraftModel) then
    begin
      Exit;
    end;
    LSelInput.value := '';
    LBaseInput.value := '';
    LTargetInput.value := '';
    LReqInput.value := FState.NextRequestId('job');
    CaptureAdminJobDraft;
  end;

  procedure OnNewReqId(AEvent: TJSEvent);
  begin
    if AEvent <> nil then
    begin
      AEvent.preventDefault;
    end;
    FLastJobRequestId := FState.NextRequestId('job');
    LReqInput.value := FLastJobRequestId;
  end;

  procedure OnStartJob(AEvent: TJSEvent);

    procedure Done(const AOk: Boolean; const AStatus, AError: String;
      const AJob: TBrowserLearningJob);
    begin
      if AOk then
      begin
        FSelectedJobId := AJob.JobId;
        SetAdminNotice('Started job ' + AJob.JobId + ' (' + AJob.Status +
          '). Published default is unchanged.', False);
        RefreshAdminJobs;
      end
      else
      begin
        SetAdminNotice('Start job failed [' + AStatus + ']: ' + AError, True);
      end;
    end;

  begin
    if AEvent <> nil then
    begin
      AEvent.preventDefault;
    end;
    CaptureAdminJobDraft;
    FApi.StartLearningJob(FState.SessionToken, FLastJobRequestId,
      FJobDraftModel, FJobDraftSelection, FJobDraftBase,
      FJobDraftTarget, FJobDraftMode, FJobDraftClouds, @Done);
  end;

  procedure OnRefresh(AEvent: TJSEvent);
  begin
    if AEvent <> nil then
    begin
      AEvent.preventDefault;
    end;
    CaptureAdminJobDraft;
    RefreshAdminJobs;
  end;

  procedure OnTogglePoll(AEvent: TJSEvent);
  begin
    if AEvent <> nil then
    begin
      AEvent.preventDefault;
    end;
    if FAutoPollJobs then
    begin
      StopJobPolling;
    end
    else
    begin
      FAutoPollJobs := True;
      FJobPollTimerId := window.setInterval(@PollJobsTick, 3000);
    end;
    RenderAdminWorkspace;
  end;

  procedure AddJobRow(const AJob: TBrowserLearningJob);
  var
    LActCell: TJSElement;
    LActRow: TJSElement;
    LBtnCancel: TJSHTMLButtonElement;
    LBtnInspect: TJSHTMLButtonElement;
    LRow: TJSElement;

    procedure OnInspect(AEvent: TJSEvent);
    begin
      if AEvent <> nil then
      begin
        AEvent.preventDefault;
      end;
      FSelectedJobId := AJob.JobId;
      RenderAdminWorkspace;
    end;

    procedure OnCancel(AEvent: TJSEvent);

      procedure Done(const AOk: Boolean; const AStatus, AError: String;
        const AUpdated: TBrowserLearningJob);
      begin
        if AOk then
        begin
          SetAdminNotice('Cancel requested for ' + AUpdated.JobId +
            ' (status: ' + AUpdated.Status + ').', False);
          RefreshAdminJobs;
        end
        else
        begin
          SetAdminNotice('Cancel failed [' + AStatus + ']: ' + AError, True);
        end;
      end;

    begin
      if AEvent <> nil then
      begin
        AEvent.preventDefault;
      end;
      FApi.CancelLearningJob(FState.SessionToken, AJob.JobId, @Done);
    end;

  begin
    LRow := CreateTag('tr', '');
    LRow.appendChild(CreateTextTag('td', 'muse-mono', AJob.JobId));
    LRow.appendChild(CreateTextTag('td', 'muse-mono', AJob.Status));
    LRow.appendChild(CreateTextTag('td', 'muse-mono', AJob.ModelId));
    LRow.appendChild(CreateTextTag('td', 'muse-mono',
      AJob.BaseRevision + ' -> ' + AJob.TargetRevision));
    LRow.appendChild(CreateTextTag('td', '', AJob.Mode));
    LRow.appendChild(CreateTextTag('td', 'muse-mono',
      IntToStr(AJob.LearnMs) + ' / ' + IntToStr(AJob.PersistMs) + ' / ' +
      IntToStr(AJob.ValidateMs) + ' ms'));
    LActCell := CreateTag('td', '');
    LActRow := CreateTag('div', 'muse-row');
    LBtnInspect := CreateDomButton('Stats', 'muse-btn muse-btn-sm');
    LBtnInspect.addEventListener('click', @OnInspect);
    LActRow.appendChild(LBtnInspect);
    if (AJob.Status = 'queued') or (AJob.Status = 'running') then
    begin
      LBtnCancel := CreateDomButton('Cancel',
        'muse-btn muse-btn-sm muse-btn-danger');
      LBtnCancel.addEventListener('click', @OnCancel);
      LActRow.appendChild(LBtnCancel);
    end;
    LActCell.appendChild(LActRow);
    LRow.appendChild(LActCell);
    LTbody.appendChild(LRow);
  end;

begin
  if FLastJobRequestId = '' then
  begin
    FLastJobRequestId := FState.NextRequestId('job');
  end;

  LStartCard := CreateTag('div', 'muse-card');
  LStartCard.appendChild(CreateTextTag('h3', 'muse-card-title',
    'Start Durable Learning Job (Never Auto-Publishes Default)'));
  LStartGrid := CreateTag('div', 'muse-form-grid');

  SetLength(LModelNames, Length(FState.Models));
  for I := 0 to Length(FState.Models) - 1 do
  begin
    LModelNames[I] := FState.Models[I].ModelId;
  end;
  LModelSel := CreateSelect('muse-select');
  if FJobDraftModel = '' then
  begin
    FJobDraftModel := FState.AdminModelId;
  end;
  PopulateSelect(LModelSel, LModelNames, FJobDraftModel);
  LModelSel.addEventListener('change', @OnJobModelChange);

  LSelInput := TJSHTMLInputElement(document.createElement('input'));
  LSelInput.className := 'muse-input';
  LSelInput.placeholder := 'selection_id';
  if (FJobDraftSelection = '') and FState.HasSelection and
      (FState.LastSelection.ModelId = LModelSel.value) then
  begin
    FJobDraftSelection := FState.LastSelection.SelectionId;
  end;
  LSelInput.value := FJobDraftSelection;

  LBaseInput := TJSHTMLInputElement(document.createElement('input'));
  LBaseInput.className := 'muse-input';
  LBaseInput.placeholder := 'base_revision (optional)';
  LBaseInput.value := FJobDraftBase;

  LTargetInput := TJSHTMLInputElement(document.createElement('input'));
  LTargetInput.className := 'muse-input';
  LTargetInput.placeholder := 'target_revision';
  LTargetInput.value := FJobDraftTarget;

  LModeSel := CreateSelect('muse-select');
  SetLength(LModeItems, 2);
  LModeItems[0] := 'rebuild';
  LModeItems[1] := 'incremental';
  PopulateSelect(LModeSel, LModeItems, FJobDraftMode);

  LReqInput := TJSHTMLInputElement(document.createElement('input'));
  LReqInput.className := 'muse-input';
  LReqInput.value := FLastJobRequestId;
  LReqInput.placeholder := 'request_id (idempotent)';

  LCloudLbl := CreateTag('label', 'muse-checkbox-wrap');
  LCloudChk := TJSHTMLInputElement(document.createElement('input'));
  LCloudChk.setAttribute('type', 'checkbox');
  LCloudChk.checked := FJobDraftClouds;
  LCloudLbl.appendChild(LCloudChk);
  LCloudLbl.appendChild(CreateTextTag('span', '', 'Enable clouds (Argo v3)'));

  LBtnNewReq := CreateDomButton('New Request ID', 'muse-btn');
  LBtnNewReq.addEventListener('click', @OnNewReqId);
  LBtnStart := CreateDomButton('Start Job', 'muse-btn muse-btn-primary');
  LBtnStart.addEventListener('click', @OnStartJob);

  LStartGrid.appendChild(LModelSel);
  LStartGrid.appendChild(LSelInput);
  LStartGrid.appendChild(LBaseInput);
  LStartGrid.appendChild(LTargetInput);
  LStartGrid.appendChild(LModeSel);
  LStartGrid.appendChild(LReqInput);
  LStartGrid.appendChild(LCloudLbl);
  LStartGrid.appendChild(LBtnNewReq);
  LStartGrid.appendChild(LBtnStart);
  LStartCard.appendChild(LStartGrid);
  AHost.appendChild(LStartCard);

  FJobModelInput := LModelSel;
  FJobSelectionInput := LSelInput;
  FJobBaseInput := LBaseInput;
  FJobTargetInput := LTargetInput;
  FJobModeInput := LModeSel;
  FJobRequestInput := LReqInput;
  FJobCloudInput := LCloudChk;

  LListCard := CreateTag('div', 'muse-card');
  LHead := CreateTag('div', 'muse-row');
  LHead.appendChild(CreateTextTag('h3', 'muse-card-title', 'Learning Jobs'));
  LBtnRefresh := CreateDomButton('Refresh', 'muse-btn muse-btn-sm');
  LBtnRefresh.addEventListener('click', @OnRefresh);
  if FAutoPollJobs then
  begin
    LBtnPoll := CreateDomButton('Stop Auto-Poll',
      'muse-btn muse-btn-sm muse-btn-primary');
  end
  else
  begin
    LBtnPoll := CreateDomButton('Auto-Poll (3s)', 'muse-btn muse-btn-sm');
  end;
  LBtnPoll.addEventListener('click', @OnTogglePoll);
  LHead.appendChild(LBtnRefresh);
  LHead.appendChild(LBtnPoll);
  LListCard.appendChild(LHead);

  LTable := CreateTag('table', 'muse-table');
  LThead := CreateTag('thead', '');
  LTr := CreateTag('tr', '');
  LTr.appendChild(CreateTextTag('th', '', 'Job ID'));
  LTr.appendChild(CreateTextTag('th', '', 'Status'));
  LTr.appendChild(CreateTextTag('th', '', 'Model'));
  LTr.appendChild(CreateTextTag('th', '', 'Revision'));
  LTr.appendChild(CreateTextTag('th', '', 'Mode'));
  LTr.appendChild(CreateTextTag('th', '', 'Learn / Persist / Validate'));
  LTr.appendChild(CreateTextTag('th', '', 'Actions'));
  LThead.appendChild(LTr);
  LTable.appendChild(LThead);
  LTbody := CreateTag('tbody', '');
  for I := 0 to Length(FState.Jobs) - 1 do
  begin
    AddJobRow(FState.Jobs[I]);
  end;
  LTable.appendChild(LTbody);
  LListCard.appendChild(LTable);
  AHost.appendChild(LListCard);

  { Selected job detailed timings & TRevisionBuildStats }
  for I := 0 to Length(FState.Jobs) - 1 do
  begin
    if (FSelectedJobId = FState.Jobs[I].JobId) or
        ((FSelectedJobId = '') and (I = Length(FState.Jobs) - 1)) then
    begin
      LDetailCard := CreateTag('div', 'muse-card');
      LDetailCard.appendChild(CreateTextTag('h3', 'muse-card-title',
        'Job Receipt & Build Stats · ' + FState.Jobs[I].JobId));
      if FState.Jobs[I].ErrorMessage <> '' then
      begin
        LDetailCard.appendChild(CreateTextTag('div',
          'muse-banner muse-banner-error', FState.Jobs[I].ErrorMessage));
      end;
      LStatsGrid := CreateTag('div', 'muse-stats-grid');
      AddStatTile('Learn Time', IntToStr(FState.Jobs[I].LearnMs) + ' ms');
      AddStatTile('Persist Time', IntToStr(FState.Jobs[I].PersistMs) + ' ms');
      AddStatTile('Validate Time',
        IntToStr(FState.Jobs[I].ValidateMs) + ' ms');
      AddStatTile('Peak Memory',
        FormatByteCount(FState.Jobs[I].PeakMemoryBytes));
      AddStatTile('Sources (Learn/Reuse)',
        IntToStr(FState.Jobs[I].Stats.SourceCount) + ' (' +
        IntToStr(FState.Jobs[I].Stats.LearnedSourceCount) + '/' +
        IntToStr(FState.Jobs[I].Stats.ReusedSourceCount) + ')');
      AddStatTile('Observations',
        IntToStr(FState.Jobs[I].Stats.ObservationCount));
      AddStatTile('Islands / Links',
        IntToStr(FState.Jobs[I].Stats.IslandCount) + ' / ' +
        IntToStr(FState.Jobs[I].Stats.LinkCount));
      AddStatTile('Clouds / Cloud Links',
        IntToStr(FState.Jobs[I].Stats.CloudCount) + ' / ' +
        IntToStr(FState.Jobs[I].Stats.CloudLinkCount));
      AddStatTile('Pruned Ev / Links',
        IntToStr(FState.Jobs[I].Stats.PrunedEvidence) + ' / ' +
        IntToStr(FState.Jobs[I].Stats.PrunedLinks));
      AddStatTile('Pruned Clouds / Links',
        IntToStr(FState.Jobs[I].Stats.PrunedClouds) + ' / ' +
        IntToStr(FState.Jobs[I].Stats.PrunedCloudLinks));
      AddStatTile('Dropped Provenance',
        IntToStr(FState.Jobs[I].Stats.DroppedProvenance));
      AddStatTile('Selected / Processed B',
        IntToStr(FState.Jobs[I].Stats.SelectedBytes) + ' / ' +
        IntToStr(FState.Jobs[I].Stats.ProcessedBytes));
      AddStatTile('Omitted / Sampled B',
        IntToStr(FState.Jobs[I].Stats.OmittedBytes) + ' / ' +
        IntToStr(FState.Jobs[I].Stats.SampledBytes));
      AddStatTile('Evidence Bytes',
        IntToStr(FState.Jobs[I].Stats.EvidenceBytes));
      AddStatTile('Workers / Stops',
        IntToStr(FState.Jobs[I].Stats.WorkersUsed) + ' / ' +
        IntToStr(FState.Jobs[I].Stats.InternalStops));
      AddStatTile('Truncated Stages',
        IntToStr(FState.Jobs[I].Stats.TruncatedStages));
      LDetailCard.appendChild(LStatsGrid);
      AHost.appendChild(LDetailCard);
      Break;
    end;
  end;
end;

procedure TMuseBrowserUi.RenderAdminReleasesTab(const AHost: TJSElement);
var
  I: Integer;
  LAuditCard: TJSElement;
  LAuditRow: TJSElement;
  LAuditTbl: TJSElement;
  LAuditTbody: TJSElement;
  LAuditThead: TJSElement;
  LAuditTr: TJSElement;
  LBtnCollect: TJSHTMLButtonElement;
  LBtnRecover: TJSHTMLButtonElement;
  LBtnRefresh: TJSHTMLButtonElement;
  LModelNames: TStringListArray;
  LModelSel: TJSHTMLSelectElement;
  LPinCard: TJSElement;
  LPinGrid: TJSElement;
  LPinReason: TJSHTMLInputElement;
  LPinToken: TJSHTMLInputElement;
  LReasonInput: TJSHTMLInputElement;
  LRenderedDefault: String;
  LRenderedModel: String;
  LRevCard: TJSElement;
  LRevGrid: TJSElement;
  LRevTbl: TJSElement;
  LRevTbody: TJSElement;
  LRevThead: TJSElement;
  LRevTr: TJSElement;

  procedure OnModelChange(AEvent: TJSEvent);
  begin
    if AEvent = nil then
    begin
      { Keep parameter referenced. }
    end;
    FState.AdminModelId := LModelSel.value;
    RenderAdminWorkspace;
    RefreshAdminReleases;
  end;

  procedure OnRefresh(AEvent: TJSEvent);
  begin
    if AEvent <> nil then
    begin
      AEvent.preventDefault;
    end;
    RefreshAdminReleases;
  end;

  procedure OnCollect(AEvent: TJSEvent);

    procedure Done(const AOk: Boolean; const AStatus, AError: String;
      const ARemoved: Integer; const AProtected: TStringListArray);
    begin
      if AOk then
      begin
        SetAdminNotice('Collected ' + IntToStr(ARemoved) +
          ' unreferenced objects; protected ' + IntToStr(Length(AProtected)) +
          ' retained revisions.', False);
        RefreshAdminReleases;
      end
      else
      begin
        SetAdminNotice('Collect failed [' + AStatus + ']: ' + AError, True);
      end;
    end;

  begin
    if AEvent <> nil then
    begin
      AEvent.preventDefault;
    end;
    if (FState.AdminModelId <> LRenderedModel) or
        (FState.ModelDefaultRevision <> LRenderedDefault) then
    begin
      SetAdminNotice('Release state changed. Refresh before collecting.', True);
      Exit;
    end;
    if not window.confirm('Collect unreferenced artifacts for model "' +
        LRenderedModel + '"? This cleanup cannot be undone.') then
    begin
      Exit;
    end;
    FApi.CollectModelArtifacts(FState.SessionToken, LRenderedModel, @Done);
  end;

  procedure OnRecoverPin(AEvent: TJSEvent);

    procedure Done(const AOk: Boolean; const AStatus, AError,
      AOutcome: String);
    begin
      if AOk then
      begin
        SetAdminNotice('Orphan pin recovery outcome: ' + AOutcome + '.', False);
      end
      else
      begin
        SetAdminNotice('Orphan pin recovery [' + AStatus + ', outcome=' +
          AOutcome + ']: ' + AError, True);
      end;
    end;

  begin
    if AEvent <> nil then
    begin
      AEvent.preventDefault;
    end;
    if (LRenderedModel = '') or (FState.AdminModelId <> LRenderedModel) or
        (FState.ModelDefaultRevision <> LRenderedDefault) then
    begin
      SetAdminNotice('Release state changed. Refresh before recovery.', True);
      Exit;
    end;
    FApi.RecoverOrphanPin(FState.SessionToken, LRenderedModel,
      Trim(LPinToken.value), Trim(LPinReason.value), @Done);
  end;

  procedure AddRevisionRow(const ARev: TBrowserRevisionInfo);
  var
    LActCell: TJSElement;
    LActRow: TJSElement;
    LBtnPublish: TJSHTMLButtonElement;
    LBtnRollback: TJSHTMLButtonElement;
    LRow: TJSElement;
    LStateText: String;

    procedure OnPublish(AEvent: TJSEvent);

      procedure Done(const AOk: Boolean; const AStatus, AError,
        ACurDef: String; const AAudit: TBrowserReleaseAuditEntry);
      begin
        if AAudit.Action = '' then
        begin
          { Keep parameter referenced. }
        end;
        if AOk then
        begin
          SetAdminNotice('Published ' + ARev.RevisionId +
            ' (current default: ' + ACurDef + ').', False);
          RefreshAdminReleases;
          RefreshModelsAndBranches;
        end
        else if AStatus = 'conflict' then
        begin
          SetAdminNotice('Publish CAS conflict: actual current default is "' +
            ACurDef + '". Refresh and confirm before retrying. ' + AError,
            True);
          RefreshAdminReleases;
        end
        else
        begin
          SetAdminNotice('Publish failed [' + AStatus + ']: ' + AError, True);
        end;
      end;

    begin
      if AEvent <> nil then
      begin
        AEvent.preventDefault;
      end;
      FReleaseReasonInput := Trim(LReasonInput.value);
      if (FState.AdminModelId <> LRenderedModel) or
          (FState.ModelDefaultRevision <> LRenderedDefault) then
      begin
        SetAdminNotice('Release state changed. Refresh before publishing.', True);
        Exit;
      end;
      if not window.confirm('Publish revision "' + ARev.RevisionId +
          '" as the default for model "' + LRenderedModel + '"?') then
      begin
        Exit;
      end;
      FApi.PublishRevision(FState.SessionToken, LRenderedModel,
        LRenderedDefault, ARev.RevisionId, FReleaseReasonInput,
        @Done);
    end;

    procedure OnRollback(AEvent: TJSEvent);

      procedure Done(const AOk: Boolean; const AStatus, AError,
        ACurDef: String; const AAudit: TBrowserReleaseAuditEntry);
      begin
        if AAudit.Action = '' then
        begin
          { Keep parameter referenced. }
        end;
        if AOk then
        begin
          SetAdminNotice('Rolled back default to ' + ARev.RevisionId +
            ' (current default: ' + ACurDef +
            '; existing chats keep pinned revisions).', False);
          RefreshAdminReleases;
          RefreshModelsAndBranches;
        end
        else if AStatus = 'conflict' then
        begin
          SetAdminNotice('Rollback CAS conflict: actual current default is "' +
            ACurDef + '". ' + AError, True);
          RefreshAdminReleases;
        end
        else
        begin
          SetAdminNotice('Rollback failed [' + AStatus + ']: ' + AError, True);
        end;
      end;

    begin
      if AEvent <> nil then
      begin
        AEvent.preventDefault;
      end;
      FReleaseReasonInput := Trim(LReasonInput.value);
      if (FState.AdminModelId <> LRenderedModel) or
          (FState.ModelDefaultRevision <> LRenderedDefault) then
      begin
        SetAdminNotice('Release state changed. Refresh before rollback.', True);
        Exit;
      end;
      if not window.confirm('Roll back model "' + LRenderedModel +
          '" to revision "' + ARev.RevisionId + '"?') then
      begin
        Exit;
      end;
      FApi.RollbackRevision(FState.SessionToken, LRenderedModel,
        LRenderedDefault, ARev.RevisionId, FReleaseReasonInput,
        @Done);
    end;

  begin
    LRow := CreateTag('tr', '');
    LRow.appendChild(CreateTextTag('td', 'muse-mono', ARev.RevisionId));
    LStateText := '';
    if ARev.IsDefault then
    begin
      LStateText := 'Published Default';
    end
    else if ARev.Retained then
    begin
      LStateText := 'Retained';
    end
    else
    begin
      LStateText := 'Candidate';
    end;
    LRow.appendChild(CreateTextTag('td', '', LStateText));
    if ARev.Validated then
    begin
      LRow.appendChild(CreateTextTag('td', '', 'Validated'));
    end
    else if ARev.ValidationError <> '' then
    begin
      LRow.appendChild(CreateTextTag('td', '',
        'Invalid: ' + ARev.ValidationError));
    end
    else
    begin
      LRow.appendChild(CreateTextTag('td', '', 'Unvalidated'));
    end;
    LRow.appendChild(CreateTextTag('td', 'muse-mono',
      'v' + IntToStr(ARev.FormatVersion)));
    LRow.appendChild(CreateTextTag('td', 'muse-mono',
      IntToStr(ARev.PinnedByLiveChats) + ' live / ' +
      IntToStr(ARev.PinnedByArchivedChats) + ' arch / ' +
      IntToStr(ARev.PinnedByJobs) + ' jobs'));
    LRow.appendChild(CreateTextTag('td', 'muse-mono',
      IntToStr(ARev.IslandCount) + ' isl / ' + IntToStr(ARev.CloudCount) +
      ' cld'));

    LActCell := CreateTag('td', '');
    LActRow := CreateTag('div', 'muse-row');
    LBtnPublish := CreateDomButton('Publish (CAS)',
      'muse-btn muse-btn-sm muse-btn-primary');
    LBtnPublish.disabled := ARev.IsDefault or (not ARev.Validated);
    LBtnPublish.addEventListener('click', @OnPublish);
    LBtnRollback := CreateDomButton('Rollback', 'muse-btn muse-btn-sm');
    LBtnRollback.disabled := ARev.IsDefault or (not ARev.Validated);
    LBtnRollback.addEventListener('click', @OnRollback);
    LActRow.appendChild(LBtnPublish);
    LActRow.appendChild(LBtnRollback);
    LActCell.appendChild(LActRow);
    LRow.appendChild(LActCell);
    LRevTbody.appendChild(LRow);
  end;

begin
  LRenderedModel := FState.AdminModelId;
  LRenderedDefault := FState.ModelDefaultRevision;
  LRevCard := CreateTag('div', 'muse-card');
  LRevCard.appendChild(CreateTextTag('h3', 'muse-card-title',
    'Release Controls (Guarded CAS Publish, Rollback & Retention)'));
  LRevGrid := CreateTag('div', 'muse-form-grid');
  SetLength(LModelNames, Length(FState.Models));
  for I := 0 to Length(FState.Models) - 1 do
  begin
    LModelNames[I] := FState.Models[I].ModelId;
  end;
  LModelSel := CreateSelect('muse-select');
  PopulateSelect(LModelSel, LModelNames, FState.AdminModelId);
  LModelSel.addEventListener('change', @OnModelChange);

  LReasonInput := TJSHTMLInputElement(document.createElement('input'));
  LReasonInput.className := 'muse-input';
  LReasonInput.value := FReleaseReasonInput;
  LReasonInput.placeholder := 'Audit reason for publish / rollback';

  LBtnRefresh := CreateDomButton('Refresh Revisions', 'muse-btn');
  LBtnRefresh.addEventListener('click', @OnRefresh);

  LBtnCollect := CreateDomButton('Collect Unreferenced', 'muse-btn');
  LBtnCollect.disabled := (LRenderedModel = '') or (LRenderedDefault = '');
  LBtnCollect.addEventListener('click', @OnCollect);

  LRevGrid.appendChild(LModelSel);
  LRevGrid.appendChild(LReasonInput);
  LRevGrid.appendChild(LBtnRefresh);
  LRevGrid.appendChild(LBtnCollect);
  LRevCard.appendChild(LRevGrid);
  LRevCard.appendChild(CreateTextTag('p', 'muse-muted',
    'Expected current default (CAS guard): ' + FState.ModelDefaultRevision));

  LRevTbl := CreateTag('table', 'muse-table');
  LRevThead := CreateTag('thead', '');
  LRevTr := CreateTag('tr', '');
  LRevTr.appendChild(CreateTextTag('th', '', 'Revision'));
  LRevTr.appendChild(CreateTextTag('th', '', 'Role'));
  LRevTr.appendChild(CreateTextTag('th', '', 'Full Validation'));
  LRevTr.appendChild(CreateTextTag('th', '', 'Argo Format'));
  LRevTr.appendChild(CreateTextTag('th', '', 'Pins'));
  LRevTr.appendChild(CreateTextTag('th', '', 'Counts'));
  LRevTr.appendChild(CreateTextTag('th', '', 'Actions'));
  LRevThead.appendChild(LRevTr);
  LRevTbl.appendChild(LRevThead);
  LRevTbody := CreateTag('tbody', '');
  for I := 0 to Length(FState.Revisions) - 1 do
  begin
    AddRevisionRow(FState.Revisions[I]);
  end;
  LRevTbl.appendChild(LRevTbody);
  LRevCard.appendChild(LRevTbl);
  AHost.appendChild(LRevCard);

  { Recover Orphan Pin Card }
  LPinCard := CreateTag('div', 'muse-card');
  LPinCard.appendChild(CreateTextTag('h3', 'muse-card-title',
    'Audited Orphan Pin Recovery'));
  LPinGrid := CreateTag('div', 'muse-form-grid');
  LPinToken := TJSHTMLInputElement(document.createElement('input'));
  LPinToken.className := 'muse-input';
  LPinToken.placeholder := 'pin_token';
  LPinReason := TJSHTMLInputElement(document.createElement('input'));
  LPinReason.className := 'muse-input';
  LPinReason.placeholder := 'Recovery audit reason';
  LBtnRecover := CreateDomButton('Recover Orphan Pin',
    'muse-btn muse-btn-danger');
  LBtnRecover.addEventListener('click', @OnRecoverPin);
  LPinGrid.appendChild(LPinToken);
  LPinGrid.appendChild(LPinReason);
  LPinGrid.appendChild(LBtnRecover);
  LPinCard.appendChild(LPinGrid);
  AHost.appendChild(LPinCard);

  { Release Audit Log }
  LAuditCard := CreateTag('div', 'muse-card');
  LAuditCard.appendChild(CreateTextTag('h3', 'muse-card-title',
    'Release Audit Log'));
  LAuditTbl := CreateTag('table', 'muse-table');
  LAuditThead := CreateTag('thead', '');
  LAuditTr := CreateTag('tr', '');
  LAuditTr.appendChild(CreateTextTag('th', '', 'UTC'));
  LAuditTr.appendChild(CreateTextTag('th', '', 'Actor'));
  LAuditTr.appendChild(CreateTextTag('th', '', 'Action'));
  LAuditTr.appendChild(CreateTextTag('th', '', 'Transition'));
  LAuditTr.appendChild(CreateTextTag('th', '', 'Result'));
  LAuditTr.appendChild(CreateTextTag('th', '', 'Reason'));
  LAuditThead.appendChild(LAuditTr);
  LAuditTbl.appendChild(LAuditThead);
  LAuditTbody := CreateTag('tbody', '');
  for I := 0 to Length(FState.AuditEntries) - 1 do
  begin
    LAuditRow := CreateTag('tr', '');
    LAuditRow.appendChild(CreateTextTag('td', 'muse-mono',
      IntToStr(FState.AuditEntries[I].Utc)));
    LAuditRow.appendChild(CreateTextTag('td', '',
      FState.AuditEntries[I].Actor));
    LAuditRow.appendChild(CreateTextTag('td', 'muse-mono',
      FState.AuditEntries[I].Action));
    LAuditRow.appendChild(CreateTextTag('td', 'muse-mono',
      FState.AuditEntries[I].SourceRevision + ' -> ' +
      FState.AuditEntries[I].TargetRevision));
    LAuditRow.appendChild(CreateTextTag('td', 'muse-mono',
      FState.AuditEntries[I].ResultText));
    LAuditRow.appendChild(CreateTextTag('td', '',
      FState.AuditEntries[I].Reason));
    LAuditTbody.appendChild(LAuditRow);
  end;
  LAuditTbl.appendChild(LAuditTbody);
  LAuditCard.appendChild(LAuditTbl);
  AHost.appendChild(LAuditCard);
end;

procedure TMuseBrowserUi.OnModeSignInClick(const AElement: INyxElement;
  const AEvent: TElementEvent);
begin
  if (AElement = nil) or (AEvent = evClick) then
  begin
    { Keep parameters referenced. }
  end;
  FAuthBootstrapMode := False;
  SetAuthNotice('', False);
  RenderAuthState;
end;

procedure TMuseBrowserUi.OnModeBootstrapClick(const AElement: INyxElement;
  const AEvent: TElementEvent);
begin
  if (AElement = nil) or (AEvent = evClick) then
  begin
    { Keep parameters referenced. }
  end;
  FAuthBootstrapMode := True;
  SetAuthNotice(
    'One-time local bootstrap creates the first administrator account.', False);
  RenderAuthState;
end;

procedure TMuseBrowserUi.OnAuthKeyDown(AEvent: TJSEvent);
var
  LKeyEv: TJSKeyboardEvent;
begin
  LKeyEv := TJSKeyboardEvent(AEvent);
  if (LKeyEv.Key = 'Enter') and not LKeyEv.isComposing then
  begin
    LKeyEv.preventDefault;
    OnAuthSubmitClick(nil, evClick);
  end;
end;

procedure TMuseBrowserUi.OnAuthSubmitClick(const AElement: INyxElement;
  const AEvent: TElementEvent);
var
  LPass: String;
  LUser: String;
begin
  if (AElement = nil) or (AEvent = evClick) then
  begin
    { Keep parameters referenced. }
  end;
  if FAuthPending or FState.IsSignedIn then
  begin
    Exit;
  end;
  LUser := Trim(FAuthUserInput.Text);
  LPass := FAuthPassInput.Text;
  if (LUser = '') or (LPass = '') then
  begin
    SetAuthNotice('Username and password are required.', True);
    Exit;
  end;
  SetAuthPending(True);
  if FAuthBootstrapMode then
  begin
    SetAuthNotice('Creating initial administrator...', False);
    FApi.BootstrapAdmin(LUser, LPass, @OnBootstrapDone);
  end
  else
  begin
    SetAuthNotice('Signing in...', False);
    FApi.SignIn(LUser, LPass, @OnSignInDone);
  end;
end;

procedure TMuseBrowserUi.OnHealthDone(const AOk: Boolean;
  const AProtocol: Integer; const AError: String);
begin
  if AOk and (AProtocol = 1) then
  begin
    Exit;
  end;
  SetAuthNotice('Service health check failed: ' + AError, True);
end;

procedure TMuseBrowserUi.OnBootstrapDone(const AOk: Boolean;
  const AStatus, AError: String; const AAccount: TBrowserAccount);
begin
  SetAuthPending(False);
  if AOk then
  begin
    FAuthBootstrapMode := False;
    RenderAuthState;
    SetAuthNotice('Administrator "' + AAccount.Username +
      '" created. Sign in now.', False);
  end
  else
  begin
    SetAuthNotice('Bootstrap failed [' + AStatus + ']: ' + AError, True);
  end;
end;

procedure TMuseBrowserUi.OnSignInDone(const AOk: Boolean;
  const AStatus, AError, AToken: String; const AAccount: TBrowserAccount);
begin
  SetAuthPending(False);
  if AOk then
  begin
    FAuthPassInput.UpdateText('');
    SetAuthNotice('', False);
    FApi.InvalidateSession;
    FState.SetSession(AToken, AAccount);
    RenderAll;
    RefreshModelsAndBranches;
  end
  else
  begin
    SetAuthNotice('Sign in failed [' + AStatus + ']: ' + AError, True);
  end;
end;

procedure TMuseBrowserUi.OnSignOutClick(const AElement: INyxElement;
  const AEvent: TElementEvent);
var
  LToken: String;
begin
  if (AElement = nil) or (AEvent = evClick) then
  begin
    { Keep parameters referenced. }
  end;
  LToken := FState.SessionToken;
  FApi.InvalidateSession;
  StopJobPolling;
  FState.ClearAllPrivateState;
  FJobModelInput := nil;
  FJobSelectionInput := nil;
  FJobBaseInput := nil;
  FJobTargetInput := nil;
  FJobModeInput := nil;
  FJobRequestInput := nil;
  FJobCloudInput := nil;
  FJobDraftModel := '';
  FJobDraftSelection := '';
  FJobDraftBase := '';
  FJobDraftTarget := '';
  FJobDraftMode := 'rebuild';
  FJobDraftClouds := True;
  FUserPill.UpdateText('');
  FBranchStripText.UpdateText('');
  FSwitchSummary.UpdateText('');
  FDeleteSummary.UpdateText('');
  FRetryTitle.UpdateText('');
  FRetryDetail.UpdateText('');
  FPendingBar.UpdateText('');
  ClearDomChildren(FModelSelect);
  ClearDomChildren(FRevisionSelect);
  FSwitchFreshBtn.UpdateEnabled(True);
  FSwitchForkBtn.UpdateEnabled(True);
  FSwitchCancelBtn.UpdateEnabled(True);
  FSelectedJobId := '';
  FLastUploadStatus := '';
  FLastJobRequestId := '';
  FReleaseReasonInput := 'admin release update';
  FSwitchTargetModel := '';
  FSwitchTargetRev := '';
  FSwitchParentTurnId := '';
  FDeleteTargetBranchId := '';
  FRenameTargetBranchId := '';
  ClearChatNotice;
  FComposerInput.UpdateText('');
  FAuthUserInput.UpdateText('');
  FAuthPassInput.UpdateText('');
  FHistorySearchInput.UpdateText('');
  FSwitchTitleInput.UpdateText('');
  FSwitchErrorText.UpdateText('');
  FRenameInput.UpdateText('');
  FCheckpointFileInput.value := '';
  ResetGenerationOptions;
  FHistoryArchivedChk.UpdateChecked(False);
  SetHistoryNotice('', False);
  SetAdminNotice('', False);
  UnmountAdminControls;
  RenderAll;
  SetAuthNotice('Signed out.', False);
  if LToken <> '' then
  begin
    FApi.SignOut(LToken, @OnSignOutDone);
  end;
end;

procedure TMuseBrowserUi.OnSignOutDone(const AOk: Boolean;
  const AStatus, AError: String);
begin
  if AOk or (AStatus <> '') or (AError <> '') then
  begin
    { Local browser state is already cleared unconditionally. }
  end;
end;

procedure TMuseBrowserUi.RefreshModelsAndBranches;
begin
  if not FState.IsSignedIn then
  begin
    Exit;
  end;
  FApi.ListModels(FState.SessionToken, @OnModelsDone);
  FApi.ListBranches(FState.SessionToken, FState.HistoryQuery,
    FState.IncludeArchived, @OnBranchesDone);
end;

procedure TMuseBrowserUi.OnModelsDone(const AOk: Boolean;
  const AStatus, AError: String; const AModels: TBrowserModels);
begin
  if not FState.IsSignedIn then
  begin
    Exit;
  end;
  if AOk then
  begin
    FState.SetModels(AModels);
    RenderAll;
  end
  else if AStatus = 'unauthorized' then
  begin
    OnSignOutClick(nil, evClick);
    SetAuthNotice('Session expired or invalidated. Please sign in again.',
      True);
  end
  else
  begin
    SetHistoryNotice('Failed loading models: ' + AError, True);
  end;
end;

procedure TMuseBrowserUi.OnBranchesDone(const AOk: Boolean;
  const AStatus, AError: String; const ABranches: TBrowserBranches);
begin
  if not FState.IsSignedIn then
  begin
    Exit;
  end;
  if AOk then
  begin
    FState.SetBranches(ABranches);
    SetHistoryNotice('', False);
    RenderHistoryList;
  end
  else if AStatus = 'unauthorized' then
  begin
    OnSignOutClick(nil, evClick);
    SetAuthNotice('Session expired or invalidated. Please sign in again.',
      True);
  end
  else
  begin
    SetHistoryNotice('History load failed [' + AStatus + ']: ' + AError, True);
  end;
end;

procedure TMuseBrowserUi.OnModelSelectChange(AEvent: TJSEvent);
var
  LModel: TBrowserModelInfo;
  LTargetModel: String;
  LTargetRev: String;
begin
  if AEvent = nil then
  begin
    { Keep parameter referenced. }
  end;
  LTargetModel := FModelSelect.value;
  LTargetRev := '';
  if FState.FindModel(LTargetModel, LModel) then
  begin
    if LModel.DefaultRevision <> '' then
    begin
      LTargetRev := LModel.DefaultRevision;
    end
    else if Length(LModel.Revisions) > 0 then
    begin
      LTargetRev := LModel.Revisions[0];
    end;
  end;
  if FState.NeedsModelSwitchPrompt(LTargetModel, LTargetRev) then
  begin
    OpenSwitchModal(LTargetModel, LTargetRev, FState.ActiveBranch.TipTurnId);
  end
  else
  begin
    FState.SelectModel(LTargetModel, LTargetRev);
    ClearChatNotice;
    RenderAll;
  end;
end;

procedure TMuseBrowserUi.OnRevisionSelectChange(AEvent: TJSEvent);
var
  LTargetModel: String;
  LTargetRev: String;
begin
  if AEvent = nil then
  begin
    { Keep parameter referenced. }
  end;
  LTargetModel := FModelSelect.value;
  LTargetRev := FRevisionSelect.value;
  if FState.NeedsModelSwitchPrompt(LTargetModel, LTargetRev) then
  begin
    OpenSwitchModal(LTargetModel, LTargetRev, FState.ActiveBranch.TipTurnId);
  end
  else
  begin
    FState.SelectModel(LTargetModel, LTargetRev);
    ClearChatNotice;
    RenderAll;
  end;
end;

procedure TMuseBrowserUi.OnNewChatClick(const AElement: INyxElement;
  const AEvent: TElementEvent);
begin
  if (AElement = nil) or (AEvent = evClick) then
  begin
    { Keep parameters referenced. }
  end;
  if FState.SelectedModelId = '' then
  begin
    Exit;
  end;
  FState.AdminOpen := False;
  FState.Busy := True;
  FState.BusyLabel := 'Starting fresh chat on ' + FState.SelectedModelId +
    '@' + FState.SelectedRevisionId + '...';
  RenderAll;
  FApi.CreateBranch(FState.SessionToken, FState.SelectedModelId,
    FState.SelectedRevisionId, '', @OnCreateBranchDone);
end;

procedure TMuseBrowserUi.OnCreateBranchDone(const AOk: Boolean;
  const AStatus, AError: String; const ABranch: TBrowserBranchInfo);
begin
  FState.Busy := False;
  if AOk then
  begin
    ClearChatNotice;
    FState.StartFreshBranchLocal(ABranch);
    FState.HistoryOpen := False;
    RenderAll;
    FApi.ListBranches(FState.SessionToken, FState.HistoryQuery,
      FState.IncludeArchived, @OnBranchesDone);
  end
  else
  begin
    ShowChatNotice('Could not start fresh chat [' + AStatus + ']', AError);
    RenderAll;
  end;
end;

procedure TMuseBrowserUi.OnComposerKeyDown(AEvent: TJSEvent);
var
  LKeyEv: TJSKeyboardEvent;
begin
  LKeyEv := TJSKeyboardEvent(AEvent);
  if (LKeyEv.Key = 'Enter') and (not LKeyEv.shiftKey) and
      not LKeyEv.isComposing then
  begin
    LKeyEv.preventDefault;
    OnSendClick(nil, evClick);
  end;
end;

procedure TMuseBrowserUi.OnSendClick(const AElement: INyxElement;
  const AEvent: TElementEvent);
var
  LBytes: TByteArray;
  LHexErr: String;
  LOpts: TBrowserGenOptions;
  LRawText: String;
  LReq: TBrowserGenerateRequest;
begin
  if (AElement = nil) or (AEvent = evClick) then
  begin
    { Keep parameters referenced. }
  end;
  if FState.Busy or (not FState.IsSignedIn) then
  begin
    Exit;
  end;
  if (FState.SelectedModelId = '') or (FState.SelectedRevisionId = '') then
  begin
    ShowChatNotice('Model selection required',
      'Select a published model and exact revision before sending.');
    RenderRetryAndPending;
    Exit;
  end;

  LRawText := FComposerInput.Text;
  if FChkRawHex.Checked then
  begin
    if not TryParseHexBytes(LRawText, LBytes, LHexErr) then
    begin
      ShowChatNotice('Invalid Raw Hex Prompt', LHexErr);
      RenderRetryAndPending;
      Exit;
    end;
  end
  else
  begin
    LBytes := EncodeUtf8Bytes(LRawText);
  end;

  ClearChatNotice;
  LOpts := ReadOptionsFromInputs;
  LReq := FState.BuildTurnRequest(LBytes,
    FState.ShowAdvancedOptions or FState.AdaptiveWork, LOpts);
  ExecuteGenerateRequest(LReq);
end;

procedure TMuseBrowserUi.ExecuteGenerateRequest(
  const ARequest: TBrowserGenerateRequest);
var
  LReqCopy: TBrowserGenerateRequest;

  procedure Done(const AOk: Boolean; const AStatus, AError: String;
    const AHasResponse: Boolean; const AResponse: TBrowserGenerateResponse);
  begin
    if not FState.IsSignedIn then
    begin
      Exit;
    end;
    FState.Busy := False;
    if AOk and AResponse.Committed then
    begin
      FComposerInput.UpdateText('');
      FState.RecordCommittedTurn(LReqCopy, AResponse);
      RenderAll;
      FApi.ListBranches(FState.SessionToken, FState.HistoryQuery,
        FState.IncludeArchived, @OnBranchesDone);
    end
    else
    begin
      if AStatus = 'unauthorized' then
      begin
        OnSignOutClick(nil, evClick);
        SetAuthNotice('Session expired or invalidated. Sign in again.', True);
        Exit;
      end;
      { Keep composer intact, DO NOT append bubble, DO NOT advance tip! }
      FState.RecordFailedTurn(LReqCopy, AStatus, AError, AHasResponse,
        AResponse);
      RenderRetryAndPending;
    end;
  end;

begin
  LReqCopy := ARequest;
  LReqCopy.PromptBytes := CopyBytes(ARequest.PromptBytes);
  FState.Busy := True;
  FState.BusyLabel := 'Waiting for ' + LReqCopy.ModelId + '@' +
    LReqCopy.RevisionId + ' (' + FormatByteCount(Length(LReqCopy.PromptBytes)) +
    ')...';
  RenderRetryAndPending;
  FApi.GenerateTurn(FState.SessionToken, LReqCopy, @Done);
end;

procedure TMuseBrowserUi.OnRetryClick(const AElement: INyxElement;
  const AEvent: TElementEvent);
begin
  if (AElement = nil) or (AEvent = evClick) then
  begin
    { Keep parameters referenced. }
  end;
  if FState.Busy or (not FState.PendingRetry.Active) or
      (FState.PendingRetry.Request.RequestId = '') then
  begin
    Exit;
  end;
  { Reuse the EXACT stored RequestId, selectors, prompt bytes, and options! }
  ExecuteGenerateRequest(FState.PendingRetry.Request);
end;

procedure TMuseBrowserUi.OnDismissRetryClick(const AElement: INyxElement;
  const AEvent: TElementEvent);
begin
  if (AElement = nil) or (AEvent = evClick) then
  begin
    { Keep parameters referenced. }
  end;
  ClearChatNotice;
  FState.ClearPendingRetry;
  RenderRetryAndPending;
end;

procedure TMuseBrowserUi.OnToggleAdvClick(const AElement: INyxElement;
  const AEvent: TElementEvent);
begin
  if (AElement = nil) or (AEvent = evClick) then
  begin
    { Keep parameters referenced. }
  end;
  FState.ShowAdvancedOptions := not FState.ShowAdvancedOptions;
  SetHidden(NyxEl(FAdvPanel), not FState.ShowAdvancedOptions);
end;

procedure TMuseBrowserUi.OnAdaptiveWorkClick(const AElement: INyxElement;
  const AEvent: TElementEvent);
begin
  if (AElement = nil) or (AEvent = evClick) then
  begin
    { Keep parameters referenced. }
  end;
  FState.AdaptiveWork := FOptAdaptive.Checked;
  SetHidden(NyxEl(FManualWorkPanel), FState.AdaptiveWork);
end;

procedure TMuseBrowserUi.OnLoadMoreTurnsClick(const AElement: INyxElement;
  const AEvent: TElementEvent);
begin
  if (AElement = nil) or (AEvent = evClick) then
  begin
    { Keep parameters referenced. }
  end;
  if FState.ActiveBranch.BranchId = '' then
  begin
    Exit;
  end;
  LoadBranchTranscript(FState.ActiveBranch, True);
end;

procedure TMuseBrowserUi.LoadBranchTranscript(
  const ABranch: TBrowserBranchInfo; const ALoadOlder: Boolean);
var
  LLimit: Integer;
  LOffset: Integer;

  procedure StalePage;
  begin
    FState.Busy := False;
    if FState.HistoryOpen then
    begin
      SetHistoryNotice('Conversation changed. Refresh history and open it again.', True);
    end
    else
    begin
      ShowChatNotice('Conversation changed', 'Open it again from History.');
    end;
    RenderRetryAndPending;
  end;

  procedure Done(const AOk: Boolean; const AStatus, AError: String;
    const ATurns: TBrowserTurns; const ATotal: Integer);
  var
    LCombined: TBrowserTurns;
    LIndex: Integer;
    LPageSize: Integer;
    LScroll: TJSElement;
    LVisibleHeight: Double;
  begin
    if not AOk then
    begin
      FState.Busy := False;
      if FState.HistoryOpen then
      begin
        SetHistoryNotice('Failed opening branch [' + AStatus + '] ' + AError, True);
      end
      else
      begin
        ShowChatNotice('Could not load conversation', AError);
      end;
      RenderRetryAndPending;
      Exit;
    end;

    { The service counts from the root. The initial page supplies the total.
      Fetch the tail once for long branches before allowing a continuation. }
    LPageSize := Length(ATurns);
    if (not ALoadOlder) and (LOffset = 0) and (ATotal > CDefaultPageLimit) then
    begin
      LOffset := ATotal - CDefaultPageLimit;
      FApi.ListBranchTurns(FState.SessionToken, ABranch.BranchId, LOffset,
        CDefaultPageLimit, @Done);
      Exit;
    end;
    LScroll := NyxEl(FTranscriptScroll);
    LVisibleHeight := LScroll.scrollHeight - LScroll.scrollTop;
    if ALoadOlder then
    begin
      if (FState.TurnsTotal <> ATotal) or (LPageSize <> LLimit) or
          (LPageSize = 0) or (Length(FState.Turns) = 0) or
          (ATurns[LPageSize - 1].TurnId <> FState.Turns[0].ParentTurnId) then
      begin
        StalePage;
        Exit;
      end;
      SetLength(LCombined, LPageSize + Length(FState.Turns));
      for LIndex := 0 to LPageSize - 1 do
      begin
        LCombined[LIndex] := ATurns[LIndex];
      end;
      for LIndex := 0 to Length(FState.Turns) - 1 do
      begin
        LCombined[LPageSize + LIndex] := FState.Turns[LIndex];
      end;
      FState.SetActiveBranchTurns(ABranch, LCombined, ATotal);
    end
    else
    begin
      if (LOffset + LPageSize <> ATotal) or
          ((LPageSize = 0) and (ABranch.TipTurnId <> '')) or
          ((LPageSize > 0) and (ATurns[LPageSize - 1].TurnId <> ABranch.TipTurnId)) then
      begin
        StalePage;
        Exit;
      end;
      FState.SetActiveBranchTurns(ABranch, ATurns, ATotal);
    end;
    ClearChatNotice;
    FState.Busy := False;
    FState.HistoryOpen := False;
    FState.AdminOpen := False;
    RenderAll;
    if ALoadOlder then
    begin
      LScroll.scrollTop := Round(LScroll.scrollHeight - LVisibleHeight);
    end;
  end;

begin
  if FState.Busy or (not FState.IsSignedIn) then
  begin
    Exit;
  end;
  LOffset := 0;
  LLimit := CDefaultPageLimit;
  if ALoadOlder then
  begin
    LOffset := FState.TurnsTotal - Length(FState.Turns);
    if LOffset <= 0 then
    begin
      Exit;
    end;
    if LLimit > LOffset then
    begin
      LLimit := LOffset;
    end;
    Dec(LOffset, LLimit);
  end;
  FState.Busy := True;
  FState.BusyLabel := 'Loading conversation…';
  RenderRetryAndPending;
  FApi.ListBranchTurns(FState.SessionToken, ABranch.BranchId, LOffset, LLimit, @Done);
end;

procedure TMuseBrowserUi.OnHistoryOpenClick(const AElement: INyxElement;
  const AEvent: TElementEvent);
begin
  if (AElement = nil) or (AEvent = evClick) then
  begin
    { Keep parameters referenced. }
  end;
  FState.HistoryOpen := True;
  SetHidden(NyxEl(FHistoryBackdrop), False);
  FApi.ListBranches(FState.SessionToken, FState.HistoryQuery,
    FState.IncludeArchived, @OnBranchesDone);
end;

procedure TMuseBrowserUi.OnHistoryCloseClick(const AElement: INyxElement;
  const AEvent: TElementEvent);
begin
  if (AElement = nil) or (AEvent = evClick) then
  begin
    { Keep parameters referenced. }
  end;
  FState.HistoryOpen := False;
  SetHidden(NyxEl(FHistoryBackdrop), True);
end;

procedure TMuseBrowserUi.OnHistorySearchClick(const AElement: INyxElement;
  const AEvent: TElementEvent);
begin
  if (AElement = nil) or (AEvent = evClick) then
  begin
    { Keep parameters referenced. }
  end;
  FState.HistoryQuery := Trim(FHistorySearchInput.Text);
  FState.IncludeArchived := FHistoryArchivedChk.Checked;
  FApi.ListBranches(FState.SessionToken, FState.HistoryQuery,
    FState.IncludeArchived, @OnBranchesDone);
end;

procedure TMuseBrowserUi.OnHistoryRefreshClick(const AElement: INyxElement;
  const AEvent: TElementEvent);
begin
  OnHistorySearchClick(AElement, AEvent);
end;

procedure TMuseBrowserUi.OnCheckpointImportClick(const AElement: INyxElement;
  const AEvent: TElementEvent);
var
  LBlob: TJsBlobFile;
  LFile: TJSFile;
  LModelId: String;
  LToken: String;

  function OnBuf(AVal: JSValue): JSValue;
  var
    LBytes: TByteArray;
    LView: TJSUint8Array;
  begin
    Result := nil;
    if (LToken <> FState.SessionToken) or (LModelId <> FState.SelectedModelId) then
    begin
      Exit;
    end;
    LView := TJSUint8Array.new(TJSArrayBuffer(AVal));
    LBytes := Uint8ArrayToBytes(LView);
    SetHistoryNotice('Importing checkpoint (' +
      FormatByteCount(Length(LBytes)) + ')...', False);
    FApi.ImportCheckpoint(LToken, LModelId, '',
      LBytes, @OnCheckpointImportDone);
  end;

  function OnErr(AVal: JSValue): JSValue;
  begin
    Result := nil;
    if AVal = nil then
    begin
      { Keep parameter referenced. }
    end;
    if LToken = FState.SessionToken then
    begin
      SetHistoryNotice('Could not read checkpoint file.', True);
    end;
  end;

begin
  if (AElement = nil) or (AEvent = evClick) then
  begin
    { Keep parameters referenced. }
  end;
  if (FCheckpointFileInput.files = nil) or
      (FCheckpointFileInput.files.length < 1) then
  begin
    SetHistoryNotice('Select a .ctx checkpoint file first.', True);
    Exit;
  end;
  LToken := FState.SessionToken;
  LModelId := FState.SelectedModelId;
  LFile := FCheckpointFileInput.files[0];
  LBlob := TJsBlobFile(LFile);
  LBlob.ArrayBufferPromise._then(@OnBuf, @OnErr);
end;

procedure TMuseBrowserUi.OnCheckpointImportDone(const AOk: Boolean;
  const AStatus, AError: String; const ATurn: TBrowserTurn);
var
  LBranch: TBrowserBranchInfo;
begin
  if AOk then
  begin
    SetHistoryNotice('Imported checkpoint turn ' + ATurn.TurnId +
      ' onto branch ' + ATurn.BranchId + '.', False);
    LBranch := Default(TBrowserBranchInfo);
    LBranch.BranchId := ATurn.BranchId;
    LBranch.ModelId := ATurn.ModelId;
    LBranch.RevisionId := ATurn.RevisionId;
    LBranch.TipTurnId := ATurn.TurnId;
    FApi.ListBranches(FState.SessionToken, FState.HistoryQuery,
      FState.IncludeArchived, @OnBranchesDone);
    LoadBranchTranscript(LBranch);
  end
  else
  begin
    SetHistoryNotice('Checkpoint import failed [' + AStatus + ']: ' + AError,
      True);
  end;
end;

procedure TMuseBrowserUi.ExportTurnCheckpoint(const ATurnId: String);
begin
  FApi.ExportCheckpoint(FState.SessionToken, ATurnId, @OnCheckpointExportDone);
end;

procedure TMuseBrowserUi.OnCheckpointExportDone(const AOk: Boolean;
  const AStatus, AError, AReference: String; const AVersion: Integer;
  const ABytes: TByteArray);
var
  LFileName: String;
begin
  if AOk then
  begin
    LFileName := AReference + '-v' + IntToStr(AVersion) + '.ctx';
    TriggerBinaryDownload(LFileName, ABytes);
  end
  else
  begin
    SetHistoryNotice('Checkpoint export failed [' + AStatus + ']: ' + AError,
      True);
  end;
end;

procedure TMuseBrowserUi.OpenDeleteModal(const ABranch: TBrowserBranchInfo);
var
  LName: String;
begin
  FDeleteTargetBranchId := ABranch.BranchId;
  LName := ABranch.Title;
  if LName = '' then
  begin
    LName := ABranch.BranchId;
  end;
  FDeleteSummary.UpdateText('Delete "' + LName + '" (' + ABranch.ModelId + '@' +
    ABranch.RevisionId + ')? Direct access and search will lose this ' +
    'conversation. Any surviving child branches will keep inherited ' +
    'immutable turns and remain independently resumable.');
  SetHidden(NyxEl(FDeleteBackdrop), False);
end;

procedure TMuseBrowserUi.OnDeleteCancelClick(const AElement: INyxElement;
  const AEvent: TElementEvent);
begin
  if (AElement = nil) or (AEvent = evClick) then
  begin
    { Keep parameters referenced. }
  end;
  FDeleteTargetBranchId := '';
  SetHidden(NyxEl(FDeleteBackdrop), True);
end;

procedure TMuseBrowserUi.OnDeleteConfirmClick(const AElement: INyxElement;
  const AEvent: TElementEvent);
begin
  if (AElement = nil) or (AEvent = evClick) then
  begin
    { Keep parameters referenced. }
  end;
  if FDeleteTargetBranchId = '' then
  begin
    Exit;
  end;
  FApi.DeleteBranch(FState.SessionToken, FDeleteTargetBranchId,
    @OnDeleteBranchDone);
end;

procedure TMuseBrowserUi.OnDeleteBranchDone(const AOk: Boolean;
  const AStatus, AError: String);
var
  LEmptyBranch: TBrowserBranchInfo;
begin
  SetHidden(NyxEl(FDeleteBackdrop), True);
  if AOk then
  begin
    if FState.ActiveBranch.BranchId = FDeleteTargetBranchId then
    begin
      LEmptyBranch := Default(TBrowserBranchInfo);
      FState.StartFreshBranchLocal(LEmptyBranch);
    end;
    FDeleteTargetBranchId := '';
    SetHistoryNotice('Conversation deleted.', False);
    RenderAll;
    FApi.ListBranches(FState.SessionToken, FState.HistoryQuery,
      FState.IncludeArchived, @OnBranchesDone);
  end
  else
  begin
    SetHistoryNotice('Delete failed [' + AStatus + ']: ' + AError, True);
  end;
end;

procedure TMuseBrowserUi.OpenRenameModal(const ABranch: TBrowserBranchInfo);
begin
  FRenameTargetBranchId := ABranch.BranchId;
  FRenameInput.UpdateText(ABranch.Title);
  SetHidden(NyxEl(FRenameBackdrop), False);
end;

procedure TMuseBrowserUi.OnRenameCancelClick(const AElement: INyxElement;
  const AEvent: TElementEvent);
begin
  if (AElement = nil) or (AEvent = evClick) then
  begin
    { Keep parameters referenced. }
  end;
  FRenameTargetBranchId := '';
  SetHidden(NyxEl(FRenameBackdrop), True);
end;

procedure TMuseBrowserUi.OnRenameSaveClick(const AElement: INyxElement;
  const AEvent: TElementEvent);
begin
  if (AElement = nil) or (AEvent = evClick) then
  begin
    { Keep parameters referenced. }
  end;
  if FRenameTargetBranchId = '' then
  begin
    Exit;
  end;
  FApi.RenameBranch(FState.SessionToken, FRenameTargetBranchId,
    Trim(FRenameInput.Text), @OnRenameBranchDone);
end;

procedure TMuseBrowserUi.OnRenameBranchDone(const AOk: Boolean;
  const AStatus, AError: String; const ABranch: TBrowserBranchInfo);
begin
  SetHidden(NyxEl(FRenameBackdrop), True);
  if AOk then
  begin
    if FState.ActiveBranch.BranchId = ABranch.BranchId then
    begin
      FState.ActiveBranch := ABranch;
      RenderBranchStrip;
    end;
    SetHistoryNotice('Renamed conversation.', False);
    FApi.ListBranches(FState.SessionToken, FState.HistoryQuery,
      FState.IncludeArchived, @OnBranchesDone);
  end
  else
  begin
    SetHistoryNotice('Rename failed [' + AStatus + ']: ' + AError, True);
  end;
end;

procedure TMuseBrowserUi.ToggleArchiveBranch(const ABranch: TBrowserBranchInfo);
begin
  FApi.ArchiveBranch(FState.SessionToken, ABranch.BranchId,
    not ABranch.Archived, @OnArchiveBranchDone);
end;

procedure TMuseBrowserUi.OnArchiveBranchDone(const AOk: Boolean;
  const AStatus, AError: String; const ABranch: TBrowserBranchInfo);
begin
  if AOk then
  begin
    if FState.ActiveBranch.BranchId = ABranch.BranchId then
    begin
      FState.ActiveBranch := ABranch;
      RenderBranchStrip;
    end;
    SetHistoryNotice('Updated archive state.', False);
    FApi.ListBranches(FState.SessionToken, FState.HistoryQuery,
      FState.IncludeArchived, @OnBranchesDone);
  end
  else
  begin
    SetHistoryNotice('Archive toggle failed [' + AStatus + ']: ' + AError,
      True);
  end;
end;

procedure TMuseBrowserUi.OpenSwitchModal(const ATargetModel, ATargetRev,
  AParentTurnId: String);
begin
  if FState.Busy then
  begin
    RenderHeaderPickers;
    Exit;
  end;
  FSwitchTargetModel := ATargetModel;
  FSwitchTargetRev := ATargetRev;
  FSwitchParentTurnId := AParentTurnId;
  FSwitchTitleInput.UpdateText('');
  FSwitchErrorText.UpdateText('');
  SetHidden(NyxEl(FSwitchErrorText), True);
  FSwitchSummary.UpdateText('Switch from ' + FState.ActiveBranch.ModelId +
    '@' + FState.ActiveBranch.RevisionId + ' to ' + ATargetModel + '@' +
    ATargetRev + '? Your original conversation branch stays untouched ' +
    'whichever path you choose.');
  SetHidden(NyxEl(FSwitchBackdrop), False);
end;

procedure TMuseBrowserUi.CloseSwitchModal(const ARevertPicker: Boolean);
begin
  SetHidden(NyxEl(FSwitchBackdrop), True);
  if ARevertPicker and (FState.ActiveBranch.BranchId <> '') then
  begin
    FState.SelectModel(FState.ActiveBranch.ModelId,
      FState.ActiveBranch.RevisionId);
    RenderHeaderPickers;
  end;
end;

procedure TMuseBrowserUi.OnSwitchCancelClick(const AElement: INyxElement;
  const AEvent: TElementEvent);
begin
  if (AElement = nil) or (AEvent = evClick) then
  begin
    { Keep parameters referenced. }
  end;
  CloseSwitchModal(True);
end;

procedure TMuseBrowserUi.OnSwitchFreshClick(const AElement: INyxElement;
  const AEvent: TElementEvent);
begin
  if (AElement = nil) or (AEvent = evClick) then
  begin
    { Keep parameters referenced. }
  end;
  { Keep the previous branch and picker together until the service commits. }
  FState.Busy := True;
  FState.BusyLabel := 'Starting a new conversation…';
  CloseSwitchModal(True);
  RenderRetryAndPending;
  FApi.CreateBranch(FState.SessionToken, FSwitchTargetModel, FSwitchTargetRev,
    Trim(FSwitchTitleInput.Text), @OnCreateBranchDone);
end;

procedure TMuseBrowserUi.OnSwitchForkClick(const AElement: INyxElement;
  const AEvent: TElementEvent);
var
  LEmptyBytes: TByteArray;
  LOpts: TBrowserGenOptions;
  LReqId: String;
begin
  if (AElement = nil) or (AEvent = evClick) then
  begin
    { Keep parameters referenced. }
  end;
  SetLength(LEmptyBytes, 0);
  LOpts := ReadOptionsFromInputs;
  LReqId := FState.NextRequestId('fork');
  FSwitchCancelBtn.UpdateEnabled(False);
  FSwitchForkBtn.UpdateEnabled(False);
  FSwitchFreshBtn.UpdateEnabled(False);
  FApi.ForkBranch(FState.SessionToken, FState.ActiveBranch.BranchId,
    FSwitchParentTurnId, FSwitchTargetModel, FSwitchTargetRev,
    Trim(FSwitchTitleInput.Text), LReqId, LEmptyBytes, True,
    FState.ShowAdvancedOptions or FState.AdaptiveWork, FState.AdaptiveWork,
    LOpts, @OnForkBranchDone);
end;

procedure TMuseBrowserUi.OnForkBranchDone(const AOk: Boolean;
  const AStatus, AError: String; const ABranch: TBrowserBranchInfo;
  const AHasResponse: Boolean; const AResponse: TBrowserGenerateResponse);
begin
  FSwitchCancelBtn.UpdateEnabled(True);
  FSwitchForkBtn.UpdateEnabled(True);
  FSwitchFreshBtn.UpdateEnabled(True);
  if AHasResponse and (AResponse.TurnId <> '') then
  begin
    { Response details are loaded cleanly via branch transcript below. }
  end;
  if AOk and (ABranch.BranchId <> '') then
  begin
    CloseSwitchModal(False);
    FApi.ListBranches(FState.SessionToken, FState.HistoryQuery,
      FState.IncludeArchived, @OnBranchesDone);
    LoadBranchTranscript(ABranch);
  end
  else
  begin
    FSwitchErrorText.UpdateText('Contextual branch failed [' + AStatus + ']: ' +
      AError + ' (Original branch remains untouched.)');
    SetHidden(NyxEl(FSwitchErrorText), False);
  end;
end;

procedure TMuseBrowserUi.OnAdminToggleClick(const AElement: INyxElement;
  const AEvent: TElementEvent);
begin
  if (AElement = nil) or (AEvent = evClick) then
  begin
    { Keep parameters referenced. }
  end;
  if not FState.IsAdmin then
  begin
    Exit;
  end;
  FState.AdminOpen := not FState.AdminOpen;
  if FState.AdminOpen then
  begin
    FState.HistoryOpen := False;
    SelectAdminTab(FState.AdminTab);
  end
  else
  begin
    StopJobPolling;
    RenderAll;
  end;
end;

procedure TMuseBrowserUi.SelectAdminTab(const ATab: String);
begin
  if not FState.IsAdmin then
  begin
    Exit;
  end;
  if FState.AdminTab = 'jobs' then
  begin
    CaptureAdminJobDraft;
  end;
  if ATab <> 'jobs' then
  begin
    StopJobPolling;
  end;
  FState.AdminTab := ATab;
  RenderAll;
  if ATab = 'accounts' then
  begin
    RefreshAdminAccounts;
  end
  else if ATab = 'collections' then
  begin
    RefreshAdminCollections;
  end
  else if ATab = 'themis' then
  begin
    RefreshAdminCollections;
  end
  else if ATab = 'jobs' then
  begin
    RefreshAdminJobs;
  end
  else if ATab = 'releases' then
  begin
    RefreshAdminReleases;
  end;
end;

procedure TMuseBrowserUi.RefreshAdminAccounts;
begin
  if not FState.IsAdmin then
  begin
    Exit;
  end;
  FApi.ListAccounts(FState.SessionToken, @OnAdminAccountsDone);
end;

procedure TMuseBrowserUi.OnAdminAccountsDone(const AOk: Boolean;
  const AStatus, AError: String; const AAccounts: TBrowserAccounts);
begin
  if not FState.IsAdmin then
  begin
    Exit;
  end;
  if AOk then
  begin
    FState.SetAdminAccounts(AAccounts);
    if FState.AdminTab = 'accounts' then
    begin
      RenderAdminWorkspace;
    end;
  end
  else
  begin
    SetAdminNotice('Failed listing accounts [' + AStatus + ']: ' + AError,
      True);
  end;
end;

procedure TMuseBrowserUi.RefreshAdminCollections;
var
  LModelId: String;

  procedure Done(const AOk: Boolean; const AStatus, AError: String;
    const ACollections: TBrowserCollections);
  begin
    if (not FState.IsAdmin) or (FState.AdminModelId <> LModelId) then
    begin
      Exit;
    end;
    OnAdminCollectionsDone(AOk, AStatus, AError, ACollections);
  end;

begin
  if not FState.IsAdmin then
  begin
    Exit;
  end;
  LModelId := FState.AdminModelId;
  FApi.ListCollections(FState.SessionToken, LModelId, @Done);
end;

procedure TMuseBrowserUi.OnAdminCollectionsDone(const AOk: Boolean;
  const AStatus, AError: String; const ACollections: TBrowserCollections);
begin
  if not FState.IsAdmin then
  begin
    Exit;
  end;
  if AOk then
  begin
    FState.SetCollections(ACollections);
    if (FState.AdminTab = 'collections') or (FState.AdminTab = 'themis') then
    begin
      RenderAdminWorkspace;
    end;
  end
  else
  begin
    SetAdminNotice('Failed listing collections [' + AStatus + ']: ' + AError,
      True);
  end;
end;

procedure TMuseBrowserUi.StartChunkedFileUpload(const ACollectionId,
  AContribId: String; const AChunkSize: Integer;
  const AReservedForEval: Boolean; const AFile: TJSFile);
var
  LBlob: TJsBlobFile;
  LSessionToken: String;
  LTotalBytes: NativeInt;
  LUploadId: String;

  procedure FinishUpload;

    procedure OnFinish(const AOk: Boolean; const AStatus, AError: String;
      const AItem: TBrowserSourceItem);
    begin
      if FState.SessionToken <> LSessionToken then
      begin
        Exit;
      end;
      if AOk then
      begin
        FLastUploadStatus := 'Uploaded ' + AItem.DisplayName + ' (' +
          FormatByteCount(AItem.ByteLength) + ', sha256=' + AItem.ContentId +
          ').';
        SetAdminNotice(FLastUploadStatus, False);
        RefreshAdminCollections;
      end
      else
      begin
        FLastUploadStatus := 'Upload finish failed [' + AStatus + ']: ' +
          AError;
        SetAdminNotice(FLastUploadStatus, True);
        RenderAdminWorkspace;
      end;
    end;

  begin
    FApi.FinishSourceUpload(LSessionToken, ACollectionId, LUploadId,
      @OnFinish);
  end;

  procedure SendNextChunk(const AOffset: NativeInt);
  var
    LEnd: NativeInt;
    LSlice: TJsBlobFile;

    function OnBuf(AVal: JSValue): JSValue;
    var
      LBytes: TByteArray;

      procedure OnChunkDone(const AOk: Boolean; const AStatus, AError: String;
        const AReceived: NativeInt);
      begin
        if FState.SessionToken <> LSessionToken then
        begin
          Exit;
        end;
        if not AOk then
        begin
          FLastUploadStatus := 'Chunk failed [' + AStatus + ']: ' + AError;
          SetAdminNotice(FLastUploadStatus, True);
          RenderAdminWorkspace;
          Exit;
        end;
        if AReceived <> LEnd then
        begin
          FLastUploadStatus := 'Chunk offset mismatch: service received ' +
            IntToStr(AReceived) + ', expected ' + IntToStr(LEnd) + '.';
          SetAdminNotice(FLastUploadStatus, True);
          RenderAdminWorkspace;
          Exit;
        end;
        FLastUploadStatus := 'Uploaded ' + IntToStr(AReceived) + ' / ' +
          IntToStr(LTotalBytes) + ' bytes...';
        SendNextChunk(LEnd);
      end;

    begin
      Result := nil;
      if FState.SessionToken <> LSessionToken then
      begin
        Exit;
      end;
      LBytes := Uint8ArrayToBytes(TJSUint8Array.new(TJSArrayBuffer(AVal)));
      FApi.AppendSourceChunk(LSessionToken, ACollectionId, LUploadId,
        LBytes, @OnChunkDone);
    end;

    function OnBufErr(AVal: JSValue): JSValue;
    begin
      Result := nil;
      if FState.SessionToken <> LSessionToken then
      begin
        Exit;
      end;
      if AVal = nil then
      begin
        { Keep parameter referenced. }
      end;
      FLastUploadStatus := 'Failed reading file slice for chunk upload.';
      SetAdminNotice(FLastUploadStatus, True);
      RenderAdminWorkspace;
    end;

  begin
    if FState.SessionToken <> LSessionToken then
    begin
      Exit;
    end;
    if AOffset >= LTotalBytes then
    begin
      FinishUpload;
      Exit;
    end;
    LEnd := AOffset + AChunkSize;
    if LEnd > LTotalBytes then
    begin
      LEnd := LTotalBytes;
    end;
    LSlice := LBlob.Slice(AOffset, LEnd);
    LSlice.ArrayBufferPromise._then(@OnBuf, @OnBufErr);
  end;

  procedure OnStartDone(const AOk: Boolean;
    const AStatus, AError, AUploadId: String);
  begin
    if FState.SessionToken <> LSessionToken then
    begin
      Exit;
    end;
    if not AOk then
    begin
      FLastUploadStatus := 'Upload start failed [' + AStatus + ']: ' + AError;
      SetAdminNotice(FLastUploadStatus, True);
      RenderAdminWorkspace;
      Exit;
    end;
    LUploadId := AUploadId;
    SendNextChunk(0);
  end;

begin
  LSessionToken := FState.SessionToken;
  LBlob := TJsBlobFile(AFile);
  LTotalBytes := LBlob.Size;
  FLastUploadStatus := 'Starting chunked upload of ' + AFile.Name + ' (' +
    FormatByteCount(LTotalBytes) + ')...';
  RenderAdminWorkspace;
  FApi.StartSourceUpload(LSessionToken, ACollectionId, AFile.Name,
    AContribId, LTotalBytes, AReservedForEval, @OnStartDone);
end;

procedure TMuseBrowserUi.RefreshAdminJobs;
begin
  if not FState.IsAdmin then
  begin
    Exit;
  end;
  FApi.ListLearningJobs(FState.SessionToken, @OnAdminJobsDone);
end;

procedure TMuseBrowserUi.OnAdminJobsDone(const AOk: Boolean;
  const AStatus, AError: String; const AJobs: TBrowserLearningJobs);
begin
  if not FState.IsAdmin then
  begin
    Exit;
  end;
  if AOk then
  begin
    FState.SetJobs(AJobs);
    if FState.AdminTab = 'jobs' then
    begin
      CaptureAdminJobDraft;
      RenderAdminWorkspace;
    end;
  end
  else
  begin
    SetAdminNotice('Failed listing jobs [' + AStatus + ']: ' + AError, True);
  end;
end;

procedure TMuseBrowserUi.PollJobsTick;
begin
  if FState.IsAdmin and FState.AdminOpen and (FState.AdminTab = 'jobs') then
  begin
    CaptureAdminJobDraft;
    RefreshAdminJobs;
  end
  else
  begin
    StopJobPolling;
  end;
end;

procedure TMuseBrowserUi.RefreshAdminReleases;
var
  LModelId: String;

  procedure RevisionsDone(const AOk: Boolean; const AStatus, AError,
    ADefaultRevision: String; const ARevisions: TBrowserRevisions);
  begin
    if (not FState.IsAdmin) or (FState.AdminModelId <> LModelId) then
    begin
      Exit;
    end;
    OnAdminRevisionsDone(AOk, AStatus, AError, ADefaultRevision, ARevisions);
  end;

  procedure AuditDone(const AOk: Boolean; const AStatus, AError: String;
    const AEntries: TBrowserReleaseAuditEntries);
  begin
    if (not FState.IsAdmin) or (FState.AdminModelId <> LModelId) then
    begin
      Exit;
    end;
    OnAdminAuditDone(AOk, AStatus, AError, AEntries);
  end;

begin
  if (not FState.IsAdmin) or (FState.AdminModelId = '') then
  begin
    Exit;
  end;
  LModelId := FState.AdminModelId;
  FApi.ListModelRevisions(FState.SessionToken, LModelId, @RevisionsDone);
  FApi.ListReleaseAudit(FState.SessionToken, LModelId, @AuditDone);
end;

procedure TMuseBrowserUi.OnAdminRevisionsDone(const AOk: Boolean;
  const AStatus, AError, ADefaultRevision: String;
  const ARevisions: TBrowserRevisions);
begin
  if not FState.IsAdmin then
  begin
    Exit;
  end;
  if AOk then
  begin
    FState.SetModelRevisions(FState.AdminModelId, ADefaultRevision,
      ARevisions);
    if FState.AdminTab = 'releases' then
    begin
      RenderAdminWorkspace;
    end;
  end
  else
  begin
    SetAdminNotice('Failed listing revisions [' + AStatus + ']: ' + AError,
      True);
  end;
end;

procedure TMuseBrowserUi.OnAdminAuditDone(const AOk: Boolean;
  const AStatus, AError: String;
  const AEntries: TBrowserReleaseAuditEntries);
begin
  if not FState.IsAdmin then
  begin
    Exit;
  end;
  if AOk then
  begin
    FState.SetAuditEntries(AEntries);
    if FState.AdminTab = 'releases' then
    begin
      RenderAdminWorkspace;
    end;
  end
  else
  begin
    SetAdminNotice('Failed listing release audit [' + AStatus + ']: ' + AError,
      True);
  end;
end;

end.
