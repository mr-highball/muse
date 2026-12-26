# Stop providers and Bia

See [shared stopping](shared-stopping.md) for the current policy, calibration
and results. The [six-provider review](stop-review.md) records the earlier
note and prose experiments.

Each proposed span has two possible outcomes. The reply can end after that
span, or the next lookup can use the original prompt plus the growing reply.
A [stop policy](../src/muse.termination.pas) assigns weight to those outcomes
before WFC selects a path. This preserves competing hypotheses and lets the
next lookup bring new islands or clouds into play.

[Bia](../src/muse.bia.pas) is named for the personification of force in
[Hesiod's *Theogony*, lines 383–385](https://www.uvm.edu/~jbailly/courses/jdhp/texts/hesiodtheogony104.html).
It estimates how much support remains for continuing a particular path.
It is an experimental, configurable heuristic. The learned model supplies
candidate bytes and terminal evidence to the same WFC search.

[Provider trust](trust.md) adds experimental training from withheld answers.
Use repeated `--bia-variant` arguments to run differently configured Bia
providers together. Each has its own energy state and feedback history.

## Default policy and provider registry

`DefaultGenerationOptions` enables Cloud WFC with 64 islands, 32 clouds,
scoring and collapse. `DefaultStoppingPolicy` uses soft votes from Vacuum,
Kirchhoff, PID, Negative Space and Petri, each starting with one family share.
Five adaptive Bia instances split Bia's one family share equally. Their low,
medium-low, medium, medium-high and high settings use initial energies of 0.5,
1.5, 4, 12 and 48, byte cost 1, and recharge decays of 0.2, 0.7, 0.82, 0.92
and 0.98. Each receives independent feedback. Adding another configuration
within a family divides that family's starting share instead of increasing
its total influence. Exact learned probabilities of zero
and one remain binding in supported mode.

`DefaultGenerationPolicy` attaches [revision-specific calibration](trust.md#calibrating-the-default).
The shared mixer keeps the emitted link's empirical rate as one prior unit,
including after fitting. An open Themis path starts with an even prior.
The older support-count fallback applies only to legacy policies.

Each provider unit registers a metaclass in its Pascal `initialization`
section. Link the unit in a program or in `muse.stop.ensemble` to include
its family in the process-wide `StopProviders` registry. Registration and
enumeration construct no providers. Calibrated policies select by stable
family names so a newly linked class cannot silently alter a trained blend.
The original `learned` and `cloud` families are available for custom policies.

```pascal
LPolicy := Default(TStopPolicy);
LPolicy.AllowSoftDirectives := True;
LPolicy.SharedBoundaries := True;
LPolicy.UseLearnedPrior := True;
LPolicy.SoftByteSuppression := True;
LPolicy.MaxSoftBoundaryProbes := 8;
LBiaClass := TBiaProviderClass(StopProviders.Require('bia'));
LOptions := DefaultBiaOptions;
LOptions.InitialEnergy := 0.5;
AddStopProvider(LPolicy, LBiaClass.Create(LOptions), 0.5);
LOptions.InitialEnergy := 1.5;
AddStopProvider(LPolicy, LBiaClass.Create(LOptions), 0.5);
AddStopProvider(LPolicy, StopProviders.Instantiate('vacuum'));
```

For a new class derive from `TStopProviderBase`. Override `Family`,
`NeedsTopology` and `Evaluate`, and override the parameterless virtual
constructor if defaults are needed. Call
`StopProviders.RegisterProvider(TMyProvider)` during unit initialization.
Configuration-specific identities use `IStopConfiguration`. Duplicate
family registration and duplicate identities within a policy are rejected.
See [the test provider](../tests/fixtures/muse.lazyprovider.pas) and
[the registry test](../tests/muse.stopdefaults.lpr).

## Try it on a pinned Argo revision

Build with `./build.ps1 -Win64 -Tests grounding,biapower,stopproviders,stopcontext,stopstack -CompareStopping`.
This also compares six policies on held-out framed histories, verifies the
five-winner stack (`stopstack`) and checks identical prefixes with different
intended endings. It needs no corpus.

For an existing model, set `$root` and `$revision` to your local store and revision.
These examples send the bytes of `metric outer meas` to different policies.

```powershell
$trial = './build/native/3.3.1/x86_64-win64/bin/muse.stoptrial.exe'
$root = 'E:/muse-data/enwik8/results-004/argo-v61-90m'
$revision = 'v6-90000000'
$promptHex = '6D6574726963206F75746572206D656173'
& $trial providers
& $trial prompt $root $revision --prompt-hex $promptHex
& $trial prompt $root $revision --prompt-hex $promptHex --provider bia --provider vacuum
& $trial prompt $root $revision --prompt-hex $promptHex --policy blend --cloud-mode cloud-wfc --weights '1,1,1'
& $trial prompt $root $revision --prompt-hex $promptHex --policy bia --fixed-power
```

- Specify one `--prompt-hex` or `--prompt-file`. Repeat `--history-hex` or
  `--history-file` to supply ordered frames. File arguments preserve arbitrary bytes.
- Policies are `baseline` (provider-free), `learned`, `bia`, and `blend` (default).
  Use repeated `--provider FAMILY` for a custom list or `--bia-variant`
  for configured instances. Explicit `--weights` are learned, Bia and cloud,
  in that order. Zero leaves a provider out.
- Cloud modes are `islands-only`, `cloud-hints`, `cloud-scoring`,
  `cloud-wfc` and `cloud-wfc-spatial`. The sequence provider needs scoring
  or collapse to produce a vote. Bia can use active cloud topology in hints mode.
  Default prompts and learning use `cloud-wfc`. Explicit compositions retain
  `islands-only` unless overridden. Evaluation still sweeps all modes unless filtered.
- `--initial-energy`, `--byte-cost`, `--decay`, `--fixed-power` and `--explore`
  also work with `eval`. Prompt mode reads on demand. `--validate` explicitly
  scans the revision first. Evaluation always validates.
- Five-winner and ensemble flags work across `prompt`, `eval` and `learn`:
  `--vacuum`, `--kirchhoff`, `--pid`, `--negspace`, `--petri`, `--all-winners`,
  `--equal-ensemble` (registers all five winners plus Bia at equal `1.0`
  starting weight, six in total by default), `--winner-weights`
  (comma-separated weights in `vacuum,kirchhoff,pid,negspace,petri` order),
  `--soft-winners` (sets `TStopPolicy.AllowSoftDirectives := True`), and
  `--bia-kirchhoff` (enables `TBiaOptions.UseKirchhoffObservability`).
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

With shared boundaries enabled, Argo evaluates the applicable prefix evidence
after emission and rebases the existing live/terminal twin weights without
changing their total probability mass. Themis uses the same arbitration while
ranking retained output graphs. Boundary providers replace their earlier vote
at that boundary, and abstentions contribute nothing. Soft Negative Space
evidence changes the terminal/live odds without deleting a candidate byte.
The default bounds additional Argo rescue probes at eight per prompt. See the
[shared stopping path](shared-stopping.md) and its focused
`boundaryvotes`, `twinrebase` and `themisgraph` tests.

- Implement `IStopProvider.Name`, `NeedsTopology` and `Evaluate`. Keep the
  provider reusable. Put branch-local data in a new immutable `IStopState`.
  The root receives a nil parent. Treat input arrays and model evidence as
  read-only. Use `TStopVote.Details` for immutable provider-specific diagnostics.
- Implement `IStopBoundaryProvider` to request evaluation at the prefix
  before emission. Implement `IStopPrefixFluxProvider` to retain prefix
  flux during transition evaluation. A family name or topology request
  alone confers neither capability.
- `TStopStep` exposes the original prompt, generated prefix, frame history,
  zero-based depth, proposal, cloud signal, atlas counts and optional topology.
  No provider needs a model reader. `TStopTrace.Proposals` counts all offers.
  `Steps` contains the selected path. Enable `CaptureTopology` only when
  inspecting individual island and cloud IDs because it retains extra data.
- Positive finite weights combine votes as the mean stop probability weighted
  by `configuration share × confidence × trust` alongside the prior in the
  shared path. The shares within each family sum to one. Without a graph or
  matching evidence, trust is 1. Stop probability and confidence lie in
  [0, 1]. Zero confidence abstains. If every provider abstains, the learned
  stop chance survives. A lone vote has full influence only without a prior.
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
  one call. A new turn can choose a different blend. Fixed-layout `RefineGraph`
  keeps its existing behavior. The service and browser select the same native
  policy, including for a bound Themis generator. No trial trains or rewrites
  the model.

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

## Five-winner stopping stack and Argo v4

Five specialized providers complement Bia under one `TStopPolicy` contract.

1. **#1 Vacuum ([`muse.stop.vacuum.pas`](../src/muse.stop.vacuum.pas)):**
   Evaluates explicit out-of-band `tkVacuum` cloud/history endings and root
   empty completions (`t >= 0`), resolving `BR -> ok` vs `DT -> ok+more!`.
2. **#2 Kirchhoff ([`muse.stop.kirchhoff.pas`](../src/muse.stop.kirchhoff.pas)):**
   Checks exact `InFlux = OutFlux + SinkFlux + LeakFlux` conservation against
   read-time `UnloadedOutFlux = OutFlux - SourceLoadedSupportSum` and
   `StartGlueFlux` fragment quarantine (`FDict^.Stop` heuristic cuts stay in
   `LeakFlux`, never `SinkFlux`).
3. **#3 PID ([`muse.stop.pid.pas`](../src/muse.stop.pid.pas)):**
   Runs `O(1)` integer Williams-Beer Partial Information Decomposition
   (`Red`/`Unq`/`Syn`) over additive 16-byte contingencies (plus native
   `(Cue, Given)` island links), flagging redundant soft clouds via
   `RedundantCloudIds` (`skew93 Q5:`) and promoting high-`Syn` pairs
   (`PairedHeaders`).
4. **#4 NegSpace ([`muse.stop.negspace.pas`](../src/muse.stop.negspace.pas)):**
   Uses a 40-byte `OR`/`+` 256-bit `TNegativeSpaceMask` monoid for
   coupon-collector-gated Differential Byte Suppression (`SuppressedBytes`)
   and high-diversity stop prohibition (`Eof = 0`, `PopCount >= 2`).
5. **#5 Petri ([`muse.stop.petri.pas`](../src/muse.stop.petri.pas)):**
   Tracks dynamic `<= 31` precision-gated (`>= 95%`, `M05-07`/`M05-08`)
   depth-3 obligations plus accepting sink `p_accept` in a per-path `UInt64`,
   separating accepting closure, cap/missing deadlock and T-invariant livelock.

Opt-in `TBiaOptions.UseKirchhoffObservability` (`--bia-kirchhoff`) lets Bia
scale its confidence using Kirchhoff's live observability reading instead of a
flat limited-lookup penalty.
[`muse.stop.ensemble.pas`](../src/muse.stop.ensemble.pas) exposes
`AddAllWinnerProviders`, `AddWinnerProvidersWithWeights`, and
`AddEqualStoppingEnsemble` (`1.0` initial weight across all five winners and
Bia, plus optional `LearnedStopProvider`) so [`MTRUST01`](trust.md) shifts
dataset preference organically from a strictly balanced starting point.

### Epistemic directives and 4-phase WFC collapse

Each vote carries a discrete `TStopDirective`:

- `sdSoft` — weighted probability vote blended by `weight × confidence × trust`.
- `sdRequireStop` / `sdForbidStop` — hard site-wide terminal lock or veto.
- `sdVoidNoEvidence` / `sdVoidBudget` — explicit OOD absence (`grNoEvidence`)
  or cap-induced observability gap (`grBudget`, `gbLookup`), never conflated
  with a learned ending.
- `sdConflict` — simultaneous incompatible hard directives (`grContradiction`).

With `--hard-winners` in `smSupported` mode, validated hard
directives and void vetoes apply site-wide in `CollapsePaths`'s 4-phase Z-axis
(`{CEnd_Vacuum, CLive, CStop_Observed, CUnknown_Void}` inside
[`muse.internal.collapse.pas`](../src/internal/muse.internal.collapse.pas)),
and `Available()` keeps non-root empty/backoff handling active only under
an active policy. The default ensemble uses
`TStopPolicy.AllowSoftDirectives := True` to convert hard directives into
weighted soft votes. Use `--soft-winners` for this behavior on an explicit blend.

### Backward-readable Argo v4 persistence

[`argo.store.pas`](../src/argo.store.pas) adds `ArgoIslandV4FormatVersion = 4`
and `ArgoCloudV4FormatVersion = 4` inline inside existing island and `ARGOCLD1`
packs plus an optional manifest tail storing `(RevTotalStop, RevTotalCont)`.
All persisted fields are strictly additive (`+` or `OR`) for bit-exact
`smIncremental = smRebuild`, verified fail-closed by `FullValidation` with
**0 extra cold seeks**, **0 B warm replay**, and **100% Argo v2/v3 backward
compatibility**.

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

### Five-winner suite and 90 MB Argo v4 receipts

These are historical Round 010 results on the original v4 atlas at
`8992fe0`. The [Round 011 review](stop-review.md) corrects the cause of
the budget failures and reports a fresh fit.

Clean Win64 (`784.9 s`) and Win32 (`877.7 s`) rebuilds with
`-CompareStopping -CompileScaleProbes` passed the native checks (including
[`tests/muse.stopstack.lpr`](../tests/muse.stopstack.lpr), bit-identical
`PARITY_HASH=434144487E5F4720`) plus all **5** opt-in suites (preserving
`muse.transforms` 1,400-row SHA-256
`88C01542E168FD08D6DBDA12016F77CFA47C593C0EE6803E14448AE7997F44B7`) with zero
new warnings or notes.

- **`muse.stopstack` highlights:** Legacy v2/v3 read (`warm_bytes=0`), v4 wire
  tamper rejection (`10/10` writer, `2/2` disk), `smIncremental == smRebuild`
  (`manifest=cf168394...`), S4 S-Box invariance (`16/16` bijections), `S1-EOF`
  (`ok_vac_links=146`, `12/12`, `6/6` causal mask/disable flip+restore),
  `skew93` (`11/12 -> 12/12`), `PairedHeaders` (`0/8 -> 8/8` original &
  reversed), G01 `Sky?b` backoff cure (`blue`) + start-glue quarantine, OOD
  `grNoEvidence` vs root-empty `grComplete`, Petri depth `1..3` / livelock
  `grRepeated`, cap truncation `grBudget` (`budget_skipped=1`) vs dominant hub
  `grComplete`, and `6/6` equal-weight (`1.0 × 6`) ablations.
- **90 MB `enwik8` Argo v4 atlas (`[0, 90M)` SHA-256 `f8978bd9...`, zero reads
  of sealed `[95M, 100M)`):** `36,059` islands, `65,536` links, `543` clouds,
  `28,110` cloud links, `revStopCount=6` vs `revContCount=429,390,645`
  (`10,006,042` heuristic cuts quarantined out of `SinkFlux`); total disk
  `16,391,842 B` (`+5,179,590 B` / `+4.94 MiB` vs v3), `FullValidation 562 ms`
  (vs v3 `938 ms`), and `0 B` warm island/cloud replay.

Evaluated strictly on `enwik8_val_5m.bin` (`16b8b889...`, 32 scored prompts,
budget 64, `0` `grContradiction` across every arm, `0/64` Win64/Win32 diffs):

| Mode and arm | 1st / >=2B | Matched B | Premature | Overruns | Complete / Budget |
| --- | ---: | ---: | ---: | ---: | ---: |
| `islands-only` baseline (v4 ordinary) | `17 / 9` | 45 | 14 | 1 | `32 / 0` |
| `islands-only` `1.0×6` hard (fixed/+trust) | `19 / 12` | **54** (`+9`) | **5** (`-9`) | 1 | `32 / 0` |
| `islands-only` `1.0×6` soft (fixed/+trust) | `19 / 11` | **50** (`+5`) | 14 | 1 | `32 / 0` |
| `cloud-wfc` baseline (v4 ordinary) | `17 / 9` | 45 | 14 | 1 | `32 / 0` |
| `cloud-wfc` `bia-tandem` (fixed/+trust) | `18 / 10` | 49 | 14 | 1 | `32 / 0` |
| `cloud-wfc` `1.0×6` hard (fixed/+trust) | — | 5 | 0 | 1 | `1 / 31` |
| `cloud-wfc` `1.0×6` soft (fixed/+trust) | `19 / 8` | 44 | 16 | 1 | `32 / 0` |

The islands-only result held up on the refit. The cloud cap was a poor
diagnostic on its own. The original run included Petri slot exhaustion
from incorrectly learned obligations. Raising the cap to 128 left the
old atlas at five matched bytes.
