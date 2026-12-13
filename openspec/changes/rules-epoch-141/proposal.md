# Proposal

## Why

Cover from sight-blocking terrain and intervening units is already applied in played shooting volleys (both core
resolve and the live table via `sight::screen_of`, rules epoch 95), including the rules-3.6 `Indirect` lift of
sight-blocker cover while keeping terrain cover. However, a Takedown pick currently collapses the targeted model's
terrain cover and its sight-blocker screen into a single boolean before the save fold. As a result, a rules-3.6
`Indirect` Takedown shot (when held) or a Takedown shot against a target carrying an `Indirect` mark fails to lift
sight-blocker cover on a sniped model standing in the open behind a wall or screening unit, and logs no screen-lift
when only the targeted model is screened. Recorded games keep their epoch, so the correction applies from a new rules
epoch only.

## What Changes

- From rules epoch 141 (`EPOCH_141_TAKEDOWN_INDIRECT_SCREEN_LIFT`), a Takedown pick tracks its terrain cover and its
  sight-blocker screen separately in the played shooting resolver, so rules-3.6 `Indirect` (when held) or an `Indirect`
  mark lifts sight-blocker cover on the targeted model while preserving terrain cover, matching non-Takedown volleys.
- Add end-to-end played-path tests covering both the core resolver and the live table door for sight-blocking terrain
  (walls/containers), intervening units, rules-3.6 `Indirect` screen-lift, and Takedown.
- `CURRENT_RULES_EPOCH` becomes 141, mirrored in `scripts/solo/act_recorder.gd` (depends on `rules-epoch-140` / #4573
  merging first).

Out of scope: AI expected-value and targeting estimates (`shoot_ev`, planner rollouts, `AiEv` and table target
selection); those belong to the AI layer and will be addressed separately with a strength gate.

## Capabilities

### New Capabilities

### Modified Capabilities
- `rules/table-rules`: rules-3.6 `Indirect` lifts cover from sight blockers on Takedown picks as it does on regular
  shooting volleys, while keeping terrain cover.

## Impact

The rules core (Takedown cover resolution and Indirect screen-lift logging in `sim.rs` and `dice.rs`), the recorder's
epoch stamp, epoch-pinned tests/fixtures, and played-path cover-screen tests across Rust and Godot. Recorded games at
epoch 140 or below keep their epoch and replay byte-identically.
