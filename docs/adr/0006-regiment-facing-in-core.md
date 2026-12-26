# 0006. A regiment's facing is rules-core state; the tray is its view

- Status: Accepted
- Date: 2026-12-21, accepted 2026-12-26

## Context

Age of Fantasy: Regiments (`aofr`) is played in blocks that face a direction. Facing decides which models move how far,
which models shoot, which side a charge hits, who strikes back and how morale is tested (AoF: Regiments Advanced Rules
v3.6.1). Before this decision the facing existed only on the table: a Regiments unit was a tray
(`scripts/regiment_tray.gd`) whose `rotation.y` was the facing. The rules core (`core/nml-core`) had no facing, no blocks
and no rows, and measured every base as a circle. A rule that depends on facing could therefore only be applied by the
table, which ADR 0001 (rulebook parity) rules out for engine play, and the opponent could not plan with facing.

## Decision

- A regiment's facing, frontage and starting size are rules-core state: plain-state fields `facing`, `frontage`,
  `start_models` (`core/nml-core/src/state.rs`, read with `#[serde(default)]` in `io.rs`), omitted when absent. A unit is
  a **block** only when its game system is `aofr` and it has a facing (`regiment::block(state, u)`); every Regiments rule
  reaches block logic only through that function.
- One convention for the whole code base: facing = yaw in the table plane as Godot `rotation.y`; front = local +Z; the
  unit's right = local -X. Arcs are drawn from the block's **corners** with 45-degree rays; a point on a front-corner
  ray belongs to the front arc, a point on a rear-corner ray to the flank. `regiment::arc_of` decides every rule. The
  table's `classify_arc` uses the same construction to draw and to name a side in the measuring tool, and decides nothing.
- A block moves and pivots as one oriented rectangle, its frame (`regiment::frame`, reusing `terrain.rs` Obb): the full
  frontage wide, back to the rear of the last occupied rank. Its anchor is the centre of the front edge, kept in the
  plain state and never derived from the surviving models. Every distance is measured from the block's real bases (each
  an oriented rectangle aligned with the block), never from an empty corner of the frame. Loose units keep their discs.
- The tray is the view: the table captures the tray pose into the plain state, sends human pivots to the core's move
  door, and lands the core's pose on the tray (`scripts/solo/battle_sim.gd`, `scripts/solo/core_activation.gd`).
- A Hero whose base does not fit into the formation stands beside the front rank. It belongs to the unit and moves with it,
  but it is no part of the frame, the anchor or the frontage.
- The side a charge hit is no state. It is the side the charger stands on when its charge has landed; the activation finds
  it, uses it for the melee that follows and forgets it. A replay finds it again.
- Losses close the ranks and change neither facing, anchor nor starting frontage. Rows are counted from the living models
  whenever a rule asks.
- What is a choice in the book stays the owner's (strike back, consolidation, the turn while Shaken); what follows from the
  poses is counted by the core and never asked (the charged facing, the charged side, a Hero's place).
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
