# Local byte prediction

Run `./build.ps1 -Tests replay`. The first process writes `replay.txt` under
the target build directory and records elapsed milliseconds in `replay-run.txt`.
The next process repeats the experiment and compares the deterministic receipt.
The digests are short non-security fingerprints for fixture replay.

The [five held-out prompts](../tests/fixtures/muse.cases.pas) cover two crane
contexts, one question under two histories, and a two-cue binary relation.
For each prompt an order-3 model learns four independent sources. The local
backoff model uses at most the final two visible bytes. It counts every
matching next byte, then gives those counts to a one-cell weighted WFC choice.
If no order-3 history exists, it backs off one byte at a time. Short samples,
interior histories and unknown bytes therefore have explicit behavior.
The evaluation code keeps targets out of the graph and compares one-byte and
ten-byte reads. A control applies a seeded Fisher-Yates permutation to the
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

## Matched benchmark

`muse.benchmark` evaluates the same training streams, visible prefixes and
expected bytes through M03 sampling, M03 maximum-likelihood output, M06
fixed-candidate ranking and M09 generation. It writes each learned model to a
separate Argo revision and reports completion reasons instead of treating a
limited result as complete.

M03 ties mean two or more bytes share maximum observed support. M06 ties mean
the two fixed candidates have equal scores, including equal zero scores that
are also counted as missing. M09 exposes no per-alternative score list, so its
tie count uses reported local uncertainty equal to `0.5`; missing and partial
counts remain separate.

An optional second argument reads enwik8 outside source control. It learns one
model from bytes `[0, 1024)`, then predicts 32 deterministic, evenly spaced
held-out bytes in `[90000000, 95000000)`. Each prediction receives the prior
16 bytes as its prompt. The first sample preserves the original prompt
`[90000000, 90000016)` and target byte `90000016`. Training and validation
never overlap. The model is learned and staged once. This is a predictive
smoke case, not a scaling result.

```powershell
muse.benchmark.exe build/benchmark E:\muse-data\enwik8\enwik8
```

On the first 32-sample checked run, M03 sampling and maximum likelihood each
matched 4 of 32 with 3 ties and mean uncertainty `0.293070`. M06 had no
supported candidate in all 32 cases. M09 matched 5 of 32 first bytes, returned
no missing answer, marked 25 answers partial, counted 6 local ties and reported
mean uncertainty `0.284330`. The preserved first sample expected `64`. M03
returned `63`, M06 had no candidate and M09 began with `61`. These negative
results establish a repeatable corpus comparison without claiming useful
Wikipedia prediction. On the checked i386-win32 machine, the optional run took
roughly two minutes; it stays outside the ordinary test gate.
