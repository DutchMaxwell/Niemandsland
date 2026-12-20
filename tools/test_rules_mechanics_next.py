"""Committed mechanics-map pins for later editions (`next`), pending new rows and the skirmish 3.6.1 sibling edition.

A row's `"next"` is its later army-book edition (EPOCH_110_EDITION_361) with an integer `since_epoch` and our own params,
and never carries text in a param.
"""
import json
import os
import sys

import pytest

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from test_rules_mechanics_hygiene import hygiene_check  # noqa: E402

ROOT = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "assets", "solo")

EDITION_361_EPOCH = 110
EDITION_361_PARAMS = {
    ('aof', 'Angelic Blessing'): {'unmoved': True},
    ('aof', 'Brutal'): {'closest': True},
    ('aof', 'Buccaneer'): {'_primitive': 'Surge', '_replace': True, 'bonus_hits_per_six': 1, 'shooting_only': True, 'closest': True},
    ('aof', 'Changebound'): {'unmoved': True},
    ('aof', 'Destroyer'): {'closest': True},
    ('aof', 'Empyrean Spirit'): {'unmoved': True},
    ('aof', 'Enhanced Buccaneer'): {'_primitive': 'Surge', '_replace': True, 'upgrades': 'Buccaneer', 'over_in': 0},
    ('aof', 'Enhanced Hold the Line'): {'morale_bonus': 1},
    ('aof', 'Enhanced Shadowborn'): {'range_penalty_in': 4, 'melee_move_penalty_in': 2},
    ('aof', 'Enhanced Wild Veil'): {'range_penalty_in': 4, 'melee_move_penalty_in': 2},
    ('aof', 'Ferocious'): {'closest': True},
    ('aof', 'Fragment'): {'reroll_save_low': 4, 'condition': 'def_4_6', 'over_in': 0},
    ('aof', 'Havocbound'): {'condition': 'closest', 'over_in': 0},
    ('aof', 'Immobile'): {'unmovable': True},
    ('aof', 'Lucky'): {'closest': True},
    ('aof', 'Melee Shrouding'): {'unmoved': True},
    ('aof', 'Obliterate'): {'reroll_save_low': 4, 'over_in': 0},
    ('aof', 'Piercing Warrior'): {'condition': 'closest', 'over_in': 0},
    ('aof', 'Ranged Shrouding'): {'unmoved': True},
    ('aof', 'Reap'): {'reroll_save_low': 4},
    ('aof', 'Screened'): {'unmoved': True},
    ('aof', 'Shadowborn'): {'unmoved': True},
    ('aof', 'Shrouded'): {'unmoved': True},
    ('aof', 'Versatile Warrior'): {'closest': True},
    ('aof', 'Vinci Tech'): {'closest': True},
    ('aof', 'Violent'): {'closest': True},
    ('aof', 'Warbound'): {'closest': True},
    ('aof', 'Warding'): {'unmoved': True},
    ('aof', 'Wild Veil'): {'unmoved': True},
    ('gf', 'Brutal'): {'closest': True},
    ('gf', 'Changebound'): {'unmoved': True},
    ('gf', 'Darkborn'): {'unmoved': True},
    ('gf', 'Devout'): {'closest': True},
    ('gf', 'Enhanced Darkborn'): {'range_penalty_in': 4, 'melee_move_penalty_in': 2},
    ('gf', 'Enhanced Hive Bond'): {'morale_bonus': 1},
    ('gf', 'Enhanced Hold the Line'): {'morale_bonus': 1},
    ('gf', 'Enhanced Shadowborn'): {'range_penalty_in': 4, 'melee_move_penalty_in': 2},
    ('gf', 'Enhanced Targeting Visor'): {'_primitive': 'Surge', '_replace': True, 'upgrades': 'Targeting Visor', 'over_in': 0},
    ('gf', 'Ferocious'): {'closest': True},
    ('gf', 'Fragment'): {'reroll_save_low': 4, 'condition': 'def_4_6', 'over_in': 0},
    ('gf', 'Havocbound'): {'condition': 'closest', 'over_in': 0},
    ('gf', 'Immobile'): {'unmovable': True},
    ('gf', 'Infected'): {'closest': True},
    ('gf', 'Knightborn'): {'unmoved': True},
    ('gf', 'Machine-Fog'): {'unmoved': True},
    ('gf', 'Melee Shrouding'): {'unmoved': True},
    ('gf', 'Obliterate'): {'reroll_save_low': 4, 'over_in': 0},
    ('gf', 'Piercing Warrior'): {'condition': 'closest', 'over_in': 0},
    ('gf', 'Ranged Shrouding'): {'unmoved': True},
    ('gf', 'Reap'): {'reroll_save_low': 4},
    ('gf', 'Screened'): {'unmoved': True},
    ('gf', 'Shadowborn'): {'unmoved': True},
    ('gf', 'Shrouded'): {'unmoved': True},
    ('gf', 'Targeting Visor'): {'_primitive': 'Surge', '_replace': True, 'bonus_hits_per_six': 1, 'shooting_only': True, 'closest': True},
    ('gf', 'Versatile Warrior'): {'closest': True},
    ('gf', 'Violent'): {'closest': True},
    ('gf', 'Warbound'): {'closest': True},
    ('gf', 'Warding'): {'unmoved': True},
    ('gf', 'Watchborn'): {'closest': True},
}
PENDING_NEW_ROWS = {
    ("aof", "human_empire", "Good Fighter"): (
        {"primitive": "Shot Modifier", "rated": False, "book_version": "3.6.1",
         "params": {"hit_bonus": 1, "melee_only": True}},
        167,
    ),
    ("aofs", "saurians", "Reliable when Shooting"): (
        {"primitive": "Reliable", "rated": False, "book_version": "3.6.1", "params": {}},
        177,
    ),
}
PENDING_SPINOFF_EPOCH = 176
SKIRMISH_TEXT_EPOCH = 112
SKIRMISH_TEXT_NEXT = {
    ("gff", "wormhole_daemons_of_plague", "Precision Attacks Buff"): {"max_targets": 3},
    ("aofs", "rift_daemons_of_lust", "Morale Debuff"): {"max_targets": 3},
    ("aofs", "rift_daemons_of_plague", "Precision Attacks Buff"): {"max_targets": 3},
}
SPINOFF_361_EPOCH = 174
SPINOFF_361_SIBLINGS = {"gff": "gf", "aofs": "aof"}


