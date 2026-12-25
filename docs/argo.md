# Argo local model storage

Argo stores an immutable Muse revision as a small manifest and independently
verified objects. `TArgoStore` opens one exact revision and implements
`TMuseReader`. Opening reads the manifest and, when present, the local
calibration header and page directory. A span or island lookup then
reads the relevant index root, one bounded leaf page and, for an island, one
bounded island-pack artifact.

Argo v4 stores stopping evidence inline, including island flow, fragment
counts, follower masks, cloud acceptance, obligations and conditional
terminal links. Acceptance cannot exceed the cloud's stop count and
empty acceptance cannot exceed all acceptance. The writer rejects v4-only
island evidence on a legacy record that would omit it. Older v2 and v3
revisions remain readable. A [provider trust graph](trust.md) is a separate
artifact pinned to the model and revision. The optional local file lives
at `revisions/<revision>/adaptive-soft-v1.trust`. Its absence starts the
ensemble without learned weights. Invalid headers and foreign identities
fail the open. The reader pins one graph for its lifetime. Trust pages are
verified on demand. The model object transport does not ship this file.
Retiring the revision also removes its local calibration.

## Layout and identity

The local layout is private to Argo.

```text
<root>/
  revisions/<revision-id>/manifest.argo
  objects/<sha256>.argo
  pins/<reader-token>.pin
```

Model and revision IDs contain 1--128 lowercase ASCII characters from
`[a-z0-9_-]`. Windows device names are excluded. The validator is shared by
local storage, revision lifecycle code and remote peers. Learned
island IDs remain revision-local positive integers. Object names are lowercase
SHA-256 digests of their complete canonical bytes. Argo uses FPC's `fpsha256`
implementation. A manifest records format version 2 (island-only) or version 3 (islands plus
clouds), model and revision IDs, island and link totals, maximum span length,
and the digest and byte length of the ID and span index roots. Version 3
manifests append cloud and cloud-link totals, maximum cloud sequence byte
length, and optional verified references for the cloud ID root and span-to-cloud
root (empty iff `CloudCount = 0`).

