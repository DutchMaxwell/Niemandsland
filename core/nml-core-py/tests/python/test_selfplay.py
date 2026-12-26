"""GATE M3-5 (NML-1073) — the Godot-free self-play harness.

Two layers, the same split `test_list_to_profile.py` uses:

  * unit tests over in-repo data only — the act fixtures the Rust gates already
    ship, plus `rng_range_godot.json`, the `randf_range` stream dumped from a
    live 4.6 engine by `tools/rng_range_fixture.gd`. These always run.

  * the CORPUS gate — whole games against `tools/core_selfplay.gd`'s own
    results, seed for seed. That corpus is Godot output living outside the repo
    (`~/selfplay_out/m3_ref_v2`, written by the recording command in
    `tools/selfplay_gate.py`'s docstring) and the AI lists come from the private
    mission tracker, so this half SKIPS wholesale when either is absent rather
    than failing a machine that never recorded it.

Three of the unit tests are RED-GREEN pairs, because each pins a change M3-5
made to the Rust core and a green assertion alone would not say the change is
load-bearing:

  * the charge-gate knob — the trainer never wires `state["charge_illegal"]`,
    so its menu carries charges the arena's gate refuses;
  * the sight refresh inside `resolve` — `BattleSim._los_clear` re-probes with
    the CURRENT centres, so a unit that just moved is seen from where it now is;
  * `randf_range` in single precision — the f64 form misses by an ULP, which is
    enough to move a deployed model into the next terrain cell.
"""

from __future__ import annotations

import inspect
import json
import os
import struct
import sys
from collections import Counter
from pathlib import Path

import pytest

import nml_core

sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "python"))
sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "tools"))

import hero_attach_gate as hag  # noqa: E402
import list_to_profile  # noqa: E402
import selfplay as sp  # noqa: E402
from list_to_profile import (  # noqa: E402
    profiles_from_army_forge_json,
    selections_from_army_forge_json,
)

REPO = Path(__file__).resolve().parents[4]
FIXTURES = REPO / "core" / "nml-core" / "tests" / "fixtures"

#: The out-of-repo halves of the corpus gate.
REF_DIR = Path(os.path.expanduser("~/selfplay_out/m3_ref_v2"))
BANK_DIR = Path(os.path.expanduser("~/selfplay_out/terrain_bank"))
LISTS = Path(os.path.expanduser(os.environ.get("NML_AI_LISTS_DIR", "")))
ARMY1 = LISTS / "robot_legions_1000.json"
ARMY2 = LISTS / "blessed_sisters_1000.json"
GATE_SEEDS = range(27, 47)

#: The v4 corpus (NML-1105 / NML-1127) — recorded by a `tools/core_selfplay.gd`
#: that builds its units through the TABLE's import path. It is a different
#: replay from `m3_ref_v2` in three ways, all of them measured, and it gets its
#: own case rather than replacing the old one: the SHIPPED loader (no
#: `LEGACY_CORE_SELFPLAY`), the SHIPPED conditional-AP EV (no `LEGACY_NO_COND_AP`,
#: both fixes are ancestors of the commit it was cut at), and `hero_attach="join"`
#: — the roster join without the activation fold, which is the game its header
#: describes. `~/ai_lists_gf` is byte-identical to `LISTS` on every list either
#: corpus uses, so the same two paths serve both.
REF_DIR_V4 = Path(os.path.expanduser("~/selfplay_out/m3_ref_v4"))
#: NML-1134 — the v5 corpus: the SAME recipe as v4, re-recorded under rule
#: vocabulary v3. Its header carries `knobs.rule_vocab_version`, so it replays
#: under the shipped vocabulary while v4 (no stamp) replays under version 2.
REF_DIR_V5 = Path(os.path.expanduser("~/selfplay_out/m3_ref_v5"))
FRESH_ORACLES = (REF_DIR_V4, REF_DIR_V5)


def _vocab_of(ref: Path, seed: int) -> int:
    """The rule-vocabulary version the corpus at `ref` was recorded under —
    `selfplay.resolve_vocab_version` over its own `acts_<seed>/acts.jsonl`, which
    is the ONE reading of that rule (`nml_core.vocab_version_of_header`)."""
    return sp.resolve_vocab_version("auto", [ref / ("acts_%d" % seed) / "acts.jsonl"])[0]


@pytest.fixture(autouse=True)
def _legacy_core_selfplay_loader():
    """NML-1098: every corpus this module gates against was recorded by
    `tools/core_selfplay.gd`, whose loader reads rule names out of upgrade LABEL
    text and never sees a list's items, item grants or auras. The trainer now
    follows the TABLE, so a seed-for-seed replay of THOSE games must ask the
    loader for THAT reading; otherwise this gate would be measuring the loader
    fix instead of the search loop, and the fix has its own gate in
    `tools/loader_gate.py`."""
    before = list_to_profile.LEGACY_CORE_SELFPLAY
    list_to_profile.LEGACY_CORE_SELFPLAY = True
    yield
    list_to_profile.LEGACY_CORE_SELFPLAY = before


#: NML-1103 replay switch, NOT a game knob — the sibling of `LEGACY_PREFIX_RULES`
#: and `list_to_profile.LEGACY_CORE_SELFPLAY` for the conditional-AP family.
#: `AiEv.stamp_conditional_ap` was never called in the sim path when this corpus
#: was cut, so its search valued Shatter / Tear / Disintegrate / Melee Slayer /
#: Piercing Assault / Piercing Hunter at their PRINTED AP while the table
#: resolved them with the bonus (main.gd:6319). Replaying those games against the
#: fixed EV would measure the fix, not the search loop this gate pins. Neither
#: reading is game-true forever: re-record after NML-1105 and the flag retires.
LEGACY_NO_COND_AP = True


@pytest.fixture(autouse=True)
def _legacy_no_cond_ap():
    nml_core.set_legacy_no_cond_ap(LEGACY_NO_COND_AP)
    yield
    nml_core.set_legacy_no_cond_ap(False)



def read_acts(name: str):
    lines = [json.loads(l) for l in open(FIXTURES / name, encoding="utf-8")]
    return lines[0], lines[1:]


# ------------------------------------------------------------------- dice ---


def test_the_rng_reproduces_godots_randf_range_stream():
    """`nml_core.Rng` is the generator the harness holds across a whole game;
    `randf_range` is the draw `_deploy_zone` makes twice per unit. Same fixture
    the Rust GATE R2 reads, asked through the seam this time."""
    raw = json.loads((FIXTURES / "rng_range_godot.json").read_text())
    checked = 0
    for seed_s, block in raw.items():
        rng = nml_core.Rng(int(seed_s))
        for name, lo, hi in (("randf_range_m3_3", -3.0, 3.0), ("randf_range_1_9", 1.0, 9.0)):
            for i, want in enumerate(block[name]):
                got = rng.randf_range(lo, hi)
                assert got == want, "%s %s[%d]: %r != %r" % (seed_s, name, i, got, want)
                checked += 1
        assert rng.state == block["state"], "seed %s: post-draw state" % seed_s
    assert checked == 3000
    print("randf_range: %d/%d draws exact across %d seeds" % (checked, checked, len(raw)))


def test_red_the_double_precision_randf_range_misses_the_stream():
    """RED half: the same draw with the multiply-add in f64 — one rounding
    instead of two. It agrees for a while and then does not, which is why the
    gate above compares exactly instead of within a tolerance."""
    raw = json.loads((FIXTURES / "rng_range_godot.json").read_text())
    wrong = 0
    for seed_s, block in raw.items():
        rng = nml_core.Rng(int(seed_s))
        for name, lo, hi in (("randf_range_m3_3", -3.0, 3.0), ("randf_range_1_9", 1.0, 9.0)):
            for want in block[name]:
                if rng.randf() * (hi - lo) + lo != want:
                    wrong += 1
    assert wrong > 0, "the f64 form must miss recorded draws, or the gate proves nothing"
    print("RED (randf_range in f64): %d/3000 draws wrong" % wrong)


def test_the_live_generator_is_the_one_the_caller_keeps():
    """`resolve_stochastic_rng` advances the CALLER's generator, which is what
    lets one dice stream run across a whole game (`tools/core_selfplay.gd`
    passes the game `rng` to every played resolve). Its first call must agree
    with the per-call-seed form, and the generator must have moved."""
    header, acts = read_acts("acts_25.jsonl")
    core = nml_core.load(str(REPO))
    core.set_header(header)
    act = acts[0]
    state = core.state_of(act["state"])
    action = act["pick"]["action"]

    rng = nml_core.Rng(4242)
    live = core.resolve_stochastic_rng(state, action, rng)
    seeded = core.resolve_stochastic(state, action, 4242)
    assert live.plain() == seeded.plain()

    # And it must ADVANCE: the same generator handed two activations in a row
    # must give the second one different dice from a freshly seeded one. Not
    # every activation rolls (a resolve only flips a coin for a fractional
    # wound remainder), so this walks the corpus until one does.
    advanced = False
    for a in acts:
        st = core.state_of(a["state"])
        r = nml_core.Rng(4242)
        before = r.state
        core.resolve_stochastic_rng(st, a["pick"]["action"], r)
        if r.state != before:
            advanced = True
            break
    assert advanced, "no recorded activation drew a die — the seam is untested"


# -------------------------------------------------------------- deployment ---


