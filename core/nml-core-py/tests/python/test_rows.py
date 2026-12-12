"""GATE R (NML-1073 M3-6a) — the encoder BOARD ROWS and the eval's FEATURE
VECTOR, rebuilt in Rust and checked against the Godot trainer's own record.

The trainer writes two things per activation that no other gate covers: the v5
encoder row block (``BattleSim.board_rows``) and the raw feature vector
(``AiMissionEval.features``, logged with ``rich`` ON). Both live in
``core_s<seed>.json`` under ``planner_positions``; the act line next to it
carries the plain state the same activation was decided on. So the question is
exact: rebuild the state from the plain form, ask the Rust port, compare.

ALIGNMENT. ``acts.jsonl`` carries the header on line 1 and then ONE act line per
activation in play order; ``planner_positions`` carries ONE row per activation
in the same play order (``tools/core_selfplay.gd:288`` appends the row for the
same pick the recorder writes the act for). The two are matched BY ORDER, and
the ``(round, side)`` pair of every matched couple is asserted equal — the test
fails if that pairing ever slips.

THE TWO STUB COLUMNS. ``tools/core_selfplay.gd:474`` hands every trainer unit a
fresh ``OPRApiClient.OPRUnit.new()`` and never copies quality/defense onto it,
so ``board_rows``'s ``q = od.quality`` / ``d = od.defense``
(battle_sim.gd:199-200) stamp the CLASS DEFAULTS 4/4 into every recorded row —
7411 of them, every single one a 4, which this test asserts rather than assumes.
The plain state carries ``u.get_quality()``, the list's real stat and what
``od.quality`` is in a game that is not the trainer's stub, so the port answers
the real stat and these two columns are counted apart. NML-1073 M3-6a finding.

Run it with the venv that carries the module, over the recorded games:

    NML_ORACLE_DIR=~/selfplay_out/m3_oracle_v2 \\
      ~/venvs/nmlcore/bin/pytest core/nml-core-py/tests/python/test_rows.py -s
"""

from __future__ import annotations

import glob
import json
import os
from pathlib import Path

import pytest

import nml_core

REPO_ROOT = str(Path(__file__).resolve().parents[4])
#: `Path` form of the repo root — `test_the_v7_legacy_reading_survives_the_v8_file`
#: and its v9 mirror read the committed vocabulary off the filesystem.
REPO = Path(REPO_ROOT)
ORACLE = Path(
    os.environ.get("NML_ORACLE_DIR", str(Path.home() / "selfplay_out" / "m3_oracle_v2"))
)
#: `q` and `d` — the two columns the trainer's stub `OPRUnit` never fills.
STUB_COLS = (10, 11)

pytestmark = pytest.mark.skipif(
    not ORACLE.is_dir(),
    reason=f"no recorded games at {ORACLE} (set NML_ORACLE_DIR)",
)


def games():
    for d in sorted(glob.glob(str(ORACLE / "*") + os.sep)):
        core = glob.glob(os.path.join(d, "core_s*.json"))
        acts = os.path.join(d, "acts.jsonl")
        if core and os.path.exists(acts):
            yield os.path.basename(d.rstrip(os.sep)), core[0], acts


def cells_differ(got, want) -> bool:
    """One row cell, on the corpus's own terms: an int is exact, a float is 1e-9.

    The int/float split is not cosmetic — `JSON.stringify` writes a GDScript int
    without a decimal point, so a port that answered 4.0 where the row says 4
    would have changed the encoder's input format.
    """
    gi, wi = isinstance(got, int), isinstance(want, int)
    if gi != wi:
        return True
    return got != want if gi else abs(got - want) > 1e-9


