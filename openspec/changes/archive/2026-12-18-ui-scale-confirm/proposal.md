# Proposal

## Why

The UI Scale slider in Settings applies the new scale on every value change. The panel that holds the slider
rescales while the player drags, so the slider moves away under the cursor, and the player never decides whether
they want the new size. A large scale can also push controls out of reach with no way back.

## What Changes

- Moving the UI Scale slider no longer changes the live UI. A semi-transparent ghost of the new state fades in over the
  live UI and follows the slider: the UI laid out at the new scale (every panel where it will really sit, text at the
  new size), over the board, which is not scaled.
- An inline question under the slider ("Apply UI scale 1.25x?", Apply / Cancel) settles the change. Apply sets and
  saves the scale; Cancel or Escape fades the ghost out, puts the slider back and saves nothing.
- After Apply a "Keep this scale?" card counts down 10 s and reverts to the previous scale by itself unless the
  player keeps it (the operating-system pattern for screen resolution).
- Keyboard and controller input on the slider behave like dragging.

Out of scope: the Settings window's frame and border clipping, other sliders, the start menu's own settings.

## Capabilities

### New Capabilities
- `menu/ui-scale`: how the UI scale is previewed, confirmed and kept.

### Modified Capabilities

## Impact

The Settings window's Display page and the saved `graphics/ui_scale` value (unchanged format). No save-game, network
or multiplayer effect.
