"""game_table_sets.py: the set entry it writes into a kit manifest and the import settings of each map (no network, no Godot)."""
import os
import sys

import pytest

sys.path.insert(0, os.path.dirname(__file__))
import game_table_sets as g  # noqa: E402


def test_each_kit_gets_its_set_at_real_scale():
    assert g.SETS == {"tiefwerk": ("metal_plate_02", 2.0), "ruintown": ("old_wooden_floor_02", 2.03)}
    assert set(g.GRADE) <= set(g.SETS)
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


def test_a_grade_darkens_and_desaturates_in_linear_light_and_leaves_grey_grey():
    Image = pytest.importorskip("PIL.Image")  # the bake needs Pillow; CI's tools job does not install it
    amber = Image.new("RGB", (4, 4), (200, 110, 30))
    out = g.graded(amber, 0.5, 0.5).getpixel((0, 0))
    assert sum(out) < sum((200, 110, 30)) and (out[0] - out[2]) < (200 - 30)
    assert g.graded(Image.new("RGB", (4, 4), (128, 128, 128)), 1.0, 0.3).getpixel((0, 0)) == (128, 128, 128)
    assert g.graded(amber, 1.0, 1.0).getpixel((0, 0)) == (200, 110, 30)


def test_a_graded_set_names_its_grade_as_a_list():
    files = {m: {"url": m + ".ctex", "sha256": m, "size": 1} for m in ("albedo", "normal", "orm")}
    assert g.set_entry("old_wooden_floor_02", 2.03, [0.1, 0.1, 0.1], files, (0.38, 0.64))["albedo_grade"] == [0.38, 0.64]
    assert "albedo_grade" not in g.set_entry("old_wooden_floor_02", 2.03, [0.1, 0.1, 0.1], files)
