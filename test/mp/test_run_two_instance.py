import copy
import socket
import sys
import tempfile
import threading
import time
from pathlib import Path
import unittest
from unittest import mock


sys.path.insert(0, str(Path(__file__).resolve().parent))
import run_two_instance as driver  # noqa: E402


class RegimentLandingTest(unittest.TestCase):
    def landing(self, fault=None):
        # The ack is visible one poll before each new state. In particular both old
        # trays still match when the host has already acknowledged its Advance.
        run = driver.Run.__new__(driver.Run)
        run.seq = {"host": 0, "guest": 0}
        block = dict(tray=[0, 0, 0], members=[[0, 0]], member_ids=[9800], alive=[True],
                     frontage=1, fatigued=False, heroes=[], digest="host", wounds_taken=0)
        boards = {role: dict(last_seq=0, fixture_ready=True, rules=1, units={"mp2_reg_h1": copy.deepcopy(block)},
                             reg_received={}, one_core={"checks_ok": 0, "received": dict(activation_mismatch=0, activation_check=0)}) for role in run.seq}
        host, guest = (run._unit(boards, role, "mp2_reg_h1") for role in run.seq)
        pending = []
        case = "rewind"
        run.clients = {role: mock.Mock(lines=[]) for role in run.seq}

        def command(role, action, payload=None):
            nonlocal case
            pending[:] = [copy.deepcopy(boards)]
            run.seq[role] += 1
            boards[role]["last_seq"] = run.seq[role]
            if action == "regiment_core_landing":
                host["tray"][0] = 0.1
                guest.update(copy.deepcopy(host))
                if fault == "pose":
                    guest["tray"][0] = 0
                elif fault == "member":
                    guest["member_ids"].clear()
                    guest["members"].clear()
            elif action == "regiment_rewind":
                guest["digest"] = "different"
                guest["tray"][0] = 0
            elif action == "regiment_corrupt":
                case = payload["case"]
                if case == "yaw":
                    guest["tray"][2] += 0.01745
                elif case == "wrapped":
                    guest["tray"][2] += driver.math.tau
                elif case == "frontage":
                    guest["frontage"] += 1
                elif case == "alive":
                    guest["alive"][0] = False
                elif case == "heroes":
                    guest["heroes"] = ["hero"]
                guest["digest"] = "different" if case != "wrapped" else host["digest"]
            elif action == "regiment_mismatch":
                core = boards["guest"]["one_core"]
                # A false success even though the repair never arrived, or a
                # needless resend for an equivalent yaw.
                repair = case != "wrapped" or fault == case
                if repair:
                    boards["host"]["one_core"]["received"]["activation_mismatch"] += 1
                core["received"]["activation_check"] += 1 + int(repair)
                if repair:
                    counts = boards["guest"]["reg_received"]
                    methods = ["sync_regiment_pose"]
                    if case == "frontage":
                        methods.append("sync_regiment_frontage")
                    if case == "alive":
                        methods.append("sync_model_wounds")
                    for method in methods:
                        counts[method] = counts.get(method, 0) + (2 if fault == "duplicate" else 1)
                if fault != case:
                    guest.update(copy.deepcopy(host))
                if fault == "rounding" and case == "wrapped":
                    # The same facing can move a member across a rounding boundary.
                    guest["digest"] = "rounded apart"
                    guest["members"][0][0] += 0.0001
                core["checks_ok"] += 1
                if repair and fault == "late_notice":
                    # The guest's retry has landed before the host's periodic
                    # snapshot has counted the notice that prompted it.
                    delayed = copy.deepcopy(boards)
                    delayed["host"]["one_core"]["received"]["activation_mismatch"] -= 1
                    pending.append(delayed)
            elif action == "regiment_wound":
                host["wounds_taken"] = guest["wounds_taken"] = 1
            return {"seq": run.seq[role]}

        def wait(label, predicate, timeout=None, diagnostic=None):
            for _ in range(3):
                state = run.states()
                if predicate(state):
                    return state
            raise driver.HarnessFailure(f"{label}: {diagnostic(state)}")

        run.command = command
        run.states = lambda: pending.pop() if pending else copy.deepcopy(boards)
        run.wait_condition = wait
        with mock.patch("builtins.print"):
            run._regiment_landing_scenario()
        self.assertFalse(pending, "wound accepted before the acknowledged state")

    def test_delayed_snapshots_match(self):
        self.landing()

    def test_silent_full_turn_with_submillimetre_rounding(self):
        self.landing("rounding")

    def test_notice_snapshot_can_follow_guest_retry(self):
        self.landing("late_notice")

    def test_stale_guest_pose_fails(self):
        with self.assertRaisesRegex(driver.HarnessFailure, "mp2_reg_h1.*tray.*100.0 mm"):
            self.landing("pose")

    def test_missing_guest_member_fails(self):
        with self.assertRaisesRegex(driver.HarnessFailure, "mp2_reg_h1.*missing.*9800"):
            self.landing("member")

    def test_duplicate_repair_fails_even_if_the_result_matches(self):
        with self.assertRaisesRegex(driver.HarnessFailure, "mp2_reg_h1.*sync_regiment_pose"):
            self.landing("duplicate")

    def test_end_must_repair_each_difference_once_and_leave_a_full_turn_alone(self):
        for case in ("yaw", "frontage", "alive", "heroes", "wrapped"):
            with self.subTest(case=case), self.assertRaisesRegex(driver.HarnessFailure, f"mp2_reg_h1.*{case}"):
                self.landing(case)


