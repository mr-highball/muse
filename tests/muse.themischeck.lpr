(*
Copyright (c) 2026 mr-highball
SPDX-License-Identifier: LicenseRef-Muse-NC-1.0
Muse - noncommercial research and use with attribution.
Commercial use requires written permission. See LICENSE and NOTICE.md.
*)
program MuseThemisTest;

{$mode delphi}
{$H+}

uses
  Classes,
  Math,
  SysUtils,
  muse.themis,
  muse.themis.types;

const
  CExpectedIds: array[0..49] of String = (
    'A01', 'A02', 'A03', 'A04', 'A10',
    'B01', 'B02', 'B03', 'B04', 'B10',
    'C01', 'C04', 'C12', 'C28', 'C44',
    'D01', 'D04', 'D06', 'D30', 'D39',
    'E01', 'E02', 'E06', 'E16', 'E23',
    'F02', 'F04', 'F10', 'F13', 'F24',
    'G01', 'G02', 'G03', 'G12', 'G17',
    'H01', 'H02', 'H03', 'H04', 'H05',
    'I01', 'I02', 'I03', 'I04', 'I05',
    'J01', 'J02', 'J05', 'J06', 'J23');

procedure Check(const ACondition: Boolean; const AMessage: String);
begin
  if not ACondition then
  begin
    raise Exception.Create(AMessage);
  end;
end;

function NextValue(var AState: Cardinal): Cardinal;
begin
  AState := Cardinal((QWord(AState) * 1664525 + 1013904223) and $FFFFFFFF);
  Result := AState;
end;

function RandomBytes(var AState: Cardinal; const ALength: Integer): RawByteString;
var
  LIndex: Integer;
begin
  SetLength(Result, ALength);
  for LIndex := 1 to ALength do
  begin
    Result[LIndex] := AnsiChar(NextValue(AState) and $FF);
    if (LIndex > 4) and ((LIndex mod 7) = 0) then
    begin
      Result[LIndex] := Result[LIndex - 4];
    end;
  end;
end;

function RichFrame(var AState: Cardinal; const AGood: Boolean): TThemisFrame;
var
  LIndex: Integer;
begin
  Result := Default(TThemisFrame);
  Result.Prompt := RandomBytes(AState, 64);
  SetLength(Result.Output, 48);
  if AGood then
  begin
    for LIndex := 1 to Length(Result.Output) do
    begin
      case (LIndex - 1) mod 6 of
        0, 3: Result.Output[LIndex] := Result.Prompt[1];
        1, 4: Result.Output[LIndex] := Result.Prompt[2];
        2: Result.Output[LIndex] := Result.Prompt[3];
        5: Result.Output[LIndex] := Result.Prompt[4];
      end;
    end;
  end
  else
  begin
    Result.Output := RandomBytes(AState, 48);
  end;
  SetLength(Result.History, 4);
  Result.History[0] := RandomBytes(AState, 48);
  Result.History[1] := Copy(Result.Prompt, 1, 48);
  Result.History[2] := Result.Output;
  Result.History[3] := Result.Prompt;
  Result.Terminal := True;
  Result.HasEvidence := True;
  Result.Evidence.CoverageKnown := True;
  if AGood then
  begin
    Result.Evidence.Relevance := 0.9;
    Result.Evidence.Coherence := 0.85;
    Result.Evidence.Completeness := 0.8;
    Result.Evidence.Grounding := 0.88;
    Result.Evidence.Novelty := 0.65;
    Result.Path.Edges := 12;
    Result.Path.Joins := 11;
    Result.Path.Conditioned := 11;
    Result.Path.CloudLinks := 10;
    Result.Path.Support := 10.8;
  end
  else
  begin
    Result.Evidence.Relevance := 0.15;
    Result.Evidence.Coherence := 0.2;
    Result.Evidence.Completeness := 0.1;
    Result.Evidence.Grounding := 0.18;
    Result.Evidence.Novelty := 0.05;
    Result.Path.Edges := 12;
    Result.Path.Joins := 2;
    Result.Path.Conditioned := 2;
    Result.Path.CloudLinks := 1;
    Result.Path.Support := 2.4;
  end;
  SetLength(Result.Points, Length(Result.Output));
  for LIndex := 0 to High(Result.Points) do
  begin
    if AGood then
    begin
      Result.Points[LIndex].Conditional := 0.7 +
        0.25 * ((LIndex mod 5) / 4);
      Result.Points[LIndex].Marginal := 0.05 +
        0.05 * ((LIndex mod 3) / 2);
      Result.Points[LIndex].Depth := 3 + LIndex mod 9;
    end
    else
    begin
      Result.Points[LIndex].Conditional := 0.05 +
        0.2 * ((LIndex mod 5) / 4);
      Result.Points[LIndex].Marginal := 0.15 +
        0.1 * ((LIndex mod 3) / 2);
      Result.Points[LIndex].Depth := LIndex mod 3;
    end;
  end;
