"""Committed mechanics-map pins for the pending spin-off rows (PENDING_SPINOFF_ROWS / SPINOFF_ENHANCED,
EPOCH_176_SPINOFF_ROWS): every row born at epoch 176 and every base's 3.6.1 `next` at that epoch."""
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from test_rules_mechanics_hygiene import committed_rows, digest_rows  # noqa: E402


def test_pending_spinoff_rows_are_pinned():
    rows = committed_rows(where=lambda e: e.get("since_epoch") == 176, next_where=lambda e: e.get("since_epoch") == 176)
    assert len(rows) == 76 and digest_rows(rows) == "18485fa5fb5c5355de5bdf6b343bc465eb92326b9f1c22cd4452490b77a988d1"
