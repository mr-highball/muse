(*
Copyright (c) 2026 mr-highball
SPDX-License-Identifier: LicenseRef-Muse-NC-1.0
Muse - noncommercial research and use with attribution.
Commercial use requires written permission. See LICENSE and NOTICE.md.
*)
unit muse.themis;

(*
  +------------------------------------------------------------------------+
  |  T H E M I S     /     Learned judgment                                |
  +---------------------+--------------------------------------------------+
  |          /\         |  Collect independent votes before revealing      |
  |     _____||_____    |  a training preference. Freeze the learned       |
  |     /    ||    \    |  weights to judge competing output paths.        |
  |    / \   ||   / \   |                                                  |
  |   /___\  ||  /___\  |  When Zeus called for an assembly, Themis        |
  |   \___/  ||  \___/  |  summoned the gods. Here she gathers many        |
  |         _||_        |  voices into one judgment.                       |
  |       _/____\_      |  Homer, Iliad XX.4-12.                           |
  +---------------------+--------------------------------------------------+
*)

{$mode delphi}
{$H+}

interface

uses
  Classes,
  muse.themis.types;

const
  { Scoring and serialization contract, included in every frozen digest.
    Bump this before changing a vote formula, configuration or the meaning
    of a score. ThemisCheck pins a behavioral fingerprint for the release. }
  ThemisScoringVersion = 'THEMIS01';

type
  TThemisVote = record
    Active: Boolean;
    Value: Double;
  end;
  TThemisVotes = array of TThemisVote;
  TThemisWeight = record
    Weight: Double;
    Center: Double;
    Count: Cardinal;
  end;
  TThemisWeights = array of TThemisWeight;

  { Inspired by https://github.com/mr-highball/wtf — each configuration
    makes its prediction before the driving system reveals the preference.
    Separate a published judge from the evolving evidence used to query it. }
  TThemis = class
  private
    FPool: array of TThemisProvider;
    FWeights: TThemisWeights;
    FUpdates: Cardinal;
    FFrozen: Boolean;
    FIdentity: String;
    function Payload: RawByteString;
    function GetCount: Integer;
  public
    constructor Create;
    destructor Destroy; override;
    function Votes(const AFrame: TThemisFrame): TThemisVotes;
    function Compare(const ALeft, ARight: TThemisVotes): Double;
    procedure Prefer(const ALeft, ARight: TThemisVotes);
    function Judge(const AFrame: TThemisFrame): Double;
    function Weight(const AIndex: Integer): TThemisWeight;
    procedure Freeze;
    procedure Save(const AFile: String);
    class function Load(const AFile: String): TThemis; static;
    property Frozen: Boolean read FFrozen;
    property Updates: Cardinal read FUpdates;
    property Count: Integer read GetCount;
    property Identity: String read FIdentity;
  end;

function ThemisId(const AIndex: Integer): String;
function ThemisHash(const AData: RawByteString): String;
procedure PublishThemis(const AStage, ATarget: String);

implementation

uses
  Math,
  SysUtils,
  {$IFDEF MSWINDOWS}
  Windows,
  {$ELSE}
  BaseUnix,
  {$ENDIF}
  argo.hash,
  muse.themis.ab,
  muse.themis.cd,
  muse.themis.ef,
  muse.themis.gh,
  muse.themis.ij;

const
  CVariants = ThemisLastVariant + 1;
  CWeightLimit = 12.0;

function ThemisHash(const AData: RawByteString): String;
var
  LBytes: TBytes;
begin
  SetLength(LBytes, Length(AData));
  if Length(LBytes) > 0 then
  begin
    Move(AData[1], LBytes[0], Length(LBytes));
  end;
  Result := ArgoSha256(LBytes);
end;

procedure PublishThemis(const AStage, ATarget: String);
begin
  {$IFDEF MSWINDOWS}
  if not MoveFileExW(PWideChar(UnicodeString(AStage)), PWideChar(UnicodeString(ATarget)),
    MOVEFILE_WRITE_THROUGH) then
  {$ELSE}
  if fpLink(PAnsiChar(AStage), PAnsiChar(ATarget)) <> 0 then
  {$ENDIF}
  begin
    raise EWriteError.Create('Could not publish new Themis artifact ' + ATarget);
  end;
end;

function ThemisId(const AIndex: Integer): String;
var
  LEntry: TThemisEntry;
begin
  LEntry := ThemisEntry(AIndex div CVariants);
  Result := LEntry.Id + '/' + LEntry.Key + '/' + IntToStr(AIndex mod CVariants);
end;

constructor TThemis.Create;
begin
  inherited Create;
  SetLength(FPool, ThemisCount * CVariants);
  SetLength(FWeights, Length(FPool));
end;

destructor TThemis.Destroy;
var
  LItem: TThemisProvider;
