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
  muse.generation,
  muse.termination;

const
  ContextSnapshotVersion = 5;
  MinimumContextSnapshotVersion = 3;
  MaximumContextFrames = 4096;
  MaximumContextBytes = 16 * 1024 * 1024;
  MaximumContextNodes = 65536;
  MaximumContextCloudDependencies = 64;
  MaximumContextActiveClouds = 256;

type
  IMuseContextGenerator = interface
    ['{B710A36D-22E9-42D1-A94C-790968A01037}']
    function Matches(const AModelId, ARevision: String): Boolean;
    function Generate(const AReader: TMuseReader; const APrompt: RawByteString;
      const AHistory: TMuseSpans; const AOptions: TGenerationOptions;
      const APolicy: TStopPolicy; out ATrace: TStopTrace): TReplyGraph;
  end;

  TContextAuthor = (caCaller, caMuse);

  TContextFrame = record
    TurnId: QWord;
    Author: TContextAuthor;
    Bytes: RawByteString;
    ModelId: String;
    Revision: String;
    HasOutcome: Boolean;
    HasCandidate: Boolean;
    Reason: TGenerationReason;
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
    NeutralRebind: Boolean;
    Version: Integer;
  end;

  TContextStatus = (csReady, csMissing, csIncompatible, csUnavailable,
    csDamaged, csNoCandidate, csFrameLimit, csTooLarge, csInvalidSnapshot,
    csInvalidRequest);

  TContextDiagnostic = record
    Status: TContextStatus;
    Message: String;
    Rebound: Boolean;
    NeutralRebind: Boolean;
    RetryReference: String;
    GenerationReason: TGenerationReason;
    Generation: TGenerationDiagnostics;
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
    function ContinueWithStopping(const AReader: TMuseReader;
      const APrompt: RawByteString; const AOptions: TGenerationOptions;
      const APolicy: TStopPolicy; out ASnapshot: TContextSnapshot;
      out ADiagnostic: TContextDiagnostic; out ATrace: TStopTrace): Boolean;
    property LatestReference: String read FLatestReference;
  end;

function StartContext(const AReader: TMuseReader; const APrompt: RawByteString;
  const AOptions: TGenerationOptions; out ASnapshot: TContextSnapshot;
  out ADiagnostic: TContextDiagnostic): Boolean;
function StartContextWithStopping(const AReader: TMuseReader;
  const APrompt: RawByteString; const AOptions: TGenerationOptions;
  const APolicy: TStopPolicy; out ASnapshot: TContextSnapshot;
  out ADiagnostic: TContextDiagnostic; out ATrace: TStopTrace): Boolean;
function ContinueContext(const AReader: TMuseReader;
  const APrompt: RawByteString; const AOptions: TGenerationOptions;
  const APrior: TContextSnapshot; out ASnapshot: TContextSnapshot;
  out ADiagnostic: TContextDiagnostic): Boolean;
function ContinueContextWithStopping(const AReader: TMuseReader;
  const APrompt: RawByteString; const AOptions: TGenerationOptions;
  const APrior: TContextSnapshot; const APolicy: TStopPolicy;
  out ASnapshot: TContextSnapshot; out ADiagnostic: TContextDiagnostic;
  out ATrace: TStopTrace): Boolean;
function ContinueContextReference(const AReader: TMuseReader;
  const APrompt: RawByteString; const AOptions: TGenerationOptions;
  const AStore: TContextStore; const AReference: String;
  out ASnapshot: TContextSnapshot;
  out ADiagnostic: TContextDiagnostic): Boolean;
function ContinueContextReferenceWithStopping(const AReader: TMuseReader;
  const APrompt: RawByteString; const AOptions: TGenerationOptions;
  const AStore: TContextStore; const AReference: String;
  const APolicy: TStopPolicy; out ASnapshot: TContextSnapshot;
  out ADiagnostic: TContextDiagnostic; out ATrace: TStopTrace): Boolean;
function RebindContext(const AReader: TMuseReader;
  const AOptions: TGenerationOptions; const APrior: TContextSnapshot;
  out ASnapshot: TContextSnapshot;
  out ADiagnostic: TContextDiagnostic): Boolean;
function StartContextWithGenerator(const AReader: TMuseReader;
  const APrompt: RawByteString; const AOptions: TGenerationOptions;
  const AGenerator: IMuseContextGenerator; out ASnapshot: TContextSnapshot;
  out ADiagnostic: TContextDiagnostic): Boolean;
function ContinueContextWithGenerator(const AReader: TMuseReader;
  const APrompt: RawByteString; const AOptions: TGenerationOptions;
  const APrior: TContextSnapshot; const AGenerator: IMuseContextGenerator;
  out ASnapshot: TContextSnapshot;
  out ADiagnostic: TContextDiagnostic): Boolean;
function RebindContextWithGenerator(const AReader: TMuseReader;
  const AOptions: TGenerationOptions; const APrior: TContextSnapshot;
  const AGenerator: IMuseContextGenerator; out ASnapshot: TContextSnapshot;
  out ADiagnostic: TContextDiagnostic): Boolean;
function MigrateContextSnapshot(const ASource: TContextSnapshot;
  out AMigrated: TContextSnapshot;
  out ADiagnostic: TContextDiagnostic): Boolean;
function CopyContextSnapshot(const ASource: TContextSnapshot): TContextSnapshot;
function EncodeContextSnapshot(const ASnapshot: TContextSnapshot): TBytes;
function DecodeContextSnapshot(const ABytes: TBytes;
  out ASnapshot: TContextSnapshot; out AError: String): Boolean;

implementation

uses
  Math,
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
    Length: Integer;
    procedure Reserve(const ACount: Integer);
    function Finish: TBytes;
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
    function GetBoolean: Boolean;
    function GetCardinal: Cardinal;
    function GetInteger: Integer;
    function GetQWord: QWord;
    function GetDouble: Double;
    function GetRaw: RawByteString;
    function GetString: String;
  end;

procedure TContextWriter.PutByte(const AValue: Byte);
begin
  Reserve(1);
  Bytes[Length] := AValue;
  Inc(Length);
end;

procedure TContextWriter.Reserve(const ACount: Integer);
var
  LCapacity: Integer;
  LRequired: Integer;
begin
  if (ACount < 0) or (Length > MaximumContextBytes - ACount) then
  begin
    raise ERangeError.Create('Context snapshot exceeds its byte limit');
  end;
  LRequired := Length + ACount;
  if LRequired <= System.Length(Bytes) then
  begin
    Exit;
  end;
  LCapacity := System.Length(Bytes);
  if LCapacity = 0 then
  begin
    LCapacity := 256;
  end;
  while LCapacity < LRequired do
  begin
    if LCapacity > MaximumContextBytes div 2 then
    begin
      LCapacity := MaximumContextBytes;
    end
    else
    begin
      LCapacity := LCapacity * 2;
    end;
  end;
  SetLength(Bytes, LCapacity);
end;

function TContextWriter.Finish: TBytes;
begin
  SetLength(Bytes, Length);
  Result := Bytes;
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
  PutInteger(System.Length(AValue));
  LOffset := Length;
  Reserve(System.Length(AValue));
  if AValue <> '' then
  begin
    Move(AValue[1], Bytes[LOffset], System.Length(AValue));
    Inc(Length, System.Length(AValue));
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

function TContextReader.GetBoolean: Boolean;
var
  LValue: Byte;
