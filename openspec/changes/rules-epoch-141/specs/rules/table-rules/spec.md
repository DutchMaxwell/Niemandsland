## ADDED Requirements

### Requirement: Indirect lifts sight-blocker cover on Takedown picks
From rules epoch 141, when a Takedown shot fires indirectly under rules 3.6 (a held Indirect weapon, or a shot against
a target carrying an Indirect mark), cover granted to the targeted model by sight-blocking terrain or an intervening
unit SHALL be lifted and logged, while cover from standing inside cover terrain SHALL remain.

#### Scenario: Sniped model behind a wall under Indirect
- **WHEN** a Takedown weapon fires with rules-3.6 Indirect (held, or against a target carrying an Indirect mark) at a
  model standing in the open behind a sight-blocking wall or screening unit
- **THEN** the targeted model does not receive cover from the sight blocker, saves without the +1 cover bonus, and the
  battle log records that Indirect ignores cover from sight blockers

#### Scenario: Sniped model inside cover terrain under Indirect
- **WHEN** a Takedown weapon fires with rules-3.6 Indirect at a model standing inside cover terrain behind a sight
  blocker
- **THEN** the targeted model keeps its +1 Defense cover bonus from the terrain

#### Scenario: Non-Indirect Takedown behind a sight blocker
- **WHEN** a non-Indirect Takedown weapon (or a moved Indirect weapon that requires Hold) fires at a model standing in
  the open behind a sight-blocking wall or screening unit
- **THEN** the targeted model keeps its +1 Defense cover bonus from the sight blocker

#### Scenario: Recorded games below epoch 141 replay unchanged
- **WHEN** a recorded game stamped at rules epoch 140 or lower replays an Indirect Takedown volley against a screened
  model
- **THEN** the core replays the volley using the pre-epoch-141 Takedown cover behaviour byte-identically
