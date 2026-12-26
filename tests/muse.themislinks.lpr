(*
Copyright (c) 2026 mr-highball
SPDX-License-Identifier: LicenseRef-Muse-NC-1.0
Muse - noncommercial research and use with attribution.
Commercial use requires written permission. See LICENSE and NOTICE.md.
*)
program MuseThemisLinksTest;

{$mode delphi}
{$H+}

uses
  Classes,
  Math,
  SysUtils,
  muse.model,
  muse.themis,
  muse.themis.graph,
  muse.themis.links;

const
  CVisibleBytes = 65536;

procedure Check(const ACondition: Boolean; const AMessage: String);
begin
  if not ACondition then
  begin
    raise Exception.Create(AMessage);
  end;
end;

procedure WriteBytes(const APath: String; const AValue: RawByteString);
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

function ReadBytes(const APath: String): RawByteString;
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

function Noise(const ASeed, ACount: Integer): RawByteString;
var
  LIndex: Integer;
  LState: Cardinal;
begin
  SetLength(Result, ACount);
  LState := Cardinal(ASeed) xor $9E3779B9;
  for LIndex := 1 to ACount do
  begin
    LState := Cardinal((QWord(LState) * 1664525 + 1013904223) and $FFFFFFFF);
    Result[LIndex] := AnsiChar((LState shr 24) xor (LIndex mod 251));
  end;
end;

function Cue(const ACase: Integer; const ALeft: Boolean): RawByteString;
begin
  if ALeft then
  begin
    Result := 'CUE-ALPHA-' + IntToHex(ACase, 4) + '-NORTH';
  end
  else
  begin
    Result := 'CUE-OMEGA-' + IntToHex(ACase, 4) + '-SOUTH';
  end;
end;

function SharedSuffix(const ACase, ALength: Integer): RawByteString;
begin
  Result := Noise(7000 + ACase * 97, ALength);
end;

function Witness(const ACase, ASuffixLength, AGap: Integer;
  const ALeft: Boolean): RawByteString;
var
  LAnswer: Byte;
begin
  if ALeft then
  begin
    LAnswer := $D1 + ACase;
  end
  else
  begin
    LAnswer := $E1 + ACase;
  end;
  Result := Noise(11000 + ACase * 31 + Ord(ALeft), 71) +
    Cue(ACase, ALeft) + Noise(13000 + ACase * 43 + Ord(ALeft), AGap) +
    SharedSuffix(ACase, ASuffixLength) + AnsiChar(LAnswer) +
    Noise(17000 + ACase * 59 + Ord(ALeft), 401);
end;

function TrainingCorpus: RawByteString;
const
  CSuffixLengths: array[0..2] of Integer = (16, 64, 256);
  CGaps: array[0..2] of Integer = (16, 96, 240);
var
  LCase: Integer;
  LRound: Integer;
begin
  Result := '';
  LRound := 0;
  while Length(Result) < CVisibleBytes do
  begin
    for LCase := 0 to 2 do
    begin
      Result := Result + Witness(LCase, CSuffixLengths[LCase], CGaps[LCase],
        True) + Noise(21000 + LRound * 17 + LCase, 901) +
        Witness(LCase, CSuffixLengths[LCase], CGaps[LCase], False) +
        Noise(25000 + LRound * 23 + LCase, 919);
    end;
    Inc(LRound);
  end;
  SetLength(Result, CVisibleBytes);
end;

function BaseChoices: TThemisChoices;
var
  LIndex: Integer;
begin
  Result := nil;
  SetLength(Result, 8);
  for LIndex := 0 to High(Result) do
  begin
    Result[LIndex] := Default(TThemisChoice);
    Result[LIndex].Value := $D1 + LIndex;
    Result[LIndex].Probability := 1.0 / Length(Result);
    Result[LIndex].Depth := 4;
    Result[LIndex].Exposure := 8;
  end;
end;

function ProbabilityOf(const AChoices: TThemisChoices;
  const AValue: Byte): Double;
var
  LIndex: Integer;
begin
  Result := -1;
  for LIndex := 0 to High(AChoices) do
  begin
    if AChoices[LIndex].Value = AValue then
    begin
      Exit(AChoices[LIndex].Probability);
    end;
  end;
end;

procedure ExpectOpenFailure(const APath, AHash, ALabel: String;
  const AVerify: Boolean);
var
  LLinks: TThemisLinks;
begin
  try
    LLinks := TThemisLinks.Open(APath, AHash);
    try
      if AVerify then
      begin
        LLinks.Verify;
      end;
    finally
      LLinks.Free;
    end;
    Check(False, ALabel + ' links opened');
  except
    on EReadError do
    begin
    end;
    on EFOpenError do
    begin
    end;
    on EInOutError do
    begin
    end;
    on EArgumentException do
    begin
    end;
  end;
end;

procedure CheckCues(const ALinks: TThemisLinks);
const
  CSuffixLengths: array[0..2] of Integer = (16, 64, 256);
  CGaps: array[0..2] of Integer = (16, 96, 240);
var
  LBase: TThemisChoices;
  LCase: Integer;
  LCued: TThemisChoices;
  LHistory: TMuseSpans;
  LLeft: Byte;
  LNeutral: TThemisChoices;
  LPrompt: RawByteString;
  LRight: Byte;
