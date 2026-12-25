# Known Issues & Limitations — Alpha

Niemandsland is an **alpha**. See [Project status](../PROJECT_STATUS.md) for what works
and the [roadmap](ROADMAP.md) for what comes next.

## Known in 0.3.17.0-alpha

- **Two players against NACHTMAHR.** You share one side, but some rules treat your
  partner as an enemy. You can contest each other’s objectives or hit each other with Breath Attack.
  Moving close can snap your models into contact, and you cannot board your partner’s
  transport. In Skirmish, you cannot assign spare hits from NACHTMAHR’s Blast to
  your partner’s nearby unit. Check the objectives together at the end of the game.
  The result can say Draw even when NACHTMAHR won. This also happens in 0.3.16.
  A fix is planned for 0.3.18.
- **Joined Heroes.** In Grimdark Future and Age of Fantasy, a Hero moves like
  its unit while other models in the unit are alive. It loses the use of its
  own movement rules, including Fast, Flying and Teleport. A Hero left alone
  uses its own movement rules again.
- **Speed Debuff.** A group can escape the penalty entirely. If a Hero has joined it,
  the whole group can be slowed. Even on a lone model, Slow can wear off at the wrong time.
  A fix is planned for 0.3.18.
- **Caster Group.** In Grimdark Future and Age of Fantasy, the game chooses the caster for you.
  One model can be in range and another can see
  the target, so the game can allow a spell that no single model could cast.
  A fix is planned for 0.3.18.
- **Parry.** When you can block only some melee hits, the game cancels the hits
  it expects to do the most damage. You cannot choose which hits to block.
  A fix is planned for 0.3.18.
- **Oval bases.** When you drag a model, it turns to face the direction it moved.
  If its oval base ends up at an angle, the game measures its mirror image. Checks for
  spacing, unit coherency, shooting range, contact on a charge and melee contact can
  be off by up to about 0.7 inches per base. Round and square bases are unaffected.
  **Workaround.** For a close call, line up the oval bases with a table edge before measuring.
  Measurements are correct when the bases face straight ahead or are turned 90°.
  This issue predates 0.3.17. A fix is planned for 0.3.18.
- **Holding still.** The log can suggest that Bounding, Wolfborn, Wave-Step and Rapid Blink
  add inches to every move. They apply to Advance, Rush and Charge. Hold gets no extra inches.
- **Two speed spells.** If two different speed spells affect a unit after it moves,
  only the last one carries over to its next move.
- **Older saves.** An old slowing effect can remain alongside a new one and slow a unit twice.
  Older saves also lack turn order. A guest’s save from the start of a round resumes with player one.
- **Combined units.** An older save can still give equipment to the wrong models.
  Import the army list again to correct who carries it.
- **Restarting a second activation.** If the second activation is interrupted and restarted,
  the first activation’s move can count again. A unit that holds still can count as having Advanced.
- **Moving twice.** Dragging a unit before activating it still leaves Auto moves available.
  Activate first to avoid moving twice with Charge, Advance & Shoot or Rush.
- **Walls.** You can drag a model through a plain wall segment without a warning.
  The game checks solid building areas and cliffs.
- **Manual dice.** The game gives no warning if you finish within 1″ of another unit.
- **Spotted.** When only a joined Hero survives, the marker stays on the unit card
  until the next attack against the Hero.
- **Spell tokens.** When a model has both Caster and Spell Accumulator, NACHTMAHR can overlook
  its tokens when planning whether to boost or interfere with a spell. The actual roll counts them.
- **Illegal end position.** If you end beyond any legal move, for example farther than a Rush
  with Charge selected, the log can ask you to resolve activation rules by hand.
