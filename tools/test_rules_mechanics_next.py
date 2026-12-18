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
