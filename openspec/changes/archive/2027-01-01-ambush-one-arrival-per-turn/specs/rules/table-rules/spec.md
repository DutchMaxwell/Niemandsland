## ADDED Requirements

### Requirement: Only the unit that arrived leaves the tray in an Ambush turn
In an online game with rules automation, one Ambush turn SHALL admit at most one unit (GFF Advanced Rules v3.6.1 p.13:
the players alternate in placing their units). When a guest's offer ends, every offered unit that is still in reserve and
stands on the table SHALL wait on its owner's army tray again, on every table, and the battle log SHALL name it. A unit
that was not part of that offer SHALL NOT be moved.

#### Scenario: The drop comes too late
- **WHEN** a player puts a unit down or still holds it while the time for the offer runs out
- **THEN** the unit waits on its tray on both tables and the log says it did not arrive

#### Scenario: The link is lost
- **WHEN** the link to the player is lost after the drop and before the confirmation
- **THEN** the host returns the unit to its tray

#### Scenario: Two units are confirmed at once
- **WHEN** one confirmation names two units that both stand whole on the table
- **THEN** neither arrives, the log says only one unit arrives per turn, and the question stays open
