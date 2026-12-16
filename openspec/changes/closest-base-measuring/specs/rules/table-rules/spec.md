## ADDED Requirements

### Requirement: Closest bases determine range and proximity
From epoch 159, table and simulation SHALL use the closest points of the closest eligible living models' bases in Grimdark Future, Grimdark Future Firefight, Age of Fantasy, Age of Fantasy Skirmish and Age of Fantasy Regiments. A gap SHALL be in range exactly when it is at most the reach. Every replay below 159, including unstamped games, SHALL remain byte-identical.

Examples use inches on level ground with reach R and all other prerequisites met.

#### Scenario: Spell target
- **WHEN** the only enemy is 18.5 from the casting origin by centre and 17.5 by base
- **THEN** an 18-inch damage spell can target it

#### Scenario: Cast origin through a conduit
- **WHEN** only a steady conduit can reach the target and the conduit is R + 0.5 from the caster by centre and R − 0.5 by base
- **THEN** the caster can use that conduit as the origin

#### Scenario: Interference
- **WHEN** an enemy caster with a token is 18.5 from the caster by centre and 17.5 by base
- **THEN** it can spend the token to reduce the casting roll

#### Scenario: Caster boost
- **WHEN** an allied caster with a token is 18.5 from the caster by centre and 17.5 by base
- **THEN** it can spend the token to boost the casting roll

#### Scenario: Battery funds a cast
- **WHEN** the caster lacks one token and a steady Spell Accumulator with one token is 12.5 away by centre and 11.5 by base
- **THEN** the caster can pay for the spell using that token

#### Scenario: Mend
- **WHEN** the only wounded friendly model is 3.5 from a Mend bearer by centre and 2.5 by base
- **THEN** Mend selects that model within its 3-inch reach

#### Scenario: Utility buff
- **WHEN** an ally is R + 0.5 from the granting unit by centre and R − 0.5 by base with no relay
- **THEN** the ally is available for the buff

#### Scenario: Precision Spotter
- **WHEN** the player picks a visible enemy R + 0.5 from the spotter by centre and R − 0.5 by base
- **THEN** Precision Spotter accepts the pick

#### Scenario: Artillery reposition pick
- **WHEN** the only eligible artillery is 6.5 from the granting unit by centre and 5.5 by base
- **THEN** the 6-inch reposition ability can select it before it moves

#### Scenario: Individual shooters in no-dice resolution
- **WHEN** two stationary models with one 18-inch attack each are 17.5 and 18.6 from the target by centre and 16.5 and 17.6 by base
- **THEN** the simulation counts both attacks when resolving wounds without dice

#### Scenario: Table lender choices
- **WHEN** the table offers boost choices and a steady Spell Accumulator with a token is 12.5 from the caster by centre and 11.5 by base
- **THEN** the prompt includes that lender within its 12-inch reach

#### Scenario: Retreating Strike
- **WHEN** enemies A and B on opposite sides are 4.2 and 5 from the retreating unit by centre and 3.2 and 2.5 by base respectively
- **THEN** Retreating Strike selects B and passes its 3-inch reach check

#### Scenario: Closest valid target bonus
- **WHEN** valid enemies A and B are 8 and 7 from the attacker by centre and 5 and 6 by base respectively
- **THEN** shooting or charging A earns the closest valid target bonus

#### Scenario: Instinctive
- **WHEN** the only enemies A and B are 8 and 7 from the attacker by centre and 5 and 6 by base respectively
- **THEN** attacking A earns the Instinctive hit bonus
