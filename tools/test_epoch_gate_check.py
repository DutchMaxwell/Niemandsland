#!/usr/bin/env python3
"""Tests for tools/epoch_gate_check.py.

The gate's whole job is to refuse half-proven rules PRs, so these tests feed it the
byte-exact unified diffs of the two holes found on 2026-09-14 by reading the source:
a PR that adds a NEW `EPOCH_<n>_<NAME>` constant WITHOUT bumping `CURRENT_RULES_EPOCH`
(the old code printed "nothing to check" and gated nothing), and a PR whose bump is at
or below the live epoch (a stale branch rebased carelessly). A diff that touches no
epoch symbol at all must still pass untouched.

Since the #972 lesson (a renumber 49 -> 51 at rebase left literal pins running below
the new gate) the gate's own tests also pin the pin rule: a leg is PROVEN only by the
frozen constant or a test name carrying the epoch; bare literals still count in the
census but a literal-only leg is refused.

Run:  python3 -m pytest tools/test_epoch_gate_check.py
"""

import os
import subprocess
import sys
import textwrap

_HERE = os.path.dirname(os.path.abspath(__file__))
_CHECKER = os.path.join(_HERE, "epoch_gate_check.py")


def run_checker(tmp_path, diff_text, repo_root=None):
    diff = tmp_path / "pr.diff"
    diff.write_text(textwrap.dedent(diff_text))
    cmd = [sys.executable, _CHECKER, str(diff)]
    if repo_root is not None:
        cmd += ["--repo-root", str(repo_root)]
    return subprocess.run(cmd, capture_output=True, text=True)


def test_new_epoch_constant_without_bump_is_refused(tmp_path):
    """Hole 1: an EPOCH constant lands with no CURRENT_RULES_EPOCH bump at all."""
    r = run_checker(
        tmp_path,
        """\
        diff --git a/core/nml-core/src/rules.rs b/core/nml-core/src/rules.rs
        --- a/core/nml-core/src/rules.rs
        +++ b/core/nml-core/src/rules.rs
        @@ -10,2 +10,4 @@
        +pub const EPOCH_23_LATE_FIX: u32 = 23;
        +
        """,
    )
    assert r.returncode == 1, r.stdout + r.stderr
    assert (
        "rule 4: a new EPOCH_<n> constant was added without bumping CURRENT_RULES_EPOCH"
        " - a rules fix landing below the live epoch gates nothing"
    ) in r.stdout


def test_bump_at_or_below_previous_epoch_is_refused(tmp_path):
    """Hole 2: a stale rebase sets CURRENT_RULES_EPOCH to 18 while main already lives at 19."""
    r = run_checker(
        tmp_path,
        """\
        diff --git a/core/nml-core/src/rules.rs b/core/nml-core/src/rules.rs
        --- a/core/nml-core/src/rules.rs
        +++ b/core/nml-core/src/rules.rs
        @@ -10,7 +10,9 @@
        -pub const CURRENT_RULES_EPOCH: u32 = 19;
        +pub const CURRENT_RULES_EPOCH: u32 = 18;
        +pub const EPOCH_18_STALE_REBASE: u32 = 18;
        +fn stale_rebase_at_epoch_18_and_epoch_19_still_replays() {
        +    let s = Seams { rules_epoch: 19, .. };
        +    assert_eq!(surge_stamp_of("X", "gf", "faction", 18), 1);
        +}
        """,
    )
    assert r.returncode == 1, r.stdout + r.stderr
    assert (
        "rule 5: CURRENT_RULES_EPOCH 18 is not above the previous 19"
        " - renumber to the live epoch + 1 at rebase"
    ) in r.stdout


def test_epoch_bump_without_mirror_catchup_is_refused(tmp_path):
    """Hole 3 (rule 6): the core bumps to 33 but the recorder mirror stays at 27."""
    r = run_checker(
        tmp_path,
        """\
        diff --git a/core/nml-core/src/acts.rs b/core/nml-core/src/acts.rs
        --- a/core/nml-core/src/acts.rs
        +++ b/core/nml-core/src/acts.rs
        @@ -10,7 +10,9 @@
        -pub const CURRENT_RULES_EPOCH: u32 = 32;
        +pub const CURRENT_RULES_EPOCH: u32 = 33;
        +pub const EPOCH_33_NEXT_FIX: u32 = 33;
        +fn next_fix_at_epoch_33_and_epoch_32_still_replays() {
        +    let s = Seams { rules_epoch: 32, .. };
        +    assert_eq!(surge_stamp_of("X", "gf", "faction", 33), 1);
        +}
        diff --git a/scripts/solo/act_recorder.gd b/scripts/solo/act_recorder.gd
        --- a/scripts/solo/act_recorder.gd
        +++ b/scripts/solo/act_recorder.gd
        @@ -48,2 +48,3 @@
        +## Mirror note: no catch-up in this PR.
        +static var rules_epoch: int = 27
        """,
    )
    assert r.returncode == 1, r.stdout + r.stderr
    assert (
        "rule 6: core epoch 33 bumped but the recorder mirror (act_recorder.gd) is not 33"
        " and no 'MIRROR HOLD:' reason is in the diff"
    ) in r.stdout


