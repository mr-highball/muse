<!--
Copyright (c) 2026 mr-highball
SPDX-License-Identifier: LicenseRef-Muse-NC-1.0
Muse - noncommercial research and use with attribution.
Commercial use requires written permission. See LICENSE and NOTICE.md.
-->
# What Themis changed on 90 MB of enwik8

**The longer continuations come mainly from a new graph and search policy.**
Themis cut repeated spans inside individual outputs. Many unrelated prompts
still elicited the same stock phrases. The normal Argo path with its existing
stopping policy averaged 1.83 bytes with either judge setting.

All numbers below are development results from 26 December 2026. See the
[training commands](themis.md) for reproduction. None of these trials
published an atlas revision or changed the default chat path.

## What was measured

The training range was [0, 90,000,000). A separate 5,000,000-byte development
file supplied prompts and diagnostics. The final 5,000,000 bytes were
excluded. The training prefix had SHA-256
`f8978bd9ca51fbea387d5145d310652ab39904bcbc8ab2647932c8c2e0539e64`.

Early work used 24 development prompts with a 32-byte ceiling. It exposed a
preference for very short, high-scoring prefixes. Adjusting how confidence
and supported length trade off lifted the pilot ensemble from 9 to 20 novel
outputs of at least 24 bytes on those same prompts. Raw search had 21.

The main comparison used 64 different 32-byte prompts, one per midpoint
stratum in the first half of the development file. The same prompts, seed
42 for companion WFC, 48-byte ceiling and both scoring controls were used
throughout. The stronger discount was explored after reading these outputs.
Treat that comparison as exploratory. No final test set was used.

- **Novel ≥24** counts whole outputs at least 24 bytes long absent as exact
  contiguous strings anywhere in training. The scan includes spans crossing
  read boundaries. A previously unseen splice can still be nonsense.
- **Repeated 4** counts four-byte windows seen earlier in that same output.
  **Shared 16** counts rows sharing any exact 16-byte window with another
  output in that arm. Neither measure detects a paraphrase.
- **Supported 8** counts output bytes whose preceding seven bytes and current
  byte occur together in the second half of development. This includes the
  seam with the prompt. It measures local familiarity.
- **Prefix** sums exact matching initial bytes against one recorded continuation.
  Alternative valid answers may score zero. All reference diagnostics are
  computed after generation.

## The companion graph

| Arm | Bytes | Novel ≥24 | Repeated 4 | Shared 16 | Supported 8 | Prefix |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| Raw counts | 2,628 | 59/64 | 79/2,436 | 45/64 | 2,187/2,628 | 158 |
| Reinforced counts only | 2,672 | 60/64 | 76/2,480 | 45/64 | 2,234/2,672 | 159 |
| Raw counts + judge in WFC | 2,689 | 61/64 | 46/2,497 | 46/64 | 2,165/2,689 | 150 |
| Both stages | 2,702 | 62/64 | 38/2,510 | 45/64 | 2,225/2,702 | 153 |
| Stronger discount, raw | 2,225 | 49/64 | 130/2,033 | 25/64 | 1,661/2,225 | 156 |
| Stronger discount, both | 2,241 | 52/64 | 43/2,049 | 26/64 | 1,673/2,241 | 160 |

The standard combined arm changed 46 of 64 raw outputs. Median length
rose from 44 to 45 bytes. Within-output repetition fell from 3.24% to 1.51%.
At the same time 938 of 1,746 generated 16-byte windows occurred under
multiple prompts. The stronger discount brought that to 328 of 1,300.
The raw control improved on this measure too, so the search policy deserves
the credit. The stronger discount also lost ten long novel cases and some
independent local support. Both settings remain available for inspection.

All 64 companion graphs stayed **open**. The policy compares supported
lengths using log length, cumulative log support divided by square root of
length and, for ranked arms, log sigmoid of the current judge score. There
is no observed end in an arbitrary unframed window. Sixteen combined outputs
hit the ceiling. The other 48 stopped at a shorter search horizon.

### Actual examples

