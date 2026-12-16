# Count the full path of a free-play move

## Why

Picking up a model again gives it the full selected radius from its new position.
A player can therefore walk farther than the selected allowance by making several drops.

## What changes

Add the `free-play-movement` capability. Charge each model for its dragged path across
pickups, show the running total and reset it when the unit's trail ends. Apply the same
limit to individual and whole-unit drags.

## Out of scope

Keep the existing free-play allowances and uncapped movement. Leave strict and soft solo
activations, computer moves, save formats and replay rules unchanged. No rules epoch changes.
