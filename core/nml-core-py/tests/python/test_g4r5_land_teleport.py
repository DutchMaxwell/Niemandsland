"""G4R5 F-LAND, reposition half - an Ethereal / Teleport reposition is a separate beat AFTER the Advance.

THE BUG THIS PINS. `moves.json` carries the Advance only: for aof_1000_net_034 acts 10 and 16 (Spectres, Ethereal) its last point is
6.3" / 6.4" short of where the unit really stood for the volley. The table's log reads "Ethereal repositions within 6" - landing
centroid ..." and then "no volley - no target in range or sight"; the only die the table rolled is the dangerous-terrain test BEFORE
the reposition. The end of the reposition is written twice: in the unit ledger of the NEXT act (`teleport.to`, "(x, z)" in metres, equal
to the next state's centre to 0.00") and in the next state's positions. With `--land` the gate now moves the landed chain rigidly to
`teleport.to`, and cuts the table's dangerous test (its dice burned, the core's own test off): nothing follows it, so its losses cannot
change a volley. Both sides are silent and the acts are FULL-equal.

The ledger keeps the LAST teleport, so a `to` equal to the start ledger's is a stale one (a unit that teleported in an earlier act):
it is not read. Not closed here: gf_1000_net_024 act 7 (a volley follows its reposition; it needs core row R13).

The bundled game `fixtures/g4r5_land_teleport/aof_1000_net_034` is the recorded AoF 1000 pt NET game, trimmed to acts 10 and 16, the
act after each, `auto` placeholders and every roll up to act 16.
"""

from __future__ import annotations

import json
import math
import re
import shutil
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "tools"))

import pytest  # noqa: E402
import shoot_replay_gate as srg  # noqa: E402

REPO = Path(__file__).resolve().parents[4]
FIXTURE = Path(__file__).resolve().parent / "fixtures" / "g4r5_land_teleport"
GAME = "aof_1000_net_034"


ACTS = (10, 16)


def verdict(capsys, tmp_path: Path, act: int, land: bool) -> str:
    """"equal" / "both_silent" / "parted" of ONE bundled act, replayed alone (the other act loses its `played` marker): a verdict per
    named act, never a total another row could move."""
    ref = tmp_path / f"{act}-{int(land)}"
    shutil.copytree(FIXTURE / GAME, ref / GAME)
    f = ref / GAME / "acts.jsonl"
    rows = [json.loads(x) for x in f.read_text().splitlines()]
    f.write_text("".join(json.dumps(r) + "\n" for r in rows if not (r.get("kind") == "played" and r["act"] != act)))
    srg.run(ref, str(REPO), "table", 0, 99, True, sighting="model", movement=True, **({"land": True} if land else {}))
    out = capsys.readouterr().out
    assert re.search(r"EQUAL : \d+/1 acts", out), out
    return "equal" if "EQUAL : 1/1" in out else "both_silent" if "BOTH-SILENT: 1/1" in out else "parted"


def _act(k: int):
    _head, lines, _dice, _seed = srg.read_game(FIXTURE / GAME)
    pos = next(i for i, a in enumerate(lines) if a["act"] == k)
    return lines[pos]["state"]["units"], lines[pos + 1]["state"]["units"], lines[pos]["pick"]["action"]["unit"]


@pytest.mark.parametrize("act", ACTS)
def test_flag_off_mutant_the_act_fires_a_volley_the_table_never_did(capsys, tmp_path, act):
    assert verdict(capsys, tmp_path, act, land=False) == "parted"


@pytest.mark.parametrize("act", ACTS)
def test_land_makes_the_act_silent_on_both_sides(capsys, tmp_path, act):
    assert verdict(capsys, tmp_path, act, land=True) == "both_silent"


def test_the_summary_line_counts_both_acts_as_landed(capsys, tmp_path):
    shutil.copytree(FIXTURE / GAME, tmp_path / GAME)
    srg.run(tmp_path, str(REPO), "table", 0, 99, True, sighting="model", movement=True, land=True)
    assert "LAND applied 2 acts" in capsys.readouterr().out


def test_the_reposition_end_is_the_next_acts_ledger_teleport_to():
    start, later, key = _act(10)
    assert srg.teleport_to(start[key], later[key]) == (-0.063969, -0.413988)
    start, later, key = _act(16)
    assert srg.teleport_to(start[key], later[key]) == (-0.202495, -0.439503)


def test_a_teleport_that_is_already_in_the_start_ledger_is_stale():
    start, _later, key = _act(16)   # act 10's teleport sits in act 16's start ledger
    assert start[key]["ledger"]["teleport"]["used"]
    assert srg.teleport_to(start[key], start[key]) is None
    assert srg.teleport_to({}, {}) is None


def test_shifting_the_chain_moves_x_and_z_and_keeps_the_height():
    start, _later, key = _act(10)
    moved = srg.shift({"units": dict(start)}, [key], 0.25, -0.5)["units"][key]["positions"]
    assert all(abs(a[0] + 0.25 - b[0]) < 1e-12 and abs(a[2] - 0.5 - b[2]) < 1e-12 and a[1] == b[1]
               for a, b in zip(start[key]["positions"], moved))


