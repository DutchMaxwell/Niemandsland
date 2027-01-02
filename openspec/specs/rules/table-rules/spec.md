# rules/table-rules Specification

## Purpose

The rule corrections a player can observe at the table, one requirement per correction. Each correction names the
rules epoch it starts at; a game recorded at an older epoch replays as it was recorded.

## Requirements

### Requirement: A deployed unit stands on its checked formation
From rules epoch 113, a loose unit that is deployed or redeployed SHALL stand on the same formation that was checked
against its deployment zone, so every base that passed the check stays inside the zone.

#### Scenario: A large unit in a small zone
- **WHEN** a unit of sixteen 12.5 mm bases is deployed into a zone that only fits it in a compact formation
- **THEN** every model of the unit stands inside the zone

### Requirement: Charging models close in one by one
From rules epoch 113, every charging model SHALL move up to its charge distance into base contact with a target model,
or as close as possible, on its own route and keeping unit coherency; then every target model not in base contact SHALL
move up to 3" into base contact with a charging model, or as close as possible. No model SHALL move through another base
or a wall, or end on one.

#### Scenario: A wide unit charges a small one
- **WHEN** a unit of twenty models charges a unit of three and the charge distance allows every model to reach
- **THEN** each charging model that can reach a free spot in base contact ends in base contact, not where the unit's formation dropped it

### Requirement: No charging model ends inside an enemy base
From rules epoch 113, a charging model SHALL count as in contact only while it touches a target base without
overlapping it; a model left overlapping SHALL be placed again at a legal spot.

#### Scenario: A charge past a wall
- **WHEN** a unit charges a unit standing just behind a wall end
- **THEN** no charging model's base overlaps a target model's base

### Requirement: A side may delay its activation in every game
From rules epoch 114, a game played by the rules core alone SHALL offer the Delayed Action pass step exactly as the table
does: a side whose unit carries Delayed Action may pass its turn once per round, the pass activates nobody, and the
battle log says so.

#### Scenario: A threatened carrier passes
- **WHEN** a side with a Delayed Action carrier, more units left to activate than the opponent and a threatened prize is to activate
- **THEN** it passes with the table's battle-log line and the opponent activates first

### Requirement: A restored model needs coherency by distance only
From rules epoch 114, a model restored to its unit SHALL be placed at any free spot within coherency distance, even past
a wall or a level step, and the battle log SHALL say when that happened.

#### Scenario: Restored past a wall
- **WHEN** the only free spot within coherency of a reanimating unit lies past a wall
- **THEN** the model is restored there and the log reads "restored by coherency distance alone (past a wall or a level step)"

### Requirement: Skirmish auras grant rules the core plays
From rules epoch 114, Ravage(+1) and Increased Shooting Range SHALL be played as rules in the skirmish games, both on the
unit that carries them and on the units an aura grants them to.

#### Scenario: An aura grants Ravage
- **WHEN** a Rift Daemons of Plague unit stands in the aura that grants Ravage(+1) and fights in melee
- **THEN** the battle log shows Ravage(+1) taking effect

### Requirement: An arriving reserve unit stands on its checked formation
From rules epoch 114, a unit arriving from reserve (Ambush) SHALL stand on the formation that was checked for its arrival
spot, so every base that passed the check stands where it was checked.

#### Scenario: A large unit arrives from Ambush
- **WHEN** a unit of sixteen models arrives from Ambush at a spot checked for its compact formation
- **THEN** every model stands on that checked formation

### Requirement: Every aura grants its base rule
From rules epoch 138, a unit that carries `<X> Aura`, or whose joined hero carries it, SHALL get the rule X in the rules
core, as it does at the table, unless the aura has its own rules entry that already carries its effect; that aura keeps
its entry and its effect counts once.

#### Scenario: An unlisted aura
- **WHEN** a unit carries an aura that has no rules entry of its own, such as `Shielded Aura`
- **THEN** the unit and its joined hero play Shielded

#### Scenario: An aura with its own entry is not counted twice
- **WHEN** a unit carries `Unstoppable when Shooting Aura`, whose rules entry already grants Unstoppable when shooting
- **THEN** the effect applies once, not twice

### Requirement: A lone hero fights on
From rules epoch 139, a hero joined to a unit SHALL still activate on its own once that unit is destroyed, in the rules
core as at the table.

