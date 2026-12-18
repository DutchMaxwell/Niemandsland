#!/usr/bin/env python3
"""game_table_sets.py REPO OUT [--collect]: the game table's texture sets (openspec/changes/skirmish-game-table, task 1.1).

One CC0 Poly Haven set per board kit, in the TiefwerkLibrary set format (GPU-compressed .ctex):
  tiefwerk -> metal_plate_02 (worn metal plates, one repeat 2.0 m), ruintown -> old_wooden_floor_02 (dark planks, 2.03 m, graded).
Step 1 (without --collect): downloads Diffuse, nor_gl and arm at 2k into OUT/src/<id>/ (kept on a re-run) and writes albedo and normal
at 2048 px and orm at 1024 px as PNGs with VRAM-compressed import settings into REPO/game_table_sets_scratch/ (a scratch folder the project
imports; never committed). Then: `godot --headless --path REPO --import`. Step 2 (--collect): copies each imported .ctex to
OUT/pack/<sha256>.ctex, writes OUT/pack/game_table_sets.json ({theme: set entry}) and OUT/pack/UPLOAD.tsv (file, R2 folder, set/map,
source, licence, bytes). orm is Poly Haven's arm map as it is: R occlusion, G roughness, B metallic (the plates are metal).
A theme in GRADE gets its albedo graded before the import (baked into the set, no runtime tint). Needs Pillow and numpy."""
import glob
import hashlib
import json
import os
import shutil
import sys
import urllib.request

LICENCE = "CC0-1.0"
## theme -> (Poly Haven id, size of one texture repeat in metres). Real scale: a plate about 2 ft, a plank a few inches wide.
SETS = {"tiefwerk": ("metal_plate_02", 2.0), "ruintown": ("old_wooden_floor_02", 2.03)}
## theme -> (brightness, saturation kept), applied to the albedo in linear light: out = brightness * (Y + saturation * (rgb - Y)), Y its
## luminance. Darkens and desaturates a set the board's warm lamps would push to amber. Empty: every set as Poly Haven ships it.
GRADE = {"ruintown": (0.23, 0.60)}   # (maintainer pick 18.12., step C3 of three): a deep brown under the town's warm lamps, not amber
PX = 2048          # albedo and normal edge
ORM_PX = PX // 2   # the kits' orm maps are half the set's edge
API = "https://api.polyhaven.com/files/"
HEADERS = {"User-Agent": "game-table-sets/1.0"}
SCRATCH = "game_table_sets_scratch"
## Poly Haven file key -> our map name.
MAPS = (("Diffuse", "albedo"), ("nor_gl", "normal"), ("arm", "orm"))
IMPORT = """[remap]
importer="texture"
type="CompressedTexture2D"

[params]
compress/mode=2
compress/high_quality={hq}
compress/normal_map={normal}
mipmaps/generate=true
"""


def _get(url):
    return urllib.request.urlopen(urllib.request.Request(url, headers=HEADERS), timeout=120).read()


def fetch(out):
    for theme, (asset, _) in SETS.items():
        files = json.loads(_get(API + asset))
        for key, map_name in MAPS:
            path = os.path.join(out, "src", asset, map_name + ".jpg")
            if not os.path.exists(path):
                os.makedirs(os.path.dirname(path), exist_ok=True)
                with open(path + ".part", "wb") as f:
                    f.write(_get(files[key]["2k"]["jpg"]["url"]))
                os.replace(path + ".part", path)
            print("fetched", theme, asset, map_name, os.path.getsize(path), flush=True)


def import_settings(map_name):
    """The .import text of one map: high-quality BC7 for albedo and orm, BC5 (normal-map mode) for the normal."""
    return IMPORT.format(hq="false" if map_name == "normal" else "true", normal=int(map_name == "normal"))


def prepare(repo, out):
    from PIL import Image
    scratch = os.path.join(repo, SCRATCH)
    os.makedirs(scratch, exist_ok=True)
    open(os.path.join(scratch, ".gitignore"), "w").write("*\n")
    for asset, _ in SETS.values():
        for _, map_name in MAPS:
            px = ORM_PX if map_name == "orm" else PX
            image = Image.open(os.path.join(out, "src", asset, map_name + ".jpg")).convert("RGB").resize((px, px), Image.LANCZOS)
            if map_name == "albedo" and theme_of(asset) in GRADE:
                image = graded(image, *GRADE[theme_of(asset)])
            path = os.path.join(scratch, "%s_%s.png" % (asset, map_name))
            image.save(path)
            open(path + ".import", "w").write(import_settings(map_name))


