## ADDED Requirements

<!-- Sources: ADV = AoF: Regiments Advanced Rules v3.6.1, printed page numbers; only numbers, rule names and our own
encoding here, never rule text. Each requirement carries an id (RG-nn) that a test maps to (task 8.6). Every rule below is
gated by its own pending rules epoch (design.md, Epochs) AND by the unit being a block (RG-01). -->

### Requirement: (RG-01) A Regiments unit with a facing is a block in the rules core
A unit of game system `aofr` whose plain state carries a facing SHALL be a regiment block in the rules core, with a
centre, a facing angle, a frontage, a starting frontage and the half extents of its rectangle. A unit without a facing,
or of any other game system, SHALL NOT be a block, and every Regiments rule below SHALL read nothing for it. The facing is
the angle of the unit's front in the table plane (yaw = Godot `rotation.y`, front = local +Z, the unit's right = local -X).

#### Scenario: An old record has no facing
- **WHEN** an `aofr` record made before this change, without facing fields, is replayed
- **THEN** no unit is a block, and the replay is byte-identical to its recording

#### Scenario: A GF unit carries a yaw
- **WHEN** a `gf` unit's plain state carries a facing value
- **THEN** it is not a block and no Regiments rule applies to it

### Requirement: (RG-01b) A block's frame ends at its last occupied rank and is anchored at its front edge
A block's frame SHALL be a rectangle of its full frontage, ending at the rear edge of its last occupied rank; a short
last rank counts at full width and an emptied rank never counts. The frame is only the move and pivot frame: every
distance SHALL be measured from the block's real bases, never from an empty corner of the frame. The anchor SHALL be the
centre of the front edge, kept with the facing and starting frontage in the plain state, never derived from the
surviving models.

#### Scenario: Back-row casualties keep the front
- **WHEN** a block 5 wide and 3 deep loses 6 models from the back
- **THEN** its front edge stays where it was and its rectangle now ends at the rear of its second rank

#### Scenario: A short last rank
- **WHEN** a block 5 wide has 7 models
- **THEN** its frame is 5 bases wide and 2 ranks deep

#### Scenario: An enemy at the empty corner
- **WHEN** an enemy model stands 0.5" from the empty corner of a block's short last rank and 1.2" from its nearest base
- **THEN** the block is not within 1" of that enemy

### Requirement: (RG-01c) A short last rank stands in the files of the full ranks
The models of a short last rank SHALL stand in the files of the full ranks, edge to edge and corner to corner with the
rank in front (ADV p.6). They SHALL take the files centred on the frontage; when that centre falls between two files,
the rank SHALL shift half a file toward the unit's own left. Casualties come off this rank (RG-28), so the anchor and the
front ranks never move.

#### Scenario: Two models behind five
- **WHEN** a block 5 wide has 7 models
- **THEN** the 2 models of the last rank stand behind the second and third files from the unit's left

#### Scenario: Three models behind five
- **WHEN** a block 5 wide has 8 models
- **THEN** the 3 models of the last rank stand behind the second, third and fourth files

### Requirement: (RG-02) The four arcs are drawn from the block's corners
A block SHALL have four arcs - front, left flank, right flank, rear - bounded by the block's edges and by rays at 45
degrees out of its four corners (ADV p.5, text and facing diagram). A point on a ray out of a front corner
SHALL count to the front arc; a point on a ray out of a rear corner SHALL count to the flank. Left and right SHALL be named in the unit's own frame.

#### Scenario: A model straight ahead of an end file
- **WHEN** an enemy model stands 2" straight ahead of the leftmost front model of a block 5 wide and 2 deep
- **THEN** it is in the block's front arc (a centre apex would wrongly call it flank)

#### Scenario: A model on the corner ray
- **WHEN** an enemy model's centre lies exactly on the 45-degree ray out of a front corner
- **THEN** it is in the front arc

#### Scenario: A model on the rear corner ray
- **WHEN** an enemy model's centre lies exactly on the 45-degree ray out of a rear corner
- **THEN** it is in the flank arc on that side

