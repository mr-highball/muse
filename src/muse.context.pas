(*
Copyright (c) 2026 mr-highball
SPDX-License-Identifier: LicenseRef-Muse-NC-1.0
Muse - noncommercial research and use with attribution.
Commercial use requires written permission. See LICENSE and NOTICE.md.
*)
unit muse.context;

{$mode delphi}
{$H+}

interface

uses
  Classes,
  SysUtils,
  muse.model,
  muse.generation;

const
  ContextSnapshotVersion = 1;
  MaximumContextFrames = 4096;
  MaximumContextBytes = 16 * 1024 * 1024;
  MaximumContextNodes = 65536;

type
  TContextAuthor = (caCaller, caMuse);

  TContextFrame = record
    Author: TContextAuthor;
    Bytes: RawByteString;
  end;
  TContextFrames = array of TContextFrame;

  TContextSnapshot = record
    Reference: String;
    ParentReference: String;
    ModelId: String;
    Revision: String;
    Frames: TContextFrames;
    Graph: TReplyGraph;
    Options: TGenerationOptions;
  end;

  TContextStatus = (csReady, csMissing, csIncompatible, csRebuildFailed,
    csInvalidSnapshot);

  TContextDiagnostic = record
    Status: TContextStatus;
    Message: String;
    Rebound: Boolean;
  end;

  TContextStore = class
  private
    FSnapshots: array of TContextSnapshot;
  public
    function Add(const ASnapshot: TContextSnapshot): String;
    function Get(const AReference: String; out ASnapshot: TContextSnapshot): Boolean;
    function Count: Integer;
  end;

  TContextSession = class
  private
    FStore: TContextStore;
    FLatestReference: String;
  public
    constructor Create(const AStore: TContextStore;
      const AInitialReference: String = '');
    function Continue(const AReader: TMuseReader; const APrompt: RawByteString;
      const AOptions: TGenerationOptions; out ASnapshot: TContextSnapshot;
      out ADiagnostic: TContextDiagnostic): Boolean;
    property LatestReference: String read FLatestReference;
  end;

function StartContext(const AReader: TMuseReader; const APrompt: RawByteString;
  const AOptions: TGenerationOptions; out ASnapshot: TContextSnapshot;
  out ADiagnostic: TContextDiagnostic): Boolean;
function ContinueContext(const AReader: TMuseReader;
  const APrompt: RawByteString; const AOptions: TGenerationOptions;
  const APrior: TContextSnapshot; out ASnapshot: TContextSnapshot;
  out ADiagnostic: TContextDiagnostic): Boolean;
function ContinueContextReference(const AReader: TMuseReader;
  const APrompt: RawByteString; const AOptions: TGenerationOptions;
  const AStore: TContextStore; const AReference: String;
  out ASnapshot: TContextSnapshot;
  out ADiagnostic: TContextDiagnostic): Boolean;
function CopyContextSnapshot(const ASource: TContextSnapshot): TContextSnapshot;
function EncodeContextSnapshot(const ASnapshot: TContextSnapshot): TBytes;
function DecodeContextSnapshot(const ABytes: TBytes;
  out ASnapshot: TContextSnapshot; out AError: String): Boolean;

implementation

uses
  fpsha256;

const
  CContextMagic: array[0..7] of Byte =
    (Ord('M'), Ord('U'), Ord('S'), Ord('E'), Ord('C'), Ord('T'), Ord('X'), 0);

type
  TDoubleBits = packed record
    case Boolean of
      False: (Value: Double);
      True: (Bits: QWord);
  end;

  TContextWriter = record
    Bytes: TBytes;
    procedure PutByte(const AValue: Byte);
    procedure PutCardinal(const AValue: Cardinal);
    procedure PutInteger(const AValue: Integer);
    procedure PutQWord(const AValue: QWord);
    procedure PutDouble(const AValue: Double);
    procedure PutRaw(const AValue: RawByteString);
    procedure PutString(const AValue: String);
  end;

  TContextReader = record
    Bytes: TBytes;
    Position: Integer;
    function GetByte: Byte;
    function GetCardinal: Cardinal;
    function GetInteger: Integer;
    function GetQWord: QWord;
    function GetDouble: Double;
    function GetRaw: RawByteString;
    function GetString: String;
  end;

