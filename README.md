# Muse

Muse is a native Free Pascal experiment in learning structure from byte streams
and resolving linked graphs with Wave Function Collapse. The first milestone
provides a deterministic path solver, a checked build and a standalone consumer.
The byte learner, Argo storage and Nyx browser interface are planned work.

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
checks, then runs the smoke test. A failed build or test exits unsuccessfully.
The final lines for the pinned WFC version should be

```text
seed=42 path=0 1 3
PASS Muse native smoke
```

Generated units and executables go under
`build/native/<compiler-version>/<cpu>-<os>/units` and `bin`.
The native test is self-contained. It needs no IDE, server or external corpus.

## Native interface

Use [muse.core](src/muse.core.pas) from a Pascal program. The consumer in
[tests/muse.smoke.lpr](tests/muse.smoke.lpr) uses a [forked path](tests/fixtures/muse.paths.pas)
with two legal answers. A fixed seed makes the choice reproducible.

`ResolvePath` takes directed transitions between opaque 32-bit state IDs, two
fixed endpoints, a length including both endpoints and a seed. Lengths from
2 through 1,024 are accepted for this small native probe. A solved result owns
its state array. Contradiction and exhausted search return distinct statuses
and no partial array. Invalid lengths raise `EArgumentException`.

The [internal adapter](src/internal/muse.internal.solver.pas) alone imports WFC.
The fixture supplies the edges to test solver wiring. They define no language
rules and make no claim about learned behavior. The length bound applies to
this path operation only.

## Dependencies and license

| Submodule | Role | Revision used for the initial scaffold |
| --- | --- | --- |
| [WFC](https://github.com/mr-highball/wfc) | Native solver | `f82b07dba385444e3be1ef062323795584bed3fa` |
| [Athena](https://github.com/mr-highball/athena) | Pascal style and implementation guidance | `b8cdb5b3c36d0b3670a4b722d98d905a2cb78de3` |
| [Nyx](https://github.com/mr-highball/nyx) | Future browser UI | `7b84cbf6fa1e9299a325fe5aae305ced842a800e` |

Muse by mr-highball — https://github.com/mr-highball/muse

The [Muse Noncommercial Research and Use License 1.0](LICENSE) covers Muse.
See [notices](NOTICE.md) for the submodules' separate MIT licenses.
