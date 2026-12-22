# Roadmap

Niemandsland is an early alpha. This is the **living, prioritized view** of what's
planned and where ideas go. For what already works see
[`PROJECT_STATUS.md`](../PROJECT_STATUS.md); for shipped history see
[`CHANGELOG.md`](../CHANGELOG.md).

## How a request flows

```
💡 Idea  →  🔍 Triage  →  📋 Next  →  🔨 In progress  →  ✅ Shipped
            (maintainer
             accepts / declines)
```

- **Submit** ideas and bugs as [GitHub issues](../../../issues/new/choose) (Bug report /
  Feedback templates) — that's the intake.
- The **maintainer triages**: accepted items move to **Next**, raw ideas to **Ideas**.
  Nothing is owed an outcome; this is a hobby project (see
  [`CONTRIBUTING.md`](../CONTRIBUTING.md)).
- Each item stays short: **title · why · size (S/M/L) · status · link**.

## 🔨 Now (in progress)

- **Sight-fan performance follow-up (NML-986).** Phase A shipped the single volumetric
  line-of-sight truth in `0.3.12.0-alpha` — every sight question resolves through one 3D eye-to-eye
  check, now the rules core's sight (`NmlSight`), shared by the ruler, the sight fan, the engine and the AI. This follow-up is a
  performance pass on the sight fan's own drawn overlay, so it can walk that same volumetric truth
  on wide tables without a frame-cost regression. _M_
- **Elevation — Phase B/C/D (NML-972).** Heights are rules, not scenery: Phase B1 (climbing pays its
  inches, melee reaches only 4" up/down, coherency's 3" allowance is real elevation, the player can
  pick a ruin floor) shipped; Phase B2 lets the AI movement planner climb pieces up to 3"; Phase C, skirmish jump/fall and ruin ledges (GFF p.14/p.55), shipped in the rules core (rules epochs 100, 106, 107); Phase D lets the AI value elevated
  firing spots by sight gain only. _L_
- **Guided tutorial — course expanded in `0.3.10.0-alpha`.** Event-gated guided play on the real table
  (coach-mark spotlight overlay; steps advance on real signals, never a "Next" button). The course now
  runs **62 steps across 11 chapters**: camera & table · selecting · moving/rotating/arranging ·
  measuring & rings · the full dice tray · unit cards & the radial menu · wounds, casualties & revive ·
  a real army import · table & casual terrain · the competitive map-layout editor · movement & trails —
  with a bundled offline board (`assets/tutorial/tutorial_board.nml`, no Army Forge dependency), the
  two-question self-assessment, and per-lesson persistence + resume/replay chapter picker
  (`user://tutorial.cfg`). The rules/solo track (activation, shooting, melee, morale, objectives, a spell
  lesson and a finale against NACHTMAHR) shipped in `0.3.14.0-alpha` as new Game School chapters.
  **Remaining:** context first-time tips and the MP guest toast track are still open. _M_

## 📋 Next (post-Alpha — Beta + alpha-feedback driven)

Deferred out of Alpha by maintainer decision (2026-06-23): the 2-player game is shipped + soak-
validated, so the rest waits for **alpha feedback** or the **Beta** cycle.

