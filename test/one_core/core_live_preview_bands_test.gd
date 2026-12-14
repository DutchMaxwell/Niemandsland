extends GdUnitTestSuite

const Boot := preload("res://test/e2e/e2e_boot.gd")
const INCH := 0.0254

## Count actual board operations, including a capture immediately followed by release.
class Probe extends RefCounted:
	var real: Object
	var reads: Array = []
	var captures := 0
	var releases := 0

	func set_human_seats(seats: Array) -> void: real.set_human_seats(seats)
	func set_game_header(head: Dictionary) -> bool: return real.set_game_header(head)
	func statics_builds() -> int: return real.statics_builds()
	func reach_board_adopt(h: int) -> bool: return real.reach_board_adopt(h)

	func move_allowance(h: int, id: String) -> Dictionary:
		reads.append([h, id])
		return real.move_allowance(h, id)

	func capture_plain(p: Dictionary) -> int:
		captures += 1
		return real.capture_plain(p)

	func release(h: int) -> void:
		releases += 1
		real.release(h)


class SampleProbe extends MovementRangeController:
	var samples := 0

	func _activation_bands(node: Node3D, props: Dictionary) -> Dictionary:
		samples += 1
		return super._activation_bands(node, props)


var _runner: GdUnitSceneRunner
var _root_before: Array
var _main: Node
var _sc: SoloController
var _rings: MovementRangeController
var _drag: ObjectManager
var _probe: Probe
var _strict: bool


func before_test() -> void:
	Boot.arm_harness_mode()
	_root_before = Boot.root_children(get_tree())
	_runner = scene_runner(Boot.MAIN_SCENE)
	_main = _runner.scene()
	await _runner.simulate_frames(4)
	_sc = SoloHarness.start(_main, [2])
	_main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.PLAYING
	_main.opr_army_manager.current_round = 1
	CoreActivation._env = 1
	_rings = _main.movement_range_controller
	_drag = _main.object_manager
	_strict = GraphicsSettings.enforce_movement_limit
	GraphicsSettings.enforce_movement_limit = true
	_probe = Probe.new()
	_probe.real = _sc._core_node_ready()


func after_test() -> void:
	_sc._core_node = _probe.real
	CoreActivation.reset_all(_main)
	CoreActivation._env = -1
	GraphicsSettings.enforce_movement_limit = _strict
	Boot.free_stray_root_nodes(get_tree(), _root_before)
	_main = null
	_runner = null


func _unit(name_: String, rules: Array, at := Vector3.ZERO) -> GameUnit:
	var u := Boot.make_unit(_main, 1, name_, [at])
	u.source_type = "opr"
	u.source_data = OPRApiClient.OPRUnit.new()
	u.unit_properties.merge({"game_system": "gf", "faction_folder": "wolf_brothers", "special_rules": rules})
	var node: Node3D = u.models[0].node
	node.set_meta("model_instance", u.models[0])
	node.add_to_group("miniature")
	_sc.army_manager.game_units[u.unit_id] = u
	return u


func _open(u: GameUnit) -> int:
	assert_bool(CoreActivation.on_move_path(_main, u)).is_true()
	_sc._core_node = _probe
	assert_bool(CoreActivation.open_session(_main, u)).is_true()
	assert_int(_probe.captures).is_equal(1)
	_probe.captures = 0
	return CoreActivation._sessions[u.unit_id].handle


