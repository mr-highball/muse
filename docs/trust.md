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

## Try two configurations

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
learned trust. Ordinary generation, HTTP requests and the browser keep their
existing defaults.

- `--weights` controls learned stopping, the primary Bia instance and cloud
  stopping in that order. The example gives learned stopping weight 1 and
  splits one unit of Bia weight between the two variants. This keeps the
  family's starting influence comparable to a single Bia. Specify weights
  explicitly for matched runs. The defaults are `1,1,1` for training and
  `1,1,0` for prompt and evaluation.
- Each `--bia-variant` supplies initial energy, byte cost, recharge decay
  and a positive weight. Repeat up to 16 times. `--fixed-power` disables
  adaptive population scaling for all Bia instances.
- Match the lookup budget and cloud mode. `--island-budget` defaults to 64
  in all three commands. Changing it can change which evidence is visible
  and which ending wins. The graph checks the model ID and revision. It
  does not enforce experiment settings.
- `eval ROOT REV PREPARED_5M_SLICE OUTPUT_TSV` runs four policies and five
  cloud modes. Only `blend` uses the trust graph and extra variants. Compare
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

At each matching span of the selected path (starting at step 0, `LDepth >= 0`,
including root empty/vacuum replies where `LSpan = ''`), a known following byte
means continue (0) and a true end (`AIsEnd = True` at
`LOffset = Length(AExpected)`) means stop (1). Credit ends at the first
divergence or an unknown boundary.
Providers abstain without penalty when `Confidence <= 0` or when emitting an
epistemic/budget void (`sdVoidNoEvidence`, `sdVoidBudget`). Steps flagged
`BudgetVoid` (and empty-trace `grBudget`/`gbLookup` replies) increment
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

### Equal-weight (`1.0 × 6`) cross-regime specialization

Starting all five stopping winners and Bia at strictly equal `1.0` initial
weight (`AddEqualStoppingEnsemble` in `muse.stop.ensemble.pas`) confirms that
`MTRUST01` specializes organically to the dataset regime without hardcoded
prior bias:

- **Controlled cross-regime suite (`tests/muse.stopstack.lpr`, budgets 64 &
  128):** On framed brief/detail records, `MTRUST01` elevated Vacuum
  (`framed_vac_mult = 1.8221`) while keeping Bia neutral (`framed_bia_mult =
  1.0000`, `8/8` on both hard and soft trust); on unframed prose records,
  `MTRUST01` elevated Bia (`prose_bia_mult = 1.1161`) while keeping Kirchhoff
  neutral (`prose_kir_mult = 1.0000`).
- **90 MB `enwik8` Argo v4 calibration (`enwik9_100m_plus_1m.bin`, `cloud-wfc`,
  256 windows):**
  - `eq6-hard` (`1.0 × 6`): `decisions=40, gaps=0, skipped=216,
    budget_skipped=62, edges=1,245` (`bia=2.2128` `[2.2335..2.3993]`,
    `petri=2.3010` `[2.3440..2.5132]`; the other four providers cleanly
    abstained or quarantined under `CL=1` cloud truncation).
  - `eq6-soft` (`1.0 × 6 --soft-winners`): `decisions=132, gaps=5, skipped=151,
    budget_skipped=0, edges=2,189` (`bia=2.1168` `[1.3955..2.3492]`,
    `petri=1.8572` `[1.9375..2.1865]`).
  - `bia-tandem` baseline: `decisions=160, gaps=0, skipped=149,
    budget_skipped=0, edges=4,288` (`learned=2.3270`, `bia_long=2.4994`,
    `bia_short=1.9114`), matching `49` prefix bytes on `enwik8_val_5m.bin`
    (`brier_cont 0.028370 -> 0.028218`).

See [stopping.md](stopping.md#five-winner-suite-and-90-mb-argo-v4-receipts) for
the full `islands-only` (`matched=54, premature=5`) vs `cloud-wfc` (`CL=1`
`sdVoidBudget` `31/32`) validation breakdown.
