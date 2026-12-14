extends GdUnitTestSuite
## Door and live-caller proof for SoloController.move_bands_for_unit -> MovementRangeController.move_bands_for_props
## -> NmlCore.registry_move_bands (`terrain::grounded_in_terrain_at_epoch`): null default, no controller,
## empty/dead/invalid nodes, raw bands before Musician/feat/Bounding, opposing first-valid-model (<76) vs
## majority-with-model-radii (>=76) outcomes, and live AI & Regroup callers.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const M_PER_IN := 0.0254

var _runner: GdUnitSceneRunner
var _main: Node
var _root_before: Array
var _saved_epoch: int


class BoardTap extends MovementRangeController:
	var sampled := true
	var source: Node3D
	var boards: Array[Dictionary] = []

	func _props_of(model: Node3D) -> Dictionary:
		source = model
		return super._props_of(model)

	func _terrain_sampler() -> Callable:
		return super._terrain_sampler() if sampled else Callable()

	func _flush_band_trace(props: Dictionary, log_verdict := true) -> void:
		super._flush_band_trace(props, log_verdict)
		boards.append(props.get("activation_board", {}))


class BandWarnings extends Logger:
	var messages: Array[String] = []

	func _log_error(_fn: String, _file: String, _line: int, code: String, reason: String, _editor: bool,
			kind: int, _stack: Array) -> void:
		var text := reason if not reason.is_empty() else code
		if kind == Logger.ERROR_TYPE_WARNING and text.begins_with("bands_for_"):
			messages.append(text)


func before_test() -> void:
	_saved_epoch = AiActRecorder.rules_epoch
	E2EBoot.arm_harness_mode()
	_root_before = E2EBoot.root_children(get_tree())
	_runner = scene_runner(E2EBoot.MAIN_SCENE)
	_main = _runner.scene()
	await _runner.simulate_frames(4)
	SoloHarness.start(_main, [2], 1)
	_main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.PLAYING
	SoloHarness.instant(_main)


func after_test() -> void:
	AiActRecorder.rules_epoch = _saved_epoch
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)
	_main = null
	_runner = null


func _paint_ruins_east_of(x_min_m: float) -> void:
	var ov: Node = _main.terrain_overlay
	ov.grid_cells.clear()
	var cell_m: float = 3.0 * M_PER_IN
	for ix in range(0, 12):
		for iz in range(-6, 7):
			var pt := Vector3(x_min_m + (float(ix) + 0.5) * cell_m, 0.0, (float(iz) + 0.5) * cell_m)
			ov.grid_cells[ov.world_to_cell(pt)] = TerrainRules.TerrainType.RUINS


func _make_grounded_unit(pid: int, label: String, positions: Array, extra_rules: Array = [], base_mm: int = 32) -> GameUnit:
	var u := E2EBoot.make_unit(_main, pid, label, positions)
	var rules: Array = ["Grounded Speed"]
	rules.append_array(extra_rules)
	u.unit_properties.merge({
		"game_system": "aof",
		"faction_folder": "volcanic_dwarves",
		"special_rules": rules,
		"base_size_round": base_mm,
	}, true)
	for m in u.models:
		var mi := m as ModelInstance
		mi.properties["base_size_round"] = base_mm
		if mi.node != null:
			mi.node.set_meta("game_unit", u)
			mi.node.set_meta("unit_properties", u.unit_properties)
	_main.opr_army_manager.game_units[u.unit_id] = u
	return u


func _log_text() -> String:
	var text := ""
	for e in _main.battle_log.entries():
		text += str((e as Dictionary)["text"]) + "\n"
	return text


