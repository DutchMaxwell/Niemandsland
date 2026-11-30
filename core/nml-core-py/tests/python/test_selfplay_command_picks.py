"""AoF: Skirmish command group (Banner / Musician): its bonus reaches two friendly units "picked before the start of the
game". Self-play never handed those picks to its core: the default zone deployment wrote none, and the arena path wrote
them after the header had gone to the core. From the skirmish catalogue epoch a zone deployment writes them too and the
header goes again after deployment, so the core's profiles carry them; below it self-play stays as recorded.
Game: a Goblin list whose Goblin Leader carries a Banner, against Havoc Dwarves, banked 48 x 48 tier board 1, seed 1."""
import copy
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "python"))

import nml_core  # noqa: E402
import selfplay as sp  # noqa: E402

REPO = Path(__file__).resolve().parents[4]
FIX = Path(__file__).resolve().parent / "fixtures" / "aofs_command"
E = nml_core.PENDING_EPOCH_SKIRMISH_CATALOGUE


def _headers(epoch, monkeypatch):
    seen = []
    real = sp._set_header
    monkeypatch.setattr(sp, "_set_header", lambda core, header: (seen.append(copy.deepcopy(header)), real(core, header))[1])
    sp.play_game(1, FIX / "goblins_300.json", FIX / "havoc_dwarves_300.json", REPO, FIX, dice="table", rules_epoch=epoch)
    return seen


def _banner_picks(header):
    return [p.get("command_picks") for p in header["profiles"].values() if "Banner" in (p.get("special_rules") or [])]


def test_the_banner_picks_reach_the_core_from_the_skirmish_catalogue_epoch(monkeypatch):
    """RED: the zone write or the second header dropped -> the last header the core holds carries no picks."""
    seen = _headers(E, monkeypatch)
    picks = _banner_picks(seen[-1])
    assert picks and all(p and len(p) == 2 for p in picks), picks


def test_below_it_self_play_stays_as_recorded(monkeypatch):
    seen = _headers(E - 1, monkeypatch)
    assert len(seen) == 1, "one header, as before"
    assert not any(_banner_picks(seen[0])), "no picks below the epoch"