end;

procedure MakePermutation(var AState: Cardinal; out AMap: array of Byte);
var
  LIndex: Integer;
  LOther: Integer;
  LSwap: Byte;
begin
  Check(Length(AMap) = 256, 'Permutation map must contain every byte');
  for LIndex := 0 to High(AMap) do
  begin
    AMap[LIndex] := LIndex;
  end;
  for LIndex := High(AMap) downto 1 do
  begin
    LOther := NextValue(AState) mod Cardinal(LIndex + 1);
    LSwap := AMap[LIndex];
    AMap[LIndex] := AMap[LOther];
    AMap[LOther] := LSwap;
  end;
end;

function RelabelBytes(const AValue: RawByteString;
  const AMap: array of Byte): RawByteString;
var
  LIndex: Integer;
begin
  SetLength(Result, Length(AValue));
  for LIndex := 1 to Length(AValue) do
  begin
    Result[LIndex] := AnsiChar(AMap[Byte(AValue[LIndex])]);
  end;
end;

function Relabel(const AFrame: TThemisFrame;
  const AMap: array of Byte): TThemisFrame;
var
  LIndex: Integer;
begin
  Result := AFrame;
  Result.Prompt := RelabelBytes(AFrame.Prompt, AMap);
  Result.Output := RelabelBytes(AFrame.Output, AMap);
  SetLength(Result.History, Length(AFrame.History));
  for LIndex := 0 to High(AFrame.History) do
  begin
    Result.History[LIndex] := RelabelBytes(AFrame.History[LIndex], AMap);
  end;
  Result.Points := Copy(AFrame.Points);
end;

procedure CompareVotes(const ALeft, ARight: TThemisVotes;
  const ALabel: String);
var
  LIndex: Integer;
begin
  Check(Length(ALeft) = Length(ARight), ALabel + ' vote length');
  for LIndex := 0 to High(ALeft) do
  begin
    Check(ALeft[LIndex].Active = ARight[LIndex].Active,
      ALabel + ' active mismatch at ' + ThemisId(LIndex));
    if ALeft[LIndex].Active then
    begin
      Check(Abs(ALeft[LIndex].Value - ARight[LIndex].Value) < 1.0E-12,
        ALabel + ' value mismatch at ' + ThemisId(LIndex));
    end;
  end;
end;

procedure CheckRegistry;
var
  LEntry: TThemisEntry;
  LIndex: Integer;
begin
  Check(ThemisCount = Length(CExpectedIds), 'Expected fifty Themis providers');
  for LIndex := 0 to High(CExpectedIds) do
  begin
    LEntry := ThemisEntry(LIndex);
    Check(LEntry.Id = CExpectedIds[LIndex],
      'Provider order changed at ' + IntToStr(LIndex));
    Check(ThemisId(2 * LIndex) = LEntry.Id + '/' + LEntry.Key + '/0',
      'Variant zero identity changed for ' + LEntry.Id);
    Check(ThemisId(2 * LIndex + 1) = LEntry.Id + '/' + LEntry.Key + '/1',
      'Variant one identity changed for ' + LEntry.Id);
  end;
