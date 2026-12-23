# Context snapshots and sessions

`muse.context` owns reusable conversation state without changing a learned
model. A snapshot contains immutable authored bytes plus the actual reply graph
that generation can continue. Sessions are only a convenience pointer to the
latest snapshot; explicit snapshots remain the authoritative API.

## Continuation and roles

`StartContext` records one caller/Muse pair. `ContinueContext` enforces complete,
strictly alternating pairs and branches from an immutable parent. On the same
model revision it calls `ContinueGraph`, passing the prior graph and history
before its final Muse frame. The graph therefore supplies that final output,
unique closed component spans and unresolved choices without repeating identical
spans. On another revision it
calls `Generate` over every original frame byte and the new prompt: revision-local
island IDs are never copied across the boundary.

Authors are structural metadata, not hidden text tokens. Each version 2 frame
stores its turn ID, author, raw bytes, producing model/revision, and (for Muse
frames) candidate/reason metadata. Caller frames have no outcome. A decoded
snapshot with missing, reordered or forged roles is invalid. No caller or Muse
byte is silently added to learning evidence.

`RebindContext` explicitly rebuilds a saved conversation against a pinned reader
without accepting a new caller turn. A successful rebind has the old snapshot as
its parent, preserves all authored frames byte-for-byte, and replaces only the
revision-bound graph and options. If the target would regenerate the final turn
differently, rebinding publishes a neutral, node-free target graph whose output
is the original Muse frame. The next turn can use those bytes as history without
carrying stale source-revision assignments.

## Outcome and persistence contract

Use the following priority order for a new turn. Validate the parent and
request first. A valid candidate wins over incidental lookup warnings.
Persist the caller and Muse frames together only for `csReady`. Retry from
the original parent in `RetryReference` (empty for a fresh chat), using an
authorized service-side handle. A failed turn can have a separate request
log entry. It never advances the branch tip.

| Native outcome | Context status | Save and advance | Nyx response |
| --- | --- | --- | --- |
| Candidate, `grComplete`, including zero bytes | `csReady` | Yes | Show the reply. For zero bytes show “Empty reply”. |
| Complete, `LookupLimited` or `LookupUnavailable` | `csReady` | Yes | Keep the reply. Show “Limited search” or “Some model data unavailable” in details. |
| Candidate with budget, contradiction, repetition, outage or missing evidence | `csReady` | Yes | Keep best bytes and open nodes. Show “Partial reply” and Retry. |
| No candidate, damaged read | `csDamaged` | No | “Model data failed verification. Ask an administrator.” |
| No candidate, incompatible revision or reader | `csIncompatible` | No | “This branch cannot be used with the selected model.” |
| No candidate, unavailable reader | `csUnavailable` | No | “The model is temporarily unavailable. Try again.” |
| No candidate, lookup budget | `csNoCandidate` | No | “Search limit reached. Retry with a larger budget.” |
| No candidate, other budget | `csNoCandidate` | No | “Reply limit reached. Retry with a larger budget.” |
| No candidate, contradiction, repetition or no evidence | `csNoCandidate` | No | “Muse could not form a reply. Edit the prompt or retry.” |
| Missing reference | `csMissing` | No | “This branch is no longer available.” |
| Invalid snapshot | `csInvalidSnapshot` | No | “This saved conversation failed integrity checks.” |
| No room for another pair | `csFrameLimit` | No | “This conversation reached its turn limit. Start a new chat.” |
| Encoded-size limit | `csTooLarge` | No | “This conversation is too large to save. Start a new chat.” |

Keep the composer unchanged on failures. Never try an inaccessible or corrupt
parent automatically. A user can choose a different authorized parent or a
fresh chat. A rebind creates a branch snapshot without appending a turn. Show
the model change once, including for a neutral rebind. Preserve the exact
read status and budget in diagnostics, away from transcript bytes.

## Persistence and validation

Snapshot version 2 is length-delimited and binary-safe, including NUL and high
bytes. The encoder grows its buffer geometrically and the decoder copies byte
ranges in blocks. Limits are 4,096 frames, 65,536 graph nodes/domain entries and
16 MiB encoded bytes.

The `ctx-*` reference is SHA-256 over a canonical encoding with the reference
field empty. Decode and `TContextStore.Add` recompute it. They also reject:

- non-finite graph scores and stop chances outside `0..1`;
- negative counters or generation/lookup limits, and `MaxRounds < 1`;
- forward or out-of-range parent links;
- graph/snapshot identity disagreement, invalid enums, trailing bytes, and
  malformed frame order.

Version 1 snapshots are intentionally not interpreted as version 2 because they
lack per-turn outcomes and cannot prove the role/graph invariants. A service
upgrading old data should replay its original authored turns against a pinned
revision and publish a new version 2 snapshot.

Snapshots and store reads are deep copies, so sibling branches cannot mutate a
parent or one another. The in-memory store is neither an account boundary nor
thread-safe; a service must enforce ownership and synchronization.

## Native evidence

`muse.sessions` covers explicit/session parity, fork isolation, restart,
authorship and per-turn metadata, no-candidate retry behavior, binary frames,
digest forgery, invalid numeric/options data, revision rebinding and unavailable
readers. Its `emit` and `verify` modes exercise a restart in separate processes.

`muse.pipeline` trains and publishes two real Argo revisions, saves two branches,
forked from one shared parent for `dawn` and `train`, reopens them cold, and
obtains distinct NUL/high-byte replies from the same follow-up prompt. The target
revision has different learned island membership. Every resumed binding is read
back from that target, the shared parent remains byte-identical, and branching
does not alter the immutable Argo manifest.
