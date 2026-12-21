extends GdUnitTestSuite
## E2E: every mission whose markers the players set up alternately (not only Duel) gets the rules
## core's layout on an untouched table, and from the rules epoch of the Solo & Co-op objective
## procedure the opponent's markers follow that procedure, one battle-log line per marker naming the
## rule. Markers already on the table stay. Proven on the REAL scenes/main.tscn through the
## mission-apply seam the table calls.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const RollOffFacade := preload("res://test/support/roll_off_facade.gd")
const RULE := "Solo & Co-op: Objectives Set Up"
## The pending epoch of the procedure (acts.rs `PENDING_EPOCH_SOLO_OBJECTIVE_SQUARES`).
const SOLO_SQUARES_EPOCH := 187
const LAYOUT_SEED := 4242

var _runner: GdUnitSceneRunner
var _main: Node
var _root_before: Array
var _epoch_before: int
var _facade: RollOffFacade


func before_test() -> void:
	E2EBoot.arm_harness_mode()
	_epoch_before = AiActRecorder.rules_epoch
	_root_before = E2EBoot.root_children(get_tree())
	_runner = scene_runner(E2EBoot.MAIN_SCENE)
	_main = _runner.scene()
	await _runner.simulate_frames(4)
	var sc: SoloController = auto_free(SoloController.new())
	sc.ai_slot = 2
	sc.human_slot = 1
	_main.solo_controller = sc
	_facade = RollOffFacade.new(_main)


func after_test() -> void:
	AiActRecorder.rules_epoch = _epoch_before
	SoloController.mission_reset("end", {})  # statics: never leak this mission into the next suite
	if _main != null:
		_main.solo_controller = null
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)
	_facade = null
	_main = null
	_runner = null


func _apply(mission_id: String) -> void:
	_facade.arm_mission(mission_id)
	_facade.apply_mission(LAYOUT_SEED)


func _lines_with(needle: String) -> Array:
	var texts: Array = _main.battle_log.entries().map(
		func(e: Dictionary) -> String: return str(e["text"]))
	return texts.filter(func(t: String) -> bool: return t.contains(needle))


func test_an_alternating_mission_on_an_empty_table_gets_the_core_layout() -> void:
	for id in ["pitched_battle", "capture_and_hold", "relic_hunt", "ambush"]:
		_main.terrain_overlay.update_objectives([])
		_apply(id)
		var placed: int = _main.terrain_overlay.get_objectives().size()
		assert_int(placed) \
			.override_failure_message("%s placed no markers on an empty table" % id).is_greater(0)
		assert_array(_lines_with("Placed %d objectives automatically" % placed)) \
			.override_failure_message("%s: no battle-log line for the layout" % id).is_not_empty()


func test_markers_already_on_the_table_stay() -> void:
	var hand := [Vector3(0.3, 0.0, 0.1)]
	_main.terrain_overlay.update_objectives(hand)
	_apply("pitched_battle")
	assert_int(_main.terrain_overlay.get_objectives().size()) \
		.override_failure_message("the layout was drawn over a hand-placed marker").is_equal(1)
	assert_array(_lines_with("objectives automatically")).is_empty()


func test_from_the_procedure_epoch_each_opponent_marker_names_the_rule() -> void:
	AiActRecorder.rules_epoch = SOLO_SQUARES_EPOCH
	_apply("pitched_battle")
	var stamp: Dictionary = _facade.place_core_layout("pitched_battle", LAYOUT_SEED, [2])
	var ai_markers: int = Array(stamp["placed_by"]).count(2)
	assert_int(ai_markers) \
		.override_failure_message("fixture: the opponent placed no marker").is_greater(0)
	assert_int(Array(stamp["log"]).size()).is_equal(ai_markers)
	# _apply logged one line per opponent marker, the repeated draw above the same again.
	assert_int(_lines_with(RULE).size()) \
		.override_failure_message("battle log: %s" % str(_lines_with(RULE))) \
		.is_equal(2 * ai_markers)


func test_below_the_procedure_epoch_the_layout_is_drawn_as_recorded() -> void:
	AiActRecorder.rules_epoch = SOLO_SQUARES_EPOCH - 1
	_apply("pitched_battle")
	assert_int(_main.terrain_overlay.get_objectives().size()).is_greater(0)
	assert_array(_lines_with(RULE)) \
		.override_failure_message("the procedure ran below its epoch").is_empty()
