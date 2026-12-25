<!--
Copyright (c) 2026 mr-highball
SPDX-License-Identifier: LicenseRef-Muse-NC-1.0
Muse - noncommercial research and use with attribution.
Commercial use requires written permission. See LICENSE and NOTICE.md.
-->
# M20 · Draft Integrated Experiment Report

**Draft through Round 007.** The final 5 MB evaluation and the release
checks below remain open.

This report consolidates verified **positive**, **negative**, and
**inconclusive** results across Muse's native learning (`muse.learn.v6.1` +
`muse.clouds.v2`), iterative collapse (`muse.generation`), bounded graph-edit
evidence (`muse.edits.v2`), Argo v2/v3 storage, loopback service (`M13–M19`),
and `pas2js` + Nyx browser harness (`docs/browser.md`). Each hypothesis is
reported separately with its controls, byte costs, and limitations so a second
reviewer can reproduce both the strongest verified gains and every negative or
unproven boundary.

## Summary of Findings and Verification Status

| Area / Hypothesis | Verdict | Result (90 MB sweep on Win64 only) |
| --- | --- | --- |
| P01: Next-byte parity ([doc][pred]) | **Negative** | 64/32: 47.82% vs 65.04% (-17.22 pp) |
| G01: Fixed-path WFC ([doc][prop]) | **Positive (scoped)** | 249/256 joint vs 128/256 ctrl |
| G02: Disk edit index ([doc][edits]) | **Positive (framed)** | 32/32 dev, 25/25 fresh, 0 FA |
| G02: Blind discovery ([doc][edits]) | **Positive / Tie** | 24/24 (12/12 novel, 0/256 WFC) |
| P02: Learned history ([doc][gen]) | **Positive / Gap** | bal54 12/12, skew93 11/12; EOF=0 |
| P02: Cursor run rule ([doc][gen]) | **Positive** | 5/5 leaks closed; 0 diffs on 90 MB val |
| 90 MB `enwik8` 5-mode lift | **Neutral** | All 5 tie 17/9/45 (0 reads `[95M,100M)`) |
| M13–M19 service & Nyx ([svc][svc], [ui][brw]) | **Local PASS** | 22/22 native, `pas2js` ok |

[pred]: prediction.md
[prop]: propagation.md
[edits]: edits.md
[gen]: generation.md
[svc]: service.md
[brw]: browser.md

> **Baseline notes:** P01 (`64/32` `1,186/2,480` vs order-16 suffix
> `1,613/2,480`, 95% CI `[-18.85, -15.58]` pp, missed `±2` pp parity; `881`
> present-but-unselected and `410` absent-from-reachable-group misses) and G01
> (`muse.propagation` `128/128` joint vs `60/128` & `68/128` neutral;
> `muse.learnedpaths` `249/256` joint/restored vs `128/256` controls, automatic
> layout discovery open) are detailed in [prediction.md](prediction.md) and
> [propagation.md](propagation.md).

### Verification Environment and Dependency Pins (Round 006)

- **Native toolchain:** FPC `3.3.1` (`3.3.1-20634-gd7f522a561`) on Windows
  `x86_64-win64` (`./build.ps1 -Rebuild -Win64 -CompileScaleProbes`: exit `0`,
  `536.2 s`, `22/22` default tests PASS, `8/8` tools, `0` Muse warnings, `4`
  pre-existing notes) and `i386-win32` (`./build.ps1 -Rebuild
  -CompileScaleProbes`: exit `0`, `590.8 s`, `22/22` PASS, `8/8` tools, `0`
  Muse warnings, `4` pre-existing notes).
- **Opt-in experiment suite:** `./build.ps1 -Rebuild -Tests
  transforms,composition,stopping,editdiscover,historystop` passed bit-identically
  on Win64 (`202.9 s`) and Win32 (`223.4 s`) with `0` new warnings or notes.
- **Browser toolchain:** `pas2js 3.3.1` (`./build-browser.ps1 -Clean`: exit
  `0`, `2.8 s`, `58,446` lines in `42` files, `0` warnings/hints in `browser/*`)
  + `node v25.3.0` (`node --check` exit `0`).
