"""Python door for the printed mission marker spots (pending epoch 270).

From 270 the six printed missions ask `objectives::spots::mission_layout`; below 270 every old
caller keeps the exact main values, with `mission` and `forced_first` ignored.
"""

from __future__ import annotations

import json
from pathlib import Path

import nml_core

REPO = Path(__file__).resolve().parents[4]
DEPLOYMENTS = json.loads((REPO / "assets" / "solo" / "deployments.json").read_text(encoding="utf-8"))
FRONT_LINE = DEPLOYMENTS["styles"]["front_line"]
FRONT_LINE_48 = DEPLOYMENTS["boards"]["48x48"]["front_line"]


def test_objective_layout_mission_uses_the_printed_layout_from_270():
    epoch = nml_core.PENDING_EPOCH_MARKER_SPOTS
    lay = nml_core.objective_layout(
        None, 7, 2, FRONT_LINE, 72.0, 48.0, rules_epoch=epoch, mission="breakthrough",
    )
    assert lay["edge_margin_in"] == 1
    assert lay["count_roll"] == 4
    assert len(lay["positions"]) == 4
    assert lay["placed_by"] == [lay["first_placer"], 3 - lay["first_placer"]] * 2
    assert len(lay["log"]) == 4
    assert all(line.startswith("Missions: Objective Marker Spots") for line in lay["log"])

    sab = nml_core.objective_layout(
        None, 7, 2, FRONT_LINE, 72.0, 48.0, rules_epoch=epoch, mission="sabotage",
    )
    assert sab["edge_margin_in"] == 1
    assert sab["count_roll"] == 2
    assert len(sab["positions"]) == 2
    assert sab["placed_by"] == [sab["first_placer"], 3 - sab["first_placer"]]

    hill = nml_core.objective_layout(
        None, 7, 1, FRONT_LINE, 72.0, 48.0, rules_epoch=epoch, mission="king_of_the_hill",
    )
    assert hill["positions"] == [[0, 0]]
    assert hill["placed_by"] == [hill["first_placer"]]

    short = nml_core.objective_layout(
        None, 1, 2, FRONT_LINE_48, 48.0, 48.0, rules_epoch=epoch, mission="breakthrough",
    )
    assert len(short["positions"]) == 4


def test_objective_layout_below_270_keeps_the_written_main_values():
    epoch = nml_core.PENDING_EPOCH_MARKER_SPOTS
    cases = [
        (2, {"count_roll": 2, "first_placer": 1, "edge_margin_in": 3,
             "positions": [[-6, -4], [-28, -6]], "placed_by": [1, 2], "swept": 0}),
        ("d3+2", {"count_roll": 5, "first_placer": 2, "edge_margin_in": 3,
                  "positions": [[-15, -5], [-29, -6], [-30, 5], [11, -6], [-9, 10]],
                  "placed_by": [2, 1, 2, 1, 2], "swept": 0}),
    ]
    for count, want in cases:
        old = nml_core.objective_layout(None, 7, count, FRONT_LINE, 72.0, 48.0, rules_epoch=epoch - 1)
        below = nml_core.objective_layout(
            None, 7, count, FRONT_LINE, 72.0, 48.0, rules_epoch=epoch - 1,
            mission="breakthrough", forced_first=2,
        )
        for key, value in want.items():
            assert below[key] == value, (count, key)
        assert below == old


def test_ambush_defender_places_first_through_forced_first_from_270():
    epoch = nml_core.PENDING_EPOCH_MARKER_SPOTS
    for defender in (1, 2):
        lay = nml_core.objective_layout(
            None, 7, "d3+0", FRONT_LINE, 72.0, 48.0, rules_epoch=epoch,
            mission="ambush", forced_first=defender,
        )
        assert lay["first_placer"] == defender
        assert lay["placed_by"][0] == defender
    old = nml_core.objective_layout(None, 7, "d3+0", FRONT_LINE, 72.0, 48.0, rules_epoch=epoch - 1)
    below = nml_core.objective_layout(
        None, 7, "d3+0", FRONT_LINE, 72.0, 48.0, rules_epoch=epoch - 1,
        mission="ambush", forced_first=2,
    )
    assert below == old
