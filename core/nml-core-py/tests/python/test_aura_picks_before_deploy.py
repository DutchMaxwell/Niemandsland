"""A skirmish aura that grants a deployment rule picks before the first unit deploys (EPOCH_197_AURA_PICKS_BEFORE_
DEPLOYMENT): self-play asks the core per side, the picks stand at deployment end, and a picked unit deploys by its
grant (the arena deployer's reserve / Scout flags)."""
from __future__ import annotations

import sys
from pathlib import Path

import nml_core

sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "python"))
import selfplay as sp  # noqa: E402


def _unit(key: str, cost: int, rules: list[str]) -> dict:
    return {"unit_id": key, "name": key.upper(), "cost": cost, "special_rules": rules,
            "game_system": "gff", "faction_folder": "dwarf_guilds"}


class _Core:
    """The binding's shape: one call per side with (key, name, player, cost, rules) rows."""

    def __init__(self) -> None:
        self.calls: list[tuple[str, str, list]] = []

    def deployment_aura_picks(self, system, faction, rows):
        self.calls.append((system, faction, rows))
        bearer = [r for r in rows if "Infiltrate Aura" in r[4]]
        return [(bearer[0][0], "Infiltrate Aura", ["b"], "Infiltrate: A's Infiltrate Aura also reaches B")] if bearer else []


def test_self_play_asks_the_core_per_side_and_keeps_the_picks_at_deployment_end():
    core = _Core()
    side1 = [_unit("a", 90, ["Infiltrate Aura"]), _unit("b", 200, []), _unit("h", 40, ["Hero"])]
    side2 = [_unit("z", 500, [])]
    lines: list[str] = []
    picks = sp._aura_picks_before_deploy(core, [side1, side2], {"h": "b"}, lines)
    assert picks == {"a": {"Infiltrate Aura": ["b"]}}
    assert lines == ["Infiltrate: A's Infiltrate Aura also reaches B"], "one battle-log line per aura"
    rows1 = core.calls[0][2]
    assert [r[0] for r in rows1] == ["a", "b"], "a joined hero is part of its host, not a unit of its own"
    assert rows1[1][3] == 240 and "Hero" in rows1[1][4], "the host counts its joined hero's cost and rules"
    assert all(r[2] == 1 for r in rows1) and core.calls[1][2][0][2] == 2
    assert sp._aura_grants_of(picks) == {"b": ["Infiltrate (aura)"]}


def test_the_pre_deployment_picks_stand_at_deployment_end():
    class _Plain:
        def picked_auras(self):
            return {}
    plain = {"units": {}}
    assert sp._aura_picks_at_deploy(_Plain(), plain, {"a": {"Infiltrate Aura": ["b"]}}) == {"a": {"Infiltrate Aura": ["b"]}}


def test_a_new_game_plays_the_released_epoch():
    assert nml_core.EPOCH_197_AURA_PICKS_BEFORE_DEPLOYMENT <= nml_core.CURRENT_RULES_EPOCH
