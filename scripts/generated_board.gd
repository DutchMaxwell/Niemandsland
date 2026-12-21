class_name GeneratedBoard
extends RefCounted
## A generated board as data (GEN-3): the record a table, a save and an MP peer share - `{id, theme, seed, version,
## digest}` - its share code and the silent re-roll of a seed the generator rejects (D-GEN8). Names no look class
## (tools/ci_path_classes.py): the drawn board is main's business, this file only asks `NmlCore.boardgen_tiers`.

## Offer id (assets/terrain_systems.json "generated_board") -> [code prefix, the core's theme id].
const THEMES := {"tiefwerk": ["TW", "deepworks"], "ruined_town": ["RT", "ruintown"]}
## How many times a rejected seed moves on to seed + 1 before the board is given up.
const REROLLS := 20


## The record of board `id` from `seed_value`: the first seed from it on whose board has no `problems` (at most
## REROLLS steps on), or {} for an unknown id or when every try is rejected. `version` is the generator version the
## board is made by (a board code's; -1 = the current one). `core` is for tests.
static func resolve(id: String, seed_value: int, core: Object = null, version: int = -1) -> Dictionary:
	if not THEMES.has(id):
		return {}
	if core == null:
		core = ClassDB.instantiate("NmlCore") as Object
	var theme: String = THEMES[id][1]
	for step in REROLLS + 1:
		var s := seed_value + step
		var t: Dictionary = _tiers_of(core, s, theme, version)
		if t.has("digest") and (t.get("problems", []) as Array).is_empty():
			return {"id": id, "theme": theme, "seed": s, "version": int(t["version"]), "digest": str(t["digest"])}
	return {}


## A fresh board of `id` from a random seed (31 bits, so a code stays short and every platform parses it).
static func random(id: String, core: Object = null) -> Dictionary:
	return resolve(id, randi() & 0x7fffffff, core)


## The share code of `record`: `<prefix>-<version>-<seed>`, e.g. "TW-1-1234"; "" for no record.
static func code(record: Dictionary) -> String:
	if not THEMES.has(str(record.get("id", ""))):
		return ""
	return "%s-%d-%d" % [THEMES[record["id"]][0], int(record["version"]), int(record["seed"])]


## The `{id, seed, version}` a code names, or `{"reason": ..}` when it is not one this build can lay. `version` is the
## build's GENERATOR_VERSION (-1 = ask the core); every version from 1 to it is laid as that version made it, a newer
## one is refused ("made by another version").
static func parse(text: String, version: int = -1) -> Dictionary:
	var parts := text.strip_edges().to_upper().split("-")
	if parts.size() != 3 or not parts[1].is_valid_int() or not parts[2].is_valid_int():
		return {"reason": "not a board code"}
	var id := ""
	for key in THEMES:
		if THEMES[key][0] == parts[0]:
			id = key
	if id.is_empty():
		return {"reason": "not a board code"}
	if version < 0:
		version = _core_version()
	if int(parts[1]) < 1 or int(parts[1]) > version:
		return {"reason": "made by another version of the game (board version %s, this game makes %d)" % [parts[1], version]}
	return {"id": id, "seed": int(parts[2]), "version": int(parts[1])}


## The padded editor grid in the core's placement format. The generated board
## has its own unpadded grid, so keep these separate even on a mixed table.
static func marker_grid(cells: Dictionary) -> Array:
	var grid := []
	for c: Vector2i in cells:
		if int(cells[c]) != 0:
			grid.append([c.x, c.y, int(cells[c])])
	return grid


## GEN-18: the plain board for the editor and placement, including carried layouts.
static func tiers(record: Dictionary) -> Dictionary:
	if record.is_empty():
		return {}
	var core := ClassDB.instantiate("NmlCore") as Object
	if bool(record.get("from_layout", false)):
		return core.call("boardgen_tiers_of", str(record.get("layout", "")), int(record.get("version", -1)))
	if not record.has("seed"):
		return {}
	return _tiers_of(core, int(record["seed"]), str(record["theme"]), int(record.get("version", -1)))


## The drawn layout of `record` (`boardgen_layout_*`): its carried layout JSON when `from_layout` (GEN-15), else its
## seed's board as the record's generator version made it (none named: the current version).
static func layout(record: Dictionary) -> Dictionary:
	var core := ClassDB.instantiate("NmlCore") as Object
	if bool(record.get("from_layout", false)):
		return core.call("boardgen_layout_of", str(record.get("layout", "")))
	if record.has("version"):
		return core.call("boardgen_layout_versioned", int(record["seed"]), str(record["theme"]), int(record["version"]))
	return core.call("boardgen_layout_themed", int(record["seed"]), str(record["theme"]))


## The core's tiers of `seed` / `theme` as generator `version` made them (-1 = the current version).
static func _tiers_of(core: Object, seed_value: int, theme: String, version: int) -> Dictionary:
	if version < 0:
		return core.call("boardgen_tiers", seed_value, theme)
	return core.call("boardgen_tiers_versioned", seed_value, theme, version)


static func _core_version() -> int:
	var t: Dictionary = (ClassDB.instantiate("NmlCore") as Object).call("boardgen_tiers", 0, "deepworks")
	return int(t.get("version", -1))


## GEN-11: "" when `record` is this build's board of its seed at its version (the same `digest`), else the reason,
## naming both board codes: a version this build does not make, or another board under the same code. A record without
## a digest (the dev door's board) is not checked. `core` is for tests.
static func verify(record: Dictionary, core: Object = null) -> String:
	if not record.has("digest"):
		return ""
	if core == null:
		core = ClassDB.instantiate("NmlCore") as Object
	var t: Dictionary = _tiers_of(core, int(record["seed"]), str(record["theme"]), int(record.get("version", -1)))
	var mine := record.duplicate()
	mine["version"] = int(t.get("version", -1))
	if int(record.get("version", -1)) != int(mine["version"]):
		return "This table was made with board version %d (%s); this build makes version %d (%s)." % [
			int(record.get("version", -1)), code(record), mine["version"], code(mine)]
	if str(t.get("digest", "")) != str(record["digest"]):
		return "The board %s does not match this build's board of the same code (digest %s, here %s)." % [
			code(record), str(record["digest"]), str(t.get("digest", ""))]
	return ""