begin
  LValue := GetByte;
  if LValue > 1 then
  begin
    raise EReadError.Create('Context Boolean value is invalid');
  end;
  Result := LValue = 1;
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
  if LLength > 0 then
  begin
    Move(Bytes[Position], Result[1], LLength);
    Inc(Position, LLength);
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

function CopyCloudIds(const ASource: TCloudIds): TCloudIds;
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
    Result.Nodes[LIndex].CloudDependencies :=
      CopyCloudIds(ASource.Nodes[LIndex].CloudDependencies);
  end;
  Result.ActiveClouds := CopyCloudIds(ASource.ActiveClouds);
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

function HistorySpans(const AFrames: TContextFrames;
  const AOmitFinalMuse: Boolean): TMuseSpans;
var
  LCount: Integer;
  LIndex: Integer;
begin
  Result := nil;
  LCount := Length(AFrames);
  if AOmitFinalMuse and (LCount > 0) and
    (AFrames[LCount - 1].Author = caMuse) then
  begin
    Dec(LCount);
  end;
  SetLength(Result, LCount);
  for LIndex := 0 to LCount - 1 do
  begin
    Result[LIndex] := AFrames[LIndex].Bytes;
  end;
end;

procedure AppendFrame(var AFrames: TContextFrames; const AAuthor: TContextAuthor;
  const ABytes: RawByteString; const AModelId, ARevision: String;
  const AHasOutcome, AHasCandidate: Boolean; const AReason: TGenerationReason);
var
  LIndex: Integer;
begin
  if Length(AFrames) >= MaximumContextFrames then
  begin
    raise ERangeError.Create('Context frame count exceeds its limit');
  end;
  LIndex := Length(AFrames);
  SetLength(AFrames, LIndex + 1);
  AFrames[LIndex].TurnId := QWord(LIndex div 2) + 1;
  AFrames[LIndex].Author := AAuthor;
  AFrames[LIndex].Bytes := ABytes;
  AFrames[LIndex].ModelId := AModelId;
  AFrames[LIndex].Revision := ARevision;
  AFrames[LIndex].HasOutcome := AHasOutcome;
  AFrames[LIndex].HasCandidate := AHasCandidate;
  AFrames[LIndex].Reason := AReason;
end;

function ValidFrameSequence(const AFrames: TContextFrames): Boolean;
var
  LIndex: Integer;
begin
  Result := (Length(AFrames) >= 2) and ((Length(AFrames) and 1) = 0);
  if not Result then
  begin
    Exit;
  end;
  for LIndex := 0 to High(AFrames) do
  begin
    Result := (AFrames[LIndex].TurnId = QWord(LIndex div 2) + 1) and
      (AFrames[LIndex].Author = TContextAuthor(LIndex and 1)) and
      (AFrames[LIndex].HasOutcome = (AFrames[LIndex].Author = caMuse)) and
      (AFrames[LIndex].HasCandidate =
        (AFrames[LIndex].Author = caMuse)) and
      (AFrames[LIndex].ModelId <> '') and
      (AFrames[LIndex].Revision <> '');
    if not Result then
    begin
      Exit;
    end;
  end;
end;

procedure SetGenerationFailure(const APrior: TContextSnapshot;
  const AGraph: TReplyGraph; var ADiagnostic: TContextDiagnostic);
begin
  ADiagnostic.GenerationReason := AGraph.Reason;
  ADiagnostic.Generation := AGraph.Diagnostics;
  ADiagnostic.RetryReference := APrior.Reference;
  if AGraph.Diagnostics.ReadStatus = rsDamaged then
  begin
    ADiagnostic.Status := csDamaged;
    Exit;
  end;
  if AGraph.Diagnostics.ReadStatus = rsIncompatible then
  begin
    ADiagnostic.Status := csIncompatible;
    Exit;
  end;
  case AGraph.Reason of
    grUnavailable:
      ADiagnostic.Status := csUnavailable;
    grIncompatible:
      ADiagnostic.Status := csIncompatible;
  else
    ADiagnostic.Status := csNoCandidate;
  end;
end;

function SnapshotReferenceVersion(const ASnapshot: TContextSnapshot;
  const AVersion: Integer): String; forward;
function SnapshotReference(const ASnapshot: TContextSnapshot): String; forward;
procedure ValidateSnapshot(const ASnapshot: TContextSnapshot); forward;
procedure ValidateOptions(const AOptions: TGenerationOptions); forward;

function HasCloudState(const ASnapshot: TContextSnapshot): Boolean;
var
  LIndex: Integer;
begin
  if (Length(ASnapshot.Graph.ActiveClouds) > 0) or
    (ASnapshot.Graph.CloudReads <> 0) or
    ASnapshot.Graph.CloudLimited or
    ASnapshot.Options.CloudLookup.Enabled or
    (ASnapshot.Options.CloudLookup.Probes <> 0) or
    (ASnapshot.Options.CloudLookup.Clouds <> 0) or
    (ASnapshot.Options.CloudLookup.Transitions <> 0) or
    (ASnapshot.Options.CloudLookup.MaxActiveStates <> 0) or
    ASnapshot.Options.CloudLookup.UseSpatialBias or
    ASnapshot.Options.CloudLookup.UseInCollapse or
    ASnapshot.Options.CloudLookup.UseScoring or
    (ASnapshot.Options.CloudMask.FromCloudId <> 0) or
    (ASnapshot.Options.CloudMask.ConditionCloudId <> 0) or
    (ASnapshot.Options.CloudMask.ToCloudId <> 0) then
  begin
    Exit(True);
  end;
  for LIndex := 0 to High(ASnapshot.Graph.Nodes) do
  begin
    if (ASnapshot.Graph.Nodes[LIndex].CloudId <> 0) or
      (ASnapshot.Graph.Nodes[LIndex].PriorCloudId <> 0) or
      (Length(ASnapshot.Graph.Nodes[LIndex].CloudDependencies) > 0) then
    begin
      Exit(True);
    end;
  end;
  Result := False;
end;

function ValidReference(const AReference: String;
  const AAllowEmpty: Boolean): Boolean;
var
  LIndex: Integer;
begin
  if AReference = '' then
  begin
    Exit(AAllowEmpty);
  end;
  Result := (Length(AReference) = 68) and
    (Copy(AReference, 1, 4) = 'ctx-');
  if not Result then
  begin
    Exit;
  end;
  for LIndex := 5 to Length(AReference) do
  begin
    if not (AReference[LIndex] in ['0'..'9', 'a'..'f']) then
    begin
      Exit(False);
    end;
  end;
end;

function EffectiveSnapshotVersion(const ASnapshot: TContextSnapshot): Integer;
begin
  if (ASnapshot.Version >= MinimumContextSnapshotVersion) and
    (ASnapshot.Version <= ContextSnapshotVersion) then
  begin
    Exit(ASnapshot.Version);
  end;
  if ASnapshot.Version = 0 then
  begin
    if ASnapshot.Reference <> '' then
    begin
      if not HasCloudState(ASnapshot) and
        (ASnapshot.Reference = SnapshotReferenceVersion(ASnapshot,
        MinimumContextSnapshotVersion)) then
      begin
        Exit(MinimumContextSnapshotVersion);
      end;
      if (ASnapshot.Options.CloudLookup.UseScoring =
        ASnapshot.Options.CloudLookup.Enabled) and
        (ASnapshot.Reference = SnapshotReferenceVersion(ASnapshot, 4)) then
      begin
        Exit(4);
      end;
    end;
    Exit(ContextSnapshotVersion);
  end;
  raise EReadError.Create('Context snapshot version is unsupported');