- **Saved games and 0.3.16.** A game saved in 0.3.17 opens in 0.3.16. Features that are new in 0.3.17 do not work there, and some of their state is lost when the game is saved again. A game saved in 0.3.16 continues with the new rules in 0.3.17.
- **Dangerous terrain and Morale.** When your unit loses models to Dangerous terrain on its own move, it takes the Morale Test before the step after a shot or the Dash, not at the end of the activation. A unit that fails gets no Dash. A fix is planned for 0.3.18.
- **Dangerous terrain and the way taken.** When the game moves a model a little at the end of its move, the Dangerous Terrain test still follows the planned way. In 14,507 recorded moves a test was missing five times and rolled for nothing once. A fix is planned for 0.3.18.
- **Difficult terrain and charges.** A charge by NACHTMAHR or an automatic charge of more than 6″ can take its last step into Difficult Terrain. This is rare: none of 1,426 played charges did. A fix is planned for 0.3.18.
- **Auto move that stays put.** An Auto move that ends where it started is logged as “advances”. Rarely it repeats the distances of the move before. A fix is planned for 0.3.18.
- **Spell window after loading.** If you load a save while the spell window is open, the window stays open. Close it before you go on. A fix is planned for 0.3.18.
- **Setting up again.** After you take back a second set-up with Ctrl+Z, Vanguard’s 9″ are still measured from the second spot.
  **Workaround.** Set the unit down once more by hand.
- **Protection Feat on the way back.** A Protection Feat used while charging across Dangerous terrain can also count for the test of the 1″ move back. A fix is planned for 0.3.18.
- **Wrong reason for a refused shot.** When a rule stops your unit from shooting after it moved, for instance a catapult with Cumbersome, the game says the target is out of range. Refusing the shot is right; only the reason shown is wrong. A fix is planned for 0.3.18.
- **Destroyed charge target.** When NACHTMAHR’s own spell destroys the unit it was charging, the log says the charge fell short by an endless distance. Only the sentence is wrong.
- **Regiment movement tray.** When you cancel an activation, the models go back but their movement tray stays where it had walked to. A fix is planned for 0.3.18.
- **Regiments: moving and shooting.** In Age of Fantasy: Regiments a shot can be refused as out of range after you dragged the block, although the target is in range. A joined Hero does not move with its block. 0.3.16 has both faults too. A fix is planned for 0.3.18.
- **Coordinate against the computer.** If you end a unit and hand its activation on while the computer is still acting, one of the computer’s units may act before the unit you chose. Wait until the computer is done.

### Online play

- **A question hidden behind the army import.** As host, if the import window is still open when the other player joins, the question about rules automation appears behind it and catches what you type. Paste your link with **From clipboard**, or close the window and answer the question first. A fix is planned for 0.3.18.
- **Leaving a room.** Leaving deliberately keeps your seat and army. The table waits for you.
- **Disconnecting during a drag.** The two screens can show the model in different places
  until the next move or until you rejoin.
- **Reanimation after a lost link.** If the host’s link drops while the guest is choosing what Reanimation brings back, the choice closes and that Reanimation is lost for the round. Bring the models back by hand: right-click a fallen model on the army tray and choose Revive. A fix is planned for 0.3.18.
- **Regiments after a lost link.** If a guest's link drops while they move a regiment, after the rejoin it stands where the other player last saw it (in our test beside the table) and its figures no longer move as one block. A fix is planned for 0.3.18.
- **Regiments online.** Age of Fantasy: Regiments cannot be played online yet: when you move a regiment, the other player does not see it move. During deployment it stays beside the table there. 0.3.16 has this fault too. A fix is planned for 0.3.18.
- **Loss of a rule.** Each player’s game records lost rules separately. One player can miss
  the message in the battle log.
- **Lost link during NACHTMAHR’s turn.** With two players against NACHTMAHR, if the link drops during NACHTMAHR’s last units of a round, one to three of its units can miss their turn or play only half of it. A fix is planned for 0.3.18.
- **Push during a drag.** A push is undone when the pushed player is dragging that unit at the same moment. A fix is planned for 0.3.18.
- **A click that says “moved back”.** When it is not your turn, a plain click on your own unit says it was moved back. Nothing moved. This also happens with two players at one table. A fix is planned for 0.3.18.
- **Wound question left open.** If you leave wounds unplaced for two minutes, the game places them, but the request stays on your screen and you cannot select anything. Right-click once to close it. A fix is planned for 0.3.18.
- **Question card after a lost link.** After the guest’s own link drops, an open question card can stay although the game has already decided. A fix is planned for 0.3.18.
- **Closing and reopening the game.** A guest who closes and reopens the game while one of their units is acting may move that unit again. A fix is planned for 0.3.18.
- **Attack made again.** When the link drops in the middle of an attack whose first wounds are already on the table, the unit can make that attack again after the rejoin. A fix is planned for 0.3.18.
- **Activation that did not arrive.** When a unit ends its activation in the few seconds before the game notices a lost link, the other table never hears of it and the unit may act again after the rejoin. A fix is planned for 0.3.18.
- **The other player’s battle log.** It words every roll as an attack, so a save that blocks reads as a hit there. The result on the table is right. A fix is planned for 0.3.18.

