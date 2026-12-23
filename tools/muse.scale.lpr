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
  muse.learning;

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
    FRemaining: Int64;
  public
    property Remaining: Int64 read FRemaining write FRemaining;
    function Read(var ABuffer; ACount: Integer): Integer; override;
  end;

{$IFDEF WINDOWS}
function GetProcessMemoryInfo(const AProcess: THandle; ACounters: Pointer;
  ASize: DWORD): LongBool; stdcall; external 'psapi.dll' name 'GetProcessMemoryInfo';
{$ENDIF}

function TPrefix.Read(var ABuffer; ACount: Integer): Integer;
begin
  if FRemaining < ACount then
  begin
    ACount := FRemaining;
  end;
  Result := inherited Read(ABuffer, ACount);
  Dec(FRemaining, Result);
end;

procedure Measure(const APath: String; const ALength: Int64);
var
  LInput: TPrefix;
  LSource: TLearningSource;
  LResult: TLearningResult;
  LStart: QWord;
  LElapsed: QWord;
  {$IFDEF WINDOWS}
  LCounters: TMemoryCounters;
  {$ENDIF}
begin
  LInput := TPrefix.Create(APath, fmOpenRead or fmShareDenyWrite);
  try
    if (ALength < 1) or (ALength > LInput.Size) then
    begin
      raise ERangeError.Create('Requested prefix is outside training file');
    end;
    LInput.Remaining := ALength;
    LSource.ContentId := 'training';
    LSource.Stream := LInput;
    LSource.Selected := True;
    LStart := GetTickCount64;
    LResult := LearnIslands([LSource], DefaultLearningLimits);
    LElapsed := GetTickCount64 - LStart;
    if (LResult.SelectedBytes <> ALength) or (LInput.Remaining <> 0) or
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
  finally
    LInput.Free;
  end;
end;

begin
  if ParamCount <> 2 then
  begin
    raise EArgumentException.Create('Expected training file and byte count');
  end;
  Measure(ParamStr(1), StrToInt64(ParamStr(2)));
end.
