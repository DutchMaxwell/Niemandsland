# How a rule gets from the book into the game

This page follows one special rule from the rulebook to a resolved, logged and tested outcome. It is
the path every rules change takes. The decisions behind it are recorded in
[ADR 0001](adr/0001-rulebook-parity.md) (rulebook parity) and [ADR 0002](adr/0002-rules-epochs.md)
(rules epochs); the words are defined in [`glossary.md`](glossary.md).

No OnePageRules text is part of this repository or of the shipped game. Rule names, our own
mechanic encoding and page citations are; rule descriptions are fetched from Army Forge at runtime.

## The path at a glance

```mermaid
flowchart LR
  book["Rulebook / army book<br/>(not in the repo)"] --> map["Mechanics map<br/>assets/solo/rules_mechanics_&lt;system&gt;.json"]
  map --> core["Rules core<br/>core/nml-core"]
  core --> door["Door<br/>scripts/solo/core_activation.gd"]
  door --> table["Table: dice tray, battle log"]
  core --> tests["Tests: both epoch legs,<br/>goldens, identity games"]
```

1. **Book to map.** A rule is encoded as a *primitive* plus parameters in the mechanics map of its
   game system.
2. **Map to core.** The rules core reads the map and resolves the rule: dice, state and legality.
3. **Core to table.** The table asks the core through the door and shows the result. The table
   resolves no rule itself.
4. **Log.** Every applied rule writes a battle-log line that names it.
5. **Epoch.** A change to a recorded outcome is gated by a new rules epoch.
6. **Proof.** Tests pin both sides of the epoch, and fixed-seed games prove that nothing else moved.

## 1. Book to map

Each game system has one committed map: `assets/solo/rules_mechanics_<system>.json` for `gf`,
`aof`, `gff`, `aofs` and `aofr`, and `assets/solo/spells_mechanics_<system>.json` for spells.

- `_meta` names the rules edition (`core_version`); the maps are maintained by hand.
  - Today: 3.6.1 for gf, aof, gff and aofs, and 3.5.1 for aofr.
- A rule is looked up by **(system, faction, name)**, with a fallback to **(system, common, name)**.
  - A rule is never looked up by its name alone across systems: the same name means different
    things in different systems.
  - The contract is stated in the map's `_meta.contract` and in `scripts/solo/rules_registry.gd`.
- A row carries only these keys:
  - `primitive`: the mechanic that automates the rule;
  - `params`: our numeric knobs;
  - `rated`;
  - `book_version`;
  - optionally `since_epoch` and `next`: a later edition of the row that applies from a rules epoch on.
- The rules maps are the authored source of truth for engine play: edited by hand with the
  committed-map pin tests in `tools/`.
  - The maps carry only derived mechanics, never rule text. `tools/test_rules_mechanics_hygiene.py`
    enforces the entry-key allow-list and refuses prose-like parameter values in every committed map.
  - `tools/spells_mechanics_export.py` remains a separate offline exporter for the spell maps, driven
    by local registry and Army Forge data; it is not part of the rules-map path.
- Every rules value in code is a named constant that cites its source: the book, the edition and the
  page (see [`CODING_STANDARDS.md`](CODING_STANDARDS.md) section 4.1).

## 2. Map to core

The rules core (`core/nml-core`, Rust) is the single source of truth for rules in engine play.

- The Godot extension reads the maps from a repo root set by `NmlCore.set_repo_root`.
  - In the editor the root is the project folder. An exported build first copies the maps out of
    its package into a real folder (`scripts/solo/core_assets.gd`), because the core reads plain
    files.
- The core resolves the dice, the rule-determined state and the legality of the result.
  - Free choices, such as which target to pick, belong to the side that makes them.
  - For the AI side, the core's search makes them.
  - What must match the rulebook and what may differ is defined in
    [`one_core/PARITY_RULING.md`](one_core/PARITY_RULING.md).
