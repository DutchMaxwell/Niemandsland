extends GdUnitTestSuite
## Core door proof for `MovementRangeController._grounded_in_terrain` -> `NmlCore.grounded_in_terrain`
## (`terrain::majority_in_terrain_within`, shared with `sim::grounded_speed_bonus_in`): first-model input,
## strict-majority ties, actual vs fallback radii, proximity inches, invalid/absent/empty board untraced
## false, exact band_trace written once, and script-sampler vs painted TerrainOverlay boundary parity.

const MovementScript := preload("res://scripts/movement_range_controller.gd")


func _grounded_props(base_mm: int = 32) -> Dictionary:
	return {
		"game_system": "aof",
		"faction_folder": "volcanic_dwarves",
		"special_rules": ["Grounded Speed"],
		"base_size_round": base_mm,
	}


func test_grounded_speed_door_handles_ties_first_model_and_proximity_boundary() -> void:
	# Terrain starts at x >= 0.05 m; 32 mm base radius (0.016) + 1" (0.0254) = 0.0414 m.
	var sampler := func(p: Vector3) -> int:
		return TerrainRules.TerrainType.RUINS if p.x >= 0.05 else TerrainRules.TerrainType.NONE
	var just_in := Vector3(0.009, 0.0, 0.0)   # 0.009 + 0.0414 = 0.0504 >= 0.05
	var just_out := Vector3(0.008, 0.0, 0.0)  # 0.008 + 0.0414 = 0.0494 < 0.05

	# First-model input right on both sides of the 1" boundary.
	var p_in := _grounded_props()
	p_in["activation_board"] = {"positions": [just_in], "terrain_at": sampler}
	var b_in := MovementScript.move_bands_for_props(p_in)
	assert_int(int(b_in["advance"])).is_equal(8)
	assert_int(int(b_in["rush"])).is_equal(16)
	assert_str(str(p_in["activation_board"].get("band_trace", ""))) \
		.is_equal("Grounded Speed: within 1\" of terrain -> +2\"/+4\"")

	var p_out := _grounded_props()
	p_out["activation_board"] = {"positions": [just_out], "terrain_at": sampler}
	var b_out := MovementScript.move_bands_for_props(p_out)
	assert_int(int(b_out["advance"])).is_equal(6)
	assert_int(int(b_out["rush"])).is_equal(12)
	assert_str(str(p_out["activation_board"].get("band_trace", ""))) \
		.is_equal("Grounded Speed: in the open -> no bonus")

	# Strict majority: 1 of 2 and 2 of 4 ties stay printed; 2 of 2 and 3 of 4 trigger bonus.
	for tc in [
		[[just_in, just_out], 6, 12],
		[[just_in, just_in], 8, 16],
		[[just_in, just_in, just_out, just_out], 6, 12],
		[[just_in, just_in, just_in, just_out], 8, 16],
	]:
		var pr := _grounded_props()
		pr["activation_board"] = {"positions": tc[0], "terrain_at": sampler}
		var b := MovementScript.move_bands_for_props(pr)
		assert_int(int(b["advance"])).is_equal(int(tc[1]))
		assert_int(int(b["rush"])).is_equal(int(tc[2]))


func test_grounded_speed_preserves_actual_radii_versus_fallback_radius() -> void:
	# At x = -0.005 m, 60 mm base (r=0.030) + 1" (0.0254) reaches x = 0.0504 >= 0.05, while 32 mm (r=0.016) does not.
	var sampler := func(p: Vector3) -> int:
		return TerrainRules.TerrainType.FOREST if p.x >= 0.05 else TerrainRules.TerrainType.NONE
	var pt := Vector3(-0.005, 0.0, 0.0)

	# Actual radius overrides smaller props fallback.
	var p_actual := _grounded_props(32)
	p_actual["activation_board"] = {"positions": [pt], "radii": [0.030], "terrain_at": sampler}
	assert_int(int(MovementScript.move_bands_for_props(p_actual)["advance"])).is_equal(8)

	# Actual smaller radius overrides larger props fallback.
	var p_small := _grounded_props(60)
	p_small["activation_board"] = {"positions": [pt], "radii": [0.016], "terrain_at": sampler}
	assert_int(int(MovementScript.move_bands_for_props(p_small)["advance"])).is_equal(6)

	# Partial radii array falls back to base_radius_for_props(props) for trailing models (1st small misses, 2nd & 3rd fallback 60 mm hit -> 2 of 3).
	var p_partial := _grounded_props(60)
	p_partial["activation_board"] = {"positions": [pt, pt, pt], "radii": [0.016], "terrain_at": sampler}
	assert_int(int(MovementScript.move_bands_for_props(p_partial)["advance"])).is_equal(8)


