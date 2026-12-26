(*
Copyright (c) 2026 mr-highball
SPDX-License-Identifier: LicenseRef-Muse-NC-1.0
Muse - noncommercial research and use with attribution.
Commercial use requires written permission. See LICENSE and NOTICE.md.
*)
unit muse.rank;

{$mode delphi}
{$H+}

interface

uses
  muse.model,
  muse.rank.relations;

const
  MaximumRankReward = 4.0;

type
  { A cheap branch snapshot. The output owns the bytes, and counters describe
    the witnessed island and cloud edges, independently of local ID values. }
  TRankPath = record
    Output: RawByteString;
    Edges: Integer;
    Joins: Integer;
    Conditioned: Integer;
    CloudLinks: Integer;
    Support: Double;
    LastTarget: Cardinal;
    LastCloud: Cardinal;
  end;
  TRankPaths = array of TRankPath;

  TRankFeature = (rfRelevance, rfCoherence, rfCompleteness, rfGrounding,
    rfNovelty, rfContinuity, rfConditioned, rfCloudLinks, rfSupport,
    rfInputOverlap, rfOutputReuse);
  TRankFeatures = array[TRankFeature] of Double;
  TRankEnvelope = record
    Floor: TRankFeatures;
    Ceiling: TRankFeatures;
    Ready: Boolean;
  end;

  TRankScore = record
    Evidence: TRankEvidence;
    Features: TRankFeatures;
    Contributions: TRankFeatures;
    Reward: Double;
  end;

  IGraphRanker = interface(IInterface)
    ['{64F49293-24A2-45FD-A513-C016A643AB6A}']
    function ModelId: String;
    function Revision: String;
    function Evaluate(const APrompt: RawByteString; const AHistory: TMuseSpans;
      const APath: TRankPath; const ATerminal: Boolean): TRankScore;
  end;

  { Only the explicit learner can change evidence and comparative weights.
    Freeze publishes a separate immutable snapshot, safe for concurrent reads. }
  TRankLearner = class
  private
    FModelId: String;
    FRevision: String;
    FRelations: TRankRelations;
    FWeights: TRankFeatures;
    FPrefixWeights: TRankFeatures;
    FEnvelope: TRankEnvelope;
    FHistograms: array[TRankFeature, 0..31] of Cardinal;
    FExamples: Cardinal;
    FComparisons: Int64;
    FPrefixComparisons: Int64;
    procedure RecordQuality(const AScore: TRankScore);
    function GetRelationCount: Integer;
    function GetOmitted: Cardinal;
    procedure Update(const APrompt: RawByteString; const AHistory: TMuseSpans;
      const APreferred, ARejected: TRankPath; const ATerminal: Boolean;
      const AConfidence: Double);
  public
    constructor Create(const AModelId, ARevision: String);
    destructor Destroy; override;
    procedure Observe(const APrompt: RawByteString; const AHistory: TMuseSpans;
      const AOutput: RawByteString);
    procedure Prefer(const APrompt: RawByteString; const AHistory: TMuseSpans;
      const APreferred, ARejected: TRankPath; const AConfidence: Double = 1.0);
    function Freeze: IGraphRanker;
    procedure SaveToFile(const APath: String);
    property Comparisons: Int64 read FComparisons;
    property PrefixComparisons: Int64 read FPrefixComparisons;
    property RelationCount: Integer read GetRelationCount;
    property Omitted: Cardinal read GetOmitted;
  end;

function BytePath(const AOutput: RawByteString): TRankPath;
procedure AddRankEdge(var APath: TRankPath; const ASource, ATarget, APriorCloud,
  ACloud: Cardinal; const AConditioned: Boolean; const AStrength: Double);
function LoadGraphRanker(const APath, AModelId, ARevision: String): IGraphRanker;

implementation

uses
  {$IFDEF MSWINDOWS}
  Windows,
  {$ELSE}
  BaseUnix,
  {$ENDIF}
  Classes,
  Math,
  SysUtils,
  muse.rank.overlap,
  argo.hash;

const
  CRankMagic: RawByteString = 'MUSERNK1';
  CChecksumSize = 64;
  CMaxStreamBytes = 64 * 1024 * 1024;
  CIdentityLimit = 4096;
  CWeightLimit = 8.0;

