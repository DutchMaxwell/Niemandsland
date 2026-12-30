# Design

## Terms

- *Way*: the line one model's base walks from the pick-up to the drop, over its corners. The drawn way is the trail the player dragged, or
  the straight line where there is none.
- *Way round*: the shortest way that keeps off the other units. *In the way*: a unit whose base the drawn way comes closer to than 1", and
  closer than the model started.

## Module structure

- `mv/way_round.rs` in the rules core finds the way of one base round circles and wall ends. It knows nothing of units or rules.
- The per-model walk in `activation.rs` asks for it, beside the check for buildings. The player's drop, the ruler and the movement of a Hero
  in a squad all pass through that walk, so the question is asked in one place. The way found is priced and checked like a drawn one.
- The door hands the way back with the answer; the table keeps it as the trail. No second reckoning at the table.

## Decisions

- *Named, not refused, when only the 1" is missed.* An end within 1" is named and stands today; a way must not be judged harder than an end.
- *A unit in the way never shortens the allowed part of the ruler.* Behind a rank the ground is allowed again, so "from here on refused"
  would be wrong.
- *Per model.* A small figure may use a gap that a larger one of its unit must leave out.
- *Rules epoch.* The question is asked from one pending epoch on, for every game system but Regiments.

## Risks

| Part | Door | Blast radius |
|---|---|---|
| The question in the walk, behind a pending epoch | two-way | medium: every drop of a player, once switched on |
| The trail that comes back from the core | two-way | medium: ledger, undo, save, the other table |
| The ruler | two-way | small: a look, no rule |

- Price: the way of 21 models among 200 bases takes under 1 ms for moves of 18". The ruler asks only when the pointer has moved.
- A lane beside the table edge or another base has to be up to about 0.02" wider than the mover for the largest bases. Else it is not
  found and the drop is refused although there was a hair of room.
- Two ways of one length: the circle that comes first by place decides, so both tables take the same side. The way itself is sent, not
  found again.
