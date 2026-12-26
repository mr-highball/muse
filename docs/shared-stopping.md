<!--
Copyright (c) 2026 mr-highball
SPDX-License-Identifier: LicenseRef-Muse-NC-1.0
Muse - noncommercial research and use with attribution.
Commercial use requires written permission. See LICENSE and NOTICE.md.
-->

# Shared stopping for Argo and Themis

The six families start with one unit of influence each. There are ten
instances. The five Bia levels share a family budget and learn separately.
An instance can affect a decision only with evidence. A silent provider
changes neither the vote nor the denominator. Hard policy experiments remain
available outside this default soft path.

[Katoptron](katoptron.md) replays proposed edits with the same policy on a
fresh lineage. Its inspection allowance uses Bia's energy arithmetic and
a separate balance. Reading the same trace again earns no extra credit.
Only the selected path's stopping trace leaves the engine.

## From one byte to a decision

1. The parent graph supplies branch state. The candidate emission charges
   Bia once and advances the branch. Siblings inherit the same parent.
2. At the resulting prefix the pinned Argo reader supplies evidence from
   active islands and clouds. Each applicable boundary vote replaces the
   same instance's earlier vote. A missing vote leaves an eligible transition
   prediction in place. Discard the probe's child state and its placeholder
   end probability.
3. The shared estimate includes one unit of prior probability. Argo uses the
   learned edge rate. Themis uses 0.5 because an open proposal has no authored
   ending. Add each eligible stop probability weighted by its configuration's
   family share, confidence and learned trust. Divide by total participating
   weight including the prior. Supported Argo probabilities of 0 and 1 stay
   fixed. Soft votes leave both alternatives available. Negative Space
   cannot delete a proposed byte in this policy.
4. Argo redistributes the unranked mass of a matched live and terminal pair
   and restores the independent rank rewards. A second observation cannot
   create a duplicate synthetic terminal. The cap of eight covers only extra
   probes of a potential early winner. Ordinary expansion still evaluates
   boundaries. Set `MaxSoftBoundaryProbes` to 0 for no rescues or -1 for
   unlimited rescues.
5. Themis evaluates retained beam branches. A parent's continuation share
   influences its children. The frontier's expected stop share influences
   preferred depth, and each terminal share enters the WFC path weights.
   Even odds leave the length preference unchanged. A selected horizon
   still represents an open segment. It carries `grBudget` and can be reused
   in the next turn. The search can examine the entire requested horizon
   even when the selected output is short.

