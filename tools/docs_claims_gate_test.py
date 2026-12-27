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


def test_release_text_relative_links_fail():
    text = ("## [1.0.0]\n"
            "[docs](docs/KNOWN_ISSUES.md) [anchor](#download) [readme](README.md) "
            "[up](../x.md) [here](./y.md)\n")
    errs, count, label = gate.release_text_errors(text, "1.0.0")
    assert label == "1.0.0" and count == len(text)
    assert len(errs) == 5
    assert all("CHANGELOG.md:2" in e and "full https address" in e for e in errs)


def test_release_text_main_branch_links_fail():
    text = ("## [1.0.0]\n"
            "[a](https://github.com/x/y/blob/main/docs/a.md)\n"
            "[b](https://github.com/x/y/tree/main/docs)\n")
    errs, count, label = gate.release_text_errors(text, "1.0.0")
    assert label == "1.0.0" and count == len(text)
    assert len(errs) == 2 and "CHANGELOG.md:2" in errs[0] and "CHANGELOG.md:3" in errs[1]
    assert all("release tag" in e for e in errs)


def test_release_text_length_limit_fails():
    head = "## [1.0.0]\n"
    text = head + "x" * (gate.RELEASE_LIMIT - len(head) + 1)
    errs, count, label = gate.release_text_errors(text, "1.0.0")
    assert label == "1.0.0" and count == len(text) == gate.RELEASE_LIMIT + 1
    assert len(errs) == 1 and "CHANGELOG.md:1" in errs[0] and "125,000" in errs[0]


def test_release_text_full_links_and_version_section_pass():
    section = "## [1.0.0]\n[ok](https://github.com/x/y/blob/v1.0.0/docs/a.md)\n"
    text = "## [Unreleased]\n[old](docs/old.md)\n\n" + section
    errs, count, label = gate.release_text_errors(text, "1.0.0")
    assert errs == [] and label == "1.0.0" and count == len(section)


def test_release_text_unreleased_fallback_fails_on_relative_link():
    text = "## [Unreleased]\n[docs](docs/a.md)\n"
    errs, count, label = gate.release_text_errors(text, "9.9.9")
    assert label == "Unreleased" and count == len(text)
    assert len(errs) == 1 and "CHANGELOG.md:2" in errs[0]


def test_release_text_ignores_code_spans_and_fences():
    text = ("## [1.0.0]\n"
            "Inline `[docs](docs/a.md)` and ``[x](#anchor)``.\n"
            "```\n[docs](docs/b.md)\nhttps://github.com/x/y/blob/main/docs/c.md\n```\n"
            "[real](https://github.com/x/y/blob/v1.0.0/docs/d.md)\n")
    errs, count, label = gate.release_text_errors(text, "1.0.0")
    assert errs == [] and label == "1.0.0" and count == len(text)
    errs, _, _ = gate.release_text_errors(text + "[bad](docs/e.md)\n", "1.0.0")
    assert len(errs) == 1 and "CHANGELOG.md:8" in errs[0]
