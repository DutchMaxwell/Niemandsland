"""tools/rules_mechanics_export.py hygiene: a row's `"next"` (its later army-book edition, PENDING_EPOCH_EDITION_361) passes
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
