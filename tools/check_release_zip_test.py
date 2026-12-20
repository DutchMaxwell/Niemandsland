#!/usr/bin/env python3
"""Tests for tools/check_release_zip.py (layouts as in the v0.3.15.0-alpha zips).

Run:  python3 -m pytest -q tools/check_release_zip_test.py
"""

import os
import subprocess
import sys
import zipfile

import pytest

SCRIPT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "check_release_zip.py")
APP = "Niemandsland.app/Contents/"
NOTICES = ["LICENSE", "THIRD_PARTY.md", "THIRD_PARTY_GODOT.txt", "THIRD_PARTY_RUST.md"]
GOOD = [("linux", ["Niemandsland.x86_64", "libnml_core_godot.so"] + NOTICES),
        ("linux", ["a/b/libnml_core_godot.so"] + ["./" + n for n in NOTICES]),
        ("windows", ["Niemandsland.exe", "nml_core_godot.dll"] + NOTICES),
        ("macos", [APP + "MacOS/Niemandsland", APP + "Frameworks/libnml_core_godot.dylib"] + NOTICES)]
BAD = [("linux", ["Niemandsland.x86_64", "Niemandsland.pck"] + NOTICES),
       ("linux", ["xlibnml_core_godot.so"] + NOTICES),
       ("windows", ["Niemandsland.exe", "Niemandsland.pck"] + NOTICES),
       ("macos", [APP + "MacOS/Niemandsland"] + NOTICES),
       ("macos", [APP + "MacOS/libnml_core_godot.dylib"] + NOTICES)]  # present, but not in Frameworks


def run(tmp_path, names, platform):
    path = tmp_path / "t.zip"
    if names is None:
        path.write_text("not a zip")
    else:
        with zipfile.ZipFile(path, "w") as z:
            for n in names:
                z.writestr(n, "x")
    return subprocess.run([sys.executable, SCRIPT, str(path), platform],
                          capture_output=True, text=True)


@pytest.mark.parametrize("platform,names", GOOD)
def test_a_zip_with_the_core_passes(tmp_path, platform, names):
    r = run(tmp_path, names, platform)
    assert r.returncode == 0 and r.stdout.startswith("OK"), r


@pytest.mark.parametrize("platform,names", BAD)
def test_a_zip_without_the_core_fails_with_a_message(tmp_path, platform, names):
    r = run(tmp_path, names, platform)
    assert r.returncode == 1 and "FAIL" in r.stderr and "nml_core_godot" in r.stderr, r


@pytest.mark.parametrize("platform,names,msg", [
    ("windows", GOOD[0][1], "FAIL"),  # a linux zip checked as windows
    ("beos", GOOD[0][1], "usage"), ("linux", None, "cannot read")])
def test_wrong_platform_or_input_fails(tmp_path, platform, names, msg):
    r = run(tmp_path, names, platform)
    assert r.returncode == 1 and msg in r.stderr, r


@pytest.mark.parametrize("platform,names", GOOD)
@pytest.mark.parametrize("dropped", NOTICES)
def test_a_zip_without_a_licence_notice_fails_with_its_name(tmp_path, platform, names, dropped):
    kept = [n for n in names if n not in (dropped, "./" + dropped)]
    r = run(tmp_path, kept, platform)
    assert r.returncode == 1 and "FAIL" in r.stderr and dropped in r.stderr, r


def test_a_notice_inside_a_folder_does_not_count(tmp_path):
    names = ["Niemandsland.x86_64", "libnml_core_godot.so"] + ["docs/" + n for n in NOTICES]
    r = run(tmp_path, names, "linux")
    assert r.returncode == 1 and "LICENSE" in r.stderr, r
