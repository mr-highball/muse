(*
Copyright (c) 2026 mr-highball
SPDX-License-Identifier: LicenseRef-Muse-NC-1.0
Muse - noncommercial research and use with attribution.
Commercial use requires written permission. See LICENSE and NOTICE.md.
*)
unit muse.paths;

{$mode delphi}
{$H+}

interface

uses
  muse.core;

const
  Fork: array[0..3] of TTransition = (
    (Source: 0; Target: 1),
    (Source: 0; Target: 2),
    (Source: 1; Target: 3),
    (Source: 2; Target: 3)
  );
  SelfLoop: array[0..0] of TTransition = (
    (Source: High(Cardinal); Target: High(Cardinal))
  );

implementation

end.
