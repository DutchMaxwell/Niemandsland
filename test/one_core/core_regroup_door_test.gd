extends GdUnitTestSuite
## one-core-coherency 4.2 (the regroup door): a unit the casualties tore out of coherency spends its activation on the
## Regroup rule (GF / AoF 3.6 p.7: "you must use an action so that the model gets back into coherency"). The gather is
## the rules core's (`NmlCore.unit_move` asked to stay put, rules epoch 133: the straggler pull capped by the action's
## band); which action carries it is the AI's pick (`_regroup_pick`: an Advance, a Rush when the Advance gather stays
## torn). Driven through the real activation entry (`_solo_activate_one_ai`) over main.tscn, so the core node answers.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const M_PER_IN := 0.0254

var _runner: GdUnitSceneRunner
var _main: Node
var _root_before: Array


func before_test() -> void:
	E2EBoot.arm_harness_mode()
	_root_before = E2EBoot.root_children(get_tree())
	_runner = scene_runner(E2EBoot.MAIN_SCENE)
	_main = _runner.scene()
	await _runner.simulate_frames(4)
	SoloHarness.start(_main, [2], 1)
	_main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.PLAYING
	SoloHarness.instant(_main)


func after_test() -> void:
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)
	_main = null
	_runner = null


func _log_text() -> String:
	var text := ""
	for e in _main.battle_log.entries():
		text += str((e as Dictionary)["text"]) + "\n"
	return text


## The AI's unit of two models `gap_in` inches apart (centre to centre) and one far-away human unit (nothing to charge
## or shoot into).
func _board(gap_in: float) -> GameUnit:
	var human := E2EBoot.make_unit(_main, 1, "Foes", [Vector3(0.0, 0.0, 1.0)])
	_main.opr_army_manager.game_units[human.unit_id] = human
	var ai := E2EBoot.make_unit(_main, 2, "Cyborgs", [Vector3.ZERO, Vector3(gap_in * M_PER_IN, 0.0, 0.0)])
	_main.opr_army_manager.game_units[ai.unit_id] = ai
	return ai


## The world positions of the unit's models, in model order.
func _positions(unit: GameUnit) -> Array:
	var out := []
	for m in unit.get_alive_models():
		out.append(((m as ModelInstance).node as Node3D).global_position)
	return out


## Inches each model of the unit travelled between two snapshots of its positions.
func _moved_in(before: Array, after: Array) -> Array:
	var out := []
	for i in range(mini(before.size(), after.size())):
		out.append(((after[i] as Vector3) - (before[i] as Vector3)).length() / M_PER_IN)
	return out


func test_a_short_gap_regroups_with_an_advance_inside_its_band(timeout := 60000) -> void:
	var ai := _board(3.9)
	var sc: SoloController = _main.solo_controller
	assert_bool(sc.unit_coherent_now(ai)).is_false()
	var before := _positions(ai)
	var landed := sc.core_move_landed
	var done: GameUnit = await SoloHarness.activate_one_ai(_main)
	assert_object(done).is_equal(ai)
	var text := _log_text()
	assert_str(text).contains("Regroup: Cyborgs starts its activation out of coherency")
	assert_str(text).override_failure_message("an Advance closes a 3.9in gap (log: %s)" % text.strip_edges()) \
		.not_contains("a Rush")
	assert_int(sc.core_move_landed).override_failure_message("the core's gather landed through the door") \
		.is_equal(landed + 1)
	assert_bool(sc.unit_coherent_now(ai)).is_true()
	for d in _moved_in(before, _positions(ai)):
		assert_float(float(d)).override_failure_message("an Advance regroup moved a model %.2fin (band 6in)" % d) \
			.is_less_equal(6.05)
	await E2EBoot.settle(get_tree())


func test_a_9in_straggler_regroups_with_a_rush_the_core_lands(timeout := 60000) -> void:
	var ai := _board(9.5)
	var sc: SoloController = _main.solo_controller
	assert_bool(sc.unit_coherent_now(ai)).is_false()
	var before := _positions(ai)
	var landed := sc.core_move_landed
	var done: GameUnit = await SoloHarness.activate_one_ai(_main)
	assert_object(done).is_equal(ai)
	var text := _log_text()
	assert_str(text).override_failure_message("an Advance cannot gather a 9.5in straggler: the AI picks a Rush (log: %s)"
		% text.strip_edges()).contains("(a Rush: an Advance cannot close the gap)")
	assert_int(sc.core_move_landed).is_equal(landed + 1)
	assert_bool(sc.unit_coherent_now(ai)).is_true()
	for d in _moved_in(before, _positions(ai)):
		assert_float(float(d)).override_failure_message("a Rush regroup moved a model %.2fin (band 12in)" % d) \
			.is_less_equal(12.05)
	await E2EBoot.settle(get_tree())


## Keep an ordinary target in reach on either side of the gather. Only the action should
## bar the follow-up shot, including a best-effort Rush that cannot restore coherency.
func _check_follow_up(gap_in: float, rush: bool, torn: bool) -> void:
	var ai := _board(gap_in)
	var sc: SoloController = _main.solo_controller
	var foe: GameUnit = sc.army_manager.get_game_units_for_player(1)[0]
	(foe.models[0] as ModelInstance).node.global_position = Vector3(0, 0, 0.35)
	for model in ai.models:
		(model as ModelInstance).node.global_position.x -= gap_in * M_PER_IN * 0.5
	var weapon := OPRApiClient.OPRWeapon.new()
	weapon.name = "Rifle"
	weapon.range_value = 48
	weapon.attacks = 1
	weapon.count = 2
	var data := OPRApiClient.OPRUnit.new()
	data.weapons.assign([weapon])
	ai.source_type = "opr"
	ai.source_data = data
	var landed := sc.core_move_landed
	var report := sc._act_regroup(ai, {"rule_notes": []})
	assert_int(sc.core_move_landed).is_equal(landed + 1)
	assert_int(report["action"]).is_equal(AiDecision.Action.RUSH if rush else AiDecision.Action.ADVANCE)
	assert_bool(sc.unit_coherent_now(ai)).is_equal(not torn)
	assert_object(sc.best_shoot_target_now(ai, false)).is_same(foe)
	assert_bool(report.get("can_shoot", false)).is_equal(not rush)
	if rush:
		assert_bool(report.has("target")).is_false()
	else:
		assert_object(report.get("target")).is_same(foe)
	await E2EBoot.settle(get_tree())


func test_regroup_advance_can_pick_the_reachable_target() -> void:
	await _check_follow_up(3.9, false, false)


func test_regroup_rush_skips_the_reachable_target() -> void:
	await _check_follow_up(9.5, true, false)


func test_a_still_torn_rush_skips_the_reachable_target() -> void:
	await _check_follow_up(42.0, true, true)
