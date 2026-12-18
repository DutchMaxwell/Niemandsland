# menu/ui-scale Specification

## Purpose

Previewing and confirming UI scale changes in Settings: dragging the UI scale slider shows a translucent layout ghost
over the live UI without shifting controls underfoot, and applying a new scale requires confirmation before a 10 s
countdown reverts it.

## Requirements

### Requirement: The UI scale is previewed before it applies
Moving the UI Scale slider (by mouse, keyboard or controller) SHALL NOT change the live UI scale or the saved
value. While the slider's value differs from the live scale, an inline question under the slider SHALL offer Apply
and Cancel, and a semi-transparent ghost of the new state SHALL fade in over the live UI (about 0.4 s to about half
opacity), follow the slider and let input pass through.

#### Scenario: Dragging the slider
- **WHEN** the player drags the UI Scale slider from 1.0x to 2.0x
- **THEN** the live UI keeps scale 1.0x, the saved value stays 1.0 and the question reads "Apply UI scale 2.00x?"

#### Scenario: Cancel
- **WHEN** the player presses Cancel or Escape while the question shows
- **THEN** the ghost fades out, the slider returns to the live scale and nothing is saved

### Requirement: The ghost shows the new layout
The ghost SHALL show the UI laid out at the slider's scale: every panel where it will sit at that scale, anchored to
its corner or edge, and text at that size. It SHALL NOT show the board, which keeps its size, and making it SHALL NOT
show a flicker of the new scale on screen.

#### Scenario: A corner panel at 2.0x
- **WHEN** the player drags the UI Scale slider from 1.0x to 2.0x
- **THEN** the ghost shows the bottom-right dice window in the bottom-right corner at twice its size, and the board behind it unchanged

### Requirement: An applied UI scale is kept only when confirmed
Apply SHALL set and save the slider's scale and then show a "Keep this scale?" card with Keep and Revert and a
10 s countdown. Keep SHALL end the card; Revert, Escape or the end of the countdown SHALL set and save the previous
scale again and put the slider back.

#### Scenario: The countdown runs out
- **WHEN** the player applies 2.0x and does not answer the card for 10 s
- **THEN** the UI returns to the previous scale, that scale is saved again and the slider shows it

#### Scenario: Keep
- **WHEN** the player applies 1.25x and presses Keep
- **THEN** the card closes and the UI stays at 1.25x, saved
