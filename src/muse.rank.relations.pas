(*
Copyright (c) 2026 mr-highball
SPDX-License-Identifier: LicenseRef-Muse-NC-1.0
Muse - noncommercial research and use with attribution.
Commercial use requires written permission. See LICENSE and NOTICE.md.
*)
unit muse.rank.relations;

{$mode delphi}
{$H+}

interface

uses
  Classes,
  muse.model;

type
  TRankEvidence = record
    Relevance: Double;
    Coherence: Double;
    Completeness: Double;
    Grounding: Double;
    Novelty: Double;
    SeenOutput: Boolean;
    CoverageKnown: Boolean;
  end;

  TRankRelation = record
    Left: QWord;
    Right: QWord;
    Support: Cardinal;
    Kind: Byte;
    Used: Boolean;
  end;
  TRankRelationsTable = array of TRankRelation;

  { A bounded, byte-agnostic relation graph. It retains hashed byte spans and
    their learned co-occurrence, adjacency and ending counts. Hashes are only
    revision-local evidence keys. They are never decoded into text or tokens. }
  TRankRelations = class
  private
    FCount: Integer;
    FObservations: Cardinal;
    FOmitted: Cardinal;
    FTable: TRankRelationsTable;
    function GetCapacity: Integer;
    procedure Grow;
    function Find(const AKind: Byte; const ALeft, ARight: QWord;
      const ACreate: Boolean): Integer;
    function Support(const AKind: Byte; const ALeft, ARight: QWord): Cardinal;
    procedure Increment(const AKind: Byte; const ALeft, ARight: QWord);
  public
    constructor Create;
    procedure Observe(const APrompt: RawByteString; const AHistory: TMuseSpans;
      const AOutput: RawByteString; const AHasEnd: Boolean = True);
    function Evidence(const APrompt: RawByteString; const AHistory: TMuseSpans;
      const AOutput: RawByteString; const ATerminal: Boolean): TRankEvidence;
    function Clone: TRankRelations;
    procedure SaveToStream(const AStream: TStream);
    procedure LoadFromStream(const AStream: TStream);
    property Count: Integer read FCount;
    property Capacity: Integer read GetCapacity;
    property Omitted: Cardinal read FOmitted;
  end;

implementation

uses
  SysUtils,
  Math;

const
  CFormatMagic: array[0..7] of AnsiChar = 'MUSEREL1';
  CFormatVersion = 3;
  CMaximumRelations = 262144;
  CMaximumTableSize = 524288;
  CInitialTableSize = 1024;
  CMaximumInputFeatures = 24;
  CMaximumHistoryFrames = 8;
  CMaximumOutputFeatures = 48;
  CMaximumAssociatedInputs = 12;
  CMaximumAssociatedOutputs = 24;
  CMaximumFeatureLength = 4;
  CInnerSamples = 16;
  CMaximumCount = High(Cardinal) - 1;

  rkInputDocument = 1;
  rkOutputDocument = 2;
  rkInputOutput = 3;
  rkOutputAdjacent = 4;
  rkOutputEnd = 5;
  rkInputEnd = 6;
  rkWholeOutput = 7;
  rkEmptyOutput = 8;
  rkInputEmpty = 9;
  rkEnding = 10;
  rkInterior = 11;

type
  TFeature = record
    Key: QWord;
    Offset: Integer;
    Size: Integer;
  end;
  TFeatures = array of TFeature;
  TBoundary = record
    Left: QWord;
    Right: QWord;
    NearLeft: QWord;
    NearRight: QWord;
  end;
  TBoundaries = array of TBoundary;

function RotL(const AValue: QWord; const ACount: Integer): QWord;
begin
  Result := (AValue shl ACount) or (AValue shr (64 - ACount));
end;

{$push}
{$Q-}
{$R-}
function Mix(const AValue: QWord): QWord;
begin
  Result := AValue;
  Result := (Result xor (Result shr 30)) * QWord($BF58476D1CE4E5B9);
  Result := (Result xor (Result shr 27)) * QWord($94D049BB133111EB);
  Result := Result xor (Result shr 31);
end;

function RelationHash(const AKind: Byte; const ALeft, ARight: QWord): QWord;
begin
  Result := Mix(ALeft xor RotL(ARight, 23) xor (QWord(AKind) shl 56));
