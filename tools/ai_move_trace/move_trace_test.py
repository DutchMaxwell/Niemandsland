"""Compare a candidate AI move trace with a frozen reference; a matching winner proves nothing.

A trace is what the solo AI did in a game, in activation order: the executed move of every
activation (unit, action, target, every model's path end points; moves.json of an arena capture),
every decision record including the dice drawn (decisions.json), and the fog-of-war view the acting
seat decided on (views.json, written by tools/ai_move_trace/tests/capture_views.gd).

    python3 tools/ai_move_trace/move_trace_test.py compare REFERENCE CAPTURE_DIR RESULT_JSON
    python3 tools/ai_move_trace/move_trace_test.py freeze CAPTURE_DIR RESULT_JSON OUT COMMIT LIBRARY_SHA256

RESULT_JSON is the arena's per-game result file (it carries the winner). `compare` exits 1 and
prints the first divergence per channel. The planted fixtures under tests/fixtures/planted/ each change
one thing in a copy of the reference and must fail while the winner stays the same.
"""
from copy import deepcopy
import json
import math
from pathlib import Path
import sys

import pytest

HERE = Path(__file__).resolve().parent
REFERENCE = HERE / "tests" / "fixtures" / "reference_s7.json"
PLANTED = sorted((HERE / "tests" / "fixtures" / "planted").glob("*.json"))
# Path points are written snapped to 0.0001 m (arena_match.gd _act_capture). Half a snap step
# absorbs float round trips only: any change of a written end point fails.
POINT_TOLERANCE_M = 0.00005
DRAW_KINDS = ("dice", "rng")
HIDDEN_KEYS = ("secret", "carry", "carried_by")


def trace_from_capture(capture_dir, result_json):
    cap = Path(capture_dir)
    return {"winner": json.loads(Path(result_json).read_text())["winner"],
            "decisions": json.loads((cap / "decisions.json").read_text()),
            "activations": json.loads((cap / "moves.json").read_text())["activations"],
            "views": json.loads((cap / "views.json").read_text())}


def load_trace(path):
    trace = json.loads(Path(path).read_text())
    return {key: trace[key] for key in ("winner", "decisions", "activations", "views")}


def hidden_leaks(trace):
    """Unrevealed secret-marker fields in the view of the seat they are hidden from (BattleSim.mask_secret_for)."""
    leaks = []
    for view in trace["views"]:
        state = view["state"]
        if view["side"] != state.get("attacker"):
            continue
        for index, marker in enumerate(state.get("markers_meta", [])):
            keys = sorted(set(HIDDEN_KEYS).intersection(marker))
            if keys and not marker.get("revealed", False):
                leaks.append(f"hidden field leak at activation {view['act']} marker {index}: {keys}")
    return leaks


def _same(left, right):
    if isinstance(left, float) and isinstance(right, float) and math.isnan(left) and math.isnan(right):
        return True
    return type(left) is type(right) and left == right


def _first_difference(left, right, path):
    if isinstance(left, dict) and isinstance(right, dict):
        for key in sorted(left.keys() | right.keys()):
            if key not in left or key not in right:
                return f"{path}.{key} present on one side only"
            found = _first_difference(left[key], right[key], f"{path}.{key}")
            if found:
                return found
        return None
    if isinstance(left, list) and isinstance(right, list):
        if len(left) != len(right):
            return f"{path} length {len(left)} != {len(right)}"
        for i, (a, b) in enumerate(zip(left, right)):
            found = _first_difference(a, b, f"{path}[{i}]")
            if found:
                return found
        return None
    return None if _same(left, right) else f"{path}: {left!r} != {right!r}"


def _activation_difference(ref, cand):
    act = ref["act"]
    found = _first_difference({k: v for k, v in ref.items() if k != "models"},
                              {k: v for k, v in cand.items() if k != "models"}, f"activation {act}")
    if found:
        return found
    if len(ref["models"]) != len(cand["models"]):
        return f"activation {act} model count {len(ref['models'])} != {len(cand['models'])}"
    for m, (a, b) in enumerate(zip(ref["models"], cand["models"])):
        if not _same(a["r"], b["r"]) or len(a["pts"]) != len(b["pts"]):
            return f"activation {act} model {m} base radius or point count differs"
        for p, (pa, pb) in enumerate(zip(a["pts"], b["pts"])):
            if len(pa) != len(pb) or any(abs(x - y) > POINT_TOLERANCE_M for x, y in zip(pa, pb)):
                return f"activation {act} model {m} point {p}: {pa} != {pb} (tolerance {POINT_TOLERANCE_M} m)"
    return None


def compare_traces(reference, candidate):
    """Every divergence, first per channel, ordered by channel; empty when the candidate matches."""
    found = hidden_leaks(candidate) + [f"reference: {leak}" for leak in hidden_leaks(reference)]
    ref_acts = {a["act"]: a for a in reference["activations"]}
    cand_acts = {a["act"]: a for a in candidate["activations"]}
    missing = sorted(ref_acts.keys() - cand_acts.keys())
    extra = sorted(cand_acts.keys() - ref_acts.keys())
    if missing or extra:
        found.append(f"missing activation(s) {missing}, extra activation(s) {extra}")
    for name, trace in (("reference", reference), ("candidate", candidate)):
        acts = [a["act"] for a in trace["activations"]]
        if acts != list(range(1, len(acts) + 1)) or [v["act"] for v in trace["views"]] != acts:
            found.append(f"{name}: activation order or views do not cover acts 1..{len(acts)}")
    for act in sorted(ref_acts.keys() & cand_acts.keys()):
        diff = _activation_difference(ref_acts[act], cand_acts[act])
        if diff:
            found.append(diff)
            break
    ref_draws = [r for r in reference["decisions"] if r.get("kind") in DRAW_KINDS]
    cand_draws = [r for r in candidate["decisions"] if r.get("kind") in DRAW_KINDS]
    diff = _first_difference(ref_draws, cand_draws, "draw stream")
    if diff:
        found.append(diff)
    for channel in ("decisions", "views"):
        diff = _first_difference(reference[channel], candidate[channel], channel)
        if diff:
            found.append(diff)
    if not _same(reference["winner"], candidate["winner"]):
        found.append(f"winner {reference['winner']!r} != {candidate['winner']!r}")
    return found


