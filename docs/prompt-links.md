<!--
Copyright (c) 2026 mr-highball
SPDX-License-Identifier: LicenseRef-Muse-NC-1.0
Muse - noncommercial research and use with attribution.
Commercial use requires written permission. See LICENSE and NOTICE.md.
-->

# Using distant prompt evidence in Themis

The linked experiment adds a third file to a [frozen profile and companion
graph](themis.md). It widens the byte choices offered to WFC. It also keeps
evidence from the opening of a prompt available after the local scoring
window has moved on. All three files are read-only during chat.

The 90 MB wiki results show much less boilerplate across different prompts.
The model sometimes stays on topic for a phrase. It also invents details,
merges incompatible subjects and leaves spans open. Treat the results as
continuations. There is no evidence here of reliable question answering.

## How evidence reaches WFC

1. During explicit learning, count followers of one- and two-byte histories
   and retain a stratified sample of four-byte contexts and their positions.
   The directory has 2²⁰ buckets and at most 64 postings per bucket. An exact
   key comparison rejects collisions. Sampling can still miss a rare cue.
2. At the start of each turn, sample up to 4,096 positions per input frame.
   Keep up to 96 distinct four-byte anchors from the current prompt and eight
   per frame from the last four history frames. Downweight common anchors
   and older frames. Rank overlapping 768-byte regions and activate up to 32.
   Corroborating cues from different parts of the prompt increase a region's
   vote. Count a source position only once across overlapping regions.
3. For every branch and byte, combine short counts, observed four-byte
   followers, the existing reinforced graph and local evidence from those
   regions. Rank up to 12 distinct bytes. Local matches grow stronger through
   eight bytes. Ease off the region boost when a generated run matches more
   than 12 training bytes. Penalize repeated internal spans of 6–12 bytes
   softly. Neither rule forbids a byte or imposes a grammar.
4. Retain three live branches for extents through 170 bytes and two for
   171–256 to fit the 512-state solver. Above 256 reserve a state per
   remaining byte and use spare states for early choices. Near 512 this
   leaves little room for alternatives. Propagate every byte. On expanded
   runs the frozen judge scores each step through 48, then every sixth and
   the final step. Intermediate children inherit their parent's judgment.
   The adaptive length calculation discounts log support by a factor of
   0.36 and subtracts accumulated repetition cost before length normalization.
   WFC collapses the retained paths at the preferred depth. These search
   parameters were selected on development data. The 100 judge configuration
   weights stayed fixed.

A 256-byte ceiling allows a longer search. It does not require padding, a
particular word count or an observed end. An open segment returns
`grBudget`, with `gbExtent` when the search preferred a shorter depth.
Changing the ceiling may change the very first choice.

## Prepare and serve a linked model

