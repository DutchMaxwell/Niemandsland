extends GdUnitTestSuite
## A block that cannot reach contact still declares its charge (AoF: Regiments v3.6.1, Charge Moves): the player drags it
## as close as it can come, picks Fight on the radial menu and clicks the enemy. Two friendly blocks leave a gap ahead
## that one model passes and the block does not.

const Boot := preload("res://test/e2e/e2e_boot.gd")
const Import := preload("res://test/support/army_import_flow.gd")
const INCH_M := 0.0254
const EPOCH := 222

var _before: Array
var _runner: GdUnitSceneRunner
var _main: Node
var _armies: OPRArmyManager
var _epoch: int
var _enforce: bool


func before_test() -> void:
	_epoch = AiActRecorder.rules_epoch
	_enforce = GraphicsSettings.enforce_movement_limit
	Boot.arm_harness_mode()
	_before = Boot.root_children(get_tree())
	_runner = scene_runner(Boot.MAIN_SCENE)
	_main = _runner.scene()
	await Boot.settle(get_tree(), 6)
	_armies = _main.opr_army_manager


func after_test() -> void:
	CoreActivation.reset_all(_main)
	AiActRecorder.rules_epoch = _epoch
	GraphicsSettings.enforce_movement_limit = _enforce
	Boot.free_stray_root_nodes(get_tree(), _before)


## An imported list of ten-model blocks of 25 mm square bases, one per name; returns their trays in that order.
func _import(player: int, names: Array) -> Array[RegimentTray]:
	var units := names.map(func(n: String) -> Dictionary: return {
		"id": n.to_lower(), "selectionId": n.to_lower(), "name": n, "size": 10, "bases": {"square": "25"}})
	var army := _armies.api_client.build_army_offline({"gameSystem": "aofr", "name": names[0], "units": units})
	army.player_id = player
	for u: OPRApiClient.OPRUnit in army.units:
		var blades := OPRApiClient.OPRWeapon.new()
		blades.name = "Sword"
		blades.count = u.size
		u.weapons.assign([blades])
		u.special_rules.clear()
	await Import.accept(_main, army)
	var trays: Array[RegimentTray] = []
	for u: OPRApiClient.OPRUnit in army.units:
		trays.append(_armies.regiments[_armies.get_game_unit(u).unit_id].tray)
	return trays


## Guards facing two friendly blocks 5" ahead with a 1.2" gap between them, the enemy behind the gap and another one far
## beyond any charge. Returns [guards, left, right, near enemy, far enemy], the Guards' activation open under Charge.
func _table() -> Array[RegimentTray]:
	AiActRecorder.rules_epoch = EPOCH
	var own := await _import(1, ["Guards", "Pikes", "Spears"])
	var foes := await _import(2, ["Raiders", "Archers"])
	var guards := own[0]
	var forward := guards.facing_dir()
	var side := Vector3.UP.cross(forward)
	var base := Vector3(0.0, guards.global_position.y, 0.0) - forward * (8.0 * INCH_M)
	var half_gap_m := 0.6 * INCH_M
	var places := [base, base + forward * (5.0 * INCH_M) - side, base + forward * (5.0 * INCH_M) + side,
		base + forward * (10.0 * INCH_M), base + forward * (27.0 * INCH_M)]
	var trays: Array[RegimentTray] = [own[0], own[1], own[2], foes[0], foes[1]]
	for i in trays.size():
		var tray := trays[i]
		if i >= 3:
			tray.rotate_y(tray.facing_dir().signed_angle_to(-forward, Vector3.UP))
		elif i > 0:
			tray.rotate_y(tray.facing_dir().signed_angle_to(forward, Vector3.UP))
		var at: Vector3 = places[i]
		if i == 1 or i == 2:
			var half_width_m: float = 2.5 * 0.025
			at = base + forward * (5.0 * INCH_M) + side * ((half_gap_m + half_width_m) * (-1.0 if i == 1 else 1.0))
		tray.global_position = Vector3(at.x, tray.global_position.y, at.z)
	SoloHarness.start(_main, [2], 1)
	SoloHarness.instant(_main)
	SoloHarness.auto_saves(_main)
	SoloHarness.fast(_main)
	SoloHarness.lesson_paused(_main, true)
	_armies.current_round = 1
	_armies.rules_automation = RulesAutomation.Level.AUTOMATIC
	_armies.game_phase = OPRArmyManager.GamePhase.PLAYING
	GraphicsSettings.enforce_movement_limit = true
	AiActRecorder.rules_epoch = EPOCH
	await Boot.settle(get_tree(), 4)
	var unit := UnitUtils.get_game_unit(guards)
	assert_bool(CoreActivation.open_session(_main, unit)).is_true()
	_main.object_manager.select_objects([guards])
	_main.object_manager.set_movement_cap(ObjectManager.MovementCap.CHARGE)
	return trays


func _camera(over: Vector3, size: float) -> Camera3D:
	var camera := Camera3D.new()
	_main.add_child(camera)
	camera.projection = Camera3D.PROJECTION_ORTHOGONAL
	camera.size = size
	camera.global_position = over + Vector3.UP * 1.5
	camera.rotation.x = -PI / 2
	camera.make_current()
	return camera


