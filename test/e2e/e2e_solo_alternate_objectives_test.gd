extends GdUnitTestSuite
## E2E: every mission whose markers the players set up alternately (not only Duel) gets the rules
## core's layout on an untouched table, and from the rules epoch of the Solo & Co-op objective
## procedure the opponent's markers follow that procedure, one battle-log line per marker naming the
## rule. Markers already on the table stay. Proven on the REAL scenes/main.tscn through the
## mission-apply seam the table calls.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const RollOffFacade := preload("res://test/support/roll_off_facade.gd")
const ArmyImportFlow := preload("res://test/support/army_import_flow.gd")
const SAVE := "user://e2e_solo_alternate_objectives.nml"
const RULE := "Solo & Co-op: Objectives Set Up"
## The pending epoch of the procedure (acts.rs `EPOCH_187_SOLO_OBJECTIVE_SQUARES`).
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
	if FileAccess.file_exists(SAVE):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(SAVE))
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


## Seat `computer` is NACHTMAHR's, on a co-op table beside two partners.
func _seat_computer(computer: int, coop: bool) -> void:
	_main.solo_coop_table = coop
	_main.solo_ai_slots = {computer: true}
	_main.solo_controller.ai_slot = computer


## The mission laid on an empty table: [the spots, the lines that name the rule, the line of the whole layout].
func _laid(mission_id: String, layout_seed: int) -> Array:
	_main.battle_log.clear()
	_main.terrain_overlay.update_objectives([])
	_facade.arm_mission(mission_id)
	_facade.apply_mission(layout_seed)
	return [
		_main.terrain_overlay.get_objectives().duplicate(),
		_lines_with(RULE),
		_lines_with("objectives automatically"),
	]


## The rules core lays the markers for two sides. On a co-op table the computer sits in seat 3: it
## never laid one by the procedure, and the log named a partner. Now both tables get the same spots.
func test_on_a_co_op_table_the_computer_lays_its_own_markers() -> void:
	AiActRecorder.rules_epoch = SOLO_SQUARES_EPOCH
	for id: String in ["pitched_battle", "capture_and_hold", "relic_hunt", "ambush"]:
		for layout_seed: int in [LAYOUT_SEED, LAYOUT_SEED + 1, LAYOUT_SEED + 2]:
			var at := "%s, seed %d" % [id, layout_seed]
			_seat_computer(2, false)
			var plain := _laid(id, layout_seed)
			assert_bool(_main.is_coop_table()).is_false()
			_seat_computer(3, true)
			var coop := _laid(id, layout_seed)
			assert_bool(_main.is_coop_table()).is_true()
			assert_int(plain[1].size()).override_failure_message("fixture, %s" % at).is_greater(0)
			assert_array(coop[0]).override_failure_message("%s: other spots" % at).is_equal(plain[0])
			assert_array(coop[1]).override_failure_message("%s: %s" % [at, coop[1]]).is_equal(
				plain[1].map(func(t: String) -> String: return t.replace("player 2", "NACHTMAHR"))
			)
			var first: String = "NACHTMAHR" if plain[2][0].contains("from P2") else "your side"
			assert_str(coop[2][0]).contains("alternating from %s." % first)


## A co-op game saved after its markers were laid: the load brings them back, and the start of the
## deployment draws nothing over them, whatever its seed.
func test_a_loaded_co_op_table_gets_no_new_markers() -> void:
	AiActRecorder.rules_epoch = SOLO_SQUARES_EPOCH
	_seat_computer(3, true)
	var spots: Array = _laid("pitched_battle", LAYOUT_SEED)[0]
	assert_int(spots.size()).is_greater(0)
	assert_int(_main.save_manager.save_game(SAVE)).is_equal(OK)
	_main.terrain_overlay.update_objectives([])
	_main.solo_coop_table = false
	_main.solo_ai_slots = {}
	assert_int(await ArmyImportFlow.load_save(_main, SAVE)).is_equal(OK)
	assert_bool(_main.is_coop_table()).override_failure_message("fixture: no co-op table").is_true()
	_main.battle_log.clear()
	await _facade.press_start_deployment()
	assert_str(_facade.solo_phase()).override_failure_message("fixture: no start").is_equal("rolloff")
	var after: Array = _main.terrain_overlay.get_objectives()
	assert_int(after.size()).is_equal(spots.size())
	for i in mini(after.size(), spots.size()):
		assert_vector(after[i]).is_equal_approx(spots[i], Vector3.ONE * 0.001)
	assert_array(_lines_with("objectives automatically")).is_empty()
	assert_array(_lines_with(RULE)).is_empty()
