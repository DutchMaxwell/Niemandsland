"""Replay the opening pair of arena decisions at the script and core boundaries.

From an imported checkout with a release extension, run once per case
(gf-ab, gf-ba, aof-ab, aof-ba) with a fresh external output directory.

    python3 tools/ai_port/tests/turn_replay.py record gf-ab OUT --lists LISTS --books BOOKS --stamp STAMP
    python3 tools/ai_port/tests/turn_replay.py replay gf-ab OUT --lists LISTS --books BOOKS --stamp STAMP
    python3 tools/ai_port/tests/turn_replay.py check gf-ab OUT [--trace COPY]

LISTS contains gf_a.json, gf_b.json and the corresponding aof files.
BOOKS is a local snapshot with _manifest.json. STAMP identifies the installed
release build by commit, core_tree and sha256. Keep raw captures for diagnosis.
Replay and check exit 1 on differences and 2 when choices match but the eight
second limit is exceeded. A timing violation still writes the report.
"""

import argparse
from copy import deepcopy
import hashlib
import json
import math
import os
from pathlib import Path
import re
import statistics
import struct
import subprocess
import sys

ROOT = Path(__file__).resolve().parents[3]
SETTINGS = dict(AI_P1="planner_v0", AI_P2="planner_v0", AI_SEED="7", AI_DICE_SEED="7",
                TOP_K="10", HORIZON="3", TRACE="1", AI_TRACE="1", ACT_WALL="1",
                CAPTURE_ACTS="1", SKIP_REMOTE_MANIFEST="1", REQUIRE_RULE_TEXT="1",
                LANDING_INVARIANT="1")
MISSING = [
    "The script planner delegates to the core. There is no independent script search.",
    "The live trace omits preselection time. Only the core replay exposes phases 0–3.",
    "The core consumes the recorded arbitration signature and cannot verify its derivation.",
    "Scored rows omit the full legal menus and rejection reasons.",
    "Draw records lack per-choice stream counters before and after each choice.",
    "Automatic activations lack a planner input and search trace.",
    "The recorder has no settled state hash after each activation.",
]


def require(ok, message):
    if not ok:
        raise ValueError(message)


