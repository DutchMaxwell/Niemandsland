extends GdUnitTestSuite
## `_solo_after_activation` opens with a leak sweep of `_solo_live_announce` (rings an aborted await path
## left behind): a set an AI path abandoned is swept. The cast path's own markers live in the HUMAN set,
## which the sweep must not touch.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const INCH := 0.0254

var _runner: GdUnitSceneRunner
var _main: Node
var _root_before: Array


func before_test() -> void:
	E2EBoot.arm_harness_mode()
	_root_before = E2EBoot.root_children(get_tree())
	_runner = scene_runner(E2EBoot.MAIN_SCENE)
	_main = _runner.scene()
	await _runner.simulate_frames(4)
	SoloHarness.start(_main)
	_main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.PLAYING
	SoloHarness.instant(_main)


func after_test() -> void:
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)
	_main = null
	_runner = null


func _reg(pid: int, unit_name: String, x_in: float, tokens: int, rules: Array) -> GameUnit:
	var u := E2EBoot.make_unit(_main, pid, unit_name, [Vector3(x_in * INCH, 0.0, 0.0)])
	u.unit_properties["special_rules"] = rules
	u.casts_current = tokens
	_main.opr_army_manager.game_units[u.unit_id] = u
	return u


func _gone_or_queued(n: Variant) -> bool:
	return not is_instance_valid(n) or (n as Node).is_queued_for_deletion()


func test_the_sweep_still_takes_a_set_an_ai_path_abandoned(timeout := 120000) -> void:
	var seer := _reg(1, "Seer", 0.0, 0, [])
	var brutes := _reg(2, "Brutes", 10.0, 0, [])
	var markers: Array = _main._solo_show_attack_announce(brutes, seer, "fires at")
	assert_int(markers.size()).override_failure_message("fixture: no markers were shown").is_equal(3)
	await _main._solo_after_activation()
	for m in markers:
		assert_bool(_gone_or_queued(m)).override_failure_message(
			"the leak sweep no longer clears an abandoned AI announce").is_true()
	await E2EBoot.settle(get_tree())
