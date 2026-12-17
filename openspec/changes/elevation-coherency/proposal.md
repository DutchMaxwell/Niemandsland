# Coherency across elevation in the move gate and the Regroup check

## Why

Grimdark Future and Age of Fantasy Advanced Rulebook v3.6.0 p.12 (Climbable Terrain) allows a coherency of 3" between
models at different elevations. The coherency report the table shows already reads it: a pair whose standing heights
differ by more than 1" links at 3", all other pairs at 1" (p.11, p.12; short terrain up to 1" is ignored). Two other
coherency checks still use a flat 1" link on the table plane:

- the move gate, which decides whether the models of a unit may rest where a move left them, and
- the activation's Regroup check, which decides whether a unit out of coherency must Regroup before it acts.

So two models on different floors of a ruin, 1" to 3" apart, are coherent on the display but the move is refused and
the AI unit is sent to Regroup.

## What Changes

- From pending rules epoch 162 (`PENDING_EPOCH_ELEVATION_COHERENCY`) the move gate and the Regroup check read the same
  link as the coherency report: 3" for a pair whose standing heights differ by more than 1", 1" otherwise.
- The chain span (9", or the rules book's skirmish chain) stays measured on the table plane, as in the report.
- Every recording below epoch 162 replays byte for byte: both checks keep the flat 1" link there. The shipped rules
  epoch does not move in this change.

## Out of scope

- The p.12 condition that the 3" applies when "not all models in a unit can fit at the top" is not modelled, as in the
  coherency report.
- Where the AI places its models when it does Regroup or pulls stragglers in is AI layer and unchanged.
- The deployment placement and the planner's own collapse ladder keep their flat checks.

## Capabilities

- `rules/unit-coherency`: the move gate and the Regroup check read the elevation link.
