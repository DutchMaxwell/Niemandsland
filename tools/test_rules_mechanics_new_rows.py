"""Committed mechanics-map pins for 3.6.1 rows (epoch 110), skirmish sibling rows (109), and retired new-rows invariants."""
import json
import os
from pathlib import Path

from test_rules_mechanics_hygiene import committed_rows, digest_rows

ROOT = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "assets", "solo")
SYSTEMS = ("gf", "gff", "aof", "aofs", "aofr")
PINS = ((110, 44, "312431287e1846bca345174aba205d3e66bff249d0da76b8d22f479409784ab0"), (109, 7, "fae603361f13d1414e2dd7c7cebb0ce53880b713675d0d69aa4d99832fa19934"))
ROW_EPOCHS = {
    ("human_empire", "Good Fighter"): {"aof": 167, "aofs": 199},
    ("saurians", "Reliable when Shooting"): {"aofs": 177},
}
# Empty faction keys the maps already carried; the map may only shrink this list (an empty key shadows the folder alias).
EMPTY_FACTIONS = {
    "gf": set("duchies_of_vinci|ghostly_undead|giant_tribes_change_disciples|giant_tribes_war_disciples|halflings|havoc_dwarves|havoc_warriors|human_empire|kingdom_of_angels|ogres|orcs|shadow_stalkers|sky_city_dwarves|wood_elves".split("|")),
    "aof": set("alien_hives|blessed_sisters|dao_union|dark_brothers|dark_prime_brothers|havoc_brothers|human_defense_force|infected_colonies|knight_brothers|knight_prime_brothers|machine_cults|orc_marauders|titan_lords_change_disciples|titan_lords_war_disciples|voidspace_stalkers|watch_brothers|watch_prime_brothers".split("|")),
    "gff": set(), "aofs": set(), "aofr": set(),
}

def _load(system):
    return json.loads(Path(os.path.join(ROOT, "rules_mechanics_%s.json" % system)).read_text(encoding="utf-8"))

def test_edition_and_skirmish_rows_are_pinned():
    for epoch, count, digest in PINS:
        rows = committed_rows(where=lambda e, epoch=epoch: e.get("since_epoch") == epoch); assert len(rows) == count and digest_rows(rows) == digest, epoch

def test_committed_maps_add_no_new_empty_faction_key():
    for system in SYSTEMS:
        empty = {faction for faction, section in _load(system)["factions"].items() if not section}; assert empty <= EMPTY_FACTIONS[system], (system, sorted(empty - EMPTY_FACTIONS[system]))

def test_new_rows_stay_in_their_own_systems_and_epochs():
    maps = {system: _load(system)["factions"] for system in SYSTEMS}
    for (faction, name), expected in ROW_EPOCHS.items():
        actual = {
            system: factions[faction][name]["since_epoch"]
            for system, factions in maps.items()
            if name in factions.get(faction, {})
        }
        assert actual == expected, (faction, name)
