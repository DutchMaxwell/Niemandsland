#!/usr/bin/env python3
"""Export DERIVED, text-free faction SPELL mechanics maps for the solo AI.

The special-rules maps in assets/solo/rules_mechanics_*.json are hand-maintained in the repo;
this helper only regenerates the spell maps for the Caster(X) subsystem. It reads
the maintainer's LOCAL rules registry (for the (system, faction, book_uid)
inventory) plus the registry sync tool's on-disk Army Forge cache (the fetched
army-book JSONs, which carry each faction's spell list per game system) and
emits one committed spell map per game system:

    assets/solo/spells_mechanics_<system>.json

The maps carry ONLY our own mechanic encoding — spell NAMES, thresholds,
numeric target/range parameters, weapon-rule tokens ("AP(1)", "Blast(3)") and
the primitive that automates each spell. **No official spell text is ever
copied into the output** (the effect prose is OPR's IP and stays local); a
hygiene guard below refuses to write otherwise.

SYSTEM SCOPING (the same HARD invariant as the rules maps): a faction's spell
list can DIVERGE between game systems — measured on the current cache, 77 of
82 books published for 2+ systems have parameter-divergent spell lists (same
names, different target counts / hits / ranges). Only the per-system effect
TEXT carries that divergence (the API's structured `generation` block is a
shared template), so this generator parses each system's own text through a
strict grammar at GENERATION time; anything the grammar cannot fully parse is
emitted as status "unmodeled" (name + threshold only — the AI then never
pretends to automate it).

Usage:
    python3 tools/spells_mechanics_export.py                 # default paths
    python3 tools/spells_mechanics_export.py --registry PATH --cache PATH
    python3 tools/spells_mechanics_export.py --armyforge DIR # DIR/<system>/<slug>__<uid>.json
    python3 tools/spells_mechanics_export.py --check         # verify outputs
"""

from __future__ import annotations

import argparse
import glob
import json
import os
import re
import sys

SYSTEMS = ["gf", "gff", "aof", "aofs", "aofr"]

# ---------------------------------------------------------------------------
# The strict effect-text grammar. Every OPR faction spell (1356 across the five
# systems at the time of writing) opens with a "Pick ..." assignment clause;
# the effect clause then falls into one of a small set of shapes. The grammar
# is deliberately narrow: a spell that does not match COMPLETELY becomes
# "unmodeled" (conservative fallback), never a guess.
# ---------------------------------------------------------------------------

ASSIGN_RE = re.compile(
    r'^Pick\s+(one|up to two|up to three|up to four|up to six)\s+(friendly|enemy)\s+'
    r'(unit|units|model|models)\s+within\s+(\d+)[”"]', re.IGNORECASE)

DAMAGE_RE = re.compile(r'\btakes?\s+(\d+)\s+hits?\b(?:\s+with\s+([^.]+?))?(?:\s+each)?(?:\.|$)')

# 3.6 books may say a grant or range bonus applies "on its/their weapons"; the
# qualifier is dropped so the rule NAME stays the bare name the EV layer knows.
ON_WEAPONS = r'(?:\s+on\s+(?:its|their)\s+weapons)?'

# "which gets/get <Rule Name> (on its weapons)? (in melee|when shooting|when
# attacking|when charging)? (against)? once (next time the effect would apply)"
GRANT_RE = re.compile(
    r'\bwhich\s+(?:friendly\s+units\s+)?gets?\s+'
    r'([A-Z][A-Za-z0-9\'’ &-]*?)' + ON_WEAPONS +
    r'(?:\s+(in melee|when shooting|when attacking|when charging))?'
    r'(?:\s+against)?\s+once\b')

# The roll name is case-insensitive: 3.6 capitalises Defense / Morale Test.
MODIFIER_RE = re.compile(
    r'\bwhich\s+(?:friendly\s+units\s+)?gets?\s+'
    r'([+-]\d+)\s+to\s+((?i:hit|defense|morale test|casting))\s+rolls\b'
    r'(?:\s+(in melee|when shooting|when attacking|when charging))?'
    r'(?:\s+against)?\s+once\b')

