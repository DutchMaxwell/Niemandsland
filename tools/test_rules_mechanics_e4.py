"""Frozen AoF: Regiments 3.6.1 names and their one rule disposition.

Every rule name in the fixture has exactly one disposition: an explicit planned,
manual or not-applicable entry, a live aofr rules-map row at epoch 216+, or a
direct core name read that needs no map row. The 20 copied names must sit in
the exact book folders that carry them in the Regiments books and copy the AoF
row live at epoch 216.
"""
import json
from pathlib import Path

import pytest

ROOT = Path(__file__).resolve().parents[1]
FIXTURE = ROOT / "test/fixtures/aofr_361_names.json"
AOFR_RULES = ROOT / "assets/solo/rules_mechanics_aofr.json"
AOF_RULES = ROOT / "assets/solo/rules_mechanics_aof.json"
AOFR_SPELLS = ROOT / "assets/solo/spells_mechanics_aofr.json"
CORE_SRC = ROOT / "core/nml-core/src"

AOF_EPOCH = 216
SPELL_EPOCH = 217

PLANNED = set(
    "Ambush|Brace|Defense|Impact|Infiltrate|Parry|Quick Shot".split("|")
)
MANUAL = {"Transport"}
NOT_APPLICABLE = set(
    "Berserker|Blinded|Chemist|Crazed|Crippled|Dead|Duellist|Elite|Explorer|"
    "Fanatic|Fast Learner|Headstrong|Healer|Herbalist|Idol|Leader|Learned Lesson|"
    "Lucky Break|Maimed|Mastermind|Motivated|Motivator|Natural Talent|Prowler|"
    "Resilient|Runner|Sharpshooter|Specialist|Strategist|Suppressor|Tactician|"
    "Toughened|Vigilant|Weakened|Brutal Gunner|Enhanced Agile|Enhanced Brutal|"
    "Enhanced Brutal Aura|Enhanced Brutal Gunner|Enhanced Extra Reach|"
    "Enhanced Fortified|Enhanced Guarded|Enhanced Hit & Run|Enhanced Nimble|"
    "Enhanced Predator|Enhanced Protected|Enhanced Steadfast|Enhanced Vicious|"
    "Enhanced Violent|Extra Reach|Predator".split("|")
)
DIRECT_GRANT_TARGETS = {
    "+6\" shooting range",
    "AP(+1) in melee",
    "Dangerous Terrain",
    "Difficult Terrain",
    "Ravage(+1)",
}
SPELL_EFFECT_KINDS = {"damage", "buff", "debuff", "utility"}
SPELL_STATUSES = {"modeled", "castable"}

# Direct core readers with no map row: the core answers these names itself at epoch 216+, so no row is
# needed. Every other fixture name must have a live row at 216+ or one of the written buckets above.
DIRECT_CORE_NAMES = set(
    "Brutal|Enhanced Piercing Warrior|Enhanced Versatile Warrior|Nimble|"
    "Piercing Warrior|Vicious|Violent".split("|")
)

EXPECTED_COPY_FOLDERS = {
    "Brace in Melee": ("common",),
    "Bravery Buff": ("common",),
    "Enhanced Destroyer": ("ogres",),
    "Enhanced Ferocious": ("orcs",),
    "Enhanced Ferocious Aura": ("orcs",),
    "Enhanced Lucky": ("halflings",),
    "Enhanced Plaguebound": (
        "giant_tribes_plague_disciples",
        "plague_disciples",
        "rift_daemons_of_plague",
    ),
    "Enhanced Plaguebound Aura": (
        "plague_disciples",
        "rift_daemons_of_plague",
    ),
    "Enhanced Royal Legion": ("mummified_undead",),
    "Enhanced Royal Legion Aura": ("mummified_undead",),
    "Enhanced Royal Warrior": ("dragon_empire",),
    "Enhanced Warbound": (
        "giant_tribes_war_disciples",
        "war_disciples",
        "rift_daemons_of_war",
    ),
    "Enhanced Warbound Aura": (
        "war_disciples",
        "rift_daemons_of_war",
    ),
    "Increased Shooting Range": ("ratmen",),
    "Piercing Charge Buff": ("common",),
    "Piercing Marksman": (
        "havoc_dwarves",
        "kingdom_of_angels",
        "orcs",
        "vampiric_undead",
    ),
    "Quick Throw": (
        "dragon_empire",
        "duchies_of_vinci",
        "dwarves",
        "ratmen",
    ),
    "Versatile Warrior": ("common",),
    "Versatile Warrior Aura": ("human_empire", "saurians"),
    "Versatile Warrior Buff": ("kingdom_of_angels",),
}


