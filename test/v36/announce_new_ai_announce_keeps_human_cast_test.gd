extends GdUnitTestSuite
## `_solo_show_attack_announce` used to clear the one live announce set at its top, so an announce that
## STARTS while a human cast is on the table deleted the rings and the attack line of the player's running
## cast. The human's set is now held apart from the AI's: a new AI announce leaves it alone, the human
## resolver's own cleanup frees it, and the AI's stray-set rule (a new AI announce replaces an abandoned AI
## set) stays. The cases are the controls and the mirror image.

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


func _alive(n: Variant) -> bool:
	return not _gone_or_queued(n)


func test_a_second_ai_announce_still_replaces_an_abandoned_ai_set(timeout := 120000) -> void:
	var seer := _reg(1, "Seer", 0.0, 0, [])
	var brutes := _reg(2, "Brutes", 10.0, 0, [])
	var first: Array = _main._solo_show_attack_announce(brutes, seer, "fires at")
	assert_int(first.size()).override_failure_message("fixture: no markers were shown").is_equal(3)
	var second: Array = _main._solo_show_attack_announce(brutes, seer, "fires at")
	for m in first:
		assert_bool(_gone_or_queued(m)).override_failure_message(
			"the stray-set rule no longer replaces an abandoned AI set").is_true()
	for m in second:
		assert_bool(_alive(m)).override_failure_message("the new AI announce was swept at once").is_true()
	_main._solo_clear_announce(second)
	await E2EBoot.settle(get_tree())


func test_a_second_human_announce_still_replaces_an_abandoned_human_set(timeout := 120000) -> void:
	var seer := _reg(1, "Seer", 0.0, 0, [])
	var brutes := _reg(2, "Brutes", 10.0, 0, [])
	var first: Array = _main._solo_show_attack_announce(seer, brutes, "fires at")
	assert_int(first.size()).override_failure_message("fixture: no markers were shown").is_equal(3)
	var second: Array = _main._solo_show_attack_announce(seer, brutes, "fires at")
	for m in first:
		assert_bool(_gone_or_queued(m)).override_failure_message(
			"a human set an aborted path abandoned survives the next human announce").is_true()
	for m in second:
		assert_bool(_alive(m)).override_failure_message("the new human announce was swept at once").is_true()
	_main._solo_clear_announce(second)
	await E2EBoot.settle(get_tree())


func test_a_human_announce_leaves_the_markers_of_a_running_ai_attack(timeout := 120000) -> void:
	var seer := _reg(1, "Seer", 0.0, 0, [])
	var brutes := _reg(2, "Brutes", 10.0, 0, [])
	var ai_set: Array = _main._solo_show_attack_announce(brutes, seer, "fires at")
	var human_set: Array = _main._solo_show_attack_announce(seer, brutes, "fires at")
	for m in ai_set:
		assert_bool(_alive(m)).override_failure_message(
			"a human announce deleted the markers of the AI's running attack").is_true()
	_main._solo_clear_announce(human_set)
	for m in ai_set:
		assert_bool(_alive(m)).override_failure_message(
			"the human cleanup deleted the markers of the AI's running attack").is_true()
	_main._solo_clear_announce(ai_set)
	for m in ai_set + human_set:
		assert_bool(_gone_or_queued(m)).override_failure_message("a marker was never cleaned").is_true()
	await E2EBoot.settle(get_tree())