end;

function FeatureHash(const AData: RawByteString; const AOffset, ASize: Integer): QWord;
var
  LIndex: Integer;
begin
  Result := QWord($CBF29CE484222325) xor QWord(ASize);
  for LIndex := AOffset to AOffset + ASize - 1 do
  begin
    Result := (Result xor Byte(AData[LIndex])) * QWord($100000001B3);
  end;
  Result := Mix(Result xor (QWord(ASize) shl 57));
  if Result = 0 then
  begin
    Result := 1;
  end;
end;

function WholeHash(const AData: RawByteString): QWord;
var
  LIndex: Integer;
begin
  Result := QWord($84222325CBF29CE4) xor QWord(Length(AData));
  for LIndex := 1 to Length(AData) do
  begin
    Result := (Result xor Byte(AData[LIndex])) * QWord($100000001B3);
  end;
  Result := Mix(Result xor (QWord(Length(AData)) shl 32));
  if Result = 0 then
  begin
    Result := 1;
  end;
end;
{$pop}

function ContainsFeature(const AFeatures: TFeatures; const AKey: QWord): Boolean;
var
  LFeature: TFeature;
begin
  for LFeature in AFeatures do
  begin
    if LFeature.Key = AKey then
    begin
      Exit(True);
    end;
  end;
  Result := False;
end;

procedure AppendFeature(var AFeatures: TFeatures; const AData: RawByteString;
  const AOffset, ASize, AMaximum: Integer);
var
  LFeature: TFeature;
begin
  if (AOffset < 1) or (ASize < 1) or
    (AOffset + ASize - 1 > Length(AData)) or
    (Length(AFeatures) >= AMaximum) then
  begin
    Exit;
  end;
  LFeature.Key := FeatureHash(AData, AOffset, ASize);
  if ContainsFeature(AFeatures, LFeature.Key) then
  begin
    Exit;
  end;
  LFeature.Offset := AOffset;
  LFeature.Size := ASize;
  SetLength(AFeatures, Length(AFeatures) + 1);
  AFeatures[High(AFeatures)] := LFeature;
end;

procedure ExtractFeatures(const AData: RawByteString; const AMaximum: Integer;
  out AFeatures: TFeatures);
var
  LAvailable: Integer;
  LIndex: Integer;
  LOffset: Integer;
  LSize: Integer;
  LSlots: Integer;
begin
  AFeatures := nil;
  if (AData = '') or (AMaximum <= 0) then
  begin
    Exit;
  end;
  { Preserve both ends, then distribute the remaining features over the span.
    This avoids a prefix-only bias while keeping inference bounded. }
  for LSize := 1 to Min(CMaximumFeatureLength, Length(AData)) do
  begin
    AppendFeature(AFeatures, AData, 1, LSize, AMaximum);
    AppendFeature(AFeatures, AData, Length(AData) - LSize + 1, LSize, AMaximum);
  end;
  LSlots := Max(1, AMaximum - Length(AFeatures));
  for LSize := CMaximumFeatureLength downto 1 do
  begin
    LAvailable := Length(AData) - LSize;
    if LAvailable < 0 then
    begin
      Continue;
    end;
    for LIndex := 0 to LSlots - 1 do
    begin
      if LSlots = 1 then
      begin
        LOffset := 1 + LAvailable div 2;
      end
      else
      begin
        LOffset := 1 + (Int64(LAvailable) * LIndex) div (LSlots - 1);
      end;
      AppendFeature(AFeatures, AData, LOffset, LSize, AMaximum);
      if Length(AFeatures) >= AMaximum then
      begin
        Exit;
      end;
    end;
  end;
end;

procedure AppendFrameFeatures(var ATarget: TFeatures; const AData: RawByteString;
  const AMaximum: Integer);
var
  LFeature: TFeature;
  LLocal: TFeatures;
begin
  ExtractFeatures(AData, Max(0, AMaximum - Length(ATarget)), LLocal);
  for LFeature in LLocal do
  begin
    if Length(ATarget) >= AMaximum then
    begin
      Exit;
    end;
    if not ContainsFeature(ATarget, LFeature.Key) then
    begin
      SetLength(ATarget, Length(ATarget) + 1);
      ATarget[High(ATarget)] := LFeature;
    end;
  end;
