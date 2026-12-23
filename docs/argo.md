# Argo local model storage

Argo stores an immutable Muse revision as a small manifest and independently
verified objects. `TArgoStore` opens one exact revision and implements
`TMuseReader`. Opening reads the manifest only. A span or island lookup then
reads the relevant index root, one bounded leaf page and, for an island, one
island artifact.

## Layout and identity

The local layout is private to Argo.

```text
<root>/
  revisions/<revision-id>/manifest.argo
  objects/<sha256>.argo
```

Model and revision IDs use ASCII letters, digits, `.`, `_` and `-`. Learned
island IDs remain revision-local positive integers. Object names are lowercase
SHA-256 digests of their complete canonical bytes. Argo uses FPC's `fpsha256`
implementation. A manifest records format version 1, model and revision IDs,
island and link totals, maximum span length, and the digest and byte length of
the ID and span index roots.

Index leaves contain at most 64 entries. The ID index maps an island ID to its
artifact. The bytewise span index maps one length-delimited raw span to its one
owning island. Roots contain leaf ranges and verified object references. Island
artifacts retain all spans and links, including binary cue, given and value
fields. Numeric fields use fixed little-endian encoding. Strings and raw fields
use a 32-bit byte length followed by exact bytes.

## Writing and opening

`TArgoWriter.WriteModel` validates positive unique island IDs, unique spans and
existing link targets. It writes content-addressed objects first, then publishes
the revision manifest with a rename. An existing revision is never replaced.
Failure before the rename leaves the previous revisions readable. It can leave
unreferenced immutable objects, which later collection can remove safely.

`TArgoStore.Create(root, revision, capacity)` pins a reader to one revision.
`OpenStatus` distinguishes missing, unavailable, damaged and incompatible data.
`FindSpan` and `ReadIsland` return the same status vocabulary. Paths and offsets
do not cross the public reader boundary.

The alternate constructor accepts `IArgoArtifactTransport`. The transport reads
an exact revision, object kind, object ID and byte range with an expected total
size and digest. Local and remote transports therefore share the same verified
reader. Argo verifies complete objects again before admitting them to cache.

## Cache, costs and validation

Each reader has its own bounded least-recently-used cache. Capacity zero disables
cache reuse. Sharing one reader shares its cache. `ClearCache` drops cached bytes
without changing the pinned revision. `ResetStats` clears counters.

`TArgoReadStats` reports manifest, page and artifact reads, transport bytes,
decoded islands, cache hits, evictions and elapsed transport milliseconds. Cache
hits do not add transport bytes. Damaged or incomplete content never enters the
cache.

`FullValidation` explicitly walks both indexes and every island artifact, checks
span ownership, link targets and manifest totals, and verifies every referenced
size and digest. Normal reads remain demand-driven. Staging and publication
should require full validation rather than making every request scan a model.

## Retention

`RemoveRevision` removes only its manifest. Content-addressed objects may be
shared by other revisions. `CollectUnreferencedArtifacts` first resolves every
object reachable from the supplied retained revision IDs and removes only other
`.argo` objects. Callers must supply the complete retained set, including
published, rollback, session, branch and active-job revisions. A missing or
damaged retained revision stops collection before deletion.

The format does not encode a physical peer location. M12 can retrieve the same
object IDs remotely without changing learned identity or revision binding.
