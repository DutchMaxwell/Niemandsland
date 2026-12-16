extends GdUnitTestSuite
## A real free-play army, both straight from the tray and restored from a save.

const Boot := preload("res://test/e2e/e2e_boot.gd")
const SAVE := "user://test_free_play_travel.nml"
const INCH := 0.0254

var _main: Node
var _root_before: Array
var _strict: bool


func before_test() -> void:
	Boot.arm_harness_mode()
	_root_before = Boot.root_children(get_tree())
	_main = scene_runner(Boot.MAIN_SCENE).scene()
	await Boot.settle(get_tree(), 6)
	_strict = GraphicsSettings.enforce_movement_limit
	GraphicsSettings.enforce_movement_limit = false


func after_test() -> void:
	GraphicsSettings.enforce_movement_limit = _strict
	if FileAccess.file_exists(SAVE):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(SAVE))
	Boot.free_stray_root_nodes(get_tree(), _root_before)
	_main = null


func _screen(p: Vector3) -> Vector2:
	return _main.get_viewport().get_camera_3d().unproject_position(Vector3(p.x, 0, p.z))


func _drag(nodes: Array, delta: Vector3) -> void:
	var om: ObjectManager = _main.object_manager
	om.select_objects(nodes)
	var start: Vector3 = nodes[0].global_position
	om._start_dragging(_screen(start))
	om._update_drag(_screen(start + delta * INCH))


func _spawn_army() -> GameUnit:
	var am: OPRArmyManager = _main.opr_army_manager
	var text := FileAccess.get_file_as_string("res://assets/tutorial/tutorial_army_p1.json")
	var army := am.api_client.build_army_offline(JSON.parse_string(text))
	army.player_id = 1
	am.armies[1] = army
	await am.spawn_army(army)
	await get_tree().create_timer(OPRArmyManager.TRAY_DROP_DURATION + 0.1).timeout
	am.game_phase = OPRArmyManager.GamePhase.PLAYING
	return am.get_all_game_units()[0]


func test_free_play_turns_a_corner(loaded: bool, whole: bool, test_parameters := [
		[false, false], [true, false], [false, true], [true, true]]) -> void:
	await _spawn_army()
	if loaded:
		assert_int(_main.save_manager.save_game(SAVE)).is_equal(OK)
		assert_int(await _main.save_manager.load_game(SAVE)).is_equal(OK)
		await Boot.settle(get_tree(), 5)
	assert_bool(CoreActivation.applies(_main)).is_false()
	var am: OPRArmyManager = _main.opr_army_manager
	var unit: GameUnit = am.get_all_game_units()[0]
	var models: Array[Node3D] = []
	for model in unit.models:
		model.node.global_position = Vector3(0, 0, models.size() * 1.6 * INCH)
		models.append(model.node)
	assert_int(models.size()).is_greater(1)
	var om: ObjectManager = _main.object_manager
	await SoloHarness.movement_cap(_main, ObjectManager.MovementCap.ADVANCE)
	var moved := models.back() as Node3D
	_drag([moved], Vector3.BACK * 4)
	om._stop_dragging()
	await get_tree().create_timer(0.3).timeout
	assert_float(moved.global_position.z / INCH).is_equal_approx((models.size() - 1) * 1.6 + 4, 0.05)
	_main.move_trails.clear_all()
	_drag(models if whole else [moved], Vector3.RIGHT * 4)
	var label: String = om._drag_label.text
	var hud: String = _main.distance_label.text
	om._stop_dragging()
	assert_float(moved.global_position.x / INCH).is_equal_approx(2.0, 0.05)
	assert_float(models[0].global_position.x / INCH).is_equal_approx(2.0 if whole else 0.0, 0.05)
	assert_str(label).is_equal('6.0"')
	assert_str(hud).is_equal('6.0/6.0"')
	var ledger: MoveLedger = _main.move_trails.ledger
	for node in models:
		var expected := 6.0 if node == moved else (2.0 if whole else 0.0)
		var total := ledger.travel_inches(1, unit.unit_id, node.get_meta("network_id"))
		assert_float(total).is_equal_approx(expected, 0.05)
	_drag([moved], Vector3.RIGHT)
	om._stop_dragging()
	assert_float(moved.global_position.x / INCH).is_equal_approx(2.0, 0.05)


func test_table_reset_ends_free_play_travel() -> void:
	var unit: GameUnit = await _spawn_army()
	var models: Array[Node3D] = []
	for model in unit.models:
		model.node.global_position = Vector3(0, 0, models.size() * 1.6 * INCH)
		models.append(model.node)
	var moved: Node3D = models.back()
	var om: ObjectManager = _main.object_manager
	await SoloHarness.movement_cap(_main, ObjectManager.MovementCap.ADVANCE)
	assert_bool(CoreActivation.applies(_main)).is_false()
	_drag([moved], Vector3.BACK * 4.9)
	om._stop_dragging()
	await get_tree().create_timer(0.3).timeout
	var ledger: MoveLedger = _main.move_trails.ledger
	var model_id := int(moved.get_meta("network_id"))
	assert_float(ledger.travel_inches(1, unit.unit_id, model_id)).is_equal_approx(4.9, 0.05)
	om.sort_table()
	await get_tree().create_timer(
		ObjectManager.SORT_ANIM_DURATION + ObjectManager.SORT_ANIM_DURATION_JITTER + 0.1).timeout
	assert_bool(unit.is_activated).is_false()
	assert_float(ledger.travel_inches(1, unit.unit_id, model_id)).is_equal_approx(0.0, 0.05)
	var sorted_pos := moved.global_position
	_drag([moved], Vector3.RIGHT * 4)
	om._stop_dragging()
	assert_float((moved.global_position.x - sorted_pos.x) / INCH).is_equal_approx(4.0, 0.05)
	assert_float(ledger.travel_inches(1, unit.unit_id, model_id)).is_equal_approx(4.0, 0.05)
	om.clear_all_objects()
	assert_float(ledger.travel_inches(1, unit.unit_id, model_id)).is_equal_approx(0.0, 0.05)
