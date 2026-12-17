# Tasks

Each task is one pull request to main, at most about 120 production lines (about 400 with tests). Every task that
changes behaviour starts with a test that is red on main; the last one ticks all tasks and archives the change. The
build starts after the maintainer has picked the no-go look from the mockup stills.

## 1. Ambush no-go areas

- [ ] 1.1 Refactor: the terrain overlay's Scout phase layers become named placement-overlay layers (allowed area,
  no-go area, waiver circle) behind one show / clear interface; the Scout drawing does not change. Proof: the Scout
  overlay suite and the terrain overlay suites green, a still before and after identical. Depends on nothing; parallel
  with 2.1.
- [ ] 1.2 The no-go areas during the Ambush prompt, in the picked look: a small driver in its own script draws the
  largest own arrival ring of the pool around the enemy models `arrival_projection` names (Repel Ambushers rings
  included); the Ambush prompt opens and clears it for solo, hotseat and online. Tests red on main first: contour 9"
  from the base edges; a base at 8.9" warned by the core and one at 9.1" not; Repel Ambushers at 12"; gone after
  "Unit placed" and "None this round"; nothing during the solo opponent's arrival; hotseat redraws for seat 2; online
  only on the owner's peer. The Ambush prompt suites stay green. Proof also: one redraw timed against a 2000-point army,
  and stills. Depends on 1.1.
- [ ] 1.3 The ring follows the selected pool unit (Infiltrate 3", an alias's own ring), back to the largest ring with
  nothing selected. Test red on main first: selecting the Infiltrate unit moves the contours to 3". Depends on 1.2;
  parallel with 1.4 and 2.2.
- [ ] 1.4 The Ambush Beacon circle cut out of the no-go area and outlined in the own player colour. Test red on main
  first: a point inside the beacon circle and inside 9" of an enemy is not inside any no-go fill. Still of the result.
  Depends on 1.2; parallel with 1.3 and 2.2.

## 2. Scout band

- [ ] 2.1 No fallback numbers: when `NmlCore.scout_band` gives no band, the Scout overlay reports an error and draws
  nothing (today it falls back to 9"). Test red on main first with the answer withheld. Depends on nothing; parallel
  with 1.1.
- [ ] 2.2 The Scout band for a selected own Scout unit during deployment on hotseat and online tables, for the local
  player only, gone with the selection or the phase. Tests red on main first: hotseat seat 2's band and contours; the
  online guest draws nothing when the host selects. Stills of both. Depends on 1.1 and 2.1; parallel with 1.3 and 1.4.
