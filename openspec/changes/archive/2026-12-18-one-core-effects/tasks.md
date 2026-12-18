# Tasks: one-core-effects

## 1. Trap / Effect Hits Door

- [x] 1.1 Implement `nml_core::effect::step_effect_hits` (`sim::tray_effect_hits`) and bind `NmlCore.step_effect_hits` with `wound_alloc:effect:<unit>:0` human choice and epoch 73+ Regeneration grant handling.
- [x] 1.2 Route `scripts/main.gd:_solo_secret_trap_hits` exclusively through `CoreActivation.run_effect_hits`, wire `effect_wound_probes` into `pending_choices` and `choice_coverage_test.gd`, and verify against the frozen 7-case table golden (`test/fixtures/one_core/golden_effects_trap_table.json`), solo/hotseat/online remote peer + peer-drop tests, and planted faults.

## 2. Dangerous Terrain & Wound Morale Door

- [x] 2.1 (done: #4314) Implement `NmlCore.step_dangerous` and `NmlCore.step_wound_morale` (including human `wound_alloc:dangerous:<unit>:0` and hero morale choice) and route all standalone dangerous terrain and deferred dangerous morale call sites through the core.
- [x] 2.2 (done: #4314, #4424, #4426) Verify against the frozen dangerous-terrain table golden, solo/hotseat/online remote peer + peer-drop tests, and planted faults.
- [x] 2.3 Classify `_solo_apply_morale_outcome` as a morale adapter after verifying first and repeated Shaken, carried items and single outcome lines.
- [x] 2.4 Prove the live morale bonus and its source against the captured board, including
  joined losses, Bravery, Valiant, Morale(X) and ties. Keep the existing capture caller.
- [x] 2.5 Read the live morale bonus and its name from the verified capture query.
  Keep the Valiant distance share and the rating subtraction in the estimate unchanged.

## 3. Shared Hit/Save & Dangerous/Morale Deletion

- [x] 3.1 (done: #4334, #4343, #4366) Delete `hit_save_shared` (9 functions, 750 census lines) and `dangerous_morale` (2 functions, 67 census lines) plus any newly uncalled helpers after Cast, Beats, and Melee drops merge.
- [x] 3.2 (done: #4280, #4334, #4343, #4366, #4624) Add deletion blockers and final dice-origin proof gate.