def test_epoch_bump_with_mirror_hold_marker_is_accepted(tmp_path):
    """The #935 pattern: a literal 'MIRROR HOLD:' reason lets the mirror lag."""
    r = run_checker(
        tmp_path,
        """\
        diff --git a/core/nml-core/src/acts.rs b/core/nml-core/src/acts.rs
        --- a/core/nml-core/src/acts.rs
        +++ b/core/nml-core/src/acts.rs
        @@ -10,7 +10,9 @@
        -pub const CURRENT_RULES_EPOCH: u32 = 32;
        +pub const CURRENT_RULES_EPOCH: u32 = 33;
        +pub const EPOCH_33_NEXT_FIX: u32 = 33;
        +#[test]
        +fn next_fix_at_epoch_33_and_epoch_32_still_replays() {
        +    assert_eq!(surge_stamp_of("X", "gf", "faction", 32), 0);
        +    assert_eq!(surge_stamp_of("X", "gf", "faction", 33), 1);
        +}
        diff --git a/scripts/solo/act_recorder.gd b/scripts/solo/act_recorder.gd
        --- a/scripts/solo/act_recorder.gd
        +++ b/scripts/solo/act_recorder.gd
        @@ -48,2 +48,3 @@
        +## MIRROR HOLD: the mirror lags one epoch while the splitprof PR lands.
        +static var rules_epoch: int = 27
        """,
    )
    assert r.returncode == 0, r.stdout + r.stderr
    assert "epoch-gate: OK" in r.stdout


def bump_diff(old, new, const_name, pin_lines, mirror=True):
    """A standard epoch-bump diff: bump old -> new, the new frozen constant, one test fn
    carrying the given pin lines. The mirror section is included only when mirror=True
    (rule 6 needs it for the diff to pass at all)."""
    out = [
        "diff --git a/core/nml-core/src/acts.rs b/core/nml-core/src/acts.rs",
        "--- a/core/nml-core/src/acts.rs",
        "+++ b/core/nml-core/src/acts.rs",
        "@@ -10,7 +10,9 @@",
        f"-pub const CURRENT_RULES_EPOCH: u32 = {old};",
        f"+pub const CURRENT_RULES_EPOCH: u32 = {new};",
        f"+pub const EPOCH_{new}_{const_name}: u32 = {new};",
        "+#[test]",
        "+fn renumbered_still_replays() {",
    ] + [f"+{l}" for l in pin_lines] + ["+}"]
    if mirror:
        out += [
            "diff --git a/scripts/solo/act_recorder.gd b/scripts/solo/act_recorder.gd",
            "--- a/scripts/solo/act_recorder.gd",
            "+++ b/scripts/solo/act_recorder.gd",
            "@@ -48,2 +48,3 @@",
            f"+static var rules_epoch: int = {new}",
        ]
    return "\n".join(out) + "\n"


def test_two_integers_in_a_row_are_both_counted_but_literal_only_is_refused(tmp_path):
    """#954 restated after #972: the lookahead keeps BOTH integers of `.., 13, 33)` in the
    census, and the census no longer PROVES a leg. The pin-it message -- not the "no added
    test pins" one -- is the proof that 33 was seen at all."""
    r = run_checker(tmp_path, bump_diff(33, 34, "NEXT_FIX", [
        "    run_buff_epoch(&st, &statics, &charge, 13, 33);",
    ], mirror=False))
    assert r.returncode == 1, r.stdout + r.stderr
    assert "rule 3" in r.stdout
    assert "pin it by its frozen constant" in r.stdout
    assert "run_buff_epoch" in r.stdout  # the message names the line, 33 was SEEN
    assert "no added test pins epoch" not in r.stdout


def test_literal_only_old_leg_is_refused(tmp_path):
    """#972: the old leg pinned only by a bare struct literal -- a renumber leaves the pin
    below the new gate. Refuse, name the line, say to pin it by its frozen constant."""
    r = run_checker(tmp_path, bump_diff(32, 33, "NEXT_FIX", [
        "    let s = Seams { rules_epoch: 32, .. };",
    ], mirror=False))
    assert r.returncode == 1, r.stdout + r.stderr
    assert "rule 3" in r.stdout
    assert "pin it by its frozen constant" in r.stdout
    assert "rules_epoch: 32" in r.stdout  # the message names the offending line


