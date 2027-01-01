#!/usr/bin/env python3
"""Run deterministic multiplayer regression scenarios against two real Godot peers."""

from __future__ import annotations

import argparse
import json
import math
import os
from pathlib import Path
import re
import select
import shlex
import shutil
import signal
import socket
import subprocess
import sys
import threading
import time
from typing import Callable

import three_tables

REPO = Path(__file__).resolve().parents[2]
HARNESS_SCENE = "res://test/mp/mp_two_instance_harness.tscn"
ROOM_RE = re.compile(r"MP2: host CODE ([A-Z0-9]+)")
SCRIPT_ERROR_RE = re.compile(
    r"SCRIPT ERROR|SKRIPTFEHLER|Parse Error|Parser Error|Parser-Fehler|Skriptfehler",
    re.IGNORECASE,
)
STALL_RE = re.compile(r"\[Relay\] main loop stalled ([0-9.]+)\s*s")
# The game prints one of these at start-up. Without NmlCore the one-core flow is inert (CoreActivation.applies() is
# false) and a green run proves nothing about it: --require-core fails the run when a peer did not load the core.
CORE_LOADED_MARK = "core: NmlCore loaded"
CORE_MISSING_MARK = "NmlCore NOT loaded"
# #675 item 4: the guest's headless scene load blocks its main loop 10.5-10.8 s on EVERY green
# run, so a 5 s hard limit would be permanently red. The assertion enforces the measured baseline
# with headroom instead: 15 s sits ~40% above the worst measured stall and at half the relay's
# 30 s peer timeout — the point where the warning itself says a drop becomes likely.
STALL_LIMIT_S = 15.0
MIN_AVAILABLE_MB = 3500
# Bug 4: one peer's live connection goes silent both ways this long (the live stalls were 13-28 s; a fresh
# socket worked at once). With a takeover relay the peer rejoins after its 10 s silence threshold, so a change
# made during the silence must reach both peers within FAST_LIMIT_S (threshold + a few seconds).
SILENCE_S = 20.0
FAST_LIMIT_S = 15.0
# Step 23: the host's link is cut for this long (the Windows test lost WLAN for ~10 s); the whole
# scenario must converge well inside the 120 s owner-request bound, so LINK_CUT_WAIT_S is the ceiling.
LINK_CUT_S = 10.0
LINK_CUT_WAIT_S = 40.0
STATE_SYNC_SETTLE_S = 3.0   # the guest rebuilds after the frame arrived (restore lock, models)
## 29(b): how long the guest's link stays dead after the host is already back.
REJOIN_RACE_GUEST_DELAY_S = 12.0
## MP1: the once-per-game Feat bearers of the feat-marks fixture -> the latch each one carries.
FEAT_MARKS = {
    "mp2_pierce_h": "shot_feat_used_piercing_feat",
    "mp2_pierce_g": "shot_feat_used_piercing_feat",
    "mp2_prot_h": "ignore_feat_used_protection_feat",
    "mp2_prot_g": "ignore_feat_used_protection_feat",
}
## GEN-12: the generated board the host lays (Tiefwerk; any seed the generator accepts).
GEN_BOARD_SEED = 42


class HarnessFailure(RuntimeError):
    pass


def atomic_json(path: Path, value: object) -> None:
    tmp = path.with_name(f".{path.name}.{os.getpid()}.tmp")
    tmp.write_text(json.dumps(value, indent=2, sort_keys=True) + "\n", encoding="utf-8")
    os.replace(tmp, path)


def read_json(path: Path) -> dict:
    try:
        value = json.loads(path.read_text(encoding="utf-8"))
        return value if isinstance(value, dict) else {}
    except (FileNotFoundError, json.JSONDecodeError, OSError):
        return {}


def available_memory_mb() -> int:
    for line in Path("/proc/meminfo").read_text(encoding="ascii").splitlines():
        if line.startswith("MemAvailable:"):
            return int(line.split()[1]) // 1024
    raise HarnessFailure("cannot read MemAvailable from /proc/meminfo")


def wait_for_memory(timeout: float) -> None:
    deadline = time.monotonic() + timeout
    while True:
        available = available_memory_mb()
        if available >= MIN_AVAILABLE_MB:
            print(f"[mp2] memory gate: {available} MB available")
            return
        if time.monotonic() >= deadline:
            raise HarnessFailure(
                f"memory gate timed out: {available} MB available, {MIN_AVAILABLE_MB} MB required"
            )
        time.sleep(1.0)


def free_port() -> int:
    with socket.socket(socket.AF_INET, socket.SOCK_STREAM) as sock:
        sock.bind(("127.0.0.1", 0))
        return int(sock.getsockname()[1])


def wait_for_port(port: int, timeout: float = 15.0) -> None:
    """#675 item 7: probe the relay with a well-formed HTTP GET, not a bare TCP
    connect. The websockets relay logs `ERROR opening handshake failed` for any
    connection that never sends HTTP bytes; a plain GET gets a clean HTTP error
    response (no error log) and tells us the listener is up just as well."""
    deadline = time.monotonic() + timeout
    probe = (
        b"GET / HTTP/1.1\r\n"
        b"Host: 127.0.0.1\r\n"
        b"User-Agent: mp-harness-port-probe\r\n"
        b"Connection: close\r\n"
        b"\r\n"
    )
    while time.monotonic() < deadline:
        try:
            with socket.create_connection(("127.0.0.1", port), timeout=0.25) as sock:
                sock.sendall(probe)
                head = sock.recv(64)
            if head.startswith(b"HTTP/"):
                return
            # A listener that answers non-HTTP bytes is still a listener on the
            # port we own; treat it as up rather than spinning to the timeout.
            return
        except OSError:
            time.sleep(0.05)
    raise HarnessFailure(f"relay did not listen on 127.0.0.1:{port} within {timeout:.0f}s")


def core_loaded(lines: list[str]) -> bool:
    """True when a peer log says NmlCore loaded and never says it did not."""
    return any(CORE_LOADED_MARK in line for line in lines) and not any(CORE_MISSING_MARK in line for line in lines)


def worst_stall_s(lines: list[str]) -> float:
    """#675 item 4: the largest '[Relay] main loop stalled Ns' gap in a peer log (0.0 if none)."""
    worst = 0.0
    for line in lines:
        match = STALL_RE.search(line)
        if match:
            worst = max(worst, float(match.group(1)))
    return worst


def kill_group(proc: subprocess.Popen | None) -> None:
    if proc is None or proc.poll() is not None:
        return
    try:
        os.killpg(os.getpgid(proc.pid), signal.SIGTERM)
        proc.wait(timeout=3)
    except (ProcessLookupError, PermissionError, subprocess.TimeoutExpired):
        try:
            os.killpg(os.getpgid(proc.pid), signal.SIGKILL)
            proc.wait(timeout=3)
        except (ProcessLookupError, PermissionError):
            pass
        except subprocess.TimeoutExpired:
            pass


class StallProxy:
    """A TCP proxy between one peer and the relay. freeze(s) stops the CURRENT connection in both directions
    for s seconds (bytes wait in the kernel buffers, as in a stalled Wi-Fi flow); a new connection flows.
    freeze(s, outage=True) also refuses new connections for s seconds (the whole link is down).
    cut(s) is the harder link cut the Windows host saw (WLAN off): every live pair is CLOSED at once and new
    connections are refused until restore(), so the client sees a closed socket, not a silent one."""

    def __init__(self, target_port: int):
        self.target_port = target_port
        self.listener = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
        self.listener.bind(("127.0.0.1", 0))
        self.listener.listen(8)
        self.port = int(self.listener.getsockname()[1])
        self.links: list[dict] = []
        self.refuse_until = 0.0
        threading.Thread(target=self._accept, daemon=True).start()

    def _accept(self) -> None:
        while True:
            try:
                client, _ = self.listener.accept()
                if time.monotonic() < self.refuse_until:
                    client.close()  # link down: the new socket fails at once
                    continue
                upstream = socket.create_connection(("127.0.0.1", self.target_port))
            except OSError:
                return
            link = {"frozen_until": 0.0, "socks": (client, upstream)}
            self.links.append(link)
            for src, dst in ((client, upstream), (upstream, client)):
                threading.Thread(target=self._pump, args=(link, src, dst), daemon=True).start()

    @staticmethod
    def _pump(link: dict, src: socket.socket, dst: socket.socket) -> None:
        try:
            while True:
                if src.fileno() < 0:
                    break  # cut(): another thread closed the pair
                if time.monotonic() < link["frozen_until"]:
                    time.sleep(0.02)
                    continue
                if not select.select([src], [], [], 0.05)[0]:
                    continue
                data = src.recv(65536)
                if not data:
                    break
                dst.sendall(data)
        except (OSError, ValueError):
            pass
        for sock in link["socks"]:
            try:
                sock.close()
            except OSError:
                pass

    def freeze(self, seconds: float, outage: bool = False) -> None:
        if not self.links:
            raise HarnessFailure("stall proxy: the peer has no connection to freeze")
        self.links[-1]["frozen_until"] = time.monotonic() + seconds
        if outage:
            self.refuse_until = time.monotonic() + seconds

    def cut(self, seconds: float) -> None:
        """Cut the link: close every live pair now, refuse new connections for s seconds."""
        self.refuse_until = time.monotonic() + seconds
        self._close_links()

    def restore(self) -> None:
        """Accept connections again (the cut window ends)."""
        self.refuse_until = 0.0

    def _close_links(self) -> None:
        links, self.links = self.links, []
        for link in links:
            for sock in link["socks"]:
                try:
                    sock.close()
                except OSError:
                    pass

    def close(self) -> None:
        self.listener.close()
        self._close_links()


class Client:
    def __init__(self, role: str, cmd: list[str], env: dict[str, str], run_dir: Path):
        self.role = role
        self.run_dir = run_dir
        self.log_path = run_dir / f"{role}.log"
        self.log_file = self.log_path.open("w", encoding="utf-8", buffering=1)
        self.lines: list[str] = []
        self.room_code: str | None = None
        self.proc = subprocess.Popen(
            cmd,
            cwd=REPO,
            env=env,
            stdout=subprocess.PIPE,
            stderr=subprocess.STDOUT,
            text=True,
            bufsize=1,
            start_new_session=True,
        )
        self.thread = threading.Thread(target=self._drain, daemon=True)
        self.thread.start()

    @property
    def state_path(self) -> Path:
        return self.run_dir / f"{self.role}.state.json"

    @property
    def ack_path(self) -> Path:
        return self.run_dir / f"{self.role}.ack.json"

    @property
    def command_path(self) -> Path:
        return self.run_dir / f"{self.role}.command.json"

    def _drain(self) -> None:
        assert self.proc.stdout is not None
        for raw in self.proc.stdout:
            line = raw.rstrip("\n")
            self.lines.append(line)
            self.log_file.write(line + "\n")
            match = ROOM_RE.search(line)
            if match and self.room_code is None:
                self.room_code = match.group(1)

    def state(self) -> dict:
        return read_json(self.state_path)

    def fatal_log_line(self) -> str | None:
        return next((line for line in self.lines if SCRIPT_ERROR_RE.search(line)), None)

    def assert_alive(self) -> None:
        fatal = self.fatal_log_line()
        if fatal:
            raise HarnessFailure(f"{self.role}: script error in log: {fatal}")
        code = self.proc.poll()
        if code is not None:
            raise HarnessFailure(f"{self.role}: Godot exited unexpectedly with code {code}")
        state = self.state()
        if state.get("failed"):
            raise HarnessFailure(f"{self.role}: {state.get('failure', 'harness failure')}")

    def close_log(self) -> None:
        self.thread.join(timeout=2)
        self.log_file.close()


