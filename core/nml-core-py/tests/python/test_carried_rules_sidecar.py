"""The kits sidecar (the table's own import, `tools/export_model_kits.gd`) is where self-play learns which model has a
rule from its item (`carries`); a game recorded below `EPOCH_199_MARK_GRANTS` gets neither that key nor `auras`."""

import json

import nml_core
import selfplay


def test_the_sidecar_hands_carries_to_a_new_game_only(tmp_path, monkeypatch):
    monkeypatch.delenv("NML_KITS_DIR", raising=False)
    kit = {"weapons": [], "carries": ["Impact"], "auras": ["Courage Aura"]}
    (tmp_path / "army.kits.json").write_text(json.dumps({"units": {"0_u": [kit]}}), encoding="utf-8")
    new = selfplay.kits_sidecar(tmp_path / "army.json", 1, nml_core.EPOCH_199_MARK_GRANTS)
    assert new == {"p1_0_u": [kit]}
    old = selfplay.kits_sidecar(tmp_path / "army.json", 1, nml_core.EPOCH_199_MARK_GRANTS - 1)
    assert old == {"p1_0_u": [{"weapons": []}]}
