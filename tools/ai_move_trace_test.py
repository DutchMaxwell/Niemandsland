"""Strict comparison of paired solo captures. A winner alone cannot establish move identity.

Use decisions.json and moves.json in capture order. The views channel is an additional
per-activation seat and state_to_plain snapshot, unavailable in a plain arena capture.
Coordinates here are compared at the precision written by the capture.
"""
from copy import deepcopy
import json

import pytest


def assert_same_trace(reference, candidate):
    for trace in (reference, candidate):
        assert trace["winner"] and trace["decisions"], "missing verdict or decisions"
        turns = trace["moves"]["activations"]
        assert turns and len(turns) == len(trace["views"]), "missing activation or view"
        for index, (turn, view) in enumerate(zip(turns, trace["views"])):
            assert turn["act"] == index == view["act"], f"activation order at {index}"
            if view["side"] == view["state"].get("attacker"):
                for marker in view["state"].get("markers_meta", []):
                    if ("secret" in marker or marker.get("secret_hidden")) and not marker.get("revealed"):
                        leaked = {"secret", "carry", "carried_by"}.intersection(marker)
                        assert not leaked, f"hidden fields at activation {index}: {sorted(leaked)}"
    _compare(reference, candidate, "trace")


def _compare(left, right, path):
    assert type(left) is type(right), f"{path} type"
    if isinstance(left, dict):
        assert left.keys() == right.keys(), f"{path} keys"
        for key in left:
            _compare(left[key], right[key], f"{path}.{key}")
    elif isinstance(left, list):
        assert len(left) == len(right), f"{path} length"
        for i, (a, b) in enumerate(zip(left, right)):
            _compare(a, b, f"{path}[{i}]")
    else:
        assert left == right, f"{path} differs"


@pytest.fixture
def capture():
    # Minimal arena_match activations, _draw_traced record and BattleSim.mask_secret_for views.
    moves = [{"act": i, "round": 1, "unit": unit, "target": target, "action": 1,
              "models": [{"r": 0.016, "pts": [[0.0, 0.0], [x, 0.0]]}]}
             for i, (unit, target, x) in enumerate([("A", "B", 0.1), ("B", "A", -0.1)])]
    views = [{"act": 0, "side": 1, "state": {"attacker": 1, "markers_meta": [{"secret_hidden": True}]}},
             {"act": 1, "side": 2, "state": {"attacker": 1, "markers_meta": [{"secret": "trap"}]}}]
    draw = {"kind": "rng", "side": 1, "round": 1, "tag": "d3", "lo": 1, "hi": 3, "value": 2}
    return {"winner": "p1", "moves": {"activations": moves}, "views": views, "decisions": [draw]}


def test_serialized_copy_matches(capture):
    assert_same_trace(capture, json.loads(json.dumps(capture, sort_keys=True)))


@pytest.mark.parametrize(("fault", "expected"), [
    ("target", "activations[0].target"),
    ("coordinate", "models[0].pts[1][0]"),
    ("extra draw", "decisions length"),
    ("hidden", "hidden fields at activation 0"),
    ("missing turn", "activations length"),
])
def test_same_winner_different_trace(capture, fault, expected):
    other = deepcopy(capture)
    turns = other["moves"]["activations"]
    if fault == "target":
        turns[0]["target"] = "C"
    elif fault == "coordinate":
        turns[0]["models"][0]["pts"][1][0] += 0.0001
    elif fault == "extra draw":
        other["decisions"].append(other["decisions"][0].copy())
    elif fault == "hidden":
        other["views"][0]["state"]["markers_meta"][0]["secret"] = "trap"
    elif fault == "missing turn":
        turns.pop()
        other["views"].pop()
    assert other["winner"] == capture["winner"]
    with pytest.raises(AssertionError) as error:
        assert_same_trace(capture, other)
    assert expected in str(error.value)

def test_public_mission_without_roles_or_marker_metadata(capture):
    for view in capture["views"]:
        view["state"] = {"scoring": "round_vp"}
    assert_same_trace(capture, deepcopy(capture))


@pytest.mark.parametrize("key", ["secret", "carry", "carried_by"])
def test_identical_leaks_still_fail(capture, key):
    capture["views"][0]["state"]["markers_meta"][0][key] = "leak"
    with pytest.raises(AssertionError, match="hidden fields"):
        assert_same_trace(capture, deepcopy(capture))
