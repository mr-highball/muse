(*
Copyright (c) 2026 mr-highball
SPDX-License-Identifier: LicenseRef-Muse-NC-1.0
Muse - noncommercial research and use with attribution.
Commercial use requires written permission. See LICENSE and NOTICE.md.
*)
unit muse.model;

{$mode delphi}
{$H+}

interface

type
  { Length-delimited binary strings. A span has no text encoding or reserved byte. }
  TMuseSpans = array of RawByteString;

  { A learned alternative after Cue, optionally conditioned on Given. Target
    identifies the island containing Value. All IDs are local to one revision. }
  TIslandLink = record
    Target: Cardinal;
    Cue: RawByteString;
    Given: RawByteString;
    Value: RawByteString;
    Support: Int64;
    Conflict: Int64;
    Stops: Int64;
    MaxDistance: Integer;
    ExactDistance: Boolean;
  end;
  TIslandLinks = array of TIslandLink;

  TIslandPosition = record
    X: Integer;
    Y: Integer;
    Z: Integer;
    Placed: Boolean;
  end;

  TMuseIsland = record
    Id: Cardinal;
    Position: TIslandPosition;
    Spans: TMuseSpans;
    Links: TIslandLinks;
  end;
  TMuseIslands = array of TMuseIsland;

  TReadStatus = (rsMissing, rsReady, rsUnavailable, rsDamaged, rsIncompatible);

  { A reader is pinned for its lifetime. Positive IDs start at 1. }
  TMuseReader = class abstract
  public
    function ModelId: String; virtual; abstract;
    function Revision: String; virtual; abstract;
    function MaxSpan: Integer; virtual; abstract;
    function FindSpan(const ASpan: RawByteString;
      out AId: Cardinal): TReadStatus; virtual; abstract;
    function ReadIsland(const AId: Cardinal;
      out AIsland: TMuseIsland): TReadStatus; virtual; abstract;
  end;

implementation

end.
