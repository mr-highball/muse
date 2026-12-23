(*
Copyright (c) 2026 mr-highball
SPDX-License-Identifier: LicenseRef-Muse-NC-1.0
Muse - noncommercial research and use with attribution.
Commercial use requires written permission. See LICENSE and NOTICE.md.
*)
program MuseStageScale;

{$mode delphi}
{$H+}

uses
  {$IFDEF UNIX}
  cthreads,
  {$ENDIF}
  Classes,
  SysUtils,
  argo.store,
  muse.learning,
  muse.model,
  muse.revisions,
  muse.revisions.argo,
  muse.revisions.learning,
  {$IFDEF MSWINDOWS}
  Windows;
  {$ELSE}
  BaseUnix;
  {$ENDIF}

type
  TInt64Array = array of Int64;
  {$IFDEF MSWINDOWS}
  TScaleMemoryCounters = record
    Size: DWORD;
    PageFaultCount: DWORD;
    PeakWorkingSetSize: SIZE_T;
    WorkingSetSize: SIZE_T;
    QuotaPeakPagedPoolUsage: SIZE_T;
    QuotaPagedPoolUsage: SIZE_T;
    QuotaPeakNonPagedPoolUsage: SIZE_T;
    QuotaNonPagedPoolUsage: SIZE_T;
    PagefileUsage: SIZE_T;
    PeakPagefileUsage: SIZE_T;
  end;
  {$ENDIF}

{$IFDEF MSWINDOWS}
function ScaleProcessMemoryInfo(const AProcess: THandle;
  const ACounters: Pointer; const ASize: DWORD): BOOL; stdcall;
  external 'psapi.dll' name 'GetProcessMemoryInfo';
{$ENDIF}

procedure Check(const ACondition: Boolean; const AMessage: String);
begin
  if not ACondition then
  begin
    raise Exception.Create(AMessage);
  end;
end;

function ResidentBytes: Int64;
{$IFDEF MSWINDOWS}
var
  LCounters: TScaleMemoryCounters;
begin
  LCounters := Default(TScaleMemoryCounters);
  LCounters.Size := SizeOf(LCounters);
  if ScaleProcessMemoryInfo(GetCurrentProcess, @LCounters,
      SizeOf(LCounters)) then
  begin
    Result := LCounters.WorkingSetSize;
  end
  else
  begin
    Result := -1;
  end;
end;
{$ELSE}
begin
  Result := -1;
end;
{$ENDIF}

function ReadPrefix(const APath: String; const ASize: Int64): TBytes;
var
  LStream: TFileStream;
begin
  Result := nil;
  Check((ASize > 0) and (ASize <= High(Integer)),
    'Prefix size is outside the native array range');
  LStream := TFileStream.Create(APath, fmOpenRead or fmShareDenyNone);
  try
    Check(LStream.Size >= ASize, 'Corpus is shorter than requested prefix');
    SetLength(Result, Integer(ASize));
    LStream.ReadBuffer(Result[0], Length(Result));
  finally
    LStream.Free;
  end;
end;

function ParseSizes(const AFirst: Integer): TInt64Array;
var
  LIndex: Integer;
  LValue: Int64;
begin
  Result := nil;
  if ParamCount < AFirst then
  begin
    SetLength(Result, 5);
    Result[0] := 300;
    Result[1] := 512;
    Result[2] := 1024;
    Result[3] := 16384;
    Result[4] := 1024 * 1024;
    Exit;
  end;
  SetLength(Result, ParamCount - AFirst + 1);
  for LIndex := AFirst to ParamCount do
  begin
    Check(TryStrToInt64(ParamStr(LIndex), LValue) and (LValue > 0),
      'Invalid prefix size: ' + ParamStr(LIndex));
    Result[LIndex - AFirst] := LValue;
  end;
end;

procedure ReportValidation(const ARoot, ARevision, ATemperature: String;
  const ASize: Int64; const AReader: TArgoStore);
var
  LError: String;
  LStarted: QWord;
  LStats: TArgoReadStats;
begin
  AReader.ResetStats;
  LStarted := GetTickCount64;
  Check(AReader.FullValidation(LError) = rsReady,
    ATemperature + ' validation failed: ' + LError);
  LStats := AReader.Stats;
  WriteLn('validate,size=', ASize, ',temperature=', ATemperature,
    ',wall_ms=', GetTickCount64 - LStarted,
    ',store_ms=', LStats.ElapsedMilliseconds,
    ',bytes=', LStats.BytesRead,
    ',manifest_reads=', LStats.ManifestReads,
    ',page_reads=', LStats.PageReads,
    ',artifact_reads=', LStats.ArtifactReads,
    ',decoded_islands=', LStats.DecodedIslands,
    ',cache_hits=', LStats.CacheHits,
    ',rss=', ResidentBytes,
    ',root=', ARoot, ',revision=', ARevision);