begin
  for LItem in FPool do
  begin
    LItem.Free;
  end;
  inherited Destroy;
end;

function TThemis.GetCount: Integer;
begin
  Result := Length(FWeights);
end;

function TThemis.Weight(const AIndex: Integer): TThemisWeight;
begin
  if (AIndex < 0) or (AIndex >= Count) then
  begin
    raise ERangeError.Create('Unknown Themis configuration');
  end;
  Result := FWeights[AIndex];
end;

function TThemis.Votes(const AFrame: TThemisFrame): TThemisVotes;
var
  LIndex: Integer;
  LValue: Double;
begin
  if (Length(AFrame.Output) > ThemisWindow) or (Length(AFrame.Prompt) > ThemisWindow) or
    (Length(AFrame.History) > 8) or ((Length(AFrame.Points) <> 0) and
    (Length(AFrame.Points) <> Length(AFrame.Output))) then
  begin
    raise EArgumentException.Create('Invalid Themis scoring window');
  end;
  for LIndex := 0 to High(AFrame.History) do
  begin
    if Length(AFrame.History[LIndex]) > ThemisWindow then
    begin
      raise EArgumentException.Create('Invalid Themis history window');
    end;
  end;
  Result := nil;
  SetLength(Result, Count);
  for LIndex := 0 to High(FPool) do
  begin
    if FPool[LIndex] = nil then
    begin
      FPool[LIndex] := ThemisEntry(LIndex div CVariants).Provider.Create;
    end;
    LValue := 0;
    if FPool[LIndex].Score(AFrame, LIndex mod CVariants, LValue) then
    begin
      if IsNan(LValue) or (LValue < -1e-10) or (LValue > 1.0000000001) then
      begin
        raise ERangeError.Create('Invalid Themis vote ' + ThemisId(LIndex));
      end;
      Result[LIndex].Active := True;
      Result[LIndex].Value := EnsureRange(LValue, 0.0, 1.0);
    end;
  end;
end;

function TThemis.Compare(const ALeft, ARight: TThemisVotes): Double;
var
  LIndex: Integer;
begin
  if (Length(ALeft) <> Count) or (Length(ARight) <> Count) then
  begin
    raise EArgumentException.Create('Themis configuration mismatch');
  end;
  Result := 0;
  for LIndex := 0 to High(FWeights) do
  begin
    if ALeft[LIndex].Active and ARight[LIndex].Active then
    begin
      Result := Result + FWeights[LIndex].Weight *
        (ALeft[LIndex].Value - ARight[LIndex].Value);
    end;
  end;
end;

procedure TThemis.Prefer(const ALeft, ARight: TThemisVotes);
var
  LDelta: Double;
  LGradient: Double;
  LIndex: Integer;
  LMean: Double;
  LNorm: Double;
begin
  if FFrozen then
  begin
    raise EInvalidOpException.Create('Themis profile is frozen');
  end;
  LGradient := 1 / (1 + Exp(EnsureRange(Compare(ALeft, ARight), -30.0, 30.0)));
  LNorm := 1;
  for LIndex := 0 to High(FWeights) do
  begin
    if ALeft[LIndex].Active and ARight[LIndex].Active then
    begin
      LNorm := LNorm + Sqr(ALeft[LIndex].Value - ARight[LIndex].Value);
    end;
  end;
  if LNorm = 1 then
  begin
    Exit;
  end;
  Inc(FUpdates);
  { A joint residual limits duplicate credit softly. A single useful
    specialist may still outweigh the rest. Abstentions do not count. }
  for LIndex := 0 to High(FWeights) do
  begin
    if ALeft[LIndex].Active and ARight[LIndex].Active then
    begin
      LDelta := ALeft[LIndex].Value - ARight[LIndex].Value;
      LMean := (ALeft[LIndex].Value + ARight[LIndex].Value) * 0.5;
      Inc(FWeights[LIndex].Count);
      FWeights[LIndex].Center := FWeights[LIndex].Center +
        (LMean - FWeights[LIndex].Center) / FWeights[LIndex].Count;
      FWeights[LIndex].Weight := EnsureRange(FWeights[LIndex].Weight +
        0.65 * LGradient * LDelta / Sqrt(LNorm), -CWeightLimit, CWeightLimit);
    end;
  end;
end;

function TThemis.Judge(const AFrame: TThemisFrame): Double;
var
  LIndex: Integer;
  LVotes: TThemisVotes;
begin
  LVotes := Votes(AFrame);
  Result := 0;
  for LIndex := 0 to High(LVotes) do
  begin
    if LVotes[LIndex].Active then
    begin
      Result := Result + FWeights[LIndex].Weight *
        (LVotes[LIndex].Value - FWeights[LIndex].Center);
    end;
  end;
  Result := 4.0 * Tanh(Result * 0.25);
end;

