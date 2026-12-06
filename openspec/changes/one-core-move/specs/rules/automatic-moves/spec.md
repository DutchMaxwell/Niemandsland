## ADDED Requirements

### Requirement: The rules core places every automatic move
NACHTMAHR's moves (Advance, Rush, a move away, a move to an objective, a charge) and the table's automatic moves of any
unit (consolidation, the separation move after melee, Hit & Run) SHALL end where the rules core places them, at every
seat type: solo, the AI seat of an online room and both-AI games. The table SHALL only land the models, send them to the
other machine and write the battle-log lines.

#### Scenario: NACHTMAHR advances to an objective
- **WHEN** NACHTMAHR advances a unit toward an objective
- **THEN** every model ends on the spot the rules core placed it, and the core's placement checker finds the landing legal

#### Scenario: A melee winner consolidates
- **WHEN** a unit wins a melee and consolidates
- **THEN** its models end where the rules core placed them, on both machines of an online room

### Requirement: A move the rules core refuses holds the unit
When the rules core refuses an automatic move, the unit SHALL stay where it stands and one battle-log line SHALL name
the unit and the reason. The table SHALL NOT move the unit on its own.

#### Scenario: The core refuses an Advance
- **WHEN** the rules core refuses NACHTMAHR's Advance for a unit
- **THEN** no model of the unit moves, and the battle log names the unit and why it holds

### Requirement: The rules core judges a charge declaration
Whether a charger's corridor reaches contact within its charge band SHALL be decided by the rules core at both gates on
NACHTMAHR's side: the declaration gate before NACHTMAHR picks a charge, and the charge check that re-gates a charge its
planner adopted (the check the hidden Auto verbs ask too). A player's own charge is dragged by hand and the rules core
checks it already; this requirement does not cover it.

#### Scenario: Every corridor ends short
- **WHEN** every corridor from a charger to its target ends short of contact within the band the core judges
- **THEN** the charge is refused and the line says the corridor cannot reach contact within that band

### Requirement: A declined decision holds NACHTMAHR's unit
In a shipped grade, when the rules core's search declines to decide a unit's activation, the unit SHALL hold and one
battle-log line SHALL name the core's reason; the table SHALL NOT decide the activation with a search of its own.

#### Scenario: The core search declines
- **WHEN** the rules core's search declines a unit's activation at Albtraum
- **THEN** the unit holds and the battle log names the reason

### Requirement: Albtraum plays the core search whenever the rules core is up
At the Albtraum grade, NACHTMAHR SHALL run the rules core's search (`planner_v0`) whenever the rules core is up, using
the packed brain when loaded and the core's hand leaf when the brain is absent. The grade picker and game-start line
SHALL name the core search rather than the decision tree when the packed brain did not load.

#### Scenario: Albtraum starts without its packed brain
- **WHEN** a player starts a solo game at Albtraum with the rules core up and no packed brain loaded
- **THEN** NACHTMAHR resolves to `planner_v0` (core search with the hand leaf) and the picker line says it plays the core search
