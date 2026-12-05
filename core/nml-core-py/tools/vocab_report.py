"""Vocab report over self-play result files: item names whose granted rules are all known are not listed.

A result's `unknown_rules` is the encoder's raw set and stays as written (the parity gate holds it against the table).
This tool reads result files (`core_s<seed>.json`), finds each game's two army lists by name under `--lists`, and prints
per file the raw count, the names still worth reading, and the item names hidden because every rule they grant is known
(`selfplay.vocab_report`).

    python core/nml-core-py/tools/vocab_report.py --lists <dir> <result.json> [...]
"""
from __future__ import annotations

import argparse
import json
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "python"))

import selfplay as sp  # noqa: E402

REPO = Path(__file__).resolve().parents[3]


def report_line(result_path: Path, lists_dir: Path) -> str:
    result = json.loads(result_path.read_text(encoding="utf-8"))
    raw = list(result.get("unknown_rules", []))
    lists = [lists_dir / str(name) for name in result.get("armies", {}).values()]
    listed, hidden = sp.vocab_report(raw, [p for p in lists if p.is_file()], REPO)
    return "%s: raw %d, listed %d %s, hidden %d %s" % (result_path.name, len(raw), len(listed), listed, len(hidden), hidden)


def main(argv: list[str] | None = None) -> int:
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    ap.add_argument("--lists", required=True, type=Path, help="directory holding the games' army lists")
    ap.add_argument("results", nargs="+", type=Path)
    a = ap.parse_args(argv)
    for path in a.results:
        print(report_line(path, a.lists))
    return 0


if __name__ == "__main__":
    sys.exit(main())
