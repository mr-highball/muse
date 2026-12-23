# Adaptive island lookup

`Explore` turns prompt bytes, prior frames and controlled partial-output frames
into a query-local active set. It probes Argo's span index, opens matching
islands and follows learned links by descending strength. The reader remains
pinned to one model revision throughout a request.

A link is active when its cue is the matched bridge or appears in the supplied
evidence, its optional `Given` span appears in the prompt/history/partial output,
and its learned strength is positive. A query-local `TBridgeMask` can disable
one source/target edge for a causal comparison. It changes neither the persisted
island nor a cached copy.

The trace records why each lookup occurred and distinguishes matches, opened
islands, absent spans, reused islands, inactive links, unavailable reads and
budget pruning. `Limited` means a probe, island, link or depth budget prevented
further exploration. `Unavailable` means indexed evidence existed but could not
be read; it is not a learned contradiction or an absent span.

Probe, island, link and depth budgets bound common spans, fanout and cycles.
Visited and queued island IDs are reused rather than opened twice. Added
unrelated islands may enlarge index pages, but they must not increase decoded
islands in proportion to total model size. `TArgoReadStats` reports physical
manifest/page/artifact reads, bytes, decoded islands, cache hits, evictions and
elapsed milliseconds so cold, warm and topic-switch behavior can be compared.

The M08 test persists a small and a 160-island-expanded revision with the real
Argo writer. Marsh and building-site cues activate different bridges while a
fixed local suffix remains present. It checks bridge ablation/restoration,
partial-output activation, unavailable reads, rare and common probes, fanout,
cycles and cold/warm/topic-switch costs. A separate model produced by the raw
byte learner is persisted and routed through the same Argo path.

Activation is transient. Prompt, history and partial-output bytes are not stored
inside Argo and cannot alter a manifest, island or learned link. M09 can feed
successive partial outputs into the same contract while keeping collapse state
and private graph data on the requesting machine.
