# Speed Debuff on one model of a group

## Why

Speed Debuff names one enemy model for its next move. Today a multi-model unit with a joined Hero is slowed as a
whole, and a group without a Hero can avoid the penalty entirely; a joined Hero and its host cannot be picked apart.
Repeated applications are not reduced to one adjustment on the selected model, and movement is handled per unit, so
two adjacent models with different legal reach are priced alike. A marked model that falls can leave the adjustment
on a neighbour or let it wear off at the wrong moment.

## What Changes

- A Speed Debuff bearer offers one pick before attacking. Only a visible enemy base within 18 inches of that bearer is
  a legal pick. Every living model of a group, including a joined Hero and its host separately, is its own target
  candidate and its own recipient.
- The selected pair is validated again when the pick is applied; a hidden, out-of-range or fallen model is not
  affected.
- One pending adjustment lives on each affected live model, independent of Slow. Repeated applications to the same
  model give one reduction: -2 inches on Advance and -4 inches on Rush or Charge. It does not transfer to a neighbour
  and is removed when its model dies; losses compact the stored live slots.
- The adjustment is spent when Advance, Rush or Charge is committed, even at zero inches. Hold, a cancelled
  declaration, preview, a placement or reaction, a refusal and a round change retain it. Application and spend are
  each logged once.
- The adjustment subtracts 2 inches from Advance and 4 inches from Rush or Charge before the normal movement caps,
  with a floor of zero. Charge uses the full travelled trail and every planned mover and contact reads the affected
  model's own allowance, including close-in; cached paths are keyed by the affected model and its allowance. Only a
  rigid drag takes the minimum allowance. The remaining allowance is shown per mover at the actual base.
- Save, wire and undo carry the stable model identity, live slot and spend state so a reload, a rejoin or a duplicate
  peer spend leaves one live effect and one receipt.

Out of scope: changing Slow itself, adding movement rules for mixed-model units, and changing the dice or the printed
18-inch reach. Units already handled as a whole stay as they are.

## Capabilities

### Added Capabilities
- `rules/speed-debuff`: single-model targeting, one pending movement adjustment per model, spend timing, movement
  allowance and cap order, planning and charge use, persistence, and the table presentation.

## Non-goals

- No new core movement rule for joined Heroes; the per-model allowance is a narrow input reused later by joined
  movement.
- No change to Speed Buff, Slow, or other movement modifiers.
- No change to recorded outcomes below the new pending rules epoch; live play stays on the current epoch until the
  pending epoch is released.

## Impact

The rules core pins one target model and one pending adjustment per model, movement and charge planning read that
model's allowance, and the table offers and shows the pick. Saved games, network messages and undo keep the same
model identity. Existing single-model and whole-unit Speed Debuff readings stay as they are.