end;

function ReferenceMatches(const ASnapshot: TContextSnapshot): Boolean;
var
  LVersion: Integer;
begin
  try
    if not ValidReference(ASnapshot.Reference, False) then
    begin
      Exit(False);
    end;
    LVersion := EffectiveSnapshotVersion(ASnapshot);
    Result := ASnapshot.Reference =
      SnapshotReferenceVersion(ASnapshot, LVersion);
  except
    on Exception do
    begin
      Result := False;
    end;
  end;
end;

function GeneratedContext(const AReader: TMuseReader;
  const APrompt: RawByteString; const AOptions: TGenerationOptions;
  const APrior: TContextSnapshot; const AHasPrior: Boolean;
  const APolicy: TStopPolicy; const AGenerator: IMuseContextGenerator;
  out ASnapshot: TContextSnapshot;
  out ADiagnostic: TContextDiagnostic; out ATrace: TStopTrace): Boolean;
var
  LGraph: TReplyGraph;
  LHistory: TMuseSpans;
  LSameRevision: Boolean;
begin
  Result := False;
  ATrace := Default(TStopTrace);
  ASnapshot := Default(TContextSnapshot);
  ADiagnostic := Default(TContextDiagnostic);
  ADiagnostic.Status := csNoCandidate;
  ADiagnostic.RetryReference := APrior.Reference;
  if AReader = nil then
  begin
    ADiagnostic.Status := csInvalidRequest;
    ADiagnostic.Message := 'A model reader is required';
    Exit;
  end;
  if (AReader.ModelId = '') or (AReader.Revision = '') then
  begin
    ADiagnostic.Status := csInvalidRequest;
    ADiagnostic.Message := 'Model and revision identifiers are required';
    Exit;
  end;
  try
    ValidateOptions(AOptions);
  except
    on LException: Exception do
    begin
      ADiagnostic.Status := csInvalidRequest;
      ADiagnostic.Message := LException.Message;
      Exit;
    end;
  end;
  if AHasPrior then
  begin
    try
      ValidateSnapshot(APrior);
      if not ReferenceMatches(APrior) then
      begin
        raise EReadError.Create('Prior context reference digest is invalid');
      end;
    except
      on LException: Exception do
      begin
        ADiagnostic.Status := csInvalidSnapshot;
        ADiagnostic.Message := LException.Message;
        Exit;
      end;
    end;
    if (APrior.ModelId <> APrior.Graph.ModelId) or
      (APrior.Revision <> APrior.Graph.Revision) then
    begin
      ADiagnostic.Status := csInvalidSnapshot;
      ADiagnostic.Message := 'Prior graph does not match its snapshot revision';
      Exit;
    end;
    ASnapshot.Frames := Copy(APrior.Frames);
    ASnapshot.ParentReference := APrior.Reference;
    ADiagnostic.Rebound := (APrior.ModelId <> AReader.ModelId) or
      (APrior.Revision <> AReader.Revision);
  end;
  if Length(ASnapshot.Frames) > MaximumContextFrames - 2 then
  begin
    ADiagnostic.Status := csFrameLimit;
    ADiagnostic.Message := 'Context frame limit reached';
    ASnapshot := Default(TContextSnapshot);
    Exit;
  end;
  LSameRevision := AHasPrior and not ADiagnostic.Rebound;
  try
    if Assigned(AGenerator) and
        AGenerator.Matches(AReader.ModelId, AReader.Revision) then
    begin
      { ContinueGraph normally adds the preceding output graph itself. An
        independent generator instead receives the complete ordered frame
        history so repeated calls preserve the same conversational evidence. }
      LHistory := HistorySpans(ASnapshot.Frames, False);
      LGraph := AGenerator.Generate(AReader, APrompt, LHistory, AOptions,
        APolicy, ATrace);
    end
    else if LSameRevision then
    begin
      LHistory := HistorySpans(ASnapshot.Frames, True);
      LGraph := ContinueGraphWithStopping(AReader, APrompt, LHistory,
        AOptions, APrior.Graph, APolicy, ATrace);
    end
    else
    begin
      LHistory := HistorySpans(ASnapshot.Frames, False);
      LGraph := GenerateWithStopping(AReader, APrompt, LHistory, AOptions,
        APolicy, ATrace);
    end;
  except
    on LException: ERangeError do
    begin
      ADiagnostic.Status := csTooLarge;
      ADiagnostic.Message := LException.Message;
      ASnapshot := Default(TContextSnapshot);
      Exit;
    end;
    on LException: EArgumentException do
    begin
      ADiagnostic.Status := csInvalidRequest;
      ADiagnostic.Message := LException.Message;
      ASnapshot := Default(TContextSnapshot);
      Exit;
    end;
    on LException: Exception do
    begin
      ADiagnostic.Status := csUnavailable;
      ADiagnostic.Message := LException.Message;
      ASnapshot := Default(TContextSnapshot);
      Exit;
    end;
  end;
  if (LGraph.ModelId <> AReader.ModelId) or
      (LGraph.Revision <> AReader.Revision) then
  begin
    ADiagnostic.Status := csIncompatible;
    ADiagnostic.Message := 'Generated graph does not belong to the target model revision';
    ASnapshot := Default(TContextSnapshot);
    Exit;
  end;
  if not LGraph.HasCandidate then
  begin
    SetGenerationFailure(APrior, LGraph, ADiagnostic);
    ADiagnostic.Message := 'Generation produced no candidate';
    ASnapshot := Default(TContextSnapshot);
    Exit;
  end;
  try
    AppendFrame(ASnapshot.Frames, caCaller, APrompt, AReader.ModelId,
      AReader.Revision, False, False, grNoEvidence);
    AppendFrame(ASnapshot.Frames, caMuse, LGraph.Output, AReader.ModelId,
      AReader.Revision, True, LGraph.HasCandidate, LGraph.Reason);
    ASnapshot.Version := ContextSnapshotVersion;
    ASnapshot.ModelId := AReader.ModelId;
    ASnapshot.Revision := AReader.Revision;
    ASnapshot.Graph := CopyReplyGraph(LGraph);
    ASnapshot.Options := AOptions;
    ASnapshot.Options.BaselineStopping := False;
    ASnapshot.Reference := SnapshotReference(ASnapshot);
    ValidateSnapshot(ASnapshot);
    EncodeContextSnapshot(ASnapshot);
  except
    on LException: ERangeError do
    begin
      ADiagnostic.Status := csTooLarge;
      ADiagnostic.Message := LException.Message;
      ASnapshot := Default(TContextSnapshot);
      Exit;
    end;
    on LException: EReadError do
    begin
      ADiagnostic.Status := csInvalidSnapshot;
      ADiagnostic.Message := LException.Message;
      ASnapshot := Default(TContextSnapshot);
      Exit;
    end;
    on LException: EArgumentException do
    begin
      ADiagnostic.Status := csInvalidSnapshot;
      ADiagnostic.Message := LException.Message;
      ASnapshot := Default(TContextSnapshot);
      Exit;
    end;
    on LException: EConvertError do
    begin
      ADiagnostic.Status := csInvalidSnapshot;
      ADiagnostic.Message := LException.Message;
      ASnapshot := Default(TContextSnapshot);
      Exit;
    end;
  end;
  ADiagnostic.Status := csReady;
  ADiagnostic.Message := '';
  ADiagnostic.GenerationReason := LGraph.Reason;
  ADiagnostic.Generation := LGraph.Diagnostics;
  Result := True;
