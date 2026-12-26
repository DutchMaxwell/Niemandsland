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
- **One table number.** The host numbers the table. A load, a load of the same save, Clear Table and a new room each
  raise the number; a lost connection and a return never do. Every message about the table carries the number, and a
  message with an old number does nothing.
- **Ready belongs to one table number and one army.** A new number or a changed army takes the vote back and asks
  again. The host starts the battle only when its own table can go into play.
- **One activation at a time.** The host grants every activation. Two starts at the same moment give one activation
  and one refusal that says why.
- **One way back.** A returning player gets the host's table in one fixed order and may touch nothing until the host
  has settled the activation that was open. The host settles it once: it goes back to its start, or it ends.
- **An End that was not heard is told again**, once, and counts once.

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
- The host does not take over the resolving of a guest's actions. The acting player's table still throws and resolves.
- No play without the host, and no hand-over of the host's role to a guest.
- No joining of two different game versions, and no change to the version check at the door.
- No rules outcome changes, so no rules epoch. No new save format: the number is not saved.
- Regiment blocks need their own messages for their tray; their return follows this text once those exist.
- On a table played by hand nothing is granted or reserved. Table number, Ready votes and the way back apply there
  too.

## Impact
Every online room: the message envelope, the full table a guest receives, Ready, Clear Table and Load in a room, the
start and the end of an activation, open questions, and saving while an action runs. Solo and shared-screen games keep
their behaviour. Players notice it as: no second walk, no second attack, no battle that starts without them.

## Open for the maintainer
These need a decision, because a player reads or feels them. The specs below do not decide them; until they are
decided the behaviour of today stays.

1. **A guest presses Load in an online room.** Today only their own table changes and the two screens differ.
   Recommendation: refuse it with one short notice, "Only the host can load a game in an online room."
2. **New dice after a lost connection.** An attack that was cut off before anything landed starts again, with new
   dice. Recommendation: allow it, because both battle logs name the restart. Keeping the old dice would bind the
   player to an attack they may no longer want to make.
3. **Start of the battle while a player is away.** Today a player whose connection is lost is not counted, so the
   host's Ready alone can start the battle. Recommendation: wait for the return window (25 seconds) first, then count
   the players who are there.
4. **The line for an attack that was cut off after something landed.** Recommendation: "<unit>: the connection was
   lost during this attack. What has landed stays, the rest is not resolved, and the activation ends."
5. **A slow answer to a start.** Between the press and the host's grant a guest waits for one message there and back.
   Recommendation: show the existing words "Waiting for the host" only when it takes longer than one second.
6. **Two short notices.** Recommendation for a start that the host refuses: "Wait. <player> is playing <unit>." For a
   Ready vote that was taken back: "The table has changed. Press Ready again."
7. **A player who does not come back.** Today the table waits without a limit while it is their turn. Recommendation:
   keep that in a game of two people; the host can save and leave at any time.
