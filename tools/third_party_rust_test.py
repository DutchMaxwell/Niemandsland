"""Tests for tools/third_party_rust.py: core/THIRD_PARTY_RUST.md must match core/Cargo.lock and the manifests."""
import os
import shutil
import sys
from pathlib import Path

import pytest

sys.path.insert(0, str(Path(__file__).resolve().parent))
import third_party_rust as tpr  # noqa: E402


def test_the_committed_list_matches_its_inputs():
    assert tpr.main(["third_party_rust.py", "check-inputs"]) == 0


def test_a_changed_lockfile_makes_the_list_stale(tmp_path):
    for rel in tpr.INPUTS:
        dst = tmp_path / rel
        dst.parent.mkdir(parents=True, exist_ok=True)
        shutil.copy(tpr.ROOT / rel, dst)
    same = tpr.inputs_digest(tmp_path)
    assert same == tpr.inputs_digest()
    lock = tmp_path / "core" / "Cargo.lock"
    lock.write_text(lock.read_text() + "\n# a new crate\n")
    assert tpr.inputs_digest(tmp_path) != same


def _pkg(name, proc_macro=False, license="MIT"):
    kind = ["proc-macro"] if proc_macro else ["lib"]
    return {"id": name, "name": name, "version": "1.0.0", "license": license, "repository": None,
            "targets": [{"kind": kind}]}


def _dep(name, kind=None):
    return {"pkg": name, "dep_kinds": [{"kind": kind, "target": None}]}


def test_only_linked_crates_are_listed():
    meta = {
        "packages": [_pkg("ours"), _pkg("lib_a"), _pkg("lib_b"), _pkg("macro", proc_macro=True),
                     _pkg("macro_dep"), _pkg("build_only"), _pkg("dev_only"), _pkg("member")],
        "workspace_members": ["ours", "member"],
        "resolve": {"root": "ours", "nodes": [
            {"id": "ours", "deps": [_dep("lib_a"), _dep("macro"), _dep("build_only", "build"),
                                    _dep("dev_only", "dev"), _dep("member")]},
            {"id": "lib_a", "deps": [_dep("lib_b")]},
            {"id": "lib_b", "deps": []},
            {"id": "macro", "deps": [_dep("macro_dep")]},
            {"id": "macro_dep", "deps": []},
            {"id": "build_only", "deps": []},
            {"id": "dev_only", "deps": []},
            {"id": "member", "deps": []},
        ]},
    }
    assert sorted(tpr.shipped_crates(meta)) == ["lib_a", "lib_b"]


def test_a_crate_without_licence_metadata_is_marked_missing():
    meta = {"packages": [_pkg("ours"), _pkg("bare", license=None)], "workspace_members": ["ours"],
            "resolve": {"root": "ours", "nodes": [{"id": "ours", "deps": [_dep("bare")]},
                                                  {"id": "bare", "deps": []}]}}
    table = tpr.rows({"x86_64-unknown-linux-gnu": meta})
    assert [(r["name"], r["license"]) for r in table] == [("bare", "MISSING")]


@pytest.mark.skipif(not (os.environ.get("NML_CARGO") or shutil.which("cargo")), reason="needs cargo")
def test_a_fresh_generate_equals_the_committed_list():
    assert tpr.main(["third_party_rust.py", "check"]) == 0
