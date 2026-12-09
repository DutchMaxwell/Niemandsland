extends RefCounted
## Arena tool (not game code): the objective layout of an arena game, with the optional placement doctrine rung
## (NML-1140, "style"/"search"). The rulebook layout - count, roll-off for the first placer and every marker - comes
## from the rules core (`main.core_objectives_generate`, door `NmlCore.objectives_generate`). A doctrine rung replaces
## the marker CHOICE alone: count and first placer stay the rulebook stamp's, the cells come from
## `NmlCore.doctrine_place` (the same Rust `doctrine::place` the twin's pyo3 seam runs). A refusal keeps the rulebook
## markers and stamps "doctrine": "fallback" (no silent fallback: the gate reads it RED).


## The doctrine's per-army input: {unit_id: profile} in the `_unit_profile` schema the act header stamps.
static func army_profiles(units: Array) -> Dictionary:
	var out := {}
	for u in units:
		var gu := u as GameUnit
		out[str(gu.unit_id)] = BattleSim._unit_profile(gu)
	return out


## The stamp {mode, count_roll, first_placer, layout_seed, edge_margin_in, positions, placed_by, swept[, doctrine]}.
## `doctrine_mode` "" or "rulebook" = the core's rulebook stamp unchanged; `doctrine_armies` = [army_1, army_2] profiles.
static func layout(main: Object, layout_seed: int, mission: Dictionary, style: Dictionary, cells: Dictionary, n: int,
		table_w_in: float, table_d_in: float, doctrine_mode := "", doctrine_armies: Array = []) -> Dictionary:
	var core: Object = ClassDB.instantiate("NmlCore")
	var stamp: Dictionary = main.core_objectives_generate(core, layout_seed, mission, style, cells, n, table_w_in, table_d_in)
	if doctrine_mode == "" or doctrine_mode == "rulebook":
		return stamp
	var count := int(stamp["count_roll"])
	var terrain := {"cells": [], "sandbox": [], "walls": [],
		"cell_params": {"table_size_feet": [table_w_in / 12.0, table_d_in / 12.0],
			"grid_rotation_degrees": 0.0, "grid_size_inches": SchoolTerrain.CELL_IN,
			"inches_to_meters": SchoolTerrain.IN2M}}
	for k in cells:
		var c := k as Vector2i
		(terrain["cells"] as Array).append([c.x, c.y, int(cells[k])])
	var placed: Dictionary = core.doctrine_place(terrain, doctrine_mode, doctrine_armies, count, style, table_w_in, table_d_in)
	var pos: Array = placed.get("positions", [])
	if placed.is_empty() or pos.size() > count:
		printerr("[OBJECTIVES] doctrine_place refused rung '%s' for %d markers (%s) - the rulebook markers stay and the stamp says \"fallback\" (gate RED)" % [
			doctrine_mode, count, core.last_error()])
		stamp["doctrine"] = "fallback"
		return stamp
	var first := int(stamp["first_placer"])
	var placed_by: Array = []
	for i in range(pos.size()):
		placed_by.append(first if i % 2 == 0 else (3 - first))
	stamp["positions"] = pos
	stamp["placed_by"] = placed_by
	stamp["swept"] = int(placed.get("swept", 0))
	stamp["doctrine"] = doctrine_mode
	return stamp
