import json
import os
import statistics
import subprocess
import sys

import pytest

sys.path.insert(0, os.path.dirname(__file__))
import shard_assign  # noqa: E402
import shard_weights_from_logs as swl  # noqa: E402

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))


@pytest.mark.parametrize("shards", [10, 12, 18])
def test_lpt_max_shard_is_within_15_percent_of_the_mean(shards):
    os.chdir(ROOT)
    suites = shard_assign.suites_on_disk()
    weights = json.load(open(shard_assign.WEIGHTS))
    _, load = shard_assign.assign(suites, weights, shards)
    assert max(load) <= 1.15 * statistics.mean(load), load


def test_unknown_suites_get_the_median_weight_and_are_still_assigned_once():
    weights = {"a": 10.0, "b": 2.0, "c": 4.0}
    shards, _ = shard_assign.assign(["a", "b", "c", "new"], weights, 2)
    flat = sorted(s for sh in shards for s in sh)
    assert flat == ["a", "b", "c", "new"]
    # median of known = 4.0: "new" weighs 4.0, lands next to "b" (a alone = 10)
    assert "new" in next(sh for sh in shards if "b" in sh)


@pytest.mark.parametrize("defect", ["missing", "duplicate", "substitution"])
def test_check_rejects_bad_coverage_in_the_last_of_six_groups(monkeypatch, capsys, defect):
    monkeypatch.chdir(ROOT)
    real = shard_assign.assign
    damaged = {}

    def corrupt(suites, weights, shards):
        out, load = real(suites, weights, shards)
        if defect != "duplicate":
            damaged["missing"] = out[-1].pop()
        if defect != "missing":
            damaged["duplicate"] = out[0][0]
            out[-1].append(out[0][0])
        return out, load

    monkeypatch.setattr(shard_assign, "assign", corrupt)
    monkeypatch.setattr(sys, "argv", ["shard_assign.py", "--shards", "18", "--check"])
    assert shard_assign.main() == 1
    error = capsys.readouterr().out.split("::error::shard coverage broken - ")[1]
    assert all(path in error for path in damaged.values())


def _fixture_tree(tmp_path, monkeypatch, suites, weights):
    """A tiny test/ tree: `suites` are the *_test.gd files on disk, `weights` the weights file."""
    (tmp_path / "test").mkdir()
    for s in suites:
        (tmp_path / "test" / s).write_text("")
    (tmp_path / "test" / "shard_weights.json").write_text(json.dumps(weights))
    monkeypatch.chdir(tmp_path)
    monkeypatch.setattr(sys, "argv", ["shard_assign.py", "--shards", "2", "--check"])


def test_check_passes_and_names_the_median_when_a_suite_has_no_weight_line(tmp_path, monkeypatch, capsys):
    suites = ["a_test.gd", "b_test.gd", "c_test.gd", "new_test.gd"]
    weights = {"test/a_test.gd": 10.0, "test/b_test.gd": 2.0, "test/c_test.gd": 4.0}
    _fixture_tree(tmp_path, monkeypatch, suites, weights)
    assert shard_assign.main() == 0
    out = capsys.readouterr().out
    assert "1 unweighted suites at the median (4 s)" in out, out
    assert "exactly once" in out, out


def test_check_says_nothing_about_the_median_when_every_suite_has_a_line(tmp_path, monkeypatch, capsys):
    _fixture_tree(tmp_path, monkeypatch, ["a_test.gd"], {"test/a_test.gd": 3.0})
    assert shard_assign.main() == 0
    assert "unweighted" not in capsys.readouterr().out


def test_check_warns_and_passes_when_a_weight_line_names_a_suite_that_was_deleted(tmp_path, monkeypatch, capsys):
    weights = {"test/a_test.gd": 3.0, "test/deleted_test.gd": 5.0}
    _fixture_tree(tmp_path, monkeypatch, ["a_test.gd"], weights)
    assert shard_assign.main() == 0
    out = capsys.readouterr().out
    assert "::warning::" in out and "test/deleted_test.gd" in out, out
    assert "::error::" not in out, out
    assert "exactly once" in out, out


def test_check_still_fails_when_a_suite_is_missing_from_all_shards_even_with_stale_weight(tmp_path, monkeypatch, capsys):
    weights = {"test/a_test.gd": 3.0, "test/b_test.gd": 2.0, "test/deleted_test.gd": 5.0}
    _fixture_tree(tmp_path, monkeypatch, ["a_test.gd", "b_test.gd"], weights)
    real = shard_assign.assign

    def lossy(suites, w, shards):
        out, load = real(suites, w, shards)
        out[0] = out[0][1:]
        return out, load

    monkeypatch.setattr(shard_assign, "assign", lossy)
    assert shard_assign.main() == 1
    out = capsys.readouterr().out
    assert "::warning::" in out and "test/deleted_test.gd" in out, out
    assert "::error::shard coverage broken" in out, out