RANGE_MOD_RE = re.compile(
    r'\bwhich\s+(?:friendly\s+units\s+)?gets?\s+([+-]\d+)[”"]\s+range' + ON_WEAPONS +
    r'\s+when\s+shooting\b')

# Ruling D-SPELL-LOS: a spell needs line of sight only when its own text says so.
LOS_RE = re.compile(r'\bin\s+line\s+of\s+sight\b', re.IGNORECASE)

SPEED_MOD_RE = re.compile(
    r'\bwhich\s+moves?\s+([+-]\d+)[”"]\s+when\s+using\s+Advance\s+actions\s+'
    r'and\s+([+-]\d+)[”"]\s+when\s+using\s+Rush/Charge\s+actions\b')

COUNTS = {"one": 1, "up to two": 2, "up to three": 3, "up to four": 4, "up to six": 6}
SCOPES = {"in melee": "melee", "when shooting": "shooting",
          "when attacking": "attacking", "when charging": "charging"}
MOD_KEYS = {"hit": "hit_mod", "defense": "def_mod",
            "morale test": "morale_mod", "casting": "casting_mod"}

# Weapon-rule token: "AP(1)", "Blast(3)", "Deadly(3)", "Bane", "Shred", ... —
# names + optional numeric rating only (our own token vocabulary; the rules
# maps commit the same category of names).
WEAPON_RULE_RE = re.compile(r"^[A-Z][A-Za-z'’ -]{0,30}(\(\+?\d+\))?$")

# Grant names the solo EV layer can actually value: each one names an ATTACK-side
# profile facet that AiEv.profile_ev ALREADY reads, so the granted rule is worth
# exactly what the same facet is worth on a weapon carrying it natively. No new
# valuation model — see scripts/solo/ai_spell.gd GRANT_FACETS, which MUST list the
# same names (a name here that is missing there exports a mechanic worth a flat 0).
#
# Deliberately NOT here (each would need a valuation this chain does not have):
#   defensive grants (Evasive, Melee Evasion, Regeneration, Stealth, Fortified,
#     Resistance, Fearless, Shielded, ...) — a buff is valued as the delta on the
#     BEARER'S OWN attack; survivability has no channel in that model;
#   "<X> Boost" upgrade rules (Primal Boost, Devout Boost, Changebound Boost, ...)
#     — they only fire when the bearer already has the base rule, and their facets
#     (surge_attack_low, surge_low) are read solely by the dice path in main.gd;
#     rules 3.6 names this family "Enhanced <X>";
#   action-economy rules (Quick Shot, Rapid Rush, Teleport, Flying, Steadfast)
#     — positioning / morale value, no term in profile_ev.
EV_GRANT_BASES = ("Bane", "Shred", "Furious", "Relentless", "Rending", "Surge", "Indirect")


def ev_grant(name: str) -> bool:
    """True when a granted rule NAME maps to a profile facet the EV chain reads.
    Accepts the data's scope suffixes ("Bane when Shooting", "Indirect when
    Shooting"). "<X> Boost" (upgrade) and "<X> Aura" (grants to OTHERS) are
    different effects than their base name suggests and never qualify."""
    n = name.strip()
    if not n or n.endswith(" Boost") or n.startswith("Enhanced ") or n.endswith(" Aura"):
        return False
    return any(n == b or n.startswith(b + " in ") or n.startswith(b + " when ")
               for b in EV_GRANT_BASES)

# --- hygiene ---------------------------------------------------------------

ALLOWED_SPELL_KEYS = {"name", "threshold", "range_in", "needs_los", "target", "effect", "mechanic", "status"}
ALLOWED_TARGET_KEYS = {"side", "count", "kind"}
ALLOWED_EFFECT_KEYS = {"kind", "hits", "weapon_rules", "grants_rule", "scope",
                       "duration", "modifier", "beneficiary"}
ALLOWED_MODIFIER_KEYS = {"hit_mod", "def_mod", "morale_mod", "casting_mod",
                         "advance_in", "rush_in", "range_in"}
ALLOWED_MECHANIC_KEYS = {"primitive", "params"}
FORBIDDEN_SOURCE_KEYS = {"official_effect", "effect_text", "description", "citation",
                         "text", "note", "reason", "effectSkirmish", "_license", "_note"}
