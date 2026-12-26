# Muse

Muse is a Free Pascal experiment in learning structure from raw bytes and
resolving linked graphs with Wave Function Collapse. The repository includes
the native draft through M19 (core learning, Argo local/remote storage,
bounded graph-edit evidence, the native account-scoped HTTP service and
workspace/collection/job/release APIs), an isolated `pas2js` + Nyx browser
harness ([docs/browser.md](docs/browser.md), built via `./build-browser.ps1`
and hosted same-origin by `muse.serviced --web-root`), and the
[draft integrated experiment report](docs/experiment-report.md) (M20).

Generation uses Cloud WFC with five adaptive Bia instances and five soft
boundary voters. Low through high Bia configurations divide one family share,
while every other provider family begins with one share. The API, sessions,
service, browser and trial CLI share
the [default policy](docs/stopping.md#default-policy-and-provider-registry).
Local Argo readers automatically load a matching revision's [trained
trust graph](docs/trust.md#calibrating-the-default). Use
`muse.stoptrial providers` to list the linked provider classes.
Argo and Themis apply the same post-emission boundary arbitration before WFC
selects an output path. See the [shared stopping path](docs/shared-stopping.md).

**[Themis scoring ensemble](docs/themis.md)** trains a judge before learning
a broader byte graph. The native CLI and the Nyx admin tab use the same
two phases. A release remains a separate decision. See the
[wiki development results](docs/themis-results.md) for generation controls
and examples. The [prompt link experiment](docs/prompt-links.md) expands
the set of candidates and tests cues up to 256 bytes away. Link artifacts
contain the private training prefix.

**[Katoptron reflection](docs/katoptron.md)** gives linked Themis a second
look at earlier output islands. Lynceus chooses cells under an adaptive Bia
energy budget. WFC checks compatible edits, then a frozen judge and the
shared stopping ensemble compare the revised graph with the draft.
The Nyx chat defaults to [adaptive search](docs/katoptron.md#adaptive-search).
It sizes work from the active graph. Turn it off in Options to set limits manually.

## Where to start a review

[The pipeline test](tests/muse.pipeline.lpr) is the shortest end-to-end example.
It saves a shared parent, forks the conversation with two prompts and stages
two Argo revisions with different learned memberships. After restart, the
same follow-up returns `00` on one branch and `FF` on the other. The second
process has no training input.

| Stage | Implementation and review notes | Test selection |
| --- | --- | --- |
| M01–02 | [Path and byte boundary](src/muse.core.pas) | `boundary,smoke` |
| M03 | [Held-out local WFC comparison](docs/replay.md) | `replay,benchmark` |
| P01 | [Paired next-byte prediction and loss traces](docs/prediction.md) | `nextbyte` |
| M04–06 | [Learning, clouds and scores](docs/learning.md) | `evidence,adaptive,cloud,ranking` |
| M06 / P02 | [Output graph preferences](docs/graph-ranking.md) | `graphrank,rankfeedback` |
| M09 | [Katoptron and Lynceus](docs/katoptron.md) | `mirrorlinks,mirrorreplay,reflectwfc,katoptroncheck,mirrorenergy,lynceuscheck,worklimits` |
| M06 / M09 | [Themis calibration, broad learning and WFC](docs/themis.md) | `themischeck,themisgraph,themislinks,harness` |
| P02 | [Continuations and paired stopping](docs/continuation.md) | `stopping` (opt.) |
| P02 | [Learned history stopping and run controls](docs/generation.md) | `historystop` (opt.) |
| P02 / M09 | [Bia energy and pluggable stop providers](docs/stopping.md) | `grounding,biapower,stopproviders,stopcontext` |
| P02 / M09 | [Blind training and trust for provider configurations](docs/trust.md) | `feedback,trustfeed,trustcollapse,trusthistory,truststore,trustbalance` |
| P02 / M09 | [Six stop providers, training and comparison](docs/stop-review.md) | `stopstack,stopvotes,stopcounts,stopframes,stopdefaults` |
| M07 | [Versioned Argo v2/v3/v4 manifests and cache](docs/argo.md) | `argo` |
| M08 | [Adaptive graph retrieval](docs/lookup.md) | `routing` |
| M09 | [Iterative collapse and partial replies](docs/generation.md) | `collapse` |
| G01 | [Joint constraints on fixed paths](docs/propagation.md) | `propagation,learnedpaths` |
| G02 | [Withheld combinations and analogies](docs/composition.md) | `composition` (opt.) |
| G02 | [Learned transformations and WFC](docs/transformations.md) | `transforms` (opt.) |
| G02 | [Bounded graph edits and 3-decoder comparison](docs/edits.md) | `edit,editcompare` |
| G02 | [Blind graph-edit discovery comparison](docs/edits.md) | `editdiscover` (opt.) |
| M10 | [Explicit snapshots and sessions](docs/context.md) | `sessions,pipeline` |
| M11 | [Incremental learning, publication, retention](docs/revisions.md) | `lifecycle` |
| M12 | [Authenticated peer transport](docs/remote.md) | `remote` |
| M13 | [Native service, accounts and HTTP wire API](docs/service.md) | `accounts` |
| M14–19 | [Harness API, workspaces, jobs and releases](docs/service.md) | `harness` |
| M14–19 | [Nyx browser harness (pas2js)](docs/browser.md) | `./build-browser.ps1` |
| M20 | [Draft integrated experiment report](docs/experiment-report.md) | — |

The learner streams independent byte sources with bounded evidence tables.
Explicit learning (`muse.learn.v6.1` plus `muse.clouds.v3.1`) can consolidate or
split islands and clouds as relationships change. Topological 3D placement and
re-relaxed centroids keep island and cloud geometry relabeling-invariant while
preserving immutable older revisions. [Export a revision](docs/argo.md#atlas-export)
with `muse.atlas` to inspect placed islands, clouds and directed links offline.
A revision retains every surviving constraint and remaps the target IDs.
Argo v2 (island-only) and Argo v3 (islands plus clouds) load active records on
demand. The revision manager also holds source payloads during staging. Its
memory cost differs from direct learning. Review
[limits and controls](docs/learning.md) before interpreting results. General
question answering and distributed deployment remain unproven.

## Build and run the native checks

Use Git, PowerShell and an installed Free Pascal compiler with its standard units.
The development targets are FPC 3.3.1 on Windows, i386-win32 and x86_64-win64.
From the repository root on a fresh checkout, run

```powershell
git submodule update --init --recursive -- vendor/wfc
./build.ps1
```

The script stays strictly native-only (no `pas2js` or browser dependencies)
and resolves `fpc` from PATH. Set `FPC` or supply `-Compiler` to select
another executable. The explicit parameter takes precedence. In a Git checkout
the build checks the WFC revision against the repository's gitlink.

The default build runs fifty-one native test programs (including `accounts`
and `harness`) with assertions, range, overflow and I/O checks, and compiles
`muse.atlas`, `muse.stoptrial`, `muse.boundarytrial`, `muse.serviced` (including `--web-root` static hosting), and
the peer tools (`argo.peer`, `argo.export-peer`). It also builds `muse.ranktrial`,
`muse.rankpairs`, `muse.themisadmin`, `muse.themisbench`, `muse.themisnovel`,
`muse.katoptronbench`, `muse.themiscopy`, `muse.themisrelevance` and `muse.themisreview`. Use `-Rebuild` to recompile
every program and its units from source. `-Win64` requires an installed
Windows x64 FPC target. Add `-CompileScaleProbes` to compile the four
optional measurement tools (`muse.scale`, `muse.stage-scale`, `argo.scale`,
`muse.predict`) alongside the default tools. Run a subset or optional
experiment suite during iteration from PowerShell.

```powershell
./build.ps1 -Rebuild -Win64 -CompileScaleProbes
./build.ps1 -Tests boundary,smoke,replay,benchmark
./build.ps1 -Tests nextbyte,propagation,learnedpaths -CompileScaleProbes
./build.ps1 -Tests edit,editcompare
./build.ps1 -Tests editdiscover,historystop
./build.ps1 -Tests grounding,biapower,stopproviders,stopcontext -CompareStopping
./build.ps1 -Tests feedback,trustfeed,trustcollapse,trusthistory,truststore,trustbalance
./build.ps1 -Tests themisgraph,boundaryvotes,twinrebase
./build.ps1 -Win64 -Tests stopstack,stopvotes,stopcounts,stopframes
./build.ps1 -Tests stopping,composition,transforms
./build.ps1 -Tests sessions,pipeline
./build.ps1 -Tests remote
./build.ps1 -Tests accounts,harness
```

The `remote` check starts and stops a loopback Argo peer on this machine, while
`accounts` and `harness` compile and exercise `muse.serviced` over `127.0.0.1`
(`harness` also verifies same-origin `--web-root` static hosting and M15–M19
workspace, collection, job and release workflows).
The native build needs the FPC units for hashing, file access and HTTP.
A failed compile or test stops the command. Generated units, executables
and replay receipts go under `build/native/<compiler-version>/<cpu>-<os>/`.
Each run has its own `checks/<id>/` subdirectory. No external corpus is needed.

## Build and serve the browser harness (M14–M19)

The Nyx browser frontend under `browser/` compiles separately through
`./build-browser.ps1` using `pas2js 3.3.1` and the pinned `vendor/nyx`
submodule (`7b84cbf6fa1e9299a325fe5aae305ced842a800e`). Outputs stay strictly
under `build/browser/` (`index.html`, `style.css`, `muse.harness.js`),
isolated from `build/native/`. The browser talks only to same-origin `/v1/*`
endpoints and never opens Argo storage directly.

```powershell
git submodule update --init --recursive -- vendor/nyx
./build-browser.ps1 -Clean
./build/native/3.3.1/x86_64-win64/bin/muse.serviced.exe `
  --root E:\muse-service-data --port 45101 --web-root build/browser
```

Use `./build-browser.ps1 -Clean -TestState` to run the Pascal browser-state
regressions with Node. Only the three application assets are served.
One daemon owns each service root. On restart, inspect interrupted jobs before
submitting a new request. See [service recovery](docs/service.md#ownership-and-interrupted-jobs).

See [docs/browser.md](docs/browser.md) for the Nyx and harness module layout,
strict CSP (`script-src 'self'`, zero inline scripts or `innerHTML`), the
temporary build-time `pas2js 3.3.1` compatibility note for pinned
`vendor/nyx`, and the live browser verification checklist.

## Native interface

The native service ([docs/service.md](docs/service.md), M13–M19) wraps
`muse.model`, `muse.clouds`, `muse.generation`, `muse.context` and
`muse.revisions` over Argo v2/v3 revisions.
For prediction, pass a revision-pinned [reader](src/muse.model.pas) to
[Generate](src/muse.generation.pas), [StartContext](src/muse.context.pas) or
[ContinueContext](src/muse.context.pas). `TMuseModel` carries islands and
optional clouds (`src/muse.clouds.pas` for sequence/context discovery and
matching), and Argo v3 indexes clouds independently of island packs while
keeping v2 revisions readable. [muse.edits](src/muse.edits.pas)
([docs/edits.md](docs/edits.md)) adds a public, WFC-independent, bounded
disk-backed graph-edit evidence index (`edits.index`, `muse.edits.v2`,
manifest-bound with per-4 KiB-page SHA-256 verification and opt-in blind
`DiscoverCandidates`) per revision without retaining raw training records.
The service layer exposes `muse.service`, `muse.service.crypto` and
`muse.service.store` (WFC-free and HTTP-free accounts, Argon2id hashing,
owner-before-resolution authorization, M15–M19 workspaces/collections/jobs/
releases and ACID `MUSESVC1` Format 3 storage), paired with the loopback
HTTP/JSON+Base64 + `--web-root` static adapter in
[muse.service.http](src/muse.service.http.pas) and the standalone
[muse.serviced](tools/muse.serviced.lpr) daemon binary. See the
[draft integrated experiment report](docs/experiment-report.md) for current
positive, negative and inconclusive evidence plus open release gates. Use
`DefaultGenerationOptions` to set the initial work limits. The byte strings in
those APIs are length-delimited `RawByteString` values. Check both
`HasCandidate` and `Reason`. A limited reply can still have useful bytes. Only
explicit learning creates model evidence.

The [muse.core](src/muse.core.pas) probes below check byte handling and solver
wiring independently of inference. The probe's search-limit status is a
defensive mapping. Its fully constrained fixtures do not force that branch.
Public types are independent of WFC.

### Round-trip an ordered set of byte streams

`RoundTripBytes` checks that WFC can represent a payload exactly. It learns
an order-2 model from the supplied samples, locks the public tokens in each
graph, solves the latent states and decodes the validated result. The temporary
model is discarded after the call. This operation makes no predictions.

The following example uses `Classes`, `SysUtils` and `muse.core`. The caller
owns `AInput` and can use the returned arrays after closing the stream.

```pascal
function Probe(const AInput: TStream): TMuseResult;
var
  LRequest: TMuseRequest;
begin
  LRequest := Default(TMuseRequest);
  SetLength(LRequest.Sources, 1);
  LRequest.Sources[0] := AInput;
  LRequest.Seed := 42;
  Result := RoundTripBytes(LRequest);
end;
```

- Supply streams in order. Reading starts at each current position. Short reads
  preserve history until a zero read marks EOF. Each nonempty stream starts a
  fresh sample. All 256 values map to ASCII WFC tokens `b00` through `bFF`.
- On `msComplete`, split the raw `Output` at the byte lengths in `SourceLengths`.
  For example, three streams of lengths 1, 0 and 2 give three frames and two
  model samples. Zero sources and all-empty inputs both succeed.
- `ModelRevision` defaults to `muse.byte-probe.v1`, the probe algorithm version.
  The result includes that version and the requested 32-bit `Seed`. An unknown
  revision or nonempty `PriorGraph` is rejected before reading.
- This in-memory probe accepts up to 64 sources and 4,096 bytes **in total**.
  `Limits.MaxOutputBytes` can lower the cap. Zero uses the full cap.
  `Limits.MaxBacktracks` applies per sample and defaults to zero. Both limits
  must be nonnegative. Requests above the cap fail before reading.
  Streams stay advanced on failure. `msByteLimit` consumes
  one extra byte to detect overflow, so reset or replace streams before retrying.
- A diverse input can hit the pinned WFC limit of 1,024 distinct states before
  the byte cap. This returns `msModelRejected`. All probe failures leave both
  arrays empty. Use `Status` to distinguish them from a successful empty result.
  `Diagnostics` holds the message and model counts separately from the bytes.

The [binary fixture](tests/fixtures/bytes.md) includes adjacent zeros and
invalid UTF-8. The [native tests](tests/fixtures/muse.bytes.pas) verify every
byte. The [stream tests](tests/fixtures/muse.streams.pas) exercise non-seekable
reads, broken input and independent sample histories.

### Resolve a directed path

The consumer in
[tests/muse.smoke.lpr](tests/muse.smoke.lpr) uses a [forked path](tests/fixtures/muse.paths.pas)
with two legal answers. A fixed seed makes the choice reproducible.

`ResolvePath` takes directed transitions between opaque 32-bit state IDs, two
fixed endpoints, a length including both endpoints and a seed. Lengths from
2 through 1,024 are accepted for this small native probe. A solved result owns
its state array. Contradiction and exhausted search return distinct statuses
and no partial array. Invalid lengths raise `EArgumentException`.

The fixture supplies the edges to test solver wiring. The length bound applies
to this path operation only.

## Dependencies and license

| Submodule | Role | Pinned revision |
| --- | --- | --- |
| [WFC][wfc] | Native solver | `f82b07dba385444e3be1ef062323795584bed3fa` |
| [Athena][athena] | Pascal style and guidance | `b8cdb5b3c36d0b3670a4b722d98d905a2cb78de3` |
| [Nyx][nyx] | Browser UI harness (`pas2js`) | `7b84cbf6fa1e9299a325fe5aae305ced842a800e` |

[wfc]: https://github.com/mr-highball/wfc
[athena]: https://github.com/mr-highball/athena
[nyx]: https://github.com/mr-highball/nyx

Muse by mr-highball — https://github.com/mr-highball/muse

The [Muse Noncommercial Research and Use License 1.0](LICENSE) covers Muse.
See [notices](NOTICE.md) for the submodules' separate MIT licenses.
