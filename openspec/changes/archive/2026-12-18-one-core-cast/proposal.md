# Proposal

## Why

The rules core resolves a spell cast (the cast die, boost and interference, the conduit, damage, buffs, debuffs and
utility spells) for an AI activation its one call takes, but only behind a switch that is off by default
(`NML_ONE_CORE_CAST`). Every other cast still runs in GDScript: an AI caster that charges, carries a pre-attack beat or a
Surprise Attack chain, or whose cast the core refused, and every player's cast (`_solo_resolve_ai_casts`,
`_solo_resolve_one_cast`, `_solo_resolve_spell_damage`, `_run_human_cast`; census groups `cast` and `human_cast`). One
rules core means the core decides every cast at every seat that automates rules, and the table only throws the dice the
core asks for, asks the owner what the core offers, and shows the result.

## What Changes

- The rules core gets an activation input that resolves the activation's casts alone (`{"t": "casts"}` after `begin`):
  the planned casts on the board as it stands, the start and the Dangerous test already paid, and nothing after the cast
  slot (no beat, no attack, no activated mark, no Second Wind). A door asks it where the table runs the rest of the
  activation. Door-only input: no recorded game carries it, no rules epoch.
- The AI cast door and the interference choice are ON by default. A casting AI activation the one call takes resolves
  its casts there; every other AI cast at every AI seat (solo, both-AI, online co-op) goes through the casts-alone call
  on a fresh board with the planner's spend handed back, so the core pays each token once.
- A cast the core refuses before any die after the probe leaves the rest of the activation to the table, and the volley
  recaptures the board, so the core fires it (today the volley is held).
- An open AI cast against an online co-op table asks every human foe slot that holds tokens once (today the probe
  refuses it and the table prompts).
- The shadow cast replay (`NML_CORE_SHADOW_CAST`, `NML_CORE_SHADOW_PLANT`) is deleted: the core resolves the casts it
  compared.
- Later: spell damage for every target and weapon rule in the core and the AI table cast deleted (K2), the player's cast
  through the core and the table cast resolver deleted (K3), spell records expiring in the core (K4), the core checking
  spell targets and token reach (K5).

## Capabilities

### New Capabilities
- `rules/spell-casting`: every spell cast is resolved by the rules core, at every seat that automates rules.

### Modified Capabilities

## Impact

`scripts/main.gd` (the AI activation body's cast slot, the one call's refusal path, the table cast resolvers),
`scripts/solo/core_activation.gd` (the cast door, the casts-alone call, the interference choice switch),
`scripts/solo/core_shadow.gd`, the rules core's activation input (`activation.rs`, `sim.rs`, `dice.rs`, the two bindings),
the census, the deletion-blocker rows and `docs/one_core/SWITCHES.md`.
