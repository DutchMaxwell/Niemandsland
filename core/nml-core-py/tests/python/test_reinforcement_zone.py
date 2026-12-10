"""`Core.reinforcement_zones` and `nml_core.reinforcement_place_outcome`: the Reinforcement landing zone and the
whole-copy outcome the table's `NmlCore` doors answer. Army books 3.6.1: "At the beginning of the next round [...] you
may place a new copy of it fully within 9" of any table edge, over 9" away from enemy units." """
from pathlib import Path

import nml_core

REPO = Path(__file__).resolve().parents[4]
IN = 0.0254
V36 = 73   # acts::EPOCH_73_V36 (not exported to Python)


def _unit(uid, faction, rules):
    return {"unit_id": uid, "name": uid, "quality": 4, "defense": 4, "tough": 1, "wounds_max": [1], "model_count": 1,
            "weapons": [], "game_system": "gf", "faction_folder": faction, "special_rules": rules}


def _zones(epoch, round_no):
    core = nml_core.load(str(REPO))
    core.set_header({"profiles": {"rat": _unit("rat", "ratmen_clans", ["Reinforcement"]),
                                  "orc": _unit("orc", "orcs", ["Reinforcement"])},
                     "knobs": {"rules_epoch": epoch}})
    return core.reinforcement_zones(round_no)


def test_a_carrier_lands_within_9_inches_over_9_from_enemies_next_round():
    z = _zones(nml_core.CURRENT_RULES_EPOCH, 3)
    assert abs(z["rat"]["edge_m"] - 9 * IN) < 1e-12 and abs(z["rat"]["ring_m"] - 9 * IN) < 1e-12
    assert z["rat"]["arrival_round"] == 4
    assert z["orc"]["edge_m"] == 0.0, "a faction whose rules map has no Reinforcement entry is no carrier"


def test_below_the_v36_epoch_the_copy_keeps_no_enemy_ring():
    z = _zones(V36 - 1, 1)
    assert abs(z["rat"]["edge_m"] - 9 * IN) < 1e-12 and z["rat"]["ring_m"] == 0.0
    assert _zones(V36, 1)["rat"]["ring_m"] > 0.0


def test_the_copy_is_the_whole_unit_or_the_return_is_lost():
    assert nml_core.reinforcement_place_outcome(5, 5) == "arrive"
    assert nml_core.reinforcement_place_outcome(4, 5) == "lost"
    assert nml_core.reinforcement_place_outcome(0, 5) == "lost"
