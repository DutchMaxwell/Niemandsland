## ADDED Requirements

### Requirement: A joined hero can supply the ranged Takedown choice

GF Core Rules v3.6.1 p.2, Hero, lets a hero “deploy as part of one multi-model unit without
another Hero”. GF Human Inquisition v3.6.1, Takedown, says “This model may pick any model in
the target unit as its individual target for this weapon's attacks”.

For a living joined hero with ranged Takedown against two or more living models, the core
SHALL accept the usual model pick under the host unit's choice key.

#### Scenario: An AI unit fires with a joined hero
- **WHEN** Cyborg Henchmen shoot a multi-model target and only their joined Surveillance
  Ministry Assassin carries a ranged Takedown weapon
- **THEN** the automatic pick and the volley resolve without a refusal for a missing choice

#### Scenario: A human selects a model
- **WHEN** the same unit's player chooses a living target model for the hero's attack
- **THEN** the hero's Takedown attack resolves against that model before the other weapons

#### Scenario: No eligible pick
- **WHEN** there is only one living target model or no living shooter with a ranged Takedown profile
- **THEN** no ranged Takedown model choice opens and the unit's ordinary shots can still resolve
