# Bounded disk-backed graph-edit evidence index

The [G02 transformation experiment](transformations.md) showed that
composing two independent learned edits recovers unseen combinations such
as `AA 40 50 55` for `F0 10 20 7E` without adding a permanent adjacency
edge between previously unconnected outputs. Its fixture learner
([muse.transformations.pas](../tests/fixtures/muse.transformations.pas)),
however, retains raw training records in memory and compares ordered
record contrasts against every other contrast — a step that grows as
$O(R^4)$ and had to be capped at 32 records.

[`src/muse.edits.pas`](../src/muse.edits.pas) replaces that prototype with
a public, WFC-independent, bounded, revision-local evidence index stored
on disk alongside an Argo revision as `revisions/<rev>/edits.index`
(`muse.edits.v2`, format version 2, backward-readable from v1). No
complete source collection is copied to the index. Literal fragments,
conditions and replacement bytes remain readable and are explicitly
accounted in `TGraphEditLearnStats`. Inference is strictly read-only.

## Streaming discovery, collection provenance and bounded memory

`LearnGraphEditIndex` provides four overloads over `TMuseSpans` or
streaming `TLearningSource` records, optionally paired with explicit
`ACollectionIds`, together with the pinned revision's `TMuseIslands` and
explicit `TGraphEditOptions` caps (`MaxAnchors`, `MaxTemplates`,
`MaxRules`, `MaxKnownPrompts`, `MaxRecordBytes`, `MaxScratchBytes`,
`MinSupport`, `MinDistinctCollections`, `RetainCompetingRules`,
`CachePages`):

The stream overloads make bounded passes over selected, seekable sources.
Keep each source stable until learning returns. Each read starts at the
caller's position, reads at most `MaxRecordBytes + 1` bytes and restores
the position even on failure. Oversized and unselected records are
skipped. The learner buffers one input at a time and retains a bounded
sample for each admitted family. `MaxScratchBytes` caps the total byte
lengths of those samples. Exhausting it returns false with
`ScratchLimitReached`. A 65,537th distinct eligible record returns false
with `RecordLimitReached`. An already counted duplicate can still be
recognized at capacity.

1. **Deduplication & deterministic saturated family ranking (Pass 1a/1b).**
   Each incoming record is hashed to a 128-bit SHA-256 prefix digest
   (`TDigestSet`) so duplicate records never inflate support. Candidate
   structural families are ranked canonically by `(RecordCount desc,
   Signature asc)` and capped at `MaxAnchors` before allocating scratch
   samples, making saturated anchor eviction order-invariant and spending
   zero scratch on pruned families. Each admitted family retains at most a
   deterministic bottom-64 min-hash sample during skeleton extraction and
   discards it immediately afterward.
2. **Recursive literal skeletons & sub-slot factorization (Pass 1c).**
   Two-round residual literal extraction finds 100%-frequency delimiter
   literals while pruning accidental in-slot characters that fuse with
   adjacent delimiters. Fixed-width gaps of 2–4 bytes split into atomic
   single-byte slots only when every position varies ($\ge 2$ distinct
   bytes), distinct full spans exceed $\sum_p (d_p - 1) + 1$, and observed
   combinations cover at least 50% of the Cartesian product $\prod_p d_p$.
3. **Exact collection provenance & conflict-aware aggregation (Pass 2).**
   Each record resolves to a stable collection identity (explicit
   `ACollectionIds[I]`, `TLearningSource.ContentId`, or unique record
   ordinal when the explicit-ID overload is not used). Explicit collection
   arrays must match the input record count and contain no blank identities;
   malformed provenance fails learning instead of silently synthesizing
   per-record collections. Per-rule collection ordinals are deduplicated in
   sorted integer lists (`DistinctCollections`) with zero 64-bit
   wraparound, while `SourceMask` remains as a 64-bit summary mask.
   `MinDistinctCollections` (when $\ge 2$) rejects rules supported only by
   multiple records from a single collection. When the rule accumulator
   reaches capacity, compaction first evicts entries proven conflicting
   (`Trials > Support + 1`) before touching low-support survivors.
