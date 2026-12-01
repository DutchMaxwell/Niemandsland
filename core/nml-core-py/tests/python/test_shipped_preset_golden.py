"""Shipped-preset golden: six full core self-play games at the SHIPPED search - the grade (top_k 128, horizon 3,
table dice, hero fold, arena deployment, routed root moves) plus the shipped knob bundle on both seats - with
their result digests pinned. Recorded before the search knob cleanup folds the shipped knobs into the one
behaviour; every later cleanup step must leave all six digests unchanged. The hand leaf prices the search here
(CI has no net); the 200-game proof with the shipped net runs beside it.

Same lists and board as the Firefight golden G9; one board, six deploy / play / dice streams. A retired knob in the
bundle is ignored with a log line, so the bundle stays the one the games were recorded with."""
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
    11: "14422bc370797d433eab2e35eaf7969f839470b80262cc57db5d6c65d00d1189",
    12: "427549128d6eaa374b93b11553827fde16c9f38ad8a6f88bdc77606eb6fcbb30",
    13: "86fcb9fa3cad5d7c8e781cf094eada39b7fb2dee9b54b369013db99f8ed52bb8",
    14: "e639ddd0a7bc6611c76d4642ffeba190474ed5609858ecf5330f4d96d2ff9fb5",
    15: "973848f3ec012a28ad15c79a7b6293ae5db432680b3784754b75f2bb269d3863",
    16: "f87a7a8a2a08ed7c4eb20e6032146b66452254d95f274e8e9fd62c3c42bb16a9",
}


@pytest.mark.parametrize("stream", sorted(DIGESTS))
def test_a_shipped_preset_game_plays_as_pinned(stream):
    res = sp.play_game(1, FIX / "goldtest_alpha_400.json", FIX / "goldtest_beta_400.json", REPO, FIX,
                       rules_epoch=EPOCH, deploy_seed=stream, play_seed=stream, dice_seed=stream,
                       knob_override_player=1, knob_overrides=dict(SHIPPED_BUNDLE),
                       knob_overrides_other=dict(SHIPPED_BUNDLE), **GRADE)
    assert res["rounds_played"] == 4
    assert sp.result_digest(res) == DIGESTS[stream]
