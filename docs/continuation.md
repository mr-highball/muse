# P02 · Can Muse finish the right phrase?

A model can gain correct prefix bytes by answering longer and still lose
the ability to select the requested ending. The strongest check here changes
**one input byte** and asks for both answers. The local count rule recovered
both answers in all eight pairs. Cloud WFC and the experimental pooling rule
each recovered both answers in **zero** pairs.

## Reproduce

```powershell
./build.ps1 -Rebuild -Tests stopping
./build.ps1 -Rebuild -Win64 -Tests stopping
```

[Driver](../tests/muse.stopping.lpr) · [Byte counts](../tests/fixtures/muse.continuation.pas) ·
[Boundary comparison](../tests/fixtures/muse.endings.pas) ·
[Outcome checks](../tests/fixtures/muse.outcomes.pas)

These measurements use the runtime at `93ec47a`, FPC 3.3.1, seed 42 and
64 bytes per answer. Both native modes call `Generate` with 64 rounds and
default island lookup. One runs with islands alone and one enables cloud
lookup, scoring and WFC. Spatial bias is off. Both use the same freshly
learned in-memory model for each set. The suffix comparator counts every
successor or source end up to order 16 and backs off on missing history.
Ties choose the lowest unsigned byte, with end last. It probes once at
the cap so a truncated reply cannot earn completion credit by accident.

## Exact, finished answers

| Test set | Prompts | Islands | Cloud WFC | Suffix | Local ending | Pooled ending |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| Initial test | 15 | 9 | 11 | 10 | 10 | 10 |
| Fresh cases | 16 | 8 | 10 | 9 | 9 | 13 |
| Paired headers | 16 | 12 | 7 | 16 | 16 | 8 |
| Reversed headers | 16 | 12 | 7 | 16 | 16 | 8 |
| Earlier regression cases | 4 | 3 | 3 | 4 | — | — |

Each of the first 13 families has six common examples and one exceptional
example. The prompt adds an unseen leading byte to the exceptional header.
The word `lantern` is split at three positions. Sixteen fresh families use
different cues and responses. Full test prompts are absent from training
in both sets. The continuations can occur in training. Choosing a common or
exceptional ending is deliberately ambiguous on some prompts. These are
synthetic tests of stopping and retrieval. Corpus prediction has a separate
[P01 protocol](prediction.md).

| Input | Reference | Cloud WFC | Interpretation |
| --- | --- | --- | --- |
| `~!In port ` | `ships wait.` | `ships wait.` | Completes prose |
| `~!<key>` | `32</key>` | `32</key>` | Completes markup |
| `~!The tide ` | `is` | `is out.` | Overruns the short answer |
| `~+The tide ` | `is out.` | `is out.` | Same output for a different cue |
| `~!Print?` | empty | `copy` | Overruns a valid empty answer |
| `7E 21 F2 E0` in hex | `00 00 00 FF FF` | `00 00 00 00 FF FF` | Adds one zero |

In the first set, cloud WFC matched 62 prefix bytes and suffix continuation
matched 45. Truncate the comparison to the shorter reply **for each prompt**
and the totals become 43 and 45. The fresh set gave 74 and 50 at full length,
then 42 and 49 at shared lengths. More prefix bytes alone would hide this.

## Holding candidate bytes fixed

The experimental comparison freezes a greedy byte path before choosing an
ending. For each prefix it takes the most frequent single-byte continuation
from the longest available unconditional cue with a successor. Each boundary
including zero has its own end count and total. The first shorter cue with
extra observations contributes only counts left after subtracting the
longer cue. The test checks unpruned evidence and verifies the subtraction
on a known singleton. It excludes overlapping multi-byte successors.

Local hazard is ends divided by total. Pooling adds at most **k** observations
at the shorter cue's residual end rate. Score each boundary by its hazard
times the probability of surviving all earlier boundaries. Choose the most
probable end unless the remaining unfinished mass is larger. Ties between
ends favor the earlier one. A missing end never counts as a completed reply.

1. Fit k from 0, 1, 4 and 16 using five separate calibration prompts. The
   unrestricted rule scored 3/5 for every value, so the smallest won. This
   explains why the initial pooled and local rows agree.
2. After inspecting those failures, restrict pooling to cues seen exactly
   once and refit on the same calibration examples. Scores were 3, 3, 4
   and 4. Freeze k at 4 before running the fresh examples. Six early
   completions and one false empty disappeared. Three intended short
   or empty replies overran. Prefixes grew from 50 to 96 correct bytes
   but tied 50 to 50 at shared lengths.
3. Challenge that rule with eight paired cues. Both headers have direct
   evidence, one for a short answer and one for its extension. Five more
   examples favor the short answer in four families and the long answer
   in four. The two prompts differ only at the header. Swap the header
   assignments and relearn as a direction check. Each run gives 8/8
   fully correct pairs for local and suffix, 4/8 for islands, 0/8 for
   pooled and cloud WFC. The reversal reuses the same families.

**Decision.** Leave pooling experimental. A rare cue can carry exactly the
information the caller supplied to select an ending. Follow up by measuring
whether multiple independent relationships predict when a cue is reliable.
A future change should preserve both answers in each pair and legitimate
repeated bytes while improving longer, previously unseen continuations.

## Reading the trace

`REPLY` includes raw hex, length, candidate and completion state, reason,
budget, limit flags and the matched prefix length. This length is the
zero-based first divergence on a mismatch. After generating all replies
for that prompt, the evaluator checks the next reference byte or end
against matching island evidence. `first` means the preferred cue and
condition in the full model, `backoff` means a lower tier. The diagnostic
does not establish that bounded search could reach the entire answer.
`PAIR` compares every pair of methods at their shared horizon. `TOTAL`
includes a length histogram in length × count order. `BOTH` requires two
exactly terminated replies per cue.

A proper nonempty prefix counts as early only if reported complete.
A completed empty reply to a nonempty target is a separate failure.
Overrun means extra bytes after the full reference. An adjacent repeat is
supported when both copies fall inside the common prefix. A second copy
extending beyond it is flagged separately. Both flags can apply to one run.
They describe byte patterns, including doubled letters.

The earlier regression set deliberately relearns a noisy, pruned corpus.
Pooling is disabled there. Both native modes retain `Q:` → `ok`, `E:` →
empty and the NUL-containing binary reply. For `[h` both return the first
17 bytes of `ttp://example.org/doc` and miss `/doc`. Islands report
`grRepeated` and cloud WFC reports `grBudget/gbExtent`. A matching link
for the slash exists. Neither reply earned completion credit.