end;

procedure CheckVotesAndRelabel(const AThemis: TThemis);
var
  LActive: array of Boolean;
  LSignature: RawByteString;
  LCase: Integer;
  LFrame: TThemisFrame;
  LIndex: Integer;
  LMap: array[0..255] of Byte;
  LRelabeled: TThemisFrame;
  LRepeat: TThemisVotes;
  LSeed: Cardinal;
  LVotes: TThemisVotes;
begin
  SetLength(LActive, AThemis.Count);
  LSignature := ThemisScoringVersion + #10;
  LSeed := $C001D00D;
  for LCase := 0 to 23 do
  begin
    LFrame := RichFrame(LSeed, (LCase and 1) = 0);
    LVotes := AThemis.Votes(LFrame);
    LRepeat := AThemis.Votes(LFrame);
    CompareVotes(LVotes, LRepeat, 'determinism case ' + IntToStr(LCase));
    MakePermutation(LSeed, LMap);
    LRelabeled := Relabel(LFrame, LMap);
    CompareVotes(LVotes, AThemis.Votes(LRelabeled),
      'byte relabel case ' + IntToStr(LCase));
    for LIndex := 0 to High(LVotes) do
    begin
      if LVotes[LIndex].Active then
      begin
        LSignature := LSignature + IntToStr(Round(LVotes[LIndex].Value * 1000000)) + #10;
        LActive[LIndex] := True;
        Check(not IsNan(LVotes[LIndex].Value) and
          not IsInfinite(LVotes[LIndex].Value) and
          (LVotes[LIndex].Value >= 0) and (LVotes[LIndex].Value <= 1),
          'Invalid vote at ' + ThemisId(LIndex));
      end
      else
      begin
        LSignature := LSignature + '-'#10;
      end;
    end;
  end;
  { Pin 24 x 100 votes including abstentions at six decimals. If scoring
    changes, revise the scoring version before accepting a new signature. }
  Check(ThemisHash(LSignature) =
    '88b39052a4f98835fb96a4b5cf2a55566d2f62ad3644930c12bb3cdb322b86bf',
    'Unexpected score contract for ' + ThemisScoringVersion);
  for LIndex := 0 to High(LActive) do
  begin
    Check(LActive[LIndex], 'Configuration never voted: ' + ThemisId(LIndex));
  end;
end;

procedure CheckEdges(const AThemis: TThemis);
var
  LActive: Integer;
  LFrame: TThemisFrame;
  LIndex: Integer;
  LSeed: Cardinal;
  LVotes: TThemisVotes;
