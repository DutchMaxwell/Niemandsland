# A drag starts the unit's activation

## Why
In a game with rules automation a player has to press Activate before a figure can be lifted. A drag of a unit that has
not started is answered with "Activate <Unit> first." At a real table picking the unit up is the start. The drag should
start the activation by itself.

## What Changes
- Dragging a unit that may start its activation starts it, with the same start as the Activate button, and the drag then
  moves the unit within that activation.
- A click starts nothing: the start runs only after the held pointer has carried 0.5" over the table.
- Everything that forbids a start forbids it here too, with the same sentence as today.
- The Activate button stays. Keys and formation tools still ask for it.

## Capabilities

### Modified Capabilities
- `rules/activation-start`: a drag is a second way to start a unit's activation.

## Non-goals
- No change to what a start does, to Cancel or to End.
- The keys that turn or re-form a unit, deployment, and tables without rules automation behave as today.
- No recorded game outcome changes; no rules epoch.

## Impact
The human drag path in solo, hot-seat and online games with rules automation. No save or wire change.
