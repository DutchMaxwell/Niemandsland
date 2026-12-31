extends GdUnitTestSuite

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const ParityTable := preload("res://test/parity/parity_table.gd")

var _runner: GdUnitSceneRunner
var _main: Node
var _root_before: Array
var _epoch: int


func before_test() -> void:
	E2EBoot.arm_harness_mode()
	_root_before = E2EBoot.root_children(get_tree())
	_runner = scene_runner(E2EBoot.MAIN_SCENE)
	_main = _runner.scene()
	await _runner.simulate_frames(4)
	_epoch = AiActRecorder.rules_epoch
	AiActRecorder.rules_epoch = 247
	_main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.PLAYING
	_main.opr_army_manager.current_round = 1
	_main.solo_ai_slots = {}


func after_test() -> void:
	AiActRecorder.rules_epoch = _epoch
	CoreActivation.reset_all(_main)   # the session store is static: no case leaks an open activation into the next
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)
	_main = null
	_runner = null


func _human(uname: String, rules: Array = [], count := 2) -> GameUnit:
	SoloHarness.start(_main, [2])
	var u := ParityTable._make_unit(_main, {"player": 1, "name": uname, "models": count, "x_in": 0.0, "z_step_in": 1.2,
		"quality": 4, "defense": 4, "tough": 1, "game_system": "gf", "faction_folder": "robot_legions", "rules": rules},
		{"name": "Rifle", "range_in": 24, "attacks": 1, "count": count, "rules": []})
	for i in u.models.size():
		u.models[i].model_index = i
		(u.models[i] as ModelInstance).node.set_meta("network_id", 901 + i)
		(u.models[i] as ModelInstance).node.set_meta("model_instance", u.models[i])
	return u


func _xz(p: Vector3) -> Vector2:
	return Vector2(p.x, p.z)


## Screen point whose y=0 table-plane ray hit is (wx, wz) (e2e_retrace_hand_band_test's helper).
func _screen(wx: float, wz: float) -> Vector2:
	return _main.get_viewport().get_camera_3d().unproject_position(Vector3(wx, 0.0, wz))


func _pick(objs: Array) -> void:
	_main.object_manager._deselect_all()
	for o in objs:
		_main.object_manager._add_to_selection(o)


func _drag_model(n: Node3D, dir: Vector2, inches: float) -> Array:
	var om: Node3D = _main.object_manager
	n.add_to_group("miniature")   # as a spawned model is: the strict band reads its anchor from the group
	_pick([n])
	var from := _xz(n.global_position)
	om._start_dragging(_screen(from.x, from.y))
	for i in range(1, int(inches * 2.0) + 1):
		var p := from + dir * (0.5 * float(i) * 0.0254)
		om._update_drag(_screen(p.x, p.y))
	await _runner.simulate_frames(1)
	var cap: float = om._strict_cap_meters if GraphicsSettings.enforce_movement_limit else om._movement_cap_meters
	var got := [cap / 0.0254, _xz(n.global_position).distance_to(from) / 0.0254]
	om._stop_dragging()
	await _runner.simulate_frames(3)
	await get_tree().create_timer(0.3).timeout
	return got


func test_pick_the_second_base() -> void:
	var u := _human("Rifles", [], 3)
	var wanted := "%s#1#2" % u.unit_id
	var options := ["max:1", wanted, "%s#2#3" % u.unit_id]
	var body := StaticBody3D.new()
	body.set_meta("model_instance", u.models[1])
	var collider := CollisionShape3D.new()
	var shape := SphereShape3D.new()
	shape.radius = 0.01
	collider.shape = shape
	body.add_child(collider)
	u.models[1].node.add_child(body)
	body.position.y = 0.04
	await _runner.simulate_frames(3)
	var answer_pick := func() -> void:
		if _main._solo_model_pick.is_empty():
			return
		var choices: Dictionary = _main._solo_model_pick.get("allowed", {})
		assert_bool(choices.has(u.models[0])).is_false()
		assert_int(choices.size()).is_equal(2)
		var click := InputEventMouseButton.new()
		click.position = _main.get_viewport().get_camera_3d().unproject_position(body.global_position)
		click.pressed = true
		click.button_index = MOUSE_BUTTON_LEFT
		_main.get_viewport().push_unhandled_input(click, true)
		if _main._solo_model_pick.outcome.is_empty():
			click.button_index = MOUSE_BUTTON_RIGHT
			_main.get_viewport().push_unhandled_input(click, true)
	answer_pick.call_deferred()
	var ans: String = await SoloHarness.choice_local(_main, u, "tag_target:%s:Speed Debuff" % u.unit_id, options)
	assert_str(ans).is_equal(wanted)