def test_deploy_zone_draws_two_values_per_unit_and_lays_models_five_wide():
    """`_deploy_zone` core_selfplay.gd:593-606 — x jitter then z spot, per unit,
    in list order; models 5 to a row at 1" spacing."""
    units = [{"model_count": 7}, {"model_count": 1}]
    rng = nml_core.Rng(27)
    want = [rng.randf_range(-3.0, 3.0), rng.randf_range(1.0, 9.0),
            rng.randf_range(-3.0, 3.0), rng.randf_range(1.0, 9.0)]

    rng = nml_core.Rng(27)
    pos = sp.deploy_zone(units, -24.0, 12.0, rng)
    assert [len(p) for p in pos] == [7, 1]
    # x0 = (-36 + 8) + 56 * (i + 0.5) / n: -14.0 for unit 0 of two, 14.0 for unit 1
    for u, (x0, jitter, spot) in enumerate(((-14.0, want[0], want[1]), (14.0, want[2], want[3]))):
        bx, bz = x0 + jitter, -24.0 + spot
        for m in range(len(pos[u])):
            assert pos[u][m][0] == sp.f32((bx + float(m % 5)) * sp.IN2M)
            assert pos[u][m][1] == 0.0
            assert pos[u][m][2] == sp.f32((bz + float(m // 5)) * sp.IN2M)
    # the sixth model starts the second row, one inch back and back at x offset 0
    assert pos[0][5][0] == pos[0][0][0]
    assert pos[0][5][2] == sp.f32((-24.0 + want[1] + 1.0) * sp.IN2M)


def test_the_arena_placement_runs_at_the_records_own_epoch(monkeypatch, tmp_path):
    """`_deploy_arena` handed the placement bindings no `rules_epoch`, so
    `deploy_side` / `deploy_interleaved` ran every placement gate at the LIVE
    epoch (lib.rs `unwrap_or(CURRENT_RULES_EPOCH)`) and a replay re-deployed an
    old corpus the new way: #1048's large-base respot parted the Gen-0 teacher
    corpus (epoch 0) at its first activation. A spy on both bindings, stopped
    before the finish: the epoch the caller passes is the epoch placement sees."""

    class Stop(Exception):
        pass

    seen = []

    def spy(*_args, **kwargs):
        seen.append(kwargs.get("rules_epoch"))
        raise Stop

    monkeypatch.setattr(sp.nml_core, "deploy_side", spy)
    monkeypatch.setattr(sp.nml_core, "deploy_interleaved", spy)
    monkeypatch.setattr(sp, "deploy_unit_specs", lambda _data, _faction, _slot, _epoch=None: ([], {}))
    army = tmp_path / "robot_legions_1000.json"
    army.write_text("{}", encoding="utf-8")
    for interleave in (False, True):
        with pytest.raises(Stop):
            sp._deploy_arena(7, [], [], army, army, None, [], 1, interleave, rules_epoch=5)
    assert seen == [5, 5]


def test_the_deployment_stream_is_the_games_own():
    """Deployment draws BEFORE the opener roll-off, from the same generator —
    so a harness that seeded a private one for deployment would hand the roll-off
    different dice. Pinned as the draw COUNT: 2 per unit, both sides, then two
    `randi_range(1, 6)`."""
    rng = nml_core.Rng(27)
    sp.deploy_zone([{"model_count": 1}] * 3, -24.0, 12.0, rng)
    sp.deploy_zone([{"model_count": 1}] * 2, 12.0, 12.0, rng)
    after_deploy = rng.state
    rng.randi_range(1, 6)
    rng.randi_range(1, 6)
    assert rng.state != after_deploy

    fresh = nml_core.Rng(27)
    for _ in range(5):
        fresh.randf_range(-3.0, 3.0)
        fresh.randf_range(1.0, 9.0)
    assert fresh.state == after_deploy, "deployment must consume exactly 2 draws per unit"


# ----------------------------------------------------------------- capture ---


TINY_LIST = {
    "gameSystem": "gf",
    "units": [
        {
            "id": "a",
            "selectionId": "sa",
            "name": "Scout",
            "quality": 4,
            "defense": 4,
            "size": 2,
            "rules": [{"label": "Tough(3)", "name": "Tough", "rating": 3}],
            "weapons": [{"name": "Rifle", "range": 24, "attacks": 1, "count": 1}],
        }
    ],
}


def test_capture_produces_a_state_the_core_reads_back_unchanged():
    """`_capture` writes exactly the plain dict `Core.state_of` consumes — and
    `plain()` hands it back with the same numbers. A field this port forgot
    would show up as a missing key on the way out."""
    profiles = profiles_from_army_forge_json(TINY_LIST, "robot_legions", 1)
    units = list(profiles.values())
    core = nml_core.load(str(REPO))
    header, _ = read_acts("acts_25.jsonl")
    core.set_header({"profiles": profiles, "terrain": header["terrain"], "knobs": sp.TRAINER_KNOBS})
    board = nml_core.board(header["terrain"])
    rng = nml_core.Rng(1)
    pos = sp.deploy_zone(units, -24.0, 12.0, rng)
    plain = sp.capture(units, pos, core.capture_reads(), board, [[0.0, 0.0, 0.0]])

    state = core.state_of(plain)
    back = state.plain()
    for key, want in plain["units"].items():
        got = back["units"][key]
        for field, value in want.items():
            assert got[field] == value, "%s.%s: %r != %r" % (key, field, got[field], value)
    assert back["los_pairs"] == plain["los_pairs"]
    assert back["round"] == 1 and back["rounds_total"] == sp.ROUNDS
    assert back["scoring"] == "end"


#: D4: a host, the HERO that joins it (`joinToUnit` with `combined` false —
#: a combined partner would be folded INTO the host instead) and a lone unit.
JOIN_LIST = {
    "gameSystem": "gf",
    "units": [
        {
            "id": "h", "selectionId": "sh", "joinToUnit": "sa", "name": "Lord",
            "quality": 3, "defense": 4, "size": 1,
            "rules": [{"label": "Hero", "name": "Hero"}],
            "weapons": [{"name": "Blade", "range": 0, "attacks": 3, "count": 1}],
        },
        TINY_LIST["units"][0],
        {
            "id": "b", "selectionId": "sb", "name": "Lone", "quality": 4,
            "defense": 4, "size": 1, "rules": [],
            "weapons": [{"name": "Rifle", "range": 24, "attacks": 1, "count": 1}],
        },
    ],
}


def test_the_hero_attach_knob_joins_the_list_the_way_the_table_does():
    """`BattleSim.capture` battle_sim.gd:1352-1369: the hero whose
    `join_to_unit` names the host's `selection_id` becomes that host's attached
    hero, and the host's PROFILE gains the hero's rules as
    `attached_hero_rules`. RED half: at the default the same list joins nobody,
    so every `attached` is empty and no profile field moves."""
    profiles = profiles_from_army_forge_json(JOIN_LIST, "robot_legions", 1)
    units = list(profiles.values())
    selections = selections_from_army_forge_json(JOIN_LIST, 1)
    # loader order is ROSTER order: the joining hero is listed first here.
    hero, host, lone = (u["unit_id"] for u in units)
    assert selections[hero] == ("sh", "sa") and selections[host] == ("sa", "")

    attached, attached_to = sp.derive_attachment(units, selections)
    assert attached == {host: [hero], hero: [], lone: []}
    assert attached_to == {host: "", hero: host, lone: ""}

    core = nml_core.load(str(REPO))
    header, _ = read_acts("acts_25.jsonl")
    board = nml_core.board(header["terrain"])
    profiles[host]["attached_hero_rules"] = [profiles[hero]["special_rules"]]
    core.set_header({"profiles": profiles, "terrain": header["terrain"],
                     "knobs": sp.TRAINER_KNOBS})
    rng = nml_core.Rng(1)
    pos = sp.deploy_zone(units, -24.0, 12.0, rng)
    plain = sp.capture(units, pos, core.capture_reads(), board, [[0.0, 0.0, 0.0]],
                       attached, attached_to)
    assert plain["units"][host]["attached"] == [hero]
    assert plain["units"][hero]["attached_to"] == host
    assert core.state_of(plain).plain()["units"][hero]["attached_to"] == host
    assert profiles[host]["attached_hero_rules"] == [["Hero"]]

    red = sp.capture(units, pos, core.capture_reads(), board, [[0.0, 0.0, 0.0]])
    assert all(u["attached"] == [] and u["attached_to"] == "" for u in red["units"].values())


def test_hero_attach_refuses_a_mode_it_does_not_have():
    """A silently ignored mode would write a corpus whose header claims a rule
    it did not play."""
    assert sp.resolve_hero_attach("table") is True
    assert sp.resolve_hero_attach("off") is False
    with pytest.raises(ValueError):
        sp.resolve_hero_attach("Table")


def _one_model_list(plain):
    """B8's invariant: a unit on the table is ONE model list — a wound slot and
    a position per living model, `alive` their count. Returns the violators."""
    return {k: (len(u["wounds"]), len(u["positions"]), u["alive"])
            for k, u in plain["units"].items()
            if not u.get("dormant") and not len(u["wounds"]) == len(u["positions"]) == u["alive"]}


def test_the_arena_fold_hands_every_unit_only_its_own_models(tmp_path):
    """B8 (stage-0 freeze 02.10., row T_c4_L_d0_s2) — `_deploy_arena` handed the
    HOST its whole settled group (its models PLUS the joined hero's slice) while
    `capture` gives it only its own `wounds_max`: a phantom model with no wound
    slot that can never be removed. And the hero of an Ambush host kept its
    wounds with NO model on the table — the Deadly spill onto it panicked the
    core (sim.rs land_deadly_wounds). From `EPOCH_69_HERO_FOLD` the host keeps
    its own models, the hero waits dormant with its host and drops with it
    (`_place_unit_at` -> `_deploy_models`, "incl. attached heroes"). RED half:
    the epoch below replays the old split byte-identically."""
    ambush = json.loads(json.dumps(JOIN_LIST))
    ambush["units"][1]["rules"] = ambush["units"][1]["rules"] + [{"label": "Ambush", "name": "Ambush"}]
    lists = {1: JOIN_LIST, 2: ambush}
    paths = {}
    for s, data in lists.items():
        paths[s] = tmp_path / str(s) / "robot_legions_1000.json"
        paths[s].parent.mkdir()
        paths[s].write_text(json.dumps(data), encoding="utf-8")
    profiles = {s: profiles_from_army_forge_json(d, "robot_legions", s) for s, d in lists.items()}
    units = {s: list(profiles[s].values()) for s in lists}
    hero2, host2, _ = (u["unit_id"] for u in units[2])
    header, _ = read_acts("acts_25.jsonl")
    board = nml_core.board(header["terrain"])
    core = nml_core.load(str(REPO))
    core.set_header({"profiles": {**profiles[1], **profiles[2]}, "terrain": header["terrain"],
                     "knobs": sp.TRAINER_KNOBS})
    sels = {**selections_from_army_forge_json(JOIN_LIST, 1), **selections_from_army_forge_json(ambush, 2)}
    attached, attached_to = sp.derive_attachment(units[1] + units[2], sels)
    objs = [[0.0, 0.0, 0.0]]

    def deploy(epoch):
        p1, p2, reserved, _ = sp._deploy_arena(7, units[1], units[2], paths[1], paths[2], board, objs, 1,
                                               rules_epoch=epoch)
        plain = sp.capture(units[1] + units[2], p1 + p2, core.capture_reads(), board, objs, attached,
                           attached_to, reserved, {})
        return plain, reserved

    plain, reserved = deploy(nml_core.CURRENT_RULES_EPOCH)
    assert _one_model_list(plain) == {}, "unit -> (wound slots, positions, alive)"
    assert {host2, hero2} <= reserved, "the hero waits with its Ambush host: %r" % reserved
    sp._arrive_reserves(plain, core.arrival_reads(), board, objs, 1, 2)
    assert _one_model_list(plain) == {} and plain["units"][hero2]["alive"] == 1
    assert plain["units"][hero2]["ambush_arrived_round"] == plain["units"][host2]["ambush_arrived_round"] == 2

    old, reserved_old = deploy(nml_core.EPOCH_69_HERO_FOLD - 1)
    assert hero2 not in reserved_old and set(_one_model_list(old)) == {units[1][1]["unit_id"], hero2}


def test_a_game_below_the_aura_carriers_reads_kits_without_them(tmp_path, monkeypatch):
    """A list exported today names the auras a model's items lend its unit; the casualty order of an older game did not
    know them, so its kits must read as they did when it was recorded."""
    kit = {"weapons": ["Rifle"], "equipment": 1, "wounds_max": 1}
    (tmp_path / "list.kits.json").write_text(json.dumps({"units": {"0_a": [{**kit, "auras": ["Fast Aura"]}, kit]}}), encoding="utf-8")
    monkeypatch.setenv("NML_KITS_DIR", str(tmp_path))
    epoch = nml_core.EPOCH_199_MARK_GRANTS
    assert sp.kits_sidecar("list.json", 1, epoch - 1) == {"p1_0_a": [kit, kit]}
    assert sp.kits_sidecar("list.json", 1, epoch) == {"p1_0_a": [{**kit, "auras": ["Fast Aura"]}, kit]}


def test_the_tables_kits_ride_the_capture_and_the_arrival_from_their_sidecar(tmp_path, monkeypatch, capsys):
    """Tray-exact S3 (variant b): the table's per-model kits (tools/export_model_kits.gd) reach the
    trainer's plain state keyed by the import's deterministic ids, on the table at capture and on
    an Ambush arrival. A missing sidecar plays without kits, a count mismatch carries none — both
    say so on stderr. RED: main has no `kits_sidecar` and its capture writes no `kits`."""
    ambush = json.loads(json.dumps(JOIN_LIST))
    ambush["units"][1]["rules"] = ambush["units"][1]["rules"] + [{"label": "Ambush", "name": "Ambush"}]
    lists, paths = {1: JOIN_LIST, 2: ambush}, {}
    for s, data in lists.items():
        paths[s] = tmp_path / str(s) / "robot_legions_1000.json"
        paths[s].parent.mkdir()
        paths[s].write_text(json.dumps(data), encoding="utf-8")
    monkeypatch.setenv("NML_KITS_DIR", str(tmp_path / "kits"))
    assert sp.kits_sidecar(paths[1], 1) is None and "plays without kits" in capsys.readouterr().err
    (tmp_path / "kits").mkdir()
    kit = {"weapons": ["Rifle"], "equipment": 0, "wounds_max": 3}
    lone = {"weapons": ["Rifle"], "equipment": 0, "wounds_max": 1}
    (tmp_path / "kits" / "robot_legions_1000.kits.json").write_text(json.dumps(
        {"units": {"0_h": [kit, kit], "1_a": [kit, kit], "2_b": [lone]},
         "bearers": {"1_a": {"cmd_bearer": 0, "cmd_musician": 1}}}), encoding="utf-8")
    kits = {**sp.kits_sidecar(paths[1], 1), **sp.kits_sidecar(paths[2], 2)}
    # KIT-BEARER-NAME K3: the named bearers from the two-bearers epoch only
    assert sp.named_bearers(paths[1], paths[2], nml_core.EPOCH_104_TWO_BEARERS - 1) == {}
    bearers = sp.named_bearers(paths[1], paths[2], nml_core.EPOCH_104_TWO_BEARERS)
    assert bearers == {"p1_1_a": {"cmd_bearer": 0, "cmd_musician": 1}, "p2_1_a": {"cmd_bearer": 0, "cmd_musician": 1}}
    profiles = {s: profiles_from_army_forge_json(d, "robot_legions", s) for s, d in lists.items()}
    units = {s: list(profiles[s].values()) for s in lists}
    hero1, host1, lone1 = (u["unit_id"] for u in units[1])
    hero2, host2, _ = (u["unit_id"] for u in units[2])
    header, _ = read_acts("acts_25.jsonl")
    board = nml_core.board(header["terrain"])
    core = nml_core.load(str(REPO))
    core.set_header({"profiles": {**profiles[1], **profiles[2]}, "terrain": header["terrain"],
                     "knobs": sp.TRAINER_KNOBS})
    sels = {**selections_from_army_forge_json(JOIN_LIST, 1), **selections_from_army_forge_json(ambush, 2)}
    attached, attached_to = sp.derive_attachment(units[1] + units[2], sels)
    objs = [[0.0, 0.0, 0.0]]
    p1, p2, reserved, _ = sp._deploy_arena(7, units[1], units[2], paths[1], paths[2], board, objs, 1)
    plain = sp.capture(units[1] + units[2], p1 + p2, core.capture_reads(), board, objs, attached,
                       attached_to, reserved, {}, kits, bearers)
    u = plain["units"]
    assert u[host1]["kits"] == [kit, kit] and u[lone1]["kits"] == [lone]
    assert (u[host1]["cmd_bearer"], u[host1]["cmd_musician"]) == (0, 1) and "cmd_bearer" not in u[lone1]
    assert "kits" not in u[hero1] and "1 models - none carried" in capsys.readouterr().err
    assert "kits" not in u[host2] and "kits" not in u[hero2], "a reserve has no table presence"
    assert "cmd_bearer" not in u[host2], "a reserve names no bearer on the table"
    sp._arrive_reserves(plain, core.arrival_reads(), board, objs, 1, 2, kits=kits, bearers=bearers)
    assert u[host2]["kits"] == [kit, kit] and "kits" not in u[hero2], "the host's 2 back, the hero's 2 != 1"
    assert (u[host2]["cmd_bearer"], u[host2]["cmd_musician"]) == (0, 1), "the arrival names its bearers again"


def test_the_arena_fixture_carries_four_joined_heroes():
    """The gate's arena reader over an in-repo recording: `acts_25.jsonl` is a
    real arena game and its first act joins four heroes. RED half: the same
    comparison against a roster with the attachment stripped must NOT agree —
    that is exactly what `hero_attach="off"` produces."""
    header, acts = read_acts("acts_25.jsonl")
    arena = hag.arena_graph(header["profiles"], acts[0]["state"]["units"])
    joined = [g for side in arena.values() for g in side if g[2] is not None]
    assert len(joined) == 4, [g[0][0] for g in joined]
    assert all(g[3] == 1 for side in arena.values() for g in side if g[1])

    stripped = {s: [(g[0], (), None, 0) for g in arena[s]] for s in (1, 2)}
    assert any(Counter(arena[s]) != Counter(stripped[s]) for s in (1, 2))


@pytest.mark.skipif(not ARMY1.exists() or not ARMY2.exists(),
                    reason="the AI lists live in the private mission tracker")
def test_the_trainer_derives_the_arena_fixtures_attachment_graph():
    """GATE D4 in miniature: `acts_25.jsonl` was recorded from ARMY1 vs ARMY2,
    so the same two lists through the trainer's loader must produce the arena's
    attachment graph, unit for unit. RED half: at `hero_attach="off"` they
    must not."""
    header, acts = read_acts("acts_25.jsonl")
    arena = hag.arena_graph(header["profiles"], acts[0]["state"]["units"])
    units1, units2 = sp.load_army(ARMY1, 1), sp.load_army(ARMY2, 2)
    selections = dict(sp.load_selections(ARMY1, 1))
    selections.update(sp.load_selections(ARMY2, 2))
    attached, attached_to = sp.derive_attachment(units1 + units2, selections)
    by_id = {u["unit_id"]: u for u in units1 + units2}
    for u in units1 + units2:
        u["attached_hero_rules"] = [by_id[h]["special_rules"] for h in attached[u["unit_id"]]]

    got = hag.trainer_graph(units1, units2, attached, attached_to)
    for side in (1, 2):
        assert Counter(arena[side]) == Counter(got[side]), side

    red = hag.trainer_graph(units1, units2, {}, {})
    assert any(Counter(arena[s]) != Counter(red[s]) for s in (1, 2))


def test_the_round_refill_follows_the_caster_rule():
    """`_refill_round_caster_points` core_selfplay.gd:120-135 over
    `GameUnit.add_round_caster_points`: Caster(X) ACCUMULATES to a cap of 6, a
    Caster Group RESETS to its bearer count (and the trainer's bearers never
    die, so that is the full model count)."""
    caster = {"caster_value": 2, "model_count": 5, "special_rules": ["Caster(2)"]}
    unit = {"casts": 1}
    assert sp._refill_round_caster_points(unit, caster) == 2
    assert unit["casts"] == 3
    unit["casts"] = 5
    assert sp._refill_round_caster_points(unit, caster) == 1  # capped at 6
    assert unit["casts"] == sp.CASTER_POINTS_CAP

    group = {"caster_value": 5, "model_count": 5, "special_rules": ["Caster Group"]}
    unit = {"casts": 0}
    assert sp._refill_round_caster_points(unit, group) == 5
    assert unit["casts"] == 5

    plain = {"caster_value": 0, "model_count": 3, "special_rules": []}
    unit = {"casts": 0}
    assert sp._refill_round_caster_points(unit, plain) == 0


# ------------------------------------------------------- the magic telemetry ---
#
# Plan G step 12a: Python twins of test/core_selfplay_magic_stamp_test.gd, which guarded the same
# counters on `tools/core_selfplay.gd` (12b ports the rest and deletes that file). GD test -> twin:
#   ..._counts_granted_casters_and_books_for_resolving_faction -> ..._for_a_resolving_faction
#   ..._books_resolved_zero_without_a_committed_spell_map      -> ..._stays_zero_without_a_committed_spell_book
#   test_a_flat_system_prefixed_filename_resolves_its_spell_book -> test_a_flat_system_prefixed_filename_reaches_books_resolved
#   test_magic_tally_{counts_a_positive_delta_as_one_cast,ignores_an_unchanged_token_count,ignores_a_negative_delta}: same names
#   test_refill_round_caster_points_* (3): the test above already pins all three (1 -> 3, cap 6, non-caster 0)


def _caster_selection(rating: int) -> dict:
    return {"id": "wiz", "selectionId": "wiz", "name": "Wizard", "quality": 4, "defense": 4, "size": 1,
            "cost": 10, "weapons": [], "selectedUpgrades": [],
            "rules": [{"name": "Caster", "rating": rating, "label": "Caster(%d)" % rating}]}


def _grunt_selection() -> dict:
    return {"id": "gr", "selectionId": "gr", "name": "Grunts", "quality": 4, "defense": 4, "size": 5,
            "cost": 10, "weapons": [], "selectedUpgrades": [],
            "rules": [{"name": "Tough", "rating": 3, "label": "Tough(3)"}]}


def _magic_of(p1: dict, p2: dict | None = None) -> dict:
    """`_magic_init` over the rosters as `play_game` builds it: profiles from the loader, the spell
    books from a core carrying their header (`core.spell_ranges()`)."""
    profiles = {**p1, **(p2 or {})}
    core = nml_core.load(str(REPO))
    core.set_header({"profiles": profiles, "terrain": None, "knobs": dict(sp.TRAINER_KNOBS)})
    return sp._magic_init(list(profiles.values()), core.spell_ranges())


def _zero_magic() -> dict:
    return sp._magic_init([], {})


def test_magic_init_counts_granted_casters_and_books_for_a_resolving_faction():
    """A caster of a faction whose spell book is committed lands granted / casters / books_resolved on
    p1; the non-caster on p2 stays all-zero. battle_brothers fields a gf book."""
    wizard = {"gameSystem": "gf", "units": [_caster_selection(2)]}
    grunts = {"gameSystem": "gf", "units": [_grunt_selection()]}
    magic = _magic_of(
        profiles_from_army_forge_json(wizard, "battle_brothers", player=1),
        profiles_from_army_forge_json(grunts, "no_such_faction", player=2),
    )
    assert (magic["granted"]["p1"], magic["casters"]["p1"], magic["books_resolved"]["p1"]) == (2, 1, 1)
    assert (magic["granted"]["p2"], magic["casters"]["p2"], magic["books_resolved"]["p2"]) == (0, 0, 0)


def test_magic_init_books_resolved_stays_zero_without_a_committed_spell_book():
    """DISCRIMINATOR: a caster of a faction with no committed book is still a caster (tokens granted,
    counted) but books_resolved needs BOTH tokens > 0 AND a non-empty book."""
    wizard = {"gameSystem": "gf", "units": [_caster_selection(3)]}
    with pytest.warns(UserWarning, match="zero spell books"):
        magic = _magic_of(profiles_from_army_forge_json(wizard, "no_such_faction", player=1))
    assert (magic["granted"]["p1"], magic["casters"]["p1"], magic["books_resolved"]["p1"]) == (3, 1, 0)


def test_a_flat_system_prefixed_filename_reaches_books_resolved(tmp_path):
    """The boxes store lists FLAT (`gf_<faction>_<pts>.json`). The old reading keyed the faction
    `gf_battle_brothers`, no book, and every recorded game had books_resolved = 0."""
    path = tmp_path / "gf_battle_brothers_1000.json"
    path.write_text(json.dumps({"gameSystem": "gf", "units": [_caster_selection(2)]}), encoding="utf-8")
    profiles = list_to_profile.profiles_from_list(path, player=1)
    assert next(iter(profiles.values()))["faction_folder"] == "battle_brothers"
    assert _magic_of(profiles)["books_resolved"]["p1"] == 1


def test_magic_tally_counts_a_positive_delta_as_one_cast():
    magic = _zero_magic()
    sp._magic_tally(magic, "p1", 4, 2)
    assert magic["casts"] == {"p1": 1, "p2": 0}
    assert magic["tokens_spent"] == {"p1": 2, "p2": 0}


def test_magic_tally_ignores_an_unchanged_token_count():
    magic = _zero_magic()
    sp._magic_tally(magic, "p1", 2, 2)
    assert magic["casts"] == {"p1": 0, "p2": 0} and magic["tokens_spent"] == {"p1": 0, "p2": 0}


def test_magic_tally_ignores_a_negative_delta():
    """Tokens going UP (a round refill landing between the two reads) is never a cast."""
    magic = _zero_magic()
    sp._magic_tally(magic, "p1", 2, 3)
    assert magic["casts"] == {"p1": 0, "p2": 0} and magic["tokens_spent"] == {"p1": 0, "p2": 0}


# --------------------------------------------------- the two Rust seam knobs ---


def test_the_charge_gate_mode_stamps_what_the_table_stamped():
    """GATE D2 (NML-1073) in miniature, on the in-repo arena recording.

    `charge_gate="table"` has to stamp what `SoloController` stamped: for every
    act of `acts_25.jsonl` the trainer's `charge_illegal` matrix must equal the
    one the recorder read off the LIVE Callable, pair for pair. RED-GREEN: with
    the mode "off" the trainer stamps `{}`, which is what the recorder writes
    for a caller whose Callable is invalid — so the same comparison must go red
    on every recorded pair."""
    assert sp.resolve_charge_gate("table") is True
    assert sp.resolve_charge_gate("off") is False
    with pytest.raises(ValueError):
        sp.resolve_charge_gate("on")

    header, acts = read_acts("acts_25.jsonl")
    cores = {}
    for mode in sp.CHARGE_GATE_MODES:
        h = dict(header)
        h["knobs"] = dict(header.get("knobs", {}), charge_gate=sp.resolve_charge_gate(mode))
        cores[mode] = nml_core.load(str(REPO))
        cores[mode].set_header(h)

    pairs = red = 0
    for act in acts:
        want = act["charge_illegal"]
        assert want, "the recording carries no stamp — it cannot gate anything"
        assert sp.charge_illegal_stamp(cores["table"], cores["table"].state_of(act["state"])) == want
        assert sp.charge_illegal_stamp(cores["off"], cores["off"].state_of(act["state"])) == {}
        pairs += len(want)
        red += len(want)
    assert pairs > 0
    print("charge gate stamp: %d/%d pairs equal, %d red with the gate off" % (pairs, pairs, red))


# ------------------------------------------------------- D1-B3: the tray ----


def test_the_dice_mode_is_validated():
    """`resolve_dice` takes the two modes and RAISES on anything else — a run
    that meant to record table dice and silently recorded expected values is
    the one failure this knob exists to make impossible."""
    assert sp.resolve_dice("expected") == "expected"
    assert sp.resolve_dice("table") == "table"
    for bad in ("real", "on", "", "Table"):
        with pytest.raises(ValueError):
            sp.resolve_dice(bad)


def test_the_dice_knob_is_stamped_and_still_defaults_to_expected():
    """NML-1073 M5 D1-B7. Two things, and they are the whole of B7's Python
    half: `play_game` still DEFAULTS to the expected-value resolver — D1 ships
    default-OFF and the corpus version is bumped on the flip, not before — and
    the mode reaches the result's `knobs`, so a corpus row says which resolver
    produced it. `test_b4_the_dice_knob_now_moves_the_game` proves the knob is
    wired to real behaviour; this one proves the LABEL and the default, which
    no test pinned (every caller there passes `dice=` explicitly)."""
    assert inspect.signature(sp.play_game).parameters["dice"].default == "expected"
    # The TABLE's half of B7 stamps the literal "table" into its own act-corpus
    # header (act_recorder.gd `_header_line`). Both halves have to speak one
    # vocabulary or a corpus reader would have to know which tool wrote a row
    # before it could read the label.
    assert sp.DICE_MODES == ("expected", "table")


def test_the_tray_is_the_engines_randi_range_and_burns_the_zero_die_roll():
    """`nml_core.Tray` from Python, against the two things `dice.rs` pins:
    a face is one `randi_range(1, 6)` on the seeded twin (main.gd:7152-7159),
    and `maxi(1, count)` makes a ZERO-die roll cost one draw all the same."""
    tray = nml_core.Tray(27)
    twin = nml_core.Rng(27)
    assert tray.roll(5) == [twin.randi_range(1, 6) for _ in range(5)]
    assert tray.state == twin.state

    burned, straight = nml_core.Tray(27), nml_core.Tray(27)
    assert len(burned.roll(0)) == 1, "a zero-die roll still rolls one"
    assert burned.roll(3) == straight.roll(4)[1:], "and it burns exactly one draw"


def _digest_without_the_dice_mode(res: dict) -> str:
    """The game, with the ONE field B3 is allowed to change removed."""
    body = dict(res)
    body["knobs"] = {k: v for k, v in res["knobs"].items() if k != "dice"}
    return sp.result_digest(body)


@pytest.mark.skipif(
    not (BANK_DIR.is_dir() and ARMY1.exists() and ARMY2.exists()),
    reason="no terrain bank / AI lists on this machine",
)
def test_b4_the_dice_knob_now_moves_the_game():
    """THE B3 INVARIANT, INVERTED — exactly as its own docstring instructed.

    B3 shipped the tray and the stream split with NO consumer, so both modes
    played the identical game and the test asserted equality. D1-B4 gives the
    tray its first consumer (SHOOTING, `dice.rs::resolve_shooting_with_tray`),
    so `dice="table"` now resolves real hit dice, real save batches and a real
    Regeneration roll where `dice="expected"` fills a mean-preserving pool. The
    two digests MUST part company on both seeds; if they ever agree again, the
    consumer has come unwired and every "table" corpus written afterwards would
    be an expected-value corpus wearing the wrong label.

    `knobs["dice"]` is still removed before the digest is taken, and
    `dice_tally` is excluded from `result_digest` (see
    `DIGEST_EXCLUDED_FIELDS`), so the difference below cannot come from a
    counter or a stamped string — only from the GAME.

    RED PROOF, because a green digest comparison on its own proves nothing
    here: burn ONE draw out of the GAME generator per round and the digest must
    move. MEASURED while writing this test — seed 27 alone would NOT have
    moved (its played activations spend the mean-preserving remainder flip in
    one round of four, and that flip lands the same side either way), which is
    exactly why the invariant runs on seed 28 as well and the red proof runs on
    the seed that is stream-sensitive."""
    core = nml_core.load(str(REPO))
    for seed in (27, 28):
        out = {}
        for mode in sp.DICE_MODES:
            res = sp.play_game(seed, ARMY1, ARMY2, REPO, BANK_DIR, core, dice=mode)
            assert res["knobs"]["dice"] == mode, "the corpus file must document its rung"
            assert res["dice_seed"] == res["seed"], "arena_match.gd:984-985 — dice_seed IS the seed"
            out[mode] = _digest_without_the_dice_mode(res)
        assert out["expected"] != out["table"], (
            "B4 wired the tray to SHOOTING — seed %d must play a different game: %s" % (seed, out)
        )

    base = _digest_without_the_dice_mode(sp.play_game(28, ARMY1, ARMY2, REPO, BANK_DIR, core))
    played = sp._play_round

    def burn_one(core_, state, opener, rng, log, round_no, **kw):
        rng.randf()  # a consumer drawing from the WRONG generator
        return played(core_, state, opener, rng, log, round_no, **kw)

    sp._play_round = burn_one
    try:
        shifted = _digest_without_the_dice_mode(
            sp.play_game(28, ARMY1, ARMY2, REPO, BANK_DIR, core)
        )
    finally:
        sp._play_round = played
    assert shifted != base, "seed 28 is stream-blind — the red proof above measures nothing"
    print("B4: seeds 27+28 part company between the two dice modes; a stream shift still reddens seed 28")


@pytest.mark.skipif(
    not (BANK_DIR.is_dir() and ARMY1.exists() and ARMY2.exists()),
    reason="no terrain bank / AI lists on this machine",
)
def test_a_fresh_play_game_stamps_current_rules_epoch():
    """External review 03.09. item 3 / F9 — the CLASS FIX. A `play_game()`
    call with no `rules_epoch` override is a FRESH recording, so the header
    it hands `Core.set_header` — the actual `Knobs` the crate resolves and
    runs the game on, not merely the curated top-level `knobs` summary the
    returned record carries — must stamp `nml_core.CURRENT_RULES_EPOCH` (not
    some hand-copied literal `2`, which would silently drift from the crate's
    own constant the day it next bumps): every rule gated on `rule_on` at or
    below that epoch — including `cond_ap_dice` (since_epoch 1) and
    `versatile_reach` (since_epoch 1), both also true by their own defaults
    here — applies to this game regardless of what their own booleans say.

    Captured by wrapping `Core.set_header` for the one call (the same
    monkeypatch-and-restore shape `test_b4_the_dice_knob_now_moves_the_game`
    uses on `sp._play_round`), because the header dict is a local variable
    inside `play_game` with no other read-back seam."""
    core = nml_core.load(str(REPO))
    captured: dict = {}
    orig_set_header = nml_core.Core.set_header

    def capture_header(self, header):
        captured["header"] = header
        return orig_set_header(self, header)

    nml_core.Core.set_header = capture_header
    try:
        sp.play_game(28, ARMY1, ARMY2, REPO, BANK_DIR, core)
    finally:
        nml_core.Core.set_header = orig_set_header

    knobs = captured["header"]["knobs"]
    assert knobs["rules_epoch"] == nml_core.CURRENT_RULES_EPOCH, (
        "a fresh recording's header must carry the CURRENT rules epoch, got %r" % (knobs,)
    )
    assert knobs["cond_ap_dice"] is True and knobs["versatile_reach"] is True, (
        "both pre-epoch instance knobs still default on too: %r" % (knobs,)
    )


def test_the_top_k_horizon_env_knobs_mirror_ai_planner(monkeypatch):
    """`NML_TOP_K` / `NML_HORIZON` (ai_planner.gd:49-56, 290-297) reach the fast
    trainer the same way: unset is the trainer's own default, set is
    `int(env)` clamped to the SAME bounds — `0` clamps UP rather than asking
    for the default — and an explicit argument outranks the env. The resolved
    pair also has to land in `Core.knobs()`, which is what the search actually
    runs on (`plan_with_rollout`'s `Rollout::new(policy, self.knobs)`)."""
    monkeypatch.delenv("NML_TOP_K", raising=False)
    monkeypatch.delenv("NML_HORIZON", raising=False)
    assert sp.resolve_top_k(None) == sp.ROLLOUT_TOP_K == 6
    assert sp.resolve_horizon(None) == sp.ROLLOUT_HORIZON_ROUNDS == 2

    monkeypatch.setenv("NML_TOP_K", "2")
    monkeypatch.setenv("NML_HORIZON", "1")
    assert sp.resolve_top_k(None) == 2
    assert sp.resolve_horizon(None) == 1
    assert sp.resolve_top_k(5) == 5  # an explicit argument outranks the env

    # ai_planner.gd's `clampi(int(e), 1, 32)` / `clampi(int(e), 1, 3)`: `0` is
    # NOT a second way to ask for the default, it clamps UP to the floor.
    monkeypatch.setenv("NML_TOP_K", "0")
    monkeypatch.setenv("NML_HORIZON", "0")
    assert sp.resolve_top_k(None) == 1
    assert sp.resolve_horizon(None) == 1
    monkeypatch.setenv("NML_TOP_K", "999")
    assert sp.resolve_top_k(None) == 32  # clamped, ai_planner.gd:54

    header, _ = read_acts("acts_25.jsonl")
    monkeypatch.setenv("NML_TOP_K", "2")
    monkeypatch.setenv("NML_HORIZON", "1")
    stamped = dict(header)
    stamped["knobs"] = dict(
        header.get("knobs", {}), top_k=sp.resolve_top_k(None), horizon=sp.resolve_horizon(None)
    )
    core = nml_core.load(str(REPO))
    core.set_header(stamped)
    assert core.knobs()["top_k"] == 2


def _fresh_los(board, plain):
    return board.los_pairs(plain["units"])


def test_resolve_refreshes_the_sight_matrix_from_the_board():
    """`BattleSim._los_clear` (battle_sim.gd:792-796) calls the state's
    `los_blocked` with the CURRENT centres, so a unit that just moved is probed
    from where it now stands. RED-GREEN: after a move the state's matrix must be
    the one the board gives for the NEW positions, and it must differ from the
    parent's — otherwise the refresh is untested."""
    header, acts = read_acts("acts_25.jsonl")
    board = nml_core.board(header["terrain"])
    core = nml_core.load(str(REPO))
    core.set_header(header)

    moved = 0
    for act in acts:
        plain = json.loads(json.dumps(act["state"]))
        plain["los_pairs"] = _fresh_los(board, plain)
        state = core.state_of(plain)
        for key in act["pool"]:
            for cand in core.candidates(state, key):
                if cand.get("dest") is None:
                    continue
                after = core.resolve(state, cand).plain()
                assert after["los_pairs"] == _fresh_los(board, after), (
                    "resolve must leave the matrix the board gives for the new positions"
                )
                if after["los_pairs"] != plain["los_pairs"]:
                    moved += 1
    assert moved > 0, "no move changed a sight line — the refresh is not being exercised"
    print("sight refresh: %d moves rewrote at least one row" % moved)


def test_red_a_state_without_the_seam_keeps_its_answers():
    """The other half: a state with no `los_pairs` had no `los_blocked` seam in
    the game either (the arena never stamps one), so `resolve` must not invent
    one. Absent stays absent."""
    header, acts = read_acts("acts_25.jsonl")
    core = nml_core.load(str(REPO))
    core.set_header(header)
    act = acts[0]
    assert "los_pairs" not in act["state"]
    state = core.state_of(act["state"])
    after = core.resolve(state, act["pick"]["action"]).plain()
    assert "los_pairs" not in after


def test_capture_reads_answer_for_every_unit_of_the_header():
    """The four capture-time registry reads, one row per profile."""
    header, _ = read_acts("acts_25.jsonl")
    core = nml_core.load(str(REPO))
    core.set_header(header)
    reads = core.capture_reads()
    assert set(reads) == set(header["profiles"])
    for key, r in reads.items():
        assert set(r) == {"morale_bonus", "aircraft", "charge_no_difficult", "shroud"}
        assert isinstance(r["morale_bonus"], int) and r["morale_bonus"] >= 0
        assert isinstance(r["aircraft"], bool)
        rules = header["profiles"][key]["special_rules"]
        want = any(str(x).startswith("Strider") or str(x).startswith("Flying") for x in rules)
        assert r["charge_no_difficult"] is want


# --------------------------------------------------------------- the gate ----


def _gate_seeds():
    if not (REF_DIR.is_dir() and BANK_DIR.is_dir() and ARMY1.exists() and ARMY2.exists()):
        return []
    return [s for s in GATE_SEEDS if (REF_DIR / ("core_s%d.json" % s)).exists()]


@pytest.mark.skipif(not _gate_seeds(), reason="no recorded core_selfplay reference on this machine")
def test_the_python_harness_plays_the_same_game_seed_for_seed():
    """THE GATE. Whole games against `tools/core_selfplay.gd`'s own results:
    winner, objectives, VP, rounds played, and the SEQUENCE of picks."""
    sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "tools"))
    import selfplay_gate as gate  # noqa: E402

    core = nml_core.load(str(REPO))
    seeds = _gate_seeds()
    bad = []
    for seed in seeds:
        with open(REF_DIR / ("core_s%d.json" % seed), encoding="utf-8") as f:
            ref = json.load(f)
        got = sp.play_game(
            seed, ARMY1, ARMY2, REPO, BANK_DIR, core,
            vocab_version=_vocab_of(REF_DIR, seed),
            # W5a: this gate holds the fast trainer to a FIXED Godot
            # recording — pin the pre-flip knobs (`sp.LEGACY_FIDELITY_KNOBS`).
            **sp.LEGACY_FIDELITY_KNOBS,
        )
        diff = gate.compare(ref, got, gate.ref_picks(REF_DIR, seed))
        if diff:
            bad.append((seed, diff))
    assert not bad, "seeds that diverged: %s" % bad[:3]
    print("GATE M3-5: %d/%d seeds seed-for-seed equal" % (len(seeds), len(seeds)))


def _fresh_seeds(ref: Path):
    if not (ref.is_dir() and BANK_DIR.is_dir() and ARMY1.exists() and ARMY2.exists()):
        return []
    return [s for s in GATE_SEEDS if (ref / ("core_s%d.json" % s)).exists()]


def _gate_seeds_v4():
    """`_fresh_seeds` for the v4 corpus alone — NML-1127's charge-probe test
    below is pinned to it (it is the corpus whose attachment graph the probe can
    get wrong), while the two gates take every fresh oracle."""
    return _fresh_seeds(REF_DIR_V4)


@pytest.mark.parametrize("ref_dir", FRESH_ORACLES, ids=lambda p: p.name)
def test_the_python_harness_plays_the_fresh_oracle_seed_for_seed(ref_dir, monkeypatch):
    """THE SAME GATE against a FRESH corpus, with every pin OFF.

    The two autouse fixtures above pin the module to the OLD reading, which is
    right for `m3_ref_v2` and wrong here: these corpora were recorded after the
    loader, the rule lookup and the conditional-AP EV were all fixed. Replaying
    them under the pins would measure the pins.

    Neither the hero mode nor the vocabulary version is asserted into the
    corpus — both are read off it (`selfplay.hero_attach_of_corpus`,
    `selfplay.vocab_version_of_corpus`). Both v4 and v5 answer "join"; v4
    answers vocabulary 2 (recorded before the stamp), v5 answers 3.
    """
    sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "tools"))
    import selfplay_gate as gate  # noqa: E402

    seeds = _fresh_seeds(ref_dir)
    if not seeds:
        pytest.skip("no %s recording on this machine" % ref_dir.name)
    monkeypatch.setattr(list_to_profile, "LEGACY_CORE_SELFPLAY", False)
    nml_core.set_legacy_no_cond_ap(False)

    mode = sp.hero_attach_of_corpus(ref_dir / ("acts_%d" % seeds[0]) / "acts.jsonl")
    assert mode == "join", "%s records the join without the fold, not %r" % (ref_dir.name, mode)

    core = nml_core.load(str(REPO))
    bad = []
    for seed in seeds:
        with open(ref_dir / ("core_s%d.json" % seed), encoding="utf-8") as f:
            ref = json.load(f)
        got = sp.play_game(
            seed, ARMY1, ARMY2, REPO, BANK_DIR, core, hero_attach=mode,
            vocab_version=_vocab_of(ref_dir, seed),
            # W5a: pin the pre-flip knobs — a FIXED oracle, same reason as
            # the v2 gate above.
            **sp.LEGACY_FIDELITY_KNOBS,
        )
        diff = gate.compare(ref, got, gate.ref_picks(ref_dir, seed))
        if diff:
            bad.append((seed, diff))
    assert not bad, "seeds that diverged: %s" % bad[:3]
    print("GATE M3-5 (%s, vocab v%d): %d/%d seeds seed-for-seed equal"
          % (ref_dir.name, _vocab_of(ref_dir, seeds[0]), len(seeds), len(seeds)))