func test_unit_and_ring_queries_pack_their_own_samples_and_flush_once() -> void:
	AiActRecorder.rules_epoch = AiActRecorder.EPOCH_76_MOVE_FIXES
	_paint_ruins_east_of(0.30)
	var mrc := BoardTap.new()
	_main.add_child(mrc)
	var east := Vector3(0.45, 0.0, 0.0)
	var west := Vector3(-0.45, 0.0, 0.0)
	var last := Vector3(0.46, 0.0, 0.1)
	var unit := _make_grounded_unit(2, "Scout", [west, east, west, east, last])
	unit.models[0].is_alive = false
	unit.models[1].node.free()
	unit.models[3].properties["tough"] = 6
	var first := unit.models[2].node
	var radii := [SoloController.model_base_radius_m(unit.models[2]), SoloController.model_base_radius_m(unit.models[3]),
		SoloController.model_base_radius_m(unit.models[4])]
	assert_float(radii[1]).is_greater(radii[0])
	var near := "Scout — Grounded Speed: within 1\" of terrain -> +2\"/+4\""
	var far := "Scout — Grounded Speed: in the open -> no bonus"
	assert_int(SoloController.move_bands_for_unit(unit, mrc, false).advance).is_equal(8)
	assert_int(_log_text().count(near)).is_zero()
	var preview: Dictionary = mrc.boards.pop_back()
	assert_bool(preview.has("band_trace")).is_false()
	assert_bool(preview.has("traced")).is_false()
	assert_int(SoloController.move_bands_for_unit(unit, mrc).advance).is_equal(8)
	assert_object(mrc.source).is_same(first)
	assert_array(mrc.boards).has_size(1)
	assert_array(mrc.boards[0].positions).contains_exactly([west, east, last])
	assert_array(mrc.boards[0].radii).contains_exactly(radii)
	assert_int(_log_text().count(near)).is_equal(1)
	assert_int(mrc.bands_for_model(first).advance).is_equal(6)
	assert_array(mrc.boards).has_size(2)
	assert_int(_log_text().count(far)).is_equal(1)
	mrc.toggle([first])
	assert_bool(mrc.is_active(first)).is_true()
	mrc.clear(first)
	assert_array(mrc.boards).has_size(3)
	for model_board in mrc.boards.slice(1):
		assert_array(model_board.positions).contains_exactly([west])
		assert_bool(model_board.has("radii")).is_false()
	for board in mrc.boards:
		assert_bool(board.terrain_at.is_valid()).is_true()
		assert_bool(board.has("traced")).is_true()
		assert_bool(board.has("band_trace")).is_false()
	assert_int(_log_text().count(far)).is_equal(2)
	mrc.sampled = false
	assert_int(mrc.bands_for_model(first).advance).is_equal(6)
	assert_int(SoloController.move_bands_for_unit(unit, mrc).advance).is_equal(6)
	assert_array(mrc.boards.slice(3)).contains_exactly([{}, {}])
	assert_int(_log_text().count("Scout — Grounded Speed:")).is_equal(3)


func test_unresolved_model_warns_by_name_and_forwards_the_bare_bands() -> void:
	var mrc: MovementRangeController = _main.solo_controller.movement_range
	var orphan := Node3D.new()
	orphan.name = "LooseBase"
	_main.add_child(orphan)
	var logger := BandWarnings.new()
	OS.add_logger(logger)
	var single := mrc.bands_for_model(orphan)
	var group := mrc.bands_for_unit_board([orphan], [0.016])
	OS.remove_logger(logger)
	var warning := ": no GameUnit resolved for 'LooseBase' — bare 6\"/12\" OPR bands in effect"
	assert_array(logger.messages).contains_exactly(["bands_for_model" + warning, "bands_for_unit_board" + warning])
	for result in [single, group]:
		assert_dict(result).is_equal({"advance": 6, "rush": 12, "charge": 12})


func test_null_no_controller_empty_invalid_and_raw_before_musician_feat_bounding(timeout := 60000) -> void:
	var mrc: MovementRangeController = _main.solo_controller.movement_range
	# Null unit returns core default 6/12/12 with or without controller.
	for bands in [SoloController.move_bands_for_unit(null, mrc), SoloController.move_bands_for_unit(null, null)]:
		assert_int(int(bands["advance"])).is_equal(6)
		assert_int(int(bands["rush"])).is_equal(12)
		assert_int(int(bands["charge"])).is_equal(12)

	# Raw bands before Musician, Speed Feat, and Bounding when no controller or no valid living model nodes.
	var u := E2EBoot.make_unit(_main, 2, "RawCheck", [Vector3.ZERO])
	u.unit_properties.merge({
		"game_system": "gf",
		"faction_folder": "battle_brothers",
		"special_rules": ["Fast", "Musician", "Bounding", "Speed Feat"],
		"base_size_round": 32,
	}, true)
	var no_ctrl := SoloController.move_bands_for_unit(u, null)
	assert_int(int(no_ctrl["advance"])).is_equal(8)
	assert_int(int(no_ctrl["rush"])).is_equal(16)
	assert_int(int(no_ctrl["charge"])).is_equal(16)

	# Freed/invalid model node falls back to raw props without crashing.
	var m0 := u.models[0] as ModelInstance
	if is_instance_valid(m0.node):
		m0.node.free()
	var invalid_node := SoloController.move_bands_for_unit(u, mrc)
	assert_int(int(invalid_node["advance"])).is_equal(8)
	assert_int(int(invalid_node["rush"])).is_equal(16)

	# Dead-only / empty unit falls back to raw props.
	(u.models[0] as ModelInstance).is_alive = false
	var dead_only := SoloController.move_bands_for_unit(u, mrc)
	assert_int(int(dead_only["advance"])).is_equal(8)
	assert_int(int(dead_only["rush"])).is_equal(16)
	u.models.clear()
	var empty_u := SoloController.move_bands_for_unit(u, mrc)
	assert_int(int(empty_u["advance"])).is_equal(8)
	assert_int(int(empty_u["rush"])).is_equal(16)