- **Pinned submodules (untouched):** `vendor/wfc`
  `f82b07dba385444e3be1ef062323795584bed3fa`, `vendor/athena`
  `b8cdb5b3c36d0b3670a4b722d98d905a2cb78de3`, and `vendor/nyx`
  `7b84cbf6fa1e9299a325fe5aae305ced842a800e`.

## 1. G02 · Bounded Graph-Edit Evidence and Blind Discovery

Earlier G02 diagnostics ([composition.md](composition.md)) showed that ordinary
`Generate` copied familiar training records on withheld two-factor combinations
(`0/16` binary, `16/16` missing 2nd field after forcing the 1st field). The
original prototype ([transformations.md](transformations.md)) recovered unseen
combinations via an in-memory $O(R^4)$ contrast learner capped at 32 raw
records. In Round 006, `tests/muse.transforms.lpr` remained bit-identically
preserved on both Win64 and Win32: **1,400 filtered rows (`161,866 B` CRLF,
excluding `LEARN`/`TIME`) matching exact SHA-256
`88C01542E168FD08D6DBDA12016F77CFA47C593C0EE6803E14448AE7997F44B7`**.

### 1.1 Hardened Disk-Backed Edit Store (`muse.edits.v2`, `tests/muse.edit.lpr`)

[`src/muse.edits.pas`](../src/muse.edits.pas) replaces the in-memory contrast
prototype with a public, WFC-independent, revision-local binary index
(`revisions/<rev>/edits.index`, `MUSEEDX1` Format 2, backward-readable from v1)
that retains zero raw training records and keeps inference strictly read-only:

- **Holdout & negative controls (manifest-bound):** `32/32` development folds
  (`0` shuffled false, `0` unchanged false, `22,520 B` cold, `0 B` warm, `112`
  active islands) and `25/25` fresh withheld folds (`0` shuffled/unchanged
  false, `20,678 B` cold, `0 B` warm, `90` active islands).
- **Forced first-field retrieval:** `F0 10 20 7E` + `AA 40` recovers `50`
  (`AA 40 50 55`) with `0` permanent `40 -> 50` links added to the model.
- **Provenance past 64 ordinals:** `TCollectionMap` + per-rule sorted `ColIds`
  eliminates 64-bit `SourceMask` wraparound, rejecting single-collection
  support under `MinDistinctCollections >= 2`, distinguishing ordinals `1` and
  `65` as `2` collections, and counting `80` distinct collections accurately.
- **Manifest binding, fail-closed pages & deterministic saturation:** Passing
  a mismatched Argo manifest digest returns `gesIncompatible`; flipping or
  truncating any unverified 4 KiB payload page returns `gesDamaged` through
  `ReadPageCached` even without prior `FullValidation`; saturated anchors
  (`2/4`) and rules (`8/32`) produce identical outputs under reversed record
  order; record (`65,536`), scratch, and prompt limits fail closed (`gesLimit`
  when `PrunedPrompts > 0`).

| Recs | Isl | Rules | Index B | Lit/Span(Uniq)/Hash B | FullVal B | Cold (Warm) B | Exact |
| ---: | ---: | ---: | ---: | --- | ---: | ---: | ---: |
| 480 | 90 | 90 | 31,695 | 9 / 675 (270) / 128 | 31,695 (0ms) | 31,535 (0) | 20/20 |
| 980 | 140 | 140 | 59,632 | 9 / 1,050 (420) / 240 | 59,632 (0ms) | 51,168 (0) | 20/20 |
| 1,980 | 240 | 240 | 115,506 | 9 / 1,800 (720) / 464 | 115,506 (0ms) | 86,016 (0) | 20/20 |

At `R = 1,980` (`PrunedPrompts = 0`, `80` active islands), learning takes
`47 ms` (Win64) / `63 ms` (Win32) and 20 cold withheld queries read `86,016 B`
of verified index pages (`1,075.2 B` per active island, excluding Argo I/O)
followed by `0 B` on warm replay.

### 1.2 Strictly Blind 4-Method Discovery (`tests/muse.editdiscover.lpr`)