def _rust_pin() -> Path | None:
    """PLAN G step 14: `NML_RUST_PIN`, else the newest `~/selfplay_out/g_rust_pin_*_e<CURRENT_RULES_EPOCH>`."""
    if os.environ.get("NML_RUST_PIN"):
        return Path(os.path.expanduser(os.environ["NML_RUST_PIN"]))
    pins = list(Path(os.path.expanduser("~/selfplay_out")).glob("g_rust_pin_*_e%d" % nml_core.CURRENT_RULES_EPOCH))
    return max(pins, key=lambda p: p.stat().st_mtime) if pins else None


def test_the_trainers_own_game_replays_the_frozen_rust_pin(monkeypatch):
    """REGRESSION PIN, NOT A CORRECTNESS PROOF: `play_game` at its defaults replays a frozen recording of ITSELF
    (`selfplay.py` CLI at its defaults, pairing A and B, seed 27 of each) through both oracle gates, so the producer
    cannot change by accident. It says nothing about whether the game is RIGHT (that is the table-vs-core gates).
    Re-record deliberately at every rules-epoch bump (log sha + epoch). SKIPS without a pin of this epoch; with
    `NML_REQUIRE_ORACLE=1` a missing pin or a dirty/stale core FAILS instead."""
    import tool_parity as tp  # noqa: E402

    def refuse(why: str):
        (pytest.fail if os.environ.get("NML_REQUIRE_ORACLE") == "1" else pytest.skip)(why)

    pin = _rust_pin()
    if pin is None or not (pin / "A").is_dir() or not (pin / "B").is_dir():
        return refuse("no Rust regression pin of epoch %d (set NML_RUST_PIN or record one)" % nml_core.CURRENT_RULES_EPOCH)
    if not os.environ.get("NML_AI_LISTS_DIR") or not LISTS.is_dir():
        return refuse("NML_AI_LISTS_DIR is not set to the AI lists")
    if (why := tp._core_mismatch(tp._repo_head(str(REPO)))) is not None:
        return refuse("installed nml_core is not this checkout's build: %s" % why)
    monkeypatch.setattr(list_to_profile, "LEGACY_CORE_SELFPLAY", False)   # the trainer's loader, not the legacy reading
    nml_core.set_legacy_no_cond_ap(False)
    core, bad = nml_core.load(str(REPO)), []
    for pairing in ("A", "B"):
        armies = json.loads((pin / pairing / "core_s27.json").read_text(encoding="utf-8"))["armies"]
        summary = tp.run_parity(
            pin / pairing, [27], lambda: (lambda seed: sp.play_game(seed, LISTS / armies["p1"], LISTS / armies["p2"], REPO, BANK_DIR, core)),
            log=lambda *_: None, config="trainer")
        if tp.exit_code(summary):
            bad.append((pairing, summary["refused"], summary["diffs"][:3]))
    assert not bad, "the producer drifted from the pin %s: %s" % (pin.name, bad)


