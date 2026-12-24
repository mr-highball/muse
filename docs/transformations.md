# G02 · Learning changes to graph elements

The earlier [composition experiment](composition.md) retrieved either half of
a requested pair. A trace on the same runtime found the failure before
ranking. After supplying the correct first field, **the second required
field was missing from every prediction tier** on 16/16 binary prompts,
both with narrow lookup and with wide lookup. Changing the weights of
existing proposals cannot select that missing field.

## A concrete example

The query `F0 10 20 7E` asks for `AA 40 50 55`. In the original lookup sweep,
narrow retrieval returned `AA 41 50 55` and wide retrieval `AA 40 51 55`. These are both known records.
After forcing `AA 40`, all 48 predictions miss byte `50`. The training
graph contains no island edge from 33 to 49.

The experiment finds the stored response `AA 41 52 55` as a common starting
point. Two changes to its prompt explain the query. Each change has two
supporting source records with no opposing observation after deduplication.

| Input change | Independent output change | Stored conditional evidence in this split |
| --- | --- | --- |
| `11` → `10` | `41` → `40` | Given `10`, cue `AA`, value `40`, owner 54 → 33, support 6 |
| `22` → `20` | `52` → `50` | Given `20`, cue `41`, value `50`, owner 37 → 49, support 2 |

Each location can use its own observed predecessor before both changes are
applied. This makes `AA 40 50 55` possible without inventing a permanent
33 → 49 link. Removing either selected conditional relationship prevents
the link-based reconstruction on this example. Island numbers are local
to the published revision.

## Reproduce

```powershell
./build.ps1 -Rebuild -Tests transforms
./build.ps1 -Rebuild -Win64 -Tests transforms
```

The [driver](../tests/muse.transforms.lpr) publishes one Argo v3 revision
per fold and reopens it with a 512-entry cache. It learns the experimental
relationships from the same raw records in memory. This extra graph is
discarded at exit. The test uses the pinned WFC solver. Ordinary
`Generate`, model files, snapshots and service responses are unchanged.

The [original eight splits](../tests/fixtures/muse.compositioncases.pas)
contain 24 development queries and eight binary relabelings. The
[independently prepared tables](../tests/fixtures/muse.transfercases.pas)
reserve five combinations in each of five 5×5 grids. These cover repeated
wrappers, variable-length questions, reordered fields, binary remapping
with NULs and irregular forms with row-dependent order. Each table has
20 training records. Every component appears in other pairings. Complete
prompts and answers are checked for absence. Every test uses a fresh model.

## Separate proposal quality from collapse

The [contrast learner](../tests/fixtures/muse.transformations.pas) sorts
and deduplicates raw records. It learns possible boundaries from byte spans
of length one to four that occur exactly once in every record. For each
split it compares ordered pairs of examples, trims identical edges and
records the remaining input and output substitutions. A repeated replacement
can affect several separated sites. Equal byte changes count across
different offsets. This allows moving fields and can also pool unrelated
sites. Each source votes once per input change. A conflicting observation
from the same source takes precedence.

At query time two nonoverlapping input edits from one base must exactly
produce the prompt. Both must have at least two supporters and more
support than conflict. Their output edits must also be disjoint. Choose
the largest combined support margin and abstain if tied proposals disagree
on the direct result. The agreement check compares composed bytes before
collapse. Equal answers can have different explanations. Canonical order
selects one, so link tests apply to that explanation only. The driver
reverses record order and adds a duplicate as a stability check.

The selected input and output fragments must be owned by islands in the
same model and revision. This verifies span membership. It does not prove
the island links alone proposed the changes. The separate link test below
addresses that question.

| Exact replies | Development | Fresh |
| --- | ---: | ---: |
| Ordinary cloud WFC, two seeds | 0/64 | 0/50 |
| Ordinary with 96 bytes and rounds, two seeds | 0/64 | 0/50 |
| Previous byte analogy control | 32/32 | 25/25 |
| Direct application of both proposed changes | 32/32 | 25/25 |
| Most frequent connected WFC reply, 64 seeds | 32/32 | 25/25 |
| Same WFC comparison after shuffling responses | 0/32 | 0/25 |

One fresh answer exceeded the initial 32-byte cap. The 96-byte control
was added after noticing this. Here `wide` extends output and round limits only. It keeps lookup limits fixed. The fixed
response derangement leaves no eligible proposal in either set. These
tables favor consistent two-factor changes. They give no estimate of
performance on natural prose. The earlier analogy rule already solves
every example, so these results show no exact-answer advantage over it.

### What WFC contributed

The [WFC adapter](../tests/fixtures/muse.transformsolve.pas) represents
two evidence cells and one keep/change choice per output location.
Weights for changing and keeping are support + 1 and conflict + 1.
The adapter links each evidence cell to the first affected site and
connects repeated sites. Compatibility requires a shared decision at those
locations. It never supplies a complete reference answer to the solver.
The adapter starts after selection of the base and eligible changes.
Direct application takes every admitted edit by construction.

