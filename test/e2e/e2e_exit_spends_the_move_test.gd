extends GdUnitTestSuite
## Leaving a transport is the unit's move (every system): "units may enter/exit by using any move action". After its
## own exit the unit has made an Advance in this activation - no second move, no charge; a Cancel takes the exit back.
## Real: the main scene, the tutorial army, a real mouse drag, the rules core. Guards: a destroyed transport, Second Wind.

const Boot := preload("res://test/e2e/e2e_boot.gd")
const Transport := preload("res://test/support/transport_facade.gd")
const TableMelee := preload("res://test/support/table_melee.gd")
const INCH := 0.0254

var _runner: GdUnitSceneRunner
var _main: Node
var _root_before: Array
var _strict: bool


var _trips: int   # the Cancel's self-check ("changed by an unjournaled door") may not fire


func before_test() -> void:
	_trips = CoreActivation.tripwire_hits
	Boot.arm_harness_mode()
	_root_before = Boot.root_children(get_tree())
	_runner = scene_runner(Boot.MAIN_SCENE)
	_main = _runner.scene()
	await Boot.settle(get_tree(), 6)
	SoloHarness.start(_main, [2], 1)
	_main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.PLAYING
	_main.opr_army_manager.current_round = 1
	SoloHarness.instant(_main)
	_strict = GraphicsSettings.enforce_movement_limit
	GraphicsSettings.enforce_movement_limit = true


func after_test() -> void:
	assert_int(CoreActivation.tripwire_hits).override_failure_message("the Cancel's self-check fired").is_equal(_trips)
	GraphicsSettings.enforce_movement_limit = _strict
	CoreActivation.reset_all(_main)
	Boot.free_stray_root_nodes(get_tree(), _root_before)
	_main = null


func _screen(p: Vector3) -> Vector2:
	return _main.get_viewport().get_camera_3d().unproject_position(Vector3(p.x, 0, p.z))


func _mouse_drag(from: Vector2, to: Vector2) -> void:
	var vp: Viewport = _main.get_viewport()
	Boot.motion_canvas(vp, from, Vector2.ZERO)
	await get_tree().process_frame
	Boot.click_canvas(vp, from, true)
	await get_tree().process_frame
	var last := from
	for i in range(1, 6):
		var at := from.lerp(to, i / 5.0)
		Boot.motion_canvas(vp, at, at - last)
		last = at
		await get_tree().process_frame
	Boot.click_canvas(vp, to, false)
	await get_tree().create_timer(0.4).timeout


## Drags the first rider 20" further away from the transport and says how far it went.


var _am: OPRArmyManager
var _riders: GameUnit
var _truck: GameUnit
var _hero: GameUnit


## The tutorial army: `_riders` aboard `_truck` (its second unit, given Transport), the camera straight above.
func _board(with_hero := false) -> void:
	_am = _main.opr_army_manager
	var army := _am.api_client.build_army_offline(JSON.parse_string(FileAccess.get_file_as_string("res://assets/tutorial/tutorial_army_p1.json")))
	army.player_id = 1
	_am.armies[1] = army
	_am.game_phase = OPRArmyManager.GamePhase.PLAYING
	await _am.spawn_army(army)
	await get_tree().create_timer(OPRArmyManager.TRAY_DROP_DURATION + 0.1).timeout
	var units: Array = _am.get_all_game_units().filter(func(u: GameUnit) -> bool: return CoreActivation.on_move_path(_main, u))
	_riders = units[0]
	_truck = units[1]
	if with_hero:
		_hero = _am.get_all_game_units().filter(func(u: GameUnit) -> bool: return "Master" in u.get_name())[0]
		EquipmentDistributor.attach_hero_to_unit(_hero, _riders)
	var at := 0.0
	for m: ModelInstance in _truck.get_alive_models_with_attached():
		m.node.global_position = Vector3(-0.3, 0.0, at)
		at += 0.05
	_truck.unit_properties["special_rules"] = ["Transport(21)"]
	assert_bool(_am.set_unit_embarked(_riders, _truck, true)).is_true()
	var cam: Camera3D = _main.get_viewport().get_camera_3d()
	cam.global_position = Vector3(0, 2.6, 0.01)
	cam.look_at(Vector3.ZERO, Vector3.FORWARD)
	await Boot.settle(get_tree(), 3)


func _exit() -> void:
	Transport.disembark(_main, _riders)
	await Boot.settle(get_tree(), 6)


## A real drag of the first model (or `by`'s) 4" east; returns how far it ended from where it began, in inches.
func _drag(by: GameUnit = null) -> float:
	Transport.select(_main, _riders)
	await Boot.settle(get_tree(), 3)
	var node: Node3D = (by if by != null else _riders).models[0].node
	var from: Vector3 = node.global_position
	await _mouse_drag(_screen(from), _screen(from + Vector3(4.0 * INCH, 0, 0.01)))
	await get_tree().create_timer(0.4).timeout
	return from.distance_to(node.global_position) / INCH


