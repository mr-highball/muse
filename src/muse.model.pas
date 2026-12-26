(*
Copyright (c) 2026 mr-highball
SPDX-License-Identifier: LicenseRef-Muse-NC-1.0
Muse - noncommercial research and use with attribution.
Commercial use requires written permission. See LICENSE and NOTICE.md.
*)
unit muse.model;

(*
  +------------------------------------------------------------------------+
  |  M U S E     /     Linked byte graphs                                  |
  +---------------------+--------------------------------------------------+
  |       __     __     |  Preserve arbitrary bytes as spans.              |
  |      /  \   /  \    |  Link learned islands and clouds inside a        |
  |     (    | |    )   |  model revision so a caller can follow           |
  |      \===|=|===/    |  the evidence behind a continuation.             |
  |       \  | |  /     |                                                  |
  |        \_|_|_/      |  Hesiod makes the nine singing Muses             |
  |          | |        |  daughters of Mnemosyne, or Memory.              |
  |         _|_|_       |  Hesiod, Theogony 53-62.                         |
  +---------------------+--------------------------------------------------+
*)

{$mode delphi}
{$H+}

interface

const
  { Includes all alternatives and all layers in one native path solve. }
  MaximumGraphPathStates = 512;
  CNegSpaceFlagValidatedLocal = 1;
  CNegSpaceFlagValidatedBroader = 2;
  CNegSpaceFlagAuthoredTurn = 4;

  CObligFlagInject = 1;
  CObligFlagValidatedLocal = 2;
  CObligFlagValidatedBroader = 4;
  CObligFlagAllowSelfNest = 8;