class CoopRegimentsFlagTest(unittest.TestCase):
    def test_coop_regiments_only_parses(self):
        with mock.patch.object(sys, "argv", ["run_two_instance.py", "--run-dir", "/tmp/mp2", "--coop-regiments-only"]):
            args = driver.parse_args()
        self.assertTrue(args.coop_regiments_only)
        self.assertFalse(args.include_coop_regiments)

    def test_coop_regiments_flag_defaults_off(self):
        with mock.patch.object(sys, "argv", ["run_two_instance.py", "--run-dir", "/tmp/mp2"]):
            args = driver.parse_args()
        self.assertFalse(args.coop_regiments_only)
        self.assertFalse(args.include_coop_regiments)


class DriverHelpersTest(unittest.TestCase):
    def test_first_difference_names_nested_property(self):
        left = {"units": {"u1": {"fatigued": False}}}
        right = {"units": {"u1": {"fatigued": True}}}

        self.assertEqual(
            driver.first_difference(left, right),
            "state.units.u1.fatigued: host=False, guest=True",
        )

    def test_deterministic_view_only_replaces_room_code(self):
        raw = [{
            "name": "fixture",
            "host": {"room": "ABC234", "round": 1, "battle_log_tail": ["Room code: ABC-234"]},
            "guest": {"room": "ABC234", "round": 1, "battle_log_tail": ["Room code: ABC-234"]},
        }]
        untouched = copy.deepcopy(raw)

        view = driver.deterministic_view(raw)

        self.assertEqual(view[0]["host"]["room"], "<room>")
        self.assertEqual(view[0]["guest"]["room"], "<room>")
        self.assertEqual(view[0]["host"]["round"], 1)
        self.assertEqual(view[0]["host"]["battle_log_tail"], ["Room code: <room>"])
        self.assertEqual(raw, untouched)

    def test_core_loaded_needs_the_mark_and_no_missing_mark(self):
        self.assertTrue(driver.core_loaded(["x", "core: NmlCore loaded", "y"]))
        self.assertFalse(driver.core_loaded(["x", "y"]))
        self.assertFalse(driver.core_loaded(["core: NmlCore NOT loaded - the decision tree plays; reinstall the game"]))
        self.assertFalse(driver.core_loaded(["core: NmlCore loaded", "core: NmlCore NOT loaded - again"]))

    def test_free_port_returns_a_bindable_local_port(self):
        port = driver.free_port()
        self.assertGreater(port, 0)
        self.assertLessEqual(port, 65535)

    def test_script_error_detector_covers_english_and_german_logs(self):
        self.assertIsNotNone(driver.SCRIPT_ERROR_RE.search("SCRIPT ERROR: invalid call"))
        self.assertIsNotNone(driver.SCRIPT_ERROR_RE.search("SKRIPTFEHLER: ungultiger Aufruf"))

    def test_worst_stall_reads_the_relay_warning_and_enforces_the_baseline(self):
        # #675 item 4: the measured guest baseline (10.5-10.8 s every green run) must stay GREEN
        # under STALL_LIMIT_S; a bigger gap, and a log without any stall line, behave sanely.
        self.assertEqual(driver.worst_stall_s(["MP2: guest joined room ABC234"]), 0.0)
        lines = [
            "Godot Engine v4.6.stable.official - https://godotengine.org",
            "WARNING: [Relay] main loop stalled 10.8s \u2014 heartbeats delayed (can trigger a relay timeout)",
            "WARNING: [Relay] main loop stalled 3.2s \u2014 heartbeats delayed (can trigger a relay timeout)",
        ]
        self.assertEqual(driver.worst_stall_s(lines), 10.8)
        self.assertLessEqual(driver.worst_stall_s(lines), driver.STALL_LIMIT_S)
        self.assertGreater(
            driver.worst_stall_s(["WARNING: [Relay] main loop stalled 15.4s \u2014 heartbeats delayed"]),
            driver.STALL_LIMIT_S,
        )


