# Proposal

## Why

The undercity hall and the town square round the small-system boards did not convince the maintainer. A game of
Grimdark Future: Firefight or Age of Fantasy: Skirmish should look like a real tabletop game night: the 4 x 4 ft table
is a piece of furniture standing in a room, and the camera is inside that room. Status: waiting for the direction go
(concept stills from a local kitbash exist outside the repo). Converted from the former spec `docs/specs/table-venues.md`.

## What Changes

- Firefight's Tiefwerk board stands in a **workshop**: concrete floor, block walls, steel ceiling beams, workbenches
  with vices, a pegboard of tools, shelves, a tool chest, a drill press, barrels, strip lights and caged lamps.
- Skirmish's ruin town stands in a **tavern**: plank floor, timber-framed plaster walls, ceiling beams, a fireplace,
  tables and benches, barrels, a bar counter, candle chandeliers and lanterns.
- **BREAKING (look):** the undercity hall and the town square are removed.
- The room opens towards the camera (a dollhouse cutaway); the board keeps its own light look.
- Hero props come as CC0 models through a new venue kit delivered like the board kits.

Out of scope: rules, colliders, saves, network; Medium, Low and the web renderer (they keep today's look); the battle
tables and their biome worlds; animated life (the fireplace light may pulse); a player choice of venue.

## Capabilities

### New Capabilities

### Modified Capabilities
- `boardgen/table-surroundings`: the settings become rooms (workshop, tavern) with real furniture sizes and a cutaway;
  the hall and the square, the 60 m floor and the backdrop rings go.

## Impact

Board setting scripts and their tests, the capture tool, a new venue kit manifest and its CDN upload (about 20-30 MB
packed, by the lead). Display only.
