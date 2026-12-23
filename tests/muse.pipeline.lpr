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
  Classes,
  SysUtils,
  argo.store,
  muse.model,
  muse.context,
  muse.generation,
  muse.training,
  muse.checks;

procedure SaveBranch(const AReader: TArgoStore; const AStore: TContextStore;
  const APrompt, AExpected: RawByteString; const AFileName: String);
var
  LSnapshot: TContextSnapshot;
  LMessage: TContextDiagnostic;
  LBytes: TBytes;
  LFile: TFileStream;
begin
  Check(StartContext(AReader, APrompt, DefaultGenerationOptions, LSnapshot, LMessage),
    'Cannot start conversation');
  Check((LSnapshot.Graph.Reason = grComplete) and (LSnapshot.Graph.Output = AExpected),
    'Unseen prompt chose the wrong first reply');
  LSnapshot.Reference := AStore.Add(LSnapshot);
  LBytes := EncodeContextSnapshot(LSnapshot);
  LFile := TFileStream.Create(AFileName, fmCreate);
  try
    LFile.WriteBuffer(LBytes[0], Length(LBytes));
  finally
    LFile.Free;
  end;
end;

procedure Prepare(const ARoot: String);
var
  LIslands: TMuseIslands;
  LError: String;
  LReader: TArgoStore;
  LStore: TContextStore;
begin
  { Only this process ever receives the four raw source streams. }
  LIslands := Train(['aQX', 'bQY', 'XP'#0, 'YP'#255], 1, 4);
  if not TArgoWriter.WriteModel(ARoot, 'demo', 'v1', LIslands, LError) then
  begin
    raise Exception.Create(LError);
  end;
  LIslands := nil;
  LReader := TArgoStore.Create(ARoot, 'v1');
  try
    Check(LReader.FullValidation(LError) = rsReady, 'Staged model failed validation');
    LStore := TContextStore.Create;
    try
      SaveBranch(LReader, LStore, 'a~Q', 'X', ARoot + '/first.ctx');
      SaveBranch(LReader, LStore, 'b~Q', 'Y', ARoot + '/second.ctx');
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
  LFile: TFileStream;
  LBytes: TBytes;
  LParent: TContextSnapshot;
  LChild: TContextSnapshot;
  LMessage: TContextDiagnostic;
  LError: String;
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
  Check(ContinueContext(AReader, 'P', DefaultGenerationOptions, LParent, LChild, LMessage),
    'Cannot resume conversation');
  Check((LChild.Graph.Reason = grComplete) and (LChild.Graph.Output = AExpected),
    'The previous reply did not influence the follow-up');
  Check((LChild.ParentReference = LParent.Reference) and
    (LChild.Graph.Nodes[0].Given = LParent.Graph.Output), 'Wrong branch evidence');
  WriteLn('parent=', LParent.Graph.Output, ' prompt=P output=', IntToHex(Ord(AExpected[1]), 2));
end;

procedure Verify(const ARoot: String);
var
  LReader: TArgoStore;
  LIsland: TMuseIsland;
  LId: Cardinal;
begin
  LReader := TArgoStore.Create(ARoot, 'v1', 64);
  try
    Check((LReader.OpenStatus = rsReady) and (LReader.Stats.DecodedIslands = 0),
      'Opening a revision eagerly decoded its contents');
    Check(LReader.FindSpan('P', LId) = rsReady, 'Lost span index after restart');
    Check(LReader.ReadIsland(LId, LIsland) = rsReady, 'Cold read failed');
    LId := LIsland.Links[0].Target;
    Check(LReader.ReadIsland(LId, LIsland) = rsReady, 'Linked island failed');
    Check(LReader.Stats.DecodedIslands = 2, 'Unrelated islands were decoded');
    Resume(LReader, ARoot + '/first.ctx', #0);
    Resume(LReader, ARoot + '/second.ctx', #255);
    WriteLn('PASS cold Argo restart and context-dependent binary replies');
  finally
    LReader.Free;
  end;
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
