# Argo remote artifact transport

The M12 draft moves immutable model artifacts between Argo processes.
Prompts, reply graphs, candidates, accounts and sessions remain local. Each request
contains only a protocol version, model revision ID, object ID and object kind.

## Security boundary

The included peer binds only to `127.0.0.1`. The client accepts only an
`http://127.0.0.1:<port>` or `http://localhost:<port>` endpoint and requires
an explicit transport assurance setting.

- `ataTestLoopback` is restricted to automated tests on one machine.
- `ataMutualTLSTunnel` declares that the loopback endpoint is the local end of
  a separately maintained, mutually authenticated TLS tunnel. The remote end
  of that tunnel must connect to the peer's loopback listener.

The native client does not terminate TLS. A tunnel
such as stunnel, HAProxy or an equivalent maintained mTLS proxy must enforce
the client certificate, server certificate, chain, hostname and TLS policy.
The client disables HTTP redirects so the bearer credential cannot follow a
redirect to another endpoint.

The bearer token is a second authorization boundary inside the tunnel. Give
each configured peer a generated high-entropy token and protect it like a
password. Pass its protected one-line file with `--token-file`. It does not
belong in the process command line. The peer additionally authorizes the exact
revision, kind and artifact ID against its allowlist.

## Trusted object flow

The caller-supplied trust-anchor file supplies the manifest size and SHA-256;
the validated manifest supplies those values for every other object.
`TArgoRemoteClient.FetchObject` downloads the whole bounded object, compares
the response metadata, recomputes SHA-256 with Free Pascal's maintained implementation
and publishes bytes only after both checks pass. A failed, partial, oversized
or corrupted response publishes no bytes.

Fetching whole objects allows the client to validate a trusted whole-object
digest. The M07 store can cache a verified object and satisfy smaller range
reads locally. Introducing remote byte ranges will require per-page digests or
a Merkle proof in a later format revision.

The optional `--audit-file` record is written only after successful
authorization. It includes the route, protocol and object identifiers, with
delimiter and newline characters replaced before writing. It flags query,
body or unrecognized custom header presence without recording those values.
The authorization field records presence only. The loopback test checks both
an unauthorized delimiter-injection attempt and the audit using distinctive
prompt and history bytes. Protect this file as operational metadata.

`TArgoRemoteArtifactTransport` plugs directly into `TArgoStore`. Its
constructor requires the revision, size and digest of the trusted manifest.
This trust anchor closes the otherwise circular problem of downloading the
manifest that describes the artifacts used to validate itself.

Requests are pinned to one explicit revision. There is no default-revision
request. Changing a model default while a read is in progress cannot redirect
the request to another revision.

Opening `TArgoStore` acquires a peer-side revision pin before reading the
manifest and releases it when the reader is destroyed. Peer garbage collection
therefore retains a revision during an active remote reader, including across
a concurrent publication. Pin acquisition takes the shared storage lease and
collection takes it exclusively; pin release is a lock-free deletion with
bounded retries after the reader stops using the revision.

`POST /v1/pin` carries a caller-generated `X-Argo-Operation` identifier bound on
the peer to the authenticated bearer-token digest and revision ID. The peer
persists the operation binding durably in the pin record and echoes
`X-Argo-Operation` on `201 Created`, so replaying an interrupted acquisition
with the same operation ID (including after a peer restart) returns the exact
same durable pin token without stranding a second pin. Reusing an operation ID
for a different revision returns `409 Conflict`. Ambiguous pin acquisitions
without an operation ID are never automatically replayed by the client.

Pins deliberately fail closed. If a client disappears before `DELETE /v1/pin`,
the peer restarts, or a release request cannot be confirmed, the durable pin is
retained indefinitely and collection keeps the revision. Muse does not apply a
time-to-live because an expired lease could delete objects beneath a slow but
live reader. Operators may inspect active pins with `TArgoWriter.ListPinRecords`
and remove a confirmed abandoned pin with `TArgoWriter.RecoverOrphanPin` (which
appends a flushed entry to `pins/recovery.audit`) only after independently
confirming that no reader still owns that token. An unreadable, directory or
malformed pin entry blocks collection and revision removal until repaired; it
never causes an early unpin. New pins are flushed to a unique temporary file and
published atomically without overwrite while holding the storage lease.

Cancellation is checked before each bounded attempt. A cancellation that
arrives during a blocking socket operation takes effect after that operation's
connect or I/O timeout. The client does not claim immediate socket preemption.
The maximum attempts setting is capped at four, so a stalled peer remains
bounded by the configured connect and I/O timeouts across those attempts.

## Peer allowlist

The peer reads a six-field UTF-8 file into an exact-key index.

```text
revision-v3|island-bridge|island|bridge.island|20|<sha256>
```

The fields are revision ID, object ID, kind (`manifest`, `index`, `island` or
`cloud`), root-relative path, exact size and SHA-256. Paths remain private to
the peer. Version 3 cloud-bearing revisions export their cloud index pages as
`index` and cloud packs (`ARGOCLD1`) as `cloud`, using the same SHA-256
verification, caching, pinning, multi-revision reload and collection rules as
island packs. Version 2 and version 3 revisions can be exported and served
simultaneously from one peer allowlist. Generate the allowlist and its
manifest trust anchor only from a fully validated immutable revision:

