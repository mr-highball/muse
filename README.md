# Muse

Muse is a native Free Pascal experiment in learning structure from byte streams
and resolving linked graphs with Wave Function Collapse. The native library
can solve a directed path and round-trip arbitrary byte values through a
temporary WFC sequence model. Persistent learning, Argo storage and the Nyx
browser interface are planned work.

## Build and run the native checks

Use Git, PowerShell and an installed Free Pascal compiler with its standard units.
The initial verified target is FPC 3.3.1 on Windows, targeting i386-win32.
From the repository root on a fresh checkout, run

```powershell
git submodule update --init --recursive -- vendor/wfc
./build.ps1
```

The script resolves `fpc` from PATH. Set `FPC` or supply `-Compiler` to select
another executable. The explicit parameter takes precedence. In a Git checkout
the build checks the WFC revision against the repository's gitlink.

The command rebuilds the Pascal units with assertions, range, overflow and I/O
checks, then runs the path and byte tests. A failed build or test exits unsuccessfully.
The final lines for the pinned WFC version should be

```text
seed=42 path=0 1 3
PASS Muse native smoke
bytes=267 vocabulary=256 states=265
PASS Muse byte contract
```

Generated units and executables go under
`build/native/<compiler-version>/<cpu>-<os>/units` and `bin`.
The native test is self-contained. It needs no IDE, server or external corpus.

## Native interface

Use [muse.core](src/muse.core.pas) from a Pascal program. Only the internal
[byte](src/internal/muse.internal.bytes.pas) and [path](src/internal/muse.internal.solver.pas)
adapters import WFC.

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
  must be nonnegative. Streams stay advanced on failure. `msByteLimit` consumes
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