After [training](themis.md#train-with-the-native-cli), use a fresh base path
for the three files. The example assumes you already have the matching
`.profile` and `.graph` at that base. The admin command uses the graph's
observed byte count and checks its source digest. Skip creation when reusing
a verified index. It refuses to overwrite an existing file.

```powershell
$env:TEMP = $env:TMP = $env:TMPDIR = 'E:/muse/build'
./build.ps1 -Win64 -Rebuild -Tests themislinks,themisgraph,themischeck,sessions,boundary,harness,stopdefaults,accounts
$bin = 'E:/muse/build/native/3.3.1/x86_64-win64/bin'
$base = 'E:/muse-data/themis/wiki-02'
$wiki = 'E:/muse-data/enwik8/slices/enwik8_train_90m.bin'
$p = "$base.profile"
$g = "$base.graph"
$links = "$base.links"
& "$bin/muse.themisadmin.exe" link $p $g $wiki $links
& "$bin/muse.themisadmin.exe" verify $p $g $links
```

**Keep the index private.** The `MUSLNK01` file includes the entire training
prefix so the reader can examine distant neighborhoods on demand. Apply
the source corpus's access and distribution rules. Keep all three files
outside the web root. Here the profile is 7,400 bytes, graph 122,873,776
bytes and index 196,537,910 bytes. The reader retains the directory, sparse
counts and checksums, with up to 2,039 cached 8 KiB pages for the index.
Training uses dense temporary counts. Full verification checked 22,626 link
pages. At runtime each fetched page is checked on demand.

To configure an existing service, add all three options at startup. Use the
registered model and revision for which you prepared these files. An optional
`--themis-trust` path pins an explicitly calibrated trust graph to the same
binding. [Katoptron](katoptron.md) can also query the activated spans
from both ends when an earlier output island comes under review. The
linked service enables this pass. Use `--katoptron-passes 0` to reproduce
the original forward-only path on this page.

```powershell
& "$bin/muse.serviced.exe" --root $serviceRoot --port 45101 --web-root $webRoot `
  --themis-base $base --themis-model enwik8 --themis-revision v61-011-90m `
  --themis-trust $trustGraph
```

The operator chooses the binding. The profile identity and source hash bind
the files to one another. They do not establish that an independently
named atlas revision used the same training bytes. Verify provenance before
binding. Pin immutable files for the life of the daemon. Nyx training and
the CLI still leave release decisions to the operator. Building the link
file and binding the daemon are native operations.

Only the exact model and revision use this generator for new turns,
continuations and contextual rebinding. The service still enforces account
ownership, revision lookup and chat persistence. The generator serializes
access to its shared page caches and resets active regions for each request.
It uses the seed, backtrack limit and the smaller of max rounds, max bytes
and the 512-state solver capacity. Its retained output graphs use the same soft boundary arbitration as
Argo, including the five Bia levels and learned family trust. The optional
trust graph is checked against the named model and revision at startup. When
the option is absent, the pinned reader's matching revision trust is used.
Other revisions retain their normal policies. Omitting the three required
Themis options restores normal generation on restart. See
[shared stopping](shared-stopping.md).

## Reproduce the wiki comparisons

Use a fresh output directory. Run all four arms before inspecting answers.
This uses only the prepared 90,000,000 training bytes and the subsequent
5,000,000 development bytes. Keep the final 5,000,000 bytes sealed.

```powershell
$dev = 'E:/muse-data/enwik8/slices/enwik8_val_5m.bin'
$run = 'E:/muse-data/themis/my-link-comparison'
New-Item -ItemType Directory -Path $run -ErrorAction Stop | Out-Null
foreach ($case in @('matched 64 48 32','distant 64 48 256','short8 8 48 256','long 8 256 256')) {
  $tag, $rows, $extent, $prompt = $case.Split(' ')
  $r = "$run/$tag"
  & "$bin/muse.themisbench.exe" linked $p $g $dev $rows $extent "$r.tsv" $links --midpoint "--prompt=$prompt" |
    Tee-Object -FilePath "$r.log"
  & "$bin/muse.themisnovel.exe" $wiki 90000000 "$r.tsv" "$r-novel.tsv"
  & "$bin/muse.themiscopy.exe" $wiki 90000000 "$r.tsv" "$r-copy.tsv"
  & "$bin/muse.themisrelevance.exe" $dev "$r.tsv" "$r-relevance.tsv"
}
```

All arms use seed 42 and the same frozen wiki-02 profile
`53ae54c8ca59e5fcd8952ef4730ff4a51e3d22fdabb424b951d36485df4db843`.
The training source digest is
`f8978bd9ca51fbea387d5145d310652ab39904bcbc8ab2647932c8c2e0539e64`.
The baseline is the previous **combined adaptive Themis companion**, which
was measured separately from the earlier Argo chat service.

- **before** uses the original combined search.
- **wider** adds short counts, sampled four-byte followers, wider proposals
  and revised search settings. It omits region votes.
- **rotated** uses the new search and activates regions from the next row's
  opening plus the actual last 16 bytes. The judge and local graph still
  see the unmodified prompt.
- **linked** uses the new search with the entire real prompt for activation.

### Candidate coverage

The bench replays true prefixes **after** generation. Each cell counts
positions where the true next byte appeared. This diagnostic measures what
the generator could choose given a correct history. Earlier prediction errors
still accumulate when generating freely.

| Run | Prompts × ceiling | Prompt bytes | Positions | Original top 4 | Linked top 4 | Linked top 12 | Top 1 before → linked |
| --- | --- | ---: | ---: | ---: | ---: | ---: | ---: |
| matched | 64 × 48 | 32 | 3,072 | 2,495 | 2,563 | 2,895 | 1,872 → 1,923 |
| distant | 64 × 48 | 256 | 3,072 | 2,495 | 2,552 | 2,885 | 1,872 → 1,943 |
| short8 | 8 × 48 | 256 | 384 | 329 | 329 | 363 | 258 → 257 |
| long | 8 × 256 | 256 | 2,048 | 1,716 | 1,739 | 1,952 | 1,315 → 1,303 |

At 256 input bytes and 48 output bytes, coverage rose from 81.2% to 83.1%
at equal width, then to 93.9% at 12 candidates. Most of the gain came from
allowing more choices. On the long run, top-one accuracy actually fell.

### Free generation on 64 prompts

The 32- and 256-byte versions share all 64 endings and reference spans.
The following table uses the 256-byte inputs and a 48-byte ceiling.

| Arm | Total bytes | Matched prefix bytes | Replies sharing a 16-byte run with another reply | Entire reply seen in training | Mean longest training match | 4-byte wins/ties/losses | 5-byte wins/ties/losses |
| --- | ---: | ---: | ---: | ---: | ---: | --- | --- |
| before | 2,718 | 153 | 46 | 2 | 28.39 | 33/2/29 | 32/9/23 |
| wider | 2,959 | 139 | 59 | 1 | 31.02 | 30/3/31 | 30/5/29 |
| rotated | 2,995 | 130 | 2 | 0 | 24.09 | 30/6/28 | 24/8/32 |
| linked | 2,963 | 136 | 2 | 0 | 21.98 | 43/3/18 | 37/6/21 |

For the relevance proxy, ignore grams already present in the prompt.
Compare distinct remaining grams against 1,024 bytes starting 256 bytes
after the prompt and against the same neighborhood half a sample set away.
Weight rarer grams more highly. A win means the output overlaps its own
future neighborhood more. This comparison is separate from the rotated
activation control. It can reward matching wiki markup or vocabulary even
when a statement is false.

The rotated control also removes much of the boilerplate. Correct cue
assignment looks useful for topic selection, particularly on longer prompts.
On 32-byte prompts, the 4-byte proxy gave 37 wins for linked versus 39 for
rotated. On 256-byte prompts it gave 43 versus 30. Across the longer prompts
the matched prefix fell from 153 to 136 bytes. Even with no complete training
copies, 17 of 64 linked outputs contain a training span of at least 24 bytes.

### Raising the ceiling

The eight longer tests use a separate set of prompts. Each pair keeps
the full 256-byte input identical. Mean output lengths in bytes were

| Ceiling | Before | Wider | Rotated | Linked |
| ---: | ---: | ---: | ---: | ---: |
| 48 | 41.88 | 47.00 | 46.88 | 46.25 |
| 256 | 98.25 | 119.25 | 148.63 | 160.75 |

The eight linked outputs at 256 ranged from 81 to 238 bytes. All eight
contained a training span of at least 24 bytes. None was a complete copy.
Every arm returned open segments. The two ceilings also change beam width,
so this comparison measures the whole operating setting.

On the harpsichord prompt, the old continuation jumped to American football.
The linked run mentioned Baroque music and Bach, then merged incompatible
dates, headings and titles. On a book title ending in `Twenti`, the old
continuation supplied `eth century`. The linked model began `eth central`
and lost the title. These failures point to the next test. Hold equally
fluent, topically related alternatives fixed, vary their compatibility with
the *whole* prompt and trace which coherent branches survive pruning.

The native `themislinks` test also swaps two binary cues while holding
unseen filler and the final 16, 64 or 256 bytes identical. The preferred
candidate reverses in both directions. It checks an unseen control, source
prefix isolation, overwrite refusal, identity, truncation and page damage.
These are candidate-level tests. They do not establish semantic coherence.
