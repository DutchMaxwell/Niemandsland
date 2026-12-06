#!/usr/bin/env python3
"""Merge the ctex blocks from PATCHES_DIR/*.json into a model manifest (assets/model_manifest.json).

Each unit's legacy url/sha256/size are left UNTOUCHED — clients without CtexLoader resolve only
those — and a `ctex` block is added beside them. Deterministic (stable input ordering, 2-space
indent to match the manifest). Safety guard: aborts if any legacy url equals the stripped ctex mesh
(old clients would then fetch a texture-less GLB).

Usage:  python3 tools/merge_ctex_manifest.py MANIFEST PATCHES_DIR [--allow-missing]
"""
import glob
import json
import sys


def main(argv: list) -> int:
    positional = [arg for arg in argv[1:] if not arg.startswith("--")]
    if len(positional) != 2:
        print(__doc__, file=sys.stderr)
        return 2
    manifest_path, patches_dir = positional
    patches_glob = patches_dir + "/*.json"
    with open(manifest_path) as f:
        man = json.load(f)
    models = man["models"]
    patches: dict = {}
    for path in sorted(glob.glob(patches_glob)):
        with open(path) as f:
            for key, value in json.load(f).items():
                patches[key] = value
    added = 0
    missing: list = []
    unsafe: list = []
    allow_missing = "--allow-missing" in argv
    for key, entry in models.items():
        patch = patches.get(key)
        if patch is None or "ctex" not in patch:
            missing.append(key)
            continue
        ctex = patch["ctex"]
        if ctex.get("mesh", {}).get("sha256") == entry.get("sha256"):
            unsafe.append(key)   # legacy url must NEVER be the stripped ctex mesh
            continue
        entry["ctex"] = ctex     # legacy url/sha256/size stay exactly as they were
        added += 1
    if unsafe:
        print("ABORT — legacy url == ctex.mesh (would break old clients) for:", unsafe[:10])
        return 1
    missing_prefixes = sorted({key.split("/")[0] for key in missing})
    if missing_prefixes:
        if not allow_missing:
            print("ABORT — %d manifest entries (%d prefixes) have no ctex patch: %s" % (
                len(missing), len(missing_prefixes), ", ".join(missing_prefixes)))
            return 1
        print("WARNING — waiving missing ctex patches (--allow-missing) for prefixes: %s" % (
            ", ".join(missing_prefixes)))
    with open(manifest_path, "w") as fo:
        json.dump(man, fo, indent=2, ensure_ascii=False)
        fo.write("\n")
    print("merged ctex into %d/%d entries; %d without a patch" % (added, len(models), len(missing)))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