### 0.3.16 compared with 0.3.15

- In Grimdark Future, **NACHTMAHR** scored about 6 percentage points lower against our test
  opponent than in 0.3.15 (350 games, 95% range −10.7 to −1.9). The gain of about 6 percentage
  points in Age of Fantasy is still uncertain (100 games, 95% range −0.3 to +13.3).

### 0.3.17 compared with 0.3.16

- **Solo play.** With four test armies in Grimdark Future and Age of Fantasy, we played 120 paired
  games against our test opponent with NACHTMAHR in both versions.
  In Grimdark Future and Age of Fantasy, we measured no clear change in **NACHTMAHR**'s strength against 0.3.16: -2.1 percentage points against our test opponent (120 paired games, 95% range -9.5 to +5.3). A change of a few points would not show in a test of this size.
  Armies whose rules changed may play differently.
  Firefight, Skirmish and Regiments were not part of this test.

## By design (not bugs)

- **Automatic or Manual.** On Automatic, players take turns activating one unit at a time.
  The game resolves dice, wounds, morale, terrain effects and special rules for both sides.
  Online, the host keeps turn order and each player rolls on their own tray.
  On Manual, you decide turns, shooting, melee and morale. The table shows ranges,
  coherency, movement and unit state. Terrain affects sight only. The measuring tool
  checks height and solid shapes in both modes. Online, both players agree to Automatic
  and either can return to Manual.
- **Rules you apply by hand.** At the start of an Automatic game, check your army card
  for any rules the game asks you to resolve yourself.
- **Optional moves.** You choose the landing spot for Teleport or Ethereal and the step
  for Hit & Run, including Guerrilla and Harassing. The game checks and applies the move.
  Click inside the ring or skip the jump. The preview turns red where the unit cannot land.
  With Ethereal, choose Later to walk first.
- **Online turns.** On an Automatic table, the host checks whose turn it is.
  If you drag a unit out of turn, it snaps back. The battle log names the rules applied.
- **Solo play.** NACHTMAHR plays at full strength. Tutorial lessons use an easier setting.
  Co-op is still experimental. All game windows are in English.
- **Assisted Move and Attack (Charge / Advance & Shoot / Rush) is off by default.** Switch it on
  under **Settings → Gameplay → Assisted Move and Attack** to add those three engine-executed verbs
  (with a landing preview) to the radial menu in solo after Activate, co-op, hotseat Automatic
  tables and agreed online Automatic rooms; they never appear by default or in Manual online rooms.
  NACHTMAHR's own activations are unaffected.
- **Age of Fantasy: Regiments still plays rules 3.5.1.** Army Forge serves newer books.
  The import warning shows both editions. Saves and online opponents must use matching rules.
- **Age of Fantasy: Regiments — facing stays by hand.** The rules automation resolves dice, wounds
  and the back-row casualties, but not facing: pivots, flank and rear charges and their morale
  penalties are yours to apply (the `F` key shows the arcs).
- **NACHTMAHR’s turns** have been timed on one laptop. On a slower computer, decisions may
  take longer. If play feels slow, please send a diagnostics report as described below.
- **OPR army data is loaded live, not bundled.** Army import calls the **Army Forge API** at
  runtime — you need an internet connection to import, and stats are never redistributed.
