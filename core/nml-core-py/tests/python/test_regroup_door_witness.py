"""one-core-coherency 4.2 (the regroup door) - tolerance witness: the core's Regroup gather lands where the frozen table
gather landed, per model within 1e-6 m.

The door (`_act_regroup` -> `NmlCore.unit_move`) replaced the table's own gather (`_finalize_placement` with the unit's
unmoved positions). The core works in its inch frame, so its landing can differ from the table's by one f32 step
(about 1e-7 m). This witness pins that the difference stays at that size and never grows into a different gather.

SOURCES: `fixtures/g4_c7b/*.json` and `fixtures/g4_c7/act26.json` (the 3.6 parity recordings of
`test_g4_c7b_gather_pulls.py`, rules epoch 73), and `fixtures/regroup_door/*.json`: every Regroup activation of the
both-AI AoF games (seeds 7, 11; GF seeds 11, 23 and AoF seeds 5, 23, 42 had none) played on the FIX head (epoch 133,
the table gather still in place) with `NML_ACT_DUMP`, cut by a one-off script to the header, the act-start state and the
table's after-state of the torn unit and its joined heroes (`table_after`, `table_after_attached`: the next activation's
state). The game dumps themselves are not committed. Measured worst per case: 1.7e-8 .. 1.5e-7 m.

The gather is the door's own ask, `plain_move` of `mv::step` toward the unit's own centre (the regroup leg, G4-C7b), the
call `NmlCore.unit_move` makes and the one `sim.rs` resolves an ADVANCE / RUSH on a unit's own centre through. The
action is the door's pick (`_regroup_pick`): an Advance, a Rush when the Advance gather leaves the unit torn.

Legs:
  * every recorded case: the core's gather ends within TOLERANCE_M of the table's, per model;
  * a planted 1e-4 m shift of one model of the table's after-state turns the comparison red.
"""

from __future__ import annotations

import copy
import itertools
import json
import math
from pathlib import Path

import pytest

REPO = Path(__file__).resolve().parents[4]
FIXTURES = Path(__file__).resolve().parent / "fixtures"
# The recorded Regroups of the FIX head (regroup_door/) and of the 3.6 parity recordings (g4_c7b/, the table gathered;
# g4_c7/act26, the table could not and left the unit where it stood: its after-state is its start).
CASES = sorted((FIXTURES / "regroup_door").glob("*.json")) + sorted((FIXTURES / "g4_c7b").glob("*.json")) + [
    FIXTURES / "g4_c7" / "act26.json"]
IN2M = 0.0254
TOLERANCE_M = 1e-6
PLANTED_SHIFT_M = 1e-4
ADVANCE, RUSH = 1, 2


def _gap_in(a, ra, b, rb) -> float:
    return math.hypot(a[0] - b[0], a[2] - b[2]) / IN2M - (ra + rb) / IN2M


def coherent(positions, radii, chain_in) -> bool:
    """One chain of 1 inch base-edge links holding every model, no two models farther apart than `chain_in`."""
    n = len(positions)
    if n <= 1:
        return True
    seen, todo = {0}, [0]
    while todo:
        i = todo.pop()
        for j in range(n):
            if j not in seen and _gap_in(positions[i], radii[i], positions[j], radii[j]) <= 1.0 + 1e-6:
                seen.add(j)
                todo.append(j)
    pairs = itertools.combinations(range(n), 2)
    spread = max(_gap_in(positions[i], radii[i], positions[j], radii[j]) for i, j in pairs)
    return len(seen) == n and spread <= chain_in


def _chain_in(fix: dict) -> float:
    return 6.0 if fix["header"]["profiles"][fix["charger"]]["game_system"] in ("gff", "aofs") else 9.0


def _ask(fix: dict, rush: bool):
    """The door's ask (`CoreActivation.ask_move` -> `NmlCore.unit_move` -> `mv::step` `plain_move`): the torn unit with
    its joined heroes toward its own centre (`MoveIntent.anchor_of` over every moving model), at the Advance or Rush
    band of the unit. Returns {unit key: landed positions} for the unit and its heroes."""
    import nml_core

    head = fix["header"]
    knobs = dict(head["knobs"], hero_attach=True, engage_fold=True, movement=True)
    core = nml_core.load(str(REPO))
    core.set_header({"profiles": head["profiles"], "terrain": head["terrain"], "knobs": knobs})
    state = core.state_of(fix["state"])
    units = fix["state"]["units"]
    members = [fix["charger"]] + list(units[fix["charger"]].get("attached") or [])
    points = [p for key in members for p in units[key]["positions"]]
    centre = [sum(p[i] for p in points) / len(points) for i in (0, 1, 2)]
    band = state.move_bands(fix["charger"])[1 if rush else 0]
    land = core.plain_move(state, fix["charger"], centre, band)
    keys = state.keys()
    out: dict = {key: [None] * len(units[key]["positions"]) for key in members}
    for (ui, mi), end in zip(land["movers"], land["end"]):
        if keys[ui] in out:
            out[keys[ui]][mi] = end
    return out


def door_gather(fix: dict) -> dict:
    """The door's landing: the Advance gather, or the Rush gather when the Advance one leaves the unit torn."""
    radii = fix["state"]["units"][fix["charger"]]["radii"]
    advance = _ask(fix, rush=False)
    return advance if coherent(advance[fix["charger"]], radii, _chain_in(fix)) else _ask(fix, rush=True)


def frozen(fix: dict) -> dict:
    """The table's after-state of the unit and its heroes, as recorded (act26: the start, the table left it there)."""
    unit = fix["state"]["units"][fix["charger"]]
    return {fix["charger"]: fix.get("table_after", unit["positions"]), **(fix.get("table_after_attached") or {})}


def worst_m(got: dict, want: dict) -> float:
    assert set(got) == set(want), (sorted(got), sorted(want))
    return max(math.hypot(p[0] - q[0], p[2] - q[2]) for key in want for p, q in zip(got[key], want[key], strict=True))


def test_the_corpus_is_there():
    assert len(CASES) >= 3, "the witness needs its recorded cases"


@pytest.mark.parametrize("path", CASES, ids=[p.stem for p in CASES])
def test_the_core_gather_lands_where_the_table_gather_landed(path):
    fix = json.loads(path.read_text())
    worst = worst_m(door_gather(fix), frozen(fix))
    assert worst <= TOLERANCE_M, f"{path.stem}: the core's gather parts from the table's by {worst:.3e} m"


def test_a_planted_shift_turns_the_witness_red():
    fix = json.loads(CASES[0].read_text())
    got = door_gather(fix)
    assert worst_m(got, frozen(fix)) <= TOLERANCE_M
    planted = copy.deepcopy(frozen(fix))
    planted[fix["charger"]][-1][0] += PLANTED_SHIFT_M
    assert worst_m(got, planted) > TOLERANCE_M, "a 1e-4 m shift must not pass the witness"
