# Iterative generation

Use [muse.generation](../src/muse.generation.pas) with a revision-pinned
`TMuseReader`. The Pascal API represents byte strings as `RawByteString`.
Their lengths include every zero byte. Avoid string transcoding at the edges.

```pascal
LOptions := DefaultGenerationOptions;
LOptions.Seed := 42;
LReply := Generate(LReader, LPrompt, LPriorFrames, LOptions);
```

`Generate` grows a reply along learned continuations. `RefineGraph` revisits
a supplied arrangement of nodes without growing it. Each root has parent
`-1` and a cue. A child uses its parent's previous value as context.
Parents precede children. Every node can also receive conditioning evidence
from the other nodes, in either direction, on the next round.

Each round activates spans through [Argo](argo.md), then rebuilds the eligible
choices from the original domain. A conditional link may strengthen a local
edge. It cannot add a transition absent from that domain. When the cue
changes, the new cue supplies its own domain. Stable selections stay fixed.
WFC operates on one fixed byte extent per attempt. Each state retains the
choice and byte offset so coincident bytes cannot join unrelated paths.
Large sets of equal-length alternatives are split into pieces of up to
256 states. WFC selects a piece by aggregate weight, then resolves the path
inside it. The original island ID and complete domain remain intact.
Alternatives compete by learned conditional frequency and stopping evidence.
An exact score tie favors a longer observed span, then uses seeded WFC.
This tie policy and the finite context window are experimental assumptions.

The result carries `Nodes`, `Output`, `HasCandidate`, `Reason`, `Uncertainty`,
`Rounds`, `Reopened`, `Reads` and `Unresolved`. A candidate may be empty.
Keep a usable candidate even if a later round reports a contradiction,
unavailable island, repeated state or exhausted budget. A graph from a different
revision cannot be resumed by copying assignments. Use [context rebuilding](context.md).
Generation compares the support of completed passes outside solver rollback.
Uncertainty reports the largest local probability deficit. It is uncalibrated.

Run `./build.ps1 -Tests collapse`. The test uses short byte codes to keep the
dependency chain inspectable. The initial train, closed gate and rain are
`TCR`. The dawn cue selects a boat in the first round (`BCR`), the boat opens
the gate in the second (`BOR`) and the third confirms stability. Reversing
the cue lifts the restriction. Further cases cover a cycle, explicit empty
output, no evidence, a limited binary prefix and invalid alternatives.
