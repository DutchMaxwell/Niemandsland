"""tools/army_books_index.py: a book as the API serves it (`uid`, the snapshot files) is read like a list export
(`armyId`), and `--known-only` leaves out - and names - a book whose slug its rules map does not know yet; a renamed book is known by its older section."""
import copy
import json
import os
import sys

import pytest

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import army_books_index as abi  # noqa: E402

REPO_ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
INDEX_PATH = os.path.join(REPO_ROOT, abi.OUT_PATH)

#: The 41 official game-system-6 candidates pinned by the 2026-12-21 Z2 pull:
#: 40 supported books and the empty parent book Rift Daemons, which has no unique
#: subfaction mapping and must stay out of the index.
PINNED_AOFR_SUPPORTED = {
    "-MrGWaleoZR7pxIn",
    "05ICj2EFntjZAPD9",
    "0EXXlzFwAk3q1n5e",
    "8siLk9I6-H8lk78b",
    "AQSDPFVL1DiNNnSU",
    "AcDXPPXmWrgHChlS",
    "BubhE1kUpgYbqZvW",
    "CNOmkR5Q2C7Dc4Nm",
    "CuyCCyZTIHo5rc0Z",
    "EiBIYQlLB0-9V8W8",
    "FF4UemWHh60T1VRq",
    "HjmV6_v6dmBmEdy7",
    "IKT625BeGZtF67EA",
    "Ir5XtqTM8JS3YEAJ",
    "KAmoZbLcBoqrt6ZS",
    "L1zCkfmeAongLj1X",
    "Lo39Hss3bevFj44V",
    "PGxKcq4R571OtwqD",
    "Q59-nh6A1AhRBrLR",
    "RJDq2ZD7wjlAcUVB",
    "RgHxqAlAXnUuF3ty",
    "TciwNI3AOMXAM-dr",
    "TjNtGnCDVts3l3ER",
    "VU1EFPa2uODffW8D",
    "a_HXTYv06IFtSs9G",
    "bPAtRGFrpFfyAjLW",
    "cZEjmUJf-qCSdWSA",
    "gHTrjw-g76vfGCSt",
    "jZ02AVPLx_S48Mnb",
    "lpRj9EBwROpO1um7",
    "mdT4HVzHUmxGevc_",
    "q9BQlBp583ZuuOnQ",
    "qABIfXYbYxmA75yL",
    "qtuyeoRfXKlNflK0",
    "t-sIke2snonFSL6Q",
    "tOWt5fgqK2nfpoBN",
    "upWNWC9UIXtQP2o_",
    "vJuokTQpJWj3_MrJ",
    "yxVDySKYQYRhdEgA",
    "zZ3RNHVtFJIZqzzN",
}
PINNED_AOFR_UNSUPPORTED = {"iyUdWzeRKZ5I4deV": "Rift Daemons"}


def test_a_snapshot_book_is_keyed_by_its_uid(tmp_path):
    (tmp_path / "a.json").write_text(json.dumps({"uid": "U1", "name": "Orc Marauders"}), encoding="utf-8")
    (tmp_path / "b.json").write_text(json.dumps({"armyId": "A2", "name": "Halflings"}), encoding="utf-8")
    (tmp_path / "MANIFEST.json").write_text(json.dumps({"books": []}), encoding="utf-8")
    assert sorted(abi.books_in_dir(str(tmp_path))) == ["A2", "U1"]


def test_known_only_drops_and_names_an_unknown_slug(tmp_path, capsys):
    (tmp_path / "assets" / "solo").mkdir(parents=True)
    (tmp_path / "assets" / "solo" / "rules_mechanics_gff.json").write_text(
        json.dumps({"factions": {"orc_marauders": {}}}), encoding="utf-8")
    index = {"gff": {"U1": {"faction_folder": "orc_marauders"}, "U2": {"faction_folder": "no_such_book"}}}
    assert abi.drop_unknown(index, str(tmp_path)) == {"gff": {"U1": {"faction_folder": "orc_marauders"}}}
    assert "left out gff/U2 'no_such_book'" in capsys.readouterr().err


def test_a_renamed_book_passes_through_the_older_section_of_its_own_map(tmp_path):
    (tmp_path / "assets" / "solo").mkdir(parents=True)
    for system, section in (("gff", "wormhole_daemons_of_change"), ("aofs", "rift_daemons_of_change")):
        (tmp_path / "assets" / "solo" / ("rules_mechanics_%s.json" % system)).write_text(
            json.dumps({"factions": {section: {}}}), encoding="utf-8")
    entry = {"faction_folder": "daemons_of_change", "book_name": "Daemons of Change", "version": "3.6.1"}
    index = {"gff": {"U2": entry}, "aofs": {"U2": entry}}
    assert abi.drop_unknown(index, str(tmp_path)) == index
    abi.check_hygiene(index, str(tmp_path))


def test_a_shell_without_units_is_left_out_and_named(tmp_path, capsys):
    (tmp_path / "a.json").write_text(json.dumps({"uid": "U1", "name": "Orc Marauders", "units": [{}]}), encoding="utf-8")
    (tmp_path / "b.json").write_text(json.dumps({"uid": "U2", "name": "Gangs", "units": []}), encoding="utf-8")
    assert sorted(abi.build_index({}, {"gff": str(tmp_path)})["gff"]) == ["U1"]
    assert "left out gff/U2 'Gangs'" in capsys.readouterr().err