def _map(entry):
    return {"common": {"Reap": entry}, "factions": {}}


ROW = {"primitive": "Bane", "rated": False, "book_version": "3.6.0", "params": {"reroll_save_low": 5}}


def test_a_next_with_its_epoch_passes():
    hygiene_check(_map(dict(ROW, next={"since_epoch": 110, "primitive": "Bane", "book_version": "3.6.1",
                                       "params": {"reroll_save_low": 4}})))


def test_a_next_without_an_integer_epoch_is_refused():
    with pytest.raises(AssertionError):
        hygiene_check(_map(dict(ROW, next={"params": {"reroll_save_low": 4}})))


def test_text_in_a_next_param_is_refused():
    with pytest.raises(AssertionError):
        hygiene_check(_map(dict(ROW, next={"since_epoch": 110, "params": {"note": "Copied rule text. Not ours."}})))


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


def test_every_pending_new_row_is_in_its_committed_map():
    """PENDING_NEW_ROWS (Good Fighter 167, Reliable when Shooting 177, ...): the committed map carries each row exactly as
    written here, gated on its pending epoch."""
    for (system, faction, name), (entry, epoch) in PENDING_NEW_ROWS.items():
        m = json.load(open(os.path.join(ROOT, "rules_mechanics_%s.json" % system), encoding="utf-8"))
        section = m["common"] if faction == "common" else m["factions"][faction]
        assert section.get(name) == dict(entry, since_epoch=epoch), (system, faction, name)


