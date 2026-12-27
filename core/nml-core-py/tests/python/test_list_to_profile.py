"""GATE M3-3 (NML-1073) — Army-Forge list -> unit profile, in Python.

Two layers:

  * synthetic unit tests below — a tiny hand-built Army-Forge list JSON per
    case (combined-unit folding, a joined hero that stays SEPARATE, an
    upgrade-label item grant) — always run, no external data.

  * the CORPUS gate — profiles_from_list(list_p1) | profiles_from_list(list_p2)
    against every game's header in ~/selfplay_out/m3_oracle/ (the M3-0
    oracle), field by field. That corpus lives outside the repo (Godot
    self-play output, not a committed fixture) and the AI lists it was built
    from live in the mission tracker (NML_AI_LISTS_DIR),
    so this half SKIPS wholesale when either directory is absent instead of
    failing a machine that never ran M3-0.
"""

from __future__ import annotations

import json
import math
import os
import sys
import warnings
from pathlib import Path

import pytest

sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "python"))

import list_to_profile  # noqa: E402
from list_to_profile import (  # noqa: E402
    ROYAL_LEGION_RANGE_BONUS_IN,
    _registry_entry,
    _registry_map,
    _rule_to_string,
    _rules_in_upgrade_label,
    base_shape_of,
    profiles_from_army_forge_json,
    profiles_from_list,
)

# NML-1073 M3-3b: m3_oracle_v2 replaces m3_oracle as the gate corpus — the
# v1 games were recorded with core_selfplay's bare-"AP" bug (see
# _rule_to_string's docstring), so their header "profiles" no longer match
# this port's (correct) weapon-rule strings. m3_oracle stays on disk
# untouched for another builder's unrelated gate.
ORACLE_DIR = Path.home() / "selfplay_out" / "m3_oracle_v2"
AI_LISTS_DIR = Path(os.environ.get("NML_AI_LISTS_DIR", ""))

#: NML-1097 — base_radius. `tools/core_selfplay.gd:_units_from_list` never
#: copies a list's "bases" onto `unit_properties`, so every unit in an M3
#: corpus header was recorded at the 32 mm fallback; the ARENA, importing the
#: SAME list through the table's own path, records the real radius.
#: NML-1098 — special_rules, item_grants, move_bands, tough, caster_value.
#: `tools/core_selfplay.gd` parses rule names out of upgrade LABEL text and
#: never reads a list's items, item grants or auras, so every M3 corpus
#: header was recorded without them; the ARENA, importing the SAME lists
#: through the table's own path, records all of them.
#: Both are fields this loader deliberately no longer reproduces field for
#: field: the trainer now follows the table, so this corpus can no longer
#: gate these columns — `tools/loader_gate.py` (against the arena's act
#: headers) does, and it is the stronger oracle. Everything else below still
#: has to match core_selfplay exactly.
DIVERGED_FROM_CORE_SELFPLAY = (
    "base_radius",
    "special_rules",
    "item_grants",
    "move_bands",
    "tough",
    "caster_value",
)


# === synthetic unit tests =====================================================


def _selection(
    sel_id: str,
    name: str,
    *,
    quality: int = 4,
    defense: int = 4,
    size: int = 1,
    cost: int = 0,
    rules: list[dict] | None = None,
    weapons: list[dict] | None = None,
    upgrades: list[dict] | None = None,
    join_to_unit: str | None = None,
    combined: bool = False,
) -> dict:
    sel: dict = {
        "id": sel_id,
        "selectionId": sel_id,
        "name": name,
        "quality": quality,
        "defense": defense,
        "size": size,
        "cost": cost,
        "rules": rules or [],
        "weapons": weapons or [],
        "selectedUpgrades": upgrades or [],
    }
    if join_to_unit is not None:
        sel["joinToUnit"] = join_to_unit
        sel["combined"] = combined
    return sel


def test_combined_unit_folds_into_one_profile():
    """A combined:true partner (a champion bought INTO a squad) merges into
    ONE profile keyed by the host — pooled models/wounds, weapons and rules
    from BOTH selections, matching core_selfplay.gd:_units_from_list's
    two-pass fold and, since NML-1098, `_merge_combined_units`' rule fold."""
    data = {
        "gameSystem": "gf",
        "units": [
            _selection(
                "host",
                "Trooper Squad",
                size=4,
                rules=[{"name": "Fast"}],
                weapons=[{"name": "Rifle", "range": 24, "attacks": 1, "count": 4}],
            ),
            _selection(
                "partner",
                "Trooper Champion",
                size=1,
                rules=[{"name": "Tough(2)"}],  # base rule — folded (see below)
                weapons=[{"name": "Power Sword", "range": 0, "attacks": 2, "count": 1}],
                upgrades=[{"option": {"label": "Veteran (Furious)"}}],
                join_to_unit="host",
                combined=True,
            ),
        ],
    }
    profiles = profiles_from_army_forge_json(data, "test_faction", player=1)
    assert list(profiles.keys()) == ["p1_0_host"]
    prof = profiles["p1_0_host"]
    # pooled models: 4 host (tough 1, no Tough rule on the host) + 1 partner (tough 2)
    assert prof["model_count"] == 5
    assert prof["wounds_max"] == [1, 1, 1, 1, 2]
    # weapons from BOTH selections, host first
    assert [w["name"] for w in prof["weapons"]] == ["Rifle", "Power Sword"]
    # NML-1098: the partner's own rule line folds into the anchor, deduped —
    # `_merge_combined_units` (opr_api_client.gd:1402-1404). "Furious" does NOT:
    # an upgrade LABEL is not a rule source on the table, only `option.gains` is,
    # and every one of the 6741 selectedUpgrades in both AI list pools has none.
    assert prof["special_rules"] == ["Fast", "Tough(2)"]
    # FLAGGED, the table's own reading: a merged Tough(2) champion makes the
    # WHOLE squad read Tough(2) at unit level while per-model wounds stay 1 — the
    # per-model Tough guard exists for ITEMS (:809-811) and not for this merge.
    # Ported as the table has it; no unit in qbf_ref exercises the difference.
    assert prof["tough"] == 2
    assert prof["move_bands"] == {"advance": 8.0, "rush": 16.0}  # Fast: +2"/+4"