MAX_NAME = 40          # spell / rule NAMES (not prose)
MAX_PARAM_STRING = 24  # short slugs only


def default_registry_path() -> str:
    # The registry is a private local checkout (it holds OPR text), so there is no public default path.
    return os.environ.get("RULES_REGISTRY", "")


def default_cache_path(registry: str) -> str:
    # The rules_registry_sync.py fetch cache sits next to the registry.
    return os.path.normpath(os.path.join(registry, os.pardir, "tools", ".rules_cache"))


def load_json(path: str):
    with open(path, "r", encoding="utf-8") as f:
        return json.load(f)


def parse_weapon_rules(clause: str) -> list | None:
    """'AP(1) and Destructive' / 'AP(2), Bane and Shred' -> token list, or
    None when any fragment is not a clean weapon-rule token."""
    out = []
    for frag in re.split(r",\s*|\s+and\s+", clause.strip()):
        frag = frag.strip().rstrip(".")
        if not frag:
            continue
        if not WEAPON_RULE_RE.match(frag):
            return None
        out.append(frag)
    return out


def spell_duration_is_once(text: str) -> bool:
    """Mirror core/nml-core/src/spell.rs::spell_duration for non-empty text:
    'next time' without 'until the end of' means single-use ('once')."""
    lower = text.lower()
    return "until the end of" not in lower and "next time" in lower


def classify(text: str) -> dict | None:
    """Parse ONE spell effect text through the strict grammar. Returns
    {range_in, target{side,count,kind}, effect{...}} or None (unmodeled)."""
    m = ASSIGN_RE.match(text.strip())
    if not m:
        return None
    count = COUNTS[m.group(1).lower()]
    side = m.group(2).lower()
    kind_word = m.group(3).lower().rstrip("s")
    range_in = int(m.group(4))
    target = {"side": side, "count": count, "kind": kind_word}
    rest = text[m.end():]

    dm = DAMAGE_RE.search(rest)
    if dm:
        rules: list = []
        if dm.group(2):
            parsed = parse_weapon_rules(dm.group(2))
            if parsed is None:
                return None  # a facet we cannot tokenise -> unmodeled
            rules = parsed
        effect = {"kind": "damage", "hits": int(dm.group(1)), "weapon_rules": rules}
        return {"range_in": range_in, "target": target, "effect": effect}

    mm = MODIFIER_RE.search(rest)
    if mm:
        modifier = {MOD_KEYS[mm.group(2).lower()]: int(mm.group(1))}
        effect = {"kind": ("buff" if side == "friendly" else "debuff"),
                  "modifier": modifier, "duration": "once"}
        if mm.group(3):
            effect["scope"] = SCOPES[mm.group(3)]
        if side == "enemy":
            # "friendly units get +1 ... against" = our attackers benefit;
            # plain "which gets -1 ..." = the enemy itself is degraded.
            effect["beneficiary"] = "attackers" if "friendly units" in mm.group(0) else "target"
        return {"range_in": range_in, "target": target, "effect": effect}

    rm = RANGE_MOD_RE.search(rest)
    if rm:
        effect = {"kind": ("buff" if side == "friendly" else "debuff"),
                  "modifier": {"range_in": int(rm.group(1))},
                  "scope": "shooting", "duration": "once"}
        if side == "enemy":
            effect["beneficiary"] = "attackers"
        return {"range_in": range_in, "target": target, "effect": effect}

    sm = SPEED_MOD_RE.search(rest)
    if sm:
        effect = {"kind": ("buff" if side == "friendly" else "debuff"),
                  "modifier": {"advance_in": int(sm.group(1)), "rush_in": int(sm.group(2))},
                  "duration": "once"}
        return {"range_in": range_in, "target": target, "effect": effect}

    gm = GRANT_RE.search(rest)
    if gm:
        rule_name = gm.group(1).strip()
        if len(rule_name) > MAX_NAME:
            return None
        effect = {"kind": ("buff" if side == "friendly" else "debuff"),
                  "grants_rule": rule_name, "duration": "once"}
        if gm.group(2):
            effect["scope"] = SCOPES[gm.group(2)]
        if side == "enemy":
            effect["beneficiary"] = "attackers"
        return {"range_in": range_in, "target": target, "effect": effect}

    # The assignment clause parsed but the effect clause matched no shape
    # (terrain state, forced morale, ...): the AI can still cast it LEGALLY
    # (side/count/range are known) and announce it — the effect stays manual.
    effect = {"kind": "utility"}
    if spell_duration_is_once(text):
        effect["duration"] = "once"
    return {"range_in": range_in, "target": target, "effect": effect}