func test_epoch_75_vs_76_opposing_first_model_and_majority_plus_live_ai_caller(timeout := 60000) -> void:
	_paint_ruins_east_of(0.30)
	var sc: SoloController = _main.solo_controller
	var mrc: MovementRangeController = sc.movement_range
	var in_ruins := Vector3(0.45, 0.0, 0.0)
	var in_open := Vector3(-0.45, 0.0, 0.0)

	# Direction A: first model in terrain, majority (2/3) in open -> bonus ON at 75, OFF at 76.
	var first_in := _make_grounded_unit(2, "FirstIn", [in_ruins, in_open, in_open])
	AiActRecorder.rules_epoch = AiActRecorder.EPOCH_76_MOVE_FIXES - 1
	assert_int(int(SoloController.move_bands_for_unit(first_in, mrc)["advance"])).is_equal(8)
	assert_float(sc.delayed_action_reach_in(first_in)).is_equal(16.0)
	AiActRecorder.rules_epoch = AiActRecorder.EPOCH_76_MOVE_FIXES
	assert_int(int(SoloController.move_bands_for_unit(first_in, mrc)["advance"])).is_equal(6)
	assert_float(sc.delayed_action_reach_in(first_in)).is_equal(12.0)

	# Direction B: model 0 dead (skipped!), first valid living model (model 1) in open, models 2 & 3 in terrain ->
	# bonus OFF at 75, ON at 76.
	var maj_in := _make_grounded_unit(2, "MajIn", [in_ruins, in_open, in_ruins, in_ruins])
	(maj_in.models[0] as ModelInstance).is_alive = false
	AiActRecorder.rules_epoch = AiActRecorder.EPOCH_76_MOVE_FIXES - 1
	assert_int(int(SoloController.move_bands_for_unit(maj_in, mrc)["advance"])).is_equal(6)
	assert_float(sc.delayed_action_reach_in(maj_in)).is_equal(12.0)
	AiActRecorder.rules_epoch = AiActRecorder.EPOCH_76_MOVE_FIXES
	assert_int(int(SoloController.move_bands_for_unit(maj_in, mrc)["advance"])).is_equal(8)
	assert_float(sc.delayed_action_reach_in(maj_in)).is_equal(16.0)


	# Epoch 76 uses per-model base radii (`model_base_radius_m`), whereas pre-76 uses model 0's unit fallback radius.
	# Find the exact painted RUINS east edge so 60mm base radius (0.030m) + 1" reaches it while 32mm (0.016m) does not.
	var ov: Node = _main.terrain_overlay
	var edge_x := 0.30
	while edge_x > -0.50 and ov.get_terrain_at_world_position(Vector3(edge_x - 0.001, 0.0, 0.0)) != TerrainRules.TerrainType.NONE:
		edge_x -= 0.001
	while edge_x < 0.80 and ov.get_terrain_at_world_position(Vector3(edge_x, 0.0, 0.0)) == TerrainRules.TerrainType.NONE:
		edge_x += 0.001
	var wide_x := edge_x - (0.0254 + 0.023) # 0.023m between 32mm (0.016m) and Tough(6) 60mm (0.030m) radii
	var rad_u := _make_grounded_unit(2, "WideRadii", [Vector3(wide_x, 0.0, 0.0)], [], 32)
	(rad_u.models[0] as ModelInstance).properties["tough"] = 6
	assert_float(SoloController.model_base_radius_m(rad_u.models[0] as ModelInstance)).is_greater(0.025)
	AiActRecorder.rules_epoch = AiActRecorder.EPOCH_76_MOVE_FIXES - 1
	assert_int(int(SoloController.move_bands_for_unit(rad_u, mrc)["advance"])).is_equal(6)
	AiActRecorder.rules_epoch = AiActRecorder.EPOCH_76_MOVE_FIXES
	assert_int(int(SoloController.move_bands_for_unit(rad_u, mrc)["advance"])).is_equal(8)

	# Direct NmlCore.grounded_in_terrain epoch-75 vs epoch-76 parity check (first-model + fallback vs majority + radii).
	var sample := Callable(ov, "get_terrain_at_world_position")
	var direct_rows := PackedFloat64Array([
		in_ruins.x, in_ruins.y, in_ruins.z, 0.016,
		in_open.x, in_open.y, in_open.z, 0.016,
		in_open.x, in_open.y, in_open.z, 0.016,
	])
	assert_bool(bool(CoreActivation.rules_core().grounded_in_terrain(
		direct_rows, 0.016, 1.0, AiActRecorder.EPOCH_76_MOVE_FIXES - 1, sample))).is_true()
	assert_bool(bool(CoreActivation.rules_core().grounded_in_terrain(
		direct_rows, 0.016, 1.0, AiActRecorder.EPOCH_76_MOVE_FIXES, sample))).is_false()


