#!/usr/bin/env python3
"""Generate the PUBLIC, text-free army-book index: armyId -> faction slug.

The table resolves a unit's registry key (`faction_folder`) from the Army Forge
army-book NAME, fetched at import time. When that fetch fails the key is lost and
every faction-scoped registry lookup silently collapses to the `common` fallback
(NML-1114). This index pins the mapping locally, so the key never depends on the
network:

    assets/solo/army_books_index.json
    {"<system>": {"<armyId>": {"faction_folder": …, "book_name": …, "version": …}}}

`faction_folder` is the book title's slug — the same slugs
`assets/solo/rules_mechanics_<system>.json` already publishes as faction section
keys (`keep-opr-faction-names` is settled policy), and the guard below refuses to
write a slug the registry does not know. **No rule text, no description, no unit
stats**: those are OPR content and stay out of this repo (THIRD_PARTY.md), which
is why only the three keys above may appear. The API is read ONCE here, at
generation time — never by the game.

    python3 tools/army_books_index.py --lists gf=~/farm/ai_lists_gf --lists aof=~/farm/ai_lists_aof
    python3 tools/army_books_index.py --books gf=~/farm/army_books_gf --lists gf=~/farm/ai_lists_gf
    python3 tools/army_books_index.py --merge --known-only --books gff=<snapshot>/gff --books aofs=<snapshot>/aofs

`--merge` keeps every system section already in the file and replaces only the systems given, so the
skirmish books (same armyIds as their GF/AoF twins, own book names) join without re-reading the rest.
A book renamed in 3.6 keeps its new name here, as the online import writes it; the rules maps find their older section through
the renamed-folder table. A book shell without units is left out.
"""

from __future__ import annotations

import argparse
import glob
import json
import os
import sys
import urllib.request

sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "core", "nml-core-py", "python"))
from list_to_profile import _SPELL_FACTION_ALIASES as FACTION_ALIASES  # noqa: E402 - the one Python copy of the core's `faction_alias`

API_BASE = "https://army-forge.onepagerules.com/api"
SYSTEM_IDS = {"gf": 2, "gff": 3, "aof": 4, "aofs": 5, "aofr": 6}
OUT_PATH = "assets/solo/army_books_index.json"
ALLOWED_ENTRY_KEYS = {"faction_folder", "book_name", "version"}


def army_ids_in_pool(list_dir: str) -> set:
    """Every distinct `armyId` referenced by the lists in `list_dir` (units carry it)."""
    ids = set()
    for path in sorted(glob.glob(os.path.join(list_dir, "*.json"))):
        if os.path.basename(path).startswith("_"):
            continue
        with open(path, encoding="utf-8") as handle:
            for unit in json.load(handle).get("units", []):
                army_id = str(unit.get("armyId", "")).strip()
                if army_id:
                    ids.add(army_id)
    return ids


def books_in_dir(book_dir: str) -> dict:
    """Every book in `book_dir` keyed by its `armyId` (names starting with '_' skipped)."""
    books = {}
    for path in sorted(glob.glob(os.path.join(book_dir, "*.json"))):
        if os.path.basename(path).startswith("_"):
            continue
        with open(path, encoding="utf-8") as handle:
            book = json.load(handle)
        # a list-shaped export carries `armyId`; a book as the API serves it (the snapshot files) names itself `uid`
        army_id = str(book.get("armyId") or book.get("uid") or "").strip()
        if army_id:
            books[army_id] = book
    return books


def build_index(pools: dict, book_dirs: dict) -> dict:
    index = {}
    for system in sorted(set(pools) | set(book_dirs)):
        books = books_in_dir(book_dirs[system]) if system in book_dirs else {}
        army_ids = set(books) if system in book_dirs else army_ids_in_pool(pools[system])
        if system in book_dirs and system in pools:
            army_ids &= army_ids_in_pool(pools[system])
        section = {}
        for army_id in sorted(army_ids):
            book = books.get(army_id)
            if book is None:
                url = "%s/army-books/%s?gameSystem=%d" % (API_BASE, army_id, SYSTEM_IDS[system])
                with urllib.request.urlopen(url, timeout=60) as response:
                    book = json.load(response)
            if book.get("units") == []:
                print("army_books_index: left out %s/%s '%s' - a shell without units" % (system, army_id, book.get("name")), file=sys.stderr)
                continue
            name = str(book.get("name", "")).strip()
            if not name:
                raise SystemExit("army book %s/%s has no name" % (system, army_id))
            section[army_id] = {
                # opr_api_client.gd's own normalisation: lower, ' ' and '-' -> '_'.
                "faction_folder": name.lower().replace(" ", "_").replace("-", "_"),
                "book_name": name,
                "version": str(book.get("versionString", "")),
            }
        index[system] = section
    return index


