# Testing

How Niemandsland is tested: what each layer proves, how to run it, and which CI job runs it. The
rules side of the story, from the book page to the proof, is in [`RULES_PIPELINE.md`](RULES_PIPELINE.md).
Build steps are in [`DEVELOPMENT.md`](DEVELOPMENT.md).

Every new check must be shown able to fail. Plant the fault, show the check red, restore the fault,
show it green, and say so in the pull request.

## The layers

Source counts come from `main` at 740f50df9 (2026-12-22). CI times come from the earlier green runs
at 727857fe3 (2026-12-19), build.yml run 50525216504, rust.yml run 50525216455 and mp-two-instance.yml run
50525216474, plus mp-nightly.yml run 50466803192.

| Layer | What it proves | Size | Command | CI job (minutes) |
|---|---|---|---|---|
| Rust unit tests | Each rule and each epoch leg resolve as the book says; core invariants | 6355 `#[test]` in `core/nml-core`, 55 in `nml-core-godot` | `cargo test --manifest-path core/nml-core/Cargo.toml --release` | rust.yml "Test nml-core" (5) |
| Python bindings + replay gates | Recorded games replay byte-identically at their epoch; tool contracts | 175 `test_*.py` files with 976 tests in `core/nml-core-py/tests/python/`, 71 tool test files | see `AGENTS.md`, "Python bindings" | rust.yml "nml-core-py build, pytest and tools pytest" (5) |
| Clippy + epoch gate | No new lint; a rules-epoch bump follows ADR 0002 | `tools/clippy_gate.sh`, `tools/epoch_gate_check.py` | `bash tools/clippy_gate.sh` | rust.yml "Clippy and epoch gate" (under 1) |
| gdUnit unit suites | Table scripts behave through their public interface | 1803 suites with 12455 `test_` functions in `test/` (all layers below included) | `godot --headless --path . -s res://addons/gdUnit4/bin/GdUnitCmdTool.gd --ignoreHeadlessMode -c -a res://test` | build.yml "gdUnit4 Tests", 6 shards (9 to 16 each) |
| Door and parity suites | The table and the core agree on what the book fixes; goldens replay | 284 suites in `test/one_core/`, 19 fixtures in `test/fixtures/one_core/` | as above, `-a res://test/one_core` | inside the gdUnit shards |
| End-to-end suites | The real `scenes/main.tscn` boots and its own flows work (menus, deployment gate, battle-log export) | 683 suites in `test/e2e/`, harness `test/e2e/e2e_boot.gd` | as above, `-a res://test/e2e` | inside the gdUnit shards |
| Shard coverage | Every suite ran in some shard and every shard printed its summary | `tools/shard_assign.py`, `tools/ci/run_shard_group.sh` | - | build.yml "Shards cover every suite" (1) |
| Relay | The WebSocket relay: rooms, reconnect, churn | 84 tests in `relay/test_relay_server.py`, 4 test files | `cd relay && python -m pytest -q` | build.yml "Relay tests" (under 1) |
| Two-instance multiplayer | Two real Godot peers stay in sync through the relay (section below) | `test/mp/run_two_instance.py` | see below | mp-two-instance.yml (8) |
| Multiplayer soak | Two headless clients under load and faults: no drops, state converges | `test/mp/run_soak.py` | see `DEVELOPMENT.md` | mp-nightly.yml, nightly (16) |
| Export proofs | The exported game loads the core on each platform | `tools/core_ship_probe.tscn`, `tools/assert_ship_probe.py` | - | build.yml exports: Linux (5), Windows (6), macOS (10) |
| Hygiene | No OPR content, no private data, docs version matches the engine, table census current | `tools/hygiene_gate.sh`, `tools/table_census.py` | `bash tools/hygiene_gate.sh` | hygiene.yml |

Pitfalls:

