# Context snapshots and sessions

`muse.context` owns reusable conversation state without changing a learned
model. A snapshot contains immutable authored bytes plus the actual reply graph
that generation can continue. Sessions are only a convenience pointer to the
latest snapshot; explicit snapshots remain the authoritative API.

Ordinary turns use the [default ensemble](stopping.md#default-policy-and-provider-registry)
and the pinned reader's calibration. A new model branch resolves its own
weights. Explicit policies and native baseline selection are per-call
overrides and never become inherited snapshot options.
The [stop-provider variants](stopping.md) accept a per-turn policy and return
its trace. The chosen graph persists as usual. Each new turn starts a fresh
energy balance, including sibling branches restored from the same snapshot.

## Continuation and roles

`StartContext` records one caller/Muse pair. `ContinueContext` enforces complete,
strictly alternating pairs and branches from an immutable parent. On the same
model revision it calls `ContinueGraph`, passing the prior graph and history
before its final Muse frame. The graph supplies that final output once. A
unique unresolved value can add one validated continuation only when its cue,
target and request mask still permit it. Closed component nodes never become
extra history frames, and prompt text never resolves its own open choice. On
another revision it
calls `Generate` over every original frame byte and the new prompt: revision-local
island IDs are never copied across the boundary.

Authors are structural metadata, not hidden text tokens. Each version 3 frame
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
A neutral rebind sets `TContextSnapshot.NeutralRebind` and
`TContextDiagnostic.NeutralRebind`. It is a successful model switch rather
than a partial generated answer.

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
| Complete, `Generation.SearchLimited = True` | `csReady` | Yes | Keep the complete reply. Show “Search-limited completion” and the reported budget in details, separate from partial, empty and missing outcomes. |
| Complete, `LookupLimited` or `LookupUnavailable` | `csReady` | Yes | Keep the reply. Show “Limited search” or “Some model data unavailable” in details. |
| Rebind with `NeutralRebind = True` (`HasCandidate = True`, `grNoEvidence`) | `csReady` | Branch snapshot only (no new turn) | Show the model change once without marking a partial reply or prompting Retry. |
| Candidate (`NeutralRebind = False`) with budget, contradiction, repetition, outage or missing evidence | `csReady` | Yes | Keep best bytes and open nodes. Show “Partial reply” and Retry. |
| No candidate, damaged read | `csDamaged` | No | “Model data failed verification. Ask an administrator.” |
| No candidate, incompatible revision or reader | `csIncompatible` | No | “This branch cannot be used with the selected model.” |
| No candidate, unavailable reader | `csUnavailable` | No | “The model is temporarily unavailable. Try again.” |
| No candidate, lookup budget | `csNoCandidate` | No | “Search limit reached. Retry with a larger budget.” |
| No candidate, other budget | `csNoCandidate` | No | “Reply limit reached. Retry with a larger budget.” |
| No candidate, contradiction, repetition or no evidence | `csNoCandidate` | No | “Muse could not form a reply. Edit the prompt or retry.” |
| Missing reference | `csMissing` | No | “This branch is no longer available.” |
| Invalid snapshot | `csInvalidSnapshot` | No | “This saved conversation failed integrity checks.” |
| Invalid reader, options or request | `csInvalidRequest` | No | “This request is invalid. Check its settings.” |
| No room for another pair | `csFrameLimit` | No | “This conversation reached its turn limit. Start a new chat.” |
| Encoded-size limit | `csTooLarge` | No | “This conversation is too large to save. Start a new chat.” |

Keep the composer unchanged on failures. Never try an inaccessible or corrupt
parent automatically. A user can choose a different authorized parent or a
fresh chat. A rebind creates a branch snapshot without appending a turn. Show
the model change once, including for a neutral rebind. Preserve the exact
read status and budget in diagnostics, away from transcript bytes.

## Persistence and validation

Snapshot version 5 is length-delimited and binary-safe, including NUL and high
bytes. The encoder grows its buffer geometrically and the decoder copies byte
ranges in blocks. Limits are 4,096 frames, 65,536 graph nodes/domain entries,
64 cloud dependencies per node, 256 active clouds per graph and 16 MiB encoded
bytes.

Version 5 extends version 4 by persisting `CloudLookup.UseScoring` explicitly
(supporting independent `cloud-hints` vs `cloud-scoring` vs `cloud-wfc` modes).
Version 4 extends version 3 by persisting per-node cloud bindings (`CloudId`,
`PriorCloudId`, `CloudDependencies`), graph cloud metadata (`ActiveClouds`,
`CloudReads`, `CloudLimited`), and `CloudLookup`/`CloudMask` options (defaulting
`UseScoring := Enabled` when decoding v4 blobs).
`TContextSnapshot.Version` records the decoded wire version (`3`, `4` or `5`,
with `0` defaulting to version `5` unless the snapshot carries an authentic
version 3 or version 4 `ctx-*` reference). `EncodeContextSnapshot` and
`TContextStore.Add` preserve the exact version 3 or version 4 wire
representation and reference digest for unchanged checkpoints so direct, stored
and separate-process re-exports remain readable on restart without silently
rewriting old branches. `DecodeContextSnapshot`, `TContextStore.Add`,
`ContinueContext` and `RebindContext` accept versions 3, 4 and 5 (validating
each version's `ctx-*` digest using its own encoding, rejecting cloud state on
version 3 and rejecting `UseScoring <> Enabled` on version 4). Continuing or
rebinding from a version 3 or version 4 parent always publishes a new version 5
snapshot whose `ParentReference` points to the immutable parent checkpoint.
Callers that want an upgraded checkpoint without adding a turn can call
`MigrateContextSnapshot`, which creates a new version 5 identity referencing the
original checkpoint as `ParentReference` and is idempotent on version 5 inputs.
On cross-revision `ContinueContext` or `RebindContext`, revision-local cloud and
island bindings are stripped and reconstructed solely from immutable authored
frame bytes; neutral rebinds carry empty `Nodes` and `ActiveClouds`.
A snapshot is accepted only when its complete encoding, including the 68-byte
`ctx-*` reference, fits the byte limit. Decode, store, continuation and
rebinding share the same graph, frame, cloud, identity and option validation.

The `ctx-*` reference is SHA-256 over a canonical encoding with the reference
field empty. Decode and `TContextStore.Add` recompute it. They also reject:

- non-finite graph scores and stop chances outside `0..1`;
- negative counters or generation/lookup limits, and `MaxRounds < 1`;
- forward or out-of-range parent links;
- graph/snapshot identity disagreement, invalid enums, trailing bytes, and
  malformed frame order.

Earlier snapshot versions below version 3 are intentionally not interpreted
because they lack fields required to prove the current invariants. A service
upgrading pre-v3 data should replay its original authored turns against a pinned
revision and publish a new version 5 snapshot.

Snapshots and store reads are deep copies, so sibling branches cannot mutate a
parent or one another. The in-memory store is neither an account boundary nor
thread-safe; a service must enforce ownership and synchronization.

## Service persistence path

M13 and M15 should keep normalized immutable caller and Muse turns in their
service database. For each request, authorize and pin the model revision, read
the required authored byte slices, then call `Generate` for a fresh or rebound
revision or `ContinueGraph` for a same-revision parent with reusable graph
state. Store the returned graph with the new Muse turn before atomically moving
the branch tip. This path avoids rebuilding and hashing the entire conversation
blob on every turn.

`TContextSnapshot` remains the portable checkpoint, restart fixture and native
convenience API. A service may create one at an explicit checkpoint or export
boundary. Its content digest identifies the checkpoint and does not authorize
access to the underlying turns. Snapshot encoding is linear in history size,
so it should not be the service's per-turn persistence format.

## Native evidence

`muse.sessions` covers explicit/session parity, fork isolation, restart,
authorship and per-turn metadata, no-candidate retry behavior, binary frames,
digest forgery, invalid numeric/options data, revision rebinding, framed
two-turn `clsHistory` branching and unavailable readers. Its `emit` and
`verify` modes exercise a restart in separate processes, including authentic
v3 checkpoints and `.v5child` lineage artifacts.

`muse.pipeline` trains and publishes two real Argo revisions, saves two branches,
forked from one shared parent for `dawn` and `train`, reopens them cold, and
obtains distinct NUL/high-byte replies from the same follow-up prompt. The target
revision has different learned island membership. Every resumed binding is read
back from that target, the shared parent remains byte-identical, and branching
does not alter the immutable Argo manifest.
