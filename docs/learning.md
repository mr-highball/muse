# Learning and evaluation

`LearnIslands` accepts ordered independent streams at their current positions.
It borrows them through EOF. Selection, caller labels, offsets, digests and
authors never enter the byte stream. Unselected sources are hashed and framed
without producing observations. SHA-256 uses FPC's streaming implementation.

Use `DefaultLearningLimits` and set `MaxDistance := 0` for a local-only control.
A completely zero-initialized limits record keeps the original defaults.
The learner version is `muse.learn.v4`.

| Limit | Default | Meaning |
| --- | ---: | --- |
| MaxSpan | 16 | Rolling widths 1 through 16, also the supported maximum |
| MaxDistance | 16 | Earlier positions for a condition, up to 4096 |
| MaxEvidence | 65,536 | Distinct retained spans |
| MaxLinks | 65,536 | Distinct retained alternatives |
| MaxProvenance | 8 | Sampled source occurrences per span and per link |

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
where the observed alternative ends its source. An empty alternative records
a source ending immediately after the cue and targets the cue's own island.
It competes with the one-byte outcomes. Longer spans can overlap, so their
probabilities should never be added to the next-byte distribution.

First-seen evidence fills the configured budgets. Positive-length alternatives
take priority over terminal links. Dropped link observations remain in the
denominator of a retained context. Missing span endpoints are excluded from
the graph and the corresponding trials. Nonzero `PrunedEvidence` or
`PrunedLinks` signals approximation and possible source-order bias.
`DroppedProvenance` counts samples beyond the trace cap. Sampling affects
audit detail only. Offsets refer to the start of the span or predicted value,
including the position just past the final byte for immediate stops.

`MergeLearningResults` requires matching effective settings and unpruned
statistics within global limits. It rebases contribution indices, recomputes
denominators and rebuilds groups. When exact merging is impossible use one
ordered rebuild. Canonical byte order assigns revision-local IDs and breaks
ties independently of input order for exact evidence.

## Adaptive island consolidation

An island is a unit of retrieval. The underlying constraints determine
predictions. With full evidence, changing only placement should preserve
scores. Under a read budget, placement determines which evidence is available.

1. Form a sparse graph from unconditional transitions and adjacent prefix
   and suffix containment at all widths. A transition needs two observations.
   Divide joint support by the larger endpoint count, so the affinity has
   to be high from both ends. Two unrelated topics cannot acquire strong
   mutual attraction from a common separator alone.
2. Weight containment by 0.9. Singleton extensions can share a longer rare
   span but cannot attach to a single byte solely through containment.
   For grouping, keep connections with weight at least 0.35. All learned
   transitions remain available for prediction. The learner represents
   weights as integer millionths, truncating fractions before comparisons
   so a threshold tie has the same result on Win32 and Win64.
3. In each round sum the surviving weights between each pair of distinct
   communities. Divide this mass by half the larger membership, with a
   minimum divisor of one. Require affinity of at least 0.70 and merge
   mutual strongest neighbors in disjoint pairs. Rebuild the sums after
   every round. Two links of weight 3/8 can join two pairs. A single link
   of weight one cannot pull a third pair into that four-member group.
   Bound a group to the square root of vocabulary size rounded up, clamped
   to 8–128 spans, with at least two groups for vocabularies over two spans.
   These are experimental locality policies.
4. Rebuild every link against the final ownership map, including conditional
   edges and self-links. Recompute from counts on every explicit update.
   Repeated bridges can join old groups and contradictory evidence can split
   them again. An open reader continues to use its immutable revision.

The evidence tests start with three recurrent pairs. One crossing sample
leaves all three intact. Six crossing samples join two communities and retain
both sets of constraints. The controls cover an exact reordered rebuild, combined moderate
bridges, a single-link chain, splits and topics sharing a separator.

## Scoring

`PredictWithBackoff` orders competing distributions by collision probability
(the sum of squared next-byte and end probabilities), recency and a small
width preference. A prompt condition must precede the cue. Matching allows
one extra intervening byte beyond the learned distance. Within the prompt
the recency multiplier is `1 / (1 + 0.005 × distance)`. For prior frames
it is `1 / (1 + 0.2 × newer frames)`. Width contributes a factor of
`1 + 0.02 × (cue bytes + condition bytes)`. These are explicit policies.
`Predict` returns one coherent distribution. Generation can try another
tier when a hard constraint eliminates that entire distribution. Candidate
ranking never switches tiers to accommodate an expected answer. Ties use canonical byte order.
Ablating a link masks its evidence and preserves the original denominator of
its siblings. Restoration checks identity and copies the modified arrays.

`RankCandidates` compares supplied strings with a log-domain dynamic program
over complete segmentations. Interior segments need continuation evidence.
Final segments need stopping evidence. `LogScores` are authoritative.
Unsupported candidates have log score negative infinity and score zero.
For display the exponent is floored at −700 for supported candidates.
Uncertainty is relative to the supplied set and lacks calibration.
There is no task selector. A single condition cannot in general represent
the joint XOR of two separated cues.

## Checks

Run `./build.ps1 -Tests evidence,ranking`. On the original Windows target
the following optional commands use a local corpus outside source control.

```powershell
./build/native/3.3.1/i386-win32/bin/muse.evidence.exe 'E:\muse-data\enwik8\enwik8'
New-Item -ItemType Directory -Force build/scale | Out-Null
fpc -Mdelphi -Sa -Cr -Co -Ci -gl -Fusrc -FUbuild/scale -FEbuild/scale tools/muse.scale.lpr
./build/scale/muse.scale.exe 'E:\muse-data\enwik8\enwik8' 300
```

The evidence executable uses 512 bytes with span and distance 4. The scale
tool takes an explicit prefix length and default settings. Report pruning
and provenance counts alongside time and working set. Keep evaluation
ranges separate.
