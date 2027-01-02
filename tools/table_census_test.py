"""Contract checks for tools/table_census.py on a three-function fixture (built at test time)."""
import importlib.util
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys
import time

SCRIPT = Path(__file__).with_name("table_census.py")
PROD = """class_name Fixture
extends RefCounted

func old_a(x: int) -> int:
	return x + 1
# a comment that mentions old_a(1) is not a caller

func old_b() -> void:
	old_a(2)   # a trailing comment with old_b() is not a caller

func door() -> void:
	old_a(3)
	_label(self, "old_b")   # a quoted label is not a call
"""
TEST = "func t():\n\tFixture.old_a(4)\n\tFixture.old_b()\n\tFixture.call(\"old_a\", 5)\n"
MANIFEST = {"groups": {"grp": ["scripts/a.gd:old_a", "scripts/a.gd:old_b"], "whole": ["scripts/a.gd"]},
            "allowed_callers": {"scripts/a.gd:old_a": ["scripts/a.gd:door", "@grp"],
                                "scripts/a.gd:old_b": []}}


def repo(tmp_path):
    for rel, text in (("scripts/a.gd", PROD), ("tools/t.gd", "func g():\n\tpass\n"), ("test/x_test.gd", TEST)):
        (tmp_path / rel).parent.mkdir(parents=True, exist_ok=True)
        (tmp_path / rel).write_text(text)
    (tmp_path / "tools/table_census.json").write_text(json.dumps(MANIFEST))
    (tmp_path / "test/one_core").mkdir()
    return tmp_path


def run(root, *args):
    """The fixture repos keep a report file: --write and --check get `--txt <root>/test/one_core/table_census.txt`
    unless the call names its own --txt or --base (the old file ratchet; the repo itself checks against its base)."""
    if ("--write" in args or "--check" in args) and "--txt" not in args and "--base" not in args:
        args = (*args, "--txt", str(root / "test/one_core/table_census.txt"))
    env = {k: v for k, v in os.environ.items() if not k.startswith("GITHUB_")}   # a local run, also inside CI
    return subprocess.run([sys.executable, str(SCRIPT), "--root", str(root), *args],
                          capture_output=True, text=True, check=False, env=env)


def committed(root):
    assert run(root, "--write").returncode == 0
    return root / "test/one_core/table_census.txt"


def test_report_counts_lines_and_callers_and_ignores_comments_and_labels(tmp_path):
    root = repo(tmp_path)
    out = run(root).stdout.splitlines()
    assert "grp scripts/a.gd:old_a 4 2 2" in out        # 4 lines to the next decl; prod: old_b + door; test: a call + call("old_a")
    assert "grp scripts/a.gd:old_b 3 0 1" in out        # the comment mention and the quoted label do not count
    assert "whole scripts/a.gd 13 0 1" in out           # whole file: its lines; the test file names the class
    assert out[-1] == "TABLE LINES LEFT: 20"


def test_deleting_a_helper_does_not_charge_the_next_doc_block_to_its_predecessor(tmp_path):
    root = repo(tmp_path)
    src = root / "scripts/a.gd"
    (root / "tools/table_census.json").write_text(json.dumps({"groups": {"grp": ["scripts/a.gd:bands"]}}))
    bands = "static func bands():\n\treturn 6\n\n\n"
    helper = "static func note():\n\tpass\n\n\n"
    terrain = "## Sample terrain.\n##\n## Keep the result.\nstatic func grounded():\n\tpass\n"
    src.write_text(bands + helper + terrain)
    committed(root)
    before = run(root).stdout
    assert "grp scripts/a.gd:bands 4 0 0\n" in before

    src.write_text(bands + terrain)
    assert run(root).stdout == before
    assert run(root, "--check").returncode == 0

    src.write_text(bands.replace("return 6", "var n := 6\n\treturn n") + terrain)
    assert run(root, "--check").returncode == 1


def test_only_contiguous_doc_lines_immediately_before_a_function_are_excluded(tmp_path):
    root = repo(tmp_path)
    src = root / "scripts/a.gd"
    prefix = "func first():\n\tpass\n\t## Body\n## Separated\n\n# Ordinary\n"
    src.write_text(prefix + "## Next\nfunc second():\n\tpass\n## At EOF\n")
    source = _census_source(src)
    assert source.span("first") == len(prefix.splitlines())
    assert source.span("second") == 3


def test_check_is_green_on_the_committed_state(tmp_path):
    root = repo(tmp_path)
    committed(root)
    assert run(root, "--check").returncode == 0


def test_check_is_red_on_a_stale_counter(tmp_path):
    root = repo(tmp_path)
    txt = committed(root)
    txt.write_text(txt.read_text().replace("old_a 4 2", "old_a 4 1"))   # prod callers grew above committed
    res = run(root, "--check")
    assert res.returncode == 1 and "counter is stale" in res.stdout
    assert run(root, "--write").returncode == 0 and run(root, "--check").returncode == 0


def test_a_group_whose_functions_are_all_deleted_prints_total_0_and_check_is_red_if_one_comes_back(tmp_path):
    root = repo(tmp_path)
    (root / "tools/table_census.json").write_text(json.dumps({**MANIFEST, "groups": {**MANIFEST["groups"], "gone": []}}))
    txt = committed(root).read_text().splitlines()
    assert "gone TOTAL 0 0" in txt and "gone TOTAL 0 0 0" in run(root).stdout.splitlines()
    (root / "tools/table_census.json").write_text(json.dumps({**MANIFEST, "groups": {**MANIFEST["groups"], "gone": ["scripts/a.gd:door"]}}))
    res = run(root, "--check")   # the function is back in the group: its lines grow above the committed 0
    assert res.returncode == 1 and "counter is stale" in res.stdout


def test_the_committed_report_has_no_test_caller_column(tmp_path):
    root = repo(tmp_path)
    txt = committed(root).read_text().splitlines()
    assert "grp scripts/a.gd:old_a 4 2" in txt             # lines and prod callers only
    assert "grp TOTAL 7 2" in txt
    assert "whole scripts/a.gd 13 0" in txt
    assert all(len(ln.split()) == 4 for ln in txt if ln.split()[0] in ("grp", "whole"))
    assert "old_a 4 2 2" not in "\n".join(txt)             # the test caller count is not committed
    assert "grp scripts/a.gd:old_a 4 2 2" in run(root).stdout   # the printed report still shows it


def test_a_moved_test_caller_count_is_reported_but_not_red(tmp_path):
    root = repo(tmp_path)
    txt = committed(root)
    before = txt.read_text()
    with (root / "test/x_test.gd").open("a") as f:
        f.write("\tFixture.old_b()\n")                     # one more test caller: never committed, never red
    assert run(root, "--check").returncode == 0
    assert txt.read_text() == before                       # the committed text does not move
    assert "old_b 3 0 2" in run(root).stdout               # the printed report shows the new test count
    txt.write_text(before.replace("old_b 3 0", "old_b 2 0"))   # the same edit on the LINES column is red (grew)
    assert run(root, "--check").returncode == 1


def test_check_ratchet_is_red_when_a_function_grows_by_one_line(tmp_path):
    root = repo(tmp_path)
    committed(root)
    src = root / "scripts/a.gd"
    src.write_text(src.read_text().replace("\treturn x + 1\n", "\tvar y := x\n\treturn y + 1\n"))
    res = run(root, "--check")
    assert res.returncode == 1 and "counter is stale" in res.stdout


def test_check_ratchet_is_green_with_notice_when_a_function_shrinks_by_one_line(tmp_path):
    root = repo(tmp_path)
    committed(root)
    src = root / "scripts/a.gd"
    src.write_text(src.read_text().replace("\treturn x + 1\n# a comment that mentions old_a(1) is not a caller\n",
                                           "\treturn x + 1\n"))
    res = run(root, "--check")
    assert res.returncode == 0
    assert "census can shrink: run --write" in res.stdout


def test_check_ratchet_is_green_with_notice_when_a_deleted_function_leaves_manifest(tmp_path):
    root = repo(tmp_path)
    committed(root)
    src = root / "scripts/a.gd"
    src.write_text(src.read_text().replace("func old_b() -> void:\n\told_a(2)   # a trailing comment with old_b() is not a caller\n\n", ""))
    shrunk_manifest = {
        "groups": {"grp": ["scripts/a.gd:old_a"], "whole": ["scripts/a.gd"]},
        "allowed_callers": {"scripts/a.gd:old_a": ["scripts/a.gd:door", "@grp"]},
    }
    (root / "tools/table_census.json").write_text(json.dumps(shrunk_manifest))
    res = run(root, "--check")
    assert res.returncode == 0
    assert "census can shrink: run --write" in res.stdout


def test_check_ratchet_is_red_when_a_manifest_function_is_missing_from_code_or_manifest(tmp_path):
    # Case 1: function listed in tools/table_census.json is missing from code
    root = repo(tmp_path)
    committed(root)
    src = root / "scripts/a.gd"
    src.write_text(src.read_text().replace("func old_b() -> void:\n\told_a(2)   # a trailing comment with old_b() is not a caller\n\n", ""))
    res = run(root, "--check")
    assert res.returncode == 1 and "scripts/a.gd:old_b not found" in res.stderr

    # Case 2: function still exists in code and committed report, but was dropped from tools/table_census.json
    root2 = repo(tmp_path / "case2")
    committed(root2)
    dropped_manifest = {
        "groups": {"grp": ["scripts/a.gd:old_a"], "whole": ["scripts/a.gd"]},
        "allowed_callers": {"scripts/a.gd:old_a": ["scripts/a.gd:door", "scripts/a.gd:old_b", "@grp"]},
    }
    (root2 / "tools/table_census.json").write_text(json.dumps(dropped_manifest))
    res2 = run(root2, "--check")
    assert res2.returncode == 1 and "missing from tools/table_census.json" in res2.stdout
    assert "new caller" not in res2.stdout


def test_an_id_relabelled_from_a_group_to_an_adapter_is_new_but_not_missing(tmp_path):
    root = repo(tmp_path)
    (root / "tools/table_census.json").write_text(json.dumps({**MANIFEST, "groups": {"grp": MANIFEST["groups"]["grp"]}}))
    committed(root)
    relabelled = {"groups": {"grp": ["scripts/a.gd:old_a"]},
                  "sweeps": {"s": {"groups": ["grp"], "adapters": {"scripts/a.gd:old_b": "asks a door, decides nothing"}}},
                  "allowed_callers": {"scripts/a.gd:old_a": ["scripts/a.gd:door", "scripts/a.gd:old_b", "@grp"]}}
    (root / "tools/table_census.json").write_text(json.dumps(relabelled))
    res = run(root, "--check")
    assert res.returncode == 1 and "counter is stale" in res.stdout   # the adapter row is new: growth, the label gate
    assert "missing from tools/table_census.json" not in res.stdout    # it is listed, as an adapter
    assert run(root, "--write").returncode == 0 and run(root, "--check").returncode == 0


def test_check_is_red_on_a_new_prod_caller_and_green_once_listed(tmp_path):
    root = repo(tmp_path)
    with (root / "scripts/a.gd").open("a") as f:
        f.write("\nfunc sneaky() -> void:\n\told_b()\n")
    committed(root)                                      # counter current: only the caller arm can fire
    res = run(root, "--check")
    assert res.returncode == 1 and "new caller of scripts/a.gd:old_b: scripts/a.gd:sneaky" in res.stdout
    listed = {**MANIFEST, "allowed_callers": {**MANIFEST["allowed_callers"], "scripts/a.gd:old_b": ["scripts/a.gd:sneaky"]}}
    (root / "tools/table_census.json").write_text(json.dumps(listed))
    assert run(root, "--check").returncode == 0


def test_a_listed_caller_that_is_gone_is_not_red(tmp_path):
    root = repo(tmp_path)
    committed(root)
    prod = (root / "scripts/a.gd").read_text().replace("\told_a(3)\n", "\tpass\n")
    (root / "scripts/a.gd").write_text(prod)
    committed(root)
    assert run(root, "--check").returncode == 0


def test_a_manifest_entry_without_its_function_is_an_error(tmp_path):
    root = repo(tmp_path)
    (root / "tools/table_census.json").write_text(json.dumps({"groups": {"grp": ["scripts/a.gd:gone"]}}))
    res = run(root)
    assert res.returncode != 0 and "scripts/a.gd:gone not found" in res.stderr


