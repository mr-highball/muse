# Revision lifecycle

Muse treats a revision as an immutable learned result. Learning stages a
candidate. Publishing changes one guarded default reference and never rewrites
the candidate. Rolling back is the same guarded operation pointed at an older
revision.

Three identities have different jobs.

- A content ID identifies exact source bytes. Reusing it with different bytes
  is rejected.
- A contribution ID identifies one intentional observation. Retrying the same
  contribution is idempotent. A new contribution ID can deliberately repeat
  the same content.
- A revision ID identifies one immutable Argo manifest and its ordered source
  selection. Island IDs are meaningful only within that revision.

`TRevisionManager.Stage` supports two modes. `smIncremental` starts with the
base revision's ordered selection and merges additions by contribution ID.
`smRebuild` learns only the complete selection supplied by the caller. Both
paths use additive per-source sufficient statistics. Results are cached by
content identity and exact bytes, then merged before island grouping and
conflict calculation. A complete rebuild remains the reference comparison.

The cancellation flags define durable boundaries for the current synchronous
implementation. Cancelling before learning creates no durable state. Cancelling
after learning and before the Argo write also creates no revision. Once the
immutable Argo write and selection publication both succeed, staging is
complete and retry reports the existing revision.

`Publish` uses compare-and-swap semantics under a cross-process directory lock.
The caller supplies the default it observed. A stale publisher cannot replace
a newer default. The candidate is fully revalidated while that lock is held.
Default and reference files use atomic replacement on Windows and POSIX, so a
failed replacement leaves the prior value usable. Saved chats, branches, jobs,
releases and active reads retain
exact revisions independently of the default. Collection removes only revision
namespaces without references, then asks Argo to remove content-addressed
artifacts unreferenced by every remaining revision.

The lifecycle folder currently retains source payloads so a clean rebuild can
be performed without the original input location. This is a development format.
Collection ownership, source privacy and payload-at-rest policy belong to the
future learning service before production use.

The rough-draft publication lock needs operational recovery if a process exits
while holding it. A later service milestone should write owner and lease data
and recover only after proving that owner is gone.

Stage, retention edits and collection currently require one lifecycle writer.
They do not share the publication lock. The future service must serialize these
operations per model before allowing concurrent administrative jobs.

Lifecycle identifiers contain ASCII letters, digits, underscore and hyphen.
Path separators, periods and platform-specific punctuation are rejected.

The native lifecycle fixture found one useful rough edge. Reordering the same
three sources changed serialized island ordering, while candidate scores and
the selected candidate remained equal. Adding its small third source changed
ranking scores but did not change the selected candidate. The fixed-seed M09
generation output also remained unchanged. These are recorded negative results,
so revision equivalence currently compares learned semantics where required and
does not promise byte-identical manifests under source reordering.