end;

function StartContext(const AReader: TMuseReader; const APrompt: RawByteString;
  const AOptions: TGenerationOptions; out ASnapshot: TContextSnapshot;
  out ADiagnostic: TContextDiagnostic): Boolean;
var
  LTrace: TStopTrace;
begin
  Result := StartContextWithStopping(AReader, APrompt, AOptions,
    DefaultGenerationPolicy(AReader, AOptions), ASnapshot, ADiagnostic, LTrace);
end;

function StartContextWithStopping(const AReader: TMuseReader;
  const APrompt: RawByteString; const AOptions: TGenerationOptions;
  const APolicy: TStopPolicy; out ASnapshot: TContextSnapshot;
  out ADiagnostic: TContextDiagnostic; out ATrace: TStopTrace): Boolean;
var
  LEmpty: TContextSnapshot;
begin
  LEmpty := Default(TContextSnapshot);
  Result := GeneratedContext(AReader, APrompt, AOptions, LEmpty, False,
    APolicy, nil, ASnapshot, ADiagnostic, ATrace);
end;

function ContinueContext(const AReader: TMuseReader;
  const APrompt: RawByteString; const AOptions: TGenerationOptions;
  const APrior: TContextSnapshot; out ASnapshot: TContextSnapshot;
  out ADiagnostic: TContextDiagnostic): Boolean;
var
  LTrace: TStopTrace;
begin
  Result := ContinueContextWithStopping(AReader, APrompt, AOptions, APrior,
    DefaultGenerationPolicy(AReader, AOptions), ASnapshot, ADiagnostic, LTrace);
end;

function ContinueContextWithStopping(const AReader: TMuseReader;
  const APrompt: RawByteString; const AOptions: TGenerationOptions;
  const APrior: TContextSnapshot; const APolicy: TStopPolicy;
  out ASnapshot: TContextSnapshot; out ADiagnostic: TContextDiagnostic;
  out ATrace: TStopTrace): Boolean;
begin
  if APrior.Reference = '' then
  begin
    ATrace := Default(TStopTrace);
    ASnapshot := Default(TContextSnapshot);
    ADiagnostic := Default(TContextDiagnostic);
    ADiagnostic.Status := csMissing;
    ADiagnostic.Message := 'Prior graph reference is missing';
    Exit(False);
  end;
  Result := GeneratedContext(AReader, APrompt, AOptions, APrior, True,
    APolicy, nil, ASnapshot, ADiagnostic, ATrace);
end;

function StartContextWithGenerator(const AReader: TMuseReader;
  const APrompt: RawByteString; const AOptions: TGenerationOptions;
  const AGenerator: IMuseContextGenerator; out ASnapshot: TContextSnapshot;
  out ADiagnostic: TContextDiagnostic): Boolean;
var
  LEmpty: TContextSnapshot;
  LTrace: TStopTrace;
begin
  LEmpty := Default(TContextSnapshot);
  Result := GeneratedContext(AReader, APrompt, AOptions, LEmpty, False,
    DefaultGenerationPolicy(AReader, AOptions), AGenerator, ASnapshot,
    ADiagnostic, LTrace);
end;

function ContinueContextWithGenerator(const AReader: TMuseReader;
  const APrompt: RawByteString; const AOptions: TGenerationOptions;
  const APrior: TContextSnapshot; const AGenerator: IMuseContextGenerator;
  out ASnapshot: TContextSnapshot;
  out ADiagnostic: TContextDiagnostic): Boolean;
var
  LTrace: TStopTrace;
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
    DefaultGenerationPolicy(AReader, AOptions), AGenerator, ASnapshot,
    ADiagnostic, LTrace);
end;

function ContinueContextReference(const AReader: TMuseReader;
  const APrompt: RawByteString; const AOptions: TGenerationOptions;
  const AStore: TContextStore; const AReference: String;
  out ASnapshot: TContextSnapshot;
  out ADiagnostic: TContextDiagnostic): Boolean;
var
  LTrace: TStopTrace;
begin
  Result := ContinueContextReferenceWithStopping(AReader, APrompt, AOptions,
    AStore, AReference, DefaultGenerationPolicy(AReader, AOptions),
    ASnapshot, ADiagnostic, LTrace);
end;

function ContinueContextReferenceWithStopping(const AReader: TMuseReader;
  const APrompt: RawByteString; const AOptions: TGenerationOptions;
  const AStore: TContextStore; const AReference: String;
  const APolicy: TStopPolicy; out ASnapshot: TContextSnapshot;
  out ADiagnostic: TContextDiagnostic; out ATrace: TStopTrace): Boolean;
var
  LPrior: TContextSnapshot;
begin
  ATrace := Default(TStopTrace);
  ASnapshot := Default(TContextSnapshot);
  ADiagnostic := Default(TContextDiagnostic);
  if (AStore = nil) or (AReference = '') or
      not AStore.Get(AReference, LPrior) then
  begin
    ADiagnostic.Status := csMissing;
    ADiagnostic.RetryReference := '';
    ADiagnostic.Message := 'Prior graph reference was not found';
    Exit(False);
  end;
  Result := ContinueContextWithStopping(AReader, APrompt, AOptions, LPrior,
    APolicy, ASnapshot, ADiagnostic, ATrace);
end;

function RebindContext(const AReader: TMuseReader;
  const AOptions: TGenerationOptions; const APrior: TContextSnapshot;
  out ASnapshot: TContextSnapshot;
  out ADiagnostic: TContextDiagnostic): Boolean;
begin
  Result := RebindContextWithGenerator(AReader, AOptions, APrior, nil,
    ASnapshot, ADiagnostic);
end;

function RebindContextWithGenerator(const AReader: TMuseReader;
  const AOptions: TGenerationOptions; const APrior: TContextSnapshot;
  const AGenerator: IMuseContextGenerator;
  out ASnapshot: TContextSnapshot;
  out ADiagnostic: TContextDiagnostic): Boolean;
var
  LGraph: TReplyGraph;
  LHistory: TMuseSpans;
  LIndex: Integer;
  LPrompt: RawByteString;
  LTrace: TStopTrace;
