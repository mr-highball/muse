(*
Copyright (c) 2026 mr-highball
SPDX-License-Identifier: LicenseRef-Muse-NC-1.0
Muse - noncommercial research and use with attribution.
Commercial use requires written permission. See LICENSE and NOTICE.md.
*)
unit muse.themis.ij;

{$mode delphi}
{$H+}

interface

implementation

uses
  Math,
  muse.themis.types;

type
  TPathJoinContinuity = class(TThemisProvider)
  public
    function Score(const AFrame: TThemisFrame; const AVariant: Integer;
      out AValue: Double): Boolean; override;
  end;
  TConditionedEdgeCoverage = class(TThemisProvider)
  public
    function Score(const AFrame: TThemisFrame; const AVariant: Integer;
      out AValue: Double): Boolean; override;
  end;
  TCloudRouteConcordance = class(TThemisProvider)
  public
    function Score(const AFrame: TThemisFrame; const AVariant: Integer;
      out AValue: Double): Boolean; override;
  end;
  TAverageEdgeSupport = class(TThemisProvider)
  public
    function Score(const AFrame: TThemisFrame; const AVariant: Integer;
      out AValue: Double): Boolean; override;
  end;
  TTopologyJointCoverage = class(TThemisProvider)
  public
    function Score(const AFrame: TThemisFrame; const AVariant: Integer;
      out AValue: Double): Boolean; override;
  end;
  TSupportedRecombination = class(TThemisProvider)
  public
    function Score(const AFrame: TThemisFrame; const AVariant: Integer;
      out AValue: Double): Boolean; override;
  end;
  TNovelJoinBridge = class(TThemisProvider)
  public
    function Score(const AFrame: TThemisFrame; const AVariant: Integer;
      out AValue: Double): Boolean; override;
  end;
  TSeenWholeDiscount = class(TThemisProvider)
  public
    function Score(const AFrame: TThemisFrame; const AVariant: Integer;
      out AValue: Double): Boolean; override;
  end;
  TNovelBoundarySupport = class(TThemisProvider)
  public
    function Score(const AFrame: TThemisFrame; const AVariant: Integer;
      out AValue: Double): Boolean; override;
  end;
  TNovelEvidenceConsensus = class(TThemisProvider)
  public
    function Score(const AFrame: TThemisFrame; const AVariant: Integer;
      out AValue: Double): Boolean; override;
  end;

function ValidVariant(const AVariant: Integer): Boolean;
begin
  Result := (AVariant >= 0) and (AVariant <= ThemisLastVariant);
end;

function UnitValue(const AValue: Double): Double;
begin
  Result := EnsureRange(AValue, 0.0, 1.0);
end;

function Continuity(const AFrame: TThemisFrame; out AValue: Double): Boolean;
begin
  Result := AFrame.Path.Edges > 1;
  if Result then
  begin
    AValue := UnitValue(AFrame.Path.Joins / (AFrame.Path.Edges - 1));
  end;
end;

function TPathJoinContinuity.Score(const AFrame: TThemisFrame;
  const AVariant: Integer; out AValue: Double): Boolean;
begin
  Result := ValidVariant(AVariant) and Continuity(AFrame, AValue);
  if Result and (AVariant = 1) then
  begin
    AValue := Sqrt(AValue);
  end;
end;

function TConditionedEdgeCoverage.Score(const AFrame: TThemisFrame;
  const AVariant: Integer; out AValue: Double): Boolean;
begin
  Result := ValidVariant(AVariant) and (AFrame.Path.Edges > 0);
  if not Result then
  begin
    Exit;
  end;
  AValue := UnitValue(AFrame.Path.Conditioned / AFrame.Path.Edges);
  if AVariant = 1 then
  begin
    AValue := Sqr(AValue);
  end;
end;

function TCloudRouteConcordance.Score(const AFrame: TThemisFrame;
  const AVariant: Integer; out AValue: Double): Boolean;
begin
  Result := ValidVariant(AVariant) and (AFrame.Path.Edges > 0);
  if not Result then
  begin
    Exit;
  end;
  AValue := UnitValue(AFrame.Path.CloudLinks / AFrame.Path.Edges);
  if AVariant = 1 then
  begin
    AValue := Sqrt(AValue);
  end;
end;

function TAverageEdgeSupport.Score(const AFrame: TThemisFrame;
  const AVariant: Integer; out AValue: Double): Boolean;
begin
  Result := ValidVariant(AVariant) and (AFrame.Path.Edges > 0);
  if not Result then
  begin
    Exit;
  end;
  AValue := UnitValue(AFrame.Path.Support / AFrame.Path.Edges);
  if AVariant = 1 then
  begin
    AValue := 1.0 - Exp(-2.0 * AValue);
  end;
end;

function TTopologyJointCoverage.Score(const AFrame: TThemisFrame;
  const AVariant: Integer; out AValue: Double): Boolean;
var
  LClouds: Double;
  LConditioned: Double;
  LContinuity: Double;
begin
  Result := ValidVariant(AVariant) and Continuity(AFrame, LContinuity);
  if not Result then
  begin
    Exit;
  end;
  LClouds := UnitValue(AFrame.Path.CloudLinks / AFrame.Path.Edges);
  LConditioned := UnitValue(AFrame.Path.Conditioned / AFrame.Path.Edges);
  if AVariant = 0 then
  begin
    AValue := (LContinuity + LClouds + LConditioned) / 3.0;
  end
  else
  begin
    AValue := Power(LContinuity * LClouds * LConditioned, 1.0 / 3.0);
  end;
