"""tools/army_books_index.py: a book as the API serves it (`uid`, the snapshot files) is read like a list export
(`armyId`), and `--known-only` leaves out - and names - a book whose slug its rules map does not know yet; a renamed book is known by its older section."""
import json
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import army_books_index as abi  # noqa: E402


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
