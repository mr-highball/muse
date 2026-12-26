<!--
Copyright (c) 2026 mr-highball
SPDX-License-Identifier: LicenseRef-Muse-NC-1.0
Muse - noncommercial research and use with attribution.
Commercial use requires written permission. See LICENSE and NOTICE.md.
-->


# Katoptron and Lynceus

Katoptron takes a completed [linked Themis](prompt-links.md) draft and asks
whether later evidence supports a different earlier choice. A reflection
cell is a span of the selected byte path. A local trough in learned support
or a loss of cue depth starts a new span. The span records links to both
neighbors. This is a request-local graph, rebuilt after each accepted pass.
Only the winning byte graph, its open end and revision metadata enter the
usual session flow. Past turns, training counts and trust stay unchanged.

## Adaptive search

The Nyx chat uses adaptive search by default. The service runs a read-only
survey on the pinned reader. Prompt length and recent history set its
logarithmic scale. Active islands, clouds and edges supply reach and a Bia
energy reading. This initial reading casts no stop vote. The service uses
reach and energy to set a saturating round allowance. Model span and rounds
set output bytes. Active frontier size and cloud hypotheses size the
lookup, depth, concurrency and backtracking allowances. The turn stores
the resolved numbers. The survey has its own cost, currently outside the
generation read counters. A thin survey can underestimate later potential.

The [native calculation](../src/muse.adaptive.pas) is a scheduling heuristic.
It runs once per turn. Reflection recalculates its own work on every pass.
A caller can set a stricter ceiling, including zero output bytes. The
512-state path solver, active cloud state capacity and per-pass safety
bounds still apply. Above 256 bytes the solver reserves one state per
remaining layer, limiting late alternatives. A larger allowance can
change the opening choice. A learned stop may still end the reply early.

On a small controlled model, eight familiar bytes earned 198 rounds
and eight unseen bytes earned 17. A one-byte cue earned 55, increasing
when matching history was supplied. These are work limits, not output
lengths. The comparison below holds work limits fixed to isolate reflection.

## How a pass works

1. **Allocate work.** The meter below limits how many cells Lynceus can
   nominate. Each inspection costs a unit even if the cell stays put.
   Looking at layout metadata to schedule this work is separate from
   looking up and testing alternatives.
2. **Select.** The default `linked` inspector combines the uncertainty of
   each cell and its successor as `1 - (1 - u) * (1 - next)`. High uncertainty
   on the right can point back to a cause on the left. Ties favor the
   stronger right signal. A repeated island or cloud links a cell to the
   input root or a previous distinct cell. Each byte retains at most 32 IDs
   of each kind. A fresh cloud match over history, prompt and draft can
   find links missed by a depleted forward search. Its grant scales with
   the square root of input plus output length times funded inspections,
   subject to request limits. Prompt links, remote uncertainty and recent
   edits can increase inspection priority. Other cells remain eligible. The `sampled` control uses seeded sampling without
   replacement and an independent random stream per pass.
3. **Propose.** Each nominated site can retain its current value, use a
   competing first byte or bridge both flanks with a learned span. Up to
   four bridges of 1–12 bytes come from the regions already activated for
   the prompt and up to eight temporary disjoint regions from seam and
   draft cues. These extra regions only supply bridge proposals. Removing
   them restores the original active set before normal path scoring. A
   boundary needs two matching bytes when available. The query counts
   overlapping evidence once per corpus position.
   The complete domain has at most six values including the incumbent.
4. **Check the right side.** Exclude all new bytes. Measure the conditional
   log likelihood of the *same* following bytes under both versions, using
   up to 24 observations including a shared suffix inside the cell. A
   proposal needs a strict improvement there. Check support along the full
   reconstructed path, including all unchanged bytes. Pure length gain
   cannot pass the first check.
5. **Collapse.** Individual path scores supply relative WFC weights.
   Compatibility between adjacent nominated sites is computed with both
   edits present, including intervening bytes. Selected sites can also
   receive a disjoint remote pair constraint from shared activation.
   Independent sites retain their choices. The reference solver can
   propagate backward and backtrack. Its seeded weighted sample has no
   global maximum guarantee. Recheck the full selected combination because
   pairwise constraints can miss longer dependencies.
6. **Compare.** Use mean log probability plus the frozen Themis judgment
   at bounded windows. A final partial
   window gets weight proportional to newly covered bytes. With shared
   stopping, replay both incumbent and proposal linearly from the original
   prompt and history. Compare continuation log support and the final
   boundary vote on equal lookup allowances. Keep the result only on a
   strict gain. Subsequent passes reuse the last accepted replay. The
   selected trace describes the winner. Search diagnostics include reads
   and scoring work for rejected alternatives.
7. **Relink.** Retain local vertex IDs on unchanged spans, allocate new
   ones for replacements, recompute parent links, cues and byte domains,
   and rebuild the layout. Stop on stability, no gain, repeat, unsupported
   output, conflict, exhaustion or a hard limit. A sampled pass can miss
   a repair. Stability applies to the inspected choices. A budget ending
   remains open and does not imply a learned final answer.