#### Scenario: The host is wiped out
- **WHEN** a hero's host unit loses its last model and the hero is alive and has not activated this round
- **THEN** the hero may activate on its own

### Requirement: Mixed-wounds Reanimation keeps every model within its own maximum wounds
From rules epoch 140, when a unit with Reanimation contains models with different Tough values, the Reanimation pool
SHALL count only each standing model's actual missing wounds and each fallen casualty's maximum wounds, and no heal or
automatic restore SHALL leave any model above its own maximum wounds.

#### Scenario: Healthy lower-Tough survivors behind fallen Tough casualties
- **WHEN** a Reanimation unit has two fallen Tough(3) casualties and two standing Tough(1) models at full wounds
- **THEN** the Reanimation pool rolls 6 dice (for the two fallen Tough(3) models), the standing Tough(1) models are not
  offered as heal targets, and no standing model is healed above 1 wound

#### Scenario: Automatic restore with ascending mixed casualties
- **WHEN** a Reanimation unit has a fallen Tough(1) casualty ahead of a fallen Tough(3) casualty and rolls 3 Reanimation
  successes with automatic allocation
- **THEN** both casualties stand back up (the Tough(1) model at 1 wound and the Tough(3) model at 2 wounds) and no model
  ends above its own maximum wounds

#### Scenario: Recorded games below epoch 140 replay unchanged
- **WHEN** a recorded game stamped at rules epoch 139 or lower replays a mixed-wounds Reanimation activation
- **THEN** the core replays the activation using the pre-epoch-140 pool and restore behaviour byte-identically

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

### Requirement: Solo reserve arrivals respect newly placed models

From rules epoch 142, after a human places a reserve unit in solo play, the next computer arrival SHALL respect
every current base and the applicable enemy distances, including those of the newly placed models.

#### Scenario: An objective near the end of a line
- **WHEN** a human places seven models in a line and a computer Ambusher can legally arrive near an objective
- **THEN** the Ambusher lands beyond the required distance from every model, including both ends

#### Scenario: Repel Ambushers closes the last corner
- **WHEN** a corner would allow an ordinary arrival but a newly placed model with Repel Ambushers rules it out
- **THEN** the computer unit stays in reserve if no other spot is legal and the battle log reports no clear spot

#### Scenario: Ambush Beacon permits a close landing
- **WHEN** a friendly Ambush Beacon permits the computer unit to arrive close to the human reserve
- **THEN** the computer unit may land within the usual enemy distance without overlapping any base

#### Scenario: An earlier recording replays
- **WHEN** a recording at rules epoch 141 or earlier replays the same sequence of arrivals
- **THEN** it reproduces the earlier placements byte-identically

### Requirement: Two players alternate Ambush placements

From rules epoch 143, hotseat and online players SHALL alternate successful Ambush placements starting
with the player who activates next. A player with no remaining choice SHALL be skipped.

#### Scenario: Both players have two ready units
- **WHEN** A opens and both players place each of their two ready Ambush units
- **THEN** the placement order is A, B, A, B and each player chooses only their own units

#### Scenario: One player finishes first
- **WHEN** B has no more eligible units and A has two ready Rapid Ambush units and a plain Ambush unit in round one
- **THEN** A may place both in turn and ordinary Ambush units still wait

#### Scenario: A player stops
- **WHEN** a player passes, has no legal spot, is disconnected or times out
- **THEN** that player receives no further offers this round and the other may continue

#### Scenario: A guest finishes without placing a unit
- **WHEN** the guest answers but the host sees no placement of an offered unit
- **THEN** the guest receives no repeat prompt this round

#### Scenario: A mission has reserve rolls
- **WHEN** another Ambush placement is offered after mission reserve rolls
- **THEN** the existing roll results stand and no unit rolls again for that offer

#### Scenario: Earlier recordings
- **WHEN** a hotseat or online recording at rules epoch 142 or earlier replays
- **THEN** each side still gets at most one opportunity that round and the replay is byte-identical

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

### Requirement: Shooting after disembarking on an Advance

GF Core Rules v3.6.1 p.2, Transport, allows exit using any move action, “staying fully within 6"
when exiting.” The Advance entry on p.1 allows shooting after moving.

When computer-controlled passengers disembark on an Advance, the exit SHALL use the move for
that action. The rules core SHALL resolve shooting from the exit positions with the ordinary
range, line of sight and target restrictions. Off-table storage SHALL contribute no move distance.

