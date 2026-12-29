# Tasks

Each task is one pull request to main, at most about 120 production lines. Every proof is red on main first and runs
on two tables over a real relay unless it says otherwise. Tasks marked *parallel* may be built beside each other.

## 1. The table number
- [ ] 1.1 The room's identity and the host's count; the number on the full table and on a clear by the host; a return
  compares the two numbers; the newest table wins and only the latest attempt reports. Depends on this change being
  merged. Proof: the same save twice gives two numbers; clear, pin a ruler, lose the connection, return: the ruler
  stays; two loads in a row end on the second one; two rooms opened in the same second, and the clock set back, give
  two identities.
- [ ] 1.2 Only the host clears the table: a guest's press is refused with a notice and changes nothing, a raw request
  is ignored, and the host's clear gives everybody the same empty table with one number. Depends on 1.1 and is merged
  directly after it, before any other task that compares numbers. Proof with three tables: a guest's press clears
  nothing, the host's clear empties every table once, everybody pins new rulers, each guest in turn loses the
  connection and keeps them; three presses at the same moment are one clear.
- [ ] 1.3 The number is added and checked in one place for every message about the table; a full table without a
  number is asked for again. Depends on 1.1. Proof: a planted old message of each kind changes nothing; a whole
  two-table game drops none.
- [ ] 1.4 Ready votes carry number, army and seat; a rising number voids them on both screens; the host checks its own
  table before it starts. Depends on 1.3. *Parallel* to 1.5. Proof: Ready, load another game, the other player's
  Ready: the battle does not start; a vote for a replaced army is dropped; Ready and Cancel Ready in a hurry; an army
  still arriving delays the one start.
- [ ] 1.5 Everything still open on the old table closes with it: target choice, model pick, deployment controls,
  arrival question, roll-off, running banners. Depends on 1.3. Proof: load during each of them; no control of the old
  table is left.

- [ ] 1.6 The start of the battle waits 25 seconds for a player whose connection is lost, then counts the players who
  are there. Depends on 1.4. Proof: the host presses Ready ten seconds after the guest's loss, no battle starts; back
  after 20 seconds, both Ready votes start it; not back after 25 seconds, it starts once.

## 2. One activation at a time
- [ ] 2.1 The grant for Activate and End, asked before anything is thrown or spent, with one request waiting and the
  two notices. Depends on 1.3. Proof: two starts in the same moment give one activation; a host that stands still for
  ten seconds is waited for and nothing is spent; a second release does not end the next one.
- [ ] 2.2 Attack, cast, start-of-activation rules, separate tests and the last placement run under that grant. Depends
  on 2.1. Proof: a cast beside a shot; Activate by another player during the step back after a melee.
- [ ] 2.3 The host checks the sender of a mark, a result and an End; the unit card, the round menu and the keys offer
  them only to the unit's owner. Depends on 2.1. *Parallel* to 2.2. Proof: the other player's unit cannot be marked,
  with automation on and off, before and after a return.
- [ ] 2.4 Drag, undo, delete, Next round and End Battle respect the open activation. Depends on 2.2. Proof: each of
  them pressed during an attack and during a step back.
- [ ] 2.5 Questions, answers and proposals count only for their own question. Depends on 1.3. *Parallel* to 2.1 to
  2.4. Proof: a late yes to an old proposal leaves the new one open; with three players a new board waits for both
  answers, one No ends it for all, and a player who leaves holds nothing up.

## 3. The way back
- [ ] 3.1 The host's activation record: start places, releases with their count, distance left, landed effects.
  Depends on 2.2. Proof: walk 5 inches, close the game, return: the full distance from the first start, no more.
- [ ] 3.2 Rules core: the input "the attacker stops here", its line, both bindings. *Parallel* to everything before
  3.5. Proof in the core: a melee and a volley stopped after each of their throws; strike back, result, Morale Test,
  Fatigue and step back are the same as when the remaining weapons had missed; every recorded game replays unchanged.
  The change `allied-computer-turn` uses the same input for an attack of the computer that fails.
- [ ] 3.3 The board of a declared attack and its inputs reach the host's record. Depends on 3.1. First the size of
  that message is measured. Proof: the host's core gives the same losses from the record as the guest's table shows.
- [ ] 3.4 Settling, first part: nothing landed goes back to the start, owed Morale Tests are taken; one time of 25
  seconds from the first loss; a closed room ends every wait. Depends on 3.1. Proof: cut before the first wound and
  after terrain wounds only; both connections lost one after the other, and in the same second; the room closed before
  the time is over.
- [ ] 3.5 Settling, second part: the host's table closes a cut attack. Depends on 3.2, 3.3 and 3.4. Proof: cut between
  two wounds, before the strike back, during it, after it before the Morale Test, and when the attack only missed;
  each with the attacker away, back in time, and with only the host's connection lost. In the last two every open
  weapon is thrown once and no recorded one again. Lost a second time after 18 seconds and back in time: asked once
  more, no automatic throw, no weapon twice, and nobody can press Activate meanwhile. Lost a second time after 30
  seconds: the rest falls away at once.
- [ ] 3.6 The End and an answer are confirmed, kept and reported once. Depends on 3.4 and 2.5. *Parallel* to 3.5.
  Proof: the End lost, the confirmation lost, the last walk and the End lost, a walk back to the same point; an answer
  given into the lost connection; a question with five seconds left.
- [ ] 3.7 A drag and a Re-Deployment that were cut off go back. Depends on 1.1. *Parallel* to 3.1. Proof: 1.5 inches
  into a second drag, the connection is lost; a held figure is pushed; both screens show the same place.
- [ ] 3.8 A question asked again works on the rebuilt table. Depends on 2.5. Proof: a wound question during the host's
  loss can be answered with a click on a model after the return, once.
- [ ] 3.9 Read-only until play opens, in the fixed order; the seat follows the player. Depends on 3.5 and 3.6. Proof:
  drag, Activate and Clear Table pressed while the table is being built change nothing; a second loss on the way
  settles once; the return after the relay has given up the old number.

- [ ] 3.10 The guest's copy after the host did not return: it can be looked at and saved, nothing is played in it, with
  and without a computer. Depends on 3.9. Proof: Activate, a drag and Next round begin nothing there, no unit of the
  computer moves; the saved file opened as host goes on, and another player joins it.
- [ ] 3.11 The host chooses which army of a saved game they play. Depends on 3.10. Proof, with the save opened before the
  room and in an open room: the roll-off, both Ready votes, the way back after a lost connection, whose turn it is and
  who is asked follow the new seats; a save against the computer asks nothing; with two people and the computer, a
  guest in the room and one who joins get the other person's army.

## 4. Saving and the whole walk
- [ ] 4.1 Saving by hand and autosave during an open activation, also while a cut attack is being finished. Depends on
  3.1. *Parallel* to the rest of 3. Proof: save between two wounds, load: the attack has not begun, and all wounds of it
  are gone; an autosave that waits is dropped by a load.
- [ ] 4.2 The acceptance walk. Depends on all others. One melee and one volley over the relay; each link, the guest's
  and the host's, is cut directly before and directly after the first recorded effect while the guest still sees an
  open step. Each cut again while the table is being built, once with a late answer and once with the End told twice.
  After every return the two tables are compared: legal places, spent distance and uses, Fatigue, score, the order of
  the public log, confirmations, and who may act next. This task ticks the list and archives the change.