def test_runtime_census_appends_the_share_and_the_top_reasons(tmp_path):
    root = repo(tmp_path)
    census = tmp_path / "census.json"
    census.write_text(json.dumps({"ai_volleys": 40, "legacy": {"ai_volley": {
        "_all": 30, "split": 12, "weapon_rule:Blast": 9, "unit_rule:Tough": 3, "no_handle": 3}}}))
    out = run(root, "--runtime", str(census)).stdout.splitlines()
    assert out[-5:] == ["RUNTIME AI VOLLEYS ON TABLE: 75.0 %",
                        "   30.0 %      12  split",
                        "   22.5 %       9  weapon_rule:Blast",
                        "    7.5 %       3  no_handle",       # ties by name
                        "    7.5 %       3  unit_rule:Tough"]
    assert out[-6].startswith("TABLE LINES LEFT")           # appended to the printed report, not replacing it


def test_runtime_census_never_reaches_the_committed_report(tmp_path):
    root = repo(tmp_path)
    census = tmp_path / "census.json"
    census.write_text(json.dumps({"ai_volleys": 1, "legacy": {"ai_volley": {"_all": 1}}}))
    assert run(root, "--write", "--runtime", str(census)).returncode == 2
    assert run(root, "--check", "--runtime", str(census)).returncode == 2
    committed(root)
    assert "RUNTIME" not in (root / "test/one_core/table_census.txt").read_text()


def test_runtime_census_reports_what_one_group_alone_would_unlock(tmp_path):
    root = repo(tmp_path)
    census = tmp_path / "census.json"
    census.write_text(json.dumps({"ai_volleys": 40, "legacy": {"ai_volley": {"_all": 25}}, "legacy_sets": {"ai_volley": {
        "no_handle|weapon_rule:AP": 10,                                   # AP alone
        "no_handle|target_weapon_rule:AP|weapon_rule:AP": 6,              # shooter and target side of AP = still AP alone
        "no_handle|weapon_rule:AP|weapon_rule:Blast": 4,                  # needs two groups
        "no_handle|unit_rule:Tough": 3,
        "no_handle|split|weapon_rule:Blast": 2}}}))                       # the door fact `split` is a group of its own
    out = run(root, "--runtime", str(census)).stdout

    def block(title):   # the lines under `title` up to the next all-caps header
        lines = out.split(title + "\n")[1].splitlines()
        return lines[:next((i for i, ln in enumerate(lines) if ln[:1].isupper()), len(lines))]
    assert block("UNLOCKED IF THIS GROUP ALONE WERE ALLOWED:") == ["   40.0 %      16  AP", "    7.5 %       3  Tough"]
    assert block("VOLLEYS BY NUMBER OF GROUPS THEY NEED:") == ["   47.5 %      19  1 group(s)", "   15.0 %       6  2 group(s)"]
    assert block("MOST COMMON GROUPS ALLOWED FIRST (cumulative unlocked):") == [   # AP 20 volleys, Blast 6, Tough 3, split 2
        "   40.0 %      16  + AP (group 1)", "   50.0 %      20  + Blast (group 2)",
        "   57.5 %      23  + Tough (group 3)", "   62.5 %      25  + split (group 4)"]
    sets = block("TOP REASON SETS (no_handle left out):")
    assert sets[:3] == ["   25.0 %      10  weapon_rule:AP",
                        "   15.0 %       6  target_weapon_rule:AP + weapon_rule:AP",
                        "   10.0 %       4  weapon_rule:AP + weapon_rule:Blast"]
    assert len(sets) == 5


def test_runtime_census_says_so_when_no_volley_needs_a_single_group(tmp_path):
    root = repo(tmp_path)
    census = tmp_path / "census.json"
    census.write_text(json.dumps({"ai_volleys": 3, "legacy": {"ai_volley": {"_all": 3}},
                                  "legacy_sets": {"ai_volley": {"no_handle|weapon_rule:AP|weapon_rule:Blast": 3}}}))
    out = run(root, "--runtime", str(census)).stdout
    assert "UNLOCKED IF THIS GROUP ALONE WERE ALLOWED:\n  (none: no volley needs fewer than 2 groups)\n" in out


TAGGED = {**MANIFEST, "tag_vocabulary": "erlkoenig tree dead",
          "planner_tags": {"scripts/a.gd": {"erlkoenig": "old_a", "tree": "old_b door"}}}


def tagged(root, manifest=TAGGED):
    (root / "tools/table_census.json").write_text(json.dumps(manifest))
    return root


def test_planner_tags_print_functions_and_code_lines_per_tag_above_an_unchanged_counter(tmp_path):
    out = run(tagged(repo(tmp_path))).stdout.splitlines()
    # old_a: 4 lines to the next declaration, minus the blank and the column-0 comment before old_b = 2 code lines
    head = out[:out.index("TEST CALLERS BY TAG") - 1]   # the printed-only section comes last, after a blank line
    assert head[-4:] == ["planner_tag erlkoenig 1 2", "planner_tag tree 2 5", "planner_tag TOTAL 3 7", "TABLE LINES LEFT: 20"]


def test_check_is_red_on_an_untagged_planner_function_and_green_once_tagged(tmp_path):
    root = tagged(repo(tmp_path))
    committed(root)
    assert run(root, "--check").returncode == 0
    with (root / "scripts/a.gd").open("a") as f:
        f.write("\nfunc fresh() -> void:\n\tpass\n")
    res = run(root, "--check")
    assert res.returncode == 1 and "scripts/a.gd:fresh has no planner tag" in res.stdout
    assert run(root, "--write").returncode == 1          # the counter is never committed with an untagged function
    tagged(root, {**TAGGED, "planner_tags": {"scripts/a.gd": {"erlkoenig": "old_a fresh", "tree": "old_b door"}}})
    assert run(root, "--write").returncode == 0 and run(root, "--check").returncode == 0


def test_check_is_red_on_a_double_tag_and_on_an_unknown_tag(tmp_path):
    root = repo(tmp_path)
    twice = {**TAGGED, "planner_tags": {"scripts/a.gd": {"erlkoenig": "old_a door", "tree": "old_a old_b door"}}}
    res = run(tagged(root, twice), "--check")
    assert res.returncode == 1 and "scripts/a.gd:old_a carries two planner tags" in res.stdout
    typo = {**TAGGED, "planner_tags": {"scripts/a.gd": {"erlkonig": "old_a old_b door"}}}
    res = run(tagged(root, typo), "--check")
    assert res.returncode == 1 and "unknown planner tag 'erlkonig'" in res.stdout


def test_a_stale_tag_line_is_red_and_a_tagged_function_that_is_gone_is_an_error(tmp_path):
    root = tagged(repo(tmp_path))
    txt = committed(root)
    txt.write_text(txt.read_text().replace("planner_tag tree 2 5", "planner_tag tree 2 4"))
    res = run(root, "--check")
    assert res.returncode == 1 and "counter is stale" in res.stdout
    gone = {**TAGGED, "planner_tags": {"scripts/a.gd": {"tree": "old_a old_b door vanished"}}}
    res = run(tagged(root, gone))
    assert res.returncode != 0 and "scripts/a.gd:vanished not found" in res.stderr


def test_runtime_census_shadow_section_ranks_groups_and_names_deny_and_unexplained(tmp_path):
    root = repo(tmp_path)
    census = tmp_path / "census.json"
    eq = lambda *labels: {"equal": True, "first_diff": "", "labels": list(labels), "unported": []}
    ne = lambda diff, *labels: {"equal": False, "first_diff": diff, "labels": list(labels), "unported": []}
    census.write_text(json.dumps({"ai_volleys": 8, "legacy": {"ai_volley": {"_all": 8}}, "shadow": [
        eq("weapon_rule:AP"), eq("weapon_rule:AP"), eq("no_handle"),
        ne("rolls", "weapon_rule:AP", "target_rule:Regeneration"), ne("rolls", "target_rule:Regeneration"),
        ne("state", "unit_rule:Tough", "weapon_rule:AP"), eq("unit_rule:Tough"),
        {**ne("faces", "no_handle"), "unported": ["strafing"]}]}))
    out = run(root, "--runtime", str(census)).stdout.split("SHADOW:")[1].splitlines()
    assert out[0] == " 8 volleys replayed in the core, 4 equal (50.0 %)"
    assert out[1:5] == ["MISMATCHES BY FIRST DIFF:", "   25.0 %       2  rolls",
                        "   12.5 %       1  faces", "   12.5 %       1  state"]
    # Regeneration: 2 of 2 mismatch, the other 6 volleys 2 of 6 -> lift 3; AP 2 of 4 vs 2 of 4 -> 1; Tough 1 of 2 vs 3 of 6.
    assert out[6].split() == ["2", "2", "100.0", "%", "3.00", "Regeneration"]
    assert [ln.split()[-1] for ln in out[6:9]] == ["Regeneration", "AP", "Tough"]
    assert "DENY CANDIDATES (no volley with the group matches): Regeneration" in out
    assert out[-2:] == ["UNEXPLAINED (mismatching, no rule group): 1", "  faces  unported=strafing"]


def test_runtime_census_deny_mode_names_taken_equal_unequal_and_blockers(tmp_path):
    root = repo(tmp_path)
    census = tmp_path / "census.json"
    rec = lambda deny, equal=True, diff="": {"deny": deny, "equal": equal, "first_diff": diff, "labels": [],
                                             "shooter": "Hive Swarms", "targets": ["Assault Brothers", "Flamer Beast"],
                                             "unported": []}
    census.write_text(json.dumps({"ai_volleys": 3, "legacy": {"ai_volley": {"_all": 3}}, "shadow": [
        rec([]), rec([], equal=False, diff="rolls"), rec(["unit_rule:Sturdy"], equal=False, diff="state")]}))
    out = run(root, "--runtime", str(census)).stdout.split("DENY MODE")[1].splitlines()
    assert "taken 2 of 3" in out[0] and "equal 1" in out[0]
    assert out[1] == "  UNEQUAL Hive Swarms -> Assault Brothers, Flamer Beast: rolls"
    assert out[2] == "BLOCKERS (volleys, one per label):"
    assert out[3].split() == ["1", "Sturdy"]


def test_runtime_census_deny_mode_is_silent_without_deny_fields(tmp_path):
    root = repo(tmp_path)
    census = tmp_path / "census.json"
    census.write_text(json.dumps({"ai_volleys": 1, "legacy": {"ai_volley": {"_all": 1}},
                                  "shadow": [{"equal": True, "first_diff": "", "labels": [], "unported": []}]}))
    out = run(root, "--runtime", str(census)).stdout
    assert "DENY MODE" not in out
    assert out.rstrip().endswith("UNEXPLAINED (mismatching, no rule group): 0")


def test_runtime_census_without_shadow_records_prints_no_shadow_section(tmp_path):
    root = repo(tmp_path)
    census = tmp_path / "census.json"
    census.write_text(json.dumps({"ai_volleys": 1, "legacy": {"ai_volley": {"_all": 1}}}))
    assert "SHADOW" not in run(root, "--runtime", str(census)).stdout


def test_the_test_caller_section_is_printed_and_never_committed(tmp_path):
    root = tagged(repo(tmp_path))
    out = run(root).stdout.splitlines()
    assert out[-4:] == ["", "TEST CALLERS BY TAG", "test_callers erlkoenig 1 2", "test_callers tree 1 1"]
    txt = committed(root).read_text()              # old_a: name( plus call("old_a"); old_b: one call; door: none
    assert "TEST CALLERS BY TAG" not in txt and "test_callers" not in txt
    assert run(root, "--check").returncode == 0    # the section never moves the committed counter


GATE_PROD = """class_name Fixture
extends RefCounted

func old_a(x: int) -> int:
	return x + 1

func old_b() -> void:
	pass
"""
GATE_TEST = "func t():\n\tFixture.old_a(4)\n"
GATE = {**MANIFEST, "tag_vocabulary": "gd_search keep",
        "planner_tags": {"scripts/a.gd": {"gd_search": "old_a", "keep": "old_b"}}}