@pytest.mark.skipif(not _gate_seeds_v4(), reason="no m3_ref_v4 recording on this machine")
def test_the_charge_probe_radius_folds_the_attached_heroes(monkeypatch):
    """`charge_probe_r` is `_move_base_radius_of` (act_recorder.gd:311-322) over
    `SoloController._move_base_radius_m(_moving_models(u))`: the host's alive
    models PLUS its attached heroes', floored at the shared default. It is NOT
    `state["radii"]`, which carries the host's own base — the recorder says so
    in as many words at :281-283.

    Held against the ORACLE's own first act, unit for unit, on the only corpus
    that has an attachment graph to get wrong. The RED half is the reading this
    replaced: the host's base alone, which misses every host whose hero has the
    bigger base.

    It is INERT for every corpus recorded so far — `gate::charge_illegal`
    (charge_gate) and `mv::step` (movement) are its only readers and both knobs
    are off — which is why no gate number moves. That is the point: a latent
    divergence closed before the rung that would trip over it.
    """
    monkeypatch.setattr(list_to_profile, "LEGACY_CORE_SELFPLAY", False)
    seed = _gate_seeds_v4()[0]
    with open(REF_DIR_V4 / ("acts_%d" % seed) / "acts.jsonl", encoding="utf-8") as fh:
        header = json.loads(fh.readline())
        state = json.loads(fh.readline())["state"]
    rec = state["units"]

    units = sp.load_army(ARMY1, 1) + sp.load_army(ARMY2, 2)
    profiles = {u["unit_id"]: u for u in units}
    selections = dict(sp.load_selections(ARMY1, 1))
    selections.update(sp.load_selections(ARMY2, 2))
    attached, attached_to = sp.derive_attachment(units, selections)
    assert any(attached.values()), "the v4 lists no longer join a hero"

    board, terrain, _ = sp.load_board(seed, BANK_DIR)
    core = nml_core.load(str(REPO))
    core.set_header({"profiles": profiles, "terrain": terrain,
                     "knobs": dict(header["knobs"], charge_gate=False)})
    # The recorded positions, so the capture answers about the same board state
    # the oracle stamped its reads on.
    positions = [rec[u["unit_id"]]["positions"] for u in units]
    plain = sp.capture(units, positions, core.capture_reads(), board,
                       state["objectives"], attached, attached_to)

    off = [
        (k, plain["units"][k]["charge_probe_r"], rec[k]["charge_probe_r"])
        for k in rec
        if abs(plain["units"][k]["charge_probe_r"] - rec[k]["charge_probe_r"]) > 1e-12
    ]
    assert not off, "charge_probe_r differs from the recorder: %s" % off

    # RED — the host's own base alone, which is what the capture used to write.
    red = [
        k for k in rec
        if abs(max(float(profiles[k]["base_radius"]), sp.DEFAULT_BASE_RADIUS_M)
               - rec[k]["charge_probe_r"]) > 1e-12
    ]
    assert red, "no host in this fixture carries a hero with a bigger base"
    for k in red:
        assert attached[k], "%s differs but joins nobody — the fold is not the cause" % k
    print("charge probe: %d of %d units need the hero fold (%s)" % (len(red), len(rec), red))


