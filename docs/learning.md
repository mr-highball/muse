# Learning and evaluation

`LearnIslands` accepts ordered independent streams at their current positions.
It borrows them through EOF. Selection, caller labels, offsets, digests and
authors never enter the byte stream. Unselected sources are hashed and framed
without producing observations. SHA-256 uses FPC's streaming implementation.

Use `DefaultLearningLimits` and set `MaxDistance := 0` for a local-only control.
A completely zero-initialized limits record keeps the original defaults.
The learner version is `muse.learn.v6.0`, paired with optional Muse Clouds
(`muse.clouds.v1` in `src/muse.clouds.pas`). Version 6 builds on the bounded
adaptive recount and deterministic fixed-point integer boundary estimation
introduced in v5.2, adding unified evidence admission, variable-middle skip
discovery, cue-conditioned internal stopping, relabeling-invariant topological
3D placement with post-merge centroid re-relaxation, dense multi-byte island
consolidation, and a cloud layer above the islands. Older immutable
`muse.learn.v5.1` and `muse.learn.v5.2` revisions remain readable while stage
retries require a matching learner and cloud fingerprint.

| Limit | Default | Meaning |
| --- | ---: | --- |
| MaxSpan | 16 | Rolling widths 1 through 16, also the supported maximum |
| MaxDistance | 16 | Earlier positions for a condition, up to 4096 |
| MaxEvidence | 65,536 | Distinct retained spans |
| MaxLinks | 65,536 | Distinct retained alternatives |
| MaxProvenance | 8 | Sampled source occurrences per span and per link |
| Workers | 2 | Adaptive recount workers, from 1 through 16 |

## Counting and merging

A bounded circular window stores suffix identifiers. Hash indexes use exact
key comparisons. Each span occurrence has an independent 64-bit position.
A link represents `Cue → Value`, optionally conditioned on an earlier
`Given`. A site records one-byte predictions for every available cue width.
A one-byte cue can also predict multi-byte continuations. Earlier conditions
use widths 1 through 4, capped by span and distance, for a one-byte cue.
They predict the next byte and, at a source end, the complete remaining
suffix within the span limit. Each distinct condition votes once per site.
This avoids enumerating every distance against every value length.

`Support` counts that outcome. `Trials` counts opportunities, including
immediate ends. `Conflict = Trials - Support`. `Stops` counts occurrences
where the observed alternative ends its source or reaches a learned internal
boundary in adaptive mode. An empty alternative records
a source ending immediately after the cue and targets the cue's own island.
It competes with the one-byte outcomes. Longer spans can overlap, so their
probabilities should never be added to the next-byte distribution.

For small selections the exact online counter uses first-seen admission within
the configured budgets. If a selection has reached 2,048 bytes and that pass
has pruned evidence or links, version 5 replays the selected bytes through the
adaptive recount described below. Positive-length alternatives take priority
over terminal links in both paths. Dropped link observations remain in the
denominator of a retained context. Missing span endpoints are excluded from
the graph and the corresponding trials. Nonzero `PrunedEvidence` or
`PrunedLinks` signals approximation.

`DroppedProvenance` counts occurrences beyond the trace cap. Provenance is a
bounded audit sample, not sufficient statistics, and does not affect support
or trials. Offsets refer to the start of the span or predicted value, including
the position just past the final byte for immediate stops. `MaxProvenance = 0`
keeps counts but no occurrence records.

## Adaptive recount and resource scope

The adaptive path replays only selected sources and preserves source
boundaries. It counts every byte and adjacent byte pair exactly. For spans of
three or more bytes it samples one deterministic position per stratum, with a
stride derived from selected byte count and capped at 128. The sampling phase
uses the source-global offset, so block and worker boundaries do not repeat one
fixed phase. Candidate discovery is approximate; admitted candidates are then
recounted exactly across 1 MiB blocks with `MaxSpan` right overlap and the
required left history. Adaptive conditional recount aggregates variable-middle skip patterns
(`Given _ Cue -> Value`) directly alongside exact-lag links, so stable
contextual relations spread across varying middle bytes remain discoverable
within a fixed link budget. Earlier frames stay distinct from within-prompt
exact offsets (and are modeled separately in `muse.clouds.v1` via `clsHistory`
versus `clsPrompt` links). This budget tradeoff must be reported with
`Adaptive`, `WorkersUsed`, pruning and observation counters.

