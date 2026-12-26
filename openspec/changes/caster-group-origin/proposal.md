# Proposal

## Why

In Grimdark Future and Age of Fantasy a unit with Caster Group does not cast with the unit: its army book
says to pick one model with the rule, and that model is the Caster with a rating equal to the unit's
living models carrying the rule. Today the table and the rules core treat the whole unit as the caster.
Two faults follow. Range is measured from the closest model while line of sight is checked from another,
so a target no single model could reach and see can be cast at. And neither player can tell which model
is the caster, so an opponent cannot target the bearer and the owner cannot choose one.

## What Changes

- A Caster Group unit of `gf` or `aof` names one living bearer model at deployment. Both seats see the
  bearer on the unit card before any cast.
- The owner may designate another living model of the unit until the first cast is committed. Cancelling a
  designation or a failed cast leaves the current bearer unlocked.
- The first committed cast attempt locks the bearer, even when the cast then fails. The lock lasts for the
  game; a replacement after the bearer's death inherits it.
- Range, line of sight, the Conduit origin and every native planning query use the bearer's own base. A
  Conduit still originates its own cast from its own model.
- On the bearer's death the default is chosen again immediately, even before the first cast, and the
  remaining token pool moves once to the new bearer. The last bearer's death retires the pool.
- One token pool per unit, independent of the skirmish books' Caster(1) reading, which stays unchanged.
- The default bearer at deployment and on each replacement is the living model of the unit that offers
  the most legal spell-and-target pairs, then roster order.

Out of scope: Caster(X) units without Caster Group; the skirmish books' Caster Group reading; spells cast
through Spell Accumulator tokens; any change to how a spell effect is resolved.

## Capabilities

### New Capabilities

- `rules/caster-group`: which model of a Caster Group unit is its caster, how that choice is shown,
  changed, locked and replaced, and how range, sight, Conduit and tokens follow the bearer.

### Modified Capabilities

## Impact

The rules core gains a per-unit bearer and commitment state, a small `caster_group` module, and readers in
the cast query, payment, planning and battle-log paths, all behind pending rules epoch 246. The table gains
a designation picker and a unit-card mark, plus save and network fields for the bearer, pool and lock.
Recorded games below the epoch replay byte-identically.
