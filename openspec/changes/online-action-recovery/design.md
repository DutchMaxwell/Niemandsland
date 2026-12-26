# Design

## Terms
- **Table**, **rules core**, **activation**, **battle log**, **owner request**: as in `docs/glossary.md`.
- New in the glossary with this change: **host's record**, **table number**, **grant**, **way back**, **return
  window**.
- **Host** and **guest**: the player whose table opened the room, and every other player in it.
- **Open activation**: an activation that is granted and not closed.
- **To settle**: the host closes an activation that a lost connection has interrupted.
- **Landed**: an effect of an attack or a cast that the host has recorded.

## When a step stands
| Step | Stands when the host has recorded | Until then the acting player sees |
| --- | --- | --- |
| Activate | the grant | the control pressed, the unit not active |
| walk inside an activation | each release; Cancel stays possible until something else has landed | the preview |
| attack | its first landed effect, or its result when nothing hit | the dice, the attack running |
| cast | payment and result together | the cast running, the points unspent |
| End, Pass, Coordinate hand-off | the End with whom the turn goes to | the unit as ending |
| placement | the release that the placement check allows | the preview |
| Re-Deployment | the Ready that closes it | the unit at its new place, the old place kept |
| Ready | the vote with table number and army | Cancel Ready |

## One owner for every path
The owner is the one who takes the next step. Everybody else waits, whatever arrives.

| Path | Owner of the next step | Next step | Limit |
| --- | --- | --- | --- |
| Activate pressed, no answer yet | host | grants it, or refuses and names the unit being played | connection lost: the request is void |
| activation granted, no question open | acting player's table | walk, attack, cast, End or Cancel | none |
| question open, limit not over | the asked player | answers | 120 s |
| question open, limit over | the table that asked | takes the automatic choice, closes the card | at once |
| question open, the asked guest's connection lost | the table that asked | takes the automatic choice, closes the card | at once |
| question open, the guest who asked is lost | host | closes the card at once, settles the activation as below | 25 s |
| question comes up, the asked guest is on the way back | the asked guest | answers once their table stands | the same 120 s |
| End sent, connection stands | host | records it, confirms it, hands the turn on | none |
| guest lost, their activation open | host | settles it when the guest's table stands or when the window is over | 25 s |
| guest back, reports an End | host | records it or drops it | at once |
| guest lost, nothing open, their turn | that guest | returns and plays; the host may save or leave | see open point 6 |
| guest lost again on the way back | host | as for the first loss, the window goes on | rest of the 25 s |
| guest lost, activation of the host open | host | plays on | none |
| guest lost during a drag or Re-Deployment | host | puts the models back | at once |
| host lost, its own activation open | host | plays on, keeps its open question for the return | 20 s, then the automatic choice |
| host lost, a guest's activation open | host | settles it after its return | 20 s |
| host did not return | each guest, for their own copy | stays at the table or leaves | none |
| host loads or clears while a guest is away | host | raises the number; everything open on the old table is void | at once |
| guest confirms Clear Table | host | clears for everybody, or drops an old request | at once |
| last Ready vote is in | host | starts the battle, waits for an arriving army, or takes a vote back | at once |
| number has risen in deployment | each player, for their own vote | Ready | none |
| save asked for during an open activation | host | writes the state from its start | at once |

A window that ends while the guest's table is still being built is no second owner: the host settles, and the report
that arrives later finds a closed activation and changes nothing.

## Three walks through the text
**A silent End.** (1) The guest walks 5 inches; the host records the release. (2) The connection goes silent. (3) The
guest presses End; their table keeps it as not confirmed. (4) The connection counts as lost; the guest's table is
read-only, and the host waits with the activation open. (5) The guest returns, builds the host's table and reports:
this table stands, End of this activation, models here. (6) The host finds the activation open and the models in the
same place, records the End and hands the turn on. (7) Play opens. If the release of step 1 had been lost too, the
places differ in step 6, and the unit goes back to its start.

**Half an attack.** (1) The guest attacks; the host records three lost models. (2) The connection is lost with two
wounds not placed. (3) The host keeps the activation open. (4) The guest returns, or 25 seconds pass. (5) The host
finds a landed effect: nothing more is resolved, the activation ends, one line in both logs, the turn moves on once.

**Another table on return.** (1) The guest's attack runs on table 7. (2) The connection is lost. (3) The host loads a
game: the number becomes 8, the open activation and its questions are void with table 7. (4) The guest returns and
receives table 8. (5) Their table sees a new number, drops the attack, the kept End, the questions, rulers, marks and
Ready vote, and builds table 8. (6) It reports that table 8 stands; the host has nothing to settle. (7) Play opens. A
late message for table 7 changes nothing on either side.

## Module structure
- **Table number** (new, small): the host's counter and the one question "is this message for my table?". The number
  is added where messages leave and checked where they arrive, once for all of them, not in each handler. The counter
  starts from the host's clock in seconds, so a restarted game does not repeat a number. The count each table keeps of
  its own rebuilds stays a separate, local thing.
- **Grant** (new): asks for, gives, checks and closes the one open activation. Its identity is table number, round,
  seat, unit and a running number of the activation. A question asked during an activation carries that identity and
  one of its own.
- **Activation record** (new, host only): the places at the start, each recorded release, whether something of the
  attack has landed, the End. It answers one question: how is this activation settled?
- **Way back**: one sequence per returning seat, held by the host, using the messages that exist today. The full table
  is sent first and everything that follows waits behind it at the guest, as today.
- The rules core is not changed. `scripts/main.gd` and `scripts/network_manager.gd` only get the wiring.

## What the messages carry
- Number, always: the full table, a live clear, moves, wounds, marks, turn and round, activation messages, questions,
  answers, cancellations, proposals and their answers, Ready votes, terrain and objectives.
- No number: the version check, seats and names, cursor and camera, chat, the busy notice while loading.
- The version check already refuses another version at the door, so a message without the number is a fault and not an
  old friend. It is dropped with a line in the program log.

## Time limits
All of them exist today and stay as they are: 10 s of silence start an early return, otherwise 35 s; a guest tries for
25 s; the relay keeps the room 20 s for its host and a returning guest's old connection number 20 s; a question of
play 120 s; the proposal of rules automation 30 s; a roll waits up to 4 s for a player who is connected again and not
seated yet.

## Alternatives not taken
- **The host resolves everything.** It would remove the question "what has landed", and is a far larger change: every
  dialog of the acting player would have to run across the connection.
- **Finishing a half attack after the return.** It needs the exact place in a chain of dice, wounds, tests and
  questions on a rebuilt table. Ending there is one rule for every place in the chain.
- **A number that belongs to the saved file.** Loading the same file twice would give the same number.

## Risks
- **A message is dropped that should have counted.** The game then stands still. Guard: a two-table game from
  deployment to the end must count zero dropped messages. Two-way door, large blast radius (every online game).
- **The grant costs one message there and back.** On a slow connection Activate feels late. Two-way door, medium.
- **A half attack ends.** A player can lose the rest of an attack to their own connection. The alternative is an
  attack that is made twice. Two-way door, small.
- **The window ends while the guest builds a large table.** The unit is settled without the kept End. The host's
  record decides, so both screens still agree. Two-way door, small.
- **Saves.** A file written during an activation holds the state from its start, as today; no new field, so an older
  game can read it. Two-way door, small.
- No rules epoch: dice, rules values and the legality of a result do not change.
