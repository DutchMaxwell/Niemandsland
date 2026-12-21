extends GdUnitTestSuite
## A point on a seam touches the cells on BOTH sides. Check the returned positions
## independently of the placement algorithm, including the editor's padded grid.
const Editor = preload("res://scripts/map_layout.gd")
const CLICKS := [Vector2(-9, -7), Vector2(9, 7), Vector2(12, -6), Vector2(-12, 6)]


func _blocked(p: Vector2, table: Vector2, board: Dictionary, editor: Control) -> bool:
	var cell := (p + table / 2.0) / 3.0
	var pad := Vector2i((Vector2.ONE * editor._calculate_grid_dimensions().x - table / 3.0) / 2.0)
	for x in range(ceili(cell.x) - 1, floori(cell.x) + 1):
		for z in range(ceili(cell.y) - 1, floori(cell.y) + 1):
			if board.is_empty():
				if editor.grid_cells.get(Vector2i(x, z) + pad, 0) == 3:
					return true
			else:
				var i := z * int(board.tiers.nx) + x
				if board.tiers.level_in[i] > 0 or i in board.solid_cells or i in board.get("overhead_cells", []):
					return true
	return false


func test_ground_across_generated_boards(system: String, start: int, test_parameters := [
	["gff", 10001], ["aofs", 20001], ["gf", 30001], ["aof", 40001],
]) -> void:
	var core: Object = ClassDB.instantiate("NmlCore")
	var editor := Editor.new()
	editor.grid_container = Control.new()
	editor._terrain_system = system
	editor.deployment_type = Editor.DeploymentType.FRONT_LINE
	if editor.has_signal("objective_moved"):
		editor.connect("objective_moved", func(_line): pass)
	editor.table_size_feet = Vector2(GameSystem.default_board_feet(system))
	var n: int = editor._calculate_grid_dimensions().x
	var table: Vector2 = editor.table_size_feet * 12.0
	var style := DeploymentCatalog.get_style("front_line", table)
	var failures := {"automatic": 0, "fixed": 0, "editor": 0}
	var first := {}
	var seen := {}
	var key := start
	while seen.size() < 200 and key < start + 1000:
		seed(key)
		var board := {}
		var cells := []
		if system in ["gff", "aofs"]:
			var record := GeneratedBoard.resolve("tiefwerk" if system == "gff" else "ruined_town", key, core)
			key = record.seed
			board = GeneratedBoard.tiers(record)
		else:
			editor._generate_terrain_layout()
			editor._rebuild_derived()
			for c in editor.grid_cells:
				if editor.grid_cells[c]:
					cells.append([c.x, c.y, editor.grid_cells[c]])
		var digest: String = board.digest if board else JSON.stringify(cells).sha256_text()
		var board_seed := key
		key += 1
		if seen.has(digest):
			continue
		seen[digest] = true
		var stamp: Dictionary = core.objectives_generate(JSON.stringify({"seed": board_seed, "count": "d3+2",
			"style": style, "cells": cells, "n": n, "table_in": [table.x, table.y],
			"ai_slots": [1, 2], "rules_epoch": 190, "board": board}))
		var fixed: PackedVector2Array = core.mission_marker_positions("quarter_centres", 12.0,
			JSON.stringify(style), table.x, table.y, JSON.stringify(board.merged({"rules_epoch": 190, "grid": cells, "n": n})))
		editor.board_underlay = board
		editor.mission_objectives.clear()
		for click in CLICKS:
			editor._toggle_objective_at_position(click + Vector2.ONE * n * 1.5)
		var routes := {"automatic": [], "fixed": Array(fixed), "editor": []}
		for pos in stamp.positions:
			routes.automatic.append(Vector2(pos[0], pos[1]))
		for pos in editor.mission_objectives:
			routes.editor.append(pos - Vector2.ONE * n * 1.5)
		for route in routes:
			if routes[route].size() != (stamp.count_roll if route == "automatic" else 4):
				failures[route] += 1
			var previous: Array[Vector2] = []
			for p: Vector2 in routes[route]:
				var illegal := _blocked(p, table, board, editor)
				if route != "editor":
					# Front Line excludes the outer 12" strips, including the boundary.
					illegal = illegal or absf(p.y) >= table.y / 2.0 - 12.0
					for q in previous:
						illegal = illegal or p.distance_squared_to(q) <= 81.0
				previous.append(p)
				if illegal:
					failures[route] += 1
					if not first.has(route):
						first[route] = [board_seed, p]
	editor.grid_container.free()
	editor.free()
	assert_int(seen.size()).is_equal(200)
	assert_dict(failures).override_failure_message("%s 200 boards: %s first %s" % [system, failures, first]).is_equal(
		{"automatic": 0, "fixed": 0, "editor": 0})
