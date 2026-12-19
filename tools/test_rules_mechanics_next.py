"""tools/rules_mechanics_export.py hygiene: a row's `"next"` (its later army-book edition, EPOCH_110_EDITION_361) passes
with an integer `since_epoch` and our own params, and is refused without one or with text in a param."""
import os
import sys

import pytest

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import rules_mechanics_export as rme  # noqa: E402


def _map(entry):
    return {"common": {"Reap": entry}, "factions": {}}


ROW = {"primitive": "Bane", "rated": False, "book_version": "3.6.0", "params": {"reroll_save_low": 5}}


def test_a_next_with_its_epoch_passes():
    rme.hygiene_check(_map(dict(ROW, next={"since_epoch": 110, "primitive": "Bane", "book_version": "3.6.1",
                                           "params": {"reroll_save_low": 4}})))


def test_a_next_without_an_integer_epoch_is_refused():
    with pytest.raises(SystemExit):
        rme.hygiene_check(_map(dict(ROW, next={"params": {"reroll_save_low": 4}})))


def test_text_in_a_next_param_is_refused():
    with pytest.raises(SystemExit):
        rme.hygiene_check(_map(dict(ROW, next={"since_epoch": 110, "params": {"note": "Copied rule text. Not ours."}})))


def test_the_gf_and_aof_rows_read_the_3_6_1_books():
    """Ruling R3 (epoch 110): no gf / aof row is labelled 3.6.0 any more - a 3.6.0 row is 3.6.1, a 3.5.x row keeps its label,
    and a row with a `next` keeps its old label while its `next` says 3.6.1."""
    import json
    root = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "assets", "solo")
    for system in ("gf", "aof"):
        m = json.load(open(os.path.join(root, "rules_mechanics_%s.json" % system), encoding="utf-8"))
        for section in [m["common"]] + list(m["factions"].values()):
            for name, entry in section.items():
                if "next" in entry:
                    assert entry["next"]["book_version"] == "3.6.1", (system, name)
                else:
                    assert entry["book_version"] != "3.6.0", (system, name)


def test_every_pending_new_row_is_in_its_committed_map():
    """PENDING_NEW_ROWS (Good Fighter 167, Reliable when Shooting 177, ...): the committed map carries each row exactly as the
    generator writes it, gated on its pending epoch."""
    import json
    root = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "assets", "solo")
    for (system, faction, name), (entry, epoch) in rme.PENDING_NEW_ROWS.items():
        m = json.load(open(os.path.join(root, "rules_mechanics_%s.json" % system), encoding="utf-8"))
        section = m["common"] if faction == "common" else m["factions"][faction]
        assert section.get(name) == dict(entry, since_epoch=epoch), (system, faction, name)


def _assets():
    import json
    root = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "assets", "solo")
    return {s: json.load(open(os.path.join(root, "rules_mechanics_%s.json" % s), encoding="utf-8"))
            for s in ("gf", "aof", "gff", "aofs")}


def _rows(m):
    yield from (("common", n, e) for n, e in m["common"].items())
    for faction, section in m["factions"].items():
        yield from ((faction, n, e) for n, e in section.items())


def test_every_skirmish_row_of_a_3_6_1_name_reads_the_siblings_edition():
    """Firefight / AoF: Skirmish 3.6.1: every gff / aofs row of an EDITION_361_PARAMS name has a 3.6.1 `next`, and each one
    the spin-off pass added (SPINOFF_361_EPOCH) IS the sibling's 3.6.1 edition: 38 gff rows, 28 aofs rows."""
    maps = _assets()
    for sk, sib in rme.SPINOFF_361_SIBLINGS.items():
        stamped = 0
        for faction, name, entry in _rows(maps[sk]):
            if (sib, name) not in rme.EDITION_361_PARAMS or not entry.get("primitive"):
                continue
            if entry.get("since_epoch") == rme.PENDING_SPINOFF_EPOCH and entry["book_version"] == "3.6.1":
                continue  # a row the spin-off rows pass added is born as its 3.6.1 edition and needs no `next`
            nxt = entry.get("next")
            assert isinstance(nxt, dict) and nxt["book_version"] == "3.6.1", (sk, faction, name)
            if nxt["since_epoch"] == rme.SPINOFF_361_EPOCH:
                stamped += 1
                assert nxt == rme.spinoff_361_next(maps[sib], faction, name), (sk, faction, name)
        assert stamped == {"gff": 38, "aofs": 28}[sk], (sk, stamped)


def test_no_mass_battle_row_waits_on_the_spinoff_epoch():
    """The spin-off pass touches gff / aofs only: no gf / aof row or `next` carries SPINOFF_361_EPOCH."""
    maps = _assets()
    for system in ("gf", "aof"):
        for faction, name, entry in _rows(maps[system]):
            assert entry.get("since_epoch") != rme.SPINOFF_361_EPOCH, (system, faction, name)
            assert (entry.get("next") or {}).get("since_epoch") != rme.SPINOFF_361_EPOCH, (system, faction, name)


def test_the_spinoff_pass_takes_the_whole_sibling_edition_not_the_old_skirmish_numbers():
    """A skirmish row with its own older numbers (Shrouding -6") reads the sibling's 3.6.1 numbers (-4") from the epoch, and
    a sibling with two different 3.6.1 encodings of a name the skirmish faction lacks is refused, never guessed."""
    sib = {"common": {}, "factions": {"a": {"Ranged Shrouding": {"primitive": "Ranged Shrouding", "params": {"range_penalty_in": 4.0},
                                                                   "next": {"since_epoch": 110, "primitive": "Ranged Shrouding",
                                                                            "book_version": "3.6.1",
                                                                            "params": {"range_penalty_in": 4.0, "unmoved": True}}}}}}
    common, factions = {}, {"a": {"Ranged Shrouding": {"primitive": "Ranged Shrouding", "params": {"range_penalty_in": 6.0}}}}
    rme.add_spinoff_edition_rows("gff", common, factions, {"gf": sib})
    nxt = factions["a"]["Ranged Shrouding"]["next"]
    assert nxt["since_epoch"] == rme.SPINOFF_361_EPOCH and nxt["params"] == {"range_penalty_in": 4.0, "unmoved": True}
    sib["factions"]["b"] = {"Ranged Shrouding": dict(sib["factions"]["a"]["Ranged Shrouding"],
                                                     next=dict(nxt, params={"range_penalty_in": 2.0}))}
    with pytest.raises(ValueError):
        rme.spinoff_361_next(sib, "c", "Ranged Shrouding")
