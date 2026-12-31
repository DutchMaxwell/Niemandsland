# Niemandsland — Status & Roadmap

**Version:** 0.3.17.0-alpha *(public alpha — forward-looking backlog in [`docs/ROADMAP.md`](docs/ROADMAP.md))* · **Engine:** Godot 4.6 · **Branch:** `main`

This is the single source of truth for what works, what's in progress, and what's
planned. Architecture details live in [`docs/ARCHITECTURE.md`](docs/ARCHITECTURE.md);
the full change history is in `git log`.

## Works today

**Solo mode — a full game against NACHTMAHR** — mark any imported army as AI-controlled
(checkbox at import, or later in the solo panel), or pick **Solo against NACHTMAHR** in step 04 of the table
setup ("Who is at the table?") and let NACHTMAHR bring a list of its own (pick a faction, a points bracket
and the seat it plays; the points options come from the selected game system). On Linux, Windows and macOS
builds NACHTMAHR searches its moves with a **trained neural network (value net)** that ships with
the game, inside the bundled Rust rules core (if the network does not load, the same core search runs
with a hand-written evaluation). Age of Fantasy: Regiments plays without the network and uses that
hand-written evaluation. The game needs the core: without it the start menu shows a "Rules core
missing" screen and opens no table. No language model, and **every decision is made offline**: the same inputs produce the same decisions, and
nothing about a turn leaves the machine. One qualification, because "no network call" was too broad:
if you let NACHTMAHR bring **its own** list, that list is fetched from the asset CDN the first time
and cached (see below), so the very first Solo table with NACHTMAHR's own list needs a connection. Your own
imported armies, and every decision NACHTMAHR makes, need none.
**Single shipped solo strength** (#4671): the solo picker offers only **NACHTMAHR** at its strongest
shipped preset — **Erlkönig** where the rules core and its trained model load, else the core search's
hand-written evaluation; on an Age of Fantasy: Regiments table it always uses the hand-written
evaluation — and raises any older saved lower grade to NACHTMAHR on load (`scripts/solo/solo_grade.gd`);
tutorial lessons keep their in-memory Dämmerung preset. Every match plays by the rules. The match
runs the rulebook flow end to end: roll-off → the winner picks a table edge and deploys
first → both sides alternate unit by unit with explicit hand-over clicks → scout phase (rules 3.6:
up to 9″ ahead of the zone, more than 9″ from enemies that are not Scouts) → the roll-off winner opens round 1. Ambush / Infiltrate reserves wait off
table and arrive from round 2 (alternating placement, a per-model base-edge gate — more than 9″
from enemies for Ambush, more than 3″ for Infiltrate,
terrain-legal), objective markers are scored at the end of each round, and after the final
round (4 by default) a victory dialog states the result. The AI's own lists are fetched
from the asset CDN at runtime and cached for offline play — they are **never bundled in
this repo**, and a CI hygiene check blocks any commit that would add them.

**Solo — your side of the table** — you attack through the radial menu: **Shoot** / **Fight**
on any of your units (single models and lone heroes included), with a target mode that draws
the range ring and a live line-of-sight ray (green = clear, red = blocked), and real physics
dice in the tray for **both** sides. The melee sequence follows the book: the charge snaps to
base contact, Counter strikes first, Impact hits land, your strike-back is an explicit prompt,
fatigue applies to both sides, the loser tests morale up to Rout, and pile-in plus the
up-to-3″ consolidation wait for your input instead of locking the board. (That is the 3.5.1 flow;
under rules 3.6 a charge is measured edge to edge before the move and Counter strikes first only when it chooses to.) Casualties are
removed per model (plain models before special-weapon / equipment / Tough bearers, outside-in
so the chain does not tear); Takedown model picks, Deadly multiplication and Regeneration ask
the human player where they land. When **your** unit takes wounds and the choice can matter
(a Tough model or mixed loadouts in the unit), the game asks you to **allocate them by
clicking** — LMB places one wound on the model under the cursor, RMB auto-allocates the
rest; the AI keeps allocating its own by value.

**Solo — casting, both sides** — **Cast** in the radial menu opens the spell list with token
costs and effect text, marks legal targets with pulsing rings (green friendly / yellow enemy),
measures spell range base-edge to base-edge, and offers a boost tableau with live success odds;
NACHTMAHR then decides whether to interfere. It casts by the official D3+X procedure with its
own token economy and asks you to interfere through a single tableau (+/− tokens, the odds
update as you spend). Spell effects are **mechanical, not cosmetic**: lasting spells create
buff/debuff tokens from the army book, and hit / defence / movement / range / morale modifiers
and granted rules feed the real dice rolls, the movement rings and the target checks. Tokens
are consumed after exactly one exchange, expire at round end, and each application is logged.

**Solo — rules automation and one measuring truth** — a per-system rules registry
(`scripts/solo/rules_registry.gd`; values load strictly per game system, because the same rule
name means different things in GF / GFF / AoF / AoFS / AoFR) resolves hundreds of special rules
automatically for both sides: the core combat set (Deadly, Blast, Takedown, Counter, Impact,
Fear, Rending, Furious, Relentless …), the modifier families (Stealth / Evasive / Shielded /
Fortified / Guarded, the conditional-AP family, the "X Aura" variants) and the behaviour rules
(Aircraft, Strider / Flying terrain, Hit & Run, Retaliate, Strafing, Re-Deployment, Vanguard,
Bounding, Teleport …). On 25 December 2026, we checked every rule listed for units, weapons,
upgrades and transformations in the four systems using the 3.6.1 army books.
The game recognised every one. We left out empty books and Age of Fantasy: Regiments (3.5.1).

We counted each appearance of a rule separately at rules epoch 199. We checked each book
against the live rules by its unique identifier, looking up rules by faction, alternative name
or shared name.

| System | Books with entries / total | Times rules appear | Different rule names applied | Unrecognised entries |
|---|---:|---:|---:|---:|
| Grimdark Future | 48 / 49 | 25,144 | 340 | 0 |
| Age of Fantasy | 40 / 41 | 11,818 | 315 | 0 |
| Firefight | 54 / 56 | 17,773 | 315 | 0 |
| Skirmish | 46 / 48 | 9,979 | 295 | 0 |

The game also recognised every utility spell. Counting each spell entry and then each name once,
we found 288 entries (192 names) in Grimdark Future, 240 (185) in Age of Fantasy,
324 (252) in Firefight and 276 (244) in Skirmish.

Recognising a rule in a book tells us neither whether a test army included it nor whether
it came up in play. We played 276 player games, 69 per system, including 72 on an earlier build.
We also played 40 computer games, 20 each in Firefight and Skirmish.

We checked the battle logs of 102 player games in Firefight and Skirmish. All used legal
imported army lists and lasted all four rounds. In one game, a correctly refused action came
with a misleading explanation. We checked 26 flagged entries in the battle logs and found
no new gameplay fault.

The game loads rules separately for all five systems. The counts above exclude Regiments (3.5.1).
**Every applied rule writes its own battle-log line** (a silently-correct rule
reads like a broken one), and any rule the automation does *not* cover is named per unit in the
log. Measurement has a single truth: shooting gates, charge reach, melee reach, spell range and
objective control all measure **base edge to base edge** like the ruler, and line of sight is
**one volumetric truth in the rules core** (`NmlSight`): every model is a
cylinder whose height comes off the official base-size table, every terrain piece is a real 3D
volume, and a sight query is a single 3D eye-to-eye segment — so the ruler's verdict, the sight
fan, the engine and the AI can never disagree.

**Rules 3.6 (shipped in 0.3.15.0)** — Grimdark Future and Age of Fantasy play OnePageRules 3.6
(`_meta.core_version` 3.6.1 since 0.3.16, 3.6.0 before, in `assets/solo/rules_mechanics_gf.json` and `_aof.json`), from army books at
edition 3.6.1; Firefight and Skirmish play the 3.6.1 core rules (`rules_mechanics_gff.json`,
`_aofs.json`), and Regiments stays on 3.5.1 until it is ported. The rules version shows next to the game version, an older book
imports with a warning, and a save or an online room on other rules is refused. The 3.6 port began at rules
epoch 73, and every later rules change gets its own rules epoch, so a recording replays at its own stamp. Examples: ruins no longer block sight (they
are Unstable), Cumbersome units may only Hold or Advance, charges are measured edge to edge before the move, and
the battle log names every applied rule as the book does. The player-facing list is in `CHANGELOG.md`.

**Solo — the 0.3.15 wave** — the rules 3.6 port, in play. **A joined hero plays as the unit its host
leaves behind**: when every host model is dead it saves with the Cover bonus, rolls its own Protection
Feat, is seen and shot at from its own base and carries a charge on, and "most models" rules (Stealth,
Fearless, Regeneration, Fortified, Guarded …) are judged on the models still alive. Since `0.3.17`,
a lone surviving Hero uses its own bonuses, Fatigue and printed rules. The fallen squad’s rules
no longer apply. This change excludes Age of Fantasy: Regiments. **Wounds count
once**: a charger's wounds from the strike-back and from Dangerous terrain enter the melee result
exactly once, wounds that Regeneration cancels do not count, and Scourge's phantom wounds do.
**Wound-ignore rules roll by name** (Regeneration and Protected each roll, the forms of one rule are one
roll, a bypass skips only Regeneration), a weapon's own Shred and a unit rule of another name each pay
their extra wounds, and hits that come from no weapon (Impact, Trap, Breath Attack, Retaliate,
Deathstrike, Self-Destruct) take no weapon-scoped unit rules. **Spells**: casters within 18″ boost and
resist without line of sight, and Spell Drain rolls a real Morale test on the tray. **NACHTMAHR** reads the
same rules — its damage, morale and movement estimates count what the table rolls, a shot is measured
to the nearest model of the target's whole unit, and it acts against a lone joined hero. **Battle log**:
a destroyed unit is announced once, a volley writes one loss line, and a solo player's own lines read
"You defend" and "You roll". **Assisted Move and Attack** — the one-click Charge, Advance & Shoot and Rush
verbs with a landing preview — is off by default. Turn it on in **Settings → Gameplay → Assisted Move and
Attack** to add the verbs to the radial menu; online rooms must use Automatic rules. Without it, you move
and attack by hand. The per-change list is in `CHANGELOG.md`.

**Solo — the 0.3.11 wave in play** — **Reanimation** rolls on activation and you allocate its
restores by clicking; **Reinforcement** returns a destroyed unit as a fresh copy on the game's
first runtime unit factory (a unit born mid-game gets its card, survives saves and takes its
turn in the alternation); **Delayed Action** lets a carrier pass its turn; **split fire**
declares weapon groups at a second target with visible rings and an explicit Fire! button;
**Precision Spotter** is a radial action whose markers attackers spend for their +1s (named in
the To-hit breakdown); the **combat stage** paces volleys, melee and casts on a central card
(a click skips ahead); and in multiplayer the **rule log rides the wire** — your opponent reads
the same audited rule lines you do.

**Solo — the 0.3.12 wave** — **Elevation, Phase A** replaced several flat-map line-of-sight
approximations with one volumetric truth (`VolumetricLos`) shared by the ruler, the sight fan, the
engine and the AI; hills, ruins and walls now block by their actual shape (under rules 3.6 ruins no longer block sight; they are
Unstable instead). A **futile-charge gate**
stops melee from charging or chasing a target it cannot hurt — an expected-wounds floor gates the
decision, and either outcome writes its own battle-log line. **Movement-target commitment** adds
hysteresis so a unit no longer flip-flops between two similar targets round after round; the hold
is noted in the log. A **holding AI caster now says why** — no tokens, nothing castable in reach,
or no spell data all surface as an explicit note instead of looking like nothing happened.
**Attacker-side spell grants** (buffs that aid the attacker, e.g. Calculated Foresight) now reach
the attack they were meant to boost, instead of being consumed with no effect. And the
**vehicle-vs-walker base-size fallback** picks the vehicle base again when a unit's keywords claim
both — walker keywords no longer win the tie-break by accident.

**Not automated (named, not hidden)** — the battle log opens every game with the AI rule
inventory, and any rule name the automation does not resolve is named per unit rather than
hidden behind an "…". **Traversal** resolves since `0.3.11.0`. The unit-creating rules
**Spawn** and **Split** now have real-table resolvers on `main`, added after that release.
The former army-book residue (three aura families and a few conditional-AP legs) now resolves
too; a standing guard test pins the healed set so no future book ships a dead grant unnoticed.

**Extended Buff Range & Coordinate** — a unit within 24″ of a friendly unit that carries
**Extended Buff Range** *and* holds a Hero can be picked by that Hero's within-12″ buff rules as if
it were in range; the link is measured base edge to base edge, it is exactly **one hop** (never a
chain), and it explicitly does **not** extend spells — every one of those decisions writes its own
battle-log line, the refusals included. The skirmish books print the same rule with "within 6″ of a
friendly Hero" instead of "has a Hero in it", which is a data difference, not a second rule.
**Coordinate** lets a unit hand its activation to an un-activated friend within 12″ at the end of
its own activation: NACHTMAHR picks the most valuable friend in range, you get candidate rings and a
target click (ESC declines). The receiver activates immediately, a unit that was activated that way
may not hand off again, and the pair still owes the opponent exactly one activation.

**Buff-giver rules now work for you too** — the "once per activation, before attacking" buff family
(*Precision Shooter Buff*, *Furious Buff*, *Entrenched Buff*, …) used to resolve for the AI only, so
a human player's buff simply never happened. Buffs now work for both sides. When you have a
choice, use **Pick** to choose a target or **Automatic** to let the game choose. For a once-per-game
Tag or Target, the card offers **Tag**, **Automatic** or **Keep for later**. The battle log names
each buff as it applies. In Skirmish, buffs that allow up to four friendly units now reach
that many.
**Delayed Action — passing a turn** — once per round, when the opponent has more units left to
activate than you, this model's unit may pass instead of activating and may still be activated
later. A carrier's radial menu gains a **Pass** entry: the turn goes to your opponent
and the unit stays available for later in the same round. The entry is offered whenever the unit
carries the rule and, when the condition does not hold, refused *with the counts it measured*
rather than quietly hidden. Units waiting in Ambush reserve are off the table and do not count as
"left to activate"; the once-per-round limit binds the carrier, so a second carrier still has its
own pass. NACHTMAHR uses the rule too — it passes when its most valuable un-activated unit sits
inside the reach of an enemy that has not committed yet, and the developer log says why. Under the
hood this is a general **Pass Turn** step in the alternation, so the optional *Combat Hesitation*
module (the same mechanic behind a dice roll) has a foundation to land on.

**Ambush variants** — **Ambush Beacon** waives *every* enemy distance restriction (the 9″/3″
arrival ring and an enemy's *Repel Ambushers* 12″ alike) for a reserve that lands within 6″ of the
beacon model; the AI actively looks for those circles, and your own arrivals get the waiver instead
of the honour-system warning. **Rapid Ambush** arrives from round 1 — after deployment and the
Scout phase, as a round-start beat, so it never buys an extra deployment slot. **Ambush
Re-Deployment** lets a unit whose models all carry it leave the table once per game at the end of
its activation and return, as if from Ambush, at the start of the *next* round exactly. Every one
of them writes its own battle-log line — including when a beacon stood close by and did *not*
apply.

**Transports (stage 1)** — units embark and unload through the radial menu with book-exact
capacity, disembark into an automatic 6″ formation, and a destroyed transport spills its cargo
with a Shaken marker. An **Ambush transport can load during deployment** ("Load into … (reserve)"
in the radial while both wait in reserve) — the whole package arrives together from round 2.
The whole embark state syncs in multiplayer and persists in saves (`SAVE_VERSION` 1.7, with a
migration step).

**Battle log & play aids** — a collapsible event log narrates the game (moves with the real
traveled distance, who rolled what and the faces, wounds, kills, revives, round changes and
every automated rule) with All / Combat / Movement / AI filters. **Export** or `F8` writes the
log to a text file and **Copy** puts the rendered log on the clipboard — both intended for bug
reports; a developer "AI reasoning" toggle adds NACHTMAHR's per-decision record. A **sight &
range fan** (`F`, `Shift+F` clears) shades what the selected unit can legally see and shoot —
walls cast shadows, woods are see-into-not-through, one band per weapon range — and it appears
automatically on every AI volley. Picking a unit up leaves a translucent **origin ghost** where
the move began, hovering an object shows that object's hotkeys in a hint line, and `Ctrl+R`
snaps any selectable (unit, loose model, terrain) to the nearest 90°.

**Sandbox & objects** — 3D table (the size — 6×4 ft default, 4×4 or custom 12–240 in — and the biome
are chosen before the match), orbit/pan/zoom camera, spawn/
move/rotate/delete, multi- and box-select, copy/paste/duplicate, row/arrow
arrangement with constant base-edge spacing, distance measuring (inches), physics
D6 dice in a scaled SubViewport (our own MIT `dice_tray.gd` / `dice_d6.gd`; replaced
the former AGPL `dice_roller` addon) with a per-face result readout and a shared
multiplayer dice log. **Extended dice options** (display-only, rules in
`dice_rules.gd`): success target (2+…6+) + modifier with OPR's natural-6/1 rule,
success counts in readout and log, and one-click partial rerolls (fails / 1s /
6s / all — only those dice re-toss, the rest stay frozen); faces + evaluation
context sync to remote players.

**Map layout** — top-down 3″ grid editor: terrain pieces (ruins/forest/container/
dangerous), front-line + custom-polygon deployment zones (1″ grid, symmetric/
asymmetric, snap points, float-precision vertices), objectives, auto-generate, OPR
guideline checker, 3D overlay, save/load layouts. **The whole prop set is textured and
R2-delivered** (per-prop manifests + libraries, holographic offline fallbacks that
upgrade in place): ruin walls as fully closed masonry shells (per-role panels, stepped
crumble, alpha-profile caps, window reveals), forests as volumetric TRELLIS tree models
(billboards as the mid tier; deterministic variant/size/facing, spacing + boundary
margins), blockers as shipping containers (2 colourways), dangerous terrain as a
minefield (15 anti-tank mines + 2 warning signs). **Biome themes** re-skin the set in
place via `table.set_biome`: grassland (default), desert (fine adobe + cacti) and
tundra (snowed stone/conifers/containers); volcanic, jungle and urban have their own themed
sets (volcanic and jungle swap the minefield for lava craters / carnivorous plants). The biome chosen
before the match also **dresses the game table itself** — ground, light profile, atmosphere, scatter and
the accepted reference trees (grassland oak, desert acacia, tundra pine, volcanic monoliths, jungle forest
shading) — on the Medium preset and above; display only, so colliders, footprints, line of sight and the
save format are untouched (`scripts/visual/table_biome_presenter.gd`, `scripts/visual/table_tree_pass.gd`).
**Terrain reference aids (Asgard tournament standard, display only)**:
always-visible effect labels per terrain zone (Cover / Difficult / Dangerous /
Impassable / Height) and height-aware line-of-sight in the measure tool — since `0.3.12` this
runs on the same **volumetric** truth as everything else, the rules core's sight (`NmlSight`): every model is a cylinder whose height comes off the official
base-size table, every terrain piece is a real 3D volume, and a sight query is one 3D eye-to-eye
segment (a 🚫 marker on the measure line when LOS is blocked). **Units also block sight lines**:
a model blocks the line when it stands tall enough to, gaps under 1″ inside a unit count as
closed, and a unit never blocks its own line. On a **Manual** human-vs-human table the players apply
terrain effects themselves — terrain is displayed but has **no automated movement, cover or damage
effects**. On an **Automatic** table (solo, local hotseat or an agreed online room) the same pieces are
rules-active for both sides (line of sight, cover, difficult and dangerous ground —
`scripts/solo/terrain_rules.gd`).

**Units (OPR)** — Army Forge import via the OPR API; per-model architecture
(`ModelInstance`) wrapped by system-agnostic `GameUnit`; automatic equipment
distribution; coherency check + on-table visualizer; radial context menu; docked
unit info card; per-model wounds and caster points; unit-wide Fatigue/Shaken/
Activated tokens; hero attachment.

**Movement & trails** — dragging a model paints a base-width "chalk" trail behind it
(**Path Painting**); the in-move ruler and the battle log report the actual traveled
path length (arc), not straight-line, while weapon/charge RANGE stays straight-line.
Every executed move is recorded to a move ledger and MP-synced (proof-of-movement),
and clicking a trail reports its distance. A **1″ spacing** layer shows proximity walls
(red enemy / orange friendly), snaps to base contact and forbids overlapping drops (own
units too). A **"dry-brush" movement cap** (on by default, can be switched off) hard-stops the drag at
the selected action band (Advance ~6″ / Rush-Charge ~12″, Fast/aura-aware); backtracking
refunds the budget — the eraser band is the model's own chalk-ribbon width, so hand-walked
corrections actually refund (a genuine detour wider than the base still counts in full).
**`Ctrl`+`Z` takes a finished move back**: position, facing, chalk trail and the inch proof
all revert, synced to the other player; the window closes when dice hit the tray or the
next activation begins (a take-back is final — it never enters the redo stack). A **game-phase gate** frames setup vs play (Deployment → *Start Game*
→ Playing, with a multiplayer ready-sync and save/load persistence); trails auto-suppress
during deployment. Trail-visibility and movement-cap toggles persist in settings. On a **Manual**
table these movement tools are display and measurement only — you move the models and make the rulings
yourself. On an **Automatic** table the rules core checks the dropped placement and applies the move's
rule effects, but you still drag the models. In a solo game the phase gate flips automatically (solo deploy / first
activation), so the opening moves are painted too, and NACHTMAHR moves its own models along
the same measured, base-width corridors with a distance label.

**Multiplayer** — ENet over LAN and over the internet via the WebSocket relay
([`relay/`](relay/README.md)); full state sync (models, terrain, rotation, table
size) with batch RPCs; shared dice log; player avatars/cursors; multiplayer
save/load. A **slot a connected human occupies is never decision-driven by the AI** — only a genuinely
AI-designated slot plays itself — but an agreed **Automatic** table resolves the rules for both sides
(turns, shooting, melee, morale and the modelled rules; the host owns the turn and each player rolls on
their own tray), while **Manual** leaves human-vs-human play on the dice as before; the roster shows
"P2: NACHTMAHR" only for genuinely AI-designated slots. **Deployment-zone geometry is host-authoritative** and synced on join;
"Show Deployment Zones" and "Flip Zone Colours" are per-player view preferences
(strictly local). **Player names** (entered in Host/Join, persisted, host-authoritative
sync) appear in the dice log, on avatars and in a connected-player **roster**;
an **in-game chat** panel (Enter to type, Esc to return — typing freezes camera
and object shortcuts). A **version handshake** on join rejects mismatched clients
(gating state sync on a match). A **room browser** lists joinable public rooms
(opt-in per host) and joins by click; private rooms stay code-only.
**Host-drop reconnect** (the relay preserves a dropped host's room for 20 s; the
host rehosts and re-syncs full state) is also live; see
[`relay/HOST_RECONNECT.md`](relay/HOST_RECONNECT.md). The relay (`list_rooms` +
host-reconnect) is deployed to Fly.io (`niemandsland-relay`, fra). The reconnect /
rate-limit / army-sync cascade was live-validated across two real clients.

**Import, saves & autosave** — Army Forge (OPR) list import and the `.nml` save format with
OS file association. The game **autosaves** every 5 minutes and at every round change into
three rotating slots that show up in CONTINUE and the load dialog (in multiplayer only the
host writes them; each autosave is announced by toast and battle-log line). Older saves
from removed import paths still load; their units come in as generic units.

**Onboarding — classic guided tutorial** — **62 steps in 11 chapters** that teach on the real
table, event-gated (a lesson advances only when the player actually does the action): camera
& table, selecting, moving/rotating/arranging, measuring and rings, the full dice tray, unit
cards & the radial menu, wounds/casualties/revive, a real army import, casual terrain,
the competitive Map Layout editor, and movement & trails (path painting, dry-brush cap, 1″
spacing, Start-Game phase gate). It ships with a bundled board (official lists, real minis,
auto-generated terrain), progress persistence and an end assessment. Still open for later
waves: Settings, hosting/multiplayer and Regiments; the OPR-rules / solo-play track shipped as the
Trial by Fire lessons below.

**Combat effects, Calm Mode, missions, Trial by Fire** — resolved attacks and casts are drawn at the
table (result marks, shots, falls, spells, hero auras; drawn from the rules' own results, one **Combat
Effects** switch plus **Gore** Off / Normal / Extra in Settings). **Calm Mode** (accessibility, off by
default) is a preset over the individual switches: it snapshots them, forces combat effects, idle motion
and tilt-shift off and reduce-motion on, and restores them exactly when switched off
(`scripts/graphics_settings.gd`). The solo Mission picker lists the 18 missions of the catalogue
(`assets/solo/missions.json`). **Trial by Fire** (the Game School, working name Spielschule) offers eleven
isolated, replayable lessons, each with its own bundled scenario, and plays against the gentlest difficulty
grade (`scripts/spielschule.gd`). After an update the start menu shows an English **What's new** sheet once
(`scripts/whats_new_content.gd`, `data/whats_new.json`).

**Presentation** — a built-in dark-panel UI style (house style: muted teal accents, gold for primary actions), atmosphere
presets (Day/Sunset/Night/Overcast/Rain), graphics quality presets, SSAO + glow, cinematic intro. **Battlefield atmosphere**
([`docs/ATMOSPHERE.md`](docs/ATMOSPHERE.md)): one-click Day/Sunset/Night/Overcast/Rain
presets (2 s blends, rain particles, lightning + delayed thunder), a "war-torn" toggle
(deterministic fires at ruin walls with smoke + flicker light) and "distant war sounds"
— audio is real CC0 recordings delivered from R2 with procedural synth fallback
(`ambience_synth.gd`), persisted per player. Scatter decor: brick-rubble piles at ruin
wall bases + grassland grass field (one MultiMesh each, quality-gated). **Main menu**:
native Godot UI over the whole 4×4 ft board as one lit object on a table in the dark (both forces
deployed, two hero squads meeting in the lit middle); a still of the finished backdrop covers the view until the live scene is complete,
then crossfades away. Entries: **Continue** (the newest save), **Prepare a new table** (game system,
biome and table size before the match), **Play online**, **Load game**, **Learn to play**, **Settings**; **Help & feedback**,
**Credits & licenses** and **Quit** below; menu soundscape + CC0 dark-ambient drone.
**Tilt-shift depth of field** on the table camera (on by default; Settings → lighting panel): sharp at the normal play distance, with the blur fading in only as the camera zooms close, and weaker on Medium and higher graphics presets. The
**dice window** is built in the new house style (`scripts/hud/house_style.gd`): classic white dice on
a felt tray with a gold rim, and the window folds to its header.
Settings window reachable in-game via left panel button or F7. **UI audio**: every
`BaseButton` gets procedural hover/click/focus ticks via the `UiFeedback` autoload
(one `node_added` hook, zero per-button code; variation-aware confirm/back tones) on
a dedicated, independently mutable "UI" bus with its own persisted settings slider.

**3D model pipeline** — the offline pipeline (OPR data → image → TRELLIS mesh → GLB)
lives in a **separate private repository**; this repo and the shipped game consume only
its R2-delivered outputs, mapped by [`assets/model_manifest.json`](assets/model_manifest.json).

**3D model delivery (R2)** — miniature GLBs are **not bundled**; they are delivered
on demand from Cloudflare R2 (content-addressed `sha256.glb`, served from the asset CDN),
mapped by [`assets/model_manifest.json`](assets/model_manifest.json). Builds stay slim
(GLBs are gitignored + excluded from every export preset); the editor/game fetches
models at runtime. The publish tooling lives in the private pipeline repository. See
[`docs/ASSET_DELIVERY.md`](docs/ASSET_DELIVERY.md). The live manifest the game loads from the
asset CDN lists **2,113 model entries across 53 factions** (counted 2026-12-19); the copy in this
repo, used offline and on first run, lists 1,014 entries across 43 factions. An entry is one
model or one modular part (mount, rider, weapon variant).

### Feature summary (moved from the README)

This section expands on the [README overview](README.md#features).

- **Solo mode vs NACHTMAHR** — play a whole game against the built-in opponent.
  NACHTMAHR searches for moves offline using the Rust rules core. For every game system except
  Age of Fantasy: Regiments, a trained neural network bundled with the game helps it evaluate
  positions when available; Age of Fantasy: Regiments uses a hand-written evaluation instead.
  If the rules core fails to load, the start menu explains why the table cannot open. Mark an imported army as AI-controlled,
  or let NACHTMAHR bring one of its own pre-built lists (fetched at runtime, cached locally).
  Deployment is a click-guided rulebook flow (roll-off, alternating placement, scouts, ambush
  arrivals), and you shoot, fight and cast through the radial menu with real dice in the tray.
  On 2026-12-19 we counted special-rule occurrences in the 3.6.1 army books for which the
  rules core had no model. We found 0 of 25,144 in Grimdark Future, 1 of 11,818 in Age of Fantasy,
  0 of 17,773 in Firefight and 0 of 9,979 in Skirmish. 0.3.17 fixed that one Age of Fantasy
  occurrence (#5319), and a fresh count found no unmodelled occurrences in the four systems.
  We did not measure Regiments.
  **Every applied rule writes its own battle-log line.** The log also names rules you need
  to apply by hand. When your unit takes wounds and the choice matters (Tough models,
  mixed loadouts), **you allocate them by clicking** — LMB places one wound, RMB auto-allocates
  the rest. The solo picker offers one opponent, NACHTMAHR at full strength; the Trial by Fire lessons
  play a gentler preset.
- **Missions** — the Mission picker in the solo panel lists 18 catalogue missions (Relic Hunt, Capture & Hold,
  The Raid, Ambush, Last Stand, VIP Escort, The Rescue, Smash & Grab and more) next to the plain Duel;
  the setup follows the mission's roles, deployment zones and round limit.
- **Combat effects** — what a resolved attack or cast did is drawn at the table (result marks, shots,
  falls, spells, hero auras); it only shows the rules' own results. One **Combat Effects** switch and a
  **Gore** setting (Off / Normal / Extra) sit in the Settings graphics panel. **Calm Mode**
  (accessibility, off by default) turns down combat effects, motion, tilt-shift and pulsing selection
  aids in one click and puts your own choices back when you switch it off.
- **3D tabletop** — choose the table size (6×4 ft default, 4×4, or custom 12–240 in) and one of six
  biomes before the match (Firefight and Skirmish lay their own board and ask for no biome); on the
  Medium preset and above the biome also dresses the table (display only). Orbit/pan/zoom camera.
- **Generated battlefields** — Tiefwerk for Firefight and the ruined town for Skirmish: the game builds
  a whole 4×4 ft board, a pasted board code lays the same board again, **New board** redraws it
  (online both players must agree), and a save keeps it.
- **Object handling** — click / Alt-click / box select, drag, rotate, copy / paste /
  duplicate, formation arrangement (rows `1`–`9`, arrow `Shift`+`A`) with constant base-edge
  spacing across base sizes.
- **Dice** — physics D6 dice via our own MIT dice scripts (`dice_tray.gd` / `dice_d6.gd`),
  rendered in a scaled SubViewport (see [Scaling](README.md#scaling-conventions)); click a die to colour-tag
  it (e.g. red = Rending), with the cup composition and colours synced live in multiplayer.
- **Measurement** — distance measuring in inches.
- **Map layout editor** — top-down 3″ grid, terrain pieces (ruins / forest /
  container / dangerous), front-line + custom-polygon deployment zones, objectives,
  auto-generate, 3D overlay, save/load layouts. On an **Automatic** table, terrain affects line
  of sight, cover and movement through difficult or dangerous ground. This applies when you
  play solo, share a table or agree to play on Automatic online. On a **Manual** table, you
  apply terrain rules yourself. Since `0.3.12`, the measuring tool checks line of sight in
  three dimensions, including height, in every mode.
- **OPR units** — import Army Forge lists via the OPR API, per-model wounds, caster
  points, unit coherency check + visualizer, radial context menu, a bottom unit-card
  dock (the whole army as live stat cards) plus an in-game battle log (exportable to a
  text file or the clipboard), unit-wide status tokens (Fatigue / Shaken / Activated),
  and transports (embark / unload with book-exact capacity, saved and MP-synced).
- **Sight & range fan** — press `F` on a selected unit to see exactly what it can legally see
  and shoot: walls cast shadows, woods are seen into but not through, one band per weapon range.
  Since `0.3.12` the fan is **height-aware**: it resolves through the same volumetric line of sight
  as the engine, so the fan and the dice can no longer disagree. It also appears on its own for
  every AI volley.
- **Movement & trails** — drag a model to paint a base-width "chalk" trail (**Path
  Painting**); the ruler and battle log report the actual traveled path (arc), while
  weapon/charge range stays straight-line. Walking the cursor back inside your own chalk
  erases and refunds the measured inches (corrections are free; real detours count), and
  **`Ctrl`+`Z` takes a finished move back** — position, facing, chalk and inch proof all
  revert (MP-synced) until dice hit the tray or the next activation starts. 1″ spacing
  walls (red enemy / orange friendly) with base-contact snap and no-overlap drops; an
  "dry-brush" cap (on by default; Settings → *Enforce Movement Limit*) stops the drag at the selected action band (Advance ~6″ /
  Rush-Charge ~12″). A Deployment → **Start Game** → Playing phase gate (with an MP
  ready-sync) frames setup vs play.
- **Multiplayer** — per table: **Automatic** (the two players agree on it) resolves turns, shooting,
  melee, morale and the modelled rules for both sides, one unit per side in turn — the host owns the
  turn and each player rolls on their own tray; or **Manual** play, where the dice and combat are
  yours and activations alternate like at a real table. Either way state, dice, rounds, rule lines and
  round bookkeeping (Fatigue, spell tokens, growth markers, transport activations) stay in sync.
  ENet over LAN, or over the internet via a WebSocket relay (see [`relay/`](relay/README.md));
  full state sync (models, terrain, table size), shared dice log, player avatars/cursors,
  save/load, and a deployment ready-sync.
- **Import / export** — Army Forge (OPR) list import; `.nml` save format with OS file
  association, plus autosave (every 5 minutes and at round changes, three rotating slots;
  CONTINUE loads the newest save).
- **Guided tutorial** — an event-gated classic tutorial of 62 steps in 11 chapters that teaches on a
  real bundled board: camera & table, selecting, move/rotate/arrange, measuring & rings, the
  dice tray, unit cards & the radial menu, wounds & casualties, a real army import, casual
  terrain, the map-layout editor, and movement & trails.
- **Trial by Fire (Game School)** — eleven short practice lessons you can play in any order and replay,
  each on its own prepared table: First steps, Build the table, Bring your army, Activate & move,
  Shooting, Melee, Morale & shaken, Terrain, Spellcasting, Mission objectives and Assisted first
  game. Lessons always play against the gentlest difficulty grade.
- **What's new** — after an update the start menu shows a short release sheet once (English);
  **Help & feedback → What's new?** shows it again.
- **Miniatures** — a separate offline pipeline generates the 3D models. The game downloads
  the finished models on first use and caches them locally.
- **Presentation** — a built-in dark-panel UI style (muted teal accents, gold for primary actions), atmosphere
  presets (Day / Sunset / Night / Overcast / Rain), graphics quality presets, SSAO, glow.

## In progress

The forward-looking work now lives in [`docs/ROADMAP.md`](docs/ROADMAP.md); see the
**Now / Next** sections there for what is actively being worked.

## Planned

The forward-looking plan and the feature-request pipeline now live in
[`docs/ROADMAP.md`](docs/ROADMAP.md) (single source) — see its **Next** and **Ideas**
sections (Age of Fantasy + Regiments, MP 3+ hardening, UX polish, solo rules coverage
and Rust-core parity, …).

## Human-vs-human: per table (Automatic or Manual)

A human-vs-human table runs at one of two levels. **Manual** is the tool: nothing is resolved for you —
no automated combat or damage resolution, no forced turn tracking, no automated terrain effects. The
only framing device is the lightweight **deployment→play phase gate** (a Start-Game affordance with a
multiplayer ready-sync), which resolves nothing. **Automatic** — chosen by the two players in a room
(one asks, the other confirms), or the standing mode in solo — resolves activations, dice, wounds,
morale, terrain effects and the modelled special rules for **both** sides: one unit per side in turn,
the host owns the turn, and each player rolls their own dice on their own tray. A few bookkeeping steps
run on either level: the round-start Fatigue clear, spell-token expiry, growth markers, the transport
activation mark and the line-of-sight line, and on Automatic the applied rule lines ride the wire to
both screens.

In every level a slot a connected human occupies is never decision-driven by the AI. **Solo mode runs
Automatic by necessity**, because an opponent that resolves nothing cannot play: when an army is marked
AI-controlled the game runs activations, dice, wounds, morale and special rules for both sides. Those
systems are the same engine an agreed Automatic room uses; today's solo engine (`scripts/solo/`) was
written from scratch against OPR's official Solo & Co-Op ruleset, deterministic and explainable by
design. On Linux, Windows and macOS builds NACHTMAHR's move search scores positions with a trained
neural network (value net) in the bundled Rust rules core, except in Age of Fantasy: Regiments,
which uses a hand-written evaluation.

**Co-op** (two or more people in one multiplayer room against an AI-controlled army) is a
first version: the AI designation reaches every player, and each player rolls saves for their
own units.
Still out of scope: campaigns and ladders. The rule-based decision tree is no longer a fallback for a
missing core (the game does not start without it); it still plays the gentler preset of the Trial by
Fire lessons (see [`docs/archive/plans/AI_ROLLOUT_WORKFLOW_2026-09-04.md`](docs/archive/plans/AI_ROLLOUT_WORKFLOW_2026-09-04.md)).
Sharing game records with the developer will only ever be opt-in and is off by default (see
[`docs/PRIVACY_DATA_SHARING.md`](docs/PRIVACY_DATA_SHARING.md)).

## Known issues

- **Solo is alpha.** One opponent at full strength (see above); co-op against the AI is
  a first version; the rules listed under *Not automated* above must be
  applied by hand; the game UI and every game window are English. The macOS rules core
  is verified on GitHub's macOS runners only (no real-Mac test yet); AI thinking time has been measured on one machine.
- Dice can occasionally jitter at miniature scale (mitigated by the scaled-SubViewport
  dice approach; see [`docs/ARCHITECTURE.md`](docs/ARCHITECTURE.md#scaling)).
- Some TTS texture-loading errors (non-fatal).
- The 3D dice tray is shared between local and remote rolls: a remote roll that
  arrives while a local physics roll/reroll is still tumbling (same ~2 s window)
  preempts and drops the local roll (not logged/broadcast). Remote wins by design
  (it is already shared state); rare in practice. A throw of the game itself (a shot, a
  save) is never dropped: the remote dice then stand in the dice log only.

## Tests

gdUnit4: **11,233 test functions** across **1,714 suites** in `test/` and its subfolders (incl. `coherency_checker`,
`save_manager`, `startup_menu`, `internet_lobby`, `relay_multiplayer_peer`, `network_manager` /
`network_version_handshake`, `dice_rules`, `player_identity`, the movement/spacing
suites `separation_checker` / `separation_resolver` / `separation_zone`, `move_ledger` /
`move_trails`, `game_phase`, `object_manager`, the guided-tutorial flow, and the solo
suites — `solo_controller`, `ai_decision` /
`ai_targeting` / `ai_position` / `ai_round_planner` / `ai_spell`,
`rules_registry`, `spells_registry`, `terrain_rules`, `sight_fan`, `transport_state` / `transport_embark`, `autosave_controller`). The
**end-to-end layer** (`test/e2e/`, **646 suites**)
boots the real `scenes/main.tscn` and drives the real menu / deployment-gate / click-ownership
/ battle-log-export / AI-path-label flows that unit tests skip. Python: the nml-core-py bindings
suite (**174 pytest files**) and `relay/` (**108 test functions** across 4 pytest files, 84 in
`relay/test_relay_server.py`); the Rust workspace tests
run in `.github/workflows/rust.yml`. How to run: [`docs/DEVELOPMENT.md`](docs/DEVELOPMENT.md). Coverage of the
solo / movement / MP / tutorial paths is solid; some older gameplay scripts are still
untested.
