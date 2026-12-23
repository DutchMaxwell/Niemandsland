"""Epoch 199 condition-fix gate: names and numbers only, 198 vs 199."""
from __future__ import annotations

import json
from pathlib import Path

REPO = Path(__file__).resolve().parents[1]
NEW = 199
OLD = 198


def _maps():
    return {s: json.loads((REPO / "assets" / "solo" / f"rules_mechanics_{s}.json").read_text())
            for s in ("gff", "aofs")}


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
    ("gff", "high_elf_fleets", "Highborn",
     {"advance_mod": 2, "rush_mod": 2}, "Royal Legion", {"range_bonus_in": 4, "charge_mod": 2}),
    ("gff", "high_elf_fleets", "Enhanced Highborn",
     {"advance_mod": 4, "rush_mod": 4, "upgrades": "Highborn"}, "Royal Legion",
     {"range_bonus_in": 8, "charge_mod": 2, "upgrades": "Highborn"}),
    ("aofs", "high_elves", "Highborn",
     {"advance_mod": 2, "rush_mod": 2}, "Royal Legion", {"range_bonus_in": 4, "charge_mod": 2}),
    ("aofs", "high_elves", "Enhanced Highborn",
     {"advance_mod": 4, "rush_mod": 4, "upgrades": "Highborn"}, "Royal Legion",
     {"range_bonus_in": 8, "charge_mod": 2, "upgrades": "Highborn"}),
    ("gff", "lust_disciples", "Lustbound",
     {"range_bonus_in": 4, "charge_mod": 2}, "Quick", {"advance_mod": 1, "rush_mod": 2}),
    ("gff", "wormhole_daemons_of_lust", "Lustbound",
     {"range_bonus_in": 4, "charge_mod": 2}, "Quick", {"advance_mod": 1, "rush_mod": 2}),
    ("aofs", "lust_disciples", "Lustbound",
     {"range_bonus_in": 4, "charge_mod": 2}, "Quick", {"advance_mod": 1, "rush_mod": 2}),
    ("aofs", "rift_daemons_of_lust", "Lustbound",
     {"range_bonus_in": 4, "charge_mod": 2}, "Quick", {"advance_mod": 1, "rush_mod": 2}),
    ("gff", "lust_disciples", "Enhanced Lustbound",
     {"range_bonus_in": 8, "charge_mod": 4, "upgrades": "Lustbound"}, "Quick",
     {"advance_mod": 1, "rush_mod": 2, "upgrades": "Lustbound"}),
    ("gff", "wormhole_daemons_of_lust", "Enhanced Lustbound",
     {"range_bonus_in": 8, "charge_mod": 4, "upgrades": "Lustbound"}, "Quick",
     {"advance_mod": 1, "rush_mod": 2, "upgrades": "Lustbound"}),
    ("aofs", "lust_disciples", "Enhanced Lustbound",
     {"range_bonus_in": 8, "charge_mod": 4, "upgrades": "Lustbound"}, "Quick",
     {"advance_mod": 1, "rush_mod": 2, "upgrades": "Lustbound"}),
    ("aofs", "rift_daemons_of_lust", "Enhanced Lustbound",
     {"range_bonus_in": 8, "charge_mod": 4, "upgrades": "Lustbound"}, "Quick",
     {"advance_mod": 1, "rush_mod": 2, "upgrades": "Lustbound"}),
    ("gff", "ratmen_clans", "Scurry",
     {"advance_mod": 2, "rush_mod": 2}, "Quick", {"advance_mod": 1, "rush_mod": 2}),
    ("aofs", "ratmen", "Scurry",
     {"advance_mod": 2, "rush_mod": 2}, "Quick", {"advance_mod": 1, "rush_mod": 2}),
    ("gff", "ratmen_clans", "Enhanced Scurry",
     {"advance_mod": 4, "rush_mod": 4, "upgrades": "Scurry"}, "Fast",
     {"advance_mod": 1, "rush_mod": 2, "upgrades": "Scurry"}),
    ("aofs", "ratmen", "Enhanced Scurry",
     {"advance_mod": 4, "rush_mod": 4, "upgrades": "Scurry"}, "Fast",
     {"advance_mod": 1, "rush_mod": 2, "upgrades": "Scurry"}),
    ("aofs", "mummified_undead", "Enhanced Royal Legion",
     {"range_bonus_in": 4, "charge_mod": 2}, "Royal Legion",
     {"range_bonus_in": 8, "charge_mod": 2, "upgrades": "Royal Legion"}),
    ("aofs", "mummified_undead", "Enhanced Royal Legion Aura",
     {"range_bonus_in": 4, "charge_mod": 2, "aura_expand": True, "max_picks": 3, "lost_if_bearer_killed": True},
     "Aura Channel", {"grants": "Enhanced Royal Legion", "aura_expand": True, "max_picks": 3,
                      "lost_if_bearer_killed": True}),
    ("gff", "custodian_brothers", "Guardian",
     {"incoming_ap_reduction": 1, "over_in": 9}, "Fortified", {"incoming_ap_reduction": 1}),
    ("gff", "prime_brothers", "Primeborn",
     {"incoming_ap_reduction": 1, "over_in": 9}, "Fortified", {"incoming_ap_reduction": 1}),
    ("aofs", "ossified_undead", "Ossified",
     {"incoming_ap_reduction": 1, "over_in": 9}, "Fortified", {"incoming_ap_reduction": 1}),
    ("aofs", "eternal_wardens", "Warden",
     {"incoming_ap_reduction": 1, "over_in": 9}, "Fortified", {"incoming_ap_reduction": 1}),
    ("gff", "jackals", "Shatter",
     {"ap_bonus": 2, "condition": "vs_tough_ge", "threshold": 3}, "Shatter", {"on6_ap": 3}),
    ("aofs", "outskirt_raiders", "Shatter",
     {"ap_bonus": 2, "condition": "vs_tough_ge", "threshold": 3}, "Shatter", {"on6_ap": 3}),
    ("aofs", "hired_guards", "Disintegrate",
     {"ap_bonus": 2, "condition": "vs_armor", "threshold": 3, "bypass_regen": True}, "Disintegrate",
     {"ap_bonus": 2, "condition": "vs_tough_ge", "threshold": 9, "bypass_regen": True}),
]