type
  { Length-delimited binary strings. A span has no text encoding or reserved byte. }
  TMuseSpans = array of RawByteString;

  { Revision-local cloud identifiers start at 1. Zero denotes uncovered state. }
  TCloudIds = array of Cardinal;
  TCloudLinkScope = (clsPrompt, clsHistory);
  TCloudLinkTargetKind = (tkNode, tkVacuum);
  TCloudKind = (ckSequence, ckContext, ckHybrid);

  { Probability-current continuity counts for Argo v4 stopping. }
  TKirchhoffFlux = record
    InFlux: Int64;
    OutFlux: Int64;
    SinkFlux: Int64;
    LeakFlux: Int64;
    HeuristicLeakFlux: Int64;
  end;

  TFragmentGlueFlux = record
    StartGlueFlux: Int64;
    MaxSingleLeakTail: Int64;
  end;

  TByteMask256 = array[0..3] of QWord;

  TNegativeSpaceMask = packed record
    SeenFollowers: TByteMask256;
    TotalExposures: Cardinal;
    EofExposures: Cardinal;
  end;

  TCloudNegativeSpace = record
    TargetIsland: Cardinal;
    TargetSpan: RawByteString;
    Scope: TCloudLinkScope;
    Flags: Byte;
    Mask: TNegativeSpaceMask;
  end;
  TCloudNegativeSpaces = array of TCloudNegativeSpace;

  TPidContingency = packed record
    JointStop: Cardinal;
    JointCont: Cardinal;
    LocalOnlyStop: Cardinal;
    LocalOnlyCont: Cardinal;
  end;

  TCloudObligation = packed record
    TargetCloudId: Cardinal;
    Flags: Byte;
    MaxDepth: Byte;
    MaxDelayBytes: Word;
    FulfillSupport: Int64;
    UnfulfilledConflict: Int64;
  end;
  TCloudObligations = array of TCloudObligation;

  { A learned alternative after Cue, optionally conditioned on Given. Target
    identifies the island containing Value. All IDs are local to one revision. }
  TIslandLink = record
    Target: Cardinal;
    Cue: RawByteString;
    Given: RawByteString;
    Value: RawByteString;
    Support: Int64;
    Conflict: Int64;
    Stops: Int64;
    MaxDistance: Integer;
    ExactDistance: Boolean;
  end;
  TIslandLinks = array of TIslandLink;

  TIslandPosition = record
    X: Integer;
    Y: Integer;
    Z: Integer;
    Placed: Boolean;
  end;

  TMuseIsland = record
    Id: Cardinal;
    Position: TIslandPosition;
    Spans: TMuseSpans;
    Links: TIslandLinks;
    Flux: TKirchhoffFlux;
    Glue: TFragmentGlueFlux;
    NegSpace: TNegativeSpaceMask;
    FluxLegacySynthesized: Boolean;
  end;
  TMuseIslands = array of TMuseIsland;

  TReadStatus = (rsMissing, rsReady, rsUnavailable, rsDamaged, rsIncompatible);

  TCloudMember = record
    Span: RawByteString;
    IslandId: Cardinal;
    Ordinal: Integer;
    Support: Int64;
    Trials: Int64;
    Weight: Integer;
  end;
  TCloudMembers = array of TCloudMember;

  TCloudLink = record
    ConditionCloud: Cardinal;
    TargetCloud: Cardinal;
    TargetIsland: Cardinal;
    TargetSpan: RawByteString;
    Scope: TCloudLinkScope;
    TargetKind: TCloudLinkTargetKind;
    Support: Int64;
    Conflict: Int64;
    Trials: Int64;
    MinDistance: Integer;
    MaxDistance: Integer;
    Weight: Integer;
    Hard: Boolean;
    SinkFlux: Int64;
    LeakFlux: Int64;
    Pid: TPidContingency;
  end;
  TCloudLinks = array of TCloudLink;

  TMuseCloud = record
    Id: Cardinal;
    Level: Byte;
    Kind: TCloudKind;
    Sequence: RawByteString;
    Position: TIslandPosition;
    Support: Int64;
    DescriptionGain: Int64;
    Members: TCloudMembers;
    Links: TCloudLinks;
    Flux: TKirchhoffFlux;
    CloudStop: Int64;
    CloudCont: Int64;
    AcceptSupport: Int64;
    EmptyAcceptSupport: Int64;
    NegSpaces: TCloudNegativeSpaces;
    Obligations: TCloudObligations;
  end;
  TMuseClouds = array of TMuseCloud;

  TMuseModel = record
    Islands: TMuseIslands;
    Clouds: TMuseClouds;
    RevTotalStop: Int64;
    RevTotalCont: Int64;
  end;

  TCloudCause = (ccPrompt, ccHistory, ccOutput, ccTransition);
  TCloudCauses = array of TCloudCause;
  TIntegerArray = array of Integer;

  TCloudHypothesis = record
    CloudId: Cardinal;
    MatchedBytes: Integer;
    TotalBytes: Integer;
    Complete: Boolean;
    Cause: TCloudCause;
    Frame: Integer;
    EndOffset: Integer;
    Score: Double;
    Position: TIslandPosition;
  end;
  TCloudHypotheses = array of TCloudHypothesis;

  TCloudActivation = record
    Clouds: TMuseClouds;
    Hypotheses: TCloudHypotheses;
    Probes: Integer;
    Reads: Integer;
    Transitions: Integer;
    Limited: Boolean;
    Unavailable: Boolean;
    ReadStatus: TReadStatus;
    CandidateCount: Integer;
    AdmittedIds: TCloudIds;
    AdmittedWidths: TIntegerArray;
    AdmittedCauses: TCloudCauses;
  end;

  TCloudLookupLimits = record
    Enabled: Boolean;
    Probes: Integer;
    Clouds: Integer;
    Transitions: Integer;
    MaxActiveStates: Integer;
    UseSpatialBias: Boolean;
    UseInCollapse: Boolean;
    UseScoring: Boolean;
    PromptPriority: Boolean;
  end;

  TCloudMask = record
    FromCloudId: Cardinal;
    ConditionCloudId: Cardinal;
    ToCloudId: Cardinal;
  end;

  TCloudLearnOptions = record
    Enabled: Boolean;
    MaxClouds: Integer;
    MaxSequenceBytes: Integer;
    MaxMembersPerCloud: Integer;
    MaxLinksPerCloud: Integer;
    MaxGapBytes: Integer;
    MaxHistoryFrames: Integer;
    MinSupport: Int64;
    MinDescriptionGain: Int64;
    MaxScratchBytes: Int64;
    Workers: Integer;
  end;

  TCloudLearnStats = record
    CloudCount: Integer;
    CloudLinkCount: Integer;
    SequenceCandidates: Int64;
    PrunedClouds: Int64;
    PrunedCloudLinks: Int64;
    ScratchBytes: Int64;
    CloudMerges: Integer;
    CloudSplits: Integer;
    DriftRounds: Integer;
    SelectedBytes: Int64;
    ProcessedBytes: Int64;
    OmittedBytes: Int64;
    SampledBytes: Int64;
    TruncatedStages: Integer;
  end;

  TCloudLinkIntervention = record
    Active: Boolean;
    CloudIndex: Integer;
    LinkIndex: Integer;
    Link: TCloudLink;
  end;

  { A reader is pinned for its lifetime. Positive IDs start at 1. }
  TMuseReader = class abstract
  public
    function ModelId: String; virtual; abstract;
    function Revision: String; virtual; abstract;
    function MaxSpan: Integer; virtual; abstract;
    function FindSpan(const ASpan: RawByteString;
      out AId: Cardinal): TReadStatus; virtual; abstract;
    function ReadIsland(const AId: Cardinal;
      out AIsland: TMuseIsland): TReadStatus; virtual; abstract;
    { Population metadata only. Readers without a count return zero. }
    function IslandCount: Cardinal; virtual;
    function HasClouds: Boolean; virtual;
    function CloudCount: Cardinal; virtual;
    function FindCloudsBySpan(const ASpan: RawByteString;
      out ACloudIds: TCloudIds): TReadStatus; virtual;
    function ReadCloud(const AId: Cardinal;
      out ACloud: TMuseCloud): TReadStatus; virtual;
    function ListCloudIds(out AIds: TCloudIds): TReadStatus; virtual;
    function RevisionStopCount: Int64; virtual;
    function RevisionContCount: Int64; virtual;
  end;

