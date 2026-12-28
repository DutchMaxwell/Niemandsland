# Tasks

Each numbered task is one pull request to main, at most about 120 production lines. Name this change
and the task number. Only the last pull request ticks all ten and archives the change. Start every proof
with a failing test on main. Repeat it with the Hero and squad exchanging rules in both games. Demonstrate
the fix, the battle log for each applied rule and unchanged earlier replay bytes.
Keep Firefight, Skirmish and Regiments unchanged. Use plain units as controls and prove the separate
plain close-in correction in 1.4. Cover each printed name in the [design](design.md). Leave the constants pending for release.

## 1. Ordinary moves and charges at rules epoch 248 (`PENDING_EPOCH_JOINED_MOVEMENT`)

- [ ] 1.1 Resolve personal allowances in activation and simulation. Reuse the model allowance calculation
  for Speed Debuff where available. Depends on this proposal being merged. Start first, in sequence.
  Prove the Fast and Slow swap, item Slow, Swift, Agile, Scurry, Lustbound, enhancements and Grounded Speed with a
  majority and a tie. Check Musician on both sides of the join, an aura, a lost bearer and a surviving Hero at the table.
- [ ] 1.2 Use each model's trail and available contact in movement, simulation and the action menu. Carry
  the Versatile Reach choice through the last snap and check the whole unit's cap and coherency.
  Depends on 1.1, in sequence. Prove a 13-inch charge with only one legal contact, refusal when only the
  plain base has that path, and the quarter-inch correction at the terrain limit. Compare declaration,
  close-in and final positions. Check Highborn and Royal Legion with and without their enhancements.
- [ ] 1.3 Use the same remaining distance in the range controller, movement ledger, group drag, trim and
  charge advice. Depends on 1.2, parallel with 1.4. Show the fast model picked up twice, undo, redo
  and reconnect. Compare the 5-inch personal ring, 4-inch shared limit and accepted drop on both seats.
  Before epoch 248 is switched on, a cast sends the row of a joined Hero who stood still as well:
  `_cast_placed` in `scripts/solo/core_activation.gd` leaves him out, so the rules core judges the squad alone.
  Prove it with a flying squad, a plain Hero who stands and an enemy's lent Difficult Terrain rule: the full
  and the shortened placement get the same 6-inch limit, and a unit that stood still stays a Hold.
- [ ] 1.4 Check Flying, Traversal and Strider per base on every actual leg in the move step and gate.
  Depends on 1.2, parallel with 1.3. Prove passage through a unit, a blocked wall, a late Difficult
  crossing in both processing orders and the trigger, size and timing of a Dangerous test on a bent
  route. Compare a stationary model inside with its first step. Include a flyer lost to a plain Hero's
  test, a fresh move with its own limit and a correction that removes the exposure.
  At the same boundary correct plain close-in across units. At main revision a236e3d73e,
  `core/nml-core/src/mv/close_in.rs:99,122,189` passes every intervening disc to
  `core/nml-core/src/mv/close_route.rs:97–104`, which rejects the crossing before checking Flying.
  `core/nml-core/src/mv/step.rs:2134–2139` supplies no Traversal permission here.
  First show a failing close-in with an unjoined flyer, a 3-inch budget, a clear touching spot
  3 inches straight ahead and a friendly unit centred halfway across the only affordable route.
  Use 1-inch diameter bases. Require contact, repeat with Traversal, refuse a walker and forbid
  landing on the friend in every case. Preserve the old result below this boundary.
  The charge diagnostics of the Python module (`charge_illegal_matrix` and `charge_move` in
  `core/nml-core-py/src/lib.rs`) still hand over the squad's gap and distance at 248. No game reads
  them. Bring them to the members' own before a tool relies on them at that boundary.
- [ ] 1.5 Feed route checks into the table's trim and computer destinations. Depends on 1.3 and 1.4,
  in sequence. Compare the legal path up to a blocker, the drop and the computer's accepted route from
  identical proposals. Include a rejected final pose, a stationary neighbour and replay at 247 and 248.

## 2. Extra moves and placements at rules epoch 249 (`PENDING_EPOCH_JOINED_EXTRA_MOVES`)

- [ ] 2.1 Give only eligible bases the activation move in the unit, simulation and table. Depends on 1.5,
  in sequence. The inches extend the bearer's own distance as they do for a plain unit. Prove one roll
  per selected name, shared within that name. Check all five
  names, enhancements, Bounding priority, longest reach otherwise, a fixed neighbour, unused inches and
  retry without rerolling. Compare 248 and 249. Check Hold and Shaken separately at 250
  (`PENDING_EPOCH_BOUNDING_ON_HOLD`).
  Before epoch 249 is switched on, the table rolls for every member of a joined unit that has such a rule
  (`_roll_start_inches` in `scripts/solo/core_activation.gd` rolls one number for the unit) and hands each
  member's inches to the move preview, the drag limit, the drop check and the activation. Until then a Hero
  with the rule goes without his inches. Prove it with the rule on the Hero alone.
- [ ] 2.2 Restrict deployment and the Vanguard, Drakesworn and Fanatic previews to eligible bases.
  Depends on 2.1, parallel with 2.3. Drag a mixed unit before play. Prove the fixed neighbour, the 9-inch range, enemy clearance on and
  just beyond the boundary, and refusal of a broken chain. Check the computer's setup too.
- [ ] 2.3 Resolve Teleport and Ethereal per mover in simulation and activation. Depends on 2.1, parallel
  with 2.2. Prove personal origins, action ranges, one use, a blocked base, a later placement after a walk
  and the 6-inch cost only for the successful Ethereal mover. Check remaining charge distance.
  Prove Ethereal on Hold preserves stillness, one placement across both names and refusal after excess travel.
- [ ] 2.4 Use those answers for landing previews and decisions on both seats and in automatic play.
  Depends on 2.3, parallel with 2.2. Cancel on the guest, retry elsewhere, interrupt the connection and
  return. Compare fixed bases, positions, action, cost and uses on both tables with the accepted result.
- [ ] 2.5 Resolve Hit & Run, Guerrilla, Harassing, Hit & Run Shooter and Hit & Run Fighter by surviving
  bearer in simulation, automatic play and the table. Depends on 2.2 and 2.4, last in sequence.
  Prove a miss, a silent bearer, melee without striking back, a shared use across names, an unused
  neighbour, a lost bearer and a fresh round. Compare movement flags, Hold benefits, charge effects and
  the log. Replay across all three boundaries and verify the archived requirements.