### Requirement: (RG-03) A Regiments unit stands in the book formation in automated play
In rules-automated play a block's frontage SHALL be 5 when its starting size is a multiple of 5, else 3 when it is a
multiple of 3, 1 for a single model, else the smaller of 5 and its size; a combined unit of 2x5 stands 5 wide and of 2x3
stands 3 wide (ADV pp.6-7). The book formation is fixed in rules play; the B-key
frontage cycle stays in the sandbox (the optional Large Formations rule that widens rows is not part of this change).

#### Scenario: Ten, six and fifteen models
- **WHEN** units of 10, 6 and 15 models are set up for an automated game
- **THEN** they stand 5x2, 3x2 and 5x3

#### Scenario: The B-key cycle in automated play
- **WHEN** a player presses B on a regiment in a rules-automated game
- **THEN** the frontage does not change and a line names the 3.6.1 formation rule

### Requirement: (RG-04) Full rows count models and fitting heroes
A block's full rows SHALL be the whole number of times its starting frontage (before heroes) fits into its living
non-hero models plus the footprint-equivalent of a joined hero whose base fits the front row; a hero whose base does not
fit SHALL add 0, or 1 once only the last row remains; a unit that started with one model SHALL always have 1 full row
(ADV pp.6, 11).

#### Scenario: The book example
- **WHEN** a block that started 5 wide has 10 living models, and its opponent has 8
- **THEN** the first has 2 full rows and the second 1

#### Scenario: A Hero beside the block
- **WHEN** a block that started 5 wide has a Hero beside it, and first 9 and later 4 of its own models are alive
- **THEN** it has 1 full row with 9, where the Hero adds nothing, and 1 full row with 4, where the Hero makes the fifth

### Requirement: (RG-05) The two front rows are the first two rows after closing ranks
A block's front-row models SHALL be the models in layout slots 0 to 2 x frontage - 1 after casualties close the ranks; a
joined hero whose base fits SHALL stand in the front row (ADV pp.6, 10). The rows SHALL be read from the living models at
the moment a rule asks, never from the rows the block had when the melee began. A Hero beside the block stands in neither
row; RG-29c says where it is counted with them.

#### Scenario: Fifteen models five wide
- **WHEN** a block of 15 models stands 5 wide
- **THEN** 10 models are front-row models

#### Scenario: Losses are read at once
- **WHEN** a block of 15 and a block of 10 models, both 5 wide, each lose 3 models
- **THEN** the first still has 10 front-row models and the second has 7

### Requirement: (RG-06) A Hold may turn the block in place
On a Hold action a block SHALL be allowed one pivot of up to 180 degrees about its centre and no translation (ADV p.8).

#### Scenario: Hold and turn
- **WHEN** a block on Hold pivots 150 degrees
- **THEN** the pivot is legal, the centre stays, and the battle log names the pivot and its degrees

#### Scenario: Hold and step
- **WHEN** a block on Hold is moved 1" ahead
- **THEN** the move is refused with a reason naming the Hold action