def theme_of(asset):
    return next(theme for theme, (a, _) in SETS.items() if a == asset)


def graded(image, brightness, saturation):
    """`image` (sRGB) with brightness and saturation scaled in linear light around its luminance (Rec. 709 weights)."""
    import numpy as np
    from PIL import Image
    a = np.asarray(image, dtype=np.float64) / 255.0
    lin = np.where(a <= 0.04045, a / 12.92, ((a + 0.055) / 1.055) ** 2.4)
    y = (lin * np.array([0.2126, 0.7152, 0.0722])).sum(-1, keepdims=True)
    lin = np.clip(brightness * (y + saturation * (lin - y)), 0.0, 1.0)
    a = np.where(lin <= 0.0031308, lin * 12.92, 1.055 * lin ** (1 / 2.4) - 0.055)
    return Image.fromarray(np.round(a * 255.0).astype(np.uint8))


def mean_srgb(path):
    """The albedo's mean colour (averaged in linear light, written back as sRGB 0..1): the flat tone while the kit is not cached."""
    from PIL import Image
    lin = [v / 12.92 if v <= 0.04045 else ((v + 0.055) / 1.055) ** 2.4 for v in (i / 255 for i in range(256))]
    pixels = list(Image.open(path).convert("RGB").resize((256, 256)).getdata())
    out = []
    for c in range(3):
        m = sum(lin[p[c]] for p in pixels) / len(pixels)
        out.append(round(12.92 * m if m <= 0.0031308 else 1.055 * m ** (1 / 2.4) - 0.055, 4))
    return out


def set_entry(asset, real_m, mean, files, grade=None):
    """The manifest's set entry. tile_in = inches of board one repeat covers (the TiefwerkLibrary unit); grade = the albedo's
    [brightness, saturation] when GRADE changed it (a list: in a kit manifest a dictionary inside a set is one of its files)."""
    entry = {"tile_in": round(real_m / 0.0254, 2), "source": "polyhaven:" + asset, "license": LICENCE, "px": PX, "albedo_mean_srgb": mean}
    if grade is not None:
        entry["albedo_grade"] = [grade[0], grade[1]]
    entry.update(files)
    return entry


def collect(repo, out):
    pack = os.path.join(out, "pack")
    os.makedirs(pack, exist_ok=True)
    sets, rows = {}, []
    for theme, (asset, real_m) in SETS.items():
        files = {}
        for _, map_name in MAPS:
            found = sorted(glob.glob(os.path.join(repo, ".godot", "imported", "%s_%s.png-*.ctex" % (asset, map_name))))
            found = [f for f in found if ".s3tc." in f or ".bptc." in f] or found
            if not found:
                print("missing", asset, map_name)
                return 1
            data = open(found[0], "rb").read()
            sha = hashlib.sha256(data).hexdigest()
            shutil.copyfile(found[0], os.path.join(pack, sha + ".ctex"))
            files[map_name] = {"url": sha + ".ctex", "sha256": sha, "size": len(data)}
            rows.append("\t".join([sha + ".ctex", "terrain-source/" + theme, "game_table/" + map_name,
                                   "https://polyhaven.com/a/" + asset, LICENCE, str(len(data))]))
        sets[theme] = set_entry(asset, real_m, mean_srgb(os.path.join(repo, SCRATCH, "%s_albedo.png" % asset)), files, GRADE.get(theme))
    json.dump(sets, open(os.path.join(pack, "game_table_sets.json"), "w"), indent="\t")
    with open(os.path.join(pack, "UPLOAD.tsv"), "w") as f:
        f.write("file\tr2_folder\tset/map\tsource\tlicence\tbytes\n" + "\n".join(rows) + "\n")
    return 0


if __name__ == "__main__":
    args = [a for a in sys.argv[1:] if not a.startswith("--")]
    if len(args) != 2:
        print(__doc__, file=sys.stderr)
        sys.exit(2)
    if "--collect" in sys.argv:
        sys.exit(collect(args[0], args[1]))
    fetch(args[1])
    prepare(args[0], args[1])
