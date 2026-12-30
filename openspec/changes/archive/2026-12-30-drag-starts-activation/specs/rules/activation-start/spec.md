## ADDED Requirements

### Requirement: A drag starts the activation of a unit that may start
At a human seat with the rules core, dragging a unit whose activation may start SHALL start it, and a start by drag SHALL
be the same start as pressing Activate: everything this specification says for Activate holds for it. The start SHALL run
only after the held pointer has carried 0.5" over the table, with every figure still at its place, and the drag SHALL then
move the figures from that place. A drag SHALL start nothing whenever Activate would be refused.

#### Scenario: A drag of a unit that has not started
- **WHEN** a player drags their unit, on turn, not yet activated, while no other activation is open
- **THEN** the activation starts, the battle log says the unit begins its activation, and the unit moves within its move limits

#### Scenario: A click
- **WHEN** a player clicks the unit, or lets go before the pointer has carried 0.5" over the table
- **THEN** nothing starts and no figure moves

#### Scenario: Esc or a right click before the start
- **WHEN** a player presses on the unit and presses Esc or the right mouse button before the pointer has carried 0.5"
- **THEN** nothing starts and no figure moves

#### Scenario: The drag ends or waits before the start
- **WHEN** before the pointer has carried 0.5" the button turns out to be let go, the selection changes (a deselect or a lock), or the press missed the table or took in another player's unit
- **THEN** nothing starts; while a text field has the keyboard, the drag waits

#### Scenario: A start is not allowed
- **WHEN** a player drags a unit while another unit's activation is open, or a unit that is off turn, in reserve or already activated
- **THEN** nothing starts and the table gives the same refusal as before

#### Scenario: A joined Hero is grabbed
- **WHEN** a player drags the joined Hero of a unit that has not started
- **THEN** that unit's activation starts, as it does with Activate, and the Hero follows the pointer

#### Scenario: A Regiments block is dragged by its tray
- **WHEN** a player drags the tray of a Regiments unit that may start
- **THEN** its activation starts and the block moves

#### Scenario: Two units are dragged together
- **WHEN** a player selects two units that have not started and drags them together
- **THEN** neither starts, neither moves and the table says to activate first

#### Scenario: A start that asks or waits
- **WHEN** the start asks the player a question, or waits for the host of an online game
- **THEN** no figure is lifted, and once the activation is open the player drags again

#### Scenario: A table without rules automation
- **WHEN** a player drags a unit on a table where the players resolve the rules themselves
- **THEN** the unit moves as before and no activation starts
