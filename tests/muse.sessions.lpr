(*
Copyright (c) 2026 mr-highball
SPDX-License-Identifier: LicenseRef-Muse-NC-1.0
Muse - noncommercial research and use with attribution.
Commercial use requires written permission. See LICENSE and NOTICE.md.
*)
program MuseSessions;

{$mode delphi}
{$H+}

uses
  Classes,
  Math,
  SysUtils,
  muse.checks,
  muse.context,
  muse.generation,
  muse.model;

type
  TFixtureReader = class(TMuseReader)
  private
    FModelId: String;
    FRevision: String;
    FBaseId: Cardinal;
    FFailureStatus: TReadStatus;
    FUnavailable: Boolean;
    FProbes: Integer;
  public
    constructor Create(const AModelId, ARevision: String;
      const ABaseId: Cardinal; const AUnavailable: Boolean = False;
      const AFailureStatus: TReadStatus = rsUnavailable);
    function ModelId: String; override;
    function Revision: String; override;
    function MaxSpan: Integer; override;
    function FindSpan(const ASpan: RawByteString;
      out AId: Cardinal): TReadStatus; override;
    function ReadIsland(const AId: Cardinal;
      out AIsland: TMuseIsland): TReadStatus; override;
    property Probes: Integer read FProbes;
  end;

constructor TFixtureReader.Create(const AModelId, ARevision: String;
  const ABaseId: Cardinal; const AUnavailable: Boolean;
  const AFailureStatus: TReadStatus);
begin
  inherited Create;
  FModelId := AModelId;
  FRevision := ARevision;
  FBaseId := ABaseId;
  FUnavailable := AUnavailable;
  FFailureStatus := AFailureStatus;
end;

function TFixtureReader.ModelId: String;
begin
  Result := FModelId;
end;

function TFixtureReader.Revision: String;
begin
  Result := FRevision;
end;

function TFixtureReader.MaxSpan: Integer;
begin
  Result := 4;
end;

function TFixtureReader.FindSpan(const ASpan: RawByteString;
  out AId: Cardinal): TReadStatus;
begin
  Inc(FProbes);
  AId := 0;
  if FUnavailable then
  begin
    Exit(FFailureStatus);
  end;
  if (ASpan = 'dawn') or (ASpan = 'rain') or (ASpan = 'boat') or
      (ASpan = 'train') or (ASpan = 'next') then
  begin
    AId := FBaseId + Cardinal(Ord(ASpan[1]));
    Exit(rsReady);
  end;
  Result := rsMissing;
end;

function TFixtureReader.ReadIsland(const AId: Cardinal;
  out AIsland: TMuseIsland): TReadStatus;
var
  LCue: RawByteString;
  LValue: RawByteString;
begin
  AIsland := Default(TMuseIsland);
  if FUnavailable then
  begin
    Exit(FFailureStatus);
  end;
  if AId < FBaseId then
  begin
    Exit(rsIncompatible);
  end;
  AIsland.Id := AId;
  case AId - FBaseId of
    Ord('d'):
      begin
        LCue := 'dawn';
        LValue := 'boat';
      end;
    Ord('r'):
      begin
        LCue := 'rain';
        if FRevision = 'v2' then
        begin
          LValue := 'wet';
        end
        else
        begin
          LValue := 'dry';
        end;
      end;
    Ord('b'):
      begin
        LCue := 'boat';
        LValue := 'wake';
      end;
    Ord('t'):
      begin
        LCue := 'train';
        LValue := 'rail';
      end;
    Ord('n'):
      begin
        LCue := 'next';
        LValue := 'port';
      end;
  else
    Exit(rsMissing);
  end;
  SetLength(AIsland.Spans, 1);
  AIsland.Spans[0] := LCue;
  SetLength(AIsland.Links, 1);
  AIsland.Links[0].Target := AId;
  AIsland.Links[0].Cue := LCue;
  AIsland.Links[0].Value := LValue;
  AIsland.Links[0].Support := 10;
  AIsland.Links[0].Stops := 10;
  if LCue = 'next' then
  begin
    SetLength(AIsland.Links, 4);
    AIsland.Links[0].Support := 1;
    AIsland.Links[0].Conflict := 1;
    AIsland.Links[0].Stops := 1;
    AIsland.Links[1] := AIsland.Links[0];
    AIsland.Links[1].Value := 'yard';
    AIsland.Links[2] := AIsland.Links[0];
    AIsland.Links[2].Given := 'dawn';
    AIsland.Links[2].Value := 'port';
    AIsland.Links[2].Support := 10;
    AIsland.Links[2].Conflict := 0;
    AIsland.Links[2].Stops := 10;
    AIsland.Links[3] := AIsland.Links[2];
    AIsland.Links[3].Given := 'train';
    AIsland.Links[3].Value := 'yard';
  end;
  Result := rsReady;