To separate proposal discovery from fixture-supplied offsets and widths (which
`tests/muse.editcompare.lpr` held fixed, where `deterministic` and `wfc-joint`
tied `16/24` vs `independent` `4/24` with `0/256` vs `92/256` inconsistent
repeats), [`tests/muse.editdiscover.lpr`](../tests/muse.editdiscover.lpr)
freezes six brand-new framed tables (**24 distinct prompts**: unequal
replacement lengths `2..7 B`, adjacent changing fields, repeated outputs, 50/50
ambiguous mappings, already-correct native prompts, and 2-vs-1 opposing traps).
No solver receives expected answers, offsets, replacement widths, repeat labels
or answer-specific masks; all three overlays consume only blindly discovered
sites from `TGraphEditStore.DiscoverCandidates` and real Argo v3 links:

| Method | Exact | Novel | 2nd-Field | Harmful | Traps | Abstain (Tie) |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| Ordinary `Generate` | 6/24 | 0/12 | 0/12 | 0/6 | 0 | 0 (0) |
| Direct edit (`Propose`) | 24/24 | 12/12 | 12/12 | 0/6 | 0 | 6 (0) |
| Deterministic joint + Argo v3 | 24/24 | 12/12 | 12/12 | 0/6 | 0 | 6 (4) |
| Joint WFC + Argo v3 | 24/24 | 12/12 | 12/12 | 0/6 | 0 | 6 (4) |

- **Per-family outcomes (`native` vs all 3 edit overlays):** `unequal`,
  `adjacent`, `repeated`, `ambiguous` all `0/4 -> 4/4` (with `ambiguous`
  detected as exact ties by deterministic and WFC); `unchanged` `4/4` across
  all four (`gesUnchanged`); `harmful-change-trap` `2/4 -> 4/4` (`2/2` opposing
  abstained, `2/2` native frames untouched).
- **Blind causal ablation:** masking and restoring Factor 1's traced winning
  Argo link/rule flips to abstention and recovers **`12/12`** novel replies;
  Factor 2 mask/restore recovers **`12/12`**.
- **Repeated-site weighted consistency (`64` seeds × `4` repeated cases):**
  blindly discovered `SrcSlot` equality yields **`0/256`** inconsistent repeats
  in linked WFC versus **`48/256`** in independent site draws.
- **Read-only I/O & integrity:** `32,699 B` cold index reads (`0 B` warm
  replay) and `936,402 B` cold Argo reads across `41` reads and `119` active
  islands (`274.8 B` index and `7,868.9 B` Argo per active island); all six
  `edits.index` SHA-256 digests stay unchanged after inference.

### 1.3 Honest G02 Limitations

1. **Exact-answer tie with deterministic search:** Once `edits.index` proposes
   sites blindly, deterministic joint search and joint WFC tie identically at
   `24/24` (both verifying real Argo links and flagging all `4` ties). WFC's
   measured gain is enforcing equality across soft repeated-site draws
   (`0/256` vs `48/256`).
2. **Unmeasured on unframed / naturalistic corpora:** Anchor extraction relies
   on recurring literal delimiters or fixed-width packed frames, and `Propose`
   enforces `Conflict = 0`. Blind graph-edit discovery has **not** yet been
   benchmarked on naturalistic, unframed, or noisy prose corpora; false-addition
   rates there remain unmeasured. Ordinary `Generate` does not consume
   `edits.index`, and G02 remains `Draft`.

## 2. P02 · Learned `clsHistory` Stopping and Active-Run Evidence

Earlier P02 checks ([continuation.md](continuation.md)) showed that on paired
1-byte header reversals, cloud WFC and experimental pooling recovered `0/8`
pairs while local counts recovered `8/8`. Round 006 tested two distinct
mechanisms directly in the real runtime: (1) end-to-end learned `clsHistory`
stopping from actual `LearnModel` Argo v3 revisions and (2) cursor-anchored
repetition grounding in `HasActiveRunEvidence`.

### 2.1 Real Learned Framed `clsHistory` Stopping (`tests/muse.historystop.lpr`)

