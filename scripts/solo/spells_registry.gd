class_name SpellsRegistry
extends RefCounted
## Solo-AI wave 6 — the SYSTEM-SCOPED faction spell-list loader. Reads the committed, text-free
## spell maps (assets/solo/spells_mechanics_<system>.json, emitted by tools/spells_mechanics_export.py
## from the maintainer's local registry + Army Forge cache) and answers "which spells does faction F
## field in game system S, with which mechanical encoding?".
##
## HARD INVARIANT (the RulesRegistry contract, extended to spells): spell lists are ALWAYS resolved
## by (game_system, faction) — never by faction alone across systems. A faction's spell list DIVERGES
## between the full-scale and skirmish-scale games (measured: 77 of 82 books published for 2+ systems
## have parameter-divergent lists — same spell names, different target counts / hits / ranges), so a
## name-only or faction-only lookup would resolve the WRONG mechanics.
##
## Lists are BOOK-ORDERED: the official Solo & Co-Op v3.5.0 cast procedure indexes the printed spell
## list with a D3+X roll and cycles forward — the committed order IS rule data, never sort it.
##
## Every reader returns an empty fallback when the map (or faction) is absent, so factions without
## spell data simply keep the pre-wave-6 behaviour (casting stays fully manual).

const MAP_PATH_TEMPLATE: String = "res://assets/solo/spells_mechanics_%s.json"

## Per-system parsed map cache (system slug -> Dictionary; a failed load caches {} so a missing file
## is probed once, not per lookup).
static var _cache: Dictionary = {}

## Count of (system, faction) pairs that failed to resolve against a PRESENT
## map, and the pairs already warned about — the silence this counter replaces
## is what let three corpus generations record a game without magic. A missing
## MAP (no data at all) is not counted; a missing FACTION in a present map is a
## slug or data bug.
static var missing_faction_warnings: int = 0
static var _warned_missing: Dictionary = {}

## 3.6 army-list folder -> committed spell-map key for the nine renamed books
## (test/v36/dat_02_test.gd RENAMED, scripts/model_library.gd FOLDER_ALIASES):
## the daemon books lost their Wormhole/Rift prefix, the GF Saurian Starhost book
## gained a plural "s". A list keeps the folder it was built against, so an alias
## still names the SAME book in the SAME system — never a cross-system guess.
const FACTION_ALIASES: Dictionary = {
	"gf": {
		"wormhole_daemons_of_change": "daemons_of_change",
		"wormhole_daemons_of_lust": "daemons_of_lust",
		"wormhole_daemons_of_plague": "daemons_of_plague",
		"wormhole_daemons_of_war": "daemons_of_war",
		"saurian_starhost": "saurian_starhosts",
	},
	"aof": {
		"rift_daemons_of_change": "daemons_of_change",
		"rift_daemons_of_lust": "daemons_of_lust",
		"rift_daemons_of_plague": "daemons_of_plague",
		"rift_daemons_of_war": "daemons_of_war",
	},
	"gff": {
		"daemons_of_change": "wormhole_daemons_of_change",
		"daemons_of_lust": "wormhole_daemons_of_lust",
		"daemons_of_plague": "wormhole_daemons_of_plague",
		"daemons_of_war": "wormhole_daemons_of_war",
		"saurian_starhosts": "saurian_starhost",
	},
	"aofs": {
		"daemons_of_change": "rift_daemons_of_change",
		"daemons_of_lust": "rift_daemons_of_lust",
		"daemons_of_plague": "rift_daemons_of_plague",
		"daemons_of_war": "rift_daemons_of_war",
	},
	"aofr": {
		"daemons_of_change": "rift_daemons_of_change",
		"daemons_of_lust": "rift_daemons_of_lust",
		"daemons_of_plague": "rift_daemons_of_plague",
		"daemons_of_war": "rift_daemons_of_war",
	},
}


## The map key a list's faction folder names: its own key when present, else its
## 3.6 rename alias (same system, same book).
static func book_key(system: String, faction: String) -> String:
	return str((FACTION_ALIASES.get(system, {}) as Dictionary).get(faction, faction))


## The full spell map of a system ({} when the asset is missing — every reader falls back).
static func map_for(system: String) -> Dictionary:
	var s := RulesRegistry.normalize_system(system)
	if _cache.has(s):
		return _cache[s]
	var parsed: Dictionary = {}
	var path := MAP_PATH_TEMPLATE % s
	if FileAccess.file_exists(path):
		var f := FileAccess.open(path, FileAccess.READ)
		if f != null:
			var data: Variant = JSON.parse_string(f.get_as_text())
			if data is Dictionary:
				parsed = data
	_cache[s] = parsed
	return parsed


