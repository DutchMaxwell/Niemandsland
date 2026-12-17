# Design

## Context

`GraphicsSettings.apply_ui_scale` sets the root viewport's `content_scale_factor` and saves. The slider in the
Settings window (`lighting_panel.gd`) called it on every value change.

## Decisions

- One small HUD module owns the flow (preview, question, apply, keep card, countdown, revert); the Settings window
  only builds the slider row and forwards slider values, the buttons and Escape to it. The window does not grow by
  the logic.
- The ghost is a still of the current frame, taken when a preview starts, drawn on its own canvas layer above the
  UI, scaled about the top-left corner by new scale / live scale (the UI scales about that corner), mouse input
  ignored. A still costs one frame read; a second rendered copy of the UI would cost a viewport and duplicated
  nodes. The still also scales the board behind the UI; the ghost is a size preview, not a render.
- Apply saves at once (the issue's acceptance); a revert saves the previous value again.
- The keep card sits centred on its own top layer, so it stays reachable at any scale.

## Risks / Trade-offs

- A ghost of the whole screen, board included, may read busier than a UI-only ghost; opacity and fade are tuned on
  stills. Two-way door, blast radius small (one Settings row, one saved value in the existing format).
