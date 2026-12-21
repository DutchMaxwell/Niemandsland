#!/usr/bin/env python3
"""Re-pin the gf registry sha256 in the one_core golden fixtures after an intentional
rules_mechanics_gf.json row change. Only provenance.registry_sha256 changes; the
recorded cases stay byte-identical."""
from __future__ import annotations

import hashlib
import json
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
MAP_REL = Path("assets/solo/rules_mechanics_gf.json")
FIXTURES_REL = Path("test/fixtures/one_core")
SYSTEM = "gf"
_SHA256 = re.compile(r"^[0-9a-f]{64}$")


def map_digest(root: Path = ROOT) -> str:
    path = Path(root) / MAP_REL
    if not path.is_file():
        raise SystemExit(f"REFUSED: missing map {path}")
    return hashlib.sha256(path.read_bytes()).hexdigest()


def pinned_fixtures(root: Path = ROOT) -> list[tuple[Path, str]]:
    fixtures_dir = Path(root) / FIXTURES_REL
    if not fixtures_dir.is_dir():
        raise SystemExit(f"REFUSED: missing fixture directory {fixtures_dir}")
    pinned: list[tuple[Path, str]] = []
    for path in sorted(fixtures_dir.glob("golden_*.json")):
        try:
            data = json.loads(path.read_text(encoding="utf-8"))
        except (OSError, json.JSONDecodeError) as exc:
            raise SystemExit(f"REFUSED: unreadable fixture {path}: {exc}") from exc
        if not isinstance(data, dict):
            continue
        prov = data.get("provenance")
        if not isinstance(prov, dict) or "registry_sha256" not in prov:
            continue
        system = prov.get("registry_system")
        if system != SYSTEM:
            raise SystemExit(
                f"REFUSED: {path} pins registry_system={system!r}; this tool re-pins {SYSTEM!r}"
            )
        digest = prov.get("registry_sha256")
        if not isinstance(digest, str) or not _SHA256.fullmatch(digest):
            raise SystemExit(f"REFUSED: {path} has an invalid registry_sha256 {digest!r}")
        pinned.append((path, digest))
    if not pinned:
        raise SystemExit(f"REFUSED: no {SYSTEM} golden provenance pins under {fixtures_dir}")
    return pinned


def stale_fixtures(root: Path = ROOT) -> list[tuple[Path, str]]:
    digest = map_digest(root)
    return [(path, old) for path, old in pinned_fixtures(root) if old != digest]


def repin(root: Path = ROOT) -> list[Path]:
    digest = map_digest(root)
    changed: list[Path] = []
    for path, old in pinned_fixtures(root):
        if old == digest:
            continue
        raw = path.read_bytes()
        needle = f'"registry_sha256": "{old}"'.encode("utf-8")
        if raw.count(needle) != 1:
            raise SystemExit(
                f"REFUSED: {path} must carry exactly one {needle.decode()!r} (found {raw.count(needle)})"
            )
        path.write_bytes(raw.replace(needle, f'"registry_sha256": "{digest}"'.encode("utf-8")))
        changed.append(path)
    return changed


def main() -> int:
    root = ROOT
    digest = map_digest(root)
    pinned = pinned_fixtures(root)
    changed = repin(root)
    if changed:
        print(f"repinned {len(changed)}/{len(pinned)} golden fixture(s) to {SYSTEM} map sha256 {digest}")
        for path in changed:
            print(f"  {path.relative_to(root)}")
    else:
        print(f"{len(pinned)} golden fixture(s) already pin {SYSTEM} map sha256 {digest}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
