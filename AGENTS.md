# Working on Muse

Start with the [native build and public interface](README.md). Run `./build.ps1`
for native changes. Keep generated files under `build/` and benchmark corpora
outside the checkout.

## Pascal first

Apply Athena's [Pascal style](vendor/athena/docs/coding-standards.md) and
[dependency boundary](vendor/athena/docs/dependencies.md#dependency-boundary).
These are the selected conventions for Muse. They impose no agent-count limit.

- Write product behavior, maintained tools, tests and validators in Pascal.
  Shell scripts handle compiler discovery, process execution and build files.
- Use Delphi mode, long strings, UTF-8 with LF endings, two-space indentation,
  expanded control flow and lowercase dotted unit names matching their files.
  Prefix types with T, parameters with A, locals with L and fields with F.
- Keep the Muse copyright and license notice on authored sources and scripts.
  Keep dependency source and notices intact. The public API stays independent
  of WFC types, browser controls and storage hosts.

## Local milestone records

When the local `TODO/` folder exists, read its README, current milestone and
architecture register. Record verified progress, blockers, UTC timestamps,
commit SHAs and next steps there. Propagate changed assumptions directly to
affected harness milestones and their tests. The folder is local to the checkout.
