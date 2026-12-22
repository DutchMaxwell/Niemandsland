"""AoF: Regiments (task 1.3): the Python binding carries a regiment's pose through plain states."""
from pathlib import Path

import nml_core

REPO = Path(__file__).resolve().parents[4]
KEYS = ("facing", "anchor", "frontage", "start_models")


def plain_state(pose=True):
    profile = dict(
        unit_id="a", name="A", quality=4, defense=4, tough=1, wounds_max=[1],
        model_count=1, caster_value=0, base_radius=0.016, game_system="aofr",
        faction_folder="x", special_rules=[], item_grants=[], attached_hero_rules=[],
        move_bands={"advance": 6.0, "rush": 12.0}, weapons=[])
    unit = dict(
        player=1, alive=1, wounds=[1], radii=[0.016], positions=[[0.0, 0.0, 0.0]],
        in_cover=False, shaken=False, fatigued=False, activated=False, casts=0,
        morale_bonus=0, aircraft=False, dormant=False, ambush_arrived_round=-1,
        earliest_arrival_round=-1, wound_frac=0.0, mods={}, mods_base={})
    if pose:
        unit.update(facing=0.5, anchor=[1.0, 0.0, 2.0], frontage=5, start_models=10)
    core = nml_core.load(str(REPO))
    core.set_header({"profiles": {"a": profile}, "knobs": {"rules_epoch": 0}})
    return core, dict(round=1, rounds_total=4, scoring="end", units={"a": unit})


def test_a_regiment_pose_round_trips_through_the_python_binding():
    core, plain = plain_state()
    state = core.state_of(plain)
    out = state.plain()["units"]["a"]
    assert [out.get(k) for k in KEYS] == [0.5, [1.0, 0.0, 2.0], 5, 10]
    assert core.state_of(state.plain()).plain()["units"]["a"].get("facing") == 0.5


def test_absent_regiment_keys_read_as_none_and_stay_absent():
    core, plain = plain_state(pose=False)
    out = core.state_of(plain).plain()["units"]["a"]
    for key in KEYS:
        assert out.get(key) is None
        assert key not in out
