# Getting Started with Niemandsland

Niemandsland is a 3D tabletop sandbox for [OnePageRules](https://onepagerules.com/) miniature games (Grimdark Future, Age of Fantasy, and related systems). A human-vs-human table runs **Automatic or Manual**: on Automatic the game resolves turns, shooting, melee, morale and the modelled special rules for both sides; on Manual it follows a **"show, don't decide"** design: it presents ranges, coherency, and unit state on the table and does not enforce rules or automate turns. **Solo play against the built-in AI opponent, NACHTMAHR, is always Automatic** — it resolves activations, dice, shooting, melee, morale, spells, terrain effects and hundreds of special rules for both sides (see [Play solo vs NACHTMAHR](#play-solo-vs-nachtmahr)).

---

## Install and launch

**Windows**

1. Download the latest release from the [Releases](../../../releases) page.
2. Unzip the archive.
3. Run `Niemandsland.exe` — no installer needed. Keep `Niemandsland.pck` and `nml_core_godot.dll` in the same folder.

**Linux**

1. Download and unzip the release.
2. Make the binary executable if needed: `chmod +x Niemandsland.x86_64`
3. Run `./Niemandsland.x86_64` (the `.pck` file must stay in the same directory).

**macOS**

1. Download the latest release from the [Releases](../../../releases) page and unzip it.
2. Run `Niemandsland.app`.

The build is ad-hoc signed but **not notarized** (no Apple Developer account), so macOS won't
open it on a double-click. **Right-click the app → Open**, then confirm. If macOS still says the
app *"is damaged and can't be opened"* (older builds, or a strict quarantine), clear the download
flag once in **Terminal** and open it:

```bash
xattr -dr com.apple.quarantine /path/to/Niemandsland.app
open /path/to/Niemandsland.app
```

This is expected for an unnotarized app — the file is not actually damaged.

The start menu shows the version number. The first line of the log reads `[Boot] Niemandsland <version> build <hash>` — use this when reporting bugs.

---

## First steps

### Trial by Fire — First steps

From the start menu, choose **Learn to play → Trial by Fire → First steps** to open a small practice table with one squad.
Follow the six lesson-card steps to turn, zoom and pan the camera, select and move the squad, then measure a distance.
The chapter earns a check mark only after the last step; you can replay it or leave early from the lesson card.

### Trial by Fire — the other chapters

The same menu entry lists eleven lessons in total, each on its own prepared table: First steps, Build the table, Bring your army, Activate & move, Shooting, Melee, Morale & shaken, Terrain, Spellcasting, Mission objectives, and Assisted first game. Play them in any order and replay them any time. A lesson always plays against the gentlest difficulty grade (Dämmerung) and never changes the grade you saved. The older **Learn the controls** entry is the classic 62-step tutorial.

### Start a game

From the start menu, choose **Prepare a new table**. The setup walks numbered steps. Step **01** is the **Game system** (Grimdark Future, Grimdark Future: Firefight, Age of Fantasy, Age of Fantasy: Skirmish or Age of Fantasy: Regiments; your last pick is remembered): it decides which biomes, terrain and army lists the table offers and which board it starts on. Step **02** picks a biome (six to choose from on a Grimdark table, four on a fantasy one; Firefight and Skirmish lay their own generated board and skip it), step **03** the table size — Standard 6×4 ft, Square 4×4 ft (the start for the two skirmish games) or Custom (12–240 in) —, step **04 Who is at the table?** the opponent (solo, local or online) and step **05 Lay out the table** the terrain (or none); then press **Create table**. An army list of another game system than the table's is refused at the import; until the first list is on the table the system can be changed in the **Map Layout…** editor. The size is fixed once the table exists. Terrain can still be changed on the table: open **Map Layout…** in the left panel (☰) to lay it out, or generate one automatically.

The table opens in the **Deployment** phase — place your army, then press **Start Game** (left panel) to begin play. In multiplayer both players signal ready and the host starts once both are. During play, dragging a model paints a measured **move trail** (`T` hides / `Shift`+`T` clears); the *Enforce Movement Limit* setting (on by default) stops the drag at the model's Advance/Rush-Charge band.

The game **autosaves** every 5 minutes and at every round change into three rotating slots; **CONTINUE** on the start menu reloads the newest one.

### Play solo vs NACHTMAHR

To play a full game against the built-in AI opponent:

1. Give NACHTMAHR an army — either pick **Solo against NACHTMAHR** in step 04 of the table setup ("Who is at the table?") and let NACHTMAHR bring one of its own pre-built lists (pick a faction, a points bracket and the seat it plays; the points options come from the selected game system; the list is fetched from the asset CDN, cached for offline play, and stands in its seat when the table opens), or **import a second list** at the table and tick **AI-controlled (Solo)**.
2. Follow the **guided deployment**: a roll-off decides who picks a table edge and deploys first, then both sides place units alternately with explicit hand-over clicks (Scout, Ambush and Infiltrate reserves are handled for you).
3. On **Start Game**, play alternates unit by unit. You act through the **radial menu** — **Shoot**, **Fight** or **Cast**, and you move by hand (or turn on **Settings → Gameplay → Assisted Move and Attack** — off by default — to add **Charge**, **Advance & Shoot** and **Rush** with a landing preview to the radial menu; online rooms must use Automatic rules) — with real dice in the tray for both sides; NACHTMAHR takes its own activations, and **every applied rule writes a battle-log line** so you can follow (and audit) each decision. The remaining uncovered special rules are a small residue; the battle log names any rule it applies (or asks for manual handling) per unit, so you can apply the rest by hand.

NACHTMAHR is a game AI (no LLM) that runs entirely offline and never cheats. On Windows, Linux and macOS it plays with its new AI model **Erlkönig**, a trained neural network (value net) that ships with the game and runs in the Rust rules core. Age of Fantasy: Regiments is the exception: it plays without Erlkönig and uses a hand-written evaluation. The game needs that core: if it does not load, the start menu shows a "Rules core missing" screen and opens no table. The solo picker offers one opponent, NACHTMAHR at full strength; the Trial by Fire lessons play a gentler preset. See [`KNOWN_ISSUES.md`](KNOWN_ISSUES.md) for the solo caveats.

### Missions, combat effects and Calm Mode

The solo panel has a **Mission** picker: the plain Duel, or one of the catalogue missions (Relic Hunt, Capture & Hold, The Raid, Ambush, Last Stand, VIP Escort, The Rescue, Smash & Grab and more).

What a resolved attack or cast did is drawn at the table: result marks over the models, shots, falls, spell effects and hero auras. They only show what the rules decided. In Settings, **Combat Effects** switches them all off and **Gore** (Off / Normal / Extra) sets how bloody they look. **Calm Mode**, also in Settings and off by default, turns down combat effects, motion, tilt-shift and pulsing selection aids in one click; switching it off restores your own choices.

After an update the start menu shows a short **What's new** sheet once (English); **Help & feedback → What's new?** reopens it.

### Camera

| Action | Control |
|---|---|
| Rotate | Right-drag |
| Pan | Middle-drag |
| Zoom | Mouse wheel |

### Select and move objects

| Action | Control |
|---|---|
| Select | Left-click |
| Add to selection | `Alt`+Left-click |
| Box select | Left-drag on the table |
| Move | Left-drag the selected object |
| Rotate | `R` |
| Delete | `Del` / `Backspace` |
| Copy / Paste / Duplicate | `Ctrl`+`C` / `V` / `D` |
| Take back the last finished move | `Ctrl`+`Z` (until dice roll / next activation / the answer or set-up it made is confirmed) |
| Arrange selected (rows) | `1`–`9` |
| Arrange selected (arrow) | `Shift`+`A` |

### Measuring and display aids

| Action | Control |
|---|---|
| Range rings (3″ / 6″ / … / 24″) | `G` — cycles; `Shift`+`G` clears |
| Movement reach (Advance + Rush/Charge bands) | `M` — toggles |
| Pin a ruler on the table | `P` — persists for all players; `K` clears yours; `Shift`+`K` (host) clears all |

### Dice

Press **Roll** in the dice tray to roll physics D6 dice. Results appear in the shared dice log (visible to all players in multiplayer).

For the full control reference, see the **Controls** section in [`README.md`](../README.md).

---

## Import an army

1. Open your army list in [Army Forge](https://army-forge.onepagerules.com/) and copy the share link.
2. In Niemandsland, open the left panel (☰) on your table, choose **Import OPR Army…** and paste the link.
3. The game fetches the list via the OPR API and downloads the faction's 3D models from the asset CDN on first use (internet required; cached afterwards).

The game plays OnePageRules **3.6** for Grimdark Future, Age of Fantasy, Firefight and Skirmish, from the **3.6.1** army books (Regiments still plays 3.5.1). A book on other rules still imports, with a warning that names both versions; a save made on other rules, or a player on other rules in an online room, is refused.

Each model appears on the table with its base size, wound counter, and status tokens. Units show coherency indicators and a docked info card.

---

## Multiplayer

Multiplayer runs **per table — Automatic or Manual**. On **Automatic** (one player asks, the other confirms) the game resolves
turns, combat and the modelled rules for both sides: one unit per side in turn, the host owns the turn, and each player rolls
their own dice on their own tray. On **Manual** there is no dice or combat automation — you alternate activations and call the
rules like at a real table; either player can drop back to Manual at once. The rule lines the game applies (or asks you to apply
by hand) are shared on both screens.
When the second player sits down, the host is asked once whether to play with rules automation; the
**Rules** section of the left panel (shown once an army is imported) holds the switch, also for a hot-seat table with no AI.
It supports **2 players** over LAN or the internet. Both players must run the **same version** and play the **same rules version** — the version handshake will reject a mismatch.

**Host a game**

1. Choose **Play online → Create a room** from the start menu.
2. Share your **room code** with the other player (or make the room public so it appears in the room browser).

**Join a game**

- Choose **Play online → Join with a code**, enter the host's room code and click **Join**, or
- Open **Play online → Public tables** to see listed public rooms and join by clicking.

State (models, terrain, dice) syncs automatically. Player names, cursors, and avatars are visible to both sides.

---

## Reporting a bug

- **In-game:** Press `F12` to capture a screenshot and bundle it with the anonymised log into a zip on your Desktop — attach it to a bug report.
- **Start menu:** Use **Help & feedback → Report a problem** to export a scrubbed diagnostic bundle.
- **GitHub:** [Open an issue](../../../issues/new/choose) using the Bug report template.

For known limitations and alpha caveats, see [`docs/KNOWN_ISSUES.md`](KNOWN_ISSUES.md).