4. **Conflict-free admission & deterministic rule truncation.** Under
   default options (`RetainCompetingRules = False`), a rule enters the
   index only when `Support >= MinSupport`, `Conflict = 0`,
   `DistinctCollections >= MinDistinctCollections`, both spans are owned
   by pinned islands, and at least two distinct condition values for
   `(AnchorId, SrcSlot, DstSlot)` are conflict-free. Setting
   `RetainCompetingRules = True` retains competing supported rules
   (`Support >= MinSupport`) alongside exact `Conflict` counts so
   `DiscoverCandidates` can feed multi-alternative domains to joint
   decoders while `Propose` continues to require `Conflict = 0`. Saturated
   `MaxRules` truncation ranks canonically by `(Margin desc, Support desc,
   CompareRulesForStorage asc)` so final rule eviction is order-invariant
   when the bounded aggregation stage did not compact. `PrunedRules` includes
   both aggregation compaction and final truncation; callers must not treat an
   index with aggregation pruning as an exact census of all candidate rules.

## Revision-local binary format (`MUSEEDX1` v2) and fail-closed reads

`TGraphEditWriter.WriteIndex` serializes `muse.edits.v2` (`MUSEEDX1`)
into a temporary file in the target revision directory, flushes to disk
(`FlushFileBuffers` / `fpFSync`), and atomically replaces `edits.index`
(`MoveFileExW` / `fpRename`):

- **Header:** magic `MUSEEDX1`, format version `2`, `MinSupport`,
  `MinDistinctCollections`, `ModelId`, `Revision`, `ManifestDigest`,
  counts (`SourceRecords`, `DistinctRecords`, `DistinctCollections`,
  anchors/rules/prompts and pruned totals), storage accounting
  (`AnchorLiteralBytes`, `RuleSpanBytes`, `UniqueRuleSpanBytes`,
  `PromptHashBytes`, `PageHashBytes`), and section directory offsets.
- **Anchor table:** canonical relabeling-invariant anchor skeletons
  (literals, slot specs, observed `(SrcSlot, DstSlot)` routes).
- **Sorted prompt-hash table:** fixed 22-byte entries
  `(AnchorId, BoundaryLit, Digest128)` searched on disk in $O(\log N)$ so
  retained training prompts return `gesUnchanged`. When `PrunedPrompts > 0`,
  absence on a matching anchor returns `gesLimit` rather than assuming
  novelty.
- **Sorted rule bucket directory & bucket payload:** fixed 28-byte entries
  `(KeyHash, AnchorId, SrcSlot, DataOffset, DataBytes)` searched on disk
  in $O(\log B)$ and decoded strictly through the verified 4 KiB LRU page
  cache.
- **Per-page SHA-256 table (`PageHashOffset`):** fixed 16-byte 128-bit
  SHA-256 digests covering every 4 KiB page of `[0, PageHashOffset)`.
- **Trailing 32-byte SHA-256 footer:** authenticates the complete file
  including header, anchors, prompt hashes, rules and page digests.

`TGraphEditStore` opens `edits.index` strictly read-only
(`fmOpenRead or fmShareDenyWrite`). Passing `AExpectedManifestDigest` to
`TGraphEditStore.Create` binds the active store to the exact Argo
manifest digest (`gesIncompatible` on mismatch even when `(ModelId,
Revision)` labels match). On open, v2 stores verify every page covering
the header and anchor table immediately. During demand-paged reads,
`ReadPageCached` verifies every fetched 4 KiB page against `FPageHashes`
and fails closed with `gesDamaged` on any short read, OS error or page
digest mismatch — even if the caller did not run `FullValidation` first.
`FullValidation` verifies both the trailing 32-byte SHA-256 footer and
every 4 KiB page digest, recording `LastValidationStats` (`BytesRead`,
`WallMs`, `VerifiedPages`, `Passed`).

## Blind candidate discovery and forced-first-field retrieval

- **`TGraphEditStore.RetrieveCandidatesAfterPrefix`** verifies a forced
  output prefix against proposed edit sites (e.g., `F0 10 20 7E` +
  `AA 40` → `50` → `AA 40 50 55`) and returns the next missing candidate
  with island owners and read accounting without creating any permanent
  island link.