func test_repick_subtracts_only_this_movers_walk() -> void:
	var u := _human("Rifles")
	u.unit_properties.speed_debuff = [[0, 1]]
	var om: Node3D = _main.object_manager
	var n: Node3D = u.models[0].node
	var other: Node3D = u.models[1].node
	_pick([n])
	assert_float(CoreActivation.bands(_main, u, u, u.models[0]).get("advance", 6.0)).is_equal(4.0)
	assert_bool(CoreActivation.open_session(_main, u)).is_true()
	om.set_movement_cap(ObjectManager.MovementCap.ADVANCE)
	assert_float(om._human_bands(n).advance).is_equal(4.0)
	assert_float(om._human_bands(other).advance).is_equal(6.0)
	var first := await _drag_model(n, Vector2.RIGHT, 1.0)
	var second := await _drag_model(n, Vector2.LEFT, 1.0)
	assert_float(first[0]).is_equal_approx(4.0, 0.05)
	assert_float(second[0]).is_equal_approx(3.0, 0.05)


func test_joined_rings_use_each_bearers_roll() -> void:
	AiActRecorder.rules_epoch = 249
	var squad := _human("Rifles", ["Wolfborn"])
	var hero := _human("Hero", ["Hero", "Enhanced Wolfborn"], 1)
	for u in [squad, hero]:
		u.unit_properties.faction_folder = "wolf_brothers"
	hero.unit_properties.attached_to = squad
	squad.unit_properties.attached_heroes = [hero]
	hero.unit_properties.speed_debuff = [[0, 1]]
	squad.unit_properties.bounding_roll = {"round": 1, "in": {squad.unit_id: 1.0, hero.unit_id: 4.0}}
	assert_float(CoreActivation.bands(_main, squad, hero, hero.models[0]).advance).is_equal(10.0)
	assert_bool(CoreActivation.open_session(_main, squad)).is_true()
	assert_float(CoreActivation.bands(_main, squad, squad, squad.models[0]).advance).is_equal(7.0)
	assert_float(CoreActivation.bands(_main, squad, hero, hero.models[0]).advance).is_equal(8.0)


func test_twenty_models_share_one_capture_per_frame() -> void:
	var squad := _human("Rifles", [], 20)
	squad.unit_properties.speed_debuff = [[0, 1]]
	var captures := [0]
	_main.solo_controller.objectives_provider = func() -> Array:
		captures[0] += 1
		return []
	for m in squad.models:
		CoreActivation.bands(_main, squad, squad, m)
	assert_int(captures[0]).is_equal(1)
	await get_tree().process_frame
	squad.unit_properties.speed_debuff = [[1, 2]]
	assert_float(CoreActivation.bands(_main, squad, squad, squad.models[1]).advance).is_equal(4.0)
	assert_int(captures[0]).is_equal(2)


func test_remove_and_revive_leave_the_mark_off_both_tables() -> void:
	var squad := _human("Rifles")
	var m: ModelInstance = squad.models[1]
	m.node.set_meta("game_unit", squad)
	squad.unit_properties.speed_debuff = [[1, 2]]
	var peer := GameUnit.from_dict(squad.to_dict())
	var army: OPRArmyManager = auto_free(OPRArmyManager.new())
	army.game_units[squad.unit_id] = peer
	var sender = auto_free(preload("res://test/one_core/core_speed_debuff_table_test.gd").Relay.new())
	sender.receiver = auto_free(preload("res://scripts/network_manager.gd").new())
	sender.receiver.army_manager = army
	var original: Node = _main.network_manager
	var menu: Node = _main.radial_menu_controller
	_main.network_manager = sender
	menu.network_manager = sender
	menu.delete_objects([m.node])
	assert_bool(m.is_alive).is_false()
	assert_bool(peer.models[1].is_alive).is_false()
	menu._revive_single_model(m, squad)
	_main.network_manager = original
	menu.network_manager = original
	for unit in [squad, peer]:
		assert_bool(unit.models[1].is_alive).is_true()
		assert_array(unit.unit_properties.get("speed_debuff", [])).is_empty()
