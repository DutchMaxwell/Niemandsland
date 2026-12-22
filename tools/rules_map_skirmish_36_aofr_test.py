"""The shared 3.6 rows of the aofr mechanics map (data lane, 0.3.16).

The 3.6 wave finished the full-scale games: the gf/aof maps carry the new
shared core rows (Assault, Shred, Surge, Spell Amplifier, Cumbersome), the
3.6 Artillery and Indirect knobs and the Sergeant attack bonus. The
gff/aofs/aofr maps are still the 3.5 export, so a 3.6 skirmish game plays 3.6
engine rules on 3.5 data. This pin holds the ported rows for aofr.

Brace (since 211: front rows 2, front only, not fatigued), Parry (since 212:
front only) and Counter (next since 216, dropping impact_reduction_per_model)
carry their Regiments 3.6.1 encodings behind their pending epochs.

Reads the committed map only (no private books). One file per system on
purpose: the rows land as separate DRAFT PRs off origin/main.
"""
from __future__ import annotations

import copy
import json
import re
from pathlib import Path

REPO = Path(__file__).resolve().parents[1]
SYSTEM = "aofr"


def _current_epoch() -> int:
    text = (REPO / "core" / "nml-core" / "src" / "acts.rs").read_text(encoding="utf-8")
    m = re.search(r"pub const CURRENT_RULES_EPOCH:\s*u32\s*=\s*(\d+);", text)
    assert m, "CURRENT_RULES_EPOCH not found in core/nml-core/src/acts.rs"
    return int(m.group(1))

ARTILLERY_36 = {
    "shooter_hit_bonus": 1,
    "target_hit_penalty": 2,
    "target_hit_penalty_v36": 1,
    "target_over_in": 12.0,
    "over_in": 9.0,
    "shooter_over_in": 12.0,
    "shooter_requires_hold": True,
    "hold_only": True,
}

INDIRECT_36 = {
    "moved_hit_penalty": 1,
    "ignores_cover": True,
    "ignores_los": True,
    "hold_and_shoot": True,
    "los_needs_hold": True,
    "cover_needs_hold": True,
}

SPEC = {
    "add": {
        "Assault": {"primitive": "Assault", "rated": False, "book_version": "3.6.0",
                    "params": {"melee_copy": True}},
        "Brace": {"primitive": "Brace", "rated": True, "book_version": "3.6.1", "since_epoch": 211,
                  "params": {"rating": "X", "front_rows": 2, "front_only": True, "not_fatigued": True}},
        "Cumbersome": {"primitive": "Cumbersome", "rated": False, "book_version": "3.6.0"},
        "Parry": {"primitive": "Parry", "rated": True, "book_version": "3.6.1", "since_epoch": 212,
                  "params": {"rating": "X", "front_only": True}},
        "Shred": {"primitive": "Shred", "rated": False, "book_version": "3.6.0",
                  "params": {"extra_wound_per_save_one": 1}},
        "Surge": {"primitive": "Surge", "rated": False, "book_version": "3.6.0",
                  "params": {"bonus_hits_per_six": 1}},
        "Spell Amplifier": {"primitive": "Spell Amplifier", "rated": False, "book_version": "3.6.0",
                            "params": {"casting_mod": 1}},
        "Unique Hero": {"primitive": "Hero", "rated": False, "book_version": "3.6.0"},
    },
    "next": {
        "Counter": {"since_epoch": 216, "primitive": "Counter", "book_version": "3.6.1",
                    "params": {"strikes_first": True}},
    },
    "params": {
        "Sergeant": {"ap_bonus": 1, "model_level": True},
        "Artillery": ARTILLERY_36,
        "Indirect": INDIRECT_36,
    },
    "remove": ["Entrenched"],
}


def _load() -> dict:
    return json.loads((REPO / "assets" / "solo" / f"rules_mechanics_{SYSTEM}.json").read_text())


def check(system_map: dict, spec: dict, current_epoch: int | None = None) -> list[str]:
    problems: list[str] = []
    epoch = _current_epoch() if current_epoch is None else current_epoch
    common = system_map.get("common", {})
    modeled = set(system_map.get("modeled", []))
    for name, entry in spec.get("add", {}).items():
        row = common.get(name) or {}
        actual = {k: v for k, v in row.items() if k != "next"}
        if actual != entry:
            problems.append(f"common/{name} is not the 3.6 row: {row!r}")
        pending = entry.get("since_epoch", 0) > epoch
        if pending and name in modeled:
            problems.append(f"modeled list carries pending row {name} (since {entry['since_epoch']} > {epoch})")
        elif not pending and name not in modeled:
            problems.append(f"modeled list does not carry {name}, so the row would sit unused")
    for name, nxt in spec.get("next", {}).items():
        actual = (common.get(name) or {}).get("next")
        if actual != nxt:
            problems.append(f"common/{name} next is not the 3.6.1 row: {actual!r}")
    for name, params in spec.get("params", {}).items():
        entry = common.get(name, {})
        if entry.get("params") != params:
            problems.append(f"common/{name} params are not the 3.6 knobs: {entry.get('params')!r}")
    for name in spec.get("remove", []):
        if name in common:
            problems.append(f"common/{name} is a 3.5 row the 3.6 books dropped")
    return problems


def _clean_map(spec: dict, current_epoch: int | None = None) -> dict:
    epoch = _current_epoch() if current_epoch is None else current_epoch
    common = copy.deepcopy(spec.get("add", {}))
    for name, params in spec.get("params", {}).items():
        common[name] = {"primitive": name, "rated": False, "book_version": "3.5.1",
                        "params": copy.deepcopy(params)}
    for name, nxt in spec.get("next", {}).items():
        common[name] = {"primitive": name, "rated": False, "book_version": "3.5.1",
                        "next": copy.deepcopy(nxt)}
    return {"common": common, "modeled": [n for n, e in spec.get("add", {}).items() if e.get("since_epoch", 0) <= epoch]}


def test_the_aofr_map_carries_the_shared_36_rows() -> None:
    offenders = [f"{SYSTEM}: {problem}" for problem in check(_load(), SPEC)]
    assert not offenders, "the aofr map is not on the shared 3.6 rows:\n" + "\n".join(offenders)


def test_the_check_reports_each_planted_fault() -> None:
    assert not check(_clean_map(SPEC, 181), SPEC, 181), "the clean map must pass, else this control proves nothing"
    broken = _clean_map(SPEC, 181)
    del broken["common"]["Shred"]
    del broken["common"]["Brace"]
    del broken["common"]["Parry"]
    del broken["common"]["Counter"]["next"]
    broken["common"]["Artillery"]["params"]["over_in"] = 12.0
    broken["common"]["Entrenched"] = {"primitive": "Stealth"}
    broken["modeled"] = [n for n in broken["modeled"] if n != "Unique Hero"] + ["Brace"]
    found = check(broken, SPEC, 181)
    assert any("common/Shred" in f for f in found), found
    assert any("common/Brace" in f for f in found), found
    assert any("common/Parry" in f for f in found), found
    assert any("common/Counter" in f for f in found), found
    assert any("common/Artillery" in f for f in found), found
    assert any("common/Entrenched" in f for f in found), found
    assert any("Unique Hero" in f for f in found), found
    assert any("modeled list carries pending row Brace" in f for f in found), found
