"""tools/docs_claims_gate.py: a stale count, a wrong edition and a reworded claim fail; the repository passes."""
import importlib.util
import os
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
_spec = importlib.util.spec_from_file_location("docs_claims_gate", Path(__file__).with_name("docs_claims_gate.py"))
gate = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(gate)

CLAIMS = [("a.md", r"(\d+) suites", "suites"), ("a.md", r"plays (\d+\.\d+\.\d+)", "edition")]


def test_claims_within_tolerance_pass_and_stale_ones_fail():
    live = {"suites": 1000, "edition": "3.6.1"}
    assert gate.claim_errors({"a.md": "1040 suites, plays 3.6.1"}, CLAIMS, live) == []
    errs = gate.claim_errors({"a.md": "900 suites, plays 3.5.1"}, CLAIMS, live)
    assert len(errs) == 2 and "more than 5% off" in errs[0] and "mechanics map says 3.6.1" in errs[1]


def test_reworded_claim_fails():
    errs = gate.claim_errors({"a.md": "plays 3.6.1"}, CLAIMS, {"suites": 1, "edition": "3.6.1"})
    assert len(errs) == 1 and "is gone" in errs[0]


def test_repository_is_clean():
    cwd = os.getcwd()
    os.chdir(ROOT)
    try:
        assert gate.main() == 0
    finally:
        os.chdir(cwd)
