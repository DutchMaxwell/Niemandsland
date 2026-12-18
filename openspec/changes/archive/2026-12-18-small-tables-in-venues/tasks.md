> Superseded by `skirmish-game-table` (#5075, #5253): small-system boards now lie on a fading game table instead of venues.

# Tasks

Each task is one pull request to main, never stacked. Every task that changes the look ends with S1 / S2 / S3 game stills
beside the concept target, the measured value checks and a perf A/B (ABAB, 3 rounds, quiet laptop) against today's
setting at High.

## 1. Instruments

- [x] 1.1 Capture tool: reset the camera pivot before every aim, lay the board on a fresh 4 x 4 ft table, assert a
  1920 x 1080 frame and the camera position, cameras S1 / S2 / S3 and G1 / G3 / G7, a `setting=off` board mask, the
  camera transforms in the manifest; option `venues=1` turns the venues switch on. Proof: the position assert fails on main's aim, passes after. Depends on nothing;
  parallel to 1.2.
- [x] 1.2 Value checks: a script that reads a capture pair (venue / board-only) and reports the room-vs-board luma
  ratio, glare, crush, halo and signature-colour checks and writes the side-by-side sheet against a target image.
  Proof: a synthetic pair that must fail each check. Depends on nothing; parallel to 1.1.

## 2. Shared skeleton

- [x] 2.1 Venue skeleton behind the switch `boardgen/venues` (project setting, default off; main keeps the hall and the
  square and stays releasable): with it on, `kind_for` -> foundry vault / watchman's inn, the room box shell in flat
  tones, floor at -0.80, a plain long table; every venue surface unshaded, shadowless and fog-free (no game light
  reaches the room by construction, so no `VENUE_LAYER` cull masks are needed). Proof: the switch and room tests (red
  on main: no `BoardgenVenue`). After 1.1.
- [x] 2.2 The long table: 3.40 x 1.60 m top, carrier panel, the rim's frame material, tray supports hidden while a
  venue is shown, a plain stand for a third and fourth tray. Proof: tray and table tests. After 2.1.
- [x] 2.3 Camera box: the clamp while a venue is shown, released at Medium or when the board leaves. Proof: a clamp
  test (a camera zoomed to 25 m ends inside the box). After 2.1; parallel to 2.2.

## 3. Venue kit

- [x] 3.1 `assets/venue_manifest.json` and its loader (the board-kit pattern), texture sets at real size, the packing
  script and the upload list for the lead (file, source, licence, size); hashes after the lead's upload. Proof: loader
  tests with a stub cache. After 2.1.

## 4. Foundry vault (Firefight)

- [x] 4.1 Architecture: the three-bay HERO wall of pointed riveted iron ribs with pierced webs (alpha-scissor masks),
  pilasters, the side walls in the same grammar, the dark centre alcove with its coolant-pipe arch, the cracked dark
  floor. Proof: keep-out tests, S1-S3 beside the target. After 2.2, 2.3, 3.1.
- [x] 4.2 Stations and table: the smelter front with its glowing slit and the coal bunker (left), the compressor,
  gas cylinders and hose (right), the riveted iron-plate table on pointed-arch trestles, the table-top kit (dice tin,
  bolts). Proof: S1-S3 beside the target, value checks, perf A/B. After 4.1.

## 5. Watchman's inn (Skirmish)

- [x] 5.1 Architecture: rubble-stone plinth, smoked half-timbering with plaster, beams, the arched stone hearth nook,
  the two leaded diamond-pane windows with open shutters and moonlit panes, the plank floor. Proof: keep-out tests,
  S1-S3 beside the target. After 2.2, 2.3, 3.1; parallel to 4.1.
- [x] 5.2 Stations and table: embers and firedogs in the hearth, the travel chest under the windows, the oak settle
  with cloaks, hat, sacks and herbs, a stool, the heavy plank table on trestles with goblets, cord and cup. Proof:
  S1-S3 beside the target, value checks, perf A/B. After 5.1.

## 6. Light

- [x] 6.1 Bake step (D-BAKE): export the assembled room, bake in Blender headless, the baked GLB and lightmaps into the
  venue kit, unshaded room materials with the pulsing heart layer; unbaked fallback with at most six unshadowed lights.
  Proof: stills before / after the bake, perf A/B. After 4.2, 5.2.

## 7. Acceptance

- [ ] 7.1 Acceptance run: S1 / S2 / S3 and the guard cameras for both rooms at High and Medium, every value check, ABAB
  x 3 within the budget against the quiet baseline of the hall and square (recorded before this task), no SCRIPT
  ERROR. Then the switch defaults on and the hall, the square and their floor shader are deleted; archive this change.
  After 6.1.
