# One owner for every online step, also after a lost connection

## Why
In an online room two tables show one game. Each table resolves its own player's actions and tells the other what
happened. As long as both are connected this works. When the connection drops, or when the host replaces the table,
the two tables can believe different things about the same step:

- An End that was pressed just before the connection was noticed as lost never reaches the host. The unit may walk and
  act a second time.
- An attack that was cut off after its first wounds can be made again in full.
- A Ready vote given for one table counts for the next one, and a battle starts with an army still on its tray.
- An answer to a question of an old table can decide a question of the new one.
- A guest cannot tell whether the table that comes back is the one they left or another one.

All of these have one cause: no text says who owns the next step. This change says it, for every step, before any code
is written for it.

## What Changes
- **The host's record is the game.** A step stands when the host has recorded it. Until then the acting player sees it
  as running, and a lost connection takes it back.
- **One table number.** The host numbers the table inside a room that has an identity of its own. A load, a load of
  the same save and Clear Table each raise the number; a lost connection and a return never do. Every message about
  the table carries the number, and a message with an old number does nothing.
- **Only the host clears the table.** A guest is refused with a notice and a request from another peer is ignored, so every screen gets the same empty table with the same number.
- **Ready belongs to one table, one army and one player.** A new number or a changed army takes the vote back and asks
  again. The host starts the battle only when its own table can go into play, and waits 25 seconds for a player whose
  connection is lost.
- **One activation at a time.** The host grants every activation. Two starts at the same moment give one activation
  and one refusal that says why. A host that is busy is waited for; that is not a lost connection.
- **One way back.** A returning player gets the host's table in one fixed order and may touch nothing until the host
  has settled the activation that was open. The host settles it once: it goes back to its start, or it ends.
- **A cut attack ends by the rules.** What has landed stays. A player who is back within 25 seconds finishes their
  attack; one who is not loses the rest of it and nothing else. The strike back is made, the winner is found, Morale
  is tested, whosever connection was lost.
- **An End and an answer that were not heard are told again**, and count once.
- **A guest's copy is no second game.** When the host does not come back it can be looked at and saved, and the game
  goes on when somebody opens that save as host.

## Capabilities

### New Capabilities
- `online-play/table-number`: which table a message belongs to, who replaces the table, and what that does to Ready
  votes, open questions and late messages.
- `online-play/action-recovery`: when a step of play stands, who may act, how a dropped player comes back, and what
  happens to an activation that was open.

### Modified Capabilities
None. The living specs do not describe online rooms yet.

## Non-goals
- Who plays the computer when two people play against it together. That is the change `allied-computer-turn`, which
  builds on this one.
- The host does not take over the resolving of a guest's actions while the guest is connected. It finishes an attack
  only after a lost connection has cut it.
- No play without the host, and no hand-over of the host's role to a guest.
- No protection against a changed game program at the host. It holds the whole table, as today.
- No joining of two different game versions, and no change to the version check at the door.
- No rules outcome of a recorded game changes, so no rules epoch. No new save format: the number is not saved.
- Regiment blocks need their own messages for their tray; their return follows this text once those exist.
- On a table played by hand nothing is granted or reserved. Table number, Ready votes and the way back apply there
  too, and only the owner of a unit marks it as activated.

## Impact
Every online room: the message envelope, the full table a guest receives, Ready, Clear Table and Load in a room, the
start and the end of an activation, open questions, and saving while an action runs. The rules core gets one new input
for an attack that is cut off. Solo and shared-screen games keep their behaviour. Players notice it as: no second
walk, no second attack, no gain from a lost connection, no battle that starts without them.

A return to the same table also ends what the returning player had not finished: their undo history, their selection
and a drag. That is so today and stays.

## Decided by the maintainer
A player feels these. The specs hold them as requirements.

1. **New dice after a lost connection.** An attack that was cut off before anything had landed starts again, with new
   dice. In the same way an attacker who is back in time throws a weapon again whose throw the host had not heard.
   Both battle logs name the cut. Known and accepted: who sees a bad throw and pulls the plug before the host has
   heard it gets a new one.
2. **Start of the battle while a player is away.** The host waits 25 seconds for them, then it counts the players who
   are there.
3. **A cut attack.** If you are not back within 25 seconds, what has hit stays, the rest of your attack is gone, and
   everything else goes on by the rules. Who is back in time finishes their attack.
4. **The host does not come back.** The guest can look at their copy and save it, with and without a computer. The
   game goes on when somebody opens that save as host.