The Themis evidence projection grows with the square root of the resolved
probe, island and link allowances, capped by each requested limit. Forward
siblings share cloud work. Each reflection pass has a separate bounded
match over the winning path. [Adaptive search](katoptron.md#adaptive-search)
uses the pinned atlas to set those allowances. The graph selector receives the pinned reader, stop policy
and trace through the updated native `IMuseContextGenerator` interface.
Recompile external implementations. The HTTP and saved graph formats stay
unchanged. Low-level `ContinueThemis` can still run without Argo as a control.

## Calibration

Global and regional trust use separate stop and continue squared errors.
For a provider with both classes, use their unweighted mean and shrink the
result toward 0.25 by the factor `min(nStop, nContinue) / (min(nStop, nContinue) + 8)`.
Regional estimates shrink toward the global value. One matching region
can adjust global error. The multiplier is `exp(4 × (0.25 − error))`.
An instance with only one observed class stays at 1. Aggregate-only legacy
graphs still use their original estimator. Fit a new graph for a balanced
start.

Score only actual observations along the correctly predicted prefix.
A correctly emitted byte can calibrate a provider even when Argo could
only choose one outcome. This matters on open Themis paths. A synthetic
empty probe gives no free Bia trial. Truncation, divergence and search
limits supply no invented end labels. Inference never writes feedback.

### Wiki development fit

The frozen wiki-02 Themis judge and 90,000,000-byte training prefix stayed
unchanged. The trust fit used 256 censored interior windows and 240 frames
from **ten** training pages. Each page supplied a 32-byte prompt preceding
each of the last 1 through 24 bytes up to and including `</page>`.
There are 210 distinct prompt and answer pairs and just 24 distinct target
suffixes. The endpoint labels are highly correlated. The page marker is
used only to prepare supervision.

| Instance | Start energy | Recharge retention | First exhaustion, fixed fixture | Continue trials | Stop trials | Global trust |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| Bia low | 0.5 | 0.20 | 2 | 539 | 10 | 0.6552 |
| Bia medium-low | 1.5 | 0.70 | 3 | 539 | 10 | 0.6527 |
| Bia medium | 4 | 0.82 | 5 | 539 | 10 | 0.6422 |
| Bia medium-high | 12 | 0.92 | 13 | 539 | 10 | 0.6236 |
| Bia high | 48 | 0.98 | 49 | 539 | 10 | 0.6075 |
| Vacuum | — | — | — | 1 | 0 | 1 |
| Kirchhoff | — | — | — | 962 | 10 | 0.5738 |
| PID | — | — | — | 0 | 0 | 1 |
| Negative Space | — | — | — | 964 | 10 | 0.5738 |
| Petri | — | — | — | 238 | 0 | 1 |

All levels spend one unit per byte. The [fixed topology test](../tests/muse.boundaryvotes.lpr)
uses one active island. The exhaustion column is one-based. Actual output
length depends on activation, recharge, competing evidence and WFC.
The fit contains 21,063 edges. Its ten observed endings provide weak
evidence about any other kind of boundary. This fit used Argo predictions.
Themis consumes the same calibration. Measuring calibration directly on
the paths retained by Themis is an open experiment.

## Run the checks

Use a prepared 90 MB train file, a separate 5 MB development file and a
matching local atlas. The framed training TSV contains two hex fields
separated by a tab. Use new output paths. The original revision stays
unchanged. The last 5 MB of enwik8 remain sealed.

```powershell
./build.ps1 -Win64 -Tests boundaryvotes,twinrebase,trustbalance,themisgraph,stopdefaults
$bin = 'build/native/3.3.1/x86_64-win64/bin'
& "$bin/muse.stoptrial.exe" learn $atlas $revision $train $interior --source --cloud-mode cloud-wfc --prompt-bytes 32 --lookahead 24 --stride 351562 --examples 256
& "$bin/muse.stoptrial.exe" learn $atlas $revision $frames $fit --trust $interior --cloud-mode cloud-wfc --max-rounds 24
& "$bin/muse.boundarytrial.exe" $atlas $revision $dev $report --trust $fit --samples 12
& "$bin/muse.themisbench.exe" joint "$base.profile" "$base.graph" $dev 8 256 $pairs "$base.links" $atlas $revision $fit --midpoint --prompt=256
```

The [service binding](service.md) can pin this private fit with
`--themis-trust`. Omitting that flag uses the matching revision's graph.
Use the [provider registry](stopping.md#default-policy-and-provider-registry)
to create other policies in Pascal.

## What changed on the development slice

On 12 Argo prompts, removing Bia changed two selected outputs. Removing
Negative Space changed two and removing Kirchhoff changed one. These counts
overlap. The other three families had no active votes on the selected paths.
All five boundary families changed the odds separately in controlled
fixtures. The cap of eight used two rescue probes across 12 prompts and
matched unlimited rescue. Zero rescue shortened total output from 20 to 17
bytes. Median latency rose from 141 ms with the legacy two-instance policy
to 203 ms with the new default. Both used the same supplied fit. The
legacy policy matched six prefix bytes and the default matched five.

On the separate standard Argo check with 31 referenced prompts, neutral
and fitted trust both matched 29 prefix bytes, including 10 first-byte
hits and seven two-byte hits. Both recorded six premature stops.
These checks establish influence and expose the remaining evidence gaps.
They cannot establish general conversational quality.

### Joint Themis comparison

Both horizons use the same eight 256-byte development prompts at fixed
midpoints and seed 42. The four arms share the judge, proposal graph and
prompt index. The linked control omits
stopping. Equal uses neutral trust. Pinned uses the previously published
revision graph. Calibrated uses the new external fit. Timings include
evidence lookup on this machine and are sensitive to cache state and
concurrent work.

| Horizon | Policy | Mean output bytes | Prefix bytes matched, sum | Changed vs equal | Median ms | Fused branches |
| ---: | --- | ---: | ---: | ---: | ---: | ---: |
| 48 | linked | 46.25 | 24 | 7/8 | 835.5 | 0 |
| 48 | equal | 42.25 | 26 | 0/8 | 1351.5 | 1095 |
| 48 | pinned | 39.38 | 25 | 4/8 | 1328.5 | 1093 |
| 48 | calibrated | 43.63 | 26 | 2/8 | 1367 | 1095 |
| 256 | linked | 160.75 | 26 | 8/8 | 3422 | 0 |
| 256 | equal | 114.50 | 26 | 0/8 | 4883 | 3919 |
| 256 | pinned | 99.13 | 26 | 5/8 | 4977 | 3921 |
| 256 | calibrated | 102.50 | 26 | 3/8 | 4906 | 3930 |

At 256 the calibrated policy changed all eight outputs versus linked alone.
The learned multipliers changed three of the eight versus equal trust.
The repeated four-byte window rate fell from 66/1,262 to 27/796 versus
linked alone. Independent four-byte support stayed close at 1,211/1,262 and
763/796. All paths stayed open. The extra work and shorter replies are real
tradeoffs. Neither a cleaner surface nor lower repetition establishes
coherence. The next priority is diverse independent framed supervision
and tracking proposals lost before a provider has evidence to vote.
