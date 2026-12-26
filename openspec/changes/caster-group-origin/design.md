# Design

## Context

Today `GameUnit.is_caster()` treats a Caster Group unit as a caster unit and `NmlCore.caster_tokens`
answers the unit's income from its living model count. The core keeps the tokens in `State::casts`, checks
`UnitStatic::is_caster` on the unit, and measures spell range from the closest model of the unit while line
of sight comes from `sight` over the unit's models. `Caster Group` is not `Caster`: the army book gives the
rule to a single picked model of the unit.

## Terms

- **caster bearer** (new glossary term): the one living model of a Caster Group unit that carries the
  Caster rule.
- **default bearer**: the bearer the rules choose when none is designated: the living model with the most
  legal spell-and-target pairs, ties by roster order.
- **designation**: the owner's change of the bearer before the first committed cast.
- **cast commitment**: the first cast attempt of the game, taken when its cast die is rolled; it locks the
  bearer even when the attempt fails.
- **token pool**: the unit's spell tokens, one pool per unit, moved with the bearer.
- Existing glossary terms used as defined: rules core, table, door, activation, battle log, rules epoch,
  owner request, living spec, capability.

## Decisions

### Lead rulings (26 December)

- R1: In `gf` and `aof` only, one living model of a Caster Group unit is its caster. The skirmish books'
  Caster Group reading (Caster(1) with an accumulating pool) stays unchanged.
- R2: At deployment the default bearer is visible to both seats on the unit card, before any cast.
- R3: The owner may change the bearer through a preview until the first cast is committed. Cancelling leaves
  the visible designation unlocked.
- R4: The first committed cast attempt locks the bearer, even if the cast fails.
- R5: When the bearer dies, including before the first cast, the next default is chosen immediately and
  shown; the remaining token pool moves once to the final bearer. A sole survivor is automatic. The owner
  is asked before further actions and the default stands on no answer.
- R6: One token pool per unit; all tokens transfer to the replacement bearer. When the last bearer dies the
  pool retires.
- R7: A Conduit still originates its own cast from its own model, not from the bearer.
- R8: Range and line of sight of a cast both come from the bearer's own base; never one end from one model
  and the other from another.
- R9: The default bearer is ranked by the number of legal spell-and-target pairs the model offers, then
  roster order. No Hero substitution.

### Rulebook readings

- The caster's rating X is the number of models of the unit that carry the rule, counted among the living
  models (Caster Group; the bearer is one of them).
- The caster's own base measures range to a target and line of sight to it; a joined Hero or the host is
  never substituted for the bearer.
- Unspent tokens leave the pool at the end of the round; the pool resets at round start to the living
  models carrying the rule, and no longer resets on a change of bearer.
- A cast is measured from where the bearer stands when the cast is committed, including after a move.

## Module structure

- `core/nml-core/src/caster_group.rs` (new, deep module, narrow interface): pure readers over the state
  and roster: `eligible(system, rules_epoch)`, `default_bearer(statics, state, unit) -> Option<usize>`,
  `bearer(statics, state, unit) -> Option<usize>`, `commit(state, unit)`, `on_death(state, unit)`,
  `compact(state, unit, dead_slot)`, `origin(statics, state, unit) -> Option<usize>` and
  `conduit_origin(...)`. It owns no geometry and calls the existing sight and range helpers through narrow
  inputs, so the cast query and the planner read the same answer.
- State: per-unit bearer (durable member identity plus live slot) and commitment flag, `#[serde(default)]`,
  omitted when absent so older records parse and replay unchanged. The table's save and wire carry the same
  fields through `game_unit.gd`, `battle_sim.gd`, `core_activation.gd`, `network_manager.gd` and
  `save_manager.gd`.
- Readers: the cast query, payment (`cast_payers`, `lends_price`), planning (`plan_caster_boost`,
  `cast_ev_of`, `pick_cast`) and the battle log read `caster_group::origin`. Each call is gated by
  `rule_on(rules_epoch, PENDING_EPOCH_CASTER_GROUP)` and the unit being an eligible Caster Group unit.
- Table: `scripts/caster_group_pick.gd` (new) asks the owner for a replacement and previews a designation;
  `unit_card.gd` shows the bearer mark to both seats; `main.gd`, `solo_controller.gd` and
  `core_activation.gd` wire the preview, cancel and log lines.

### Epoch

`core/nml-core/src/pending/caster_group.rs` defines `PENDING_EPOCH_CASTER_GROUP: u32 = 246`. Live play stays
on 199 until the release switches; every recorded epoch below 246 keeps the unit-level reading byte-exact.

## Risks

1. Range and sight split across two models is the visible fault; a partial fix that changes only one reader
   leaves a silent gap. Mitigation: one `origin` call shared by every reader and a red case with a near
   blind model and a far seeing model. Merge risk: two-way per task; blast radius medium (GF/AoF Caster
   Group units only).
2. State shape for bearer and commitment is a one-way door in spirit; `#[serde(default)]` and omission keep
   older records parsing. Blast radius large if a field leaks into a serialized older game; guarded by
   byte-identity goldens.
3. Concurrent Regiments work touches `sim.rs`, `activation.rs`, `unit.rs` and `dice.rs`; all new logic lives
   in `caster_group.rs` and only the call goes into those files.
4. Online replacement asks the owner; a lost answer or reconnect must keep the same pick. Reuses the owner
   request path and journals the pick.

Strongest counter-argument: the unit-level model is simpler and already plays every Caster Group unit. The
book names a model, and the known issue shows a legal-looking cast no single model could make; the smaller
alternative (only tighten range and sight to the closest model) would still leave the opponent unable to
identify the bearer and the owner unable to choose one.
