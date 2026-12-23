(*
Copyright (c) 2026 mr-highball
SPDX-License-Identifier: LicenseRef-Muse-NC-1.0
Muse - noncommercial research and use with attribution.
Commercial use requires written permission. See LICENSE and NOTICE.md.
*)
unit muse.core;

{$mode delphi}
{$H+}

interface

const
  { Bound the native path probe before allocating WFC cells. }
  MaximumPathLength = 1024;

type
  TTransition = record
    Source: Cardinal;
    Target: Cardinal;
  end;

  TPathStatus = (psSolved, psContradiction, psSearchLimit);

  TPathResult = record
    Status: TPathStatus;
    States: array of Cardinal;
  end;

{ Solve one directed path of 2..MaximumPathLength positions, endpoints included.
  State IDs are opaque. Only listed transitions are legal. Failed solves have
  no states. An invalid length raises EArgumentException before allocation. }
function ResolvePath(const ATransitions: array of TTransition;
  const AFirst, ALast: Cardinal; const ALength: Integer; const ASeed: Cardinal): TPathResult;

implementation

uses
  SysUtils,
  muse.internal.solver;

function ResolvePath(const ATransitions: array of TTransition;
  const AFirst, ALast: Cardinal; const ALength: Integer; const ASeed: Cardinal): TPathResult;
begin
  if (ALength < 2) or (ALength > MaximumPathLength) then
  begin
    raise EArgumentException.CreateFmt('Path length must be between 2 and %d',
      [MaximumPathLength]);
  end;
  Result := SolveGraphPath(ATransitions, AFirst, ALast, ALength, ASeed);
end;

end.
