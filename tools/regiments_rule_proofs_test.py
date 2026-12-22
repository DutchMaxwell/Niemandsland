"""Every AoF: Regiments requirement in openspec/changes/aofr-361 maps to a live test.

The map tools/regiments_rule_proofs.json has one entry per requirement id from
the change's three spec files (the RG-nn headings, plus deploy-legality and
table-setup/layout for their single requirement each). An entry is either a
list of test ids ("path::name") or an object with optional "tests" and
"pending". A pending entry names a public task number from the change's
tasks.md for work that has not merged yet; tests that do exist are still
checked. The test prints the pending count.
"""
from __future__ import annotations

import json
import re
from pathlib import Path

REPO = Path(__file__).resolve().parents[1]
CHANGE = REPO / "openspec" / "changes" / "aofr-361"
MAP = Path(__file__).with_name("regiments_rule_proofs.json")

SPECS = [
    ("specs/rules/regiments/spec.md", None),
    ("specs/rules/deploy-legality/spec.md", "deploy-legality"),
    ("specs/table-setup/layout/spec.md", "table-setup/layout"),
]

TEST_ID = re.compile(r"^[A-Za-z0-9_./-]+::[A-Za-z0-9_]+$")


def requirement_ids() -> list[str]:
    ids: list[str] = []
    for spec_path, fallback in SPECS:
        text = (CHANGE / spec_path).read_text(encoding="utf-8")
        for heading in re.findall(r"^### Requirement: (.+)$", text, re.M):
            match = re.match(r"\((RG-[0-9a-z]+)\)", heading)
            if match:
                ids.append(match.group(1))
            elif fallback is not None:
                ids.append(fallback)
            else:
                raise AssertionError(f"{spec_path}: requirement has no RG id: {heading}")
    return ids


def public_tasks() -> set[str]:
    text = (CHANGE / "tasks.md").read_text(encoding="utf-8")
    return set(re.findall(r"^- \[[ xX]\] (\d+\.\d+)\b", text, re.M))


def load_map() -> dict:
    def no_duplicates(pairs: list[tuple[str, object]]) -> dict:
        out: dict = {}
        for key, value in pairs:
            if key in out:
                raise ValueError(f"duplicate key in regiment proof map: {key}")
            out[key] = value
        return out

    return json.loads(MAP.read_text(encoding="utf-8"), object_pairs_hook=no_duplicates)


def find_test(test_id: object) -> str | None:
    if not isinstance(test_id, str) or not TEST_ID.match(test_id):
        return f"not a 'path::name' test id: {test_id!r}"
    path_text, name = test_id.split("::", 1)
    path = REPO / path_text
    if path_text.startswith("/") or ".." in Path(path_text).parts:
        return f"{test_id}: path must stay inside the repository"
    if not path.is_file():
        return f"{test_id}: file {path_text} does not exist"
    text = path.read_text(encoding="utf-8")
    if path.suffix == ".rs":
        pattern = r"#\[test\]\s*(?:#\[[^\]]*\]\s*)*fn\s+" + re.escape(name) + r"\b"
        found = re.search(pattern, text)
    elif path.suffix == ".gd":
        found = re.search(r"^func\s+" + re.escape(name) + r"\s*\(", text, re.M)
    elif path.suffix == ".py":
        found = re.search(r"^(?:async\s+)?def\s+" + re.escape(name) + r"\s*\(", text, re.M)
    else:
        return f"{test_id}: unsupported test file type {path.suffix}"
    if not found:
        return f"{test_id}: test {name} does not exist in {path_text}"
    return None


def check(mapping: dict | None = None, requirements: list[str] | None = None,
          tasks: set[str] | None = None) -> tuple[list[str], int]:
    requirements = requirement_ids() if requirements is None else requirements
    tasks = public_tasks() if tasks is None else tasks
    mapping = load_map() if mapping is None else mapping
    problems: list[str] = []
    if not isinstance(mapping, dict):
        return ["the proof map must be a JSON object"], 0

    required = set(requirements)
    present = set(mapping)
    missing = sorted(required - present)
    extra = sorted(present - required)
    if missing:
        problems.append("missing requirement id(s) from the map: " + ", ".join(missing))
    if extra:
        problems.append("map has unknown requirement id(s): " + ", ".join(extra))

    pending_count = 0
    for requirement in requirements:
        if requirement not in mapping:
            continue
        entry = mapping[requirement]
        tests: object = []
        pending: object = None
        if isinstance(entry, list):
            tests = entry
        elif isinstance(entry, dict):
            unknown = sorted(set(entry) - {"tests", "pending"})
            if unknown:
                problems.append(f"{requirement}: unknown map field(s): {', '.join(unknown)}")
            tests = entry.get("tests", [])
            pending = entry.get("pending")
        else:
            problems.append(f"{requirement}: entry must be a test list or an object with tests/pending")
            continue

        if pending is not None:
            pending_count += 1
            if not isinstance(pending, str) or not re.fullmatch(r"\d+\.\d+", pending):
                problems.append(f"{requirement}: pending must name a public task number, got {pending!r}")
            elif pending not in tasks:
                problems.append(f"{requirement}: pending task {pending} is not in tasks.md")

        if not isinstance(tests, list):
            problems.append(f"{requirement}: tests must be a list of 'path::name' ids")
        else:
            for test_id in tests:
                problem = find_test(test_id)
                if problem:
                    problems.append(f"{requirement}: {problem}")
            if not tests and pending is None:
                problems.append(f"{requirement}: has no test and no pending task")
    return problems, pending_count


def test_every_regiments_requirement_has_a_proof_or_pending_task() -> None:
    problems, pending = check()
    print(f"regiments rule proofs: {pending} pending requirement(s)")
    assert not problems, "regiments requirement proof map is stale:\n" + "\n".join(problems)


def test_the_check_reports_a_missing_requirement_and_a_missing_test() -> None:
    requirements = requirement_ids()
    tasks = public_tasks()
    mapping = load_map()
    dropped = {k: v for k, v in mapping.items() if k != requirements[0]}
    problems, _ = check(dropped, requirements, tasks)
    assert any(requirements[0] in problem and "missing requirement" in problem for problem in problems), problems

    renamed = json.loads(json.dumps(mapping))
    first = renamed["RG-01"]
    changed = first[0].split("::", 1)[0] + "::a_test_that_is_not_in_the_file"
    renamed["RG-01"] = [changed]
    problems, _ = check(renamed, requirements, tasks)
    assert any("does not exist" in problem for problem in problems), problems


if __name__ == "__main__":
    issues, pending = check()
    print(f"regiments rule proofs: {pending} pending requirement(s), {len(issues)} issue(s)")
    for issue in issues:
        print(issue)
    raise SystemExit(1 if issues else 0)
