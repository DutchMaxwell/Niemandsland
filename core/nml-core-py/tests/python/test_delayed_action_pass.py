"""CORE-DELAYED-ACTION RED-GREEN: the core's played alternation carries the Delayed Action pass step.

THE GAP. The table offers the pass in its both-AI arena driver (`main._solo_run_both_ai_round` asks
`_solo_ai_delayed_action_pass` before each activation of the side whose turn it is; pinned by
`test/e2e/e2e_arena_pass_turn_test.gd`). The core's real game loop (`selfplay._play_round`) never asked, so every
headless game played as if the rule did not exist.

THE SCENARIO is that e2e suite's first case, re-seated on the bundled `shoot_replay` table state (round 1, nobody
activated, heroes joined): P2 opens with 3 units left to activate against P1's 4, and P2's most valuable unit carries
Delayed Action and stands inside a P1 unit's 12" rush band. The table's answer, step for step: P2 passes with the
line below, P1 takes the first activation, and the round still plays every unit out exactly once.

RED on main: the core never passes, so P2 takes the first activation. Below `PENDING_EPOCH_DELAYED_ACTION` the same
round plays exactly as before (P2 first, no pass), which is what keeps every shipped game where it was.
"""

from __future__ import annotations

import copy
import inspect
import json
from pathlib import Path

import nml_core
import selfplay as sp

REPO = str(Path(__file__).resolve().parents[4])
GAME = Path(__file__).resolve().parent / "fixtures" / "shoot_replay"
PENDING = getattr(nml_core, "PENDING_EPOCH_DELAYED_ACTION", 114)
IN2M = 0.0254


def _scenario():
    lines = [json.loads(x) for x in (GAME / "acts.jsonl").read_text().splitlines() if x.strip()]
    head = copy.deepcopy(lines[0])
    plain = copy.deepcopy([a for a in lines[1:] if a.get("kind") == "act"][0]["state"])
    units = plain["units"]
    by_tail = {k.rsplit("_", 1)[-1][-6:]: k for k in units}
    carrier, spent, foe = by_tail["793756"], by_tail["727145"], by_tail["554314"]
    # 3 against 4: one P2 host has already gone this round.
    units[spent]["activated"] = True
    # The prize (most living models of P2, the fixture lists no points) carries the rule ...
    for rules in (head["profiles"][carrier]["special_rules"], units[carrier]["prof"]["special_rules"]):
        rules.append("Delayed Action")
    # ... and stands 6" in front of a P1 unit that has not activated yet, which sees it.
    fx, _, fz = units[foe]["positions"][0]
    cx, _, cz = units[carrier]["positions"][0]
    dx, dz = fx - cx, (fz + 6.0 * IN2M) - cz
    units[carrier]["positions"] = [[x + dx, y, z + dz] for x, y, z in units[carrier]["positions"]]
    for u in units.values():
        u["los"] = None
    return head, plain, carrier


def _round(epoch: int):
    head, plain, carrier = _scenario()
    core = nml_core.load(REPO)
    core.set_header({"profiles": head["profiles"], "terrain": head.get("terrain"),
                     "knobs": dict(head.get("knobs", {}), hero_attach=True, rules_epoch=epoch)})
    state = core.state_of(plain)
    hosts = {k for p in (1, 2) for k in state.pool(p, True)}
    log: list = []
    passes: list = []
    kw = {"pass_log": passes} if "pass_log" in inspect.signature(sp._play_round).parameters else {}
    state, nxt = sp._play_round(core, state, 2, nml_core.Rng(7), log, 1, sidecars=False, **kw)
    return core, carrier, hosts, log, passes, state, nxt


def test_the_core_alternation_offers_the_pass_like_the_table():
    core, carrier, hosts, log, passes, state, nxt = _round(PENDING)
    assert len(hosts) == 7, "the scenario must open 3 (P2) against 4 (P1)"
    assert log, "nobody activated"
    order = [(r["side"], r["unit"]) for r in log]
    # The hand-over: P2 opened and passed, so P1 takes the first activation.
    assert log[0]["side"] == 1, "P2 activated first - the core never offered the pass: %s" % order
    assert len(passes) == 1, passes
    name = "Support Brothers"
    assert passes[0]["unit"] == carrier and passes[0]["side"] == 2
    assert passes[0]["line"] == (
        "Delayed Action: %s passes the turn — the opponent has 4 units left to activate, you have 3 "
        "(%s may still be activated later)" % (name, name))
    # "May still be activated later", once: the round plays out - every host still alive at its end activated exactly
    # once, the passer included unless the threat it waited out destroyed it first (it does on this board: P1's
    # opening Winged Grunts wipe it, which is the risk a pass takes).
    acted = [u for _, u in order]
    assert len(acted) == len(set(acted)), "a unit activated twice: %s" % order
    assert set(acted) <= hosts
    end = state.plain()["units"]
    for k in hosts:
        if end[k]["alive"] > 0:
            assert k in acted, "%s survived the round without activating - the pass swallowed it" % k
    assert nxt in (1, 2)


def test_below_the_epoch_the_round_plays_as_before():
    _, _, _, log, passes, _, _ = _round(nml_core.CURRENT_RULES_EPOCH)
    assert passes == []
    assert log[0]["side"] == 2, "a game below the epoch must not pass"
