"""What the core answers about a unit of the header is what is printed on it.

From epoch 199 the core also keeps an entry of each unit for every rule its army's casters can lend. Those entries belong to
the game while a spell is in play; the reads a game is set up with must not see them.
"""
import json
from pathlib import Path

import nml_core
import pytest

REPO = Path(__file__).resolve().parents[4]
LENDING = [(system, faction) for system in ("gf", "gff", "aof", "aofs") for faction, book in sorted(json.loads(
    (REPO / "assets" / "solo" / f"spells_mechanics_{system}.json").read_text(encoding="utf-8"))["factions"].items())
    if "Flying" in json.dumps(book)]


def reads(system, faction, caster):
    unit = lambda key, rules: {
        "unit_id": key, "name": key, "quality": 4, "defense": 4, "tough": 3, "wounds_max": [3], "model_count": 1,
        "base_radius": 0.016, "game_system": system, "faction_folder": faction, "special_rules": rules, "weapons": [],
        "move_bands": {"advance": 6.0, "rush": 12.0}}
    core = nml_core.load(str(REPO))
    core.set_header({"profiles": {"a": unit("a", ["Scout"]), "c": unit("c", ["Caster(3)"] if caster else [])},
                     "knobs": {"horizon": 1, "rule_vocab_version": nml_core.RULE_VOCAB_VERSION, "rules_epoch": 199}})
    of_a = [read["a"] for read in (core.capture_reads(), core.arrival_reads(), core.reinforcement_zones(2), core.spell_ranges())]
    return of_a, core.picked_auras(), repr(core)


@pytest.mark.parametrize("system,faction", LENDING)
def test_a_rule_the_armys_caster_can_lend_is_not_read_as_printed(system, faction):
    (capture, arrival, *_), _, shown = reads(system, faction, caster=True)
    assert (arrival["flying"], capture["charge_no_difficult"]) == (False, False)
    assert "profiles 2 " in shown
    assert reads(system, faction, caster=True) == reads(system, faction, caster=False)