class Run:
    def __init__(self, args: argparse.Namespace, run_dir: Path):
        self.args = args
        self.run_dir = run_dir
        self.rules_online = False
        self.second_wind = getattr(args, "second_wind_only", False)
        self.start_question = ""  # "yes" / "no": the host's rules-automation start question
        self.leave = ""  # "menu" = End Battle, "close" = the game window is closed
        self.silence = ""  # bug 4: "host" / "guest" = that peer's connection goes silent (stall proxy)
        self.outage = False  # bug 4: the whole link is down too (new connections fail during the silence)
        self.link_cut = False  # step 23: the host's link is cut and restored (proxy closes the sockets)
        self.rejoin_race = False  # 29(b): both links are cut at once, the host returns first
        self.guest_owed_cut = False  # #1882: the host waits on the guest, then cuts its own link
        self.guest_answers_during_cut = False  # #1882 part 2: the answer is given while the host is away
        self.feat_marks = False  # MP1: once-per-game Feat latches reach both tables and survive a guest rejoin
        self.one_core = False  # one-core P3 step 54: the activation digest check, its mismatch and the correction
        self.dangerous_alloc = False  # dangerous terrain wound_alloc remote peer pick + peer-drop mid-prompt fallback
        self.game_system = False  # game-system switch step 5: the table's system is host-owned and reaches a late joiner
        self.roll_off = False  # one-core-deploy/roll-off: each player presses for their own die, host draws from the core, both show it
        self.vanguard = False  # a room still deploying: the guest drags its Vanguard unit on after deploying it
        self.mission_reserves = False  # a roles mission online: the host rolls the mission reserves, the guest places a winner
        self.ambush_redeploy = False  # Ambush Re-Deployment online: the guest's card, the withdrawal and the return
        self.redeploy_guest_only = False  # only the guest holds the rule, so it is asked before the host's gate ran
        self.redeploy_setup = False  # Re-Deployment before the start online: the sides take turns across machines
        self.regiment = False  # M4b: a core landing of the host's regiment reaches the guest's tray and members
        self.regiment_wounds = ""
        self.coop_regiments = False  # co-op Regiments sides proof: two humans and a computer seat on two tables
        self.three_tables = False  # Clear Table with two guests: one number for everybody, kept through a lost link
        self.generated_board = ""  # GEN-12: "match" / "plant" - a host's generated board reaches a joining guest (or is refused)
        self.proxy: StallProxy | None = None
        self.proxies: dict[str, StallProxy] = {}
        self.seq = {"host": 0, "guest": 0, "guest2": 0}
        self.relay: subprocess.Popen | None = None
        self.relay_log = None
        self.clients: dict[str, Client] = {}
        self.xdg_dirs: list[Path] = []
        self.checkpoints: list[dict] = []
        self.scenario_deadline: float | None = None
        self.shutdown_failure: str | None = None

    def deadline(self, timeout: float) -> float:
        deadline = time.monotonic() + timeout
        if self.scenario_deadline is not None:
            return min(deadline, self.scenario_deadline)
        return deadline

    def start(self) -> None:
        wait_for_memory(self.args.memory_timeout)
        port = self.args.port or free_port()
        relay_url = f"ws://127.0.0.1:{port}"
        self.relay_url = relay_url
        self.relay_log = (self.run_dir / "relay.log").open("w", encoding="utf-8")
        self.relay = subprocess.Popen(
            [self.args.relay_python, str(REPO / "relay" / "relay_server.py"), "--port", str(port)],
            cwd=REPO,
            stdout=self.relay_log,
            stderr=subprocess.STDOUT,
            text=True,
            start_new_session=True,
        )
        wait_for_port(port)
        print(f"[mp2] relay: {relay_url}")
        proxied: tuple[str, ...] = ()
        if self.silence:
            proxied = (self.silence,)
        elif self.three_tables:
            proxied = three_tables.GUESTS
        elif self.rejoin_race:
            proxied = ("host", "guest")  # one relay hiccup takes both links down
        elif self.link_cut or self.guest_owed_cut or self.regiment_wounds == "rejoin":
            proxied = ("host",)
        for role in proxied:
            self.proxies[role] = StallProxy(port)
        # The single proxied role's proxy (silence / link-cut); rejoin-race has two and uses
        # self.proxies directly.
        self.proxy = next(iter(self.proxies.values()), None)
        urls = {role: (f"ws://127.0.0.1:{self.proxies[role].port}" if role in self.proxies else relay_url)
                for role in self.seq}
        self.client_urls = urls

        host = self._start_client("host", urls["host"])
        room = self.wait_value(
            "host room code",
            lambda: host.room_code,
            timeout=40,
            clients=(host,),
        )
        if self.regiment_wounds == "late":
            self.command("host", "setup")
        guest = self._start_client("guest", urls["guest"], str(room))
        self.wait_value(
            "guest joined room",
            lambda: guest.state().get("room") == room,
            timeout=40,
            clients=(guest,),
        )
        self.wait_condition(
            "both peers report the same room and slots [1, 2]",
            lambda states: (
                all(state.get("session_ready") for state in states.values())
                and {state.get("room") for state in states.values()} == {room}
                and all(state.get("occupied_slots") == [1, 2] for state in states.values())
            ),
            timeout=40,
        )
        if self.three_tables:
            three_tables.start_third(self, str(room))

    def _start_client(self, role: str, relay_url: str, room: str = "") -> Client:
        xdg = self.run_dir / f".xdg-{role}-{len(self.xdg_dirs)}"
        xdg.mkdir()
        self.xdg_dirs.append(xdg)
        env = os.environ.copy()
        env["XDG_DATA_HOME"] = str(xdg)
        cmd = shlex.split(self.args.godot) + [
            "--headless",
            "--path",
            str(REPO),
            HARNESS_SCENE,
            "--",
            "--role",
            role,
            "--relay-url",
            relay_url,
            "--run-dir",
            str(self.run_dir),
            "--seed",
            str(self.args.seed),
        ]
        if self.link_cut or self.rejoin_race or self.guest_owed_cut or self.regiment_wounds == "rejoin" or self.three_tables:
            cmd += ["--expect-link-cut"]
        if self.regiment:
            cmd += ["--regiment"]
        if self.coop_regiments:
            cmd += ["--coop-regiments"]
        if self.regiment_wounds:
            cmd += ["--regiment-wounds", self.regiment_wounds]
        if self.three_tables:
            cmd += ["--three-tables"]
        if room:
            cmd += ["--code", room]
        if self.rules_online:
            cmd += ["--rules-online"]
        if self.feat_marks:
            cmd += ["--feat-marks"]
        if self.mission_reserves:
            cmd += ["--mission-reserves"]
        if self.vanguard:
            cmd += ["--vanguard"]
        if self.ambush_redeploy:
            cmd += ["--ambush-redeploy"]
        if self.redeploy_setup:
            cmd += ["--redeploy-setup"] + (["--redeploy-guest-only"] if self.redeploy_guest_only else [])
        if self.one_core or self.dangerous_alloc:
            cmd += ["--one-core"]
        if self.leave:
            cmd += ["--leave"]
        client = Client(role, cmd, env, self.run_dir)
        self.clients[role] = client
        return client

    def wait_value(
        self,
        label: str,
        supplier: Callable[[], object],
        timeout: float,
        clients: tuple[Client, ...] | None = None,
    ) -> object:
        deadline = self.deadline(timeout)
        watched = clients or tuple(self.clients.values())
        while time.monotonic() < deadline:
            for client in watched:
                client.assert_alive()
            value = supplier()
            if value:
                return value
            time.sleep(0.05)
        raise HarnessFailure(f"timeout waiting for {label}")

    def states(self) -> dict[str, dict]:
        return {role: client.state() for role, client in self.clients.items()}

    def wait_condition(
        self,
        label: str,
        predicate: Callable[[dict[str, dict]], bool],
        timeout: float | None = None,
        diagnostic: Callable[[dict[str, dict]], str] | None = None,
    ) -> dict[str, dict]:
        deadline = self.deadline(timeout or self.args.timeout)
        last: dict[str, dict] = {}
        while time.monotonic() < deadline:
            for client in self.clients.values():
                client.assert_alive()
            last = self.states()
            if len(last) == len(self.clients) and all(last.values()) and predicate(last):
                return last
            time.sleep(0.05)
        atomic_json(self.run_dir / "timeout-state.json", last)
        detail = f"; {diagnostic(last)}" if diagnostic else ""
        raise HarnessFailure(
            f"timeout waiting for {label}{detail}; last states saved to timeout-state.json"
        )

    def command(self, role: str, action: str, payload: dict | None = None) -> dict:
        client = self.clients[role]
        self.seq[role] += 1
        seq = self.seq[role]
        atomic_json(client.command_path, {"seq": seq, "action": action, "args": payload or {}})
        ack = self.wait_value(
            f"{role} ack {seq} ({action})",
            lambda: (value if int((value := read_json(client.ack_path)).get("seq", 0)) == seq else None),
            timeout=self.args.timeout,
        )
        assert isinstance(ack, dict)
        if not ack.get("ok"):
            raise HarnessFailure(f"{role}: {action} rejected: {ack.get('error', 'unknown error')}")
        return ack

    def command_both(self, action: str) -> None:
        # Commands are independent and setup-only; game actions are always sent to the acting peer.
        self.command("host", action)
        self.command("guest", action)

    @staticmethod
    def _unit(states: dict[str, dict], role: str, unit: str) -> dict:
        return states.get(role, {}).get("units", {}).get(unit, {})

    def require_unit_value(
        self, states: dict[str, dict], unit: str, prop: str, expected: object
    ) -> bool:
        return all(self._unit(states, role, unit).get(prop) == expected for role in ("host", "guest"))

    def unit_diagnostic(
        self, states: dict[str, dict], unit: str, prop: str, expected: object
    ) -> str:
        for role in ("host", "guest"):
            actual = self._unit(states, role, unit).get(prop, "<missing>")
            if actual != expected:
                return f"{role} unit {unit} property {prop}: expected {expected!r}, got {actual!r}"
        return f"unit {unit} property {prop} reached {expected!r}; another condition did not converge"

    def checkpoint(self, name: str, states: dict[str, dict] | None = None,
                   compare_units: bool = True) -> None:
        states = self.stable_states(states)
        keys = ("round", "units", "rules", "turn") if compare_units else ("round", "rules", "turn")
        host_core = {key: states["host"].get(key) for key in keys}
        guest_core = {key: states["guest"].get(key) for key in keys}
        if host_core != guest_core:
            detail = first_difference(host_core, guest_core)
            raise HarnessFailure(f"{name}: state divergence, {detail}")
        record = {"name": name, "host": states["host"], "guest": states["guest"]}
        self.checkpoints.append(record)
        atomic_json(self.run_dir / f"{len(self.checkpoints):02d}-{name}.json", record)
        print(f"[mp2] PASS {name}")

    def stable_states(
        self, initial: dict[str, dict] | None = None, stable_for: float = 0.35, timeout: float = 5.0
    ) -> dict[str, dict]:
        """Wait until complete snapshots stop changing after their action predicate passed."""
        previous = initial or self.states()
        stable_since = time.monotonic()
        deadline = self.deadline(timeout)
        while time.monotonic() < deadline:
            for client in self.clients.values():
                client.assert_alive()
            current = self.states()
            if current != previous:
                previous = current
                stable_since = time.monotonic()
            elif time.monotonic() - stable_since >= stable_for:
                return current
            time.sleep(0.05)
        raise HarnessFailure("snapshots did not become quiescent within 5s")

    def second_wind_scenario(self) -> None:
        """Second Wind online: at the round's close the host is asked first, then the guest on its own screen; the guest's
        choice is booked by the host and mirrored back, and the round goes on."""
        carriers = ("mp2_sw_host", "mp2_sw_guest")
        self.command_both("setup")
        self.wait_condition("fixture on both peers", lambda s: all(v.get("fixture_ready") for v in s.values()))
        self.command_both("set_automatic")
        self.wait_condition("agreed Automatic room", lambda s: all(v.get("rules") == 1 for v in s.values()))
        self.command_both("setup_second_wind")
        self.wait_condition("both carriers on both tables", lambda s: all(self._unit(s, r, u) for r in s for u in carriers))
        self.command("host", "second_wind_activate", {"unit": "mp2_sw_host", "slot": 1})
        cards = lambda s: "cards=%r log=%r" % ({r: s[r].get("sw_card") for r in s}, s["host"].get("battle_log_tail", [])[-4:])
        self.wait_condition("the host's seat is asked first",
                            lambda s: "P1" in s["host"].get("sw_card", "") and not s["guest"].get("sw_card"), diagnostic=cards)
        self.command("host", "second_wind_press", {"button": "Not this round"})
        self.wait_condition("the guest is asked on its own screen",
                            lambda s: "P2" in s["guest"].get("sw_card", ""), timeout=20, diagnostic=cards)
        self.command("guest", "second_wind_press", {"button": "Retinue"})
        states = self.wait_condition(
            "the guest's carrier stands open and used on both tables, the round goes on",
            lambda s: self.require_unit_value(s, "mp2_sw_guest", "activated", False)
            and self.require_unit_value(s, "mp2_sw_guest", "second_wind_used", True)
            and all(v.get("round") == 1 and v.get("turn") == 2 and not v.get("sw_card") for v in s.values()),
            diagnostic=cards,
        )
        self.checkpoint("second-wind-taken", states)
        print("[mp2] PASS second wind (host asked first, the guest took its second activation)")

    def scenario(self) -> None:
        self.scenario_deadline = time.monotonic() + self.args.timeout
        if self.second_wind:
            self.second_wind_scenario()
            return
        if self.start_question:
            self._start_question_scenario()
            return
        if self.leave:
            self.leave_scenario() if self.leave == "menu" else self.close_scenario()
            return
        if self.silence:
            self.silence_scenario()
            return
        if self.link_cut:
            self.link_cut_scenario()
            return
        if self.three_tables:
            three_tables.scenario(self)
            return
        if self.rejoin_race:
            self.rejoin_race_scenario()
            return
        if self.guest_owed_cut:
            self.guest_owed_cut_scenario()
            return
        if self.feat_marks:
            self.feat_marks_scenario()
            return
        if self.one_core:
            if getattr(self.args, "push_drag_only", None):
                self._push_drag_scenario()
            else:
                self._one_core_scenario()
            return
        if self.dangerous_alloc:
            self._dangerous_alloc_scenario()
            return
        if self.game_system:
            self.game_system_scenario()
            return
        if self.roll_off:
            self.roll_off_scenario()
            return
        if self.mission_reserves:
            self.mission_reserves_scenario()
            return
        if self.vanguard:
            self.vanguard_scenario()
            return
        if self.ambush_redeploy:
            self.ambush_redeploy_scenario()
            return
        if self.redeploy_setup:
            self.redeploy_setup_scenario()
            return
        if self.regiment_wounds:
            self._regiment_wounds_scenario()
            return
        if self.regiment:
            self._regiment_landing_scenario()
            return
        if self.coop_regiments:
            self._coop_regiments_scenario()
            return
        if self.generated_board:
            self.generated_board_scenario()
            return
        self.command_both("setup")
        states = self.wait_condition(
            "fixture on both peers", lambda s: all(v.get("fixture_ready") for v in s.values())
        )
        self.checkpoint("fixture", states)
        # Bug 5: one join = one handshake (the guest announced on connected_to_server AND room_joined,
        # and each pass pushed the full state and the biome again).
        passes = [line for line in self.clients["host"].lines if "passed handshake" in line]
        if len(passes) != 1:
            raise HarnessFailure(f"one join must be one handshake; the host logged {len(passes)}: {passes}")

        if self.rules_online:
            self._rules_online_scenario()
            atomic_json(self.run_dir / "snapshots.json", self.checkpoints)
            return

        # Combat effects in co-op: five cues from the resolving peer, drawn exactly once on each side.
        self.command("host", "vfx_burst")
        states = self.wait_condition(
            "five combat-effect cues drawn on both peers",
            lambda s: all(v.get("vfx_cues") == 5 for v in s.values()),
            diagnostic=lambda s: "vfx_cues: " + repr({r: s[r].get("vfx_cues") for r in s}),
        )
        self.command_both("snapshot")
        time.sleep(1.0)
        states = self.wait_condition(
            "still exactly five cues a second later (no duplicate, no echo)",
            lambda s: all(v.get("vfx_cues") == 5 for v in s.values()),
            diagnostic=lambda s: "vfx_cues: " + repr({r: s[r].get("vfx_cues") for r in s}),
        )
        self.checkpoint("vfx-cues-once", states)

        self.command("host", "place_spell")
        states = self.wait_condition(
            "spell token and modifier on both peers",
            lambda s: self.require_unit_value(s, "mp2_spell", "spell_records", 1)
            and all("Harness Round Buff" in self._unit(s, r, "mp2_spell").get("markers", [[]])[0]
                    for r in ("host", "guest")),
        )
        self.checkpoint("spell-placed", states)

        self.command("host", "advance_round")
        states = self.wait_condition(
            "round-duration spell expired on both peers",
            lambda s: all(v.get("round") == 2 for v in s.values())
            and self.require_unit_value(s, "mp2_spell", "spell_records", 0)
            and all("Harness Round Buff" not in self._unit(s, r, "mp2_spell").get("markers", [[]])[0]
                    for r in ("host", "guest")),
            diagnostic=lambda s: self.unit_diagnostic(s, "mp2_spell", "spell_records", 0),
        )
        self.checkpoint("spell-expired", states)

        self.command("host", "set_fatigue")
        states = self.wait_condition(
            "fatigue set on both peers",
            lambda s: self.require_unit_value(s, "mp2_fatigue", "fatigued", True),
        )
        self.checkpoint("fatigue-set", states)

        self.command("host", "advance_round")
        states = self.wait_condition(
            "fatigue cleared on both peers",
            lambda s: all(v.get("round") == 3 for v in s.values())
            and self.require_unit_value(s, "mp2_fatigue", "fatigued", False),
            diagnostic=lambda s: self.unit_diagnostic(s, "mp2_fatigue", "fatigued", False),
        )
        self.checkpoint("fatigue-cleared", states)

        self.command_both("enable_growth")
        states = self.wait_condition(
            "growth carrier enabled on both peers",
            lambda s: self.require_unit_value(s, "mp2_growth", "in_reserve", False)
            and self.require_unit_value(s, "mp2_growth", "growth", 0),
        )
        self.checkpoint("growth-enabled", states)

        for expected_round, expected_growth in ((4, 1), (5, 2)):
            self.command("host", "advance_round")
            states = self.wait_condition(
                f"growth {expected_growth} on both peers",
                lambda s, rnd=expected_round, growth=expected_growth: (
                    all(v.get("round") == rnd for v in s.values())
                    and self.require_unit_value(s, "mp2_growth", "growth", growth)
                ),
                diagnostic=lambda s, growth=expected_growth: self.unit_diagnostic(
                    s, "mp2_growth", "growth", growth
                ),
            )
            self.checkpoint(f"growth-{expected_growth}", states)

        self.command("host", "hover_los")
        self.command("guest", "hover_los")
        states = self.wait_condition(
            "LOS line and label visible on both peers",
            lambda s: all(v.get("los", {}).get("visible") and v.get("los", {}).get("label_visible")
                          and "/1 sight" in v.get("los", {}).get("text", "") for v in s.values()),
        )
        self.checkpoint("los-human-target", states)

        # #673 co-op: the AI-slot designation is synced, the defender's owner rolls its own
        # saves, and the faces travel back to the resolving peer.
        self.command("host", "designate_ai")
        states = self.wait_condition(
            "AI-slot designation synced to both peers",
            lambda s: all(v.get("ai_slots") == [3] for v in s.values()),
            diagnostic=lambda s: "ai_slots: " + repr({r: s[r].get("ai_slots") for r in s}),
        )
        self.checkpoint("ai-slot-synced", states)

        self.command("host", "remote_save_attack")
        states = self.wait_condition(
            "save prompt open on the defender's owner while the resolver waits",
            lambda s: s["guest"].get("save_prompt_visible") is True
            and "Waiting for MP2-guest — defense saves vs Harness Blade"
            in s["host"].get("battle_log_tail", []),
            diagnostic=lambda s: "guest_prompt=%r host_tail=%r" % (
                s["guest"].get("save_prompt_visible"), s["host"].get("battle_log_tail"),
            ),
        )
        self.checkpoint("remote-save-prompt", states)

        self.command("guest", "confirm_save")
        states = self.wait_condition(
            "save faces routed back to the resolving peer",
            lambda s: s["host"].get("remote_save_wounds", -1) >= 0
            and any(
                "rolled their defense saves vs Harness Blade" in line
                for line in s["host"].get("battle_log_tail", [])
            ),
            diagnostic=lambda s: "wounds=%r host_tail=%r" % (
                s["host"].get("remote_save_wounds"), s["host"].get("battle_log_tail"),
            ),
        )
        self.checkpoint("remote-saves-rolled", states)

        if self.args.include_transport:
            self.command("host", "embark")
            states = self.wait_condition(
                "embark activation synchronized",
                lambda s: self.require_unit_value(s, "mp2_cargo", "transport", "mp2_transport")
                and self.require_unit_value(s, "mp2_cargo", "activated", True),
            )
            self.checkpoint("transport-embarked", states)
            self.command("host", "disembark")
            states = self.wait_condition(
                "second transport move refused",
                lambda s: self.require_unit_value(s, "mp2_cargo", "transport", "mp2_transport")
                and self.require_unit_value(s, "mp2_cargo", "activated", True),
            )
            self.checkpoint("transport-second-move-refused", states)

        atomic_json(self.run_dir / "snapshots.json", self.checkpoints)

    def guest_notice_lag(self, sent: float) -> float:
        """Seconds from `sent` until the guest recorded that the host left; inf if it never did within 5 s.
        The value that ended the wait is the answer: a second read of the guest's state file can find it
        missing (the peer replaces it by remove + rename), and a missing file reads as {} = "never"."""
        deadline = time.monotonic() + 5
        while time.monotonic() < deadline:
            left_at = self.clients["guest"].state().get("host_left_at")
            if left_at:
                return left_at - sent
            time.sleep(0.05)
        return float("inf")

    def leave_scenario(self) -> None:
        """Bugs 9+10: the host leaves to the menu (End Battle): the guest is told within 2 s, the host's
        relay peer is closed, a saved-game load works in the next scene, no peer count goes negative."""
        sent = time.time()
        self.command("host", "leave_to_menu")
        lag = self.guest_notice_lag(sent)
        # The ack lands before the host's state file does, and that file is replaced by remove + rename every
        # 100 ms (a read in between finds it missing = {}): wait for the state that carries the answer instead
        # of reading whatever is on disk the instant the ack shows ("load after leaving returned None").
        left = self.wait_value(
            "the host's state with left_state",
            lambda: self.clients["host"].state().get("left_state") or None,
            timeout=5,
            clients=(self.clients["host"],),
        )
        assert isinstance(left, dict)
        # The guest goes too: a host relay peer that outlived the scene would hand the next scene's
        # NetworkManager a peer_disconnected it never saw connect ("remaining peers: -1").
        self.seq["guest"] += 1
        atomic_json(self.clients["guest"].command_path, {"seq": self.seq["guest"], "action": "quit"})
        self.clients["guest"].proc.wait(timeout=15)
        time.sleep(1.0)
        problems = [msg for bad, msg in (
            (not 0 < lag <= 2.0, f"guest notice after {lag:.2f}s (inf = never; limit 2 s)"),
            (left.get("relay_connected") or left.get("mp_peer_relay"), f"host relay peer survived: {left}"),
            (left.get("load_gate") != 7, f"load after leaving returned {left.get('load_gate')} (7 = allowed, 4 = host-only)"),
            (any("remaining peers: -" in line for c in self.clients.values() for line in c.lines),
             "a peer count went negative"),
        ) if bad]
        if problems:
            raise HarnessFailure("leave: " + "; ".join(problems))
        print(f"[mp2] PASS host-leaves-to-menu (guest notice after {lag:.2f}s)")

    def close_scenario(self) -> None:
        """The host closes the game window on the table: the guest is told within 2 s, as for End Battle."""
        sent = time.time()
        self.seq["host"] += 1
        atomic_json(self.clients["host"].command_path, {"seq": self.seq["host"], "action": "close_window"})
        self.clients["host"].proc.wait(timeout=20)
        lag = self.guest_notice_lag(sent)
        if not 0 < lag <= 2.0:
            raise HarnessFailure(f"close: guest notice after {lag:.2f}s (inf = never; limit 2 s)")
        print(f"[mp2] PASS host-closes-window (guest notice after {lag:.2f}s)")

    def silence_scenario(self) -> None:
        """Bug 4: one peer's live connection goes silent in both directions for SILENCE_S. On a relay that can
        take over a seat the peer rejoins early: a round advanced 1 s into the silence reaches both peers within
        FAST_LIMIT_S, with the same transport ids and seats, equal state, no extra peer and the hiccup notice.
        On an older relay the client keeps today's behaviour (it waits; nothing else may break).
        Outage: new connections fail too until the silence ends; an early rejoin must keep retrying and the
        session must survive no worse than today (round on both peers within SILENCE_S + 8 s).
        State after the rejoin's full re-sync = round, rules, turn and the table objects by network id on both
        peers. Not the guest's GameUnit list: the fixture's units are plain miniatures, which the state sync
        carries without their GameUnit link (_serialize_object writes game_unit_id only for opr_unit objects)."""
        role = self.silence
        name = f"silence-{role}" + ("-outage" if self.outage else "")
        self.command_both("setup")
        before = self.wait_condition(
            "fixture on both peers", lambda s: all(v.get("fixture_ready") for v in s.values())
        )
        self.checkpoint(f"{name}-fixture", before)
        expect = self.args.silence_expect
        if expect == "auto":
            expect = "fast" if before["host"].get("relay_takeover") else "fallback"
        ids = {r: before[r].get("peer_id") for r in ("host", "guest")}
        units = len(before["host"].get("units", {}))
        objects = before["host"].get("objects", [])
        print(f"[mp2] {name} for {SILENCE_S:.0f}s, expecting {expect} (ids {ids})")
        started = time.monotonic()
        assert self.proxy is not None
        self.proxy.freeze(SILENCE_S, outage=self.outage)
        time.sleep(1.0)
        self.command("host", "advance_round")
        self.wait_condition(
            "the round advanced during the silence reaches both peers",
            lambda s: all(v.get("round") == 2 and v.get("session_ready") for v in s.values()),
            timeout=SILENCE_S + 30.0,
            diagnostic=lambda s: "rounds: " + repr({r: s[r].get("round") for r in s}),
        )
        latency = time.monotonic() - started
        limit = SILENCE_S + 8.0 if self.outage else FAST_LIMIT_S
        lines = self.clients[role].lines
        early = [line for line in lines if "rejoining early" in line]
        print(f"[mp2] {name}: round on both peers after {latency:.1f}s; "
              + " | ".join(line for line in lines if "[Relay] link silent" in line or "early rejoin" in line))
        time.sleep(max(0.0, started + SILENCE_S + 5.0 - time.monotonic()))  # the old flow resumes meanwhile
        after = self.stable_states()
        seen = after[role].get("net_status_seen", [])
        hiccup = "Connection hiccup \u2014 reconnecting\u2026"
        problems = [msg for bad, msg in (
            ({r: after[r].get("peer_id") for r in ids} != ids, f"transport ids changed: {ids} -> "
             + repr({r: after[r].get("peer_id") for r in ids})),
            (after["host"].get("peers") != {"1": 1, "2": 2}, f"host seats: {after['host'].get('peers')}"),
            (any(after[r].get("slot") != (1 if r == "host" else 2) for r in ids), "a seat changed"),
            (len(after["host"].get("units", {})) != units, f"host unit count {units} -> "
             + str(len(after["host"].get("units", {})))),
            (any(after[r].get("objects") != objects for r in ids), f"table objects {objects} -> "
             + repr({r: after[r].get("objects") for r in ids})),
            (any(after["host"].get(k) != after["guest"].get(k) for k in ("round", "rules", "turn")),
             "round/rules/turn differ: " + repr({r: [after[r].get(k) for k in ("round", "rules", "turn")]
                                                 for r in ids})),
            (expect == "fast" and latency > limit, f"round reached both peers after {latency:.1f}s "
             f"(limit {limit:.0f}s)"),
            (expect == "fast" and not early, "no early rejoin logged"),
            (expect == "fast" and "Reconnected" not in seen[seen.index(hiccup) + 1:] if hiccup in seen
             else expect == "fast", f"no hiccup notice followed by Reconnected: {seen}"),
            (expect == "fallback" and bool(early), "an early rejoin on a relay without takeover"),
        ) if bad]
        if problems:
            raise HarnessFailure(f"{name} ({expect}): " + "; ".join(problems))
        atomic_json(self.run_dir / f"{name}-after.json", {"name": f"{name}-after", **after})
        print(f"[mp2] PASS {name} ({expect}): round on both peers after {latency:.1f}s, ids {ids} kept")

    def host_handshakes(self) -> int:
        return sum("passed handshake" in line for line in self.clients["host"].lines)

    def guest_state_syncs(self) -> int:
        return sum("Received game state from host" in line for line in self.clients["guest"].lines)

    def link_cut_scenario(self) -> None:
        """Step 23 / test 5 on the laptop: the host's link is cut for LINK_CUT_S (the Windows host's
        WLAN off), then restored. Proven here, on the production code path: the host comes back with
        the SAME transport id (the early rejoin retries a dead socket, #1866), and the owner roll the
        guest is waiting for ends well before the 120 s bound: the guest's rebuild from the host's table
        ends the action that asked, so its card on the host closes and no dice come. The guest then
        attacks again and that one is answered."""
        self.command_both("setup")
        states = self.wait_condition(
            "fixture on both peers", lambda s: all(v.get("fixture_ready") for v in s.values())
        )
        self.checkpoint("link-cut-fixture", states)
        # #1873: the room's agreed level must survive the cut, not just "a request".
        self.command_both("set_automatic")
        states = self.wait_condition(
            "both peers AUTOMATIC before the cut",
            lambda s: all(v.get("rules") == 1 for v in s.values()),
            diagnostic=lambda s: "rules: " + repr({r: s[r].get("rules") for r in s}),
        )
        self.command("host", "place_spell")
        states = self.wait_condition(
            "spell token on both peers before the cut",
            lambda s: self.require_unit_value(s, "mp2_spell", "spell_records", 1),
        )
        self.checkpoint("link-cut-spell-placed", states)
        ids = {role: states[role].get("peer_id") for role in ("host", "guest")}
        core = {role: {key: states[role].get(key) for key in ("room", "round", "turn")}
                for role in ("host", "guest")}
        print(f"[mp2] link-cut: ids {ids}, core {core}")
        # The guest resolves an attack on a HOST unit, so the save prompt and the pending owner
        # request sit on the host; cutting the host's link is the side that owes the answer.
        self.command("guest", "remote_save_attack")
        states = self.wait_condition(
            "the host owes the owner roll",
            lambda s: s["host"].get("save_prompt_visible") is True
            and s["guest"].get("remote_save_wounds", -1) == -1,
            diagnostic=lambda s: "host prompt=%r guest wounds=%r" % (
                s["host"].get("save_prompt_visible"), s["guest"].get("remote_save_wounds")),
        )
        self.checkpoint("link-cut-pending", states)
        assert self.proxy is not None
        handshakes = self.host_handshakes()
        syncs = self.guest_state_syncs()
        started = time.monotonic()
        self.proxy.cut(LINK_CUT_S)
        print(f"[mp2] link-cut: host link cut for {LINK_CUT_S:.0f}s")
        time.sleep(LINK_CUT_S)
        self.proxy.restore()
        states = self.wait_condition(
            "the host rejoined",
            lambda s: ("relay_reconnected" in [e.get("e") for e in s["host"].get("link_events", [])]
                       or "host_rejoined" in [e.get("e") for e in s["host"].get("link_events", [])])
            # A host that rejoined still holds the guest's old seat until the relay flushes it: only the guest's new
            # handshake says that the session stands again.
            and ("relay_reconnected" in [e.get("e") for e in s["host"].get("link_events", [])]
                 or self.host_handshakes() > handshakes)
            and s["host"].get("session_ready") and s["guest"].get("session_ready"),
            timeout=LINK_CUT_WAIT_S,
            diagnostic=lambda s: "host events=%r ready=%r" % (
                [e.get("e") for e in s["host"].get("link_events", [])],
                {r: s[r].get("session_ready") for r in ("host", "guest")}),
        )
        # The rejoined host sends its table, and the guest rebuilds from it.
        deadline = time.monotonic() + LINK_CUT_WAIT_S
        while self.guest_state_syncs() <= syncs:
            if time.monotonic() > deadline:
                raise HarnessFailure("link-cut: the guest never received the rejoined host's table")
            time.sleep(0.2)
        time.sleep(STATE_SYNC_SETTLE_S)
        # The rebuild reset the guest's action, so what it asked ends with it: the card on the host closes and the
        # guest's wait ends without dice (an answer now would belong to a volley that never goes on).
        states = self.wait_condition(
            "the rebuild ended the guest's wait and closed the host's card",
            lambda s: s["host"].get("save_prompt_visible") is False
            and s["guest"].get("remote_save_faces", -1) == 0,
            timeout=LINK_CUT_WAIT_S,
            diagnostic=lambda s: "host prompt=%r guest faces=%r wounds=%r" % (
                s["host"].get("save_prompt_visible"), s["guest"].get("remote_save_faces"),
                s["guest"].get("remote_save_wounds")),
        )
        elapsed = time.monotonic() - started
        # The owner is BACK, so the next attack asks them again and the host's faces arrive (test 5: "the roll was
        # not made afterwards"), covered for a dropped owner by e2e_owner_roll_seam_test.
        self.command("guest", "remote_save_attack")
        self.wait_condition(
            "the host owes the roll of the next attack",
            lambda s: s["host"].get("save_prompt_visible") is True
            and s["guest"].get("remote_save_faces", 0) == -1,
            diagnostic=lambda s: "host prompt=%r guest faces=%r" % (
                s["host"].get("save_prompt_visible"), s["guest"].get("remote_save_faces")),
        )
        self.command("host", "confirm_save")
        states = self.wait_condition(
            "the host's faces reach the waiting guest after the rejoin",
            lambda s: s["guest"].get("remote_save_faces", -1) == 3
            and not s["guest"].get("failed") and not s["host"].get("failed"),
            timeout=LINK_CUT_WAIT_S,
            diagnostic=lambda s: "guest faces=%r wounds=%r failed=%r" % (
                s["guest"].get("remote_save_faces"), s["guest"].get("remote_save_wounds"), s["guest"].get("failed")),
        )
        time.sleep(1.0)
        after = self.stable_states()
        events = {role: [e.get("e") for e in after[role].get("link_events", [])]
                  for role in ("host", "guest")}
        problems = [msg for bad, msg in (
            ("relay_reconnecting" not in events["host"], f"no rejoin start on the host: {events['host']}"),
            (any(after[r].get("rules") != 1 for r in ids),
             "the agreed rules level was lost: " + repr({r: after[r].get("rules") for r in ids})),
            ({r: after[r].get("peer_id") for r in ids} != ids,
             f"transport ids changed: {ids} -> " + repr({r: after[r].get("peer_id") for r in ids})),
            (after["host"].get("slot") != 1 or after["guest"].get("slot") != 2, "a seat changed"),
            ({r: {k: after[r].get(k) for k in ("round", "turn")} for r in ids}
             != {r: {k: core[r][k] for k in ("round", "turn")} for r in ids},
             "round/turn changed: " + repr({r: (after[r].get("round"), after[r].get("turn"))
                                           for r in ids})),
            (any(after[r].get("room") != core[r]["room"] for r in ids),
             "a room changed: " + repr({r: after[r].get("room") for r in ids})),
            (after["guest"].get("failed") or "internet_disconnected" in events["guest"],
             f"the guest lost the session: {events['guest']}"),
            (elapsed >= LINK_CUT_WAIT_S,
             f"the request took {elapsed:.1f}s (limit {LINK_CUT_WAIT_S:.0f}s)"),
        ) if bad]
        if problems:
            raise HarnessFailure("link-cut: " + "; ".join(problems))
        # Not the unit map: the fixture's plain miniatures lose their GameUnit link on the rejoin's
        # full-state rebuild (slot-3 AI unit absent on the guest) — a harness seam, logged in the PR.
        self.checkpoint("after_link_cut", after, compare_units=False)
        print(f"[mp2] PASS link-cut: host back with id {ids['host']}, the cut request ended with the rebuild "
              f"after {elapsed:.1f}s and the next one was answered, events {events['host']}")

    def guest_owed_cut_scenario(self) -> None:
        """#1882: the HOST waits on the GUEST (interference for a cast) and then the HOST's link is
        cut for LINK_CUT_S. The relay re-adds peer 2 with a reused-id flush when the host rejoins;
        that flush used to release the pending request (a rejoin read as a leave). With the fix the
        request survives, the guest's answer still lands, and a seated guest is never auto-rolled."""
        self.command_both("setup")
        states = self.wait_condition(
            "fixture on both peers", lambda s: all(v.get("fixture_ready") for v in s.values())
        )
        self.command_both("set_automatic")
        states = self.wait_condition(
            "both peers AUTOMATIC before the ask",
            lambda s: all(v.get("rules") == 1 for v in s.values()),
            diagnostic=lambda s: "rules: " + repr({r: s[r].get("rules") for r in s}),
        )
        self.checkpoint("guest-owed-fixture", states)
        self.command("host", "remote_interference")
        states = self.wait_condition(
            "the guest is asked to interfere",
            lambda s: s["guest"].get("interference_open") is True,
            diagnostic=lambda s: "guest card=%r host log tail=%r" % (
                s["guest"].get("interference_open"), self.clients["host"].lines[-3:]),
        )
        self.checkpoint("guest-owed-pending", states, compare_units=False)
        assert self.proxy is not None
        started = time.monotonic()
        self.proxy.cut(LINK_CUT_S)
        print(f"[mp2] guest-owed-cut: host link cut for {LINK_CUT_S:.0f}s with the ask in flight")
        if self.guest_answers_during_cut:
            # #1882 part 2: the guest answers while the host's socket is gone - the relay drops the
            # reply frame on the floor. The host must re-send the request after its rejoin and take
            # the guest's stored answer, not wait out the 120 s owner bound.
            time.sleep(1.0)
            self.command("guest", "answer_interference")
            self.wait_condition(
                "the guest answered during the host outage",
                lambda s: s["guest"].get("interference_open") is False,
                timeout=10.0,
                diagnostic=lambda s: "guest card=%r" % s["guest"].get("interference_open"),
            )
            print("[mp2] guest-owed-cut: the guest answered during the host outage")
            time.sleep(max(0.0, LINK_CUT_S - 1.0))
        else:
            time.sleep(LINK_CUT_S)
        self.proxy.restore()
        self.wait_condition(
            "the host rejoined",
            lambda s: "host_rejoined" in [e.get("e") for e in s["host"].get("link_events", [])]
            and s["host"].get("session_ready"),
            timeout=LINK_CUT_WAIT_S,
            diagnostic=lambda s: "host events=%r ready=%r" % (
                [e.get("e") for e in s["host"].get("link_events", [])],
                s["host"].get("session_ready")),
        )
        if not self.guest_answers_during_cut:
            self.command("guest", "answer_interference")
        states = self.wait_condition(
            "the host took the guest's stored answer after the rejoin" if self.guest_answers_during_cut
            else "the host took the guest's interference",
            lambda s: s["host"].get("interference_spent") == 1,
            timeout=LINK_CUT_WAIT_S,
            diagnostic=lambda s: "spent=%r host log tail=%r" % (
                s["host"].get("interference_spent"), self.clients["host"].lines[-5:]),
        )
        elapsed = time.monotonic() - started
        time.sleep(1.0)
        after = self.stable_states()
        # The reply value is the whole proof: 1 = the guest's real token arrived after the rejoin;
        # the release/timeout paths return 0 ("no answer"), the fallback never asks at all.
        problems = [msg for bad, msg in (
            (after["guest"].get("slot") != 2, "the guest lost its seat: %r"
             % after["guest"].get("slot")),
            (after["guest"].get("interference_open") is True, "the guest's card stayed open"),
            (after["host"].get("interference_spent") != 1, "the answer did not reach the cast: %r"
             % after["host"].get("interference_spent")),
            (elapsed >= LINK_CUT_WAIT_S, f"the ask took {elapsed:.1f}s (limit {LINK_CUT_WAIT_S:.0f}s)"),
        ) if bad]
        if problems:
            raise HarnessFailure("guest-owed-cut: " + "; ".join(problems))
        self.checkpoint("after_guest_owed_cut", after, compare_units=False)
        print(f"[mp2] PASS guest-owed-cut: the guest's interference survived the host rejoin "
              f"(spent 1) after {elapsed:.1f}s")

    def rejoin_race_scenario(self) -> None:
        """29(b): BOTH links die in the same relay hiccup, the host comes back first and the guest is
        still mid-rejoin — the live order behind "Peer 2 failed version handshake (no announce in
        8s) — kicking". The guest must end seated on slot 2 with the agreed rules level; the host
        must not log a kick. The guest's proxy stays closed for REJOIN_RACE_GUEST_DELAY_S after the
        host is back, so the host really does wait for a peer that cannot announce yet."""
        self.command_both("setup")
        states = self.wait_condition(
            "fixture on both peers", lambda s: all(v.get("fixture_ready") for v in s.values())
        )
        self.command_both("set_automatic")
        states = self.wait_condition(
            "both peers AUTOMATIC before the cut",
            lambda s: all(v.get("rules") == 1 for v in s.values()),
            diagnostic=lambda s: "rules: " + repr({r: s[r].get("rules") for r in s}),
        )
        self.checkpoint("rejoin-race-ready", states)
        ids = {role: states[role].get("peer_id") for role in ("host", "guest")}
        started = time.monotonic()
        for role in ("host", "guest"):
            self.proxies[role].cut(LINK_CUT_S)
        print(f"[mp2] rejoin-race: both links cut for {LINK_CUT_S:.0f}s")
        time.sleep(LINK_CUT_S)
        # The host returns first; the guest's link stays dead, as in the live run.
        self.proxies["host"].restore()
        self.wait_condition(
            "the host rejoined",
            lambda s: "host_rejoined" in [e.get("e") for e in s["host"].get("link_events", [])]
            and s["host"].get("session_ready"),
            timeout=LINK_CUT_WAIT_S,
            diagnostic=lambda s: "host events=%r ready=%r failed=%r" % (
                [e.get("e") for e in s["host"].get("link_events", [])],
                s["host"].get("session_ready"), s["host"].get("failed")),
        )
        time.sleep(REJOIN_RACE_GUEST_DELAY_S)
        self.proxies["guest"].restore()
        states = self.wait_condition(
            "both peers seated after the race",
            lambda s: s["guest"].get("session_ready") and s["guest"].get("slot") == 2
            and s["host"].get("session_ready") and s["host"].get("slot") == 1,
            timeout=LINK_CUT_WAIT_S,
            diagnostic=lambda s: "guest ready=%r slot=%r events=%r host slot=%r" % (
                s["guest"].get("session_ready"), s["guest"].get("slot"),
                [e.get("e") for e in s["guest"].get("link_events", [])],
                s["host"].get("slot")),
        )
        elapsed = time.monotonic() - started
        time.sleep(1.0)
        after = self.stable_states()
        kicked = [line for line in self.clients["host"].lines if "failed version handshake" in line]
        events = {role: [e.get("e") for e in after[role].get("link_events", [])]
                  for role in ("host", "guest")}
        problems = [msg for bad, msg in (
            (bool(kicked), f"the host kicked the rejoining guest: {kicked[:1]}"),
            (after["guest"].get("slot") != 2, "the guest lost its seat: slot %r"
             % after["guest"].get("slot")),
            ({r: after[r].get("peer_id") for r in ids} != ids,
             "a transport id changed: " + repr({r: after[r].get("peer_id") for r in ids})),
            (any(after[r].get("rules") != 1 for r in ids),
             "the agreed rules level was lost: " + repr({r: after[r].get("rules") for r in ids})),
            (after["host"].get("failed") or after["guest"].get("failed"), "a peer is failed"),
            (elapsed >= LINK_CUT_WAIT_S, f"the race took {elapsed:.1f}s (limit {LINK_CUT_WAIT_S:.0f}s)"),
        ) if bad]
        if problems:
            raise HarnessFailure("rejoin-race: " + "; ".join(problems))
        self.checkpoint("after_rejoin_race", after, compare_units=False)
        print(f"[mp2] PASS rejoin-race: guest seated on slot 2 after {elapsed:.1f}s, "
              f"events host {events['host']} guest {events['guest']}")

    def _feat_marks_missing(self, states: dict[str, dict]) -> list[str]:
        """Every (peer, bearer) whose once-per-game latch is not spent on that peer's table."""
        return [f"{role}:{unit}" for role in ("host", "guest") for unit, flag in FEAT_MARKS.items()
                if self._unit(states, role, unit).get("feat_marks", {}).get(flag) is not True]

    def feat_marks_scenario(self) -> None:
        """MP1: a once-per-game Feat spent on one table is spent on BOTH, and a guest rejoin keeps a
        guest-side spend (the rejoin rebuilds the guest from the host's copy). Each side spends its own
        Piercing Feat through the production spend and resolves wounds on the other side's Protection
        Feat bearer (the owner rolls over the relay)."""
        self.command_both("setup")
        states = self.wait_condition(
            "feat fixture on both peers", lambda s: all(v.get("fixture_ready") for v in s.values()))
        if len(self._feat_marks_missing(states)) != 2 * len(FEAT_MARKS):
            raise HarnessFailure("a latch is spent before any spend: " + repr(states["host"].get("units")))
        self.command("host", "spend_shot_feat", {"unit": "mp2_pierce_h"})
        self.command("guest", "spend_shot_feat", {"unit": "mp2_pierce_g"})
        for role, unit in (("host", "mp2_prot_g"), ("guest", "mp2_prot_h")):
            self.command(role, "protect_roll", {"unit": unit, "wounds": 3})
            self.wait_condition(f"{role} resolved {unit}'s ignore roll",
                                lambda s, r=role, u=unit: u in s[r].get("protect_done", {}), timeout=60)
        states = self.wait_condition(
            "every spent latch on both tables", lambda s: not self._feat_marks_missing(s), timeout=20,
            diagnostic=lambda s: "not spent on: " + repr(self._feat_marks_missing(s)))
        self.checkpoint("feat-marks-live", states)
        room = states["host"]["room"]
        self.command("guest", "close_window")
        old = self.clients["guest"]
        old.proc.wait(timeout=15)
        for suffix in (".state.json", ".ack.json", ".command.json"):
            (self.run_dir / f"guest{suffix}").unlink(missing_ok=True)
        old.close_log()
        self.seq["guest"] = 0
        self._start_client("guest", self.relay_url, str(room))
        states = self.wait_condition(
            "the rejoined guest holds every spent latch",
            lambda s: s["guest"].get("session_ready") and s["host"].get("occupied_slots") == [1, 2]
            and all(u in s["guest"].get("units", {}) for u in FEAT_MARKS) and not self._feat_marks_missing(s),
            timeout=90,
            diagnostic=lambda s: "not spent on: " + repr(self._feat_marks_missing(s)))
        self.checkpoint("feat-marks-after-guest-rejoin", states)

    def game_system_scenario(self) -> None:
        """Game-system switch step 5: the table's game system is HOST-owned. The host's value reaches the guest at
        once, a guest pushing another system over the same door changes nothing on the host, and a guest that
        leaves and returns is handed the host's value again (the late-joiner push)."""
        self.command("host", "set_game_system", {"system": "aofs"})
        self.wait_condition(
            "the guest follows the host's game system",
            lambda s: all(v.get("game_system") == "aofs" for v in s.values()),
            diagnostic=lambda s: "game_system: " + repr({r: s[r].get("game_system") for r in s}),
        )
        self.command("guest", "set_game_system", {"system": "gff"})
        time.sleep(3.0)
        states = self.states()
        if states["host"].get("game_system") != "aofs":
            raise HarnessFailure("a guest's push changed the host-owned game system: " + repr(
                {r: states[r].get("game_system") for r in states}))
        room = states["host"]["room"]
        self.command("guest", "close_window")
        old = self.clients["guest"]
        old.proc.wait(timeout=15)
        for suffix in (".state.json", ".ack.json", ".command.json"):
            (self.run_dir / f"guest{suffix}").unlink(missing_ok=True)
        old.close_log()
        self.seq["guest"] = 0
        self._start_client("guest", self.relay_url, str(room))
        self.wait_condition(
            "the rejoined guest holds the host's game system",
            lambda s: s["guest"].get("session_ready") and s["host"].get("occupied_slots") == [1, 2]
            and s["guest"].get("game_system") == "aofs",
            timeout=90,
            diagnostic=lambda s: "game_system: " + repr({r: s[r].get("game_system") for r in s}),
        )
        print("[mp2] PASS game-system (host-owned, live push, late-joiner push)")

    def roll_off_scenario(self) -> None:
        """one-core-deploy/roll-off: each player presses "Roll off" for their own single die in turn; the host draws
        every number from the rules core and sends each die and the final result; both tables show the same dice and
        winner, a tied pair asks both again, and a press after the result changes nothing."""
        def shown(states: dict[str, dict], role: str) -> list:
            return states[role].get("roll_off_shown", [])

        def diag(states: dict[str, dict]) -> str:
            return "shown/result: " + repr({
                r: (shown(states, r), states[r].get("roll_off")) for r in ("host", "guest")})

        host = guest = {}
        for attempt in range(64):
            before = 2 * attempt
            self.command("host", "roll_off")
            states = self.wait_condition(
                f"both tables show P1's die of pair {attempt + 1}",
                lambda s, n=before: all(
                    len(shown(s, r)) == n + 1 and shown(s, r)[-1].get("side") == 1 for r in ("host", "guest")),
                diagnostic=diag,
            )
            p1 = shown(states, "host")[-1]
            if p1 != shown(states, "guest")[-1]:
                raise HarnessFailure(f"P1's die differs across tables: {diag(states)}")
            if states["host"].get("roll_off") or states["guest"].get("roll_off"):
                raise HarnessFailure(f"one press finished the roll-off: {diag(states)}")
            self.command("guest", "roll_off")
            states = self.wait_condition(
                f"both tables show P2's die of pair {attempt + 1}",
                lambda s, n=before: all(
                    len(shown(s, r)) == n + 2 and shown(s, r)[-1].get("side") == 2 for r in ("host", "guest")),
                diagnostic=diag,
            )
            p2 = shown(states, "host")[-1]
            if p2 != shown(states, "guest")[-1]:
                raise HarnessFailure(f"P2's die differs across tables: {diag(states)}")
            if int(p1.get("die", 0)) == int(p2.get("die", 0)):
                if states["host"].get("roll_off") or states["guest"].get("roll_off"):
                    raise HarnessFailure(f"a tied pair finished the roll-off: {diag(states)}")
                continue
            states = self.wait_condition(
                "both tables applied one roll-off",
                lambda s: all(v.get("roll_off") for v in s.values()),
                diagnostic=diag,
            )
            host, guest = states["host"]["roll_off"], states["guest"]["roll_off"]
            keys = ("p1", "p2", "winner", "ties")
            if any(host.get(k) != guest.get(k) for k in keys):
                raise HarnessFailure(f"the tables hold different roll-offs: host {host}, guest {guest}")
            if host["p1"] != p1["die"] or host["p2"] != p2["die"]:
                raise HarnessFailure(f"the result does not match the shown dice: {host} vs {p1}, {p2}")
            if host["winner"] != (1 if host["p1"] > host["p2"] else 2) or host["p1"] == host["p2"]:
                raise HarnessFailure(f"the roll-off names the wrong winner: {host}")
            break
        else:
            raise HarnessFailure("the roll-off did not decide within 64 pairs")
        before_states = self.states()
        self.command("host", "roll_off")
        self.command("guest", "roll_off")
        time.sleep(0.5)
        again = self.states()
        if any(again[r].get("roll_off") != before_states[r]["roll_off"]
               or again[r].get("roll_off_shown") != before_states[r]["roll_off_shown"]
               for r in ("host", "guest")):
            raise HarnessFailure("a press after the result changed the roll-off: " + diag(again))
        print(f"[mp2] PASS roll-off (host P1 {host['p1']} - P2 {host['p2']}, P{host['winner']} on both tables)")


    def mission_reserves_scenario(self) -> None:
        """A roles mission online (GF v3.6.0 p.26, The Rescue: "At the beginning of each round after the first, the players
        must roll one die for each unit in reserves, and on a 4+ may place it"): at the automatic round-2 start the host
        rolls the guest's two mission reserves through the rules core, both tables hold the same rolls, the guest is
        asked to place the winner, and the landing reaches the host; the miss stays off the table on both."""
        mr = ("mp2_mr_a", "mp2_mr_b")
        self.command_both("setup")
        self.wait_condition("fixture on both peers", lambda s: all(v.get("fixture_ready") for v in s.values()))
        self.command_both("set_automatic")
        self.wait_condition("agreed Automatic room", lambda s: all(v.get("rules") == 1 for v in s.values()))
        # Round 1 ends the production way: the host's activation hands the turn over, the guest's activation fact ends
        # the round on the host, whose automatic round start runs the round-2 Ambush beat.
        self.command("host", "activate", {"unit": "mp2_mr_host", "slot": 1})
        self.wait_condition("the turn handed to P2", lambda s: all(v.get("turn") == 2 for v in s.values()))
        self.command("guest", "activate", {"unit": "mp2_mr_guest", "slot": 2})
        rolls = lambda s, role: [self._unit(s, role, u).get("mission_arrival_round") for u in mr]
        states = self.wait_condition(
            "round 2 on both peers, the host's rolls on the guest's table, the guest's reserve prompt open",
            lambda s: all(v.get("round") == 2 for v in s.values()) and rolls(s, "host") == rolls(s, "guest")
            and None not in rolls(s, "host") and s["guest"].get("reserve_prompt") is True,
            diagnostic=lambda s: "round=%r rolls=%r prompt=%r" % ({r: s[r].get("round") for r in s},
                                                                 {r: rolls(s, r) for r in s}, s["guest"].get("reserve_prompt")),
        )
        if rolls(states, "host") != [2, 0]:
            raise HarnessFailure(f"the seeded dice (5, 2) must let Reserve A in and keep Reserve B out: {rolls(states, 'host')}")
        if not any("Reserve roll: Reserve A rolls 5 (needs 4+)" in line for line in states["guest"].get("battle_log_tail", [])):
            raise HarnessFailure("the host's roll line never reached the guest: %r" % states["guest"].get("battle_log_tail"))
        # No checkpoint here: the host is inside its round start, the new round's token goes out once the hand-over ends.
        self.command("guest", "place_mission_reserve")
        states = self.wait_condition(
            "Reserve A landed on both tables at the guest's spot, Reserve B held on both",
            lambda s: self.require_unit_value(s, "mp2_mr_a", "in_reserve", False)
            and self.require_unit_value(s, "mp2_mr_b", "in_reserve", True)
            and self._unit(s, "host", "mp2_mr_a").get("positions") == self._unit(s, "guest", "mp2_mr_a").get("positions")
            and s["guest"].get("reserve_prompt") is False and s["host"].get("turn") == s["guest"].get("turn"),
            diagnostic=lambda s: "a=%r b=%r" % ({r: self._unit(s, r, "mp2_mr_a") for r in s},
                                                {r: self._unit(s, r, "mp2_mr_b").get("in_reserve") for r in s}),
        )
        self.checkpoint("mission-reserves-landed", states)
        print(f"[mp2] PASS mission reserves (host rolled {rolls(states, 'host')}, the guest placed Reserve A)")

    def redeploy_setup_scenario(self) -> None:
        """Re-Deployment before the start, online: the guest waits for the host, each side answers on its own machine,
        both see every answer, and only then do both players' starts begin the battle."""
        self.command_both("setup")
        self.wait_condition("fixture on both peers", lambda s: all(v.get("fixture_ready") for v in s.values()))
        self.command_both("set_automatic")
        self.wait_condition("agreed Automatic room", lambda s: all(v.get("rules") == 1 for v in s.values()))
        lines = lambda s, role, needle: any(needle in line for line in s[role].get("battle_log_tail", []))
        if self.redeploy_guest_only:
            self._redeploy_guest_first(lines)
            return
        told = lambda role, words: self.wait_condition(f"the {role} is told: {words}",
                                                       lambda s: words in s[role].get("toast", ""), timeout=120)
        # The guest's army is still on its tray: the host is not asked yet, and nothing is lost by it.
        for unit, z in (("mp2_rd_gc", -0.25), ("mp2_rd_gf", 0.0)):
            self.command("guest", "drag_unit", {"unit": unit, "x": 1.3, "z": z})
        self.command("host", "press_start")
        told("host", "waiting for P2")
        if self.states()["host"].get("redeploy_card"):
            raise HarnessFailure("asked before the other army was on the table")
        for unit, z in (("mp2_rd_gc", -0.25), ("mp2_rd_gf", 0.0)):
            self.command("guest", "drag_unit", {"unit": unit, "x": 0.35, "z": z})
        self.command("guest", "press_start")
        self.command("host", "press_start")
        self.wait_condition("the host's card only", lambda s: s["host"].get("redeploy_card") is True
                            and s["guest"].get("redeploy_card") is False)
        self.command("host", "answer_redeploy", {"yes": True})
        self.command("host", "drag_unit", {"unit": "mp2_rd_hf", "x": -0.35, "z": 0.3})
        self.command("host", "press_start")
        self.wait_condition("the host's re-deployment on both logs",
                            lambda s: lines(s, "host", "P1 removes Host Friend") and lines(s, "guest", "P1 removes Host Friend"))
        told("guest", "your turn, press Ready")
        # The guest leaves and joins again after the host's answer: it is asked, it does not wait for player 1 again.
        room = self.states()["host"]["room"]
        self.command("guest", "close_window")
        old = self.clients["guest"]
        old.proc.wait(timeout=15)
        for suffix in (".state.json", ".ack.json", ".command.json"):
            (self.run_dir / f"guest{suffix}").unlink(missing_ok=True)
        old.close_log()
        self.seq["guest"] = 0
        self._start_client("guest", self.relay_url, str(room))
        self.wait_condition("the guest is back at the table", lambda s: s["guest"].get("session_ready")
                            and s["guest"].get("phase") == 0 and s["guest"].get("rules") == 1
                            and "mp2_rd_gc" in s["guest"].get("units", {}), timeout=900)
        time.sleep(3.0)  # the table push has to finish before the guest's Start
        self.command("guest", "press_start")
        self.wait_condition("the guest's card only", lambda s: s["guest"].get("redeploy_card") is True
                            and s["host"].get("redeploy_card") is False)
        # The guest drags its Ambush unit in from the tray: it was set aside, so nothing counts and it is asked again.
        self.command("guest", "answer_redeploy", {"yes": True})
        told("guest", "then press Ready")
        self.command("guest", "drag_unit", {"unit": "mp2_rd_ga", "x": 0.35, "z": 0.3})
        self.command("guest", "press_start")
        self.wait_condition("the guest asked again", lambda s: s["guest"].get("redeploy_card") is True)
        self.command("guest", "answer_redeploy", {"yes": False})
        self.wait_condition("the pass on both logs", lambda s: lines(s, "host", "P2 passes") and lines(s, "guest", "P2 passes"))
        if any(lines(self.states(), role, "removes Guest Lurker") for role in ("host", "guest")):
            raise HarnessFailure("an Ambush unit from the tray counted as a Re-Deployment")
        self.command("host", "press_start")
        self.wait_condition("the host's second turn", lambda s: s["host"].get("redeploy_card") is True)
        self.command("host", "answer_redeploy", {"yes": False})
        self.wait_condition("both sides done", lambda s: lines(s, "guest", "P1 passes"))
        told("guest", "done, press Ready")
        self.command("host", "press_start")
        self.command("guest", "press_start")
        states = self.wait_condition("the battle begins on both", lambda s: all(v.get("phase") == 1 for v in s.values()),
                                     diagnostic=lambda s: "phase=%r" % {r: s[r].get("phase") for r in s})
        self.checkpoint("redeploy-setup-started", states)
        print("[mp2] PASS re-deployment online (turns across two machines, the battle starts after both answered)")

    def vanguard_scenario(self) -> None:
        """A player's Vanguard placement online (GF / AoF army books v3.6.1): the guest deploys its unit, drags it 6" on past
        its zone and presses Start. Both tables show it there and log the placement, neither calls it outside its zone.
        Dragged 11" from its deployed spot, both tables log the warning."""
        lines = lambda s, role: [t for t in s[role].get("battle_log_tail", []) if "Guest Raiders" in t]
        at = lambda s, role: (self._unit(s, role, "mp2_vg_g").get("positions") or [[0, 0, 0]])[0]
        said = lambda s: repr({r: (at(s, r), lines(s, r)) for r in s})
        self.command_both("setup")
        self.wait_condition("fixture on both peers", lambda s: all(v.get("fixture_ready") for v in s.values()))
        self.command_both("set_automatic")
        self.wait_condition("agreed Automatic room", lambda s: all(v.get("rules") == 1 for v in s.values()))
        self.command("guest", "vanguard_drag", {"z_in": 14.0})
        self.command("guest", "vanguard_drag", {"z_in": 8.0})
        self.command("guest", "press_start")
        states = self.wait_condition(
            "the guest's placement stands and is named on both tables",
            lambda s: at(s, "host") == at(s, "guest") and all(any("takes its free" in t for t in lines(s, r)) for r in s),
            diagnostic=said)
        if any("\u26a0" in t for r in states for t in lines(states, r)):
            raise HarnessFailure(f"an allowed placement was called a break: {said(states)}")
        self.checkpoint("vanguard-placed", states)
        self.command("guest", "press_start")  # Ready taken back
        self.command("guest", "vanguard_drag", {"z_in": 3.0})
        self.command("guest", "press_start")
        states = self.wait_condition(
            "a placement too far from the deployed spot is named on both tables",
            lambda s: all(any("\u26a0" in t and "from where it was deployed" in t for t in lines(s, r)) for r in s), diagnostic=said)
        self.checkpoint("vanguard-too-far", states)
        print(f"[mp2] PASS vanguard placement: {lines(states, 'host')}")

    def _redeploy_guest_first(self, lines) -> None:
        """The guest is asked before the host's gate set anything aside: its Ambush unit on the tray still counts for
        nothing when it is dragged in."""
        self.command("guest", "press_start")
        self.wait_condition("the guest's card", lambda s: s["guest"].get("redeploy_card") is True)
        self.command("guest", "answer_redeploy", {"yes": True})
        self.command("guest", "drag_unit", {"unit": "mp2_rd_ga", "x": 0.35, "z": 0.3})
        self.command("guest", "press_start")
        self.wait_condition("the guest asked again", lambda s: s["guest"].get("redeploy_card") is True)
        if any(lines(self.states(), role, "removes Guest Lurker") for role in ("host", "guest")):
            raise HarnessFailure("an Ambush unit from the tray counted as a Re-Deployment")
        self.command("guest", "answer_redeploy", {"yes": False})
        self.wait_condition("the pass on both logs", lambda s: lines(s, "host", "P2 passes") and lines(s, "guest", "P2 passes"))
        self.checkpoint("redeploy-guest-first", self.states())
        print("[mp2] PASS the guest is asked first: a unit dragged in from the tray is no Re-Deployment")

    def ambush_redeploy_scenario(self) -> None:
        """Ambush Re-Deployment online: the guest's unit ends its activation, only the guest is asked, the withdrawal
        reaches the host, the unit waits on its tray on both tables, and the next round asks the guest to place it again; it
        stands on both tables."""
        unit = "mp2_ar_guest"
        self.command_both("setup")
        self.wait_condition("fixture on both peers", lambda s: all(v.get("fixture_ready") for v in s.values()))
        self.command_both("set_automatic")
        self.wait_condition("agreed Automatic room", lambda s: all(v.get("rules") == 1 for v in s.values()))
        self.command("host", "activate", {"unit": "mp2_ar_host", "slot": 1})
        self.wait_condition("the turn handed to P2", lambda s: all(v.get("turn") == 2 for v in s.values()))
        # The guest's activation is the round's last one: the question comes before the round moves on.
        self.command("guest", "menu_activate", {"unit": unit})
        self.wait_condition("the card on the owner's screen only",
                            lambda s: s["guest"].get("ambush_card") is True and s["host"].get("ambush_card") is False,
                            diagnostic=lambda s: "card=%r" % {r: s[r].get("ambush_card") for r in s})
        self.command("guest", "answer_ambush_card")
        self.wait_condition(
            "the unit off both tables, round 2 and the guest asked to place it",
            lambda s: self.require_unit_value(s, unit, "in_reserve", True)
            and self._unit(s, "host", unit).get("positions") == self._unit(s, "guest", unit).get("positions")
            and all(abs(p[0]) > 0.7 or abs(p[2]) > 0.7 for p in self._unit(s, "host", unit).get("positions") or [[0, 0, 0]])
            and all(v.get("round") == 2 for v in s.values()) and s["guest"].get("reserve_prompt") is True,
            diagnostic=lambda s: "round=%r prompt=%r unit=%r" % (
                {r: s[r].get("round") for r in s}, s["guest"].get("reserve_prompt"), {r: self._unit(s, r, unit) for r in s}))
        self.command("guest", "place_ambush_return")
        states = self.wait_condition(
            "the unit stands again on both tables",
            lambda s: self.require_unit_value(s, unit, "in_reserve", False)
            and self._unit(s, "host", unit).get("positions") == self._unit(s, "guest", unit).get("positions")
            and s["guest"].get("reserve_prompt") is False,
            diagnostic=lambda s: "unit=%r" % {r: self._unit(s, r, unit) for r in s})
        self.checkpoint("ambush-redeploy-returned", states)
        print("[mp2] PASS ambush re-deployment (owner asked, unit withdrawn and returned on both tables)")

    def generated_board_scenario(self) -> None:
        """GEN-12: the host lays a generated board (Tiefwerk, seed GEN_BOARD_SEED) through the release door; a guest that
        joins afterwards gets it through the join state (the save's table block). Both peers must name the same board
        code, digest and core terrain line. "plant": the host's record carries a wrong digest, so the guest's GEN-11
        check refuses the board and logs its [Board] line - and this scenario fails (the check can fail)."""
        fallback = {"fallback": "match", "fallback-plant": "plant"}.get(self.generated_board, "")  # GEN-15
        self.command("host", "lay_board", {"seed": GEN_BOARD_SEED, "plant": self.generated_board == "plant", "fallback": fallback})
        self.wait_condition("the host's board stands", lambda s: bool(s["host"].get("board")))
        room = self.states()["host"]["room"]
        self.command("guest", "close_window")
        old = self.clients["guest"]
        old.proc.wait(timeout=15)
        for suffix in (".state.json", ".ack.json", ".command.json"):
            (self.run_dir / f"guest{suffix}").unlink(missing_ok=True)
        old.close_log()
        self.seq["guest"] = 0
        self._start_client("guest", self.relay_url, str(room))
        self.wait_condition(
            "the joined guest is at the table",
            lambda s: s["guest"].get("session_ready") and s["host"].get("occupied_slots") == [1, 2],
            timeout=90,
        )
        time.sleep(3.0)
        states = self.states()
        for role in ("host", "guest"):
            st = states[role]
            print(f"MP2: {role} board {st.get('board')} digest {st.get('board_digest')} line {st.get('board_line')}")
        if any(states["host"].get(k) != states["guest"].get(k) for k in ("board", "board_digest", "board_line")):
            said = [line for line in self.clients["guest"].lines if "[Board]" in line]
            raise HarnessFailure("the peers hold different boards" + (f"; the guest said: {said[-1].strip()}" if said else ""))
        if fallback and not any("Laid from the layout the table carries" in line for line in self.clients["guest"].lines):
            raise HarnessFailure("GEN-15: the guest did not lay the board from the carried layout")
        print(f"[mp2] PASS generated board {states['host'].get('board')} (join state, digest, terrain line)")

    def _start_question_scenario(self) -> None:
        """Bug 6c: the host is asked ONCE whether to play with rules automation when the second player
        sits down. Yes -> the guest gets the confirm card -> both Automatic; Not now -> both Manual and
        no card on the guest; a guest rejoin never asks again."""
        yes = self.start_question == "yes"
        self.wait_condition(
            "the host is asked, the guest is not",
            lambda s: s["host"].get("start_question_visible") and not s["guest"].get("start_question_visible"),
            diagnostic=lambda s: "host asked: " + repr(s["host"].get("start_question_count")),
        )
        self.command("host", "answer_start_question", {"yes": yes})
        if yes:
            self.wait_condition(
                "the guest sees the confirm card",
                lambda s: s["guest"].get("rules_card_visible") and not s["host"].get("start_question_visible"),
            )
            self.command("guest", "answer_rules_card", {"yes": True})
            self.wait_condition(
                "both sides Automatic",
                lambda s: all(v.get("rules") == 1 for v in s.values()),
                diagnostic=lambda s: "rules: " + repr({r: s[r].get("rules") for r in s}),
            )
        else:
            time.sleep(2.0)
            states = self.states()
            if states["guest"].get("rules_card_visible") or any(v.get("rules") != 0 for v in states.values()):
                raise HarnessFailure("Not now must leave both Manual with no card on the guest: " + repr(
                    {r: (v.get("rules"), v.get("rules_card_visible")) for r, v in states.items()}))
        # The guest leaves and comes back: same room, no second question.
        room = self.states()["host"]["room"]
        self.command("guest", "close_window")
        old = self.clients["guest"]
        old.proc.wait(timeout=15)
        for suffix in (".state.json", ".ack.json", ".command.json"):
            (self.run_dir / f"guest{suffix}").unlink(missing_ok=True)
        old.close_log()
        self.seq["guest"] = 0
        self._start_client("guest", self.relay_url, str(room))
        self.wait_condition(
            "the guest is back at the table",
            lambda s: s["guest"].get("session_ready") and s["host"].get("occupied_slots") == [1, 2],
        )
        time.sleep(3.0)
        states = self.states()
        if states["host"].get("start_question_count") != 1 or states["host"].get("start_question_visible"):
            raise HarnessFailure("a rejoin asked again: count=%r" % states["host"].get("start_question_count"))
        if yes:
            states = self.wait_condition(
                "the agreed Automatic level survives the rejoin on both sides",
                lambda s: all(v.get("rules") == 1 for v in s.values()),
                timeout=15,
                diagnostic=lambda s: "rules: " + repr({r: s[r].get("rules") for r in s}),
            )
        print(f"[mp2] PASS start-question-{self.start_question} (asked once, rejoin silent)")

    def _rules_online_scenario(self) -> None:
        """Plan 3.6: the agreed Automatic online room. A full exchange with enforced alternation —
        out-of-turn refusal, hand-over, TAIL and one automatic round end — peer-state equality after
        every step. Two units a side at first: P1 x3, P2 x1, so P1 keeps activating once P2 is spent
        (TAIL) and the round closes on the host."""
        self.command_both("set_automatic")
        states = self.wait_condition(
            "agreed Automatic room on both peers, P1 opens",
            lambda s: all(v.get("rules") == 1 and v.get("turn") == 1 for v in s.values()),
            diagnostic=lambda s: "rules/turn: " + repr(
                {r: (s[r].get("rules"), s[r].get("turn")) for r in s}
            ),
        )
        self.checkpoint("rules-online-automatic", states)

        self.command("host", "activate", {"unit": "mp2_p1a", "slot": 1})
        states = self.wait_condition(
            "the token handed to P2 on both peers",
            lambda s: all(v.get("turn") == 2 for v in s.values())
            and all("P2 to activate" in v.get("battle_log_tail", []) for v in s.values()),
            diagnostic=lambda s: "turn: " + repr({r: s[r].get("turn") for r in s}),
        )
        self.checkpoint("rules-online-handover", states)

        self.command("host", "activate", {"unit": "mp2_p1b", "slot": 1})
        states = self.wait_condition(
            "P1 refused off turn, nothing changed",
            lambda s: s["host"].get("last_refusal") == "It is P2's turn"
            and s["host"].get("turn") == 2
            and self._unit(s, "host", "mp2_p1b").get("activated") is False,
            diagnostic=lambda s: "host refusal=%r turn=%r p1b=%r" % (
                s["host"].get("last_refusal"), s["host"].get("turn"),
                self._unit(s, "host", "mp2_p1b").get("activated"),
            ),
        )
        self.checkpoint("rules-online-out-of-turn-refused", states)

        self.command("guest", "activate", {"unit": "mp2_p2a", "slot": 2})
        states = self.wait_condition(
            "the guest's activation fact hand the token back to P1",
            lambda s: all(v.get("turn") == 1 for v in s.values())
            and all("P1 to activate" in v.get("battle_log_tail", []) for v in s.values()),
            diagnostic=lambda s: "turn: " + repr({r: s[r].get("turn") for r in s}),
        )
        self.checkpoint("rules-online-handover-back", states)

        self.command("host", "activate", {"unit": "mp2_p1b", "slot": 1})
        states = self.wait_condition(
            "P2 spent: P1 keeps activating (TAIL)",
            lambda s: all(v.get("turn") == 1 for v in s.values())
            and all("P2 has no units left \u2014 P1 keeps activating" in v.get("battle_log_tail", [])
                    for v in s.values()),
            diagnostic=lambda s: "turn: " + repr({r: s[r].get("turn") for r in s}),
        )
        self.checkpoint("rules-online-tail", states)

        self.command("host", "activate", {"unit": "mp2_p1c", "slot": 1})
        states = self.wait_condition(
            "one automatic round end, opener P2, on both peers",
            lambda s: all(v.get("round") == 2 for v in s.values())
            and all(v.get("turn") == 2 for v in s.values()),
            diagnostic=lambda s: "round/turn: " + repr(
                {r: (s[r].get("round"), s[r].get("turn")) for r in s}
            ),
        )
        self.checkpoint("rules-online-round-end", states)

        # P2 opens round 2 with Advance & Shoot. The guest previews it, clicks and runs it; the host only replicates.
        # The shot goes through the rules core like any Fire!, so the host's defense dice are the core's owner roll on
        # the host's own tray (no save dialog), and the guest waits for them.
        self.command("guest", "auto_verb")
        save = "MP2-host rolls ("
        states = self.wait_condition(
            "the guest's verb replicated, the host rolled its saves, the guest's tray none",
            lambda s: s["guest"].get("auto_verb_done") is True
            and self.require_unit_value(s, "mp2_p2a", "activated", True)
            and sum(r.startswith("local: " + save) for r in s["host"].get("tray_rolls", [])) == 1
            and not any(r.startswith("local: " + save) for r in s["guest"].get("tray_rolls", []))
            and "MP2-host rolled their defense dice" in s["guest"].get("rolled_lines", []),
            diagnostic=lambda s: "tray_rolls=%r rolled=%r" % (
                {r: s[r].get("tray_rolls") for r in s}, s["guest"].get("rolled_lines")),
        )
        self.checkpoint("rules-online-auto-verb", states)
        last = self.checkpoints[-1]
        preview = last["guest"].get("auto_preview", [])
        spots = [self._unit(last, role, "mp2_p2a").get("positions", []) for role in ("host", "guest")]
        offsets = [sum((a - b) ** 2 for a, b in zip(p, q)) ** 0.5 for at in spots for p, q in zip(preview, at)]
        if not preview or any(len(at) != len(preview) for at in spots) or max(offsets) > 0.001:
            raise HarnessFailure(f"auto verb: models vs the guest's preview {preview}: offsets {offsets} (limit 1 mm)")
        print(f"[mp2] auto verb: every model within {max(offsets) * 1000:.3f} mm of the guest's preview")

    def _coop_regiments_scenario(self) -> None:
        """Co-op Regiments sides proof on two tables through the local relay: host and guest move, shoot, choose
        and cancel, objective owners are stored by side, and planted swapped owners or a seat-3 side in a
        two-side field are caught by the audit before the verdict."""
        self.command_both("setup")
        states = self.wait_condition(
            "co-op regiments fixture on both peers",
            lambda s: all(v.get("fixture_ready") for v in s.values()),
        )
        self.checkpoint("coop-fixture", states)
        states = self.wait_condition(
            "clean sides audit on both peers",
            lambda s: all(v.get("coop_audit") == [] for v in s.values()),
            diagnostic=lambda s: "audit: " + repr({r: s[r].get("coop_audit") for r in s}),
        )
        self.checkpoint("coop-audit-clean", states)
        host_start = self._unit(states, "host", "mp2_cr_h1").get("tray")
        self.command("host", "press_activate", {"unit": "mp2_cr_h1"})
        self.wait_condition(
            "host activation open",
            lambda s: s["host"].get("open", {}).get("mp2_cr_h1") is True,
        )
        self.command("host", "coop_move", {"unit": "mp2_cr_h1", "dz_in": 2.0})
        states = self.wait_condition(
            "host block moved",
            lambda s: self._unit(s, "host", "mp2_cr_h1").get("tray") != host_start,
        )
        self.command("host", "coop_press_cancel", {"unit": "mp2_cr_h1"})
        states = self.wait_condition(
            "host cancel restored the block",
            lambda s: s["host"].get("open", {}).get("mp2_cr_h1") is False
            and self._unit(s, "host", "mp2_cr_h1").get("tray") == host_start,
            diagnostic=lambda s: "open=%r tray=%r start=%r" % (
                s["host"].get("open", {}).get("mp2_cr_h1"),
                self._unit(s, "host", "mp2_cr_h1").get("tray"), host_start),
        )
        self.checkpoint("coop-host-cancel", states)
        self.command("host", "press_activate", {"unit": "mp2_cr_h1"})
        self.wait_condition(
            "host activation open again",
            lambda s: s["host"].get("open", {}).get("mp2_cr_h1") is True,
        )
        self.command("host", "coop_attack", {"attacker": "mp2_cr_h1", "target": "mp2_cr_a1"})
        states = self.wait_condition(
            "host shot logged",
            lambda s: any("Computer Block" in line for line in s["host"].get("battle_log_tail", [])),
            diagnostic=lambda s: "host log: %r" % s["host"].get("battle_log_tail", []),
        )
        self.checkpoint("coop-host-shot", states)
        guest_start = self._unit(states, "guest", "mp2_cr_g1").get("tray")
        self.command("guest", "press_activate", {"unit": "mp2_cr_g1"})
        self.wait_condition(
            "guest activation open",
            lambda s: s["guest"].get("open", {}).get("mp2_cr_g1") is True,
        )
        self.command("guest", "coop_move", {"unit": "mp2_cr_g1", "dz_in": 2.0})
        self.wait_condition(
            "guest block moved",
            lambda s: self._unit(s, "guest", "mp2_cr_g1").get("tray") != guest_start,
        )
        self.command("guest", "press_end", {"unit": "mp2_cr_g1"})
        states = self.wait_condition(
            "guest move reached host and the round advanced on both peers",
            lambda s: s["guest"].get("open", {}).get("mp2_cr_g1") is False
            and self._unit(s, "host", "mp2_cr_g1").get("tray") == self._unit(s, "guest", "mp2_cr_g1").get("tray")
            and all(int(v.get("round", 0)) >= 2 for v in s.values()),
            diagnostic=lambda s: "host=%r guest=%r open=%r rounds=%r" % (
                self._unit(s, "host", "mp2_cr_g1").get("tray"),
                self._unit(s, "guest", "mp2_cr_g1").get("tray"),
                s["guest"].get("open", {}).get("mp2_cr_g1"),
                {r: s[r].get("round") for r in s}),
        )
        self.checkpoint("coop-guest-move", states)
        self.command("host", "coop_ask_choice", {"unit": "mp2_cr_g1"})
        states = self.wait_condition(
            "guest owner answered the choice",
            lambda s: bool(s["host"].get("coop_choice")) and s["guest"].get("coop_owner_answers", 0) > 0,
            diagnostic=lambda s: "choice=%r guest_answers=%r" % (
                s["host"].get("coop_choice"), s["guest"].get("coop_owner_answers")),
        )
        self.checkpoint("coop-owner-choice", states)
        self.command("host", "coop_score")
        states = self.wait_condition(
            "objective owners by side on both tables",
            lambda s: all(v.get("objective_owners") == [1, 1, 2] for v in s.values()),
            diagnostic=lambda s: "owners: " + repr({r: s[r].get("objective_owners") for r in s}),
        )
        self.checkpoint("coop-score", states)
        self.command("host", "coop_plant_swap")
        states = self.wait_condition(
            "swapped owners caught by the audit",
            lambda s: len(s["host"].get("coop_audit", [])) > 0,
            diagnostic=lambda s: "audit: " + repr(s["host"].get("coop_audit")),
        )
        self.checkpoint("coop-plant-swap", states, compare_units=False)
        self.command("host", "coop_restore_owners")
        self.wait_condition(
            "owners restored",
            lambda s: s["host"].get("coop_audit") == [],
            diagnostic=lambda s: "audit: " + repr(s["host"].get("coop_audit")),
        )
        self.command("host", "coop_plant_slot3")
        states = self.wait_condition(
            "seat 3 in a two-side field caught by the audit",
            lambda s: len(s["host"].get("coop_audit", [])) > 0,
            diagnostic=lambda s: "audit: " + repr(s["host"].get("coop_audit")),
        )
        self.checkpoint("coop-plant-slot3", states, compare_units=False)
        self.command("host", "coop_restore_table")
        self.wait_condition(
            "two-side field restored",
            lambda s: s["host"].get("coop_audit") == [],
            diagnostic=lambda s: "audit: " + repr(s["host"].get("coop_audit")),
        )
        self.command("host", "coop_verdict")
        states = self.wait_condition(
            "verdict after clean audit",
            lambda s: "You win — NACHTMAHR yields." in s["host"].get("coop_verdict", ""),
            diagnostic=lambda s: "verdict=%r" % s["host"].get("coop_verdict"),
        )
        self.checkpoint("coop-verdict", states, compare_units=False)
        print("[mp2] PASS co-op regiments sides audit and verdict")

    @staticmethod
    def _regiment_gap(states: dict[str, dict], unit: str = "mp2_reg_h1") -> float | None:
        """M4b: the largest host-guest distance in metres over the tray and every member (None: a peer lacks the block)."""
        host, guest = (Run._unit(states, role, unit) for role in ("host", "guest"))
        if "tray" not in host or "tray" not in guest or len(host["members"]) != len(guest["members"]):
            return None
        pairs = [(host["tray"][:2], guest["tray"][:2])] + list(zip(host["members"], guest["members"]))
        return max(math.dist(a, b) for a, b in pairs)

    def _regiment_wounds_scenario(self) -> None:
        """Only the host forms the regiment. The guest rebuilds it from a full state on join or reconnect."""
        self.wait_value("initial full state", self.guest_state_syncs, timeout=LINK_CUT_WAIT_S)
        if self.regiment_wounds == "rejoin":
            assert self.proxy is not None
            self.command("host", "setup")
            syncs = self.guest_state_syncs()
            self.proxy.cut(LINK_CUT_S)
            time.sleep(LINK_CUT_S)
            self.proxy.restore()
            self.wait_condition(
                "full state after a real host reconnect",
                lambda s: self.guest_state_syncs() > syncs and any(
                    e["e"] in ("relay_reconnected", "host_rejoined") for e in s["host"]["link_events"]),
                timeout=LINK_CUT_WAIT_S,
            )
        time.sleep(STATE_SYNC_SETTLE_S)

        def matches(states: dict[str, dict], taken: int) -> bool:
            for role in ("host", "guest"):
                state = states.get(role, {})
                block = self._unit(states, role, "mp2_reg_h1")
                if not state.get("session_ready") or not state.get("watching"):
                    return False
                if block.get("frontage") != 5 or block.get("wounds_taken") != taken:
                    return False
                if [bool(p) for p in block["positions"]] != [True] * (10 - taken) + [False] * taken:
                    return False
            return True

        before = self.wait_condition("ten models on both tables", lambda s: matches(s, 0))
        self.command("host", "regiment_wound")
        landed = self.wait_condition("one back-rank casualty on both tables", lambda s: matches(s, 1))
        # A stale reply brought the casualty back after 12 seconds. Count from join through a fresh
        # snapshot at least 15 seconds after both tables first agreed.
        time.sleep(15)
        self.command_both("snapshot")
        after = self.wait_condition("fresh snapshots", lambda s: all(
            state["last_seq"] == self.seq[role] for role, state in s.items()))
        atomic_json(self.run_dir / "regiment-wounds.json", {"before": before, "landed": landed, "after": after})
        counts = [{r: s[r]["reg_received"] for r in ("host", "guest")} for s in (before, landed, after)]
        expected = {"host": {}, "guest": {"sync_regiment_wounds": 1}}
        held = matches(after, 1)
        result = f"regiment {self.regiment_wounds}, held after 15s={held}, received before/landed/after={counts}"
        if not held or counts != [{"host": {}, "guest": {}}, expected, expected]:
            raise HarnessFailure(result)
        print(f"[mp2] PASS {result}")

    def _regiment_landing_scenario(self) -> None:
        """Compare acknowledged trays after an Advance and a wound. Plant isolated
        disagreements on the guest and count the real End checks and repairs."""
        unit = "mp2_reg_h1"
        self.command_both("setup")
        self.wait_condition("fixture on both peers", lambda s: all(v.get("fixture_ready") for v in s.values()))
        self.command_both("set_automatic")
        self.wait_condition("agreed Automatic room", lambda s: all(v.get("rules") == 1 for v in s.values()))
        self.command_both("setup_regiment")

        def difference(s: dict[str, dict]) -> str:
            for role in ("host", "guest"):
                seq = self.seq[role]
                if s.get(role, {}).get("last_seq") != seq:
                    return f"{role} still waiting for snapshot {seq}"
            host, guest = (self._unit(s, role, unit) for role in ("host", "guest"))
            for role, u in (("host", host), ("guest", guest)):
                if "tray" not in u:
                    return f"{role} missing tray"
                if len(u["members"]) != len(u["member_ids"]):
                    return f"{role} missing member positions for {u['member_ids']}"
            for role, a, b in (("guest", host, guest), ("host", guest, host)):
                missing = sorted(set(a["member_ids"]) - set(b["member_ids"]))
                if missing:
                    return f"{role} missing members {missing}"
            if not host["members"]:
                return "empty trays"
            for key in ("member_ids", "alive", "fatigued", "frontage", "wounds_taken", "heroes"):
                if host[key] != guest[key]:
                    return f"{key} host={host[key]} guest={guest[key]}"
            yaw = math.remainder(host["tray"][2] - guest["tray"][2], math.tau)
            if abs(yaw) > 0.0001:
                return f"tray yaw differs by {math.degrees(yaw):.3f} degrees"
            gap = self._regiment_gap(s, unit)
            return "" if gap <= 0.001 else f"tray or member position differs by {gap * 1000:.1f} mm"

        def tables(s: dict[str, dict]) -> str:
            rows = [f"{unit} {difference(s) or 'matches'}"]
            for role in ("host", "guest"):
                u = self._unit(s, role, unit)
                warnings = [line for line in self.clients[role].lines if "WARNING:" in line]
                rows.append(f"{role}: tray {u.get('tray')} ids {u.get('member_ids')} members {u.get('members')} "
                            f"alive {u.get('alive')} fatigued {u.get('fatigued')} warnings {warnings[-3:]} "
                            f"log {s.get(role, {}).get('battle_log_tail')}")
            return "\n  ".join(rows)

        def converged(label: str) -> dict:
            states = self.wait_condition(label, lambda s: not difference(s), timeout=20.0, diagnostic=tables)
            print(f"[mp2] PASS {label}\n  {tables(states)}")
            return states

        states = converged("regiment formed alike on both peers")
        before = self._unit(states, "host", unit)["tray"]
        move = {"unit": unit, "dx_in": 4.0}
        print(f"[mp2] host regiment_core_landing {move}")
        self.command("host", "regiment_core_landing", move)
        states = converged("the guest sees the regiment where the core put it")
        moved = self._unit(states, "host", unit)["tray"]
        if math.dist(before[:2], moved[:2]) < 0.0254:
            raise HarnessFailure(f"{unit} host tray did not move: {before} -> {moved}")

        def check_end(case: str) -> None:
            if case == "rewind":
                self.command("guest", "regiment_rewind")
            else:
                self.command("guest", "regiment_corrupt", {"case": case})
            planted = self.wait_condition(
                f"{unit} {case} guest snapshot", lambda s: s["guest"].get("last_seq") == self.seq["guest"],
                diagnostic=tables)

            # One normal End check. A real disagreement costs one notice and one
            # retry. A whole turn is the same direction and must cost neither.
            def traffic(s: dict) -> tuple[int, int, int]:
                h, g = (s[r]["one_core"] for r in ("host", "guest"))
                return (h["received"].get("activation_mismatch", 0), g["received"].get("activation_check", 0),
                        g["checks_ok"])

            repair = case != "wrapped"
            initial = traffic(planted)
            planted_diff = difference(planted)
            self.command("host", "regiment_mismatch")

            def finished(s: dict) -> bool:
                notices, checks, matches = traffic(s)
                # A retry proves the host got a notice. Its own snapshot can lag.
                return (s["host"].get("last_seq") == self.seq["host"] and matches > initial[2]
                        and (checks == initial[1] + 1 or notices > initial[0]))

            result = self.wait_condition(
                f"{unit} {case} End check", finished, timeout=20.0,
                diagnostic=lambda s: f"notices/checks/matches {initial} to {traffic(s)}\n{tables(s)}")
            delta = tuple(b - a for a, b in zip(initial, traffic(result)))
            expected = (1, 2, 1) if repair else (0, 1, 1)
            before = planted["guest"]["reg_received"]
            updates = {k: v - before.get(k, 0) for k, v in result["guest"]["reg_received"].items()
                       if v != before.get(k, 0)}
            required = {"rewind": "sync_regiment_pose", "yaw": "sync_regiment_pose",
                        "frontage": "sync_regiment_frontage", "alive": "sync_model_wounds"}
            missing = case in required and required[case] not in updates
            noisy = not repair and (updates or any(planted[r].get("battle_log_tail") != result[r].get("battle_log_tail")
                                                  for r in ("host", "guest")))

            def same_digest(s: dict) -> bool:
                return self._unit(s, "host", unit)["digest"] == self._unit(s, "guest", unit)["digest"]

            # checks_ok also accepts rows_match across a millimetre rounding
            # boundary. Compare the actual trays independently of that check.
            if (bool(planted_diff) != repair or difference(result)
                    or delta != expected or noisy or missing
                    or any(count != 1 for count in updates.values())):
                raise HarnessFailure(f"{unit} {case} End: planted {planted_diff}, same digest before={same_digest(planted)} after={same_digest(result)}, "
                                     f"notices/checks/matches {delta}, expected {expected}, updates {updates}\n  {tables(result)}")
            print(f"[mp2] PASS {unit} {case} End: notices/checks/matches {delta}, updates {updates}")

        for case in ("rewind", "wrapped", "yaw", "frontage", "alive"):
            check_end(case)
        self.command("host", "regiment_wound")
        converged("after a wound the guest's block still matches")
        check_end("heroes")

    def _one_core_scenario(self) -> None:
        """One-core P3 step 54 (agreed Automatic room): each plain activation runs
        through the production doors (Activate, a drag, End) and the other table's digest check is silent - also for the
        LAST activation of the round, whose fact ends the round on the host before its check arrives. Then a desync planted
        on the host is reported, the guest (who ran the activation) pushes only what differs, the re-check matches."""
        self.command_both("setup")
        self.wait_condition("fixture on both peers", lambda s: all(v.get("fixture_ready") for v in s.values()))
        self.command_both("set_automatic")
        self.checkpoint("one-core-automatic", self.wait_condition(
            "agreed Automatic room, P1 opens", lambda s: all(v.get("rules") == 1 and v.get("turn") == 1 for v in s.values())))
        oc = lambda s, role, key: s[role]["one_core"].get(key, 0) if key == "checks_ok" \
            else s[role]["one_core"]["received"].get(key, 0)
        diag = lambda s: "one_core=%r round=%r" % ({r: s[r].get("one_core") for r in s}, {r: s[r].get("round") for r in s})
        self.command("host", "one_core_activate_move_end", {"unit": "mp2_oc_h1"})
        self.checkpoint("one-core-host-end", self.wait_condition(
            "the host's activation reached the guest, its check matched there",
            lambda s: self.require_unit_value(s, "mp2_oc_h1", "activated", True) and oc(s, "guest", "checks_ok") == 1
            and all(v.get("turn") == 2 for v in s.values()), diagnostic=diag))
        self.command("guest", "one_core_activate_move_end", {"unit": "mp2_oc_g1"})
        self.checkpoint("one-core-round-end", self.wait_condition(
            "the round's last activation ended round 1 on the host, and its check was still compared there",
            lambda s: all(v.get("round") == 2 for v in s.values()) and oc(s, "host", "checks_ok") == 1, diagnostic=diag))
        if any(oc(self.checkpoints[-1], r, "activation_mismatch") for r in ("host", "guest")):
            raise HarnessFailure(f"one-core: a mismatch on equal tables: {self.checkpoints[-1]['host']['one_core']}")
        # the guest's unit rolled its Bounding inches at its start: one roll, the same number and the same line on both tables
        rolls = [self._unit(self.checkpoints[-1], r, "mp2_oc_g1").get("bounding_roll") for r in ("host", "guest")]
        said = [[t for t in self.checkpoints[-1][r].get("rolled_lines", []) if t.startswith("Wolfborn: ")] for r in ("host", "guest")]
        if not rolls[0] or rolls[0] != rolls[1] or len(said[0]) != 1 or said[0] != said[1]:
            raise HarnessFailure(f"one-core: the start roll differs: host {rolls[0]} {said[0]}, guest {rolls[1]} {said[1]}")
        print(f"[mp2] PASS the guest's start roll reached the host: {said[0][0]}")
        turn = self.checkpoints[-1]["host"].get("turn")
        self.command("host", "plant_desync")
        self.command("guest", "resend_check")
        line = "Core Guest: the tables disagreed after its activation - the state of "
        self.checkpoint("one-core-corrected", self.wait_condition(
            "the host reported, the guest pushed, the re-check matched",
            lambda s: oc(s, "guest", "activation_mismatch") == 1 and oc(s, "host", "checks_ok") == 2
            and self.require_unit_value(s, "mp2_oc_g1", "activated", False) and all(v.get("turn") == turn for v in s.values())
            and all(any(t.startswith(line) for t in v.get("battle_log_tail", [])) for v in s.values()),
            diagnostic=lambda s: diag(s) + " host_g1=%r" % self._unit(s, "host", "mp2_oc_g1")))
        self._wound_alloc_phase()
        self._effect_trap_wound_alloc_phase()
        self._push_replace_phase()
        self._dangerous_wound_alloc_phase(drop_guest=False)

    def _dangerous_alloc_scenario(self) -> None:
        self.command_both("setup")
        self.wait_condition("fixture on both peers", lambda s: all(v.get("fixture_ready") for v in s.values()))
        self.command_both("set_automatic")
        self.wait_condition("agreed Automatic room", lambda s: all(v.get("rules") == 1 for v in s.values()))
        self._dangerous_wound_alloc_phase(drop_guest=True)

    def _dangerous_wound_alloc_phase(self, drop_guest: bool = False) -> None:
        """Dangerous terrain wound_alloc: host runs CoreActivation.run_dangerous on guest's mixed-Tough unit.
        Half 1: guest clicks Tough slot 1 -> both peers agree on [1, 2].
        Half 2 (when drop_guest=True): guest holds prompt open and closes mid-prompt -> host falls back to auto [0, 3]."""
        self.command_both("setup_dangerous_alloc")
        unit, drop_unit = "mp2_dang_g", "mp2_dang_drop"
        self.wait_condition(
            "dangerous wound-allocation units on both peers",
            lambda s: all(self._unit(s, r, unit) and self._unit(s, r, drop_unit) for r in ("host", "guest")))
        self.command("guest", "arm_dangerous_prompt", {"unit": unit, "clicks": [1], "dice": 4})
        self.command("host", "one_core_dangerous", {"unit": unit, "dice": 4})
        wounds = lambda s, role, uid: self._unit(s, role, uid).get("wounds", [])
        self.checkpoint("one-core-dangerous-wound-alloc", self.wait_condition(
            "guest's Tough slot 1 took the dangerous wound on both peers",
            lambda s: wounds(s, "host", unit) == [1, 2] and wounds(s, "guest", unit) == [1, 2]
            and s["guest"]["one_core"]["dangerous"]["opened"] >= 1
            and s["host"]["one_core"]["dangerous"]["done"] >= 1,
            diagnostic=lambda s: "dang host=%r guest=%r meta=%r tail=%r" % (
                wounds(s, "host", unit), wounds(s, "guest", unit),
                {r: s[r]["one_core"]["dangerous"] for r in s}, s["host"].get("battle_log_tail", [])[-5:])))
        if not drop_guest:
            return
        self.command("guest", "arm_dangerous_prompt", {"unit": drop_unit, "dice": 4, "hold_open": True})
        self.command("host", "one_core_dangerous", {"unit": drop_unit, "dice": 4})
        self.wait_condition(
            "guest holds the dangerous wound prompt open",
            lambda s: s["guest"]["one_core"]["dangerous"]["drop_opened"] == 1,
            diagnostic=lambda s: "drop meta=%r" % {r: s[r]["one_core"]["dangerous"] for r in s})
        self.seq["guest"] += 1
        atomic_json(self.clients["guest"].command_path, {"seq": self.seq["guest"], "action": "close_window", "args": {}})
        self.clients["guest"].proc.wait(timeout=20)
        host = self.clients["host"]
        self.wait_value(
            "host falls back cleanly to automatic casualty order after guest drop mid-prompt",
            lambda: (
                host.state()
                if self._unit({"host": host.state()}, "host", drop_unit).get("wounds") == [0, 3]
                and host.state().get("one_core", {}).get("dangerous", {}).get("done", 0) >= 2
                and any("no answer to the wound allocation" in line for line in host.state().get("battle_log_tail", []))
                else None
            ),
            timeout=30,
            clients=(host,),
        )
        print("[mp2] PASS one-core-dangerous-peer-drop-fallback")

    def _push_replace_phase(self) -> None:
        """Plan step 29e-2b (D-29 Q3 by the book, 3.6 p.15: the opponent places the pushed unit's other models within 1 in):
        the side on turn shoots the other side's squad with its dice in the step transcript (two kills, a failed morale
        test, a 5 to push), answers Push? and drags the spot; the DEFENDER's machine is asked over the real relay, its player
        drags the second survivor 0.5 in from the pushed model and presses Enter. Both peers must end with that model on the
        defender's dragged spot to 1 mm. `--plant-push-shift` sends the answer that far off the drag: the wait must fail."""
        attacker, defender = ("host", "guest") if self.checkpoints[-1]["host"].get("turn") == 1 else ("guest", "host")
        for role in ("host", "guest"):
            self.command(role, "setup_push_replace", {"attacker": 1 if attacker == "host" else 2})
        gun, squad = "mp2_pr_a", "mp2_pr_d"
        self.wait_condition(
            "the push units on both peers",
            lambda s: all(self._unit(s, r, gun) and self._unit(s, r, squad) for r in ("host", "guest")))
        self.command(defender, "answer_push_replace", {"plant_shift_in": float(getattr(self.args, "plant_push_shift", 0.0))})
        self.command(attacker, "one_core_push")
        self.wait_condition(
            f"the {defender} sees its own model lifted while the {attacker} drags it",
            lambda s: any(len(p) >= 3 and p[1] > 0.04 for p in self._unit(s, defender, squad).get("positions", [])),
            diagnostic=lambda s: "%s squad=%r" % (defender, self._unit(s, defender, squad).get("positions")))
        pr = lambda s: s[defender]["one_core"]["push_replace"]

        def on_spot(s: dict, role: str) -> bool:
            spot = pr(s).get("spot") or []
            return bool(spot) and any(
                len(p) >= 3 and abs(p[0] - spot[0]) < 0.001 and abs(p[2] - spot[2]) < 0.001 for p in self._unit(s, role, squad).get("positions", []))

        self.checkpoint("one-core-push-replace", self.wait_condition(
            f"the {defender}'s dragged spot stands on both peers to 1 mm",
            lambda s: pr(s).get("opened", 0) >= 1 and on_spot(s, "host") and on_spot(s, "guest")
            and self._unit(s, "host", squad).get("positions") == self._unit(s, "guest", squad).get("positions"),
            diagnostic=lambda s: "defender=%s prompt=%r host=%r guest=%r" % (
                defender, pr(s), self._unit(s, "host", squad).get("positions"), self._unit(s, "guest", squad).get("positions"))))

    def _push_drag_scenario(self) -> None:
        """The push phase alone, with `--push-drag-only host|guest` naming the side that attacks and drags the enemy model."""
        self.command_both("setup")
        self.wait_condition("fixture on both peers", lambda s: all(v.get("fixture_ready") for v in s.values()))
        self.command_both("set_automatic")
        self.checkpoint("push-drag-automatic", self.wait_condition(
            "agreed Automatic room, P1 opens", lambda s: all(v.get("rules") == 1 and v.get("turn") == 1 for v in s.values())))
        if self.args.push_drag_only == "guest":
            self.command("host", "one_core_activate_move_end", {"unit": "mp2_oc_h1"})
            self.checkpoint("push-drag-guest-turn", self.wait_condition(
                "the guest's turn", lambda s: all(v.get("turn") == 2 for v in s.values())))
        self._push_replace_phase()

    def _wound_alloc_phase(self) -> None:
        """P4.D-25 (the wound-allocation choice, the switch at its default - ON since P4.D-27): the host shoots the guest's three
        plain models with two loadouts. The core asks the wound allocation of the OWNER, the guest clicks the last model (the
        prompt previews, the core lands), and both tables end with that model dead. The automatic order takes the first models
        first: an answer routed to the host (which answers automatic) leaves the last model alive and the wait times out."""
        self.command_both("setup_wound_alloc")
        wall, gun = "mp2_wa_g", "mp2_wa_h"
        self.wait_condition(
            "the wound-allocation units on both peers",
            lambda s: all(self._unit(s, r, wall) and self._unit(s, r, gun) for r in ("host", "guest")))
        self.command("guest", "answer_wound_prompt", {"clicks": [2, 2, -1]})
        self.command("host", "one_core_shoot", {"unit": gun, "target": wall})
        wounds = lambda s, role: self._unit(s, role, wall).get("wounds", [])
        landed = lambda s: (
            len(wounds(s, "guest")) == 3 and wounds(s, "host") == wounds(s, "guest")
            and wounds(s, "guest")[2] == 0
            and s["guest"]["one_core"]["wound_prompt"]["opened"] == 1)
        self.checkpoint("one-core-wound-alloc", self.wait_condition(
            "the guest's clicked model took the wound, the same on both peers", landed,
            diagnostic=lambda s: "wall wounds host=%r guest=%r prompt=%r tail=%r" % (
                wounds(s, "host"), wounds(s, "guest"), s["guest"]["one_core"]["wound_prompt"],
                s["host"].get("battle_log_tail", [])[-4:])))

    def _effect_trap_wound_alloc_phase(self) -> None:
        """one-core-effects: host resolves secret Trap D6+1 hits on a guest-owned mixed-kit unit via
        NmlCore.step_effect_hits; (a) guest receives wound_alloc:effect:<unit>:0 over the relay and clicks
        slot 2 (both peers agree [1, 1, 0]); (b) a second unit drops/ignores the prompt mid-choice and the
        host falls back after timeout to automatic slot 0 ([0, 1, 1] on both peers)."""
        trap_ok, trap_drop = "mp2_trap_g", "mp2_trap_drop"
        for role in ("host", "guest"):
            self.command(role, "setup_trap_alloc", {"unit": trap_ok, "net_id": 9420, "x": 0.25})
        self.wait_condition(
            "trap alloc unit on both peers",
            lambda s: all(self._unit(s, r, trap_ok) for r in ("host", "guest")))
        self.command("guest", "answer_wound_prompt", {"unit": trap_ok, "clicks": [2, -1]})
        self.command("host", "one_core_trap", {"unit": trap_ok})
        wounds = lambda s, role, uid: self._unit(s, role, uid).get("wounds", [])
        self.checkpoint("one-core-trap-wound-alloc", self.wait_condition(
            "guest answered trap wound_alloc and slot 2 took wounds on both peers",
            lambda s: (
                len(wounds(s, "host", trap_ok)) == 3 and wounds(s, "host", trap_ok) == wounds(s, "guest", trap_ok)
                and wounds(s, "guest", trap_ok)[2] < 4
                and s["guest"]["one_core"]["wound_prompt"]["opened"] == 1),
            diagnostic=lambda s: "trap_ok host=%r guest=%r prompt=%r tail=%r" % (
                wounds(s, "host", trap_ok), wounds(s, "guest", trap_ok), s["guest"]["one_core"]["wound_prompt"],
                s["host"].get("battle_log_tail", [])[-4:])))
        # (b) Peer drop / unanswered prompt mid-choice -> host falls back after timeout to automatic slot 0 (slot 2 untouched).
        for role in ("host", "guest"):
            self.command(role, "setup_trap_alloc", {"unit": trap_drop, "net_id": 9430, "x": 0.40, "timeout_s": 1.5})
        self.wait_condition(
            "trap drop unit on both peers",
            lambda s: all(self._unit(s, r, trap_drop) for r in ("host", "guest")))
        self.command("host", "one_core_trap", {"unit": trap_drop})
        self.checkpoint("one-core-trap-peer-drop", self.wait_condition(
            "host timed out unanswered trap wound_alloc and landed automatic slot 0 on both peers",
            lambda s: (
                len(wounds(s, "host", trap_drop)) == 3 and wounds(s, "host", trap_drop) == wounds(s, "guest", trap_drop)
                and wounds(s, "guest", trap_drop)[0] < 4 and wounds(s, "guest", trap_drop)[2] == 4),
            diagnostic=lambda s: "trap_drop host=%r guest=%r tail=%r" % (
                wounds(s, "host", trap_drop), wounds(s, "guest", trap_drop),
                s["host"].get("battle_log_tail", [])[-4:])))
        self.command_both("clear_wound_prompt")

    def stop(self) -> None:
        for role in self.seq:
            if role in self.clients and self.clients[role].proc.poll() is None:
                try:
                    self.seq[role] += 1
                    atomic_json(
                        self.clients[role].command_path,
                        {"seq": self.seq[role], "action": "quit", "args": {}},
                    )
                except OSError:
                    pass
        for client in self.clients.values():
            try:
                client.proc.wait(timeout=5)
            except subprocess.TimeoutExpired:
                kill_group(client.proc)
            client.close_log()
            fatal = client.fatal_log_line()
            if fatal and self.shutdown_failure is None:
                self.shutdown_failure = f"{client.role}: script error in log: {fatal}"
            if getattr(self.args, "require_core", False) and not core_loaded(client.lines) and self.shutdown_failure is None:
                self.shutdown_failure = (
                    f"{client.role}: NmlCore did not load (--require-core): the one-core flow is inert without it"
                )
            stall = worst_stall_s(client.lines)
            if stall > STALL_LIMIT_S and self.shutdown_failure is None:
                self.shutdown_failure = (
                    f"{client.role}: main-loop stall {stall:.1f}s exceeds the "
                    f"{STALL_LIMIT_S:.0f}s baseline (relay drops peers near 30s)"
                )
        for proxy in self.proxies.values():
            proxy.close()
        kill_group(self.relay)
        if self.relay_log:
            self.relay_log.close()
        for directory in self.xdg_dirs:
            shutil.rmtree(directory, ignore_errors=True)