procedure TContextWriter.PutByte(const AValue: Byte);
begin
  if Length(Bytes) >= MaximumContextBytes then
  begin
    raise ERangeError.Create('Context snapshot exceeds its byte limit');
  end;
  SetLength(Bytes, Length(Bytes) + 1);
  Bytes[High(Bytes)] := AValue;
end;

procedure TContextWriter.PutCardinal(const AValue: Cardinal);
var
  LShift: Integer;
begin
  for LShift := 0 to 3 do
  begin
    PutByte(Byte(AValue shr (LShift * 8)));
  end;
end;

procedure TContextWriter.PutInteger(const AValue: Integer);
begin
  PutCardinal(Cardinal(AValue));
end;

procedure TContextWriter.PutQWord(const AValue: QWord);
var
  LShift: Integer;
begin
  for LShift := 0 to 7 do
  begin
    PutByte(Byte(AValue shr (LShift * 8)));
  end;
end;

procedure TContextWriter.PutDouble(const AValue: Double);
var
  LPair: TDoubleBits;
begin
  LPair.Value := AValue;
  PutQWord(LPair.Bits);
end;

procedure TContextWriter.PutRaw(const AValue: RawByteString);
var
  LOffset: Integer;
begin
  PutInteger(Length(AValue));
  LOffset := Length(Bytes);
  if Length(AValue) > MaximumContextBytes - LOffset then
  begin
    raise ERangeError.Create('Context snapshot exceeds its byte limit');
  end;
  if AValue <> '' then
  begin
    SetLength(Bytes, LOffset + Length(AValue));
    Move(AValue[1], Bytes[LOffset], Length(AValue));
  end;
end;

procedure TContextWriter.PutString(const AValue: String);
begin
  PutRaw(RawByteString(AValue));
end;

function TContextReader.GetByte: Byte;
begin
  if (Position < 0) or (Position >= Length(Bytes)) then
  begin
    raise EReadError.Create('Context snapshot ended unexpectedly');
  end;
  Result := Bytes[Position];
  Inc(Position);
end;

function TContextReader.GetCardinal: Cardinal;
var
  LShift: Integer;
begin
  Result := 0;
  for LShift := 0 to 3 do
  begin
    Result := Result or (Cardinal(GetByte) shl (LShift * 8));
  end;
end;

function TContextReader.GetInteger: Integer;
begin
  Result := Integer(GetCardinal);
end;

function TContextReader.GetQWord: QWord;
var
  LShift: Integer;
begin
  Result := 0;
  for LShift := 0 to 7 do
  begin
    Result := Result or (QWord(GetByte) shl (LShift * 8));
  end;
end;

function TContextReader.GetDouble: Double;
var
  LPair: TDoubleBits;
begin
  LPair.Bits := GetQWord;
  Result := LPair.Value;
end;

function TContextReader.GetRaw: RawByteString;
var
  LIndex: Integer;
  LLength: Integer;
begin
  Result := '';
  LLength := GetInteger;
  if (LLength < 0) or (LLength > MaximumContextBytes) or
      (LLength > Length(Bytes) - Position) then
  begin
    raise EReadError.Create('Context byte string length is invalid');
  end;
  SetLength(Result, LLength);
  for LIndex := 1 to LLength do
  begin
    Result[LIndex] := AnsiChar(GetByte);
  end;
end;

function TContextReader.GetString: String;
begin
  Result := String(GetRaw);
end;

function CopySpans(const ASource: TMuseSpans): TMuseSpans;
var
  LIndex: Integer;
begin
  Result := nil;
  SetLength(Result, Length(ASource));
  for LIndex := 0 to High(ASource) do
  begin
    Result[LIndex] := ASource[LIndex];
  end;