@pytest.mark.skipif(not _gate_seeds(), reason="no recorded core_selfplay reference on this machine")
def test_red_a_different_deployment_is_a_different_game():
    """RED PROOF for the gate: deploy from a generator seeded `seed + 1` while
    the game's own generator is advanced past the same draws and discards them —
    same opener, same dice, different starting positions. Every seed must
    diverge, or the gate is not measuring the deployment."""
    sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "tools"))
    import selfplay_gate as gate  # noqa: E402

    core = nml_core.load(str(REPO))
    seeds = _gate_seeds()
    same = []
    for seed in seeds:
        with open(REF_DIR / ("core_s%d.json" % seed), encoding="utf-8") as f:
            ref = json.load(f)
        got = sp.play_game(seed, ARMY1, ARMY2, REPO, BANK_DIR, core, deploy_rng_seed=seed + 1,
                          **sp.LEGACY_FIDELITY_KNOBS)
        if not gate.compare(ref, got, gate.ref_picks(REF_DIR, seed)):
            same.append(seed)
    assert not same, "seeds that survived a swapped deployment: %s" % same
    print("RED PROOF: %d/%d seeds diverge on a swapped deployment stream" % (len(seeds), len(seeds)))


def test_f32_is_the_engines_real_t():
    """Sanity on the one arithmetic helper this module owns."""
    assert sp.f32(0.1) == struct.unpack("f", struct.pack("f", 0.1))[0]
    assert sp.f32(0.1) != 0.1
    assert sp._centre_f32([]) == [0.0, 0.0, 0.0]
    assert sp._centre_f32([[1.0, 0.0, 3.0], [3.0, 0.0, 1.0]]) == [2.0, 0.0, 2.0]


