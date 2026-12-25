(*
Copyright (c) 2026 mr-highball
SPDX-License-Identifier: LicenseRef-Muse-NC-1.0
Muse - noncommercial research and use with attribution.
Commercial use requires written permission. See LICENSE and NOTICE.md.
*)
program MuseScale;

{$mode delphi}
{$H+}

uses
  {$IFDEF UNIX}
  cthreads,
  {$ENDIF}
  Classes,
  SysUtils,
  {$IFDEF WINDOWS}
  Windows,
  {$ENDIF}
  argo.store,
  muse.clouds,
  muse.learning,
  muse.model;

type
  {$IFDEF WINDOWS}
  TMemoryCounters = record
    Size: DWORD;
    PageFaultCount: DWORD;
    PeakWorkingSetSize: PtrUInt;
    OtherCounters: array[0..6] of PtrUInt;
  end;
  {$ENDIF}
  TPrefix = class(TFileStream)
  private
    FLimit: Int64;
  protected
    function GetSize: Int64; override;
  public
    property Limit: Int64 read FLimit write FLimit;
    function Read(var ABuffer; ACount: Integer): Integer; override;
  end;

{$IFDEF WINDOWS}
function GetProcessMemoryInfo(const AProcess: THandle; ACounters: Pointer;
  ASize: DWORD): LongBool; stdcall; external 'psapi.dll' name 'GetProcessMemoryInfo';
{$ENDIF}

function TPrefix.GetSize: Int64;
begin
  Result := FLimit;
end;

function TPrefix.Read(var ABuffer; ACount: Integer): Integer;
var
  LRemaining: Int64;
begin
  { Cloud learning revisits the stream. Every seek must see the same EOF. }
  LRemaining := FLimit - Position;
  if LRemaining <= 0 then
  begin
    Exit(0);
  end;
  if LRemaining < ACount then
  begin
    ACount := LRemaining;
  end;
  Result := inherited Read(ABuffer, ACount);
end;

procedure Publish(const ARoot, AModelId, ARevision: String; const AModel: TMuseModel);
var
  LCloud: TMuseCloud;
  LError: String;
  LObligations: Int64;
  LReader: TArgoStore;
  LStart: QWord;
begin
  LObligations := 0;
  for LCloud in AModel.Clouds do
  begin
    Inc(LObligations, Length(LCloud.Obligations));
  end;
  LStart := GetTickCount64;
  if not ForceDirectories(ARoot) or
    not TArgoWriter.WriteModel(ARoot, AModelId, ARevision, AModel, LError) then
  begin
    raise EWriteError.Create('Atlas publication failed ' + LError);
  end;
  LReader := TArgoStore.Create(ARoot, ARevision, 256);
  try
    if LReader.FullValidation(LError) <> rsReady then
    begin
      raise EReadError.Create('Atlas validation failed ' + LError);
    end;
    WriteLn('cloud-version=', CloudLearningVersion, ' clouds=', Length(AModel.Clouds),
      ' obligations=', LObligations, ' publish-validate-ms=', GetTickCount64 - LStart);
  finally
    LReader.Free;
  end;
end;

procedure Measure(const APath: String; const ALength: Int64);
var
  LInput: TPrefix;
  LSource: TLearningSource;
  LResult: TLearningResult;
  LCloudStats: TCloudLearnStats;
  LModel: TMuseModel;
  LLimits: TLearningLimits;
  LStart: QWord;
  LElapsed: QWord;
  {$IFDEF WINDOWS}
  LCounters: TMemoryCounters;
  {$ENDIF}
begin
  LInput := TPrefix.Create(APath, fmOpenRead or fmShareDenyWrite);
  try
    if ALength < 1 then
    begin
      raise ERangeError.Create('Requested prefix is outside training file');
    end;
    LInput.Limit := ALength;
    LSource.ContentId := 'training';
    LSource.Stream := LInput;
    LSource.Selected := True;
    LStart := GetTickCount64;
    if ParamCount = 5 then
    begin
      LLimits := DefaultLearningLimits;
      LLimits.Workers := 4;
      LModel := LearnModel([LSource], LLimits, DefaultCloudLearnOptions,
        LResult, LCloudStats);
    end
    else
    begin
      LResult := LearnIslands([LSource], DefaultLearningLimits);
    end;
    LElapsed := GetTickCount64 - LStart;
    if (LResult.SelectedBytes <> ALength) or (LInput.Position <> ALength) or
      (LResult.Consolidated + Length(LResult.Islands) <> Length(LResult.Evidence)) or
      (Length(LResult.Evidence) > DefaultMaximumEvidence) or
      (Length(LResult.LinkEvidence) > DefaultMaximumLinks) or
      ((ALength = 300) and (LResult.PrunedLinks + LResult.PrunedEvidence <> 0)) then
    begin
      raise EInvalidOperation.Create('Learning limits or source framing violated');
    end;
    Write('bytes=', ALength, ' ms=', LElapsed, ' spans=', Length(LResult.Evidence),
      ' links=', Length(LResult.LinkEvidence), ' islands=', Length(LResult.Islands),
      ' largest=', LResult.LargestIsland, ' rounds=', LResult.ConsolidationRounds,
      ' prunedSpans=', LResult.PrunedEvidence, ' prunedLinks=', LResult.PrunedLinks,
      ' sampledOut=', LResult.DroppedProvenance);
    {$IFDEF WINDOWS}
    LCounters := Default(TMemoryCounters);
    LCounters.Size := SizeOf(LCounters);
    if GetProcessMemoryInfo(GetCurrentProcess, @LCounters, SizeOf(LCounters)) then
    begin
      Write(' peakWorkingBytes=', LCounters.PeakWorkingSetSize);
    end;
    {$ENDIF}
    WriteLn(' sha256=', LResult.SourceDigests[0]);
    WriteLn('adaptive=', LResult.Adaptive, ' workers=', LResult.WorkersUsed,
      ' internalStops=', LResult.InternalStops, ' diskEvidenceBytes=', LResult.EvidenceBytes);
    if ParamCount = 5 then
    begin
      Publish(ParamStr(3), ParamStr(4), ParamStr(5), LModel);
    end;
  finally
    LInput.Free;
  end;
end;

begin
  if not (ParamCount in [2, 5]) then
  begin
    raise EArgumentException.Create('Expected FILE BYTES [ARGO_ROOT MODEL REVISION]');
  end;
  Measure(ParamStr(1), StrToInt64(ParamStr(2)));
end.