The full-path score and inspection schedule are experimental policies.
Reflection adds no exposure, novelty or factuality deduction. The original
forward search retains its existing echo and reuse adjustments.
The learned judge and stopping ensemble can still prefer a poor edit.

## Bia energy and adaptive breadth

The reflection meter uses the same settlement as [Bia](shared-stopping.md)
with a separate balance. Byte generation pays per emitted byte. Reflection
pays per selected cell. Replaying an edited path never spends from the
original branch. Bia stays one of six stopping families.

Let `n` be the current cell count and `u` its mean uncertainty. Let `d`
be the default Bia recharge decay, currently 0.65.

- Demand is `min(n, 32, log2(1+n) * (1+2*sqrt(u)))`. Starting energy is
  the opening demand divided by `1-d`, the geometric reserve.
- Sum mean Bia recharge per selected byte, so five Bia variants share
  one credit. Only growth above the highest prior total can recharge the
  meter. Bound it by Bia's recharge cap and multiply by `d^pass` starting
  at zero. This compares aggregate energy. It cannot attribute a change
  in the total to a particular new atlas ID across different replays.
- Start with demand plus the square root of this credit, rounded up.
  After the opening pass, average the prior fraction of accepted changes,
  current uncertainty and `credit/(1+credit)` to get `s`. Multiply the last
  allocation by `d^(2*(1-s))`, round, and use that as a further limit.
  Useful edits slow the decline. Breadth shrinks by at least one until
  one cell remains. Graph size, whole available energy, 32 WFC sites and
  eight passes still bound work.

`TReflectionMeter` computes that allowance. A [Lynceus inspector](../src/muse.lynceus.pas)
receives a copy of the layout, the allocation, the depth and the seed.
Implement `TLynceusInspector.Name` and `Choose`, then register the class in
unit initialization. The driver rejects duplicates, out-of-range indices
and mismatched counts before it changes the layout. Inspectors can choose
where to look. They cannot mint energy or accept their own proposals.

## Running it

A matching `TThemisEngine` uses linked inspection by default. Optional daemon
flags are `--katoptron-inspector linked|sampled` and `--katoptron-passes 0..8`.
Use 0 for exact first-pass behavior. Eight is the safety ceiling. Existing
Argo-only bindings keep their generator. The service has no dependency on
a browser change. The native API returns a `TKatoptronTrace` from
`ReflectThemis`. The service keeps the existing response and snapshot schema.

Use an existing verified Themis base, a matching atlas and an independent
development slice. Supply a new output path. A dash selects revision trust.
The TSV contains literal prompt and output bytes in hex. Keep the files private.

```powershell
./build.ps1 -Win64 -Tests mirrorenergy,mirrorlinks,mirrorreplay,reflectwfc,lynceuscheck,katoptroncheck,worklimits
$bin = 'build/native/3.3.1/x86_64-win64/bin'
foreach ($policy in 'linked','sampled') {
  $r = "$out/$policy"
  & "$bin/muse.katoptronbench.exe" $base $atlas $revision $trust $dev 8 256 8 "$r.tsv" $policy > "$r.log"
  & "$bin/muse.themisrelevance.exe" $dev "$r.tsv" "$r-relevance.tsv"
  & "$bin/muse.themiscopy.exe" $wiki 90000000 "$r.tsv" "$r-copy.tsv"
}
```

The benchmark generates one calibrated draft per prompt, then reflects
on that same graph. It logs selected spans as one-based start plus width,
per-pass energy, candidate attempts, acceptance and raw before/proposed/after
bytes. `edit_distance` is byte Levenshtein distance. The correct-history
coverage diagnostic runs only after both predictions and timing windows.
It measures candidate recall given the real prior bytes, which is easier
than continuing from the model's own choices.

## What the experiment showed

A binary control starts with equally likely X and Y followed by identical
bytes. A C three positions later makes the edited Y path more likely.
Substituting D favors X. Removing the later observation keeps the original.
Zero and 255 survive unchanged. A second fixture starts with 12 independent
disagreements. The inspector visited 13 and then 8 cells, changing 12
and then zero. With 17 errors it visited 14, 9 and 5 cells, changing
14, 3 and zero. These counts emerged from the fixtures. A separate WFC
test forces a distant revision while preserving a middle choice. The latter tests solver
capability in isolation. It cannot establish that the wiki path needed WFC.

The development comparison used the same pinned 90,000,000-byte enwik8
training prefix, frozen wiki-02 artifacts, v61-011-90m, adaptive-balanced-v4
trust, seed 42 and 256-byte midpoint prompts. Prompt and continuation
windows come from the first half of the prepared 5 MB validation slice.
Window membership uses the second half. The sealed last 5 MB stayed closed.
The two grids use different prompts, so compare within each row. All eight
long-horizon first passes reproduced the prior calibrated outputs and
joined eight-byte counts exactly. Both policies saw identical first passes
on all 40 prompts.