def gate_repo(root, test_text=GATE_TEST):
    for rel, text in (("scripts/a.gd", GATE_PROD), ("test/x_test.gd", test_text)):
        (root / rel).parent.mkdir(parents=True, exist_ok=True)
        (root / rel).write_text(text)
    (root / "tools").mkdir(parents=True, exist_ok=True)
    (root / "tools/table_census.json").write_text(json.dumps(GATE))
    (root / "test/one_core").mkdir()
    return root


def test_gate_tag_is_red_on_one_test_caller(tmp_path):
    res = run(gate_repo(tmp_path), "--gate-tag", "gd_search")
    assert res.returncode == 1
    assert "test_callers gd_search 1 1" in res.stdout
    assert "::error::test caller of gd_search: scripts/a.gd:old_a" in res.stdout


def test_gate_tag_is_green_once_the_test_call_is_removed(tmp_path):
    root = gate_repo(tmp_path)
    (root / "test/x_test.gd").write_text("func t():\n\tpass\n")   # planted fault: the call is gone
    res = run(root, "--gate-tag", "gd_search")
    assert res.returncode == 0
    assert "test_callers gd_search 0 0" in res.stdout


def test_gate_tag_is_green_for_a_tag_no_test_calls(tmp_path):
    res = run(gate_repo(tmp_path), "--gate-tag", "keep")
    assert res.returncode == 0 and "test_callers keep 0 0" in res.stdout


def test_gate_tag_rejects_an_unknown_tag_and_never_writes(tmp_path):
    root = gate_repo(tmp_path)
    res = run(root, "--gate-tag", "nope")
    assert res.returncode == 2 and "unknown planner tag" in res.stderr
    assert run(root, "--write", "--gate-tag", "gd_search").returncode == 2
    assert not (root / "test/one_core/table_census.txt").exists()


QUAL = {**MANIFEST, "tag_vocabulary": "gd_search keep", "planner_tags": {
    "scripts/p.gd": {"gd_search": "shared_fn"}, "scripts/o.gd": {"keep": "shared_fn"}}}


def test_a_test_caller_counts_only_for_the_class_of_the_file(tmp_path):
    root = repo(tmp_path)
    (root / "scripts/p.gd").write_text("class_name Planner\nextends RefCounted\n\nfunc shared_fn() -> void:\n\tpass\n")
    (root / "scripts/o.gd").write_text("class_name Other\nextends RefCounted\n\nfunc shared_fn() -> void:\n\tpass\n")
    (root / "test/x_test.gd").write_text("func t():\n\tOther.shared_fn()\n")   # the same name, another class
    (root / "tools/table_census.json").write_text(json.dumps(QUAL))
    out = run(root).stdout
    assert "test_callers gd_search 0 0" in out and "test_callers keep 1 1" in out
    assert run(root, "--gate-tag", "gd_search").returncode == 0


TOOL_CALL = "extends SceneTree\n\nfunc _init():\n\tvar r = Fixture.old_a(1)   # one qualified call\n"


def tool_repo(root, x=TOOL_CALL, y="extends SceneTree\n\nfunc _init():\n\tpass\n"):
    gate_repo(root)
    for rel, text in (("tools/x.gd", x), ("tools/y.gd", y)):
        (root / rel).write_text(text)
    return root


def test_gate_file_is_red_on_one_qualified_call_in_the_tool(tmp_path):
    res = run(tool_repo(tmp_path), "--gate-file", "tools/x.gd", "--gate-tag", "gd_search")
    assert res.returncode == 1
    assert "tool_callers gd_search tools/x.gd 1" in res.stdout.splitlines()
    assert "::error::tool caller of gd_search: tools/x.gd calls scripts/a.gd:old_a x1" in res.stdout


def test_gate_file_is_green_for_a_comment_only_mention_and_once_the_call_is_removed(tmp_path):
    root = tool_repo(tmp_path, x="extends SceneTree\n\nfunc _init():\n\tpass   # Fixture.old_a(1) is gone\n# Fixture.old_a(2)\n")
    res = run(root, "--gate-file", "tools/x.gd", "--gate-tag", "gd_search")
    assert res.returncode == 0 and res.stdout.splitlines() == ["tool_callers gd_search tools/x.gd 0"]
    (root / "tools/x.gd").write_text(TOOL_CALL)                       # the call is back: red
    assert run(root, "--gate-file", "tools/x.gd", "--gate-tag", "gd_search").returncode == 1
    (root / "tools/x.gd").write_text(TOOL_CALL.replace("Fixture.old_a(1)", "0"))   # planted fault reversed: green
    assert run(root, "--gate-file", "tools/x.gd", "--gate-tag", "gd_search").returncode == 0


def test_gate_file_counts_only_calls_that_name_the_class_of_the_function(tmp_path):
    root = tool_repo(tmp_path, x="func _init():\n\tOther.old_a(1)\n\told_a(2)\n")   # another class / no class: not charged
    assert run(root, "--gate-file", "tools/x.gd", "--gate-tag", "gd_search").returncode == 0


def test_gate_file_takes_a_tag_list_and_several_files_and_judges_each(tmp_path):
    root = tool_repo(tmp_path, x=TOOL_CALL + "\tFixture.old_b()\n")
    res = run(root, "--gate-file", "tools/x.gd", "--gate-file", "tools/y.gd", "--gate-tag", "gd_search,keep")
    assert res.returncode == 1
    assert [ln for ln in res.stdout.splitlines() if ln.startswith("tool_callers")] == [
        "tool_callers gd_search tools/x.gd 1", "tool_callers keep tools/x.gd 1",
        "tool_callers gd_search tools/y.gd 0", "tool_callers keep tools/y.gd 0"]
    assert run(root, "--gate-file", "tools/y.gd", "--gate-tag", "gd_search,keep").returncode == 0


def test_gate_file_on_a_missing_path_is_exit_2_unless_allowed(tmp_path):
    root = tool_repo(tmp_path)
    res = run(root, "--gate-file", "tools/gone.gd", "--gate-tag", "gd_search")
    assert res.returncode == 2 and "no such file" in res.stderr and "tool_callers" not in res.stdout
    res = run(root, "--gate-file", "tools/gone.gd", "--gate-tag", "gd_search", "--allow-missing")
    assert res.returncode == 0 and "tool_callers gd_search tools/gone.gd 0" in res.stdout
    # a missing file next to a red one must not hide the red one
    assert run(root, "--gate-file", "tools/gone.gd", "--gate-file", "tools/x.gd", "--gate-tag", "gd_search",
               "--allow-missing").returncode == 1


def test_gate_file_rejects_a_missing_tag_an_unknown_tag_and_report_modes(tmp_path):
    root = tool_repo(tmp_path)
    assert run(root, "--gate-file", "tools/x.gd").returncode == 2
    assert run(root, "--gate-file", "tools/x.gd", "--gate-tag", "gd_search,nope").returncode == 2
    assert run(root, "--gate-file", "tools/x.gd", "--gate-tag", "gd_search", "--write").returncode == 2
    assert run(root, "--allow-missing", "--gate-tag", "gd_search").returncode == 2
    assert not (root / "test/one_core/table_census.txt").exists()


def test_gate_file_notices_a_tagged_function_that_is_gone_instead_of_counting_zero(tmp_path):
    root = tool_repo(tmp_path)
    (root / "scripts/a.gd").write_text(GATE_PROD.replace("func old_a", "func renamed_a"))   # the tag line is now blind
    res = run(root, "--gate-file", "tools/x.gd", "--gate-tag", "gd_search")
    assert res.returncode != 0 and "scripts/a.gd:old_a not found" in res.stderr

# CC-1: the cast resolvers are a census group of the REAL manifest (the plan's deletion gate counts their callers).
REPO = Path(__file__).resolve().parents[1]
RETIRED_CAST_NAMES = ["_solo_resolve_ai_casts", "_solo_resolve_one_cast", "_solo_resolve_spell_damage",
                     "_solo_prompt_interference", "_solo_remote_interference"]


def test_the_cast_groups_are_empty_and_their_resolvers_are_gone():
    manifest = json.loads((REPO / "tools/table_census.json").read_text())
    assert manifest["groups"].get("cast", []) == [] and manifest["groups"].get("human_cast", []) == []
    main = (REPO / "scripts/main.gd").read_text()
    for name in RETIRED_CAST_NAMES:   # one-core-cast D4/D5 deleted the table's spell resolution
        assert name not in main, name
    printed = run(REPO).stdout.splitlines()
    assert not any(ln.startswith(("cast scripts/", "human_cast scripts/")) for ln in printed)
    committed_rows = [ln for ln in printed if ln.split()[:1] and len(ln.split()) == 5]
    assert not any(ln.startswith(("cast scripts/", "human_cast scripts/")) for ln in committed_rows)


OWNERS = {"groups": ["grp"], "retire": {"door": "step-1/H-1", "rest": "H-2"},
          "functions": {"scripts/a.gd:door": "door", "scripts/a.gd:old_b": "rest"}}


def owned_repo(tmp_path, sneak=False, owner_row=False):
    root = tmp_path if (tmp_path / "scripts/a.gd").exists() else repo(tmp_path)   # callable twice on one tmp dir
    manifest = json.loads(json.dumps(MANIFEST))
    manifest["owners"] = json.loads(json.dumps(OWNERS))
    (root / "scripts/a.gd").write_text(PROD)
    if sneak:   # a NEW prod function that calls the group; listed as an allowed caller so only the owner check can fail
        (root / "scripts/a.gd").write_text(PROD + "\nfunc sneak() -> void:\n\told_a(9)\n")
        manifest["allowed_callers"]["scripts/a.gd:old_a"].append("scripts/a.gd:sneak")
    if owner_row:
        manifest["owners"]["functions"]["scripts/a.gd:sneak"] = "rest"
    (root / "tools/table_census.json").write_text(json.dumps(manifest))
    return root


def test_owner_rows_count_the_call_sites_per_owner_and_the_committed_report_keeps_them_whole(tmp_path):
    root = owned_repo(tmp_path)
    txt = committed(root).read_text().splitlines()
    assert "owner grp door 1 step-1/H-1" in txt and "owner grp rest 1 H-2" in txt and "owner grp TOTAL 2 -" in txt
    assert run(root, "--check").returncode == 0


def test_check_is_red_on_a_call_site_whose_function_has_no_owner_row_and_green_once_it_has_one(tmp_path):
    root = owned_repo(tmp_path)
    committed(root)
    owned_repo(tmp_path, sneak=True)   # the planted fault: a new function calls old_a, no owner row
    res = run(root, "--check")
    assert res.returncode == 1 and "scripts/a.gd:sneak has no owner row" in res.stdout
    owned_repo(tmp_path, sneak=True, owner_row=True)
    assert run(root, "--write").returncode == 0 and run(root, "--check").returncode == 0


def test_the_real_manifest_owner_rows_equal_the_d50_counts():
    rows = [ln.split() for ln in run(REPO).stdout.splitlines() if ln.startswith("owner ")]
    by = {(r[1], r[2]): int(r[3]) for r in rows}
    assert ("hit_save_shared", "TOTAL") not in by and ("dangerous_morale", "TOTAL") not in by   # DROP-1: the Surprise burst's save batch, landing and shooting-morale trigger are deleted, both groups empty (were 2 and 1); less _solo_retreating_strike's 1 site (the defender-step DROP); (the melee DROP took the table melee's 19 + 2) 14 + the idle Shaken branch's end morale (gaps3), less the deleted AI and player volleys' 10 + 1 each; less the skirmish drop (step 28a); less _run_ai_melee's _solo_apply_vs_marks (one-core-melee M1); less the deleted beat runners' 6 + 2 (one-core-beats DROP); less _solo_secret_trap_hits' 2 sites (one-core-effects 1.2); less the spells owner's 5 + 1 (one-core-cast D4 deleted _solo_resolve_spell_damage); less the 7 dangerous terrain + wound morale sites routed through CoreActivation.run_dangerous / run_wound_morale; less Deathstrike's and Self-Destruct's 2 + 2 and _solo_resolve_saves' own 3 (DROP-0b)
    sites = lambda *owners: sum(n for (_, o), n in by.items() if o in owners)
    assert (sites("ai_volley"), sites("human_volley"), sites("melee")) == (0, 0, 0)
    assert sites("deathstrike", "self_destruct") == 0
    assert sum(int(r[3]) for r in rows if r[1] not in ("beats", "activation_start", "move_executor", "move_tree", "move_research") and r[2] != "TOTAL" and not r[4].startswith("P4.D-")) == 0   # less the other_rule_hits owner's 3 (DROP-1: the Surprise burst's save, landing and morale calls); less the melee_exception owner's 1 (the defender-step DROP); no door step of its own (the skirmish drop went in step 28a; the beats DROP took 8; one-core-effects 1.2 took 2; one-core-cast D4 took the spells owner's 5 + 1)   # no door step of its own (the skirmish drop went in step 28a; the beats DROP took 8; one-core-effects 1.2 took 2); less the 7 retired dangerous_morale sites; less the 3 table_internal sites of _solo_resolve_saves (DROP-0b)


