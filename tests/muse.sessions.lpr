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
  {$IFDEF UNIX}
  cthreads,
  {$ENDIF}
  Classes,
  fpsha256,
  Math,
  SysUtils,
  muse.checks,
  muse.clouds,
  muse.context,
  muse.generation,
  muse.lookup,
  muse.model,
  muse.training;

type
  TFixtureReader = class(TMuseReader)
  private
    FModelId: String;
    FRevision: String;
    FBaseId: Cardinal;
    FFailureStatus: TReadStatus;
    FUnavailable: Boolean;
    FProbes: Integer;
    FNoEvidence: Boolean;
  public
    constructor Create(const AModelId, ARevision: String;
      const ABaseId: Cardinal; const AUnavailable: Boolean = False;
      const AFailureStatus: TReadStatus = rsUnavailable;
      const ANoEvidence: Boolean = False);
    function ModelId: String; override;
    function Revision: String; override;
    function MaxSpan: Integer; override;
    function FindSpan(const ASpan: RawByteString;
      out AId: Cardinal): TReadStatus; override;
    function ReadIsland(const AId: Cardinal;
      out AIsland: TMuseIsland): TReadStatus; override;
    property Probes: Integer read FProbes;
  end;

  TIslandReader = class(TMuseReader)
  private
    FModelId: String;
    FRevision: String;
    FIslands: TMuseIslands;
    FUnavailableId: Cardinal;
  public
    constructor Create(const AModelId, ARevision: String;
      const AIslands: TMuseIslands; const AUnavailableId: Cardinal = 0);
    function ModelId: String; override;
    function Revision: String; override;
    function MaxSpan: Integer; override;
    function FindSpan(const ASpan: RawByteString;
      out AId: Cardinal): TReadStatus; override;
    function ReadIsland(const AId: Cardinal;
      out AIsland: TMuseIsland): TReadStatus; override;
  end;

constructor TIslandReader.Create(const AModelId, ARevision: String;
  const AIslands: TMuseIslands; const AUnavailableId: Cardinal);
begin
  inherited Create;
  FModelId := AModelId;
  FRevision := ARevision;
  FIslands := Copy(AIslands);
  FUnavailableId := AUnavailableId;
end;

function TIslandReader.ModelId: String;
begin
  Result := FModelId;
end;

function TIslandReader.Revision: String;
begin
  Result := FRevision;
end;

function TIslandReader.MaxSpan: Integer;
begin
  Result := 16;
end;

function TIslandReader.FindSpan(const ASpan: RawByteString;
  out AId: Cardinal): TReadStatus;
var
  LIsland: TMuseIsland;
  LSpan: RawByteString;
begin
  AId := 0;
  for LIsland in FIslands do
  begin
    for LSpan in LIsland.Spans do
    begin
      if LSpan = ASpan then
      begin
        AId := LIsland.Id;
        Exit(rsReady);
      end;
    end;
  end;
  Result := rsMissing;
end;

function TIslandReader.ReadIsland(const AId: Cardinal;
  out AIsland: TMuseIsland): TReadStatus;
var
  LIsland: TMuseIsland;
begin
  AIsland := Default(TMuseIsland);
  if (FUnavailableId <> 0) and (AId = FUnavailableId) then
  begin
    Exit(rsUnavailable);
  end;
  for LIsland in FIslands do
  begin
    if LIsland.Id = AId then
    begin
      AIsland := LIsland;
      Exit(rsReady);
    end;
  end;
  Result := rsMissing;
end;

constructor TFixtureReader.Create(const AModelId, ARevision: String;
  const ABaseId: Cardinal; const AUnavailable: Boolean;
  const AFailureStatus: TReadStatus; const ANoEvidence: Boolean);
begin
  inherited Create;
  FModelId := AModelId;
  FRevision := ARevision;
  FBaseId := ABaseId;
  FUnavailable := AUnavailable;
  FFailureStatus := AFailureStatus;
  FNoEvidence := ANoEvidence;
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
  if FNoEvidence then
  begin
    Exit(rsMissing);
  end;
  if (ASpan = 'dawn') or (ASpan = 'rain') or (ASpan = 'boat') or
      (ASpan = 'train') or (ASpan = 'next') or (ASpan = 'choice') then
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
    Ord('c'):
      begin
        LCue := 'choice';
        LValue := 'train';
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
    SetLength(AIsland.Links, 5);
    AIsland.Links[0].Support := 1;
    AIsland.Links[0].Conflict := 1;
    AIsland.Links[0].Stops := 1;
    AIsland.Links[1] := AIsland.Links[0];
    AIsland.Links[1].Value := 'yard';
    AIsland.Links[1].Support := 1;
    AIsland.Links[1].Conflict := 1;
    AIsland.Links[1].Stops := 1;
    AIsland.Links[2] := AIsland.Links[0];
    AIsland.Links[2].Given := 'dawn';
    AIsland.Links[2].Value := 'port';
    AIsland.Links[2].Support := 10;
    AIsland.Links[2].Conflict := 0;
    AIsland.Links[2].Stops := 10;
    AIsland.Links[3] := AIsland.Links[2];
    AIsland.Links[3].Given := 'train';
    AIsland.Links[3].Value := 'yard';
    AIsland.Links[4] := AIsland.Links[2];
    AIsland.Links[4].Given := 'boat';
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

function ContextReference(const ASnapshot: TContextSnapshot): String;
var
  LBytes: TBytes;
  LCanonical: TContextSnapshot;
  LDigest: AnsiString;
begin
  LCanonical := CopyContextSnapshot(ASnapshot);
  LCanonical.Reference := '';
  LBytes := EncodeContextSnapshot(LCanonical);
  TSHA256.DigestHexa(LBytes, LDigest);
  Result := 'ctx-' + LowerCase(LDigest);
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
  Check(LDecoded.Graph.Diagnostics.SearchLimited =
    ASnapshot.Graph.Diagnostics.SearchLimited,
    'Snapshot search-limit diagnostic changed');
  Check(LDecoded.NeutralRebind = ASnapshot.NeutralRebind,
    'Snapshot neutral-rebind marker changed');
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
  Check(LDiagnostic.RetryReference = '',
    'Missing graph exposed an unusable retry reference');
  Check(Length(LSnapshot.Frames) = 0, 'Missing graph published frames');
end;

procedure CheckGraphContinuation;
var
  LBaseline: TReplyGraph;
  LCross: TContextSnapshot;
  LDecoded: TContextSnapshot;
  LDiagnostic: TContextDiagnostic;
  LError: String;
  LExamples: TMuseSpans;
  LFailed: TContextSnapshot;
  LFresh: TReplyGraph;
  LFromId: Cardinal;
  LFullOptions: TGenerationOptions;
  LIndex: Integer;
  LModel: TMuseIslands;
  LOptions: TGenerationOptions;
  LParent: TContextSnapshot;
  LReaderV1: TIslandReader;
  LReaderV2: TIslandReader;
  LRebound: TContextSnapshot;
  LRejected: Boolean;
  LReply: TContextSnapshot;
  LStore: TContextStore;
  LToId: Cardinal;