end;

procedure ExtractInputFeatures(const APrompt: RawByteString;
  const AHistory: TMuseSpans; out AFeatures: TFeatures);
var
  LFrame: Integer;
begin
  AFeatures := nil;
  { The immediate prompt receives half the budget. Recent history receives the
    other half in reverse order. Duplicate ubiquitous suffixes collapse. }
  if Length(AHistory) = 0 then
  begin
    AppendFrameFeatures(AFeatures, APrompt, CMaximumInputFeatures);
  end
  else
  begin
    AppendFrameFeatures(AFeatures, APrompt, CMaximumInputFeatures div 2);
  end;
  for LFrame := High(AHistory) downto Max(0, Length(AHistory) - CMaximumHistoryFrames) do
  begin
    AppendFrameFeatures(AFeatures, AHistory[LFrame], CMaximumInputFeatures);
    if Length(AFeatures) >= CMaximumInputFeatures then
    begin
      Break;
    end;
  end;
end;

procedure ExtractBoundaries(const AData: RawByteString; const AMaximum: Integer;
  out ABoundaries: TBoundaries);
var
  LBoundary: Integer;
  LIndex: Integer;
  LLeftOffset: Integer;
  LLeftSize: Integer;
  LRightSize: Integer;
begin
  ABoundaries := nil;
  if (Length(AData) < 2) or (AMaximum <= 0) then
  begin
    Exit;
  end;
  SetLength(ABoundaries, Min(AMaximum, Length(AData) - 1));
  for LIndex := 0 to High(ABoundaries) do
  begin
    if Length(ABoundaries) = 1 then
    begin
      LBoundary := Length(AData) div 2;
    end
    else
    begin
      LBoundary := 1 + (Int64(Length(AData) - 2) * LIndex) div
        (Length(ABoundaries) - 1);
    end;
    LLeftSize := Min(CMaximumFeatureLength, LBoundary);
    LLeftOffset := LBoundary - LLeftSize + 1;
    LRightSize := Min(CMaximumFeatureLength, Length(AData) - LBoundary);
    ABoundaries[LIndex].Left := FeatureHash(AData, LLeftOffset, LLeftSize);
    ABoundaries[LIndex].Right := FeatureHash(AData, LBoundary + 1, LRightSize);
    ABoundaries[LIndex].NearLeft := FeatureHash(AData, LBoundary, 1);
    ABoundaries[LIndex].NearRight := FeatureHash(AData, LBoundary + 1, 1);
  end;
end;

function Clamp01(const AValue: Double): Double;
begin
  Result := Max(0.0, Min(1.0, AValue));
end;

function Confidence(const ASupport: Cardinal): Double;
begin
  Result := ASupport / (ASupport + 2.0);
end;

{ A cue shared by most records should not vote for every common output.
  Positive phi measures how much these two spans co-occur beyond their
  background rates. Convert before multiplying even for very large counts. }
function Association(const AJoint, AInput, AOutput, ATotal: Cardinal): Double;
var
  LExpected: Double;
  LScale: Double;
begin
  if (AJoint = 0) or (AInput = 0) or (AOutput = 0) or (AInput >= ATotal) or
    (AOutput >= ATotal) then
  begin
    Exit(0);
  end;
  LExpected := Double(AInput) * AOutput;
  LScale := Sqrt(LExpected * (ATotal - AInput) * (ATotal - AOutput));
  Result := Clamp01((Double(AJoint) * ATotal - LExpected) / LScale) *
    Sqrt(Confidence(AJoint));
end;

function SampledCount(const AAvailable, AMaximum: Integer): Integer;
begin
  Result := Max(0, Min(AAvailable, AMaximum));
end;

function SampledIndex(const AIndex, AAvailable, AMaximum: Integer): Integer;
var
  LCount: Integer;
begin
  LCount := SampledCount(AAvailable, AMaximum);
  if (LCount <= 1) or (AAvailable <= 1) then
  begin
    Exit(0);
  end;
  Result := (Int64(AAvailable - 1) * AIndex) div (LCount - 1);
end;

procedure PutU8(const AStream: TStream; const AValue: Byte);
begin
  AStream.WriteBuffer(AValue, SizeOf(AValue));