func test_real_ring_and_drag_borrow_the_same_board_without_owning_it() -> void:
	var u := _unit("Band", ["Musician", "Rapid Rush"])
	var node: Node3D = u.models[0].node
	var before := int(_probe.real.live_handles())
	var h := _open(u)
	var original := u.unit_properties.duplicate(true)
	_rings.toggle([node])
	assert_dict(u.unit_properties).is_equal(original)
	assert_str((_rings.get_node("MovementRange/AdvanceLabel") as Label3D).text).is_equal('Advance 7"')
	assert_str((_rings.get_node("MovementRange/RushLabel") as Label3D).text).is_equal('Rush 19"')
	assert_array(_probe.reads).is_equal([[h, u.unit_id]])
	_drag._drag_anchor_object = node
	_drag._selected_objects.append(node)
	_drag.set_movement_cap(ObjectManager.MovementCap.CHARGE)
	assert_float(_drag._compute_strict_cap_meters()).is_equal_approx(13.0 * INCH, 0.00001)
	assert_array(_probe.reads).is_equal([[h, u.unit_id], [h, u.unit_id]])
	assert_float(_drag._compute_movement_cap_meters()).is_equal_approx(13.0 * INCH, 0.00001)
	assert_int(_probe.reads.size()).is_equal(3)
	assert_int(_probe.captures).is_zero()
	assert_int(_probe.releases).is_zero()
	assert_int(int(_probe.real.live_handles())).is_equal(before + 1)
	_rings.clear(node)
	CoreActivation.close_session(_main, u.unit_id)
	assert_int(_probe.releases).is_equal(1)
	assert_int(int(_probe.real.live_handles())).is_equal(before)


func test_refresh_borrows_again_but_raw_and_changed_inputs_keep_the_model_read() -> void:
	var u := _unit("Piper", ["Musician"])
	var node: Node3D = u.models[0].node
	var view := SampleProbe.new()
	_main.add_child(view)
	assert_int(view.ui_bands_for_model(node).advance).is_equal(7)
	var h := _open(u)
	for i in 3:
		assert_int(view.ui_bands_for_model(node).advance).is_equal(7)
	assert_int(view.samples).is_equal(2)
	assert_array(_probe.reads).is_equal([[h, u.unit_id], [h, u.unit_id], [h, u.unit_id]])
	assert_int(view.bands_for_model(node).advance).is_equal(6)
	u.unit_properties.special_rules = ["Rapid Advance"]
	assert_int(view.ui_bands_for_model(node).advance).is_equal(10)
	assert_int(view.samples).is_equal(4)
	assert_int(_probe.reads.size()).is_equal(4)
	assert_int(_probe.captures).is_zero()
	assert_int(_probe.releases).is_zero()


func test_an_invalid_handle_or_a_new_round_cannot_replay_a_preview() -> void:
	var u := _unit("Scout", [])
	var node: Node3D = u.models[0].node
	var view := SampleProbe.new()
	_main.add_child(view)
	var h := _open(u)
	assert_int(view.ui_bands_for_model(node).advance).is_equal(6)
	_sc.army_manager.current_round += 1
	assert_int(view.ui_bands_for_model(node).advance).is_equal(6)
	assert_int(_probe.reads.size()).is_equal(1)
	_sc.army_manager.current_round -= 1
	_probe.real.release(h)
	assert_int(view.ui_bands_for_model(node).advance).is_equal(6)
	assert_int(view.samples).is_equal(3)
	assert_int(_probe.reads.size()).is_equal(2)
	assert_int(_probe.captures).is_zero()
	assert_int(int(_probe.real.live_handles())).is_zero()
	CoreActivation.close_session(null, u.unit_id)
	assert_int(view.ui_bands_for_model(node).advance).is_equal(6)
	assert_int(view.samples).is_equal(4)


func test_bounding_preview_stays_separate_from_drag_and_its_two_overrides() -> void:
	var u := _unit("Wolf", ["Wolfborn", "Musician"])
	var node: Node3D = u.models[0].node
	_open(u)
	for i in 2:
		assert_int(_rings.ui_bands_for_model(node).advance).is_equal(10)
		assert_float(float(_drag._human_bands(node).advance)).is_equal(7.0)
	var calls := _probe.reads.size()
	CoreActivation._sessions[u.unit_id]["post_melee"] = {"in": 3}
	assert_int(_drag._human_bands(node).charge).is_equal(3)
	CoreActivation.replace_pick = {"unit": u, "band": 2}
	assert_int(_drag._human_bands(node).rush).is_equal(2)
	CoreActivation.replace_pick = {}
	assert_int(_probe.reads.size()).is_equal(calls)
	assert_int(_probe.captures).is_zero()


