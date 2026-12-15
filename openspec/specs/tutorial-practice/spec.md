# tutorial-practice Specification

## Purpose

Keep Classic and Trial by Fire playable with current practice armies, reachable controls and
progress that distinguishes skipped lessons from completed ones.

## Requirements

### Requirement: Reachable Continue
Trial by Fire SHALL show Continue whenever the step requires a press, regardless of condition
order, and hide it otherwise. A press SHALL NOT bypass any other requirement of the step.

#### Scenario: Review a fight
- **WHEN** a player reaches pile-in, strike-back or consolidation in Melee
- **THEN** each step offers Continue and waits for both the required event and a press

#### Scenario: Inspect and recover
- **WHEN** a player presses Continue before viewing the leader or before the Shaken unit has acted and recovered
- **THEN** the corresponding Morale step stays open until all its conditions hold

### Requirement: Reachable Classic controls
Classic SHALL keep its prompt, skip and exit actions visible and usable at 1280 × 720 and
1920 × 1080. Using one of them SHALL NOT also activate a table control.

#### Scenario: Start Game outside the visible panel
- **WHEN** the movement trails lesson asks for Start Game with the panel scrolled away from it
- **THEN** the player can see how to reach Start Game and can skip or leave without advancing a round

### Requirement: Practice armies
The two player variants and the opponent SHALL each import at 875 points with the selected
equipment and unit prices for edition 3.6.1. Combined units and attached leaders SHALL survive
a save and reload with those selections.

#### Scenario: Load the full opponent
- **WHEN** the player inspects the full opposing army
- **THEN** the Snipers carry the paid replacement, charged once for the squad

#### Scenario: Choose a player army
- **WHEN** the player compares the ordinary and caster variants
- **THEN** only the caster variant provides the practice spellcaster and both show the same total

### Requirement: Prepared practice tables
Classic and all populated Trial by Fire scenarios SHALL open with coherent units and current
3.6.1 equipment and costs for the units present. Classic SHALL use the caster variant.
The two setup exercises SHALL still begin without units.

#### Scenario: Practise spells
- **WHEN** the player follows the Classic spell prompts on a fresh board
- **THEN** the player can preview a spell and change the caster's tokens on that board

#### Scenario: Load a drill
- **WHEN** the player opens a prepared chapter
- **THEN** no starting formation is flagged out of coherency and the intended targets, wounds, terrain and objectives remain available

### Requirement: Assisted finale
Trial by Fire SHALL describe its finale as an assisted first game in English before the first
activation. It SHALL retain the smaller forces and easiest solo opponent without changing the
player's saved difficulty.

#### Scenario: Enter the finale
- **WHEN** the player reads the finale introduction
- **THEN** it explains that the player's side has extra help and the full practice lists are not in use

### Requirement: Skipping and replay
Each track SHALL keep new skips apart from completions, preserve prior completions, assessment
answers and access to lessons, and retain progress on exit. A clean replay SHALL count as
completion. A later skip SHALL NOT undo a completion.

#### Scenario: Skip Classic basics
- **WHEN** a player accepts the initial skip offer or skips a Classic lesson and reopens the game
- **THEN** each newly skipped lesson remains playable without earning a completion

#### Scenario: Skip any step
- **WHEN** a player skips a step and finishes the rest of a new chapter or skips its only step
- **THEN** the chapter is recorded as skipped and no completion is awarded

#### Scenario: Return with old progress
- **WHEN** a player opens either track with an older progress file
- **THEN** all previously completed lessons still count and the other track is unchanged
