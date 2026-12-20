"""Committed mechanics-map pins for the 3.6.1 army-book rows (epoch 110), skirmish sibling rows (epoch 109), and the
committed-map invariants of the retired new-rows pass: no new empty faction key, and every pending row in its system."""
import json
import os

from test_rules_mechanics_hygiene import committed_rows, digest_rows

ROOT = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "assets", "solo")
SYSTEMS = ("gf", "gff", "aof", "aofs", "aofr")
PINS = ((110, 44, "312431287e1846bca345174aba205d3e66bff249d0da76b8d22f479409784ab0"),
        (109, 7, "fae603361f13d1414e2dd7c7cebb0ce53880b713675d0d69aa4d99832fa19934"))
PENDING_NEW_ROWS = {
    ("aof", "human_empire", "Good Fighter"): 167,
    ("aofs", "saurians", "Reliable when Shooting"): 177,
}
# The empty faction keys the committed maps already carried before the new-rows pass checked the system first. The map
# may only shrink this list: a new empty faction key shadows the 3.6 same-system folder alias in the core lookup.
EMPTY_FACTIONS = {
    "gf": {"duchies_of_vinci", "ghostly_undead", "giant_tribes_change_disciples", "giant_tribes_war_disciples",
           "halflings", "havoc_dwarves", "havoc_warriors", "human_empire", "kingdom_of_angels", "ogres", "orcs",
           "shadow_stalkers", "sky_city_dwarves", "wood_elves"},
    "gff": set(),
    "aof": {"alien_hives", "blessed_sisters", "dao_union", "dark_brothers", "dark_prime_brothers", "havoc_brothers",
            "human_defense_force", "infected_colonies", "knight_brothers", "knight_prime_brothers", "machine_cults",
            "orc_marauders", "titan_lords_change_disciples", "titan_lords_war_disciples", "voidspace_stalkers",
            "watch_brothers", "watch_prime_brothers"},
    "aofs": set(),
    "aofr": set(),
}


def _load(system):
    with open(os.path.join(ROOT, "rules_mechanics_%s.json" % system), encoding="utf-8") as fh:
        return json.load(fh)


def test_edition_and_skirmish_rows_are_pinned():
    for epoch, count, digest in PINS:
        rows = committed_rows(where=lambda e, epoch=epoch: e.get("since_epoch") == epoch)
        assert len(rows) == count and digest_rows(rows) == digest, epoch


def test_committed_maps_add_no_new_empty_faction_key():
    for system in SYSTEMS:
        empty = {faction for faction, section in _load(system)["factions"].items() if not section}
        assert empty <= EMPTY_FACTIONS[system], (system, sorted(empty - EMPTY_FACTIONS[system]))


def test_pending_new_rows_stay_in_their_own_system():
    for (system, faction, name), epoch in PENDING_NEW_ROWS.items():
        entry = _load(system)["factions"][faction][name]
        assert entry["since_epoch"] == epoch, (system, faction, name)
        for other in SYSTEMS:
            if other != system:
                assert name not in _load(other)["factions"].get(faction, {}), (other, faction, name)
