extends GdUnitTestSuite
## Ambush arrival in play (maintainer playtest 2026-12-09, round 2): the round-start prompt "place ONE
## reserve unit from the tray" stood, but every drag of the reserve unit was refused with "Activate
## <unit> first." - the one-core drag gate treated the tray unit as a playing unit whose activation was
## not open. Activating it then opened a normal activation, whose move the core refused ("placement does
## not match the unit's models": a reserve has no table positions), and the unit snapped back.
## An Ambush arrival is a deployment placement: the reserve unit passes the drag gate, and "Activate"
## refuses a unit in reserve instead of opening an activation. Drives the real main.tscn with the core.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")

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
	if _main != null:
		_main._solo_unlock_table()
		_main._solo_deploy_ui_hide()
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)
	_main = null
	_runner = null


func _reserve_unit(name: String) -> GameUnit:
	var u := E2EBoot.make_unit(_main, 1, name, [Vector3(5.0, 0, 0)])   # on the tray, off the table
	(u.models[0] as ModelInstance).model_index = 0
	_main.opr_army_manager.game_units[u.unit_id] = u
	u.unit_properties["ambush_reserve"] = true
	return u


func test_the_reserve_unit_can_be_dragged_while_the_arrival_prompt_stands() -> void:
	var held := _reserve_unit("Forge Spider")
	assert_bool(CoreActivation.is_lifecycle_unit(_main, held)) \
		.override_failure_message("precondition: the rules core must be loaded and the drag gate live") \
		.is_true()
	_main._solo_ambush_human_turn(2, [held])
	await _runner.simulate_frames(4)
	assert_str(_main._solo_deploy_ui_label.text).contains("Ambush — round 2")
	var node: Node3D = (held.models[0] as ModelInstance).node
	var gate: Array = _main.object_manager._drag_gate([node] as Array[Node3D])
	assert_bool(gate.has(node)) \
		.override_failure_message("the reserve unit's drag from the tray was refused (Activate first)") \
		.is_true()
	_main._solo_deploy_ui_btn2.pressed.emit()   # "None this round - keep waiting"
	await E2EBoot.settle(get_tree())


func test_activate_refuses_a_unit_in_reserve() -> void:
	var held := _reserve_unit("Flesh-Eaters")
	var handled: bool = await _main.core_activation_start(held)
	assert_bool(handled).override_failure_message("Activate fell through to the table toggle").is_true()
	assert_bool(CoreActivation.session_open(held.unit_id)) \
		.override_failure_message("a unit in Ambush reserve opened a normal activation") \
		.is_false()
	assert_bool(held.is_activated).is_false()
	assert_bool(SoloController.unit_in_reserve(held)).is_true()
	await E2EBoot.settle(get_tree())