def test_by_group_moves_one_groups_sites_to_another_owner_and_leaves_the_other_groups_alone(tmp_path):
    root = owned_repo(tmp_path)
    manifest = json.loads((root / "tools/table_census.json").read_text())
    manifest["owners"]["retire"]["split"] = "S-1"
    manifest["owners"]["by_group"] = {"grp": {"scripts/a.gd:door": "split"}, "other": {"scripts/a.gd:old_b": "split"}}
    (root / "tools/table_census.json").write_text(json.dumps(manifest))
    txt = committed(root).read_text().splitlines()
    assert "owner grp split 1 S-1" in txt and "owner grp rest 1 H-2" in txt and not any(" door " in ln for ln in txt if ln.startswith("owner "))
    assert run(root, "--check").returncode == 0



ACTIVATION_START_GLUE = ["scripts/main.gd:" + n for n in (
    "begin_activation", "_broadcast_restored_position", "_solo_prompt_core_reanimation", "_solo_reanimation_strip_text",
    "_solo_drop_reanimation_ring", "_solo_try_spawn")]
# The Reanimation-only glue the core door keeps is not counted, so its code spans are pinned as ceilings: table logic moved
# back into the glue would grow the table silently. Red = count it, or raise the pin in the same diff and say why.
ACTIVATION_START_GLUE_PINS = {"_broadcast_restored_position": 11, "_solo_reanimation_strip_text": 3,
                              "_solo_drop_reanimation_ring": 12}


def _census_source(rel):
    spec = importlib.util.spec_from_file_location("table_census", SCRIPT)
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod.Source(REPO / rel, rel)


def test_the_real_manifest_retires_the_reanimation_start():
    """The table's Reanimation roll at the activation start is deleted (one-core-reanimation 3.1/3.2): the group lists no
    function, counts 0 lines and has no owners; the glue the core door keeps still exists and stays inside its pins."""
    manifest = json.loads((REPO / "tools/table_census.json").read_text())
    assert manifest["groups"]["activation_start"] == []
    assert "activation_start" not in manifest["owners"]["groups"] and "activation_start" not in manifest["owners"]["by_group"]
    for ident in ACTIVATION_START_GLUE:
        file, _, name = ident.partition(":")
        assert re.search(r"^(?:static\s+)?func\s+%s\(" % name, (REPO / file).read_text(), re.M), ident
    main = _census_source("scripts/main.gd")
    grown = {n: main.code_span(n) for n, pin in ACTIVATION_START_GLUE_PINS.items() if main.code_span(n) > pin}
    assert not grown, f"uncounted Reanimation glue grew past its pin: {grown}"
    printed = run(REPO).stdout.splitlines()
    assert any(ln.split()[:4] == ["activation_start", "TOTAL", "0", "0"] for ln in printed)
    assert not [ln for ln in printed if ln.startswith("owner activation_start ")]
    assert run(REPO, "--check", "--base", "HEAD").returncode == 0

BEATS_GROUP = []   # S05: the human Strafing resolver moved to CoreActivation; no counted beats lines remain
# solo_begin_spot (NmlCore.spot_round_open) and CoreActivation.human_strafing (NmlCore.human_strafe_drop_open) are beats adapters


def test_the_real_manifest_retires_the_beats_family():
    """The beats family has no counted table lines left: every pre-attack beat root is either deleted or a core door
    adapter, so no owner rows remain for it."""
    manifest = json.loads((REPO / "tools/table_census.json").read_text())
    assert sorted(manifest["groups"]["beats"]) == BEATS_GROUP
    rows = [ln.split() for ln in run(REPO).stdout.splitlines() if ln.startswith("owner beats ")]
    assert not rows


def test_movement_board_queries_are_covered_by_the_movement_sweep():
    manifest = json.loads((REPO / "tools/table_census.json").read_text())
    sweep = manifest["sweeps"]["movement"]
    names = ("bands_for_model", "bands_for_unit_board")
    queries = {f"scripts/movement_range_controller.gd:{name}" for name in names}
    assert "movement" in sweep["groups"]
    assert not queries.intersection(manifest["groups"]["movement"])
    assert queries.issubset(sweep["adapters"])


def test_raw_and_human_band_queries_stay_in_the_movement_sweep():
    manifest = json.loads((REPO / "tools/table_census.json").read_text())
    names = ("move_bands_for_props", "move_band_rule_names_for_props", "ui_bands_for_model", "_with_human_move_rules")
    queries = {f"scripts/movement_range_controller.gd:{name}" for name in names}
    queries.update(f"scripts/solo/solo_controller.gd:{name}" for name in ("move_bands_for_unit", "sim_move_bands"))
    assert not queries.intersection(manifest["groups"]["movement"])
    assert queries.issubset(manifest["sweeps"]["movement"]["adapters"])


def test_regroup_keeps_the_query_and_the_ai_preference_separate():
    manifest = json.loads((REPO / "tools/table_census.json").read_text())
    query = "scripts/solo/solo_controller.gd:_regroup_pick"
    choice = "scripts/solo/solo_controller.gd:_regroup_prefers_rush"
    assert query not in manifest["groups"]["coherency"]
    assert query in manifest["sweeps"]["coherency"]["adapters"]
    assert choice in manifest["ai_layer"]


def test_effective_attacks_is_a_targeting_adapter():
    manifest = json.loads((REPO / "tools/table_census.json").read_text())
    forward = "scripts/solo/solo_controller.gd:effective_attacks"
    assert forward not in manifest["groups"]["targeting"]
    assert forward in manifest["sweeps"]["targeting"]["adapters"]


# The round planner file and the four choosing functions of the controller are AI layer now (manifest `ai_layer`).
PROFILE_FILE = "scripts/solo/ai_shooting.gd"
MOVE_TREE_GROUP = ["scripts/solo/solo_controller.gd:_act"]


def test_the_real_manifest_counts_the_move_family_with_its_own_owners():
    """one-core-move 1.5 / 4.1..4.5: move_tree is counted with owners naming
    one-core-move tasks; move_executor, move_research, the GDScript search (gd_search), movement_planner.gd,
    move_recorder.gd, leaf evaluator and research files are gone."""
    manifest = json.loads((REPO / "tools/table_census.json").read_text())
    for g in ("move_executor", "move_tree", "move_research", "move_files"):
        assert g in manifest["groups"], f"missing census group {g}"
    assert manifest["groups"]["move_executor"] == []
    assert manifest["groups"]["move_files"] == []
    sweep = manifest["sweeps"]["weapon_profiles"]
    assert sweep["adapter_files"] == [PROFILE_FILE]
    names = "profiles_in_range strafing_rule_name strafing_profiles melee_profiles _ap_of _rating_of _has_rule _field_i"
    assert set(sweep["adapters"]) == {f"{PROFILE_FILE}:{name}" for name in names.split()}
    assert sorted(manifest["groups"]["move_tree"]) == MOVE_TREE_GROUP
    assert manifest["groups"]["move_research"] == []
    printed = run(REPO).stdout.splitlines()
    for g in ("move_tree",):
        rows = [ln.split() for ln in printed if ln.startswith(f"owner {g} ")]
        owners = {r[2]: r[4] for r in rows if r[2] != "TOTAL"}
        assert owners and all(step.startswith("one-core-move/") for step in owners.values()), (g, owners)
    assert run(REPO, "--check", "--base", "HEAD").returncode == 0
    assert run(REPO, "--gate-tag", "gd_search").returncode == 0



# --- ai_layer: AI choices are listed with a reason, leave the counter and are guarded against dice ---------------
AI_PROD = """class_name Chooser
extends RefCounted

func pick_spot(spots: Array) -> int:
	return spots.size() - 1   # randi() in a comment is not a die

func pick_die() -> int:
	return _rng.randi_range(1, 6)

func resolve() -> int:
	return pick_spot([])
"""
AI_RULES = "extends Node\n\nfunc _solo_hits() -> int:\n\treturn Chooser.pick_spot([])\n\nfunc _ai_turn() -> int:\n\treturn Chooser.pick_spot([])\n"
PICK = "scripts/solo/chooser.gd:pick_spot"
AI_MANIFEST = {"groups": {"grp": ["scripts/solo/chooser.gd:resolve"], "rules": []}, "ai_layer": {}}


def ai_repo(root, manifest, rules=""):
    for rel, text in (("scripts/solo/chooser.gd", AI_PROD), ("scripts/main.gd", rules or "extends Node\n")):
        (root / rel).parent.mkdir(parents=True, exist_ok=True)
        (root / rel).write_text(text)
    for sub in ("tools", "test/one_core"):
        (root / sub).mkdir(parents=True, exist_ok=True)
    (root / "tools/table_census.json").write_text(json.dumps(manifest))
    return root


def ai_manifest(layer, grp=("scripts/solo/chooser.gd:resolve",), rules=()):
    return {"groups": {"grp": list(grp), "rules": list(rules)}, "ai_layer": layer}


def test_an_empty_ai_layer_prints_its_block_and_leaves_the_counter_alone(tmp_path):
    root = ai_repo(tmp_path, {"groups": AI_MANIFEST["groups"]})
    before = run(root).stdout
    assert "AI LAYER" not in before                       # no section in the manifest: the report is as it was
    (root / "tools/table_census.json").write_text(json.dumps(AI_MANIFEST))
    after = run(root).stdout
    assert after == before.replace("TABLE LINES LEFT: 2\n", "AI LAYER LINES: 0\nTABLE LINES LEFT: 2\n")
    assert committed(root).read_text().endswith("AI LAYER LINES: 0\nTABLE LINES LEFT: 2\n") and run(root, "--check").returncode == 0


def test_an_ai_layer_id_leaves_its_group_and_the_counter_and_is_listed_with_lines_and_reason(tmp_path):
    both = ("scripts/solo/chooser.gd:resolve", PICK)
    root = ai_repo(tmp_path, ai_manifest({}, grp=both))
    assert "grp TOTAL 5 1 0\nrules TOTAL 0 0 0\nAI LAYER LINES: 0\nTABLE LINES LEFT: 5\n" in run(root).stdout
    committed(root)
    (root / "tools/table_census.json").write_text(json.dumps(ai_manifest({PICK: "picks  a spot; no dice"})))
    assert run(root, "--check").returncode == 1           # a move the committed report does not show is stale
    assert run(root, "--write").returncode == 0 and run(root, "--check").returncode == 0
    out = run(root).stdout
    assert f"grp TOTAL 2 0 0\nrules TOTAL 0 0 0\nAI LAYER LINES: 3\nai_layer {PICK} 3 picks a spot; no dice\nTABLE LINES LEFT: 2\n" in out
    assert (root / "test/one_core/table_census.txt").read_text().endswith(
        f"AI LAYER LINES: 3\nai_layer {PICK} 3 picks a spot; no dice\nTABLE LINES LEFT: 2\n")
    (root / "tools/table_census.json").write_text(json.dumps(ai_manifest({PICK: "another reason"})))
    res = run(root, "--check")                            # the committed reason is part of the report
    assert res.returncode == 1 and "counter is stale" in res.stdout
    (root / "tools/table_census.json").write_text(json.dumps(ai_manifest({})))
    res = run(root, "--check")                            # an id cannot drop out of both lists while it exists
    assert res.returncode == 1 and f"{PICK} is missing from tools/table_census.json" in res.stdout