def sha(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def git(*args):
    return subprocess.check_output(["git", *args], cwd=ROOT, text=True).strip()


def pins(args, armies):
    stamp = dict(line.split(maxsplit=1) for line in args.stamp.read_text().splitlines())
    tree = git("rev-parse", "HEAD:core")
    require(not git("diff", "HEAD", "--name-only", "--", "core", "scripts", "scenes",
                    "project.godot", "tools/arena_match.gd"), "dirty game sources")
    require(re.fullmatch("[0-9a-f]{40}", stamp["commit"]) and
            git("rev-parse", stamp["commit"] + ":core") == tree == stamp["core_tree"],
            "core build tree mismatch")
    lib = ROOT / "core/target/release/libnml_core_godot.so"
    require(sha(lib) == stamp["sha256"], "installed release hash mismatch")
    system = args.case.split("-")[0]
    manifest = args.books / "_manifest.json"
    files = json.loads(manifest.read_bytes())["files"]
    required = {f"{system}/_common.json"}
    for path in armies:
        roster = json.loads(path.read_bytes())
        require(roster["gameSystem"] == system, "wrong game system")
        required.add(f'{system}/{roster["units"][0]["armyId"]}.json')
    for name in sorted(required):
        require(sha(args.books / name) == files[name], f"snapshot mismatch {name}")
    version = re.search(r'config/version="([^"]+)"', (ROOT / "project.godot").read_text())
    return dict(script=git("rev-parse", "HEAD"), core=stamp["commit"], core_tree=tree,
                library=stamp["sha256"], version=version[1], case=args.case, settings=SETTINGS,
                books=sha(manifest), rosters=[sha(path) for path in armies])


def launch(directory, env, script, *paths):
    log = directory / (script + ".log")
    cmd = ["godot", "--headless", "--path", ".", "-s", f"res://tools/ai_port/tests/{script}.gd"]
    if paths:
        cmd.extend(["--", *paths])
    with log.open("w") as stream:
        result = subprocess.run(cmd, cwd=ROOT, env=env, stdout=stream, stderr=subprocess.STDOUT,
                                timeout=600)
    errors = ("SCRIPT ERROR", "SKRIPTFEHLER", "army book snapshot miss", "live manifest applied")
    require(result.returncode == 0 and not any(s in log.read_text() for s in errors),
            f"{script} failed, see {log}")


def capture(args, root):
    system, seats = args.case.split("-")
    armies = [args.lists / f"{system}_{seat}.json" for seat in seats]
    header = pins(args, armies)
    print(json.dumps(header), flush=True)
    if args.mode == "replay":
        compare(read(root / "record/pins.json"), header, "pins")
    directory = root / args.mode
    directory.mkdir(parents=True)
    (directory / "pins.json").write_text(json.dumps(header, indent=2))
    env = {k: v for k, v in os.environ.items() if not k.startswith("NML_")}
    env.update({"NML_" + k: v for k, v in SETTINGS.items()})
    env.update(NML_AI_ARMY1=armies[0], NML_AI_ARMY2=armies[1], NML_ARMY_BOOKS_DIR=args.books,
               NML_ACT_DUMP=directory, NML_AI_CAPTURE=directory, NML_AI_OUT=directory,
               XDG_DATA_HOME=args.out / "xdg")
    if args.mode == "replay":
        launch(directory, env, "replay_core", root / "record/acts.jsonl", directory / "core.jsonl")
    launch(directory, env, "timed_arena")
    read_turns(directory / "acts.jsonl")


def read(path):
    return json.loads(path.read_bytes())


def rows(path):
    return [json.loads(line) for line in path.read_text().splitlines()]


def read_turns(path):
    lines = rows(path)
    header = lines[0]
    require(header["kind"] == "header" and header["rule_text_ok"] and
            header["rule_text_source"] == "snapshot", "missing local rule text")
    turns = [(i, row) for i, row in enumerate(lines, 1) if row["kind"] in ("act", "auto")]
    require(len(turns) == 2 and {t["player"] for _, t in turns} == {1, 2}
            and all(t["kind"] == "act" and t["pick"]["used"] for _, t in turns),
            "expected one planner choice per side")
    return lines, turns


def compare(expected, actual, field):
    """Stop at the first differing field. Both raw inputs stay on disk."""
    if expected == actual:
        return
    if isinstance(expected, dict) and isinstance(actual, dict):
        require(expected.keys() == actual.keys(),
                f"{field} differing keys {expected.keys() ^ actual.keys()}")
        for key in expected:
            compare(expected[key], actual[key], f"{field}.{key}")
    elif isinstance(expected, list) and isinstance(actual, list):
        compare(len(expected), len(actual), field + ".length")
        for index, (left, right) in enumerate(zip(expected, actual)):
            compare(left, right, f"{field}[{index}]")
    else:
        raise ValueError(f"{field} expected {expected!r}, got {actual!r}")


def stable(value, order):
    # Unit IDs contain wall time. Use the same bijection in keys, targets,
    # decision records and state, fixed before examining either choice.
    ids = {key: f"unit-{i}" for i, key in enumerate(order)}
    require(len(ids) == len(order) > 0, "missing or repeated units")
    text = re.sub(r"\d{9,}\.\d+_\d+", lambda m: ids.get(m[0], m[0]), json.dumps(value))
    return json.loads(text)


def script_trace(directory, lines, turns):
    decisions = read(directory / "decisions.json")
    moves = read(directory / "moves.json")
    require(decisions and len(moves["activations"]) == len(turns), "incomplete capture")
    for record in decisions:
        record.pop("batch_us", None)
    order = turns[0][1]["state"]["unit_order"]
    return stable(dict(acts=lines, decisions=decisions, moves=moves), order)


def samples(values):
    require(values and min(values) > 0, "missing timing")
    return dict(n=len(values), median=statistics.median(values),
                p95=sorted(values)[math.ceil(.95 * len(values)) - 1],
                maximum=max(values), over_8s=sum(x > 8_000_000 for x in values))


def check_core(turns, answers):
    timings = []
    compare(len(turns), len(answers), "core count")
    for (number, turn), row in zip(turns, answers):
        label = f"core line {number}"
        compare(number, row["line"], label)
        answer = deepcopy(row["answer"])
        clock = answer.pop("deadline")
        require(not clock["cut"] and clock["completed"] > 0 and not clock.get("fallback"),
                f"{label} incomplete search")
        expected = {**turn["pick"], **turn["trace"]}
        # Narrative and the menu placeholder are added by the controller.
        expected.pop("intent", None)
        require(not expected.pop("menus", {}), "unexpected recorded menus")
        # The controller converts both destinations to single-precision
        # Vector3 components before recording them. Match that conversion
        # exactly, keeping full precision for scores and expectations.
        for pick in (answer, answer["runner_up"]):
            action = pick.get("action", {})
            if "dest" in action:
                action["dest"] = list(struct.unpack("3f", struct.pack("3f", *action["dest"])))
        compare(expected, answer, label)
        pre = clock["preselect_us"]
        require(0 < pre <= row["wall_us"], f"{label} invalid preselection")
        timings.append(dict(line=number, player=turn["player"], core_us=row["wall_us"],
                            preselect_us=pre, completed=clock["completed"]))
    return timings


def script_times(directory, turns):
    clocks = (directory / "turns.txt").read_text().splitlines()
    compare(len(turns), len(clocks), "script timing count")
    result = []
    for (_, turn), clock in zip(turns, clocks):
        prefix = f'[ACT_WALL] interactive r{turn["round"]} p{turn["player"]}'
        match = re.fullmatch(re.escape(prefix) + r" us=(\d+) wall_us=(\d+)", clock)
        require(match and int(match[2]) >= int(match[1]), f"invalid timing {clock}")
        result.append(int(match[2]))
    return result


def check(root, trace=None):
    original, replay = root / "record", root / "replay"
    header = read(original / "pins.json")
    compare(header, read(replay / "pins.json"), "pins")
    lines, turns = read_turns(trace or original / "acts.jsonl")
    rerun, choices = read_turns(replay / "acts.jsonl")
    timings = check_core(turns, rows(replay / "core.jsonl"))
    compare(script_trace(original, lines, turns), script_trace(replay, rerun, choices), "script")
    for key, directory in (("record_us", original), ("script_us", replay)):
        for timing, wall in zip(timings, script_times(directory, turns)):
            timing[key] = wall
    keys = ("record_us", "script_us", "core_us", "preselect_us")
    stats = {k: samples([t[k] for t in timings]) for k in keys}
    blocked = any(s["over_8s"] for s in stats.values())
    report = dict(header=header, epoch=lines[0]["knobs"]["rules_epoch"],
                  mission=lines[0]["mission"], registry=lines[0]["registry_sha"],
                  choices_match=True, over_budget=blocked, timings=timings,
                  stats=stats, missing=MISSING)
    print(json.dumps(report, indent=2))
    if trace is None:
        (root / "report.json").write_text(json.dumps(report, indent=2) + "\n")
    if blocked:
        print("BLOCKED decision over eight seconds", file=sys.stderr)
        sys.exit(2)


def main():
    parser = argparse.ArgumentParser(
        description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("mode", choices=("record", "replay", "check"))
    parser.add_argument("case", choices=("gf-ab", "gf-ba", "aof-ab", "aof-ba"))
    parser.add_argument("out", type=Path)
    for name in ("lists", "books", "stamp", "trace"):
        parser.add_argument("--" + name, type=lambda s: Path(s).resolve())
    args = parser.parse_args()
    args.out = args.out.resolve()
    require(not args.out.is_relative_to(ROOT), "use an external output directory")
    root = args.out / args.case
    if args.mode != "check":
        require(args.lists and args.books and args.stamp and not args.trace,
                "record and replay require --lists, --books and --stamp without --trace")
        capture(args, root)
    if args.mode != "record":
        check(root, args.trace)


if __name__ == "__main__":
    try:
        main()
    except (ValueError, KeyError, OSError, subprocess.SubprocessError) as error:
        sys.exit(f"FAIL {error}")
