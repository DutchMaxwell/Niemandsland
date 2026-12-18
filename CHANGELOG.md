# Changelog

All notable changes to Niemandsland. Versions follow the project's alpha line
(`config/version` in `project.godot`). Game-state save format (`.nml`) is versioned
separately (`SAVE_VERSION` in `save_manager.gd`).

## [Unreleased]

### Changed — rules corrections
- **Rules epoch 117 is live: a charged unit takes its Hit & Run step.** A unit that was charged fought in the melee
  too: when every model carries Hit & Run (or Hit & Run Fighter) it steps up to 3" out of the melee once per round, for
  every charge, and may lash out with Retreating Strike. A player's own charged unit stays the player's to move; the
  battle log says so. Games recorded before epoch 117 replay unchanged.
- **Rules epoch 116 is live: a joined hero rolls its own Impact dice.** Impact is rolled per model carrying it, and a
  hero joined to a unit is a model of that unit: on a charge the hero's Impact (and Heavy Impact) dice now join the
  unit's. Until now only the unit's own models rolled. Games recorded before epoch 116 replay unchanged.
- **Rules epoch 115 is live: a charge lands where the player dropped it.** The rules core takes the player's own charge
  placement as the landing and refuses one with no model in base contact. Games recorded before epoch 115 replay
  unchanged (their placement is ignored and the core's own charge move stands).
- **Rules epoch 114 is live: arriving units keep their checked formation, and four rules reach the rules core.** A unit
  arriving from reserve (Ambush, a reinforcement copy, a Spawn) now stands on the formation its arrival spot was checked
  with, as deployed units do since epoch 113. In Grimdark Future: Firefight and AoF: Skirmish, Ravage Aura (Wormhole and
  Rift Daemons of Plague) and Increased Shooting Range with its Aura (Elven Jesters) now work. The AI's own game loop
  offers the Delayed Action pass, and a restored model needs coherency by plain distance only, as the book says. Games
  recorded before epoch 114 replay unchanged.
- **Rules epoch 113 is live: deployed units stand where they were checked, and charges reach their target.** A unit
  deployed into its zone now stands on the formation that was checked against the zone, so no base pokes out of it.
  Every charging model now closes in on the target by its own route as far as its charge allows, and the target piles in
  up to 3", so far more charging models end in base contact; no charging model ends inside an enemy base. Games recorded
  before epoch 113 replay unchanged.
- **Rules epoch 112 is live: the two skirmish games follow their own army-book wording.** In Grimdark Future: Firefight
  and AoF: Skirmish, a buff or debuff that the skirmish book lets pick "up to 3" units now does so; Disintegrate, Melee
  Slayer and Obliterate hit Tough(9) models where the mass-battle books say Tough(3); about a hundred more auras reach
  the bearer's unit and up to two friendly units you pick at deployment; and Battle-Hardened counts only when most
  models in the unit have it. Games recorded before epoch 112 replay unchanged.
- **Rules epoch 111 is live: the two skirmish games read far more of their army books.** In Grimdark Future: Firefight
  and AoF: Skirmish, about 300 army-book rules that were silently skipped now work as their books say. Auras now reach
  the bearer's unit and up to two friendly units you pick at deployment (each aura has its own "Picks" button; empty
  slots take the nearest units), and a picked unit loses the rule when the bearer falls. Battle-Hardened now works like
  Valiant (+1 to Morale Test rolls only while the unit has not activated and moved this round). Games recorded before
  epoch 111 replay unchanged.
- **Rules epoch 110 is live: the army books play edition 3.6.1.** In all four games (Grimdark Future, Age of Fantasy and
  their skirmish versions) the army-wide rules follow the 3.6.1 army books. Rules that used to work "from over 9"/6"
  away" now work against the closest enemy (attacks such as Brutal, Violent, Havocbound, Versatile Warrior, Targeting
  Visor, Buccaneer) or while the unit has not moved this round (defences such as Guarded, Screened, Valiant, Warding and
  the Shrouding rules). Fragment, Reap and Obliterate re-roll Defense results of 4-6, and an Immobile unit can no longer
  be moved by Mind Control or a push. Rules the 3.6.1 books renamed or added (Brutal Gunner, Enhanced Brutal, Enhanced
  Violent and others) now work. Points and unit stats arrive with the imported army list as before. Games recorded
  before epoch 110 replay unchanged.
- **Rules epoch 109 is live: Precision Charge and Imprecise work in the two skirmish games.** In Grimdark Future:
  Firefight and AoF: Skirmish, a model with Precision Charge now gets +1 to hit when it charges, and a unit that carries
  Imprecise itself now gets -1 to hit, as in their army books. Both rules were silently skipped there before. Games
  recorded before epoch 109 replay unchanged.
- **Rules epoch 108 is live: a Blast splits the whole attack evenly in the two skirmish games.** The hits of one Blast
  attack are shared evenly between the target and the units within reach (up to each unit's room), and the defender
  picks where the remainder goes. A single hit, or a target alone, lands as before. Games recorded before epoch 108 replay
  unchanged.
- **Rules epoch 107 is live: a ruin's upper floors are ledges in the two skirmish games.** Stepping off a ruin's floor
  now drops, jumps or is refused by the same rules as a step on a generated board. Line of sight is unchanged. Games
  recorded before epoch 107 replay unchanged.
- **Rules epoch 106 is live: jumps and falls in the two skirmish games play on the board you see.** On a generated
  board the core now knows its ledges, so a model that jumps or is pushed off a step rolls its jump and fall dice and
  the others re-place within 1 in, the same online. Games recorded before epoch 106 replay unchanged (they played a
  flat board), and tables without steps are unchanged.
- **Rules epoch 105 is live: a deployment zone takes a model only when its whole base is inside.** On deployment maps
  with shaped zones (diagonals, discs, side bands) the AI no longer sets a base that overhangs the zone line; the
  standard front-line deployment already kept every base inside and is unchanged. Games recorded before epoch 105 replay
  unchanged.
- **Rules epoch 104 is live: each command upgrade lives with its own model in Age of Fantasy: Skirmish.** A command
  group's Musician is lost only when the model that carries it dies, not with the Banner's bearer; a list that names
  neither keeps one bearer for both. Games recorded before epoch 104 replay unchanged.
- **Rules epoch 103 is live: command groups in Age of Fantasy: Skirmish, and the Firefight casualty chain.** A
  command group's Banner (+1 to morale test rolls after shooting or melee) and Musician (+1" on move actions) also reach
  the units its list picked, and both are lost - for the own unit and the picks - once the model carrying them is
  killed. In Grimdark Future: Firefight, removing casualties keeps the unit's 9" chain instead of 6". Games recorded
  before epoch 103 replay unchanged.
- **Rules epoch 101 is live: pushing in the two skirmish games.** In Grimdark Future: Firefight and
  Age of Fantasy: Skirmish, when an attack leaves an enemy unit Shaken, the attacker may try to push
  it: on a 4+ one of its models moves up to 2" and the rest regroup within 1" of it. A model pushed
  off a drop of 2" or more falls. The AI does not push yet. Games recorded before epoch 101 replay
  unchanged.
- **Rules epoch 100 is live: jumping and falling in the two skirmish games.** In Grimdark Future:
  Firefight and Age of Fantasy: Skirmish, a drop of over 3" and up to 6", or a gap, is a jump: one
  die per inch, every die needs a 2+. A failed jump falls: one die per inch, each 1-3 is a wound on
  the falling model, it lands at the foot of the drop and its activation ends. Games recorded
  before epoch 100 replay unchanged.
- **Rules epoch 99 is live: Blast in the two skirmish games spreads to nearby units.** In Grimdark
  Future: Firefight and Age of Fantasy: Skirmish, Blast hits beyond the target's models spread to
  enemy units within 3" of it. Spilled hits ignore cover and carry no unmodified six. Bystanders of a
  melee Blast test morale at half strength and do not count towards the melee result. Games recorded
  before epoch 99 replay unchanged.
- **Rules epoch 98 is live: three rules corrections reach the AI and the rules core.** In Grimdark
  Future: Firefight a unit's models stay in coherency up to 9" apart (the book's chain), not 6". In
  the two skirmish games (Firefight and Age of Fantasy: Skirmish) heroes never join units, and every
  friendly hero within 6" lends its Quality to a morale test, whatever its Tough. Banner, Musician,
  Sergeant and Great Banner bought in an army list now reach their unit: 830 command upgrades in the
  AI's lists were lost before. Games recorded before epoch 98 replay unchanged.