- **`TGraphEditStore.DiscoverCandidates`** exposes read-only blindly
  discovered output sites (`LeftLiteral`, `RightLiteral`, `JoinedNext`,
  `SrcSlot`, `DstSlot`, `ConditionSpan`, `CondOwnerIslandId`, and all
  owned admitted `Alternatives` with their own `LearnedExtent`, `Support`,
  `Conflict`, `DistinctCollections`, and `BaseSpan`) purely from
  `(edits.index, TMuseReader, APrompt, AMask)` without ever receiving an
  expected answer, offset, replacement width or answer-specific mask.

## Verification receipts (`tests/muse.edit.lpr`)

Verified independently on **Win32 (i386)** and **Win64 (x86_64)** with
FPC 3.3.1 (`-Mdelphi -Sa -Cr -Co -Ci -gl -vewn`, zero warnings and zero
notes in `src/muse.edits.pas`, `tests/muse.edit.lpr` and
`tests/muse.editdiscover.lpr`, plus `tests/muse.boundary.lpr` passing).

### Development, fresh withheld, provenance, integrity and saturation

| Check | Exact / outcome | False additions | Cold bytes | Warm bytes | Active islands |
| --- | ---: | ---: | ---: | ---: | ---: |
| Development folds (`ReferenceFolds`, 8 splits, manifest-bound) | 32/32 | 0 shuffled, 0 unchanged | 22,520 | 0 | 112 |
| Fresh withheld folds (`TransferFolds`, 5 tables, manifest-bound) | 25/25 | 0 shuffled, 0 unchanged | 20,678 | 0 | 90 |
| Forced first field (`F0 10 20 7E` + `AA 40` → `50`) | Exact (`AA 40 50 55`) | 0 permanent `40 → 50` links | > 0 | 0 | ≥ 2 |
| Ambiguous 50/50 & opposing (2-vs-2 and 2-vs-1) | Clean factor `C+b` exact | 0 ambiguous, 0 opposing | — | — | — |
| Collection provenance (1 col rejected; ordinals 1 & 65 = 2; 80 cols = 80) | Exact past 64 ordinals | 0 single-collection leaks | — | — | — |
| Exact manifest digest binding (`Create(..., WrongDigest)`) | `gesIncompatible` | — | — | — | — |
| Unverified/tampered payload page (without `FullValidation`) & truncation | Fail-closed `gesDamaged` | — | — | — | — |
| Saturated anchors (2/4) & rules (8/32) reversed vs original | Identical counts & rules | — | — | — | — |
| Record (65,536), scratch & prompt limits (`gesLimit` on pruned table) | Fail-closed PASS | — | — | — | — |
| Relabeling, reversed/duplicate order, stream overload & incremental `rev-1`/`rev-2` | Identical / immutable PASS | — | — | — | — |

### Scaling, storage accounting and full-validation cost

Tested on structured 20-column tables with 20 strictly withheld diagonal
combinations (`MaxAnchors = 16`, `MaxRules = 2048`,
`MaxKnownPrompts = 8192`, `PrunedPrompts = 0`), one Argo island per
distinct span, and zero raw records retained in `edits.index`:

| Records | Islands | Rules | Index B | Literal B | Rule span B (unique B) | Page-hash B | Full-val B (ms) | Cold B | Warm B | Active islands | Exact |
| ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| 480 | 90 | 90 | 31,695 | 9 | 675 (270) | 128 | 31,695 (0) | 31,535 | 0 | 80 | 20/20 |
| 980 | 140 | 140 | 59,632 | 9 | 1,050 (420) | 240 | 59,632 (0) | 51,168 | 0 | 80 | 20/20 |
| 1,980 | 240 | 240 | 115,506 | 9 | 1,800 (720) | 464 | 115,506 (0) | 86,016 | 0 | 80 | 20/20 |

At `R = 1,980`, learning takes `47 ms` (Win64) / `63 ms` (Win32),
`FullValidation` reads all `115,506 B` (`0 ms`), and 20 cold withheld
queries read `86,016 B` of verified index pages (`1,075.2 B` per active
island) followed by `0 B` on warm replay (excluding Argo I/O).

## Blind discovery comparison (`tests/muse.editdiscover.lpr`)

To separate candidate discovery from supplied answer structure,
[`tests/muse.editdiscover.lpr`](../tests/muse.editdiscover.lpr) freezes
six brand-new framed tables with **24 distinct prompts** covering unequal
replacement lengths (`2..7 B`), adjacent changing fields with zero
separator, repeated outputs (`SrcSlot` sharing discovered automatically),
50/50 ambiguous mappings, seen prompts already solved by native
`Generate`, and harmful-change traps (asymmetric 2-vs-1 opposing records
and already-correct native frames beside a distractor family).

