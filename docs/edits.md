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
on disk alongside an Argo revision as `revisions/<rev>/edits.index`. No
complete source collection is copied to the index. Literal fragments,
conditions and replacement bytes remain readable. Inference is read-only.

## Streaming discovery and bounded memory

`LearnGraphEditIndex` accepts either `TMuseSpans` or streaming
`TLearningSource` records together with the pinned revision's
`TMuseIslands` and explicit `TGraphEditOptions` caps (`MaxAnchors`,
`MaxTemplates`, `MaxRules`, `MaxKnownPrompts`, `MaxRecordBytes`,
`MaxScratchBytes`, `MinSupport`, `CachePages`):

The stream overload makes four passes over selected, seekable sources.
Keep each source stable until learning returns. Each read starts at the
caller's position, looks at at most `MaxRecordBytes + 1` bytes and restores
the position even on failure. Oversized records are skipped. The learner
buffers one input at a time and retains a bounded sample for each family.
`MaxScratchBytes` caps the total byte lengths of those samples. It excludes
the current input, digest tables, rule counters and the caller's islands.
Exhausting it returns false with `ScratchLimitReached`. A 65,537th
distinct eligible record returns false with `RecordLimitReached`. An
already counted duplicate can still be recognized at capacity.

1. **Deduplication & family grouping (Pass 1a/1b).** Each incoming record
   is hashed to a 128-bit SHA-256 prefix digest (`TDigestSet`) so duplicate
   sources never inflate support. Distinct records are grouped into at
   most `MaxAnchors` structural families using 1–4 byte prefix and interior
   bigram frequencies. Only a deterministic bottom-64 min-hash sample per
   family is kept in transient scratch memory during skeleton extraction
   and discarded immediately afterward; this keeps skeleton discovery
   order-invariant and representative even on sorted multi-thousand-record
   corpora.
2. **Recursive literal skeletons & sub-slot factorization (Pass 1c).**
   Within each family, two-round residual literal extraction finds
   100%-frequency delimiter literals while pruning accidental in-slot
   characters that fuse with adjacent delimiters. Fixed-width gaps of 2–4
   bytes are split into atomic single-byte slots only when every position
   varies ($\ge 2$ distinct bytes), distinct full spans strictly exceed
   the additive bound $\sum_p (d_p - 1) + 1$, and observed combinations
   cover at least 50% of the Cartesian product $\prod_p d_p$. This
   factorizes packed binary fields (`cdBinary`, `opaque-nul-reordered`)
   without fragmenting single-factor multi-byte tokens.
3. **Conflict-aware streaming rule aggregation (Pass 2).** One linear pass
   over distinct records computes 128-bit SHA-256 prompt
   hashes (for every interior literal boundary, capped at
   `MaxKnownPrompts`) and accumulates `(AnchorId, SrcSlot, DstSlot,
   ConditionSpan -> TargetOutputSpan)` counts alongside exact
   `(AnchorId, SrcSlot, DstSlot, ConditionSpan)` trial counts and island
   owners. When the bounded rule accumulator reaches capacity, compaction
   first evicts entries already proven conflicting (`Trials > Support + 1`)
   before touching low-support survivors — keeping exact support counts
   for conflict-free rules in strictly bounded memory.
4. **Conflict-free systematic admission.** A rule enters the index only
   when `Support >= MinSupport`, `Conflict = 0`, both condition and target
   spans are owned by islands in the pinned revision, and at least two
   distinct condition values for `(AnchorId, SrcSlot, DstSlot)` are
   conflict-free. This excludes opposing records (both symmetric 2-vs-2
   and asymmetric 2-vs-1) as well as isolated single-token coincidences
   under shuffled responses.

Every surviving rule records `SourceMask`, `DistinctSources`, `Support`,
`Trials`, `Conflict`, `ConditionSpan`, `LearnedExtent`, `BaseOutputSpan`,
`TargetOutputSpan`, and island IDs (`CondOwnerIslandId`,
`BaseOwnerIslandId`, `TargetOwnerIslandId`).

In v1, `DistinctSources` counts supporting distinct records. Multiple
records can originate from one collection. The `SourceMask` aliases
record ordinals modulo 64. Neither field establishes independent source
provenance. A source-level experiment needs stable collection identifiers.

## Revision-local binary format and read-only inference

`TGraphEditWriter.WriteIndex` serializes `muse.edits.v1` (`MUSEEDX1`)
into a temporary file in the target revision directory, flushes to disk
(`FlushFileBuffers` / `fpFSync`), appends a 32-byte SHA-256 footer over
the complete payload, and atomically replaces `edits.index`
(`MoveFileExW` / `fpRename`):

- **Header:** magic `MUSEEDX1`, format version, `MinSupport`, `ModelId`,
  `Revision`, `ManifestDigest`, build statistics, and section offsets.
- **Anchor table:** canonical relabeling-invariant anchor skeletons
  (literals, slot specs, observed `(SrcSlot, DstSlot)` routes).
- **Sorted prompt-hash table:** fixed 22-byte entries
  `(AnchorId, BoundaryLit, Digest128)` searched on disk in $O(\log N)$ so
  retained training prompts return `gesUnchanged`. When the table has
  pruned entries, a miss on a matching anchor returns `gesLimit` with
  no proposal. Absence alone cannot establish novelty in a partial table.
- **Sorted rule bucket directory & bucket payload:** fixed 28-byte entries
  `(KeyHash, AnchorId, SrcSlot, DataOffset, DataBytes)` searched on disk
  in $O(\log B)$ via a 4 KiB LRU page cache and decoded bucket cache.

