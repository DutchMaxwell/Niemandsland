"""Committed mechanics-map pins for the 3.6.1 army-book rows (EDITION_361_NEW_ROWS / EPOCH_110_EDITION_361).

Each row is born as its 3.6.1 edition with `since_epoch` 110 (some also carry a later `next`).
"""
import json
import os

ROOT = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "assets", "solo")
EDITION_361_EPOCH = 110
SKIRMISH_SIBLING_EPOCH = 109

_SKIRMISH_SIBLING_ROW = {"primitive": "Shot Modifier", "rated": False, "book_version": "3.6.0",
                         "since_epoch": SKIRMISH_SIBLING_EPOCH}
SKIRMISH_SIBLING_ROWS = {
    ("gff", "common", "Precision Charge"): {"hit_bonus": 1, "when": "charge"},
    ("aofs", "common", "Precision Charge"): {"hit_bonus": 1, "when": "charge"},
    ("gff", "alien_hives", "Imprecise"): {"hit_bonus": -1},
    ("gff", "eternal_dynasty", "Imprecise"): {"hit_bonus": -1},
    ("gff", "goblin_reclaimers", "Imprecise"): {"hit_bonus": -1},
    ("gff", "robot_legions", "Imprecise"): {"hit_bonus": -1},
    ("aofs", "shadow_stalkers", "Imprecise"): {"hit_bonus": -1},
}

