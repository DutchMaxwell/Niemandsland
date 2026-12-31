# Development

## Prerequisites

- **Godot 4.6** (Forward+). `project.godot` declares `config/features=("4.6",
  "Forward Plus")`.
- **A Rust toolchain** (`rustup`); `rust-toolchain.toml` pins the version. The Rust rules core is
  loaded as a GDExtension and is mandatory: without it the start menu shows "Rules core missing".
- **Python 3** for the relay and the tools.

The commands below call `godot`. With the Flatpak Godot, write
`flatpak run --filesystem=home org.godotengine.Godot` instead; the sandbox only reads the paths you
grant it, so keep input files inside the checkout, not under `/tmp`.

## Build the rules core

Once after cloning and after every change under `core/`:

```bash
cargo build --release --features onnx-tract --manifest-path core/nml-core-godot/Cargo.toml
bash core/install_gdextension.sh
godot --headless --editor --quit --path .   # the import below: registers the extension
```

`--profile daily` (thin LTO, 16 codegen units, lighter debug info) is for local builds and tests: about half the build time with much less memory, and identical replays. Release, CI and exports keep `--release`.

## Run

```bash
# Editor
godot --path . --editor      # then F5
# Directly (main scene = scenes/startup_menu.tscn)
godot --path .
```

## Compile-check (all scripts, headless)

A full headless editor import registers autoloads and compiles every script —
the reliable way to catch errors:

```bash
godot --headless --editor --quit --path . 2>&1 | grep -iE "SCRIPT ERROR|Parse Error|Failed to load script|Cannot infer"
```

Empty output = everything compiles. This is the same import CI runs. A Godot running in another
language prints parse errors translated (German: `Fehler bei`); add your locale's words to the grep,
or real errors are silently missed.

> `--check-only --script <file>` on a single file gives false "Identifier not found"
> errors for autoload references — use the full `--editor --quit` import instead.
> `.godot/` and `*.uid` are git-ignored, so imports don't dirty tracked files (verify
> with an `md5sum project.godot` before/after if unsure).

### Scene-script smoke gate (main.gd and other scene-only scripts)

The `--editor --quit` import and the unit-level gdUnit4 suites **skip** `scripts/main.gd` and
any script that is only attached to a scene (never instantiated by a test); only the `test/e2e/`
suites boot `main.tscn`. A parse
error there passes both gates and then hangs the startup menu's threaded load of
`main.tscn` on the LOADING overlay. After editing scene-attached scripts, run a short
real launch as the gate:

```bash
timeout 25 godot --path . res://scenes/main.tscn 2>&1 | grep -iE "Failed to load script|SCRIPT ERROR"
```

0 hits = pass. (Outside the `test/e2e/` suites, headless runs do not exercise the scene scripts;
this launch needs a display.)

## Tests

The overview of all test layers, with what each proves and which CI job runs it, is in
[`TESTING.md`](TESTING.md).

**GDScript (gdUnit4)** — suites live in `test/`:

