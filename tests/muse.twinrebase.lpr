(*
Copyright (c) 2026 mr-highball
SPDX-License-Identifier: LicenseRef-Muse-NC-1.0
Muse - noncommercial research and use with attribution.
Commercial use requires written permission. See LICENSE and NOTICE.md.
*)
program MuseTwinRebase;

{$mode delphi}
{$H+}

uses
  {$IFDEF UNIX}
  cthreads,
  {$ENDIF}
  SysUtils,
  muse.checks,
  muse.generation,
  muse.lookup,
  muse.model,
  muse.termination;

type
  TProbeState = class(TInterfacedObject, IStopState)
  public
    Advances: Integer;
  end;

  TBoundaryProbe = class(TInterfacedObject, IStopProvider,
    IStopBoundaryProvider)
  private
    FBoundaryParents: Integer;
    FLineageChecks: Integer;
    FLastBoundaryParent: Integer;
  public
    function Name: String;
    function NeedsTopology: Boolean;
    procedure Evaluate(const AStep: TStopStep; const AParent: IStopState;
      out AChild: IStopState; out AVote: TStopVote);
    property BoundaryParents: Integer read FBoundaryParents;
    property LineageChecks: Integer read FLineageChecks;
  end;

function TBoundaryProbe.Name: String;
begin
  Result := 'twin-boundary';
end;

function TBoundaryProbe.NeedsTopology: Boolean;
begin
  Result := False;
end;

procedure TBoundaryProbe.Evaluate(const AStep: TStopStep;
  const AParent: IStopState; out AChild: IStopState; out AVote: TStopVote);
var
  LParent: TProbeState;
  LState: TProbeState;
begin
  AVote := Default(TStopVote);
  LState := TProbeState.Create;
  if AParent = nil then
  begin
    LState.Advances := 1;
  end
  else
  begin
    LParent := AParent as TProbeState;
    LState.Advances := LParent.Advances + 1;
    if AStep.Choice.Link.Value = '' then
    begin
      Inc(FBoundaryParents);
      FLastBoundaryParent := LParent.Advances;
    end
    else if FLastBoundaryParent > 0 then
    begin
      Check(LParent.Advances = FLastBoundaryParent,
        'Boundary probe child advanced the emitted provider lineage twice');
      Inc(FLineageChecks);
      FLastBoundaryParent := 0;
    end;
  end;
  AChild := LState;
  if AStep.Choice.Link.Value = '' then
  begin
    AVote.Directive := sdSoft;
    AVote.StopChance := 0.01;
    AVote.Confidence := 1.0;
  end;
end;

procedure AddLink(var AIsland: TMuseIsland; const ATarget: Cardinal;
  const AValue: RawByteString; const ASupport, AStops: Int64);
var
  LLink: TIslandLink;
begin
  LLink := Default(TIslandLink);
  LLink.Target := ATarget;
  LLink.Cue := AIsland.Spans[0];
  LLink.Value := AValue;
  LLink.Support := ASupport;
  LLink.Stops := AStops;
  SetLength(AIsland.Links, Length(AIsland.Links) + 1);
  AIsland.Links[High(AIsland.Links)] := LLink;
end;

function ChainModel: TMuseIslands;
begin
  Result := nil;
  SetLength(Result, 4);
  Result[0].Id := 1;
  Result[0].Spans := ['A'];
  Result[1].Id := 2;
  Result[1].Spans := ['B'];
  Result[2].Id := 3;
  Result[2].Spans := ['C'];
  Result[3].Id := 4;
  Result[3].Spans := ['D'];
  AddLink(Result[0], 2, 'B', 10, 9);
  AddLink(Result[1], 3, 'C', 10, 9);
  AddLink(Result[2], 4, 'D', 10, 10);
end;

function Policy(const AProbe: TBoundaryProbe; const AShared: Boolean;
  const ASoft: Boolean; const ACap: Integer): TStopPolicy;
begin
  Result := Default(TStopPolicy);
  Result.Mode := smExplore;
  Result.AllowSoftDirectives := ASoft;
  Result.SharedBoundaries := AShared;
  Result.MaxSoftBoundaryProbes := ACap;
  Result.UseLearnedPrior := False;
  AddStopProvider(Result, AProbe, 1.0);
