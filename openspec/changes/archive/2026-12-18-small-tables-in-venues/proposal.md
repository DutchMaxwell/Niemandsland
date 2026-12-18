> Superseded by `skirmish-game-table` (#5075, #5253): small-system boards now lie on a fading game table instead of venues.

# Proposal

## Why

The undercity hall and the town square round the small-system boards did not convince the maintainer, and neither did
the first kitbashed rooms. A game of Grimdark Future: Firefight or Age of Fantasy: Skirmish should look like a game night
in a place that belongs to its world: the board lies on a long table that is real furniture, the table stands in a room,
and the camera stays inside that room. The maintainer picked one concept target per room (04.12.); this change builds
the rooms in the game to match them.

## What Changes

- Firefight's Tiefwerk board stands in a **foundry vault**: monumental pointed iron ribs with pierced (circle and
  quatrefoil) webs in three bays, a warped smelter front with a low glowing slit in the left bay, a dark alcove with
  corroded coolant pipes arching through it in the centre bay, a stripped compressor with gas cylinders and a hose in
  the right bay; the board lies on a riveted iron-plate table on pointed-arch iron trestles.
- Skirmish's ruin town stands in a **watchman's inn** on a stormy night: rubble-stone plinth walls under smoked
  half-timbering, an arched stone hearth nook with embers on the left, two leaded diamond-pane windows with open
  shutters and moonlight over a travel chest in the centre, an oak settle with cloaks, a hat, sacks and dried herbs on
  the right; the board lies on a heavy plank table on trestles.
- One shared room box (6.80 x 6.00 m) and one table (3.40 x 1.60 m) that carries the board and both army trays.
- The camera stays inside a camera box while a venue is shown (no cutaway, no exterior, no star sky).
- The room is darker than the board and lit by its own baked light; the board keeps its own light look.
- **BREAKING (look):** the undercity hall and the town square are removed.
- Hero props come as CC0 models through a venue kit delivered like the board kits.

Out of scope: rules, colliders, saves, network; Medium, Low and the web renderer (they keep today's look); the battle
tables and their biome worlds; animated life (the hearth and the smelter slit may pulse); a player choice of venue;
third and fourth player trays get a plain stand only.

## Capabilities

### New Capabilities

### Modified Capabilities
- `boardgen/table-surroundings`: the settings become two rooms (foundry vault, watchman's inn) with one shared room box,
  a long table for board and trays, a camera box, baked room light and a perf budget; the hall and the square, the
  60 m floor and the backdrop rings go.

## Impact

Board setting scripts and their tests, the camera controller (a clamp while a venue is shown), the army tray supports
(hidden while a venue is shown), the capture tool (camera reset, the venue cameras), a new venue kit manifest and its
CDN upload (by the lead), a bake step for the room light. Display only.
