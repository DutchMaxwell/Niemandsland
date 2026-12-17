## ADDED Requirements

### Requirement: Post-melee charger separation reaches 1 inch (if possible)

From rules epoch 146, when neither unit is destroyed after melee, the charging chain SHALL move
straight back the minimum legal distance that ends at least 1" base-edge away from every enemy.
When blocked from reaching 1", it SHALL take the legal backward spot with the largest enemy gap
(never moving toward the enemy), or stay put if none exists. Human `post_melee` validation SHALL
accept that minimum separating distance even past 1".

#### Scenario: Asymmetric casualties without flank wrap
- **WHEN** a charging unit loses models on one end during melee so its centroid shifts laterally relative to the
  surviving defender line, and a 1" straight pullback clears every enemy base by at least 1"
- **THEN** the automatic pullback ends with every surviving charging model at least 1" base-edge away from every enemy
  model, rather than sliding diagonally along the centroid vector into a sub-1" gap

#### Scenario: Defender pile-in wraps around the charger's flanks
- **WHEN** a defending unit piles in around the charger's flanks so that no move of 1" or less can separate the outer
  charging models by 1" from both front-rank and flanking defenders, and open table lies behind the charger
- **THEN** the automatic pullback moves the charging unit back the minimum legal distance greater than 1" needed to end
  at least 1" base-edge away from every living enemy model, and the human `post_melee` validation accepts a legal drag
  within that minimum distance

#### Scenario: Pullback partially blocked by terrain, table edge, or other units
- **WHEN** impassable terrain, walls, the table edge, or other units prevent any legal backward placement at 1" or more
  from enemies, while a shorter legal backward spot exists
- **THEN** the charging unit moves back to the legal backward position that maximizes its base-edge gap to enemies and
  never moves toward the enemy

#### Scenario: Completely boxed in with no legal backward move
- **WHEN** terrain, table edges, or surrounding units leave no legal backward placement for the charging unit
- **THEN** the charging unit stays in place and logs that no legal spot allows moving back 1"

#### Scenario: The pullback is the charger's move after melee
- **WHEN** a charger with Retreating Strike ends its pullback within 3" of an enemy unit
- **THEN** its Retreating Strike resolves at the end of the pullback, once per round, and a Hit & Run step after it
  strikes no second time

#### Scenario: Earlier recordings
- **WHEN** a game recorded before rules epoch 146 replays
- **THEN** the earlier centroid-aimed 1" `plain_move` pullback and `apply_post_melee` 1" cap replay byte for byte
