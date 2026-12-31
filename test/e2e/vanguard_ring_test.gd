extends GdUnitTestSuite
## A player picks up a deployed unit and immediately sees the
## range from the original spot and the core's verdict on the current drop.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const INCH := 0.0254

var _runner: GdUnitSceneRunner
var _main: Node
var _root_before: Array
var _home: Vector3
var _unit: GameUnit


func before_test() -> void:
	E2EBoot.arm_harness_mode()
	_root_before = E2EBoot.root_children(get_tree())
	_runner = scene_runner(E2EBoot.MAIN_SCENE)
	_main = _runner.scene()
	await _runner.simulate_frames(5)
	_main.opr_army_manager.rules_automation = RulesAutomation.Level.AUTOMATIC
	_main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.DEPLOYMENT
	_home = Vector3(0, 0, (10.0 - 6.0 * float(_main.table.table_size.y)) * INCH)
	_unit = GameUnit.new()
	_unit.unit_id = "scouts"
	_unit.unit_properties = {
		"player_id": 1, "name": "Scouts", "quality": 4, "defense": 4,
		"game_system": "gf", "faction_folder": "dark_brothers",
		"special_rules": ["Vanguard"], "vanguard_from": [[_home.x, _home.z]],
	}
	_add_model(_unit, _home)
	_main.opr_army_manager.game_units[_unit.unit_id] = _unit


func after_test() -> void:
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)
	_unit = null
	_main = null
	_runner = null


func _add_model(owner: GameUnit, at: Vector3) -> void:
	var model := ModelInstance.new()
	model.is_alive = true
	model.unit = owner
	model.node = _main.object_manager.spawn_miniature(at, false)
	owner.models.append(model)
	model.node.set_meta("game_unit", owner)
	model.node.set_meta("model_instance", model)


func _start() -> void:
	var mover: Node3D = _unit.models[0].node
	_main.object_manager.select_objects([mover])
	_main.object_manager._start_dragging(_main.get_viewport().get_camera_3d().unproject_position(mover.global_position))


func _drag(inches: float) -> void:
	var target := _home + Vector3(0, 0, inches * INCH)
	_main.object_manager._update_drag(_main.get_viewport().get_camera_3d().unproject_position(target))


func _ring() -> MeshInstance3D:
	return _main.get_node_or_null("VanguardRing") as MeshInstance3D


func test_pickup_shows_the_range_and_crossing_the_line_updates_the_verdict() -> void:
	_start()
	assert_object(_ring()).is_not_null()
	_drag(5)
	assert_str(_main.table_deploy_break(_unit)).is_not_empty()
	var ring := _ring()
	assert_object(ring).is_not_null()
	if ring:
		assert_float(ring.global_position.z).is_equal_approx(_home.z, 0.0001)
		assert_float((ring.mesh as TorusMesh).outer_radius).is_equal_approx(9 * INCH, 0.0001)
		var mat := ring.material_override as StandardMaterial3D
		assert_float(mat.albedo_color.g).is_greater(mat.albedo_color.r)
		_drag(10)
		assert_float(mat.albedo_color.r).is_greater(mat.albedo_color.g)
		_drag(1)
		assert_bool(ring.visible).is_true()
		assert_float(mat.albedo_color.g).is_greater(mat.albedo_color.r)
		_drag(5)
		assert_bool(ring.visible).is_true()
	_main.object_manager._cancel_drag()
	await _runner.simulate_frames(2)
	assert_object(_ring()).is_null()


func test_a_preview_does_not_count_as_an_accepted_drop() -> void:
	_start()
	_drag(5)
	var enemy := GameUnit.new()
	enemy.unit_id = "enemy"
	enemy.unit_properties = {"player_id": 2, "name": "Guard", "game_system": "gf", "special_rules": []}
	_add_model(enemy, _home + Vector3(0, 0, 11 * INCH))
	_main.opr_army_manager.game_units[enemy.unit_id] = enemy
	_drag(5)
	var ring := _ring()
	assert_object(ring).is_not_null()
	if ring:
		var color: Color = ring.material_override.albedo_color
		assert_float(color.r).is_greater(color.g)
	_main.object_manager._stop_dragging()
	await _runner.simulate_frames(2)
	assert_object(_ring()).is_null()
	assert_str(_main.deploy_spot_break(_unit)).is_not_empty()


func test_first_pickup_and_manual_table_show_no_range() -> void:
	_unit.unit_properties.erase("vanguard_from")
	_start()
	assert_object(_ring()).is_null()
	_drag(0.5)
	_main.object_manager._stop_dragging()
	await _runner.simulate_frames(2)
	assert_bool(_unit.unit_properties.has("vanguard_from")).is_true()
	_main.opr_army_manager.rules_automation = RulesAutomation.Level.MANUAL
	_start()
	_drag(5)
	assert_object(_ring()).is_null()
	_main.object_manager._cancel_drag()


func test_the_same_pickup_against_the_computer(system: String, faction: String, rule: String, test_parameters := [
	["gff", "worker_unions", "Union Assault"], ["gf", "soul_snatcher_cults", "Fanatic"], ["aofs", "volcanic_dwarves", "Drakesworn"]]) -> void:
	_main.opr_army_manager.rules_automation = RulesAutomation.Level.MANUAL
	_main.solo_ai_slots = {2: true}
	_unit.unit_properties.merge({"game_system": system, "faction_folder": faction, "special_rules": [rule]}, true)
	_start()
	assert_object(_ring()).is_not_null()
	_main.object_manager._cancel_drag()


func test_dragging_a_second_model_uses_its_own_original_spot_until_battle() -> void:
	var second := _home + Vector3(2 * INCH, 0, 0)
	_add_model(_unit, second)
	_unit.unit_properties["vanguard_from"].append([second.x, second.z])
	var mover: Node3D = _unit.models[1].node
	mover.global_position.z += 4 * INCH
	_main.object_manager.select_objects([mover])
	_main.object_manager._start_dragging(_main.get_viewport().get_camera_3d().unproject_position(mover.global_position))
	var ring := _ring()
	assert_object(ring).is_not_null()
	if ring:
		assert_float(ring.global_position.x).is_equal_approx(second.x, 0.0001)
		assert_float(ring.global_position.z).is_equal_approx(second.z, 0.0001)
	_main.opr_army_manager.set_game_phase(OPRArmyManager.GamePhase.PLAYING)
	assert_object(_ring()).is_null()
	_drag(6)
	assert_object(_ring()).is_null()
	_main.object_manager._cancel_drag()


## Online the host's answer to the last drop may come while the unit is dragged again: the ring stands where the verdict is measured from.
func test_the_range_follows_the_deployed_spot_during_a_drag() -> void:
	_start()
	_drag(5)
	_unit.unit_properties["vanguard_from"] = [[_home.x + 3 * INCH, _home.z]]
	_drag(6)
	var ring := _ring()
	assert_object(ring).is_not_null()
	if ring:
		assert_float(ring.global_position.x).is_equal_approx(_home.x + 3 * INCH, 0.0001)
		assert_float(ring.global_position.z).is_equal_approx(_home.z, 0.0001)
	_main.object_manager._cancel_drag()