begin
  LFrame := Default(TThemisFrame);
  LVotes := AThemis.Votes(LFrame);
  for LIndex := 0 to High(LVotes) do
  begin
    Check(not LVotes[LIndex].Active,
      'Empty evidence did not abstain: ' + ThemisId(LIndex));
  end;

  LSeed := $12345678;
  LFrame := RichFrame(LSeed, True);
  LFrame.Output := Copy(LFrame.Output, 1, 1);
  SetLength(LFrame.Points, 1);
  LFrame.Points[0].Conditional := 0.7;
  LFrame.Points[0].Marginal := 0.1;
  LFrame.Points[0].Depth := 1;
  LVotes := AThemis.Votes(LFrame);
  LActive := 0;
  for LIndex := 0 to High(LVotes) do
  begin
    Inc(LActive, Ord(LVotes[LIndex].Active));
  end;
  Check((LActive > 0) and (LActive < AThemis.Count),
    'One-byte frame did not mix votes and abstentions');

  LFrame := RichFrame(LSeed, True);
  LFrame.Prompt := LFrame.Prompt +
    RawByteString(StringOfChar(#0, ThemisWindow));
  try
    AThemis.Votes(LFrame);
    Check(False, 'Oversized prompt accepted');
  except
    on EArgumentException do
    begin
    end;
  end;
  LFrame := RichFrame(LSeed, True);
  LFrame.History[0] := LFrame.History[0] +
    RawByteString(StringOfChar(#0, ThemisWindow));
  try
    AThemis.Votes(LFrame);
    Check(False, 'Oversized history frame accepted');
  except
    on EArgumentException do
    begin
    end;
  end;
end;

function ReadText(const APath: String): RawByteString;
var
  LStream: TFileStream;
begin
  LStream := TFileStream.Create(APath, fmOpenRead or fmShareDenyWrite);
  try
    SetLength(Result, LStream.Size);
    if Result <> '' then
    begin
      LStream.ReadBuffer(Result[1], Length(Result));
    end;
  finally
    LStream.Free;
  end;
end;

procedure WriteText(const APath: String; const AValue: RawByteString);
var
  LStream: TFileStream;
begin
  LStream := TFileStream.Create(APath, fmCreate or fmShareExclusive);
  try
    if AValue <> '' then
    begin
      LStream.WriteBuffer(AValue[1], Length(AValue));
    end;
  finally
    LStream.Free;
  end;
end;

procedure ExpectBadLoad(const APath, ALabel: String);
var
  LLoaded: TThemis;
begin
  try
    LLoaded := TThemis.Load(APath);
    LLoaded.Free;
    Check(False, ALabel + ' profile loaded');
  except
    on EReadError do
    begin
    end;
    on EConvertError do
    begin
    end;
  end;
end;

procedure CheckTrainingAndStorage(const ARoot: String);
var
  LBad: TThemisFrame;
  LBadVotes: TThemisVotes;
  LBody: RawByteString;
  LChanged: RawByteString;
  LGood: TThemisFrame;
  LGoodVotes: TThemisVotes;
  LIndex: Integer;
  LLoaded: TThemis;
  LPath: String;
  LProfile: TThemis;
  LReplica: TThemis;
  LReplayPath: String;
  LSeed: Cardinal;
  LWeight: TThemisWeight;
  LWrong: String;
begin
  LProfile := TThemis.Create;
  try
    Check(LProfile.Count = 100, 'Expected one hundred Themis configurations');
    LWrong := IncludeTrailingPathDelimiter(ARoot) + 'unfrozen.themis';
    try
      LProfile.Save(LWrong);
      Check(False, 'Unfrozen profile saved');
    except
      on EWriteError do
      begin
      end;
    end;
    try
      LProfile.Freeze;
      Check(False, 'Untrained profile froze');
    except
      on EInvalidOpException do
      begin
      end;
    end;
    LSeed := $A5A55A5A;
    LGood := RichFrame(LSeed, True);
    LBad := RichFrame(LSeed, False);
    LGoodVotes := LProfile.Votes(LGood);
    LBadVotes := LProfile.Votes(LBad);
    for LIndex := 1 to 48 do
    begin
      LProfile.Prefer(LGoodVotes, LBadVotes);
    end;
    Check(LProfile.Updates = 48, 'Preference update count changed');
    for LIndex := 0 to LProfile.Count - 1 do
    begin
      LWeight := LProfile.Weight(LIndex);
      Check(not IsNan(LWeight.Weight) and not IsInfinite(LWeight.Weight) and
        (Abs(LWeight.Weight) <= 12) and
        not IsNan(LWeight.Center) and not IsInfinite(LWeight.Center) and
        (LWeight.Center >= 0) and (LWeight.Center <= 1) and
        (LWeight.Count <= LProfile.Updates),
        'Invalid trained weight at ' + ThemisId(LIndex));
    end;
    LProfile.Freeze;
    Check(LProfile.Frozen and (Length(LProfile.Identity) = 64),
      'Frozen identity missing');
    LReplica := TThemis.Create;
    try
      for LIndex := 1 to 48 do
      begin
        LReplica.Prefer(LGoodVotes, LBadVotes);
      end;
      LReplica.Freeze;
      Check(LReplica.Identity = LProfile.Identity,
        'Identical pretraining produced different weights');
    finally
      LReplica.Free;
    end;
    try
      LProfile.Prefer(LGoodVotes, LBadVotes);
      Check(False, 'Frozen profile accepted feedback');
    except
      on EInvalidOpException do
      begin
      end;
    end;
    LPath := IncludeTrailingPathDelimiter(ARoot) + 'profile.themis';
    LProfile.Save(LPath);
    try
      LProfile.Save(LPath);
      Check(False, 'Profile overwrote a published file');
    except
      on EWriteError do
      begin
      end;
    end;
    LLoaded := TThemis.Load(LPath);
    try
      Check(LLoaded.Frozen and (LLoaded.Identity = LProfile.Identity) and
        (LLoaded.Updates = LProfile.Updates) and
        (LLoaded.Count = LProfile.Count), 'Loaded profile identity changed');
      for LIndex := 0 to LProfile.Count - 1 do
      begin
        LWeight := LProfile.Weight(LIndex);
        Check((Abs(LLoaded.Weight(LIndex).Weight - LWeight.Weight) < 1.0E-14) and
          (Abs(LLoaded.Weight(LIndex).Center - LWeight.Center) < 1.0E-14) and
          (LLoaded.Weight(LIndex).Count = LWeight.Count),
          'Weight replay changed at ' + ThemisId(LIndex));
      end;
      Check(Abs(LLoaded.Judge(LGood) - LProfile.Judge(LGood)) < 1.0E-12,
        'Loaded judge changed');
      LReplayPath := IncludeTrailingPathDelimiter(ARoot) + 'replay.themis';
      LLoaded.Save(LReplayPath);
      Check(ReadText(LReplayPath) = ReadText(LPath),
        'Loaded profile did not preserve its canonical bytes');
      try
        LLoaded.Prefer(LGoodVotes, LBadVotes);
        Check(False, 'Loaded frozen profile accepted feedback');
      except
        on EInvalidOpException do
        begin
        end;
      end;
    finally
      LLoaded.Free;
    end;

    LBody := ReadText(LPath);
    LChanged := LBody;
    LChanged[70] := AnsiChar(Byte(LChanged[70]) xor 1);
    LWrong := IncludeTrailingPathDelimiter(ARoot) + 'bad-hash.themis';
    WriteText(LWrong, LChanged);
    ExpectBadLoad(LWrong, 'Checksum-damaged');

    LChanged := Copy(LBody, 66, MaxInt);
    LChanged[Length(ThemisScoringVersion)] := 'X';
    LChanged := RawByteString(ThemisHash(LChanged) + #10) + LChanged;
    LWrong := IncludeTrailingPathDelimiter(ARoot) + 'unknown-version.themis';
    WriteText(LWrong, LChanged);
    ExpectBadLoad(LWrong, 'Incompatible scoring version');

    LChanged := Copy(LBody, 66, MaxInt);
    LIndex := Pos(ThemisId(0), String(LChanged));
    Check(LIndex > 0, 'Could not find first provider identity');
    LChanged[LIndex] := 'Z';
    LChanged := RawByteString(ThemisHash(LChanged) + #10) + LChanged;
    LWrong := IncludeTrailingPathDelimiter(ARoot) + 'bad-id.themis';
    WriteText(LWrong, LChanged);
    ExpectBadLoad(LWrong, 'Configuration-damaged');

    LWrong := IncludeTrailingPathDelimiter(ARoot) + 'tiny.themis';
    WriteText(LWrong, 'THEMIS');
    ExpectBadLoad(LWrong, 'Truncated');
  finally
    LProfile.Free;
  end;
end;

var
  LRoot: String;
  LThemis: TThemis;
begin
  Check(ParamCount = 1, 'Supply a fresh test directory');
  LRoot := ParamStr(1);
  Check(ForceDirectories(LRoot), 'Could not create test directory');
  CheckRegistry;
  LThemis := TThemis.Create;
  try
    CheckVotesAndRelabel(LThemis);
    CheckEdges(LThemis);
  finally
    LThemis.Free;
  end;
  CheckTrainingAndStorage(LRoot);
  WriteLn('PASS 50 providers, 100 configurations, relabeling, training and storage');
end.