def first_difference(left: object, right: object, path: str = "state") -> str:
    if type(left) is not type(right):
        return f"{path}: host={left!r}, guest={right!r}"
    if isinstance(left, dict):
        for key in sorted(set(left) | set(right)):
            if key not in left or key not in right:
                return f"{path}.{key}: host={left.get(key)!r}, guest={right.get(key)!r}"
            if left[key] != right[key]:
                return first_difference(left[key], right[key], f"{path}.{key}")
    elif isinstance(left, list):
        for index, (lvalue, rvalue) in enumerate(zip(left, right)):
            if lvalue != rvalue:
                return first_difference(lvalue, rvalue, f"{path}[{index}]")
        if len(left) != len(right):
            return f"{path}.length: host={len(left)}, guest={len(right)}"
    return f"{path}: host={left!r}, guest={right!r}"


def deterministic_view(checkpoints: list[dict]) -> list[dict]:
    """Remove the relay's deliberately random room code, retaining all test state and logs."""
    value = json.loads(json.dumps(checkpoints))
    for checkpoint in value:
        for role in ("host", "guest"):
            room = checkpoint[role].get("room", "")
            displayed = f"{room[:3]}-{room[3:]}" if len(room) == 6 else room
            if room:
                checkpoint[role]["battle_log_tail"] = [
                    line.replace(displayed, "<room>").replace(room, "<room>")
                    for line in checkpoint[role].get("battle_log_tail", [])
                ]
            checkpoint[role]["room"] = "<room>"
            checkpoint[role].pop("net_status_seen", None)  # timing-dependent connect texts
            checkpoint[role].pop("objects", None)  # bug 4 silence scenario only
            checkpoint[role].pop("link_events", None)  # step 23: wall-clock rejoin events
    return value


