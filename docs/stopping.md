# Stop providers and Bia

Each proposed span has two possible outcomes. The reply can end after that
span, or the next lookup can use the original prompt plus the growing reply.
A [stop policy](../src/muse.termination.pas) assigns weight to those outcomes
before WFC selects a path. This preserves competing hypotheses and lets the
next lookup bring new islands or clouds into play.

[Bia](../src/muse.bia.pas) is named for the personification of force in
[Hesiod's *Theogony*, lines 383–385](https://www.uvm.edu/~jbailly/courses/jdhp/texts/hesiodtheogony104.html).
It estimates how much support remains for continuing a particular path.
It is an experimental, configurable heuristic. The learned model still
supplies the bytes and ordinary `Generate` still uses learned stopping.

[Provider trust](trust.md) adds experimental training from withheld answers.
Use repeated `--bia-variant` arguments to run differently configured Bia
providers together. Each has its own energy state and feedback history.

## Try it on a pinned Argo revision

Build with `./build.ps1 -Win64 -Tests grounding,biapower,stopproviders,stopcontext -CompareStopping`.
This also compares six policies on held-out framed histories and a pair of
identical prefixes with different intended endings. It needs no corpus.

For an existing model, set `$root` and `$revision` to your local store and revision.
This example sends the bytes of `metric outer meas` and includes all three providers.

```powershell
$trial = './build/native/3.3.1/x86_64-win64/bin/muse.stoptrial.exe'
$root = 'E:/muse-data/enwik8/results-004/argo-v61-90m'
$revision = 'v6-90000000'
$promptHex = '6D6574726963206F75746572206D656173'
& $trial prompt $root $revision --prompt-hex $promptHex --policy blend --cloud-mode cloud-wfc --weights '1,1,1'
& $trial prompt $root $revision --prompt-hex $promptHex --policy bia --fixed-power
```

- Specify one `--prompt-hex` or `--prompt-file`. Repeat `--history-hex` or
  `--history-file` to supply ordered frames. File arguments preserve arbitrary bytes.
- Policies are `baseline` (ordinary API), `learned`, `bia`, and `blend` (default).
  Blend weights are learned, Bia and cloud in that order. Defaults are
  `1,1,0`. Zero leaves a provider out. Use `0,0,1` for the cloud provider alone.
- Cloud modes are `islands-only` (default), `cloud-hints`, `cloud-scoring`,
  `cloud-wfc` and `cloud-wfc-spatial`. The sequence provider needs scoring
  or collapse to produce a vote. Bia can use active cloud topology in hints mode.
- `--initial-energy`, `--byte-cost`, `--decay`, `--fixed-power` and `--explore`
  also work with `eval`. Prompt mode reads on demand. `--validate` explicitly
  scans the revision first. Evaluation always validates.
- A TSV row records the output as hex. Per-step arrays follow the selected
  path, then `provider_order` within each step for vote and energy columns.
  Providers without Bia details emit zero in Bia-only columns. A depletion
  flag means an active provider voted exhausted. Another provider or learned
  support can still permit continuation. Compare `learned_path`,
  `effective_path`, `terminal_path` and `exploratory_path` to see the choice.

## Native API and lifecycle

Use `muse.termination`, `muse.bia`, `muse.model` and `muse.generation` with a
pinned `TMuseReader`. The caller owns the reader.

```pascal
LPolicy := Default(TStopPolicy);
LPolicy.CaptureTopology := True;
AddStopProvider(LPolicy, LearnedStopProvider, 1.0);
AddStopProvider(LPolicy, BiaProvider(DefaultBiaOptions), 1.0);
AddStopProvider(LPolicy, CloudStopProvider, 0.5);
LOptions := DefaultGenerationOptions;
LOptions.CloudLookup := DefaultCloudLookupLimits;
LReply := GenerateWithStopping(LReader, LPrompt, LHistory, LOptions, LPolicy, LTrace);
if Length(LTrace.Steps) > 0 then
begin
  LReading := BiaReading(LTrace.Steps[0].Votes[1]);
end;
```

[Generation](../src/muse.generation.pas) evaluates each provider once per
candidate, before splitting the terminal and continuing alternatives. They
share the result. Every sibling starts from the same immutable parent, so
rejecting or backtracking over one candidate never spends another's energy.
An empty policy bypasses provider evaluation and topology collection.

- Implement `IStopProvider.Name`, `NeedsTopology` and `Evaluate`. Keep the
  provider reusable. Put branch-local data in a new immutable `IStopState`.
  The root receives a nil parent. Treat input arrays and model evidence as
  read-only. Use `TStopVote.Details` for immutable provider-specific diagnostics.
- `TStopStep` exposes the original prompt, generated prefix, frame history,
  zero-based depth, proposal, cloud signal, atlas counts and optional topology.
  No provider needs a model reader. `TStopTrace.Proposals` counts all offers.
  `Steps` contains the selected path. Enable `CaptureTopology` only when
  inspecting individual island and cloud IDs because it retains extra data.
- Positive finite weights combine votes as the mean stop probability weighted
  by `weight × confidence × trust`. Without a graph or matching evidence,
  trust is 1. Stop probability and confidence lie in [0, 1]. Zero confidence
  abstains. If every provider abstains, the learned stop chance survives.
  Confidence affects relative weight, so a lone nonzero vote has full influence.
  For a span of probability `p` and effective stop chance `s`, the two
  initial path weights are `p × s` and `p × (1 − s)`. WFC still evaluates
  the constraints of the complete path. There is no 50% stop threshold.
- `LearnedStopProvider` returns the proposal's empirical probability.
  `CloudStopProvider` votes for continuation while a matched sequence still
  has members left. Completion of a group supplies no reply-ending vote.
- Default `smSupported` preserves learned probabilities of exactly zero or one.
  Otherwise it can reweight or eliminate either alternative. `smExplore` can
  open an unsupported ending or continuation. Both modes still require an
  available byte proposal, preserve explicit empty outcomes, and obey hard
  constraints and search budgets. The original node keeps its learned evidence.
- `ContinueGraphWithStopping`, `StartContextWithStopping`,
  `ContinueContextWithStopping`, `ContinueContextReferenceWithStopping` and
  `TContextSession.ContinueWithStopping` use the same policy. The selected graph
  persists in the existing snapshot format. State, trace and policy last for
  one call. A new turn can choose a different blend. Fixed-layout `RefineGraph`,
  the service and the browser keep their existing behavior. No trial trains
  or rewrites the model.

## How energy changes

1. **Measure the atlas once.** Argo supplies the pinned revision's existing
   island and cloud counts. The memory reader uses its array lengths. No ID
   enumeration, new manifest or additional payload reads are needed. A reader
   without population metadata returns zero for an unknown count.
2. **Measure the active graph.** [Topology](../src/muse.topology.pas) uses
   already loaded islands, clouds, membership and unmasked relations. Each
   contributing prompt match is weighted by its overlap with original input.
   History and output-only matches cannot create independent energy. A new
   output activation can inherit support over a connected path, multiplied
   by link reliability and 0.75 at each hop. The strongest path wins.
3. **Credit new evidence.** For each kind and ID, compare current power with
   the strongest value already credited on this branch. Credit only positive
   improvements. The defaults inspect the strongest 256 items per step and
   track at most 4,096 identities. Repeated loops cannot keep paying the same
   credit. Topology itself is bounded at 4,096 items, 65,536 edges and 131,072
   edge inspections. Limited evidence reduces confidence to 0.25. An empty
   topology abstains.
4. **Spend energy.** Start with 0.5 units. Add at most 8 units of new credit
   multiplied by `0.65 ^ depth`. Spend one unit per output byte, including NUL.
   Clamp the balance at zero. A depleted balance votes to stop with probability
   one. With energy left, the default stop chance is `0.02 + 0.35 × cost / available`.

With adaptive power enabled, each kind uses its own population `n`.
The byte alphabet supplies a neutral reference of 256. The logarithmic
curve is a tunable design assumption for this experiment, independent of
the number of payloads cached or the lookup budget.

```text
scale(n) = 0.5 + 8 / (8 + log2(n))       for n > 0
scale(0) = 1                             unknown or empty
power    = kind_weight × scale × grounding × reliability × proximity
           × (0.25 + 0.75 × density)
recharge = min(8, sum of positive improvements) × 0.65 ^ depth
```

| Population of one kind | Per-activation multiplier |
| ---: | ---: |
| 1 | 1.500 |
| 16 | 1.167 |
| 256 | 1.000 |
| 65,536 | 0.833 |

The default weights are 1 for islands and 2 for clouds. Scaling happens
before ranking and saturation. Total recharge may still hit the same cap.
Set `TBiaOptions.Adaptive := False` or pass `--fixed-power` to use 1 for
both multipliers. A newly pinned revision picks up its own counts.

Density uses distinct neighbors divided by the number of other items in
the connected component. Reliability averages observed edge strengths.
Placed indirect items use `1 / (1 + distance / 1000000)` from the 3D
centroid of directly grounded positions. Missing geometry is neutral.

Over arbitrarily many steps the recharge sum is bounded by
`8 / (1 - 0.65)`, about 22.86 units. This bounds the available credit.
A multi-byte span can overspend it, supported mode can require a continuation
and a blend can outvote depletion. The generator's byte, round and search
limits remain the hard guards.

## Evidence and limits

In `stopproviders`, the prompt `A` opens the same candidates on both runs.
With fixed power and a controlled cost, disabling further recharge selects
`BC`. Looking up `AB` reveals another connected island, credits 0.2285 units
and selects `BCD`. Keeping the active graph constant while adding 1,000
unrelated islands reduces adaptive recharge. Fixed power is invariant.

On the framed-history test, learned, Bia and the supported blends tie at
12/12 whole replies with balanced training and 11/12 under skew. Exploratory
Bia alone overruns four balanced cases and five skewed cases. On the harder
shared-prefix pair, the learned provider returns `ok` for both histories.
Supported Bia and the blend return `ok+more!` for both. Each gets one of
the two cases right. Energy changes the preference, but the graph still
lacks a discriminating history-conditioned end event.

### 90 MB validation experiment

Run on the prepared 5,000,000-byte validation slice only. `eval` verifies
its size and digest. The 32 referenced prompts each span 16 bytes. The
reference window is 24 bytes except the final one-byte window. Six free
prompts contribute to read counts only. One file has 760 data rows from
four policies, five cloud modes and 38 prompts. Use a fresh output path.

```powershell
$slice = 'E:/muse-data/enwik8/slices/enwik8_val_5m.bin'
$out = 'E:/muse-data/bia-verification'
New-Item -ItemType Directory -Path $out -Force | Out-Null
& $trial eval $root $revision $slice "$out/adaptive-supported.tsv"
& $trial eval $root $revision $slice "$out/fixed-supported.tsv" --fixed-power
& $trial eval $root $revision $slice "$out/adaptive-explore.tsv" --explore
& $trial eval $root $revision $slice "$out/fixed-explore.tsv" --fixed-power --explore
```

The Win64 reader reported 36,059 islands and 536 clouds (0.845751× and
0.968766× respectively). With the same 64-island lookup limit, the learned
provider reproduced the baseline output, completion status, budget, rounds
and island/cloud read counts in all 190 rows of each run. Every referenced
case below reported a lookup limit. The table shows supported mode with
the default 1:1 learned/Bia blend where indicated.

| Cloud mode and policy | ≥1 byte | ≥2 bytes | Matched prefix bytes | Short exact prefixes | Better / worse vs baseline |
| --- | ---: | ---: | ---: | ---: | ---: |
| Baseline in either mode | 17 | 9 | 45 | 14 | — |
| Islands only, fixed Bia | 18 | 10 | 49 | 13 | 2 / 3 |
| Islands only, adaptive Bia | 19 | 11 | 50 | 14 | 3 / 4 |
| Islands only, fixed blend | 19 | 10 | 50 | 15 | 2 / 0 |
| Islands only, adaptive blend | 18 | 10 | 48 | 16 | 1 / 1 |
| Cloud WFC, fixed Bia | 19 | 6 | 40 | 17 | 3 / 6 |
| Cloud WFC, adaptive Bia | 19 | 7 | 43 | 16 | 3 / 6 |
| Cloud WFC, fixed blend | 18 | 10 | 47 | 15 | 1 / 0 |
| Cloud WFC, adaptive blend | 18 | 9 | 48 | 14 | 1 / 1 |

A short exact prefix is a nonempty completed output matching the reference
up to its own length and ending before the reference window. This is a proxy.
The prose windows have no annotated answer boundaries. Better and worse count
prompts with a larger or smaller prefix match. For each prompt the prefix
score ends at the first differing byte or the end of either string. Sum
those lengths over 32 prompts. The maximum here is 745 bytes. Extra bytes
after an error have no effect on this score. In exploratory mode, adaptive
Bia matched 44 bytes on islands and 41 with cloud WFC. The adaptive blend
matched 47 and 48 respectively.

For example, after `d.\n#Character ge` the reference starts with `neration`.
Islands-only Bia changed the baseline `o` to `nera` and gained four bytes.
After `en in crystals c` it shortened the correct `on` to `o`. In aggregate,
adaptive Bia changed 19 outputs on islands alone and 21 with cloud WFC.
These few prompts cannot establish general stopping accuracy.

In the islands-only adaptive blend on that first example (row 12), the
balance after each byte of `nera` was 2.414, 1.564, 0.596 and 0. At the
last byte Bia voted 1 with confidence 0.25 due to limited lookup. The
learned vote was 0.004699 at confidence 1. Equal configured weights gave
`(0.004699 + 0.25 × 1) / 1.25 = 0.203759` effective stop probability.
The selected path ended there. Both `nera` and `neral` earn four matching
bytes against `neration`. Only the former counts as a short exact prefix.

Across 38 prompts, islands-only baseline and adaptive Bia read 16,658,010
and 12,621,505 payload bytes respectively. With cloud WFC they read
21,395,137 and 17,953,244 bytes. Different paths change total work.
Topology measurement itself reads only the current activation. No reserved
holdout data or new training was used for this comparison.