func _said(needle: String) -> bool:
	return _main.battle_log.entries().any(func(e: Dictionary) -> bool: return needle in str(e["text"]))


const SPENT := "the exit was its Advance, it cannot move or charge"


func test_an_exit_before_the_activation_leaves_no_move() -> void:
	await _board()
	await _exit()
	assert_bool(await _main.core_activation_start(_riders)).is_true()
	assert_float(await _drag()).is_less(0.1)
	assert_bool(_said(SPENT)).override_failure_message("the refusal names why").is_true()


func test_an_exit_inside_the_activation_is_refused_with_the_reason() -> void:
	await _board()
	assert_bool(await _main.core_activation_start(_riders)).is_true()
	await _exit()
	assert_float(await _drag()).is_less(0.1)
	assert_bool(_said(SPENT)).override_failure_message("not the distance from inside the transport").is_true()


func test_cancel_takes_the_exit_back() -> void:
	await _board()
	assert_bool(await _main.core_activation_start(_riders)).is_true()
	await _exit()
	_main.core_activation_cancel(_riders)
	await Boot.settle(get_tree(), 6)
	assert_object(_am.transport_of(_riders)).is_same(_truck)
	assert_int(int(_riders.unit_properties.get("disembarked_round", -1))).is_equal(-1)
	assert_int(int(_riders.unit_properties.get("exit_move_round", -1))).is_equal(-1)
	assert_int(int(_riders.unit_properties.get("moved_round", -1))).is_equal(-1)
	assert_int(int(_riders.unit_properties.get("act_moved_round", -1))).is_equal(-1)


func test_a_cancel_never_puts_the_unit_aboard_a_destroyed_transport() -> void:
	await _board()
	assert_bool(await _main.core_activation_start(_riders)).is_true()
	await _exit()
	var out_at: Vector3 = _riders.models[0].node.global_position
	for m: ModelInstance in _truck.models:
		m.is_alive = false
	_main.core_activation_cancel(_riders)
	await Boot.settle(get_tree(), 6)
	assert_object(_am.transport_of(_riders)).is_null()
	assert_float(_riders.models[0].node.global_position.distance_to(out_at) / INCH).override_failure_message("stays where it got out").is_less(0.1)
	assert_int(int(_riders.unit_properties.get("moved_round", -1))).is_equal(1)
	assert_int(int(_riders.unit_properties.get("act_moved_round", -1))).is_equal(1)
	assert_bool(_said("the transport is gone, the exit stands")).is_true()
	assert_bool(await _main.core_activation_start(_riders)).is_true()
	assert_float(await _drag()).override_failure_message("the exit stands").is_less(0.1)


func test_a_joined_hero_is_refused_and_freed_with_its_unit() -> void:
	await _board(true)
	assert_bool(await _main.core_activation_start(_riders)).is_true()
	await _exit()
	assert_int(int(_hero.unit_properties.get("moved_round", -1))).is_equal(1)
	assert_float(await _drag(_hero)).override_failure_message("dragged by the hero's model").is_less(0.1)
	assert_bool(_said(SPENT)).is_true()
	_main.core_activation_cancel(_riders)
	await Boot.settle(get_tree(), 6)
	assert_bool(_hero.models[0].node.has_meta("embarked")).override_failure_message("the hero is aboard again").is_true()
	assert_int(int(_hero.unit_properties.get("moved_round", -1))).is_equal(-1)
	assert_int(int(_hero.unit_properties.get("exit_move_round", -1))).is_equal(-1)


func test_second_wind_moves_again() -> void:
	await _board()
	await _exit()
	_riders.activate(1)
	_riders.deactivate()
	assert_bool(await _main.core_activation_start(_riders)).is_true()
	assert_float(await _drag()).is_greater(3.0)


func test_a_unit_thrown_out_of_a_destroyed_transport_still_moves() -> void:
	await _board()
	assert_bool(_am.set_unit_embarked(_riders, null, false)).is_true()   # the spill's own call
	assert_bool(await _main.core_activation_start(_riders)).is_true()
	assert_float(await _drag()).is_greater(3.0)


func test_an_exit_allows_no_charge() -> void:
	await _board()
	assert_bool(await _main.core_activation_start(_riders)).is_true()
	await _exit()
	var lead_at: Vector3 = _riders.models[0].node.global_position
	var foe := Boot.make_unit(_main, 2, "Foe", [lead_at + Vector3(0.0, 0.0, 1.6 * INCH)])
	_am.game_units[foe.unit_id] = foe
	await Boot.settle(get_tree(), 3)
	await TableMelee.human_charge(_main, _riders, foe)
	assert_bool(_said(SPENT)).override_failure_message("the charge is refused with the sentence").is_true()
	assert_int(foe.models[0].wounds_current).is_equal(foe.models[0].wounds_max)