def parse_args() -> argparse.Namespace:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--godot", default=os.environ.get("GODOT_CMD", "godot"))
    parser.add_argument("--relay-python", default=sys.executable)
    parser.add_argument("--run-dir", required=True, help="Directory for logs and snapshots.")
    parser.add_argument("--repeat", type=int, default=3, help="Runs to compare (default: 3).")
    parser.add_argument("--seed", type=int, default=240904)
    parser.add_argument("--timeout", type=float, default=120.0, help="Per-scenario timeout.")
    parser.add_argument("--memory-timeout", type=float, default=120.0)
    parser.add_argument("--port", type=int, default=0, help="Relay port; 0 chooses a free port.")
    parser.add_argument(
        "--include-transport",
        action="store_true",
        help="Also run the PR #665 transport scenario (expected to fail before that branch).",
    )
    parser.add_argument(
        "--include-rules-online",
        action="store_true",
        help="Also run the plan 3.6 rules-online alternation gate (agreed Automatic room).",
    )
    parser.add_argument(
        "--start-question",
        action="store_true",
        help="Run only the bug 6c scenarios (host start question: yes, no; guest rejoin).",
    )
    parser.add_argument(
        "--silence-only",
        action="store_true",
        help="Run only the bug 4 silence scenarios (host, guest).",
    )
    parser.add_argument(
        "--include-link-cut",
        action="store_true",
        help="Also run the host link cut and restore (#1866/#1867) and the late-join and rejoin regiment casualties.",
    )
    parser.add_argument(
        "--link-cut-only",
        action="store_true",
        help="Run only step 23 (the host's link cut); used for the RED/GREEN proof.",
    )
    parser.add_argument(
        "--guest-owed-cut",
        action="store_true",
        help="Run only #1882: the host waits on the guest's interference, then the host's link is cut.",
    )
    parser.add_argument(
        "--guest-answers-during-cut",
        action="store_true",
        help="#1882 part 2: the guest answers while the host is cut; after the rejoin the host must "
             "take the guest's stored answer instead of waiting out the 120 s owner bound.",
    )
    parser.add_argument(
        "--feat-marks-only",
        action="store_true",
        help="Run only MP1: once-per-game Feat latches on both tables and across a guest rejoin.",
    )
    parser.add_argument(
        "--three-tables-only",
        action="store_true",
        help="Run only Clear Table with a host and two guests: one clear, one number, marks kept through a lost link.",
    )
    parser.add_argument(
        "--one-core-only",
        action="store_true",
        help="Run only one-core P3 step 54: the activation digest check, a planted desync and its correction.",
    )
    parser.add_argument(
        "--push-drag-only",
        choices=("host", "guest"),
        help="Run only the push phase with this side attacking: its real drag of the enemy model, seen on both tables.",
    )
    parser.add_argument(
        "--dangerous-alloc-only",
        action="store_true",
        help="Run only the dangerous terrain remote wound_alloc and peer-drop mid-prompt fallback scenario.",
    )
    parser.add_argument(
        "--include-regiment",
        action="store_true",
        help="Also run the regiment landing, mismatch resend and wound, plus casualties after late join and rejoin.",
    )
    parser.add_argument(
        "--regiment-only",
        action="store_true",
        help="Run only M4b, --repeat times: the regiment landing, mismatch resend and wound compared on both tables.",
    )
    parser.add_argument(
        "--regiment-wounds",
        choices=("late", "rejoin"),
        help="Run only a regiment casualty after a late join or rejoin, checking both tables and traffic for 15s.",
    )
    parser.add_argument(
        "--include-coop-regiments",
        action="store_true",
        help="Also run the co-op Regiments sides proof: two humans and a computer seat on two tables.",
    )
    parser.add_argument(
        "--coop-regiments-only",
        action="store_true",
        help="Run only the co-op Regiments sides proof through the local relay.",
    )
    parser.add_argument(
        "--include-one-core",
        action="store_true",
        help="Also run the one-core P3 step 54 scenario (agreed Automatic room).",
    )
    parser.add_argument(
        "--plant-push-shift",
        type=float,
        default=0.0,
        help="Red run of the one-core push re-place phase: the defender's answer leaves this many inches off its drag.",
    )
    parser.add_argument(
        "--roll-off-only",
        action="store_true",
        help="Run only the roll-off scenario: each player presses for their own die, host draws from the core, both agree.",
    )
    parser.add_argument(
        "--second-wind-only",
        action="store_true",
        help="Run only the Second Wind scenario: the round-close ask on both screens, the guest's choice mirrored.",
    )
    parser.add_argument(
        "--mission-reserves-only",
        action="store_true",
        help="Run only the roles-mission scenario: the host rolls the mission reserves, the guest places the winner.",
    )
    parser.add_argument(
        "--redeploy-setup-only",
        action="store_true",
        help="Run only the Re-Deployment scenario before the start: the sides take turns across two machines.",
    )
    parser.add_argument(
        "--vanguard-only",
        action="store_true",
        help="Run only the Vanguard scenario: the guest drags its unit on after deploying it, both tables read the answer.",
    )
    parser.add_argument(
        "--ambush-redeploy-only",
        action="store_true",
        help="Run only the Ambush Re-Deployment scenario: the guest is asked, withdraws and places the unit again.",
    )
    parser.add_argument(
        "--game-system-only",
        action="store_true",
        help="Run only the game-system switch step 5 scenario: the host-owned table system, a guest's push ignored.",
    )
    parser.add_argument(
        "--generated-board-only",
        choices=["match", "plant", "fallback", "fallback-plant"],
        default="",
        help="Run only GEN-12: a host's generated board reaches a joining guest (match), or is refused (plant: wrong digest)."
        " GEN-15: a guest whose generator differs lays the carried layout (fallback); a wrong carried layout fails (fallback-plant).",
    )
    parser.add_argument(
        "--require-core",
        action="store_true",
        help="Fail the run when a peer log does not say NmlCore loaded (CI: the core library must be installed).",
    )
    parser.add_argument(
        "--rejoin-race",
        action="store_true",
        help="Run only 29(b): both links are cut at once, the host returns first, the guest must stay seated.",
    )
    parser.add_argument(
        "--silence-expect",
        choices=("auto", "fast", "fallback"),
        default="auto",
        help="auto = fast when the relay advertises seat takeover, else today's behaviour.",
    )
    args = parser.parse_args()
    if args.repeat < 1:
        parser.error("--repeat must be at least 1")
    if args.guest_answers_during_cut:
        args.guest_owed_cut = True
    return args