def echo_server() -> tuple[socket.socket, int]:
    """A local echo target for the proxy tests (each accepted connection is echoed and closed)."""
    server = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
    server.bind(("127.0.0.1", 0))
    server.listen(8)

    def accept_loop() -> None:
        while True:
            try:
                conn, _ = server.accept()
            except OSError:
                return

            def pump(client: socket.socket = conn) -> None:
                try:
                    while True:
                        data = client.recv(1024)
                        if not data:
                            return
                        client.sendall(data)
                except OSError:
                    pass
                finally:
                    client.close()

            threading.Thread(target=pump, daemon=True).start()

    threading.Thread(target=accept_loop, daemon=True).start()
    return server, int(server.getsockname()[1])


class StallProxyCutTest(unittest.TestCase):
    """Step 23: cut() closes the live pair and refuses new ones; restore() accepts again."""

    def test_cut_closes_the_live_pair_and_restore_accepts_again(self):
        server, target = echo_server()
        proxy = driver.StallProxy(target)
        try:
            client = socket.create_connection(("127.0.0.1", proxy.port), timeout=2)
            client.sendall(b"ping")
            self.assertEqual(client.recv(4), b"ping")

            proxy.cut(0.3)
            try:
                self.assertEqual(client.recv(1), b"")  # the proxy closed the pair
            except ConnectionResetError:
                pass
            client.close()

            refused = socket.create_connection(("127.0.0.1", proxy.port), timeout=1)
            refused.settimeout(1.0)
            try:
                self.assertEqual(refused.recv(1), b"")  # accepted, then closed at once
            except (ConnectionResetError, socket.timeout):
                pass
            refused.close()

            proxy.restore()
            again = socket.create_connection(("127.0.0.1", proxy.port), timeout=2)
            again.settimeout(2.0)
            again.sendall(b"pong")
            self.assertEqual(again.recv(4), b"pong")
            again.close()
        finally:
            proxy.close()
            server.close()

    def test_freeze_still_flows_after_the_window(self):
        server, target = echo_server()
        proxy = driver.StallProxy(target)
        try:
            client = socket.create_connection(("127.0.0.1", proxy.port), timeout=2)
            client.sendall(b"ping")
            self.assertEqual(client.recv(4), b"ping")
            proxy.freeze(0.2)
            client.settimeout(2.0)
            client.sendall(b"held")
            self.assertEqual(client.recv(4), b"held")
            client.close()
        finally:
            proxy.close()
            server.close()


class FakeProc:
    def wait(self, timeout: float | None = None) -> int:
        return 0