begin
  Result := False;
  ASnapshot := Default(TContextSnapshot);
  ADiagnostic := Default(TContextDiagnostic);
  ADiagnostic.RetryReference := APrior.Reference;
  if AReader = nil then
  begin
    ADiagnostic.Status := csInvalidRequest;
    ADiagnostic.Message := 'A model reader is required';
    Exit;
  end;
  if APrior.Reference = '' then
  begin
    ADiagnostic.Status := csMissing;
    ADiagnostic.Message := 'A reader and prior graph reference are required';
    Exit;
  end;
  if (AReader.ModelId = '') or (AReader.Revision = '') then
  begin
    ADiagnostic.Status := csInvalidRequest;
    ADiagnostic.Message := 'Model and revision identifiers are required';
    Exit;
  end;
  try
    ValidateOptions(AOptions);
  except
    on LException: Exception do
    begin
      ADiagnostic.Status := csInvalidRequest;
      ADiagnostic.Message := LException.Message;
      Exit;
    end;
  end;
  try
    ValidateSnapshot(APrior);
    if not ReferenceMatches(APrior) then
    begin
      raise EReadError.Create('Prior context reference digest is invalid');
    end;
  except
    on LException: Exception do
    begin
      ADiagnostic.Status := csInvalidSnapshot;
      ADiagnostic.Message := LException.Message;
      Exit;
    end;
  end;
  ADiagnostic.Rebound := (APrior.ModelId <> AReader.ModelId) or
    (APrior.Revision <> AReader.Revision);
  SetLength(LHistory, Length(APrior.Frames) - 2);
  for LIndex := 0 to High(LHistory) do
  begin
    LHistory[LIndex] := APrior.Frames[LIndex].Bytes;
  end;
  LPrompt := APrior.Frames[Length(APrior.Frames) - 2].Bytes;
  try
    if Assigned(AGenerator) and
        AGenerator.Matches(AReader.ModelId, AReader.Revision) then
    begin
      LGraph := AGenerator.Generate(AReader, LPrompt, LHistory, AOptions,
        DefaultGenerationPolicy(AReader, AOptions), LTrace);
    end
    else
    begin
      LGraph := Generate(AReader, LPrompt, LHistory, AOptions);
    end;
  except
    on LException: ERangeError do
    begin
      ADiagnostic.Status := csTooLarge;
      ADiagnostic.Message := LException.Message;
      Exit;
    end;
    on LException: EArgumentException do
    begin
      ADiagnostic.Status := csInvalidRequest;
      ADiagnostic.Message := LException.Message;
      Exit;
    end;
    on LException: Exception do
    begin
      ADiagnostic.Status := csUnavailable;
      ADiagnostic.Message := LException.Message;
      Exit;
    end;
  end;
  if (not LGraph.HasCandidate and (LGraph.Reason <> grNoEvidence)) or
    (LGraph.Reason in [grUnavailable, grIncompatible]) or
    (LGraph.Diagnostics.ReadStatus in [rsDamaged, rsIncompatible]) then
  begin
    SetGenerationFailure(APrior, LGraph, ADiagnostic);
    ADiagnostic.Message := 'Target revision could not rebind the context';
    Exit;
  end;
  if not LGraph.HasCandidate or
    (LGraph.Output <> APrior.Frames[High(APrior.Frames)].Bytes) then
  begin
    LGraph.Nodes := nil;
    LGraph.ActiveClouds := nil;
    LGraph.CloudReads := 0;
    LGraph.CloudLimited := False;
    LGraph.Output := APrior.Frames[High(APrior.Frames)].Bytes;
    LGraph.Reason := grNoEvidence;
    LGraph.HasCandidate := True;
    LGraph.Uncertainty := 1.0;
    LGraph.Rounds := 0;
    LGraph.Reopened := 0;
    LGraph.Reads := 0;
    LGraph.Unresolved := 0;
    LGraph.Diagnostics := Default(TGenerationDiagnostics);
    ADiagnostic.NeutralRebind := True;
    ADiagnostic.Message := 'Target revision rebound with neutral graph state';
  end;
  try
    ASnapshot := CopyContextSnapshot(APrior);
    ASnapshot.Version := ContextSnapshotVersion;
    ASnapshot.ParentReference := APrior.Reference;
    ASnapshot.ModelId := AReader.ModelId;
    ASnapshot.Revision := AReader.Revision;
    ASnapshot.Graph := CopyReplyGraph(LGraph);
    ASnapshot.Options := AOptions;
    ASnapshot.Options.BaselineStopping := False;
    ASnapshot.NeutralRebind := ADiagnostic.NeutralRebind;
    ASnapshot.Reference := '';
    ASnapshot.Reference := SnapshotReference(ASnapshot);
    ValidateSnapshot(ASnapshot);
    EncodeContextSnapshot(ASnapshot);
  except
    on LException: ERangeError do
    begin
      ASnapshot := Default(TContextSnapshot);
      ADiagnostic.Status := csTooLarge;
      ADiagnostic.Message := LException.Message;
      Exit;
    end;
    on LException: EReadError do
    begin
      ASnapshot := Default(TContextSnapshot);
      ADiagnostic.Status := csInvalidSnapshot;
      ADiagnostic.Message := LException.Message;
      Exit;
    end;
    on LException: EArgumentException do
    begin
      ASnapshot := Default(TContextSnapshot);
      ADiagnostic.Status := csInvalidSnapshot;
      ADiagnostic.Message := LException.Message;
      Exit;
    end;
    on LException: EConvertError do
    begin
      ASnapshot := Default(TContextSnapshot);
      ADiagnostic.Status := csInvalidSnapshot;
      ADiagnostic.Message := LException.Message;
      Exit;
    end;
  end;
  ADiagnostic.Status := csReady;
  ADiagnostic.GenerationReason := LGraph.Reason;
  ADiagnostic.Generation := LGraph.Diagnostics;
  Result := True;
end;

function MigrateContextSnapshot(const ASource: TContextSnapshot;
  out AMigrated: TContextSnapshot;
  out ADiagnostic: TContextDiagnostic): Boolean;
var
  LVersion: Integer;
begin
  Result := False;
  AMigrated := Default(TContextSnapshot);
  ADiagnostic := Default(TContextDiagnostic);
  ADiagnostic.RetryReference := ASource.Reference;
  if ASource.Reference = '' then
  begin
    ADiagnostic.Status := csMissing;
    ADiagnostic.Message := 'Source context reference is missing';
    Exit;
  end;
  try
    ValidateSnapshot(ASource);
    if not ReferenceMatches(ASource) then
    begin
      raise EReadError.Create('Source context reference digest is invalid');
    end;
    LVersion := EffectiveSnapshotVersion(ASource);
  except
    on LException: Exception do
    begin
      ADiagnostic.Status := csInvalidSnapshot;
      ADiagnostic.Message := LException.Message;
      Exit;
    end;
  end;
  try
    AMigrated := CopyContextSnapshot(ASource);
    AMigrated.Version := ContextSnapshotVersion;
    if LVersion < ContextSnapshotVersion then
    begin
      AMigrated.ParentReference := ASource.Reference;
      AMigrated.Reference := '';
      AMigrated.Reference := SnapshotReference(AMigrated);
    end;
    ValidateSnapshot(AMigrated);
    EncodeContextSnapshot(AMigrated);
  except
    on LException: ERangeError do
    begin
      AMigrated := Default(TContextSnapshot);
      ADiagnostic.Status := csTooLarge;
      ADiagnostic.Message := LException.Message;
      Exit;
    end;
    on LException: EReadError do
    begin
      AMigrated := Default(TContextSnapshot);
      ADiagnostic.Status := csInvalidSnapshot;
      ADiagnostic.Message := LException.Message;
      Exit;
    end;
    on LException: EArgumentException do
    begin
      AMigrated := Default(TContextSnapshot);
      ADiagnostic.Status := csInvalidSnapshot;
      ADiagnostic.Message := LException.Message;
      Exit;
    end;
    on LException: EConvertError do
    begin
      AMigrated := Default(TContextSnapshot);
      ADiagnostic.Status := csInvalidSnapshot;
      ADiagnostic.Message := LException.Message;
      Exit;
    end;
  end;
  ADiagnostic.Status := csReady;
  ADiagnostic.NeutralRebind := AMigrated.NeutralRebind;
  ADiagnostic.GenerationReason := AMigrated.Graph.Reason;
  ADiagnostic.Generation := AMigrated.Graph.Diagnostics;
  Result := True;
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
  AWriter.PutByte(Ord(AGraph.Diagnostics.SearchLimited));
  AWriter.PutByte(Ord(AGraph.Diagnostics.LookupLimited));
  AWriter.PutByte(Ord(AGraph.Diagnostics.LookupUnavailable));
  AWriter.PutInteger(Ord(AGraph.Diagnostics.ReadStatus));
  AWriter.PutInteger(Ord(AGraph.Diagnostics.Budget));
