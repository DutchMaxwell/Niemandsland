"""The committed mechanics maps contain derived mechanics only, never rule text.

The guard refuses any key outside the allow-list, prose-like parameter values, and copy-paste source keys; every
committed catalogue must pass. A rule name parameter may be longer than the free-text ceiling, but never a sentence.
"""
import json
from pathlib import Path

import pytest

ROOT = Path(__file__).resolve().parents[1]

ALLOWED_ENTRY_KEYS = {"primitive", "params", "rated", "book_version", "since_epoch", "next"}
ALLOWED_NEXT_KEYS = {"primitive", "params", "book_version", "since_epoch", "next"}
FORBIDDEN_SOURCE_KEYS = {"official_text", "text", "description", "reason", "note", "citation", "_license", "_note"}
MAX_PARAM_STRING = 24
RULE_NAME_PARAMS = {"grants_rule", "grants"}


def hygiene_check(system_map: dict) -> None:
    """Refuse a map that carries copied rule text or an unexpected key."""
    def check_entry(name: str, entry: dict, allowed: set = ALLOWED_ENTRY_KEYS) -> None:
        extra = set(entry.keys()) - allowed
        if "next" in entry:
            if not isinstance(entry["next"], dict) or not isinstance(entry["next"].get("since_epoch"), int):
                raise AssertionError("HYGIENE: entry %r has a next without an integer since_epoch" % name)
            check_entry(name + "/next", entry["next"], ALLOWED_NEXT_KEYS)
        if extra:
            raise AssertionError("HYGIENE: entry %r has forbidden keys %s" % (name, sorted(extra)))
        for key, value in (entry.get("params") or {}).items():
            if isinstance(value, str) and ((len(value) > MAX_PARAM_STRING and key not in RULE_NAME_PARAMS) or ". " in value):
                raise AssertionError("HYGIENE: param %s of %r looks like text: %r" % (key, name, value))

    for name, entry in system_map["common"].items():
        check_entry(name, entry)
    for faction, rules in system_map["factions"].items():
        for name, entry in rules.items():
            check_entry("%s/%s" % (faction, name), entry)
    blob = json.dumps(system_map, ensure_ascii=False)
    for needle in FORBIDDEN_SOURCE_KEYS:
        if '"%s"' % needle in blob:
            raise AssertionError("HYGIENE: forbidden key %r leaked into the output" % needle)


def _map(params):
    return {"common": {"X": {"primitive": "Utility Buff", "rated": False, "params": params}}, "factions": {}}


def test_a_long_free_text_param_is_still_refused():
    """A fixed 25-character string (not one derived from the limit, or a raised limit could never fail this)."""
    assert MAX_PARAM_STRING == 24
    with pytest.raises(AssertionError):
        hygiene_check(_map({"effect": "abcdefghijklmnopqrstuvwxy"}))


def test_a_sentence_is_refused_even_in_a_rule_name_param():
    with pytest.raises(AssertionError):
        hygiene_check(_map({"grants_rule": "Gets X. Then Y"}))


def test_a_long_rule_name_passes():
    hygiene_check(_map({"grants_rule": "Enhanced Angelic Blessing", "grants": "Ignores Cover when Shooting"}))


def test_a_rule_text_key_is_refused():
    system_map = _map({})
    system_map["common"]["X"]["text"] = "Copied rule text."
    with pytest.raises(AssertionError):
        hygiene_check(system_map)


@pytest.mark.parametrize("system", ["gf", "gff", "aof", "aofs", "aofr"])
def test_every_committed_catalogue_passes(system):
    hygiene_check(json.loads((ROOT / "assets" / "solo" / f"rules_mechanics_{system}.json").read_text()))
