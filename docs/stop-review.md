# Six-provider review and training runs

Muse can combine Bia, Vacuum, Kirchhoff, PID, Negative Space and Petri in
one WFC search. The optional second Bia instance has its own state and trust
key. Splitting the family's weight evenly keeps its starting total at 1.
These measurements predate the [default ensemble](stopping.md#default-policy-and-provider-registry).
“Ordinary” below refers to the original provider-free baseline. The default
now uses the adaptive soft profile from the prose comparison. The controlled
notes used a separate fixed-power configuration.

## What the review fixed

On the original 90 MB atlas, 31 of 32 Cloud WFC replies hit a budget at
64 islands and 32 clouds. On the first prompt, a trace showed Petri filling
all 31 slots before generating a byte. Kirchhoff cast a soft vote there.
Raising the cloud limit to 128 left the original atlas at five matched bytes.

The obligation learner had used an approximate Space-Saving counter as
confirmed support. When a slot changed hands, its new target inherited the
previous target's hits. Cloud learner v3.1 uses the estimate only to decide
which candidates stay in the table. The support used for validation starts
over on replacement. In [the rotating follower test](../tests/muse.stopcounts.lpr),
the old learner admitted eight false hard obligations. The corrected learner
admitted zero. Refit older models to replace those relationships.

The new fit had seven obligations, 36,059 islands and 543 clouds. With the
same budgets and hard six-provider policy, 27/32 completed and the prefix
score rose from 5 to 47. The five remaining limits were `gbLookup`.
At cloud limits 1, 32 and 128 the new scores were 53, 47 and 47 respectively.
A larger cloud budget alone gave no consistent improvement.

Other fixes cover Argo v4 validation, multiple Petri targets, large counters,
explicit provider capabilities and calibration of votes at the current
prefix. [Feedback](trust.md) only rewards a configuration once per selected
boundary. Hard constraints retain authority even if a soft voter disagrees.
Changing trust can therefore move probabilities without changing an answer.

## Structured notes

[The fixture](../tests/muse.stopframes.lpr) fits an atlas containing legal
short, detailed and empty replies. Calibration uses 36 framed examples.
The ten evaluation cases use fresh history suffixes, including binary
suffixes and two noisy controls. The atlas already knows the possible
answers. This measures selection of the ending on held-out combinations.
It does not establish the ability to write unseen text.

| Mode | Fixed exact | Trained exact | Trained matched prefix bytes |
| --- | ---: | ---: | ---: |
| Ordinary generation | 6/10 | — | 24/80 |
| Six, hard | 3/10 | 3/10 | 24/80 |
| Six, soft | 6/10 | 6/10 | 80/80 |
| Two Bia plus five, hard | 6/10 | 6/10 | 24/80 |
| Two Bia plus five, soft | 6/10 | **9/10** | 66/80 |

The six-provider soft run often continued after the correct short reply.
This explains why it matched every expected byte yet scored only six exact
answers. All policies completed both empty replies. With two Bia instances
and soft voting, `note gamma>` after `style/brief/held-red` returned `ack`.
After `style/detail/held-blue` training changed `ack` to `ack detail=stable`.
The one remaining miss returned `ack` for `note delta>` after
`style/noisy/detail-held`. These runs used islands only, so Petri had no
cloud obligations to score.

On a separate cloud-enabled [paired-history control](../tests/muse.stopstack.lpr),
all six received actual feedback. At 128 islands, the 16 calibration frames
gave 32 Bia, 16 Vacuum, 88 Kirchhoff, 16 PID, 40 Negative Space and 48 Petri
observations. Both fixed and trained policies solved all eight held-out cases.
A replay with two Bia instances recorded 32 observations for each instance.

## Continuous prose

The atlas used the first 90,000,000 bytes of enwik8. Calibration used 256
windows in 1 MiB of enwik9 starting at 100,000,000. Only continuations were
visible in the targets. Vacuum and PID abstained on this material. Do not
interpret the resulting trust graph as balanced training for true ends.

Evaluation used the prepared 5 MB validation slice only. The first grid
has the historical 32 prompts. The second grid has 31 nonoverlapping
midpoints selected after reviewing the first grid, with the same policies
and frozen trust files. Six extra free prompts on each run are excluded.
All rows below use Cloud WFC at 64 islands and 32 clouds. The final 5 MB
of enwik8 remain sealed.

| Policy | Matched on 32 | Matched on 31 | Matched total | Bytes emitted | Complete | Early |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| Ordinary | 45 | 31 | 76 | 174 | 63/63 | 21 |
| Six hard, fixed or trained | 47 | 31 | 78 | 361 | 56/63 | 1 |
| Six soft, fixed or trained | 47 | 28 | 75 | 160 | 63/63 | 25 |
| Two Bia plus five, hard fixed | 47 | 31 | 78 | 320 | 56/63 | 1 |
| Two Bia plus five, hard trained | 51 | 33 | 84 | 328 | 56/63 | 1 |
| Two Bia plus five, soft fixed | 54 | 28 | 82 | 163 | 63/63 | 26 |
| Two Bia plus five, soft trained | 53 | 28 | 81 | 161 | 63/63 | 26 |

“Matched” sums the matching prefix lengths, including partial outputs.
“Early” means a completed nonempty reply matched the start of the reference
and ended before it. A wrong byte also prevents an early flag. Hard voting
emitted more bytes and seven partial outputs contributed 22 matched bytes.
Comparing the trained hard two-Bia run against ordinary generation only up
to the shorter output per prompt gives 77 against 74 matched bytes. Eight
prompts improved in total prefix length, seven regressed, and the rest tied.

The six-byte improvement from training that hard blend came from just two
prompts. The soft blend lost a byte in aggregate. Selecting it for continued
experimentation reflects the project direction. A broad quality gain remains unproven.

| Prompt ending | Fixed | Trained | Reference starts | Mode |
| --- | --- | --- | --- | --- |
| `#Character ge` | `or` | `neral a` | `neration can` | Hard |
| `irah, which mean` | `ing the` | `s of ` | `s &quot;The` | Hard |
| `d reform and col` | `lege` | `o` | `lectivization` | Soft |

## Replay

Build from the repository root. Use a new directory for each export.

```powershell
./build.ps1 -Rebuild -Win64 -Tests stopvotes,stopcounts,stopstack,stopframes -CompileScaleProbes
$bin = './build/native/3.3.1/x86_64-win64/bin'
$trial = "$bin/muse.stoptrial.exe"
$notes = "$env:TEMP/muse-notes-$([guid]::NewGuid())"
& "$bin/muse.stopframes.exe" --export $notes
$policy = @(
  '--all-winners', '--weights', '0,0,0', '--soft-winners',
  '--fixed-power', '--bia-kirchhoff',
  '--bia-variant', '0.5,1,0,0.5,0,0',
  '--bia-variant', '16,0.5,0.9,0.5',
  '--island-budget', '128', '--max-rounds', '32', '--max-bytes', '32'
)
$prompt = '6E6F74652067616D6D613E'
$history = '7374796C652F64657461696C2F68656C642D626C7565'
& $trial prompt $notes v1 --prompt-hex $prompt --history-hex $history @policy --trust "$notes/multi-bia-soft.trust"
```

Omit `--trust` for the fixed policy. To reproduce the prose experiment,
set the four paths below to your own data and a fresh writable directory.
The scale tool streams a bounded prefix, fits both layers and validates the
published revision. Calibration, model fitting and evaluation use separate
inputs.

```powershell
$training = 'E:/muse-data/enwik8/enwik8'
$cal = 'E:/muse-data/trust-verification/enwik9_100m_plus_1m.bin'
$val = 'E:/muse-data/enwik8/slices/enwik8_val_5m.bin'
$root = "E:/muse-data/trial-$([guid]::NewGuid())"
$rev = 'v61-011-90m'
& "$bin/muse.scale.exe" $training 90000000 $root enwik8 $rev
$blend = @('--all-winners','--weights','0,0,0',
  '--bia-variant','0.5,1,0.2,0.5','--bia-variant','1.5,1,0.7,0.5')
$graph = "$root/seven-hard.trust"
& $trial learn $root $rev $cal $graph @blend --source --prompt-bytes 16 --lookahead 24 --stride 4096 --examples 256 --cloud-mode cloud-wfc
& $trial eval $root $rev $val "$root/fixed.tsv" @blend --cloud-mode cloud-wfc --policy blend
& $trial eval $root $rev $val "$root/trained.tsv" @blend --cloud-mode cloud-wfc --policy blend --trust $graph
& $trial eval $root $rev $val "$root/midpoints.tsv" @blend --cloud-mode cloud-wfc --policy blend --trust $graph --midpoints
```

Use `$blend = @('--equal-ensemble')` for six providers. Append
`--soft-winners` to the profile for soft voting. Use a separate graph for
each profile. Never reuse a training destination or overwrite an earlier
validation result.