type
  TGraphRanker = class(TInterfacedObject, IGraphRanker)
  private
    FModelId: String;
    FRevision: String;
    FRelations: TRankRelations;
    FWeights: TRankFeatures;
    FPrefixWeights: TRankFeatures;
    FEnvelope: TRankEnvelope;
  public
    destructor Destroy; override;
    function ModelId: String;
    function Revision: String;
    function Evaluate(const APrompt: RawByteString; const AHistory: TMuseSpans;
      const APath: TRankPath; const ATerminal: Boolean): TRankScore;
  end;

function BytePath(const AOutput: RawByteString): TRankPath;
begin
  Result := Default(TRankPath);
  Result.Output := AOutput;
end;

procedure AddRankEdge(var APath: TRankPath; const ASource, ATarget, APriorCloud,
  ACloud: Cardinal; const AConditioned: Boolean; const AStrength: Double);
begin
  if (APath.Edges > 0) and (ASource <> 0) and (APath.LastTarget = ASource) then
  begin
    Inc(APath.Joins);
  end;
  if AConditioned then
  begin
    Inc(APath.Conditioned);
  end;
  if (ACloud <> 0) and (APriorCloud <> 0) and
    ((APath.Edges = 0) or (APriorCloud = APath.LastCloud)) then
  begin
    Inc(APath.CloudLinks);
  end;
  Inc(APath.Edges);
  APath.Support := APath.Support + EnsureRange(AStrength, 0.0, 1.0);
  APath.LastTarget := ATarget;
  APath.LastCloud := ACloud;
end;

function Measure(const ARelations: TRankRelations; const APrompt: RawByteString;
  const AHistory: TMuseSpans; const APath: TRankPath;
  const ATerminal: Boolean): TRankScore;
var
  LOverlap: TRankOverlap;
begin
  Result := Default(TRankScore);
  Result.Evidence := ARelations.Evidence(APrompt, AHistory, APath.Output, ATerminal);
  { Center observed dimensions. Missing topology and a live ending are neutral.
    Novelty can add evidence only through a supported, coherent relationship. }
  Result.Features[rfRelevance] := Result.Evidence.Relevance - 0.5;
  Result.Features[rfCoherence] := Result.Evidence.Coherence - 0.5;
  Result.Features[rfGrounding] := Result.Evidence.Grounding - 0.5;
  if ATerminal then
  begin
    Result.Features[rfCompleteness] := Result.Evidence.Completeness - 0.5;
  end;
  Result.Features[rfNovelty] := Result.Evidence.Novelty;
  LOverlap := MeasureOverlap(APrompt, AHistory, APath.Output);
  Result.Features[rfInputOverlap] := LOverlap.Shared;
  Result.Features[rfOutputReuse] := LOverlap.Reuse;
  if APath.Edges > 0 then
  begin
    if APath.Edges > 1 then
    begin
      Result.Features[rfContinuity] := APath.Joins / (APath.Edges - 1) - 0.5;
    end;
    Result.Features[rfConditioned] := APath.Conditioned / APath.Edges;
    Result.Features[rfCloudLinks] := APath.CloudLinks / APath.Edges;
    Result.Features[rfSupport] := APath.Support / APath.Edges - 0.5;
  end;
end;

{ Distinguish input evidence from output quality. Among already plausible
  candidates, a more common ending should not keep accumulating credit at
  the expense of a specific input relationship. Learn a supported range
  from the positive frames before adding each frame to the relation graph. }
procedure ApplyEnvelope(const AEnvelope: TRankEnvelope; var AFeatures: TRankFeatures);
var
  LFeature: TRankFeature;
  LReuse: Double;
begin
  if not AEnvelope.Ready then
  begin
    Exit;
  end;
  for LFeature := rfCoherence to rfGrounding do
  begin
    AFeatures[LFeature] := Min(0.0, AFeatures[LFeature] + 0.5 -
      AEnvelope.Floor[LFeature]);
  end;
  LReuse := AFeatures[rfOutputReuse];
  AFeatures[rfOutputReuse] := LReuse - EnsureRange(LReuse,
    AEnvelope.Floor[rfOutputReuse], AEnvelope.Ceiling[rfOutputReuse]);
