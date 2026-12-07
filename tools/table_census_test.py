"""Contract checks for tools/table_census.py on a three-function fixture (built at test time)."""
import importlib.util
import json
from pathlib import Path
import re
import subprocess
import sys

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
    return subprocess.run([sys.executable, str(SCRIPT), "--root", str(root), *args],
                          capture_output=True, text=True, check=False)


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
CAST_GROUP = ["scripts/main.gd:_solo_resolve_ai_casts", "scripts/main.gd:_solo_resolve_one_cast",
              "scripts/main.gd:_solo_resolve_spell_damage"]


def test_the_real_manifest_lists_the_cast_resolvers_as_group_cast():
    manifest = json.loads((REPO / "tools/table_census.json").read_text())
    assert sorted(manifest["groups"].get("cast", [])) == CAST_GROUP
    printed = run(REPO).stdout.splitlines()
    for ident in CAST_GROUP:   # one row per resolver: group, id, lines, prod callers, test callers
        assert any(ln.startswith(f"cast {ident} ") and len(ln.split()) == 5 for ln in printed), ident
    assert any(ln.startswith("cast TOTAL ") for ln in printed)
    committed_rows = (REPO / "test/one_core/table_census.txt").read_text().splitlines()
    assert sum(ln.startswith("cast scripts/main.gd:") for ln in committed_rows) == 3   # lines + prod callers only


# The player's cast and the table's interference prompts are group human_cast of the REAL manifest; the foe machine's
# online answer (the spell branch of _rpc_request_roll) is a listed, counted caller of the prompt, not a member.
HUMAN_CAST_GROUP = ["scripts/main.gd:_run_human_cast", "scripts/main.gd:_solo_prompt_interference",
                    "scripts/main.gd:_solo_remote_interference"]


def test_the_real_manifest_lists_the_human_cast_and_the_remote_interference_entry():
    manifest = json.loads((REPO / "tools/table_census.json").read_text())
    assert sorted(manifest["groups"].get("human_cast", [])) == HUMAN_CAST_GROUP
    prompt = "scripts/main.gd:_solo_prompt_interference"
    assert "scripts/main.gd:_rpc_request_roll" in manifest["allowed_callers"].get(prompt, [])
    printed = run(REPO).stdout.splitlines()
    for ident in HUMAN_CAST_GROUP:
        assert any(ln.startswith(f"human_cast {ident} ") and len(ln.split()) == 5 for ln in printed), ident
    row = next(ln.split() for ln in printed if ln.startswith(f"human_cast {prompt} "))
    assert int(row[3]) >= 5   # the human cast, the AI cast's two prompts (local, own slot online), the remote ask, the foe machine's answer
    committed_rows = (REPO / "test/one_core/table_census.txt").read_text().splitlines()
    assert sum(ln.startswith("human_cast scripts/main.gd:") for ln in committed_rows) == 3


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
    assert by[("hit_save_shared", "TOTAL")] == 42 and by[("dangerous_morale", "TOTAL")] == 13   # 14 + the idle Shaken branch's end morale (gaps3), less the deleted AI and player volleys' 10 + 1 each; less the skirmish drop (step 28a); less _run_ai_melee's _solo_apply_vs_marks (one-core-melee M1)
    sites = lambda *owners: sum(n for (_, o), n in by.items() if o in owners)
    assert (sites("ai_volley"), sites("human_volley"), sites("melee")) == (0, 0, 21)
    assert sites("deathstrike", "self_destruct") == 4
    assert sum(int(r[3]) for r in rows if r[1] not in ("beats", "activation_start", "move_executor", "move_tree", "move_research") and r[2] != "TOTAL" and not r[4].startswith("P4.D-")) == 30   # no door step of its own (the skirmish drop went in step 28a)


def test_by_group_moves_one_groups_sites_to_another_owner_and_leaves_the_other_groups_alone(tmp_path):
    root = owned_repo(tmp_path)
    manifest = json.loads((root / "tools/table_census.json").read_text())
    manifest["owners"]["retire"]["split"] = "S-1"
    manifest["owners"]["by_group"] = {"grp": {"scripts/a.gd:door": "split"}, "other": {"scripts/a.gd:old_b": "split"}}
    (root / "tools/table_census.json").write_text(json.dumps(manifest))
    txt = committed(root).read_text().splitlines()
    assert "owner grp split 1 S-1" in txt and "owner grp rest 1 H-2" in txt and not any(" door " in ln for ln in txt if ln.startswith("owner "))
    assert run(root, "--check").returncode == 0