def test_army_forge_cost_reaches_the_profile():
    """afpoints step 1: the unit's Army Forge points cost — the army list's own
    number (base + selected upgrades), with a combined partner's half summed the
    way `_merge_combined_units` (opr_api_client.gd:1908) folds it — is plumbed
    into the profile so the `strength_by_points` eval arm can weight presence by
    price. RED before the field existed: `cost` was absent from the dict."""
    data = {
        "gameSystem": "gf",
        "units": [
            _selection("host", "Trooper Squad", size=4, cost=140),
            _selection(
                "partner",
                "Trooper Champion",
                size=1,
                cost=60,
                join_to_unit="host",
                combined=True,
            ),
            _selection("tank", "Battle Tank", size=1, cost=670),
        ],
    }
    profiles = profiles_from_army_forge_json(data, "test_faction", player=1)
    assert profiles["p1_0_host"]["cost"] == 200, "combined halves sum (140 + 60)"
    assert profiles["p1_1_tank"]["cost"] == 670, "an upgrade-inclusive list cost passes through"


def test_a_cost_less_unit_reads_zero():
    """afpoints step 1 RED: a unit dict with NO `cost` key — the shape
    `_split_child_template` builds, since a spawned child is not a list
    selection — must not KeyError in `_unit_profile`; absent cost reads 0, the
    unpriced reading the `strength_by_points` knob expects. `_units_from_list`
    always stamps a cost, so drop it to mimic the split-child builder."""
    data = {"gameSystem": "gf", "units": [_selection("levy", "Levy", size=4)]}
    built = list_to_profile._units_from_list(data, 1)
    del built[0]["cost"]
    prof = list_to_profile._unit_profile(built[0], "test_faction", "gf")
    assert prof["cost"] == 0, "absent cost reads 0, not a KeyError"


def test_joined_hero_stays_a_separate_unit():
    """A joinToUnit selection with combined:false (an attached HERO, not a
    combined-in champion) is its OWN profile — core_selfplay's loader never
    links it to its host (NML-1081: live attachment is import-path/MP-only),
    so attached_hero_rules on the host stays empty and the hero gets its own
    unit_id/profile entry."""
    data = {
        "gameSystem": "gf",
        "units": [
            _selection("host", "Trooper Squad", size=4),
            _selection(
                "hero",
                "Captain",
                rules=[{"name": "Hero"}],
                weapons=[{"name": "Energy Blade", "range": 0, "attacks": 3, "count": 1}],
                join_to_unit="host",
                combined=False,  # attached hero, not folded in
            ),
        ],
    }
    profiles = profiles_from_army_forge_json(data, "test_faction", player=2)
    assert set(profiles.keys()) == {"p2_0_host", "p2_1_hero"}
    assert profiles["p2_0_host"]["model_count"] == 4
    assert profiles["p2_0_host"]["attached_hero_rules"] == []
    hero = profiles["p2_1_hero"]
    assert hero["model_count"] == 1
    assert hero["special_rules"] == ["Hero"]
    assert hero["weapons"][0]["name"] == "Energy Blade"


def _item(name: str, granted: list[str], count: int = 1, weapon: str | None = None) -> dict:
    """One resolved non-weapon `loadout` entry, in Army Forge's own shape."""
    content: list[dict] = [{"type": "ArmyBookRule", "name": g} for g in granted]
    if weapon:
        content.append({"type": "ArmyBookWeapon", "name": weapon, "attacks": 2})
    return {"name": name, "type": "ArmyBookItem", "count": count, "content": content}


def test_an_items_name_and_its_rules_reach_the_rule_line():
    """NML-1098, `_parse_tts_unit` :790-813: a unit-wide loadout item puts its
    OWN name on the rule line and then every rule it grants, in that order, and
    the grants are also indexed by item for the registry."""
    sel = _selection("u", "Trooper", rules=[{"label": "Strider"}])
    sel["loadout"] = [_item("Combat Bio-Engineer", ["Furious Aura"])]
    prof = profiles_from_army_forge_json(
        {"gameSystem": "gf", "units": [sel]}, "test_faction", player=1
    )["p1_0_u"]
    assert prof["special_rules"] == [
        "Strider",
        "Combat Bio-Engineer",
        "Furious Aura",
        "Furious",  # the aura pass, below
    ]
    assert prof["item_grants"] == ["Furious Aura"]


def test_a_per_model_item_stays_off_the_rule_line_and_keeps_its_tough():
    """An item only a SUBSET of the models carry is per-model equipment: its
    name never joins the unit rule line, and a Tough(X) it grants must not buff
    the whole squad (:803-813). An ALL-MODELS rule it grants (Shielded, §2A.12)
    stays off too — one shield of five does not make the unit Shielded. Its
    item_grants record is unchanged (the hover cascade still reads it)."""
    sel = _selection("u", "Squad", size=5)
    sel["loadout"] = [_item("Weapon Team", ["Tough(3)", "Shielded"], count=1)]
    prof = profiles_from_army_forge_json(
        {"gameSystem": "gf", "units": [sel]}, "test_faction", player=1
    )["p1_0_u"]
    assert prof["special_rules"] == []
    assert prof["tough"] == 1
    assert prof["item_grants"] == ["Tough(3)", "Shielded"]


WOLF_BROTHERS_LIST = (
    Path(__file__).resolve().parents[4] / "test" / "fixtures" / "wolf_brothers_3000.json"
)


def test_a_per_model_combat_shield_does_not_arm_the_whole_unit():
    """§2A.12 (Shielded fidelity audit) — the real shipped list
    wolf_brothers_3000.json: "Wolf Veteran Assault Brothers" is THREE models,
    one of which carries a Combat Shield (count 1). Shielded's own text is
    "Units where ALL MODELS have this rule get +1 to defense" — one shield of
    three must not put Shielded on the unit's rule line (where
    rule_on_all_models would arm the whole unit at 2+ defense). The unit's
    Detachment Banner is the control: its Courage Aura keeps folding (an aura
    is unit-wide by its own text and feeds _expand_auras)."""
    prof = profiles_from_list(WOLF_BROTHERS_LIST, player=1)["p1_1_Zva7oXHgx"]
    assert prof["name"] == "Wolf Veteran Assault Brothers"
    assert "Shielded" not in prof["special_rules"]
    assert "Courage" in prof["special_rules"]