[`tests/muse.historystop.lpr`](../tests/muse.historystop.lpr) trains framed
Argo v3 models through `LearnModel` (`muse.learn.v6.1` + `muse.clouds.v2`),
reopens them cold, and evaluates held-out Turn-1 framings (`BR#XYZ` brief vs
`DT#XYZ` detail) under fixed read limits and `Seed = 42` across all five modes.
Balanced `bal54` (`brief=5, detail=4`) learns `242` islands, `73` clouds and
`631` `clsHistory` links; skewed `skew93` (`brief=9, detail=3`, 75/25 local
stop prior) learns `277` islands, `69` clouds and `657` `clsHistory` links:

| Regime | Modes | Whole | Brief | Detail | Early / Over | Matched B |
| --- | --- | ---: | ---: | ---: | ---: | ---: |
| `bal54` | `islands-only`, `cloud-hints` | 6/12 | 6/6 | 0/6 | 6 / 0 | 6/42 |
| `bal54` | `scoring`, `wfc`, `spatial` | **12/12** | 6/6 | **6/6** | 0 / 0 | **42/42** |
| `skew93` | `islands`, `hints`, `scoring` | 6/12 | 6/6 | 0/6 | 6 / 0 | 6/42 |
| `skew93` | `cloud-wfc`, `wfc-spatial` | **11/12** | 6/6 | **5/6** | 1 / 0 | **36/42** |

- **Causal attribution (`bal54` `BR` anti-overrun):** Both query-local
  `CloudMask(ConditionCloudId=1)` and structural `DisableCloudLink` (`38`
  links) flip brief turns to `6/6` overruns; restoring recovers `6/6` exact
  1-byte stops (`224,264 B` island, `54,516 B` cloud reads).
- **Causal attribution (`skew93` `DT` anti-early-stop, 75/25 prior):** Soft
  `cloud-scoring` fails to invert the 75/25 local stop prior (`0/6` detail),
  whereas `cloud-wfc` / `cloud-wfc-spatial` enforce learned hard `clsHistory`
  constraints to reach `5/6` detail (`260,811 B` island, `54,960 B` cloud
  reads). Both query-local `CloudMask(ConditionCloudId=16)` and structural
  `DisableCloudLink` (`18` links) flip detail turns `5/6 -> 0/6` (`6/6` early
  stops); restoring recovers `5/5`.
- **Honest diagnosis of the 1 remaining `skew93` miss (`Q5:`):** `LearnModel`
  also learned an unconditioned soft `ckSequence` cloud (`Q5:_`, `Hard = False`)
  whose initial state enters `LInitialSet` alongside the `Hard = True`
  `clsHistory` link (`5: -> e | DT`), allowing the 75% local stop prior to win
  in WFC.
- **Honest negative boundary (`EOF-BOUNDARY`):** On same-prefix EOF-stop
  discrimination (`S1>ok` vs `S1>ok+more!`, `64` islands, `12` clouds),
  `DiscoverHistoryLinks` (`src/muse.clouds.pas`) records only non-EOF next
  bytes (`LScan + 1 < Len`), producing **`ok_clsHistory_links = 0`** and
  emitting `ok (grComplete)` on both `BR#XYZ` and `DT#XYZ` across all 5 modes.
  History-conditioned EOF/stop outcomes remain an open P02/P03/G03 learner gap.

### 2.2 Cursor-Anchored `HasActiveRunEvidence` (`src/muse.generation.pas`)

