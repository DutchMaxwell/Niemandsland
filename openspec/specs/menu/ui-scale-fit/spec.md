# menu/ui-scale-fit Specification

## Purpose

Every menu page and sheet stays usable at every UI scale the player can choose (0.8 to 2.0): the chosen scale holds,
and a page that does not fit the window wraps its rows and is capped to the window and scrolls, so no control lies
outside the window. The menu clip audit (`test/menu_border_clip_test.gd`, `test/e2e/e2e_menu_border_clip_test.gd`)
checks it with an empty known-offender list. From the change `menu-pages-fit-ui-scale` (issue #5101).

## Requirements

### Requirement: The chosen UI scale holds on every menu page
Every menu page and sheet SHALL draw its text and controls at the UI scale the player chose (0.8
to 2.0). No page SHALL shrink its text, icons or controls below that scale to fit the window, beyond
the compact forms a living spec already defines below 800 px of window height (the table setup's
layout page and its opponent row, the save list, the lesson page).

#### Scenario: Settings at the largest UI scale in the smallest window
- **WHEN** the player sets the UI scale to 2.0 in a 1280 x 720 window and opens Settings
- **THEN** Settings' text has the same size as on the main menu at UI scale 2.0
- **AND** no text in Settings is drawn smaller to make the sheet fit

### Requirement: A page that does not fit scrolls inside the window
A menu page or sheet that needs more room than the window SHALL be capped to the window minus a
margin of at least 24 UI-scale units on every side and SHALL scroll inside. Every control of the page
SHALL be reachable by scrolling, and no control SHALL be cut at the window edge. A page that fits
SHALL not show a scroll bar and SHALL keep its place and size.

#### Scenario: The table setup at UI scale 2.0
- **WHEN** the player opens Start Battle at UI scale 2.0 in a 1920 x 1080 window
- **THEN** the whole table setup lies inside the window with a margin of at least 24 UI-scale units
- **AND** scrolling down reaches Create table, and no game system card or the table footprint ends past an edge

#### Scenario: Settings in the menu at UI scale 2.0
- **WHEN** the player opens Settings from the main menu at UI scale 2.0 in a 1920 x 1080 window
- **THEN** the Settings sheet lies inside the window and its page scrolls
- **AND** every dropdown and switch of the Graphics page can be seen whole and clicked

#### Scenario: Nothing moves where the page already fits
- **WHEN** the player opens Settings at UI scale 1.0 in a 1920 x 1080 window
- **THEN** the sheet has the size and layout it has today and shows no extra scroll bar

### Requirement: Two columns wrap to one when they no longer fit
A two-column layout SHALL put its second column under its first when the two columns' smallest
widths plus their gap do not fit the room they have. This covers Settings' page rail and page
(the rail becomes a row of page tabs above the page), a Settings row's title and control (the
control goes under its title), the table setup's options and preview columns, and the setup's game
system cards (they continue on a second line). The layouts SHALL go back to two columns when the
room returns.

#### Scenario: A Settings row at UI scale 2.0
- **WHEN** Settings shows the Graphics page at UI scale 2.0 in a 1280 x 720 window
- **THEN** each row shows its title and description first and its dropdown or switch under them, left-aligned
- **AND** at UI scale 1.0 in a 1920 x 1080 window the same row shows the control to the right of the title

#### Scenario: The game system cards at UI scale 1.5
- **WHEN** the table setup shows the five game system cards at UI scale 1.5 in a 1920 x 1080 window
- **THEN** the cards that do not fit on the first line continue on a second line inside the page

### Requirement: Settings at the table draws above the HUD's panels
When Settings is open at the table, its sheet SHALL draw above the HUD's panels (the Dice Roller,
the unit dock, the battle log). Outside the sheet the table and the HUD SHALL stay visible and
clickable, as today.

#### Scenario: The Dice Roller is open behind Settings
- **WHEN** the Dice Roller is open at the table at UI scale 1.5 and the player opens Settings
- **THEN** the Settings sheet covers the Dice Roller where they overlap, and its rows can be clicked there
- **AND** a click on the top bar outside the sheet still reaches the top bar

### Requirement: The menu clip audit covers the smallest window
The menu clip audit SHALL measure every menu page at UI scale 0.8, 1.0, 1.5 and 2.0 in a 1920 x
1080 window and in the smallest window (1280 x 720), and SHALL find no control whose drawn border
is cut by its container or the window.

#### Scenario: A page that runs off the window fails the audit
- **WHEN** a menu page has a control that ends past the window's right edge at UI scale 2.0 in a 1280 x 720 window
- **THEN** the menu clip audit fails and names the page, the control, the state, the UI scale, the window and the pixels over
