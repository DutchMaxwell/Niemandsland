class_name RulesRegistry
extends RefCounted
## Solo-AI wave 5 — the SYSTEM-SCOPED special-rules mechanics loader. Reads the committed, text-free
## mechanics maps (assets/solo/rules_mechanics_<system>.json, emitted by tools/rules_mechanics_export.py
## from the maintainer's local registry) and answers "which primitive automates rule R, with which
## parameter knobs, for THIS game system and faction?".
##
## HARD INVARIANT — lookups are ALWAYS keyed (game_system, faction, name) with a fallback to
## (game_system, "common", name), NEVER by name alone across systems: 154 of 383 cross-system rule
## names diverge (the skirmish-scale games rewrite Banner/Musician/auras/ranges), so the same name can
## mean different parameters in GF vs GFF vs AoF-Skirmish. The game system at runtime is the imported
## army's `gameSystem` field (carried into unit_properties["game_system"]). The TABLE's game system is chosen
## in the table setup (OPRArmyManager.table_system, GameSystem) and the one import door refuses a list of
## another system, so a unit's system and the table's cannot disagree.
##
## Every reader returns a caller-supplied fallback when the map (or the rule) is absent, so the
## wave-1..4 behaviour is byte-identical whenever data is missing — data refines, never breaks.

const SYSTEMS: Array = ["gf", "gff", "aof", "aofs", "aofr"]
const DEFAULT_SYSTEM: String = "gf"
const COMMON: String = "common"
const MAP_PATH_TEMPLATE: String = "res://assets/solo/rules_mechanics_%s.json"

## Per-system parsed map cache (system slug -> Dictionary; a failed load caches {} so a missing file
## is probed once, not per lookup).
static var _cache: Dictionary = {}

## F12 (analysis/SILENT_FAILURES_2026-09-13.md) — per-system load provenance: the sha256 of the
## file bytes that ANSWERED and whether it loaded at all. A missing or unparseable map answers
## every lookup with the fallback for the whole run in silence; this is the record that says so.
static var _state: Dictionary = {}

## TEST SEAM — system slug -> path, so a test can point the loader at a missing or unparseable
## file (res:// itself cannot be written in CI). Empty in production, always.
static var map_path_override: Dictionary = {}

## F12: the fold onto the default is a decision, not a given — counted per distinct input,
## with a one-line warning naming the input, never in silence.
static var _fold_counts: Dictionary = {}


## A known system slug, or DEFAULT_SYSTEM for anything unknown/empty (pre-import units, tests).
static func normalize_system(system: String) -> String:
	var s := system.strip_edges().to_lower()
	if SYSTEMS.has(s):
		return s
	_fold_counts[s] = int(_fold_counts.get(s, 0)) + 1
	if int(_fold_counts[s]) == 1:
		push_warning("RulesRegistry.normalize_system: unrecognised system \"%s\" folded to \"%s\""
			% [system, DEFAULT_SYSTEM])
	return DEFAULT_SYSTEM


## The full mechanics map of a system ({} when the asset is missing — every reader falls back).
static func map_for(system: String) -> Dictionary:
	var s := normalize_system(system)
	if _cache.has(s):
		return _cache[s]
	var parsed: Dictionary = {}
	var path: String = map_path_override.get(s, MAP_PATH_TEMPLATE % s)
	if FileAccess.file_exists(path):
		var f := FileAccess.open(path, FileAccess.READ)
		if f != null:
			var data: Variant = JSON.parse_string(f.get_as_text())
			if data is Dictionary:
				parsed = data
	_cache[s] = parsed
	# F12: record WHICH file answered and whether it loaded — see `_state`.
	_state[s] = {"sha256": FileAccess.get_sha256(path) if not parsed.is_empty() else "",
		"empty": parsed.is_empty()}
	return parsed


## Clear the cache (tests / a future hot-reload seam).
static func reset_cache() -> void:
	_cache = {}
	_state = {}


## F12 provenance of the map that answered for `system`: {"sha256": <hex or "">,
## "empty": <true when nothing loaded>}. Probes the map once if never read —
## the exact state a corpus header stamps so "played on the wrong rulebook"
## is askable of every recorded game.
static func registry_state(system: String) -> Dictionary:
	var s := normalize_system(system)
	if not _state.has(s):
		map_for(s)
	return _state.get(s, {"sha256": "", "empty": true})


