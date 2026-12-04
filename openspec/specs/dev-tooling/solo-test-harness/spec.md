# dev-tooling/solo-test-harness Specification

## Purpose

Tests set up and drive a solo game through one public test facade, `SoloHarness` (`test/support/solo_harness.gd`),
instead of writing `main.gd`'s private members, so moving code out of `main.gd` touches one file instead of hundreds
of suites. A CI gate keeps test accesses to `main.gd` private members from rising. Converted from the former spec
`docs/specs/solo-test-harness.md` (stage A).

## Requirements

### Requirement: Start a solo game through the facade
`SoloHarness.start(main, ai_slots = [2], human_slot = 1)` SHALL start a solo game on a loaded main scene and return
the solo controller with the requested AI slots and human slot, ready for an AI unit to activate.

#### Scenario: Default slots
- **WHEN** a test calls `SoloHarness.start(main)` on a loaded main scene
- **THEN** the returned controller has AI slot 2 and human slot 1 and an AI unit can activate

### Requirement: Pacing and dice modes
The facade SHALL switch the solo modes a test needs: `instant` (dice land without waiting frames, no pacing holds;
implies fast), `fast` (shorter pacing holds, no move animation) and `auto_saves` (saves roll straight to the tray
without the save dialog), each with an `on` flag to switch back.

#### Scenario: Instant volley
- **WHEN** a test calls `SoloHarness.instant(main)` and an AI unit fires a volley
- **THEN** the volley's dice land without the test waiting frames

#### Scenario: Auto saves
- **WHEN** a test calls `SoloHarness.auto_saves(main)` and a save is due
- **THEN** the save resolves without a dialog

### Requirement: The facade is the one place
Only files under `test/support/` SHALL touch `main.gd`'s solo internals for the facade's jobs; a suite that needs more
setup than the facade offers keeps that one line after `start`, or the facade gains a function in the same pull
request. The facade changes no production code.

#### Scenario: A new suite
- **WHEN** a new solo suite needs a started solo game with instant dice
- **THEN** it calls `SoloHarness.start` and `SoloHarness.instant` and writes no `main.gd` private member

### Requirement: The private-access gate
CI SHALL count test accesses to `main.gd` private members per member (excluding `test/support/`) against the
baseline `tools/test_private_access_baseline.txt`, fail when a member's count rises or a new member appears, and print
the members whose count fell. A total below half the baseline SHALL fail as a measurement problem; `--record`
rewrites the baseline on purpose.

#### Scenario: A new private write
- **WHEN** a pull request adds `_main._solo_batch = true` to a test file
- **THEN** the private-access gate fails and names `_solo_batch`

#### Scenario: A migration
- **WHEN** a pull request moves suites onto the facade and records the baseline
- **THEN** the gate passes and the baseline counts are lower
