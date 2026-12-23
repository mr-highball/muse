# Revision lifecycle

Muse stores each learned result as an immutable, model-scoped revision. A
service root may contain several models under `models/<model-id>`. Each model
has an independent Argo object store, staged selections, default reference,
retention references and audit log. Publishing and rollback only replace the
model's guarded default. They never rewrite a revision.

Model, revision, contribution, actor and retention-owner identifiers use the
canonical Argo grammar: one to 128 lowercase ASCII letters, digits, underscores
or hyphens. Windows device names are excluded. Periods and path syntax are not
accepted.

Three identities have separate roles:

- A content ID is the SHA-256 identity of exact source bytes. Callers may leave
  it empty and let Muse derive it. A supplied, incorrect digest is rejected
  before learning or artifact writes.
- A contribution ID denotes one intentional observation. Repeating the ID with
  the same content is an idempotent retry. A different contribution ID may
  deliberately contribute the same content again.
- A revision ID denotes one immutable Argo manifest and ordered source
  selection. Island IDs are revision-local.

Source payloads are kept in a content-addressed source store. Stage metadata
contains only contribution/content pairs, build statistics, the base and mode,
and a builder fingerprint. The fingerprint includes the learning algorithm
version and every effective limit. A retry must match all durable inputs.
Receipts persist source, observation, island, link, pruning and dropped-
provenance counts, so restart-safe retries report the original build facts.
This store is the boundary where a deployment can substitute encrypted or
remote source storage. Raw payloads are rebuild material, not part of revision
availability: publish, rollback, listing, retention and collection read only
stage metadata plus immutable Argo artifacts. `Selection` and a new incremental
build still report a useful error if required source content was purged or
damaged.

`smIncremental` begins with the base revision's selection and adds contributions.
`smRebuild` uses only the supplied complete selection and always submits it in
one learner call. The reference builder keeps at most one count-exact, unpruned
selection whose source bytes total at most 8 MiB. An incremental extension can
merge those sufficient statistics with its suffix. If either side was pruned
or the merge would exceed a corpus-global evidence/link limit, it falls back to
one whole-selection learner call. Thus bounded builds report deterministic
global pruning without an unbounded in-memory cache. Cache keys verify source
byte digests as well as caller content IDs, and adaptive results are never
cached as exact sufficient statistics. The worker count affects performance
only and is intentionally absent from the semantic builder fingerprint.

An optional build control reports preparation and learning progress and can
request cancellation. Cancellation before the Argo write creates no revision.
If a process dies after writing the immutable manifest but before publishing
stage metadata, the next stage or collection detects and removes the orphan.
The inverse partial state is recovered too. Source payloads left by a failed
attempt are reclaimed by collection.

All stage, publish, rollback, retain, release and collection mutations for a
model use one non-blocking operating-system writer lease. File handles on
Windows and `flock` on POSIX are released by the kernel when a process dies, so
there is no stale lock directory to repair. Atomic `MoveFileEx`/`rename`
replacement leaves the prior default or reference file intact if replacement
fails. Publish reopens stage metadata and fully validates the Argo candidate
while holding the lease, then performs compare-and-swap against the caller's
expected default. Rollback uses the same switch but records a distinct
`rollback` audit operation. Temporary metadata and source files use unique
names, are flushed before atomic publication and are removed after failures.
Windows filesystem calls use extended-length native paths, so canonical
128-character model and revision IDs remain usable beneath realistic service
roots.

Argo readers acquire a revision pin before reading the manifest and retain it
for their lifetime. Local collection takes the lifecycle lease and then Argo's
GC lock. Pin acquisition takes only the Argo lock. Collection unions explicit
retention references with live pins before mark-and-sweep. An open reader protects the manifest
and its immutable objects until release. An abandoned pin requires
[operator reconciliation](remote.md).

The manager exposes revision, retention and audit enumeration. Audit entries
record actor, operation, source revision, target revision and outcome. The
rough-draft audit is an append-by-atomic-replacement text log, not yet a
tamper-evident security journal. Audit append is best effort after a durable
operation; an audit I/O failure never changes a successful commit into a
reported failure.

Collection removes unreferenced revision manifests and stage files, asks Argo
to sweep unreachable immutable objects, then removes source payloads not named
by remaining stages. This ordering favors recoverability: an interruption can
leave an orphan for the next pass, but cannot publish half a default.
