"""AoF: Regiments (task 1.3): the Python binding carries a regiment's pose through plain states and replayed acts."""
from pathlib import Path

import nml_core
import pytest

REPO = Path(__file__).resolve().parents[4]
KEYS = ("facing", "anchor", "frontage", "start_models")
ZERO_MODS = {"advance": 0.0, "def": 0.0, "hit": 0.0, "morale": 0.0, "range_in": 0.0, "rush": 0.0}


def _profile(uid="a", game_system="aofr", models=1):
    return dict(
        unit_id=uid, name=uid.upper(), quality=4, defense=4, tough=1, wounds_max=[1] * models,
        model_count=models, caster_value=0, base_radius=0.016, game_system=game_system,
        faction_folder="x", special_rules=[], item_grants=[], attached_hero_rules=[],
        move_bands={"advance": 6.0, "rush": 12.0}, weapons=[])


def _unit(positions, pose=True):
    n = len(positions)
    unit = dict(
        player=1, alive=n, wounds=[1] * n, radii=[0.016] * n, positions=positions,
        in_cover=False, shaken=False, fatigued=False, activated=False, casts=0,
        morale_bonus=0, aircraft=False, ambush_arrived_round=-1,
        mods=dict(ZERO_MODS), mods_base=dict(ZERO_MODS),
        attached=[], attached_to="", bands={"advance": 6.0, "rush": 12.0},
        charge_no_difficult=False, charge_probe_r=0.016)
    if pose:
        unit.update(facing=0.5, anchor=[1.0, 0.0, 2.0], frontage=5, start_models=10)
    return unit


def plain_state(game_system="aofr", pose=True):
    core = nml_core.load(str(REPO))
    core.set_header({"profiles": {"a": _profile(game_system=game_system)}, "knobs": {"rules_epoch": 0}})
    return core, dict(round=1, rounds_total=4, scoring="end",
                      units={"a": _unit([[0.0, 0.0, 0.0]], pose=pose)})


def test_a_regiment_pose_round_trips_through_the_python_binding():
    core, plain = plain_state()
    state = core.state_of(plain)
    out = state.plain()["units"]["a"]
    assert [out.get(k) for k in KEYS] == [0.5, [1.0, 0.0, 2.0], 5, 10]
    assert core.state_of(state.plain()).plain()["units"]["a"].get("facing") == 0.5


def test_a_recorded_aofr_act_replays_its_regiment_pose():
    core, plain = plain_state()
    state = core.state_of(plain)
    before = state.plain()["units"]["a"]
    assert [before.get(k) for k in KEYS] == [0.5, [1.0, 0.0, 2.0], 5, 10]
    nxt = core.resolve(state, {"kind": nml_core.HOLD, "unit": "a"})
    after = nxt.plain()["units"]["a"]
    assert [after.get(k) for k in KEYS] == [0.5, [1.0, 0.0, 2.0], 5, 10]


def test_absent_regiment_keys_read_as_none_and_stay_absent():
    core, plain = plain_state(pose=False)
    out = core.state_of(plain).plain()["units"]["a"]
    for key in KEYS:
        assert out.get(key) is None
        assert key not in out


@pytest.mark.parametrize("game_system", ["aofr", "gf", "gff", "aof", "aofs"])
def test_legacy_and_other_systems_stay_byte_identical_without_regiment_pose(game_system):
    core, plain = plain_state(game_system, pose=False)
    state = core.state_of(plain)
    before = state.plain()["units"]["a"]
    assert before == plain["units"]["a"]
    for key in KEYS:
        assert key not in before
    nxt = core.resolve(state, {"kind": nml_core.HOLD, "unit": "a"})
    after = nxt.plain()["units"]["a"]
    expected = dict(plain["units"]["a"], activated=True)
    assert after == expected
    for key in KEYS:
        assert key not in after


