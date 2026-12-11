# Tasks

## S1. the table shows and offers the core's volley

- [x] D1 feat(core): one volley weapon-selection function shared by the resolver and the read-only `volley_shots` query;
  the human volley's tracers and the split-fire offer read it.
- [ ] X1 refactor(solo): `_solo_attack_groups` and its orphaned helpers are deleted.

## S2. the core decides the player's shooting target

- [x] D2 feat(shoot): the targeting pick asks the core (`CoreActivation.shoot_verdict`, the `volley_shots` record of the
  open activation); a weapon that rolls dice makes the target legal. The record says why it is not (reach after
  Aircraft / Ranged Shrouding, a lost Indirect waiver, a spent Limited weapon, no line of sight); the table keeps only
  the refusal text (base-edge distance, LOS blocker). NML_ONE_CORE_ACTIVATION=0 keeps the table check, said once a game.
- [ ] X2 refactor(solo): the table's target maths (`_solo_validate_target`'s shooting half and its 17 helpers) is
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
