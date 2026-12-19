"""tools/docs_gate.py: each check fails on a planted fault and passes on the repository itself."""
import importlib.util
import os
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
_spec = importlib.util.spec_from_file_location("docs_gate", Path(__file__).with_name("docs_gate.py"))
gate = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(gate)

TRACKED = ["scripts/main.gd", "core/nml-core/src/acts.rs", "docs/ARCHITECTURE.md"]


def test_stale_name_is_found_and_live_names_pass():
    docs = {"docs/ARCHITECTURE.md": "`scripts/main.gd:12` `main.gd` `src/acts.rs` `scripts/solo/turn_manager.gd`"}
    assert gate.stale_names(docs, TRACKED) == [("docs/ARCHITECTURE.md", "scripts/solo/turn_manager.gd")]


def test_non_code_names_and_placeholders_are_ignored():
    docs = {"docs/ARCHITECTURE.md": "`battlelog.txt` `rules_mechanics_<system>.json` `test_*.py`"}
    assert gate.stale_names(docs, TRACKED) == []


SWITCHES_MD = """| `NML_CORE` | RETIRED 06.12.2026 | nowhere | x |
| `NML_CORE_SLICE` | unset | `scripts/solo/core_slice.gd:90` | x |
| `NML_ONE_CORE_CHOICE_PUSH` | ON | `scripts/solo/core_activation.gd:461` | x |
"""
READS = {"scripts/solo/core_slice.gd": 'OS.get_environment("NML_CORE_SLICE")',
         "scripts/solo/core_activation.gd": 'OS.get_environment("NML_ONE_CORE_CHOICE_%s" % k)'}
SCRIPTS = "\n".join(READS.values())


def test_switches_in_step_pass():
    assert gate.switch_errors(SWITCHES_MD, READS, SCRIPTS, ["push"]) == []


def test_undocumented_read_fails():
    reads = dict(READS, **{"scripts/solo/battle_sim.gd": 'OS.get_environment("NML_SIM_NEW")'})
    errs = gate.switch_errors(SWITCHES_MD, reads, SCRIPTS + "\n" + reads["scripts/solo/battle_sim.gd"], ["push"])
    assert any("no row for the read of NML_SIM_NEW" in e for e in errs)


def test_row_no_longer_read_and_retired_row_still_read_fail():
    md = SWITCHES_MD + "| `NML_GONE` | OFF | `scripts/solo/battle_sim.gd:1` | x |\n"
    errs = gate.switch_errors(md, READS, SCRIPTS + '\nOS.get_environment("NML_CORE")', ["push"])
    assert any("NML_GONE is not read" in e for e in errs)
    assert any("NML_CORE is marked RETIRED" in e for e in errs)


def test_choice_rows_must_match_choice_kinds():
    errs = gate.switch_errors(SWITCHES_MD, READS, SCRIPTS, ["push", "wound_alloc"])
    assert any("differ from CHOICE_KINDS" in e for e in errs)


def test_repository_is_clean():
    cwd = os.getcwd()
    os.chdir(ROOT)
    try:
        assert gate.main() == 0
    finally:
        os.chdir(cwd)