## THE lookup: the mechanics entry for `rule_name` — the faction's own entry first, then the system's
## common (core) entry. {} when the rule is unknown to the map. `rule_name` is the base name (rating
## stripped: "Armor(4)" -> "Armor" — callers strip via base_rule_name).
##
## A 3.6 army-list folder that the committed map does not key (`wormhole_/rift_daemons_of_*`,
## `saurian_starhost`) falls back to its same-system alias from SpellsRegistry.FACTION_ALIASES —
## one shared table for both registries, never a cross-system guess. The table has no per-record
## epoch gate for registry lookups, so the alias answers on the table now.
static func lookup(system: String, faction: String, rule_name: String) -> Dictionary:
	var s := normalize_system(system)
	var m := map_for(s)
	if m.is_empty():
		return {}
	var factions: Dictionary = m.get("factions", {})
	var key := faction
	if not faction.is_empty() and faction != COMMON and not factions.has(faction):
		key = SpellsRegistry.book_key(s, faction)
	if not key.is_empty() and key != COMMON and factions.has(key):
		var fmap: Dictionary = factions[key]
		if fmap.has(rule_name) and _live(fmap[rule_name]):
			return _edition(fmap[rule_name])
	var common: Dictionary = m.get("common", {})
	var e: Dictionary = common.get(rule_name, {})
	return _edition(e) if _live(e) else {}


## An entry with `since_epoch` answers only from that rules epoch on (the recorder's, as the core's `Entry::since_epoch`).
static func _live(e: Dictionary) -> bool:
	return int(e.get("since_epoch", 0)) <= AiActRecorder.rules_epoch


## A live row's latest live later edition (`"next"`, its own `since_epoch`), else the row — twin of the core's `RulesMap::answer`.
static func _edition(e: Dictionary) -> Dictionary:
	var cur := e
	while cur.get("next") is Dictionary and _live(cur["next"]):
		cur = cur["next"]
	if cur == e or cur.has("rated") or not e.has("rated"):
		return cur
	var out := cur.duplicate()
	out["rated"] = e["rated"]   # a later edition carries no `rated` of its own (a rating is the rule's, not the edition's)
	return out


## Whether the map resolves `rule_name` to an automating primitive for (system, faction).
## NOTE: unautomated entries carry an explicit JSON `"primitive": null` — and str(null) is "<null>",
## not "" — so the check must type-test, or every unautomated rule counts as automated.
static func has_primitive(system: String, faction: String, rule_name: String) -> bool:
	var p: Variant = lookup(system, faction, rule_name).get("primitive")
	return p is String and not (p as String).is_empty()


## One parameter knob of a rule's mechanics entry; `fallback` when the map/rule/param is absent —
## the byte-identical seam: fallbacks are the wave-1..4 hardcoded constants.
static func param(system: String, faction: String, rule_name: String, key: String, fallback: Variant) -> Variant:
	var entry := lookup(system, faction, rule_name)
	if entry.is_empty():
		return fallback
	var params: Dictionary = entry.get("params", {})
	return params.get(key, fallback)


## param() addressed by a live unit (system/faction read from its import properties).
static func unit_param(unit: GameUnit, rule_name: String, key: String, fallback: Variant) -> Variant:
	return param(system_of_unit(unit), faction_of_unit(unit), rule_name, key, fallback)


## The DERIVED modeled-rule token list of a system (wave-5: data replaces main.gd's hardcoded
## SOLO_MODELED_RULES wherever the map is present). `fallback` when the map is missing.
static func modeled_tokens(system: String, fallback: Array = []) -> Array:
	var m := map_for(system)
	var tokens: Array = m.get("modeled", [])
	return tokens if not tokens.is_empty() else fallback


## The DERIVED decision-relevant token list (main.gd's SOLO_DECISION_RULES seam).
static func decision_tokens(system: String, fallback: Array = []) -> Array:
	var m := map_for(system)
	var tokens: Array = m.get("decision", [])
	return tokens if not tokens.is_empty() else fallback


