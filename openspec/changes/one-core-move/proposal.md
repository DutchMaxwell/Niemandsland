# Proposal

## Why

NACHTMAHR's moves are still built by the table. `SoloController._plan_positions` asks the rules core for one planning
step (`NmlCore.plan_unit_step`) and falls back to `MovementPlanner.plan_unit_step` when the core declines, but
everything around that step is GDScript: `_move_toward`, `_move_away` and `_charge_move` run `_execute_move` (462
lines: the band, the Difficult cap, the stall ladder, the boxed escape, the final placement gate, the flier cut, the
Dangerous counts and the clamp notes). The rules core already has that whole chain (`MoveRules::plain_move` and
`MoveRules::charge_move` in `core/nml-core/src/mv/step.rs`, used by its own self-play), but the table reaches it only
from the position parity harness. The same holds for the decision: a pick the core search does not use runs the
GDScript search (`AiPlanner.plan_with_rollout`), and three of the five grades play the decision tree
(`SoloGrade.preset_for`). The charge declaration gate (`charge_illegal_why` and the AI charge gate) plans the charger's
corridor with the GDScript planner (`_charge_path_probe_impl` calls `_plan_move`), so the GDScript executor cannot be
deleted while that legality gate still calls it.

One rules core means the core decides and places NACHTMAHR's moves at every seat type, and the table only lands the
models it is given, sends them over the network and writes the battle-log lines.

## What Changes

- A door `NmlCore.unit_move` runs the core's move chain on the captured state (Advance, Rush, a move away,
  consolidation, the separation move, Hit & Run, a charge) and answers the landed positions, their trails and the
  facts the table shows (Dangerous models and dice, the climb, the budget, the clamp notes), each landing checked by
  the core's placement checker.
- The table's automatic moves ask that door first: NACHTMAHR's moves (solo, the AI seat of an online room, both-AI
  games) and the table's automatic moves of any unit (consolidation, the separation move after melee, Hit & Run).
- The charge declaration gate asks the core whether the charger's corridor reaches contact
  (`MoveRules::charge_reaches_contact`, which the core's own menu already uses).
- A move the core refuses holds the unit: it stays where it stands and one battle-log line names the unit and the
  reason. The table moves nothing on its own.
- A pick the core search declines in a shipped grade holds the unit with one line instead of running the GDScript
  search; Albtraum without its brain plays the core search instead of the decision tree.
- Deleted once their last production caller is gone: the GDScript move executor (`_execute_move`, `_plan_positions`,
  `_plan_move` and their helpers), the GDScript search, `ai_mission_eval.gd`, the planner pipeline of
  `movement_planner.gd`, and the research arms only GDScript serves. The decision tree stays (Q1, settled).

Out of scope: the deployment of NACHTMAHR's army (`ai_deployment.gd`, its own work); the AI's shot assembly in
`main.gd`; the teleport decision (pre-attack beats); a player's own drag moves (the core already checks them).

### Parity

Each door step keeps the parity classes of `docs/one_core/PARITY_RULING.md` (D-PAR1) green: the core's landings are
checked by its own placement checker, so a difference to the table is a free choice unless the table's landing breaks
the book. The Stage A position parity report (`tools/position_parity.gd`) is recorded again through the new door, at
the table's rules epoch, with the table half pinned to the GDScript executor so it never compares the core with
itself.

### Open questions

- Q1, the tree grades (Dämmerung, Zwielicht, Finsternis): settled by the maintainer's decision of 2026-12-16. The
  decision tree stays as the GDScript AI layer until a trained opponent or the core search with grade knobs replaces
  it; until then three of the five grades decide in GDScript. Tasks 3.3 (MV-15) and 4.6 (MV-16) are deferred to that
  work.
- Q2, the research arms only GDScript serves (behaviour cloning, net playouts, the fitted leaf evaluator, the
  GDScript self-play and bench tools): retired with the GDScript search (recommended) or kept.
- Q3, the hidden Auto verbs of a human unit (off in shipped builds): a `player` flag on the door (no danger sidestep, no
  toll override; recommended) or deleted with the executor. Until it is answered, a player's Auto move stays on the
  table executor (task 2.2).

## Capabilities

### New Capabilities

- `rules/automatic-moves`: where NACHTMAHR's moves and the table's automatic moves end, who judges a charge
  declaration, and what happens when the rules core refuses a move or declines a decision. Task 3.1 adds the grade
  picker's line to this change when it lands.

### Modified Capabilities

## Impact

`scripts/solo/solo_controller.gd` (the executor, the charge declaration gate and the planner pick),
`scripts/solo/core_activation.gd` (the door call), `core/nml-core-godot` (the door), `scripts/solo/solo_grade.gd` and
`solo_difficulty.gd` (the grades), `scripts/solo/movement_planner.gd`, `ai_mission_eval.gd`, `ai_planner.gd` and the
small AI files, the census groups of `tools/table_census.json`, and the deletion-blocker rows of
`test/one_core/deletion_blockers_test.gd`. The rules core's move chain is unchanged, so no rules epoch is planned and
recorded games replay unchanged; a task that changes a recorded outcome says so and is gated by ADR 0002.
