# Proposal

## Why

In a Reanimation unit whose models carry different Tough values (for example, Tough(3) models alongside Tough(1) models
in the same unit), casualties are removed from the front of the unit's full max-wounds list, so the standing models sit
at its tail. Today Reanimation still reads each standing model's maximum wounds from the front of that list instead of
the tail, and restores casualties by prepending at slot 0 regardless of each casualty's own maximum wounds. As a result,
full Tough(1) survivors behind fallen Tough(3) casualties add phantom missing wounds to the Reanimation pool and can be
healed above their maximum, and an automatic restore of ascending casualties (`[1, 3, ...]`) can place a Tough(3)
top-up on a slot whose maximum is 1. Recorded games keep their epoch, so the correction applies from a new rules epoch
only.

## What Changes

- From rules epoch 140, Reanimation reads every standing model's maximum wounds from the tail of the unit's max-wounds
  list (matching `dangerous_dice` and Mend), so the dice pool, the owner's heal options and automatic heals never invent
  missing wounds on healthy lower-Tough survivors or heal any standing model above its maximum.
- From rules epoch 140, automatic restores keep each restored casualty aligned with a slot whose maximum wounds can hold
  it, and report each restored model's own wounds and position to the table, so no restore leaves a model above its
  maximum wounds even when casualties stand in ascending Tough order.
- `CURRENT_RULES_EPOCH` becomes 140 (`EPOCH_140_REANIMATION_TAIL_WOUNDS`), mirrored in `scripts/solo/act_recorder.gd`.

Out of scope: adding a dynamic per-model max-wounds array to `State` to lift the last-one-first refusal when a player
manually clicks an out-of-order mixed-wounds casualty; that stays refused with automatic fallback until a separate state
change introduces per-model max-wounds tracking.

## Capabilities

### New Capabilities

### Modified Capabilities
- `rules/table-rules`: Reanimation on mixed-wounds units counts only real missing wounds and keeps every healed or
  automatically restored model within its own maximum wounds.

## Impact

The rules core (Reanimation pool calculation, automatic restore slot alignment and restored-model reporting), the
recorder's epoch stamp and epoch-pinned tests/fixtures. Recorded games at epoch 139 or below keep their epoch and
replay byte-identically.
