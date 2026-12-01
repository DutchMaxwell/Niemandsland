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

The harness's base core is the one that RESOLVES every activation; a real game has one core, and its header carries the
shipped bundle. So the base core here carries the bundle too (`TRAINER_KNOBS` overlaid for the game), not only the two
seat cores - otherwise the golden would guard a resolver with the shipped imagination off, which no game runs.
"""
import sys
from pathlib import Path
from unittest import mock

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
    11: "0c67d3d60e5c11468afdbdb96b187412a4fc473cf0dea30f497fae0b0cb4f370",
    12: "f9ae017fde65de78153cd5572dbe79b36bef57faef984211d852fcdb0752c231",
    13: "2caddc8775f7e24107aa5692414e731f72ab5b66533ec85ce39758a66dc408ba",
    14: "071ea0ae44e6ffc1a95f209a6a3bf796092351e136160adb1d7dbf942b5b22d8",
    15: "3905e11596630ed938b55fabc98c37ad253617df89b7e28279922c56915422ec",
    16: "3950433f166dd7a37a5c5ebb9116c64c98a9010aba9f48395ff53a10fb09734a",
}


def _play(stream):
    with mock.patch.dict(sp.TRAINER_KNOBS, SHIPPED_BUNDLE):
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
