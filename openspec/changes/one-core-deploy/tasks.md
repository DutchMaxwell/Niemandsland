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
