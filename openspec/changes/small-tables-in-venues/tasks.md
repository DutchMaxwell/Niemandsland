# Tasks

Each task is one pull request to main, never stacked. Waits for the direction go.

## 1. Skeleton

- [ ] 1.1 Venue skeleton: `kind_for` -> workshop / tavern, the table furniture, the procedural room shell (flat tones), floor at -0.80, the exterior floor, `VENUE_LAYER`, the cutaway; the hall and square backdrops removed. Proof: the theme, room and cutaway tests (red on main: `kind_for` says undercity_hall). Depends on nothing.

## 2. Kit

- [ ] 2.1 Venue kit: `assets/venue_manifest.json` and its loader (the board-kit pattern), texture sets on the shell, the packing script and upload list for the lead; the manifest gets its hashes after the lead's upload. Proof: loader tests with a stub cache. After 1.1.

## 3. Rooms

- [ ] 3.1 Workshop props and lights: the pure seeded plan, the MultiMesh builder, procedural pegboard and benches, box fallback. Proof: props inside the room and outside the free ring; at most 6 lights, none casting shadows. After 1.1; parallel to 3.2.
- [ ] 3.2 Tavern props and lights: the pure seeded plan, builder, procedural fireplace and counter, box fallback, fire pulse. Proof: as 3.1. After 1.1; parallel to 3.1.

## 4. Acceptance

- [ ] 4.1 Acceptance run: the capture tool's same-run A/B learns the venue, stills at High and Medium (cameras start, low, far), ABAB x 3 perf rows within today's setting budget, no SCRIPT ERROR; archive this change. After 2.1, 3.1, 3.2.
