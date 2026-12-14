#!/usr/bin/env python3
"""Regenerate test/shard_weights.json from downloaded gdUnit4 shard job logs.

  gh api repos/<owner>/<repo>/actions/jobs/<job id>/logs > shard3.log      (one per shard job)
  shard_weights_from_logs.py shard*.log [-o test/shard_weights.json]

Use complete successful first-attempt job logs. Each process prints its log after it finishes,
so only gdUnit's own elapsed fields measure suite time. Take the median across runs. Drop paths
missing on disk unless --keep-missing is set. Output format matches the
existing file: sorted keys, one decimal, minimum 0.1.
"""
import argparse
import os
import re
import statistics
import sys
from pathlib import Path

ANSI = re.compile(r"\x1b\[[0-9;]*[mK]")
STAMP = re.compile(r"^\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d(?:\.\d+)?Z ")
ELAPSED = re.compile(r"(?:(?:(?:(\d+)h )?(\d+)min )?(\d+)s )?(\d+)ms")
COUNTS = r"(\d+) test cases \| 0 errors \| 0 failures \| \d+ flaky \| \d+ skipped \| \d+ orphans \|"


def milliseconds(value):
    match = ELAPSED.fullmatch(value)
    if not match:
        raise ValueError(f"invalid elapsed time {value!r}")
    h, m, s, ms = map(int, match.groups("0"))
    if h >= 24 or m >= 60 or s >= 60 or ms >= 1000:
        raise ValueError(f"elapsed time out of range {value!r}")
    return ((h * 60 + m) * 60 + s) * 1000 + ms


def suite_seconds(text):
    """Validate each process independently before accepting the whole job."""
    results, expected, declared = {}, {}, set()
    path = None
    pending = count = cases = total = 0
    summary = executed = False
    for raw in text.splitlines():
        line = STAMP.sub("", ANSI.sub("", raw).lstrip("\ufeff")).strip()
        if m := re.fullmatch(r"slice (\d+): (\d+) suite\(s\)", line):
            if m[1] in declared or not int(m[2]):
                raise ValueError("duplicate or empty slice")
            declared.add(m[1])
            expected[m[1]] = int(m[2])
        elif line.startswith("##[group]slice "):
            m = re.fullmatch(r"##\[group\]slice (\d+) \(exit 0\)", line)
            if not m or pending or count or m[1] not in expected:
                raise ValueError("failed or incomplete slice")
            pending = expected.pop(m[1])
        elif line.startswith("Run Test Suite:"):
            m = re.fullmatch(r"Run Test Suite: res://(test/\S+_test\.gd)", line)
            if not m or summary or m[1] in results or path is not None or (declared and not pending):
                raise ValueError("duplicate or unmatched suite")
            path = m[1]
            count += 1
        elif line.startswith("Statistics:"):
            m = re.fullmatch(r"Statistics: " + COUNTS + r" PASSED (.+)", line)
            if not m or not count or path is None:
                raise ValueError("failed or unmatched suite statistics")
            elapsed = milliseconds(m[2])
            cases += int(m[1])
            total += elapsed
            results[path] = elapsed / 1000
            path = None
        elif line.startswith("Overall Summary:"):
            m = re.fullmatch(r"Overall Summary: " + COUNTS, line)
            if not m or summary or not count or path is not None or int(m[1]) != cases:
                raise ValueError("incomplete suite summary")
            summary = True
        elif line.startswith("Executed test suites:"):
            if not summary or executed or line != f"Executed test suites: ({count}/{count})":
                raise ValueError("incomplete suite count")
            executed = True
        elif line.startswith("Total execution time:"):
            # GdUnitTestReporter accumulates the same integer milliseconds at each suite end.
            if not executed or (pending and count != pending) or not total or milliseconds(line.split(": ")[-1]) != total:
                raise ValueError("inconsistent slice total")
            pending = count = cases = total = 0
            summary = executed = False
    if not results or count or pending or expected:
        raise ValueError("empty or incomplete job log")
    return results


def median_weights(logs):
    """The per-suite median over the given log texts, one decimal, minimum 0.1."""
    seen = {}
    for text in logs:
        for path, sec in suite_seconds(text).items():
            seen.setdefault(path, []).append(sec)
    return {p: max(0.1, round(statistics.median(v), 1)) for p, v in seen.items()}


def render(weights):
    body = ",\n".join(f'"{p}": {weights[p]:.1f}' for p in sorted(weights, key=lambda s: s.encode()))
    return "{\n" + body + "\n}\n"


def main():
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("logs", nargs="+", help="downloaded gdUnit4 shard job logs")
    ap.add_argument("-o", "--output", help="write here instead of stdout")
    ap.add_argument("--keep-missing", action="store_true", help="keep suites that are not on disk")
    a = ap.parse_args()
    try:
        weights = median_weights(Path(p).read_text(encoding="utf-8", errors="replace") for p in a.logs)
    except ValueError as exc:
        ap.error(str(exc))
    if not a.keep_missing:
        gone = sorted(p for p in weights if not os.path.exists(p))
        weights = {p: w for p, w in weights.items() if p not in gone}
        if gone:
            print(f"dropped {len(gone)} suite(s) not on disk: {gone}", file=sys.stderr)
    out = render(weights)
    if a.output:
        open(a.output, "w", encoding="utf-8").write(out)
    else:
        sys.stdout.write(out)
    print(f"{len(weights)} suites, {sum(weights.values()):.0f} s of suite time", file=sys.stderr)
    return 0


if __name__ == "__main__":
    sys.exit(main())