end;

function CopyReplyGraph(const ASource: TReplyGraph): TReplyGraph;
var
  LIndex: Integer;
begin
  Result := ASource;
  Result.Nodes := nil;
  SetLength(Result.Nodes, Length(ASource.Nodes));
  for LIndex := 0 to High(ASource.Nodes) do
  begin
    Result.Nodes[LIndex] := ASource.Nodes[LIndex];
    Result.Nodes[LIndex].Domain := CopySpans(ASource.Nodes[LIndex].Domain);
  end;
end;

function CopyContextSnapshot(const ASource: TContextSnapshot): TContextSnapshot;
var
  LIndex: Integer;
begin
  Result := ASource;
  Result.Frames := nil;
  SetLength(Result.Frames, Length(ASource.Frames));
  for LIndex := 0 to High(ASource.Frames) do
  begin
    Result.Frames[LIndex] := ASource.Frames[LIndex];
  end;
  Result.Graph := CopyReplyGraph(ASource.Graph);
end;

function HistorySpans(const AFrames: TContextFrames): TMuseSpans;
var
  LIndex: Integer;
begin
  Result := nil;
  SetLength(Result, Length(AFrames));
  for LIndex := 0 to High(AFrames) do
  begin
    Result[LIndex] := AFrames[LIndex].Bytes;
  end;
end;

procedure AppendFrame(var AFrames: TContextFrames; const AAuthor: TContextAuthor;
  const ABytes: RawByteString);
var
  LIndex: Integer;
begin
  if Length(AFrames) >= MaximumContextFrames then
  begin
    raise ERangeError.Create('Context frame count exceeds its limit');
  end;
  LIndex := Length(AFrames);
  SetLength(AFrames, LIndex + 1);
  AFrames[LIndex].Author := AAuthor;
  AFrames[LIndex].Bytes := ABytes;
end;

function SnapshotReference(const ASnapshot: TContextSnapshot): String; forward;

function GeneratedContext(const AReader: TMuseReader;
  const APrompt: RawByteString; const AOptions: TGenerationOptions;
  const APrior: TContextSnapshot; const AHasPrior: Boolean;
  out ASnapshot: TContextSnapshot;
  out ADiagnostic: TContextDiagnostic): Boolean;
var
  LGraph: TReplyGraph;
  LHistory: TMuseSpans;
begin
  Result := False;
  ASnapshot := Default(TContextSnapshot);
  ADiagnostic := Default(TContextDiagnostic);
  ADiagnostic.Status := csRebuildFailed;
  if AReader = nil then
  begin
    ADiagnostic.Message := 'A model reader is required';
    Exit;
  end;
  if AHasPrior then
  begin
    if (APrior.ModelId <> APrior.Graph.ModelId) or (APrior.Revision <> APrior.Graph.Revision) then
    begin
      ADiagnostic.Status := csIncompatible;
      ADiagnostic.Message := 'Prior graph does not match its snapshot revision';
      Exit;
    end;
    ASnapshot.Frames := Copy(APrior.Frames);
    ASnapshot.ParentReference := APrior.Reference;
    ADiagnostic.Rebound := (APrior.ModelId <> AReader.ModelId) or
      (APrior.Revision <> AReader.Revision);
  end;
  LHistory := HistorySpans(ASnapshot.Frames);
  try
    LGraph := Generate(AReader, APrompt, LHistory, AOptions);
  except
    on LException: Exception do
    begin
      ADiagnostic.Message := LException.Message;
      Exit;
    end;
  end;
  if (LGraph.ModelId <> AReader.ModelId) or
      (LGraph.Revision <> AReader.Revision) then
  begin
    ADiagnostic.Status := csIncompatible;
    ADiagnostic.Message := 'Generated graph does not belong to the target model revision';
    Exit;
  end;
  if (LGraph.Reason = grIncompatible) or ((LGraph.Reason = grUnavailable) and
    (ADiagnostic.Rebound or not LGraph.HasCandidate)) then
  begin
    ADiagnostic.Status := csRebuildFailed;
    ADiagnostic.Message := 'Target model could not rebuild the conversation graph';
    Exit;
  end;
  if Length(ASnapshot.Frames) > MaximumContextFrames - 2 then
  begin
    ADiagnostic.Message := 'Context frame limit reached';
    ASnapshot := Default(TContextSnapshot);
    Exit;
  end;
  AppendFrame(ASnapshot.Frames, caCaller, APrompt);
  AppendFrame(ASnapshot.Frames, caMuse, LGraph.Output);
  ASnapshot.ModelId := AReader.ModelId;
  ASnapshot.Revision := AReader.Revision;
  ASnapshot.Graph := CopyReplyGraph(LGraph);
  ASnapshot.Options := AOptions;
  ASnapshot.Reference := SnapshotReference(ASnapshot);
  ADiagnostic.Status := csReady;
  ADiagnostic.Message := '';
  Result := True;
