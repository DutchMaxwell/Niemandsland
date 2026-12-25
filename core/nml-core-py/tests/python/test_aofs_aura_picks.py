"""A skirmish "<X> Aura" reaches its bearer's unit and up to two friendly units picked before the start of the game (AoF:
Skirmish / Firefight army books, 3.6.1; pending epoch 111). Self-play picks once at deployment end (the two nearest placed
living friends, as the table auto-fills), hands each picked unit "<X> (aura)" through its `prof` block, and drops it once
the bearer's chain has fallen (`nml_core.drop_fallen_aura_grants`, unit-tested in the core).
The golden: a Goblin list played as `beastmen` (self-play takes the faction from the list FILE NAME) whose Goblin Leader
carries "Piercing Assault Aura" (an aofs catalogue row with aura_expand / max_picks 3), against Havoc Dwarves, banked
48 x 48 tier board 1, seed 1, table dice. At 110 nothing picks; at 111 the Leader picks two units and the game moves.
With the picks switched off, 111 plays the 110 game - so the picks are what moves it."""
import json
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "python"))

import nml_core  # noqa: E402
import selfplay as sp  # noqa: E402

REPO = Path(__file__).resolve().parents[4]
FIX = Path(__file__).resolve().parent / "fixtures" / "aofs_aura"
#: unknown_rules allowed only with a ticket id: encoder vocabulary gaps, not rules gaps.
ALLOWED_UNKNOWN = {"Parry": "#3971"}
DIGESTS = {
    110: "73e0573bc7ee7e0777be1fd0ebf0eb47a25ebb6a302e7f4ce5dd77761602d7bb",
    # #4080 (vocab v10): "<X> (aura)" folds onto X's base slot instead of landing in unknown_rules.
    111: "09544256488cff1d4adba55cca0e6419d5ad19b91c35a1fdda0b2726bbc81a70",
}


def _play(epoch, monkeypatch=None, seen=None):
    if seen is not None:
        orig = sp._aura_picks_at_deploy
        monkeypatch.setattr(sp, "_aura_picks_at_deploy", lambda core, plain, fixed=None: seen.setdefault("picks", orig(core, plain, fixed)))
    res = sp.play_game(1, FIX / "beastmen_300.json", FIX / "havoc_dwarves_300.json", REPO, FIX, dice="table", rules_epoch=epoch)
    assert res["rounds_played"] == 4
    assert res["dice_tally"].get("unported_acts", 0) == 0, res["dice_tally"]
    assert [n for n in res["unknown_rules"] if n not in ALLOWED_UNKNOWN] == []
    return sp.result_digest(res)


def test_the_aura_picks_at_111_and_the_game_moves(monkeypatch):
    seen = {}
    assert _play(111, monkeypatch, seen) == DIGESTS[111]
    assert seen["picks"] == {"p1_1_MhIwX30": {"Piercing Assault Aura": ["p1_0_voUEnj5", "p1_2_wWfmdi2"]}}, "the two nearest"
    seen.clear()
    assert _play(110, monkeypatch, seen) == DIGESTS[110]
    assert seen["picks"] == {}, "below the epoch nothing picks"


def test_without_the_picks_111_plays_the_110_game(monkeypatch):
    """RED witness: the 111 change in this game is the aura picks alone (an empty pick list replays 110)."""
    monkeypatch.setattr(sp, "_aura_picks_at_deploy", lambda core, plain, fixed=None: dict(fixed or {}))
    assert _play(111) == DIGESTS[110]
    assert DIGESTS[110] != DIGESTS[111]


def test_the_grants_ride_the_prof_block_of_the_unit_and_its_host():
    profiles = {k: {"special_rules": ["Hero"] if k == "h" else [], "tough": 3, "caster_value": 0, "item_grants": [],
                    "attached_hero_rules": [["Hero"]] if k == "host" else []} for k in ("a", "b", "h", "host")}
    plain = {"units": {"a": {}, "b": {}, "h": {}, "host": {"attached": ["h"]}}}
    live = sp._aura_grants_of({"a": {"Relentless Aura": ["b", "h"]}})
    assert live == {"b": ["Relentless (aura)"], "h": ["Relentless (aura)"]}
    sp._write_aura_prof(plain, profiles, live)
    assert plain["units"]["b"]["prof"]["special_rules"] == ["Relentless (aura)"]
    assert plain["units"]["b"]["prof"]["tough"] == 3, "the rest of the reading is the header's"
    assert plain["units"]["host"]["prof"]["attached_hero_rules"] == [["Hero", "Relentless (aura)"]]
    assert "prof" not in plain["units"]["a"], "the bearer's own reading stays the header's"
    quiet = {"units": {"a": {}, "b": {}}}
    sp._write_aura_prof(quiet, profiles, {"b": []})
    assert quiet == {"units": {"a": {}, "b": {}}}, "no live grant: nothing written"


def test_a_pick_in_reserve_keeps_the_grant_from_199_only():
    """The door the self-play asks before each activation: a recorded game below 199 takes the grant from every pick."""
    lines = [json.loads(x) for x in (FIX.parent / "shoot_replay" / "acts.jsonl").read_text().splitlines() if x.strip()]
    head = lines[0]
    plain = next(a for a in lines[1:] if a.get("kind") == "act")["state"]
    bearer, deployed, waiting = [k for k, u in plain["units"].items() if u["player"] == 1 and not u["attached"] and not u["attached_to"]][:1] + \
        [k for k, u in plain["units"].items() if u["player"] == 2 and not u["attached_to"]][:2]
    for key in (deployed, waiting):
        for rules in (head["profiles"][key]["special_rules"], plain["units"][key]["prof"]["special_rules"]):
            rules.append("Relentless (aura)")
    plain["units"][bearer].update(alive=0, wounds=[], radii=[], positions=[])
    plain["units"][waiting]["dormant"] = True
    picks = {bearer: {"Relentless Aura": [deployed, waiting]}}
    lost = {}
    for epoch in (198, 199):
        core = nml_core.load(str(REPO))
        core.set_header({"profiles": head["profiles"], "terrain": head.get("terrain"), "knobs": dict(head.get("knobs", {}), rules_epoch=epoch)})
        _, gone, _ = nml_core.drop_fallen_aura_grants(core.state_of(plain), picks, epoch, {})
        lost[epoch] = [key for key, _grant, _line in gone]
    assert lost == {198: [deployed, waiting], 199: [deployed]}