end;

function Dot(const AWeights, AFeatures: TRankFeatures): Double;
var
  LFeature: TRankFeature;
begin
  Result := 0;
  for LFeature := Low(TRankFeature) to High(TRankFeature) do
  begin
    Result := Result + AWeights[LFeature] * AFeatures[LFeature];
  end;
end;

destructor TGraphRanker.Destroy;
begin
  FRelations.Free;
  inherited Destroy;
end;

function TGraphRanker.ModelId: String;
begin
  Result := FModelId;
end;

function TGraphRanker.Revision: String;
begin
  Result := FRevision;
end;

function TGraphRanker.Evaluate(const APrompt: RawByteString;
  const AHistory: TMuseSpans; const APath: TRankPath;
  const ATerminal: Boolean): TRankScore;
var
  LFeature: TRankFeature;
  LValue: Double;
  LWeights: TRankFeatures;
begin
  Result := Measure(FRelations, APrompt, AHistory, APath, ATerminal);
  if ATerminal then
  begin
    LWeights := FWeights;
    ApplyEnvelope(FEnvelope, Result.Features);
  end
  else
  begin
    LWeights := FPrefixWeights;
  end;
  LValue := 0;
  for LFeature := Low(TRankFeature) to High(TRankFeature) do
  begin
    Result.Contributions[LFeature] := LWeights[LFeature] * Result.Features[LFeature];
    LValue := LValue + Result.Contributions[LFeature];
  end;
  { Smoothly bounded in log units. No pressure from an untrained dimension. }
  Result.Reward := MaximumRankReward * Tanh(LValue / MaximumRankReward);
end;

procedure CheckIdentity(const AValue: String);
begin
  if (AValue = '') or (Length(AValue) > CIdentityLimit) then
  begin
    raise EArgumentException.Create('Expected a bounded graph rank identity');
  end;
end;

constructor TRankLearner.Create(const AModelId, ARevision: String);
begin
  inherited Create;
  CheckIdentity(AModelId);
  CheckIdentity(ARevision);
  FModelId := AModelId;
  FRevision := ARevision;
  FRelations := TRankRelations.Create;
end;

destructor TRankLearner.Destroy;
begin
  FRelations.Free;
  inherited Destroy;
end;

function TRankLearner.GetRelationCount: Integer;
begin
  Result := FRelations.Count;
end;

function TRankLearner.GetOmitted: Cardinal;
begin
  Result := FRelations.Omitted;
end;

procedure TRankLearner.RecordQuality(const AScore: TRankScore);
const
  CQuality = [rfCoherence, rfCompleteness, rfGrounding, rfOutputReuse];
var
  LBucket: Integer;
  LFeature: TRankFeature;
  LSeen: Cardinal;
  LTail: Cardinal;
  LValue: Double;
begin
  if FExamples = High(Cardinal) then
  begin
    Exit;
  end;
  Inc(FExamples);
  for LFeature in CQuality do
  begin
    LValue := AScore.Features[LFeature];
    if LFeature <> rfOutputReuse then
    begin
      LValue := LValue + 0.5;
    end;
    LBucket := EnsureRange(Trunc(LValue * 32), 0, 31);
    Inc(FHistograms[LFeature, LBucket]);
  end;
  if (FExamples < 32) or ((FExamples mod 8) <> 0) then
  begin
    Exit;
  end;
  LTail := FExamples div 10;
  for LFeature in CQuality do
  begin
    LSeen := 0;
    for LBucket := 0 to 31 do
    begin
      Inc(LSeen, FHistograms[LFeature, LBucket]);
      if LSeen > LTail then
      begin
        FEnvelope.Floor[LFeature] := LBucket / 32;
        Break;
      end;
    end;
    LSeen := 0;
    for LBucket := 31 downto 0 do
    begin
      Inc(LSeen, FHistograms[LFeature, LBucket]);
      if LSeen > LTail then
      begin
        FEnvelope.Ceiling[LFeature] := (LBucket + 1) / 32;
        Break;
      end;
    end;
  end;
  FEnvelope.Ready := True;
