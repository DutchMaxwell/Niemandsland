"""The table mirrors some of the core's rules epochs by number; a renumbered core epoch must not pass silently."""
import pathlib
import re

ROOT = pathlib.Path(__file__).resolve().parent.parent


def _value(path, pattern):
    found = re.search(pattern, (ROOT / path).read_text(encoding="utf-8"), re.M)
    assert found, f"{pattern!r} not found in {path}"
    return int(found.group(1))


def test_the_block_move_epoch_matches_the_core():
    core = _value("core/nml-core/src/acts.rs", r"^pub const PENDING_EPOCH_AOFR_BLOCK_MOVE: u32 = (\d+);")
    table = _value("scripts/solo/act_recorder.gd", r"^const EPOCH_AOFR_BLOCK_MOVE := (\d+)$")
    assert table == core
