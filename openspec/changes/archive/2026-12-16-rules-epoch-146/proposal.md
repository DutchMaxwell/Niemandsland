# Reach 1-inch post-melee charger separation (if possible)

## Why

When both units survive melee, *Grimdark Future Core Rules v3.6.1* (p. 1, L73–75; *Advanced Rulebook v3.6.1*, p. 162),
*Age of Fantasy Core Rules v3.6.1* (p. 1; *Advanced Rulebook v3.6.1*, p. 137), and their skirmish editions (*GFF* /
*AoFS* v3.6.1, p. 1) state:

> if one of the two units is destroyed, the other may move up to 3"; otherwise the charging unit must back away to
> reach 1" separation where it can.

The same sentence states a movement cap where one exists ("up to 3"" for a victorious consolidation), whereas the
separation pullback carries no 1" travel ceiling — its target is achieving 1" base-edge separation.

Two defects in `core/nml-core/src/sim.rs` currently leave surviving chargers closer than 1" to the enemy despite
logging a 1" separation:

1. **Centroid pullback direction without gap verification (`consolidate_after_melee`):** The automatic pullback aims
   only along `2 * centre(charger) - centre(defender)` via `plain_move(..., band_in = 1.0)` and never checks whether
   the landed bases end at least 1" away from all enemies. Asymmetric melee casualties tilt the centroid vector sideways
   along the enemy front rank (for example leaving a 0.548" gap on a two-vs-eight melee board where a straight 1.0"
   pullback reaches 1.009").
2. **Wrapped flanks under a hard 1" displacement ceiling (`consolidate_after_melee` and `apply_post_melee`):** After a
   defender's 3" pile-in wraps around the charger's flanks, outer charging models touch both front-rank and flanking
   defenders. Moving 1.0" or less cannot geometrically clear both bases by 1.0" (yielding at best 0.335" rigidly or
   0.787" per model on the five-vs-ten melee contact layout). Because the human drag check (`apply_post_melee`) enforces
   both `moved <= 1.0"` and `enemy_gap >= 1.0"`, a wrapped human charger also has no satisfiable drag.

## What Changes

From rules epoch 146 (`EPOCH_146_POST_MELEE_SEPARATION`):

- **Automatic post-melee separation (`consolidate_after_melee`):** When neither side is destroyed, the charging unit
  (host and living joined heroes) moves straight back away from the enemy the **minimum** legal distance that achieves
  at least 1" base-edge separation from every living enemy model on the board, extending past 1.0" only as far as needed
  to clear wrapped flanks.
- **"If possible" fallback when blocked:** If impassable terrain, walls, table edges, or other units prevent reaching a
  legal 1" separation, the charger moves back to the legal backward position with the largest enemy base-edge gap, never
  moving toward the enemy. If no legal backward move exists, the charger stays put and logs that no legal spot allows
  separation.
- **Human post-melee drag check (`apply_post_melee`):** Accepts the minimum displacement needed to reach at least 1"
  enemy separation even when wrapped flanks require moving more than 1.0", while still refusing travel beyond
  `max(1.0", minimum_required_pullback)` and preserving rest-legality and separation checks.
- **Replay compatibility:** Guarded behind `EPOCH_146_POST_MELEE_SEPARATION = 146` until rules epochs 144 and 145
  ship, then activated with core and recorder bumped together to epoch 146. Recordings stamped below 146 replay
  byte-identically.

## Capabilities

### Modified Capabilities

- `rules/table-rules` covers post-melee charger 1" separation, wrapped-flank pullback distance, and the blocked
  "if possible" fallback from rules epoch 146.

## Impact

Post-melee unit positions, separation logs, Dangerous terrain checks on the pullback path, and human `post_melee` drag
validation change when both units survive melee at epoch 146 and above. Earlier recordings below 146 stay unchanged.
