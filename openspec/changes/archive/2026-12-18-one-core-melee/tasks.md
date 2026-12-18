# Tasks

Each task is one pull request to `main`. Proof per task: a test red on `main` first, and the parity classes of
`docs/one_core/PARITY_RULING.md` (D-PAR1) stay green. Rust tasks build and test all three crates with clippy.

## 1. Every AI charge in the core (M1)

- [x] 1.1 `Input::Paid` carries the table's pre-melee wounds (`pre_melee: [own unit, charge target]`), added to the
  core's own pre-melee tally; both bindings parse it.
- [x] 1.2 The melee lines the sweep found missing: the defender's to-hit penalty by name, Precise, Unpredictable
  Fighter, Ravage, Armor, Unstoppable, Strafing, the Warding gate under its carried name, spent Limited.
- [x] 1.3 The AI charge door is the only AI melee: recapture after the table's paid part, `paid` with `pre_melee`, no
  switch, no slice, no size cap; a refusal is held (one line); the charging AI declines Teleport.
- [x] 1.4 Delete `_run_ai_melee`, the switch, the melee shadow, the melee door slice and its files.

## 2. Every human charge in the core (M2)

- [x] 2.1 A CHARGE with a placement on the step path (legal, base contact, else refused with a reason).
- [x] 2.2 The human charge door (solo, hotseat, online; the Auto verb the AI way); delete `_run_human_melee`.
- [x] 2.3 A player's charge the core did not take (switch off, no core board) is held: one by-hand line, counted, the
  activation stays open; no table melee.

## 3. Delete the table melee (M3)

- [x] 3.1 (done: #4323, #4711, #5138) Delete the helpers both runners shared; the census group `melee_charge` reads only the defender step.

## 4. The charged defender's Hit & Run step (M4)

- [x] 4.1 The core takes the charged defender's Hit & Run step and Retreating Strike behind rules epoch 117; delete
  `_solo_retreating_strike`.

## 5. Census bookings, 12.12. (doors without behaviour change)

- [x] 5.1 refactor(core): the melee vertical reach comes from the rules core (`NmlCore.melee_vertical_reach`) (#4551).
- [x] 5.2 refactor(core): the melee target verdict (`main._solo_validate_target`'s melee leg) is the core's
  `combat::melee_engage_verdict` over `sim::MELEE_ENGAGE_IN`; the table keeps the measuring and the refusal texts (#4558).

## 6. Census bookings, 13.12.

- [x] 6.1 chore(census): classify the live wound total for melee as a wounds adapter because the rules core computes the pre-melee loss from the activation snapshot.
