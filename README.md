# Niemandsland — A Fan-Made Tabletop Simulator for OnePageRules Game Systems

A desktop tabletop simulator focused on miniature wargames, with first-class
support for [OnePageRules](https://onepagerules.com/) (Grimdark Future / Age of
Fantasy). Built in Godot.

<!-- The version badge and the Status line below track `application/config/version`
     (project.godot) — the single source. Bump them at release per docs/DEVELOPMENT.md
     (§ Release checklist); never hardcode a version elsewhere in the UI. -->
[![License: MIT](https://img.shields.io/badge/License-MIT-yellow.svg)](https://opensource.org/licenses/MIT)
[![Godot](https://img.shields.io/badge/Godot-4.6-blue.svg)](https://godotengine.org/)
[![Status](https://img.shields.io/badge/Status-0.3.16.0--alpha-orange.svg)]()

> **Status: public alpha (`0.3.16.0`).** The tabletop sandbox, OPR army import, multiplayer
> and the 3D-model pipeline work. Each table runs **Automatic or Manual**: on Automatic the game
> resolves turns, combat, spells and terrain effects for both sides — solo against the built-in AI
> (NACHTMAHR), human-vs-human online, or two players at one screen (hot-seat); on Manual it is a sandbox that shows but does not
> decide. See [`PROJECT_STATUS.md`](PROJECT_STATUS.md) for the honest
> done / in-progress / planned breakdown, and [`docs/ROADMAP.md`](docs/ROADMAP.md) for what's
> planned next.
>
> **Rules version:** Grimdark Future and Age of Fantasy play OnePageRules **3.6** (army books at edition
> **3.6.1**); Firefight and Skirmish play the 3.6.1 core rules, Regiments still plays 3.5.1. The game
> shows the rules version next to the game version.

## Features

What the code actually does today:

- **Solo mode vs NACHTMAHR** — play a whole game against the built-in opponent. NACHTMAHR is a
  game AI (no LLM) that decides entirely offline and never cheats. In the Windows, Linux and macOS builds it
  plays with its new AI model **Erlkönig**: a search guided by a trained neural network (value net)
  that ships with the game and runs in the Rust rules core. The game needs that core to run: where it does not load,
  the start menu says so and opens no table. Mark an imported army as AI-controlled,
  or let NACHTMAHR bring one of its own pre-built lists (fetched at runtime, cached locally).
  Deployment is a click-guided rulebook flow (roll-off, alternating placement, scouts, ambush
  arrivals), and you shoot, fight and cast through the radial menu with real dice in the tray.
  Hundreds of special rules resolve automatically across all five systems. The last measured coverage
  (446 of 452 rule names for GrimDark Future and Age of Fantasy, 2026-09-13) was taken on the 3.5 books,
  before the 3.6.1 army books and before every rule moved into the rules core; it has not been
  re-measured since. Firefight, Skirmish and Regiments load the same registry but carry no measured figure yet. **Every applied
  rule writes its own battle-log line** — the remaining uncovered special rules are a small
  residue, and the battle log names any rule it applies (or asks for manual handling) per unit, so
  you can apply the rest by hand. When your unit takes wounds and the choice matters (Tough models,
  mixed loadouts), **you allocate them by clicking** — LMB places one wound, RMB auto-allocates
  the rest. Four selectable difficulty grades (Dämmerung, Zwielicht, Finsternis, Albtraum; Albtraum, the default,
  is the Erlkönig-driven one), picked in the solo panel and remembered between games.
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
  rendered in a scaled SubViewport (see [Scaling](#scaling-conventions)); click a die to colour-tag
  it (e.g. red = Rending), with the cup composition and colours synced live in multiplayer.
- **Measurement** — distance measuring in inches.
- **Map layout editor** — top-down 3″ grid, terrain pieces (ruins / forest /
  container / dangerous), front-line + custom-polygon deployment zones, objectives,
  auto-generate, 3D overlay, save/load layouts. (On an **Automatic** table — solo or an agreed
  online room — terrain is rules-active: line of sight, cover, difficult / dangerous ground; on a
  **Manual** table it stays visual — though since `0.3.12` the measure tool's own LOS verdict is
  volumetric and height-aware in every mode.)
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
  each on its own prepared table: First Steps, Build the Table, Bring Your Army, Activate & Move,
  Shooting, Melee, Morale & Shaken, Terrain, Spellcasting, Mission Objectives and a short game against
  NACHTMAHR. Lessons always play against the gentlest difficulty grade.
- **What's new** — after an update the start menu shows a short release sheet once (English);
  **Help & feedback → What's new?** shows it again.
- **Asset pipeline** — the offline pipeline that generates the 3D miniatures
  (image generation → TRELLIS mesh) lives in a separate private repository; the
  game consumes only its R2-delivered outputs.
- **Presentation** — a built-in dark-panel UI style (muted teal accents, gold for primary actions), atmosphere
  presets (Day / Sunset / Night / Overcast / Rain), graphics quality presets, SSAO, glow.

## Quick start

📺 **New here?** Watch the [**tutorial video**](https://makertube.net/w/cuXc5WwBWStr9C2LKZssy1) for a quick tour.

### Play (Windows / Linux / macOS)

Download the latest build from the [**Releases**](../../releases) page, unzip and run it
(`Niemandsland.exe` on Windows, with `Niemandsland.pck` and `nml_core_godot.dll` in the same folder; the
`.x86_64` next to its `.pck` on Linux; `Niemandsland.app` on macOS) — no install. The start menu shows the version; the first log line is
`[Boot] Niemandsland <version> build <hash>`.

> **macOS first launch:** the build is ad-hoc signed but **not notarized** (no Apple Developer
> account), so macOS won't open it on a double-click. **Right-click the app → Open**, then confirm.
> If macOS still says the app *"is damaged and can't be opened"* (older builds, or a strict
> quarantine), clear the download flag once in **Terminal** and open it:
> ```bash
> xattr -dr com.apple.quarantine /path/to/Niemandsland.app
> open /path/to/Niemandsland.app
> ```
> This is expected for an unnotarized app — the file is not actually damaged.

- **Start a table**: **Prepare a new table** in the start menu, pick the game system, the biome and the
  table size, choose who is at the table and lay out the terrain (or leave it empty), then **Create table**. **Continue** reopens your newest save; **Load game** opens any other.
- **Host or join** a multiplayer game from **Play online** in the start menu (Create a room / Join
  with a code / Public tables) — the host shares a room code, the guest enters it. **Both players
  must run the same version** (the exact-match handshake won't connect otherwise).
- **Import an army** with **Import OPR Army…** (left panel, opened with ☰) by pasting an
  [Army Forge](https://army-forge.onepagerules.com/) list link. A faction's 3D models download on
  first use (cached afterwards) — internet required.
- **Play solo**: import a second list with **AI-controlled (Solo)** ticked, or let NACHTMAHR pick
  one of its own (faction + points), then follow the guided deployment into round 1.
- Honest alpha caveats are in [`docs/KNOWN_ISSUES.md`](docs/KNOWN_ISSUES.md); hit **Help &
  feedback → Report a problem** in the start menu to save an anonymised diagnostics file you can attach to a bug report.

### From source (developers)

Requires **[Godot 4.6](https://godotengine.org/download)** (Forward+ renderer) and a **Rust toolchain**: the
Rust rules core (`core/`, loaded as a GDExtension) is mandatory at runtime. Without it the start menu shows a
"Rules core missing" screen and opens no table, so build and install it before the first run (and after every
change under `core/`):

```bash
git clone https://github.com/DutchMaxwell/Niemandsland.git
cd Niemandsland
cargo build --release --features onnx-tract --manifest-path core/nml-core-godot/Cargo.toml
bash core/install_gdextension.sh
godot --headless --import    # re-import once so Godot picks up the extension
godot --path . --editor      # open in the editor, then F5 to run
# or run directly:
godot --path .
```

Main scene: `scenes/startup_menu.tscn`. For headless build/run/test commands (incl. the Flatpak
invocation and the gdUnit4 test runner), see [`docs/DEVELOPMENT.md`](docs/DEVELOPMENT.md).

## Controls

| Camera | |
|---|---|
| Rotate | Right-drag |
| Pan | Middle-drag |
| Zoom | Mouse wheel |

| Objects | |
|---|---|
| Select / multi-select | Left-click / `Alt`+Left-click |
| Box select | Left-drag on table |
| Move / rotate | Left-drag / `R` (live degree readout) |
| Snap rotate to 90° (any selectable — units, loose models, terrain) | `Ctrl`+`R` |
| Delete | `Del` / `Backspace` |
| Copy / paste / duplicate | `Ctrl`+`C` / `V` / `D` |
| Arrange (multi-select) | `1`–`9` rows, `Shift`+`A` arrow |

| Regiments (AoF:R) | |
|---|---|
| Toggle 45° arc quadrants (front/flank/rear) — selected unit | `F` (nothing selected: all regiments) |
| Cycle frontage (models per rank) on selected regiments | `B` |
| Axis-locked drag (forward/backward only) | `Shift`+drag |
| Mouse-driven rotation (R held) | `R` (drag mouse) |
| Take/revive casualties (pooled Tough(1)) | Right-click model → `W` |
| Take back the last finished move | `Ctrl`+`Z` (until dice roll / next activation) |

| Other | |
|---|---|
| Roll dice | **Roll** button in the dice tray |
| Range rings / movement / pin ruler | `G` / `M` / `P` |
| Sight & range fan (selected unit) — press again with the same unit selected to clear; `Shift`+`F` clears all fans | `F` |
| Hide / clear move trails | `T` / `Shift`+`T` |
| Export the battle log to a text file | `F8` |

## Project layout

```
Niemandsland/
├── scenes/            # startup_menu.tscn (main), main.tscn, dialogs
├── core/              # Rust rules core (Cargo workspace: nml-core, the Godot
│                      # extension nml-core-godot, Python bindings nml-core-py)
├── scripts/           # ~340 GDScript files, incl. scripts/solo/ (see docs/ARCHITECTURE.md)
├── tools/             # developer and CI tools
├── addons/            # gdUnit4 (tests)
├── test/              # gdUnit4 test suites
├── assets/            # models, miniatures, terrain, UI
├── relay/             # WebSocket relay server for internet multiplayer
└── docs/              # architecture, development, design docs
```

Autoloads: `ThemeManager`, `GraphicsSettings`, `AudioManager`, `UiFeedback`, `UpdateChecker`.

## Scaling conventions

1 Godot unit = 1 metre. Tables and movement use real-world scale (a 4×4 ft table is
1.22 m). Miniatures are ~16–60 mm. Because Godot's physics is unreliable at that
scale, **dice run in a separate scaled SubViewport** (our own MIT `dice_tray.gd` /
`dice_d6.gd`), and table dice are display-only. Conversions: `INCHES_TO_METERS = 0.0254`,
`MM_TO_METERS = 0.001`.

## Documentation

- [`PROJECT_STATUS.md`](PROJECT_STATUS.md) — current status & roadmap
- [`docs/GETTING_STARTED.md`](docs/GETTING_STARTED.md) — player quickstart (install, host/join, import an army)
- [`docs/archive/ROAD_TO_ALPHA.md`](docs/archive/ROAD_TO_ALPHA.md) — the `0.3.6` Alpha release plan & checklist (shipped 2026-06-23 — historical)
- [`docs/KNOWN_ISSUES.md`](docs/KNOWN_ISSUES.md) — honest alpha limitations & caveats
- [`docs/ROADMAP.md`](docs/ROADMAP.md) — curated feature backlog (Now / Next / Ideas / Shipped)
- [`docs/ARCHITECTURE.md`](docs/ARCHITECTURE.md) — systems & code map
- [`docs/REGIMENTS.md`](docs/REGIMENTS.md) — Age of Fantasy: Regiments design notes
- [`docs/DEVELOPMENT.md`](docs/DEVELOPMENT.md) — build, run, test

## Security note

This repo contains no secrets or hardcoded credentials. The separate asset-pipeline
repository holds its own API tokens (git-ignored there).

## Feedback & contributing

This is an early alpha — **feedback is the most valuable thing right now.** Found a
bug or have an idea? [Open an issue](../../issues/new/choose) and pick the 🐞 **Bug
report** or 💡 **Feedback / idea** template.

Curious what's planned? See the **[roadmap](docs/ROADMAP.md)** (and how requests flow
from idea to shipped).

Want to contribute code? See **[`CONTRIBUTING.md`](CONTRIBUTING.md)** for the dev
setup, the test workflow and the PR flow. In short: Godot 4.6, branch off `main`,
conventional commits, gdUnit4 + relay tests green, then open a PR. Coding standards:
[`docs/CODING_STANDARDS.md`](docs/CODING_STANDARDS.md).

## Credits & license

MIT — see [`LICENSE`](LICENSE). UI fonts (Inter, Orbitron, Source Code Pro) under SIL OFL
and [Phosphor](https://phosphoricons.com) icons (MIT); dice are our own MIT implementation.
Full third-party attributions in
[`THIRD_PARTY.md`](THIRD_PARTY.md).

## Not affiliated / responsible

Niemandsland is a free, non-profit, open-source fan project (MIT code, CC-BY-SA generated
assets). It is not affiliated with, endorsed by, or sponsored by OnePageRules. It bundles no OPR
rules text, files, art or marks; the rules are OPR's, available free at onepagerules.com, and army
lists come from OPR's Army Forge. Responsible: Andreas Kesberg, privacy@niemandsland.xyz.
