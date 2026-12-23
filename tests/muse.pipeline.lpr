(*
Copyright (c) 2026 mr-highball
SPDX-License-Identifier: LicenseRef-Muse-NC-1.0
Muse - noncommercial research and use with attribution.
Commercial use requires written permission. See LICENSE and NOTICE.md.
*)
program MusePipeline;

{$mode delphi}
{$H+}

uses
  {$IFDEF UNIX}
  cthreads,
  {$ENDIF}
  Classes,
  SysUtils,
  argo.store,
  muse.model,
  muse.context,
  muse.generation,
  muse.training,
  muse.checks;

procedure WriteSnapshot(const ASnapshot: TContextSnapshot;
  const AFileName: String);
var
  LBytes: TBytes;
  LFile: TFileStream;
begin
  LBytes := EncodeContextSnapshot(ASnapshot);
  LFile := TFileStream.Create(AFileName, fmCreate);
  try
    LFile.WriteBuffer(LBytes[0], Length(LBytes));
  finally
    LFile.Free;
  end;
end;

procedure SaveCrossingFork(const AReader: TArgoStore;
  const AStore: TContextStore; const ARoot: String);
var
  LAfter: TBytes;
  LBefore: TBytes;
  LBranch: TContextSnapshot;
  LDiagnostic: TContextDiagnostic;
  LParent: TContextSnapshot;
begin
  Check(StartContext(AReader, 'base~R', DefaultGenerationOptions,
    LParent, LDiagnostic), 'Cannot start shared crossing parent');
  Check(LParent.Graph.Output = 'Z', 'Shared crossing parent changed');
  LParent.Reference := AStore.Add(LParent);
  LBefore := EncodeContextSnapshot(LParent);
  Check(ContinueContext(AReader, 'dawn~Q', DefaultGenerationOptions,
    LParent, LBranch, LDiagnostic), 'Cannot fork dawn branch');
  Check(LBranch.Graph.Output = 'X', 'Dawn fork chose the wrong reply');
  WriteSnapshot(LBranch, ARoot + '/first.ctx');
  Check(ContinueContext(AReader, 'train~Q', DefaultGenerationOptions,
    LParent, LBranch, LDiagnostic), 'Cannot fork train branch');
  Check(LBranch.Graph.Output = 'Y', 'Train fork chose the wrong reply');
  WriteSnapshot(LBranch, ARoot + '/second.ctx');
  LAfter := EncodeContextSnapshot(LParent);
  Check((Length(LBefore) = Length(LAfter)) and
    CompareMem(@LBefore[0], @LAfter[0], Length(LBefore)),
    'Crossing fork rewrote its shared parent');
end;

procedure Prepare(const ARoot: String);
var
  LIslands: TMuseIslands;
  LError: String;
  LReader: TArgoStore;
  LStore: TContextStore;