- A suite that fails to parse can report "No test cases found" and still exit 0. Grep the output
  for `SCRIPT ERROR` and `Parse Error` on every run.
- After a new `class_name`, re-run the headless import before the suites (see `AGENTS.md`).

## Identity games

A change that should not change play is proven with two fixed-seed games, both sides played by the
AI: one Grimdark Future game and one Age of Fantasy game. Each is run on the base commit and on
the change. The battle logs (`battlelog.txt`) and the decision records (`decisions.json`) of the
two runs must be identical.

```bash
NML_AI_P1=planner_v0 NML_AI_P2=planner_v0 NML_TOP_K=10 NML_HORIZON=3 \
NML_AI_SEED=7 NML_AI_DICE_SEED=7 \
NML_AI_ARMY1=<list a> NML_AI_ARMY2=<list b> \
NML_ARMY_BOOKS_DIR=<local army books> NML_REQUIRE_RULE_TEXT=1 \
NML_AI_CAPTURE=<out dir> XDG_DATA_HOME=<own dir> \
godot --headless --path . -s res://tools/arena_match.gd
```

- `planner_v0` is the shipped opponent (`SoloDifficulty.preset_for_nachtmahr` in
  `scripts/solo/solo_difficulty.gd`). With the bundled value net wired in, it searches 128 candidates
  at 3 plies (`brain_breadth: 128`). Without the network (the hand-evaluation/fallback path), the
  rules core uses 10 candidates at 3 plies (`SHIP_SEARCH_TOP_K`, `SHIP_SEARCH_HORIZON`). In these
  commands `NML_TOP_K=10` sets the fallback budget; a wired brain still uses its stamped breadth.
- Build the core with `--features onnx-tract`. Without it the packed network does not load and the
  game plays a weaker evaluation, so an identity pass proves nothing about the shipped game. The
  run log prints `brain: onnx <sha>` when the network is loaded.
- The army lists and army books are OnePageRules content. They stay local and are never committed;
  `NML_REQUIRE_RULE_TEXT=1` refuses a game whose rule text did not load.
- Give each run its own `XDG_DATA_HOME`, and warm it with one game first. A cold cache fetches
  assets during the game, and that timing can shift the dice stream.

## AI timing

How long the shipped opponent takes per activation. Measured on 2026-12-19 on `main` at
727857fe3, with Godot 4.6 headless on Linux, an AMD Ryzen 7 6800H (8 cores, 16 threads) and 61 GB
of RAM. The core was built with `--features onnx-tract`, and every log printed `brain: onnx`.

Each AI activation goes through three steps, and each step is timed by its own instrument:

- **capture**: the table state is copied into the core.
  - `PhaseTimer` "capture" in `SoloController._planner_pick_unit`; a mean per activation.
- **search**: the core picks the unit and its action.
  - `PhaseTimer` "search" at the same place; a mean per activation. The instrument accumulates
    sums only, so there is no p50 or p95 for this step.
- **execute**: the picked action is carried out on the table.
  - The `[ACT_PHASE] total_us` line of `SoloController.activate_next_ai_unit`; p50 and p95 over
    all activations.

| System | Games (seeds) | AI activations | Capture, mean | Search, mean (per game) | Execute, p50 / p95 | Game wall time |
|---|---|---|---|---|---|---|
| Grimdark Future | 3 (7, 101, 202) | 127 | 0.05 s | 0.51 s (0.40 to 0.56) | 0.06 s / 0.21 s | 59 to 71 s |
| Age of Fantasy | 3 (7, 101, 202) | 185 | 0.32 s | 1.62 s (1.19 to 2.05) | 0.09 s / 0.53 s | 182 to 221 s |

Method:

