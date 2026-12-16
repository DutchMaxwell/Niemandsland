# Align live `deploy_place` enemy-base filter with v3.6 Scout, Vanguard, and mission-gate rules

## Why

Whole-side core deployment (`deployment::place_turn`) filters enemy bases by three v3.6 rules:

1. **Mission distance gates** (*Grimdark Future Advanced Rulebook v3.6.0*, p. 25 L1393, L1405, L1421, L1423; *Age of
   Fantasy Advanced Rulebook v3.6.0*, p. 25 L1449, L1473, L1477 — Attack & Defend missions such as *The Raid*,
   *Ambush*, *VIP Escort*, and *The Rescue*): units deploy `"over 12\" away from enemy units"` with no Scout or
   Vanguard exemption (`BaseFilter::All`).
2. **Scout** (*Grimdark Future Advanced Rulebook v3.6.0*, p. 14 L819–825; *Age of Fantasy Advanced Rulebook v3.6.0*,
   p. 14 L854–859): `"May be set aside before deployment. After all other units are deployed, may be deployed anywhere
   fully within 9\" of their deployment zone, over 9\" away from non-Scout enemy units."` (`BaseFilter::NonScout`).
3. **Vanguard** (v3.6.1 army books — e.g. *Battle Brothers*, *Eternal Wardens*, *Rebel Guerrillas*, *Saurians*,
   *Daemons of Change*): `"After this model is deployed, it may be placed anywhere fully within 9\" of its position,
   over 9\" away from non-Vanguard enemy units."` (`BaseFilter::NonVanguard`).

The live AI deployment door (`NmlCore.deploy_place` -> `deployment::deploy_turn_for_enemies` /
`deploy_turn_enemy_bases`) currently applies only the Scout-vs-Scout exemption (`!(spec.scout && e.scout)`), inherited
from the pre-door table path. As a result, live AI Vanguard placements treat enemy Vanguard units as 9" blockers, and
live AI Scout placements under active mission distance gates drop enemy Scout bases instead of measuring against all
enemy units.

## What Changes

From rules epoch 144 (`EPOCH_144_DEPLOY_PLACE_ENEMY_FILTER`), align `deploy_turn_enemy_bases` (and the `PlaceQuery`
marshalling in `NmlCore.deploy_place` plus the table's `SoloController.bases_of_slot` / `deploy_spot` adapter) with
`place_turn` and the v3.6 rulebooks:

- When mission distance `gates` are active, every placed enemy base counts (`All`).
- Otherwise, under v3.6 (`EPOCH_73_V36`), a Scout unit ignores enemy Scout bases (`NonScout`), a non-Scout Vanguard
  unit ignores enemy Vanguard bases (`NonVanguard`), and ordinary ungated units require no enemy-gap base list.
- Each placed enemy base passed to `NmlCore.deploy_place` carries its core-derived `scout` and `vanguard` facts
  (`enemy_scouts`, `enemy_vanguards`, failing closed on mismatched lengths).
- Below rules epoch 144, `deploy_turn_enemy_bases` retains the legacy `!(spec.scout && e.scout)` filter so earlier
  recordings replay byte-identically per ADR 0002.

## Capabilities

### Modified Capabilities

- `rules/table-rules` covers the live AI deployment door's v3.6 enemy-base exemptions (mission gates, Scout, and
  Vanguard) from rules epoch 144.

## Impact

The rules core (`deployment::DeployEnemyBase`, `deploy_turn_enemy_bases`, `deploy_turn_for_enemies`), its GDExtension
door (`NmlCore.deploy_place`), and the thin table adapter (`SoloController.bases_of_slot` / `deploy_spot`) carry the
enemy Vanguard flag and apply the epoch-144 filter. Live AI Vanguard placements against enemy Vanguard units and gated
Scout placements may choose legal spots that were previously blocked or avoid illegal gated spots. Core and recorder
bump together to rules epoch 144 after epochs 142 and 143 merge.
