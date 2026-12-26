(*
Copyright (c) 2026 mr-highball
SPDX-License-Identifier: LicenseRef-Muse-NC-1.0
Muse - noncommercial research and use with attribution.
Commercial use requires written permission. See LICENSE and NOTICE.md.
*)
program MuseMirrorLinks;

{$mode delphi}
{$H+}

uses
  Classes,
  SysUtils,
  muse.model,
  muse.themis,
  muse.themis.graph,
  muse.themis.links;

const
  CCorpusBytes = 8192;
  CPrimarySupport = 5;
  CSecondarySupport = 1;

procedure Check(const ACondition: Boolean; const AMessage: String);
begin
  if not ACondition then
  begin
    raise Exception.Create(AMessage);
  end;
end;

function Noise(const ASeed, ACount: Integer): RawByteString;
var
  LIndex: Integer;
  LState: Cardinal;
begin
  SetLength(Result, ACount);
  LState := Cardinal(ASeed);
  for LIndex := 1 to ACount do
  begin
    LState := Cardinal((QWord(LState) * 1664525 + 1013904223) and $FFFFFFFF);
    Result[LIndex] := AnsiChar(33 + LState mod 90);
  end;
end;

function Witness(const ABridge: RawByteString;
  const ASeed: Integer): RawByteString;
begin
  Result := Noise(ASeed, 97) + 'ANCHOR-LEFT-BEGIN-AB' + ABridge +
    'CD-END-ANCHOR-RIGHT' + Noise(ASeed + 1, 181);
end;

function Corpus: RawByteString;
var
  LIndex: Integer;
