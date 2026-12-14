## ADDED Requirements

### Requirement: Two players alternate Ambush placements

From rules epoch 143, hotseat and online players SHALL alternate successful Ambush placements starting
with the player who activates next. A player with no remaining choice SHALL be skipped.

#### Scenario: Both players have two ready units
- **WHEN** A opens and both players place each of their two ready Ambush units
- **THEN** the placement order is A, B, A, B and each player chooses only their own units

#### Scenario: One player finishes first
- **WHEN** B has no more eligible units and A has two ready Rapid Ambush units and a plain Ambush unit in round one
- **THEN** A may place both in turn and ordinary Ambush units still wait

#### Scenario: A player stops
- **WHEN** a player passes, has no legal spot, is disconnected or times out
- **THEN** that player receives no further offers this round and the other may continue

#### Scenario: A guest finishes without placing a unit
- **WHEN** the guest answers but the host sees no placement of an offered unit
- **THEN** the guest receives no repeat prompt this round

#### Scenario: A mission has reserve rolls
- **WHEN** another Ambush placement is offered after mission reserve rolls
- **THEN** the existing roll results stand and no unit rolls again for that offer

#### Scenario: Earlier recordings
- **WHEN** a hotseat or online recording at rules epoch 142 or earlier replays
- **THEN** each side still gets at most one opportunity that round and the replay is byte-identical