def _load(path):
    return json.loads(Path(path).read_text(encoding="utf-8"))


def _active_rule_row(entry, epoch):
    current = entry
    while isinstance(current.get("next"), dict):
        nxt = current["next"]
        since = nxt.get("since_epoch")
        if since is None or since <= epoch:
            current = nxt
            continue
        break
    since = current.get("since_epoch")
    if since is not None and since > epoch:
        return None
    return current


def _map_sections(system_map):
    yield "common", system_map.get("common", {})
    for folder, section in system_map.get("factions", {}).items():
        yield folder, section


def _live_rule_names():
    system_map = _load(AOFR_RULES)
    return {
        name
        for _, section in _map_sections(system_map)
        for name, entry in section.items()
        if isinstance(entry, dict) and _active_rule_row(entry, AOF_EPOCH) is not None
    }


def _core_rule_name_source(name):
    needle = '"%s"' % name
    for path in sorted(CORE_SRC.rglob("*.rs")):
        if "tests" in path.relative_to(CORE_SRC).parts:
            continue
        for line in path.read_text(encoding="utf-8").splitlines():
            if needle in line.split("//", 1)[0]:
                return True
    return False


def _disposition(name, live_names):
    if name in PLANNED:
        return "planned"
    if name in MANUAL:
        return "manual"
    if name in NOT_APPLICABLE:
        return "not applicable"
    if name in live_names:
        return "live row at epoch 216+"
    if name in DIRECT_CORE_NAMES:
        return "direct core name read"
    return "UNMATCHED"


def _aofr_folders_carrying(name):
    system_map = _load(AOFR_RULES)
    return {
        folder
        for folder, section in _map_sections(system_map)
        if name in section
    }


def _aofr_row(folder, name):
    system_map = _load(AOFR_RULES)
    if folder == "common":
        return system_map["common"].get(name)
    return system_map["factions"][folder].get(name)


def _aof_source_folder(folder):
    if folder.startswith("rift_daemons_of_"):
        return "daemons_of_" + folder[len("rift_daemons_of_"):]
    return folder


def _expected_copy_row(folder, name):
    aof = _load(AOF_RULES)
    if folder == "common":
        section = aof["common"]
    else:
        section = aof["factions"][_aof_source_folder(folder)]
    source = _active_rule_row(section[name], AOF_EPOCH)
    assert source is not None, (folder, name)
    row = {
        "primitive": source["primitive"],
        "rated": False,
        "book_version": "3.6.1",
    }
    if "params" in source:
        row["params"] = source["params"]
    row["since_epoch"] = AOF_EPOCH
    return row


FIXTURE_DATA = _load(FIXTURE)


def test_fixture_has_421_rules_and_186_raw_spell_names():
    assert len(FIXTURE_DATA["rules"]) == 421
    assert len(set(FIXTURE_DATA["rules"])) == 421
    assert len(FIXTURE_DATA["spells"]) == 186
    assert len(set(FIXTURE_DATA["spells"])) == 186
    assert len({name.strip() for name in FIXTURE_DATA["spells"]}) == 185
    assert len(EXPECTED_COPY_FOLDERS) == 20


