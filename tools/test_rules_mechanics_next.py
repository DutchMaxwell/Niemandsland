"""Committed mechanics-map pins for later editions (`next`), pending new rows and the skirmish 3.6.1 sibling edition."""
import json
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from test_rules_mechanics_hygiene import committed_rows, digest_rows  # noqa: E402

ROOT = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "assets", "solo")
PENDING_SPINOFF_EPOCH = 176
SKIRMISH_TEXT_EPOCH = 112
SPINOFF_361_EPOCH = 174
SPINOFF_361_SIBLINGS = {"gff": "gf", "aofs": "aof"}
EDITION_361_NAMES = {
    "gf": set("Brutal|Changebound|Darkborn|Devout|Enhanced Darkborn|Enhanced Hive Bond|Enhanced Hold the Line|Enhanced Shadowborn|Enhanced Targeting Visor|Ferocious|Fragment|Havocbound|Immobile|Infected|Knightborn|Machine-Fog|Melee Shrouding|Obliterate|Piercing Warrior|Ranged Shrouding|Reap|Screened|Shadowborn|Shrouded|Targeting Visor|Versatile Warrior|Violent|Warbound|Warding|Watchborn".split("|")),
    "aof": set("Angelic Blessing|Brutal|Buccaneer|Changebound|Destroyer|Empyrean Spirit|Enhanced Buccaneer|Enhanced Hold the Line|Enhanced Shadowborn|Enhanced Wild Veil|Ferocious|Fragment|Havocbound|Immobile|Lucky|Melee Shrouding|Obliterate|Piercing Warrior|Ranged Shrouding|Reap|Screened|Shadowborn|Shrouded|Versatile Warrior|Vinci Tech|Violent|Warbound|Warding|Wild Veil".split("|")),
}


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
    return {s: json.load(open(os.path.join(ROOT, "rules_mechanics_%s.json" % s), encoding="utf-8"))
            for s in ("gf", "aof", "gff", "aofs")}


def _rows(m):
    yield from (("common", n, e) for n, e in m["common"].items())
    for faction, section in m["factions"].items():
        yield from ((faction, n, e) for n, e in section.items())


def test_every_skirmish_row_of_a_3_6_1_name_reads_the_siblings_edition():
    """Firefight / AoF: Skirmish 3.6.1: every gff / aofs row of an EDITION_361_PARAMS name has a 3.6.1 `next`, and each one
    the spin-off pass added (SPINOFF_361_EPOCH) IS the sibling's 3.6.1 edition: 38 gff rows, 28 aofs rows."""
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