end;

procedure PutU32(const AStream: TStream; const AValue: Cardinal);
begin
  PutU8(AStream, Byte(AValue));
  PutU8(AStream, Byte(AValue shr 8));
  PutU8(AStream, Byte(AValue shr 16));
  PutU8(AStream, Byte(AValue shr 24));
end;

procedure PutU64(const AStream: TStream; const AValue: QWord);
begin
  PutU32(AStream, Cardinal(AValue));
  PutU32(AStream, Cardinal(AValue shr 32));
end;

function GetU8(const AStream: TStream): Byte;
begin
  AStream.ReadBuffer(Result, SizeOf(Result));
end;

function GetU32(const AStream: TStream): Cardinal;
var
  LBytes: array[0..3] of Byte;
begin
  AStream.ReadBuffer(LBytes, SizeOf(LBytes));
  Result := Cardinal(LBytes[0]) or (Cardinal(LBytes[1]) shl 8) or
    (Cardinal(LBytes[2]) shl 16) or (Cardinal(LBytes[3]) shl 24);
end;

function GetU64(const AStream: TStream): QWord;
var
  LHigh: Cardinal;
  LLow: Cardinal;
begin
  LLow := GetU32(AStream);
  LHigh := GetU32(AStream);
  Result := QWord(LLow) or (QWord(LHigh) shl 32);
end;

constructor TRankRelations.Create;
begin
  inherited Create;
end;

function TRankRelations.GetCapacity: Integer;
begin
  Result := Length(FTable);
end;

procedure TRankRelations.Grow;
var
  LEntry: TRankRelation;
  LIndex: Integer;
  LOld: TRankRelationsTable;
begin
  if Length(FTable) = 0 then
  begin
    SetLength(FTable, CInitialTableSize);
    Exit;
  end;
  if Length(FTable) >= CMaximumTableSize then
  begin
    Exit;
  end;
  LOld := FTable;
  SetLength(FTable, Min(CMaximumTableSize, Length(FTable) * 2));
  FillChar(FTable[0], Length(FTable) * SizeOf(FTable[0]), 0);
  FCount := 0;
  for LEntry in LOld do
  begin
    if LEntry.Used then
    begin
      LIndex := Find(LEntry.Kind, LEntry.Left, LEntry.Right, True);
      if LIndex < 0 then
      begin
        raise EStreamError.Create('Rank relation table could not grow');
      end;
      FTable[LIndex].Support := LEntry.Support;
    end;
  end;
end;

function TRankRelations.Find(const AKind: Byte; const ALeft, ARight: QWord;
  const ACreate: Boolean): Integer;
var
  LIndex: Integer;
  LProbe: Integer;
begin
  if Length(FTable) = 0 then
  begin
    if not ACreate then
    begin
      Exit(-1);
    end;
    Grow;
  end;
  if ACreate and (FCount * 10 >= Length(FTable) * 7) and
    (Length(FTable) < CMaximumTableSize) then
  begin
    Grow;
  end;
  LIndex := Integer(RelationHash(AKind, ALeft, ARight) and
    QWord(Length(FTable) - 1));
  for LProbe := 0 to Length(FTable) - 1 do
  begin
    if not FTable[LIndex].Used then
    begin
      if not ACreate or (FCount >= CMaximumRelations) then
      begin
        if ACreate and (FOmitted < CMaximumCount) then
        begin
          Inc(FOmitted);
        end;
        Exit(-1);
      end;
      FTable[LIndex].Used := True;
      FTable[LIndex].Kind := AKind;
      FTable[LIndex].Left := ALeft;
      FTable[LIndex].Right := ARight;
      FTable[LIndex].Support := 0;
      Inc(FCount);
      Exit(LIndex);
    end;
    if (FTable[LIndex].Kind = AKind) and
      (FTable[LIndex].Left = ALeft) and (FTable[LIndex].Right = ARight) then
    begin
      Exit(LIndex);
    end;
    LIndex := (LIndex + 1) and (Length(FTable) - 1);
  end;
  if ACreate and (FOmitted < CMaximumCount) then
  begin
    Inc(FOmitted);
  end;
  Result := -1;
end;

