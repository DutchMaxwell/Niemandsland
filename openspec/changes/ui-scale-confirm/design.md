# Design

## Context

`GraphicsSettings.apply_ui_scale` sets the root viewport's `content_scale_factor` and saves. The slider in the
Settings window (`lighting_panel.gd`) called it on every value change.

## Decisions

- One small HUD module owns the flow (preview, question, apply, keep card, countdown, revert); the Settings window
  only builds the slider row and forwards slider values, the buttons and Escape to it. The window does not grow by
  the logic.
- The ghost is the real new layout, not a scaled screenshot (a screenshot scaled about a corner puts corner-anchored
  panels in the wrong place). To make it: a still of the current frame covers the screen on a top canvas layer; the
  root's content scale is set to the slider's value for one frame, so every control lays out as it will; a
  transparent SubViewport the size of the window has the UI's canvases (the root canvas and every canvas layer but
  the cover's) attached and the root's new final transform as its global canvas transform, so it draws that frame's UI
  without the board; its image is read back, the content scale goes back, and the cover goes away once the old
  layout is drawn again. The player sees the cover (the frozen last frame) for those two frames, never the new
  scale. Proved on a probe: at 2.0 a bottom-right panel sits in the bottom-right corner of the ghost at twice its size.
  The ghost is remade when the slider value changes, at most every 150 ms; it is drawn on its own canvas layer above
  the UI, mouse input ignored.
- Rejected: a duplicate of the HUD in a SubViewport (duplicated scripts and signals of the table's UI run their own
  logic); a scaled still (wrong places, scaled board).
- Apply saves at once (the issue's acceptance); a revert saves the previous value again.
- The keep card sits centred on its own top layer, so it stays reachable at any scale.

## Risks / Trade-offs

- Each remake lays the whole UI out twice and freezes the screen for two frames (measured about 80 ms on a probe);
  the 150 ms throttle bounds it. Controls that react to a viewport resize see two resizes per remake. Opacity and fade
  are tuned on stills. Two-way door, blast radius small (one Settings row, one saved value in the existing format).
