"""Committed mechanics-map pins for the pending spin-off rows (epoch 176) and the lookup-only AoF Human Empire row."""
import json
import os

from test_rules_mechanics_hygiene import committed_rows, digest_rows

ROOT = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "assets", "solo")


def _load(system):
    with open(os.path.join(ROOT, "rules_mechanics_%s.json" % system), encoding="utf-8") as fh:
        return json.load(fh)


def test_pending_spinoff_rows_are_pinned():
    rows = committed_rows(where=lambda e: e.get("since_epoch") == 176, next_where=lambda e: e.get("since_epoch") == 176)
    assert len(rows) == 76 and digest_rows(rows) == "18485fa5fb5c5355de5bdf6b343bc465eb92326b9f1c22cd4452490b77a988d1"


def test_human_empire_versatile_warrior_aura():
    """AoF v3.6.1 Human Empire carries the Saurians' Versatile Warrior Aura row gated on the frozen generic-aura epoch
    138 (from which the core plays the aura the same without the row); no other map carries the epoch-138 lookup row."""
    committed = _load("aof")
    row = committed["factions"]["human_empire"].get("Versatile Warrior Aura")
    assert row is not None and row["since_epoch"] == 138
    assert row["primitive"] == "Aura Channel" and row["book_version"] == "3.6.1"
    assert row["params"] == {"grants": "Versatile Warrior"}
    assert dict(row, since_epoch=None) == dict(committed["factions"]["saurians"]["Versatile Warrior Aura"], since_epoch=None)
    found = []
    for system in ("gf", "gff", "aof", "aofs", "aofr"):
        data = _load(system)
        for faction, section in [("common", data["common"])] + list(data["factions"].items()):
            entry = section.get("Versatile Warrior Aura")
            if isinstance(entry, dict) and entry.get("since_epoch") == 138:
                found.append((system, faction))
    assert found == [("aof", "human_empire")], found
