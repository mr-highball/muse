(*
Copyright (c) 2026 mr-highball
SPDX-License-Identifier: LicenseRef-Muse-NC-1.0
Muse - noncommercial research and use with attribution.
Commercial use requires written permission. See LICENSE and NOTICE.md.
*)
unit muse.themis.types;

{$mode delphi}
{$H+}

interface

uses
  muse.model,
  muse.rank,
  muse.rank.relations;

const
  ThemisWindow = 128;
  ThemisLastVariant = 1;

type

  TThemisPoint = record
    Conditional: Double; { conditional probability of this output byte given earlier bytes including prompt, 0..1 }
    Marginal: Double; { unigram probability, 0..1 }
    Depth: Integer; { longest supporting left context in bytes, 0 if none }
  end;
  TThemisFrame = record
    Prompt: RawByteString;
    History: TMuseSpans; { oldest first }
    Output: RawByteString;
    Terminal: Boolean;
    Path: TRankPath; { from muse.rank }
    Evidence: TRankEvidence; { from muse.rank.relations }
    HasEvidence: Boolean; { whether learned relation evidence available }
    Points: array of TThemisPoint; { zero based, length=length(Output) or nil }
  end;
  TThemisProvider = class
  public
    function Score(const AFrame: TThemisFrame; const AVariant: Integer;
      out AValue: Double): Boolean; virtual; abstract;
  end;
  TThemisClass = class of TThemisProvider;
  TThemisEntry = record
    Id: String;
    Key: String;
    Provider: TThemisClass;
  end;

procedure RegisterThemis(const AId, AKey: String; const AClass: TThemisClass);
function ThemisCount: Integer;
function ThemisEntry(const AIndex: Integer): TThemisEntry;

implementation

uses
  SysUtils;

var
  GEntries: array of TThemisEntry;

procedure RegisterThemis(const AId, AKey: String; const AClass: TThemisClass);
var
  LIndex: Integer;
  LPosition: Integer;
  LChar: Char;
begin
  if (AClass = nil) or (AKey = '') or (Length(AKey) > 80) or
    (Length(AId) <> 3) or not (AId[1] in ['A'..'Z']) or
    not (AId[2] in ['0'..'9']) or not (AId[3] in ['0'..'9']) then
  begin
    raise EArgumentException.Create('Invalid Themis registration ' + AId);
  end;
  for LChar in AKey do
  begin
    if not (LChar in ['a'..'z', '0'..'9', '-']) then
    begin
      raise EArgumentException.Create('Invalid Themis provider key ' + AKey);
    end;
  end;
  LPosition := Length(GEntries);
  for LIndex := 0 to High(GEntries) do
  begin
    if (GEntries[LIndex].Id = AId) or (GEntries[LIndex].Key = AKey) or
      (GEntries[LIndex].Provider = AClass) then
    begin
      raise EArgumentException.Create('Duplicate Themis provider ' + AId);
    end;
    if (GEntries[LIndex].Id > AId) and (LIndex < LPosition) then
    begin
      LPosition := LIndex;
    end;
  end;
  SetLength(GEntries, Length(GEntries) + 1);
  for LIndex := High(GEntries) downto LPosition + 1 do
  begin
    GEntries[LIndex] := GEntries[LIndex - 1];
  end;
  GEntries[LPosition].Id := AId;
  GEntries[LPosition].Key := AKey;
  GEntries[LPosition].Provider := AClass;
end;

function ThemisCount: Integer;
begin
  Result := Length(GEntries);
end;

function ThemisEntry(const AIndex: Integer): TThemisEntry;
begin
  if (AIndex < 0) or (AIndex >= Length(GEntries)) then
  begin
    raise ERangeError.Create('Themis provider index outside the registry');
  end;
  Result := GEntries[AIndex];
end;

end.
