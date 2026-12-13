# Delivery

Each item is one pull request. Items can run in parallel once their stated dependencies land.
For each change, show the failure on main first, run the affected chapter end to end and capture
the result on the table. Include an idle or wrong-action control. Keep scenario exports and text
edits separate. Keep each runtime diff under about 80 lines.

## 1. Independent controls and tests
- [ ] 1.1 Restore Continue. Check all steps, real Melee and Morale presses, early presses and missing presses.
- [ ] 1.2 Keep Classic exits and prompts in view. Test both scroll extremes at both sizes and verify no click-through.
- [ ] 1.3 Isolate tutorial entry and dialog tests. Compare cold and warm logs for overlapping windows and unfinished loads.

## 2. Practice data
- [ ] 2.1 Refresh the three full lists. Verify per-unit pricing, paid replacement, imports, campaign round trips and stripped text.
- [ ] 2.2 After 2.1, export Classic. Test all four large formations, spell preview, token change and non-caster refusal.
- [ ] 2.3 After 2.1, test both empty starts and the loaded practice army.
- [ ] 2.4 After 2.1, export First steps. Check Alpha and the ruler.
- [ ] 2.5 After 2.1, export Activate and move. Check undo and Rush distances.
- [ ] 2.6 After 2.1, export Shooting. Check the near target and obstructed shot.
- [ ] 2.7 After 2.1 and 1.1, export Melee. Check contact and separation.
- [ ] 2.8 After 2.1 and 1.1, export Morale. Check remaining wounds and recovery.
- [ ] 2.9 After 2.1, export Terrain. Check the forest and cover.
- [ ] 2.10 After 2.1, export Spellcasting. Check range and token spend.
- [ ] 2.11 After 2.1, export Mission objectives. Check marker order and control.
- [ ] 2.12 After 2.1, export the finale. Check both subsets, markers and opponent difficulty.
- [ ] 2.13 Explain the assisted finale in English. Verify the introduction and all three verdicts.

## 3. Progress
- [ ] 3.1 Record skips in Classic. Test the initial offer, individual skips, old assessment, exit and replay.
- [ ] 3.2 Record skips in Trial by Fire. Test a skipped first or last step, single-step finale, reload and replay.
- [ ] 3.3 After 3.1 and 3.2, display skips. Check counts, next lesson, prior unlocks and independent resets.
- [ ] 3.4 After all preceding items, verify both routes from the menu, a four-round finale and unchanged autosave slots. Archive this change.