begin
  Result := '';
  for LIndex := 1 to CPrimarySupport do
  begin
    Result := Result + Witness(#$00#$FF, 1000 + LIndex * 7);
  end;
  for LIndex := 1 to CSecondarySupport do
  begin
    Result := Result + Witness('UV', 2000 + LIndex * 11);
  end;
  { These controls have only one matching boundary and cannot propose. }
  Result := Result + Noise(3000, 83) +
    'ANCHOR-LEFT-BEGIN-ABNOCD-ONE-SIDED' + Noise(3001, 197);
  Result := Result + Noise(4000, 73) +
    'ONE-SIDED-CD-END-ANCHOR-RIGHT' + Noise(4001, 173);
  while Length(Result) < 6500 do
  begin
    Result := Result + Noise(4400 + Length(Result), 251);
  end;
  Result := Result + Noise(4500, 211) +
    'DISTANT-REFLECTION-OUTPUT-CUE-RL' + #$10#$00#$E1 +
    'RR-DISTANT-REFLECTION-END' + Noise(4501, 233);
  while Length(Result) < CCorpusBytes do
  begin
    Result := Result + Noise(5000 + Length(Result), 251);
  end;
  SetLength(Result, CCorpusBytes);
end;

function RepetitiveCorpus: RawByteString;
begin
  Result := StringOfChar('A', CCorpusBytes);
end;

procedure WriteBytes(const APath: String; const AValue: RawByteString);
var
  LStream: TFileStream;
begin
  LStream := TFileStream.Create(APath, fmCreate or fmShareExclusive);
  try
    LStream.WriteBuffer(AValue[1], Length(AValue));
  finally
    LStream.Free;
  end;
end;

function Find(const ABridges: TThemisBridges;
  const AValue: RawByteString): Integer;
var
  LIndex: Integer;
begin
  for LIndex := 0 to High(ABridges) do
  begin
    if ABridges[LIndex].Value = AValue then
    begin
      Exit(LIndex);
    end;
  end;
  Result := -1;
end;

function SameChoices(const ALeft, ARight: TThemisChoices): Boolean;
var
  LIndex: Integer;
begin
  if Length(ALeft) <> Length(ARight) then
  begin
    Exit(False);
  end;
  for LIndex := 0 to High(ALeft) do
  begin
    if (ALeft[LIndex].Value <> ARight[LIndex].Value) or
        (ALeft[LIndex].Probability <> ARight[LIndex].Probability) or
        (ALeft[LIndex].Depth <> ARight[LIndex].Depth) or
        (ALeft[LIndex].Exposure <> ARight[LIndex].Exposure) then
    begin
      Exit(False);
    end;
  end;
  Result := True;
end;

procedure CheckBridges(const ALinks: TThemisLinks);
var
  LBridges: TThemisBridges;
  LHistory: TMuseSpans;
  LIndex: Integer;
  LReads: Int64;
begin
  LHistory := ['CD-END-ANCHOR-RIGHT'];
  ALinks.Activate('ANCHOR-LEFT-BEGIN-AB', LHistory);
  LReads := ALinks.Reads;
  LBridges := ALinks.Bridges('BEGIN-AB', 'CD-END', 4);
  Check(ALinks.Reads = LReads,
    'Bridge lookup read pages outside activated witness regions');
  Check((Length(LBridges) > 0) and (Length(LBridges) <= 4),
    'Bridge result count is outside its bound');
  LIndex := Find(LBridges, #$00#$FF);
  Check(LIndex >= 0, 'Binary bridge was not recovered');
  Check((LBridges[LIndex].LeftMatch = Length('BEGIN-AB')) and
    (LBridges[LIndex].RightMatch = Length('CD-END')),
    'Binary bridge lost exact boundary evidence');
  Check((LBridges[LIndex].Support >= 2) and
    (LBridges[LIndex].Support <= CPrimarySupport),
    'Overlapping active regions double-counted a binary witness');
  LIndex := Find(LBridges, 'UV');
  Check(LIndex >= 0, 'Secondary bridge was not recovered');
  Check(LBridges[LIndex].Support = CSecondarySupport,
    'A single secondary witness was counted more than once');
  Check(Find(LBridges, '') < 0, 'An empty draft became a bridge');
  Check(Find(LBridges, 'NOCD') < 0,
    'One-sided evidence became a bridge');
  Check((LBridges[0].Value = #$00#$FF) and
    (LBridges[0].Support > LBridges[LIndex].Support),
    'Distinct support did not rank the primary bridge first');

  LBridges := ALinks.Bridges('AB', 'CD', 1);
  Check(Length(LBridges) = 0,
    'Byte limit admitted a two-byte learned bridge');
end;

procedure CheckArguments(const ALinks: TThemisLinks);
begin
  try
    ALinks.Bridges('', 'CD', 4);
    Check(False, 'Empty left boundary accepted');
  except
    on EArgumentException do
    begin
    end;
  end;
  try
    ALinks.Bridges('AB', 'CD', 17);
    Check(False, 'Oversized bridge bound accepted');
  except
    on EArgumentException do
    begin
    end;
  end;
end;

procedure CheckReflection(const ALinks: TThemisLinks);
var
  LActive: Integer;
  LAdded: Integer;
  LBase: TThemisChoices;
  LBaselineChoices: TThemisChoices;
  LBridges: TThemisBridges;
  LHistory: TMuseSpans;
  LReflectionChoices: TThemisChoices;
begin
  LHistory := nil;
  SetLength(LBase, 2);
  LBase[0].Value := Ord('A');
  LBase[0].Probability := 0.5;
  LBase[1].Value := Ord('B');
  LBase[1].Probability := 0.5;
  ALinks.Activate('ANCHOR-LEFT-BEGIN-AB', LHistory);
  LActive := ALinks.ActiveRegions;
  LBaselineChoices := ALinks.Choices('AB', LBase, True);
  LBridges := ALinks.Bridges('RL', 'RR', 3);
  Check(Find(LBridges, #$10#$00#$E1) < 0,
    'Inactive reflection witness leaked into the baseline');
  LAdded := ALinks.BeginReflection('ANCHOR-LEFT-BEGIN-AB',
    'DISTANT-REFLECTION-OUTPUT-CUE');
  Check((LAdded > 0) and (LAdded <= 8),
    'Reflection did not activate a bounded output-backed overlay');
  Check(ALinks.ActiveRegions = LActive,
    'Reflection overlay changed the baseline active regions');
  LReflectionChoices := ALinks.Choices('AB', LBase, True);
  Check(SameChoices(LBaselineChoices, LReflectionChoices),
    'Reflection overlay changed regular choices');
  LBridges := ALinks.Bridges('RL', 'RR', 3);
  Check(Find(LBridges, #$10#$00#$E1) >= 0,
    'Distant binary output did not activate its learned bridge');
  LAdded := ALinks.BeginReflection('ANCHOR-LEFT-BEGIN-AB',
    'DISTANT-REFLECTION-OUTPUT-CUE');
  Check((LAdded > 0) and (LAdded <= 8),
    'A second reflection pass did not rebuild its bounded overlay');
  ALinks.EndReflection;
  Check(ALinks.ActiveRegions = LActive,
    'EndReflection did not restore the original active regions');
  LBridges := ALinks.Bridges('RL', 'RR', 3);
  Check(Find(LBridges, #$10#$00#$E1) < 0,
    'Reflection witness remained active after restoration');

  ALinks.Activate('x', LHistory);
  Check(ALinks.ActiveRegions = 0,
    'Short control unexpectedly activated baseline regions');
  LBaselineChoices := ALinks.Choices('x', LBase, True);
  ALinks.BeginReflection('x', 'DISTANT-REFLECTION-OUTPUT-CUE');
  LReflectionChoices := ALinks.Choices('x', LBase, True);
  Check(SameChoices(LBaselineChoices, LReflectionChoices),
    'Reflection changed choices with no baseline active region');
  ALinks.EndReflection;
end;

procedure CheckRepetitive(const ARoot: String);
var
  LAgain: TThemisBridges;
  LBridges: TThemisBridges;
  LCorpus: RawByteString;
  LHash: String;
  LHistory: TMuseSpans;
  LIndex: Integer;
  LLinks: TThemisLinks;
  LLinksPath: String;
  LReads: Int64;
  LSource: String;
begin
  LCorpus := RepetitiveCorpus;
  LHash := ThemisHash(LCorpus);
  LSource := IncludeTrailingPathDelimiter(ARoot) + 'repeat-source.bin';
  LLinksPath := IncludeTrailingPathDelimiter(ARoot) + 'repeat.links';
  WriteBytes(LSource, LCorpus);
  LearnThemisLinks(LSource, Length(LCorpus), LHash, LLinksPath);
  LLinks := TThemisLinks.Open(LLinksPath, LHash);
  try
    LHistory := [StringOfChar('A', 8)];
    LLinks.Activate(StringOfChar('A', 8), LHistory);
    LReads := LLinks.Reads;
    LBridges := LLinks.Bridges(StringOfChar('A', 2),
      StringOfChar('A', 2), 16);
    Check(LLinks.Reads = LReads,
      'Repetitive bridge lookup performed additional disk reads');
    Check(Length(LBridges) = 4,
      'Repetitive corpus did not return four bounded bridges');
    for LIndex := 0 to High(LBridges) do
    begin
      Check((Length(LBridges[LIndex].Value) >= 1) and
        (Length(LBridges[LIndex].Value) <= 16),
        'Repetitive bridge escaped its byte bound');
      Check((LBridges[LIndex].Support > 100) and
        (LBridges[LIndex].Support <= CCorpusBytes),
        'Repetitive witness support was duplicated or lost');
    end;
    LAgain := LLinks.Bridges(StringOfChar('A', 2),
      StringOfChar('A', 2), 16);
    Check(Length(LAgain) = Length(LBridges),
      'Repeated zero-corpus lookup changed the result count');
    for LIndex := 0 to High(LBridges) do
    begin
      Check((LAgain[LIndex].Value = LBridges[LIndex].Value) and
        (LAgain[LIndex].Support = LBridges[LIndex].Support),
        'Repeated zero-corpus lookup changed a result');
    end;
    Check(LLinks.Reads = LReads,
      'Repeated zero-corpus lookup performed additional disk reads');
  finally
    LLinks.Free;
  end;
end;

procedure Main;
var
  LCorpus: RawByteString;
  LHash: String;
  LLinks: TThemisLinks;
  LLinksPath: String;
  LRoot: String;
  LSource: String;
begin
  Check(ParamCount = 1, 'Supply one fresh test directory');
  LRoot := ParamStr(1);
  Check(not DirectoryExists(LRoot), 'Test directory must be fresh');
  Check(ForceDirectories(LRoot), 'Could not create test directory');
  LCorpus := Corpus;
  LHash := ThemisHash(LCorpus);
  LSource := IncludeTrailingPathDelimiter(LRoot) + 'mirror-source.bin';
  LLinksPath := IncludeTrailingPathDelimiter(LRoot) + 'mirror.links';
  WriteBytes(LSource, LCorpus);
  LearnThemisLinks(LSource, Length(LCorpus), LHash, LLinksPath);
  LLinks := TThemisLinks.Open(LLinksPath, LHash);
  try
    CheckBridges(LLinks);
    CheckArguments(LLinks);
    CheckReflection(LLinks);
  finally
    LLinks.Free;
  end;
  CheckRepetitive(LRoot);
  WriteLn('PASS bounded two-sided binary bridge witnesses');
end;

begin
  Main;
end.