# --- the AMBUSH arrival knob (SPEC_rule_ambush_arrival_2026-09-02 S3b) --------

#: The one pair in the gate-canon list dir where BOTH sides field an ambusher:
#: robot_legions' Flesh-Eaters carry Infiltrate (the 3" ring), blessed_sisters'
#: Pistoleer Sisters carry Ambush (9"). Reserves exist only under the ARENA
#: pre-game — `deploy_side` is the only path that sets a unit aside.
AMBUSH_A1 = LISTS / "robot_legions_1500.json"
AMBUSH_A2 = LISTS / "blessed_sisters_2000.json"


def _acted(res):
    """`unit -> the rounds it was picked in`, off the planner log."""
    out = {}
    for row in res["planner_positions"]:
        out.setdefault(row.get("unit", "?"), set()).add(row.get("round"))
    return out


@pytest.mark.skipif(
    not (BANK_DIR.is_dir() and AMBUSH_A1.exists() and AMBUSH_A2.exists()),
    reason="no terrain bank / AI lists on this machine",
)
def test_the_ambush_knob_brings_reserves_onto_the_table():
    """THE RED for S3b, in the shape B4's dice test uses.

    `ambush="off"` is the residual `_deploy_arena`'s docstring has been
    declaring since step 8: a unit `deploy_side` set aside sits off-table for
    the whole game and never acts. `ambush="table"` plays the rule instead —
    the unit waits DORMANT and arrives at a round start from
    `earliest_arrival_round` on (2 without Rapid Ambush), then acts the SAME
    round, because arriving is deployment and not an activation
    (`_finish_reserve_arrival`, solo_controller.gd:10118-10123).

    Both halves are asserted: units that act ONLY with the knob on, and none of
    them before round 2. Break the round gate (`<= round_no`) and the second
    assertion catches it; leave `_arrive_reserves` uncalled and the first does.
    """
    off = sp.play_game(27, AMBUSH_A1, AMBUSH_A2, REPO, BANK_DIR, deployment="arena",
                       ambush="off")
    on = sp.play_game(
        27, AMBUSH_A1, AMBUSH_A2, REPO, BANK_DIR, deployment="arena", ambush="table"
    )
    a_off, a_on = _acted(off), _acted(on)
    new = sorted(set(a_on) - set(a_off))
    assert new, "no reserve arrived: %d units acted either way" % len(a_on)
    for key in new:
        assert min(a_on[key]) >= 2, "%s acted in round %d, before any arrival" % (
            key, min(a_on[key]),
        )
    assert sp.result_digest(off) != sp.result_digest(on), "the knob must move the game"
    # ...and the knob is honest about itself: absent when off (so every digest
    # written before it still reproduces), named when on.
    assert "ambush" not in off["knobs"]
    assert on["knobs"]["ambush"] == "table"