def _assets():
    return {s: json.load(open(os.path.join(ROOT, "rules_mechanics_%s.json" % s), encoding="utf-8"))
            for s in ("gf", "aof", "gff", "aofs")}


def _rows(m):
    yield from (("common", n, e) for n, e in m["common"].items())
    for faction, section in m["factions"].items():
        yield from ((faction, n, e) for n, e in section.items())


def _spinoff_361_next(sibling_map, faction, name):
    """The sibling's `next` for `name`: its own faction's row, else the one encoding every sibling row of that name shares."""
    own = (sibling_map["common"] if faction == "common" else sibling_map["factions"].get(faction, {})).get(name) or {}
    if isinstance(own.get("next"), dict):
        src = own["next"]
    else:
        rows = [sibling_map["common"].get(name)] + [f.get(name) for f in sibling_map["factions"].values()]
        found = {json.dumps(r["next"], sort_keys=True): r["next"] for r in rows if r and isinstance(r.get("next"), dict)}
        assert len(found) == 1, (faction, name, len(found))
        src = next(iter(found.values()))
    assert "next" not in src, (faction, name)
    return dict(json.loads(json.dumps(src)), since_epoch=SPINOFF_361_EPOCH)


def test_every_skirmish_row_of_a_3_6_1_name_reads_the_siblings_edition():
    """Firefight / AoF: Skirmish 3.6.1: every gff / aofs row of an EDITION_361_PARAMS name has a 3.6.1 `next`, and each one
    the spin-off pass added (SPINOFF_361_EPOCH) IS the sibling's 3.6.1 edition: 38 gff rows, 28 aofs rows."""
    maps = _assets()
    for sk, sib in SPINOFF_361_SIBLINGS.items():
        stamped = 0
        for faction, name, entry in _rows(maps[sk]):
            if (sib, name) not in EDITION_361_PARAMS or not entry.get("primitive"):
                continue
            if entry.get("since_epoch") == PENDING_SPINOFF_EPOCH and entry["book_version"] == "3.6.1":
                continue  # a row the spin-off rows pass added is born as its 3.6.1 edition and needs no `next`
            nxt = entry.get("next")
            assert isinstance(nxt, dict) and nxt["book_version"] == "3.6.1", (sk, faction, name)
            if nxt["since_epoch"] == SPINOFF_361_EPOCH:
                stamped += 1
                assert nxt == _spinoff_361_next(maps[sib], faction, name), (sk, faction, name)
        assert stamped == {"gff": 38, "aofs": 28}[sk], (sk, stamped)


def test_every_skirmish_text_next_is_in_its_committed_map():
    for (system, faction, name), change in SKIRMISH_TEXT_NEXT.items():
        m = json.load(open(os.path.join(ROOT, "rules_mechanics_%s.json" % system), encoding="utf-8"))
        section = m["common"] if faction == "common" else m["factions"][faction]
        entry = section[name]
        assert entry["book_version"] == "3.5.3", (system, faction, name)
        expected = {"since_epoch": SKIRMISH_TEXT_EPOCH, "primitive": entry["primitive"], "book_version": "3.6.1",
                    "params": dict(entry.get("params") or {}, **change)}
        assert entry["next"] == expected, (system, faction, name)


def test_no_mass_battle_row_waits_on_the_spinoff_epoch():
    """The spin-off pass touches gff / aofs only: no gf / aof row or `next` carries SPINOFF_361_EPOCH."""
    maps = _assets()
    for system in ("gf", "aof"):
        for faction, name, entry in _rows(maps[system]):
            assert entry.get("since_epoch") != SPINOFF_361_EPOCH, (system, faction, name)
            assert (entry.get("next") or {}).get("since_epoch") != SPINOFF_361_EPOCH, (system, faction, name)
