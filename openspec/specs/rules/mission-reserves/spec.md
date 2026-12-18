# rules/mission-reserves Specification

## Purpose

How the rules core decides mission reserve arrivals, held-reserve losses at round start and one-time destroyed-unit
recycles on every seat playing a reserves mission while the table throws the requested dice.

## Requirements

### Requirement: The rules core decides the mission reserve rules
On every seat that plays a mission with reserves, the table SHALL throw the arrival dice on the tray and SHALL ask the
rules core who arrives (`NmlCore.mission_arrivals`), whether a side loses its held reserves at a round start
(`NmlCore.mission_reserves_lost`), whether a destroyed unit returns once as a copy (`NmlCore.mission_recycle_due`) and
how many units a deployment phase covers (`NmlCore.deploy_phase_quota`). The table SHALL NOT decide these itself.

#### Scenario: A held unit arrives on the core's answer
- **WHEN** two held reserves throw 5 and 2 in round 3 of a mission that brings reserves on 5+ from round 2
- **THEN** the first unit is marked to arrive this round and the second stays held

#### Scenario: One unit standing keeps the reserves
- **WHEN** a Last Stand side has one unit on the table and a recycled copy in reserve at the start of round 2
- **THEN** the copy stays in reserve

#### Scenario: An arrived copy is destroyed for good
- **WHEN** a recycled copy that has arrived on the table is destroyed
- **THEN** no further copy returns to reserve
