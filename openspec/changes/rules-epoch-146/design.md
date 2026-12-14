# Post-melee charger 1-inch separation

## Terms and ownership

All post-melee separation rules live in the rules core (`core/nml-core/src/sim.rs` and `core/nml-core/src/mv/`),
following ADR 0002 rules-epoch gating. "Charger" means the charging host unit together with its living joined heroes
(the moving chain); "enemies" means every living, non-dormant, non-aircraft opposing model on the table. Base-edge gap
is measured with `geom::pair_gap_m` (exact round/oval/rectangular footprints).

## Boundaries

- **Pullback direction:** Read the backward direction away from the enemy from the contact geometry (average outward
  contact normal from contacting/nearest enemy models toward the charger, falling back to centroid-to-centroid when no
  contact pair exists) rather than blindly trusting centroid-to-centroid when casualties skew one side. Also consider
  backward fan angles within the backward hemisphere (strictly away from the enemy, never toward it) when a straight
  contact normal is pinched by an asymmetric wrap or obstacle.
- **Minimum distance to reach 1":** Search the shortest legal backward move of the charging chain whose landed positions
  satisfy `mv::legal::rest_illegal` (on-board, no base overlap, no forbidden rest ground, unit coherency, no enemy
  within 1") and cross no wall or solid obstacle on the pullback segment. When a 1.0" move suffices, the pullback stops
  at 1.0"; only when wrapped flanks make 1.0" geometrically insufficient does the pullback extend to the minimum legal
  distance that achieves >= 1.0" separation from every enemy model.
- **Blocked ("if possible"):** When terrain, table edges, or other units make >= 1.0" separation unreachable along any
  legal backward move, pick the legal backward position (strictly increasing distance / never moving toward the enemy)
  that maximizes the minimum base-edge gap to enemies. If no legal backward move improves or clears placement, keep the
  unit where it stands and emit the existing `"stays put (no legal spot to move back 1\")"` line.
- **Human `apply_post_melee`:** Compute the same minimum legal pullback distance `req_in` needed for >= 1.0" separation
  (at least 1.0"). Accept a human drag whose per-model move stays within `max(1.0", req_in) + 0.01"` and meets rest
  legality and >= 1.0" separation; when even the core cannot legally separate by 1.0", accept a legal backward move (or
  hold) without soft-locking the player.
- **Side effects preserved:** Dangerous terrain tests (`dangerous_dice` / `roll_consolidate_dangerous`), movement-round
  stamps (`stamp_moved`), Retreating Strike triggers, and defender pile-in landing remain owned by the core and run
  unchanged around the settled pullback positions.

## Compatibility and risk

- Gating the solver and `apply_post_melee` relaxation behind `PENDING_EPOCH_POST_MELEE_SEPARATION = 146` keeps
  `CURRENT_RULES_EPOCH` unchanged while epochs 144 and 145 are in flight: a two-way door with zero effect on live
  replays or identity games until epoch 146 ships.
- Promoting epoch 146 is a one-way door for newly recorded games (medium blast radius: every surviving melee changes
  post-melee positions when asymmetric casualties or flank wrap occur). Keeping the `< 146` leg verbatim preserves
  byte-identical replay of all existing corpora and goldens.