## The game system a unit was imported for (unit_properties["game_system"], stamped by the army
## import from the list's gameSystem field); DEFAULT_SYSTEM when absent (manual/test units).
static func system_of_unit(unit: GameUnit) -> String:
	if unit == null:
		return DEFAULT_SYSTEM
	return normalize_system(str(unit.unit_properties.get("game_system", "")))


## Whether a unit was imported for a skirmish system (Grimdark Future: Firefight or Age of Fantasy: Skirmish), read
## from the raw `game_system` stamp: skirmish units keep their book's coherency chain and pick their own blast splits.
static func is_skirmish(unit: GameUnit) -> bool:
	return unit.unit_properties.get("game_system", "") in ["gff", "aofs"]


## The coherency chain (inches) of the unit's rules book at the live rules epoch (NmlCore.book_chain_in), never a
## twin here. A build without the core keeps the standard 9" chain.
static var _chain_core: Object = null


static func book_chain_in(unit: GameUnit) -> float:
	if _chain_core == null and ClassDB.class_exists("NmlCore"):
		_chain_core = ClassDB.instantiate("NmlCore")
	if _chain_core == null:
		return 9.0
	return float(_chain_core.call("book_chain_in", str(unit.unit_properties.get("game_system", "")), AiActRecorder.rules_epoch))


## The unit's faction slug (unit_properties["faction_folder"], the normalised army-book name — the
## same slugs the mechanics maps key their faction sections by). "" when unknown -> common-only lookup.
static func faction_of_unit(unit: GameUnit) -> String:
	if unit == null:
		return ""
	return str(unit.unit_properties.get("faction_folder", ""))


## Base rule name of a rule string: rating + whitespace stripped ("Armor(4)" -> "Armor").
static func base_rule_name(rule: String) -> String:
	return rule.strip_edges().get_slice("(", 0).strip_edges()


## Whether a unit carries `rule_name` AND the map resolves it for the unit's (system, faction) —
## the wave-5 gate for the new data-driven primitives: a rule fires only where its book actually
## fields it (system-scoped; no cross-system bleed). Falls back to the plain rule check when the
## map is absent (test/dev builds without assets).
static func unit_rule_active(unit: GameUnit, rule_name: String) -> bool:
	if unit == null or not unit.has_special_rule(rule_name):
		return false
	var m := map_for(system_of_unit(unit))
	if m.is_empty():
		return true
	return has_primitive(system_of_unit(unit), faction_of_unit(unit), rule_name)


## The numeric rating of a rule string ("Retaliate(3)" -> 3; `fallback` when unrated).
static func rule_rating(rule: String, fallback: int = 0) -> int:
	var s := rule.strip_edges()
	var open := s.find("(")
	if open < 0:
		return fallback
	var inner := s.substr(open + 1).trim_suffix(")").strip_edges()
	return int(inner) if inner.is_valid_int() else fallback


## Coverage wave (2026-07-23): the GENERIC ALIAS LAYER. Every effective rule of `unit` whose
## registry entry resolves to `primitive`, with its params and parsed rating — so family resolvers
## consume DATA aliases (Plaguebound → Regeneration ignore_target 6) instead of hardcoded names.
## Effective rules = direct special_rules + item-granted (item_grants); each name counts once.
## Returns [{name, params, rating}]. Empty when the unit or map is absent (callers keep their
## name-based fallbacks, so missing data never breaks wave-1..6 behaviour).
static func unit_rules_of_primitive(unit: GameUnit, primitive: String) -> Array:
	var out: Array = []
	if unit == null or primitive.is_empty():
		return out
	var system := system_of_unit(unit)
	var faction := faction_of_unit(unit)
	var seen := {}
	var raws: Array = []
	for r in unit.get_special_rules():
		raws.append(str(r) if r is String else str((r as Dictionary).get("name", "")))
	for granted_list in (unit.unit_properties.get("item_grants", {}) as Dictionary).values():
		for granted in granted_list:
			raws.append(str(granted))
	for raw in raws:
		var n := base_rule_name(str(raw))
		if n.is_empty() or seen.has(n):
			continue
		seen[n] = true
		var entry := lookup(system, faction, n)
		var p: Variant = entry.get("primitive")
		if p is String and str(p) == primitive:
			out.append({"name": n, "params": entry.get("params", {}), "rating": rule_rating(str(raw))})
	return out