#### Scenario: An eligible target after a legal exit
- **WHEN** the entire unit exits fully within 6" of the transport with an eligible target in sight and range
- **THEN** it may fire one normal volley from those positions without moving again

#### Scenario: No eligible target after a legal exit
- **WHEN** the passengers exit but have no eligible target from their new positions
- **THEN** they do not fire

#### Scenario: The whole unit cannot fit
- **WHEN** no legal formation fits in the exit area
- **THEN** the unit remains embarked and cannot fire at a unit outside

### Requirement: Live AI deployment enemy-base filter matches v3.6 Scout, Vanguard, and mission-gate rules

From rules epoch 144, `NmlCore.deploy_place` (`deployment::deploy_turn_for_enemies`) SHALL select the applicable
placed enemy bases using the same v3.6 rule filter as whole-side deployment (`deployment::place_turn`): all enemy
bases when mission distance gates are active, non-Scout enemy bases for a Scout without mission gates, and
non-Vanguard enemy bases for a non-Scout Vanguard unit without mission gates.

#### Scenario: Vanguard unit pushes past an enemy Vanguard unit under v3.6
- **WHEN** a non-Scout Vanguard unit deploys via `NmlCore.deploy_place` at rules epoch 144 without mission gates and
  the only nearby enemy unit also has Vanguard
- **THEN** the enemy Vanguard base does not block the 9" Vanguard repositioning and the unit may reposition closer
  than 9" to that enemy Vanguard base while remaining over 9" from any non-Vanguard enemy base

#### Scenario: Vanguard unit still respects non-Vanguard enemy units
- **WHEN** a non-Scout Vanguard unit deploys via `NmlCore.deploy_place` at rules epoch 144 without mission gates and
  a non-Vanguard enemy unit stands ahead of its zone
- **THEN** the Vanguard repositioning stays over 9" away from the non-Vanguard enemy base

#### Scenario: Scout unit under mission distance gates respects all enemy units
- **WHEN** a Scout unit deploys via `NmlCore.deploy_place` at rules epoch 144 while mission distance gates
  (`min_from_enemy_in`) are active and an enemy Scout stands on the table
- **THEN** the enemy Scout base is retained in the distance-gate check and is not stripped by the Scout exemption

#### Scenario: Scout unit without mission gates ignores enemy Scouts
- **WHEN** a Scout unit deploys via `NmlCore.deploy_place` at rules epoch 144 without mission gates and enemy units
  include both Scout and non-Scout units
- **THEN** the Scout ignores enemy Scout bases and stays over 9" away from non-Scout enemy bases

#### Scenario: Earlier recordings replay byte-identically
- **WHEN** `NmlCore.deploy_place` or `deployment::deploy_turn_for_enemies` runs at rules epoch 143 or earlier
- **THEN** it applies the pre-144 Scout-only filter (`!(spec.scout && e.scout)`) and reproduces earlier placements
  byte-identically

### Requirement: Unit kills and ignored wounds earn separate markers

From rules epoch 145, Piercing Frenzy SHALL award the unit one marker per enemy unit it fully
destroys, up to two. Regenerative Strength SHALL award the model one marker per wound it ignores
without a cap. Each effect SHALL use only the corresponding bearer's markers for that rule.

#### Scenario: An item grants a second rule
- **WHEN** a unit with Piercing Frenzy includes a model with one Regenerative Strength marker from an item-granted rule and the unit fully destroys its first enemy unit
- **THEN** the unit has one kill marker and that model keeps one ignored-wound marker

#### Scenario: A second kill reaches the unit limit
- **WHEN** the same unit fully destroys a second enemy unit and then a third
- **THEN** the second kill brings the unit to two kill markers, the third awards none and the model still has one ignored-wound marker

#### Scenario: Ignored wounds continue past four
- **WHEN** the unit already has two kill markers and a model with four Regenerative Strength markers ignores another wound
- **THEN** that model has five ignored-wound markers, other models gain none and the unit still has two kill markers

#### Scenario: The bearer uses both effects
- **WHEN** an eligible model with both rules and one ignored-wound marker strikes in melee for
  the first time this round, its unit has two kill markers and the unit is not Fatigued
