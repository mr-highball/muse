(*
Copyright (c) 2026 mr-highball
SPDX-License-Identifier: LicenseRef-Muse-NC-1.0
Muse - noncommercial research and use with attribution.
Commercial use requires written permission. See LICENSE and NOTICE.md.
*)
unit muse.lazyprovider;

{$mode delphi}
{$H+}

interface

uses
  muse.termination;

type
  TProbeProvider = class(TStopProviderBase)
  public
    class var Constructions: Integer;
    constructor Create; override;
    class function Family: String; override;
    function NeedsTopology: Boolean; override;
    procedure Evaluate(const AStep: TStopStep; const AParent: IStopState;
      out AChild: IStopState; out AVote: TStopVote); override;
  end;

implementation

constructor TProbeProvider.Create;
begin
  inherited Create;
  Inc(Constructions);
end;

class function TProbeProvider.Family: String;
begin
  Result := 'lazy-probe';
end;

function TProbeProvider.NeedsTopology: Boolean;
begin
  Result := False;
end;

procedure TProbeProvider.Evaluate(const AStep: TStopStep; const AParent: IStopState;
  out AChild: IStopState; out AVote: TStopVote);
begin
  AChild := nil;
  AVote := Default(TStopVote);
end;

initialization
  StopProviders.RegisterProvider(TProbeProvider);

end.