def test_constant_old_leg_is_accepted(tmp_path):
    """The pin that MOVES: the old leg read through its frozen constant survives a renumber."""
    r = run_checker(tmp_path, bump_diff(32, 33, "NEXT_FIX", [
        "    let old = outcome(EPOCH_32_PRIOR_FIX);",
        "    assert!(!old);",
        "    assert!(outcome(",
        "        EPOCH_33_NEXT_FIX));",
    ]))
    assert r.returncode == 0, r.stdout + r.stderr
    assert "epoch-gate: OK" in r.stdout


def test_new_epoch_needs_an_asserted_outcome(tmp_path):
    old = "    assert!(!outcome(EPOCH_139_PRIOR));"
    for noise in [
        "",
        "    assert_eq!(EPOCH_140_NEXT, 140);",
        "    assert!(rule_on(EPOCH_140_NEXT, EPOCH_140_NEXT));",
        "    let stamp = EPOCH_140_NEXT;\n    assert_eq!(stamp, 140);",
        "    assert!(!outcome(EPOCH_140_NEXT - 1));",
        "    // assert!(outcome(EPOCH_140_NEXT));",
        '    assert!(true, "outcome(EPOCH_140_NEXT)");',
        "    let unused = outcome(EPOCH_140_NEXT); assert!(true);",
        "}\nfn production() { assert!(outcome(EPOCH_140_NEXT));",
    ]:
        r = run_checker(tmp_path, bump_diff(139, 140, "NEXT", [old, *noise.splitlines()]))
        assert r.returncode == 1, (noise, r.stdout, r.stderr)
        assert "rule 4" in r.stdout and "rule 3" not in r.stdout


def test_old_stamp_alone_does_not_exercise_the_old_rule(tmp_path):
    r = run_checker(tmp_path, bump_diff(139, 140, "NEXT", [
        "    assert_eq!(EPOCH_139_PRIOR, 139);",
        "    assert!(outcome(EPOCH_140_NEXT));",
    ]))
    assert r.returncode == 1 and "rule 3" in r.stdout


def test_match_arms_at_adjacent_epochs(tmp_path):
    r = run_checker(tmp_path, bump_diff(139, 140, "NEXT", [
        "    let new = EPOCH_140_NEXT;",
        "    match outcome(new) { Some(value) => assert!(value), None => panic!() }",
        "    for old in [EPOCH_140_NEXT - 1, EPOCH_130_PRIOR] {",
        "        match outcome(old) { Some(value) => assert!(!value), None => panic!() }",
        "    }",
    ]))
    assert r.returncode == 0, r.stdout + r.stderr


def test_bare_epoch_call_literal_is_refused(tmp_path):
    """The #972 shape `epoch(49)`: the census must SEE the bare integer (first argument,
    no comma in front) and the legs must not ACCEPT it."""
    r = run_checker(tmp_path, bump_diff(49, 50, "RENUMBER", [
        "    assert_eq!(epoch(49), 1);",
        "    assert_eq!(epoch(50), 0);",
    ], mirror=False))
    assert r.returncode == 1, r.stdout + r.stderr
    assert "rule 3" in r.stdout
    assert "pin it by its frozen constant" in r.stdout
    assert "epoch(49)" in r.stdout  # the message names the line


def test_diff_without_any_epoch_symbol_still_passes(tmp_path):
    """The 'nothing to check' path must stay for diffs that touch no epoch symbol."""
    r = run_checker(
        tmp_path,
        """\
        diff --git a/docs/notes.md b/docs/notes.md
        --- a/docs/notes.md
        +++ b/docs/notes.md
        @@ -1,2 +1,3 @@
         old line
        +a new line about nothing epochy
        """,
    )
    assert r.returncode == 0, r.stdout + r.stderr
    assert "nothing to check" in r.stdout


def _make_pending_tree(tmp_path, pending_files):
    root = tmp_path / "repo"
    pending = root / "core/nml-core/src/pending"
    pending.mkdir(parents=True)
    (root / "core/nml-core/src/acts.rs").write_text(
        "pub const CURRENT_RULES_EPOCH: u32 = 181;\n"
        "pub const PENDING_EPOCH_EXISTING: u32 = 195;\n"
        "pub const AOFR_EPOCH_BLOCK_START: u32 = 200;\n"
        "pub const PENDING_EPOCH_AOFR_FIRST: u32 = 200;\n"
    )
    for name, body in pending_files.items():
        (pending / name).write_text(body)
    return root


