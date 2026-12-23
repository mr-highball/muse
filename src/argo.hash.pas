(*
Copyright (c) 2026 mr-highball
SPDX-License-Identifier: LicenseRef-Muse-NC-1.0
Muse - noncommercial research and use with attribution.
Commercial use requires written permission. See LICENSE and NOTICE.md.
*)
unit argo.hash;

{$mode delphi}
{$H+}

interface

uses
  SysUtils;

function ArgoSha256(const ABytes: TBytes): String;

implementation

uses
  fpsha256;

function ArgoSha256(const ABytes: TBytes): String;
var
  LDigest: AnsiString;
begin
  TSHA256.DigestHexa(ABytes, LDigest);
  Result := LowerCase(String(LDigest));
end;

end.
