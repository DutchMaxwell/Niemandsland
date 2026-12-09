class_name MissionCatalog
extends RefCounted
## Missions wave M1 — the data catalog behind mission selection AND ladder
## rotation (one source, both consumers). Reads the committed catalog
## (assets/solo/missions.json); every reader falls back to the built-in
## DUEL entry when the file or the id is absent, so today's behaviour is
## byte-identical whenever data is missing — data refines, never breaks.
## M1 ships the model only; game/arena consumers arrive in later steps.

const CATALOG_PATH: String = "res://assets/solo/missions.json"

## Built-in fallback == today's one implicit mission, stated as data.
const DUEL: Dictionary = {
	"family": "face_off", "rounds": 4, "scoring": "end",
	"deployment": "front_line",
	"markers": {"count": "d3+2", "placement": "alternate",
		"min_gap_in": 9, "outside_zones_in": 9},
}

static var _cache: Dictionary = {}
static var _loaded := false


static func reset_cache() -> void:
	_cache = {}
	_loaded = false


static func _catalog() -> Dictionary:
	if not _loaded:
		_loaded = true
		var parsed: Variant = JSON.parse_string(
			FileAccess.get_file_as_string(CATALOG_PATH))
		if parsed is Dictionary and (parsed as Dictionary).get("missions") is Dictionary:
			_cache = (parsed as Dictionary)["missions"]
		else:
			push_warning("[MISSIONS] catalog missing/unparseable at %s — DUEL fallback only" % CATALOG_PATH)
			_cache = {}
	return _cache


static func mission_ids() -> Array:
	var ids: Array = _catalog().keys()
	ids.sort()
	return ids if not ids.is_empty() else ["duel"]


## Player-facing label for the mission picker — READS the catalog's own "name" field so a catalog
## edit renames the menu everywhere at once; working ids ("king_of_the_hill") are never shown.
## Falls back to a humanized id only for a mission predating the field.
static func display_name(id: String) -> String:
	var n := str(get_mission(id).get("name", ""))
	return n if not n.is_empty() else id.capitalize()


## The mission definition for `id`; unknown ids return DUEL (loudly), so a
## stale save or a typo'd env can never select a mission that does not exist.
static func get_mission(id: String) -> Dictionary:
	var c := _catalog()
	if c.has(id):
		return c[id]
	if id != "duel":
		push_warning("[MISSIONS] unknown mission id '%s' — falling back to duel" % id)
	return c.get("duel", DUEL)


## Player-facing VIP Escort text, English only (maintainer decision 01.12.: the game maintains
## English only, whatever the OS locale). `%s` / `%.0f` are filled by the caller.
const VIP_TEXT := {
	"pick": "Click the VIP's starting spot",
	"refused": "Click inside one of the shaded edge bands (6\")",
	"set": "Defender (%s) sets the VIP marker %.0f\" from its table edge",
}


static func vip_text(key: String) -> String:
	return str(VIP_TEXT.get(key, key))


## D14.4 (VIP Escort, GF/AoF v3.5.1 p.27/p.26: the defender sets up 1 marker within 6" of any table edge):
## the AI defender's start. It takes ITS OWN table edge (player 1 owns the z-negative side, player 2 the
## z-positive one) and puts the marker on the centre line 3" in from it. `deploy_edge` is that edge's z sign,
## the +-1 the winner, the eval and the walk measure the OPPOSITE edge from. A human defender chooses the
## edge himself once the maintainer has decided the input (REPORT_missionsd2.md); until then he gets this one.
static func vip_start(defender_slot: int, table_d_in: float = 48.0) -> Dictionary:
	var edge := -1 if defender_slot == 1 else 1
	return {"pos": Vector2(0.0, float(edge) * (table_d_in / 2.0 - 3.0)), "deploy_edge": edge}
