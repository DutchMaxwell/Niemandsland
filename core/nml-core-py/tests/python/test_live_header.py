"""A self-play header stamps only the knobs the core reads: `selfplay._live_header` drops every retired knob
(`nml_core.RETIRED_KNOBS`); a value other than the kept behaviour is named UNSUPPORTED once."""
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "python"))

import selfplay as sp  # noqa: E402


def test_retired_knobs_leave_the_header_and_an_unsupported_value_is_named(monkeypatch, capsys):
    monkeypatch.setattr(sp.nml_core, "RETIRED_KNOBS", {"old_on": "true", "old_k": "1"}, raising=False)
    monkeypatch.setattr(sp, "_RETIRED_SEEN", set())
    head = {"profiles": {}, "knobs": {"top_k": 8, "old_on": True, "old_k": 3}}
    live = sp._live_header(head)
    assert live["knobs"] == {"top_k": 8} and head["knobs"]["old_k"] == 3, "drops the keys, never edits the input"
    sp._live_header(head)
    out = capsys.readouterr().out
    assert out.count("old_k=3 UNSUPPORTED") == 1 and "old_on" not in out


def test_a_header_without_retired_knobs_is_passed_through():
    head = {"profiles": {}, "knobs": {"top_k": 8}}
    assert sp._live_header(head) is head