def test_an_item_that_grants_a_weapon_loses_that_name_from_the_rule_line():
    """`_granted_weapons_of_item` (:775-781): a Weapon Team's autocannon is a
    weapon, not a profile-less rule, so the table erases its name again."""
    sel = _selection("u", "Trooper", rules=[{"label": "HE Autocannon"}])
    sel["loadout"] = [_item("Weapon Team", [], weapon="HE Autocannon")]
    prof = profiles_from_army_forge_json(
        {"gameSystem": "gf", "units": [sel]}, "test_faction", player=1
    )["p1_0_u"]
    assert prof["special_rules"] == ["Weapon Team"]


def test_an_aura_grants_its_base_rule_to_the_unit_and_to_its_hero():
    """`_expand_auras` (opr_army_manager.gd:2112-2147): "X Aura" on a joined
    hero grants X to the host AND back to the hero, so the "all models"
    quantifier sees it. The base keeps any qualifier."""
    host = _selection("host", "Squad", size=3)
    hero = _selection("hero", "Champion", join_to_unit="host")
    hero["loadout"] = [_item("Blessed Icon", ["Bane in Melee Aura"])]
    profiles = profiles_from_army_forge_json(
        {"gameSystem": "gf", "units": [host, hero]}, "test_faction", player=1
    )
    assert profiles["p1_0_host"]["special_rules"] == ["Bane in Melee"]
    assert profiles["p1_1_hero"]["special_rules"] == [
        "Blessed Icon",
        "Bane in Melee Aura",
        "Bane in Melee",
    ]


def test_the_legacy_reading_still_parses_the_upgrade_label(monkeypatch):
    """`LEGACY_CORE_SELFPLAY` reproduces `tools/core_selfplay.gd` again — rule
    names out of the upgrade LABEL text, no loadout pass, no item grants, no
    auras. The M3-5 seed-for-seed gates replay corpora recorded under it."""
    monkeypatch.setattr(list_to_profile, "LEGACY_CORE_SELFPLAY", True)
    assert _rules_in_upgrade_label("Archivist (Caster(2))") == ["Caster(2)"]
    assert _rules_in_upgrade_label("Energy Sword (A2, AP(1), Rending)") == []
    sel = _selection(
        "caster", "Adept", upgrades=[{"option": {"label": "Archivist (Caster(2))"}}]
    )
    sel["loadout"] = [_item("Combat Bio-Engineer", ["Furious Aura"])]
    prof = profiles_from_army_forge_json(
        {"gameSystem": "gf", "units": [sel]}, "test_faction", player=1
    )["p1_0_caster"]
    assert prof["special_rules"] == ["Caster(2)"]
    assert prof["caster_value"] == 2
    assert prof["item_grants"] == []


def test_weapon_rule_keeps_its_rating():
    """NML-1073 M3-3b: a weapon-level specialRules entry (e.g.
    {"name": "AP", "rating": 1}) carries no "label" — only "rating". The old
    label/name fallback silently dropped it to a bare "AP" (ap ends up 0);
    this must produce "AP(1)", with the weapon's derived "ap" field
    mirroring the rating."""
    assert _rule_to_string({"name": "AP", "rating": 1}) == "AP(1)"
    data = {
        "gameSystem": "gf",
        "units": [
            _selection(
                "u",
                "Unit",
                weapons=[
                    {
                        "name": "Reaper Rifle",
                        "range": 24,
                        "attacks": 1,
                        "count": 1,
                        "specialRules": [
                            {"name": "AP", "rating": 1},
                            {"name": "Blast", "rating": 3},
                        ],
                    }
                ],
            ),
        ],
    }
    profiles = profiles_from_army_forge_json(data, "test_faction", player=1)
    weapon = profiles["p1_0_u"]["weapons"][0]
    assert weapon["rules"] == ["AP(1)", "Blast(3)"]
    assert weapon["ap"] == 1


def _radius_of(sel: dict, system: str = "gf") -> float:
    data = {"gameSystem": system, "units": [sel]}
    return profiles_from_army_forge_json(data, "test_faction", player=1)["p1_0_u"][
        "base_radius"
    ]


def test_base_radius_reads_the_lists_round_base():
    """NML-1097: a 25 mm base is 12.5 mm of radius, not the 32 mm default."""
    sel = _selection("u", "Unit", size=1)
    sel["bases"] = {"round": "25", "square": "25"}
    assert _radius_of(sel) == pytest.approx(0.0125, abs=1e-12)


def test_a_tough_model_scales_its_base_up():
    """`OPRArmyManager.model_base_long_mm`: Tough(3) justifies a 40 mm long
    edge, so a 25 mm base is scaled by 40/25 — the arena's own 0.02 for every
    Tough(3) hero on a 25 mm base. A 40 mm base is already there and unchanged."""
    small = _selection("u", "Unit", size=1, rules=[{"label": "Tough(3)"}])
    small["bases"] = {"round": "25"}
    assert _radius_of(small) == pytest.approx(0.0125 * (40.0 / 25.0), abs=1e-12)
    big = _selection("u", "Unit", size=1, rules=[{"label": "Tough(3)"}])
    big["bases"] = {"round": "40"}
    assert _radius_of(big) == pytest.approx(0.02, abs=1e-12)


def test_an_oval_base_answers_its_circumscribed_radius():
    """`BaseShape.bounding_radius` of the oval `shape_for_model` builds — the
    105x70 mm walker the arena records as 0.0630971..., not a 32 mm round."""
    sel = _selection("u", "Unit", size=1, rules=[{"label": "Tough(6)"}])
    sel["bases"] = {"round": "105x70", "square": "100x60"}
    want = math.sqrt(0.0525**2 + 0.035**2)
    assert _radius_of(sel) == pytest.approx(want, abs=1e-12)


def test_an_unusable_base_runs_the_keyword_tough_ladder():
    """Army Forge answers `round:"none"` for a model it has no recommendation
    for (common for vehicles). NML-1097b: the table then classifies the model
    by keyword + Tough (`_classify_big_model`) and sizes an OVAL vehicle base
    off Tough alone — this loader now matches, reproducing qbf_ref's own
    "Battle Tank" (Tough(12) -> 92x120) and "Organ Tank" (Tough(9) -> 70x105)."""
    battle_tank = _selection("u", "Battle Tank", size=1, rules=[{"label": "Tough(12)"}])
    battle_tank["bases"] = {"round": "none", "square": "none"}
    want_battle_tank = math.sqrt(0.046**2 + 0.060**2)
    assert _radius_of(battle_tank) == pytest.approx(want_battle_tank, abs=1e-12)

    organ_tank = _selection("u", "Organ Tank", size=1, rules=[{"label": "Tough(9)"}])
    organ_tank["bases"] = {"round": "none", "square": "none"}
    want_organ_tank = math.sqrt(0.035**2 + 0.0525**2)
    assert _radius_of(organ_tank) == pytest.approx(want_organ_tank, abs=1e-12)


