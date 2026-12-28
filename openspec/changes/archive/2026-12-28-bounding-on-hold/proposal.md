# The rolled inches of an activation move on a Hold

## Why

Bounding, Nimble, Rapid Blink, Wave-Step and Wolfborn act when their unit is activated, whatever it then does.
The table and the core add the rolled inches to Advance, Rush and Charge only, so a unit that wants to step a
little and still shoot from a Hold cannot.

## What Changes

- From rules epoch 250 (`PENDING_EPOCH_BOUNDING_ON_HOLD`) a declared Advance or Rush in which no model walked
  further than the rolled inches counts as a Hold. The player needs no new button.
- The unit has moved this round, its walked path counts for terrain, and only the Hold's benefits are added.
- The computer is judged by the same reading.
- Recordings below 250 replay unchanged.

## Capabilities

### New Capabilities

None.

### Modified Capabilities

- `rules/activation-start` gains the activation move on a Hold.

## Non-goals

A unit with a joined Hero of which only one side carries the rule is taken as today; movement by bearer belongs
to the change `joined-model-movement`. No new card, button or colour. Charge is not changed.

## Impact

A player and the computer can use the rolled inches and keep a Hold. Nothing changes for units without one of
these rules.