### Requirement: (RG-07) An Advance moves straight with one pivot of up to 90 degrees
On an Advance a block SHALL move straight ahead up to its move band, or straight sideways or back up to half its band,
with one pivot of up to 90 degrees anywhere along the move (ahead, pivot, ahead). The band SHALL include Musician (+1"),
Fast (+2") and Slow (-2") (ADV pp.7-8, 15-17).

#### Scenario: Ahead, pivot, ahead
- **WHEN** a 6" block advances 3", pivots 60 degrees, then advances 3"
- **THEN** the move is legal and the end pose is the block's new pose

#### Scenario: Sideways too far
- **WHEN** a 6" block advances 4" straight sideways
- **THEN** the move is refused with a reason naming the half-move limit for sideways and back

#### Scenario: Two pivots
- **WHEN** a block pivots twice in one Advance
- **THEN** the move is refused

### Requirement: (RG-08) A Rush and a Charge move ahead with one pivot of up to 90 degrees
On a Rush a block SHALL move only ahead, up to its Rush band, with one pivot of up to 90 degrees. On a Charge it SHALL move
ahead with one pivot of up to 90 degrees plus the alignment of RG-16; when the target becomes unreachable it may finish
the move in the same direction (ADV pp.8, 10).

#### Scenario: A sideways Rush
- **WHEN** a block on Rush moves 2" sideways
- **THEN** the move is refused with a reason naming Rush moves ahead only

### Requirement: (RG-09) A pivot turns about the centre, costs no distance and ends on a legal place
A pivot SHALL turn the block about its centre, cost no distance, and ignore terrain and units while turning; the pose it
ends in SHALL be a legal standing place for every model (ADV p.8).

#### Scenario: A pivot through a wall
- **WHEN** a block pivots 90 degrees past a wall corner and ends clear of it
- **THEN** the pivot is legal and no terrain effect is applied for the turn

#### Scenario: A pivot into a unit
- **WHEN** a pivot would end with a model overlapping another unit's base
- **THEN** the pivot is refused

### Requirement: (RG-10) A block moves as one rigid frame and measures from its real bases
A block SHALL move and pivot as one rigid frame (RG-01b), and SHALL measure distances and collide from its real bases,
each an oriented rectangle aligned with the block: it SHALL never end within 1" of another unit except when charging,
and it SHALL never move through a unit; a straight leg crosses terrain per the shared rules (Difficult caps
the whole move at 6", Dangerous tests the whole unit) (ADV pp.3-4, 8, 14). Units that are not blocks
keep their discs; no other game system changes.

#### Scenario: Flush blocks
- **WHEN** two blocks stand edge to edge after a charge
- **THEN** their measured gap is 0"

#### Scenario: Ending near an enemy
- **WHEN** an Advance would end 0.5" from an enemy unit
- **THEN** the move is refused with a reason naming the 1" rule

### Requirement: (RG-11) Immobile and Cumbersome blocks
An Immobile block SHALL only Hold and MAY use the Hold pivot; it SHALL never be translated or turned by alignment,
consolidation or separation. A Cumbersome block SHALL only Hold or Advance and SHALL NOT shoot after it moved (ADV p.16).

#### Scenario: An Immobile block is charged
- **WHEN** an Immobile block is charged in the flank
- **THEN** the charger aligns to it and the Immobile block neither turns nor slides

### Requirement: (RG-12) A human's regiment move goes through the rules core
In rules-automated play, a human's drag, pivot (R-hold) and charge of a regiment SHALL be checked by the rules core as a
block move; an illegal move SHALL be refused with the core's reason. The pivot SHALL show a ring with a degree readout and
SHALL stop at its limit with a red hard stop. In the sandbox the regiment SHALL move freely as today.

#### Scenario: Pivot past the Advance limit
- **WHEN** a player holds R to turn a regiment on Advance by 120 degrees
- **THEN** the turn stops at 90 degrees, the readout shows 90 and the ring shows the red hard stop

#### Scenario: Cancel restores the pose
- **WHEN** a player cancels a regiment's move after a pivot
- **THEN** the block stands in its pose from before the activation

### Requirement: (RG-13) A block deploys whole and faces across the table
A block SHALL be checked at deployment as one unit: every base fully within its deployment zone and at least 1" from
other units. The opponent SHALL place its blocks only where the check passes, facing straight across the table
toward the enemy edge (AI layer). A hand-placed block that breaks the check SHALL be warned and allowed, like every
hand-placed deployment rule break (`rules/deploy-legality`) (ADV p.7).

#### Scenario: A 20-model block at the zone edge
- **WHEN** a 20-model block is placed with its back row outside the zone
- **THEN** the placement stands with a warning that names the zone breach for the whole block

#### Scenario: The opponent deploys a block
- **WHEN** the opponent deploys a 20-model block
- **THEN** every base lies within its zone, at least 1" from other units, facing the enemy edge

### Requirement: (RG-14) A Regiments Ambush arrives within 1" of a table edge
A Regiments unit with Ambush SHALL arrive within 1" of any table edge, measured like every distance from the closest
point of its closest model's base, with every model on the table and more than 9" from every enemy unit (closest point
to closest point), from round 2 on;
it SHALL NOT seize or contest objectives in the round it arrives (ADV pp.5, 15). A block deeper than 1" can therefore
arrive with its nearest edge at the table edge.

#### Scenario: An Ambush arrival in mid-table
- **WHEN** an `aofr` Ambush unit arrives 20" from every edge
- **THEN** the arrival is refused, naming the edge band

#### Scenario: A deep block at the edge
- **WHEN** an `aofr` Ambush block 4 ranks deep arrives with its rear edge 0.5" from a table edge
- **THEN** the arrival is legal

### Requirement: (RG-15) The charged facing is decided at declaration
The facing a charge hits SHALL be the target's arc that holds the majority of the charger's front-row base centres at
declaration; on a tie, the arc holding the centre point of the charger's front row (ADV p.10). A Hero beside the charging
block counts once, whatever the size of its base (RG-29c). The battle log SHALL name the facing: front, left flank, right
flank or rear.

#### Scenario: A charge from the flank majority
- **WHEN** 3 of the charger's 5 front-row centres lie in the target's left flank arc
- **THEN** the charge hits the left flank and the battle log says so

### Requirement: (RG-15b) After a charge the rules read the side the charger stands on
The charged side SHALL be the side of the target's block the charger stands against when its charge has ended: the facing
of RG-15 unless that one could not be reached or closed on (RG-16b). RG-18, RG-20, RG-22 and RG-23 SHALL read the charged
side, never the facing named at declaration, for a charge the core searched and for one a player placed. The battle log
SHALL name it, and the declared facing too when the two differ.

#### Scenario: The front is taken
- **WHEN** most of a charger's front row stands in the target's front arc, no place on that front is free, and the charger
  closes on the right flank
- **THEN** the charged side is the right flank: the target does not strike back and tests morale at -1

#### Scenario: A player places a flank charge
- **WHEN** a player drags a block flush against the left flank of an enemy block
- **THEN** strike-back, morale, Brace and Parry answer as for the same charge made by the opponent

### Requirement: (RG-15c) The charged side lasts for one melee
The charged side SHALL hold for the one melee that follows the charge and SHALL NOT be kept in the state; the next charge
finds its own. A charge against a unit that is no block SHALL count as a front charge.

#### Scenario: The side is not remembered
- **WHEN** a block that was charged in the rear is charged in the front by another unit later in the round
- **THEN** in the second melee it may strike back and tests morale without a modifier

### Requirement: (RG-16) A charger aligns flush with the facing it charges
A charging block SHALL end flush against the charged side, after its closing pivot and a sideways shuffle that maximises
the models in contact; the target SHALL realign (pivot to close gaps, then shuffle) only when the charger alone cannot
reach flush contact; when no legal flush pose exists the charger ends as close as possible (ADV p.10). No unreachable
charge SHALL be offered.

#### Scenario: A front charge
- **WHEN** a 5-wide block charges a 5-wide block's front
- **THEN** both front edges are flush and 5 models of each are in contact

### Requirement: (RG-16b) A charge tries every legal way and place before it gives up
A straight leg of the approach SHALL keep the terrain rules of RG-10, and the end pose of either block SHALL be legal for
every real base: inside the table, clear of other units, off impassable ground. A way or place that fails SHALL NOT end
the charge while another is left. The order is: another way or place on the declared facing, then the target's
realignment there, then the other sides in the same order.

#### Scenario: A wall with a way around it
- **WHEN** a wall stands in the straight way to the declared facing and one pivot leads past it within the charge distance
- **THEN** the charge is offered and takes that way

#### Scenario: Impassable ground at the flush place
- **WHEN** the only flush place on the front would put one base on impassable ground
- **THEN** the charger does not stand there: the target realigns, or the charger closes on another side

### Requirement: (RG-16c) A player's charge passes the same check
A charge a player places SHALL pass the check of RG-16 and RG-16b. A pose within 0.1" of one the check accepts SHALL be
taken as that pose; any other SHALL be refused with the reason.

#### Scenario: A player's charge that falls short
- **WHEN** a player drops a charging block 0.5" short of every legal end pose
- **THEN** the charge is refused with its reason and the block stands where it was before the drag

### Requirement: (RG-16d) The target's turn reaches the tables and the log
The end poses of both blocks SHALL reach the table, the target's too when it realigned. An Immobile target never realigns
(RG-11); the battle log SHALL say so when that decided the end pose.

#### Scenario: The target has to turn
- **WHEN** a charge ends with the target realigned
- **THEN** both blocks stand flush on both tables of an online game, each with the core's facing

#### Scenario: An Immobile target
- **WHEN** only the target's realignment would close the gap and the target is Immobile
- **THEN** the target keeps its pose and the battle log says why

### Requirement: (RG-17) Only the two front rows strike
In a melee only a block's living front-row models (RG-05) SHALL strike, a fitting hero included, and a Hero beside the
block as one model more (RG-29c) (ADV pp.6, 10-11). The count SHALL be read when the side strikes, so a model lost earlier
in the same melee strikes no more. The battle log SHALL name how many of the unit's models strike when not all do, without
the line about reach. A unit that is no block SHALL keep the reach rule.

#### Scenario: Fifteen models strike with ten
- **WHEN** a 15-model block 5 wide fights in melee
- **THEN** 10 models strike and the log says "Front rows: 10 of 15"

#### Scenario: A loss in the first row
- **WHEN** that block of 15 loses a model of its first row before it strikes
- **THEN** its ranks close, 10 models strike and the log says "Front rows: 10 of 14"

#### Scenario: Striking back after losses
- **WHEN** a 10-model block 5 wide loses 3 models to the charger's strikes and strikes back
- **THEN** 7 models strike and no line about the front rows is written

#### Scenario: A Hero in the row and a Hero beside it
- **WHEN** a 10-model block 5 wide has a joined Hero, once on a base that fits and once on one that does not
- **THEN** with the fitting base 9 models and the Hero strike, with the other base 10 models and the Hero

### Requirement: (RG-17b) The weapons of the front rows strike, by one count
The weapons used in a melee SHALL be those of the models that strike by RG-17: a weapon that only models further back carry
SHALL roll no dice (ADV p.11). The dice, the expected value the opponent plans with and the battle log SHALL use one and
the same count.

#### Scenario: A weapon in the third row
- **WHEN** a 15-model block 5 wide has 3 models with a great weapon and all 3 stand in its third row
- **THEN** no great weapon strikes, and 10 models strike with their own weapons

#### Scenario: The opponent plans with the same count
- **WHEN** the opponent prices a charge by or against a 15-model block 5 wide
- **THEN** its expected value counts the strikes of 10 models

### Requirement: (RG-17c) A block starts with its special models in front
At the start of a game a block's models SHALL stand in this order, first row first: the command group, then the models
that carry another weapon than the unit's own, then the rest. The order SHALL be the same for the table and for a unit
built from a list, and SHALL NOT change who carries what. The book leaves the places to the owner; this order is our
encoding of that choice. It SHALL apply to game system `aofr` only.

#### Scenario: Three great weapons in fifteen
- **WHEN** a list gives 3 of 15 models a great weapon and the unit stands 5 wide
- **THEN** the 3 great weapons stand in the two front rows, strike in melee, and are not the first to fall

#### Scenario: Another game system
- **WHEN** the same unit is imported for `aof`
- **THEN** its models keep the order they have today

### Requirement: (RG-18) A block charged in the flank or rear does not strike back
A block whose charged side (RG-15b) is a flank or the rear SHALL NOT strike back and SHALL gain no fatigue from striking
back; its Counter first strike SHALL NOT apply (ADV pp.10-11, 16). Its owner SHALL NOT be asked. Charged in the front, the
choice stays with the owner.

#### Scenario: A flank charge
- **WHEN** a block is charged in its right flank
- **THEN** it deals 0 hits in that melee, its owner gets no question, and the battle log names why

#### Scenario: Counter against a rear charge
- **WHEN** a block with Counter is charged in the rear
- **THEN** it does not strike first, does not strike back and is not Fatigued by this melee

### Requirement: (RG-19) The melee result adds the enemy's full rows
Each side's melee score SHALL be the wounds it took in the activation (including wounds before the melee) plus Fear plus
the ENEMY's full rows (RG-04); the higher score loses, a tie means nobody tests, and a destroyed unit always loses
(ADV pp.11-12). The battle log SHALL show both sums.

#### Scenario: The book example
- **WHEN** side A took 1 wound and faces 2 enemy full rows, and side B took 0 wounds and faces 1 enemy full row
- **THEN** A scores 3, B scores 1, and A loses

#### Scenario: Losing with no wounds
- **WHEN** a block takes 0 wounds but faces 3 more enemy full rows than it has
- **THEN** it can lose the melee

### Requirement: (RG-20) A flanked block tests morale at -1, at -2 from the rear
A block that lost a melee in which its charged side (RG-15b) was a flank SHALL take its morale test at -1 to the roll, at
-2 when it was the rear; a natural 6 still passes and a natural 1 still fails (ADV p.12). Only the charged block takes the
modifier; a charger that loses SHALL test without it.

#### Scenario: The same roll, front and flank
- **WHEN** a Quality 4+ block rolls a 4 on its morale test
- **THEN** it passes when charged in the front and fails when charged in a flank

#### Scenario: The charger loses
- **WHEN** a block charges an enemy's flank and loses the melee
- **THEN** it takes its morale test without a modifier

### Requirement: (RG-21) Impact rolls for the charger's two front rows
A charging block's Impact SHALL roll only for its living front-row models and a Hero beside the block (RG-29c), the same
models that strike by RG-17, and not when it is Fatigued (ADV p.16).

#### Scenario: A fifteen-model Impact block
- **WHEN** a 15-model block 5 wide with Impact(1) charges
- **THEN** it rolls 10 Impact dice

### Requirement: (RG-22) Brace counts the front rows against a front charge only
Brace SHALL sum its rating over the living carriers in the block's front rows and a carrier beside the block (RG-29c), only
when the charged side (RG-15b) is the front, and not when the block is Fatigued (ADV p.15). Different ratings SHALL add up.

#### Scenario: Ten carriers against a big charger
- **WHEN** a charger with Impact(12) hits the front of a block with ten living Brace(1) carriers in its two front rows
- **THEN** it rolls 2 Impact dice

#### Scenario: A flank charge into Brace
- **WHEN** a Brace block is charged in the flank
- **THEN** no Impact dice are cut

### Requirement: (RG-23) Parry works against a front charge only
Parry SHALL roll its dice only against hits from an enemy that charged the block in its front, the charged side of RG-15b
(ADV p.16). A charger SHALL NOT use its own Parry against the target's strikes back. Where Parry cannot roll, no
choice about it SHALL be offered.

#### Scenario: A rear charge into Parry
- **WHEN** a Parry block is charged in the rear
- **THEN** it rolls no Parry dice

### Requirement: (RG-24) After a melee the survivor may pivot instead of moving 3"
When one side of a melee is destroyed or routs, the other block SHALL either pivot up to 180 degrees or move up to 3" in
any direction as a rigid block; an Immobile block does neither (ADV p.11). The choice SHALL go to the owner as an owner
request; the casualty pick, Counter weapons, effect order and spell interference stay core-decided (ADR 0001). The opponent faces the nearest living enemy (AI
layer).

#### Scenario: The winner turns
- **WHEN** a block destroys its opponent and its owner picks a pivot of 120 degrees
- **THEN** it turns 120 degrees and the battle log names the consolidation pivot

### Requirement: (RG-24b) A consolidation answer is one legal pose of the whole block
The answer SHALL be one turn or one move, never both, and may be none at all. It SHALL end on a legal place and carry the
anchor, every model and a Hero beside the block together. Any other answer SHALL be refused with its reason.

#### Scenario: An answer that breaks the block
- **WHEN** an answer moves a single model, turns and moves, or moves the block 4"
- **THEN** it is refused with its reason and the block stands where it was

### Requirement: (RG-25) A Shaken block may turn up to 90 degrees while it recovers
A Shaken block that spends its activation recovering SHALL be allowed one pivot of up to 90 degrees and then stays idle (ADV p.12); the
choice SHALL go to the owner as an owner request.

#### Scenario: Recover and turn
- **WHEN** a Shaken block recovers and its owner turns it 90 degrees
- **THEN** it turns and stays idle, and the battle log names both

### Requirement: (RG-26) A separating charger moves straight back without turning
When chargers separate after a melee, a block SHALL move straight back to 1" with its facing kept, or to the closest legal
pose when blocked (ADV p.11).

#### Scenario: Separation keeps the facing
- **WHEN** a charging block separates after an undecided melee
- **THEN** its facing is unchanged and it stands 1" from the enemy

### Requirement: (RG-27) Only models with the target in their front arc shoot
A block's model SHALL shoot only when some point of a target model's base lies inside that model's own 45-degree front arc
from its own base corners (boundary inclusive); a target no model has in its arc SHALL NOT be offered; Indirect on Hold
keeps its sight waiver; spells are not filtered (ADV pp.6, 9, 16). The battle log SHALL name how many models
had the target in their front arc when not all did.

#### Scenario: A target behind the block
- **WHEN** the only enemy stands wholly behind a block
- **THEN** the block is not offered a shot at it

#### Scenario: A straddling target
- **WHEN** a target is in the front arc of 3 models of a 5-model block standing in one row
- **THEN** only those 3 models shoot and the log says "Front arc: 3 of 5"

### Requirement: (RG-28) Casualties come from the back row
Casualties SHALL be removed from the back row first; the rules core picks among equal-rank models (ADV pp.9, 11;
ADR 0001 D-PAR1). A human pick is not part of this change.

#### Scenario: A wounded block
- **WHEN** a 10-model block 5 wide loses 3 models
- **THEN** the 3 models come from the back row and the front row stays full

### Requirement: (RG-29) A fitting hero stands in the front row
A joined hero whose base fits the block's front row SHALL stand in it and count as a front-row model and for full rows; a
hero whose base does not fit stands beside the block (RG-29b) and counts per RG-29c (ADV p.6). A base fits when it covers a whole
number of the block's own bases in both directions, is no wider than the starting frontage and stands in full ranks only.
The fit SHALL be read from the living models, so a deep base can lose its place when the ranks behind it are gone.

#### Scenario: A hero on the same base
- **WHEN** a hero on a 25 mm base joins a 25 mm block
- **THEN** it stands in the front row and strikes as a front-row model

### Requirement: (RG-29b) A Hero whose base does not fit stands beside the front rank
A joined Hero whose base does not fit SHALL stand beside the front rank, on the unit's own left, front edges level (ADV
p.6; side and level are our encoding). It SHALL move and turn with the block. Its real base SHALL count for distances,
contact and a legal place, but SHALL change neither the block's frame, its anchor nor its frontage.

