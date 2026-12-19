# rules/ai-deployment Specification

## Purpose

How the rules core chooses AI deployment draws, landing spots, joined-hero footprints and mission friend-reach
placement, failing closed on malformed queries and running on the host only in online rooms.

## Requirements

### Requirement: The rules core decides the AI's deployment draws and spots
On every seat that deploys an AI side (solo, both-AI and the arena) the AI's transport fill, groups, sections and
placement order SHALL be drawn by the rules core (`NmlCore.deploy_fill`, `NmlCore.deploy_order`) on the side's seeded
stream, and every AI unit SHALL land on the spot and model rows the rules core answers (`NmlCore.deploy_place`); the
table SHALL NOT draw or search a deployment spot itself.

#### Scenario: An AI unit lands on the core's spot
- **WHEN** the AI deploys a lone three-model unit on a bare table
- **THEN** its models stand exactly on the rows `NmlCore.deploy_place` answers for that unit, section and objective

#### Scenario: A joined hero rides in the core's footprint
- **WHEN** the AI deploys a unit with a joined hero on a 60 mm base
- **THEN** the query carries the hero's base, and the host and the hero stand on the core's three rows

### Requirement: The mission friend reach is measured on real bases
With a mission's `max_from_friend_in` gate, every AI unit after the side's first SHALL stand with one of its bases
within the reach of a base the side has placed, base edge to base edge.

#### Scenario: Every AI unit after the first stays within reach of a friend
- **WHEN** the AI deploys four units under a 6" friend reach
- **THEN** no unit breaks the gate as `SoloController.gate_violation` judges it

### Requirement: The deployment doors fail closed and only the host places the AI
A malformed deployment query SHALL be answered with an empty result and a reason (`last_error`); the unit is not
placed. A multiplayer guest SHALL NOT place the AI's units; the host decides and sends the positions.

#### Scenario: A malformed query is refused
- **WHEN** `NmlCore.deploy_place` receives text that is not a complete query, or a unit without models
- **THEN** it answers an empty dictionary and `last_error` names the fault

#### Scenario: A guest never places the AI
- **WHEN** the deployment queue asks for a spot on a guest's machine
- **THEN** no unit moves and the decision log says that the host decides