def test_an_unusable_base_keeps_the_32mm_default_below_tough_3():
    """Below Tough(3) `_apply_tough_base_fallback` is a no-op (opr_api_client.gd:
    617-618) — a normal infantry model with no base recommendation keeps
    OPRUnit's 32 mm default, unchanged by the NML-1097b keyword ladder."""
    plain = _selection("u", "Unit", size=1)
    plain["bases"] = {}
    assert _radius_of(plain) == pytest.approx(0.016, abs=1e-12)


def test_a_regiments_list_reads_the_square_base():
    """`aofr` takes the SQUARE recommendation first (opr_api_client.gd:643)."""
    sel = _selection("u", "Unit", size=1)
    sel["bases"] = {"round": "25", "square": "40x40"}
    assert _radius_of(sel, system="aofr") == pytest.approx(0.02, abs=1e-12)


# === corpus gate ===============================================================


def _oracle_games() -> list[Path]:
    if not ORACLE_DIR.is_dir() or not AI_LISTS_DIR.is_dir():
        return []
    return sorted(p for p in ORACLE_DIR.iterdir() if (p / "acts.jsonl").is_file())


def _deep_eq(a, b) -> str | None:
    if isinstance(a, float) or isinstance(b, float):
        try:
            if math.isclose(float(a), float(b), rel_tol=0, abs_tol=1e-9):
                return None
        except (TypeError, ValueError):
            pass
        return None if a == b else f"{a!r} != {b!r}"
    if isinstance(a, dict) and isinstance(b, dict):
        for k in a:
            if k not in b:
                return f".{k}: missing"
            r = _deep_eq(a[k], b[k])
            if r:
                return f".{k}{r}"
        return None
    if isinstance(a, list) and isinstance(b, list):
        if len(a) != len(b):
            return f": length {len(a)} != {len(b)}"
        for i, (x, y) in enumerate(zip(a, b)):
            r = _deep_eq(x, y)
            if r:
                return f"[{i}]{r}"
        return None
    return None if a == b else f": {a!r} != {b!r}"


@pytest.mark.skipif(
    not ORACLE_DIR.is_dir() or not AI_LISTS_DIR.is_dir(),
    reason="M3-0 oracle corpus / private mission ai_lists not present on this machine",
)
@pytest.mark.parametrize("game_dir", _oracle_games(), ids=lambda p: p.name)
def test_matches_oracle_header(game_dir: Path):
    with open(game_dir / "acts.jsonl") as f:
        header = json.loads(f.readline())
    want = header["profiles"]
    left, right = game_dir.name.split("_vs_")
    right = right.rsplit("_s", 1)[0]  # strip the trailing "_s<seed>"
    got = profiles_from_list(AI_LISTS_DIR / f"{left}.json", 1)
    got.update(profiles_from_list(AI_LISTS_DIR / f"{right}.json", 2))
    assert set(want.keys()) <= set(got.keys())
    mismatches = []
    for uid, wprof in want.items():
        for k, wv in wprof.items():
            if k in DIVERGED_FROM_CORE_SELFPLAY:
                continue
            r = _deep_eq(wv, got[uid].get(k))
            if r:
                mismatches.append(f"{uid}.{k}{r}")
    assert not mismatches, "\n".join(mismatches)


def test_base_shape_of_reads_a_d5_4b_header_and_survives_an_older_one():
    """NML-1073 M5 D5-4b — the base-SHAPE reader, both eras of act header.

    D5-4b made `BattleSim._unit_profile` write `base_shape` / `base_w_mm` /
    `base_d_mm`; every corpus recorded before it (`qbf_ref`, `qag_ref`, the
    oracle games this file gates on) carries none of the three. A reader that
    only worked on the new era would take the whole gate down on the old one,
    and one that quietly answered 32 mm for a missing oval would invent the
    very number the rung exists to record — hence `None`, not a default.
    """
    oval = {"base_radius": 0.0756, "base_shape": "oval",
            "base_w_mm": 92, "base_d_mm": 120}
    assert base_shape_of(oval) == ("oval", 92, 120)
    assert base_shape_of({"base_shape": "round", "base_w_mm": 32,
                          "base_d_mm": 32}) == ("round", 32, 32)
    # "rect" is read even though the recorder never writes it — shape_for_model
    # has no RECT branch, so a square-based unit is recorded as round.
    assert base_shape_of({"base_shape": "rect", "base_w_mm": 25,
                          "base_d_mm": 50}) == ("rect", 25, 50)

    # A pre-D5-4b header: round, and the axes are UNKNOWN rather than assumed.
    assert base_shape_of({"base_radius": 0.016}) == ("round", None, None)
    assert base_shape_of({}) == ("round", None, None)

    # RED: a shape this port cannot draw is named, not silently rounded off.
    with pytest.raises(ValueError, match="unknown base_shape"):
        base_shape_of({"base_shape": "hexagon"})


# === NML-1108: the registry alias passes ======================================


def test_rapid_rush_python_profile_keeps_charge_at_twelve_from_epoch_66():
    import nml_core
    old = list_to_profile._move_bands(["Rapid Rush"], rules_epoch=nml_core.EPOCH_66_DISTANCE_TRUTH - 1)
    new = list_to_profile._move_bands(["Rapid Rush"], rules_epoch=nml_core.EPOCH_66_DISTANCE_TRUTH)
    assert old == {"advance": 6.0, "rush": 18.0}
    assert new == {"advance": 6.0, "rush": 18.0, "charge": 12.0}


def _aof_profile(faction: str, rules: list[str], **sel_kw) -> dict:
    """One AoF unit's profile off a bare rule list — the shape the AI lists
    ship in (rule NAMES, no description text)."""
    sel = _selection("u", "Warrior", rules=[{"label": r} for r in rules], **sel_kw)
    return profiles_from_army_forge_json(
        {"gameSystem": "aof", "units": [sel]}, faction, player=1
    )["p1_0_u"]


