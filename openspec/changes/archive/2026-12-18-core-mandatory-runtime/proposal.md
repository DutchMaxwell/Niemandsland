# Proposal

## Why

Every game rule is moving into the Rust rules core (the `NmlCore` GDExtension). Until now a start without the core
still opened the game: the start menu warned on an exported build, NACHTMAHR and Automatic were switched off (Manual
play only, decision M-3), an `NML_CORE=0` environment switch turned a loaded core off, and CI proved on every export
that the game ran byte-identically without the core (the "Dormant check", a requirement from September 2026). With one
rules core there is no second rules path to fall back to, so a game without the core cannot be played honestly. The
maintainer decided (December 2026) that the core is mandatory at runtime.

## What Changes

- A start without the core shows one error screen in the start menu ("Rules core missing"): the game cannot start,
  reinstall from the releases page; for a source checkout, build the core and run `core/install_gdextension.sh`. Its
  one button quits. The menu builds none of its routes, so no table, save, lesson or online room opens, and a save
  named on the command line is not loaded.
- The boot log line for a missing core says the game cannot start.
- No environment switch turns a loaded core off: `NML_CORE` is no longer read (`BattleSim.core_enabled()` is the class
  table's fact). Tests keep their seams (`BattleSim._core_env`, `CoreActivation.offer_override`).
- CI's Dormant check (the Linux export job stamping objective layouts with and without the core and diffing them) is
  retired, with its stamps in `tools/core_dormant_check.gd`. The checks that FAIL when the core is missing stay: the
  core-load gate in the test lane and the multiplayer job (`tools/core_dormant_check.gd`), the exported build's smoke
  (`core: NmlCore loaded`) and `test/core_extension_loaded_test.gd`.

Out of scope: deleting the GDScript rules paths that still answer an absent core. They are dead once this lands and
are deleted with their rule family (melee, cast, beats, reanimation, deployment, round end, movement) by that family's
own change; the M-3 Manual-only doors and the `NML_CORE_MOVE` switch (task 4.5 of `one-core-move`) likewise go in
their own pull requests (tasks below).

## Capabilities

### New Capabilities
- `menu/core-required-start`: the game starts only with its rules core loaded and says so clearly when it is missing.

### Modified Capabilities

## Impact

`scripts/startup_menu.gd` (the refusal before any route is built), `scripts/core_load_notice.gd` (the texts and the
boot line), `scripts/solo/battle_sim.gd` (`core_enabled` without the switch), `.github/workflows/build.yml` (the
Dormant check step), `tools/core_dormant_check.gd`, `core/install_gdextension.sh` (its message), the tests of these, and
`README.md`, `docs/ARCHITECTURE.md`, `docs/one_core/SWITCHES.md`. One-way for players: a broken install no longer plays
Manual; the fix is the same reinstall the old warning asked for.