Build the rules core and import first ([Build the rules core](#build-the-rules-core)), then:

```bash
# all suites: several hours in one process (CI splits them into 18 shards); -c keeps going after a
# failure, so the report shows every failing case
timeout 6h godot --headless --path . -s res://addons/gdUnit4/bin/GdUnitCmdTool.gd \
  --ignoreHeadlessMode -c -a res://test
# one suite
timeout 900 godot --headless --path . -s res://addons/gdUnit4/bin/GdUnitCmdTool.gd \
  --ignoreHeadlessMode -c -a res://test/coherency_checker_test.gd
```

`--ignoreHeadlessMode` is required (otherwise exit code 103). Success = "0 failures"
and exit code 0. Do not add `-d` (debugger) locally: on a script parse error Godot stops at a
`debug>` prompt and waits forever; the `timeout` ends any other hang. CI's
`tools/ci/run_shard_group.sh` runs the same line in time-limited shards. Trailing "ObjectDB instances leaked" is harmless teardown noise.
Reports are written to `reports/` (git-ignored).

> **Run the compile-check import pass first.** gdUnit4 resolves `class_name` scripts and
> test methods from `.godot/global_script_class_cache.cfg`. After pulling or merging work
> that adds a new `class_name` or new test methods, a stale cache makes the suite either
> abort with `Parse Error: Identifier "Foo" not declared` (exit 134) for a class that
> plainly exists, or silently run the old method count. The `--headless --editor --quit`
> import above regenerates the cache — run it, then the suite. A suite that fails to parse can
> also report "No test cases found" and exit 0: grep every run's output for `SCRIPT ERROR` /
> `Parse Error`.

> **The end-to-end layer (`test/e2e/`).** Most suites are unit level and never load
> `scripts/main.gd`, so defects that live in `main.gd`'s own flow (a walk-around of the
> deployment gate, menu clicks falling through to the battlefield, a truncated log export,
> an AI path label positioned before it entered the tree) passed the whole suite and reached
> the maintainer. The `test/e2e/*_test.gd` suites boot the **real** `scenes/main.tscn`, let its
> real `_ready()` run and drive the real functions, so that class of defect fails in CI instead.
> They are collected by the same `-a res://test` run — no separate command. `e2e_boot.gd` is the
> shared harness (not a `*_test.gd`, so gdUnit does not collect it as a suite). When you add a new
> e2e test, **prove it can go red** (make it fail against the un-fixed behaviour first), so a
> green run actually means something.

**Python** — the relay's tests, and the nml-core-py bindings suite: `core/nml-core-py/tests/python/` holds 174 pytest files, run by CI as `PYTHONPATH=core/nml-core-py/python python3 -m pytest core/nml-core-py/tests/python -q -x --timeout 900` (the offline asset pipeline lives in a separate private repo and has no tests here):

```bash
cd relay && python -m pytest                       # WebSocket relay (base + churn/soak)
```

**Multiplayer stability (headless 2-client soak)** — `test/mp/` boots two real headless Godot
clients + a local relay and asserts no drops / state convergence from parsed `MP_HARNESS` logs:

```bash
# full 2-client soak (synthetic load: spawn-sync, 15 Hz cursor, moves, dice)
relay/.venv/bin/python test/mp/run_soak.py --godot godot \
  --duration 120 --workload synthetic
# (Flatpak: --godot "flatpak run --filesystem=home --share=network org.godotengine.Godot")

# realistic load: import a REAL Army Forge army (downloads its GLBs from R2 + syncs to the
# guest = the real army-sync burst + download-stall path). Needs internet/R2.
... --duration 120 --workload opr --army "https://army-forge.onepagerules.com/share?id=XXX"
# nastiest real case — army import WHILE the guest framedrops:
... --workload opr --army "<link>" --fault framedrop --target-fps 5

# heaviest — BOTH sides import an army, the host auto-generates terrain, and each side moves
# its OWN models (two army-syncs + terrain + two-way movement on a populated field):
... --duration 150 --workload stress --army "<link>"

# reproduce a sporadic-disconnect cause on demand (guest side) + assert recovery:
#   stall     = one long main-loop freeze (stall detector fires; survives)
#   framedrop = sustained low FPS (--target-fps 8/5/3) — also fires the in-game advisory
#   blip      = force socket close -> guest reconnects + recovers
#   churn     = drop + reconnect repeatedly under load (asserts each recovers + state converges)
#   chaos     = interleaved framedrop + blips under full load
... --fault framedrop --target-fps 3
... --fault stall
... --fault blip
... --workload stress --army "<link>" --fault churn   # or --fault chaos
# The stress workload also drives combat RPCs (non-lethal wounds + activation) and a node-count
# leak watch (baseline after settle; the soak fails if nodes balloon).
```

`run_soak.py` exits 0 (green) / 1 (a drop or state divergence) and starts the relay itself
(needs `websockets`; `relay/.venv` has it).

## CI

`.github/workflows/build.yml` builds Linux + Windows exports, runs the gdUnit4 suites, and runs
the relay pytest (`relay-tests` job) on Godot 4.6 — keep it in sync with `project.godot`'s engine
version. `.github/workflows/rust.yml` builds and tests the Rust workspace and the nml-core-py
pytest suite; it is blocking and also gates every release tag.
`.github/workflows/hygiene.yml` runs the repo-hygiene checks (no bundled OPR data or rule text,
README / PROJECT_STATUS version guard) on every push and PR. The private-data part lives in
`tools/hygiene_gate.sh` (working docs, home and private paths, the secret pattern list, the PR title and
body; private plan ids may only fall, baseline `tools/hygiene_baseline.txt`), proven by
`tools/hygiene_gate_test.sh`.
`.github/workflows/onnx-spike.yml` runs the ONNX (tract) golden and parity tests on PRs that touch
`core/nml-core-godot/`.
`.github/workflows/mp-two-instance.yml` runs two real Godot peers against a local relay (advisory).
The timing-sensitive headless 2-client soak + fault matrix run in
`.github/workflows/mp-nightly.yml` (nightly + on demand) to keep the push path fast and non-flaky.

## Release checklist

A release is cut by pushing a `v*` tag (the CI release job builds + publishes it).
Before tagging:

- Bump `application/config/version` in `project.godot` — the **single source**; the
  in-game version label and update checker derive from it (never hardcode versions in UI).
- Move the `[Unreleased]` block in `CHANGELOG.md` under the new version heading and
  leave `[Unreleased]` empty. Lay the new section out as
  [`RELEASE_NOTES_TEMPLATE.md`](RELEASE_NOTES_TEMPLATE.md) describes: the CI release job publishes it as the release body.
- **Bump the README status badge + status line** (`README.md`, top) and the
  `**Version:**` line in `PROJECT_STATUS.md` to the new version (the two manual
  version spots outside `project.godot`).
- Update `docs/ROADMAP.md` — move shipped items to **Recently shipped** with PR links.
- Sweep `docs/KNOWN_ISSUES.md` for entries the release fixed.

> **Relay deploys are separate from the game v-tag.** `fly deploy -c relay/fly.toml`
> (see `relay/README.md`) builds the image from your **local working tree**, not from
> `origin/main` — `git pull` first so you don't ship stale or someone else's uncommitted
> relay code.

## Secrets

This repo contains no secrets or hardcoded credentials. The separate asset-pipeline
repository holds its own API tokens (git-ignored there).

## Conventions

- Coding standards: [`CODING_STANDARDS.md`](CODING_STANDARDS.md).
- Commits: conventional (`feat:`, `fix:`, `refactor:`, `docs:`, `perf:`); branch off
  `main` and open a PR.
- Validate (compile-check + gdUnit4) before committing.
