# Spec: adopt OpenSpec for the whole project

Status: accepted, built in the tickets below. The last spec written in this folder: once its tickets are merged, `docs/specs/` is gone and every
spec lives under `openspec/`.

Why here and not as the first OpenSpec change: the tool is not in the repo yet, so there is no `openspec/` to hold
it, and the change alters the contributor workflow, not game behaviour. As an OpenSpec change it would carry no spec
delta at all (`skip_specs: true`), which is exactly the kind of change the tool says needs no change folder. This
file is deleted by the last ticket; git history keeps it.

## Goal

Every larger change is planned as an OpenSpec change (proposal, spec deltas, design, tasks) and, when its last pull
request is merged, archived, which folds its spec deltas into living per-capability specs under `openspec/specs/`.
The living specs always describe what `main` does today. A spec can no longer go stale silently: a change that
alters described behaviour either carries a delta for that capability or fails review.

Done when: `openspec/` holds the converted specs of all seven files now in `docs/specs/`, CI runs
`openspec validate --all --strict` on every push and pull request (shown able to fail), `AGENTS.md` describes the
OpenSpec workflow, and `docs/specs/` no longer exists.

## Non-goals

- No change to the glossary, the ADRs, the coding standards, the proof rule, the merge-risk wording, the commit
  convention or the PR size limits. OpenSpec sits on top of them.
- No conversion of `docs/plans/` (dated research and design notes of the rules campaign) or `docs/one_core/`. They
  are records, not specs of current behaviour; they stay as they are.
- No OpenSpec stores (a separate planning repo); the plan lives in this repo.
- No npm project in the repo: no `package.json`, no `node_modules`. The CLI is run pinned through `npx`.

## Terms

- **Living spec** - `openspec/specs/<capability>/spec.md`: requirements (`SHALL`/`MUST`) with scenarios
  (`WHEN`/`THEN`) for one capability, as `main` behaves today.
- **Capability** - a durable piece of behaviour named for what the system does (`table-setup/opponent`), not for the
  work that built it. Paths may have one domain level (`menu/`, `table-setup/`, `boardgen/`, `dev-tooling/`).
- **Change** - `openspec/changes/<kebab-id>/`: `proposal.md` (why, what, which capabilities), `specs/` (deltas:
  `ADDED` / `MODIFIED` / `REMOVED` / `RENAMED Requirements`), `design.md` (how), `tasks.md` (the ticket list).
- **Archive** - `openspec archive <id>`: applies the deltas to the living specs and moves the change folder to
  `openspec/changes/archive/<date>-<id>/`.

These four go into `docs/glossary.md` (ticket 3).

## The tool (measured 04.12. in a throwaway copy of the repo)

- Package `@fission-ai/openspec`, MIT, version pinned to **2.1.1** (published 19.11., the newest release older than
  two weeks; 2.2.0 and 2.3.0 are newer). Needs Node >= 22.20.0.
- `openspec init --tools agents --scope project` writes exactly:
  - `openspec/config.yaml` (`schema: spec-driven` plus commented examples), `openspec/specs/.gitkeep`,
    `openspec/changes/archive/.gitkeep`;
  - six skills in `.agents/skills/`: `openspec-propose`, `openspec-explore`, `openspec-apply-change`,
    `openspec-update-change`, `openspec-sync-specs`, `openspec-archive-change` (about 1,360 lines of Markdown);
  - `.agents/skills/.openspec-target`, a list of the tool ids set up in the project.
  - It does **not** touch `AGENTS.md` (2.x dropped the managed `AGENTS.md` block of 1.x).
- With a tool-specific id the shared skills stay the same; some tools get links on top (one assistant gets symlinks
  in its own config folder, which `.gitignore` already excludes). Tools that read `.agents/skills/` need nothing else.
- Outside the repo it writes one file per machine (`$XDG_DATA_HOME/openspec/projects.json`, absolute project paths).
- `openspec validate --all --strict --no-interactive` exits 0 when everything is valid (also with nothing to
  validate) and 1 on a requirement without `SHALL`/`MUST` or without a scenario - checked red and green.
- `openspec archive <id> -y` created the living spec from an `ADDED` delta and moved the change to the archive.
- The CLI has telemetry and an update check. Both are off when `CI`, `DO_NOT_TRACK` or `OPENSPEC_TELEMETRY=0` is set.

