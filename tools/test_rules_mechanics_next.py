"""Committed mechanics-map pins for later editions (`next`), pending new rows and the skirmish 3.6.1 sibling edition."""
import json
import os
import re
import sys

import pytest

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from test_rules_mechanics_hygiene import committed_rows, digest_rows  # noqa: E402

ROOT = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "assets", "solo")
PENDING_SPINOFF_EPOCH, SKIRMISH_TEXT_EPOCH, SPINOFF_361_EPOCH, AOFR_361_EPOCH = 176, 112, 174, 216
AOFR_DEFENSE_ALIAS_EPOCH = 219  # acts.rs PENDING_EPOCH_AOFR_DEFENSE_ALIAS
AOFR_INFILTRATE_EDGE_EPOCH = 220  # acts.rs PENDING_EPOCH_AOFR_INFILTRATE_EDGE
SPINOFF_361_SIBLINGS = {"gff": "gf", "aofs": "aof"}
EDITION_361_NAMES = {
    "gf": set("Brutal|Changebound|Darkborn|Devout|Enhanced Darkborn|Enhanced Hive Bond|Enhanced Hold the Line|Enhanced Shadowborn|Enhanced Targeting Visor|Ferocious|Fragment|Havocbound|Immobile|Infected|Knightborn|Machine-Fog|Melee Shrouding|Obliterate|Piercing Warrior|Ranged Shrouding|Reap|Screened|Shadowborn|Shrouded|Targeting Visor|Versatile Warrior|Violent|Warbound|Warding|Watchborn".split("|")),
    "aof": set("Angelic Blessing|Brutal|Buccaneer|Changebound|Destroyer|Empyrean Spirit|Enhanced Buccaneer|Enhanced Hold the Line|Enhanced Shadowborn|Enhanced Wild Veil|Ferocious|Fragment|Havocbound|Immobile|Lucky|Melee Shrouding|Obliterate|Piercing Warrior|Ranged Shrouding|Reap|Screened|Shadowborn|Shrouded|Versatile Warrior|Vinci Tech|Violent|Warbound|Warding|Wild Veil".split("|")),
}
AOFR_E24_NAMES = set("Angelic Blessing|Changebound|Empyrean Spirit|Enhanced Angelic Blessing|Enhanced Changebound|Enhanced Empyrean Spirit|Enhanced Guarded|Enhanced Hold the Line|Enhanced Screened|Enhanced Shadowborn|Enhanced Shrouded|Enhanced Sturdy|Enhanced Valiant|Enhanced Warding|Enhanced Wild Veil|Guarded|Hold the Line|Imprecise|Melee Shrouding|Precise|Ranged Shrouding|Screened|Shadowborn|Shrouded|Sturdy|Surprise Attack|Valiant|Versatile Defense|Warding|Wild Veil".split("|"))

def test_the_gf_and_aof_rows_read_the_3_6_1_books():
    """Ruling R3 (epoch 110): no gf / aof row is labelled 3.6.0 any more - a 3.6.0 row is 3.6.1, a 3.5.x row keeps its label,
    and a row with a `next` keeps its old label while its `next` says 3.6.1."""
    for system in ("gf", "aof"):
        m = json.load(open(os.path.join(ROOT, "rules_mechanics_%s.json" % system), encoding="utf-8"))
        for section in [m["common"]] + list(m["factions"].values()):
            for name, entry in section.items():
                if "next" in entry:
                    assert entry["next"]["book_version"] == "3.6.1", (system, name)
                else:
                    assert entry["book_version"] != "3.6.0", (system, name)

def test_pending_new_rows_are_pinned():
    rows = committed_rows(where=lambda e: e.get("since_epoch") in (167, 177))
    assert len(rows) == 2 and digest_rows(rows) == "a410fa09969d8d535c0f216b9ee19aeba7df4a055e4645c641f93b38d0364bbb"

def test_skirmish_text_next_rows_are_pinned():
    rows = committed_rows(where=lambda e: False, next_where=lambda e: e.get("since_epoch") == SKIRMISH_TEXT_EPOCH)
    assert len(rows) == 3 and digest_rows(rows) == "e1d28c222db52f18e79c140442b325ae472e807ff544826c9756d933df745397"

def _assets():
    return {s: json.load(open(os.path.join(ROOT, "rules_mechanics_%s.json" % s), encoding="utf-8")) for s in ("gf", "aof", "gff", "aofs", "aofr")}

def _rows(m):
    yield from (("common", n, e) for n, e in m["common"].items())
    for faction, section in m["factions"].items():
        yield from ((faction, n, e) for n, e in section.items())