```powershell
./build/m12/argo.export-peer.exe --root E:\models\argo `
  --revisions revision-v2,revision-v3 --primary revision-v3 `
  --allowlist E:\argo-peer\allowlist.txt `
  --anchor E:\argo-peer\revision-v3.anchor
```

The exporter rejects duplicate revision IDs, pins every listed revision for
the complete validation, enumeration and publication interval, and atomically
replaces the complete allowlist. Publication uses a GUID-named temporary file,
flushes its contents, then performs an atomic replace. `--primary` selects the
revision represented by the trust anchor; it does not create a server-side
default. The older single-revision `--revision` form remains available for
isolated deployments.

An authenticated `POST /v1/reload` validates a new index before swapping it
into service. A failed reload leaves the prior index active. Reload acquires
its control lock and durable pin guard without holding the artifact-read index
lock, so concurrent `GET /v1/artifact` traffic never stalls behind a storage
lease wait. A reload that omits any actively pinned revision is rejected
deterministically with HTTP `409 Conflict` (`arsWrongRevision`, not retried); an
invalid allowlist file returns `422`; `503` is reserved for transient storage or
lease unavailability. After active readers release their pins, the same prepared
index can be reloaded. Missing objects always return the same not-found result;
the peer does not reveal that an object exists under another revision. Every
artifact and management request must carry the supported `X-Argo-Protocol`
version. Transient socket drops, timeouts and `503` responses on idempotent
management operations (`DELETE /v1/pin`, `POST /v1/reload`, and `POST /v1/pin`
with `X-Argo-Operation`) retry within the client's bounded attempt and timeout
policy, resetting per-attempt errors and preserving `arsTimeout` classification.

## Build and loopback verification

Compile with the same checked options as the native build.

```powershell
New-Item -ItemType Directory -Force -Path build/m12 | Out-Null
fpc -B -Mdelphi -Sa -Cr -Co -Ci -gl -Fusrc `
  -FUbuild/m12 -FEbuild/m12 tools/argo.peer.lpr
fpc -B -Mdelphi -Sa -Cr -Co -Ci -gl -Fusrc `
  -FUbuild/m12 -FEbuild/m12 tools/argo.export-peer.lpr
fpc -B -Mdelphi -Sa -Cr -Co -Ci -gl -Fusrc -Fusrc/internal `
  -Fuvendor/wfc/src `
  -FUbuild/m12 -FEbuild/m12 tests/muse.remote.lpr
./build/m12/muse.remote.exe build/m12/runtime ./build/m12/argo.peer.exe
```

The test starts real loopback peer processes and covers exact retrieval,
authorization failure, missing and wrong revision IDs, trusted-manifest
mismatch, a corrupted server file, cancellation, read timeout and disconnect.
It also checks management protocol enforcement, post-authorization audit
privacy, pin-safe failed reload recovery, duplicate export rejection,
simultaneous v1/v2 and v2/v3 cloud-bearing readers served by one multi-revision
allowlist, remote verified `FindCloudsBySpan`/`ReadCloud` (with zero island
opens and zero network requests on warm repeat) and corrupted cloud pack
rejection. It rejects a direct non-loopback HTTPS endpoint. The final case opens a
real `TArgoStore` over the remote transport, performs a two-island generation,
compares output and decision graph with a local store and fully validates the
remote revision.

A representative checked loopback run made five cold object requests (540
bytes) and zero further requests for the warm generation. Exact timings are
printed by each run because they depend on the host. Tests compare the full
reply graph and diagnostics, including the search-limited flag. During a
delayed v1 read the parent stages v2, prepares a v2-only index, and proves that
reload refuses to evict pinned v1. It then publishes v2 and collects. The peer
pin keeps v1 available until release; reload and collection succeed afterward.

## Release procedure

1. Validate every staged and retained revision on each serving host and export
   one complete multi-revision allowlist plus the primary manifest trust
   anchor. Include the prior revision wherever it still has readers. Keep the
   anchor under authenticated release control independent of the data endpoint.
2. Publish the complete allowlist atomically on each peer and request
   authenticated reload. Verify the pinned manifest and all required
   artifacts from a client before the guarded default switch. On failure
   retain the old release and restore its index on changed peers.
3. Keep old objects while any reader, branch, job or rollback policy needs
   them. Coordinate retirement across all hosts before changing allowlists
   and collecting. The draft implements peer-local retention. A service
   must coordinate this sequence across machines.
4. Preserve the detailed remote status for an administrator via
   `LastRemoteStatus`. Cancellation, timeout and authorization failure
   reach ordinary callers as unavailability. Avoid exposing peer paths,
   tokens or the existence of another account's resources.

Physical deployment remains unverified. Before claiming readiness run this
through a mutually authenticated tunnel on two hosts. Record certificate
checks, output and graph parity, network bytes and elapsed time separately
from generation time. Repeat a delayed read across publication and collection.
