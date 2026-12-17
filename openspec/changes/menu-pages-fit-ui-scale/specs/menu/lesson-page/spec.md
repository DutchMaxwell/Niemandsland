## MODIFIED Requirements

### Requirement: The lesson grid
The right panel (from x = 640 to 64 px before the right edge; under the left column where the two do not fit side
by side, and the page then scrolls as one, `menu/ui-scale-fit`) SHALL show the selected track's name as eyebrow, "Pick
a lesson" (22 px) and "Everything stays replayable" (15 px muted), then the track's lessons as cards, 150 px high,
12 px apart. A click on a card SHALL launch that lesson.

#### Scenario: Launch any lesson
- **WHEN** the player clicks the card "09" of Trial by Fire
- **THEN** that lesson's scenario starts, whatever the progress of the others

### Requirement: The page fits small windows
The page SHALL never grow past the window: below 800 px of window height the track captions hide and the card padding
is 14; the left column and the grid each scroll with the focus. The grid SHALL have four columns from 1,150 px of
panel width, three from 860, two from the width of two cards, one below (1280 x 720 at UI scale 1.0: two; the
finale spans two wherever there are two or more).

#### Scenario: 1280 x 720
- **WHEN** the window is 1280 x 720 and the UI scale is 1.0
- **THEN** the grid shows two columns and nothing reaches past the window

#### Scenario: 1280 x 720 at UI scale 2.0
- **WHEN** the window is 1280 x 720 and the UI scale is 2.0
- **THEN** the lesson grid stands under the track cards, and nothing reaches past the window
