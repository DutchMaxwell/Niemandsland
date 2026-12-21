extends GdUnitTestSuite

const TABLE := Vector2(48, 48)
var core: Object = ClassDB.instantiate("NmlCore")
var style := DeploymentCatalog.get_style("front_line", TABLE)


func test_crane_above_the_old_solid_correction() -> void:
	var board := GeneratedBoard.tiers(GeneratedBoard.resolve("tiefwerk", 10003, core))
	assert_bool(100 in board.overhead_cells and 155 in board.overhead_cells).is_true()
	board["rules_epoch"] = 189
	var old: Dictionary = core.mission_marker_layout("quarter_centres", 12, JSON.stringify(style), 48, 48, JSON.stringify(board))
	assert_vector(old.positions[0]).is_equal(Vector2(-10.5, -4.5))
	assert_int(old.log.size()).is_zero()
	board.rules_epoch = 190
	var now: Dictionary = core.mission_marker_layout("quarter_centres", 12, JSON.stringify(style), 48, 48, JSON.stringify(board))
	assert_bool(now.positions[0] != old.positions[0]).is_true()
	assert_vector(now.positions[3]).is_equal(-now.positions[0])
	var snap: Dictionary = core.objective_snap(JSON.stringify({"board": board, "style": style}), Vector2(-10, -5), TABLE, true)
	assert_int(snap.log.size()).is_equal(2)
	assert_str(snap.log[0]).contains("overhead terrain")
	assert_vector(snap.positions[1]).is_equal(-snap.positions[0])


func test_editor_ground_cover_seam_and_pair_spacing() -> void:
	var query := {"n": 16, "cells": [[8, 8, 2]]}
	var area: Dictionary = core.objective_snap(JSON.stringify(query), Vector2.ONE, TABLE, false)
	assert_vector(area.positions[0]).is_equal(Vector2.ONE)
	assert_int(area.log.size()).is_zero()
	query.cells = [[8, 8, 3]]
	var seam: Dictionary = core.objective_snap(JSON.stringify(query), Vector2(0, 1), TABLE, false)
	assert_vector(seam.positions[0]).is_equal(Vector2(-1, 1))
	assert_str(seam.log[0]).contains("Objective #1 moved 1.00\"")
	query["placed"] = [[-10, 1]]
	var pair: Dictionary = core.objective_snap(JSON.stringify(query), Vector2.ONE, TABLE, true)
	assert_vector(pair.positions[1]).is_equal(-pair.positions[0])
	for p: Vector2 in pair.positions:
		assert_float(p.distance_to(Vector2(-10, 1))).is_greater(9.0)
		assert_float(p.distance_to(-p)).is_greater(9.0)


func test_ai_draw_unchanged_before_190_and_one_line_per_move() -> void:
	var q := {"seed": 123, "count": 3, "style": style, "n": 16, "cells": [], "rules_epoch": 189,
		"table_in": [48, 48], "ai_slots": [1, 2]}
	var old: Dictionary = core.objectives_generate(JSON.stringify(q))
	var p: Array = old.positions[0]
	var levels := []
	levels.resize(256)
	levels.fill(0)
	levels[floori((p[1] + 24) / 3.0) * 16 + floori((p[0] + 24) / 3.0)] = 6
	q["board"] = {"tiers": {"nx": 16, "nz": 16, "level_in": levels, "cell_in": 3}}
	assert_dict(core.objectives_generate(JSON.stringify(q))).is_equal(old)
	q.rules_epoch = 190
	var now: Dictionary = core.objectives_generate(JSON.stringify(q))
	assert_bool(now.positions[0] != p).is_true()
	assert_array(Array(now.placed_by)).is_equal(Array(old.placed_by))
	assert_int(now.log.size()).is_equal(3)
	assert_str(now.log[0]).contains("Objective #1 moved")
	assert_str(now.log[0]).contains("raised terrain")


func test_quarter_before_distance_then_expand_if_completely_blocked() -> void:
	var grid := []
	for x in 8:
		for z in range(4, 8):
			if x != 0 or z != 4:
				grid.append([x, z, 3])
	var q := {"grid": grid, "n": 16, "rules_epoch": 190}
	for full in [false, true]:
		if full:
			grid.append([0, 4, 3])
		var r: Dictionary = core.mission_marker_layout("quarter_centres", 12, JSON.stringify(style), 48, 48, JSON.stringify(q))
		assert_int(r.positions.size()).is_equal(4)
		assert_int(r.log.size()).is_equal(1)
		var p: Vector2 = r.positions[0]
		if full:
			assert_bool(p.x > 0 or p.y > 0).is_true()
			assert_float(absf(p.y)).is_less(12.0)
			for i in range(1, 4):
				assert_float(p.distance_to(r.positions[i])).is_greater(9.0)
		else:
			assert_vector(p).is_equal(Vector2(-22, -10))


func test_reported_table_editor_moves_only_the_two_buried_markers() -> void:
	var editor := preload("res://scripts/map_layout.gd").new()
	editor.grid_container = Control.new()
	editor.table_size_feet = TABLE / 12.0
	editor.deployment_type = editor.DeploymentType.FRONT_LINE
	editor.board_underlay = GeneratedBoard.tiers(GeneratedBoard.resolve("tiefwerk", 1821634436, core, 3))
	var centre := Vector2.ONE * editor._calculate_grid_dimensions().x * 1.5
	var lines := []
	editor.objective_moved.connect(func(line): lines.append(line))
	for p in [Vector2(-9, -7), Vector2(9, 7), Vector2(12, -6), Vector2(-12, 6)]:
		editor._toggle_objective_at_position(centre + p)
	assert_int(lines.size()).is_equal(2)
	assert_str(lines[0]).contains("Objective #1 moved 2.24\"")
	assert_str(lines[1]).contains("Objective #2 moved 2.24\"")
	var result := []
	for p in editor.mission_objectives:
		result.append(p - centre)
	assert_array(result).is_equal([Vector2(-10, -5), Vector2(10, 5), Vector2(12, -6), Vector2(-12, 6)])
	editor.grid_container.free()
	editor.free()