function FloatText(const AValue: Double): String;
var
  LFormat: TFormatSettings;
begin
  LFormat := DefaultFormatSettings;
  LFormat.DecimalSeparator := '.';
  Result := FloatToStrF(AValue, ffGeneral, 17, 0, LFormat);
end;

function TThemis.Payload: RawByteString;
var
  LIndex: Integer;
begin
  Result := ThemisScoringVersion + #9 + IntToStr(FUpdates) + #10;
  for LIndex := 0 to High(FWeights) do
  begin
    Result := Result + ThemisId(LIndex) + #9 + IntToStr(FWeights[LIndex].Count) +
      #9 + FloatText(FWeights[LIndex].Center) + #9 +
      FloatText(FWeights[LIndex].Weight) + #10;
  end;
end;

procedure TThemis.Freeze;
begin
  if FUpdates = 0 then
  begin
    raise EInvalidOpException.Create('No informative preferences for Themis');
  end;
  FIdentity := ThemisHash(Payload);
  FFrozen := True;
end;

procedure TThemis.Save(const AFile: String);
var
  LBody: RawByteString;
  LId: TGuid;
  LStage: String;
  LStream: TFileStream;
begin
  if not FFrozen or FileExists(AFile) or (CreateGuid(LId) <> 0) then
  begin
    raise EWriteError.Create('Expected a frozen profile and a new output file');
  end;
  LBody := FIdentity + #10 + Payload;
  LStage := AFile + GUIDToString(LId) + '.part';
  try
    LStream := TFileStream.Create(LStage, fmCreate or fmShareExclusive);
    try
      LStream.WriteBuffer(LBody[1], Length(LBody));
    finally
      LStream.Free;
    end;
    PublishThemis(LStage, AFile);
  finally
    if FileExists(LStage) then
    begin
      SysUtils.DeleteFile(LStage);
    end;
  end;
end;

class function TThemis.Load(const AFile: String): TThemis;
var
  LBody: RawByteString;
  LFormat: TFormatSettings;
  LIndex: Integer;
  LLines: TStringList;
  LParts: TStringList;
  LStream: TFileStream;
  LValue: Int64;
begin
  LStream := TFileStream.Create(AFile, fmOpenRead or fmShareDenyWrite);
  try
    if (LStream.Size < 80) or (LStream.Size > 1048576) then
    begin
      raise EReadError.Create('Invalid Themis profile size');
    end;
    SetLength(LBody, LStream.Size);
    LStream.ReadBuffer(LBody[1], Length(LBody));
  finally
    LStream.Free;
  end;
  if (LBody[65] <> #10) or (Copy(LBody, 1, 64) <> ThemisHash(Copy(LBody, 66, MaxInt))) then
  begin
    raise EReadError.Create('Damaged Themis profile');
  end;
  LLines := TStringList.Create;
  LParts := TStringList.Create;
  try
    LLines.Text := LBody;
    LParts.StrictDelimiter := True;
    LParts.Delimiter := #9;
    LParts.DelimitedText := LLines[1];
    Result := TThemis.Create;
    try
      if (LLines.Count <> Result.Count + 2) or (LParts.Count <> 2) or
        (LParts[0] <> ThemisScoringVersion) or not TryStrToInt64(LParts[1], LValue) or
        (LValue <= 0) or (LValue > High(Cardinal)) then
      begin
        raise EReadError.Create('Incompatible Themis profile');
      end;
      Result.FUpdates := LValue;
      LFormat := DefaultFormatSettings;
      LFormat.DecimalSeparator := '.';
      for LIndex := 0 to Result.Count - 1 do
      begin
        LParts.DelimitedText := LLines[LIndex + 2];
        if (LParts.Count <> 4) or (LParts[0] <> ThemisId(LIndex)) or
          not TryStrToInt64(LParts[1], LValue) or (LValue < 0) or
          (LValue > Result.FUpdates) then
        begin
          raise EReadError.Create('Incompatible Themis configuration');
        end;
        Result.FWeights[LIndex].Count := LValue;
        Result.FWeights[LIndex].Center := StrToFloat(LParts[2], LFormat);
        Result.FWeights[LIndex].Weight := StrToFloat(LParts[3], LFormat);
        if IsNan(Result.FWeights[LIndex].Center) or
          IsNan(Result.FWeights[LIndex].Weight) or
          (Result.FWeights[LIndex].Center < 0) or
          (Result.FWeights[LIndex].Center > 1) or
          (Abs(Result.FWeights[LIndex].Weight) > CWeightLimit) then
        begin
          raise EReadError.Create('Invalid Themis weights');
        end;
      end;
      Result.FIdentity := LLines[0];
      Result.FFrozen := True;
    except
      Result.Free;
      raise;
    end;
  finally
    LParts.Free;
    LLines.Free;
  end;
end;

end.
