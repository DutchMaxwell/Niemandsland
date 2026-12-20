"""Committed mechanics-map pins for the pending spin-off rows (PENDING_SPINOFF_ROWS / SPINOFF_ENHANCED,
EPOCH_176_SPINOFF_ROWS).

The gff / aofs maps carry these rows and 3.6.1 editions from the pending epoch; each copies the latest edition of its
named source row (and its Enhanced twin) from the committed maps.
"""
import json
import os

ROOT = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "assets", "solo")
PENDING_SPINOFF_EPOCH = 176
SKIRMISH_PICK = {"aura_expand": True, "max_picks": 3, "lost_if_bearer_killed": True}
SPINOFF_RUNNER = {"advance_mod": 1, "rush_mod": 2}

PENDING_SPINOFF_ROWS = {
    ("gff", "shadow_leagues", "Purge"): ("gff", "blessed_sisters", "Purge"),
    ("gff", "mega_corps", "Decimate"): ("gff", "infected_colonies", "Decimate"),
    ("gff", "worker_unions", "Demolish"): ("gff", "machine_cults", "Demolish"),
    ("gff", "security_forces", "Smash"): ("gff", "battle_brothers", "Smash"),
    ("gff", "mercenaries", "Piercing Charge Aura"): ("gff", "ratmen_clans", "Piercing Charge Aura"),
    ("gff", "worker_unions", "Grounded Defense Aura"): ("gff", "soul_snatcher_cults", "Grounded Defense Aura"),
    ("gff", "worker_unions", "Grounded Defense"): ("gff", "soul_snatcher_cults", "Grounded Defense"),
    ("aofs", "trade_federations", "Fragment"): ("aof", "ogres", "Fragment"),
    ("aofs", "hidden_syndicates", "Demolish"): ("aofs", "dragon_empire", "Demolish"),
    ("aofs", "merchant_unions", "Smash"): ("aofs", "eternal_wardens", "Smash"),
    ("aofs", "shortling_alliances", "Obliterate"): ("aofs", "chivalrous_kingdoms", "Obliterate"),
    ("aofs", "treasure_hunters", "Bravery Aura"): ("aofs", "ogres", "Bravery Aura"),
    ("aofs", "trade_federations", "Counter in Melee Aura"): ("aofs", "ratmen", "Counter in Melee Aura"),
    ("aofs", "merchant_unions", "Grounded Defense Aura"): ("aofs", "volcanic_dwarves", "Grounded Defense Aura"),
    ("aofs", "merchant_unions", "Grounded Defense"): ("aofs", "volcanic_dwarves", "Grounded Defense"),
    ("aofs", "mercenaries", "Piercing Charge Aura"): ("aofs", "beastmen", "Piercing Charge Aura"),
    ("aofs", "human_empire", "Versatile Warrior Aura"): ("aofs", "saurians", "Versatile Warrior Aura"),
    ("aofs", "hidden_syndicates", "Grounded Evasion"): ("gff", "machine_cults", "Grounded Evasion"),
}
for _s, _src, _factions in (("gff", "blessed_sisters", ("mercenaries", "worker_unions")),
                            ("aofs", "kingdom_of_angels", ("hired_guards", "mercenaries", "trade_federations"))):
    for _f in _factions:
        for _n in ("Piercing Marksman Aura", "Piercing Marksman"):
            PENDING_SPINOFF_ROWS[(_s, _f, _n)] = (_s, _src, _n)