- **3D models are delivered on demand.** The first time you use a faction, its models download
  from the asset CDN (cached afterwards). First import of a new faction needs internet and a
  moment to fetch. Generated minis are **base-less** (the app makes the base) and licensed
  **CC-BY-SA**.
- **The biome dresses the table only on Medium and above.** The biome you pick before the match
  sets the ground, light and trees of the table on the Medium, High and Ultra graphics presets;
  Performance, Low and the Compatibility renderer keep the plain battlemap. Display only — line of
  sight and rules are never affected.

## Multiplayer

- **Both players must run the same version.** The version handshake is exact — a host and guest
  on different builds won't connect. The first log line `[Boot] Niemandsland <version> build
  <hash>` tells you exactly which build you're on.
- **Built and validated for 2 players.** 3+ players may work but isn't hardened for this Alpha.
- **Assisted Move and Attack online.** Off by default; when switched on in **Settings → Gameplay**
  in an agreed Automatic room, the player whose turn it is runs the verb on their own machine; only
  that player sees the landing preview, the other player sees the move and rolls their own saves. A
  two-machine test covers Advance & Shoot only.
- **Reconnect after a drop isn't seamless yet.** If a guest loses connection mid-game, the
  cleanest recovery is to rejoin the room. The deep reconnect-sync issues are fixed (no more
  "reconnected but nothing syncs"); fully *graceful* guest reconnect is post-Alpha.
- **Import while a guest is mid-join** was a source of missing/duplicated models — fixed; if you
  ever see it, send a diagnostics report (below).

## Platforms

- **Windows, Linux and macOS** builds ship with every release.
- **macOS is ad-hoc signed but not notarized** (no Apple Developer account): first launch needs
  **right-click → Open**, or the one-time `xattr -dr com.apple.quarantine` fallback — see the
  README's macOS note. The in-browser (web) build is parked (post-Alpha).
- **macOS testing.** Automated checks on macOS confirm that the app loads the rules and plays.
  The app includes the rules for both Apple Silicon and Intel. We have yet to test it in person
  on a Mac. Please report any “Rules core missing” message.
- **Windows: an in-game update from 0.3.12.0 restarts the game once.** The 0.3.12.0 updater
  replaces only `Niemandsland.exe`; on its first start 0.3.13.0 copies the missing rules-core file
  (`nml_core_godot.dll`) from the downloaded update next to the game and restarts once by itself.
  If the game then shows the "Rules core missing" screen, download the newest Windows zip and unzip
  it over your game folder. Updates from 0.3.13.0 onward install every file.
- **Windows: from 0.3.12.0 or older, download the newest zip by hand once.** Since 0.3.15.0 the game
  data ships as `Niemandsland.pck` next to `Niemandsland.exe`, and the in-game updater of 0.3.12.0 and
  older replaces only the executable. Unzip the Windows zip over your game folder; keep
  `Niemandsland.pck` and `nml_core_godot.dll` beside the executable. From 0.3.13.0 on, the in-game
  update installs every file.

## Smaller things to know

- **Walker orientation** on oval bases is decided by the unit **name** containing "Walker" (the
  only signal available at runtime). A walker-type unit named otherwise won't be auto-oriented
  crosswise — tell us the name and we'll extend it.
- **Auto buff-tokens** from special rules use a curated list + a heuristic (auras / buffs /
  `+1`-`-1` / re-rolls). It won't catch every faction's custom rule; missed ones are a one-line map
  addition.
- **Large armies** may pause on first import as the game reads each new model. The game caches
  those models for later use. The length of any pause is unknown.

## Found a bug? Send us a report

- **In-game:** Press **`F12`** to grab a screenshot and bundle it with the anonymised log into a
  zip on your Desktop — attach it when you file the issue. Useful for visual glitches that never
  appear in the log.
- **Start menu:** Use **Help & feedback → Report a problem** to export an anonymised diagnostics bundle (version +
  operating system, graphics card, processor, how NACHTMAHR ran and recent log entries).
  The report omits usernames, player names and room codes.
- **GitHub:** [Open an issue](../../../issues/new/choose) using the Bug report or Feedback template.

That's the fastest way to get something fixed.
