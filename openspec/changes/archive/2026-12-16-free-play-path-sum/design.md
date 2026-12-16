# Design

## Measuring a move

The table currently measures from the position at each pickup. In `ObjectManager`, keep
that origin for the live stroke. Use the existing free-play distance limit and subtract
each dragged model's committed travel. Trim the stroke to the least remaining distance
so the formation moves together. Reuse live retracing and the sampled path measurement.
Show prior travel plus the current stroke in the readout. Commit only the new stroke,
so another pickup cannot count an earlier leg twice.

## When travel ends

Use the unit and owner boundaries in `scripts/move_ledger.gd` (`note_commit`,
`note_activation_done`, `note_round_advance`). Keep the per-model totals behind a
ledger query. Historical entries outlive a trail, so summing the entire round would
overcharge a returning unit. Units in one physical drop share a drop identity and
do not reset each other. Hiding or clearing the drawing is a display choice.

## Merge risk

Two-way door, small blast radius. Only the table's free-play drag and readout change.
Exercise mixed prior travel and a loaded table to catch stale or shared totals.