Only the published Argo v3 model and manifest-bound `edits.index` enter
the read-only experimental pipeline beside ordinary `Generate`. No solver
receives expected answers, byte offsets, replacement widths, repeat
labels or answer-specific masks. All four methods are compared on the
exact same blindly discovered alternatives (identical results on Win32
and Win64):

| Method | Exact / 24 | Novel exact / 12 | Missing 2nd-field recall / 12 | Harmful changes on native-correct / 6 | Wrong on traps | Abstained (tied) |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| Ordinary native `Generate` | 6/24 | 0/12 | 0/12 | 0/6 | 0 | 0 (0) |
| Direct edit (`Propose`) | 24/24 | 12/12 | 12/12 | 0/6 | 0 | 6 (0) |
| Deterministic joint search (blind + Argo links) | 24/24 | 12/12 | 12/12 | 0/6 | 0 | 6 (4) |
| Joint WFC propagation (blind + Argo links) | 24/24 | 12/12 | 12/12 | 0/6 | 0 | 6 (4) |

Per-family breakdown (`native` / `direct-edit` / `deterministic` /
`wfc-joint`): `unequal-lengths` `0/4` vs `4/4` / `4/4` / `4/4`;
`adjacent-neighbor-change` `0/4` vs `4/4` / `4/4` / `4/4`;
`repeated-outputs` `0/4` vs `4/4` / `4/4` / `4/4`;
`ambiguous-mappings` `0/4` vs `4/4` / `4/4` / `4/4` (all 4 abstained,
detected as exact ties in both deterministic and WFC);
`unchanged-already-correct` `4/4` across all four (`gesUnchanged`
preserved native verbatim); `harmful-change-trap` `2/4` native vs `4/4`
across all three edit overlays (`2/2` opposing abstained, `2/2` native
frames untouched).

- **Causal ablation (derived solely from blind traces):** masking
  Factor 1's traced winning Argo link (or edit rule) causes abstention
  and restoring recovers the exact reply on **12/12** novel cases;
  masking and restoring Factor 2 succeeds on **12/12** novel cases.
- **Repeated-site equality consistency (64 seeds × 4 repeated cases):**
  blindly discovered `SrcSlot` equality yields **`0/256`** inconsistent
  repeats in linked WFC versus **`48/256`** in unlinked site draws.
- **Read-only cost & integrity:** `32,699 B` cold index reads (`0 B` warm
  replay), `936,402 B` Argo cold reads across `41` reads and `119` active
  islands (`274.8 B` index and `7,868.9 B` Argo per active island); all
  six `edits.index` SHA-256 digests unchanged before and after inference.
- **Honest interpretation:** Once `edits.index` discovers candidate sites
  and alternatives blindly, deterministic joint search and joint WFC tie
  identically (`24/24`, `0` harmful changes) while adding real Argo v3
  link verification and explicit tie detection over direct edits; WFC's
  distinct gain remains enforcing equality coupling on weighted soft site
  decisions (`0/256` vs `48/256`). G02 remains Draft and ordinary
  `Generate` remains unchanged.

## Reproduce

```powershell
./build.ps1 -Rebuild -Tests edit
./build.ps1 -Rebuild -Win64 -Tests edit
./build.ps1 -Rebuild -Tests editdiscover
./build.ps1 -Rebuild -Win64 -Tests editdiscover
```

Both `tests/muse.edit.lpr` and `tests/muse.editdiscover.lpr` run
standalone with either an explicit scratch directory argument or an
auto-created temporary directory cleaned up on exit.

## Boundaries and open limits

- **Opt-in scope.** Callers run the edit store directly. Ordinary
  `Generate`, context and HTTP replies do not consume edit proposals.
- **Skeleton scope.** Anchor extraction assumes each record family shares
  recurring structural literals or fixed-width packed frames. False
  additions on unframed prose and noisy sources remain unmeasured.
- **Strict conflict-free admission.** Requiring `Conflict = 0` in
  `Propose` eliminates false additions under shuffled and opposing
  controls. Noisy corpora with occasional label errors will abstain on
  conflicted values until a future calibrated threshold is justified
  against paired negative controls.