def test_the_arrival_alternates_and_never_force_places():
    """`_solo_alternate_ambush_arrivals` (main.gd:10419-10485) without a game.

    Three claims, each with its own construction:

    * a unit with NO legal spot stays in reserve and is never force-placed
      (:10019, :10091) — one occupied disc of 5 m covers the whole 6x4 ft
      table, so no spot can exist for anyone;
    * the arrival takes the PARKED strength, clears the tray keys, stamps
      `ambush_arrived_round` and leaves `activated` alone;
    * who goes FIRST is the player that activates next (GF v3.5.1 p.13,
      main.gd:10419-10424) — with a footprint so wide that one unit fills the
      table, only the opener's side gets a unit down, and that flips with the
      opener.

    What this test does NOT claim: that the turn FLIPS after each placement.
    On a symmetric board the flip changes the spots but not, measurably, any
    law-shaped ordering, so asserting it would mean pinning floats. The
    alternation is pinned by the game-level test above instead, where both
    sides' reserves arrive.
    """
    board = nml_core.board(
        {
            "cells": [], "sandbox": [], "walls": [],
            "cell_params": {
                "table_size_feet": [6.0, 4.0], "grid_rotation_degrees": 0.0,
                "grid_size_inches": 6.0, "inches_to_meters": sp.IN2M,
            },
        }
    )
    reads = {
        k: {
            "ring_m": 0.2286, "repel_m": 0.0, "beacon": False, "flying": False,
            "radius": 0.05, "footprint": [], "base_r": 0.015, "models": 1,
        }
        # "blocker" too: `arrival_reads` answers for EVERY header unit, and
        # `_arrive_reserves` reads `repel_m`/`beacon` off every live one.
        for k in ("p1_a", "p2_b", "p1_c", "blocker")
    }

    arrivers = ("p1_a", "p2_b", "p1_c")

    def plain(occupied_radius, bx=0.0, bz=0.0):
        us = {
            k: {
                "player": 1 if k.startswith("p1") else 2, "positions": [], "wounds": [],
                "radii": [], "alive": 0, "dormant": True, "dormant_models": 1,
                "dormant_wounds": [3], "earliest_arrival_round": 2,
                "ambush_arrived_round": -1, "activated": False,
            }
            for k in arrivers
        }
        us["blocker"] = {
            "player": 1, "positions": [[bx, 0.0, bz]], "wounds": [1],
            "radii": [occupied_radius], "alive": 1, "ambush_arrived_round": -1,
        }
        return {"units": us}

    # A blocker whose ring swallows the table: every arriver holds.
    held = plain(5.0)
    assert sp._arrive_reserves(held, reads, board, [[0.0, 0.0, 0.0]], 1, 2) == 0
    for k in arrivers:
        assert held["units"][k]["dormant"], "%s was force-placed" % k
        assert held["units"][k]["positions"] == []

    # A pinhead blocker: all three arrive, and the ORDER alternates 1, 2, 1.
    ok = plain(0.001)
    assert sp._arrive_reserves(ok, reads, board, [[0.0, 0.0, 0.0]], 1, 2) == 3
    for k in arrivers:
        u = ok["units"][k]
        assert not u["dormant"] and u["alive"] == 1
        assert u["wounds"] == [3], "the PARKED strength, not a fresh one"
        assert u["ambush_arrived_round"] == 2
        assert not u["activated"], "arriving is deployment, not an activation"
        assert "dormant_models" not in u and "earliest_arrival_round" not in u
    # WHO GOES FIRST is the law (GF v3.5.1 p.13, main.gd:10419-10424): with a
    # footprint so wide that ONE unit fills the table, the opener is the only
    # side that gets a unit down — and that flips with the opener.
    # 0.48 m: the scan band it leaves on a 6x4 ft table is 0.907 m across,
    # narrower than the 0.96 m two such units would need between their centres.
    wide = {k: dict(v, radius=0.48) for k, v in reads.items()}
    for opener, winner in ((1, "p1_a"), (2, "p2_b")):
        st = plain(0.001, 5.0, 5.0)
        assert sp._arrive_reserves(st, wide, board, [[0.0, 0.0, 0.0]], opener, 2) == 1
        down = [k for k in arrivers if not st["units"][k]["dormant"]]
        assert down == [winner], "opener %d must place %s first, got %s" % (
            opener, winner, down,
        )
    # ...and the opener reaches the SPOTS, not just who gets one: the same
    # three reserves on the same board land differently when the other side
    # chooses first.
    x, y = plain(0.001, 5.0, 5.0), plain(0.001, 5.0, 5.0)
    sp._arrive_reserves(x, reads, board, [[0.0, 0.0, 0.0]], 1, 2)
    sp._arrive_reserves(y, reads, board, [[0.0, 0.0, 0.0]], 2, 2)
    assert [x["units"][k]["positions"] for k in arrivers] != [
        y["units"][k]["positions"] for k in arrivers
    ], "the opener must reach the arrival spots"


def test_the_arrival_round_gate_holds_a_unit_back():
    """`may_arrive_this_round` (solo_controller.gd:9838-9847) through
    `earliest_arrival_round`: a unit whose earliest round has not come stays
    dormant, and the SAME unit arrives once it has. Drop the `<= round_no`
    guard and the first half fails."""
    board = nml_core.board(
        {
            "cells": [], "sandbox": [], "walls": [],
            "cell_params": {
                "table_size_feet": [6.0, 4.0], "grid_rotation_degrees": 0.0,
                "grid_size_inches": 6.0, "inches_to_meters": sp.IN2M,
            },
        }
    )
    reads = {
        "p1_a": {
            "ring_m": 0.2286, "repel_m": 0.0, "beacon": False, "flying": False,
            "radius": 0.05, "footprint": [], "base_r": 0.015, "models": 2,
        }
    }
    def one():
        return {
            "units": {
                "p1_a": {
                    "player": 1, "positions": [], "wounds": [], "radii": [], "alive": 0,
                    "dormant": True, "dormant_models": 2, "dormant_wounds": [3, 2],
                    "earliest_arrival_round": 2, "ambush_arrived_round": -1,
                    "activated": False,
                }
            }
        }
    early = one()
    assert sp._arrive_reserves(early, reads, board, [], 1, 1) == 0
    assert early["units"]["p1_a"]["dormant"]
    late = one()
    assert sp._arrive_reserves(late, reads, board, [], 1, 2) == 1
    assert late["units"]["p1_a"]["wounds"] == [3, 2], "the DAMAGED model stays damaged"
    assert len(late["units"]["p1_a"]["positions"]) == 2


