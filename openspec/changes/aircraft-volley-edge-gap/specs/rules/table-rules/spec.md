## ADDED Requirements

### Requirement: Aircraft volley range after flight

From rules epoch 158, on the table and in simulation, an Aircraft SHALL
test its chosen target after flight using the shortest distance between
the bases of living models in the two units. An otherwise legal volley
SHALL be allowed when that gap is at most the effective weapon range.

#### Scenario: Only the base edges are in range
- **WHEN** an Aircraft with an 18-inch gun finishes its flight with a visible target 18.5 inches away by centre and 17.5 inches away by base edge
- **THEN** it may fire directly at that target without searching for a replacement

#### Scenario: The closest pair is exactly in range
- **WHEN** the closest living target model is 18 inches from the Aircraft by base edge and the rest are farther away
- **THEN** an otherwise legal shot with an 18-inch gun is allowed

#### Scenario: Even the closest bases are too far apart
- **WHEN** the only target is visible but its nearest base edge is 18.1 inches away after flight
- **THEN** an Aircraft armed only with an 18-inch gun cannot fire and rolls no attack dice

### Requirement: Earlier Aircraft replays

Every recording below epoch 158, including one without an epoch, SHALL
replay byte for byte as before.

#### Scenario: The centre distance previously prevented direct fire
- **WHEN** an earlier recording replays a flight where only the base edges were in range
- **THEN** the original direct refusal, fallback decision, battle log and subsequent rolls are preserved