begin
  { Only this process ever receives the four raw source streams. }
  LIslands := Train(['baseRZ', 'dawnQX', 'trainQY', 'XP'#0,
    'YP'#255], 1, 8);
  if not TArgoWriter.WriteModel(ARoot, 'demo', 'v1', LIslands, LError) then
  begin
    raise Exception.Create(LError);
  end;
  LIslands := nil;
  { A separately published revision has deliberately shifted training order so
    persisted island identities cannot be assumed stable by a context. }
  LIslands := Train(['zzZ', 'trainQY', 'baseRZ', 'dawnQX', 'XP'#0,
    'YP'#255, 'dawnMfoo', 'trainMfoo'], 1, 8);
  if not TArgoWriter.WriteModel(ARoot, 'demo', 'v2', LIslands, LError) then
  begin
    raise Exception.Create(LError);
  end;
  LIslands := nil;
  LReader := TArgoStore.Create(ARoot, 'v1');
  try
    Check(LReader.FullValidation(LError) = rsReady, 'Staged model failed validation');
    LStore := TContextStore.Create;
    try
      SaveCrossingFork(LReader, LStore, ARoot);
    finally
      LStore.Free;
    end;
  finally
    LReader.Free;
  end;
end;

procedure Resume(const AReader: TArgoStore; const AFileName: String;
  const AExpected: RawByteString);
var
  LAfterBytes: TBytes;
  LFile: TFileStream;
  LBytes: TBytes;
  LParent: TContextSnapshot;
  LParentBytes: TBytes;
  LChild: TContextSnapshot;
  LMessage: TContextDiagnostic;
  LError: String;
  LIsland: TMuseIsland;
  LNode: TReplyNode;
begin
  LFile := TFileStream.Create(AFileName, fmOpenRead);
  try
    Check((LFile.Size > 0) and (LFile.Size <= MaximumContextBytes), 'Invalid fixture length');
    SetLength(LBytes, LFile.Size);
    LFile.ReadBuffer(LBytes[0], Length(LBytes));
  finally
    LFile.Free;
  end;
  Check(DecodeContextSnapshot(LBytes, LParent, LError), 'Invalid saved context');
  LParentBytes := EncodeContextSnapshot(LParent);
  Check(ContinueContext(AReader, 'P', DefaultGenerationOptions, LParent, LChild, LMessage),
    'Cannot resume conversation');
  Check((LChild.Graph.Reason = grComplete) and (LChild.Graph.Output = AExpected),
    'The previous reply did not influence the follow-up');
  Check((LChild.ParentReference = LParent.Reference) and
    (LChild.Graph.Nodes[0].Given = LParent.Graph.Output), 'Wrong branch evidence');
  LAfterBytes := EncodeContextSnapshot(LParent);
  Check((Length(LParentBytes) = Length(LAfterBytes)) and
    CompareMem(@LParentBytes[0], @LAfterBytes[0], Length(LParentBytes)),
    'Restarted fork rewrote its parent');
  if LParent.Revision <> AReader.Revision then
  begin
    Check(LMessage.Rebound and (LChild.Revision = AReader.Revision),
      'Cross-revision branch did not report its new target');
  end;
  for LNode in LChild.Graph.Nodes do
  begin
    Check((LNode.Source = 0) or
      (AReader.ReadIsland(LNode.Source, LIsland) = rsReady),
      'Active source binding does not belong to target revision');
    Check((LNode.Target = 0) or
      (AReader.ReadIsland(LNode.Target, LIsland) = rsReady),
      'Active target binding does not belong to target revision');
  end;
  WriteLn('parent=', LParent.Graph.Output, ' prompt=P output=', IntToHex(Ord(AExpected[1]), 2));
end;

procedure Verify(const ARoot: String);
var
  LBefore: TBytes;
  LAfter: TBytes;
  LFile: TFileStream;
  LReaderV2: TArgoStore;
  LReader: TArgoStore;
  LIsland: TMuseIsland;
  LId: Cardinal;
  LV1Count: Cardinal;
begin
  LFile := TFileStream.Create(ARoot + '/revisions/v1/manifest.argo', fmOpenRead);
  try
    SetLength(LBefore, LFile.Size);
    if Length(LBefore) > 0 then
    begin
      LFile.ReadBuffer(LBefore[0], Length(LBefore));
    end;
  finally
    LFile.Free;
  end;
  LReader := TArgoStore.Create(ARoot, 'v1', 64);
  try
    Check((LReader.OpenStatus = rsReady) and (LReader.Stats.DecodedIslands = 0),
      'Opening a revision eagerly decoded its contents');
    LV1Count := LReader.IslandCount;
    Check(LReader.FindSpan('P', LId) = rsReady, 'Lost span index after restart');
    Check(LReader.ReadIsland(LId, LIsland) = rsReady, 'Cold read failed');
    LId := LIsland.Links[0].Target;
    Check(LReader.ReadIsland(LId, LIsland) = rsReady, 'Linked island failed');
    Check(LReader.Stats.DecodedIslands = 2, 'Unrelated islands were decoded');
    Resume(LReader, ARoot + '/first.ctx', #0);
    Resume(LReader, ARoot + '/second.ctx', #255);
  finally
    LReader.Free;
  end;
  LReaderV2 := TArgoStore.Create(ARoot, 'v2', 64);
  try
    Check(LReaderV2.OpenStatus = rsReady, 'Second real Argo revision failed');
    Check(LReaderV2.IslandCount <> LV1Count,
      'Prepared revisions did not change learned island membership');
    Resume(LReaderV2, ARoot + '/first.ctx', #0);
    Resume(LReaderV2, ARoot + '/second.ctx', #255);
  finally
    LReaderV2.Free;
  end;
  LFile := TFileStream.Create(ARoot + '/revisions/v1/manifest.argo', fmOpenRead);
  try
    SetLength(LAfter, LFile.Size);
    if Length(LAfter) > 0 then
    begin
      LFile.ReadBuffer(LAfter[0], Length(LAfter));
    end;
  finally
    LFile.Free;
  end;
  Check((Length(LBefore) = Length(LAfter)) and
    ((Length(LBefore) = 0) or CompareMem(@LBefore[0], @LAfter[0], Length(LBefore))),
    'Context branching modified the immutable Argo manifest');
  WriteLn('PASS cold multi-revision Argo restart and binary context replies');
end;

begin
  if ParamStr(1) = 'emit' then
  begin
    Prepare(ParamStr(2));
  end
  else if ParamStr(1) = 'verify' then
  begin
    Verify(ParamStr(2));
  end
  else
  begin
    raise EArgumentException.Create('Expected emit or verify and an Argo directory');
  end;
end.
