"""Contract checks for tools/census_merge.py, the row-by-row merge driver of tools/table_census.json."""
import json
from pathlib import Path
import subprocess
import sys

SCRIPT = Path(__file__).with_name("census_merge.py")
sys.path.insert(0, str(SCRIPT.parent))
from table_census import manifest_text  # noqa: E402

BASE = {
    "schema": "nml-table-census-v1",
    "notes": ["first note", "second note"],
    "groups": {"grp": ["scripts/a.gd:one", "scripts/a.gd:two", "scripts/a.gd:three"]},
    "rule_facts": {
        "scripts/a.gd:alpha": "whether alpha holds (Rule A).",
        "scripts/a.gd:beta": "whether beta holds (Rule B).",
        "scripts/a.gd:gamma": "whether gamma holds (Rule C).",
        "scripts/a.gd:delta": "whether delta holds (Rule D).",
    },
    "planner_tags": {"scripts/a.gd": {"table_live": "a_fn b_fn c_fn", "tree": "x_fn"}},
}


def edit(change):
    doc = json.loads(json.dumps(BASE))
    change(doc)
    return doc


def drop(section, key):
    return lambda doc: doc[section].pop(key)


def write_sides(tmp_path, ours, theirs):
    paths = []
    for name, doc in (("base", BASE), ("ours", ours), ("theirs", theirs)):
        path = tmp_path / f"{name}.json"
        path.write_text(manifest_text(doc))
        paths.append(path)
    return paths


def driver(tmp_path, ours, theirs):
    base, ours_p, theirs_p = write_sides(tmp_path, ours, theirs)
    proc = subprocess.run([sys.executable, str(SCRIPT), str(base), str(ours_p), str(theirs_p)],
                          capture_output=True, text=True)
    return proc.returncode, ours_p.read_text(), proc.stderr


def test_plain_text_merge_conflicts_on_adjacent_deletions(tmp_path):
    # RED as it stands without the driver: two PRs that delete neighbouring rows overlap as one text hunk.
    base, ours_p, theirs_p = write_sides(tmp_path, edit(drop("rule_facts", "scripts/a.gd:beta")),
                                         edit(drop("rule_facts", "scripts/a.gd:gamma")))
    proc = subprocess.run(["git", "merge-file", str(ours_p), str(base), str(theirs_p)], capture_output=True)
    assert proc.returncode != 0 and "<<<<<<<" in ours_p.read_text()


def test_adjacent_deletions_merge_clean(tmp_path):
    rc, text, err = driver(tmp_path, edit(drop("rule_facts", "scripts/a.gd:beta")),
                           edit(drop("rule_facts", "scripts/a.gd:gamma")))
    assert rc == 0, err
    want = edit(lambda d: [d["rule_facts"].pop(k) for k in ("scripts/a.gd:beta", "scripts/a.gd:gamma")])
    assert text == manifest_text(want)


def test_delete_against_edit_of_the_same_row_is_a_conflict(tmp_path):
    def reword(doc):
        doc["rule_facts"]["scripts/a.gd:beta"] = "whether beta holds (Rule B, reworded)."
    rc, text, err = driver(tmp_path, edit(drop("rule_facts", "scripts/a.gd:beta")), edit(reword))
    assert rc == 1
    assert "<<<<<<<" in text and "rule_facts/scripts/a.gd:beta" in err


def test_same_row_changed_differently_is_a_conflict(tmp_path):
    def reword(text):
        return lambda doc: doc["rule_facts"].__setitem__("scripts/a.gd:alpha", text)
    rc, _, err = driver(tmp_path, edit(reword("one reason.")), edit(reword("another reason.")))
    assert rc == 1 and "rule_facts/scripts/a.gd:alpha" in err


def test_both_sides_add_different_rows_and_keep_both_in_place(tmp_path):
    def add_after(after, key, reason):
        def change(doc):
            items = list(doc["rule_facts"].items())
            at = [k for k, _ in items].index(after) + 1
            doc["rule_facts"] = dict(items[:at] + [(key, reason)] + items[at:])
        return change
    rc, text, err = driver(tmp_path, edit(add_after("scripts/a.gd:alpha", "scripts/a.gd:new_ours", "ours (R).")),
                           edit(add_after("scripts/a.gd:gamma", "scripts/a.gd:new_theirs", "theirs (R).")))
    assert rc == 0, err
    assert list(json.loads(text)["rule_facts"]) == [
        "scripts/a.gd:alpha", "scripts/a.gd:new_ours", "scripts/a.gd:beta", "scripts/a.gd:gamma",
        "scripts/a.gd:new_theirs", "scripts/a.gd:delta"]


def test_lists_merge_as_ordered_sets(tmp_path):
    def ours(doc):
        doc["groups"]["grp"].remove("scripts/a.gd:one")
        doc["notes"].append("ours note")
    def theirs(doc):
        doc["groups"]["grp"].remove("scripts/a.gd:two")
        doc["groups"]["grp"].insert(0, "scripts/a.gd:zero")
        doc["notes"].append("theirs note")
    rc, text, err = driver(tmp_path, edit(ours), edit(theirs))
    assert rc == 0, err
    merged = json.loads(text)
    assert merged["groups"]["grp"] == ["scripts/a.gd:zero", "scripts/a.gd:three"]
    assert merged["notes"] == ["first note", "second note", "ours note", "theirs note"]


def test_planner_tags_merge_as_sorted_word_sets(tmp_path):
    def move(src, dst, word):
        def change(doc):
            tags = doc["planner_tags"]["scripts/a.gd"]
            tags[src] = " ".join(w for w in tags[src].split() if w != word)
            tags[dst] = " ".join(sorted(tags[dst].split() + [word]))
        return change
    rc, text, err = driver(tmp_path, edit(move("table_live", "tree", "a_fn")), edit(move("table_live", "tree", "c_fn")))
    assert rc == 0, err
    assert json.loads(text)["planner_tags"]["scripts/a.gd"] == {"table_live": "b_fn", "tree": "a_fn c_fn x_fn"}


def test_identical_sides_are_idempotent(tmp_path):
    side = edit(drop("rule_facts", "scripts/a.gd:delta"))
    rc, text, err = driver(tmp_path, side, side)
    assert rc == 0, err
    assert text == manifest_text(side)


def test_gitattributes_maps_the_manifest_to_the_driver():
    attrs = (SCRIPT.parents[1] / ".gitattributes").read_text().splitlines()
    assert "tools/table_census.json merge=census-rows" in attrs
