# Muse

Muse is a native Free Pascal experiment in learning structure from raw bytes
and resolving linked graphs with Wave Function Collapse. This is the native
draft through M13 (core learning, Argo local/remote storage, bounded graph-edit
evidence and the native account-scoped HTTP service). The Nyx browser UI
(M14–M19) is future work.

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
| M04–06 | [Source evidence, discovery, clouds and learned scores](docs/learning.md) | `evidence,adaptive,cloud,ranking` |
| P02 | [Continuations, stopping and paired prompts](docs/continuation.md) | `stopping` (optional) |
| M07 | [Versioned Argo v2/v3 manifests and cache](docs/argo.md) | `argo` |
| M08 | [Adaptive graph retrieval](docs/lookup.md) | `routing` |
| M09 | [Iterative collapse and partial replies](docs/generation.md) | `collapse` |
| G01 | [Joint constraints on fixed paths](docs/propagation.md) | `propagation,learnedpaths` |
| G02 | [Withheld combinations and byte analogies](docs/composition.md) | `composition` (optional) |
| G02 | [Learned transformations and WFC controls](docs/transformations.md) | `transforms` (optional) |
| G02 | [Bounded disk-backed graph-edit evidence and 3-decoder comparison](docs/edits.md) | `edit,editcompare` |
| M10 | [Explicit snapshots and sessions](docs/context.md) | `sessions,pipeline` |
| M11 | [Incremental learning, publication and retention](docs/revisions.md) | `lifecycle` |
| M12 | [Authenticated peer transport](docs/remote.md) | `remote` |
| M13 | [Native loopback service, built-in accounts and atomic branch updates](docs/service.md) | `accounts` |

The learner streams independent byte sources with bounded evidence tables.
Explicit learning (`muse.learn.v6.1` plus `muse.clouds.v2`) can consolidate or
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

The script resolves `fpc` from PATH. Set `FPC` or supply `-Compiler` to select
another executable. The explicit parameter takes precedence. In a Git checkout
the build checks the WFC revision against the repository's gitlink.

The default build runs twenty-one native test programs with assertions, range,
overflow and I/O checks, and compiles `muse.atlas` and the `muse.serviced`
loopback daemon. Use `-Rebuild` to recompile every program and its
units from source. `-Win64` requires an installed Windows x64 FPC target.
Add `-CompileScaleProbes` to compile the four optional measurement tools.
Run a subset during iteration from PowerShell.

```powershell
./build.ps1 -Rebuild -Win64
./build.ps1 -Tests boundary,smoke,replay,benchmark
./build.ps1 -Tests nextbyte,propagation,learnedpaths -CompileScaleProbes
./build.ps1 -Tests edit,editcompare
./build.ps1 -Tests stopping,composition
./build.ps1 -Tests transforms
./build.ps1 -Tests sessions,pipeline
./build.ps1 -Tests remote
./build.ps1 -Tests accounts
```

The `remote` check starts and stops a loopback Argo peer on this machine, and
`accounts` compiles and exercises `muse.serviced` over `127.0.0.1`.
The native build needs the FPC units for hashing, file access and HTTP.
A failed compile or test stops the command. Generated units, executables
and replay receipts go under `build/native/<compiler-version>/<cpu>-<os>/`.
Each run has its own `checks/<id>/` subdirectory. No external corpus is needed.

## Native interface

The native M13 service ([docs/service.md](docs/service.md)) wraps `muse.model`,
`muse.clouds`, `muse.generation` and `muse.context` over Argo v2/v3 revisions.
For prediction, pass a revision-pinned [reader](src/muse.model.pas) to
[Generate](src/muse.generation.pas), [StartContext](src/muse.context.pas) or
[ContinueContext](src/muse.context.pas). `TMuseModel` carries islands and
optional clouds (`src/muse.clouds.pas` for sequence/context discovery and
matching), and Argo v3 indexes clouds independently of island packs while
keeping v2 revisions readable. [muse.edits](src/muse.edits.pas)
([docs/edits.md](docs/edits.md)) adds a public, WFC-independent, bounded
disk-backed graph-edit evidence index (`edits.index`) per revision without
retaining raw training records. The service layer exposes `muse.service`,
`muse.service.crypto` and `muse.service.store` (WFC-free and HTTP-free core
accounts, Argon2id hashing, owner-before-resolution authorization and ACID
`MUSESVC1` storage), paired with the loopback HTTP/JSON+Base64 adapter in
[muse.service.http](src/muse.service.http.pas) and the standalone
[muse.serviced](tools/muse.serviced.lpr) daemon binary. Use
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

| Submodule | Role | Revision used for the initial scaffold |
| --- | --- | --- |
| [WFC](https://github.com/mr-highball/wfc) | Native solver | `f82b07dba385444e3be1ef062323795584bed3fa` |
| [Athena](https://github.com/mr-highball/athena) | Pascal style and implementation guidance | `b8cdb5b3c36d0b3670a4b722d98d905a2cb78de3` |
| [Nyx](https://github.com/mr-highball/nyx) | Future browser UI | `7b84cbf6fa1e9299a325fe5aae305ced842a800e` |

Muse by mr-highball — https://github.com/mr-highball/muse

The [Muse Noncommercial Research and Use License 1.0](LICENSE) covers Muse.
See [notices](NOTICE.md) for the submodules' separate MIT licenses.
