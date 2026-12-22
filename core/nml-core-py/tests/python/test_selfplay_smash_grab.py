"""The pending rules epoch 191 in the self-play twin: Smash & Grab's defender places every D3+2 marker,
and an AI defender places each by the Solo & Co-op procedure through the core's `objective_layout`
door (`objectives::generate_solo_for`). Below 191 the twin keeps the legacy alternating seeded draw.
"""

from __future__ import annotations

import os
import sys
from pathlib import Path

import pytest

import nml_core

sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "python"))

import selfplay as sp  # noqa: E402

REPO = Path(__file__).resolve().parents[4]
BANK_DIR = Path(os.environ.get("NML_SELFPLAY_BANK_DIR", os.path.expanduser("~/selfplay_out/terrain_bank")))
LISTS = Path(os.path.expanduser(os.environ.get("NML_AI_LISTS_DIR", "")))
ARMY1 = LISTS / "robot_legions_1000.json"
ARMY2 = LISTS / "blessed_sisters_1000.json"
#: acts.rs `PENDING_EPOCH_SMASH_GRAB_DEFENDER_PLACES`.
DEFENDER_PLACES_EPOCH = 191
FAST = {"top_k": 2, "horizon": 1}


def _lists_missing() -> bool:
    return not (BANK_DIR.is_dir() and ARMY1.exists() and ARMY2.exists())


needs_lists = pytest.mark.skipif(_lists_missing(), reason="needs the terrain bank + 1000pt lists")


@pytest.mark.parametrize("defender", (1, 2))
def test_smash_and_grab_twin_places_all_markers_with_the_defender_from_191(defender):
    mission = sp.resolve_mission("smash_and_grab", REPO)
    for seed in range(20):
        before = sp._smash_grab_layout(None, seed, mission["markers"]["count"], DEFENDER_PLACES_EPOCH - 1, defender)
        after = sp._smash_grab_layout(None, seed, mission["markers"]["count"], DEFENDER_PLACES_EPOCH, defender)
        assert after["first_placer"] == defender
        assert after["placed_by"] == [defender] * len(after["positions"])
        assert len(after["log"]) == len(after["positions"])
        assert before["placed_by"] != after["placed_by"]
        assert "log" not in before


@needs_lists
@pytest.mark.parametrize("deployment", ("arena", "zone"))
def test_a_smash_and_grab_game_asks_the_core_for_the_defender_layout_from_191(deployment):
    core = nml_core.load(str(REPO))
    res = sp.play_game(27, ARMY1, ARMY2, REPO, BANK_DIR, core, mission="smash_and_grab",
                       objectives="mission", deployment=deployment, rules_epoch=DEFENDER_PLACES_EPOCH, **FAST)
    defender = 1 if res["mission"]["role_p1"] == "defender" else 2
    layout = res["mission"]["objectives_layout"]
    assert layout["first_placer"] == defender
    assert layout["placed_by"] == [defender] * len(layout["positions"])
    assert len(layout["log"]) == len(layout["positions"])
    _board, terrain, _ = sp.load_board(27, BANK_DIR)
    want = nml_core.objective_layout(terrain, 27, "d3+2", sp.FRONT_LINE_ZONES,
                                     sp.TABLE_W_IN, sp.TABLE_D_IN,
                                     placer=defender, ai_slots=[1, 2], rules_epoch=DEFENDER_PLACES_EPOCH)
    assert layout == want


@needs_lists
def test_below_191_the_smash_and_grab_layout_stays_the_seeded_draw():
    core = nml_core.load(str(REPO))
    res = sp.play_game(27, ARMY1, ARMY2, REPO, BANK_DIR, core, mission="smash_and_grab",
                       objectives="mission", deployment="arena", rules_epoch=DEFENDER_PLACES_EPOCH - 1, **FAST)
    layout = res["mission"]["objectives_layout"]
    _board, terrain, _ = sp.load_board(27, BANK_DIR)
    legacy = nml_core.objective_layout(terrain, 27, "d3+2", sp.FRONT_LINE_ZONES, sp.TABLE_W_IN, sp.TABLE_D_IN)
    assert layout == legacy
    assert "log" not in layout


@needs_lists
def test_objective_layout_mirrors_the_table_ground_step_at_191():
    _board, terrain, _ = sp.load_board(27, BANK_DIR)
    base = nml_core.objective_layout(terrain, 27, "d3+2", sp.FRONT_LINE_ZONES, sp.TABLE_W_IN, sp.TABLE_D_IN,
                                     placer=1, ai_slots=[1, 2], rules_epoch=DEFENDER_PLACES_EPOCH)
    x, z = base["positions"][0]
    nx, nz, cell_in = 24, 16, 3.0
    levels = [0.0] * (nx * nz)
    cx = int(round(x / cell_in + nx / 2.0 - 0.5))
    cz = int(round(z / cell_in + nz / 2.0 - 0.5))
    levels[cz * nx + cx] = 1.0
    board = {"tiers": {"nx": nx, "nz": nz, "cell_in": cell_in, "level_in": levels}, "solid_cells": []}
    moved = nml_core.objective_layout(terrain, 27, "d3+2", sp.FRONT_LINE_ZONES, sp.TABLE_W_IN, sp.TABLE_D_IN,
                                      placer=1, ai_slots=[1, 2], rules_epoch=DEFENDER_PLACES_EPOCH, board=board)
    assert moved["positions"] != base["positions"]
    assert any("raised terrain" in line for line in moved["log"])
    below_ref = nml_core.objective_layout(terrain, 27, "d3+2", sp.FRONT_LINE_ZONES, sp.TABLE_W_IN, sp.TABLE_D_IN,
                                          placer=1, ai_slots=[1, 2], rules_epoch=0)
    below = nml_core.objective_layout(terrain, 27, "d3+2", sp.FRONT_LINE_ZONES, sp.TABLE_W_IN, sp.TABLE_D_IN,
                                      placer=1, ai_slots=[1, 2], rules_epoch=0, board=board)
    assert below == below_ref
    assert "log" not in below
