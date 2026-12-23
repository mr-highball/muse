(*
Copyright (c) 2026 mr-highball
SPDX-License-Identifier: LicenseRef-Muse-NC-1.0
Muse - noncommercial research and use with attribution.
Commercial use requires written permission. See LICENSE and NOTICE.md.
*)
program ArgoPeer;

{$mode delphi}
{$H+}

uses
  {$IFDEF UNIX}
  cthreads,
  {$ENDIF}
  Classes,
  SysUtils,
  fphttpserver,
  argo.remote,
  argo.remote.server,
  argo.remote.files;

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

var
  LRoot: String;
  LAllowlist: String;
  LToken: String;
  LTokenFile: String;
  LPortText: String;
  LDelayText: String;
  LMaximumText: String;
  LFaultText: String;
  LAuditPath: String;
  LSignalPath: String;
  LPort: Integer;
  LDelay: Integer;
  LMaximum: Integer;
  LFault: TArgoPeerFault;
  LTokenLines: TStringList;
  LSource: IArgoPeerSource;
  LHandler: TArgoPeerHandler;
  LServer: TFPHTTPServer;

begin
  LRoot := ArgumentValue('--root');
  LAllowlist := ArgumentValue('--allowlist');
  LTokenFile := ArgumentValue('--token-file');
  LPortText := ArgumentValue('--port');
  LDelayText := ArgumentValue('--delay-ms');
  LMaximumText := ArgumentValue('--max-object-bytes');
  LFaultText := ArgumentValue('--fault');
  LAuditPath := ArgumentValue('--audit-file');
  LSignalPath := ArgumentValue('--request-signal');
  RequireValue('--root', LRoot);
  RequireValue('--allowlist', LAllowlist);
  RequireValue('--token-file', LTokenFile);
  RequireValue('--port', LPortText);
  if HasArgument('--delay-ms') and (LDelayText = '') then
  begin
    raise EArgumentException.Create('Missing --delay-ms value');
  end;
  if HasArgument('--max-object-bytes') and (LMaximumText = '') then
  begin
    raise EArgumentException.Create('Missing --max-object-bytes value');
  end;
  if HasArgument('--fault') and (LFaultText = '') then
  begin
    raise EArgumentException.Create('Missing --fault value');
  end;
  if HasArgument('--audit-file') and (LAuditPath = '') then
  begin
    raise EArgumentException.Create('Missing --audit-file value');
  end;
  if HasArgument('--request-signal') and (LSignalPath = '') then
  begin
    raise EArgumentException.Create('Missing --request-signal value');
  end;
  if not TryStrToInt(LPortText, LPort) or
      (LPort < 1024) or (LPort > 65535) then
  begin
    raise EArgumentException.Create('Argo peer port must be between 1024 and 65535');
  end;
  if LDelayText = '' then
  begin
    LDelay := 0;
  end
  else if not TryStrToInt(LDelayText, LDelay) then
  begin
    raise EArgumentException.Create('Argo peer delay is invalid');
  end;
  if (LDelay < 0) or (LDelay > 60000) then
  begin
    raise EArgumentException.Create('Argo peer delay is invalid');
  end;
  if LMaximumText = '' then
  begin
    LMaximum := ArgoRemoteMaximumObjectBytes;
  end
  else if not TryStrToInt(LMaximumText, LMaximum) then
  begin
    raise EArgumentException.Create('Argo peer object limit is invalid');
  end;
  if (LMaximum < 1) or (LMaximum > ArgoRemoteMaximumObjectBytes) then
  begin
    raise EArgumentException.Create('Argo peer object limit is invalid');
  end;
  if not ParseArgoPeerFault(LFaultText, LFault) then
  begin
    raise EArgumentException.Create('Argo peer fault mode is invalid');
  end;
  LTokenLines := TStringList.Create;
  try
    LTokenLines.LoadFromFile(LTokenFile);
    if LTokenLines.Count <> 1 then
    begin
      raise EArgumentException.Create('Argo peer token file must contain one line');
    end;
    LToken := Trim(LTokenLines[0]);
  finally
    LTokenLines.Free;
  end;
  RequireValue('peer token', LToken);

  LSource := TArgoFilePeerSource.Create(LRoot, LAllowlist);
  LHandler := TArgoPeerHandler.Create(LToken, LSource);
  LServer := TFPHTTPServer.Create(nil);
  try
    LHandler.DelayMilliseconds := LDelay;
    LHandler.MaximumObjectBytes := LMaximum;
    LHandler.Fault := LFault;
    LHandler.AuditPath := LAuditPath;
    LHandler.RequestSignalPath := LSignalPath;
    LServer.Address := '127.0.0.1';
    LServer.Port := LPort;
    LServer.Threaded := True;
    LServer.OnRequest := LHandler.HandleRequest;
    WriteLn('READY ', LPort);
    Flush(Output);
    LServer.Active := True;
  finally
    LServer.Free;
    LHandler.Free;
  end;
end.