def test_check_is_red_on_an_ai_layer_id_that_is_also_counted(tmp_path):
    both = ("scripts/solo/chooser.gd:resolve", PICK)
    root = ai_repo(tmp_path, ai_manifest({PICK: "picks a spot"}, grp=both))
    for mode in ("--check", "--write"):
        res = run(root, mode)
        assert res.returncode == 1 and f"ai_layer {PICK} is also counted in group grp as {PICK}" in res.stdout
    assert not (root / "test/one_core/table_census.txt").exists()
    # a function of a counted whole file is still counted with the file: listing it would subtract nothing
    (root / "tools/table_census.json").write_text(json.dumps(ai_manifest({PICK: "picks a spot"}, grp=["scripts/solo/chooser.gd"])))
    res = run(root, "--check")
    assert res.returncode == 1 and f"ai_layer {PICK} is also counted in group grp as scripts/solo/chooser.gd:" in res.stdout
    # a whole file and one of its functions, both in ai_layer, would list the same lines twice
    twice = ai_manifest({PICK: "picks a spot", "scripts/solo/chooser.gd": "the chooser"}, grp=[])
    (root / "tools/table_census.json").write_text(json.dumps(twice))
    res = run(root, "--check")
    assert res.returncode == 1 and f"ai_layer {PICK} overlaps the ai_layer id scripts/solo/chooser.gd:" in res.stdout
    (root / "tools/table_census.json").write_text(json.dumps(ai_manifest({PICK: "picks a spot"})))
    assert run(root, "--write").returncode == 0 and run(root, "--check").returncode == 0


def test_check_is_red_on_an_ai_layer_id_without_a_reason(tmp_path):
    for reason in ("", "   ", None, 7):
        root = ai_repo(tmp_path, ai_manifest({PICK: reason}))
        res = run(root, "--check")
        assert res.returncode == 1 and f"ai_layer {PICK} has no reason" in res.stdout, repr(reason)
    assert run(root, "--write").returncode == 1


def test_check_is_red_on_a_dice_token_inside_an_ai_layer_id(tmp_path):
    die = "scripts/solo/chooser.gd:pick_die"
    root = ai_repo(tmp_path, ai_manifest({die: "claims to be a choice"}))
    res = run(root, "--check")
    assert res.returncode == 1 and f"ai_layer {die} holds a dice or random token (_rng, randi_range)" in res.stdout
    whole = ai_manifest({"scripts/solo/chooser.gd": "the whole chooser"}, grp=[])
    (root / "tools/table_census.json").write_text(json.dumps(whole))
    res = run(root, "--check")                            # a whole file is searched whole
    assert res.returncode == 1 and "ai_layer scripts/solo/chooser.gd holds a dice or random token" in res.stdout
    (root / "tools/table_census.json").write_text(json.dumps(ai_manifest({PICK: "picks a spot"})))
    assert run(root, "--write").returncode == 0           # the commented randi() in pick_spot is not a die


def test_every_dice_entry_point_is_a_dice_token():
    spec = importlib.util.spec_from_file_location("table_census", SCRIPT)
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    for code in ("_draw_traced(1, 3, \"d3\")", "main._solo_tray_roll(n)", "_owner_roll(u)", "_owner_roll_fallback(u)",
                 "_solo_human_free_roll(u)", "core.core_roll(3)", "quick_roll()", "DeploymentRollOff.roll_off(a)",
                 "randi() % 6", "randf()", "randi_range(1, 6)", "randf_range(0, 1)", "rng.randfn()", "randomize()",
                 "_rng.seed = 4", "tray_rng.state", "RandomNumberGenerator.new()", "pool.shuffle()", "pool.pick_random()",
                 "_solo_parry_roll(2, unit)", "_solo_roll_ignore_group(t, 3, 5, name)", "dice_roller_control.roll()",
                 "dice_roller_control.reroll(indices)"):
        assert mod.DICE.search(code), code
    for code in ("plan_with_rollout(state)", "SoloController.unit_in_reserve(u)", "scroll_to(3)", "var operand := 1",
                 "enrolled.size()", "_roller_label(u)", "wrong.append(x)", "var rng := int(d.get(\"range\", 0))",
                 "if rng > 0:", "payroll(3)"):
        assert not mod.DICE.search(code), code


def test_check_is_red_on_an_ai_layer_id_that_is_not_in_the_source(tmp_path):
    for ghost in ("scripts/solo/chooser.gd:vanished", "scripts/solo/gone.gd"):
        root = ai_repo(tmp_path, ai_manifest({ghost: "was a choice"}))
        for mode in ("--check", "--write"):
            res = run(root, mode)
            assert res.returncode == 1 and f"ai_layer {ghost} is not in the source" in res.stdout


def test_check_is_red_on_an_ai_layer_function_called_from_counted_rule_code(tmp_path):
    rule = "scripts/main.gd:_solo_hits"
    root = ai_repo(tmp_path, ai_manifest({PICK: "picks a spot"}, rules=[rule]), AI_RULES)
    res = run(root, "--check")
    assert res.returncode == 1 and f"ai_layer {PICK} is called from rule code {rule} (group rules)" in res.stdout
    assert "_ai_turn" not in res.stdout                   # an uncounted caller (the AI's own turn) is no offender
    assert "chooser.gd:resolve (" not in res.stdout       # nor is the AI's own counted decision code outside main.gd
    whole = ai_manifest({"scripts/solo/chooser.gd": "the whole chooser"}, grp=[], rules=[rule])
    (root / "tools/table_census.json").write_text(json.dumps(whole))
    res = run(root, "--check")                            # a whole file: its class name inside the rule function
    assert res.returncode == 1 and f"ai_layer scripts/solo/chooser.gd is used by rule code {rule} (group rules)" in res.stdout
    # once the rule function is no longer counted (deleted from the table), the same entry is green
    (root / "tools/table_census.json").write_text(json.dumps(ai_manifest({PICK: "picks a spot"})))
    assert run(root, "--write").returncode == 0 and run(root, "--check").returncode == 0


def test_the_real_tree_body_cannot_be_declared_ai_layer(tmp_path):
    """The planted fault on the real sources: the decision-tree body still holds the controller's dice stream (it hands
    it to the core's Bounding roll), so moving it to ai_layer is red. The token list is the guard's to name."""
    act = "scripts/solo/solo_controller.gd:_act"
    manifest = json.loads((REPO / "tools/table_census.json").read_text())
    manifest["groups"]["move_tree"].remove(act)
    manifest["ai_layer"][act] = "claims to be a choice"
    (tmp_path / "m.json").write_text(json.dumps(manifest))
    res = run(REPO, "--manifest", str(tmp_path / "m.json"), "--txt", str(tmp_path / "t.txt"), "--check")
    assert res.returncode == 1 and f"ai_layer {act} holds a dice or random token (" in res.stdout


# --- the dice guard follows calls (by name, transitively) ---------------------------------------------------------
CHAIN_PROD = """class_name Chain
extends RefCounted

func pick_near(spots: Array) -> int:
	return _score(spots)

func pick_far(spots: Array) -> int:
	return Helper.rank(spots)

func loop_a(n: int) -> int:
	return loop_b(n)

func loop_b(n: int) -> int:
	return loop_a(n - 1) if n > 0 else pure(n)

func pure(n: int) -> int:
	return n + 1

func spin_a(n: int) -> int:
	return spin_b(n)

func spin_b(n: int) -> int:
	return spin_a(n - 1) if n > 0 else _score([])

func in_range(d: Dictionary) -> bool:
	var rng := int(d.get("range", 0))
	return rng > 0 and pure(rng) > 1

func _score(spots: Array) -> int:
	return randi_range(0, spots.size())
"""
CHAIN_HELPER = """class_name Helper
extends RefCounted

static func rank(spots: Array) -> int:
	return _tie_break(spots)

static func _tie_break(spots: Array) -> int:
	var tray := RandomNumberGenerator.new()
	return tray.randi_range(0, spots.size())
"""


def chain_repo(root, *names):
    for rel, text in (("scripts/solo/chain.gd", CHAIN_PROD), ("scripts/solo/helper.gd", CHAIN_HELPER), ("scripts/main.gd", "extends Node\n")):
        (root / rel).parent.mkdir(parents=True, exist_ok=True)
        (root / rel).write_text(text)
    for sub in ("tools", "test/one_core"):
        (root / sub).mkdir(parents=True, exist_ok=True)
    layer = {"scripts/solo/chain.gd:" + n: "claims to be a choice" for n in names}
    (root / "tools/table_census.json").write_text(json.dumps({"groups": {"grp": []}, "ai_layer": layer}))
    return root


def test_only_the_core_move_query_bypasses_the_table_writer(tmp_path):
    root = chain_repo(tmp_path, "ask_move")
    script = root / "scripts/solo/chain.gd"
    fixture = """class_name Chain

static func ask_move(sc: SoloController, other):
    return sc._core_node_ready().unit_move(1)

static func unit_move(value):
    return land_move()

static func land_move():
    return randi_range(1, 6)
"""
    script.write_text(fixture)
    res = run(root, "--write")
    assert res.returncode == 0, res.stdout
    for call in ("unit_move(1)", "Chain.unit_move(1)", "other.unit_move(1)",
                 "other._core_node_ready().unit_move(1)", "sc._core_node_ready().unit_move(unit_move(1))"):
        script.write_text(fixture.replace("sc._core_node_ready().unit_move(1)", call))
        res = run(root, "--check")
        assert res.returncode == 1 and (
            "chain.gd:unit_move -> scripts/solo/chain.gd:land_move -> randi_range" in res.stdout), call
    script.write_text(fixture.replace("sc: SoloController", "sc"))
    assert "chain.gd:unit_move -> scripts/solo/chain.gd:land_move -> randi_range" in run(root, "--check").stdout
    (root / "scripts/solo/helper.gd").write_text(
        "class_name SoloController\nfunc _core_node_ready():\n    return randi_range(1, 6)\n")
    script.write_text(fixture)
    res = run(root, "--check")
    assert res.returncode == 1 and "helper.gd:_core_node_ready -> randi_range" in res.stdout


def test_check_is_red_when_a_helper_of_an_ai_layer_id_rolls(tmp_path):
    res = run(chain_repo(tmp_path, "pick_near"), "--check")
    assert res.returncode == 1 and ("ai_layer scripts/solo/chain.gd:pick_near reaches a dice or random token by calls: "
                                    "scripts/solo/chain.gd:pick_near -> scripts/solo/chain.gd:_score -> randi_range") in res.stdout
    assert run(tmp_path, "--write").returncode == 1


def test_check_is_red_when_the_die_is_two_calls_down_in_another_file(tmp_path):
    res = run(chain_repo(tmp_path, "pick_far"), "--check")
    assert res.returncode == 1 and ("scripts/solo/chain.gd:pick_far -> scripts/solo/helper.gd:rank -> "
                                    "scripts/solo/helper.gd:_tie_break -> RandomNumberGenerator, randi_range") in res.stdout


def test_a_call_cycle_ends_green_without_a_die_and_red_with_one_behind_it(tmp_path):
    root = chain_repo(tmp_path, "loop_a", "loop_b", "pure")
    res = subprocess.run([sys.executable, str(SCRIPT), "--root", str(root), "--write", "--txt",
                          str(root / "test/one_core/table_census.txt")], capture_output=True, text=True, timeout=60)
    assert res.returncode == 0 and "reaches a dice" not in res.stdout
    assert run(root, "--check").returncode == 0
    assert "AI LAYER LINES: 9\n" in (root / "test/one_core/table_census.txt").read_text()
    res = subprocess.run([sys.executable, str(SCRIPT), "--root", str(chain_repo(tmp_path, "spin_a")), "--check", "--txt",
                          str(tmp_path / "spin.txt")],
                         capture_output=True, text=True, timeout=60)
    assert res.returncode == 1 and ("scripts/solo/chain.gd:spin_a -> scripts/solo/chain.gd:spin_b -> "
                                    "scripts/solo/chain.gd:_score -> randi_range") in res.stdout


