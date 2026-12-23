(*
Copyright (c) 2026 mr-highball
SPDX-License-Identifier: LicenseRef-Muse-NC-1.0
Muse - noncommercial research and use with attribution.
Commercial use requires written permission. See LICENSE and NOTICE.md.
*)
unit muse.revisions.argo;

{$mode delphi}
{$H+}

interface

uses
  muse.model,
  muse.revisions;

type
  TArgoRevisionArtifacts = class(TRevisionArtifacts)
  public
    function WriteModel(const ARoot, AModelId, ARevisionId: String;
      const AIslands: TMuseIslands; out AError: String): Boolean; override;
    function RevisionExists(const ARoot, ARevisionId: String): Boolean; override;
    function ValidateRevision(const ARoot, ARevisionId: String;
      out AError: String): Boolean; override;
    function RemoveRevision(const ARoot, ARevisionId: String;
      out AError: String): Boolean; override;
    function CollectUnreferenced(const ARoot: String;
      const ARetainedRevisionIds: array of String; out ARemoved: Integer;
      out AError: String): Boolean; override;
  end;

implementation

uses
  argo.store;

function TArgoRevisionArtifacts.WriteModel(const ARoot, AModelId,
  ARevisionId: String; const AIslands: TMuseIslands; out AError: String): Boolean;
begin
  Result := TArgoWriter.WriteModel(ARoot, AModelId, ARevisionId, AIslands, AError);
end;

function TArgoRevisionArtifacts.RevisionExists(const ARoot,
  ARevisionId: String): Boolean;
begin
  Result := TArgoWriter.RevisionExists(ARoot, ARevisionId);
end;

function TArgoRevisionArtifacts.ValidateRevision(const ARoot,
  ARevisionId: String; out AError: String): Boolean;
var
  LReader: TArgoStore;
begin
  LReader := TArgoStore.Create(ARoot, ARevisionId, 1);
  try
    Result := LReader.FullValidation(AError) = rsReady;
  finally
    LReader.Free;
  end;
end;

function TArgoRevisionArtifacts.RemoveRevision(const ARoot,
  ARevisionId: String; out AError: String): Boolean;
begin
  Result := TArgoWriter.RemoveRevision(ARoot, ARevisionId, AError);
end;

function TArgoRevisionArtifacts.CollectUnreferenced(const ARoot: String;
  const ARetainedRevisionIds: array of String; out ARemoved: Integer;
  out AError: String): Boolean;
begin
  Result := TArgoWriter.CollectUnreferencedArtifacts(ARoot,
    ARetainedRevisionIds, ARemoved, AError);
end;

end.