#### Scenario: The flank Hero is in the way
- **WHEN** a block turns and only the base of the Hero beside it would end on another unit's base
- **THEN** the turn is refused, and the block's frame is still 5 bases wide

### Requirement: (RG-29c) A Hero beside the block counts once
A Hero beside the block SHALL count as one front-row model in all the block does: strikes (RG-17), Impact (RG-21), Brace
(RG-22) and the majority that decides the charged facing (RG-15). For full rows it SHALL count nothing until only the last
row is left, and one model from then on (RG-04; ADV p.6).

#### Scenario: One Hero through a whole charge
- **WHEN** a 15-model block 5 wide with a Hero with Impact(3) beside it charges the front of an enemy block
- **THEN** the Hero rolls its 3 Impact dice once, 10 models and the Hero strike, and the enemy's score gets 3 full rows

#### Scenario: A large base
- **WHEN** a Hero on a 60 mm base stands beside a block of 25 mm bases that declares a charge
- **THEN** the Hero counts once among the front-row models that decide the charged facing, as a Hero on 32 mm does

### Requirement: (RG-30a) The shared 3.6.1 round and deployment rules hold for a Regiments unit
The shared AoF 3.6.1 rules SHALL play for an `aofr` unit as for an `aof` unit: the side that finished first opens the next
round (ADV p.8), Scouts deploy within 9" and over 9" from non-Scouts (ADV p.17), and Musician (+1"), Fast and
Slow (+-2" / +-4") change the move bands. Pinned by task 0.4.

#### Scenario: A Musician block
- **WHEN** an `aofr` block with a Musician advances
- **THEN** its band is 7" and its Rush band 13"

### Requirement: (RG-30b) The shared 3.6.1 terrain rules hold for a Regiments unit
For an `aofr` unit a Dangerous terrain test SHALL roll the unit's remaining wounds, on a consolidation move too (ADV
p.14; the consolidation case is fixed in 0.3.16 under epoch 178); a move through Difficult terrain SHALL be capped at
6" (ADV p.14); Flying SHALL ignore only Difficult and Dangerous terrain while moving (ADV p.16). Pinned by task 0.4.

