## ADDED Requirements

### Requirement: The host numbers the table
In an online room the host's table SHALL carry a number, made of an identity of the room and a count, and only the
host SHALL raise the count. Loading a game, loading the same save again and Clear Table SHALL each raise it by one. A
lost connection, a return, a joining player and a new board that both players agreed to SHALL NOT change it.

#### Scenario: The same save is loaded twice
- **WHEN** the host loads a saved game and then loads the same file again
- **THEN** the second table has another number than the first

#### Scenario: A short loss of the connection
- **WHEN** a guest loses the connection and returns while the host has replaced nothing
- **THEN** the number is unchanged, and the guest keeps their pinned rulers, their marks on the ground and their Ready vote

#### Scenario: The table was replaced while the guest was away
- **WHEN** the host presses Clear Table or loads a game while a guest is away, and the guest returns
- **THEN** the guest sees the new table, and no ruler, mark, question or Ready vote of the old table is left on their screen

### Requirement: No two rooms share a number
Each room that is opened SHALL get an identity by chance, which no clock and no file decides. It SHALL stay the same
through every real return of host or guest, also when the relay has to open the room again for its host. It SHALL NOT
be saved. A number of another room SHALL count as an old number.

#### Scenario: The host starts the game again
- **WHEN** the host closes the game, sets the computer's clock back, starts it again and opens a new room with the same save
- **THEN** a message kept from the old room does nothing in the new one

### Requirement: A clear that is seen live carries the new number
The message that clears a guest's table while they are connected SHALL carry the new number, and the guest's table
SHALL keep it from then on. A later return to the same table SHALL NOT count that clear a second time.

#### Scenario: Clear, play on, then a lost connection
- **WHEN** the host clears the table while the guest is connected, the guest pins a new ruler, and then loses the connection and returns
- **THEN** the new ruler is still there

### Requirement: Only the host clears the table
In an online room a guest's Clear Table SHALL be refused with the notice "Only the host clears the table." and no
question; nothing is sent and the table stays on every screen. The host's Clear Table SHALL clear for everybody and
raise the count once. A clear request that still comes from another peer SHALL be ignored at the host, with no answer.
A guest's Load SHALL be refused with a notice, as today. While a guest is connected, nothing they press SHALL leave
two screens with different tables.

#### Scenario: A guest tries to clear the table
- **WHEN** a connected guest presses Clear Table
- **THEN** a notice says that only the host clears the table, no question opens, no message is sent, and every screen keeps its table

#### Scenario: A guest's request reaches the host
- **WHEN** a raw clear request from a guest's number reaches the host
- **THEN** it is ignored and the host sends no answer

#### Scenario: The host clears the table
- **WHEN** the host confirms Clear Table
- **THEN** every screen in the room shows the same empty table with the same new number, and the battle log names who cleared it

#### Scenario: New marks after the host's clear
- **WHEN** the host has cleared the table, both players pin new rulers, and either guest of the room loses the connection and returns
- **THEN** the new rulers are still there

#### Scenario: The guest's copy after the host is gone
- **WHEN** the host has gone for good and the guest keeps the copy of the table
- **THEN** Clear Table works there as offline

#### Scenario: A guest wants to load
- **WHEN** a connected guest presses Load
- **THEN** a notice says that only the host can load, and no file is asked for

### Requirement: A message with an old number does nothing
Every message that changes the table or asks or answers something about it SHALL carry the number of the table it was
written for. A message with an older number SHALL be dropped at the receiver: no unit changes, no question opens, no
open question is answered or closed, no vote is counted, and the turn stays where it is. Presence (cursor, camera,
chat, names, the list of players) and the check of versions at the door SHALL NOT need a number.

#### Scenario: A late yes
- **WHEN** a guest agrees to a new board proposed for one table, and the host has loaded another game before the answer arrives
- **THEN** no board is laid, and a proposal that is open for the new table stays open

#### Scenario: A late roll
- **WHEN** a player answers a defence roll after the host has cleared the table
- **THEN** the answer is dropped, and nothing is written to the battle log of the new table

#### Scenario: A message for a table that is still on its way
- **WHEN** a guest receives a message with a newer number than the table they show, for example from another guest
- **THEN** it waits until the table with that number stands, and is dropped if a still newer table arrives first

### Requirement: The newest table wins
When the host replaces the table again while a guest still builds the one before, the guest's table SHALL stop
building the older one and build the newest. Each time the host sends a full table it SHALL name that attempt, and
only the report for the latest attempt SHALL count as standing.

#### Scenario: Two loads in a row
- **WHEN** the host loads game A and then game B while the guest still builds A
- **THEN** the guest ends with game B, the host hears "stands" for B only, and no question of A is left

#### Scenario: The same table, built twice
- **WHEN** a guest returns, loses the connection while building, returns again, and the report of the first attempt arrives late
- **THEN** play stays closed until the second attempt stands

