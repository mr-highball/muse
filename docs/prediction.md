# P01 · Paired next-byte comparison

## Frozen protocol v1

Test the first byte of an ordinary free reply on **2,480** previously unused
enwik8 positions. The primary comparison is Muse with 64 islands and 32 clouds
against exact maximum-order-16 suffix counts. Also run 16/1 and 256/32 as
resource controls and orders 4 and 8 as context controls. Do not select a
winning configuration after observing these examples.

Use the original Wikipedia enwik8 bytes, the v6.0/v1 model learned from
`[0, 90000000)` and the matching published Argo v3 revision `v6-90000000`.
Verify the training digest, validation digest and manifest before measuring.
The next 5,000,000 bytes are validation. Leave the final 5,000,000 sealed.
For zero-based index i use prompt start
`90000000 + floor((2*i+1)*5000000/(2*2480))`. Each of 31 equal regions
contains 80 centered prompts. This leaves a gap of over 900 bytes to the
old 32 region-boundary probes, including the longer history controls.
Use 16 true bytes, no other history and one withheld reference byte.
Repeated content at different positions is possible. No test answer enters
either training stream.

Use seed 42, 16 rounds, 256 output bytes, 64 backtracks and the default
cloud scoring and collapse with spatial bias off. Keep Argo cache capacity
at 512. Compare one first-byte decision per position. Count empty and
missing replies as misses. Score limited replies by the bytes actually
returned and disclose their frequency. Leave continuation length and
stopping quality to P02.

Back off to the longest suffix with at least one observed successor.
Count every successor, including overlaps, without crossing source
boundaries. In a tie choose the lowest unsigned byte. Report log loss
for the count predictor using (count + 0.5)/(total + 128) across all
256 bytes. Muse's path weights do not provide that distribution.

Report Muse-only wins, suffix-only wins and both ties. Use a two-sided
95% paired interval for the mean accuracy difference using the sample
standard deviation of the 31 regional differences, divided by sqrt(31)
and multiplied by 2.04227. Regional independence is an approximation.
Claim practical parity only if the **entire primary interval** is within
±2 percentage points. The structured and binary controls are separate
diagnostics and cannot establish corpus parity.

## Reproduce the comparison