class FakeClient:
    """A peer whose state file shows `states[0]` until the harness first sleeps, then `states[1]`:
    the ack was seen, the state file has not landed yet (or is mid-replace and reads as {})."""

    def __init__(self, tmp: Path, role: str, before: dict, after: dict, on_sleep: list) -> None:
        self.role = role
        self.command_path = tmp / f"{role}.command.json"
        self.proc = FakeProc()
        self.lines: list[str] = []
        self._before, self._after, self._on_sleep = before, after, on_sleep

    def state(self) -> dict:
        return self._after if self._on_sleep else self._before

    def assert_alive(self) -> None:
        return None


class LeaveStateRaceTest(unittest.TestCase):
    """The host acks leave_to_menu BEFORE it writes the state file that carries left_state, and that file is
    replaced every 100 ms (by remove + rename until #4230, by one atomic rename since): a one-shot read right
    after the ack saw {} or a stale state
    ("leave: load after leaving returned None", PR 2763, and the guest twin "guest notice after inf s")."""

    GOOD = {"left": True, "load_gate": 7, "relay_connected": False, "mp_peer_relay": False}

    def make_run(self, tmp: Path, host_before: dict, host_after: dict, guest: list[dict]):
        argv = ["run_two_instance.py", "--run-dir", str(tmp)]
        with mock.patch.object(sys, "argv", argv):
            run = driver.Run(driver.parse_args(), tmp)
        slept: list[bool] = []
        replies = iter(guest)
        host = FakeClient(tmp, "host", host_before, host_after, slept)
        guest_client = FakeClient(tmp, "guest", {}, {}, slept)
        guest_client.state = lambda: next(replies, {})  # type: ignore[method-assign]
        run.clients = {"host": host, "guest": guest_client}  # type: ignore[dict-item]
        run.command = lambda *a, **k: {"ok": True}  # type: ignore[method-assign]
        run.scenario_deadline = None
        return run, slept

    def run_scenario(self, scenario: str, host_before: dict, host_after: dict, guest: list[dict]) -> None:
        with tempfile.TemporaryDirectory() as raw:
            run, slept = self.make_run(Path(raw), host_before, host_after, guest)

            def fake_sleep(_seconds: float) -> None:
                slept.append(True)

            with mock.patch.object(driver.time, "sleep", fake_sleep):
                getattr(run, scenario)()

    def test_leave_waits_for_the_state_that_follows_the_ack(self):
        noticed = [{"host_left_at": time.time() + 0.1}] * 50
        for label, before in (("state file missing", {}), ("stale state", {"left_state": {}})):
            with self.subTest(label):
                self.run_scenario("leave_scenario", before, {"left_state": self.GOOD}, list(noticed))

    def test_leave_still_fails_on_a_wrong_load_gate(self):
        # The wait must not turn the check into a pass: the answer that arrives is still judged.
        bad = dict(self.GOOD, load_gate=4)
        with self.assertRaises(driver.HarnessFailure) as caught:
            self.run_scenario("leave_scenario", {}, {"left_state": bad}, [{"host_left_at": time.time() + 0.1}] * 50)
        self.assertIn("load after leaving returned 4", str(caught.exception))

    def test_guest_notice_is_not_lost_to_a_second_read_of_a_missing_file(self):
        # Once the guest's state shows host_left_at, a later read that finds the file mid-replace ({}) must
        # not turn the notice into "inf" (never): the value that ended the wait is the one used.
        noticed = [{"host_left_at": time.time() + 0.1}, {}, {}]
        good = {"left_state": self.GOOD}
        self.run_scenario("leave_scenario", good, good, list(noticed))
        self.run_scenario("close_scenario", {}, {}, list(noticed))

    def test_a_guest_that_is_never_told_still_fails(self):
        with self.assertRaises(driver.HarnessFailure) as caught:
            with mock.patch.object(driver.time, "monotonic", side_effect=[0.0, 0.0, 6.0, 6.0, 6.0]):
                self.run_scenario("close_scenario", {}, {}, [{}])
        self.assertIn("guest notice after infs", str(caught.exception))