function TRankRelations.Support(const AKind: Byte; const ALeft,
  ARight: QWord): Cardinal;
var
  LIndex: Integer;
begin
  LIndex := Find(AKind, ALeft, ARight, False);
  if LIndex < 0 then
  begin
    Exit(0);
  end;
  Result := FTable[LIndex].Support;
end;

procedure TRankRelations.Increment(const AKind: Byte; const ALeft,
  ARight: QWord);
var
  LIndex: Integer;
begin
  LIndex := Find(AKind, ALeft, ARight, True);
  if (LIndex >= 0) and (FTable[LIndex].Support < CMaximumCount) then
  begin
    Inc(FTable[LIndex].Support);
  end;
end;

procedure TRankRelations.Observe(const APrompt: RawByteString;
  const AHistory: TMuseSpans; const AOutput: RawByteString; const AHasEnd: Boolean);
var
  LBoundaries: TBoundaries;
  LBoundary: TBoundary;
  LInput: TFeatures;
  LInputCount: Integer;
  LInputIndex: Integer;
  LInputPosition: Integer;
  LOutput: TFeatures;
  LOutputIndex: Integer;
  LPosition: Integer;
  LSample: Integer;
  LSampleCount: Integer;
  LSize: Integer;
  LTerminal: QWord;
begin
  if not AHasEnd and (AOutput = '') then
  begin
    Exit;
  end;
  ExtractInputFeatures(APrompt, AHistory, LInput);
  if FObservations < CMaximumCount then
  begin
    Inc(FObservations);
  end;
  for LInputIndex := 0 to High(LInput) do
  begin
    Increment(rkInputDocument, LInput[LInputIndex].Key, 0);
  end;
  if AOutput = '' then
  begin
    Increment(rkEmptyOutput, 1, 0);
    LInputCount := SampledCount(Length(LInput), CMaximumAssociatedInputs);
    for LInputIndex := 0 to LInputCount - 1 do
    begin
      LInputPosition := SampledIndex(LInputIndex, Length(LInput),
        CMaximumAssociatedInputs);
      Increment(rkInputEmpty, LInput[LInputPosition].Key, 0);
    end;
    Exit;
  end;
  ExtractFeatures(AOutput, CMaximumOutputFeatures, LOutput);
  ExtractBoundaries(AOutput, CMaximumOutputFeatures, LBoundaries);
  if Length(LOutput) = 0 then
  begin
    Exit;
  end;
  for LOutputIndex := 0 to High(LOutput) do
  begin
    Increment(rkOutputDocument, LOutput[LOutputIndex].Key, 0);
  end;
  LInputCount := SampledCount(Length(LInput), CMaximumAssociatedInputs);
  for LInputIndex := 0 to LInputCount - 1 do
  begin
    LInputPosition := SampledIndex(LInputIndex, Length(LInput),
      CMaximumAssociatedInputs);
    for LOutputIndex := 0 to Min(High(LOutput), CMaximumAssociatedOutputs - 1) do
    begin
      Increment(rkInputOutput, LInput[LInputPosition].Key,
        LOutput[LOutputIndex].Key);
    end;
  end;
  for LBoundary in LBoundaries do
  begin
    Increment(rkOutputAdjacent, LBoundary.Left, LBoundary.Right);
    if (LBoundary.Left <> LBoundary.NearLeft) or
      (LBoundary.Right <> LBoundary.NearRight) then
    begin
      Increment(rkOutputAdjacent, LBoundary.NearLeft, LBoundary.NearRight);
    end;
  end;
  if not AHasEnd then
  begin
    Exit;
  end;
  LTerminal := FeatureHash(AOutput, Max(1, Length(AOutput) - 3),
    Min(CMaximumFeatureLength, Length(AOutput)));
  Increment(rkOutputEnd, LTerminal, 0);
  for LInputIndex := 0 to LInputCount - 1 do
  begin
    LInputPosition := SampledIndex(LInputIndex, Length(LInput),
      CMaximumAssociatedInputs);
    Increment(rkInputEnd, LInput[LInputPosition].Key, LTerminal);
  end;
  Increment(rkWholeOutput, WholeHash(AOutput), 0);
  { Compare the same suffix at ends and interiors. Sample a bounded number
    of cuts per frame so large records cannot overwhelm the end counts. }
  for LSize := 1 to Min(CMaximumFeatureLength, Length(AOutput)) do
  begin
    Increment(rkEnding, FeatureHash(AOutput, Length(AOutput) - LSize + 1, LSize), 0);
    LSampleCount := Min(CInnerSamples, Length(AOutput) - LSize);
    for LSample := 0 to LSampleCount - 1 do
    begin
      LPosition := 1 + SampledIndex(LSample, Length(AOutput) - LSize, CInnerSamples);
      Increment(rkInterior, FeatureHash(AOutput, LPosition, LSize), 0);
    end;
  end;