### Requirement: A Ready vote counts for one table, one army and one player
A Ready vote SHALL carry the table number, the version of that player's army and their seat. It SHALL be void on all
screens when the number rises, when the army changes, or when the seat goes to somebody else, and a voided vote's
owner SHALL read "The table has changed. Press Ready again." Votes and withdrawals of one player SHALL take effect in
the order they were pressed.

#### Scenario: Ready, then another game is loaded
- **WHEN** the host has pressed Ready, loads another game that is still in deployment, and the guest presses Ready there
- **THEN** the battle does not start, and the host's button shows Ready, not Cancel Ready

#### Scenario: The guest was ready
- **WHEN** the guest has pressed Ready, the host loads another game, and the host presses Ready
- **THEN** the battle does not start until the guest has pressed Ready on the new table

#### Scenario: A vote from before the load arrives late
- **WHEN** a guest's Ready for the old table reaches the host after the load
- **THEN** it is dropped, and the guest's button shows Ready on the new table

#### Scenario: The army is replaced after Ready
- **WHEN** a player presses Ready and replaces their army on the same table, and the vote for the first army arrives after the second army
- **THEN** both screens show them as not ready until they press Ready again

#### Scenario: Ready and Cancel Ready in a hurry
- **WHEN** a guest presses Ready and at once Cancel Ready
- **THEN** both screens show them as not ready

### Requirement: The host alone starts the battle
Each player's table SHALL check that player's own tray when they press Ready. When the last vote is in, the host SHALL
check its own table and all votes once more: every army has arrived completely, and no unit that must be on the table
is still on a tray. Only then SHALL the host start the battle, for all screens at once. While an army is still
arriving the host SHALL keep the votes and check again when it stands. After the start no vote SHALL be left.

#### Scenario: The last vote arrives during an import
- **WHEN** both players have pressed Ready and the host is still building the guest's army
- **THEN** the battle starts once, on both screens, after the army stands, if both votes are still given

#### Scenario: A unit is on the tray at the host
- **WHEN** both votes are in and the host's table shows a unit on a tray that must be deployed
- **THEN** the battle does not start, and the player who owns that unit is asked for Ready again

### Requirement: The start waits for a player who is away
While the connection of a player with a seat is lost, the host SHALL NOT start the battle until that player's table
stands again or 25 seconds after the loss are over, and the host's screen SHALL say whom the start waits for. A player
who is connected again by then has 60 seconds from the return for the table. After that time the host SHALL count the
votes, armies and trays of the players who are there.

#### Scenario: The host is ready while the guest is away
- **WHEN** the guest's connection is lost during deployment and the host presses Ready ten seconds later
- **THEN** the battle does not start, and the host reads that the table waits for the guest

#### Scenario: Back before the time is over
- **WHEN** the same guest's table stands again after 20 seconds
- **THEN** the battle starts only when the guest has pressed Ready too

#### Scenario: Not back in time
- **WHEN** the guest is still away 25 seconds after the loss, and every player who is there has pressed Ready
- **THEN** the battle starts, once

#### Scenario: A late report of the table before
- **WHEN** the guest is lost a second time, and the report that the first return's table stands arrives only then
- **THEN** the start still waits for the guest

#### Scenario: Another game is loaded meanwhile
- **WHEN** the guest is back in time, and the host loads another game before the guest's table stands
- **THEN** the loaded table has 60 seconds of its own, the start waits no longer than that, and a table that stands later plays on

### Requirement: No battle begins on the way back
While the connection of a table to its room is on its way back, that table SHALL NOT start the battle, neither by a player's
press nor because the time of another player ends. A press SHALL be answered with the reason. A start that came due meanwhile
SHALL be made when the connection is back. A player who leaves the room meanwhile has a table of their own again.

#### Scenario: The host's connection breaks as well
- **WHEN** the guest is away, the host's own connection breaks, and the host presses Ready before it is back
- **THEN** no battle starts, and the screen says that the connection is waited for

#### Scenario: The guest's time ends while the host is away
- **WHEN** the host has pressed Ready, and the 25 seconds of the lost guest end before the host's own connection is back
- **THEN** the battle starts once, when that connection is back and every other player who was there is back or waited for

### Requirement: Nothing is built or decided without a number
A player with another game version or another rules version SHALL be refused at the door, as today. A full table that
arrives without a number SHALL NOT be built: the guest's table SHALL ask the host for it again and SHALL stay
read-only until a numbered one arrives. Any other message about the table without a number SHALL be dropped like a
message with an old number.

#### Scenario: An older version knocks
- **WHEN** a player with another game version joins by the room code
- **THEN** they are refused before they receive a table or a seat

#### Scenario: A vote without a number
- **WHEN** the host receives a Ready vote that carries no number
- **THEN** the vote is not counted

#### Scenario: A table without a number
- **WHEN** a guest receives a full table that carries no number
- **THEN** the table on their screen stays as it is, and the numbered one they asked for replaces it
