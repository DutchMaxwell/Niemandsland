# Tasks

- [x] 1.1 After this proposal and rules epochs 142 and 143 merge, ship the epoch-144 implementation in one PR, serial
  with other epoch bumps. Start with red-first Rust and Godot tests proving that at epoch 143 a live AI Vanguard unit
  is blocked by an enemy Vanguard base and a gated Scout strips enemy Scout bases. Add `vanguard: bool` to
  `DeployEnemyBase` and optional fail-closed `enemy_vanguards` to `PlaceQuery` (`NmlCore.deploy_place`), pass
  core-derived `vanguard` facts from `SoloController.bases_of_slot` / `deploy_spot`, and gate the `place_turn`-aligned
  filter behind frozen `EPOCH_144_DEPLOY_PLACE_ENEMY_FILTER`. Bump `CURRENT_RULES_EPOCH` and
  `AiActRecorder.rules_epoch` from 143 to 144, update fixture epoch pins, verify `epoch_gate_check.py`, identity games
  (or recorded-replay parity below 144), headless gdUnit suites, and archive this change.