#### Scenario: Four models of Tough(2) in Dangerous terrain
- **WHEN** an `aofr` unit of four Tough(2) models activates in Dangerous terrain
- **THEN** it rolls 8 dice

### Requirement: (RG-30c) The shared 3.6.1 objective rules hold for a Regiments unit
For an `aofr` unit a marker SHALL be held within 3" measured from the marker's centre to the closest point of a base (ADV
pp.4-5, 7); a Shaken unit and a unit that arrived by Ambush this round SHALL NOT seize or contest (ADV pp.12, 15). Pinned by task 0.4.

#### Scenario: A base edge at 3"
- **WHEN** the closest point of a model's base is exactly 3" from a marker's centre and no enemy is within 3"
- **THEN** the unit seizes the marker at the end of the round

### Requirement: (RG-31) Every Regiments rule writes a battle-log line
Every Regiments rule the rules core applies (pivot, charged facing, front rows, no strike back, rows in the melee result,
flank morale, Impact rows, Brace, Parry, consolidation pivot, Shaken pivot, separation, front-arc shooting, Ambush edge)
SHALL write one battle-log line that names the rule, and every refusal SHALL name its reason.

#### Scenario: A melee result line
- **WHEN** a Regiments melee is resolved
- **THEN** the log shows each side's wounds taken plus enemy rows, and who loses

