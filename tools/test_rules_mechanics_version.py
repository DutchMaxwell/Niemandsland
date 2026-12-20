"""tools/rules_mechanics_export.py refuses a registry that would roll a map's core edition back."""
from __future__ import annotations

import json
import sys
from pathlib import Path

import pytest

sys.path.insert(0, str(Path(__file__).resolve().parent))
import rules_mechanics_export as rme

VERSIONS = {"gf": "3.6.1", "gff": "3.6.1", "aof": "3.6.1", "aofs": "3.6.1", "aofr": "3.5.1"}


def _map(system, version, marker=None):
    m = {"_meta": {"system": system, "core_version": version, "faction_books": 0},
         "modeled": [], "decision": [], "common": {}, "factions": {}}
    if marker:
        m["marker"] = marker
    return m


def _run(monkeypatch, root, committed, generated, check=False, differ=()):
    out = root / "out"
    out.mkdir(parents=True)
    for system in rme.SYSTEMS:
        path = out / ("rules_mechanics_%s.json" % system)
        path.write_text(json.dumps(_map(system, committed[system], "old" if system in differ else None), indent=1) + "\n")
    before = {p.name: p.read_bytes() for p in out.iterdir()}

    def build(registry, system, sibling_maps=None):
        return _map(system, generated[system])

    monkeypatch.setattr(rme, "build_system_map", build)
    argv = ["rules_mechanics_export.py", "--registry", str(root), "--out", str(out)]
    if check:
        argv.append("--check")
    monkeypatch.setattr(sys, "argv", argv)
    rc = rme.main()
    after = {p.name: p.read_bytes() for p in out.iterdir()}
    return out, rc, before, after


def test_rejects_older_registry_before_writing(monkeypatch, tmp_path, capsys):
    generated = dict(VERSIONS, aof="3.6.0")
    _out, rc, _before, _after = _run(monkeypatch, tmp_path / "check", VERSIONS, generated, check=True)
    text = capsys.readouterr()
    diagnostic = (text.out + text.err).lower()
    assert rc == 1
    assert "downgrade" in diagnostic and "aof" in diagnostic and "3.6.1" in diagnostic and "3.6.0" in diagnostic

    _out, rc, before, after = _run(monkeypatch, tmp_path / "write", VERSIONS, generated, differ=("gf",))
    assert rc == 1
    assert before == after


@pytest.mark.parametrize("old,new,expected", [("3.6.1", "3.6.1", 0), ("3.6.9", "3.6.10", 0), ("3.6.10", "3.6.9", 1)])
def test_numeric_dotted_version_order(monkeypatch, tmp_path, old, new, expected):
    committed = dict(VERSIONS, aof=old)
    generated = dict(VERSIONS, aof=new)
    _out, rc, _before, _after = _run(monkeypatch, tmp_path, committed, generated)
    assert rc == expected


@pytest.mark.parametrize("bad", ["3.x.1", "3.6.1-beta", "3..1", ""])
def test_malformed_versions_are_refused_without_writing(monkeypatch, tmp_path, capsys, bad):
    generated = dict(VERSIONS, aof=bad)
    _out, rc, before, after = _run(monkeypatch, tmp_path, VERSIONS, generated)
    text = capsys.readouterr()
    diagnostic = (text.out + text.err).lower()
    assert rc == 1 and before == after
    assert "malformed" in diagnostic and "aof" in diagnostic and repr(bad) in diagnostic


def test_malformed_committed_version_is_refused_in_check_mode(monkeypatch, tmp_path, capsys):
    committed = dict(VERSIONS, aof="3.x.1")
    _out, rc, before, after = _run(monkeypatch, tmp_path, committed, VERSIONS, check=True)
    text = capsys.readouterr()
    diagnostic = (text.out + text.err).lower()
    assert rc == 1 and before == after
    assert "malformed" in diagnostic and "aof" in diagnostic and "3.6.1" in diagnostic
