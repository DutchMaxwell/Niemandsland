# Proposal

## Why

A hero joined to a unit fights on alone once that unit is destroyed (GF Advanced Rules v3.5.1 p.14). The table lets such
a hero activate; the rules core refused it, because its activation check had no exception for a destroyed host. Recorded
games keep their epoch, so the correction applies to new games only.

## What Changes

- From rules epoch 139 the core lets a joined hero whose host unit is destroyed activate on its own.
- Every caller of the core's activation pool passes the game's epoch; the Python binding requires it, so a forgotten
  caller fails loudly instead of answering with an old epoch.
- `CURRENT_RULES_EPOCH` becomes 139.

## Capabilities

### New Capabilities

### Modified Capabilities
- `rules/table-rules`: a lone hero activates in the core as at the table.

## Impact

The rules core (activation check, activation pool), the Python binding and its tools, the recorder's epoch stamp. Old
replays keep their epoch and replay unchanged.
