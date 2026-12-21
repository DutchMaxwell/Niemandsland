## ADDED Requirements

### Requirement: A Regiments table asks for at least 15 terrain pieces
For game system `aofr` the layout step SHALL ask for at least 15 terrain pieces (AoF: Regiments Advanced Rules v3.6.1,
ADV p.7; the Regiments core rules say 10 or more, the Advanced Rules outrank them). Every other game system keeps its
minimum.

#### Scenario: A generated Regiments layout
- **WHEN** a player lets the generator lay out a table for `aofr`
- **THEN** the layout holds at least 15 terrain pieces

#### Scenario: A GF layout
- **WHEN** a player lays out a table for `gf`
- **THEN** the minimum is unchanged
