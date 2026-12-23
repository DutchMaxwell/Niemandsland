"""Epoch 199 condition-fix gate for GF and AoF: names and numbers only, 198 vs 199."""
from __future__ import annotations

import json
from pathlib import Path

REPO = Path(__file__).resolve().parents[1]
NEW = 199
OLD = 198


def _maps():
    return {s: json.loads((REPO / "assets" / "solo" / f"rules_mechanics_{s}.json").read_text())
            for s in ("gf", "aof")}


def _row(maps, system, faction, name):
    if faction == "common":
        return maps[system]["common"][name]
    return maps[system]["factions"][faction][name]


def _effective(entry, epoch):
    cur = entry
    while isinstance(cur.get("next"), dict) and cur["next"]["since_epoch"] <= epoch:
        cur = cur["next"]
    return cur


def _has_since(entry, epoch):
    cur = entry
    while isinstance(cur, dict):
        if cur.get("since_epoch") == epoch:
            return True
        cur = cur.get("next")
    return False


# (system, faction, name, old_params, new_primitive, new_params)
CHANGED = [
    ("gf", "high_elf_fleets", "Enhanced Highborn",
     {"advance_mod": 4, "rush_mod": 4, "upgrades": "Highborn"}, "Royal Legion",
     {"range_bonus_in": 8, "charge_mod": 2, "upgrades": "Highborn"}),
    ("aof", "high_elves", "Enhanced Highborn",
     {"advance_mod": 4, "rush_mod": 4, "upgrades": "Highborn"}, "Royal Legion",
     {"range_bonus_in": 8, "charge_mod": 2, "upgrades": "Highborn"}),
    ("gf", "lust_disciples", "Enhanced Lustbound",
     {"range_bonus_in": 8, "charge_mod": 4, "upgrades": "Lustbound"}, "Quick",
     {"advance_mod": 1, "rush_mod": 2, "upgrades": "Lustbound"}),
    ("gf", "titan_lords_lust_disciples", "Enhanced Lustbound",
     {"range_bonus_in": 8, "charge_mod": 4, "upgrades": "Lustbound"}, "Quick",
     {"advance_mod": 1, "rush_mod": 2, "upgrades": "Lustbound"}),
    ("gf", "daemons_of_lust", "Enhanced Lustbound",
     {"range_bonus_in": 8, "charge_mod": 4, "upgrades": "Lustbound"}, "Quick",
     {"advance_mod": 1, "rush_mod": 2, "upgrades": "Lustbound"}),
    ("aof", "giant_tribes_lust_disciples", "Enhanced Lustbound",
     {"range_bonus_in": 8, "charge_mod": 4, "upgrades": "Lustbound"}, "Quick",
     {"advance_mod": 1, "rush_mod": 2, "upgrades": "Lustbound"}),
    ("aof", "lust_disciples", "Enhanced Lustbound",
     {"range_bonus_in": 8, "charge_mod": 4, "upgrades": "Lustbound"}, "Quick",
     {"advance_mod": 1, "rush_mod": 2, "upgrades": "Lustbound"}),
    ("aof", "daemons_of_lust", "Enhanced Lustbound",
     {"range_bonus_in": 8, "charge_mod": 4, "upgrades": "Lustbound"}, "Quick",
     {"advance_mod": 1, "rush_mod": 2, "upgrades": "Lustbound"}),
    ("gf", "ratmen_clans", "Enhanced Scurry",
     {"advance_mod": 4, "rush_mod": 4, "upgrades": "Scurry"}, "Fast",
     {"advance_mod": 1, "rush_mod": 2, "upgrades": "Scurry"}),
    ("aof", "ratmen", "Enhanced Scurry",
     {"advance_mod": 4, "rush_mod": 4, "upgrades": "Scurry"}, "Fast",
     {"advance_mod": 1, "rush_mod": 2, "upgrades": "Scurry"}),
    ("aof", "mummified_undead", "Enhanced Royal Legion",
     {"range_bonus_in": 4, "charge_mod": 2}, "Royal Legion",
     {"range_bonus_in": 8, "charge_mod": 2, "upgrades": "Royal Legion"}),
    ("aof", "mummified_undead", "Enhanced Royal Legion Aura",
     {"range_bonus_in": 4, "charge_mod": 2}, "Royal Legion",
     {"range_bonus_in": 8, "charge_mod": 2, "upgrades": "Royal Legion"}),
]

UNTOUCHED = [
    ("gf", "high_elf_fleets", "Highborn"),
    ("aof", "high_elves", "Highborn"),
    ("gf", "lust_disciples", "Lustbound"),
    ("gf", "titan_lords_lust_disciples", "Lustbound"),
    ("gf", "daemons_of_lust", "Lustbound"),
    ("aof", "giant_tribes_lust_disciples", "Lustbound"),
    ("aof", "lust_disciples", "Lustbound"),
    ("aof", "daemons_of_lust", "Lustbound"),
    ("gf", "ratmen_clans", "Scurry"),
    ("aof", "ratmen", "Scurry"),
    ("aof", "mummified_undead", "Royal Legion"),
]


def test_changed_rows_are_old_at_198_and_new_at_199():
    maps = _maps()
    for system, faction, name, old_params, new_prim, new_params in CHANGED:
        entry = _row(maps, system, faction, name)
        old = _effective(entry, OLD)
        new = _effective(entry, NEW)
        assert old["params"] == old_params, (system, faction, name, "198", old["params"])
        assert new["primitive"] == new_prim, (system, faction, name, "199 primitive", new.get("primitive"))
        assert new["params"] == new_params, (system, faction, name, "199", new["params"])
        assert _has_since(entry, NEW), (system, faction, name, "missing since 199")


def test_untouched_base_and_common_rows_stay_put():
    maps = _maps()
    for system, faction, name in UNTOUCHED:
        entry = _row(maps, system, faction, name)
        assert not _has_since(entry, NEW), (system, faction, name, "must stay untouched")
        assert _effective(entry, OLD)["params"] == _effective(entry, NEW)["params"]
    for system in ("gf", "aof"):
        transport = _row(maps, system, "common", "Transport")
        assert not _has_since(transport, NEW), (system, "Transport must stay untouched")
