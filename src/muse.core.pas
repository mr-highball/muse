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

uses
  Classes,
  SysUtils;

const
  { This standalone diagnostic boundary exercises byte transport and WFC
    wiring. Muse inference uses muse.model and muse.generation instead. }
  { Bound the native path probe before allocating WFC cells. }
  MaximumPathLength = 1024;
  { Local bounds for the exact, in-memory sequence probe. }
  ByteProbeRevision = 'muse.byte-probe.v1';
  MaximumProbeBytes = 4096;
  MaximumProbeSources = 64;

type
  TMuseLimits = record
    MaxOutputBytes: Integer;
    MaxBacktracks: Integer;
  end;

  TMuseRequest = record
    Sources: array of TStream;
    ModelRevision: String;
    PriorGraph: String;
    Seed: Cardinal;
    Limits: TMuseLimits;
  end;

  TMuseStatus = (msInvalidRequest, msInputError, msByteLimit, msModelRejected,
    msSearchLimit, msContradiction, msAdapterError, msComplete);

  TMuseDiagnostics = record
    Message: String;
    SampleCount: Integer;
    ObservationCount: Integer;
    VocabularySize: Integer;
    StateCount: Integer;
  end;

  TMuseResult = record
    Status: TMuseStatus;
    ModelRevision: String;
    Seed: Cardinal;
    Output: TBytes;
    SourceLengths: array of Integer;
    Diagnostics: TMuseDiagnostics;
  end;

  TTransition = record
    Source: Cardinal;
    Target: Cardinal;
  end;

  TPathStatus = (psSolved, psContradiction, psSearchLimit);

  TPathResult = record
    Status: TPathStatus;
    States: array of Cardinal;
  end;

{ Borrow streams from their current positions. Each nonempty stream is one
  sample, even across short reads. A zero read ends the source. SourceLengths
  frames Output, including empty sources. Failure publishes neither array.
  Streams stay advanced, including one lookahead byte on byte limit failure.
  Zero limits select MaximumProbeBytes and no backtracking per sample. A
  positive byte limit above MaximumProbeBytes is rejected before reading.
  The probe accepts an empty revision or ByteProbeRevision and no prior graph. }
function RoundTripBytes(const ARequest: TMuseRequest): TMuseResult;

{ Solve one directed path of 2..MaximumPathLength positions, endpoints included.
  State IDs are opaque. Only listed transitions are legal. Failed solves have
  no states. An invalid length raises EArgumentException before allocation. }
function ResolvePath(const ATransitions: array of TTransition;
  const AFirst, ALast: Cardinal; const ALength: Integer; const ASeed: Cardinal): TPathResult;

implementation

{ Search-limit values are defensive mappings of the shared WFC solver. The
  current locked byte replay and one-dimensional path topology do not require
  backtracking in their ordinary valid cases. }

uses
  muse.internal.bytes,
  muse.internal.solver;

function RoundTripBytes(const ARequest: TMuseRequest): TMuseResult;
begin
  Result := ProbeSequence(ARequest);
end;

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
