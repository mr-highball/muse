(*
Copyright (c) 2026 mr-highball
SPDX-License-Identifier: LicenseRef-Muse-NC-1.0
Muse - noncommercial research and use with attribution.
Commercial use requires written permission. See LICENSE and NOTICE.md.
*)
unit muse.internal.transforms;

{$mode delphi}
{$H+}

interface

type
  TTransformIntArray = array of Integer;
  TTransformByteArray = array of Byte;
  TTransformPick = function(const ACount: Integer): Integer of object;

  TTransformWfcInput = record
    CellCount: Integer;
    ValueCount: Integer;
    ValueWeights: TTransformIntArray;
    Compatibility: TTransformByteArray;
    Neighbors: TTransformIntArray;
    LockedValues: TTransformIntArray;
    InitialAllowed: TTransformByteArray;
  end;

function SolveTransformWfc(const AInput: TTransformWfcInput;
  const AMaxBacktracks: Integer; const APick: TTransformPick;
  out AValues: TTransformIntArray): Boolean;
function PropagateTransformWfc(const AInput: TTransformWfcInput;
  out ADomains: TTransformByteArray): Boolean;

implementation

uses
  wfc_solver_reference;

function CopyIntArrayToReference(
  const ASource: TTransformIntArray): TReferenceIntegerArray;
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

function CopyByteArrayToReference(
  const ASource: TTransformByteArray): TReferenceByteArray;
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

function BuildReferenceModel(const AInput: TTransformWfcInput): TReferenceModel;
var
  LCell: Integer;
begin
  Result := Default(TReferenceModel);
  Result.CellCount := AInput.CellCount;
  Result.ValueCount := AInput.ValueCount;
  if Length(AInput.ValueWeights) > 0 then
  begin
    Result.ValueWeights := CopyIntArrayToReference(AInput.ValueWeights);
  end;
  SetLength(Result.RequiredValues, AInput.ValueCount);
  Result.Compatibility := CopyByteArrayToReference(AInput.Compatibility);
  SetLength(Result.RequiredSupport, Length(Result.Compatibility));
  Result.Neighbors := CopyIntArrayToReference(AInput.Neighbors);
  SetLength(Result.CellOrder, AInput.CellCount);
  SetLength(Result.InitialFailureKinds, AInput.CellCount);
  if Length(AInput.LockedValues) > 0 then
  begin
    Result.LockedValues := CopyIntArrayToReference(AInput.LockedValues);
  end
  else
  begin
    SetLength(Result.LockedValues, AInput.CellCount);
    for LCell := 0 to AInput.CellCount - 1 do
    begin
      Result.LockedValues[LCell] := -1;
    end;
  end;
  for LCell := 0 to AInput.CellCount - 1 do
  begin
    Result.CellOrder[LCell] := LCell;
    Result.InitialFailureKinds[LCell] := rckEntryDomain;
  end;
  Result.InitialAllowed := CopyByteArrayToReference(AInput.InitialAllowed);
end;

function SolveTransformWfc(const AInput: TTransformWfcInput;
  const AMaxBacktracks: Integer; const APick: TTransformPick;
  out AValues: TTransformIntArray): Boolean;
var
  LIndex: Integer;
  LModel: TReferenceModel;
  LReport: TReferenceSolveReport;
  LValues: TReferenceIntegerArray;
begin
  AValues := nil;
  LModel := BuildReferenceModel(AInput);
  LValues := nil;
  LReport := Default(TReferenceSolveReport);
  Result := SolveReferenceModel(LModel, AMaxBacktracks, APick, LValues, LReport);
  if not Result then
  begin
    Exit;
  end;
  SetLength(AValues, Length(LValues));
  for LIndex := 0 to High(LValues) do
  begin
    AValues[LIndex] := LValues[LIndex];
  end;
end;

function PropagateTransformWfc(const AInput: TTransformWfcInput;
  out ADomains: TTransformByteArray): Boolean;
var
  LDomains: TReferenceByteArray;
  LIndex: Integer;
  LModel: TReferenceModel;
  LReport: TReferenceDomainReport;
begin
  ADomains := nil;
  LModel := BuildReferenceModel(AInput);
  LDomains := nil;
  LReport := Default(TReferenceDomainReport);
  Result := PropagateReferenceModel(LModel, LDomains, LReport);
  if not Result then
  begin
    Exit;
  end;
  SetLength(ADomains, Length(LDomains));
  for LIndex := 0 to High(LDomains) do
  begin
    ADomains[LIndex] := LDomains[LIndex];
  end;
end;

end.
