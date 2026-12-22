# Tasks

The tasks land in five bundled pull requests (each up to about 400 production lines, a pure deletion may be larger,
one family per pull request, two independent reviews): B1 = 1.4, 2.1, 2.2, 2.3 and 2.4 (the door's charge kind);
B2 = 1.5, 2.5, 2.6, 3.1, 3.2 and the player class of 2.3; B3 = 4.2 and 4.5; B4 = 4.1, 4.3 and 4.4; B5 = 3.3, 4.6, 4.7 and 4.8.
Every bundled task keeps its own proof: a test red on `main` first, the parity classes of
`docs/one_core/PARITY_RULING.md` (D-PAR1) stay green, and every Godot log is free of script errors. Rust tasks build and
test all three crates (`nml-core`, `nml-core-godot`, `nml-core-py`) with clippy. A deletion makes `tools/table_census.py`
(TABLE LINES LEFT) go down and flips its deletion-blocker rows in `test/one_core/deletion_blockers_test.gd` in the same
pull request. The task labels MV-n are the names the blocker rows use. Epoch for every task: none, unless it says otherwise.

The census also knows an AI layer (`ai_layer` in `tools/table_census.json`): planner code that only chooses for the AI
(which spell, which target, which spot), rolls no dice and decides no rule outcome. It is not table rules, so such an
entry leaves its group and TABLE LINES LEFT, and the report keeps it in view as `ai_layer <id> <lines> <reason>` under
`AI LAYER LINES`. Every entry needs a reason sentence, and `--check` is red when an entry is still counted in a group,
has no reason, holds a dice or random call, no longer exists, or is called from a counted rule function of
`scripts/main.gd`. The dice check follows calls: an entry is also red when any function of `scripts/` it reaches, call
by call, holds a dice or random call, and the message names the chain. Followed are calls on a script class, an
autoload singleton, a preloaded script or an inner class, bare and `self.` calls, calls on any other value (matched by
name), properties with a get/set body, functions passed by name and names quoted in a call. Calls are matched by name,
so a false red is possible and is settled in the manifest. Not followed (the guard's limit): a Callable that arrives as
a value (a parameter, a stored lambda); a signal emission into its handlers; a function name built at run time; calls
into the engine; and a method or property that several scripts define when it is used on a value whose class the
calling file never names (a typed parameter, a member or `super.` whose run-time subclass is named nowhere in the
file).

## 1. Before the door

- [x] 1.1 MV-1: debug builds take the core move step by default, as release builds do (#4270).
- [x] 1.2 MV-2: the tools-only GDScript oracle `SoloSim` is deleted (#4272).
- [x] 1.3 MV-3a: this change and six deletion-blocker rows, each naming the task that retires it: (a) a move the core
  declines falls back to `MovementPlanner.plan_unit_step` in `_core_move_plan` (MV-11); (b) `_move_toward` runs the
  GDScript executor `_execute_move` (MV-11; MV-5 rewords it); (c) a pick the core search does not use runs the GDScript
  search in `_planner_pick_unit` (MV-12; MV-8 narrows its guard and rewrites the row); (d) every grade but Albtraum plays
  the decision tree, `SoloGrade.preset_for` (MV-15 / MV-16); (e) the GDScript corridor probe `_charge_path_probe_impl`
  plans the corridor with `_plan_move` (MV-9c); (f) the charge declaration gate `charge_path_probe` runs that probe
  (MV-9b). No production lines (#4278). Proof: the planted-fault case reports each row (seven needles across the six
  rows), and a fault planted in the real sources turns exactly that row red.
- [x] 1.4 MV-3b (B1): the Stage A position parity report recorded again through the door. `tools/position_parity.gd` passes
  `rules_epoch = AiActRecorder.rules_epoch` in its envelope and clears `core_move_door` (2.2) so its table half keeps
  measuring the GDScript executor and never compares the core with itself; the report is classified by D-PAR1, with
  legality judged by the core's placement checker on both ends. Depends on 2.1 and 2.2. Proof: three runs give the same
  report; 0 `ILLEGAL-CHOICE` on the core side; a planted fault (the core's landing shifted by one inch) reads as a
  difference. B1: three identical runs at the live epoch (304 positions, 123 equal, 262 within 0.5", 0 declined), the
  baseline recorded again; D-PAR1 left 1 case illegal on the core side only and 6 on both sides, which the door holds
  (findings for B2); the planted one-inch shift reads as a difference.
- [x] 1.5 (B2) Census groups, so every deletion below can show the counter going down. Tools and tests only. Depends on
  nothing; parallel. (a) `movement_planner.gd`, `ai_mission_eval.gd` and the small AI files (`ai_clone.gd`,
  `ai_shooting.gd`, `ai_round_planner.gd`, `ai_targeting.gd` stays outside this family because `main.gd` AI shot assembly
  uses it; `move_recorder.gd` and `policy_order.gd` join `move_files`). (b) A group `move_executor` of
  `scripts/solo/solo_controller.gd:<function>` ids: `_execute_move`, `_plan_positions`, `_plan_move`, `_core_move_plan`,
  `_core_move_step`, `_core_move_diff`, plus every function of that
  file whose production callers are all in the group: the plan cache (`_plan_signature`, `_plan_cache_store`), the
  terrain-grid builders (`_terrain_grid_in`, `_avoid_fine_cells_in`, `_forbid_cells_in`), the move selfcheck
  (`_move_check_on`, `_move_v2_same`) and the executor's other helpers (39 functions / 1,380 lines after B2 deletes
  `_charge_path_probe_impl` + helpers and routes `charge_path_probe` to the core). Their production callers outside the
  group go into `allowed_callers`, the ones inside as `@move_executor`.
  (c) Groups `move_tree` (`_act`, `_solve_position`, `_plan_for_round`, `prime_round_plan`, `_difficulty_target_pick`)
  and `move_research` (`_clone_active`, `_solve_clone`, `_teacher_rows_on`, `_teacher_row`, `_flush_teacher_row`,
  `_nearest_menu_entry`, `_playout_net_gate`, `_pick_features_wanted`), with owners naming `one-core-move` tasks.
  Proof: `table_census.py --check` green, a census test red on `main` first. Landed in B2.

## 2. The move door

- [x] 2.1 MV-4 (B1): the door `NmlCore.unit_move(h, unit, kind, dest, target, band_in, fast, guard, rules_epoch)` in
  `core/nml-core-godot`: on a captured handle it runs `MoveRules::plain_move` (Advance, Rush, a move away,
  consolidation) or `MoveRules::charge_move` with `snap_charge` (a charge), checks the landing with
  `mv::legal::landing_illegal`, and answers the positions per unit, the trails, the Dangerous models and dice (Tough
  weighted), the climb, the budget, the charge cut and the stop-short counts the clamp notes need, and `illegal`. A
  field the core's `Landing` lacks is added there as metadata (split into an `nml-core` and a `nml-core-godot` pull
  request above 120 lines). Depends on nothing; parallel with 1.5. Proof: a gdUnit door test red on `main` (no method):
  the same positions as the parity harness's `position_action` call to 1e-9, `illegal` empty; goldens byte-identical
  and the Python replay gate green (an input only the door sends, ADR 0002 last paragraph).
- [x] 2.2 MV-5 (B1): the table's non-charge moves ask the door first. `CoreActivation.unit_move` captures the controller's
  state, calls the door, lands the answer through `_apply_model_positions` (which also sends it to the other machine),
  fills the controller's move facts (paths, budget, Dangerous dice, climb, clamp notes) and records one `move`
  decision; `_execute_move` asks it when the move is neither a charge nor a player's order, and runs the table
  executor only on a refusal (counted, printed once). B1 changed this: a refusal holds the unit with one battle-log line
  (the requirement "A move the rules core refuses holds the unit"); the table executor runs only for a player's move, a
  core-absent game or a fixture controller without a board (row (b)). The door refuses only what a landing adds to the
  start (a unit torn by casualties keeps its move), a charge may end out of coherency "or as close as possible", and the
  separation backs off 1" from the unit it fought. B1 soak (24 games): 625 moves landed, 20 held (the core's own
  executor breaking a rule; named, B2), 0 script errors. A controller variable `core_move_door := true` that only the
  parity harness clears. Covers NACHTMAHR's Advance, Rush, kite and objective moves, consolidation, the separation
  move, Hit & Run, both-AI games and the AI seat of an online room. A move run while `_player_move` is set (the hidden
  Auto verbs and their preview) stays on the table executor until Q3 is answered, counted as its own refusal class:
  the door has no player flag, and the table never re-aims a player's order around Dangerous ground (no
  `_danger_detour`) nor lets the toll gate override it (`through_toll_verdict` gets the flag). Rewords row (b) to the
  fact that is left: a move the door refuses runs the GDScript move executor. About 90 production lines. Depends on
  2.1. Proof (B1): every seat lands the door's answer in an e2e seat matrix (solo Advance, both-AI Rush, the online AI
  seat on both machines, a hotseat-auto consolidation, an AI charge), red on `main`; a refusing door holds the unit with
  one line, red on `main`; the 24-game both-AI soak at the live epoch: 0 door fallbacks, every landing `illegal` empty,
  20 holds named for B2 (not the 0 refusals first asked for); the clamp-note and Auto-verb e2e tests green.
- [ ] 2.3 MV-6: the refusal classes the 2.2 soak shows, one pull request per class (expected: a regiment tray slide, a
  joined or spawned unit). Each: the door branch and its test. Depends on 2.2. Proof: that class's fallback count is 0
  in a repeated soak. Empty when the soak shows no fallback. Player Auto moves (OD-M1 (a)) landed in B2: `player` flag
  on `NmlCore.unit_move` / `MoveRules::plain_move_player` (no danger sidestep, no toll override), `_execute_move` routes
  `_player_move` (`execute_intent` + `preview_intent`) through the move door, and `movecall.rs` refines pre-existing
  `coherency` (by host unit) and `overlap`/`enemy_within_1in` (by other unit). Remaining in 2.3: Aircraft's mandatory
  straight run (`_act_aircraft` -> `_aircraft_move`, tracked by its own blocker row) and any remaining soak holds.
- [x] 2.4 MV-9 (B1, the door's charge kind): the AI charge move. When the charge door takes the charge, the table does not run `_charge_move` (the
  core lands the charge); every other `_charge_move` caller asks the door with a charge kind. Depends on 2.1 and on the
  charge door being on by default (one-core-melee). Proof: the melee goldens byte-identical, the charge door test
  green, an e2e charger that ends on the door's positions, red on `main`.
- [x] 2.5 MV-9b (B2): the charge declaration gate asks the core. `charge_path_probe` (called by `charge_illegal_why` and by
  the AI charge gate) asks `NmlCore.charge_reach` over `MoveRules::charge_reach` / `charge_reaches_contact` (which
  `core/nml-core/src/menu.rs` already uses) and gets back whether the corridor reaches contact and the band it was
  judged with (the Difficult cap), which the refusal sentence and the AI decision record print. Flips row (f);
  `charge_path_probe` leaves `move_executor`.
- [x] 2.6 MV-9c (B2): the GDScript corridor probe is deleted: `_charge_path_probe_impl` and the two functions only it calls,
  `charge_snap_fits_unit_budget` and `charge_snap_failed_clauses`; their unit cases in
  `test/solo_charge_corridor_gate_test.gd` go with them. Flips row (e).
- [x] 2.7 refactor(movement): ask the core which human drops set both round stamps. Preserve the
  click tolerance, whole-batch placement handling, peer updates and crossing callbacks.

## 3. The decision

- [x] 3.1 MV-7 (B2): Albtraum without its brain plays the core search (the hand leaf), not the decision tree:
  `SoloDifficulty.preset_for_nachtmahr` answers `planner_v0` whenever the core is up; the picker's line, start line
  and game record collector say so.
- [x] 3.2 MV-8 (B2): a pick the core search declines in a shipped grade holds the unit with one battle-log line naming the
  core's reason; the GDScript search runs only for research presets/env (or when the core is off). Rewrites row (c) to
  its narrowed guard.
- [ ] 3.3 MV-15: the tree grades on the core search, by a handicap knob the core reads at its root pick (off by default,
  so an old header replays unchanged). Blocked by Q1 (if Q1 says delete, the grade list shrinks to Albtraum instead).
  Deferred (Q1 settled: the tree stays): this waits for the work that replaces the decision tree, a trained opponent
  or the core search with grade knobs.
  Proof: all three crates, the replay gate byte-exact on old headers, knob off = the same pick; a 3 x 20-game ladder
  smoke that keeps the grades in order.

## 4. Deletions

- [x] 4.1 MV-10: the research arms only GDScript serves (behaviour cloning, net playouts and the policy hooks of
  `ai_planner.gd`, with their tools and flags). Blocked by Q2. Proof: census down, no `NML_CLONE` or `NML_PLAYOUT_NET`
  left in `scripts/`.
- [x] 4.2 MV-11 (B3): the GDScript move executor (`_execute_move`, `_plan_positions`, `_plan_move`, the core move step and its
  selfcheck, the plan cache, the terrain-grid builders) is deleted. `_move_toward` and `_move_away` call `_door_move`
  directly, and a door refusal holds the unit with one line. The executor tests moved to the door; the parity harness's
  table half is frozen (`baseline.json` + `formation_call["planned"]`). Rows (a) and (b) flipped; `move_executor` at 0.
- [x] 4.3 MV-12: the GDScript search (`AiPlanner.plan_with_rollout` and its search-only functions, one file per pull
  request) and the tools only it drives; the statics the core reads stay. Depends on 3.1, 3.2 and 4.1. Proof: row (c)
  flips; an arena smoke shows no GDScript search phase.
- [x] 4.4 MV-13: `ai_mission_eval.gd` and the per-pick feature hooks; the core statics and act header say the core's own
  evaluator. Depends on 4.3 and 1.5. Proof: the act header is byte-identical for shipped presets; census down.
- [x] 4.5 MV-14 (B3): `movement_planner.gd`, `move_recorder.gd`, `tools/move_recheck.gd`, and the planner-internal tests
  are deleted; the pure 2D geometry helpers still called moved verbatim to `scripts/solo/geom2d.gd`, `fast_planner` /
  `fast_planner_guard` moved onto `SoloController`, `_flatten` moved verbatim into `act_recorder.gd`, and the
  `NML_CORE_MOVE` switch is retired (`docs/one_core/SWITCHES.md` updated). Census down; header digest unchanged.
- [ ] 4.6 MV-16: the decision tree (`ai_position.gd`, `ai_round_planner.gd`, the tree's target pick and the tree half
  of `_act`), one file per pull request. Depends on 3.3 and 1.5. Proof: row (d) flips; the census `tree` tag at 0 and
  the `move_tree` count (`_act`) down by the tree half. Deferred with 3.3: the tree is deleted only once a trained
  opponent or the core search with grade knobs replaces it.
- [ ] 4.7 MV-17: `ai_shooting.gd`: the weapon readers the core adapter needs move to `battle_sim.gd`, the rest is
  deleted. Depends on the melee and pre-attack-beats deletions.
- [ ] 4.8 MV-18: closing: census and blocker rows final, `docs/one_core/SWITCHES.md`, this change archived.

## 5. Movement census

- [x] 5.2h refactor(movement): ask the core for the signed movement changes and widening decision
  for one raw registry entry. Preserve explicit Charge overrides, duplicate consumption and log order.
  See `test/one_core/core_movement_entry_test.gd`.
- [x] 5.1 The Speed Feat spend door checks the activation window. The table applies its answer and logs the
  refusal. The movement sweep lists the spend adapter and its ring display helpers. Move band calculation
  and replay of the once-per-game bonus are unchanged.
- [x] 5.2 chore(census): expose the table's movement-band rules in `groups.movement` and `sweeps.movement`
  (`tools/table_census.json`): count the 7 movement-distance constants and 12 band-computation functions in
  `scripts/movement_range_controller.gd` (`move_bands_for_props`, `_grounded_in_terrain`, `bands_for_unit_board`,
  `bands_for_model`, `ui_bands_for_model`, `_activation_bands`, `_with_human_move_rules`, `_with_bounding`,
  `_with_musician`, `move_band_rule_names_for_props`, `_note_band_rule`, `_rule_base_name`) plus the 3 band/Musician
  wrappers in `scripts/solo/solo_controller.gd` (`move_bands_for_unit`, `sim_move_bands`, `musician_move_bonus_in`)
  with their complete `allowed_callers`, and classify the 4 pure plumbing/geometry/door-relay closure helpers
  (`_flush_band_trace`, `_terrain_sampler`, `base_radius_for_props`, `CoreActivation.bounding_worst_reach_in`) as
  `sweeps.movement.adapters` alongside the existing display-only ring helpers. Counted movement lines rise from 24 to
  349 (+325, 63 call sites) and movement adapters rise by +71 lines; no production code or gameplay changes.
- [x] 5.2n refactor(movement): ask the rules core once for the ordered movement rule names, preserving
  table edge trimming, case and Aura suffixes. Remove `_rule_base_name` and keep the band passes counted.
- [x] 5.2p chore(census): classify `SoloController.charge_illegal_why` as a movement adapter. The
  core selects the first failed clause. The table formats it and passes through errors.
  See `test/one_core/core_band_callers_test.gd` and `test/solo_charge_corridor_gate_test.gd`.
- [x] 5.3 refactor(movement): add `combat::charge_from_distance_in` (epoch-73 centre-vs-flat-edge rule using
  `contact_gap_in(..., None)`, preserving supplied `centre_in` below epoch 73, on null target, and on `INF` without
  altering `distance_in` at epoch 66 or `charge_estimate_gap_in`), expose `NmlCore.charge_from_in`, route
  `SoloController.charge_from_in` through `CoreActivation.charge_from_in` (preserving joined bases and pre-drag
  `start_xz`), and reclassify `SoloController.charge_from_in` (with `CoreActivation.charge_from_in`) from
  `groups.movement` into `sweeps.movement.adapters`.
- [x] 5.2a refactor(movement): ask for activation bands before a target is selected. An empty target ID at
  the binding skips target modifiers and preserves chosen movement bonuses. Keep rejecting unknown nonempty
  targets and stale handles. See `test/one_core/core_activation_bands_door_test.gd`.
- [x] 5.2k refactor(movement): ask the core for the Musician bearer's movement bonus from the live
  rule names and selected book entry. Preserve the missing-book fallback and explicit zero. See
  `test/one_core/core_musician_movement_test.gd`.
- [x] 5.2l refactor(movement): fold the positive Musician bonus once in the core for simulation,
  recording and replay. A missing Charge starts from the original Rush. See
  `test/parity_musician_bands_test.gd`.
- [x] 5.2m refactor(movement): share the core band addition with the human rings and drag cap.
  Start from raw integer bands, then apply Musician and maximum Bounding without a roll or board capture.
  See `test/one_core/core_human_preview_bands_test.gd`.
- [x] 5.2q refactor(movement): route permanent movement band eligibility and Aura-alias deduplication
  (`unit::permanent_move_band_key` -> `NmlCore.permanent_move_band_key`) into the core for
  `MovementRangeController.move_bands_for_props`, covering accepted primitives, Aura suffix, duplicates,
  `uses_per_game` exclusion (Speed Feat), and original-point key consumption while keeping `move_bands_for_props`
  counted. See `test/one_core/core_permanent_move_band_door_test.gd`.
- [x] 5.4 refactor(move): read the raw starting bands and the printed Fast and Slow deltas, including Swift's veto,
  from the core without capturing a board. Keep the remaining movement pass counted.
- [x] 5.4a refactor(movement): complete the printed pass with Quick, Rapid Advance and Rapid Rush.
  Return consumed and widening names in order. Keep the registry pass counted.
  See `test/movement_range_controller_test.gd`.
- [x] 5.5 refactor(movement): factor `terrain::base_in_terrain_at` + `terrain::majority_in_terrain_within` (reused by
  `sim::grounded_speed_bonus_in`), expose `NmlCore.grounded_in_terrain(rows, within_in, type_at)`, route
  `MovementRangeController._grounded_in_terrain` through it (preserving first-model input, strict-majority ties,
  actual vs fallback radii, proximity inches, invalid/absent/empty board untraced false, and exact `band_trace` once
  with zero board capture), and reclassify `_grounded_in_terrain` from `groups.movement` into
  `sweeps.movement.adapters`.
- [x] 5.6 refactor(movement): port the MOR-19b Ethereal placement gate and `band_trace` verdict into
  `unit::ethereal_band_gate`, expose `NmlCore.ethereal_band_gate`, and route `move_bands_for_props` through it
  (preserving legacy always-on penalty through epoch 72, no-placement vs same-activation vs stale-activation checks
  from epoch 73, empty-board no-trace behavior, and exact single `band_trace` line; `move_bands_for_props` stays
  counted while remaining band rules are ported).

- [x] 5.4b refactor(movement): return ordered widening names alongside the final bands. Preserve caller entries,
  printed-first order, registry eligibility and trace order. Keep the public movement pass counted.
  See `test/v36/dat_16a_move_test.gd` and `test/one_core/core_movement_rule_name_test.gd`.

## Census bookings, 2026-12-13

- [x] 5.7 refactor(movement): the spell movement offsets and the final nonnegative band assembly of `move_bands_for_props` come from `NmlCore.fold_move_bands`.
- [x] 5.7a refactor(movement): expose `NmlCore.registry_move_bands` for the registry pass after printed movement.
  Preserve placement and terrain order, charge overrides, widening names and the last verdict. Keep
  `move_bands_for_props` counted until its separate caller change.
- [x] 5.7b refactor(movement): route `move_bands_for_props` through `NmlCore.registry_move_bands`.
  Preserve the caller's prior names and board trace scope. Report rejected inputs without substituting printed bands.
- [x] 5.8 refactor(movement): wire `NmlCore.grounded_in_terrain` to `terrain::grounded_in_terrain_at_epoch` (reusing
  `terrain::majority_in_terrain_within` and `terrain::movement_sample_majority`) with explicit `fallback_radius_m` and
  `rules_epoch` from `MovementRangeController._grounded_in_terrain`, simplify `SoloController.move_bands_for_unit` to
  pack all valid living model nodes/radii into `bands_for_unit_board` (and `move_bands_for_props({})` for null units,
  with zero GDScript epoch branch), and reclassify `move_bands_for_unit` from `groups.movement` into
  `sweeps.movement.adapters`.
- [x] 5.9 chore(census): classify `bands_for_model`, `bands_for_unit_board` and `_activation_bands` as movement adapters.
  Cover the first valid model, ordered positions and radii, ring sample, missing sampler, warnings and one trace
  flush per query in `test/one_core/core_movement_sample_epoch_door_test.gd`.
- [x] 5.10 chore(census): RELABEL the raw movement query, its ordered log names, the model preview and the
  human preview forwarding as movement adapters. Guard the raw pass, ring, drag, logging and recording
  paths in `core_human_preview_bands_test.gd` and the retired table loop in `deletion_blockers_test.gd`.
- [x] 5.11 Use the core capture rule for the live Strider and Flying charge exemption.
  Record it per activation and verify the difficult cap, charge reach and unchanged ledger.
- [x] 5.12 refactor(move): classify individual Difficult samples with `terrain::is_difficult` when a drag
  has no session verdict. Keep the existing session checks, free-play radius and bend warning.
- [x] 5.13 refactor(move): share the Melee Shrouding penalty and distance floor between static profiles and live
  charge capture. Preserve the order of grants and use living models for the live count.
- [x] 5.14 refactor(move): use the final model positions after snapping and charge close-in to decide placement
  and Dangerous Terrain crossings. Keep the separate test for starting in the terrain.
- [x] 5.15 refactor(move): check Speed Feat against the final AI action in the core. Preserve the human spending
  window and the earlier replay behaviour.
- [x] 5.16 refactor(move): use the core to stamp each animated path owner once in execution order before
  presentation. Ignore unowned paths.
- [x] 5.17 refactor(move): share the Teleport and Ethereal distance check between the simulation and proposed
  landings. Preserve the tolerance and exclude staying put.
