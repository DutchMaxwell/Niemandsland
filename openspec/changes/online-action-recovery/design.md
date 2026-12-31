# Design

## Terms
- **Table**, **rules core**, **activation**, **battle log**, **owner request**: as in `docs/glossary.md`.
- New in the glossary with this change: **host's record**, **table number**, **grant**, **way back**, **settling**.
- **Host** and **guest**: the player whose table opened the room, and every other player in it.
- **Open activation**: an activation that is granted and not closed.
- **Landed**: an effect of an attack or a cast that the host has recorded.
- **There**: a player is there when their connection stands and their table has reported that it stands.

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
| Ready | the vote with table number, army and seat | Cancel Ready |
| Clear Table by a guest | the host's rule | their table, unchanged; a notice says only the host clears |

## One owner for every path
The owner is the one who takes the next step. Everybody else waits, whatever arrives.

| Path | Owner of the next step | Next step | Limit |
| --- | --- | --- | --- |
| Activate pressed, no answer yet, connection stands | host | grants it, or refuses and names the unit being played | none |
| Activate pressed, connection lost before the grant | nobody | the request is void | at once |
| activation granted, no question open | acting player's table | walk, attack, cast, End or Cancel | none |
| last placement of the activation open | the player who owes it | places; another player's place is automatic when the limit is over | none for the acting player, else 120 s |
| question open, limit not over | the asked player | answers | 120 s |
| question open, limit over | the table that asked | takes the automatic choice, closes the card | at once |
| question open, the asked guest's connection lost | the table that asked | takes the automatic choice, closes the card | at once |
| question open, the guest who asked is lost | host | closes the card at once, settles the activation as below | 25 s |
| question comes up, the asked guest is on the way back | the asked guest | answers once their table stands | the same 120 s |
| End sent, connection stands | host | records it, confirms it, hands the turn on | none |
| guest lost, their activation open | host | settles it when the guest's table stands or when the time is over | 25 s from the first loss |
| settling a cut attack, a player there owes dice or a choice | that player | throws, chooses | 120 s |
| guest back, reports an End | host | records it, or drops it and settles | at once |
| guest back, reports an answer | host | counts it when the question is still open | at once |
| guest lost, nothing open, their turn | that guest | returns and plays; the host may save or leave | none, as today |
| guest lost again on the way back | host | as for the first loss, the time goes on | rest of the 25 s |
| a returned attacker, asked for the rest of their attack, is lost again | host | waits and asks them once more when they are back; when the time is over, closes the attack without these throws; never an automatic one | rest of the 25 s |
| guest lost, activation of the host open | host | plays on | none |
| guest lost during a drag or Re-Deployment | host | drops the preview | at once |
| host lost, its own activation open | host | plays on, keeps its open question for the return | while the room lives |
| host lost, a guest's activation open | host | after its return: finishes the attack with the guest who is there, else settles it | 25 s from the first loss |
| host back after that time | host | settles before play opens | at once |
| the relay has closed the room, open activation at the host | host | settles it without waiting any longer | at once |
| the relay has closed the room | each guest, for their own copy | looks at it, saves it or leaves; nothing is settled or played there | none |
| the relay has forgotten the room, nobody was told | host | opens it again with the same code and the same number | its attempts to return |
| host loads or clears while a guest is away | host | raises the number; everything open on the old table is void | at once |
| guest presses Clear Table | the host's rule | refuses with a notice and changes nothing | at once |
| last Ready vote is in | host | starts the battle, waits for an arriving army, or takes a vote back | at once |
| last Ready vote of the players there, another player's connection is lost | host | waits for that player, then counts the players who are there | 25 s from the loss |
| number has risen in deployment | each player, for their own vote | Ready | none |
| a full table without a number | the guest's table | asks for it again, stays read-only | none |
| save by hand during an open activation | host | writes the state from its start | at once |
| autosave during an open activation | host | waits until nothing is open, drops it when the table is replaced | until the next autosave is due |

Two reports that meet: a report "my table stands", with its End, that reaches the host together with the end of the 25
seconds is taken first. A report for an attempt that was given up, or for an activation that is closed, changes
nothing.