def test_system_six_daemon_spellings_resolve_both_ways_and_aggregates_do_not(tmp_path):
    (tmp_path / "assets" / "solo").mkdir(parents=True)
    subs = ("change", "lust", "plague", "war")
    (tmp_path / "assets" / "solo" / "rules_mechanics_aofr.json").write_text(
        json.dumps({"factions": {"rift_daemons_of_%s" % s: {} for s in subs}}), encoding="utf-8")
    (tmp_path / "assets" / "solo" / "rules_mechanics_aof.json").write_text(
        json.dumps({"factions": {"daemons_of_%s" % s: {} for s in subs}}), encoding="utf-8")
    aofr_known = {"rift_daemons_of_%s" % s for s in subs}
    aof_known = {"daemons_of_%s" % s for s in subs}
    for sub in subs:
        bare = "daemons_of_%s" % sub
        prefixed = "rift_" + bare
        assert abi.has_section("aofr", bare, aofr_known)
        assert abi.has_section("aofr", prefixed, aofr_known)
        assert abi.has_section("aof", prefixed, aof_known)
        assert abi.has_section("aof", bare, aof_known)
        assert not abi.has_section("aofr", "wormhole_" + bare, aofr_known)
        assert not abi.has_section("aof", "wormhole_" + bare, aof_known)
    for aggregate in ("daemons", "rift_daemons"):
        assert not abi.has_section("aofr", aggregate, aofr_known)
        assert not abi.has_section("aof", aggregate, aof_known)


def test_known_only_drops_and_names_the_daemon_aggregates(tmp_path, capsys):
    (tmp_path / "assets" / "solo").mkdir(parents=True)
    (tmp_path / "assets" / "solo" / "rules_mechanics_aofr.json").write_text(
        json.dumps({"factions": {"rift_daemons_of_change": {}, "rift_daemons_of_lust": {}}}), encoding="utf-8")
    entry = {"book_name": "Daemons", "version": "3.6.1"}
    index = {"aofr": {
        "U1": {**entry, "faction_folder": "daemons_of_change"},
        "U2": {**entry, "faction_folder": "rift_daemons_of_change"},
        "U3": {**entry, "faction_folder": "rift_daemons"},
        "U4": {**entry, "faction_folder": "daemons"},
    }}
    kept = abi.drop_unknown(index, str(tmp_path))
    assert sorted(kept["aofr"]) == ["U1", "U2"]
    err = capsys.readouterr().err
    assert "left out aofr/U3 'rift_daemons'" in err
    assert "left out aofr/U4 'daemons'" in err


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


def test_repo_index_has_exactly_the_pinned_aofr_books_and_passes_hygiene():
    with open(INDEX_PATH, encoding="utf-8") as handle:
        index = json.load(handle)
    aofr = index["aofr"]
    assert set(aofr) == PINNED_AOFR_SUPPORTED
    for uid in PINNED_AOFR_UNSUPPORTED:
        assert uid not in aofr
    abi.check_pinned(index, {"aofr": PINNED_AOFR_SUPPORTED})
    abi.check_hygiene(index, REPO_ROOT)
    aof = index["aof"]
    for uid, entry in aofr.items():
        assert set(entry) == abi.ALLOWED_ENTRY_KEYS
        assert entry["version"] == "3.6.1"
        assert uid in aof, f"orphan aofr UID {uid} has no twin in aof"
        assert aof[uid]["faction_folder"] == entry["faction_folder"]
    for sub in ("change", "lust", "plague", "war"):
        uid = {"change": "yxVDySKYQYRhdEgA", "lust": "CuyCCyZTIHo5rc0Z",
               "plague": "vJuokTQpJWj3_MrJ", "war": "Q59-nh6A1AhRBrLR"}[sub]
        assert aofr[uid]["faction_folder"] == f"daemons_of_{sub}"
        assert aofr[uid]["book_name"] == f"Daemons of {sub.capitalize()}"


def test_check_pinned_rejects_a_missing_supported_uid_and_a_guess():
    with open(INDEX_PATH, encoding="utf-8") as handle:
        base = json.load(handle)
    missing = copy.deepcopy(base)
    missing["aofr"].pop(next(iter(sorted(PINNED_AOFR_SUPPORTED))))
    with pytest.raises(SystemExit, match="missing pinned UID"):
        abi.check_pinned(missing, {"aofr": PINNED_AOFR_SUPPORTED})

    guess = copy.deepcopy(base)
    guess["aofr"]["iyUdWzeRKZ5I4deV"] = {
        "faction_folder": "rift_daemons",
        "book_name": "Rift Daemons",
        "version": "3.6.1",
    }
    with pytest.raises(SystemExit, match="carries unpinned UID"):
        abi.check_pinned(guess, {"aofr": PINNED_AOFR_SUPPORTED})
    with pytest.raises(SystemExit, match="no faction section"):
        abi.check_hygiene(guess, REPO_ROOT)


def test_duplicate_faction_or_alias_fails_hygiene():
    with open(INDEX_PATH, encoding="utf-8") as handle:
        base = json.load(handle)
    first_uid, first_entry = next(iter(sorted(base["aofr"].items())))
    stale = copy.deepcopy(base)
    stale["aofr"]["STALE_UID_000"] = dict(first_entry)
    with pytest.raises(SystemExit, match=f"duplicates faction '{first_entry['faction_folder']}'"):
        abi.check_hygiene(stale, REPO_ROOT)
    assert first_uid in stale["aofr"]

    alias_collision = copy.deepcopy(base)
    alias_collision["aofr"]["ZZZ_ALIAS_UID"] = {
        "faction_folder": "rift_daemons_of_change",
        "book_name": "Rift Daemons of Change",
        "version": "3.6.1",
    }
    with pytest.raises(SystemExit, match="resolves to faction"):
        abi.check_hygiene(alias_collision, REPO_ROOT)