def main() -> int:
    args = parse_args()
    root = Path(args.run_dir).expanduser().resolve()
    root.mkdir(parents=True, exist_ok=True)
    start = time.monotonic()
    reference: list[dict] | None = None

    def run_once(run_dir: Path, rules_online: bool, ref: list[dict] | None, leave: str = "",
                 silence: str = "", outage: bool = False, link_cut: bool = False,
                 rejoin_race: bool = False, guest_owed_cut: bool = False,
                 guest_answers_during_cut: bool = False, feat_marks: bool = False,
                 one_core: bool = False, game_system: bool = False, generated_board: str = "",
                 roll_off: bool = False, dangerous_alloc: bool = False, mission_reserves: bool = False,
                 regiment: bool = False, regiment_wounds: str = "", coop_regiments: bool = False,
                 vanguard: bool = False, ambush_redeploy: bool = False,
                 redeploy_setup: bool = False, redeploy_guest_only: bool = False,
                 clear_three: bool = False) -> list[dict]:
        run_dir.mkdir(parents=True, exist_ok=False)
        run = Run(args, run_dir)
        run.rules_online = rules_online
        run.leave = leave
        run.silence = silence
        run.outage = outage
        run.link_cut = link_cut
        run.three_tables = clear_three
        run.rejoin_race = rejoin_race
        run.guest_owed_cut = guest_owed_cut
        run.guest_answers_during_cut = guest_answers_during_cut
        run.feat_marks = feat_marks
        run.one_core = one_core
        run.dangerous_alloc = dangerous_alloc
        run.game_system = game_system
        run.roll_off = roll_off
        run.mission_reserves = mission_reserves
        run.vanguard = vanguard
        run.ambush_redeploy = ambush_redeploy
        run.redeploy_setup = redeploy_setup
        run.redeploy_guest_only = redeploy_guest_only
        run.generated_board = generated_board
        run.regiment = regiment
        run.regiment_wounds = regiment_wounds
        run.coop_regiments = coop_regiments
        try:
            print(f"[mp2] run {run_dir.name}: {run_dir}")
            run.start()
            run.scenario()
            view = deterministic_view(run.checkpoints)
            atomic_json(run_dir / "deterministic-snapshots.json", view)
            if ref is None:
                ref = view
            elif view != ref:
                detail = first_difference(ref, view, "snapshots")
                raise HarnessFailure(f"{run_dir.name}: snapshots differ from the first run: {detail}")
        finally:
            run.stop()
        if run.shutdown_failure:
            raise HarnessFailure(run.shutdown_failure)
        return ref if ref is not None else view

    try:
        if args.link_cut_only:
            run_once(root / "link-cut-01", False, None, link_cut=True)
            print("[mp2] RESULT PASS: link cut")
            return 0
        if args.three_tables_only:
            run_once(root / "three-tables-01", False, None, clear_three=True)
            print("[mp2] RESULT PASS: three tables")
            return 0
        if args.feat_marks_only:
            run_once(root / "feat-marks-01", False, None, feat_marks=True)
            print("[mp2] RESULT PASS: feat marks")
            return 0
        if args.push_drag_only:
            run_once(root / "push-drag-01", False, None, one_core=True)
            print(f"[mp2] RESULT PASS: push drag ({args.push_drag_only} attacks)")
            return 0
        if args.one_core_only:
            run_once(root / "one-core-01", False, None, one_core=True)
            print("[mp2] RESULT PASS: one core")
            return 0
        if args.dangerous_alloc_only:
            run_once(root / "dangerous-alloc-01", False, None, dangerous_alloc=True)
            print("[mp2] RESULT PASS: dangerous alloc")
            return 0
        if args.game_system_only:
            run_once(root / "game-system-01", False, None, game_system=True)
            print("[mp2] RESULT PASS: game system")
            return 0
        if args.roll_off_only:
            run_once(root / "roll-off-01", False, None, roll_off=True)
            print("[mp2] RESULT PASS: roll-off")
            return 0
        if args.mission_reserves_only:
            run_once(root / "mission-reserves-01", False, None, mission_reserves=True)
            print("[mp2] RESULT PASS: mission reserves")
            return 0
        if args.redeploy_setup_only:
            run_once(root / "redeploy-setup-01", False, None, redeploy_setup=True)
            run_once(root / "redeploy-guest-first-01", False, None, redeploy_setup=True, redeploy_guest_only=True)
            print("[mp2] RESULT PASS: re-deployment online")
            return 0
        if args.vanguard_only:
            run_once(root / "vanguard-01", False, None, vanguard=True)
            print("[mp2] RESULT PASS: vanguard placement")
            return 0
        if args.ambush_redeploy_only:
            run_once(root / "ambush-redeploy-01", False, None, ambush_redeploy=True)
            print("[mp2] RESULT PASS: ambush re-deployment")
            return 0
        if args.second_wind_only:
            for number in range(1, args.repeat + 1):
                reference = run_once(root / f"second-wind-{number:02d}", False, reference)
            print(f"[mp2] RESULT PASS: second wind ({args.repeat} run(s))")
            return 0
        if args.regiment_wounds:
            for number in range(1, args.repeat + 1):
                run_once(root / f"regiment-{args.regiment_wounds}-{number:02d}", False, None,
                         regiment_wounds=args.regiment_wounds)
            print(f"[mp2] RESULT PASS: regiment {args.regiment_wounds} ({args.repeat} run(s))")
            return 0
        if args.regiment_only:
            for number in range(1, args.repeat + 1):
                run_once(root / f"regiment-{number:02d}", False, None, regiment=True)
            print(f"[mp2] RESULT PASS: regiment ({args.repeat} run(s))")
            return 0
        if args.coop_regiments_only:
            for number in range(1, args.repeat + 1):
                run_once(root / f"coop-regiments-{number:02d}", False, None, coop_regiments=True)
            print(f"[mp2] RESULT PASS: co-op regiments ({args.repeat} run(s))")
            return 0
        if args.generated_board_only:
            run_once(root / f"generated-board-{args.generated_board_only}", False, None, generated_board=args.generated_board_only)
            print("[mp2] RESULT PASS: generated board")
            return 0
        if args.rejoin_race:
            run_once(root / "rejoin-race-01", False, None, rejoin_race=True)
            print("[mp2] RESULT PASS: rejoin race")
            return 0
        if args.guest_owed_cut and not (args.include_rules_online or args.include_link_cut):
            run_once(root / "guest-owed-cut-01", False, None, guest_owed_cut=True,
                     guest_answers_during_cut=args.guest_answers_during_cut)
            print("[mp2] RESULT PASS: guest-owed cut")
            return 0
        if args.start_question:
            for answer in ("yes", "no"):
                run = Run(args, root / f"start-question-{answer}")
                run.run_dir.mkdir(parents=True, exist_ok=False)
                run.start_question = answer
                try:
                    run.start()
                    run.scenario()
                finally:
                    run.stop()
            print("[mp2] RESULT PASS: start question")
            return 0
        if args.silence_only:
            for role in ("host", "guest"):
                run_once(root / f"silence-{role}", False, None, silence=role)
            run_once(root / "silence-host-outage", False, None, silence="host", outage=True)
            print("[mp2] RESULT PASS: silence")
            return 0
        for number in range(1, args.repeat + 1):
            reference = run_once(root / f"run-{number:02d}", False, reference)
        online_reference: list[dict] | None = None
        if args.include_rules_online:
            for number in range(1, args.repeat + 1):
                online_reference = run_once(root / f"rules-online-{number:02d}", True, online_reference)
            run_once(root / "mission-reserves-01", False, None, mission_reserves=True)
        run_once(root / "leave-01", False, None, leave="menu")
        run_once(root / "close-01", False, None, leave="close")
        for role in ("host", "guest"):
            run_once(root / f"silence-{role}", False, None, silence=role)
        run_once(root / "silence-host-outage", False, None, silence="host", outage=True)
        run_once(root / "feat-marks-01", False, None, feat_marks=True)
        run_once(root / "game-system-01", False, None, game_system=True)
        run_once(root / "roll-off-01", False, None, roll_off=True)
        run_once(root / "generated-board-01", False, None, generated_board="match")
        run_once(root / "generated-board-fallback-01", False, None, generated_board="fallback")
        if args.include_one_core:
            run_once(root / "one-core-01", False, None, one_core=True)
        if args.include_regiment:
            run_once(root / "regiment-01", False, None, regiment=True)
        if args.include_coop_regiments:
            run_once(root / "coop-regiments-01", False, None, coop_regiments=True)
        if args.include_link_cut or args.include_regiment:
            for join in ("late", "rejoin"):
                run_once(root / f"regiment-{join}-01", False, None, regiment_wounds=join)
        if args.include_link_cut:
            run_once(root / "link-cut-01", False, None, link_cut=True)
            run_once(root / "three-tables-01", False, None, clear_three=True)
        if args.guest_owed_cut:
            # #1882 part 2: wall-clock timing, so it stays out of the snapshot comparison above.
            run_once(root / "guest-owed-cut-01", False, None, guest_owed_cut=True,
                     guest_answers_during_cut=args.guest_answers_during_cut)
        elapsed = time.monotonic() - start
        atomic_json(root / "determinism.json", {
            "runs": args.repeat, "identical": True, "seed": args.seed,
            "rules_online": bool(args.include_rules_online),
            "link_cut": bool(args.include_link_cut),
            "one_core": bool(args.include_one_core),
            "elapsed_seconds": round(elapsed, 3), "snapshots": reference,
        })
        print(f"[mp2] RESULT PASS: {args.repeat} identical run(s), {elapsed:.1f}s")
        return 0
    except (HarnessFailure, OSError, subprocess.SubprocessError) as exc:
        elapsed = time.monotonic() - start
        atomic_json(root / "failure.json", {"error": str(exc), "elapsed_seconds": round(elapsed, 3)})
        print(f"[mp2] RESULT FAIL: {exc}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    raise SystemExit(main())
