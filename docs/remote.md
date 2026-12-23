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

The local manifest supplies the expected object size and SHA-256 digest.
`TArgoRemoteClient.FetchObject` downloads the whole bounded object, compares
the response metadata, recomputes SHA-256 with Free Pascal's maintained implementation
and publishes bytes only after both checks pass. A failed, partial, oversized
or corrupted response publishes no bytes.

Fetching whole objects allows the client to validate a trusted whole-object
digest. The M07 store can cache a verified object and satisfy smaller range
reads locally. Introducing remote byte ranges will require per-page digests or
a Merkle proof in a later format revision.

`TArgoRemoteArtifactTransport` plugs directly into `TArgoStore`. Its
constructor requires the revision, size and digest of the trusted manifest.
This trust anchor closes the otherwise circular problem of downloading the
manifest that describes the artifacts used to validate itself.

Requests are pinned to one explicit revision. There is no default-revision
request. Changing a model default while a read is in progress cannot redirect
the request to another revision.

Cancellation is checked before each bounded attempt. A cancellation that
arrives during a blocking socket operation takes effect after that operation's
connect or I/O timeout. The client does not claim immediate socket preemption.
The maximum attempts setting is capped at four, so a stalled peer remains
bounded by the configured connect and I/O timeouts across those attempts.

## Peer allowlist

The peer reads a six-field UTF-8 file.

```text
revision-v3|island-bridge|island|bridge.island|20|<sha256>
```

The fields are revision ID, object ID, kind, root-relative path, exact size and
SHA-256. Paths remain private to the peer. The peer rereads and hashes the file
on every response, which catches damage after startup. The allowlist itself
should be generated from a fully validated, immutable Argo revision.

## Build and loopback verification

Compile with the same checked options as the native build.

```powershell
New-Item -ItemType Directory -Force -Path build/m12 | Out-Null
fpc -B -Mdelphi -Sa -Cr -Co -Ci -gl -Fusrc `
  -FUbuild/m12 -FEbuild/m12 tools/argo.peer.lpr
fpc -B -Mdelphi -Sa -Cr -Co -Ci -gl -Fusrc -Fusrc/internal `
  -Fuvendor/wfc/src `
  -FUbuild/m12 -FEbuild/m12 tests/muse.remote.lpr
./build/m12/muse.remote.exe build/m12/runtime ./build/m12/argo.peer.exe
```

The test starts real loopback peer processes and covers exact retrieval,
authorization failure, missing and wrong revision IDs, trusted-manifest
mismatch, a corrupted server file, cancellation, read timeout and disconnect.
It also rejects a direct non-loopback HTTPS endpoint. The final case opens a
real `TArgoStore` over the remote transport, performs a two-island generation,
compares output and decision graph with a local store and fully validates the
remote revision.

On the checked i386-win32 run the cold generation made six requests, received
512 response bytes and recorded 15 ms. The immediate warm generation made no
requests, received no bytes and recorded no additional remote time. The store
reported 57 cache hits after full validation. These are diagnostic observations
from one loopback run, not cross-machine performance claims.

The pinned-reader check models publication by changing a separate default
revision pointer from v3 to v4 after the remote v3 reader is open. A second
generation through that reader stays on v3 and is byte-and-graph identical.
M11 owns the durable publication transaction itself.

The loopback run proves process and protocol behavior. It does not establish
the M12 real-machine latency or mTLS evidence. Run the same client through a
configured mTLS tunnel to a peer on a second machine before making that claim.
Record network bytes and elapsed time from the result separately from Muse
generation time.