def has_section(system: str, folder: str, known: set) -> bool:
    """Whether the rules map answers for `folder`: under its own key, or for a renamed book under the one the map keeps."""
    return folder in known or FACTION_ALIASES.get(system, {}).get(folder) in known


def drop_unknown(index: dict, repo_root: str) -> dict:
    """`--known-only`: every entry whose slug its rules map does not know yet is left out and named on stderr (a book
    newer than the map), so the rest can land."""
    kept = {}
    for system, section in sorted(index.items()):
        path = os.path.join(repo_root, "assets/solo/rules_mechanics_%s.json" % system)
        with open(path, encoding="utf-8") as handle:
            known = set(json.load(handle).get("factions", {}).keys())
        kept[system] = {}
        for army_id, entry in sorted(section.items()):
            if has_section(system, entry["faction_folder"], known):
                kept[system][army_id] = entry
            else:
                print("army_books_index: left out %s/%s '%s' - no faction section of rules_mechanics_%s.json yet"
                      % (system, army_id, entry["faction_folder"], system), file=sys.stderr)
    return kept


def check_hygiene(index: dict, repo_root: str) -> None:
    """No stray key (a text leak), no duplicate/stale UID for a faction, and every slug is a known registry section."""
    for system, section in sorted(index.items()):
        path = os.path.join(repo_root, "assets/solo/rules_mechanics_%s.json" % system)
        with open(path, encoding="utf-8") as handle:
            known = set(json.load(handle).get("factions", {}).keys())
        seen_slugs = {}
        seen_sections = {}
        for army_id, entry in sorted(section.items()):
            extra = sorted(set(entry) - ALLOWED_ENTRY_KEYS)
            if extra:
                raise SystemExit("%s/%s carries forbidden keys: %s" % (system, army_id, extra))
            slug = entry["faction_folder"]
            if not has_section(system, slug, known):
                raise SystemExit("%s/%s slug '%s' is no faction section of rules_mechanics_%s.json"
                                 % (system, army_id, slug, system))
            if slug in seen_slugs:
                raise SystemExit("%s/%s duplicates faction '%s' already indexed under %s"
                                 % (system, army_id, slug, seen_slugs[slug]))
            seen_slugs[slug] = army_id
            resolved = FACTION_ALIASES.get(system, {}).get(slug, slug)
            if resolved in seen_sections:
                raise SystemExit("%s/%s resolves to faction '%s' already indexed under %s"
                                 % (system, army_id, resolved, seen_sections[resolved]))
            seen_sections[resolved] = army_id


def check_pinned(index: dict, expected: dict) -> None:
    """Every pinned UID is indexed under its system and no unpinned UID slipped in."""
    for system, uids in sorted(expected.items()):
        section = index.get(system, {})
        for army_id in sorted(set(uids) - set(section)):
            raise SystemExit("%s missing pinned UID %s" % (system, army_id))
        for army_id in sorted(set(section) - set(uids)):
            raise SystemExit("%s carries unpinned UID %s" % (system, army_id))


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--lists", action="append", default=[], metavar="SYSTEM=DIR",
                        help="AI-list pool to read armyIds from, e.g. gf=~/farm/ai_lists_gf")
    parser.add_argument("--books", action="append", default=[], metavar="SYSTEM=DIR",
                        help="local army-book dir, e.g. gf=~/farm/army_books_gf")
    parser.add_argument("--known-only", action="store_true",
                        help="leave out (and name on stderr) a book whose slug is no faction section of its rules map "
                             "yet, instead of refusing the whole run")
    parser.add_argument("--merge", action="store_true",
                        help="keep the other systems' sections already in the index; replace only the given ones")
    args = parser.parse_args()
    pools, book_dirs = {}, {}
    for option, dest in (("lists", pools), ("books", book_dirs)):
        for spec in getattr(args, option):
            system, _, path = spec.partition("=")
            if system not in SYSTEM_IDS or not path:
                raise SystemExit("--%s wants SYSTEM=DIR, SYSTEM in %s" % (option, sorted(SYSTEM_IDS)))
            dest[system] = os.path.expanduser(path)
    if not pools and not book_dirs:
        raise SystemExit("no --lists or --books given")
    repo_root = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
    index = build_index(pools, book_dirs)
    if args.known_only:
        index = drop_unknown(index, repo_root)
    if args.merge:
        with open(os.path.join(repo_root, OUT_PATH), encoding="utf-8") as handle:
            index = {**json.load(handle), **index}
    check_hygiene(index, repo_root)
    with open(os.path.join(repo_root, OUT_PATH), "w", encoding="utf-8") as handle:
        handle.write(json.dumps(index, indent="\t", sort_keys=True, ensure_ascii=False) + "\n")
    print("army_books_index: wrote %d books to %s" % (sum(len(s) for s in index.values()), OUT_PATH))
    return 0


if __name__ == "__main__":
    sys.exit(main())
