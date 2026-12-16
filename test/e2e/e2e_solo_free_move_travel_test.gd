extends GdUnitTestSuite
## E2E — in a solo game, moving an AI-seat unit by hand must count its travel like an own unit.
## A free move of a unit with no open activation (the AI seat's models) is free play: each pickup
## spends the same allowance and the readout shows the accumulated travel. The own unit, started on
## the core move path, is the control. Both run with the movement selector on Advance (6") and Off
## (the strict fallback uses the largest band, 12").

const Boot := preload("res://test/e2e/e2e_boot.gd")
const ParityTable := preload("res://test/parity/parity_table.gd")
const INCH := 0.0254
const SIDE := {"quality": 4, "defense": 4, "tough": 1, "z_step_in": 1.2, "game_system": "gf",
		"faction_folder": "robot_legions", "rules": []}

var _main: Node
var _root_before: Array
var _enforce_before: bool


func before_test() -> void:
	Boot.arm_harness_mode()
	_root_before = Boot.root_children(get_tree())
	_main = scene_runner(Boot.MAIN_SCENE).scene()
	await Boot.settle(get_tree(), 6)
	SoloHarness.start(_main, [2], 1)
	_main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.PLAYING
	_main.opr_army_manager.current_round = 1
	SoloHarness.instant(_main)
	SoloHarness.auto_saves(_main)
	SoloHarness.fast(_main)
	SoloHarness.lesson_paused(_main, true)
	_enforce_before = GraphicsSettings.enforce_movement_limit
	GraphicsSettings.enforce_movement_limit = true


func after_test() -> void:
	CoreActivation.reset_all(_main)
	GraphicsSettings.enforce_movement_limit = _enforce_before
	Boot.free_stray_root_nodes(get_tree(), _root_before)
	_main = null


func _screen(wx: float, wz: float) -> Vector2:
	return _main.get_viewport().get_camera_3d().unproject_position(Vector3(wx, 0.0, wz))


func _unit(pid: int, uname: String) -> GameUnit:
	var u := ParityTable._make_unit(_main, SIDE.merged({"player": pid, "name": uname, "models": 1, "x_in": 0.0}),
		{"name": "Rifle", "range_in": 24, "attacks": 1, "count": 1, "rules": []})
	for i in u.models.size():
		var m := u.models[i] as ModelInstance
		m.node.add_to_group("miniature")
		m.node.set_meta("network_id", 700 + pid * 10 + i)
		m.node.set_meta("model_instance", m)
		m.node.set_meta("opr_player_id", pid)
	return u


func _drag(n: Node3D, dx_in: float, dz_in: float, mode: int) -> Dictionary:
	var om: ObjectManager = _main.object_manager
	om.select_objects([n])
	om.set_movement_cap(mode)
	var from := Vector2(n.global_position.x, n.global_position.z)
	om._start_dragging(_screen(from.x, from.y))
	om._update_drag(_screen(from.x + dx_in * INCH, from.y + dz_in * INCH))
	var out := {"label": om._drag_label.text, "hud": _main.distance_label.text}
	om._stop_dragging()
	await get_tree().create_timer(0.3).timeout
	return out


func test_solo_free_move_counts_travel_for_every_seat(seat: int, mode: int, test_parameters := [
		[1, ObjectManager.MovementCap.ADVANCE], [2, ObjectManager.MovementCap.ADVANCE],
		[1, ObjectManager.MovementCap.OFF], [2, ObjectManager.MovementCap.OFF]]) -> void:
	var u := _unit(seat, "Unit%d" % seat)
	if seat == 1:
		assert_bool(CoreActivation.open_session(_main, u)).is_true()
	var om: ObjectManager = _main.object_manager
	var limit := 6.0 if mode == ObjectManager.MovementCap.ADVANCE else 12.0
	var leg1 := limit - 2.0
	var n := (u.models[0] as ModelInstance).node
	var first := await _drag(n, leg1, 0.0, mode)
	assert_float(n.global_position.x / INCH).override_failure_message("first leg position (%s)" % [first]) \
		.is_equal_approx(leg1, 0.05)
	assert_float(n.global_position.z / INCH).is_equal_approx(0.0, 0.05)
	var second := await _drag(n, 0.0, 4.0, mode)
	var free_play := seat == 2
	assert_float(n.global_position.x / INCH).override_failure_message("after the corner (%s)" % [second]) \
		.is_equal_approx(leg1, 0.05)
	assert_float(n.global_position.z / INCH).override_failure_message("second leg must stop at the remaining 2\" (%s)" % [second]) \
		.is_equal_approx(2.0, 0.05)
	if free_play:
		assert_str(str(first["label"])).is_equal('%.1f"' % leg1)
		assert_str(str(first["hud"])).is_equal('%.1f/%.1f"' % [leg1, limit])
		assert_str(str(second["label"])).is_equal('%.1f"' % limit)
		assert_str(str(second["hud"])).is_equal('%.1f/%.1f"' % [limit, limit])
	else:
		assert_str(str(first["label"])).is_equal('%.1f"' % leg1)
		assert_str(str(first["hud"])).is_equal('%.1f/%.1f"' % [leg1, limit])
		assert_str(str(second["label"])).is_equal('2.0"')
		assert_str(str(second["hud"])).is_equal('2.0/2.0"')
