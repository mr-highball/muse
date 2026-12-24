# G02 · Combining two learned parts

Muse copied a complete, familiar answer on every binary trial. Widening
lookup changed **which field it got right**. A separate byte-edit control
recovered the unseen pair from the same source records. The experiment
isolates a gap between retrieving an example and combining two constraints.

## Reproduce

```powershell
./build.ps1 -Rebuild -Tests composition
./build.ps1 -Rebuild -Win64 -Tests composition
```

[Experiment](../tests/muse.composition.lpr) · [Analogy control](../tests/fixtures/muse.analogies.pas) ·
[Suffix control](../tests/fixtures/muse.continuation.pas) ·
[Completion checks](../tests/fixtures/muse.outcomes.pas)

Results below use runtime `93ec47a` and FPC 3.3.1. Both targets produce
the same trial rows. A passing test verifies the experiment's invariants.
The research goal remains open.

## One query in detail

For the binary prompt `F0 10 20 7E`, the intended answer was `AA 40 50 55`.
The learner saw the two fields paired with other values. The following
outputs are from the first split at seed zero.

| Method | Answer in hex | Result |
| --- | --- | --- |
| Suffix and ordinary cloud WFC | `AA 41 50 55` | Second field correct, copied |
| Nearest prompt and wider cloud WFC | `AA 40 51 55` | First field correct, copied |
| Record analogy | `AA 40 50 55` | Both fields correct, unseen |

For `M:A+red=>`, the requested answer was `<A>red</A>`. The suffix control
returned `<B>red</B>`, the nearest prompt gave `<A>blue</A>`, and cloud
WFC returned `<A>` with a contradiction. The analogy control obtained
`<A>red</A>`. This task supplies tag and payload in the prompt. The question
and binary tasks use different input and output symbols.

## Frozen examples and scoring

Each domain uses a four-by-four table. Withhold the diagonal in one split
and the opposite diagonal in another. Each of the 12 remaining prompt
and response pairs contributes two independent records. Each factor occurs
in three different pairings. Before learning, the test checks each withheld
prompt, answer and complete record for absence across the training bytes
and verifies that both response parts occur in other answers. Learning
starts from scratch for every split. No earlier revision is loaded.
Persisted incremental revisions need their own leakage check.

The 24 primary prompts cover markup, question pairs such as
`Q:Sky+Coal?=>` → `blue|black`, and binary records. A further eight use a
disjoint relabeling of the binary field bytes. They repeat the design.
Two seeds, 0 and 2654435761, exercise each native configuration. The
seeds do not increase the number of independent examples.

Exact completion needs a candidate, all requested bytes and
`grComplete`. A valid answer is any one of the 16 legal encodings. A
copied answer matches one of the 12 training outputs in full. The first
field includes the entire opening tag, first answer word or binary
header and first value. The trace separates prefix length, repetitions,
limitations, missing candidates and termination reason.

## What each comparison shows

| Method | Markup | Questions | Binary | Relabeled binary |
| --- | ---: | ---: | ---: | ---: |
| Suffix, order up to 16 | 0/8 | 0/8 | 0/8 | 0/8 |
| Nearest training prompt by common prefix | 0/8 | 0/8 | 0/8 | 0/8 |
| Islands alone | 0/16 | 0/16 | 0/16 | 0/16 |
| Cloud lookup only | 0/16 | 0/16 | 0/16 | 0/16 |
| Cloud scoring | 0/16 | 0/16 | 0/16 | 0/16 |
| Cloud WFC | 0/16 | 0/16 | 0/16 | 0/16 |
| Wider cloud WFC | — | — | 0/16 | 0/16 |
| Analogy given paired examples | 8/8 | 8/8 | 8/8 | 8/8 |
| Analogy given raw records | 8/8 | 8/8 | 8/8 | 8/8 |
| Record analogy after shuffling | 0/8 | 0/8 | 0/8 | 0/8 |

The table counts correct complete answers. The suffix comparator and all
native modes share a 32-byte cap. The other controls return a whole
response or abstain. The four ordinary modes share a 16-round budget,
128 island probes, 16 islands, 512 links and depth two. The three cloud
modes allow 64 cloud probes, eight clouds, 32 transitions and eight active
states. Spatial bias is off. A cloud WFC trial uses the ordinary
`Generate` path. Cloud hints and scoring disable cloud participation
in collapse.

* All ordinary modes hit a lookup limit. Cloud WFC recovered the opening
  tag on 4/16 markup trials. Twelve ended on budget and four in
  contradiction. No question trial recovered the first requested word.
* In each binary set the wider run allows 4096 island probes, 128 islands,
  32768 links, depth four, 1024 cloud probes, 128 clouds, 4096 transitions
  and 128 active states. All reported limit flags clear. Correct first fields
  rise from 0/16 to 16/16. All 16 are still copies. This comparison changes
  several budgets together and cannot identify a single responsible limit.
* For each prompt, change one input factor at a time in the evaluation
  matrix to locate the first varying byte for each factor. Select a shortest
  distinct learned bridge whose cue and value cover that position and
  exclude the other. Mask each directed pair separately during generation.
  None of the 128 masked trials changed the output bytes. A bridge near
  a varying byte may never participate in the selected path. This test
  cannot establish which dependencies actually drove the reply.

## What made the control work?

For each candidate base record, find other examples whose prompt changes
in the same way as the base would have to change to reach the query.
Extract a replacement by stripping the common prefix and suffix. Apply
the corresponding response edit to the base response. A repeated one-byte
substitution is allowed only if it reproduces the complete observed edit.
An ambiguous single-span replacement is discarded. Count votes from
distinct bases, abstaining on a tie or fewer than two supporting bases.

The paired control knows where each prompt ends. The record control gets
only the original source records and the query. It assumes the shortest
query suffix appearing exactly once in every record marks the boundary.
It found `=>` for markup, `>` for questions and hex `7E` for binary.
Duplicate sources cannot add votes. Conflicting pairs cause abstention.
A fixed cyclic shuffle moves all responses after boundary discovery.
The shuffled control made one proposal per eight prompts in each group
and all four proposals were wrong.

These tiny regular tables favor the control. It assumes a shared boundary
and reusable edits, scans triples of examples and has no disk or search
budget comparable to Muse. It was developed after observing the native
failures. Its success demonstrates usable structure on these examples.
It provides no evidence of general question answering or WFC composition.

**[Follow-up experiment](transformations.md).** Trace the candidate set immediately before collapse.
Check whether each of the two correct fields is independently available,
whether they can occupy the same path and whether ranking then prefers
a stored pair. If a field is missing, test a graph proposal supported by
independent learned edits. Re-run on new held-out tables and mask the
specific contributing links before crediting WFC. Keep the control out
of the runtime until it survives those tests.
