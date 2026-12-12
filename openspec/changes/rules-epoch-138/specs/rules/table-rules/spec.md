## ADDED Requirements

### Requirement: Every aura grants its base rule
From rules epoch 138, a unit that carries `<X> Aura`, or whose joined hero carries it, SHALL get the rule X in the rules
core, as it does at the table, unless the aura has its own rules entry that already carries its effect; that aura keeps
its entry and its effect counts once.

#### Scenario: An unlisted aura
- **WHEN** a unit carries an aura that has no rules entry of its own, such as `Shielded Aura`
- **THEN** the unit and its joined hero play Shielded

#### Scenario: An aura with its own entry is not counted twice
- **WHEN** a unit carries `Unstoppable when Shooting Aura`, whose rules entry already grants Unstoppable when shooting
- **THEN** the effect applies once, not twice
