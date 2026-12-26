# Tasks

Each task is one pull request to main (about 120 production lines), names this change and its task number
and does not tick this list; the last task ticks all and archives the change. Every rules task is gated by
`PENDING_EPOCH_CASTER_GROUP` (246) and by the unit being a `gf`/`aof` Caster Group unit, has a red case on
main first, and writes one battle-log line per applied rule. Epoch: the pending 246 until the release.

## Core

- [ ] P4 `core/nml-core/src/caster_group.rs` and state/io/sim: one live bearer, one token pool and the first
  cast commitment per Caster Group unit in `gf` and `aof`; compact slots after earlier losses; lock on the
  first committed attempt even when the cast fails; retain across rounds; transfer the balance to a living
  replacement on death or retire with the last bearer; keep skirmish Caster(1) unchanged. Proof: kill an
  earlier model, kill the bearer before and after commitment, revive after a replacement; one pool and one
  assignment. Suites: Rust, shared36_cast, door caster_tokens_door, e2e caster_and_accumulator_pools.
- [ ] P5 Core cast query, payment and native planning use the bearer's own shape and sight row, including
  distance to Conduit; Conduit still originates its own cast; rank the deployment default and each
  replacement by most legal spell-and-target pairs, then roster order. Proof: near model blind, far model
  sees, neither may cast; friend, self, enemy, no targets and a separate conduit. Suites: Rust, e2e
  conduit_sight, shaken_conduit.
- [ ] P6 Table state: `game_unit`, `battle_sim`, `core_activation`, `save_manager` and `network_manager`
  translate durable member and model index to live slot and back; save and replicate default, assignment,
  pool, commitment and explicit clear silently; recover missing fields from the same authoritative default
  on eligible new games; preserve older recorded epochs. Proof: save before and after lock, rejoin from an
  old save with the field absent, earlier slot removed; no Hero substitution. Suites: Disk, Peer, door
  caster_dangerous_order.

## Table

- [ ] P7 `scripts/caster_group_pick.gd` and `main`, `solo_controller`, `core_activation`, `unit_card`: apply
  the deployment default and show the bearer to both seats on the unit card; the owner may redesignate
  until the first committed cast; move the same pool with the designation and revalidate targets; cancel
  leaves the visible designation unlocked; log bearer and lock. Proof: opponent sees the aimable model
  before any cast; change, cancel, change, fail a cast, then reject a swap next round; still. Suites: Cast,
  P5, Peer, Log.
- [ ] P7a Replacement on death: on death, including before the first cast, immediately show the new default,
  ask the owner before further actions and keep that pick on no answer; move all remaining tokens once to
  the final bearer; sole survivor automatic; preserve the commitment flag. Proof: lose the default before
  targeting, lose a locked bearer mid-round, choose another, time out or reconnect; both cards, aim and
  pool agree; still. Suites: Cast, Cut, P4-P7, Log.
