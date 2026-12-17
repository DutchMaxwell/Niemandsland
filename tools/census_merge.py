#!/usr/bin/env python3
"""A git merge driver for tools/table_census.json: a three-way merge row by row instead of line by line.

Every rule PR edits the census manifest, mostly by deleting or adding rows (one "file:function" id with its reason or
caller list). A plain text merge sees two PRs that delete adjacent rows as one overlapping hunk and stops with a
conflict although the rows have nothing to do with each other. This driver merges the parsed JSON instead:

- a dict (a section, a sweep, an owner table) merges per key: a key deleted on one side stays deleted, a key changed on
  one side takes that change, a key added on either side is kept, a key changed differently on both sides recurses
  into its value when both values are dicts or lists, and is a conflict otherwise; deleted on one side and changed on
  the other is a conflict;
- a list of strings (a group's ids, a caller list, the notes) merges as an ordered set: an entry removed on either side
  stays removed, an entry added on either side is kept after the entry it follows on its own side;
- a planner_tags value (a space-separated, sorted word list of function names) merges like a list and stays sorted;
- any other value changed differently on both sides is a conflict.

Key order and list order follow the current branch (%A), with the other side's new entries placed after their
neighbour; the result is written exactly as `table_census.py --write` writes it (manifest_text), so
`table_census.py --check` stays the judge of the merged file. On a conflict, or when a side is not valid JSON, the
driver leaves git's usual conflict markers (git merge-file) in the file, names the conflicting paths on stderr and
exits 1, so git reports the file as conflicted.

Setup, once per clone (worktrees share it); .gitattributes already maps the manifest to the `census-rows` driver, and
without this line git falls back to its normal text merge:

  git config merge.census-rows.driver 'python3 tools/census_merge.py %O %A %B'

Usage as git calls it: census_merge.py BASE OURS THEIRS (OURS is rewritten in place).
"""
import json
import subprocess
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
from table_census import manifest_text  # noqa: E402  (one writer: the merged file is byte-identical to --write)

MISSING = object()


class Conflict(Exception):
    """A value changed differently on both sides; args[0] is its path in the manifest."""


def merge_seq(base, ours, theirs):
    """Ordered three-way merge of unique entries: removed on either side = removed, added on either side = kept.
    Ours gives the order; an entry new on theirs goes after the entry it follows on theirs and after ours' own new
    entries at that spot."""
    removed = (set(base) - set(ours)) | (set(base) - set(theirs))
    ours_new = set(ours) - set(base) - set(theirs)
    out = [x for x in ours if x not in removed]
    anchor = None
    for x in theirs:
        if x in removed:
            continue
        if x not in out:
            at = out.index(anchor) + 1 if anchor is not None else 0
            while at < len(out) and out[at] in ours_new:   # ours' own additions at the same spot come first, as in git
                at += 1
            out.insert(at, x)
        anchor = x
    return out


def merge_value(base, ours, theirs, path):
    if ours == theirs:
        return ours
    if ours == base:
        return theirs
    if theirs == base:
        return ours
    if isinstance(ours, dict) and isinstance(theirs, dict) and (base is MISSING or isinstance(base, dict)):
        return merge_dict({} if base is MISSING else base, ours, theirs, path)
    if all(_str_list(v) for v in (ours, theirs)) and (base is MISSING or _str_list(base)):
        return merge_seq([] if base is MISSING else base, ours, theirs)
    if (len(path) == 3 and path[0] == "planner_tags" and isinstance(ours, str) and isinstance(theirs, str)
            and isinstance(base, str)):
        return " ".join(sorted(merge_seq(base.split(), ours.split(), theirs.split())))
    raise Conflict("/".join(path))


def merge_dict(base, ours, theirs, path):
    for key in base:
        for here, there in ((ours, theirs), (theirs, ours)):
            if key not in here and key in there and there[key] != base[key]:
                raise Conflict("/".join(path + [key]) + " (deleted on one side, changed on the other)")
    out = {}
    for key in merge_seq(list(base), list(ours), list(theirs)):
        out[key] = merge_value(base.get(key, MISSING), ours.get(key, MISSING), theirs.get(key, MISSING), path + [key])
    return out


def _str_list(v):
    return isinstance(v, list) and all(isinstance(x, str) for x in v) and len(set(v)) == len(v)


def merge_texts(base_text, ours_text, theirs_text):
    """The merged manifest text; raises Conflict or ValueError (not JSON)."""
    sides = [json.loads(t) for t in (base_text, ours_text, theirs_text)]
    return manifest_text(merge_value(*sides, path=[]))


def main(argv):
    if len(argv) != 3:
        print(__doc__, file=sys.stderr)
        return 2
    base, ours, theirs = (Path(p) for p in argv)
    try:
        merged = merge_texts(*(p.read_text(encoding="utf-8") for p in (base, ours, theirs)))
    except (Conflict, ValueError) as err:
        print(f"census_merge: falling back to a text merge: {type(err).__name__}: {err}", file=sys.stderr)
        subprocess.run(["git", "merge-file", "-L", "ours", "-L", "base", "-L", "theirs", str(ours), str(base), str(theirs)])
        return 1
    ours.write_text(merged, encoding="utf-8")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