def _arrival_core(system, rules, epoch):
    unit = {
        "unit_id": "u", "name": "u", "quality": 4, "defense": 4, "tough": 1,
        "wounds_max": [1], "model_count": 1, "base_radius": 0.02,
        "game_system": system, "faction_folder": "dwarves", "special_rules": rules,
        "weapons": [], "move_bands": {"advance": 6.0, "rush": 12.0},
    }
    core = nml_core.load(str(REPO))
    core.set_header({"profiles": {"u": unit}, "knobs": {
        "horizon": 1, "rule_vocab_version": nml_core.RULE_VOCAB_VERSION, "rules_epoch": epoch,
    }})
    return core


def _reserve_plain(key="u"):
    return {"units": {key: {
        "player": 1, "positions": [], "wounds": [], "radii": [], "alive": 0,
        "dormant": True, "dormant_models": 1, "dormant_wounds": [1],
        "earliest_arrival_round": 2, "ambush_arrived_round": -1, "activated": False,
    }}}


def _edge_gap_in(u, base_r):
    x, z = u["positions"][0][0], u["positions"][0][2]
    return (min(36.0 * sp.IN2M - abs(x), 24.0 * sp.IN2M - abs(z)) - base_r) / sp.IN2M


def test_a_reserve_arrival_uses_the_edge_band_reach_at_its_original_stamp():
    """K15b: the self-play arrival passes the unit's own edge reach, so an
    AoF: Regiments Infiltrate or Ambush unit lands inside its band; the old
    stamp, where the band is zero, keeps the old central arrival."""
    for system, rules, epoch, old_epoch, band_in in (
        ("aofr", ["Infiltrate"], 220, 219, 6.0),
        ("aofr", ["Ambush"], 204, 203, 1.0),
    ):
        reads = _arrival_core(system, rules, epoch).arrival_reads()
        assert abs(reads["u"]["edge_band_m"] - band_in * sp.IN2M) < 1e-9
        plain = _reserve_plain()
        assert sp._arrive_reserves(plain, reads, None, [[0.0, 0.0, 0.0]], 1, 2, rules_epoch=epoch) == 1
        assert _edge_gap_in(plain["units"]["u"], reads["u"]["base_r"]) <= band_in + 1e-6

        old_reads = _arrival_core(system, rules, old_epoch).arrival_reads()
        assert old_reads["u"]["edge_band_m"] == 0.0
        old = _reserve_plain()
        assert sp._arrive_reserves(old, old_reads, None, [[0.0, 0.0, 0.0]], 1, 2, rules_epoch=old_epoch) == 1
        assert _edge_gap_in(old["units"]["u"], old_reads["u"]["base_r"]) > band_in


def test_a_mission_reserve_keeps_its_own_zone_without_the_edge_reach():
    reads = _arrival_core("aofr", ["Infiltrate"], 220).arrival_reads()
    plain = _reserve_plain()
    cfg = {"from_round": 1, "arrive_on": 1, "gates": {"min_from_enemy_in": 0, "min_from_marker_in": 0}}
    mission = {"keys": {"u"}, "cfg": cfg, "rng": nml_core.Rng(1),
               "zones": [{"disc": {"c": [0.0, 0.0], "r_in": 6.0}}]}
    assert sp._arrive_reserves(plain, reads, None, [[0.0, 0.0, 0.0]], 1, 2,
                               mission=mission, rules_epoch=220) == 1
    x, z = plain["units"]["u"]["positions"][0][0], plain["units"]["u"]["positions"][0][2]
    assert (x * x + z * z) ** 0.5 <= 6.0 * sp.IN2M + 1e-6, "lands inside the mission zone"
    assert _edge_gap_in(plain["units"]["u"], reads["u"]["base_r"]) > 6.0, "not pulled to the edge band"


def test_a_reserve_with_no_edge_placement_stays_in_reserve():
    reads = _arrival_core("aofr", ["Infiltrate"], 220).arrival_reads()
    reads["blocker"] = dict(reads["u"])
    plain = _reserve_plain()
    plain["units"]["blocker"] = {
        "player": 2, "positions": [[0.0, 0.0, 0.0]], "wounds": [1],
        "radii": [5.0], "alive": 1, "ambush_arrived_round": -1,
    }
    assert sp._arrive_reserves(plain, reads, None, [[0.0, 0.0, 0.0]], 1, 2, rules_epoch=220) == 0
    assert plain["units"]["u"]["dormant"] and plain["units"]["u"]["positions"] == []


# ------------------------------------------------------- the magic telemetry, 12b ---
#
# Plan G step 12b: the rest of test/core_selfplay_magic_stamp_test.gd's twins (12a is the first half; the
# three refill tests are covered by test_the_round_refill_follows_the_caster_rule). GD test -> twin:
#   test_spells_by_kind_counts_only_this_activations_events: same name
#   test_magic_eligibility_tally_counts_caster_and_in_range_activations: same name
#   test_write_result_stamps_the_magic_block -> test_a_played_game_carries_the_live_magic_block


def test_spells_by_kind_counts_only_this_activations_events():
    """`frm` is the round log's size read PRE-apply, so earlier casts of the round (and any kind the
    counter does not carry) never count."""
    magic = sp._magic_init([], {})
    sp._spells_by_kind_tally(magic, "p1", ["damage", "buff", "debuff", "???"], 1)
    assert magic["spells_by_kind"]["p1"] == {"damage": 0, "buff": 1, "debuff": 1}  # index 0 predates the apply
    assert magic["spells_by_kind"]["p2"] == {"damage": 0, "buff": 0, "debuff": 0}


def _two_unit_state(enemy_x_in: float, actor_casts: int):
    """acts_25's first board reduced to one p1 caster at the origin and one p2 unit `enemy_x_in` inches
    away; returns (state, actor index)."""
    header, acts = read_acts("acts_25.jsonl")
    core = nml_core.load(str(REPO))
    core.set_header(header)
    plain = acts[0]["state"]
    for u in plain["units"].values():
        u.update(alive=0, positions=[], radii=[], wounds=[])
    keys = list(plain["units"])
    actor_key = next(k for k in keys if plain["units"][k]["player"] == 1)
    enemy_key = next(k for k in keys if plain["units"][k]["player"] == 2)
    for key, x in ((actor_key, 0.0), (enemy_key, enemy_x_in * 0.0254)):
        plain["units"][key].update(alive=1, positions=[[x, 0, 0]], radii=[0.016], wounds=[1],
                                   shaken=False, aircraft=False, ambush_arrived_round=-1)
    plain["units"][actor_key]["casts"] = actor_casts
    return core.state_of(plain), keys.index(actor_key)


def test_magic_eligibility_tally_counts_caster_and_in_range_activations():
    """The denominator behind `casts`: a token-bearing unit counts as a caster activation, and as an
    in-range one only with a living enemy inside its longest spell range (12" here)."""
    magic = sp._magic_init([], {})
    near, actor = _two_unit_state(6.0, 1)
    sp._magic_eligibility_tally(magic, "p1", near, actor, 12.0)
    assert (magic["caster_activations"]["p1"], magic["in_range_activations"]["p1"]) == (1, 1)
    far, actor = _two_unit_state(30.0, 1)
    sp._magic_eligibility_tally(magic, "p1", far, actor, 12.0)
    assert (magic["caster_activations"]["p1"], magic["in_range_activations"]["p1"]) == (2, 1)
    dry, actor = _two_unit_state(6.0, 0)  # no tokens: not a caster activation at all
    sp._magic_eligibility_tally(magic, "p1", dry, actor, 12.0)
    assert (magic["caster_activations"]["p1"], magic["in_range_activations"]["p1"]) == (2, 1)
    touching, actor = _two_unit_state(0.0, 1)  # even an enemy on top of the caster is no target for a book with no reach
    sp._magic_eligibility_tally(magic, "p1", touching, actor, 0.0)
    assert (magic["caster_activations"]["p1"], magic["in_range_activations"]["p1"]) == (3, 1)


@pytest.mark.skipif(not (BANK_DIR.is_dir() and ARMY1.exists() and ARMY2.exists()),
                    reason="needs the terrain bank + 1000pt lists")
def test_a_played_game_carries_the_live_magic_block(monkeypatch):
    """The result stamp: `play_game` hands back the dict `_magic_init` made and the tallies kept
    updating, not a fresh one. A fresh `_magic_init` at the end would be all-zero here (the same
    caster fixture test_spells_by_kind_stamp.py plays)."""
    made = []
    real = sp._magic_init
    monkeypatch.setattr(sp, "_magic_init", lambda *a, **k: made.append(real(*a, **k)) or made[-1])
    monkeypatch.setitem(sp.TRAINER_KNOBS, "seam_cast", True)
    army2 = LISTS / "battle_brothers_1000.json"
    if not army2.exists():
        pytest.skip("needs battle_brothers_1000.json")
    res = sp.play_game(2, str(ARMY1), str(army2), str(REPO), str(BANK_DIR), None, cast_fold=True,
                       charge_gate="off", hero_attach="table", dice="table", charge_landing="table",
                       movement="rigid", sighting="model", cond_ap=True, objectives="rulebook",
                       deployment="arena", dice_seed=2, sidecars=False, menu_wide="off",
                       menu_los="planner", los="unit", hero_last=False, ambush="off")
    assert len(made) == 1 and res["magic"] is made[0]
    assert sum(res["magic"]["casts"].values()) > 0, "the fixture must cast, or this proves nothing"
    assert set(res["magic"]) == set(real([], {}))
