#!/usr/bin/env python3
"""venue_kit_fetch.py SOURCES OUT: download the venue kit's CC0 sources from Poly Haven (openspec/changes/small-tables-in-venues, task 3.1).
SOURCES is tools/boardgen/venue_kit_sources.json. Models: the glTF at 1k (2k when max_px > 1024) with its buffers and textures into
OUT/models/<id>/; sets: albedo, normal (GL) and roughness as JPEG at 1k or 2k (the set's px) into OUT/sets/<id>/. Already present files
are kept, so a re-run only fetches what is missing. Writes OUT/fetched.json last: per asset its source URL, licence, author and bytes.
Then `venue_kit_pack.gd` packs the models into GLBs."""
import json
import os
import sys
import urllib.request

API = "https://api.polyhaven.com/files/"
HEADERS = {"User-Agent": "venue-kit-fetch/1.0"}


def _get(url):
    return urllib.request.urlopen(urllib.request.Request(url, headers=HEADERS), timeout=120).read()


def _save(url, path):
    if not os.path.exists(path):
        os.makedirs(os.path.dirname(path), exist_ok=True)
        with open(path + ".part", "wb") as f:
            f.write(_get(url))
        os.replace(path + ".part", path)
    return os.path.getsize(path)


def main(argv):
    sources = json.load(open(argv[1]))
    out = argv[2]
    record = {}
    for name, spec in sources["models"].items():
        files = json.loads(_get(API + name))
        res = "2k" if spec.get("max_px", 1024) > 1024 else "1k"
        gltf = files["gltf"][res]["gltf"]
        base = os.path.join(out, "models", name)
        size = _save(gltf["url"], os.path.join(base, name + ".gltf"))
        for rel, inc in gltf.get("include", {}).items():
            size += _save(inc["url"], os.path.join(base, rel))
        record[name] = {"kind": "model", "source": "https://polyhaven.com/a/" + name, "licence": sources["licence"], "author": spec.get("author", ""), "bytes": size}
        print("model", name, size, flush=True)
    for name, spec in sources["sets"].items():
        files = json.loads(_get(API + name))
        res = "2k" if spec.get("px", 1024) > 1024 else "1k"
        size = 0
        for key, map_name in (("Diffuse", "albedo"), ("nor_gl", "normal"), ("Rough", "roughness")):
            size += _save(files[key][res]["jpg"]["url"], os.path.join(out, "sets", name, map_name + ".jpg"))
        record[name] = {"kind": "set", "source": "https://polyhaven.com/a/" + name, "licence": sources["licence"], "bytes": size}
        print("set", name, size, flush=True)
    json.dump(record, open(os.path.join(out, "fetched.json"), "w"), indent=1)
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
