"""tools/army_books_index.py: a book as the API serves it (`uid`, the snapshot files) is read like a list export
(`armyId`), `--known-only` leaves out - and names - a book whose slug its rules map does not know yet,
local `--books` builds make zero network calls, and stale or orphan UIDs fail hygiene."""
import copy
import json
import os
import sys

import pytest

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import army_books_index as abi  # noqa: E402

REPO_ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
INDEX_PATH = os.path.join(REPO_ROOT, abi.OUT_PATH)


def test_a_snapshot_book_is_keyed_by_its_uid(tmp_path):
    (tmp_path / "a.json").write_text(json.dumps({"uid": "U1", "name": "Orc Marauders"}), encoding="utf-8")
    (tmp_path / "b.json").write_text(json.dumps({"armyId": "A2", "name": "Halflings"}), encoding="utf-8")
    (tmp_path / "MANIFEST.json").write_text(json.dumps({"books": []}), encoding="utf-8")
    assert sorted(abi.books_in_dir(str(tmp_path))) == ["A2", "U1"]


def test_known_only_drops_and_names_an_unknown_slug(tmp_path, capsys):
    (tmp_path / "assets" / "solo").mkdir(parents=True)
    (tmp_path / "assets" / "solo" / "rules_mechanics_gff.json").write_text(
        json.dumps({"factions": {"orc_marauders": {}}}), encoding="utf-8")
    index = {"gff": {"U1": {"faction_folder": "orc_marauders"}, "U2": {"faction_folder": "daemons_of_change"}}}
    assert abi.drop_unknown(index, str(tmp_path)) == {"gff": {"U1": {"faction_folder": "orc_marauders"}}}
    assert "left out gff/U2 'daemons_of_change'" in capsys.readouterr().err


def test_books_only_build_makes_zero_network_calls(tmp_path, monkeypatch):
    def forbid_urlopen(*_args, **_kwargs):
        raise AssertionError("network call forbidden during local --books build")

    monkeypatch.setattr(abi.urllib.request, "urlopen", forbid_urlopen)
    (tmp_path / "book-U1-gs6.json").write_text(
        json.dumps({"uid": "U1", "name": "Sky-City Dwarves", "versionString": "3.6.1"}),
        encoding="utf-8",
    )
    out = abi.build_index({}, {"aofr": str(tmp_path)})
    assert out == {
        "aofr": {
            "U1": {
                "faction_folder": "sky_city_dwarves",
                "book_name": "Sky-City Dwarves",
                "version": "3.6.1",
            }
        }
    }


def test_repo_index_has_valid_aofr_section_and_passes_hygiene():
    with open(INDEX_PATH, encoding="utf-8") as handle:
        index = json.load(handle)
    assert "aofr" in index, "army_books_index.json is missing the aofr section"
    aofr = index["aofr"]
    assert len(aofr) >= 36
    abi.check_hygiene(index, REPO_ROOT)
    aof = index["aof"]
    for uid, entry in aofr.items():
        assert set(entry) == abi.ALLOWED_ENTRY_KEYS
        assert entry["version"] == "3.6.1"
        assert uid in aof, f"orphan aofr UID {uid} has no twin in aof"
        assert aof[uid]["faction_folder"] == entry["faction_folder"]


def test_stale_or_orphan_uid_fails_hygiene():
    with open(INDEX_PATH, encoding="utf-8") as handle:
        base = json.load(handle)
    assert "aofr" in base and base["aofr"], "aofr section must exist for mutation checks"

    orphan = copy.deepcopy(base)
    orphan["aofr"]["ORPHAN_UID_000"] = {
        "faction_folder": "not_a_known_faction",
        "book_name": "Orphan Book",
        "version": "3.6.1",
    }
    with pytest.raises(SystemExit, match="no faction section"):
        abi.check_hygiene(orphan, REPO_ROOT)

    first_uid, first_entry = next(iter(sorted(base["aofr"].items())))
    stale = copy.deepcopy(base)
    stale["aofr"]["STALE_UID_000"] = dict(first_entry)
    with pytest.raises(SystemExit, match=f"duplicates faction '{first_entry['faction_folder']}'"):
        abi.check_hygiene(stale, REPO_ROOT)
    assert first_uid in stale["aofr"]
