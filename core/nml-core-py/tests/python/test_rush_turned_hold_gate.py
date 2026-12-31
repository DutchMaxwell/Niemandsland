"""A planned Rush the table turned into a shooting Hold is replayed, not skipped.

THE HOLE THIS PINS. The act line carries the planner's pick (a Rush, no shoot key), flushed before the activation
ran. The table turned the block on the spot and fired from the Hold, writing a `verb` correction and a `volley`
line with the target(s) the volley really fired at. The gate skipped a Rush pick, or a pick without a shoot target,
BEFORE it consulted the correction, so that volley was never checked. It also skipped in silence: the new report
line counts every skipped turn and names the reason.

The bundled game is `fixtures/rush_turned_hold/aof_1000_net_007` (a trimmed epoch-73 recording whose act 22 is a
real Hold-and-shoot volley). The act line's pick is rewritten to the case's shape - kind RUSH, no shoot key - the
`verb` line corrects it to HOLD and the `volley` line names the target the volley went to. Falsifying that recorded
target makes the gate red again; two targets are recorded in full and skipped with a reason.
"""

from __future__ import annotations

import json
import re
import shutil
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "tools"))

import shoot_replay_gate as srg  # noqa: E402

REPO = Path(__file__).resolve().parents[4]
FIXTURE = Path(__file__).resolve().parent / "fixtures" / "rush_turned_hold"
GAME = "aof_1000_net_007"
OTHER_TARGET = "1793786263.86363_2268707157"   # another living enemy in the same state


def _game(tmp_path: Path, volley: dict | None) -> Path:
    game = tmp_path / GAME
    shutil.copytree(FIXTURE / GAME, game)
    if volley is not None:
        rows = (game / "acts.jsonl").read_text().splitlines()
        rows = [x for x in rows if json.loads(x).get("kind") != "volley"]
        rows.append(json.dumps(volley))
        (game / "acts.jsonl").write_text("\n".join(rows) + "\n")
    return tmp_path


def _run(capsys, root: Path, report_only: bool = True) -> tuple[int, str]:
    rc = srg.run(root, str(REPO), "table", 0, 99, report_only, sighting="model")
    return rc, capsys.readouterr().out


def test_read_volley_targets_reads_the_recorded_target_and_ignores_old_verb_lines(tmp_path):
    assert srg.read_volley_targets(FIXTURE / GAME) == {22: ["1793786263.79318_985335553"]}
    game = tmp_path / "game"
    shutil.copytree(FIXTURE / GAME, game)
    rows = [x for x in (game / "acts.jsonl").read_text().splitlines() if json.loads(x).get("kind") != "volley"]
    rows.append(json.dumps({"kind": "verb", "act": 22, "verb": 0, "planned": 2}))
    (game / "acts.jsonl").write_text("\n".join(rows) + "\n")
    assert srg.read_volley_targets(game) == {}


def test_the_turned_hold_volley_is_checked_and_equal(capsys, tmp_path):
    rc, out = _run(capsys, _game(tmp_path, None))
    assert rc == 0, out
    assert "EQUAL : 1/1 acts FULL-equal" in out, out
    assert "verbs : 1 acts replayed with the verb the table executed" in out, out
    assert "skipped: 0 turns not replayed (none)" in out, out


def test_a_rush_pick_without_the_target_correction_is_skipped_with_its_reason(capsys, tmp_path):
    game = _game(tmp_path, None)
    rows = [x for x in (game / GAME / "acts.jsonl").read_text().splitlines() if json.loads(x).get("kind") != "volley"]
    (game / GAME / "acts.jsonl").write_text("\n".join(rows) + "\n")
    _, out = _run(capsys, game)
    assert "EQUAL : 0/0 acts FULL-equal" in out, out
    assert "skipped: 1 turns not replayed (no shoot target=1)" in out, out


def test_falsifying_the_recorded_target_goes_red(capsys, tmp_path):
    game = _game(tmp_path, {"kind": "volley", "act": 22, "targets": [OTHER_TARGET]})
    rc, out = _run(capsys, game, report_only=False)
    assert rc == 1, out
    assert "EQUAL : 0/1 acts FULL-equal" in out, out


def test_a_pick_that_is_no_shooting_action_is_counted_as_skipped(capsys, tmp_path):
    root = _game(tmp_path, None)
    game = root / GAME
    rows = [x for x in (game / "acts.jsonl").read_text().splitlines() if json.loads(x).get("kind") != "verb"]
    (game / "acts.jsonl").write_text("\n".join(rows) + "\n")
    _, out = _run(capsys, root)
    assert "skipped: 1 turns not replayed (planned action is not a shooting action=1)" in out, out


def test_a_split_volley_records_all_its_targets_and_is_skipped_with_its_reason(capsys, tmp_path):
    game = _game(tmp_path, {"kind": "volley", "act": 22, "targets": ["1793786263.79318_985335553", OTHER_TARGET]})
    assert srg.read_volley_targets(game / GAME) == {22: ["1793786263.79318_985335553", OTHER_TARGET]}
    rc, out = _run(capsys, game)
    assert rc == 0, out
    assert "EQUAL : 0/0 acts FULL-equal" in out, out
    assert "skipped: 1 turns not replayed (more than one volley target=1)" in out, out


def test_a_corrected_shooting_action_that_fired_nothing_is_skipped_with_its_reason(capsys, tmp_path):
    game = _game(tmp_path, {"kind": "volley", "act": 22, "targets": []})
    _, out = _run(capsys, game)
    assert "skipped: 1 turns not replayed (no volley target=1)" in out, out