def test_a_local_named_rng_that_holds_a_range_is_not_a_die(tmp_path):
    root = chain_repo(tmp_path, "in_range")
    res = run(root, "--write")
    assert res.returncode == 0, res.stdout
    assert run(root, "--check").returncode == 0
    with (root / "scripts/solo/chain.gd").open("a") as f:   # a real generator under the same name stays a die
        f.write("\nfunc with_generator(rng: RandomNumberGenerator, pool: Array) -> void:\n\tHelper.mix(pool, rng)\n")
    chain_repo_layer = {"scripts/solo/chain.gd:with_generator": "claims to be a choice"}
    (root / "tools/table_census.json").write_text(json.dumps({"groups": {"grp": []}, "ai_layer": chain_repo_layer}))
    res = run(root, "--check")
    assert res.returncode == 1 and "holds a dice or random token (RandomNumberGenerator, rng)" in res.stdout


# --- round 3: autoload singletons, capitalised receiver variables, property get/set bodies -------------------------
def plant_repo(root, chooser, extra):
    """`chooser`: the text of scripts/solo/pick.gd (its `pick` is the ai_layer id); `extra`: {rel: text}."""
    for rel, text in {"scripts/solo/pick.gd": chooser, "scripts/main.gd": "extends Node\n", **extra}.items():
        (root / rel).parent.mkdir(parents=True, exist_ok=True)
        (root / rel).write_text(text)
    for sub in ("tools", "test/one_core"):
        (root / sub).mkdir(parents=True, exist_ok=True)
    layer = {"scripts/solo/pick.gd:pick": "claims to be a choice"}
    (root / "tools/table_census.json").write_text(json.dumps({"groups": {"grp": []}, "ai_layer": layer}))
    return root


ROLLS = "extends Node\n\nfunc draw_it() -> int:\n\treturn randi_range(1, 6)\n"
QUIET = "extends Node\n\nfunc draw_it() -> int:\n\treturn 4\n"


def test_check_is_red_when_an_autoload_singleton_without_class_name_rolls(tmp_path):
    root = plant_repo(tmp_path, "extends RefCounted\n\nfunc pick() -> int:\n\treturn Global.draw_it()\n",
                      {"scripts/globals.gd": ROLLS, "scripts/other.gd": QUIET,
                       "project.godot": "[application]\nname=\"x\"\n\n[autoload]\n\nGlobal=\"*res://scripts/globals.gd\"\n\n[debug]\n"})
    res = run(root, "--check")
    assert res.returncode == 1 and ("scripts/solo/pick.gd:pick -> scripts/globals.gd:draw_it -> randi_range") in res.stdout
    (root / "scripts/globals.gd").write_text(QUIET)       # the same call on a singleton that rolls nothing is green
    assert run(root, "--write").returncode == 0


def test_check_is_red_when_a_capitalised_receiver_variable_rolls(tmp_path):
    chooser = "extends RefCounted\n\nfunc pick() -> int:\n\tvar Helper := HelperA.new()\n\treturn Helper.draw_it()\n"
    root = plant_repo(tmp_path, chooser, {"scripts/helper_a.gd": "class_name HelperA\n" + ROLLS})
    res = run(root, "--check")
    assert res.returncode == 1 and ("scripts/solo/pick.gd:pick -> scripts/helper_a.gd:draw_it -> randi_range") in res.stdout
    # an engine class stays unfollowed: a capitalised name that is no script, no autoload and not declared in the file
    engine = "extends RefCounted\n\nfunc pick() -> int:\n\treturn FileAccess.draw_it()\n"
    assert run(plant_repo(tmp_path, engine, {}), "--write").returncode == 0


def test_check_is_red_when_a_property_getter_rolls(tmp_path):
    chooser = ("extends RefCounted\n\nvar value: int:\n\tget:\n\t\treturn randi_range(1, 6)\n\n"
               "func pick() -> int:\n\treturn value + 1\n")
    res = run(plant_repo(tmp_path, chooser, {}), "--check")
    assert res.returncode == 1 and "scripts/solo/pick.gd:pick -> scripts/solo/pick.gd:value -> randi_range" in res.stdout
    # the getter of another script, read through a value
    other = "extends RefCounted\n\nfunc pick(box) -> int:\n\treturn box.face_up + 1\n"
    box = "extends RefCounted\n\nvar face_up: int:\n\tget: return _draw()\n\nfunc _draw() -> int:\n\treturn randi() % 6\n"
    res = run(plant_repo(tmp_path, other, {"scripts/box.gd": box}), "--check")
    assert res.returncode == 1 and ("scripts/solo/pick.gd:pick -> scripts/box.gd:face_up -> scripts/box.gd:_draw -> randi") in res.stdout
    plain = "extends RefCounted\n\nvar value: int = 3\n\nfunc pick() -> int:\n\treturn value + 1\n"
    (tmp_path / "scripts/box.gd").unlink()
    assert run(plant_repo(tmp_path, plain, {}), "--write").returncode == 0


# --- `file:NAME` ids: a top-level data declaration is counted, gated and guarded like a function --------------------
DATA_PROD = """class_name Chooser
extends RefCounted

# the file header is nobody's
const SAVE_TARGET := 5
## weights of the AI's own pick
const PICK_WEIGHTS := {
	"near": 2,
}

func save_on(face: int) -> bool:
	return face >= SAVE_TARGET

func pick_spot(spots: Array) -> int:
	return spots.size() * int(PICK_WEIGHTS["near"])
"""
SAVE, WEIGHTS = "scripts/solo/chooser.gd:SAVE_TARGET", "scripts/solo/chooser.gd:PICK_WEIGHTS"
SAVE_ON = "scripts/solo/chooser.gd:save_on"


def data_repo(root, manifest, rules="extends Node\n"):
    ai_repo(root, manifest, rules)
    (root / "scripts/solo/chooser.gd").write_text(DATA_PROD)
    return root


def test_a_top_level_declaration_is_a_counted_id_with_its_span_and_readers(tmp_path):
    root = data_repo(tmp_path, {"groups": {"grp": [SAVE, SAVE_ON]}, "allowed_callers": {SAVE: ["@grp"]}})
    out = run(root).stdout                                # 2 lines to the next declaration (its trailing comment), 1 reader
    assert f"grp {SAVE} 2 1 0\n" in out and "TABLE LINES LEFT: 5\n" in out
    committed(root)
    assert run(root, "--check").returncode == 0
    reader = "extends Node\n\nfunc _ready() -> void:\n\tprint(Chooser.SAVE_TARGET)\n"
    (root / "scripts/main.gd").write_text(reader)         # a new reader in another file is gated like a new caller
    res = run(root, "--check")
    assert res.returncode == 1 and f"new caller of {SAVE}: scripts/main.gd:_ready" in res.stdout


def test_an_unknown_declaration_id_is_refused(tmp_path):
    root = data_repo(tmp_path, {"groups": {"grp": ["scripts/solo/chooser.gd:NO_SUCH_CONST"]}})
    res = run(root)
    assert res.returncode != 0 and "scripts/solo/chooser.gd:NO_SUCH_CONST not found" in res.stdout + res.stderr


def test_check_is_red_on_an_ai_layer_declaration_read_by_counted_code(tmp_path):
    root = data_repo(tmp_path, ai_manifest({WEIGHTS: "weights of the AI's own pick"}, grp=[SAVE_ON]))
    assert run(root, "--write").returncode == 0           # read by the uncounted pick only: an AI-layer declaration
    assert f"AI LAYER LINES: 4\nai_layer {WEIGHTS} 4 weights of the AI's own pick\n" in run(root).stdout
    res = run(data_repo(tmp_path, ai_manifest({SAVE: "a number"}, grp=[SAVE_ON])), "--check")
    assert res.returncode == 1                            # the counted save_on reads it, in the AI's own file too
    assert f"ai_layer {SAVE} is read by counted code {SAVE_ON} (group grp): rule data stays counted" in res.stdout
    rule = "scripts/main.gd:_solo_hits"
    rules = "extends Node\n\nfunc _solo_hits() -> int:\n\treturn Chooser.SAVE_TARGET\n"
    res = run(data_repo(tmp_path, ai_manifest({SAVE: "a number"}, grp=[], rules=[rule]), rules), "--check")
    assert res.returncode == 1 and f"ai_layer {SAVE} is called from rule code {rule} (group rules)" in res.stdout


def test_check_is_red_on_a_whole_ai_layer_file_whose_declaration_counted_code_reads(tmp_path):
    other = "class_name Saver\nextends RefCounted\n\nfunc roll_target() -> int:\n\treturn Chooser.SAVE_TARGET\n"
    manifest = ai_manifest({"scripts/solo/chooser.gd": "the whole chooser"}, grp=["scripts/solo/saver.gd:roll_target"])
    root = data_repo(tmp_path, manifest)
    (root / "scripts/solo/saver.gd").write_text(other)
    res = run(root, "--check")
    assert res.returncode == 1 and ("ai_layer scripts/solo/chooser.gd: its declaration SAVE_TARGET is read by counted code "
                                    "scripts/solo/saver.gd:roll_target (group grp): rule data stays counted") in res.stdout
    (root / "scripts/solo/saver.gd").write_text(other.replace("Chooser.SAVE_TARGET", "5"))
    assert run(root, "--write").returncode == 0 and run(root, "--check").returncode == 0


SWEEP_PROD = """class_name Fixture
extends RefCounted

func rule_entry() -> void:
	_helper()
	_pack()

func _helper() -> int:
	return 9

func _pack() -> void:
	_core.call("door", 1)

func _shared() -> void:
	pass

func outsider() -> void:
	_shared()
	_roller()

func _roller() -> int:
	return _draw_traced(1, 6, "d6")
"""


def sweep_repo(tmp_path, groups, adapters, more=None):
    root = repo(tmp_path)
    (root / "scripts/a.gd").write_text(SWEEP_PROD)
    manifest = {"groups": {"fam": groups}, "allowed_callers": {i: ["@fam"] for i in groups},
                "sweeps": {"family": {"groups": ["fam"], "adapters": adapters}}}
    manifest.update(more or {})
    (root / "tools/table_census.json").write_text(json.dumps(manifest))
    return root


def test_an_adapter_is_listed_with_lines_and_reason_and_never_enters_the_counter(tmp_path):
    root = sweep_repo(tmp_path, ["scripts/a.gd:rule_entry", "scripts/a.gd:_helper"],
                      {"scripts/a.gd:_pack": "packs the query of the door and applies its answer"})
    out = run(root).stdout.splitlines()
    assert "ADAPTER LINES: 3" in out
    assert "adapter family scripts/a.gd:_pack 3 packs the query of the door and applies its answer" in out
    assert out[-1] == "TABLE LINES LEFT: 7"            # rule_entry 4 + _helper 3; the adapter's 3 lines are not in it
    txt = committed(root)
    assert "adapter family scripts/a.gd:_pack 3 packs the query of the door and applies its answer" in txt.read_text().splitlines()
    assert run(root, "--check").returncode == 0


def test_check_is_red_on_a_swept_function_that_nobody_classified(tmp_path):
    # _helper is called by rule_entry only: every caller sits in the family, so it belongs to the sweep
    root = sweep_repo(tmp_path, ["scripts/a.gd:rule_entry"], {"scripts/a.gd:_pack": "packs the query of the door"})
    res = run(root, "--check")
    assert res.returncode == 1
    assert "sweep family: scripts/a.gd:_helper is not classified" in res.stdout
    assert "_shared" not in res.stdout and "_roller" not in res.stdout   # their caller is outside the family
    assert run(root, "--write").returncode == 1


def test_adapter_file_requires_every_function_even_without_callers(tmp_path):
    root = repo(tmp_path)
    path = root / "tools/table_census.json"
    file = "scripts/a.gd"
    sw = {"groups": ["fam"], "adapter_files": [file],
          "adapters": {f"{file}:{name}": "forwards" for name in ("old_a", "old_b", "door")}}
    path.write_text(json.dumps({"groups": {"fam": []}, "sweeps": {"family": sw}}))
    report = committed(root)
    assert "adapter_file scripts/a.gd 13 0" in report.read_text()
    assert "TABLE LINES LEFT: 0" in report.read_text()
    assert run(root, "--check").returncode == 0
    for extra in ("static func forgotten():\n\tpass\n", "const LIMIT = 9\n", "var die = randi()\n"):
        (root / file).write_text(PROD + extra)
        failure = run(root, "--write")
        assert failure.returncode == 1 and "adapter file scripts/a.gd" in failure.stdout
    (root / file).write_text(PROD)
    del sw["adapter_files"]
    path.write_text(json.dumps({"groups": {"fam": []}, "sweeps": {"family": sw}}))
    assert "scripts/a.gd is missing" in run(root, "--check").stdout