def test_a_registry_alias_of_quick_moves_the_bands():
    """movement_range_controller.gd:164-188 — High Elves' "Highborn" (rules 3.6:
    the Royal Legion primitive, +2" on Charge only) and Human Empire's "Agile"
    (the Quick primitive) are registry aliases, and neither name is in the
    loader's name-based pass. 26 + 2 qag_ref roster units read the table's
    bands only once this pass exists."""
    assert _aof_profile("high_elves", ["Highborn"])["move_bands"] == {
        "advance": 6.0,
        "rush": 12.0,
        "charge": 14.0,
    }
    assert _aof_profile("human_empire", ["Agile"])["move_bands"] == {
        "advance": 7.0,
        "rush": 14.0,
    }
    # System-scoped: the same name under a faction that does not field it is inert.
    assert _aof_profile("goblins", ["Highborn"])["move_bands"] == {
        "advance": 6.0,
        "rush": 12.0,
    }
    # Fast's name pass fills Advance and Rush; Highborn (its own key) still
    # adds its Charge-only +2" on top (arena `Silver Cavalry` reads 8"/16"/18").
    assert _aof_profile("high_elves", ["Fast", "Highborn"])["move_bands"] == {
        "advance": 8.0,
        "rush": 16.0,
        "charge": 18.0,
    }


#: The 3.6 renamed army books (test/v36/dat_02_test.gd RENAMED): an old folder the
#: rules map does not key must resolve the same-system book's faction rules.
_RENAMED_RULES_FOLDERS = [
    ("gf", "wormhole_daemons_of_change", "daemons_of_change"),
    ("gf", "wormhole_daemons_of_lust", "daemons_of_lust"),
    ("gf", "wormhole_daemons_of_plague", "daemons_of_plague"),
    ("gf", "wormhole_daemons_of_war", "daemons_of_war"),
    ("gf", "saurian_starhost", "saurian_starhosts"),
    ("aof", "rift_daemons_of_change", "daemons_of_change"),
    ("aof", "rift_daemons_of_lust", "daemons_of_lust"),
    ("aof", "rift_daemons_of_plague", "daemons_of_plague"),
    ("aof", "rift_daemons_of_war", "daemons_of_war"),
    ("gff", "daemons_of_change", "wormhole_daemons_of_change"),
    ("gff", "daemons_of_lust", "wormhole_daemons_of_lust"),
    ("gff", "daemons_of_plague", "wormhole_daemons_of_plague"),
    ("gff", "daemons_of_war", "wormhole_daemons_of_war"),
    ("gff", "saurian_starhosts", "saurian_starhost"),
    ("aofs", "daemons_of_change", "rift_daemons_of_change"),
    ("aofs", "daemons_of_lust", "rift_daemons_of_lust"),
    ("aofs", "daemons_of_plague", "rift_daemons_of_plague"),
    ("aofs", "daemons_of_war", "rift_daemons_of_war"),
    ("aofr", "daemons_of_change", "rift_daemons_of_change"),
    ("aofr", "daemons_of_lust", "rift_daemons_of_lust"),
    ("aofr", "daemons_of_plague", "rift_daemons_of_plague"),
    ("aofr", "daemons_of_war", "rift_daemons_of_war"),
]


def test_v36_renamed_rules_folders_resolve_the_same_faction_entries():
    import nml_core
    for system, alias, canonical in _RENAMED_RULES_FOLDERS:
        m = _registry_map(system)
        canonical_rules = m.get("factions", {}).get(canonical, {})
        common = m.get("common", {})
        canonical_only = [n for n in canonical_rules if n not in common]
        assert canonical_only, f"{system}/{canonical} has no faction-only rule"
        name = canonical_only[0]
        # Outside a profile build (no record epoch) and below the gate the old read stays.
        assert _registry_entry(system, alias, name) == common.get(name, {})
        with list_to_profile._rules_alias_epoch(nml_core.EPOCH_93_DANGER_RULES_RIDER - 1):
            assert _registry_entry(system, alias, name) == common.get(name, {})
        with list_to_profile._rules_alias_epoch(nml_core.EPOCH_93_DANGER_RULES_RIDER):
            assert _registry_entry(system, alias, name) == canonical_rules[name], (
                f"{system}/{alias} must resolve {canonical}"
            )


def _lust_bands(folder: str, rules_epoch: int, system: str = "gf") -> dict:
    sel = _selection("u", "Lust Warrior", rules=[{"label": "Lustbound"}])
    return profiles_from_army_forge_json(
        {"gameSystem": system, "units": [sel]}, folder, player=1, rules_epoch=rules_epoch
    )["p1_0_u"]["move_bands"]


def test_the_rules_alias_reaches_the_profile_only_from_epoch_93():
    """An old-folder daemons list builds the same profile as its 3.6 folder only from
    `EPOCH_93_DANGER_RULES_RIDER`; below it the corpus keeps its old common-only reads, so a
    trainer run at the live epoch replays identically. Lustbound (a faction-only Quick rule)
    moves the bands, which makes the alias visible in the profile."""
    import nml_core
    gate = nml_core.EPOCH_93_DANGER_RULES_RIDER
    plain = {"advance": 6.0, "rush": 12.0}
    boosted = _lust_bands("daemons_of_lust", gate)
    assert boosted != plain, "the 3.6 folder carries Lustbound's Quick bands at any epoch"
    assert _lust_bands("daemons_of_lust", gate - 1) == boosted
    assert _lust_bands("wormhole_daemons_of_lust", gate - 1) == plain
    assert _lust_bands("wormhole_daemons_of_lust", gate) == boosted
    # Never a cross-system guess: an AoF folder in a GF list is no alias, and the default
    # (live) epoch has reached the gate, so a fresh profile build resolves the alias too.
    assert _lust_bands("rift_daemons_of_lust", gate) == plain
    assert nml_core.CURRENT_RULES_EPOCH >= gate
    assert _lust_bands("wormhole_daemons_of_lust", nml_core.CURRENT_RULES_EPOCH) == boosted


