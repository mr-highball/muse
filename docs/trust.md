# Training trust in stop providers

Use the same provider several times when different settings give it genuinely
different opinions. For example, one Bia instance spends most of its energy
on an early span. Another has enough to explore a continuation. A training
driver can learn where each one has been reliable. Both still vote on the
same candidate branches in [WFC](stopping.md).

The [feedback loop](../src/muse.trust.learning.pas) takes inspiration from
[mr-highball/wtf](https://github.com/mr-highball/wtf). A prediction captures
each vote before the driver reveals the answer. A later update can use that
exact decision even when the driver returns the outcomes out of order.

## Calibrating the default

For a fresh local revision, set `$root` and `$rev` to the Argo store and
revision ID. Supply separate framed calibration examples as described below.
Train before publishing the revision. Choose a new revision when replacing
a published graph. The CLI refuses to overwrite an existing destination.

```powershell
$trial = './build/native/3.3.1/x86_64-win64/bin/muse.stoptrial.exe'
$graph = Join-Path $root "revisions/$rev/adaptive-soft-v1.trust"
& $trial learn $root $rev $frames $graph
& $trial prompt $root $rev --prompt-hex 4142
& $trial prompt $root $rev --prompt-hex 4142 --no-trust
```

The default learner uses the same five adaptive Bia configurations, five
boundary providers and Cloud WFC settings as chat. Each new local reader
automatically opens this graph for its exact model and revision. Training
only incorporates prior feedback when given an explicit `--trust` graph.
Chat never writes feedback. `--no-trust` keeps the ensemble active without
calibration. A custom experiment must supply its own graph explicitly.
The file validates model and revision identity, but cannot infer the
arbitration settings used during training. Reserve this filename for the
default profile.

Calibration starts every provider family with the same total share. Multiple
configurations of one family divide that share, so the five Bia settings do
not receive five times the initial influence of Vacuum, Kirchhoff, PID,
Negative Space or Petri. Feedback then changes usefulness through provider and
region trust. Stop and continue observations are balanced as separate classes.
A provider with evidence for only one class remains neutral until the other
class is observed. This prevents abundant continuation decisions from making
an always-continue vote appear reliable. `trustbalance` freezes this behavior.

## Try configured instances

Build the native trial tool and its focused tests from the checkout.

```powershell
./build.ps1 -Win64 -Tests feedback,trustfeed,trustcollapse,trusthistory,truststore
$trial = './build/native/3.3.1/x86_64-win64/bin/muse.stoptrial.exe'
$root = 'E:/muse-data/enwik8/results-004/argo-v61-90m'
$rev = 'v6-90000000'
$data = 'E:/muse-data/trust-verification'
$source = "$data/enwik9_100m_plus_1m.bin"
$graph = "$data/trial-$([guid]::NewGuid()).trust"
$profiles = @(
  '--weights', '1,0,0',
  '--bia-variant', '0.5,1,0.2,0.5',
  '--bia-variant', '1.5,1,0.7,0.5'
)
& $trial learn $root $rev $source $graph @profiles --source --cloud-mode cloud-wfc --prompt-bytes 16 --lookahead 24 --stride 4096 --examples 256
$promptHex = '6D6574726963206F75746572206D656173'
& $trial prompt $root $rev --prompt-hex $promptHex --cloud-mode cloud-wfc @profiles
& $trial prompt $root $rev --prompt-hex $promptHex --cloud-mode cloud-wfc @profiles --trust $graph
```

Replace the paths with a pinned atlas, separate calibration data and a
writable destination. The first prompt uses fixed weights. The second adds
learned trust. These commands explicitly select a different policy.

- `--weights` controls learned stopping, the primary Bia instance and cloud
  stopping in that order. The example gives learned stopping weight 1 and
  splits one unit of Bia weight between the two variants. This keeps the
  family's starting influence comparable to a single Bia. Specify weights
  explicitly for matched runs. Custom variant commands start with `1,1,1`
  for training and `1,1,0` for prompt and evaluation unless overridden.
  With `--equal-ensemble` the default is
  `0,1,0` plus all five boundary providers, six providers in total.
- Each `--bia-variant` supplies initial energy, byte cost, recharge decay
  and a positive weight. Two optional trailing fields override island and
  cloud power together. Repeat up to 16 times. `--fixed-power` disables
  adaptive population scaling for all Bia instances.
- Match the lookup budget and cloud mode. `--island-budget` defaults to 64
  in all three commands. Changing it can change which evidence is visible
  and which ending wins. The graph checks the model ID and revision. It
  does not enforce experiment settings.
- `eval ROOT REV PREPARED_5M_SLICE OUTPUT_TSV` runs four policies and five
  cloud modes by default. Use `--policy` or `--cloud-mode` for a subset and
  `--midpoints` for 31 alternate prompts on the same prepared slice.
  Only `blend` uses the trust graph and extra variants. Compare
  the same rows with and without `--trust`. Read `provider_order` for the
  column order within each selected step of `vote_stop_chance`,
  `vote_confidence`, `applied_trust` and `trust_trials`. The TSV also records
  `island_budget` and the resulting `effective_path`.

## Train from hidden outcomes

Keep three partitions separate. Fit the atlas on one, train trust on a
second, then evaluate on untouched examples. The driver must keep duplicate
content and future evaluation answers out of both learning partitions.

1. **From source streams** use [`LearnModelWithTrust`](../src/muse.trust.feeder.pas)
   with ordered fit and calibration arrays. It drops unselected streams
   before fitting, rejects duplicate selected IDs or stream objects, fits
   the atlas, then calls `FeedTrustSources`. Two copies of the same bytes
   with different identities cannot be detected by this check.
2. **For an existing atlas** use `FeedTrustSources` with a pinned reader
   or `learn ... --source` with a raw byte file. The driver sends only the
   visible window to the predictor. It then checks the continuation and
   one extra byte to distinguish EOF from a cut. It never joins sources.
   Defaults are 32 prompt bytes, 16 lookahead bytes, stride 16 and at most
   100,000 examples. Overlapping windows can reuse bytes across examples.
   Only a real source end can supply a positive stop label, so prefer
   independently framed records for learning when a reply should end.
3. **For known replies** omit `--source` and supply a tab-separated file
   without a header. Each line contains hex prompt, hex expected reply and
   optionally one hex field per earlier history frame. An empty field is
   zero bytes. Each reply has a known end. The following two lines have
   the same prompt and different histories.

```text
54313E	6F6B	425201
54313E	6F6B2B6D6F726521	445480
```

For delayed feedback, keep the reader alive and use the same learner for
prediction and feedback. The following fragment assumes an existing policy
and a driver that supplies a previously hidden answer.

```pascal
LLearner := TTrustLearner.Create(LReader);
try
  LPrediction := LLearner.Predict(LPrompt, LHistory, LOptions, LPolicy);
  LExpected := ReadWithheldReply(LPrediction.Id);
  LLearner.Feedback(LPrediction, LExpected, True);
  LPolicy.Trust := LLearner.Snapshot;
finally
  LLearner.Free;
end;
```

The learner holds up to 64 outstanding receipts. Each accepts feedback
once or can be released with `Discard`. Use `False` for the last argument
when the observation ends at an arbitrary cutoff. A snapshot stays
immutable as further examples arrive. Supply an earlier graph to the
constructor, or use `learn ... NEW_GRAPH --trust PRIOR_GRAPH`, to add
statistics in a new file. CLI training collects votes under a fixed policy
throughout a batch. Inference can only read the published graph.

## How a vote earns influence

At each matching boundary, a known following byte means continue (0) and
a true end means stop (1). Credit ends at the first divergence or unknown
boundary. During training, `TStopTrace.Boundaries` captures the root and the
prefixes reached by the selected path. A terminal branch may use the probe
of its live twin at the same prefix. A configuration earns at most one
score per offset. Boundary voters use the prefix evaluation when available.
A synthetic empty probe cannot supply a label to the transition providers.
Providers abstain without penalty when `Confidence <= 0` or when emitting an
epistemic/budget void (`sdVoidNoEvidence`, `sdVoidBudget`). Steps flagged
`BudgetVoid` (and empty-trace `grBudget` replies for lookup or extent) increment
`TTrustLearner.BudgetSkipped` instead of penalizing providers for lookup caps.
In `smSupported` mode, forced decisions at `Learned in {0, 1}` earn no credit
*unless* a provider actively overrode the step (`Effective <> Learned` or a
nonzero-confidence `sdRequireStop`/`sdForbidStop` hard directive via
`HasHardDirectiveOrOverride`). A frame with no eligible decision counts as
skipped. A gap means that no active voter put more than half its mass on the
correct outcome. Gaps are diagnostic and supply no extra vote.

The [trust graph](../src/muse.trust.pas) stores counts and summed squared
probability errors (Brier loss, rounded to millionths) per provider.
`TrustRegions(AActive, AInputLength, AExcludeClouds)` records global evidence
and up to eight distinct longest direct matches in each of four groups covering
prompt islands, prompt clouds, history islands and history clouds while
stripping PID-flagged `RedundantCloudIds` (via `AExcludeClouds`) so redundant
soft clouds cannot capture regional credit. Generated-only matches are excluded.

- The global mean includes eight neutral observations of loss 0.25.
- For a local edge with `n` trials, the correction is
  `(local_mean - global_mean) × n / (n + 8)`. Ignore a match shorter than
  the edge's minimum observed span. Rank the remaining corrections by
  absolute magnitude times the square root of the matched byte length.
  Use just the strongest correction per provider to limit repeated credit
  for overlapping regions.
- With corrected error `e`, the multiplier is `exp(4 × (0.25 - e))`.
  Missing evidence gives 1. The probability for a branch is the weighted
  mean of active votes with mass `configured weight × confidence × multiplier`.
  WFC still chooses among complete paths. Hard bounds remain in force.

A provider family can implement `IStopConfiguration.ConfigurationKey`.
Custom providers without that interface may pass a stable fourth argument
to `AddStopProvider`. Bia derives its key from its behavior settings.
Registration order and external weight do not change identity. Exact
duplicates are rejected. Different settings keep separate state and
statistics even if they are closely correlated. Family weight allocation
remains the caller's responsibility.

[`SaveTrustGraph` and `OpenTrustGraph`](../src/muse.trust.store.pas) preserve
the immutable `MTRUST01` version 2 wire format unchanged across the five-winner
and Bia ensemble updates. The reader verifies the header and checks pages as
they load, caching four pages of up to 64 edges each. Explicit training
accumulates statistics in memory, capped at 1,048,576 edges. The file stores no
prompts, replies or session IDs.

## Results and limits

| Controlled check | Fixed weights | After feedback |
| --- | --- | --- |
| Two differently configured Bia instances, prompt `A` | `X` | `XY` even with reversed registration order |
| Learned stopping plus Bia, four brief/detail pairs | 3/8 correct endings, 0/4 pairs | 8/8 correct endings, 4/4 pairs |

The [history control](../tests/muse.trusthistory.lpr) used 64 training
frames, an island budget of 128 and no clouds. The atlas already supported
both endings. The trust learner saw `T1>` and `T2>`, then faced `H1>` and
`H2>` with new text and binary suffixes. With history `BR#HELD-A` it
returned `ok` for `H1>`. With `DT#HELD-A` it returned `ok+more!`.
Swapping the labels reversed all eight decisions. This development test
helped refine the span rule. Unrelated histories can still shift through
global or incidental regional evidence.

For a prose comparison, the example above used 1 MiB of enwik9 starting
at offset 100,000,000, outside the 90 MB atlas and the prepared validation
slice. All 256 windows ended before EOF. The tandem run yielded 160
eligible decisions across 107 windows and 4,288 edges. Every eligible
label favored continuation. The 149 skipped windows supplied no evidence.

| Cloud WFC, 32 scored validation prompts | Fixed matched prefix bytes | With trust |
| --- | ---: | ---: |
| Ordinary learned stopping | 45 | — |
| Learned stopping plus default Bia | 48 | 48 |
| Learned stopping plus two Bia variants | 49 | 49 |

For each blend, probabilities changed on 185 of 190 rows (38 prompts
across five cloud modes). No selected output changed. The extra matched
byte came from the configuration choice. A stronger test needs unseen,
independently framed replies with both stop and continue decisions, plus
controls for incidental history matches.

### Learning from the six-provider ensemble

See [the current review](stop-review.md) for the full comparisons and
reproduction commands. On the cloud-enabled paired-history fixture, all
six configurations now receive feedback. The learned multiplier for
Vacuum reached 2.1170 on framed data and Kirchhoff reached 2.6234 on
the continuous-text control. These are weights derived from errors on
the eligible decisions in each training sample. Their size alone cannot
establish an improvement.

The original Round 010 run credited mainly Bia and Petri. It missed
pre-emission votes and used an atlas with inflated obligation counts.
Rebuild that atlas with cloud learner v3.1 and train a fresh trust graph
before comparing it with the updated results.