function DefaultCloudLookupLimits: TCloudLookupLimits;
function DefaultCloudLearnOptions: TCloudLearnOptions;

implementation

function DefaultCloudLookupLimits: TCloudLookupLimits;
begin
  Result := Default(TCloudLookupLimits);
  Result.Enabled := True;
  Result.Probes := 256;
  Result.Clouds := 32;
  Result.Transitions := 128;
  Result.MaxActiveStates := 16;
  Result.UseSpatialBias := False;
  Result.UseInCollapse := True;
  Result.UseScoring := True;
end;

function DefaultCloudLearnOptions: TCloudLearnOptions;
begin
  Result := Default(TCloudLearnOptions);
  Result.Enabled := True;
  Result.MaxClouds := 4096;
  Result.MaxSequenceBytes := 64;
  Result.MaxMembersPerCloud := 32;
  Result.MaxLinksPerCloud := 64;
  Result.MaxGapBytes := 64;
  Result.MaxHistoryFrames := 8;
  Result.MinSupport := 2;
  Result.MinDescriptionGain := 1;
  Result.MaxScratchBytes := 67108864;
  Result.Workers := 0;
end;

function TMuseReader.IslandCount: Cardinal;
begin
  Result := 0;
end;

function TMuseReader.HasClouds: Boolean;
begin
  Result := False;
end;

function TMuseReader.CloudCount: Cardinal;
begin
  Result := 0;
end;

function TMuseReader.FindCloudsBySpan(const ASpan: RawByteString;
  out ACloudIds: TCloudIds): TReadStatus;
begin
  ACloudIds := nil;
  if ASpan = '' then
  begin
    Exit(rsMissing);
  end;
  Result := rsMissing;
end;

function TMuseReader.ReadCloud(const AId: Cardinal;
  out ACloud: TMuseCloud): TReadStatus;
begin
  ACloud := Default(TMuseCloud);
  if AId = 0 then
  begin
    Exit(rsMissing);
  end;
  Result := rsMissing;
end;

function TMuseReader.ListCloudIds(out AIds: TCloudIds): TReadStatus;
begin
  AIds := nil;
  Result := rsMissing;
end;

function TMuseReader.RevisionStopCount: Int64;
begin
  Result := 0;
end;

function TMuseReader.RevisionContCount: Int64;
begin
  Result := 0;
end;

end.
