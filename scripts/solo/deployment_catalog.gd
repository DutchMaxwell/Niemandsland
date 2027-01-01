class_name DeploymentCatalog
extends RefCounted
## Missions wave M2a — the deployment-style catalog (the six standard
## Face-Off deployment zones, stated as data). Reads the committed catalog
## (assets/solo/deployments.json); every reader falls back to the built-in
## FRONT_LINE entry when the file or the id is absent, so today's behaviour
## is byte-identical whenever data is missing — data refines, never breaks.
## M2a ships the model only; game/arena consumers arrive in later steps.

const CATALOG_PATH: String = "res://assets/solo/deployments.json"
const IN2M := 0.0254   # catalog polygons are centered table inches; the table is metres
## The board the top-level `styles` map is stated for (the per-board entries live under `boards`).
const DEFAULT_BOARD_IN := Vector2(72, 48)

## Built-in fallback == today's one implicit deployment style, stated as data.
const FRONT_LINE: Dictionary = {
	"family": "standard",
	"zones": {
		"1": [[[-36, -24], [36, -24], [36, -12], [-36, -12]]],
		"2": [[[-36, 12], [36, 12], [36, 24], [-36, 24]]],
	},
}

static var _cache: Dictionary = {}
static var _boards: Dictionary = {}   # "48x48" -> {style id -> style}: the catalogue's per-board entries
static var _runtime: Dictionary = {}   # D14.4 styles registered at run time (valid on every board)
static var _loaded := false


static func reset_cache() -> void:
	_cache = {}
	_boards = {}
	_runtime = {}
	_loaded = false


static func _catalog() -> Dictionary:
	if not _loaded:
		_loaded = true
		var parsed: Variant = JSON.parse_string(
			FileAccess.get_file_as_string(CATALOG_PATH))
		if parsed is Dictionary and (parsed as Dictionary).get("styles") is Dictionary:
			_cache = (parsed as Dictionary)["styles"]
			var boards: Variant = (parsed as Dictionary).get("boards")
			_boards = boards if boards is Dictionary else {}
		else:
			push_warning("[DEPLOYMENTS] catalog missing/unparseable at %s — FRONT_LINE fallback only" % CATALOG_PATH)
			_cache = {}
	return _cache


## D14.4: a style that only exists at run time (VIP Escort's disc around the marker, whose centre is
## chosen at the table). Registered into the cache, so every consumer that asks `get_style(id)` finds it;
## `reset_cache()` forgets it.
static func register_style(id: String, style: Dictionary) -> void:
	_catalog()[id] = style
	_runtime[id] = style


## Catalogue board key in whole inches ("48x48"): the key deployment.rs `board_size_key` builds.
static func board_key(board_in: Vector2) -> String:
	return "%dx%d" % [roundi(board_in.x), roundi(board_in.y)]


## The styles DEFINED for a board, by the lookup deployment.rs `catalog_zones_for_board` does: `boards[key]`, and for
## 72 x 48 the top-level `styles`; plus the styles registered at run time. {} = none defined for this board.
static func styles_for_board(board_in: Vector2 = DEFAULT_BOARD_IN) -> Dictionary:
	_catalog()
	var key := board_key(board_in)
	var out: Dictionary = _cache.duplicate() if key == board_key(DEFAULT_BOARD_IN) else {}
	var per_board: Variant = _boards.get(key)
	if per_board is Dictionary:
		out.merge(per_board as Dictionary, true)
	out.merge(_runtime, true)
	return out


## A role-agnostic disc zone (both player keys, like the D4a styles) around `centre_in` (table inches).
static func disc_style(centre_in: Vector2, r_in: float) -> Dictionary:
	var zone := [{"disc": {"c": [centre_in.x, centre_in.y], "r_in": r_in}}]
	return {"name": "Disc around the marker", "family": "attack_defend", "zones": {"1": zone, "2": zone.duplicate(true)}}


## What the table offers on a board: its defined styles; a board the catalogue does not describe at all (a custom
## size) keeps today's behaviour, the top-level styles, instead of losing every style.
static func _offered(board_in: Vector2) -> Dictionary:
	var defined := styles_for_board(board_in)
	return defined if not defined.is_empty() else _catalog()


static func style_ids(board_in: Vector2 = DEFAULT_BOARD_IN) -> Array:
	var ids: Array = _offered(board_in).keys()
	ids.sort()
	return ids if not ids.is_empty() else ["front_line"]


