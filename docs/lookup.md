# Adaptive island lookup

`Explore` maps prompt bytes, prior frames and partial replies to a request-local
graph through a revision-pinned [Argo reader](argo.md). It interleaves the
three streams, starting with recent positions and short suffixes. Repeated
spans consume one probe. A separate work bound prevents a long repetitive
input from monopolizing lookup.

Queue entries are keyed by **island and matched span**. Traversal prefers
shallower paths, then stronger evidence. Returning to a different span in
an open island can activate its outgoing links without another artifact read.
The visited keys bound cycles. A query-local `TBridgeMask` can remove one
source/target connection for an ablation. Conditions matched in the prompt
must precede the prompt hit. History and partial-output frames can also
activate bridges. Prediction applies its own positional and recency checks.

The default limits are 1,024 distinct probes, 64 island opens, 4,096 active
links and depth 3. Unrelated or inactive links consume a separate scan
allowance of `max(65536, 32 × Links)`. `Limited` records truncation.
`Unavailable` and `ReadStatus` preserve storage errors, with separate
events for absent evidence. Inspect the trace for the triggering frame,
offset, cause, island, parent, depth and action.

`ExploreCached` reuses a bounded set of successful raw island reads and
resolved or absent span IDs for one reader, model and revision within a
request. Each pass rebuilds the filtered graph as evidence changes.
Activation counts are logical. `TArgoReadStats` measures transport reads,
bytes, cache hits, evictions and decodes. A warm reader can do no physical
reads while processing many active spans. Root bytes can still grow with
total model size.

Run `./build.ps1 -Tests routing`. Tests compare learned grouped and flattened
versions of the same evidence, add 4,096 unrelated islands, switch topics,
ablate and restore a bridge, exercise every limit, and compare artifact
digests before and after retrieval. Generation leaves training counts and
island membership unchanged.
