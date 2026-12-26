# Muse native service, accounts and harness API (M13–M19)

The Muse native service wraps `muse.model`, `muse.clouds`, `muse.generation`,
`muse.context` and `muse.revisions` over pinned Argo v2 and v3 readers behind
built-in accounts, owner-scoped multi-chat workspaces, contextual branching,
admin source collections, durable learning jobs, release controls, an atomic
single-file store and an explicit loopback HTTP wire contract. The same-origin
Nyx browser harness (`docs/browser.md`) consumes this API directly; only the
native process accesses Argo storage.

To serve the [linked Themis experiment](prompt-links.md#prepare-and-serve-a-linked-model),
specify `--themis-base`, `--themis-model` and `--themis-revision` together.
Only that model and revision use the alternate generator. Existing API
and snapshot formats remain unchanged. Add `--themis-trust FILE` to bind an
explicit calibration graph to that same model and revision. Startup rejects a
missing value, a trust option without the three Themis options, or a graph with
a different model/revision identity. Without the override, the pinned reader's
matching revision trust is used. Keep all model files private.

The matching engine enables [Katoptron](katoptron.md) with adaptive
inspection. Use `--katoptron-inspector linked` (default) or `sampled`.
`--katoptron-passes` takes an integer from 0 to 8. Zero bypasses reflection.
The default ceiling is eight and the graph may stabilize sooner. Both
options require the same three Themis options. Revisions outside that
binding continue to use the normal Argo path.

## Architecture and dependency boundary

- `src/muse.service.crypto.pas` — pure Pascal RFC 7693 BLAKE2b, RFC 9106
  Argon2id v1.3 (`TArgon2idPasswordHasher`, default OWASP `m=19456, t=2, p=1`,
  PHC string encoding), OS CSPRNG (`BCryptGenRandom` on Windows,
  `/dev/urandom` on POSIX), SHA-256 session token digests and constant-time
  comparisons.
- `src/muse.service.store.pas` — single-transaction durable binary store
  (`MUSESVC1` Format 3 + trailing SHA-256 integrity envelope), protected by an
  OS file lease (`muse.lifecycle.lock`) and atomic temp-file + flush + replace
  writes.
- `src/muse.service.pas` — `TMuseService` core implementing accounts, roles,
  session invalidation, per-model manager/Argo root registration, owner-scoped
  branches/search/pagination/archive/delete, contextual cross-revision/model
  branching, atomic turn commit with idempotent `request_id`, lossless
  v3/v4/v5 checkpoint import/export, admin source collections, durable
  background learning jobs, guarded release controls and orphan-pin recovery.
  Free of HTTP, UI and WFC imports.
- `src/muse.service.http.pas` — `TMuseServiceHttpHandler`,
  `TMuseServiceHttpServer` and `TMuseServiceHttpClient` implementing the
  loopback JSON + Base64 wire contract and optional same-origin static
  `WebRoot` hosting. Only `src/argo.remote.server.pas` and
  `src/muse.service.http.pas` are allowed to import `httpdefs`/`fphttpserver`
  under `src/`.
- `tools/muse.serviced.lpr` — standalone loopback HTTP service daemon binding
  strictly to `127.0.0.1`, with optional `--web-root <dir>` static hosting.

## Security, accounts and ownership

1. **One-time local admin bootstrap.** `POST /v1/bootstrap-admin` (or CLI flags
   `--bootstrap-admin` + `--bootstrap-password-file`) initializes the first
   administrator account once. Any second bootstrap attempt returns
   `409 Conflict` (`status: "conflict"`).
2. **Passwords and sessions.** Passwords are stored exclusively as salted
   Argon2id PHC strings. Login sessions issue 256-bit random bearer tokens and
   persist only their SHA-256 digests paired with the account's `session_epoch`.
   Sign-out revokes that session; password reset, role changes and account
   disablement increment `session_epoch`, immediately invalidating all prior
   sessions without deleting any saved branches, turns or checkpoints.
3. **Authorization before resolution.** Every branch, turn, history, diagnostic
   and `ctx-*` checkpoint operation authorizes ownership against the signed-in
   caller before resolving or disclosing whether a handle exists. Foreign and
   nonexistent handles both return `403 Forbidden` with the exact same opaque
   error message (`"Resource is not accessible for this account"`).
4. **Administrator isolation.** Administrative privileges authorize account
   management, model registration and orphan-pin recovery only. Administrators
   have **zero** access to another user's private branches, turns, reply graphs,
   history, diagnostics or checkpoints.
5. **Server-side secrets and paths.** Credentials, Argon2id password hashes,
   bearer token digests, Argo peer credentials and local filesystem paths
   (`ServiceRoot`, `ManagerRoot`, `ArgoRoot`) stay strictly server-side and are
   never emitted on the wire.
6. **Loopback transport and same-origin static hosting.**
   `TMuseServiceHttpServer` and `muse.serviced` bind only to `127.0.0.1`.
   `TMuseServiceHttpClient` accepts only `http://127.0.0.1:<port>` or
   `http://localhost:<port>`, disables HTTP redirects and enforces bounded
   response streams. When `--web-root <dir>` (or `WebRoot`) is configured,
   non-`/v1/*` `GET` requests serve static browser assets from that directory
   without requiring `X-Muse-Protocol`, while `/v1/*` routes always enforce
   `X-Muse-Protocol: 1`. Static resolution rejects `..`, `\`, `%2e`, `%5c`,
   `%2f`, `%00`, hidden dotfiles, symlinks/reparse points, files over 16 MiB
   and non-allowlisted extensions (`.html`, `.js`, `.css`, `.svg`, `.json`,
   `.png`, `.ico`, `.txt`, `.map`) with `404 Not Found`. Every static response
   sends:
   - `Content-Security-Policy: default-src 'self'; script-src 'self';
     style-src 'self'; connect-src 'self'; object-src 'none'; base-uri 'none'`
   - `X-Content-Type-Options: nosniff`
   - `Cache-Control: no-store`
   - `Referrer-Policy: no-referrer`
   - `X-Frame-Options: DENY`

## Wire protocol and binary framing

Every HTTP request must carry `X-Muse-Protocol: 1`. Every JSON response sets
`Cache-Control: no-store`, `Content-Type: application/json; charset=utf-8` and
`X-Muse-Protocol: 1`, and includes explicit `"status"` and `"error"` fields.
No Pascal pointers or raw records appear on the wire.

All raw byte payloads (`PromptBytes`, `ReplyBytes`, `TReplyNode` spans and
Context snapshots) are transported as RFC 4648 Base64 paired with an explicit
nonnegative integer `byte_length` (or `reply_byte_length`).

- Empty frames (`byte_length: 0`, `payload_base64: ""`) are preserved as valid
  zero-byte inputs and outputs.
- All 256 byte values (`0x00..0xFF`), including embedded NULs and invalid UTF-8
  sequences (such as `tests/fixtures/bytes.md`), round-trip verbatim.
- Any missing, negative, non-integer or mismatched `byte_length`, or invalid
  Base64 string, is rejected cleanly with `400 Bad Request`
  (`status: "invalid_request"`) before invoking inference or mutating state.
- New and continued turns use [the default ensemble](stopping.md#default-policy-and-provider-registry)
  with the [calibration](trust.md#calibrating-the-default) of the pinned
  revision. Native and HTTP service requests share the same policy. Opening
  browser options preserves the initial Cloud WFC settings until edited.
- For generate and fork, `adaptive_work: true` at the request root opts into
  [adaptive search](katoptron.md#adaptive-search). Omit numeric options to
  use automatic allowances. Supplied maxima lower the corresponding ceilings.
  `options.seed` and cloud switches still apply. The response and saved
  turn include the actual numeric options. Retry the original request
  unchanged. Switching modes under the same request ID creates a conflict.
  Omitting the flag preserves existing API behavior. Native callers set
  `AdaptiveWork` and, for partial overrides, start with
  `AdaptiveWorkLimits(DefaultGenerationOptions)` and set `UseOptions`.
- A bound Themis generator feeds the same provider votes and trust through its
  output-graph WFC ranking. It no longer bypasses the stopping ensemble. See
  the [shared stopping path](shared-stopping.md).
- Every generation request binds an exact `model_id` and `revision_id`; a
  missing revision returns `404 Not Found` (`status: "not_found"`) and never
  falls back silently to a default revision.

### Status mapping

| `TServiceStatus` | Wire `"status"` | HTTP code |
| --- | --- | --- |
| `ssOk` | `"ok"` | `200` |
| `ssInvalidRequest` | `"invalid_request"` | `400` |
| `ssUnauthorized` | `"unauthorized"` | `401` |
| `ssForbidden` | `"forbidden"` | `403` |
| `ssNotFound` | `"not_found"` | `404` |
| `ssConflict` | `"conflict"` | `409` |
| `ssIncompatible` | `"incompatible"` | `422` |
| `ssNoCandidate` | `"no_candidate"` | `422` |
| `ssUnavailable` | `"unavailable"` | `503` |
| `ssDamaged` | `"damaged"` | `500` |
| `ssInternalError` | `"internal_error"` | `500` |

### Endpoints

| Method | Path | Auth | Purpose |
| --- | --- | --- | --- |
| `GET` | `/v1/health` | None | Protocol readiness probe (`status`, `protocol`) |
| `POST` | `/v1/bootstrap-admin` | Local one-time | Create initial administrator account |
| `POST` | `/v1/auth/sign-in` | Credentials | Verify Argon2id password, issue bearer token |
| `POST` | `/v1/auth/sign-out` | Bearer | Revoke current session token |
| `GET` | `/v1/auth/me` | Bearer | Return caller's public account metadata |
| `POST` | `/v1/admin/accounts` | Admin | Create ordinary (`user`) or `admin` account |
| `GET` | `/v1/admin/accounts` | Admin | List accounts (never exposes password hashes) |
| `POST` | `/v1/admin/accounts/reset-password` | Admin | Reset password and invalidate sessions |
| `POST` | `/v1/admin/accounts/role` | Admin | Change role and invalidate prior sessions |
| `POST` | `/v1/admin/accounts/enabled` | Admin | Enable/disable account and invalidate sessions |
| `POST` | `/v1/admin/models` | Admin | Register `(model_id, manager_root, argo_root)` |
| `POST` | `/v1/admin/pins/recover` | Admin | Audited orphan-pin recovery and reconciliation |
| `GET` | `/v1/models` | Bearer | List registered models and revision IDs (no paths) |
| `POST` | `/v1/branches` | Bearer | Create branch (`model_id`, `revision_id`, opt `title`) |
| `GET` | `/v1/branches` | Bearer | List/search owned chats (`?q=`, `?include_archived=1`) |
| `POST` | `/v1/branches/get` | Bearer | Fetch one caller-owned branch (`branch_id`) |
| `POST` | `/v1/branches/turns` | Bearer | Paginate turns (`offset`, `limit`, `total`) |
| `POST` | `/v1/branches/<id>/rename` | Bearer | Rename an owned branch (`title`) |
| `POST` | `/v1/branches/<id>/archive` | Bearer | Archive or restore an owned branch |
| `POST` | `/v1/branches/<id>/delete` | Bearer | Soft-delete branch (preserves child turns) |
| `POST` | `/v1/branches/fork` | Bearer | Fork owned turn onto target model/revision |
| `POST` | `/v1/turns/get` | Bearer | Fetch one owned turn, graph and diagnostics |
| `GET` | `/v1/turns/<id>/checkpoint` | Bearer | Export owned turn checkpoint by path ID |
| `POST` | `/v1/generate` | Bearer | Run pinned Argo v2/v3 start/continue/rebind |
| `POST` | `/v1/checkpoints/import` | Bearer | Import validated Context v3/v4/v5 checkpoint |
| `POST` | `/v1/checkpoints/export` | Bearer | Export checkpoint by `turn_id`/`graph_ref` |
| `POST` | `/v1/admin/collections` | Admin | Create source collection (`model_id`, `name`) |
| `GET` | `/v1/admin/collections` | Admin | List collections (optional `?model_id=`) |
| `GET` | `/v1/admin/collections/<id>` | Admin | Fetch one source collection and its items |
| `POST` | `/v1/admin/collections/<id>/uploads/start` | Admin | Start chunked upload |
| `POST` | `/v1/admin/collections/<id>/uploads/<uid>/chunk` | Admin | Append B64 chunk |
| `POST` | `/v1/admin/collections/<id>/uploads/<uid>/finish` | Admin | Finalize SHA-256 |
| `POST` | `/v1/admin/collections/<id>/sources/remove` | Admin | Remove collection source |
| `POST` | `/v1/admin/collections/<id>/diff` | Admin | Diff collection vs `base_revision` |
| `POST` | `/v1/admin/collections/<id>/selections` | Admin | Freeze immutable selection (no job) |
| `GET` | `/v1/admin/selections` | Admin | List frozen selections (`?model_id=`) |
| `GET` | `/v1/admin/selections/<id>` | Admin | Fetch one immutable frozen selection |
| `POST` | `/v1/admin/jobs` | Admin | Start learning job (`rebuild`/`incremental`) |
| `GET` | `/v1/admin/jobs` | Admin | List learning jobs (optional `?model_id=`) |
| `GET` | `/v1/admin/jobs/<id>` | Admin | Poll job status, timings and build stats |
| `POST` | `/v1/admin/jobs/<id>/cancel` | Admin | Cancel a queued or running learning job |
| `GET` | `/v1/admin/models/<m>/revisions` | Admin | List revisions, validation and pins |
| `POST` | `/v1/admin/models/<m>/publish` | Admin | Guarded CAS publish (`expected_default`) |
| `POST` | `/v1/admin/models/<m>/rollback` | Admin | Guarded CAS rollback (`expected_default`) |
| `POST` | `/v1/admin/models/<m>/collect` | Admin | Collect unreferenced model artifacts |
| `GET` | `/v1/admin/models/<m>/audit` | Admin | List durable release/collect audit entries |

## Outcome, atomicity and durability

Generation outcomes follow the
[context outcome contract](context.md#outcome-and-persistence-contract):

- **Atomic commit and idempotent retry.** On `csReady`, the immutable turn,
  authored prompt/reply bytes, full `TReplyGraph` (including cloud bindings and
  diagnostics), generation options, snapshot checkpoint and branch tip update
  commit together in one locked store transaction. If commit fails midway, the
  prior parent and branch tip remain untouched and resumable; retrying with the
  same `request_id` commits once (`idempotent_replay: false`), and subsequent
  replays return the exact committed turn (`idempotent_replay: true`) with zero
  duplication. A nonempty `request_id` is unique per owner. Use a fresh
  ID for each new action. Replay the original branch and parent selectors
  exactly, including any omissions. The request identity includes the model,
  pinned revision, prompt bytes, rebind operation and effective generation
  options. Explicit defaults and omitted defaults agree. A changed request
  returns `409 Conflict`. Lookup happens before inferring a mutable tip and
  again under the commit lease. An empty request ID disables replay.
  Deleting the original conversation retires its turn and fork request IDs.
  Replaying one returns `409` even when a child still needs the inherited turn.
- **Branch concurrency.** A parent on an existing branch must match its tip.
  An empty branch has no parent. Pass the exact tip to detect intervening writes.
  Refresh on conflict. To fork from an earlier turn, omit `branch_id` and
  send the owned parent turn ID. An import into a populated branch must
  reference its tip's snapshot. Import into a new branch to preserve a
  detached checkpoint with an external parent.
- **Completed empty output vs hard state exhaustion.** A completed empty answer
  returns `200 OK` with `status: "ok"`, `committed: true`, `has_candidate: true`,
  `reason: "complete"`, `reply_byte_length: 0`, `reply_base64: ""`. Hard WFC
  cloud state exhaustion (`max_active_states: 1`) returns `422` with
  `status: "no_candidate"`, `committed: false`, `has_candidate: false`,
  `reason: "budget"`, `diagnostic.generation.budget: "extent"`,
  `diagnostic.generation.search_limited: true`, `graph.cloud_limited: true` and
  zero graph nodes.
- **Complete with a limited search.** A complete committed candidate
  can also report `search_limited: true`. Display its bytes as a finished
  reply and keep the limitation visible separately.
- **Damaged read.** A corrupt pack returns HTTP 500 with `status: "damaged"`.
  Keep the old tip and show no new reply. The original request can commit
  after repair of the pinned revision. An unavailable reader is a separate
  outcome.
- **Mid-turn unavailable storage.** When a later read returns `rsUnavailable`
  after a valid partial candidate was formed, the service commits the exact
  best-effort bytes with `reason: "unavailable"`,
  `diagnostic.generation.lookup_unavailable: true` and
  `diagnostic.generation.read_status: "unavailable"` on the requested revision
  without repinning.
- **Lossless v3/v4/v5 checkpoints.** Importing an authentic Context v3 (`513 B`)
  or v4 (`565 B`) checkpoint preserves its exact canonical wire bytes and
  `ctx-*` digest on export. Continuing from a v3/v4 checkpoint publishes a
  Context v5 child referencing the unchanged parent digest across restarts.
- **Audited orphan-pin recovery.** `POST /v1/admin/pins/recover` returns the
  exact `TArgoRecoveryOutcome` (`failed_before_removal`,
  `removed_pending_audit`, `recovered`, `reconciled`, `already_recovered`). A
  completion-audit flush failure after pin deletion returns HTTP `500` with
  `outcome: "removed_pending_audit"` until retried and reconciled.

- **Workspace lifecycle, search and lineage (M15–M16).** Listing, searching
  (`?q=`, `?include_archived=1`) and turn pagination (`offset`, `limit`,
  `total`) read only the service metadata store without opening Argo packs.
  `GET /v1/branches` omits archived chats unless `include_archived=1` is set.
  Deleting a parent branch hides it from direct access and search while
  preserving inherited turns and revision pins for any surviving child branch.
  `POST /v1/branches/fork` binds a new branch from an owned turn onto a target
  model/revision with strict `byte_length` validation, idempotent `request_id`
  replay and fail-closed aborts that leave zero partial branches on error.
- **Collections, durable jobs and release controls (M17–M19).** All
  `/v1/admin/collections*`, `/v1/admin/selections*`, `/v1/admin/jobs*` and
  `/v1/admin/models/<m>/*` routes require administrator privileges and return
  `403 Forbidden` to ordinary users. Chunked uploads validate `byte_length`
  per chunk and SHA-256 at finish, honoring `reserved_for_eval` exclusion
  across diffs, immutable frozen selections and training jobs. Learning jobs
  record separate `learn_ms`, `persist_ms`, `validate_ms`, `peak_memory_bytes`
  and `TRevisionBuildStats`, and never alter the published default revision.
  `publish` and `rollback` enforce `expected_default` CAS (returning `409
  Conflict` with `current_default` and `audit` on stale default), and
  `collect` prunes unreferenced candidates while protecting the default, live
  chats, archived chats, surviving child ancestor lineages, active jobs and
  active Argo pins.

### Ownership and interrupted jobs

One service owns each storage root through `service.owner.lease` for its
lifetime, including worker shutdown. The shorter transaction lease still
protects individual store operations. A second service cannot claim the root
and reconcile jobs belonging to a live owner. On startup, a single durable
transaction marks interrupted queued and running jobs failed with a restart
reason. Jobs already awaiting cancellation become cancelled. Terminal jobs
retain their original results and timestamps. Startup stops if this state
cannot be persisted.

A frozen selection supplies the base revision unless the request names one.
The service verifies that effective revision before admitting the job. Check
the candidate and the published default before resubmitting interrupted work
under a new request ID. This recovery does not resume computation or infer
success from the presence of files. If collection succeeds but its audit
write fails, the operation reports an error and the removed files may already
be gone. Inspect the current retention state before trying again.

### Service state compatibility

The file keeps its `MUSESVC1` magic. Format 2 added a signature of the
original generation request per turn, and Format 3 adds M15 branch metadata
(`title`, `archived`, `deleted`, `parent_branch_id`, `fork_parent_turn_id`,
`updated_utc`) plus M17–M19 source collections, upload staging metadata,
frozen selections, durable learning jobs and release audit entries. The reader
accepts Formats 1 and 2 cleanly and upgrades to Format 3 on the next
successful write. A format 1 turn keeps its prior snapshot bytes and can be
read and exported. Its original selectors and operation cannot be
reconstructed reliably. Reuse of that request ID returns a conflict. Read the
saved turn before starting another action. Older daemons cannot open upgraded
state. Back up the stopped service's state before upgrading if rollback is
needed. The HTTP protocol stays at 1.

Each transaction currently reads and rewrites a complete state file.
The writer rejects a replacement over 128 MiB including its checksum or
more than 1,048,576 entries in a top-level collection. These bounds keep
the file readable by the same implementation. The file contains the full
checkpoint for each turn. Test long histories and abrupt interruption
before relying on the store for a larger installation.

## Synthetic example exchanges

### 1. Local admin bootstrap and sign-in

```http
POST /v1/bootstrap-admin HTTP/1.1
Host: 127.0.0.1:45101
X-Muse-Protocol: 1
Content-Type: application/json; charset=utf-8

{"username":"admin","password":"Synthetic#Admin!Password"}
```

```json
{
  "status": "ok",
  "error": "",
  "account": {
    "id": 1,
    "username": "admin",
    "role": "admin",
    "enabled": true,
    "session_epoch": 1,
    "created_utc": 1766592000
  }
}
```

### 2. Generation with explicit `byte_length` and Base64 payload

```http
POST /v1/generate HTTP/1.1
Host: 127.0.0.1:45101
X-Muse-Protocol: 1
Authorization: Bearer <opaque-session-token>
Content-Type: application/json; charset=utf-8

{
  "branch_id": "branch_1",
  "parent_turn_id": "turn_1",
  "request_id": "req_demo_001",
  "model_id": "v2-alpha",
  "revision_id": "rev1",
  "byte_length": 4,
  "payload_base64": "ZGF3bg==",
  "use_options": true,
  "options": {
    "seed": 42,
    "max_rounds": 16,
    "max_bytes": 256,
    "max_backtracks": 64
  }
}
```

```json
{
  "status": "ok",
  "error": "",
  "committed": true,
  "idempotent_replay": false,
  "turn_id": "turn_2",
  "branch_id": "branch_1",
  "parent_turn_id": "turn_1",
  "model_id": "v2-alpha",
  "revision_id": "rev1",
  "graph_ref": "ctx-...",
  "parent_graph_ref": "ctx-...",
  "snapshot_version": 5,
  "reply_byte_length": 1,
  "reply_base64": "WA==",
  "has_candidate": true,
  "reason": "complete"
}
```

### 3. Mismatched `byte_length` rejection

```http
POST /v1/generate HTTP/1.1
Host: 127.0.0.1:45101
X-Muse-Protocol: 1
Authorization: Bearer <opaque-session-token>
Content-Type: application/json; charset=utf-8

{
  "model_id": "v2-alpha",
  "revision_id": "rev1",
  "byte_length": 5,
  "payload_base64": "YmFzZQ=="
}
```

```json
{
  "status": "invalid_request",
  "error": "Declared byte_length disagrees with decoded payload length"
}
```

### 4. Opaque cross-user / admin private-graph denial

```http
POST /v1/turns/get HTTP/1.1
Host: 127.0.0.1:45101
X-Muse-Protocol: 1
Authorization: Bearer <admin-or-bob-token>
Content-Type: application/json; charset=utf-8

{"turn_id":"turn_2"}
```

```json
{
  "status": "forbidden",
  "error": "Resource is not accessible for this account"
}
```

## Running the CLI daemon and service tests

```powershell
# Run the M13 accounts and M15-M19 harness suites (Win32 and Win64)
./build.ps1 -Rebuild -Tests accounts,harness
./build.ps1 -Rebuild -Win64 -Tests accounts,harness

# Start the loopback daemon with same-origin browser UI hosting
./build/native/3.3.1/x86_64-win64/bin/muse.serviced.exe `
  --root E:\muse-service-data `
  --port 45101 `
  --web-root build/browser `
  --bootstrap-admin admin `
  --bootstrap-password-file E:\secrets\admin-bootstrap.txt

# Bind linked Themis plus an explicit matching stopping calibration
./build/native/3.3.1/x86_64-win64/bin/muse.serviced.exe `
  --root E:\muse-service-data `
  --port 45101 `
  --web-root build/browser `
  --themis-base E:\muse-data\themis\wiki-02 `
  --themis-model enwik8 `
  --themis-revision v61-011-90m `
  --themis-trust E:\muse-data\themis\adaptive-balanced.trust
```
