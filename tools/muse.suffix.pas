(*
Copyright (c) 2026 mr-highball
SPDX-License-Identifier: LicenseRef-Muse-NC-1.0
Muse - noncommercial research and use with attribution.
Commercial use requires written permission. See LICENSE and NOTICE.md.
*)
unit muse.suffix;

{$mode delphi}
{$H+}

interface

type
  TSuffixHistogram = array[Byte] of QWord;

  TSuffixCounts = class
  private const
    MaximumPromptCount = 4096;
    MaximumSuffixOrder = 16;
  private type
    TSuffixNode = record
      Next: array[Byte] of Integer;
    end;
    TSuffixNodeArray = array of TSuffixNode;
    TSuffixStatistics = record
      Histogram: TSuffixHistogram;
      Total: QWord;
    end;
    TSuffixStatisticsArray = array of TSuffixStatistics;
    TPrompt = record
      Value: RawByteString;
      Nodes: array[0..MaximumSuffixOrder] of Integer;
    end;
    TPromptArray = array of TPrompt;
  private
    FNodeCount: Integer;
    FNodes: TSuffixNodeArray;
    FPrompts: TPromptArray;
    FStatistics: TSuffixStatisticsArray;
    function FindPrompt(const APrompt: RawByteString): Integer;
    procedure IncrementNode(const ANode: Integer; const AByte: Byte);
  public
    constructor Create(const APrompts: array of RawByteString);
    procedure Observe(const ABytes: RawByteString);
    procedure Predict(const APrompt: RawByteString; const AMaxOrder: Integer;
      out AOrder: Integer; out ACounts: TSuffixHistogram);
  end;

implementation

uses
  SysUtils;

constructor TSuffixCounts.Create(const APrompts: array of RawByteString);
var
  LByte: Byte;
  LIndex: Integer;
  LMaximumNodes: Integer;
  LNode: Integer;
  LOrder: Integer;
  LPromptLength: Integer;
begin
  inherited Create;
  if Length(APrompts) > MaximumPromptCount then
  begin
    raise EArgumentOutOfRangeException.CreateFmt(
      'Suffix prompt count exceeds %d', [MaximumPromptCount]);
  end;
  LMaximumNodes := 1;
  for LIndex := 0 to High(APrompts) do
  begin
    LPromptLength := Length(APrompts[LIndex]);
    if LPromptLength > MaximumSuffixOrder then
    begin
      LPromptLength := MaximumSuffixOrder;
    end;
    Inc(LMaximumNodes, LPromptLength);
  end;
  SetLength(FNodes, LMaximumNodes);
  SetLength(FStatistics, LMaximumNodes);
  SetLength(FPrompts, Length(APrompts));
  FNodeCount := 1;
  for LIndex := 0 to High(APrompts) do
  begin
    FPrompts[LIndex].Value := APrompts[LIndex];
    FPrompts[LIndex].Nodes[0] := 0;
    LPromptLength := Length(APrompts[LIndex]);
    if LPromptLength > MaximumSuffixOrder then
    begin
      LPromptLength := MaximumSuffixOrder;
    end;
    LNode := 0;
    for LOrder := 1 to LPromptLength do
    begin
      LByte := Byte(APrompts[LIndex][Length(APrompts[LIndex]) - LOrder + 1]);
      if FNodes[LNode].Next[LByte] = 0 then
      begin
        if FNodeCount >= Length(FNodes) then
        begin
          raise EInvalidOpException.Create('Suffix trie capacity was exceeded');
        end;
        FNodes[LNode].Next[LByte] := FNodeCount;
        Inc(FNodeCount);
      end;
      LNode := FNodes[LNode].Next[LByte];
      FPrompts[LIndex].Nodes[LOrder] := LNode;
    end;
  end;
end;

function TSuffixCounts.FindPrompt(const APrompt: RawByteString): Integer;
var
  LIndex: Integer;
begin
  for LIndex := 0 to High(FPrompts) do
  begin
    if FPrompts[LIndex].Value = APrompt then
    begin
      Exit(LIndex);
    end;
  end;
  Result := -1;
end;

procedure TSuffixCounts.IncrementNode(const ANode: Integer;
  const AByte: Byte);
begin
  Inc(FStatistics[ANode].Histogram[AByte]);
  Inc(FStatistics[ANode].Total);
end;

procedure TSuffixCounts.Observe(const ABytes: RawByteString);
var
  LByte: Byte;
  LNode: Integer;
  LOrder: Integer;
  LPosition: Integer;
begin
  for LPosition := 1 to Length(ABytes) do
  begin
    LByte := Byte(ABytes[LPosition]);
    IncrementNode(0, LByte);
    LNode := 0;
    LOrder := 1;
    while (LOrder <= MaximumSuffixOrder) and
      (LPosition - LOrder >= 1) do
    begin
      LNode := FNodes[LNode].Next[Byte(ABytes[LPosition - LOrder])];
      if LNode = 0 then
      begin
        Break;
      end;
      IncrementNode(LNode, LByte);
      Inc(LOrder);
    end;
  end;
end;

procedure TSuffixCounts.Predict(const APrompt: RawByteString;
  const AMaxOrder: Integer; out AOrder: Integer;
  out ACounts: TSuffixHistogram);
var
  LMaximumOrder: Integer;
  LNode: Integer;
  LOrder: Integer;
  LPrompt: Integer;
begin
  if AMaxOrder < 0 then
  begin
    raise EArgumentOutOfRangeException.Create(
      'Maximum suffix order cannot be negative');
  end;
  LPrompt := FindPrompt(APrompt);
  if LPrompt < 0 then
  begin
    raise EArgumentException.Create('Prompt was not registered');
  end;
  LMaximumOrder := AMaxOrder;
  if LMaximumOrder > MaximumSuffixOrder then
  begin
    LMaximumOrder := MaximumSuffixOrder;
  end;
  if LMaximumOrder > Length(APrompt) then
  begin
    LMaximumOrder := Length(APrompt);
  end;
  for LOrder := LMaximumOrder downto 0 do
  begin
    LNode := FPrompts[LPrompt].Nodes[LOrder];
    if FStatistics[LNode].Total > 0 then
    begin
      AOrder := LOrder;
      ACounts := FStatistics[LNode].Histogram;
      Exit;
    end;
  end;
  AOrder := -1;
  ACounts := Default(TSuffixHistogram);
end;

end.