_NO_BUMP = "diff --git a/core/nml-core/src/pending/199_p.rs b/core/nml-core/src/pending/199_p.rs\n--- /dev/null\n+++ b/core/nml-core/src/pending/199_p.rs\n@@ -0,0 +1 @@\n+pub const PENDING_EPOCH_P: u32 = 199;\n"


def test_duplicate_pending_epoch_number_across_acts_and_pending_file_is_refused(tmp_path):
    r = run_checker(tmp_path, _NO_BUMP, repo_root=_make_pending_tree(tmp_path, {"195_clash.rs": "pub const PENDING_EPOCH_CLASH: u32 = 195;\n"}))
    assert r.returncode == 1 and "duplicate pending epoch number 195" in r.stdout


def test_duplicate_pending_epoch_name_across_pending_files_is_refused(tmp_path):
    r = run_checker(tmp_path, _NO_BUMP, repo_root=_make_pending_tree(tmp_path, {
        "199_a.rs": "pub const PENDING_EPOCH_SAME: u32 = 199;\n",
        "240_b.rs": "pub const PENDING_EPOCH_SAME: u32 = 240;\n",
    }))
    assert r.returncode == 1 and "duplicate pending epoch name PENDING_EPOCH_SAME" in r.stdout


def test_pending_epoch_reserved_aofr_block_is_enforced(tmp_path):
    for sub, files in [("c1", {"218_other.rs": "pub const PENDING_EPOCH_OTHER: u32 = 218;\n"}),
                       ("c2", {"199_aofr.rs": "pub const PENDING_EPOCH_AOFR_OUTSIDE: u32 = 199;\n"})]:
        r = run_checker(tmp_path / sub, _NO_BUMP, repo_root=_make_pending_tree(tmp_path / sub, files))
        assert r.returncode == 1 and "reserved AoF: Regiments block" in r.stdout


def test_pending_epoch_at_or_below_current_rules_epoch_is_refused(tmp_path):
    r = run_checker(tmp_path, _NO_BUMP, repo_root=_make_pending_tree(tmp_path, {"181_stale.rs": "pub const PENDING_EPOCH_STALE: u32 = 181;\n"}))
    assert r.returncode == 1 and "must be above CURRENT_RULES_EPOCH (181)" in r.stdout


def test_valid_pending_epoch_files_alongside_acts_are_accepted(tmp_path):
    r = run_checker(tmp_path, _NO_BUMP, repo_root=_make_pending_tree(tmp_path, {
        "199_alpha.rs": "pub const PENDING_EPOCH_ALPHA: u32 = 199;\n",
        "218_aofr_beta.rs": "pub const PENDING_EPOCH_AOFR_BETA: u32 = 218;\n",
    }))
    assert r.returncode == 0, r.stdout + r.stderr


REPO_ROOT = os.path.dirname(_HERE)


def _make_completed_tree(tmp_path, current=221, recorder=221, skip_frozen=(), frozen_extra="", pending_extra=""):
    root = tmp_path / "repo"
    src = root / "core/nml-core/src"
    src.mkdir(parents=True)
    (src / "pending").mkdir()
    lines = [
        f"pub const CURRENT_RULES_EPOCH: u32 = {current};",
        "pub const AOFR_EPOCH_BLOCK_START: u32 = 200;",
    ]
    for n in range(200, 222):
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


def test_completed_reservation_refuses_duplicate_and_stray_shared_222(tmp_path):
    duplicate = _make_completed_tree(
        tmp_path / "duplicate",
        frozen_extra="pub const EPOCH_206_AOFR_DUPLICATE: u32 = 206;",
    )
    r = run_checker(tmp_path, _NO_BUMP, repo_root=duplicate)
    assert r.returncode == 1, r.stdout + r.stderr
    assert "duplicate frozen epoch number 206" in r.stdout

    stray_pending = _make_completed_tree(
        tmp_path / "stray_pending",
        pending_extra="pub const PENDING_EPOCH_SHARED: u32 = 222;",
    )
    r = run_checker(tmp_path, _NO_BUMP, repo_root=stray_pending)
    assert r.returncode == 1, r.stdout + r.stderr
    assert "violates reserved AoF: Regiments block" in r.stdout

    stray_frozen = _make_completed_tree(
        tmp_path / "stray_frozen",
        frozen_extra="pub const EPOCH_222_SHARED: u32 = 222;",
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
    assert "recorder mirror rules_epoch 199 is stale, CURRENT_RULES_EPOCH is 221" in r.stdout
