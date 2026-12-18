# Tasks

Each task is one pull request to `main`. Proof per task: a test red on `main` first, the touched suites green, and the
parity witnesses of `docs/one_core/PARITY_RULING.md` (D-PAR1) unchanged.

## 1. start

- [x] 1.1 feat(core): the rules core is mandatory at runtime. The start menu refuses without the core (one error
  screen, Quit only, no route built, not even a save named on the command line); the boot line says the game cannot
  start; `NML_CORE` is no longer read; CI's Dormant check and the dormant stamps of `tools/core_dormant_check.gd` are
  retired (the core-load gates stay); README, `docs/ARCHITECTURE.md` and `docs/one_core/SWITCHES.md` say the core is
  mandatory. No dependency. Proof: `test/core_required_test.gd`, red on `main` (the menu built its routes with the
  core seam at absent, no error card, `NML_CORE=0` switched a loaded core off); a headless `main.tscn` launch with the
  core has no script error.

## 2. dead absent-core branches

- [x] 2.1 refactor(solo): the M-3 Manual-only doors (`CoreActivation.engine_offered` refusals in `scripts/main.gd` and
  `scripts/rules_automation.gd`, `CoreLoadNotice.ENGINE_OFF_LINE`) and their suites (`test/core_mandatory_test.gd`,
  `test/e2e/e2e_core_mandatory_test.gd`, the no-core case of `test/e2e/e2e_setup_opponent_handover_test.gd`) are
  deleted; the start refusal keeps its own predicate. Depends on 1.1; parallel to the family changes. Proof: no
  reference to `ENGINE_OFF_LINE`; the e2e seat and Automatic suites green.
- [x] 2.2 (done: #4291, #4300, #4391, #4405, #4423, #4716, #4754) The absent-core branches of each rule family (listed in the pull request of 1.1) are deleted with that
  family by its own change (`one-core-move` task 4.5 also retires `NML_CORE_MOVE`). Depends on 1.1. Proof: per family.

## 3. the old table flow switch (maintainer 10.12.2026: it expires with this change)

- [x] 3.1 refactor(solo): `NML_ONE_CORE_ACTIVATION=0` (or `off`) is deprecated and ignored: `CoreActivation.enabled()`
  is always on and says once in the log "the old table flow was removed; the rules core always runs"; the CHANGELOG
  announces the removal. The tests' seam `CoreActivation._env` (0 = the old flow) stays for the suites that still
  witness the old flow; the golden witness harness pins it through the seam instead of the environment. Proof:
  `test_the_retired_kill_switch_keeps_the_core_path` in `test/one_core/core_activation_test.gd`, red on `main` (the
  switch turned `applies()` off at an AI table); the golden witness suites unchanged.
- [x] 3.2 The old-flow branches the switch guarded (now unreachable in the game) are deleted by pure drops, one per
  file, found by a call-graph sweep from `CoreActivation.enabled()` and `applies()`; each drop deletes the `_env = 0`
  test cases that pinned its branch. Depends on 3.1.
  The sweep found one redundant check in `core_activation_ended()`, removed in #4754 because `announce()` checks
  the same condition before sending. The remaining checks cover live cases such as Manual play, where `applies()`
  can be false even with `enabled()` true.
- [x] 3.3 The seam `CoreActivation._env`, the environment read and the `docs/one_core/SWITCHES.md` row are deleted once
  no suite pins the old flow. Depends on 3.2.
