"""The epoch-197 class-E skirmish auras: 16 Ambush Aura and 18 Scout Aura rows without a pick before 197.

The catalogue rows are the Aura Channel rows in the GFF and AoFS mechanics that gain a since-197 next edition with
`grants`, `aura_expand`, `max_picks` and `lost_if_bearer_killed`. Through the Python core door this file proves that
none of the 34 bearers picks at 196 and each picks two units at 197. It also proves that self-play carries a picked
Scout grant into the deployer's `scout` flag.
"""
from __future__ import annotations

import json
import sys
from pathlib import Path

import nml_core

sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "python"))
import selfplay as sp  # noqa: E402

REPO = Path(__file__).resolve().parents[4]
FIX = Path(__file__).resolve().parent / "fixtures" / "aofs_aura"


def _class_e_rows() -> list[tuple[str, str, str, dict]]:
    found: list[tuple[str, str, str, dict]] = []
    for system in ("gff", "aofs"):
        path = REPO / "assets" / "solo" / f"rules_mechanics_{system}.json"
        data = json.loads(path.read_text(encoding="utf-8"))
        for faction, rows in data["factions"].items():
            for name, row in rows.items():
                nxt = row.get("next") or {}
                if row.get("primitive") == "Aura Channel" and nxt.get("since_epoch") == 197:
                    found.append((system, faction, name, row))
    return found


def test_the_34_class_e_rows_are_the_expected_ambush_and_scout_auras():
    rows = _class_e_rows()
    assert len(rows) == 34
    assert sum(1 for _, _, name, _ in rows if name == "Ambush Aura") == 16
    assert sum(1 for _, _, name, _ in rows if name == "Scout Aura") == 18
    for _system, _faction, name, row in rows:
        nxt = row["next"]
        assert nxt["primitive"] == "Aura Channel"
        assert nxt["params"] == {
            "grants": row["params"]["grants"],
            "aura_expand": True,
            "max_picks": 3,
            "lost_if_bearer_killed": True,
        }


def test_every_class_e_bearer_picks_two_units_from_epoch_197_only():
    core = nml_core.load(str(REPO))
    rows_for_pick = [
        ("bearer", "Bearer", 1, 100, ["Bearer Rule"]),
        ("second", "Second", 1, 80, []),
        ("third", "Third", 1, 60, []),
        ("fourth", "Fourth", 1, 40, []),
    ]
    rows = _class_e_rows()

    core.set_header({"profiles": {}, "knobs": {"rules_epoch": 196}})
    for system, faction, name, _row in rows:
        bearer_row = ("bearer", "Bearer", 1, 100, [name])
        assert core.deployment_aura_picks(system, faction, [bearer_row] + rows_for_pick[1:]) == [], (
            f"{system}/{faction} {name} must not pick at 196"
        )

    core.set_header({"profiles": {}, "knobs": {"rules_epoch": 197}})
    for system, faction, name, _row in rows:
        bearer_row = ("bearer", "Bearer", 1, 100, [name])
        picks = core.deployment_aura_picks(system, faction, [bearer_row] + rows_for_pick[1:])
        assert len(picks) == 1, f"{system}/{faction} {name} picks at 197"
        bearer, aura, keys, line = picks[0]
        assert (bearer, aura) == ("bearer", name)
        assert keys == ["second", "third"], "the two highest-cost friendly units without the grant, ties by key"
        assert line.startswith(f"{row_grants(name)}:")


def row_grants(name: str) -> str:
    return name.removesuffix(" Aura")


def _scout_list(tmp_path: Path) -> Path:
    data = json.loads((FIX / "beastmen_300.json").read_text(encoding="utf-8"))
    leader = next(u for u in data["units"] if u["name"] == "Goblin Leader")
    leader["rules"] = [
        dict(r, name="Scout Aura", label="Scout Aura") if r["name"] == "Piercing Assault Aura" else r
        for r in leader["rules"]
    ]
    path = tmp_path / "change_disciples_300.json"
    path.write_text(json.dumps(data), encoding="utf-8")
    return path


def test_self_play_writes_a_picked_scout_grant_onto_the_deployed_specs(tmp_path, monkeypatch):
    list_path = _scout_list(tmp_path)
    core = nml_core.load(str(REPO))
    core.set_header({"profiles": {}, "knobs": {"rules_epoch": 196}})
    units196 = sp.load_army(list_path, 1, 196)
    assert sp._aura_picks_before_deploy(core, [units196], {}, []) == {}

    core.set_header({"profiles": {}, "knobs": {"rules_epoch": 197}})
    units197 = sp.load_army(list_path, 1, 197)
    lines: list[str] = []
    picks = sp._aura_picks_before_deploy(core, [units197], {}, lines)
    assert len(picks) == 1 and len(next(iter(picks.values()))["Scout Aura"]) == 2
    grants = sp._aura_grants_of(picks)
    assert list(grants.values()) == [["Scout (aura)"], ["Scout (aura)"]]
    assert len(lines) == 1 and "Scout Aura" in lines[0]

    captured: list[dict[str, bool]] = []

    def fake_deploy_side(roster, *args, **kwargs):
        captured.append({spec["key"]: bool(spec["scout"]) for spec in roster})
        return {"reserved": [], "placements": []}

    monkeypatch.setattr(sp.nml_core, "deploy_side", fake_deploy_side)
    monkeypatch.setattr(sp.nml_core, "deploy_finish", lambda *args, **kwargs: {"1": [], "2": []})
    sp._deploy_arena(
        1, [], [], list_path, list_path, None, [], 1,
        rules_epoch=197, aura_grants=grants,
    )
    assert len(captured) == 2
    picked = {key for key, aura in picks.items() for key in aura["Scout Aura"]}
    assert {key for key, scout in captured[0].items() if scout} == picked
    assert not any(captured[1].values()), "the other side receives no p1 grants"