- **THEN** the model rolls one die for Regenerative Strength before attacking and its weapons
  receive AP(+2) from Piercing Frenzy

#### Scenario: Earlier recordings
- **WHEN** a game recorded before rules epoch 145 replays
- **THEN** the earlier combined count and its effects replay byte for byte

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

### Requirement: Martial Prowess uses the starting army

GF v3.6.1, Dark Elf Raiders and Human Inquisition, Martial Prowess (also Inquisitorial Agent in
Human Inquisition): at most one third of the units that had this rule when the game began, rounded up,
may use it in one round.

From rules epoch 147, the army's per-round allowance SHALL use its starting number of qualifying
units, including reserves. Losses, arrivals and reloading a save SHALL leave that allowance intact.

#### Scenario: A loss after deployment
- **WHEN** four units started with the rule, one was destroyed and one used it this round
- **THEN** a second eligible unit may still use it, including after a save and reload
- **AND** a third use that round is refused

#### Scenario: One unit starts in reserve
- **WHEN** three qualifying units start on the table and a fourth starts in reserve
- **THEN** the army has two uses per round even before that unit arrives

#### Scenario: Earlier game with a loss
- **WHEN** a recording at epoch 146 replays the four-unit loss above
- **THEN** the three surviving units allow only one use that round

### Requirement: Martial Prowess requires every model

The same entries say “if all models in this unit have this rule”. From rules epoch 150, a joined
unit SHALL count once toward the starting allowance only if every model qualifies at game start.
Every model still in the unit SHALL qualify when it uses the rule. Both checks include joined heroes.

#### Scenario: A hero lacks the rule
- **WHEN** all models in the host have the rule and a joined hero lacks it
- **THEN** the joined unit contributes nothing at setup and cannot use the rule while mixed

#### Scenario: A hero shares the rule
- **WHEN** every model including the joined hero has the rule
- **THEN** the unit contributes once at setup and may take one extra activation together within the cap

#### Scenario: Earlier game with a mixed unit
- **WHEN** a recording at epoch 149 replays a qualifying host joined by a hero without the rule
- **THEN** the host still counts and can take the extra activation

### Requirement: Smash and Grab trap hits

From rules epoch 155, a unit revealing a trap in Smash and Grab SHALL take 2D3
hits at AP 0. The core SHALL roll two D6 once, halve each result rounding up and
add the two values. The battle log SHALL name 2D3 and the hit total once.

#### Scenario: The attacker reveals a trap
- **WHEN** a seizing unit reveals the trap and the hit dice show 1 and 3
- **THEN** the unit takes three hits and the next dice are its saves
- **AND** the trap cannot trigger again

#### Scenario: The two limits
- **WHEN** both dice show 1 or both show 6
- **THEN** the unit takes two or six hits respectively

#### Scenario: An older recording
- **WHEN** a game below epoch 155 replays a trap roll of 6
- **THEN** it takes seven hits from D6+1 and consumes only one hit die
- **AND** the original save sequence and log are unchanged

### Requirement: Regeneration against Dangerous Terrain

From rules epoch 156, on the table and in simulation, a unit where most
models have Regeneration SHALL roll one D6 per wound caused by Dangerous
Terrain. Each 5+ SHALL ignore one wound before allocation. The battle log
SHALL record exactly one Regeneration line per ignored wound. A once-only
Regeneration grant SHALL be spent as for an attack when the test causes
at least one wound, regardless of how many remain.

#### Scenario: Two of three wounds are ignored
- **WHEN** an eligible unit rolls three 1s for Dangerous Terrain followed by 4, 5 and 6 for Regeneration
- **THEN** only one wound remains for allocation and morale
- **AND** the battle log records two ignored wounds on separate lines

#### Scenario: A grant prevents the only wound
- **WHEN** a unit with a once-only Regeneration grant suffers one terrain wound and rolls a 5
- **THEN** the grant is spent once and the battle log records one ignored wound
- **AND** no wound needs allocation and no wound triggers morale

#### Scenario: No terrain die shows a 1
- **WHEN** a unit with a once-only Regeneration grant passes every terrain die
- **THEN** it keeps the grant and rolls no Regeneration dice

#### Scenario: No majority
- **WHEN** exactly half the models have Regeneration and the unit suffers a terrain wound
- **THEN** the wound proceeds to allocation without a Regeneration roll

