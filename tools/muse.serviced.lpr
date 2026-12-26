(*
Copyright (c) 2026 mr-highball
SPDX-License-Identifier: LicenseRef-Muse-NC-1.0
Muse - noncommercial research and use with attribution.
Commercial use requires written permission. See LICENSE and NOTICE.md.
*)
program MuseServiceDaemon;

{$mode delphi}
{$H+}

uses
  {$IFDEF UNIX}
  cthreads,
  {$ENDIF}
  Classes,
  SysUtils,
  fphttpserver,
  muse.context,
  muse.katoptron,
  muse.lynceus,
  muse.service,
  muse.service.crypto,
  muse.service.http,
  muse.themis.engine;

function ArgumentValue(const AName: String): String;
var
  LIndex: Integer;
begin
  Result := '';
  for LIndex := 1 to ParamCount - 1 do
  begin
    if ParamStr(LIndex) = AName then
    begin
      if ParamStr(LIndex + 1).StartsWith('--') then
      begin
        Exit('');
      end;
      Exit(ParamStr(LIndex + 1));
    end;
  end;
end;

function HasArgument(const AName: String): Boolean;
var
  LIndex: Integer;
begin
  for LIndex := 1 to ParamCount do
  begin
    if ParamStr(LIndex) = AName then
    begin
      Exit(True);
    end;
  end;
  Result := False;
end;

procedure RequireValue(const AName, AValue: String);
begin
  if AValue = '' then
  begin
    raise EArgumentException.Create('Missing ' + AName);
  end;
end;

function ParsePositiveInt(const AName, AValue: String;
  const AMin, AMax, ADefault: Integer): Integer;
begin
  if AValue = '' then
  begin
    Exit(ADefault);
  end;
  if (not TryStrToInt(AValue, Result)) or (Result < AMin) or
      (Result > AMax) then
  begin
    raise EArgumentException.Create('Invalid ' + AName + ' value');
  end;
end;

procedure WriteReadyFile(const APath: String; const APort: Integer);
var
  LLines: TStringList;
begin
  if APath = '' then
  begin
    Exit;
  end;
  LLines := TStringList.Create;
  try
    LLines.Add('READY ' + IntToStr(APort));
    LLines.SaveToFile(APath);
  finally
    LLines.Free;
  end;
end;

procedure MaybeBootstrapAdmin(const AService: TMuseService;
  const AAdminUser, APasswordFile: String);
var
  LAccount: TServiceAccountInfo;
  LError: String;
  LLines: TStringList;
  LPassword: String;
  LStatus: TServiceStatus;
begin
  if (AAdminUser = '') and (APasswordFile = '') then
  begin
    Exit;
  end;
  if (AAdminUser = '') or (APasswordFile = '') then
  begin
    raise EArgumentException.Create(
      'Both --bootstrap-admin and --bootstrap-password-file are required');
  end;
  LLines := TStringList.Create;
  try
    LLines.LoadFromFile(APasswordFile);
    if LLines.Count <> 1 then
    begin
      raise EArgumentException.Create(
        'Bootstrap password file must contain exactly one line');
    end;
    LPassword := Trim(LLines[0]);
  finally
    LLines.Free;
  end;
  LStatus := AService.BootstrapAdmin(AAdminUser, LPassword, LAccount, LError);
  if LStatus <> ssOk then
  begin
    raise EInvalidOpException.Create(
      'Local admin bootstrap failed (' + ServiceStatusName(LStatus) +
      '): ' + LError);
  end;
  WriteLn('BOOTSTRAPPED ', LAccount.Username, ' id=', LAccount.Id);
end;

var
  LBootstrapPasswordFile: String;
  LBootstrapUser: String;
  LCacheCapacity: Integer;
  LHandler: TMuseServiceHttpHandler;
  LHasher: IMusePasswordHasher;
  LIterations: Integer;
  LMemoryKiB: Integer;
  LParallelism: Integer;
  LPort: Integer;
  LPortText: String;
  LReadyFile: String;
  LRoot: String;
  LServer: TFPHTTPServer;
  LService: TMuseService;
  LThemisBase: String;
  LThemisGenerator: IMuseContextGenerator;
  LThemisModel: String;
  LInspector: String;
  LPasses: Integer;
  LThemisRevision: String;
  LThemisTrust: String;
  LWebRoot: String;