- **Age of Fantasy — factions + Regiments** — generate the AoF faction 3D models via **Model Forge
  V2** (→ R2; this also resolves the `saurians` ↔ `saurian_starhost` faction-folder mismatch). The
  **Ratmen** ship in `0.3.13.0-alpha` ([#1076](../../../pull/1076)).
  Live Regiments import vs a real `aofr` list is **verified** (2026-06-29). **Regiments handling polish — SHIPPED:** auto-face-on-drop
  facing fix (P0); frontage cycle (Shift+F), axis-locked drag (Shift+drag), pivot snap (Ctrl+R),
  mouse-driven rotation (R-hold, AoF:R p.8 "Pivoting"); pooled-wound counter with back-rank casualty
  removal + standard WoundsDialog (p.9, Tough(1) pooled / Tough(X>1) classic), regiment radial menu,
  45° arc quadrants on the selected unit (p.5), live rotation-degrees readout, unit-card for trays.
  **Remaining:** display-only melee aids (two-front-rows highlight, full-rows counter,
  flank/rear morale modifier hint) — not yet built. Beta. _L_
- **MP reconnect — 3+ player hardening** — **mostly shipped in `0.3.8.0-alpha`
  ([#105](../../../pull/105)):** the host peer→slot-table mirror (3+-player avatar/cursor colour agreement
  after a reconnect), the shared wrapping `slot→palette` helper (army bases match presence colour at
  slot ≥ 5), and the regiment tray's serialized `network_id` all landed. The last piece — a
  **guest army-import await timeout** (a stalled import aborts, releases the restore lock, toasts
  the player, and recovers; host can re-import) — **shipped in `0.3.9.0-alpha`
  ([#120](../../../pull/120))**; live 2-instance verification of that timeout path is still outstanding.
  2-player reconnect is shipped + soak-validated. _S_
- **UX polish (feedback-driven)** — measure-on-pickup origin ghost (ESC snaps back) and the contextual
  control hints (hover an object → its hotkeys) **shipped in `0.3.10.0-alpha` ([#140](../../../pull/140))**.
  (The coherency visualizer already rings each model that breaks coherency and draws a labelled line to
  its nearest neighbour, `coherency_visualizer.gd`.) Deeper post-Alpha resilience / accessibility /
  onboarding items live in **Ideas**. _S–M_
- **Solo rules automation — coverage and core parity.** **Spawn** and **Split** now have
  real-table resolvers on `main`; **Traversal** shipped in `0.3.11.0`. These implementations
  are no longer pending resolver waves.
  See [`PROJECT_STATUS.md`](../PROJECT_STATUS.md) for table coverage and its remaining limitations.
  Rust-core fidelity remains separate work: Spawn's activation timing and per-model carrier
  handling still differ from the table ([Spawn design](archive/plans/SPAWN_DESIGN_2026-09-08.md)), and
  movement endpoints are checked by the [position-parity gate](../test/fixtures/position_parity/README.md).
  A table implementation alone does not establish equivalent core behavior. _M_

### Alpha-feedback batch (accepted 2026-07-01) — sorted Now vs soon

> **✅ Shipped in `0.3.7.2-alpha`:** dice-log live-scroll, deployment-zone colour flip, cursor/avatar
> label sizes + avatar fade-on-zoom, movement cap (opt-in), and return/revive units & models.
> **✅ Shipped in `0.3.8.0-alpha`:** the bottom army unit-card dock (D-series + card-UX rounds). The
> items below remain queued (avatar/cursor full rework, background-world toggle).

**📋 Soon (medium — next):**
- ~~**Avatar transparency on zoom**~~ — **shipped in `0.3.7.2-alpha`**: other players see your avatar
  fade as you zoom in, down to a faint ghost at max zoom (camera zoom synced). _shipped_
- ~~**Movement cap (opt-in enforcement)**~~ — **shipped in `0.3.9.0-alpha`** as the "dry brush" cap
  ([#131](../../../pull/131)): the *Enforce Movement Limit* toggle hard-stops a drag at the selected action
  band (Advance / Rush-Charge, Fast- and aura-aware) measured along the painted path. _shipped_
- **Avatar + MP cursor rework** — beyond the label sizes: redesign the two-ring cursor + the avatar
  presentation (the transparency-on-zoom and label-size items fold in here). _M_
- **Background world toggle** — switch the table backdrop between the current hobby-den/starfield and
  a **fantasy world** environment. Needs a fantasy skybox/environment asset. _M_

**🧊 Larger (coming weeks — design/UI/rules):**
- ~~**Change Daemons death-cascade**~~ — **on `main` for Solo games** ([#748](../../../pull/748)): when a
  Split unit's last model dies, the table places the named new unit within the rule's range. Multiplayer
  stays manual play. _shipped_

> _(The **bottom army unit-card dock** (#84–#103) and **Return / revive units & models** (#87–#91)
> that used to head this list shipped in `0.3.8.0-alpha` — see **Recently shipped**.)_

## 🧊 Ideas (icebox — captured, not committed)

- **MP resilience hardening (Beta) — research-backed** — post-Alpha netcode hardening from a deep-
  research pass (the 2-player Alpha path is already validated + soak/fault-tested; these are Beta-grade,
  NOT Alpha blockers). All must be hand-rolled: Godot's `MultiplayerSynchronizer`/`MultiplayerSpawner`
  do **not** work over our custom WebSocket relay (verified). Each is verifiable via the headless
  soak/fault harness (`test/mp/`). In priority order:
  - **Periodic / on-demand authoritative full-state resync** — a host-triggered (or guest-requestable)
    clean full snapshot as a desync-recovery net, alongside the current event sync (Source delta-vs-ACK
    model). The army-import burst is the natural full-snapshot path. _M_
  - **Reconnect session-token + sequence-numbered delta replay** — issue a session token (TTL ~2–5 min);
    on reconnect replay only the events missed since the guest's last sequence number (in-memory host
    event log — a relay restart drops everyone anyway), instead of a full restore. Closes the
    graceful-guest-reconnect gap. _M_
  - **Bounded retry-with-backoff reconnect** — today reconnect is a single 25 s attempt, so a transient
    relay hiccup ends the session; add a few randomized-exponential-backoff retries within a total cap
    (no storm risk at 2 players). _S_
  - **Additive tag-numbered message-schema versioning** — evolve the wire protocol forward/backward-
    compatibly (protobuf model, on Godot's `var_to_bytes`) so minor changes interoperate across builds;
    reserve the hard exact-version refuse for genuine breaking changes. _M_
  - **Periodic state-hash desync check** — host hashes authoritative state, guests compare + request a
    full resync on mismatch (no Godot recipe exists; needs prototyping). _S_
- **Map packs** — bundle / share / load curated board layouts (own Niemandsland-authored first, IP-safe).
  The editor's layout JSON currently drops biome + free-placed sandbox terrain; a pack also needs those +
  a header + a preset picker. Deferred indefinitely (maintainer, 2026-06-25). _M_
- **Dice tray — mid-session join sync** — a late joiner sees the current cup only after the other player
  next changes it or rolls; add a host push of the current cup composition + colour tags on join. _S_
- **In-game self-updater — write-permission handling** — the one-click updater ships with a browser-
  download fallback, but a real Linux test (2026-06-26) showed it **fails when the install dir isn't
  writable** (system/read-only locations would need elevation). Cheap win: detect an un-writable install
  up front and go straight to the download page (never "fail" mid-update). A true self-update for *any*
  location is a known-hard problem (deferred — maintainer); itch.io's butler channel already auto-updates
  that install. The Windows in-place swap has since been tested on a real Windows machine (an in-game
  update from 0.3.12.0, 25.09.2026; [#1073](../../../pull/1073), [#1074](../../../pull/1074)); the macOS
  swap is still untested. _S_
- ~~**Repo `.git` bloat cleanup (~2.3 GB)**~~ — **DONE 2026-06-29.** Diagnosis (`count-objects -vH`)
  showed the *packed* history was only 70 MiB; the 2.22 GiB was **loose unreachable objects** (dangling
  leftovers from the earlier filter-repo rewrites + GLB imports), not large blobs in real history. So no
  rewrite / force-push was needed — a local `git reflog expire --expire=now --all && git gc --prune=now`
  brought `.git` to **70 MB** (`fsck` clean, `origin` untouched). Re-bloat recurs after history rewrites
  or large GLB imports → periodic `gc --prune=now` is the maintenance. _resolved_
- **Multi-level terrain** — per-cell elevation and ramps. (Walkable multi-storey ruin
  floors already shipped via the sandbox terrain; this is the grid-editor / per-cell
  elevation side.) The surface-aware placement raycast (models rest on terrain tops) is
  the groundwork. _L_
- **Symmetric PvP hidden info** — manual hidden deployment, per-unit hide/reveal (reveal when a
  unit acts), and face-down secret objectives. The unowned niche: VTTs only do GM-vs-player fog;
  symmetric PvP hidden deploy + secret missions is unclaimed. Purely human-driven (a toggle, no
  auto-reveal engine). _L_
- **Manual tracker widget** — VP / round / command-point / objective counters the players
  increment themselves (optional stream overlay). State-tracking, not score automation. _M_
- **Colorblind mode + accessibility** — patterns/labels (not colour alone), safe UI scaling, and
  Steam Deck / controller support. Clean gaps TTS leaves to modders. _M_
- **Camera comfort options** — fixed-speed / instant-stop camera (anti motion-sickness), a
  top-down toggle, and snap/alignment helpers on placement. _M_
- **Per-object physics toggle + large-army perf** — a per-object collision/clipping toggle and a
  performance pass for high model counts (our minis are already collision-free on layer 2). _M_
- **Godot 4.7 — upgrade & feature opportunities** _(prerequisite for the sub-items below)_ — bump the
  engine from 4.6. Revalidate the scaled-SubViewport dice physics + default physics, the custom shaders
  (anti-tiling floor, flames) and the Vulkan/NVIDIA MAILBOX swap-chain workarounds; run gdUnit4 + pytest.
  The 4.7 BlendSpace compat-break is N/A (no AnimationTree in the project). Also de-risks the post-Alpha
  macOS port (refactored Metal renderer). _M_
  - **AreaLight3D mood lights** — soft rectangular area light(s) for indoor / showcase moods in the
    ATMOSPHERE presets; today `lighting_controller.gd` is sun + fill `DirectionalLight3D` + `Environment`
    only. A genuinely new light type → wire into the preset table + 2 s blend, gate behind the quality
    tiers (area lights are costlier). _M_
  - **HDR output toggle** — OLED / HDR-display output as a persisted option in `graphics_settings.gd`,
    AgX-tonemap-aware; mind the same swap-chain-recreation caution we already document for the
    fullscreen / MAILBOX path. _S_
  - **Control offset transforms for HUD polish** — `offset_transform_*` animates / rotates / scales
    container-bound Controls without the parent re-layout wiping it: the floating unit-card rule popup
    (`unit_dock.gd`) and the contextual control hints (`control_hints_controller.gd`). (Not the radial menu — it is
    immediate-mode `_draw`.) _S_
  - **3D particle scale / rotation in the process material** — directional rain streaks + varied
    smoke / embers via the new scale-3D / rotation-3D process params (`rain_effect.gd`, `fire_prop.gd`).
    Minor polish. _S_
  - **DrawableTexture2D for HUD / icon textures** — pre-bake glow / gradient textures (the radial-menu
    glow halo is faked with three stacked arcs because `_draw` has no blur) and procedural die-face /
    token icons, instead of per-frame `_draw`. Optional, low value. _S_
- Rules-reference overlays for more game systems.
- **Game replay (event journal → auto playback)** — record a session as an initial `.nml` snapshot plus a
  timestamped EVENT JOURNAL (unit/model moves with exact from→to table coordinates, dice results, wounds,
  activations, rounds) and play it back automatically — "watch this game" files. The central Battle-Log
  seams are already replay-grade: `object_manager.selection_dropped` carries per-model from→to positions
  (#106); the journal is a separate persistent recorder on those seams (the display log stays a capped
  ring buffer). MP-safe: both clients observe the same central events. (Maintainer, 2026-07-06.) _L_
  - **Cinematic replay** (far future) — a camera director on top of the journal: framing the active unit,
    dice moments, charges — instead of the static top view. _XL, after the base replay_
- ~~**Variant-aware mounting**~~ — **done game-side in `0.3.9.0-alpha`** ([#117](../../../pull/117)): a mounted
  leader resolves a composed `<hero>#<weapon>+<mountslug>` bake first and falls back to the faction mount
  GLB only when no such bake exists. _shipped_
- **Persistent room / async play** — a long-running hosted table (or a turn-based save-file relay flow)
  so players take turns asynchronously; today's answer is save-file exchange + the battle log. We are
  host-authoritative with a dumb relay, so a "persistent room" means either a headless host client or
  relay-side state — both heavy. Community-requested (DE Discord, 2026-07-05). _XL, far future_
- **"Bake-Ladder" — high→low bake + normal-map re-optimization (experiment)** — bake each on-table
  GLB's high-poly detail into a low-poly mesh + normal map: a candidate **3–4× on-table geometry
  reduction** with no visible quality loss. Pipeline-side (Model-Forge) experiment, not yet validated. _M_
- **Runtime LOD for CDN-loaded GLBs** — Godot's automatic mesh LOD is generated at *import* time, so it
  does **not** apply to GLBs loaded at runtime from the CDN; a hand-rolled distance-based LOD (or a
  pre-baked LOD chain carried in the manifest) would cut the draw cost of large armies. Depends on the
  asset pipeline emitting the LOD levels. (The biome trees on the game table already get LODs generated
  at load, `scripts/visual/reference_tree_lod.gd`, [#1083](../../../pull/1083); the miniatures do not.) _M_
- _Community feedback from the alpha lands here first._

## In the current build

**`0.3.17.0-alpha` (unreleased)** brings more automatic spell and aura effects to Firefight and Skirmish.
Choose allies before deployment, single out a joined Hero with Takedown and follow the solo opponent’s
objective rolls in the battle log. Online Regiments games show both players where an automatic move ends
([#5425](../../../pull/5425), [#5412](../../../pull/5412), [#5418](../../../pull/5418), [#5349](../../../pull/5349), [#5301](../../../pull/5301), [#5479](../../../pull/5479)).

## ✅ Recently shipped

See [`CHANGELOG.md`](../CHANGELOG.md).

**`0.3.16.0-alpha` (2026-12-19):** **Generated battlefields, unified rules through edition 3.6.1, and a rebuilt menu and setup.**
**Battlefields**: a 4 × 4 ft table can now be laid with a generated board — the four-tier undercity of Tiefwerk for Firefight and a lived-in ruined town for AoF: Skirmish — each resting on a game table that fades into the dark and shareable by a short code (`TW-…` / `RT-…`), saved in saves and synced online ([#3094](../../../pull/3094), [#3138](../../../pull/3138), [#3268](../../../pull/3268), [#3981](../../../pull/3981), [#5253](../../../pull/5253)).
**Setup & deployment**: a guided five-step table setup ends with a real top-down preview of the table before play, with a visible dice roll-off in the tray and warnings instead of blocks for human placement breaks ([#3823](../../../pull/3823), [#4149](../../../pull/4149), [#4172](../../../pull/4172), [#4044](../../../pull/4044), [#5112](../../../pull/5112)).
**Shared rules & 3.6.1 books**: NACHTMAHR and human play settle moves, charges, shots, spells and skirmish moments (push, falls, Blast splits) through the same rules core up to rules epoch 181; Grimdark Future, Age of Fantasy, Firefight and AoF: Skirmish follow the 3.6.1 army books (~300 skirmish rules, Enhanced skirmish-only rows, Saurians' Reliable when Shooting, AoF: Skirmish any-edge deployment, Caster once per spell, Takedown joined heroes, joined-Hero targeting) ([#4072](../../../pull/4072), [#4100](../../../pull/4100), [#5262](../../../pull/5262), [#5265](../../../pull/5265), [#5266](../../../pull/5266), [#5272](../../../pull/5272), [#5277](../../../pull/5277), [#5283](../../../pull/5283)).
**Menus, lessons & online**: rebuilt main menu over a full-board backdrop, six-page Settings with UI Scale preview, two-track Learn to play lesson page, and a single Play online hub ([#3648](../../../pull/3648), [#3662](../../../pull/3662), [#3760](../../../pull/3760), [#3651](../../../pull/3651), [#5020](../../../pull/5020)).
**Visuals & miniatures**: tracers, impact sparks, ground base rings under one summary badge, better miniature matching and army-book base sizes ([#4169](../../../pull/4169), [#4173](../../../pull/4173), [#5109](../../../pull/5109), [#5113](../../../pull/5113)); see the CHANGELOG for the full list and [known issues](KNOWN_ISSUES.md).

**`0.3.15.0-alpha` (2026-11-11):** **Grimdark Future and Age of Fantasy play OnePageRules rules 3.6.**
The game, the rules automation, the Game School and NACHTMAHR all follow it; Firefight, Skirmish and
Regiments stay on rules 3.5.1 for now.
**Rules**: a 3.6 Army Forge book imports silently and an older 3.5 book still imports with a warning
([#1930](../../../pull/1930), [#1931](../../../pull/1931)); the rules version shows next to the game version ([#1999](../../../pull/1999)); the renamed and reworded special rules,
movement and deployment, terrain (Ruins are Unstable, one Dangerous terrain test per joined unit),
charges and melee, shooting, defence, morale and spells follow 3.6 — the CHANGELOG lists them all; a
joined hero plays as the unit its host leaves behind, and "most models" rules read the living models;
every rule the game applies is named in the battle log as the book names it. **NACHTMAHR**: plays rules
3.6 from its own 3.6 pre-built lists ([#1951](../../../pull/1951)), and its damage, morale, movement and joined-hero estimates
match what the table rolls. **Multiplayer**: an online room keeps to one rules version, and a refused
save or join says why on screen for 15 seconds ([#1939](../../../pull/1939), [#1990](../../../pull/1990), [#2579](../../../pull/2579)). **Game School**: the lessons show the rules
version and teach the 3.6 Dangerous terrain, rout and ruin rules ([#1938](../../../pull/1938), [#2045](../../../pull/2045)). **UI**: models turn toward
their direction of travel while they glide, and NACHTMAHR's miniatures face the enemy after deployment
and moves ([#1910](../../../pull/1910), [#1919](../../../pull/1919)). **Models**: weapons renamed in the 3.6 books keep their models for the Saurians,
Mummified Undead, Havoc Masters and the Ratmen's Rat Ogres ([#1925](../../../pull/1925)–[#1928](../../../pull/1928)). **Fixes**: Lacerate no longer
switches off Regeneration ([#1911](../../../pull/1911), [#1921](../../../pull/1921)); a volley at the other player's unit lets that player roll the saves
([#1828](../../../pull/1828), [#1905](../../../pull/1905)); wounds that leave a unit at half strength trigger its morale test even when no model falls
([#1912](../../../pull/1912)). **Windows**: the game data ships as its own `Niemandsland.pck` next to the executable ([#1906](../../../pull/1906)). **Still off:** Automodus (Charge / Advance & Shoot / Rush) stays switched off while its preview and
target selection are reworked; the groundwork is merged ([known issues](KNOWN_ISSUES.md)).

**`0.3.14.0-alpha` (2026-10-28):** combat effects at the table, rules automation for two human players
(also online), four selectable solo difficulty levels — Dämmerung, Zwielicht, Finsternis and Albtraum, the
default ([#1126](../../../pull/1126), [#1127](../../../pull/1127)) — eight more missions, a rebuilt Map
Layout editor, a dark-panel look across the game, new graphics for every biome, a longer Game School and a
stronger NACHTMAHR; see the CHANGELOG.

**`0.3.13.1-alpha` (2026-09-25):** save/load and multiplayer fixes from a code review (a saved Solo game keeps
its AI opponent, formed regiments survive a save, Load Game is host-only in a session); see the CHANGELOG.

**`0.3.13.0-alpha` (2026-09-25):**
**Menu**: a new main menu over a night-time diorama; the table size (6x4 ft default, 4x4 ft, custom
12–240 in) and the biome are chosen before the match; tilt-shift depth of field on the table camera
([#1069](../../../pull/1069)); the chooser fills the window height at every aspect ratio
([#1081](../../../pull/1081)), and the menu shows a still of the finished backdrop until the live scene
is ready ([#1086](../../../pull/1086)).
**Table**: the chosen biome dresses the game table on the Medium preset and above — display only, line
of sight and rules unchanged ([#1078](../../../pull/1078)); its accepted reference trees stand on it
([#1083](../../../pull/1083)), and mines and signs sit on the surface ([#1082](../../../pull/1082)).
**Solo AI** — on Windows and Linux NACHTMAHR plays with its new model **Erlkönig**: a search planner priced by a trained neural network (value net) in the Rust
rules core, which now ships in those exports ([#873](../../../pull/873), [#874](../../../pull/874),
[#1052](../../../pull/1052)–[#1055](../../../pull/1055)); the planner also offers Advance + shoot
([#1057](../../../pull/1057)), and models move through the core by default, which shortens the AI's
decision wait ([#1060](../../../pull/1060)). macOS, or a build whose core does not load, plays the decision
tree; the game log and the diagnostics report name which ([#1066](../../../pull/1066)). Still one
difficulty grade. **Rules (Solo)**: Split and Spawn resolve on the table — the Change Daemons
death-cascade ([#748](../../../pull/748)); a mission selector in the Solo panel ([#640](../../../pull/640));
rulebook-legal objective placement ([#473](../../../pull/473)). **Multiplayer**: co-op against the AI, a
first version ([#835](../../../pull/835), [#836](../../../pull/836)); round bookkeeping (Fatigue, spell
tokens, growth markers, transport activations) and the line-of-sight line also run in human-vs-human
rooms ([#662](../../../pull/662)–[#665](../../../pull/665), [#667](../../../pull/667)). **Privacy & data
settings** (local only, nothing is sent): a consent screen, preview and local export of the last game
([#684](../../../pull/684), [#876](../../../pull/876), [#892](../../../pull/892), [#1031](../../../pull/1031),
[#1034](../../../pull/1034)); the local game record names the opponent that really ran, and the
destination text no longer promises an upload ([#1090](../../../pull/1090),
[#1091](../../../pull/1091)). **UI**: the dice window is rebuilt in the new house style — classic white
dice on a felt tray ([#1087](../../../pull/1087)); unit cards no longer cut names or rule text off
([#1088](../../../pull/1088)); five in-game HUD defects are fixed ([#1080](../../../pull/1080)); opens on the primary monitor, with a monitor selector
([#365](../../../pull/365)); no more dropped clicks ([#366](../../../pull/366), [#368](../../../pull/368)); `F`
reaches the sight fan again ([#414](../../../pull/414)); the AI-log toggle is back in exported builds
([#416](../../../pull/416)); the off-table tray groups reserves by arrival class ([#832](../../../pull/832));
wreck spill shows a formation ghost at the cursor ([#828](../../../pull/828)). **Models**: the Ratmen
(Age of Fantasy) have their own 3D models for every unit and legal loadout, and weapon teams carry their
team weapon ([#1076](../../../pull/1076)). **Fixes**: Windows in-game updates install every release file
([#1073](../../../pull/1073)), and a Windows game updated in-game from 0.3.12.0 restores the missing
rules core with one restart ([#1074](../../../pull/1074)); model downloads no longer depend on the frame rate
([#1075](../../../pull/1075)); the battle log drops developer lines and false "apply it manually" notes
([#1068](../../../pull/1068), [#1072](../../../pull/1072)); a loaded save no longer reads every unit as a
joined hero ([#1085](../../../pull/1085)); the tutorial table never hands player 2 to NACHTMAHR
([#1092](../../../pull/1092)); a state sync superseded by a connection drop no longer spawns duplicate
models after a reconnect ([#1101](../../../pull/1101)).

**`0.3.12.0-alpha` (2026-08-06):** **Elevation, Phase A** — every sight question (can this unit
see that one, is it in cover, what does the sight fan show) now flows through one volumetric
line-of-sight check (`VolumetricLos`) instead of several flat-map approximations that could
disagree; hills, ruins and walls block by their actual shape, and the AI and the human previews
read the same truth (NML-972, closes NML-968). **AI**: melee never charges or chases a target it
cannot hurt — an expected-wounds floor gates the charge, either way logged
([#321](../../../issues/321)); movement targets get commitment hysteresis so units stop flip-flopping
between similar targets round after round ([#319](../../../issues/319)); a holding caster now says
why it did nothing ([#320](../../../issues/320)); attacker-side spell buffs (e.g. Calculated
Foresight) finally reach the attack they were meant to boost (NML-987); a vehicle-and-walker
keyword clash resolves to the vehicle base size again (NML-993). **Multiplayer**: a persistent
status line and a toast make clear that multiplayer starts as manual play; they follow the
rules-automation level once both players agree to Automatic ([#322](../../../issues/322)).

**`0.3.11.1-alpha` (2026-08-04):** hotfix — a once-per-game move feat (e.g. Speed Feat) no longer
doubled its Advance/Rush bonus into the unit's permanent move bands (NML-982); split fire no
longer offers a dead model's weapon on a heavy-weapon team down to one surviving gunner (NML-983).

**`0.3.11.0-alpha` (2026-08-04):** the community wave collected on `main` since `0.3.10.1` — the
rules-automation push (Reanimation with click-allocation, Reinforcement on a runtime unit factory,
Extended Buff Range, Coordinate, Delayed Action — you can pass a turn now — the three Ambush
variants, nine healed aura families, Traversal), **split fire**, the **Precision Spotter** radial
action, the **combat stage** (paced volleys, melee and casts on a central card), the
**multiplayer rule log** (the opponent reads the same rule lines, 67 routed), the **FEUERTAUFE**
learning-course foundation (work in progress, clearly labelled), transparency floats, and a
release small-items wave (spotting laser visible on the card, Spot bonus named in the To-hit
breakdown, the ruler agrees with roof-height sight, Unstoppable clamps in melee). Full detail in
the `CHANGELOG`.

**`0.3.10.1-alpha` (2026-07-29):** the community hotfix wave from the first days of public play —
**multiplayer**: a slot a connected human occupies can never be driven by the solo automation
([#196](../../../issues/196)); deployment zones reach the guest and stop flashing (geometry host-synced,
visibility/colour-flip strictly local, [#194](../../../issues/194)/[#195](../../../issues/195)). **Movement**:
`Ctrl`+`Z` **movement take-back** (position, facing, chalk + inch proof, MP-synced, [#162](../../../issues/162));
mid-drag corrections refund inside your own chalk ribbon ([#191](../../../issues/191)). **Solo**: click-based
**wound allocation** when the choice matters ([#172](../../../issues/172)); Ambush transports load cargo during
deployment ([#160](../../../issues/160)); Indirect fire without LOS for human players ([#182](../../../issues/182));
Surge/Blast/7+-save log lines ([#193](../../../issues/193)/[#169](../../../issues/169)/[#173](../../../issues/173));
the AI turn keeps the frame loop alive ([#163](../../../issues/163)); the dice tray names what each roll is
about ([#170](../../../issues/170)); draggable deployment control box ([#159](../../../issues/159)).

**`0.3.10.0-alpha`:** the solo update — **NACHTMAHR**, the built-in
opponent (rules-based, deterministic, fully offline; one difficulty at that release, a four-grade ladder since) with alternating
activations, its own objective-marker scoring, round plans and look-ahead activation ordering, and a
battle log that explains every decision; the **AI Opponent** button (since 0.3.16 step 04 of the table setup, "Who is at the table?"; NACHTMAHR brings its own list —
every Grimdark Future faction, 1000–3000 pts, CDN-delivered at runtime, guarded out of the public repo by a CI check,
[#150](../../../pull/150)); the click-guided **deployment flow** (roll-off → edge → alternating placement →
scout band) with full **Ambush / Infiltrate / Vanguard / Re-Deployment** reserve handling; **Shoot /
Fight / Cast** from the radial menu with a live line-of-sight ray, range rings and real tray dice, the
full melee sequence (charge snap to base contact, Counter, Impact, pile-in, strike-back, Fear-adjusted
morale, consolidation) and the complete **spell flow for both sides** with mechanical buff/debuff tokens;
**hundreds of special rules automated** across GF/GFF/AoF/AoFS/AoFR from a per-system rules registry
(100% over the bundled opponent lists, >91% playable book-wide), each with its own battle-log line and an
honest per-unit notice for what is *not* automated; **one measuring truth** (base-edge to base-edge for
shooting, charges, spells and marker control; per-model line of sight from the base edge); **transports
stage 1** (capacity, embark/disembark with 6″ auto-formation, rule-exact cargo spill, MP-synced, save
format 1.7); the **tutorial course at 62 steps / 11 chapters**; the **sight & range fan** (`F`);
**autosave** ([#139](../../../pull/139)); **battle-log export & copy** (F8); measure-on-pickup origin ghost
+ hover hotkey hints ([#140](../../../pull/140)); Ctrl+R 90° snap on every selectable
([#148](../../../pull/148)); the unit-card strip fix wave ([#144](../../../pull/144)–[#147](../../../pull/147));
and an import-path cleanup ([#143](../../../pull/143)). This release also closed out the
**"solo movement overhaul"** backlog item: AI models now steer individually while the unit is held in
coherency, wall segments are real impassable barriers, dangerous terrain is routed around when a free
path exists, and a placement gate guarantees no overlaps and no models inside blocked terrain after
every AI move.

**`0.3.9.1-alpha` (2026-07-15):** hotfix — a heavy Army Forge import
could stall the main loop and blow up the dock unit-cards' spring animation into a NaN, freezing the game;
the animation step is now capped so a card just catches up after a hitch ([#126](../../../issues/126), #137).

**`0.3.9.0-alpha` (2026-07-15):** the movement/UX bundle (#131) —
**Path Painting** (base-width chalk trails, arc-truth distance in ruler + battle log, click-to-measure,
MP-synced move ledger, trail toggle + deployment auto-suppress, backtrack-erase), **1″ spacing**
protection (proximity walls, base-contact snap, no-overlap drops), a **game-phase gate** (Deployment →
Start Game → Playing with an MP ready-sync + save/load), and a **"dry-brush" movement cap** (on by default)
(action-band-aware, Advance/Rush-Charge); the **guided tutorial** foundation (T0 + T1 tool track W1–W7,
#121); **Mummified Undead** live on R2 (#117); "perfectly based" terrain-projected bases (#123);
versioned `.nml` save migration (#119); privacy-preserving relay usage stats (#115); rotate-to-cursor
(#114); guest-import timeout + relay-shutdown-stats fixes (#120/#124); repo-hygiene CI hardening
(#128–#130).

**`0.3.8.0-alpha` (2026-07-08):** unit-card dock rework
(#84–#103), Battle Log incl. remote moves (#99/#101/#106/#112), ctex runtime assets (#85–#93),
dead-model parking (#87–#91), MP 3+ hardening + shared palette (#105), session-wide free-move (#107),
offline-peer singleplayer fix (#108), permanent room-code readout (#110), variant/ctex restore fix
(#111), CDN honest UA (#104), body-AABB model fit (#96).

**`0.3.7.2-alpha` (2026-07-01):** Age of Fantasy: Regiments
handling — frontage cycle, axis-locked drag, pivot snap, pooled-wound counter, radial menu, 45° arc
quadrants, mouse rotation, facing-on-drop; plus dice-by-colour (#77), Swift movement bands (#79),
table-scaled auto-deploy terrain (#83), Ambush/Scout on every tray (#76), type-aware base sizing,
biome dangerous terrain, playtest quick-wins (#78/#80/#81/#82), the Linux self-updater ETXTBSY fix,
and macOS ad-hoc signing; plus the accepted alpha-feedback quick-wins — dice-log scroll, deployment-
zone flip, cursor/avatar labels + avatar fade-on-zoom, movement cap, return/revive units & models,
#79 granted-rule/aura movement, dead-model base fix. **`0.3.7.1-alpha` (2026-06-26):** playtest-feedback patch — 8
playtest fixes (LoS / markers / tokens / formation / rotation / labels / auto-face / load-gate), per-die
colour tagging + live MP sync, a one-click in-game self-updater, a live CDN asset manifest, and the
Ambush/Scout deployment field. **`0.3.7-alpha` (2026-06-25):** the MP reconnect-storm / desync
fix (relay head-of-line block + token host-slot reclaim, diagnosed from a real 2-PC game), the first
**macOS build**, **per-biome terrain**, the Alpha bug reports (#70–74, Banner/Musician/Sergeant), and a
fix to the in-game update checker (it now compares all four version fields — it had been blind to
`0.3.6.x` patches). **0.3.6 round-up (Alpha release):** **MP reconnect fully
solved** — the netcode replatform moved all game messaging off `@rpc` onto a command protocol below
the RPC path-cache (the version-kick reconnect cascade is gone), plus a **relay-restart / idle
self-heal** (the host re-creates its room with the SAME code and guests auto-rejoin, recovering when
the scale-to-zero relay drops its in-memory room; relay deployed v4); a big **OPR unit-card overhaul**
(item-grant hover cascade, faction spell list + spell-range hover ring for casters, item-granted
weapons surfaced as real weapons, fully English card); **correct per-model loadout distribution** (a
Sergeant's gear groups on one model; a weapon-team's enlarged base aligns with its special-weapon
ring); **mount / vehicle base + model** (a Combat Bike / dinosaur brings its own base, scaled from
the larger Tough, plus a fuzzy-matched faction mount GLB); **aircraft flight-stand hover** (~20 cm,
distinct from Flying); and **vehicles fit their base** (oval + Tough-derived bases fill exactly with
no overhang, deterministic long-axis orientation). Earlier highlights (0.3.5 round-up): **in-game F12 bug report
with screenshot** (capture a visual glitch + bundle it with the anonymised log into a zip on the
Desktop — the natural capture for the bugs the text log can't see); the **multiplayer
two-client live test passed** — the reconnect / rate-limit / army-sync cascade was
live-validated across two real clients (wall-clock send-rate cap, host-kick fix, deserialize
yield, restore-lock + `network_id` idempotency, Sort-Table mirror, mid-session tooltip sync);
**anonymous diagnostics / bug-report export** (a scrubbed "Report a problem" bundle — recent
log files, room codes/player names stripped); **auto buff-tokens from special rules** (scanned
on import, synced to both players); **per-model base size from upgrades** (a weapon-team /
Tough-raising model gets a bigger base than its squadmates); and **model orientation on oval
bases** (vehicles along the long axis, walkers crosswise). Earlier (0.3.4 round-up): **casual
sandbox terrain** (grid-free free-placed multi-storey ruins + oval tree-group forests +
anti-tiling floor shader), **3 new factions** (blood / custodian / wolf_brothers), with four more
since (havoc_brothers / knight_brothers / rebel_guerrillas / war_disciples + dark_brothers built
out) — the manifest is now **634 models across 27 factions**, all live on R2, the **multiplayer
sync + reconnect-hardening pass** (imported-army
models + biome sync to peers and late-joiners, paste/delete/arrange replication, own-only
mini movement, import-slot default, phantom-player + abort hardening), and **stable player
identity across reconnect** ([PR #66](../../../pull/66) — a per-install token → canonical slot remap so a
reconnecting player returns to their exact slot/colour/army with no phantom; `network_id`
namespaced by owner so two armies never collide; adversarially reviewed), **persistent
shared rulers** ([PR #64](../../../pull/64) — pin a measurement with P; it stays on the table in the owner's
colour and replicates to everyone, including late-joiners; K clears yours, Shift+K all), and
**base-anchored range rings / auras** ([PR #65](../../../pull/65) — G cycles a per-model radius 3″/6″/…/24″ from
the base edge, Shift+G clears; local display aid), and the **movement reach indicator** ([PR #67](../../../pull/67)
— M toggles per-model Advance + Rush/Charge bands in the player's colour, OPR Fast/Slow aware;
display-only, local). Earlier: **Age of
Fantasy: Regiments**
(movement-tray blocks, square bases, casualty re-rank, save/load, **facing &
front-arc display**), **units as line-of-sight blockers** (`LosRules.units_block_line`,
Asgard standard, display-only), the **UI audio bus** (`UiFeedback` autoload on a
dedicated, independently mutable "UI" bus + hover/click/focus ticks and a volume slider
— shipped as `UiFeedback`, not the originally-planned `UiSound`), **skirmish 6″
coherency** (Firefight / AoF: Skirmish), the asset-CDN decoupling, and the go-public
preparation.

---

<sub>Maintainer/agent note: this file is the curated backlog and the single
forward-looking source. The agent reads it at the start of a session, implements the
top **Now / Next** item, and moves it to **Shipped** with a PR link on merge.</sub>
