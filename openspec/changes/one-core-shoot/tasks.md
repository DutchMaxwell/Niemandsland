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
