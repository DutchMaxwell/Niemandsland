# Tasks

## S1. the table shows and offers the core's volley

- [x] D1 feat(core): one volley weapon-selection function shared by the resolver and the read-only `volley_shots` query;
  the human volley's tracers and the split-fire offer read it.
- [x] X1 (done: #4381) refactor(solo): `_solo_attack_groups` and its orphaned helpers are deleted.

## S2. the core decides the player's shooting target

- [x] D2 feat(shoot): the targeting pick asks the core (`CoreActivation.shoot_verdict`, the `volley_shots` record of the
  open activation); a weapon that rolls dice makes the target legal. The record says why it is not (reach after
  Aircraft / Ranged Shrouding, a lost Indirect waiver, a spent Limited weapon, no line of sight); the table keeps only
  the refusal text (base-edge distance, LOS blocker). NML_ONE_CORE_ACTIVATION=0 keeps the table check, said once a game.
- [x] X2 (done: #4390, #4466, #4477) refactor(solo): the table's target maths (`_solo_validate_target`'s shooting half and its 17 helpers) is
  deleted once the master switch's retirement is decided.

## S3. the AI and the previews read the core's shooting reach

- [x] D3 refactor(shoot): one binding, `NmlCore.shoot_reach` (`sim::shoot_reach`: the shooter's range bonus and a range
  against a target through the volley's own `sight_def` - Aircraft cut, then live Ranged Shrouding with the army books
  3.6.1 not-moved and most-models gates), asked through `CoreActivation.shoot_reach` by the AI planner, the hover note,
  the targeting rings and fan, the overlay pick and the shot rows; the activation recorder and the tools read a unit's
  board-less bonus through `NmlCore.royal_legion_range_in`.
- [x] X3 refactor(shoot): the table's reach maths (`effective_shoot_reach_in`, `ranged_shroud_reach_in`,
  `ranged_shroud_spec`, `target_range_penalty_in`, `shooting_range_bonus`, `RulesRegistry.best_primitive_param`) is deleted.

## S4. the AI and the previews read the core's Indirect sight waiver

- [x] F4 fix(shoot): the table's Indirect weapon read (`SoloController.has_indirect_ranged`, given the shooter) counts
  a ranged weapon whose bearer carries the unit-level "Indirect when Shooting" (or gets it from an Aura), as the
  volley profile and the core already do; the AI target pick, its post-move shot gates, the hover count, the
  volley's sight waiver and the "did not Hold" note now agree with the volley.
- [x] D4 refactor(shoot): whether a shooter may fire without line of sight is the core's answer: its own Indirect
  weapons through `NmlCore.indirect_waiver` (`sim::indirect_sight_waiver`, read with no board at the live rules epoch so a
  table without an AI seat asks it too: the statics' Indirect flag,
  the book entry's `ignores_los` and the rules 3.6 needs-Hold stamp, the shooter alone or with its joined heroes), a
  spell's Indirect (the shooter's own token, the target's Indirect Mark) through `NmlCore.spell_granted_rules`; asked
  through `CoreActivation.indirect_waives` / `indirect_granted` by the AI planner, the previews, the overlay pick, the
  AI volley's shot rows, its "did not Hold" note and the tracers. The table's Indirect reads (`has_indirect_ranged`,
  `indirect_ignores_los`, `indirect_needs_hold`, `granted_indirect_of`, `grants_indirect_to_attackers`,
  `_solo_target_grants_indirect`, `_solo_mods_of_chain`) are deleted in the same change.

## S5. Census bookings, 12.12. (doors without behaviour change)

- [x] D5 refactor(core): a joined unit's living-model count (`SoloController.combined_alive`, read by the target gate and
  the shooting picks) is the core's `unit::combined_alive`, shared with the resolver's `sim::combined_alive` (#4557).

- [x] D6 refactor(sight): the melee preview asks `NmlSight.unit_terrain_los` for unit-centre sight. The core checks
  both living counts before terrain and the Aircraft exception, including when there is no board overlay.

## S6. Census bookings, 13.12. (adapter sweeps for uncovered groups)

- [x] S6.1 chore(census): the counted groups beats, wounds, morale, sight, coherency and targeting get call-graph
  sweeps in `tools/table_census.json`, so a door built there can move its caller to the adapters. Newly classified:
  `_regroup_pick`, `scaled_attacks_report` and `effective_attacks` are counted (`_regroup_pick` reaches the core
  move door's dice, so it cannot sit in the AI layer); `_regroup_land`, `_regroup_hold`, `_solo_own_gap_refused`,
  `_solo_log_own_gap_refusal` and `_volley_silence` are adapters. The movement
  group stays without a sweep: its call graph reaches the movement-range UI, which still applies move-band rules.
- [x] S6.2 chore(census): cover all eight `AiShooting` profile, log and data readers as adapters. Retain the file
  size and caller checks and reject any new unclassified declaration, even a helper without callers.
- [x] S6.3 refactor(targeting): the volley's alive/max attack scaling is the core's answer
  (`NmlCore.combat_effective_attacks`, `combat::effective_attacks`); `SoloController.effective_attacks` stays as the
  forwarding adapter its callers read, with no rule logic left in the table.
- [x] S6.4 refactor(targeting): expose `sim::count_living_bearers` and `sim::bearer_scaled_attacks_report` through
  `NmlCore.combat_scaled_attacks_report` (preserving per-copy division, name + attacks matching, sighted cap, default
  count, missing-loadout ratio fallback vs zero living bearers, and explicit silence causes); reclassify
  `SoloController.scaled_attacks_report` from `groups.targeting` into `sweeps.targeting.adapters` and word the core
  silence code in `_volley_silence`.
- [x] S6.5 refactor(wounds): `_solo_prompt_wound_allocation` captures a board handle and asks
  `NmlCore.wound_alloc_options` (`sim::wound_alloc_options`, reusing `hero_blocked_by_host`, `land_wounds_in_order`,
  `wounded_tough_lead` and `tough_pick_blocked` directly on `State`) per click for the open-prompt wound budget, legal
  next slots after partial picks, hero-last refusal (GF/AoF v3.6.0 p. 14) and single-wound kill-pip status (plus Tough
  continuation lead/blocked per p. 15 / epoch 137), keeping submit-time Tough refusal behaviour-neutral and moving
  `_solo_prompt_wound_allocation` from `groups.wounds` (now empty) into `sweeps.wounds.adapters`.
- [x] S6.6 refactor(targeting): use the core's per-profile sight waiver and live bearer count in
  `_solo_shot_eligibility`. Keep the ordered cues, sight pairs, scaled attacks and silence wording.
  See `test/one_core/core_dup_weapon_bearers_door_test.gd`.
- [x] S6.7 refactor(shoot): check Quality and Defense bounds in the core and count surviving attached Heroes
  after host losses from epoch 73.
