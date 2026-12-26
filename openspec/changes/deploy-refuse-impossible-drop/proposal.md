# Refuse a physically impossible drop during deployment

## Why
During deployment a player can drop a unit on top of another unit's bases or half off the table. The game only
warns, and the Start button complains later, far from the mistake. A drop onto impassable ground already goes back
at once. The other cases where a model cannot physically stand should behave the same way, at the moment of the drop.

## What Changes
- During the deployment phase, a drop that leaves a base off the table, on impassable ground, or overlapping another
  base (past the touch tolerance) goes back to where the drag started, with one battle-log line naming the reason.
- Rule breaks keep their warning and still stand: outside the deployment zone, out of coherency, too close to an
  enemy, overlapping a model on the tray.
- The Start gate refuses the same list, so a table loaded from an older save with stacked units is still caught.
- The opponent's deployment turn names every unit it could only set up overlapping other models (already on main).

## Capabilities

### Modified Capabilities
- `rules/deploy-legality`: hand-placed deployment stays warn-and-allow for rule breaks; physically impossible drops
  are refused; the opponent's no-free-spot placement is named in the battle log.

## Non-goals
- No new rule and no change to what counts as a rule break.
- Sandbox tables outside the deployment phase, and movement during the battle, are unchanged.
- The AI does not move a unit outside its zone to avoid an overlap.
- No recorded game outcome changes; no rules epoch.

## Impact
The human drop path in solo, hot-seat and online deployment, the Start gate, and the core's deployment verdict
(one new read-only list of the physically impossible reasons). Saved games load unchanged.
