"""tools/rules_mechanics_export.py add_edition_new_rows / add_pending_new_rows: a pass writes only its own system's rows.
Before the fix each pass created the faction key of every listed row before it checked the system, so a gf, gff, aofs or
aofr export gained empty faction entries ("saurians": {} in gf) that the committed maps do not carry. An empty faction
entry is not harmless: the core's lookup takes a present faction key over the 3.6 same-system folder alias."""
import copy
import json
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import rules_mechanics_export as rme  # noqa: E402

ROOT = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "assets", "solo")
SYSTEMS = ("gf", "gff", "aof", "aofs", "aofr")
PASSES = (rme.add_edition_new_rows, rme.add_pending_new_rows)


def _load(system):
    with open(os.path.join(ROOT, "rules_mechanics_%s.json" % system), encoding="utf-8") as fh:
        return json.load(fh)


def test_a_new_rows_pass_adds_no_faction_key_of_another_system():
    for system in SYSTEMS:
        for add in PASSES:
            m = _load(system)
            before = set(m["factions"])
            add(system, m["common"], m["factions"])
            added = sorted(set(m["factions"]) - before)
            assert not [f for f in added if not m["factions"][f]], (system, add.__name__, added)


def test_a_new_rows_pass_still_writes_its_own_system_rows():
    for add, table in ((rme.add_edition_new_rows, rme.EDITION_361_NEW_ROWS), (rme.add_pending_new_rows, rme.PENDING_NEW_ROWS)):
        for (system, faction, name) in table:
            m = copy.deepcopy(_load(system))
            section = m["common"] if faction == "common" else m["factions"].get(faction, {})
            section.pop(name, None)
            add(system, m["common"], m["factions"])
            got = m["common"] if faction == "common" else m["factions"][faction]
            assert name in got, (add.__name__, system, faction, name)
