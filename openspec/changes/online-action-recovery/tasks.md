# Tasks

Each task is one pull request to main, at most about 120 production lines. Every proof is red on main first and runs
on two tables over a real relay unless it says otherwise. Tasks marked *parallel* may be built beside each other.

## 1. The table number
- [ ] 1.1 The host's counter; the number on the full table and on a live clear; the newest table wins. Depends on this
  change being merged. Proof: the same save twice gives two numbers; clear, pin a ruler, lose the connection, return:
  the ruler stays; two loads in a row end on the second one.
- [ ] 1.2 Ready votes carry number and army; a rising number voids them on both screens; the host checks its own table
  before it starts. Depends on 1.1. Proof: Ready, load another game, the other player's Ready: the battle does not
  start; a vote of the old table is dropped; an army still arriving delays the one start.
- [ ] 1.3 The number is added and checked in one place for every message about the table. Depends on 1.1. Proof: a
  planted old message of each kind changes nothing; a whole two-table game drops none.
- [ ] 1.4 Clear Table by a guest goes to the host. Depends on 1.1. *Parallel* to 1.2. Proof: both confirm at the same
  moment, one clear, one new number.
- [ ] 1.5 Everything still open on the old table closes with it: target choice, model pick, deployment controls,
  arrival question, roll-off, running banners. Depends on 1.3. Proof: load during each of them; no control of the old
  table is left.

## 2. One activation at a time
- [ ] 2.1 The grant for Activate, attack, cast and End, including the question that belongs to it. Depends on 1.3.
  Proof: two starts in the same moment give one activation; a second release does not end the next one.
- [ ] 2.2 The unit card, the round menu and the keys offer a start or an End only to the unit's owner. Depends on 2.1.
  Proof: the other player's unit cannot be marked, with automation on and off, before and after a return.
- [ ] 2.3 Drag, undo, delete, Next round and End Battle respect the open activation. Depends on 2.1. *Parallel* to
  2.2. Proof: each of them pressed during an attack.
- [ ] 2.4 Questions, answers and proposals count only for their own question. Depends on 1.3. *Parallel* to 2.2 and
  2.3. Proof: a late yes to an old proposal leaves the new one open.

## 3. The way back
- [ ] 3.1 The host's activation record: start places, recorded releases, landed effects. Depends on 2.1. Proof: walk 5
  inches, close the game, return: the full distance from the first start, no more.
- [ ] 3.2 Settling: nothing landed goes back, something landed ends there. Depends on 3.1. Proof: the connection cut
  before the first wound, between two wounds, after strike-back losses only, and after terrain wounds only.
- [ ] 3.3 The End is confirmed, kept and reported once. Depends on 3.1. *Parallel* to 3.2. Proof: the End lost, the
  confirmation lost, and both the last walk and the End lost.
- [ ] 3.4 A drag and a Re-Deployment that were cut off go back. Depends on 1.1. *Parallel* to 3.1. Proof: 1.5 inches
  into a drag, the connection is lost; both screens show the old place.
- [ ] 3.5 A question asked again works on the rebuilt table. Depends on 2.4. Proof: a wound question during the host's
  loss can be answered with a click on a model after the return, once.
- [ ] 3.6 Read-only until play opens, in the fixed order. Depends on 3.2 and 3.3. Proof: drag, Activate and Clear
  Table pressed while the table is being built change nothing; a second loss on the way settles once.

## 4. Saving
- [ ] 4.1 Saving and autosave during an open activation. Depends on 2.1. *Parallel* to 3. Proof: save between two
  wounds, load: the attack has not begun, and all wounds of it are gone. The last task of the change ticks the list
  and archives it.