end;

procedure TRankLearner.Observe(const APrompt: RawByteString;
  const AHistory: TMuseSpans; const AOutput: RawByteString);
begin
  if FRelations.Count > 0 then
  begin
    RecordQuality(Measure(FRelations, APrompt, AHistory, BytePath(AOutput), True));
  end;
  FRelations.Observe(APrompt, AHistory, AOutput);
end;

procedure TRankLearner.Update(const APrompt: RawByteString;
  const AHistory: TMuseSpans; const APreferred, ARejected: TRankPath;
  const ATerminal: Boolean; const AConfidence: Double);
var
  LGood: TRankScore;
  LOther: TRankScore;
  LDelta: TRankFeatures;
  LWeights: TRankFeatures;
  LFeature: TRankFeature;
  LNorm: Double;
  LMinimum: Double;
  LStep: Double;
begin
  LGood := Measure(FRelations, APrompt, AHistory, APreferred, ATerminal);
  LOther := Measure(FRelations, APrompt, AHistory, ARejected, ATerminal);
  if ATerminal then
  begin
    ApplyEnvelope(FEnvelope, LGood.Features);
    ApplyEnvelope(FEnvelope, LOther.Features);
  end;
  LNorm := 0;
  for LFeature := Low(TRankFeature) to High(TRankFeature) do
  begin
    { Never learn to detect whether an example came from a byte reference
      or an actual graph. Structural contrasts require two witnessed graphs. }
    if (LFeature in [rfContinuity..rfSupport]) and
      ((APreferred.Edges = 0) or (ARejected.Edges = 0)) then
    begin
      LDelta[LFeature] := 0;
    end
    else
    begin
      LDelta[LFeature] := LGood.Features[LFeature] - LOther.Features[LFeature];
    end;
    LNorm := LNorm + Sqr(LDelta[LFeature]);
  end;
  if LNorm <= 1e-16 then
  begin
    Exit;
  end;
  if ATerminal then
  begin
    LWeights := FWeights;
  end
  else
  begin
    LWeights := FPrefixWeights;
  end;
  { Pairwise logistic loss. The label is a preference for the finished graph.
    Live prefixes receive credit only after their continuations have diverged. }
  LStep := 0.75 * AConfidence /
    ((1 + Exp(Dot(LWeights, LDelta))) * Max(1.0, Sqrt(LNorm)));
  for LFeature := Low(TRankFeature) to High(TRankFeature) do
  begin
    if LDelta[LFeature] <> 0 then
    begin
      LMinimum := 0;
      if LFeature >= rfContinuity then
      begin
        LMinimum := -CWeightLimit;
      end;
      LWeights[LFeature] := EnsureRange((1 - 0.0005 * AConfidence) * LWeights[LFeature] +
        LStep * LDelta[LFeature], LMinimum, CWeightLimit);
    end;
  end;
  if ATerminal then
  begin
    FWeights := LWeights;
    Inc(FComparisons);
  end
  else
  begin
    FPrefixWeights := LWeights;
    Inc(FPrefixComparisons);
  end;
end;

procedure TRankLearner.Prefer(const APrompt: RawByteString;
  const AHistory: TMuseSpans; const APreferred, ARejected: TRankPath;
  const AConfidence: Double);
var
  LShared: Integer;
  LLimit: Integer;
  LMiddle: Integer;
begin
  if IsNan(AConfidence) or (AConfidence < 0) or (AConfidence > 1) then
  begin
    raise EArgumentException.Create('Graph preference confidence must be in [0, 1]');
  end;
  if (FRelations.Count = 0) or (AConfidence = 0) then
  begin
    Exit;
  end;
  Update(APrompt, AHistory, APreferred, ARejected, True, AConfidence);
  LLimit := Min(Length(APreferred.Output), Length(ARejected.Output)) - 1;
  LShared := 0;
  while (LShared < LLimit) and
    (APreferred.Output[LShared + 1] = ARejected.Output[LShared + 1]) do
  begin
    Inc(LShared);
  end;
  if LShared < LLimit then
  begin
    Update(APrompt, AHistory, BytePath(Copy(APreferred.Output, 1, LShared + 1)),
      BytePath(Copy(ARejected.Output, 1, LShared + 1)), False, AConfidence);
    LMiddle := LShared + (LLimit - LShared + 1) div 2;
    if LMiddle > LShared + 1 then
    begin
      Update(APrompt, AHistory, BytePath(Copy(APreferred.Output, 1, LMiddle)),
        BytePath(Copy(ARejected.Output, 1, LMiddle)), False, AConfidence);
    end;
  end;
