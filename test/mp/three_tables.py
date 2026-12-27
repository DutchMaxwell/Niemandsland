"""One host and two guests over the real relay: whose table stands after a clear, a lost link and a return.

Every table carries local marks that no other table sends back (a pinned ruler and a stain), so a table that is taken
for another one on return shows at once: its marks are gone.
"""

from __future__ import annotations

import time

GUESTS = ("guest", "guest2")
AWAY_S = 2.0


def start_third(run, room: str) -> None:
    guest = run._start_client("guest2", run.client_urls["guest2"], room)
    run.wait_value("the second guest joined", lambda: guest.state().get("room") == room, timeout=40, clients=(guest,))
    run.wait_condition(
        "three tables with slots [1, 2, 3]",
        lambda s: all(v.get("session_ready") and v.get("occupied_slots") == [1, 2, 3] for v in s.values()),
        timeout=40,
    )


def _seen(states: dict[str, dict]) -> str:
    return repr({role: (s.get("table_number"), s.get("marks"), len(s.get("objects", []))) for role, s in states.items()})


def _same_table(run, label: str, count: int, figures: int, marks: int) -> dict[str, dict]:
    """All three show one number with `count`, `figures` figures and `marks` marks each, and it stays like that."""
    def shown(states: dict[str, dict]) -> bool:
        numbers = [s.get("table_number") or [] for s in states.values()]
        return (len(numbers[0]) == 2 and numbers[0][1] == count and all(n == numbers[0] for n in numbers)
                and all(len(s.get("objects", [])) == figures and s.get("marks") == marks for s in states.values()))

    states = run.wait_condition(label, shown, timeout=30, diagnostic=_seen)
    time.sleep(1.0)
    states = run.states()
    if not shown(states):
        raise RuntimeError(f"{label}: it did not stay like that: {_seen(states)}")
    print(f"[mp2] PASS {label}")
    return states


def _returns(run, role: str) -> None:
    """`role` loses its link and is back with the host's table built once more."""
    def built() -> int:
        return sum("Synced " in line and "objects from host" in line for line in run.clients[role].lines)

    before = built()
    run.proxies[role].cut(AWAY_S)
    time.sleep(AWAY_S)
    run.proxies[role].restore()
    run.wait_value(f"{role} is back and has built the host's table", lambda: built() > before, timeout=40)
    run.wait_condition(f"the session of {role} stands again",
                       lambda s: all(v.get("session_ready") for v in s.values()), timeout=40)


def _all(run, action: str) -> None:
    for role in run.clients:
        run.command(role, action)


def scenario(run) -> None:
    _all(run, "setup")
    states = run.wait_condition("fixture on three tables", lambda s: all(v.get("fixture_ready") for v in s.values()))
    figures = len(states["host"]["objects"])
    count = int((states["host"].get("table_number") or ["", 0])[1])

    # 1. The request is on its way when the link breaks: the host never had it, nothing is cleared.
    run.command("guest", "ask_clear")
    run.proxies["guest"].freeze(60.0)
    time.sleep(0.2)  # longer than one look of the proxy: what it had begun to read is through, nothing after it
    run.command("guest", "confirm_clear")
    _returns(run, "guest")
    _same_table(run, "a clear that never reached the host clears nothing", count, figures, 0)

    # 2. One guest clears: every table is empty under one new number.
    run.command("guest", "ask_clear")
    run.command("guest", "confirm_clear")
    count += 1
    _same_table(run, "a guest's clear empties every table once", count, 0, 0)

    # 3. New marks everywhere; each guest in turn is away for a moment. Nobody replaced the table.
    _all(run, "mark")
    for role in GUESTS:
        _returns(run, role)
        _same_table(run, f"{role} keeps the new marks on its return", count, 0, 2)

    # 4. Three answers to the same question about the same table: one clear.
    _all(run, "ask_clear")
    _all(run, "confirm_clear")
    count += 1
    _same_table(run, "three clears at the same moment are one", count, 0, 0)

    # 5. The host clears while a guest is away: the guest's old marks go with the old table.
    _all(run, "mark")
    run.command("host", "ask_clear")
    run.proxies["guest"].cut(AWAY_S)
    run.command("host", "confirm_clear")
    time.sleep(AWAY_S)
    run.proxies["guest"].restore()
    count += 1
    _same_table(run, "a clear missed while away is seen on return", count, 0, 0)