end;

function SameBytes(const ALeft, ARight: RawByteString): Boolean;
begin
  Result := ALeft = ARight;
end;

function SameByteArrays(const ALeft, ARight: TBytes): Boolean;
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

procedure CheckSnapshotRoundTrip(const ASnapshot: TContextSnapshot);
var
  LBytes: TBytes;
  LDecoded: TContextSnapshot;
  LError: String;
begin
  LBytes := EncodeContextSnapshot(ASnapshot);
  Check(DecodeContextSnapshot(LBytes, LDecoded, LError),
    'Snapshot did not reopen: ' + LError);
  Check(LDecoded.Reference = ASnapshot.Reference, 'Snapshot reference changed');
  Check(LDecoded.ParentReference = ASnapshot.ParentReference,
    'Snapshot parent changed');
  Check(LDecoded.ModelId = ASnapshot.ModelId, 'Snapshot model changed');
  Check(LDecoded.Revision = ASnapshot.Revision, 'Snapshot revision changed');
  Check(Length(LDecoded.Frames) = Length(ASnapshot.Frames),
    'Snapshot frame count changed');
  Check(SameBytes(LDecoded.Frames[0].Bytes, ASnapshot.Frames[0].Bytes),
    'Snapshot prompt bytes changed');
  Check(SameBytes(LDecoded.Graph.Output, ASnapshot.Graph.Output),
    'Snapshot graph bytes changed');
end;

procedure CheckMissingReference(const AReader: TMuseReader;
  const AOptions: TGenerationOptions; const AStore: TContextStore);
var
  LDiagnostic: TContextDiagnostic;
  LSnapshot: TContextSnapshot;
begin
  Check(not ContinueContextReference(AReader, 'dawn', AOptions, AStore,
    'missing', LSnapshot, LDiagnostic), 'Missing graph started a fresh context');
  Check(LDiagnostic.Status = csMissing, 'Missing graph diagnostic changed');
  Check(Length(LSnapshot.Frames) = 0, 'Missing graph published frames');
end;

procedure Run;
var
  LBranchA: TContextSnapshot;
  LBranchB: TContextSnapshot;
  LBranchAHistory: TContextSnapshot;
  LBranchBHistory: TContextSnapshot;
  LChoiceA: TContextSnapshot;
  LChoiceB: TContextSnapshot;
  LChoiceParentA: TContextSnapshot;
  LChoiceParentB: TContextSnapshot;
  LBytes: TBytes;
  LBinaryReference: String;
  LDecoded: TContextSnapshot;
  LDiagnostic: TContextDiagnostic;
  LError: String;
  LExplicit: TContextSnapshot;
  LFailed: TContextSnapshot;
  LOptions: TGenerationOptions;
  LInvalidOptions: TGenerationOptions;
  LParent: TContextSnapshot;
  LParentBytes: TBytes;
  LReaderV1: TFixtureReader;
  LReaderV2: TFixtureReader;
  LReaderUnavailable: TFixtureReader;
  LReaderDamaged: TFixtureReader;
  LReaderIncompatible: TFixtureReader;
  LRestoredStore: TContextStore;
  LRestartExplicit: TContextSnapshot;
  LRestartSession: TContextSnapshot;
  LRestartSessionOwner: TContextSession;
  LSession: TContextSession;
  LSessionResult: TContextSnapshot;
  LStore: TContextStore;
  LTip: String;
  LTooLarge: RawByteString;
  LReference: String;
  LRebound: TContextSnapshot;
  LNode: TReplyNode;
  LRejected: Boolean;