end;

function TRankLearner.Freeze: IGraphRanker;
var
  LSnapshot: TGraphRanker;
begin
  LSnapshot := TGraphRanker.Create;
  Result := LSnapshot;
  LSnapshot.FModelId := FModelId;
  LSnapshot.FRevision := FRevision;
  LSnapshot.FRelations := FRelations.Clone;
  LSnapshot.FWeights := FWeights;
  LSnapshot.FPrefixWeights := FPrefixWeights;
  LSnapshot.FEnvelope := FEnvelope;
end;

procedure PutName(const AStream: TStream; const AValue: String);
begin
  AStream.WriteDWord(NtoLE(Cardinal(Length(AValue))));
  AStream.WriteBuffer(AValue[1], Length(AValue));
end;

function GetName(const AStream: TStream): String;
var
  LLength: Cardinal;
begin
  LLength := LEtoN(AStream.ReadDWord);
  if (LLength = 0) or (LLength > CIdentityLimit) then
  begin
    raise EReadError.Create('Invalid graph rank identity');
  end;
  SetLength(Result, LLength);
  AStream.ReadBuffer(Result[1], LLength);
end;

procedure PutWeights(const AStream: TStream; const AWeights: TRankFeatures);
var
  LBits: QWord;
  LFeature: TRankFeature;
begin
  for LFeature := Low(TRankFeature) to High(TRankFeature) do
  begin
    Move(AWeights[LFeature], LBits, SizeOf(LBits));
    LBits := NtoLE(LBits);
    AStream.WriteBuffer(LBits, SizeOf(LBits));
  end;
end;

procedure GetWeights(const AStream: TStream; out AWeights: TRankFeatures);
var
  LBits: QWord;
  LFeature: TRankFeature;
begin
  for LFeature := Low(TRankFeature) to High(TRankFeature) do
  begin
    AStream.ReadBuffer(LBits, SizeOf(LBits));
    LBits := LEtoN(LBits);
    { Inspect magnitude before using an untrusted binary64 value. }
    if ((LBits and QWord($7FFFFFFFFFFFFFFF)) > QWord($4020000000000000)) or
      ((LFeature < rfContinuity) and ((LBits shr 63) <> 0)) then
    begin
      raise EReadError.Create('Invalid graph rank weight');
    end;
    Move(LBits, AWeights[LFeature], SizeOf(LBits));
  end;
end;

procedure TRankLearner.SaveToFile(const APath: String);
var
  LBody: TMemoryStream;
  LData: TBytes;
  LHash: String;
  LTemp: String;
  LStream: TFileStream;
  LId: TGuid;