- A player decision the book asks for (wound allocation, a Takedown model, a strike-back) comes
  back from the core as a *choice*. The table shows it to the owning player.

## 3. Core to table: the door

`scripts/solo/core_activation.gd` (`CoreActivation`) is the door. Every table path that can resolve
through the core asks it first, hands over the activation and receives the result. The result
includes the moved models, the wounds, the tokens and the battle-log lines.

`tools/table_census.py` counts the GDScript rule code that is still left on the table side. Its CI
step, "Table census counter is current" in `.github/workflows/hygiene.yml`, is red on two things:
a stale counter file, and a production caller of an old table function that the census does not
list.

## 4. Every applied rule logs

An applied rule that writes no line looks exactly like a broken rule. So every rule the core
applies writes a battle-log line that names the rule. A rule the automation does not cover is
named too:

- at game start, under "Rules you apply by hand";
- and in the battle log, as "apply it manually".

Rust tests pin that a rule reports itself when it fires and stays silent when it does not. An
example is `fortified_fired` in `core/nml-core/src/tests/dice/fortified.rs`. On the table side, a
rule name is matched exactly, never by its prefix (`GameUnit.rule_name_matches`).

## 5. Rules epochs

A rules fix changes outcomes, and every recorded game must still replay exactly as it was played.
Each record carries the rules epoch it was played at. New games use epoch 199.

1. Reserve a pending epoch for a change that affects a recorded outcome. Keep the active epoch
   and the recorder unchanged while the change is pending.
2. Gate the new behaviour with `rule_on(rules_epoch, ...)` using the feature's constant.
   Never gate it on the moving `CURRENT_RULES_EPOCH`.
3. Test both sides of the boundary. The preceding epoch keeps the old outcome and the new epoch
   gets the new one.
4. At release, freeze each promoted constant as `EPOCH_<n>_<NAME>` and advance
   `CURRENT_RULES_EPOCH` in `core/nml-core/src/acts.rs` together with the recorder in
   `scripts/solo/act_recorder.gd`. Leave later pending rules dormant.

`tools/epoch_gate_check.py` enforces these rules on every pull request. It runs as the
"Clippy and epoch gate" job of `.github/workflows/rust.yml`.

## 6. Proof

| Proof | What it shows | Where |
|---|---|---|
| Rust unit tests | The rule resolves as the book says; both epoch legs | `core/nml-core/src/tests/`, `cargo test` (4478 `#[test]` functions in `nml-core`) |
| Goldens | A fixed input resolves to a fixed recorded output | `test/fixtures/one_core/` (19 files), replayed by the door suites |
| Door and parity suites | The table and the core agree on what the book fixes | `test/one_core/` (247 gdUnit suites), `tools/parity/` |
| Replay gates | Recorded games replay byte-identically at their epoch | `core/nml-core-py/tests/python/`, `core/nml-core-py/tools/*_gate.py` |
| Identity games | A change that should not change play does not change play | see below |

**Identity games.** Two both-AI games, one Grimdark Future and one Age of Fantasy, are run on the
base commit and on the change, with the same seed and the same army lists.

- The battle logs and the decision records of both runs must be identical.
- The runs play the shipped AI. The commands to run it, its settings and its local army books are
  in [`TESTING.md`](TESTING.md#identity-games).
- A pull request that changes play on purpose says so in its description and explains the
  difference instead.
- For changes that the arena game never loads (docs, menu layout, tutorial saves), an identity
  run cannot fail, so it proves nothing and is not required.

## Coverage

`core/nml-core-py/tools/rule_universe_census.py` cross-references every army-book rule name
against the layers that must know it: the map, the table mechanics, the core and the value
encoder. It needs a local army-book snapshot. Its last published figure (446 of 452 names, gf and
aof, 2026-09-13, quoted in [`PROJECT_STATUS.md`](../PROJECT_STATUS.md)) was taken on the 3.5 books and has not been re-run on 3.6.1. A current figure
needs a new run.
