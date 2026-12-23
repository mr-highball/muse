(*
Copyright (c) 2026 mr-highball
SPDX-License-Identifier: LicenseRef-Muse-NC-1.0
Muse - noncommercial research and use with attribution.
Commercial use requires written permission. See LICENSE and NOTICE.md.
*)
unit argo.remote.files;

{$mode delphi}
{$H+}

interface

uses
  Classes,
  SysUtils,
  argo.remote;

type
  TArgoFilePeerSource = class(TInterfacedObject, IArgoPeerSource)
  private
    FRoot: String;
    FEntries: TStringList;
    function EntryKey(const ARevisionID, AObjectID, AKind: String): String;
    function ResolvePath(const ARelativePath: String): String;
  public
    constructor Create(const ARoot, AAllowlistPath: String);
    destructor Destroy; override;
    function ReadAuthorizedObject(const ARevisionID, AObjectID,
      AKind: String; out ABytes: TBytes; out ADigest, AError: String): Boolean;
  end;

implementation

function TArgoFilePeerSource.EntryKey(const ARevisionID, AObjectID,
  AKind: String): String;
begin
  Result := ARevisionID + '|' + AKind + '|' + AObjectID;
end;

function TArgoFilePeerSource.ResolvePath(const ARelativePath: String): String;
var
  LRootPrefix: String;
begin
  if (ARelativePath = '') or (ExtractFileDrive(ARelativePath) <> '') or
      (ARelativePath[1] in ['/', #92]) or (Pos('..', ARelativePath) > 0) then
  begin
    raise EArgumentException.Create('Argo peer allowlist path is invalid');
  end;
  LRootPrefix := IncludeTrailingPathDelimiter(ExpandFileName(FRoot));
  Result := ExpandFileName(LRootPrefix + ARelativePath);
  if Pos(LowerCase(LRootPrefix), LowerCase(Result)) <> 1 then
  begin
    raise EArgumentException.Create('Argo peer allowlist path leaves its root');
  end;
end;

constructor TArgoFilePeerSource.Create(const ARoot, AAllowlistPath: String);
var
  LInput: TStringList;
  LFields: TStringList;
  LLine: String;
  LIndex: Integer;
  LKey: String;
  LValue: String;
begin
  inherited Create;
  FRoot := ExpandFileName(ARoot);
  if not DirectoryExists(FRoot) then
  begin
    raise EArgumentException.Create('Argo peer root does not exist');
  end;
  FEntries := TStringList.Create;
  FEntries.NameValueSeparator := '=';
  FEntries.Sorted := True;
  FEntries.Duplicates := dupError;
  LInput := TStringList.Create;
  LFields := TStringList.Create;
  try
    LInput.LoadFromFile(AAllowlistPath);
    LFields.StrictDelimiter := True;
    LFields.Delimiter := '|';
    for LIndex := 0 to LInput.Count - 1 do
    begin
      LLine := Trim(LInput[LIndex]);
      if (LLine = '') or (LLine[1] = '#') then
      begin
        Continue;
      end;
      LFields.DelimitedText := LLine;
      if LFields.Count <> 6 then
      begin
        raise EArgumentException.CreateFmt('Invalid Argo allowlist line %d', [LIndex + 1]);
      end;
      LKey := EntryKey(LFields[0], LFields[1], LFields[2]);
      LValue := LFields[3] + '|' + LFields[4] + '|' + LowerCase(LFields[5]);
      ResolvePath(LFields[3]);
      FEntries.Add(LKey + '=' + LValue);
    end;
  finally
    LFields.Free;
    LInput.Free;
  end;
end;

destructor TArgoFilePeerSource.Destroy;
begin
  FEntries.Free;
  inherited Destroy;
end;

function TArgoFilePeerSource.ReadAuthorizedObject(const ARevisionID,
  AObjectID, AKind: String; out ABytes: TBytes; out ADigest,
  AError: String): Boolean;
var
  LIndex: Integer;
  LCandidate: Integer;
  LFields: TStringList;
  LStream: TFileStream;
  LPath: String;
  LExpectedSize: Int64;
begin
  ABytes := nil;
  ADigest := '';
  AError := '';
  LIndex := FEntries.IndexOfName(EntryKey(ARevisionID, AObjectID, AKind));
  if LIndex < 0 then
  begin
    AError := 'not_found';
    for LCandidate := 0 to FEntries.Count - 1 do
    begin
      if FEntries.Names[LCandidate].EndsWith('|' + AKind + '|' + AObjectID) then
      begin
        AError := 'wrong_revision';
        Break;
      end;
    end;
    Exit(False);
  end;
  LFields := TStringList.Create;
  try
    LFields.StrictDelimiter := True;
    LFields.Delimiter := '|';
    LFields.DelimitedText := FEntries.ValueFromIndex[LIndex];
    if LFields.Count <> 3 then
    begin
      AError := 'unavailable';
      Exit(False);
    end;
    LExpectedSize := StrToInt64Def(LFields[1], -1);
    LPath := ResolvePath(LFields[0]);
    if not FileExists(LPath) then
    begin
      AError := 'unavailable';
      Exit(False);
    end;
    LStream := TFileStream.Create(LPath, fmOpenRead or fmShareDenyWrite);
    try
      if (LStream.Size <> LExpectedSize) or
          (LStream.Size < 0) or (LStream.Size > ArgoRemoteMaximumObjectBytes) then
      begin
        AError := 'unavailable';
        Exit(False);
      end;
      SetLength(ABytes, Integer(LStream.Size));
      if Length(ABytes) > 0 then
      begin
        LStream.ReadBuffer(ABytes[0], Length(ABytes));
      end;
    finally
      LStream.Free;
    end;
    ADigest := LFields[2];
    if ArgoSha256(ABytes) <> ADigest then
    begin
      ABytes := nil;
      ADigest := '';
      AError := 'unavailable';
      Exit(False);
    end;
    Result := True;
  finally
    LFields.Free;
  end;
end;

end.