func test_grounded_speed_still_samples_the_selected_model_and_logs_once_per_read() -> void:
	var u := _unit("Grounded", ["Grounded Speed"])
	u.unit_properties.merge({"game_system": "aof", "faction_folder": "volcanic_dwarves"}, true)
	var node: Node3D = u.models[0].node
	var terrain = _main.terrain_overlay
	terrain.grid_cells = {terrain.world_to_cell(Vector3.ZERO): terrain.TerrainType.FOREST}
	_open(u)
	var prior: int = _main.battle_log.entries().size()
	assert_int(_rings.ui_bands_for_model(node).advance).is_equal(8)
	node.global_position = Vector3(12 * INCH, 0, 0)
	assert_int(_rings.ui_bands_for_model(node).advance).is_equal(6)
	var lines: Array = _main.battle_log.entries().slice(prior).filter(
		func(e: Dictionary) -> bool: return str(e.text).contains("Grounded Speed:"))
	assert_int(lines.size()).is_equal(2)
	assert_int(_probe.captures).is_zero()


func test_refresh_costs_one_query_and_no_capture(board_size: int, test_parameters := [[10], [40], [100]]) -> void:
	var u := _unit("Lead", ["Fast", "Musician"])
	for i in range(1, board_size):
		_unit("Unit%d" % i, [], Vector3(i % 10, 0, i / 10) * 0.1)
	var node: Node3D = u.models[0].node
	var view := SampleProbe.new()
	_main.add_child(view)
	_drag._drag_anchor_object = node
	_drag.set_movement_cap(ObjectManager.MovementCap.ADVANCE)
	var handles := int(_probe.real.live_handles())
	var h := _open(u)
	var expected := view.ui_bands_for_model(node)
	var ui := []
	var drag := []
	for i in 51:
		var t := Time.get_ticks_usec()
		var preview := view.ui_bands_for_model(node)
		var d := Time.get_ticks_usec()
		var cap := _drag._compute_strict_cap_meters()
		drag.append(Time.get_ticks_usec() - d)
		ui.append(d - t)
		assert_dict(preview).is_equal(expected)
		assert_float(cap).is_equal_approx(float(expected.advance) * INCH, 0.00001)
	ui.sort()
	drag.sort()
	print("Movement bands (us), units=%d preview median=%d p95=%d drag median=%d p95=%d" % [
		board_size, ui[25], ui[48], drag[25], drag[48]])
	assert_int(view.samples).is_equal(1)
	assert_int(_probe.reads.size()).is_equal(103)
	assert_bool(_probe.reads.all(func(r: Array) -> bool: return r == [h, u.unit_id])).is_true()
	assert_int(_probe.captures).is_zero()
	assert_int(_probe.releases).is_zero()
	CoreActivation.close_session(_main, u.unit_id)
	assert_int(_probe.releases).is_equal(1)
	assert_int(int(_probe.real.live_handles())).is_equal(handles)


func test_raw_match_is_independent_of_the_preview_and_invalidated_by_a_new_board() -> void:
	var u := _unit("Light", ["Rapid Advance"])
	var node: Node3D = u.models[0].node
	var view := SampleProbe.new()
	_main.add_child(view)
	_open(u)
	for i in 2:
		assert_int(view.bands_for_model(node).advance).is_equal(10)
	assert_int(view.samples).is_equal(1)
	var terrain := _sc._core_terrain_sig
	_sc._core_terrain_sig += 1
	assert_int(view.bands_for_model(node).advance).is_equal(10)
	_sc._core_terrain_sig = terrain
	assert_int(view.samples).is_equal(2)
	assert_int(_probe.reads.size()).is_equal(2)
	var other := Probe.new()
	other.real = _probe.real
	_sc._core_node = other
	assert_int(view.bands_for_model(node).advance).is_equal(10)
	assert_int(view.samples).is_equal(3)
	assert_array(other.reads).is_empty()
	_sc._core_node = _probe
