## ADDED Requirements

### Requirement: Renders survive the session
A render SHALL also be kept on disk in the user data folder, at most 50 files (the oldest dropped first); a layout
rendered in an earlier session SHALL show its render at once. A file written by another render version SHALL be
ignored.

#### Scenario: Reopened setup
- **WHEN** the player rendered a generated layout, quit the game, started it again and opened the same layout by its board code
- **THEN** the rail shows that layout's render at once, without a new build