## Hygiene check of the generated files

- Skills and `config.yaml`: English, no personal data, no home paths, no assistant or vendor names (the word hits
  are a CRDT "Cursors" box in an ASCII diagram and the legacy command alias `opsx`).
- **`.agents/skills/.openspec-target` is the problem file**: it names every tool a contributor set up, and a local
  `openspec init --tools <assistant>` rewrites it (measured: `agents` became `<assistant> own-files`). Decided:
  commit it with the single line `agents`, and a CI step fails when it says anything else. Without the
  file `openspec update` reports "No configured tools found", so ignoring it would break upgrades.
- Agent-written artifacts can pick up absolute paths (`openspec instructions` prints them). The CI home-path check
  covers `*.gd`, `*.py`, `*.sh` only; ticket 2 adds `openspec/**/*.md` and `.agents/**/*.md`.
- The internal-working-doc guards are unaffected: init writes no such file.

## How the workflow maps

| Today (`AGENTS.md`, "How to work on a change") | With OpenSpec |
| --- | --- |
| Shared language: glossary, standards, ADRs | Unchanged; `config.yaml` `context:` points every artifact at them |
| No silent assumptions, grill | Unchanged; the `openspec-explore` skill is an optional aid, the outcome is a `proposal.md` |
| Small task: straight to a PR | Unchanged unless it changes behaviour or a requirement: that goes through a change folder. A living spec is edited directly only for wording or typo fixes with no requirement change |
| Large task: `docs/specs/<name>.md` | `openspec/changes/<id>/`: goal/non-goals -> `proposal.md`; acceptance criteria -> spec deltas; terms, module structure, risks (one-way/two-way door) -> `design.md`; the numbered ticket list -> `tasks.md` |
| One PR per ticket | Unchanged; the PR names its change and task (`openspec/changes/<id>` task 2.1) |
| Prove it; retro | Unchanged |
| (nothing) | Last ticket merged -> the lead archives the change in its own small docs PR |

`config.yaml` carries the standing rules as `context:` and per-artifact `rules:` (English and public-repo hygiene;
glossary words; `tasks`: one task = one PR <= ~120 production lines, dependencies and parallel marks, each with its
proof; `design`: merge risk and blast radius; ADR for one-way doors).

### Per change, who does what

- **Lead** writes or reviews the change folder (proposal, deltas, design, tasks) and merges it as a docs PR before
  any build ticket starts. Builders build against a merged change, never a draft on a branch.
- **Builder** implements one task per PR. A builder does not tick `tasks.md` (parallel PRs would conflict on
  neighbouring lines); the PR body names the task.
- **The builder of the last task** ticks all tasks and runs `openspec archive <id> -y` in that same PR; the lead
  verifies the archived deltas at merge. A change that is dropped is deleted, not archived.
- The hold/merge routine, the size guard and the three-crate rule stay as they are; `openspec/` and `.agents/` are not
  production paths for the size guard.

### The private slash commands (not in the repo)

`spec` writes `openspec/changes/<id>/` through the CLI (`openspec new change`, then `openspec instructions <artifact>`)
instead of `docs/specs/<slug>.md`. `implement` and `review` read the change's proposal, deltas and design. `grill`,
`retro` and `arch-audit` stay. Each assistant installation runs `openspec init --tools <its id>` once locally to get
its links; the committed target file stays `agents`.

## CI

A new job `openspec` in `.github/workflows/hygiene.yml`: `actions/setup-node` with Node 22, then
`npx --yes @fission-ai/openspec@2.1.1 validate --all --strict --no-interactive` with `CI=1` and `DO_NOT_TRACK=1`;
plus the target-file step and the home-path check over `openspec/**/*.md` and `.agents/**/*.md`. Telemetry stays off
with `OPENSPEC_TELEMETRY=0` as well. In `build.yml` the fast-lane filter gains `!openspec/**` and
`!.agents/**`, so a spec-only PR does not run the Godot shards. Both touch `.github/workflows/`: a maintainer merges
them. An empty `openspec/specs/` with a `.gdignore` keeps the Godot import from scanning the folder.

## Inventory of `docs/specs/`

