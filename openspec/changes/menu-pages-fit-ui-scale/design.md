# Design

## Terms

Checked against `docs/glossary.md`; this change adds three terms there.

- **UI scale**: the factor the player sets in Settings > Display (0.8 to 2.0). It multiplies every
  menu and HUD size; one UI-scale unit is one pixel at UI scale 1.0 in a 1920 x 1080 window.
- **sheet**: a framed overlay that holds menu pages, such as Settings (sheet 05 of the menu mockup);
  in the menu it is modal over a scrim, at the table it is see-through.
- **menu page**: one screen of the main menu: the main menu itself, a route (Learn, Help, ...), the
  lesson page, Play online, Load, the table setup with its steps, Credits and Quit.

## How a page fits

Today every page sizes itself from its content's smallest size. Settings already caps its sheet to
the window (`window - 128` by `window - 120` in UI-scale units), but its rows refuse to be narrower
than title plus a 470 px control slot, so the sheet grows past the cap; the table setup's columns
and its row of five game system cards do the same. A larger UI scale shrinks the window in UI-scale
units (1920 x 1080 at UI scale 2.0 is 960 x 540), so the smallest sizes no longer fit.

Two rules make every page fit without shrinking anything:

1. **Wrap before overflow.** A two-column layout compares its columns' smallest widths plus the gap
   with the room it has, and stacks the columns when they do not fit. The comparison uses the
   side-by-side need, whatever the current orientation, so a layout cannot flip back and forth.
   Breakpoints are therefore not fixed numbers but follow the content: at UI scale 1.0 in a
   1920 x 1080 window every layout stays side by side as today. The setup's game system cards move
   to a flow container, so a card that does not fit continues on the next line.
2. **Cap and scroll.** What still does not fit after wrapping is capped to the window minus the
   window margin (at least 24 UI-scale units per side; Settings keeps its larger 64 / 60) and scrolls
   vertically inside its existing scroll container. No page scrolls sideways.

**The small-window compact forms stay.** Four living specs already define a compact form below
800 px of window height: the table setup's layout page (folded rows 38, way cards without captions,
lower cards 52; `table-setup/layout`, "Small windows and keys"), its opponent row (row 04 names the
opponent, the summary does not; `table-setup/opponent`, "The opponent row"), the save list (rows 78,
picture 120 x 62, name 19; `menu/save-list`) and the lesson page (captions hidden, card padding 14;
`menu/lesson-page`, "The page fits small windows"). They follow the window, not the UI scale, and
remain the only sizes below the chosen scale; this change keeps every one of them.

Where a page task changes a living layout promise, this change carries a MODIFIED delta:
- `table-setup/layout`: "Small windows and keys" (without scrolling at UI scale 1.0 and below; above,
  the compact page is capped and scrolls) and "The ways" (way cards continue on the next line).
- `table-setup/opponent`: "The who page" (its three cards continue on the next line).
- `menu/lesson-page`: "The lesson grid" (the right panel goes under the left column) and "The page
  fits small windows" (a one-column grid, and the stacked page scrolls as one).
The save list and the opponent row do not change.

Settings' page rail becomes a row of page tabs above the page when rail and page do not fit side by
side; the tabs keep their icons and names and the row scrolls sideways if it must (the one
sideways scroll, for tabs only). A Settings row puts its control under its title, left-aligned.

## Module structure

- `scripts/hud/menu_fit.gd` (`MenuFit`, new): the whole rule set behind two calls,
  `MenuFit.wrap(box)` (stack a two-column box when its columns do not fit; listens to its own
  resize) and `MenuFit.cap(sheet, window_margin)` (keep a sheet inside the window; listens to the
  viewport's size and the UI scale). Pages only call these; no page computes breakpoints itself.
- `scripts/lighting_panel.gd`, `scripts/table_size_dialog.gd`, the lesson page, Play online and the
  help route call `MenuFit` where they build their layouts; their mockup values stay where they are.
- Settings at the table moves from canvas layer 0 (under the HUD, layer 1) to layer 88: above the
  HUD and the deployment hand-over panel (85), under the prompt cards (90), so a confirm question still comes on
  top. Its root already lets clicks through outside the sheet at the table; that stays.
- The menu clip audit (`test/support/menu_border_clip.gd`) gains the smallest window (1280 x 720)
  next to 1920 x 1080; a finding names its window. The known-offender list gets the window in every
  line and the 1280 x 720 lines once, in task 1.1, as a new measurement, not as new defects. From then
  on it may only shrink, and the last task leaves it without whole-page entries.

## Risks

- **A layout that wraps at 1.0 by accident** changes the mockup look. Guard: the clip audit and the
  existing layout tests at 1920 x 1080 / 1.0, plus before / after stills at 1.0 in every page PR.
- **Flip-flopping between one and two columns** when the side-by-side need sits on the edge. Guard:
  the need is measured independently of the current orientation, with a unit test at the edge.
- **Settings over the HUD at the table** hides HUD panels under the sheet while it is open. That is
  the intent; the top bar and the game menu column stay clickable outside the sheet. An e2e test
  checks both.
- **Scrolling a capped page by keyboard or pad**: focus moves must scroll the focused control into
  view. The existing scroll containers already follow focus; each page PR checks it in its clip.

## Merge risk

- 1.1 (audit at the smallest window): two-way door, small (tests and a data list only).
- 2.1 (`MenuFit`): two-way door, small (new module, nothing wired).
- 3.1 (Settings above the HUD's panels): two-way door, medium (draw order and clicks at the table).
- 4.1, 4.2, 5.1, 6.1 (one menu page each): two-way door, small to medium (one page's layout each).
- 7.1 (close-out and archive): two-way door, small.