```bash
NML_ACT_WALL=1 NML_PROFILE=1 \
NML_AI_P1=planner_v0 NML_AI_P2=planner_v0 NML_TOP_K=10 NML_HORIZON=3 \
NML_AI_SEED=<seed> NML_AI_DICE_SEED=<seed> \
NML_AI_ARMY1=<list a> NML_AI_ARMY2=<list b> \
NML_ARMY_BOOKS_DIR=<local army books> NML_REQUIRE_RULE_TEXT=1 XDG_DATA_HOME=<own dir> \
godot --headless --path . -s res://tools/arena_match.gd
```

- One warm-up game ran first, on its own seed and not counted.
- The games ran one after another, never two at once.
- Both sides are AI, so each game holds both sides' activations.
- The army lists are the local identity-game lists, one pair per system.
- The numbers hold for these lists and this machine. A larger army or a slower machine takes
  longer, and the interactive game adds rendering on top.


## Two-instance multiplayer regression test

`test/mp/run_two_instance.py` starts a local relay and two real headless Godot
clients. It creates one private room, waits for the version handshake and the
host-authoritative slot table, loads the same deterministic fixture in both
clients, and drives the production entry points used by the UI.

The default run covers:

- round-duration spell placement and expiry;
- Fatigued status placement and round reset;
- two round-start ticks of Piercing Growth;
- the live LOS line and sight count over a human opponent;
- co-op (#673): the AI-slot designation sync, the defender's owner being prompted for its
  own saves while the resolver logs a "waiting for" line, and the faces routed back.
- with `--include-rules-online` (CI runs it), after the agreed Automatic room's alternation gate:
  Automodus 3.5, the guest previews Advance & Shoot, clicks and runs it on its own machine; every
  model lands within 1 mm of that preview on both peers, and the host rolls its own saves against
  the volley (the guest's tray rolls none).
- with `--include-one-core` (CI runs it too, with the core installed) or alone with `--one-core-only`:
  the one-core activation flow on both peers in an agreed Automatic room (always on when `NmlCore` is
  installed; the old `NML_ONE_CORE_ACTIVATION` switch is retired). Each
  plain activation runs through the production doors (Activate, a drag, End) and the other table's
  digest check is silent, also for the round's last activation (the guest's, which ends round 1 on
  the host). Then a desync planted on the host is reported, the guest pushes only what differs, and
  the re-check matches. P4.D-25 adds the wound-allocation choice (the switch is ON by default since P4.D-27; run with
  `NML_ONE_CORE_CHOICE_WOUND_ALLOC=0` to see it fail): the host shoots the guest's three plain models with two loadouts, the core asks the wound allocation of the
  OWNER, the guest's own click (the #172 prompt in collect mode) names the last model, and both tables end with it dead
  and the same wounds. The automatic order would take the first models: an answer routed to the host leaves the clicked
  model alive and the wait times out. One command: `python3 test/mp/run_two_instance.py --one-core-only --repeat 1
  --run-dir reports/mp-one-core`.

The driver compares both peers after every step. A timeout, process crash,
English or German GDScript parser/runtime error, wrong expected value, or peer
divergence exits non-zero. After each run it also scans both peer logs for
`[Relay] main loop stalled ...` warnings and fails a green run when any stall
exceeds 15 s: the measured headless-load baseline is 10.5-10.8 s per green run,
so a 5 s limit would be permanently red, while the relay drops peers near its
30 s timeout — 15 s is the honest ceiling between the two. Raw logs and
snapshots remain in the requested run directory. Temporary `XDG_DATA_HOME`
directories are separate for each peer and are removed on success and failure.

### Run

Install the relay's Python requirements first. The complete acceptance command
runs the scenario three times and compares normalized snapshots:

```bash
python -m pip install -r relay/requirements.txt
python test/mp/run_two_instance.py --run-dir reports/mp-two-instance
```

With a Flatpak Godot installation:

```bash
python test/mp/run_two_instance.py \
  --godot "flatpak run --filesystem=home --share=network org.godotengine.Godot" \
  --run-dir reports/mp-two-instance
```

The run directory must be new. `--repeat 1` is useful while developing a
scenario; the default remains three because snapshot determinism is part of the
test contract. Use `--timeout 120` to change the per-scenario deadline. The
driver chooses a free relay port unless `--port` is supplied and waits for at
least 3500 MB of available memory before starting either Godot process.

The activation-economy transport scenario (#665, merged) passes and runs with
`--include-transport`: two extra checkpoints (15 instead of the default 13).
The default three-pass command stays at 13 checkpoints.

```bash
python test/mp/run_two_instance.py --run-dir reports/mp-two-instance-transport \
  --repeat 1 --include-transport
```

### Artifacts

Each `run-NN/` contains `host.log`, `guest.log`, `relay.log`, the raw checkpoint
JSON files, and `deterministic-snapshots.json`. The root contains
`determinism.json` on success or `failure.json` on failure. Determinism comparison
replaces only the relay's cryptographically random room code, including its
formatted occurrence in the battle log; unit state, marker state, flags, LOS
result, and the rest of each battle-log tail remain in the comparison.

The effective standard status markers are represented by `status_markers` in a
snapshot. This is deliberate: the acting peer stores Fatigued/Shaken/Activated
in unit flags, while the receive path also retains the corresponding wire marker
name in a model's generic marker array. Custom and spell marker names remain in
the per-model `markers` arrays.

### Add a scenario

1. Add a small deterministic unit to `_setup_fixture()` only when the existing
   fixture cannot express the case. Keep stable unit and network IDs.
2. Add a command in `_run_command()` that calls the production entry point used
   by the UI. Do not call a `NetworkManager.sync_*` or RPC method directly.
3. Send the command only to the acting peer from `Run.scenario()`. Commands sent
   to both peers are reserved for local fixture setup that produces no network
   traffic.
4. Wait on the resulting state predicate, then call `checkpoint()`. Include a
   unit/property diagnostic so a RED result identifies the peer, unit, expected
   value, and actual value.
5. Prove the test RED by reverting the relevant fix in a scratch worktree, then
   restore the fix and run the default three-pass command.

Synchronization is state-driven. Short polling intervals only re-read process
and snapshot state; fixed sleeps are not used as proof that a network action has
arrived.

### Known limitations

- The harness verifies two-player relay sessions. It does not cover 3+ player
  slot assignment or reconnect/fault behavior; `test/mp/run_soak.py` owns those
  long-running transport tests.
- LOS enters targeting mode at the audited targeting seam because the full
  human-vs-human attack resolver is intentionally outside the product contract.
  Ray-picking, target ownership, line construction, and sight-count rendering
  are real production paths.
- The fixture is local and deterministic on both clients. Army Forge download,
  model CDN access, and import-state replication belong to the existing soak
  workloads and are intentionally excluded from this sub-five-minute gate.

### CI step

`.github/workflows/mp-two-instance.yml` runs the suite as its own advisory
workflow job on every push to main and pull request (it is deliberately NOT on
the required-checks list — a runner hiccup in a real-peer test must not block
merges). A first job builds the core library (NmlCore, the same build as the gdUnit
lane's); the suite job downloads it and installs its manifest, because without NmlCore
the one-core activation flow (the default since 0.3.16) is inert and the peers would only
test the old flow. A gate step fails the job when the class does not load, and
`--require-core` fails the run when a peer log lacks `core: NmlCore loaded`. The suite job
installs Godot via the repo's setup-godot action and the relay
requirements, imports the project once (`godot --headless --editor --quit`,
without which a fresh checkout fails with `Parse Error: Identifier "UiMotion"
not declared`), then runs:

```yaml
- name: Two-instance multiplayer regressions
  run: |
    python test/mp/run_two_instance.py \
      --godot godot \
      --include-rules-online --include-link-cut --include-one-core --require-core \
      --run-dir reports/mp-two-instance
```

Logs and snapshots are uploaded as artifacts on every outcome.
