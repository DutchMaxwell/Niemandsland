extends GdUnitTestSuite
## A Regiments block turned by hand charges on along the way it has walked: its one turn, then straight ahead to the
## first contact (AoF: Regiments v3.6.1, Charge Moves). Real input: the R key and the pointer turn the block, the mouse
## drags it, Fight on the radial menu and a click on the enemy declare the charge.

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


## An imported ten-model block of 25 mm square bases; returns its tray.
func _import(player: int, unit_name: String) -> RegimentTray:
	var army := _armies.api_client.build_army_offline({"gameSystem": "aofr", "name": unit_name, "units": [
		{"id": unit_name.to_lower(), "selectionId": unit_name.to_lower(), "name": unit_name, "size": 10, "bases": {"square": "25"}}]})
	army.player_id = player
	for u: OPRApiClient.OPRUnit in army.units:
		var blades := OPRApiClient.OPRWeapon.new()
		blades.name = "Sword"
		blades.count = u.size
		u.weapons.assign([blades])
		u.special_rules.clear()
	await Import.accept(_main, army)
	return _armies.regiments[_armies.get_game_unit(army.units[0]).unit_id].tray


## The Guards' activation open under Charge, the Raiders `away_in` inches in the direction `foe_deg` off the Guards' front,
## counted from a point `lead_in` inches straight ahead of the Guards, and facing that point. Returns [guards, raiders].
func _table(foe_deg: float, away_in := 8.0, lead_in := 0.0) -> Array[RegimentTray]:
	AiActRecorder.rules_epoch = EPOCH
	var guards := await _import(1, "Guards")
	var raiders := await _import(2, "Raiders")
	var forward := guards.facing_dir()
	var way := forward.rotated(Vector3.UP, deg_to_rad(foe_deg))
	var home := Vector3(0.0, guards.global_position.y, 0.0) - forward * (4.0 * INCH_M)
	guards.global_position = home
	raiders.rotate_y(raiders.facing_dir().signed_angle_to(-way, Vector3.UP))
	var there := home + forward * (lead_in * INCH_M) + way * (away_in * INCH_M)
	raiders.global_position = Vector3(there.x, raiders.global_position.y, there.z)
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
	return [guards, raiders]


func _camera(over: Vector3, size: float) -> Camera3D:
	var camera := Camera3D.new()
	_main.add_child(camera)
	camera.projection = Camera3D.PROJECTION_ORTHOGONAL
	camera.size = size
	camera.global_position = over + Vector3.UP * 1.5
	camera.rotation.x = -PI / 2
	camera.make_current()
	return camera


func _wait_for_loading() -> void:
	var loading := func(node: Node) -> bool: return node is LoadingOverlay
	var deadline := Time.get_ticks_msec() + 3000
	while get_tree().root.get_children().any(loading) and Time.get_ticks_msec() < deadline:
		await get_tree().process_frame


func _r_key(pressed: bool) -> void:
	var key := InputEventKey.new()
	key.physical_keycode = KEY_R
	key.pressed = pressed
	_main.get_viewport().push_input(key)


## R held, the pointer `degrees` off the block's front, R let go. The headless pointer does not warp, so the camera is
## shifted until the ray under it hits the wanted spot.
func _turn(tray: RegimentTray, degrees: float) -> void:
	await _wait_for_loading()
	var om: Node3D = _main.object_manager
	var camera := _camera(tray.global_position, 0.8)
	await get_tree().physics_frame
	var front := tray.facing_dir()
	var target := tray.global_position + front.rotated(Vector3.UP, deg_to_rad(degrees)) * 0.25
	target.y = 0.0
	Boot.motion_canvas(camera.get_viewport(), camera.unproject_position(target))
	var cursor: Vector3 = om.get_cursor_table_position()
	camera.global_position += Vector3(target.x - cursor.x, 0.0, target.z - cursor.z)
	camera.force_update_transform()
	camera.reset_physics_interpolation()
	_r_key(true)
	await Boot.settle(get_tree(), 12)
	_r_key(false)
	await get_tree().create_timer(0.4).timeout
	assert_float(rad_to_deg(front.signed_angle_to(tray.facing_dir(), Vector3.UP))) \
		.override_failure_message("the block turned with the pointer\n" + _log()).is_equal_approx(degrees, 0.5)


## A real drag of the tray by `by_m`, picked up on one of its models.
func _drag(tray: RegimentTray, by_m: Vector3) -> void:
	await _wait_for_loading()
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


## The turn stands in the middle of the walk, between two quarter inches: only the way walked has a pivot there.
func test_a_block_turned_on_the_way_charges_straight_on_from_that_turn() -> void:
	var trays := await _table(30.0, 6.0, 3.1)
	var guards := trays[0]
	await _drag(guards, guards.facing_dir() * (3.1 * INCH_M))
	await _turn(guards, 30.0)
	var turned := guards.facing_dir()
	# up to the enemy: two blocks two ranks of 25 mm deep, their centres 6" from the turn along the turned way
	await _drag(guards, turned * ((6.0 - 0.04) * INCH_M - 0.05))
	var charges := CoreActivation.human_charges
	var unit_id: String = UnitUtils.get_game_unit(guards).unit_id
	var yaw := guards.global_rotation.y
	var sent := {}   # the pose the core is handed for the charge it carries out
	_main.battle_log.entry_added.connect(func(_e: Variant) -> void:
		for row: Dictionary in (CoreActivation._sessions.get(unit_id, {}) as Dictionary).get("transcript", []):
			if str(row.get("t", "")) == "placed" and row.has("pose"): sent.merge(row.pose as Dictionary, true))
	await _fight(guards, trays[1])
	assert_int(CoreActivation.human_charges).override_failure_message(_log()).is_equal(charges + 1)
	# the charge goes on from the walk: the core gets the pose it stood at, turned as the hand left it
	assert_bool(sent.has("walk")).override_failure_message("%s\n%s" % [sent, _log()]).is_true()
	if sent.has("walk"):
		assert_float(absf(angle_difference(float(sent.walk.facing), yaw))).override_failure_message(str(sent)).is_less(0.02)
	assert_str(_log()).contains("Melee result")
	assert_float(rad_to_deg(turned.angle_to(guards.facing_dir()))).override_failure_message(_log()).is_less(1.0)


func test_a_turn_that_leaves_the_enemy_behind_says_to_take_it_back() -> void:
	var trays := await _table(0.0)
	var guards := trays[0]
	var unit := UnitUtils.get_game_unit(guards)
	await _turn(guards, 90.0)
	var turned := guards.global_transform
	var charges := CoreActivation.human_charges
	await _fight(guards, trays[1])
	assert_str(_log()).contains("take the turn back")
	assert_int(CoreActivation.human_charges).is_equal(charges)
	assert_bool(unit.is_activated).is_false()
	assert_vector(guards.global_position).is_equal_approx(turned.origin, Vector3.ONE * 1e-5)