Internal stopping uses the full matrix of adjacent byte counts. For each
byte i, let c(i) be the sum of squared successor probabilities. A point
before j is a possible boundary when i has eight or more observations,
c(i) falls below the frequency-weighted mean, c(j) ≥ c(i), and
p(j | i) < c(i) raised to 1.5 (evaluated using deterministic fixed-point
integer arithmetic so threshold decisions do not depend on x87 versus SSE
intermediates). In `muse.learn.v6.0`, stopping is cue-conditioned: multi-byte
cues do not blindly inherit global 1-byte `Stop[b1, b2]` cuts when the longer
cue itself predicts continuation strongly, reducing premature mid-word clips.
Real source endings always count, and worker block boundaries have no special
meaning.

The adaptive dictionary uses unified evidence admission across bigrams and
stride-scaled 3..`MaxSpan` spans in descending mass order so rare count-1
bigrams cannot evict frequent longer spans. Link admission preserves recurring
1-byte transitions (`Mass >= 2`), longer positive continuations, and aggregated
variable-middle distal links, reclaiming any unused distal reserve for deferred
local links before spending remaining capacity on one-byte immediate EOF links.
EOF support and stops count source endings; trials remain the complete count of
the cue. A full link budget therefore preserves continuations and may omit
terminal alternatives. Such an omission remains visible in `PrunedLinks`.

Memory scales with configured evidence/link caps, the fixed byte/pair tables,
one block per active worker, bounded trace arrays, and the retained top
candidates. It does not require the selected corpus to remain in RAM. Longer
candidate samples are externally sorted into bounded run pages before the
counting pass. This improves large-input behavior but is not a claim of linear
resident memory for arbitrarily large configured caps: `MaxEvidence` and
`MaxLinks` directly size several arrays.

Selections up to 128 KiB remain in memory. Larger selections spill to an
OS-lifetime scratch stream. Windows opens a temporary file with
delete-on-close; POSIX creates mode `0600` storage and immediately unlinks it
while keeping the descriptor open. The external sort uses the same lifecycle.
This protects normal completion and process crashes, but it is not secure
erasure of filesystem blocks or swap. Operators handling sensitive corpora
must choose encrypted temporary storage and an appropriate host policy.

Adaptive recount uses `TThread`. On POSIX, maintained program entry points
must load FPC's `cthreads` unit before other units; embedding applications have
the same runtime obligation.

`MergeLearningResults` requires matching effective settings and unpruned
statistics within global limits. It rebases contribution indices, recomputes
denominators and rebuilds groups. When exact merging is impossible use one
ordered rebuild. Canonical byte order assigns revision-local IDs and breaks
ties independently of input order for exact evidence.

## Adaptive island consolidation

An island is a unit of retrieval. Grouping affects which evidence can be
activated under a read budget. Its position also influences prediction.
For a topology-only comparison, preserve coordinates or clear placement on
all sides of the comparison.

1. Form a sparse graph from unconditional one-byte transitions and adjacent
   prefix/suffix containment. A transition needs two observations. Divide
   support by the larger endpoint count, so hubs are discounted from both
   directions. Containment uses the longer span count with weight 0.9; a
   one-observation extension cannot attach directly to a one-byte span.
2. Keep candidate connections with absolute weight at least 0.35. When the
   same observation is represented by transition and containment evidence,
   use the stronger witness rather than adding both. This v5 rule prevents
   the width-dependent double counting present in earlier consolidation.
   All learned transitions remain available for prediction regardless of
   grouping. Weights are integer millionths, so threshold decisions do not
   depend on x87 versus SSE intermediates.
