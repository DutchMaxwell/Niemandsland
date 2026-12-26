# Known Issues & Limitations — Alpha

Niemandsland is an **alpha**. See [Project status](../PROJECT_STATUS.md) for what works
and the [roadmap](ROADMAP.md) for what comes next.

## Known in 0.3.17.0-alpha

Throughout this section, including **Online play**, a **0.3.18** mark means we plan to fix that issue in that release.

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
- **Manual dice.** If you leave a gap of less than 1″ between units, the table marks it and shows the distance, but the Battle Log does not mention it.
- **Spotted.** When only a joined Hero survives, the marker stays on the unit card
  until the next attack against the Hero.
- **Spell tokens.** When a model has both Caster and Spell Accumulator, NACHTMAHR can overlook
  its tokens when planning whether to boost or interfere with a spell. The actual roll counts them.
- **Illegal end position.** If you end beyond any legal move, for example farther than a Rush
  with Charge selected, the log can ask you to resolve activation rules by hand.
- **Saved games and 0.3.16.** You can open a 0.3.17 save in 0.3.16. New features will not work there, and saving again can erase some of what those features recorded. If you open a 0.3.16 save in 0.3.17, play continues under the new rules.
- **Dangerous terrain and Morale.** If your unit loses models to Dangerous terrain during its own move, it takes its Morale Test too early. It tests before the step after shooting or the Dash instead of at the end of its activation. If it fails, it loses its Dash. **0.3.18**
- **Dangerous terrain and the path taken.** If the game nudges a model at the end of a move, the Dangerous Terrain test still follows the planned path. In 14,507 recorded moves, the game skipped five tests and rolled one it did not need. **0.3.18**
- **Difficult terrain and charges.** On a charge longer than 6″, NACHTMAHR or Auto move can take the last step into Difficult Terrain. We saw this in none of the 1,426 charges played. **0.3.18**
- **Auto move that stays put.** The battle log says “advances” even when an Auto move ends where it began. On rare occasions it also repeats the distances from the previous move. **0.3.18**
- **Spell window after loading.** If you load a saved game with the spell window open, it stays open. Close it before you continue. **0.3.18**
- **Stand-ins after loading.** If you load a saved game with a unit that has no miniature yet, the game says “Check your connection and reload.” Your save is complete, and the unit still uses its stand-in. You can ignore that advice and keep playing. **0.3.18**
- **Quitting in the first few seconds.** If you choose Quit while the trees are still loading, the game may never close. This can happen just after you open a saved game, during the first board preview in setup or on the start menu with any background except “Urban ruins”. Wait about ten seconds after the table, preview or background appears before quitting. Slower computers may need longer. If the game is stuck, use your system’s task manager to close it. Your saved game is safe. **0.3.18**
- **Lesson 6 with a large interface.** At 1.50x or higher, the lesson card can hide the minus and plus buttons and the points in CASTS. At 2.00x it can also cover half of each button marked minus or plus in WOUNDS. The buttons still work. For this lesson, set “UI Scale” to 1.00x in Settings, then click “Apply” and “Keep”. **0.3.18**
- **Clearing the table during an army import.** Using “Clear Table” while the game is still setting up an army can leave some units behind. Online, either player can clear the table and you may each see different units. Wait for the import to finish, click “Clear Table” again, then import the army again. **0.3.18**
- **Saving before the battle starts.** In guided solo play, save before “Start Deployment” or once round 1 begins. During deployment, CONTINUE keeps the mission but can forget a change of sides. It could forget that change in 0.3.16 too. You may need to roll again and pick roles. To swap the near and far edges, use “Flip Zone Colours” before “Start Deployment”. If you chose the left or right edge, choose it again after “Start Deployment”.
  After CONTINUE, use “Start Deployment” for round 1 Growth markers and Rapid Ambush arrivals.
  “Start Game” skips both, along with any Re-Deployment move you haven’t made yet.
  It gives you the first turn even if NACHTMAHR won the roll-off.
  If NACHTMAHR should have gone first, give it a turn before you move anything.
  Select one of your units, click “Activated” on its card, then click “End activation”.
  Wait for NACHTMAHR to finish its turn, then click “Activated” again on the same unit so you can still use it.
  This won’t bring back the skipped markers, arrivals or Re-Deployment move. **0.3.18**
- **Questions in the map editor.** Clicking a button in “Clear terrain?” or “Load this map?” can also change the map behind the question. If you click “Cancel”, an extra piece or wall may stay on the map. Press Ctrl+Z to remove it. **0.3.18**
- **Saving a map after loading a game.** “Save Terrain Layout” keeps all ground and walls, including those from the saved game. It keeps only the pieces you added after loading. Trees and blockers from the saved game are left out. Save the game to keep the whole map. **0.3.18**
- **Unlocking a figure.** Once you lock a figure with L, you can’t click to select it, so pressing L again does nothing. This also happens in 0.3.16. Drag a box around just that figure and press L. **0.3.18**
- **Pieces and effects after loading.** Copied figures come back as plain pawns, all pieces lose their locks and the trees in copied woods change places. Pinned rulers, blood, oil and fire from the previous table remain. This also happens in 0.3.16. Shift+K clears your pinned rulers. If you host, it clears everyone’s. **0.3.18**
- **Scenery shelf.** Clicking the table won’t place a piece. “Place” uses the last spot the mouse pointed to before you moved it over the shelf. If the mouse never crossed the table, the piece can land beside it, out of view. Move the mouse over the spot you want on the table first, then move it to the shelf and click “Place”. **0.3.18**
- **Setting up again.** If you place a unit twice and undo the second placement with Ctrl+Z, the game still measures Vanguard’s 9″ from the second spot.
  **Workaround.** Set the unit down once more by hand.