| Fresh control | Exact draws / 1,600 | Exact draws with choice order swapped | Inconsistent repeats in original order |
| --- | ---: | ---: | ---: |
| Neither factor weighted | 375 | 450 | 0 |
| Only one factor weighted, either one | 700 | 650 | 0 |
| Both factors linked | 1,075 | 1,075 | 0 |
| Same evidence scored independently at each site | 990 | 905 | 160 |
| Cut only the links between repeated sites | 865 | 825 | 315 |
| Reverse both weight preferences | 25 | 50 | 0 |

The primary result is a unique most frequent reply per prompt, abstaining
on a tie. A single connected draw was exact **67.2%** of the time across
these seeds. The seeds repeat across queries and do not increase the
number of independent examples. With one neutral factor the most frequent
answer changed from 25/25 to 0/25 when choice order flipped. Those
conditional counts are sensitive to sampling order. With both linked,
the most frequent reply stayed exact in both orders. Independent scoring
also recovered the most frequent answer in both orders.

For all ten fresh queries with repeated sites, pinning a later location
to the original value forced the earlier location to agree. Incompatible
pins failed together and became feasible after removing the repeat edge.
Cutting and restoring the first input binding reproduced the original
answers seed by seed. This supports **consistency under linked edits**.
The symbolic proposal stage accounts for the full-answer successes.

## Recover changed bytes from stored links

The [link experiment](../tests/fixtures/muse.linktransfer.pas) retains
the starting response, edit locations, observed replacement lengths
and input conditions. It erases payload contents and their owner IDs.
For each location, start at the preceding unmodified byte, or the end of
the marker for the first output position. Look up one-byte island
successors conditioned on up to four bytes of the new input. Validate
the target owner. This diagnostic uses local support, without the full
distance, cloud or score logic of ordinary generation.

Strict unique-best decoding reconstructs **20/32 development** and
**5/25 fresh** answers correctly. Every other case encounters a tie.
Masking the first winning link for either factor causes abstention on
all 25 reconstructed answers across the two sets. Replacing payloads
with zeroes before decoding gives the same result. This tests whether
the stored links can supply the actual bytes once the experimental
learner has identified the locations and widths.


### Can the other side of a replacement break a tie?

After inspecting these failures we ran a second, exploratory comparison
on the **same** data. Retain all equally best successors of each possible
preceding byte. Within each factor, propagate compatibility along the
candidate bytes using the WFC reference solver. Optionally require equal
bytes at corresponding offsets in repeated sites. Independently test a
right boundary by requiring a supported link from the last byte back to
the next byte of the original response, or to its end. Both sides use
the same input condition. The neighboring byte belongs to the original
response even when the other factor will later change it.

Return a replacement only when every position has exactly one remaining
byte and the complete replacement belongs to an island. A conflict or a
tie in either factor means abstention for the entire answer.

| Constraint on top of within-site propagation | Development exact / 32 | Fresh exact / 25 | Fresh ties | Fresh conflicts | Reader calls, development / fresh |
| --- | ---: | ---: | ---: | ---: | ---: |
| None | 20 | 5 | 20 | 0 | 582 / 1,874 |
| Equal repeated sites | 20 | 5 | 20 | 0 | 966 / 1,874 |
| Right boundary | 26 | 18 | 4 | 3 | 1,280 / 2,952 |
| Both | 26 | 18 | 4 | 3 | 1,280 / 2,952 |

The right boundary recovered 13 fresh answers at the cost of 1,078
additional reader calls. All five earlier successes survived. Every
resolved answer was correct. All three conflicts occurred on variable
questions. The remaining ties involved two wrappers, one question and
one irregular form. The six development ties were all structured records.
Reader calls include cache hits and stop at the first unresolved factor.
The `removed` counter in the trace counts eliminations during successful
propagation after initial boundary filtering.

For example, `bind[cedar|blue]=>` produced `[[[[<` in ordinary generation.
The direct edit gave `[[<cedar>::{blue}::<cedar>]]`. By contrast, for
`describe bronze bell beside north gate? answer>` the direct edit
gave `resonant / open`, while the boundary check found incompatible
constraints and abstained.

These results isolate the value of looking at the far side of a gap.
A deterministic path search could enforce the same rule. The experiment
does not establish a unique WFC advantage or validate automatic discovery
of a new production dimension.

## Limits and next test

This prototype retains raw records in memory. Per possible split it stores
quadratically many ordered contrasts and compares every pair of contrasts
to count support. That step can grow as the fourth power of the number
of records. The fixture limits are 32 distinct records, 96 bytes per
record, 64 views and 16 output edits. The two-factor structure, lookback,
support threshold and scoring rule were selected for this experiment.
The model did not learn those design choices.

Before activation, freeze new tables with ambiguous mappings, conflicting
evidence, changed neighbors and cases where no change is needed. Test
both correct replies and harmful changes to previously correct answers.
Compare the same boundaries under deterministic search and WFC. Record
the contributing revision, links, bytes read and cost per active island.
A production proposal must be recoverable from bounded, revision-local
evidence without retaining the training records or manufacturing a
permanent adjacency between previously unconnected outputs.