Filesystem boundaries pass absolute paths through `NativePath`. Windows uses
the `\\?\` or `\\?\UNC\` extended-length form, so valid 128-character model
and revision IDs do not inherit the legacy `MAX_PATH` limit.

Index leaves contain at most 64 entries. The ID index maps an island ID to a
verified pack artifact plus a bounded byte slice. Packs hold at most 64 islands
and flush early before the 64 MiB object limit,
so a 100,000-island revision does not create 100,000 files. The bytewise span
index maps one length-delimited raw span to its one
owning island. Roots contain leaf ranges and verified object references. Island
artifacts retain all spans and links, including binary cue, given and value
fields and the link's maximum cue distance. Numeric fields use fixed
little-endian encoding. Strings and raw fields
use a 32-bit byte length followed by exact bytes.

When a revision includes clouds (`Length(Model.Clouds) > 0`), Argo writes
format version 3 using four additional verified object formats stored in the
same content-addressed `objects/<sha256>.argo` pool:

- Cloud records (`ARGOCLD1`, version 3), packed up to 64 clouds per
  `aokCloudPack` artifact (wire kind `'cloud'`, flushed before 64 MiB),
  recording sequential cloud ID (`1..CloudCount`), level (`>= 1`), kind
  (`ckSequence`, `ckContext`, `ckHybrid`), raw sequence bytes, support, signed
  `DescriptionGain`, optional placed 3D coordinates (±1,000,000), member spans
  with owning island IDs and weights (`0..1,000,000`), and directed cloud links
  (`ConditionCloud`, `TargetCloud`, `TargetIsland`, `TargetSpan`, scope,
  evidence counts, distance bounds, weight and hard/soft flag). A nonempty
  `TargetSpan` strictly requires `TargetIsland > 0` owning that span; pure
  cloud-only links (`TargetCloud > 0`, `TargetIsland = 0`) must carry an empty
  `TargetSpan`.
- Cloud ID index (`ARGOCIR1` root / `ARGOCIL1` leaf, version 3), mapping each
  cloud ID to its verified cloud pack and byte slice.
- Span-to-cloud index (`ARGOSCR1` root / `ARGOSCL1` leaf, version 3), mapping
  each sorted non-empty member span to its strictly ascending deduplicated list
  of owning cloud IDs. `FindCloudsBySpan` queries this index directly without
  opening any island artifact.

Writing an island-only model (`Length(Model.Clouds) = 0`) still produces a
bit-identical version 2 manifest and objects. `TArgoStore` reads both version 2
and version 3 manifests (`OpenStatus = rsIncompatible` for other versions).

A placed island appends exactly three signed 32-bit coordinates (`X`, `Y`,
`Z`) after its links. Each coordinate is limited to ±1,000,000. An unplaced
island appends no position bytes, preserving the compact v2 representation;
decoders accept only an absent suffix or the complete 12-byte suffix.

## Writing and opening

`TArgoWriter.WriteModel` validates the complete model before its first object
write: positive unique island IDs, unique spans, existing link targets, link
target ownership for every nonempty emitted value (empty terminal values
represent end-of-reply links), required cues and nonnegative, consistent
evidence counters. For cloud-bearing models (`WriteModel(..., AModel, ...)`),
it also validates sequential cloud IDs (`1..CloudCount`), member island and
span ownership, cloud-link target cloud/island/span ownership (requiring
`TargetIsland > 0` owning `TargetSpan` whenever `TargetSpan <> ''`, and
`TargetSpan = ''` on pure cloud-only links) and bounds before
writing. It writes content-addressed objects first, then publishes
the revision manifest with a non-overwriting atomic placement (`RenameFile` on
Windows and `fpLink` + `fpUnlink` on POSIX). An existing revision is never
replaced. Failure before publication leaves the previous revisions readable. It
can leave unreferenced immutable objects, which later collection can remove
safely.

`TArgoStore.Create(root, revision, capacity)` acquires a revision pin for the
reader lifetime before loading the manifest. The transport constructor uses
`IArgoRevisionPinTransport` when the peer supplies it.
`OpenStatus` distinguishes missing, unavailable, damaged and incompatible data.
`FindSpan`, `ReadIsland`, `ListIslandIDs`, `FindCloudsBySpan`, `ReadCloud` and
`ListCloudIds` return the same status vocabulary
and provide overloads with operation-local `out AError: String` details so
concurrent readers on one store do not rely only on shared `LastError`.
`HasClouds`, `CloudCount`, `CloudLinkCount` and `MaxCloudBytes` expose cloud
manifest metadata (`False` / `0` on version 2 revisions). Manifest island and
cloud counts are bounded against `CMaximumIslandItems` at open, and
`ListIslandIDs` / `ListCloudIds` grow output incrementally from validated leaf
entries. Paths and offsets do not cross the public reader boundary.

The alternate constructor accepts `IArgoArtifactTransport`. The transport reads
an exact revision, object kind, object ID and byte range with an expected total
size and digest. Local and remote transports therefore share the same verified
reader. Argo verifies the digest and bounded decoded structure before admitting
an object to cache. `ListRevisionObjects` exports the exact manifest trust anchor
and reachable object references needed by a remote allowlist.

## Cache, costs and validation

Each reader has a bounded least-recently-used object cache, a separate decoded
island cache, and a separate decoded cloud cache with the same entry limit. A
cached index page retains
its decoded keys. Lookup uses binary search for both root ranges and leaf
entries. Capacity zero disables reuse. Cache and statistics mutations share a
short reader lock; blocking local or remote transport reads occur outside that
lock. `ClearCache` drops cached bytes
without changing the pinned revision. `ResetStats` clears counters.

`TArgoReadStats` reports manifest, page and artifact reads, transport bytes,
decoded pages, decoded islands, cache hits, evictions and elapsed transport
milliseconds, plus dedicated cloud counters (`CloudPageReads`,
`CloudPackReads`, `CloudBytesRead`, `DecodedClouds`, `CloudCacheHits`) so
cloud lookups never pollute island read accounting. Cache hits do not add
transport bytes. Damaged or incomplete content never enters the cache.

`FullValidation` explicitly walks island and cloud indexes and every island and
cloud artifact, checks root-to-leaf range agreement, span ownership, island
link targets (including that each target island owns any nonempty emitted link
value), bidirectional cloud-to-island member and link ownership, exact
bidirectional parity between `ARGOSCL1` span-cloud leaves and cloud members,
and manifest totals, and verifies every referenced size and digest. Wrong-kind
pages are rejected before cache admission. A damaged island or cloud pack slice
evicts that pack only, preserving unrelated warm entries. Normal reads remain
demand-driven. Staging and publication should require full validation rather
than making every request scan a model.

## Retention

`RemoveRevision` removes only its manifest. Content-addressed objects may be
shared by other revisions. `CollectUnreferencedArtifacts` first resolves every
object reachable from the supplied retained revision IDs and removes only other
`.argo` objects. Callers must supply the complete retained set, including
published, rollback, session, branch and active-job revisions. Active reader pin
records are added to that retained set automatically. A missing or damaged
retained or pinned revision stops collection before deletion. Removing a pinned
revision is refused. Writing and pin acquisition take a shared cross-process
`<root>/storage.lease`; removal and collection take it exclusively. Pin release
is a lock-free deletion after the reader has stopped using the revision, so an
exclusive collection cannot turn reader destruction into a leaked busy pin.
`IsRevisionPinned`, `LoadPinnedRevisions`, `ListPinRecords` and
`CollectUnreferencedArtifacts` share one fail-closed pin iterator: directories,
non-directory pin paths, enumeration errors, invalid filenames and malformed or
unreadable pin files all fail closed. Transient sharing or delete-pending open
errors are retried within a small bound, and an entry is skipped only after
confirmed disappearance (neither file nor directory exists).
Lifecycle mutation takes its writer lease first and the storage lease second.
The storage layer never takes the lifecycle lease. The writer lease is OS-owned.
Pin files are durable (supporting optional operation-bound idempotent records
with `op=<owner-digest>|<operation-id>`) and can outlive a crashed reader.
Use `TArgoWriter.ListPinRecords` to inspect active pins and
`TArgoWriter.RecoverOrphanPin` for explicit, audited orphan recovery
(`pins/recovery.audit`) after confirming the reader is dead; pins never expire
automatically. Under the exclusive storage lease, `RecoverOrphanPin` first
validates `pins/recovery.audit` (failing closed if it is a directory, locked,
unwritable or unreadable) and appends and flushes a durable `intent` record
(`<utc>|intent|<actor>|<token>|<revision>|<reason>\n`) before deleting the
`.pin` file. If intent persistence or flush fails, the pin remains untouched.
After deleting the `.pin` file, it appends and flushes a matching `complete`
record without swallowing errors. The `TArgoRecoveryOutcome` overload
distinguishes `aroFailedBeforeRemoval` (pin untouched),
`aroRemovedPendingAudit` (pin removed while completion audit flush failed —
returns `False`, and the boolean overload also keeps `ARemoved = False` so a
failed incomplete audit is never mistaken for completed recovery),
`aroRecovered` (removed and audited in one call), `aroReconciled` (pending
`intent` reconciled by flushing `complete` on retry), and
`aroAlreadyRecovered` (idempotent no-op).

`ListPinnedRevisions` returns a sorted, validated snapshot under the shared
storage lease. Remote allowlist reloads use it to ensure every live reader's
revision remains exported. `AcquirePinnedRevisionGuard` returns the same
snapshot while retaining an exclusive lease through the caller's atomic
allowlist swap; new pins cannot appear in that interval. Remote peers isolate
control-plane reload/pin locking (`FControlLock -> storage.lease ->
FEntriesLock`) from the microsecond `FEntriesLock` used by artifact reads so a
blocked reload cannot stall unrelated artifact traffic. `ListRevisions` returns
canonical manifest-backed revision IDs without exposing the private directory
layout. This lets lifecycle recovery find publication orphans after a crash.

## Scaling probe

`tools/argo.scale.lpr` creates a synthetic revision, validates it with a
one-entry cache and queries its last span twice with an eight-entry cache.
On a checked x86_64-win64 FPC 3.3.1 build with `-O2` and SSD scratch on
December 23, 2026, the run measured the following costs.

| Islands | Write ms | Validate ms | Validation bytes | Cold lookup ms | Cold bytes |
| ---: | ---: | ---: | ---: | ---: | ---: |
| 1,000 | 204 | 375 | 209,861 | 0 | 11,621 |
| 10,000 | 1,813 | 3,141 | 2,095,727 | 15 | 34,031 |
| 100,000 | 17,219 | 31,954 | 20,953,483 | 15 | 310,091 |

Each cold lookup opened six objects including the manifest and decoded one
island. Each repeat had three hits, zero further opens, bytes or decodes.
A zero duration is below timer resolution. This is a fresh Argo reader on
a recently written model. The OS file cache was left intact.

The flat roots still grow with total vocabulary. Packing improves file count
but leaves root byte growth visible here. Further scale needs another index
level. Full validation keeps model-wide data in memory and belongs on the
publication path. A normal request uses only its active set plus indexes.
Flush latency matters on slower disks. Avoid extrapolation to another host.

## Atlas export

Readers accept old unplaced island records. A placed record carries a
12-byte trailer with three signed 32-bit coordinates in ±1,000,000.
The high bit of a link's distance word indicates an exact learned lag.
The remaining bits hold the distance. Use matching reader and writer
versions for new revisions. Readers predating this extension may reject
their island records. The manifest and index format are unchanged.

`tools/muse.atlas.lpr <model-root> <revision-id> <output.jsonl>` performs an
offline, demand-driven export for spatial viewers. It reads one island at a
time and emits one JSON object only for each placed island. Each line contains
the island ID, integer `x`, `y`, `z`, the first span as lowercase binary hex,
and its directed links. Link records include target ID, `support`, `conflict`,
`stops`, and the signed `weight = support - conflict`. Targets may refer to
unplaced islands, allowing a viewer to retain edge evidence while deciding how
to display missing coordinates. The exporter never loads the full model into
memory and does not modify the revision.