### Requirement: Earlier Dangerous Terrain replays

Every recording below epoch 156 SHALL replay byte for byte as before.

#### Scenario: A previous recording includes a terrain wound
- **WHEN** a pre-156 recording replays a failed terrain die for a unit with Regeneration
- **THEN** no Regeneration die is drawn and the original grant state, wounds, log and subsequent rolls are preserved

### Requirement: Indirect fire requires a declared Hold

This requirement applies on the table and in simulation in every game
system that prints Indirect, including Grimdark Future, Age of Fantasy,
Grimdark Future: Firefight, Age of Fantasy: Skirmish and
Age of Fantasy: Regiments.

From rules epoch 157, a weapon with Indirect that requires Hold SHALL
allow shots without line of sight and ignore Cover from Sight Blockers
only when the unit declared Hold. Limited SHALL still allow only one
use per game.

#### Scenario: An Advance ends where it started
- **WHEN** a unit declares Advance, moves zero inches and relies solely on Indirect to shoot an unseen enemy in range
- **THEN** the enemy is ineligible and the shot is refused before any attack dice are rolled

#### Scenario: A stationary Advance in Grimdark Future: Firefight
- **WHEN** a unit declares Advance, moves zero inches and relies solely on Indirect to target an unseen enemy in range
- **THEN** both the table and the simulation refuse the shot before any attack dice are rolled

#### Scenario: An Advance still allows ordinary shooting
- **WHEN** a unit declares Advance, moves zero inches and fires an Indirect weapon at a visible enemy in range
- **THEN** the shot is allowed and the enemy keeps any Cover from Sight Blockers

#### Scenario: A stationary Rush with permission to shoot
- **WHEN** a unit declares Rush, moves zero inches and may shoot under a separate rule that still requires sight
- **THEN** its Indirect weapon cannot target an unseen enemy or ignore Cover from Sight Blockers on a visible enemy

#### Scenario: A declared Hold allows the shot
- **WHEN** a unit declares Hold and fires an available Indirect weapon at an unseen enemy in range
- **THEN** the shot is allowed and ignores Cover from Sight Blockers
- **AND** the enemy keeps any cover from occupying cover terrain

#### Scenario: A Limited weapon still fires only once
- **WHEN** a Limited Indirect weapon is refused a shot after a stationary Advance
- **THEN** it remains available for a legal shot on a later Hold
- **AND** once fired it cannot fire again that game, even on another Hold

### Requirement: Earlier Indirect replays

Every recording below epoch 157 SHALL replay byte for byte as before,
including recordings without an epoch.

#### Scenario: An earlier recording allowed a stationary Advance to fire indirectly
- **WHEN** a pre-157 recording replays that shot at an unseen enemy
- **THEN** the shot still fires with the original cover, Limited state, battle log and subsequent rolls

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

### Requirement: Aircraft Advance allowance

Grimdark Future Core Rules v3.6.1 p.2, Aircraft: it may take only Advance actions, always in a
straight line, and adds 30” to its move total even while Shaken.

From rules epoch 152, a unit with Aircraft SHALL add 30 inches to its Advance allowance,
including while Shaken. A legal flight SHALL leave any otherwise permitted volley available.
Earlier recordings SHALL retain the previous movement check.

#### Scenario: An Aircraft can shoot after a straight Advance
- **WHEN** an unshaken Aircraft with a six-inch Advance flies 36 inches straight on open ground
- **THEN** the flight passes the movement check
- **AND** the unit can fire at an eligible target in range

#### Scenario: The bonus has a limit
- **WHEN** the same Aircraft flies 37 inches on open ground
- **THEN** the movement check refuses the flight against a 36-inch limit

#### Scenario: Shaken flight
- **WHEN** a Shaken Aircraft with a six-inch Advance flies 30 inches straight
- **THEN** the flight passes the movement check
- **AND** the unit still spends its activation recovering without firing

#### Scenario: An older recording
- **WHEN** a recording made before epoch 152 refused a 30-inch flight against a six-inch limit
- **THEN** replay reproduces the refusal and the same dice sequence

### Requirement: Darkborn counts the living majority

GF Dark Brothers v3.6.1, Darkborn: “If most models in this unit have this rule”.