## The BOOK entry name a unit carries for `primitive` (e.g. "Versatile Expert"), primitive when none.
static func primitive_book_name(unit: GameUnit, primitive: String) -> String:
	for e in unit_rules_of_primitive(unit, primitive):
		var n := str((e as Dictionary).get("name", ""))
		if not n.is_empty() and n != primitive:
			return n
	return primitive


## The best (largest numeric) value of one param across a unit's rules of `primitive` — the common
## "any rule of this family grants it" reader. `fallback` when none carries the family.
static func best_primitive_param(unit: GameUnit, primitive: String, key: String, fallback: Variant) -> Variant:
	var best: Variant = null
	for e in unit_rules_of_primitive(unit, primitive):
		var v: Variant = ((e as Dictionary).get("params", {}) as Dictionary).get(key)
		if v == null:
			continue
		if best == null or ((v is float or v is int) and float(v) > float(best)):
			best = v
	return best if best != null else fallback


## Whether an entry's params CLAIM its carrier belongs to the Ambush reserve family: an explicit
## counts_as (Infiltrate, Infiltrate Aura, Rapid Ambush, aofr Surprise Attack) or a family grant
## (gf/aof Surprise Attack → "grants": "Infiltrate"). The primitive stamp ALONE is not the claim —
## Ambush Beacon / Rapid Ambush / Ambush Re-Deployment also stamp the Ambush primitive and deploy
## NORMALLY, and a mechanics-only stamp (Ambushing Piercing Shot) must never stage a reserve.
static func params_claim_ambush(params: Dictionary) -> bool:
	if not str(params.get("counts_as", "")).is_empty():
		return true
	var grants := str(params.get("grants", ""))
	return grants == "Ambush" or grants == "Infiltrate"


## Sweep F row `Fortified Aura` (epoch 55): the aofs/gff aura entries
## ("Fortified Aura", "Guardian Boost Aura" — primitive `Fortified` with
## `aura_expand`, `max_picks`, `lost_if_bearer_killed`) must END the family's
## AP(-1) when the bearer is killed. The save seam consults this pure helper
## for both its reads — the exact-name "Fortified" branch and the
## Fortified-primitive alias walk — `source_rule` naming the rule whose
## benefit is at stake. Returns "" while the benefit is live (not
## aura-sourced, no aura entry in this book, or a living bearer), else the
## DEAD aura entry's name so the seam's rules-must-log line can say so.
## Aura-sourced = the import expansion's own provenance
## (`unit_properties["aura_granted"]`, the Reanimation-wave stamp): a rule
## the unit owns itself is never demoted. The bearer is any ALIVE chain
## member (the defender itself, or an attached hero) carrying the aura name.
## H-14: lives here (not in main.gd) so the one-core slice reads the very same truth the table's save seam logs from.
static func fortified_aura_dead_bearer(defender: GameUnit, source_rule: String) -> String:
	var aura_name := source_rule + " Aura"
	var entry := lookup(system_of_unit(defender),
		faction_of_unit(defender), aura_name)
	if str(entry.get("primitive", "")) != "Fortified":
		return ""
	var params: Dictionary = entry.get("params", {}) as Dictionary
	if not (bool(params.get("aura_expand", false)) and bool(params.get("lost_if_bearer_killed", false))):
		return ""
	if not (defender.unit_properties.get("aura_granted", []) as Array).has(source_rule):
		return ""
	if _has_exact_rule(defender, aura_name):
		return ""
	if defender.has_method("get_attached_heroes"):
		for h in defender.get_attached_heroes():
			var hero := h as GameUnit
			if hero != null and hero.get_alive_count() > 0 and _has_exact_rule(hero, aura_name):
				return ""
	return aura_name


## The unit's own rule list holds `rule` by EXACT name, rating stripped (`AiEv.has_exact_rule`'s reading; a prefix match would let "Fortified Growth" pass for "Fortified").
static func _has_exact_rule(unit: GameUnit, rule: String) -> bool:
	for r in unit.get_special_rules():
		if base_rule_name(str((r as Dictionary).get("name", "")) if r is Dictionary else str(r)) == rule:
			return true
	return false
