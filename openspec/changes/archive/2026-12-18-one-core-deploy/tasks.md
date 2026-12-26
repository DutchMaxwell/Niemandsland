# Tasks

Each task is one pull request to `main`. Proof per task: a test red before the change and green after it, and the
existing deployment parity suites green with zero script errors.

## 1. Hand-placed deployment legality

- [x] 1.1 refactor(core): the rules core judges a hand-placed unit's deployment (`deployment::deploy_break`,
  `NmlCore.deploy_break`, `main.table_deploy_break`). Whole-base style zone check from `EPOCH_105_ZONE_BASE_EDGE`,
  exact float centres and radii for `Zone::Disc`, planar base-edge-to-base-edge Scout gap on round and oval bases from
  `EPOCH_73_V36`, and full unit measurement including joined heroes (`get_alive_models_with_attached`). Proof:
  `core/nml-core/src/tests/deployment/deploy_judge.rs`, `test/deploy_judge_door_test.gd` (style rim, edge, Scout gap,
  joined hero, fractional disc centre, oval enemy), and `e2e_solo_deploy_zone_warn_test`,
  `e2e_ft_01_deployment_test`, `e2e_ft_02_scout_test`. Epoch: none (warn and allow only).

## 2. AI deployment through the rules core

- [x] 2.1 refactor(core): the AI's deployment draws (`NmlCore.deploy_fill`, `deploy_order`) and spots
  (`NmlCore.deploy_place` over `deployment::deploy_turn`) come from the rules core; joined-hero bases ride in the query;
  the mission friend reach is measured on real bases (`deploy_place_id_reach`); the doors fail closed; a guest never
  places the AI. Proof: `test/one_core/core_deploy_place_door_test.gd`, the deletion blocker
  `test_no_table_code_draws_or_searches_the_ai_deployment`, `test/solo_deploy_gates_test.gd`, the Vanguard and Scout
  suites (`test/v36/ux_12..14`, `f1b_registry_rows`, `w31_f1_vanguard_books`). Epoch: none (placement is a choice).