begin
  SetLength(LHistory, 0);
  LBase := BaseChoices;
  for LCase := 0 to 2 do
  begin
    LLeft := $D1 + LCase;
    LRight := $E1 + LCase;
    { Only the earlier cue may vary. Both queries share the very same
      unseen filler and suffix, so no gap byte can identify the answer. }
    LPrompt := Cue(LCase, True) + Noise(81000 + LCase * 43,
      CGaps[LCase]) + SharedSuffix(LCase, CSuffixLengths[LCase]);
    ALinks.Activate(LPrompt, LHistory);
    LNeutral := ALinks.Choices(LPrompt, LBase, False);
    LCued := ALinks.Choices(LPrompt, LBase, True);
    Check(Length(LNeutral) >= Length(LBase),
      'Neutral choices lost candidates beyond the four-follower boundary');
    Check(Length(LCued) >= Length(LBase),
      'Cued choices lost candidates beyond the four-follower boundary');
    Check(ProbabilityOf(LCued, LLeft) > ProbabilityOf(LCued, LRight),
      'Distant left cue did not direct ambiguous suffix ' + IntToStr(LCase));
    Check((Abs(ProbabilityOf(LCued, LLeft) -
      ProbabilityOf(LNeutral, LLeft)) +
      Abs(ProbabilityOf(LCued, LRight) -
      ProbabilityOf(LNeutral, LRight))) > 1E-12,
      'Cue did not change ambiguous funding ' + IntToStr(LCase));

    LPrompt := Cue(LCase, False) + Noise(81000 + LCase * 43,
      CGaps[LCase]) + SharedSuffix(LCase, CSuffixLengths[LCase]);
    ALinks.Activate(LPrompt, LHistory);
    LCued := ALinks.Choices(LPrompt, LBase, True);
    Check(ProbabilityOf(LCued, LRight) > ProbabilityOf(LCued, LLeft),
      'Distant right cue did not reverse direction ' + IntToStr(LCase));
  end;

  LPrompt := 'UNSEEN-CUE-CONTROL' + RawByteString(StringOfChar(#$FF, 96));
  ALinks.Activate(LPrompt, LHistory);
  LCued := ALinks.Choices(LPrompt, LBase, True);
  LNeutral := ALinks.Choices(LPrompt, LBase, False);
  Check(Abs(ProbabilityOf(LCued, $D2) - ProbabilityOf(LNeutral, $D2)) < 1E-12,
    'Unseen cue changed an ambiguous control');
end;

procedure Main;
var
  LBad: String;
  LCorpus: RawByteString;
  LHash: String;
  LLinks: TThemisLinks;
  LOutput: String;
  LOutputTwin: String;
  LRoot: String;
  LSource: String;
  LSourceTwin: String;
  LTruncated: String;
begin
  Check(ParamCount = 1, 'Supply one fresh test directory');
  LRoot := ParamStr(1);
  Check(not DirectoryExists(LRoot), 'Test directory must be fresh');
  Check(ForceDirectories(LRoot), 'Could not create test directory');
  LCorpus := TrainingCorpus;
  LHash := ThemisHash(LCorpus);
  LSource := IncludeTrailingPathDelimiter(LRoot) + 'links-source.bin';
  LSourceTwin := IncludeTrailingPathDelimiter(LRoot) + 'links-source-twin.bin';
  LOutput := IncludeTrailingPathDelimiter(LRoot) + 'themis.links';
  LOutputTwin := IncludeTrailingPathDelimiter(LRoot) + 'themis-twin.links';
  WriteBytes(LSource, LCorpus + 'HIDDEN-SUFFIX-MUST-NOT-BE-READ');
  WriteBytes(LSourceTwin, LCorpus + 'DIFFERENT-HIDDEN-SUFFIX');
  LearnThemisLinks(LSource, CVisibleBytes, LHash, LOutput);
  LearnThemisLinks(LSourceTwin, CVisibleBytes, LHash, LOutputTwin);
  Check(ReadBytes(LOutput) = ReadBytes(LOutputTwin),
    'Bytes beyond the declared training prefix changed learned links');

  try
    LearnThemisLinks(LSource, CVisibleBytes, LHash, LOutput);
    Check(False, 'Link output overwrite accepted');
  except
    on EWriteError do
    begin
    end;
    on EArgumentException do
    begin
    end;
  end;

  LLinks := TThemisLinks.Open(LOutput, LHash);
  try
    LLinks.Verify;
    CheckCues(LLinks);
  finally
    LLinks.Free;
  end;

  ExpectOpenFailure(LOutput, StringOfChar('0', 64), 'Mismatched digest', False);
  LTruncated := IncludeTrailingPathDelimiter(LRoot) + 'truncated.links';
  WriteBytes(LTruncated, Copy(ReadBytes(LOutput), 1, 97));
  ExpectOpenFailure(LTruncated, LHash, 'Truncated', True);
  LBad := IncludeTrailingPathDelimiter(LRoot) + 'corrupt.links';
  LCorpus := ReadBytes(LOutput);
  Check(Length(LCorpus) > 0, 'Cannot corrupt empty links');
  LCorpus[Length(LCorpus)] := AnsiChar(Byte(LCorpus[Length(LCorpus)]) xor $A5);
  WriteBytes(LBad, LCorpus);
  ExpectOpenFailure(LBad, LHash, 'Corrupt final page', True);
  WriteLn('PASS Themis expanded proposals and distant cues');
end;

begin
  Main;
end.
