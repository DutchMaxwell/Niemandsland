# 0006. A regiment's facing is rules-core state; the tray is its view

- Status: Proposed (becomes Accepted with the first task of the change `aofr-361`)
- Date: 2026-12-21

## Context

Age of Fantasy: Regiments (`aofr`) is played in blocks that face a direction. Facing decides which models move how far,
which models shoot, which side a charge hits, who strikes back and how morale is tested (AoF: Regiments Advanced Rules
v3.6.1). Today the facing exists only on the table: a Regiments unit is a tray (`scripts/regiment_tray.gd`) whose
`rotation.y` is the facing, the arcs are drawn from the block's centre (`scripts/regiment_facing_visualizer.gd`
`classify_arc`; its flank names already follow the unit's own left and right). The rules core (`core/nml-core`) has no facing, no
blocks and no rows, and measures every base as a circle. A rule that depends on facing can therefore only be applied by
the table, which ADR 0001 (rulebook parity) rules out for engine play, and the opponent cannot plan with facing.

## Decision

- A regiment's facing, frontage and starting size are rules-core state: plain-state fields `facing`, `frontage`,
  `start_models` (`core/nml-core/src/state.rs`, read with `#[serde(default)]` in `io.rs`), omitted when absent. A unit is
  a **block** only when its game system is `aofr` and it has a facing (`regiment::block(state, u)`); every Regiments rule
  reaches block logic only through that function.
- One convention for the whole code base: facing = yaw in the table plane as Godot `rotation.y`; front = local +Z; the
  unit's right = local -X. Arcs are drawn from the block's **corners** with 45-degree rays; a point on a front-corner
  ray belongs to the front arc, a point on a rear-corner ray to the flank. `regiment::arc_of` is the only implementation; the table's `classify_arc` becomes a display of the
  core's answer.
- A block moves and pivots as one oriented rectangle, its frame (`regiment::frame`, reusing `terrain.rs` Obb): the full
  frontage wide, back to the rear of the last occupied rank. Its anchor is the centre of the front edge, kept in the
  plain state and never derived from the surviving models. Every distance is measured from the block's real bases (each
  an oriented rectangle aligned with the block), never from an empty corner of the frame. Loose units keep their discs.
- The tray is the view: the table captures the tray pose into the plain state, sends human pivots to the core's move
  door, and lands the core's pose on the tray (`scripts/solo/battle_sim.gd`, `scripts/solo/core_activation.gd`).
- Every rule that reads facing is gated by its own rules epoch AND by `block().is_some()` (ADR 0002), so records without
  facing and every other game system replay byte-identically.

## Consequences

- The opponent and the rules core can plan, check and log Regiments moves, charges and melees; the table carries no
  facing rule (enforced by `tools/table_census.py`).
- The state shape and the angle convention are hard to change later: every record after the first Regiments epoch
  carries them. A change of convention needs a new ADR and an epoch.
- Old records and other systems stay identical: enforced by the per-epoch identity test (`aofr-361` task 8.1) and the
  identity gate at the epoch release.
- Square bases of other systems still measure as circles; exact rectangles everywhere are a separate decision.
- Online play must agree on facing: it joins the digest rows, and a mismatch heals by re-sending the tray.