MAX_TARGETS = [
    ("gff", "psycho_cults", "Bane Mark", 1, 3),
    ("gff", "security_forces", "Surge Mark", 1, 3),
    ("gff", "worker_unions", "Slayer Mark", 4, 3),
    ("gff", "human_defense_force", "Morale Debuff", 4, 3),
    ("gff", "shortling_federations", "Morale Debuff", 4, 3),
    ("gff", "goblin_reclaimers", "Dangerous Terrain Debuff", 4, 3),
    ("gff", "badland_nomads", "Defense Debuff", 4, 3),
    ("gff", "human_defense_force", "Entrenched Buff", 4, 3),
    ("gff", "human_defense_force", "No Retreat Buff", 4, 3),
    ("gff", "human_defense_force", "Rapid Advance Buff", 4, 3),
    ("gff", "berserker_clans", "Piercing Fighting Mark", 4, 3),
    ("gff", "alien_hives", "Precision Debuff", 4, 3),
    ("gff", "shadow_leagues", "Precision Debuff", 4, 3),
    ("gff", "city_runners", "Rapid Charge Mark", 4, 3),
    ("gff", "mega_corps", "Increased Shooting Range Mark", 4, 3),
    ("aofs", "trade_federations", "Dangerous Terrain Debuff", 4, 3),
    ("aofs", "outskirt_raiders", "Defense Debuff", 4, 3),
    ("aofs", "ratmen", "Defense Debuff", 4, 3),
    ("aofs", "human_empire", "Furious Buff", 4, 3),
    ("aofs", "human_empire", "Rapid Rush Buff", 4, 3),
    ("aofs", "furious_tribes", "Piercing Shooting Mark", 4, 3),
    ("aofs", "brute_clans", "Precision Debuff", 4, 3),
    ("aofs", "kingdom_of_angels", "Precision Debuff", 4, 3),
    ("aofs", "hired_guards", "Quick Shot Mark", 4, 3),
    ("aofs", "hidden_syndicates", "Slayer Mark", 4, 3),
    ("aofs", "orcs", "Speed Debuff", 4, 1),
    ("aofs", "wood_elves", "Speed Debuff", 4, 1),
    ("aofs", "merchant_unions", "Relentless Mark", 1, 3),
    ("aofs", "crazed_zealots", "Unpredictable Fighter Mark", 1, 3),
]