end;

function TRankRelations.Evidence(const APrompt: RawByteString;
  const AHistory: TMuseSpans; const AOutput: RawByteString;
  const ATerminal: Boolean): TRankEvidence;
var
  LAdjacency: Double;
  LAssociation: Double;
  LBest: Double;
  LBoundaries: TBoundaries;
  LBoundary: TBoundary;
  LCoherent: Integer;
  LCovered: Double;
  LDocument: Cardinal;
  LEndAssociation: Double;
  LEndGlobal: Double;
  LEndCount: Cardinal;
  LInterior: Double;
  LSize: Integer;
  LGrounded: Integer;
  LInput: TFeatures;
  LInputBest: array[0..CMaximumAssociatedInputs - 1] of Double;
  LInputCount: Integer;
  LInputDocs: array[0..CMaximumAssociatedInputs - 1] of Cardinal;
  LInputIndex: Integer;
  LInformative: Integer;
  LInputPosition: Integer;
  LLink: Double;
  LOutput: TFeatures;
  LOutputIndex: Integer;
  LSpecificity: Double;
  LSupport: Cardinal;
  LTerminal: QWord;
  LWholeSupport: Cardinal;
begin
  Result := Default(TRankEvidence);
  if FObservations = 0 then
  begin
    Exit;
  end;
  ExtractInputFeatures(APrompt, AHistory, LInput);
  if AOutput = '' then
  begin
    if not ATerminal then
    begin
      Exit;
    end;
    LEndAssociation := 0;
    LInputCount := SampledCount(Length(LInput), CMaximumAssociatedInputs);
    for LInputIndex := 0 to LInputCount - 1 do
    begin
      LInputPosition := SampledIndex(LInputIndex, Length(LInput),
        CMaximumAssociatedInputs);
      LDocument := Support(rkInputDocument, LInput[LInputPosition].Key, 0);
      LSpecificity := Sqrt(Max(0.0, 1.0 - LDocument /
        Max(1.0, Double(FObservations))));
      LEndAssociation := Max(LEndAssociation,
        Confidence(Support(rkInputEmpty, LInput[LInputPosition].Key, 0)) *
        LSpecificity * LInput[LInputPosition].Size / CMaximumFeatureLength);
    end;
    LEndGlobal := Confidence(Support(rkEmptyOutput, 1, 0));
    Result.SeenOutput := LEndGlobal > 0;
    Result.CoverageKnown := Result.SeenOutput or (FOmitted = 0);
    Result.Relevance := Clamp01(LEndAssociation);
    Result.Completeness := Clamp01(0.35 * LEndGlobal +
      0.65 * LEndAssociation);
    Result.Grounding := Result.Completeness;
    Result.Coherence := Result.Completeness;
    Exit;
  end;
  ExtractFeatures(AOutput, CMaximumOutputFeatures, LOutput);
  ExtractBoundaries(AOutput, CMaximumOutputFeatures, LBoundaries);
  if Length(LOutput) = 0 then
  begin
    Exit;
  end;

  LAssociation := 0;
  LGrounded := 0;
  LInputCount := SampledCount(Length(LInput), CMaximumAssociatedInputs);
  LInformative := 0;
  for LInputIndex := 0 to LInputCount - 1 do
  begin
    LInputPosition := SampledIndex(LInputIndex, Length(LInput), CMaximumAssociatedInputs);
    LInputDocs[LInputIndex] := Support(rkInputDocument, LInput[LInputPosition].Key, 0);
    LInputBest[LInputIndex] := 0;
    if (LInputDocs[LInputIndex] > 0) and (LInputDocs[LInputIndex] < FObservations) then
    begin
      Inc(LInformative);
    end;
  end;
  for LOutputIndex := 0 to High(LOutput) do
  begin
    LDocument := Support(rkOutputDocument, LOutput[LOutputIndex].Key, 0);
    if LDocument > 0 then
    begin
      Inc(LGrounded);
    end;
    LBest := 0;
    for LInputIndex := 0 to LInputCount - 1 do
    begin
      LInputPosition := SampledIndex(LInputIndex, Length(LInput),
        CMaximumAssociatedInputs);
      LSupport := Support(rkInputOutput, LInput[LInputPosition].Key,
        LOutput[LOutputIndex].Key);
      LLink := Association(LSupport, LInputDocs[LInputIndex], LDocument, FObservations);
      LInputBest[LInputIndex] := Max(LInputBest[LInputIndex], LLink);
      LBest := Max(LBest, LLink);
    end;
    LAssociation := LAssociation + LBest;
  end;
  { Check both directions. A fragment can have good support for every byte
    that it contains and still leave most of the question unexplained. }
  LCovered := 0;
  for LInputIndex := 0 to LInputCount - 1 do
  begin
    LCovered := LCovered + LInputBest[LInputIndex];
  end;
  Result.Relevance := Clamp01(0.5 * (LAssociation / Length(LOutput) +
    LCovered / Max(1, LInformative)));
  Result.Grounding := Clamp01(LGrounded / Double(Length(LOutput)));

  LAdjacency := 0;
  LCoherent := 0;
  for LBoundary in LBoundaries do
  begin
    LSupport := Support(rkOutputAdjacent, LBoundary.Left, LBoundary.Right);
    if LSupport = 0 then
    begin
      LSupport := Support(rkOutputAdjacent, LBoundary.NearLeft, LBoundary.NearRight);
    end;
    if LSupport > 0 then
    begin
      Inc(LCoherent);
      LAdjacency := LAdjacency + Confidence(LSupport);
    end;
  end;
  if Length(LBoundaries) = 0 then
  begin
    Result.Coherence := Result.Grounding;
  end
  else
  begin
    Result.Coherence := Clamp01((LCoherent / Double(Length(LBoundaries)) +
      LAdjacency / Length(LBoundaries)) * 0.5);
    { New combinations have no recorded join yet. Grounded components retain a
      cautious floor so novelty can survive ranking without equating a new join
      with an observed transition. }
    Result.Coherence := Max(Result.Coherence, 0.5 * Result.Grounding);
  end;

  if ATerminal then
  begin
    LTerminal := FeatureHash(AOutput, Max(1, Length(AOutput) - 3),
      Min(CMaximumFeatureLength, Length(AOutput)));
    LEndGlobal := Confidence(Support(rkOutputEnd, LTerminal, 0));
    LEndAssociation := 0;
    for LInputIndex := 0 to LInputCount - 1 do
    begin
      LInputPosition := SampledIndex(LInputIndex, Length(LInput),
        CMaximumAssociatedInputs);
      LDocument := Support(rkInputDocument, LInput[LInputPosition].Key, 0);
      LSpecificity := Sqrt(Max(0.0, 1.0 - LDocument /
        Max(1.0, Double(FObservations))));
      LEndAssociation := Max(LEndAssociation,
        Confidence(Support(rkInputEnd, LInput[LInputPosition].Key, LTerminal)) *
        LSpecificity * LInput[LInputPosition].Size / CMaximumFeatureLength);
    end;
    Result.Completeness := Clamp01(0.35 * LEndGlobal +
      0.65 * LEndAssociation);
    { Back off to shorter suffixes when the complete ending is novel.
      A frequent interior sequence provides little evidence for stopping. }
    for LSize := 1 to Min(CMaximumFeatureLength, Length(AOutput)) do
    begin
      LTerminal := FeatureHash(AOutput, Length(AOutput) - LSize + 1, LSize);
      LEndCount := Support(rkEnding, LTerminal, 0);
      LInterior := Support(rkInterior, LTerminal, 0) / CInnerSamples;
      Result.Completeness := Max(Result.Completeness,
        LEndCount / (LEndCount + LInterior + 2.0));
    end;
    LWholeSupport := Support(rkWholeOutput, WholeHash(AOutput), 0);
    Result.SeenOutput := LWholeSupport > 0;
    Result.CoverageKnown := Result.SeenOutput or (FOmitted = 0);
    { A missing key in a saturated table cannot establish novelty. An
      unfinished branch cannot claim credit for a novel completion either. }
    if Result.CoverageKnown and not Result.SeenOutput then
    begin
      Result.Novelty := Clamp01(Result.Grounding * Result.Coherence *
        Result.Relevance * Result.Completeness);
    end;
  end;
