# Local byte prediction

Run `./build.ps1 -Tests replay`. The first process writes `replay.txt` under
the unique target check directory and prints its timing on stdout.
The next process repeats the experiment and compares the deterministic receipt.
The digests are short non-security fingerprints for fixture replay.

The [five held-out prompts](../tests/fixtures/muse.cases.pas) cover two crane
contexts, one question under two histories, and a two-cue binary relation.
For each prompt an order-3 model learns four independent sources. The local
backoff model uses at most the final two visible bytes. It counts every
matching next byte, then gives those counts to a one-cell weighted WFC choice.
If no order-3 history exists, it backs off one byte at a time. Short samples,
interior histories and unknown bytes therefore have explicit behavior.
The evaluation code keeps targets out of the graph and verifies that fixture
byte arrays produce identical results across several test-side chunk sizes.
A control applies a seeded Fisher-Yates permutation to the
last byte within each equal local-history stratum. It preserves byte counts
and the local history of every outcome. It does not promise a derangement.

With the pinned WFC and seed 42 the baseline matched **2 of 5** on i386-win32.

| Input | Expected hex | Predicted hex |
| --- | --- | --- |
| Marsh | 73 | 73 |
| Site | 6C | 73 |
| Amber | 61 | 61 |
| Blue | 62 | 61 |
| Binary cues 00 and 11 | 80 | 7F |

The two text pairs have identical visible suffixes within each pair. This
baseline cannot distinguish their distant cues. The receipt reports the
matched observation count, selected support, maximum-likelihood byte and its
support. That permits accuracy and probability measurements independently of
the sampled WFC byte. The binary two-cue case remains an explicit negative
result because a local order-3 model cannot represent both distant cues.

The baseline is independent of the universal learner and Argo. It does not
exercise output islands, multi-pass refinement or model revisions. Matched
M06 and M09 comparisons must use these exact five fixtures and record the XOR
failure until a learned multi-cue representation solves it.

Valid requests always have training observations, and suffix backoff includes
the order-zero byte distribution. `bsNoEvidence` is therefore a defensive
status, like `bsModelRejected` and `bsContradiction`, rather than an expected
result from the current smoothed baseline.

## Matched benchmark

`muse.benchmark` evaluates the same training streams, visible prefixes and
expected bytes through M03 sampling, M03 maximum-likelihood output, M06 open
next-byte prediction, M06 closed two-candidate complete ranking and M09
generation. It writes each learned model to a
separate Argo revision and reports completion reasons instead of treating a
limited result as complete.

Every layer reports top-1, tie-inclusive and strict-untied results separately.
M03 ties mean two or more bytes share maximum observed support. M06 open ties
mean two or more one-byte predictions share the greatest probability; missing
means no one-byte prediction was returned, and uncertainty is one minus that
greatest probability (or one when missing). M06 closed ties mean the two fixed
candidates have equal supported scores. Equal zero scores are reported only as
missing, not as ties. M09 exposes no per-alternative score list, so the report
does not claim a tie count. It separately counts results whose reported
uncertainty is one half, plus missing and partial results.

On the five controlled fixtures, M03 sampled **2/5** correctly, its
maximum-likelihood top byte matched **1/5**, and strict-untied accuracy was
**0/5**; it had 0 missing predictions, 5 ties and mean uncertainty `0.585714`.
M06 open next-byte top-1 and strict-untied accuracy were both **4/5**; the
tie-inclusive result was **5/5**, with 0 missing, 1 tie and mean uncertainty
`0.100000`. The separate closed two-candidate complete ranking was likewise
**4/5** top-1 and strict-untied, **5/5** tie-inclusive, with 0 missing, 1
supported tie and mean uncertainty `0.100000`. M09 generation matched **1/5**
first bytes, with 2 missing, 1 partial, 2 half-uncertainty results and mean
uncertainty `0.600000`.

An optional second argument reads enwik8 outside source control. By default it
learns one model from bytes `[0, 1024)`, then predicts 32 deterministic, evenly spaced
held-out bytes in `[90000000, 95000000)`. Each prediction receives the prior
16 bytes as its prompt. The first sample preserves the original prompt
`[90000000, 90000016)` and target byte `90000016`. Training and validation
never overlap. The model is learned and staged once. This is a predictive
smoke case, not a scaling result.

Optional `TRAINING_BYTES` and `SEEDS` arguments support prefixes through 64 KiB
and 1--100 live generation seeds per held-out prompt. The seed is passed to
both M03 and M09; repeated trials are reported as trials rather than distinct
prompts. This makes runs above 1 KiB and multi-seed calibration explicit.

```powershell
./build/native/3.3.1/i386-win32/bin/muse.benchmark.exe build/bench-$PID E:\muse-data\enwik8\enwik8
./build/native/3.3.1/i386-win32/bin/muse.benchmark.exe build/bench-$PID E:\muse-data\enwik8\enwik8 4096 10
```

On the checked 32-sample run, M03 sampling and maximum likelihood each matched
**4/32**; strict-untied accuracy was also **4/32**, with 0 missing, 3 ties and
mean uncertainty `0.293070`. M06 open next-byte top-1 and tie-inclusive
accuracy were **5/32**; strict-untied accuracy was **4/32**, with 0 missing, 1
tie and mean uncertainty `0.069744`.
The closed two-candidate complete ranking was **0/32** for top-1,
tie-inclusive and strict-untied accuracy, with all 32
reported missing, 0 supported ties and mean uncertainty `1.000000`. M09
generation matched **5/32** first bytes, with 0 missing, 23 partial, 3
half-uncertainty results and mean uncertainty `0.442734`. The preserved first
sample expected `64`; M03 returned `63`, M06 open gave best probability
`0.777778` to another byte, M06 closed was missing and M09 began with `61`.

The report labels open next-byte and closed complete ranking separately so a
closed alternative chosen by the harness cannot be mistaken for open
predictive accuracy. These are predictive smoke results, not claims of useful
Wikipedia prediction. On the checked i386-win32 machine, the optional run
takes several minutes and stays outside the ordinary test gate.

A checked 2,048-byte training-prefix run with two seeds per prompt completed
64 trials. M03 sampling, maximum-likelihood top-1 and strict-untied accuracy
were respectively **7/64**, **14/64** and **12/64**, with 0 missing, 8 ties
and mean uncertainty `0.338751`. M06 open top-1, tie-inclusive and
strict-untied accuracy were all **10/64**, with 0 missing, 2 ties and mean
uncertainty `0.213363`. M06 closed top-1, tie-inclusive and strict-untied
accuracy were all **4/64**, with 60 missing, 0 supported ties and mean
uncertainty `0.937500`. M09 generation matched **12/64** first bytes, with 0
missing, 2 partial, 0 half-uncertainty results and mean uncertainty `0.448075`.
