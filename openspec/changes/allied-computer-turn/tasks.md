# Tasks

Each task is one pull request to main, at most about 120 production lines. Every proof is red on main first and runs
on two tables over a real relay with a computer seat unless it says otherwise. All tasks need the table number and the
grant of the change `online-action-recovery`. Tasks marked *parallel* may be built beside each other.

## 1. The host plays the computer
- [ ] 1.1 The hold: the grant is given to the computer, both tables wait and show it, answers stay possible. Depends
  on the grant. Proof: Activate, a drag, undo, and Next round on both tables during the computer's turn begin nothing;
  the guest's defence dice can be thrown; both can act again after it; also when the computer's activation fails
  halfway.
- [ ] 1.2 Only the host's table plays the computer; both logs show its lines. Shipped together with 1.1 or after it,
  never before. Proof: the guest acts and its connection is cut while the computer's unit walks: the unit shoots and
  ends; the same with the last three units of a round.
- [ ] 1.3 The host records End and owed answer in one step, by activation number. Depends on 1.2. Proof: the
  connection cut right after the End; the End told twice; the mark taken off and set again: one answer each time.
- [ ] 1.4 The return during the computer's turn, and old files. Depends on 1.3 and on the settling of
  `online-action-recovery`. Proof: return during the hold; a file without the marks of answered units; a file saved in
  the middle of the computer's activation.
- [ ] 1.5 Coordinate as one step, with its loss, its decline and its window. Depends on 1.3. Proof: one answer after
  bearer and receiver; the key for the computer's turn and the ally's Activate begin nothing in between; back in time
  and not back in time.
- [ ] 1.6 The host keeps the list of the computer's seats. *Parallel* to 1.3 to 1.5. Proof: two wishes in the same
  moment end in one list on both screens; a third player takes the seat.

## 2. Owner, side and turn
- [ ] 2.1 One function from seat to side, and the snapshot for the rules core built with it. *Parallel* to 1. Proof: a
  three-seat board gives the core two sides; without the function the objective of two allies counts as contested.
- [ ] 2.2 Friend and enemy at the table: one-inch distance, targets, auras, spells, area effects, boarding a
  transport. Depends on 2.1. Proof: two allies half an inch apart give no enemy warning; the same with a unit of the
  computer does.
- [ ] 2.3 Units left to act counted by side: end of the round, last units, Delayed Action, the question before Next
  round. Depends on 2.1 and 1.3. Proof: the guest has none left, the host two: the computer answers one for one.
- [ ] 2.4 Deployment by turns for two sides, each placement by its owner. Depends on 2.1. Proof: both results of the
  roll-off with two allies and the computer; every unit is placed once, by its owner.

## 3. End to end
- [ ] 3.1 One whole co-op game over the relay with the cuts of the design's table. Depends on all others. Proof: two
  boards that are equal after every step, one answer for each End. This task ticks the list and archives the change.
