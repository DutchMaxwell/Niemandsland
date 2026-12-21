extends GdUnitTestSuite
## Maintainer live game 2026-12-21 (GF solo, round 2): a unit placed by Ambush at the start of the round offered only
## 6" when its activation pressed Charge, and cancelling that activation sent it back to the army tray with no way to
## place it again. GF Core Rules v3.6.1, Ambush: the unit is deployed at the start of the round, before and outside its
## activation, and nothing limits its move afterwards. So the arrival placement is no move: it writes no move-ledger entry
## and no moved stamp, the activation starts where the unit arrived, Charge switches at once (12"), and Cancel keeps the
## unit where it arrived. Drives the real main.tscn with the rules core and the real drop seam.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const Reserve := preload("res://test/support/reserve_facade.gd")
const TRAY := Vector3(5.0, 0.0, 0.0)
const ARRIVAL := Vector3(0.45, 0.0, 0.42)

var _runner: GdUnitSceneRunner
var _main: Node
var _root_before: Array


func before_test() -> void:
	E2EBoot.arm_harness_mode()
	_root_before = E2EBoot.root_children(get_tree())
	_runner = scene_runner(E2EBoot.MAIN_SCENE)
	_main = _runner.scene()
	await _runner.simulate_frames(4)
	SoloHarness.start(_main)   # human player 1 vs the AI seat 2
	_main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.PLAYING
	_main.opr_army_manager.current_round = 2


func after_test() -> void:
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)
	_main = null
	_runner = null


## The human's Ambush unit placed from the tray through the real prompt and the real drop seam, then handed over.
func _opr_unit(pid: int, unit_name: String, pos: Vector3) -> GameUnit:
	var u := E2EBoot.make_unit(_main, pid, unit_name, [pos])
	(u.models[0] as ModelInstance).model_index = 0
	var opr := OPRApiClient.OPRUnit.new()
	var ccw := OPRApiClient.OPRWeapon.new()
	ccw.name = "CCW"
	ccw.range_value = 0
	ccw.attacks = 1
	opr.weapons = [ccw]
	u.source_type = "opr"
	u.source_data = opr
	_main.opr_army_manager.game_units[u.unit_id] = u
	return u


func _arrived_unit() -> GameUnit:
	_opr_unit(2, "Foe", Vector3(-0.6, 0.0, 0.42))   # an enemy over 9" from the arrival spot, within a Charge
	_opr_unit(1, "Reserves", Vector3(1.2, 0.0, -0.4))   # a bystander per side keeps the round open
	_opr_unit(2, "Watchers", Vector3(-1.2, 0.0, -0.4))
	var u := _opr_unit(1, "Destroyers", TRAY)
	u.unit_properties["ambush_reserve"] = true
	Reserve.open_human_ambush_prompt(_main, 2, [u])
	await _runner.simulate_frames(2)
	var node: Node3D = (u.models[0] as ModelInstance).node
	node.global_position = ARRIVAL
	_main.object_manager.selection_dropped.emit([{"node": node, "from": TRAY, "to": ARRIVAL,
		"inches": TRAY.distance_to(ARRIVAL) / 0.0254, "path": PackedVector2Array([Vector2(TRAY.x, TRAY.z), Vector2(ARRIVAL.x, ARRIVAL.z)]),
		"arc_in": TRAY.distance_to(ARRIVAL) / 0.0254, "climb_in": 0.0, "max_step_in": 0.0, "radius_m": 0.016,
		"drop_id": Time.get_ticks_msec(), "from_raw": TRAY, "from_rot": 0.0}])
	await _runner.simulate_frames(2)
	Reserve.confirm_placed(_main)
	await _runner.simulate_frames(4)
	return u


func _pos(u: GameUnit) -> Vector3:
	return (u.models[0] as ModelInstance).node.global_position


func test_the_arrival_placement_is_no_move() -> void:
	var u := await _arrived_unit()
	assert_bool(bool(u.unit_properties.get("ambush_reserve", true))).override_failure_message("still in reserve").is_false()
	assert_int(int(u.unit_properties.get("ambush_arrived_round", 0))).is_equal(2)
	assert_bool(u.unit_properties.get("moved_round") == 2 or u.unit_properties.get("act_moved_round") == 2) \
		.override_failure_message("the arrival placement was stamped as a move: moved_round %s act_moved_round %s" % [
			u.unit_properties.get("moved_round"), u.unit_properties.get("act_moved_round")]).is_false()
	assert_int(_main.move_trails.ledger.entries_for_unit(u.unit_id).size()) \
		.override_failure_message("the arrival placement wrote a move-ledger entry").is_equal(0)
	await E2EBoot.settle(get_tree())


func test_the_arrived_unit_charges_twelve_inches_without_a_mode_prompt() -> void:
	var u := await _arrived_unit()
	assert_bool(await _main.core_activation_start(u)).override_failure_message("the activation did not start").is_true()
	assert_int(int(CoreActivation.bands(_main, u).get("charge", 0))).is_equal(12)
	assert_bool(CoreActivation.has_moved(_main, u)).override_failure_message("the activation thinks the unit already moved").is_false()
	_main.object_manager.select_objects([(u.models[0] as ModelInstance).node])
	Reserve.press_movement_cap(_main, ObjectManager.MovementCap.CHARGE)
	await _runner.simulate_frames(4)
	assert_int(int(_main.object_manager._movement_cap)) \
		.override_failure_message("Charge did not switch at once (a mode prompt, or Advance kept)").is_equal(ObjectManager.MovementCap.CHARGE)
	assert_float(_pos(u).distance_to(ARRIVAL)).is_less(0.001)
	await E2EBoot.settle(get_tree())


func test_cancel_keeps_the_arrived_unit_where_it_arrived() -> void:
	var u := await _arrived_unit()
	assert_bool(await _main.core_activation_start(u)).is_true()
	_main.core_activation_cancel(u)
	await _runner.simulate_frames(4)
	assert_float(_pos(u).distance_to(ARRIVAL)) \
		.override_failure_message("Cancel moved the arrived unit to %s (the tray is %s)" % [_pos(u), TRAY]).is_less(0.001)
	assert_bool(CoreActivation.session_open(u.unit_id)).is_false()
	assert_int(int(u.unit_properties.get("ambush_arrived_round", 0))).is_equal(2)
	await E2EBoot.settle(get_tree())