| Prompts × byte ceiling | Inspector | Cells inspected | Answers changed | Matched prefix bytes | Repeated 4-byte windows | Supported joined 8-byte windows | Median added ms |
|---|---|---:|---:|---:|---:|---:|---:|
| 8 × 256 | linked | 134 | 2 | 26 → 26 | 27 → 20 | 486 → 474 | 156 |
| 8 × 256 | sampled | 126 | 1 | 26 → 26 | 27 → 25 | 486 → 483 | 125 |
| 32 × 48 | linked | 383 | 4 | 74 → 74 | 30 → 18 | 908 → 910 | 63 |
| 32 × 48 | sampled | 368 | 1 | 74 → 74 | 30 → 27 | 908 → 905 | 62 |

The opening linked allocation ranged from 8 to 16 cells. Linked inspection
took 6.62 more seconds on top of 91.11 seconds of first-pass search across
both grids. Peak added time was 1.20 seconds. Concurrent builds and probes
ran on the same Windows machine. Generation timings exclude activation
and post-run measurement. Both inspectors stopped after at most two passes.
None of these 40 prompts had successive accepted edits.

Over the 46 linked passes, the inspector recorded 2,428 connections to
input, 10,817 island connections and 1,003 cloud connections. Only three
remote pairs reached WFC. These are summed pass counts, including reused
IDs. An earlier diagnostic run relying solely on the forward beam saw
zero cloud connections on the eight long prompts. The additional cloud
match restored that signal. All 40 linked final byte sequences remained
the same as the earlier control, so these counts alone do not demonstrate
a causal benefit to the wiki answers.

One reflection changed a pair of consecutive opening `<page>` tags to
`</page>` followed by `<page>`. The surrounding structure was still broken.
Another changed `people (including th` into `people (include, because th`.
The latter earned a higher internal score despite its poor wording.

The 5-byte neighborhood comparison kept the same number of wins against
rotated prompts. On the shorter grid one tie became a loss. One of 40
outputs was fully present in the training prefix both before and after
either policy. Fewer repeated windows do not establish better meaning.
A useful next experiment would hide coherent internal spans, offer both
locally plausible and globally consistent alternatives, and blind the
reviewer to inspector and edit status. Record candidate availability
separately from the judge's preference and WFC's actual choice.

## What changed with more room

A separate two-prompt smoke test used a 320-byte ceiling. Its first wiki
draft accepted edits on **two successive passes**. The final fragment
went from `Billboard magazine and th` to `Billboard magazine of th` to
`Billboard marks of th`. The first two edits began at offsets 190 and 183.
The inspector visited 17, 9 and 5 cells, then stopped on stability with
energy left. The internal score rose from 2.485 to 2.558 to 2.572. This
demonstrates reconsideration of an earlier choice. The last edit also
shows why a higher internal score cannot stand in for reader preference.
The relevance tool skips at least the entire expected span when computing
future neighborhoods. Its original 256-byte report remained byte-identical.

I also sent the same eight long-grid prompts as separate new turns to an
isolated service using the Nyx adaptive defaults and seed 42. They received
358–416 rounds, 203–207 islands, 134–136 clouds and 127–173 backtracks.
All received the 512-byte capacity ceiling. The rounds cap was lower
in every case. The cloud allowance barely varied on this set.

| Linked policy on the same 8 prompts | Output bytes | Mean bytes | Matched prefix bytes |
|---|---:|---:|---:|
| Fixed 256 rounds and bytes | 817 | 102.1 | 26 |
| Adaptive service | 1,123 | 140.4 | 26 |

Seven answers changed. All eight adaptive answers ended with budget
status. The HTTP calls took 7.8–13.6 seconds each during parallel tests.
The adaptive run also changed lookup and backtracking, so the comparison
cannot isolate a particular allowance. Longer output alone does not show
better prompt relevance. The next measurement should track the remaining
frontier and useful new links per pass, including the cost of the survey.

## Names in the source

The main Pascal units carry ASCII illustrations and short retellings.
The Muses are daughters of Memory. [Hesiod, Theogony](https://en.wikisource.org/wiki/Page:Hesiod,_The_Homeric_Hymns,_and_Homerica.djvu/137)
Argo carries the crew seeking the Golden Fleece. [The voyage of the Argonauts](https://www.gutenberg.org/cache/epub/8997/pg8997.html)
Themis summons an assembly, and Bia personifies force. [Themis in Homer](https://www.theoi.com/Titan/TitanisThemis.html) [Bia in Hesiod](https://www.theoi.com/Daimon/Bia.html)
Katoptron means mirror. The illustration alludes to Perseus using the
reflection in his shield. [Greek lexicon](https://atlas.perseus.tufts.edu/dictionaries/entry/urn%3Acite2%3Ascaife-viewer%3Adictionaries.v1%3Alsj-n56082/) [The Met on Perseus](https://www.metmuseum.org/art/collection/search/350747)
Lynceus was the Argonaut famous for his extraordinary sight. [Apollonius, Argonautica I](https://en.wikisource.org/wiki/Page:The_Argonautics_of_Apollonius_Rhodius.djvu/39)
