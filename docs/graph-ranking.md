<!--
Copyright (c) 2026 mr-highball
SPDX-License-Identifier: LicenseRef-Muse-NC-1.0
Muse - noncommercial research and use with attribution.
Commercial use requires written permission. See LICENSE and NOTICE.md.
-->
# Competing reply graphs

Use [Themis](themis.md) to fit a pool of independent judges before broad
learning. This page describes the lower-level comparison API, its single
linear model as a control, and the WFC path both kinds of judge can use.

## What the solver sees

`IGraphRanker` evaluates a branch against the prompt, ordered history and a
terminal flag. `TRankPath` carries bytes and aggregate evidence for island
joins, conditioning, cloud continuity and support. It does not carry the
entire topology. `ReplyPath` derives the aggregate from closed reply nodes.
`GenerateWithCandidates` collects locally eligible terminal proposals. Some
can still fail joint propagation. Only the returned graph went through final
selection.

An edge adds the difference between the current and previous graph reward.
Summing these differences counts a graph once, even if its bytes admit many
segmentations. WFC gets a positive multiplier before propagation. We scale
weights together within each time layer when needed to preserve their ratios.
Under finite search budgets, live evidence guides exploration using local
log probability per byte plus the current reward. An absent or abstaining
ranker preserves the original order. Hard owner, cloud and stop constraints
still apply. A ranker cannot revive an edge discarded during lookup.

`RankedPaths` and `RankReward` are call-local diagnostics. They do not change
the persisted reply format. The reader and judge must identify the same model
and revision. See [generation](../src/muse.generation.pas).

## Direct preference control

`TRankLearner.Prefer` takes two paths and a confidence in [0, 1]. It fits
bounded pairwise logistic weights. Missing topology contributes no structural
training signal. A second set of weights receives feedback on strict prefixes
after their first difference. A shared prefix cannot identify the winner.

Call `Observe` **after** comparing each example to record positive evidence.
The relation table stores up to 262,144 entries. Missing keys stop qualifying
as novel when the table has omitted observations. A completed, unseen output
earns possible novelty credit through its relevance, coherence, grounding and
ending evidence. Unsupported noise has no such credit. Before observation,
the learner estimates ordinary ranges for quality and reuse from the positive
examples. This limits the advantage of a very common ending over a plausible
alternative. `Freeze` returns an independent read-only snapshot.

Local Argo readers recognize an optional `graph-rank-v1.rank` in their
revision directory. This is a distinct, revision-bound direct preference
control. A missing file preserves existing behavior. A malformed or foreign
file marks the revision damaged. Pinning occurs at reader open. Only stage a
validated profile on a new revision before opening it. Neither trial tool
publishes into Argo. The explicit baseline bypasses this control.

## Reproduce a preference trial

Build with `./build.ps1 -Win64 -Rebuild -Tests graphrank,rankfeedback`.
Use the printed checks directory followed by `/rankfeedback` as the Argo root.
Use new artifact paths outside the revision tree.

```text
muse.ranktrial trial ARGO_ROOT REVISION TRAIN.tsv EVAL.tsv NEW.rank NEW.tsv
muse.ranktrial train ARGO_ROOT REVISION TRAIN.tsv NEW.rank
muse.ranktrial eval ARGO_ROOT REVISION EVAL.tsv EXISTING.rank NEW.tsv
```

The seven tab-separated columns are `split`, `id`, `prompt_hex`, `history_hex`,
`output_hex`, `accepted_hex`, `rejected_hex`. Use `train` and `eval` splits.
A dash is an empty value or no frames. Separate frames with semicolons and
write `[]` for a single empty frame. Keep source groups disjoint. The trial
rejects overlapping IDs. Separate evaluation cannot inspect past training IDs.

The trainer obtains proposals before applying labels, preferring witnessed
graph pairs when available. Caller-supplied alternatives can be equally good.
Only explicitly rejected outputs count against them by default. Optional
`--weak-contrasts` uses a weight of 0.1 for generated alternatives, cuts,
doubles and previous outputs on rows without explicit rejects. These
assumptions can be wrong, especially on naturally repetitive data.

## Controls and limits

- The fixed six-way test recovered all six withheld text and binary cases.
  A separate case prefers a target that lookup never offers.
- Across three folds the two-cue grid generated 9/9 withheld pairs, versus
  1/9 without a ranker and 0/9 against reassigned cues.
- Three-cue combinations ranked first in 9/9 fixed comparisons against 26
  alternatives. Native WFC generated 9/9 with four-byte spans and 2/9
  with two-byte spans. These are tiny controlled vocabularies.
- `muse.rankpairs CALIBRATION.tsv DEVELOPMENT.tsv DOMAIN` consumes framed
  pilot files with domain, id, group_id, prompt_hex, history_hex, expected_hex,
  true_end, truncated and censored columns. Only complete nonempty examples
  qualify. It excludes cross-split source groups and duplicate questions.
  It compares the recorded continuation against a different answer, its
  first half and a double. For the 266/179 Q&A development split the trained
  control won 137/179 four-way versus 39/179 for overlap alone. Given only
  another real answer, the trained control won 140/179 versus 160/179 for
  overlap. The development set informed the design. Ranking supplied answers
  provides no evidence of open-ended response quality.