def test_royal_legion_lands_on_the_charge_band_and_the_shooting_range():
    """solo_controller.gd:5436 + the registry move pass — Royal Legion is one
    rule with two halves: +4" range when shooting (unit_profile_dyn's
    shooting_range_bonus) and +2" on Charge. The table
    (movement_range_controller.gd:173-188) reads `rush_mod` with a 0 default,
    so the primitive's `charge_mod` lands on the CHARGE band only — Rush stays
    12" (maintainer 24.09.: "wie der Tisch"). Both halves hit the same 27
    qag_ref units."""
    prof = _aof_profile("mummified_undead", ["Royal Legion"])
    assert prof["move_bands"] == {"advance": 6.0, "rush": 12.0, "charge": 14.0}
    assert prof["shooting_range_bonus"] == 4
    # The two halves are scoped DIFFERENTLY, and this port keeps the table's
    # asymmetry: the band half runs through the registry, so a faction whose
    # book does not field the rule gets nothing; the range half takes the
    # by-NAME branch first (solo_controller.gd:5443) and falls back to the
    # constant 4", registry or no registry.
    plain = _aof_profile("high_elves", ["Royal Legion"])
    assert plain["move_bands"] == {"advance": 6.0, "rush": 12.0}
    assert plain["shooting_range_bonus"] == ROYAL_LEGION_RANGE_BONUS_IN == 4
    # An ALIAS of the primitive (an item-granted one included) is registry-only.
    assert _aof_profile("high_elves", ["Not A Rule"])["shooting_range_bonus"] == 0


def test_bounding_answers_the_activation_advance_bonus_and_leaves_the_bands():
    """solo_controller.gd:5540 — Bounding's placement is rolled PER
    ACTIVATION, so it is worst-case reach (3" per die + the flat), never a
    permanent band. Its primitive is deliberately absent from
    MOVE_PRIMITIVES, which is why move_bands must stay 6"/12"."""
    prof = _aof_profile("goblins", ["Bounding"])
    assert prof["max_activation_advance_bonus_in"] == 4.0
    assert prof["move_bands"] == {"advance": 6.0, "rush": 12.0}
    # The Teleport family answers the same field off its own advance_bonus_in;
    # Ghostly Undead's Ethereal encodes 0.0, so it adds nothing THERE — its
    # move_bands cut is a separate field, covered by NML-1121 below.
    ghost = _aof_profile("ghostly_undead", ["Ethereal"])
    assert ghost["max_activation_advance_bonus_in"] == 0.0


def test_ethereal_cuts_the_bands_by_six_both_ways():
    """NML-1121 / MOR-19b: Ghostly Undead / Shadow Stalkers' "Ethereal" (Army Forge
    v3.5.3): "Once per activation, before attacking, place this model
    anywhere fully within 6\" of its position. This model moves -6\" when
    using Advance, and -6\" when using Rush/Charge." — a delta, same shape as
    Fast/Slow, encoded as advance_mod/rush_mod -6/-6 on the "Teleport"
    primitive (which joined MOVE_PRIMITIVES for exactly this). Rules 3.6
    (MOR-19b) makes the placement optional, so the STATIC profile bands keep
    the unplaced value at epoch 73; the table re-adds the -6/-6 only while the
    model was placed. Below 73 the fold stays always-on."""
    ghost72 = list_to_profile._move_bands(
        ["Ethereal"], "aof", "ghostly_undead", rules_epoch=72)
    assert ghost72 == {"advance": 0.0, "rush": 6.0}
    stalker72 = list_to_profile._move_bands(
        ["Ethereal"], "aof", "shadow_stalkers", rules_epoch=72)
    assert stalker72 == {"advance": 0.0, "rush": 6.0}
    # At 73 the optional placement leaves the static bands at 6"/12".
    ghost73 = list_to_profile._move_bands(
        ["Ethereal"], "aof", "ghostly_undead", rules_epoch=73)
    assert ghost73 == {"advance": 6.0, "rush": 12.0}
    stalker73 = list_to_profile._move_bands(
        ["Ethereal"], "aof", "shadow_stalkers", rules_epoch=73)
    assert stalker73 == {"advance": 6.0, "rush": 12.0}
    # The real "Teleport" rule (a different mechanic entirely — a per-activation
    # +3"/+6" placement bonus, solo_controller.gd) carries no advance_mod/rush_mod,
    # so joining MOVE_PRIMITIVES does not touch its bands.
    assert _aof_profile("wood_elves", ["Teleport"])["move_bands"] == {
        "advance": 6.0,
        "rush": 12.0,
    }


def test_swift_cancels_slow_in_the_bands():
    """movement_range_controller.gd:95-109 — "Swift cancels Slow" by NAME on
    the unit's rule line: a Slow unit that also carries Swift keeps the base
    6"/12" bands, and the cancelled Slow still counts as filled, so the
    registry pass cannot re-fold it either."""
    assert _aof_profile("goblins", ["Slow", "Swift"])["move_bands"] == {
        "advance": 6.0,
        "rush": 12.0,
    }


def test_slow_without_swift_takes_the_fold():
    """The control half of the Swift pair — the name pass's own Slow fold
    (list_to_profile.py, the table's :116-121): -2"/-4" onto both bands when
    no Swift rides along."""
    assert _aof_profile("goblins", ["Slow"])["move_bands"] == {
        "advance": 4.0,
        "rush": 8.0,
    }


def test_rapid_charge_lands_on_the_charge_band_only():
    """movement_range_controller.gd:175-188 (#1072) — a `charge_only` registry
    entry (Rapid Charge, v3.5.3: "moves +4\" when using Charge actions") adds
    its inches to the CHARGE band, never to Rush. The profile then carries the
    distinct `charge` key the core reads (state.rs MoveBands.charge)."""
    assert _aof_profile("dark_elves", ["Rapid Charge"])["move_bands"] == {
        "advance": 6.0,
        "rush": 12.0,
        "charge": 16.0,
    }


def test_a_profile_without_a_charge_only_rule_carries_no_charge_key():
    """The control half: no charge-only rule, no `charge` key — the core falls
    back to Rush (MoveBands.charge = None), and every such profile stays
    byte-identical to what the loader wrote before."""
    assert _aof_profile("dark_elves", ["Fast"])["move_bands"] == {
        "advance": 8.0,
        "rush": 16.0,
    }


def test_manifest_base_overrides_read_the_repo_bundled_manifest(monkeypatch):
    """NML-1152 step 6c — the base_mm overrides come from the table's bundled
    manifest, res://assets/model_manifest.json = <repo>/assets/model_manifest.json.
    The loader lives at <repo>/core/nml-core-py/python/, so the repo root is
    parents[3]; parents[2] is <repo>/core, which has no assets/ — the read
    failed silently and every override was empty."""
    repo = Path(__file__).resolve().parents[4]
    seen: list[Path] = []
    real_read = Path.read_text

    def spy(self, *args, **kwargs):
        seen.append(self)
        return real_read(self, *args, **kwargs)

    monkeypatch.setattr(Path, "read_text", spy)
    monkeypatch.setattr(list_to_profile, "_MANIFEST_BASES", None)
    list_to_profile._manifest_base_overrides()
    assert seen, "the override loader read no file"
    assert seen[0] == repo / "assets" / "model_manifest.json"
    assert seen[0].is_file()