These are selected fragments from the 64-prompt run. The abrupt endings and
markup are in the outputs. Read each prompt and continuation together.

~~~text
05  Prompt    has also recovered somewhat sinc
    Raw       e the 1960s and 1970s and 197
    Combined  e the 1970s and early [[1990s]] an

10  Prompt    es are more unlikely.  The corre
    Combined  sponding to the [[United States of American
    Strong    spondence between the two countries

14  Prompt    ecause he wanted to avoid confli
    Raw       ct between the two countries i
    Combined  ct between the two countries i

16  Prompt     batteries) along Britain's sout
    Combined  hern California]] and [[Martin Luther Ki

55  Prompt     I am satisfied that there is no
    Combined   longer than the other hand,
~~~

Case 05 illustrates a reduction in repetition. The recorded source mentions
1999. The generated dates are unsupported. The phrase in 14 already appeared
with raw counts. Case 16 completes a word and immediately loses the location.
These examples support local continuity, with substantial topic drift.

## What happens with the existing atlas

Using the [same CLI](themis.md) with `argo`, 64 rows, extent 48,
`--midpoint` and revision `v6-90000000` gives the following comparison.

| Existing Argo policy | Total bytes | Prefix | Supported 8 | Novel whole | Reported complete |
| --- | ---: | ---: | ---: | ---: | ---: |
| Without graph judge | 117 | 41 | 62/117 | 0/64 | 64/64 |
| With frozen Themis | 117 | 54 | 68/117 | 0/64 | 64/64 |

The judge changed 23 outputs. In case 13, after `Los Alamos National Laborator`,
it selected `y ` in place of a space. Ten prompts improved on prefix length
and the other 54 tied. In the earlier 24-prompt comparison, total output
went from 45 bytes to 44 with 16 prefix bytes in both arms. A solver's
completion status alone does not establish a useful reply.

## Calibration, costs and limits

Both profiles used 2,000,000 training bytes, with the same 2,048 automatic
preferences. The frozen pilot check skipped an identical pair. This check
uses the same kinds of corruptions as fitting. Those pilot bytes are part of
the later broad training range.

| Pilot | Nonzero weights | Frozen preference wins | Training time | Adjusted bytes |
| --- | ---: | ---: | ---: | ---: |
| Continuous only | 75/100 | 450/511 | 447.4 s | 22,307,872 |
| Plus 80 framed examples | 100/100 | 453/511 | 459.0 s | 22,335,808 |

The continuous-only judge reached 59 long novel cases and 18 repeated
four-byte windows on the 64 prompts. The extra curriculum increased long
novelty and worsened that repetition measure. A nonzero weight is no proof
that the vote helps. The second profile reproduced byte for byte on Win64.
Its frozen identity is
`53ae54c8ca59e5fcd8952ef4730ff4a51e3d22fdabb424b951d36485df4db843`.

Each 20-bit graph occupied 122,873,776 bytes. The second training run
scored 703,125 windows covering 22,500,000 bytes. All 20,992 pages verified.
Only 227,196,336 of 359,999,980 potential transition hits remained across
four depths. The table replaced 12,457,941 contexts and rejected 41,935,046
context observations. Four-follower limits and lost witnesses on eviction
also matter. These counts describe overlapping transitions, not source
bytes. Replay of the correct history after generation exposed the recorded
next byte in only 2,495 of 3,072 positions. A perfect judge would still
lack the reference choice at the other 577 positions.

The four companion arms took 25.2 seconds together for 64 prompts on one
Win64 run. Page reads totaled 34,316. That figure includes diagnostic replay
and depends on cache state. No peak-memory or CPU-utilization claim is made.

## Next experiment

Keep the prompt set, frozen judge and search budget fixed. Test a wider
follower table against a graph with longer-range links back to the prompt.
Measure candidate coverage first. Then compare on-topic continuations with
equally fluent alternatives attached to the wrong prompt, with a blinded
human review of relevance and unsupported claims. Keep exact novelty, shared
phrases and end evidence separate. A larger raw corpus alone would leave the
current capacity and relevance problems unresolved.