def test_every_skirmish_row_of_a_3_6_1_name_reads_the_siblings_edition():
    """Firefight / AoF: Skirmish 3.6.1: every gff / aofs row of an EDITION_361_PARAMS name has a 3.6.1 `next`, and each one the spin-off pass added (SPINOFF_361_EPOCH) IS the sibling's 3.6.1 edition: 38 gff rows, 28 aofs rows."""
    maps = _assets()
    stamped = {}
    for sk, sib in SPINOFF_361_SIBLINGS.items():
        count = 0
        for faction, name, entry in _rows(maps[sk]):
            if name not in EDITION_361_NAMES[sib] or not entry.get("primitive"):
                continue
            if entry.get("since_epoch") == PENDING_SPINOFF_EPOCH and entry["book_version"] == "3.6.1":
                continue  # a row the spin-off rows pass added is born as its 3.6.1 edition and needs no `next`
            nxt = entry.get("next")
            assert isinstance(nxt, dict) and nxt["book_version"] == "3.6.1", (sk, faction, name)
            if nxt["since_epoch"] == SPINOFF_361_EPOCH:
                count += 1
        stamped[sk] = count
    assert stamped == {"gff": 38, "aofs": 28}, stamped
    rows = committed_rows(where=lambda e: False, next_where=lambda e: e.get("since_epoch") == SPINOFF_361_EPOCH)
    assert len(rows) == 66 and digest_rows(rows) == "b3866e40e83f7cae4f08a18029dec06dd9f081f0621dc56057f4f9accd1c7b28"

def test_no_mass_battle_row_waits_on_the_spinoff_epoch():
    """The spin-off pass touches gff / aofs only: no gf / aof row or `next` carries SPINOFF_361_EPOCH."""
    maps = _assets()
    for system in ("gf", "aof"):
        for faction, name, entry in _rows(maps[system]):
            assert entry.get("since_epoch") != SPINOFF_361_EPOCH, (system, faction, name)
            assert (entry.get("next") or {}).get("since_epoch") != SPINOFF_361_EPOCH, (system, faction, name)


def _sibling_361_encoding(aof, faction, name):
    """The aof sibling's 3.6.1 encoding of `name`: own faction row (with the Regiments daemon-book alias), else the
    unique sibling encoding across the book and common; two different sibling encodings fail loudly."""
    alias = "daemons_of_" + faction[len("rift_daemons_of_"):] if faction.startswith("rift_daemons_of_") else faction
    def raw(entry):
        src = entry.get("next", entry)
        out = {"primitive": src["primitive"]}
        if "params" in src:
            out["params"] = src["params"]
        return out
    if faction != "common" and name in aof["factions"].get(alias, {}):
        enc = raw(aof["factions"][alias][name])
    else:
        distinct = {}
        for section in aof["factions"].values():
            if name in section:
                enc = raw(section[name])
                distinct[json.dumps(enc, sort_keys=True)] = enc
        if name in aof["common"]:
            enc = raw(aof["common"][name])
            distinct[json.dumps(enc, sort_keys=True)] = enc
        if len(distinct) != 1:
            raise ValueError("%s/%s: %d distinct sibling 3.6.1 encodings" % (faction, name, len(distinct)))
        enc = next(iter(distinct.values()))
    nxt = {"since_epoch": AOFR_361_EPOCH, "primitive": enc["primitive"], "book_version": "3.6.1"}
    if "params" in enc:
        nxt["params"] = enc["params"]
    return nxt


AOFR_E24_SURPRISE_ATTACK = {"primitive": "Infiltrate", "params": {"ap": 1, "arrival_strike": "planned", "counts_as": "Infiltrate", "dice": "X", "first_activation": True, "hits_per_success": 1, "needs_los": True, "range_in": 12, "trigger_target": 2}}
AOFR_E24_ENHANCED_GUARDED = {"primitive": "Shielded", "params": {"defense_bonus": 1, "upgrades": "Guarded"}}


def _e24_361_encoding(aof, faction, name):
    if name == "Surprise Attack":
        enc = AOFR_E24_SURPRISE_ATTACK
    elif name == "Enhanced Guarded":
        enc = AOFR_E24_ENHANCED_GUARDED
    else:
        return _sibling_361_encoding(aof, faction, name)
    nxt = {"since_epoch": AOFR_361_EPOCH, "primitive": enc["primitive"], "book_version": "3.6.1"}
    if "params" in enc:
        nxt["params"] = enc["params"]
    return nxt