def test_the_members_the_record_names_are_set_down_and_nobody_else():
    """Where squad and joined Hero are placed each by his own rule, the act's `traced` list names who went. Without it the unit goes whole."""
    plain = {"units": {"a": {"positions": [[0.0, 0.0, 0.0]], "attached": ["ah"]}, "ah": {"positions": [[0.1, 0.0, 0.0]]}}}
    act = {"unit": "a", "kind": 1}
    roll = {"tag": "bounding_d3", "plus": 2, "unit": "a"}
    for traced, went in [(None, ["a", "ah"]), ([roll], ["a", "ah"]), ([roll, {"tag": "placed", "unit": "ah"}], ["ah"])]:
        assert srg.placed_units(plain, dict(act, traced=traced)) == went
        moved = srg.shift(plain, srg.placed_units(plain, dict(act, traced=traced)), 0.05, 0.0)["units"]
        assert [k for k in ("a", "ah") if moved[k] != plain["units"][k]] == went


def _with_rows(tmp_path: Path, act: int, names: list) -> Path:
    """The fixture game with the rows a record writes behind the act line for everybody its reposition set down."""
    shutil.copytree(FIXTURE / GAME, tmp_path / GAME)
    f = tmp_path / GAME / "acts.jsonl"
    rows = [json.dumps({"kind": "traced", "act": act, "tag": "placed", "faces": [], "plus": 0, "bonus_in": 0.0, "unit": k}) for k in names]
    f.write_text("\n".join([*f.read_text().splitlines(), *rows]) + "\n")
    return tmp_path / GAME


def test_the_rows_of_a_file_reach_the_act_they_belong_to(tmp_path):
    start, _later, key = _act(10)
    game = _with_rows(tmp_path, 10, [key])
    lines = srg.read_game(game)[1]
    assert {a["act"]: [t["unit"] for t in a["pick"]["action"].get("traced") or []] for a in lines if a["pick"]["action"].get("traced")} == {10: [key]}
    assert srg.placed_units({"units": start}, next(a for a in lines if a["act"] == 10)["pick"]["action"]) == [key]


def test_each_bearers_start_roll_reaches_his_act_from_the_file(tmp_path):
    """A row of the start roll with a unit key belongs to that bearer and goes back to the act with its number; a row without one stays out."""
    line = {"kind": "act", "state": {"units": {}}, "pick": {"action": {"unit": "a", "kind": 1}}}
    row = lambda plus, unit: {"kind": "traced", "act": 1, "tag": "bounding_d3", "faces": [], "plus": plus, "bonus_in": float(plus), **unit}
    rows = [{"kind": "header"}, line, row(3, {}), row(1, {"unit": "a"}), row(2, {"unit": "ah"})]
    (tmp_path / "acts.jsonl").write_text("".join(json.dumps(r) + "\n" for r in rows))
    (tmp_path / "dice.jsonl").write_text("")
    (tmp_path / "arena_1.json").write_text(json.dumps({"dice_seed": 7}))
    assert srg.read_game(tmp_path)[1][0]["pick"]["action"]["traced"] == [
        {"tag": "bounding_d3", "unit": "a", "faces": [], "plus": 1}, {"tag": "bounding_d3", "unit": "ah", "faces": [], "plus": 2}]


@pytest.mark.parametrize("mine", [True, False])
def test_the_gate_sets_down_whom_the_file_names(capsys, tmp_path, mine):
    """The unit named: the act is silent as it was. Somebody else named: this unit was not set down, so its volley is there again."""
    _with_rows(tmp_path, 10, [_act(10)[2] if mine else "nobody_of_this_unit"])
    f = tmp_path / GAME / "acts.jsonl"
    rows = [json.loads(x) for x in f.read_text().splitlines()]
    f.write_text("".join(json.dumps(r) + "\n" for r in rows if not (r.get("kind") == "played" and r["act"] != 10)))
    srg.run(tmp_path, str(REPO), "table", 0, 99, True, sighting="model", movement=True, land=True)
    assert ("BOTH-SILENT: 1/1" in capsys.readouterr().out) == mine


def test_each_placed_member_lands_by_its_own_mark():
    """The squad's landing, the Hero's, or the unit's mark for a Hero who is left alone; an old mark is none. Without rows only the unit's counts."""
    at = lambda x: {"ledger": {"teleport": {"used": True, "to": f"({x}, 0.0)"}}}
    both, gone = {"a": {"positions": [[0, 0, 0]], "attached": ["ah"]}, "ah": {"positions": [[1, 0, 0]], **at(9)}}, {"a": {"positions": [], "attached": ["ah"]}, "ah": {"positions": [[1, 0, 0]], **at(9)}}
    for units, named, later, want in [
            (both, ["a", "ah"], {"a": at(1), "ah": at(2)}, (["a", "ah"], "a", (1.0, 0.0))), (both, ["ah"], {"a": {}, "ah": at(2)}, (["ah"], "ah", (2.0, 0.0))),
            (both, ["ah"], {"a": at(1), "ah": at(9)}, None), (both, [], {"a": at(1), "ah": {}}, (["a", "ah"], "a", (1.0, 0.0))), (both, [], {"a": {}, "ah": at(2)}, None), (both, ["zz"], {"a": at(1)}, None),
            (gone, ["ah"], {"a": at(1), "ah": at(9)}, (["ah"], "ah", (1.0, 0.0))), (gone, [], {"a": at(1), "ah": at(9)}, (["ah"], "ah", (1.0, 0.0))), (gone, ["a"], {"a": at(1)}, None), (gone, ["ah"], {}, None)]:
        act = {"unit": "a", "traced": [{"tag": "placed", "unit": k} for k in named]}
        assert srg.placement({"units": units}, act, later) == want, (named, later)


