## ADDED Requirements

### Requirement: The host numbers the table
In an online room the host's table SHALL carry one number, and only the host SHALL raise it. Loading a game, loading
the same save again, Clear Table and opening a new room SHALL each give a number that this host has not used before. A
lost connection, a return, a joining player and a new board that both players agreed to SHALL NOT change the number.

#### Scenario: The same save is loaded twice
- **WHEN** the host loads a saved game and then loads the same file again
- **THEN** the second table has another number than the first

#### Scenario: A short loss of the connection
- **WHEN** a guest loses the connection and returns while the host has replaced nothing
- **THEN** the number is unchanged, and the guest keeps their pinned rulers, their marks on the ground and their Ready vote

#### Scenario: The table was replaced while the guest was away
- **WHEN** the host presses Clear Table or loads a game while a guest is away, and the guest returns
- **THEN** the guest sees the new table, and no ruler, mark, question or Ready vote of the old table is left on their screen

### Requirement: A clear that is seen live carries the new number
The message that clears a guest's table while they are connected SHALL carry the new number, and the guest's table
SHALL keep it from then on. A later return to the same table SHALL NOT count that clear a second time.

#### Scenario: Clear, play on, then a lost connection
- **WHEN** the host clears the table while the guest is connected, the guest pins a new ruler, and then loses the connection and returns
- **THEN** the new ruler is still there

### Requirement: A guest does not replace the table on their own
In an online room a guest's Clear Table SHALL go to the host as a request. The host SHALL clear the table for everybody
and raise the number once. A guest's Load SHALL be refused with a notice, as today. While a guest is connected, nothing
they press SHALL leave the two screens with different tables.

#### Scenario: A guest clears the table
- **WHEN** a connected guest confirms Clear Table
- **THEN** both screens show the same empty table with the same new number

#### Scenario: A guest wants to load
- **WHEN** a connected guest presses Load
- **THEN** a notice says that only the host can load, and no file is asked for

#### Scenario: Both clear at the same time
- **WHEN** host and guest both confirm Clear Table before either sees the other's
- **THEN** the guest's request names the old number, the host drops it, and the table is cleared once

### Requirement: A message with an old number does nothing
Every message that changes the table or asks or answers something about it SHALL carry the number of the table it was
written for. A message with an older number SHALL be dropped at the receiver: no unit changes, no question opens, no
open question is answered or closed, no vote is counted, and the turn stays where it is. Messages that show only
presence (cursor, camera, chat, names, the list of players) and the check of versions at the door SHALL NOT need a
number.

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
building the older one and build the newest. Only the newest table SHALL be reported to the host as standing.

#### Scenario: Two loads in a row
- **WHEN** the host loads game A and then game B while the guest still builds A
- **THEN** the guest ends with game B, the host hears "stands" for B only, and no question of A is left

### Requirement: A Ready vote counts for one table and one army
A Ready vote SHALL carry the number of the table it was given for. When the number rises, every vote SHALL be void on
all screens before a control can be pressed again. When a player's army changes after their Ready, that player's vote
SHALL be taken back on all screens and the player SHALL be asked for Ready again.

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
- **WHEN** a player presses Ready and then replaces their army
- **THEN** both screens show them as not ready until they press Ready again

### Requirement: The host alone starts the battle
Each player's table SHALL check that player's own tray when they press Ready. When the last vote is in, the host SHALL
check its own table once more: every army has arrived completely, and no unit that must be on the table is still on a
tray. Only then SHALL the host start the battle, for all screens at once. While an army is still arriving the host
SHALL keep the votes and check again when it stands. After the start no vote SHALL be left on any screen.

#### Scenario: The last vote arrives during an import
- **WHEN** both players have pressed Ready and the host is still building the guest's army
- **THEN** the battle starts once, on both screens, after the army stands, if both votes are still given

#### Scenario: A unit is on the tray at the host
- **WHEN** both votes are in and the host's table shows a unit on a tray that must be deployed
- **THEN** the battle does not start, and the player who owns that unit is asked for Ready again

### Requirement: Missing numbers never replace or decide anything
A player with another game version or another rules version SHALL be refused at the door, as today, and never reach
the table. If a table still arrives without a number, the guest SHALL keep the number they know, and the missing
number alone SHALL NOT count as a replaced table. Any other message about the table that carries no number SHALL be
dropped like a message with an old number.

#### Scenario: An older version knocks
- **WHEN** a player with another game version joins by the room code
- **THEN** they are refused before they receive a table or a seat

#### Scenario: A vote without a number
- **WHEN** the host receives a Ready vote that carries no number
- **THEN** the vote is not counted