## A real drag of the tray by `by_m`, picked up on one of its models.
func _drag(tray: RegimentTray, by_m: Vector3) -> void:
	var loading := func(node: Node) -> bool: return node is LoadingOverlay
	var deadline := Time.get_ticks_msec() + 3000
	while get_tree().root.get_children().any(loading) and Time.get_ticks_msec() < deadline:
		await get_tree().process_frame
	var pick: Node3D = UnitUtils.get_game_unit(tray).models[2].node
	var camera := _camera(tray.global_position, 0.6)
	await get_tree().physics_frame
	await get_tree().physics_frame
	var at := camera.unproject_position(pick.global_position)
	var to := camera.unproject_position(pick.global_position + by_m)
	Boot.motion_canvas(camera.get_viewport(), at)
	Boot.click_canvas(camera.get_viewport(), at, true)
	Boot.motion_canvas(camera.get_viewport(), to, to - at)
	await Boot.settle(get_tree(), 2)
	Boot.click_canvas(camera.get_viewport(), to, false)
	await get_tree().create_timer(0.3).timeout


## Right-click on the block, the Fight entry of the radial menu, a left click on a model of `enemy`.
func _fight(guards: RegimentTray, enemy: RegimentTray) -> void:
	var view := _camera((guards.global_position + enemy.global_position) / 2.0, 1.6)
	await get_tree().physics_frame
	await get_tree().physics_frame
	var own: Node3D = UnitUtils.get_game_unit(guards).models[2].node
	for pressed: bool in [true, false]:
		var press := InputEventMouseButton.new()
		press.button_index = MOUSE_BUTTON_RIGHT
		press.pressed = pressed
		press.position = view.get_viewport().get_screen_transform() * view.unproject_position(own.global_position)
		press.global_position = press.position
		view.get_viewport().push_input(press)
	await get_tree().create_timer(0.3).timeout
	var menu: RadialMenu = _main.radial_menu_controller.radial_menu
	var count := menu._items.size()
	var slot := -1
	for i in count:
		if (menu._items[i] as RadialMenu.RadialMenuItem).id == "solo_fight":
			slot = i
	assert_int(slot).override_failure_message("the menu offers Fight").is_greater_equal(0)
	var turn := -PI / 2.0 + slot * TAU / count
	var local: Vector2 = menu._center_pos + Vector2(cos(turn), sin(turn)) * (menu.menu_radius + menu.center_radius) / 2.0
	var button: Vector2 = menu.get_global_transform_with_canvas() * local
	Boot.motion_canvas(menu.get_viewport(), button)
	await _runner.simulate_frames(1)
	Boot.click_canvas(menu.get_viewport(), button, true)
	Boot.click_canvas(menu.get_viewport(), button, false)
	await get_tree().create_timer(0.3).timeout
	var camera: Camera3D = _main.get_viewport().get_camera_3d()
	var model: Node3D = UnitUtils.get_game_unit(enemy).models[2].node
	var at := camera.unproject_position(model.global_position)
	Boot.motion_canvas(camera.get_viewport(), at)
	await get_tree().physics_frame
	Boot.click_canvas(camera.get_viewport(), at, true)
	Boot.click_canvas(camera.get_viewport(), at, false)
	await get_tree().create_timer(1.5).timeout


func _log() -> String:
	return "\n".join(_main.battle_log.entries().map(func(e: Variant) -> String: return str(e.text)))


## The way (metres) until the Guards' front touches the rear of the blocks ahead.
func _to_touch(guards: RegimentTray, ahead: RegimentTray) -> float:
	var forward := guards.facing_dir()
	var half_depth_m: float = absf((ahead.core_pose().anchor - ahead.global_position).dot(forward))
	return (ahead.global_position - guards.core_pose().anchor).dot(forward) - half_depth_m


func test_a_block_stopped_before_a_gap_charges_and_ends_short() -> void:
	var trays := await _table()
	var guards := trays[0]
	var unit := UnitUtils.get_game_unit(guards)
	var raiders := UnitUtils.get_game_unit(trays[3])
	var start: Vector3 = guards.core_pose().anchor
	var touch_m := _to_touch(guards, trays[1])
	await _drag(guards, guards.facing_dir() * (touch_m - 0.04 * INCH_M))
	var dropped: Vector3 = guards.core_pose().anchor
	assert_float(dropped.distance_to(start) / INCH_M).override_failure_message(_log()).is_greater(1.5)
	var charges := CoreActivation.human_charges
	await _fight(guards, trays[3])
	assert_int(CoreActivation.human_charges).override_failure_message(_log()).is_equal(charges + 1)
	assert_str(_log()).contains("ends short of")
	assert_str(_log()).not_contains("Melee result")
	assert_bool(unit.is_activated).is_true()
	assert_int(SoloController.combined_alive(raiders)).is_equal(10)
	assert_int(SoloController.combined_alive(unit)).is_equal(10)
	var walked: float = (guards.core_pose().anchor - start).dot(guards.facing_dir())
	assert_float(walked / INCH_M).is_equal_approx(touch_m / INCH_M, 0.02)


func test_a_block_naming_an_enemy_no_model_can_reach_is_told_why_and_spends_nothing() -> void:
	var trays := await _table()
	var guards := trays[0]
	var unit := UnitUtils.get_game_unit(guards)
	await _drag(guards, guards.facing_dir() * (_to_touch(guards, trays[1]) - 0.04 * INCH_M))
	var dropped := guards.global_transform
	var charges := CoreActivation.human_charges
	await _fight(guards, trays[4])
	assert_int(CoreActivation.human_charges).is_equal(charges)
	assert_bool(unit.is_activated).is_false()
	assert_str(_log()).not_contains("ends short of")
	assert_str(_log()).not_contains("not in melee range")
	assert_vector(guards.global_position).is_equal_approx(dropped.origin, Vector3.ONE * 1e-5)