#: The two replay switches this module needs, PER CORPUS — neither is a game
#: knob, both are the corpus's own reading.
#:
#: `LEGACY_PREFIX_RULES` (NML-1112, #442): `core_selfplay.gd` ran no aura
#: expansion before NML-1105, so a "Furious Aura" carrier answered the "Furious"
#: query only through the pre-#442 PREFIX match, and recorded that into column 18
#: (the flag) and column 13 (melee EV).
#:
#: `LEGACY_NO_COND_AP` (NML-1103, #448): `AiEv.stamp_conditional_ap` was not in
#: the sim path, so the search valued Shatter / Tear / Disintegrate / Melee
#: Slayer / Piercing Assault / Piercing Hunter at their PRINTED AP while the
#: table resolved them with the bonus (main.gd:6319).
#:
#: A corpus recorded AFTER both fixes must be replayed with NEITHER, or the gate
#: measures the fix instead of the encoder. MEASURED on `m3_oracle_v4` (cut at
#: c94f825, which carries both): with the pins ON, 76 of 393 activations show a
#: feature mismatch — `my_incoming` (42), `my_incoming_max` (36),
#: `their_incoming` (34), `presence_mine` (20); with them OFF, 0 rows and 0
#: feature comparisons differ out of 6396 rows / 198388 cells / 11790 keys. So
#: the OLD corpora are listed by name and everything else gets the SHIPPED
#: reading, which is what a corpus recorded from today's trainer needs.
LEGACY_BY_CORPUS = {
    "m3_oracle": (True, True),
    "m3_oracle_v2": (True, True),
    "m3_oracle_v3": (True, True),
}
LEGACY_PREFIX_RULES, LEGACY_NO_COND_AP = LEGACY_BY_CORPUS.get(ORACLE.name, (False, False))


@pytest.fixture(autouse=True)
def _legacy_prefix_rules():
    nml_core.set_legacy_prefix_rules(LEGACY_PREFIX_RULES)
    yield
    nml_core.set_legacy_prefix_rules(False)


@pytest.fixture(autouse=True)
def _legacy_no_cond_ap():
    nml_core.set_legacy_no_cond_ap(LEGACY_NO_COND_AP)
    yield
    nml_core.set_legacy_no_cond_ap(False)


def test_board_rows_and_features_match_every_recorded_activation():
    names = [n for n, _, _ in games()]
    assert names, f"no games under {ORACLE}"

    acts_n = rows_n = cells_n = keys_n = 0
    rows_bad = feat_bad = 0
    stub_seen = 0
    first = None

    for name, core_path, acts_path in games():
        pos = json.load(open(core_path))["planner_positions"]
        lines = [json.loads(l) for l in open(acts_path)]
        acts = [o for o in lines if o.get("kind") == "act"]
        assert len(acts) == len(pos), f"{name}: {len(acts)} acts vs {len(pos)} rows"

        core = nml_core.load(REPO_ROOT)
        core.set_header(lines[0])
        for k, (act, rec) in enumerate(zip(acts, pos)):
            assert (act["round"], act["player"]) == (rec["round"], rec["side"]), (
                f"{name} act {k}: the act and the logged row are not the same activation"
            )
            state = core.state_of(act["state"])
            acts_n += 1

            got, want = core.board_rows(state), rec["board"]
            assert core.board_row_indices(state) == rec["ids"], f"{name} act {k}: row indices"
            assert len(got) == len(want), f"{name} act {k}: {len(got)} rows vs {len(want)}"
            for ri, (gr, wr) in enumerate(zip(got, want)):
                rows_n += 1
                cells_n += len(gr)
                assert len(gr) == len(wr), f"{name} act {k} row {ri}: row length"
                bad = [
                    (ci, gc, wc)
                    for ci, (gc, wc) in enumerate(zip(gr, wr))
                    if cells_differ(gc, wc)
                ]
                for ci, _, wc in bad:
                    if ci in STUB_COLS and wr[0] not in (3, 4):
                        assert wc == 4, (
                            f"{name} act {k} row {ri} col {ci}: recorded {wc}, but the "
                            f"trainer's stub OPRUnit can only write its default 4"
                        )
                        stub_seen += 1
                real = [b for b in bad if b[0] not in STUB_COLS]
                if real:
                    rows_bad += 1
                    first = first or (name, k, ri, real, gr, wr)

            gf = core.features(state, rec["side"], rich=True)
            wf = rec["features"]
            assert set(gf) >= set(wf), f"{name} act {k}: missing feature keys"
            bad_f = []
            for key in sorted(set(gf) | set(wf)):
                keys_n += 1
                if abs(float(gf.get(key, 0.0)) - float(wf.get(key, 0.0))) > 1e-9:
                    bad_f.append((key, gf.get(key), wf.get(key)))
            if bad_f:
                feat_bad += 1
                first = first or (name, k, "features", bad_f)

    print(
        f"\nGATE R: {len(names)} games, {acts_n} activations, {rows_n} rows, "
        f"{cells_n} cells, {keys_n} feature comparisons; "
        f"{stub_seen} stub quality/defense cells (all 4)"
    )
    assert rows_bad == 0 and feat_bad == 0, f"first mismatch: {first}"


