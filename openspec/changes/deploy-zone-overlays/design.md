# Design

## Context

The Scout phase overlay (`TerrainOverlay.show_scout_phase_overlay`, driven by `main.sync_scout_phase_overlay`) draws two
layers while the guided solo deployment is in its Scout stage: the own deployment zone grown by the Scout band, and red
contours at the Scout gap around the base edges of the on-table enemy units that are not Scouts. Its geometry helpers
(`exclusion_contour_for_shape` for round, oval and rectangular bases, `union_and_clip_polygons` for merged hole-free
fills clipped to the table) and its layer builder (fill plus rim, render priority above the terrain tiles) are generic.

The Ambush prompt `_solo_ambush_human_turn` is one function for every seat: solo calls it for the human side, hotseat
for each seat in turn, online play on the owner's peer when the host asks that side to place. It locks the table to the
pool's units and waits for "Unit placed" or "None this round". After a placement `_solo_warn_ambush_proximity` asks the
rules core whether the unit broke its distance (`NmlCore.arrival_warning`).

## Terms

- **placement overlay** (glossary term, added with this change): what the table draws on the board while a player places a Scout or an
  Ambush unit: the allowed area and the no-go areas, as the rules core answers them. Display only.
- **Scout band**, **Scout gap**: the core's names (`deployment::scout_band_in`, `scout_gap_in`), 9" each from the rules
  3.6 epoch on.
- **arrival ring**: the core's distance an arriving unit keeps from enemy units (`deployment::arrival_rings`:
  `ring_m`, `repel_m`, `beacon_m`).
- Words from the glossary as they stand: rules core, table, rules epoch, battle log.

## What the core answers

The overlay draws the core's answers and no number of its own.

| Overlay part | Core answer | Read by |
| --- | --- | --- |
| Scout band depth, Scout gap | `NmlCore.scout_band(epoch)` → `band_in`, `gap_in` | `sync_scout_phase_overlay` (exists) |
| Which enemy units the Scout gap counts | `NmlCore.deploy_scout(profile)`; reserves and tray units left out | exists |
| The arriving unit's own ring | `NmlCore.arrival_rings(profile, epoch)` → `ring_m` | `SoloController.arrival_rings_of` |
| Which enemy models cast a ring, and a wider Repel Ambushers ring | `NmlCore.arrival_projection` → `enemies[{pos, min_dist_m, pad_m}]`, `enemy_units` | `SoloController.arrival_projection_of(enemy slot)` |
| Ambush Beacon circles of the arriving side | `NmlCore.arrival_projection` → `beacons[{pos, radius_m, unit}]` | `SoloController.arrival_projection_of(own slot)` / `beacon_points` |

Per enemy model the no-go contour lies at `max(own ring_m, that model's min_dist_m)` from its base edge, the edge the
warning measures (`CoreActivation.melee_gap_in`, base edge to base edge). The core's projection pads each model by its
bounding radius (`pad_m`); the overlay draws the true base shape (oval and rectangular bases included) with the
existing `exclusion_contour_for_shape`, so the drawing and the warning agree, and the AI's own spot search keeps its
disc. A missing core answer is an error (`push_error`) and the overlay draws nothing; it never draws a default.

## Decisions

- **One overlay module, two drivers.** The terrain overlay's Scout phase layers become a general placement overlay with
  named layers (allowed area, no-go area, waiver circle). `sync_scout_phase_overlay` keeps driving the Scout part; a new
  small driver in its own script drives the Ambush part from the prompt, so `main.gd` gains only the calls into it.
- **When the Ambush overlay shows.** It appears when the Ambush prompt opens and goes when the prompt ends ("Unit
  placed", "None this round", leaving the table, End Battle). The same function serves all three seats, so solo,
  hotseat and online behave alike: hotseat redraws it for the seat whose prompt opens; online it is drawn only on the
  peer whose prompt is open; the solo opponent's arrival draws nothing.
- **Which ring.** With a unit of the pool selected, its ring. Without a selection, the largest own ring in the pool: no
  unit of the pool may stand inside the drawn area, and the prompt line names each unit's own distance.
- **Ambush Beacon.** Inside an own beacon's circle the enemy distances fall away ("may ignore distance restrictions
  from enemies if they are deployed within 6" of this model"): the circle is cut out of the no-go area and outlined in
  the own player colour.
- **Scout band on hotseat and online.** Those tables have no Scout stage; there the band shows while the local player
  has a Scout unit of their own selected during deployment, and goes with the selection or with the deployment phase.
  The guided solo Scout stage keeps its behaviour, including drawing the band while the solo opponent places its own
  Scouts (they do not count for the Scout gap, so the area does not change).
- **Look.** The existing deployment zone drawing is the base: a translucent tint plus a rim, rim and faint multiply tint
  on a generated board. The Scout band keeps its shipped look. For the no-go area two candidates are on mockup stills
  (red tint plus red rim, like the Scout gap; red rim only, no tint). The maintainer chose the first, red tint
  plus red rim (the Scout gap's look), before task 1.2 is built. The beacon circle is an outline in the own player
  colour.
- **Rejected:** a new core call that returns the polygons (the existing answers suffice and the geometry is display
  only); drawing the opponent's areas (more clutter, and the player cannot act on them); refusing a drop inside a no-go
  area (the table's ruling is warn and allow).

## Risks / Trade-offs

- Many enemy models make many contours: the union runs once per prompt or selection change, not per frame. Not yet
  measured on a full army; task 1.2 measures the time of one redraw against a 2000-point army and reports it.
- The Ambush prompt locks the table to the pool; the overlay must not change the lock or the warning. Covered by the
  existing prompt tests plus the new overlay tests.
- Online: the overlay is local, so nothing travels on the wire; a guest whose prompt is open draws from its own synced
  state, which can lag a moving enemy by one sync. Accepted: the warning after the drop is the judge.
- Merge risk per task: every task is a **two-way door** (display only, revert removes it), blast radius **small**; task
  2.2 touches the selection path of hotseat and online deployment, blast radius **medium**.
