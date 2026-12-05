#!/usr/bin/env python3
"""venue_kit_sets.py REPO OUT SOURCES [--collect]: the venue kit's texture sets as GPU-compressed .ctex, the TiefwerkLibrary set format
(openspec/changes/small-tables-in-venues, task 3.1). Step 1 (without --collect): writes each set of OUT/sets/<id>/ (venue_kit_fetch.py) as
albedo / normal / orm PNGs at the set's px, with VRAM-compressed import settings, into REPO/venue_sets_scratch/ (a scratch folder the
project imports; never committed). Then: `godot --headless --path REPO --import`. Step 2 (--collect): copies each imported .ctex to
OUT/pack/<sha256>.ctex, writes OUT/pack/venues_sets.json (the "sets" block: tile_in, source, license, px, albedo_mean, albedo / normal / orm) and
appends the files to OUT/pack/UPLOAD.tsv. orm = R occlusion (none: white), G roughness, B metallic (none: black), at half the set's px. Needs Pillow."""
import glob
import hashlib
import json
import os
import shutil
import sys

IMPORT = """[remap]
importer="texture"
type="CompressedTexture2D"

[params]
compress/mode=2
compress/high_quality={hq}
compress/normal_map={normal}
mipmaps/generate=true
"""


def prepare(repo, out, sources):
    from PIL import Image
    scratch = os.path.join(repo, "venue_sets_scratch")
    os.makedirs(scratch, exist_ok=True)
    open(os.path.join(scratch, ".gitignore"), "w").write("*\n")
    for name, spec in sources["sets"].items():
        src, px = os.path.join(out, "sets", name), spec["px"]
        rough = Image.open(os.path.join(src, "roughness.jpg")).convert("L").resize((px, px), Image.LANCZOS)
        maps = {"albedo": Image.open(os.path.join(src, "albedo.jpg")).convert("RGB").resize((px, px), Image.LANCZOS),
                "normal": Image.open(os.path.join(src, "normal.jpg")).convert("RGB").resize((px, px), Image.LANCZOS),
                "orm": Image.merge("RGB", (Image.new("L", (px, px), 255), rough, Image.new("L", (px, px), 0))).resize((px // 2, px // 2), Image.LANCZOS)}
        for map_name, image in maps.items():
            path = os.path.join(scratch, "%s_%s.png" % (name, map_name))
            image.save(path)
            open(path + ".import", "w").write(IMPORT.format(hq="true" if map_name != "normal" else "false", normal=int(map_name == "normal")))


def albedo_mean(path):
    """The mean linear luminance of an albedo map: the venue shader's gain keeps a surface's tone its mean colour."""
    from PIL import Image
    lin = [v / 12.92 if v <= 0.04045 else ((v + 0.055) / 1.055) ** 2.4 for v in (i / 255 for i in range(256))]   # sRGB byte -> linear
    pixels = list(Image.open(path).convert("RGB").resize((256, 256)).getdata())
    return round(sum(0.2126 * lin[r] + 0.7152 * lin[g] + 0.0722 * lin[b] for r, g, b in pixels) / len(pixels), 4)


def collect(repo, out, sources):
    pack = os.path.join(out, "pack")
    sets, rows = {}, []
    for name, spec in sources["sets"].items():
        entry = {"tile_in": round(spec["real_m"] / 0.0254, 2), "source": "polyhaven:" + name, "license": sources["licence"], "px": spec["px"]}
        entry["albedo_mean"] = albedo_mean(os.path.join(out, "sets", name, "albedo.jpg"))
        for map_name in ("albedo", "normal", "orm"):
            found = sorted(glob.glob(os.path.join(repo, ".godot", "imported", "%s_%s.png-*.ctex" % (name, map_name))))
            found = [f for f in found if ".s3tc." in f or ".bptc." in f] or found
            if not found:
                print("missing", name, map_name)
                return 1
            data = open(found[0], "rb").read()
            sha = hashlib.sha256(data).hexdigest()
            shutil.copyfile(found[0], os.path.join(pack, sha + ".ctex"))
            entry[map_name] = {"url": sha + ".ctex", "sha256": sha, "size": len(data)}
            rows.append("%s.ctex\t%s/%s\thttps://polyhaven.com/a/%s\t%s\t%d" % (sha, name, map_name, name, sources["licence"], len(data)))
        sets[name] = entry
    json.dump(sets, open(os.path.join(pack, "venues_sets.json"), "w"), indent="\t")
    with open(os.path.join(pack, "UPLOAD.tsv"), "a") as f:
        f.write("\n".join(rows) + "\n")
    return 0


if __name__ == "__main__":
    args = [a for a in sys.argv[1:] if not a.startswith("--")]
    sources = json.load(open(args[2]))
    sys.exit(collect(args[0], args[1], sources) if "--collect" in sys.argv else prepare(args[0], args[1], sources) or 0)
