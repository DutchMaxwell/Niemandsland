# One Ambush arrival per turn, on every table

## Why
Two players each bring a unit from Ambush and drop at almost the same time. The drop that comes too late does not count,
yet the unit stays on the table on both screens while it is still in reserve. One confirmation can also admit two units.

## What Changes
- When a guest's Ambush offer ends, what was offered and did not arrive waits on its army tray again, on every table,
  and the battle log says so.
- A confirmation that names two units takes neither; the question stays open.

## Capabilities

### Modified Capabilities
- `rules/table-rules`: what happens to a unit that was offered for arrival and did not arrive.

## Non-goals
- No change to who is asked, in which order, or how long the host waits.
- The preview of a figure the other player still holds may stay visible for up to three seconds.
- No recorded game outcome changes; no rules epoch.

## Impact
Online games with rules automation. No save change; the existing ordered command channel carries one more flag and one more message.
