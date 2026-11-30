"""The exporter's hygiene guard: a long string in a free-text param reads as copied rule text and is refused; a param that
holds a rule NAME (`RULE_NAME_PARAMS`) may be longer, but never a sentence; and every committed catalogue passes."""
import importlib.util
import json
from pathlib import Path

import pytest

ROOT = Path(__file__).resolve().parents[1]
_spec = importlib.util.spec_from_file_location("rme", ROOT / "tools" / "rules_mechanics_export.py")
rme = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(rme)


def _map(params):
    return {"common": {"X": {"primitive": "Utility Buff", "rated": False, "params": params}}, "factions": {}}


def test_a_long_free_text_param_is_still_refused():
    """A fixed 25-character string (not one derived from the limit, or a raised limit could never fail this)."""
    assert rme.MAX_PARAM_STRING == 24
    with pytest.raises(SystemExit):
        rme.hygiene_check(_map({"effect": "abcdefghijklmnopqrstuvwxy"}))


def test_a_sentence_is_refused_even_in_a_rule_name_param():
    with pytest.raises(SystemExit):
        rme.hygiene_check(_map({"grants_rule": "Gets X. Then Y"}))


def test_a_long_rule_name_passes():
    rme.hygiene_check(_map({"grants_rule": "Enhanced Angelic Blessing", "grants": "Ignores Cover when Shooting"}))


@pytest.mark.parametrize("system", ["gf", "gff", "aof", "aofs", "aofr"])
def test_every_committed_catalogue_passes(system):
    rme.hygiene_check(json.loads((ROOT / "assets" / "solo" / f"rules_mechanics_{system}.json").read_text()))
