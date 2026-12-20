"""The committed mechanics maps contain derived mechanics only, never rule text."""
import hashlib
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
    entries = [(n, e, ALLOWED_ENTRY_KEYS) for n, e in system_map["common"].items()]
    entries += [("%s/%s" % (f, n), e, ALLOWED_ENTRY_KEYS) for f, rules in system_map["factions"].items() for n, e in rules.items()]
    while entries:
        name, entry, allowed = entries.pop()
        if set(entry) - allowed:
            raise AssertionError("HYGIENE: entry %r has forbidden keys %s" % (name, sorted(set(entry) - allowed)))
        if "next" in entry:
            nxt = entry["next"]
            if not isinstance(nxt, dict) or not isinstance(nxt.get("since_epoch"), int):
                raise AssertionError("HYGIENE: entry %r has a next without an integer since_epoch" % name)
            entries.append((name + "/next", nxt, ALLOWED_NEXT_KEYS))
        for key, value in (entry.get("params") or {}).items():
            if isinstance(value, str) and ((len(value) > MAX_PARAM_STRING and key not in RULE_NAME_PARAMS) or ". " in value):
                raise AssertionError("HYGIENE: param %s of %r looks like text: %r" % (key, name, value))
    blob = json.dumps(system_map, ensure_ascii=False)
    for needle in FORBIDDEN_SOURCE_KEYS:
        if '"%s"' % needle in blob:
            raise AssertionError("HYGIENE: forbidden key %r leaked into the output" % needle)


def committed_rows(where=lambda e: True, next_where=lambda e: False):
    rows = []
    for system in ("gf", "gff", "aof", "aofs", "aofr"):
        data = json.loads((ROOT / "assets" / "solo" / f"rules_mechanics_{system}.json").read_text())
        for faction, section in [("common", data["common"])] + list(data["factions"].items()):
            rows += [[system, faction, name, e] for name, e in section.items() if where(e)]
            rows += [[system, faction, name + "#next", e["next"]] for name, e in section.items() if isinstance(e.get("next"), dict) and next_where(e["next"])]
    return sorted(rows, key=lambda r: (r[0], r[1], r[2]))


def digest_rows(rows): return hashlib.sha256(json.dumps(rows, sort_keys=True, separators=(",", ":")).encode()).hexdigest()


def _map(params):
    return {"common": {"X": {"primitive": "Utility Buff", "rated": False, "params": params}}, "factions": {}}


def test_hygiene_refuses_text_and_allows_rule_names():
    """A fixed 25-character string (not one derived from the limit, or a raised limit could never fail this); rule names
    may run long, but never hold a sentence."""
    assert MAX_PARAM_STRING == 24
    for params in ({"effect": "abcdefghijklmnopqrstuvwxy"}, {"grants_rule": "Gets X. Then Y"}):
        with pytest.raises(AssertionError):
            hygiene_check(_map(params))
    hygiene_check(_map({"grants_rule": "Enhanced Angelic Blessing", "grants": "Ignores Cover when Shooting"}))


def test_a_rule_text_key_is_refused():
    system_map = _map({})
    system_map["common"]["X"]["text"] = "Copied rule text."
    with pytest.raises(AssertionError):
        hygiene_check(system_map)


@pytest.mark.parametrize("system", ["gf", "gff", "aof", "aofs", "aofr"])
def test_every_committed_catalogue_passes(system):
    hygiene_check(json.loads((ROOT / "assets" / "solo" / f"rules_mechanics_{system}.json").read_text()))