end;

function TRankRelations.Clone: TRankRelations;
begin
  Result := TRankRelations.Create;
  Result.FTable := Copy(FTable);
  Result.FCount := FCount;
  Result.FObservations := FObservations;
  Result.FOmitted := FOmitted;
end;

procedure TRankRelations.SaveToStream(const AStream: TStream);
var
  LIndex: Integer;
begin
  if AStream = nil then
  begin
    raise EStreamError.Create('Rank relation output stream is nil');
  end;
  AStream.WriteBuffer(CFormatMagic, SizeOf(CFormatMagic));
  PutU32(AStream, CFormatVersion);
  PutU32(AStream, FObservations);
  PutU32(AStream, FOmitted);
  PutU32(AStream, Cardinal(FCount));
  for LIndex := 0 to High(FTable) do
  begin
    if FTable[LIndex].Used then
    begin
      PutU8(AStream, FTable[LIndex].Kind);
      PutU64(AStream, FTable[LIndex].Left);
      PutU64(AStream, FTable[LIndex].Right);
      PutU32(AStream, FTable[LIndex].Support);
    end;
  end;
end;

procedure TRankRelations.LoadFromStream(const AStream: TStream);
var
  LCount: Cardinal;
  LIndex: Cardinal;
  LKind: Byte;
  LLeft: QWord;
  LMagic: array[0..7] of AnsiChar;
  LObservations: Cardinal;
  LOmitted: Cardinal;
  LPosition: Integer;
  LRight: QWord;
  LSupport: Cardinal;
  LTemporary: TRankRelations;
