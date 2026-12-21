"""The pending rules epoch 190 in the self-play twin: a solo AI defender sets The Raid's (The Rescue's, Last Stand's) one
marker within 12" of the table centre, and VIP Escort's within 6" of any edge, by the Solo & Co-op procedure, through
the same core functions the table's doors ask (`objective_disc_spot`, `objective_band_spot`). Below the epoch the
twin sets up as recorded: the disc marker on the centre, the VIP at the middle of the defender's own edge.
"""

from __future__ import annotations

import sys
from pathlib import Path

import nml_core

sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "python"))

import selfplay as sp  # noqa: E402

REPO = Path(__file__).resolve().parents[4]
#: acts.rs `PENDING_EPOCH_MISSION_MARKER_SPOTS`.
MARKER_SPOTS_EPOCH = 190
RAID = sp.resolve_mission("the_raid", REPO)
VIP = sp.resolve_mission("vip_escort", REPO)


def _inches(obj: list[float]) -> tuple[float, float]:
    """A marker's world position (metres, f32) back in table inches, rounded off the f32 noise."""
    return round(obj[0] / sp.IN2M, 3), round(obj[2] / sp.IN2M, 3)


def test_the_disc_spot_moves_off_the_centre_from_the_epoch_only():
    moved = 0
    for seed in range(40):
        at = sp._disc_setup(RAID, 1, None, seed, MARKER_SPOTS_EPOCH, REPO)
        assert at is not None, "the AI defender places the marker"
        x, z = _inches(at["objectives"][0])
        assert x * x + z * z <= 12.0 * 12.0 + 1e-6, f"seed {seed}: ({x}, {z}) left the 12 in disc"
        assert at["styles"]["marker_disc_12"]["zones"]["2"][0]["disc"]["c"] == [round(x), round(z)]
        moved += (x, z) != (0.0, 0.0)
        assert sp._disc_setup(RAID, 1, None, seed, MARKER_SPOTS_EPOCH - 1, REPO) is None
    assert moved == 40
    assert sp._disc_setup(VIP, 1, None, 7, MARKER_SPOTS_EPOCH, REPO) is None, "no disc for VIP Escort"


def test_the_twin_asks_the_table_door_with_the_same_numbering():
    style = sp.resolve_zone_style(RAID, REPO) or sp.FRONT_LINE_ZONES
    (x, z), log = nml_core.objective_disc_spot(None, 11, 12, style, 2, MARKER_SPOTS_EPOCH)
    at = sp._disc_setup(RAID, 1, None, 11, MARKER_SPOTS_EPOCH, REPO)
    assert _inches(at["objectives"][0]) == (float(x), float(z)) and "player 2 rolls cell" in log


def test_the_vip_takes_a_band_spot_and_its_edge_from_the_epoch():
    edges = set()
    for seed in range(40):
        at = sp._vip_setup(VIP, 1, None, seed, MARKER_SPOTS_EPOCH)
        x, z = _inches(at["objectives"][0])
        gap = min(sp.TABLE_W_IN / 2 - abs(x), sp.TABLE_D_IN / 2 - abs(z))
        assert 0.0 <= gap <= 6.0 + 1e-6, f"seed {seed}: ({x}, {z}) is not within 6 in of an edge"
        want = (2 if x > 0 else -2) if sp.TABLE_W_IN / 2 - abs(x) < sp.TABLE_D_IN / 2 - abs(z) else (1 if z > 0 else -1)
        assert at["deploy_edge"] == want, f"seed {seed}: ({x}, {z}) starts on edge {at['deploy_edge']}"
        assert at["styles"]["marker_disc_12"]["zones"]["1"][0]["disc"]["c"] == [x, z]
        edges.add(at["deploy_edge"])
    assert len(edges) > 2, "the six lengths reach the short edges too"


def test_below_the_epoch_the_vip_starts_at_the_middle_of_its_own_edge():
    at = sp._vip_setup(VIP, 1, None, 7, MARKER_SPOTS_EPOCH - 1)
    assert _inches(at["objectives"][0]) == (0.0, sp.TABLE_D_IN / 2 - 3.0)
    assert at["deploy_edge"] == 1 and at["defender"] == 2
    assert sp._vip_setup(VIP, 1) == at, "the old call shape is the below-epoch setup"
