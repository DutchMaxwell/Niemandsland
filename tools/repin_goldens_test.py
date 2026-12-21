"""Tests for tools/repin_goldens.py: re-pin only the gf registry provenance hash."""
import hashlib
import importlib.util
from pathlib import Path

import pytest

HERE = Path(__file__).resolve().parent
TOOL = HERE / "repin_goldens.py"


def _tool():
    assert TOOL.is_file(), f"missing {TOOL.name}"
    spec = importlib.util.spec_from_file_location("repin_goldens", TOOL)
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod


def _fixture_text(system, digest, marker):
    return (
        "{\n"
        " \"provenance\": {\n"
        f"  \"registry_system\": \"{system}\",\n"
        f"  \"registry_sha256\": \"{digest}\"\n"
        " },\n"
        f" \"cases\": [{{\"marker\": \"{marker}\"}}]\n"
        "}\n"
    )


def _write_tree(root, stale="a" * 64, map_bytes=b'{"common": {}}\n', system="gf"):
    map_path = root / "assets/solo/rules_mechanics_gf.json"
    map_path.parent.mkdir(parents=True)
    map_path.write_bytes(map_bytes)
    fixtures = root / "test/fixtures/one_core"
    fixtures.mkdir(parents=True)
    a = fixtures / "golden_a.json"
    b = fixtures / "golden_b.json"
    plain = fixtures / "golden_plain.json"
    a.write_text(_fixture_text(system, stale, "a"), encoding="utf-8")
    b.write_text(_fixture_text(system, stale, "b"), encoding="utf-8")
    plain.write_text('{\n "cases": []\n}\n', encoding="utf-8")
    digest = hashlib.sha256(map_bytes).hexdigest()
    return map_path, a, b, plain, digest


def test_stale_fixtures_reports_the_old_pin_without_writing(tmp_path):
    mod = _tool()
    _, a, b, _, digest = _write_tree(tmp_path)
    before = a.read_bytes()
    assert mod.stale_fixtures(tmp_path) == [(a, "a" * 64), (b, "a" * 64)]
    assert a.read_bytes() == before
    assert mod.map_digest(tmp_path) == digest


def test_repin_rewrites_only_the_registry_hash_in_every_gf_golden(tmp_path):
    mod = _tool()
    _, a, b, plain, digest = _write_tree(tmp_path)
    before_a = a.read_text(encoding="utf-8")
    before_b = b.read_text(encoding="utf-8")
    before_plain = plain.read_bytes()
    changed = mod.repin(tmp_path)
    assert changed == [a, b]
    assert a.read_text(encoding="utf-8") == before_a.replace("a" * 64, digest)
    assert b.read_text(encoding="utf-8") == before_b.replace("a" * 64, digest)
    assert plain.read_bytes() == before_plain
    assert mod.stale_fixtures(tmp_path) == []
    assert mod.repin(tmp_path) == []


def test_repin_refuses_a_fixture_pinned_to_another_system(tmp_path):
    mod = _tool()
    _, a, _, _, _ = _write_tree(tmp_path, system="aof")
    before = a.read_bytes()
    with pytest.raises(SystemExit, match="aof"):
        mod.repin(tmp_path)
    assert a.read_bytes() == before


def test_missing_map_is_refused(tmp_path):
    mod = _tool()
    with pytest.raises(SystemExit, match="rules_mechanics_gf"):
        mod.map_digest(tmp_path)


def test_committed_goldens_pin_the_current_gf_map():
    mod = _tool()
    stale = mod.stale_fixtures(HERE.parent)
    assert stale == [], (
        "golden provenance is stale; run `python3 tools/repin_goldens.py` to refresh: "
        + ", ".join(str(p.relative_to(HERE.parent)) for p, _ in stale)
    )
