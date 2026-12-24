"""Self-play reads a unit's rules as the table does while a game runs (rules version 199, EPOCH_199_MARK_GRANTS).

* The Charge inches of every unit reach the core (GF Rapid Charge / Rapid Rush and their kin, army books 3.6.1): the core's
  own list of actions offers a Charge as far as the list import's Charge band says, for every such rule of all four systems.
* A unit picked for a skirmish aura moves and tests morale with the rule, and loses it for good when the bearer falls."""
import json
import sys
from pathlib import Path

import pytest

sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "python"))
import list_to_profile as l2p  # noqa: E402
import selfplay as sp  # noqa: E402

REPO = Path(__file__).resolve().parents[4]
FIX = Path(__file__).resolve().parent / "fixtures" / "aofs_aura"
EPOCH = 199  # EPOCH_199_MARK_GRANTS (core/nml-core/src/acts.rs)
BEARER, PICKED = "p1_1_MhIwX30", "p1_2_wWfmdi2"
LISTS = {"gf": 72, "aof": 72, "gff": 48, "aofs": 48}


class _Stop(Exception):
    pass


def _play(epoch, monkeypatch, on_round, rules=None):
    """The game of the aura fixture. `on_round(core, state, round_no)` sees each round's start: it may hand back a changed
    state, or stop the game; `rules(unit)` changes each unit of the lists as it is read."""
    play_round, load = sp._play_round, sp.load_army

    def spy(core, state, opener, rng, log, round_no, **kw):
        return play_round(core, on_round(core, state, round_no) or state, opener, rng, log, round_no, **kw)

    def load_with(path, player, *a):
        units = load(path, player, *a)
        for u in units:
            if rules is not None:
                rules(u)
        return units
    monkeypatch.setattr(sp, "_play_round", spy)
    monkeypatch.setattr(sp, "load_army", load_with)
    return sp.play_game(1, FIX / "beastmen_300.json", FIX / "havoc_dwarves_300.json", REPO, FIX, dice="table", rules_epoch=epoch)


def _charge_rows():
    """Every rule of the four books that changes a move band."""
    rows = []
    for system in LISTS:
        for faction, rules in json.loads((REPO / f"assets/solo/rules_mechanics_{system}.json").read_text())["factions"].items():
            for rule in rules:
                with l2p._rules_alias_epoch(EPOCH):
                    bands = l2p._move_bands([rule], system, faction, EPOCH)
                if bands != {"advance": 6.0, "rush": 12.0}:
                    rows.append((system, faction, rule, bands))
    return rows


def _longest_charge(core, state, unit, foe, bands):
    """The longest whole gap in inches at which the core's list of actions of `unit` holds a Charge at `foe`."""
    best = 0
    for gap in range(6, 26):
        plain = state.plain()
        for key, u in plain["units"].items():
            u["positions"] = [[x - 3.0, y, z - 3.0] for x, y, z in u["positions"]]
        for key, z in ((unit, 0.0), (foe, gap * sp.IN2M)):
            u = plain["units"][key]
            u["positions"] = [[i * 0.03, 0.0, z] for i in range(len(u["positions"]))]
        plain["units"][unit]["bands"] = bands
        if any(a.get("charge") for a in core.candidates(core.state_of(plain), unit)):
            best = gap
    return best


def test_the_core_charges_as_far_as_each_rule_says(monkeypatch):
    rows = _charge_rows()
    named = {rule for _s, _f, rule, _b in rows}
    assert {"Rapid Charge", "Rapid Charge Aura", "Rapid Rush", "Lustbound", "Royal Legion", "Reach Hunt", "Highborn"} <= named
    assert {system for system, *_ in rows} == set(LISTS)
    reach = {}

    def look(core, state, _round_no):
        foe = next(k for k, u in state.plain()["units"].items() if u["player"] == 2)
        for _s, _f, _rule, bands in rows:
            key = tuple(bands.items())
            if key not in reach:
                reach[key] = _longest_charge(core, state, PICKED, foe, bands)
        plain = _longest_charge(core, state, PICKED, foe, {"advance": 6.0, "rush": 12.0})
        reach["plain"] = plain
        raise _Stop
    with pytest.raises(_Stop):
        _play(EPOCH, monkeypatch, look)
    # The probe measures from the first model's centre: the plain unit's 12 inches give the offset for every other band.
    offset = reach["plain"] - 12
    wrong = [(s, f, r, b, reach[tuple(b.items())]) for s, f, r, b in rows if reach[tuple(b.items())] != int(b.get("charge", b["rush"])) + offset]
    assert wrong == [], f"{len(wrong)} of {len(rows)} rules"