Previously, unanchored `Pos` checks in `HasActiveRunEvidence` allowed unrelated
active spans, links or sequence clouds in earlier prefixes or prior frames to
extend ungrounded repetition loops (`ref:|loop:===` and `[ref:]+loop:===`
leaked `1 -> 5 B` `"====="`; `doc:|S` and `[doc:]+S` leaked `3 -> 7 B`
`"abcabca"`). Tightening `HasActiveRunEvidence` via `HasTailBytes(AFullText,
...)` (zero hardcoded bytes, zero extra I/O) closes **5/5** unrelated-active-run
controls (`UNRELATED-1B` `4/4` `len=1`, `UNRELATED-3B` `3/3` `len=3`,
`grRepeated`) while preserving every genuine corpus-grounded repeat (`XML 6
spaces`, `'H:===== Title.'`, binary `#$AA`, musical motif, Argo v3 `'R1>=== ->
===ok'` `grComplete`, and 90 MB `enwik8` Prompt #3) with **zero regression** on
the 90 MB validation slice.

## 3. 90 MB `enwik8` Scale, Desktop Reference Sweeps and Reserved Holdout Policy

### 3.1 Strict Reserved Holdout Integrity (`[95,000,000, 100,000,000)`)

The final 5 MB `[95,000,000, 100,000,000)` of `enwik8` is sealed for a single
final M20 evaluation. Round 005 recorded one earlier full-file integrity
hash. Those bytes were excluded from training, prompting, tuning and
evaluation. Neon used the prepared validation slice for its R05 and R06
comparisons. For R07 we reviewed the evaluator inputs and used only the same
prepared slice and the published model. The TSVs establish result parity.
The access statement comes from the evaluator and its invocation.

The validation input was
the pre-sliced `enwik8_val_5m.bin` (`5,000,000 B`, SHA-256
`16b8b889f05ebeb5684d497d49383e8e55eb3634cee2f9a023dcab68cbf64f17`) against the
published `argo-v61-90m` Argo v3 revision (`v6-90000000`: `36,059` islands,
`65,536` links, `536` clouds, `28,104` cloud links; learned in `379.547 s`
wall, `177.57 MiB` peak RSS, `31.50 MiB` scratch, `Omitted = 0`, manifest
`f4f22461...`).

### 3.2 Five-Mode 16-Byte Validation Sweep (`results-006/enwik8-val-r06.log`)

Measured on Win64 (`-O2`, `144.6 s` total script wall time, `32` validation
prompts, `Cap = 64` islands, `32` clouds when enabled):

| Mode | 1st / >=2B / Mat | Ret | Prem | SLim | Mean Unc | Cold Total B | Warm Total B |
| --- | --- | ---: | ---: | ---: | ---: | ---: | ---: |
| `islands-only` | 17 / 9 / 45 | 89 | 14 | 4 | 0.490601 | 13,959,606 | 12,017,184 |
| `cloud-hints` | 17 / 9 / 45 | 88 | 14 | 4 | 0.492254 | 17,843,853 | 12,707,585 |
| `cloud-scoring` | 17 / 9 / 45 | 90 | 14 | 5 | 0.470049 | 17,789,264 | 12,493,838 |
| `cloud-wfc` | 17 / 9 / 45 | 90 | 14 | 5 | 0.470049 | 17,789,264 | 12,493,838 |
| `cloud-wfc-spatial` | 17 / 9 / 45 | 90 | 14 | 5 | 0.469489 | 17,809,240 | 12,491,738 |

- **Cloud cache & I/O breakdown:** `islands-only` performs `0 B` cloud I/O
  (`0` hits); every cloud-enabled mode reads `2,890,052 B` of cold cloud pages
  (`1,024` cloud reads, `376` decoded clouds) and **`0 B` of warm cloud I/O**
  (`9,156` warm cloud hits).
- **Zero regression vs Round 005:** `0` row diffs across all `190` validation
  rows (`5` modes × `32` prompts + `6` free prompts) and `0` row diffs across
  all `160` desktop 64-byte reference rows. Prompt #3 (`off=90483869`) remained
  intact: `"      "` (`len=6`, `matched=3`, `grComplete`) in `islands-only` and
  `cloud-hints`, and `"       "` (`len=7`, `matched=3`, `grComplete`) in
  `cloud-scoring`, `cloud-wfc`, and `cloud-wfc-spatial`.
- **Desktop 64-byte reference sweep (`32` prompts, `results-006`):**

| Budget | 1st / >=2B / Mat | Emitted | Cloud Reads | Total Read B | p50 / p95 ms |
| --- | --- | ---: | ---: | ---: | ---: |
| `16/1` | 16 / 3 / 19 | 54 | 32 | 33,379,585 | 109 / 266 |
| `64/0` | 11 / 2 / 13 | 55 | 0 | 34,344,088 | 172 / 453 |
| `64/32` | 16 / 4 / 21 | 63 | 1,024 | 117,557,106 | 203 / 500 |
| `256/0` | 16 / 7 / 36 | 76 | 0 | 98,800,161 | 422 / 1,469 |
| `256/32` | 16 / 6 / 35 | 73 | 1,024 | 153,170,038 | 484 / 1,594 |

- **Honest neutral/inconclusive conclusion:** Bounded training footprint
  (`177.57 MiB` RSS), `0 B` warm cloud I/O (`9,156` cache hits), and zero
  regression from cursor-anchored repetition controls are verified. However, on
  the 16-byte validation prompts all 5 modes tie identically (`17/9/45`,
  `14` premature stops, `lookupLimited = 32/32`, `cloudLimited = 32/32` when
  enabled), and on the 64-byte desktop sweep clouds lift `64/0 -> 64/32`
  (`13 -> 21` matched bytes at `3.42×` read bytes) while `256/0` (`36` matched
  bytes) slightly edges `256/32` (`35`). Natural-text cloud/WFC lift at 90 MB
  therefore remains **neutral / inconclusive**.

## 4. M13–M19 · Native Service and Nyx Browser Harness

Engineering integration across M13–M19 passed all `22/22` default native tests
on both Win64 and Win32 alongside a clean isolated `pas2js 3.3.1` browser build:

- **Native service & M13 accounts (`tests/muse.accounts.lpr`, 14 sub-gates
  PASS):** Verifies `MUSESVC1` Format 3 (backward-readable from Formats 1 & 2,
  128 MiB envelope, `muse.lifecycle.lock` writer lease), pure-Pascal Argon2id
  (`m=19456, t=2, p=1`), opaque `403` owner-before-resolution authorization
  (admins have zero access to private chats), `X-Muse-Protocol: 1`, `request_id`
  idempotency/conflict checks, corrupt-pack `500` (`ssDamaged`) + repair retry,
  `grComplete` with `SearchLimited=True` (`gbRounds`), completed empty (`0 B`)
  vs hard exhaustion (`422`, `max_active_states=1`) vs mid-turn unavailable
  partial, lossless Context v3 (`513 B`)/v4 (`565 B`)/v5 checkpoints, and
  audited orphan-pin recovery.
- **Full M15–M19 loopback HTTP + separate-process `--web-root` harness
  (`tests/muse.harness.lpr`, PASS Win64 & Win32):**
  - Static `WebRoot` hosting (`muse.serviced --web-root`) enforces strict CSP
    (`default-src 'self'; script-src 'self'; style-src 'self'; connect-src
    'self'; object-src 'none'; base-uri 'none'`), `nosniff`, `no-store`,
    `no-referrer`, `DENY`, and `404` on traversal/dotfiles/symlinks.
  - M15 list/search (`?q=`, `?include_archived=1`) verified at
    **`argo-opens = 0`** (`TCountingReaderProvider`); parent soft-delete hides
    uninherited turns while preserving surviving child branch lineage and pins.
  - M16 start-fresh vs contextual fork (`rev1 -> rev2` and cross-model Argo v3)
    verifies target-revision node bindings, idempotent replay, fail-closed
    abort, and malformed `byte_length` `400`.
  - M17 admin-only chunked binary upload reproduces all **267 bytes of
    `tests/fixtures/bytes.bin`** across unequal chunks `[17, 113, 137]` with
    exact SHA-256 parity against one-shot hashing, plus `0`-byte uploads,
    malformed chunk `400`, diff classifications, `reserved_for_eval` exclusion,
    and immutable frozen selections.
  - M18 durable background learning jobs (`jobs = 4`: incremental,
    rebuild+clouds, idempotent replay, cooperative cancel) report separate
    `learn_ms`, `persist_ms`, `validate_ms`, `peak_memory_bytes` and
    `TRevisionBuildStats` without altering the active default (`rev2`).
  - M19 guarded CAS publish returns `409 Conflict` with `current_default` and
    `audit` on stale default; `CollectModelArtifacts` prunes unreferenced
    candidates (**`removed = 169`**) while protecting the default, live and
    archived chats, surviving child ancestor `rev1`, `TRevisionManager`
    retentions, active jobs and active Argo pins, persisting across OS daemon
    restart (`audit = 4`).
- **Isolated Nyx browser harness (`./build-browser.ps1 -Clean`,
  [browser.md](browser.md)):**
  - `pas2js 3.3.1` compiles `browser/muse.harness.lpr` cleanly (`58,446` lines
    in `42` files, `0.9 s`, **0 errors, 0 warnings, 0 hints** in `browser/*`)
    into `build/browser/` (`index.html` `688 B`, `style.css` `17,103 B`,
    `muse.harness.js` `557,441 B`).
  - `node --check` (`v25.3.0`) exit `0`; compiled Pascal state tests
    (`pas2js -Tnodejs`) and compiled-bundle mock-DOM E2E smoke test PASS (`0`
    `innerHTML` writes, `X-Muse-Protocol: 1`, `alice` has `0` Admin DOM nodes,
    `<script>alert(1)</script>` inert plain text, `damaged` `500` appends `0`
    bubbles and retries exact `request_id`, Sign-Out wipes transcript/admin and
    UI-local state, `admin` mounts Admin workspace).
  - `vendor/nyx` remains untouched at `7b84cbf6fa1e9299a325fe5aae305ced842a800e`
    via a temporary build-time 2-line `GetSize`/`SetSize` `protected` staging
    copy deleted in `finally`.

### Round 007 independent review

- Both Windows targets passed 22 default tests and built all eight tools.
  The five opt-in suites passed on each target. All 2,541 existing experiment
  records matched R06 on both builds after excluding timing and the new
  control line. The original 1,400 transformation rows still hash to
  `88C01542E168FD08D6DBDA12016F77CFA47C593C0EE6803E14448AE7997F44B7`.
  On the 90 MB revision the independent Win64 rerun matched all 190
  validation rows and 160 reference rows in every non-timing field.
- **History** now lets a conditioned next-byte link match a longer proposal.
  A broader version changed four native outputs on adjacent-neighbor cases.
  Restricting the match to conditioned history restored all four. The
  `skew93` score stays 11/12. Seeing the cue alone does not ensure WFC
  chooses the right termination. The learner still emits no EOF link.
- **Learning and storage** now reject incomplete explicit edit provenance
  and consider all bounded anchor families before selection. Rule aggregation
  can still discard evidence under pressure. Deleted conversations cannot
  be replayed by request ID. Service ownership protects restart reconciliation.
  The restart logic records a terminal state and cannot resume a worker.
- **Live browser checks** used Chromium headless at 1280×800 and 420×844,
  private synthetic users, the native daemon and a test-only Pascal DOM driver.
  We verified a 53-turn history, model switching with and without context,
  byte inspection, partial and empty outputs, hard exhaustion, and sign-out.
  A separate test held Alice’s successful reply until Bob had signed in.
  Bob’s chat and history stayed empty when the response arrived.
  Dropping a successful response after the commit left the prompt intact.
  Retry sent identical request JSON and rendered one idempotent turn.
  A 267-byte upload went through diff, freeze and learning. A cancellation
  finished as cancelled. A disposable fixture published rev2, rolled back to
  rev1 and collected unreferenced objects. The driver accepted only the
  expected fixture confirmations. No production model was published.

### Round 008 stop-provider experiment

The [Bia comparison](stopping.md#evidence-and-limits) separates a learned
terminal probability, adaptive graph energy and unfinished cloud sequences.
On 32 validation windows, islands-only Bia matched 50 prefix bytes against
45 for the baseline. Adaptive Bia with cloud WFC matched 43 and its equal
blend with learned stopping matched 48. The paired histories requiring
different endings still score 1/2 in supported mode. P02 remains open.

### Round 009 provider trust

The [feedback experiment](trust.md#results-and-limits) trained independent
weights for multiple configurations of the same provider. In a controlled
history test, learned stopping plus Bia improved from 3/8 to 8/8 correct
endings after calibration. Reversing the labels reversed all eight choices.
On the prose validation set, two Bia configurations together with learned
stopping matched 49 prefix bytes with cloud WFC, both before and after
calibration. There was no measured output gain from trust on that set.

### Round 011 six-provider review

The [matched comparisons and replay instructions](stop-review.md) cover
both framed records and two sets of prose prompts. Fixing obligation
counts restored Cloud WFC completions on the 90 MB model. Training improved
the seven-instance soft blend on structured notes, with more variable
results on prose. [The default profile](stopping.md#default-policy-and-provider-registry)
now uses the adaptive soft ensemble for further evaluation.

## 5. Reproduction Commands

```powershell
# 1. Clean native builds with 35 default tests and nine tools
./build.ps1 -Rebuild -Win64 -CompileScaleProbes
./build.ps1 -Rebuild -CompileScaleProbes

# 2. Opt-in experiment suites (transforms SHA-256, composition, stopping,
#    blind edit discovery, and learned clsHistory stopping)
./build.ps1 -Rebuild -Win64 -Tests transforms,composition,stopping,editdiscover,historystop
./build.ps1 -Rebuild -Tests transforms,composition,stopping,editdiscover,historystop
./build.ps1 -Tests grounding,biapower,stopproviders,stopcontext -CompareStopping

# 3. Isolated Nyx browser harness build + same-origin loopback hosting
./build-browser.ps1 -Clean -TestState
./build/native/3.3.1/x86_64-win64/bin/muse.serviced.exe `
  --root E:\muse-service-data --port 45101 --web-root build/browser
```

For 90 MB `enwik8` validation, run only against the pre-sliced 5,000,000-byte
validation file (`enwik8_val_5m.bin`, SHA-256 `16b8b889...`) and the published
`argo-v61-90m` revision; keep the sealed final 5 MB `[95,000,000, 100,000,000)`
unopened until final M20 sign-off.

## 6. Honest Open Gates Before `Ready` / Release

M20 (along with M13–M19 and G02) remains **Draft** until the following open
gates are resolved and verified:

1. **Interactive sign-off** still needs the remaining manual browser
   checks in [browser.md](browser.md). A simulated lost reply does not
   cover an actual daemon disconnect. Damaged packs and orphan-pin recovery
   have separate native HTTP tests.
2. **Nyx compatibility** requires upstream visibility and CSP changes
   before the temporary build overlay can be removed. Verify the new pin
   with the same Chromium console and two viewport checks.
3. **64-bit POSIX builds and tests:** All Round 006 runs were Windows
   `x86_64-win64` and `i386-win32`; Linux/POSIX native builds, file-lease
   locking, `/dev/urandom` CSPRNG paths, and test suites remain unverified.
4. **Physical two-host mTLS peer transport:** `tests/muse.remote.lpr` verifies
   loopback `127.0.0.1` peer transfer only; physical two-host mTLS transport
   and network-isolated cold/warm read latency remain open.
5. **Deep multi-level index scale, sustained storage growth & crash recovery:**
   `MUSESVC1` Format 3 reads and rewrites the whole state file per transaction
   (128 MiB / 1,048,576-entry cap) with full checkpoints per turn; abrupt
   interruption during replacement, multi-process writer races, deep Argo index
   growth, idle-disk worker sweeps, mid-recount cancellation, and per-source
   retention remain open.
6. **Independent password-provider and security review:** Pure-Pascal Argon2id
   (`src/muse.service.crypto.pas`) passes its vectors and round-trips, but
   independent cryptographic/maintenance review and deployment hardening remain
   open.
7. **Naturalistic blind edit discovery, EOF-stop conditioning & G03 studies:**
   Blind edit discovery on unframed/noisy prose, history-conditioned EOF/stop
   outcomes in `DiscoverHistoryLinks`, and G03 adaptive-propagation comparisons
   remain open.
8. **Final one-shot evaluation on the sealed `[95,000,000, 100,000,000)`
   `enwik8` holdout:** Reserved strictly for final M20 sign-off after all
   algorithms and evaluation settings are frozen.