def _block_plain(epoch):
    n, cell = 10, 0.032
    positions = [[(i % 5 - 2) * cell, 0.0, (0.5 - i // 5) * cell] for i in range(n)]
    unit = _unit(positions, pose=False)
    unit.update(facing=0.0, anchor=[0.0, 0.0, cell], frontage=5, start_models=n)
    core = nml_core.load(str(REPO))
    core.set_header({"profiles": {"block": _profile("block", "aofr", n)},
                     "knobs": {"rules_epoch": epoch}})
    return core, dict(round=1, rounds_total=4, scoring="end", units={"block": unit})


BOARD = {"cells": [], "sandbox": [], "walls": [], "cell_params": {
    "table_size_feet": [6.0, 4.0], "grid_rotation_degrees": 0.0, "grid_size_inches": 3.0, "inches_to_meters": 0.0254}}


def _advance_block(epoch):
    core, plain = _block_plain(epoch)
    # on a bare board with the movement planner the block moves as one block; without it the call slides it straight
    core.set_header({"profiles": {"block": _profile("block", "aofr", 10)}, "terrain": BOARD,
                     "knobs": {"rules_epoch": epoch, "movement": True}})
    state = core.state_of(plain)
    nxt = core.resolve(state, {"kind": nml_core.ADVANCE, "unit": "block", "dest": [0.2, 0.0, 0.2]})
    return core, nxt


def test_a_recorded_regiment_block_move_replays_its_new_pose():
    _, old = _advance_block(200)
    core, nxt = _advance_block(201)
    old_plain = old.plain()["units"]["block"]
    new_plain = nxt.plain()["units"]["block"]
    assert new_plain["facing"] == pytest.approx(0.7853981633974483, abs=1e-6)
    assert new_plain["anchor"] != old_plain["anchor"]
    assert new_plain["frontage"] == old_plain["frontage"] == 5
    assert new_plain["start_models"] == old_plain["start_models"] == 10
    assert new_plain["positions"] != old_plain["positions"]
    round_trip = core.state_of(nxt.plain()).plain()["units"]["block"]
    assert [round_trip.get(k) for k in KEYS] == [new_plain.get(k) for k in KEYS]


def test_a_placed_pose_names_the_ranks_its_walk_was_judged_with():
    """AoF: Regiments: a quarter turn and 6" ahead, then the rear rank dies to the walk's Dangerous test."""
    core, plain = _block_plain(201)
    cell, ahead = 0.032, 6 * 0.0254
    block = plain["units"]["block"]
    front = block["positions"][:5]
    block.update(alive=5, wounds=[1] * 5, radii=[0.016] * 5, positions=front)
    state = core.state_of(plain)
    # walked two ranks deep: from the centre (0, 0) to (ahead, 0), turned to face +x
    at = [[ahead + z, 0.0, -x] for x, _, z in front]
    pose = {"anchor": [ahead + cell, 0.0, 0.0], "facing": 1.5707963267948966}

    def step(extra):
        transcript = [{"t": "begin"}, {"t": "paid", "start": True, "dangerous": True},
                      {"t": "placed", "positions": at, "trails": [], "pose": dict(pose, **extra)},
                      {"t": "intent", "kind": nml_core.ADVANCE}]
        return core.step_activation(state, "block", transcript, True)

    assert step({})["step"] == "refused"
    assert step({"ranks": 2})["step"] == "done"


def test_placed_block_keeps_the_front_of_both_ranks_on_advance():
    from math import pi, sqrt

    core, plain = _block_plain(221)
    state = core.state_of(plain)
    start = state.plain()["units"]["block"]
    assert start["anchor"] == pytest.approx([0, 0, 0.032])
    assert start["facing"] == 0
    # Match the Godot unit_move fixture at (0.08, 0, 0.08) after a 45 degree turn.
    front = 0.08 + 0.032 / sqrt(2)
    positions = [[0.08 + (x + z) / sqrt(2), y, 0.08 + (z - x) / sqrt(2)]
                 for x, y, z in start["positions"]]
    pose = dict(anchor=[front, 0, front], facing=pi / 4)
    transcript = [{"t": "begin"}, {"t": "intent", "kind": nml_core.ADVANCE},
                  {"t": "placed", "positions": positions, "pose": pose}]
    result = core.step_activation(state, "block", transcript, True)
    assert result["step"] == "done", result
    after = result["state"].plain()["units"]["block"]
    assert after["anchor"] == pytest.approx(pose["anchor"])
    assert after["facing"] == pytest.approx(pose["facing"])
    assert after["frontage"] == 5 and after["start_models"] == 10
    for actual, expected in zip(after["positions"], positions, strict=True):
        assert actual == pytest.approx(expected, abs=1e-6)
