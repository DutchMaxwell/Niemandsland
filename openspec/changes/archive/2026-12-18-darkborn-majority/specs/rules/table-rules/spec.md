## ADDED Requirements

### Requirement: Darkborn counts the living majority

GF Dark Brothers v3.6.1, Darkborn: “If most models in this unit have this rule”.

From rules epoch 153, Darkborn SHALL require more than half the living models in the
target unit, counting each joined hero once. Until the unit activates and moves that
round, it SHALL reduce enemy shooting range by 4 inches and charge reach by 2 inches,
to a minimum of 6 inches.

#### Scenario: Two carriers and one joined hero without Darkborn
- **WHEN** an enemy targets this unmoved unit with a 12-inch shot or a 12-inch charge
- **THEN** the shot reaches 8 inches and the charge reaches 10 inches

#### Scenario: A casualty leaves a tie
- **WHEN** one carrier dies and the other carrier and the hero survive
- **THEN** Darkborn no longer reduces either distance

#### Scenario: A joined hero is no longer alive
- **WHEN** only the carrier remains alive and the unit has not moved
- **THEN** Darkborn applies and a 7-inch charge reaches 6 inches

#### Scenario: The target moves
- **WHEN** the majority still has Darkborn without its enhancement and the unit activates and moves
- **THEN** neither distance is reduced for the rest of that round

#### Scenario: Enhanced Darkborn
- **WHEN** a qualifying unit with Enhanced Darkborn activates and moves
- **THEN** the reductions still apply

#### Scenario: Earlier recording
- **WHEN** a game recorded at epoch 152 replays the two carriers and the living hero without Darkborn
- **THEN** the shot and the charge both retain their original 12-inch reach
