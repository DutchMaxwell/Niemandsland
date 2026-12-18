# Tasks

Proof per task: a test red on `main` first, and the parity classes of `docs/one_core/PARITY_RULING.md` (D-PAR1) stay
green. Rust tasks build and test all three crates (`nml-core`, `nml-core-godot`, `nml-core-py`) with clippy. No task
bumps a rules epoch: every cast reaches the core through `Input::Cast` and `Input::Casts`, which no recorded game
carries. The ids C1, D4, D5 and S1 are the ones the deletion-blocker rows name (`test/one_core/deletion_blockers_test.gd`).

## K1. every AI cast at every AI seat through the core

- [x] C1 feat(solo): the AI cast door (its switch, deleted with D4) and the `interference` choice are ON by default; `0` / `off`
  is the A/B lever until K2. A probe the core refuses leaves the rest of the activation to the table (`table_paid`), so
  the volley recaptures the board and the core fires it.
- [x] K1.1 feat(core): `Input::Casts` (`{"t": "casts"}` at index 1; then only `Cast` before the first die, `Faces`,
  `Choice`): a Hold with the start and the Dangerous test paid that stops after the cast slot. Proof: the casts alone
  equal `[begin, intent Hold, cast..]` in lines, landings and delta for every cast shape, with the activation left open.
- [x] K1.2 feat(solo): `CoreActivation.run_casts`: the AI casts the one call does not take (a Charge, a beat-primitive
  chain, a Surprise chain, a refused probe) through the casts-alone call on a fresh board with the planner's spend handed
  back; the table casts only on a refusal before any die (`cast_door.sub_refusals` in the census).
- [x] K1.3 feat(solo): an open AI cast carries a pool per human foe slot; the probe no longer refuses two foe slots.
- [x] K1.4 refactor(solo): the shadow cast replay and its planted faults are deleted.
- [x] K1.5 test(core): table-path goldens (`golden_cast_more.json`) for the casts of AI activations the one call does not take
  (a pre-attack beat on the caster's unit, a Surprise Attack bearer, a moved caster, a Dangerous test first) and an AoF family,
  replayed through the casts-alone call. The human-cast rows wait for K3.
- [x] K1.6 chore(census): classify the two boost spending thresholds as AI choices. The core supplies the cast
  target and success chance. The planner chooses how many available tokens to spend and explains the choice.

## K2. spell damage for every target and weapon rule; the AI table cast is deleted

- [x] W1 feat(core): spell damage with Pierce, Smash, Demolish (rule data) and Scourge.
- [x] W2 feat(core): spell damage against Armor, Shielded (not against spells), Guarded, Fortified, growth markers.
- [x] W3 feat(core): a damage target whose chain carries a live record, including one an earlier cast of the activation placed.
- [x] H1 feat(solo): an AI cast the core refuses before any die is held with one line (`held_cast` in the census); the
  planned spend stands and the table no longer casts it (D4 deleted the table path; there is no switch back).
- [x] D4 refactor(solo): `_solo_resolve_ai_casts`, the fallbacks in `_solo_ai_casts` and `_solo_ai_core_call`, the cast
  door switch and its absent-core reasons are deleted.

## K3. the player's cast through the core; the table cast resolver is deleted

- [x] C5 feat(solo): the player's cast goes through the casts-alone call on the activation's session (boost from the
  dialog, the AI's counter-interference, a human foe's interference through `_owner_choice`), measured from where the
  caster stands (`[begin, placed, casts, ..]`; the answer's board keeps the caster's start for the later intent); the cast
  die commits the activation; a refusal spends nothing; a shot after a core cast is taken by the core.
- [x] C5a refactor(core): report only changed movement stamps for the activating chain on a placed cast. Remove
  the table filter and retain the full stamp check on stationary casts and at the final intent.
- [x] D5 refactor(solo): `_solo_resolve_one_cast`, `_solo_resolve_spell_damage`, the interference prompts, the player's
  table spends and `refuses_after_cast` are deleted (`cast_this_activation`/`note_cast` stay: the
  melee row reads the session flag, but nothing marks it any more).

## K4. spell records expire in the core

- [x] S1 (done: #4295) feat(core): the core's round-begin delta expires "round" spell records and keeps "once" and "game" ones; the
  rule part of `_solo_expire_spell_tokens` goes.
- [x] S2 refactor(cast): use one core duration for spell planning, the landed record and its marker. Keep the
  precedence of end-of-round wording over next-use wording.

## K5. the core checks spell targets and token reach

- [x] L0 refactor(core): supply the default cast target and boost reach to the table and planner, keeping caster overrides.
- [x] L1 (done: #5047, #5052, #5133, #5167) feat(core): each target's side, count, range and line of sight, and every boost or interference payer within 18".
- [x] L2 (done: #5047, #5052, #5133, #5167) feat(solo): the player's spell picker asks the core for its candidates.
