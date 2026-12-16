## ADDED Requirements

### Requirement: Regeneration against Dangerous Terrain

From rules epoch 156, on the table and in simulation, a unit where most
models have Regeneration SHALL roll one D6 per wound caused by Dangerous
Terrain. Each 5+ SHALL ignore one wound before allocation. The battle log
SHALL record exactly one Regeneration line per ignored wound. A once-only
Regeneration grant SHALL be spent as for an attack when the test causes
at least one wound, regardless of how many remain.

#### Scenario: Two of three wounds are ignored
- **WHEN** an eligible unit rolls three 1s for Dangerous Terrain followed by 4, 5 and 6 for Regeneration
- **THEN** only one wound remains for allocation and morale
- **AND** the battle log records two ignored wounds on separate lines

#### Scenario: A grant prevents the only wound
- **WHEN** a unit with a once-only Regeneration grant suffers one terrain wound and rolls a 5
- **THEN** the grant is spent once and the battle log records one ignored wound
- **AND** no wound needs allocation and no wound triggers morale

#### Scenario: No terrain die shows a 1
- **WHEN** a unit with a once-only Regeneration grant passes every terrain die
- **THEN** it keeps the grant and rolls no Regeneration dice

#### Scenario: No majority
- **WHEN** exactly half the models have Regeneration and the unit suffers a terrain wound
- **THEN** the wound proceeds to allocation without a Regeneration roll

### Requirement: Earlier Dangerous Terrain replays

Every recording below epoch 156 SHALL replay byte for byte as before.

#### Scenario: A previous recording includes a terrain wound
- **WHEN** a pre-156 recording replays a failed terrain die for a unit with Regeneration
- **THEN** no Regeneration die is drawn and the original grant state, wounds, log and subsequent rolls are preserved