@pytest.mark.parametrize("epoch, charge", [(EPOCH, 16.0), (EPOCH - 1, None)])
def test_the_charge_inches_enter_the_game_from_199(monkeypatch, epoch, charge):
    seen = {}

    def bands(u):
        if u["unit_id"] == BEARER:
            u["move_bands"] = {"advance": 6.0, "rush": 12.0, "charge": 16.0}

    def look(_core, state, _round_no):
        seen.update({k: u["bands"].get("charge") for k, u in state.plain()["units"].items()})
        raise _Stop
    with pytest.raises(_Stop):
        _play(epoch, monkeypatch, look, bands)
    assert seen.pop(BEARER) == charge
    assert set(seen.values()) == {None}, "a unit whose Charge is its Rush carries no key of its own"


@pytest.mark.parametrize("marks, inches", [({}, (7, 13)), ({"cmd_bearer": -1}, (6, 12))])
def test_the_musicians_inch_lives_with_its_bearer(monkeypatch, marks, inches):
    """AoF: Skirmish Core Rules v3.6.1 p.2, Musician: one inch more on move actions while its bearer lives. The core takes the inch
    back when the bearer dies, so the bands of the list must hold it."""
    moved = []

    def musician(u):
        if u["unit_id"] == PICKED:
            u["special_rules"] = [*u["special_rules"], "Musician"]
            u["move_bands"] = l2p._move_bands(u["special_rules"], u["game_system"], u["faction_folder"], EPOCH)

    def look(core, state, _round_no):
        plain = state.plain()
        for u in plain["units"].values():
            u["positions"] = [[x - 3.0, y, z - 3.0] for x, y, z in u["positions"]]
        plain["units"][PICKED].update(marks, positions=[[0.0, 0.0, 0.0]])
        for kind in (1, 2):  # Advance, Rush
            after = core.resolve(core.state_of(plain), {"unit": PICKED, "kind": kind, "dest": [0.0, 0.0, 1.0]})
            moved.append(round(after.plain()["units"][PICKED]["positions"][0][2] / sp.IN2M, 2))
        raise _Stop
    with pytest.raises(_Stop):
        _play(EPOCH, monkeypatch, look, musician)
    assert tuple(moved) == inches


@pytest.mark.parametrize("system, faction, rules, inches", [
    ("gf", "high_elf_fleets", ["Enhanced Highborn"], (6, 12, 14)),
    ("gff", "lust_disciples", ["Lustbound"], (7, 14, 14)),
    ("aof", "mummified_undead", ["Enhanced Royal Legion Aura", "Enhanced Royal Legion"], (6, 12, 14)),
    ("gf", "alien_hives", ["Rapid Charge Aura", "Rapid Charge"], (6, 12, 16)),
    ("gff", "battle_brothers", ["Rapid Rush Aura", "Rapid Rush"], (6, 18, 12)),
    ("gff", "battle_brothers", ["Rapid Rush (aura)"], (6, 18, 12)),
    ("gf", "human_defense_force", ["Musician"], (7, 13, 13)),
    ("gf", "human_defense_force", [], (6, 12, 12)),
])
def test_the_list_gives_the_inches_the_table_gives(system, faction, rules, inches):
    """Army books 3.6.1: the edition in force, an aura and the rule it gives counted once, the Musician's inch. The walk over
    every rule row against the table itself is `core_captured_bands_test.gd`."""
    bands = l2p._move_bands(rules, system, faction, EPOCH)
    assert (bands["advance"], bands["rush"], bands.get("charge", bands["rush"])) == inches


def _with_aura(faction, aura):
    """The fixture's bearer carries `aura` of `faction` in place of its own."""
    def rules(u):
        if u["unit_id"].startswith("p1_"):
            u["faction_folder"] = faction
            u["special_rules"] = [r.replace("Piercing Assault", aura) for r in u["special_rules"]]
    return rules


@pytest.mark.parametrize("faction, aura, bonus, charge", [("ogres", "Bravery", 1, None), ("crazed_zealots", "Rapid Charge", 0, 16.0)])
def test_a_picked_unit_loses_the_rule_for_good_when_the_bearer_falls(monkeypatch, faction, aura, bonus, charge):
    read = {}

    def look(core, state, round_no):
        plain = state.plain()
        u = plain["units"][PICKED]
        read[round_no] = (u["morale_bonus"], u["bands"].get("charge"), f"{aura} (aura)" in (u.get("prof") or {}).get("special_rules", []))
        if round_no == 2:
            plain["units"][BEARER].update(alive=0, positions=[], wounds=[], radii=[])
            return core.state_of(plain)
        return None
    res = _play(EPOCH, monkeypatch, look, _with_aura(faction, aura))
    assert res["rounds_played"] == 4, "the game goes on after the loss"
    assert read[1] == read[2] == (bonus, charge, True)
    assert read[3] == read[4] == (0, None, False)


