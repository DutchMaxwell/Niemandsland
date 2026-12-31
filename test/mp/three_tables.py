"""One host and two guests over the real relay: whose table stands after a clear, a lost link and a return, and who has to
agree to a new board.

Every table carries local marks that no other table sends back (a pinned ruler and a stain), so a table that is taken
for another one on return shows at once: its marks are gone.
"""

from __future__ import annotations

import time

GUESTS = ("guest", "guest2")
AWAY_S = 2.0
UNIT = "mp2_fatigue"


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


def _repairs(run) -> None:
    """The host ends an activation. A table that differs asks and is put right; the others get nothing of it."""
    roles = ("host", *GUESTS)

    def seen(states: dict[str, dict]) -> list[tuple]:
        """Per table: the place of the unit in inches from where it began (None while the table is being built), its matches, the
        lines of a repair."""
        def place(units: dict) -> float | None:
            return round((units[UNIT]["positions"][0][2] - began) / 0.0254, 1) if UNIT in units else None

        return [(place(states[r]["units"]), states[r]["one_core"]["checks_ok"],
                 sum("the tables disagreed after its activation" in t for t in states[r]["battle_log_tail"])) for r in roles]

    def expect(label: str, wanted: list[tuple]) -> None:
        run.wait_condition(label, lambda s: seen(s) == wanted, timeout=20, diagnostic=lambda s: f"{seen(s)}, wanted {wanted}")
        time.sleep(1.0)
        if seen(run.states()) != wanted:
            raise RuntimeError(f"{label}: it did not stay like that: {seen(run.states())}")
        print(f"[mp2] PASS {label}: {wanted}")

    _all(run, "set_automatic")
    run.wait_condition("agreed Automatic room", lambda s: all(v.get("rules") == 1 for v in s.values()))   # a Manual room checks no End
    began = run.states()["host"]["units"][UNIT]["positions"][0][2]
    # One asks, late: the other guest has agreed and moved the unit on before the repair is sent.
    run.command("guest", "move_untold", {"unit": UNIT, "dz_in": 3.0})
    run.proxies["guest"].freeze(20.0)
    time.sleep(0.2)
    run.command("host", "end_again", {"unit": UNIT})
    run.wait_condition("the second guest agrees", lambda s: seen(s)[2][1] == 1, timeout=10, diagnostic=lambda s: repr(seen(s)))
    run.command("guest2", "move_untold", {"unit": UNIT, "dz_in": -2.0})
    run.proxies["guest"].freeze(0.0)
    expect("only the table that asks is put right", [(0.0, 0, 1), (0.0, 1, 1), (-2.0, 1, 0)])
    # Both ask: each is put right, and every log has one line for this End.
    run.command("guest", "move_untold", {"unit": UNIT, "dz_in": 3.0})
    run.command("host", "end_again", {"unit": UNIT})
    expect("two tables ask about one End", [(0.0, 0, 2), (0.0, 2, 2), (0.0, 2, 1)])


def _starts(run) -> None:
    """All players are on one side, so the host and a guest may both act. One activation at a time, and nothing is spent before."""
    ours, theirs = "mp2_los_host", "mp2_los_guest"

    def seen(states: dict[str, dict]) -> list[tuple]:
        """Per player: is their unit being played at their table, and has it used its start there."""
        return [(states[r]["open"][u], bool(states[r]["units"][u]["started"])) for r, u in (("host", ours), ("guest", theirs))]

    def expect(label: str, wanted: list[tuple], stays_s: float = 1.0) -> None:
        run.wait_condition(label, lambda s: seen(s) == wanted, timeout=20, diagnostic=lambda s: f"{seen(s)}, wanted {wanted}")
        time.sleep(stays_s)
        if seen(run.states()) != wanted:
            raise RuntimeError(f"{label}: it did not stay like that: {seen(run.states())}")
        print(f"[mp2] PASS {label}: {wanted}")

    for role in run.clients:
        run.command(role, "computer_seat", {"slot": 4})
    # Both press while neither can hear of the other: the host's table decides, the guest reads why.
    run.proxies["guest"].freeze(2.0)
    time.sleep(0.2)  # what the proxy had begun to read is through, nothing after it
    run.command("guest", "press_activate", {"unit": theirs})
    run.command("host", "press_activate", {"unit": ours})
    run.wait_condition(
        "the guest reads who plays", lambda s: s["guest"]["notice"].startswith("Wait. "), timeout=20,
        diagnostic=lambda s: f"{s['guest']['notice']!r} {seen(s)}")   # read at once: a message is gone after four seconds
    expect("two starts in one moment are one", [(True, True), (False, False)])
    run.command("host", "press_end", {"unit": ours})
    expect("the host's activation is over", [(False, True), (False, False)])
    # The host does not answer for eight seconds: the guest waits, and nothing is spent before the answer. After ten the guest
    # gives the silent link up, and a start belongs to one unbroken link.
    run.proxies["guest"].freeze(8.0)
    time.sleep(0.2)  # else the request and its answer can still slip through
    run.command("guest", "press_activate", {"unit": theirs})
    time.sleep(2.0)
    expect("a silent host is waited for", [(False, True), (False, False)], 3.0)
    expect("the start begins with the answer", [(False, True), (True, True)])
    run.command("guest", "press_end", {"unit": theirs})
    expect("the guest's activation is over", [(False, True), (False, True)])
    for role in run.clients:
        run.command(role, "computer_seat", {"slot": 0})


