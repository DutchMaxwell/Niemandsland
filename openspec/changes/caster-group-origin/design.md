# Design

## Context

Today `GameUnit.is_caster()` treats a Caster Group unit as a caster unit and `NmlCore.caster_tokens`
answers the unit's income from its living model count. The core keeps the tokens in `State::casts`, checks
`UnitStatic::is_caster` on the unit, and measures spell range from the closest model of the unit while line
of sight comes from `sight` over the unit's models. `Caster Group` is not `Caster`: the army book gives the
rule to a single picked model of the unit.

## Terms

- **caster bearer** (new glossary term): the one living model of a Caster Group unit that is its Caster
  (the printed books print Caster Group on all models of such a unit; a joined Hero is his own unit).
- **default bearer**: the bearer the rules choose when none is designated: the living model with the most
  legal spell-and-target pairs, ties by roster order.
- **designation**: the owner's change of the bearer before this group's first committed attempt.
- **cast commitment**: this group's first cast attempt, taken when its cast die is rolled; it locks the
  bearer even when the attempt fails. Another caster's roll never locks this group.
- **token pool**: the unit's spell tokens, one pool per unit, moved with the bearer.
- Existing glossary terms used as defined: rules core, table, door, activation, battle log, rules epoch,
  owner request, living spec, capability.

## Decisions

### Rulings

- R1: In `gf`, `aof` and `aofr` only, one living model of a Caster Group unit is its caster. In the printed
  books every unit with Caster Group has the rule on all its models, so every living model of the unit is a
  carrier; a joined Hero is his own unit and never a slot. The skirmish books' Caster Group reading
  (Caster(1) with an accumulating pool) stays unchanged.
- R2: The core ranks a default bearer on the board as it is whenever it resolves the rules without a
  stored choice; no default is stored, sent or logged. The card names a caster only when the table has
  one (a stored choice, an open activation's caster as "(suggested)", a computer's cast as "(locked)");
  at deployment with nothing chosen it names nobody, and a Manual table without a pick or a guest who
  only watches sees no suggestion.
- R3: Before starting the unit's activation, the owner may change the bearer through the preview
  until this group's first committed attempt. Cancelling before the first roll leaves the bearer unlocked.
- R4: This group's first committed cast attempt locks the bearer when its cast die is rolled, even if the
  cast fails. Another caster's roll does not lock this group.
- R5: When the bearer dies, including before this group's first attempt, the next default is chosen immediately and
  shown; one replacement is chosen, also after the lock. The remaining token pool moves once to the final
  bearer. A sole survivor is automatic. The owner is asked before further actions and the default stands
  on no answer. A revived former bearer does not reclaim the role.
- R6: One token pool per unit; all tokens transfer to the replacement bearer. When no carrier of the rule
  lives the pool is gone.
- R7: Spell Conduit is an army book rule, not a core rule. A cast through a conduit requires the bearer
  within 12 inches of a model with Spell Conduit in another friendly unit that is not Shaken; range and
  sight to the target are then both taken from that model, the roll gets +1, and the bearer still pays.
- R8: A direct cast measures range and line of sight from the bearer's own base; never one end from one
  model and the other from another. The scenario of a near blind model and a far seeing model is about a
  direct cast with no usable conduit.
- R9: The default bearer is ranked among the unit's living models by the number of legal spell-and-target
  pairs the model offers, then roster order. A joined Hero is his own unit and never takes over.

### Rulebook readings

- The caster's rating X counts all living models in the unit that carry Caster Group, including the
  bearer. At the start of each round the group gets X tokens up to the core limit of six. Like every
  caster, the group can never hold more than six tokens. Changing the bearer does not refill the pool.
  Unspent tokens expire at the end of the round.
- The caster's own base measures range to a target and line of sight to it; a joined Hero or the host is
  never substituted for the bearer. A Hero with its own Caster(X) keeps its own spells and tokens, apart
  from the group's pool.
- A cast is measured from where the bearer stands when the cast is committed, including after a move.
- When no carrier of the rule lives, the pool is gone.
- For a missing bearer field the default is set only in a game whose rules epoch knows the choice (246 and
  up); a choice cleared on purpose stays cleared; games below 246 read as they did.

## Module structure

- `core/nml-core/src/caster_group.rs` (new, deep module, narrow interface): pure readers over the state
  and roster: `eligible(system, rules_epoch)`, `default_bearer(statics, state, unit) -> Option<usize>`,
  `bearer(statics, state, unit) -> Option<usize>`, `commit(state, unit)`, `on_death(state, unit)`,
  `compact(state, unit, dead_slot)`, `origin(statics, state, unit) -> Option<usize>` and
  `conduit_origin(...)`. It owns no geometry and calls the existing sight and range helpers through narrow
  inputs, so the cast query and the planner read the same answer. Spell Conduit is an army book rule, not
  a core rule.
- State: per-unit bearer (durable member identity plus live slot) and commitment flag, `#[serde(default)]`,
  omitted when absent so older records parse and replay unchanged. A missing field gets the default bearer
  only in a game at epoch 246 or higher; an explicit clear stays cleared; below 246 the fields read as
  absent. The table's save and wire carry the same fields as one value `caster_pick: [model_index, locked]`
  through `game_unit.gd`, `battle_sim.gd`, `core_activation.gd`, `network_manager.gd` and `save_manager.gd`.
  Only the owner's choice and the first cast die's lock are stored; with nothing stored the core ranks the
  living models on the board as it is each time it is asked (start of the activation, target picker,
  computer's plan), and no default is ever written, sent or logged. The card names a caster only when the
  table has one: a stored choice, an open activation's caster ("(suggested)"), or a computer's cast
  ("(locked)"); at deployment with nothing chosen it names nobody, and a Manual table without a pick or a
  guest who only watches sees no suggestion.
- Readers: the cast query, payment (`cast_payers`, `lends_price`), planning (`plan_caster_boost`,
  `cast_ev_of`, `pick_cast`) and the battle log read `caster_group::origin`. Each call is gated by
  `rule_on(rules_epoch, PENDING_EPOCH_CASTER_GROUP)` and the unit being an eligible Caster Group unit.
- Table: `scripts/caster_group_pick.gd` (new) asks the owner for a replacement and previews a designation;
  `unit_card.gd` shows the bearer mark to both seats; `main.gd`, `solo_controller.gd` and
  `core_activation.gd` wire the preview, cancel and log lines.

### Epoch

`core/nml-core/src/pending/caster_group.rs` defines `PENDING_EPOCH_CASTER_GROUP: u32 = 246`. Live play stays
on 199 until the release switches; every recorded epoch below 246 keeps the unit-level reading byte-exact.
A missing bearer field is filled with the default only at epoch 246 and up; a cleared choice stays cleared.

## Risks

1. Range and sight split across two models is the visible fault; a partial fix that changes only one reader
   leaves a silent gap. Mitigation: one `origin` call shared by every reader and a red case with a near
   blind model and a far seeing model on a direct cast with no usable conduit. Merge risk: two-way per
   task; blast radius medium (GF, AoF and AoF: Regiments Caster Group units only).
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