def apply_plant(trace, plant):
    """A copy of `trace` with the plant's edits: set / insert / delete at a key path."""
    copy = deepcopy(trace)
    for edit in plant["edits"]:
        *parents, last = edit["path"]
        node = copy
        for key in parents:
            node = node[key]
        if edit["op"] == "set":
            node[last] = deepcopy(edit["value"])
        elif edit["op"] == "insert":
            node.insert(last, deepcopy(edit["value"]))
        elif edit["op"] == "delete":
            del node[last]
        else:
            raise ValueError(f"unknown op {edit['op']}")
    return copy


@pytest.fixture(scope="module")
def reference():
    return load_trace(REFERENCE)


def test_reference_is_a_real_game(reference):
    assert reference["winner"] in ("p1", "p2", "draw")
    assert len(reference["activations"]) == 28 and len(reference["views"]) == 28
    assert sum(r["kind"] == "dice" for r in reference["decisions"]) == 55
    assert {r["kind"] for r in reference["decisions"]} >= {"target", "action", "move", "dice", "digest"}


def test_reference_matches_its_serialized_copy(reference, tmp_path):
    copy = tmp_path / "candidate.json"
    copy.write_text(json.dumps(reference))
    assert compare_traces(reference, load_trace(copy)) == []


def test_five_planted_faults_exist():
    assert sorted(p.stem for p in PLANTED) == [
        "coordinate_drift", "extra_draw", "hidden_leak", "missing_turn", "target_swap"]


@pytest.mark.parametrize("plant_path", PLANTED, ids=[p.stem for p in PLANTED])
def test_planted_fault_fails_with_unchanged_winner(reference, plant_path, tmp_path):
    plant = json.loads(plant_path.read_text())
    candidate_path = tmp_path / "candidate.json"
    candidate_path.write_text(json.dumps(apply_plant(reference, plant)))
    candidate = load_trace(candidate_path)
    assert candidate["winner"] == reference["winner"]
    found = compare_traces(reference, candidate)
    print(f"{plant_path.stem}: {found}")
    assert found, f"{plant_path.stem} passed the comparator"
    assert plant["expect"] in found[0], found


def test_drift_inside_the_tolerance_passes_one_snap_step_fails(reference):
    for step, should_fail in ((0.00004, False), (0.0001, True)):
        moved = deepcopy(reference)
        moved["activations"][0]["models"][0]["pts"][-1][0] += step
        assert bool(compare_traces(reference, moved)) is should_fail, step


def test_a_leak_present_in_both_still_fails(reference):
    plant = json.loads((HERE / "tests" / "fixtures" / "planted" / "hidden_leak.json").read_text())
    leaked = apply_plant(reference, plant)
    assert any("hidden field leak" in f for f in compare_traces(leaked, deepcopy(leaked)))


def test_revealed_or_other_seat_markers_are_no_leak(reference):
    plant = json.loads((HERE / "tests" / "fixtures" / "planted" / "hidden_leak.json").read_text())
    leaked = apply_plant(reference, plant)
    marker = leaked["views"][0]["state"]["markers_meta"][0]
    marker["revealed"] = True
    assert hidden_leaks(leaked) == []
    marker["revealed"] = False
    leaked["views"][0]["state"]["attacker"] = 2
    assert hidden_leaks(leaked) == []


def _freeze(capture_dir, result_json, out, commit, library_sha256):
    result = json.loads(Path(result_json).read_text())
    trace = trace_from_capture(capture_dir, result_json)
    source = {"tool": "tools/ai_move_trace/tests/capture_views.gd", "commit": commit,
              "core_library_sha256": library_sha256, "armies": result["armies"], "grades": result["grades"],
              "seed": result["seed"], "dice_seed": result["dice_seed"], "mission": result["mission"]}
    lines = ["{", f'"source": {json.dumps(source, sort_keys=True)},', f'"winner": {json.dumps(trace["winner"])},']
    for i, key in enumerate(("decisions", "activations", "views")):
        rows = [json.dumps(row, sort_keys=True) for row in trace[key]]
        lines.append(f'"{key}": [\n' + ",\n".join(rows) + "\n]" + ("," if i < 2 else ""))
    lines.append("}")
    Path(out).write_text("\n".join(lines) + "\n")


def _main(argv):
    if argv[:1] == ["freeze"] and len(argv) == 6:
        _freeze(*argv[1:])
        return 0
    if argv[:1] == ["compare"] and len(argv) == 4:
        found = compare_traces(load_trace(argv[1]), trace_from_capture(argv[2], argv[3]))
        print("\n".join(found) if found else "MOVE TRACE IDENTICAL")
        return 1 if found else 0
    print(__doc__)
    return 2


if __name__ == "__main__":
    sys.exit(_main(sys.argv[1:]))