`TGraphEditStore` opens `edits.index` strictly read-only
(`fmOpenRead or fmShareDenyWrite`), rejects mismatched `(ModelId,
Revision)` readers with `gesIncompatible`, and verifies condition and
target span ownership through `TMuseReader.FindSpan` / `ReadIsland` on
the pinned revision. `FullValidation` verifies the trailing SHA-256
digest across the entire file. Opening the file alone skips that full
check. The caller must also compare the recorded manifest digest with the
pinned manifest. A matching revision label alone does not bind the two.

Decoding runs in two deterministic passes over the matched anchor:

- **Pass A (exact slot rules):** fills each output slot using the unique
  highest-support conflict-free exact rule (`DstSlot >= 0`) not excluded
  by `TGraphEditMask`; disagreeing ties abstain with `gesAmbiguous`.
- **Pass B (row-dependent slot-set rules):** fills any remaining unfilled
  output slot using an unused source slot's slot-set rule (`DstSlot = -1`)
  only when that unfilled slot is the unique remaining open destination
  reachable by `ObservedRoutes`. This handles row-dependent field
  transposition (`irregular-inflection-order`) while guaranteeing
  abstention when an anchoring factor is masked.

## Forced-first-field candidate retrieval

`TGraphEditStore.RetrieveCandidatesAfterPrefix` directly addresses the
missing-candidate failure traced on `F0 10 20 7E` after forcing `AA 40`.
Given the prompt and a forced output prefix, it verifies prefix agreement
against the proposed edit sites and returns the next missing field
candidate (`#$50`), remaining suffix (`#$50#$55`), full composed output
(`#$AA#$40#$50#$55`), conditioning span (`#$20`), support/conflict counts,
island owners, and disk read accounting (`ColdBytesRead`, `WarmBytesRead`,
`IndexPageReads`, `RuleReads`, `CacheHits`, `ActiveIslands`) — without
writing or manufacturing any permanent `#$40 -> #$50` island link.

## Verification receipts

Verified independently on **Win32 (i386)** and **Win64 (x86_64)** with
FPC 3.3.1 (`-Mdelphi -Sa -Cr -Co -Ci -gl -vewn`, zero warnings and zero
notes in `src/muse.edits.pas` and `tests/muse.edit.lpr`, plus
`tests/muse.boundary.lpr` passing with zero WFC or HTTP imports).

### Development, fresh withheld, and negative controls

| Check | Exact / outcome | False additions | Cold bytes read | Warm replay bytes | Active islands |
| --- | ---: | ---: | ---: | ---: | ---: |
| Development folds (`ReferenceFolds`, 8 splits) | 32/32 | 0 shuffled, 0 unchanged | 32,082 | 0 | 112 |
| Fresh withheld folds (`TransferFolds`, 5 tables) | 25/25 | 0 shuffled, 0 unchanged | 26,887 | 0 | 90 |
| Forced first field (`F0 10 20 7E` + `AA 40` → `50`) | Exact (`AA 40 50 55`) | 0 permanent `40 → 50` links | > 0 | 0 | ≥ 2 |
| Ambiguous 50/50 & opposing (2-vs-2 and 2-vs-1) | Clean factor `C+b` exact | 0 ambiguous, 0 opposing | — | — | — |
| Raw-record non-retention scan across all indexes | 0 complete records found | — | — | — | — |
| Factor-1 & factor-2 mask → abstain → restore | 13/13 folds verified | — | — | — | — |
| 1-to-1 byte relabeling & reversed/duplicated order | Identical counts & replies | — | — | — | — |
| `TLearningSource` stream vs `TMuseSpans` build | Byte-identical SHA-256 | — | — | — | — |
| Incremental `rev-1` / `rev-2` + 1-byte corruption | `rev-1` immutable; cross-rev `gesIncompatible`; tamper caught | — | — | — | — |

SHA-256 digests of every `edits.index` file are verified unchanged before
and after inference.

### Scaling on three structured tables

Tested on structured 20-column tables with 20 strictly withheld diagonal
combinations (`MaxAnchors = 16`, `MaxRules = 2048`,
`MaxKnownPrompts = 8192`), one Argo island per distinct span, and zero
raw records retained in `edits.index`:

| Training records | Argo islands | Admitted rules | Index bytes | Cold bytes | Warm bytes | Active islands | Held-out exact |
| ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| 480 | 90 | 90 | 30,783 | 31,256 | 0 | 80 | 20/20 |
| 980 | 140 | 140 | 58,208 | 47,640 | 0 | 80 | 20/20 |
| 1,980 | 240 | 240 | 113,058 | 72,216 | 0 | 80 | 20/20 |

Reads and active islands are totals over 20 queries. The earlier 4,096
prompt limit pruned entries from the largest table. Raising the fixture
budget preserves all hashes. The largest cold run now reads 902.7 index
bytes per active island. Each warm run reuses the same index cache. These
counts exclude Argo reads and cannot establish physical disk throughput.

## Reproduce

```powershell
./build.ps1 -Rebuild -Tests edit
./build.ps1 -Rebuild -Win64 -Tests edit
```

`tests/muse.edit.lpr` runs standalone with either an explicit scratch
directory argument or an auto-created temporary directory cleaned up on
exit.

## Boundaries and open limits

- **Opt-in scope.** Callers run the edit store directly. Ordinary
  `Generate`, context and HTTP replies do not consume edit proposals.
- **Skeleton scope.** Anchor extraction assumes each record family shares
  recurring structural literals or fixed-width packed frames. False
  additions on unframed prose and noisy sources remain unmeasured.
- **Strict conflict-free admission.** Requiring `Conflict = 0` eliminates
  false additions under shuffled and opposing controls. Noisy corpora
  with occasional label errors will abstain on conflicted values until a
  future calibrated threshold is justified against paired negative
  controls.