- **Banner, Musician, Sergeant and Great Banner reach their unit in the rules core.** These upgrades
  grant their rule on the army list's selected upgrade, not in the unit's equipment. The rules core's
  list loader now reads them there, as the table already does for an Army Forge export, so an AI
  army's Banner, Musician, Sergeant and Great Banner take effect. Behind the next rules epoch; games
  recorded before it replay unchanged. (#3570)
- **A Crossing Strike volley shreds like any shooting attack.** The attack on the unit a Crossing
  Strike bearer moved through counts as shooting, so a bearer with a unit-level Shred rule (Shred
  when Shooting and its aliases) now deals the extra wound on unmodified Defense 1s, and the battle
  log names the rule. (#2612)
- **The Protection Feat rolls once per game.** The first volley that rolls it spends it and the
  battle log says so; a later volley no longer rolls it again and the log says why. (#2613)
- **Enhanced Warbound, Enhanced Destroyer and Enhanced Infected pay at any distance.** On a shot
  and on a charge their unmodified 1s to block deal the extra wound whatever the distance, and they
  no longer widen the window to 1-2 as the old 3.5 Boost did. On a strike-back they pay nothing, like
  the base forms, which keep their distance condition. The battle log names the Enhanced form. (#2615)
- **A hero joined to a unit rolls its own Impact dice on a charge.** Impact(X) belongs to the model,
  so a hero that has joined a unit now rolls its dice when the unit charges, as the unit's own
  models do. Before, only the host unit's models rolled. (#2632)
- **Bravery Aura keeps its +1 on a morale test that a spell forces.** A test caused by a spell, such
  as Spell Drain, no longer loses the +1 from Bravery Aura. The rest of the Banner bonus is still
  stripped, and the battle log says so. (#2633)
- **A Musician unit's move rings and strict cap include its +1".** The rings and the strict
  movement cap now show 7" and 13" for a Musician unit, where they showed 6" and 12". (#2635)
- **A group drag is capped by its slowest model.** With Enforce Movement Limit on, dragging a unit
  together with a joined hero (or any group of models) stops at the shortest move of the dragged
  models. Before, the model you grabbed set the cap for all of them. (#2693)
- **Parry dice count only the models that carry a Parry weapon.** When Parry comes from a weapon, a
  unit rolls its Parry dice for the models that carry that weapon, not for every model in the unit.
  (#2642)
- **Versatile Expert does not pick its bonus when striking back.** In the enemy's activation the
  Expert no longer picks AP(+1) or +1 to hit, and the pick does not leak into the unit's own next
  activation. (#2643)
- **A Great Musician's +1" is used up by the unit's next move.** When a player's unit that moved
  ends its activation, a one-time move bonus such as Great Musician's +1" is spent and its move rings
  shrink back. Before, the bonus never ran out on the player's side. A Speed Feat bonus still lasts
  the whole round. (#2694)
- **A transport refuses non-Heroes with Tough(4) or Tough(5).** Under rules 3.6 a transport takes
  non-Heroes only up to Tough(3). A Tough(4) or Tough(5) non-Hero is now refused; Heroes are
  unchanged. (#2655)
- **A Banner and a Bravery Aura on the same unit add up to +2 on morale tests.** Before, only the
  better of the two counted. This is the maintainer's ruling for rules 3.6. (#2656)
- **Parry does not reduce Impact hits in the AI's estimate.** Impact hits are not parried under
  rules 3.6. The AI's charge estimate counted an expected Parry cancel and no longer does. The table
  already worked this way. (#2657)
- **The morale test's dice line says passed or failed instead of hits.** The line used to read like a
  hit roll ("6 → 1 hit (4+)") and now reads "6 → passed (4+)" or "3 → failed (4+)". Hit and save lines
  are unchanged.
- **The strict movement cap drops to 6" once a move touches Difficult terrain.** With Enforce
  Movement Limit on, a drag whose path touches Difficult terrain stops at 6" for the rest of that
  drag, and the distance readout says "Difficult terrain: 6" cap". Strider and Flying units are not
  capped. Before, the drag line only turned orange. (#2691)

### Changed — NACHTMAHR (the AI opponent)
- **Every charge of NACHTMAHR is resolved by the rules core.** At every AI seat (solo, AI against AI, an online room's AI
  seat) the rules core fights the AI's charges with every unit rule, size, Dangerous test, cast and pre-attack ability; the
  old separate melee code for the AI is gone. The battle log now names every rule the melee applies (Evasive, the Stealth
  family by the name the unit carries, Precise, Unpredictable Fighter, Ravage, Armor, Unstoppable, Strafing weapons, the
  Warding gate, a spent Limited weapon, the charger's Hit & Run step). A charging AI no longer teleports first.
- **Every spell NACHTMAHR casts is resolved by the rules core.** A caster that charges, carries a pre-attack ability
  (such as a buff it hands out before attacking) or follows a Surprise Attack used to cast with the older table rules;
  its casts now go through the rules core too, with the same dice, lines and tokens. A caster whose spell the core cannot
  resolve yet still casts on the table, and its unit's shooting is now resolved by the rules core afterwards instead of
  being held. In an online game with two players against NACHTMAHR, each player may now spend tokens against its
  spell, each on their own machine.
- **You choose your opponent while you prepare the table.** The table setup has a new step 04, "Who is at
  the table?": Solo against NACHTMAHR (pick its faction, the points and the seat it plays), two players on one
  screen, or an online room. NACHTMAHR's army stands in its seat when the table opens, and the "First steps" card
  at the table follows your choice ("NACHTMAHR brings ..." or "Bring the second army"). The setup remembers your
  choice for the next table. "Lay out the table" is now step 05. The game menu's AI Opponent button is gone; to
  play NACHTMAHR with a list of your own, tick "AI-controlled (Solo)" when you import it, as before. Changing
  NACHTMAHR's own list means preparing a new table.
- **NACHTMAHR pays for every climb.** A unit of several models that crossed a container could spend
  more than its move once ground and climb were added up (an 8" Rush measured 9.6"). Every step that
  trims or re-routes its move now counts the climb, so its units climb less often and stop short of a
  ledge they cannot pay for. (#2608)
- **Its reason lines cite the rules version, not a page number.** Lines that named a fixed rules
  version and page (and "Grimdark Future" even in Firefight, Skirmish and Regiments games) now cite
  the unit's own system and rules version. So do the charge and Hold-only refusals and the climb note
  on a move line in the battle log, and the Caster lines say "within 18"". (#2607, #2616)
- **NACHTMAHR moves a Flying unit through other units.** Under rules 3.6 a Flying unit may move
  through units. The AI planner had blocked it at every other unit, friend or foe. Terrain was
  already right. (#2639)
- **NACHTMAHR's look-ahead takes casualties in the table's order.** In-game the core got no
  per-model kit data, so the look-ahead removed casualties in list order. It now gets each model's
  kit, so its choice matches the table. (#2648)
- **The rules engine resolves NACHTMAHR's shots for units with special rules.** A volley of an AI
  unit that carries rules such as Tough, AP, Blast or Regeneration is now resolved by the rules
  engine, not only the volleys of units with no special rule at all. A short list of rules still goes
  through the table (the pre-attack beats such as Mend, some item auras, rules whose state the engine
  does not yet hand back), and so does a shot at a joined hero whose unit has no models left. In a
  soak of 24 AI games and a 5-seed roster sweep every volley the engine took came out identical to
  the table's. Your own units' moves and shots are unchanged by this. Setting `NML_CORE_SLICE=allow`
  before starting the game brings the old, narrower slice back for this release. (#3043)

### Changed — activations
- **Assisted Move and Attack (Charge, Advance & Shoot, Rush) is now a switch in Settings → Gameplay.** Off by default
  everywhere, including online games. Turning it on adds **Charge**, **Advance (& Shoot)** and **Rush** (with landing
  preview and shooting-line hover) to the unit radial menu in solo after Activate, co-op, hotseat Automatic tables and
  agreed online Automatic rooms; Manual online rooms never show them. (#1828)
- **Your spells are resolved by the rules core, and you may still shoot after a cast.** At every seat (against the AI,
  hotseat on Automatic, online on Automatic) your cast, its boost, the opponent's interference and the spell's damage go
  through the rules core, which pays every token once. A spell is measured from where your caster stands when it casts,
  even after it moved. A shot after a cast in the same activation is no longer a free dice roll: the core resolves it
  with the spell's effect in place. A spell the core cannot resolve is refused before any die, with the reason, and
  nothing is spent. Spell damage now also honours Pierce, Smash, Demolish and Scourge and the target's Armor, Guarded,
  Fortified and growth markers (Shielded never counts against spells). NACHTMAHR's casts the core cannot resolve are held
  with one line instead of being cast on the table. The table's own cast resolution is gone: there is no switch back.
- **Activations are explicit, and a move is checked by the rules engine.** Against the AI, and in an
  online room set to Automatic, a unit of yours is activated with the card's Activate button before it
  can be dragged, shoot, cast or spend its Speed Feat. Cancel takes the activation back until the
  first die is rolled (the Speed Feat tooltip now says so), and End ends it. The Movement selector
  (Advance, Rush or Charge) is always on and the drag stops at its limit; the final positions are
  re-checked and an illegal move is refused with the reason. Online, both tables compare their state
  after each activation and correct a difference by themselves. Hotseat tables and Manual rooms play
  as before. (The old-flow switch `NML_ONE_CORE_ACTIVATION=0` is retired: see the next entry.)
- **The old table flow switch is deprecated and will be removed.** The rules core now decides every activation, so the
  developer switch `NML_ONE_CORE_ACTIVATION=0` (or `off`) no longer brings the old flow back: the game ignores it, says
  so once in the log ("the old table flow was removed; the rules core always runs"), and plays through the rules core.
  The switch itself will be removed in a later release.

### Changed — multiplayer
- **The relay counts each player's own address.** Behind the hosting proxy the limit of 10
  connections per address applied to all players together. The relay now reads the client address the
  proxy states, and only when that proxy is there, so a relay reached directly cannot be told a false
  address; it also runs as an unprivileged user. Nothing new is logged or stored. (#2603)
- **A connection that is in no room gets a slower pace for control messages**: 20 per second
  (create, join, list, heartbeat), then it is closed. A game client sends about one per second there,
  so players do not notice it, and army sync and all traffic inside a room keep the general limit.
  (#2604)
- **Once-per-game feat spends reach both tables and survive a guest rejoin.** Piercing, Precision
  and Protection Feat marks were kept only on the table that spent them, so a guest who rejoined
  could spend the feat again. The mark now syncs and stays. (#2621)

### Changed — Game School
- **The movement, shooting, melee, morale, terrain, objectives and spell chapters teach the explicit activation.**
  Each lesson now has you press Activate on the unit's card, set the Movement row, drag, shoot, fight
  or cast, and press End activation where the action does not end it. Chapter 4 also shows Cancel.
  A lesson only moves on once the activation is really open.

### Changed — game system
- **You pick the game system when you set up the table.** The table setup has a **Game system**
  row (Grimdark Future, Grimdark Future: Firefight, Age of Fantasy, Age of Fantasy: Skirmish, Age of
  Fantasy: Regiments); the last pick is remembered. It decides what is on offer, never a rule: the
  board size the setup starts on (4 × 4 ft for the two skirmish games, 6 × 4 ft otherwise; you can
  still pick another size), the biomes (no urban ruins or alien jungle on a fantasy table), the free
  terrain shelf, the "Blocker" label and stone look of the grid editor's container type on a
  fantasy table, a wreck that leaves blood instead of oil there, the army lists of the AI opponent
  dialog (exactly the lists of the table's system), and the deployment styles printed for the board.
  A table already built, a save, or a piece a peer sends is always drawn and played as it is.
- **A list of another game system is refused when you import it.** The table's system is set
  first; a list of another system is refused at the import, with one line naming the list and both
  systems, before anything is placed. A table with no system yet (an old save, the tutorial) takes
  the system of its first list. The system can be changed in the map editor while no list is on the
  table, travels with the save, and in multiplayer belongs to the host: it reaches a joiner before
  the first list does and a guest cannot change it. The game shows it as a small chip beside the
  rules chip.

### Changed — startup
- **The main menu shows the whole table.** Behind the menu the 4 x 4 ft board now lies on a wooden table as one lit
  object in the dark: seen from above, a corner towards you, both forces deployed, dice on the wood. The view slowly
  closes in on the squads in the middle and opens again (not with Reduce Motion). On the Low preset the board keeps
  the two squads and the terrain round them only.
- **A rules core that fails to load is reported at start.** Every start writes a line to the log
  saying whether the Rust rules core loaded. An exported build whose core did not load also shows a
  "Rules core missing" warning dialog that asks the player to reinstall the game. (#2619, #2623)
- **Without the rules core the game offers Manual play only, and says so.** NACHTMAHR and Automatic
  rules need the Rust rules core. Where it did not load, the AI Opponent button, the AI tick on
  import, the Solo panel's AI seats, F11 and the Automatic switch each refuse with one line (battle
  log and message) instead of starting a game the table cannot resolve. A saved game with an AI seat
  or Automatic rules opens as a Manual game. Release builds ship the core, so only a build whose core
  library is missing sees this. (#2865)
- **The game no longer starts without its rules core.** Every game rule now runs in the Rust rules core, so where it
  did not load the start menu shows one "Rules core missing" screen instead of the menu: reinstall the game from the
  releases page (a source checkout builds the core and runs `core/install_gdextension.sh`). Its one button quits; no
  table, save, lesson or online room opens. This replaces the warning and the Manual-only play above. The developer
  switch `NML_CORE=0` no longer turns the core off.

### Changed — saves
- **A damaged save file no longer wipes the table.** Loading a file whose sections have the wrong
  shape (for example a broken table, unit list or model position) is refused before anything is
  cleared, with a message that the file is damaged. Before, the table was cleared first, also for
  every guest when the host loaded, and the load then failed halfway. A file whose object counter is
  not a number, or whose position or rotation list has fewer than three entries, is refused the same
  way. (#2712, #2721)
- **An autosave no longer catches a half-loaded table.** While a save file loads, the periodic
  autosave waits until every piece is back on the table. Before, an autosave that fell during a
  long load could write the half-rebuilt table into one of the recovery slots. (#2716)
- **A save that cannot be written completely keeps the previous file.** A save is now written
  next to its file, checked, and only then put in place. If the disk is full or the write fails,
  the save reports the failure, there is no "saved" message, and the previous save stays as it was.
  Before, a failed write could leave a cut-off file and still report success. (#2718)

### Fixed
- **The guided tutorial no longer writes its board into an autosave slot.** Autosave pauses
  while the tutorial runs, so Continue never opens the tutorial board as a plain game and your
  own autosaves stay untouched. Once the tutorial ends and you play on, or you load one of your own
  saves during it, autosave runs again. (#4248)
- **Solo: a Piercing Tag marker is used up by the volley the rules engine resolved, and the
  battle log says so.** Against the AI and in an online room set to Automatic, a unit with
  markers on it kept them after being shot (the +1 AP applied again on every later volley) and
  no "token spent" line was written. (#2870)
- **Online: wounding a Tough model no longer logs a false return to the battle on the other
  table.**
- **Online: a Precision Tag now shows up on the other table when it is placed.**
- **Online co-op: Piercing tags and the AI's Speed Feat now count on both machines.**
- **Online co-op: the AI no longer repeats a once-per-game ability on the second machine.**
  Surprise Attack, Second Wind, Limited weapons, Ambush redeployment and similar abilities now
  are now remembered on both machines.
- **Online: a Reinforcement copy now returns exactly once.** Before, it could be missing or come
  back twice.
- **Online: a returning Reinforcement copy is placed by its owner.**
- **Online co-op: the AI keeps answering after round one on both machines.**
- **Solo: pressing Start Deployment again during deployment or mid-battle no longer resets the
  mission score, the captured markers or the roll-off.** Mid-battle the press now says the battle
  is running; during deployment it is ignored, so the Attack & Defend roles stay as rolled.
- **Solo: a squad inside its transport keeps its turn.** The AI no longer takes all its
  activations in a row.
- **Solo: Delayed Action counts a squad inside a transport as a unit still to activate.**
- **On a two-player Automatic table, the autosave at the end of a round now keeps the round's last
  activation.** The save written as the new round began stored the board from before that last
  activation, so Continue reopened the old round with its wounds undone.
- **A buff that applies "once" is used up by the shot or the morale test it was meant for.** Against
  the AI and in an online room set to Automatic, a spell effect that gives +1 for one attack, or +1
  to one morale test, stayed on its unit after the shot or the morale test the rules engine
  resolved, so the next one used it again. It is now spent right after, and the battle log says so.
  (#2803, #2804)
- **Solo: the wound-allocation choice is back when the AI shoots a unit with mixed weapons.** Since
  the rules engine became the default, the AI's volley at your unit landed its casualties without
  asking you, so a squad with different weapons or a Tough model lost models you did not pick. You
  click your own casualties again, and the battle log says when the table resolves such a volley.
  (#172)
- **The spellcasting lesson now explains that a Caster(X) gains X tokens per round and spends as
  many tokens as the spell costs.** It used to say a caster gains one token and spends one, while
  the same screen shows spells costing 1-3 tokens.
- **The casting-modifier line states both numbers.** A caster with Spell Amplifier +1 used to be
  logged as "base target is 3+", which read as if the +1 had been ignored (the base is 4+). The line
  now reads "casts on 3+ (base 4+)". The roll itself did not change.
- **Solo: a unit loaded from an old save is shot at by the rules engine like any other.** A unit
  saved before the army-list profile was stored (or a hand-written one) kept the old, slower path
  when it was the target of a volley. A unit with no Quality or Defense at all is not a valid target
  there: the battle log says so and nobody shoots it. (#2867)
- **Game School chapter 2 and the classic tutorial no longer ask for a table size or biome change
  the table cannot make; both can be finished without Skip.** The table size and the biome are
  chosen when you create a new table, so "Build the table" now says so and asks you to place
  terrain, lay out the table and pick a deployment type, and the tutorial chapter "Casual
  terrain" starts with Terrain Mode. (#4253)

### Removed
- **The Ruined Borderland ready-made table** is no longer offered in the table setup or the map layout editor; a
  saved setup that named it opens an auto-generated table instead and says so once in the log.

### Internal
- CI and test groundwork for running the tests against the Rust core: a new job "All required
  checks" passes when every gating job is green or skipped, the core build action takes two inputs
  (debug-symbols, cache-shared-key) with defaults that change no caller, and the core-reload test
  for the fallback without the core switches the core off itself. (#2605, #2610, #2611)
- Each fix above ships with a test that fails without it; the old Enhanced Destroyer test now pins
  the 3.5 reading at rules epoch 72. (#2607, #2608, #2612, #2613, #2615, #2616)
- CI for the Rust core (one-core phase 1): the test lane builds and loads the core, and its 12 core
  test cases run instead of skipping (#2614, #2624). Core-only PRs run the test shards (#2625).
  Exported builds and the release fail unless the core loads, an advisory job boots the Windows build, and a release zip
  guard checks that the core is in the zip (#2627, #2628, #2630, #2618). The docs call the core
  required (#2626).
- Test harness: the two-instance multiplayer test binds every model after a guest rejoin, so the
  feat-mark check compares whole units again (#2622).
- Table-vs-core parity gate (test tooling): the shoot and melee lanes run the table and the Rust
  core on the same seeds and fail on any difference that is not on a dated exception list. That list
  may only shrink (#2631, #2634, #2636, #2637, #2638, #2640, #2641, #2649, #2650, #2651).
- One-core spikes (groundwork, no player effect): the dice tray can serve faces handed in from
  outside, and a step API runs the tray resolvers on those faces (#2644, #2645).
- Rust core ports of the rules fixes above, gated on the new rules epoch 75 (#2629): Protection
  Feat, Crossing Strike, Enhanced Shred, Impact, Banner and Bravery Aura, Bravery on a spell-forced
  test, and Parry weapons (#2652, #2653, #2654, #2658, #2659, #2661, #2662).

## [0.3.15.0-alpha] — 2026-11-11

The big change: Grimdark Future and Age of Fantasy now play OnePageRules
**rules 3.6**. The game, the rules automation, the Game School and NACHTMAHR all follow it.

### Changed — rules 3.6
- **Grimdark Future and Age of Fantasy play rules 3.6.** A 3.6 Army Forge book imports silently; an
  older 3.5 book still imports, with a warning. The rules version shows next to the game version, and
  the game's own rule citations name the system and version they quote. Firefight, Skirmish and
  Regiments stay on rules 3.5.1 for now. The README and the project status page say which rules
  version the game plays. (#1930, #1931, #1999, #2329, #2350, #2363, #2425)
- **Armies renamed in the 3.6 books keep their models and their rules.** Units and weapons that the
  3.6 books rename still find their 3D models (Saurians, Mummified Undead, Vampiric Undead, Ratmen,
  Havoc Masters and more), and the army-book index, the spell exporter and the Voidspace Stalkers book
  read the 3.6 books. Tutorial, arena and Game School armies use the 3.6 lists. (#1924, #1925, #1926, #1927, #1928, #1929, #1933,
  #1936, #1966, #1984, #2064, #2172)
- **Renamed and reworded special rules work in every 3.6 book that fields them.** This covers the
  Enhanced forms (Havocbound, Changebound, Bloodborn, Darkborn, Wolfborn, Knightborn and many more,
  with no distance gate), the Bravery family, Piercing Charge and its Aura and Buff, Crossing Strike,
  Fracture and Puncture, Anti-Cover and Anti-Regen, Shred and Surge, Heavy Impact, Precise, Unwieldy,
  Scurry, Lustbound, Highborn, Piercing Marksman, Grounded Defense, Great Banner, Speed Debuff, the
  Regeneration Buff, rated auras such as the orcs' Ravage Aura, and the Brothers and Voidspace
  Stalkers books. Vanguard is placed and logged in fourteen more books, Hit & Run Shooter, Bounding
  and Quick Throw work in the books that field them, and Unique Hero, Enhanced Watchborn Aura,
  Versatile Warrior Aura and Buff, Grounded Evasion, Spawn and Increased Shooting Range no longer
  tell the player to apply them by hand. Increased Shooting Range, Takedown Shot, Piercing Target,
  Melee Slayer, Hit & Run and Primeborn now work in the six books that field them without a row,
  Piercing Spotter, Precision Spotter and Slayer in the four Age of Fantasy books that do, and Ravage
  rolls for the Duchies of Vinci Scouts in a table game. Precision Charge gives its carrier +1 to hit
  when charging and Precision Fighter +1 to hit in melee. (#1934, #1940, #1943, #1948, #1957, #1959,
  #1962, #1969, #1982, #1994, #2048, #2060, #2083, #2084, #2085, #2112, #2142, #2147, #2158, #2188, #2189,
  #2209, #2235, #2247, #2248, #2252, #2255, #2286, #2426, #2427, #2435, #2441, #2545, #2547, #2549)
- **"Most models" rules read the living models.** A rule that a joined unit has when most of its
  models carry it (Stealth, Fearless, Regeneration and Self-Repair, Fortified, Guarded, Evasive,
  Dodge, Steadfast, Shrouding, Growth Markers, Sturdy, Versatile Defense, Spell Resistance and more)
  is judged on the models still alive. Hit & Run needs every model. Named heroes (Unique Hero) count
  as heroes, a lone joined hero defends with its own Defense, and a joined hero's Fear counts in the
  melee result. (#1978, #1985, #1988, #2004, #2068, #2087, #2130, #2165, #2207, #2216, #2223, #2227,
  #2287, #2299, #2347, #2397)
- **A joined hero plays as the unit its host leaves behind.** When every host model is dead, the
  hero that still stands saves with the Cover bonus when it stands in cover, rolls its own
  Protection Feat, is seen and shot at from its own base, and a charge goes on with it when its host
  dies in its own Dangerous terrain test. A joined hero's longer gun opens the unit's shot when the
  host's guns stop short, and the log names the Hero rule when only the hero's gun reaches. A joined
  hero's own Growth markers (Fortified Growth, Piercing Growth, Defensive Frenzy) tick and are named
  in the battle log, a per-round marker starts in round 1 of a solo game, and a joined hero's marker
  is placed once per round. Unpredictable Shooter on a joined hero's own gun rolls its die and
  names the hero in the log. (#2430, #2452, #2466, #2503, #2522, #2558, #2561, #2573)
- **Movement and deployment follow 3.6.** Cumbersome units may only Hold or Advance and cannot shoot
  after moving. Artillery may move and no longer takes the old -2 to be hit; it gets +1 to hit only
  when it Holds and shoots over 12". A Scout deploys at most 9" ahead of its zone and must end more
  than 9" from enemies that are not Scouts; a Vanguard move must end more than 9" from enemies without
  Vanguard. Reinforcements land within 9" of a table edge and more than 9" from enemies. Bounding,
  Nimble, Dash, Wolfborn, Wave-Step and Rapid Blink move their rolled inches. Only your own transports
  take units, and they can board from 2" away. A unit placed by Spawn or Split cannot take or dispute
  an objective in the round it arrives. Ethereal's placement inside 6" is optional, and its penalty
  lasts for the placement activation. (#1944, #1954, #1977, #1983, #1993, #2006, #2017, #2042, #2052,
  #2088, #2096, #2146, #2181, #2274, #2351)
- **Terrain follows 3.6.** Ruins no longer block line of sight; they are Unstable instead, so a move
  of over 6" into or through one risks a Dangerous terrain test. In Dangerous terrain one model makes
  the whole joined unit take a single test, rolling one die per wound the unit has left, and a
  charger's wounds from it count toward the melee loser. Terrain labels use the 3.6 words (Dense,
  Sight Blocking). (#1952, #2000, #2036, #2091, #2092, #2100, #2102, #2129, #2140)
- **Charges and melee follow 3.6.** Charges are measured edge to edge before the move, and a charge
  you make keeps that pre-charge distance. Models strike from 3" away and up to 3" above or below.
  Every melee hit is rolled before any save, Parry cancels hits after the hit rolls, and the loser of
  a melee is the unit that took more wounds in the whole activation; wounds that Regeneration cancels
  no longer count, and Scourge's phantom wounds do. A Fatigued unit's sixes still hit but set off no
  special rules. Assault weapons also strike in melee, and Limited weapons are one use per game across
  shooting and melee. (#1942, #1953, #1956, #1976, #1980, #2019, #2072, #2134, #2135, #2136, #2277,
  #2349, #2354)
- **Counter, Brace, Dodge and other melee rules follow 3.6.** Impact dice roll before Counter strikes,
  and Counter strikes first only when it chooses to and is not Fatigued. Brace takes Impact dice off a
  charging unit (a Fatigued unit loses it). Dodge costs melee attackers -1 to hit while the unit is
  not Fatigued. A unit whose weapons are all Unwieldy strikes last on a charge, and Imprecise weapons
  hit one worse. Ravage rolls once per round and never while Fatigued, a Sergeant strikes one AP
  better, and Infiltrating Precision Strike strikes one better on its arrival round. A defender whose
  melee weapons are all spent gets no strike-back. Smash, Reap and Decimate weapons re-roll Defense 6s
  like Bane. In a solo game a Crossing Strike weapon no longer strikes in melee: it attacks only when
  its bearer moves through an enemy unit, rolling at the unit it crossed, after NACHTMAHR's moves and
  after the player's own. Regenerative Strength rolls token dice for wounds instead of adding
  attacks, and a Bloodthirsty follow-up strike keeps its Parry. A Thrust handed out by an aura, a buff or a joined hero
  now counts on the charge at the table, and Impact hits take no weapon AP bonus. (#1947, #1950, #1992, #2001, #2003,
  #2021, #2039, #2066, #2116, #2121, #2126, #2128, #2275, #2282, #2339, #2370, #2372, #2378, #2554, #2582, #2583)
- **Melee wounds count once, and a once-only grant waits for its attack.** A charger's wounds from
  the defender's strike-back and a charged unit's earlier wounds no longer count twice in the melee
  result, so the loser no longer flips on a double count. A once Evasive grant such as Blood Dome is
  spent when its unit is attacked, not by its own charge strike, and the Precision Feat is used once
  per game at the bearer's first attack, shot or strike, then spent and logged. The Piercing Feat's AP bonus is paid once per game the same way.
  (#2434, #2446, #2494, #2502, #2585)
- **Shooting follows 3.6.** Indirect weapons fire without line of sight only after a Hold, and an
  Indirect shot keeps the target's terrain cover, held or not; Quick Throw lets them fire after
  moving. Weapons can gain AP when shooting from far away or against a weakly armoured target;
  Pierce ignores the target's positive Defense modifiers; Slayer shots get their extra AP only after a
  Hold. Shrouding takes 2" off a charge and 4" off a shot, shooting at an Aircraft is -1 to hit, and
  Screened and Guarded only help against shots from over 9" and charges from over 6". Brutal, Violent,
  Warbound and Ferocious, and Havocbound, Watchborn and Vinci Tech, work only over their distance
  gates. Unstoppable no longer ignores a minus to hit from the shooter's own rules. Tags and Target
  tokens give a flat +1 when spent, and a human bearer places them like the AI does. A Hazardous
  self-wound hits the bearer model and counts X with Blast(X) or Deadly(X), only Versatile Expert
  skips the pick distance (Warrior keeps it), the unit-level Relentless rule reaches the unit's
  shooting, and shooting reach is measured to the edge of an oval base. (#1946, #1955, #1965, #1971,
  #1987, #2002, #2011, #2038, #2040, #2053, #2054, #2175, #2176, #2178, #2193, #2195, #2196, #2229,
  #2231, #2234, #2244, #2250, #2267, #2288, #2334, #2340, #2400, #2404, #2409)
- **Volleys count their models and bearers right.** Blast's model cap is read before the first
  shot, so the casualties of a Deadly weapon cannot shrink the cap of the next weapon in the same
  volley, in the AI's and the player's volley. Two entries of one weapon share their bearers instead
  of each firing for all of them, and a unit that arrives from Ambush with Ambushing Piercing Shot
  shoots with AP(+1) in its arrival round. (#2489, #2493, #2542)
- **Defence rules follow 3.6.** Warding, Knightborn and Angelic Blessing ignore spell wounds on 2+ and
  ranged wounds on 6+ once past their distance gate. Guardian, Primeborn, Warden and Ossified protect
  against every hit. Entrenched is a Human Defense Force rule (-1 to be hit from over 12" while
  unmoved). A granted Regeneration is spent by the first wounding exchange of its holder, and a 3.6
  save re-roll hurts only the targets its text names. (#1998, #2090, #2152, #2155, #2166, #2184,
  #2243, #2254, #2256, #2262, #2272)
- **Defence upgrades and distance gates play as printed.** Warding and Knightborn roll no 6+ ignore
  die on Deadly wounds from within 9". An upgrade such as Enhanced Sturdy replaces Sturdy's bonus
  from over 9" instead of adding to it, and the log names the replaced rule. Enhanced Warden,
  Enhanced Guardian and Enhanced Ossified cut two points of AP instead of one, replacing the base
  cut, and the log names them. A Scrapper bearer's re-roll of Defense 6s no longer cuts the target's
  Regeneration roll. (#2490, #2492, #2525, #2559, #2564)
- **Morale follows 3.6.** A unit near a tough friendly Hero can test morale on the Hero's Quality.
  Banner keeps its share while only Valiant is gated by distance and majority, and Valiant's band
  belongs to the unit that was hit. A Banner steadies a unit against shooting and melee, not against
  Mind Control. Scourge's 1s on the block roll count toward the shooting morale test. (#1945, #2010,
  #2078, #2309, #2320, #2335)
- **Spells follow 3.6.** Casters use the 3.6 spell lists. Casters within 18" boost and resist a spell
  without line of sight, and a spell needs line of sight only when the spell says so (the spell card
  no longer asks). Spell Drain makes the target take a real Morale test on the tray; a failure costs
  it two spell tokens and leaves it Shaken, and the tokens come from the target chain's caster. Spell
  Amplifier adds one to the bearer's casting rolls, destructive spells add one AP against an
  above-half unit, Mind Control moves a unit only once per round, and spell damage applies the 3.6
  spell tokens. (#1949, #1964, #2063, #2163, #2284, #2289, #2294, #2303, #2305, #2312, #2331, #2333)
- **Game School teaches 3.6.** The lessons show the rules version instead of page numbers and teach
  the 3.6 Dangerous terrain, rout and ruin rules; the melee lesson no longer stalls when every model
  already touches its enemy. (#1938, #2045, #2186)
- **The battle log names the book rule.** Every rule the game applies writes a line that names the
  rule as the book does (for example Smash, Precise, Quick Throw, Scout, Entrenched, Valiant, Brace in
  Melee), including rules that are silent in play, aura grants at battle start and the move rules that
  widened a move. A skipped cover or Regeneration roll is named too. A Surge alias names its 9"
  band only when it has one, and a unit torn by casualties writes a Regroup line when it spends its
  activation gathering. (#1982, #1997, #2074, #2081, #2113, #2222, #2230, #2238, #2249, #2259,
  #2343, #2358, #2365, #2369, #2371, #2373, #2374, #2381, #2386, #2421, #2470)

### Changed — NACHTMAHR (the AI opponent)
- **NACHTMAHR plays rules 3.6.** It reads the renamed 3.6 rules, brings pre-built lists from their own
  3.6 folder, and its choices follow the new rules: it never rushes or charges with a Cumbersome unit
  and knows it cannot shoot after moving, charges a Counter unit only when it will strike back, never
  plans a charge through ruin walls, plays Sergeant and Great Sergeant as the rules say, and counts
  Parry, Brace and Impact the way the game resolves them. (#1951, #1963, #1975, #2035, #2062, #2069,
  #2079, #2093, #2105, #2118, #2154, #2160, #2239, #2283, #2352)
- **Its damage and morale estimates match the game's rules.** The estimates count Artillery, Surge and
  Shred aliases, Screened, Guarded, Pierce, Unstoppable, Dodge, Fatigue, Banner and Valiant, Increased
  Shooting Range, long moves through ruins, Scourge's phantom wounds, a tough Hero's Quality and the
  nine new spell weapon tokens with the same distances and numbers the game uses when it rolls them.
  (#2023, #2101, #2150, #2167, #2173, #2183, #2198, #2204, #2213, #2214, #2215, #2242, #2246, #2263,
  #2264, #2265, #2268, #2273, #2285, #2292, #2304, #2320, #2325, #2326, #2330, #2332, #2338, #2387)
- **Its estimates follow what a spell hands out and what a pick or a Feat changes.** A spell's
  Surge on a unit's attackers, Bane when Shooting and Primal (one extra-attack group, not one per
  channel) count, and a Royal Legion rule such as Lust Boon extends its shooting reach. A spell that
  grants Enhanced Warden, Guardian or Ossified makes it count their two-point AP cut. A Blast
  weapon counts the hero joined to its target, a Sergeant takes its share of the unit's full attack
  pool, and the Precision Feat makes a melee hit one better once. The Versatile Expert, the
  first-fired weapon's pick and the Versatile Attack pick (after the over-9" Sturdy fold) are read
  as the game reads them, a Grounded Precision hero is in cover after a move, Artillery's -1 to hit
  stays withheld from units that moved this round, and a unit wiped by Deadly wounds gets no extra
  ignore die. (#2429, #2432, #2444, #2457, #2458, #2459, #2486, #2487, #2488, #2499, #2500, #2533,
  #2537, #2566)
- **It counts only what its living models carry.** In melee and shooting it uses only the weapons its
  living models still carry, a unit with no melee weapon does not strike back or tire, a Limited
  weapon that already fired is not counted again, and a volley keeps the targets it had when it was
  declared. It shoots a target whose nearest model is in reach, not only one whose unit centre is, and
  no longer offers a charge its own movement check cannot carry out or whose longest route outruns
  the charge band. (#1968, #1974, #2012, #2037, #2049, #2122, #2398, #2403, #2412, #2436)
- **Its planning matches what happens in the game.** It plans with Hazardous self-wounds, climbs
  container edges, reads oval-based heights and sees past forests and ruins the way the game does.
  It sees a container as the box it is, a model that climbs one stands on its roof, and a model that
  walks off a roof stands on the table again. (#1989, #2099, #2406, #2411, #2453, #2515, #2535)
- **It moves and charges the way the table does.** It judges an adopted charge against the charge
  band, not the rush band (a Royal Legion unit with a 14" charge no longer rushes from a 12-14"
  gap), and checks the difficult-terrain cap on the ground the charger crosses, not under the
  target. It flies an Aircraft the straight 30" the table flies, never ends a charging model across
  a wall, and prices the consolidation move after a melee and the Dangerous test it can cost. A unit
  that starts out of coherency may only gather, and a gather that runs pulls it back into
  coherency. A model that ends its move beside a container stops short of it instead of standing
  with its base on the block. (#2440, #2442, #2455, #2465, #2471, #2479, #2485, #2555)
- **Its melee and hold estimates follow the table.** Melee strikers are counted by base edge, a
  charged unit piles in up to 3" before the fight, and a unit that holds in Dangerous Terrain takes
  the test. (#2431, #2437, #2460)
- **It reads a joined unit as the table does.** Wounds beyond a unit's models fall on its joined
  hero, a charge at a unit whose host models are dead fights the hero, and a charge on a unit with
  no living model falls short. A joined hero strikes back for its unit when a charge wipes the
  host's models, a charging hero goes on when its host dies in the Dangerous test, and a routed unit
  takes its joined hero with it. (#2445, #2447, #2451, #2481, #2482, #2484)
- **It shoots and tests morale with its joined heroes in mind.** A shot's range is measured to the
  nearest model of the target's whole unit, joined hero included, and a joined hero's weapons are
  measured from the hero's own base. A hero that sees the target fires the moved volley when its
  host is blind or died in its own Dangerous test. A joined hero's own Increased Shooting Range
  lifts the reach of the hero's gun only, and the hero's base never lets its host's weapon fire from
  out of reach (the log names Who Can Shoot when it refuses one). A wounded lone hero makes its unit
  test morale at half strength, a lone hero whose host died Shaken fails its test without a die, and
  the Banner of a host that died in the volley no longer helps the hero's test. (#2450, #2456,
  #2491, #2498, #2511, #2518, #2521, #2526, #2556, #2572)
- **It acts against a lone joined hero.** It moves, shoots or charges a lone hero that is the only
  enemy left (an activation with no enemy writes one line and holds), shoots one after a Regroup,
  and no longer targets a hero whose host waits in Ambush reserve. (#2512, #2519, #2528)

### Changed — multiplayer
- **Online rooms keep to one rules version.** A room refuses a player who is on other rules and names
  both rules versions. A save made on other rules is refused with a clear message, so a 3.5 table
  cannot be loaded into a 3.6 game by accident. (#1939, #1990, #2579)

### Changed — UI
- **Firefight and AoF: Skirmish set up without a biome.** These two games lay their own generated board (Tiefwerk, the
  ruined town), so the table setup skips the biome step and the later steps move up one. "Lay out the table" shows one
  Auto-Generate Layout card that draws the game's board (Generate again draws another); Ruined Borderland, a
  battle-scale table, is not offered there. On a generated board the layout editor's general entry is gone, but
  deployment zones (including Custom Zones) and mission objectives are placed as on any layout, stay when the board is
  generated again, and reach the table. Grimdark Future, Age of Fantasy and Regiments are unchanged.
- **Placing zones and objectives on a generated board shows the board.** The layout editor draws the board's levels,
  cover and ladders under its grid, and the setup page of Firefight and Skirmish closes up where the biome step was.
- **Models turn toward their direction of travel while they glide**, and NACHTMAHR's miniatures face
  the enemy after deployment and moves. (#1910, #1919)
- **The interface speaks rules 3.6.** The rules version shows next to the game version, the terrain
  tooltips use the 3.6 words (Dense, Sight Blocking, Unstable), and the Game School shows the rules
  version instead of page numbers. (#1999, #2000, #2045)
- **In a solo game your own lines say "You".** The save line reads "You defend" and the dice tray
  header "You roll", not "You defends" and "You rolls". (#2591, #2592)

### Changed — Windows
- **Windows: the game data ships as its own file** (`Niemandsland.pck` next to `Niemandsland.exe`) —
  an antivirus heuristic blocked the 0.3.14.0 download, whose executable carried the game data inside.
  Players still on 0.3.12.0 or older must download the zip by hand once: that version's in-game
  updater replaces only the executable. (#1906)

### Fixed
- **A refused save or online join says why on screen.** The reason used to reach only the log or the
  closed side menu, so the player sat at an empty table without a word; it now shows for 15 seconds at
  the top of the screen, also when a player on another game version tries to join. (#2579)
- **Lacerate no longer switches off Regeneration**: wounds from a Lacerate weapon or spell face the
  target's Regeneration or Self-Repair roll again; only rules that ignore Regeneration (Bane, Rending,
  Unstoppable, ...) skip it, and the battle log now says when that roll is skipped. The AI opponent's
  damage estimates and the rules data count that roll too. (#1911, #1921, #1923)
- **A volley at the other player's unit lets that player roll the saves**: online on their own tray,
  as melee already did, and on a hotseat table with the defender's save prompt; a charge's Impact hits
  too. (#1828, #1905)
- **Wounds that leave a unit at half strength or less trigger its morale test even when no model
  falls**, for example wounds on a surviving Tough model after shooting, a spell or dangerous terrain.
  (#1912, #1923)
- **An interference question waits for a returning owner** instead of calling the seat empty after the
  host's rejoin. (#1887, #1890)
- **Models mode hides the flat terrain tiles after a rebuild too.** (#1888, #1889)
- **A unit that has shot cannot be dragged on afterwards.** An Artillery unit that shot from a Hold
  used to keep the Hold bonus and still advance in the same activation. (#2336)
- **Bonuses that counted twice or at the wrong time are corrected**: Stealth Buff grants Stealth once,
  a moved Artillery's Unstoppable volley no longer gets a phantom +1, and a Precision Target stops
  stacking markers. (#2267, #2337, #2357)
- **Hits that come from no weapon no longer borrow weapon rules.** Trap, Breath Attack, Retaliate,
  Deathstrike and Self-Destruct hits take nothing from the attacking unit's weapon-scoped rules (extra
  AP, Bane re-rolls, Regeneration bypass, Piercing Mark), as Impact hits already did. (#2588)
- **A unit wiped out in one volley is announced once.** The battle log wrote the destroyed line once
  per casualty, a recycle mission put one reserve copy per casualty into reserve, and a volley that
  killed several models of a surviving unit wrote one loss line per model; each now appears once, as
  "X loses N models (a/b)". (#2589, #2590)
- **An open target pick closes when its unit is activated another way**, for example with the unit
  card's Activate button; a later click on an enemy no longer resolves an attack for a unit already
  marked activated, and the log says the pick was dropped. (#2593)
- **A running cast or attack keeps its markers.** NACHTMAHR's end-of-activation clean-up and its next
  announcement no longer delete the rings and attack line of a cast of yours that is still on the
  table, and a marker that is already gone no longer breaks the cast's clean-up. (#2597, #2599, #2600)

### Changed — rules corrections
- **Deadly against Regeneration or Self-Repair rolls once per wound after the multiplication**: a
  Deadly(3) wound is three wounds and three rolls, not one roll before multiplying, even on a model
  with fewer wounds left; what the rolls do not stop is then capped at that model (no carry-over).
  Each roll is in the battle log, and the AI opponent's damage estimate counts the same way. (#1914,
  #1923)
- **Deadly damage spells now land like Deadly weapons**: each unsaved wound of a Deadly(X) spell goes
  to one model as X wounds, all X face the target's Regeneration-family roll (Resistance at its spell
  value), and only what the rolls do not stop is capped at that model. The AI opponent's spell
  estimate counts the same way. (#1920)
- **Wound-ignore and extra-wound rules roll by name.** Each differently named wound-ignore rule
  (Regeneration and Protected, for example) rolls its own die in turn while the forms of one rule stay
  one roll, and a rule that bypasses Regeneration skips only that roll. A weapon's own Shred and a unit
  rule of another name (Warbound and kin) each pay their extra wounds and write their own log line.
  (#2595, #2596)

### Internal
- Automodus rework groundwork (landing preview, lit targets, hover preview, free-point Rush and
  Advance & Shoot, two-instance acceptance) is merged but stays switched off: the radial keeps Charge,
  Advance & Shoot and Rush hidden until the switch-on change lands. (#1853, #1854, #1855, #1856, #1857, #1858, #1859, #1892, #1893, #1894, #1895, #1896, #1897, #1898,
  #1899, #1900, #1901, #1902, #1903, #1904, #1908,
  #1916)
- Test, CI and measurement work: per-row Rust test files and removal of unused stubs, shard weights
  for the new suites, planner and replay-gate fixes, a "most models" reader shared by both engines,
  a check that fails the build when a book fields a rule the game calls automated but has no row for
  it, arena-log and replay-gate fixes, and CI that skips exports for draft PRs, queues one build per
  burst of pushes and builds the macOS export on macos-15. (#1903, #1941, #1960, #1967, #1970,
  #1973, #1986, #2007, #2008, #2009, #2013, #2014, #2015, #2016, #2026, #2050, #2076, #2094, #2117, #2149, #2161, #2169,
  #2201, #2210, #2241, #2245, #2296, #2301, #2307, #2319, #2392, #2394, #2396, #2399, #2401, #2405,
  #2408, #2551, #2553, #2571, #2575)
- Code comments that quoted the rulebook now name the rule and paraphrase it. (#2360, #2390)
- More test, CI and replay-gate work: the AI replay gates print only the really failing acts and follow
  the table's own landings, spell grants and targets, Dangerous Terrain tails, Ethereal repositions and
  lone joined heroes, and count a spell's range grant once; the gdUnit stage runs on 12 shards with
  weights for the suites that run over a minute, and a new suite no longer needs a weights entry; the
  Rust (advisory) workflow runs only when a path it reads changes; the wound-ignore groundwork; Versatile
  Reach's landing is covered at rules epoch 73 again; and the CHANGELOG draft itself. (#2413, #2422,
  #2424, #2428, #2439, #2443, #2448, #2454, #2461, #2462, #2464, #2467, #2483, #2495, #2496, #2504,
  #2507, #2513, #2514, #2517, #2523, #2541, #2594)
- Data and housekeeping: tutorial saves and bundled army lists carry no rule or spell text, store links
  or product picture paths, header comments name the role they play, and the relay's connection limit,
  message-rate window and host-seat reclaim are tidied with no protocol change. (#2584, #2586, #2587,
  #2598)

## [0.3.14.0-alpha] — 2026-10-28

A big one: combat effects at the table, rules automation for two human players (also online), four
solo difficulty levels, eight more missions, a rebuilt Map Layout editor, a dark-panel look across
the game, new graphics for every biome, a longer Game School and a stronger NACHTMAHR.

### Added — combat & effects
- **Combat effects, on by default.** What a resolved attack or cast did is now visible at the table,
  drawn only from the rules' own results and never deciding one:
  - **marks** over the models (wound ticks, a blood marker on a casualty, hits and saves over the unit);
  - **shots** per weapon type along the exact line of sight: tracers, machine-gun bursts, arrows and
    javelins on an arc, flamer gouts, energy bolts, beams, and lobbed shells with a Blast ring (indirect
    fire arcs over walls, with no chalk line);
  - **falls**: blood, sparks and oil, or bone dust, and a falling model with a small shake;
  - **spells**: a charge at the caster and a release per element (arcane, fire, lightning, frost,
    shadow), runes, a meteor and chain lightning, or a collapse on a fail; a lightning **aura** on the
    Frog-Mage.
  - **Gore** (Off / Normal / Extra) sets how bloody it gets, and one **Combat Effects** switch in the
    graphics settings turns everything off.
  - Every player in an online game sees the same effects once; nothing replays after a load, a rejoin
    or an undo/redo. (#1459–#1465, #1511–#1539, #1557–#1583)
- **Calm Mode**, an accessibility switch in Settings (off by default): one click turns down combat
  effects, idle motion, tilt-shift, the selection glow, rain, lightning and grass sway; switching it
  off restores exactly what you had chosen. (#1672, #1679)
- **Skirmish jumps and falls resolve when you drop a model** that jumps or falls. (#1540)

### Added — rules automation & the solo opponent
- **Rules automation for two players at one table.** A table with no AI can switch Rules
  automation on for both players, from the in-game chip: the game rolls and applies the rules it
  knows for each side, the round ends by itself, the turn chip follows and a hand-over line names who
  is next. Out-of-turn actions are refused, and an out-of-turn drag snaps back. A list at the start
  of the game names every rule that stays yours to apply by hand; manual corrections are logged. The
  game names the roller by player, not "You". (#1708, #1710, #1711, #1715, #1717, #1718, #1721, #1729,
  #1730, #1733, #1734, #1736, #1739, #1740, #1753, #1766, #1767, #1781, #1836)
- **Rules automation online.** The two players agree on the level (one asks, the other confirms;
  either can drop back to Manual at once). One unit per side activates in turn, the host owns the turn
  and advances the round, each player rolls on their own tray, and the applied rule lines show on
  **both** screens. Ambush and the round-start recovery run in turn order. A player who drops while on
  turn keeps the turn; the table waits. The host is asked once, when the second player sits down,
  whether to play with rules automation; the switch has its own "Rules" section in the left panel
  that appears after any army import (also online), and the multiplayer texts name the real level.
  An online spell asks the other player, on their own machine, whether to interfere. (#1768–#1775,
  #1777, #1778, #1783, #1831, #1836, #1837, #1842)
- **More rules have a human door** on tables without an AI: Mend, Breath Attack and Storm of X
  are offered to the player, and both sides are asked for their Ambushers. (#1743, #1752, #1762, #1765)
- **No AI without its tick.** NACHTMAHR only takes an army you mark as AI. A plain two-player game
  never silently hands a side over to it: Start Deployment, the game-over verdict, roll labels, the
  activation line ("activated by P1 (Army)") and other texts on such a table name the players, never
  NACHTMAHR. (#1719, #1830, #1834, #1835, #1841)
- **Four selectable difficulty levels** — Dämmerung, Zwielicht, Finsternis and Albtraum — with your
  choice remembered between games. Albtraum, the strongest level, is the default; the game log names
  the opponent actually used. (#1126, #1127)
- **A stronger NACHTMAHR:** at the strongest level it searches a wider set of options and weighs
  units by their army-list cost; it plans its movement per model, including climbing container ledges
  up to 3", and sees painted terrain. It plays the new missions by their roles and never peeks under
  a hidden marker. Its stall check, Dangerous-ground decision and battle-log intent line were
  corrected. (#1207, #1380, #1484, #1485, #1600, #1674, #1678, #1706, #1728, #1788–#1791,
  #1797)
- **macOS can use the neural opponent on Apple Silicon and Intel.** Builds with a working rules core
  and model use it at the strongest level. A build without the core, or a load failure, falls back to
  the decision tree; check the engine named in the game log. (#1133, #1136)

### Added — missions
- **Eight more missions:** Relic Hunt, Capture & Hold, The Raid, Ambush, Last Stand, VIP Escort,
  The Rescue and Smash & Grab. Setup follows each mission's roles, deployment zones, reserves and
  round limit; escort, extraction, hidden markers and returning defenders follow the chosen mission.
  Attack & Defend setup also shows points advice. (#1214, #1328, #1409–#1427)
- **Carried relics stay with their carriers and survive save/load.** Players can choose legal drop
  positions; The Rescue restricts carrying to the attacker. Solo saves also retain the mission and
  scoring state, and owned markers follow the deployment-side choice. (#1119, #1124, #1193, #1195,
  #1198, #1423, #1426)
- **VIP Escort sets up with one click:** the defender places the VIP inside a shaded 6" edge band.
  (#1431, #1433)

### Added — learning
- **Game School gains new chapters** on Activate & Move, Shooting, Melee, Morale & Shaken, Terrain
  and Objectives, plus a spell lesson and a finale against NACHTMAHR. Lessons play against the
  gentlest difficulty. (#1639, #1677, #1684, #1690, #1696, #1697, #1701, #1704)
- **Trial by Fire: First Steps** teaches camera controls, squad selection, movement and measuring
  across six steps on a practice table. It can be replayed; the older box-select lesson now requires a
  real selection box. (#1122, #1178)
- **Lessons run by hand.** Entering a Game School lesson pins the table to Manual (the lessons teach
  the dice tray and manual wounds) and hands your own setting back when the lesson ends. (#1780)
- **"What's new" sheet.** After an update the start menu shows a short bilingual (English / Deutsch)
  release sheet once; Help & feedback reopens it any time. (#1584, #1651, #1653)

### Added — terrain, map builder & graphics
- **Ruined Borderland in one click** under Auto-Generate Layout: a complete table with ruins, woods
  and worn paths, laid as one undo step. The table's biome decides the look of woods, ruins, paths and
  wall-foot scatter; the theme follows a biome change in place and is refused while models stand where
  its pieces would go. (#1536, #1543, #1556, #1562–#1564, #1567, #1609–#1612, #1616)
- **Free-standing solid terrain in every biome:** place a stone-grey block, slab-roof storehouse or
  heather outcrop from the shelf, with soft contact shadows. The storehouse and outcrop support
  their detailed downloadable models, with bundled simpler looks available. (#1474, #1491,
  #1503–#1505, #1507, #1508)
- **A rebuilt Map Layout editor** with clear editing modes, a docked terrain shelf, placement ghost,
  guidance and themed file dialogs. The wheel zooms the editor; it opens in Place mode. Clear terrain
  and Load ask first; loading and size changes preserve an undo step; undo also covers objectives
  and custom-zone vertices. (#1263–#1266, #1268–#1297)
- **New looks for every biome:** a sunset rig with a mood-aware grade, a readable full-moon Night
  mood, desert sand with more contrast, biome-true ground dressing and worn paths, muted felt army
  trays, a walnut table frame, light islands (broken-cloud sunlight) at Sunset, rain that soaks the
  ground, miniature-scale reflections, volumetric table mist and global illumination (High and Ultra), and
  a biome landscape and sky around the table on Ultra. Tilt-shift is now a zoom-fade that is weaker on
  Medium and above. These effects are display only; line of sight and rules are unchanged.
  (#1551, #1552, #1593–#1597, #1599, #1602, #1605, #1606, #1611, #1612, #1617, #1636, #1670, #1699, #1732, #1741, #1757)
- **Menu trees load in the background**, with temporary billboards while their models are prepared.
  (#1099)

### Added — models
- **Saurians and Vampiric Undead** pick up many more unit, weapon and mount names (Gecko Champion
  options, Pterodactyl and Ripjawdactyl mounts, Palanquins, the Queztalcoatl mount, dragon, winged and
  beast mounts for the Vampire Master and Ghoul Champion, wings and weapons), and a unit can show per-model variety from a second sculpt. The Mummified, Titan
  Lords, Rift Daemons and Machine Cults books resolve to their published art. (#1386–#1429, #1442,
  #1506, #1553, #1555, #1591, #1592, #1598, #1614, #1620, #1656, #1657, #1798–#1802, #1810, #1818,
  #1822, #1823, #1840)

Unit names with an apostrophe now find their 3D model. (#1840)

### Changed — UI
- **A consistent dark-panel style across the game:** tool rail, top bar, game menu, unit cards, battle
  log, chat, settings, import/download windows, multiplayer dialogs and tutorial overlays. Combat
  prompts, spell selection, interference and tokens share the same controls. (#1138–#1146,
  #1224–#1259, #1435–#1454)
- **Connection status stays visible**, including a failed reconnect. Esc opens the game menu when
  there is nothing else to close. Regiment frontage uses **B**; **Shift+F** clears sight/range fans.
  (#1140, #1310, #1316, #1440)
- **Activate from the unit card**, and spend the once-per-game Speed Feat from the radial menu.
  Crowded radial menus keep key actions accessible; dropdowns no longer select an entry on the
  opening click. (#1134, #1135, #1147, #1149, #1150, #1194, #1253–#1255, #1313)

### Changed — rules
- **Army Forge is moving to rules version 3.6.** This build plays 3.5.1. An army whose book Army Forge
  already serves in another rules version still imports, but the game shows a notice naming both
  versions; today's 3.5.x books import silently as before. (#1877)
- **Combat modifiers are combined before the final limit is applied.** For example, Defense 2+
  in cover against AP(1) saves on 2+. Shooting range modifiers use the nearest base-edge gap.
  (#1202, #1250, #1251)
- **Counter-Attack strikes first when charged** and its aliases reduce Impact; Thrust's hit bonus
  applies only on a charge. Shaken strike-back, melee wipes, joined-hero morale, Fearless and Mind
  Control resolve more consistently. (#1113, #1114, #1172, #1179–#1184, #1189)
- **Deadly respects Tough models and wound allocation.** Printed Unstoppable and Bane correctly bypass
  Regeneration. (#1115, #1132, #1159, #1190, #1230)
- **Corrected special-rule timing and dice:** Rapid Rush affects Rush only; Teleport is a separate
  reposition; Rapid Charge Mark extends charge reach and lands on the marked enemy; Piercing Spotter,
  Precision Spotter, Piercing Target, Surprise Attack and Crossing Attack follow their individual
  triggers. (#1197, #1200, #1204, #1208, #1209, #1216, #1223, #1231, #1232, #1673)
- **Cover requires models to be fully inside the terrain**, and a joined hero sees through its own
  squad. Stationary AI activations no longer trigger movement-only Dangerous tests. (#1117, #1129,
  #1131)
- **Climbing spends movement distance**, including up and down ruin floors (a step over 3" is
  refused); the mouse wheel selects which floor of a multi-storey ruin a drag lands on. Melee also
  checks its 4" vertical reach, and the 3" coherency allowance uses real elevation instead of a drag
  lift. (#1154, #1155, #1157, #1160)

### Fixed
- **Co-op defensive rolls go to the unit's owner.** Utility buffs also work in human-vs-human rooms,
  and attacker-side spell grants no longer benefit or get consumed by the enemy target. (#1100,
  #1116, #1125)
- **Free terrain has the correct type** for sight and movement aids in every mode; solid pieces keep
  their type through saves and multiplayer sync. Deleted free pieces stop blocking sight, movement and
  placement, stay out of saved files, and undo restores them, including on multiplayer peers; an
  invalid drop returns to its starting position. (#1443, #1460, #1467, #1483, #1489, #1509, #1538,
  #1566)
- **A Tough(6+) monster leaves blood, not an oil-and-fire stain**, and the Vampiric Undead Butcher
  Titan stands on the rulebook's giant base instead of an oversized vehicle oval. (#1403)
- **Graphics presets keep their intended render scale** when switching from a dressed biome to
  Performance; game start reapplies window settings. (#1445, #1447, #1453, #1455, #1456)
- **Leaving a game while a prompt is pending no longer freezes the exit**, and a rebuild of the
  tabletop trees no longer doubles them. (#1761, #1794)
- **Safer map editing:** clearing zones reaches the table, custom zones need three points, and empty
  paint strokes no longer clutter the undo history. (#1289, #1291, #1293–#1297)
- **The Map Layout editor's F1 gap meter measures against the table** and shows a dash instead of
  "inf" where nothing is in reach. (#1262)
- **Duplicated army models become independent copies**, and the unit-card Wounds button respects
  Tough(1). (#1120, #1121, #1123)
- **The host rejects an out-of-turn activation message** in a room with rules automation. (#1783)

- **Leaving to the menu ends the online session**, and the other player is told at once instead of
  waiting for a timeout; a Game School lesson or saved game can be opened right afterwards. (#1832)
- **Online joins are lighter and steadier:** one handshake per join, no rebuild of an unchanged
  biome, and a "Ready" that survives a rejoin. A connection that goes silent reconnects on its own
  within seconds and keeps your seat; a failed reconnect no longer raises a script error.
  (#1833, #1846, #1847, #1848)
- **The battlemap loads without a freeze** after a table load (it used to stall the game for
  about 2.5 seconds). (#1845)
- **Every army tray shows its army's name on a tag**, also after loading a save. (#1839, #1864)
- **The other player's avatar never covers your army trays.** (#1843)
- **Linux players get the rules core again:** the shipped Linux library is built against an older
  system library, so current distributions (for example Fedora 43) can load it instead of silently
  playing without it. (#1827)
- **Clear Table also resets the map-layout objectives and who holds them.** (#1849)
- **The host's panel names the guest's army** instead of the placeholder "Army". (#1850)
- **In online co-op the opponent's interference against an AI cast is asked on the owning player's
  machine.** (#1851)
- **In online co-op a player's own cast is boosted by their own casters.** (#1852)
- **A dropped connection is retried instead of waiting out the deadline.** When the new connection
  a rejoin opens dies as well, the game keeps trying every two seconds until the reconnect window
  ends, so you get back into the game instead of sitting out the whole 25 seconds. (#1866, #1869)
- **A pending save or interference question ends when the other player's link is gone.** Instead of
  waiting two minutes for a player who has already left, the table moves on at once ("owner absent —
  auto-rolled", "no interference"); a player who comes back in time still answers it. (#1867, #1870)
- **The agreed Rules level survives a rejoin.** After a relay hiccup the table no longer drops to
  Manual on its own: both players keep the level they agreed on. (#1873, #1874)
- **A returning guest keeps the army name in the panel row** instead of falling back to the
  placeholder "Army". (#1875)
- **A spell that nobody can interfere with says why** in the battle log (no caster within 18 inches
  and line of sight), instead of leaving the question out in silence; armies without a caster stay
  quiet. (#1878)
- **A guest who is still reconnecting is no longer thrown out by the host after eight seconds.** The
  host waits the same window the guest's own reconnect allows, so a slow rejoin ends seated instead
  of kicked. (#1879)
- **A re-hosted room shows the rules level it really plays** and asks the "Play with rules
  automation?" question again, instead of keeping a stale AUTOMATIC label. (#1880)
- **A cast that nobody can boost says why** in the battle log (no caster within 18 inches and line
  of sight) instead of silently leaving the boost prompt out; armies without a spare caster stay
  quiet. (#1881)
- **An online host who loses its link and rejoins still gets the other player's dice answer.** A
  pending save or interference question keeps waiting for the owner instead of rolling on its own; an
  answer given during the outage is sent again after the rejoin, and a restarted host never rolls
  old dice. (#1884, #1885)

### Internal
- The release job publishes the platform zips under fixed names, and CI is faster (self-healing CDN
  cache, no re-download of the live model library). (#1668, #1676, #1687)
- The relay's `/stats` names the serving machine. (#1669)
- Rules-core speed: fat LTO, faster hashing and distance kernels in the route planner and search make
  AI games cheaper to compute, with identical results. (#1633, #1635, #1647-#1649, #1680, #1688,
  #1695, #1700, #1803-#1806, #1808, #1809, #1811-#1817, #1819-#1821)
- Tooling for AI training and evaluation (teacher-data recorder, experiment knobs, lab tools); no
  player-facing effect. (#1640–#1646, #1658–#1667, #1685–#1694, #1713–#1731, #1742–#1751, #1759–#1760,
  #1763–#1764, #1784–#1787)
- Test and CI work: a check that the shipped Linux library stays within the system-library floor
  (#1827); a test-order fix in the multiplayer handshake suite (#1844).
- Repository hygiene: internal working files, codenames and private paths removed. (#1755, #1758)
- Test-only: a two-window acceptance run walks the player's paths. (#1838)
- The two-window harness can cut the host's link for real, and CI runs that cut on every pull
  request, so the rejoin path is exercised before a release. (#1871, #1872)
- The Havoc Warriors get their own label-map section, so their planned model names resolve once
  those models ship. (#1883)
- The Python-side plan call (`policy_step`) now builds the route seam's index and the route-root split
  like the other plan entry points; no player-facing effect. (#1860)

### Known issues
- **Online with rules automation, right after the host's connection drops and comes back:** the next
  spell can be cast without asking the other player for interference (the battle log says the seat was
  empty), and a question the host stopped waiting for can stay open on the other screen; close it with
  ×. A fix is planned for 0.3.14.1. (#1887, #1886)

## [0.3.13.1-alpha] — 2026-09-25

A quiet follow-up to 0.3.13.0: save/load and multiplayer fixes from a code review, plus the table fixes merged the same day.

### Fixed
- **Multiplayer hardening:** the command channel checks every incoming message before it is handled.
- **Saves keep formed Age of Fantasy regiments.** Their models were missing from every save and from the full-state
  sync.
- **Loading a save restores the object counter and clears empty objective, wall and object lists** — no duplicate
  object ids after a load, no leftovers from the previous table.
- **A saved Solo game keeps its AI opponent**, and mission markers with their owners survive closing Map Layout and
  save/load, so the mission keeps scoring.
- **Multiplayer tables stay in step:** Load Game is host-only during a session (a guest's load used to clear the
  host's table), an ESC-cancelled drag and a radial Delete now reach every table (and Delete can be undone).
- **A loaded save keeps the casters' spell lists.**
- **Fast plus Fast Aura (and Rapid Advance plus its aura) count once** on the movement bands. (#1104)
- **Deadly(X) melee wounds trigger Retaliate.** (#1105)
- **The battle log names normal wounds before the models are removed.** (#1107)
- **The volley outcome banner counts Deadly wounds.** (#1108)
- **The round-end seize log explains the Ambush lock.** (#1109)
- **Autosave notices stay out of the battle banners.** (#1110)
- **Shift+F belongs to regiment frontage only.** (#1111)

### Changed
- **Every release is published as the current GitHub release** (no longer as a pre-release).

### Internal
- Player docs follow the new start menu, the table chooser, the dice window and the Windows self-heal. (#1103)

## [0.3.13.0-alpha] — 2026-09-25

### Added
- **A new main menu.** A native menu over a night-time diorama of six biomes with miniatures; English
  throughout. (#1069)
- **Choose the table size and biome before the match.** 6x4 ft (default), 4x4 ft, or a custom size
  (12–240 in). Loading a save or joining a multiplayer host takes the size from the save or the
  host. (#1069)
- **Tilt-shift depth of field on the table camera**, on by default; switch it off in Settings
  (lighting panel). (#1069)
- **The Ratmen (Age of Fantasy) have their own 3D models** for every unit and legal loadout; weapon
  teams fight with their team weapon on the model that carries it (the team guns used to sit on no
  model and fired with 0 attacks). The models download on first use, like every faction. (#1076)
- **The chosen biome dresses the game table** — ground, light and atmosphere of six biomes (grassland,
  arid desert, frozen tundra, volcanic ash, alien jungle, urban ruins) on the Medium, High and Ultra
  presets; Performance, Low and the Compatibility renderer keep the plain battlemap. Display only:
  line of sight, colliders and rules are unchanged. (#1078)
- **NACHTMAHR plays with the search planner and a neural leaf evaluator in-process.** When the
  Rust core (`NmlCore` GDExtension, now built with the ONNX evaluator) and the packed model
  `assets/solo/brains/erlkoenig.onnx` load, the one player-facing grade runs the rollout search
  (top-k 10, horizon 3) priced by the net; otherwise the decision tree plays exactly as before, and
  the game log says which (`opponent: erlkoenig brain=onnx …` / `opponent: tree — …`). Measured on
  the real table against the shipped tree: 55.3 % over 600 games (paired sign test p = 0.0003,
  21.09.); the wider menu below adds +4.70 points [95 % +2.77, +6.83] over 2,000 paired games on
  seeds no development run ever used (22.09.). (#1052, #1053, #1054, #1055, #1056)
- **The AI moves its models through the Rust core by default** (`NML_CORE_MOVE=0` turns it off).
  A phase instrument showed the GDScript movement planner owning 94-98 % of the slowest AI decisions
  while the search itself took 2 %; the core's planner produces the same moves (2,532 planned steps
  compared over 40 games, both grades, 0 differences). Decision wait on the reference laptop, 20
  games per row: the old tree p50 132 ms / p90 2.7 s / max 10.5 s → now p50 48 ms / p90 0.23 s /
  max 0.73 s; the new opponent p50 486 ms / p90 3.5 s / max 10.3 s → **p50 373 ms / p90 0.67 s /
  max 1.16 s**. The game log names the planner in use (`move=core` / `move=gdscript`).
  (#1056, #1061, #1060)
- **The planner's live menu offers ADVANCE + shoot** (`menu_wide`, default on; `NML_MENU_WIDE=0`
  turns it off), proven equal to the core's menu on a recorded corpus. (#1050, #1057)
- **The core stages its rule files and the model out of the packed build** (`user://nml_core/<version>/`)
  and refuses a game — loudly, falling back to the tree — when a rules file or the row vocab is
  missing instead of searching rule-blind. (#1053, #1054)
- **Privacy & data settings (local only).** A consent screen, off by default, explains optional
  game-record sharing, previews an example record and can save it locally; nothing is sent. An
  in-memory collector for the opt-in path is on `main`, still local-only (see
  `docs/PRIVACY_DATA_SHARING.md`). (#876)
- **The off-table tray groups reserves by arrival class**, with headers and counts. (#832)
- **Wreck spill shows a formation ghost at the cursor** after the automatic placement. (#828)
- **The Solo panel has a mission selector, driven by the mission catalogue.** (#640)
- **The chosen biome's reference trees stand on the game table** (display only; rules and line of sight are
  unchanged). (#1083)
- **The dice window in the new house style:** classic white dice on felt. (#1087)

### Fixed
- **Model downloads no longer depend on the frame rate.** On a slow or busy machine the online model
  list fell back to the built-in one (newly published factions showed as placeholders) and big models
  failed after three 2-minute attempts. Downloads now read up to 4 MiB per frame and give up only when
  no data arrives for 30 s. (#1075)
- **Windows in-game updates install the whole release.** The update helper replaced only the `.exe`,
  so the Rust extension next to it was never installed and an updated game silently played the
  decision tree. It now waits for the game to exit, replaces every release file and rolls all of them
  back if one copy fails. The release job also refuses a tag that does not match the game's version,
  which would offer the same update on every start. (#1073)
- **Windows games updated in-game from 0.3.12.0 get the rules core.** The 0.3.12.0 helper installed
  only the `.exe`; on its first start without the core, the game copies the missing
  `nml_core_godot.dll` from the downloaded update (only if that update is this exact build) and
  restarts once. If the core still does not load, it gives up and the decision tree plays. (#1074)
- **No more false "apply it manually" notes in solo games.** The battle log told players to apply
  rules by hand that the table already resolves (a stale list; Army Forge item names such as
  "Jetpacks" read as rules; prefix matches) and printed a manual note for spells whose effect the
  table applies. (#1072)
- **Rapid Charge (and its Aura) extends only the Charge move**, as the army books say ("+4" when using
  Charge actions"); it lengthened the Rush band too. (#1072)
- **The battle log speaks to players.** AI records no longer show empty trace lines, training
  feature dumps or the evaluator's hash; the look-ahead is one plain line. (#1068)
- **No engine "material is null" errors when models die.** The grey dead-model look no longer sets a
  hidden material under the base decor's override, which printed four engine errors per base when
  the node was freed. (#1071)
- **The unit strip is filled after loading a save.** It was only built when an army was spawned
  fresh. (#1069)
- **Co-op multiplayer against the AI:** the AI designation reaches every player, and the owner of an
  attacked unit rolls its own saves. (#835, #836)
- **Spell-granted rules apply where they act** — Quick Shot, Rapid Charge, Slayer, Unwieldy, Piercing
  Fighter, Unpredictable and Indirect. (#829, #833)
- **Fear(X) counts in the melee-won comparison.** (#809)
- **Bestial Boost, Rending in Melee, Surprise Attack's first-activation burst, Rapid Charge Mark and
  Great Musician's +1" move now apply on the table.** (#804, #805, #811, #819, #870, #871)
- **AI:** a Rush capped to the Advance distance is demoted to Advance + shoot. (#813, #821)
- **A short charge lands on the table's approach vector.** (#875)
- **Ranged Slayer fired in the core but not on the table.** The table now resolves the range-gated
  ("ranged_over") AP(+2) spec at the conditional-AP seams — the one gap of the table-side parity audit (#785). (#784)
- **The Solo arena's both-AI round loop grants Second Wind.** (#503)
- **Five in-game HUD defects:** a tooltip that stayed after loading, the ruler readout, the AI reasoning line,
  missing glyphs and the strip test. (#1080)
- **The table chooser fills the window height at every aspect ratio.** (#1081)
- **Loading a save no longer reads every unit as a joined hero** (a script error on load). (#1085)
- **The main menu shows a still of the finished backdrop until the live scene is ready, then crossfades;** the
  tree parse runs off the main thread. (#1086)
- **Unit cards no longer cut anything off** (names, rows, rule tooltips, the first tooltip). (#1088)
- **The game record names the opponent the game really ran.** (#1090)
- **The destination text no longer promises an upload.** (#1091)
- **The tutorial table never hands player 2 to NACHTMAHR.** (#1092)
- **Multiplayer: a sync superseded by a connection drop no longer spawns models** (the nightly soak blip). (#1101)

### Changed
- **The Rust rules core ships in the Linux and Windows exports.** CI builds the extension and places
  it in the exports (first dormant, #873, #874); since #1055 the release build uses it by default for
  NACHTMAHR (see Added). macOS ships without it, so NACHTMAHR plays the decision tree there, and the
  release job waits for the Rust workspace checks.
- **AI decisions fixed.** The menu targets the UNIT and offers the charge it can reach; a joined Caster hero can finally
  cast; a combat intent aimed at a joined hero fights its HOST; Unstoppable follows the table's dice path; the over-9"
  modifier gate measures centre-to-centre; an absent knob key reads as OFF. (#492, #495, #502, #601–#602, #605)
- **Biome tables keep their mounds; mines and signs sit on the surface** (no noise relief on the game table). (#1082)
- **Models share one texture per texture file** (less video memory when an army repeats a model). (#1096)

### Internal
- **Objective-token rush reach.** The fast core's objective token carries two new columns — t[10]/t[11], the per-side count of units whose base-edge gap to the objective is within the last-round flip band (`OBJECTIVE_CONTROL_IN + live rush`), a superset of the contest count. Token vocab bumps to 3. (#1026)
- **The mission catalogue reaches the AI twin.** The Python side can play the ten catalogue missions from `missions.json`
  (missions R1, default duel), and the twin sets deterministic mission-marker placements. (#623, #639)
- **AI rules fidelity — thirteen more named rules ported to the fast core** (all behind a frozen epoch gate).
  CORE-side: Crossing Attack (any executed move through enemy units strikes them; #770), Retreating Strike (the
  shared Ravage dice fire once per round on the post-melee move; #772), Extended Buff Range (relayed utility picks
  through a radio/runner carrier; #773), Spell Accumulator (token battery casters may drain; #774), Reanimation with
  its aura (a model stands back up at the activation step; #777), Delayed Action (the core can finally PASS — the
  Pass Turn primitive per the #775 design; #778), Coordinate (the bearer hands its activation to a chosen friend;
  #780), Mind Control's displacement arm (a failed morale test shifts the target up to 6"; #783), Transport (the
  loader now parses the unit's own Transport(X) capacity, so the core fills transports; #787), Vengeance (a
  marker-on-kill counter pays into the bearer's later attacks; #790), and the Re-Deployment param stamp (census
  evidence; the optional re-place choice stays table-side; #781).
- **The value net sees the rules it could not read.** Encoder vocabulary v7 appends the 12 core-ported names the
  unit band had no room for (#786's blind set) to an open-ended unit2 band. (#789)
- **Rules epochs 8–11.** The planner's rush demotion moved behind a new frozen gate (epoch 8, #837)
  and every record header now stamps the epoch (#844); the Mark grants switched on by #870 apply
  from epoch 9 (#878); the core reads the table's distinct CHARGE band behind `EPOCH_10_CHARGE_BAND`
  (epoch 10, #882); the SOLO move-grant evidence reads land at epoch 11 (#898).
- **More named rules ported to the fast core:** Spawn (named templates and the round-boundary
  arrival), Teleport and Ethereal, Spell Conduit, the once-per-game feats (Speed, Takedown Shot,
  Precision, Piercing), Sturdy, Surprise Attack, Grounded Speed, the Rapid Rush and Rapid Advance
  grants, Reinforcement's round-start driver, Entrenched, Growth Markers' defence facet, Swift and
  Swift Aura negating Slow, the Indirect to-hit penalty, and the Utility Buff AP/Defense reads;
  encoder vocabulary v9 — #908 appended the eight core-ported names that still had no encoder slot
  (`unit2` slots 1017–1024), which is the layer that actually binds coverage: 447 of 452 names now
  have a slot, against 446 of 450 ported to the core. (#792, #793, #797, #800, #803, #808, #810,
  #818, #827, #831, #838, #839,
  #841, #842, #843, #848, #852, #853, #856, #859, #860, #861, #862, #864, #865, #879, #908)
- **AI rules fidelity — named rules ported to the fast core.** Split fire (a volley per target group), Mend, Re-Position
  Artillery and the Utility Buff bridge, Breath Attack, Shot Modifier with melee leg and flat / over-9" siblings, Hit &
  Run (incl. Fighter + Shooter), natural-6 extra attack dice, Growth Markers, Second Wind, Vanguard, Resistance,
  Unpredictable Shooter, Retaliate(X), Bounding (the table records the traced D3, the twin replays it), Quick Shot,
  Instinctive, Deathstrike with Self-Destruct's death half, Versatile Reach's charge half. (#476, #479, #485–#487, #489,
  #493, #497–#498, #501, #507, #510–#512, #525, #527, #554, #569, #579, #582, #587, #594)
- **AI rules fidelity — outcome and grant rules.** Fear(X) counts in the melee-result comparison (W4); Limited weapons
  fire once per game (L1); conditional AP (Piercing Assault family) applies in the dice path (L2); spells that grant a
  rule take effect until the end of the round (E2); grants_rule ports for Rung D auras and Rung E buffs plus Rung E
  Marks/Debuffs; table-fidelity knobs: ADVANCE+shoot candidates (W1), 2" melee reach (W2), the 3" post-melee
  consolidation (W3), a legacy gate for Versatile Reach's charge bonus; the hand eval can follow the referee's marker
  rule, and the dangerous-end morale test runs after terrain losses. (#595, #600, #612, #615–#616, #620, #629–#630,
  #637, #641–#642, #644)
- **AI rules fidelity — how the twin sets up and moves.** Rulebook-legal objective count and placement, seeded
  identically on table and twin (doctrine behind a knob); deployment parity and the rulebook's alternating deployment
  turn order in twin and arena; Ambush reserves arrive with dormant strength, the two distances and the Beacon pass; the
  position-solver ladder routes non-charge moves through plain_move (terrain projection, displacement caps, collapse
  ladder, stall escalation, bounded straggler pull); self-play reads the table's per-model sight and the shoot leg asks
  the whole resolve question. (#473, #481, #484, #505, #509, #514, #519, #523–#524, #537–#538, #555, #565, #567,
  #575–#577, #581, #583, #586, #589, #592–#593, #599)
- **The census no longer counts a primitive literal as a rule-name read** (Mind Control un-flipped, then
  honestly re-earned by its displacement port). (#782)
- **The S5 (Reinforcement) seam, part 1:** `arrive_one` takes an arrival zone — the shared-signature change alone,
  ahead of the mid-game unit-creation port (verdict corrected PORT → DESIGN in #779). (#788)
- **Wave-4 docs:** the Delayed Action primitive design (#775), the table-side parity audit A (#785), the
  encoder-slot gap memo (#786), and the 5 core-grant-missing auras classified (#791).
- **Training and self-play.** The outcome gate replays whole recorded games from the deployment on the table's dice
  tape; fitted, residual and blend eval modes; the policy-net steps (candidate dump, outcome rows, Rust loader; ORDER
  mode with policy gate and holdout); expert-iteration and value-net seams (trace.cands, aux targets, cand_logits_fn,
  pool_value_fn, batched leaf_value_fn); Gen-0 corpus tooling (stats reader, replay-fidelity proof, shards,
  policy_tokens); per-seat A/B drivers; shipped defaults record the evidence-backed table knobs. (#471–#472, #474–#475,
  #480, #482–#483, #496, #499, #515, #521–#522, #533, #563–#564, #571, #573, #584, #588, #597–#598, #608–#609, #618,
  #621, #624, #627, #633, #643)
- **Gates, census and analysis instruments.** Rule universe and fire census with stricter credit (PORTED only on an
  exact read, no aura token over-credit, the aura_live report, N/A class, universe extended to weapon and core-book
  names); dice_gate split-aim injection, --only-rule with spell-granted bearers and X-Aura base shapes, --movement
  {rigid,table}; move_call_gate; per-model same-move agreement and a position check; recorder ledgers and
  per-candidate scores; the ambush ARRIVAL gate with corpus oracle; deployment_gate interleave_order;
  charge_landing_census; outcome_gate --knobs shipped|legacy; replays honour every stamped knob. (#477–#478, #488,
  #490–#491, #494, #500, #506, #516–#517, #520, #568, #570, #572, #574, #580, #585, #596, #603–#604, #607, #611, #614,
  #632, #636, #796, #840, #858, #869, #877)
- **The game narrator.** Prose + board SVG + dice trail analysis mode; --stats with advance+shoot, morale-test and
  Limited counts; the reserve metric reads dormant/arrival fields; labels fixed (unsaved honours Blast/Deadly, contact
  = melee dice only, the count-1 morale die is a morale test, dangerous-terrain tests are not attack dice); arena
  records replay without a prescreen header. (#578, #591, #606, #610, #619, #625–#626, #631)
- **Tests and CI.** Mutant-killing tests for the block-B rule functions and the mv solver; the forge_mutants test forge;
  a CI fast lane for core-only PRs; the nml-core-py pytest suite runs in the core job; the core crates job is blocking,
  not advisory; monkeypatched globals restored for a green pytest run; mission.rs scoring arms pinned; digests
  re-pinned after the dangerous-end-morale port. (#504, #508, #513, #526, #613, #617, #622, #628, #645, #798,
  #801, #815, #817, #830, #834, #849, #851, #855, #866, #867, #868, #880, #881, #883, #884)
- **Core input validation.** Network weight dimensions and Spawn templates are validated on import.
  (#886, #887)
- **Docs.** Stale charge_contact_slots comments corrected. (#518) The current-vs-released rule-resolver
  wording was clarified. (#885)
- Changelog catch-up for #1068, #1071, #1072, #1073 (#1077); the manifest merge test accepts the multi-material
  `materials[]` form (#1093); the list-to-profile tool puts Rapid Charge and Royal Legion's charge bonus on the
  charge band and reads the bundled manifest from the repo root (#1094, #1095, #1102).

## [0.3.12.0-alpha] — 2026-08-06

### Added
- **Line of sight respects height now (Elevation, Phase A).** Every sight question — can this
  unit see that one, is it in cover, what does the sight fan show — flows through one volumetric
  check that knows how tall things are, instead of several flat-map approximations that could
  disagree with each other. Hills, ruins and walls block by their actual shape, and the AI and
  the human previews read the same truth. (NML-972; closes NML-968)

### Fixed
- **The AI no longer charges what it cannot hurt.** Community playtest, three rounds in a row:
  fist-swinging infantry rushed a Tough(15), 2+-save battle tank for near-zero expected wounds a
  charge, wasting every activation. Before charging or chasing, the AI now compares its expected
  melee wounds against a floor; a hopeless target is refused, and a pure melee unit walks toward
  the nearest enemy it CAN hurt instead — both decisions say so in the battle log. Missing melee
  data proves nothing and never triggers the gate. (#321)
- **The AI commits to its movement targets.** Units no longer flip-flop between two similar
  targets round after round, bleeding walking distance: once chosen, a target is kept unless a
  new one is clearly better (dies, becomes unreachable, or beats the old one by a real margin) —
  and the hold is noted in the battle log. (#319)
- **A holding AI caster says why.** When the AI's caster does nothing in its activation — no
  tokens yet, nothing castable in reach, no spell data — that silence now surfaces as a battle-log
  note instead of looking like a dead feature. (The silent community game had a simpler cause:
  that bundled AI list contains no caster at all — tracked as #328.) (#320)
- **Attacker-side spell buffs finally reach the attacker.** Calculated Foresight's token was
  consumed with a clean log line, but the promised re-rolls never happened: the grant was read on
  the wrong side of the shot. Buffs that aid the ATTACKER now ride along into the attack they
  boost. (NML-987)
- **Vehicle silhouettes win the base-size guess again.** A unit whose keywords said both
  "vehicle" and "walker" fell into the walker branch and got a man-sized base; vehicle keywords
  outrank walker keywords in the fallback now. (NML-993)
- **Multiplayer says out loud that it is manual play.** A persistent status line during
  deployment and a toast at the flip make clear that multiplayer resolves by hand — dice,
  measuring and honesty between players — so nobody waits for an automation that is not there. (#322)

## [0.3.11.1-alpha] — 2026-08-04

### Fixed
- **Once-per-game move feats no longer count twice.** A unit with Speed Feat (an Orc War
  Banner's gift) advanced a measured 10" and then shot: the rule's "+2\" Advance / +4\" Rush"
  text was baked permanently into its move bands AND granted again by the once-per-game spend —
  6 base + 2 + 2. Such texts stay out of the permanent bands now (the same guard the pick-one
  rules already had); the bonus arrives exactly once, in the activation that spends it, and the
  spend line in the log names the unit. This also trims the move rings, which previewed the
  inflated band. (NML-982)
- **Split fire no longer offers a dead model's weapon.** A heavy weapon team down to one model
  still listed all three guns in the split-fire ask; picking a dead gun would roll zero dice and
  silently waste the split. The ask now lists only weapons with living bearers — and a unit with
  a single living weapon left gets no split ask at all (one gun cannot split). The dice were
  always right; only the ask lied. (NML-983)

## [0.3.11.0-alpha] — 2026-08-04

### Fixed
- **Spell Conduit measures like the ruler now.** The +1-to-casting check read unit centre to
  unit centre while every other ranged check — and your measuring tape — reads base edge to
  base edge, so a conduit on a wide base lost its legal +1 (the AI's own conduit sweep already
  measured edges). One measuring convention everywhere. (NML-981)
- **The spotting laser was invisible equipment.** Three models of a squad buy Spotting Lasers and the
  unit card showed nothing: not the item, not its rule. An upgrade only a *subset* of the models buys
  never enters the unit's rule list — it lives as an item grant and on the carriers' own loadouts, and
  the card deliberately hides item-granted rules behind the granting item's tooltip. Only the item
  itself was never listed, so both halves vanished. This hit every granting upgrade, not just the
  laser — a Weapon Team and its Tough(3) disappeared the same way. The card lists the item now (its
  granted rule stays where it belongs, in the item's tooltip), and the models that bought it carry it
  on their base ring — equipment is always a bought upgrade, so the strict-minority test that guards
  base weapons no longer hides a 3-of-5 purchase.
- **The To-hit breakdown now names a spent Spot marker.** Removing markers from a spotted target
  really did buy the +1s — the threshold said 2+ and the tokens vanished — but the line that explains
  the number ("Good Shot +1, Targeting Visor +1 → hits on 2+") never mentioned them, so the paid
  bonus read as a free one and the removal read as loss. Both volley paths now fold the spend into
  the breakdown as "Spotted +X", and the line appears even when the marker is the only modifier.
- **The ruler no longer calls a legal roof cast blocked.** Since the container-roof fix, a unit
  standing on a container sees over its own box and its shot or spell resolves — but the measuring
  line still painted itself red first. The drawn line hugs the table for readability, and the verdict
  asked the sight check with those flattened points, so the roof exemption never fired for the
  display. The verdict now reads the measured objects' real heights (the drawn line stays where it
  was); ground-to-ground measures are untouched.
- **An Unstoppable melee weapon now really ignores the penalties.** The rule strips negative to-hit
  modifiers from its weapon's rolls, and both shooting paths honoured that — but the melee strike
  composed an Evasive defender's -1 into an Unstoppable weapon's roll silently, one worse than the
  book says, with no line in the log. The same clamp now sits in the strike phase and writes the same
  "negative to-hit modifiers ignored" line. Fatigue is not a modifier and still forces unmodified 6s.
- **Precision Spotter's "Spot" could be clicked, but no target could be picked.** The action fired and
  then nothing happened: every click after it just selected a unit the ordinary way — no marker, no
  roll, no refusal, no line in the log. The wiring from the wheel to the click was intact; the search
  for legal targets in front of it was not. It asked a coarse question — one line from the centre of
  your unit to the centre of the enemy, terrain only — while the shooting it feeds asks a far more
  careful one, per model and with the real base widths. A single clipped centre line was enough to
  leave the candidate list empty, and the action then bailed out **before** arming the click, which is
  why the following click fell through to normal selection. Spot now uses the same sight the volley
  uses, so an enemy your unit can shoot at is an enemy your unit can mark. When nothing really is in
  sight, the log names the nearest enemy in range and what blocked it, instead of the action quietly
  doing nothing.
- **A unit standing on a container roof was blind again.** Climbing onto a container is supposed to let
  a unit see over what stands around it, and that exemption exists — but it was undone a few steps
  later. A container from the map layout also paints its footprint into the flat grid that the sight
  line walks across, and that walk knows nothing about height: the very first sample of the line lands
  inside the shooter's *own* container, reads it as a solid obstacle and refuses the shot. A model on
  the roof therefore measured exactly like a model standing in front of the container. The walk now
  remembers which box an elevated model is standing on and steps over that one box's cells only; every
  other terrain type, every other box and every ground-to-ground line measure byte for byte as before.
  One caveat when you retest it: judge it by whether the **shot resolves**. The drawn sight fan still
  ignores height and will keep painting the old, cut-off picture until that surface is rebuilt.
- **A unit shot below half strength sometimes took no morale test.** Two independent holes let the test
  slip past. First the counting basis: when you allocate wounds by clicking, they may legally land on a
  hero attached to the unit — but the trigger that asks "is this unit below half strength?" counted
  only the unit's own models, while the rule that decides the outcome counts the whole joined chain. A
  wound clicked onto the hero was invisible to the trigger. Second the dice path: a volley made
  entirely of Deadly or Takedown hits produces no wounds on the ordinary damage path at all, and the
  morale hook was gated on exactly that count — so a missile launcher could take half a unit off the
  table and ask for nothing. Both now read the same combined chain and the same total, so the test
  comes when the rule says it comes. A unit with no hero attached behaves exactly as before.
- **A fresh install warned about sound files it had just downloaded correctly.** On a first boot the
  start menu builds two separate audio libraries — the menu music and the diorama's war ambience — and
  both went after the same nine files in the same frame. They also shared the same temporary file while
  downloading, so the two downloads wrote into each other: whichever finished first filed its file away,
  and the loser then checksummed a file that had vanished or was garbled and reported a mismatch, nine
  or ten warnings per cold start. It could leave a sound uncached altogether, and the loser's still-open
  handle kept writing into the file that had already been verified. A download is claimed once now: a
  second asker waits for the first and then simply uses the finished file. A cold boot fetches each file
  exactly once, at half the bandwidth, and says nothing — because nothing is wrong.
- **Placing a returning Reinforcement unit by hand froze the round.** The placement ghost opened
  correctly and took your click (or your cancel) correctly, and then the game simply stopped: the step
  waiting for you to finish was watching a *copy* of the flag its own buttons set, so nothing you could
  do would ever end that wait. Because reinforcement arrivals are resolved inside the round-start
  sequence, the whole round stalled there — no error, no message, just a table that never took its next
  turn. The wait now watches the value the buttons really change. Only that one placement was built this
  way; every other wait in the game was already fine.
- **The AI stopped freezing in place when it boxed itself in.** Once the planner learned where the table
  really ends, a unit penned in behind its own line could no longer escape across the edge — so it did
  nothing at all instead: whole units declared a Rush toward an objective 25″ away and then held their
  ground, round after round. The escape hatch built for exactly that situation, a sideways step out of
  the crush, was starved by the very collapse it exists to rescue. When the straight path forward finds
  no legal end spot, the planner retries at half, then a quarter of the distance — and the sidestep
  inherited that leftover, so a unit granted 14″ probed for room at 1.75″, which is inside its own
  formation by construction, found none and gave up. A blocked lane straight ahead says nothing about
  how far a unit may walk sideways, so the sidestep now measures against the band the unit was actually
  granted. No rule value changed; boxed-in units get out of their own way instead of standing still.
- **NACHTMAHR knew what a fireball is worth, but not a blessing.** Its spell evaluation could price 765
  of the 1356 spells in the books; the other 591 — almost everything that *grants* a special rule —
  came out worth exactly zero. A Furious or a Rending blessing was therefore worth the same to the AI
  as casting nothing: the sharp grades never picked one, and Veteran, which skips zero-value casts,
  actively refused them. Six more grant families are priced now, each by the same yardstick the AI
  already applies to a weapon that carries the rule natively — Furious, Relentless, Rending, Surge and
  both Indirect forms are worth exactly the extra wounds they buy, with no new evaluation model and no
  invented number. What is still unpriced is named rather than hidden: defensive grants (a buff is
  measured as a delta on its target's own attack, and survivability has no channel in that chain yet),
  action-economy grants like Unstoppable or Quick Shot, and the "Boost" upgrades that only fire when the
  base rule is already on the model.
- **A caster on a coin flip now spends the token that buys the cast.** Every casting token was weighed
  against one flat floor, and the first token is only ever worth a sixth of the spell's value — so for
  any spell below a certain value it bought "nothing" on paper, and the caster rolled its straight 50/50
  with two payable tokens still in hand. That floor prices a *held* token against some later cast; but a
  later cast starts on the same unboosted roll, so a token held for a future coin flip cannot be worth
  more than the same token lifting this one. At or below an even chance the floor drops to zero and any
  positive gain buys the token; above it, the old floor applies unchanged. Casters that used to sit on
  their tokens for a whole game now spend them where the roll is genuinely on the edge.
- **A shooting-range bonus let you declare the shot and then dropped every weapon.** Royal Legion's +4″
  and the spell tokens that extend shooting range were counted when the game judged whether a target may
  be declared at all — and then forgotten by the gate that decides which of your weapons actually fire,
  which measured the printed range only. A boosted shooter could legally pick a target 26″ away with a
  24″ rifle, and the volley then ended **without a die and without a word**. That is the same silent
  refusal already closed from the target's side (Aircraft, Ranged Shrouding); this is the shooter's side
  of it. The bonus now rides the single place that answers "how far does this weapon reach" — the
  pre-filter, the per-weapon filter and the per-model sighting — in the AI's order: printed range plus
  bonus first, any shrink applied to the sum. The battle log names the rule that granted the reach and
  the weapons it lifts into range, because a gun firing past the number printed on its card reads like a
  bug just as much as one that stops firing for no stated reason.
- **The AI walked off the short edge of a 6×4 table (#215).** The movement planner was told the board
  size as a single number, and the caller handed it the longer side — so on the standard 6×4 ft table it
  believed the short axis ran to 72″ instead of 48″, a phantom strip of 72″×24″ of open ground past the
  edge. The search did not merely tolerate those cells, it routed **through** them: units cut corners
  across ground that is not there and came to rest off the table, up to 24″ past the edge in the worst
  case. Both axes are measured separately now, from the route search down to the terrain sampling, and a
  final gate clamps any plan that still points off the board before it becomes real positions — with a
  battle-log line naming the unit, because a silent correction reads exactly like a broken game. A
  square table measures exactly as it did before.
- **The rules inventory called two automated rules manual.** *Caster Group* (the unit casts with as many
  spells as it has living bearers) and *Spell Accumulator* (the token battery casters within 12″ may
  draw from) have been running in the engine since they were built, but their entries in the rules data
  still carried no mechanic — so the inventory the battle log prints at the start of a game kept listing
  them under "NOT automated (apply manually)" and asked you to do by hand what the game was already
  doing for you. The data now says what the engine does.
- **"Unload" was missing from the transport's radial menu.** Loading a unit into a transport *is* that
  unit's move action, so its activation is spent for the round — and the rulebook is right that it may
  not then also climb back out ("units can't both embark/disembark as part of the same activation").
  The menu enforced that by simply **dropping the entry**: no option, no reason, nothing. Load a squad
  in round 1 and the transport's menu had no Unload at all, which reads as a broken game rather than as
  a rule. The entry stays now — greyed, labelled *"Unload X — already activated"*, with a tooltip that
  names the rule and says the unit can exit next round. The same silent hide sat on the other side
  of the door — a unit that had already acted got no **Embark** entry either, so a transport parked
  right in front of it offered nothing at all; that one is greyed and explained now too. Nothing
  about what is *allowed* changed.
- **A destroyed transport's cargo skipped the dangerous terrain test on the AI's side.** The rule gives
  a wrecked transport's passengers three consequences at once: they take a dangerous terrain test, they
  are Shaken, and they must be placed fully within 6″ of the transport before it is removed. Shaken and
  the 6″ placement were carried out; the dice were left in the player's hand — the same deal every other
  dangerous terrain test in the game gives you. But NACHTMAHR has no hand, so for an AI-owned unit the
  test was never taken by anyone and the rule quietly did not apply. The engine rolls that side now, on
  the real dice tray, with the same per-model/Tough(X) count the movement path uses (deferred a beat, so
  it can never land inside the roll that killed the transport). The battle-log line also **quotes** the
  rule and names all three consequences in order, so the dice you are still asked for read as the rule's
  demand instead of the app's.
- **The AI's explanation faded out before you could read it.** NACHTMAHR's attribution and outcome
  messages — which unit it picked, what it shot, what the roll did to whom — vanished on a six-second
  timer while the AI still held the turn, so there was no way to study them. They stay up now until the
  next event replaces them or you click them away. Plain operational notices (export path, autosave, a
  refused button) keep their fade: they report on the app, not on the game, and they repeat on demand.
  A **Settings** toggle ("AI Explanations Stay Up", on by default) hands the old fade back.
- **Nine aura families granted a rule that resolved nowhere (army-book).** An army-book "*X* Aura" reads
  "this model and its unit get *X*", and the import expands it by writing the bare name *X* onto the unit.
  That only does something if *X* actually resolves — and for nine families nothing did, in either of the
  two ways it can: the aura entry carried no mechanic of its own, and no rule of that name existed for the
  carrier's book. **66 book entries across all five game systems** promised an ability the table never saw:
  *Shred when Shooting*, *Rending when Shooting*, *Unstoppable in Melee*, *Unstoppable when Shooting*,
  *Precision Fighter*, *Precision Shooter*, *Precision Charge*, *Increased Shooting Range* and
  *Hit & Run Fighter*. They resolve now, each through the mechanic its printed text describes — extra
  wounds on a blocked 1, AP(+4) on unmodified 6s, wounds that ignore Regeneration, +1 to hit, +6″ range,
  the 3″ step out of melee — so every one of them writes the battle-log line its primitive already wrote
  for the books that had it. A standing test now fails if any future aura ships granting a dead name.
- **A rule printed for one half of the game no longer fires in the other.** Rules carry a
  melee-or-shooting gate in their data, but the engine read the shooting half in exactly **one** place, so
  everywhere else the gate was silently one-directional. *Shred in Melee* also shredded when shooting and
  *Shred when Shooting* also shredded in melee; *Predator Shooter* spawned its extra attack in melee;
  *Good Fighter* and *Precision Fighter Aura* added their "+1 to hit **in melee**" to every **shot** while
  never reaching the melee they are printed for, and *Precision Charge Aura* paid out on every shot instead
  of on a charge. Both halves are now the same question asked by one function, and the charge-scoped bonus
  is handed the charge it needs. The skirmish books shipped two of these live, so this is a fix you can
  feel, not only a guard for the new data.
- **"Unstoppable" no longer cuts through Regeneration for rules that merely start with the word.** The
  Regeneration-bypass fallback matched unit rules by *prefix*, so *Unstoppable in Melee* and *Unstoppable
  when Shooting* bypassed Regeneration in **both** halves whatever their gate said — and *Unstoppable
  Mark*, which is a mark you put on the **enemy**, bypassed it for its bearer. The fallback matches the
  exact name now (the same "Ferocious lesson" the other rule checks already learned).

### Added — rules automation & pacing
- **Traversal (army-book).** *"May move through friendly and enemy units"* — the last rule of the
  automation campaign that had never been built. A carrier's route may now run straight through bases,
  friendly and enemy alike, instead of squeezing around the wall of bodies in front of it. Terrain is
  **not** waived: unlike Flying, a Traversal mover still stops at walls and impassable ground, and it
  still has to end its move in a legal spot with the ordinary spacing to everything around it — the rule
  is about the way there, not about where you stand at the end. NACHTMAHR plans with it, and each of the
  three outcomes writes its own battle-log line: the rule applying, terrain still blocking despite it,
  and the end position still having to be clear. Goblins and Ghostly Undead carry it in the fantasy
  books. Two honest limits: a ranked regiment's tray slides as one block and plans no route, so the rule
  has no effect there yet, and your own hand-dragged moves are not gated on units in the way to begin
  with, so nothing changes on that side.
- **FEUERTAUFE — the foundation (work in progress).** A second, separate way into learning the game,
  next to the existing tutorial: a scenario loader that builds a lesson from a prepared table file, a
  chapter list, and a first-run hint that can be dismissed for good. Chapter 1 loads a placeholder
  table; every other chapter shows *"Szenario folgt"* and is disabled until its table exists, so the
  menu never promises a lesson it cannot deliver. Nothing about a lesson touches your autosave slots.
  **Both entries in the start menu now say what they are** — `TUTORIAL (KLASSISCH)` is the existing
  tool track and stays exactly as it was; `FEUERTAUFE (IN ARBEIT)` is the new one, and the label says
  plainly that it is unfinished. That naming is the fix for a real confusion: while testing, the two
  entries sat one under the other, both saying "TUTORIAL", and the tester clicked the old one while
  reporting on the new one. The battle log now also names, on the first line, which course was loaded,
  so the question "which tutorial did I just get?" can be answered from inside the game. The chapter
  list and the first-start hint had kept the internal working name a while longer, still announcing a
  "Game School"; they say FEUERTAUFE now too, so the course has exactly one name wherever you meet it.
- **Reinforcement (army-book).** A unit whose models all carry the rule may, while it is Shaken or once
  it is fully destroyed, be removed from the table as destroyed; a fresh copy — full starting size, its
  bought upgrades intact, wounds and Shaken reset — is placed at the start of the next round, right after
  the Ambush arrivals. The copy goes down fully within 12″ of any table edge, including the enemy's — the
  book names no minimum distance from enemies here, and neither do we. It cannot seize or contest
  objectives on the round it arrives, but it activates that round exactly like an Ambush arrival. An
  attached hero that does not itself carry the rule blocks it, and the battle log names the hero. The
  returning copy really loses the rule — it is gone from its unit card, not tracked as an invisible
  "already used" flag. When the edge strip is too crowded, as many models as legally fit are placed and
  the rest are forfeit, with their own log line. Every application and every refusal writes its own
  battle-log line. Under it sits the game's first **runtime unit factory**: until now a unit could only
  come into existence while an army was being imported, which is why the rules that create units were
  the last ones left unautomated. A unit born mid-game is now a full citizen — it gets its card in the
  dock, it survives a save with its models where you left them, and it takes its turn in the
  alternation like any other.
- **Extended Buff Range (army-book).** A unit standing within 24″ of a friendly unit that carries
  the same rule *and* holds a Hero can be picked by that Hero's within-12″ buff rules as if it were
  in range. The link is measured **base edge to base edge** like the ruler (at 24″ a centre reading
  is off by most of a vehicle oval), it is exactly **one hop** — never a daisy chain — and it does
  **not** extend spells, which keep their own printed range. One living carrier model is enough to
  relay, and the unit stops relaying when its last carrier dies. The skirmish books print "within 6″
  of a friendly Hero" instead of "has a Hero in it"; that is a data difference, not a second rule.
  Every reach, every refused reach (which clause failed) and the spell exclusion write their own
  battle-log line.
- **Coordinate (army-book).** At the end of its activation a carrier may hand the activation to an
  un-activated friendly unit within 12″, which then activates immediately. NACHTMAHR picks the most
  valuable friend in range using the same activation-payoff evaluation its activation-order
  lookahead uses (and records why); you get candidate rings and a target click, with ESC declining.
  A unit that was itself activated via Coordinate may not hand off again, a bearer that did not
  survive its own activation hands nothing off, and units still held in reserve are invisible to the
  hand-off. The pair still owes the opponent exactly **one** activation — the alternation never
  slips. Hand-off, declined hand-off, stopped chain, dead bearer and "nobody in range" each get
  their own log line.
- **Delayed Action — you can pass a turn now (army-book).** *"Once per round, if your opponent has
  more units left to activate than you, then this model's unit may pass its turn instead of
  activating (may still be activated later)."* With 73 occurrences across 21 books and all five
  game systems this was the largest rule the automation still left to you. A carrier's radial menu
  gains a **Pass** entry: the turn goes to your opponent and the unit stays available for later in
  the same round — nothing about it is marked spent. The entry is offered on every carrier and
  never hidden when the condition fails; an illegal pass is refused *with the counts it measured*
  ("your opponent has 2 units left to activate, you have 2 …"), because a rule that vanishes from
  the menu reads exactly like a missing rule. Units waiting in Ambush reserve are off the table and
  do not count as "left to activate", and the once-per-round limit binds the carrier, not the army,
  so a second carrier still has its own pass. NACHTMAHR plays the rule as well: it passes when its
  most valuable un-activated unit stands inside the reach of an enemy that has not committed yet,
  and the developer log carries the reason. Underneath it is a general **Pass Turn** step in the
  alternation — the optional *Combat Hesitation* module (the same mechanic behind a dice roll) now
  has a foundation to land on.
- **The three Ambush variants (army-book).** *Ambush Beacon*: a reserve that lands within 6″ of a
  friendly beacon model ignores **every** enemy distance restriction — the 9″ (3″ Infiltrate)
  arrival ring *and* an enemy's *Repel Ambushers* 12″. The AI actively hunts for those circles
  instead of merely being allowed to use them, and on your side the honour-system ">9″" warning
  gives way to the waiver line. *Rapid Ambush*: carriers may arrive at the start of round 1 — run
  as a round-start beat after deployment **and** the Scout phase, so it can never buy an extra slot
  in the deployment alternation, and still voluntary ("may"). *Ambush Re-Deployment*: a unit whose
  models all carry it may leave the table once per game at the end of its activation and comes back
  from Ambush at the start of the **next** round, exactly that one — you are asked, the AI decides
  by a documented heuristic (leave under pressure, never off a marker it holds). Every application
  *and* every non-application writes its own battle-log line, including a beacon that stood within
  12″ and did not apply.
- **Reanimation (army-book).** A unit whose models all carry the rule rolls one die per missing
  model/wound when it activates; every 5+ brings one wound back — the first wound of a casualty
  puts the model back on the table, further wounds heal it up. Returned models must be placed in
  coherency with a model that was *not* restored, otherwise the success expires (with its own log
  line). The rule reaches the table through the hero upgrade *Reanimation Aura*, and it ends when
  its carrier falls — the battle log says so. Shaken units stay idle and do not reanimate.
- **You allocate your own Reanimation successes by clicking.** The rule's restores used to be handed
  out for you — living wounded first, then the cheapest casualty. A fine default and a poor
  decision-maker: getting a Tough elite back on its feet instead of topping two wounds up is often
  the whole activation, and OPR gives that call to the owner. After the roll your side gets a click
  mode, the same principle the wound allocation follows: **left-click a wounded model** to heal one
  wound there, **left-click a fallen model's ring** to bring it back, **right-click** to hand the
  rest to the automatic allocation. A casualty has no model to click — a regiment one is hidden in
  its block, a loose one is parked on the army tray — so every casualty that *can* return wears a
  marker ring at its return spot, and that ring is the click target. A strip counts the successes
  down, every click writes its own log line, and a click that buys nothing (a model already at full
  health) says why instead of doing nothing. The prompt only appears where the choice can change
  something, and NACHTMAHR keeps allocating its own restores by its own plan.
- **The combat stage covers melee and spells.** The central card that already paced the shooting
  volleys now walks a charge — Charge, Counter, Impact, one card per strike wave, Melee result,
  Morale, Consolidation — and a cast: Cast, Cast roll, Effect (one Effect card per target). Both
  sides use it, and it stays solo-only, skippable by click and inert in batch sweeps.
- **The melee verdict says itself.** Who won a melee was decided silently: the tallies were
  compared, Fear(X) shifted them, and a unit tested morale with no line explaining why. The battle
  log now names both tallies (with the Fear-adjusted value where it differs) and who lost — and a
  charge you declare gets its own opening line, like the AI's always had.
- **A unit created mid-game rides the wire (multiplayer).** Until now the only way a unit reached
  the other side of the table was the whole-army batch at import time, so the rules that make a unit
  *during* a game — Reinforcement, Split, Spawn — had nowhere to send it. They now have their own
  one-shot message: the unit, its models and their positions arrive on every peer as the same unit,
  with the same identity, built through the same load path a save file uses. Delivering the same
  creation twice still yields one unit, a creation that lands in the middle of an army import queues
  behind it instead of tearing it up, and a player who rejoins gets the created unit with everything
  else. The network id stays inside the creating player's own numbering band, so a guest's Split
  resolves immediately instead of waiting on the host, and a peer that tries to create in someone
  else's band is refused and says so in the log.

### Fixed — multiplayer & rules state
- **Rule events reach the other player's battle log.** Only movement lines ever travelled between
  clients. Every other line the rules engine writes — a passed turn, a *Coordinate* hand-off, an
  Ambush arrival or withdrawal, an *Extended Buff Range* refusal — was written locally and stopped
  there, so on the opponent's screen a rule that had been applied perfectly correctly read exactly
  like a rule that was missing. The passed turn is the clearest case: it moves nothing and activates
  nothing, so the line *is* the whole event, and without it the opponent watched the AI answer a turn
  that never appeared in their record. Rule applications and rule refusals now travel; the lines that
  do **not** are the ones another channel already delivers (movement, activations, dice, casualties —
  routing those would print them twice), the AI's internal reasoning dumps, and prompts aimed at
  whoever is holding the mouse. Two of the newly travelling lines also work in a plain
  human-vs-human room: the reform honour-system notice, and the reason a unit just jumped back to
  where it started after an undo. A follow-up audit then read **every** battle-log line that was still
  written locally — all 228 of them — against that same yardstick and put the 67 it names on the wire:
  the whole Reinforcement story, growth markers ticking, blocked and capped, dice-less refusals such as
  an already-Shaken unit auto-failing its morale or a charge falling short, the place/spend/expire life
  of every marker and token, once-per-game spends, the deployment story end to end, and embark,
  disembark and unload. Each line that deliberately stays local carries a written reason, so the split
  is a decision on record instead of an oversight — and the rule notes the AI prints now carry their
  own routing decision from the moment they are written, because that one printing point mixes kinds
  that must travel with kinds that must not.
- **Loading a battle no longer hands back rules you already spent.** Five pieces of rule
  bookkeeping lived only in memory, so loading a save, rejoining a multiplayer room — or simply
  changing which slot NACHTMAHR plays — quietly reset them to their starting values. A **Limited**
  weapon is once per *game*, but a reloaded battle re-armed every one you had already fired. The
  **Second Wind** cap of one third of the carriers *per round* dropped back to zero, so a round
  could grant more second activations than it may. The rule that the side which took the last
  activation does **not** open the next round fell back to its default, letting a save taken just
  before a round ends decide the opener. The alternation debt — how many answers the AI still owes
  you — was zeroed, so you could finish the round unopposed. And the once-per-game *Re-Deployment*
  and round-one *Rapid Ambush* beats came back around. All five now travel with the battle: the
  per-unit ones ride with their unit, the match-level ones ride in the saved game state, and both
  reach a rejoining player over the same channel.
- **A spell token stops being immortal decoration after a load.** Spell tokens are drawn from the
  models they sit on, so they survived a save — but the bookkeeping that *removes* them did not.
  After loading, the round-end sweep woke up with nothing to do: the token stayed on the table for
  the rest of the game while its actual effect (the to-hit, defence, casting and morale modifiers)
  had already vanished without a word in the log. Worse, the load path used to scrub granted spell
  rules wholesale, which also deleted the effects the rules explicitly keep *until they apply*.
  The mechanical record now persists with the unit, so a round-duration buff ends exactly when the
  round ends and an apply-once buff waits, as written, until it fires. This holds for a buff that
  arrived from the other player too, not only for one cast on your own screen.
- **A unit that leaves the table leaves it on both screens.** *Ambush Re-Deployment* takes a unit off
  the table for a round, and that withdrawal never left the client that did the arithmetic — there is
  no visibility message for unit models at all. The opponent kept a unit standing that the acting
  side had already booked as gone: visible, measurable, shootable, chargeable, and counted by every
  scan that is supposed to skip reserves. The two halves of the game even contradicted each other,
  because model visibility *does* travel in the state sync — so the ghost vanished the moment that
  peer rejoined. The withdrawal, the AI's ambush arrival and your own placement from reserve now all
  ride the wire from the one place that flips a unit's presence, and the reserve flag travels with
  them: hiding the models alone still left the opponent's targeting offering a unit that is not
  there. This affects any networked room with a designated AI slot — for the AI's units and for
  yours.
- **A unit that was loaded back could be handed a model that had just been deleted.** Loading a save
  clears the table, but the old models only really die at the end of that frame — and the loader, which
  reuses an already-standing model when it recognises its id, kept recognising those. The restored unit
  then owned models that vanished a frame later. It now only reuses a model that is actually going to
  survive. Found by the new runtime-unit save/load test, and it applies to every save, not just to
  units that arrive mid-game.
- **A Mark cannot be put on a target you cannot see.** The "once per activation, before attacking,
  pick one enemy unit within 18″ **in line of sight**" Marks (*Unstoppable*, *Relentless*, *Rending*,
  *Furious*, *Unpredictable Fighter*) only ever measured the 18″ — so the mark landed on a unit
  standing behind a solid wall and the attack got the extra rule for free. Sight is now checked with
  the same test the shooting path uses, and a mark that finds nothing in sight says so in the log
  instead of quietly applying. *Fatigue Debuff* prints the same clause and already went through a
  resolver that checks sight; its data now says so too.
- **Speed Feat gives the +4″ it prints.** The rule reads "+2″ when using Advance actions and **+4″**
  when using Rush/Charge actions", but the mechanics data said +2″/+2″ — so NACHTMAHR threw away 2″
  every time it spent its once-per-game push, and the charge it had lined up came up short.
- **A Shaken caster-support unit really stops helping.** Both *Spell Accumulator* and *Spell Conduit*
  print "Friendly casters may only use this rule if this unit isn't Shaken". The accumulator's
  condition was in the data but read by nobody, so a Shaken token battery kept feeding everyone
  else's spells; the conduit's condition was hardcoded in one place and missing from the data
  entirely. Both now come from the rule itself, and a support unit that is sitting out because it is
  Shaken is named in the battle log instead of silently contributing nothing.
- **Five army-book rules now really play by their printed wording.** Five knobs of the rules data
  (*hits per wound*, *placement dice*, *arrival distance*, *army cap*, *Defense per two markers*)
  were read by no code at all, so whether the rules they describe played by the current books was
  an untested assumption. Two of them did not. A boosted blink/step upgrade (*Rapid Blink Boost*,
  *Wave-Step Boost*) placed its models within **D3″** instead of **2D3″**, and a unit that carried
  both the base rule and its upgrade could even use the weaker one. *Defensive Growth* granted **no
  Defense at all**: its markers were only counted in the older "+1 per marker" shape, while the
  current books grant "+1 per **two** markers". The same blind spot silently disabled *Piercing
  Frenzy* / *Precision Frenzy* (per marker) and *Fortified Growth*, whose "enemy AP −1 per two
  markers" now reaches the save roll and says so in the log — while a *Fortified Growth* carrier no
  longer also collects the plain *Fortified* reduction just because the name starts the same way.
  *Retaliate(X)* keeps its "X hits per wound taken" scale but counts the wounds **per unit of a
  joined chain**: a hero without the rule no longer feeds his squad's retaliation, and a hero who
  has it finally lashes back for his own wounds. *Infiltrate*'s "over 3″" arrival ring and the
  *Inquisitorial Agent* / *Martial Prowess* cap of one third of the carriers per round were already
  right and are now read from the data as well, so a book that changes them changes the game.
  Growth markers tick at the **start** of a round, cap at **4**, and a Shaken unit is **blocked**
  from gaining one instead of losing its whole pile — the blocked tick and the reached cap each get
  their own battle-log line.
- **Your buff-giver rules finally do something.** The whole "once per activation, before attacking"
  buff family (*Precision Shooter Buff*, *Furious Buff*, *Entrenched Buff*, *No Retreat Buff*, …)
  bailed out on anything that was not an AI unit, so a human player's buff was dead data — no token,
  no line, nothing. It now resolves on both sides, at the moment you declare an attack (or at the
  end of the activation for a unit that never attacks), exactly once per activation. Target picking
  is automatic for v1 and every application is named in the log; choosing the target by click is a
  follow-up. Skirmish books whose text says "pick up to **4** friendly units" now really pick up to
  four instead of one, and a rule that finds no legal target says so instead of failing silently. A
  buff printed for one half of the game also stops leaking into the other: the token it leaves on the
  unit records the scope its own rule prints, so a *Precision Shooter Buff*'s +1 no longer helps in
  melee as well.
- **…and they work in multiplayer too.** That wave shipped with one deliberate hole: in a live
  multiplayer game the buff family was switched off for human players, because the modifier it
  places did not travel. Half a modifier is worse than none — your dice would have read the buff
  and your opponent's, rolling into the same unit, would not. The modifiers now travel: when the
  buff is placed, when it is spent, and when it expires. The switch is gone, so a *Precision Shooter
  Buff* or an *Entrenched Buff* does the same thing against a human opponent as it does against
  NACHTMAHR. Spell tokens ride the same channel, so their modifiers stay in step as well.
- **Spotter marks and spell buffs count the same on both screens.** Three numbers the rules read
  lived only on the client that produced them. *Precision Spotter* marks: the peer got the
  "Spotted" token but never the **count**, so it could not tell one mark from three — and removing
  only *some* of them leaves that token on the table, which means the other player saw no change at
  all while your to-hit bonus had already been spent. The same for the movement and shooting-range
  deltas a speed or range spell stamps on a unit: your opponent kept measuring the unbuffed
  distance, drew the unbuffed range ring, and their client never learned the buff had expired. All
  three now travel as a small state delta over the existing sync channel, so both tables agree
  about a bonus that is still on the table. Older clients ignore the message instead of erroring.
- **Joining a game with loaded transports no longer loses the passengers.** Cargo is remembered in
  two halves: *which* unit sits in *which* transport, and the parked models on the tray. Loading a
  saved game rebuilt both; joining or rejoining a running multiplayer game rebuilt only the first.
  The joining player therefore got passengers the game no longer recognised as passengers —
  right-clicking one offered the ordinary move/wound/marker actions instead of the single legal
  action (disembark), and because their tray slots were never claimed the next casualty parked on
  top of them. The join now runs the same restore step the load path has always run.
- **A reanimated model stands in the same place on both screens.** The message that brings a model
  back carries wounds and alive/dead, but no position — so the other client rebuilt the spot itself
  and put the model back where it fell. That is not always where it now stands: when the fall point
  is blocked, the placer moves the model to a free ring position beside a survivor, and that choice
  never left the acting client. Host and guest then showed the same model in two places, with
  coherency, range and line of sight following the wrong one. The real position now follows the
  restore message over the ordinary move channel, the same correction a ghost-placed disembark
  already sends.
- **A reanimated regiment model comes back in its rank, not beside the block.** The restore placed
  every returning model itself — it looked for a free spot in coherency with a survivor and stood the
  model there. For a loose skirmish model that is right; a regiment model belongs to its movement
  tray, and the block had *already* closed its ranks around the returning model when the coherency
  spot was written on top of it. The rank model was then standing a good 2″ outside its own block.
  The other client never saw it: it re-ranks the block from the restore message, which is exactly
  what the rules say should happen — so the two screens disagreed. Regiment returners are now left to
  their block on both sides, and a returning rank model can no longer "find nowhere to stand": a
  block always has a rank for it, even when every spot around it is occupied.
- **Defense modifiers follow their own wording against spell damage.** A blessing that gives "+1 to
  defense rolls" did nothing the moment the wound came from a spell: the spell path saved at the bare
  Armor-adjusted Defense and silently dropped every active modifier. The block step of the core rules
  is source-neutral ("roll one die for every hit that the unit has taken"), and OPR names spells
  explicitly whenever a rule means them — so a modifier now applies to spell damage unless its own
  text limits it. Generic buffs count, hexes bite (a "-1 to defense rolls" worsens a spell save too)
  and marker bonuses carry over; Shielded ("hits that are not from spells"), Cover ("from shooting")
  and the Guarded/Versatile/Sturdy family ("shot or charged from over 9″") stay out. The battle log
  names both halves — what applied, and what did not apply and why.
- **The save log names the rule that actually gave the bonus.** Every attack — your volley, the AI's
  volley and the melee strike phase — announced its whole Defense bonus as one line, "*<unit>* is
  Shielded: +1 Defense". That was true while Shielded was the only thing that could raise the number;
  since defense modifiers became a shared seam a growth marker or a spell token raises the same
  number, and the line then credited a rule the unit does not even carry. Each contribution now
  writes its own line under its own name, at the Defense the dice really roll — and a hex that
  cancels a bonus no longer erases both from the log: the buff and the hex are named separately, so
  a rule can neither claim what it did not do nor fall silent.
- **Aircraft -12″ now bites on YOUR volley too (#231).** Picking the target already measured the
  shrunk reach, but once the shot was declared each weapon was gated at its printed range — so a
  24″ gun still rolled dice at an aircraft 20″ away whenever a longer weapon in the same unit kept
  the target legal, and rear models counted as "in range" that were not. Both now measure the
  effective reach, exactly like the AI's volley always did. The battle log names the weapons the
  penalty locks out instead of letting them vanish from the dice.

The community-feedback wave: rules the book always had, and a table that finally SHOWS its work.

### Added — the table explains itself
- **Rules announce at the table.** Every applied rule rises as a small text from the affected
  unit — "Blast ×3 → 6", "Artillery +1", "Surge +1", "Guardian AP(0)" — stagger-cascaded so
  full volleys stay readable, colored by kind, toggleable in Settings. The battle log stays
  the archive; the moment lives on the table.
- **Rules also say when they DON'T apply.** "Artillery: no +1 (target within 9″)", "Stealth:
  no -1 (within 9″)" — two testers independently reported correctly-silent rules as bugs;
  now the non-application is named too.
- **NACHTMAHR explains itself.** While the AI acts, the banner narrates each decision in one
  plain sentence ("rushes toward the objective (17″ away)"); afterwards every AI line in the
  battle log expands on click (▸) and shows its reasoning as a tooltip.
- **The targeting hover names reach penalties** ("· reach 12″ (Aircraft -12″)").
- **Split fire declares before it rolls.** Each declared target wears a ring plus a
  firing-vector line naming the weapons staying on it; only the explicit "Fire!" button
  commits the dice, and Cancel (right-click/ESC) frees the unit — nothing was spent.
- **Combat holds on a stage card.** Declaration, per-weapon rolls, Result and Morale each
  get a central card with every rule line — auto-advancing on a beat (adjustable in
  Settings), click the card to skip ahead, Space pauses to read, ◂/▸ browse back through
  the running activation.

### Added — combat & rules
- **Split fire (GF p.8).** Multi-weapon units may fire at up to two targets: checkbox per
  weapon after the first pick, both targets declared before any dice.
- **Unstoppable completed.** A core-rules audit (all 33 GF v3.5.1 core rules) found exactly
  one missing half: Unstoppable now also ignores all negative to-hit modifiers (the
  ignores-Regeneration half was long in).
- **Identical weapons merge.** Nine "1× Suit-Plasma" export lines become one "9×" group with
  one roll — no more phantom "multiplied weapons" or triple melee volleys.
- **New army-book rules:** Caster Group (the unit casts with X = alive bearers), Spell
  Accumulator (a token battery casters within 12″ may drain), Spell Conduit (cast as if
  standing at the conduit), Precision Spotter (mark on 4+, attackers spend markers for +X).
- **Precision Spotter is a radial action.** Spot picks one enemy within 36″ line of sight
  yourself and rolls to mark it (4+, a visible token); before your to-hit roll, a dialog
  lets you spend 0..N markers at +1 each, and partial removal leaves the rest lying on
  the target.

### Added — transports
- **The AI uses transports** (official solo rules): it fills them at deployment, and cargo
  disembarks toward the enemy on its first activation.
- **Cursor placement on unload:** the formation hangs as a ghost at your mouse (R rotates,
  6″ ring shows legality), click places, ESC keeps the unit inside.
- **Embark/disembark follow the book:** embarking consumes the unit's activation (the label
  says so), unloading is an Advance exit with the shot window open, no in-and-out in one
  round, and you pick WHICH transport when several are in reach.

### Added — spells
- **Multi-target spells collect YOUR clicks** ("1 of up to 2 picked — click more or
  right-click to cast") — the engine never chooses a target for you.
- **Cast picks are visible and reversible.** Every picked target wears a solid ring,
  distinct from the pulsing candidate markers, and clicking a picked unit again takes
  the pick back instead of refusing it.

### Fixed
- A reform is movement: arranging models in a running solo game can no longer gain free
  inches toward the enemy (offenders clamp at their old distance, logged).
- Ambush arrivals count the WHOLE unit (a placed jetpack leader with the squad still on the
  tray no longer vanishes into silence) and name what is missing; >9″ violations are logged.
- A refused shot names WHO blocks the lane — including your own units (only the shooter's
  own unit is see-through, GF p.5).
- Reserve drags from the tray no longer log phantom marches ("moves 155″").
- The Map Tool's load dialog is a real Open dialog (no more "Save" wording + overwrite ask).
- MP: activation lines name the player; "Start Deployment" is hidden in multiplayer rooms
  (and no longer crashes); a solo controller surviving into hosting can never drive a
  human's slot.
- Spell markers no longer expire by a blanket round-end rule — the spell's own wording
  decides: "next time …" persists until it applies, "until the end of …" and unrecognized
  wording still expire with the round (GF v3.5.1 has no blanket duration rule).
- The AI's cargo waits for its transport before disembarking: riding inside a transport
  that hasn't acted yet no longer burns the mandatory first-activation exit at the
  deployment spot, and cargo inside a reserve transport stays off the table with it.

## [0.3.10.1-alpha] — 2026-07-29

Hotfix wave from the first days of community play — thank you for the reports and the logs!

### Fixed — multiplayer
- **A human's slot is never NACHTMAHR's.** In a human-vs-human room the solo automation could
  hijack the second player's army ("activated (AI)", auto-rolled defenses, whole AI turns).
  Hard guard at the core: a slot a connected human occupies is never automation-driven, the
  implicit "P2 is the AI" solo default no longer applies in multiplayer, joining strips a stale
  AI designation (logged), and the Solo panel / AI-Opponent dialog refuse occupied slots. The
  player roster now shows "P2: NACHTMAHR" rows, so who-is-what is readable at a glance. (#196)
- **Deployment zones work for guests and stop flashing.** Zone geometry is host-authoritative
  and synced on join; "Show Deployment Zones" and "Flip Zone Colours" are per-player view
  preferences now (strictly local) — the broadcast ping-pong that made both peers' zones flash
  permanently is gone, and a guest's Map Tool can no longer wipe the host's zones. (#194, #195)
- "Room code copied" is a toast now, not a battle-log entry per click.

### Fixed — measuring & movement
- **Mid-drag corrections refund.** Walking a model back along its painted path erases and
  refunds anywhere inside the chalk ribbon — "out 4″, back, out 4″ again" measures ~4″ now,
  not 12″. The taut-path principle is untouched: a genuine detour still counts in full. (#191)
- **Sub-inch AI moves snap into place** instead of gliding almost invisibly. (NML-224)
- **Readable chalk inch stamps**: fixed reference size, black outline, and they linger a beat
  after the trail fades. (NML-234)

### Added
- **Movement take-back (Ctrl+Z).** Undo a finished move — position, facing, chalk trail and
  the inch proof all revert, synced in multiplayer. The window closes when dice hit the tray
  or the next activation begins. (#162)
- **You allocate wounds by clicking.** When your unit takes wounds and the choice matters,
  pick the models yourself — full OPR freedom, including Tough stacking. (#172)
- **Ambush transports can load during deployment** — reserve the transport, put cargo inside,
  the whole package arrives together from round 2. (#160)
- **The dice tray names what a roll is about** ("to hit", "morale", …). (#170)
- **The deployment control box is draggable**, and its default spot auto-avoids the unit dock
  so it never hides your cards. (#159)
- **Round-advance texts name the round they move onto.** (#161)

### Fixed — rules & solo
- **Indirect fire without line of sight works for human players too** — the targeting path
  completes the rule and logs it. (#182)
- **Surge announces its on-6 bonus hits** — a "2 hits" tray resolving as 3 wounds now says
  why. The last silent on-6 branch. (#193)
- **Blast always writes its multiplier line** (with the model cap noted), and 7+ defense
  saves say "only a natural 6 saves". (#169, #173)
- **Deploying an Ambush-capable unit directly counts as choosing not to ambush** — no stuck
  reserve prompt. (#187)
- **A model on a container sees over its own edge — and can be seen.** (#171)
- **The AI explains when it passes a nearer enemy that already acted**, and its denial trips
  say DENY in the plan line. (#164)
- **The AI turn keeps the frame loop alive** — no more OS "not responding" while NACHTMAHR
  thinks. (#163)

## [0.3.10.0-alpha] — 2026-07-27

### Added — Solo mode
- **Play full games against NACHTMAHR, the built-in opponent (alpha).** Mark any imported army as
  AI-controlled or use the **AI Opponent** button: NACHTMAHR brings one of its own pre-built lists
  (every faction, 1000–3000 pts, delivered via CDN at runtime with an offline cache) — or hand it
  any list. A game AI in the classic video-game sense: rules-based, deterministic, fully offline.
  One difficulty: full strength. Alternating activations, objective markers with round scoring,
  and a victory dialog after the final round.
- **NACHTMAHR plans, and shows its work.** Round plans with one task per unit, look-ahead
  activation ordering, coordinated melee assaults, endgame convergence — it contests your held
  markers in the final rounds. Every decision is explained in the battle log ("no shot" lines
  name their reason, the round plan is logged with unit names); a "NACHTMAHR dreams…" overlay
  shows while it thinks.
- **Deployment as a click-guided rulebook flow.** Roll-off → winner picks a table edge and
  deploys first → sides alternate unit by unit with explicit hand-over clicks → scout phase in
  the 12″ band → the roll-off winner opens round 1. Full Ambush/reserve handling from round 2
  (alternating placement, per-model >9″ edge-to-edge gate, terrain-legal arrivals), Infiltrate,
  Vanguard, Re-Deployment.
- **You fight through the radial menu.** Shoot/Fight with target mode, range ring and a live
  line-of-sight ray; real dice in the tray for both sides. Full melee sequence: charge snap to
  base contact, pile-in for both sides, Counter first, Impact, strike-back choice, Fear-adjusted
  morale, consolidation moves that wait for you.
- **Casting is fully playable for both sides.** "Cast" in the radial menu with token costs,
  legal-target rings and a boost tableau with live success odds; the AI casts by its own
  procedure and asks you to interfere via a single tableau. Spell tokens are mechanical:
  buffs/debuffs act on the real dice, granted rules and movement/range modifiers apply, tokens
  are consumed after exactly one exchange — every application logged. A pre-attack prompt
  protects your cast window.
- **Transports (stage 1).** Embark/unload via radial intents (book-exact capacity), automatic 6″
  formation on disembark, rule-exact cargo spill with Shaken when the transport dies — synced in
  multiplayer and persisted in saves (save format v1.7 with migration).

### Added — rules automation
- **Hundreds of special rules resolve automatically across all five systems** (GF/GFF/AoF/AoFS/
  AoFR), driven by a per-system rules registry: the core combat set (Deadly, Blast, Takedown
  model-pick, Counter, Impact, Fear …), wave after wave of book rules (Stealth/Evasive/Shielded,
  Aircraft, Lacerate, Resistance, conditional-AP families, auras, Retaliate, Strafing,
  Hit & Run …) up to 17 new combat mechanics (Takedown Shot/Strike, the Marks family, Vengeance,
  Hazardous, Unwieldy, Deathstrike, Self-Destruct, Instinctive, Reckless Piercing, Bloodthirsty
  Fighter, Retreating Strike, Fatigue Debuff). Battle-tested most thoroughly in Grimdark Future
  so far — the other systems share the same automation but have seen far less table time.
- **Every applied rule writes its own battle-log line** — nothing resolves silently; rules the
  automation does not yet cover are honestly listed per unit.
- **One measuring truth.** Shooting gates, charge reach, spell range and marker control measure
  base-edge to base-edge like the ruler; range penalties are named. Line of sight is computed
  per model from the base edge — walls and intervening units block, woods/ruins are area terrain
  (see in and out, never through) — and the ruler shows exactly what the engine sees.
- **Rulebook conformance pass** from four live test games: exploits closed (no double-shoot via
  joined heroes, dead bearers' weapons stay dead, no phantom boost tokens), per-model casualty
  removal, Deadly per model, mandatory regroup, morale corrections, fatigue reset each round,
  activation order exactly by the book.

### Added — learning & comfort
- **Tutorial course grown to 64 steps in 11 chapters** — from selecting models to the map editor.
- **Sight & range fan (F)**: see exactly what a unit can see and shoot; appears automatically on
  AI volleys.
- **Autosave**: every 5 minutes and at round changes, three rotating slots in CONTINUE. (#139)
- **Battle-log export & copy** (F8/buttons) — ideal for bug reports.
- Measure-on-pickup origin ghost + hover hotkey hints (#140) · Ctrl+R 90° snap on every
  selectable (#148) · unit-card strip repaired in a four-part fix wave (#144–#147).

### Changed
- All new panels and dialogs are English-only (the game has no i18n yet).
- Repository docs brought to release truth in a dedicated pass (supersedes #125).

### Fixed — release-hardening day (2026-07-27)
- **Deployment can no longer be bypassed.** All four ways into play (Start button, first
  activation, deployment hand-over, F11) refuse while units that belong on the table are still on
  their tray — naming them — so the AI can never again target an undeployed army at its tray
  coordinates. Ambush/Infiltrate reserves, attached heroes and embarked units are exempt; off-table
  Ambush units are formally set aside on the way through. Guarded by an end-to-end suite that
  drives the real scene.
- **Clicks on menus stop falling through to the battlefield.** World picking moved behind the UI
  (`_unhandled_input`), replacing a hand-rolled hover guard that leaked every button seam, label
  band and panel margin to the 3D table; mouse gestures started on the table keep tracking across
  HUD panels. A scene-tree click-ownership invariant is now CI-tested.
- **The battle-log export carries the whole game.** The on-screen panel keeps its capped ring; the
  export reads an uncapped archive, so field-test logs no longer start mid-game.
- **NACHTMAHR's moves leave the same chalk as yours.** Ribbon plus inch stamp per model through the
  shared trail system (an earlier per-model label wall is gone); the transient walked/allowed pace
  label stays.
- **Takedown resolves as a true unit of [1].** The target model is picked BEFORE the roll and
  brings its own to-hit modifiers, its own cover and — for attached heroes — its own Defense;
  Fortified/Regeneration and Vengeance/Blast quantify over the picked model only. An always-snipe-
  the-hero AI preference was measured in self-play and rejected — the AI keeps its value ranking.
- **Pick-one movement bonuses no longer bake into the bands.** "Either +4\" range … or +2\" when
  charging" (Versatile Reach) had granted a permanent 14″ rush to every Founder's-Banner unit,
  even in range mode.
- **No model path may exceed its band or the 6″ difficult-terrain cap.** The de-overlap nudge is
  clamped to per-model band slack, and every planned polyline through difficult ground is trimmed
  to the cap — verified in self-play (measured overruns of up to +8″ through woods are gone).
- **HUD corner cleaned up.** The confirm check mark renders (the embedded font carries ✓, not ✔),
  status toasts no longer print onto the FPS row, the deployment strip clears the Units tab, and
  weapon names from Army Forge lose their stray leading spaces ("fires  Heavy Sniper Rifle").
- **Un-toggling an activation frees the attached hero too** — a refused or reverted activation no
  longer leaves a joined hero spent for the round.

### Fixed
- Solo single-player: player-2 units no longer count as "foreign" without a real MP connection.
- Dozens of solo-flow fixes from four live-test waves — melee strike-back dialog race,
  consolidation waits, coherence/wall-overlap guarantees after every AI move, AI turn time on
  2000-pt boards (minutes → seconds), and more.

### Known issues (alpha)
- Solo AI: spell accumulators/caster groups, unit spawning (Spawn/Split/Reinforcement) and a few
  movement rules (Coordinate, Delayed Action, Traversal, Ambush Beacon …) are not yet automated —
  the per-unit notice names them.
- One difficulty grade (full strength); selectable grades return in a later release.
- English-only UI; solo is single-player (co-op vs AI is on the roadmap).


## [0.3.9.1-alpha] — 2026-07-15

### Fixed
- **Game no longer freezes when importing a large army.** A heavy Army Forge import could stall the main
  loop for several seconds; the dock unit-cards' spring animation then got one huge time-step and its
  explicit-Euler integrator diverged to NaN, which flooded the UI layout (`set_size`) every frame and froze
  the game. The integration step is now capped, so a card just catches up smoothly after a hitch instead of
  blowing up. (reported by gmsshadow, #126)

## [0.3.9.0-alpha] — 2026-07-15

### Added
- **Path Painting — measured, provable movement.** Dragging a model paints a base-width "chalk" trail
  behind it; a live counter shows the inches consumed (the actual traveled path, not straight-line),
  and clicking a committed trail reports how far that model moved. Every executed move is recorded to a
  move ledger and synced in multiplayer, so an opponent can verify a move was legal. Trails persist until
  the unit's activation ends and auto-suppress during deployment; a **Show Move Trails** toggle
  (Settings › Display, persisted) plus `T` / `Shift+T` hide or clear them. Dragging back down a path
  refunds the budget (no wiggle inflation). (#131)
- **1″ spacing protection.** Flat 1″ proximity walls light up as a model nears another (red enemy /
  orange friendly), models snap to base contact, and no model may be dropped overlapping another —
  enemy **or** own. (#131)
- **Game-phase gate.** An explicit **Deployment → Start Game → Playing** flow: place your army, then
  start play (round 1 begins). In multiplayer both players signal ready and the host starts once both
  are — a host-authoritative ready-sync over the relay. The phase is saved and restored with the game.
  (#131)
- **"Dry brush" movement-budget cap (opt-in default-on).** With the *Enforce Movement Limit* toggle a
  movement drag hard-stops at the model's selected action band — Advance (~6″) or Rush/Charge (~12″),
  Fast/aura-aware — measured along the actual path; the counter turns red when the brush runs dry.
  Switching the Advance / Rush-Charge selector above the dice re-caps live. (#131)
- **Guided tutorial (foundation).** A T0 walking skeleton plus a T1 tool track (W1–W7) that teaches on
  the real table, event-gated (a lesson advances only when you actually do the action): camera & table,
  army import, select / move / rotate / undo, dice & measuring, unit cards & activation, wounds &
  casualties, and movement & trails (path painting, the dry-brush cap, 1″ spacing, and the Start-Game
  phase gate). Ships with a bundled board (official lists, real minis, auto-generated terrain), progress
  persistence and an end assessment. (#121)
- **Mummified Undead — live.** The AoF Mummified Undead book is now delivered from Cloudflare R2, with
  game-side slug-map + mount-keyword integration so every weapon / command / mount option resolves to the
  right model. (#117)
- **"Perfectly based" miniature bases.** The flat player-colour disc is replaced by a live window onto the
  battlefield ground under the model (a shared shader mirrors the table's biome, so the base reads as a
  seamless cut-out), plus a black beveled rim and an affiliation ring on solo models. (#123)
- **Versioned `.nml` save migration.** Older saves are lifted step-by-step up an explicit chain; pre-alpha
  formats and saves from newer builds now fail with a clear message instead of "warn and load anyway".
  (#119)
- **Relay usage stats (privacy-preserving).** Aggregate-only counters from the relay's own room metadata —
  games played, join failures by reason, and a room-lifetime histogram — never IPs, room codes or player
  identities. (#115)

### Changed
- **Movement distance reports the traveled arc.** The battle log and the in-move ruler now show the
  actual path length a model covered, not the straight-line from→to distance. Weapon/charge RANGE
  measurement stays straight-line (rules-correct). (#131)
- **Model rotation aims at the cursor.** Holding R now turns every selected loose model in place to
  FACE the mouse cursor (the degrees from its start facing shown next to it, release to commit),
  replacing the old hold-and-spin-until-you-release gesture — each model in a multi-selection faces the
  cursor independently, matching how regiment movement-trays already rotate. (community feedback, #114)

### Fixed
- **Guest army import no longer hangs.** An inactivity timeout with liveness generations aborts a
  genuinely stalled import stream and recovers, without ever falsely aborting a healthy one — completing
  the multiplayer 3+ hardening. (#120)
- **Relay records room stats at shutdown.** The room-lifetime / peers-per-room histograms are now written
  on server shutdown too (the dominant path under Fly's scale-to-zero), not only on normal room teardown.
  (#124)
- **QA render tools derive their output dir from `$HOME`** instead of a hardcoded user path. (#127)
- **UI is English-only.** The multiplayer phase-gate button (previously "Fertig aufgestellt") and the
  *Enforce Movement Limit* toggle no longer switch to German on a `de*` OS locale — the game has no full
  localization, so these read English like the rest of the UI. (#134)

### Internal
- Repo-hygiene hardening: a CI guard blocks internal working docs, hardcoded home paths and
  secret-provided private patterns, and the internal working docs were removed from the public repo.
  (#128, #129, #130)
- Docs: a post-0.3.8 status/roadmap truth pass, dev-workflow gotchas, and the movement-bundle doc sweep.
  (#116, #118, #132)

## [0.3.8.0-alpha] — 2026-07-08

### Added
- **Bottom army unit-card dock.** A bottom "Units" tab slides up a fan of FULL unit cards for the whole
  army — the strip and the focus card share one design. Selecting a unit (or clicking its strip card)
  presents a focus card: Q/D die-chips, alive counter, per-weapon block (range/attacks/AP inline), and a
  hoverable rules + spells list with wrapping tooltips including rule cascades (an item names what it
  grants, a spell reveals the rules it references, AP is hoverable too) and the spell-range ring on
  hover. The status chips ARE the controls (activate / fatigue / shaken / casts / wounds / revive) — no
  separate action bar and no Info button; the old detail card is retired. Cards are rigid (the deal-in
  animation is the only motion), a double-click solidly selects and focuses the camera, and the strip
  background hugs the cards. (#84, #94, #95, #97, #100, #102, #103)
- **Battle Log.** A collapsible top-centre event log that narrates the game: unit moves (per unit, with
  "2 of 10 models" partial moves), dice rolls with WHO rolled and the face results, regiment wounds,
  model kills / revives / unit destruction, and round changes — with All/Combat/Movement/AI filters.
  Movement events carry exact from→to coordinates at the seam: groundwork for a future replay. (#99,
  #101, #106)
- **ctex runtime asset integration.** On-demand minis load decimated meshes + BC7 (`.ctex`) textures,
  with multi-material support and loadout→variant model resolution; an unusable ctex block degrades to
  the legacy mesh, never to "no model". (#85, #86, #88, #92, #93)
- **Dead-model parking rework.** Casualties park on the army tray as per-unit blocks with grey
  parked-boundary tokens; multi-model revive, a "return a fully destroyed unit" tray action, and MP
  kill/revive collision sync. (#87, #89, #90, #91)
- **Multiplayer: 3+-player reconnect hardening.** The host mirrors its peer→slot table to every guest
  (avatar/cursor colours survive reconnects in 3+-player games), presence and army bases share ONE
  wrapping player palette (armies no longer turned grey at slot ≥ 5), and regiment trays keep their
  network identity across save/load. (#105)
- **Free-move toggle (session-wide).** "Host tools → Move all models" lifts the ownership lock for
  EVERYONE at the table — guests may then move the host's army too (fully solo or refereed games).
  Only the host can operate the switch; the state syncs to every peer (late joiners included) and is
  announced in the battle log. (#107)
- **Permanent room-code readout.** The session's room code sits at the top of the left bar for the
  WHOLE session — host and guest alike (the join path never stored it before) — click to copy, plus a
  battle-log line on host/join, so rejoining after a drop no longer depends on remembering the code.
  (#110)
- **Windowed launch flag.** `-- --windowed` (or `NML_WINDOWED=1`) starts the game windowed without
  touching the persisted fullscreen preference — for side-by-side instances and capture setups. (#111)

### Fixed
- **Faction models failing to load for some players.** Every CDN asset request now sends an honest
  product User-Agent — Cloudflare's bot scoring challenged the engine's default empty UA on
  low-reputation connections (reported by an Australian tester: meeples loaded, zero models). (#104)
- **Singleplayer counted as an active multiplayer session.** The engine's default offline peer reports
  CONNECTED, so a second locally imported army could not be moved (ownership lock) and a phantom host
  slot was granted. (#108)
- **Synced and loaded armies no longer degrade to placeholder meeples.** The restore path (MP army
  sync AND save/load) resolved base unit names only, which fails on variant-reworked factions whose
  manifest carries per-loadout variant keys; models now stamp their RESOLVED key, save/sync carry it,
  and restored models come back as the exact variant — via the ctex delivery, like a fresh import.
  (#111)
- **The battle log records the OTHER side's movements too.** The position stream peers receive is
  deliberately unreliable (drag), so a finished move was never logged remotely; the dropping client
  now ships its per-unit summary reliably and every peer writes identical movement lines. (#112)
- **Dock clicks no longer deselect the unit.** A click over the dock UI fell through to the 3D
  selection pipeline; interactive HUD widgets are now occluded from the world-selection path, including
  while the strip is closing (double-clicks never leak to the table). (#97, #103)
- **Model fit measures the `body` node.** Composed minis (banner pole, crest, downward-held weapon) no
  longer shrink or float — height + grounding measure the named `body` node's AABB; the combined AABB
  still drives the horizontal footprint. Legacy single-mesh models unchanged. (#96)


## [0.3.7.2-alpha] — 2026-07-01

### Added
- **Regiments: frontage cycle, axis-locked drag, pivot snap.** Three Age of Fantasy: Regiments
  handling aids for the movement-tray block (v3.5.1, p.6 "Unit Formations" + p.8 "Pivoting"):
  - **Shift+F** cycles the selected regiment's frontage (models per rank) through the common
    widths (5 → 4 → 3 → 2 → 1 → 5, skipping widths wider than the live model count). Re-ranks
    the block in place, undoes as one action, and syncs to multiplayer peers.
  - **Shift+drag** locks a regiment's movement to its facing axis (forward/backward only, no
    sideways drift) — the natural input for Rush/Charge (forward-only) and a quick Advance.
  - **Ctrl+R** snaps the selected regiment tray(s) to the nearest 90° cardinal facing, for fast
    alignment. The player decides whether the snap is a legal pivot (Hold ≤ 180°, Move ≤ 90°).
- **Regiments: pooled-wound counter, radial menu, arc quadrants, rotation readout.** Four more
  AoF:R handling aids:
  - **Pooled-wound counter (Tough(1) units).** A Tough(1) regiment is treated as a single
    Tough(pool) entity for the wound counter (a 10-model Tough(1) unit = Tough(10)). A red
    **WoundMarker token** (the same disc + "WOUNDS" arc + number used for per-model wounds)
    appears on the **unit boundary** (alongside Fatigued/Shaken/Activated) and counts the
    casualties **UP** from 0. Right-click a regiment model → radial menu offers a **W n/n**
    item that opens the **standard WoundsDialog** (the same as for a single Tough(X) model)
    with +/- / Heal Full / Kill — each click adjusts the pool, removing/reviving models from
    the back rank (AoF:R v3.5.1 p.9). Undoable, MP-synced, persisted in `.nml`. Individual
    model wounding/deletion is disabled for Tough(1) regiments. **Tough(X>1) regiments keep
    the classic per-model wound tracking** (each model absorbs its Tough value before dying;
    the standard wounds dialog applies per model).
  - **Regiment radial menu.** Right-clicking a Tough(1) regiment model opens a regiment-specific
    menu (wound counter, frontage, activate, status tokens, delete unit) instead of the per-model
    menu. Tough(X>1) regiments keep the classic model/unit menu.
  - **45° arc quadrants (selected unit only).** The facing display (F key) now shows the four arcs
    — front, left flank, rear, right flank — each a 90° quadrant (±45°), per AoF:R v3.5.1 p.5
    "Unit Facing" (was a single 180° front half-plane). Arcs render only on the SELECTED regiment
    (not all), with a 3× larger radius (18″) and smaller labels (20% font). The measure-tool
    label reads Front / Left Flank / Rear / Right Flank.
  - **Mouse-driven rotation + readout.** Regiment trays rotate by MOUSE control (the tray turns to
    face the cursor while R is held) instead of a continuous spin — the natural input for aligning
    a ranked block. A floating label shows the angle between the current cursor direction and the
    gesture's start facing (not a running sum), anchored above the pivot (20% font).
- **Dice results grouped by colour.** When a roll mixes per-die colour tags, the result readouts
  split into one swatch-headed group per colour, side by side (untagged/free first, then red, blue,
  …), each with its own per-face counts and success total — in both the current-roll column and the
  dice log. Single-colour or all-untagged rolls keep the compact single-column layout. The dice icons
  themselves are tinted in their tag colour, and the log stacks the per-colour groups as horizontal
  strips. (#77)
- **Movement special rules reflected in the Shift+M reach bands.** The Advance/Rush reach indicator
  now parses each unit's imported OPR rule descriptions, so any movement rule — **Swift** and beyond
  — adjusts the bands automatically, not just the hard-coded Fast/Slow (which keep a constant
  fallback when no description text is present). Rating parentheticals are stripped, so "Swift(2)"
  matches its "Swift" description. Rules granted **indirectly** (an ability that grants Swift) are
  picked up too, a rule that **cancels Slow** restores normal movement, and **unit-wide auras**
  (e.g. a Swift Aura) extend every model's bands. (#79)
- **Auto-deploy terrain count scales with table size.** The auto-deploy piece count (and its success
  threshold + the stats/recommendation readouts) now scales by table area relative to the 6×4 ft
  reference, clamped to [0.45, 2.0] — a 4×4 table drops from a fixed ~15-20 pieces to ~10-13, so
  small tables are no longer cluttered. DANGEROUS keeps its floor of 2 pieces. (#83)
- **Type-aware base sizing for vehicles, walkers and artillery.** When Army Forge provides no base,
  a bracketless big single model is classified by name keywords + Tough into walker / vehicle /
  artillery / monster and given an OPR-standard base — round for walkers/monsters/infantry, oval for
  vehicles and artillery — instead of keying the footprint off durability (which gave a Tough(6)
  vehicle a tiny base and a Tough(12) walker a huge one). Tough now only sizes within a type, and an
  existing base is never shrunk.
- **Biome-aware dangerous terrain + ruin polish.** Dangerous terrain now sits on the same oval ground
  pad as forests, biome-cropped (incl. grassland), with the real mine asset (was a procedural disc)
  and, where one exists, the biome's own hazard prop (volcanic lava crater, jungle/alien carnivore
  plant). Ruins gained closed window reveals (jamb/sill/lintel), wall-foot rubble, coarser masonry,
  and fixes for the L-corner / platform z-fighting and per-column triplanar striping.
- **Return destroyed units + revive models.** The army-tray menu can **return a fully destroyed unit**
  to the table, and a unit's **destroyed models can be revived** (rebuilt from the back rank, MP
  kill/revive collision state synced) — groundwork for the OPR special rules that bring units/models
  back.
- **Movement cap (opt-in).** A selected model/unit can be limited to its Advance or Rush/Charge
  allowance, so a drag stops at the legal distance — reuses the Shift+M reach math. Off by default.
- **Avatar + cursor labels smaller; avatars fade on zoom.** The remote-cursor ring text and avatar
  name labels are much smaller and tidier, and a player's avatar fades for everyone else as its owner
  zooms in, so it stops hiding the detail they're inspecting.
- **Deployment-zone colour flip.** A player who takes the *other* table edge can swap the two zone
  colours so their colour matches their side.

### Fixed
- **Self-updater (Linux) swaps the running binary correctly.** The in-place apply copied the new files
  over the still-running executable, which Linux refuses (`ETXTBSY`) — so the one-click update failed
  with a misleading "permissions" message and fell back to the browser download. It now **unlinks each
  existing target before copying** (the running process keeps its open inode), matching the macOS path.
  Takes effect for updates starting *from* the release that carries this fix.
- **Regiments keep their facing after a drag.** Auto-face-on-drop was rotating the movement-tray block
  to the drag direction, silently overriding the player's set facing (front/flank/rear arcs and the
  facing arrow drifted out of sync, and the wrong rotation was broadcast to multiplayer peers). A
  regiment's facing now only changes via an explicit pivot — **Age of Fantasy: Regiments v3.5.1, p.8
  "Pivoting"** — while loose models still auto-face their movement direction as before.
- **macOS build is no longer reported as "damaged".** The macOS app is now **ad-hoc signed** in CI
  (via `rcodesign` on the Linux build runner — no Apple account, certificate or notarization), so it
  launches on Apple Silicon and Gatekeeper shows the milder "unidentified developer" prompt
  (right-click → Open) instead of *"Niemandsland is damaged and can't be opened"*. The app is still
  unnotarized; the README documents the one-time `xattr -dr com.apple.quarantine` fallback. Takes
  effect for the next release.
- **Ambush / Scout deployment field shows on every tray.** The staging band was only built by the
  importer, so every tray-reconstruction path (live MP army-header receive, late-joiner state-sync,
  `.nml` load) rebuilt a bandless tray and the opponent saw empty zones. The band is now intrinsic to
  every tray and survives all rebuild paths. (#76)
- **Blood/oil stains no longer cover measure lines + UI.** Table-UI overlays (measure line, drag
  line, range rings, pinned ruler + their labels/LOS markers) now draw above the ground stains
  instead of being painted over — the selected unit's **boundary outline** draws above the stains
  too. (#82)
- **Selecting a dice count no longer looks like a roll.** Resting dice show a floating "?" until they
  are actually rolled, instead of showing random faces. (#80)
- **Status tokens clear when a unit is wiped.** Activated/Fatigued/Shaken tokens are dropped once a
  unit has 0 alive models (delete, last casualty, delete-models) and re-created on undo/revive. (#78)
- **Double-click selects the whole unit — including attached heroes.** Double-clicking a unit model now
  selects the entire unit (a regiment → its movement tray), and a hero attached to that unit is
  selected along with it, skipping the box-drag / radial "select all". (#81)
- **A dead model's base no longer blocks measuring or selection.** A removed/killed model's hidden base
  kept its collision, so it still intercepted measure/LOS rays and clicks. Its collision is now cleared
  when it dies, so measuring and picking pass through the empty space.
- **Dice log scrolls to the newest roll.** The dice log now reliably pins to the latest entry (the
  scroll is recomputed after the entry's final layout) instead of sometimes leaving it just off-screen.

### Changed
- **Terrain locking is manual + per-piece.** Selecting Terrain Mode no longer auto-locks pieces; lock
  a piece explicitly with **L** (select + L), so a freshly placed piece is immediately draggable.

## [0.3.7.1-alpha] — 2026-06-25

A playtest-feedback patch on top of 0.3.7 (mostly from a 2-player playtest game), plus dice
colours, an in-game self-updater, and a live asset-manifest channel.

### Added
- **Ambush / Scout deployment field.** On a player's army tray, the near third is reserved and split
  **Ambush (left, amber) / Scout (right, cyan)** by a tray-border-coloured divider, each with a small flat
  label anchored bottom-left. Units carrying the Scout/Ambush rule are auto-placed into their half on
  import (the top 2/3 keeps the normal layout). Detection covers the rule listed directly, granted by an
  upgrade/equipment item, granted to a single model, or granted via another rule's free-text description.
  Representation only; positions persist + MP-sync via `import_position`.
- **Per-die colour tagging.** Click a die in the tray to cycle it through 4 colours (e.g. "red =
  Rending"); the colours persist through the roll. Cup composition and colours sync live, so the
  opponent sees the same dice.
- **One-click in-game updater.** The "Update available" prompt now **downloads and installs** the new
  version in place and restarts — no manual unzip. It stages the download under `user://` first, and
  falls back to opening the download page if the in-place update can't run, so it's never worse than the
  old manual flow. (Linux/macOS swap the files directly; Windows uses a helper that swaps the locked exe
  after exit.)
- **Live CDN asset manifest.** The game fetches the model manifest from the asset CDN at startup, so
  3D-model fixes published after a build reach players at their next launch — no game release needed.
  Any fetch failure keeps the bundled manifest (offline-safe).
- **Multiplayer load gate.** While one player imports an army, the other player's object move/edit is
  blocked (camera, pan, zoom and chat stay free) with a "waiting for … to finish loading" banner, so a
  move can't land mid-import.
- **Auto-face on move.** A moved model turns to face its own movement direction when you drop it.

### Fixed
- **Line of sight** is no longer blocked by **dead** models (they are hidden, not removed).
- **Status/activation markers** hand over to the lone survivor when a unit is reduced to one model,
  instead of clinging to a dead model's vacated spot.
- **Boundary status tokens** ride the terrain height per token, so they no longer sink under elevated props.
- **Formation keys** (1–9 / Shift+A) centre the block on the unit's current centre, not the cursor.
- **Rotation** works both ways — hold **Ctrl** while R (single) or Shift+R (group) to reverse.
- **Terrain effect labels** stay flat on the table but face the camera, so they read from any orbit angle.
- **Dice tray:** right-clicking it no longer crashes; clicking a die reliably colours the right one; and
  the colours survive a roll.
- **HUD version label** is now derived from `config/version` (it had a stale hardcoded version); the
  on-screen control hints were refreshed.

## [0.3.7-alpha] — 2026-06-25

Multiplayer-stability patch (the headline fix), plus a macOS build, per-biome terrain,
and the bug reports from the public Alpha.

### Added
- **macOS build.** Releases now ship an (unsigned) macOS app alongside Linux + Windows.
  First launch: right-click → Open, or clear Gatekeeper once with
  `xattr -dr com.apple.quarantine Niemandsland.app`.
- **Per-biome sandbox terrain.** Ruins are placeable in *every* biome with themed wall
  panels, and non-grassland forests crop their floor from a seed-based patch of the
  biome battlemap (grassland keeps its tuned tile).
- **Banner / Musician / Sergeant.** These upgrades are now imported from ArmyForge:
  each is listed on the unit card as a rule (its effect on hover) **and** marks its
  bearer model with a base ring.
- **itch.io auto-update channel** + **anonymous relay usage stats** (totals/peaks, no
  identities) queryable via `relay/relay_stats.py`.

### Fixed
- **Multiplayer reconnect storm / desync eliminated (the big one).** A live 2-player
  game collapsed into endless reconnects and went out of sync. Root cause: the relay
  serviced each socket in one coroutine that also awaited every broadcast inline, so a
  single slow consumer's back-pressure starved *everyone's* heartbeats → both sides
  false-dropped → a reconnect storm in which the host lost its authority (a guest could
  seize the host slot) → desync. Fixes: the relay now fans out broadcasts through
  per-peer send queues (a slow peer never blocks the shared loop); the client treats any
  inbound frame as proof-of-life; the host deterministically reclaims peer 1 by its
  identity token (a guest can no longer seize it); and a superseded peer id is never
  version-kicked. Backward-compatible with 0.3.6.0 clients during the rollout.
- **#70** reconnecting players can seize objectives again; deployment-zone/objective
  overlay draw-order corrected.
- **#71** deployment-zone + objective seize-ring no longer z-fight unit bases/tokens.
- **#72** blood/oil pools no longer z-fight terrain, and undo/redo of a model deletion
  correctly restores its stain at the current position.
- **#73** a unit's OPR weapon loadout now syncs to the other player.
- **#74** the rule hover popup now also shows depth rules granted by an aura/rule.
- **Bug-report export** writes to the real localized Desktop again.
- **Movement reach rings** stay world-anchored when the mini moves.
- **In-game update prompt reaches existing players.** The update checker compared only 3
  version fields, so `0.3.6.0` and `0.3.6.1` looked identical and no update was offered;
  it now compares all 4 fields (`MAJOR.MINOR.PATCH.BUILD`).

### Changed
- **In-game update prompt** scrolls long changelogs and offers a one-click,
  right-platform download — so future patches reach players faster.
- **Version → `0.3.7-alpha`** (a 3-field bump) across `project.godot`, README,
  PROJECT_STATUS, ROADMAP, and CLAUDE.md. The jump out of the `0.3.6.x` line is deliberate:
  the already-shipped `0.3.6.0` checker only sees the first three fields, so it can detect
  `0.3.7` but not a `0.3.6.1`. Future patches can resume the 4-field scheme (`0.3.7.1`, …),
  which the fixed checker handles.

## [0.3.6.0-alpha] — 2026-06-23

Version consolidation for the public Alpha release. All planned Alpha work is
complete; remaining roadmap items are driven by alpha feedback.

### Added
- **Aircraft flight-stand hover.** Flying aircraft now hover on a tall flight stand
  (~20 cm above the table), distinct from the standard Floating offset used for
  other Flying models.
- **Mount / vehicle base + model for hero mounts.** A hero mounted on a Combat Bike,
  dinosaur or similar mount inherits the mount's own base (Tough-scaled), and
  `opr_army_manager` fuzzy-matches a faction GLB for the mount model.

### Changed
- **Version consolidated to `0.3.6.0-alpha`** across `project.godot`, the in-game
  shortcut overlay, README, PROJECT_STATUS, and CLAUDE.md.
- **OPR unit-card overhaul.** The unit card now shows item-grant hover cascade,
  faction spell list + spell-range hover ring for casters, item-granted weapons
  surfaced as real weapons, and is fully in English.
- **Correct per-model loadout distribution.** A Sergeant's special gear groups on
  the leader model; a weapon-team's enlarged base aligns with its special-weapon ring.
- **Vehicles fit their base exactly.** Oval + Tough-derived vehicle bases fill the
  base footprint with no overhang, and the long-axis orientation is deterministic.
- **Export-presets manifest packing fix.** The built game now correctly packs the
  asset manifests, closing a gap where manifest entries were absent in shipped builds.

### Fixed
- **MP netcode replatform — reconnect cascade eliminated.** All game messaging moved
  off `@rpc` onto a hand-rolled command protocol below the RPC path-cache (the
  version-kick reconnect cascade is gone). A 20-minute headless soak with 24 guest
  reconnects stays fully converged, zero kicks, zero crashes, no leak.
- **MP relay-restart / idle self-heal.** When the scale-to-zero relay drops its
  in-memory room (idle stop), the host re-creates the room with the same code and
  guests auto-rejoin, recovering the session automatically (relay deployed v4).


## [0.3.5.11-alpha] — 2026-06-20

### Fixed
- **Multiplayer reconnect now works — the sporadic-disconnect cascade is gone.** A guest whose
  connection blipped used to be kicked by the host on a version-handshake timeout and re-loop, often
  losing or duplicating models. Root cause: Godot's high-level `@rpc` binds its path-cache to the
  transport and assumes stable peer ids, which a relay reconnect breaks. The multiplayer messaging
  was re-platformed onto a hand-rolled command protocol that runs below `@rpc` (reconnect-safe), with
  the relay reusing a returning guest's peer id and an idempotent full-state re-sync. A 20-minute
  headless soak with **24 guest reconnects** now stays fully converged (host 92 == guest 92), zero
  kicks, zero crashes, no leak.

### Changed
- Relay: the binary broadcast now iterates a snapshot, fixing a crash under churn ("dictionary
  changed size during iteration"); a returning guest reclaims its old peer id within a 20 s window.


## [0.3.5.10-alpha] — 2026-06-19

### Added
- **Two more factions of 3D models loadable: `change_disciples` (25) + `plague_disciples` (23).**
  Their GLBs were already live on R2 but the manifest entries hadn't been committed, so the built
  game couldn't reference them (they'd have shown as placeholders). Manifest now lists **682 models
  across 29 factions** — all verified retrievable on R2 (HTTP 200).


## [0.3.5.9-alpha] — 2026-06-19

### Fixed
- **The "Loading 3D model" overlay can no longer hang forever.** A model whose GLB download never
  completes (R2 hiccup / dead connection / a not-yet-uploaded model that stalls instead of returning
  404) used to strand the asset downloader — `HTTPRequest`'s timeout defaults to infinite — so the
  army-load progress bar stuck on the last model while the rest of the game stayed responsive. Model
  downloads now time out (120 s) and fail cleanly: the load finishes and the affected model falls
  back to its placeholder. (Reported from live play: importing a second army with not-yet-uploaded
  models hung on the last model.)


## [0.3.5.8-alpha] — 2026-06-19

### Added
- **Low-framerate online-stability advisory.** During a multiplayer session, a sustained low
  framerate (the regime that degrades heartbeat cadence + backs up the send queue) now raises a
  one-shot, non-blocking banner suggesting you lower Graphics Quality, with a one-click action to
  step it down. MP-only; shows at most once per session.

### Fixed
- **Concurrent army imports no longer lose models.** A local army import now serializes against an
  arriving remote army (shared restore-lock), so two near-simultaneous mid-session imports can't
  clobber each other's bookkeeping. Surfaced + guarded by the new headless MP stress soak.


## [0.3.5.7-alpha] — 2026-06-18

Go-public prep pulled forward (de-risks the `0.3.6` cut by exercising the new URLs/domain early).

### Added
- **In-app "Credits & Licenses"** dialog in the start menu — surfaces the model **CC-BY-SA 4.0**
  attribution (plus code MIT, fonts OFL, Phosphor MIT, Godot MIT) to players, not only in repo docs.
- **Getting Started** player quickstart (`docs/GETTING_STARTED.md`) + expanded **Known Issues**.

### Changed
- **Asset CDN host → `assets.niemandsland.xyz`.** `<legacy-cdn-host>` stays live in parallel
  (same R2 bucket) so builds already in the wild keep working.
- **Update-checker + clone URLs → the `Niemandsland` repo** (were `openTTS`; GitHub redirects
  covered the old name until now).
- **THIRD_PARTY**: declared the app icon + bundled terrain textures, and pinned the generated
  miniatures / terrain / icon to **CC-BY-SA 4.0** (closing the undeclared-asset gap).


## [0.3.5.6-alpha] — 2026-06-18

### Fixed
- **More base-anchored elements now follow the Tough-enlarged base** (follow-up to 0.3.5.5). The
  measuring **ruler's edge**, **status-token placement**, the **special-equipment ring**, the
  **coherency highlight ring** and **unit line-of-sight** all read the model's *actual* (enlarged)
  base via `effective_base_props`, not the unit-suggested size. Previously the ruler measured from —
  and tokens sat on — the smaller original base edge *inside* the visible base.


## [0.3.5.5-alpha] — 2026-06-18

### Fixed
- **Per-model Tough base no longer scale-creeps the model.** When a model's Tough(X) warranted a
  bigger base than the unit's suggested size, the model mesh was scaled up with it. The mesh is now
  fitted to the model's **natural** base; only the base (ring + collision) grows. Both spawn paths
  (import + save/MP restore).
- **Tokens & measuring now anchor to the enlarged base.** Range rings, the movement reach indicator
  and arrangement spacing read the model's **actual** (Tough-enlarged) base via a shared
  `OPRArmyManager.effective_base_props` helper, instead of the unit-suggested size — so the
  measuring edge matches the base you see. (The unit boundary outline already did this.)


## [0.3.5.4-alpha] — 2026-06-18

### Added
- **In-game bug report with screenshot (F12).** Pressing F12 grabs the current view and bundles
  it with the anonymised recent log into a single zip on the Desktop — so visual / behavioural
  glitches (a mini clipping terrain, wrong scale, a misplaced model) that raise no error and never
  reach the log can finally be reported. Player names, room code and OS username are scrubbed
  exactly as the menu's "Report a problem".

### Changed
- **New app icon** — the Niemandsland "N" monogram replaces the placeholder grid-on-green icon
  (window/taskbar + system launcher).
- **Window opens on the screen under the mouse cursor** (multi-monitor fix; previously always
  centred on the primary screen).


## [0.3.5.3-alpha] — 2026-06-18

Test-build delta over `0.3.5.2` (handed to the tester):

### Fixed
- **Generic-object radial "Info" now shows a popup** (object name + type) instead of only
  printing to the log — this also wires up the previously-unused model-info popup.

### Changed
- **Dead-code cleanup** — removed the long-hidden in-game import UI (direct 3D-model load,
  TTS save-file import), the superseded in-game table-size panel, the legacy TTS terrain
  browser + its empty `TerrainLibrary`, and the now-orphaned TTS save-file import path +
  parser. No user-facing feature lost (all were hidden / unreachable); the casual sandbox
  "Terrain Mode" toggle moved next to the map-layout button.
- **Test coverage** raised 558 → 614 (new regression suites for object_manager, OPR import,
  network state, map-editor grid math, and radial menus).


## [0.3.3-alpha – 0.3.5.2-alpha]

> Test builds `0.3.4.1`–`0.3.5.2` were handed to testers; the headline work of
> that run:

### Fixed
- **"Report a problem" now captures the actual game.** The engine rotates `niemandsland.log` on
  every launch, so the report — which only read the current log — missed the session the player was
  reporting (e.g. after restarting to reach the start-menu button). It now includes the most recent
  few log files (current + prior sessions, each tailed), chronologically. And because that pulls in
  earlier sessions, **room codes mentioned in the log are now scrubbed too** (discovered by pattern;
  player names never reach the log) — so the bundle stays anonymous as promised.
- **Multiplayer sync overhaul** — the reconnect / rate-limit / army-sync cascade, live-validated
  across two clients. A wall-clock send-rate cap (the old per-frame cap scaled with framerate and
  tripped the relay's rate limit → `4429` drops on a high-refresh host); `_disconnect_peer`
  implemented (the host kick was a no-op); the army-receive deserialize yields so a big spawn can't
  starve the relay heartbeat; a restore-lock + `network_id` idempotency so a host army delivered via
  **both** the join state-sync **and** the per-army broadcast no longer drops or duplicates models;
  **Sort Table** now mirrors to the other player; and special-rule **tooltips** sync on a mid-session
  import. The relay was redeployed with a higher rate limit (300 → 2000) and IP-connection cap (5 → 10).
- **Model orientation on oval bases** — vehicles align **along** the oval's long axis; **walkers**
  sit **crosswise** (deterministically — a biped's near-square footprint made the model-AABB long
  axis unreliable, so it is derived from the base geometry).

### Added
- **Auto buff-tokens from special rules.** On army import the special rules are scanned and the
  matching buff tokens are auto-created (a curated map plus an aura / buff / `+1`-`-1` / re-roll
  heuristic; passive rules skipped), synced so **both** players get them — no more creating them by
  hand each game.
- **Per-model base size from upgrades.** A weapon-team / Tough-raising upgrade puts that one model on
  a **bigger base** than its squadmates (derived from the per-model Tough; plain models unchanged).
- **Boot build identifier + send-rate diagnostics.** Every build's first log line is
  `[Boot] Niemandsland <version> build <git-short>`, and the relay peer logs its real outgoing
  msg/s — so a bug report pins exactly which binary ran and how fast it was sending.

### Added (earlier this cycle)
- **Battlefield stains on removal (issue #60).** Removing a model now leaves a persistent
  flat decal sized to its base: a **blood splatter** for infantry, and for **vehicles**
  (Tough 6+) an **oil slick with 1-3 small fires**. Generated splatter textures (R2,
  prefetched) laid on a flat quad. New `BattlefieldStains` node, hooked off model/unit
  removal (radial Delete, Delete key, wounds → 0) and the matching remote sync, so peers see
  the same stains; the fire scatter is seeded from the table position (multiplayer-parity).
  Stains live outside ObjectManager (survive model cleanup); decorative, not saved.
- **Alien-jungle dangerous terrain: carnivorous plants.** The `alien_jungle` biome's
  dangerous terrain now spawns a TRELLIS 3D **carnivorous-plant clump** (bioluminescent
  alien flytrap maws) — mirroring the volcanic lava crater, but with no glow light (the
  bioluminescence is in the model's texture). The per-biome dangerous-terrain prop is
  generalized (`BIOME_HAZARD_MODELS`:
  volcanic → lava_crater, jungle → carnivore_plant), thinned to a non-overlapping ~3-5 per
  field, no warning signs. GLB delivered on demand from R2 (hazards manifest `models`).

### Changed
- **Cleaner army import loading (issue #56).** The loading overlay now names each phase
  with a counter — **LOADING ARMY → LOADING 3D MODELS n/x → PLACING ARMY n/x** — instead
  of one static label that looked like it reset. The army no longer assembles piecemeal in
  view: the tray and all models stay hidden through the build and are revealed all at once
  for the drop-in deployment, which now starts only after every model is built.

### Added
- **Models rest on terrain surfaces when placed.** Dragging a model now raycasts down
  onto the ground beneath its base and rests it on the highest surface there — the table
  top, or a terrain prop such as a container — instead of always snapping to `y=0`. Each
  model in a multi-model unit resolves its own height, so part of a unit can stand on a
  container while the rest stay on the table; the resting height saves and syncs to peers
  (both already carried the full position). Miniatures moved to physics layer 2 so the
  placement raycast (ground = layer 1) rests them on terrain, never on each other; there
  is no model-vs-model collision (bases may still touch for melee/tight ranks). Lays the
  groundwork for future multi-level terrain.
- **Three new biomes get themed terrain props: volcanic (dwarven), alien jungle and
  urban ruins.** Each biome's ruin walls, "trees"/flora and containers now have their own
  R2-delivered texture set instead of falling back to grassland. **volcanic_ash** is
  styled as a **dwarven hold** — dark basalt ruin walls with restrained gold/copper rune
  inlay, slender upright standing-stone (menhir) "forests" in place of trees, open dwarven
  storage crates full of green glowing crystals (open-crate top + plain metal sides), and
  — as the **dangerous-terrain** prop — a volumetric **3D lava crater** (TRELLIS GLB: rocky
  bowl with molten lava overflowing the rim) with a tier-capped targeted OmniLight for the
  glow, instead of mines, and no warning signs. The crater falls back to a flat lava-texture
  quad, then a procedural crust+core pool, until the GLB downloads. **alien_jungle** =
  overgrown stone with bioluminescent flora; **urban_ruins** = cracked concrete with exposed
  rebar. Wired via `BIOME_PROP_THEMES` / `BIOME_CONTAINER_THEMES`; the
  ruins/trees/containers/hazards manifests gain the `volcanic_`/`jungle_`/`urban_` panel
  sets + the `lava_pool` texture + the `lava_crater` GLB, plus 9 volumetric GLB flora models
  (3 per biome, TRELLIS-generated, depth-verified) so MODELS mode is 3D, not just billboards.
  `HazardsLibrary` gains GLB-model support (mirrors TreesLibrary). Lava pool unit-tested.
- **Denser forests.** Decoration density (`TREES_PER_CELL`) raised ~20 % (0.6 → 0.72) so
  woods — especially the slim volcanic menhir "forests" — read as proper stands, not
  sparse. Placement stays seeded/deterministic; existing saves keep their baked positions.
- **Regiments — facing & front-arc display (AoF:R, display-only).** Every regiment
  movement-tray block now shows a flat cyan facing arrow ahead of its front rank, and
  an amber front-arc wedge (the forward 180° half-plane) toggled with the **F** key.
  The measure tool labels the other endpoint as **▲ Front** or **◣ Flank/Rear** when
  one endpoint is a regiment. Pure facing geometry in `RegimentFacingVisualizer`
  (`front_arc_contains`), unit-tested; the arrow/arc follow the tray rigidly. No rule
  is enforced — players still adjudicate facing themselves.

## [0.3.2-alpha] — 2026-06-13

### Changed
- **Go-public preparation.** The offline asset pipeline (`tools/model_forge/`,
  `assets/3d_pipeline/`) moved to a separate private repository; the game now
  consumes only its R2-delivered outputs. The asset-CDN host is centralized behind
  a `{cdn}` token (`scripts/asset_cdn.gd`), so moving to a new domain is a one-line
  change. Added issue templates, `SECURITY.md` and `CONTRIBUTING.md` for the public
  alpha; pruned internal planning/handoff docs.

### Added
- **Units block line of sight (Asgard tournament standard, display-only).** The
  measure tool's LOS check now treats every on-table OPR model as a blocker: a model
  stops the line at its Asgard Height when that Height is ≥ both endpoints', gaps under
  1″ between models of the same unit count as closed (the line can't thread through an
  almost-closed formation), and the units at the line's own endpoints never block their
  own sight line. Pure 2D geometry in `LosRules` (`units_block_line`, base-radius +
  segment/circle helpers), unit-tested; the measure line turns red + shows 🚫 exactly as
  with terrain. Players still apply the rule themselves.
- **UI audio completed: hover + keyboard-focus ticks and a settings slider.** The
  `UiFeedback` autoload (procedural tones on the dedicated "UI" bus, auto-wired to
  every `BaseButton`) now also plays a quiet micro-tick on hover and on keyboard/
  controller focus — not just on click — and the Settings window gains a "UI Volume"
  slider; the UI bus volume persists like the other buses. Closes the playbook's
  "UI audio" item.
- **Multiplayer lobby, in-game chat and player names.** Players now enter a **name**
  in the Host/Join dialog (persisted to `user://`, synced host-authoritatively); it
  shows in the dice log, on 3D avatars and in a new connected-player roster. An
  **in-game chat** panel (docked bottom-left, Tactical-HUD chrome) carries messages
  over the existing reliable RPC path — Enter focuses the input, Esc returns to the
  game, and all three keyboard-input paths (the polled WASD camera, object shortcuts,
  Delete/Backspace) are frozen while typing so nothing fires mid-message. A **room
  browser** ("BROWSE ONLINE GAMES") lists joinable public rooms (a new opt-in "list
  publicly" toggle on hosting) and joins by click; private rooms stay code-only. The
  relay gains an additive `list_rooms` command (public, non-full, non-paused rooms
  only). Menu number-key shortcuts are now bound to the live on-screen index. New
  pure `PlayerIdentity` helper (unit-tested). **Protocol bump → `0.3.2-alpha`**. The
  relay was redeployed to Fly.io on 2026-06-12 (bundling `list_rooms` + the previously
  pending host-drop reconnect); a `list_rooms` smoke test against the live server passed.
- **Extended dice options: success counting, modifiers and rerolls** (display-only
  aids — the tool counts, the players apply the rules). The dice panel gains a
  success target (2+…6+) and a modifier stepper; the per-face readout tints
  successes and shows the success count, honouring the OPR rule that natural 6s
  always succeed and natural 1s always fail regardless of modifiers (GF/AoF Core
  Rules v3.5.1, p.1 "Modifiers" — no artificial modifier cap, OPR has none). After
  a roll, one click re-rolls the fails / natural 1s / natural 6s (forced rerolls à
  la "Bane") / all dice: only those dice are physically re-tossed while the kept
  ones stay frozen in place, and the combined result is logged as a tagged reroll
  ("↻3 fails"). Rolls broadcast faces + evaluation context, so remote players see
  the same successes and reroll tags; rule logic lives in the new pure `DiceRules`
  (`dice_rules.gd`, unit-tested). The dice log's local-player label is now "You"
  (was the stray German "Du"), and the dead bottom-centre `DiceResult` label is
  removed.
- **Loading screens & black scene transitions** (`loading_overlay.gd`): a reusable
  overlay with a label and a cyan bar that fills with continuous exponential smoothing
  (no stepping). Full-screen for the menu build ("PREPARING BATTLEFIELD", gated on
  diorama-ready so the menu fades in fully built) and the menu→game transition (real
  threaded-load progress; replaces the old grey fade); a compact centred-panel variant
  for the in-game army import ("LOADING ARMY"). The table-size chooser no longer flashes
  grey (`transparent = true`), the army loading bar is visible immediately (dialog hides
  before the blocking spawn; spawn yields per unit and reports progress).

### Changed
- **One lighting mood system: atmosphere only.** The standalone lighting "presets"
  (F1–F5 hotkeys + the settings PRESETS section, plus orphaned Bright Studio / Dramatic)
  are removed; moods are chosen via the ATMOSPHERE section only. Sunset is the standard,
  applied from the first rendered frame through the intro fly-in (no mid-intro snap).
- **Quality-switch freeze fixed & transitions sped up.** Switching to/from Performance
  no longer freezes in fullscreen (the FSR↔bilinear scaling-mode toggle that recreated
  the swap chain is gone — scaling mode is now constant; Ultra MSAA 8×→4×). Menu↔game
  transitions are faster: tree/mini GLB PackedScenes cache statically across instances,
  minis load after the first frame, the grass tuft mesh/texture is cached.

### Fixed
- **Graphics switch off Performance — de-burst the render-target resize.** Switching
  from Performance to any higher tier was the only preset change that resizes the 3D
  render target (`scaling_3d_scale` 0.77→1.0); bundled in one frame with the MSAA +
  shadow-atlas reallocation it could freeze the picture in fullscreen — root-caused to
  an NVIDIA driver bug (≤ 580.126 under X11; fixed in 580.142) that the burst triggers.
  The scale change is now staggered onto its own later frames (no-op when unchanged, so
  Low↔Ultra stay instant). The definitive fix is updating the NVIDIA driver to ≥ 580.142.
- **Pink/magenta/rainbow table — two distinct bugs, both fixed.** (1) The ground
  micro-detail `NoiseTexture2D`s were regenerated per material rebuild and raced the
  renderer → rainbow speckle; cached once now. (2) The scene was lit by the procedural
  space-skybox (ambient=Sky + IBL + SDFGI sky light), whose GGX radiance bake was
  intermittently GPU-garbage → flat magenta/green/white; scene lighting is decoupled
  from the sky (ambient=Color, reflections disabled, no SDFGI sky read), in the game and
  the menu diorama. Battlemaps are also capped at 4096 px + uploaded as RGBA8.

### Added
- **AAA main menu: command console over a live burning battlefield.** The startup
  menu is rebuilt around a real-time night diorama (`menu_diorama.gd`) that runs the
  PRODUCTION battlefield stack in a SubViewport: textured ruin shells with war-torn
  fires + rubble, volumetric trees, a shipping container, grass, ground mist, the
  Night lighting preset and a slow long-lens orbit camera with depth of field and
  mouse parallax — plus a miniatures vignette (curated GLBs, loaded from the local
  model cache only). The UI is a left command column in the HudTokens language:
  Orbitron wordmark, frameless list buttons with amber mono indices + cyan accent
  bars (keyboard focus gets the same affordance; focus chain loops), a typewriter
  "intel ticker" rotating the anti-war quotes (`menu_ticker.gd`), version/build
  footer bound to the project config, and the social buttons finally wired. New:
  **CONTINUE** (loads the newest save, amber, only when a save exists — via
  `SaveManager.latest_save_info()`) and **SETTINGS** (the in-game settings window,
  bound against the diorama's lighting controller). Entrance is choreographed on the
  motion tokens (wordmark power-on, staggered button cascade, ticker beat), hovering
  key entries nudges the lens, and after 60 s idle the UI sleeps while the camera
  tours the battlefield (any input wakes it; Reduce Motion skips all of it). A quiet
  battlefield soundscape plays on the menu (war one-shots at −10 dB + fire crackle)
  under a somber CC0 dark-ambient drone on the Music bus ("Dark Ambient Loop" by
  goulven, freesound; synth-pad fallback until cached). Host/Join dialogs restyled to
  the HudTokens glass + HudFrame chrome. PERFORMANCE tier (and tests/headless) keep
  the classic space-skybox backdrop; the menu deliberately never instantiates
  AtmosphereController, so `user://atmosphere.cfg` stays untouched (test-pinned).
- **Startup update check.** On launch, the desktop game checks the project's GitHub
  Releases for a newer build and, on a hit, offers a non-blocking "Download / Later /
  Skip this version" prompt before the menu — never blocking startup. Compares the
  running `config/version` with SemVer precedence (prerelease-aware), skips web builds, and fails safe when offline. Inert until releases are
  published; see [`docs/UPDATE_CHECK.md`](docs/UPDATE_CHECK.md).
- Battlemap generation + R2 publishing were reworked in the private asset-pipeline repo
  (battlemaps uploaded together with their manifest).
- `BiomeLibrary` (+ tests). `AssetDownloadManager` generalized (configurable cache dir +
  file extension) so it serves both GLBs and WebP battlemaps.
- **Battlefield atmosphere: one-click moods, war-torn fires and a procedural
  soundscape** (see [`docs/ATMOSPHERE.md`](docs/ATMOSPHERE.md)). The Settings window
  gains an ATMOSPHERE section: Day / Sunset / Night / Overcast / Rain presets that
  blend lighting (new "Night" and "Storm" lighting presets), sky mood and ground-mist
  tint/density over 2 s; Rain adds table-sized rain particles and random lightning
  (dedicated flash light) with delayed, distance-volume thunder. A "war-torn" toggle
  dresses ~22% of ruin wall cells with small fires (additive flames, rising smoke,
  flickering OmniLight — deterministic per cell from the synced wall data, so all
  clients see the same burning walls; light/smoke counts gate by quality tier). A
  "distant war sounds" toggle plays occasional artillery/MG rumbles from random
  directions (first one 2–6 s after enabling). Audio uses real **CC0 recordings**
  (freesound.org; fetched via the private asset-pipeline repo) delivered
  from R2 (`assets/ambience_manifest.json` + `ambience_library.gd`) and hot-swapped in
  once cached, with procedural synthesis (`scripts/ambience_synth.gd`) as the
  immediate/offline fallback — all on the existing Ambience bus. Preset + toggles
  persist per player (`user://atmosphere.cfg`).

### Changed
- **Scatter decor: rubble at ruin walls + grassland grass.** Every ruin wall segment
  grows a deterministic debris pile of angular brick fragments along both sides —
  densest directly at the wall, tapering out to 1" (quadratic falloff). The fragments
  wear the wall's own themed masonry panel in world-triplanar projection, so each
  brick samples a different patch and the biome theme (grey / adobe / snowed) carries
  over automatically. The grassland biome additionally grows area-wide grass tufts
  (slender anti-aliased curved blades on crossed quads, 5-10 mm, colour-jittered,
  mipmapped against distance shimmer; `grass_field.gd`, cleared on other biomes).
  Both render as ONE MultiMesh each (a single draw call — no measurable cost) and
  scale with the graphics quality tier (PERFORMANCE: none; LOW..ULTRA: 40-180
  stones/segment, 1200-6500 tufts/m²), rebuilt only on layout/biome/quality changes.
- **Biome-themed terrain prop sets: desert and tundra maps get their own looks.** The
  prop manifests carry per-biome panel sets selected by a name prefix
  (`BIOME_PROP_THEMES` in `terrain_overlay.gd`; `table.set_biome` re-themes the overlay
  in place). On `arid_desert`, ruin shell walls render fine sun-dried mud-brick masonry
  with an arched two-light adobe window (`generate_ruin_walls.py --theme desert`), and
  forests grow saguaro / organ-pipe / joshua-tree variants (billboards + TRELLIS GLBs).
  On `frozen_tundra`, the approved castle stone comes snowed in (snow on every ledge,
  frosted Gothic window), forests grow snow-laden conifers (spruce / fir / mountain
  pine), and even the containers wear snow caps + frost via their own theme map
  (`BIOME_CONTAINER_THEMES` — the desert keeps the plain containers). The minefield is
  biome-agnostic; remaining biomes keep the default set for now.
- **Dangerous terrain is a textured minefield (grassland), delivered from R2.** The
  3×2-cell piece scatters **15 anti-tank mines** (flat olive discs wearing a keyed
  TM-62-style pressure-plate texture, ≥0.9″ apart via best-candidate sampling) and
  plants **2 weathered skull-and-MINES warning signs** at opposite corners of the
  field. Facings are seeded from the synced layout data (multiplayer-deterministic);
  everything stays passable (OPR: Dangerous). Textures ship via
  `assets/hazards_manifest.json` + `hazards_library.gd` (cache `user://hazards_cache`);
  recipe: `tools/model_forge/generate_hazards.py`. Holographic mine/sign fallbacks
  upgrade in place; the old mine/puddle mix is no longer generated (puddles still
  render for legacy saves).
- **Blockers render as textured shipping containers, delivered from R2.** The 6×3×2.5″
  box wears weathered container faces (corrugated long sides, cargo-door ends, rusty
  roof) in two colourways — rust-red and steel-blue — picked deterministically per
  blocker from the synced layout data. Faces ship via `assets/containers_manifest.json`
  + `containers_library.gd` (cache `user://containers_cache`); recipe:
  `tools/model_forge/generate_containers.py`. The holographic box stays as the offline
  fallback; collision is unchanged (Impassable full box).
- **Forest trees are textured volumetric 3D models, delivered from R2.** Each of the
  three deciduous variants (oak / ash / linden — keyed Gemini renders, no cones, no
  green spheres) is converted to a real textured mesh via TRELLIS (100k tris, 2k
  texture — the model-railroad-tree look that fits the tabletop aesthetic; recipe:
  `tools/model_forge/generate_trees.py` + `generate_tree_models.py`). Delivery is
  progressive: lightweight billboard panels (two crossed alpha quads + a bird's-eye
  crown cap) pop in first, then the GLBs upgrade the forest in place; offline keeps the
  holographic trunk+cone fallback (`assets/trees_manifest.json` + `trees_library.gd`,
  cache `user://trees_cache`). Variant, size (75–125%) and facing are seeded per tree
  from the synced layout data (multiplayer-deterministic). Trees keep ~1.5″ clear of
  the forest-area boundary and ≥2″ from each other (best-candidate sampling), so crowns
  no longer interpenetrate.
- **Ruin walls render as textured shells (the approved mossy look), delivered from R2.**
  The in-game renderer now ports `tools/render_ruin_walls.gd`: per-segment masonry panels
  picked from the wall `role` (solid / top-damaged / see-through doorway / inset Gothic
  window on "full" cells; the stepped crumble textures toward the open ends, mirrored via
  a new `taper_dir` emitted by `TerrainPrefabs` so the wall always steps DOWN to the free
  end), built as front+back quads with a plain-stone top cap (alpha-scissor holes, normal
  map). Collision stays a full-height Impassable box (OPR: ruin walls are Impassable).
  The 9 runtime panels are fetched on demand from R2 (`assets/ruins_manifest.json` +
  `ruins_library.gd`, cached in `user://ruins_cache`); until cached, walls keep the
  previous triplanar stone material and upgrade in place. The per-cell "full" panel pick
  is seeded from the segment's cell identity, so all multiplayer clients see the same
  windows/doorways; `role`/`taper_dir` now survive saves and the network layout sync.
  The shells are **fully closed**: top caps follow the panel's alpha silhouette strip by
  strip (stepped crumble tops are capped stone-by-stone, knocked-out top courses never
  get a floating lid), step risers and free wall ends get stone faces, interior openings
  (gothic window lights, doorways) are lined with pixel-flush stone reveals, and corner
  posts are masonry prisms sitting slightly proud of — and rising slightly past — the
  wall shells (no coplanar z-fighting, neither on the faces nor above the post).
- **Biome battlemaps reworked + moved to R2 delivery.** Each biome is now a single,
  non-tiling, scale-locked 6×4-ft ground texture (Gemini 3 Pro Image, ~5056×3392,
  sharpened to WebP) instead of a 1024² image tiled 3× across the table. This removes the
  visible repetition and keeps ground features at a realistic scale next to 28–32 mm
  miniatures. The table renders one image across a fixed 6×4-ft extent and centre-crops it
  for smaller tables (`table_ground.gdshader` `uv_scale`). Delivered on demand from
  Cloudflare R2 (content-addressed WebP, `assets/biome_manifest.json` + `biome_library.gd`,
  cached in `user://biome_cache`); the bundled 1024² PNGs were removed; offline fallback is
  `assets/terrain/table_surface_default.png`.
- **Ruin auto-walls** in the OPR map generator now form **two point-symmetric L-corners**
  (each leg `size−1` cells, mirrored) to match the standard OPR ruin layout, instead of a
  single full L. Each wall segment carries a crumble `role` so the wall steps down toward
  its open ends.
- **Ruin walls are textured**, not holographic: wall segments + corner posts render with a
  lit world-triplanar stone material (`ruins_wall.webp`) and shadows.

### Fixed
- **Flat overlays stack in fixed 1 mm layers instead of sharing planes.** Terrain
  tiles sit 1 mm above the table, deployment zones (rect, circular and custom
  polygons) at 2 mm, mission objectives at 3 mm (seize ring on the layer, token on
  top of the ring) — explicit layer constants in `terrain_overlay.gd`, so overlapping
  translucent overlays can no longer z-fight or produce shader artifacts.
- **Box selection starts reliably regardless of view angle.** The rubber band only
  appeared when the click ray hit the TABLE collider — at shallow camera angles, past
  the table edge, or with the cursor over a terrain prop (wall/container/tree) nothing
  happened. Any click that doesn't hit a selectable object now starts the box. Also,
  objects behind the camera no longer get caught by the box (unproject mirrors them
  onto the screen at shallow angles).
- **Unit hover tooltip stays compact**: it lists special rules / equipment by name only
  (comma-separated) instead of printing every rule's full explanation — units with many
  rules grew a screen-filling tooltip. The explanations remain in the unit card opened
  by clicking the unit.
- **Biome battlemaps never loaded when chosen in the table-size dialog.** Two stacked
  bugs: `table.setup_table()`'s border cleanup freed the `BiomeLibrary` child (killing
  the battlemap download mid-flight, with no retry — the dialog applies the size before
  the biome, so this hit every fresh start), and `AssetDownloadManager`'s single shared
  `HTTPRequest` failed follow-up requests with `ERR_BUSY` while another download was
  running (e.g. picking a biome while the default biome was still downloading).
  `setup_table()` now preserves the delivery service and downloads queue up instead of
  failing silently.
- **GPU texture-wrap slivers on ruin crumble walls**: the 0..1-UV masonry panels are
  never tiled, but texture REPEAT wrap-bled the opposite edge at u=1.0 under anisotropic
  filtering — full-height stone slivers at the free end of mirrored crumble panels.
  Panel materials now clamp (`texture_repeat = false`); same fix in the reference tool.

### Maintenance
- The mossy-stone **ruin source-art set** (solid / top-damage / opening / crumble / Gothic
  window + normal map + the 2 MB masonry source) is archived on **R2** (asset CDN), not
  bundled — only the runtime `ruins_wall.webp` ships. The reproducible recipe + reference
  renderer live in the private asset-pipeline repo.

## [0.3.1-alpha] — Alpha Release Candidate

Goal of this release: a playable, internet-multiplayer Alpha RC with all miniature
3D models delivered on demand from R2.

### Added
- **Multiplayer version handshake.** On join, the client announces its game version
  and the host gates state sync on a match — a 0.3.0 and a 0.3.1 player can no longer
  share a table. Mismatches are rejected host-side (kick) and refused client-side,
  with a clear message; a silent/old client is dropped after a grace timeout.
- **On-demand 3D model delivery (Cloudflare R2).** Miniature GLBs are content-addressed
  (`sha256.glb`) and fetched at runtime from the asset CDN, mapped by
  `assets/model_manifest.json`. Builds no longer bundle them.
- **IP-safe faction generation overhaul** in Model Forge: positive-only prompts,
  per-faction `ip_strict` / `bio_weapons` flags, per-unit `type:` (vehicle / walker /
  aircraft / titan), humanoid-only design cues — plus a **3-versions-per-unit "pick the
  best" review tool**.
- **Factions shipped to R2:** Alien Hives (41), Battle Brothers (23) and Robot Legions
  (29), joining the earlier Dao Union (19) and a Dark Brothers hero — `model_manifest.json`
  now resolves **113 models across 5 factions**, all verified live on the asset CDN.
- **OPR special-rule descriptions.** Rule explanations are fetched from the army-forge
  API on import (army-book + common rules per game system, cached) and shown per rule in
  the stats tooltip, so players can read what each rule does.
- **Multiplayer reconnect.** Relay drops are detected (heartbeat-ack timeout / socket
  close), the player is told, and a guest auto-rejoins the same room — the host re-syncs
  full game state, so nothing is lost. Failed rejoins / host drops end the session with a
  clear message.
- **Confirm dialogs** for the destructive Sort Table / Clear Table / Next Round actions
  (Next Round also clears all activation tokens).
- **Terrain reference aids (Asgard tournament standard, display only).** Every
  contiguous terrain zone carries an always-visible effect label (Cover / Difficult /
  Dangerous / Impassable / Height), and the measure tool is height-aware: a terrain
  zone on the line blocks line of sight only when its Height ≥ both endpoints' Asgard
  Height category (derived from Tough + Hero/Fear in `los_rules.gd`) and neither
  endpoint stands inside that zone — a 🚫 marker flags the blocked line. Players apply
  all effects themselves.

### Changed
- Builds stay slim: miniature GLBs and their textures are gitignored **and** excluded
  from every export preset (delivered from R2 instead).
- `Shift + Click: Measure` added to the in-game shortcut list.
- TRELLIS export no longer re-decimates meshes (keeps the approved 1536 / 300k / 4096
  quality).
- Map editor Deployment tab reduced to a show/hide toggle; the manual unit-placement
  compliance checks (Scout/Ambush/in-zone) were removed (players verify placement).

### Fixed
- Weapon-team `Tough(X)` is applied only to the carrier model, not the whole squad
  (general fix across all armies).
- Removed the oversized terrain-crossing warning symbols (skull / exclamation) while
  keeping the line-tint + dangerous/difficult detection.
- Multiplayer: enemy **weapon special rules** now show for networked units; a loaded
  map's **mission objectives** now sync to all players.
- `Ctrl+Z` undo only reverts the local player's **own** actions in multiplayer.
- Ground mist no longer wafts past the table edge (seen in the Windows build).
- Menu hover-scale no longer clips at the column edge.

### Maintenance
- Disk cleanup: purged 734 MB of redundant R2 upload-staging GLBs (all verified
  present on R2 before deletion).
- Repo hygiene: Model Forge scratch (TRELLIS temp, engine-comparison render sweeps,
  one-off experiment scripts) is gitignored; the reusable faction batch pipeline
  (`faction_finalize` / `faction_publish`) and TRELLIS research notes are versioned.
- gdUnit4: 255 tests green.

### Known follow-ups
- Host-side reconnect (preserving a room when the HOST drops) needs relay-server room
  preservation + a Fly.io redeploy.
- OPR rule descriptions resolve for freshly imported armies; loaded saves / remote-only
  armies show rule names without descriptions (persist/sync is a future step).

## [0.3.0-alpha]

- First Alpha 0.3 line: Windows + Linux desktop builds via CI; internet multiplayer
  through the Fly.io WebSocket relay (6-char room codes); Model Forge image→TRELLIS→GLB
  pipeline with base-less, IP-safe, positive-only generation and an engine comparison
  that selected TRELLIS for CC-BY-SA safety.