def test_the_committed_rule_vocabulary_covers_the_whole_corpus():
    """A name outside the vocabulary is collected loudly, never silently slotted.

    `BattleSim._rule_pairs` push_warnings and stamps such a name into
    `unknown_rules`; the port keeps the same collector, and on the recorded games
    it must stay empty — a non-empty set means the committed vocabulary
    (`data/encoder_rule_vocab_v1.json`) has fallen behind the army books.

    NML-1134: "the committed vocabulary" means the one THIS corpus was recorded
    under — `core.set_header` reads `knobs.rule_vocab_version` off the header and
    an unstamped header replays under version 2. So a corpus cut BEFORE the v3
    bump answers with the names version 2 lacked, which is exactly the finding
    that led to the bump (`m3_oracle_v4`: 11 names). Point this at a corpus
    recorded at or after the bump — `m3_oracle_v5` — for the green reading.
    """
    unknown = set()
    for _, _, acts_path in games():
        lines = [json.loads(l) for l in open(acts_path)]
        core = nml_core.load(REPO_ROOT)
        core.set_header(lines[0])
        for act in lines:
            if act.get("kind") == "act":
                core.board_rows(core.state_of(act["state"]))
        unknown |= set(core.unknown_rules())
    assert not unknown, f"rules outside the committed vocabulary: {sorted(unknown)}"


def test_the_v7_legacy_reading_survives_the_v9_file():
    """The Gen-6 shard reading (MANIFEST `encoder_vocab_version` "7") is intact.

    `resolve_vocab_version` hands a v7-stamped corpus to the loader's legacy
    reading: `legacy_lengths["7"]` truncates the committed lists. Under the v9
    append that truncation must still BE the v7 vocabulary — byte-identical
    lists, the 12 v7 unit2 names at 989-1000, none of the 16 v8 names in it.
    """
    vocab = json.loads((REPO / "data" / "encoder_rule_vocab_v1.json").read_text())
    assert vocab["version"] == 10
    assert nml_core.RULE_VOCAB_VERSION == 10
    assert vocab["legacy_lengths"]["7"] == {"unit": 200, "weapon": 25, "spell": 463, "unit2": 238}
    v7_unit2 = vocab["unit2"][: vocab["legacy_lengths"]["7"]["unit2"]]
    assert v7_unit2[-12:] == [
        "Re-Deployment", "Spell Accumulator", "Fatigue Debuff", "Ranged Slayer",
        "Ranged Slayer Aura", "Coordinate", "Musician", "Reanimation",
        "Reanimation Aura", "Reckless Piercing", "Reckless Piercing Aura",
        "Retreating Strike",
    ]
    for name in ("Defense Buff", "Rapid Rush", "Spawn", "Vengeance"):
        assert name not in v7_unit2, f"{name} must be v8-only"