end;

function TSupportedRecombination.Score(const AFrame: TThemisFrame;
  const AVariant: Integer; out AValue: Double): Boolean;
var
  LProduct: Double;
begin
  Result := ValidVariant(AVariant) and AFrame.HasEvidence and
    AFrame.Evidence.CoverageKnown and (AFrame.Evidence.Novelty > 0);
  if not Result then
  begin
    Exit;
  end;
  LProduct := AFrame.Evidence.Novelty * AFrame.Evidence.Grounding *
    AFrame.Evidence.Coherence * AFrame.Evidence.Relevance *
    AFrame.Evidence.Completeness;
  if AVariant = 0 then
  begin
    AValue := Power(UnitValue(LProduct), 1.0 / 5.0);
  end
  else
  begin
    AValue := Min(AFrame.Evidence.Novelty, Min(AFrame.Evidence.Grounding,
      Min(AFrame.Evidence.Coherence, Min(AFrame.Evidence.Relevance,
      AFrame.Evidence.Completeness))));
  end;
end;

function TNovelJoinBridge.Score(const AFrame: TThemisFrame;
  const AVariant: Integer; out AValue: Double): Boolean;
var
  LContinuity: Double;
  LProduct: Double;
begin
  Result := ValidVariant(AVariant) and AFrame.HasEvidence and
    (AFrame.Evidence.Novelty > 0) and Continuity(AFrame, LContinuity);
  if not Result then
  begin
    Exit;
  end;
  LProduct := UnitValue(AFrame.Evidence.Novelty) * LContinuity;
  if AVariant = 0 then
  begin
    AValue := Sqrt(LProduct);
  end
  else
  begin
    AValue := LProduct;
  end;
end;

function TSeenWholeDiscount.Score(const AFrame: TThemisFrame;
  const AVariant: Integer; out AValue: Double): Boolean;
begin
  Result := ValidVariant(AVariant) and AFrame.HasEvidence and
    AFrame.Evidence.CoverageKnown;
  if not Result then
  begin
    Exit;
  end;
  if AFrame.Evidence.SeenOutput then
  begin
    AValue := 1.0;
  end
  else if AVariant = 0 then
  begin
    AValue := 0.0;
  end
  else
  begin
    AValue := UnitValue(1.0 - AFrame.Evidence.Novelty);
  end;
end;

function TNovelBoundarySupport.Score(const AFrame: TThemisFrame;
  const AVariant: Integer; out AValue: Double): Boolean;
var
  LProduct: Double;
begin
  Result := ValidVariant(AVariant) and AFrame.HasEvidence and AFrame.Terminal and
    (AFrame.Evidence.Novelty > 0);
  if not Result then
  begin
    Exit;
  end;
  LProduct := UnitValue(AFrame.Evidence.Novelty) *
    UnitValue(AFrame.Evidence.Completeness);
  if AVariant = 0 then
  begin
    AValue := Sqrt(LProduct);
  end
  else
  begin
    AValue := LProduct;
  end;
end;

function TNovelEvidenceConsensus.Score(const AFrame: TThemisFrame;
  const AVariant: Integer; out AValue: Double): Boolean;
var
  LMaximum: Double;
  LMean: Double;
  LMinimum: Double;
begin
  Result := ValidVariant(AVariant) and AFrame.HasEvidence and
    AFrame.Evidence.CoverageKnown and (AFrame.Evidence.Novelty > 0);
  if not Result then
  begin
    Exit;
  end;
  LMinimum := Min(AFrame.Evidence.Relevance, Min(AFrame.Evidence.Coherence,
    Min(AFrame.Evidence.Grounding, AFrame.Evidence.Completeness)));
  LMaximum := Max(AFrame.Evidence.Relevance, Max(AFrame.Evidence.Coherence,
    Max(AFrame.Evidence.Grounding, AFrame.Evidence.Completeness)));
  if AVariant = 0 then
  begin
    AValue := UnitValue(1.0 - LMaximum + LMinimum);
  end
  else
  begin
    LMean := (AFrame.Evidence.Relevance + AFrame.Evidence.Coherence +
      AFrame.Evidence.Grounding + AFrame.Evidence.Completeness) / 4.0;
    AValue := UnitValue(1.0 - (Abs(AFrame.Evidence.Relevance - LMean) +
      Abs(AFrame.Evidence.Coherence - LMean) +
      Abs(AFrame.Evidence.Grounding - LMean) +
      Abs(AFrame.Evidence.Completeness - LMean)) / 2.0);
  end;
end;

initialization
  RegisterThemis('I01', 'path-join-continuity', TPathJoinContinuity);
  RegisterThemis('I02', 'conditioned-edge-coverage', TConditionedEdgeCoverage);
  RegisterThemis('I03', 'cloud-route-concordance', TCloudRouteConcordance);
  RegisterThemis('I04', 'average-edge-support', TAverageEdgeSupport);
  RegisterThemis('I05', 'topology-joint-coverage', TTopologyJointCoverage);
  RegisterThemis('J01', 'supported-recombination', TSupportedRecombination);
  RegisterThemis('J02', 'novel-join-bridge', TNovelJoinBridge);
  RegisterThemis('J05', 'seen-whole-discount', TSeenWholeDiscount);
  RegisterThemis('J06', 'novel-boundary-support', TNovelBoundarySupport);
  RegisterThemis('J23', 'novel-evidence-consensus', TNovelEvidenceConsensus);

end.
