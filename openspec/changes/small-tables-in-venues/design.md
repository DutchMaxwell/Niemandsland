# Design

## Context

Today a generated board carries a display-only `TableSetting` (plinth, 60 m floor, backdrop rings) chosen by
`BoardgenSetting.kind_for(theme)`, shown at High / Ultra on Forward+. The venue replaces what that node builds; the
gate, the theme choice and the "leaves with the board" rule stay.

The targets are two concept images the maintainer chose on 04.12. (kept with the lane's notes, not in the repo): the
foundry vault for Firefight and the watchman's inn for Skirmish, both from the start camera, plus a low and a wide view
of each. Every task compares the game's stills from the same three cameras with them.

## Goals / Non-Goals

**Goals:** two rooms that read like the targets from the three acceptance cameras; the board stays the brightest and
sharpest thing in every frame; no camera the player can reach leaves the room; the cost stays within today's setting
budget.

**Non-Goals:** see the proposal's out-of-scope list. Not a pixel match: the targets set the composition, the
architecture, the materials and the value structure, not every prop.

## Terms

- **venue**: the room round a small-system table; it replaces "setting" for these boards (glossary entry with the
  first code task). **foundry vault** and **watchman's inn** are the two venues.
- **camera box**: the volume the camera is held in while a venue is shown.
- **S1 / S2 / S3**: the three acceptance cameras (start, low, wide); guard cameras G1 (the player's real start view),
  G3 (top-down), G7 (low at yaw 0).

## Decisions

- **One room box.** Inside x -3.40..+3.40, z -2.70..+3.30 (6.80 x 6.00 m), floor at y -0.80 (the board's top at 0).
  The HERO wall at z -2.70 is the one behind the board from the start view and carries each target's three stations:
  warm heart left, calm centre, work or rest station right. The vault rises to about 5 m (the ribs' crown); the inn's
  beams sit at 2.75 m above the floor.
- **The table.** Top 3.40 x 1.60 m, surface at y -0.010 (the trays' underside), 7-8 cm thick; a dark carrier panel
  1.253 m square under the board; the board's rim takes the room's frame material. Vault: riveted iron plates on
  pointed-arch iron trestles. Inn: oak planks on three trestles. The army trays' own supports hide while a venue is
  shown; a third or fourth tray gets a plain stand.
- **Camera box.** x -2.65..+2.65, z -1.90..+2.90, y +0.02..+1.75. While a venue is shown the camera position is pulled
  back along its view ray into the box (`camera_controller.gd`, one clamp after the transform). The zoom and pitch
  limits stay. Keep-out: nothing taller than 0.76 m above the floor inside the box's footprint except the table,
  nothing hanging lower than 2.65 m above the floor over it, no seat on the players' long side.
- **Cameras.** S1 = yaw 20, pitch -45, zoom 1.638 m; S2 = yaw 20, pitch -12, zoom 0.948 m; S3 = yaw 20, pitch -15,
  zoom 3.150 m (from the entrance at standing eye height), all with the pivot at the table centre. The capture tool
  resets the pivot (`_target_position`, `_tilt_pending`) before each aim, lays the board on a fresh 4 x 4 ft table
  (not the tutorial save) and asserts a 1920 x 1080 frame and the camera position within 1 mm.
- **Value.** Room median luma 0.40-0.65 of the board's median in S1-S3; the room's brightest areas are its light
  sources; nothing brighter than the board's 75th percentile within 6 % of the frame round the board's silhouette;
  the board's signature colours (hazard yellow, marker red, zone blue, container blue-grey) never in the room.
  Measured on the stills with the board masked (a `setting=off` capture of the same frame).
- **Light.** The room is lit only by its own sources and the board only by its own: the sun, the model fill and the
  board's lanterns skip `VENUE_LAYER`, and the room's light never reaches the board. The room light is baked: tiling
  base colour times a lightmap on a second UV, unshaded; the hearth or smelter glow is a second lightmap layer whose
  energy pulses slowly. No shadow-casting dynamic light.
- **Bake path (D-BAKE).** Godot 4.6 cannot bake a `LightmapGI` from a script (no bake method is exposed; checked), so
  an unattended bake goes through Blender: a Godot tool exports the assembled room (procedural shell and placed
  models) to glTF, a headless Blender script unwraps a second UV and bakes the lights, and the baked room ships as one
  GLB plus its lightmaps in the venue kit. Blender is only the baker; the room is authored in the game's code. Until
  the bake lands (and whenever the kit is not cached) the room shows unbaked with at most six unshadowed lights on
  `VENUE_LAYER`.
- **Assets.** Architecture, tables and large furniture are procedural (one material family per room); scans (CC0,
  Poly Haven) for small worn things (cylinders, compressor, tools, chest, goblets, sacks). Texture sets CC0 (Poly Haven,
  ambientCG as fallback), mapped at their real size. Delivered through `assets/venue_manifest.json` like the board
  kits; the lead uploads, the manifest gets the hashes after the upload.
- **Module structure.** `BoardgenSetting` stays the one entry point (kind, gate, refresh); a venue is one deep module
  per room with a narrow interface: `plan()` (pure: pieces, lights, keep-out data) and `build(parent, kit)`; the camera
  box is data the camera controller reads from the shown venue, nothing more.

## Acceptance set (lead, 04.12., after the maintainer's go)

Six concept images, one per room and camera, kept with the lane's notes (not in this repository). They bind the
composition, architecture, materials and value structure from that camera. **S1 is the master**: where S2 or S3 shows
something S1 does not, it stands on a wall or in a corner outside the S1 frame.

| room | S1 start | S2 low | S3 wide |
|---|---|---|---|
| foundry vault | `workshop_3` | `workshop3_S2_1` | `workshop3_S3_2` |
| watchman's inn | `tavern_3` | `tavern3_S2_1` | `tavern3_S3_2` |

- Foundry vault, S3 adds the contamination: a lancet louvre with cold grey-green light and a wash trough on the LEFT
  wall, drums, a recessed sump grating with a small olive glow, hanging chains. The sump glow stays small and never
  stands behind the board in any acceptance or guard view.
- Watchman's inn, S3 adds a moonlit LEFT window over the travel chest, the hearth on the HERO wall's left, the two rear
  windows, casks on a stillage and an ajar kitchen door with a light sliver at the right; the sliver lights the floor by
  the door only and never reaches the board. The bench on the near long side in that view is dropped: the players
  stand there (camera box keep-out).

## Risks / Trade-offs

- The strongest argument against this plan: an authored, baked room is more work and a new asset path (lightmaps, a
  Blender bake step) than a kitbash from code; it is also the only route seen to soft light within +0.5 ms.
- The vault's pierced iron webs are many small holes: drawn as alpha-scissor cut-outs on flat plates (one material),
  not as geometry; risk of aliasing at the far ribs (mitigation: mipmapped mask, MSAA at High).
- Removing the hall and square is a two-way door (git revert), blast radius medium (the look of two game systems).
- The camera clamp changes how far a player can zoom out on these two boards: two-way door, blast radius small (only
  while a venue is shown at High / Ultra).
- CDN upload by the lead: one-way door for the bucket's contents, blast radius small (new keys only).
- Every room's values are authored against its board's exposure and grade; a later board-look change shifts them.

## Decided (lead, 04.12.)

- D-BAKE: the Blender bake step as above - a scripted, reproducible build step with a pinned Blender version,
  deterministic seeds and one documented command to re-bake. The baked lightmaps are binary assets: they go to the CDN
  through the lead's upload, with their hash in the venue manifest, never into the repo. If the bake proves unworkable
  after two attempts, the lane stops and reports before falling back to unbaked light.
- D-STILLS: the concept targets stay out of this repository; the side-by-sides live with the lane's notes, and pull
  requests describe them in words (with game-only stills where needed).