- [x] 2.2a feat(core): the finish's end-state judge and fixed units, core only (`deployment::settle_verdicts`,
  `deploy_finish_fixed`): one verdict per unit (zone, table edge, forbidden rest, coherency, overlaps, 1" to an enemy);
  a fixed (player-placed) unit is never moved by the finish and stays an obstacle. Proof:
  `core/nml-core/src/tests/deployment/settle_verdicts.rs` (one case per verdict kind, the recorded seed-33 finish as an
  expected-illegal verdict, byte identity of `deploy_finish_all` against digests taken before the mask). Epoch: none.
- [x] 2.2 (done: #4350, #4364, #4367, #4370) refactor(core): the finishing pass (overlap resolve, coherency repair, regiments, joined heroes, skirmish
  chains) and Re-Deployment come from the rules core.

## 3. Mission reserves through the rules core

- [x] 3.1 refactor(core): the arrival die, the lost reserves, the one recycled copy and the phase quota are asked of the
  rules core (`NmlCore.mission_arrivals`, `mission_reserves_lost`, `mission_recycle_due`, `deploy_phase_quota`). Proof:
  `test/one_core/core_mission_reserve_door_test.gd`, the deletion blocker
  `test_no_table_code_decides_the_mission_reserve_rules`, `test/e2e/e2e_last_stand_recycle_test.gd`. Epoch: none.
- [x] 3.2 (done: #4308, #4518) refactor(core): the Reinforcement, Spawn and Split spots come from the rules core (`NmlCore.arrive_one`).
- [x] 3.3 refactor(deploy): who a mission reserve rule covers, which units are held, roll the round's die or are lost
  with nothing on the table, and what a human mission reserve placement breaks are the core's
  (`NmlCore.mission_reserve_sides`, `mission_reserve_round`, `mission_reserve_judge`). Rule: GF Advanced 3.6.0 p.26 The
  Rescue, Last Stand. Parity; known deviations (an Ambush reserve counts as on the table for the Last Stand loss, the
  human placement is refused, the zone reads the centre, the gates read the AI's side) scheduled as fixes. Proof:
  `test/one_core/core_mission_reserve_round_door_test.gd` (frozen table filters, state sweep), the judge witness in
  `test/e2e/e2e_mission_reserves_test.gd`, `core/nml-core/src/tests/deployment/mission_reserve.rs`. Epoch: none.
- [x] 3.4 fix(deploy): a human mission reserve that lands is an ordinary unit again (its `mission_reserve` flag goes
  with the reserve flag, as `_finish_reserve_arrival` does for the AI's), so a landed Last Stand attacker that is
  destroyed for the first time returns once like any other (GF Advanced 3.6.0 p.26 Last Stand "When an attacker's unit
  is fully destroyed for the first time, it is placed in reserves"). Proof: `test/e2e/e2e_mission_reserves_test.gd`.
  Epoch: none (only the human hand-over lands a unit this way).

## 4. Hand placement judged by the rules core

- [x] 4.1 refactor(core): `PlacementGhost.validate` asks `NmlCore.ghost_legal` (`deployment::ghost_legal`) and the
  deployment phase zone check asks `deploy_zone_contains`. Proof: `test/one_core/core_ghost_legal_door_test.gd` (parity
  sweep against the frozen table law, AoF: Regiments block, fail closed), the deletion blocker
  `test_no_table_code_judges_a_hand_placed_pick`, `core/nml-core/src/tests/deployment/ghost_legal.rs`. Epoch: none.

## 5. Hero joins judged by the rules core

- [x] 5.1 (done: #4349) fix(solo): a list's joined Hero is attached only when the rules core allows it
  (`NmlCore.hero_join_refusal` over `rules::hero_join_refusal_for`): GF / AoF Advanced 3.6.0 p.14 and AoF: Regiments p.16 "Heroes with up to Tough(6)
  may deploy as part of one multi-model unit without another Hero"; the Skirmish books never join. A refused Hero
  deploys as his own unit with a battle-log line. Proof: `test/hero_join_gate_test.gd`, the cargo case
  `rules::tests::a_hero_joins_only_by_the_book`. Epoch: none (joins are list input; a record carries its attachments).

## 6. Deployment order judged by the rules core

- [x] 6.1 refactor(core): a hand-placed table's order warning asks `NmlCore.deploy_order_break`
  (`deployment::deploy_order_break`): GF / AoF Advanced 3.6.0 p.6 "the players continue alternating in placing one unit
  each" from the roll-off winner (one unit ahead at most), and the 3.6.1 Scout "After all other units are deployed".
  Warn and allow, as before. Without a roll-off the first placer stands in for it and the lines say so. Proof:
  `test/one_core/core_deploy_order_door_test.gd` (parity sweep against the frozen table law), the FT-1 e2e,
  `core/nml-core/src/tests/deployment/deploy_judge.rs`. Epoch: none (a warning, nothing is decided).
- [x] 6.2 refactor(core): the start gate asks `NmlCore.deploy_start_refusal` (`deployment::deploy_start_refusal`): GF /
  AoF Advanced 3.6.0 p.6 "Once all units have been deployed, the game begins"; set aside (Ambush, mission reserve),
  embarked, joined or dead units never hold the start; Scouts are not exempt. Proof:
  `test/one_core/core_deploy_start_gate_door_test.gd` (parity sweep against the frozen table law), the deletion blocker
  `test_no_table_code_decides_which_units_hold_the_start`, `core/nml-core/src/tests/deployment/deploy_judge.rs`.
  Epoch: none (the gate refuses a button press; no recorded game changes).

## 7. Objective markers through the rules core

- [x] 7.1 refactor(core): the defender's objective markers ask `NmlCore.objectives_generate` (`objectives::generate`,
  "PLACING OBJECTIVES": D3+2 markers, the roll-off for the first placer, alternate markers outside both deployment
  zones, over 9" apart, never on impassable terrain). Parity: the door's stamp equals `ObjectiveLayout.generate`'s on
  every polygon style of the catalog, fixed and rolled counts, a board with containers; a disc zone, which the table
  layout cannot read, is judged by the core.
- [x] 7.2 (done: #4391) refactor(deploy): delete the table's layout (`ObjectiveLayout.generate`, `_count`, `_roll_off`, `_sweep` and
  their constants); the arena's doctrine branch moves into tools/ or through the door.

## 8. Deployment coherency across heights

- [x] 8.1 fix(deploy): the deployment finish (`settle_verdicts`, `repair_deploy_coherency(_fixed)`,
  `repair_once_toward_forward`, through the `deploy_settle` door) stands each model at `sight::surface_y_m` and links a
  pair whose heights differ by more than 1" at 3" edge to edge: GF v3.6.0 Advanced p.12 CLIMBABLE TERRAIN "a coherency
  of 3" is allowed to models at different elevations", terrain up to 1" tall ignored. The "cannot fit at the top"
  condition is not modelled (the table's `CoherencyChecker` reading). Epoch 128 (`EPOCH_128_DEPLOY_COHERENCY_HEIGHT`);
  below it every base stands at 0, the flat 1" rule. Proof: `core/nml-core/src/tests/deployment/coherency_height.rs`.

## 9. Ambush arrivals through the rules core

- [x] 9.1 refactor(deploy): a held unit's arrival window asks `NmlCore.arrival_window` (`deployment::arrival_round`,
  `deployment::may_arrive`): GF / AoF Advanced 3.6.0 p.13 Ambush "At the start of any round after the first"; army
  books 3.6 Rapid Ambush "including the first", Ambush Re-Deployment "at the beginning of the next round", a mission
  reserve in the round its roll succeeded. The snapshot's `earliest_arrival_round` is that window (a Re-Deployment's
  return date, a mission reserve's rolled round or -1 before it) instead of 1 / 2. Proof:
  `test/one_core/core_arrival_window_door_test.gd` (parity sweep against the frozen table window),
  `test/battle_sim_capture_test.gd`, `core/nml-core/src/tests/deployment/arrival_turn.rs`. Epoch: none (the round is
  read by no rule outcome; the core's Reinforcement beat sets its own dates).
- [x] 9.2 fix(core): a GF Infiltrate Aura carrier arrives at Infiltrate's ring. GF Dwarf Guilds 3.5.3 army book,
  Infiltrate Aura "This model and its unit get Infiltrate"; Infiltrate "may be deployed anywhere over 3" away from enemy
  units". `deployment::arrival_rings` reads the unit's Aura Channel grants (own, item-granted or a joined hero's) for
  its own ring: 3" instead of Ambush's 9" for a profile the import's aura pass did not expand. Repel Ambushers and the
  Ambush Beacon circle are untouched. Epoch 132 (`EPOCH_132_INFILTRATE_AURA_RING`); below it the old reading replays.
  Proof: `core/nml-core/src/tests/deployment/arrival_rings.rs`, `test/one_core/core_arrival_rings_door_test.gd` (the
  registry sweep at 131 has no diff, at 132 exactly the two gf Dwarf Guilds Infiltrate Aura cases move).
- [x] 9.3 refactor(deploy): who casts an Ambush arrival ring or a beacon circle is the core's
  (`NmlCore.arrival_projection`, `deployment::arrival_projection`): a destroyed unit or one held in Ambush reserve casts
  nothing, every other model rings with its base radius and its unit's Repel Ambushers; an Ambush Beacon carrier on the
  table and outside a transport projects its circle. The human arrival warning's beacon waiver and the 12" beacon
  notice are the core's too (`NmlCore.arrival_warning`, `beacon_reads`' notice). Rule: GF Advanced 3.6 p.13 Ambush
  "over 9" away from enemy units"; army books 3.6 Repel Ambushers, Ambush Beacon. Parity (an embarked unit's
  tray-parked models still ring, as before; scheduled). Proof: `core/nml-core/src/tests/deployment/arrival_rings.rs`,
  `test/one_core/core_arrival_projection_door_test.gd` (frozen table builders, state sweep), identity games.
- [x] 9.4 fix(deploy): a unit inside a transport casts no Ambush arrival ring (`deployment::arrival_projection`): it is
  in its transport, not on the table, and its models park on the owner's tray, so the old builder rang the tray spot
  and could block an AI arrival or warn a human one. Rule: GF Advanced 3.6 p.13 Ambush "over 9" away from enemy
  units" (the transport's own models still ring). Proof: `test/e2e/e2e_ambush_embarked_ring_test.gd` (AI arrival and
  human warning, each with its on-table twin), `core/nml-core/src/tests/deployment/arrival_rings.rs`, identity games.
- [x] 9.5 fix(deploy): online, a roles mission's reserves roll at the round start (a game rule, two humans may play it):
  the host's round-start driver `_online_ambush_arrivals` runs the same door as solo and hot-seat
  (`_solo_mission_reserve_rolls`: `NmlCore.mission_reserve_round`, `mission_arrivals`, the host's tray), each rolled
  round rides the wire (`mission_arrival_round`, a syncable unit property) so the owner's hand-over places the winner,
  and a Last Stand loss sends the lost models' death. Rule: GF Advanced 3.6.0 p.26 The Rescue, Last Stand. Proof:
  `test/e2e/e2e_online_mission_reserve_rolls_test.gd`, the two-instance relay run `--mission-reserves-only`. Epoch: none.

## 10. The deployment stream moves into the core (no outcome changes)

- [x] 10.1 refactor(deploy): the guided and the online/hotseat roll-off hand a seed to the door `NmlCore.roll_off_seeded`
  (`deployment::roll_off_seeded`: the core seeds the stream, `GodotRng::new(seed)` = the table's `rng.seed = seed`) and
  read the core's winner; the table compares no dice and holds no generator; the online host mints a fresh seed per
  roll-off from the clock instead of `randomize()`. Rule: GF Advanced Rulebook 3.6.0 p.6/p.7 (one die each, the
  higher die wins, ties roll again; the winner deploys first and opens round 1). Proof: the door rolls the old table
  stream's dice for 400 seeds (`test/deployment_roll_off_test.gd`), the roll-off replay test, identity games.
- [x] 10.2 (done: #4454) refactor(deploy): the AI deployment queue's stream (`deploy_fill` -> `deploy_order`) seeded by the core.
- [x] 10.3 (done: #4458, #4484, #4499, #5143) refactor(deploy): the AI's drop list (attached heroes, embarked cargo) decided by the core.
- [x] 10.4 (done: #4482, #4484, #4637) refactor(deploy): the side setup (marker ownership by side, the zone rect) as a door answer.
- [x] 10.6 refactor(deploy): the Scout band and gap (`NmlCore.scout_band`), the zone a placed AI unit is held to
  (`deploy_place` answers `contain` / `contain_shaped` / `vanguard_note`, `deployment::placed_containment`) and the
  enemy bases the Scout gap counts (`deploy_break` takes `enemy_facts`, `deployment::scout_gap_foes`) are the core's;
  the table's band rectangle `SoloController.scout_extended_zone` is deleted. No outcome changes. Proof:
  `core/nml-core/src/tests/deployment/scout_band.rs`, `test/one_core/core_deploy_place_door_test.gd`, identity games.
- [x] 10.7 refactor(deploy): how the deployment doors treat a unit is the core's (`NmlCore.deploy_unit_kind`,
  `deployment::deploy_unit_kind`): Strider / Flying (ignores terrain), Vanguard by name where the book fields it or by
  any rule on the Vanguard primitive (own or item-granted), the Vanguard entry's `place_in`, and a book chain of 6" or
  less (skirmish). `SoloController.deploy_spot` and `deploy_finish` pack its answer for `deploy_place` /
  `deploy_settle` and read no rule name, registry entry or book chain themselves. No outcome changes. Proof:
  `core/nml-core/src/tests/deployment/deploy_unit_kind.rs`, `test/one_core/core_deploy_unit_kind_door_test.gd`
  (registry and in-repo list sweep against the frozen table reading), identity games.
- [x] 10.8 refactor(deploy): who wins a pair of roll-off dice (`NmlCore.roll_off_winner`, `deployment::roll_off_winner`,
  which `roll_off_traced` judges every pair with) and which side places the first Re-Deployment unit
  (`NmlCore.redeploy_first_side`, `deployment::redeploy_first_side`) are the core's: the online guest checks the host's
  result against the core's winner, and `main._solo_run_redeployment` hands the roll-off winner and runs the pass from
  the core's side. Rule: GF Advanced Rulebook 3.6.0 p.4 ROLL-OFFS, p.7 (the roll-off winner gets round 1's first
  turn); army books 3.6.1 Re-Deployment ("starting with the player that activates next"). No outcome changes. Proof:
  `core/nml-core/src/tests/deployment/roll_off_order.rs`, `test/one_core/core_roll_off_order_door_test.gd` (sweep
  against the frozen table code, a planted inverted rule goes red), identity games.

## 11. Attack & Defend phase zones judged base-edge (behaviour change, human hand-over only)

- [x] 11.1 fix(deploy): the phase-zone gate (`main._solo_phase_zone_violation`) asks the core door `deploy_break`
  (area "style", every base fully within) instead of testing the unit's centre point; the refusal is logged. Rule: GF
  Core Rules 3.6.0 Deployment ("the players alternate in placing one unit each within 12" of their table edge"), the
  same base-edge judgement the style zones use. Proof: `test/e2e/e2e_deploy_phase_zone_edge_test.gd`, identity games.
- [x] 11.2 fix(deploy): a mission reserve (The Rescue, Last Stand) arrives with every base fully inside its zone, one
  test for both seats: the human judge (`deployment::mission_reserve_judge`) reads every model base instead of the
  unit's centre, and the AI placer's shape test (`arrive_one_with_beacon`) reads `zone_admits_base` at the rules epoch
  instead of the model centres (below `EPOCH_135_MISSION_RESERVE_BASE` the centres, as recorded games played). Rule: GF
  Advanced 3.6.0 p.26 "within 12" of any table edge", read as p.6 "fully within 12"" (Core Rules 3.6.0 write plain
  "within" for the same placement). Proof: `core/nml-core/src/tests/deployment/mission_reserve.rs`,
  `test/e2e/e2e_mission_reserves_test.gd`, identity games incl. The Rescue and Last Stand. Epoch: 135.

## 12. The Reinforcement landing zone through the rules core

- [x] 12.1 refactor(deploy): the Reinforcement landing band, the enemy ring and the arrival round come from the door
  `NmlCore.reinforcement_zone` (`deployment::reinforcement_zone`, read off `UnitStatic.reinforcement`, the same answer
  the core's round-start arrival reads), and whether a placed copy arrives from `NmlCore.reinforcement_place_outcome`
  (the whole copy or the return is lost, RULING 08.12.b). Army books 3.6.1: at the next round's start,
  after Ambushers deploy, you may place a fresh copy wholly within 9" of any table edge, over 9" from enemy units. The table twins
  (`REINFORCEMENT_EDGE_IN`, `reinforcement_edge_m`, `reinforcement_enemy_ring_m`, `reinforcement_arrival_round`,
  `AMBUSH_MIN_ENEMY_DIST_M`) are gone. Every army-book carrier answers as before (9", 9" ring from epoch 73); a unit
  whose rules map has no Reinforcement entry is no carrier for the core (band 0), as its round-start arrival already
  treated it. Proof: `test/one_core/core_reinforcement_zone_door_test.gd` (sweep against the frozen table readers),
  `core/nml-core/src/tests/deployment/reinforcement_zone.rs`, identity games. Epoch: none.

## 13. Where a dropped unit's models stand through the rules core

- [x] 13.1 refactor(deploy): when the table puts a unit down at its spot (`SoloController._place_unit_at`: a regiment or
  a size mismatch after `deploy_place`, a reserve arrival without positions), the model positions come from the door
  `NmlCore.place_models` (`deployment::place_loose_models`: the footprint the leg checked - deploy from
  `EPOCH_113_ZONE_LAYOUT`, arrival from `EPOCH_114_ARRIVAL_LAYOUT`, shrunk under the book chain - or the fixed grid) and
  a regiment's joined heroes from `NmlCore.regiment_hero_spots` (`deployment::regiment_hero_models`, one row behind the
  block). The dump tools read `NmlCore.deploy_footprint`. The table's `_deploy_footprint_offsets` and its own grid are
  gone. GF / AoF Advanced Rulebook v3.6.0 p.7 Unit Coherency ("within 1" of at least one other model, and must stay
  within 9" of all other models"; AoF: Skirmish p.7 6"). No outcome changes. Proof:
  `core/nml-core/src/tests/deployment/place_models.rs`, `test/one_core/core_place_models_door_test.gd` (sweep against
  the frozen table drop, planted fault), identity games. Epoch: none.
- [x] 13.2 refactor(deploy): the AI reads the fixed grid clearance from `NmlCore.deploy_footprint_radius`
  (`deployment::deploy_footprint_radius`) using the living model count and largest base, including joined heroes.
  The checked placement offsets stay separate. Proof in `test/solo_zone_layout_test.gd` and the deployment tests.

## 14. Census bookings, 12.12. (doors and relabels without behaviour change)

- [x] 14.1 chore(census): the Reinforcement preferred point read (`main._reinforcement_prefer_point`) decides nothing; it is
  a deployment adapter (#4550).
- [x] 14.2 refactor(deploy): Scout eligibility asks the rules core (`NmlCore.deploy_scout`); `deploy_begin` is an adapter (#4553).
- [x] 14.3 chore(census): the reserve table-presence read (`main._solo_reserve_table_presence`) is a hand-over sensing
  step; the arrival rules stay with the core doors `mission_reserve_judge` / `arrival_warning` (#4556).
- [x] 14.4 chore(census): the live-base occupancy read (`SoloController.occupied_from_live_bases`) feeds the core door
  `arrive_one`; it decides nothing (#4559).
- [x] 14.5 refactor(deploy): the round a Spawn or Split unit counts as having arrived comes from the rules core
  (`NmlCore.arrival_stamp`: which origins count, from `EPOCH_73_V36`); `main._solo_stamp_rule_unit_arrival` is an adapter.
- [x] 14.6 refactor(deploy): the Reinforcement blocker circles — which bases block a returning copy, and with which
  radius (the base, or the base plus the enemy ring) — ask the rules core (`NmlCore.reinforcement_blockers`);
  `main._reinforcement_blockers` gathers the model facts and is an adapter.

## 15. Census bookings, 13.12.

- [x] 15.1 refactor(deploy): which rule lines a returning Reinforcement copy does not keep comes from the core door
  `NmlCore.reinforcement_copy_drop` (`deployment::reinforcement_copy_drop`, the exact-name predicate the refusal judge
  already uses); `SoloController.reinforcement_copy_rules` maps the answer back onto the original list (a String or a
  `{name}` Dictionary entry kept intact) and is a deployment adapter, not a rule.
- [x] 15.2 refactor(deploy): the Reinforcement landing flag (Strider / Flying -> the arrival search may ignore terrain)
  comes from the core door `NmlCore.deploy_unit_kind` via `SoloController.deploy_unit_kind`; `_reinforcement_pick_spots`
  only routes between the doors and the UI, and the max base radius it hands on is measuring, not a rule.
- [x] 15.3 chore(census): the Reinforcement spot router (`main._reinforcement_pick_spots`) decides nothing; it routes
  between the core's arrival spots, the owner's machine and the human placement ghost (a deployment adapter).
- [x] 15.4 refactor(deploy): the Re-Deployment pass packs only each row's geometry and the unit profile; the row's
  Scout, Strider/Flying, skirmish chain and Re-Deployment carrier facts come from the core door
  `NmlCore.redeploy_unit_facts` (`deployment::redeploy_unit_facts`), and `SoloController.redeployment_pass` is a
  deployment adapter.
- [x] 15.5 refactor(deploy): which placed enemy bases count for a live AI deployment turn (ignoring enemy Scout bases
  when placing a Scout) is decided by the core door `NmlCore.deploy_place` (`deployment::deploy_turn_enemy_bases` /
  `deploy_turn_for_enemies`) from unfiltered enemy bases + `enemy_scouts`; `SoloController.deploy_spot` and
  `bases_of_slot` drop their `non_scout_only` / `non_vanguard_only` rule filters and stay pure adapters.
- [x] 15.6 refactor(deploy): `NmlCore.roll_off_stream` owns advancing the caller's `RandomNumberGenerator` inside the
  GDExtension binding (`get_state()` -> `deployment::roll_off_traced` -> `set_state()`), retiring the
  `DeploymentRollOff.core_roll` GDScript wrapper and emptying `groups.deploy_sequence` (`-7` counted lines, 0 adapter
  growth). `SoloController.roll_off` hands `_rng` directly to `roll_off_stream`; no dice or stream-state logic remains
  in table code.
- [x] 15.7 refactor(deploy): `NmlCore.arrival_turn` selects the next offer from fresh held units and the previous
  offer, preserving the single opportunity per side in hotseat and online and the existing solo alternation.
- [x] 15.8 refactor(deploy): move mission reserve dice draws into the rules core (`deployment::mission_arrival_draw`,
  exposed as stream-bound `NmlCore.mission_arrivals_draw` via `NmlCore.bind_dice_stream`), share `_solo_tray_show` to
  display core-drawn faces in the real dice tray without re-rolling, route `main._solo_mission_reserve_rolls` and `SoloController.mission_arrival_rolls` through the core door
  preserving draw order, round guard, tray display and battle/dice logs, and reclassify `_solo_mission_reserve_rolls`
  from `groups.deploy_arrival` into `sweeps.deployment.adapters` (emptying `groups.deploy_arrival`).
- [x] 15.9 refactor(deploy): which recorded zone a side's Re-Deployment scans in is the core's pick
  (`deployment::redeploy_side_zone`: the first recorded non-Scout row of the side, else the supplied full table), and
  `SoloController.redeployment_pass` hands one optional rectangle per row over.
- [x] 15.10 refactor(rules): let the core decide whether a printed rule applies on the table and in simulation.
  Keep the fallback for a missing mechanics map.
