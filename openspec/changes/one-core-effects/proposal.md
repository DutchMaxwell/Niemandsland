# Change: Route Standalone Effects, Dangerous Terrain, and Wound Morale Through the Rules Core

## Why

After Cast, Pre-Attack Beats, Reanimation, and Melee route their combat through `NmlCore`, two families of non-activation / standalone table rules remain in `scripts/main.gd`:
1. Secret Trap effect hits (`_solo_secret_trap_hits`), calling `_solo_resolve_saves` + `_solo_land_wounds` directly.
2. Standalone Dangerous Terrain tests (`_run_ai_dangerous`, `_solo_pay_dangerous`, transport wreck spills, human Auto dangerous tests) and deferred end-of-activation dangerous morale (`_solo_check_dangerous_morale`).

Moving these standalone calls behind thin `NmlCore` step entries (`step_effect_hits`, `step_dangerous`, `step_wound_morale`) that reuse the existing `nml_core::sim`, `nml_core::dice`, and `nml_core::round` resolvers retires `hit_save_shared` (750 census lines) and `dangerous_morale` (67 census lines) once the remaining combat doors merge.

## What Changes

- **Core (`core/nml-core/src/effect.rs`, `core/nml-core/src/sim.rs`, `core/nml-core-godot`):**
  - `NmlCore.step_effect_hits`: standalone effect hits resolver (Trap `D6+1` hits, live defense context, saves, wound-ignore groups at epoch 73+ and <73, once-per-game Regeneration grant spend, human `wound_alloc:effect:<unit>:0` choice, hero-spill landing).
  - `NmlCore.step_dangerous` & `NmlCore.step_wound_morale`: standalone Dangerous Terrain + wound-threshold morale steps (with human `wound_alloc:dangerous:<unit>:0` and hero-morale choices).
- **Table (`scripts/solo/core_activation.gd`, `scripts/main.gd`):**
  - `CoreActivation.run_effect_hits` and `CoreActivation.effect_wound_probes` replace the table path in `_solo_secret_trap_hits` with no fallback.
  - `CoreActivation.run_dangerous` and `CoreActivation.run_wound_morale` replace the standalone dangerous-terrain and dangerous-morale call sites.
  - Pure deletion PR retires `hit_save_shared` and `dangerous_morale` once Cast, Beats, and Melee drops land.

## Impact

- Affected code: `core/nml-core/src/effect.rs`, `core/nml-core/src/sim.rs`, `core/nml-core-godot/src/roundcall.rs`, `core/nml-core-godot/src/lib.rs`, `scripts/solo/core_activation.gd`, `scripts/main.gd`.
- Rules epoch: **none** (standalone door-only entries; recorded action replays are untouched; existing `EPOCH_73_V36` branches are honoured verbatim).
