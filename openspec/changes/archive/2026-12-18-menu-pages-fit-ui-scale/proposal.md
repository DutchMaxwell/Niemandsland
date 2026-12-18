# Menu pages fit the window at every UI scale

## Why

At a larger UI scale whole menu pages run off the window: at UI scale 2.0 the table setup's game
system cards and table footprint end past the right edge, Settings' controls lie outside the
window, and the lesson page, Play online and the help page are cut. The menu clip audit's
known-offender list on main has 528 entries in a 1920 x 1080 window; the open fix for the border
clips (#5115) removes 264 of them, and the other 264 are whole pages that do not fit (issue
#5101): the lesson page, Play online and the main menu panel 79, the help page 19, Settings in the
menu 83 and at the table 11, the table setup 72. A player who needs large text cannot reach
those controls at all. At the table, the Dice Roller also covers Settings at UI scale 1.5,
because Settings draws under the HUD.

## What changes

Add the `menu/ui-scale-fit` capability:

- The chosen UI scale holds everywhere: no page shrinks its text or controls to fit.
- A menu page or sheet that does not fit is capped to the window minus a margin and scrolls
  inside, so every control can be reached and none is cut at the window edge.
- A two-column layout (Settings' page rail and page, a Settings row's title and control, the
  table setup's options and preview, the system cards row) wraps to one column when its columns
  no longer fit side by side.
- Settings at the table draws above the HUD's panels; outside its sheet the HUD stays clickable.
- The menu clip audit also measures at the smallest window (1280 x 720), and its known-offender
  list ends with no whole-page overflow.

## Out of scope

The UI scale range (0.8 to 2.0), the smallest window size and the compact forms living specs define
below 800 px of window height (the table setup's layout page and opponent row, the save list, the
lesson page) stay as they are. No new look: at UI
scale 1.0 in a 1920 x 1080 window the pages keep the house style and the sheet 05 / setup mockups as
today; only the few controls cut there today move. In-game panels other than Settings (unit dock,
battle log, action strip) and the tutorial lessons are not reworked here. Previewing and confirming
a new UI scale belongs to the change `ui-scale-confirm`. No rules, save data or multiplayer change.

## Capabilities

- Modified: `table-setup/layout` ("Small windows and keys": without scrolling at UI scale 1.0 and
  below, above it the capped page scrolls; "The ways": cards continue on the next line),
  `table-setup/opponent` ("The who page": cards continue on the next line) and `menu/lesson-page`
  ("The lesson grid" and "The page fits small windows": the grid goes under the left column, down to
  one column).
- New: `menu/ui-scale-fit`. It sits next to `menu/ui-scale` of the open change `ui-scale-confirm`
  (how a new UI scale is previewed and confirmed); this change is about every page fitting at the
  scale once it is set.