def test_check_is_red_when_a_classified_adapter_leaves_the_manifest_but_not_the_code(tmp_path):
    root = sweep_repo(tmp_path, ["scripts/a.gd:rule_entry", "scripts/a.gd:_helper"],
                      {"scripts/a.gd:_pack": "packs the query of the door", "scripts/a.gd:_shared": "a relay"})
    committed(root)
    manifest = json.loads((root / "tools/table_census.json").read_text())
    del manifest["sweeps"]["family"]["adapters"]["scripts/a.gd:_shared"]   # outsider still calls it: the closure is silent
    (root / "tools/table_census.json").write_text(json.dumps(manifest))
    res = run(root, "--check")
    assert res.returncode == 1
    assert "scripts/a.gd:_shared is missing from tools/table_census.json" in res.stdout


def test_check_is_red_on_an_adapter_that_breaks_a_guard(tmp_path):
    cases = (({"scripts/a.gd:_helper": "a relay"}, "adapter scripts/a.gd:_helper is also counted in group fam"),
             ({"scripts/a.gd:_pack": " "}, "adapter scripts/a.gd:_pack has no reason"),
             ({"scripts/a.gd:_roller": "a relay"}, "adapter scripts/a.gd:_roller holds a dice or random token"),
             ({"scripts/a.gd:gone": "a relay"}, "adapter scripts/a.gd:gone is not in the source"),
             ({"scripts/a.gd": "a relay"}, "adapter scripts/a.gd is not a function id"))
    for i, (adapters, message) in enumerate(cases):
        root = sweep_repo(tmp_path / str(i), ["scripts/a.gd:rule_entry", "scripts/a.gd:_helper"],
                          {"scripts/a.gd:_pack": "packs the query of the door", **adapters})
        res = run(root, "--check")
        assert res.returncode == 1, message
        assert message in res.stdout


def test_a_bare_call_in_a_file_that_defines_its_own_function_of_that_name_is_not_a_caller(tmp_path):
    root = repo(tmp_path)
    (root / "scripts/b.gd").write_text("class_name Bee\nfunc old_b() -> void:\n\tpass\n\nfunc other() -> void:\n\told_b()\n\tFixture.old_b()\n")
    (root / "scripts/c.gd").write_text("func third() -> void:\n\tBee.old_b()\n")   # names the OTHER class: Bee's old_b
    out = run(root).stdout.splitlines()
    assert "grp scripts/a.gd:old_b 3 1 1" in out       # b.gd's bare old_b() is b.gd's own; Fixture.old_b() is a caller
    res = run(root, "--check")
    assert "new caller of scripts/a.gd:old_b: scripts/b.gd:other" in res.stdout


def test_no_member_of_a_whole_file_ai_layer_id_is_exempt_for_rule_code_not_even_by_a_named_neutral_entry(tmp_path):
    # Review probe: a member that reads table state (no die in it) named "neutral" must not let counted rule code use
    # the AI layer; there is no exemption key, so a manifest that still carries one changes nothing.
    rule = "scripts/main.gd:_solo_hits"
    whole = ai_manifest({"scripts/solo/chooser.gd": "the whole chooser"}, grp=[], rules=[rule])
    probe = AI_PROD + '\nfunc reach_bonus(unit) -> float:\n\treturn float(unit.get("range_bonus_in"))\n'
    rules = "extends Node\n\nfunc _solo_hits(u) -> float:\n\treturn Chooser.reach_bonus(u)\n"
    root = ai_repo(tmp_path, whole, rules)
    (root / "scripts/solo/chooser.gd").write_text(probe)
    used = f"ai_layer scripts/solo/chooser.gd is used by rule code {rule} (group rules)"
    for neutral in ({}, {"scripts/solo/chooser.gd:reach_bonus": "reads a stat, decides nothing"}):
        whole["ai_layer_neutral"] = neutral
        (root / "tools/table_census.json").write_text(json.dumps(whole))
        res = run(root, "--check")
        assert res.returncode == 1 and used in res.stdout, (neutral, res.stdout)


def git_repo(tmp_path):
    """The fixture as a git repo on `main` with the census tool in it (the base report runs the base's own tool)."""
    root = repo(tmp_path)
    (root / "tools/table_census.py").write_text(SCRIPT.read_text())
    git(root, "init", "-q", "-b", "main")
    git(root, "add", "-A")
    git(root, "commit", "-q", "-m", "base")
    return root


def git(root, *args):
    return subprocess.run(["git", "-C", str(root), "-c", "user.name=t", "-c", "user.email=t@invalid", *args],
                          capture_output=True, text=True, check=True).stdout.strip()


def grow(root, func, n):
    """Add n comment lines at the top of `func`'s body in the fixture's scripts/a.gd."""
    path = root / "scripts/a.gd"
    lines = path.read_text().splitlines(True)
    at = next(i for i, ln in enumerate(lines) if ln.startswith(f"func {func}("))
    path.write_text("".join(lines[:at + 1] + [f"\t# pad {func} {k}\n" for k in range(n)] + lines[at + 1:]))


def test_two_census_prs_merge_without_a_conflict_and_check_against_their_base(tmp_path):
    # Two branches grow two different counted functions by different amounts. With a committed report both rewrote
    # its TOTAL rows and counter, so the second merge conflicted on a generated file; now nothing generated is committed.
    root = git_repo(tmp_path)
    base = git(root, "rev-parse", "HEAD")
    for branch, func, n in (("a", "old_a", 1), ("b", "old_b", 2)):
        git(root, "checkout", "-q", "-b", branch, base)
        grow(root, func, n)
        git(root, "commit", "-qam", f"grow {func}")
    git(root, "checkout", "-q", "a")
    git(root, "merge", "-q", "--no-edit", "b")   # check=True: a conflict raises
    assert not (root / "test/one_core/table_census.txt").exists()
    res = run(root, "--check", "--base", base)
    assert "TABLE LINES LEFT: 20 (base " in res.stdout and "-> 26 (this tree)" in res.stdout   # old_a +1, old_b +2, whole +3
    assert res.returncode == 1 and "::error::table census grew above the base (local run)" in res.stdout   # growth is red
    assert "-grp scripts/a.gd:old_b 3 0" in res.stdout and "+grp scripts/a.gd:old_b 5 0" in res.stdout   # the diff names it


def ci_check(root, tmp_path, base, event, labels):
    """--check as the hygiene job runs it: GitHub Actions env, an event payload; the API is unreachable, so the payload
    labels decide."""
    (tmp_path / "event.json").write_text(json.dumps({"pull_request": {"number": 7, "labels": [{"name": n} for n in labels]}}))
    env = {**os.environ, "GITHUB_ACTIONS": "true", "GITHUB_EVENT_NAME": event, "GITHUB_EVENT_PATH": str(tmp_path / "event.json"),
           "GITHUB_REPOSITORY": "o/r", "GITHUB_API_URL": "http://127.0.0.1:9"}
    return subprocess.run([sys.executable, str(SCRIPT), "--root", str(root), "--check", "--base", base],
                          capture_output=True, text=True, env=env)


def push_check(origin, branch):
    """Run the hygiene job from its depth-one checkout, without an explicit base."""
    root = origin.parent / branch
    git(origin, "clone", "-q", "--depth=1", "--branch", branch, origin.as_uri(), str(root))
    event = origin.parent / "push.json"
    event.write_text(json.dumps({"repository": {"default_branch": "main"}}))
    env = {**os.environ, "GITHUB_ACTIONS": "true", "GITHUB_EVENT_NAME": "push",
           "GITHUB_REF": f"refs/heads/{branch}", "GITHUB_EVENT_PATH": str(event)}
    return subprocess.run([sys.executable, str(SCRIPT), "--root", str(root), "--check"],
                          capture_output=True, text=True, env=env)


def test_feature_push_after_merging_main_does_not_report_mains_row_removal(tmp_path):
    origin = git_repo(tmp_path / "origin")
    git(origin, "checkout", "-qb", "feature")
    git(origin, "commit", "-q", "--allow-empty", "-m", "branch work")
    git(origin, "checkout", "-q", "main")
    path = origin / "tools/table_census.json"
    manifest = json.loads(path.read_text())
    manifest["groups"]["grp"].remove("scripts/a.gd:old_b")
    manifest["allowed_callers"]["scripts/a.gd:old_a"].append("scripts/a.gd:old_b")
    path.write_text(json.dumps(manifest))
    git(origin, "commit", "-qam", "remove a row but keep the function")
    base = git(origin, "rev-parse", "main")
    git(origin, "checkout", "-q", "feature")
    git(origin, "merge", "-q", "--no-edit", "main")
    git(origin, "checkout", "-q", "main")
    git(origin, "commit", "-q", "--allow-empty", "-m", "advance main past the merge base")

    res = push_check(origin, "feature")
    assert res.returncode == 0, res.stdout + res.stderr
    assert f"(base {base[:9]})" in res.stdout


def test_main_push_still_compares_with_the_first_parent(tmp_path):
    origin = git_repo(tmp_path / "origin")
    git(origin, "commit", "-q", "--allow-empty", "-m", "push to main")
    parent = git(origin, "rev-parse", "HEAD^1")
    res = push_check(origin, "main")
    assert res.returncode == 0, res.stdout + res.stderr
    assert f"(base {parent[:9]})" in res.stdout


def test_census_growth_is_red_in_a_pr_unless_it_carries_the_census_growth_label(tmp_path):
    root = git_repo(tmp_path / "r")
    base = git(root, "rev-parse", "HEAD")
    grow(root, "old_a", 1)
    red = ci_check(root, tmp_path, base, "pull_request", ["bug"])
    assert red.returncode == 1 and "::error::table census grew above the base (no label census-growth)" in red.stdout
    green = ci_check(root, tmp_path, base, "pull_request", ["census-growth"])
    assert green.returncode == 0 and "::warning::table census grew above the base (label census-growth)" in green.stdout
    push = ci_check(root, tmp_path, base, "push", [])   # main after an accepted merge stays green; the PR run is the gate
    assert push.returncode == 0 and "::warning::table census grew above the base (push run" in push.stdout
    shrink = git_repo(tmp_path / "s")
    sbase = git(shrink, "rev-parse", "HEAD")
    a = shrink / "scripts/a.gd"
    a.write_text(a.read_text().replace("# a comment that mentions old_a(1) is not a caller\n", ""))   # old_a 4 -> 3 lines
    res = ci_check(shrink, tmp_path, sbase, "pull_request", [])
    assert res.returncode == 0 and "TABLE LINES LEFT: 20 (base " in res.stdout and "-> 18 (this tree)" in res.stdout


def test_the_base_check_stays_red_on_a_stale_manifest(tmp_path):
    root = git_repo(tmp_path)
    base = git(root, "rev-parse", "HEAD")
    manifest = json.loads((root / "tools/table_census.json").read_text())
    manifest["groups"]["grp"].remove("scripts/a.gd:old_b")   # dropped from the manifest, still in the code
    (root / "tools/table_census.json").write_text(json.dumps(manifest))
    res = run(root, "--check", "--base", base)
    assert res.returncode == 1 and "census function scripts/a.gd:old_b is missing" in res.stdout


def test_base_needs_check_without_a_txt(tmp_path):
    root = repo(tmp_path)
    for args in (("--base", "HEAD"), ("--check", "--base", "HEAD", "--txt", str(tmp_path / "r.txt"))):
        res = subprocess.run([sys.executable, str(SCRIPT), "--root", str(root), *args], capture_output=True, text=True)
        assert res.returncode == 2, args


WRITTEN = """{
  "groups": {
    "grp": [
      "scripts/a.gd:old_a",
      "scripts/a.gd:old_b"
    ],
    "whole": [
      "scripts/a.gd"
    ]
  },
  "allowed_callers": {
    "scripts/a.gd:old_a": [
      "scripts/a.gd:door",
      "@grp"
    ],
    "scripts/a.gd:old_b": []
  }
}
"""