def scenario(run) -> None:
    _all(run, "setup")
    states = run.wait_condition("fixture on three tables", lambda s: all(v.get("fixture_ready") for v in s.values()))
    _repairs(run)
    _starts(run)
    figures = len(states["host"]["objects"])
    count = int((states["host"].get("table_number") or ["", 0])[1])

    # 1. A guest's Clear Table is refused, also while its link is breaking: nothing is sent and nothing is cleared.
    run.command("guest", "ask_clear")
    run.proxies["guest"].freeze(60.0)
    time.sleep(0.2)  # longer than one look of the proxy: what it had begun to read is through, nothing after it
    run.command("guest", "confirm_clear")
    _returns(run, "guest")
    _same_table(run, "a guest's clear changes nothing", count, figures, 0)

    # 2. The host clears: every table is empty under one new number.
    run.command("host", "ask_clear")
    run.command("host", "confirm_clear")
    count += 1
    _same_table(run, "the host's clear empties every table once", count, 0, 0)

    # 3. New marks everywhere; each guest in turn is away for a moment. Nobody replaced the table.
    _all(run, "mark")
    for role in GUESTS:
        _returns(run, role)
        _same_table(run, f"{role} keeps the new marks on its return", count, 0, 2)

    # 4. Three presses at the same moment: the guests are refused, the host's one clear counts.
    _all(run, "ask_clear")
    _all(run, "confirm_clear")
    count += 1
    _same_table(run, "three presses at the same moment are one clear", count, 0, 0)

    # 5. The host clears while a guest is away: the guest's old marks go with the old table.
    _all(run, "mark")
    run.command("host", "ask_clear")
    run.proxies["guest"].cut(AWAY_S)
    run.command("host", "confirm_clear")
    time.sleep(AWAY_S)
    run.proxies["guest"].restore()
    count += 1
    _same_table(run, "a clear missed while away is seen on return", count, 0, 0)

    _new_boards(run)


def _boards(states: dict[str, dict]) -> str:
    return repr({role: (s.get("board"), s.get("board_card_visible")) for role, s in states.items()})


def _wait_boards(run, label: str, board: str, asked: tuple[str, ...]) -> None:
    """All three show `board`, and the question stands on the screens of `asked` only; it stays like that."""
    def shown(states: dict[str, dict]) -> bool:
        return all(s.get("board") == board and s.get("board_card_visible") == (role in asked) for role, s in states.items())

    run.wait_condition(label, shown, timeout=30, diagnostic=_boards)
    time.sleep(1.0)
    if not shown(run.states()):
        raise RuntimeError(f"{label}: it did not stay like that: {_boards(run.states())}")
    print(f"[mp2] PASS {label}")


def _new_boards(run) -> None:
    run.command("host", "lay_board", {"seed": 42})
    for role in GUESTS:
        _returns(run, role)  # the board comes with the full table
    old = str(run.states()["host"].get("board"))
    _wait_boards(run, "one board on three tables", old, ())

    # 6. A guest asks. The host's Yes is not enough, the third player's is the last one.
    run.command("guest", "new_board")
    _wait_boards(run, "a guest asks, the two others have the question", old, ("host", "guest2"))
    run.command("host", "answer_board_card", {"yes": True})
    _wait_boards(run, "one Yes of two lays nothing", old, ("guest2",))
    run.command("guest2", "answer_board_card", {"yes": True})
    states = run.wait_condition("the last Yes lays a new board",
                                lambda s: all(v.get("board") not in ("", old) for v in s.values()), timeout=30, diagnostic=_boards)
    new = str(states["host"].get("board"))
    _wait_boards(run, "the same new board on three tables", new, ())

    # 7. The host asks. One No ends it for everybody; so does a player who loses the link.
    run.command("host", "new_board")
    _wait_boards(run, "the host asks both guests", new, GUESTS)
    run.command("guest", "answer_board_card", {"yes": False})
    _wait_boards(run, "one No ends it on every table", new, ())
    run.command("host", "new_board")
    _wait_boards(run, "the host asks once more", new, GUESTS)
    run.command("guest", "answer_board_card", {"yes": True})
    _returns(run, "guest2")
    _wait_boards(run, "a lost link ends it, and the old board stays", new, ())
