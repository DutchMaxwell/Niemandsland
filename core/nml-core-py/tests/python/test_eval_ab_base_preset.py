"""aifix harness: `eval_ab_one.py --base-preset / --base-knobs` puts a knob bundle on BOTH seats, the candidate
overlaying its own `--preset`, and the record stamps what each seat played. Without the flags the kwargs and the
stamp are exactly what every earlier run used. `play_game` is stubbed: the question is the plumbing. Every shipped
preset is folded into the core, so the presets here are test bundles of knobs the core still reads."""

from __future__ import annotations

import json
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "tools"))
sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "python"))

import eval_ab_one  # noqa: E402
import selfplay  # noqa: E402


PRESETS = {"rich": {"playout_rich": True}, "base": {"playout_margin": 0.05}}


def _run(monkeypatch, tmp_path, *extra):
    seen = {}
    monkeypatch.setattr(selfplay, "KNOB_PRESETS", PRESETS)

    def fake_play_game(seed, army1, army2, repo, bank, core, **kw):
        seen.update(kw)
        return {"winner": "draw"}

    monkeypatch.setattr(selfplay, "play_game", fake_play_game)
    monkeypatch.setattr(sys, "argv", [
        "eval_ab_one.py", str(tmp_path), "--seed", "27", "--dice-seed", "27",
        "--army1", "a.json", "--army2", "b.json", "--cand-player", "1", *extra])
    assert eval_ab_one.main() == 0
    (rec,) = list(Path(tmp_path).glob("arena_*.json"))
    return seen, json.loads(rec.read_text())["prescreen"]


def test_without_the_flags_the_reference_seat_has_no_bundle(monkeypatch, tmp_path):
    kw, pre = _run(monkeypatch, tmp_path, "--preset", "rich")
    assert kw["knob_overrides"] == PRESETS["rich"]
    assert "knob_overrides_other" not in kw
    assert pre["knobs_by_seat"] == {"p1": PRESETS["rich"]}


def test_a_base_preset_reaches_both_seats_and_the_stamp(monkeypatch, tmp_path):
    base, cand = PRESETS["base"], PRESETS["rich"]
    kw, pre = _run(monkeypatch, tmp_path, "--base-preset", "base", "--preset", "rich")
    assert kw["knob_override_player"] == 1
    assert kw["knob_overrides"] == {**base, **cand}
    assert kw["knob_overrides_other"] == base
    assert pre["knobs_by_seat"] == {"p1": {**base, **cand}, "p2": base}


def test_base_knobs_json_overlays_the_base_preset_for_both_seats(monkeypatch, tmp_path):
    base = PRESETS["base"]
    kw, pre = _run(monkeypatch, tmp_path, "--base-preset", "base", "--base-knobs", '{"top_k": 7}')
    assert kw["knob_overrides_other"] == {**base, "top_k": 7}
    assert pre["knobs_by_seat"]["p2"] == {**base, "top_k": 7}
    assert pre["knobs_by_seat"]["p1"] == {**base, "top_k": 7}