def mechanic_for(effect: dict) -> dict | None:
    """Our automating primitive for a parsed effect (None -> the spell is data
    the AI can SEE but not value/resolve -> unmodeled)."""
    if effect["kind"] == "damage":
        return {"primitive": "spell_damage_ev",
                "params": {"hits": effect["hits"]}}
    modifier = effect.get("modifier")
    if modifier:
        # casting/morale/range/speed modifiers carry no EV in wave 5 — they
        # stay "modeled" only where the EV chain can price them (hit/def).
        if "hit_mod" in modifier or "def_mod" in modifier:
            return {"primitive": "spell_modifier_delta", "params": dict(modifier)}
        return None
    grant = effect.get("grants_rule", "")
    if ev_grant(grant):
        return {"primitive": "spell_modifier_delta",
                "params": {"grants_rule": grant}}
    return None


def spell_entry(sp: dict) -> dict:
    """One text-free spell entry. Status ladder:
      modeled   — the mechanics fully price/resolve it (damage; hit/def
                  modifiers; the EV-visible rule grants),
      castable  — target side/count/range parsed, so the AI can cast it
                  LEGALLY per the official procedure and announce it, but the
                  effect is applied manually (EV contribution 0),
      unmodeled — the grammar could not even parse the assignment clause; the
                  AI never selects it."""
    name = str(sp.get("name", "")).strip()
    entry = {"name": name, "threshold": int(sp.get("threshold", 0))}
    text = str(sp.get("effect", ""))
    parsed = classify(text)
    if parsed is None:
        entry["status"] = "unmodeled"
        return entry
    entry["range_in"] = parsed["range_in"]
    if LOS_RE.search(text):  # only when true: texts without the clause export byte-identical
        entry["needs_los"] = True
    entry["target"] = parsed["target"]
    entry["effect"] = parsed["effect"]
    mech = mechanic_for(parsed["effect"])
    if mech is None:
        entry["status"] = "castable"
    else:
        entry["mechanic"] = mech
        entry["status"] = "modeled"
    return entry


# --- hygiene guard ----------------------------------------------------------

def _check_string(context: str, value: str, limit: int) -> None:
    if len(value) > limit or ". " in value or value.endswith("."):
        raise SystemExit("HYGIENE: %s looks like prose: %r" % (context, value))


def hygiene_check(system_map: dict) -> None:
    """Refuse to emit anything that smells like copied spell text."""
    for faction, fmap in system_map["factions"].items():
        editions, cur = [], fmap
        while isinstance(cur, dict):
            if set(cur) - {"book_uid", "book_version", "spells", "next", "since_epoch"}:
                raise SystemExit("HYGIENE: faction %s has forbidden keys" % faction)
            editions.append(cur)
            cur = cur.get("next")
        for sp in (s for ed in editions for s in ed["spells"]):
            ctx = "%s/%s" % (faction, sp.get("name", "?"))
            extra = set(sp.keys()) - ALLOWED_SPELL_KEYS
            if extra:
                raise SystemExit("HYGIENE: spell %s has forbidden keys %s" % (ctx, sorted(extra)))
            _check_string(ctx + ".name", str(sp.get("name", "")), MAX_NAME)
            if set((sp.get("target") or {}).keys()) - ALLOWED_TARGET_KEYS:
                raise SystemExit("HYGIENE: %s target keys" % ctx)
            effect = sp.get("effect") or {}
            if set(effect.keys()) - ALLOWED_EFFECT_KEYS:
                raise SystemExit("HYGIENE: %s effect keys %s" % (ctx, sorted(set(effect.keys()) - ALLOWED_EFFECT_KEYS)))
            if set((effect.get("modifier") or {}).keys()) - ALLOWED_MODIFIER_KEYS:
                raise SystemExit("HYGIENE: %s modifier keys" % ctx)
            for wr in effect.get("weapon_rules", []):
                if not WEAPON_RULE_RE.match(str(wr)):
                    raise SystemExit("HYGIENE: %s weapon rule %r" % (ctx, wr))
            _check_string(ctx + ".grants_rule", str(effect.get("grants_rule", "")), MAX_NAME)
            for key in ("kind", "scope", "duration", "beneficiary"):
                _check_string(ctx + "." + key, str(effect.get(key, "")), MAX_PARAM_STRING)
            mech = sp.get("mechanic")
            if mech is not None:
                if set(mech.keys()) - ALLOWED_MECHANIC_KEYS:
                    raise SystemExit("HYGIENE: %s mechanic keys" % ctx)
                for k, v in (mech.get("params") or {}).items():
                    if isinstance(v, str):
                        _check_string("%s.params.%s" % (ctx, k), v, MAX_NAME)
    blob = json.dumps(system_map, ensure_ascii=False)
    for needle in FORBIDDEN_SOURCE_KEYS:
        if '"%s"' % needle in blob:
            raise SystemExit("HYGIENE: forbidden key %r leaked into the output" % needle)


