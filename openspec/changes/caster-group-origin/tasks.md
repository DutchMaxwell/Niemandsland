# Tasks

Each task is one pull request to main (about 120 production lines), names this change and its task number
and does not tick this list; the last task ticks all and archives the change. Every rules task is gated by
`PENDING_EPOCH_CASTER_GROUP` (246) and by the unit being a `gf`/`aof` Caster Group unit, has a red case on
main first, and writes one battle-log line per applied rule. Epoch: the pending 246 until the release.

## Core

- [ ] P4 `core/nml-core/src/caster_group.rs` and state/io/sim: one live bearer among the living carriers of
  Caster Group, one token pool and this group's first cast commitment in `gf` and `aof`; compact slots
  after earlier losses; lock on this group's first committed attempt even when the cast fails; retain
  across rounds; transfer the balance to a living carrier replacement on death or retire when no carrier
  lives; keep skirmish Caster(1) unchanged; fill a missing field with the default only at epoch 246 and up,
  keep an explicit clear cleared, and read older epochs as they did. Proof: kill an earlier model, kill the
  bearer before and after commitment, revive after a replacement, no carrier alive, Hero with its own
  Caster(X); one pool and one assignment. Suites: Rust, shared36_cast, door caster_tokens_door, e2e
  caster_and_accumulator_pools.
- [ ] P5 Core cast query, payment and native planning use the bearer's own shape and sight row on a direct
  cast; Spell Conduit (army book rule) requires the bearer within 12 inches of a model with Spell Conduit
  in another friendly unit that is not Shaken, takes range and sight to the target from that model, gives
  +1 to the roll and leaves the bearer paying; rank the deployment default and each replacement among
  living carriers by most legal spell-and-target pairs, then roster order. Proof: near model blind, far
  model sees, neither may cast on a direct cast with no usable conduit; friend, self, enemy, no targets
  and a separate conduit. Suites: Rust, e2e conduit_sight, shaken_conduit.
- [ ] P6 Table state: `game_unit`, `battle_sim`, `core_activation`, `save_manager` and `network_manager`
  translate durable member and model index to live slot and back; save and replicate default, assignment,
  pool, commitment and explicit clear silently; recover missing fields from the same authoritative default
  only on eligible new games (246 and up), keep an explicit clear cleared, and preserve older recorded
  epochs. Proof: save before and after lock, rejoin from an old save with the field absent, earlier slot
  removed; no Hero substitution. Suites: Disk, Peer, door caster_dangerous_order.

## Table

- [ ] P7 `scripts/caster_group_pick.gd` and `main`, `solo_controller`, `core_activation`, `unit_card`: apply
  the deployment default and show the bearer to both seats on the unit card; the owner may redesignate
  among living carriers until this group's first committed cast; move the same pool with the designation
  and revalidate targets; cancel before this group's first die leaves the visible designation unlocked;
  log bearer and lock. Proof: opponent sees the aimable model before any cast; change, cancel, change,
  fail a cast, then reject a swap next round; still. Suites: Cast, P5, Peer, Log.
- [ ] P7a Replacement on death: on death, including before this group's first attempt, immediately show the new default
  among living carriers, ask the owner before further actions and keep that pick on no answer; move all
  remaining tokens once to the final bearer; sole survivor automatic; preserve the commitment flag; no
  carrier alive leaves the pool gone. Proof: lose the default before targeting, lose a locked bearer
  mid-round, choose another, time out or reconnect; both cards, aim and pool agree; still. Suites: Cast,
  Cut, P4-P7, Log.