end;

function Run(const AReader: TMuseReader; const APolicy: TStopPolicy;
  out ATrace: TStopTrace): TReplyGraph;
var
  LOptions: TGenerationOptions;
begin
  LOptions := BaselineGenerationOptions;
  LOptions.Lookup.Depth := 2;
  LOptions.MaxRounds := 4;
  LOptions.MaxBytes := 4;
  Result := GenerateWithStopping(AReader, 'A', nil, LOptions, APolicy, ATrace);
end;

procedure CheckSoftRebase(const AReader: TMuseReader);
var
  LCapped: TReplyGraph;
  LOpen: TReplyGraph;
  LProbe: TBoundaryProbe;
  LTrace: TStopTrace;
begin
  LProbe := TBoundaryProbe.Create;
  LCapped := Run(AReader, Policy(LProbe, True, True, 0), LTrace);
  Check(LCapped.Output = 'B',
    'Zero soft-boundary probe cap did not preserve the early terminal');
  Check((LTrace.SoftBoundaryProbes = 0) and
    (LTrace.SoftBoundarySkipped > 0) and (LTrace.BoundariesFused = 0),
    'Zero soft-boundary probe cap was not observable');

  LProbe := TBoundaryProbe.Create;
  LOpen := Run(AReader, Policy(LProbe, True, True, -1), LTrace);
  Check(LOpen.Output = 'BCD',
    'Shared boundary votes did not reopen the supported live path');
  Check((LTrace.SoftBoundaryProbes >= 2) and
    (LTrace.SoftBoundarySkipped = 0) and (LTrace.BoundariesFused >= 2),
    'Uncapped boundary rescue did not report probes and fused decisions');
  Check((Length(LTrace.Steps) = 3) and LTrace.Steps[0].Fused and
    LTrace.Steps[1].Fused,
    'Selected trace did not retain fused twin decisions');
  Check((LProbe.BoundaryParents >= 2) and (LProbe.LineageChecks >= 2),
    'Boundary provider lineage was not checked across emitted bytes');
end;

procedure CheckLegacyParity(const AReader: TMuseReader);
var
  LHardA: TReplyGraph;
  LHardB: TReplyGraph;
  LLegacy: TReplyGraph;
  LProbe: TBoundaryProbe;
  LShared: TReplyGraph;
  LTrace: TStopTrace;
begin
  LProbe := TBoundaryProbe.Create;
  LLegacy := Run(AReader, Policy(LProbe, False, True, -1), LTrace);
  Check((LLegacy.Output = 'B') and (LTrace.SoftBoundaryProbes = 0) and
    (LTrace.BoundariesFused = 0),
    'Disabled shared boundaries changed the legacy soft result');

  LProbe := TBoundaryProbe.Create;
  LHardA := Run(AReader, Policy(LProbe, False, False, -1), LTrace);
  LProbe := TBoundaryProbe.Create;
  LHardB := Run(AReader, Policy(LProbe, True, False, -1), LTrace);
  Check((LHardA.Output = LHardB.Output) and
    (LHardA.Reason = LHardB.Reason) and
    (LHardA.Diagnostics.Budget = LHardB.Diagnostics.Budget) and
    (LTrace.SoftBoundaryProbes = 0) and (LTrace.BoundariesFused = 0),
    'Shared-boundary configuration changed legacy hard behavior');

  LProbe := TBoundaryProbe.Create;
  LShared := Run(AReader, Policy(LProbe, True, True, 1), LTrace);
  Check((LTrace.SoftBoundaryProbes = 1) and
    (LTrace.SoftBoundarySkipped > 0) and (LShared.Output <> 'BCD'),
    'Finite soft-boundary probe cap was not enforced');
end;

procedure Main;
var
  LReader: TMemoryModelReader;
begin
  LReader := TMemoryModelReader.Create('twin-rebase', 'v1', ChainModel, 8);
  try
    CheckSoftRebase(LReader);
    CheckLegacyParity(LReader);
  finally
    LReader.Free;
  end;
  WriteLn('PASS shared boundary votes rebase WFC twins exactly once');
end;

begin
  Main;
end.