end;

procedure BenchmarkSize(const AStateRoot, ACorpus: String; const ASize: Int64);
var
  LArtifacts: TArgoRevisionArtifacts;
  LBuilder: TLearningRevisionBuilder;
  LLimits: TLearningLimits;
  LManager: TRevisionManager;
  LModelId: String;
  LReader: TArgoStore;
  LReceipt: TStageReceipt;
  LRepeat: Integer;
  LRepeats: Integer;
  LRequest: TStageRequest;
  LSources: TRevisionSources;
  LStarted: QWord;
begin
  LModelId := 'scale_' + IntToStr(ASize);
  LLimits := DefaultLearningLimits;
  if ASize = 512 then
  begin
    LLimits.MaxSpan := 4;
    LLimits.MaxDistance := 4;
  end;
  LBuilder := TLearningRevisionBuilder.Create(LLimits);
  LArtifacts := TArgoRevisionArtifacts.Create;
  LManager := TRevisionManager.Create(AStateRoot, LModelId, LBuilder, LArtifacts);
  try
    SetLength(LSources, 1);
    LSources[0].ContributionId := 'prefix';
    LSources[0].ContentId := '';
    LSources[0].Bytes := ReadPrefix(ACorpus, ASize);
    LRequest := Default(TStageRequest);
    LRequest.ModelId := LModelId;
    LRequest.RevisionId := 'v1';
    LRequest.Mode := smRebuild;
    LRequest.ExpectedDefaultRevision := '';
    LRequest.ActorId := 'benchmark';
    LStarted := GetTickCount64;
    Check(LManager.Stage(LRequest, LSources, LReceipt),
      'Stage failed: ' + LReceipt.Message);
    WriteLn('stage,size=', ASize,
      ',span=', LLimits.MaxSpan, ',distance=', LLimits.MaxDistance,
      ',wall_ms=', GetTickCount64 - LStarted,
      ',observations=', LReceipt.Stats.ObservationCount,
      ',islands=', LReceipt.Stats.IslandCount,
      ',links=', LReceipt.Stats.LinkCount,
      ',pruned_evidence=', LReceipt.Stats.PrunedEvidence,
      ',pruned_links=', LReceipt.Stats.PrunedLinks,
      ',dropped_provenance=', LReceipt.Stats.DroppedProvenance,
      ',rss=', ResidentBytes);
    if ASize = 512 then
    begin
      LRepeats := 4;
    end
    else
    begin
      LRepeats := 1;
    end;
    for LRepeat := 1 to LRepeats do
    begin
      LReader := TArgoStore.Create(LManager.ModelRoot, 'v1', 16);
      try
        Check(LReader.OpenStatus = rsReady, 'Cold reader did not open');
        ReportValidation(LManager.ModelRoot, 'v1',
          'cold-' + IntToStr(LRepeat), ASize, LReader);
        ReportValidation(LManager.ModelRoot, 'v1',
          'warm-' + IntToStr(LRepeat), ASize, LReader);
      finally
        LReader.Free;
      end;
    end;
  finally
    LManager.Free;
    LArtifacts.Free;
    LBuilder.Free;
  end;
end;

var
  LCorpus: String;
  LSize: Int64;
  LSizes: TInt64Array;
  LStateRoot: String;
begin
  Check(ParamCount >= 2,
    'Usage: muse.stage-scale <corpus> <fresh-state-root> [prefix-bytes ...]');
  LCorpus := ExpandFileName(ParamStr(1));
  LStateRoot := ExpandFileName(ParamStr(2));
  Check(FileExists(LCorpus), 'Corpus file does not exist');
  Check(not DirectoryExists(LStateRoot), 'State root must not already exist');
  Check(ForceDirectories(LStateRoot), 'Cannot create benchmark state root');
  LSizes := ParseSizes(3);
  WriteLn('corpus=', LCorpus, ',state=', LStateRoot,
    ',default_max_span=', DefaultLearningLimits.MaxSpan,
    ',default_max_distance=', DefaultLearningLimits.MaxDistance,
    ',default_max_evidence=', DefaultLearningLimits.MaxEvidence,
    ',default_max_links=', DefaultLearningLimits.MaxLinks);
  for LSize in LSizes do
  begin
    BenchmarkSize(LStateRoot, LCorpus, LSize);
  end;
end.