class SwitchableTerrain extends MovementRangeController:
	var enabled := true

	func _terrain_sampler() -> Callable:
		return super._terrain_sampler() if enabled else Callable()

	func replay_trace(board: Dictionary) -> void:
		board["band_trace"] = "Repeated movement verdict"
		_flush_band_trace({"activation_board": board})


func test_only_one_verdict_is_logged_per_query_even_if_replayed() -> void:
	var mrc := SwitchableTerrain.new()
	_main.add_child(mrc)
	var board := {}
	mrc.replay_trace(board)
	mrc.replay_trace(board)
	assert_bool(board.has("band_trace")).is_false()
	assert_int(_log_text().count("Repeated movement verdict")).is_equal(1)
	mrc.replay_trace({})
	assert_int(_log_text().count("Repeated movement verdict")).is_equal(2)


func test_a_missing_sampler_cannot_reuse_a_previous_grounded_bonus() -> void:
	AiActRecorder.rules_epoch = AiActRecorder.EPOCH_76_MOVE_FIXES
	_paint_ruins_east_of(0.30)
	var mrc := SwitchableTerrain.new()
	_main.add_child(mrc)
	var unit := _make_grounded_unit(2, "UnchangedBase", [Vector3(0.45, 0.0, 0.0)])
	var model := unit.models[0].node
	assert_int(SoloController.move_bands_for_unit(unit, mrc).advance).is_equal(8)
	assert_int(mrc.bands_for_model(model).advance).is_equal(8)
	mrc.toggle([model])
	mrc.clear(model)
	assert_int(_log_text().count("UnchangedBase — Grounded Speed:")).is_equal(3)
	# Opening an activation after displaying the ring packs bands without a gathering unit.
	var state := {"units": {unit.unit_id: {"unit": unit}}, "round": 1, "rounds_total": 4, "scoring": {}}
	var plain := BattleSim.state_to_plain(state, true, null, mrc)
	assert_int(plain.units[unit.unit_id].bands.advance).is_equal(6)
	mrc.enabled = false
	assert_int(mrc.bands_for_model(model).advance).is_equal(6)
	assert_int(SoloController.move_bands_for_unit(unit, mrc).advance).is_equal(6)
	assert_int(_log_text().count("UnchangedBase — Grounded Speed:")).is_equal(3)
	assert_bool(unit.unit_properties.has("activation_board")).is_false()


func test_live_regroup_caller_flips_advance_vs_rush_across_epoch_75_and_76(timeout := 60000) -> void:
	_paint_ruins_east_of(0.40)
	var sc: SoloController = _main.solo_controller
	var human := E2EBoot.make_unit(_main, 1, "Foes", [Vector3(0.0, 0.0, 1.0)])
	_main.opr_army_manager.game_units[human.unit_id] = human

	var gap_m := 7.0 * M_PER_IN
	var p_hill := Vector3(0.46, 0.0, 0.0)
	var p_open_a := Vector3(0.46 - gap_m, 0.0, 0.0)
	var p_open_b := Vector3(0.46 - gap_m, 0.0, 0.04)

	# Epoch 75: first model (p_hill) decides -> Grounded Speed ON (Advance 8") -> closes 7.0" gap with Advance (no Rush).
	AiActRecorder.rules_epoch = AiActRecorder.EPOCH_76_MOVE_FIXES - 1
	var u75 := _make_grounded_unit(2, "Regroup75", [p_hill, p_open_a, p_open_b])
	assert_bool(sc.unit_coherent_now(u75)).is_false()
	var done75: GameUnit = await SoloHarness.activate_one_ai(_main)
	assert_object(done75).is_equal(u75)
	var log75 := _log_text()
	assert_str(log75).contains("Regroup: Regroup75 starts its activation out of coherency")
	assert_str(log75).not_contains("a Rush: an Advance cannot close the gap")

	# Epoch 76: majority (2/3 in open) decides -> Grounded Speed OFF (Advance 6") -> 7.0" gap requires Rush.
	u75.is_activated = true
	AiActRecorder.rules_epoch = AiActRecorder.EPOCH_76_MOVE_FIXES
	var u76 := _make_grounded_unit(2, "Regroup76", [p_hill, p_open_a, p_open_b])
	assert_bool(sc.unit_coherent_now(u76)).is_false()
	var done76: GameUnit = await SoloHarness.activate_one_ai(_main)
	assert_object(done76).is_equal(u76)
	var log76 := _log_text()
	assert_str(log76).contains("Regroup: Regroup76 starts its activation out of coherency — it gathers back first (a Rush: an Advance cannot close the gap)")
