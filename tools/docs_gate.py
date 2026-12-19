#!/usr/bin/env python3
"""Docs drift gate: the living docs may not name code files or switches the repository no longer has.
Counts and rules editions are checked by tools/docs_claims_gate.py.

Two checks, each a pure function so its test can plant a fault (tools/docs_gate_test.py):

1. Names. Every backticked code file name in a living doc exists: a path (`scripts/main.gd`,
   also `src/acts.rs` as a path suffix) or a bare file name (`main.gd`) somewhere in the tree.
   Known stale names wait in tools/docs_gate_baseline.txt; that list may only shrink, so an
   entry that is no longer stale is an error too (delete its line).
2. Switches. docs/one_core/SWITCHES.md has a row for every NML_ environment read in the door
   files, every live row is still read in scripts/, a RETIRED row is read nowhere, and the
   choice rows match CHOICE_KINDS in scripts/solo/core_activation.gd.

Usage: python3 tools/docs_gate.py   (from the repository root; exit 1 on any drift)
"""
from __future__ import annotations

import os
import re
import subprocess
import sys

CODE_EXT = (".gd", ".rs", ".py", ".sh", ".tscn", ".gdshader")
BASELINE = "tools/docs_gate_baseline.txt"
SWITCHES = "docs/one_core/SWITCHES.md"
# The files SWITCHES.md documents ("Keeping this list true"); solo_controller.gd for one switch only.
DOOR_FILES = ("scripts/solo/core_activation.gd", "scripts/solo/core_slice.gd",
              "scripts/solo/core_shadow.gd", "scripts/solo/battle_sim.gd")
EXTRA_READS = {"scripts/solo/solo_controller.gd": ("NML_CORE_SELFCHECK",)}
CHOICE_PREFIX = "NML_ONE_CORE_CHOICE_"

NAME_RE = re.compile(r"`(?:res://)?([\w./-]+?(?:" + "|".join(re.escape(e) for e in CODE_EXT) + r"))(?::[\d,–-]+)?`")
READ_RE = re.compile(r'OS\.get_environment\("(NML_[A-Z0-9_]+)(%s)?"')
ROW_RE = re.compile(r"^\| `(NML_[A-Z0-9_]+)` \|([^|]*)\|", re.M)


def living_docs(tracked: list[str]) -> list[str]:
    """Root and docs/ Markdown, without the changelog and the historical plans/archive folders."""
    return sorted(f for f in tracked if f.endswith(".md") and ("/" not in f or f.startswith("docs/"))
                  and f != "CHANGELOG.md" and not f.startswith(("docs/plans/", "docs/archive/")))


def stale_names(docs: dict[str, str], tracked: list[str]) -> list[tuple[str, str]]:
    """(doc, name) for every backticked code file name that names no tracked file."""
    bases = {os.path.basename(f) for f in tracked}
    paths = set(tracked)
    out: list[tuple[str, str]] = []
    for doc, text in docs.items():
        for name in sorted(set(NAME_RE.findall(text))):
            if "/" in name:
                rel = os.path.normpath(os.path.join(os.path.dirname(doc), name))
                ok = name in paths or rel in paths or any(f.endswith("/" + name) for f in tracked)
            else:
                ok = name in bases
            if not ok:
                out.append((doc, name))
    return out


def switch_errors(switches_md: str, reads: dict[str, str], scripts_text: str, choice_kinds: list[str]) -> list[str]:
    """Rows of SWITCHES.md against the env reads: `reads` maps each door file to its text."""
    rows = {name: "RETIRED" in cells for name, cells in ROW_RE.findall(switches_md)}
    read_names, prefixes = set(), set()
    for path, text in reads.items():
        for name, fmt in READ_RE.findall(text):
            if path in EXTRA_READS and name not in EXTRA_READS[path]:
                continue
            (prefixes if fmt else read_names).add(name)
    everywhere = {n for n, _ in READ_RE.findall(scripts_text)}
    errs = [f"{SWITCHES}: no row for the read of {n}" for n in sorted(read_names - rows.keys())]
    errs += [f"{SWITCHES}: no row for the reads named {p}<KIND>" for p in sorted(prefixes)
             if not any(r.startswith(p) for r in rows)]
    for name, retired in sorted(rows.items()):
        live = name in everywhere or any(name.startswith(p) for p in prefixes)
        if retired and live:
            errs.append(f"{SWITCHES}: {name} is marked RETIRED but scripts/ still reads it")
        if not retired and not live:
            errs.append(f"{SWITCHES}: {name} is not read in scripts/ any more (mark it RETIRED or drop the row)")
    tabled = {r[len(CHOICE_PREFIX):].lower() for r, retired in rows.items() if r.startswith(CHOICE_PREFIX) and not retired}
    if tabled != set(choice_kinds):
        errs.append(f"{SWITCHES}: choice rows {sorted(tabled)} differ from CHOICE_KINDS {sorted(choice_kinds)}")
    return errs


def _read(path: str) -> str:
    with open(path, encoding="utf-8") as fh:
        return fh.read()


def main() -> int:
    tracked = subprocess.run(["git", "ls-files"], capture_output=True, text=True, check=True).stdout.split()
    docs = {d: _read(d) for d in living_docs(tracked)}
    baseline = {tuple(line.split("\t")) for line in _read(BASELINE).splitlines() if line and not line.startswith("#")}
    stale = set(stale_names(docs, tracked))
    errs = [f"{d}: `{n}` names no file in the repository" for d, n in sorted(stale - baseline)]
    errs += [f"{BASELINE}: `{n}` in {d} is no longer stale; delete the line" for d, n in sorted(baseline - stale)]
    door = {p: _read(p) for p in DOOR_FILES + tuple(EXTRA_READS)}
    scripts = "\n".join(_read(f) for f in tracked if f.startswith("scripts/") and f.endswith(".gd"))
    kinds = re.search(r"const CHOICE_KINDS := \[([^\]]*)\]", door[DOOR_FILES[0]])
    errs += switch_errors(docs[SWITCHES], door, scripts, re.findall(r'"(\w+)"', kinds.group(1) if kinds else ""))
    for e in errs:
        print(f"::error::docs drift: {e}")
    print(f"docs_gate: {len(docs)} docs, {len(stale)} stale names ({len(baseline)} in the baseline), "
          f"{len(errs)} errors")
    return 1 if errs else 0


if __name__ == "__main__":
    sys.exit(main())