func test_grounded_speed_invalid_sampler_absent_and_empty_board_stay_untraced() -> void:
	# Absent board: printed bands, no crash.
	var b_abs := MovementScript.move_bands_for_props(_grounded_props())
	assert_int(int(b_abs["advance"])).is_equal(6)
	assert_int(int(b_abs["rush"])).is_equal(12)

	# Invalid sampler (null / non-Callable / unbound Callable) and empty positions: false and NO band_trace key.
	var valid_sampler := func(_p: Vector3) -> int: return TerrainRules.TerrainType.RUINS
	for board in [
		{"positions": [Vector3.ZERO], "terrain_at": null},
		{"positions": [Vector3.ZERO], "terrain_at": "not_a_callable"},
		{"positions": [Vector3.ZERO], "terrain_at": Callable()},
		{"positions": [], "terrain_at": valid_sampler},
		{},
	]:
		var pr := _grounded_props()
		pr["activation_board"] = board
		var b := MovementScript.move_bands_for_props(pr)
		assert_int(int(b["advance"])).is_equal(6)
		assert_int(int(b["rush"])).is_equal(12)
		assert_bool(board.has("band_trace")) \
			.override_failure_message("invalid/empty board must stay untraced, got: %s" % str(board)) \
			.is_false()

	# Direct core door check with invalid Callable returns false cleanly.
	assert_bool(bool(CoreActivation.rules_core().grounded_in_terrain(
		PackedFloat64Array([0.0, 0.0, 0.0, 0.016]), 0.016, 1.0, AiActRecorder.EPOCH_76_MOVE_FIXES, Callable()))).is_false()


func test_grounded_speed_matches_painted_terrain_overlay_on_cell_boundary() -> void:
	# Paint a single 3" cell in a real TerrainOverlay and compare its live sampler against TerrainRules + core door.
	var ov_script := load("res://scripts/terrain_overlay.gd")
	var ov: Node = auto_free(ov_script.new())
	add_child(ov)
	var cell_m: float = 3.0 * 0.0254
	var cell_mid := Vector3(cell_m * 0.5, 0.0, cell_m * 0.5)
	ov.grid_cells[ov.world_to_cell(cell_mid)] = TerrainRules.TerrainType.FOREST
	var sample := Callable(ov, "get_terrain_at_world_position")
	assert_int(int(sample.call(cell_mid))).is_equal(TerrainRules.TerrainType.FOREST)
	assert_int(int(sample.call(Vector3(-0.01, 0.0, cell_m * 0.5)))).is_equal(TerrainRules.TerrainType.NONE)

	# 32 mm base (r=0.016) + 1" (0.0254) = 0.0414 m reaches x >= 0.0 from x = -0.040, not from x = -0.043.
	var p_near := Vector3(-0.040, 0.0, cell_m * 0.5)
	var p_far := Vector3(-0.043, 0.0, cell_m * 0.5)
	var core := CoreActivation.rules_core()
	for pt in [p_near, p_far]:
		var script_ans: bool = TerrainRules.base_in_terrain_id(pt, 0.016 + 0.0254, sample, TerrainRules.TerrainClass.ANY)
		var core_ans: bool = bool(core.grounded_in_terrain(
			PackedFloat64Array([pt.x, pt.y, pt.z, 0.016]), 0.016, 1.0, AiActRecorder.EPOCH_76_MOVE_FIXES, sample))
		assert_bool(core_ans).is_equal(script_ans)
		var props := _grounded_props(32)
		props["activation_board"] = {"positions": [pt], "radii": [0.016], "terrain_at": sample}
		var b := MovementScript.move_bands_for_props(props)
		assert_int(int(b["advance"])).is_equal(8 if script_ans else 6)
		assert_int(int(b["rush"])).is_equal(16 if script_ans else 12)
	assert_bool(bool(core.grounded_in_terrain(
		PackedFloat64Array([p_near.x, p_near.y, p_near.z, 0.016]), 0.016, 1.0, AiActRecorder.EPOCH_76_MOVE_FIXES, sample))).is_true()
	assert_bool(bool(core.grounded_in_terrain(
		PackedFloat64Array([p_far.x, p_far.y, p_far.z, 0.016]), 0.016, 1.0, AiActRecorder.EPOCH_76_MOVE_FIXES, sample))).is_false()
