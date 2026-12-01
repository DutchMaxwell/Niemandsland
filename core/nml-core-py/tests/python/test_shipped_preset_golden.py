"""Shipped-preset golden: six full core self-play games at the SHIPPED search - the grade (top_k 128, horizon 3,
table dice, hero fold, arena deployment, routed root moves) plus the shipped knob bundle on both seats - with
their result digests pinned. Recorded before the search knob cleanup folds the shipped knobs into the one
behaviour; every later cleanup step must leave all six digests unchanged. The hand leaf prices the search here
(CI has no net); the 200-game proof with the shipped net runs beside it.

Same lists and board as the Firefight golden G9; one board, six deploy / play / dice streams. A retired knob in the
bundle is ignored with a log line, so the bundle stays the one the games were recorded with.

The digest leaves out ONE field by name: `planner_positions[*].fork`, the trainer's fork sidecar. Its playouts run on
the harness's base core, whose header never carries the seat bundle - a core that does not exist in a real game - so
it is trainer data, not the shipped path. Every other field of the result stays covered (re-pinned once for this).
"""
import sys
from pathlib import Path

import pytest

sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "python"))

import selfplay as sp  # noqa: E402

REPO = Path(__file__).resolve().parents[4]
FIX = Path(__file__).resolve().parent / "fixtures" / "ff_g9"
#: The epoch the digests were pinned at: a record replays at its own epoch, so a later bump does not move them.
EPOCH = 112
GRADE = {"top_k": 128, "horizon": 3, "dice": "table", "hero_attach": "table", "seam_cast": False,
         "deployment": "arena", "route_root": True}
SHIPPED_BUNDLE = {
    "casualties_bearers_last": True,
    "charge_needs_path": True,
    "eval_variant": 4,
    "fearless_roll_when_shaken": True,
    "fire_in_range_only": True,
    "hero_counts_in_size": True,
    "leaf_opener_only": True,
    "menu_advance_obj_shoot": True,
    "menu_all_targets": 3,
    "morale_by_probability": True,
    "no_end_threat": True,
    "opener_by_finish": True,
    "range_by_base_edge": True,
    "reply_hold_gate": True,
    "reply_skip_activated": True,
    "reply_threat_by_speed": True,
    "reply_v2": True,
    "strength_by_points": True,
}
DIGESTS = {
    11: "c4d6b171c3eee9dfbbf66cd0e547fbc012ef15968f402ff0d3d7481a28378a0b",
    12: "2ea7eb6de9a035c7360d0a4454a4a77096c18296545fa17a5c31aceb51a40b88",
    13: "476fff8c12d79204ebd5e07fc6a36ec3c4e494e66725ae41521516ee653ec0ea",
    14: "021afd7f72584446be9cc8a26f2c98452763e1ef5152a662f8c9b4cc54b9d234",
    15: "68a9dbb41c2076fd1b61ca786ade8185eeffb20a6e0468e3b12b4fe7c59af993",
    16: "b5fb2430cd00157323df4aa72829b3e033829c9fae9c6271a0f1c80f82854203",
}


def _play(stream):
    return sp.play_game(1, FIX / "goldtest_alpha_400.json", FIX / "goldtest_beta_400.json", REPO, FIX,
                        rules_epoch=EPOCH, deploy_seed=stream, play_seed=stream, dice_seed=stream,
                        knob_override_player=1, knob_overrides=dict(SHIPPED_BUNDLE),
                        knob_overrides_other=dict(SHIPPED_BUNDLE), **GRADE)


def _shipped_digest(res):
    """`result_digest` without the trainer's fork sidecar (`planner_positions[*].fork`), every other field kept."""
    kept = [{k: v for k, v in row.items() if k != "fork"} for row in res["planner_positions"]]
    return sp.result_digest(dict(res, planner_positions=kept))


@pytest.mark.parametrize("stream", sorted(DIGESTS))
def test_a_shipped_preset_game_plays_as_pinned(stream):
    res = _play(stream)
    assert res["rounds_played"] == 4
    assert _shipped_digest(res) == DIGESTS[stream]


def test_a_changed_decision_moves_the_digest():
    """The exclusion is narrow: one recorded decision changed and the digest no longer matches."""
    res = _play(11)
    assert _shipped_digest(res) == DIGESTS[11]
    res["planner_positions"][0] = dict(res["planner_positions"][0], unit="not_the_unit_that_moved")
    assert _shipped_digest(res) != DIGESTS[11]
