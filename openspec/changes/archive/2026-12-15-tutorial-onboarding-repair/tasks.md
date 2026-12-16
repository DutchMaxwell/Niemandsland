# Delivery

Each item is one pull request. Items can run in parallel once their stated dependencies land.
For each change, show the failure on main first, run the affected chapter end to end and capture
the result on the table. Include an idle or wrong-action control. Keep scenario exports and text
edits separate. Keep each runtime diff under about 80 lines.

## 1. Independent controls and tests
- [x] 1.1 Restore Continue. Check all steps, real Melee and Morale presses, early presses and missing presses.
- [x] 1.2 Keep Classic exits and prompts in view. Test both scroll extremes at both sizes and verify no click-through.
- [x] 1.3 Isolate tutorial entry and dialog tests. Compare cold and warm logs for overlapping windows and unfinished loads.

## 2. Practice data
- [x] 2.1 Refresh the three full lists. Verify per-unit pricing, paid replacement, imports, campaign round trips and stripped text.
- [x] 2.2 After 2.1, export Classic. Test all four large formations, spell preview, token change and non-caster refusal.
- [x] 2.3 After 2.1, test both empty starts and the loaded practice army.
- [x] 2.4 After 2.1, export First steps. Check Alpha and the ruler.
- [x] 2.5 After 2.1, export Activate and move. Check undo and Rush distances.
- [x] 2.6 After 2.1, export Shooting. Check the near target and obstructed shot.
- [x] 2.7 After 2.1 and 1.1, export Melee. Check contact and separation.
- [x] 2.8 After 2.1 and 1.1, export Morale. Check remaining wounds and recovery.
- [x] 2.9 After 2.1, export Terrain. Check the forest and cover.
- [x] 2.10 After 2.1, export Spellcasting. Check range and token spend.
- [x] 2.11 After 2.1, export Mission objectives. Check marker order and control.
- [x] 2.12 After 2.1, export the finale. Check both subsets, markers and opponent difficulty.
- [x] 2.13 Explain the assisted finale in English. Verify the introduction and all three verdicts.

## 3. Progress
- [x] 3.1 Record skips in Classic. Test the initial offer, individual skips, old assessment, exit and replay.
- [x] 3.2 Record skips in Trial by Fire. Test a skipped first or last step, single-step finale, reload and replay.
- [x] 3.3 After 3.1 and 3.2, display skips. Check counts, next lesson, prior unlocks and independent resets.
- [x] 3.4 After all preceding items, verify both routes from the menu, a four-round finale and unchanged autosave slots. Archive this change.
