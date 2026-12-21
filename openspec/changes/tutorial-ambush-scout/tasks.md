# Delivery after approval

Each checkbox is one pull request against main, up to about 120 production lines.
Start each with a failing test on main. Keep the four examples in the design independent.
An export check includes both current army books, paid options, costs, unit sizes, coherency,
markers and save reload. A playthrough includes a real placement, a rejected attempt, retry,
round-end marker evidence, a battle log and stills of the decision and result.

## 1. Shared practice support

- [x] 1.1 Observe placement turn, unit and result through the rules core. No dependency, parallel with exports. Prove reversed first side, alternating offers, no duplicate and no credit on a warned landing. (done: #4967)
- [x] 1.2 Observe arrival round and scoring result. No dependency, parallel with 1.1. Prove that a marker held before a turn cannot masquerade as a new seizure. (done: #4969)
- [x] 1.3 Restore a practice decision for retry. Depends on 1.1, parallel with 1.2. Prove another attempt is possible after a warning or ordinary deployment, with no duplicate unit or change to a regular save. (done: #4995)

## 2. Grimdark Future

- [ ] 2.1 Export the Ambush table. Independent, parallel with 2.4 and 3.1. Pass the export check and verify both purchased Ambush grants after loading.
- [ ] 2.2 Write the English Ambush steps. Depends on 2.1, parallel with 2.5. Prove the named unit, wait option, retry and scoring explanation appear in order.
- [ ] 2.3 Connect the Ambush runner checks. Depends on 1.1–1.3, 2.2 and the exact-boundary warning correction. Parallel with 3.3. Pass the playthrough, including a deferred offer, an enemy Scout, no early seizure or contest, and both later scoring outcomes.
- [ ] 2.4 Export the Scout table. Independent, parallel with 2.1 and 3.4. Pass the export check and verify the opposing Scout grant after loading.
- [ ] 2.5 Write the English Scout steps. Depends on 2.4, parallel with 2.2. Prove the deployment sequence, whole formation and opposing Scout cue are visible.
- [ ] 2.6 Connect the Scout runner checks. Depends on 1.1–1.3 and 2.5, parallel with 3.6. Pass the playthrough and both boundary checks, including the trailing base, enemy exception and first scoring opportunity.

## 3. Age of Fantasy

- [x] 3.1 Export the Ambush table. Independent, parallel with 2.1 and 3.4. Pass the export check and verify both native Ambush units under the selected system. (done: #4968)
- [ ] 3.2 Write the English Ambush steps. Depends on 3.1, parallel with 3.5. Prove the local unit names, wait option, retry and scoring explanation appear in order.
- [ ] 3.3 Connect the Ambush runner checks. Depends on 1.1–1.3, 3.2 and the exact-boundary warning correction. Parallel with 2.3. Pass the playthrough, including a deferred offer, an enemy Scout, no early seizure or contest, and both later scoring outcomes.
- [ ] 3.4 Export the Scout table. Independent, parallel with 2.4 and 3.1. Pass the export check and verify both native Scouts under the selected system.
- [ ] 3.5 Write the English Scout steps. Depends on 3.4, parallel with 3.2. Prove the deployment sequence, whole formation and opposing Scout cue are visible.
- [ ] 3.6 Connect the Scout runner checks. Depends on 1.1–1.3 and 3.5, parallel with 2.6. Pass the playthrough and both boundary checks, including the trailing base, enemy exception and first scoring opportunity.

## 4. Access and progress

- [x] 4.1 Track each optional result separately. Independent, parallel with exports. Load old progress, skip, leave, complete and replay in both systems. Verify the numbered tracks and ordinary settings stay unchanged. (done: #4961)
- [ ] 4.2 Expose the four choices. Depends on 2.3, 2.6, 3.3, 3.6 and 4.1, runs last. Launch each table from the menu, return by keyboard and pointer and capture both specified window sizes with the finale and primary action unchanged.