3. Initialize 3D coordinates with `StructuralAnchor` (`src/muse.spatial.pas`)
   derived purely from graph topology rather than raw byte hashes so bijective
   byte relabelings preserve relationships and predictions. Perform simultaneous
   tethered relaxation passes over the sparse graph using integer distances
   (`IslandDistance`), with a 1,000,000-unit cutoff in a cube of side 2,000,000.
   Merged groups inherit the membership-weighted centroid and re-relax
   neighboring forces on contracted centroids after each merge round. A new
   revision recomputes the space from the accumulated evidence without
   overwriting previous coordinates.
4. In each round combine transition mass and multi-byte containment density so
   cohesive multi-byte phrase lattices can consolidate past four spans while
   single-bridge 1D chains stay bounded. Require raw affinity of at least 0.70,
   merge mutual strongest neighbors in disjoint pairs, and rebuild sums and
   contracted centroid forces after every round. Bound a group to the square
   root of vocabulary size rounded up, clamped to 8–128 spans, with at least
   two groups for vocabularies over two spans. These are experimental locality
   policies.
5. Rebuild every link against the final ownership map, including conditional
   edges and self-links. Recompute from counts on every explicit update.
   Repeated bridges can join old groups and contradictory evidence can split
   them again. An open reader continues to use its immutable revision.

The evidence tests cover recurrent pairs, combined moderate bridges, chain
resistance, splits, shared separators, source order and width changes. They are
regression controls, not a universal calibration. Thresholds 0.35/0.70, the
spatial cutoff, tether strength, eight relaxation passes and the square-root
size cap can drift as corpus mix, span cap, pruning and adaptive admission
change. Before treating island counts or locality as scientific evidence,
calibrate these values on held-out corpora and report sensitivity bands,
topology statistics, pruning, adaptive status and retrieval-budget outcomes.

## Scoring

`PredictWithBackoff` orders competing distributions by collision probability
(the sum of squared next-byte and end probabilities), recency and a small
width preference. A prompt condition must precede the cue. Matching allows
one extra intervening byte beyond the learned distance. Within the prompt
the recency multiplier is `1 / (1 + 0.005 × min(32, distance))`. For prior frames
it is `0.85 / (1 + 0.2 × newer frames + 0.1 × relative backward offset)`.
The rightmost match wins within a frame. Multiply concentration by
`trials / (trials + 0.025)` to discount scarce support. This small prior
preserves exact discriminating cues in tiny fixtures. Width contributes
`1 + 0.02 × (cue bytes + condition bytes)`. These are explicit policies.
`Predict` returns one coherent distribution. Generation can try another
tier if no legal, available transition remains. A byte ceiling or failure
downstream does not trigger a tier switch. Candidate
ranking never switches tiers to accommodate an expected answer. Ties use canonical byte order.
Ablating a link masks its evidence and preserves the original denominator of
its siblings. `DisableLink` masks one (cue, given, value) tuple. Surviving
longer values can keep the conditional tier active. For a whole-context
ablation disable every value in that context. Restoration checks identity
and copies the modified arrays.

For competition among one-byte outcomes, the longest active placed span
ending just before the cue anchors the input. Require two matching bytes
when multiple prior bytes exist. Follow-up steps restrict this window to
the original input excluding its final byte. For a target at Euclidean
distance d use `1 + 0.25 / (1 + (d / 500000)^2)` and renormalize across
placed next-byte alternatives to preserve their total probability.
Unplaced targets, EOF and overlapping longer spans retain their original
mass. `TPrediction.Anchor` and `Distance` expose this adjustment. These
coordinates are an experimental projection of relationships. Distances
are comparable within one model space, without any assigned meaning for
the individual axes.