begin
  LExamples := ['aZt', 'aZq', 'tY', 'tY', 'tY', 'tY', 'tY', 'ttX'];
  LReaderV1 := TIslandReader.Create('organic', 'v1', Train(LExamples, 1, 4));
  try
    LOptions := DefaultGenerationOptions;
    LOptions.MaxBytes := 1;
    LBaseline := Generate(LReaderV1, 't', ['a', 'Z'], LOptions);
    Check(StartContext(LReaderV1, 'a', LOptions, LParent, LDiagnostic) and
      (LParent.Graph.Output = 'Z') and (LParent.Graph.Unresolved = 1),
      'Self-cue fixture did not retain an unresolved choice');
    LReply.Graph := ContinueGraph(LReaderV1, 't', ['a'], LOptions,
      LParent.Graph);
    Check((LReply.Graph.HasCandidate = LBaseline.HasCandidate) and
      (LReply.Graph.Reason = LBaseline.Reason) and
      (LReply.Graph.Output = LBaseline.Output) and
      (LReply.Graph.Output <> 'X'),
      'Prompt-matched open choice hallucinated into prior history');
  finally
    LReaderV1.Free;
  end;

  { Two-way open domain ['t','q'] with prompt 't' must remain ambiguous and
    must never hallucinate 'q' into history even when 'q' strongly conditions
    't' -> 'X'. }
  LExamples := ['aZt', 'aZq', 'q1tX', 'tY', 'tY', 'tY'];
  LReaderV1 := TIslandReader.Create('ambig', 'v1', Train(LExamples, 1, 4));
  try
    LOptions := DefaultGenerationOptions;
    LOptions.MaxBytes := 1;
    LFullOptions := DefaultGenerationOptions;
    Check(StartContext(LReaderV1, 'a', LOptions, LParent, LDiagnostic) and
      (LParent.Graph.Output = 'Z') and (LParent.Graph.Unresolved = 1) and
      (Length(LParent.Graph.Nodes) = 2) and
      (Length(LParent.Graph.Nodes[1].Domain) = 2),
      'Two-way open-domain fixture did not retain both choices');
    LBaseline := Generate(LReaderV1, 't', ['a', 'Z'], LFullOptions);
    Check(ContinueContext(LReaderV1, 't', LFullOptions, LParent, LReply,
      LDiagnostic), 'Two-way open-domain continuation failed');
    Check((LReply.Graph.Output = LBaseline.Output) and
      (LReply.Graph.Output <> 'X') and
      (LReply.Graph.Nodes[0].Given <> 'q'),
      'Ambiguous open domain hallucinated sibling choice into history');
  finally
    LReaderV1.Free;
  end;

  { Organic partial replies with Open=True and Domain=nil (from MaxBacktracks=0
    and from a masked dead end) must persist and round-trip cleanly without
    raising unhandled EReadError. }
  LStore := TContextStore.Create;
  try
    LReaderV1 := TIslandReader.Create('partial-bt', 'v1',
      Train(['AB12', 'AC34'], 1, 4));
    try
      LOptions := DefaultGenerationOptions;
      LOptions.MaxBacktracks := 0;
      Check(StartContext(LReaderV1, 'A', LOptions, LParent, LDiagnostic) and
        (LDiagnostic.Status = csReady) and
        (LParent.Graph.Reason = grBudget) and
        (LParent.Graph.Unresolved = 1) and
        LParent.Graph.Nodes[High(LParent.Graph.Nodes)].Open and
        (Length(LParent.Graph.Nodes[High(LParent.Graph.Nodes)].Domain) = 0) and
        (LParent.Graph.Nodes[High(LParent.Graph.Nodes)].Value = ''),
        'MaxBacktracks=0 organic partial reply did not persist cleanly');
      CheckSnapshotRoundTrip(LParent);
      Check(LStore.Add(LParent) = LParent.Reference,
        'MaxBacktracks=0 partial snapshot failed to store');
    finally
      LReaderV1.Free;
    end;

    LModel := Train(['AXQ'], 1, 4);
    LReaderV1 := TIslandReader.Create('partial-mask', 'v1', LModel);
    try
      Check((LReaderV1.FindSpan('X', LFromId) = rsReady) and
        (LReaderV1.FindSpan('Q', LToId) = rsReady),
        'Masked dead-end fixture spans missing');
      LOptions := DefaultGenerationOptions;
      LOptions.Mask.FromId := LFromId;
      LOptions.Mask.ToId := LToId;
      Check(StartContext(LReaderV1, 'A', LOptions, LParent, LDiagnostic) and
        (LDiagnostic.Status = csReady) and
        (LParent.Graph.Output = 'X') and
        (LParent.Graph.Reason = grNoEvidence) and
        (LParent.Graph.Unresolved = 1) and
        (Length(LParent.Graph.Nodes) = 2) and
        LParent.Graph.Nodes[1].Open and
        (Length(LParent.Graph.Nodes[1].Domain) = 0),
        'Masked dead-end organic partial reply did not persist cleanly');
      CheckSnapshotRoundTrip(LParent);
      Check(ContinueContext(LReaderV1, 'A', DefaultGenerationOptions, LParent,
        LReply, LDiagnostic) and (LReply.Graph.Output = 'XQ'),
        'Continuation after Domain=nil open partial reply failed');
    finally
      LReaderV1.Free;
    end;

    { Legitimate root empty completion keeps Length(Nodes)=1, whereas forged
      Nodes=nil with Output='' and NeutralRebind=False must be rejected. }
    LReaderV1 := TIslandReader.Create('empty-root', 'v1', Train(['Z'], 1, 0));
    try
      LOptions := DefaultGenerationOptions;
      Check(StartContext(LReaderV1, 'Z', LOptions, LParent, LDiagnostic) and
        (LDiagnostic.Status = csReady) and
        (LParent.Graph.Output = '') and
        (LParent.Graph.Reason = grComplete) and
        (Length(LParent.Graph.Nodes) = 1) and
        not LParent.NeutralRebind,
        'Root empty completion did not retain its root assignment node');
      CheckSnapshotRoundTrip(LParent);
      LFailed := CopyContextSnapshot(LParent);
      LFailed.Graph.Nodes := nil;
      LFailed.Graph.Output := '';
      LFailed.Graph.Reason := grComplete;
      LFailed.Graph.Unresolved := 0;
      LFailed.NeutralRebind := False;
      LFailed.Frames[High(LFailed.Frames)].Bytes := '';
      LFailed.Frames[High(LFailed.Frames)].Reason := grComplete;
      LFailed.Reference := ContextReference(LFailed);
      Check(not DecodeContextSnapshot(EncodeContextSnapshot(LFailed),
        LDecoded, LError),
        'Forged node-free empty non-neutral graph was accepted by decode');
      LRejected := False;
      try
        LStore.Add(LFailed);
      except
        on EReadError do
        begin
          LRejected := True;
        end;
      end;
      Check(LRejected,
        'Forged node-free empty non-neutral graph was accepted by store');
    finally
      LReaderV1.Free;
    end;

    { Same-revision rebind keeps Rebound=False, and a mid-turn unavailable
      partial reply fails rebind with csUnavailable rather than becoming a
      neutral rebind. }
    LModel := Train(['ABQ'], 1, 4);
    LReaderV1 := TIslandReader.Create('rebind-edge', 'v1', LModel);
    try
      Check(LReaderV1.FindSpan('Q', LToId) = rsReady,
        'Rebind edge fixture span missing');
      LReaderV2 := TIslandReader.Create('rebind-edge', 'v2', LModel, LToId);
      try
        LOptions := DefaultGenerationOptions;
        Check(StartContext(LReaderV1, 'A', LOptions, LParent, LDiagnostic) and
          (LParent.Graph.Output = 'BQ'),
          'Rebind edge fixture parent failed');
        Check(RebindContext(LReaderV1, LOptions, LParent, LRebound,
          LDiagnostic) and (LDiagnostic.Status = csReady) and
          not LDiagnostic.Rebound and not LDiagnostic.NeutralRebind and
          (LRebound.Revision = 'v1'),
          'Same-revision rebind falsely flagged a model change');
        Check(not RebindContext(LReaderV2, LOptions, LParent, LFailed,
          LDiagnostic) and (LDiagnostic.Status = csUnavailable) and
          not LDiagnostic.NeutralRebind and (Length(LFailed.Frames) = 0),
          'Mid-turn unavailable partial reply masqueraded as neutral rebind');
      finally
        LReaderV2.Free;
      end;
    finally
      LReaderV1.Free;
    end;
  finally
    LStore.Free;
  end;

  SetLength(LExamples, 110);
  for LIndex := 0 to 9 do
  begin
    LExamples[LIndex] := 'dab';
  end;
  LExamples[10] := 'd!qX';
  LExamples[11] := 'd!qX';
  { With calibrated shrinkage and frame discount this two-trial rule beats
    stale duplicate frames while leaving the original d frame strong enough
    to select X. }
  for LIndex := 12 to 85 do
  begin
    LExamples[LIndex] := 'qY';
  end;
  for LIndex := 86 to 109 do
  begin
    LExamples[LIndex] := 'qZ';
  end;
  LReaderV1 := TIslandReader.Create('recency', 'v1', Train(LExamples, 1, 4));
  LReaderV2 := TIslandReader.Create('recency', 'v2', Train(LExamples, 1, 4));
  try
    LOptions := DefaultGenerationOptions;
    Check(StartContext(LReaderV1, 'd', LOptions, LParent, LDiagnostic) and
      (LParent.Graph.Output = 'ab'),
      'Recency fixture did not produce its multi-node parent');
    LFresh := Generate(LReaderV1, 'q', ['d', 'ab'], LOptions);
    Check(ContinueContext(LReaderV1, 'q', LOptions, LParent, LReply,
      LDiagnostic), 'Same-revision recency continuation failed');
    Check(ContinueContext(LReaderV2, 'q', LOptions, LParent, LCross,
      LDiagnostic), 'Cross-revision recency continuation failed');
    Check(LFresh.HasCandidate and (LFresh.Output = 'X') and
      (LReply.Graph.Output = LFresh.Output) and
      (LCross.Graph.Output = LFresh.Output),
      'Closed graph nodes distorted authored-frame recency');
  finally
    LReaderV2.Free;
    LReaderV1.Free;
  end;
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
  LCanonicalLength: Integer;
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
  LReaderNoEvidence: TFixtureReader;
  LReaderWithoutIdentity: TFixtureReader;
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
  LReaderNoEvidence := TFixtureReader.Create('crossing', 'v9', 9000,
    False, rsUnavailable, True);
  LReaderWithoutIdentity := TFixtureReader.Create('', '', 10000);
  LStore := TContextStore.Create;
  LRestoredStore := TContextStore.Create;
  LSession := nil;
  LRestartSessionOwner := nil;
  try
    LOptions := DefaultGenerationOptions;
    LOptions.Seed := 42;
    Check(not StartContext(LReaderWithoutIdentity, 'rain', LOptions,
      LFailed, LDiagnostic) and (LDiagnostic.Status = csInvalidRequest),
      'Reader without model identity published a context');
    Check(StartContext(LReaderV1, 'rain', LOptions, LParent, LDiagnostic),
      'Authored prompt failed: ' + LDiagnostic.Message);
    Check(LParent.Reference <> '', 'Explicit graph is not directly reusable');
    LFailed := CopyContextSnapshot(LParent);
    LFailed.Graph.Revision := 'foreign';
    Check(not ContinueContext(LReaderV1, 'dawn', LOptions, LFailed, LExplicit, LDiagnostic)
      and (LDiagnostic.Status = csInvalidSnapshot),
      'Mismatched prior graph was accepted');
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
    LFailed := CopyContextSnapshot(LParent);
    LFailed.Reference := '';
    LFailed.Graph.Diagnostics.SearchLimited := True;
    LFailed.Reference := LRestoredStore.Add(LFailed);
    CheckSnapshotRoundTrip(LFailed);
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
    LFailed.Frames := nil;
    LFailed.Reference := ContextReference(LFailed);
    Check(not ContinueContext(LReaderV1, 'next', LOptions, LFailed,
      LExplicit, LDiagnostic) and (LDiagnostic.Status = csInvalidSnapshot),
      'Frame-free in-memory snapshot was accepted');
    LFailed := CopyContextSnapshot(LParent);
    LFailed.Graph.Uncertainty := NaN;
    LFailed.Reference := ContextReference(LFailed);
    Check(not RebindContext(LReaderV2, LOptions, LFailed, LExplicit,
      LDiagnostic) and (LDiagnostic.Status = csInvalidSnapshot),
      'Non-finite in-memory graph was accepted by rebind');
    LFailed := CopyContextSnapshot(LParent);
    LFailed.Graph.Nodes := nil;
    LFailed.Graph.Output := 'forged';
    LFailed.Frames[High(LFailed.Frames)].Bytes := 'forged';
    LFailed.Reference := ContextReference(LFailed);
    Check(not DecodeContextSnapshot(EncodeContextSnapshot(LFailed),
      LDecoded, LError), 'Node-free non-neutral graph was accepted');
    LFailed := CopyContextSnapshot(LParent);
    LFailed.Graph.Nodes[0].Open := True;
    LFailed.Graph.Nodes[0].Value := 'bogus';
    LFailed.Graph.Nodes[0].Domain := ['dawn'];
    LFailed.Graph.Output := '';
    LFailed.Graph.Reason := grBudget;
    LFailed.Graph.Unresolved := 1;
    LFailed.Frames[High(LFailed.Frames)].Bytes := '';
    LFailed.Frames[High(LFailed.Frames)].Reason := grBudget;
    LFailed.Reference := ContextReference(LFailed);
    Check(not DecodeContextSnapshot(EncodeContextSnapshot(LFailed),
      LDecoded, LError), 'Open graph node with a value was accepted');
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

    LFailed := CopyContextSnapshot(LParent);
    LFailed.Reference := '';
    LFailed.Frames[0].Bytes := '';
    LCanonicalLength := Length(EncodeContextSnapshot(LFailed));
    SetLength(LFailed.Frames[0].Bytes,
      MaximumContextBytes - 67 - LCanonicalLength);
    Check(Length(EncodeContextSnapshot(LFailed)) = MaximumContextBytes - 67,
      'Exact reference-overflow fixture has the wrong canonical size');
    LRejected := False;
    try
      LRestoredStore.Add(LFailed);
    except
      on ERangeError do
      begin
        LRejected := True;
      end;
    end;
    LFailed.Frames[0].Bytes := '';
    Check(LRejected,
      'Snapshot accepted the exact post-reference overflow window');

    Check(ContinueContext(LReaderV1, 'dawn', LOptions, LParent,
      LExplicit, LDiagnostic), 'Explicit continuation failed');
    Check(LDiagnostic.RetryReference = LParent.Reference,
      'Retry must fork from the original parent');
    Check(not RebindContext(nil, LOptions, LParent, LFailed, LDiagnostic) and
      (LDiagnostic.Status = csInvalidRequest) and
      (LDiagnostic.RetryReference = LParent.Reference)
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
      LChoiceParentA.Graph.Nodes)].Cue := 'choice';
    LChoiceParentA.Graph.Nodes[High(
      LChoiceParentA.Graph.Nodes)].Domain[0] := 'train';
    LChoiceParentA.Reference := '';
    LChoiceParentA.Reference := LStore.Add(LChoiceParentA);
    LChoiceParentB := CopyContextSnapshot(LChoiceParentA);
    LChoiceParentB.Graph.Nodes[High(
      LChoiceParentB.Graph.Nodes)].Cue := 'dawn';
    LChoiceParentB.Graph.Nodes[High(
      LChoiceParentB.Graph.Nodes)].Domain[0] := 'boat';
    LChoiceParentB.Reference := '';
    LChoiceParentB.Reference := LStore.Add(LChoiceParentB);
    Check((LChoiceParentA.Frames[0].Bytes = LChoiceParentB.Frames[0].Bytes) and
      (LChoiceParentA.Frames[1].Bytes = LChoiceParentB.Frames[1].Bytes),
      'Open-choice fixture changed authored bytes');
    Check(ContinueContext(LReaderV1, 'next', LOptions, LChoiceParentA,
      LChoiceA, LDiagnostic), 'First unresolved graph did not continue');
    Check(ContinueContext(LReaderV1, 'next', LOptions, LChoiceParentB,
      LChoiceB, LDiagnostic), 'Second unresolved graph did not continue');
    Check((LChoiceA.Graph.Output = 'yard') and (LChoiceB.Graph.Output = 'port') and
      (LChoiceA.Graph.Nodes[0].Given = 'train') and (LChoiceB.Graph.Nodes[0].Given = 'boat'),
      'Continuation ignored the saved unresolved graph domain: ' +
      String(LChoiceA.Graph.Output) + '/' +
      String(LChoiceB.Graph.Output));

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
    Check(LRebound.NeutralRebind and LDiagnostic.NeutralRebind,
      'Neutral revision rebind was not identified');
    Check(ContinueContext(LReaderV2, 'next', LOptions, LRebound,
      LSessionResult, LDiagnostic),
      'Neutral different-output rebind could not branch');
    Check(RebindContext(LReaderNoEvidence, LOptions, LParent, LRebound,
      LDiagnostic) and LRebound.NeutralRebind and
      LDiagnostic.NeutralRebind and
      (LRebound.Graph.Output = LParent.Graph.Output),
      'No-evidence target did not create a neutral rebind');
    LInvalidOptions := LOptions;
    LInvalidOptions.MaxRounds := -1;
    Check(not RebindContext(LReaderV2, LInvalidOptions, LParent,
      LFailed, LDiagnostic) and (LDiagnostic.Status = csInvalidRequest) and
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
    LReaderNoEvidence.Free;
    LReaderWithoutIdentity.Free;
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
  LRefBytes: TBytes;
  LV3: TContextSnapshot;
  LV3Bytes: TBytes;
  LV3Child: TContextSnapshot;
  LV3Digest: AnsiString;
  LV3Ref: String;
  LReference: String;

  procedure PutU32(var AData: TBytes; const AOffset: Integer;
    const AValue: Cardinal);
  begin
    AData[AOffset] := Byte(AValue and $FF);
    AData[AOffset + 1] := Byte((AValue shr 8) and $FF);
    AData[AOffset + 2] := Byte((AValue shr 16) and $FF);
    AData[AOffset + 3] := Byte((AValue shr 24) and $FF);
  end;

  function StripSingleNodeTailToV3(const AV5: TBytes): TBytes;
  var
    LTailBytes: Integer;
  begin
    { For a 1-node cloud-free snapshot, v5 appends:
      node(12) + graph(9) + options(31) + useScoring(1) = 53 bytes. }
    LTailBytes := 12 + 9 + 32;
    Result := Copy(AV5, 0, Length(AV5) - LTailBytes);
    PutU32(Result, 8, MinimumContextSnapshotVersion);
  end;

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

    { Emit an authentic v3 snapshot and a current-version child branching from
      it for separate-process v3 re-encode and lineage verification. }
    LV3 := CopyContextSnapshot(LParent);
    LV3.Reference := '';
    LRefBytes := StripSingleNodeTailToV3(EncodeContextSnapshot(LV3));
    TSHA256.DigestHexa(LRefBytes, LV3Digest);
    LV3Ref := 'ctx-' + LowerCase(LV3Digest);
    LV3.Reference := LV3Ref;
    LV3Bytes := StripSingleNodeTailToV3(EncodeContextSnapshot(LV3));
    WriteBytes(APath + '.v3', LV3Bytes);
    Check(DecodeContextSnapshot(LV3Bytes, LV3, LReference),
      'Restart v3 fixture failed to decode: ' + LReference);
    Check(ContinueContext(LReader, 'dawn', LOptions, LV3, LV3Child,
      LDiagnostic) and (LV3Child.ParentReference = LV3Ref),
      'Restart v5 child of v3 parent failed');
    WriteBytes(APath + '.v5child', EncodeContextSnapshot(LV3Child));

    { Preserve the bytes but add one unresolved constraint across restart. }
    LReply.Reference := '';
    LReply.Graph.Reason := grBudget;
    LReply.Frames[High(LReply.Frames)].Reason := grBudget;
    LReply.Graph.Unresolved := 1;
    SetLength(LReply.Graph.Nodes, 2);
    LReply.Graph.Nodes[1].Open := True;
    LReply.Graph.Nodes[1].Parent := 0;
    LReply.Graph.Nodes[1].Cue := 'choice';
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
  LMigrated: TContextSnapshot;
  LOptions: TGenerationOptions;
  LOriginal: TBytes;
  LReader: TFixtureReader;
  LReference: String;
  LReencoded: TBytes;
  LRoundTrip: TContextSnapshot;
  LSession: TContextSession;
  LSessionReply: TContextSnapshot;
  LStore: TContextStore;
  LStored: TContextSnapshot;
  LV3: TContextSnapshot;
  LV3Child: TContextSnapshot;
  LV3Original: TBytes;
begin
  LOriginal := ReadBytes(APath);
  Check(DecodeContextSnapshot(LOriginal, LDecoded, LError),
    'Restart fixture decode failed: ' + LError);
  LBefore := EncodeContextSnapshot(LDecoded);
  Check(SameByteArrays(LBefore, LOriginal),
    'Restart re-encode changed persisted snapshot representation');
  Check(DecodeContextSnapshot(LBefore, LRoundTrip, LError) and
    (LRoundTrip.Reference = LDecoded.Reference) and
    (LRoundTrip.Version = LDecoded.Version),
    'Restart re-encoded snapshot failed second decode: ' + LError);
  LReader := TFixtureReader.Create('crossing', 'v1', 1000);
  LStore := TContextStore.Create;
  LSession := nil;
  try
    LOptions := DefaultGenerationOptions;
    LOptions.Seed := 42;
    LReference := LStore.Add(LDecoded);
    Check(LStore.Get(LReference, LStored),
      'Restart snapshot disappeared from store');
    LReencoded := EncodeContextSnapshot(LStored);
    Check(SameByteArrays(LReencoded, LOriginal) and
      DecodeContextSnapshot(LReencoded, LRoundTrip, LError),
      'Stored restart snapshot failed re-encode second decode: ' + LError);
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
    if FileExists(APath + '.v3') and FileExists(APath + '.v5child') then
    begin
      LV3Original := ReadBytes(APath + '.v3');
      Check(DecodeContextSnapshot(LV3Original, LV3, LError) and
        (LV3.Version = MinimumContextSnapshotVersion),
        'Restart v3 snapshot failed decode: ' + LError);
      LReencoded := EncodeContextSnapshot(LV3);
      Check(SameByteArrays(LReencoded, LV3Original) and
        DecodeContextSnapshot(LReencoded, LRoundTrip, LError) and
        (LRoundTrip.Version = MinimumContextSnapshotVersion) and
        (LRoundTrip.Reference = LV3.Reference),
        'Restart v3 direct re-encode failed second decode: ' + LError);
      Check(LStore.Add(LV3) = LV3.Reference,
        'Restart store rejected v3 snapshot');
      Check(LStore.Get(LV3.Reference, LStored) and
        SameByteArrays(EncodeContextSnapshot(LStored), LV3Original) and
        DecodeContextSnapshot(EncodeContextSnapshot(LStored), LRoundTrip,
        LError), 'Restart stored v3 re-encode failed second decode');
      Check(DecodeContextSnapshot(ReadBytes(APath + '.v5child'), LV3Child,
        LError) and (LV3Child.Version = ContextSnapshotVersion) and
        (LV3Child.ParentReference = LV3.Reference),
        'Restart v5 child of v3 parent failed decode: ' + LError);
      Check(ContinueContext(LReader, 'next', LOptions, LV3Child, LExplicit,
        LDiagnostic) and (LExplicit.ParentReference = LV3Child.Reference) and
        (LExplicit.Graph.Output = 'port'),
        'Restart continuation from v5 child of v3 failed');
      Check(MigrateContextSnapshot(LV3, LMigrated, LDiagnostic) and
        (LMigrated.Version = ContextSnapshotVersion) and
        (LMigrated.ParentReference = LV3.Reference) and
        (LMigrated.Reference <> LV3.Reference) and
        DecodeContextSnapshot(EncodeContextSnapshot(LMigrated), LRoundTrip,
        LError), 'Restart explicit v3 migration failed');
    end;
    Check(DecodeContextSnapshot(ReadBytes(APath + '.open'), LDecoded, LError),
      'Restart lost the unresolved graph');
    LSession.Free;
    LSession := nil;
    LReference := LStore.Add(LDecoded);
    LSession := TContextSession.Create(LStore, LReference);
    Check(ContinueContext(LReader, 'next', LOptions, LDecoded, LExplicit,
      LDiagnostic), 'Open restart continuation failed: ' +
      LDiagnostic.Message);
    Check(LSession.Continue(LReader, 'next', LOptions, LSessionReply,
      LDiagnostic), 'Open restart session failed: ' + LDiagnostic.Message);
    Check((LExplicit.Graph.Output = 'yard') and
      (LSessionReply.Reference = LExplicit.Reference),
      'Open domain failed to condition the restarted branch: ' +
      String(LExplicit.Graph.Output));
  finally
    LSession.Free;
    LStore.Free;
    LReader.Free;
  end;
  WriteLn('PASS Muse separate-process context restart');
end;

procedure CheckContextCloudVersions;
var
  LChild: TContextSnapshot;
  LDecoded: TContextSnapshot;
  LDecoded2: TContextSnapshot;
  LDiagnostic: TContextDiagnostic;
  LError: String;
  LFailed: TContextSnapshot;
  LMigrated: TContextSnapshot;
  LMigratedSame: TContextSnapshot;
  LOptions: TGenerationOptions;
  LParent: TContextSnapshot;
  LReaderV1: TFixtureReader;
  LReaderV2: TFixtureReader;
  LRebound: TContextSnapshot;
  LReencoded: TBytes;
  LRejected: Boolean;
  LStore: TContextStore;
  LStored: TContextSnapshot;
  LV3Bytes: TBytes;
  LV3Digest: AnsiString;
  LV3NoRef: TBytes;
  LV3Ref: String;
  LV4Bytes: TBytes;
  LV4Digest: AnsiString;
  LV4NoRef: TBytes;
  LV4Ref: String;
  LV5Bytes: TBytes;
  LIndex: Integer;
  LPos: Integer;

  procedure PutU32(var AData: TBytes; const AOffset: Integer;
    const AValue: Cardinal);
  begin
    AData[AOffset] := Byte(AValue and $FF);
    AData[AOffset + 1] := Byte((AValue shr 8) and $FF);
    AData[AOffset + 2] := Byte((AValue shr 16) and $FF);
    AData[AOffset + 3] := Byte((AValue shr 24) and $FF);
  end;

  function StripV5TailToV3(const AV5: TBytes): TBytes;
  var
    LTailBytes: Integer;
  begin
    { For a 1-node cloud-free snapshot, v5 appends:
      node(12) + graph(9) + options(31) + useScoring(1) = 53 bytes. }
    LTailBytes := 12 + 9 + 32;
    Result := Copy(AV5, 0, Length(AV5) - LTailBytes);
    PutU32(Result, 8, 3);
  end;

  function StripV5TailToV4(const AV5: TBytes): TBytes;
  begin
    Result := Copy(AV5, 0, Length(AV5) - 1);
    PutU32(Result, 8, 4);
  end;

begin
  LReaderV1 := TFixtureReader.Create('crossing', 'v1', 1000);
  LReaderV2 := TFixtureReader.Create('crossing', 'v2', 2000);
  LStore := TContextStore.Create;
  try
    LOptions := DefaultGenerationOptions;
    Check(StartContext(LReaderV1, 'rain', LOptions, LParent, LDiagnostic),
      'Cloud version fixture parent failed');

    { Build an authentic v3 snapshot blob (version=3, v3 SHA-256 reference). }
    LFailed := CopyContextSnapshot(LParent);
    LFailed.Reference := '';
    LV3NoRef := StripV5TailToV3(EncodeContextSnapshot(LFailed));
    TSHA256.DigestHexa(LV3NoRef, LV3Digest);
    LV3Ref := 'ctx-' + LowerCase(LV3Digest);
    LFailed.Reference := LV3Ref;
    LV3Bytes := StripV5TailToV3(EncodeContextSnapshot(LFailed));

    Check(DecodeContextSnapshot(LV3Bytes, LDecoded, LError),
      'Failed to decode authentic v3 snapshot: ' + LError);
    Check((LDecoded.Reference = LV3Ref) and
      (LDecoded.Version = MinimumContextSnapshotVersion) and
      (Length(LDecoded.Graph.ActiveClouds) = 0) and
      not LDecoded.Options.CloudLookup.Enabled,
      'Decoded v3 snapshot lost reference, version or fabricated cloud state');

    { Direct re-encode + second decode preserves exact v3 bytes and digest. }
    LReencoded := EncodeContextSnapshot(LDecoded);
    Check(SameByteArrays(LReencoded, LV3Bytes),
      'Direct v3 re-encode altered original v3 bytes');
    Check(DecodeContextSnapshot(LReencoded, LDecoded2, LError) and
      (LDecoded2.Reference = LV3Ref) and
      (LDecoded2.Version = MinimumContextSnapshotVersion),
      'Re-encoded v3 snapshot failed second decode: ' + LError);

    { TContextStore.Add/Get preserves v3 representation on re-export. }
    Check(LStore.Add(LDecoded) = LV3Ref,
      'Context store rejected decoded v3 snapshot');
    Check(LStore.Get(LV3Ref, LStored) and
      (LStored.Version = MinimumContextSnapshotVersion),
      'Context store lost v3 snapshot version');
    LReencoded := EncodeContextSnapshot(LStored);
    Check(SameByteArrays(LReencoded, LV3Bytes) and
      DecodeContextSnapshot(LReencoded, LDecoded2, LError) and
      (LDecoded2.Reference = LV3Ref),
      'Stored v3 snapshot failed re-encode second decode: ' + LError);

    { v4 child continuing or rebinding from v3 parent retains v3 lineage
      while leaving the v3 parent intact. }
    Check(ContinueContext(LReaderV1, 'dawn', LOptions, LDecoded, LChild,
      LDiagnostic) and (LChild.Version = ContextSnapshotVersion) and
      (LChild.ParentReference = LV3Ref) and (LChild.Reference <> LV3Ref) and
      (LChild.Graph.Output = 'boat'),
      'Continuation from decoded v3 snapshot failed');
    CheckSnapshotRoundTrip(LChild);
    Check(LStore.Add(LChild) = LChild.Reference,
      'Context store rejected v4 child of v3 parent');
    Check(LStore.Get(LV3Ref, LStored) and
      SameByteArrays(EncodeContextSnapshot(LStored), LV3Bytes),
      'Creating v4 child altered stored v3 parent');
    Check(RebindContext(LReaderV2, LOptions, LDecoded, LRebound,
      LDiagnostic) and LRebound.NeutralRebind and
      (LRebound.Version = ContextSnapshotVersion) and
      (LRebound.ParentReference = LV3Ref),
      'Rebind from decoded v3 snapshot failed');
    CheckSnapshotRoundTrip(LRebound);

    { Explicit migration creates a new v4 checkpoint linked to the v3 parent
      without repointing the original v3 branch; migrating v4 is idempotent. }
    Check(MigrateContextSnapshot(LDecoded, LMigrated, LDiagnostic) and
      (LDiagnostic.Status = csReady) and
      (LMigrated.Version = ContextSnapshotVersion) and
      (LMigrated.ParentReference = LV3Ref) and
      (LMigrated.Reference <> LV3Ref),
      'Explicit v3-to-v4 migration failed: ' + LDiagnostic.Message);
    CheckSnapshotRoundTrip(LMigrated);
    Check(LStore.Add(LMigrated) = LMigrated.Reference,
      'Context store rejected migrated v4 snapshot');
    Check(MigrateContextSnapshot(LMigrated, LMigratedSame, LDiagnostic) and
      (LMigratedSame.Reference = LMigrated.Reference) and
      (LMigratedSame.ParentReference = LMigrated.ParentReference) and
      (LMigratedSame.Version = ContextSnapshotVersion),
      'Migrating an already-v4 snapshot changed its identity');

    { Reject v3 snapshots mutated with cloud state and v4 snapshots carrying
      a v3 reference digest. }
    LFailed := CopyContextSnapshot(LDecoded);
    LFailed.Reference := '';
    LFailed.Graph.Nodes[0].CloudId := 7;
    LRejected := False;
    try
      LStore.Add(LFailed);
    except
      on EReadError do
      begin
        LRejected := True;
      end;
    end;
    Check(LRejected, 'Version 3 snapshot with cloud state was accepted');
    LFailed := CopyContextSnapshot(LDecoded);
    LFailed.Version := ContextSnapshotVersion;
    LRejected := False;
    try
      LStore.Add(LFailed);
    except
      on EArgumentException do
      begin
        LRejected := True;
      end;
    end;
    Check(LRejected, 'Version 4 snapshot carrying v3 digest was accepted');
    Check(not MigrateContextSnapshot(LFailed, LMigratedSame, LDiagnostic) and
      (LDiagnostic.Status = csInvalidSnapshot),
      'MigrateContextSnapshot accepted version/digest mismatch');

    { Verify authentic v4 snapshot round-trip, default UseScoring = Enabled,
      exact v4 re-encode preservation, explicit migration to v5, and rejection
      of independent UseScoring on v4. }
    LFailed := CopyContextSnapshot(LParent);
    LFailed.Reference := '';
    LFailed.Options.CloudLookup := DefaultCloudLookupLimits;
    LV4NoRef := StripV5TailToV4(EncodeContextSnapshot(LFailed));
    TSHA256.DigestHexa(LV4NoRef, LV4Digest);
    LV4Ref := 'ctx-' + LowerCase(LV4Digest);
    LFailed.Reference := LV4Ref;
    LV4Bytes := StripV5TailToV4(EncodeContextSnapshot(LFailed));
    Check(DecodeContextSnapshot(LV4Bytes, LDecoded, LError) and
      (LDecoded.Version = 4) and (LDecoded.Reference = LV4Ref) and
      LDecoded.Options.CloudLookup.Enabled and
      LDecoded.Options.CloudLookup.UseScoring,
      'Authentic v4 snapshot failed decode or lost UseScoring default: ' +
      LError);
    LReencoded := EncodeContextSnapshot(LDecoded);
    Check(SameByteArrays(LReencoded, LV4Bytes) and
      DecodeContextSnapshot(LReencoded, LDecoded2, LError) and
      (LDecoded2.Version = 4) and (LDecoded2.Reference = LV4Ref),
      'Authentic v4 re-encode did not preserve exact v4 representation');
    Check(LStore.Add(LDecoded) = LV4Ref, 'Store rejected authentic v4');
    Check(MigrateContextSnapshot(LDecoded, LMigrated, LDiagnostic) and
      (LMigrated.Version = ContextSnapshotVersion) and
      (LMigrated.ParentReference = LV4Ref) and
      (LMigrated.Reference <> LV4Ref),
      'Explicit v4-to-v5 migration failed');
    CheckSnapshotRoundTrip(LMigrated);
    LFailed := CopyContextSnapshot(LDecoded);
    LFailed.Reference := '';
    LFailed.Options.CloudLookup.UseScoring := False;
    LRejected := False;
    try
      LStore.Add(LFailed);
    except
      on EReadError do
      begin
        LRejected := True;
      end;
    end;
    Check(LRejected, 'Version 4 accepted independent UseScoring=False');

    { Verify v5 cloud-bearing snapshot round-trip preserves all cloud fields
      including independent UseScoring=False (cloud-hints mode). }
    LFailed := CopyContextSnapshot(LParent);
    LFailed.Reference := '';
    LFailed.Graph.Nodes[0].CloudId := 7;
    LFailed.Graph.Nodes[0].PriorCloudId := 3;
    LFailed.Graph.Nodes[0].CloudDependencies := [3, 5, 7];
    LFailed.Graph.ActiveClouds := [3, 5, 7];
    LFailed.Graph.CloudReads := 4;
    LFailed.Graph.CloudLimited := True;
    LFailed.Options.CloudLookup := DefaultCloudLookupLimits;
    LFailed.Options.CloudLookup.UseScoring := False;
    LFailed.Options.CloudMask.FromCloudId := 3;
    LFailed.Options.CloudMask.ConditionCloudId := 5;
    LFailed.Options.CloudMask.ToCloudId := 7;
    LFailed.Reference := LStore.Add(LFailed);
    LV5Bytes := EncodeContextSnapshot(LFailed);
    Check(DecodeContextSnapshot(LV5Bytes, LDecoded, LError),
      'Failed to decode v5 cloud snapshot: ' + LError);
    Check((LDecoded.Version = ContextSnapshotVersion) and
      (LDecoded.Graph.Nodes[0].CloudId = 7) and
      (LDecoded.Graph.Nodes[0].PriorCloudId = 3) and
      (Length(LDecoded.Graph.Nodes[0].CloudDependencies) = 3) and
      (LDecoded.Graph.Nodes[0].CloudDependencies[1] = 5) and
      (Length(LDecoded.Graph.ActiveClouds) = 3) and
      (LDecoded.Graph.ActiveClouds[2] = 7) and
      (LDecoded.Graph.CloudReads = 4) and
      LDecoded.Graph.CloudLimited and
      LDecoded.Options.CloudLookup.Enabled and
      (not LDecoded.Options.CloudLookup.UseScoring) and
      LDecoded.Options.CloudLookup.UseInCollapse and
      (LDecoded.Options.CloudMask.ConditionCloudId = 5),
      'v5 cloud snapshot round-trip lost cloud state or UseScoring');

    { Reject invalid zero cloud IDs, negative cloud reads/limits, and neutral
      rebinds carrying active clouds. }
    for LIndex := 0 to 3 do
    begin
      LFailed := CopyContextSnapshot(LDecoded);
      LFailed.Reference := '';
      case LIndex of
        0:
          LFailed.Graph.ActiveClouds := [0];
        1:
          LFailed.Graph.Nodes[0].CloudDependencies := [0];
        2:
          LFailed.Graph.CloudReads := -1;
        3:
          LFailed.Options.CloudLookup.Clouds := -1;
      end;
      LRejected := False;
      try
        LStore.Add(LFailed);
      except
        on EReadError do
        begin
          LRejected := True;
        end;
      end;
      Check(LRejected, 'Invalid v4 cloud snapshot was accepted');
    end;

    LPos := Length(LRebound.Graph.ActiveClouds);
    Check(LPos = 0, 'Neutral rebind retained active clouds');
    LFailed := CopyContextSnapshot(LRebound);
    LFailed.Reference := '';
    LFailed.Graph.ActiveClouds := [1];
    LRejected := False;
    try
      LStore.Add(LFailed);
    except
      on EReadError do
      begin
        LRejected := True;
      end;
    end;
    Check(LRejected, 'Neutral rebind with active clouds was accepted');
  finally
    LStore.Free;
    LReaderV2.Free;
    LReaderV1.Free;
  end;
end;

procedure CheckCloudSessions;
var
  LBase: TReplyGraph;
  LBranchA: TContextSnapshot;
  LBranchA1: TContextSnapshot;
  LBranchAMasked: TContextSnapshot;
  LBranchB: TContextSnapshot;
  LBranchB1: TContextSnapshot;
  LDawn: TReplyGraph;
  LDiagnostic: TContextDiagnostic;
  LIndex: Integer;
  LLayout: TReplyGraph;
  LMaskOptions: TGenerationOptions;
  LModelV1: TMuseModel;
  LModelV2: TMuseModel;
  LOptions: TGenerationOptions;
  LParent: TContextSnapshot;
  LParentBytes: TBytes;
  LReaderV1: TMemoryModelReader;
  LReaderV2: TMemoryModelReader;
  LRebound: TContextSnapshot;
  LStore: TContextStore;

  procedure AddSpanLink(var AIsland: TMuseIsland; const ATarget: Cardinal;
    const AValue: RawByteString; const ASupport, AConflict, AStops: Int64);
  var
    LPos: Integer;
  begin
    LPos := Length(AIsland.Links);
    SetLength(AIsland.Links, LPos + 1);
    AIsland.Links[LPos].Cue := AIsland.Spans[0];
    AIsland.Links[LPos].Target := ATarget;
    AIsland.Links[LPos].Value := AValue;
    AIsland.Links[LPos].Support := ASupport;
    AIsland.Links[LPos].Conflict := AConflict;
    AIsland.Links[LPos].Stops := AStops;
  end;

  procedure BuildCloudCrossing(out AModel: TMuseModel;
    const AIdOffset: Cardinal);
  const
    CSpans = 'dsVBTGOCWR';
  var
    I: Integer;
  begin
    AModel := Default(TMuseModel);
    SetLength(AModel.Islands, Length(CSpans));
    SetLength(AModel.Clouds, Length(CSpans));
    for I := 0 to High(AModel.Islands) do
    begin
      AModel.Islands[I].Id := AIdOffset + Cardinal(I + 1);
      AModel.Islands[I].Spans := [Copy(CSpans, I + 1, 1)];
      AModel.Clouds[I].Id := AIdOffset + Cardinal(I + 1);
      AModel.Clouds[I].Level := 1;
      AModel.Clouds[I].Kind := ckSequence;
      AModel.Clouds[I].Sequence := AModel.Islands[I].Spans[0];
      AModel.Clouds[I].Support := 10;
      SetLength(AModel.Clouds[I].Members, 1);
      AModel.Clouds[I].Members[0].Span := AModel.Islands[I].Spans[0];
      AModel.Clouds[I].Members[0].IslandId := AModel.Islands[I].Id;
      AModel.Clouds[I].Members[0].Ordinal := 0;
      AModel.Clouds[I].Members[0].Support := 10;
      AModel.Clouds[I].Members[0].Trials := 10;
      AModel.Clouds[I].Members[0].Weight := 1000000;
    end;
    { Unconditional equal 50/50 island alternatives on V and G; clouds supply
      the sole contextual disambiguation (V|d->B, V|s->T, G|B->O, G|T->C),
      while W->R is completely independent of d/s clouds. }
    AddSpanLink(AModel.Islands[2], AModel.Islands[3].Id, 'B', 5, 5, 5);
    AddSpanLink(AModel.Islands[2], AModel.Islands[4].Id, 'T', 5, 5, 5);
    AddSpanLink(AModel.Islands[5], AModel.Islands[6].Id, 'O', 5, 5, 5);
    AddSpanLink(AModel.Islands[5], AModel.Islands[7].Id, 'C', 5, 5, 5);
    AddSpanLink(AModel.Islands[8], AModel.Islands[9].Id, 'R', 10, 0, 10);
    AddSpanLink(AModel.Islands[0], AModel.Islands[2].Id, 'V', 10, 0, 10);
    AddSpanLink(AModel.Islands[1], AModel.Islands[2].Id, 'V', 10, 0, 10);

    SetLength(AModel.Clouds[2].Links, 2);
    AModel.Clouds[2].Links[0].ConditionCloud := AModel.Clouds[0].Id;
    AModel.Clouds[2].Links[0].TargetCloud := AModel.Clouds[3].Id;
    AModel.Clouds[2].Links[0].TargetIsland := AModel.Islands[3].Id;
    AModel.Clouds[2].Links[0].TargetSpan := 'B';
    AModel.Clouds[2].Links[0].Scope := clsHistory;
    AModel.Clouds[2].Links[0].Support := 10;
    AModel.Clouds[2].Links[0].Trials := 10;
    AModel.Clouds[2].Links[0].Weight := 900000;
    AModel.Clouds[2].Links[0].Hard := True;

    AModel.Clouds[2].Links[1].ConditionCloud := AModel.Clouds[1].Id;
    AModel.Clouds[2].Links[1].TargetCloud := AModel.Clouds[4].Id;
    AModel.Clouds[2].Links[1].TargetIsland := AModel.Islands[4].Id;
    AModel.Clouds[2].Links[1].TargetSpan := 'T';
    AModel.Clouds[2].Links[1].Scope := clsHistory;
    AModel.Clouds[2].Links[1].Support := 10;
    AModel.Clouds[2].Links[1].Trials := 10;
    AModel.Clouds[2].Links[1].Weight := 900000;
    AModel.Clouds[2].Links[1].Hard := True;

    SetLength(AModel.Clouds[5].Links, 2);
    AModel.Clouds[5].Links[0].ConditionCloud := AModel.Clouds[3].Id;
    AModel.Clouds[5].Links[0].TargetCloud := AModel.Clouds[6].Id;
    AModel.Clouds[5].Links[0].TargetIsland := AModel.Islands[6].Id;
    AModel.Clouds[5].Links[0].TargetSpan := 'O';
    AModel.Clouds[5].Links[0].Scope := clsHistory;
    AModel.Clouds[5].Links[0].Support := 10;
    AModel.Clouds[5].Links[0].Trials := 10;
    AModel.Clouds[5].Links[0].Weight := 900000;
    AModel.Clouds[5].Links[0].Hard := True;

    AModel.Clouds[5].Links[1].ConditionCloud := AModel.Clouds[4].Id;
    AModel.Clouds[5].Links[1].TargetCloud := AModel.Clouds[7].Id;
    AModel.Clouds[5].Links[1].TargetIsland := AModel.Islands[7].Id;
    AModel.Clouds[5].Links[1].TargetSpan := 'C';
    AModel.Clouds[5].Links[1].Scope := clsHistory;
    AModel.Clouds[5].Links[1].Support := 10;
    AModel.Clouds[5].Links[1].Trials := 10;
    AModel.Clouds[5].Links[1].Weight := 900000;
    AModel.Clouds[5].Links[1].Hard := True;
  end;

begin
  BuildCloudCrossing(LModelV1, 0);
  BuildCloudCrossing(LModelV2, 100);
  LReaderV1 := TMemoryModelReader.Create('cloud-sess', 'v1', LModelV1);
  LReaderV2 := TMemoryModelReader.Create('cloud-sess', 'v2', LModelV2);
  LStore := TContextStore.Create;
  try
    LOptions := DefaultGenerationOptions;
    LOptions.CloudLookup := DefaultCloudLookupLimits;

    { Selective reopening via clouds: TCR -> BOR reopens only vehicle and gate
      while weather (W->R) stays untouched and original graph stays immutable. }
    LLayout := Default(TReplyGraph);
    SetLength(LLayout.Nodes, 3);
    for LIndex := 0 to 2 do
    begin
      LLayout.Nodes[LIndex].Parent := -1;
      LLayout.Nodes[LIndex].Cue := Copy('VGW', LIndex + 1, 1);
      LLayout.Nodes[LIndex].Open := True;
    end;
    LBase := RefineGraph(LReaderV1, 's', nil, LOptions, LLayout);
    Check((LBase.Reason = grComplete) and (LBase.Output = 'TCR') and
      (LBase.Nodes[0].CloudId = 5) and (LBase.Nodes[1].CloudId = 8) and
      (LBase.Nodes[2].CloudId = 0),
      'Initial cloud-guided crossing failed');
    LDawn := RefineGraph(LReaderV1, 'd', nil, LOptions, LBase);
    Check((LDawn.Reason = grComplete) and (LDawn.Output = 'BOR') and
      (LDawn.Reopened = 2) and (LDawn.Nodes[0].CloudId = 4) and
      (LDawn.Nodes[1].CloudId = 7) and (LDawn.Nodes[2].Value = 'R') and
      (LDawn.Nodes[2].Target = LBase.Nodes[2].Target) and
      (LBase.Output = 'TCR') and (LBase.Nodes[0].Value = 'T'),
      'Cloud feedback failed selective reopening or mutated prior graph');

    { Context branching and cross-revision rebind with v4 cloud bindings. }
    Check(StartContext(LReaderV1, 'W', LOptions, LParent, LDiagnostic) and
      (LParent.Graph.Output = 'R'),
      'Shared cloud session parent failed');
    LParent.Reference := LStore.Add(LParent);
    LParentBytes := EncodeContextSnapshot(LParent);
    Check(ContinueContext(LReaderV1, 'd', LOptions, LParent, LBranchA1,
      LDiagnostic) and (LBranchA1.Graph.Output = 'V'),
      'Dawn cloud branch turn 1 failed');
    Check(ContinueContext(LReaderV1, 'V', LOptions, LBranchA1, LBranchA,
      LDiagnostic) and (LBranchA.Graph.Output = 'B') and
      (LBranchA.Graph.Nodes[0].CloudId = 4) and
      (Length(LBranchA.Graph.ActiveClouds) > 0),
      'Dawn cloud branch turn 2 lost cloud conditioning');
    Check(ContinueContext(LReaderV1, 's', LOptions, LParent, LBranchB1,
      LDiagnostic) and (LBranchB1.Graph.Output = 'V'),
      'Site cloud branch turn 1 failed');
    Check(ContinueContext(LReaderV1, 'V', LOptions, LBranchB1, LBranchB,
      LDiagnostic) and (LBranchB.Graph.Output = 'T') and
      (LBranchB.Graph.Nodes[0].CloudId = 5),
      'Sibling cloud branch was polluted or lost cloud conditioning');
    { Two-turn identical suffix ('V') with masked cloud condition on dawn
      branch drops dawn cloud binding without altering prior turn snapshot. }
    LMaskOptions := LOptions;
    LMaskOptions.CloudMask.FromCloudId := 3;
    LMaskOptions.CloudMask.ConditionCloudId := 1;
    Check(ContinueContext(LReaderV1, 'V', LMaskOptions, LBranchA1,
      LBranchAMasked, LDiagnostic) and
      (LBranchAMasked.ParentReference = LBranchA1.Reference) and
      (LBranchAMasked.Graph.Nodes[0].CloudId = 0),
      'Masked two-turn continuation retained masked history cloud binding');
    Check(SameByteArrays(EncodeContextSnapshot(LParent), LParentBytes),
      'Cloud branching mutated its shared parent snapshot');
    CheckSnapshotRoundTrip(LBranchA);

    { Cross-revision rebind to v2 (IDs offset by +100) must strip v1 cloud IDs
      and rebind cleanly to v2's cloud IDs from authored bytes. }
    Check(RebindContext(LReaderV2, LOptions, LBranchA, LRebound,
      LDiagnostic) and LDiagnostic.Rebound and
      (not LRebound.NeutralRebind) and (LRebound.Revision = 'v2') and
      (LRebound.Graph.Output = 'B') and
      (LRebound.Graph.Nodes[0].CloudId = 104),
      'Cross-revision cloud rebind failed to rebind revision-local cloud IDs');
    CheckSnapshotRoundTrip(LRebound);
  finally
    LStore.Free;
    LReaderV2.Free;
    LReaderV1.Free;
  end;

  { Two-turn framed clsHistory session test: identical Turn-2 prompt ('P>')
    yields brief reply ('a') after brief Turn-1 history and detail reply ('b!')
    after detail Turn-1 history, with v5 snapshot persistence. }
  LModelV1 := Default(TMuseModel);
  SetLength(LModelV1.Islands, 6);
  LModelV1.Islands[0].Id := 1;
  LModelV1.Islands[0].Spans := ['brief'];
  LModelV1.Islands[1].Id := 2;
  LModelV1.Islands[1].Spans := ['detail'];
  LModelV1.Islands[2].Id := 3;
  LModelV1.Islands[2].Spans := ['ok'];
  LModelV1.Islands[3].Id := 4;
  LModelV1.Islands[3].Spans := ['P>'];
  LModelV1.Islands[4].Id := 5;
  LModelV1.Islands[4].Spans := ['a'];
  LModelV1.Islands[5].Id := 6;
  LModelV1.Islands[5].Spans := ['b!'];
  AddSpanLink(LModelV1.Islands[0], 3, 'ok', 10, 0, 10);
  AddSpanLink(LModelV1.Islands[1], 3, 'ok', 10, 0, 10);
  AddSpanLink(LModelV1.Islands[3], 5, 'a', 5, 5, 5);
  AddSpanLink(LModelV1.Islands[3], 6, 'b!', 5, 5, 5);
  SetLength(LModelV1.Clouds, 5);
  LModelV1.Clouds[0].Id := 1;
  LModelV1.Clouds[0].Level := 1;
  LModelV1.Clouds[0].Kind := ckSequence;
  LModelV1.Clouds[0].Sequence := 'brief';
  LModelV1.Clouds[0].Support := 10;
  SetLength(LModelV1.Clouds[0].Members, 2);
  LModelV1.Clouds[0].Members[0].Span := 'br';
  LModelV1.Clouds[0].Members[0].IslandId := 1;
  LModelV1.Clouds[0].Members[0].Support := 10;
  LModelV1.Clouds[0].Members[0].Trials := 10;
  LModelV1.Clouds[0].Members[0].Weight := 1000000;
  LModelV1.Clouds[0].Members[1].Span := 'brief';
  LModelV1.Clouds[0].Members[1].IslandId := 1;
  LModelV1.Clouds[0].Members[1].Support := 10;
  LModelV1.Clouds[0].Members[1].Trials := 10;
  LModelV1.Clouds[0].Members[1].Weight := 1000000;
  LModelV1.Clouds[1].Id := 2;
  LModelV1.Clouds[1].Level := 1;
  LModelV1.Clouds[1].Kind := ckSequence;
  LModelV1.Clouds[1].Sequence := 'detail';
  LModelV1.Clouds[1].Support := 10;
  SetLength(LModelV1.Clouds[1].Members, 2);
  LModelV1.Clouds[1].Members[0].Span := 'de';
  LModelV1.Clouds[1].Members[0].IslandId := 2;
  LModelV1.Clouds[1].Members[0].Support := 10;
  LModelV1.Clouds[1].Members[0].Trials := 10;
  LModelV1.Clouds[1].Members[0].Weight := 1000000;
  LModelV1.Clouds[1].Members[1].Span := 'detail';
  LModelV1.Clouds[1].Members[1].IslandId := 2;
  LModelV1.Clouds[1].Members[1].Support := 10;
  LModelV1.Clouds[1].Members[1].Trials := 10;
  LModelV1.Clouds[1].Members[1].Weight := 1000000;
  LModelV1.Clouds[2].Id := 3;
  LModelV1.Clouds[2].Level := 1;
  LModelV1.Clouds[2].Kind := ckSequence;
  LModelV1.Clouds[2].Sequence := 'P>';
  LModelV1.Clouds[2].Support := 10;
  SetLength(LModelV1.Clouds[2].Members, 1);
  LModelV1.Clouds[2].Members[0].Span := 'P>';
  LModelV1.Clouds[2].Members[0].IslandId := 4;
  LModelV1.Clouds[2].Members[0].Support := 10;
  LModelV1.Clouds[2].Members[0].Trials := 10;
  LModelV1.Clouds[2].Members[0].Weight := 1000000;
  SetLength(LModelV1.Clouds[2].Links, 2);
  LModelV1.Clouds[2].Links[0].ConditionCloud := 1;
  LModelV1.Clouds[2].Links[0].TargetCloud := 4;
  LModelV1.Clouds[2].Links[0].TargetIsland := 5;
  LModelV1.Clouds[2].Links[0].TargetSpan := 'a';
  LModelV1.Clouds[2].Links[0].Scope := clsHistory;
  LModelV1.Clouds[2].Links[0].Support := 10;
  LModelV1.Clouds[2].Links[0].Trials := 10;
  LModelV1.Clouds[2].Links[0].Weight := 900000;
  LModelV1.Clouds[2].Links[0].Hard := True;
  LModelV1.Clouds[2].Links[1].ConditionCloud := 2;
  LModelV1.Clouds[2].Links[1].TargetCloud := 5;
  LModelV1.Clouds[2].Links[1].TargetIsland := 6;
  LModelV1.Clouds[2].Links[1].TargetSpan := 'b!';
  LModelV1.Clouds[2].Links[1].Scope := clsHistory;
  LModelV1.Clouds[2].Links[1].Support := 10;
  LModelV1.Clouds[2].Links[1].Trials := 10;
  LModelV1.Clouds[2].Links[1].Weight := 900000;
  LModelV1.Clouds[2].Links[1].Hard := True;
  LModelV1.Clouds[3].Id := 4;
  LModelV1.Clouds[3].Level := 1;
  LModelV1.Clouds[3].Kind := ckSequence;
  LModelV1.Clouds[3].Sequence := 'a';
  LModelV1.Clouds[3].Support := 10;
  SetLength(LModelV1.Clouds[3].Members, 1);
  LModelV1.Clouds[3].Members[0].Span := 'a';
  LModelV1.Clouds[3].Members[0].IslandId := 5;
  LModelV1.Clouds[3].Members[0].Support := 10;
  LModelV1.Clouds[3].Members[0].Trials := 10;
  LModelV1.Clouds[3].Members[0].Weight := 1000000;
  LModelV1.Clouds[4].Id := 5;
  LModelV1.Clouds[4].Level := 1;
  LModelV1.Clouds[4].Kind := ckSequence;
  LModelV1.Clouds[4].Sequence := 'b!';
  LModelV1.Clouds[4].Support := 10;
  SetLength(LModelV1.Clouds[4].Members, 1);
  LModelV1.Clouds[4].Members[0].Span := 'b!';
  LModelV1.Clouds[4].Members[0].IslandId := 6;
  LModelV1.Clouds[4].Members[0].Support := 10;
  LModelV1.Clouds[4].Members[0].Trials := 10;
  LModelV1.Clouds[4].Members[0].Weight := 1000000;

  LReaderV1 := TMemoryModelReader.Create('framed-turn', 'v1', LModelV1);
  try
    LOptions := DefaultGenerationOptions;
    LOptions.CloudLookup := DefaultCloudLookupLimits;
    Check(StartContext(LReaderV1, 'brief', LOptions, LBranchA1, LDiagnostic) and
      (LBranchA1.Graph.Output = 'ok'),
      'Framed brief Turn 1 failed');
    Check(ContinueContext(LReaderV1, 'P>', LOptions, LBranchA1, LBranchA,
      LDiagnostic) and (LBranchA.Graph.Output = 'a') and
      (LBranchA.Graph.Nodes[0].CloudId = 4),
      'Framed brief Turn 2 did not select short clsHistory reply');
    Check(StartContext(LReaderV1, 'detail', LOptions, LBranchB1, LDiagnostic) and
      (LBranchB1.Graph.Output = 'ok'),
      'Framed detail Turn 1 failed');
    Check(ContinueContext(LReaderV1, 'P>', LOptions, LBranchB1, LBranchB,
      LDiagnostic) and (LBranchB.Graph.Output = 'b!') and
      (LBranchB.Graph.Nodes[0].CloudId = 5),
      'Framed detail Turn 2 did not select detail clsHistory reply');
    CheckSnapshotRoundTrip(LBranchA);
    CheckSnapshotRoundTrip(LBranchB);
  finally
    LReaderV1.Free;
  end;
end;

begin
  if ParamCount = 0 then
  begin
    Run;
    CheckGraphContinuation;
    CheckContextCloudVersions;
    CheckCloudSessions;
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
