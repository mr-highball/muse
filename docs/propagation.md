# G01 · Joint constraints on fixed paths

Run `./build.ps1 -Tests propagation,learnedpaths` with either Windows target.
These tests exercise the native WFC adapter. Only the test reader and test
programs apply interventions. No new dimension is active in ordinary generation.

## What changes the decision?

[The numeric test](../tests/muse.propagation.lpr) fixes two two-step paths,
both with local weights 0.5. Both permit an uncovered state 0. A second route
through states 1 → 2 → 3 has weight 1,000,000 on each edge. A lone edge has no
compatible partner. Shuffling breaks the connection at 2. Both edges together
give the supported path a continuous, strongly preferred route. The neutral
route stays feasible, so this tests preference. Removing the second edge and
restoring it must reproduce the first-only and joint results.

For each proposal order, repeat with 128 seeds. The first random draw for
seeds 0 through 127 falls on the same side of a two-way tie in this fixture.
Those consecutive seeds produced 128/128 versus 0/128 for the neutral control.
Use the low 32 bits of `i * 2654435761` for the main sweep. This spreads the
first draws across the range. The control then selected the supported path
60/128 and 68/128 times. Joint support selected it 128/128 in both orders.
These are deterministic sensitivity checks. They do not estimate accuracy on
independent examples.

## What came from learning?

[The learned test](../tests/muse.learnedpaths.lpr) trains on 192 independent
sources. Each contains just one adjacent pair, repeated in 16 distinct
sources. No source contains the complete three-part chain. The six chains
below form three two-candidate tests.

| Input | Middle | Last | Ordinary free output |
| --- | --- | --- | --- |
| `<A>` | `X` | `</A>` | `X` |
| `<B>` | `Y` | `</B>` | `Y` |
| `Sky?` | `b` | `lue` | `b` |
| `Grass?` | `g` | `reen` | `g` |
| `00` | `80` | `FF` | `80` |
| `01` | `81` | `FE` | `81` |

The last two rows are hexadecimal. The question strings test byte association.
They do not demonstrate general question answering.

The test saves the learned islands, opens the pinned Argo revision, validates
the artifacts and checks each observed pair, its support and the shared middle
owner. It constructs two equally scored proposals from those links. The
adapter supplies the candidate layout and maps the six endpoints to state
slots in byte order. Each learned edge gets its observed support, 16. The
input supplies the initial slot alongside the neutral slot. Switching the
input keeps the graph and weights fixed. Only the test measures which leaf
matches the input. Masking and restoring operate on local copies of the
second links.

For each input, the 128 dispersed seeds and two proposal orders gave
**249/256** matching choices with joint support and after restoration. The
neutral, first-only, second-only, shuffled and masked controls each gave
**128/256**. A different input favored the other path. This shows that the
kernel can use the two persisted relations together once the adapter supplies
the competing paths. The experiment provides the grouping and the two-step
layout. Automatic discovery of that grouping remains open.

## Why free generation stopped

Ordinary `Generate` builds its own candidates. All 16 training sources for each
first link ended directly after the middle byte. The model therefore saw a
stop on every observation. It also learned empty continuations for suffixes
ending there. The test varies each signal in a local copy returned by the
reader, then repeats the original request to verify isolation.

| Suppress stops for nonempty links at the input cue | Suppress empty-value links | Observed on all six prompts |
| --- | --- | --- |
| No | No | One byte, complete |
| No | Yes | One byte, complete |
| Yes | No | One byte, contradiction |
| Yes | Yes | Entire continuation, complete |

For example, after `Sky?b` a longer matching cue admits an empty value.
The generator chooses a reachable tier before excluding empty values
away from the root. Disabling only the first stop can leave that tier with
no legal continuation. Suppressing both signals recovered `blue`.
This diagnostic removes genuine evidence of source endings. Applying it
globally could break correct short or empty replies. Test learned stopping
and fallback on independent positive and negative cases before changing
generation. The next graph experiment should separately verify autonomous
candidate construction, validation of new dimensions and later passes.