def test_swift_through_an_item_grant_cancels_slow_too():
    """opr_api_client.gd:1031-1035 — an item's granted rules fold into
    special_rules, so an item-granted Swift reaches the band pass the same
    way a listed one does."""
    sel = _selection("u", "Warrior", rules=[{"label": "Slow"}])
    sel["loadout"] = [_item("Windrunner Charm", ["Swift"])]
    prof = profiles_from_army_forge_json(
        {"gameSystem": "aof", "units": [sel]}, "goblins", player=1
    )["p1_0_u"]
    assert "Swift" in prof["special_rules"]
    assert prof["move_bands"] == {"advance": 6.0, "rush": 12.0}


def test_swift_auras_chain_cancels_slow():
    """_expand_auras runs BEFORE _unit_profile (profiles_from_army_forge_json),
    so a "Swift Aura" carrier's chain lands the bare "Swift" on special_rules
    before the band pass runs — the aura route cancels Slow exactly like the
    listed name (the table's structured-path reading, move_bands_for_props'
    docstring)."""
    prof = _aof_profile("goblins", ["Slow", "Swift Aura"])
    assert prof["move_bands"] == {"advance": 6.0, "rush": 12.0}


def test_the_legacy_reading_skips_the_registry_passes(monkeypatch):
    """`LEGACY_CORE_SELFPLAY` replays the pre-NML-1108 loader — no registry
    pass on the bands, both dynamic fields hardcoded — so the M3-5
    seed-for-seed gates keep measuring the search loop, not this fix."""
    monkeypatch.setattr(list_to_profile, "LEGACY_CORE_SELFPLAY", True)
    prof = _aof_profile("mummified_undead", ["Royal Legion"])
    assert prof["move_bands"] == {"advance": 6.0, "rush": 12.0}
    assert prof["shooting_range_bonus"] == 0
    assert prof["max_activation_advance_bonus_in"] == 0.0


def test_a_mount_item_replaces_a_single_model_units_base():
    """NML-1152 step 6c — the MOUNT link (opr_api_client.gd:994-1008): a
    single-model unit's upgrade item carrying a usable `bases.round` REPLACES
    the AF recommendation (no clamp on this path); a multi-model unit keeps
    its own base (the mount folds are vanishingly rare and unmodelled)."""
    mounted = _selection("u", "Bike Lord", size=1)
    mounted["bases"] = {"round": "25"}
    mounted["loadout"] = [
        {"name": "Combat Bike", "count": 1, "bases": {"round": "60x35"}},
    ]
    data = {"gameSystem": "gf", "units": [mounted]}
    got = list_to_profile._base_of(
        mounted, "gf", list_to_profile._selection_rules(mounted)[0]
    )
    assert got == {"is_oval": True, "width_mm": 35, "depth_mm": 60}
    squad = _selection("s", "Bike Squad", size=3)
    squad["bases"] = {"round": "25"}
    squad["loadout"] = [{"name": "Combat Bike", "count": 1, "bases": {"round": "60x35"}}]
    assert list_to_profile._base_of(squad, "gf", []) == {
        "is_oval": False, "width_mm": 25, "depth_mm": 25,
    }


def test_the_tough_fallback_grows_over_a_mount_base():
    """The fallback runs AFTER the mount replacement (opr_api_client.gd:1040)
    and its `_set_round_base` guard (:888-889) never SHRINKS: a 40 mm mount on
    a Tough(6) walker grows to the 50 mm ladder; a 60 mm mount stays."""
    small = _selection("u", "Combat Walker", size=1, rules=[{"label": "Tough(6)"}])
    small["loadout"] = [{"name": "Steed", "count": 1, "bases": {"round": "40"}}]
    assert list_to_profile._base_of(small, "gf", ["Tough(6)"]) == {
        "is_oval": False, "width_mm": 50, "depth_mm": 50,
    }
    big = _selection("v", "Combat Walker", size=1, rules=[{"label": "Tough(6)"}])
    big["loadout"] = [{"name": "Steed", "count": 1, "bases": {"round": "60"}}]
    assert list_to_profile._base_of(big, "gf", ["Tough(6)"]) == {
        "is_oval": False, "width_mm": 60, "depth_mm": 60,
    }


def test_the_manifest_base_override_replaces_the_parsed_base(monkeypatch):
    """The MANIFEST link (model_library.gd:base_override_mm :132-134 applied by
    opr_army_manager.gd:2565-2589): MANIFEST > AF base > derived — the override
    replaces with no grow guard. Keyed faction/normalized-name (make_key
    :100-109 folds -/_ to spaces). Inert on the real bundled manifest (0
    `base_mm` entries today) — proven synthetic here."""
    sel = _selection("u", "Skeleton Giant", size=1)
    sel["bases"] = {"round": "60"}
    data = {"gameSystem": "gf", "units": [sel]}
    monkeypatch.setattr(list_to_profile, "_MANIFEST_BASES", {
        "test_faction/skeleton giant": {"round": "80"},
    })
    prof = profiles_from_army_forge_json(data, "test_faction", player=1)
    assert prof["p1_0_u"]["base_radius"] == pytest.approx(0.04, abs=1e-12)
    monkeypatch.setattr(list_to_profile, "_MANIFEST_BASES", {})
    prof = profiles_from_army_forge_json(data, "test_faction", player=1)
    assert prof["p1_0_u"]["base_radius"] == pytest.approx(0.03, abs=1e-12)


def test_deploy_base_groups_folds_attached_heroes_onto_their_host():
    """The production seam for the deployment law: heroes_of maps the host's
    selectionId -> its attached (non-combined joinToUnit) heroes in list
    order — the `_deploy_models` fold (:10239-10245) the deploy radius and the
    settle's per-model shapes read."""
    host = _selection("host", "Shooter Grunts", size=20)
    hero = _selection("h", "Vradhez", size=1, join_to_unit="host", rules=[{"label": "Tough(3)"}])
    data = {"gameSystem": "gf", "units": [host, hero]}
    built, heroes_of = list_to_profile.deploy_base_groups(data, "test_faction", 1)
    assert [u["name"] for u in built] == ["Shooter Grunts", "Vradhez"]
    assert [u["name"] for u in heroes_of["host"]] == ["Vradhez"]
    assert heroes_of["host"][0]["base"] == {
        "is_oval": False, "width_mm": 40, "depth_mm": 40,
    }