class StartupWaitTest(unittest.TestCase):
    def test_slow_guest_boot_and_handshake_are_waited_for_without_raising_the_timeout(self):
        class FakeClock:
            def __init__(self) -> None:
                self.now = 0.0

            def monotonic(self) -> float:
                return self.now

            def sleep(self, seconds: float) -> None:
                self.now += seconds

        class TimedClient:
            def __init__(self, state_fn) -> None:
                self.room_code: str | None = None
                self._state_fn = state_fn

            def state(self) -> dict:
                return self._state_fn(clock.now)

            def assert_alive(self) -> None:
                return None

        clock = FakeClock()
        guest_spawn = [0.0]

        def start_client(run, role: str, _relay_url: str, _room: str = "") -> TimedClient:
            if role == "host":
                client = TimedClient(lambda _now: {
                    "room": "ABC123",
                    "session_ready": clock.now >= 45.0,
                    "slot": 1,
                    "occupied_slots": [1, 2] if clock.now >= 45.0 else [1],
                })
                client.room_code = "ABC123"
            else:
                guest_spawn[0] = clock.now
                client = TimedClient(lambda now: {
                    "room": "ABC123" if now >= guest_spawn[0] + 35.0 else "",
                    "session_ready": now >= guest_spawn[0] + 45.0,
                    "slot": 2 if now >= guest_spawn[0] + 45.0 else 0,
                    "occupied_slots": [1, 2] if now >= guest_spawn[0] + 45.0 else [],
                })
            run.clients[role] = client
            return client

        args = mock.Mock(port=0, relay_python=sys.executable, memory_timeout=1.0)
        with tempfile.TemporaryDirectory() as raw:
            run = driver.Run(args, Path(raw))
            with mock.patch.object(driver, "wait_for_memory"), \
                    mock.patch.object(driver, "wait_for_port"), \
                    mock.patch.object(driver.subprocess, "Popen"), \
                    mock.patch.object(driver.time, "monotonic", clock.monotonic), \
                    mock.patch.object(driver.time, "sleep", clock.sleep), \
                    mock.patch.object(driver.Run, "_start_client", new=start_client):
                try:
                    run.start()
                finally:
                    if run.relay_log:
                        run.relay_log.close()


class LinkCutFlagTest(unittest.TestCase):
    def test_include_link_cut_parses(self):
        argv = ["run_two_instance.py", "--run-dir", "/tmp/mp2", "--include-link-cut"]
        with mock.patch.object(sys, "argv", argv):
            args = driver.parse_args()
        self.assertTrue(args.include_link_cut)

    def test_include_link_cut_defaults_off(self):
        argv = ["run_two_instance.py", "--run-dir", "/tmp/mp2"]
        with mock.patch.object(sys, "argv", argv):
            args = driver.parse_args()
        self.assertFalse(args.include_link_cut)
        self.assertFalse(args.dangerous_alloc_only)

    def test_dangerous_alloc_only_parses(self):
        argv = ["run_two_instance.py", "--run-dir", "/tmp/mp2", "--dangerous-alloc-only"]
        with mock.patch.object(sys, "argv", argv):
            args = driver.parse_args()
        self.assertTrue(args.dangerous_alloc_only)


class GuestAnswersDuringCutFlagTest(unittest.TestCase):
    def test_flag_implies_the_guest_owed_scenario(self):
        argv = ["run_two_instance.py", "--run-dir", "/tmp/mp2", "--guest-answers-during-cut"]
        with mock.patch.object(sys, "argv", argv):
            args = driver.parse_args()
        self.assertTrue(args.guest_answers_during_cut)
        self.assertTrue(args.guest_owed_cut)

    def test_flag_defaults_off(self):
        argv = ["run_two_instance.py", "--run-dir", "/tmp/mp2"]
        with mock.patch.object(sys, "argv", argv):
            args = driver.parse_args()
        self.assertFalse(args.guest_answers_during_cut)
        self.assertFalse(args.guest_owed_cut)


if __name__ == "__main__":
    unittest.main()
