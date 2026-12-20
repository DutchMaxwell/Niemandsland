# Documentation index

Start with the repo entry points: [`../README.md`](../README.md) (project overview) ·
[`../PROJECT_STATUS.md`](../PROJECT_STATUS.md) (what works) ·
[`ROADMAP.md`](ROADMAP.md) (what's planned) ·
[`../CHANGELOG.md`](../CHANGELOG.md) (history). This folder holds the deeper technical docs.

## Core

| Doc | Contents |
|---|---|
| [`../PROJECT_STATUS.md`](../PROJECT_STATUS.md) | What works / in progress |
| [`ROADMAP.md`](ROADMAP.md) | Prioritized plan + how feature requests flow |
| [`GETTING_STARTED.md`](GETTING_STARTED.md) | First game: import an army, play, save |
| [`KNOWN_ISSUES.md`](KNOWN_ISSUES.md) | Honest alpha limitations & caveats |
| [`ARCHITECTURE.md`](ARCHITECTURE.md) | Systems, scripts, data flow, networking, scaling |
| [`DEVELOPMENT.md`](DEVELOPMENT.md) | Build, run, test (Godot 4.6 / Flatpak / gdUnit4) |
| [`CODING_STANDARDS.md`](CODING_STANDARDS.md) | Coding standards, including [`6.5 Automated checks`](CODING_STANDARDS.md#65-automated-checks) |
| [`RULES_PIPELINE.md`](RULES_PIPELINE.md) | How a rule goes from the book to the map, the core, the battle log and its tests |
| [`TESTING.md`](TESTING.md) | Test layers, CI jobs, identity games, AI timing, two-instance multiplayer |
| [`glossary.md`](glossary.md) | Shared vocabulary used in code, tests, docs and pull requests |
| [`../.github/pull_request_template.md`](../.github/pull_request_template.md) | What a pull request description contains: the change, the evidence, the merge risk |
| [`RELEASE_NOTES_TEMPLATE.md`](RELEASE_NOTES_TEMPLATE.md) | How a release's `CHANGELOG.md` section is laid out; that section is the release body |

## Architecture decisions

| Doc | Contents |
|---|---|
| [`adr/README.md`](adr/README.md) | Architecture decision records and their index |

## One core

| Doc | Contents |
|---|---|
| [`one_core/PARITY_RULING.md`](one_core/PARITY_RULING.md) | Parity ruling and how the core and table agree |
| [`one_core/SWITCHES.md`](one_core/SWITCHES.md) | One-core switches and environment variables |
| [`one_core/STATE_DELTA_INVENTORY.md`](one_core/STATE_DELTA_INVENTORY.md) | State-delta inventory |

## Reference

| Doc | Contents | Status |
|---|---|---|
| [`ASSET_DELIVERY.md`](ASSET_DELIVERY.md) | On-demand 3D models + terrain via Cloudflare R2 | Live |
| [`ATMOSPHERE.md`](ATMOSPHERE.md) | Lighting + audio ambience | Reference |
| [`PRIVACY_DATA_SHARING.md`](PRIVACY_DATA_SHARING.md) | What optional game-record sharing would contain; today nothing is sent | Local only |
| [`UPDATE_CHECK.md`](UPDATE_CHECK.md) | In-app update checker | Live |
| [`REGIMENTS.md`](REGIMENTS.md) | Age of Fantasy: Regiments movement trays | Reference |
| [`DEV_BRAIN_BRIDGE.md`](DEV_BRAIN_BRIDGE.md) | Developer-only bridge from the Rust search to a local evaluator | Developer only |

## Visual references

| Doc | Contents |
|---|---|
| [`visual/GRASSLAND_REFERENCE.md`](visual/GRASSLAND_REFERENCE.md) | Opt-in grassland, tundra and desert visual reference scene |
| [`visual/URBAN_REFERENCE.md`](visual/URBAN_REFERENCE.md) | Opt-in urban ruins visual reference scene |

## Archive

| Doc | Contents | Status |
|---|---|---|
| [`archive/README.md`](archive/README.md) | Historical plans, design notes and snapshots — not maintained | Archive |

## Specs

| Doc | Contents |
|---|---|
| [`../openspec/specs/`](../openspec/specs/) | Living specs: what `main` does today |

## Tools

| Doc | Contents |
|---|---|
| [`../relay/README.md`](../relay/README.md) | WebSocket relay for internet multiplayer |

The offline 3D asset pipeline (image-gen → TRELLIS → GLB, terrain + ambience
generators, R2 publish tools) lives in a separate private repository; this repo
consumes only its outputs, delivered on demand from Cloudflare R2 (see
[`ASSET_DELIVERY.md`](ASSET_DELIVERY.md)).

## External

- [Godot docs](https://docs.godotengine.org/en/stable/) ·
  [GDScript style guide](https://docs.godotengine.org/en/stable/tutorials/scripting/gdscript/gdscript_styleguide.html)
- [OnePageRules](https://onepagerules.com/) ·
  [Army Forge](https://army-forge.onepagerules.com/)