begin
  LRoot := ArgumentValue('--root');
  LPortText := ArgumentValue('--port');
  LReadyFile := ArgumentValue('--ready-file');
  LWebRoot := ArgumentValue('--web-root');
  LBootstrapUser := ArgumentValue('--bootstrap-admin');
  LBootstrapPasswordFile := ArgumentValue('--bootstrap-password-file');
  LThemisBase := ArgumentValue('--themis-base');
  LThemisModel := ArgumentValue('--themis-model');
  LThemisRevision := ArgumentValue('--themis-revision');
  LThemisTrust := ArgumentValue('--themis-trust');

  RequireValue('--root', LRoot);
  RequireValue('--port', LPortText);
  if HasArgument('--cache-capacity') and
      (ArgumentValue('--cache-capacity') = '') then
  begin
    raise EArgumentException.Create('Missing --cache-capacity value');
  end;
  if HasArgument('--argon2-memory-kib') and
      (ArgumentValue('--argon2-memory-kib') = '') then
  begin
    raise EArgumentException.Create('Missing --argon2-memory-kib value');
  end;
  if HasArgument('--argon2-iterations') and
      (ArgumentValue('--argon2-iterations') = '') then
  begin
    raise EArgumentException.Create('Missing --argon2-iterations value');
  end;
  if HasArgument('--argon2-parallelism') and
      (ArgumentValue('--argon2-parallelism') = '') then
  begin
    raise EArgumentException.Create('Missing --argon2-parallelism value');
  end;
  if HasArgument('--ready-file') and (LReadyFile = '') then
  begin
    raise EArgumentException.Create('Missing --ready-file value');
  end;
  if HasArgument('--web-root') and (LWebRoot = '') then
  begin
    raise EArgumentException.Create('Missing --web-root value');
  end;
  if HasArgument('--themis-base') and (LThemisBase = '') then
  begin
    raise EArgumentException.Create('Missing --themis-base value');
  end;
  if HasArgument('--themis-model') and (LThemisModel = '') then
  begin
    raise EArgumentException.Create('Missing --themis-model value');
  end;
  if HasArgument('--themis-revision') and (LThemisRevision = '') then
  begin
    raise EArgumentException.Create('Missing --themis-revision value');
  end;
  if HasArgument('--themis-trust') and (LThemisTrust = '') then
  begin
    raise EArgumentException.Create('Missing --themis-trust value');
  end;
  LInspector := DefaultInspector;
  if HasArgument('--katoptron-inspector') then
  begin
    LInspector := ArgumentValue('--katoptron-inspector');
    RequireValue('--katoptron-inspector', LInspector);
  end;
  if HasArgument('--katoptron-passes') then
  begin
    RequireValue('--katoptron-passes', ArgumentValue('--katoptron-passes'));
  end;
  LPasses := ParsePositiveInt('--katoptron-passes', ArgumentValue('--katoptron-passes'),
    0, MaximumReflectionPasses, DefaultReflectionPasses);
  if (HasArgument('--katoptron-passes') or HasArgument('--katoptron-inspector') or
      (LThemisTrust <> '') or
      (LThemisBase <> '') or (LThemisModel <> '') or
      (LThemisRevision <> '')) and ((LThemisBase = '') or
      (LThemisModel = '') or (LThemisRevision = '')) then
  begin
    raise EArgumentException.Create(
      'Themis deployment requires base, model and revision together');
  end;
  if (LWebRoot <> '') and (not DirectoryExists(LWebRoot)) then
  begin
    raise EArgumentException.Create('Web root directory does not exist');
  end;

  LPort := ParsePositiveInt('--port', LPortText, 1024, 65535, 0);
  LCacheCapacity := ParsePositiveInt('--cache-capacity',
    ArgumentValue('--cache-capacity'), 0, 65536, 64);
  LMemoryKiB := ParsePositiveInt('--argon2-memory-kib',
    ArgumentValue('--argon2-memory-kib'), 8, 524288,
    Integer(DefaultArgon2idMemoryKiB));
  LIterations := ParsePositiveInt('--argon2-iterations',
    ArgumentValue('--argon2-iterations'), 1, 1024,
    Integer(DefaultArgon2idIterations));
  LParallelism := ParsePositiveInt('--argon2-parallelism',
    ArgumentValue('--argon2-parallelism'), 1, 255,
    Integer(DefaultArgon2idParallelism));

  ForceDirectories(LRoot);
  LHasher := TArgon2idPasswordHasher.Create(Cardinal(LMemoryKiB),
    Cardinal(LIterations), Cardinal(LParallelism));
  LThemisGenerator := nil;
  if LThemisBase <> '' then
  begin
    LThemisGenerator := TThemisEngine.Create(LThemisBase, LThemisModel,
      LThemisRevision, LThemisTrust, LPasses, LInspector);
  end;
  LService := TMuseService.Create(LRoot, LHasher, LCacheCapacity);
  LService.ContextGenerator := LThemisGenerator;
  LHandler := nil;
  LServer := nil;
  try
    MaybeBootstrapAdmin(LService, LBootstrapUser, LBootstrapPasswordFile);
    LHandler := TMuseServiceHttpHandler.Create(LService, False);
    if LWebRoot <> '' then
    begin
      LHandler.WebRoot := LWebRoot;
    end;
    LServer := TFPHTTPServer.Create(nil);
    LServer.Address := '127.0.0.1';
    LServer.Port := Word(LPort);
    LServer.Threaded := True;
    LServer.AcceptIdleTimeout := 25;
    LServer.OnRequest := LHandler.HandleRequest;
    WriteReadyFile(LReadyFile, LPort);
    WriteLn('READY ', LPort);
    Flush(Output);
    LServer.Active := True;
  finally
    LServer.Free;
    LHandler.Free;
    LService.Free;
  end;
end.
