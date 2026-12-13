# rules/round-end-and-morale Specification

## Purpose

How a round ends and how morale is tested: objective seizes, mission markers, round and end-of-game victory points,
the winner verdict and standalone morale tests all resolve through the rules core on every seat type, with no table
resolver left in GDScript.

## Requirements

### Requirement: Round end resolves through the rules core on every seat type
Objective seize, arrival-lock reasons, mission-marker steps (secret reveals, relic carry pickup, destructible markers),
and round/end VP SHALL resolve through `NmlCore.round_end` across solo, both-AI/arena, hotseat Automatic, online
Automatic, and empty-table mission reloads, with no GDScript table seize or mission-VP fallback path.

#### Scenario: Plain round end on solo, both-AI, hotseat and online seats
- **WHEN** a round ends on a solo, both-AI, hotseat Automatic, or online Automatic table
- **THEN** `NmlCore.round_end` decides the new objective owners, battle-log lines, and VP ledger and updates the board

#### Scenario: Secret marker reveal and relic pickup with human or AI attacker
- **WHEN** an attacking unit (human or AI) seizes unrevealed secret markers at round end
- **THEN** the referee captures the board unmasked (`viewer = 0`) and `NmlCore.round_end` reveals plain, trap, and relic markers and assigns the relic carrier

#### Scenario: Destructible markers and demolition VP
- **WHEN** a side holds an enemy-owned destructible marker at round end
- **THEN** `NmlCore.round_end` marks it destroyed with sequence order, logs the destruction and VP lines, and updates the mission ledger

#### Scenario: Empty-table round end on cold-started mission reload
- **WHEN** a mission save with no units on the table books round ends
- **THEN** `NmlCore.set_game_header` accepts empty `"profiles": {}` and `NmlCore.round_end` resolves without a table fallback

### Requirement: Round begin chooses the opener through the rules core when no reserves wait
When a controller is present and no unit waits in reserve, `NmlCore.round_begin` SHALL choose the next round's opener.
When a unit waits in reserve or no controller is present, opener selection stays on `SoloController.ai_opens_next_round`
or `TwoHumanTurn.next_round_opener` until reserve arrivals move into the rules core.

#### Scenario: Next-round opener with no waiting reserves
- **WHEN** a round advances on a solo, both-AI, hotseat Automatic, or online Automatic table with no units in reserve
- **THEN** `NmlCore.round_begin` returns the next round's opener and logs `"Round N begins"`

#### Scenario: Next-round opener while a unit waits in reserve
- **WHEN** a round advances while at least one unit waits in reserve
- **THEN** `_solo_core_round_begin` skips `NmlCore.round_begin` and the table's round-start opener logic decides after arrivals

### Requirement: End-of-game winner verdicts resolve through the rules core
`SoloController.end_verdict` and `SoloController.winner_side` SHALL determine `"p1"`, `"p2"`, or `"draw"` through
`NmlCore.mission_winner` across `escort`, `extract`, `sabotage`, `round_vp`, objective majority, and surviving models,
with no GDScript `BattleSim.mission_winner` or `role_winner` fallback.

#### Scenario: Role and non-role mission verdicts
- **WHEN** a match finishes in `extract`, `escort`, `sabotage`, `round_vp`, or standard objective scoring
- **THEN** `SoloController.end_verdict` and `SoloController.winner_side` return the verdict from `NmlCore.mission_winner`

### Requirement: Standalone morale tests resolve through the rules core on every seat type
`_solo_morale_test` SHALL resolve every standalone morale test (melee losers, shooting morale, spell-caused morale,
Fearless recovery, No Retreat self-wounds, Banner and Great Banner cause rules, Hero Quality choice and Tough(9)+ aura,
already-Shaken auto-fail) through `NmlCore.step_morale` across all seat types, with no GDScript morale resolver
remaining.

#### Scenario: Standalone morale test across seat types and rule modifiers
- **WHEN** a unit takes a standalone morale test on a solo, hotseat, online, or controller-less table
- **THEN** `_solo_morale_test` supplies owner-rolled dice to `NmlCore.step_morale`, passes `own_charge = true` with empty `cause` on own-charge melee losses, and applies the core's outcome without consulting GDScript morale helpers

#### Scenario: Table seize, VP, winner, and morale resolvers remain deleted
- **WHEN** the deletion-blocker suite runs
- **THEN** `_solo_auto_seize`, `_solo_secret_reveals`, `_solo_book_mission_vp`, `_solo_alive_radii`, `_solo_morale_bonus`, `_solo_morale_quality`, `_solo_test_unit_shaken`, `SoloController.seize_objectives`, `carry_step`, `secret_reveal_step`, `objective_gap_in`, `BattleSim.mission_winner`, `escort_winner`, `extract_winner`, `role_winner`, and `AiCombatMath.morale_result` / `morale_result_shaken` / `no_retreat_wounds` are absent
