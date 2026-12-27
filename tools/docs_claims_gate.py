#!/usr/bin/env python3
"""Docs claims gate: the counts and rules editions the living docs state must match the tree.

Each claim in CLAIMS is a sentence pattern with one number in it. A count may lag the live count
by TOLERANCE, so that adding a suite does not turn an unrelated pull request red; a rules edition
must equal `_meta.core_version` of the system's mechanics map. A claim whose sentence was
reworded no longer matches its pattern and fails: update the pattern with it. File names and
switches are checked by tools/docs_gate.py; the checks here are tested by
tools/docs_claims_gate_test.py.

The CHANGELOG section for `config/version` (or `[Unreleased]`) may not hold relative links, may
not link to `main` and must stay at most 125,000 characters; code spans and fenced blocks are not links.

Usage: python3 tools/docs_claims_gate.py   (from the repository root; exit 1 on any drift)
"""
from __future__ import annotations

import json
import os
import re
import subprocess
import sys
from collections.abc import Callable

# A count may lag the tree by this fraction (5 %); a stale count beyond it fails.
TOLERANCE = 0.05
RELEASE_LIMIT = 125_000
LINK_RE = re.compile(r"\]\(([^)\n]*)\)")
MAIN_RE = re.compile(r"/(?:blob|tree)/main(?:/|$)")
FENCE_RE = re.compile(r"^ {0,3}(`{3,}|~{3,})")
CODE_SPAN_RE = re.compile(r"(?<!`)(`+)(?!`)(.*?)(?<!`)\1(?!`)", re.S)


def _mask_code(text: str) -> str:
    """Blank fenced code blocks and code spans, keeping newlines so line numbers stay true."""
    out, fence = [], ""
    for line in text.splitlines(keepends=True):
        m = FENCE_RE.match(line)
        if fence or m:
            if m and (not fence or (m.group(1)[0] == fence[0] and len(m.group(1)) >= len(fence))):
                fence = "" if fence else m.group(1)
            out.append(re.sub(r"[^\n]", " ", line))
        else:
            out.append(line)
    return CODE_SPAN_RE.sub(lambda m: re.sub(r"[^\n]", " ", m.group(0)), "".join(out))


def release_section(changelog: str, version: str) -> tuple[str, int, str]:
    """The section the release job extracts, with its heading line and label; [Unreleased] is the fallback."""
    for label in (version, "Unreleased"):
        if not label:
            continue
        m = re.search(rf"^## \[{re.escape(label)}\]", changelog, re.M)
        if m is None:
            continue
        nxt = re.search(r"^## \[", changelog[m.end():], re.M)
        end = m.end() + nxt.start() if nxt else len(changelog)
        return changelog[m.start():end], changelog.count("\n", 0, m.start()) + 1, label
    return "", 1, ""


def release_text_errors(changelog: str, version: str) -> tuple[list[str], int, str]:
    """Errors in the release section, its character count and label."""
    section, heading, label = release_section(changelog, version)
    if not section:
        return [f"CHANGELOG.md: no section for [{version}] or [Unreleased]"], 0, ""
    errs: list[str] = []
    masked = _mask_code(section)
    for m in LINK_RE.finditer(masked):
        raw = m.group(1).strip()
        target = raw[1:raw.index(">")] if raw.startswith("<") and ">" in raw else (raw.split()[0] if raw else "")
        line = heading + masked.count("\n", 0, m.start())
        if not re.match(r"https?://", target):
            errs.append(f"CHANGELOG.md:{line}: relative link ({target}); write a full https address instead")
        elif MAIN_RE.search(target):
            errs.append(f"CHANGELOG.md:{line}: link to the main branch ({target}); write the address with the release tag instead")
    if len(section) > RELEASE_LIMIT:
        errs.append(f"CHANGELOG.md:{heading}: release section [{label}] has {len(section):,} characters; "
                    f"GitHub allows at most {RELEASE_LIMIT:,}; shorten it")
    return errs, len(section), label


def claim_errors(docs: dict[str, str], claims: list[tuple[str, str, str]], live: dict[str, int | str]) -> list[str]:
    """Each claim (doc, pattern with one group, key) must match and agree with live[key]."""
    errs = []
    for doc, pattern, key in claims:
        found = re.findall(pattern, docs.get(doc, ""))
        if not found:
            errs.append(f"{doc}: the claim /{pattern}/ ({key}) is gone; reworded? update CLAIMS in tools/docs_claims_gate.py")
        for raw in found:
            want = live[key]
            if isinstance(want, int):
                have = int(raw.replace(",", ""))
                if abs(have - want) > TOLERANCE * want:
                    errs.append(f"{doc}: says {raw} for {key}, the tree has {want} (more than {TOLERANCE:.0%} off)")
            elif raw != want:
                errs.append(f"{doc}: says {raw} for {key}, the mechanics map says {want}")
    return errs


