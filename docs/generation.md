# Iterative generation

Use a [revision-pinned reader](../src/muse.model.pas) with
[muse.generation](../src/muse.generation.pas). Prompts, frames and replies
use length-delimited `RawByteString`. Preserve zero bytes and avoid implicit
transcoding. A nil reader or invalid options are argument errors.

```pascal
LOptions := DefaultGenerationOptions;
LOptions.Seed := 42;
LReply := Generate(LReader, LPrompt, LPriorFrames, LOptions);
```

## Free generation

Each round extends live prefixes by one learned span. The next lookup uses
the original prompt and the **whole** proposed prefix. It can therefore
match a cue across segment boundaries. The request reuses verified raw
islands and span lookups. It evaluates link conditions again for each path.
A choice needs an unconditional local transition and an available target.
When a hard domain, byte or availability constraint rules out a whole tier,
generation tries the next distribution from `PredictWithBackoff`.

Each value branches into allowed stop and continuation states. Path scores
add the logs of the same segment probabilities used by
[complete-candidate ranking](learning.md). A prefix whose probability is
already below a complete path cannot overtake it. Search is breadth first.
`MaxBytes` caps the output, `MaxRounds` caps path depth and `MaxBacktracks`
limits extra prefix expansions at each depth in aggregate. The solver uses
the same backtrack bound per solve. One round can complete a one-node path.
The native draft retains at most 512 proposal states across the whole solve.

The [internal WFC adapter](../src/internal/muse.internal.collapse.pas) gives
each graph position a domain of proposal IDs. Each ID has its own allowed
predecessor. A terminal proposal can enter an absorbing end state. Forcing
the last cell to that state propagates the completion constraint backwards
through all layers. A locally strong path with no legal finish loses to a
weaker complete path. A second solve can restrict terminal choices to the
best complete log score while preserving the interior alternatives. Integer
WFC weights break ties under the supplied seed. An oversized set consisting
entirely of independent, equal-length terminal options uses direct sampling
from double-precision masses. No blocks receive artificial weight.

Complete paths take precedence. If none finishes, retain the most output
bytes and break progress ties by log score per byte. Preserve an open child
and its known domain when possible. A search bound can hide a better path.
Completion describes the selected assignment, without proving global
optimality over the full model.

## Feedback and continuation

`RefineGraph` revisits a supplied layout synchronously. Roots use a fixed cue
or the prompt. Parents must precede children. A child uses its parent's
previous value. Other nodes can supply evidence in either direction on the
next pass. Keep original domains until a parent changes the cue. Use direct
seeded selection among tied independent choices and retain stable assignments
only when they still match the winning extent, binding and condition.
A failed pass cannot overwrite the best valid graph. Repeated states terminate
iteration. `ContinueGraph` uses a preceding answer, its unique components and
unambiguous open choices as context for a new turn. See [sessions](context.md)
for branch ownership and cross-revision behavior.

## Reading the result

`HasCandidate` distinguishes a usable empty completion from no answer.
`Reason` describes completion, budget, contradiction, repetition, missing
evidence or a reader problem. `Unresolved` counts open nodes in the returned
graph. `Uncertainty` is the largest local probability deficit, or one when no
candidate exists. It is uncalibrated. `Diagnostics` keeps the budget type,
lookup truncation, unavailable reads and detailed read status independent
of completion. A limited lookup can still yield a complete reply.
`Reads` counts island activations across passes. Use Argo counters for I/O.

Run `./build.ps1 -Tests ranking,collapse,sessions,pipeline`. The controlled
crossing changes the vehicle, then the gate, while weather remains stable
(`TCR → BCR → BOR`). Separate checks cover free generation, a masked dead
end, a byte-bound detour, binary prefixes, open choices and a feedback cycle.
