# Niemandsland

Play **Grimdark Future** and **Age of Fantasy** on a free 3D tabletop for [OnePageRules](https://onepagerules.com/).
Bring your Army Forge list and play online, share a screen with a friend or take on NACHTMAHR, the built-in solo opponent.

[**Download for Windows, Linux or macOS**](../../releases) · [First game](#quick-start) · [Known issues](docs/KNOWN_ISSUES.md)

![Pink rings spiral around Teqi and the Chameleons between snow-covered pines.](docs/media/front_page.webp)

*Age of Fantasy, round three. Teqi rolls a five for Jaguar Pounce. Three Drained Soldiers fall. The computer plays both sides.*

<!-- The version badge and the Status line below track `application/config/version`
     (project.godot) — the single source. Bump them at release per docs/DEVELOPMENT.md
     (§ Release checklist). -->
[![License: MIT](https://img.shields.io/badge/License-MIT-yellow.svg)](https://opensource.org/licenses/MIT)
[![Godot](https://img.shields.io/badge/Godot-4.6-blue.svg)](https://godotengine.org/)
[![Status](https://img.shields.io/badge/Status-0.3.16.0--alpha-orange.svg)](../../releases)

> **Status: public alpha (`0.3.16.0`).** Niemandsland is an independent fan project with open-source code
> under the MIT license. It has no affiliation with OnePageRules.

## Features

**Choose who handles the rules.** On an Automatic table the rules core resolves combat, spells and morale.
The battle log shows which rules applied. On a Manual table you move the miniatures and make the calls yourself.

**Measured rule coverage.** The computer knows every rule name printed in the four 3.6.1 army books; the
table shows the counts. That does not mean every rule is free of faults: see the
[known issues](docs/KNOWN_ISSUES.md).

| System | Books (populated / total) | Rule occurrences | Distinct applied rule names | Unmodeled occurrences |
|---|---:|---:|---:|---:|
| Grimdark Future | 48 / 49 | 25,144 | 340 | 0 |
| Age of Fantasy | 40 / 41 | 11,818 | 315 | 0 |
| Firefight | 54 / 56 | 17,773 | 315 | 0 |
| Skirmish | 46 / 48 | 9,979 | 295 | 0 |

Age of Fantasy: Regiments (3.5.1) is not part of these counts.

**Share a battlefield.** Fight through a ruined town in Age of Fantasy: Skirmish or climb the ladders of Tiefwerk in
Grimdark Future: Firefight. Send a friend the board code for a rematch on the same terrain.

![An Orc fires along the edge of a green acid pool. Ladders link three occupied platforms above the fighters on the floor.](docs/media/front_page_play.webp)

*We placed the miniatures on all four levels for this Firefight shot. The little robots in front form one Bot Swarm on a single base. A script hid the player markers in both pictures.*

To play on this terrain, choose a **4 × 4 ft** table in **Grimdark Future: Firefight**,
select **Auto-Generate Layout**, enter `TW-3-74` in **Paste code** and press Enter.

**Rules editions.** Grimdark Future, Age of Fantasy, Firefight and Skirmish use 3.6.1.
Age of Fantasy: Regiments uses 3.5.1.

See [what works today](PROJECT_STATUS.md#works-today) and [what’s next](docs/ROADMAP.md).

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
godot --headless --editor --quit --path .   # import once: registers the extension and compiles every script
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
| Pan | `W` `A` `S` `D` or middle-drag |
| Zoom | Mouse wheel |
| Measure | `Shift`+drag on the table (hold `Shift` as you press) |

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
| Cycle frontage (models per rank) on selected regiments in sandbox and manual play | `B` |
| Axis-locked drag (forward/backward only) | drag a regiment, then hold `Shift` (holding `Shift` before the press measures instead) |
| Mouse-driven rotation (R held) | `R` (drag mouse) |
| Take/revive casualties (pooled Tough(1)) | Right-click model → `W` |
| Take back the last finished move | `Ctrl`+`Z` (until dice roll / next activation / the answer or set-up it made is confirmed) |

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
- [`docs/KNOWN_ISSUES.md`](docs/KNOWN_ISSUES.md) — alpha limitations & caveats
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
