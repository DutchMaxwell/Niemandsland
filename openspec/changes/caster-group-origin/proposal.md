# Proposal

## Why

In Grimdark Future, Age of Fantasy and Age of Fantasy: Regiments a unit with Caster Group does not cast with the unit: its army book
says to pick one model with the rule, and that model is the Caster with a rating equal to the number of
living models of the unit that carry the rule themselves. Today the table and the rules core treat the
whole unit as the caster. Two faults follow. Range is measured from the closest model while line of sight
is checked from another, so a target no single model could reach and see can be cast at. And neither
player can tell which model is the caster, so an opponent cannot target the bearer and the owner cannot
choose one.

## What Changes

- A Caster Group unit of `gf`, `aof` or `aofr` names one living model of the unit that carries Caster Group itself
  as its bearer at deployment. A joined Hero or any other model without the rule can never be the bearer,
  also not as the last model alive. Both seats see the bearer on the unit card before any cast.
- The rating X counts all living carriers of the rule in the unit. Like every caster under the core
  rules, the group can hold at most six spell tokens. Unspent tokens expire at the end of the round.
  A Hero with its own Caster(X) keeps its own spells and tokens apart from the group's pool.
- Before starting the unit's activation, the owner may use the preview to choose another living carrier
  until this group's first committed attempt. Cancelling before the first roll leaves the bearer unlocked.
- Rolling this group's first cast die locks the bearer for the game, even if the spell fails.
  If the bearer dies, the replacement inherits the lock. Reviving the former bearer does not undo
  the handover.
- A direct cast measures range and line of sight from the bearer's own base. Spell Conduit is an army
  book rule: a cast through a conduit requires the bearer within 12 inches of a model with Spell Conduit
  in another friendly unit that is not Shaken; range and line of sight to the target are then both taken
  from that model, the roll gets +1, and the bearer still pays.
- On the bearer's death the default is chosen again immediately, even before this group's first attempt, and the
  remaining token pool moves once to the new bearer. When no carrier of the rule lives, the pool is gone.
- One token pool per unit, independent of the skirmish books' Caster(1) reading, which stays unchanged.
- The default bearer at deployment and on each replacement is the living carrier of the rule that offers
  the most legal spell-and-target pairs, then roster order.
- A save from an older epoch without the fields recovers the default bearer only in a game whose rules
  epoch knows the choice (246 and up); a choice cleared on purpose stays cleared; games below 246 read as
  they did.

Out of scope: Caster(X) units without Caster Group; the skirmish books' Caster Group reading; spells cast
through Spell Accumulator tokens; any change to how a spell effect is resolved.

## Capabilities

### New Capabilities

- `rules/caster-group`: which model of a Caster Group unit is its caster, how that choice is shown,
  changed, locked and replaced, and how range, sight, Spell Conduit and tokens follow the bearer.

### Modified Capabilities

## Impact

The rules core gains a per-unit bearer and commitment state, a small `caster_group` module, and readers in
the cast query, payment, planning and battle-log paths, all behind pending rules epoch 246. The table gains
a designation picker and a unit-card mark, plus save and network fields for the bearer, pool and lock.
Recorded games below the epoch replay byte-identically.