# (doc, regex with ONE group, live key). Counts allow TOLERANCE; editions must match exactly.
CLAIMS: list[tuple[str, str, str]] = [
    ("PROJECT_STATUS.md", r"\*\*([\d,]+) test functions\*\* across \*\*", "gd_test_funcs"),
    ("PROJECT_STATUS.md", r"across \*\*([\d,]+) suites\*\*", "gd_suites"),
    ("PROJECT_STATUS.md", r"`test/e2e/`, \*\*(\d+) suites", "e2e_suites"),
    ("PROJECT_STATUS.md", r"\*\*(\d+) pytest files\*\*", "py_files"),
    ("PROJECT_STATUS.md", r"`relay/` \(\*\*(\d+) test functions", "relay_tests"),
    ("PROJECT_STATUS.md", r"across (\d+) pytest files, \d+ in", "relay_files"),
    ("docs/ARCHITECTURE.md", r"\((\d+) pytest files, run by CI", "py_files"),
    ("docs/DEVELOPMENT.md", r"holds (\d+) pytest files", "py_files"),
    ("docs/TESTING.md", r"(\d+) `#\[test\]` in `core/nml-core`", "rust_core_tests"),
    ("docs/TESTING.md", r"(\d+) `test_\*\.py` files", "py_files"),
    ("docs/TESTING.md", r"with (\d+) tests in `core/nml-core-py", "py_tests"),
    ("docs/TESTING.md", r"(\d+) suites with \d+ `test_` functions", "gd_suites"),
    ("docs/TESTING.md", r"suites with (\d+) `test_` functions", "gd_test_funcs"),
    ("docs/TESTING.md", r"(\d+) suites in `test/one_core/`", "one_core_suites"),
    ("docs/TESTING.md", r"(\d+) fixtures in `test/fixtures/one_core/`", "one_core_fixtures"),
    ("docs/TESTING.md", r"(\d+) suites in `test/e2e/`", "e2e_suites"),
    ("docs/TESTING.md", r"(\d+) tests in `relay/test_relay_server.py`", "relay_server_tests"),
    ("docs/RULES_PIPELINE.md", r"\((\d+) `#\[test\]` functions in `nml-core`\)", "rust_core_tests"),
    ("docs/RULES_PIPELINE.md", r"`test/fixtures/one_core/` \((\d+) files\)", "one_core_fixtures"),
    ("docs/RULES_PIPELINE.md", r"`test/one_core/` \((\d+) gdUnit suites\)", "one_core_suites"),
    ("docs/RULES_PIPELINE.md", r"Today: (\d+\.\d+\.\d+) for gf, aof, gff and aofs", "edition_gf"),
    ("docs/RULES_PIPELINE.md", r"and (\d+\.\d+\.\d+) for aofr", "edition_aofr"),
    ("README.md", r"Firefight and Skirmish use (\d+\.\d+\.\d+)", "edition_gff"),
    ("README.md", r"Regiments uses (\d+\.\d+\.\d+)", "edition_aofr"),
    ("PROJECT_STATUS.md", r"`_meta\.core_version` (\d+\.\d+\.\d+) since", "edition_gf"),
    ("PROJECT_STATUS.md", r"Firefight and Skirmish play the (\d+\.\d+\.\d+) core rules", "edition_aofs"),
    ("PROJECT_STATUS.md", r"Regiments stays on (\d+\.\d+\.\d+)", "edition_aofr"),
    ("docs/GETTING_STARTED.md", r"Regiments still plays (\d+\.\d+\.\d+)", "edition_aofr"),
    ("docs/KNOWN_ISSUES.md", r"Regiments still plays rules (\d+\.\d+\.\d+)", "edition_aofr"),
]


def _read(path: str) -> str:
    with open(path, encoding="utf-8") as fh:
        return fh.read()


def live_values(tracked: list[str]) -> dict[str, int | str]:
    """The counts and editions the CLAIMS are compared with, from the tracked tree."""
    def files(pred: Callable[[str], bool]) -> list[str]:
        return [f for f in tracked if pred(f)]

    def count(paths: list[str], pattern: str) -> int:
        return sum(len(re.findall(pattern, _read(p), re.M)) for p in paths)

    suites = files(lambda f: f.startswith("test/") and f.endswith("_test.gd"))
    py = files(lambda f: f.startswith("core/nml-core-py/tests/python/") and f.endswith(".py"))
    relay = files(lambda f: re.fullmatch(r"relay/test_[^/]*\.py", f) is not None)
    out: dict[str, int | str] = {
        "gd_suites": len(suites),
        "gd_test_funcs": count(suites, r"^\s*func test_"),
        "e2e_suites": sum(f.startswith("test/e2e/") for f in suites),
        "one_core_suites": sum(f.startswith("test/one_core/") for f in suites),
        "one_core_fixtures": len(files(lambda f: f.startswith("test/fixtures/one_core/"))),
        "py_files": sum(os.path.basename(f).startswith("test_") for f in py),
        "py_tests": count(py, r"^\s*def test_"),
        "relay_files": len(relay),
        "relay_tests": count(relay, r"^\s*(?:async )?def test_"),
        "relay_server_tests": count(["relay/test_relay_server.py"], r"^\s*(?:async )?def test_"),
        "rust_core_tests": count(files(lambda f: f.startswith("core/nml-core/") and f.endswith(".rs")), r"#\[test\]"),
    }
    for system in ("gf", "aof", "gff", "aofs", "aofr"):
        out["edition_" + system] = json.loads(_read(f"assets/solo/rules_mechanics_{system}.json"))["_meta"]["core_version"]
    return out


def main() -> int:
    tracked = subprocess.run(["git", "ls-files"], capture_output=True, text=True, check=True).stdout.split()
    docs = {doc: _read(doc) for doc in sorted({c[0] for c in CLAIMS})}
    errs = claim_errors(docs, CLAIMS, live_values(tracked))
    version = re.search(r'^config/version="([^"]+)"', _read("project.godot"), re.M)
    release_errs, count, label = release_text_errors(_read("CHANGELOG.md"), version.group(1) if version else "")
    for e in errs + release_errs:
        print(f"::error::docs drift: {e}")
    print(f"release text section [{label or 'none'}]: {count:,} characters (limit {RELEASE_LIMIT:,})")
    print(f"docs_claims_gate: {len(CLAIMS)} claims in {len(docs)} docs, {len(release_errs)} release errors, {len(errs)} errors")
    return 1 if errs or release_errs else 0


if __name__ == "__main__":
    sys.exit(main())