UNTOUCHED = [
    ("aofs", "high_elves", "Precision Debuff"),
    ("aofs", "outskirt_raiders", "Ranged Slayer"),
    ("gff", "blood_prime_brothers", "Shatter"),
    ("gff", "dark_prime_brothers", "Shatter"),
    ("gff", "knight_prime_brothers", "Shatter"),
    ("gff", "lust_disciples", "Shatter"),
    ("gff", "mega_corps", "Shatter"),
    ("gff", "prime_brothers", "Shatter"),
    ("gff", "watch_prime_brothers", "Shatter"),
    ("gff", "wolf_prime_brothers", "Shatter"),
    ("gff", "wormhole_daemons_of_lust", "Shatter"),
    ("aofs", "lust_disciples", "Shatter"),
    ("aofs", "rift_daemons_of_lust", "Shatter"),
    ("aofs", "sky_city_dwarves", "Shatter"),
    ("gff", "blessed_sisters", "Disintegrate"),
    ("gff", "dao_union", "Disintegrate"),
    ("gff", "elven_jesters", "Disintegrate"),
    ("gff", "psycho_cults", "Disintegrate"),
    ("gff", "saurian_starhost", "Disintegrate"),
    ("gff", "shadow_leagues", "Disintegrate"),
    ("gff", "soul_snatcher_cults", "Disintegrate"),
    ("aofs", "crazed_zealots", "Disintegrate"),
    ("aofs", "duchies_of_vinci", "Disintegrate"),
    ("aofs", "ghostly_undead", "Disintegrate"),
    ("aofs", "havoc_dwarves", "Disintegrate"),
    ("aofs", "hidden_syndicates", "Disintegrate"),
    ("aofs", "merchant_unions", "Disintegrate"),
    ("aofs", "saurians", "Disintegrate"),
    ("aofs", "shadow_stalkers", "Disintegrate"),
    ("aofs", "trade_federations", "Disintegrate"),
    ("aofs", "vampiric_undead", "Disintegrate"),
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


def test_max_targets_rows_read_the_book_counts():
    maps = _maps()
    for system, faction, name, old_count, new_count in MAX_TARGETS:
        entry = _row(maps, system, faction, name)
        old = _effective(entry, OLD)["params"]
        new = _effective(entry, NEW)["params"]
        assert old.get("max_targets", 1) == old_count, (system, faction, name, "198", old.get("max_targets", 1))
        assert new.get("max_targets", 1) == new_count, (system, faction, name, "199", new.get("max_targets", 1))
        assert _has_since(entry, NEW), (system, faction, name, "missing since 199")


def test_slayer_family_reads_tough_nine_at_199():
    maps = _maps()
    for system in ("gff", "aofs"):
        for faction, section in maps[system]["factions"].items():
            for name in ("Melee Slayer", "Ranged Slayer", "Slayer"):
                if name not in section:
                    continue
                if (system, faction, name) == ("aofs", "outskirt_raiders", "Ranged Slayer"):
                    continue
                new = _effective(section[name], NEW)["params"]
                assert new.get("threshold") == 9, (system, faction, name, new)


def test_shrouding_auras_match_the_lent_rule_at_199():
    maps = _maps()
    for system in ("gff", "aofs"):
        for faction, section in maps[system]["factions"].items():
            for name in ("Melee Shrouding Aura", "Ranged Shrouding Aura"):
                if name not in section:
                    continue
                old = _effective(section[name], OLD)["params"]
                new = _effective(section[name], NEW)["params"]
                assert old["floor_in"] == 6
                assert new["floor_in"] == 6
                assert new["unmoved"] is True
                assert new["aura_expand"] is True
                assert new["max_picks"] == 3
                assert new["lost_if_bearer_killed"] is True
                if name.startswith("Melee"):
                    assert old["move_penalty_in"] == 3
                    assert new["move_penalty_in"] == 2.0
                else:
                    assert old["range_penalty_in"] == 6
                    assert new["range_penalty_in"] == 4.0


def test_aircraft_and_ravage_aura_are_fixed_at_199():
    maps = _maps()
    for system in ("gff", "aofs"):
        entry = _row(maps, system, "common", "Aircraft")
        assert _effective(entry, OLD)["params"].get("target_hit_penalty", 0) == 0
        assert _effective(entry, NEW)["params"].get("target_hit_penalty") == 1
    entry = _row(maps, "aofs", "orcs", "Ravage Aura")
    assert _effective(entry, OLD)["params"]["grants"] == "Ravage"
    assert _effective(entry, NEW)["params"]["grants"] == "Ravage(+1)"


def test_untouched_and_common_rows_stay_put():
    maps = _maps()
    for system, faction, name in UNTOUCHED:
        entry = _row(maps, system, faction, name)
        assert not _has_since(entry, NEW), (system, faction, name, "must stay untouched")
        assert _effective(entry, OLD)["params"] == _effective(entry, NEW)["params"]
    for system in ("gff", "aofs"):
        transport = _row(maps, system, "common", "Transport")
        assert not _has_since(transport, NEW), (system, "Transport must stay untouched")
    for system, faction, name in [("gff", "human_defense_force", "Hold the Line"),
                                  ("gff", "alien_hives", "Hive Bond"),
                                  ("aofs", "human_empire", "Hold the Line")]:
        entry = _row(maps, system, faction, name)
        assert not _has_since(entry, NEW), (system, faction, name)
        assert entry["params"] == {"morale_bonus": 1, "scope": "unit"}
