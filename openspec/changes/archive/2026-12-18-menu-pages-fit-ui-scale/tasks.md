# Tasks

Every page task ends with before / after stills of its page at UI scale 0.8, 1.5 and 2.0 (and 1.0,
to show nothing moved) in a 1920 x 1080 and a 1280 x 720 window, plus one short clip where the page
scrolls or wraps; the maintainer judges the look. Every task runs the menu clip audit and the suites
it touches headless with zero script errors.

## 1. Audit

- [x] 1.1 The menu clip audit measures at 1280 x 720 as well as 1920 x 1080; every finding and every
  known-offender line names its window, and the 1280 x 720 lines are added once. Depends on this
  change being merged; can run in parallel with 2.1 and 3.1. Proof: a self-test with a control past
  the right edge of a 1280 x 720 window fails with that window named, and two runs give the same set.

## 2. Fit module

- [x] 2.1 `MenuFit.wrap` and `MenuFit.cap` as in the design, with unit tests and no page wired.
  Depends on this change; parallel with 1.1 and 3.1. Proof: a test with two 600-unit columns in 900
  units of room is red before the module stacks them, and a box on the edge does not flip back.

## 3. Settings at the table

- [x] 3.1 Settings at the table draws above the HUD's panels; clicks outside its sheet still reach
  the HUD. Depends on this change; parallel with 1.1 and 2.1. Proof: an e2e test with the Dice
  Roller open under Settings at UI scale 1.5 is red on main (the Dice Roller is on top), and the top
  bar still takes a click outside the sheet; stills before / after and a clip of opening Settings
  over the open Dice Roller.

## 4. Settings sheet

- [x] 4.1 Settings' rows wrap (control under its title) and the sheet is capped and scrolls, in the
  menu and at the table. Depends on 1.1 and 2.1. Proof: the clip audit's known-offender list loses
  the Settings lines at UI scale 1.5 / 2.0 that the rows caused, none added.
- [x] 4.2 Settings' page rail becomes a row of page tabs above the page when rail and page do not
  fit. Depends on 4.1. Proof: the list loses the remaining Settings lines; a still per scale.

## 5. Table setup

- [x] 5.1 The table setup's game system cards flow onto a second line, its options and preview
  columns stack, and above UI scale 1.0 the page is capped and scrolls, for every step (system, who,
  layout); at UI scale 1.0 and below the layout page still fits 1280 x 720 without scrolling, in its
  compact form (the MODIFIED `table-setup/layout` and `table-setup/opponent` requirements). Depends on
  1.1 and 2.1; parallel with 4.x and 6.1. Proof: the list loses every setup line.

## 6. Other menu pages

- [x] 6.1 The lesson page, Play online, the help page and the main menu panel wrap and are capped
  and scroll; the lesson page as in the MODIFIED `menu/lesson-page` requirements, keeping its compact
  form below 800 px of window height. Depends on 1.1 and 2.1; parallel with 4.x and 5.1. Proof: the list loses every line
  of these pages.
- [x] 6.2 The Load page (the saved games sheet) wraps and is capped and scrolls: its sheet is capped to the window,
  a save's fact line takes a second line and the footer stacks where one line does not fit. Depends on 1.1 and 2.1;
  parallel with 5.1. Proof: the list loses every Load line (UI scale 2.0 in both windows).

## 7. Close-out

- [x] 7.1 The known-offender list is empty (the border clips leave with #5115, the pages with the
  tasks above), so the clip audit fails on any finding; tick these tasks and archive the change.
  Depends on all tasks above and on #5115. Proof: the clip audit green with an empty list and red
  with one planted clip, and the archived spec checked by the reviewer.
