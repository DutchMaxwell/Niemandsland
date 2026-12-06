# Proposal

## Why

Round-end resolution (objective seize, secret marker reveals, relic carry pickup, destructible mission markers,
round/end VP, and end-of-game winner verdicts) and standalone morale tests previously ran through GDScript table
resolvers (`_solo_auto_seize`, `_solo_secret_reveals`, `_solo_book_mission_vp`, `_solo_morale_test`,
`SoloController.seize_objectives` / `carry_step` / `secret_reveal_step`, `BattleSim.mission_winner` / `role_winner`,
and `AiCombatMath.morale_result` / `no_retreat_wounds`) across hotseat, online, both-AI/arena, mission-marker, and
standalone morale paths while only plain solo round ends asked `NmlCore`. Routing every seat type through `NmlCore`
and deleting the duplicate GDScript resolvers keeps one rules core as the sole authority for round end, winner
verdicts, and standalone morale tests.

## What Changes

- Route round end and round begin (`NmlCore.round_end` / `round_begin`) for every seat type: solo, both-AI/arena,
  hotseat Automatic, online Automatic, and cold-started/empty-table reloads.
- Extend `NmlCore.round_end` to resolve secret marker reveals, relic carry pickup, destructible markers, and
  demolition VP, and expose `NmlCore.mission_winner` for all scoring modes (`escort`, `extract`, `sabotage`,
  `round_vp`, objective majority, surviving models). Capture the referee board unmasked (`viewer = 0`) so AI-attacker
  secret reveals work identically to human-attacker reveals.
- Expose `NmlCore.step_morale` and route `_solo_morale_test` exclusively through it on every seat type (passing
  `own_charge = true` without a named `cause` for own-charge melee losses, and keeping the once-per-unit human hero
  choice through `use_hero`).
- Delete the GDScript table seize, secret-reveal, carry, mission-VP, mission-winner, and morale resolvers with no
  absent-core table fallbacks; update the census and deletion-blocker guards in the same bundle.

Out of scope: round-begin opener selection when a unit waits in reserve or no controller is present (remains on
`SoloController.ai_opens_next_round` / `TwoHumanTurn.next_round_opener` until reserve arrivals move into the core);
secret Trap D6+1 hit/save landing (`_solo_secret_trap_hits`), which stays on the shared save/wound seam
(`hit_save_shared` owner `trap`) until the dedicated effect sub-call retires `hit_save_shared`; GDScript search-only
copies of `BattleSim.vp_score_*` / `apply_carry_step` / `apply_destroy_step` / `sabotage_winner` kept for the
`gd_search` planner until planner retirement.

## Capabilities

### New Capabilities
- `rules/round-end-and-morale`: round-end objective seize, mission markers, VP, winner verdicts, and standalone morale
  tests resolve exclusively through `NmlCore` across all seat types with no GDScript fallback paths.

### Modified Capabilities

## Impact

`core/nml-core/src/round.rs`, `core/nml-core/src/sim.rs`, `core/nml-core-godot/src/lib.rs`,
`core/nml-core-godot/src/roundcall.rs`, `core/nml-core-godot/src/plain.rs`, `scripts/main.gd`,
`scripts/solo/core_activation.gd`, `scripts/solo/solo_controller.gd`, `scripts/solo/battle_sim.gd`,
`scripts/solo/ai_combat_math.gd`, `tools/solo_field_test.gd`, `tools/table_census.json`,
`test/one_core/table_census.txt`, and `test/one_core/deletion_blockers_test.gd`.