# === faction slug + loud spell-book resolution (spell-slug fix) ================
#
# The boxes store lists FLAT (`/root/ai_lists_flat/gf_<faction>_<pts>.json`),
# not in the canonical `<faction>_<pts>.json` layout. The loader derived the
# faction from the stem up to the last underscore and so produced
# `gf_rebel_guerrillas`, which keys no book in `spells_mechanics_gf.json`
# (`rebel_guerrillas` does), and `spells_for` answered with an empty list and no
# word. Every recorded game had `magic.books_resolved = 0`.


def _a_caster() -> dict:
    return {"gameSystem": "gf", "units": [
        _selection("caster", "Adept",
                   rules=[{"name": "Caster", "rating": 2, "label": "Caster(2)"}])]}


def test_a_flat_style_filename_resolves_the_faction_and_its_spell_book(tmp_path):
    """A list at `gf_battle_brothers_1000.json` must hand the spell registry the
    slug `battle_brothers`, the key the committed gf map fields six spells
    under — not `gf_battle_brothers`, which resolves nothing."""
    path = tmp_path / "gf_battle_brothers_1000.json"
    path.write_text(json.dumps(_a_caster()), encoding="utf-8")
    prof = profiles_from_list(path, player=1)["p1_0_caster"]
    assert prof["caster_value"] == 2
    factions = json.loads(
        (list_to_profile.REGISTRY_DIR / "spells_mechanics_gf.json").read_text(
            encoding="utf-8"
        )
    )["factions"]
    assert prof["faction_folder"] in factions
    assert len(factions[prof["faction_folder"]]["spells"]) == 6


def test_an_unresolvable_spell_book_is_loud_not_silent():
    """A caster whose faction keys no book must not resolve to a bare empty
    list. The loader counts them and warns, naming the faction — the silence
    is what let three corpus generations record a game without magic."""
    with pytest.warns(UserWarning, match="zero spell books"):
        profiles_from_army_forge_json(_a_caster(), "no_such_faction", player=1)


def test_aofr_bare_daemons_and_aof_inverse_resolve_their_committed_spell_books():
    """The four aofr subfactions translate bare -> rift_*, and AoF reverses the
    direction; the aggregate names have no unique mapping and stay unresolved.
    Hard-coded pairs (not the dict itself), so dropping one translation fails."""
    subs = ("change", "lust", "plague", "war")
    for sub in subs:
        bare = f"daemons_of_{sub}"
        prefixed = f"rift_{bare}"
        assert list_to_profile._SPELL_FACTION_ALIASES["aofr"].get(bare) == prefixed
        assert list_to_profile._SPELL_FACTION_ALIASES["aof"].get(prefixed) == bare
        aofr_book = list_to_profile.spells_for("aofr", prefixed)
        assert aofr_book, f"aofr/{prefixed} is not a committed spell book"
        assert list_to_profile.spells_for("aofr", bare) == aofr_book
        aof_book = list_to_profile.spells_for("aof", bare)
        assert aof_book, f"aof/{bare} is not a committed spell book"
        assert list_to_profile.spells_for("aof", prefixed) == aof_book
        assert list_to_profile.spells_for("aofr", f"wormhole_{bare}") == []
    for aggregate in ("daemons", "rift_daemons"):
        assert aggregate not in list_to_profile._SPELL_FACTION_ALIASES["aofr"]
        assert aggregate not in list_to_profile._SPELL_FACTION_ALIASES["aof"]
        assert list_to_profile.spells_for("aofr", aggregate) == []
        assert list_to_profile.spells_for("aof", aggregate) == []


def test_every_3_6_renamed_folder_resolves_the_same_spell_book_as_its_map_key():
    """The nine 3.6 renamed army-book folders (Wormhole/Rift Daemons lost their
    prefix, the GF Saurian Starhost book gained an "s") key no book in the
    committed maps; the alias table hands each the SAME book its map key holds.
    Mirrors the Rust `V36_SPELL_BOOK_ALIASES` and the GDScript `FACTION_ALIASES`."""
    zero = []
    for system, table in list_to_profile._SPELL_FACTION_ALIASES.items():
        for alias, canonical in table.items():
            book = list_to_profile.spells_for(system, canonical)
            assert book, f"{system}/{canonical} is not a committed book"
            if list_to_profile.spells_for(system, alias) != book:
                zero.append(f"{system}/{alias}")
    assert not zero, f"renamed folders do not resolve their book: {zero}"


# === loud rules resolution (rules-slug fix, second half) ========================
#
# The SAME faction-slug bug also keyed rule lookups into
# `rules_mechanics_<system>.json` with a faction that does not exist there:
# `rules_for` answered empty entries and no word, and 24.6 % of all rule
# instances vanished from three corpus generations in silence. The rules path
# gets the counterpart of the spell-book warning: a faction whose units carry
# rule names and resolve NONE of them is loud; a faction whose units carry no
# rule names has nothing to find and stays quiet.


def _a_list_with_rule_names() -> dict:
    return {"gameSystem": "gf", "units": [
        _selection("grunts", "Grunts", rules=[{"name": "Not A Rule"}])]}


def _a_list_without_rule_names() -> dict:
    return {"gameSystem": "gf", "units": [_selection("grunts", "Grunts")]}


def test_a_list_whose_rule_names_resolve_to_zero_entries_is_loud_not_silent():
    """A unit whose rule names key no entry in rules_mechanics_gf.json must
    not resolve to bare empty entries. The loader counts them and warns,
    naming the faction — the rules-side silence of the faction-slug bug."""
    with pytest.warns(UserWarning, match="zero rule entries"):
        profiles_from_army_forge_json(
            _a_list_with_rule_names(), "no_such_faction", player=1
        )


def test_a_faction_whose_units_carry_no_rule_names_stays_silent():
    """Nothing to find is not did-not-find-it: a faction whose units carry no
    rule names at all must not trip the unresolved-rules warning."""
    with warnings.catch_warnings():
        warnings.simplefilter("error")
        profiles_from_army_forge_json(
            _a_list_without_rule_names(), "no_such_faction", player=1
        )