ACTIVATION_START_GROUP = sorted(["scripts/main.gd:" + n for n in (
    "_solo_apply_reanimation", "_solo_base_radius", "_solo_reanimation_anchors", "_solo_reanimation_aura_end",
    "_solo_reanimation_choice_matters", "_solo_reanimation_mapped", "_solo_reanimation_on_surface",
    "_solo_reanimation_pick_spots", "_solo_reanimation_spot", "_solo_reanimation_spot_ok", "_solo_resolve_reanimation",
    "_solo_try_reanimation", "_solo_unit_wounds_max")]
    + ["scripts/solo/solo_controller.gd:" + n for n in (
        "_reanimation_is_hero", "reanimation_aura_carrier", "reanimation_candidates", "reanimation_chain_missing",
        "reanimation_member_lacks_rule", "reanimation_members", "reanimation_models", "reanimation_pick_step",
        "reanimation_plan", "reanimation_pool", "rule_is_aura_granted")])
ACTIVATION_START_GLUE = ["scripts/main.gd:" + n for n in (
    "begin_activation", "_solo_apply_reanimation_entry", "_broadcast_restored_position", "_solo_prompt_reanimation_allocation",
    "_solo_reanimation_strip_text", "_solo_drop_reanimation_ring", "_solo_try_spawn")] + ["scripts/solo/solo_controller.gd:has_exact_rule"]
# The Reanimation-only glue is not counted, so its code spans are pinned as ceilings: table logic moved out of a member into
# the glue would lower the census silently. Red = count the moved logic, or raise the pin in the same diff and say why.
ACTIVATION_START_GLUE_PINS = {"_solo_apply_reanimation_entry": 52, "_broadcast_restored_position": 11,
                              "_solo_prompt_reanimation_allocation": 70, "_solo_reanimation_strip_text": 3,
                              "_solo_drop_reanimation_ring": 12}


def _census_source(rel):
    spec = importlib.util.spec_from_file_location("table_census", SCRIPT)
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod.Source(REPO / rel, rel)


def test_the_real_manifest_counts_the_reanimation_start_with_its_own_owners():
    """The table's Reanimation roll at the activation start is counted (main.gd roots + SoloController helpers); the glue
    that lands the core's answer later is not; every prod site has an owner naming the one-core-reanimation task."""
    manifest = json.loads((REPO / "tools/table_census.json").read_text())
    assert sorted(manifest["groups"]["activation_start"]) == ACTIVATION_START_GROUP
    assert not set(manifest["groups"]["activation_start"]) & set(ACTIVATION_START_GLUE)
    for ident in ACTIVATION_START_GLUE:   # a misspelled glue name would make the disjoint check above pass for nothing
        file, _, name = ident.partition(":")
        assert re.search(r"^(?:static\s+)?func\s+%s\(" % name, (REPO / file).read_text(), re.M), ident
    main = _census_source("scripts/main.gd")
    grown = {n: main.code_span(n) for n, pin in ACTIVATION_START_GLUE_PINS.items() if main.code_span(n) > pin}
    assert not grown, f"uncounted Reanimation glue grew past its pin: {grown}"
    printed = run(REPO).stdout.splitlines()
    rows = [ln.split() for ln in printed if ln.startswith("owner activation_start ")]
    owners = {r[2]: (int(r[3]), r[4]) for r in rows if r[2] != "TOTAL"}
    assert owners and all(step.startswith("one-core-reanimation/") for _, step in owners.values())
    assert owners["reanim_begin_activation"] == (1, "one-core-reanimation/3.1")   # the one door into the table path
    tasks = REPO / "openspec/changes/one-core-reanimation/tasks.md"
    if tasks.is_file():   # the retire tokens name tasks of that change; checked once the change folder is on main
        numbers = set(re.findall(r"^- \[[ x]\] (\d+\.\d+) ", tasks.read_text(), re.M))
        assert {step.split("/")[1] for _, step in owners.values()} <= numbers
    assert next(int(r[3]) for r in rows if r[2] == "TOTAL") == sum(n for n, _ in owners.values())
    total = next(ln.split() for ln in printed if ln.startswith("activation_start TOTAL "))
    assert int(total[2]) > 400 and int(total[3]) > 0
    assert run(REPO, "--check").returncode == 0