end;

function StartContext(const AReader: TMuseReader; const APrompt: RawByteString;
  const AOptions: TGenerationOptions; out ASnapshot: TContextSnapshot;
  out ADiagnostic: TContextDiagnostic): Boolean;
var
  LEmpty: TContextSnapshot;
begin
  LEmpty := Default(TContextSnapshot);
  Result := GeneratedContext(AReader, APrompt, AOptions, LEmpty, False,
    ASnapshot, ADiagnostic);
end;

function ContinueContext(const AReader: TMuseReader;
  const APrompt: RawByteString; const AOptions: TGenerationOptions;
  const APrior: TContextSnapshot; out ASnapshot: TContextSnapshot;
  out ADiagnostic: TContextDiagnostic): Boolean;
begin
  if APrior.Reference = '' then
  begin
    ASnapshot := Default(TContextSnapshot);
    ADiagnostic := Default(TContextDiagnostic);
    ADiagnostic.Status := csMissing;
    ADiagnostic.Message := 'Prior graph reference is missing';
    Exit(False);
  end;
  Result := GeneratedContext(AReader, APrompt, AOptions, APrior, True,
    ASnapshot, ADiagnostic);
end;

function ContinueContextReference(const AReader: TMuseReader;
  const APrompt: RawByteString; const AOptions: TGenerationOptions;
  const AStore: TContextStore; const AReference: String;
  out ASnapshot: TContextSnapshot;
  out ADiagnostic: TContextDiagnostic): Boolean;
var
  LPrior: TContextSnapshot;
begin
  ASnapshot := Default(TContextSnapshot);
  ADiagnostic := Default(TContextDiagnostic);
  if (AStore = nil) or (AReference = '') or
      not AStore.Get(AReference, LPrior) then
  begin
    ADiagnostic.Status := csMissing;
    ADiagnostic.Message := 'Prior graph reference was not found';
    Exit(False);
  end;
  Result := ContinueContext(AReader, APrompt, AOptions, LPrior,
    ASnapshot, ADiagnostic);
end;

procedure PutGraph(var AWriter: TContextWriter; const AGraph: TReplyGraph);
var
  LIndex: Integer;
  LSpan: RawByteString;