begin
  LReaderV1 := TFixtureReader.Create('crossing', 'v1', 1000);
  LReaderV2 := TFixtureReader.Create('crossing', 'v2', 2000);
  LReaderUnavailable := TFixtureReader.Create('crossing', 'v3', 3000, True);
  LReaderDamaged := TFixtureReader.Create('crossing', 'v4', 4000, True,
    rsDamaged);
  LReaderIncompatible := TFixtureReader.Create('crossing', 'v5', 5000,
    True, rsIncompatible);
  LStore := TContextStore.Create;
  LRestoredStore := TContextStore.Create;
  LSession := nil;
  LRestartSessionOwner := nil;
  try
    LOptions := DefaultGenerationOptions;
    LOptions.Seed := 42;
    Check(StartContext(LReaderV1, 'rain', LOptions, LParent, LDiagnostic),
      'Authored prompt failed: ' + LDiagnostic.Message);
    Check(LParent.Reference <> '', 'Explicit graph is not directly reusable');
    LFailed := CopyContextSnapshot(LParent);
    LFailed.Graph.Revision := 'foreign';
    Check(not ContinueContext(LReaderV1, 'dawn', LOptions, LFailed, LExplicit, LDiagnostic)
      and (LDiagnostic.Status = csIncompatible), 'Mismatched prior graph was accepted');
    LReference := LStore.Add(LParent);
    Check(LStore.Get(LReference, LParent), 'Stored parent disappeared');
    Check((Length(LParent.Frames) = 2) and
      (LParent.Frames[0].Author = caCaller) and
      (LParent.Frames[1].Author = caMuse), 'Turn authorship changed');
    Check((LParent.Frames[0].Bytes = 'rain') and
      (LParent.Frames[1].Bytes = LParent.Graph.Output),
      'Authored frames were not retained');
    LParentBytes := EncodeContextSnapshot(LParent);
    CheckSnapshotRoundTrip(LParent);
    Check((LParent.Frames[0].TurnId = 1) and
      (not LParent.Frames[0].HasOutcome) and
      LParent.Frames[1].HasOutcome and LParent.Frames[1].HasCandidate and
      (LParent.Frames[1].Reason = LParent.Graph.Reason),
      'Per-turn outcome metadata was not persisted');
    CheckMissingReference(LReaderV1, LOptions, LStore);

    LFailed := CopyContextSnapshot(LParent);
    LFailed.Reference := 'ctx-forged';
    Check(not DecodeContextSnapshot(EncodeContextSnapshot(LFailed), LDecoded,
      LError), 'Forged content reference was accepted');
    LFailed := CopyContextSnapshot(LParent);
    LFailed.Reference := '';
    LFailed.Frames[0].Bytes := 'binary'#0#255;
    LBinaryReference := LRestoredStore.Add(LFailed);
    Check(LRestoredStore.Get(LBinaryReference, LFailed),
      'Binary snapshot was not stored');
    Check(DecodeContextSnapshot(EncodeContextSnapshot(LFailed), LDecoded,
      LError) and (LDecoded.Frames[0].Bytes = 'binary'#0#255),
      'NUL/high-byte frame did not round trip');

    LFailed := CopyContextSnapshot(LParent);
    LFailed.Reference := '';
    LFailed.Graph.Uncertainty := NaN;
    LRejected := False;
    try
      LRestoredStore.Add(LFailed);
    except
      on Exception do
      begin
        LRejected := True;
      end;
    end;
    Check(LRejected, 'NaN graph metadata was accepted');
    LFailed := CopyContextSnapshot(LParent);
    LFailed.Reference := '';
    LFailed.Options.MaxRounds := -1;
    LRejected := False;
    try
      LRestoredStore.Add(LFailed);
    except
      on Exception do
      begin
        LRejected := True;
      end;
    end;
    Check(LRejected, 'Negative generation options were accepted');
    LFailed := CopyContextSnapshot(LParent);
    LFailed.Reference := '';
    LFailed.Frames[0].Author := caMuse;
    LRejected := False;
    try
      LRestoredStore.Add(LFailed);
    except
      on Exception do
      begin
        LRejected := True;
      end;
    end;
    Check(LRejected, 'Invalid authored frame order was accepted');
    LFailed := CopyContextSnapshot(LParent);
    LFailed.Reference := '';
    LFailed.Graph.Nodes[0].Parent := 0;
    LRejected := False;
    try
      LRestoredStore.Add(LFailed);
    except
      on Exception do
      begin
        LRejected := True;
      end;
    end;
    Check(LRejected, 'Forward graph parent link was accepted');
    LFailed := CopyContextSnapshot(LParent);
    LFailed.Reference := '';
    LFailed.Graph.Nodes[0].Domain := ['bad'];
    LRejected := False;
    try
      LRestoredStore.Add(LFailed);
    except
      on EReadError do
      begin
        LRejected := True;
      end;
    end;
    Check(LRejected, 'Out-of-domain persisted assignment was accepted');
    SetLength(LTooLarge, MaximumContextBytes);
    LFailed := CopyContextSnapshot(LParent);
    LFailed.Reference := '';
    LFailed.Frames[0].Bytes := LTooLarge;
    LRejected := False;
    try
      LRestoredStore.Add(LFailed);
    except
      on ERangeError do
      begin
        LRejected := True;
      end;
    end;
    LTooLarge := '';
    Check(LRejected, 'Oversized edge snapshot was accepted or crashed');

    Check(ContinueContext(LReaderV1, 'dawn', LOptions, LParent,
      LExplicit, LDiagnostic), 'Explicit continuation failed');
    Check(LDiagnostic.RetryReference = LParent.Reference,
      'Retry must fork from the original parent');
    Check(not RebindContext(nil, LOptions, LParent, LFailed, LDiagnostic) and
      (LDiagnostic.Status = csUnavailable) and (LDiagnostic.RetryReference = LParent.Reference)
      and (Length(LFailed.Frames) = 0), 'Missing rebind reader lost the retry parent');
    LSession := TContextSession.Create(LStore, LReference);
    Check(LSession.Continue(LReaderV1, 'dawn', LOptions, LSessionResult,
      LDiagnostic), 'Session continuation failed');
    Check(SameBytes(LExplicit.Graph.Output, LSessionResult.Graph.Output),
      'Explicit and session continuation differ');
    Check(LExplicit.Graph.Output <> '',
      'Explicit/session parity used only an empty generation');
    Check(Length(LExplicit.Frames) = Length(LSessionResult.Frames),
      'Explicit and session frame counts differ');
    LTip := LSession.LatestReference;
    Check(not LSession.Continue(LReaderV1, 'unknown', LOptions,
      LFailed, LDiagnostic), 'Failed session continuation advanced');
    Check((LSession.LatestReference = LTip) and
      (Length(LFailed.Frames) = 0),
      'Failed session changed its tip or returned partial state');

    Check(ContinueContext(LReaderV1, 'dawn', LOptions, LParent,
      LBranchA, LDiagnostic), 'First branch failed');
    Check(ContinueContext(LReaderV1, 'train', LOptions, LParent,
      LBranchB, LDiagnostic), 'Second branch failed');
    Check(SameByteArrays(EncodeContextSnapshot(LParent), LParentBytes),
      'Branch rewrote its parent');
    Check(LBranchA.Frames[High(LBranchA.Frames) - 1].Bytes = 'dawn',
      'First branch prompt changed');
    Check(LBranchB.Frames[High(LBranchB.Frames) - 1].Bytes = 'train',
      'Second branch prompt changed');
    LReference := LStore.Add(LBranchA);
    Check(LStore.Get(LReference, LBranchA), 'First branch reference failed');
    LReference := LStore.Add(LBranchB);
    Check(LStore.Get(LReference, LBranchB), 'Second branch reference failed');
    Check(ContinueContext(LReaderV1, 'next', LOptions, LBranchA,
      LBranchAHistory, LDiagnostic), 'First history branch failed: ' +
      LDiagnostic.Message);
    Check(ContinueContext(LReaderV1, 'next', LOptions, LBranchB,
      LBranchBHistory, LDiagnostic), 'Second history branch failed');
    Check((LBranchAHistory.Graph.Output = 'port') and
      (LBranchBHistory.Graph.Output = 'yard'),
      'Identical prompts ignored distinct branch histories: ' +
      String(LBranchAHistory.Graph.Output) + '/' +
      String(LBranchBHistory.Graph.Output) + ' given=' +
      String(LBranchBHistory.Graph.Nodes[0].Given));

    { The authored bytes are deliberately identical. Only the saved open graph
      choice differs, so this detects accidental history-only continuation. }
    LChoiceParentA := CopyContextSnapshot(LParent);
    LChoiceParentA.Frames[1].Bytes := '';
    LChoiceParentA.Frames[1].Reason := grBudget;
    LChoiceParentA.Graph.Output := '';
    LChoiceParentA.Graph.Reason := grBudget;
    LChoiceParentA.Graph.Unresolved := 1;
    LChoiceParentA.Graph.Nodes[High(LChoiceParentA.Graph.Nodes)].Open := True;
    LChoiceParentA.Graph.Nodes[High(LChoiceParentA.Graph.Nodes)].Value := '';
    SetLength(LChoiceParentA.Graph.Nodes[High(
      LChoiceParentA.Graph.Nodes)].Domain, 1);
    LChoiceParentA.Graph.Nodes[High(
      LChoiceParentA.Graph.Nodes)].Domain[0] := 'dawn';
    LChoiceParentA.Reference := '';
    LChoiceParentA.Reference := LStore.Add(LChoiceParentA);
    LChoiceParentB := CopyContextSnapshot(LChoiceParentA);
    LChoiceParentB.Graph.Nodes[High(
      LChoiceParentB.Graph.Nodes)].Domain[0] := 'train';
    LChoiceParentB.Reference := '';
    LChoiceParentB.Reference := LStore.Add(LChoiceParentB);
    Check((LChoiceParentA.Frames[0].Bytes = LChoiceParentB.Frames[0].Bytes) and
      (LChoiceParentA.Frames[1].Bytes = LChoiceParentB.Frames[1].Bytes),
      'Open-choice fixture changed authored bytes');
    Check(ContinueContext(LReaderV1, 'next', LOptions, LChoiceParentA,
      LChoiceA, LDiagnostic), 'First unresolved graph did not continue');
    Check(ContinueContext(LReaderV1, 'next', LOptions, LChoiceParentB,
      LChoiceB, LDiagnostic), 'Second unresolved graph did not continue');
    Check((LChoiceA.Graph.Output = 'port') and
      (LChoiceB.Graph.Output = 'yard'),
      'Continuation ignored the saved unresolved graph domain');

    LReference := LStore.Add(LBranchA);
    Check(LStore.Get(LReference, LBranchA),
      'Saved branch disappeared before restart');
    LBytes := EncodeContextSnapshot(LBranchA);
    Check(DecodeContextSnapshot(LBytes, LDecoded, LError),
      'Restart decode failed: ' + LError);
    LReference := LRestoredStore.Add(LDecoded);
    Check(ContinueContext(LReaderV1, 'rain', LOptions, LDecoded,
      LRestartExplicit, LDiagnostic), 'Restarted explicit continuation failed');
    LRestartSessionOwner := TContextSession.Create(LRestoredStore, LReference);
    Check(LRestartSessionOwner.Continue(LReaderV1, 'rain', LOptions,
      LRestartSession, LDiagnostic), 'Restarted session continuation failed');
    Check((LRestartExplicit.Graph.Output <> '') and
      SameBytes(LRestartExplicit.Graph.Output, LRestartSession.Graph.Output),
      'Restarted explicit/session nonempty output differs');

    Check(ContinueContext(LReaderV2, 'boat', LOptions, LParent,
      LSessionResult, LDiagnostic), 'Revision rebuild failed');
    Check(LDiagnostic.Rebound, 'Revision rebuild was not reported');
    Check((LSessionResult.ModelId = LReaderV2.ModelId) and
      (LSessionResult.Revision = LReaderV2.Revision) and
      (LSessionResult.Graph.Revision = LReaderV2.Revision),
      'Revision rebuild retained the old graph identity');
    Check((Length(LSessionResult.Frames) = Length(LParent.Frames) + 2) and
      SameBytes(LSessionResult.Frames[0].Bytes, LParent.Frames[0].Bytes) and
      SameBytes(LSessionResult.Frames[1].Bytes, LParent.Frames[1].Bytes),
      'Revision rebuild changed previously authored message bytes');
    for LNode in LSessionResult.Graph.Nodes do
    begin
      Check((LNode.Source >= 2000) and (LNode.Target >= 2000),
        'Revision rebuild retained an old island binding');
    end;
    Check(LReaderV2.Probes > 0, 'Revision rebuild did not explore stored bytes');

    Check(RebindContext(LReaderV2, LOptions, LParent, LRebound,
      LDiagnostic), 'Explicit revision rebind failed');
    Check(LDiagnostic.Rebound and
      (LRebound.ParentReference = LParent.Reference) and
      (Length(LRebound.Frames) = Length(LParent.Frames)) and
      (LRebound.Frames[0].Bytes = LParent.Frames[0].Bytes) and
      (LRebound.Frames[1].Bytes = LParent.Frames[1].Bytes) and
      (LRebound.Revision = 'v2') and (Length(LRebound.Graph.Nodes) = 0) and
      (LRebound.Graph.Output = LParent.Frames[1].Bytes),
      'Rebind added a turn or changed original authored bytes');
    Check(ContinueContext(LReaderV2, 'next', LOptions, LRebound,
      LSessionResult, LDiagnostic),
      'Neutral different-output rebind could not branch');
    LInvalidOptions := LOptions;
    LInvalidOptions.MaxRounds := -1;
    Check(not RebindContext(LReaderV2, LInvalidOptions, LParent,
      LFailed, LDiagnostic) and (LDiagnostic.Status = csUnavailable) and
      (Length(LFailed.Frames) = 0),
      'Rebind exception did not return a clean structured failure');

    Check(not ContinueContext(LReaderUnavailable, 'boat', LOptions, LParent,
      LFailed, LDiagnostic), 'Unavailable revision published a branch');
    Check(LDiagnostic.Status = csUnavailable,
      'Unavailable revision diagnostic changed');
    Check(SameByteArrays(EncodeContextSnapshot(LParent), LParentBytes),
      'Failed revision rebuild changed its source');
    Check((Length(LFailed.Frames) = 0) and
      (LDiagnostic.RetryReference = LParent.Reference),
      'Failed continuation leaked a branch or lost its retry reference');
    Check(not ContinueContext(LReaderDamaged, 'boat', LOptions, LParent,
      LFailed, LDiagnostic) and (LDiagnostic.Status = csDamaged),
      'Damaged revision status was not preserved');
    Check(not ContinueContext(LReaderIncompatible, 'boat', LOptions,
      LParent, LFailed, LDiagnostic) and
      (LDiagnostic.Status = csIncompatible),
      'Incompatible revision status was not preserved');

    Check(not ContinueContext(LReaderV1, 'unknown', LOptions, LParent,
      LFailed, LDiagnostic), 'No-evidence continuation published a branch');
    Check((LDiagnostic.Status = csNoCandidate) and
      (Length(LFailed.Frames) = 0) and
      (LDiagnostic.RetryReference = LParent.Reference),
      'No-candidate state did not remain retryable');

    LBytes := EncodeContextSnapshot(LParent);
    SetLength(LBytes, Length(LBytes) - 1);
    Check(not DecodeContextSnapshot(LBytes, LFailed, LError),
      'Truncated snapshot was accepted');
    Check(Length(LFailed.Frames) = 0,
      'Invalid snapshot published partial frames');
  finally
    LRestartSessionOwner.Free;
    LSession.Free;
    LRestoredStore.Free;
    LStore.Free;
    LReaderIncompatible.Free;
    LReaderDamaged.Free;
    LReaderUnavailable.Free;
    LReaderV2.Free;
    LReaderV1.Free;
  end;
end;

procedure WriteBytes(const APath: String; const ABytes: TBytes);
var
  LStream: TFileStream;
begin
  LStream := TFileStream.Create(APath, fmCreate or fmShareExclusive);
  try
    if Length(ABytes) > 0 then
    begin
      LStream.WriteBuffer(ABytes[0], Length(ABytes));
    end;
  finally
    LStream.Free;
  end;
end;

function ReadBytes(const APath: String): TBytes;
var
  LStream: TFileStream;
begin
  Result := nil;
  LStream := TFileStream.Create(APath, fmOpenRead or fmShareDenyWrite);
  try
    if LStream.Size > High(Integer) then
    begin
      raise ERangeError.Create('Restart fixture is too large');
    end;
    SetLength(Result, Integer(LStream.Size));
    if Length(Result) > 0 then
    begin
      LStream.ReadBuffer(Result[0], Length(Result));
    end;
  finally
    LStream.Free;
  end;
end;

procedure EmitRestart(const APath: String);
var
  LDiagnostic: TContextDiagnostic;
  LOptions: TGenerationOptions;
  LParent: TContextSnapshot;
  LReader: TFixtureReader;
  LReply: TContextSnapshot;
  LStore: TContextStore;
  LReference: String;
begin
  LReader := TFixtureReader.Create('crossing', 'v1', 1000);
  LStore := TContextStore.Create;
  try
    LOptions := DefaultGenerationOptions;
    LOptions.Seed := 42;
    Check(StartContext(LReader, 'rain', LOptions, LParent, LDiagnostic),
      'Restart fixture parent failed');
    LReference := LStore.Add(LParent);
    Check(LStore.Get(LReference, LParent), 'Restart parent was not stored');
    Check(ContinueContext(LReader, 'dawn', LOptions, LParent, LReply,
      LDiagnostic), 'Restart fixture reply failed');
    LReference := LStore.Add(LReply);
    Check(LStore.Get(LReference, LReply), 'Restart reply was not stored');
    Check(LReply.Graph.Output = 'boat', 'Restart fixture has no real output');
    WriteBytes(APath, EncodeContextSnapshot(LReply));
    { Preserve the bytes but add one unresolved constraint across restart. }
    LReply.Reference := '';
    LReply.Graph.Reason := grBudget;
    LReply.Frames[High(LReply.Frames)].Reason := grBudget;
    LReply.Graph.Unresolved := 1;
    SetLength(LReply.Graph.Nodes, 2);
    LReply.Graph.Nodes[1].Open := True;
    LReply.Graph.Nodes[1].Parent := 0;
    LReply.Graph.Nodes[1].Domain := ['train'];
    LReply.Reference := LStore.Add(LReply);
    WriteBytes(APath + '.open', EncodeContextSnapshot(LReply));
  finally
    LStore.Free;
    LReader.Free;
  end;
  WriteLn('PASS Muse context restart emitted');
end;

procedure VerifyRestart(const APath: String);
var
  LBefore: TBytes;
  LDecoded: TContextSnapshot;
  LDiagnostic: TContextDiagnostic;
  LError: String;
  LExplicit: TContextSnapshot;
  LOptions: TGenerationOptions;
  LReader: TFixtureReader;
  LReference: String;
  LSession: TContextSession;
  LSessionReply: TContextSnapshot;
  LStore: TContextStore;
begin
  Check(DecodeContextSnapshot(ReadBytes(APath), LDecoded, LError),
    'Restart fixture decode failed: ' + LError);
  LBefore := EncodeContextSnapshot(LDecoded);
  LReader := TFixtureReader.Create('crossing', 'v1', 1000);
  LStore := TContextStore.Create;
  LSession := nil;
  try
    LOptions := DefaultGenerationOptions;
    LOptions.Seed := 42;
    LReference := LStore.Add(LDecoded);
    LSession := TContextSession.Create(LStore, LReference);
    Check(ContinueContext(LReader, 'next', LOptions, LDecoded, LExplicit,
      LDiagnostic), 'Restart explicit continuation failed');
    Check(LSession.Continue(LReader, 'next', LOptions, LSessionReply,
      LDiagnostic), 'Restart session continuation failed');
    Check((LExplicit.Graph.Output = 'port') and
      (LSessionReply.Graph.Output = LExplicit.Graph.Output),
      'Restart lost real history-based output parity');
    Check(SameByteArrays(EncodeContextSnapshot(LDecoded), LBefore),
      'Restart continuation changed old message bytes');
    Check(DecodeContextSnapshot(ReadBytes(APath + '.open'), LDecoded, LError),
      'Restart lost the unresolved graph');
    LSession.Free;
    LSession := nil;
    LReference := LStore.Add(LDecoded);
    LSession := TContextSession.Create(LStore, LReference);
    Check(ContinueContext(LReader, 'next', LOptions, LDecoded, LExplicit, LDiagnostic)
      and LSession.Continue(LReader, 'next', LOptions, LSessionReply, LDiagnostic)
      and (LExplicit.Graph.Output = 'yard') and (LSessionReply.Reference = LExplicit.Reference),
      'Open domain failed to condition the restarted branch');
  finally
    LSession.Free;
    LStore.Free;
    LReader.Free;
  end;
  WriteLn('PASS Muse separate-process context restart');
end;

begin
  if ParamCount = 0 then
  begin
    Run;
    WriteLn('PASS Muse context snapshots and sessions');
  end
  else if (ParamCount = 2) and (ParamStr(1) = 'emit') then
  begin
    EmitRestart(ParamStr(2));
  end
  else if (ParamCount = 2) and (ParamStr(1) = 'verify') then
  begin
    VerifyRestart(ParamStr(2));
  end
  else
  begin
    raise EArgumentException.Create(
      'Usage: muse.sessions [emit|verify SNAPSHOT]');
  end;
end.
