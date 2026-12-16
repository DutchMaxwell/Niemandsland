extends GdUnitTestSuite
## Ambush arrival in play (maintainer playtest 2026-12-09, round 2): the round-start prompt "place ONE
## reserve unit from the tray" stood, but every drag of the reserve unit was refused with "Activate
## <unit> first." - the one-core drag gate treated the tray unit as a playing unit whose activation was
## not open. Activating it then opened a normal activation, whose move the core refused ("placement does
## not match the unit's models": a reserve has no table positions), and the unit snapped back.
## An Ambush arrival is a deployment placement: the reserve unit passes the drag gate, and "Activate"
## refuses a unit in reserve instead of opening an activation. Drives the real main.tscn with the core.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const Reserve := preload("res://test/support/reserve_facade.gd")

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


## The battle log so far, one string (the refusals write a log line next to their toast).
func _log_text() -> String:
	var out := ""
	for e in _main.battle_log.entries():
		out += str(e.get("text", e) if e is Dictionary else e) + "\n"
	return out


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
	Reserve.open_human_ambush_prompt(_main, 2, [held])
	await _runner.simulate_frames(4)
	assert_str(Reserve.prompt_text(_main)).contains("Ambush — round 2")
	var node: Node3D = (held.models[0] as ModelInstance).node
	var gate: Array = _main.object_manager._drag_gate([node] as Array[Node3D])
	assert_bool(gate.has(node)) \
		.override_failure_message("the reserve unit's drag from the tray was refused (Activate first)") \
		.is_true()
	Reserve.keep_waiting(_main)
	await E2EBoot.settle(get_tree())


## GF 3.6.1 p.2 Ambush requires over 9". Robot Legions 3.6.1 Infiltrate allows over 3".
## At the same 5" gap only the ordinary arrival should warn. Neither log can claim a measured clearance.
func test_a_mixed_reserve_prompt_and_history_give_each_unit_its_own_distance() -> void:
	var flesh := _reserve_unit("Flesh-Eaters")
	flesh.unit_properties["special_rules"] = ["Infiltrate"]
	var lord := E2EBoot.make_unit(_main, 1, "Tri-Scorpion Lord", [Vector3(5, 0, 0)])
	lord.unit_properties["special_rules"] = ["Hero", "Infiltrate"]
	lord.unit_properties["attached_to"] = flesh
	flesh.unit_properties["attached_heroes"] = [lord]
	var guard := _reserve_unit("Guard")
	guard.unit_properties["special_rules"] = ["Ambush"]
	var enemy := E2EBoot.make_unit(_main, 2, "Enemy", [Vector3.ZERO])
	_main.opr_army_manager.game_units[enemy.unit_id] = enemy
	var offset := 5.0 * 0.0254 + 2.0 * SeparationChecker.shape_for_model(enemy.models[0]).radius
	Reserve.open_human_ambush_prompt(_main, 2, [flesh, guard])
	await _runner.simulate_frames(4)
	assert_str(Reserve.prompt_text(_main)).contains("Flesh-Eaters (>3\")")
	assert_str(Reserve.prompt_text(_main)).contains("Guard (>9\")")
	assert_str(Reserve.prompt_text(_main)).not_contains("tray (>9\"")
	(flesh.models[0] as ModelInstance).node.global_position = Vector3(offset, 0, 0)
	(lord.models[0] as ModelInstance).node.global_position = Vector3(offset + 0.05, 0, 0)
	assert_float(CoreActivation.melee_gap_in(flesh, enemy)).is_equal_approx(5.0, 0.01)
	Reserve.confirm_placed(_main)
	await _runner.simulate_frames(4)
	assert_str(_log_text()).contains("You deploy Flesh-Eaters from Ambush reserve (default distance: >3\"")
	assert_str(_log_text()).not_contains("Ambush arrivals must be")
	assert_bool(SoloController.unit_in_reserve(guard)).is_true()
	Reserve.open_human_ambush_prompt(_main, 2, [guard])
	await _runner.simulate_frames(4)
	(guard.models[0] as ModelInstance).node.global_position = Vector3(-offset, 0, 0)
	Reserve.confirm_placed(_main)
	await _runner.simulate_frames(4)
	assert_str(_log_text()).contains("You deploy Guard from Ambush reserve (default distance: >9\"")
	assert_str(_log_text()).contains("Ambush arrivals must be >9\"")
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


## Outside an arrival step the tray unit stays put: no drag onto the table in round 1, mid-round, or before it is due.
## The refusal names the reserve, not "Activate first" (Activate refuses a reserve unit as well).
func test_a_reserve_unit_cannot_be_dragged_without_an_open_arrival_step() -> void:
	var held := _reserve_unit("Forge Spider")
	var node: Node3D = (held.models[0] as ModelInstance).node
	var gate: Array = _main.object_manager._drag_gate([node] as Array[Node3D])
	assert_bool(gate.has(node)) \
		.override_failure_message("a reserve unit was dragged onto the table with no arrival step open") \
		.is_false()
	# The prompt opened and answered: its pool is closed again.
	Reserve.open_human_ambush_prompt(_main, 2, [held])
	await _runner.simulate_frames(4)
	Reserve.keep_waiting(_main)
	await _runner.simulate_frames(4)
	assert_bool(_main.core_drag_blocked(held, true)) \
		.override_failure_message("the arrival pool outlived its prompt") \
		.is_true()
	assert_bool(_log_text().contains("is in Ambush reserve")) \
		.override_failure_message("the drag refusal does not name the reserve: '%s'" % _log_text()) \
		.is_true()
	await E2EBoot.settle(get_tree())


## A door that runs inside an activation (transport, re-rank) keeps refusing a reserve unit.
func test_the_activation_doors_still_refuse_a_reserve_unit() -> void:
	var held := _reserve_unit("Flesh-Eaters")
	assert_bool(_main.core_door_refused(held)).is_true()
	await E2EBoot.settle(get_tree())


## A Mission Reserve is worded as one, not as Ambush.
func test_activate_names_a_mission_reserve_by_its_kind() -> void:
	var held := _reserve_unit("Rescue Team")
	held.unit_properties["mission_reserve"] = true
	assert_bool(await _main.core_activation_start(held)).is_true()
	assert_bool(_log_text().contains("Mission Reserve")) \
		.override_failure_message("refusal text: '%s'" % _log_text()) \
		.is_true()
	await E2EBoot.settle(get_tree())