## How the host settles
The host asks its record three questions, in this order.

1. **Is an End reported that fits?** Same activation, same count of releases: record it. Done.
2. **Has something of an attack landed, or is its result recorded?** Then the host's table finishes the attack. One
   rule holds for every cut, whosever connection was lost: whoever is there when the 25 seconds are over, or earlier
   when their table stands, is asked for what is open. Whoever is not there by then loses only what they would still
   have thrown or chosen in their own attack. Everything else an attack owes is done in the order of the rules: blocks
   and wounds for recorded hits, the strike back, who won, the Morale Tests, Fatigue, the step back to one inch or the
   winner's move. For somebody who is not there, and for the computer, the automatic choice counts in these. Then the
   activation ends like every other one, and the turn moves on once.
3. **Otherwise** the unit goes back to its start, not activated. A Morale Test that its losses from terrain owe is
   taken first.

## How a cut attack is closed
The rules core resolves an attack as one function of the board on which it was declared and the inputs so far: target,
dice in their order, choices. The same inputs give the same losses. There is no door today through which a melee could
be entered in the middle, and none is needed: the host's record holds that board and those inputs, the host's table
gives them to its own core and goes on from there.

- **Board and inputs** are sent by the acting player's table: the board once with the declaration, each input when it
  is made. The table already keeps both for every attack.
- **An attacker who is back** is asked for the next throw as in any other attack; the core needs nothing new for that.
- **What is missing in the core** is one new input for the attacker who does not come back: "the attacker stops here".
  From then on every throw the attacker would still make to hit, Impact and extra blows included, counts as no attack.
  Everything after it runs as always. It writes one line that names it. The rules belong there and not to the table,
  so this is a task of its own in the core, before the closing is built. No recorded game holds that input, so no
  rules epoch.
- **Morale Tests for wounds outside a melee** have their own door in the core already.
- When the host's core does not arrive at the losses the host has recorded, the recorded losses stay, the attack ends
  without the rest, and the program log says so.

## Four walks through the text
**A silent End.** (1) The guest walks 5 inches; the host records release 1. (2) The connection goes silent. (3) The
guest presses End; their table keeps it as not confirmed. (4) The connection counts as lost; the guest's table is
read-only, and the host waits with the activation open. (5) The guest returns, builds the host's table and reports:
this table stands, End of this activation after release 1. (6) The host has one release too, records the End and hands
the turn on. (7) Play opens. Had release 1 been lost too, the host would count none, drop the End, and the unit would
go back to its start.

**Half a melee.** (1) The guest charges; the host records three lost models. (2) The connection is lost; one weapon of
the guest is not thrown yet. (3) The host keeps the activation open and reads whom it waits for. (4) The guest is back
after ten seconds and builds the table. (5) The host finds a landed effect and asks the guest for the last weapon. The
host's player is asked for the strike back and throws it. (6) The winner is found, the loser takes its Morale Test,
both units are fatigued, the charger steps back to one inch. (7) The activation ends, one line in both logs names the
cut, the turn moves on once. Had the guest not been back when the 25 seconds were over, the last weapon would not be
thrown in step 5; everything after it would be the same, with the guest's blocks and Morale Test thrown automatically.

**The defender's connection.** (1) The guest's attack on the host's unit has landed one wound. (2) The host's
connection is lost for ten seconds. (3) The host returns; the guest builds the table and reports that it stands. (4)
The same rule as in the walk before: the guest is there, so the host's table goes on from its record and asks them for
the next throw. (5) The attack ends once.

**Another table on return.** (1) The guest's attack runs on table 7. (2) The connection is lost. (3) The host loads a
game: the number becomes 8, the open activation and its questions are void with table 7. (4) The guest returns and
receives table 8. (5) Their table sees a new number, drops the attack, the kept End, the questions, rulers, marks and
Ready vote, and builds table 8. (6) It reports that table 8 stands; the host has nothing to settle. (7) Play opens. A
late message for table 7 changes nothing on either side.