### Requirement: (RG-32) Records and other game systems replay unchanged
Every Regiments rule SHALL be gated by its own pending rules epoch AND by the unit being a block (RG-01). A record below an
epoch SHALL replay byte-identically, and a `gf`, `gff`, `aof` or `aofs` game SHALL be identical at every Regiments epoch
(ADR 0002).

#### Scenario: A GF game across a Regiments epoch
- **WHEN** a seeded GF game is played at a Regiments epoch and at the epoch before it
- **THEN** states, logs and dice are equal

### Requirement: (RG-33) The opponent plays legal block moves
The opponent SHALL play every Regiments activation through the block law: its moves, pivots and charges SHALL pass the
same checks as a human's, and it SHALL be offered only reachable charges. The opponent is legal only in this change:
block moves, reachable charges and a Hold pivot toward its shoot target, with the value brain off for `aofr`; seeking
flanks and facing threats are later work.

#### Scenario: Fifty seeded games
- **WHEN** 50 seeded `aofr` games run opponent against opponent
- **THEN** 0 moves are refused by the core's own doors and 0 illegal poses are recorded

### Requirement: (RG-34) Both tables agree on a regiment's facing
In an online game both tables SHALL agree on each regiment's facing (in whole milli-degrees) and frontage; a mismatch
SHALL be reported and healed by re-sending the tray, and a pivot SHALL travel to the other table when it is committed. The
facing travels in the digest rows and the tray batches; a table of an older version is kept out by the existing version
kick, and a game is saved at activation boundaries.

#### Scenario: A pivot online
- **WHEN** a player pivots a regiment and commits the move
- **THEN** the other table shows the same facing within 1 milli-degree

### Requirement: (RG-35) A regiment shows its front in automated play
The table SHALL show each regiment's front with today's arrow at all times, in every mode including rules-automated
play, and on selection all four arcs drawn from the block's corners (RG-02). The pivot control is RG-12.

#### Scenario: Selecting a regiment
- **WHEN** a player selects a regiment
- **THEN** the four arcs are drawn from the block's corners and the front arrow is visible
