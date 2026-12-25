# Iterative generation

Use a [revision-pinned reader](../src/muse.model.pas) with
[muse.generation](../src/muse.generation.pas). Prompts, frames and replies
use length-delimited `RawByteString`. Preserve zero bytes and avoid implicit
transcoding. A nil reader or invalid options are argument errors.

```pascal
LOptions := DefaultGenerationOptions;
LOptions.Seed := 42;
LReply := Generate(LReader, LPrompt, LPriorFrames, LOptions);
```

The [default ensemble](stopping.md#default-policy-and-provider-registry)
adjusts stop and continuation probabilities before WFC selects a path.
`Generate`, `ContinueGraph` and context/session entry points all use
`DefaultGenerationPolicy(LReader, LOptions)`. For a custom policy or a trace,
pass the policy directly to `GenerateWithStopping` or `ContinueGraphWithStopping`.
An explicit policy replaces the default. `BaselineGenerationOptions` reproduces
the original provider-free, islands-only comparison for native experiments.

## Free generation

Each round extends live prefixes by one learned span. The next lookup uses
the original prompt and the **whole** proposed prefix. It can therefore
match a cue across segment boundaries. The request reuses verified raw
islands and span lookups. It evaluates link conditions again for each path.
A choice needs an unconditional local transition and an available target.
A hard domain or missing target can rule out a whole tier. Only then does
generation try the next distribution from `PredictWithBackoff`. It commits
before checking the byte budget. An empty reply consumes an explicit end
alternative only at the root. Every other ending uses the final nonempty
segment's stop count. A later dead end eliminates that path.

Each value branches into allowed stop and continuation states. Path scores
add the logs of the same segment probabilities used by
[complete-candidate ranking](learning.md). A prefix whose probability is
already below a complete path cannot overtake it unless it is continuing an
active multi-step sequence cloud or hard cloud chain in WFC collapse (bounded
within 4.0 nats of the current best complete log score so premature 1-byte
stops do not discard coherent sequence completions before WFC evaluates them).
Ungrounded multi-step repetition loops (cycles of 1–24 bytes repeating without
matching cue coverage, conditional support, an active sequence cloud spanning
the repeat, or cursor-anchored active run evidence — an observed span,
supported `Cue + Value` transition, or active `ckSequence`/`ckHybrid` cloud
matching the actual tail of the current prompt-plus-output stream covering the
repeated run, with zero hardcoded byte exceptions) are damped and terminated
with `grRepeated` before emitting duplicate cycle copies. Anchoring run
evidence to the current cursor tail prevents unrelated active spans, links or
sequence clouds in earlier prompt prefixes or prior history frames from
extending an ungrounded loop (before tightening, unrelated `ref:|loop:===`,
`[ref:] + loop:===`, `doc:|S` and `[doc:] + S` controls leaked +4 bytes from
1 to 5 and 3 to 7 bytes; after cursor-anchoring, all five unrelated controls
damp identically to their 1-byte and 3-byte baselines while genuine
corpus-grounded repetitions — whitespace indentation, non-space rules, binary
padding, nested markup, repeated motifs and enwik8 Prompt #3 — complete
intact). Search is breadth first. `MaxBytes` caps the output, `MaxRounds` caps path depth and
`MaxBacktracks` limits extra prefix expansions at each depth in aggregate. The
solver uses the same backtrack bound per solve. One round can complete a
one-node path. The native draft retains at most 512 proposal states across the
whole solve.

The [internal WFC adapter](../src/internal/muse.internal.collapse.pas)
compiles a non-wrapping lattice of size (steps + 1) × 2 × 2 directly for
the pinned WFC numeric solver. This private dependency is sensitive to
the WFC pin. Recheck all direction pairs, reciprocal arcs, flattening
and replay on upgrades. No WFC types pass through the library API.

- X advances proposal depth along the learned predecessor chains.
- Y binds a proposal to its owner. A repeated whole value used as the
  next cue must keep its island. A cue crossing a boundary can switch.
- Z propagates the decision to continue or finish. The last plane forces
  padding backwards. A live proposal cannot precede padding.
- The fourth lane encodes bounded active cloud transitions `(PrevState, NextState)`
  over at most `32` active states (`0` = exclusively uncovered, `1..MaxActiveStates-1`
  = bounded `(CloudId, StepPos)` pairs, where `StepPos = 0` is a completed or
  contextual cloud and `StepPos > 0` tracks byte progress inside an active
  `ckSequence` cloud). Each transition binds through the step's owner and
  boundary cells, keeps proposal-specific transition weights distinct even when
  proposals share the same `(PrevState, NextState)` pair, and enforces temporal
  continuity (`NextState[t] = PrevState[t+1]`) along `CTime` so multi-step
  sequence clouds require adjacent byte positions and compatible member owners.
  Hard cloud links exclude the uncovered fallback and are rejected cleanly if
  their cloud states cannot fit within `MaxActiveStates` (never aliasing onto
  slot `0`), setting `CloudLimited` and `Diagnostics.SearchLimited` (`gbExtent`)
  and preserving the best previously feasible bytes with consistent bindings.
  Soft cloud links and incomplete sequence clouds preserve deliberate `(0 -> 0)`
  and mid-sequence soft exits even when active cloud state slots are exhausted,
  clearing unrepresented target cloud metadata so reported bindings always match
  the resolved WFC state. `CloudLookup.UseScoring` is independent of
  `CloudLookup.Enabled` and `CloudLookup.UseInCollapse`, separating lookup
  hints, candidate scoring, WFC cloud collapse and spatial bias cleanly. When
  `CloudLookup.Enabled` is false (the default for island-only baselines), all
  states default to `(0 -> 0)` with zero cloud overhead.

These are constraint dimensions. The separate [learned XYZ positions](learning.md)
provide the prompt-conditioned distance bias during proposal scoring (margin-bounded
so strict learned majorities cannot be inverted, with optional cloud proximity bias
only when `CloudLookup.UseSpatialBias = True`).

A second solve can restrict the ending to the optimal complete leaf.
Equal optima within `1e-12 × max(1, |best log score|)` have equal seeded
shares across depths. If that tightened solve cannot resolve, generation
retains the feasible first-pass completion instead of degrading it to a
contradiction. Oversized independent equal-length terminals use the
same objective, sampling only among maximum-probability ties.

Complete paths take precedence. If none finishes, retain the most output
bytes and break progress ties by log score per byte. Preserve an open child
and its known domain when possible. A search bound can hide a better path.
Completion describes the selected assignment, without proving global
optimality over the full model.

## Feedback and continuation

`RefineGraph` revisits a supplied layout synchronously. Roots use a fixed cue
or the prompt. Parents must precede children. A child uses its parent's
previous value, using the new value for an initially open parent. Interior
nodes score continuation mass and leaves score stop mass. Other nodes
can supply evidence in either direction on the
next pass. Keep original domains until a parent changes the cue. Use direct
seeded selection among tied independent choices and retain stable assignments
only when they still match the winning extent, binding and condition.
A failed pass cannot overwrite the best valid graph. Repeated states terminate
iteration. `ContinueGraph` uses a preceding answer once and rechecks any
unambiguous open choices against the pinned reader, bridge mask and active cloud
mask. When `CloudLookup.Enabled` is true, both `Generate` and `RefineGraph` feed
partial outputs back into segment-invariant cloud matching (`'cr' + 'an' + 'e'`
matches identically to `'crane'`), prioritize cloud-hinted target islands inside
the lookup budget, and record `CloudId`, `PriorCloudId`, `CloudDependencies`,
`ActiveClouds`, `CloudReads` and `CloudLimited` on the returned graph. See
[sessions](context.md) for branch ownership and cross-revision behavior.

## Reading the result

`HasCandidate` distinguishes a usable empty completion from no answer.
`Reason` describes completion, budget, contradiction, repetition, missing
evidence or a reader problem. `Unresolved` counts open nodes in the returned
graph. `Uncertainty` is the largest local probability deficit, or one when no
candidate exists. It is uncalibrated. `Diagnostics` keeps the budget type,
lookup truncation, unavailable reads and detailed read status independent
of completion. `SearchLimited` flags proposal capacity, exhausted backtracks, or a
higher-scoring prefix or alternative blocked by `MaxRounds` or `MaxBytes`
even if another path finished. In both `Generate` and `RefineGraph`, when
`MaxBytes` excludes a stronger legal choice while a shorter alternative
completes (including a root empty completion at `MaxBytes = 0`), the reply
remains `grComplete` with `Diagnostics.Budget = gbBytes` and
`Diagnostics.SearchLimited = True`; if only weaker over-budget alternatives
were skipped, `Diagnostics.Budget` stays `gbNone` and `SearchLimited` stays
`False`. A limited lookup can still yield a complete reply.
`Reads` counts island activations across passes. Use Argo counters for I/O.

Run `./build.ps1 -Tests ranking,collapse,sessions,pipeline`. The controlled
crossing changes the vehicle, then the gate, while weather remains stable
(`TCR → BCR → BOR`). Separate checks cover free generation, a masked dead
end, a byte-bound detour, byte-limit diagnostic parity across free and
refined paths, non-BFS lattice ordering, infeasible-owner fallback,
exact-distance non-overlap, paired grounded-vs-ungrounded repetition controls,
framed learning, binary prefixes, open choices and a feedback cycle.
The 24-source learner check counts 14 `clsHistory` links. The five-mode
stopping comparison uses a separate hand-built sequence model. It gets
6/6 complete answers with WFC and 0/6 with scoring alone. This isolates
the sequence constraint. The separate `historystop` suite below covers
end-to-end learned history.

The opt-in `historystop` suite (`tests/muse.historystop.lpr`) measures
end-to-end learned history stopping by training actual framed Argo v3 models
through `LearnModel` (`muse.learn.v6.1` + `muse.clouds.v2`), reopening them
cold from disk and evaluating held-out Turn-1 framings across all five modes
under fixed read limits, proposals and seeds:

- **Balanced regime (5 brief vs 4 detail, 12 held-out turns):** `islands-only`
  and `cloud-hints` complete 6/12 (6/6 brief, 0/6 detail, 6 early stops),
  while `cloud-scoring`, `cloud-wfc` and `cloud-wfc-spatial` all reach 12/12
  (42/42 matched bytes). Masking or disabling only the learned `BR`
  `clsHistory` links causes brief turns to overrun (6/6 overruns) under the
  unconditioned `ckSequence` cloud, and restoring recovers 6/6 exact stops.
- **Skewed regime (9 brief vs 3 detail, 12 held-out turns):** `islands-only`,
  `cloud-hints` and `cloud-scoring` all stay at 6/12 (6 early stops on detail
  turns because soft scoring cannot invert the 75/25 local stop prior), while
  `cloud-wfc` and `cloud-wfc-spatial` reach 11/12 (6/6 brief, 5/6 detail, 1
  early stop, 0 overruns, 36/42 matched bytes). Both query-local `CloudMask`
  and structural `DisableCloudLink` on only the learned `DT` `clsHistory`
  links flip detail turns back to 6/6 early stops (0/6 detail), and restoring
  recovers 5/6 detail replies. On the single remaining detail miss (`Q5:`),
  `LearnModel` also learned an unconditioned soft `ckSequence` cloud (`Q5:_`)
  whose initial state enters `LInitialSet` alongside the hard `clsHistory`
  constraint, letting the 75% local stop prior win in WFC.
- **Multi-byte proposals** can begin with the byte predicted by a framed
  history cue. A conditioned `clsHistory` link with a one-byte `TargetSpan`
  can therefore match a longer island proposal by its first byte. Exact spans
  still require the learned target island. Prompt cues and unconditional
  transitions keep their original matching rules. Synthetic controls cover
  those cases and a nonmatching prefix. This makes the hard
  `Q5:` history signal visible on both `e` and `ember_`, but does not resolve
  the WFC initial-state competition described above.
- **Same-prefix EOF-stop boundary (`S1>ok` vs `S1>ok+more!`):** Because
  `DiscoverHistoryLinks` currently records only non-EOF next bytes
  (`LScan + 1 < Len`), `LearnModel` learns zero `clsHistory` links at the `'ok'`
  EOF boundary and all five modes emit `'ok'` on both brief and detail turns.
  That identifies history-conditioned EOF/stop outcomes as the next P02
  learner gap for P03 and G03.

The default `editcompare` suite uses Argo v3 links with fixture-supplied
edit positions, widths, factor identities, anchors and evidence counts.
The test holds these inputs fixed across decoders. Joint propagation
and deterministic search each solve 16 of 24 complete answers. A cell
counts as fixed under deterministic search only if excluding its first
solution value leaves no solution. The separate weighted keep/change
test measures repeated-site consistency, with zero inconsistent draws
in 256 linked trials and 92 when independent. Neither comparison measures
end-to-end proposal discovery by the [edit store](edits.md).
