## MODIFIED Requirements

### Requirement: Small windows and keys
At UI scale 1.0 and below the page SHALL fit 1280 x 720 without scrolling: below 800 px of window height the folded
rows are 38 px, the way cards drop their captions and the lower cards are 52 px. Above UI scale 1.0 this compact page
is capped to the window and scrolls. Tab walks the folded rows' "Change", the way cards (one stop; ← → choose), the tools, the
segments, "Deploy Objectives" and "Create table"; Enter creates; Esc goes to the first state, then the menu.

#### Scenario: Esc twice
- **WHEN** the layout page is open and the player presses Esc twice
- **THEN** the setup's first state shows after the first press and the menu after the second

#### Scenario: The smallest window at UI scale 1.0
- **WHEN** the layout page is open at UI scale 1.0 in a 1280 x 720 window
- **THEN** the whole page shows without a scroll bar, in its compact form

#### Scenario: The smallest window at UI scale 1.5
- **WHEN** the layout page is open at UI scale 1.5 in a 1280 x 720 window
- **THEN** the page is capped to the window, scrolls, and "Create table" is reached by scrolling
