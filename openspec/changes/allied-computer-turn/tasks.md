# Tasks

Each task is one pull request to main, at most about 120 production lines. Every proof is red on main first and runs
on two tables over a real relay with a computer seat unless it says otherwise. All tasks need the table number, the
grant and, where named, the settling of the change `online-action-recovery`. Tasks marked *parallel* may be built
beside each other.

## 1. The host plays the computer
- [ ] 1.1 The hold: the grant is given to the computer, both tables wait and show it, answers stay possible, the
  opening of a round and the last units included. Depends on the grant. Proof: Activate, a drag, undo, delete and Next
  round on both tables during the computer's turn begin nothing, also when the message about the hold is late; the
  guest's defence dice can be thrown; both can act again after it.
- [ ] 1.2 The host records End and owed answer in one step, by room, table and activation. Depends on 1.1. While the
  guest's table still plays its own answers this record is only compared, not used. Proof: the End told twice; the
  mark taken off and set again; a hand-made pass: one answer in the record each time.
- [ ] 1.3 Only the host's table plays the computer, from that record; both logs show its lines. Depends on 1.2, never
  shipped before it. The guard at the guest's table stays. Proof: the guest acts and its connection is cut right after
  the End, and while the computer's unit walks: the unit shoots and ends, once; the same with the last three units of
  a round; after a failed return and after Disconnect no unit of the computer moves on the guest's table.
- [ ] 1.4 The computer's activation that fails is settled once. Depends on 1.3 and on the settling of
  `online-action-recovery` with its core input for an attacker who stays away. Proof: a planted fault before anything
  is recorded, after a volley that missed, with four hits before their blocks, after the first wound of a melee, twice
  in a row, and after a wound of the second try. Each time one answer, every owed defence once, no pass on top; each
  second try and each pass has its reason in both logs.
- [ ] 1.5 The return during the computer's turn, settled activations of people as Ends, saves and old files. Depends
  on 1.3 and on that settling. Proof: return during the hold; a cut melee owes one answer and a cut walk none; a file
  without the marks of answered units; a file saved in the middle of the computer's activation.
- [ ] 1.6 Coordinate as one step: the receiver's owner, the loss, the decline and the settled receiver. Depends on 1.5
  and, for an ally's unit, on 2.2. Proof: one answer after bearer and receiver; the key for the computer's turn and
  the ally's Activate begin nothing in between; the receiver not begun, walking, and after its first wound, each back
  in time and not back in time; the bearer's owner lost.
- [ ] 1.7 The host keeps the list of the computer's seats; a change waits for the open activation. *Parallel* to 1.4
  to 1.6. Proof: two wishes in the same moment end in one list on both screens; a third player takes the seat while
  the computer walks.

## 2. Owner, side and turn
- [ ] 2.1 One function from seat to side, the co-op table written down and saved, and the snapshot for the rules core
  built with it. *Parallel* to 1. Proof: a three-seat board gives the core two sides, with the computer in seat 1 and
  in seat 3; without the function the objective of two allies counts as contested; the file opened alone keeps the
  sides; a neutral marker stays neutral.
- [ ] 2.2 Friend and enemy at the table: targets, auras, spells, area effects, boarding a transport. Depends on 2.1.
  Proof: an ally's unit is no target and a unit of the computer is; an aura of one ally helps a unit of the other; one
  ally's unit boards the other's transport; two allies half an inch apart still get the hint about the one-inch
  distance.
- [ ] 2.3 Units left to act counted by side; the round closed once and its opener named by the host. Depends on 2.1
  and 1.3. Proof: the guest has none left, the host two: the computer answers one for one; the last End told twice; a
  declined hand-over as the last step of a round.
- [ ] 2.4 Deployment by turns for two sides, each placement by its owner. Depends on 2.1. Proof: with two allies and
  the computer, both results of the roll-off for each of the seats 2 and 3; the sides place in turns, every unit once
  and by its owner, and the deployment ends.
- [ ] 2.5 Reserves, objectives, moving and carried markers and the score by side. Depends on 2.1. *Parallel* to 2.4.
  Proof: both openers and swapped seats; one roll and one limit for the reserves of a side; each objective counted
  once; a choice about a marker is asked from the owner of its carrier.

- [ ] 2.6 A partner who is gone: units of one who left are passed over until they return; with a lost connection Next
  round names the units that have not acted. Depends on 2.3. Proof: the guest leaves with two units left, the round
  ends and the next one does not wait; they join again and act; the connection lost instead, the round waits, and Next
  round names both units and closes the round once.

Tasks 2.1 to 2.5 are switched on together: a table that asks by side in one place and by seat in another judges wrongly.

## 3. End to end
- [ ] 3.1 One whole co-op game over the relay with the cuts of the design's table. Depends on all others. Proof: after
  every step that both tables have confirmed, their public state is equal: places, losses, spent uses, score, owed
  answers, who may act next, and the order of the public log. While a table is cut off it is compared only after its
  return. One answer for each End. This task ticks the list and archives the change.