begin
  AWriter.PutString(AGraph.ModelId);
  AWriter.PutString(AGraph.Revision);
  AWriter.PutInteger(Length(AGraph.Nodes));
  for LIndex := 0 to High(AGraph.Nodes) do
  begin
    AWriter.PutInteger(AGraph.Nodes[LIndex].Parent);
    AWriter.PutRaw(AGraph.Nodes[LIndex].Cue);
    AWriter.PutRaw(AGraph.Nodes[LIndex].Given);
    AWriter.PutCardinal(AGraph.Nodes[LIndex].Source);
    AWriter.PutCardinal(AGraph.Nodes[LIndex].Target);
    AWriter.PutInteger(Length(AGraph.Nodes[LIndex].Domain));
    for LSpan in AGraph.Nodes[LIndex].Domain do
    begin
      AWriter.PutRaw(LSpan);
    end;
    AWriter.PutRaw(AGraph.Nodes[LIndex].Value);
    AWriter.PutDouble(AGraph.Nodes[LIndex].Strength);
    AWriter.PutDouble(AGraph.Nodes[LIndex].StopChance);
    AWriter.PutByte(Ord(AGraph.Nodes[LIndex].Open));
  end;
  AWriter.PutRaw(AGraph.Output);
  AWriter.PutInteger(Ord(AGraph.Reason));
  AWriter.PutByte(Ord(AGraph.HasCandidate));
  AWriter.PutDouble(AGraph.Uncertainty);
  AWriter.PutInteger(AGraph.Rounds);
  AWriter.PutInteger(AGraph.Reopened);
  AWriter.PutInteger(AGraph.Reads);
  AWriter.PutInteger(AGraph.Unresolved);
end;

function GetGraph(var AReader: TContextReader): TReplyGraph;
var
  LCount: Integer;
  LDomainCount: Integer;
  LIndex: Integer;
  LReason: Integer;
  LSpanIndex: Integer;
begin
  Result := Default(TReplyGraph);
  Result.ModelId := AReader.GetString;
  Result.Revision := AReader.GetString;
  LCount := AReader.GetInteger;
  if (LCount < 0) or (LCount > MaximumContextNodes) then
  begin
    raise EReadError.Create('Context node count is invalid');
  end;
  SetLength(Result.Nodes, LCount);
  for LIndex := 0 to LCount - 1 do
  begin
    Result.Nodes[LIndex].Parent := AReader.GetInteger;
    Result.Nodes[LIndex].Cue := AReader.GetRaw;
    Result.Nodes[LIndex].Given := AReader.GetRaw;
    Result.Nodes[LIndex].Source := AReader.GetCardinal;
    Result.Nodes[LIndex].Target := AReader.GetCardinal;
    LDomainCount := AReader.GetInteger;
    if (LDomainCount < 0) or (LDomainCount > MaximumContextNodes) then
    begin
      raise EReadError.Create('Context node domain count is invalid');
    end;
    SetLength(Result.Nodes[LIndex].Domain, LDomainCount);
    for LSpanIndex := 0 to LDomainCount - 1 do
    begin
      Result.Nodes[LIndex].Domain[LSpanIndex] := AReader.GetRaw;
    end;
    Result.Nodes[LIndex].Value := AReader.GetRaw;
    Result.Nodes[LIndex].Strength := AReader.GetDouble;
    Result.Nodes[LIndex].StopChance := AReader.GetDouble;
    Result.Nodes[LIndex].Open := AReader.GetByte <> 0;
  end;
  Result.Output := AReader.GetRaw;
  LReason := AReader.GetInteger;
  if (LReason < Ord(Low(TGenerationReason))) or
      (LReason > Ord(High(TGenerationReason))) then
  begin
    raise EReadError.Create('Context generation reason is invalid');
  end;
  Result.Reason := TGenerationReason(LReason);
  Result.HasCandidate := AReader.GetByte <> 0;
  Result.Uncertainty := AReader.GetDouble;
  Result.Rounds := AReader.GetInteger;
  Result.Reopened := AReader.GetInteger;
  Result.Reads := AReader.GetInteger;
  Result.Unresolved := AReader.GetInteger;
end;

procedure PutOptions(var AWriter: TContextWriter;
  const AOptions: TGenerationOptions);
begin
  AWriter.PutCardinal(AOptions.Seed);
  AWriter.PutInteger(AOptions.MaxRounds);
  AWriter.PutInteger(AOptions.MaxBytes);
  AWriter.PutInteger(AOptions.MaxBacktracks);
  AWriter.PutInteger(AOptions.Lookup.Probes);
  AWriter.PutInteger(AOptions.Lookup.Islands);
  AWriter.PutInteger(AOptions.Lookup.Links);
  AWriter.PutInteger(AOptions.Lookup.Depth);
  AWriter.PutCardinal(AOptions.Mask.FromId);
  AWriter.PutCardinal(AOptions.Mask.ToId);
