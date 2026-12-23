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
  Classes,
  SysUtils,
  fphttpserver,
  argo.remote,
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
      Exit(ParamStr(LIndex + 1));
    end;
  end;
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
  LPort: Integer;
  LDelay: Integer;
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
  RequireValue('--root', LRoot);
  RequireValue('--allowlist', LAllowlist);
  RequireValue('--token-file', LTokenFile);
  RequireValue('--port', LPortText);
  LPort := StrToInt(LPortText);
  if (LPort < 1024) or (LPort > 65535) then
  begin
    raise EArgumentException.Create('Argo peer port must be between 1024 and 65535');
  end;
  LDelay := StrToIntDef(LDelayText, 0);
  if (LDelay < 0) or (LDelay > 60000) then
  begin
    raise EArgumentException.Create('Argo peer delay is invalid');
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