## The deployment style for `id` on a board (default 72 x 48 = today's table); an id the board does not define
## returns that board's front_line (loudly), so a stale save or a typo'd env can never select a style that does
## not exist - and a 48 x 48 table never gets a 72 x 48 polygon.
static func get_style(id: String, board_in: Vector2 = DEFAULT_BOARD_IN) -> Dictionary:
	var c := _offered(board_in)
	if c.has(id):
		return c[id]
	if id != "front_line":
		push_warning("[DEPLOYMENTS] style id '%s' is not defined for board %s — falling back to front_line" % [id, board_key(board_in)])
	return c.get("front_line", FRONT_LINE)


## Front Line on an edge pair: `axis` "z" is the catalogue's long-edge style; "x" is the short-edge strip built
## from the board (12" deep from the left/right edge, the board's full depth long; AoFS Advanced 3.6.1 p.6).
static func front_line_style_for_axis(axis: String, board_in: Vector2 = DEFAULT_BOARD_IN) -> Dictionary:
	if axis != "x":
		return get_style("front_line", board_in)
	var w := board_in.x
	var d := board_in.y
	var depth := 12.0
	return {"family": "standard", "zones": {
		"1": [[[-w / 2.0, -d / 2.0], [-w / 2.0 + depth, -d / 2.0], [-w / 2.0 + depth, d / 2.0], [-w / 2.0, d / 2.0]]],
		"2": [[[w / 2.0 - depth, -d / 2.0], [w / 2.0, -d / 2.0], [w / 2.0, d / 2.0], [w / 2.0 - depth, d / 2.0]]]},
	}


## A player-drawn deployment zone (Custom Zones: its corners in world metres, the table's centre at the origin) as the
## AI's deployment reads a catalog zone: `rect`, its bounding box in world XZ metres (what the placer scans), and `shapes`,
## the one polygon in centred table inches, rounded to whole inches (what the rules core judges a base against). {} for
## fewer than three corners.
static func drawn_zone(corners_m: Array) -> Dictionary:
	if corners_m.size() < 3:
		return {}
	var poly: Array = []
	var lo := Vector2(INF, INF)
	var hi := Vector2(-INF, -INF)
	for c: Vector3 in corners_m:
		# Whole inches, rounded: the core reads a polygon's corners as whole inches (it cuts the fraction), and a corner
		# snapped to the editor's 3" grid comes back from metres a hair short (8.9999998"), which a cut moves a full inch.
		poly.append([roundf(c.x / 0.0254), roundf(c.z / 0.0254)])
		lo = Vector2(minf(lo.x, c.x), minf(lo.y, c.z))
		hi = Vector2(maxf(hi.x, c.x), maxf(hi.y, c.z))
	return {"rect": Rect2(lo, hi - lo), "shapes": [poly]}


## The player-drawn zone of `slot` on the table `overlay` (a TerrainOverlay) as `drawn_zone` gives it, {} unless the table
## shows Custom Zones: the zone drawn in that slot's colour, the other player's once the colours are swapped at the side
## pick (`TerrainOverlay._zone_color`).
static func drawn_zone_of(overlay: Node, slot: int) -> Dictionary:
	if overlay == null or int(overlay.get("current_deployment_type")) != 2:   # TerrainOverlay.DeploymentType.CUSTOM
		return {}
	var key: int = 3 - slot if bool(overlay.get("deployment_colors_flipped")) else slot
	return drawn_zone(overlay.get("custom_zone_player1") if key == 1 else overlay.get("custom_zone_player2"))


## One player's zone elements (polygons and/or disc objects in table inches) for the rules core;
## `id` may be a catalog id String or an already-resolved style Dictionary (e.g. terrain_overlay.style_zones()).
static func zone_shapes(id: Variant, player: int, board_in: Vector2 = DEFAULT_BOARD_IN) -> Array:
	var style: Dictionary = id if id is Dictionary else get_style(str(id), board_in)
	var polys: Variant = (style.get("zones", {}) as Dictionary).get(str(player))
	return polys if polys is Array else []


## `player`'s zone as polygons in centered table inches, a disc approximated by `segments` points —
## what the overlay draws (the exact disc test is the rules core's, `SoloController.point_in_deploy_zone`).
static func zone_polygons(style: Dictionary, player: int, segments: int = 48) -> Array:
	var out: Array = []
	var polys: Variant = (style.get("zones", {}) as Dictionary).get(str(player))
	if not (polys is Array):
		return out
	for poly in polys:
		var pts := PackedVector2Array()
		if poly is Dictionary:
			var d: Dictionary = (poly as Dictionary).get("disc", {})
			var c: Array = d.get("c", [0, 0])
			for i in segments:
				var a := TAU * float(i) / float(segments)
				pts.append(Vector2(c[0], c[1]) + Vector2(cos(a), sin(a)) * float(d.get("r_in", 0.0)))
		else:
			for xz in poly:
				pts.append(Vector2(xz[0], xz[1]))
		out.append(pts)
	return out
