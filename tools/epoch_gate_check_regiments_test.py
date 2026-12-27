#!/usr/bin/env python3
"""Tests for the completed Regiments epoch reservation in tools/epoch_gate_check.py."""
import os
import subprocess
import sys
import textwrap

_HERE = os.path.dirname(os.path.abspath(__file__))
_CHECKER = os.path.join(_HERE, "epoch_gate_check.py")
REPO_ROOT = os.path.dirname(_HERE)

_NO_BUMP = (
    "diff --git a/core/nml-core/src/pending/199_p.rs b/core/nml-core/src/pending/199_p.rs\n"
    "--- /dev/null\n"
    "+++ b/core/nml-core/src/pending/199_p.rs\n"
    "@@ -0,0 +1 @@\n"
    "+pub const PENDING_EPOCH_P: u32 = 199;\n"
)


def run_checker(tmp_path, diff_text, repo_root=None):
    diff = tmp_path / "pr.diff"
    diff.write_text(textwrap.dedent(diff_text))
    cmd = [sys.executable, _CHECKER, str(diff)]
    if repo_root is not None:
        cmd += ["--repo-root", str(repo_root)]
    return subprocess.run(cmd, capture_output=True, text=True)


def _make_completed_tree(tmp_path, current=222, recorder=222, skip_frozen=(), frozen_extra="", pending_extra=""):
    root = tmp_path / "repo"
    src = root / "core/nml-core/src"
    src.mkdir(parents=True)
    (src / "pending").mkdir()
    lines = [
        f"pub const CURRENT_RULES_EPOCH: u32 = {current};",
        "pub const AOFR_EPOCH_BLOCK_START: u32 = 200;",
    ]
    for n in range(200, 223):
        if n not in skip_frozen:
            lines.append(f"pub const EPOCH_{n}_AOFR_RULE_{n}: u32 = {n};")
    if frozen_extra:
        lines.append(frozen_extra)
    if pending_extra:
        lines.append(pending_extra)
    (src / "acts.rs").write_text("\n".join(lines) + "\n", encoding="utf-8")
    rec = root / "scripts/solo"
    rec.mkdir(parents=True)
    (rec / "act_recorder.gd").write_text(f"static var rules_epoch: int = {recorder}\n", encoding="utf-8")
    return root


def test_completed_reservation_passes_the_full_switch_fixture_and_current_main(tmp_path):
    root = _make_completed_tree(
        tmp_path,
        pending_extra="pub const PENDING_EPOCH_TURNED_OVAL_BASE: u32 = 240;",
    )
    r = run_checker(tmp_path, _NO_BUMP, repo_root=root)
    assert r.returncode == 0, r.stdout + r.stderr
    assert "nothing to check" in r.stdout

    r = run_checker(tmp_path, _NO_BUMP, repo_root=REPO_ROOT)
    assert r.returncode == 0, r.stdout + r.stderr


def test_completed_reservation_refuses_incomplete_206_and_missing_220(tmp_path):
    incomplete = _make_completed_tree(
        tmp_path / "incomplete",
        skip_frozen={206},
        pending_extra="pub const PENDING_EPOCH_AOFR_FRONT_ROWS_STRIKE: u32 = 206;",
    )
    r = run_checker(tmp_path, _NO_BUMP, repo_root=incomplete)
    assert r.returncode == 1, r.stdout + r.stderr
    assert "PENDING_EPOCH_AOFR_FRONT_ROWS_STRIKE = 206" in r.stdout
    assert "remains after the completed reservation" in r.stdout
    assert "missing assigned Regiments constant EPOCH_206_*" in r.stdout

    missing = _make_completed_tree(tmp_path / "missing", skip_frozen={220})
    r = run_checker(tmp_path, _NO_BUMP, repo_root=missing)
    assert r.returncode == 1, r.stdout + r.stderr
    assert "missing assigned Regiments constant EPOCH_220_*" in r.stdout


def test_completed_reservation_refuses_duplicate_and_stray_shared_223(tmp_path):
    duplicate = _make_completed_tree(
        tmp_path / "duplicate",
        frozen_extra="pub const EPOCH_206_AOFR_DUPLICATE: u32 = 206;",
    )
    r = run_checker(tmp_path, _NO_BUMP, repo_root=duplicate)
    assert r.returncode == 1, r.stdout + r.stderr
    assert "duplicate frozen epoch number 206" in r.stdout

    stray_pending = _make_completed_tree(
        tmp_path / "stray_pending",
        pending_extra="pub const PENDING_EPOCH_SHARED: u32 = 223;",
    )
    r = run_checker(tmp_path, _NO_BUMP, repo_root=stray_pending)
    assert r.returncode == 1, r.stdout + r.stderr
    assert "violates reserved AoF: Regiments block" in r.stdout

    stray_frozen = _make_completed_tree(
        tmp_path / "stray_frozen",
        frozen_extra="pub const EPOCH_223_SHARED: u32 = 223;",
    )
    r = run_checker(tmp_path, _NO_BUMP, repo_root=stray_frozen)
    assert r.returncode == 1, r.stdout + r.stderr
    assert "not in the assigned Regiments inventory" in r.stdout


def test_completed_reservation_refuses_stale_pending_240_and_stale_recorder(tmp_path):
    stale_pending = _make_completed_tree(
        tmp_path / "stale_pending",
        current=240,
        recorder=240,
        pending_extra="pub const PENDING_EPOCH_TURNED_OVAL_BASE: u32 = 240;",
    )
    r = run_checker(tmp_path, _NO_BUMP, repo_root=stale_pending)
    assert r.returncode == 1, r.stdout + r.stderr
    assert "PENDING_EPOCH_TURNED_OVAL_BASE = 240" in r.stdout
    assert "must be above CURRENT_RULES_EPOCH (240)" in r.stdout

    stale_recorder = _make_completed_tree(tmp_path / "stale_recorder", recorder=199)
    r = run_checker(tmp_path, _NO_BUMP, repo_root=stale_recorder)
    assert r.returncode == 1, r.stdout + r.stderr
    assert "recorder mirror rules_epoch 199 is stale, CURRENT_RULES_EPOCH is 222" in r.stdout