# --- per-system build --------------------------------------------------------

def build_system_map(registry: str, cache: str, system: str,
                     armyforge: str | None = None) -> tuple[dict, dict]:
    # --armyforge: DIR/<system>/<slug>__<uid>.json are the army books themselves
    # ("_" files are shared data); each is read as its own registry record.
    sys_dir = os.path.join(armyforge or registry, system)
    faction_files = sorted(
        f for f in glob.glob(os.path.join(sys_dir, "*.json"))
        if not os.path.basename(f).startswith("_" if armyforge else "core_"))
    if not faction_files:
        raise SystemExit("registry incomplete for system %r under %s" % (system, sys_dir))

    factions: dict = {}
    stats = {"factions": 0, "spells": 0, "modeled": 0, "castable": 0, "unmodeled": 0, "missing_books": 0}
    for ff in faction_files:
        reg = load_json(ff)
        if armyforge:
            reg = {"faction": os.path.basename(ff).split("__")[0], "book_uid": reg.get("uid", ""),
                   "book_version": reg.get("versionString", ""), "spells": reg.get("spells")}
        slug = reg.get("faction", os.path.splitext(os.path.basename(ff))[0])
        uid = str(reg.get("book_uid", ""))
        gs_id = int(reg.get("game_system_id", 0))
        cache_file = os.path.join(cache, "book-%s-gs%d.json" % (uid, gs_id))
        if not armyforge and (not uid or not os.path.exists(cache_file)):
            stats["missing_books"] += 1
            continue
        book = reg if armyforge else load_json(cache_file)
        spells = book.get("spells") or []
        if not spells:
            continue
        entries = []
        for sp in spells:  # BOOK ORDER — the official D3+X index cycles this list
            entry = spell_entry(sp)
            entries.append(entry)
            stats["spells"] += 1
            stats[entry["status"]] += 1
        factions[slug] = {"book_uid": uid,
                          "book_version": str(reg.get("book_version", "")),
                          "spells": entries}
        stats["factions"] += 1

    system_map = {
        "_meta": {
            "system": system,
            "generator": "tools/spells_mechanics_export.py",
            "contract": "spells resolve by (system, faction); lists are BOOK-ORDERED (the official solo D3+X pick indexes them); never share lists across systems",
            "content": "derived mechanics only - spell names, thresholds and our own numeric target/effect encoding; no spell texts",
        },
        "factions": dict(sorted(factions.items())),
    }
    hygiene_check(system_map)
    return system_map, stats


