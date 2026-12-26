<!--
Copyright (c) 2026 mr-highball
SPDX-License-Identifier: LicenseRef-Muse-NC-1.0
Muse - noncommercial research and use with attribution.
Commercial use requires written permission. See LICENSE and NOTICE.md.
-->
# Themis training and graph scoring

A Themis run gives you two files. A **profile** contains the fixed preferences
of 100 scoring configurations. Its **companion graph** contains transitions
learned under those preferences. You can build multiple graphs against a
profile and compare their outputs. A graph reader checks the profile digest.

The [wiki experiment](themis-results.md) separates what the graph learned
from what scoring changed at generation time. Themis is the main ensemble
for this workflow. Training leaves the currently selected chat model and its
stopping policy in place. The [prompt link experiment](prompt-links.md)
adds an optional private index after training. Its native benchmark
compares distant cues, copy lengths and replies up to 256 bytes. An
operator can serve the linked graph for a specific chat revision.

## Train in Nyx

Build the [browser harness](browser.md#building-and-hosting-same-origin) and
native service from the same checkout. Serve them together using
`muse.serviced --web-root`. This feature needs both halves.

1. As an administrator, open **Collections** for the target model. Use a
   training contribution. A dedicated training-only file avoids uploading
   any reserved data. For enwik8 use the 90,000,000-byte training slice.
   The service accepts collection items up to 128 MiB.
2. In **Admin → Themis**, select that model, collection and contribution.
   Set pilot bytes to `2000000` and pairs to `2048`. Include the optional
   framed examples for the second wiki profile. Select **Start Pretraining**.
3. Save the job ID. **Fetch Status** also works after reconnecting. When it
   succeeds, use **Inspect Profile**. Check the frozen digest, held-out
   preference wins, ties and the table of counts, centers and weights. A
   service profile ID locates an artifact. The digest identifies its contents.
4. To use the frozen profile, choose the broad training contribution under
   the same model. Set corpus bytes to `90000000` and index bits to `20`.
   Select **Start Phase Two**. Fetch status using the new job ID. Keep the
   graph ID alongside its profile ID and source hash.

A pilot accepts 8 KiB through 64 MiB and 1 through the smaller of 1,000,000
and pilot bytes divided by 8 pairs. Phase two accepts at least 8 KiB up to
the size of the selected source. Bits range from 12 to 21. Reducing bits
saves memory during learning and increases competition for context slots.
The training table is memory resident. Generation loads pages on demand.

The service accepts collection IDs and contribution IDs. Evaluation-only
inputs are rejected. `POST /v1/admin/themis/pretrain` and
`POST /v1/admin/themis/learn` use request IDs for replay. Inspect
`GET /v1/admin/themis/jobs/{job_id}` or
`GET /v1/admin/themis/profiles/{profile_id}` as an administrator. Successful
artifacts and job records persist under `themis-admin` in the service data
directory. Interrupted jobs become failed on restart. Use a new request to
retry them. The service operator can use the CLI on
`profiles/<profile_id>.profile` and `graphs/<graph_id>.graph` there.
There is no automatic publication or profile import from an arbitrary path.

## Train with the native CLI

Run in PowerShell from the checkout. Adjust the compiler version in the bin
path to the one printed by the build. Use a fresh destination for each run.
The corpus byte counts limit what the trainer reads, even for a longer file.

```powershell
$env:TEMP = $env:TMP = $env:TMPDIR = 'E:/muse/build'
New-Item -ItemType Directory -Force -Path $env:TEMP | Out-Null
./build.ps1 -Win64 -Rebuild -Tests themischeck,themisgraph,themislinks,harness
./build-browser.ps1 -Clean -TestState
$bin = 'E:/muse/build/native/3.3.1/x86_64-win64/bin'
$admin = "$bin/muse.themisadmin.exe"
$bench = "$bin/muse.themisbench.exe"
$wiki = 'E:/muse-data/enwik8/slices/enwik8_train_90m.bin'
$dev = 'E:/muse-data/enwik8/slices/enwik8_val_5m.bin'
$run = 'E:/muse-data/themis/my-run'
New-Item -ItemType Directory -Path $run -ErrorAction Stop | Out-Null
$p = "$run/judge.profile"
$g = "$run/wiki.graph"
& $admin providers
& $admin pretrain $wiki 2000000 2048 $p --examples
& $admin inspect $p
```

Inspect the results before you commit the broader training time. Omit
`--examples` for a continuous-only pilot. The optional argument just before
that switch is a tab-separated preference file. The header is literal.

```text
prompt_hex	history_hex	preferred_hex	rejected_hex
0102	-	0304	0403
FF00	FE	-	00
```

Use even-length hex or `-` for empty bytes. History is one frame or absent.
A row compares terminal alternatives. Supply these examples only when the
preference is known. Keep independent evaluation examples out of this file.

```powershell
& $admin learn $p $wiki 90000000 $g 20
& $admin verify $p $g
& $bench sample $p $g 74686520 48
& $bench adaptive $p $g $dev 64 48 "$run/dev.tsv" --midpoint
& "$bin/muse.themisnovel.exe" $wiki 90000000 "$run/dev.tsv" "$run/novel.tsv"
& $bench adaptive $p $g $dev 64 48 "$run/strong.tsv" --midpoint --strong-discount
& "$bin/muse.themisnovel.exe" $wiki 90000000 "$run/strong.tsv" "$run/strong-novel.tsv"
```

`sample` takes the prompt in hex, uses the combined arm and prints escaped
bytes. `run` uses the fixed extent. `adaptive` compares reachable lengths up
to the extent. Both emit the four arms described in the results. The
`--strong-discount` switch raises the popularity discount from 1 to 2.5
across every companion arm. It also works with `sample`. Benchmark prompt
windows come from the first half of a separate 1,024 to 5,000,000 byte
development file. The other half supplies independent local support checks.
The novelty tool scans exactly the specified training prefix once.

To compare the existing atlas with and without the frozen judge, use an
Argo root and its published revision. This path uses normal stop providers.

```powershell
$atlas = 'E:/muse-data/enwik8/results-004/argo-v61-90m'
& $bench argo $p $g $dev 64 48 "$run/argo.tsv" $atlas v6-90000000 --midpoint
```

## What learns

- **Selection.** Five of 50 designs in each of ten families became Pascal
  classes. The families cover prompt alignment, earlier history, recurrence,
  diversity, seam transitions, predictive consistency, order, completeness,
  topology and grounded novelty. Each class registers at unit initialization.
  Each variant has its own weight and is instantiated on demand. The
  native `muse.themisreview` tool audits the local design ledger against this
  registry. Design scores were used for selection only.
- **Pilot.** The first half builds an evidence graph. The next third supplies
  real continuations paired with equal-length displaced, spliced, rotated or
  doubled alternatives. An optional 80 comparisons on a private synthetic
  graph exercise multi-frame, empty, repeated and alternative graph cases.
  Explicit pairs come last. The judge freezes before the remaining sixth of
  the pilot is scored. Training a new profile is the way to change weights.
- **Scoring.** A provider can abstain. Shared comparisons update signed
  coefficients from the pool's joint logistic error. Votes are centered and
  the combined reward saturates smoothly at ±4. No provider can veto a
  candidate. The scoring window covers 128 bytes and up to eight history
  frames. Oversized paths get suffix-local evidence rebuilt from transitions.
  See [the ensemble](../src/muse.themis.pas) and [ranking API](graph-ranking.md).
- **Broad learning.** Every byte enters the bounded graph. Before observing
  the last 32 bytes of each 128-byte block, the frozen ensemble scores that
  continuation. Its transitions get rounded credit of 32 plus six times the
  reward. Other bytes receive 32. Raw counts remain available for controls.
  Sparse relation observations omit synthetic endings. Generated guesses
  never become training records.
- **Capacity.** Exact 2, 4, 6 and 8-byte contexts retain up to four followers.
  Probabilities are relative to retained choices. Context eviction, overflow
  and count rescaling can remove evidence. `learn` reports follower hits
  skipped or displaced at capacity. `verify` checks all page hashes and counts
  retained transition hits across all depths, including older graphs.
- **WFC.** The companion search retains three prefixes per layer and passes
  their parent constraints and weights into WFC. Scoring an entire prefix
  once avoids accumulating the same reward on every byte. Continuous samples
  stay open. For an existing atlas, assign `OpenThemisRanker` to
  `TStopPolicy.GraphRanker` before calling `GenerateWithStopping`. This
  adapter changes candidate weights within the atlas's available choices.
  It cannot propose missing transitions or override hard constraints.