def test_aofr_same_text_rows_read_the_sibling_edition_behind_the_pending_epoch():
    """Regiments 3.6.1 (Z3 E1 copy): the 650 aofr rows whose 3.6.1 text equals the aof sibling's carry the sibling's
    3.6.1 encoding as `next` at PENDING_EPOCH_AOFR_EDITION_361 (216); the two epoch-196 rows stay untouched."""
    maps = _assets()
    aofr, aof = maps["aofr"], maps["aof"]
    assert aofr["_meta"]["core_version"] == "3.5.1"
    epochs = {}
    checked = 0
    for faction, name, entry in _rows(aofr):
        nxt = entry.get("next")
        if not isinstance(nxt, dict):
            continue
        epochs.setdefault(nxt["since_epoch"], []).append((faction, name))
        if nxt["since_epoch"] == AOFR_361_EPOCH and name not in AOFR_E24_NAMES:
            want = _sibling_361_encoding(aof, faction, name)
            if (faction, name) == ("common", "Counter"):
                want["params"] = {"strikes_first": True}
            assert nxt == want, (faction, name)
            checked += 1
    assert checked == 650, checked
    assert sorted(epochs) == [196, 216, AOFR_DEFENSE_ALIAS_EPOCH, AOFR_INFILTRATE_EDGE_EPOCH], sorted(epochs)
    assert epochs[AOFR_DEFENSE_ALIAS_EPOCH] == [("common", "Defense")]
    assert sorted(epochs[196]) == [("deep_sea_elves", "Stealth Buff"), ("ossified_undead", "Regeneration Buff")]
    assert len(epochs[216]) == 681
    rows = [r for r in committed_rows(where=lambda e: False, next_where=lambda e: e.get("since_epoch") == AOFR_361_EPOCH)
            if (r[2][:-5] if r[2].endswith("#next") else r[2]) not in AOFR_E24_NAMES]
    assert len(rows) == 650 and digest_rows(rows) == "eb7c98a814e840733e9f7ab3d76d2dd54691337ede16ded3646ffe24ec7b3e32"


def test_aofr_e24_changed_rows_read_the_sibling_edition_behind_the_pending_epoch():
    """Regiments 3.6.1 (Z3 E2.4 copy): the 31 changed aofr rows gain a sibling-shaped `next` at epoch 216 and the 29
    missing rows are born as 3.6.1 at epoch 216."""
    maps = _assets()
    aofr, aof = maps["aofr"], maps["aof"]
    next_rows, new_rows = {}, {}
    for faction, name, entry in _rows(aofr):
        if name not in AOFR_E24_NAMES:
            continue
        expected = _e24_361_encoding(aof, faction, name)
        if "next" in entry:
            assert entry["next"] == expected, (faction, name)
            next_rows[(faction, name)] = entry
        elif entry.get("since_epoch") == AOFR_361_EPOCH:
            expected_new = {"primitive": expected["primitive"], "rated": False, "book_version": "3.6.1"}
            if "params" in expected:
                expected_new["params"] = expected["params"]
            expected_new["since_epoch"] = AOFR_361_EPOCH
            assert entry == expected_new, (faction, name)
            new_rows[(faction, name)] = entry
    assert len(next_rows) == 31, len(next_rows)
    assert len(new_rows) == 29, len(new_rows)
    rows = [r for r in committed_rows(where=lambda e: e.get("since_epoch") == AOFR_361_EPOCH)
            if r[0] == "aofr" and r[2] in AOFR_E24_NAMES]
    assert len(rows) == 29 and digest_rows(rows) == "16ef483ccd98606a215f778fe692dc19ae48704e5ed09d73cdb62092025af595"
    rows = [r for r in committed_rows(where=lambda e: False, next_where=lambda e: e.get("since_epoch") == AOFR_361_EPOCH)
            if (r[2][:-5] if r[2].endswith("#next") else r[2]) in AOFR_E24_NAMES]
    assert len(rows) == 31 and digest_rows(rows) == "00bef29be0d47b8b4d88d27432eb460cd40435799a553f32eedba5ebdc274e01"


def _current_rules_epoch():
    acts = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "core", "nml-core", "src", "acts.rs")
    m = re.search(r"pub const CURRENT_RULES_EPOCH:\s*u32\s*=\s*(\d+);", open(acts, encoding="utf-8").read())
    assert m, "CURRENT_RULES_EPOCH not found"
    return int(m.group(1))