def test_index_mode_stdout_stays_a_bare_suite_list_when_a_suite_has_no_weight_line(tmp_path, monkeypatch, capsys):
    _fixture_tree(tmp_path, monkeypatch, ["a_test.gd", "new_test.gd"], {"test/a_test.gd": 3.0})
    monkeypatch.setattr(sys, "argv", ["shard_assign.py", "--shards", "1", "--index", "0"])
    assert shard_assign.main() == 0
    assert capsys.readouterr().out.split() == ["test/a_test.gd", "test/new_test.gd"]


@pytest.mark.parametrize("count", [10, 18])
def test_check_passes_on_the_real_tree(count):
    os.chdir(ROOT)
    r = subprocess.run([sys.executable, "tools/shard_assign.py", "--shards", str(count), "--check"], capture_output=True, text=True)
    assert r.returncode == 0, r.stdout


# --- tools/shard_weights_from_logs.py -------------------------------------------------------------

def _log(*pairs, total, index=0):
    # The runner prints a complete process log in one burst after waiting for it.
    rows = [f"slice {index}: {len(pairs)} suite(s)", f"##[group]slice {index} (exit 0)"]
    for name, duration in pairs:
        rows.extend([f"\x1b[36mRun Test Suite: \x1b[0mres://test/{name}_test.gd",
                     f"Statistics: 1 test cases | 0 errors | 0 failures | 0 flaky | 0 skipped | 0 orphans | PASSED {duration}"])
    rows.extend([f"Overall Summary: {len(pairs)} test cases | 0 errors | 0 failures | 0 flaky | 0 skipped | 0 orphans |",
                 f"Executed test suites: ({len(pairs)}/{len(pairs)})", f"Total execution time: {total}"])
    return "\n".join(f"2026-12-14T06:25:07.6283832Z {line}" for line in rows)


def test_buffered_logs_read_each_suites_own_elapsed_time_across_slices():
    first = _log(("a", "3min 10s 8ms"), ("b", "2s 500ms"), total="3min 12s 508ms")
    second = _log(("c", "38ms"), total="38ms", index=1)
    assert swl.median_weights([first + "\n" + second]) == {
        "test/a_test.gd": 190.0, "test/b_test.gd": 2.5, "test/c_test.gd": 0.1}


def test_weights_from_separate_runs_take_the_median_and_render_the_existing_format():
    runs = [_log(("a", time), total=time) for time in ("10s 0ms", "30s 0ms", "14s 0ms")]
    w = swl.median_weights(runs)
    assert w == {"test/a_test.gd": 14.0}
    assert swl.render({"test/b_test.gd": 2.0, **w}) == '{\n"test/a_test.gd": 14.0,\n"test/b_test.gd": 2.0\n}\n'


@pytest.mark.parametrize("old,new", [
    ("Run Test Suite:", "missing"), ("Statistics:", "missing"), ("Overall Summary:", "missing"),
    ("Executed test suites:", "missing"), ("Total execution time:", "missing"),
    ("PASSED 10ms", "PASSED 900ms"), ("PASSED 10ms", "FAILED 10ms"),
    ("PASSED 10ms", "PASSED 1s junk 10ms"), ("(1/1)", "(1/2)"), ("exit 0", "exit 1"),
    ("1 suite(s)", "2 suite(s)"), ("1 suite(s)", "0 suite(s)"), ("0 errors", "1 errors"),
])
def test_bad_input_rejects_the_whole_log(old, new):
    with pytest.raises(ValueError):
        swl.suite_seconds(_log(("a", "10ms"), total="10ms").replace(old, new))


def test_duplicate_suite_and_missing_slice_are_refused():
    first = _log(("a", "10ms"), total="10ms")
    for extra in [_log(("b", "10ms"), total="10ms"), _log(("a", "10ms"), total="10ms", index=1), "slice 1: 1 suite(s)"]:
        with pytest.raises(ValueError):
            swl.suite_seconds(first + "\n" + extra)


def test_cli_refuses_partial_input_before_overwriting_weights(tmp_path, monkeypatch):
    (tmp_path / "shard.log").write_text(_log(("a", "4ms"), total="4ms").rsplit("\n", 1)[0])
    out = tmp_path / "weights.json"
    out.write_text("unchanged")
    monkeypatch.chdir(tmp_path)
    monkeypatch.setattr(sys, "argv", ["shard_weights_from_logs.py", "shard.log", "-o", str(out)])
    with pytest.raises(SystemExit) as exc:
        swl.main()
    assert exc.value.code != 0
    assert out.read_text() == "unchanged"


def test_cli_drops_suites_that_are_no_longer_on_disk(tmp_path, monkeypatch, capsys):
    (tmp_path / "test").mkdir()
    (tmp_path / "test" / "a_test.gd").write_text("")
    (tmp_path / "shard.log").write_text(_log(("a", "4s 0ms"), ("gone", "5s 0ms"), total="9s 0ms"))
    monkeypatch.chdir(tmp_path)
    monkeypatch.setattr(sys, "argv", ["shard_weights_from_logs.py", "shard.log"])
    assert swl.main() == 0
    assert capsys.readouterr().out == '{\n"test/a_test.gd": 4.0\n}\n'