| File | State on `main` | Becomes |
| --- | --- | --- |
| `menu-save-list-and-lesson-page.md` | accepted, built (#3783, #3802, #3906) | living specs `menu/save-list`, `menu/lesson-page` |
| `setup-opponent.md` | accepted, built (#3966, #4029) | living spec `table-setup/opponent` |
| `setup-table-layout.md` | accepted, built | living spec `table-setup/layout` |
| `setup-preview-render.md` | proposed, mostly built (#4141-#4161) | living spec `table-setup/layout-preview` for what is built; the rest as change `setup-preview-render` |
| `skirmish-table-surroundings.md` | draft, but built (#4166 hall, #4167 square) | living spec `boardgen/table-surroundings` (today's hall and square); its survey is dropped |
| `table-venues.md` | draft, waiting for the direction go | change `small-tables-in-venues` with a `MODIFIED` delta on `boardgen/table-surroundings` |
| `solo-test-harness.md` | stage A built (`SoloHarness`, private-access gate) | living spec `dev-tooling/solo-test-harness`; stage B becomes a change when it is scheduled |

Converting a built spec keeps the observable behaviour (what the player sees, look values from the mockups,
acceptance criteria as requirements with scenarios) and drops surveys, measurements and ticket lists, which belong to
the finished project and stay in git history. The last two rows are the case the tool exists for: `table-venues`
replaces the settings `skirmish-table-surroundings` described within a day; as a change with a delta the replacement
is visible against the living spec, and archiving it rewrites that spec.

## Risks

- **Tool churn** (two-way door): 1.x to 2.x renamed the commands to skills; 2.0 to 2.3 shipped within three weeks.
  The version is pinned in one place (the CI job) and in `AGENTS.md`; an upgrade is its own PR that regenerates
  `.agents/skills/` and shows the diff.
- **Generated vendor-named files** (two-way): the target file, guarded in CI.
- **Node in CI** (two-way): one extra job of about a minute; no Node in the Godot or Rust jobs.
- **Parallel edits of one living spec** (two-way): two changes touching one capability conflict at archive time; the
  lead archives one change at a time and rebases the other's delta.
- **Specs written for the tool, not the reader** (two-way): the format asks for `SHALL` and scenarios; the glossary
  words still rule, and review rejects requirement text that only restates code.
- **Telemetry on contributor machines** (two-way): `AGENTS.md` tells contributors to set `DO_NOT_TRACK=1`.

## Tickets (each one PR to main; docs-only PRs split by capability)

1. `chore(openspec): set up OpenSpec 2.1.1 with the shared agent skills` - `openspec/config.yaml` with the project
   context and rules, the two `.gitkeep`, `openspec/.gdignore`, `.agents/skills/` as generated, target file `agents`.
   No production lines. Depends on nothing.
2. `ci(hygiene): validate the OpenSpec specs and guard the generated files` - the `openspec` job, the target-file step,
   home paths in `openspec/**/*.md` and `.agents/**/*.md`; red-green shown in the PR body. ~30 workflow lines. Maintainer merge. After 1.
3. `docs(agents): the change workflow runs on OpenSpec` - `AGENTS.md` "How to work on a change", `CONTRIBUTING.md`
   pointer, four glossary terms. After 1; parallel to 2.
4. `ci(build): spec-only pull requests take the fast lane` - `!openspec/**`, `!.agents/**` in the filter. Maintainer
   merge. After 1; parallel to 2 and 3.
5. `docs(specs): living specs for the menu's save list and lesson page` - delete the old file. After 2.
6. `docs(specs): living specs for the setup's opponent and layout steps` - delete both old files. After 2.
7. `docs(specs): living spec for the layout preview, the rest as a change` - delete the old file. After 6.
8. `docs(specs): living spec for the small-table surroundings, the venues as a change` - delete both old files. After 2.
9. `docs(specs): living spec for the solo test harness` - delete the old file, then `docs/specs/` and this spec.
   After 5-8.

5, 6 and 8 can run in parallel. Not a PR: the private slash commands and each machine's local `openspec init`
(after 3).

## Decisions (lead, 04.12.)

- `.agents/skills/.openspec-target` is committed with the single line `agents`; a CI step fails on anything else.
- The solo test harness becomes the living spec `dev-tooling/solo-test-harness`.
- Any change of behaviour or of a requirement goes through a change folder. A living spec is edited directly only for
  wording or typo fixes that change no requirement. `AGENTS.md` states this rule.
- The builder of a change's last task archives the change in that same PR; the lead verifies at merge.
