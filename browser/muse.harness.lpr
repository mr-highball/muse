(*
Copyright (c) 2026 mr-highball
SPDX-License-Identifier: LicenseRef-Muse-NC-1.0
Muse - noncommercial research and use with attribution.
Commercial use requires written permission. See LICENSE and NOTICE.md.
*)
program muse.harness;

{$mode delphi}
{$H+}

uses
  SysUtils,
  Classes,
  Web,
  BrowserApp,
  muse.browser.state,
  muse.browser.api,
  muse.browser.ui;

type
  TMuseHarnessApp = class(TBrowserApplication)
  private
    FApi: TMuseBrowserApi;
    FState: TMuseBrowserState;
    FUi: TMuseBrowserUi;
  protected
    procedure DoRun; override;
  public
    constructor Create(AOwner: TComponent); override;
    destructor Destroy; override;
  end;

constructor TMuseHarnessApp.Create(AOwner: TComponent);
begin
  inherited Create(AOwner);
  FState := TMuseBrowserState.Create;
  FApi := TMuseBrowserApi.Create;
  FUi := TMuseBrowserUi.Create(FState, FApi);
end;

destructor TMuseHarnessApp.Destroy;
begin
  FreeAndNil(FUi);
  FreeAndNil(FApi);
  FreeAndNil(FState);
  inherited Destroy;
end;

procedure TMuseHarnessApp.DoRun;
var
  LRoot: TJSElement;
begin
  inherited DoRun;
  LRoot := document.getElementById('muse-root');
  if LRoot = nil then
  begin
    LRoot := document.body;
  end;
  FUi.Mount(LRoot);
end;

var
  GApp: TMuseHarnessApp;

begin
  GApp := TMuseHarnessApp.Create(nil);
  GApp.Initialize;
  GApp.Run;
end.