end;

function GetGraph(var AReader: TContextReader): TReplyGraph;
var
  LCount: Integer;
  LDomainCount: Integer;
  LIndex: Integer;
  LReason: Integer;
  LStatus: Integer;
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
    Result.Nodes[LIndex].Open := AReader.GetBoolean;
  end;
  Result.Output := AReader.GetRaw;
  LReason := AReader.GetInteger;
  if (LReason < Ord(Low(TGenerationReason))) or
      (LReason > Ord(High(TGenerationReason))) then
  begin
    raise EReadError.Create('Context generation reason is invalid');
  end;
  Result.Reason := TGenerationReason(LReason);
  Result.HasCandidate := AReader.GetBoolean;
  Result.Uncertainty := AReader.GetDouble;
  Result.Rounds := AReader.GetInteger;
  Result.Reopened := AReader.GetInteger;
  Result.Reads := AReader.GetInteger;
  Result.Unresolved := AReader.GetInteger;
  Result.Diagnostics.SearchLimited := AReader.GetBoolean;
  Result.Diagnostics.LookupLimited := AReader.GetBoolean;
  Result.Diagnostics.LookupUnavailable := AReader.GetBoolean;
  LStatus := AReader.GetInteger;
  if (LStatus < Ord(Low(TReadStatus))) or
    (LStatus > Ord(High(TReadStatus))) then
  begin
    raise EReadError.Create('Context graph read status is invalid');
  end;
  Result.Diagnostics.ReadStatus := TReadStatus(LStatus);
  LStatus := AReader.GetInteger;
  if (LStatus < Ord(Low(TGenerationBudget))) or
    (LStatus > Ord(High(TGenerationBudget))) then
  begin
    raise EReadError.Create('Context graph budget is invalid');
  end;
  Result.Diagnostics.Budget := TGenerationBudget(LStatus);
end;

procedure ValidateGraph(const AGraph: TReplyGraph;
  const AAllowNeutral: Boolean = False);
var
  LDepIndex: Integer;
  LIndex: Integer;
  LOpen: Integer;
  LPosition: Integer;
  LNode: TReplyNode;
  LSpan: RawByteString;
  LAllowed: Boolean;
begin
  if IsNan(AGraph.Uncertainty) or IsInfinite(AGraph.Uncertainty) or
    (AGraph.Uncertainty < 0) or (AGraph.Uncertainty > 1) or not AGraph.HasCandidate or
    (AGraph.Rounds < 0) or (AGraph.Reopened < 0) or (AGraph.Reads < 0) or
    (AGraph.Unresolved < 0) or (AGraph.CloudReads < 0) then
  begin
    raise EReadError.Create('Context graph summary is invalid');
  end;
  if Length(AGraph.ActiveClouds) > MaximumContextActiveClouds then
  begin
    raise EReadError.Create('Context active cloud count is invalid');
  end;
  for LIndex := 0 to High(AGraph.ActiveClouds) do
  begin
    if AGraph.ActiveClouds[LIndex] = 0 then
    begin
      raise EReadError.Create('Context active cloud identifier is invalid');
    end;
  end;
  LOpen := 0;
  LPosition := 0;
  if (Length(AGraph.Nodes) = 0) and not AAllowNeutral then
  begin
    raise EReadError.Create('Context graph has no assignments');
  end;
  for LIndex := 0 to High(AGraph.Nodes) do
  begin
    if (AGraph.Nodes[LIndex].Parent < -1) or
      (AGraph.Nodes[LIndex].Parent >= LIndex) or
      IsNan(AGraph.Nodes[LIndex].Strength) or
      IsInfinite(AGraph.Nodes[LIndex].Strength) or
      (AGraph.Nodes[LIndex].Strength < 0) or (AGraph.Nodes[LIndex].Strength > 1) or
      IsNan(AGraph.Nodes[LIndex].StopChance) or
      IsInfinite(AGraph.Nodes[LIndex].StopChance) or
      (AGraph.Nodes[LIndex].StopChance < 0.0) or
      (AGraph.Nodes[LIndex].StopChance > 1.0) then
    begin
      raise EReadError.Create('Context graph node is invalid');
    end;
    LNode := AGraph.Nodes[LIndex];
    if Length(LNode.CloudDependencies) > MaximumContextCloudDependencies then
    begin
      raise EReadError.Create('Context cloud dependency count is invalid');
    end;
    for LDepIndex := 0 to High(LNode.CloudDependencies) do
    begin
      if LNode.CloudDependencies[LDepIndex] = 0 then
      begin
        raise EReadError.Create('Context cloud dependency identifier is invalid');
      end;
    end;
    if LNode.Open then
    begin
      if LNode.Value <> '' then
      begin
        raise EReadError.Create('Open context node cannot carry a selected value');
      end;
      Inc(LOpen);
      Continue;
    end;
    LAllowed := False;
    for LSpan in LNode.Domain do
    begin
      if LSpan = LNode.Value then
      begin
        LAllowed := True;
        Break;
      end;
    end;
    if not LAllowed or (Length(LNode.Value) > Length(AGraph.Output) - LPosition) or
      (Copy(AGraph.Output, LPosition + 1, Length(LNode.Value)) <> LNode.Value) then
    begin
      raise EReadError.Create('Context assignment disagrees with domain or output');
    end;
    Inc(LPosition, Length(LNode.Value));
  end;
  if (LOpen <> AGraph.Unresolved) or ((LOpen > 0) and (AGraph.Reason = grComplete)) or
    ((Length(AGraph.Nodes) > 0) and (LPosition <> Length(AGraph.Output))) then
  begin
    raise EReadError.Create('Context assignments disagree with graph summary');
  end;
end;