BEATS_GROUP = sorted("scripts/main.gd:" + n for n in (
    "_solo_apply_breath_attack", "_solo_apply_crossing_attack", "_solo_apply_mend", "_solo_apply_mind_control",
    "_solo_apply_piercing_tag", "_solo_apply_precision_tag", "_solo_apply_precision_target", "_solo_apply_reckless_piercing",
    "_solo_apply_storm_attack", "_solo_apply_strafing", "_solo_apply_surprise_attack", "_solo_apply_teleport",
    "_solo_apply_utility_buffs", "_solo_human_strafing", "_solo_resolve_spot", "_solo_try_precision_spot", "solo_begin_spot"))


def test_the_real_manifest_counts_the_beats_family_with_its_own_owners():
    """Every pre-attack beat root is counted, every prod site has a beats owner (the AI body's beat sites are not charged
    to its Dangerous owner), and each owner names the one-core-beats step that retires it."""
    manifest = json.loads((REPO / "tools/table_census.json").read_text())
    assert sorted(manifest["groups"]["beats"]) == BEATS_GROUP
    rows = [ln.split() for ln in run(REPO).stdout.splitlines() if ln.startswith("owner beats ")]
    owners = {r[2]: r[4] for r in rows if r[2] != "TOTAL"}
    assert owners and all(step.startswith("one-core-beats/") for step in owners.values())
    assert "dangerous_ai_activation" not in owners and owners["beats_human_activation"] == "one-core-beats/human-door"
    total = next(int(r[3]) for r in rows if r[2] == "TOTAL")
    assert total == sum(int(r[3]) for r in rows if r[2] != "TOTAL") > 0


MOVE_FILES_GROUP = sorted([
    "scripts/solo/movement_planner.gd", "scripts/solo/move_recorder.gd",
    "scripts/solo/ai_mission_eval.gd", "scripts/solo/ai_clone.gd",
    "scripts/solo/policy_order.gd", "scripts/solo/ai_round_planner.gd",
    "scripts/solo/ai_shooting.gd",
])
MOVE_TREE_GROUP = sorted("scripts/solo/solo_controller.gd:" + n for n in (
    "_act", "_solve_position", "_plan_for_round", "prime_round_plan", "_difficulty_target_pick"))
MOVE_RESEARCH_GROUP = sorted("scripts/solo/solo_controller.gd:" + n for n in (
    "_clone_active", "_solve_clone", "_teacher_rows_on", "_teacher_row",
    "_flush_teacher_row", "_nearest_menu_entry", "_playout_net_gate", "_pick_features_wanted"))


def test_the_real_manifest_counts_the_move_family_with_its_own_owners():
    """one-core-move 1.5: move_executor, move_tree, move_research and move_files are counted with owners naming
    one-core-move tasks; the deleted corridor probe and the core-routed charge_path_probe are not in move_executor."""
    manifest = json.loads((REPO / "tools/table_census.json").read_text())
    for g in ("move_executor", "move_tree", "move_research", "move_files"):
        assert g in manifest["groups"], f"missing census group {g}"
    assert sorted(manifest["groups"]["move_files"]) == MOVE_FILES_GROUP
    assert sorted(manifest["groups"]["move_tree"]) == MOVE_TREE_GROUP
    assert sorted(manifest["groups"]["move_research"]) == MOVE_RESEARCH_GROUP
    exec_group = set(manifest["groups"]["move_executor"])
    assert "scripts/solo/solo_controller.gd:_execute_move" in exec_group
    assert "scripts/solo/solo_controller.gd:_plan_positions" in exec_group
    assert "scripts/solo/solo_controller.gd:_plan_move" in exec_group
    for retired in ("charge_path_probe", "_charge_path_probe_impl",
                    "charge_snap_fits_unit_budget", "charge_snap_failed_clauses"):
        assert f"scripts/solo/solo_controller.gd:{retired}" not in exec_group
    printed = run(REPO).stdout.splitlines()
    for g in ("move_executor", "move_tree", "move_research"):
        rows = [ln.split() for ln in printed if ln.startswith(f"owner {g} ")]
        owners = {r[2]: r[4] for r in rows if r[2] != "TOTAL"}
        assert owners and all(step.startswith("one-core-move/") for step in owners.values()), (g, owners)
    assert run(REPO, "--check").returncode == 0