def merge_books_next_epoch(existing_path: str, books_dir: str, system: str,
                           since_epoch: int) -> tuple[dict, dict]:
    """Attach a pending-epoch edition ('next', gated by since_epoch) from local book JSONs."""
    system_map = load_json(existing_path)
    factions = system_map["factions"]
    book_files = sorted(f for f in glob.glob(os.path.join(books_dir, "*.json"))
                        if not os.path.basename(f).startswith("_"))
    if not book_files:
        raise SystemExit("no book JSONs under %s" % books_dir)
    stats = {"factions": 0, "spells": 0, "modeled": 0, "castable": 0, "unmodeled": 0, "missing_books": 0}
    for bf in book_files:
        book = load_json(bf)
        if not book.get("spells"):
            continue
        entries = [spell_entry(sp) for sp in book["spells"]]
        for e in entries:
            stats["spells"] += 1
            stats[e["status"]] += 1
        s = re.sub(r"[^a-z0-9]+", "_", str(book.get("name", "")).lower()).strip("_")
        slug = next((c for c in (s, "rift_" + s, "wormhole_" + s) if c in factions), s)
        nxt = {"since_epoch": int(since_epoch), "book_uid": str(book.get("uid", "")),
               "book_version": str(book.get("versionString", "")), "spells": entries}
        if slug in factions:
            factions[slug]["next"] = nxt
        else:
            factions[slug] = nxt
        stats["factions"] += 1
    system_map["factions"] = dict(sorted(factions.items()))
    hygiene_check(system_map)
    return system_map, stats


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--registry", default=default_registry_path(),
                        help="path to the local rules registry (default: $RULES_REGISTRY)")
    parser.add_argument("--cache", default=None,
                        help="path to the registry sync tool's army-book fetch cache "
                             "(default: <registry>/../tools/.rules_cache)")
    parser.add_argument("--out", default=os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "assets", "solo"),
                        help="output directory (default: <repo>/assets/solo)")
    parser.add_argument("--check", action="store_true",
                        help="verify the committed maps match the sources (no writes)")
    parser.add_argument("--armyforge", default=None, metavar="DIR",
                        help="read Army Forge book JSONs from DIR/<system>/*.json instead of "
                             "--registry + --cache")
    parser.add_argument("--books", action="append", default=[], metavar="SYSTEM=DIR",
                        help="merge local book JSONs for SYSTEM as a pending 'next' edition")
    parser.add_argument("--next-epoch", type=int, default=0, help="pending epoch for --books")
    args = parser.parse_args()
    cache = args.cache or default_cache_path(args.registry)

    if args.books:
        targets = [tuple(spec.split("=", 1)) for spec in args.books]
        if args.next_epoch <= 0 or any(len(t) != 2 or t[0] not in SYSTEMS or not os.path.isdir(t[1]) for t in targets):
            print("invalid --books / --next-epoch")
            return 2
    elif args.armyforge:
        if not os.path.isdir(args.armyforge):
            print("army forge directory not found: %s" % args.armyforge)
            return 2
    elif not os.path.isdir(args.registry):
        print("registry not found: %r (pass --registry PATH or set RULES_REGISTRY;"
              " this generator needs the maintainer's local registry)" % args.registry)
        return 2
    elif not os.path.isdir(cache):
        print("army-book cache not found: %s (run the registry sync tool first)" % cache)
        return 2

    os.makedirs(args.out, exist_ok=True)
    stale = []
    for system, bdir in (targets if args.books else [(s, None) for s in SYSTEMS]):
        out_path = os.path.join(args.out, "spells_mechanics_%s.json" % system)
        system_map, stats = (merge_books_next_epoch(out_path, bdir, system, args.next_epoch)
                             if bdir is not None else build_system_map(args.registry, cache, system, args.armyforge))
        payload = json.dumps(system_map, indent=1, ensure_ascii=False, sort_keys=False) + "\n"
        if args.check:
            current = ""
            if os.path.exists(out_path):
                with open(out_path, "r", encoding="utf-8") as f:
                    current = f.read()
            if current != payload:
                stale.append(out_path)
            continue
        with open(out_path, "w", encoding="utf-8") as f:
            f.write(payload)
        print("%s: factions=%d spells=%d modeled=%d castable=%d unmodeled=%d missing_books=%d -> %s" % (
            system, stats["factions"], stats["spells"], stats["modeled"], stats["castable"],
            stats["unmodeled"], stats["missing_books"], os.path.relpath(out_path)))

    if args.check:
        if stale:
            print("STALE spell maps (re-run tools/spells_mechanics_export.py):")
            for p in stale:
                print("  " + p)
            return 1
        print("spell maps are current")
    return 0


if __name__ == "__main__":
    sys.exit(main())