begin
  if (APath = '') or FileExists(APath) or DirectoryExists(APath) then
  begin
    raise EWriteError.Create('Graph ranker requires a new path');
  end;
  if (FComparisons = 0) or (FRelations.Count = 0) then
  begin
    raise EWriteError.Create('No informative graph comparisons to publish');
  end;
  LBody := TMemoryStream.Create;
  try
    LBody.WriteBuffer(CRankMagic[1], Length(CRankMagic));
    PutName(LBody, FModelId);
    PutName(LBody, FRevision);
    PutWeights(LBody, FWeights);
    PutWeights(LBody, FPrefixWeights);
    LBody.WriteByte(Ord(FEnvelope.Ready));
    PutWeights(LBody, FEnvelope.Floor);
    PutWeights(LBody, FEnvelope.Ceiling);
    FRelations.SaveToStream(LBody);
    SetLength(LData, LBody.Size);
    Move(LBody.Memory^, LData[0], Length(LData));
  finally
    LBody.Free;
  end;
  LHash := ArgoSha256(LData);
  if CreateGUID(LId) <> 0 then
  begin
    raise EWriteError.Create('Cannot allocate graph rank staging path');
  end;
  LTemp := APath + '.' + GUIDToString(LId) + '.part';
  LStream := TFileStream.Create(LTemp, fmCreate or fmShareExclusive);
  try
    try
      LStream.WriteBuffer(LHash[1], CChecksumSize);
      LStream.WriteBuffer(LData[0], Length(LData));
    finally
      LStream.Free;
    end;
    {$IFDEF MSWINDOWS}
    if not MoveFileExW(PWideChar(UnicodeString(LTemp)),
      PWideChar(UnicodeString(APath)), MOVEFILE_WRITE_THROUGH) then
    {$ELSE}
    if fpLink(PAnsiChar(LTemp), PAnsiChar(APath)) <> 0 then
    {$ENDIF}
    begin
      raise EWriteError.Create('Cannot publish graph ranker');
    end;
  finally
    if FileExists(LTemp) then
    begin
      DeleteFile(LTemp);
    end;
  end;
end;

function LoadGraphRanker(const APath, AModelId, ARevision: String): IGraphRanker;
var
  LFeature: TRankFeature;
  LReady: Byte;
  LSnapshot: TGraphRanker;
  LStream: TFileStream;
  LBody: TBytesStream;
  LData: TBytes;
  LHash: String;
  LMagic: RawByteString;
begin
  LStream := TFileStream.Create(APath, fmOpenRead or fmShareDenyWrite);
  try
    if (LStream.Size <= CChecksumSize) or (LStream.Size > CMaxStreamBytes) then
    begin
      raise EReadError.Create('Invalid graph rank file size');
    end;
    SetLength(LHash, CChecksumSize);
    LStream.ReadBuffer(LHash[1], CChecksumSize);
    SetLength(LData, LStream.Size - CChecksumSize);
    LStream.ReadBuffer(LData[0], Length(LData));
  finally
    LStream.Free;
  end;
  if LHash <> ArgoSha256(LData) then
  begin
    raise EReadError.Create('Invalid graph rank checksum');
  end;
  LBody := TBytesStream.Create(LData);
  try
    SetLength(LMagic, Length(CRankMagic));
    LBody.ReadBuffer(LMagic[1], Length(LMagic));
    if LMagic <> CRankMagic then
    begin
      raise EReadError.Create('Unsupported graph rank format');
    end;
    if (GetName(LBody) <> AModelId) or (GetName(LBody) <> ARevision) then
    begin
      raise EReadError.Create('Incompatible graph rank revision');
    end;
    LSnapshot := TGraphRanker.Create;
    Result := LSnapshot;
    LSnapshot.FModelId := AModelId;
    LSnapshot.FRevision := ARevision;
    GetWeights(LBody, LSnapshot.FWeights);
    GetWeights(LBody, LSnapshot.FPrefixWeights);
    LReady := LBody.ReadByte;
    if LReady > 1 then
    begin
      raise EReadError.Create('Invalid rank calibration flag');
    end;
    LSnapshot.FEnvelope.Ready := LReady = 1;
    GetWeights(LBody, LSnapshot.FEnvelope.Floor);
    GetWeights(LBody, LSnapshot.FEnvelope.Ceiling);
    for LFeature := Low(TRankFeature) to High(TRankFeature) do
    begin
      if (LSnapshot.FEnvelope.Floor[LFeature] < 0) or
        (LSnapshot.FEnvelope.Ceiling[LFeature] > 1) or
        (LSnapshot.FEnvelope.Floor[LFeature] > LSnapshot.FEnvelope.Ceiling[LFeature]) then
      begin
        raise EReadError.Create('Invalid graph rank calibration range');
      end;
    end;
    LSnapshot.FRelations := TRankRelations.Create;
    LSnapshot.FRelations.LoadFromStream(LBody);
    if (LBody.Position <> LBody.Size) or (LSnapshot.FRelations.Count = 0) then
    begin
      raise EReadError.Create('Invalid graph rank payload');
    end;
  finally
    LBody.Free;
  end;
end;

end.
