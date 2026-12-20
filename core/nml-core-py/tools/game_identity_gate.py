#!/usr/bin/env python3
"""Same-seed game identity gate (aifix training-speed lane): every `g*/gen0_s*_d*.json` under dirA must match
dirB (canonical hash minus wall-clock/provenance fields). Exit 1 on any difference or when nothing is comparable.
`--strict` (after both directories): games are keyed by parent AND file name, and a game missing from either side, an extra
game or an empty side fails too; without it only the games both sides share are compared (the legacy call)."""
import glob, hashlib, json, os, sys
DROP = {"wall_seconds", "core_commit", "core_build", "wall"}
def digest(path):
    r = json.load(open(path))
    def clean(o):
        if isinstance(o, dict):
            return {k: clean(v) for k, v in o.items() if k not in DROP}
        if isinstance(o, list):
            return [clean(v) for v in o]
        return o
    return hashlib.sha256(json.dumps(clean(r), sort_keys=True, allow_nan=True).encode()).hexdigest()
def games(d, strict=False):
    def key(f):
        parent = os.path.basename(os.path.dirname(f))
        return parent + "/" + os.path.basename(f) if strict else parent
    return {key(f): digest(f) for f in glob.glob(os.path.join(d, "g*", "gen0_s*_d*.json"))}
def main(argv):
    strict = argv[3:] == ["--strict"]
    if argv[3:] and not strict:
        print(f"usage: {argv[0]} DIR_A DIR_B [--strict]", file=sys.stderr)
        return 2
    a, b = games(argv[1], strict), games(argv[2], strict)
    common = sorted(set(a) & set(b))
    bad = [g for g in common if a[g] != b[g]]
    missing, extra = sorted(set(a) - set(b)), sorted(set(b) - set(a))
    tail = f" missing_in_b={missing[:5]} extra_in_b={extra[:5]}" if strict else ""
    print(f"GAME_GATE games_a={len(a)} games_b={len(b)} compared={len(common)} different={len(bad)} {bad[:5]}{tail}")
    if strict and (missing or extra or not a or not b):
        return 1
    return 1 if bad or not common else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