From rules epoch 153, Darkborn SHALL require more than half the living models in the
target unit, counting each joined hero once. Until the unit activates and moves that
round, it SHALL reduce enemy shooting range by 4 inches and charge reach by 2 inches,
to a minimum of 6 inches.

#### Scenario: Two carriers and one joined hero without Darkborn
- **WHEN** an enemy targets this unmoved unit with a 12-inch shot or a 12-inch charge
- **THEN** the shot reaches 8 inches and the charge reaches 10 inches

#### Scenario: A casualty leaves a tie
- **WHEN** one carrier dies and the other carrier and the hero survive
- **THEN** Darkborn no longer reduces either distance

#### Scenario: A joined hero is no longer alive
- **WHEN** only the carrier remains alive and the unit has not moved
- **THEN** Darkborn applies and a 7-inch charge reaches 6 inches

#### Scenario: The target moves
- **WHEN** the majority still has Darkborn without its enhancement and the unit activates and moves
- **THEN** neither distance is reduced for the rest of that round

#### Scenario: Enhanced Darkborn
- **WHEN** a qualifying unit with Enhanced Darkborn activates and moves
- **THEN** the reductions still apply

#### Scenario: Earlier recording
- **WHEN** a game recorded at epoch 152 replays the two carriers and the living hero without Darkborn
- **THEN** the shot and the charge both retain their original 12-inch reach

### Requirement: Aircraft action and straight route

Grimdark Future Core Rules v3.6.1 p.2, Aircraft, “May only use Advance actions,
moving in a straight line”. From epoch 154 the core SHALL apply this constraint
to manual declarations and placed routes as well as computer flights.

#### Scenario: An indirect flight
- **WHEN** an Aircraft declares Rush or Charge, or its Advance bends across two pickups
- **THEN** enforced play refuses the action or route
- **AND** a straight Advance split into two forward segments remains legal

### Requirement: Aircraft passage and landing

Aircraft, “Aircraft ignore all units and terrain when moving and stopping”.
From epoch 154 the core SHALL ignore unit and terrain obstructions, terrain
costs and Dangerous rolls for a moving Aircraft, including at the endpoint.

#### Scenario: A legal flight across a container
- **WHEN** an unshaken Aircraft with a six-inch Advance flies 36 inches straight across a container and stops over terrain or another base
- **THEN** human and computer resolution both measure 36 inches without a Dangerous roll
- **AND** the Aircraft may fire an otherwise legal volley

#### Scenario: A longer flight
- **WHEN** that Aircraft flies 37 inches, or a Shaken Aircraft flies 31 inches
- **THEN** the core refuses the flight against the respective 36 or 30 inch allowance

### Requirement: Aircraft cannot be engaged

Aircraft, “can’t be moved in contact with or charged”. From epoch 154 the
core SHALL reject a charge or an attempt to engage an Aircraft in contact.

#### Scenario: A nearby Aircraft
- **WHEN** a human selects an Aircraft within charge distance or tries to engage it by placing a model
- **THEN** enforced play refuses engagement just as the computer excludes the target
- **AND** passing beneath the Aircraft does not establish contact

#### Scenario: Human table modes
- **WHEN** a player attempts a prohibited action, route or engagement
- **THEN** an advisory table warns and permits manual placement
- **AND** free play remains unrestricted

#### Scenario: A recording below 154
- **WHEN** an earlier flight incurred terrain costs or a Dangerous roll
- **THEN** replay retains the same verdict, log and dice

### Requirement: Only the unit that arrived leaves the tray in an Ambush turn
In an online game with rules automation, one Ambush turn SHALL admit at most one unit (GFF Advanced Rules v3.6.1 p.13:
the players alternate in placing their units). When a guest's offer ends, every offered unit that is still in reserve and
stands on the table SHALL wait on its owner's army tray again, on every table, and the battle log SHALL name it. A unit
that was not part of that offer SHALL NOT be moved.

#### Scenario: The drop comes too late
- **WHEN** a player puts a unit down or still holds it while the time for the offer runs out
- **THEN** the unit waits on its tray on both tables and the log says it did not arrive

#### Scenario: The link is lost
- **WHEN** the link to the player is lost after the drop and before the confirmation
- **THEN** the host returns the unit to its tray

#### Scenario: Two units are confirmed at once
- **WHEN** one confirmation names two units that both stand whole on the table
- **THEN** neither arrives, the log says only one unit arrives per turn, and the question stays open