procedure ValidateSnapshot(const ASnapshot: TContextSnapshot);
begin
  if (ASnapshot.Version <> 0) and
    ((ASnapshot.Version < MinimumContextSnapshotVersion) or
    (ASnapshot.Version > ContextSnapshotVersion)) then
  begin
    raise EReadError.Create('Context snapshot version is unsupported');
  end;
  if (ASnapshot.Version = MinimumContextSnapshotVersion) and
    HasCloudState(ASnapshot) then
  begin
    raise EReadError.Create(
      'Version 3 context snapshot cannot contain cloud state');
  end;
  if (ASnapshot.Version = 4) and
    (ASnapshot.Options.CloudLookup.UseScoring <>
    ASnapshot.Options.CloudLookup.Enabled) then
  begin
    raise EReadError.Create(
      'Version 4 context snapshot cannot encode independent UseScoring state');
  end;
  if not ValidReference(ASnapshot.ParentReference, True) then
  begin
    raise EReadError.Create('Context parent reference is invalid');
  end;
  if (ASnapshot.ModelId = '') or (ASnapshot.Revision = '') then
  begin
    raise EReadError.Create('Context model and revision are required');
  end;
  if not ValidFrameSequence(ASnapshot.Frames) then
  begin
    raise EReadError.Create('Context frame sequence is invalid');
  end;
  if (ASnapshot.ModelId <> ASnapshot.Graph.ModelId) or
    (ASnapshot.Revision <> ASnapshot.Graph.Revision) then
  begin
    raise EReadError.Create('Context snapshot and graph revisions differ');
  end;
  if ASnapshot.Graph.Output <>
    ASnapshot.Frames[High(ASnapshot.Frames)].Bytes then
  begin
    raise EReadError.Create('Context graph output and final frame differ');
  end;
  if ASnapshot.NeutralRebind and
    ((ASnapshot.ParentReference = '') or
    (Length(ASnapshot.Graph.Nodes) <> 0) or
    (Length(ASnapshot.Graph.ActiveClouds) <> 0)) then
  begin
    raise EReadError.Create('Neutral context rebind is invalid');
  end;
  ValidateGraph(ASnapshot.Graph, ASnapshot.NeutralRebind);
  ValidateOptions(ASnapshot.Options);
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

procedure ValidateOptions(const AOptions: TGenerationOptions);
begin
  if (AOptions.MaxRounds < 1) or (AOptions.MaxBytes < 0) or
    (AOptions.MaxBacktracks < 0) or (AOptions.Lookup.Probes < 0) or
    (AOptions.Lookup.Islands < 0) or (AOptions.Lookup.Links < 0) or
    (AOptions.Lookup.Depth < 0) or (AOptions.CloudLookup.Probes < 0) or
    (AOptions.CloudLookup.Clouds < 0) or
    (AOptions.CloudLookup.Transitions < 0) or
    (AOptions.CloudLookup.MaxActiveStates < 0) then
  begin
    raise EReadError.Create('Context generation options are invalid');
  end;
end;

procedure PutCloudState(var AWriter: TContextWriter;
  const ASnapshot: TContextSnapshot; const AVersion: Integer);
var
  LCloudId: Cardinal;
  LIndex: Integer;
begin
  for LIndex := 0 to High(ASnapshot.Graph.Nodes) do
  begin
    AWriter.PutCardinal(ASnapshot.Graph.Nodes[LIndex].CloudId);
    AWriter.PutCardinal(ASnapshot.Graph.Nodes[LIndex].PriorCloudId);
    AWriter.PutInteger(Length(ASnapshot.Graph.Nodes[LIndex].CloudDependencies));
    for LCloudId in ASnapshot.Graph.Nodes[LIndex].CloudDependencies do
    begin
      AWriter.PutCardinal(LCloudId);
    end;
  end;
  AWriter.PutInteger(Length(ASnapshot.Graph.ActiveClouds));
  for LCloudId in ASnapshot.Graph.ActiveClouds do
  begin
    AWriter.PutCardinal(LCloudId);
  end;
  AWriter.PutInteger(ASnapshot.Graph.CloudReads);
  AWriter.PutByte(Ord(ASnapshot.Graph.CloudLimited));
  AWriter.PutByte(Ord(ASnapshot.Options.CloudLookup.Enabled));
  AWriter.PutInteger(ASnapshot.Options.CloudLookup.Probes);
  AWriter.PutInteger(ASnapshot.Options.CloudLookup.Clouds);
  AWriter.PutInteger(ASnapshot.Options.CloudLookup.Transitions);
  AWriter.PutInteger(ASnapshot.Options.CloudLookup.MaxActiveStates);
  AWriter.PutByte(Ord(ASnapshot.Options.CloudLookup.UseSpatialBias));
  AWriter.PutByte(Ord(ASnapshot.Options.CloudLookup.UseInCollapse));
  AWriter.PutCardinal(ASnapshot.Options.CloudMask.FromCloudId);
  AWriter.PutCardinal(ASnapshot.Options.CloudMask.ConditionCloudId);
  AWriter.PutCardinal(ASnapshot.Options.CloudMask.ToCloudId);
  if AVersion >= 5 then
  begin
    AWriter.PutByte(Ord(ASnapshot.Options.CloudLookup.UseScoring));
  end;
end;

procedure GetCloudState(var AReader: TContextReader;
  var ASnapshot: TContextSnapshot; const AVersion: Integer);
var
  LCount: Integer;
  LDepIndex: Integer;
  LIndex: Integer;
begin
  for LIndex := 0 to High(ASnapshot.Graph.Nodes) do
  begin
    ASnapshot.Graph.Nodes[LIndex].CloudId := AReader.GetCardinal;
    ASnapshot.Graph.Nodes[LIndex].PriorCloudId := AReader.GetCardinal;
    LCount := AReader.GetInteger;
    if (LCount < 0) or (LCount > MaximumContextCloudDependencies) then
    begin
      raise EReadError.Create('Context cloud dependency count is invalid');
    end;
    SetLength(ASnapshot.Graph.Nodes[LIndex].CloudDependencies, LCount);
    for LDepIndex := 0 to LCount - 1 do
    begin
      ASnapshot.Graph.Nodes[LIndex].CloudDependencies[LDepIndex] :=
        AReader.GetCardinal;
    end;
  end;
  LCount := AReader.GetInteger;
  if (LCount < 0) or (LCount > MaximumContextActiveClouds) then
  begin
    raise EReadError.Create('Context active cloud count is invalid');
  end;
  SetLength(ASnapshot.Graph.ActiveClouds, LCount);
  for LIndex := 0 to LCount - 1 do
  begin
    ASnapshot.Graph.ActiveClouds[LIndex] := AReader.GetCardinal;
  end;
  ASnapshot.Graph.CloudReads := AReader.GetInteger;
  ASnapshot.Graph.CloudLimited := AReader.GetBoolean;
  ASnapshot.Options.CloudLookup.Enabled := AReader.GetBoolean;
  ASnapshot.Options.CloudLookup.Probes := AReader.GetInteger;
  ASnapshot.Options.CloudLookup.Clouds := AReader.GetInteger;
  ASnapshot.Options.CloudLookup.Transitions := AReader.GetInteger;
  ASnapshot.Options.CloudLookup.MaxActiveStates := AReader.GetInteger;
  ASnapshot.Options.CloudLookup.UseSpatialBias := AReader.GetBoolean;
  ASnapshot.Options.CloudLookup.UseInCollapse := AReader.GetBoolean;
  ASnapshot.Options.CloudMask.FromCloudId := AReader.GetCardinal;
  ASnapshot.Options.CloudMask.ConditionCloudId := AReader.GetCardinal;
  ASnapshot.Options.CloudMask.ToCloudId := AReader.GetCardinal;
  if AVersion >= 5 then
  begin
    ASnapshot.Options.CloudLookup.UseScoring := AReader.GetBoolean;
  end
  else
  begin
    ASnapshot.Options.CloudLookup.UseScoring :=
      ASnapshot.Options.CloudLookup.Enabled;
  end;
end;

function EncodeContextSnapshotVersion(const ASnapshot: TContextSnapshot;
  const AVersion: Integer): TBytes;
var
  LFrame: TContextFrame;
  LIndex: Integer;
  LWriter: TContextWriter;
