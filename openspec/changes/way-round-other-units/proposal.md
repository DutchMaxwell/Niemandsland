# A model goes round other units, not through them

## Why

In Grimdark Future and Age of Fantasy a unit keeps 1" away from other units unless it charges, and only some special rules let a model
pass through one (GF/AoF Core Rules v3.6.1, General Movement; Flying and Traversal in the rules texts). NACHTMAHR's moves
keep to that. A player's drag does not: only the place where a move ends is looked at, so a squad can be pulled straight through an
enemy rank and stands behind it for the price of the straight line.

At a real table the player walks round the rank with the tape measure, or sees that there is no room. The table should do the same: find the
way round, count its inches, and say so when there is none.

## What changes

- With automatic rules and the movement limit on, a move whose line comes too close to another unit goes the shortest way round it.
  That way is what the move costs, and it is the trail the table keeps.
- When there is no way round the bases within the inches of the move, the drop is refused and the reason names the unit.
- A way that cannot keep the full 1" stands and is named in the battle log, as an end within 1" is today.
- The ruler shows the length of the way round and the unit it goes round while the figure is still in the air.

## Goals

- A move through a rank costs the inches a player would walk round it, on both tables of an online game.
- Nobody rolls a die or loses an inch for a way they did not choose: the way round enters no Difficult or Dangerous ground the drawn
  line did not touch, and a line that is clear is never changed.

## Non-goals

- NACHTMAHR's own moves; they keep their planner.
- Regiments blocks: a block that would pass through a unit is refused already.
- A way round a building, a cliff or a piece of ground: those keep the refusals and prices they have.
- Free play and moves with the movement limit off: nothing is changed or refused, the battle log names the unit.
- The rule for where a move may end.

## Capabilities

- `rules/table-rules`: added requirements for the way of a move.
