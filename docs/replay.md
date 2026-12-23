# Local byte prediction

Run `./build.ps1 -Tests replay`. The first process writes `replay.txt` under
the target build directory and records elapsed milliseconds in `replay-run.txt`.
The next process repeats the experiment and compares the deterministic receipt.
The digests are short non-security fingerprints for fixture replay.

The [five held-out prompts](../tests/fixtures/muse.cases.pas) cover two crane
contexts, one question under two histories, and a two-cue binary relation.
For each prompt an order-3 model learns four independent sources. The graph
gets only the final two visible bytes. It predicts one byte from a fragment.
The evaluation code keeps targets out of the graph and compares one-byte and
ten-byte reads. A control rotates the last byte of the training samples while
preserving byte counts and the local history of each outcome.

With the pinned WFC and seed 42 the baseline matched **2 of 5** on i386-win32.

| Input | Expected hex | Predicted hex |
| --- | --- | --- |
| Marsh | 73 | 73 |
| Site | 6C | 73 |
| Amber | 61 | 62 |
| Blue | 62 | 62 |
| Binary cues 00 and 11 | 80 | 7F |

The two text pairs have identical visible suffixes within each pair. This
baseline cannot distinguish their distant cues. Shuffled output may still
change because WFC assigns state IDs in observation order. Full candidate
ranking is a separate experiment with different inputs and scoring.