def test_aofr_modeled_list_does_not_claim_rows_born_at_the_pending_epoch():
    """The aofr `modeled` list is not epoch-gated: any name whose aofr rows are all born above CURRENT_RULES_EPOCH
    would lose its manual note before the flip. Names with a live row (Guarded, Precise) stay allowed."""
    aofr = _assets()["aofr"]
    live_epoch = _current_rules_epoch()
    live_now = {name for _, name, entry in _rows(aofr)
                if entry.get("primitive") and entry.get("since_epoch", 0) <= live_epoch}
    pending_only = {name for _, name, entry in _rows(aofr)
                    if entry.get("since_epoch", 0) > live_epoch and name not in live_now}
    if live_epoch < 211:
        assert {"Brace", "Parry"} <= pending_only
    assert not (set(aofr["modeled"]) & pending_only), sorted(set(aofr["modeled"]) & pending_only)


def test_sibling_361_encoding_prefers_the_own_faction_row_and_refuses_conflicts():
    aof = {"common": {}, "factions": {
        "one": {"Clash": {"primitive": "Shred", "params": {"extra_wound_per_save_one": 1}}},
        "two": {"Clash": {"primitive": "Shred", "params": {"extra_wound_per_save_one": 1, "closest": True}}},
    }}
    with pytest.raises(ValueError):
        _sibling_361_encoding(aof, "three", "Clash")
    aof["factions"]["three"] = {"Clash": {"primitive": "Shred", "params": {"extra_wound_per_save_one": 1, "closest": True}}}
    assert _sibling_361_encoding(aof, "three", "Clash")["params"] == {"extra_wound_per_save_one": 1, "closest": True}
    aof["factions"]["rift_daemons_of_lust"] = {"Clash": {"primitive": "Surge", "params": {"bonus_hits_per_six": 1}}}
    aof["factions"]["daemons_of_lust"] = {"Clash": {"primitive": "Surge", "params": {"bonus_hits_per_six": 1, "closest": True}}}
    assert _sibling_361_encoding(aof, "rift_daemons_of_lust", "Clash")["params"] == {"bonus_hits_per_six": 1, "closest": True}


def test_aofr_defense_reads_the_armor_rule_behind_its_pending_epoch():
    """Regiments 3.6.1 (Z3 E2.1): the aofr `Defense` row reads the common Armor encoding as `next` at
    PENDING_EPOCH_AOFR_DEFENSE_ALIAS (219), "Counts as having Defense X+"; below it, and in every other system, `Defense`
    stays the Shielded +X kind."""
    maps = _assets()
    aofr = maps["aofr"]
    armor = aofr["common"]["Armor"]
    want = {"since_epoch": AOFR_DEFENSE_ALIAS_EPOCH, "primitive": armor["primitive"], "book_version": "3.6.1",
            "params": armor["params"]}
    assert aofr["common"]["Defense"]["next"] == want
    assert aofr["common"]["Defense"]["primitive"] == "Shielded"
    for system in ("gf", "aof", "gff", "aofs"):
        for faction, name, entry in _rows(maps[system]):
            assert (entry.get("next") or {}).get("since_epoch") != AOFR_DEFENSE_ALIAS_EPOCH, (system, faction, name)


def test_aofr_infiltrate_arrives_in_the_edge_band_behind_its_pending_epoch():
    """Regiments 3.6.1: Infiltrate "counts as having Ambush, and may be deployed within 6" of any table edge,
    over 9" away from enemy units". The seven aofr Infiltrate rows carry that `next` at
    PENDING_EPOCH_AOFR_INFILTRATE_EDGE (220); no other row and no other system carries 220."""
    maps = _assets()
    want = {"since_epoch": AOFR_INFILTRATE_EDGE_EPOCH, "primitive": "Infiltrate", "book_version": "3.6.1",
            "params": {"counts_as": "Ambush", "min_enemy_dist_in": 9.0, "edge_band_in": 6.0}}
    rows = []
    for faction, name, entry in _rows(maps["aofr"]):
        if (entry.get("next") or {}).get("since_epoch") == AOFR_INFILTRATE_EDGE_EPOCH:
            assert name == "Infiltrate" and entry["next"] == want, (faction, name)
            assert entry["params"] == {"counts_as": "Ambush", "min_enemy_dist_in": 3.0}, (faction, name)
            rows.append(faction)
    assert sorted(rows) == ["dwarves", "eternal_wardens", "goblins", "halflings", "mummified_undead",
                            "ossified_undead", "vampiric_undead"]
    for system in ("gf", "aof", "gff", "aofs"):
        for faction, name, entry in _rows(maps[system]):
            assert (entry.get("next") or {}).get("since_epoch") != AOFR_INFILTRATE_EDGE_EPOCH, (system, faction, name)
