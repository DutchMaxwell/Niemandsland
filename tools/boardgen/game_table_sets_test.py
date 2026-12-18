"""game_table_sets.py: the set entry it writes into a kit manifest and the import settings of each map (no network, no Godot)."""
import os
import sys

sys.path.insert(0, os.path.dirname(__file__))
import game_table_sets as g  # noqa: E402


def test_each_kit_gets_its_set_at_real_scale():
    assert g.SETS == {"tiefwerk": ("metal_plate_02", 2.0), "ruintown": ("weathered_brown_planks", 1.8)}
    files = {m: {"url": m + ".ctex", "sha256": m, "size": 1} for m in ("albedo", "normal", "orm")}
    e = g.set_entry("metal_plate_02", 2.0, [0.3, 0.2, 0.1], files)
    assert e["tile_in"] == 78.74 and e["px"] == 2048 and e["license"] == "CC0-1.0"
    assert e["source"] == "polyhaven:metal_plate_02" and e["albedo_mean_srgb"] == [0.3, 0.2, 0.1]
    assert all(e[m] == files[m] for m in files)


def test_the_normal_map_imports_as_a_normal_map_and_the_others_in_high_quality():
    normal, albedo, orm = (g.import_settings(m) for m in ("normal", "albedo", "orm"))
    assert "compress/normal_map=1" in normal and "compress/high_quality=false" in normal
    for text in (albedo, orm):
        assert "compress/normal_map=0" in text and "compress/high_quality=true" in text
    assert g.ORM_PX == g.PX // 2 == 1024