EDITION_361_NEW_ROWS = {
    ('aof', 'change_disciples', 'Enhanced Screened'): {'primitive': 'Stealth', 'rated': False, 'book_version': '3.6.1', 'params': {'hit_penalty': 1, 'applies_charged': True, 'upgrades': 'Screened'}},
    ('aof', 'daemons_of_change', 'Enhanced Screened'): {'primitive': 'Stealth', 'rated': False, 'book_version': '3.6.1', 'params': {'hit_penalty': 1, 'applies_charged': True, 'upgrades': 'Screened'}},
    ('aof', 'daemons_of_war', 'Enhanced Violent'): {'primitive': 'Shred', 'rated': False, 'book_version': '3.6.1', 'params': {'upgrades': 'Violent', 'extra_wound_per_save_one': 1, 'save_fail_max': 2}},
    ('aof', 'duchies_of_vinci', 'Enhanced Versatile Warrior'): {'primitive': 'Versatile Attack', 'rated': False, 'book_version': '3.6.1', 'params': {'ap_bonus': 1, 'hit_bonus': 1, 'pick_one': True, 'no_gate_v36': True, 'upgrades': 'Versatile Warrior'}},
    ('aof', 'ghostly_undead', 'Enhanced Screened'): {'primitive': 'Stealth', 'rated': False, 'book_version': '3.6.1', 'params': {'hit_penalty': 1, 'applies_charged': True, 'upgrades': 'Screened'}},
    ('aof', 'giant_tribes_change_disciples', 'Enhanced Screened'): {'primitive': 'Stealth', 'rated': False, 'book_version': '3.6.1', 'params': {'hit_penalty': 1, 'applies_charged': True, 'upgrades': 'Screened'}},
    ('aof', 'giant_tribes_war_disciples', 'Enhanced Violent'): {'primitive': 'Shred', 'rated': False, 'book_version': '3.6.1', 'params': {'upgrades': 'Violent', 'extra_wound_per_save_one': 1, 'save_fail_max': 2}},
    ('aof', 'halflings', 'Enhanced Brutal'): {'primitive': 'Surge', 'rated': False, 'book_version': '3.6.1', 'params': {'upgrades': 'Brutal', 'over_in': 0}},
    ('aof', 'havoc_dwarves', 'Enhanced Piercing Warrior'): {'primitive': 'Piercing Hunter', 'rated': False, 'book_version': '3.6.1', 'params': {'ap_bonus': 1, 'always': True, 'upgrades': 'Piercing Warrior'}},
    ('aof', 'havoc_warriors', 'Enhanced Piercing Warrior'): {'primitive': 'Piercing Hunter', 'rated': False, 'book_version': '3.6.1', 'params': {'ap_bonus': 1, 'always': True, 'upgrades': 'Piercing Warrior'}},
    ('aof', 'human_empire', 'Enhanced Valiant'): {'primitive': 'Banner', 'rated': False, 'book_version': '3.6.1', 'params': {'morale_bonus': 1, 'trigger': 'combat'}},
    ('aof', 'kingdom_of_angels', 'Enhanced Warding'): {'primitive': 'Regeneration', 'rated': False, 'book_version': '3.6.1', 'params': {'ignore_target': 6, 'ignore_target_spell': 4, 'ignore_target_spell_v36': 2, 'all_models': True, 'no_gate_v36': True}},
    ('aof', 'ogres', 'Enhanced Violent'): {'primitive': 'Shred', 'rated': False, 'book_version': '3.6.1', 'params': {'upgrades': 'Violent', 'extra_wound_per_save_one': 1, 'save_fail_max': 2}},
    ('aof', 'orcs', 'Enhanced Brutal'): {'primitive': 'Surge', 'rated': False, 'book_version': '3.6.1', 'params': {'upgrades': 'Brutal', 'over_in': 0}},
    ('aof', 'shadow_stalkers', 'Enhanced Shrouded'): {'primitive': 'Ranged Shrouding', 'rated': False, 'book_version': '3.6.1', 'params': {'range_penalty_in': 4, 'floor_in': 6, 'melee_move_penalty_in': 2, 'melee_floor_in': 6}},
    ('aof', 'sky_city_dwarves', 'Brutal'): {'primitive': 'Surge', 'rated': False, 'book_version': '3.6.1', 'params': {'bonus_hits_per_six': 1, 'closest': True}},
    ('aof', 'sky_city_dwarves', 'Brutal Gunner'): {'primitive': 'Surge', 'rated': False, 'book_version': '3.6.1', 'params': {'bonus_hits_per_six': 1, 'shooting_only': True, 'closest': True}},
    ('aof', 'sky_city_dwarves', 'Enhanced Brutal Gunner'): {'primitive': 'Surge', 'rated': False, 'book_version': '3.6.1', 'params': {'upgrades': 'Brutal Gunner', 'over_in': 0}},
    ('aof', 'war_disciples', 'Enhanced Violent'): {'primitive': 'Shred', 'rated': False, 'book_version': '3.6.1', 'params': {'upgrades': 'Violent', 'extra_wound_per_save_one': 1, 'save_fail_max': 2}},
    ('aof', 'wood_elves', 'Enhanced Shrouded'): {'primitive': 'Ranged Shrouding', 'rated': False, 'book_version': '3.6.1', 'params': {'range_penalty_in': 4, 'floor_in': 6, 'melee_move_penalty_in': 2, 'melee_floor_in': 6}},
    ('gf', 'alien_hives', 'Enhanced Valiant'): {'primitive': 'Banner', 'rated': False, 'book_version': '3.6.1', 'params': {'morale_bonus': 1, 'trigger': 'combat'}},
    ('gf', 'blessed_sisters', 'Enhanced Brutal'): {'primitive': 'Surge', 'rated': False, 'book_version': '3.6.1', 'params': {'upgrades': 'Brutal', 'over_in': 0}},
    ('gf', 'change_disciples', 'Enhanced Screened'): {'primitive': 'Stealth', 'rated': False, 'book_version': '3.6.1', 'params': {'hit_penalty': 1, 'applies_charged': True, 'upgrades': 'Screened'}},
    ('gf', 'daemons_of_change', 'Enhanced Screened'): {'primitive': 'Stealth', 'rated': False, 'book_version': '3.6.1', 'params': {'hit_penalty': 1, 'applies_charged': True, 'upgrades': 'Screened'}},
    ('gf', 'daemons_of_war', 'Enhanced Violent'): {'primitive': 'Shred', 'rated': False, 'book_version': '3.6.1', 'params': {'upgrades': 'Violent', 'extra_wound_per_save_one': 1, 'save_fail_max': 2}},
    ('gf', 'dao_union', 'Brutal'): {'primitive': 'Surge', 'rated': False, 'book_version': '3.6.1', 'params': {'bonus_hits_per_six': 1, 'closest': True}},
    ('gf', 'dao_union', 'Brutal Gunner'): {'primitive': 'Surge', 'rated': False, 'book_version': '3.6.1', 'params': {'bonus_hits_per_six': 1, 'shooting_only': True, 'closest': True}},
    ('gf', 'dao_union', 'Enhanced Brutal Gunner'): {'primitive': 'Surge', 'rated': False, 'book_version': '3.6.1', 'params': {'upgrades': 'Brutal Gunner', 'over_in': 0}},
    ('gf', 'dark_brothers', 'Enhanced Shrouded'): {'primitive': 'Ranged Shrouding', 'rated': False, 'book_version': '3.6.1', 'params': {'range_penalty_in': 4, 'floor_in': 6, 'melee_move_penalty_in': 2, 'melee_floor_in': 6}},
    ('gf', 'dark_prime_brothers', 'Enhanced Shrouded'): {'primitive': 'Ranged Shrouding', 'rated': False, 'book_version': '3.6.1', 'params': {'range_penalty_in': 4, 'floor_in': 6, 'melee_move_penalty_in': 2, 'melee_floor_in': 6}},
    ('gf', 'havoc_brothers', 'Enhanced Piercing Warrior'): {'primitive': 'Piercing Hunter', 'rated': False, 'book_version': '3.6.1', 'params': {'ap_bonus': 1, 'always': True, 'upgrades': 'Piercing Warrior'}},
    ('gf', 'human_defense_force', 'Enhanced Valiant'): {'primitive': 'Banner', 'rated': False, 'book_version': '3.6.1', 'params': {'morale_bonus': 1, 'trigger': 'combat'}},
    ('gf', 'infected_colonies', 'Enhanced Violent'): {'primitive': 'Shred', 'rated': False, 'book_version': '3.6.1', 'params': {'upgrades': 'Violent', 'extra_wound_per_save_one': 1, 'save_fail_max': 2}},
    ('gf', 'knight_brothers', 'Enhanced Warding'): {'primitive': 'Regeneration', 'rated': False, 'book_version': '3.6.1', 'params': {'ignore_target': 6, 'ignore_target_spell': 4, 'ignore_target_spell_v36': 2, 'all_models': True, 'no_gate_v36': True}},
    ('gf', 'knight_prime_brothers', 'Enhanced Warding'): {'primitive': 'Regeneration', 'rated': False, 'book_version': '3.6.1', 'params': {'ignore_target': 6, 'ignore_target_spell': 4, 'ignore_target_spell_v36': 2, 'all_models': True, 'no_gate_v36': True}},
    ('gf', 'machine_cults', 'Enhanced Screened'): {'primitive': 'Stealth', 'rated': False, 'book_version': '3.6.1', 'params': {'hit_penalty': 1, 'applies_charged': True, 'upgrades': 'Screened'}},
    ('gf', 'orc_marauders', 'Enhanced Brutal'): {'primitive': 'Surge', 'rated': False, 'book_version': '3.6.1', 'params': {'upgrades': 'Brutal', 'over_in': 0}},
    ('gf', 'titan_lords_change_disciples', 'Enhanced Screened'): {'primitive': 'Stealth', 'rated': False, 'book_version': '3.6.1', 'params': {'hit_penalty': 1, 'applies_charged': True, 'upgrades': 'Screened'}},
    ('gf', 'titan_lords_war_disciples', 'Enhanced Violent'): {'primitive': 'Shred', 'rated': False, 'book_version': '3.6.1', 'params': {'upgrades': 'Violent', 'extra_wound_per_save_one': 1, 'save_fail_max': 2}},
    ('gf', 'voidspace_stalkers', 'Enhanced Shrouded'): {'primitive': 'Ranged Shrouding', 'rated': False, 'book_version': '3.6.1', 'params': {'range_penalty_in': 4, 'floor_in': 6, 'melee_move_penalty_in': 2, 'melee_floor_in': 6}},
    ('gf', 'voidspace_stalkers', 'Shrouded'): {'primitive': 'Ranged Shrouding', 'rated': False, 'book_version': '3.6.1', 'params': {'range_penalty_in': 4, 'floor_in': 6, 'melee_move_penalty_in': 2, 'melee_floor_in': 6, 'unmoved': True}},
    ('gf', 'war_disciples', 'Enhanced Violent'): {'primitive': 'Shred', 'rated': False, 'book_version': '3.6.1', 'params': {'upgrades': 'Violent', 'extra_wound_per_save_one': 1, 'save_fail_max': 2}},
    ('gf', 'watch_brothers', 'Enhanced Versatile Warrior'): {'primitive': 'Versatile Attack', 'rated': False, 'book_version': '3.6.1', 'params': {'ap_bonus': 1, 'hit_bonus': 1, 'pick_one': True, 'no_gate_v36': True, 'upgrades': 'Versatile Warrior'}},
    ('gf', 'watch_prime_brothers', 'Enhanced Versatile Warrior'): {'primitive': 'Versatile Attack', 'rated': False, 'book_version': '3.6.1', 'params': {'ap_bonus': 1, 'hit_bonus': 1, 'pick_one': True, 'no_gate_v36': True, 'upgrades': 'Versatile Warrior'}},
}


def _load(system):
    with open(os.path.join(ROOT, "rules_mechanics_%s.json" % system), encoding="utf-8") as fh:
        return json.load(fh)


def test_every_edition_361_new_row_is_in_its_committed_map():
    assert len(EDITION_361_NEW_ROWS) == 44
    for (system, faction, name), entry in EDITION_361_NEW_ROWS.items():
        m = _load(system)
        section = m["common"] if faction == "common" else m["factions"][faction]
        assert name in section, (system, faction, name)
        actual = section[name]
        expected = dict(entry, params=dict(entry["params"]), since_epoch=EDITION_361_EPOCH)
        assert {key: actual.get(key) for key in expected} == expected, (system, faction, name)
        assert set(actual) - {"next"} == set(expected), (system, faction, name)


def test_every_skirmish_sibling_row_is_in_its_committed_map():
    assert len(SKIRMISH_SIBLING_ROWS) == 7
    for (system, faction, name), params in SKIRMISH_SIBLING_ROWS.items():
        m = _load(system)
        section = m["common"] if faction == "common" else m["factions"][faction]
        assert section.get(name) == dict(_SKIRMISH_SIBLING_ROW, params=params), (system, faction, name)