begin
  if (AVersion < MinimumContextSnapshotVersion) or
    (AVersion > ContextSnapshotVersion) then
  begin
    raise EReadError.Create('Context snapshot version is unsupported');
  end;
  if (AVersion = MinimumContextSnapshotVersion) and
    HasCloudState(ASnapshot) then
  begin
    raise EReadError.Create(
      'Version 3 context snapshot cannot encode cloud state');
  end;
  if (AVersion = 4) and
    (ASnapshot.Options.CloudLookup.UseScoring <>
    ASnapshot.Options.CloudLookup.Enabled) then
  begin
    raise EReadError.Create(
      'Version 4 context snapshot cannot encode independent UseScoring state');
  end;
  LWriter := Default(TContextWriter);
  for LIndex := 0 to High(CContextMagic) do
  begin
    LWriter.PutByte(CContextMagic[LIndex]);
  end;
  LWriter.PutInteger(AVersion);
  LWriter.PutString(ASnapshot.Reference);
  LWriter.PutString(ASnapshot.ParentReference);
  LWriter.PutString(ASnapshot.ModelId);
  LWriter.PutString(ASnapshot.Revision);
  LWriter.PutInteger(Length(ASnapshot.Frames));
  for LFrame in ASnapshot.Frames do
  begin
    LWriter.PutQWord(LFrame.TurnId);
    LWriter.PutByte(Ord(LFrame.Author));
    LWriter.PutRaw(LFrame.Bytes);
    LWriter.PutString(LFrame.ModelId);
    LWriter.PutString(LFrame.Revision);
    LWriter.PutByte(Ord(LFrame.HasOutcome));
    LWriter.PutByte(Ord(LFrame.HasCandidate));
    LWriter.PutInteger(Ord(LFrame.Reason));
  end;
  PutGraph(LWriter, ASnapshot.Graph);
  PutOptions(LWriter, ASnapshot.Options);
  LWriter.PutByte(Ord(ASnapshot.NeutralRebind));
  if AVersion >= 4 then
  begin
    PutCloudState(LWriter, ASnapshot, AVersion);
  end;
  Result := LWriter.Finish;
end;

function EncodeContextSnapshot(const ASnapshot: TContextSnapshot): TBytes;
begin
  Result := EncodeContextSnapshotVersion(ASnapshot,
    EffectiveSnapshotVersion(ASnapshot));
end;

function DecodeContextSnapshot(const ABytes: TBytes;
  out ASnapshot: TContextSnapshot; out AError: String): Boolean;
var
  LAuthor: Byte;
  LCount: Integer;
  LIndex: Integer;
  LReason: Integer;
  LReader: TContextReader;
  LVersion: Integer;
  LExpectedReference: String;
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
    LVersion := LReader.GetInteger;
    if (LVersion < MinimumContextSnapshotVersion) or
      (LVersion > ContextSnapshotVersion) then
    begin
      raise EReadError.Create('Context snapshot version is unsupported');
    end;
    ASnapshot.Version := LVersion;
    ASnapshot.Reference := LReader.GetString;
    ASnapshot.ParentReference := LReader.GetString;
    if not ValidReference(ASnapshot.Reference, False) or
      not ValidReference(ASnapshot.ParentReference, True) then
    begin
      raise EReadError.Create('Context reference format is invalid');
    end;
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
      ASnapshot.Frames[LIndex].TurnId := LReader.GetQWord;
      LAuthor := LReader.GetByte;
      if LAuthor > Ord(High(TContextAuthor)) then
      begin
        raise EReadError.Create('Context frame author is invalid');
      end;
      ASnapshot.Frames[LIndex].Author := TContextAuthor(LAuthor);
      ASnapshot.Frames[LIndex].Bytes := LReader.GetRaw;
      ASnapshot.Frames[LIndex].ModelId := LReader.GetString;
      ASnapshot.Frames[LIndex].Revision := LReader.GetString;
      ASnapshot.Frames[LIndex].HasOutcome := LReader.GetBoolean;
      ASnapshot.Frames[LIndex].HasCandidate := LReader.GetBoolean;
      LReason := LReader.GetInteger;
      if (LReason < Ord(Low(TGenerationReason))) or
        (LReason > Ord(High(TGenerationReason))) then
      begin
        raise EReadError.Create('Context frame reason is invalid');
      end;
      ASnapshot.Frames[LIndex].Reason := TGenerationReason(LReason);
    end;
    ASnapshot.Graph := GetGraph(LReader);
    ASnapshot.Options := GetOptions(LReader);
    ASnapshot.NeutralRebind := LReader.GetBoolean;
    if LVersion >= 4 then
    begin
      GetCloudState(LReader, ASnapshot, LVersion);
    end;
    ValidateSnapshot(ASnapshot);
    if LReader.Position <> Length(ABytes) then
    begin
      raise EReadError.Create('Context snapshot has trailing bytes');
    end;
    LExpectedReference := SnapshotReferenceVersion(ASnapshot, LVersion);
    if ASnapshot.Reference <> LExpectedReference then
    begin
      raise EReadError.Create('Context snapshot reference digest is invalid');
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

function SnapshotReferenceVersion(const ASnapshot: TContextSnapshot;
  const AVersion: Integer): String;
var
  LBytes: TBytes;
  LCanonical: TContextSnapshot;
  LDigest: AnsiString;
begin
  LCanonical := CopyContextSnapshot(ASnapshot);
  LCanonical.Version := AVersion;
  LCanonical.Reference := '';
  LBytes := EncodeContextSnapshotVersion(LCanonical, AVersion);
  TSHA256.DigestHexa(LBytes, LDigest);
  Result := 'ctx-' + LowerCase(LDigest);
end;

function SnapshotReference(const ASnapshot: TContextSnapshot): String;
begin
  Result := SnapshotReferenceVersion(ASnapshot, ContextSnapshotVersion);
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
  LVersion: Integer;
begin
  LCandidate := CopyContextSnapshot(ASnapshot);
  ValidateSnapshot(LCandidate);
  LVersion := EffectiveSnapshotVersion(LCandidate);
  LCandidate.Version := LVersion;
  Result := SnapshotReferenceVersion(LCandidate, LVersion);
  if (LCandidate.Reference <> '') and (LCandidate.Reference <> Result) then
  begin
    raise EArgumentException.Create('Context reference digest is invalid');
  end;
  LCandidate.Reference := Result;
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
var
  LTrace: TStopTrace;
begin
  Result := ContinueWithStopping(AReader, APrompt, AOptions,
    DefaultGenerationPolicy(AReader, AOptions),
    ASnapshot, ADiagnostic, LTrace);
end;

function TContextSession.ContinueWithStopping(const AReader: TMuseReader;
  const APrompt: RawByteString; const AOptions: TGenerationOptions;
  const APolicy: TStopPolicy; out ASnapshot: TContextSnapshot;
  out ADiagnostic: TContextDiagnostic; out ATrace: TStopTrace): Boolean;
begin
  if FLatestReference = '' then
  begin
    Result := StartContextWithStopping(AReader, APrompt, AOptions, APolicy,
      ASnapshot, ADiagnostic, ATrace);
  end
  else
  begin
    Result := ContinueContextReferenceWithStopping(AReader, APrompt, AOptions,
      FStore, FLatestReference, APolicy, ASnapshot, ADiagnostic, ATrace);
  end;
  if Result then
  begin
    FLatestReference := FStore.Add(ASnapshot);
    ASnapshot.Reference := FLatestReference;
  end;
end;

end.