- **Protection Feat on the way back.** If you use Protection Feat while charging across Dangerous terrain, it can also count for the Dangerous Terrain test on the 1″ move back. **0.3.18**
- **Wrong reason for a refused shot.** If a rule such as Cumbersome stops a catapult from shooting after it moves, the game says the target is out of range. The game correctly refuses the shot but gives the wrong reason. **0.3.18**
- **Destroyed charge target.** If NACHTMAHR destroys its charge target with a spell, the battle log says the charge fell infinitely short. Only the message is wrong.
- **Dice tray hints.** When you hover over a dice tray button, the hint cites the Grimdark Future core rules. In Firefight, Skirmish, Age of Fantasy and Regiments, only the book’s name is wrong. The rule is correct and your rolls are unaffected. **0.3.18**
- **Regiment movement tray.** When you cancel an activation, the models return to their starting positions but the tray stays at the end of the move. **0.3.18**
- **Regiments: moving and shooting.** In Age of Fantasy: Regiments, after you drag a regiment the game can refuse a shot even though the target is in range. A joined Hero stays behind when you drag the regiment. 0.3.16 has both faults too. **0.3.18**
- **Coordinate against NACHTMAHR.** Answer the Coordinate question before you activate another unit. If you leave it open and choose while NACHTMAHR responds to that activation, one of its units may act before the unit you chose. **0.3.18**

### Online play

- **Loading a game after clicking Ready.** If the host loads a saved game after you click “Ready”, your click still counts. When the other player clicks “Ready”, the battle starts even if one of your units is still on the tray. Click “Cancel Ready” before the host loads the game. **0.3.18**
- **Army import hides a question.** If you host a game and the other player joins while you import an army, the question about rules automation opens behind the import window. Anything you type goes to that question. Use **From clipboard** to paste your link, or close the import window and answer the question first. **0.3.18**
- **Activating the other player’s unit.** With “Rules automation” on, clicking “Activate” on the other player’s unit marks it as activated on both screens and passes the turn. The owner can click the “Activated” chip to remove the mark, but the turn stays with the player who received it. Activate only your own units. **0.3.18**
- **Editing the map together.** Let only one player open the map editor at a time. If you both have it open, closing it can overwrite the other player’s changes. “Clear Table” leaves the editor’s terrain in place, just as it did in 0.3.16. To remove it, use “Clear terrain” in the editor. **0.3.18**
- **Leaving a room.** Leaving deliberately keeps your seat and army. The table waits for you.
- **Disconnecting during a drag.** The two screens can show the model in different places
  until the next move or until you rejoin.
- **Reanimation after a lost connection.** If the host disconnects while the guest chooses which models to bring back, the choice closes and that Reanimation is lost for the round. To bring a model back by hand, right-click it on the army tray and choose Revive. **0.3.18**
- **Regiments after a lost connection.** If a guest disconnects while moving a regiment, it reappears where the other player last saw it when the guest rejoins. In our test that was beside the table. The models no longer move together. **0.3.18**
- **Regiments online.** You cannot play Age of Fantasy: Regiments online yet. The other player cannot see your regiment move. When you deploy it, it stays beside the table on their screen. 0.3.16 has this fault too. **0.3.18**
- **Loss of a rule.** Each player’s game records lost rules separately. One player can miss
  the message in the battle log.
- **Online against NACHTMAHR.** If you play together against NACHTMAHR, the game makes only one of you wait during its activation. The other player can still activate a unit, move or shoot. Both of you should wait for NACHTMAHR to finish its activation. **0.3.18**
- **Lost connection during NACHTMAHR’s turn.** If you play together against NACHTMAHR and lose the connection as it activates its last units of the round, one to three of those units may miss all or part of their activation. **0.3.18**
- **Push during a drag.** If the other player is dragging a unit when you push it, the game undoes the push. **0.3.18**
- **A click that says “moved back”.** If you click your own unit outside your turn, the game says it moved back. The unit stays put. This also happens on a shared table. **0.3.18**
- **Wound question left open.** After two minutes the game places any wounds you left unplaced. The question stays open and blocks selection. Right-click once to close it. **0.3.18**
- **Question card after a lost connection.** If you disconnect as a guest, a question card can stay open even after the game has made the choice for you. **0.3.18**
- **Closing and reopening the game.** If you close and reopen the game as a guest during your unit’s activation, you may be able to move it again. **0.3.18**
- **Attacking twice.** If the connection drops during an attack after the first wounds have been placed, the attacking unit may be able to repeat the attack when you rejoin. **0.3.18**
- **Acting twice.** If your unit finishes acting just before the game detects a lost connection, the other player still sees it as ready to activate. It may act again when you rejoin. **0.3.18**
- **The other player’s battle log.** The other player sees every roll described as an attack. Even a successful save reads as a hit. The result on the table is correct. **0.3.18**

### 0.3.16 compared with 0.3.15

- In Grimdark Future, **NACHTMAHR** scored about 6 percentage points lower against our test
  opponent than in 0.3.15 (350 games, 95% range −10.7 to −1.9). The gain of about 6 percentage
  points in Age of Fantasy is still uncertain (100 games, 95% range −0.3 to +13.3).

### 0.3.17 compared with 0.3.16

- **Solo play.** We tested NACHTMAHR with the same four armies in both versions.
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
- **Age of Fantasy: Regiments still plays rules 3.5.1.** Army Forge lists newer army books.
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