Use the [original enwik8 archive](https://mattmahoney.net/dc/enwik8.zip)
from Matt Mahoney's benchmark, credited to English Wikipedia contributors.
Extract the binary member outside the checkout. The native tests require no
external files. The optional tool writes one TSV per source in a new directory.
The commands below use Win64 and FPC 3.3.1.

```powershell
./build.ps1 -Win64 -Rebuild -Tests nextbyte -CompileScaleProbes
$tool = './build/native/3.3.1/x86_64-win64/bin/muse.predict.exe'
$data = 'E:/muse-data/enwik8'
$out = "$data/p01-replay"
& $tool controls "$out/controls"
& $tool train "$out/argo" "$data/enwik8"
foreach ($budget in 16,64,256) {
  & $tool enwik8 "$out/p$budget" "$data/enwik8" "$out/argo" $budget
  if ($LASTEXITCODE -ne 0) { throw 'Prediction comparison failed' }
}
& $tool audit "$data/enwik8" "$out/p16/enwik8.tsv" "$out/p64/enwik8.tsv" "$out/p256/enwik8.tsv"
```

Use the v6.0 learner from this experiment to recreate the frozen model.
An existing copy of that revision can replace the training step. A different
manifest fails validation. The training stream stops at byte 90,000,000.
The audit recomputes all three count predictors, checks the primary order
and counts, verifies each input and reference against its source, and
recounts the recorded stages. It does not run Muse again.

The suffix trie registers just the visible prompts, then observes every
training successor. This is an offline count comparison with prior knowledge
of the queries. Neither the trie nor the answer labels enter generation.
The suffix model's storage and read budget differ from Argo's.

## Results on the frozen model

Measured on Windows x64 with Muse core `6508248`, FPC 3.3.1, optimization
`-O2` and runtime checks. The desktop has a Ryzen 5 1600, 16 GB RAM and
external USB storage. The Argo v3 manifest SHA-256 was
`bcc394143f1886048ae20d12caaf085498db7ad8323d988a5fffb116a7611d13`.
Retraining with four workers reproduced it. The 2,192 referenced artifacts
totaled 11,241,239 bytes for 36,245 islands and 552 clouds. The learner
reported 11,953,125 evidence bytes and 67,108,864 cloud scratch bytes.

Each row compares the same 2,480 positions against 1,613 correct suffix
predictions (65.04%). Differences and intervals are in percentage points.

| Island/cloud limit | Muse correct | Both right | Muse only | Suffix only | Both wrong | Difference and 95% interval |
| --- | ---: | ---: | ---: | ---: | ---: | --- |
| 16/1 | 1,120 | 1,001 | 119 | 612 | 748 | −19.88 [−21.85, −17.90] |
| **64/32** | **1,186** | **1,054** | **132** | **559** | **735** | **−17.22 [−18.85, −15.58]** |
| 256/32 | 1,182 | 1,046 | 136 | 567 | 731 | −17.38 [−19.07, −15.69] |

The primary run achieved **47.82%** and missed the parity criterion.
Orders 4 and 8 got 1,406 and 1,591 right. Smoothed log loss was 2.470,
3.726 and 5.611 bits per byte at orders 4, 8 and 16. The longest matching
suffix often has very little support. Uniform half-count smoothing then
puts much of the probability on other bytes even when the top choice is
right. These scores describe this particular smoothing rule.

### Where the expected byte disappeared

A separate pinned reader replays the first lookup. It probes indexed prompt
suffixes, applies the active cloud scores, then checks the first reachable
group of alternatives sharing a cue and condition. It verifies both the
unconditioned value domain and target ownership. The trace approximates
root eligibility. It cannot distinguish all downstream scoring, truncation,
stopping and collapse decisions. Support columns can count overlapping
spans and are unsuitable as normalized probabilities.

| Limit | No matching indexed link | Lost at activation | Absent from reachable group | Present but unselected |
| --- | ---: | ---: | ---: | ---: |
| 16/1 | 3 | 0 | 672 | 685 |
| 64/32 | 3 | 0 | 410 | 881 |
| 256/32 | 3 | 0 | 405 | 890 |

In the primary run the suffix predictor got 148 of the 410 group misses
and 411 of the 881 selection misses right. Those 559 cases are the first
place to compare alternative ranking and stopping decisions. A matching
first byte alone does not establish a usable longer continuation. A missing
indexed link does not establish where the learner dropped the evidence.

### Cost and limits

| Limit | Timed generation | Argo bytes read | Bytes for first 32 prompts | Bytes for replay of same 32 | Search limited |
| --- | ---: | ---: | ---: | ---: | ---: |
| 16/1 | 99.43 s | 410,490,654 | 8,100,722 | 4,538,578 | 52 |
| 64/32 | 534.34 s | 1,038,321,063 | 15,673,427 | 12,258,463 | 247 |
| 256/32 | 789.43 s | 1,046,763,453 | 15,687,746 | 12,016,568 | 601 |

The first batch starts with empty Argo caches. Replay follows the entire
run with caches retained and possible eviction. Every replay preserved the
bytes, reason and candidate flag. Logical reads exclude model verification,
the diagnostic reader and the OS cache. All runs reached the lookup limit
2,480 times and the cloud limit 2,478 times. No result was empty or missing.
Process peaks were about 180 MiB including the training prefix and the
offline suffix counters. The jobs overlapped other work on the same disk.
Treat timings as observations. Isolated latency and equal-storage comparisons
remain open.

### Independent controls

Each source has 512 training records and 256 validation prompts. The first
control version reused 13-byte suffixes. Both predictors got all cases
right, but that allowed an identifier shortcut. In version 2 every ID occurs
with all four cue pairs. Changing the separator caps the longest shared
suffix at four bytes for structured records and three for binary records.
Removing the first cue gives an even target split. Neither predictor sees
the rule used to construct the labels. Both got **256/256** in each source
again. These fixtures exercise local continuation and binary framing.
The [joint path experiment](propagation.md) tests a different question.
