extends RefCounted
## The map editor's source model as plain JSON-ready data, shared by a map file and the game save:
## placed pieces (prefab key, pose, seed), free cells and free walls (role, taper direction).

const ROTATIONS := [0, 90, 180, 270]
const ROLES := ["full", "crumble_steep", "crumble_a", "crumble_b"]
const TERRAIN_SECTIONS := {
	"1.0": ["grid_cells"],
	"1.1": ["grid_cells"],
	"1.2": ["grid_cells"],
	"1.3": ["grid_cells"],
	"1.5": ["placed_pieces", "free_cells", "free_walls"],
	"1.6": ["placed_pieces", "free_cells", "free_walls"],
}


static func encode(placed_pieces: Array, free_cells: Dictionary, free_walls: Array) -> Dictionary:
	var pieces: Array = []
	for piece: Dictionary in placed_pieces:
		var origin: Vector2i = piece.get("origin", Vector2i.ZERO)
		pieces.append({
			"prefab_key": str(piece.get("prefab_key", "")),
			"origin_x": origin.x,
			"origin_y": origin.y,
			"rotation": int(piece.get("rotation", 0)),
			"flip": bool(piece.get("flip", false)),
			"seed": int(piece.get("seed", 0)),
		})
	var cells: Dictionary = {}
	for cell: Vector2i in free_cells:
		cells["%d,%d" % [cell.x, cell.y]] = int(free_cells[cell])
	var walls: Array = []
	for wall: Dictionary in free_walls:
		var edge: Vector2i = wall.get("edge_cell", Vector2i.ZERO)
		walls.append({
			"edge_cell_x": edge.x,
			"edge_cell_y": edge.y,
			"edge_side": int(wall.get("edge_side", 0)),
			"wall_key": str(wall.get("wall_key", "")),
			"length_inches": float(wall.get("length_inches", 3.0)),
			"sub_position": int(wall.get("sub_position", 0)),
			"role": str(wall.get("role", "full")),
			"taper_dir": int(wall.get("taper_dir", -1)),
		})
	return {"placed_pieces": pieces, "free_cells": cells, "free_walls": walls}


## Strictly decodes a source model; {} when the version is unknown, a section is missing, an entry is malformed
## or names a piece this build does not know.
static func decode(data: Variant) -> Dictionary:
	if not data is Dictionary:
		return {}
	var src: Dictionary = data
	var version: Variant = src.get("version")
	if not version is String or not TERRAIN_SECTIONS.has(str(version)):
		return {}
	for key: String in TERRAIN_SECTIONS[str(version)]:
		if not src.has(key):
			return {}
	var raw_pieces: Variant = src.get("placed_pieces", [])
	var raw_walls: Variant = src.get("free_walls", src.get("wall_segments", []))
	if not raw_pieces is Array or not raw_walls is Array:
		return {}
	var pieces: Array = []
	for raw: Variant in raw_pieces:
		var piece: Variant = _piece(raw, pieces.size() + 1)
		if piece == null:
			return {}
		pieces.append(piece)
	var walls: Array = []
	for raw: Variant in raw_walls:
		var wall: Variant = _wall(raw)
		if wall == null:
			return {}
		walls.append(wall)
	var cells_key: String = "free_cells" if str(version) in ["1.5", "1.6"] else "grid_cells"
	var cells: Variant = _cells(src[cells_key])
	if cells == null:
		return {}
	return {"pieces": pieces, "next_id": pieces.size() + 1, "free_cells": cells, "free_walls": walls}


static func _piece(raw: Variant, id: int) -> Variant:
	if not raw is Dictionary:
		return null
	var p: Dictionary = raw
	var key: Variant = p.get("prefab_key")
	var rot: Variant = p.get("rotation", 0)
	var flip: Variant = p.get("flip", false)
	var seed_value: Variant = p.get("seed", id)
	if not key is String or not TerrainPrefabs.has_prefab(str(key)) or not flip is bool:
		return null
	if not _is_num(p.get("origin_x"), true) or not _is_num(p.get("origin_y"), true) \
			or not _is_num(seed_value, true) or not _is_num(rot, true) \
			or not ROTATIONS.has(int(rot)):
		return null
	return {"id": id, "prefab_key": str(key),
		"origin": Vector2i(int(p["origin_x"]), int(p["origin_y"])),
		"rotation": int(rot), "flip": bool(flip), "seed": int(seed_value)}


static func _wall(raw: Variant) -> Variant:
	if not raw is Dictionary:
		return null
	var w: Dictionary = raw
	var side: Variant = w.get("edge_side")
	var length: Variant = w.get("length_inches", 3.0)
	var sub: Variant = w.get("sub_position", 0)
	var role: Variant = w.get("role", "full")
	var taper: Variant = w.get("taper_dir", -1)
	if not _is_num(w.get("edge_cell_x"), true) or not _is_num(w.get("edge_cell_y"), true) \
			or not _is_num(side, true) or int(side) < 0 or int(side) > 3 \
			or not _is_num(length, false) or float(length) <= 0.0:
		return null
	if not _is_num(sub, true) or int(sub) < 0 or not w.get("wall_key", "") is String \
			or not role is String or not ROLES.has(str(role)) \
			or not _is_num(taper, true) or int(taper) < -1 or int(taper) > 3:
		return null
	return {"edge_cell": Vector2i(int(w["edge_cell_x"]), int(w["edge_cell_y"])),
		"edge_side": int(side), "wall_key": str(w.get("wall_key", "")),
		"length_inches": float(length), "sub_position": int(sub),
		"role": str(role), "taper_dir": int(taper)}


static func _cells(raw: Variant) -> Variant:
	if not raw is Dictionary:
		return null
	var out := {}
	for key: Variant in raw:
		if not key is String:
			return null
		var parts: PackedStringArray = str(key).split(",")
		var value: Variant = raw[key]
		if parts.size() != 2 or not parts[0].is_valid_int() or not parts[1].is_valid_int() \
				or not _is_num(value, true) or int(value) < 0 or int(value) > 4:
			return null
		out[Vector2i(parts[0].to_int(), parts[1].to_int())] = int(value)
	return out


static func _is_num(value: Variant, integral: bool) -> bool:
	if value is int:
		return true
	if not value is float or not is_finite(float(value)):
		return false
	return not integral or float(value) == floor(float(value))