def test_write_puts_one_list_entry_per_line_keeps_every_order_and_writes_the_same_bytes_twice(tmp_path):
    # The manifest is a data list for the size hook: --write (no --txt needed) turns the one-line arrays of a hand edit
    # into one entry per line. Nothing is sorted: "groups" stays before "allowed_callers", "@grp" after the door.
    root = repo(tmp_path)
    path = root / "tools/table_census.json"
    before = json.loads(path.read_text())
    for _ in range(2):
        res = subprocess.run([sys.executable, str(SCRIPT), "--root", str(root), "--write"], capture_output=True, text=True)
        assert res.returncode == 0, res.stdout + res.stderr
        assert path.read_text() == WRITTEN
    assert json.loads(path.read_text()) == before


def test_the_committed_manifest_is_in_the_form_write_gives_it():
    """A hand edit that leaves a one-line array or another indent is red here; `--write` puts it right."""
    spec = importlib.util.spec_from_file_location("table_census", SCRIPT)
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    text = (REPO / "tools/table_census.json").read_text()
    assert text == mod.manifest_text(json.loads(text)), "run: python3 tools/table_census.py --write"


FACT = "scripts/a.gd:door"
FACTS = {"groups": {"grp": ["scripts/a.gd:old_a", "scripts/a.gd:old_b"]}, "allowed_callers": MANIFEST["allowed_callers"],
         "rule_facts": {FACT: "who strikes first   (Counter)"}}


def facts_repo(tmp_path, manifest=FACTS):
    root = git_repo(tmp_path)
    (root / "tools/table_census.json").write_text(json.dumps(manifest))
    git(root, "commit", "-qam", "manifest")
    return root, git(root, "rev-parse", "HEAD")


def test_rule_facts_are_counted_apart_from_the_table_counter_and_their_first_list_is_no_growth(tmp_path):
    root, _ = facts_repo(tmp_path, {k: v for k, v in FACTS.items() if k != "rule_facts"})
    base = git(root, "rev-parse", "HEAD")
    before = run(root).stdout
    assert "RULE FACT" not in before                      # no section: the report is as it was
    (root / "tools/table_census.json").write_text(json.dumps(FACTS))
    out = run(root).stdout
    assert out == before.replace("TABLE LINES LEFT: 7\n", "RULE FACT LINES LEFT: 3\n"
                                 f"rule_fact {FACT} 3 who strikes first (Counter)\nTABLE LINES LEFT: 7\n")
    res = run(root, "--check", "--base", base)            # the base had no section: the first list sets the base
    assert res.returncode == 0 and "RULE FACT LINES LEFT: ? (base " in res.stdout and "-> 3 (this tree)" in res.stdout
    assert committed(root).read_text().endswith(f"RULE FACT LINES LEFT: 3\nrule_fact {FACT} 3 who strikes first (Counter)\n"
                                                "TABLE LINES LEFT: 7\n")


def test_check_is_red_when_a_rule_fact_function_grows_and_green_when_a_finished_move_drops_its_id(tmp_path):
    root, base = facts_repo(tmp_path)
    assert run(root, "--check", "--base", base).returncode == 0
    grow(root, "door", 1)
    res = run(root, "--check", "--base", base)
    assert res.returncode == 1 and "::error::table census grew above the base (local run)" in res.stdout
    assert "RULE FACT LINES LEFT: 3 (base " in res.stdout and "-> 4 (this tree)" in res.stdout
    assert f"-rule_fact {FACT} 3 who strikes first (Counter)" in res.stdout and f"+rule_fact {FACT} 4" in res.stdout
    git(root, "checkout", "-q", "--", "scripts/a.gd")
    (root / "tools/table_census.json").write_text(json.dumps({**FACTS, "rule_facts": {}}))
    res = run(root, "--check", "--base", base)            # the function now asks the core: its id leaves, the number falls
    assert res.returncode == 0 and "-> 0 (this tree)" in res.stdout and "missing" not in res.stdout


def test_check_is_red_on_a_rule_fact_whose_function_is_gone(tmp_path):
    root, base = facts_repo(tmp_path)
    src = root / "scripts/a.gd"
    src.write_text(src.read_text().split("func door()")[0])
    for args in (("--check", "--base", base), ("--write",)):
        res = run(root, *args)
        assert res.returncode == 1 and f"::error::rule_fact {FACT} is not a function in the source" in res.stdout, args
    for ghost in ("scripts/a.gd", "scripts/gone.gd:f"):   # a whole file or a missing file is no function id
        (root / "tools/table_census.json").write_text(json.dumps({**FACTS, "rule_facts": {ghost: "a fact"}}))
        assert f"rule_fact {ghost} is not a function in the source" in run(root, "--check", "--base", base).stdout


def test_check_is_red_on_a_rule_fact_that_is_also_counted_ai_layer_or_an_adapter(tmp_path):
    root, base = facts_repo(tmp_path)
    for extra, kind in (({"ai_layer": {FACT: "picks a target"}}, "ai_layer"),
                        ({"sweeps": {"s": {"groups": ["grp"], "adapters": {FACT: "asks a door"}}}}, "adapter of sweep s"),
                        ({"groups": {"grp": [*FACTS["groups"]["grp"], FACT]}}, "group grp"),
                        ({"groups": {"grp": ["scripts/a.gd"]}}, "group grp")):
        (root / "tools/table_census.json").write_text(json.dumps({**FACTS, **extra}))
        res = run(root, "--check", "--base", base)
        assert res.returncode == 1 and f"::error::rule_fact {FACT} is also listed as " in res.stdout, kind
        assert f"({kind}): a function is counted once" in res.stdout, kind
    (root / "tools/table_census.json").write_text(json.dumps({**FACTS, "rule_facts": {FACT: "  "}}))
    res = run(root, "--check", "--base", base)
    assert res.returncode == 1 and f"rule_fact {FACT} has no reason" in res.stdout


def test_growth_accepted_sends_bearer_token_only_when_github_token_is_set(tmp_path):
    """Live label refresh sends `Authorization: Bearer <token>` when GITHUB_TOKEN is set and omits it when unset."""
    import http.server
    import threading

    spec = importlib.util.spec_from_file_location("table_census", SCRIPT)
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)

    seen = []
    require_auth = [False]

    class Handler(http.server.BaseHTTPRequestHandler):
        def do_GET(self):
            auth = self.headers.get("Authorization")
            seen.append((self.path, auth))
            if require_auth[0] and auth != "Bearer test-token-123":
                self.send_response(403)
                self.end_headers()
                self.wfile.write(b'{"message":"rate limit exceeded"}')
                return
            self.send_response(200)
            self.send_header("Content-Type", "application/json")
            self.end_headers()
            self.wfile.write(json.dumps([{"name": "census-growth"}]).encode())

        def log_message(self, fmt, *args):
            pass

    server = http.server.HTTPServer(("127.0.0.1", 0), Handler)
    port = server.server_address[1]
    thread = threading.Thread(target=server.serve_forever, daemon=True)
    thread.start()
    try:
        event_path = tmp_path / "event.json"
        # Stale payload lacks the label; only the live API refresh returns census-growth.
        event_path.write_text(json.dumps({"pull_request": {"number": 7, "labels": []}}))
        base_env = {
            "GITHUB_ACTIONS": "true",
            "GITHUB_EVENT_NAME": "pull_request",
            "GITHUB_EVENT_PATH": str(event_path),
            "GITHUB_REPOSITORY": "o/r",
            "GITHUB_API_URL": f"http://127.0.0.1:{port}",
        }

        # With GITHUB_TOKEN set: sends Bearer header and succeeds even when unauthenticated calls 403.
        require_auth[0] = True
        accepted, why = mod.growth_accepted({**base_env, "GITHUB_TOKEN": "test-token-123"})
        assert (accepted, why) == (True, "label census-growth")
        assert seen[-1] == ("/repos/o/r/issues/7/labels", "Bearer test-token-123")

        # Without GITHUB_TOKEN: sends no Authorization header and still works when the API answers.
        require_auth[0] = False
        accepted, why = mod.growth_accepted(base_env)
        assert (accepted, why) == (True, "label census-growth")
        assert seen[-1] == ("/repos/o/r/issues/7/labels", None)

        # Empty or whitespace-only GITHUB_TOKEN: sends no Authorization header.
        for blank in ("", "   "):
            accepted, why = mod.growth_accepted({**base_env, "GITHUB_TOKEN": blank})
            assert (accepted, why) == (True, "label census-growth")
            assert seen[-1] == ("/repos/o/r/issues/7/labels", None)
    finally:
        server.shutdown()
        server.server_close()


def test_hygiene_workflow_census_step_passes_github_token():
    """The hygiene workflow passes GITHUB_TOKEN into the table census step so live label lookups are authenticated."""
    import re

    wf = (REPO / ".github/workflows/hygiene.yml").read_text(encoding="utf-8")
    m = re.search(
        r"^      - name: Table census counter is current\n((?:        .*\n|\n)*)",
        wf,
        re.M,
    )
    assert m, "Table census counter is current step not found in .github/workflows/hygiene.yml"
    step_body = m.group(1)
    assert re.search(r"^\s+env:\s*\n(?:\s+\w+:\s*.*\n)*?\s+GITHUB_TOKEN:\s*\$\{\{\s*secrets\.GITHUB_TOKEN\s*\}\}", step_body, re.M), (
        f"census step must pass GITHUB_TOKEN: ${{{{ secrets.GITHUB_TOKEN }}}} in env:\n{step_body}"
    )


def test_rule_marks_travel():
    """Run on every table change, including script-only pull requests."""
    from online_unit_marks_test import assert_rule_marks_travel
    assert_rule_marks_travel()


def test_base_report_removes_its_archive_when_the_tool_is_stopped(tmp_path):
    """SIGTERM skips a context manager's finally: the archive tmp????????/base.tar must not be left behind."""
    root = repo(tmp_path / "repo")
    git = shutil.which("git")
    subprocess.run([git, "init", "-q", str(root)], check=True)
    subprocess.run([git, "-C", str(root), "config", "user.email", "test@example.invalid"], check=True)
    subprocess.run([git, "-C", str(root), "config", "user.name", "test"], check=True)
    subprocess.run([git, "-C", str(root), "add", "-A"], check=True)
    subprocess.run([git, "-C", str(root), "commit", "-qm", "fixture"], check=True)
    ref = subprocess.run([git, "-C", str(root), "rev-parse", "HEAD"],
                         capture_output=True, text=True, check=True).stdout.strip()
    ready = tmp_path / "archiving"
    stop = tmp_path / "stop"
    shim = tmp_path / "bin/git"
    shim.parent.mkdir()
    shim.write_text("#!/bin/sh\n"
                    'for a in "$@"; do\n'
                    '  if [ "$a" = archive ]; then\n'
                    f'    : > "{ready}"\n'
                    f'    while [ ! -f "{stop}" ]; do sleep 0.05; done\n'
                    '    exit 0\n'
                    '  fi\n'
                    'done\n'
                    f'exec "{git}" "$@"\n')
    shim.chmod(0o755)
    tmp = tmp_path / "tmp"
    tmp.mkdir()
    env = {k: v for k, v in os.environ.items() if not k.startswith("GITHUB_")}
    env.update(PATH=f"{shim.parent}:{env.get('PATH', '')}", TMPDIR=str(tmp))
    output = tmp_path / "census.log"
    with output.open("wb") as stream:
        proc = subprocess.Popen([sys.executable, "-u", str(SCRIPT), "--root", str(root), "--check", "--base", ref],
                                stdout=stream, stderr=subprocess.STDOUT, env=env)
    try:
        # tempfile briefly creates a probe file. Only git archive runs with the cleanup handler installed.
        deadline = time.monotonic() + 30
        while not ready.is_file():
            status = proc.poll()
            if status is not None or time.monotonic() >= deadline:
                reason = f"exited with {status}" if status is not None else "timed out after 30s"
                raise AssertionError(f"census {reason} before git archive\n{output.read_text(errors='replace')}")
            time.sleep(0.05)
        assert any(path.is_dir() for path in tmp.iterdir()), "git archive started without its temporary folder"
        proc.terminate()
        proc.wait(timeout=10)
    finally:
        stop.write_text("stop")
        if proc.poll() is None:
            proc.kill()
            proc.wait(timeout=10)
    assert list(tmp.iterdir()) == [], f"the stopped tool left its archive folder behind: {list(tmp.iterdir())}"