## Module structure
- **Table number** (new, small): the identity of the room, the host's count and the one question "is this message for
  my table?". The number is added where messages leave and checked where they arrive, once for all of them, not in
  each handler. The identity is drawn when the host opens a room and kept while that room is returned to. The attempt
  that a full table belongs to is counted beside it, for each guest.
- **Grant** (new): asks for, gives, checks and closes the one open activation. Its identity is table number, round,
  seat, unit and a running number of the activation. A question asked during an activation carries that identity and
  one of its own.
- **Activation record** (new, host only): the places at the start, each recorded release with its count and the
  distance left, the board and inputs of an attack, what has landed, the End. It answers one question: how is this
  activation settled?
- **Way back**: one sequence per returning seat, held by the host, using the messages that exist today. The full table
  is sent first and everything that follows waits behind it at the guest, as today.
- `scripts/main.gd` and `scripts/network_manager.gd` only get the wiring.

## What the messages carry
- Number, always: the full table, a clear and the request for one, moves, wounds, marks, turn and round, activation
  messages, questions, answers, cancellations, proposals and their answers, Ready votes, terrain and objectives.
- No number: the version check, seats and names, cursor and camera, chat, the busy notice while loading.
- The version check already refuses another version at the door, so a message without the number is a fault and not an
  old friend. It is dropped with a line in the program log.
- The record travels only from a guest to the host. What the host sends to a player holds what that player may see
  today: a private choice is told to its owner in full and to the others as "has chosen".

## Time limits
Four clocks that must not be mixed up:
- **The room**: the relay alone counts. While somebody is connected it keeps the room 20 s for its host and then tells
  everybody that it is over. When nobody is left it forgets the room at once and can tell nobody; then the host opens
  it again under the same code, as today, and that is a return.
- **An open activation**: the host counts 25 s from the first loss it has seen, once.
- **The start of the battle**: the host counts 25 s from the loss of a player with a seat, then it counts who is there.
- **The attempts to return**: each table tries for 25 s, longer after an early start. That says nothing about the room
  or the activation.

The others exist today and stay: 10 s of silence start an early return, otherwise 35 s; a question of play 120 s; the
proposal of rules automation 30 s; a roll waits up to 4 s for a player who is connected again and not seated yet.
Silence means silence of the relay, not of the other player: a host that is busy for 40 seconds can be cut off by the
relay, and then it is a loss like any other.

## Alternatives not taken
- **The host resolves everything.** It would remove the question "what has landed", and is a far larger change: every
  dialog of the acting player would have to run across the connection.
- **The activation simply ends where it was cut.** Two units would stay in contact, the strike back and the Morale
  Test would be lost, and whoever attacks could gain by pulling the plug.
- **Back to the moment before the charge.** Losses that both players have seen would vanish, and a bad throw could be
  thrown again.
- **An attacker whose own connection was lost loses the rest, also when they are back in time.** It protects against
  pulling the plug after a bad throw that the host has not heard yet, and it punishes every short loss. The danger is
  the one of the first decision in the proposal, new dice after a cut, and is accepted there for both cases.
- **A number from the clock, or one that belongs to the saved file.** A clock can be set back; loading the same file
  twice would give the same number.
- **A guest clears their own table and tells the others**, as today. The host then counts a clear that the guest and a
  second guest do not know the number of, and their next return looks like another table.

## Risks
- **A message is dropped that should have counted.** The game then stands still. Guard: a two-table game from
  deployment to the end must count zero dropped messages. Two-way door, large blast radius (every online game).
- **The grant costs one message there and back.** On a slow connection Activate feels late. Two-way door, medium.
- **The host's core arrives at other losses than the guest's.** Guard: the board of the declaration travels, it is not
  captured anew; a test closes the same recorded attack on both tables and compares. Two-way door, medium.
- **The board of an attack is large.** It has to stay well below the relay's limit for one message. Measured before
  the task that sends it is built.
- **The time ends while the guest builds a large table.** The guest is there, so the host waits for the report, 60
  seconds from the return of the connection at the most. After that the unit is settled without the kept End. The
  host's record decides, so both screens still agree. Two-way door, small.
- **Saves.** A file written during an activation holds the state from its start, as today; no new field, so an older
  game can read it. Two-way door, small.