begin
  if AStream = nil then
  begin
    raise EStreamError.Create('Rank relation input stream is nil');
  end;
  LTemporary := TRankRelations.Create;
  try
    AStream.ReadBuffer(LMagic, SizeOf(LMagic));
    if not CompareMem(@LMagic[0], @CFormatMagic[0], SizeOf(LMagic)) then
    begin
      raise EStreamError.Create('Rank relation stream has an invalid signature');
    end;
    if GetU32(AStream) <> CFormatVersion then
    begin
      raise EStreamError.Create('Rank relation stream version is unsupported');
    end;
    LObservations := GetU32(AStream);
    LOmitted := GetU32(AStream);
    LCount := GetU32(AStream);
    if (LCount > CMaximumRelations) or
      ((AStream.Size - AStream.Position) < Int64(LCount) * 21) then
    begin
      raise EStreamError.Create('Rank relation stream count is invalid');
    end;
    LTemporary.FObservations := LObservations;
    LTemporary.FOmitted := LOmitted;
    LIndex := 0;
    while LIndex < LCount do
    begin
      LKind := GetU8(AStream);
      LLeft := GetU64(AStream);
      LRight := GetU64(AStream);
      LSupport := GetU32(AStream);
      if (LKind < rkInputDocument) or (LKind > rkInterior) or
        (LLeft = 0) or (LSupport = 0) then
      begin
        raise EStreamError.Create('Rank relation stream entry is invalid');
      end;
      LPosition := LTemporary.Find(LKind, LLeft, LRight, True);
      if (LPosition < 0) or (LTemporary.FTable[LPosition].Support <> 0) then
      begin
        raise EStreamError.Create('Rank relation stream entry is duplicated');
      end;
      LTemporary.FTable[LPosition].Support := LSupport;
      Inc(LIndex);
    end;
    FTable := LTemporary.FTable;
    FCount := LTemporary.FCount;
    FObservations := LTemporary.FObservations;
    FOmitted := LTemporary.FOmitted;
    LTemporary.FTable := nil;
  finally
    LTemporary.Free;
  end;
end;

end.
  LBoundaries: TBoundaries;
  LBoundary: TBoundary;