end;

function GetOptions(var AReader: TContextReader): TGenerationOptions;
begin
  Result := Default(TGenerationOptions);
  Result.Seed := AReader.GetCardinal;
  Result.MaxRounds := AReader.GetInteger;
  Result.MaxBytes := AReader.GetInteger;
  Result.MaxBacktracks := AReader.GetInteger;
  Result.Lookup.Probes := AReader.GetInteger;
  Result.Lookup.Islands := AReader.GetInteger;
  Result.Lookup.Links := AReader.GetInteger;
  Result.Lookup.Depth := AReader.GetInteger;
  Result.Mask.FromId := AReader.GetCardinal;
  Result.Mask.ToId := AReader.GetCardinal;
end;

function EncodeContextSnapshot(const ASnapshot: TContextSnapshot): TBytes;
var
  LFrame: TContextFrame;
  LIndex: Integer;
  LWriter: TContextWriter;
begin
  LWriter := Default(TContextWriter);
  for LIndex := 0 to High(CContextMagic) do
  begin
    LWriter.PutByte(CContextMagic[LIndex]);
  end;
  LWriter.PutInteger(ContextSnapshotVersion);
  LWriter.PutString(ASnapshot.Reference);
  LWriter.PutString(ASnapshot.ParentReference);
  LWriter.PutString(ASnapshot.ModelId);
  LWriter.PutString(ASnapshot.Revision);
  LWriter.PutInteger(Length(ASnapshot.Frames));
  for LFrame in ASnapshot.Frames do
  begin
    LWriter.PutByte(Ord(LFrame.Author));
    LWriter.PutRaw(LFrame.Bytes);
  end;
  PutGraph(LWriter, ASnapshot.Graph);
  PutOptions(LWriter, ASnapshot.Options);
  Result := LWriter.Bytes;
end;

function DecodeContextSnapshot(const ABytes: TBytes;
  out ASnapshot: TContextSnapshot; out AError: String): Boolean;
var
  LAuthor: Byte;
  LCount: Integer;
  LIndex: Integer;
  LReader: TContextReader;
begin
  Result := False;
  ASnapshot := Default(TContextSnapshot);
  AError := '';
  if Length(ABytes) > MaximumContextBytes then
  begin
    AError := 'Context snapshot exceeds its byte limit';
    Exit;
  end;
  LReader := Default(TContextReader);
  LReader.Bytes := ABytes;
  try
    for LIndex := 0 to High(CContextMagic) do
    begin
      if LReader.GetByte <> CContextMagic[LIndex] then
      begin
        raise EReadError.Create('Context snapshot magic is invalid');
      end;
    end;
    if LReader.GetInteger <> ContextSnapshotVersion then
    begin
      raise EReadError.Create('Context snapshot version is unsupported');
    end;
    ASnapshot.Reference := LReader.GetString;
    ASnapshot.ParentReference := LReader.GetString;
    ASnapshot.ModelId := LReader.GetString;
    ASnapshot.Revision := LReader.GetString;
    LCount := LReader.GetInteger;
    if (LCount < 0) or (LCount > MaximumContextFrames) then
    begin
      raise EReadError.Create('Context frame count is invalid');
    end;
    SetLength(ASnapshot.Frames, LCount);
    for LIndex := 0 to LCount - 1 do
    begin
      LAuthor := LReader.GetByte;
      if LAuthor > Ord(High(TContextAuthor)) then
      begin
        raise EReadError.Create('Context frame author is invalid');
      end;
      ASnapshot.Frames[LIndex].Author := TContextAuthor(LAuthor);
      ASnapshot.Frames[LIndex].Bytes := LReader.GetRaw;
    end;
    ASnapshot.Graph := GetGraph(LReader);
    ASnapshot.Options := GetOptions(LReader);
    if (ASnapshot.ModelId <> ASnapshot.Graph.ModelId) or
      (ASnapshot.Revision <> ASnapshot.Graph.Revision) then
    begin
      raise EReadError.Create('Context snapshot and graph revisions differ');
    end;
    if LReader.Position <> Length(ABytes) then
    begin
      raise EReadError.Create('Context snapshot has trailing bytes');
    end;
    Result := True;
  except
    on LException: Exception do
    begin
      ASnapshot := Default(TContextSnapshot);
      AError := LException.Message;
    end;
  end;