`RankCandidates` compares supplied strings with a log-domain dynamic program
over complete segmentations. Interior segments need continuation evidence.
Final segments need stopping evidence. `LogScores` are authoritative.
Unsupported candidates have log score negative infinity and score zero.
For display the exponent is floored at −700 for supported candidates.
Uncertainty is relative to the supplied set and lacks calibration. Collision,
recency and width coefficients are policy parameters, not learned confidence;
evaluate reliability diagrams or equivalent held-out calibration before using
them as probabilities.
There is no task selector. A single condition cannot in general represent
the joint XOR of two separated cues.

## Muse Clouds (`muse.clouds.v1`)

`src/muse.clouds.pas` implements an optional learned graph above the islands
(`TMuseModel = Islands + Clouds`, `CloudLearningVersion = 'muse.clouds.v1'`).
Islands still own exact bytes and local constraints; a cloud (`TMuseCloud`)
groups spans across islands via `TCloudMember` bindings (exact span, owning
island ID, sequence ordinal, support, trials and millionths weight) and allows
a span to participate in multiple clouds.

- **MDL sequence discovery (`ckSequence`):** Discovers recurring ordered
  compositions of adjacent spans (including sequences longer than `MaxSpan`)
  scored by net description-length gain (`DescriptionGain`) including
  dictionary cost. Retains competing interpretations of shared prefixes and
  recounts admitted candidates from the selected-source tape across source
  boundaries with worker-count parity and bounded scratch space.
- **Contextual links (`clsPrompt` / `clsHistory`) and multi-cue clouds (`ckContext` / `ckHybrid`):**
  Learns directed `TCloudLink` relationships across variable gaps while keeping
  within-prompt byte gaps (`clsPrompt`) distinct from earlier-turn frame gaps
  (`clsHistory`). Tracks `Support`, `Conflict`, `Trials`, distance bounds,
  ubiquity/small-sample discounted `Weight`, optional `TargetIsland`/`TargetSpan`
  hints, and `Hard` structural feasibility versus soft preference, plus
  multi-cue contextual clouds (`ckContext`) that group co-occurring cues.
- **Evolving 3D geometry:** Clouds carry their own `TIslandPosition` XYZ
  coordinates (`±1,000,000`), updated by relationship-driven drift, merges and
  splits during explicit learning, with `RemapCloudIslands` keeping island IDs
  aligned after island changes. Bijective byte relabelings preserve cloud
  relationships and predictions; published revisions remain immutable.
- **Segment-invariant matching and interventions:** `MatchClouds` matches the
  flattened prompt and partial output stream so segmented output produces the
  same overlapping hypotheses as a single segment, querying `FindCloudsBySpan`
  before opening underlying islands. `DisableCloudLink` and `RestoreCloudLink`
  support causal ablation tests, and `CloudOptionsFingerprint` binds effective
  cloud limits (excluding `Workers`) into revision staging fingerprints.

## Checks

Run `./build.ps1 -Tests evidence,adaptive,cloud,ranking`. On the original Windows target
the following optional commands use a local corpus outside source control.

```powershell
./build/native/3.3.1/i386-win32/bin/muse.evidence.exe 'E:\muse-data\enwik8\enwik8'
New-Item -ItemType Directory -Force build/scale | Out-Null
fpc -Mdelphi -Sa -Cr -Co -Ci -gl -Fusrc -FUbuild/scale -FEbuild/scale tools/muse.scale.lpr
./build/scale/muse.scale.exe 'E:\muse-data\enwik8\enwik8' 300
```

The evidence executable uses 512 bytes with span and distance 4. The scale
tool takes an explicit prefix length and default settings. Report exact versus
adaptive mode, workers used, selected bytes, evidence/run scratch bytes,
observations, pruning, provenance drops, island-size distribution and retrieval
quality alongside elapsed time and peak working set. Keep learning and
evaluation ranges separate. Host timings are not portable performance claims;
compare algorithms with the same compiler, architecture, storage and corpus.
