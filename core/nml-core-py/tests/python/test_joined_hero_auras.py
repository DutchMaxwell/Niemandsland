"""GF / AoF army books 3.6.1: "<X> Aura" gives X to its bearer and the bearer's unit. Where a book knows the rule under the
aura's name only, the members of a joined unit read it under that name in self-play as on the table
(`joined_auras::joined_aura_rules`), and their move bands follow."""
import copy
from pathlib import Path

import nml_core
import pytest
import selfplay
from list_to_profile import _move_bands

E = nml_core.EPOCH_199_MARK_GRANTS


def unit(system, faction, rules, epoch):
    return {"special_rules": list(rules), "game_system": system, "faction_folder": faction,
            "move_bands": _move_bands(list(rules), system, faction, epoch)}


def joined(system, faction, aura, epoch, bearer="hero"):
    """A plain host and its Hero, `bearer` with the aura; the import gave both the bare rule."""
    bare = aura.removesuffix(" Aura")
    own = {"host": [bare], "hero": ["Hero", bare]}
    own[bearer].insert(0, aura)
    profiles = {key: unit(system, faction, rules, epoch) for key, rules in own.items()}
    before = copy.deepcopy(profiles)
    selfplay._read_joined_auras(profiles, {"host": ["hero"], "hero": []}, epoch)
    return profiles, before


@pytest.mark.parametrize("system,faction", [("gf", "eternal_dynasty"), ("gf", "saurian_starhosts"), ("aof", "goblins"), ("aof", "saurians")])
def test_the_unit_charges_with_its_hero(system, faction):
    profiles, before = joined(system, faction, "Rapid Charge Aura", E)
    assert before["host"]["move_bands"].get("charge") is None
    assert profiles["host"]["special_rules"] == ["Rapid Charge Aura"]
    assert profiles["host"]["move_bands"] == {"advance": 6.0, "rush": 12.0, "charge": 16.0}
    assert profiles["hero"] == before["hero"]


def test_a_hero_reads_the_aura_of_its_unit():
    profiles, before = joined("gf", "dao_union", "Increased Shooting Range Aura", E, bearer="host")
    assert profiles["hero"]["special_rules"] == ["Hero", "Increased Shooting Range Aura"]
    assert profiles["host"] == before["host"]


@pytest.mark.parametrize("faction,epoch", [("eternal_dynasty", E - 1), ("alien_hives", E)])
def test_a_recorded_game_and_a_book_with_both_names_keep_their_reading(faction, epoch):
    profiles, before = joined("gf", faction, "Rapid Charge Aura", epoch)
    assert profiles == before


class _Stop(Exception):
    pass


@pytest.mark.parametrize("hero_attach,charge", [("table", 16.0), ("join", 16.0), ("off", None)])
def test_a_whole_game_starts_with_the_reading(monkeypatch, hero_attach, charge):
    """The charge inches the core holds for the unit at the start of round 1, where the list's Heroes join and where not."""
    repo, bank = Path(__file__).resolve().parents[4], Path(__file__).resolve().parent / "fixtures" / "aofs_aura"
    lists = [repo / "test" / "fixtures" / name for name in ("card_list_gf_custodian_brothers_1000.json", "aura_roster/fixture_gf_list.json")]
    load, pair, charges = selfplay.load_army, [], {}

    def load_with(path, player, *args):
        units = {u["unit_id"]: u for u in load(path, player, *args)}
        if player == 1:
            chosen = selfplay.load_selections(path, player, E)
            hero, host_selection = next((key, join) for key, (_own, join) in chosen.items() if join)
            pair.extend([next(key for key, (own, _join) in chosen.items() if own == host_selection), hero])
            for key, rules in zip(pair, (["Rapid Charge"], ["Hero", "Rapid Charge Aura", "Rapid Charge"])):
                units[key].update(unit("gf", "eternal_dynasty", rules, E))
        return list(units.values())

    def look(_core, state, *_args, **_kw):
        charges.update({key: u["bands"].get("charge") for key, u in state.plain()["units"].items()})
        raise _Stop
    monkeypatch.setattr(selfplay, "load_army", load_with)
    monkeypatch.setattr(selfplay, "_play_round", look)
    with pytest.raises(_Stop):
        selfplay.play_game(1, *lists, repo, bank, dice="table", rules_epoch=E, hero_attach=hero_attach)
    assert [charges[key] for key in pair] == [charge, 16.0]
