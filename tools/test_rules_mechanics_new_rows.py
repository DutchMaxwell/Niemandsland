"""Committed mechanics-map pins for the 3.6.1 army-book rows (epoch 110) and skirmish sibling rows (epoch 109)."""
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from test_rules_mechanics_hygiene import committed_rows, digest_rows  # noqa: E402

PINS = ((110, 44, "312431287e1846bca345174aba205d3e66bff249d0da76b8d22f479409784ab0"),
        (109, 7, "fae603361f13d1414e2dd7c7cebb0ce53880b713675d0d69aa4d99832fa19934"))


def test_edition_and_skirmish_rows_are_pinned():
    for epoch, count, digest in PINS:
        rows = committed_rows(where=lambda e, epoch=epoch: e.get("since_epoch") == epoch)
        assert len(rows) == count and digest_rows(rows) == digest, epoch
