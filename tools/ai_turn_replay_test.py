"""Run with python3 tools/ai_turn_replay_test.py BASE BASE_SHA256 HEAD HEAD_SHA256 NEW_DIR.

Use two imported Linux worktrees with the release extension installed. Hashes refer to
the binaries. The same external probe controls both runs. Keep NEW_DIR for the traces.
"""
import hashlib
import json
import os
from pathlib import Path
import subprocess
import sys

import pytest

PROBE = Path(__file__).resolve().parents[1] / "test/support/ai_turn_probe.gd"
CAP_US = 8_000_000
CLOCKS = ("turn_us", "decision_us", "selection_us", "preselect_us")


def pin(root, expected):
    lib = root / "core/target/release/libnml_core_godot.so"
    digest = hashlib.sha256(lib.read_bytes()).hexdigest()
    if digest != expected:
        raise ValueError(f"library mismatch in {root}")
    return digest


def replay(root, expected, output):
    output.mkdir()
    digest = pin(root, expected)
    (output / "library.sha256").write_text(digest + "\n")
    env = {k: v for k, v in os.environ.items() if not k.startswith("NML_")}
    env.update(NML_ACT_WALL="1", NML_TRACE="1", NML_LANDING_INVARIANT="1")
    for kind in ("DATA", "CACHE", "CONFIG"):
        env[f"XDG_{kind}_HOME"] = str(output / kind.lower())
    log = output / "game.log"
    with log.open("w") as stream:
        subprocess.run(["godot", "--headless", "--path", str(root), "-s", str(PROBE)],
                       stdout=stream, stderr=subprocess.STDOUT, env=env, check=True, timeout=120)
    pin(root, digest)
    text = log.read_text()
    if "SCRIPT ERROR" in text or "SKRIPTFEHLER" in text or "LANDING-GAP" in text:
        raise ValueError(f"invalid run in {log}")
    rows = [json.loads(line.split(" ", 1)[1]) for line in text.splitlines() if line.startswith("[TURN_REPLAY] ")]
    return {"library": digest, "turns": rows}


def decision_event(event):
    """Keep raw events intact and compare every brain field except measured duration."""
    if isinstance(event, dict) and event.get("kind") == "brain":
        return {**event, "data": {k: v for k, v in event["data"].items() if k != "batch_us"}}
    return event


def compare(base, head):
    for run in (base, head):
        assert [row["index"] for row in run["turns"]] == [0, 1], "incomplete replay"
        for row in run["turns"]:
            assert row["events"] and row["digest"] and row["seed"] == 7
            assert 0 <= row["selection_us"] <= row["decision_us"] <= row["turn_us"]
            pre = row["preselect_us"]
            assert pre is None or 0 <= pre <= row["decision_us"]
            assert row["turn_us"] <= CAP_US, f"8 s cap exceeded at turn {row['index']}"
    for old, new in zip(base["turns"], head["turns"]):
        for key in old.keys() | new.keys():
            if key == "events":
                assert [decision_event(e) for e in old[key]] == [decision_event(e) for e in new[key]], (
                    f"turn {old['index']} differs in events")
            elif key not in CLOCKS:
                assert old[key] == new[key], f"turn {old['index']} differs in {key}"


def main(base, base_hash, head, head_hash, destination):
    if not __debug__:
        raise ValueError("assertions must be enabled")
    out = Path(destination).resolve()
    out.mkdir()
    runs = [replay(Path(root).resolve(), sha, out / name)
            for name, root, sha in [("base", base, base_hash), ("head", head, head_hash)]]
    for run in runs:
        for row in run["turns"]:
            print(run["library"], row["index"], {k: row[k] for k in CLOCKS})
            if row["preselect_us"] is None:
                print("UNOBSERVED root preselection (unit selection is a separate interval)")
    # Full events stay in the original logs (the engine writes unbounded distances as 1e99999).
    report = [{"library": run["library"], "turns": [{k: v for k, v in row.items() if k != "events"}
               for row in run["turns"]]} for run in runs]
    (out / "pair.json").write_text(json.dumps(report, indent=2, allow_nan=False))
    compare(*runs)


def test_pins_reject_the_wrong_binary(tmp_path):
    lib = tmp_path / "core/target/release/libnml_core_godot.so"
    lib.parent.mkdir(parents=True)
    lib.write_bytes(b"fixture")
    with pytest.raises(ValueError, match="library mismatch"):
        pin(tmp_path, "0" * 64)


def test_brain_batch_duration_is_not_a_decision():
    def run(duration):
        data = {"batch_us": duration, "batches": 2, "hash": "same"}
        return {"turns": [dict(index=i, seed=7, digest="same", events=[{"kind": "brain", "data": data.copy()}],
                               turn_us=600_000, decision_us=400_000, selection_us=1, preselect_us=None) for i in range(2)]}

    base, head = run(118949), run(133236)
    compare(base, head)
    data = head["turns"][0]["events"][0]["data"]
    assert data["batch_us"] == 133236
    data["batches"] += 1
    with pytest.raises(AssertionError, match="events"):
        compare(base, head)


def test_whole_turn_includes_selection_and_cannot_drop_a_turn():
    def run():
        return {"turns": [dict(index=i, seed=7, digest="same", events=["move"], turn_us=CAP_US,
                               decision_us=5_000_000, selection_us=3_000_000, preselect_us=None) for i in range(2)]}

    changed = run()
    changed["turns"][0]["preselect_us"] = 100
    compare(run(), changed)
    changed["turns"][0]["turn_us"] += 1
    with pytest.raises(AssertionError, match="cap exceeded"):
        compare(run(), changed)
    changed = run()
    changed["turns"].pop()
    with pytest.raises(AssertionError, match="incomplete"):
        compare(run(), changed)
    changed = run()
    changed["turns"][1]["events"].append("draw")
    with pytest.raises(AssertionError, match="events"):
        compare(run(), changed)


if __name__ == "__main__":
    main(*sys.argv[1:])
