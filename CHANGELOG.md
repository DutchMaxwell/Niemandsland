# Changelog

All notable changes to Niemandsland, following [Keep a Changelog](https://keepachangelog.com/en/1.1.0/)
style. Versions use a four-part scheme `MAJOR.MINOR.PATCH.BUILD[-prerelease]` matching
`config/version` in `project.godot` (for example `0.3.16.0-alpha`); the `.nml` save format is
versioned separately (`SAVE_VERSION` in `save_manager.gd`). New release entries follow
[`docs/RELEASE_NOTES_TEMPLATE.md`](docs/RELEASE_NOTES_TEMPLATE.md) (capped at player-facing
highlights plus a collapsed PR list and compare link; `.github/workflows/build.yml` publishes the
matching `## [<version>]` section directly as the GitHub Release body). Earlier entries below are
kept as written.

## [Unreleased]

- **Firefight and Skirmish start in the evening sun.** Both games now open in the standard Sunset mood like the other game systems. Night remains a mood you can pick, and a saved choice still wins.
- **Choose what Parry blocks.** When Parry can cancel only some melee hits, the defender picks which hits to block; closing the card keeps the suggested hits.

## [0.3.17.0-alpha] — 2026-12-26

- **Firefight and Skirmish.** Automatic now handles all the army rules in both games. When a rule lets you pick between targets, the game asks you. See the known issues below for the choices and effects that still have limits.
- The downloadable game once again applies army rules that 0.3.16 skipped, including extra movement from **Bounding Aura** and attacks on arrival from reserve with **Surprise Attack**.
- **Second Wind** clears Fatigue and gives your unit another full activation. It can move, shoot, charge or cast again.
- If your army has **Re-Deployment**, reposition up to two units after both armies deploy. This works against NACHTMAHR, on a shared Automatic table and online.
- On a shared table or online, **Delayed Action** adds **Pass** to the unit menu on Automatic. Use it when your opponent has more units left to activate than you do. After your unit acts, **Coordinate** lets you choose which friendly unit goes next.
- **Wait for NACHTMAHR to finish.** You used to be able to shoot, charge or cast while NACHTMAHR’s dice were still rolling. Both attacks could use the same dice, one attack could disappear or a destroyed unit could still shoot. This also happens in 0.3.16. The game now asks you to wait. (#5851)

### Download

| OS | File | Notes |
|---|---|---|
| Windows (x64) | `Niemandsland-windows.zip` | Extract the full archive and run `Niemandsland.exe`. |
| Linux (x64) | `Niemandsland-linux.zip` | Extract the full archive and run `Niemandsland.x86_64`. Requires glibc 2.35 or later. |
| macOS (Apple Silicon and Intel) | `Niemandsland-macos.zip` | Extract the archive and open `Niemandsland.app`. |

### What you need

- A graphics card that supports Vulkan for Godot 4.6's Forward+ renderer.
- Each download includes the rules engine. You don't need to install Godot separately.
- You can play offline. Connect to import Army Forge lists, download miniatures on demand or play online through the relay.

### Highlights

- **Pick your target.** Save Takedown Shot or Takedown Strike for later, or use it now and pick the model to hit.
- **Share an aura.** Before deployment, give up to two allies in Firefight or Skirmish a benefit such as Ambush.
- **Spring the ambush.** Charge straight after placing your unit. Cancel the activation and the unit stays where it arrived.
- **Follow NACHTMAHR’s rolls.** Check the battle log to see where it places objectives and how it chooses its next unit.
- **Rulebooks.** Grimdark Future, Age of Fantasy, Firefight and Skirmish use the newer rules. Regiments still uses the earlier edition.

### Known issues

See [known issues and workarounds](https://github.com/DutchMaxwell/Niemandsland/blob/v0.3.17.0-alpha/docs/KNOWN_ISSUES.md).

<details>
<summary>Full list of changes in 0.3.17</summary>

[Full diff](https://github.com/DutchMaxwell/Niemandsland/compare/v0.3.16.0-alpha...v0.3.17.0-alpha)

#### Added

- Before deployment in Firefight or Skirmish with automatic rules, choose up to two other friendly units for each eligible aura. The bearer's unit benefits automatically. You can change your choices or leave slots empty. NACHTMAHR still picks for its own army. (#5425)
- In Firefight, choose up to two other friendly units for each Banner or Musician. NACHTMAHR chooses the two nearest living units. A Banner gives +1 to morale tests from shooting or melee. A Musician adds 1″ to movement. Each bonus counts once and lasts until the last bearer helping that unit dies. (#5577)
- In solo play and on local or online Automatic tables, armies with Re-Deployment can each move up to two units after both armies deploy. If both armies have the rule, take turns moving one unit at a time. The side that activates next goes first. You can pass to finish. Online, each player answers on their own screen. The battle log shows NACHTMAHR’s moves. (#5531, #5582, #5587)
- With Vanguard, Union Assault, Fanatic or Drakesworn, drag the unit beyond your deployment zone. Stay within 9″ of its last position inside and more than 9″ from enemies without the rule. The ring stays centred on the model’s starting spot and turns green only when the whole unit fits. (#5525, #5532, #5538)
- For Teleport or Ethereal, click inside the ring or skip the jump. The formation turns red where it cannot land. With Ethereal, choose Later to walk first. You see the cost of the jump and a warning if you walk too far. (#5518)
- In solo play and on local or online Automatic tables, choose Second Wind from an activated unit’s menu on your turn. Once per game, the unit clears Fatigue and takes another full activation. It rerolls any extra movement and can move, shoot, charge or cast again. (#5516, #5549, #5550, #5556)
- Each army counts its Second Wind uses separately. The round limit is one third of the units in that army that started with the rule, rounded up. If you have a use left at round end, pick a unit or choose “Not this round”. Online, each player answers on their own screen. (#5516, #5540, #5549)
- On Automatic, choose “Use now” or “Keep for later” for a once-per-game attack or protection. Closing the question saves the ability. If nobody answers in time, the log says which unit kept it. (#5589, #5615, #5618)
- Precision Feat gives +1 to hit and Piercing Feat gives AP(+1). Decide once for the whole attack, even if you split fire or use several weapons. Only models with the rule get the bonus. You also choose when striking back. (#5597, #5618)
- Save Takedown Shot or Takedown Strike for later or pick a model to hit now. You can single out a joined Hero even in melee or aim at the Hero and pick a trooper. With only one target there is no extra question. Solo replays keep your pick. NACHTMAHR makes its own choice. (#5626, #5317, #5342, #5413, #5412, #5418, #5764)
- You choose whether to use a Hero’s Quality for morale before you roll. The game now asks even after a spell or a nearby Blast and remembers your answer for the rest of the battle. (#5672)
- After a failed Morale test, No Retreat shows how many extra wounds to place and lets you choose who takes them, including after shooting, Mind Control or dangerous terrain. (#5672, #5483)
- If most living models have Protection Feat, you can use it once per game to ignore wounds on 5+ after all other defences. You keep it if nothing gets through. This covers shooting, melee, spells, backfires, Hazardous weapons, dangerous terrain, nearby Blasts, Breath Attack, Storm Attack, Surprise Attack, Crossing Attack, Crossing Strike, Retreating Strike, Retaliate, Deathstrike and Self-Destruct. (#5605, #5618, #5640, #5641, #5649, #5663, #5666)
- When more targets qualify than you can pick, choose which model to heal with Mend or which enemy to hit with Crossing Attack, Crossing Strike or Strafing. The card shows the wounds each model has left. With no choice to make, the game goes ahead. (#5733)
- In Grimdark Future, Age of Fantasy and Regiments, choose a target for Fatigue Debuff before anyone rolls. Only that unit tests Morale. A single target needs no question. (#5759)
- You choose which friendly units get a Buff and which enemies get a Debuff when there are more targets than you can pick. Close the card to let the game choose. The battle log says who made the choice. (#5680)
- You can pick a unit for a Buff, Debuff or Tag even if only its joined Hero is visible and in range. Extended Buff Range counts the Hero at either end of the last stretch. The log names the rule when another unit passes the bonus on. (#5687, #5753)
- Outside Regiments, Speed Debuff cuts a lone model’s Advance by 2″ or its Rush or Charge by 4″. Holding still keeps the penalty, even with a Hit & Run step after shooting. See the [limits on timing and groups](https://github.com/DutchMaxwell/Niemandsland/blob/v0.3.17.0-alpha/docs/KNOWN_ISSUES.md). (#5699)
- The Speed Debuff card skips groups of several models without a joined Hero. You still cannot pick one model out of a group. (#5680)
- When attacking a marked enemy, choose whether to spend a Precision Tag or Piercing Tag marker or save it for later. (#5608)
- At activation, choose whether to risk Reckless Piercing. On a 1, enemies get AP(+1) against your unit this round. On a 2+, your unit gets AP(+1) this round. (#5621)
- You and NACHTMAHR can borrow even part of a spell’s cost from another friendly Spell Accumulator within 12″ unless it is Shaken. The card separates up to six casting tokens from those available to lend. The log names each unit that helps or interferes. (#5596, #5611, #5617, #5634, #5647, #5625)
- If the Caster falls, a surviving Spell Accumulator keeps collecting and lending tokens. If the accumulator falls, the Caster can still cast but cannot lend. Each supply now follows its own bearers when they fall or return, even after a save. (#5796)
- If the game asks you to resolve wounds by hand, you can add or remove wounds on a unit controlled by NACHTMAHR. In an online game both players see which unit needs attention. (#5616, #5623)
- When unit names are too long to fit side by side, each choice gets its own row. You can scroll through long lists and still see the button to leave. (#5561)
- On a shared or online Automatic table, a unit with Ambush Re-Deployment on every model can withdraw once per game at the end of its activation. The offer closes at round end. From next round, place it by Ambush with its joined Heroes. Units you leave on the tray stay in reserve. (#5512, #5541, #5554)
- Coordinate now works on local and online two-player Automatic tables. Pick a friendly unit to act immediately after yours. It cannot use Coordinate to pick a third unit. Decline to give your opponent the turn. (#5524)
- In local and online games with two players on Automatic, you can use Delayed Action if your opponent has more units left to activate. Each eligible unit can pass once per round and still act later. Passengers aboard transports count on both sides. (#5523)
- In Grimdark Future and Age of Fantasy, you can choose your Versatile Attack bonus even if only the joined Hero has Versatile Expert or Versatile Warrior. The card shows the first living bearer’s weapon and Quality. (#5754)
- With Watchborn or Vinci Tech, choose +1 to hit or AP(+1) once per activation for the whole joined unit. The choice holds when you split fire or charge. Each bearer checks its own target for the bonus. (#5756)
- When you charge with Versatile Attack, choose +1 armour piercing or +1 to hit before rolling your melee dice. (#5528)
- When you defend against a charge, Hit & Run, Hit & Run Fighter, Guerrilla or Harassing lets you move after melee, even if you destroy the charger. A Shaken unit stays put. (#5714)
- The game shows how far you can move. Drag the unit and press Enter to confirm or Esc to save the move for later in the round. Online, the other player waits for your decision. (#5714)
- If you also have Retreating Strike, you move once. End within 3″ of an enemy to strike. If several enemies are in reach, choose which one to strike. (#5537, #5714)
- A charger can also choose its Retreating Strike target after pulling back, even with automatic placement. Winning units can strike after consolidating too. (#5555)
- With Versatile Defense, choose +1 Defense or give the attacker −1 to hit before each attack. One choice covers the whole volley or melee attack, including Impact and Heavy Impact on a charge. Press Esc to accept the suggested option. (#5530)
- Choose whom to mark with Precision Tag or Piercing Tag. Stack the markers on one enemy or spread them out, one each. For the once-per-game Precision Tag, pick visible enemies within 24″ or choose Automatic to let the game decide. (#5415, #5727)
- You choose where to place 16 more Marks before attacking. You can mark an enemy even if you attack someone else. Giving it the same Mark again leaves it with one copy. (#5724)
- You choose which friendly unit benefits from Great Banner or Great Musician. (#5724)
- Precision Fighting gives +1 to hit in melee only. Precision Shooting gives +1 to hit when shooting only. (#5724)
- With the Indirect Mark, another friendly unit can shoot the marked enemy even when it cannot see it. (#5724)
- Unstoppable works against the marked enemy in melee as well as when shooting. (#5724)
- Before attacking, choose which enemies to mark with Piercing Shooting Mark or Unpredictable Fighter Mark. You can mark an enemy for another friendly unit to attack. An unused Mark stays on the target after your attack. (#5705)
- When NACHTMAHR places either Mark or you leave the choice to the game, it favours enemies the unit attacks. If you split fire and the first target is out of reach, the game checks the next one. (#5716)
- With Piercing Spotter or Precision Spotter, choose between eligible enemies before rolling. If you have already used Spot, Precision Spotter skips the question. (#5738)
- The first time you activate a unit with Surprise Attack, choose which visible enemy in range takes Surprise Attack before you roll. You used to hit the largest unit automatically. (#5743)
- When the game asks for a Piercing Tag, Precision Target, Precision Tag or Speed Debuff target, the log says whether you chose the target or left it to the game. (#5755)
- Choose which enemies get a Piercing Target token. Each gets one. When every eligible enemy gets a token, the game skips the question. (#5727)
- A unit that gains Versatile Warrior from another unit gets the bonus against the closest target. (#5727)
- With Precision Target, choose which enemies to mark for +1 to hit. Two units marking the same enemy give +2. (#5544)
- When Mind Control offers more targets than you can take, pick before the Morale tests. Choose one enemy in Grimdark Future, Age of Fantasy or Regiments, or up to three in Firefight or Skirmish. (#5745, #5393)
- An enemy that Mind Control already moved this round can still fail the test and become Shaken. You cannot move it a second time. (#5745)
- Online, drag the enemy a push or Mind Control lets you move. You can drag a joined Hero to move the whole unit when a spell allows it. Other enemies stay locked. If a group move is refused, cancelling puts everyone back. (#5693)
- When an enemy fails its morale test against Mind Control, Deep Hypnosis or Seductive Invocation, drag it up to 6″ in a straight line. Joined Heroes go with it. If the destination is blocked, try again without repeating the test. Press Esc to leave the unit Shaken in place. (#5419)
- Pitched Battle, Capture & Hold, Relic Hunt and Ambush set up objectives automatically on tables without markers. Existing markers stay put. (#5357)
- Fantasy tables now have thorn fields, desert sinkholes and tundra stone circles for Dangerous Terrain. (#5344)
- The battle log names any units NACHTMAHR had to deploy without enough room. (#5340)
- NACHTMAHR rolls for one of six areas for each of its objectives. The log shows the roll and any adjustment needed to find a legal spot. (#5349)
- In The Raid, The Rescue and Last Stand, NACHTMAHR defender places the objective within 12″ of the centre. Human defenders keep the centre spot. (#5366)
- In The Raid, the first half of the defending army deploys within 12″ of the objective, even when it lies off centre. (#5366)
- In VIP Escort, NACHTMAHR as defender rolls for one of six stretches within 6″ of any table edge. The log shows where the VIP starts. Human defenders still click a spot. (#5384)
- In VIP Escort, the VIP heads for the opposite edge, even if that means crossing the long way. (#5384)
- When NACHTMAHR plays both armies, the defender uses the same placement rules for VIP Escort, The Raid, The Rescue, Last Stand and Smash & Grab as it does against you. (#5401, #5470)

#### Changed

- New games use the updated rules. Older recordings replay with the rules in effect when you played. (#5479)
- In Age of Fantasy: Regiments, NACHTMAHR compares where different moves would leave the armies on the table. The other four games keep their usual opponent. (#5441)
- In Regiments, the layout editor recommends at least 15 terrain pieces, up from 10. Generated layouts aim for the same minimum. (#5428)
- With automatic rules, regiments keep their army book formation. Six models stand three abreast and ten stand five abreast. You can still change the width with B or the unit menu in the sandbox. (#5462)
- The unit menu now says “Undo activation” for a unit that has already acted. This removes its activation mark without spending Second Wind. (#5516)
- The game remembers up to 50 table previews between sessions. Reopening a saved layout shows its preview without drawing it again. The oldest previews make room for new ones. (#5427)
- On ruined town tables, roofs and streets are clearer without the grassland fog. The town keeps its own street mist and smoke. (#5327)
- On fantasy tables, blocking terrain on the grid now has stonework to match the landscape. You can still stand on top, and sight lines stay the same. (#5498)
- Dash and Dash Aura give Custodian Brothers an optional move at the end of an activation, once per round. Press End to roll D3+1″, drag up to that distance and press End again. You cannot cancel after the roll. Immobile units and units that began the activation Shaken cannot Dash. (#5394, #5408)
- NACHTMAHR rolls for one of three sections along its deployment edge, then for a unit there. If the section is empty, the choice passes clockwise. The log shows the roll and where NACHTMAHR found a unit. (#5359, #5364, #5370)
- NACHTMAHR leaves Shaken units until last. Units with Counter no longer have to wait. (#5359, #5364)
- The defender places every objective in Smash & Grab. As defender, NACHTMAHR rolls separately for each marker. (#5383)
- The quick start shows the controls and how to open a first table. (#5305)
- The community guide explains how to report incidents confidentially by email. (#5378)

#### Fixed

- Clicking CONTINUE before the forest behind the start menu was ready could freeze the loading screen at 1 %. This didn’t happen with “Urban ruins”, which has no forest. The game could also close without warning if you left the menu or changed backgrounds while the forest was loading. The same could happen when the game prepared trees in several places at once while loading a table. All three problems also occurred in 0.3.16 and are now fixed. (#5857)
- The game could also close by itself, without a message, a few seconds after the start. This happened very rarely, when it prepared several trees at once. (#5859)

The downloadable version of 0.3.16 skipped some rules and left others out of its estimates. Both problems are fixed. (#5576)

| Rule or family | What now works | For whom |
| --- | --- | --- |
| Aura choices | Before deployment in Firefight and Skirmish, you can choose friendly units to receive an aura. NACHTMAHR picks for its own army. | You and NACHTMAHR |
| Ravage Aura | Units receiving the aura get the full Ravage(+1) bonus. | You and NACHTMAHR |
| Drakesworn, Fanatic, Union Assault | The unit can make its Vanguard move after deployment. | You and NACHTMAHR |
| Ambushing Piercing Shot, Infiltrate Aura, Infiltrating Precision Strike, Surprise Attack | The unit can start in Ambush reserve. For Infiltrate Aura, this fix applies to Firefight. | You and NACHTMAHR |
| Infiltrate Aura, Infiltrating Precision Strike, Surprise Attack | The arrival rings and warnings now show a 3″ minimum distance from enemies instead of 9″. NACHTMAHR uses the same limit. | You and NACHTMAHR |
| Extra movement on activation | The unit rolls for extra movement when it activates. You see the extra reach on the table. NACHTMAHR accounts for it when planning. | You and NACHTMAHR |
| Dash | Once per round, the unit can roll for an extra move at the end of its activation. | You and NACHTMAHR |
| Ethereal | The unit can teleport. | You and NACHTMAHR |
| Charge penalties | When planning a charge against a protected unit, NACHTMAHR accounts for the shorter charge range. | NACHTMAHR only |
| Shooting range bonuses | Range estimates based on the unit alone include its extra shooting range. | You and NACHTMAHR |
| Defense and morale | You see the effects of protection and morale bonuses in the target preview. NACHTMAHR counts them when choosing a target. | You and NACHTMAHR |
| Artillery | When estimating hits for or against Artillery, the target preview and NACHTMAHR now check the distance and whether the gun took a Hold action. | You and NACHTMAHR |

<details>
<summary>Which rules are in each group?</summary>

**Aura choices**

- **Skirmish** · Ambush Aura, Enhanced Bestial Aura, Enhanced Buccaneer Aura, Enhanced Crazed Aura, Enhanced Destroyer Aura, Enhanced Empyrean Spirit Aura, Enhanced Exotic Gear Aura, Enhanced Gloom-Mist Aura, Enhanced Lucky Aura, Enhanced Ossified Aura, Enhanced Raider Aura, Enhanced Royal Legion Aura, Enhanced Royal Warrior Aura, Enhanced Savage Aura, Enhanced Tenacious Aura, Enhanced Vale Oath Aura, Enhanced Vinci Tech Aura, Enhanced Warden Aura, Enhanced Wave-Step Aura, Enhanced Wild Veil Aura, Melee Slayer Aura, Steadfast Aura, Unpredictable Fighter Aura, Versatile Warrior Aura
- **Firefight, Skirmish** · Bravery Aura, Counter in Melee Aura, Courage Aura, Enhanced Changebound Aura, Enhanced Ferocious Aura, Enhanced Guardian Aura, Enhanced Harassing Aura, Enhanced Havocbound Aura, Enhanced Highborn Aura, Enhanced Lustbound Aura, Enhanced Mischievous Aura, Enhanced Plaguebound Aura, Enhanced Runner Aura, Enhanced Scurry Aura, Enhanced Shadowborn Aura, Enhanced Sturdy Aura, Enhanced Warbound Aura, Fortified Aura, Grounded Defense Aura, Guardian Boost Aura, Harassing Boost Aura, Increased Shooting Range Aura, Melee Shrouding Aura, Piercing Assault Aura, Piercing Charge Aura, Piercing Hunter Aura, Piercing Marksman Aura, Precision Fighter Aura, Ranged Shrouding Aura, Ranged Slayer Aura, Rapid Advance Aura, Rapid Charge Aura, Rapid Rush Aura, Ravage Aura, Runner Boost Aura, Shred in Melee Aura, Shred when Shooting Aura, Speed Feat Aura, Spell Resistance Aura, Sturdy Boost Aura
- **Firefight** · Enhanced Badlands Hunter Aura, Enhanced Ballistic Vest Aura, Enhanced Berserker Aura, Enhanced Bloodborn Aura, Enhanced Clan Warrior Aura, Enhanced Cyber-Eyes Aura, Enhanced Darkborn Aura, Enhanced Devout Aura, Enhanced Guerrilla Aura, Enhanced Hive Bond Aura, Enhanced Hold the Line Aura, Enhanced Infected Aura, Enhanced Knightborn Aura, Enhanced Machine-Fog Aura, Enhanced Psychotic Aura, Enhanced Rapid Blink Aura, Enhanced Safety Gear Aura, Enhanced Scrapper Aura, Enhanced Shadow Operative Aura, Enhanced Targeting Visor Aura, Enhanced Watchborn Aura, Enhanced Wolfborn Aura, Ignores Cover Aura, Ignores Cover when Shooting Aura, Predator Aura, Regeneration Aura

**Extra movement on activation**

- **Firefight, Skirmish** · Bounding Aura
- **Grimdark Future, Firefight** · Enhanced Rapid Blink, Enhanced Wolfborn, Rapid Blink, Wolfborn
- **Age of Fantasy, Skirmish** · Enhanced Wave-Step
- **Grimdark Future, Firefight, Age of Fantasy, Skirmish** · Nimble
- **Firefight** · Rapid Blink Boost
- **Age of Fantasy, Skirmish, Regiments** · Wave-Step
- **Skirmish, Regiments** · Wave-Step Boost

**Charge penalties**

- **Grimdark Future, Firefight** · Darkborn, Enhanced Darkborn
- **Firefight** · Enhanced Shadow Operative, Shadow Operative, Shadow Operative Boost
- **Grimdark Future, Firefight, Age of Fantasy, Skirmish** · Enhanced Shadowborn, Enhanced Shrouded, Melee Shrouding, Shrouded
- **Age of Fantasy, Skirmish** · Enhanced Wild Veil
- **Firefight, Skirmish** · Melee Shrouding Aura
- **Grimdark Future, Firefight, Age of Fantasy, Skirmish, Regiments** · Shadowborn
- **Skirmish, Regiments** · Shadowborn Boost, Wild Veil Boost
- **Age of Fantasy, Skirmish, Regiments** · Wild Veil

**Shooting range bonuses**

- **Grimdark Future, Firefight, Age of Fantasy, Skirmish** · Enhanced Lustbound, Enhanced Lustbound Aura, Extra Reach, Increased Shooting Range
- **Age of Fantasy, Skirmish** · Enhanced Royal Legion, Enhanced Royal Legion Aura
- **Grimdark Future, Age of Fantasy** · Highborn, Reach Hunt
- **Grimdark Future, Firefight, Age of Fantasy, Skirmish, Regiments** · Increased Shooting Range Aura
- **Firefight, Skirmish, Regiments** · Lustbound, Lustbound Boost
- **Age of Fantasy, Skirmish, Regiments** · Royal Legion
- **Skirmish, Regiments** · Royal Legion Boost, Royal Legion Boost Aura

**Defense and morale**

- **Grimdark Future, Age of Fantasy** · Aircraft, Bravery, Courageous, Reinforced
- **Age of Fantasy, Skirmish, Regiments** · Angelic Blessing, Cursed Undead, Grounded Protection, Ossified, Warden
- **Skirmish, Regiments** · Angelic Blessing Boost, Cursed Undead Boost, Ossified Boost, Warden Boost
- **Firefight** · Ballistic Vest, Ballistic Vest Boost, Enhanced Ballistic Vest, Hive Bond Boost, Self-Repair Boost
- **Firefight, Skirmish** · Battle-Hardened, Fortified Aura, Guardian Boost, Guardian Boost Aura
- **Grimdark Future, Firefight, Age of Fantasy, Skirmish** · Brace, Bravery Aura, Dodge, Enhanced Hold the Line, Enhanced Plaguebound, Enhanced Valiant, Enhanced Warding, Valiant, Warding
- **Grimdark Future, Age of Fantasy, Skirmish** · Brace in Melee
- **Grimdark Future, Firefight, Age of Fantasy, Skirmish, Regiments** · Courage Aura, Hold the Line, Plaguebound, Protected, Protection Feat, Regeneration Aura
- **Age of Fantasy, Skirmish** · Enhanced Angelic Blessing, Enhanced Cursed Undead, Enhanced Ossified, Enhanced Warden
- **Grimdark Future, Firefight, Skirmish** · Enhanced Guardian, Guardian
- **Grimdark Future, Firefight** · Enhanced Hive Bond, Enhanced Knightborn, Enhanced Self-Repair, Hive Bond, Knightborn, Primeborn
- **Firefight, Skirmish, Regiments** · Hold the Line Boost, Plaguebound Boost
- **Firefight, Regiments** · Regeneration Buff

</details>

- Online, if the guest’s last unit has a joined Hero, the round now ends and scores objectives without the guest having to press Next Round. (#5574)
- Online, a joined Hero now activates with its unit on both tables. This also stops the false warning that the tables disagreed after the unit acted. (#5574)

In 0.3.16, these rules could do nothing for your army even though they worked in other army books.

| Game | Army book | Rule | What now works |
| --- | --- | --- | --- |
| Firefight | Badland Nomads | Disintegrate | This weapon ignores Regeneration and gains +2 AP if most models in the target unit have Tough(9) or higher. (#5570) |
| Firefight | Badland Nomads | Vengeance | The enemy that destroys your unit gains Vengeance markers. Your units get +1 to hit it per marker. (#5570) |
| Firefight | Berserker Clans | Instinctive | If you can shoot or charge when you activate, you must attack the closest eligible enemy and get +1 to hit. (#5570) |
| Firefight | City Runners | Precision Tag | Once per game, mark visible enemies within 24″. A friendly unit can spend a marker for +1 to hit. (#5570) |
| Firefight | Security Forces | Vanguard | After deploying this model, you can place it again fully within 9″ of its starting position. (#5570) |
| Firefight | Shortling Federations | Destructive | Hits gain +1 AP against units above half strength. For a single model, use its remaining Tough value. (#5570) |
| Skirmish | Furious Tribes | Instinctive | If you can shoot or charge when you activate, you must attack the closest eligible enemy and get +1 to hit. (#5571) |
| Skirmish | Hired Guards | Vanguard | After deploying this model, you can place it again fully within 9″ of its starting position. (#5571) |
| Skirmish | Human Empire | Good Fighter | Zashya hits on 4+ in melee, even without charging. Shooting stays at 5+. (#5578) |
| Skirmish | Outskirt Raiders | Vengeance | The enemy that destroys your unit gains Vengeance markers. Your units get +1 to hit it per marker. (#5571) |
| Skirmish | Trade Federations | Reinforcement | You can withdraw a Shaken unit and bring a fresh copy back at the start of the next round. (#5571) |
| Skirmish | Treasure Hunters | Precision Spotter | On a 4+, mark a visible enemy within 30″. Friendly attacks gain +1 to hit per marker spent. (#5571) |
| Age of Fantasy | Saurians | Regeneration Aura | Equipment with this aura lets the bearer and its unit ignore wounds on 5+. (#5572) |
| Age of Fantasy | Vampiric Undead | Fearless Aura | Equipment with this aura gives the bearer and its unit Fearless. (#5572) |
| Grimdark Future | High Elf Fleets | Shred when Shooting Aura | Equipment with this aura gives the bearer and its unit Shred when shooting. (#5573) |

**Heroes, equipment and the last surviving model**

- A joined Hero now shares Precision Shooter, Rapid Charge, Increased Shooting Range and Thrust in Melee auras with the unit until the Hero falls. (#5751)
- Repel Ambushers keeps arrivals more than 12″ from every model in the joined unit. The distance returns to 9″ when the last bearer falls. (#5757)
- Wounds on a joined Hero now count for Retaliate and the Hero’s death counts for Deathstrike. The attacker saves against the combined hits once per reaction. (#5758)
- A Hero left alone can take its own second activation from Inquisitorial Agent or Martial Prowess unless it already used it. (#5760)
- On a second activation, a joined Hero clears Fatigue and starts fresh for shooting, Reanimation and movement rolls such as Bounding, Wolfborn or Rapid Blink. The first activation’s movement marks stay on the table. (#5768)
- When the game chooses casualties, it now spares the last bearer of an item aura, such as a banner or a medic, until it has to remove that model. (#5761)
- In the round it arrives from reserve, only the joined Hero gets its own bonuses of AP(+1) from Ambushing Piercing Shot or +1 to hit in melee from Infiltrating Precision Strike. (#5762)
- After a Rush, only models with Quick Shot can fire. Neither a joined Hero nor its unit can lend the rule to the other, even after the last trooper falls. (#5763)
- A lone surviving Hero now defends with its own Defense and uses its own Retaliate, Deathstrike, Self-Destruct and Fear. It can continue an Impact charge with Heavy Impact and melee strikes, tests Morale after dangerous terrain and keeps Extended Buff Range only if it has the rule itself. (#5766)
- Use the joined Hero’s card or menu to start, end or cancel the unit’s activation, mark it Activated, choose Place for me, board, move, shoot or fight. The controls keep working if the last trooper falls mid-activation. Marking Shaken or Fatigued by hand updates both cards. (#5771, #5781)
- A spell aimed at a unit whose last trooper fell reaches the surviving Hero. A spell that backfires no longer ends the surviving Hero’s activation early. (#5781)
- Wounds left over from Impact, Deathstrike, Self-Destruct or Retaliate now reach the surviving Hero. The log names the Hero who takes them. (#5775)
- Losing the last bearer of an item or aura removes its benefit immediately, including Caster, Fear, Spotter and Tag, even during a volley, before a Fearless test or before striking back. The log names the loss. Another bearer, the unit’s own rule or a spell can keep the benefit. Boarding preserves it and bringing the bearer back restores it. (#5776, #5789, #5795)
- Markers from Precision Spotter, Precision Tag, Piercing Spotter, Piercing Tag and Piercing Target, as well as Spotted, follow the last surviving Hero in attacks. The choice names the Hero and the markers return to the unit after Reanimation. (#5777)
- Buying equipment for half a Combined unit no longer gives it to both halves. Only the models that bought it get the extra Tough or weapons. (#5787)
- Only living bearers contribute Impact or Heavy Impact from an item. Vengeance counts each starting bearer, even one who has fallen. (#5790)
- Range and sight for Tags, Spotters, Buffs, Debuffs, Mend, Spell Drain, Spell Conduit, Spell Accumulator and Ambush Beacon now start at living bearers. Mend only offers patients they can reach. The caster’s unit no longer blocks its own conduit. A nearby Hero cannot put another model’s target within half range for Pierce or Smash. (#5772, #5797)
- When only the Hero survives, the game offers the Hero’s own Bounding, Dash, Teleport and Ethereal moves. The Hero uses its own recovery roll, Musician bonus, Instinctive target, Ambush Re-Deployment, Indirect weapons and Unwieldy strike order. (#5802, #5804, #5805)
- NACHTMAHR now uses the surviving Hero’s Tough and Defense when choosing targets. (#5802, #5804, #5805)
- A lone surviving Hero now spends its own one-use bonuses and uses its own Reanimation, Reckless Piercing and Self-Destruct. While Fatigued, the Hero rolls no Impact dice. (#5824, #5828, #5829)

**Choosing targets and taking casualties**

- In Grimdark Future and Age of Fantasy, a lone surviving Hero casts, receives blessings and faces enemy spells using its own position for range and sight. You and Auto can also target the Hero with Surprise Attack or an attack made by crossing it. (#5720, #5730)
- When activated, the surviving Hero can still use rules such as Mend, Surprise Attack and Mind Control before attacking. (#5720)
- Mind Control can target that last Hero. Use the Hero’s own Quality for the Morale test. (#5736)
- A surviving Hero spends a one-use movement penalty on the next move. This includes effects that make the move count as crossing Difficult or Dangerous Terrain. (#5736)
- Surprise Attack, Breath Attack, Storm Attack, Crossing Strike, Retreating Strike and Precision abilities can find a surviving Hero. Reposition Artillery can find a friendly survivor too. (#5746)
- Hit & Run, Dash, consolidation away from objectives and Instinctive count a surviving Hero when checking the nearest enemy. (#5746)
- NACHTMAHR now sees a lone surviving Hero when choosing targets, planning moves, weighing danger, taking objectives, turning Aircraft, stepping aside, passing on abilities or dealing with passengers from a wrecked transport. (#5746, #5778)
- A Hero left alone can give or receive a Coordinate hand-off. A Hero waiting with a unit in reserve cannot receive one. (#5730)
- When you split fire, you can pick a surviving Hero as the second target. A Hero still fighting alongside your first target counts as part of it. (#5730)
- A Hero left alone still takes the unit’s end-of-activation morale test when required. (#5730)
- A spell that singles out a model affects only the model you pick, even when you pick a Hero who joined a unit. (#5613)
- Takedown Shot and Takedown Strike give two extra attacks at Quality 2+ in Firefight and Skirmish and one in Grimdark Future and Age of Fantasy. Upgrades and equipment count. If a model has several copies, use the highest rating once. (#5594)
- When you split fire, you can pick a Takedown model in each target unit. The game uses that model’s Defense and gives it the wounds. (#5635)
- When you assign wounds, the card closes as soon as the last model falls. If you fail ten saves with eight wounds left, you no longer have to find somewhere to put the last two. (#5729)
- Clicking a target for Hold, Advance or split fire now works even when a rule such as Reckless Piercing, Spell Drain, Mind Control, Fatigue Debuff, Mend or Spotter still needs a roll or a choice. In Firefight and Skirmish the preview uses the landing spot after a jump. (#5784)
- If there are no attack dice to roll, you keep markers, one-use bonuses, Limited weapons and Precision or Piercing Feat. An extra shot cannot fire a spent Limited weapon again. Melee weapons out of reach stay unused. Impact still counts when it rolls dice or deals wounds. (#5786)
- When you split fire, you can spend markers separately for each target. Defenders can assign spare Blast hits, choose casualties and decide whether to test morale on a Hero’s Quality for each affected unit. (#5644)
- A bonus or penalty that lasts for one volley applies to every part of a split volley. This includes changes to range, armour piercing and hit rolls, and shooting rules granted by spells. (#5629)
- In Firefight and Skirmish, if a Blast hits a nearby unit in shooting or melee, that unit’s owner chooses the casualties. (#5642, #5657)
- In Firefight and Skirmish, you now place spare Blast hits from spells, charges and strikes back too. If three hits land on two of your units, each takes one and you choose who takes the third. (#5679)
- Each Blast weapon gets its own choice. Choosing Automatic for one weapon leaves you free to place the next weapon’s spare hits. (#5679)
- A nearby unit hit by a Blast gets its Versatile Defense bonus and keeps its choice for a later attack aimed at it. (#5679)
- Crossing Strike checks the path of each weapon bearer, including a joined Hero. Pick once among the enemies crossed. Only bearers who crossed that target fire. (#5770)
- For Crossing Strike and Strafing, crossing a joined Hero’s base counts as crossing its unit, even outside an activation. Crossing both hits the unit only once. The target list names a Hero left alone. (#5793)
- Crossing Strike shares Blast hits with nearby enemies in Firefight and Skirmish. The defender can assign the odd hit and choose casualties in each mixed unit. (#5667)
- You can choose Versatile Defense separately against a Crossing Strike and a shot on the same Advance. In Skirmish you can also choose casualties after the units separate for Retreating Strike. (#5667)
- For Frenzy and Vengeance, destroying a unit counts even if the last wound comes from a spell, a nearby Blast or a special attack such as Crossing Attack. A joined Hero must fall too. Blowing yourself up with Self-Destruct gives the enemy no credit for your unit. (#5624)
- Choose “Keep for later” to save a once-per-game Tag or Target for a later round. (#5825)
- If a charge inflicts wounds from both Impact and Heavy Impact, you now place each set separately. The game no longer removes too many models when one attack inflicts two sets of wounds. (#5838)
- The card now shows only the wounds left after rolls such as Regeneration. (#5838)
- If a unit with Tough models takes several Deadly wounds, you now place them all. You used to place only the first. (#5839)

**Spells and temporary benefits**

- For Casting Buff and Spell Drain, you can pick a joined Hero separately from the unit. The game checks the range to each target separately. (#5705)
- Only the caster you pick can spend Casting Buff, even if another caster in the unit casts first. Your choice survives saves and online play. (#5697)
- Cast a speed spell on the acting unit before moving for an immediate bonus. After moving, the log says the bonus waits for the next move. This also works when the unit and its joined Hero both cast. (#5614, #5619, #5633, #5670)
- Choose a Spell Drain target before attacking. Only that caster loses tokens if its unit fails Morale. One log entry names who chose, the caster, the test result and the tokens lost, even if there were none. (#5705, #5728)
- You can use Spell Drain again if you get a second activation in the same round. (#5599)
- In Firefight and Skirmish, Caster Group works like Caster(1). You gain one spell token each round and can save up to six. Losing models no longer resets your total at the start of the round. (#5674)
- A rule granted by a spell works immediately, even when you attack in the same activation. Enhanced Sturdy takes the place of Sturdy while the spell lasts. (#5637)
- A friendly Buff can give a unit a rule such as Furious, Stealth or Regeneration. It works just as if it were printed on that unit. (#5652)
- The Kingdom of Angels’ Versatile Warrior Buff helps against the closest target, even within 9″. (#5652)
- Being shot at no longer costs you a one-use movement bonus. If you Rush, you keep Rapid Advance. If you Advance, you keep Rapid Rush. (#5670)
- Only a Slow unit uses up a one-use Swift bonus. (#5670)
- If you skip a one-use Teleport, you keep the jump for later. (#5670)
- If you gain Enhanced Rapid Blink, Enhanced Wave-Step or Enhanced Wolfborn after the start of your activation, the extra inches wait until your next activation. (#5670)
- A unit and its joined Heroes share a one-use rule. Giving it to a Hero helps the whole unit, and the same bonus counts only once. (#5670)
- A one-use bonus to shooting range waits until you shoot. A bonus to charge range waits until you charge. (#5670)
- In Firefight and Skirmish, the bearer’s unit and up to two picked allies get +1 to Morale from Bravery or Courage, a 16″ charge from Rapid Charge or 6″ extra range from Increased Shooting Range, including in the preview. The bonus ends when the bearer falls. Some older lists still benefit only the bearer’s unit. (#5722, #5362, #5380, #5386, #5411)
- A one-use bonus from Enhanced Hive Bond or Enhanced Hold the Line lasts until your next morale test. (#5670)
- Passing a morale test no longer costs you one-use Fearless or No Retreat. You spend them when you roll their dice after a failed test. (#5670)
- A one-use recovery bonus such as Steadfast lasts until the unit rolls to recover from being Shaken. (#5670)
- Enhanced Hold the Line gives +1 to morale tests even after moving. Having Hold the Line as well no longer adds another bonus. (#5670)
- With both Vale Oath and Enhanced Vale Oath, a Shaken unit recovers on 3+ at round start. It used to need 4+. (#5670)
- The Voidspace Stalkers’ Rapid Rush Buff now lets the chosen unit rush farther in Grimdark Future and Firefight. (#5670)
- One-use bonuses from spells and Buffs wait for the right attack. Melee leaves Bane, Rending and Surge when Shooting for the next shot. Firing leaves Magic Fists for the fight. (#5650, #5367)
- If a spell or Buff gives a joined Hero Stealth for one use, it now protects the unit against the first volley only. The unit used to keep the bonus for every volley. (#5676)
- If a spell on a joined Hero extends the unit’s shooting range for one volley, firing spends the bonus even if the Hero has no gun. The same limit applies to a spell that gives enemies extra range against the unit. (#5676)
- Hit & Run Shooter, Hit & Run Fighter and Enhanced Harassing granted for one use last until the move after the attack. If the unit cannot make that move, it keeps the rule. Counter in Melee waits until an enemy charges. (#5658)
- When two sources grant the same rule, the card lists it once. Losing an aura leaves a matching spell in effect, including after loading a game or receiving an online update. (#5660, #5792)
- Spells that put Bane, Piercing Fighter, Unpredictable Shooter or Unpredictable Fighter on an enemy help the unit attacking that enemy. (#5651)
- A spell that adds 6″ of range against a chosen enemy lets you shoot that enemy from farther away, including with Indirect weapons. The volley uses up the bonus. (#5651)
- A spell that makes an enemy Unwieldy waits until that enemy charges. (#5651)
- Magical Surge gives a friendly unit Bane in melee. (#5651)
- A strafing run counts as shooting and uses up one-use shooting effects on both sides. (#5651)
- When Obliterate, Reap or Fragment applies to a damage spell, the defender rerolls successful unmodified Defense rolls of 4 to 6. Fragment applies against Defense 4+, 5+ and 6+. (#5603)
- Disintegrate and Obliterate check whether most living models have at least Tough(9) in Firefight and Skirmish or Tough(3) in Grimdark Future and Age of Fantasy. (#5603, #5631)
- When a Hazardous spell has Deadly or Blast, each 1 inflicts as many wounds on the caster as the rating of that rule. (#5603)

**When several rules apply**

- A weapon with Surge scores its extra hit on a natural 6 even when Ferocious, Devout, Lucky, Brutal or Berserker also gives an extra hit. (#5579)
- A stationary Human Empire unit with a Banner and Hold the Line gets +2 on morale tests caused by shooting or melee. (#5584)
- When War Barbarian Hunters shoot their closest valid target, a Defense roll of 1 causes two extra wounds. (#5584)
- A Merchant Master Armorer near terrain can get +2 to Defense from Shielded and Grounded Defense together. (#5584)
- Machine-Fog and Stealth each give the attacker −1 to hit when both apply. (#5590)
- Each protection rolls for the wounds left after earlier rolls. Grounded Protection can still save a wound when a weapon bypasses Regeneration. (#5585)
- Regenerative Strength now gives a marker and an extra die for each wound ignored, including wounds from spells, terrain, traps, reactions, Breath Attack and individual wounds from Deadly or Takedown. Saves and wounds beyond what the model could take give none. (#5749, #5767)
- When a spell gives you Regeneration for one use, the first roll spends it even if it fails. If Defense stops every hit, you keep it. You can no longer use the same spell against both Retaliate and Deathstrike in one fight. (#5669)
- A spell that grants Shred adds its effect alongside a differently named rule such as Warbound. The battle log shows both. (#5668)
- Hive Bond, Hold the Line and Battle-Hardened need more than half of the living models to have the rule. Joined Heroes count too. (#5588)
- Defensive Frenzy and Fortified Growth give markers only if more than half the living models have the rule. No Retreat and Melee Evasion stop working if losses leave half or fewer with the rule. (#5638)
- Grounded Defense, Grounded Protection and Grounded Precision need more than half the living models within 1″ of terrain. Any terrain counts, even if it gives no cover. (#5604)
- If most living models are within 1″ of terrain at activation, Grounded Speed adds 2″ on Advance or 4″ on Rush or Charge. The movement ring keeps that distance as you move away. (#5610)
- In Grimdark Future and Age of Fantasy, a charging unit and its joined Hero can have different closest enemies. Each measures to legal targets before anyone moves for Ferocious, Devout, Lucky, Destroyer, Warbound, Infected and Havocbound. (#5748)
- The charge estimate uses those same distances and counts Impact once. (#5748)
- In melee, roll once for Unpredictable Fighter or Unpredictable even if only your joined Hero has it. Keep the roll from Counter for the remaining weapons. Only models with the rule get the bonus to hit or armour piercing. (#5750)

**Army and weapon rules**

- Sergeant gives AP(+1) and Great Sergeant gives AP(+2) on the bearer’s weapons. A Fang-Beast Rider gets the bonus on both the hand weapon and the claws. The log shows it for each weapon. (#5742)
- Where the army list gives only weapon counts, the game gives the bearer the first weapon in each attack and weapons shared by every starting model. A separate one-off replacement gets no bonus. (#5742)
- If only the joined Hero has Coordinate, the unit can still hand the next activation to a friendly unit within the Hero’s reach. NACHTMAHR can do this too. (#5741)
- In Firefight and Skirmish, shooting at Aircraft takes a −1 penalty to hit. (#5631)
- In Firefight and Skirmish, Slayer, Melee Slayer and Ranged Slayer check for Tough(9) or higher. (#5631)
- For Firefight Jackals and Skirmish Outskirt Raiders, Shatter gives AP(+3) on a hit roll of 6. (#5631)
- Guardian and Primeborn in Firefight and Ossified and Warden in Skirmish reduce incoming armour piercing by one even within 9″. (#5631)
- In Firefight and Skirmish, a unit that has stayed still can cut enemy shooting range by 4″ with Ranged Shrouding Aura or shorten a charge against it by 2″ with Melee Shrouding Aura. Neither distance drops below 6″. (#5631)
- In Firefight, Surge Mark can affect up to three targets. In Skirmish, Relentless Mark and Unpredictable Fighter Mark can each affect up to three. (#5631)
- In Firefight and Skirmish, Highborn adds 4″ to shooting range and 2″ to charges. Enhanced Highborn adds 8″ to shooting range and 2″ to charges. (#5631, #5645)
- Enhanced Royal Legion Aura adds 8″ to shooting range. (#5631, #5645)
- Enhanced Lustbound and Enhanced Scurry add 1″ on Advance and 2″ on Rush. (#5631, #5645)
- Highborn and Reach Hunt add their extra charge distance only when charging. A Rush uses the usual distance. (#5636)
- The Enhanced versions of Warbound, Destroyer, Infected and Badlands Hunter work when striking back. (#5627)
- The Enhanced versions of Bestial, Mischievous, Scrapper and Raider work in melee and at close range. (#5627)
- Enhanced Changebound and Enhanced Gloom-Mist give −1 to hit even when the enemy strikes back. Most models must have the underlying rule. (#5627)
- Shred in Melee and Shred when Shooting from an aura also work at close range. (#5627)
- Ranged Slayer works at any distance when you Hold and shoot. (#5627)
- With Enhanced Watchborn, Enhanced Vinci Tech, Enhanced Exotic Gear or Enhanced Versatile Warrior, you keep your choice of AP(+1) or +1 to hit when striking back that round. If you have yet to choose, the game takes the better bonus and logs it. (#5646)
- Enhanced Machine-Fog and Enhanced Empyrean Spirit still work if a joined Hero lacks the rule, provided most living models have it. (#5646)
- In Skirmish, the Outskirt Raiders’ Wild Hunt spell gives Melee Slayer. (#5646)
- Quick Throw appears in the battle log when it lets you shoot out of sight without taking Hold. (#5581)
- Recorded shooting ranges include Increased Shooting Range Aura and Enhanced Royal Legion Aura. (#5655)

**Movement and timing**

- In Grimdark Future and Age of Fantasy, a lone surviving Hero uses its own Fast, Slow, Flying, Strider, Traversal and Bounding rules. The fallen unit can no longer grant or cancel movement benefits, including through Difficult Terrain. Measure Teleport, Ethereal and Dash from the Hero. (#5736, #5791)
- A surviving Hero and the rest of the unit share Mind Control’s limit of one forced move per round. A Hero who becomes Shaken cannot Dash. (#5736)
- If the rest of the unit dies in melee, the Hero still steps back 1″ or consolidates when the enemy is gone. An enemy facing the Hero still has to step back too. (#5736)
- A surviving Hero can take its own Hit & Run step after shooting or melee. If the unit already took its step this round, the Hero cannot take another. (#5736)
- A Hero who was charged can choose where to step and which enemy to hit with Retreating Strike. (#5736)
- A lone Hero still gets its Teleport landing choice. The movement guide starts at the Hero’s base. Dragging just the Hero counts as moving the unit. (#5730)
- The last Hero can still arrive from Ambush, return by Ambush Re-Deployment or ride as a passenger. (#5730)
- After walking by hand, you can place an Ethereal model within 6″ even if NACHTMAHR moved last or you used Auto in an earlier round. (#5732)
- The log reports an overlong move, Drop, Flying or Strider once per activation. It names Strider beyond 6″ through Difficult Terrain, including in Regiments, and skips the warning when you only had 6″ or less anyway. (#5753, #5769)
- An enemy Hero waiting in the army tray with a unit in reserve no longer keeps your Ambushers 9″ from that part of the table. (#5739)
- A joined Hero arrives with the unit. The trip from the tray no longer uses up movement or shows up as a long move in the log. (#5739)
- Heroes in reserve and passengers aboard a transport gain no Growth markers at the start of the round. They no longer count as units waiting to act. (#5739)
- On an Automatic table with two players, locally or online, you can select Next Round when only a Hero with an Ambush unit or passengers in a reserve transport are left. (#5731)
- Between two players, the deployment roll winner opens round one. A side with no units on the table is skipped. Switching from Manual to Automatic gives the turn to a side that can act, and the turn waits for the first Ambush arrivals. (#5744, #5774)
- In a two-player game, loading a save made during deployment after the roll-off restores the dice and the winner. A guest who joins during the roll can follow it too. Changing rooms no longer leaves the first turn stuck. (#5774)
- When two players switch back to Automatic after marking units Activated by hand, the player who acted last goes second now and next round. Undo the mark and the unit still owes an activation. (#5785)
- You can start the battle even if the last miniatures are still settling on the table. (#5582)
- Ambush and Mission Reserve models no longer snap back to the tray when you place them before the first activation. The second player can place Rapid Ambush units too. (#5684)
- On a shared computer or as the online host, you can bring a unit back next round if it withdrew with Ambush Re-Deployment on the last activation. The game used to measure its return against its previous Advance and send it back to the tray. (#5708)
- Loading during Ambush or Rapid Ambush resumes at the next placement in solo play, co-op and games between two players. Units already placed or held back stay that way. Growth, recovery and mission reserve rolls stand. (#5702, #5710)
- When two players share a computer or play online, loading a game restores whose turn it is and who goes first next round. (#5710)
- Loading the autosave at the start of a round runs recovery, arrivals and Growth from the beginning. (#5710)
- In online co-op, the guest can act again after the host loads a game saved during first-round Rapid Ambush. The guest used to lose the rest of the round. (#5710)
- Online with Automatic rules or NACHTMAHR, both players get their Growth markers after a load. The guest’s log lists each marker once. (#5710)
- Finish placing Ambush and Rapid Ambush units before activating, casting or starting the next round. (#5620)
- On an Automatic table for two people, Next Round offers Second Wind, scores objectives and keeps the correct starting player even when nobody can act. This includes loading after everyone has acted or with both armies in reserve. (#5692)
- Next Round in the last round shows the result. It no longer starts an extra round. (#5692)
- During deployment on Automatic, Next Round stays grey. Use Start to begin the battle. (#5692)
- In solo play and on shared and online tables, recovery and arrivals finish before anyone activates, including after loading a game. When you start the next round online, both players see who goes first. (#5654, #5659, #5662)
- If only the joined Hero is Shaken, the whole unit misses its opening Growth marker and spends its activation on Hold. Hero and unit recover together, including when NACHTMAHR plays them. (#5671, #5686)
- A unit with a Shaken Hero no longer gets a Teleport or Ethereal offer, a roll for extra inches or an automatic shooting preview. (#5686)
- A Shaken unit cannot cast, use Reckless Piercing or pass the turn with Coordinate. If you try to use Speed Feat, you keep it for later. (#5677)
- A unit that starts its first activation Shaken loses its chance to use Surprise Attack. The log explains why, and the unit cannot spring the attack on a later turn. (#5677)
- Your shot used to end the activation before you could use Hit & Run, Hit & Run Shooter, Guerrilla or Harassing. Now drag the unit up to the distance shown and press End. You can split the distance over several drags. (#5690)
- Before you press End, Ctrl+Z lets you take back the step. Press End without moving to save it for a second activation from Second Wind. (#5690)
- Enhanced Guerrilla and Enhanced Harassing give you 6″ after shooting, up from 3″. NACHTMAHR already had 6″. (#5690)
- If a joined Hero lacks the rule, the unit stays put after shooting. The battle log explains why. (#5690)
- If no weapon can see or reach the target, you get no step. A shot you roll by hand still counts. (#5690)
- If you save during your own step after shooting, loading that save takes you back to the start of the activation. It also undoes the wounds from the shot. (#5690)
- If you lose your connection as a guest after shooting, reconnecting no longer lets you shoot or take the step twice. (#5690)
- You can Dash after shooting, even if you chose Hold. If you also have a step after your shot, take it or skip it before rolling for Dash. (#5690)
- Reanimation checks wounds at the start of the activation. Taking a wound during the move or undoing the activation gives no extra roll. Second Wind starts a fresh activation and lets you roll again. (#5653)
- Online, you now choose which wounds Reanimation heals or which models it brings back when there are too few successes for everyone. Right-click to let the game spend the rest. Both players see the same models return. (#5695)
- The game waits for a roll to finish before you move, cast, activate another unit or start the next round. (#5592)
- Dragging a unit into place during deployment no longer counts as movement. You can switch movement mode and charge normally in round one. (#5700)
- With Second Wind, a charge starts where the second activation began. Cancelling that activation leaves the first move in place. (#5700)
- You can Hold on a Second Wind activation even if you moved or left a transport on the first one. This restores the Artillery bonus and lets Indirect weapons fire at enemies out of sight. (#5718)
- Placing a unit after an enemy pushes it no longer costs you the chance to Hold when you activate it. (#5718)
- Holding keeps Shock Speed and similar bonuses for the next Advance, Rush or Charge, even after a Hit & Run step or on a Second Wind activation after moving earlier in the round. (#5707)
- When a base snaps into contact or slides clear of another model, the game measures the move where it lands. Pressing End used to put it back where you let go. Undo and the other player now see the same position. (#5706)
- If that nudge takes a legal move too far, the game tries a shorter move along the same path and tells you why. If it finds no room, the models go back to where the drag began. (#5706)
- Clicking beside an enemy or slipping by up to 0.1″ leaves models and regiment trays where they started. You spend no movement and keep turns made with R. (#5706, #5717)
- Drag the joined Hero or a trooper and the same activation, movement allowance and Difficult Terrain limit apply, including when you release the model. Moving only the Hero counts as moving the unit. (#5779)
- On Automatic, if an Advance or Rush brings you within 1″ of another unit, the game names the nearest friend or enemy. It skips charges, units already that close, stationary units, passengers, reserves, Aircraft and Regiments. (#5782)
- Aircraft now refuse Rush and Charge as soon as you press the button. (#5799)
- Selecting Rush or Charge alone no longer commits you. If everyone stays put, even if a joined Hero walks back to its start, you can preview and fire as after an Advance. An Advance or Rush ending within 0.1″ of the start counts as stationary. After moving, a Rush or a Charge without an attack counts as a Rush, including dangerous terrain checks. NACHTMAHR reports when it holds position. (#5591, #5484, #5788, #5799)
- When two people play on Automatic at one computer, forming Rows or an Arrow can no longer move models closer to the enemy for free. The battle log tells you how many models the game held back. (#5698)
- A model pushed clear of a friendly base can still take wounds from dangerous terrain. (#5595)
- The game rolls for dangerous terrain before you declare a shot. You can still split fire and see the shots travel to their targets. Cancelling the shot keeps the terrain roll. (#5598)
- Eligible models can ignore wounds from dangerous terrain, Hazardous weapons and spells that backfire. Only the spell counts for the 2+ roll from Spell Resistance, Warding, Knightborn or Angelic Blessing. (#5628)
- Once the last bearer of a Hazardous weapon dies, that weapon’s remaining wounds cannot kill models without it. (#5628)
- When two people share a computer, both armies appear in Units. Double-click a passenger’s card to select the unit while it is aboard. (#5688)
- Right-click a passenger to disembark or stay aboard with the whole unit. Left-clicking, dragging, box selection and hovering stay locked while aboard. (#5773)
- When two people share a computer on Automatic, Stay aboard and Embark now end the passenger’s activation and pass the turn. You cannot activate the same passenger again for free. (#5689)
- After Disembark or Unload on a shared Automatic table, the passenger cannot board again that round. (#5689)
- Leaving a transport uses the unit’s move even if you disembark before selecting Activate. Cancel puts the unit back aboard. Reset and switch takes it back to the exit point. (#5606, #5639)
- On Automatic, units aboard a transport can no longer shoot out or take fire on the tray. You can still shoot or charge the transport. (#5715)
- Passengers and their joined Heroes stay out of reach of spells, auras and Blast. They no longer block movement, contest objectives or count as the nearest enemy. (#5715)
- A caster aboard a transport no longer adds spell tokens to your pool. (#5715)
- When NACHTMAHR checks which of the three nearest enemies it can see, it no longer counts passengers as standing in the middle of the table. (#5723)
- NACHTMAHR disembarks towards the enemy nearest the transport. It used to aim for the enemy nearest the passengers on the tray. (#5715)
- After disembarking, each model checks range and sight for shots and spells from its new position, even when only a joined Hero survives. (#5715, #5678)
- Casting a spell after disembarking no longer makes the game forget you moved. Melee Shrouding cannot shorten an enemy charge after you step out and cast. (#5719)
- After you disembark, Pierce and Smash only get their long-range bonus beyond half range. (#5678)
- Disembarking uses a speed spell you already had. Cast one after stepping out and the log tells you it applies to your next move. (#5678)
- After you undo a move with Ctrl+Z, the game now measures spells, shots and the final move distance from where the model stands. It used to remember the move you took back. (#5683)
- A move that only grazes Dangerous, Difficult or Unstable terrain now counts as crossing it. (#5806)
- After a charge, the game now asks where you want to move with Hit & Run. This also works with Hit & Run Fighter, Harassing, Guerrilla and their Enhanced forms. (#5807)
- Your unit now tests for Dangerous Terrain on later moves in the same activation too. These include a Hit & Run step, a Dash, a Mind Control move or a push. (#5819, #5822)
- When you declare a charge, the game now moves each model so its whole base clears containers and avoids dangerous or difficult ground if it can still reach the target. If the only way to reach the target crosses dangerous or difficult ground, the charge goes through it. The unit tests for Dangerous Terrain where required. (#5823, #5831)
- NACHTMAHR and Auto move can now move a lone model standing exactly 1″ from another unit. Dragging it by hand already worked. (#5818)
- Unless charging, units moved by NACHTMAHR or Auto move now stop at least 1″ from other units. This change does not apply to Age of Fantasy: Regiments. (#5826, #5830)
- A unit that was charged now gets the full 3″ to consolidate after melee, even if it or its joined Hero moved earlier in the round. (#5834)
- After melee, you can now drag your unit back the full distance, down to the last fraction of an inch. The drag used to stop at a whole inch and the game asked you to move again. (#5840)
- Before play or during guided set-up, you can still undo a placement with Ctrl+Z until you confirm it with Enter, “Unit placed” or Start. Ctrl+Z no longer undoes a confirmed placement, a confirmed move after melee, boarding a transport or a push. (#5834, #5835)
- When an Auto move stops short, the battle log now tells you whether Difficult Terrain, keeping the unit together or both cut the move short. (#5833)

**Online play and saved games**

- The owner places the new unit created by Split. (#5593)
- Online aura choices appear even if the other player chooses before you open the panel. This also works when NACHTMAHR joins the game. (#5607)
- While the other player chooses a target, the waiting message names the right rule. Piercing Tag and Precision Target no longer appear as Precision Tag. (#5675)
- A spell such as Corrode Weapons changes armour piercing on both screens. The target’s owner no longer shoots with the old value. (#5682)
- Once you spend Regeneration from a one-use spell, it stays spent for both players. (#5682)
- Both players see which units have used moves such as Dash or Hit & Run. In co-op, both see how many times the army has used Second Wind this round. (#5609)
- In online co-op, the guest can pass with Delayed Action and start the next round. Both players see the same round and casting tokens, even while reserves arrive. (#5632)
- With two players against NACHTMAHR, NACHTMAHR used to play all its remaining units as soon as the first player finished. It now gives the second player their turn, even if their last unit is aboard a transport. (#5681)
- An online game ends on both screens. Both players see the result and the guest cannot keep playing. (#5583)
- On Automatic, the top bar now shows GAME OVER after the last activation for both players, whether you share a computer or play online. (#5701)
- If you load a game on NACHTMAHR’s turn, it now plays without waiting for you to act. If you have no units left to activate, NACHTMAHR finishes its activations before the round ends. (#5681)
- If Coordinate gave one of your units the next activation, that unit still goes first after you load. NACHTMAHR replies afterwards. (#5681)
- When the host loads a game online, both players keep Automatic rules if they already agreed to them and the save uses them. The guest can take the next turn again. Otherwise both tables use Manual rules until you agree to switch. (#5694)
- When the host loads an online game, NACHTMAHR replies once. The guest’s game no longer repeats that turn. (#5681)
- Loading or clearing the table during NACHTMAHR’s turn waits up to five seconds for a move or shot to finish. Attacks, morale tests and unanswered questions such as Surprise Attack stay with the old game. No extra unit acts or blocks your turn. (#5685, #5712, #5648, #5656)
- If you leave during scoring, the old game stops without awarding points or starting another round. (#5712)
- A roll or choice from the previous table can no longer affect the game you load. Even if the old question briefly appears, the game discards the answer. (#5721)
- When you reconnect, the game asks again for any roll or choice you still owe. Answered questions stay closed. (#5721)
- Clear Table closes open questions and cancels unfinished picks. A late reply to a request for a new board or Automatic rules can no longer change the table you just loaded. (#5665)
- Units waiting for placement from Split, Spawn or Reinforcement stay with their original game when you load another. (#5661)
- Menus fit the window again after you resize it or change the interface scale. (#5612)
- Importing both armies at once no longer leaves the loading panel on the table. If the connection drops during import, the panel closes and the game tells you if you need to import again. (#5837)
- After you reconnect as a guest, your casters’ spells still appear on the unit card and in the casts window. The host’s save keeps the spell list too. (#5842)
- If the host loses the connection while the guest places wounds, the guest can finish placing them. Both players see the same casualties. (#5843)
- A shot waiting for the other player’s dice no longer carries over to the next shot. (#5843)
- When you join late or reconnect, you see the full unit strip, relics stay with their bearers and the battle log shows the right round. (#5843)
- If a guest disconnects while moving a unit, the unit returns to where it began its activation when the guest rejoins. The battle log records the return. The unit can no longer move its full distance twice. This change does not apply to Age of Fantasy: Regiments. (#5846)

**Other fixes**

- While NACHTMAHR acts, the table says “Wait for the computer to finish its activation.” Activate, shooting, charging, casting, End, Auto move, dragging and Next Round all wait. You spend nothing. Try the same action again when NACHTMAHR finishes. (#5851)
- You still make saves, place wounds, strike back and move after melee when asked. You can also select units, look around, measure and read cards. (#5851)
- Roll, Quick and the re-roll buttons now wait until the game’s dice are off the table. (#5851)
- If you have an activation open, F11 waits until you finish it. (#5851)
- The game no longer closes if something you selected or are dragging disappears or is replaced. You can safely activate a unit after clearing a Regiments table, deleting a regiment or loading a save. You can also let go of something the other player just removed. (#5848)
- Pressing F11 while a saved game is still loading no longer closes the game. (#5850)
- If NACHTMAHR keeps playing or an army arrives while the **End Battle** question is open, **Yes, Exit** now returns you to the main menu instead of closing the game. (#5862)
- After you load a saved game or join as a guest, you can paint terrain, place a piece or erase part of the map without losing the rest. Undo restores the previous layout, even after “Clear terrain”. Saving the game keeps the whole map. In 0.3.16, the first brushstroke after loading a saved game could wipe the rest of the map. (#5856)
- If your table isn’t 6 × 4 ft, a guest can now open the map editor without clearing the host’s map. (#5856)
- A blocker you turn with R keeps its angle after loading and on the other player’s table. The game uses that angle to check movement and line of sight. For saves made before 0.3.17, choose the same blocker from the list in the map editor. Turn it with R, place it directly over the old one and save the game. (#5856)
- Long spell lists now scroll in the caster points window so the minus, plus and CLOSE buttons stay on screen. (#5858)
- “Next Round” no longer stays grey after you switch off “Rules automation”. (#5858)
- Pressing Esc in the start menu’s Settings no longer asks if you want to quit the game. All three problems also occurred in 0.3.16. (#5858)
- Quitting while the start menu, a saved game or a board preview is still loading its trees now closes the game after a few seconds. Before, it could freeze and never close. (#5862)
- You can now finish all eleven lessons in “Learn the controls”. In 0.3.16 you could get stuck on unit cards (lesson 6), importing an army (lesson 8) or movement (lesson 11). The cards now show what to click, press or drag next. When you open a unit’s menu or the WOUNDS, CASTS or MARKERS window, the lesson card moves to the top so you can reach the button it points to. For lesson 8 you’ll need an Army Forge share link and an internet connection. (#5855)
- The opening “Rules you apply by hand” card and the battle log no longer ask you to apply an automatic aura twice. Examples include Bravery in Firefight and Shred when Shooting in Skirmish. (#5735)
- The card accounts for a joined Hero sharing the unit’s aura. If you mix army books, it checks each unit against its own book. (#5735)
- Bounding, Wolfborn, Wave-Step and Rapid Blink show the extra inches rolled at activation in the movement ring. You and NACHTMAHR can charge or shoot after the longer move. Cancelling and restarting keeps the roll. (#5507, #5520)
- The movement log names the rule that rolled your extra inches. It no longer credits a rule you gained from a spell after the roll. (#5673)
- At the table edge, NACHTMAHR no longer loses a shot to an overlong last step in most cases. (#5548)
- When choosing attacks, NACHTMAHR no longer assumes a unit can ignore wounds on 2+ when its protection is inactive. (#5565)
- When Army Forge is unavailable, the game now finds faction rules for the 17 Firefight and 15 Skirmish army books missing from its offline list. (#5535)
- With two players on Automatic, locally or online, units with Growth get their first marker before anyone activates. Loading a first-round save keeps the marker without adding another. (#5522)
- NACHTMAHR moves an Ethereal unit to its chosen landing spot instead of losing the move. (#5517)
- Shooting range and charge contact after Teleport or Ethereal are checked from the landing spot. (#5518)
- Versatile Reach adds 4″ to shooting range for you and NACHTMAHR. The game highlights targets in that extra range and logs when you need the bonus. (#5526)
- Versatile Reach adds 2″ to your charge. When you drag a charge, Rapid Charge Mark adds 4″ against the marked enemy and Melee Shrouding shortens your reach against the enemy it protects. (#5520)
- Spells on the shooter or target no longer cost NACHTMAHR a volley or leave you to roll by hand. The log shows the spell, modifier and roll needed, including +1 to hit a target under Eagle-Eyed Focus. (#5513)
- Shots at a unit with Vengeance tokens now resolve automatically with +1 to hit per token. The tokens stay on the target. (#5513)
- Precision Frenzy adds +1 to hit per marker and Precision Growth adds +1 per pair of markers when you charge, strike back or use Counter. (#5533)
- Choose how many Piercing Spotter markers to spend. Each adds 1 AP. The same attack can also use one Piercing Tag marker. (#5533)
- Precision Spotter, Piercing Spotter, Precision Tag, Piercing Tag and Piercing Target now help in melee too. Spend markers once for the whole attack, even if some weapons strike first with Counter. (#5553)
- When two of your units mark the same enemy with Piercing Target, their bonuses add up to +2 AP in shooting and melee. (#5563)
- Units with Warbound, Infected, Violent or Destroyer can shoot normally when they carry a weapon with Shred, even if it is a melee weapon. (#5514)
- When only the weapon’s Shred applies, the battle log names Shred even if the unit also has Warbound or a similar rule. (#5514)
- The melee log now distinguishes Unpredictable from Unpredictable Fighter. (#5528)
- On a charge, the battle log shows the +1 to hit and +1 AP for each weapon with Thrust. (#5575)
- When Dodge makes a melee attack harder to land, the hit roll shows “Dodge -1”. (#5575)
- Instinctive gives +1 to hit when shooting the nearest visible enemy in range or charging the nearest enemy in reach. You and NACHTMAHR use the targets available at activation start. If there was no shot, check again after moving. Striking back gets no bonus. (#5534, #5552, #5732)
- NACHTMAHR aims an Instinctive unit’s whole volley at the closest legal target. It used to lose every shot if one weapon preferred a different enemy. (#5726)
- The battle log no longer says the game refused a charge NACHTMAHR actually made. (#5726)
- If Instinctive rules out your target, the game explains why. End the activation without attacking and the log names the enemy you could have attacked. (#5558)
- A unit with Second Wind keeps its Fatigue until it actually gets a second activation. (#5484)
- Dash and Hit & Run no longer trigger a false movement warning, even when there is no room to move. (#5484)
- When a unit destroys an enemy with Vengeance, its markers update without a false warning that the two sides disagree. (#5483)
- A unit on the line between two sections stays in the same section when the game reads its position back. (#5368)
- The battle log names the weapon and the model wounded or killed by a Takedown in melee, just as it does for a shot. (#5433)
- When a Tough model is wounded, the game stops you from putting the next wound on another Tough model. The battle log names the unit and explains why. You no longer have to start over. (#5566)
- Clearing and restoring an activation tick on a shared screen, cancelling or pressing End again cannot repeat Mend, a volley, split fire or a charge. Try to cast again and the game refunds the tokens and logs why. (#5422, #5445)
- You can no longer fire twice, end the activation or start the next round while a shot is still being resolved. This includes the time your opponent spends rolling saves online. (#5546)
- End, Next Round and the movement choices wait for your spell roll to finish. Ending the activation early can no longer cost you a successful spell. (#5568)
- If the game cannot finish a spell, attack or activation, the battle log tells you what to resolve by hand. (#5568)
- If the round ends or the host replaces the table while an attack waits for a decision or a save, the card closes and the battle log explains why the attack ended. (#5560)
- If your caster starts its activation in Dangerous terrain or moves through it before casting, the game rolls the terrain test before the spell. A caster killed by the test spends no spell tokens. You only test once that activation. (#5569)
- The game checks where one of NACHTMAHR’s Aircraft would finish its compulsory straight move. If it cannot land there legally, it stays put and cannot shoot from its old position. The log explains why. (#5399)
- An Aircraft now ends its flight with every base on the table, even with movement limits off. A base can touch the edge but cannot hang over it. (#5557)
- NACHTMAHR looks for a 30″ flight that keeps every Aircraft base on the table. If none fits, it takes the longest run it finds and logs the distance. (#5557)
- Late cursor and camera updates no longer cause an error as you close an online table. (#5410)
- If both players press Next Round online, the game advances just one round. (#5545)
- In a two-player game, the last unit to act in a round no longer gets a reminder to resolve a rule by hand after the game has already applied it. (#5567)
- If you lose your connection while choosing Ambush arrivals, the game asks again when you rejoin so you can still place your reserves. (#5559)
- Loading a save while the Ambush arrival question is open no longer prevents you from selecting or moving units. (#5543)
- When you rejoin an online game or the host loads a save, unfinished activations and old Ambush and Coordinate choices close. An old choice can no longer cost a unit its turn. (#5547)
- In solo play you can charge the full 12″ after arriving from Ambush. Cancelling your first activation leaves the unit where it arrived. (#5376)
- Spending Speed Feat directly or through an aura marks it used. A unit and its joined Hero share one use, even if the Hero later stands alone. (#5330, #5781)
- Hover over a spell to see its range ring. The spell picker shows the effect and both the picker and log show its duration, even with extra spaces in the army book name. (#5352, #5354, #5358)
- The log no longer asks you to apply terrain penalties, aura bonuses or spells it already counted, including Deep Hypnosis, Seductive Invocation and Terrifying Fury. Upgrades that only add a weapon also stay off the list. (#5313, #5481, #5348, #5351, #5350)
- The game recognises Versatile Warrior Aura for the Human Empire in Age of Fantasy. (#5319)
- When you deploy a regiment, the game checks for overlapping bases using the direction the tray faces. (#5444)
- In Regiments, the coloured arcs and measuring tool follow 45° lines from the corners. The front includes both front lines and each flank includes its rear line. Left and right follow the regiment’s facing. (#5302, #5438)
- In Regiments, a short last rank lines up with the files ahead of it. When you remove casualties from the back, the survivors close ranks and the front rank stays put. (#5449)
- Decorative trees and volcanic pillars disappear when a model’s base overlaps them and return when the last base moves clear. Line of sight stays the same. (#5499)
- The log file no longer reports a false error when NACHTMAHR moves a model with Mind Control or a false warning from the dice tray camera. (#5765, #5798)
- Notices leave the battle log filters, Copy and Export accessible. (#5300)
- If you close the game during startup, it stops setting up the table. (#5312)
- Muzzle flashes, smoke and flamer bursts start at the firing model’s weapon. (#5328)
- A moving volley no longer draws a second line over the shots. (#5333)
- Saurian Warriors, Guardians, Geckos, the Gecko Champion and Teqi stand centred on their bases. Measurements stay the same. (#5332)
- In the map editor, clicking a blocked spot moves the objective to open ground. Automatic layouts and fixed mission markers check for open ground too. (#5391)
- A two-model unit with a joined Hero counts the Hero when choosing a casualty, keeping the survivors together. (#5326)
- Firefight's Berserker Frenzy marks up to two enemy units. The next friendly melee attack against each gets +1 armour piercing (AP). (#5303, #5306, #5318)
- Cursed Stride and Summoned Vipers stay on the target until its next Dangerous Terrain test. (#5324)
- Aura of Pestilence and Desert Storm make the next move count as crossing Difficult Terrain. Attacking leaves the effect in place. (#5324)
- Terrifying Fury and Searing Heat trigger a morale test. Failure leaves the target Shaken and Fatigued. (#5322)
- Corrode Weapons reduces armour piercing (AP) by 1 for the next shooting attack. (#5325)
- Elemental Form adds 1 AP in the next melee. (#5325)
- Psy-Emowerment adds 1 AP to the next attack. (#5325)
- If an aura has more than two allied picks, the game keeps the first two and logs the extras it drops. (#5402)
- A unit chosen for Ravage Aura keeps the full Ravage(1) bonus. (#5362)
- Regeneration Aura now protects the chosen allies too. (#5385)
- In Firefight and Skirmish, Fortified Aura reduces the AP of hits on the chosen allies by 1 while the bearer lives. Units with Fortified of their own get the protection too. (#5519)
- Enhanced Angelic Blessing lets a unit ignore wounds from shooting and charges on 6+ even after moving. Angelic Blessing still lets it ignore spell wounds on 2+. A unit can gain the enhanced version only if most of its models have Angelic Blessing. (#5539)
- Replays of earlier games keep the original rolls to ignore wounds for units with Enhanced Angelic Blessing. (#5564)
- Stealth, Shielded, Fast and Evasive auras now reach the units you pick. (#5388)
- Bane in Melee, Bane when Shooting and Surge when Shooting apply to chosen allies in the named attack phase. (#5387, #5390)
- Before the first unit deploys, NACHTMAHR picks the most expensive eligible allies missing each aura’s rule and names them in the log. (#5392, #5414, #5420)
- Deployment auras now work from the first placement. Dwarf Guilds allies can Infiltrate and you can set aside units with Ambush or Scout in time. (#5392, #5414, #5407)
- Picked units can use Rending when Shooting, Unstoppable when Shooting or Thrust in Melee from an aura. (#5395)
- In Firefight, Shadow Leagues can share Bane in Melee, High Elf Fleets can share Shred when Shooting and Orc Marauders can share Enhanced Brutal. (#5397)
- In Skirmish, Hidden Syndicates can share Unpredictable Fighter, Orcs can share Enhanced Brutal, Saurians can share Regeneration and Vampiric Undead can share Fearless. (#5397)
- In Firefight, up to two allies can now share more army bonuses, including Melee Evasion from Ratmen Clans, Relentless from Havoc Brothers and Piercing Shooter from Wormhole Daemons of War. (#5398, #5400, #5404)
- In Skirmish, allies can now share Swift from Ossified Undead, Quick Shot from Furious Tribes, Furious from Beastmen and Melee Evasion from Wood Elves. (#5396, #5403, #5411)
- In Firefight and Skirmish, losing the last item bearer ends the aura for its unit and chosen allies on the table, even before later shots or charges. The log names who loses or keeps it. Allies still in reserve or Ambush keep the benefit, as do units with another source. (#5375, #5527, #5794)
- Unstoppable weapons keep their full range against Aircraft and Ranged Shrouding. Other weapons in the same unit still take the penalty. (#5371)
- Unstoppable weapons keep bonuses to hit even against penalties such as Evasive. They ignore the AP penalty from Piercing Debuff. Fortified still protects the target. (#5562)
- Shaken units with a majority of models carrying Brute Courage roll to recover on 4+ at round start. (#5361)
- Thrust in Melee gives +1 to hit and +1 AP on the charge. (#5361)
- Counter in Melee Buff lets a charged unit strike first. (#5365, #5373)
- Bane in Melee Buff lasts until the next melee. (#5365, #5373)
- Enhanced Shadowborn Buff keeps its range penalty after moving. (#5365, #5373)
- More Stealth and Regeneration buffs now protect the chosen unit. (#5365, #5373)
- Precision Shooter Buff helps up to three units when shooting for the Human Defense Force in Firefight or the Human Empire in Skirmish. (#5393)
- In Firefight, Brute Coalitions can give up to three targets Unwieldy Debuff in melee. (#5393)
- In Skirmish, Goblins can give up to three units Precision Fighter Buff in melee. (#5393)
- In Skirmish, the Human Empire and Treasure Hunters can mark up to three targets for melee with Precision Fighting Mark. (#5393)
- With Quick Shot Mark, a friendly unit without Quick Shot can shoot the marked enemy once after a Rush. The log shows when the mark is spent. (#5372)
- Increased Shooting Range Buff gives the chosen unit 6″ extra range for one shooting attack. In Firefight, Mega Corps’ Increased Shooting Range Mark gives that reach against the marked enemy. (#5372)
- In Firefight and Skirmish, any friendly unit with Extended Buff Range within 6″ of a Hero now extends the Hero’s choice of targets. Only the Hero’s own unit used to count. (#5810)
- Even a line of sight that cuts across just the corner of a wood or container is now blocked. Touching an edge or corner still leaves the line clear. (#5812)
- The battle log now names more rules, including Bane, Rending, Surge, Blast, Harassing, Guerrilla, Armor, Shielded and rules that change hit rolls or armour piercing. You also see which rules applied to Impact, spells, storms and hits back. (#5811, #5817, #5821, #5827)
- When 5s as well as 6s give extra attacks, the battle log now says so. (#5811, #5817, #5821, #5827)

</details>

## [0.3.16.0-alpha] — 2026-12-19

**Download** · [Windows](https://github.com/DutchMaxwell/Niemandsland/releases/download/v0.3.16.0-alpha/Niemandsland-windows.zip) · [Linux](https://github.com/DutchMaxwell/Niemandsland/releases/download/v0.3.16.0-alpha/Niemandsland-linux.zip) · [macOS](https://github.com/DutchMaxwell/Niemandsland/releases/download/v0.3.16.0-alpha/Niemandsland-macos.zip) · [Known issues](https://github.com/DutchMaxwell/Niemandsland/blob/v0.3.16.0-alpha/docs/KNOWN_ISSUES.md)

Three ladders lead from the acid pool to the roof in Tiefwerk. Who gets there first?

Choose **Grimdark Future: Firefight** on a **4 × 4 ft** table. Select **Auto-Generate Layout**, enter `TW-3-74` in **Paste code** and press Enter. Send a friend the code to share the terrain.

### Highlights

- **One rules engine for every mode.** Every move, shot, charge, spell and morale test in solo, hot-seat, online and NACHTMAHR's own thinking is now settled by one shared rules core, so the same situation gives the same result everywhere and recorded games replay exactly. In 120 test games NACHTMAHR needed 0.4 seconds or less for 95% of its activations. (#3546, #4294, #4318, #4381, #4476, #2629, #4440, #5175, #5208)
- **Generated battlefields.** A 4 x 4 ft table can be laid with a board the game builds itself, and every board carries a short code (TW-... or RT-...) that lays that same board again. (#3094, #3850, #3981)
- **Tiefwerk and the ruined town.** A four-tier undercity of ladders, decks and toxic sumps, and a whole town of streets, houses and gardens; every board lies on a game table that fades into the dark. (#3138, #3268, #5253)
- **A new table setup.** Five steps from game system to layout: you pick who is at the table (solo against NACHTMAHR, two players on one screen, or an online room), NACHTMAHR and its army travel to the table, and the layout step shows a real preview of the ground you are about to play on. (#3823, #3827, #4149)
- **A roll-off you can see.** The deployment roll-off is a real step: the dice drop into the tray and each player rolls their own die. (#4172, #5112)
- **NACHTMAHR plays by the same rules you do.** Every move, shot, charge and spell the computer opponent plays is settled by the same rules as your own game, and anything it cannot work out is named instead of guessed. (#2736, #4288, #3480)
- **Charges that used to be refused now close.** No charging model walks past its allowance any more, so a line a hair from its target closes instead of being turned away. (#2851, #2880, #4326)
- **Push, falls and Blast splits you decide.** The skirmish moments that used to resolve automatically now ask the player, with dice in the tray and the choice on the table. (#3891, #3821, #3770)
- **Placement rule breaks are warned, not blocked.** An Ambush arrival too close, a broken coherency or a unit outside its deployment zone now stands with a line in the battle log and a short warning on screen, instead of being refused. A model inside impassable terrain is still refused. (#4044, #4049, #5245)
- **The rebuilt main menu.** A lit hero backdrop, readable type, drawn icons and a short arrival animation are the first thing every player sees. (#3648, #3699, #3663)
- **Settings in six pages.** Display, Graphics, Audio, Gameplay, Accessibility and the Lighting lab, each row with a line of help, a Reset per page and a quality preset. (#3662, #3695, #3685)
- **Learn to play is a lesson page.** Two tracks, numbered cards, a tick for finished lessons and a gold highlight on the next one make starting or replaying a lesson one click. (#3760, #3786)
- **Play online is one hub page.** Your name, Create a room, Join with a code and the public tables in one place, with the invite card right at the table. (#3651, #3795)
- **The army books move to edition 3.6.1.** Grimdark Future and Age of Fantasy follow the 3.6.1 army books for attack, defence and morale. Grimdark Future: Firefight and AoF: Skirmish move to 3.6.1 as well: Ranged Shrouding now takes 4" off enemy shooting range and Melee Shrouding 2" off enemy charges, no longer 6" and 3". Knightborn and Angelic Blessing save against spells on a 2+, no longer on a 4+. An Immobile unit can no longer be moved or pushed. The Enhanced rules and auras of the skirmish-only factions now play, and about 300 army-book rules the skirmish books used to skip are read. The Saurians' Reliable when Shooting makes their ranged weapons Reliable. In AoF: Skirmish the roll-off winner may deploy from any of the four table edges. (#4072, #4100, #5262, #5265, #5266, #5272)
- **Real miniatures and real base sizes.** A plural or a spelling difference no longer leaves a placeholder, and miniatures take their base size from the army book. (#5113, #5109)
- **The table looks better.** Shots fly as bright tracers, blows flash with sparks and dust, and marks ring the struck base under one summary badge. (#4173, #4180, #4169)

### Rules (OPR 3.6.1)

- **Rules epoch 181 is live: a charge or a shot aimed at a joined Hero hits its unit first.** A charge or a shot aimed at a joined Hero now hits its unit first; the Hero takes wounds last, as in the book. Games recorded before epoch 181 replay unchanged. (#5283)
- **Rules epoch 180 is live: Takedown may pick a joined hero.** A Takedown attack may pick any model of the target unit, a joined hero included, and the pick is hit and saved as a unit of one with its own Stealth and its own Defense; the battle log names each value that differs from the unit's. Grimdark Future, Age of Fantasy and AoF: Regiments. Games recorded before epoch 180 replay unchanged. (#5277, #5274)
- **Rules epoch 179 is live: a caster tries each spell once per activation.** A caster may attempt the same spell only once in its activation, whether the cast worked, failed or was blocked; the spell picker greys a spell already tried. All five systems. Games recorded before epoch 179 replay unchanged. (#5277, #5275)
- **Rules epoch 178 is live: a consolidation's Dangerous terrain test rolls for the whole unit.** After a consolidation move into or through Dangerous terrain the unit rolls one die per wound it has left (a unit of four Tough(2) models rolls 8 dice, not 4), as every other Dangerous test already does. All systems, including AoF: Regiments. Games recorded before epoch 178 replay unchanged. (#5277, #5273)
- **Rules epoch 177 is live: the Saurians' Reliable when Shooting works.** In AoF: Skirmish a model with Reliable when Shooting fires all its ranged weapons as Reliable, and the volley's battle-log line names the rule. Games recorded before epoch 177 replay unchanged. (#5277, #5266)
- **Rules epoch 176 is live: the skirmish-only factions' Enhanced rules work.** In Grimdark Future: Firefight and AoF: Skirmish the "Enhanced" rules and auras of the factions that have no big-game army book (for example Enhanced Runner: +2" on Advance and +4" on Rush in total), and the rules some of their army books lacked (Purge, Smash, Fragment and the picking auras), now play instead of being skipped. Games recorded before epoch 176 replay unchanged. (#5277, #5265)
- **Rules epoch 175 is live: AoF: Skirmish deploys from any table edge.** The roll-off winner picks any one of the four table edges, short edges included; the deployment zone is the 12" strip along that edge, the opponent takes the opposite edge, and the zone markers, the Scout band and the edge prompt follow the choice. Grimdark Future, Age of Fantasy and Firefight keep the long edges. Games recorded before epoch 175 replay unchanged. (#5277, #5272)
- **Rules epoch 174 is live: Grimdark Future: Firefight and AoF: Skirmish read their shared army-book rules in the 3.6.1 edition.** 66 skirmish army-book rows (38 Firefight, 28 Skirmish) now play the 3.6.1 numbers of their Grimdark Future / Age of Fantasy twins: Ranged Shrouding takes -4" off enemy shooting instead of -6", Melee Shrouding -2" instead of -3", and Knightborn / Angelic Blessing save against spells on 2+ instead of 4+. An Immobile unit can no longer be pushed or moved. Games recorded before epoch 174 replay unchanged. (#5271, #5262)
- **Rules epoch 173 is live: an Indirect mark needs a Hold.** After Indirect Mark, Triangulation Bots or Nature's Guidance mark a unit, the next friendly volley at it ignores line of sight and sight-blocker cover only when the shooting unit holds; a unit that moved shoots normally. Hold stays selectable for a marked target even without Indirect weapons. Grimdark Future and Age of Fantasy. Games recorded before epoch 173 replay unchanged. (#5271, #5258)
- **Rules epoch 172 is live: the drag check treats Aircraft and Difficult-terrain debuffs like the rules core.** In hotseat and online games an Aircraft's drag is no longer stopped by Difficult terrain, and a unit under a Difficult-terrain debuff is held to 6" on clear ground too. Games recorded before epoch 172 replay unchanged. (#5271, #5232)
- **Rules epoch 170 is live: Coordinated Aggression and Ancestral Guidance work.** The Grimdark Future DAO Union spell picks up to two enemy units, and the next friendly volley against each shoots with AP +1; the Age of Fantasy Dragon Empire spell lets the next friendly volley against each shoot as if its weapons had Indirect. Both used to be cast without an effect. Games recorded before epoch 170 replay unchanged. (#5271, #5214)
- **Rules epoch 169 is live: Deep Hypnosis and Seductive Invocation push a unit that fails its morale test.** A hit by the Grimdark Future Soul-Snatcher Cults or Age of Fantasy Vampiric Undead spell makes the target take a morale test; if it fails, the caster moves it up to 6" in a straight line, once per unit per round. Both used to be cast without an effect. Games recorded before epoch 169 replay unchanged. (#5271, #5226)
- **Rules epoch 168 is live: token-drain spells take spell tokens away.** Shifting Form, Aether-Cloud Rune and Burn the Heretic remove up to 2 spell tokens from the target unit (the unit first, then its joined heroes), and the target cannot spend those 2 tokens to block the spell. All four systems. Games recorded before epoch 168 replay unchanged. (#5271, #5210)
- **Rules epoch 167 is live: Good Fighter for the Age of Fantasy Human Empire.** Human Empire units with Good Fighter now get +1 to hit in melee, as goblins, halflings and shadow stalkers already did. Games recorded before epoch 167 replay unchanged. (#5271, #5207)
- **Rules epoch 166 is live: Brace stacks.** Brace(X) adds up over every living model of the unit and its joined heroes that carries it, so a nine-dice Impact charge into ten Brace(1) models is stopped completely instead of losing 1 die; a Fatigued unit gets no Brace. Age of Fantasy. Games recorded before epoch 166 replay unchanged. (#5261)
- **Rules epoch 165 is live: Spell Accumulator and Spell Conduit lend only to other units.** A caster may spend an accumulator's tokens or cast from a conduit's position only when it belongs to another friendly unit within 12", and not while the lending unit is Shaken. Grimdark Future. Games recorded before epoch 165 replay unchanged. (#5261)
- **Rules epoch 164 is live: more terrain counts as a climbable ledge.** Solid sandbox pieces, container boxes without walls and floor slabs up to 3" tall can be climbed; a climb with no move left stops just short of the edge, and a drop of up to 3" off a slab is no longer charged twice. Games recorded before epoch 164 replay unchanged. (#5261)
- **Rules epoch 163 is live: a joined hero is in contact when its unit is.** The move check treats a hero and the unit it joined as one when it asks whether they are in base contact with an enemy, so a joined hero no longer counts as free to move away from a melee its unit is in. Grimdark Future and Age of Fantasy. Games recorded before epoch 163 replay unchanged. (#5261)
- **Rules epoch 162 is live: models at different heights stay in coherency at 3" during the game too.** Moves and the Regroup check link two models whose standing heights are more than 1" apart at 3", as deployment already did (epoch 128); models at the same height keep 1". Games recorded before epoch 162 replay unchanged. (#5261)
- **Rules epoch 161 is live: a Fatigued charger rolls no Impact in melee estimates.** A Fatigued charger rolls no Impact or Heavy Impact dice in melee combat estimates, matching what the dice tray already rolls. Games recorded before epoch 161 replay unchanged. (#5248)
- **Rules epoch 160 is live: a cast must spend at least the spell's value.** Before rolling a cast, the payment must spend at least the spell's token cost; an underpaid cast is refused. Games recorded before epoch 160 replay unchanged. (#5248)
- **Rules epoch 159 is live: range and proximity measure between the closest living bases.** Spells, conduits, boosts, interference, batteries, Mend, utility buffs, Spotter, reposition, no-dice reach, Retreating Strike, closest-valid bonuses and Instinctive now measure between the closest living bases instead of unit centres. Games recorded before epoch 159 replay unchanged. (#5248)
- **Rules epoch 158 is live: an Aircraft's post-flight volley measures to the closest base edge.** After its flight, an Aircraft's volley checks range by the closest living base-edge gap rather than unit centres. Games recorded before epoch 158 replay unchanged. (#5248)
- **Rules epoch 157 is live: Indirect needs a declared Hold.** Indirect ignores line of sight and Sight-Blocker cover only on a declared Hold action; a stationary Advance or Rush is not a Hold. Games recorded before epoch 157 replay unchanged. (#5248)
- **Rules epoch 156 is live: Regeneration rolls before Dangerous-terrain wounds.** Regeneration rolls before allocating Dangerous-terrain wounds, and spends a once-only Regeneration grant when terrain causes wounds. Games recorded before epoch 156 replay unchanged. (#5233)
- **Rules epoch 155 is live: a Smash & Grab trap deals 2D3 hits.** A revealed trap in Smash & Grab now deals 2D3 hits (two D6 halved up) instead of D6+1. Games recorded before epoch 155 replay unchanged. (#5228)
- **Rules epoch 154 is live: an Aircraft flies over everything and may only Advance.** An Aircraft flight ignores units and terrain on its way and where it ends, an Aircraft may only use the Advance action, and Aircraft cannot charge, be charged or fight in melee. Games recorded before epoch 154 replay unchanged.
- **Rules epoch 153 is live: Darkborn needs only most models.** The -4" to enemy shooting reach, the -2" to enemy charges and the 6" floor apply while most living models of a Darkborn unit carry the rule, so a Darkborn unit with a joined hero that lacks it now counts, and losing models re-checks the majority. Games recorded before epoch 153 replay unchanged.
- **Rules epoch 152 is live: an Aircraft adds 30" to its Advance.** An Aircraft's Advance is 30" longer, and a Shaken Aircraft flies only those 30". Games recorded before epoch 152 replay unchanged.
- **Rules epoch 151 is live: Hit & Run needs a shot or a melee.** Hit & Run, Hit & Run Shooter, Hit & Run Fighter and Harassing step only when the unit fired a weapon (an all-miss volley counts) or fought in melee; without one it stays put and the battle log names why. A spent Limited weapon does not count as fire. Games recorded before epoch 151 replay unchanged.
- **Rules epoch 150 is live: Martial Prowess checks the joined heroes too.** Martial Prowess and Inquisitorial Agent grant the extra activation only when every living joined hero carries the rule as well, checked at setup and again at use. Games recorded before epoch 150 replay unchanged.
- **Rules epoch 149 is live: a human unit with Quick Shot may shoot after a Rush.** A player's Rush that declares a shot passes when the unit carries Quick Shot, printed, from Quick Shot Aura or as a live grant, and the battle log names the rule; a plain Rush keeps the refusal. Games recorded before epoch 149 replay unchanged.
- **Rules epoch 148 is live: Unstoppable when Shooting Aura reaches the joined unit.** The aura covers the bearer and its unit while the bearer lives, so the joined hero's shots and the host's shots ignore Regeneration and outside negative modifiers. Games recorded before epoch 148 replay unchanged.
- **Rules epoch 147 is live: the Martial Prowess allowance is fixed at game start.** Martial Prowess and Inquisitorial Agent count the qualifying units at game start, including reserves, so a casualty no longer shrinks the once-per-game allowance. Games recorded before epoch 147 replay unchanged.
- **Rules epoch 146 is live: chargers separate after a melee.** When both units survive, each charger moves straight back the minimum legal distance that reaches 1" from every living enemy, further when wrapped by the defender's pile-in, or the largest legal backward gap when blocked; Retreating Strike checks its 3" reach at the end of that pullback. Games recorded before epoch 146 replay unchanged.
- **Rules epoch 145 is live: Piercing Frenzy and Regenerative Strength read their own balances.** Piercing Frenzy counts up to two enemy units the unit fully destroyed, Regenerative Strength counts every wound the model ignored without a cap, and each rule spends only its own balance. Games recorded before epoch 145 replay unchanged.
- **Rules epoch 144 is live: a Scout or Vanguard deployment measures against the right enemies.** The computer opponent's deployment measures a Scout against enemies that are not Scouts and a Vanguard unit against enemies without Vanguard, with the mission gates taking precedence. Games recorded before epoch 144 replay unchanged.
- **Rules epoch 143 is live: hotseat and online alternate Ambush placements.** The two sides take turns placing successful Ambush units, and a pass ends that side's offers for the round. Games recorded before epoch 143 replay unchanged.
- **Rules epoch 142 is live: the computer's next solo arrival sees the player's new unit.** After a human arrival the live bases and enemy rings are refreshed before the next computer landing. Games recorded before epoch 142 replay unchanged.
- **Rules epoch 141 is live: a Takedown pick under Indirect lifts sight-blocker cover.** Held rules-3.6 Indirect and an Indirect mark lift per-model sight-blocker cover on a Takedown pick while terrain cover stays, and the battle log names the lift. Games recorded before epoch 141 replay unchanged.
- **Rules epoch 140 is live: Reanimation reads the right Tough models.** A unit with mixed Tough models reads each standing model's own maximum wounds and restores casualties in their own place, so a Tough(1) survivor no longer heals like a fallen Tough(3). Games recorded before epoch 140 replay unchanged.
- **Rules epoch 139 is live: a lone hero fights on alone.** A joined hero whose host unit is wiped out becomes the unit and can activate on its own; a hero with a living host still cannot. Games recorded before epoch 139 replay unchanged.
- **Rules epoch 138 is live: every "<X> Aura" grants its rule.** Any carried aura, such as Stealth Aura or Evasive Aura, now grants X to the bearer and its unit, not only the auras the game listed before. Games recorded before epoch 138 replay unchanged.
- **Rules epoch 137 is live: the wounded Tough model takes the wounds first.** The owning player must finish the wounded Tough model of a unit before placing wounds on another Tough model, and a pick that does not is refused with the reason; joined heroes still take wounds last. Games recorded before epoch 137 replay unchanged.
- **Rules epoch 136 is live: the round start runs recovery and arrivals before Growth.** Battleborn and Steadfast recovery, Ambush and Reinforcement arrivals happen before the Growth sweep, so a unit that recovered or arrived at that round start now gets its Growth marker. Games recorded before epoch 136 replay unchanged.
- **Rules epoch 135 is live: a mission reserve stands wholly inside its zone.** A reserve placed by a mission arrives with every base fully within its 12" band instead of only its centre. Games recorded before epoch 135 replay unchanged.
- **Rules epoch 134 is live: a spell's Rapid Charge grant counts on the charge.** World of Pain and Running Shock now give their friendly units the +4" Rapid Charge, even though their record names no scope. Games recorded before epoch 134 replay unchanged.
- **Rules epoch 133 is live: a torn unit gathers as close as its action allows.** The Regroup gather stays inside its Advance or Rush band and the 6" Difficult cap, stops short of 1" from enemies, and keeps its best effort instead of moving nobody. Games recorded before epoch 133 replay unchanged.
- **Rules epoch 132 is live: a GF Infiltrate Aura carrier arrives at 3".** A unit carrying Infiltrate Aura now arrives at Infiltrate's 3" ring instead of the plain Ambush 9". Games recorded before epoch 132 replay unchanged.
- **Rules epoch 131 is live: an Age of Fantasy: Regiments unit loses its back row first.** Plain wounds remove the rearmost models first, each model soaking until it dies; a Takedown pick may still choose any model. Games recorded before epoch 131 replay unchanged.
- **Rules epoch 130 is live: Speed Feat is one feat per unit and the player's choice.** A Speed Feat Aura hands the unit one Speed Feat, and the game no longer spends a player's feat for it near the end of the game. Games recorded before epoch 130 replay unchanged.
- **Rules epoch 129 is live: No Retreat rolls for the whole unit.** A No Retreat morale test inside an activation rolls the host's and its joined heroes' wounds, and the self-wounds land on the host first and the heroes last. Games recorded before epoch 129 replay unchanged.
- **Rules epoch 128 is live: models at different heights stay in coherency at 3".** During deployment a model on a ruin floor and one on the ground link at 3" when their heights differ by more than 1", instead of being pulled together on the flat. Games recorded before epoch 128 replay unchanged.
- **Rules epoch 127 is live: a base on a rotated grid finds the terrain it stands in.** On a rotated board a model touching a wood now counts as inside it for line of sight; unrotated boards answer as before. Games recorded before epoch 127 replay unchanged.
- **Rules epoch 126 is live: cargo rides its transport at deployment.** A transport deploys with its cargo aboard, counting the cargo's spaces instead of deploying the cargo as its own drop. Games recorded before epoch 126 replay unchanged.
- **Rules epoch 125 is live: a moved shrouded target no longer cuts every shot.** Ranged Shrouding and Shrouded hold only while the unit has not moved in its own activation, so a moved unit can be shot at its normal reach. Games recorded before epoch 125 replay unchanged.
- **Rules epoch 124 is live: a weapon's Shred and a differently named Shred rule both pay.** An unmodified 1 to block now deals the weapon's Shred extra wound and the unit rule's extra wound from Warbound, Violent, Infected or Destroyer; the unit's own rule named Shred still pays once, and a weapon listed twice fires one die per bearer. Games recorded before epoch 124 replay unchanged. (#4375, #3071, #2978)
- **Rules epoch 123 is live: NACHTMAHR no longer stacks units on one spot.** When the deployment zone has no spot clear of the placed bases, NACHTMAHR takes the spot that overlaps the fewest bases and logs it, instead of putting every such unit on the same spot. Games recorded before epoch 123 replay unchanged.
- **Rules epoch 122 is live: Re-Deployment works by the book.** After all other units are deployed (excluding reserves set aside), a side with Re-Deployment may remove up to two friendly units from the table (not only the carriers) and deploy them again, with both sides alternating from the player who activates next. Games recorded before epoch 122 replay unchanged. (#4356)
- **Rules epoch 121 is live: a Reinforcement copy is the whole unit at its one moment.** A copy is due only at the round start its promise names, a copy with no legal spot is lost, and a Reinforcement carrier whose army has no rules entry lands within 9" of a table edge. Games recorded before epoch 121 replay unchanged.
- **Rules epoch 120 is live: an Age of Fantasy: Skirmish unit keeps coherency at 6".** The rest check judges a skirmish unit at its book's 6" chain instead of 9", so a unit spread past 6" is out of coherency. Games recorded before epoch 120 replay unchanged.
- **Rules epoch 119 is live: rules that name line of sight use the live board.** Surprise Attack, the Utility Buff picks, Spell Drain, the Marks that pay against a chosen target, the Precision Spotter pick, Re-Position Artillery and Breath Attack now read the game's per-model sight at the current positions instead of an empty line-of-sight matrix. Games recorded before epoch 119 replay unchanged.
- **Rules epoch 117 is live: a charged unit takes its Hit & Run step.** A unit that was charged fought in the melee too: when every model carries Hit & Run (or Hit & Run Fighter) it steps up to 3" out of the melee once per round, for every charge, and may lash out with Retreating Strike. A player's own charged unit stays the player's to move; the battle log says so. Games recorded before epoch 117 replay unchanged.
- **Rules epoch 116 is live: a joined hero rolls its own Impact dice.** Impact is rolled per model carrying it, and a hero joined to a unit is a model of that unit: on a charge the hero's Impact (and Heavy Impact) dice now join the unit's. Until now only the unit's own models rolled. Games recorded before epoch 116 replay unchanged. (#2632)
- **Rules epoch 115 is live: a charge lands where the player dropped it.** The rules core takes the player's own charge placement as the landing and refuses one with no model in base contact. Games recorded before epoch 115 replay unchanged (their placement is ignored and the core's own charge move stands).
- **Rules epoch 114 is live: arriving units keep their checked formation, and four rules reach the rules core.** A unit arriving from reserve (Ambush, a reinforcement copy, a Spawn) now stands on the formation its arrival spot was checked with, as deployed units do since epoch 113. In Grimdark Future: Firefight and AoF: Skirmish, Ravage Aura (Wormhole and Rift Daemons of Plague) and Increased Shooting Range with its Aura (Elven Jesters) now work. The computer's own game loop offers the Delayed Action pass, and a restored model needs coherency by plain distance only, as the book says. Games recorded before epoch 114 replay unchanged.
- **Rules epoch 113 is live: deployed units stand where they were checked, and charges reach their target.** A unit deployed into its zone now stands on the formation that was checked against the zone, so no base pokes out of it. Every charging model now closes in on the target by its own route as far as its charge allows, and the target piles in up to 3", so far more charging models end in base contact; no charging model ends inside an enemy base. Games recorded before epoch 113 replay unchanged.
- **Rules epoch 112 is live: the two skirmish games follow their own army-book wording.** In Grimdark Future: Firefight and AoF: Skirmish, a buff or debuff that the skirmish book lets pick "up to 3" units now does so; Disintegrate, Melee Slayer and Obliterate hit Tough(9) models where the mass-battle books say Tough(3); about a hundred more auras reach the bearer's unit and up to two friendly units you pick at deployment; and Battle-Hardened counts only when most models in the unit have it. Games recorded before epoch 112 replay unchanged.
- **Rules epoch 111 is live: the two skirmish games read far more of their army books.** In Grimdark Future: Firefight and AoF: Skirmish, roughly 300 army-book rules that were silently skipped now work as their books say. Auras now reach the bearer's unit and up to two friendly units you pick at deployment (each aura has its own "Picks" button; empty slots take the nearest units), and a picked unit loses the rule when the bearer falls. Battle-Hardened now works like Valiant (+1 to Morale Test rolls only while the unit has not activated and moved this round). Games recorded before epoch 111 replay unchanged. (#4100, #3988, #4086, #4090, #4092, #4098, #3969)
- **Rules epoch 110 is live: the army books play edition 3.6.1.** In all four games (Grimdark Future, Age of Fantasy and their skirmish versions) the army-wide rules follow the 3.6.1 army books. Rules that used to work "from over 9"/6" away" now work against the closest enemy (attacks such as Brutal, Violent, Havocbound, Piercing Warrior, Versatile Warrior, Targeting Visor and its aura forms, Buccaneer) or while the unit has not moved this round (defences such as Guarded, Screened, Valiant, Warding, Enhanced Screened, Enhanced Warding and the Shrouding rules). Fragment, Reap and Obliterate re-roll Defense results of 4-6, and an Immobile unit can no longer be moved by Mind Control or a push. Rules the 3.6.1 books renamed or added (Brutal Gunner, Enhanced Brutal, Enhanced Violent and others) now work. Points and unit stats arrive with the imported army list as before. Games recorded before epoch 110 replay unchanged. (#4072, #4001, #4041, #4070)
- **Rules epoch 109 is live: Precision Charge and Imprecise work in the two skirmish games.** In Grimdark Future: Firefight and AoF: Skirmish, a model with Precision Charge now gets +1 to hit when it charges, and a unit that carries Imprecise itself now gets -1 to hit, as in their army books. Both rules were silently skipped there before. Games recorded before epoch 109 replay unchanged.
- **Rules epoch 108 is live: a Blast splits the whole attack evenly in the two skirmish games.** The hits of one Blast attack are shared evenly between the target and the units within reach (up to each unit's room), and the defender picks where the remainder goes; where an even split leaves a real choice, the target's owner places the extra hits. A single hit, or a target alone, lands as before. Games recorded before epoch 108 replay unchanged. (#3821)
- **Rules epoch 107 is live: a ruin's upper floors are ledges in the two skirmish games.** Stepping off a ruin's floor now drops, jumps or is refused by the same rules as a step on a generated board. Line of sight is unchanged. Games recorded before epoch 107 replay unchanged.
- **Rules epoch 106 is live: jumps and falls in the two skirmish games play on the board you see.** On a generated board the rules know its ledges, so a model that jumps or is pushed off a step rolls its jump and fall dice and the others re-place within 1", the same online. Games recorded before epoch 106 replay unchanged (they played a flat board), and tables without steps are unchanged.
- **Rules epoch 105 is live: a deployment zone takes a model only when its whole base is inside.** On deployment maps with shaped zones (diagonals, discs, side bands) the computer no longer sets a base that overhangs the zone line; the standard front-line deployment already kept every base inside and is unchanged. Games recorded before epoch 105 replay unchanged. (#3945)
- **Rules epoch 104 is live: each command upgrade lives with its own model in Age of Fantasy: Skirmish.** A command group's Musician is lost only when the model that carries it dies, not with the Banner's bearer; a list that names neither keeps one bearer for both. An army may field at most one Sergeant, one Musician and one Banner; a list over that limit imports with a warning and still plays. Games recorded before epoch 104 replay unchanged. (#3563, #3937, #3863)
- **Rules epoch 103 is live: command groups in Age of Fantasy: Skirmish, and the Firefight casualty chain.** A command group's Banner (+1 to morale test rolls after shooting or melee) and Musician (+1" on move actions) also reach the units its list picked, and both are lost — for the own unit and the picks — once the model carrying them is killed. A command group gets its two default units at battle start, and its owner picks the two units its Banner and Musician reach on the table; the models that carry them are named. In Grimdark Future: Firefight, removing casualties keeps the unit's 9" chain instead of 6". Games recorded before epoch 103 replay unchanged. (#3640, #3667, #3677, #3693, #3789, #3801)
- **Rules epoch 101 is live: pushing in the two skirmish games.** In Grimdark Future: Firefight and Age of Fantasy: Skirmish, when an attack leaves an enemy unit Shaken, the attacker may try to push it: one die, 4+, and on a success one of its models moves up to 2" and the rest regroup within 1" of it; the "place the rest" prompt no longer appears when the pushed model is alone. A model pushed off a drop of 2" or more falls. The computer does not push yet. Games recorded before epoch 101 replay unchanged. (#3891, #3901, #3610, #3613, #4571)
- **Rules epoch 100 is live: jumping and falling in the two skirmish games.** In Grimdark Future: Firefight and Age of Fantasy: Skirmish, a drop of over 3" and up to 6", or a gap, is a jump: one die per inch, every die needs a 2+. A failed jump falls: one die per inch, each 1-3 is a wound on the falling model, it lands at the foot of the drop and its activation ends. A fall rolls once and lands; the fall wounds of a pushed model and a Blast's spread onto neighbouring units now land on the table, and a fall also locks End until the unit's other models stand within 1" of the fallen model, marked by a solid 1" ring; placing them by hand is not counted as a move. Games recorded before epoch 100 replay unchanged. (#3730, #3740, #3770, #3775, #3932, #3963, #3967)
- **Rules epoch 99 is live: Blast in the two skirmish games spreads to nearby units.** In Grimdark Future: Firefight and Age of Fantasy: Skirmish, Blast hits beyond the target's models spread to enemy units within 3" of it. Spilled hits ignore cover and carry no unmodified six. Bystanders of a melee Blast test morale at half strength and do not count towards the melee result. Games recorded before epoch 99 replay unchanged.
- **Rules epoch 98 is live: three rules corrections reach the computer opponent and the shared rules.** In Grimdark Future: Firefight a unit's models stay in coherency up to 9" apart (the book's chain), not 6". In the two skirmish games (Firefight and Age of Fantasy: Skirmish) heroes never join units, and every friendly hero within 6" lends its Quality to a morale test, whatever its Tough. Banner, Musician, Sergeant and Great Banner bought in an army list now reach their unit: 830 command upgrades in the computer's lists were lost before. Games recorded before epoch 98 replay unchanged. (#3570)
- **A Crossing Strike volley shreds like any shooting attack.** The attack on the unit a Crossing Strike bearer moved through counts as shooting, so a bearer with a unit-level Shred rule (Shred when Shooting and its aliases) now deals the extra wound on unmodified Defense 1s, and the battle log names the rule. (#2612)
- **The Protection Feat rolls once per game.** The first volley that rolls it spends it and the battle log says so; a later volley no longer rolls it again and the log says why. (#2613)
- **Enhanced Warbound, Enhanced Destroyer and Enhanced Infected pay at any distance.** On a shot and on a charge their unmodified 1s to block deal the extra wound whatever the distance, and they no longer widen the window to 1-2 as the old 3.5 Boost did. On a strike-back they pay nothing, like the base forms, which keep their distance condition. The battle log names the Enhanced form. (#2615)
- **A Hero joined to a unit rolls one Battleborn recovery with it.** Table and rules now roll once for the pair and share the result, so a failed roll keeps both Shaken and a passed one clears both; a Hero is only joined to a host of its own army. (#2981, #2982, #2997)
- **A unit that becomes Shaken through the rules drops a carried mission relic.** The marker is dropped within 1" as the mission rules say, instead of staying with the unit. (#4583)
- **Bravery Aura keeps its +1 on a morale test that a spell forces.** A test caused by a spell, such as Spell Drain, no longer loses the +1 from Bravery Aura. The rest of the Banner bonus is still stripped, and the battle log says so. (#2633)
- **A Great Musician's +1" is used up by the unit's next move.** When a player's unit that moved ends its activation, a one-time move bonus such as Great Musician's +1" is spent and its move rings shrink back. Before, the bonus never ran out on the player's side. A Speed Feat bonus still lasts the whole round. (#2694)
- **A transport refuses non-Heroes with Tough(4) or Tough(5).** Under rules 3.6 a transport takes non-Heroes only up to Tough(3). A Tough(4) or Tough(5) non-Hero is now refused; Heroes are unchanged. (#2655)
- **A Banner and a Bravery Aura on the same unit add up to +2 on morale tests.** Before, only the better of the two counted. This is the ruling for rules 3.6. (#2656)
- **The morale test's dice line says passed or failed instead of hits.** The line used to read like a hit roll ("6 → 1 hit (4+)") and now reads "6 → passed (4+)" or "3 → failed (4+)". Hit and save lines are unchanged. (#2685)
- **A charge stays open until its post-melee move lands.** Ending a manual charge while the pullback prompt was open used to release the board and report an unknown handle; the first End now waits, the drag or automatic placement lands, and both fatigue markers reach the table. (#4654)
- **The defender's pile-in is shown before the first melee dice.** (#4663)
- **A drag spends only its remaining allowance after a pickup.** A 6" Advance that picks the same model up again after 4" now shows and allows 2", and none after 6"; every activation drag is capped the same way, and a group uses its smallest remainder. (#4660, #5018)
- **Picking a shooting or melee target during a spell roll no longer interrupts the spell.** The target picker stays open and the game asks the player to finish the spell first; a late click no longer reports an unknown handle. (#4830)
- **A spell cast again after reloading a save refreshes instead of stacking.** The same spell cast a second time on a reloaded game now refreshes its first record and keeps the "same spell does not stack" line. (#5166)
- **The Deadly line no longer claims a kill.** The battle log now says a Deadly wound was assigned to an already-wounded Tough model and leaves the removal to the loss lines. (#4876)
- **The Spotted token follows the Precision Spotter marker.** A marker the game places now shows its token on the table and removes it with the last marker. (#4448)
- **A unit that moves and then casts keeps its moved-this-round state.** Rules such as Ranged Shrouding now judge a caster that moved before its spell correctly. (#4656)
- **The game checks the player's shooting target.** An illegal pick, such as a moved Ranged Shrouding target, a spent Limited weapon, Indirect without a Hold, or an Aircraft out of reach, is refused with its reason in the battle log. (#4390)
- **A recaptured charge runs its pre-attack beats.** A player charge the game resolves on a fresh board now rolls Mend and the Spotter before it resolves. (#4449)
- **A human Piercing Spotter can shoot again.** The 4+ beat no longer makes the shot-target check inexact and refuses the bearer's shot. (#4447)
- **A charge that stops short is closed in before the landing is judged.** The charge landing the game checks now includes the move into base contact, so a charge that can reach base contact is no longer refused as standing too close. (#4378)
- **A fallen aura bearer's own unit keeps the rule.** In skirmish games only the units the aura picked lose it when its bearer falls; the bearer's own unit keeps it. (#4087)

### Battlefields and terrain

- **A hand-placed Smash & Grab defender is asked for the rolled number of markers.** An untouched table receives the seeded layout; a hand-placed layout with the rolled D3+2 is kept, and a mismatch opens the layout editor with the rolled count, Auto-place and a Continue button that waits for the exact count. (#5169)
- **A volley lights at most two muzzle and two impact flashes.** A full squad firing no longer floods the table with light, and an impact glows at 0.6x the muzzle's strength. (#4178)
- **Generated battlefields.** A 4 x 4 ft table can now be laid with a board the game builds itself: Tiefwerk for Grimdark Future: Firefight and the ruined town for Age of Fantasy: Skirmish. The setup offers the board as one way to lay out the table, the card waits for its kit to download and shows the progress, and Create table lays the board with its own Front Line deployment. The board owns its footprint, so the table's own ground relief and grass no longer show through it, and the view opens framed on the whole board. (#3094, #3101, #3102, #3283, #3420, #3850, #3853, #3883, #3887, #3902, #3907, #3976, #4114, #4140)
- **Share a board by its code.** Every generated board has a short code (TW-... or RT-...). Copy it, and paste a code in the setup to lay that same board again; a code from another version or another game is refused with a plain reason. (#3845, #3887, #3981)
- **New board until you like it.** Before any unit is on the table, a New board button draws a fresh board. (#4052)
- **Boards stay in saves and online games.** A save keeps the generated board and a joining player receives it too. A board this build of the game would make differently is laid from the layout the table carries, and one that cannot be laid says why. (#3859, #3869, #3995)
- **The rules know the board's height.** On a generated board a jump, a fall and a push off a step roll their dice on the board the player sees, and in the skirmish games a ruin's upper floors are ledges too. Mission markers are never placed inside a solid house. (#3722, #3875, #3950, #3959, #3992, #4003)
- **Model bases show the ground they stand on.** A miniature on cobbles or on a metal deck now shows that surface on its base instead of grass. (#3661)

#### Tiefwerk

- **A four-tier undercity.** Ground, decks at 3" and 6", and a few towers at 9". The only ways up are ladders; every other edge is a cliff. (#3094, #3121, #3138)
- **Its surface.** Wet concrete with puddles, rusted plate decks, roof slabs, chipped hazard bands, worn paint, pipes with flanges and valves, crates, barrels, drain grates, sodium lamps, railings and kick plates. Every block edge catches a thin worn highlight, and urban debris lies where the table's grass would be. (#3118, #3119, #3126, #3127, #3129, #3135, #3136, #3158, #3176, #3186, #3217, #3231, #3235)
- **Its landmarks.** Storage tanks with a pipe manifold, a lattice crane, a pump house with a roof housing of its own, and a toxic sump, each as a mirrored pair so both sides get the same board. (#3139, #3140, #3171, #3182, #3216, #3580)
- **Toxic sumps.** The acid pools get a kerb, slow ripples, depth, scum and bubbles that rise and burst instead of flat green discs. (#3166, #5069)
- **Mist, fog and steam.** A ground fog veils the board and a low mist drifts over the acid sumps (off on the lowest graphics settings and in calm mode), the lamps glow in it, and the wall vents breathe a soft volumetric steam. (#3169, #3680, #3691, #3696, #3985, #3986, #3994, #5134)
- **It lies on a game table.** At every quality preset the board lies on dark metal plates that fade into black a few feet beyond the board's edge. (#5253)

#### The ruined town

- **A whole town board.** Streets of setts and worn earth, city walls with towers, a market square, gardens and yards, intact houses and ruined shells, mirrored so both sides get the same town. Terraces and free raised runs are ruined shells too, and the towers carry a heavier broken crown. (#3243, #3244, #3268, #3280, #3335, #3336, #3337, #3339, #3582, #3641, #3647, #3658, #3723, #4154)
- **Streets and ground.** Worn setts and flags with mud, puddles and damage where their cause is, stone walls broken into courses with rubble in lifts, tower quoins and darker wall feet, moss on the earth instead of the stone tops, and a dark plank table that fades into the dusk. The biome's own grass and puddles stay off the town board. (#3288, #3291, #3295, #3312, #3313, #3330, #3333, #3345, #3400, #3402, #3404, #3407, #3416, #3419, #3577, #3583, #3585, #3591, #3594, #3596, #3715, #5065)
- **Houses and roofs.** Half-timbered fronts as real timber, doors and windows, timber gables, snapped corner posts, taller broken gables and chimney stacks on the ruins, sagging slate roofs with one dull clay in five and no bright tiles, weathered merlons, an octagonal fountain basin, and one burnt shell per board half. (#3314, #3315, #3317, #3318, #3340, #3343, #3347, #3408, #3467, #3576, #3578, #3584)
- **A lived-in town.** Clutter and small story scenes at house and ruin feet (a toppled cart, a collapsed stall, fences, a woodpile), iron lamp posts with caged lanterns that never stand in front of an entrance and burn low beside a house, ivy on walls and towers, signs, flat litter on the streets, wall decals where their cause is, and crows, rats and drifting smoke. (#3299, #3303, #3326, #3328, #3334, #3351, #3579, #3586, #3595, #3632, #3633, #3636, #3656, #5074)
- **Gardens that grow.** Yards and plots carry grass and weeds with relief and colour drift, dense clumps in the green patches and weeds at every wall foot. (#3589, #3590, #3592, #3645, #3646)
- **The market square.** Its landmark is picked from the board's own seed: a fountain, a statue plinth, a collapsed monument or nothing. The fountain holds water that catches the moon and the lamps. (#5071, #3644)
- **Its sky and light.** Blue hour kept under every mood but Night, a moon or sun where the light actually comes from, stars, a moonlit cloud deck and horizon haze, ground fog that stays off the models, and lamps that light a soft pool and glow slowly instead of flickering. (#3305, #3284, #3587, #3598, #3600, #3616, #3618, #3626, #3627, #3629, #5066)
- **It lies on a game table.** At every quality preset the board lies on dark old wood that fades into black a few feet beyond the board's edge. (#5253)
- **Skirmish tables start at night.** Grimdark Future: Firefight and Age of Fantasy: Skirmish open at Night unless you have picked a mood, and both players see the same board under it. (#3608, #3622)

#### Rules at the table

- **Difficult terrain holds a drag at 6".** With Enforce Movement Limit on, a drag that touches Difficult terrain stops at 6" and the readout says so; Flying and Strider units are not capped. (#2691, #2706)
- **Dangerous terrain tells the truth.** The test counts the ground the models actually walked, a 6" Advance is not over 6" through a ruin, an idle Shaken unit wiped out by the test takes its morale test, and a regiment's wounds land. (#2947, #3033, #3225, #4479)
- **Clearer refusals and log lines.** A move stopped by the Difficult terrain cap says so instead of quoting the Rush allowance, and a Dangerous test caused only by an Unstable ruin says why it happened. (#3558, #3560)
- **The same spell does not stack.** Casting an identical spell on a unit that already has it refreshes the effect instead of adding a second one. (#3256)
- **Regeneration Buff no longer heals its carrier.** A unit that only grants Regeneration to another unit no longer rolls free regeneration dice when it is shot at. (#3156)
- **Bane counts from the unit.** A unit that carries Bane now bypasses Regeneration with its shooting, not only when the weapon carries it. (#2976)
- **Rules that need sight ask the board.** A rule that needs line of sight, such as a Mark placed against a target, no longer lands on a unit behind a wall. (#4355)
- **Teleported units keep their volley.** Ethereal units that teleport now shoot as they should instead of silently holding their fire. (#3543)
- **Reanimation revives stand on a legal spot.** A revived model no longer appears inside a container, a house, off the table or on another base; the revive searches a ring round the unit, never beyond a wall or a step, and spends the unit's members in the table's order. (#3382, #3390, #3392)
- **The closest valid target decides.** A charge's target is judged on the board before the move, Surge and Shred pay only against the closest valid target, a Versatile Warrior pick needs a charge at it, and the not-moved Stealth, Valiant and Melee Shrouding effects end once the unit or its target has moved. (#4081, #4088, #4089, #4091, #4093, #4095, #4099, #4101)
- **A charging flier stays off the wall.** A flier that charges now always ends its close-in on the table, never on a wall or a house. (#4131)
- **The defender answers a strike-back.** When a charge brings the fight to a human defender, the defender now answers the strike-back choice in the table's own prompt. (#3278)
- **Rule breaks are warned and allowed.** A human placement that breaks a rule (an Ambush arrival too close, a broken coherency, a Shaken unit that moved, a unit outside its deployment zone or a Scout placed early) now stands, with a line in the battle log and a short warning on screen, instead of being refused. (#4044, #4049, #4051, #4060)
- **Not-moved rules follow your own move.** When you move a unit yourself, the rules that depend on it not having moved this round (Guarded, Stealth, Valiant, Warding, Shrouding) now see that move. (#4073)
- **Last Stand.** A unit still held in reserve is not on the table, and every remaining reserve is lost as the mission says. (#4511)
- **Smash and Grab defenders get their objectives.** A human defender who chose Defend on an empty table now gets the D3+2 objective markers and the secret relic and trap. (#4984)
- **Solid generated pieces block the way.** Solid pieces of a generated board now block movement and deployment. (#5222)

### The computer opponent (NACHTMAHR)

- **NACHTMAHR plays by the same rules you do.** Every action the computer opponent takes — its move, its charge, its volley, its spells, the rules that fire before an attack (Mend, Breath Attack, utility buffs, Teleport), its Reanimation, and its Ambush and reserve arrival — is now settled by the same rules that settle your own game, at every table: a solo game, a game with two computer sides, a hotseat table on Automatic and the computer seat of an online room. Its charges fight with every unit rule, size, Dangerous test, cast and pre-attack ability, and its volleys from units with Tough, AP, Blast or Regeneration are resolved the same way. The battle log names every rule the melee applies, and a charging computer no longer teleports first. Your own units' moves and shots are unchanged. (#2736, #2747, #2752, #2864, #2887, #2937, #3043, #4288, #4292, #4296, #4302, #4304)
- **Every spell NACHTMAHR casts is settled by the same rules.** A caster that charges, carries a pre-attack ability or follows a Surprise Attack now casts with the same dice, lines and tokens; a spell that cannot be resolved still casts on the table, and its unit's shooting is resolved afterwards instead of being held. In an online game with two players against NACHTMAHR, each player may spend tokens against its spell, each on their own machine.
- **Your spells are settled by the same rules, and you may still shoot after a cast.** At every seat (against the computer, hotseat on Automatic, online on Automatic) your cast, its boost, the opponent's interference and the spell's damage go through the same rules, which pay every token once. A spell is measured from where your caster stands when it casts, even after it moved. A shot after a cast in the same activation is no longer a free dice roll: it is resolved with the spell's effect in place. A spell that cannot be resolved is refused before any die, with the reason, and nothing is spent. Spell damage now also honours Pierce, Smash, Demolish and Scourge and the target's Armor, Guarded, Fortified and growth markers (Shielded never counts against spells). The table's own cast resolution is gone: there is no switch back.
- **Your own shots, casts and move-through strikes are settled the same way.** A hotseat table on Automatic now resolves through the game's own rules by default; a player's Auto verb shot (Advance & Shoot, Quick Shot after an Auto Rush) and a player's cast are resolved from where the models actually ended; a player's unit that moves through an enemy with Crossing Attack now rolls that mandatory attack, and Strafing is settled the same way and cannot spend or log its strike twice. (#3541, #3542, #3495, #4305, #5151, #5156, #5164)
- **Activations are explicit, and a move is checked by the rules.** Against the computer, and in an online room set to Automatic, a unit of yours is activated with the card's Activate button before it can be dragged, shoot, cast or spend its Speed Feat. Cancel takes the activation back until the first die is rolled (the Speed Feat tooltip now says so), and End ends it. The Movement selector (Advance, Rush or Charge) is always on and the drag stops at its limit; the final positions are re-checked and an illegal move is refused with the reason. Online, both tables compare their state after each activation and correct a difference by themselves. Hotseat tables and Manual rooms play as before.
- **The old table-flow switch is retired.** The game ignores it, says so once in the battle log ("the old table flow was removed; the rules always run"), and plays through the shared rules. The switch itself will be removed in a later release.
- **What the game cannot work out is named, not guessed.** A volley it refuses is held with one battle-log line naming the reason; a player's shot it cannot take becomes a free dice roll you roll in the tray and apply by hand; a player's charge it cannot take is held and the activation stays open; and a pre-attack rule it did not resolve is named for the players. A volley or strike that was only refused over a wording gap no longer is. The owner of a unit with a wound choice is still asked which models take the wounds. (#3480, #3540, #4322, #4313, #4316, #4268, #2854)
- **Charges stop being refused for a few extra inches.** No charging model now walks past its allowance: a model whose shared push would have overshot slides back to the furthest point that still fits, and each model pays only its own snap, so a line a hair from its target that used to be refused now closes. The melee after it shows its phase cards and hit bursts again. (#2851, #2880, #2886, #4326, #4130)
- **After the melee, the pull-back and the Consolidation are their own moves.** The 1" step back when neither side is destroyed, and the up-to-3" Consolidation after one is, are no longer added to the charge and refused for passing 12". (#3557)
- **A melee winner's Consolidation heads for the objective.** The up-to-3" move after winning a melee now aims where it matters: the marker of a seize task, the garrison marker of a fight task, or the nearest worthwhile spot otherwise. (#3391)
- **Multi-model units pay for every climb inside their move.** Going up or down over a wall or container is movement spent, and the later stages of a move no longer hand it back; a unit that used to overshoot its allowance now stops where the rules allow. (#2608, #2617)
- **Flying units move like the rulebook says.** A Flying unit may fly over other units, friendly or enemy, and its landing spot is cut back along its own route to legal ground instead of finishing inside a wall or container. (#2639, #2827)
- **The computer skips the rough ground it can walk around.** On a long move it routes around Unstable ruins instead of crossing them for a Dangerous test, and it steps sideways around Dangerous ground it could skirt; a final trail that turns out to cross Difficult terrain is re-planned at 6" before the unit is placed. It also no longer picks a landing the game would refuse, so a unit no longer stands still for its turn. (#2825, #3103, #3124, #4994, #4335)
- **Impact hits are not parried, and Parry counts only where it exists.** The computer's estimate of a charge no longer subtracts Parry from Impact and Heavy Impact, and it counts Parry dice only for the models that carry a Parry weapon, so it charges Parry units and mixed units at their real worth. (#2657, #2668, #2670)
- **The Speed Feat is spent only when the unit actually moves, and Grounded Speed asks the whole unit.** A Speed Feat unit that ends up holding keeps its once-per-game feat; a human player's feat band stays printed until they spend it; and Grounded Speed reads whether most of the unit's models stand near terrain, as the rule asks. (#2688, #2689, #4443)
- **Rule names are matched exactly, so a label no longer grants a rule.** A rule that only labels a grant ("Relentless Mark", "Deadly Gaze", "Counter in Melee Aura") no longer counts as the rule for Immobile, Artillery, Counter, Relentless, Indirect, Takedown, Deadly, AP, Blast, Bane, Rending or Unstoppable, and "Indirect when Shooting" now waives line of sight for the computer's target choices. (#3157, #3159, #3163, #4515)
- **The computer measures on the right board and keeps units together by the right distance.** Its judgement of an escort or extract objective now uses the board of the game being played instead of a fixed size, and it keeps a unit together by its army book's coherency distance: up to 9" in Firefight and the large games, 6" in AoF: Skirmish. (#3847, #3882)
- **A unit no longer holds for rounds because the placement check broke it apart.** When a fix would break a unit's coherency, the check now tries a smaller fix first and keeps it when the unit stays in coherency, so a unit that used to give up its turn moves again. (#2839, #2842)
- **A computer move ends where the rules left it.** The slide of a computer move now stops every model on the spot the game placed it, instead of on the last point of a re-drawn route, so models no longer creep off their legal spot. (#3168)
- **NACHTMAHR's look-ahead takes casualties in the table's order.** Its look-ahead used to remove casualties in list order because it got no per-model kit data; it now gets each model's kit, so its choice matches the table. (#2648)
- **Deployment is clean and faces the right way.** NACHTMAHR no longer stacks units on one spot or tears cavalry on oval bases, its round-base models face straight across toward your zone, and with Custom Zones it deploys inside the zone you drew in its colour. Your side choice now follows the seat colour, and both zones are shown while the winner chooses a side. (#4365, #4683, #5219, #4875, #4869)
- **A placement outside the rules stands with a warning instead of being refused.** A Scout within 9" of an enemy, and a unit placed outside its zone during a guided solo deployment, are now taken with a warning line and a toast, like on a hand-placed table; a mission with its own phases still refuses a unit placed outside its zone. (#4064, #4066)
- **Start and Next Round respect where the game is.** Start Deployment can no longer reset the mission during deployment or mid-battle; a solo round cannot be settled before deployment ends; Start names the units still on the tray first; and a finished solo opponent step no longer takes clicks. (#4262, #4871, #4868, #4867)
- **The Solo card in the table setup picks NACHTMAHR's army.** Choose its faction, points and seat right on "Who is at the table?"; the army import shows your recent lists, links to Army Forge and offers a way to NACHTMAHR at an offline table; the picker offers only NACHTMAHR at full strength instead of named difficulty grades; and a default opponent that is still loading says so. (#3830, #3897, #4671, #4824)
- **The table shows your own army, and names the one it could not load.** The solo Units tab now shows your units instead of the computer's cards, and a missing opponent army gets its own "Retry" button in First Steps. (#4887, #4823)
- **Saves survive the middle of a computer turn.** Loading a battle rebuilds NACHTMAHR's reserve list, resumes a pending Ambush or Reinforcement decision before the round opens, resumes an interrupted computer reply instead of handing play back, and closes an open activation before the round autosave. (#4860, #4862, #4974, #4822)
- **The table stops when the game is over.** Activations, shots and the computer's replies stop at the result, and the top bar reads GAME OVER instead of a turn while you can still select and inspect units. (#4971, #4992)
- **Reinforcement says 9", as the 3.6 books do, everywhere.** The promise in the battle log, the tooltip, the arrival line and the placement prompt all say "fully within 9" of a table edge and over 9" from every enemy", and the band is 9" in the Skirmish and Regiments maps too. (#4342, #4346, #4351)
- **An Ambush unit is placed from the tray again.** Dragging it no longer asks you to Activate it first and no longer bounces back; and a human arrival refreshes the placed bases and the enemy ring before the computer places its next reserve, so arrivals no longer overlap. (#4380, #4584)
- **A transport loads and unloads sensibly.** The computer counts a transport's spaces rather than whole units when it fills one, so multi-model cargo leaves nothing behind, and a passenger's volley after leaving the transport is resolved from the exit spot instead of treating the ride as movement. (#4315, #4808)
- **Mend and Breath Attack roll once per activation, and the round start runs its steps.** An activation the game settled by its own rules no longer mends or breathes a second time on the table, the both-computer round start walks the VIP Escort marker, and the hotseat Automatic round start ticks Growth markers. (#4277, #4516, #4517)
- **Spell lists and the spell economy follow the 3.6.1 books.** The spell lists of GF, GFF, AoF and AoFS are taken from the 3.6.1 army books, army books that 3.6 renamed resolve their spells again, the computer no longer pays a boost for a spell effect its target already has, and a human caster's tokens stay spent after a failed cast. (#5070, #3098, #4669, #3554)
- **Small rules that grant extra attacks now apply.** A human attacker chooses how many Precision Spotter markers to remove, a joined Hero's Growth markers add AP to his own ranged attacks, a shot's spent weapons are named once per volley, and a revived model stands on a legal spot in coherency, with the rule checked on every model of its unit. (#3483, #2977, #4893, #4155)
- **Regiments and joined Heroes behave.** A landing on an Age of Fantasy: Regiments unit goes on its wound pool and takes the back row first, a Hero joins only where its book allows and otherwise deploys as its own unit, and the computer still plays a unit that joins after the game started. (#4436, #4349, #4135)
- **A refused shot says why, and Cancel really cancels.** A shot declared with the Charge selector or with no movement mode is refused with a short toast and nothing is rolled; right-click, Escape or the unit card's Cancel during target selection now aborts the shot instead of firing at the first target. (#3526, #3556)
- **A Rush picked before Activate is kept, and the drag band tells the truth.** Dragging 10" in Rush is no longer refused at 6"; the band shows 6" while the move crosses Difficult terrain, instead of refusing the drop afterwards. (#3555, #3561)
- **Small solo-table fixes.** A model dragged by hand across several pick-ups now counts all of that travel, and the "hits it before it acts" note appears only for the enemy the move actually heads for. (#5062, #4667)
- **"Place for me" after a fall.** While a fall locks the end of an activation you can let the game place the rest of the unit, and a computer unit that fell takes that placer at once. (#3785)
- **Computer turns come quicker.** The computer reuses the line-of-sight answers it has already worked out within one decision, so fewer turns make you wait. (#5084)
- **Decision labels name the right rulebook.** The rule citations in the computer's decision labels now name the game's own system and version, so a Firefight, Skirmish or Regiments game no longer says "GF"; the charge and Hold-only refusals, the climb note on a move line and the Caster lines ("within 18"") follow the same citation. (#2607, #2616)
- **A game without its rules says so.** If the game's rules are missing, it tells you and offers no computer or Automatic play instead of failing mid-volley. (#2865)
- **A shot at a unit whose models are all dead resolves against its joined Hero.** A single volley and a split-fire group now use the Hero's Defense, models and wounds, as the table already does, and the battle log names the unit the shot is aimed at. (#2928, #2953, #3062)
- **A Piercing Tag marker is used up by the volley that resolved it, and the battle log says so.** Against the computer and in an online room set to Automatic, a unit with markers on it kept them after being shot (the +1 AP applied again on every later volley) and no "token spent" line was written. (#2870)
- **A buff that applies "once" is used up by the shot or the morale test it was meant for.** Against the computer and in an online room set to Automatic, a spell effect that gives +1 for one attack, or +1 to one morale test, stayed on its unit after the shot or the morale test the rules resolved, so the next one used it again. It is now spent right after, and the battle log says so. (#2803, #2804)
- **The wound-allocation choice is back when the computer shoots a unit with mixed weapons.** The computer's volley at your unit landed its casualties without asking you, so a squad with different weapons or a Tough model lost models you did not pick. You click your own casualties again, and the battle log says when the table resolves such a volley. (#172)
- **A unit loaded from an old save is shot at by the rules like any other.** A unit saved before the army-list profile was stored (or a hand-written one) kept the old, slower path when it was the target of a volley. A unit with no Quality or Defense at all is not a valid target there: the battle log says so and nobody shoots it. (#2867)
- **Fast AI is remembered.** The Fast AI setting stays as you left it across loads and new tables. (#5236)
- **NACHTMAHR's army names are English.** Its army names drop the German strength word. (#5240)
- **Next Round closes NACHTMAHR's explanation, and the view comes back to you after its turn** unless you moved the camera yourself. (#5247)
- **A Regiments block the computer moves keeps its tray.** When NACHTMAHR advances, rushes or charges with an AoF: Regiments unit, the block's tray now moves with its models, so the next casualty no longer snaps the block back to where it started. (#5270)
- **NACHTMAHR's units offer no Activate or Remove on the wheel.** The right-click wheel greys Activate, Remove and Delete on a unit the computer plays and says why in the tooltip. (#5250)

### Armies and factions

- **A rebuilt army import window.** "Bring your army." opens as one wide sheet: the share-link field comes first, the player choice is the pair Player 1 (Blue) | Player 2 (Red), and the preview shows one row per unit with its model count and points, with quality, defence and weapons in the row's tooltip. The last five imported lists are kept on this computer for quick reloading, Enter in the link field never imports the same list twice, and the opponent line carries NACHTMAHR's shield. (#3753, #3806, #3870, #3880, #3889, #3933, #3947, #3975, #3997, #4021, #4877)
- **The import says what went wrong instead of half-loading a list.** A malformed unit row is named by its row number, a cancelled load no longer takes over a reopened window, the preview stays tied to the link that loaded it, a share link without a list ID says so, and a list over its own points limit shows an amber warning (it still imports). A missing points total reads PTS UNKNOWN instead of 0. (#4874, #4885, #4883, #5127, #4897, #4899)
- **Replacing an army behaves.** The old army leaves only when the replacement is complete, a seat that holds models but no local list asks once before its models are replaced, and online only the owner of a seat may import into it. (#4880, #4954, #4892, #4918)
- **A refused opponent list no longer announces the opponent as ready.** (#4882)
- **Spawn and Split find their target even when the book names it in the plural.** (#5078)
- **Units show their real miniature more often.** A plural or spelling difference no longer leaves a placeholder, a variant without its own sculpt uses its family's model, and the Firefight and Skirmish books now find their faction's miniatures too. (#5113, #5118, #5123)
- **Bikes and steeds show their mounted model and face along the oval base.** (#5120, #5124)
- **The same model keeps the same size in every game system.** A shared sculpt is no longer taller in Firefight than in Grimdark Future. (#5122)
- **Miniatures take their base size from the army book.** Instead of an estimate, Tough 3 infantry now stand on their 25 mm bases. (#5109)
- **A Deadly kill no longer drops the target's to-hit penalty.** The weapons still to fire in the same volley keep it, so a Stealth or Evasive target keeps its penalty against the rest of the shots. (#3534)
- **Parry dice come only from the models that carry the Parry weapon.** (#2642)
- **A weapon carried by fewer models than the unit has fires its share of attacks.** Before, it fired nothing. (#2760)
- **A charging model no longer slides past its charge distance:** a 12" charge ends within 12" (6" through difficult ground). (#2876)
- **Line of sight stands models on the free floors of ruins and shelves.** A model that ended its move on an upper floor is no longer treated as standing on the ground. (#4397)
- **In a human volley, the tracers and the split-fire weapon choices now match the weapons that actually fire.** (#4373)
- **An imported 3.6 list that still uses an old army-book name resolves its faction rules.** Before, it resolved none. (#3107)
- **Dragging a unit together with a slower joined hero now stops at the slowest model's move.** (#2693)
- **Reopening a battle no longer throws errors while joined heroes are still being reattached.** (#4878)
- **Redrawing a movement ring after a Speed Feat now clears correctly.** It no longer leaves errors in the log. (#4833)
- **The cast die in the battle log reads "casting attempt".** It is no longer logged as "1 hit", so it is not confused with the spell's attacks. (#4666)
- **The morale message for a single model says "at half its tough value or less".** (#4863)
- **The army book's spell effect text now appears before any interference decision.** It shows in the battle log and the interference prompt. (#4686)
- **Saving, loading or clearing the table during the army's 1.5-second spawn drop no longer throws errors or saves models in mid-air.** (#4684)
- **Weapons inside upgrade items.** A model that takes an upgrade item now carries the weapon printed inside it, for example drones, mounts and songs. (#5213)

### Game setup and deployment

- **A new numbered setup flow.** Preparing a table now starts with "01 Choose a game system": five cards, one per system, each with its name, whether it is Battle or Skirmish and the board it starts on. Biome and size follow as steps 02 and 03. In a tall window a framed card on the right summarises system, biome, size and opponent, the chosen card carries a gold tick, the header carries a trail of the menu above and a "Back to main menu" button with its Esc key, and the step headings are bigger, with the number in gold and a short hint; in a short window the three choices stand in the footer. The key legend shows Tab for the next step, the arrows to choose, Enter to create the table and Esc to go back, and Enter creates the table when the choice is valid. (#3240, #3727, #3732, #3867, #3884, #3905, #3913, #3978, #4020, #4032, #4033, #4035, #4050)
- **A new table setup.** Preparing a table walks through who is at the table, then how the table is laid out: solo against NACHTMAHR (pick its faction, points and seat), two players on one screen, or an online room. The chosen opponent travels to the table, the setup remembers the last opponent, the table takes the layout the setup chose, and the six biomes stand in one row. The game menu's AI Opponent button is gone; to play NACHTMAHR with a list of your own, tick "AI-controlled (Solo)" when you import it. (#3774, #3811, #3823, #3825, #3826, #3827, #3828, #3834, #3836, #3837, #3839, #3873)
- **You pick the game system when you set up the table.** The table setup has a **Game system** row (Grimdark Future, Grimdark Future: Firefight, Age of Fantasy, Age of Fantasy: Skirmish, Age of Fantasy: Regiments); the last pick is remembered. It decides what is on offer, never a rule: the board size the setup starts on (4 × 4 ft for the two skirmish games, 6 × 4 ft otherwise; you can still pick another size), the biomes (no urban ruins or alien jungle on a fantasy table), the free terrain shelf, the "Blocker" label and stone look of the grid editor's container type on a fantasy table, a wreck that leaves blood instead of oil there, the army lists of the computer opponent dialog (exactly the lists of the table's system), and the deployment styles printed for the board. A table already built, a save, or a piece a peer sends is always drawn and played as it is.
- **A list of another game system is refused when you import it.** The table's system is set first; a list of another system is refused at the import, with one line naming the list and both systems, before anything is placed. A table with no system yet (an old save, the tutorial) takes the system of its first list. The system can be changed in the map editor while no list is on the table, travels with the save, and in multiplayer belongs to the host: it reaches a joiner before the first list does and a guest cannot change it. The game shows it as a small chip beside the rules chip.
- **The unit switch is a pair of buttons.** The old dropdown for table units is now an "Inches | Centimeters" pair, with the chosen one in gold. (#3669)
- **Step 05 "Lay out the table".** A new page in the setup lays out the terrain before the table is created: the earlier steps fold into rows with a "Change" link, a choice of Empty table, Auto-Generate Layout or Load a layout, a top-down picture of the board with a legend of terrain types and a coverage line, the layout editor's own guideline lines, and buttons for Generate again, Point Symmetry (Mirror) and Edit in the layout editor. Deployment zones can be picked or drawn and mission objectives placed from here, and Esc in the editor now closes the editor instead of the layout page beneath it. (#3781, #3788, #3794, #3798, #3804, #3808, #3814, #3816, #3846, #3890, #4258)
- **A real preview of your table.** The layout step shows the real table from above under its overlay, with the editor's picture and its caption on the board; on a generated board it draws the board's own top-down picture under zones and objectives, built in the background so the menu does not freeze. (#3920, #3953, #3974, #4146, #4147, #4149, #4151, #4156, #4161, #5110)
- **Terrain or zones.** The setup's overview map has a Terrain / Zones switch, with the true objective and deployment zones in both views. (#5108)
- **The "Who is at the table?" page.** The opponent page now has its own right-hand summary card, a row that leads on to laying out the table, taller opponent cards with larger names, and the chosen card in the lighter fill the design shows; its summary rows and small type match the rest of the setup. (#3832, #3838, #3874, #4004, #4007, #4016)
- **Smaller tables are their own games.** Grimdark Future: Firefight and Age of Fantasy: Skirmish no longer ask for a biome: they lay their own board, the later steps move up one, and their army lists resolve from the book index without the network. (#3684, #4140)
- **Fantasy tables get fantasy terrain.** A fantasy table draws a thorn field, a sinkhole or a stone circle instead of a sci-fi minefield, is offered only the biomes and terrain its game system offers, and the map editor uses each system's official terrain minimums. (#3228, #3229, #3260, #4832)
- **4 x 4 tables answer their missions.** A 4 x 4 ft table reads its own deployment styles and uses the mission zones the mission text describes instead of falling back to a front line. (#3204, #3263)
- **The setup fits small windows and every UI scale.** At 1280 x 720 and at every UI scale up to 2.0 the setup pages now fit the window: the title and header stay on top, long opponent names are shortened instead of pushing "Change" out of its row, the layout page's column stays left of its card, and nothing runs under the key legend. (#3818, #3855, #3931, #3939, #3942, #3949, #5146, #5215)
- **The setup fades straight into the loading picture.** Creating a table no longer flashes a flat grey or house-coloured frame; the setup crossfades onto the loading picture. (#3956)
- **The deployment roll-off is a step you see, and each player rolls their own die.** Start Deployment now opens a roll-off strip with one gold Roll off button; the two dice drop into the real dice tray and the purpose line shows both results, with a tie shown before rolling again. In hot-seat each player presses for their own die and online each player rolls once, and the dice and the winner are the same as before. (#4172, #5112, #4359)
- **Deployment order is watched.** The side that places first is taken as the roll-off winner, and a side that places twice in a row out of turn is warned in the battle log. Confirming several new units with one click now also explains that all stay while the opponent places one. The Start Game shortcut now honours the roll-off winner instead of dropping into play with the guide still open. (#4067, #4870, #4985)
- **Deployed units stand where the game checked them.** A deployed unit now stands on the exact formation that was tested against its zone, so bases no longer cross a zone line or overlap each other on the table, and every base must sit fully inside the deployment zone. A placement that pushes a base past the limit is now warned and allowed, and in the same update every charging model closes in on its target by its own route and a target piles in up to 3". (#3683, #4110, #4211, #4495, #4938)
- **Deployment distances measure units on the table only.** Models still on a side's tray no longer count for the "within 6 of a friend" and "more than 12 from enemies" rules, so a mission's first unit can be placed normally and the ground near a tray is no longer refused. (#4392)
- **Mission reserves arrive and land correctly.** A human reserve placed outside its marked zone, too close to an enemy or with a base over the zone line now stands with a warning instead of being refused, and a landed reserve is an ordinary unit again, so a destroyed Last Stand attacker comes back as the rules say. (#4508, #4512, #4518)
- **Ambush arrival rules are applied unit by unit.** In hot-seat and online play a Reinforcement copy is now placed as the whole unit or not at all, an arriving Infiltrate unit is no longer warned for its legal 3" distance, a wider Repel Ambushers ring is applied, the warning fires at exactly the 9" limit, and the arrival prompt shows each reserve unit's own distance instead of one blanket figure. (#4417, #4488, #4920, #4990)
- **A unit inside a transport rides as cargo.** A unit inside a transport casts no arrival ring and is no longer set aside as its own reserve, so it rides as cargo as intended. (#4502, #4503)
- **The legal areas are drawn on the table.** During the Scout stage the board shows the extended Scout area and red rings around enemy units a Scout must keep away from, and while the Ambush prompt is open the no-go areas are drawn in red, follow the reserve unit you select, and cut out your own Ambush Beacon's circle. (#5068, #5179, #5183, #5187)
- **Each picking aura has its own buttons at deployment.** Aura picks that grant an effect to other units now get their own pick buttons on the unit card, with a "Same units as above" shortcut, and clicking a model now checks the aura you actually picked instead of the default command group. (#4084, #4936)
- **The top bar says what the computer just did.** When NACHTMAHR places during deployment, the top bar shows one line naming the unit or units with a short highlight, instead of a separate floating announcement. (#4677)
- **The deployment zones checkbox matches what is shown.** After loading a saved table or joining a game, "Show Deployment Zones" now reflects whether the zones are on the table, so the first click no longer leaves the zones visible with an unchecked box. (#4741)
- **Point Symmetry is on the Objectives and Deployment tabs.** The mirror setting can now be changed from all three layout tabs, custom deployment zones follow it instead of their own checkbox, and an objective at the table centre stays single instead of being mirrored onto itself. The Objectives tab also counts the objectives it draws. (#5064, #5114)
- **Duel objectives are placed before deployment.** Choosing Duel now puts its objectives on the board before guided deployment starts, so the game no longer reaches turn one with an empty board; a layout you prepared yourself is kept. (#4987)
- **VIP Escort is clearer and follows the full table edge.** The VIP Escort prompts are English only, the defender may start within 6" of any table edge and the objective must finish near the opposite edge, the side choice waits until the VIP marker is placed, and the opening prompt names the role that really deploys first. (#4113, #4996, #4989, #4991)
- **Mission points advice uses the side the human plays.** When the computer takes the Blue side, the mission picker now bases its opponent-points recommendation on the human's list instead of the computer's. (#4894)
- **No more phantom climb lines during deployment.** Dragging models onto the table while deploying no longer writes "climbs over 3, impassable" into the battle log. (#2833)
- **The deployment hint names the right menu button.** The hint now points to "Map Layout...", the button that actually opens the editor. (#4835)
- **Deployment: a selected own Scout shows its band.** On a table without a computer seat, selecting one of your Scouts during deployment draws your deployment zone grown by the Scout band, with gap contours around the other side's units that are not Scouts; online, only the owning player sees it. (#5193)
- **Setup fixes.** The back button works and names the page it returns to, Custom Zones opens the editor on drawing zones instead of with a ruin on the cursor, objective marks sit on the table, the editor's zone choice follows the setup, a table-size change resets a hand-edited layout and says so, the Opponent page's key legend says what Enter and Esc do, and the main page fits the window at every UI scale. (#3854, #4142, #4145, #4263, #4829, #4844, #5103, #5141, #5218)
- **The Ruined Borderland ready-made table is gone.** It is no longer offered in the table setup or the map layout editor; a saved setup that named it opens an auto-generated table instead and says so once in the log.
- **The Scout overlay is clean.** The Scout placement overlay no longer draws a band of its own numbers. (#5190)
- **A hand-placed unit is judged against its drawn Custom Zone.** (#5224)
- **First Steps "Deploy and start" opens guided deployment.** (#5241)
- **The import preview names the rules edition each system plays.** Firefight and AoF: Skirmish lists show Core 3.6.1 + Book 3.6.1 without a warning; an AoF: Regiments list shows Core 3.5.1 + Book 3.6.1 with a warning that this build plays the 3.5.1 Regiments rules; the HUD says the same. (#5256)
- **The deploy hand-over box stays off the board.** A unit card resting at the right edge no longer lifts the box onto the table. (#5244)

### Menus and settings

- **The boot splash carries the signature rule and the tagline.** Under the wordmark is a gold-to-accent rule and "TABLETOP FOR ONEPAGERULES". (#3758)
- **A new start screen.** The game opens on a wordmark boot splash in the house colour that carries straight into the menu, over a lit and closer hero backdrop that gently breathes; the wordmark and rows then arrive once in a short animation, and the lowest quality preset shows a finished backdrop still instead of an empty sky. (#3648, #3699, #4047, #3654, #3698, #3714, #3668)
- **A main menu you can read.** Larger, better-weighted type set as the design sheets set it, drawn icons in place of missing text characters, a hover that no longer blurs the text, Enter and Esc key hints, rows at a steadier pitch, the gold main row ending in its Enter cap, gold corner brackets on the Continue card, and Settings as a fifth row of the list. (#3655, #3663, #3675, #3716, #3719, #3739, #3744, #4010, #4011, #4024, #4027, #4030, #3682, #3952)
- **The menu's backdrop is a whole board.** The main menu shows the whole 4 x 4 ft board from above as one lit object on a table in the dark, with both forces deployed and dice on the wood; the view slowly closes in on the squads in the middle and opens again (not with Reduce Motion), and on Low the board keeps the two squads and the terrain round them only. (#5020)
- **Sub-menus that open where you expect.** The Play online / Learn to play / Help panel opens right beside the list with its full descriptions, and slides and fades in and out. (#3657, #3706)
- **The Continue card tells you what you continue.** It now shows the game system, round, biome and table size of the save, in a tighter card with a readable date. (#3707, #3748, #3713)
- **A first launch opens on the menu.** New players land on the menu instead of the release notes and are pointed at Learn to play with a "NEW HERE?" tag; the notes still open by themselves after an update. (#3679, #3747)
- **A What's new card.** The menu shows a card with the first highlight and a "Read" link that opens the release notes, plus a scene line naming the table on the backdrop. (#3755, #3929, #4031, #5205)
- **Release notes and update windows, redrawn.** The release notes fit their cards and end in one Close with its Esc key, the update prompt is compact with Later and Update & Restart, the update shows a real progress bar, and the notes are English only with no language switch. (#3756, #3955, #3993, #3746, #3750, #4111)
- **Every menu window in one house style.** Windows have a single title, a dimmed and blurred backdrop, round corners without a grey square behind them, full-size buttons, a 32-pixel close box, and type at the menu's own scale; the credits read in full, and the settings and save sheets get the drawn 44-pixel close box. (#3688, #3856, #4045, #3649, #3930, #3738, #3687, #4014, #3906)
- **Cards and notices.** Quit, the notice that the rules did not load, "Auto-update unavailable" and "Report a problem" are now the house prompt cards, with Enter/Esc keys and a fade-in; the report names the folder and file instead of your full home path, and the rules notice wraps instead of running off the screen. (#3672, #3678, #3749, #3708, #3982, #3666)
- **Sounds and motion.** Buttons play their confirm and back tones again, panels and sheets have their own soft sound, Continue, Create table and Join play a short commit beat before the screen changes, and the menu music fades out when the table loads and lowers while a window is open. (#3650, #3701, #3702, #3726)
- **Trial by Fire fits the window.** The lesson window is now a readable, scrolling panel instead of one taller than the screen. (#3652)
- **Footer and page fixes.** Footer links keep their last letters on hover, the online hub's buttons and room rows match the sheets, the refresh icon is centred, the list's info line has its (i) mark, and page headers and the quiet Learn track read as drawn. (#3665, #3844, #4017, #4012, #4025, #3915, #3991)
- **A controller can confirm and go back.** In the menu, A confirms and B goes back, alongside Enter and Esc. (#3694)
- **Table setup follows the sheets.** The system card's family line is tracked, the Inches | Centimeters pair sits in the size row, the mirror switch stands before its words, and segment groups (Quality, the player pair, deployment zones, the units) are drawn as one joined control. (#4034, #4006, #4013, #4005)
- **Settings, rebuilt as six pages.** Display, Graphics, Audio, Gameplay, Accessibility and the Lighting lab, each with its own heading and one row per setting with a line of help; the sheet opens at the mockup's size with a headed rail, page rows with icons and a gold tick, and its controls styled as drawn. (#3662, #3673, #3686, #3866, #3763, #3764, #3980, #3954, #4015, #3743, #3754, #3692, #3721, #3720)
- **Settings no longer jump under the mouse.** Scrolling the list with the pointer over a slider no longer changes it, and every control keeps its whole border inside its row. (#3653, #5115)
- **Settings look and controls.** One joined group for Quality, full-height dropdowns, drawn switches and sliders, the menu background row on Graphics, the rail set off, close boxes in the corner, per-cent volumes with the dB as a tooltip, and check boxes with a fine rim that keeps its contrast. (#3898, #3762, #4048, #3990, #3996, #3690, #4046, #4170, #3983)
- **Reset this page.** Display, Graphics, Gameplay and Accessibility each get a Reset button that asks first and puts the page back to its shipped defaults. (#3695)
- **A quality preset in Settings.** The five presets are a row in Graphics, and the in-game dropdown now follows a preset set elsewhere. (#3685)
- **The UI Scale asks before it applies.** Moving the slider proposes a scale, Apply sets it, and a 10-second "Keep this scale?" card reverts unless you keep it; Settings and the help page also fit the window at every UI scale. (#5107, #5136, #5121, #5128)
- **The UI Scale slider previews the change with a ghost of the UI.** While the slider stands at a value other than the live scale, a faint picture of the whole UI at that scale covers the screen; Apply, Cancel or a return to the live value fades it out. (#5178)
- **The join code reads as a code.** The "Join with a code" field shows uppercase letters and digits as ABC-123. (#3724)
- **A real save list.** "Load game" opens a list of your saves, newest first, with each save's system, round, biome and size, a message when you have no saves yet, and "Browse files…" for anything else; the list fits the window at every UI scale and a chosen row keeps its height. (#3765, #3768, #3772, #3776, #4018, #5125, #5216)
- **Saving is safer.** A save is now written next to its file, checked, and only then put in place; a failed write keeps your previous save instead of truncating it and reports the failure, the autosave no longer captures a half-loaded table, and saving mid-activation restores that activation from its start. (#2718, #2716, #2820)
- **A damaged save file no longer wipes the table.** Loading a file whose sections have the wrong shape (for example a broken table, unit list or model position) is refused before anything is cleared, with a message that the file is damaged. Before, the table was cleared first, also for every guest when the host loaded, and the load then failed halfway. A file whose object counter is not a number, or whose position or rotation list has fewer than three entries, is refused the same way. (#2712, #2721)
- **Saving warns and loads clean.** Saving an unfinished activation warns you what will be undone, autosave names fit on one line, and a save left with a spell waiting for a target releases that targeting on load. (#4855, #4858, #4853)
- **The menu refuses saves it cannot open.** Load, Browse files and Continue check a save before leaving the menu; an incompatible save is refused with a dismissible reason, and Continue skips it for the next playable one. (#4849, #5159)
- **Missing miniatures are fetched before a battle.** Opening a save now downloads its miniatures first; if a download fails, the game says so and the table stays playable. (#4956)
- **The HUD arrives piece by piece.** When the table is revealed the HUD fades in part by part instead of as one block, and the First steps card follows with its three numbered lines, a close box, and long faction lines that stay inside it. (#3812, #3800, #3805, #4947, #4116)
- **The side menu and chat.** The game menu's close button stays reachable while its rows scroll, the menu reverses cleanly from a mid-fade press, its scrollbar is centred, and the chat panel docks in the corner and slides beside the open menu. (#4629, #4632, #5102, #5104)
- **Clearer guidance while you play.** A Rush that cannot shoot now explains why on its wheel option before you pick a target, the Fight prompt names both ways to cancel, the charge card explains how to fight, the wheel's action reads "End activation", the activation hint clears when the unit starts, and the Fatigued chip explains the melee rule. (#4898, #4840, #4888, #4884, #4973, #4957)
- **Cards and readouts keep out of each other's way.** The combat card sits beside the open battle log, wider melee results stay clear of the dice tray, action and warning notices replace each other instead of overlapping, the separation readout faces the camera and clears after a charge, and the automatic one-inch pullback no longer warns you as if you had moved. (#4838, #4891, #4896, #4834, #4902)
- **The enemy card no longer spends the computer's turn.** Inspecting a NACHTMAHR unit can no longer mark it spent; the game points you to the separate Activated chip instead. (#4889)
- **Rounds and game over.** The round button names the final round correctly after a load and becomes "Game over" once the result is recorded. (#4861)
- **Warnings and the opponent list.** A stale table-size warning clears when you generate a compatible layout, and an unreadable opponent list names NACHTMAHR and suggests another list. (#4843, #4879)
- **Game over says which markers survived Sabotage.** The summary and log state the deciding condition and each side's marker status. (#4960)
- **Game School keeps its text readable.** Drag distances stay upright, combat results sit beside the instructions, and the setup instructions stay clear of the map grid. (#4783, #4787, #4809)
- **Battle log text fixes.** The "takes N wounds" line counts Deadly wounds, casting lines state both the roll and the real base ("casts on 3+ (base 4+)"), repeated clicks no longer spam "Activate X first", same-named aura grants share one line, impossible saves read 6+, prompts say "an enemy", and a spell is announced once with its caster and targets. (#2826, #2831, #3562, #4673)
- **Rules that now name themselves in the log.** A player's Dangerous terrain test and a flyer's drop say so, a human unit recovering from Shaken after an idle activation is logged, the last activation is recorded before the round is handed over, Fearless reads passed or failed, and the volley reports the wounds that actually landed. (#3936, #4864, #4865, #4859, #4872)
- **The log stops lying about saves and losses.** Regeneration summaries count the wounds ignored, restored casualties are not reported as fresh losses, new entries carry the loaded round, and a revealed trap reports its hits once. (#4850, #4852, #4856, #4997)
- **Build info in the footer.** The main menu's footer can show the build id next to the version. (#5063)
- **Menu dropdowns take the thin chevron, and the Solo fields get the sheet's height.** (#3925, #4029)
- **Movement distance labels fade as one piece, appear once per unit along the rear edge, and no longer overlap in Game School.** (#4703, #4705, #4778)
- **Selected unit cards sit below the dice window.** They scroll inside their frame when tall. (#4848)
- **Spells on unit cards show their cost in tokens.** The cost now matches the picker. (#4886)
- **A battle that ends with no objectives left explains the result with the number of models that survived on each side.** (#4962)
- **Menu details follow the design sheets:** the way back keeps its whole label and its Esc key in one frame, the legal line and update prompt are tidied, the finale card carries a FINALE chip, the setup's board footprint is drawn at the sheet's size with inch labels in mono, and player labels on the deployment bands stay legible. (#3918, #4115, #4037, #5130)
- **The game no longer starts without its rules.** Every start writes a line to the log saying whether the rules loaded, and where they did not the start menu shows one card saying the rules are missing instead of the menu: reinstall the game from the releases page, and its one button quits. No table, save, lesson or online room opens, and the developer switch no longer turns the rules off. Release builds ship the rules. (#2619, #2623, #2865, #4286)
- **Terrain labels stay on their piece.** Rule text on terrain now wraps into a compact plaque that stays on the piece and on the table. (#3552)
- **Centimetre table sizes are symmetric.** On 180 x 120 cm and other centimetre sizes, mirrored terrain, objectives and custom zones no longer sit half a cell off the table centre. (#5093)
- **Zones and markers lie on a generated board.** Deployment zones, terrain tiles and objective markers sit on the board's own ground, with a rim line and a faint tint instead of a flat pool of colour. (#4143, #4148, #4150)
- **A hand-over without the intro.** The loading picture knows the table it is preparing, holds until the table is ready, counts the scene and table steps on one bar, and the table opens without the old intro. (#3674, #3725, #3731, #3948, #4009, #4821)
- **Menu cards and panels.** Save rows show their biome picture with a clear selected row, the invite card lists who is at the table, a new table greets you with its first steps, credits read as a table, the setup fades in and out, and Settings opened from the menu is modal. (#3671, #3703, #3752, #3783, #3790, #3809)
- **The map editor.** The map tool refuses a layout made for another table size, toolbar clicks no longer drop terrain, terrain coverage is measured against the playable table, and the Ruined Borderland table's pieces are counted in its summary. (#4164, #4798, #4842, #4866)
- **Save and load fixes.** The round-end autosave of a hotseat Automatic table keeps the round's last activation, loading a mid-activation save discards the old move records, and the previous table's pickers and dice results are cleared. (#4260, #4857, #4972, #4977)
- **Small fixes at the table.** A faded combat result no longer catches clicks, menu rows no longer draw over the round header, objective numbers no longer show through terrain, Settings draws above the HUD, a right-drag over an army tray moves the camera, moss decals stay off the table frame, a movement ring no longer leaves a stale terrain verdict on a model, replacing an army in a held seat asks first, an empty clipboard says so, and only army lists the table accepted enter the recent lists. (#3848, #4137, #4139, #4695, #4771, #4837, #4881, #4895, #5111, #5202)
- **Muzzle and impact flashes light a small warm pool.** They no longer strike a hard white flash on the table. (#4177)
- **The loading picture got a full pass.** It now names the real stages (Table, Battlemap, Terrain, Miniatures) with a mark per stage, stands at the size the design shows with a gradient bar and a legal line, and shows a controls tip card when the window is tall enough. (#3718, #3745, #3757, #3761, #3664, #3924, #4023)
- **The UI scale preview stays readable.** Apply and Cancel no longer show up inside the UI scale preview. (#5242)
- **Save cards name their board.** A save card names its generated board, and a loading picture shows its photo. (#5243)
- **Switches show when they are off.** Off switches show their tracks, and the relay summary stays in step with the settings. (#5249)
- **Save Game asks for a name.** Save Game opens a dialog with an editable, dated name and saves into the game's saves folder without showing a file path; Browse files... still picks another place. (#5255)
- **The FPS counter is off by default.** The top-centre counter (FPS, objects, zoom) is hidden until you switch on "Show FPS counter" in Settings > Display; lessons still hide it and give it back as you set it. (#5269)
- **The dice window starts closed.** A new or loaded table, and the tutorial, start with the dice window folded into the tool rail; every roll still opens it, and lesson 5 opens it by itself. (#5244)

### Tutorial

- **Learn to play is now a lesson page.** "Learn to play", Help's "Learn the controls" and returning from a lesson open a page with two tracks, the classic tutorial and Trial by Fire. Each track shows numbered lesson cards, a tick on finished lessons, a gold highlight on the next one, a "Finale" card for the last Trial by Fire lesson and a "Reset tutorial progress" link; titles are in sentence case and the page can be walked with Tab. (#3760, #3773, #3778, #3786, #3791, #3796, #3802, #3926, #4028)
- **Skipped lessons are kept apart from finished ones.** The page shows "Skipped · replay" without a tick, and the next marker and main button follow the first playable lesson you have not touched. A skipped lesson can be replayed, and skipping a Trial by Fire step no longer counts as finishing the chapter or shows a false result. (#4633, #4639, #4678)
- **The tutorial no longer overwrites a save.** Autosave is paused while the classic tutorial runs, so the tutorial table can no longer replace one of your rotating automatic saves; Continue never opens the tutorial board as a plain game, and once the tutorial ends and you play on, autosave resumes. (#4248)
- **The three practice armies are refreshed to 875 points.** Both player variants and the opponent list now import at 875 points with current unit costs and options. (#4611)
- **Practice squads start in coherent formations.** The practice boards' squads now stand in tidy two-rank formations at their current practice costs, so the units pass the in-game coherency and price checks. (#4651, #4652, #4662, #4665, #4668, #4670, #4672, #4674, #4675)
- **Practice boards look like what the lessons describe.** All eleven Trial by Fire boards use the volcanic ash surface, the Shooting board has the containers that block sight, the Terrain board has tree and mine markers, and the finale keeps its dangerous ground clear of its objectives. (#4646, #4729, #4735, #4818)
- **Lessons no longer wait on table changes the game cannot make.** Trial by Fire's "Build the table" chapter and the classic tutorial only ask for terrain, layout and deployment choices the game offers; the table size and biome are explained as chosen when you create a new table, so those steps can be finished instead of only skipped. (#4253)
- **The movement, shooting, melee, morale, terrain, objectives and spell chapters teach the explicit activation.** Each lesson now has you press Activate on the unit's card, set the Movement row, drag, shoot, fight or cast, and press End activation where the action does not end it. Chapter 4 also shows Cancel. A lesson only moves on once the activation is really open.
- **The spellcasting lesson matches the rules.** Its tokens step now explains that a Caster(X) gains X spell tokens each round (at most 6) and spends as many as the spell costs; the spell list sits to the right so the caster and its targets stay in view, and casting a spell with no legal target shows the battle-log refusal with a prompt to reopen Cast. (#4264, #4792, #4931)
- **The Continue button is reliable.** Continue now appears when a Melee or Morale step needs it, survives a melee wipeout that leaves no survivors, and the classic tutorial's two exits and "Start Game" stay clear of "Next Round" and reachable. (#4620, #4621, #4694)
- **The assisted first game is explained first.** The finale is identified in the chapter list and explains the smaller forces, your points advantage and the easiest opponent before the first activation, and it starts with the deployment bands hidden. (#4628, #4736)
- **The lesson camera shows the action.** Each Trial by Fire lesson opens framed on the squads for that drill, the camera returns to your view after the computer opponent's reply, and tray labels (including the Scout in "Bring your army") stay in view. (#4730, #4758, #4782, #4786)
- **Lesson card and notices stay out of the way.** The card keeps clear of the models you are asked to move or target, turn-change notices and table warnings sit below it, instructions use the free space left of an open Battle Log, and drag advice clears once the squad activates. (#4774, #4791, #4930, #4935, #4999)
- **Prompts point at the right control.** Five movement prompts now say where the Movement row is when Dice is folded, Shooting waits for the Alpha Squad card instead of advancing, the Rush step accepts a Rush just beyond 6", and First steps, Activate & move and Mission objectives explain starting on empty ground and which squad starts on the left or right. (#4816, #4921, #4923, #4924)
- **The Melee finale explains separation.** The final Melee instruction separates the charger's 1" pullback when both units survive from the survivor's optional move when a unit is destroyed; combat is unchanged. (#4928)
- **Units named in an instruction are marked.** A ground ring follows the unit an instruction names, in amber for the target in the Shooting steps, so it is clear which models to use; it respects Reduce Motion. (#4839)
- **Smaller lesson presentation fixes.** The dice tray folds on lesson start, Sunset no longer draws broad cloud bands over Trial by Fire boards, the performance label is hidden during lessons, and the import menu closes so the practice tray is visible in "Bring your army". (#4731, #4734, #4770, #4927)
- **Miniatures load before the practice table opens.** Trial by Fire and the classic tutorial now load the miniatures placed on the board before the lesson starts, and a lesson whose miniature is not yet in the bundled catalogue waits for it (with Retry) instead of freezing the catalogue, so the first unit appears without placeholders. (#4659, #4943)
- **The lesson page fits the window at every UI scale.** At larger UI scales the lesson page stacks its panels and scrolls instead of running past the window edge; at normal scale nothing moves. (#5201)
- **Practice deployment in the lessons.** Optional deployment exercises are tracked on their own, practice placements are checked at the hand-over, a lesson offers a retry before it hands placement to the opponent, a Saurian Ambush table is ready, and objective ownership is checked at round end. (#4961, #4967, #4968, #4969, #4995)

### Multiplayer

- **Play online is now one hub page.** "Play online" opens a page with your player name, a Create a room block, Join with a code, and the public tables with their player count and a refresh button. Enter joins or prepares a table, Tab walks the page in reading order, and the relay address sits folded on a single line. The old create-a-room window is gone, and the working codes that stood on the online screens no longer appear. (#3651, #3717, #3759, #3779, #3787, #3797, #3803, #3807, #3810, #3815, #3910, #3935, #3938, #3977, #3792)
- **The host's invite card opens at the table.** Once the relay gives the room its code, the host sees the invite card during deployment, once per code; the ONLINE chip reopens it for host and guest alike. An empty seat is drawn dashed, and READY / NOT READY are small bordered chips. (#3795, #3921, #3777)
- **The table setup's Online room card starts the online room.** Choosing Online room prepares an online table and sets the rules to Manual; going back to a local card restores your remembered rules level. (#3835, #4256)
- **New board online needs both players.** Laying a new board online asks the other player first. If the other table cannot take a new board, the board stays; if the two tables end up with different boards, the mismatch is named. (#4061)
- **A late or rejoining guest gets the roll-off.** The host's roll-off result now reaches a guest who joins or rejoins during deployment, so they see the host's dice and who deploys first instead of being asked to roll again. (#4174)
- **Online: a refused drag snaps back on both tables.** A drag that is refused on release, because the unit is off turn or already attacked, now puts the models back on the other table too instead of leaving them floating where they were dropped. (#2665)
- **Online: wounding a Tough model no longer logs a false return.** A wound on a living model is just a wound; the other table's battle log no longer says the unit returns to the battle for every wound it takes. A real revive still logs its line. (#2741)
- **Online co-op: a once-per-game ability counts once for the whole game.** Piercing, Precision and Protection Feats, Surprise Attack, Storm Attack, Takedown, Second Wind, Limited weapons, Ambush Re-Deployment and the computer's Speed Feat are now spent on both machines and survive a guest rejoin. A placed Piercing or Precision Tag shows on the other table too. (#2621, #2748, #2749, #2755, #2756)
- **Online co-op: the computer keeps answering on both machines.** The round a unit earned its reply, the round it arrived in, the rounds it moved and attacked and its once-per-round marks now agree on both tables, so a unit no longer loses the computer's reply for the rest of the game, the computer no longer passes twice in one round, and a unit that just arrived cannot seize or contest an objective in that round. (#2757, #2758, #2761, #2762)
- **Online co-op: a returning Reinforcement copy comes back exactly once, and its owner places it.** The promise is now shared, so the copy is neither missing nor doubled, and the player who owns the unit chooses where it returns (Esc takes the first legal spot) instead of the machine that closed the round. (#2757, #2767)
- **Online: marking a unit Shaken, or clearing it, shows on the other table again.** (#2882)
- **Online: Ambush works.** The host sets both sides' off-table Ambush units aside, Rapid Ambush can arrive in round 1, and the automatic round start asks for Ambush arrivals and rolls a roles mission's reserves (The Rescue, Last Stand) so they can land and their losses fire. (#4418, #4522)
- **Online: a picked regiment model dies in its place on both tables.** When a Takedown picks one model of an Age of Fantasy: Regiments unit, that model is the one killed or wounded on both tables, and a later pooled wound still takes the back row. (#4469)
- **Online: a command group's picks agree on both tables.** In Age of Fantasy: Skirmish the units a Banner or Musician also reaches now travel with the unit, so both tables use the same picks. (#3934)
- **Online: stale prompts close, and leaving a table with a prompt open no longer crashes.** A prompt that is abandoned or times out now closes on the other machine, and a prompt still waiting when the table is left is cleaned up instead of crashing the game later. (#4562, #5198)
- **A leaving player's name stays out of the problem report.** The host's log line for a player who left no longer names them, so "Report a problem" no longer ships the name of someone who already left the table. (#4246)
- **The relay counts each player's connection separately.** When several players connect through the same network, the relay used to count them as one and could refuse the rest; behind the hosting proxy it now reads the client address the proxy states, and only when that proxy is there, so a relay reached directly cannot be told a false address. A busy relay no longer turns the others away, the relay runs as an unprivileged user, and nothing new is logged or stored. (#2603)
- **A connection that is in no room gets a slower pace for control messages:** 20 per second (create, join, list, heartbeat), then it is closed. A game client sends about one per second there, so players do not notice it, and army sync and all traffic inside a room keep the general limit. (#2604)
- **An anonymous game log on the relay.** When an online game starts, the relay records the time to the minute, the game system, the factions, the number of seated players and the game version. It never records addresses, room codes, names, army lists or results; the log is not public and is kept for 365 days. PRIVACY.md describes it. (#3537)

### Other fixes

- **Wound, kill, hit and save marks draw as rings on the ground.** The marks sit around the struck model's base instead of over the miniature, and the struck model's rim flashes briefly. (#4168)
- **A melee hit now flashes at the struck models with sparks and a puff of dust.** It is neutral like a shot's impact, so the rings and badge still tell wounds from kills. (#4180)
- **One summary badge per struck unit.** A compact label above a struck unit sums up what happened ("1 KILLED · -2 WOUNDS · SAVED x1"); marks that land close together merge into it, and it stays still on Low and under Reduce Motion. (#4169)
- **Shots and impacts have a new look.** Particle bursts now use shaped smoke, stretched sparks and bouncing debris; rifle, auto, energy and neutral shots fly as bright tapered tracers along the sight line (still dashed threads under Reduce Motion); and a blast lands in three beats with a fireball and lingering smoke while a flamer throws a real stream. (#4173, #4176, #4179)
- **Versatile Expert no longer picks its bonus on a strike-back.** The unit only chooses AP(+1) or +1 to hit when it is activated, so a strike-back in the enemy's activation no longer latches a bonus into its own next turn. (#2643)
- **Move rings show the full distance for Musician and Wolfborn units.** A Musician unit's rings and strict move cap are 1" longer, and a Wolfborn unit's include its D3" (up to 3", or 6" for the Enhanced form), instead of showing the plain 6"/12". (#2635, #2664)
- **Units still aboard a transport count as units left to activate.** The computer no longer plays out its whole army in a row while your squad is still aboard, and Delayed Action now compares the true counts on both sides. (#2751, #2754)
- **The 3.6 skirmish and regiments books apply their shared rules.** The skirmish books now resolve Assault, Shred, Surge, Spell Amplifier, Brace, Parry and Unique Hero and use the 3.6 Sergeant, Artillery, Indirect, Banner and Musician; the regiments book gains Assault, Shred, Surge, Spell Amplifier, Cumbersome and Unique Hero and the 3.6 Sergeant, Artillery and Indirect. All three drop Entrenched. (#2805, #2806, #2807)
- **A legal climb is no longer called impassable.** The battle log now judges the 3" climb limit by the tallest single step instead of the total climb up and down, so crossing a 2.5" container no longer reads as over the limit. (#2835)
- **The map editor names its terrain by game system.** The container terrain type reads "Blocker" on a fantasy table and "Container" on a grimdark one; the rules behind it are unchanged. (#3238)
- **"Consumed (applies once)" is printed once.** When several casts stack on one unit and all are used up, the battle log now says the line a single time instead of repeating it. (#3255)
- **Houses are closed.** No model ends up standing on top of a house or tower, a drag, pile-in or Teleport/Reposition can no longer pass through or land inside one (the log says a building is impassable), and a model no longer settles on a roof. (#3322, #3324, #3327, #3329, #3356)
- **Ruin-town houses look finer.** The stone houses use a finer stone, and every roofed lot now gets gables, roof segments, verges and chimneys. (#3476, #3482)
- **A shared file is downloaded once.** When two parts of the game ask for the same file at the same moment, it is now fetched once instead of both writing it at once, so the download no longer fails. (#3989)
- **The privacy window and the after-game card are English only.** Both no longer switch to German on a German system; the English text is unchanged. (#4112)
- **Foot moss stays off vertical faces.** The moss decal at a ruin wall no longer paints green streaks up the face of a container standing next to it. (#4144)
- **Row-spacing shortcuts.** After a row arrangement shortcut (1 to 9), pressing + or - changes the gap between bases in 1/4" steps from 0" up to the 1" coherency limit, remembered per unit. (#4685)
- **No more cooled lava patches on volcanic ground.** The dark cracked patches are gone and the volcanic table uses fine ash and basalt chips, while playable lava hazards, cloud shadows and lighting stay. (#4772)
- **Shaken units cannot start an attack.** A Shaken unit can no longer shoot, fight or charge; a pending volley or split is stopped before any dice, and the unit can still end idle to recover. A Shaken defender still strikes back as Fatigued. (#4958)
- **A climb counts toward the distance moved.** Climbing terrain's height now counts in the drag limit, the live readout, the movement rings and the end-of-move check, so a unit that climbs a wall is limited by the real distance moved. (#5117)
- **Quitting a room with an open activation no longer errors.** Leaving a game while an activation was still open no longer ends in an error on either side. (#2774)
- **Closing during the first start works.** Closing the game while it starts for the first time no longer leaves a window that never closes. (#5211)
- **Saves keep every army name.** A save made after a load keeps the names of every army. (#5246)
- **A drag stopped at Advance says how to charge.** The hint names the way to charge, and Controls lists the actions. (#5239)
- **The hover hint hides under the radial wheel.** The hint line at the bottom hides while the radial wheel is open. (#5252)
- **Automatic moves guide you.** The game walks you through automatic move and shot choices, shows a new landing before it accepts a move click, includes the Musician in the movement rings, logs Grounded Speed once when a move is confirmed, and resolves Dangerous once at the end of an Auto Rush without Quick Shot. (#4700, #4702, #4706, #4707, #4760)
- **Shooting lines on hover.** Hovering Advance or Quick Shot Rush shows the shooting lines. (#5204)
- **Clearer battle log lines.** A consolidation that moved nothing says so, the Dangerous terrain dice line counts the 1s, an Advance or Rush that left every model in place does not count as moved, and a jump the rules core owns is rolled once. (#3025, #3092, #3254, #3700)
- **Next Round warns about activations you have left.** In a solo game the Next Round question says "You still have N activations left this round; moving on skips them." (#5250)
- **Load Game inside a game clears the old table's prompts.** The previous deployment prompt and a unit card from the old table no longer stay on screen after a load. (#5257)
- **The battle log recognises the rules of renamed factions.** Factions whose army-book folder 3.6 renamed now have their played rules listed correctly in the battle log in all four systems. (#5264)
- **The window disappears as soon as you close the game.** Closing the menu or a running game hides the window at once instead of leaving it on screen while the game shuts down. (#5276)
- **The menu names the rules edition the game plays.** The main-menu footer, the Controls list and the tutorial's lesson card read "rules 3.6.1" for Grimdark Future and Age of Fantasy instead of "3.6"; saves from 0.3.15 still load.

### Known issues

- In Grimdark Future, **NACHTMAHR** scored about 6 percentage points lower against our test opponent than in 0.3.15 (350 games, 95% range −10.7 to −1.9). The gain of about 6 percentage points in Age of Fantasy is still uncertain (100 games, 95% range −0.3 to +13.3).
- Age of Fantasy: Regiments — the rules automation resolves dice, wounds and the back-row casualties, but not facing: pivots, flank and rear charges and their morale penalties are yours to apply (the F key shows the arcs).
- Age of Fantasy: Regiments online: when the AI or the rules automation moves a regiment (an AI seat, or a room with automatic rules), the other player's table can keep the block at its old place. Moving a regiment by hand is not affected. A fix is planned for 0.3.17.
- Firefight / Skirmish: Takedown has not yet been tried in a real game (no bundled opponent list carries it).
- Firefight: one spell, Berserker Frenzy (Berserker Clans), is not automated yet; when it is cast, the battle log names it and asks you to apply it by hand.

### Under the hood

- **Every fight, volley and spell is decided in one place.** Solo, hot-seat, online and automatic play now all settle shooting, melee, spells and the rules that fire before an attack by the same rules, so the same situation gives the same result in every mode. (#3546 #3548 #4294 #4318 #4323 #4321 #4381 #4476 #4465)
- **Rulebook corrections reach every mode at once.** A correction is now made once in the shared rules and applies in every mode instead of one mode's own copy — for example, a Banner and a Bravery Aura on one unit now add up to +2 on a morale test. (#2652 #2654 #2658 #2659 #2662 #2687 #3099)
- **Recorded games replay as they were played.** Each recorded game remembers the rules it was played with, and a new rules change only applies to games recorded after it, so an older recording replays exactly while new games get the correction. (#2629 #2686 #3111)
- **NACHTMAHR judges with the same rules.** The computer opponent's estimates for shooting, melee, spells and charges now come from the same rules as the game instead of a separate copy on the table, so what it expects to happen matches what the rules actually do. (#4440 #4442 #4529 #4532 #5175 #5197 #5208)
- **Faster tables.** All tracers of a volley draw in one call, ruin rubble and walls are batched into fewer draw calls, and the town dressing is built from memory with its modules read back once per kit version, so towns load faster. (#4175, #5080, #4157, #4162)
- **The rules are always in the build.** The automatic tests load the real rules, and the exported Linux, Windows and macOS builds are checked: every release archive must contain the rules, Linux and macOS must load them and play the computer opponent the game ships with, and the Windows load check is a warning for now. So a release cannot quietly ship without the rules that settle the game. (#2614 #2626 #2627 #2628 #2630 #2832)
- **Generated boards and skirmish tables play by the same rules.** Tests show that a generated board's ledges and walls reach the rules, that NACHTMAHR deploys inside its band and activates on the board, that a push off a ledge falls and that Dangerous or Difficult terrain applies on Firefight tables, while the board's decoration is shown not to change the layout or the ground the models stand on. (#3433 #3879 #3893 #3957 #3958 #3962)
- **Fewer false alarms while testing.** Cases that used to fail because of timing, a port already in use or what an earlier test left behind now wait for the real event, so a failing test points at a real problem and fixes can ship without chasing ghosts. (#3535 #4374 #4609 #5170 #5192 #5196)
- **CI and test groundwork for running the tests against the shared rules:** a new job "All required checks" passes when every gating job is green or skipped, the rules build action takes two inputs (debug-symbols, cache-shared-key) with defaults that change no caller, and the reload test for the fallback without the rules switches them off itself. (#2605, #2610, #2611)
- **Each fix above ships with a test that fails without it.** The old Enhanced Destroyer test now pins the 3.5 reading at rules epoch 72. (#2607, #2608, #2612, #2613, #2615, #2616)
- **CI for the shared rules:** the test lane builds and loads the rules, and its 12 test cases run instead of skipping (#2614, #2624). Rules-only pull requests run the test shards (#2625). Exported builds and the release fail unless the rules load, an advisory job boots the Windows build, and a release zip guard checks that the rules are in the zip (#2627, #2628, #2630, #2618). The docs call the rules required (#2626).
- **Test setup:** the two-instance multiplayer test binds every model after a guest rejoin, so the feat-mark check compares whole units again (#2622).
- **Table-versus-rules check:** the shoot and melee lanes run the table and the shared rules on the same seeds and fail on any difference that is not on a dated exception list. That list may only shrink (#2631, #2634, #2636, #2637, #2638, #2640, #2641, #2649, #2650, #2651).
- **Groundwork, no player effect:** the dice tray can serve faces handed in from outside, and a step API runs the tray resolvers on those faces (#2644, #2645).
- **The rules fixes above now also run in the shared rules.** They are gated on rules epoch 75 (#2629): Protection Feat, Crossing Strike, Enhanced Shred, Impact, Banner and Bravery Aura, Bravery on a spell-forced test, and Parry weapons (#2652, #2653, #2654, #2658, #2659, #2661, #2662).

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
- **Delayed Action — you can pass a turn now (army-book).** *A unit may skip its activation once per
  round while its opponent still has more units waiting to activate than its owner does; it can
  still activate later in the round.* With 73 occurrences across 21 books and all five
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
