# Context snapshots and sessions

`muse.context` preserves conversation bytes and a generated reply graph without
changing the learned model. It uses the public `muse.generation` contract and saves
portable decisions independently of live WFC solver state.

## API

- `StartContext` generates the first reply and stores two authored frames
  containing the caller prompt and Muse output. Its snapshot can be passed
  directly to `ContinueContext` without a session. Empty prompts and empty successful outputs are
  retained as real frames.
- `ContinueContext` takes an explicit immutable snapshot. It reconstructs the
  ordered history from the stored frame bytes and calls `Generate` with the new
  prompt and options.
- `ContinueContextReference` resolves an opaque reference through
  `TContextStore`. A missing reference returns `csMissing` and leaves the
  parent unchanged.
- `TContextSession` is optional convenience state. It stores only the latest
  reference and publishes a new snapshot after a successful continuation.
- `EncodeContextSnapshot` and `DecodeContextSnapshot` provide restart-safe
  binary persistence. They preserve frame authorship, empty and arbitrary byte
  strings, parent reference, model identity, graph nodes and domains, unresolved
  state, and generation/lookup settings.

Snapshots are copied deeply before storage or retrieval. Branches therefore
share history by value and cannot mutate their parent or siblings. The in-memory
store is not an account boundary and is not thread-safe. A service must enforce
ownership and synchronize access.

## Revision changes

Every continuation calls `Generate`. If the reader uses another model or
revision, `muse.context` marks the operation as rebound and reconstructs links
from the original authored bytes under that reader. It does not restore prior
island IDs, latent states, assignments, exclusions, or random state. The new
graph must identify the target reader. An unavailable or incompatible rebuild
returns a diagnostic and leaves the source snapshot byte-identical.

Prior Muse outputs are context only. This API has no learner call and does not
turn prompts or replies into model evidence.

## Limits and identity

The version 1 snapshot allows 4,096 frames, 16 MiB of encoded data and 65,536
nodes or entries in a node domain. Generated `ctx-*` references use the SHA-256
digest of the encoded snapshot before its reference is filled in. The store
compares complete bytes on a collision. A reference identifies a snapshot.
Authorization belongs to the calling service.

## Native checks

The normal test covers empty frames, nonempty generation, explicit/session
parity, branch isolation, revision rebinding, unavailable models and malformed
snapshots. Run the restart check in two processes.

```text
muse.sessions emit build/m10/context.snapshot
muse.sessions verify build/m10/context.snapshot
```

The verification resumes the saved `dawn -> boat` reply with the identical
prompt `next` through both explicit and session APIs. Both must produce the
history-conditioned output `port`, while the saved frames remain unchanged.