def test_the_v8_legacy_reading_survives_the_v9_file():
    """The v8 shard reading (MANIFEST `encoder_vocab_version` "8") is intact.

    `resolve_vocab_version` hands a v8-stamped corpus to the loader's legacy
    reading: `legacy_lengths["8"]` truncates the committed lists. Under the v9
    append that truncation must still BE the v8 vocabulary — the 16 v8 unit2
    names at 1001-1016, none of the v9 names in it.
    """
    vocab = json.loads((REPO / "data" / "encoder_rule_vocab_v1.json").read_text())
    assert vocab["version"] == 10
    assert nml_core.RULE_VOCAB_VERSION == 10
    assert vocab["legacy_lengths"]["8"] == {"unit": 200, "weapon": 25, "spell": 463, "unit2": 254}
    v8_unit2 = vocab["unit2"][: vocab["legacy_lengths"]["8"]["unit2"]]
    assert v8_unit2[-2:] == ["Teleport Aura", "Vengeance"]
    for name in ("Rapid Advance Buff", "Rapid Charge Mark", "Rapid Rush Buff",
                 "Speed Buff", "Speed Debuff", "Swift", "Swift Aura", "Swift Buff"):
        assert name not in v8_unit2, f"{name} must be v9-only"


def test_the_v9_legacy_reading_survives_the_v10_file():
    """The v9 reading is intact under the v10 bump (#4080 adds no slots)."""
    vocab = json.loads((REPO / "data" / "encoder_rule_vocab_v1.json").read_text())
    assert vocab["version"] == 10
    assert nml_core.RULE_VOCAB_VERSION == 10
    assert vocab["legacy_lengths"]["9"] == {"unit": 200, "weapon": 25, "spell": 463, "unit2": 262}


def test_red_the_legacy_prefix_reading_is_what_this_corpus_recorded():
    """The shim, pinned both ways on the unit that made it necessary.

    `alien_hives_1000_vs_battle_brothers_1000_s101` slot `p1_0_lezKVcK` carries
    "Furious Aura" and no plain "Furious". Under the legacy prefix reading the
    Furious flag (board column 18) is 1, as recorded; under the shipped exact
    reading it is 0 — which is what makes this a fixture and not a bug.
    """
    name = "alien_hives_1000_vs_battle_brothers_1000_s101"
    hit = [g for g in games() if g[0] == name]
    if not hit:
        pytest.skip(f"{name} not in {ORACLE}")
    _, _, acts_path = hit[0]
    lines = [json.loads(l) for l in open(acts_path)]
    act = next(o for o in lines if o.get("kind") == "act")
    rules = act["state"]["units"]["p1_0_lezKVcK"]["prof"]["special_rules"]
    if not LEGACY_PREFIX_RULES:
        # The v4-side counterpart. NML-1105 gave `core_selfplay.gd` the table's
        # aura expansion, so the same slot now carries a REAL unit-wide
        # "Furious" and the shim has nothing left to do: the flag is 1 under
        # BOTH readings, which is the fix working rather than a regression.
        assert "Furious" in rules, rules
        pytest.skip("%s expands auras (NML-1105) — the prefix shim is inert here" % ORACLE.name)
    assert "Furious Aura" in rules and "Furious" not in rules, rules

    #: `BattleSim.FLAG_RULES` slot for Furious — rows.rs:51, row column 18.
    FURIOUS_COL = 18
    flags = {}
    for legacy in (True, False):
        nml_core.set_legacy_prefix_rules(legacy)
        core = nml_core.load(REPO_ROOT)
        core.set_header(lines[0])
        state = core.state_of(act["state"])
        ids = core.board_row_indices(state)
        ri = ids.index(0)
        flags[legacy] = core.board_rows(state)[ri][FURIOUS_COL]
    nml_core.set_legacy_prefix_rules(LEGACY_PREFIX_RULES)

    assert flags[True] == 1, "the prefix reading is what the corpus recorded"
    assert flags[False] == 0, (
        "the shipped exact reading must NOT see 'Furious' in 'Furious Aura' — "
        "if this is 1 the NML-1112 fix has been undone"
    )