def test_explicit_disposition_buckets_are_disjoint_and_in_the_fixture():
    buckets = [PLANNED, MANUAL, NOT_APPLICABLE, DIRECT_CORE_NAMES]
    for index, bucket in enumerate(buckets):
        assert bucket <= set(FIXTURE_DATA["rules"])
        for other in buckets[index + 1:]:
            assert not (bucket & other)


@pytest.mark.parametrize("name", FIXTURE_DATA["rules"])
def test_every_aofr_361_rule_name_has_exactly_one_disposition(name):
    disposition = _disposition(name, _live_rule_names())
    assert disposition != "UNMATCHED", (
        "%s: no live aofr map row at epoch 216+, direct core reader, or explicit disposition"
        % name
    )
    expected_folders = EXPECTED_COPY_FOLDERS.get(name)
    if expected_folders is None:
        return
    assert _aofr_folders_carrying(name) == set(expected_folders), name
    for folder in expected_folders:
        assert _aofr_row(folder, name) == _expected_copy_row(folder, name), (name, folder)


@pytest.mark.parametrize("name", sorted(DIRECT_CORE_NAMES))
def test_direct_core_name_stands_in_core_and_has_no_live_row(name):
    assert _core_rule_name_source(name), (
        "%s is in DIRECT_CORE_NAMES but does not stand as a rule name in core/nml-core/src" % name
    )
    assert name not in _live_rule_names(), (
        "%s has a live aofr row at epoch 216+ and must leave DIRECT_CORE_NAMES" % name
    )


def test_every_aofr_361_spell_name_has_an_epoch_217_row():
    spells_map = _load(AOFR_SPELLS)
    next_names = set()
    for faction in spells_map["factions"].values():
        nxt = faction.get("next") or {}
        assert nxt.get("since_epoch") == SPELL_EPOCH
        next_names.update(spell["name"] for spell in nxt.get("spells", []))
    fixture_names = {name.strip() for name in FIXTURE_DATA["spells"]}
    assert fixture_names == next_names


def test_every_aofr_granted_name_resolves_to_a_known_rule():
    system_map = _load(AOFR_RULES)
    known = set(FIXTURE_DATA["rules"])
    for _, section in _map_sections(system_map):
        known.update(section)
    missing = set()
    for _, section in _map_sections(system_map):
        for name, entry in section.items():
            stack = [entry]
            while stack:
                row = stack.pop()
                if not isinstance(row, dict):
                    continue
                params = row.get("params") or {}
                for key in ("grants_rule", "grants"):
                    if key in params:
                        target = params[key]
                        if target not in known and target not in DIRECT_GRANT_TARGETS:
                            missing.add((name, key, target))
                if isinstance(row.get("next"), dict):
                    stack.append(row["next"])
    assert not missing, sorted(missing)


def test_every_aofr_spell_granted_name_has_a_live_row_at_216():
    live = _live_rule_names()
    missing = set()

    def walk(node):
        if isinstance(node, dict):
            target = node.get("grants_rule")
            if isinstance(target, str) and target and target not in live:
                missing.add(target)
            for value in node.values():
                walk(value)
        elif isinstance(node, list):
            for value in node:
                walk(value)

    walk(_load(AOFR_SPELLS))
    assert not missing, "spell-granted names without a live aofr row at epoch 216+: %s" % sorted(missing)


def test_aofr_rule_and_spell_factions_match_and_spell_classes_are_known():
    rules_map = _load(AOFR_RULES)
    spells_map = _load(AOFR_SPELLS)
    assert set(rules_map["factions"]) == set(spells_map["factions"])
    assert len(rules_map["factions"]) == 40
    for folder, faction in spells_map["factions"].items():
        for bucket in (faction.get("spells", []), (faction.get("next") or {}).get("spells", [])):
            for spell in bucket:
                assert spell.get("effect", {}).get("kind") in SPELL_EFFECT_KINDS, (folder, spell.get("name"))
                assert spell.get("status") in SPELL_STATUSES, (folder, spell.get("name"))
