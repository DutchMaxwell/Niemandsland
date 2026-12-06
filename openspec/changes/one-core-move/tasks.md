# Tasks

Each task is one pull request to `main`, at most about 120 production lines (a pure deletion may be larger, one family
per pull request). Proof per task: a test red on `main` first, the parity classes of `docs/one_core/PARITY_RULING.md`
(D-PAR1) stay green, and every Godot log is free of script errors. Rust tasks build and test all three crates
(`nml-core`, `nml-core-godot`, `nml-core-py`) with clippy. A deletion task makes `tools/table_census.py` (TABLE LINES
LEFT) go down and flips its deletion-blocker rows in `test/one_core/deletion_blockers_test.gd` in the same pull request.
The task labels MV-n are the names the blocker rows use. Epoch for every task: none, unless the task says otherwise.

## 1. Before the door

- [x] 1.1 MV-1: debug builds take the core move step by default, as release builds do (#4270).
- [x] 1.2 MV-2: the tools-only GDScript oracle `SoloSim` is deleted (#4272).
- [x] 1.3 MV-3a: this change and five deletion-blocker rows, each naming the task that retires it: (a) a move the core
  declines falls back to `MovementPlanner.plan_unit_step` in `_core_move_plan` (MV-11); (b) `_move_toward` runs the
  GDScript executor `_execute_move` (MV-11); (c) a pick the core search does not use runs the GDScript search in
  `_planner_pick_unit` (MV-12; MV-8 narrows its guard and rewrites the row); (d) every grade but Albtraum plays the
  decision tree, `SoloGrade.preset_for` (MV-15 / MV-16); (e) the charge declaration probe `_charge_path_probe_impl`
  plans the corridor with `_plan_move` (MV-9b). No production lines (#4278). Proof: the planted-fault case reports each row,
  and a fault planted in the real sources turns exactly that row red.
- [ ] 1.4 MV-3b: the Stage A position parity report recorded again through the door. `tools/position_parity.gd` passes
  `rules_epoch = AiActRecorder.rules_epoch` in its envelope and clears `core_move_door` (2.2) so its table half keeps
  measuring the GDScript executor and never compares the core with itself; the report is classified by D-PAR1, with
  legality judged by the core's placement checker on both ends. Depends on 2.1 and 2.2. Proof: three runs give the same
  report; 0 `ILLEGAL-CHOICE` on the core side; a planted fault (the core's landing shifted by one inch) reads as a
  difference.
- [ ] 1.5 Census groups for `movement_planner.gd`, `ai_mission_eval.gd` and the small AI files (`ai_clone.gd`,
  `ai_shooting.gd`, `ai_round_planner.gd`, `ai_targeting.gd`), so the deletions below can show the counter going down.
  Tools and tests only. Depends on nothing; parallel. Proof: `table_census.py --check` green, a census test red on
  `main` first. Must land before 4.2, 4.4 and 4.5.

## 2. The move door

- [ ] 2.1 MV-4: the door `NmlCore.unit_move(h, unit, kind, dest, target, band_in, fast, guard, rules_epoch)` in
  `core/nml-core-godot`: on a captured handle it runs `MoveRules::plain_move` (Advance, Rush, a move away,
  consolidation) or `MoveRules::charge_move` with `snap_charge` (a charge), checks the landing with
  `mv::legal::landing_illegal`, and answers the positions per unit, the trails, the Dangerous models and dice (Tough
  weighted), the climb, the budget, the charge cut and the stop-short counts the clamp notes need, and `illegal`. A
  field the core's `Landing` lacks is added there as metadata (split into an `nml-core` and a `nml-core-godot` pull
  request above 120 lines). Depends on nothing; parallel with 1.5. Proof: a gdUnit door test red on `main` (no method):
  the same positions as the parity harness's `position_action` call to 1e-9, `illegal` empty; goldens byte-identical
  and the Python replay gate green (an input only the door sends, ADR 0002 last paragraph).
- [ ] 2.2 MV-5: the table's non-charge moves ask the door first. `CoreActivation.unit_move` captures the controller's
  state, calls the door, lands the answer through `_apply_model_positions` (which also sends it to the other machine),
  fills the controller's move facts (paths, budget, Dangerous dice, climb, clamp notes) and records one `move`
  decision; `_execute_move` asks it when the move is not a charge, and runs the table executor only on a refusal
  (counted, printed once). A controller variable `core_move_door := true` that only the parity harness clears. Covers
  NACHTMAHR's Advance, Rush, kite and objective moves, consolidation, the separation move, Hit & Run, the hidden Auto
  verbs and their preview, both-AI games and the AI seat of an online room. About 90 production lines. Depends on 2.1.
  Proof: an e2e AI Advance on a Stage A case where the table and the core differ lands on the door's positions, red on
  `main`; a 24-game both-AI soak at the live epoch: 0 AI refusals, 0 door fallbacks, every landing `illegal` empty;
  the clamp-note and Auto-verb e2e tests green.
- [ ] 2.3 MV-6: the refusal classes the 2.2 soak shows, one pull request per class (expected: a regiment tray slide, a
  joined or spawned unit, a player's move per Q3). Each: the door branch and its test. Depends on 2.2. Proof: that
  class's fallback count is 0 in a repeated soak. Empty when the soak shows no fallback.
- [ ] 2.4 MV-9: the AI charge move. When the charge door takes the charge, the table does not run `_charge_move` (the
  core lands the charge); every other `_charge_move` caller asks the door with a charge kind. Depends on 2.1 and on the
  charge door being on by default (one-core-melee). Proof: the melee goldens byte-identical, the charge door test
  green, an e2e charger that ends on the door's positions, red on `main`.
- [ ] 2.5 MV-9b: the charge declaration gate asks the core. `charge_path_probe` (called by `charge_illegal_why` and by
  the AI charge gate) asks a door over `MoveRules::charge_reaches_contact` (which `core/nml-core/src/menu.rs` already
  uses) and gets back whether the corridor reaches contact and the band it was judged with (the Difficult cap), which
  the refusal sentence and the AI decision record print. Depends on 2.1. Proof: a charge the table's probe accepts and
  the core refuses (or the reverse) is judged as the core says, red on `main`; the corridor-gate and band-cap tests
  green. Flips row (e), so MV-11 can delete `_plan_move`.

## 3. The decision

- [ ] 3.1 MV-7: Albtraum without its brain plays the core search (the hand leaf), not the decision tree:
  `SoloDifficulty.preset_for_nachtmahr` answers `planner_v0` whenever the core is up; the picker's line says so. About
  15 production lines. Depends on nothing. Proof: `SoloGrade.preset_for("albtraum", true, false) == "planner_v0"`, red
  on `main`; a 4-game smoke with the brain hidden: every AI activation decided by the core, none by the GDScript
  search; not weaker than the tree.
- [ ] 3.2 MV-8: a pick the core search declines in a shipped grade holds the unit with one battle-log line naming the
  core's reason; the GDScript search runs only for research presets. Rewrites row (c) to its narrowed guard. About 25
  production lines. Depends on nothing. Proof: a gdUnit case with a stub core that declines: the unit holds and the line
  is written, red on `main`; the 2.2 soak shows 0 declines.
- [ ] 3.3 MV-15: the tree grades on the core search, by a handicap knob the core reads at its root pick (off by default,
  so an old header replays unchanged). Blocked by Q1 (if Q1 says delete, the grade list shrinks to Albtraum instead).
  Proof: all three crates, the replay gate byte-exact on old headers, knob off = the same pick; a 3 x 20-game ladder
  smoke that keeps the grades in order.

## 4. Deletions

- [ ] 4.1 MV-10: the research arms only GDScript serves (behaviour cloning, net playouts and the policy hooks of
  `ai_planner.gd`, with their tools and flags). Blocked by Q2. Proof: census down, no `NML_CLONE` or `NML_PLAYOUT_NET`
  left in `scripts/`.
- [ ] 4.2 MV-11: the GDScript move executor (`_execute_move`, `_plan_positions`, `_plan_move`, the core move step and its
  selfcheck, the plan cache, the terrain-grid builders). A door refusal is then the unit staying where it stands with
  one line. The executor tests move to the door; the parity harness's table half is frozen. Depends on 2.2, 2.3, 2.4,
  2.5 and 1.5, after a clean soak. Proof: rows (a) and (b) flip; census down; the gdUnit shards and the position
  parity cargo tests green.
- [ ] 4.3 MV-12: the GDScript search (`AiPlanner.plan_with_rollout` and its search-only functions, one file per pull
  request) and the tools only it drives; the statics the core reads stay. Depends on 3.1, 3.2 and 4.1. Proof: row (c)
  flips; an arena smoke shows no GDScript search phase.
- [ ] 4.4 MV-13: `ai_mission_eval.gd` and the per-pick feature hooks; the core statics and act header say the core's own
  evaluator. Depends on 4.3 and 1.5. Proof: the act header is byte-identical for shipped presets; census down.
- [ ] 4.5 MV-14: the planner pipeline of `movement_planner.gd`, `move_recorder.gd` and its tool and tests; the geometry
  helpers still called move verbatim to a small geometry file; the `NML_CORE_MOVE` switch is retired. Depends on 4.2
  and 1.5. Proof: census down; the header digest unchanged.
- [ ] 4.6 MV-16: the decision tree (`ai_position.gd`, `ai_round_planner.gd`, the tree's target pick and the tree half
  of `_act`), one file per pull request. Depends on 3.3. Proof: row (d) flips; the census `tree` tag at 0.
- [ ] 4.7 MV-17: `ai_shooting.gd`: the weapon readers the core adapter needs move to `battle_sim.gd`, the rest is
  deleted. Depends on the melee and pre-attack-beats deletions.
- [ ] 4.8 MV-18: closing: census and blocker rows final, `docs/one_core/SWITCHES.md`, this change archived.
