## ADDED Requirements

### Requirement: Unit coherency is judged by the rules core
The table's coherency check (the end-of-activation warning, the unit dock badge and the coherency visualiser) SHALL
read `NmlCore.unit_coherency`: one uninterrupted chain of 1" links (3" between models whose standing heights differ by
more than 1"), every model within the unit's chain (9", or its rules book's skirmish chain) of all others. A model
outside the largest link group is out of coherency; on a tie the group holding the unit's first model is the chain.

#### Scenario: A model outside the chain is named
- **WHEN** a human unit ends its activation with one model more than 1" from the rest on the same level
- **THEN** the battle log warns that the model is out of coherency and names the gap to the nearest model of the chain

#### Scenario: A turned oval base is measured as it stands
- **WHEN** two oval bases are turned so their long axes face each other and stand 0.8" apart edge to edge
- **THEN** the unit is coherent, as the measuring tool reads the same gap

#### Scenario: The visualiser draws the core's links
- **WHEN** the coherency visualiser shows a torn unit
- **THEN** it draws a green line for every pair the core reads as linked and a red line to the nearest chain model for each isolated model