end;

function SnapshotReference(const ASnapshot: TContextSnapshot): String;
var
  LBytes: TBytes;
  LDigest: AnsiString;
begin
  LBytes := EncodeContextSnapshot(ASnapshot);
  TSHA256.DigestHexa(LBytes, LDigest);
  Result := 'ctx-' + LowerCase(LDigest);
end;

function SameBytes(const ALeft, ARight: TBytes): Boolean;
begin
  if Length(ALeft) <> Length(ARight) then
  begin
    Exit(False);
  end;
  if Length(ALeft) = 0 then
  begin
    Exit(True);
  end;
  Result := CompareMem(@ALeft[0], @ARight[0], Length(ALeft));
end;

function TContextStore.Add(const ASnapshot: TContextSnapshot): String;
var
  LCandidate: TContextSnapshot;
  LCandidateBytes: TBytes;
  LExistingBytes: TBytes;
  LIndex: Integer;
begin
  LCandidate := CopyContextSnapshot(ASnapshot);
  if LCandidate.Reference = '' then
  begin
    LCandidate.Reference := SnapshotReference(LCandidate);
  end;
  LCandidateBytes := EncodeContextSnapshot(LCandidate);
  for LIndex := 0 to High(FSnapshots) do
  begin
    if FSnapshots[LIndex].Reference = LCandidate.Reference then
    begin
      LExistingBytes := EncodeContextSnapshot(FSnapshots[LIndex]);
      if not SameBytes(LExistingBytes, LCandidateBytes) then
      begin
        raise EArgumentException.Create('Context reference collision');
      end;
      Exit(LCandidate.Reference);
    end;
  end;
  SetLength(FSnapshots, Length(FSnapshots) + 1);
  FSnapshots[High(FSnapshots)] := LCandidate;
  Result := LCandidate.Reference;
end;

function TContextStore.Get(const AReference: String;
  out ASnapshot: TContextSnapshot): Boolean;
var
  LIndex: Integer;
begin
  for LIndex := 0 to High(FSnapshots) do
  begin
    if FSnapshots[LIndex].Reference = AReference then
    begin
      ASnapshot := CopyContextSnapshot(FSnapshots[LIndex]);
      Exit(True);
    end;
  end;
  ASnapshot := Default(TContextSnapshot);
  Result := False;
end;

function TContextStore.Count: Integer;
begin
  Result := Length(FSnapshots);
end;

constructor TContextSession.Create(const AStore: TContextStore;
  const AInitialReference: String);
begin
  inherited Create;
  if AStore = nil then
  begin
    raise EArgumentNilException.Create('Context store is required');
  end;
  FStore := AStore;
  FLatestReference := AInitialReference;
end;

function TContextSession.Continue(const AReader: TMuseReader;
  const APrompt: RawByteString; const AOptions: TGenerationOptions;
  out ASnapshot: TContextSnapshot;
  out ADiagnostic: TContextDiagnostic): Boolean;
begin
  if FLatestReference = '' then
  begin
    Result := StartContext(AReader, APrompt, AOptions, ASnapshot, ADiagnostic);
  end
  else
  begin
    Result := ContinueContextReference(AReader, APrompt, AOptions, FStore,
      FLatestReference, ASnapshot, ADiagnostic);
  end;
  if Result then
  begin
    FLatestReference := FStore.Add(ASnapshot);
    ASnapshot.Reference := FLatestReference;
  end;
end;

end.