SPINOFF_ENHANCED = {
    ("gff", "badland_nomads", "Badlands Hunter"): ("gf", "infected_colonies", "Infected", {}),
    ("gff", "security_forces", "Ballistic Vest"): ("gf", "custodian_brothers", "Guardian", {}),
    ("gff", "berserker_clans", "Berserker"): ("gf", "blessed_sisters", "Devout", {}),
    ("gff", "mega_corps", "Cyber-Eyes"): ("gf", "dao_union", "Targeting Visor", {}),
    ("gff", "psycho_cults", "Psychotic"): ("gf", "blood_brothers", "Bloodborn", {}),
    ("gff", "city_runners", "Runner"): ("gf", "ratmen_clans", "Scurry", SPINOFF_RUNNER),
    ("gff", "shortling_federations", "Safety Gear"): ("gf", "dwarf_guilds", "Sturdy", {}),
    ("gff", "shadow_leagues", "Shadow Operative"): ("gf", "dark_brothers", "Shrouded", {}),
    ("aofs", "crazed_zealots", "Crazed"): ("aof", "dragon_empire", "Royal Warrior", {}),
    ("aofs", "trade_federations", "Exotic Gear"): ("aof", "duchies_of_vinci", "Versatile Warrior", {}),
    ("aofs", "hidden_syndicates", "Gloom-Mist"): ("aof", "change_disciples", "Changebound", {}),
    ("aofs", "hired_guards", "Guardian"): ("aof", "eternal_wardens", "Warden", {}),
    ("aofs", "outskirt_raiders", "Raider"): ("aof", "beastmen", "Bestial", {"over_in": 0}),
    ("aofs", "treasure_hunters", "Runner"): ("aof", "ratmen", "Scurry", SPINOFF_RUNNER),
    ("aofs", "furious_tribes", "Savage"): ("aof", "orcs", "Ferocious", {}),
    ("aofs", "shortling_alliances", "Tenacious"): ("aof", "dwarves", "Sturdy", {}),
}


def _load(system):
    with open(os.path.join(ROOT, "rules_mechanics_%s.json" % system), encoding="utf-8") as fh:
        return json.load(fh)


def _latest_edition(entry):
    cur = entry
    while isinstance(cur.get("next"), dict):
        cur = cur["next"]
    return {"primitive": cur["primitive"], "rated": entry.get("rated", False), "book_version": "3.6.1",
            "params": dict(cur.get("params") or {})}


def _source(maps, system, faction, name):
    m = maps[system]
    return m["factions"].get(faction, {}).get(name) or m["common"][name]


def test_every_pending_spinoff_row_is_in_its_committed_map():
    assert len(PENDING_SPINOFF_ROWS) == 28
    maps = {s: _load(s) for s in ("gf", "aof", "gff", "aofs")}
    for (system, faction, name), src in PENDING_SPINOFF_ROWS.items():
        expected = dict(_latest_edition(_source(maps, *src)), since_epoch=PENDING_SPINOFF_EPOCH)
        assert maps[system]["factions"][faction][name] == expected, (system, faction, name)


def test_every_enhanced_spinoff_row_is_in_its_committed_map():
    assert len(SPINOFF_ENHANCED) == 16
    maps = {s: _load(s) for s in ("gf", "aof", "gff", "aofs")}
    for (system, faction, base), (ts, tf, twin, overlay) in SPINOFF_ENHANCED.items():
        section = maps[system]["factions"][faction]
        edition = _latest_edition(_source(maps, ts, tf, twin))
        assert section[base]["next"] == {"since_epoch": PENDING_SPINOFF_EPOCH, "primitive": edition["primitive"],
                                         "book_version": "3.6.1", "params": edition["params"]}, (faction, base)
        enhanced = _latest_edition(_source(maps, ts, tf, "Enhanced " + twin))
        if "upgrades" in enhanced["params"]:
            enhanced["params"]["upgrades"] = base
        enhanced["params"].update(overlay)
        assert section["Enhanced " + base] == dict(enhanced, since_epoch=PENDING_SPINOFF_EPOCH), (faction, base)
        aura = {"primitive": "Aura Channel", "rated": False, "book_version": "3.6.1",
                "params": dict(SKIRMISH_PICK, grants="Enhanced " + base), "since_epoch": PENDING_SPINOFF_EPOCH}
        assert section["Enhanced %s Aura" % base] == aura, (faction, base)


def test_every_enhanced_base_reads_3_6_1_from_the_pending_epoch():
    for (system, faction, base) in SPINOFF_ENHANCED:
        section = _load(system)["factions"][faction]
        assert section[base]["next"]["since_epoch"] == PENDING_SPINOFF_EPOCH, (faction, base)
        enhanced = section["Enhanced " + base]
        assert enhanced["since_epoch"] == PENDING_SPINOFF_EPOCH, (faction, base)
        assert enhanced["params"].get("upgrades", base) == base, (faction, base)  # a whole-form twin (AP(-2)) has none
        aura = section["Enhanced %s Aura" % base]["params"]
        assert aura["grants"] == "Enhanced " + base and aura["max_picks"] == 3, (faction, base)