@pytest.mark.parametrize("epoch, kept", [(EPOCH, True), (EPOCH - 1, False)])
def test_a_picked_unit_in_reserve_keeps_the_rule_when_the_bearer_falls(monkeypatch, epoch, kept):
    """AoF: Skirmish army books 3.6.1, picking auras: only picked units that are deployed lose the rule. The bearer falls in
    round 2 while the second picked unit waits in reserve; that unit arrives in round 3 and has the rule in round 4 too. A
    recorded game below 199 plays on as it was played: every picked unit loses it."""
    other, holds, morale, stood = [], {}, {}, {}

    def look(core, state, round_no):
        plain = state.plain()
        units = plain["units"]
        holders = [k for k, u in units.items() if "Bravery (aura)" in (u.get("prof") or {}).get("special_rules", [])]
        if round_no == 1:
            other.extend(k for k in holders if k != PICKED)
        u = units[other[0]]
        holds[round_no] = (PICKED in holders, other[0] in holders)
        morale[round_no] = u["morale_bonus"]
        if round_no == 2:
            units[BEARER].update(alive=0, positions=[], wounds=[], radii=[])
            stood.update({k: u[k] for k in ("alive", "positions", "wounds", "radii")})
            u.update(dormant=True, dormant_models=u["alive"], dormant_wounds=list(u["wounds"]), earliest_arrival_round=9,
                     alive=0, positions=[], wounds=[], radii=[])
        elif round_no == 3:
            assert u["dormant"], "still in reserve"
            u.update(stood, dormant=False)
        else:
            return None
        return core.state_of(plain)
    _play(epoch, monkeypatch, look, _with_aura("ogres", "Bravery"))
    assert len(other) == 1, "the aura picks two units"
    assert holds[1] == holds[2] == (True, True)
    assert holds[3] == holds[4] == (False, kept)
    if epoch == EPOCH:
        assert set(morale.values()) == {1}, "and it tests its morale with the rule"


def test_a_grant_that_went_is_taken_out_of_the_header_reading():
    profiles = {"b": {"special_rules": ["Fast", "Bravery (aura)"], "tough": 1, "caster_value": 0}}
    plain = {"units": {"b": {}, "spawned": {}}}
    sp._write_aura_prof(plain, profiles, {"b": []})
    assert plain["units"]["b"]["prof"]["special_rules"] == ["Fast"]
    assert plain["units"]["spawned"] == {}, "a unit born in the game has no list profile"


@pytest.mark.parametrize("epoch, inches", [(EPOCH, {"advance": 7.0, "rush": 13.0, "charge": 17.0}), (EPOCH - 1, {"advance": 6.0, "rush": 12.0, "charge": 16.0})])
def test_a_unit_that_splits_off_moves_at_the_version_of_its_game(tmp_path, monkeypatch, epoch, inches):
    """A unit born from Split is read when the game starts, from the army book: by the rules version of that game."""
    child = {"id": "mob", "name": "Mob", "quality": 5, "defense": 5, "size": 4, "equipment": [],
             "specialRules": [{"name": "Musician"}, {"name": "Rapid Charge"}]}
    (tmp_path / "gf").mkdir()
    (tmp_path / "gf" / "book.json").write_text(json.dumps({"name": "Book", "units": [child]}))
    parent = {"id": "brood", "selectionId": "s1", "name": "Brood", "quality": 4, "defense": 4, "size": 3, "weapons": [],
              "rules": [{"name": "Split(Mob [4])"}], "armyId": "book"}
    army = tmp_path / "gf_alien_hives_1000.json"
    army.write_text(json.dumps({"gameSystem": "gf", "units": [parent]}))
    monkeypatch.setenv("NML_ARMY_BOOKS_DIR", str(tmp_path))
    monkeypatch.setattr(l2p, "_BOOK_CACHE", {})
    real, seen = sp.spawn_profiles_from_list, []

    def splits(_path, player, *version):  # the game reads its two lists; both hold the splitting unit here
        seen.extend(p["move_bands"] for p in real(army, player, *version).values())
        if player == 2:
            raise _Stop
        return {}
    monkeypatch.setattr(sp, "spawn_profiles_from_list", splits)
    with pytest.raises(_Stop):
        _play(epoch, monkeypatch, lambda *_a: None)
    assert seen == [inches, inches]
