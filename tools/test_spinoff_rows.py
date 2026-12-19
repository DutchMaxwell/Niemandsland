"""tools/rules_mechanics_export.py PENDING_SPINOFF_ROWS / SPINOFF_ENHANCED (acts PENDING_EPOCH_SPINOFF_ROWS): the committed
gff / aofs maps carry exactly the rows the generator writes. The registry the full export reads is not in the repo, so the
check strips the pending rows from the committed maps and lets the generator's own pass put them back."""
import copy
import json
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import rules_mechanics_export as rme  # noqa: E402

ROOT = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "assets", "solo")


def _load(system):
    with open(os.path.join(ROOT, "rules_mechanics_%s.json" % system), encoding="utf-8") as fh:
        return json.load(fh)


def _strip(m):
    """The map without the pending epoch's rows and editions."""
    out = copy.deepcopy(m)
    for section in [out["common"]] + list(out["factions"].values()):
        for name in [n for n, e in section.items() if e.get("since_epoch") == rme.PENDING_SPINOFF_EPOCH]:
            del section[name]
        for entry in section.values():
            if (entry.get("next") or {}).get("since_epoch") == rme.PENDING_SPINOFF_EPOCH:
                del entry["next"]
    return out


def _regenerated(system):
    built = {s: _load(s) for s in ("gf", "gff", "aof", "aofs")}
    m = _strip(built[system])
    rme.add_pending_spinoff_rows(system, m["common"], m["factions"], built)
    return m


def test_the_committed_maps_carry_the_generated_spinoff_rows():
    for system in ("gff", "aofs"):
        assert _regenerated(system) == _load(system), system


def test_every_enhanced_base_reads_3_6_1_from_the_pending_epoch():
    for (system, faction, base) in rme.SPINOFF_ENHANCED:
        section = _load(system)["factions"][faction]
        assert section[base]["next"]["since_epoch"] == rme.PENDING_SPINOFF_EPOCH, (faction, base)
        enhanced = section["Enhanced " + base]
        assert enhanced["since_epoch"] == rme.PENDING_SPINOFF_EPOCH, (faction, base)
        assert enhanced["params"].get("upgrades", base) == base, (faction, base)  # a whole-form twin (AP(-2)) has none
        aura = section["Enhanced %s Aura" % base]["params"]
        assert aura["grants"] == "Enhanced " + base and aura["max_picks"] == 3, (faction, base)


def test_the_pass_never_overwrites_a_modeled_row():
    for system in ("gff", "aofs"):
        m = _load(system)
        before = copy.deepcopy(m)
        rme.add_pending_spinoff_rows(system, m["common"], m["factions"], {s: _load(s) for s in ("gf", "gff", "aof", "aofs")})
        assert m == before, system
