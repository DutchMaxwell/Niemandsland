"""The game-identity gate (tools/game_identity_gate.py) must be able to FAIL: it is the RED of every
training-speed change ("same seeds -> same games")."""

import json
import os
import subprocess
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "tools"))

import game_identity_gate as gate  # noqa: E402


def _game(root: Path, name: str, **fields) -> None:
    d = root / name
    d.mkdir(parents=True)
    rec = {"winner": "p1", "rounds_log": [{"vp": [1, 0]}], "wall_seconds": 1.5, "core_commit": "aaa", **fields}
    (d / "gen0_s27_d827.json").write_text(json.dumps(rec))


def test_identical_games_pass_even_when_wall_clock_and_commit_differ(tmp_path):
    _game(tmp_path / "a", "g0")
    _game(tmp_path / "b", "g0", wall_seconds=9.0, core_commit="bbb")
    assert gate.main(["x", str(tmp_path / "a"), str(tmp_path / "b")]) == 0


def test_a_changed_game_fails_the_gate(tmp_path):
    _game(tmp_path / "a", "g0")
    _game(tmp_path / "b", "g0", winner="p2")
    assert gate.main(["x", str(tmp_path / "a"), str(tmp_path / "b")]) == 1


def test_nothing_comparable_fails_too(tmp_path):
    (tmp_path / "a").mkdir()
    (tmp_path / "b").mkdir()
    assert gate.main(["x", str(tmp_path / "a"), str(tmp_path / "b")]) == 1


SYSTEMS = ["gf", "aof", "gff", "aofs", "aofr"]
REPO = Path(__file__).resolve().parents[4]


def _five(root: Path) -> None:
    for sys_name in SYSTEMS:
        _game(root, f"g_{sys_name}_0")


def _strict(tmp_path) -> int:
    return gate.main(["x", str(tmp_path / "a"), str(tmp_path / "b"), "--strict"])


def test_skirmish_missing_pair(tmp_path):
    # one surviving GFF match, the AoFS match is gone from side b: the legacy call compares only the survivor and passes
    _game(tmp_path / "a", "g_gff_0")
    _game(tmp_path / "a", "g_aofs_0")
    _game(tmp_path / "b", "g_gff_0")
    assert gate.main(["x", str(tmp_path / "a"), str(tmp_path / "b")]) == 0
    assert _strict(tmp_path) == 1


def test_strict_passes_five_identical_systems(tmp_path):
    _five(tmp_path / "a")
    _five(tmp_path / "b")
    assert _strict(tmp_path) == 0


def test_strict_fails_a_changed_spin_off_winner(tmp_path):
    _five(tmp_path / "a")
    for sys_name in SYSTEMS:
        _game(tmp_path / "b", f"g_{sys_name}_0", **({"winner": "p2"} if sys_name == "gff" else {}))
    assert _strict(tmp_path) == 1


def test_strict_fails_an_extra_game_and_an_empty_side(tmp_path):
    _five(tmp_path / "a")
    _five(tmp_path / "b")
    _game(tmp_path / "b", "g_aofr_1")
    assert _strict(tmp_path) == 1
    (tmp_path / "c").mkdir()
    assert gate.main(["x", str(tmp_path / "a"), str(tmp_path / "c"), "--strict"]) == 1


def test_strict_keys_by_file_name_too(tmp_path):
    _game(tmp_path / "a", "g_aof_0")
    d = tmp_path / "b" / "g_aof_0"
    d.mkdir(parents=True)
    (d / "gen0_s28_d828.json").write_text((tmp_path / "a" / "g_aof_0" / "gen0_s27_d827.json").read_text())
    assert gate.main(["x", str(tmp_path / "a"), str(tmp_path / "b")]) == 0
    assert _strict(tmp_path) == 1


def test_an_unknown_flag_is_refused(tmp_path):
    _five(tmp_path / "a")
    _five(tmp_path / "b")
    assert gate.main(["x", str(tmp_path / "a"), str(tmp_path / "b"), "--strcit"]) == 2


def _soak(tmp_path, env: dict, n: int) -> subprocess.CompletedProcess:
    full = {k: v for k, v in os.environ.items() if not k.startswith(("LISTS_", "SIZES", "SYSTEMS"))}
    full.update({"DRY_RUN": "1", "OUT": str(tmp_path / "out"), **env})
    return subprocess.run(["bash", str(REPO / "tools" / "table_census_soak.sh"), str(n)], env=full,
                          capture_output=True, text=True, timeout=60)


def test_missing_gff_directory(tmp_path):
    r = _soak(tmp_path, {"SYSTEMS": "gff", "LISTS_GFF": str(tmp_path / "absent")}, 1)
    assert r.returncode == 2, r.stdout + r.stderr
    assert "gff" in r.stderr and str(tmp_path / "absent") in r.stderr and "_1000.json" in r.stderr
    assert "[soak] game" not in r.stdout


def test_five_systems_give_five_distinct_dry_legs(tmp_path):
    env = {"SYSTEMS": " ".join(SYSTEMS), "SIZES": "1000", "SIZES_GFF": "400"}
    for sys_name in SYSTEMS:
        d = tmp_path / sys_name
        d.mkdir()
        size = env.get(f"SIZES_{sys_name.upper()}", "1000")
        for stem in ("first", "second"):
            (d / f"{stem}_{size}.json").write_text("{}")
        env[f"LISTS_{sys_name.upper()}"] = str(d)
    r = _soak(tmp_path, env, 5)
    assert r.returncode == 0, r.stderr
    legs = [line for line in r.stdout.splitlines() if line.startswith("[soak] game")]
    assert [line.split("(")[1].split(")")[0] for line in legs] == [
        "gf 1000 pts", "aof 1000 pts", "gff 400 pts", "aofs 1000 pts", "aofr 1000 pts"]
    for sys_name, line in zip(SYSTEMS, legs):
        assert str(tmp_path / sys_name) + "/" in line
