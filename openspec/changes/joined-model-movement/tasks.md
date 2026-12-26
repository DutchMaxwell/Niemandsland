# Tasks

Each numbered task is one pull request to main, at most about 120 production lines. Name this change
and the task number. Only the last pull request ticks all ten and archives the change. Start every proof
with a failing test on main. Repeat it with the Hero and squad exchanging rules in both games. Demonstrate
the fix, the battle log for each applied rule and unchanged earlier replay bytes. Include a plain unit,
Firefight, Skirmish and Regiments as unchanged controls. Confirm the relevant open readings in the
[design](design.md) before building those cases. Keep both epochs pending until their work is complete.

## 1. Ordinary moves and charges at rules epoch 248

- [ ] 1.1 Resolve personal allowances in activation and simulation. Reuse the model allowance calculation
  for Speed Debuff where available. Depends on this proposal being merged. Start first, in sequence.
  Prove the Fast and Slow swap, item Slow, Swift, Agile, Scurry, enhancements and Grounded Speed with a
  majority and a tie. Check an aura, a lost bearer and a surviving Hero at the table.
- [ ] 1.2 Use each model's trail and available contact in movement, simulation and the action menu. Carry
  the Versatile Reach choice through the last snap and check the whole unit's cap and coherency.
  Depends on 1.1, in sequence. Prove a 13-inch charge with only one legal contact, refusal when only the
  plain base has that path, and the quarter-inch correction at the terrain limit. Compare declaration,
  close-in and final positions.
- [ ] 1.3 Use the same remaining distance in the range controller, movement ledger, group drag, trim and
  charge advice. Depends on 1.2, parallel with 1.4. Show the fast model picked up twice, undo, redo
  and reconnect. Compare the 5-inch personal ring, 4-inch shared limit and accepted drop on both seats.
- [ ] 1.4 Check Flying, Traversal and Strider per base on every actual leg in the move step and gate.
  Depends on 1.2, parallel with 1.3. Prove passage through a unit, a blocked wall, a late Difficult
  crossing in both processing orders and the trigger, size and timing of a Dangerous test on a bent
  route. Check a correction that removes the exposure.
- [ ] 1.5 Feed route checks into the table's trim and computer destinations. Depends on 1.3 and 1.4,
  in sequence. Compare the legal path up to a blocker, the drop and the computer's accepted route from
  identical proposals. Include a rejected final pose, a stationary neighbour and replay at 247 and 248.

## 2. Extra moves and placements at rules epoch 249

- [ ] 2.1 Give only eligible bases the activation move in the unit, simulation and table. Depends on 1.5,
  in sequence. Share eligibility and the roll with the separate Hold timing change without opening Hold
  early. Prove all five names, mixed distances, a fixed non-bearer, decline, a retry with one roll, and
  no repeat use. Compare 248 and 249, then check Hold and Shaken at the independent timing boundary.
- [ ] 2.2 Restrict deployment and the Vanguard preview to eligible bases. Depends on 2.1, parallel with
  2.3. Drag a mixed unit before play. Prove the fixed neighbour, the 9-inch range, enemy clearance on and
  just beyond the boundary, and refusal of a broken chain. Check the computer's setup too.
- [ ] 2.3 Resolve Teleport and Ethereal per mover in simulation and activation. Depends on 2.1, parallel
  with 2.2. Prove personal origins, action ranges, one use, a blocked base, a later placement after a walk
  and the 6-inch cost only for the successful Ethereal mover. Check remaining charge distance.
- [ ] 2.4 Use those answers for landing previews and decisions on both seats and in automatic play.
  Depends on 2.3, parallel with 2.2. Cancel on the guest, retry elsewhere, interrupt the connection and
  return. Compare fixed bases, positions, action, cost and uses on both tables with the accepted result.
- [ ] 2.5 Resolve Hit & Run and Hit & Run Shooter by surviving bearer in simulation, automatic play and
  the table. Depends on 2.2 and 2.4, last in sequence. Prove a missed volley, a later melee, an unused
  neighbour, a lost bearer and a fresh round. Compare movement flags, Hold benefits, charge effects and
  the log. Replay across both boundaries and verify the archived requirements.
