# Proposal

## Why

The layout preview's renders are cached for the session only. A reopened setup, or a pasted board code the player
saw before, shows the schematic again while the same table is rendered a second time. This is the last open ticket
(optional) of the former spec `docs/specs/setup-preview-render.md`; the rest is built.

## What Changes

- Renders are also kept on disk, so a layout rendered in an earlier session shows its render at once.
- The disk cache is capped (50 files) and a render made by an older render version is not used.

Out of scope: making the ruined town's board build faster (the board generator's own work), a render in the layout
editor or at the table.

## Capabilities

### New Capabilities

### Modified Capabilities
- `table-setup/layout-preview`: renders survive the session.

## Impact

The layout step's preview cache and the player's user data folder (a new preview cache folder). No save, network or
multiplayer effect.
