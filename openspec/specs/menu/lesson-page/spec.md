# menu/lesson-page Specification

## Purpose

"Learn to play" in the main menu opens one page for both lesson tracks, the classic tutorial and Trial by Fire, from
which the player continues a track or launches any lesson. Converted from the former spec
`docs/specs/menu-save-list-and-lesson-page.md`, part B.

## Requirements

### Requirement: A page, not a window
"Learn to play" SHALL open a page in place of the menu's list: the backdrop stays; the list, the footer links, the
news card and the scene caption go; the wordmark stands small (28 px, with a 250 px signature rule) top left; the
version line stays bottom left. The left column (470 px, from y = 150) SHALL show the way back "‹ Main menu" with an
Esc cap, the eyebrow "LEARN TO PLAY" and the title "Find your starting point." (44 px, weight 500).

#### Scenario: Opening the page
- **WHEN** the player presses "Learn to play"
- **THEN** the menu's list gives way to the page titled "Find your starting point."

### Requirement: Track cards
The left column SHALL hold two track cards, each with eyebrow, title (24 px, weight 500), caption, a 4 px progress
bar, a mono line "<done> / <total> LESSONS" with "NEXT: <TITLE OF THE NEXT LESSON>" at its right, and a full-width
button reading "Start" when nothing is done, "Continue with lesson <n>" otherwise, and "All lessons done - pick one to
replay" (disabled) when all are done.

#### Scenario: Continue a track
- **WHEN** lessons 1 to 3 of the classic tutorial are done
- **THEN** its card reads "3 / 11 LESSONS" and its button "Continue with lesson 4"

### Requirement: The classic tutorial card
The first card SHALL read "CLASSIC TUTORIAL" (muted), "Learn the controls", "Camera, miniatures and tools, on a
prepared table."; its button SHALL resume the tutorial at its first open lesson.

#### Scenario: Start the tutorial
- **WHEN** no classic lesson is done and the player presses "Start"
- **THEN** the tutorial starts at its first lesson

### Requirement: The Trial by Fire card
The second card SHALL read "TRIAL BY FIRE · IN DEVELOPMENT" (accent), "Short practice scenarios", "Eleven short
lessons — play them in any order, replay any time."; its button SHALL launch the first lesson that is not done and
can be played.

#### Scenario: Continue Trial by Fire
- **WHEN** Trial by Fire lessons 1 and 2 are done and the player presses its button
- **THEN** lesson 3 starts

### Requirement: The selected track
Exactly one track SHALL be selected: gold rim, gold corner brackets, "NEXT: ..." in gold, its button gold with an
Enter cap. On opening, Trial by Fire SHALL be selected when any of its lessons is done or the page opens on the
return from a lesson, else the classic tutorial. A click on a card, or focus on its button, selects it.

#### Scenario: Return from a lesson
- **WHEN** the player returns to the menu from a Trial by Fire lesson
- **THEN** the lesson page is open with Trial by Fire selected

### Requirement: The lesson grid
The right panel (from x = 640 to 64 px before the right edge; under the left column where the two do not fit side
by side, and the page then scrolls as one, `menu/ui-scale-fit`) SHALL show the selected track's name as eyebrow, "Pick
a lesson" (22 px) and "Everything stays replayable" (15 px muted), then the track's lessons as cards, 150 px high,
12 px apart. A click on a card SHALL launch that lesson.

#### Scenario: Launch any lesson
- **WHEN** the player clicks the card "09" of Trial by Fire
- **THEN** that lesson's scenario starts, whatever the progress of the others

### Requirement: What a lesson card shows
A card SHALL show its position ("01" to "11", mono 14 px), lesson title (19 px, weight 500)
and one-line goal (15 px muted, omitted for Classic). The next lesson SHALL have a gold rim
and lighter fill. The state line SHALL show "Done · replay" with an OK-colour tick for completed
lessons, "Skipped · replay" for skips, gold "Next lesson" for the next untouched lesson and
nothing otherwise. Skips SHALL earn neither a tick nor completion credit.

#### Scenario: A done lesson
- **WHEN** a lesson is done
- **THEN** its card shows the tick and "Done · replay"

#### Scenario: Replay a skipped lesson
- **WHEN** the player opens a skipped lesson and completes it without skipping
- **THEN** its card changes from "Skipped · replay" to "Done · replay" and the completed total increases by one

### Requirement: Unavailable lessons and the finale
A lesson without a bundled scenario SHALL be disabled with the tag "Coming soon". The last Trial by Fire card SHALL
span two columns, read "11 · FINALE", carry the gold wash from the left and the tag "Finale".

#### Scenario: The finale
- **WHEN** Trial by Fire is the selected track
- **THEN** its last card spans two columns and reads "11 · FINALE"

### Requirement: Reset the tutorial
While the classic track is selected, "Reset tutorial progress" (danger text button, right aligned) SHALL stand under
the cards; it clears the classic tutorial's progress and the page redraws. It is the page's only write; the page uses
no network and changes no save.

#### Scenario: Reset
- **WHEN** the player presses "Reset tutorial progress"
- **THEN** the classic card reads "0 / 11 LESSONS" and its button "Start"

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

### Requirement: Keyboard and controller
Focus SHALL move in this order: the way back, the two track buttons, the cards row by row (arrow keys move inside the
grid), then the reset link. Enter SHALL launch; Esc SHALL return to the menu with focus on "Learn to play".

#### Scenario: Esc on the page
- **WHEN** the lesson page is open and the player presses Esc
- **THEN** the menu's list is back with focus on "Learn to play"
