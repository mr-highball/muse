(*
Copyright (c) 2026 mr-highball
SPDX-License-Identifier: LicenseRef-Muse-NC-1.0
Muse - noncommercial research and use with attribution.
Commercial use requires written permission. See LICENSE and NOTICE.md.
*)
unit muse.outcomes;

{$mode delphi}
{$H+}

interface

type
  TCompletionMetrics = record
    Matched: Integer;
    Exact: Boolean;
    Early: Boolean;
    Overrun: Boolean;
    FalseEmpty: Boolean;
    UnsupportedCycle: Boolean;
    ValidRepeat: Boolean;
  end;

function CompletionMetrics(const AReference, AOutput: RawByteString;
  const AHasCandidate, AComplete: Boolean): TCompletionMetrics;
procedure CheckCompletionMetrics;

implementation

uses
  muse.checks;

function HasAdjacentRepeat(const AValue: RawByteString;
  const AMaximumEnd: Integer; const ARequireBeyond: Integer): Boolean;
var
  LEnd: Integer;
  LFirst: Integer;
  LLength: Integer;
begin
  for LLength := 1 to AMaximumEnd div 2 do
  begin
    for LFirst := 1 to AMaximumEnd - 2 * LLength + 1 do
    begin
      LEnd := LFirst + 2 * LLength - 1;
      if (LEnd > ARequireBeyond) and
        (Copy(AValue, LFirst, LLength) =
        Copy(AValue, LFirst + LLength, LLength)) then
      begin
        Exit(True);
      end;
    end;
  end;
  Result := False;
end;

function CompletionMetrics(const AReference, AOutput: RawByteString;
  const AHasCandidate, AComplete: Boolean): TCompletionMetrics;
begin
  Result := Default(TCompletionMetrics);
  while (Result.Matched < Length(AReference)) and
    (Result.Matched < Length(AOutput)) and
    (AReference[Result.Matched + 1] = AOutput[Result.Matched + 1]) do
  begin
    Inc(Result.Matched);
  end;

  Result.Exact := AHasCandidate and AComplete and (AOutput = AReference);
  Result.FalseEmpty := AHasCandidate and AComplete and
    (AOutput = '') and (AReference <> '');
  Result.Early := AHasCandidate and AComplete and (AOutput <> '') and
    (Length(AOutput) < Length(AReference)) and
    (Result.Matched = Length(AOutput));
  Result.Overrun := AHasCandidate and (Length(AOutput) > Length(AReference)) and
    (Result.Matched = Length(AReference));

  { A repeated motif is reference-supported only when both adjacent copies
    lie inside the common correct prefix. A cycle is unsupported when its
    second copy extends beyond that prefix. These flags describe byte shape;
    they do not infer semantic intent or model provenance. }
  Result.ValidRepeat := HasAdjacentRepeat(AOutput, Result.Matched, -1);
  Result.UnsupportedCycle := HasAdjacentRepeat(AOutput, Length(AOutput),
    Result.Matched);
end;

procedure CheckCompletionMetrics;
var
  LMetrics: TCompletionMetrics;
begin
  LMetrics := CompletionMetrics(#$00#$00#$FE, #$00#$00#$FE, True, True);
  Check(LMetrics.Exact and (LMetrics.Matched = 3) and LMetrics.ValidRepeat and
    not LMetrics.UnsupportedCycle, 'Binary exact repetition metrics changed');

  LMetrics := CompletionMetrics('abcabc', 'abcabc', True, True);
  Check(LMetrics.Exact and LMetrics.ValidRepeat and not LMetrics.Overrun,
    'Reference-supported motif was not retained');

  LMetrics := CompletionMetrics('abcdef', 'abc', True, False);
  Check((LMetrics.Matched = 3) and not LMetrics.Early and not LMetrics.Exact,
    'Partial reply was classified as an early completed reply');

  LMetrics := CompletionMetrics('abcdef', 'abc', True, True);
  Check(LMetrics.Early and not LMetrics.FalseEmpty,
    'Completed proper prefix was not classified as early');

  LMetrics := CompletionMetrics('abcdef', 'abx', True, True);
  Check((LMetrics.Matched = 2) and not LMetrics.Early and not LMetrics.Overrun,
    'Wrong short reply was classified as a length error');

  LMetrics := CompletionMetrics('abc', 'abc', False, True);
  Check(not LMetrics.Exact and not LMetrics.Early and not LMetrics.Overrun,
    'Missing candidate was scored as a completion');

  LMetrics := CompletionMetrics('', '', True, True);
  Check(LMetrics.Exact and not LMetrics.FalseEmpty and not LMetrics.Early,
    'Valid empty reply metrics changed');

  LMetrics := CompletionMetrics('abc', '', True, True);
  Check(LMetrics.FalseEmpty and not LMetrics.Early and not LMetrics.Exact,
    'False empty reply metrics changed');

  LMetrics := CompletionMetrics('abc', 'abcabc', True, False);
  Check(LMetrics.Overrun and LMetrics.UnsupportedCycle and
    not LMetrics.ValidRepeat, 'Unsupported repeated overrun was not detected');

  LMetrics := CompletionMetrics('', #$7F, True, False);
  Check(LMetrics.Overrun and (LMetrics.Matched = 0),
    'Nonempty output did not overrun an empty reference');
end;

end.