@pytest.mark.parametrize("rows, called", [(True, 0), (True, 1), (False, 0), (False, 1)])
def test_a_hero_who_is_left_alone_stands_where_the_file_says(capsys, tmp_path, monkeypatch, rows, called):
    """The recorded act with the squad gone and its Hero left: he walks and is set down as the squad did, by his own row or without one, and the
    move carries the unit's name or his. The landing stands on the unit."""
    start, later, key = _act(10)
    hero = start[key]["attached"][0]
    game = _with_rows(tmp_path, 10, [hero] if rows else [])
    lines = [json.loads(x) for x in (game / "acts.jsonl").read_text().splitlines()]
    acts = [r for r in lines if r["kind"] in ("act", "auto")]
    for r in acts[9:]:
        for units in [r["state"]["units"]] if r["kind"] == "act" else []:
            units[key].update(alive=0, positions=[], wounds=[], kits=[])
    (game / "acts.jsonl").write_text("".join(json.dumps(r) + "\n" for r in lines if not (r["kind"] == "played" and r["act"] != 10)))
    names = [lines[0]["profiles"][k]["name"] for k in (key, hero)]
    moves = json.loads((game / "moves.json").read_text())
    walked = next(m for m in moves["activations"] if int(m["act"]) == 10)
    from_, step = start[hero]["positions"][0], [0.05, 0.03]
    walked.update(unit=names[called], models=[{"pts": [[from_[0], from_[2]], [from_[0] + step[0], from_[2] + step[1]]]}])
    (game / "moves.json").write_text(json.dumps(moves))
    seen, gaps, load, gap = [], [], srg.nml_core.load, srg.landing_gap

    class Watched:
        """The core, and what it is asked to play and answers."""
        def __init__(self, repo): self.core = load(repo)
        def __getattr__(self, name): return getattr(self.core, name)

        def resolve_with_tray(self, state, action, *more):
            out = self.core.resolve_with_tray(state, action, *more)
            seen.append((action["dest"], out[0].plain()["units"]))
            return out
    monkeypatch.setattr(srg.nml_core, "load", Watched)
    monkeypatch.setattr(srg, "landing_gap", lambda *asked: gaps.append(gap(*asked)) or gaps[-1])
    srg.run(tmp_path, str(REPO), "table", 0, 99, True, sighting="model", movement=True, land=True)
    out = capsys.readouterr().out
    end = srg.teleport_to(start[key], later[key])
    assert len(seen) == 1 and seen[0][1][key]["positions"] == [] and math.isfinite(gaps[0]), out
    for at in [seen[0][0], seen[0][1][hero]["positions"][0]]:
        assert math.dist((at[0], at[2]), end) < 1e-6


@pytest.mark.parametrize("named, went", [(["a"], ["a"]), (["ah"], ["ah"]), (["ah", "a"], ["a", "ah"]), ([], ["a", "ah"]), (["zz"], []), ([None], [])])
def test_squad_and_hero_are_read_from_the_file_by_their_own_rows(tmp_path, named, went):
    """The rows as the table writes them, each behind its act line. A roll in between and another act's row change nothing; an unknown member is
    nobody of this unit."""
    units = {"a": {"positions": [[0.0, 0.0, 0.0]], "attached": ["ah"]}, "ah": {"positions": [[0.1, 0.0, 0.0]]}}
    line = {"kind": "act", "state": {"units": units}, "pick": {"action": {"unit": "a", "kind": 1}}}
    row = lambda act, tag, unit: {"kind": "traced", "act": act, "tag": tag, "faces": [], "plus": 0, "bonus_in": 0.0, **({"unit": unit} if unit else {})}
    rows = [{"kind": "header"}, {"kind": "auto", "act": 1}, line, row(2, "bounding_d3", "a"), *(row(2, "placed", k) for k in named), line, row(3, "placed", "ah")]
    (tmp_path / "acts.jsonl").write_text("".join(json.dumps(r) + "\n" for r in rows))
    (tmp_path / "dice.jsonl").write_text("")
    (tmp_path / "arena_1.json").write_text(json.dumps({"dice_seed": 7}))
    first, second = srg.read_game(tmp_path)[1]
    assert (first["act"], second["act"]) == (2, 3)
    assert srg.placed_units(first["state"], first["pick"]["action"]) == went
    assert srg.placed_units(second["state"], second["pick"]["action"]) == ["ah"]
