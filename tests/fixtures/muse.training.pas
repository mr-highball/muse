(*
Copyright (c) 2026 mr-highball
SPDX-License-Identifier: LicenseRef-Muse-NC-1.0
Muse - noncommercial research and use with attribution.
Commercial use requires written permission. See LICENSE and NOTICE.md.
*)
unit muse.training;

{$mode delphi}
{$H+}

interface

uses
  muse.model;

function Train(const AExamples: array of RawByteString;
  const ASpan, ADistance: Integer): TMuseIslands;

implementation

uses
  Classes,
  SysUtils,
  muse.learning;

function Train(const AExamples: array of RawByteString;
  const ASpan, ADistance: Integer): TMuseIslands;
var
  LSources: array of TLearningSource;
  LIndex: Integer;
  LLimits: TLearningLimits;
begin
  LLimits := Default(TLearningLimits);
  LLimits.MaxSpan := ASpan;
  LLimits.MaxDistance := ADistance;
  SetLength(LSources, Length(AExamples));
  try
    for LIndex := 0 to High(LSources) do
    begin
      LSources[LIndex].Selected := True;
      LSources[LIndex].Stream := TMemoryStream.Create;
      LSources[LIndex].ContentId := IntToStr(LIndex);
      if Length(AExamples[LIndex]) > 0 then
      begin
        LSources[LIndex].Stream.WriteBuffer(AExamples[LIndex][1], Length(AExamples[LIndex]));
      end;
      LSources[LIndex].Stream.Position := 0;
    end;
    Result := LearnIslands(LSources, LLimits).Islands;
  finally
    for LIndex := 0 to High(LSources) do
    begin
      LSources[LIndex].Stream.Free;
    end;
  end;
end;

end.
