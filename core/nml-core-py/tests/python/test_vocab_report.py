"""`selfplay.vocab_report`: an item name whose granted rules are all known is not listed; one that grants an unknown
rule still is, together with that rule. The raw `unknown_rules` set itself is never changed."""
import json
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "python"))

import selfplay as sp  # noqa: E402

REPO = Path(__file__).resolve().parents[4]


def _army(tmp_path: Path, items: dict[str, str]) -> Path:
    loadout = [{"name": name, "type": "ArmyBookItem", "count": 1,
                "content": [{"name": rule, "type": "ArmyBookRule"}]} for name, rule in items.items()]
    path = tmp_path / "army.json"
    path.write_text(json.dumps({"units": [{"name": "Hero", "size": 1, "loadout": loadout}]}), encoding="utf-8")
    return path


def test_an_item_granting_only_known_rules_is_hidden(tmp_path):
    army = _army(tmp_path, {"Buried Hatred": "Furious Aura"})
    listed, hidden = sp.vocab_report(["Buried Hatred", "Some Unknown Rule"], [army], REPO)
    assert hidden == ["Buried Hatred"]
    assert listed == ["Some Unknown Rule"]


def test_an_item_granting_an_unknown_rule_is_still_listed_with_that_rule(tmp_path):
    army = _army(tmp_path, {"Buried Hatred": "Furious Aura", "Odd Relic": "Totally Fake Rule"})
    listed, hidden = sp.vocab_report(["Buried Hatred", "Odd Relic"], [army], REPO)
    assert hidden == ["Buried Hatred"]
    assert listed == ["Odd Relic", "Odd Relic -> Totally Fake Rule"]


def test_the_raw_set_is_not_changed(tmp_path):
    raw = ["Buried Hatred"]
    sp.vocab_report(raw, [_army(tmp_path, {"Buried Hatred": "Furious Aura"})], REPO)
    assert raw == ["Buried Hatred"]


def test_the_tool_prints_the_raw_count_next_to_both_parts(tmp_path):
    sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "tools"))
    import vocab_report as tool  # noqa: E402

    _army(tmp_path, {"Buried Hatred": "Furious Aura"})
    result = tmp_path / "core_s1.json"
    result.write_text(json.dumps({"unknown_rules": ["Buried Hatred", "Odd Name"], "armies": {"p1": "army.json", "p2": "army.json"}}),
                      encoding="utf-8")
    assert tool.report_line(result, tmp_path) == "core_s1.json: raw 2, listed 1 ['Odd Name'], hidden 1 ['Buried Hatred']"
