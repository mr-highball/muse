# Learning source evidence and islands

Muse learns from the bytes of selected streams. `ContentId`, selection state and
other provenance never enter the learned sequence. Each stream is a separate
history. A span or context cannot cross into another source. Reads are borrowed
from their current position and leave the stream at end of input.

`SourceDigests` identifies raw source bytes with SHA-256 independently of the caller’s source label.
`LearnIslands` records every rolling span from one through `MaxSpan` bytes and
retains its source index, caller identity, computed SHA-256 digest, occurrence
ordinal and 64-bit byte offset. This makes a
learned pattern auditable without replaying the collection. Unselected streams
are read and length-framed but produce no observations. The implementation's
first storage path buffers one source at a time. It supports sources beyond the
4,096-byte probe but does not yet claim bounded memory for arbitrarily large
files.

An unconditioned link means that `Cue` immediately precedes `Value`. Cue and
conditional-context candidates include bounded four-byte spans in addition to
the one-byte sequence baseline. `Value` can
contain one through `MaxSpan` bytes, so local alternatives can be passed to a
sequence solver. A conditioned link keeps the same local edge and records an
earlier one- or four-byte `Given` within `MaxDistance`. `Support` counts that exact
observation. `Conflict` counts other values observed under the same cue and
condition including shorter outcomes that end before this value could finish. `Stops` counts observations where the complete value ends its source.
Distances within the configured window are currently aggregated.

Islands are learned connected groups of retained spans. A repeated local transition joins span groups
only when it accounts for at least three quarters of the observed outgoing
one-byte support. Ambiguous and weaker relationships remain links. IDs begin at
one, are local to the learned result and must not be reused across revisions.
Every retained span belongs to exactly one island.

Two selected source occurrences with the same digest remain two explicit
contributions, distinguished by source index, occurrence ordinal and offset.
Collection review may reject a duplicate before learning. The learner counts
every selected example. Ordinals count from zero within a span, including
across a merge.

The work is bounded by `MaxSpan`, `MaxDistance`, `MaxEvidence` and `MaxLinks`.
Zero selects defaults of 16, 16, 65,536 and 65,536. The result reports selected
bytes, span/pair/joint observations and pruned evidence or links. The current
reference implementation favors auditable small experiments. Span lookup is
linear. A temporary index groups links by cue and condition for counting
and merging. Collisions use exact byte comparisons. Increasing span or
distance raises work substantially.
Callers must treat any nonzero pruning count as a changed learning corpus.

`LinkEvidence` retains additive cue/condition/value support and stop counts before
grouping. A caller can learn one selected source at a time and pass the results
to `MergeLearningResults`. The merge rebases source ordinals, combines exact
evidence and then rebuilds islands and conflicts, so it matches a rebuild over
the same ordered sources. Exact merge rejects pruned inputs.

`DisableLink` and `RestoreLink` are controlled-intervention helpers. They zero
and restore one exact link's learned counts without changing its identity. They
exist to compare a held-out prediction with one relationship removed. Generated
answers are never fed back as learning evidence.

## Optional training sample

Build the evidence check and pass a local corpus file to its executable.
Adjust the target directory to match the compiler and platform.

```powershell
./build.ps1 -Tests evidence
./build/native/3.3.1/i386-win32/bin/muse.evidence.exe 'E:\muse-data\enwik8\enwik8'
```

The sample reads only bytes 0 through 511, inclusive, from a training source.
It sets both span and distance limits to four. It reports the prefix digest,
learning time, retained spans, links, islands and pruning counts. This check
measures evidence construction. Reserve other byte ranges for evaluation.

## Candidate ranking

`RankCandidates` in [muse.evaluation](../src/muse.evaluation.pas) compares complete
byte strings. It backs off from observed joint contexts to local evidence,
using support divided by all observations at that context. A dynamic program
takes the highest-scoring segmentation, with a learned stop probability on the
last span and continuation probability on interior spans. A score of zero
indicates no complete supporting path. Uncertainty is the share of the summed
candidate scores outside the winner. It is uncalibrated and depends on the
candidate set.

Run `./build.ps1 -Tests evidence,ranking` to replay the source checks, interventions,
fixed-choice comparisons and order reversals. The two crane preferences switch
when their training associations switch. The question test counts response form
separately from the one forced-choice factual match. These small experiments
cannot establish open-ended reasoning or factual reliability.