## Clear the cache (tests / a future hot-reload seam).
static func reset_cache() -> void:
	_cache = {}
	_warned_missing = {}
	missing_faction_warnings = 0


## A faction book's latest live later edition (`"next"`, its own `since_epoch`), or {} when the book's
## own `since_epoch` is not yet live — twin of `RulesRegistry._edition` and the core's `SpellBook::live`.
static func _live_book(fmap: Dictionary) -> Dictionary:
	if int(fmap.get("since_epoch", 0)) > AiActRecorder.rules_epoch:
		return {}
	var cur := fmap
	while cur.get("next") is Dictionary and int((cur["next"] as Dictionary).get("since_epoch", 0)) <= AiActRecorder.rules_epoch:
		cur = cur["next"]
	return cur


## THE lookup: the BOOK-ORDERED spell entries of (system, faction). [] when the map or faction is
## unknown (the caller's conservative fallback: no automated casting for that faction). A PRESENT map
## with no entry for `faction`, however, is loud: the key cannot resolve, and a caster of that faction
## is about to play without a spell book — count it and warn once per (system, faction).
static func spells_for(system: String, faction: String) -> Array:
	var m := map_for(system)
	if m.is_empty() or faction.is_empty():
		return []
	var s := RulesRegistry.normalize_system(system)
	var factions: Dictionary = m.get("factions", {})
	var key := book_key(s, faction)
	if not factions.has(key):
		var warn_key := "%s/%s" % [s, faction]
		if not _warned_missing.has(warn_key):
			_warned_missing[warn_key] = true
			missing_faction_warnings += 1
			push_warning(
					"SpellsRegistry: no spell book for faction '%s' in system '%s' — "
					% [faction, s]
					+ "a caster of this faction resolves ZERO spells. Check the "
					+ "list filename slug (system prefix?) and the spell map.")
		return []
	var fmap: Dictionary = _live_book(factions[key])
	return fmap.get("spells", [])


## spells_for() addressed by a live unit (system/faction read from its import properties — the same
## seams RulesRegistry uses, so spells and rules always resolve for the SAME system+faction).
static func spells_for_unit(unit: GameUnit) -> Array:
	return spells_for(RulesRegistry.system_of_unit(unit), RulesRegistry.faction_of_unit(unit))


## A spell's range in inches (`range_in`) for the spell range ring; 0 when the map, faction or spell is
## unknown or the spell has no range. Reads the map directly (not spells_for) so an ordinary miss does not
## count as a missing spell book.
static func range_in_for(system: String, faction: String, spell_name: String) -> int:
	var s := RulesRegistry.normalize_system(system)
	var fmap: Variant = map_for(s).get("factions", {}).get(book_key(s, faction), {})
	if not (fmap is Dictionary):
		return 0
	for sp in _live_book(fmap).get("spells", []):
		if sp is Dictionary and str(sp.get("name", "")) == spell_name:
			return maxi(0, int(sp.get("range_in", 0)))
	return 0


## One spell entry by name (for the human-side assist / tests); {} when unknown.
static func entry_for(system: String, faction: String, spell_name: String) -> Dictionary:
	for sp in spells_for(system, faction):
		if str((sp as Dictionary).get("name", "")) == spell_name:
			return sp
	return {}


## Common fields of a live spell record, before adding grant bookkeeping.
static func effect_fields(spell_name: String, effect: Dictionary) -> Dictionary:
	var modifier: Dictionary = effect.get("modifier", {})
	var grants := str(effect.get("grants_rule", ""))
	if modifier.is_empty() and grants.is_empty():
		return {}
	var out := {"spell": spell_name, "hit_mod": int(modifier.get("hit_mod", 0)),
		"def_mod": int(modifier.get("def_mod", 0)),
		"casting_mod": int(modifier.get("casting_mod", 0)),
		"morale_mod": int(modifier.get("morale_mod", 0)),
		"range_in": int(modifier.get("range_in", 0)),
		"advance_in": int(modifier.get("advance_in", 0)),
		"rush_in": int(modifier.get("rush_in", 0)),
		"grants_rule": grants, "scope": str(effect.get("scope", "")),
		"beneficiary": str(effect.get("beneficiary", "")), "duration": str(effect.get("duration", "round"))}
	if int(modifier.get("ap_mod", 0)) != 0:   # only the own-weapon AP once-record carries the key: older records compare unchanged
		out["ap_mod"] = int(modifier["ap_mod"])
	if bool(effect.get("model", false)):
		out["model"] = true
	return out
