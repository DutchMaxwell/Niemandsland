# Proposal

## Why

Placing Scout and Ambush units is slow when the player has to measure every distance by hand. The rules are short
(GF and AoF Core Rules v3.6.1, page 2, special rules): a Scout unit "may be deployed anywhere fully within 9" of their
deployment zone, over 9" away from non-Scout enemy units"; an Ambush unit "may be deployed anywhere over 9" away from
enemy units". A player who sees where those areas are places a unit in one move.

Half of it is on `main` already: since the Scout phase overlay shipped, the guided solo deployment draws the own zone
grown by the Scout band and red rings around the enemy units a Scout must keep clear of. Two parts are missing:

- When an Ambush unit arrives, the table draws nothing. The prompt only names the distance (">9"").
- The Scout band shows only in the guided solo deployment. A hotseat or online table has no Scout stage, so a player
  deploying a Scout unit there sees no band, although the deployment warning already judges Scouts on every seat.

## What Changes

- While the player places an Ambush unit from reserve (the Ambush prompt of solo, hotseat and online play), the table
  draws the no-go areas: around every enemy unit on the table, the ring the arriving unit has to keep from its base
  edges. Inside an own Ambush Beacon's circle the distance falls away, so that circle is cut out of the no-go area and
  outlined. The drawing goes when the prompt is answered.
- The ring is the rules core's: the arriving unit's own ring (9" for Ambush, 3" for Infiltrate, an alias's own), an
  enemy's wider Repel Ambushers ring, the beacon circle. The overlay draws no number of its own.
- On a hotseat or online table, while a player picks up and drags a Scout unit during deployment, the table draws the
  Scout band for that player, the same drawing the solo Scout stage shows.
- The Scout phase overlay stops falling back to numbers of its own when the core's answer is missing; it reports the
  error and draws nothing.
- The look follows the existing deployment zone drawing (tint plus rim, the rim alone on a generated board); the
  maintainer picks the no-go look from mockup stills before the build starts.

Placement stays warn and allow: the overlay changes no legality and refuses nothing.

## Non-goals

- Mission reserves with their own arrival zones (the mission's own drawing covers them).
- Drawing the opponent's areas: during the opponent's placement (the solo opponent's arrival, the other hotseat seat,
  the other online player) the player sees no overlay of theirs.
- A manual toggle for the overlays, sounds, labels with numbers on the board.
- Any change of rules outcomes, rules epochs or the deployment warnings.

## Capabilities

### New Capabilities
- `deployment/placement-overlays`: what the table draws while a player places a Scout or an Ambush unit, and when.

### Modified Capabilities

## Impact

The table's terrain overlay, the guided solo deployment, the Ambush prompt shared by solo, hotseat and online play,
and the deployment drag on hotseat and online tables. Reads existing rules-core answers only; no new core call, no
save-game, network message or rules-epoch change. The glossary gains the term "placement overlay".
